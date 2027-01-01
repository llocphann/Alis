#![recursion_limit = "512"]

mod browser_bridge;
mod colortags;
mod cover_colors;
mod editors;
mod find_regions;
mod gowall;
mod imgops;
mod palette;
mod preview;
mod region;
mod sddm;
mod seed_cache;
mod source;
mod template;
mod thumbgen;

use std::fs;
use std::path::{Path, PathBuf};
use std::time::Instant;

use anyhow::{Context, Result, anyhow};
use clap::{Parser, ValueEnum};
use material_color_utils::utils::color_utils::Argb;
use serde_json::{Value, json};

use crate::palette::{
    Palette, TerminalSettings, build_app_palette, colors_contract, material_palette,
    palette_contract, palette_to_value, scss_output, terminal_palette,
};
use crate::sddm::sync_if_installed;
use crate::seed_cache::SeedCache;
use crate::source::{
    WallpaperGrading, apply_grading, auto_detect_scheme, color_seed, image_seed, invert_hue,
    load_resized_image, low_chroma,
};
use crate::template::{RenderRequest, render_templates};

#[derive(Debug, Clone, Copy, ValueEnum)]
pub(crate) enum Mode {
    Dark,
    Light,
}

#[derive(Debug, Clone, Copy, ValueEnum)]
pub(crate) enum Transparency {
    Opaque,
    Transparent,
}

#[derive(Debug, Parser)]
#[command(about = "Dormant Rust parity implementation of generate_colors_material.py")]
pub(crate) struct Args {
    #[arg(long)]
    pub(crate) path: Option<PathBuf>,

    #[arg(long, default_value_t = 128)]
    pub(crate) size: u32,

    #[arg(long)]
    pub(crate) color: Option<String>,

    #[arg(long, value_enum, default_value_t = Mode::Dark)]
    pub(crate) mode: Mode,

    #[arg(long, default_value = "vibrant")]
    pub(crate) scheme: String,

    #[arg(long)]
    pub(crate) smart: bool,

    #[arg(long, value_enum, default_value_t = Transparency::Opaque)]
    pub(crate) transparency: Transparency,

    #[arg(long)]
    pub(crate) termscheme: Option<PathBuf>,

    #[arg(long, default_value_t = 0.4)]
    pub(crate) harmony: f64,

    #[arg(long = "harmonize_threshold", default_value_t = 100.0)]
    pub(crate) harmonize_threshold: f64,

    #[arg(long = "term_fg_boost", default_value_t = 0.35)]
    pub(crate) term_fg_boost: f64,

    #[arg(long = "term_saturation", default_value_t = 0.65)]
    pub(crate) term_saturation: f64,

    #[arg(long = "term_brightness", default_value_t = 0.60)]
    pub(crate) term_brightness: f64,

    #[arg(long = "term_bg_brightness", default_value_t = 0.50)]
    pub(crate) term_bg_brightness: f64,

    #[arg(long = "blend_bg_fg")]
    pub(crate) blend_bg_fg: bool,

    #[arg(long)]
    pub(crate) cache: Option<PathBuf>,

    #[arg(long)]
    pub(crate) soften: bool,

    #[arg(long)]
    pub(crate) debug: bool,

    #[arg(long = "json-output")]
    pub(crate) json_output: Option<PathBuf>,

    #[arg(long = "palette-output")]
    pub(crate) palette_output: Option<PathBuf>,

    #[arg(long = "app-palette-output")]
    pub(crate) app_palette_output: Option<PathBuf>,

    #[arg(long = "terminal-output")]
    pub(crate) terminal_output: Option<PathBuf>,

    #[arg(long = "meta-output")]
    pub(crate) meta_output: Option<PathBuf>,

    #[arg(long = "scss-output")]
    pub(crate) scss_output: Option<PathBuf>,

    #[arg(long = "render-templates")]
    pub(crate) render_templates: Option<PathBuf>,

    #[arg(long = "color-strength", default_value_t = 1.0)]
    pub(crate) color_strength: f64,

    #[arg(long = "invert-hue")]
    pub(crate) invert_hue: bool,

    #[arg(long = "grade-brightness", default_value_t = 0.0, allow_hyphen_values = true)]
    pub(crate) grade_brightness: f64,

    #[arg(long = "grade-contrast", default_value_t = 1.0, allow_hyphen_values = true)]
    pub(crate) grade_contrast: f64,

    #[arg(long = "grade-saturation", default_value_t = 1.0, allow_hyphen_values = true)]
    pub(crate) grade_saturation: f64,

    #[arg(long = "grade-hue", default_value_t = 0.0, allow_hyphen_values = true)]
    pub(crate) grade_hue: f64,

    #[arg(long = "grade-vignette", default_value_t = 0.0, allow_hyphen_values = true)]
    pub(crate) grade_vignette: f64,

    #[arg(long = "grade-tint-strength", default_value_t = 0.0, allow_hyphen_values = true)]
    pub(crate) grade_tint_strength: f64,

    #[arg(long = "grade-tint-color")]
    pub(crate) grade_tint_color: Option<String>,

    #[arg(long = "preview-options")]
    pub(crate) preview_options: Option<String>,

    #[arg(long = "least-busy-region")]
    pub(crate) least_busy_region: bool,
}

impl Args {
    pub(crate) fn grading(&self) -> Result<WallpaperGrading> {
        WallpaperGrading::from_params(
            self.grade_brightness,
            self.grade_contrast,
            self.grade_saturation,
            self.grade_hue,
            self.grade_vignette,
            self.grade_tint_strength,
            self.grade_tint_color.as_deref(),
        )
    }
}

fn write_text(path: &Path, content: &str) -> Result<()> {
    if fs::read(path)
        .ok()
        .is_some_and(|existing| existing == content.as_bytes())
    {
        return Ok(());
    }
    if let Some(parent) = path.parent().filter(|p| !p.as_os_str().is_empty()) {
        fs::create_dir_all(parent)?;
    }
    fs::write(path, content).with_context(|| format!("write {}", path.display()))
}

fn write_json(path: &Path, value: &Value) -> Result<()> {
    write_text(path, &(serde_json::to_string_pretty(value)? + "\n"))
}

pub(crate) fn terminal_source(path: Option<&Path>, dark: bool) -> Result<Option<Palette>> {
    let Some(path) = path else {
        return Ok(None);
    };
    let value: Value = serde_json::from_str(&fs::read_to_string(path)?)?;
    let key = if dark { "dark" } else { "light" };
    let object = value
        .get(key)
        .and_then(Value::as_object)
        .ok_or_else(|| anyhow!("termscheme_missing_{key}"))?;
    Ok(Some(
        object
            .iter()
            .filter_map(|(key, value)| value.as_str().map(|value| (key.clone(), value.to_owned())))
            .collect(),
    ))
}

pub(crate) fn resolve_seed(args: &Args) -> Result<(Argb, String, Option<PathBuf>, String)> {
    if let Some(path) = &args.path {
        let grading = args.grading()?;
        let grading_key = grading.cache_key();
        // Hash the actual image bytes: path + size + mtime is not sufficient
        // when a wallpaper is replaced in-place. A failed lookup must never
        // stop a normal decode or alter the palette.
        let cache_started = Instant::now();
        let cache = SeedCache::prepare(path, args.size, grading_key.as_deref());
        let profile = std::env::var("ALIS_THEME_PROFILE").as_deref() == Ok("1");
        if let Some(ref cache) = cache
            && let Some((seed, auto_scheme)) = cache.lookup()
        {
            if profile {
                eprintln!(
                    "[THEME-PERF-04] scope=rust stage=seed_cache_hit ms={:.3}",
                    cache_started.elapsed().as_secs_f64() * 1000.0
                );
            }
            let scheme = if args.scheme == "auto" {
                auto_scheme
            } else {
                args.scheme.clone()
            };
            return Ok((seed, scheme, Some(path.clone()), "image".into()));
        }
        if profile {
            eprintln!(
                "[THEME-PERF-04] scope=rust stage=seed_cache_miss ms={:.3}",
                cache_started.elapsed().as_secs_f64() * 1000.0
            );
        }
        let mut image = load_resized_image(path, args.size)?;
        if grading.is_active() {
            image = apply_grading(&image, &grading);
        }
        let scheme_started = Instant::now();
        let auto_scheme = auto_detect_scheme(&image).to_owned();
        if profile && args.scheme == "auto" {
            eprintln!(
                "[THEME-PERF-04] scope=rust stage=scheme_auto ms={:.3}",
                scheme_started.elapsed().as_secs_f64() * 1000.0
            );
        }
        let seed = image_seed(&image)?;
        if let Some(cache) = cache {
            cache.store(seed, &auto_scheme);
        }
        let scheme = if args.scheme == "auto" {
            auto_scheme
        } else {
            args.scheme.clone()
        };
        return Ok((seed, scheme, Some(path.clone()), "image".into()));
    }
    if let Some(color) = &args.color {
        return Ok((
            color_seed(color)?,
            args.scheme.clone(),
            None,
            "color".into(),
        ));
    }
    Err(anyhow!("one_of_path_or_color_is_required"))
}

fn main() -> Result<()> {
    let raw_args: Vec<String> = std::env::args().collect();
    if let Some(first) = raw_args.get(1).map(String::as_str) {
        match first {
            "--browser-bridge" => return browser_bridge::run_browser_bridge(&raw_args[2..]),
            "--color-tags" => return colortags::run_color_tags(&raw_args[2..]),
            "--cover-colors" => return cover_colors::run_cover_colors(&raw_args[2..]),
            "--find-regions" => return find_regions::run_find_regions(&raw_args[2..]),
            "--gowall" => return gowall::run_gowall(&raw_args[2..]),
            "--image" => return imgops::run_image(&raw_args[2..]),
            "--preview-stdin" => return preview::run_preview_stdin(),
            "--thumbgen" => return thumbgen::run_thumbgen(&raw_args[2..]),
            "--vscode-theme" => return editors::run_vscode_theme(&raw_args[2..]),
            "--opencode-theme" => return editors::run_opencode_theme(&raw_args[2..]),
            "--zed-theme" => return editors::run_zed_theme(&raw_args[2..]),
            "--codex-theme" => return editors::run_codex_theme(&raw_args[2..]),
            "--claude-theme" => return editors::run_claude_theme(&raw_args[2..]),
            _ => {}
        }
    }
    if raw_args
        .iter()
        .skip(1)
        .any(|arg| arg == "--least-busy-region")
    {
        let region_args = region::parse_region_args(&raw_args[1..])?;
        return region::run_region(&region_args);
    }

    let args = Args::parse();
    if let Some(preview_opts) = &args.preview_options {
        let path = args
            .path
            .as_deref()
            .ok_or_else(|| anyhow!("--preview-options requires --path"))?;
        return preview::run_preview_cache(path, preview_opts);
    }
    let profile = std::env::var("ALIS_THEME_PROFILE").as_deref() == Ok("1");
    let total_started = Instant::now();
    let seed_started = Instant::now();
    let dark = matches!(args.mode, Mode::Dark);
    let transparent = matches!(args.transparency, Transparency::Transparent);

    let (source_seed, mut scheme, source_path, source_kind) = resolve_seed(&args)?;
    if source_kind == "image" && args.smart && low_chroma(source_seed) {
        scheme = "neutral".into();
    }
    if profile {
        eprintln!(
            "[THEME-PERF-04] scope=rust stage=seed_extract ms={:.3}",
            seed_started.elapsed().as_secs_f64() * 1000.0
        );
    }
    let palette_started = Instant::now();
    let scheme_seed = if args.invert_hue {
        invert_hue(source_seed)
    } else {
        source_seed
    };

    if source_kind == "image"
        && let Some(cache) = &args.cache
    {
        write_text(cache, &source_seed.to_hex())?;
    }

    let material = material_palette(scheme_seed, &scheme, dark, args.soften, args.color_strength);
    let palette = palette_contract(&material);
    let app_palette = build_app_palette(&palette);
    let source_terminal = terminal_source(args.termscheme.as_deref(), dark)?;
    let terminal = terminal_palette(
        &material,
        source_terminal.as_ref(),
        dark,
        &TerminalSettings {
            harmony: args.harmony,
            harmonize_threshold: args.harmonize_threshold,
            fg_boost: args.term_fg_boost,
            saturation: args.term_saturation,
            brightness: args.term_brightness,
            bg_brightness: args.term_bg_brightness,
            soften: args.soften,
            scheme_name: scheme.clone(),
        },
    );
    let colors = colors_contract(&palette, &terminal);
    let scss = scss_output(&material, &terminal, dark, transparent);
    if profile {
        eprintln!(
            "[THEME-PERF-04] scope=rust stage=palette_build ms={:.3}",
            palette_started.elapsed().as_secs_f64() * 1000.0
        );
    }
    let output_started = Instant::now();

    if let Some(path) = &args.scss_output {
        write_text(path, &scss)?;
    }
    if let Some(path) = &args.json_output {
        write_json(path, &palette_to_value(&colors))?;
    }
    if let Some(path) = &args.palette_output {
        write_json(path, &palette_to_value(&palette))?;
    }
    if let Some(path) = &args.app_palette_output {
        write_json(path, &palette_to_value(&app_palette))?;
    }
    if let Some(path) = &args.terminal_output {
        write_json(path, &palette_to_value(&terminal))?;
    }
    if let Some(path) = &args.meta_output {
        let meta = json!({
            "source": source_kind,
            "source_path": source_path.as_ref().map(|path| path.to_string_lossy().into_owned()),
            "seed_color": source_seed.to_hex(),
            "mode": if dark { "dark" } else { "light" },
            "scheme": scheme,
            "transparent": transparent,
            "soften": args.soften,
            "term_harmony": args.harmony,
            "term_saturation": args.term_saturation,
            "term_brightness": args.term_brightness,
            "term_bg_brightness": args.term_bg_brightness,
            "term_fg_boost": args.term_fg_boost,
            "harmonize_threshold": args.harmonize_threshold,
            "color_strength": args.color_strength,
            "blend_bg_fg": args.blend_bg_fg,
            "generated_by": "alis-theme"
        });
        write_json(path, &meta)?;
    }

    if profile {
        eprintln!(
            "[THEME-PERF-04] scope=rust stage=output_write ms={:.3}",
            output_started.elapsed().as_secs_f64() * 1000.0
        );
    }

    if let Some(template_dir) = args.render_templates.as_deref() {
        let managed_outputs = [
            args.json_output.clone(),
            args.palette_output.clone(),
            args.app_palette_output.clone(),
            args.terminal_output.clone(),
            args.meta_output.clone(),
            args.scss_output.clone(),
        ];
        let template_started = Instant::now();
        let rendered = render_templates(RenderRequest {
            template_dir,
            managed_outputs: &managed_outputs,
            scheme_seed,
            source_seed,
            scheme: &scheme,
            dark_mode: dark,
            soften: args.soften,
            current_material: &material,
            current_app_palette: &app_palette,
            image: source_path.as_deref(),
        })?;
        if profile {
            eprintln!(
                "[THEME-PERF-04] scope=rust stage=template_render ms={:.3}",
                template_started.elapsed().as_secs_f64() * 1000.0
            );
        }
        if rendered > 0 && std::env::var_os("ALIS_THEME_SKIP_SDDM_SYNC").is_none() {
            let sddm_started = Instant::now();
            if let Err(error) = sync_if_installed(&app_palette) {
                eprintln!("[sddm-pixel] Native sync failed: {error:#}");
            }
            if profile {
                eprintln!(
                    "[THEME-PERF-04] scope=rust stage=sddm_sync ms={:.3}",
                    sddm_started.elapsed().as_secs_f64() * 1000.0
                );
            }
        }
    }

    if profile {
        eprintln!(
            "[THEME-PERF-04] scope=rust stage=total ms={:.3}",
            total_started.elapsed().as_secs_f64() * 1000.0
        );
    }
    if args.debug {
        eprintln!(
            "alis-theme: seed={} mode={} scheme={} material_roles={} terminal_roles={}",
            source_seed.to_hex(),
            if dark { "dark" } else { "light" },
            scheme,
            material.len(),
            terminal.len()
        );
    } else {
        print!("{scss}");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn metadata_source_selection_requires_input() {
        let parsed = Args::try_parse_from(["alis-theme", "--color", "#4181EE"]);
        assert!(parsed.is_ok());
    }

    #[test]
    fn underscore_terminal_flags_match_python_cli() {
        let parsed = Args::try_parse_from([
            "alis-theme",
            "--color",
            "#4181EE",
            "--term_saturation",
            "0.7",
            "--term_brightness",
            "0.6",
            "--term_bg_brightness",
            "0.5",
            "--term_fg_boost",
            "0.3",
            "--harmonize_threshold",
            "90",
        ])
        .unwrap();
        assert_eq!(parsed.term_saturation, 0.7);
        assert_eq!(parsed.harmonize_threshold, 90.0);
    }

    #[test]
    fn negative_grading_flags_parse_cleanly() {
        let parsed = Args::try_parse_from([
            "alis-theme",
            "--path",
            "/tmp/test.png",
            "--grade-brightness",
            "-0.12",
            "--grade-contrast",
            "1.22",
            "--grade-saturation",
            "0.08",
            "--grade-hue",
            "-35",
            "--grade-vignette",
            "0.34",
            "--grade-tint-strength",
            "0.2",
            "--grade-tint-color",
            "#4488cc",
        ])
        .unwrap();
        let grading = parsed.grading().unwrap();
        assert!(grading.is_active());
        assert!((grading.brightness - (-0.12)).abs() < 1e-9);
        assert!((grading.hue_deg - (-35.0)).abs() < 1e-9);
        assert!((grading.saturation - 0.08).abs() < 1e-9);
        assert_eq!(grading.tint_hex.as_deref(), Some("#4488CC"));
    }
}
