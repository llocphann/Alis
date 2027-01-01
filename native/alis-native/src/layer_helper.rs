use std::collections::HashMap;
use std::env;
use std::fs;
use std::io::{self, Write};
use std::os::fd::AsRawFd;
use std::path::{Path, PathBuf};
use std::time::UNIX_EPOCH;

use alis_wayland::{
    ShmBuffer, WL_BUFFER_DESTROY, WL_CALLBACK_EVENT_DONE, WL_COMPOSITOR_CREATE_REGION,
    WL_COMPOSITOR_CREATE_SURFACE, WL_REGISTRY_EVENT_GLOBAL, WL_REGISTRY_EVENT_GLOBAL_REMOVE,
    WL_SHM_CREATE_POOL, WL_SHM_FORMAT_ARGB8888, WL_SHM_FORMAT_XRGB8888, WL_SHM_POOL_CREATE_BUFFER,
    WL_SHM_POOL_DESTROY, WL_SURFACE_ATTACH, WL_SURFACE_COMMIT, WL_SURFACE_DAMAGE_BUFFER,
    WL_SURFACE_DESTROY, WL_SURFACE_FRAME, WL_SURFACE_SET_INPUT_REGION, WP_VIEWPORT_DESTROY,
    WP_VIEWPORT_SET_DESTINATION, WP_VIEWPORTER_GET_VIEWPORT, WlConnection, WlMessage, WlReader,
    WlWriter, ZWLR_ANCHOR_BOTTOM, ZWLR_ANCHOR_LEFT, ZWLR_ANCHOR_RIGHT, ZWLR_ANCHOR_TOP,
    ZWLR_LAYER_BACKGROUND, ZWLR_LAYER_BOTTOM, ZWLR_LAYER_OVERLAY,
    ZWLR_LAYER_SHELL_GET_LAYER_SURFACE, ZWLR_LAYER_TOP,
    ZWLR_LAYER_SURFACE_ACK_CONFIGURE, ZWLR_LAYER_SURFACE_DESTROY,
    ZWLR_LAYER_SURFACE_EVENT_CLOSED, ZWLR_LAYER_SURFACE_EVENT_CONFIGURE,
    ZWLR_LAYER_SURFACE_SET_ANCHOR, ZWLR_LAYER_SURFACE_SET_EXCLUSIVE_ZONE,
    ZWLR_LAYER_SURFACE_SET_KEYBOARD_INTERACTIVITY, ZWLR_LAYER_SURFACE_SET_SIZE,
};
use anyhow::{Context, Result, anyhow, bail};
use clap::Args;
use image::imageops::FilterType;
use serde::Deserialize;
use serde_json::json;
use sha2::{Digest, Sha256};

// wl_output events
const WL_OUTPUT_EV_MODE: u16 = 1;
const WL_OUTPUT_EV_SCALE: u16 = 3;
const WL_OUTPUT_EV_NAME: u16 = 4;

// zxdg_output_manager_v1 / zxdg_output_v1
const ZXDG_OUT_MGR_GET_OUTPUT: u16 = 1;
const ZXDG_OUT_EV_LOGICAL_SIZE: u16 = 1;
const ZXDG_OUT_EV_NAME: u16 = 3;

const BACKDROP_CACHE_MAGIC: &[u8; 4] = b"ALBD";
const MAX_BACKDROP_CACHE_FILES: usize = 16;

#[derive(Debug, Args)]
pub struct LayerHelperArgs {}

#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "camelCase")]
enum HelperCommand {
    Upsert(SurfaceSpec),
    Remove { id: String },
    Ping,
    Quit,
}

#[derive(Debug, Clone, Deserialize, PartialEq)]
#[serde(rename_all = "camelCase")]
struct SurfaceSpec {
    id: String,
    kind: String, // "reservation" | "veil" | "backdrop"
    output: String,
    namespace: String,
    #[serde(default)]
    layer: String,
    #[serde(default)]
    edge: String,
    #[serde(default)]
    thickness: i32,
    #[serde(default)]
    exclusive_zone: i32,
    #[serde(default)]
    ignore_exclusion: bool,
    #[serde(default = "default_true")]
    visible: bool,
    // Veil fields
    #[serde(default)]
    alpha: f64,
    #[serde(default)]
    deferred: bool,
    // Backdrop fields
    #[serde(default)]
    image_path: String,
    #[serde(default)]
    width: u32,
    #[serde(default)]
    height: u32,
    #[serde(default)]
    blur_radius: u32,
    #[serde(default)]
    dim: i32,
    #[serde(default)]
    saturation: f64,
    #[serde(default)]
    contrast: f64,
    #[serde(default)]
    fill_mode: String,
    #[serde(default)]
    bg_color: String,
}

fn default_true() -> bool {
    true
}

#[derive(Debug, Clone, Default)]
struct OutputEntry {
    global_name: u32,
    wl_output_id: u32,
    xdg_output_id: Option<u32>,
    name: String,
    width: i32,
    height: i32,
    logical_width: i32,
    logical_height: i32,
    scale: i32,
}

impl OutputEntry {
    fn eff_size(&self) -> (u32, u32) {
        let w = if self.logical_width > 0 {
            self.logical_width
        } else {
            (self.width / self.scale.max(1)).max(1)
        };
        let h = if self.logical_height > 0 {
            self.logical_height
        } else {
            (self.height / self.scale.max(1)).max(1)
        };
        (w.max(1) as u32, h.max(1) as u32)
    }
}

struct OwnedShm {
    shm: ShmBuffer,
    pool_id: u32,
    buf_id: u32,
    width: u32,
    height: u32,
}

impl OwnedShm {
    fn create(
        conn: &mut WlConnection,
        shm_id: u32,
        name: &str,
        width: u32,
        height: u32,
        format: u32,
        pixels: &[u8],
    ) -> Result<Self> {
        let stride = width.checked_mul(4).ok_or_else(|| anyhow!("shm overflow"))?;
        let size = (stride as usize)
            .checked_mul(height as usize)
            .ok_or_else(|| anyhow!("shm size overflow"))?;
        if pixels.len() < size {
            bail!("pixel buffer too small ({} < {size})", pixels.len());
        }
        let mut shm = ShmBuffer::new(name, size)?;
        shm.as_mut_slice()[..size].copy_from_slice(&pixels[..size]);

        let pool_id = conn.next_id();
        let mut pw = WlWriter::new();
        pw.u32(pool_id).fd(shm.raw_fd()).i32(size as i32);
        conn.send(shm_id, WL_SHM_CREATE_POOL, pw)?;

        let buf_id = conn.next_id();
        let mut bw = WlWriter::new();
        bw.u32(buf_id)
            .i32(0)
            .i32(width as i32)
            .i32(height as i32)
            .i32(stride as i32)
            .u32(format);
        conn.send(pool_id, WL_SHM_POOL_CREATE_BUFFER, bw)?;

        Ok(Self {
            shm,
            pool_id,
            buf_id,
            width,
            height,
        })
    }

    fn destroy(self, conn: &mut WlConnection) {
        let _ = conn.send(self.buf_id, WL_BUFFER_DESTROY, WlWriter::new());
        let _ = conn.send(self.pool_id, WL_SHM_POOL_DESTROY, WlWriter::new());
    }
}

struct LiveSurface {
    id: String,
    output_global_name: u32,
    surface_id: u32,
    layer_surface_id: u32,
    viewport_id: Option<u32>,
    configured: bool,
    configured_w: u32,
    configured_h: u32,
    spec: SurfaceSpec,
    // For veil: ping-pong 1x1 premultiplied ARGB8888 buffers (4 bytes each).
    veil_buffers: Option<[OwnedShm; 2]>,
    veil_slot: usize,
    pending_veil_alpha: Option<f64>,
    // For backdrop: cached XRGB8888 buffer + content signature.
    backdrop_buf: Option<OwnedShm>,
    backdrop_sig: String,
}

impl LiveSurface {
    fn destroy(mut self, conn: &mut WlConnection) {
        if let Some([b0, b1]) = self.veil_buffers.take() {
            b0.destroy(conn);
            b1.destroy(conn);
        }
        if let Some(bb) = self.backdrop_buf.take() {
            bb.destroy(conn);
        }
        if let Some(vp) = self.viewport_id.take() {
            let _ = conn.send(vp, WP_VIEWPORT_DESTROY, WlWriter::new());
        }
        let _ = conn.send(self.layer_surface_id, ZWLR_LAYER_SURFACE_DESTROY, WlWriter::new());
        let _ = conn.send(self.surface_id, WL_SURFACE_DESTROY, WlWriter::new());
    }
}

fn parse_layer(spec: &SurfaceSpec) -> u32 {
    match spec.layer.trim().to_ascii_lowercase().as_str() {
        "background" => ZWLR_LAYER_BACKGROUND,
        "bottom" => ZWLR_LAYER_BOTTOM,
        "overlay" => ZWLR_LAYER_OVERLAY,
        "top" => ZWLR_LAYER_TOP,
        _ => match spec.kind.as_str() {
            "veil" => ZWLR_LAYER_OVERLAY,
            "backdrop" => ZWLR_LAYER_BACKGROUND,
            _ => ZWLR_LAYER_TOP,
        },
    }
}

fn reservation_anchor_and_size(edge: &str, thickness: i32) -> (u32, u32, u32) {
    let t = thickness.max(1) as u32;
    match edge {
        "top" => (ZWLR_ANCHOR_TOP | ZWLR_ANCHOR_LEFT | ZWLR_ANCHOR_RIGHT, 0, t),
        "bottom" => (ZWLR_ANCHOR_BOTTOM | ZWLR_ANCHOR_LEFT | ZWLR_ANCHOR_RIGHT, 0, t),
        "left" => (ZWLR_ANCHOR_LEFT | ZWLR_ANCHOR_TOP | ZWLR_ANCHOR_BOTTOM, t, 0),
        "right" => (ZWLR_ANCHOR_RIGHT | ZWLR_ANCHOR_TOP | ZWLR_ANCHOR_BOTTOM, t, 0),
        _ => (ZWLR_ANCHOR_TOP | ZWLR_ANCHOR_LEFT | ZWLR_ANCHOR_RIGHT, 0, t),
    }
}

fn parse_hex_rgb(raw: &str) -> [u8; 3] {
    let s = raw.trim().trim_start_matches('#');
    let rgb_hex = if s.len() == 8 { &s[2..8] } else { s };
    if rgb_hex.len() == 6
        && let (Ok(r), Ok(g), Ok(b)) = (
            u8::from_str_radix(&rgb_hex[0..2], 16),
            u8::from_str_radix(&rgb_hex[2..4], 16),
            u8::from_str_radix(&rgb_hex[4..6], 16),
        )
    {
        return [r, g, b];
    }
    [17, 17, 27]
}

fn percent_decode_utf8(input: &str) -> String {
    let bytes = input.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%'
            && i + 2 < bytes.len()
            && let (Some(hi), Some(lo)) = (
                (bytes[i + 1] as char).to_digit(16),
                (bytes[i + 2] as char).to_digit(16),
            )
        {
            out.push(((hi << 4) | lo) as u8);
            i += 3;
            continue;
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn normalize_local_image_path(raw: &str) -> String {
    let trimmed = raw.trim();
    let unprefixed = if let Some(rest) = trimmed.strip_prefix("file://") {
        percent_decode_utf8(rest)
    } else {
        trimmed.to_string()
    };
    if let Some(rel) = unprefixed.strip_prefix("~/")
        && let Ok(home) = env::var("HOME")
        && !home.is_empty()
    {
        return format!("{}/{rel}", home.trim_end_matches('/'));
    }
    unprefixed
}

fn backdrop_cache_dir() -> PathBuf {
    let base = env::var_os("XDG_CACHE_HOME")
        .filter(|v| !v.is_empty())
        .map(PathBuf::from)
        .or_else(|| env::var_os("HOME").map(|h| PathBuf::from(h).join(".cache")))
        .unwrap_or_else(|| PathBuf::from("/tmp"));
    base.join("quickshell").join("native-backdrop")
}

fn prune_backdrop_cache(dir: &Path) {
    let Ok(entries) = fs::read_dir(dir) else {
        return;
    };
    let mut files: Vec<(u64, PathBuf)> = entries
        .flatten()
        .filter_map(|e| {
            let p = e.path();
            if p.extension().and_then(|s| s.to_str()) != Some("bin") {
                return None;
            }
            let mt = e
                .metadata()
                .ok()
                .and_then(|m| m.modified().ok())
                .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
                .map(|d| d.as_secs())
                .unwrap_or(0);
            Some((mt, p))
        })
        .collect();
    if files.len() <= MAX_BACKDROP_CACHE_FILES {
        return;
    }
    files.sort_by_key(|(mt, _)| *mt);
    let to_drop = files.len() - MAX_BACKDROP_CACHE_FILES;
    for (_, p) in files.into_iter().take(to_drop) {
        let _ = fs::remove_file(p);
    }
}

/// Fast separable box-blur pass on RGB8 buffer (3 passes approximates Gaussian blur).
fn box_blur_rgb(src: &[u8], dst: &mut [u8], w: usize, h: usize, radius: usize) {
    if radius == 0 || w == 0 || h == 0 {
        dst.copy_from_slice(src);
        return;
    }
    let mut tmp = vec![0u8; w * h * 3];
    let r = radius.min(w.max(h));
    let div = (2 * r + 1) as u32;

    // Horizontal pass: src -> tmp
    for y in 0..h {
        let row = y * w * 3;
        let mut sr = 0u32;
        let mut sg = 0u32;
        let mut sb = 0u32;
        for dx in -(r as isize)..=(r as isize) {
            let cx = dx.clamp(0, (w - 1) as isize) as usize;
            let off = row + cx * 3;
            sr += src[off] as u32;
            sg += src[off + 1] as u32;
            sb += src[off + 2] as u32;
        }
        for x in 0..w {
            let out_off = row + x * 3;
            tmp[out_off] = (sr / div) as u8;
            tmp[out_off + 1] = (sg / div) as u8;
            tmp[out_off + 2] = (sb / div) as u8;

            let left = (x as isize - r as isize).clamp(0, (w - 1) as isize) as usize;
            let right = (x as isize + r as isize + 1).clamp(0, (w - 1) as isize) as usize;
            let lo = row + left * 3;
            let ro = row + right * 3;
            sr = sr + src[ro] as u32 - src[lo] as u32;
            sg = sg + src[ro + 1] as u32 - src[lo + 1] as u32;
            sb = sb + src[ro + 2] as u32 - src[lo + 2] as u32;
        }
    }

    // Vertical pass: tmp -> dst
    for x in 0..w {
        let mut sr = 0u32;
        let mut sg = 0u32;
        let mut sb = 0u32;
        for dy in -(r as isize)..=(r as isize) {
            let cy = dy.clamp(0, (h - 1) as isize) as usize;
            let off = (cy * w + x) * 3;
            sr += tmp[off] as u32;
            sg += tmp[off + 1] as u32;
            sb += tmp[off + 2] as u32;
        }
        for y in 0..h {
            let out_off = (y * w + x) * 3;
            dst[out_off] = (sr / div) as u8;
            dst[out_off + 1] = (sg / div) as u8;
            dst[out_off + 2] = (sb / div) as u8;

            let top = (y as isize - r as isize).clamp(0, (h - 1) as isize) as usize;
            let bot = (y as isize + r as isize + 1).clamp(0, (h - 1) as isize) as usize;
            let to = (top * w + x) * 3;
            let bo = (bot * w + x) * 3;
            sr = sr + tmp[bo] as u32 - tmp[to] as u32;
            sg = sg + tmp[bo + 1] as u32 - tmp[to + 1] as u32;
            sb = sb + tmp[bo + 2] as u32 - tmp[to + 2] as u32;
        }
    }
}

fn render_backdrop_xrgb(spec: &SurfaceSpec, target_w: u32, target_h: u32) -> Result<(u32, u32, Vec<u8>)> {
    let normalized = normalize_local_image_path(&spec.image_path);
    let raw_path = normalized.as_str();
    if raw_path.is_empty() {
        bail!("empty backdrop image path");
    }
    let meta = fs::metadata(raw_path).with_context(|| format!("stat backdrop {raw_path}"))?;
    let mtime_ns = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(UNIX_EPOCH).ok())
        .map(|d| d.as_nanos())
        .unwrap_or(0);

    // Match Backdrop.qml: halve resolution when blurRadius > 0 so compositor viewport scaling
    // renders smoothly at 1/4th RAM & decode cost.
    let scale = if spec.blur_radius > 0 { 0.5_f64 } else { 1.0_f64 };
    let buf_w = ((target_w.max(1) as f64) * scale).round().clamp(64.0, 3840.0) as u32;
    let buf_h = ((target_h.max(1) as f64) * scale).round().clamp(64.0, 2160.0) as u32;

    let mut hasher = Sha256::new();
    hasher.update(raw_path.as_bytes());
    hasher.update(format!(
        "|{}|{}|{}x{}|b={}|d={}|s={:.3}|c={:.3}|f={}|bg={}",
        meta.len(),
        mtime_ns,
        buf_w,
        buf_h,
        spec.blur_radius,
        spec.dim,
        spec.saturation,
        spec.contrast,
        spec.fill_mode,
        spec.bg_color
    ));
    let digest = format!("{:x}", hasher.finalize());
    let cache_dir = backdrop_cache_dir();
    let cache_file = cache_dir.join(format!("{digest}.bin"));

    if let Ok(cached) = fs::read(&cache_file)
        && cached.len() >= 12
        && &cached[0..4] == BACKDROP_CACHE_MAGIC
    {
        let cw = u32::from_le_bytes(cached[4..8].try_into().unwrap());
        let ch = u32::from_le_bytes(cached[8..12].try_into().unwrap());
        let expected = (cw as usize).saturating_mul(ch as usize).saturating_mul(4);
        if cw == buf_w && ch == buf_h && cached.len() == 12 + expected {
            return Ok((cw, ch, cached[12..].to_vec()));
        }
    }

    let img = image::open(raw_path).with_context(|| format!("decode backdrop {raw_path}"))?;
    let bg = parse_hex_rgb(&spec.bg_color);
    let fitted = if spec.fill_mode == "fit" {
        let resized = img.resize(buf_w, buf_h, FilterType::Triangle).to_rgb8();
        let mut canvas = image::RgbImage::from_pixel(buf_w, buf_h, image::Rgb(bg));
        let ox = (buf_w.saturating_sub(resized.width())) / 2;
        let oy = (buf_h.saturating_sub(resized.height())) / 2;
        image::imageops::overlay(&mut canvas, &resized, ox as i64, oy as i64);
        canvas
    } else {
        img.resize_to_fill(buf_w, buf_h, FilterType::Triangle).to_rgb8()
    };

    let mut rgb = fitted.into_raw();
    if spec.blur_radius > 0 {
        let mut scratch = vec![0u8; rgb.len()];
        // 3 separable box passes with r ~= scaled_radius * 0.45 approximates Qt MultiEffect Gaussian blur.
        let r = (((spec.blur_radius as f64) * 0.42).round() as usize).clamp(1, 48);
        for _ in 0..3 {
            box_blur_rgb(&rgb, &mut scratch, buf_w as usize, buf_h as usize, r);
            std::mem::swap(&mut rgb, &mut scratch);
        }
    }

    let dim_factor = 1.0 - (spec.dim.clamp(0, 100) as f64) / 100.0;
    let sat_factor = (1.0 + spec.saturation).clamp(0.0, 2.5);
    let con_factor = (1.0 + spec.contrast).clamp(0.0, 2.5);
    let mut xrgb = vec![0u8; (buf_w as usize) * (buf_h as usize) * 4];
    for (i, chunk) in rgb.chunks_exact(3).enumerate() {
        let mut r = chunk[0] as f64 / 255.0;
        let mut g = chunk[1] as f64 / 255.0;
        let mut b = chunk[2] as f64 / 255.0;
        if (sat_factor - 1.0).abs() > 1e-3 {
            let luma = 0.2126 * r + 0.7152 * g + 0.0722 * b;
            r = luma + (r - luma) * sat_factor;
            g = luma + (g - luma) * sat_factor;
            b = luma + (b - luma) * sat_factor;
        }
        if (con_factor - 1.0).abs() > 1e-3 {
            r = (r - 0.5) * con_factor + 0.5;
            g = (g - 0.5) * con_factor + 0.5;
            b = (b - 0.5) * con_factor + 0.5;
        }
        r = (r * dim_factor).clamp(0.0, 1.0);
        g = (g * dim_factor).clamp(0.0, 1.0);
        b = (b * dim_factor).clamp(0.0, 1.0);
        let o = i * 4;
        // XRGB8888 little-endian: B, G, R, 0xFF
        xrgb[o] = (b * 255.0).round() as u8;
        xrgb[o + 1] = (g * 255.0).round() as u8;
        xrgb[o + 2] = (r * 255.0).round() as u8;
        xrgb[o + 3] = 255;
    }

    if fs::create_dir_all(&cache_dir).is_ok() {
        let tmp = cache_dir.join(format!(".{digest}-{}.tmp", std::process::id()));
        let mut blob = Vec::with_capacity(12 + xrgb.len());
        blob.extend_from_slice(BACKDROP_CACHE_MAGIC);
        blob.extend_from_slice(&buf_w.to_le_bytes());
        blob.extend_from_slice(&buf_h.to_le_bytes());
        blob.extend_from_slice(&xrgb);
        if fs::write(&tmp, &blob).is_ok() {
            let _ = fs::rename(&tmp, &cache_file);
            prune_backdrop_cache(&cache_dir);
        } else {
            let _ = fs::remove_file(&tmp);
        }
    }

    Ok((buf_w, buf_h, xrgb))
}

struct LayerHelperState {
    conn: WlConnection,
    registry_id: u32,
    compositor_id: u32,
    shm_id: u32,
    layer_shell_id: u32,
    viewporter_id: Option<u32>,
    xdg_output_mgr_id: Option<u32>,
    empty_region_id: u32,
    transparent_1x1: OwnedShm,
    outputs: HashMap<u32, OutputEntry>, // keyed by registry global_name
    desired: HashMap<String, SurfaceSpec>,
    live: HashMap<String, LiveSurface>,
    frame_callbacks: HashMap<u32, (String, f64)>, // cb_id -> (surface_key, committed_alpha)
}

impl LayerHelperState {
    fn connect() -> Result<Self> {
        let mut conn = WlConnection::connect()?;
        let (registry_id, globals) = conn.get_globals()?;

        let mut compositor_id = 0u32;
        let mut shm_id = 0u32;
        let mut layer_shell_id = 0u32;
        let mut viewporter_id = None;
        let mut xdg_output_mgr_id = None;
        let mut initial_outputs = Vec::new();

        for g in globals {
            match g.interface.as_str() {
                "wl_compositor" if compositor_id == 0 => {
                    compositor_id =
                        conn.bind_global(registry_id, g.name, "wl_compositor", g.version.min(4))?;
                }
                "wl_shm" if shm_id == 0 => {
                    shm_id = conn.bind_global(registry_id, g.name, "wl_shm", 1)?;
                }
                "zwlr_layer_shell_v1" if layer_shell_id == 0 => {
                    layer_shell_id = conn.bind_global(
                        registry_id,
                        g.name,
                        "zwlr_layer_shell_v1",
                        g.version.min(4),
                    )?;
                }
                "wp_viewporter" if viewporter_id.is_none() => {
                    viewporter_id =
                        Some(conn.bind_global(registry_id, g.name, "wp_viewporter", 1)?);
                }
                "zxdg_output_manager_v1" if xdg_output_mgr_id.is_none() => {
                    xdg_output_mgr_id = Some(conn.bind_global(
                        registry_id,
                        g.name,
                        "zxdg_output_manager_v1",
                        g.version.min(3),
                    )?);
                }
                "wl_output" => {
                    initial_outputs.push((g.name, g.version));
                }
                _ => {}
            }
        }

        if compositor_id == 0 || shm_id == 0 || layer_shell_id == 0 {
            bail!(
                "compositor missing required layer-helper globals (compositor={compositor_id}, shm={shm_id}, layer_shell={layer_shell_id})"
            );
        }

        let empty_region_id = conn.next_id();
        let mut rw = WlWriter::new();
        rw.u32(empty_region_id);
        conn.send(compositor_id, WL_COMPOSITOR_CREATE_REGION, rw)?;

        let transparent_1x1 = OwnedShm::create(
            &mut conn,
            shm_id,
            "alis-layer-1x1",
            1,
            1,
            WL_SHM_FORMAT_ARGB8888,
            &[0, 0, 0, 0],
        )?;

        let mut state = Self {
            conn,
            registry_id,
            compositor_id,
            shm_id,
            layer_shell_id,
            viewporter_id,
            xdg_output_mgr_id,
            empty_region_id,
            transparent_1x1,
            outputs: HashMap::new(),
            desired: HashMap::new(),
            live: HashMap::new(),
            frame_callbacks: HashMap::new(),
        };

        for (name, version) in initial_outputs {
            state.bind_output(name, version)?;
        }
        let events = state.conn.roundtrip()?;
        let stdout = io::stdout();
        let mut out = stdout.lock();
        for ev in events {
            state.handle_wl_event(&ev, &mut out)?;
        }
        Ok(state)
    }

    fn bind_output(&mut self, global_name: u32, version: u32) -> Result<()> {
        if self.outputs.contains_key(&global_name) {
            return Ok(());
        }
        let wl_output_id =
            self.conn
                .bind_global(self.registry_id, global_name, "wl_output", version.min(4))?;
        let xdg_output_id = if let Some(mgr) = self.xdg_output_mgr_id {
            let xid = self.conn.next_id();
            let mut w = WlWriter::new();
            w.u32(xid).u32(wl_output_id);
            self.conn.send(mgr, ZXDG_OUT_MGR_GET_OUTPUT, w)?;
            Some(xid)
        } else {
            None
        };
        self.outputs.insert(
            global_name,
            OutputEntry {
                global_name,
                wl_output_id,
                xdg_output_id,
                name: String::new(),
                width: 0,
                height: 0,
                logical_width: 0,
                logical_height: 0,
                scale: 1,
            },
        );
        Ok(())
    }

    fn find_output(&self, name: &str) -> Option<&OutputEntry> {
        if !name.is_empty() {
            if let Some(found) = self.outputs.values().find(|o| o.name == name) {
                return Some(found);
            }
            return None;
        }
        self.outputs.values().next()
    }

    fn emit_event(out: &mut io::StdoutLock<'_>, val: &serde_json::Value) -> Result<()> {
        let _ = writeln!(out, "{}", serde_json::to_string(val)?);
        let _ = out.flush();
        Ok(())
    }

    fn set_viewport_dest(conn: &WlConnection, vp_id: Option<u32>, w: u32, h: u32) -> Result<()> {
        // Non-zero wp_viewporter guard: NEVER pass 0 to wp_viewport::set_destination!
        if let Some(vp) = vp_id
            && w > 0
            && h > 0
        {
            let mut wtr = WlWriter::new();
            wtr.i32(w as i32).i32(h as i32);
            conn.send(vp, WP_VIEWPORT_SET_DESTINATION, wtr)?;
        }
        Ok(())
    }

    fn commit_veil_frame(
        conn: &mut WlConnection,
        viewporter_id: Option<u32>,
        shm_id: u32,
        live: &mut LiveSurface,
        frame_callbacks: &mut HashMap<u32, (String, f64)>,
    ) -> Result<()> {
        if !live.configured || live.configured_w == 0 || live.configured_h == 0 {
            return Ok(());
        }
        let eff_alpha = if live.spec.deferred || live.spec.alpha <= 0.002 {
            0.0
        } else {
            live.spec.alpha.clamp(0.0, 0.88)
        };
        let alpha_u8 = (eff_alpha * 255.0).round().clamp(0.0, 255.0) as u8;
        if live.veil_buffers.is_none() {
            let b0 = OwnedShm::create(
                conn,
                shm_id,
                "alis-veil-0",
                1,
                1,
                WL_SHM_FORMAT_ARGB8888,
                &[0, 0, 0, alpha_u8],
            )?;
            let b1 = OwnedShm::create(
                conn,
                shm_id,
                "alis-veil-1",
                1,
                1,
                WL_SHM_FORMAT_ARGB8888,
                &[0, 0, 0, alpha_u8],
            )?;
            live.veil_buffers = Some([b0, b1]);
            live.veil_slot = 0;
        }
        let slot = live.veil_slot;
        live.veil_slot = 1 - slot;
        let bufs = live.veil_buffers.as_mut().unwrap();
        let buf = &mut bufs[slot];
        buf.shm.as_mut_slice()[..4].copy_from_slice(&[0, 0, 0, alpha_u8]);

        let mut aw = WlWriter::new();
        aw.u32(buf.buf_id).i32(0).i32(0);
        conn.send(live.surface_id, WL_SURFACE_ATTACH, aw)?;

        if let Some(vp) = live.viewport_id
            && viewporter_id.is_some()
        {
            let mut vw = WlWriter::new();
            vw.i32(live.configured_w as i32)
                .i32(live.configured_h as i32);
            conn.send(vp, WP_VIEWPORT_SET_DESTINATION, vw)?;
        }

        let mut dw = WlWriter::new();
        dw.i32(0).i32(0).i32(1).i32(1);
        conn.send(live.surface_id, WL_SURFACE_DAMAGE_BUFFER, dw)?;

        let cb_id = conn.next_id();
        let mut fw = WlWriter::new();
        fw.u32(cb_id);
        conn.send(live.surface_id, WL_SURFACE_FRAME, fw)?;
        frame_callbacks.insert(cb_id, (live.id.clone(), eff_alpha));

        conn.send(live.surface_id, WL_SURFACE_COMMIT, WlWriter::new())?;
        live.pending_veil_alpha = None;
        Ok(())
    }

    fn commit_backdrop_frame(
        conn: &mut WlConnection,
        shm_id: u32,
        live: &mut LiveSurface,
        out: &mut io::StdoutLock<'_>,
    ) -> Result<()> {
        if !live.configured || live.configured_w == 0 || live.configured_h == 0 {
            return Ok(());
        }
        let sig = format!(
            "{}|{}x{}|b={}|d={}|s={:.3}|c={:.3}|f={}|bg={}",
            live.spec.image_path,
            live.configured_w,
            live.configured_h,
            live.spec.blur_radius,
            live.spec.dim,
            live.spec.saturation,
            live.spec.contrast,
            live.spec.fill_mode,
            live.spec.bg_color
        );
        if live.backdrop_sig != sig || live.backdrop_buf.is_none() {
            match render_backdrop_xrgb(&live.spec, live.configured_w, live.configured_h) {
                Ok((bw, bh, xrgb)) => {
                    let next_buf = OwnedShm::create(
                        conn,
                        shm_id,
                        "alis-backdrop",
                        bw,
                        bh,
                        WL_SHM_FORMAT_XRGB8888,
                        &xrgb,
                    )?;
                    let old_buf = live.backdrop_buf.replace(next_buf);
                    if let Some(old) = old_buf {
                        old.destroy(conn);
                    }
                    live.backdrop_sig = sig;
                }
                Err(err) => {
                    Self::emit_event(
                        out,
                        &json!({
                            "event": "fallback",
                            "id": live.id,
                            "reason": err.to_string(),
                        }),
                    )?;
                    return Ok(());
                }
            }
        }
        let Some(ref buf) = live.backdrop_buf else {
            return Ok(());
        };
        let mut aw = WlWriter::new();
        aw.u32(buf.buf_id).i32(0).i32(0);
        conn.send(live.surface_id, WL_SURFACE_ATTACH, aw)?;

        if let Some(vp) = live.viewport_id {
            let mut vw = WlWriter::new();
            vw.i32(live.configured_w as i32)
                .i32(live.configured_h as i32);
            conn.send(vp, WP_VIEWPORT_SET_DESTINATION, vw)?;
        }

        let mut dw = WlWriter::new();
        dw.i32(0)
            .i32(0)
            .i32(buf.width as i32)
            .i32(buf.height as i32);
        conn.send(live.surface_id, WL_SURFACE_DAMAGE_BUFFER, dw)?;
        conn.send(live.surface_id, WL_SURFACE_COMMIT, WlWriter::new())?;

        Self::emit_event(
            out,
            &json!({
                "event": "backdropReady",
                "id": live.id,
                "width": live.configured_w,
                "height": live.configured_h,
            }),
        )?;
        Ok(())
    }

    fn apply_surface_spec(&mut self, spec: SurfaceSpec, out: &mut io::StdoutLock<'_>) -> Result<()> {
        let id = spec.id.clone();
        self.desired.insert(id.clone(), spec.clone());
        self.reconcile_one(&id, out)
    }

    fn remove_surface(&mut self, id: &str) {
        self.desired.remove(id);
        self.frame_callbacks.retain(|_, (sid, _)| sid != id);
        if let Some(old) = self.live.remove(id) {
            old.destroy(&mut self.conn);
        }
    }

    fn reconcile_one(&mut self, id: &str, out: &mut io::StdoutLock<'_>) -> Result<()> {
        let Some(spec) = self.desired.get(id).cloned() else {
            return Ok(());
        };
        let should_map = spec.visible
            && (spec.kind != "reservation" || spec.thickness > 0);
        if !should_map {
            if let Some(old) = self.live.remove(id) {
                old.destroy(&mut self.conn);
            }
            return Ok(());
        }

        let Some(output) = self.find_output(&spec.output).cloned() else {
            // Output not discovered yet (or unplugged): keep in desired for hotplug.
            if let Some(old) = self.live.remove(id) {
                old.destroy(&mut self.conn);
            }
            return Ok(());
        };

        // Check if an existing live surface can be updated in place.
        let needs_recreate = match self.live.get(id) {
            None => true,
            Some(cur) => {
                cur.output_global_name != output.global_name
                    || cur.spec.kind != spec.kind
                    || cur.spec.namespace != spec.namespace
                    || cur.spec.layer != spec.layer
            }
        };

        if !needs_recreate {
            let live = self.live.get_mut(id).unwrap();
            match spec.kind.as_str() {
                "reservation" => {
                    let prev_edge = live.spec.edge.clone();
                    let prev_thick = live.spec.thickness;
                    let prev_ez = live.spec.exclusive_zone;
                    let prev_ign = live.spec.ignore_exclusion;
                    live.spec = spec.clone();
                    if prev_edge != spec.edge
                        || prev_thick != spec.thickness
                        || prev_ez != spec.exclusive_zone
                        || prev_ign != spec.ignore_exclusion
                    {
                        let (anchor, w, h) = reservation_anchor_and_size(&spec.edge, spec.thickness);
                        let ez = if spec.exclusive_zone > 0 {
                            spec.exclusive_zone
                        } else if spec.ignore_exclusion {
                            -1
                        } else {
                            0
                        };
                        let mut aw = WlWriter::new();
                        aw.u32(anchor);
                        self.conn
                            .send(live.layer_surface_id, ZWLR_LAYER_SURFACE_SET_ANCHOR, aw)?;
                        let mut sw = WlWriter::new();
                        sw.u32(w).u32(h);
                        self.conn
                            .send(live.layer_surface_id, ZWLR_LAYER_SURFACE_SET_SIZE, sw)?;
                        let mut ew = WlWriter::new();
                        ew.i32(ez);
                        self.conn.send(
                            live.layer_surface_id,
                            ZWLR_LAYER_SURFACE_SET_EXCLUSIVE_ZONE,
                            ew,
                        )?;
                        self.conn
                            .send(live.surface_id, WL_SURFACE_COMMIT, WlWriter::new())?;
                    }
                }
                "veil" => {
                    let prev_alpha = live.spec.alpha;
                    let prev_def = live.spec.deferred;
                    live.spec = spec.clone();
                    if (prev_alpha - spec.alpha).abs() > 1e-4 || prev_def != spec.deferred {
                        if live.configured {
                            Self::commit_veil_frame(
                                &mut self.conn,
                                self.viewporter_id,
                                self.shm_id,
                                live,
                                &mut self.frame_callbacks,
                            )?;
                        } else {
                            live.pending_veil_alpha = Some(spec.alpha);
                        }
                    }
                }
                "backdrop" => {
                    live.spec = spec.clone();
                    if live.configured {
                        Self::commit_backdrop_frame(&mut self.conn, self.shm_id, live, out)?;
                    }
                }
                _ => {}
            }
            return Ok(());
        }

        if let Some(old) = self.live.remove(id) {
            old.destroy(&mut self.conn);
        }

        // Create new wl_surface + wp_viewport + zwlr_layer_surface_v1
        let surface_id = self.conn.next_id();
        let mut sw = WlWriter::new();
        sw.u32(surface_id);
        self.conn
            .send(self.compositor_id, WL_COMPOSITOR_CREATE_SURFACE, sw)?;

        let viewport_id = if let Some(vpm) = self.viewporter_id {
            let vpid = self.conn.next_id();
            let mut vw = WlWriter::new();
            vw.u32(vpid).u32(surface_id);
            self.conn.send(vpm, WP_VIEWPORTER_GET_VIEWPORT, vw)?;
            Some(vpid)
        } else {
            None
        };

        let layer_surface_id = self.conn.next_id();
        let layer = parse_layer(&spec);
        let mut lsw = WlWriter::new();
        lsw.u32(layer_surface_id)
            .u32(surface_id)
            .u32(output.wl_output_id)
            .u32(layer)
            .string(&spec.namespace);
        self.conn
            .send(self.layer_shell_id, ZWLR_LAYER_SHELL_GET_LAYER_SURFACE, lsw)?;

        let (anchor, req_w, req_h, ez) = match spec.kind.as_str() {
            "reservation" => {
                let (a, w, h) = reservation_anchor_and_size(&spec.edge, spec.thickness);
                let ez = if spec.exclusive_zone > 0 {
                    spec.exclusive_zone
                } else if spec.ignore_exclusion {
                    -1
                } else {
                    0
                };
                (a, w, h, ez)
            }
            "veil" | "backdrop" => (
                ZWLR_ANCHOR_TOP | ZWLR_ANCHOR_BOTTOM | ZWLR_ANCHOR_LEFT | ZWLR_ANCHOR_RIGHT,
                0,
                0,
                -1,
            ),
            _ => (ZWLR_ANCHOR_TOP, 1, 1, 0),
        };

        let mut anw = WlWriter::new();
        anw.u32(anchor);
        self.conn
            .send(layer_surface_id, ZWLR_LAYER_SURFACE_SET_ANCHOR, anw)?;

        let mut szw = WlWriter::new();
        szw.u32(req_w).u32(req_h);
        self.conn
            .send(layer_surface_id, ZWLR_LAYER_SURFACE_SET_SIZE, szw)?;

        let mut ezw = WlWriter::new();
        ezw.i32(ez);
        self.conn
            .send(layer_surface_id, ZWLR_LAYER_SURFACE_SET_EXCLUSIVE_ZONE, ezw)?;

        let mut kbw = WlWriter::new();
        kbw.u32(0); // WlrKeyboardFocus.None
        self.conn.send(
            layer_surface_id,
            ZWLR_LAYER_SURFACE_SET_KEYBOARD_INTERACTIVITY,
            kbw,
        )?;

        // Empty wl_region guarantees 100% click-through pointer transparency.
        let mut irw = WlWriter::new();
        irw.u32(self.empty_region_id);
        self.conn
            .send(surface_id, WL_SURFACE_SET_INPUT_REGION, irw)?;

        // Initial bufferless commit to elicit configure event.
        self.conn
            .send(surface_id, WL_SURFACE_COMMIT, WlWriter::new())?;

        self.live.insert(
            id.to_string(),
            LiveSurface {
                id: id.to_string(),
                output_global_name: output.global_name,
                surface_id,
                layer_surface_id,
                viewport_id,
                configured: false,
                configured_w: 0,
                configured_h: 0,
                spec,
                veil_buffers: None,
                veil_slot: 0,
                pending_veil_alpha: None,
                backdrop_buf: None,
                backdrop_sig: String::new(),
            },
        );
        Ok(())
    }

    fn reconcile_all(&mut self, out: &mut io::StdoutLock<'_>) -> Result<()> {
        let ids: Vec<String> = self.desired.keys().cloned().collect();
        for id in ids {
            self.reconcile_one(&id, out)?;
        }
        Ok(())
    }

    fn handle_wl_event(&mut self, ev: &WlMessage, out: &mut io::StdoutLock<'_>) -> Result<()> {
        WlConnection::check_display_error(ev)?;

        // Frame callback completion (Veil commit ack)
        if ev.opcode == WL_CALLBACK_EVENT_DONE
            && let Some((surf_id, alpha)) = self.frame_callbacks.remove(&ev.object_id)
        {
            Self::emit_event(
                out,
                &json!({
                    "event": "frameCommitted",
                    "id": surf_id,
                    "alpha": alpha,
                }),
            )?;
            return Ok(());
        }

        // Dynamic registry hotplug / unplug
        if ev.object_id == self.registry_id {
            if ev.opcode == WL_REGISTRY_EVENT_GLOBAL {
                let mut r = WlReader::new(&ev.payload);
                let name = r.u32()?;
                let iface = r.string()?;
                let ver = r.u32()?;
                if iface == "wl_output" {
                    self.bind_output(name, ver)?;
                }
            } else if ev.opcode == WL_REGISTRY_EVENT_GLOBAL_REMOVE {
                let mut r = WlReader::new(&ev.payload);
                let name = r.u32()?;
                if self.outputs.remove(&name).is_some() {
                    let drop_ids: Vec<String> = self
                        .live
                        .iter()
                        .filter(|(_, s)| s.output_global_name == name)
                        .map(|(k, _)| k.clone())
                        .collect();
                    for id in drop_ids {
                        self.frame_callbacks.retain(|_, (sid, _)| sid != &id);
                        if let Some(old) = self.live.remove(&id) {
                            old.destroy(&mut self.conn);
                        }
                    }
                }
            }
            return Ok(());
        }

        // wl_output / zxdg_output events
        let mut output_named = false;
        for entry in self.outputs.values_mut() {
            if ev.object_id == entry.wl_output_id {
                match ev.opcode {
                    WL_OUTPUT_EV_MODE => {
                        let mut r = WlReader::new(&ev.payload);
                        let flags = r.u32()?;
                        let w = r.i32()?;
                        let h = r.i32()?;
                        if (flags & 1) != 0 {
                            entry.width = w;
                            entry.height = h;
                        }
                    }
                    WL_OUTPUT_EV_SCALE => {
                        let mut r = WlReader::new(&ev.payload);
                        entry.scale = r.i32()?.max(1);
                    }
                    WL_OUTPUT_EV_NAME => {
                        let mut r = WlReader::new(&ev.payload);
                        entry.name = r.string()?;
                        output_named = true;
                    }
                    _ => {}
                }
                break;
            }
            if entry.xdg_output_id == Some(ev.object_id) {
                match ev.opcode {
                    ZXDG_OUT_EV_LOGICAL_SIZE => {
                        let mut r = WlReader::new(&ev.payload);
                        entry.logical_width = r.i32()?;
                        entry.logical_height = r.i32()?;
                    }
                    ZXDG_OUT_EV_NAME => {
                        let mut r = WlReader::new(&ev.payload);
                        if entry.name.is_empty() {
                            entry.name = r.string()?;
                            output_named = true;
                        }
                    }
                    _ => {}
                }
                break;
            }
        }
        if output_named {
            self.reconcile_all(out)?;
            return Ok(());
        }

        // zwlr_layer_surface_v1 events
        let target_key = self
            .live
            .iter()
            .find(|(_, s)| s.layer_surface_id == ev.object_id)
            .map(|(k, _)| k.clone());

        if let Some(key) = target_key {
            match ev.opcode {
                ZWLR_LAYER_SURFACE_EVENT_CONFIGURE => {
                    let mut r = WlReader::new(&ev.payload);
                    let serial = r.u32()?;
                    let cfg_w = r.u32()?;
                    let cfg_h = r.u32()?;

                    let mut ack = WlWriter::new();
                    ack.u32(serial);
                    self.conn
                        .send(ev.object_id, ZWLR_LAYER_SURFACE_ACK_CONFIGURE, ack)?;

                    let output_fallback = self
                        .live
                        .get(&key)
                        .and_then(|s| self.outputs.get(&s.output_global_name))
                        .map(OutputEntry::eff_size)
                        .unwrap_or((1920, 1080));

                    let live = self.live.get_mut(&key).unwrap();
                    let (w, h) = match live.spec.kind.as_str() {
                        "reservation" => {
                            let (_, rw, rh) =
                                reservation_anchor_and_size(&live.spec.edge, live.spec.thickness);
                            let ew = if cfg_w > 0 {
                                cfg_w
                            } else if rw > 0 {
                                rw
                            } else {
                                output_fallback.0
                            };
                            let eh = if cfg_h > 0 {
                                cfg_h
                            } else if rh > 0 {
                                rh
                            } else {
                                output_fallback.1
                            };
                            (ew.max(1), eh.max(1))
                        }
                        _ => (
                            if cfg_w > 0 { cfg_w } else { output_fallback.0 }.max(1),
                            if cfg_h > 0 { cfg_h } else { output_fallback.1 }.max(1),
                        ),
                    };
                    live.configured = true;
                    live.configured_w = w;
                    live.configured_h = h;

                    match live.spec.kind.as_str() {
                        "reservation" => {
                            let mut aw = WlWriter::new();
                            aw.u32(self.transparent_1x1.buf_id).i32(0).i32(0);
                            self.conn.send(live.surface_id, WL_SURFACE_ATTACH, aw)?;
                            let vp = live.viewport_id;
                            Self::set_viewport_dest(&self.conn, vp, w, h)?;
                            let mut dw = WlWriter::new();
                            dw.i32(0).i32(0).i32(1).i32(1);
                            self.conn
                                .send(live.surface_id, WL_SURFACE_DAMAGE_BUFFER, dw)?;
                            self.conn
                                .send(live.surface_id, WL_SURFACE_COMMIT, WlWriter::new())?;
                        }
                        "veil" => {
                            Self::commit_veil_frame(
                                &mut self.conn,
                                self.viewporter_id,
                                self.shm_id,
                                live,
                                &mut self.frame_callbacks,
                            )?;
                        }
                        "backdrop" => {
                            Self::commit_backdrop_frame(&mut self.conn, self.shm_id, live, out)?;
                        }
                        _ => {}
                    }
                }
                ZWLR_LAYER_SURFACE_EVENT_CLOSED => {
                    if let Some(old) = self.live.remove(&key) {
                        old.destroy(&mut self.conn);
                    }
                }
                _ => {}
            }
        }
        Ok(())
    }

    fn destroy_all(mut self) {
        let all: Vec<LiveSurface> = self.live.drain().map(|(_, v)| v).collect();
        for s in all {
            s.destroy(&mut self.conn);
        }
        self.transparent_1x1.destroy(&mut self.conn);
    }
}

pub fn run(_args: LayerHelperArgs) -> Result<i32> {
    let mut state = LayerHelperState::connect()?;
    let stdout = io::stdout();
    let mut out = stdout.lock();
    LayerHelperState::emit_event(
        &mut out,
        &json!({
            "event": "ready",
            "viewporter": state.viewporter_id.is_some(),
            "outputs": state.outputs.values().map(|o| o.name.clone()).filter(|n| !n.is_empty()).collect::<Vec<_>>(),
        }),
    )?;

    let stdin_fd = io::stdin().as_raw_fd();
    let mut stdin_buf = Vec::<u8>::with_capacity(4096);
    let mut running = true;

    while running {
        let (wl_ready, stdin_ready, stdin_eof) = state.conn.poll_with_fd(stdin_fd, -1)?;
        if wl_ready {
            if !state.conn.has_buffered_message() {
                state.conn.read_available()?;
            }
            while let Some(ev) = state.conn.pop_message()? {
                state.handle_wl_event(&ev, &mut out)?;
            }
        }
        if stdin_ready {
            let mut tmp = [0u8; 4096];
            let n = unsafe {
                libc::read(stdin_fd, tmp.as_mut_ptr() as *mut libc::c_void, tmp.len())
            };
            if n < 0 {
                let err = std::io::Error::last_os_error();
                if err.kind() == io::ErrorKind::Interrupted {
                    continue;
                }
                break;
            }
            if n == 0 {
                break;
            }
            stdin_buf.extend_from_slice(&tmp[..n as usize]);
            while let Some(pos) = stdin_buf.iter().position(|&b| b == b'\n') {
                let line_bytes: Vec<u8> = stdin_buf.drain(..=pos).collect();
                let line = String::from_utf8_lossy(&line_bytes).trim().to_string();
                if line.is_empty() {
                    continue;
                }
                match serde_json::from_str::<HelperCommand>(&line) {
                    Ok(HelperCommand::Upsert(spec)) => {
                        if let Err(err) = state.apply_surface_spec(spec, &mut out) {
                            let _ = LayerHelperState::emit_event(
                                &mut out,
                                &json!({ "event": "error", "message": err.to_string() }),
                            );
                        }
                    }
                    Ok(HelperCommand::Remove { id }) => {
                        state.remove_surface(&id);
                    }
                    Ok(HelperCommand::Ping) => {
                        let _ = LayerHelperState::emit_event(&mut out, &json!({ "event": "pong" }));
                    }
                    Ok(HelperCommand::Quit) => {
                        running = false;
                        break;
                    }
                    Err(err) => {
                        let _ = LayerHelperState::emit_event(
                            &mut out,
                            &json!({ "event": "error", "message": format!("bad command: {err}") }),
                        );
                    }
                }
            }
        } else if stdin_eof {
            break;
        }
    }

    state.destroy_all();
    Ok(0)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_reservation_and_veil_json_commands() {
        let cmd: HelperCommand = serde_json::from_str(
            r#"{"op":"upsert","id":"res:eDP-1:top","kind":"reservation","output":"eDP-1","namespace":"alis:abyss-reservation-top","edge":"top","thickness":36,"exclusiveZone":36,"visible":true}"#,
        )
        .unwrap();
        match cmd {
            HelperCommand::Upsert(s) => {
                assert_eq!(s.id, "res:eDP-1:top");
                assert_eq!(s.thickness, 36);
                assert_eq!(parse_layer(&s), ZWLR_LAYER_TOP);
                assert_eq!(
                    reservation_anchor_and_size(&s.edge, s.thickness),
                    (ZWLR_ANCHOR_TOP | ZWLR_ANCHOR_LEFT | ZWLR_ANCHOR_RIGHT, 0, 36)
                );
            }
            _ => panic!("expected Upsert"),
        }

        let veil: HelperCommand = serde_json::from_str(
            r#"{"op":"upsert","id":"veil:eDP-1","kind":"veil","output":"eDP-1","namespace":"alis:anti-flashbang-veil","alpha":0.45,"deferred":false}"#,
        )
        .unwrap();
        match veil {
            HelperCommand::Upsert(s) => {
                assert_eq!(parse_layer(&s), ZWLR_LAYER_OVERLAY);
                assert!((s.alpha - 0.45).abs() < 1e-6);
            }
            _ => panic!("expected Upsert"),
        }
    }

    #[test]
    fn box_blur_preserves_uniform_image_and_smooths_impulse() {
        let uniform = vec![120u8; 8 * 8 * 3];
        let mut out = vec![0u8; uniform.len()];
        box_blur_rgb(&uniform, &mut out, 8, 8, 2);
        assert!(out.iter().all(|&v| v == 120));

        let mut impulse = vec![0u8; 9 * 9 * 3];
        let mut out2 = vec![0u8; impulse.len()];
        let center = (4 * 9 + 4) * 3;
        impulse[center] = 255;
        box_blur_rgb(&impulse, &mut out2, 9, 9, 1);
        assert!(out2[center] > 0 && out2[center] < 255);
        assert!(out2[(4 * 9 + 3) * 3] > 0);
    }

    #[test]
    fn normalizes_file_urls_and_argb_hex_colors() {
        assert_eq!(
            normalize_local_image_path("file:///home/user/My%20Wallpaper%20%C3%A9.png"),
            "/home/user/My Wallpaper é.png"
        );
        assert_eq!(parse_hex_rgb("#112233"), [0x11, 0x22, 0x33]);
        assert_eq!(parse_hex_rgb("#ff445566"), [0x44, 0x55, 0x66]);
    }
}
