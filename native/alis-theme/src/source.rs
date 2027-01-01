use std::fs::File;
use std::io::BufReader;
use std::path::Path;
use std::time::Instant;

use anyhow::{Context, Result, anyhow};
use image::codecs::gif::GifDecoder;
use image::imageops::FilterType;
use image::{AnimationDecoder, DynamicImage, GenericImageView, RgbImage, RgbaImage};
use material_color_utils::extract_image_colors;
use material_color_utils::hct::Hct;
use material_color_utils::utils::color_utils::Argb;

use crate::palette::parse_hex;

#[derive(Debug, Clone, PartialEq)]
pub struct WallpaperGrading {
    pub brightness: f64,
    pub contrast: f64,
    pub saturation: f64,
    pub hue_deg: f64,
    pub vignette: f64,
    pub tint_strength: f64,
    pub tint_rgb: Option<[f64; 3]>,
    pub tint_hex: Option<String>,
}

impl Default for WallpaperGrading {
    fn default() -> Self {
        Self {
            brightness: 0.0,
            contrast: 1.0,
            saturation: 1.0,
            hue_deg: 0.0,
            vignette: 0.0,
            tint_strength: 0.0,
            tint_rgb: None,
            tint_hex: None,
        }
    }
}

fn normalize_zero(value: f64) -> f64 {
    if value == 0.0 { 0.0 } else { value }
}

fn clamp_finite(value: f64, lo: f64, hi: f64, fallback: f64) -> f64 {
    if !value.is_finite() {
        fallback
    } else {
        normalize_zero(value.clamp(lo, hi))
    }
}

impl WallpaperGrading {
    pub fn from_params(
        brightness: f64,
        contrast: f64,
        saturation: f64,
        hue_deg: f64,
        vignette: f64,
        tint_strength: f64,
        tint_color: Option<&str>,
    ) -> Result<Self> {
        let brightness = clamp_finite(brightness, -0.5, 0.5, 0.0);
        let contrast = clamp_finite(contrast, 0.5, 1.8, 1.0);
        let saturation = clamp_finite(saturation, 0.0, 2.0, 1.0);
        let hue_deg = clamp_finite(hue_deg, -180.0, 180.0, 0.0);
        let vignette = clamp_finite(vignette, 0.0, 1.0, 0.0);
        let tint_strength = clamp_finite(tint_strength, 0.0, 1.0, 0.0);

        let (tint_rgb, tint_hex) = match tint_color.map(str::trim).filter(|s| !s.is_empty()) {
            Some(raw) => {
                let argb = parse_hex(raw)?;
                let rgb = [
                    f64::from(argb.red()) / 255.0,
                    f64::from(argb.green()) / 255.0,
                    f64::from(argb.blue()) / 255.0,
                ];
                (Some(rgb), Some(argb.to_hex()))
            }
            None => (None, None),
        };

        Ok(Self {
            brightness,
            contrast,
            saturation,
            hue_deg,
            vignette,
            tint_strength,
            tint_rgb,
            tint_hex,
        })
    }

    pub fn is_active(&self) -> bool {
        self.brightness.abs() > 0.001
            || (self.contrast - 1.0).abs() > 0.001
            || (self.saturation - 1.0).abs() > 0.001
            || self.hue_deg.abs() > 0.05
            || self.vignette > 0.001
            || (self.tint_strength > 0.001 && self.tint_rgb.is_some())
    }

    pub fn cache_key(&self) -> Option<String> {
        if !self.is_active() {
            return None;
        }
        let (ts, tc) = if self.tint_strength > 0.001 && self.tint_hex.is_some() {
            (
                self.tint_strength,
                self.tint_hex.as_deref().unwrap_or("none"),
            )
        } else {
            (0.0, "none")
        };
        Some(format!(
            "b={:.4},c={:.4},s={:.4},h={:.2},v={:.4},ts={:.4},tc={}",
            self.brightness, self.contrast, self.saturation, self.hue_deg, self.vignette, ts, tc
        ))
    }
}

#[inline]
fn grade_rgb_pixel(
    r8: u8,
    g8: u8,
    b8: u8,
    u: f64,
    v: f64,
    grading: &WallpaperGrading,
    hue_active: bool,
    cos_a: f64,
    sin_a: f64,
    tint_active: bool,
    vignette_active: bool,
) -> [u8; 3] {
    let mut r = f64::from(r8) / 255.0;
    let mut g = f64::from(g8) / 255.0;
    let mut b = f64::from(b8) / 255.0;

    // 1. Brightness
    r += grading.brightness;
    g += grading.brightness;
    b += grading.brightness;

    // 2. Contrast around neutral mid-gray
    r = (r - 0.5) * grading.contrast + 0.5;
    g = (g - 0.5) * grading.contrast + 0.5;
    b = (b - 0.5) * grading.contrast + 0.5;

    // 3. Perceptual Rec.709 saturation
    let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    r = luma + (r - luma) * grading.saturation;
    g = luma + (g - luma) * grading.saturation;
    b = luma + (b - luma) * grading.saturation;

    // 4. Branchless Rodrigues hue rotation (matches WallpaperGrade.frag)
    if hue_active {
        const K: f64 = 0.57735026919;
        let dot_kc = K * (r + g + b);
        let k_dot = K * dot_kc * (1.0 - cos_a);
        let nr = r * cos_a + K * (b - g) * sin_a + k_dot;
        let ng = g * cos_a + K * (r - b) * sin_a + k_dot;
        let nb = b * cos_a + K * (g - r) * sin_a + k_dot;
        r = nr;
        g = ng;
        b = nb;
    }

    // 5. Material theme tint (preserves luminance structure)
    if tint_active
        && let Some([tr, tg, tb]) = grading.tint_rgb
    {
        let t_luma = (0.2126 * r + 0.7152 * g + 0.0722 * b).clamp(0.0, 1.0);
        let lum_scale = 0.28 + 0.72 * t_luma;
        let tinted_r = 0.5 * (tr * lum_scale + (r + (tr - r) * 0.45));
        let tinted_g = 0.5 * (tg * lum_scale + (g + (tg - g) * 0.45));
        let tinted_b = 0.5 * (tb * lum_scale + (b + (tb - b) * 0.45));
        let mix_k = grading.tint_strength * 0.65;
        r += (tinted_r - r) * mix_k;
        g += (tinted_g - g) * mix_k;
        b += (tinted_b - b) * mix_k;
    }

    // 6. Smooth elliptical radial vignette
    if vignette_active {
        let dx = (u - 0.5) * 1.18;
        let dy = (v - 0.5) * 1.04;
        let dist = (dx * dx + dy * dy).sqrt();
        let t = ((dist - 0.36) / (1.12 - 0.36)).clamp(0.0, 1.0);
        let edge = t * t * (3.0 - 2.0 * t);
        let factor = 1.0 - edge * grading.vignette * 0.76;
        r *= factor;
        g *= factor;
        b *= factor;
    }

    let to_u8 = |c: f64| -> u8 { (c.clamp(0.0, 1.0) * 255.0 + 0.5).floor() as u8 };
    [to_u8(r), to_u8(g), to_u8(b)]
}

/// Apply live WallpaperGrade.frag color & vignette adjustments before seed/scheme extraction.
pub fn apply_grading(image: &DynamicImage, grading: &WallpaperGrading) -> DynamicImage {
    if !grading.is_active() {
        return image.clone();
    }

    let hue_rad = grading.hue_deg * std::f64::consts::PI / 180.0;
    let hue_active = hue_rad.abs() >= 0.0001;
    let (sin_a, cos_a) = if hue_active {
        hue_rad.sin_cos()
    } else {
        (0.0, 1.0)
    };
    let tint_active = grading.tint_strength > 0.0001 && grading.tint_rgb.is_some();
    let vignette_active = grading.vignette > 0.0001;

    if image.color().has_alpha() {
        let mut rgba: RgbaImage = image.to_rgba8();
        let (w, h) = rgba.dimensions();
        let wf = w.max(1) as f64;
        let hf = h.max(1) as f64;
        for (x, y, px) in rgba.enumerate_pixels_mut() {
            if px.0[3] == 0 {
                continue;
            }
            let u = (f64::from(x) + 0.5) / wf;
            let v = (f64::from(y) + 0.5) / hf;
            let [nr, ng, nb] = grade_rgb_pixel(
                px.0[0],
                px.0[1],
                px.0[2],
                u,
                v,
                grading,
                hue_active,
                cos_a,
                sin_a,
                tint_active,
                vignette_active,
            );
            px.0[0] = nr;
            px.0[1] = ng;
            px.0[2] = nb;
        }
        return DynamicImage::ImageRgba8(rgba);
    }

    let mut rgb: RgbImage = image.to_rgb8();
    let (w, h) = rgb.dimensions();
    let wf = w.max(1) as f64;
    let hf = h.max(1) as f64;
    for (x, y, px) in rgb.enumerate_pixels_mut() {
        let u = (f64::from(x) + 0.5) / wf;
        let v = (f64::from(y) + 0.5) / hf;
        px.0 = grade_rgb_pixel(
            px.0[0],
            px.0[1],
            px.0[2],
            u,
            v,
            grading,
            hue_active,
            cos_a,
            sin_a,
            tint_active,
            vignette_active,
        );
    }
    DynamicImage::ImageRgb8(rgb)
}

pub fn calculate_optimal_size(width: u32, height: u32, bitmap_size: u32) -> (u32, u32) {
    let image_area = f64::from(width) * f64::from(height);
    let bitmap_area = f64::from(bitmap_size).powi(2);
    let scale = if image_area > bitmap_area {
        (bitmap_area / image_area).sqrt()
    } else {
        1.0
    };
    (
        (f64::from(width) * scale).round_ties_even().max(1.0) as u32,
        (f64::from(height) * scale).round_ties_even().max(1.0) as u32,
    )
}

fn load_gif_second_frame(path: &Path) -> Result<DynamicImage> {
    let file = BufReader::new(File::open(path)?);
    let decoder = GifDecoder::new(file)?;
    let mut frames = decoder.into_frames();
    let first = frames
        .next()
        .transpose()?
        .ok_or_else(|| anyhow!("gif_has_no_frames"))?;
    let frame = frames.next().transpose()?.unwrap_or(first);
    Ok(DynamicImage::ImageRgba8(frame.into_buffer()))
}

fn decode_image_by_content(path: &Path) -> Result<DynamicImage> {
    let reader = image::ImageReader::open(path)
        .with_context(|| format!("open image {}", path.display()))?
        .with_guessed_format()
        .with_context(|| format!("detect image format {}", path.display()))?;
    if reader.format() == Some(image::ImageFormat::Gif) {
        return load_gif_second_frame(path).or_else(|_| {
            let fallback = image::ImageReader::open(path)
                .with_context(|| format!("open image {}", path.display()))?
                .with_guessed_format()
                .with_context(|| format!("detect image format {}", path.display()))?;
            fallback
                .decode()
                .with_context(|| format!("decode image {}", path.display()))
        });
    }
    reader
        .decode()
        .with_context(|| format!("decode image {}", path.display()))
}

pub fn load_resized_image(path: &Path, bitmap_size: u32) -> Result<DynamicImage> {
    load_resized_image_with_filter(path, bitmap_size, FilterType::CatmullRom)
}

pub fn load_resized_image_fast(path: &Path, bitmap_size: u32) -> Result<DynamicImage> {
    load_resized_image_with_filter(path, bitmap_size, FilterType::Triangle)
}

fn load_resized_image_with_filter(
    path: &Path,
    bitmap_size: u32,
    filter: FilterType,
) -> Result<DynamicImage> {
    let profile = std::env::var("ALIS_THEME_PROFILE").as_deref() == Ok("1");
    let decode_started = Instant::now();
    let mut image = decode_image_by_content(path)?;
    if profile {
        eprintln!(
            "[THEME-PERF-04] scope=rust stage=image_decode ms={:.3}",
            decode_started.elapsed().as_secs_f64() * 1000.0
        );
    }
    let resize_started = Instant::now();
    let (width, height) = image.dimensions();
    let (target_width, target_height) = calculate_optimal_size(width, height, bitmap_size);
    if target_width < width || target_height < height {
        // For very large raw images in fast preview mode, first do an O(1) nearest
        // pre-decimation to ~4x target before Triangle filtering so 8K/12K images
        // resize in a few milliseconds instead of hundreds.
        if matches!(filter, FilterType::Triangle) && (width > target_width * 4 || height > target_height * 4) {
            let pre_w = (target_width * 4).min(width);
            let pre_h = (target_height * 4).min(height);
            image = image.resize_exact(pre_w, pre_h, FilterType::Nearest);
        }
        image = image.resize_exact(target_width, target_height, filter);
    }
    if profile {
        eprintln!(
            "[THEME-PERF-04] scope=rust stage=image_resize ms={:.3}",
            resize_started.elapsed().as_secs_f64() * 1000.0
        );
    }
    Ok(image)
}

#[derive(Default)]
struct Moments {
    count: u64,
    sum: f64,
    sum_squares: f64,
}

impl Moments {
    fn push(&mut self, value: f64) {
        self.count += 1;
        self.sum += value;
        self.sum_squares += value * value;
    }

    fn mean(&self) -> f64 {
        if self.count == 0 {
            0.0
        } else {
            self.sum / self.count as f64
        }
    }

    fn stddev(&self) -> f64 {
        if self.count == 0 {
            return 0.0;
        }
        let mean = self.mean();
        (self.sum_squares / self.count as f64 - mean * mean)
            .max(0.0)
            .sqrt()
    }
}

pub fn auto_detect_scheme(image: &DynamicImage) -> &'static str {
    let rgb = image.to_rgb8();
    let mut rg = Moments::default();
    let mut yb = Moments::default();
    let mut saturation = Moments::default();
    let mut hue = Moments::default();

    for pixel in rgb.pixels() {
        let [r8, g8, b8] = pixel.0;
        let red = f64::from(r8);
        let green = f64::from(g8);
        let blue = f64::from(b8);
        rg.push((red - green).abs());
        yb.push((0.5 * (red + green) - blue).abs());

        let red = red / 255.0;
        let green = green / 255.0;
        let blue = blue / 255.0;
        let max = red.max(green).max(blue);
        let min = red.min(green).min(blue);
        let delta = max - min;
        saturation.push(if max > 0.0 { delta / max * 255.0 } else { 0.0 });
        let value = if delta <= f64::EPSILON {
            0.0
        } else if (max - red).abs() <= f64::EPSILON {
            30.0 * ((green - blue) / delta).rem_euclid(6.0)
        } else if (max - green).abs() <= f64::EPSILON {
            30.0 * ((blue - red) / delta + 2.0)
        } else {
            30.0 * ((red - green) / delta + 4.0)
        };
        hue.push(value);
    }

    let mean_rg = rg.mean();
    let mean_yb = yb.mean();
    let colorfulness = (rg.stddev().powi(2) + yb.stddev().powi(2)).sqrt()
        + 0.3 * (mean_rg.powi(2) + mean_yb.powi(2)).sqrt();
    let saturation = saturation.mean();
    let hue_spread = hue.stddev();

    if saturation < 20.0 {
        "scheme-monochrome"
    } else if colorfulness < 30.0 {
        if saturation < 55.0 {
            "scheme-neutral"
        } else if hue_spread < 22.0 {
            "scheme-content"
        } else {
            "scheme-tonal-spot"
        }
    } else if colorfulness < 55.0 {
        if hue_spread < 22.0 && saturation < 100.0 {
            "scheme-content"
        } else {
            "scheme-tonal-spot"
        }
    } else if colorfulness < 90.0 {
        if saturation > 140.0 && hue_spread < 35.0 {
            "scheme-fidelity"
        } else if hue_spread < 30.0 {
            "scheme-content"
        } else {
            "scheme-tonal-spot"
        }
    } else if hue_spread > 55.0 && saturation > 150.0 {
        "scheme-rainbow"
    } else if saturation > 160.0 {
        "scheme-fidelity"
    } else if hue_spread > 45.0 {
        "scheme-expressive"
    } else {
        "scheme-tonal-spot"
    }
}

pub fn image_seed(image: &DynamicImage) -> Result<Argb> {
    let start = Instant::now();
    let seed = extract_image_colors(image)
        .quantize_max_colors(128)
        .desired_colors(1)
        .call()
        .first()
        .copied()
        .ok_or_else(|| anyhow!("image_seed_not_found"))?;
    if std::env::var("ALIS_THEME_PROFILE").as_deref() == Ok("1") {
        eprintln!(
            "[THEME-PERF-04] scope=rust stage=seed_quantize_score ms={:.3}",
            start.elapsed().as_secs_f64() * 1000.0
        );
    }
    Ok(seed)
}

pub fn color_seed(value: &str) -> Result<Argb> {
    parse_hex(value)
}

pub fn invert_hue(seed: Argb) -> Argb {
    let hct = Hct::from_argb(seed);
    Hct::new(
        (hct.hue() + 180.0).rem_euclid(360.0),
        hct.chroma(),
        hct.tone(),
    )
    .to_argb()
}

pub fn low_chroma(seed: Argb) -> bool {
    Hct::from_argb(seed).chroma() < 20.0
}

#[cfg(test)]
mod tests {
    use super::{
        WallpaperGrading, apply_grading, auto_detect_scheme, calculate_optimal_size, image_seed,
        load_resized_image,
    };
    use image::{DynamicImage, ImageFormat, Rgb, RgbImage, Rgba, RgbaImage};
    use material_color_utils::hct::Hct;
    use std::fs;
    use std::time::{SystemTime, UNIX_EPOCH};

    #[test]
    fn optimal_size_never_upscales() {
        assert_eq!(calculate_optimal_size(64, 32, 128), (64, 32));
    }

    #[test]
    fn optimal_size_preserves_area_target() {
        let (width, height) = calculate_optimal_size(3840, 2160, 128);
        assert!(width > height);
        assert!((width as u64 * height as u64) <= 128 * 128 + 256);
    }

    #[test]
    fn decodes_png_encoded_file_with_jpg_extension() {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!(
            "alis-theme-source-test-{}-{nanos}",
            std::process::id()
        ));
        fs::create_dir_all(&dir).unwrap();
        let fake_jpg = dir.join("wall.jpg");
        let img = RgbaImage::from_pixel(16, 12, Rgba([0x33, 0x66, 0x99, 0xff]));
        img.save_with_format(&fake_jpg, ImageFormat::Png).unwrap();

        let decoded = load_resized_image(&fake_jpg, 128).expect("PNG bytes under .jpg should decode");
        assert_eq!((decoded.width(), decoded.height()), (16, 12));

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn neutral_grading_is_inactive_and_identity() {
        let neutral = WallpaperGrading::default();
        assert!(!neutral.is_active());
        assert_eq!(neutral.cache_key(), None);
        let src = DynamicImage::ImageRgb8(RgbImage::from_pixel(8, 8, Rgb([210, 90, 40])));
        let out = apply_grading(&src, &neutral);
        assert_eq!(out.to_rgb8().into_raw(), src.to_rgb8().into_raw());
    }

    #[test]
    fn grayscale_grading_produces_monochrome_scheme_and_monochrome_palette() {
        let src = DynamicImage::ImageRgb8(RgbImage::from_pixel(24, 24, Rgb([220, 85, 35])));
        assert_ne!(auto_detect_scheme(&src), "scheme-monochrome");
        let noir = WallpaperGrading::from_params(-0.04, 1.2, 0.0, 0.0, 0.3, 0.0, None).unwrap();
        assert!(noir.is_active());
        let graded = apply_grading(&src, &noir);
        for px in graded.to_rgb8().pixels() {
            assert_eq!(px.0[0], px.0[1]);
            assert_eq!(px.0[1], px.0[2]);
        }
        let raw_scheme = auto_detect_scheme(&src);
        let raw_seed = image_seed(&src).unwrap();
        let raw_palette = crate::palette::material_palette(raw_seed, raw_scheme, true, false, 1.0);
        let raw_primary = crate::palette::parse_hex(raw_palette.get("primary").unwrap()).unwrap();
        assert!(Hct::from_argb(raw_primary).chroma() > 20.0);

        let detected = auto_detect_scheme(&graded);
        assert_eq!(detected, "scheme-monochrome");
        let seed = image_seed(&graded).unwrap();
        let palette = crate::palette::material_palette(seed, detected, true, false, 1.0);
        let primary = crate::palette::parse_hex(palette.get("primary").unwrap()).unwrap();
        assert!(
            Hct::from_argb(primary).chroma() < 5.0,
            "monochrome scheme primary should stay achromatic, got chroma {}",
            Hct::from_argb(primary).chroma()
        );
    }

    #[test]
    fn hue_rotation_shifts_dominant_color_and_vignette_darkens_corners() {
        let src = DynamicImage::ImageRgb8(RgbImage::from_pixel(32, 32, Rgb([220, 40, 40])));
        let rotated = WallpaperGrading::from_params(0.0, 1.0, 1.0, 120.0, 0.0, 0.0, None).unwrap();
        let graded_hue = apply_grading(&src, &rotated).to_rgb8();
        let px = graded_hue.get_pixel(16, 16).0;
        assert!(px[1] > px[0] + 100 && px[1] > px[2] + 100, "expected green after +120 deg hue, got {px:?}");

        let vig = WallpaperGrading::from_params(0.0, 1.0, 1.0, 0.0, 0.8, 0.0, None).unwrap();
        let graded_vig = apply_grading(&src, &vig).to_rgb8();
        let center = graded_vig.get_pixel(16, 16).0[0];
        let corner = graded_vig.get_pixel(0, 0).0[0];
        assert!(corner + 25 < center, "expected corner darker than center: corner={corner}, center={center}");
    }

    #[test]
    fn tint_and_alpha_preservation_match_shader() {
        let mut rgba = RgbaImage::new(4, 4);
        for (x, _, px) in rgba.enumerate_pixels_mut() {
            *px = if x < 2 {
                Rgba([200, 50, 50, 0])
            } else {
                Rgba([128, 128, 128, 255])
            };
        }
        let tinted = WallpaperGrading::from_params(0.0, 1.0, 1.0, 0.0, 0.0, 0.8, Some("#2060FF")).unwrap();
        let out = apply_grading(&DynamicImage::ImageRgba8(rgba), &tinted).to_rgba8();
        assert_eq!(out.get_pixel(0, 0).0[3], 0, "transparent pixel must remain transparent");
        let vis = out.get_pixel(3, 2).0;
        assert!(vis[2] > vis[0] + 20, "expected blue tint on neutral gray, got {vis:?}");
    }
}
