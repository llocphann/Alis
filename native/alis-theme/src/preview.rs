use std::fs::{self, File};
use std::io::{self, BufRead, Write};
use std::os::unix::fs::MetadataExt;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::time::{SystemTime, UNIX_EPOCH};

use anyhow::{Context, Result, anyhow};
use serde_json::{Map, Value, json};
use sha2::{Digest, Sha256};

use crate::colortags::find_existing_thumbnail;
use crate::palette::{
    Palette, TerminalSettings, colors_contract, material_palette, palette_contract,
    palette_to_value, terminal_palette,
};
use crate::source::{
    auto_detect_scheme, image_seed, invert_hue, load_resized_image_fast, low_chroma,
};
use crate::{Args, Mode, Transparency, terminal_source};

const MEDIA_EXTS: &[&str] = &["mp4", "webm", "mkv", "avi", "mov"];

fn file_signature(path: &Path) -> Value {
    match fs::metadata(path) {
        Ok(meta) => json!([
            path.to_string_lossy(),
            meta.mtime_nsec() as i128 + (meta.mtime() as i128) * 1_000_000_000,
            meta.len(),
            meta.ino()
        ]),
        Err(_) => json!([path.to_string_lossy(), Value::Null]),
    }
}

fn is_valid_hex_color(value: &str) -> bool {
    let bytes = value.as_bytes();
    if bytes.first() != Some(&b'#') || (bytes.len() != 7 && bytes.len() != 9) {
        return false;
    }
    bytes[1..].iter().all(|b| b.is_ascii_hexdigit())
}

fn valid_palette(value: &Value) -> bool {
    let Some(obj) = value.as_object() else {
        return false;
    };
    ["background", "primary", "on_surface"].iter().all(|key| {
        obj.get(*key)
            .and_then(Value::as_str)
            .is_some_and(is_valid_hex_color)
    })
}

fn is_sha256_json_filename(name: &str) -> bool {
    name.len() == 69
        && name.ends_with(".json")
        && name.as_bytes()[..64]
            .iter()
            .all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

fn touch_file(path: &Path) {
    if let Ok(file) = File::options().write(true).open(path) {
        let _ = file.set_modified(SystemTime::now());
    }
}

fn default_cache_dir() -> PathBuf {
    if let Some(xdg) = std::env::var_os("XDG_CACHE_HOME")
        && !xdg.is_empty()
    {
        return PathBuf::from(xdg).join("quickshell/palette-preview");
    }
    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"));
    home.join(".cache/quickshell/palette-preview")
}

fn default_termscheme_path() -> Option<PathBuf> {
    if let Some(root) = std::env::var_os("ALIS_SHELL_ROOT") {
        let candidate = PathBuf::from(root).join("scripts/colors/terminal/scheme-base.json");
        if candidate.is_file() {
            return Some(candidate);
        }
    }
    if let Ok(exe) = std::env::current_exe() {
        for ancestor in exe.ancestors().skip(1).take(5) {
            let candidate = ancestor.join("scripts/colors/terminal/scheme-base.json");
            if candidate.is_file() {
                return Some(candidate);
            }
        }
    }
    None
}

fn option_f64(options: &Map<String, Value>, key: &str, default: f64) -> f64 {
    match options.get(key) {
        Some(Value::Number(n)) => n.as_f64().unwrap_or(default),
        Some(Value::String(s)) => s.parse::<f64>().unwrap_or(default),
        _ => default,
    }
}

fn option_bool(options: &Map<String, Value>, key: &str) -> bool {
    match options.get(key) {
        Some(Value::Bool(b)) => *b,
        Some(Value::String(s)) => s == "true" || s == "1",
        Some(Value::Number(n)) => n.as_i64().unwrap_or(0) != 0,
        _ => false,
    }
}

fn default_thumbnails_root() -> PathBuf {
    if let Some(xdg) = std::env::var_os("XDG_CACHE_HOME")
        && !xdg.is_empty()
    {
        return PathBuf::from(xdg).join("thumbnails");
    }
    let home = std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/tmp"));
    home.join(".cache/thumbnails")
}

fn fresh_thumbnail_for(
    raw_path: &Path,
    canonical_path: &Path,
    thumbnail: &Path,
    is_media_or_gif: bool,
    thumb_root: Option<&Path>,
) -> Option<PathBuf> {
    let check_candidate = |cand: &Path| -> Option<PathBuf> {
        if cand == canonical_path || cand == raw_path || !cand.is_file() {
            return None;
        }
        let Ok(thumb_meta) = fs::metadata(cand) else {
            return None;
        };
        if thumb_meta.len() == 0 {
            return None;
        }
        if is_media_or_gif {
            return Some(cand.to_path_buf());
        }
        let Ok(src_meta) = fs::metadata(canonical_path) else {
            return None;
        };
        let thumb_ns = thumb_meta.mtime_nsec() as i128 + (thumb_meta.mtime() as i128) * 1_000_000_000;
        let src_ns = src_meta.mtime_nsec() as i128 + (src_meta.mtime() as i128) * 1_000_000_000;
        if thumb_ns >= src_ns {
            Some(cand.to_path_buf())
        } else {
            None
        }
    };

    if let Some(found) = check_candidate(thumbnail) {
        return Some(found);
    }
    if let Some(root) = thumb_root {
        for p in [raw_path, canonical_path] {
            if let Some(s) = p.to_str() {
                let candidate = find_existing_thumbnail(s, root);
                if let Some(found) = check_candidate(&candidate) {
                    return Some(found);
                }
            }
        }
    }
    None
}

struct PreviewContext {
    exe_sig: Value,
    cache_dir: PathBuf,
    native_backend: String,
    thumb_root: Option<PathBuf>,
    termscheme_dark: Option<Palette>,
    termscheme_light: Option<Palette>,
}

impl PreviewContext {
    fn new() -> Result<Self> {
        let exe_sig = std::env::current_exe()
            .ok()
            .map(|p| file_signature(&p))
            .unwrap_or(Value::Null);
        let cache_dir = default_cache_dir();
        fs::create_dir_all(&cache_dir)?;
        let native_backend = std::env::var("ALIS_NATIVE_BACKEND").unwrap_or_default();
        let thumb_root = {
            let root = default_thumbnails_root();
            if root.is_dir() { Some(root) } else { None }
        };
        let termscheme_path = default_termscheme_path();
        let termscheme_dark = terminal_source(termscheme_path.as_deref(), true).ok().flatten();
        let termscheme_light = terminal_source(termscheme_path.as_deref(), false).ok().flatten();
        Ok(Self {
            exe_sig,
            cache_dir,
            native_backend,
            thumb_root,
            termscheme_dark,
            termscheme_light,
        })
    }
}

fn prune_preview_cache(cache_dir: &Path) {
    // Prune older entries beyond 32 while preserving non-matching files (e.g. keep.note).
    let mut entries: Vec<(i128, PathBuf)> = Vec::new();
    if let Ok(read_dir) = fs::read_dir(cache_dir) {
        for entry in read_dir.flatten() {
            let file_name = entry.file_name();
            let Some(name_str) = file_name.to_str() else {
                continue;
            };
            if !is_sha256_json_filename(name_str) {
                continue;
            }
            if let Ok(meta) = entry.metadata() {
                let mtime_ns = meta.mtime_nsec() as i128 + (meta.mtime() as i128) * 1_000_000_000;
                entries.push((mtime_ns, entry.path()));
            }
        }
    }
    entries.sort_by_key(|b| std::cmp::Reverse(b.0));
    for (_, stale_path) in entries.into_iter().skip(32) {
        let _ = fs::remove_file(stale_path);
    }
}

fn compute_preview_palette(
    raw_path: &Path,
    options_value: &Value,
    ctx: &PreviewContext,
) -> Result<(Value, bool)> {
    let path = fs::canonicalize(raw_path)
        .with_context(|| format!("resolve preview path {}", raw_path.display()))?;
    let mut options = options_value
        .as_object()
        .cloned()
        .ok_or_else(|| anyhow!("preview options must be a JSON object"))?;

    let thumbnail = options
        .remove("thumbnail")
        .and_then(|v| v.as_str().map(PathBuf::from))
        .unwrap_or_default();

    let ext = path
        .extension()
        .and_then(|e| e.to_str())
        .map(|s| s.to_ascii_lowercase())
        .unwrap_or_default();

    let is_media = MEDIA_EXTS.contains(&ext.as_str());
    let is_media_or_gif = is_media || ext == "gif";
    let thumb_candidate = fresh_thumbnail_for(
        raw_path,
        &path,
        &thumbnail,
        is_media_or_gif,
        ctx.thumb_root.as_deref(),
    );
    let source = thumb_candidate.clone().unwrap_or_else(|| path.clone());

    let key_payload = json!([
        1,
        file_signature(&path),
        file_signature(&source),
        Value::Object(options.clone()),
        &ctx.exe_sig,
        &ctx.native_backend,
    ]);
    let mut hasher = Sha256::new();
    hasher.update(serde_json::to_vec(&key_payload)?);
    let key = format!("{:x}", hasher.finalize());

    let cached_file = ctx.cache_dir.join(format!("{key}.json"));

    if let Ok(existing_text) = fs::read_to_string(&cached_file)
        && let Ok(existing_json) = serde_json::from_str::<Value>(&existing_text)
        && valid_palette(&existing_json)
    {
        touch_file(&cached_file);
        return Ok((existing_json, false));
    }

    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    let needs_temp_dir = source == path && (is_media || ext == "svg");
    let temp_dir = if needs_temp_dir {
        let dir = ctx
            .cache_dir
            .join(format!("palette-{}-{nonce}", std::process::id()));
        fs::create_dir_all(&dir)?;
        Some(dir)
    } else {
        None
    };

    let generation_result = (|| -> Result<Value> {
        let mut decode_source = source.clone();
        if let Some(ref dir) = temp_dir
            && is_media
        {
            let frame_path = dir.join("frame.jpg");
            let status = Command::new("ffmpeg")
                .args([
                    "-nostdin",
                    "-y",
                    "-threads",
                    "1",
                    "-i",
                    &path.to_string_lossy(),
                    "-threads",
                    "1",
                    "-vf",
                    "thumbnail=n=100",
                    "-frames:v",
                    "1",
                    "-update",
                    "1",
                    "-q:v",
                    "2",
                    &frame_path.to_string_lossy(),
                ])
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null())
                .status()
                .context("spawn ffmpeg for video preview")?;
            if !status.success() {
                return Err(anyhow!("ffmpeg exited with {status}"));
            }
            decode_source = frame_path;
        } else if let Some(ref dir) = temp_dir
            && ext == "svg"
        {
            let frame_path = dir.join("frame.png");
            let status = Command::new("magick")
                .env("MAGICK_THREAD_LIMIT", "1")
                .args(["-limit", "thread", "1"])
                .arg(format!("{}[0]", path.to_string_lossy()))
                .arg(&frame_path)
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null())
                .status()
                .context("spawn magick for svg preview")?;
            if !status.success() {
                return Err(anyhow!("magick exited with {status}"));
            }
            decode_source = frame_path;
        }

        let mode_str = options
            .get("mode")
            .and_then(Value::as_str)
            .unwrap_or("dark");
        let dark = !mode_str.eq_ignore_ascii_case("light");
        let scheme_opt = options
            .get("scheme")
            .and_then(Value::as_str)
            .unwrap_or("auto")
            .to_owned();
        let color_strength = option_f64(&options, "color-strength", 1.0);
        let term_saturation = option_f64(&options, "term_saturation", 0.65);
        let term_brightness = option_f64(&options, "term_brightness", 0.60);
        let harmony = option_f64(&options, "harmony", 0.40);
        let term_bg_brightness = option_f64(&options, "term_bg_brightness", 0.50);
        let harmonize_threshold = option_f64(&options, "harmonize_threshold", 100.0);
        let term_fg_boost = option_f64(&options, "term_fg_boost", 0.35);
        let soften = option_bool(&options, "soften");
        let invert = option_bool(&options, "invert-hue");

        let make_synth_args = |src_path: PathBuf| Args {
            path: Some(src_path),
            size: 128,
            color: None,
            mode: if dark { Mode::Dark } else { Mode::Light },
            scheme: scheme_opt.clone(),
            smart: false,
            transparency: Transparency::Opaque,
            termscheme: None,
            harmony,
            harmonize_threshold,
            term_fg_boost,
            term_saturation,
            term_brightness,
            term_bg_brightness,
            blend_bg_fg: true,
            cache: None,
            soften,
            debug: false,
            json_output: None,
            palette_output: None,
            app_palette_output: None,
            terminal_output: None,
            meta_output: None,
            scss_output: None,
            render_templates: None,
            color_strength,
            invert_hue: invert,
            grade_brightness: 0.0,
            grade_contrast: 1.0,
            grade_saturation: 1.0,
            grade_hue: 0.0,
            grade_vignette: 0.0,
            grade_tint_strength: 0.0,
            grade_tint_color: None,
            preview_options: None,
            least_busy_region: false,
        };

        let synth_args = make_synth_args(decode_source.clone());
        let extract_fast = |src_path: &Path| -> Result<(material_color_utils::utils::color_utils::Argb, String)> {
            let img = load_resized_image_fast(src_path, synth_args.size)?;
            let auto_scheme = auto_detect_scheme(&img).to_owned();
            let seed = image_seed(&img)?;
            let resolved_scheme = if synth_args.scheme == "auto" {
                auto_scheme
            } else {
                synth_args.scheme.clone()
            };
            Ok((seed, resolved_scheme))
        };
        let (source_seed, mut scheme) = match extract_fast(&decode_source) {
            Ok(res) => res,
            Err(_) if thumb_candidate.is_some() && !is_media => {
                // Corrupt or unreadable thumbnail: transparently fall back to the original image.
                extract_fast(&path)?
            }
            Err(err) => return Err(err),
        };
        if synth_args.smart && low_chroma(source_seed) {
            scheme = "neutral".into();
        }
        let scheme_seed = if synth_args.invert_hue {
            invert_hue(source_seed)
        } else {
            source_seed
        };

        let material = material_palette(
            scheme_seed,
            &scheme,
            dark,
            synth_args.soften,
            synth_args.color_strength,
        );
        let palette = palette_contract(&material);
        let source_terminal = if dark {
            ctx.termscheme_dark.as_ref()
        } else {
            ctx.termscheme_light.as_ref()
        };
        let terminal = terminal_palette(
            &material,
            source_terminal,
            dark,
            &TerminalSettings {
                harmony: synth_args.harmony,
                harmonize_threshold: synth_args.harmonize_threshold,
                fg_boost: synth_args.term_fg_boost,
                saturation: synth_args.term_saturation,
                brightness: synth_args.term_brightness,
                bg_brightness: synth_args.term_bg_brightness,
                soften: synth_args.soften,
                scheme_name: scheme,
            },
        );
        let colors = colors_contract(&palette, &terminal);
        let result = palette_to_value(&colors);
        if !valid_palette(&result) {
            return Err(anyhow!("theme backend returned an invalid preview palette"));
        }

        let temp_output = ctx
            .cache_dir
            .join(format!(".tmp-{}-{nonce}.json", std::process::id()));
        if let Err(err) = fs::write(&temp_output, serde_json::to_vec(&result)?) {
            let _ = fs::remove_file(&temp_output);
            return Err(err.into());
        }
        if let Err(err) = fs::rename(&temp_output, &cached_file) {
            let _ = fs::remove_file(&temp_output);
            return Err(err.into());
        }
        Ok(result)
    })();

    if let Some(dir) = temp_dir {
        let _ = fs::remove_dir_all(&dir);
    }
    let result = generation_result?;
    Ok((result, true))
}

pub fn run_preview_cache(raw_path: &Path, options_json: &str) -> Result<()> {
    let parsed_options: Value =
        serde_json::from_str(options_json).context("invalid preview options JSON")?;
    let ctx = PreviewContext::new()?;
    let (result, wrote_new) = compute_preview_palette(raw_path, &parsed_options, &ctx)?;
    {
        let mut out = io::stdout().lock();
        writeln!(out, "{}", serde_json::to_string(&result)?)?;
        let _ = out.flush();
    }
    if wrote_new {
        prune_preview_cache(&ctx.cache_dir);
    }
    Ok(())
}

// Persistent line-buffered preview worker (`alis-theme --preview-stdin`):
// avoids per-click process spawn + shell wrapper overhead while browsing wallpapers.
// Protocol:
//   stdin  line: {"serial":1,"path":"/abs/wall.png","options":{...}}
//   stdout line: {"serial":1,"ok":true,"palette":{...}}
pub fn run_preview_stdin() -> Result<()> {
    let ctx = PreviewContext::new()?;
    let stdin = io::stdin();
    let mut reader = io::BufReader::new(stdin.lock());
    let mut stdout = io::stdout().lock();
    let mut line = String::new();
    let mut dirty_writes: u32 = 0;

    loop {
        line.clear();
        let n = reader.read_line(&mut line)?;
        if n == 0 {
            break;
        }
        let trimmed = line.trim();
        if trimmed.is_empty() {
            continue;
        }
        if trimmed == "quit" || trimmed == "exit" {
            break;
        }
        let Ok(req) = serde_json::from_str::<Value>(trimmed) else {
            let _ = writeln!(stdout, "{}", json!({"serial": 0, "ok": false, "error": "invalid_json"}));
            let _ = stdout.flush();
            continue;
        };
        let serial = req.get("serial").and_then(Value::as_i64).unwrap_or(0);
        let cache_key = req.get("cacheKey").and_then(Value::as_str).unwrap_or("");
        let is_prefetch = req.get("prefetch").and_then(Value::as_bool).unwrap_or(false);
        let path_str = req.get("path").and_then(Value::as_str).unwrap_or("");
        let opts = req
            .get("options")
            .cloned()
            .unwrap_or_else(|| Value::Object(Map::new()));

        let resp = if path_str.is_empty() {
            json!({"serial": serial, "cacheKey": cache_key, "prefetch": is_prefetch, "ok": false, "error": "missing_path"})
        } else {
            match compute_preview_palette(Path::new(path_str), &opts, &ctx) {
                Ok((palette, wrote_new)) => {
                    if wrote_new {
                        dirty_writes = dirty_writes.saturating_add(1);
                    }
                    json!({"serial": serial, "cacheKey": cache_key, "prefetch": is_prefetch, "ok": true, "palette": palette})
                }
                Err(err) => {
                    json!({"serial": serial, "cacheKey": cache_key, "prefetch": is_prefetch, "ok": false, "error": err.to_string()})
                }
            }
        };
        writeln!(stdout, "{}", serde_json::to_string(&resp)?)?;
        stdout.flush()?;

        if dirty_writes >= 4 {
            prune_preview_cache(&ctx.cache_dir);
            dirty_writes = 0;
        }
    }

    if dirty_writes > 0 {
        prune_preview_cache(&ctx.cache_dir);
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn validates_palette_required_hex_colors() {
        assert!(valid_palette(&json!({
            "background": "#101214",
            "primary": "#80d0ff",
            "on_surface": "#e1e3e5"
        })));
        assert!(!valid_palette(&json!({
            "background": "not-a-color",
            "primary": "#80d0ff",
            "on_surface": "#e1e3e5"
        })));
        assert!(!valid_palette(&json!({"background": "#101214"})));
    }

    #[test]
    fn matches_sha256_json_filenames_only() {
        let valid = format!("{}.json", "a".repeat(64));
        assert!(is_sha256_json_filename(&valid));
        assert!(!is_sha256_json_filename("keep.note"));
        assert!(!is_sha256_json_filename("colors.json"));
    }
}
