use std::collections::{BTreeMap, BTreeSet, HashMap, HashSet};
use std::fs;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::OnceLock;

use anyhow::{Context, Result, anyhow, bail};
use clap::Subcommand;
use kdl::KdlDocument;
use regex::Regex;
use serde_json::{Map, Value, json};

macro_rules! cached_regex {
    ($pattern:expr) => {{
        static RE: OnceLock<Regex> = OnceLock::new();
        RE.get_or_init(|| Regex::new($pattern).expect("valid static regex"))
    }};
}

const DEFAULT_NIRI_FILES: &[&str] = &[
    "config.kdl",
    "config.d/10-input-and-cursor.kdl",
    "config.d/20-layout-and-overview.kdl",
    "config.d/30-window-rules.kdl",
    "config.d/40-environment.kdl",
    "config.d/50-startup.kdl",
    "config.d/60-animations.kdl",
    "config.d/70-binds.kdl",
    "config.d/80-layer-rules.kdl",
    "config.d/90-user-extra.kdl",
];

const BACKDROP_SHADOW_OVERRIDE_START: &str = "// >>> alis-backdrop-only >>>";
const BACKDROP_SHADOW_OVERRIDE_END: &str = "// <<< alis-backdrop-only <<<";
const ABYSS_LIQUID_TRANSITION_MARKER: &str = "alis:window-transition=abyss-liquid";
const FADE_TRANSITION_MARKER: &str = "alis:window-transition=fade";
const ABYSS_LIQUID_OPEN_SHADER: &str =
    include_str!("../../../defaults/niri/shaders/abyss-liquid-open.glsl");
const ABYSS_LIQUID_CLOSE_SHADER: &str =
    include_str!("../../../defaults/niri/shaders/abyss-liquid-close.glsl");
const FADE_OPEN_SHADER: &str = include_str!("../../../defaults/niri/shaders/fade-open.glsl");
const FADE_CLOSE_SHADER: &str = include_str!("../../../defaults/niri/shaders/fade-close.glsl");

const ANIMATION_TYPES: &[&str] = &[
    "workspace-switch",
    "window-open",
    "window-close",
    "horizontal-view-movement",
    "window-movement",
    "window-resize",
    "config-notification-open-close",
    "exit-confirmation-open-close",
    "screenshot-ui-open",
    "overview-open-close",
    "recent-windows-close",
];

#[derive(Debug, Subcommand)]
pub enum NiriCommand {
    Outputs,
    ApplyOutput {
        name: String,
        #[arg(required = true)]
        changes: Vec<String>,
    },
    PersistOutput {
        name: String,
        #[arg(required = true)]
        changes: Vec<String>,
    },
    PersistLayout {
        layout: String,
    },
    EnsureMirrorRule,
    GetInput,
    GetHotCorners,
    GetLayout,
    GetAnimations,
    GetWindowRules,
    ListCursorThemes,
    SyncCursor,
    Validate,
    DetectCustomizations {
        #[arg(long)]
        defaults_dir: Option<PathBuf>,
    },
    SyncBackdropOverviewShadow {
        mode: String,
    },
    Set {
        section: String,
        key: String,
        #[arg(allow_hyphen_values = true)]
        value: String,
    },
    GetBinds,
    SetBind {
        key_combo: String,
        action: String,
        #[arg(long)]
        options: Option<String>,
        #[arg(long)]
        replace: Option<String>,
    },
    RemoveBind {
        key_combo: String,
    },
}

pub struct Outcome {
    pub value: Value,
    pub code: i32,
}

impl Outcome {
    fn ok(value: Value) -> Self {
        Self { value, code: 0 }
    }

    fn code(value: Value, code: i32) -> Self {
        Self { value, code }
    }
}

pub fn run(command: NiriCommand) -> Result<Outcome> {
    match command {
        NiriCommand::Outputs => outputs(),
        NiriCommand::ApplyOutput { name, changes } => apply_output(&name, &changes),
        NiriCommand::PersistOutput { name, changes } => persist_output(&name, &changes),
        NiriCommand::PersistLayout { layout } => persist_layout(&layout),
        NiriCommand::EnsureMirrorRule => ensure_mirror_rule(),
        NiriCommand::GetInput => get_input(),
        NiriCommand::GetHotCorners => get_hot_corners(),
        NiriCommand::GetLayout => get_layout(),
        NiriCommand::GetAnimations => get_animations(),
        NiriCommand::GetWindowRules => get_window_rules(),
        NiriCommand::ListCursorThemes => list_cursor_themes(),
        NiriCommand::SyncCursor => sync_cursor(),
        NiriCommand::Validate => validate(),
        NiriCommand::DetectCustomizations { defaults_dir } => {
            detect_customizations(defaults_dir.as_deref())
        }
        NiriCommand::SyncBackdropOverviewShadow { mode } => sync_backdrop_shadow(&mode),
        NiriCommand::Set {
            section,
            key,
            value,
        } => set_value(&section, &key, &value),
        NiriCommand::GetBinds => get_binds(),
        NiriCommand::SetBind {
            key_combo,
            action,
            options,
            replace,
        } => set_bind(
            &key_combo,
            &action,
            options.as_deref().unwrap_or(""),
            replace.as_deref().unwrap_or(""),
        ),
        NiriCommand::RemoveBind { key_combo } => remove_bind(&key_combo),
    }
}

fn home_dir() -> PathBuf {
    std::env::var_os("HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from("/"))
}

fn config_dir() -> PathBuf {
    std::env::var_os("XDG_CONFIG_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".config"))
        .join("niri")
}

fn root_config() -> PathBuf {
    config_dir().join("config.kdl")
}

fn parse_include_directive(line: &str) -> Option<String> {
    let clean = strip_line_comments(line);
    let mut trimmed = clean.trim();
    if let Some(without_semi) = trimmed.strip_suffix(';') {
        trimmed = without_semi.trim();
    }
    let after_kw = trimmed.strip_prefix("include")?;
    if !after_kw.starts_with([' ', '\t']) {
        return None;
    }
    let opt_re = cached_regex!(r"\boptional\s*=\s*(?:true|false)\b");
    let stripped_opt = opt_re.replace_all(after_kw, " ");
    let rest = stripped_opt.trim();
    let str_re = cached_regex!(r#"^"((?:\\.|[^"\\])*)"$"#);
    let caps = str_re.captures(rest)?;
    Some(
        caps[1]
            .replace("\\\"", "\"")
            .replace("\\\\", "\\"),
    )
}

fn root_includes(relative: &str) -> bool {
    let Ok(content) = fs::read_to_string(root_config()) else {
        return false;
    };
    content
        .lines()
        .any(|line| parse_include_directive(line).as_deref() == Some(relative))
}

fn resolve_section_file(relative: &str) -> PathBuf {
    let modular = config_dir().join(relative);
    if modular.exists() && root_includes(relative) {
        modular
    } else if root_config().exists() {
        root_config()
    } else {
        modular
    }
}

fn run_process(program: &str, args: &[String]) -> Result<(String, i32)> {
    let output = Command::new(program)
        .args(args)
        .output()
        .with_context(|| format!("run {program}"))?;
    let mut text = String::from_utf8_lossy(&output.stdout).into_owned();
    text.push_str(&String::from_utf8_lossy(&output.stderr));
    Ok((text.trim().to_owned(), output.status.code().unwrap_or(1)))
}

fn run_niri(args: &[&str]) -> Result<(String, i32)> {
    run_process(
        "niri",
        &std::iter::once("msg".to_owned())
            .chain(args.iter().map(|value| (*value).to_owned()))
            .collect::<Vec<_>>(),
    )
}

fn raw_string_start(bytes: &[u8], i: usize) -> Option<(usize, usize)> {
    if bytes.get(i).copied() != Some(b'r') {
        return None;
    }
    if i > 0 {
        let prev = bytes[i - 1];
        if prev.is_ascii_alphanumeric() || prev == b'_' || prev == b'-' {
            return None;
        }
    }
    let mut j = i + 1;
    while j < bytes.len() && bytes[j] == b'#' {
        j += 1;
    }
    if j < bytes.len() && bytes[j] == b'"' {
        Some((j - (i + 1), j + 1))
    } else {
        None
    }
}

fn raw_string_end(bytes: &[u8], i: usize, hashes: usize) -> bool {
    if bytes.get(i).copied() != Some(b'"') || i + 1 + hashes > bytes.len() {
        return false;
    }
    bytes[i + 1..i + 1 + hashes].iter().all(|b| *b == b'#')
}

fn kdl_structural_view(content: &str) -> String {
    let bytes = content.as_bytes();
    let mut out = String::with_capacity(content.len());
    let mut quoted = false;
    let mut escaped = false;
    let mut raw_hashes: Option<usize> = None;
    let mut line_comment = false;
    let mut block_comment_depth: usize = 0;
    let mut i = 0usize;

    while i < bytes.len() {
        let byte = bytes[i];
        if line_comment {
            if byte == b'\n' {
                line_comment = false;
                out.push('\n');
            } else {
                out.push(' ');
            }
            i += 1;
        } else if block_comment_depth > 0 {
            if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
                block_comment_depth += 1;
                out.push_str("  ");
                i += 2;
            } else if byte == b'*' && i + 1 < bytes.len() && bytes[i + 1] == b'/' {
                block_comment_depth -= 1;
                out.push_str("  ");
                i += 2;
            } else {
                out.push(if byte == b'\n' { '\n' } else { ' ' });
                i += 1;
            }
        } else if let Some(hashes) = raw_hashes {
            if raw_string_end(bytes, i, hashes) {
                for _ in 0..1 + hashes {
                    out.push(' ');
                }
                i += 1 + hashes;
                raw_hashes = None;
            } else {
                out.push(if byte == b'\n' { '\n' } else { ' ' });
                i += 1;
            }
        } else if quoted {
            if escaped {
                escaped = false;
            } else if byte == b'\\' {
                escaped = true;
            } else if byte == b'"' {
                quoted = false;
            }
            out.push(if byte == b'\n' { '\n' } else { ' ' });
            i += 1;
        } else if let Some((hashes, next_i)) = raw_string_start(bytes, i) {
            raw_hashes = Some(hashes);
            for _ in i..next_i {
                out.push(' ');
            }
            i = next_i;
        } else if byte == b'"' {
            quoted = true;
            out.push(' ');
            i += 1;
        } else if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'/' {
            line_comment = true;
            out.push(' ');
            i += 1;
        } else if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
            block_comment_depth = 1;
            out.push_str("  ");
            i += 2;
        } else {
            let ch = content[i..].chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
        }
    }
    out
}

fn preceded_by_keyword(content: &str, quote_index: usize, keyword: &str) -> bool {
    let bytes = content.as_bytes();
    let mut j = quote_index;
    while j > 0 && (bytes[j - 1] == b' ' || bytes[j - 1] == b'\t') {
        j -= 1;
    }
    let end = j;
    if end < keyword.len() {
        return false;
    }
    let start = end - keyword.len();
    if &bytes[start..end] != keyword.as_bytes() {
        return false;
    }
    if start > 0 {
        let prev = bytes[start - 1];
        if prev.is_ascii_alphanumeric() || prev == b'_' || prev == b'-' || prev == b'/' {
            return false;
        }
    }
    true
}

fn preceded_by_custom_shader(content: &str, quote_index: usize) -> bool {
    if preceded_by_keyword(content, quote_index, "custom-shader") {
        return true;
    }
    let bytes = content.as_bytes();
    let mut j = quote_index;
    while j > 0 && (bytes[j - 1] == b' ' || bytes[j - 1] == b'\t') {
        j -= 1;
    }
    if j == 0 || bytes[j - 1] != b'=' {
        return false;
    }
    j -= 1;
    while j > 0 && (bytes[j - 1] == b' ' || bytes[j - 1] == b'\t') {
        j -= 1;
    }
    let end = j;
    if end < 4 {
        return false;
    }
    let start = end - 4;
    if &bytes[start..end] != b"path" {
        return false;
    }
    preceded_by_keyword(content, start, "custom-shader")
}

fn mask_kdl_shader_strings(content: &str) -> String {
    let bytes = content.as_bytes();
    let mut out = String::with_capacity(content.len());
    let mut raw_hashes: Option<usize> = None;
    let mut line_comment = false;
    let mut block_comment_depth: usize = 0;
    let mut i = 0usize;

    while i < bytes.len() {
        let byte = bytes[i];
        if line_comment {
            if byte == b'\n' {
                line_comment = false;
                out.push('\n');
            } else {
                out.push(' ');
            }
            i += 1;
        } else if block_comment_depth > 0 {
            if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
                block_comment_depth += 1;
                out.push_str("  ");
                i += 2;
            } else if byte == b'*' && i + 1 < bytes.len() && bytes[i + 1] == b'/' {
                block_comment_depth -= 1;
                out.push_str("  ");
                i += 2;
            } else {
                out.push(if byte == b'\n' { '\n' } else { ' ' });
                i += 1;
            }
        } else if let Some(hashes) = raw_hashes {
            if raw_string_end(bytes, i, hashes) {
                for _ in 0..1 + hashes {
                    out.push(' ');
                }
                i += 1 + hashes;
                raw_hashes = None;
            } else {
                out.push(if byte == b'\n' { '\n' } else { ' ' });
                i += 1;
            }
        } else if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'/' {
            line_comment = true;
            out.push(' ');
            out.push(' ');
            i += 2;
        } else if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
            block_comment_depth = 1;
            out.push_str("  ");
            i += 2;
        } else if let Some((hashes, next_i)) = raw_string_start(bytes, i) {
            raw_hashes = Some(hashes);
            for _ in i..next_i {
                out.push(' ');
            }
            i = next_i;
        } else if byte == b'"' {
            let mut j = i + 1;
            let mut escaped = false;
            let mut has_newline = false;
            while j < bytes.len() {
                let c2 = bytes[j];
                if escaped {
                    escaped = false;
                    if c2 == b'\n' {
                        has_newline = true;
                    }
                    j += content[j..].chars().next().map_or(1, char::len_utf8);
                } else if c2 == b'\\' {
                    escaped = true;
                    j += 1;
                } else if c2 == b'"' {
                    j += 1;
                    break;
                } else {
                    if c2 == b'\n' {
                        has_newline = true;
                    }
                    let ch = content[j..].chars().next().unwrap();
                    j += ch.len_utf8();
                }
            }
            if has_newline || preceded_by_custom_shader(content, i) {
                for &b in &bytes[i..j] {
                    out.push(if b == b'\n' { '\n' } else { ' ' });
                }
            } else {
                out.push_str(&content[i..j]);
            }
            i = j;
        } else {
            let ch = content[i..].chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
        }
    }
    out
}

fn format_kdl_string(value: &str) -> String {
    let mut escaped = String::with_capacity(value.len() + 2);
    escaped.push('"');
    for ch in value.chars() {
        match ch {
            '\\' => escaped.push_str("\\\\"),
            '"' => escaped.push_str("\\\""),
            '\n' => escaped.push_str("\\n"),
            '\r' => escaped.push_str("\\r"),
            _ => escaped.push(ch),
        }
    }
    escaped.push('"');
    escaped
}

fn kdl_top_level_statements(block: &str) -> Vec<String> {
    let view = kdl_structural_view(block);
    let mut out = Vec::new();
    let mut buf = String::new();
    let mut depth = 0i32;
    for ch in view.chars() {
        if ch == '{' {
            if depth == 0 {
                let stmt = buf.trim();
                if !stmt.is_empty() {
                    out.push(stmt.to_owned());
                }
                buf.clear();
            }
            depth += 1;
        } else if ch == '}' {
            depth = (depth - 1).max(0);
        } else if depth == 0 && (ch == '\n' || ch == ';') {
            let stmt = buf.trim();
            if !stmt.is_empty() {
                out.push(stmt.to_owned());
            }
            buf.clear();
        } else if depth == 0 {
            buf.push(ch);
        }
    }
    if depth == 0 {
        let stmt = buf.trim();
        if !stmt.is_empty() {
            out.push(stmt.to_owned());
        }
    }
    out
}

fn split_kdl_header_statements(header_block: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut buf = String::new();
    let mut depth = 0i32;
    let mut in_string = false;
    let mut escaped = false;
    for ch in header_block.chars() {
        if in_string {
            if depth == 0 {
                buf.push(ch);
            }
            if escaped {
                escaped = false;
            } else if ch == '\\' {
                escaped = true;
            } else if ch == '"' {
                in_string = false;
            }
        } else if ch == '"' {
            in_string = true;
            if depth == 0 {
                buf.push(ch);
            }
        } else if ch == '{' {
            if depth == 0 {
                let stmt = buf.trim();
                if !stmt.is_empty() {
                    out.push(stmt.to_owned());
                }
                buf.clear();
            }
            depth += 1;
        } else if ch == '}' {
            depth = (depth - 1).max(0);
        } else if depth == 0 && (ch == '\n' || ch == ';') {
            let stmt = buf.trim();
            if !stmt.is_empty() {
                out.push(stmt.to_owned());
            }
            buf.clear();
        } else if depth == 0 {
            buf.push(ch);
        }
    }
    if depth == 0 {
        let stmt = buf.trim();
        if !stmt.is_empty() {
            out.push(stmt.to_owned());
        }
    }
    out
}

fn brace_depth_before(content: &str, end: usize) -> i32 {
    let bytes = content.as_bytes();
    let mut depth = 0i32;
    let mut quoted = false;
    let mut escaped = false;
    let mut raw_hashes: Option<usize> = None;
    let mut line_comment = false;
    let mut block_comment_depth: usize = 0;
    let mut i = 0usize;

    while i < end && i < bytes.len() {
        let byte = bytes[i];
        if line_comment {
            if byte == b'\n' {
                line_comment = false;
            }
            i += 1;
            continue;
        }
        if block_comment_depth > 0 {
            if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
                block_comment_depth += 1;
                i += 2;
            } else if byte == b'*' && i + 1 < bytes.len() && bytes[i + 1] == b'/' {
                block_comment_depth -= 1;
                i += 2;
            } else {
                i += 1;
            }
            continue;
        }
        if let Some(hashes) = raw_hashes {
            if raw_string_end(bytes, i, hashes) {
                i += 1 + hashes;
                raw_hashes = None;
            } else {
                i += 1;
            }
            continue;
        }
        if quoted {
            if escaped {
                escaped = false;
            } else if byte == b'\\' {
                escaped = true;
            } else if byte == b'"' {
                quoted = false;
            }
            i += 1;
            continue;
        }
        if let Some((hashes, next_i)) = raw_string_start(bytes, i) {
            raw_hashes = Some(hashes);
            i = next_i;
            continue;
        }
        if byte == b'/' && i + 1 < end && bytes[i + 1] == b'/' {
            line_comment = true;
            i += 2;
            continue;
        }
        if byte == b'/' && i + 1 < end && bytes[i + 1] == b'*' {
            block_comment_depth = 1;
            i += 2;
            continue;
        }
        if byte == b'"' {
            quoted = true;
        } else if byte == b'{' {
            depth += 1;
        } else if byte == b'}' {
            depth -= 1;
        }
        i += 1;
    }
    depth
}

fn matching_brace(content: &str, opening: usize) -> Option<usize> {
    let bytes = content.as_bytes();
    let mut depth = 0i32;
    let mut quoted = false;
    let mut escaped = false;
    let mut raw_hashes: Option<usize> = None;
    let mut line_comment = false;
    let mut block_comment_depth: usize = 0;
    let mut i = opening;

    while i < bytes.len() {
        let byte = bytes[i];
        if line_comment {
            if byte == b'\n' {
                line_comment = false;
            }
            i += 1;
            continue;
        }
        if block_comment_depth > 0 {
            if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
                block_comment_depth += 1;
                i += 2;
            } else if byte == b'*' && i + 1 < bytes.len() && bytes[i + 1] == b'/' {
                block_comment_depth -= 1;
                i += 2;
            } else {
                i += 1;
            }
            continue;
        }
        if let Some(hashes) = raw_hashes {
            if raw_string_end(bytes, i, hashes) {
                i += 1 + hashes;
                raw_hashes = None;
            } else {
                i += 1;
            }
            continue;
        }
        if quoted {
            if escaped {
                escaped = false;
            } else if byte == b'\\' {
                escaped = true;
            } else if byte == b'"' {
                quoted = false;
            }
            i += 1;
            continue;
        }
        if let Some((hashes, next_i)) = raw_string_start(bytes, i) {
            raw_hashes = Some(hashes);
            i = next_i;
            continue;
        }
        if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'/' {
            line_comment = true;
            i += 2;
            continue;
        }
        if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
            block_comment_depth = 1;
            i += 2;
            continue;
        }
        if byte == b'"' {
            quoted = true;
        } else if byte == b'{' {
            depth += 1;
        } else if byte == b'}' {
            depth -= 1;
            if depth == 0 {
                return Some(i);
            }
        }
        i += 1;
    }
    None
}

fn find_block_bounds(
    content: &str,
    section: &str,
    top_level: bool,
) -> Option<(usize, usize, usize, usize)> {
    let pattern = Regex::new(&format!(
        r#"(?m)^[ \t]*{}(?:[ \t]+[^{{\n]*)?[ \t]*\{{"#,
        regex::escape(section)
    ))
    .ok()?;
    let structural = kdl_structural_view(content);

    for matched in pattern.find_iter(&structural) {
        if top_level && brace_depth_before(&structural, matched.start()) != 0 {
            continue;
        }
        let opening = structural[matched.start()..matched.end()].rfind('{')? + matched.start();
        let closing = matching_brace(&structural, opening)?;
        return Some((matched.start(), opening + 1, closing, closing + 1));
    }
    None
}

fn find_output_bounds(content: &str, output_name: &str) -> Option<(usize, usize, usize, usize)> {
    let pattern = Regex::new(&format!(
        r#"(?m)^[ \t]*output[ \t]+"{}"[ \t]*\{{"#,
        regex::escape(output_name)
    ))
    .ok()?;
    let structural = kdl_structural_view(content);
    let structural_bytes = structural.as_bytes();
    for matched in pattern.find_iter(content) {
        if brace_depth_before(&structural, matched.start()) != 0 {
            continue;
        }
        let opening = content[matched.start()..matched.end()].rfind('{')? + matched.start();
        let kw_pos = content[matched.start()..matched.end()].find("output")? + matched.start();
        if structural_bytes.get(kw_pos) != Some(&b'o')
            || structural_bytes.get(opening) != Some(&b'{')
        {
            continue;
        }
        let closing = matching_brace(&structural, opening)?;
        return Some((matched.start(), opening + 1, closing, closing + 1));
    }
    None
}

fn extract_block(content: &str, section: &str, top_level: bool) -> Option<String> {
    let (_, start, end, _) = find_block_bounds(content, section, top_level)?;
    Some(content[start..end].to_owned())
}

fn indentation_at(content: &str, block_start: usize) -> String {
    let line_start = content[..block_start]
        .rfind('\n')
        .map_or(0, |index| index + 1);
    content[line_start..]
        .chars()
        .take_while(|value| *value == ' ' || *value == '\t')
        .collect()
}

fn set_line_in_block(
    content: &str,
    section: &str,
    key: &str,
    rendered_value: &str,
    top_level: bool,
) -> Result<String> {
    let (block_start, inner_start, inner_end, _) =
        find_block_bounds(content, section, top_level)
            .ok_or_else(|| anyhow!("section_not_found:{section}"))?;
    let inner = &content[inner_start..inner_end];
    let line_re = Regex::new(&format!(
        r"(?m)^([ \t]*){}(?:[ \t]+[^\n]*)?[ \t]*;?[ \t]*$",
        regex::escape(key)
    ))?;

    let replacement = |indent: &str| {
        if rendered_value.is_empty() {
            format!("{indent}{key}")
        } else {
            format!("{indent}{key} {rendered_value}")
        }
    };

    let mut matched_span = None;
    for caps in line_re.captures_iter(inner) {
        let Some(full) = caps.get(0) else { continue };
        if brace_depth_before(inner, full.start()) == 0 {
            let indent = caps.get(1).map_or("", |m| m.as_str()).to_owned();
            matched_span = Some((full.start(), full.end(), indent));
            break;
        }
    }

    let next_inner = if let Some((start, end, indent)) = matched_span {
        format!(
            "{}{}{}",
            &inner[..start],
            replacement(&indent),
            &inner[end..]
        )
    } else {
        let mut trimmed = inner.trim_end_matches([' ', '\t', '\n', '\r']).to_owned();
        let indent = format!("{}    ", indentation_at(content, block_start));
        if !trimmed.ends_with('\n') {
            trimmed.push('\n');
        }
        trimmed.push_str(&indent);
        trimmed.push_str(key);
        if !rendered_value.is_empty() {
            trimmed.push(' ');
            trimmed.push_str(rendered_value);
        }
        trimmed.push('\n');
        trimmed.push_str(&indentation_at(content, block_start));
        trimmed
    };
    Ok(format!(
        "{}{}{}",
        &content[..inner_start],
        next_inner,
        &content[inner_end..]
    ))
}

fn remove_line_in_block(
    content: &str,
    section: &str,
    key: &str,
    top_level: bool,
) -> Result<String> {
    let (_, inner_start, inner_end, _) = find_block_bounds(content, section, top_level)
        .ok_or_else(|| anyhow!("section_not_found:{section}"))?;
    let inner = &content[inner_start..inner_end];
    let line_re = Regex::new(&format!(
        r"(?m)^[ \t]*{}(?:[ \t]+[^\n]*)?[ \t]*;?[ \t]*(?:\r?\n|$)",
        regex::escape(key)
    ))?;
    let mut next_inner = inner.to_owned();
    for matched in line_re.find_iter(inner) {
        if brace_depth_before(inner, matched.start()) == 0 {
            next_inner = format!("{}{}", &inner[..matched.start()], &inner[matched.end()..]);
            break;
        }
    }
    Ok(format!(
        "{}{}{}",
        &content[..inner_start],
        next_inner,
        &content[inner_end..]
    ))
}

fn toggle_flag(
    content: &str,
    section: &str,
    flag: &str,
    enabled: bool,
    top_level: bool,
) -> Result<String> {
    if enabled {
        set_line_in_block(content, section, flag, "", top_level)
    } else {
        remove_line_in_block(content, section, flag, top_level)
    }
}

fn ensure_subsection(
    content: &str,
    parent: &str,
    subsection: &str,
    parent_top_level: bool,
) -> Result<String> {
    let (parent_start, inner_start, inner_end, _) =
        find_block_bounds(content, parent, parent_top_level)
            .ok_or_else(|| anyhow!("section_not_found:{parent}"))?;
    let inner = &content[inner_start..inner_end];
    if find_block_bounds(inner, subsection, true).is_some() {
        return Ok(content.to_owned());
    }
    let parent_indent = indentation_at(content, parent_start);
    let child_indent = format!("{parent_indent}    ");
    let mut next_inner = inner.trim_end_matches([' ', '\t', '\n', '\r']).to_owned();
    next_inner.push_str(&format!(
        "\n{child_indent}{subsection} {{\n{child_indent}}}\n{parent_indent}"
    ));
    Ok(format!(
        "{}{}{}",
        &content[..inner_start],
        next_inner,
        &content[inner_end..]
    ))
}

fn set_nested_line(
    content: &str,
    parent: &str,
    child: &str,
    key: &str,
    rendered: &str,
    parent_top_level: bool,
) -> Result<String> {
    let content = ensure_subsection(content, parent, child, parent_top_level)?;
    let (_, parent_inner_start, parent_inner_end, _) =
        find_block_bounds(&content, parent, parent_top_level)
            .ok_or_else(|| anyhow!("section_not_found:{parent}"))?;
    let parent_inner = &content[parent_inner_start..parent_inner_end];
    let next_parent_inner = set_line_in_block(parent_inner, child, key, rendered, true)?;
    Ok(format!(
        "{}{}{}",
        &content[..parent_inner_start],
        next_parent_inner,
        &content[parent_inner_end..]
    ))
}

fn toggle_nested_flag(
    content: &str,
    parent: &str,
    child: &str,
    flag: &str,
    enabled: bool,
    parent_top_level: bool,
) -> Result<String> {
    let content = ensure_subsection(content, parent, child, parent_top_level)?;
    let (_, parent_inner_start, parent_inner_end, _) =
        find_block_bounds(&content, parent, parent_top_level)
            .ok_or_else(|| anyhow!("section_not_found:{parent}"))?;
    let parent_inner = &content[parent_inner_start..parent_inner_end];
    let next_parent_inner = toggle_flag(parent_inner, child, flag, enabled, true)?;
    Ok(format!(
        "{}{}{}",
        &content[..parent_inner_start],
        next_parent_inner,
        &content[parent_inner_end..]
    ))
}

fn parse_kdl(text: &str) -> Result<()> {
    text.parse::<KdlDocument>()
        .map(|_| ())
        .map_err(|error| anyhow!("kdl_parse_failed:{error}"))
}

fn validate_root_config() -> Result<(bool, String)> {
    let config = root_config();
    if !config.exists() {
        return Ok((true, String::new()));
    }
    match Command::new("niri")
        .args(["validate", "-c"])
        .arg(&config)
        .output()
    {
        Ok(output) => {
            let mut text = String::from_utf8_lossy(&output.stdout).into_owned();
            text.push_str(&String::from_utf8_lossy(&output.stderr));
            Ok((output.status.success(), text.trim().to_owned()))
        }
        Err(_) => Ok((true, String::new())),
    }
}

fn parse_ver_pair(raw: &str, re: &Regex) -> Option<(u32, u32)> {
    let caps = re.captures(raw)?;
    let maj = caps[1].parse::<u32>().ok()?;
    let min = caps[2].parse::<u32>().ok()?;
    Some((maj, min))
}

fn niri_v2612_live_compositor_active() -> bool {
    if let Some(ov) = std::env::var_os("ALIS_NIRI_CONFIG_TARGET") {
        let s = ov.to_string_lossy();
        if s == "26.12" {
            return true;
        }
        if s == "26.04" {
            return false;
        }
    }
    if std::env::var_os("NIRI_SOCKET").is_none_or(|v| v.is_empty()) {
        return false;
    }
    let Ok(cli_out) = Command::new("niri").arg("--version").output() else {
        return false;
    };
    if !cli_out.status.success() {
        return false;
    }
    let cli_txt = format!(
        "{}\n{}",
        String::from_utf8_lossy(&cli_out.stdout),
        String::from_utf8_lossy(&cli_out.stderr)
    );
    let cli_re = cached_regex!(r"(\d+)\.(\d+)");
    let Some(cli_ver) = parse_ver_pair(&cli_txt, cli_re) else {
        return false;
    };
    if cli_ver < (26, 12) {
        return false;
    }
    let Ok(msg_out) = Command::new("niri").args(["msg", "version"]).output() else {
        return false;
    };
    let msg_txt = format!(
        "{}\n{}",
        String::from_utf8_lossy(&msg_out.stdout),
        String::from_utf8_lossy(&msg_out.stderr)
    );
    let comp_re = cached_regex!(r"Compositor version:\s*(\d+)\.(\d+)");
    parse_ver_pair(&msg_txt, comp_re).is_some_and(|v| v >= (26, 12))
}

fn write_validated_files(
    report_path: &Path,
    kdl_update: Option<(&Path, &str)>,
    extra_files: &[(PathBuf, String)],
) -> Result<Outcome> {
    if let Some((_, kdl_content)) = kdl_update {
        parse_kdl(kdl_content)?;
    }
    let mut backups: Vec<(PathBuf, Option<Vec<u8>>)> = Vec::new();
    for (p, content) in extra_files {
        backups.push((p.clone(), fs::read(p).ok()));
        if let Some(parent) = p.parent() {
            fs::create_dir_all(parent)?;
        }
        fs::write(p, content)?;
    }
    if let Some((kdl_path, kdl_content)) = kdl_update {
        backups.push((kdl_path.to_path_buf(), fs::read(kdl_path).ok()));
        if let Some(parent) = kdl_path.parent() {
            fs::create_dir_all(parent)?;
        }
        fs::write(kdl_path, kdl_content)?;
    }
    let (valid, error) = validate_root_config()?;
    if !valid {
        for (p, backup) in backups.into_iter().rev() {
            if let Some(bytes) = backup {
                let _ = fs::write(&p, bytes);
            } else {
                let _ = fs::remove_file(&p);
            }
        }
        return Ok(Outcome::code(
            json!({"success": false, "error": format!("Validation failed: {error}")}),
            1,
        ));
    }
    let touches_user_niri = kdl_update
        .is_some_and(|(p, _)| p.starts_with(home_dir().join(".config").join("niri")))
        || extra_files
            .iter()
            .any(|(p, _)| p.starts_with(home_dir().join(".config").join("niri")));
    if std::env::var_os("NIRI_SOCKET").is_some()
        && std::env::var_os("ALIS_NIRI_SKIP_RELOAD").is_none()
        && touches_user_niri
    {
        let _ = Command::new("niri")
            .args(["msg", "action", "load-config-file"])
            .output();
    }
    Ok(Outcome::ok(
        json!({"success": true, "file": report_path.to_string_lossy()}),
    ))
}

fn write_validated(path: &Path, content: &str) -> Result<Outcome> {
    parse_kdl(content)?;
    let backup = fs::read(path).ok();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    fs::write(path, content)?;
    let (valid, error) = validate_root_config()?;
    if !valid {
        if let Some(backup) = backup {
            fs::write(path, backup)?;
        } else {
            let _ = fs::remove_file(path);
        }
        return Ok(Outcome::code(
            json!({"success": false, "error": format!("Validation failed: {error}")}),
            1,
        ));
    }
    if std::env::var_os("NIRI_SOCKET").is_some()
        && std::env::var_os("ALIS_NIRI_SKIP_RELOAD").is_none()
        && path.starts_with(home_dir().join(".config").join("niri"))
    {
        let _ = Command::new("niri")
            .args(["msg", "action", "load-config-file"])
            .output();
    }
    Ok(Outcome::ok(
        json!({"success": true, "file": path.to_string_lossy()}),
    ))
}

fn vrr_modes() -> BTreeMap<String, String> {
    let path = resolve_section_file("config.d/15-outputs.kdl");
    let Ok(content) = fs::read_to_string(path) else {
        return BTreeMap::new();
    };
    let mut modes = BTreeMap::new();
    let vrr_re = cached_regex!(r"(?m)^([ \t]*)variable-refresh-rate([^\n]*)");
    for (name, block) in iter_output_blocks(&content) {
        let structure = kdl_structural_view(&block);
        let mut found_rest: Option<String> = None;
        for caps in vrr_re.captures_iter(&block) {
            let Some(full) = caps.get(0) else { continue };
            let prefix_struct = &structure[..full.start()];
            if prefix_struct.matches('{').count() != prefix_struct.matches('}').count() {
                continue;
            }
            let key_start = full.start() + caps.get(1).map_or(0, |m| m.as_str().len());
            if !structure[key_start..].starts_with("variable-refresh-rate") {
                continue;
            }
            found_rest = Some(caps[2].to_owned());
            break;
        }
        let mode = match found_rest {
            None => "off",
            Some(rest) => {
                let clean_rest = strip_line_comments(&rest);
                let tail = clean_rest.trim().trim_end_matches(';').trim();
                if tail.contains("\"fullscreen-only\"") {
                    "fullscreen-only"
                } else if tail.contains("on-demand=true") {
                    "on-demand"
                } else {
                    "on"
                }
            }
        };
        modes.insert(name, mode.to_owned());
    }
    modes
}

fn outputs() -> Result<Outcome> {
    let (raw, code) = run_niri(&["-j", "outputs"])?;
    if code != 0 {
        return Ok(Outcome::code(
            json!({"error": format!("niri msg failed: {raw}")}),
            1,
        ));
    }
    let data: Value = serde_json::from_str(&raw)?;
    let modes_by_output = vrr_modes();
    let mut result = Vec::new();

    let Some(outputs) = data.as_object() else {
        bail!("invalid_niri_outputs_json");
    };
    for (name, output) in outputs {
        let modes = output.get("modes").and_then(Value::as_array);
        let current_index = output
            .get("current_mode")
            .and_then(Value::as_u64)
            .map(|value| value as usize);
        let logical = output.get("logical").and_then(Value::as_object);
        let enabled = logical.is_some();

        let mut resolution_map: BTreeMap<String, usize> = BTreeMap::new();
        let mut resolutions = Vec::new();
        let mut preferred_mode = String::new();
        for (index, mode) in modes.into_iter().flatten().enumerate() {
            let width = mode.get("width").and_then(Value::as_i64).unwrap_or(0);
            let height = mode.get("height").and_then(Value::as_i64).unwrap_or(0);
            let refresh = mode
                .get("refresh_rate")
                .and_then(Value::as_f64)
                .unwrap_or(0.0)
                / 1000.0;
            let preferred = mode
                .get("is_preferred")
                .and_then(Value::as_bool)
                .unwrap_or(false);
            let key = format!("{width}x{height}");
            let rounded = (refresh * 1000.0).round() / 1000.0;
            if preferred && preferred_mode.is_empty() {
                preferred_mode = format!("{key}@{rounded:.3}");
            }
            let position = *resolution_map.entry(key).or_insert_with(|| {
                resolutions.push(json!({
                    "width": width,
                    "height": height,
                    "rates": [],
                    "preferred": preferred,
                }));
                resolutions.len() - 1
            });
            let entry = &mut resolutions[position];
            if let Some(object) = entry.as_object_mut() {
                if preferred {
                    object.insert("preferred".into(), Value::Bool(true));
                }
                if let Some(rates) = object.get_mut("rates").and_then(Value::as_array_mut)
                    && !rates.iter().any(|item| {
                        item.get("rate")
                            .and_then(Value::as_f64)
                            .is_some_and(|value| (value - rounded).abs() < 0.0005)
                    })
                {
                    rates.push(json!({
                        "rate": rounded,
                        "rate_string": format!("{rounded:.3}"),
                        "mode_index": index,
                        "preferred": preferred,
                    }));
                }
            }
        }

        if preferred_mode.is_empty()
            && let Some(first) = modes.and_then(|items| items.first())
        {
            let width = first.get("width").and_then(Value::as_i64).unwrap_or(0);
            let height = first.get("height").and_then(Value::as_i64).unwrap_or(0);
            let refresh = first
                .get("refresh_rate")
                .and_then(Value::as_f64)
                .unwrap_or(0.0)
                / 1000.0;
            let rounded = (refresh * 1000.0).round() / 1000.0;
            preferred_mode = format!("{width}x{height}@{rounded:.3}");
        }

        let current_mode = current_index.and_then(|idx| modes.and_then(|items| items.get(idx)));
        let current_width = current_mode
            .and_then(|mode| mode.get("width"))
            .and_then(Value::as_i64)
            .unwrap_or(0);
        let current_height = current_mode
            .and_then(|mode| mode.get("height"))
            .and_then(Value::as_i64)
            .unwrap_or(0);
        let current_rate = current_mode
            .and_then(|mode| mode.get("refresh_rate"))
            .and_then(Value::as_f64)
            .map(|value| (value / 1000.0 * 1000.0).round() / 1000.0)
            .unwrap_or(0.0);
        let current_resolution = if current_mode.is_some() {
            format!("{current_width}x{current_height}")
        } else {
            String::new()
        };

        let vrr_enabled = output
            .get("vrr_enabled")
            .and_then(Value::as_bool)
            .unwrap_or(false);
        result.push(json!({
            "name": name,
            "make": output.get("make").cloned().unwrap_or(json!("")),
            "model": output.get("model").cloned().unwrap_or(json!("")),
            "serial": output.get("serial").cloned().unwrap_or(json!("")),
            "physical_size": output.get("physical_size").cloned().unwrap_or(json!([0, 0])),
            "enabled": enabled,
            "preferred_mode": preferred_mode,
            "current_resolution": current_resolution,
            "current_rate": current_rate,
            "current_rate_string": if current_mode.is_some() { format!("{current_rate:.3}") } else { String::new() },
            "scale": logical.and_then(|value| value.get("scale")).cloned().unwrap_or(json!(1.0)),
            "transform": logical.and_then(|value| value.get("transform")).cloned().unwrap_or(json!("Normal")),
            "position": {
                "x": logical.and_then(|value| value.get("x")).cloned().unwrap_or(json!(0)),
                "y": logical.and_then(|value| value.get("y")).cloned().unwrap_or(json!(0)),
            },
            "vrr_supported": output.get("vrr_supported").cloned().unwrap_or(json!(false)),
            "vrr_enabled": vrr_enabled,
            "vrr_mode": modes_by_output
                .get(name)
                .cloned()
                .unwrap_or_else(|| if vrr_enabled { "on".into() } else { "off".into() }),
            "resolutions": resolutions,
        }));
    }
    Ok(Outcome::ok(Value::Array(result)))
}

fn apply_output(name: &str, changes: &[String]) -> Result<Outcome> {
    let mut results = Vec::new();
    let mut failed = false;
    for change in changes {
        let Some((key, value)) = change.split_once('=') else {
            results.push(json!({"key": change, "error": "missing value"}));
            failed = true;
            continue;
        };
        let mut args = vec!["output".to_owned(), name.to_owned()];
        match key {
            "mode" | "scale" | "transform" => {
                args.push(key.to_owned());
                args.push(value.to_owned());
            }
            "vrr" if value == "on-demand" => {
                args.extend(["vrr".into(), "--on-demand".into(), "on".into()]);
            }
            "vrr" => {
                args.extend(["vrr".into(), value.to_owned()]);
            }
            "position" => {
                args.push("position".into());
                if let Some((x, y)) = value.split_once(',') {
                    args.extend(["set".into(), x.into(), y.into()]);
                } else {
                    args.push("auto".into());
                }
            }
            "dpms" => args.push(value.to_owned()),
            _ => {
                results.push(json!({"key": key, "error": "unknown key"}));
                failed = true;
                continue;
            }
        }
        let (output, code) = run_process(
            "niri",
            &std::iter::once("msg".to_owned())
                .chain(args)
                .collect::<Vec<_>>(),
        )?;
        if code != 0 {
            failed = true;
        }
        results.push(json!({
            "key": key,
            "value": value,
            "success": code == 0,
            "output": output,
        }));
    }
    Ok(Outcome::code(
        json!({"results": results}),
        i32::from(failed),
    ))
}

fn set_line_in_inner(inner: &str, key: &str, rendered: &str, indent: &str) -> Result<String> {
    let line_re = Regex::new(&format!(
        r"(?m)^([ \t]*){}(?:[ \t]+[^\n]*)?[ \t]*;?[ \t]*$",
        regex::escape(key)
    ))?;
    if line_re.is_match(inner) {
        return Ok(line_re
            .replace(inner, |caps: &regex::Captures<'_>| {
                if rendered.is_empty() {
                    format!("{}{}", &caps[1], key)
                } else {
                    format!("{}{} {}", &caps[1], key, rendered)
                }
            })
            .into_owned());
    }
    let mut next = inner.trim_end().to_owned();
    next.push('\n');
    next.push_str(indent);
    next.push_str(key);
    if !rendered.is_empty() {
        next.push(' ');
        next.push_str(rendered);
    }
    next.push('\n');
    Ok(next)
}

fn ensure_vrr_rule() -> Result<()> {
    const VRR_WINDOW_RULE: &str = r#"
// On-demand VRR: variable refresh rate only turns on for windows matched here.
// Add your own app-ids to extend it, or remove the block to keep VRR always off.
window-rule {
    match app-id="^(gamescope|steam_app_[0-9]+|lutris|heroic|com\\.heroicgameslauncher\\.hgl|mpv|vlc)$"

    variable-refresh-rate true
}
"#;
    const VRR_FULLSCREEN_ONLY_RULE: &str = r#"
// On-demand VRR: enable adaptive sync for fullscreen windows (Niri 26.12+).
window-rule {
    variable-refresh-rate "fullscreen-only"
}
"#;

    let path = resolve_section_file("config.d/30-window-rules.kdl");
    let content = fs::read_to_string(&path).unwrap_or_default();
    let configured = cached_regex!(r"(?m)^[ \t]*variable-refresh-rate\b");
    if configured.is_match(&content) {
        return Ok(());
    }

    let snippet = if niri_v2612_live_compositor_active() {
        VRR_FULLSCREEN_ONLY_RULE
    } else {
        VRR_WINDOW_RULE
    };
    let next = format!("{}\n{snippet}", content.trim_end());
    parse_kdl(&next)?;
    let backup = fs::read(&path).ok();
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent)?;
    }
    fs::write(&path, &next)?;
    let (valid, _) = validate_root_config()?;
    if !valid {
        if let Some(backup) = backup {
            fs::write(&path, backup)?;
        } else {
            let _ = fs::remove_file(&path);
        }
    }
    Ok(())
}

fn ensure_mirror_rule() -> Result<Outcome> {
    const WL_MIRROR_WINDOW_RULE: &str = r####"
// Keep wl-mirror sharp, opaque, unfocused, and square when duplicating onto HDMI/DP.
window-rule {
    match app-id=r#"^at\.yrlf\.wl_mirror$"#
    opacity 1.0
    geometry-corner-radius 0
    open-focused false
}
"####;

    let rules_file = resolve_section_file("config.d/30-window-rules.kdl");
    let has_rule = cached_regex!(r"(?m)^[ \t]*match\b[^\n]*wl_mirror");
    for candidate in [
        rules_file.clone(),
        root_config(),
        config_dir().join("config.d/90-user-extra.kdl"),
    ] {
        if let Ok(text) = fs::read_to_string(&candidate)
            && has_rule.is_match(&text)
        {
            return Ok(Outcome::ok(json!({
                "success": true,
                "changed": false,
                "file": rules_file.to_string_lossy(),
            })));
        }
    }

    let existing = fs::read_to_string(&rules_file).unwrap_or_default();
    let updated = if existing.trim().is_empty() {
        WL_MIRROR_WINDOW_RULE.trim_start().to_owned()
    } else {
        format!("{}\n{WL_MIRROR_WINDOW_RULE}", existing.trim_end())
    };
    let outcome = write_validated(&rules_file, &updated)?;
    if outcome.code != 0 {
        return Ok(Outcome::code(
            json!({
                "success": false,
                "changed": false,
                "error": "Validation failed while adding wl-mirror rule.",
            }),
            1,
        ));
    }
    Ok(Outcome::ok(json!({
        "success": true,
        "changed": true,
        "file": rules_file.to_string_lossy(),
    })))
}

fn persist_output(name: &str, changes: &[String]) -> Result<Outcome> {
    let allowed = ["mode", "scale", "transform", "vrr", "position"];
    let mut parsed = BTreeMap::new();
    for change in changes {
        let Some((key, value)) = change.split_once('=') else {
            bail!("invalid_output_change:{change}");
        };
        if !allowed.contains(&key) {
            bail!("unknown_output_key:{key}");
        }
        parsed.insert(key.to_owned(), value.to_owned());
    }
    if parsed.is_empty() {
        bail!("no_output_changes");
    }
    if parsed.get("vrr").is_some_and(|value| value == "on-demand") {
        ensure_vrr_rule()?;
    }

    let path = resolve_section_file("config.d/15-outputs.kdl");
    let mut content = fs::read_to_string(&path).unwrap_or_default();
    if let Some((_, inner_start, inner_end, _)) = find_output_bounds(&content, name) {
        let mut inner = content[inner_start..inner_end].to_owned();
        let indent = format!(
            "{}    ",
            indentation_at(&content, inner_start.saturating_sub(1))
        );
        for (key, value) in &parsed {
            match key.as_str() {
                "mode" => {
                    inner = set_line_in_inner(&inner, "mode", &format!("\"{value}\""), &indent)?
                }
                "scale" => inner = set_line_in_inner(&inner, "scale", value, &indent)?,
                "transform" => {
                    inner =
                        set_line_in_inner(&inner, "transform", &format!("\"{value}\""), &indent)?
                }
                "position" => {
                    if let Some((x, y)) = value.split_once(',') {
                        inner = set_line_in_inner(
                            &inner,
                            "position",
                            &format!("x={x} y={y}"),
                            &indent,
                        )?;
                    }
                }
                "vrr" if value == "off" => {
                    let structure = kdl_structural_view(&inner);
                    let vrr_rm = cached_regex!(r"(?m)\n?([ \t]*)variable-refresh-rate[^\n]*");
                    let mut spans = Vec::new();
                    for caps in vrr_rm.captures_iter(&inner) {
                        let Some(full) = caps.get(0) else { continue };
                        let prefix_struct = &structure[..full.start()];
                        if prefix_struct.matches('{').count() != prefix_struct.matches('}').count() {
                            continue;
                        }
                        let lead_nl = usize::from(inner[full.start()..].starts_with('\n'));
                        let key_start =
                            full.start() + lead_nl + caps.get(1).map_or(0, |m| m.as_str().len());
                        if !structure[key_start..].starts_with("variable-refresh-rate") {
                            continue;
                        }
                        spans.push((full.start(), full.end()));
                    }
                    for (start, end) in spans.into_iter().rev() {
                        inner.replace_range(start..end, "");
                    }
                }
                "vrr" if value == "on-demand" => {
                    inner = set_line_in_inner(
                        &inner,
                        "variable-refresh-rate",
                        "on-demand=true",
                        &indent,
                    )?;
                }
                "vrr" if value == "fullscreen-only" => {
                    inner = set_line_in_inner(
                        &inner,
                        "variable-refresh-rate",
                        "\"fullscreen-only\"",
                        &indent,
                    )?;
                }
                "vrr" => {
                    inner = set_line_in_inner(&inner, "variable-refresh-rate", "", &indent)?;
                }
                _ => {}
            }
        }
        content = format!(
            "{}{}{}",
            &content[..inner_start],
            inner,
            &content[inner_end..]
        );
    } else {
        let mut lines = Vec::new();
        if let Some(value) = parsed.get("mode") {
            lines.push(format!("    mode \"{value}\""));
        }
        if let Some(value) = parsed.get("scale") {
            lines.push(format!("    scale {value}"));
        }
        if let Some(value) = parsed.get("transform") {
            lines.push(format!("    transform \"{value}\""));
        }
        if let Some(value) = parsed.get("position")
            && let Some((x, y)) = value.split_once(',')
        {
            lines.push(format!("    position x={x} y={y}"));
        }
        if let Some(value) = parsed.get("vrr") {
            if value == "on-demand" {
                lines.push("    variable-refresh-rate on-demand=true".into());
            } else if value == "fullscreen-only" {
                lines.push("    variable-refresh-rate \"fullscreen-only\"".into());
            } else if value != "off" {
                lines.push("    variable-refresh-rate".into());
            }
        }
        let block = format!("output \"{name}\" {{\n{}\n}}", lines.join("\n"));
        if !content.trim().is_empty() {
            content = format!("{}\n\n{block}\n", content.trim_end());
        } else {
            content = format!("{block}\n");
        }
    }
    write_validated(&path, &content)
}

fn persist_layout(layout_json: &str) -> Result<Outcome> {
    let layout: BTreeMap<String, Value> = serde_json::from_str(layout_json)?;
    if layout.is_empty() {
        bail!("layout_must_be_non_empty");
    }
    let path = resolve_section_file("config.d/15-outputs.kdl");
    let mut content = fs::read_to_string(&path).unwrap_or_default();
    for (name, position) in layout {
        let x = position
            .get("x")
            .and_then(Value::as_i64)
            .ok_or_else(|| anyhow!("missing_x:{name}"))?;
        let y = position
            .get("y")
            .and_then(Value::as_i64)
            .ok_or_else(|| anyhow!("missing_y:{name}"))?;
        if let Some((_, inner_start, inner_end, _)) = find_output_bounds(&content, &name) {
            let inner = &content[inner_start..inner_end];
            let indent = format!(
                "{}    ",
                indentation_at(&content, inner_start.saturating_sub(1))
            );
            let next = set_line_in_inner(inner, "position", &format!("x={x} y={y}"), &indent)?;
            content = format!(
                "{}{}{}",
                &content[..inner_start],
                next,
                &content[inner_end..]
            );
        } else {
            let block = format!("output \"{name}\" {{\n    position x={x} y={y}\n}}");
            content = if content.trim().is_empty() {
                format!("{block}\n")
            } else {
                format!("{}\n\n{block}\n", content.trim_end())
            };
        }
    }
    write_validated(&path, &content)
}

fn quoted_value(block: &str, key: &str) -> Option<String> {
    Regex::new(&format!(
        r#"(?m)^[ \t]*{}[ \t]+"([^"]*)""#,
        regex::escape(key)
    ))
    .ok()?
    .captures(block)?
    .get(1)
    .map(|value| value.as_str().to_owned())
}

fn numeric_value(block: &str, key: &str) -> Option<f64> {
    Regex::new(&format!(
        r"(?m)^[ \t]*{}[ \t]+([-0-9.]+)",
        regex::escape(key)
    ))
    .ok()?
    .captures(block)?
    .get(1)?
    .as_str()
    .parse()
    .ok()
}

fn bool_line_value(block: &str, key: &str) -> Option<bool> {
    let re = Regex::new(&format!(
        r"(?m)^[ \t]*{}[ \t]+(true|false)[ \t]*$",
        regex::escape(key)
    ))
    .ok()?;
    re.captures(block)
        .and_then(|caps| caps.get(1))
        .map(|value| value.as_str() == "true")
}

fn has_flag(block: &str, key: &str) -> bool {
    Regex::new(&format!(
        r"(?m)^[ \t]*{}(?:[ \t]+true)?[ \t]*$",
        regex::escape(key)
    ))
    .is_ok_and(|regex| regex.is_match(block))
}

fn has_top_level_flag(block: &str, key: &str) -> bool {
    let key_true = format!("{key} true");
    kdl_top_level_statements(block)
        .iter()
        .any(|stmt| stmt == key || stmt == &key_true)
}

fn get_input() -> Result<Outcome> {
    let mut result = json!({
        "keyboard": {
            "layout": "us", "variant": "", "options": "", "track_layout": "global",
            "repeat_delay": 250, "repeat_rate": 50, "numlock": false
        },
        "touchpad": {
            "off": false,
            "tap": true, "natural_scroll": false, "dwt": false, "dwtp": false,
            "drag_lock": false, "disabled_on_external_mouse": false, "left_handed": false,
            "middle_emulation": false, "accel_profile": "adaptive", "accel_speed": 0.0,
            "tap_button_map": "left-right-middle", "click_method": "button-areas",
            "scroll_method": "two-finger", "scroll_button_lock": false
        },
        "mouse": {
            "natural_scroll": false, "left_handed": false, "middle_emulation": false,
            "scroll_button_lock": false, "accel_profile": "flat", "accel_speed": 0.0,
            "scroll_method": "no-scroll"
        },
        "trackpoint": {
            "natural_scroll": false, "left_handed": false, "middle_emulation": false,
            "scroll_button_lock": false, "accel_profile": "flat", "accel_speed": 0.0,
            "scroll_method": "on-button-down"
        },
        "cursor": {"theme": "capitaine-cursors-light", "size": 24, "hide_when_typing": true},
        "general": {
            "disable_power_key_handling": false, "warp_mouse_to_focus": false,
            "warp_mouse_to_focus_mode": "separate", "focus_follows_mouse": false,
            "focus_follows_mouse_max_scroll": 0, "workspace_auto_back_and_forth": false,
            "mod_key": "Super", "mod_key_nested": "Alt"
        }
    });
    let path = resolve_section_file("config.d/10-input-and-cursor.kdl");
    let Ok(content) = fs::read_to_string(path) else {
        return Ok(Outcome::ok(result));
    };
    let clean = strip_line_comments(&content);
    let input = extract_block(&clean, "input", true).unwrap_or_default();
    let cursor = extract_block(&clean, "cursor", true).unwrap_or_default();

    if let Some(keyboard) = extract_block(&input, "keyboard", true) {
        if let Some(xkb) = extract_block(&keyboard, "xkb", true) {
            if let Some(value) = quoted_value(&xkb, "layout") {
                result["keyboard"]["layout"] = json!(value);
            }
            if let Some(value) = quoted_value(&xkb, "variant") {
                result["keyboard"]["variant"] = json!(value);
            }
            if let Some(value) = quoted_value(&xkb, "options") {
                result["keyboard"]["options"] = json!(value);
            }
        }
        if let Some(value) = quoted_value(&keyboard, "track-layout") {
            result["keyboard"]["track_layout"] = json!(value);
        }
        if let Some(value) = numeric_value(&keyboard, "repeat-delay") {
            result["keyboard"]["repeat_delay"] = json!(value as i64);
        }
        if let Some(value) = numeric_value(&keyboard, "repeat-rate") {
            result["keyboard"]["repeat_rate"] = json!(value as i64);
        }
        result["keyboard"]["numlock"] = json!(has_flag(&keyboard, "numlock"));
    }

    for section in ["touchpad", "mouse", "trackpoint"] {
        if let Some(block) = extract_block(&input, section, true) {
            let key = section;
            for (kdl_key, json_key) in [
                ("natural-scroll", "natural_scroll"),
                ("left-handed", "left_handed"),
                ("middle-emulation", "middle_emulation"),
                ("scroll-button-lock", "scroll_button_lock"),
                ("drag-lock", "drag_lock"),
                ("disabled-on-external-mouse", "disabled_on_external_mouse"),
                ("tap", "tap"),
                ("dwt", "dwt"),
                ("dwtp", "dwtp"),
                ("off", "off"),
            ] {
                if result[key].get(json_key).is_some() {
                    result[key][json_key] = json!(has_flag(&block, kdl_key));
                }
            }
            for (kdl_key, json_key) in [
                ("accel-profile", "accel_profile"),
                ("tap-button-map", "tap_button_map"),
                ("click-method", "click_method"),
                ("scroll-method", "scroll_method"),
            ] {
                if let Some(value) = quoted_value(&block, kdl_key)
                    && result[key].get(json_key).is_some()
                {
                    result[key][json_key] = json!(value);
                }
            }
            if let Some(value) = numeric_value(&block, "accel-speed") {
                result[key]["accel_speed"] = json!(value);
            }
        }
    }

    if let Some(value) = quoted_value(&cursor, "xcursor-theme") {
        result["cursor"]["theme"] = json!(value);
    }
    if let Some(value) = numeric_value(&cursor, "xcursor-size") {
        result["cursor"]["size"] = json!(value as i64);
    }
    result["cursor"]["hide_when_typing"] = json!(has_flag(&cursor, "hide-when-typing"));

    result["general"]["disable_power_key_handling"] =
        json!(has_flag(&input, "disable-power-key-handling"));
    result["general"]["workspace_auto_back_and_forth"] =
        json!(has_flag(&input, "workspace-auto-back-and-forth"));
    if let Some(value) = quoted_value(&input, "mod-key") {
        result["general"]["mod_key"] = json!(value);
    }
    if let Some(value) = quoted_value(&input, "mod-key-nested") {
        result["general"]["mod_key_nested"] = json!(value);
    }

    let warp_re = cached_regex!(r#"(?m)^[ \t]*warp-mouse-to-focus(?:[ \t]+mode="([^"]+)")?"#);
    if let Some(caps) = warp_re.captures(&input) {
        result["general"]["warp_mouse_to_focus"] = json!(true);
        if let Some(mode) = caps.get(1) {
            result["general"]["warp_mouse_to_focus_mode"] = json!(mode.as_str());
        }
    }
    let focus_re =
        cached_regex!(r#"(?m)^[ \t]*focus-follows-mouse(?:[ \t]+max-scroll-amount="?([^" \n]+)"?)?"#);
    if let Some(caps) = focus_re.captures(&input) {
        result["general"]["focus_follows_mouse"] = json!(true);
        if let Some(value) = caps.get(1) {
            result["general"]["focus_follows_mouse_max_scroll"] = json!(
                value
                    .as_str()
                    .trim_end_matches('%')
                    .parse::<i64>()
                    .unwrap_or(0)
            );
        }
    }

    Ok(Outcome::ok(result))
}

fn flatten_config(path: &Path, seen: &mut HashSet<PathBuf>) -> String {
    let Ok(canonical) = path.canonicalize() else {
        return fs::read_to_string(path).unwrap_or_default();
    };
    if !seen.insert(canonical.clone()) {
        return String::new();
    }
    let content = fs::read_to_string(&canonical).unwrap_or_default();
    let base = canonical.parent().unwrap_or_else(|| Path::new("."));
    let mut out = String::with_capacity(content.len());
    for line in content.split_inclusive('\n') {
        if let Some(target) = parse_include_directive(line) {
            let nested = flatten_config(&base.join(target), seen);
            out.push_str(&nested);
            if !nested.is_empty() && !nested.ends_with('\n') {
                out.push('\n');
            }
        } else {
            out.push_str(line);
        }
    }
    out
}

fn strip_line_comments(content: &str) -> String {
    let bytes = content.as_bytes();
    let mut out = String::with_capacity(content.len());
    let mut quoted = false;
    let mut escaped = false;
    let mut raw_hashes: Option<usize> = None;
    let mut line_comment = false;
    let mut block_comment_depth: usize = 0;
    let mut i = 0usize;

    while i < bytes.len() {
        let byte = bytes[i];
        if line_comment {
            if byte == b'\n' {
                line_comment = false;
                out.push('\n');
            }
            i += 1;
        } else if block_comment_depth > 0 {
            if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
                block_comment_depth += 1;
                i += 2;
            } else if byte == b'*' && i + 1 < bytes.len() && bytes[i + 1] == b'/' {
                block_comment_depth -= 1;
                i += 2;
            } else {
                if byte == b'\n' {
                    out.push('\n');
                }
                i += 1;
            }
        } else if let Some(hashes) = raw_hashes {
            if raw_string_end(bytes, i, hashes) {
                out.push_str(&content[i..i + 1 + hashes]);
                i += 1 + hashes;
                raw_hashes = None;
            } else {
                let ch = content[i..].chars().next().unwrap();
                out.push(ch);
                i += ch.len_utf8();
            }
        } else if quoted {
            let ch = content[i..].chars().next().unwrap();
            out.push(ch);
            if escaped {
                escaped = false;
            } else if byte == b'\\' {
                escaped = true;
            } else if byte == b'"' {
                quoted = false;
            }
            i += ch.len_utf8();
        } else if let Some((hashes, next_i)) = raw_string_start(bytes, i) {
            raw_hashes = Some(hashes);
            out.push_str(&content[i..next_i]);
            i = next_i;
        } else if byte == b'"' {
            quoted = true;
            out.push('"');
            i += 1;
        } else if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'/' {
            line_comment = true;
            i += 2;
        } else if byte == b'/' && i + 1 < bytes.len() && bytes[i + 1] == b'*' {
            block_comment_depth = 1;
            i += 2;
        } else {
            let ch = content[i..].chars().next().unwrap();
            out.push(ch);
            i += ch.len_utf8();
        }
    }
    out
}

fn parse_hot_corners(block: Option<String>) -> Option<Vec<String>> {
    let block = block?;
    let tokens = block.lines().map(str::trim).collect::<Vec<_>>();
    if tokens.contains(&"off") {
        return Some(Vec::new());
    }
    let mapping = [
        ("top-left", "topLeft"),
        ("top-right", "topRight"),
        ("bottom-left", "bottomLeft"),
        ("bottom-right", "bottomRight"),
    ];
    let corners = mapping
        .iter()
        .filter(|(source, _)| tokens.contains(source))
        .map(|(_, target)| (*target).to_owned())
        .collect::<Vec<_>>();
    if corners.is_empty() {
        Some(vec!["topLeft".into()])
    } else {
        Some(corners)
    }
}

fn iter_output_blocks(content: &str) -> Vec<(String, String)> {
    let regex = cached_regex!(r#"(?m)^[ \t]*output[ \t]+"([^"]+)"[ \t]*\{"#);
    let mut result = Vec::new();
    for caps in regex.captures_iter(content) {
        let Some(full) = caps.get(0) else { continue };
        let Some(name) = caps.get(1) else { continue };
        let Some(offset) = content[full.start()..full.end()].rfind('{') else {
            continue;
        };
        let opening = full.start() + offset;
        let Some(closing) = matching_brace(content, opening) else {
            continue;
        };
        result.push((
            name.as_str().to_owned(),
            content[opening + 1..closing].to_owned(),
        ));
    }
    result
}

fn get_hot_corners() -> Result<Outcome> {
    let flattened = strip_line_comments(&flatten_config(&root_config(), &mut HashSet::new()));
    let gestures = extract_block(&flattened, "gestures", true);
    let global = gestures
        .as_deref()
        .and_then(|block| parse_hot_corners(extract_block(block, "hot-corners", true)))
        .unwrap_or_else(|| vec!["topLeft".into()]);

    let mut overrides = BTreeMap::new();
    for (name, block) in iter_output_blocks(&flattened) {
        if let Some(value) = parse_hot_corners(extract_block(&block, "hot-corners", true)) {
            overrides.insert(name, value);
        }
    }

    let mut effective = Map::new();
    if let Ok((raw, 0)) = run_niri(&["-j", "outputs"])
        && let Ok(Value::Object(outputs)) = serde_json::from_str::<Value>(&raw)
    {
        for (connector, data) in outputs {
            let identity = ["make", "model", "serial"]
                .iter()
                .filter_map(|key| data.get(*key).and_then(Value::as_str))
                .filter(|value| !value.trim().is_empty())
                .collect::<Vec<_>>()
                .join(" ");
            let value = overrides
                .get(&connector)
                .or_else(|| overrides.get(&identity))
                .cloned()
                .unwrap_or_else(|| global.clone());
            effective.insert(connector, json!(value));
        }
    }

    Ok(Outcome::ok(json!({
        "global": global,
        "overrides": overrides,
        "effective": effective,
    })))
}

fn get_layout() -> Result<Outcome> {
    let mut result = json!({
        "gaps": 25,
        "center_focused": "never",
        "always_center_single_column": true,
        "empty_workspace_above_first": false,
        "default_column_display": "normal",
        "border": {"enabled": false, "width": 4, "active_color": "#707070", "inactive_color": "#d0d0d0", "urgent_color": "#cc4444"},
        "focus_ring": {"enabled": false, "width": 1, "active_color": "#808080", "inactive_color": "#505050"},
        "shadow": {"enabled": true, "softness": 30, "spread": 5, "offset_x": 0, "offset_y": 5, "color": "#0007"},
        "struts": {"left": 0, "right": 0, "top": 0, "bottom": 0},
        "overview_zoom": 0.75
    });
    let path = resolve_section_file("config.d/20-layout-and-overview.kdl");
    let Ok(content) = fs::read_to_string(path) else {
        return Ok(Outcome::ok(result));
    };
    let clean = strip_line_comments(&content);
    if let Some(layout) = extract_block(&clean, "layout", true) {
        if let Some(value) = numeric_value(&layout, "gaps") {
            result["gaps"] = json!(value as i64);
        }
        if let Some(value) = quoted_value(&layout, "center-focused-column") {
            result["center_focused"] = json!(value);
        }
        if let Some(value) = quoted_value(&layout, "default-column-display") {
            result["default_column_display"] = json!(value);
        }
        let center_always = result["center_focused"].as_str() == Some("always");
        result["always_center_single_column"] =
            json!(center_always || has_flag(&layout, "always-center-single-column"));
        result["empty_workspace_above_first"] =
            json!(has_flag(&layout, "empty-workspace-above-first"));

        let offset_re = cached_regex!(r"(?m)^[ \t]*offset[ \t]+x=([-0-9.]+)[ \t]+y=([-0-9.]+)");
        for (section, key) in [
            ("border", "border"),
            ("focus-ring", "focus_ring"),
            ("shadow", "shadow"),
        ] {
            if let Some(block) = extract_block(&layout, section, true) {
                result[key]["enabled"] = json!(!has_flag(&block, "off"));
                if let Some(value) = numeric_value(&block, "width")
                    && result[key].get("width").is_some()
                {
                    result[key]["width"] = json!(value as i64);
                }
                for (kdl, json_key) in [
                    ("active-color", "active_color"),
                    ("inactive-color", "inactive_color"),
                    ("urgent-color", "urgent_color"),
                    ("color", "color"),
                ] {
                    if let Some(value) = quoted_value(&block, kdl)
                        && result[key].get(json_key).is_some()
                    {
                        result[key][json_key] = json!(value);
                    }
                }
                if key == "shadow" {
                    if let Some(value) = numeric_value(&block, "softness") {
                        result[key]["softness"] = json!(value as i64);
                    }
                    if let Some(value) = numeric_value(&block, "spread") {
                        result[key]["spread"] = json!(value as i64);
                    }
                    if let Some(caps) = offset_re.captures(&block) {
                        result[key]["offset_x"] =
                            json!(caps[1].parse::<f64>().unwrap_or(0.0) as i64);
                        result[key]["offset_y"] =
                            json!(caps[2].parse::<f64>().unwrap_or(0.0) as i64);
                    }
                }
            }
        }
        if let Some(struts) = extract_block(&layout, "struts", true) {
            for edge in ["left", "right", "top", "bottom"] {
                if let Some(value) = numeric_value(&struts, edge) {
                    result["struts"][edge] = json!(value as i64);
                }
            }
        }
    }
    if let Some(overview) = extract_block(&clean, "overview", true)
        && let Some(value) = numeric_value(&overview, "zoom")
    {
        result["overview_zoom"] = json!(value);
    }
    Ok(Outcome::ok(result))
}

fn animation_defaults(kind: &str) -> Value {
    let (damping, stiffness, epsilon) = match kind {
        "window-close" => (0.18, 300.0, 0.0001),
        "window-movement" => (0.98, 900.0, 0.0001),
        "exit-confirmation-open-close" => (0.6, 500.0, 0.01),
        "overview-open-close" => (1.0, 800.0, 0.0001),
        "recent-windows-close" => (1.0, 800.0, 0.001),
        _ => (0.98, 300.0, 0.0001),
    };
    json!({"mode": "spring", "damping_ratio": damping, "stiffness": stiffness, "epsilon": epsilon})
}

fn has_custom_shader(type_block: Option<&str>) -> bool {
    let Some(block) = type_block else {
        return false;
    };
    kdl_top_level_statements(block).iter().any(|stmt| {
        stmt == "custom-shader"
            || stmt.starts_with("custom-shader ")
            || stmt.starts_with("custom-shader\t")
    })
}

fn kdl_top_level_statement_spans(block: &str) -> (String, Vec<(usize, usize)>) {
    let view = kdl_structural_view(block);
    let mut spans = Vec::new();
    let mut depth = 0i32;
    let mut stmt_start = 0usize;
    for (idx, ch) in view.char_indices() {
        if ch == '{' {
            if depth == 0 && stmt_start < idx && !view[stmt_start..idx].trim().is_empty() {
                spans.push((stmt_start, idx));
            }
            depth += 1;
        } else if ch == '}' {
            depth = (depth - 1).max(0);
            if depth == 0 {
                stmt_start = idx + 1;
            }
        } else if depth == 0 && (ch == '\n' || ch == ';') {
            if stmt_start < idx && !view[stmt_start..idx].trim().is_empty() {
                spans.push((stmt_start, idx));
            }
            stmt_start = idx + 1;
        }
    }
    if depth == 0 && stmt_start < view.len() && !view[stmt_start..].trim().is_empty() {
        spans.push((stmt_start, view.len()));
    }
    (view, spans)
}

fn extract_custom_shader_path(type_block: Option<&str>) -> Option<String> {
    let block = type_block?;
    let path_re = cached_regex!(r#"(?:^|[ \t])path[ \t]*=[ \t]*"((?:\\.|[^"\\])*)""#);
    let (view, spans) = kdl_top_level_statement_spans(block);
    for (s, e) in spans {
        let vstmt = view[s..e].trim();
        if (vstmt.starts_with("custom-shader ") || vstmt.starts_with("custom-shader\t"))
            && let Some(kw_rel) = view[s..e].find("custom-shader")
        {
            let offset = s + kw_rel + "custom-shader".len();
            let raw_rest = &block[offset..e];
            let view_rest = &view[offset..e];
            for caps in path_re.captures_iter(raw_rest) {
                if let Some(m) = caps.get(0)
                    && !view_rest[m.start()..m.end()].trim_start().is_empty()
                    && let Some(val) = caps.get(1)
                {
                    return Some(val.as_str().replace("\\\"", "\"").replace("\\\\", "\\"));
                }
            }
        }
    }
    None
}

fn resolve_shader_file_path(anim_file: &Path, raw_path: &str) -> PathBuf {
    let trimmed = raw_path.trim();
    if let Some(rest) = trimmed.strip_prefix("~/") {
        return home_dir().join(rest);
    }
    let p = PathBuf::from(trimmed);
    if p.is_absolute() {
        return p;
    }
    anim_file
        .parent()
        .map_or_else(|| config_dir().join(&p), |parent| parent.join(&p))
}

fn external_shader_targets(anim_file: &Path, anim_type: &str, existing_path: Option<&str>) -> (PathBuf, String) {
    if let Some(raw) = existing_path
        && !raw.trim().is_empty()
    {
        return (resolve_shader_file_path(anim_file, raw), raw.to_owned());
    }
    let file_name = if anim_type == "window-open" {
        "alis-window-open.glsl"
    } else {
        "alis-window-close.glsl"
    };
    if anim_file
        .parent()
        .is_some_and(|p| p.file_name() == Some(std::ffi::OsStr::new("config.d")))
        && let Some(cfg_root) = anim_file.parent().and_then(|p| p.parent())
    {
        return (
            cfg_root.join("shaders").join(file_name),
            format!("../shaders/{file_name}"),
        );
    }
    if anim_file.parent().is_some_and(|p| p == config_dir()) {
        return (
            config_dir().join("shaders").join(file_name),
            format!("shaders/{file_name}"),
        );
    }
    let disk_path = config_dir().join("shaders").join(file_name);
    let kdl_path = disk_path.to_string_lossy().into_owned();
    (disk_path, kdl_path)
}

fn effective_shader_text(type_block: Option<&str>, anim_file: &Path) -> String {
    let Some(block) = type_block else {
        return String::new();
    };
    if let Some(raw_path) = extract_custom_shader_path(Some(block)) {
        let resolved = resolve_shader_file_path(anim_file, &raw_path);
        return fs::read_to_string(resolved).unwrap_or_default();
    }
    block.to_owned()
}

fn detect_window_transition_with_file(
    open_block: Option<&str>,
    close_block: Option<&str>,
    anim_file: &Path,
) -> &'static str {
    let open_has = has_custom_shader(open_block);
    let close_has = has_custom_shader(close_block);
    if !open_has && !close_has {
        return "standard";
    }
    let open_src = effective_shader_text(open_block, anim_file);
    let close_src = effective_shader_text(close_block, anim_file);
    if open_has
        && close_has
        && (open_src.contains(ABYSS_LIQUID_TRANSITION_MARKER)
            || open_block.is_some_and(|b| b.contains(ABYSS_LIQUID_TRANSITION_MARKER)))
        && (close_src.contains(ABYSS_LIQUID_TRANSITION_MARKER)
            || close_block.is_some_and(|b| b.contains(ABYSS_LIQUID_TRANSITION_MARKER)))
    {
        return "abyss-liquid";
    }
    if open_has
        && close_has
        && (open_src.contains(FADE_TRANSITION_MARKER)
            || open_block.is_some_and(|b| b.contains(FADE_TRANSITION_MARKER)))
        && (close_src.contains(FADE_TRANSITION_MARKER)
            || close_block.is_some_and(|b| b.contains(FADE_TRANSITION_MARKER)))
    {
        return "fade";
    }
    "custom"
}

#[cfg(test)]
fn detect_window_transition(open_block: Option<&str>, close_block: Option<&str>) -> &'static str {
    detect_window_transition_with_file(open_block, close_block, &resolve_section_file("config.d/60-animations.kdl"))
}

fn open_screen_width_regex() -> &'static Regex {
    cached_regex!(
        r"(float[ \t]+abyss_open_screen_width[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+)([0-9]+(?:\.[0-9]+)?)([ \t]*;[ \t]*\})"
    )
}

fn open_screen_height_regex() -> &'static Regex {
    cached_regex!(
        r"(float[ \t]+abyss_open_screen_height[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+)([0-9]+(?:\.[0-9]+)?)([ \t]*;[ \t]*\})"
    )
}

fn bottom_edge_inset_regex() -> &'static Regex {
    cached_regex!(
        r"(float[ \t]+abyss_bottom_edge_inset[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+)([0-9]+(?:\.[0-9]+)?)([ \t]*;[ \t]*\})"
    )
}

fn validate_open_screen_width_value(value: &str) -> Option<f64> {
    let trimmed = value.trim();
    if trimmed.is_empty() || trimmed.contains('_') {
        return None;
    }
    let parsed = trimmed.parse::<f64>().ok()?;
    if !parsed.is_finite() {
        return None;
    }
    if parsed == 0.0 {
        return Some(0.0);
    }
    if (320.0..=16384.0).contains(&parsed) {
        Some(parsed)
    } else {
        None
    }
}

fn parse_open_screen_width(open_block: Option<&str>) -> f64 {
    let Some(block) = open_block else {
        return 0.0;
    };
    let Some(caps) = open_screen_width_regex().captures(block) else {
        return 0.0;
    };
    validate_open_screen_width_value(&caps[2]).unwrap_or(0.0)
}

fn apply_open_screen_width_to_shader(shader: &str, width: f64) -> String {
    let re = open_screen_width_regex();
    let clean = if width == 0.0 { 0.0 } else { width };
    let literal = format!("{clean:.1}");
    re.replace(shader, |caps: &regex::Captures| {
        format!("{}{}{}", &caps[1], literal, &caps[3])
    })
    .into_owned()
}

fn validate_open_screen_height_value(value: &str) -> Option<f64> {
    let trimmed = value.trim();
    if trimmed.is_empty() || trimmed.contains('_') {
        return None;
    }
    let parsed = trimmed.parse::<f64>().ok()?;
    if !parsed.is_finite() {
        return None;
    }
    if parsed == 0.0 {
        return Some(0.0);
    }
    if (240.0..=16384.0).contains(&parsed) {
        Some(parsed)
    } else {
        None
    }
}

fn parse_open_screen_height(open_block: Option<&str>) -> f64 {
    let Some(block) = open_block else {
        return 0.0;
    };
    let Some(caps) = open_screen_height_regex().captures(block) else {
        return 0.0;
    };
    validate_open_screen_height_value(&caps[2]).unwrap_or(0.0)
}

fn apply_open_screen_height_to_shader(shader: &str, height: f64) -> String {
    let re = open_screen_height_regex();
    let clean = if height == 0.0 { 0.0 } else { height };
    let literal = format!("{clean:.1}");
    re.replace(shader, |caps: &regex::Captures| {
        format!("{}{}{}", &caps[1], literal, &caps[3])
    })
    .into_owned()
}

fn validate_bottom_edge_inset_value(value: &str) -> Option<f64> {
    let trimmed = value.trim();
    if trimmed.is_empty() || trimmed.contains('_') {
        return None;
    }
    let parsed = trimmed.parse::<f64>().ok()?;
    if !parsed.is_finite() {
        return None;
    }
    if (0.0..=160.0).contains(&parsed) {
        Some(if parsed == 0.0 { 0.0 } else { parsed })
    } else {
        None
    }
}

fn parse_bottom_edge_inset(open_block: Option<&str>, close_block: Option<&str>) -> f64 {
    let re = bottom_edge_inset_regex();
    for block in [open_block, close_block].into_iter().flatten() {
        if let Some(caps) = re.captures(block)
            && let Some(parsed) = validate_bottom_edge_inset_value(&caps[2])
        {
            return parsed;
        }
    }
    0.0
}

fn apply_bottom_edge_inset_to_shader(shader: &str, inset: f64) -> String {
    let re = bottom_edge_inset_regex();
    let clean = if inset == 0.0 { 0.0 } else { inset };
    let literal = format!("{clean:.1}");
    re.replace(shader, |caps: &regex::Captures| {
        format!("{}{}{}", &caps[1], literal, &caps[3])
    })
    .into_owned()
}

fn liquid_surface_regex() -> &'static Regex {
    cached_regex!(
        r"(vec3[ \t]+abyss_theme_surface[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+vec3\([ \t]*)([0-9]+(?:\.[0-9]+)?)[ \t]*,[ \t]*([0-9]+(?:\.[0-9]+)?)[ \t]*,[ \t]*([0-9]+(?:\.[0-9]+)?)([ \t]*\)[ \t]*;[ \t]*\})"
    )
}

fn liquid_accent_regex() -> &'static Regex {
    cached_regex!(
        r"(vec3[ \t]+abyss_theme_accent[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+vec3\([ \t]*)([0-9]+(?:\.[0-9]+)?)[ \t]*,[ \t]*([0-9]+(?:\.[0-9]+)?)[ \t]*,[ \t]*([0-9]+(?:\.[0-9]+)?)([ \t]*\)[ \t]*;[ \t]*\})"
    )
}

fn liquid_opacity_regex() -> &'static Regex {
    cached_regex!(
        r"(float[ \t]+abyss_theme_surface_opacity[ \t]*\([ \t]*\)[ \t]*\{[ \t]*return[ \t]+)([0-9]+(?:\.[0-9]+)?)([ \t]*;[ \t]*\})"
    )
}

fn validate_liquid_opacity_value(value: &str) -> Option<f64> {
    let trimmed = value.trim();
    if trimmed.is_empty() || trimmed.contains('_') {
        return None;
    }
    let parsed = trimmed.parse::<f64>().ok()?;
    if !parsed.is_finite() {
        return None;
    }
    if (0.0..=1.0).contains(&parsed) {
        Some(if parsed == 0.0 {
            0.0
        } else {
            (parsed * 1000.0).round() / 1000.0
        })
    } else {
        None
    }
}

fn parse_liquid_opacity(open_block: Option<&str>, close_block: Option<&str>) -> f64 {
    let re = liquid_opacity_regex();
    for block in [open_block, close_block].into_iter().flatten() {
        if let Some(caps) = re.captures(block)
            && let Some(parsed) = validate_liquid_opacity_value(&caps[2])
        {
            return parsed;
        }
    }
    1.0
}

fn apply_liquid_opacity_to_shader(shader: &str, opacity: f64) -> String {
    let re = liquid_opacity_regex();
    let clean = if opacity == 0.0 {
        0.0
    } else {
        opacity.clamp(0.0, 1.0)
    };
    let literal = format!("{clean:.3}");
    re.replace(shader, |caps: &regex::Captures| {
        format!("{}{}{}", &caps[1], literal, &caps[3])
    })
    .into_owned()
}

fn parse_hex6_color(token: &str) -> Option<String> {
    let trimmed = token.trim();
    let hex = trimmed.strip_prefix('#').unwrap_or(trimmed);
    if hex.len() != 6 || !hex.bytes().all(|b| b.is_ascii_hexdigit()) {
        return None;
    }
    Some(format!("#{}", hex.to_ascii_lowercase()))
}

fn validate_liquid_theme_value(value: &str) -> Option<(String, String)> {
    let parts: Vec<&str> = value.split(',').collect();
    if parts.len() != 2 {
        return None;
    }
    let surface_hex = parse_hex6_color(parts[0])?;
    let accent_hex = parse_hex6_color(parts[1])?;
    Some((surface_hex, accent_hex))
}

fn hex_to_vec3_literal(hex6: &str) -> String {
    let trimmed = hex6.trim();
    let raw = trimmed.strip_prefix('#').unwrap_or(trimmed);
    let Some(bytes) = (raw.len() == 6 && raw.is_ascii()).then_some(raw.as_bytes()) else {
        return "0.000, 0.000, 0.000".to_owned();
    };
    let parse_channel = |pair: &[u8]| -> f64 {
        std::str::from_utf8(pair)
            .ok()
            .and_then(|s| u8::from_str_radix(s, 16).ok())
            .map_or(0.0, |v| f64::from(v) / 255.0)
    };
    let r = parse_channel(&bytes[0..2]);
    let g = parse_channel(&bytes[2..4]);
    let b = parse_channel(&bytes[4..6]);
    format!("{r:.3}, {g:.3}, {b:.3}")
}

fn vec3_to_hex(r_str: &str, g_str: &str, b_str: &str) -> Option<String> {
    let mut vals = [0u8; 3];
    for (idx, tok) in [r_str, g_str, b_str].into_iter().enumerate() {
        let parsed = tok.parse::<f64>().ok()?;
        if !parsed.is_finite() || !(0.0..=1.0).contains(&parsed) {
            return None;
        }
        vals[idx] = (parsed * 255.0 + 0.5).floor().clamp(0.0, 255.0) as u8;
    }
    Some(format!("#{:02x}{:02x}{:02x}", vals[0], vals[1], vals[2]))
}

fn parse_liquid_theme_colors(open_block: Option<&str>, close_block: Option<&str>) -> (String, String) {
    let mut surface_hex = String::new();
    let mut accent_hex = String::new();
    let surf_re = liquid_surface_regex();
    let acc_re = liquid_accent_regex();
    for block in [open_block, close_block].into_iter().flatten() {
        if surface_hex.is_empty()
            && let Some(caps) = surf_re.captures(block)
            && let Some(parsed) = vec3_to_hex(&caps[2], &caps[3], &caps[4])
        {
            surface_hex = parsed;
        }
        if accent_hex.is_empty()
            && let Some(caps) = acc_re.captures(block)
            && let Some(parsed) = vec3_to_hex(&caps[2], &caps[3], &caps[4])
        {
            accent_hex = parsed;
        }
    }
    (surface_hex, accent_hex)
}

fn apply_liquid_theme_to_shader(shader: &str, surface_hex: &str, accent_hex: &str) -> String {
    let mut out = shader.to_owned();
    if !surface_hex.is_empty() {
        let re = liquid_surface_regex();
        let lit = hex_to_vec3_literal(surface_hex);
        out = re
            .replace(&out, |caps: &regex::Captures| {
                format!("{}{}{}", &caps[1], lit, &caps[5])
            })
            .into_owned();
    }
    if !accent_hex.is_empty() {
        let re = liquid_accent_regex();
        let lit = hex_to_vec3_literal(accent_hex);
        out = re
            .replace(&out, |caps: &regex::Captures| {
                format!("{}{}{}", &caps[1], lit, &caps[5])
            })
            .into_owned();
    }
    out
}

fn render_window_transition_shader(
    anim_type: &str,
    style: &str,
    open_screen_width: f64,
    surface_hex: &str,
    accent_hex: &str,
    open_screen_height: f64,
    bottom_edge_inset: f64,
    liquid_opacity: f64,
) -> (u32, &'static str, String) {
    if style == "abyss-liquid" {
        let raw_shader = if anim_type == "window-open" {
            let with_w = apply_open_screen_width_to_shader(
                ABYSS_LIQUID_OPEN_SHADER.trim_matches('\n'),
                open_screen_width,
            );
            apply_open_screen_height_to_shader(&with_w, open_screen_height)
        } else {
            ABYSS_LIQUID_CLOSE_SHADER.trim_matches('\n').to_owned()
        };
        let with_inset = apply_bottom_edge_inset_to_shader(&raw_shader, bottom_edge_inset);
        let with_theme = apply_liquid_theme_to_shader(&with_inset, surface_hex, accent_hex);
        let shader = apply_liquid_opacity_to_shader(&with_theme, liquid_opacity);
        return (950, "linear", shader);
    }
    let duration = if anim_type == "window-open" { 160 } else { 140 };
    let raw_shader = if anim_type == "window-open" {
        FADE_OPEN_SHADER.trim_matches('\n')
    } else {
        FADE_CLOSE_SHADER.trim_matches('\n')
    };
    (duration, "ease-out-quad", raw_shader.to_owned())
}

fn render_external_transition_kdl_body(anim_type: &str, style: &str, kdl_path: &str) -> String {
    let (duration, curve, marker) = if style == "abyss-liquid" {
        (950, "linear", ABYSS_LIQUID_TRANSITION_MARKER)
    } else {
        (
            if anim_type == "window-open" { 160 } else { 140 },
            "ease-out-quad",
            FADE_TRANSITION_MARKER,
        )
    };
    format!(
        "        duration-ms {duration}\n        curve \"{curve}\"\n        /* {marker} */\n        custom-shader path={}\n",
        format_kdl_string(kdl_path)
    )
}

fn render_window_transition_body(
    anim_type: &str,
    style: &str,
    open_screen_width: f64,
    surface_hex: &str,
    accent_hex: &str,
    open_screen_height: f64,
    bottom_edge_inset: f64,
    liquid_opacity: f64,
) -> String {
    if style == "abyss-liquid" {
        let (duration, raw_shader) = if anim_type == "window-open" {
            let with_w = apply_open_screen_width_to_shader(
                ABYSS_LIQUID_OPEN_SHADER.trim_matches('\n'),
                open_screen_width,
            );
            (950, apply_open_screen_height_to_shader(&with_w, open_screen_height))
        } else {
            (950, ABYSS_LIQUID_CLOSE_SHADER.trim_matches('\n').to_owned())
        };
        let with_inset = apply_bottom_edge_inset_to_shader(&raw_shader, bottom_edge_inset);
        let with_theme = apply_liquid_theme_to_shader(&with_inset, surface_hex, accent_hex);
        let shader = apply_liquid_opacity_to_shader(&with_theme, liquid_opacity);
        let indented = shader
            .split('\n')
            .map(|line| {
                if line.is_empty() {
                    String::new()
                } else {
                    format!("            {line}")
                }
            })
            .collect::<Vec<_>>()
            .join("\n");
        return format!(
            "        duration-ms {duration}\n        curve \"linear\"\n        custom-shader r#\"\n{indented}\n        \"#\n"
        );
    }
    if style == "fade" {
        let (duration, raw_shader) = if anim_type == "window-open" {
            (160, FADE_OPEN_SHADER.trim_matches('\n'))
        } else {
            (140, FADE_CLOSE_SHADER.trim_matches('\n'))
        };
        let indented = raw_shader
            .split('\n')
            .map(|line| {
                if line.is_empty() {
                    String::new()
                } else {
                    format!("            {line}")
                }
            })
            .collect::<Vec<_>>()
            .join("\n");
        return format!(
            "        duration-ms {duration}\n        curve \"ease-out-quad\"\n        custom-shader r#\"\n{indented}\n        \"#\n"
        );
    }
    let duration = if anim_type == "window-open" { 200 } else { 175 };
    format!("        duration-ms {duration}\n        curve \"ease-out-quad\"\n")
}

fn replace_animation_type_block(content: &str, anim_type: &str, body: &str) -> Result<String> {
    let Some((_, anim_start, anim_end, _)) = find_block_bounds(content, "animations", true) else {
        let trimmed = content.trim_end_matches('\n');
        let prefix = if trimmed.is_empty() {
            String::new()
        } else {
            format!("{trimmed}\n\n")
        };
        return Ok(format!(
            "{prefix}animations {{\n    {anim_type} {{\n{body}    }}\n}}\n"
        ));
    };
    let anim_inner = &content[anim_start..anim_end];
    let next_anim = if let Some((_, sub_start, sub_end, _)) =
        find_block_bounds(anim_inner, anim_type, true)
    {
        let existing_clean = strip_line_comments(&anim_inner[sub_start..sub_end]);
        let off_line = if has_top_level_flag(&existing_clean, "off") {
            "        off\n"
        } else {
            ""
        };
        let next_sub = format!("\n{off_line}{body}    ");
        format!(
            "{}{}{}",
            &anim_inner[..sub_start],
            next_sub,
            &anim_inner[sub_end..]
        )
    } else {
        let trimmed = anim_inner.trim_end_matches([' ', '\t', '\n', '\r']);
        format!("{trimmed}\n    {anim_type} {{\n{body}    }}\n")
    };
    Ok(format!(
        "{}{}{}",
        &content[..anim_start],
        next_anim,
        &content[anim_end..]
    ))
}

fn get_animations() -> Result<Outcome> {
    let mut types = Map::new();
    for kind in ANIMATION_TYPES {
        types.insert((*kind).into(), animation_defaults(kind));
    }
    let mut result = json!({
        "enabled": true,
        "slowdown": 1.0,
        "window_transition": "standard",
        "open_screen_width": 0.0,
        "open_screen_height": 0.0,
        "bottom_edge_inset": 0.0,
        "liquid_surface_color": "",
        "liquid_accent_color": "",
        "liquid_surface_opacity": 1.0,
        "types": types
    });
    let path = resolve_section_file("config.d/60-animations.kdl");
    let Ok(content) = fs::read_to_string(&path) else {
        return Ok(Outcome::ok(result));
    };
    let clean = strip_line_comments(&content);
    let Some(block) = extract_block(&clean, "animations", true) else {
        return Ok(Outcome::ok(result));
    };
    result["enabled"] = json!(!has_top_level_flag(&block, "off"));
    let slowdown_re = cached_regex!(r"^slowdown[ \t]+([\d.]+)");
    for stmt in split_kdl_header_statements(&mask_kdl_shader_strings(&block)) {
        if let Some(caps) = slowdown_re.captures(&stmt)
            && let Ok(value) = caps[1].parse::<f64>()
        {
            result["slowdown"] = json!(value);
            break;
        }
    }
    let spring_re = cached_regex!(r"^spring[ \t]+(.*)");
    let duration_re = cached_regex!(r"^duration-ms[ \t]+(\d+)");
    let curve_re = cached_regex!(r#"^curve[ \t]+"([^"]*)"(.*)"#);
    let mut open_block: Option<String> = None;
    let mut close_block: Option<String> = None;
    for kind in ANIMATION_TYPES {
        let Some(type_block) = extract_block(&block, kind, true) else {
            continue;
        };
        if *kind == "window-open" {
            open_block = Some(type_block.clone());
        } else if *kind == "window-close" {
            close_block = Some(type_block.clone());
        }
        let header_stmts = split_kdl_header_statements(&mask_kdl_shader_strings(&type_block));
        let mut spring_params: Option<String> = None;
        let mut duration_val: Option<i64> = None;
        let mut curve_name: Option<String> = None;
        let mut curve_args = String::new();
        for stmt in &header_stmts {
            if spring_params.is_none()
                && let Some(caps) = spring_re.captures(stmt)
            {
                spring_params = Some(caps[1].to_owned());
            }
            if duration_val.is_none()
                && let Some(caps) = duration_re.captures(stmt)
                && let Ok(parsed) = caps[1].parse::<i64>()
            {
                duration_val = Some(parsed);
            }
            if curve_name.is_none()
                && let Some(caps) = curve_re.captures(stmt)
            {
                curve_name = Some(caps[1].to_owned());
                curve_args = caps[2].trim().to_owned();
            }
        }
        let mut settings = animation_defaults(kind);
        if let Some(params) = spring_params {
            settings["mode"] = json!("spring");
            for token in params.split_whitespace() {
                let Some((parameter, raw_value)) = token.split_once('=') else {
                    continue;
                };
                let key = match parameter {
                    "damping-ratio" => "damping_ratio",
                    "stiffness" => "stiffness",
                    "epsilon" => "epsilon",
                    _ => continue,
                };
                if let Ok(value) = raw_value.parse::<f64>() {
                    settings[key] = json!(value);
                }
            }
        } else if duration_val.is_some() || curve_name.is_some() {
            settings = json!({
                "mode": "easing",
                "duration_ms": duration_val.unwrap_or(150),
                "curve": curve_name.unwrap_or_else(|| "ease-out-expo".into()),
                "curve_args": curve_args
            });
        }
        if has_top_level_flag(&type_block, "off") {
            settings["off"] = json!(true);
        }
        result["types"][*kind] = settings;
    }
    let transition =
        detect_window_transition_with_file(open_block.as_deref(), close_block.as_deref(), &path);
    let open_src = effective_shader_text(open_block.as_deref(), &path);
    let close_src = effective_shader_text(close_block.as_deref(), &path);
    result["window_transition"] = json!(transition);
    result["open_screen_width"] = json!(if transition == "abyss-liquid" {
        parse_open_screen_width(Some(open_src.as_str()))
    } else {
        0.0
    });
    result["open_screen_height"] = json!(if transition == "abyss-liquid" {
        parse_open_screen_height(Some(open_src.as_str()))
    } else {
        0.0
    });
    result["bottom_edge_inset"] = json!(if transition == "abyss-liquid" {
        parse_bottom_edge_inset(Some(open_src.as_str()), Some(close_src.as_str()))
    } else {
        0.0
    });
    if transition == "abyss-liquid" {
        let (liq_surface, liq_accent) =
            parse_liquid_theme_colors(Some(open_src.as_str()), Some(close_src.as_str()));
        result["liquid_surface_color"] = json!(liq_surface);
        result["liquid_accent_color"] = json!(liq_accent);
        result["liquid_surface_opacity"] = json!(parse_liquid_opacity(
            Some(open_src.as_str()),
            Some(close_src.as_str()),
        ));
    }
    Ok(Outcome::ok(result))
}

fn is_global_window_rule_block(block: &str) -> bool {
    let clean = strip_line_comments(block);
    let match_re = cached_regex!(r"(?m)^[ \t]*(?:match|exclude)\b");
    !match_re.is_match(&clean)
}

fn get_window_rules() -> Result<Outcome> {
    let mut result =
        json!({"corner_radius": 16, "clip_to_geometry": true, "inactive_opacity": 0.9});
    let primary = resolve_section_file("config.d/30-window-rules.kdl");
    let mut paths = vec![primary.clone()];
    let extra = config_dir().join("config.d/90-user-extra.kdl");
    if extra != primary && extra.exists() && root_includes("config.d/90-user-extra.kdl") {
        paths.push(extra);
    }
    let regex = cached_regex!(r"(?m)^[ \t]*window-rule[ \t]*\{");
    for path in paths {
        let Ok(content) = fs::read_to_string(path) else {
            continue;
        };
        for matched in regex.find_iter(&content) {
            if brace_depth_before(&content, matched.start()) != 0 {
                continue;
            }
            let opening =
                content[matched.start()..matched.end()].rfind('{').unwrap() + matched.start();
            let Some(closing) = matching_brace(&content, opening) else {
                continue;
            };
            let clean_block = strip_line_comments(&content[opening + 1..closing]);
            if clean_block.contains("is-active=false") || clean_block.contains("is-active = false")
            {
                if let Some(value) = numeric_value(&clean_block, "opacity") {
                    result["inactive_opacity"] = json!(value);
                }
            } else if is_global_window_rule_block(&clean_block) {
                if let Some(value) = numeric_value(&clean_block, "geometry-corner-radius") {
                    result["corner_radius"] = json!(value as i64);
                }
                if let Some(value) = bool_line_value(&clean_block, "clip-to-geometry") {
                    result["clip_to_geometry"] = json!(value);
                }
            }
        }
    }
    Ok(Outcome::ok(result))
}

fn list_cursor_themes() -> Result<Outcome> {
    let mut themes = BTreeSet::new();
    let data_home = std::env::var_os("XDG_DATA_HOME")
        .map(PathBuf::from)
        .unwrap_or_else(|| home_dir().join(".local/share"));
    for directory in [
        data_home.join("icons"),
        PathBuf::from("/usr/share/icons"),
        home_dir().join(".icons"),
    ] {
        let Ok(entries) = fs::read_dir(directory) else {
            continue;
        };
        for entry in entries.flatten() {
            let path = entry.path();
            if path.join("cursors").is_dir()
                && let Some(name) = path.file_name().and_then(|name| name.to_str())
            {
                themes.insert(name.to_owned());
            }
        }
    }
    Ok(Outcome::ok(json!(themes.into_iter().collect::<Vec<_>>())))
}

fn validate() -> Result<Outcome> {
    let config = root_config();
    if !config.exists() {
        return Ok(Outcome::ok(json!({
            "valid": false,
            "config_path": config.to_string_lossy(),
            "output": "config.kdl not found"
        })));
    }
    let output = Command::new("niri")
        .args(["validate", "-c"])
        .arg(&config)
        .output();
    match output {
        Ok(output) => {
            let mut text = String::from_utf8_lossy(&output.stdout).into_owned();
            text.push_str(&String::from_utf8_lossy(&output.stderr));
            Ok(Outcome::ok(json!({
                "valid": output.status.success(),
                "config_path": config.to_string_lossy(),
                "output": text.trim()
            })))
        }
        Err(error) => Ok(Outcome::ok(json!({
            "valid": false,
            "config_path": config.to_string_lossy(),
            "output": error.to_string()
        }))),
    }
}

fn meaningful_lines(text: &str) -> Vec<String> {
    text.lines()
        .filter(|line| !line.trim().is_empty() && !line.trim_start().starts_with("//"))
        .map(|line| line.trim_end().to_owned())
        .collect()
}

// Match Python's difflib.SequenceMatcher edit ordering for the UI preview.
// A set difference loses moved/repeated lines and can hide a real override.
fn customization_diff_preview(default: &[String], user: &[String]) -> Vec<String> {
    let mut b2j: HashMap<&str, Vec<usize>> = HashMap::new();
    for (j, line) in user.iter().enumerate() {
        b2j.entry(line).or_default().push(j);
    }
    if user.len() >= 200 {
        let popular = user.len() / 100 + 1;
        b2j.retain(|_, positions| positions.len() <= popular);
    }

    let mut queue = vec![(0, default.len(), 0, user.len())];
    let mut matches = Vec::new();
    while let Some((alo, ahi, blo, bhi)) = queue.pop() {
        let (mut best_i, mut best_j, mut best_len) = (alo, blo, 0);
        let mut j2len: HashMap<usize, usize> = HashMap::new();
        for (i, line) in default.iter().enumerate().take(ahi).skip(alo) {
            let mut next = HashMap::new();
            if let Some(positions) = b2j.get(line.as_str()) {
                for &j in positions {
                    if j < blo {
                        continue;
                    }
                    if j >= bhi {
                        break;
                    }
                    let len = j
                        .checked_sub(1)
                        .and_then(|prior| j2len.get(&prior))
                        .copied()
                        .unwrap_or(0)
                        + 1;
                    next.insert(j, len);
                    if len > best_len {
                        (best_i, best_j, best_len) = (i + 1 - len, j + 1 - len, len);
                    }
                }
            }
            j2len = next;
        }
        while best_i > alo && best_j > blo && default[best_i - 1] == user[best_j - 1] {
            best_i -= 1;
            best_j -= 1;
            best_len += 1;
        }
        while best_i + best_len < ahi
            && best_j + best_len < bhi
            && default[best_i + best_len] == user[best_j + best_len]
        {
            best_len += 1;
        }
        if best_len > 0 {
            matches.push((best_i, best_j, best_len));
            if alo < best_i && blo < best_j {
                queue.push((alo, best_i, blo, best_j));
            }
            if best_i + best_len < ahi && best_j + best_len < bhi {
                queue.push((best_i + best_len, ahi, best_j + best_len, bhi));
            }
        }
    }
    matches.sort_unstable();
    matches.push((default.len(), user.len(), 0));
    let (mut ai, mut bj) = (0, 0);
    let mut preview = Vec::new();
    for (i, j, len) in matches {
        for line in &default[ai..i] {
            preview.push(format!("-{line}"));
            if preview.len() == 8 {
                return preview;
            }
        }
        for line in &user[bj..j] {
            preview.push(format!("+{line}"));
            if preview.len() == 8 {
                return preview;
            }
        }
        ai = i + len;
        bj = j + len;
    }
    preview
}

fn defaults_dir(override_path: Option<&Path>) -> Result<PathBuf> {
    if let Some(path) = override_path {
        return Ok(path.to_path_buf());
    }
    if let Some(root) = std::env::var_os("ALIS_SHELL_ROOT") {
        let path = PathBuf::from(root).join("defaults/niri");
        if path.is_dir() {
            return Ok(path);
        }
    }

    // The settings UI launches alis-native from an arbitrary process working
    // directory. Resolve the shipped defaults from the binary location before
    // consulting cwd so direct native invocations work in both repo and
    // installed native/bin layouts.
    if let Ok(executable) = std::env::current_exe()
        && let Some(parent) = executable.parent()
    {
        for ancestor in parent.ancestors() {
            let candidate = ancestor.join("defaults/niri");
            if candidate.is_dir() {
                return Ok(candidate);
            }
        }
    }

    let cwd = std::env::current_dir()?;
    let candidate = cwd.join("defaults/niri");
    if candidate.is_dir() {
        return Ok(candidate);
    }
    bail!("defaults_dir_not_found")
}

fn detect_customizations(default_override: Option<&Path>) -> Result<Outcome> {
    let defaults = defaults_dir(default_override)?;
    let config = config_dir();
    let mut files = Vec::new();
    let mut managed = 0usize;
    let mut extra = 0usize;
    let mut generated = 0usize;
    let mut user_extra = 0usize;

    for relative in DEFAULT_NIRI_FILES {
        let user_path = config.join(relative);
        let default_path = defaults.join(relative);
        if !user_path.exists() || !default_path.exists() {
            continue;
        }
        let user = fs::read_to_string(&user_path)?;
        let default = fs::read_to_string(&default_path)?;
        if *relative == "config.d/90-user-extra.kdl" {
            let lines = meaningful_lines(&user);
            if !lines.is_empty() {
                user_extra += 1;
                files.push(json!({
                    "path": relative,
                    "kind": "user-extra",
                    "reason": "User-owned extension file for personal Niri rules.",
                    "preview": lines.iter().take(8).collect::<Vec<_>>(),
                    "line_count": lines.len()
                }));
            }
            continue;
        }
        let user_lines = meaningful_lines(&user);
        let default_lines = meaningful_lines(&default);
        if user_lines == default_lines {
            continue;
        }
        managed += 1;
        let preview = customization_diff_preview(&default_lines, &user_lines);
        files.push(json!({
            "path": relative,
            "kind": "managed-override",
            "reason": "This managed Niri file differs from the shipped Alis default.",
            "preview": if preview.is_empty() { user_lines.iter().take(8).cloned().collect::<Vec<_>>() } else { preview },
            "line_count": user_lines.len()
        }));
    }

    let default_set = DEFAULT_NIRI_FILES.iter().copied().collect::<HashSet<_>>();
    let config_d = config.join("config.d");
    if let Ok(entries) = fs::read_dir(config_d) {
        let mut paths = entries
            .flatten()
            .map(|entry| entry.path())
            .filter(|path| path.extension().is_some_and(|ext| ext == "kdl"))
            .collect::<Vec<_>>();
        paths.sort();
        for path in paths {
            let relative = path
                .strip_prefix(&config)
                .unwrap_or(&path)
                .to_string_lossy()
                .into_owned();
            if default_set.contains(relative.as_str()) {
                continue;
            }
            let text = fs::read_to_string(&path)?;
            let lines = meaningful_lines(&text);
            if lines.is_empty() {
                continue;
            }
            let expected = relative == "config.d/15-outputs.kdl";
            if expected {
                generated += 1;
            } else {
                extra += 1;
            }
            files.push(json!({
                "path": relative,
                "kind": if expected { "expected-generated" } else { "extra-file" },
                "reason": if expected {
                    "Generated by Niri output settings and expected in customized setups."
                } else {
                    "Additional user config file not shipped by Alis defaults."
                },
                "preview": lines.iter().take(8).collect::<Vec<_>>(),
                "line_count": lines.len()
            }));
        }
    }

    let actionable = managed + extra;
    Ok(Outcome::ok(json!({
        "customized": actionable > 0,
        "config_dir": config.to_string_lossy(),
        "summary": {
            "managed_override": managed,
            "extra_file": extra,
            "expected_generated": generated,
            "user_extra": user_extra,
            "actionable": actionable,
            "total": files.len()
        },
        "files": files
    })))
}

fn sync_backdrop_shadow(mode: &str) -> Result<Outcome> {
    if mode != "on" && mode != "off" {
        bail!("mode_must_be_on_or_off");
    }
    let path = resolve_section_file("config.d/90-user-extra.kdl");
    let content = fs::read_to_string(&path).unwrap_or_default();
    let pattern = Regex::new(&format!(
        r"(?s)\n?{}.*?{}\n?",
        regex::escape(BACKDROP_SHADOW_OVERRIDE_START),
        regex::escape(BACKDROP_SHADOW_OVERRIDE_END)
    ))?;
    let mut next = pattern.replace_all(&content, "\n").trim_end().to_owned();
    if mode == "on" {
        let block = format!(
            "{BACKDROP_SHADOW_OVERRIDE_START}\noverview {{\n    workspace-shadow {{\n        off\n    }}\n}}\n{BACKDROP_SHADOW_OVERRIDE_END}"
        );
        if next.is_empty() {
            next = format!("{block}\n");
        } else {
            next = format!("{next}\n\n{block}\n");
        }
    } else if !next.is_empty() {
        next.push('\n');
    }
    if next == content {
        return Ok(Outcome::ok(
            json!({"success": true, "file": path.to_string_lossy(), "changed": false}),
        ));
    }
    write_validated(&path, &next)
}

fn sync_cursor_env(theme: Option<&str>, size: Option<&str>) -> Result<()> {
    let env_dir = home_dir().join(".config/environment.d");
    fs::create_dir_all(&env_dir)?;
    let mut target = None;
    for candidate in ["alis.conf", "cursor.conf"] {
        let path = env_dir.join(candidate);
        if let Ok(content) = fs::read_to_string(&path)
            && (content.contains("XCURSOR_THEME=") || content.contains("XCURSOR_SIZE="))
        {
            target = Some(path);
            break;
        }
    }
    let target = target.unwrap_or_else(|| env_dir.join("cursor.conf"));
    let mut lines = fs::read_to_string(&target)
        .unwrap_or_default()
        .lines()
        .map(str::to_owned)
        .collect::<Vec<_>>();
    let mut found_theme = false;
    let mut found_size = false;
    for line in &mut lines {
        if let Some(theme) = theme
            && line.trim_start().starts_with("XCURSOR_THEME=")
        {
            *line = format!("XCURSOR_THEME={theme}");
            found_theme = true;
        }
        if let Some(size) = size
            && line.trim_start().starts_with("XCURSOR_SIZE=")
        {
            *line = format!("XCURSOR_SIZE={size}");
            found_size = true;
        }
    }
    if let Some(theme) = theme {
        if !found_theme {
            lines.push(format!("XCURSOR_THEME={theme}"));
        }
        let _ = Command::new("gsettings")
            .args(["set", "org.gnome.desktop.interface", "cursor-theme", theme])
            .status();
        if theme != "default" && !theme.is_empty() {
            let default_dir = home_dir().join(".local/share/icons/default");
            fs::create_dir_all(&default_dir)?;
            fs::write(
                default_dir.join("index.theme"),
                format!(
                    "[Icon Theme]\nName=Default\nComment=Default cursor theme\nInherits={theme}\n"
                ),
            )?;
        }
    }
    if let Some(size) = size {
        if !found_size {
            lines.push(format!("XCURSOR_SIZE={size}"));
        }
        let _ = Command::new("gsettings")
            .args(["set", "org.gnome.desktop.interface", "cursor-size", size])
            .status();
    }
    fs::write(&target, format!("{}\n", lines.join("\n")))?;
    let mut env = Vec::new();
    if let Some(theme) = theme {
        env.push(format!("XCURSOR_THEME={theme}"));
    }
    if let Some(size) = size {
        env.push(format!("XCURSOR_SIZE={size}"));
    }
    if !env.is_empty() {
        let _ = Command::new("systemctl")
            .args(["--user", "set-environment"])
            .args(env)
            .status();
    }
    Ok(())
}

fn sync_cursor() -> Result<Outcome> {
    let path = resolve_section_file("config.d/10-input-and-cursor.kdl");
    let content = fs::read_to_string(path).unwrap_or_default();
    let cursor = extract_block(&content, "cursor", true).unwrap_or_default();
    let theme = quoted_value(&cursor, "xcursor-theme");
    let size = numeric_value(&cursor, "xcursor-size").map(|value| (value as i64).to_string());
    if theme.is_none() && size.is_none() {
        bail!("no_cursor_theme_or_size");
    }
    sync_cursor_env(theme.as_deref(), size.as_deref())?;
    Ok(Outcome::ok(
        json!({"synced": true, "theme": theme, "size": size.and_then(|value| value.parse::<i64>().ok())}),
    ))
}

fn is_valid_xkb_layout_spec(raw: &str) -> bool {
    let trimmed = raw.trim();
    if trimmed.is_empty() || trimmed == "__custom__" {
        return false;
    }
    cached_regex!(
        r"^[A-Za-z0-9_-]+(?:\([A-Za-z0-9_-]+\))?(?:,[A-Za-z0-9_-]+(?:\([A-Za-z0-9_-]+\))?)*$"
    )
    .is_match(trimmed)
}

fn set_input(key: &str, value: &str) -> Result<Outcome> {
    let path = resolve_section_file("config.d/10-input-and-cursor.kdl");
    let mut content = fs::read_to_string(&path).context("input config file not found")?;
    let mut cursor_sync_theme = None;
    let mut cursor_sync_size = None;

    if !key.contains('.') {
        content = match key {
            "disable-power-key-handling" | "workspace-auto-back-and-forth" => {
                toggle_flag(&content, "input", key, value == "on", true)?
            }
            "warp-mouse-to-focus" if value == "off" => {
                remove_line_in_block(&content, "input", key, true)?
            }
            "warp-mouse-to-focus" => set_line_in_block(
                &content,
                "input",
                key,
                if value == "center-xy" {
                    "mode=\"center-xy\""
                } else if value == "center-xy-always" {
                    "mode=\"center-xy-always\""
                } else {
                    ""
                },
                true,
            )?,
            "focus-follows-mouse" if value == "off" => {
                remove_line_in_block(&content, "input", key, true)?
            }
            "focus-follows-mouse" => set_line_in_block(&content, "input", key, value, true)?,
            "mod-key" | "mod-key-nested" => {
                set_line_in_block(&content, "input", key, &format_kdl_string(value), true)?
            }
            _ => bail!("unknown_input_key:{key}"),
        };
    } else {
        let (section, property) = key
            .split_once('.')
            .ok_or_else(|| anyhow!("unknown_input_key:{key}"))?;
        match section {
            "keyboard" if ["layout", "variant", "options"].contains(&property) => {
                let effective_value = if property == "layout" {
                    let trimmed = value.trim();
                    if !is_valid_xkb_layout_spec(trimmed) {
                        return Ok(Outcome::code(
                            json!({"error": format!("Invalid XKB keyboard layout: {value}")}),
                            1,
                        ));
                    }
                    trimmed
                } else {
                    value
                };
                content = ensure_subsection(&content, "input", "keyboard", true)?;
                let (_, input_start, input_end, _) = find_block_bounds(&content, "input", true)
                    .ok_or_else(|| anyhow!("input_block_not_found"))?;
                let input_inner = &content[input_start..input_end];
                let keyboard_with_xkb = ensure_subsection(input_inner, "keyboard", "xkb", true)?;
                let (_, kb_start, kb_end, _) =
                    find_block_bounds(&keyboard_with_xkb, "keyboard", true)
                        .ok_or_else(|| anyhow!("keyboard_block_not_found"))?;
                let kb_inner = &keyboard_with_xkb[kb_start..kb_end];
                let next_kb = set_line_in_block(
                    kb_inner,
                    "xkb",
                    property,
                    &format_kdl_string(effective_value),
                    true,
                )?;
                let next_input = format!(
                    "{}{}{}",
                    &keyboard_with_xkb[..kb_start],
                    next_kb,
                    &keyboard_with_xkb[kb_end..]
                );
                content = format!(
                    "{}{}{}",
                    &content[..input_start],
                    next_input,
                    &content[input_end..]
                );
            }
            "keyboard" if property == "repeat-delay" || property == "repeat-rate" => {
                content = set_nested_line(&content, "input", "keyboard", property, value, true)?;
            }
            "keyboard" if property == "track-layout" => {
                content = set_nested_line(
                    &content,
                    "input",
                    "keyboard",
                    property,
                    &format_kdl_string(value),
                    true,
                )?;
            }
            "keyboard" if property == "numlock" => {
                content = toggle_nested_flag(
                    &content,
                    "input",
                    "keyboard",
                    "numlock",
                    value == "on",
                    true,
                )?;
            }
            "touchpad" | "mouse" | "trackpoint" => {
                if ["off", "enabled", "enable"].contains(&property) {
                    let current_off = extract_block(&content, "input", true)
                        .and_then(|inp| extract_block(&inp, section, true))
                        .is_some_and(|blk| has_flag(&blk, "off"));
                    let next_off = match (property, value) {
                        ("off", "toggle") | ("enabled", "toggle") | ("enable", "toggle") => {
                            !current_off
                        }
                        ("off", v) => matches!(v, "on" | "true" | "1"),
                        ("enabled", v) | ("enable", v) => matches!(v, "off" | "false" | "0"),
                        _ => false,
                    };
                    content =
                        toggle_nested_flag(&content, "input", section, "off", next_off, true)?;
                } else {
                    let flag = [
                        "tap",
                        "natural-scroll",
                        "dwt",
                        "dwtp",
                        "drag-lock",
                        "disabled-on-external-mouse",
                        "left-handed",
                        "middle-emulation",
                        "scroll-button-lock",
                    ]
                    .contains(&property);
                    if flag {
                        content = toggle_nested_flag(
                            &content,
                            "input",
                            section,
                            property,
                            value == "on",
                            true,
                        )?;
                    } else if [
                        "accel-profile",
                        "tap-button-map",
                        "click-method",
                        "scroll-method",
                    ]
                    .contains(&property)
                    {
                        content = set_nested_line(
                            &content,
                            "input",
                            section,
                            property,
                            &format_kdl_string(value),
                            true,
                        )?;
                    } else if property == "accel-speed" {
                        content =
                            set_nested_line(&content, "input", section, property, value, true)?;
                    } else {
                        bail!("unknown_{section}_prop:{property}");
                    }
                }
            }
            "cursor" => {
                content = match property {
                    "xcursor-theme" => {
                        cursor_sync_theme = Some(value.to_owned());
                        set_line_in_block(
                            &content,
                            "cursor",
                            property,
                            &format_kdl_string(value),
                            true,
                        )?
                    }
                    "xcursor-size" => {
                        cursor_sync_size = Some(value.to_owned());
                        set_line_in_block(&content, "cursor", property, value, true)?
                    }
                    "hide-when-typing" => {
                        toggle_flag(&content, "cursor", property, value == "on", true)?
                    }
                    _ => bail!("unknown_cursor_prop:{property}"),
                };
            }
            _ => bail!("unknown_input_subsection:{section}"),
        }
    }
    let outcome = write_validated(&path, &content)?;
    if outcome.code == 0 && (cursor_sync_theme.is_some() || cursor_sync_size.is_some()) {
        sync_cursor_env(cursor_sync_theme.as_deref(), cursor_sync_size.as_deref())?;
    }
    Ok(outcome)
}

fn set_layout(key: &str, value: &str) -> Result<Outcome> {
    let path = resolve_section_file("config.d/20-layout-and-overview.kdl");
    let mut content = fs::read_to_string(&path).context("layout config file not found")?;
    content = match key {
        "gaps" => set_line_in_block(&content, "layout", "gaps", value, true)?,
        "center-focused-column" => {
            let mut next =
                set_line_in_block(&content, "layout", key, &format!("\"{value}\""), true)?;
            if value == "always" {
                next = toggle_flag(&next, "layout", "always-center-single-column", true, true)?;
            }
            next
        }
        "always-center-single-column" => {
            let enabled = value == "on";
            let mut next = toggle_flag(&content, "layout", key, enabled, true)?;
            if !enabled {
                let clean = strip_line_comments(&next);
                if let Some(layout) = extract_block(&clean, "layout", true)
                    && quoted_value(&layout, "center-focused-column").as_deref() == Some("always")
                {
                    next = set_line_in_block(
                        &next,
                        "layout",
                        "center-focused-column",
                        "\"never\"",
                        true,
                    )?;
                }
            }
            next
        }
        "empty-workspace-above-first" => toggle_flag(&content, "layout", key, value == "on", true)?,
        "default-column-display" => {
            set_line_in_block(&content, "layout", key, &format!("\"{value}\""), true)?
        }
        "overview.zoom" | "overview-zoom" => {
            set_line_in_block(&content, "overview", "zoom", value, true)?
        }
        _ if key.contains('.') => {
            let (section, property) = key.split_once('.').unwrap();
            if property == "enabled" {
                toggle_nested_flag(&content, "layout", section, "off", value != "on", true)?
            } else if ["active-color", "inactive-color", "urgent-color", "color"]
                .contains(&property)
            {
                set_nested_line(
                    &content,
                    "layout",
                    section,
                    property,
                    &format!("\"{value}\""),
                    true,
                )?
            } else if ["width", "softness", "spread"].contains(&property) {
                set_nested_line(&content, "layout", section, property, value, true)?
            } else if section == "shadow" && property == "offset" {
                let rendered = if let Some((x, y)) = value.split_once(',') {
                    format!("x={x} y={y}")
                } else {
                    value.to_owned()
                };
                set_nested_line(&content, "layout", section, property, &rendered, true)?
            } else if section == "struts" && ["left", "right", "top", "bottom"].contains(&property)
            {
                set_nested_line(&content, "layout", section, property, value, true)?
            } else {
                bail!("unknown_layout_sub_prop:{key}");
            }
        }
        _ => bail!("unknown_layout_key:{key}"),
    };
    write_validated(&path, &content)
}

fn set_animations(key: &str, value: &str) -> Result<Outcome> {
    let path = resolve_section_file("config.d/60-animations.kdl");
    let mut content = fs::read_to_string(&path).context("animations config file not found")?;
    let mut extra_shader_writes: Vec<(PathBuf, String)> = Vec::new();
    let write_external_all = |anim_file: &Path,
                              kdl_src: &str,
                              open_ext: Option<&str>,
                              close_ext: Option<&str>,
                              style: &str,
                              width: f64,
                              height: f64,
                              inset: f64,
                              surface: &str,
                              accent: &str,
                              opacity: f64|
     -> Result<(String, Vec<(PathBuf, String)>)> {
        let mut next_kdl = kdl_src.to_owned();
        let mut writes = Vec::new();
        for anim_type in ["window-open", "window-close"] {
            let existing = if anim_type == "window-open" {
                open_ext
            } else {
                close_ext
            };
            let (disk_path, kdl_path) = external_shader_targets(anim_file, anim_type, existing);
            let (_, _, mut shader) = render_window_transition_shader(
                anim_type,
                style,
                if anim_type == "window-open" {
                    width
                } else {
                    0.0
                },
                surface,
                accent,
                if anim_type == "window-open" {
                    height
                } else {
                    0.0
                },
                inset,
                opacity,
            );
            shader.push('\n');
            writes.push((disk_path, shader));
            let body = render_external_transition_kdl_body(anim_type, style, &kdl_path);
            next_kdl = replace_animation_type_block(&next_kdl, anim_type, &body)?;
        }
        Ok((next_kdl, writes))
    };

    if key == "enabled" {
        content = toggle_flag(&content, "animations", "off", value != "on", true)?;
    } else if key == "slowdown" {
        content = set_line_in_block(&content, "animations", "slowdown", value, true)?;
    } else if key == "window-transition" {
        if !["standard", "fade", "abyss-liquid"].contains(&value) {
            bail!("unknown_window_transition:{value}");
        }
        let clean = strip_line_comments(&content);
        let anim_block = extract_block(&clean, "animations", true);
        let open_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-open", true));
        let close_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-close", true));
        let open_ext = extract_custom_shader_path(open_block.as_deref());
        let close_ext = extract_custom_shader_path(close_block.as_deref());
        let use_external = niri_v2612_live_compositor_active() || open_ext.is_some() || close_ext.is_some();
        let open_src = effective_shader_text(open_block.as_deref(), &path);
        let close_src = effective_shader_text(close_block.as_deref(), &path);
        let preserved_width = if value == "abyss-liquid" {
            parse_open_screen_width(Some(open_src.as_str()))
        } else {
            0.0
        };
        let preserved_height = if value == "abyss-liquid" {
            parse_open_screen_height(Some(open_src.as_str()))
        } else {
            0.0
        };
        let preserved_inset = if value == "abyss-liquid" {
            parse_bottom_edge_inset(Some(open_src.as_str()), Some(close_src.as_str()))
        } else {
            0.0
        };
        let (preserved_surface, preserved_accent) = if value == "abyss-liquid" {
            parse_liquid_theme_colors(Some(open_src.as_str()), Some(close_src.as_str()))
        } else {
            (String::new(), String::new())
        };
        let preserved_opacity = if value == "abyss-liquid" {
            parse_liquid_opacity(Some(open_src.as_str()), Some(close_src.as_str()))
        } else {
            1.0
        };
        if use_external && (value == "abyss-liquid" || value == "fade") {
            let (next_kdl, writes) = write_external_all(
                &path,
                &content,
                open_ext.as_deref(),
                close_ext.as_deref(),
                value,
                preserved_width,
                preserved_height,
                preserved_inset,
                &preserved_surface,
                &preserved_accent,
                preserved_opacity,
            )?;
            content = next_kdl;
            extra_shader_writes = writes;
        } else {
            for anim_type in ["window-open", "window-close"] {
                let body = render_window_transition_body(
                    anim_type,
                    value,
                    if anim_type == "window-open" {
                        preserved_width
                    } else {
                        0.0
                    },
                    &preserved_surface,
                    &preserved_accent,
                    if anim_type == "window-open" {
                        preserved_height
                    } else {
                        0.0
                    },
                    preserved_inset,
                    preserved_opacity,
                );
                content = replace_animation_type_block(&content, anim_type, &body)?;
            }
        }
    } else if key == "open-screen-width" {
        let Some(parsed_width) = validate_open_screen_width_value(value) else {
            return Ok(Outcome::code(
                json!({"error": format!("Invalid open screen width: {value}")}),
                1,
            ));
        };
        let clean = strip_line_comments(&content);
        let anim_block = extract_block(&clean, "animations", true);
        let open_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-open", true));
        let close_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-close", true));
        if detect_window_transition_with_file(open_block.as_deref(), close_block.as_deref(), &path)
            != "abyss-liquid"
        {
            return Ok(Outcome::ok(
                json!({"success": true, "changed": false, "skipped": true}),
            ));
        }

        let open_ext = extract_custom_shader_path(open_block.as_deref());
        let close_ext = extract_custom_shader_path(close_block.as_deref());
        let open_src = effective_shader_text(open_block.as_deref(), &path);
        let close_src = effective_shader_text(close_block.as_deref(), &path);
        if let Some(ref raw_ext) = open_ext
            && open_screen_width_regex().is_match(&open_src)
        {
            let disk_path = resolve_shader_file_path(&path, raw_ext);
            let updated_shader = apply_open_screen_width_to_shader(&open_src, parsed_width);
            if updated_shader == open_src {
                return Ok(Outcome::ok(json!({"success": true, "changed": false})));
            }
            return write_validated_files(&disk_path, None, &[(disk_path.clone(), updated_shader)]);
        }

        let mut next_content = content.clone();
        let has_helper = open_ext.is_none()
            && open_block
                .as_deref()
                .is_some_and(|blk| open_screen_width_regex().is_match(blk));
        if has_helper {
            if let Some((_, anim_start, anim_end, _)) =
                find_block_bounds(&content, "animations", true)
            {
                let anim_inner = &content[anim_start..anim_end];
                if let Some((_, open_start, open_end, _)) =
                    find_block_bounds(anim_inner, "window-open", true)
                {
                    let abs_start = anim_start + open_start;
                    let abs_end = anim_start + open_end;
                    let updated_open = apply_open_screen_width_to_shader(
                        &content[abs_start..abs_end],
                        parsed_width,
                    );
                    next_content = format!(
                        "{}{}{}",
                        &content[..abs_start],
                        updated_open,
                        &content[abs_end..]
                    );
                }
            }
        } else {
            let preserved_height = parse_open_screen_height(Some(open_src.as_str()));
            let preserved_inset =
                parse_bottom_edge_inset(Some(open_src.as_str()), Some(close_src.as_str()));
            let (preserved_surface, preserved_accent) =
                parse_liquid_theme_colors(Some(open_src.as_str()), Some(close_src.as_str()));
            let preserved_opacity =
                parse_liquid_opacity(Some(open_src.as_str()), Some(close_src.as_str()));
            if niri_v2612_live_compositor_active() || open_ext.is_some() || close_ext.is_some() {
                let (next_kdl, writes) = write_external_all(
                    &path,
                    &content,
                    open_ext.as_deref(),
                    close_ext.as_deref(),
                    "abyss-liquid",
                    parsed_width,
                    preserved_height,
                    preserved_inset,
                    &preserved_surface,
                    &preserved_accent,
                    preserved_opacity,
                )?;
                next_content = next_kdl;
                extra_shader_writes = writes;
            } else {
                for anim_type in ["window-open", "window-close"] {
                    let body = render_window_transition_body(
                        anim_type,
                        "abyss-liquid",
                        if anim_type == "window-open" {
                            parsed_width
                        } else {
                            0.0
                        },
                        &preserved_surface,
                        &preserved_accent,
                        if anim_type == "window-open" {
                            preserved_height
                        } else {
                            0.0
                        },
                        preserved_inset,
                        preserved_opacity,
                    );
                    next_content = replace_animation_type_block(&next_content, anim_type, &body)?;
                }
            }
        }

        if next_content == content && extra_shader_writes.is_empty() {
            return Ok(Outcome::ok(json!({"success": true, "changed": false})));
        }
        content = next_content;
    } else if key == "open-screen-height" {
        let Some(parsed_height) = validate_open_screen_height_value(value) else {
            return Ok(Outcome::code(
                json!({"error": format!("Invalid open screen height: {value}")}),
                1,
            ));
        };
        let clean = strip_line_comments(&content);
        let anim_block = extract_block(&clean, "animations", true);
        let open_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-open", true));
        let close_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-close", true));
        if detect_window_transition_with_file(open_block.as_deref(), close_block.as_deref(), &path)
            != "abyss-liquid"
        {
            return Ok(Outcome::ok(
                json!({"success": true, "changed": false, "skipped": true}),
            ));
        }

        let open_ext = extract_custom_shader_path(open_block.as_deref());
        let close_ext = extract_custom_shader_path(close_block.as_deref());
        let open_src = effective_shader_text(open_block.as_deref(), &path);
        let close_src = effective_shader_text(close_block.as_deref(), &path);
        if let Some(ref raw_ext) = open_ext
            && open_screen_height_regex().is_match(&open_src)
        {
            let disk_path = resolve_shader_file_path(&path, raw_ext);
            let updated_shader = apply_open_screen_height_to_shader(&open_src, parsed_height);
            if updated_shader == open_src {
                return Ok(Outcome::ok(json!({"success": true, "changed": false})));
            }
            return write_validated_files(&disk_path, None, &[(disk_path.clone(), updated_shader)]);
        }

        let mut next_content = content.clone();
        let has_helper = open_ext.is_none()
            && open_block
                .as_deref()
                .is_some_and(|blk| open_screen_height_regex().is_match(blk));
        if has_helper {
            if let Some((_, anim_start, anim_end, _)) =
                find_block_bounds(&content, "animations", true)
            {
                let anim_inner = &content[anim_start..anim_end];
                if let Some((_, open_start, open_end, _)) =
                    find_block_bounds(anim_inner, "window-open", true)
                {
                    let abs_start = anim_start + open_start;
                    let abs_end = anim_start + open_end;
                    let updated_open = apply_open_screen_height_to_shader(
                        &content[abs_start..abs_end],
                        parsed_height,
                    );
                    next_content = format!(
                        "{}{}{}",
                        &content[..abs_start],
                        updated_open,
                        &content[abs_end..]
                    );
                }
            }
        } else {
            let preserved_width = parse_open_screen_width(Some(open_src.as_str()));
            let preserved_inset =
                parse_bottom_edge_inset(Some(open_src.as_str()), Some(close_src.as_str()));
            let (preserved_surface, preserved_accent) =
                parse_liquid_theme_colors(Some(open_src.as_str()), Some(close_src.as_str()));
            let preserved_opacity =
                parse_liquid_opacity(Some(open_src.as_str()), Some(close_src.as_str()));
            if niri_v2612_live_compositor_active() || open_ext.is_some() || close_ext.is_some() {
                let (next_kdl, writes) = write_external_all(
                    &path,
                    &content,
                    open_ext.as_deref(),
                    close_ext.as_deref(),
                    "abyss-liquid",
                    preserved_width,
                    parsed_height,
                    preserved_inset,
                    &preserved_surface,
                    &preserved_accent,
                    preserved_opacity,
                )?;
                next_content = next_kdl;
                extra_shader_writes = writes;
            } else {
                for anim_type in ["window-open", "window-close"] {
                    let body = render_window_transition_body(
                        anim_type,
                        "abyss-liquid",
                        if anim_type == "window-open" {
                            preserved_width
                        } else {
                            0.0
                        },
                        &preserved_surface,
                        &preserved_accent,
                        if anim_type == "window-open" {
                            parsed_height
                        } else {
                            0.0
                        },
                        preserved_inset,
                        preserved_opacity,
                    );
                    next_content = replace_animation_type_block(&next_content, anim_type, &body)?;
                }
            }
        }

        if next_content == content && extra_shader_writes.is_empty() {
            return Ok(Outcome::ok(json!({"success": true, "changed": false})));
        }
        content = next_content;
    } else if key == "liquid-theme" {
        let Some((surface_hex, accent_hex)) = validate_liquid_theme_value(value) else {
            return Ok(Outcome::code(
                json!({"error": format!("Invalid liquid theme colors: {value}")}),
                1,
            ));
        };
        let clean = strip_line_comments(&content);
        let anim_block = extract_block(&clean, "animations", true);
        let open_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-open", true));
        let close_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-close", true));
        if detect_window_transition_with_file(open_block.as_deref(), close_block.as_deref(), &path)
            != "abyss-liquid"
        {
            return Ok(Outcome::ok(
                json!({"success": true, "changed": false, "skipped": true}),
            ));
        }

        let open_ext = extract_custom_shader_path(open_block.as_deref());
        let close_ext = extract_custom_shader_path(close_block.as_deref());
        let open_src = effective_shader_text(open_block.as_deref(), &path);
        let close_src = effective_shader_text(close_block.as_deref(), &path);
        let surf_re = liquid_surface_regex();
        let acc_re = liquid_accent_regex();
        let has_helpers = surf_re.is_match(&open_src)
            && acc_re.is_match(&open_src)
            && surf_re.is_match(&close_src)
            && acc_re.is_match(&close_src);

        let mut next_content = content.clone();
        if has_helpers {
            if let (Some(o_ext), Some(c_ext)) = (open_ext.as_ref(), close_ext.as_ref()) {
                let o_disk = resolve_shader_file_path(&path, o_ext);
                let c_disk = resolve_shader_file_path(&path, c_ext);
                let o_new = apply_liquid_theme_to_shader(&open_src, &surface_hex, &accent_hex);
                let c_new = apply_liquid_theme_to_shader(&close_src, &surface_hex, &accent_hex);
                if o_new == open_src && c_new == close_src {
                    return Ok(Outcome::ok(json!({"success": true, "changed": false})));
                }
                let mut writes = Vec::new();
                if o_new != open_src {
                    writes.push((o_disk.clone(), o_new));
                }
                if c_new != close_src {
                    writes.push((c_disk.clone(), c_new));
                }
                let report = writes[0].0.clone();
                return write_validated_files(&report, None, &writes);
            }
            for anim_type in ["window-open", "window-close"] {
                let ext = if anim_type == "window-open" {
                    open_ext.as_ref()
                } else {
                    close_ext.as_ref()
                };
                if let Some(raw_ext) = ext {
                    let cur_src = if anim_type == "window-open" {
                        &open_src
                    } else {
                        &close_src
                    };
                    let upd = apply_liquid_theme_to_shader(cur_src, &surface_hex, &accent_hex);
                    if upd != *cur_src {
                        extra_shader_writes.push((resolve_shader_file_path(&path, raw_ext), upd));
                    }
                    continue;
                }
                if let Some((_, anim_start, anim_end, _)) =
                    find_block_bounds(&next_content, "animations", true)
                {
                    let sub_bounds = find_block_bounds(
                        &next_content[anim_start..anim_end],
                        anim_type,
                        true,
                    );
                    if let Some((_, sub_start, sub_end, _)) = sub_bounds {
                        let abs_start = anim_start + sub_start;
                        let abs_end = anim_start + sub_end;
                        let updated_sub = apply_liquid_theme_to_shader(
                            &next_content[abs_start..abs_end],
                            &surface_hex,
                            &accent_hex,
                        );
                        next_content = format!(
                            "{}{}{}",
                            &next_content[..abs_start],
                            updated_sub,
                            &next_content[abs_end..]
                        );
                    }
                }
            }
        } else {
            let preserved_width = parse_open_screen_width(Some(open_src.as_str()));
            let preserved_height = parse_open_screen_height(Some(open_src.as_str()));
            let preserved_inset =
                parse_bottom_edge_inset(Some(open_src.as_str()), Some(close_src.as_str()));
            let preserved_opacity =
                parse_liquid_opacity(Some(open_src.as_str()), Some(close_src.as_str()));
            if niri_v2612_live_compositor_active() || open_ext.is_some() || close_ext.is_some() {
                let (next_kdl, writes) = write_external_all(
                    &path,
                    &content,
                    open_ext.as_deref(),
                    close_ext.as_deref(),
                    "abyss-liquid",
                    preserved_width,
                    preserved_height,
                    preserved_inset,
                    &surface_hex,
                    &accent_hex,
                    preserved_opacity,
                )?;
                next_content = next_kdl;
                extra_shader_writes = writes;
            } else {
                for anim_type in ["window-open", "window-close"] {
                    let body = render_window_transition_body(
                        anim_type,
                        "abyss-liquid",
                        if anim_type == "window-open" {
                            preserved_width
                        } else {
                            0.0
                        },
                        &surface_hex,
                        &accent_hex,
                        if anim_type == "window-open" {
                            preserved_height
                        } else {
                            0.0
                        },
                        preserved_inset,
                        preserved_opacity,
                    );
                    next_content = replace_animation_type_block(&next_content, anim_type, &body)?;
                }
            }
        }

        if next_content == content && extra_shader_writes.is_empty() {
            return Ok(Outcome::ok(json!({"success": true, "changed": false})));
        }
        content = next_content;
    } else if key == "bottom-edge-inset" {
        let Some(parsed_inset) = validate_bottom_edge_inset_value(value) else {
            return Ok(Outcome::code(
                json!({"error": format!("Invalid bottom edge inset: {value}")}),
                1,
            ));
        };
        let clean = strip_line_comments(&content);
        let anim_block = extract_block(&clean, "animations", true);
        let open_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-open", true));
        let close_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-close", true));
        if detect_window_transition_with_file(open_block.as_deref(), close_block.as_deref(), &path)
            != "abyss-liquid"
        {
            return Ok(Outcome::ok(
                json!({"success": true, "changed": false, "skipped": true}),
            ));
        }

        let open_ext = extract_custom_shader_path(open_block.as_deref());
        let close_ext = extract_custom_shader_path(close_block.as_deref());
        let open_src = effective_shader_text(open_block.as_deref(), &path);
        let close_src = effective_shader_text(close_block.as_deref(), &path);
        let inset_re = bottom_edge_inset_regex();
        let has_helpers = inset_re.is_match(&open_src) && inset_re.is_match(&close_src);

        let mut next_content = content.clone();
        if has_helpers {
            if let (Some(o_ext), Some(c_ext)) = (open_ext.as_ref(), close_ext.as_ref()) {
                let o_disk = resolve_shader_file_path(&path, o_ext);
                let c_disk = resolve_shader_file_path(&path, c_ext);
                let o_new = apply_bottom_edge_inset_to_shader(&open_src, parsed_inset);
                let c_new = apply_bottom_edge_inset_to_shader(&close_src, parsed_inset);
                if o_new == open_src && c_new == close_src {
                    return Ok(Outcome::ok(json!({"success": true, "changed": false})));
                }
                let mut writes = Vec::new();
                if o_new != open_src {
                    writes.push((o_disk, o_new));
                }
                if c_new != close_src {
                    writes.push((c_disk, c_new));
                }
                let report = writes[0].0.clone();
                return write_validated_files(&report, None, &writes);
            }
            for anim_type in ["window-open", "window-close"] {
                let ext = if anim_type == "window-open" {
                    open_ext.as_ref()
                } else {
                    close_ext.as_ref()
                };
                if let Some(raw_ext) = ext {
                    let cur_src = if anim_type == "window-open" {
                        &open_src
                    } else {
                        &close_src
                    };
                    let upd = apply_bottom_edge_inset_to_shader(cur_src, parsed_inset);
                    if upd != *cur_src {
                        extra_shader_writes.push((resolve_shader_file_path(&path, raw_ext), upd));
                    }
                    continue;
                }
                if let Some((_, anim_start, anim_end, _)) =
                    find_block_bounds(&next_content, "animations", true)
                {
                    let sub_bounds = find_block_bounds(
                        &next_content[anim_start..anim_end],
                        anim_type,
                        true,
                    );
                    if let Some((_, sub_start, sub_end, _)) = sub_bounds {
                        let abs_start = anim_start + sub_start;
                        let abs_end = anim_start + sub_end;
                        let updated_sub = apply_bottom_edge_inset_to_shader(
                            &next_content[abs_start..abs_end],
                            parsed_inset,
                        );
                        next_content = format!(
                            "{}{}{}",
                            &next_content[..abs_start],
                            updated_sub,
                            &next_content[abs_end..]
                        );
                    }
                }
            }
        } else {
            let preserved_width = parse_open_screen_width(Some(open_src.as_str()));
            let preserved_height = parse_open_screen_height(Some(open_src.as_str()));
            let (preserved_surface, preserved_accent) =
                parse_liquid_theme_colors(Some(open_src.as_str()), Some(close_src.as_str()));
            let preserved_opacity =
                parse_liquid_opacity(Some(open_src.as_str()), Some(close_src.as_str()));
            if niri_v2612_live_compositor_active() || open_ext.is_some() || close_ext.is_some() {
                let (next_kdl, writes) = write_external_all(
                    &path,
                    &content,
                    open_ext.as_deref(),
                    close_ext.as_deref(),
                    "abyss-liquid",
                    preserved_width,
                    preserved_height,
                    parsed_inset,
                    &preserved_surface,
                    &preserved_accent,
                    preserved_opacity,
                )?;
                next_content = next_kdl;
                extra_shader_writes = writes;
            } else {
                for anim_type in ["window-open", "window-close"] {
                    let body = render_window_transition_body(
                        anim_type,
                        "abyss-liquid",
                        if anim_type == "window-open" {
                            preserved_width
                        } else {
                            0.0
                        },
                        &preserved_surface,
                        &preserved_accent,
                        if anim_type == "window-open" {
                            preserved_height
                        } else {
                            0.0
                        },
                        parsed_inset,
                        preserved_opacity,
                    );
                    next_content = replace_animation_type_block(&next_content, anim_type, &body)?;
                }
            }
        }

        if next_content == content && extra_shader_writes.is_empty() {
            return Ok(Outcome::ok(json!({"success": true, "changed": false})));
        }
        content = next_content;
    } else if key == "liquid-opacity" {
        let Some(parsed_opacity) = validate_liquid_opacity_value(value) else {
            return Ok(Outcome::code(
                json!({"error": format!("Invalid liquid opacity: {value}")}),
                1,
            ));
        };
        let clean = strip_line_comments(&content);
        let anim_block = extract_block(&clean, "animations", true);
        let open_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-open", true));
        let close_block = anim_block
            .as_deref()
            .and_then(|anim| extract_block(anim, "window-close", true));
        if detect_window_transition_with_file(open_block.as_deref(), close_block.as_deref(), &path)
            != "abyss-liquid"
        {
            return Ok(Outcome::ok(
                json!({"success": true, "changed": false, "skipped": true}),
            ));
        }

        let open_ext = extract_custom_shader_path(open_block.as_deref());
        let close_ext = extract_custom_shader_path(close_block.as_deref());
        let open_src = effective_shader_text(open_block.as_deref(), &path);
        let close_src = effective_shader_text(close_block.as_deref(), &path);
        let opacity_re = liquid_opacity_regex();
        let has_helpers = opacity_re.is_match(&open_src) && opacity_re.is_match(&close_src);

        let mut next_content = content.clone();
        if has_helpers {
            if let (Some(o_ext), Some(c_ext)) = (open_ext.as_ref(), close_ext.as_ref()) {
                let o_disk = resolve_shader_file_path(&path, o_ext);
                let c_disk = resolve_shader_file_path(&path, c_ext);
                let o_new = apply_liquid_opacity_to_shader(&open_src, parsed_opacity);
                let c_new = apply_liquid_opacity_to_shader(&close_src, parsed_opacity);
                if o_new == open_src && c_new == close_src {
                    return Ok(Outcome::ok(json!({"success": true, "changed": false})));
                }
                let mut writes = Vec::new();
                if o_new != open_src {
                    writes.push((o_disk, o_new));
                }
                if c_new != close_src {
                    writes.push((c_disk, c_new));
                }
                let report = writes[0].0.clone();
                return write_validated_files(&report, None, &writes);
            }
            for anim_type in ["window-open", "window-close"] {
                let ext = if anim_type == "window-open" {
                    open_ext.as_ref()
                } else {
                    close_ext.as_ref()
                };
                if let Some(raw_ext) = ext {
                    let cur_src = if anim_type == "window-open" {
                        &open_src
                    } else {
                        &close_src
                    };
                    let upd = apply_liquid_opacity_to_shader(cur_src, parsed_opacity);
                    if upd != *cur_src {
                        extra_shader_writes.push((resolve_shader_file_path(&path, raw_ext), upd));
                    }
                    continue;
                }
                if let Some((_, anim_start, anim_end, _)) =
                    find_block_bounds(&next_content, "animations", true)
                {
                    let sub_bounds = find_block_bounds(
                        &next_content[anim_start..anim_end],
                        anim_type,
                        true,
                    );
                    if let Some((_, sub_start, sub_end, _)) = sub_bounds {
                        let abs_start = anim_start + sub_start;
                        let abs_end = anim_start + sub_end;
                        let updated_sub = apply_liquid_opacity_to_shader(
                            &next_content[abs_start..abs_end],
                            parsed_opacity,
                        );
                        next_content = format!(
                            "{}{}{}",
                            &next_content[..abs_start],
                            updated_sub,
                            &next_content[abs_end..]
                        );
                    }
                }
            }
        } else {
            let preserved_width = parse_open_screen_width(Some(open_src.as_str()));
            let preserved_height = parse_open_screen_height(Some(open_src.as_str()));
            let preserved_inset =
                parse_bottom_edge_inset(Some(open_src.as_str()), Some(close_src.as_str()));
            let (preserved_surface, preserved_accent) =
                parse_liquid_theme_colors(Some(open_src.as_str()), Some(close_src.as_str()));
            if niri_v2612_live_compositor_active() || open_ext.is_some() || close_ext.is_some() {
                let (next_kdl, writes) = write_external_all(
                    &path,
                    &content,
                    open_ext.as_deref(),
                    close_ext.as_deref(),
                    "abyss-liquid",
                    preserved_width,
                    preserved_height,
                    preserved_inset,
                    &preserved_surface,
                    &preserved_accent,
                    parsed_opacity,
                )?;
                next_content = next_kdl;
                extra_shader_writes = writes;
            } else {
                for anim_type in ["window-open", "window-close"] {
                    let body = render_window_transition_body(
                        anim_type,
                        "abyss-liquid",
                        if anim_type == "window-open" {
                            preserved_width
                        } else {
                            0.0
                        },
                        &preserved_surface,
                        &preserved_accent,
                        if anim_type == "window-open" {
                            preserved_height
                        } else {
                            0.0
                        },
                        preserved_inset,
                        parsed_opacity,
                    );
                    next_content = replace_animation_type_block(&next_content, anim_type, &body)?;
                }
            }
        }

        if next_content == content && extra_shader_writes.is_empty() {
            return Ok(Outcome::ok(json!({"success": true, "changed": false})));
        }
        content = next_content;
    } else {
        let (kind, property) = key
            .split_once('.')
            .ok_or_else(|| anyhow!("unknown_animations_key:{key}"))?;
        if !ANIMATION_TYPES.contains(&kind) {
            bail!("unknown_animation_type:{kind}");
        }
        if property == "enabled" {
            content = toggle_nested_flag(&content, "animations", kind, "off", value != "on", true)?;
        } else if ["damping-ratio", "stiffness", "epsilon"].contains(&property) {
            content = ensure_subsection(&content, "animations", kind, true)?;
            let (_, anim_start, anim_end, _) = find_block_bounds(&content, "animations", true)
                .ok_or_else(|| anyhow!("animations_block_not_found"))?;
            let anim_inner = &content[anim_start..anim_end];
            let (_, type_start, type_end, _) = find_block_bounds(anim_inner, kind, true)
                .ok_or_else(|| anyhow!("animation_block_not_found:{kind}"))?;
            let type_inner = &anim_inner[type_start..type_end];
            let spring_re = cached_regex!(r"(?m)^([ \t]*)spring(?:[ \t]+([^\n]*))?$");
            let next_type = if let Some(caps) = spring_re.captures(type_inner) {
                let indent = caps.get(1).map(|value| value.as_str()).unwrap_or("");
                let params = caps.get(2).map(|value| value.as_str()).unwrap_or("");
                let param_re = Regex::new(&format!(r"{}=[0-9eE.+-]+", regex::escape(property)))?;
                let next_params = if param_re.is_match(params) {
                    let replacement = format!("{property}={value}");
                    param_re
                        .replace(params, regex::NoExpand(&replacement))
                        .into_owned()
                } else if params.trim().is_empty() {
                    format!("{property}={value}")
                } else {
                    format!("{} {property}={value}", params.trim())
                };
                let replacement_line = format!("{indent}spring {next_params}");
                spring_re
                    .replace(type_inner, regex::NoExpand(&replacement_line))
                    .into_owned()
            } else {
                let defaults = animation_defaults(kind);
                let mut dr = defaults["damping_ratio"]
                    .as_f64()
                    .unwrap_or(1.0)
                    .to_string();
                let mut st = (defaults["stiffness"].as_f64().unwrap_or(800.0) as i64).to_string();
                let mut ep = defaults["epsilon"].as_f64().unwrap_or(0.0001).to_string();
                match property {
                    "damping-ratio" => dr = value.to_owned(),
                    "stiffness" => st = value.to_owned(),
                    "epsilon" => ep = value.to_owned(),
                    _ => {}
                }
                set_line_in_inner(
                    type_inner,
                    "spring",
                    &format!("damping-ratio={dr} stiffness={st} epsilon={ep}"),
                    "        ",
                )?
            };
            let next_anim = format!(
                "{}{}{}",
                &anim_inner[..type_start],
                next_type,
                &anim_inner[type_end..]
            );
            content = format!(
                "{}{}{}",
                &content[..anim_start],
                next_anim,
                &content[anim_end..]
            );
        } else {
            bail!("unknown_spring_param:{property}");
        }
    }
    write_validated_files(&path, Some((&path, &content)), &extra_shader_writes)
}

fn update_global_window_rule(
    content: &str,
    kdl_key: &str,
    value: &str,
    create_if_missing: bool,
) -> Result<(String, bool)> {
    let rule_re = cached_regex!(r"(?m)^[ \t]*window-rule[ \t]*\{");
    let mut first_rule_start = None;
    for matched in rule_re.find_iter(content).collect::<Vec<_>>() {
        if brace_depth_before(content, matched.start()) != 0 {
            continue;
        }
        if first_rule_start.is_none() {
            first_rule_start = Some(matched.start());
        }
        let opening = content[matched.start()..matched.end()].rfind('{').unwrap() + matched.start();
        let Some(closing) = matching_brace(content, opening) else {
            continue;
        };
        let block = &content[opening + 1..closing];
        if is_global_window_rule_block(block) {
            let next = set_line_in_inner(block, kdl_key, value, "    ")?;
            return Ok((
                format!("{}{}{}", &content[..opening + 1], next, &content[closing..]),
                true,
            ));
        }
    }
    if !create_if_missing {
        return Ok((content.to_owned(), false));
    }
    let radius = if kdl_key == "geometry-corner-radius" {
        value
    } else {
        "12"
    };
    let clip = if kdl_key == "clip-to-geometry" {
        value
    } else {
        "true"
    };
    let global_block = format!(
        "window-rule {{\n    geometry-corner-radius {radius}\n    clip-to-geometry {clip}\n}}\n\n"
    );
    if let Some(pos) = first_rule_start {
        Ok((
            format!("{}{global_block}{}", &content[..pos], &content[pos..]),
            true,
        ))
    } else {
        Ok((format!("{}\n\n{global_block}", content.trim_end()), true))
    }
}

fn update_inactive_opacity_rule(
    content: &str,
    value: &str,
    create_if_missing: bool,
) -> Result<(String, bool)> {
    let rule_re = cached_regex!(r"(?m)^[ \t]*window-rule[ \t]*\{");
    for matched in rule_re.find_iter(content).collect::<Vec<_>>() {
        if brace_depth_before(content, matched.start()) != 0 {
            continue;
        }
        let opening = content[matched.start()..matched.end()].rfind('{').unwrap() + matched.start();
        let Some(closing) = matching_brace(content, opening) else {
            continue;
        };
        let block = &content[opening + 1..closing];
        let clean = strip_line_comments(block);
        if clean.contains("is-active=false") || clean.contains("is-active = false") {
            let next = set_line_in_inner(block, "opacity", value, "    ")?;
            return Ok((
                format!("{}{}{}", &content[..opening + 1], next, &content[closing..]),
                true,
            ));
        }
    }
    if !create_if_missing {
        return Ok((content.to_owned(), false));
    }
    Ok((
        format!(
            "{}\n\nwindow-rule {{\n    match is-active=false\n    opacity {value}\n}}\n",
            content.trim_end()
        ),
        true,
    ))
}

fn set_window_rules(key: &str, value: &str) -> Result<Outcome> {
    let path = resolve_section_file("config.d/30-window-rules.kdl");
    let mut content = fs::read_to_string(&path).context("window rules config file not found")?;
    let extra = config_dir().join("config.d/90-user-extra.kdl");
    let has_extra = extra != path && extra.exists() && root_includes("config.d/90-user-extra.kdl");
    match key {
        "corner-radius" | "clip-to-geometry" => {
            let kdl_key = if key == "corner-radius" {
                "geometry-corner-radius"
            } else {
                "clip-to-geometry"
            };
            let (next, _) = update_global_window_rule(&content, kdl_key, value, true)?;
            content = next;
            if has_extra && let Ok(extra_content) = fs::read_to_string(&extra) {
                let (next_extra, updated) =
                    update_global_window_rule(&extra_content, kdl_key, value, false)?;
                if updated {
                    let _ = write_validated(&extra, &next_extra);
                }
            }
        }
        "inactive-opacity" => {
            let (next, _) = update_inactive_opacity_rule(&content, value, true)?;
            content = next;
            if has_extra && let Ok(extra_content) = fs::read_to_string(&extra) {
                let (next_extra, updated) =
                    update_inactive_opacity_rule(&extra_content, value, false)?;
                if updated {
                    let _ = write_validated(&extra, &next_extra);
                }
            }
        }
        _ => bail!("unknown_window_rules_key:{key}"),
    }
    write_validated(&path, &content)
}

fn set_value(section: &str, key: &str, value: &str) -> Result<Outcome> {
    match section {
        "input" => set_input(key, value),
        "layout" => set_layout(key, value),
        "animations" => set_animations(key, value),
        "window-rules" => set_window_rules(key, value),
        "output" => {
            let (name, property) = key
                .split_once('.')
                .ok_or_else(|| anyhow!("output_key_must_be_name_prop"))?;
            persist_output(name, &[format!("{property}={value}")])
        }
        _ => bail!("unknown_section:{section}"),
    }
}

#[path = "keybind_labels.rs"]
mod keybind_labels;
use keybind_labels::{action_category, action_description};

fn normalize_combo(combo: &str) -> String {
    let parts: Vec<&str> = combo.split('+').filter(|p| !p.is_empty()).collect();
    if parts.len() <= 1 {
        return combo.to_owned();
    }
    let mut mods: Vec<String> = parts[..parts.len() - 1]
        .iter()
        .map(|p| {
            if *p == "Mod" {
                "Super".to_owned()
            } else {
                (*p).to_owned()
            }
        })
        .collect::<BTreeSet<_>>()
        .into_iter()
        .collect();
    mods.push(parts[parts.len() - 1].to_owned());
    mods.join("+")
}

fn extract_bind_child_block(text: &str, keyword: &str) -> Option<String> {
    let structure = kdl_structural_view(text);
    let pat = format!(r"\b{}\s*\{{", regex::escape(keyword));
    let re = Regex::new(&pat).ok()?;
    for mat in re.find_iter(&structure) {
        if mat.start() > 0 {
            let prev = structure.as_bytes()[mat.start() - 1];
            if prev.is_ascii_alphanumeric() || prev == b'_' || prev == b'-' {
                continue;
            }
        }
        let prefix = &structure[..mat.start()];
        if prefix.matches('{').count() != prefix.matches('}').count() {
            continue;
        }
        let open_rel = structure[mat.start()..mat.end()].rfind('{')?;
        let open_idx = mat.start() + open_rel;
        let close_idx = matching_brace(text, open_idx)?;
        return Some(text[open_idx + 1..close_idx].trim().to_owned());
    }
    None
}

fn effective_bind_action(action: &str) -> String {
    let structure = kdl_structural_view(action);
    if !structure.contains('{') {
        return action.to_owned();
    }
    for kw in ["press", "release"] {
        if let Some(sub) = extract_bind_child_block(action, kw) {
            let cleaned = sub.trim_end_matches(';').trim().to_owned();
            if !cleaned.is_empty() {
                return cleaned;
            }
        }
    }
    action.to_owned()
}

fn match_bind_head<'a>(candidate: &'a str, cand_struct: &str) -> Option<(&'a str, String, usize)> {
    let head_re = cached_regex!(r"^([A-Za-z0-9_][A-Za-z0-9+_-]*)\s*(.*?)\{");
    let caps = head_re.captures(cand_struct)?;
    let full = caps.get(0)?;
    let key_m = caps.get(1)?;
    let brace_col = full.end() - 1;
    let key_combo = candidate.get(key_m.start()..key_m.end())?;
    let options_raw = candidate.get(key_m.end()..brace_col)?.trim().to_owned();
    Some((key_combo, options_raw, brace_col))
}

fn scan_bind_brace_span(
    lines: &[&str],
    struct_lines: &[&str],
    start_idx: usize,
    brace_col_in_candidate: usize,
    commented: bool,
) -> Option<(usize, String)> {
    let raw_first = lines[start_idx];
    let stripped_first = raw_first.trim();
    let cand_first: String;
    let first_struct: String;
    let first_brace_col: usize;
    if commented {
        cand_first = stripped_first.strip_prefix("//")?.trim_start().to_owned();
        first_struct = kdl_structural_view(&cand_first);
        first_brace_col = brace_col_in_candidate;
    } else {
        cand_first = raw_first.to_owned();
        let lead_ws = raw_first.len() - raw_first.trim_start().len();
        first_brace_col = lead_ws + brace_col_in_candidate;
        first_struct = struct_lines[start_idx].to_owned();
    }
    if first_struct.as_bytes().get(first_brace_col).copied() != Some(b'{') {
        return None;
    }

    let mut depth: i32 = 0;
    let mut chunks: Vec<String> = Vec::new();
    let mut li = start_idx;
    while li < lines.len() {
        let owned_cand: String;
        let owned_struct: String;
        let (cand_raw, st_ln, seg_start): (&str, &str, usize) = if commented {
            if li == start_idx {
                (&cand_first, &first_struct, first_brace_col + 1)
            } else {
                let st_raw = lines[li].trim();
                if st_raw.is_empty() {
                    ("", "", 0)
                } else {
                    let rest = st_raw.strip_prefix("//")?.trim_start();
                    owned_cand = rest.to_owned();
                    owned_struct = kdl_structural_view(&owned_cand);
                    (&owned_cand, &owned_struct, 0)
                }
            }
        } else {
            (
                lines[li],
                struct_lines[li],
                if li == start_idx {
                    first_brace_col + 1
                } else {
                    0
                },
            )
        };
        let st_bytes = st_ln.as_bytes();
        let mut pos = seg_start;
        let mut closed_at: Option<usize> = None;
        while pos < st_bytes.len() {
            match st_bytes[pos] {
                b'{' => depth += 1,
                b'}' => {
                    if depth == 0 {
                        closed_at = Some(pos);
                        break;
                    }
                    depth -= 1;
                }
                _ => {}
            }
            pos += 1;
        }
        if let Some(close_col) = closed_at {
            chunks.push(cand_raw[seg_start..close_col].to_owned());
            return Some((li + 1, chunks.join("\n")));
        }
        chunks.push(cand_raw[seg_start..].to_owned());
        li += 1;
    }
    None
}

fn parse_binds_block(block: &str, base_line: usize) -> Result<Vec<Value>> {
    let lines = block.split('\n').collect::<Vec<_>>();
    let block_struct = kdl_structural_view(block);
    let struct_lines = block_struct.split('\n').collect::<Vec<_>>();
    let title_re = cached_regex!(r#"\s*hotkey-overlay-title=(?:"(?:\\.|[^"\\])*"|null)"#);
    let mut binds = Vec::new();
    let mut i = 0usize;

    while i < lines.len() {
        let raw = lines[i];
        let stripped = raw.trim();
        let owned_struct: String;
        let (commented, candidate, cand_struct): (bool, &str, &str) =
            if let Some(rest) = stripped.strip_prefix("//") {
                let candidate = rest.trim_start();
                owned_struct = kdl_structural_view(candidate);
                if match_bind_head(candidate, &owned_struct).is_some() {
                    (true, candidate, owned_struct.as_str())
                } else {
                    i += 1;
                    continue;
                }
            } else {
                let lead_ws = raw.len() - raw.trim_start().len();
                let st_slice = struct_lines
                    .get(i)
                    .and_then(|s| s.get(lead_ws..))
                    .unwrap_or("");
                (false, stripped, st_slice)
            };
        if candidate.is_empty() || (stripped.starts_with("//") && !commented) {
            i += 1;
            continue;
        }
        let Some((key_combo_slice, options_raw, brace_col)) =
            match_bind_head(candidate, cand_struct)
        else {
            i += 1;
            continue;
        };
        let key_combo = key_combo_slice.to_owned();
        if key_combo == "press" || key_combo == "release" {
            i += 1;
            continue;
        }
        let options = title_re.replace_all(&options_raw, "").trim().to_owned();
        let line_number = base_line + i;
        let Some((next_i, raw_body)) =
            scan_bind_brace_span(&lines, &struct_lines, i, brace_col, commented)
        else {
            i += 1;
            continue;
        };
        i = next_i;

        let cleaned_body = strip_line_comments(&raw_body);
        let body_lines = cleaned_body
            .lines()
            .map(str::trim)
            .filter(|ln| !ln.is_empty())
            .collect::<Vec<_>>();
        let action_raw = body_lines.join(" ");
        let body_struct = kdl_structural_view(&action_raw);
        let action = if body_struct.contains('{') {
            action_raw.clone()
        } else {
            body_lines
                .iter()
                .map(|line| line.trim_end_matches(';'))
                .collect::<Vec<_>>()
                .join(" ")
        };
        let desc_action = effective_bind_action(&action);
        let description = action_description(&desc_action);
        let category = action_category(&description, &desc_action);
        binds.push(json!({
            "key_combo": key_combo,
            "options": options,
            "action": action,
            "action_raw": action_raw,
            "category": category,
            "description": description,
            "line_number": line_number,
            "commented": commented
        }));
    }

    Ok(binds)
}

fn get_binds() -> Result<Outcome> {
    let path = resolve_section_file("config.d/70-binds.kdl");
    let content = fs::read_to_string(&path).context("binds file not found")?;
    let (_, inner_start, inner_end, _) = find_block_bounds(&content, "binds", true)
        .ok_or_else(|| anyhow!("binds_block_not_found"))?;
    let block = &content[inner_start..inner_end];
    let base_line = content[..inner_start]
        .bytes()
        .filter(|byte| *byte == b'\n')
        .count()
        + 1;
    let mut binds = parse_binds_block(block, base_line)?;

    let cfg_dir = config_dir();
    let extra_files = [
        cfg_dir.join("config.d/90-user-extra.kdl"),
        cfg_dir.join("config.kdl"),
    ];
    for extra_path in extra_files {
        if extra_path == path || !extra_path.is_file() {
            continue;
        }
        let Ok(extra_content) = fs::read_to_string(&extra_path) else {
            continue;
        };
        let Some((_, ex_start, ex_end, _)) = find_block_bounds(&extra_content, "binds", true)
        else {
            continue;
        };
        let ex_base_line = extra_content[..ex_start]
            .bytes()
            .filter(|byte| *byte == b'\n')
            .count()
            + 1;
        let Ok(extra_binds) = parse_binds_block(&extra_content[ex_start..ex_end], ex_base_line)
        else {
            continue;
        };
        for eb in extra_binds {
            if eb
                .get("commented")
                .and_then(Value::as_bool)
                .unwrap_or(false)
            {
                continue;
            }
            let Some(eb_combo) = eb.get("key_combo").and_then(Value::as_str) else {
                continue;
            };
            let norm = normalize_combo(eb_combo);
            let mut replaced = false;
            for existing in &mut binds {
                if let Some(ex_combo) = existing.get("key_combo").and_then(Value::as_str)
                    && normalize_combo(ex_combo) == norm
                {
                    *existing = eb.clone();
                    replaced = true;
                    break;
                }
            }
            if !replaced {
                binds.push(eb);
            }
        }
    }

    let category_order = [
        "System",
        "Alis Shell",
        "Window Switcher",
        "Screenshots",
        "Applications",
        "Window Management",
        "Layout",
        "Resize",
        "Focus",
        "Move Windows",
        "Monitors",
        "Workspaces",
        "Media",
        "Brightness",
        "Other",
    ];
    let mut map: BTreeMap<String, Vec<usize>> = BTreeMap::new();
    for (index, bind) in binds.iter().enumerate() {
        if let Some(category) = bind.get("category").and_then(Value::as_str) {
            map.entry(category.to_owned()).or_default().push(index);
        }
    }
    let mut categories = Vec::new();
    for category in category_order {
        if let Some(indices) = map.remove(category) {
            categories.push(json!({"name": category, "binds": indices}));
        }
    }
    for (category, indices) in map {
        categories.push(json!({"name": category, "binds": indices}));
    }
    Ok(Outcome::ok(json!({
        "binds": binds,
        "categories": categories,
        "config_file": path.to_string_lossy()
    })))
}

fn find_bind_span(
    lines: &[String],
    key_combo: &str,
    commented: bool,
    match_normalized: bool,
) -> Option<(usize, usize)> {
    let target_norm = if match_normalized {
        normalize_combo(key_combo)
    } else {
        String::new()
    };
    let joined = lines.join("\n");
    let joined_struct = kdl_structural_view(&joined);
    let line_refs = lines.iter().map(String::as_str).collect::<Vec<_>>();
    let struct_lines = joined_struct.split('\n').collect::<Vec<_>>();
    let mut index = 0usize;
    while index < lines.len() {
        let stripped = lines[index].trim();
        let owned_struct: String;
        let (candidate, cand_struct): (&str, &str) = if commented {
            let Some(rest) = stripped.strip_prefix("//") else {
                index += 1;
                continue;
            };
            let cand = rest.trim_start();
            owned_struct = kdl_structural_view(cand);
            (cand, owned_struct.as_str())
        } else {
            if stripped.starts_with("//") {
                index += 1;
                continue;
            }
            let lead_ws = lines[index].len() - lines[index].trim_start().len();
            let st_slice = struct_lines
                .get(index)
                .and_then(|s| s.get(lead_ws..))
                .unwrap_or("");
            (stripped, st_slice)
        };
        let head = match_bind_head(candidate, cand_struct);
        let first = candidate
            .split_whitespace()
            .next()
            .unwrap_or_default()
            .split('{')
            .next()
            .unwrap_or_default();
        if first == "press" || first == "release" {
            index += 1;
            continue;
        }
        let matched = if match_normalized {
            !first.is_empty() && normalize_combo(first) == target_norm
        } else {
            first == key_combo
        };
        if !matched {
            if let Some((_, _, brace_col)) = head
                && let Some((next_i, _)) = scan_bind_brace_span(
                    &line_refs,
                    &struct_lines,
                    index,
                    brace_col,
                    commented,
                )
            {
                index = next_i;
                continue;
            }
            index += 1;
            continue;
        }
        if let Some((_, _, brace_col)) = head
            && let Some((next_i, _)) = scan_bind_brace_span(
                &line_refs,
                &struct_lines,
                index,
                brace_col,
                commented,
            )
        {
            return Some((index, next_i));
        }
        return Some((index, index + 1));
    }
    None
}

fn find_any_bind_span(
    lines: &[String],
    key_combo: &str,
    commented: bool,
) -> Option<(usize, usize)> {
    find_bind_span(lines, key_combo, commented, false)
        .or_else(|| find_bind_span(lines, key_combo, commented, true))
}

fn comment_out_bind_span(lines: &mut Vec<String>, start: usize, end: usize) {
    let commented = lines[start..end]
        .iter()
        .map(|line| {
            if line.trim().is_empty() {
                return line.clone();
            }
            let indent = line
                .chars()
                .take_while(|value| value.is_whitespace())
                .collect::<String>();
            format!("{indent}// {}", &line[indent.len()..])
        })
        .collect::<Vec<_>>();

    let mut previous = start.checked_sub(1);
    while let Some(index) = previous {
        if !lines[index].trim().is_empty() {
            break;
        }
        previous = index.checked_sub(1);
    }

    if let Some(index) = previous {
        let trimmed = lines[index].trim();
        if trimmed.starts_with("//") && !trimmed.contains('═') {
            let indent = lines[index]
                .chars()
                .take_while(|value| value.is_whitespace())
                .collect::<String>();
            let doubled = format!("{indent}// {}", &lines[index][indent.len()..]);
            lines.splice(index..end, std::iter::once(doubled).chain(commented));
            return;
        }
    }
    lines.splice(start..end, commented);
}

fn set_bind(key_combo: &str, action: &str, options: &str, replace_combo: &str) -> Result<Outcome> {
    let target_combo = if !replace_combo.trim().is_empty() {
        replace_combo.trim()
    } else {
        key_combo
    };
    let suffix = if action.trim_end().ends_with(';') {
        ""
    } else {
        ";"
    };
    let rendered = if options.trim().is_empty() {
        format!("{key_combo} {{ {action}{suffix} }}")
    } else {
        format!("{key_combo} {} {{ {action}{suffix} }}", options.trim())
    };

    let extra_path = config_dir().join("config.d/90-user-extra.kdl");
    if extra_path.is_file()
        && let Ok(extra_content) = fs::read_to_string(&extra_path)
        && let Some((_, ex_start, ex_end, _)) = find_block_bounds(&extra_content, "binds", true)
    {
        let mut ex_lines = extra_content[ex_start..ex_end]
            .split('\n')
            .map(str::to_owned)
            .collect::<Vec<_>>();
        let ex_span = find_any_bind_span(&ex_lines, target_combo, false)
            .or_else(|| {
                if target_combo != key_combo {
                    find_any_bind_span(&ex_lines, key_combo, false)
                } else {
                    None
                }
            })
            .or_else(|| find_any_bind_span(&ex_lines, target_combo, true));
        if let Some((s_idx, e_idx)) = ex_span {
            let indent = ex_lines[s_idx]
                .chars()
                .take_while(|value| value.is_whitespace())
                .collect::<String>();
            ex_lines.splice(s_idx..e_idx, [format!("{indent}{rendered}")]);
            if target_combo != key_combo
                && let Some((dup_s, dup_e)) = find_bind_span(&ex_lines, key_combo, false, false)
                && dup_s != s_idx
            {
                comment_out_bind_span(&mut ex_lines, dup_s, dup_e);
            }
            let next_extra = format!(
                "{}{}{}",
                &extra_content[..ex_start],
                ex_lines.join("\n"),
                &extra_content[ex_end..]
            );
            if target_combo != key_combo {
                let binds_path = resolve_section_file("config.d/70-binds.kdl");
                if binds_path.is_file()
                    && binds_path != extra_path
                    && let Ok(b_content) = fs::read_to_string(&binds_path)
                    && let Some((_, b_start, b_end, _)) =
                        find_block_bounds(&b_content, "binds", true)
                {
                    let mut b_lines = b_content[b_start..b_end]
                        .split('\n')
                        .map(str::to_owned)
                        .collect::<Vec<_>>();
                    if let Some((bs, be)) = find_bind_span(&b_lines, target_combo, false, false) {
                        comment_out_bind_span(&mut b_lines, bs, be);
                        let next_b = format!(
                            "{}{}{}",
                            &b_content[..b_start],
                            b_lines.join("\n"),
                            &b_content[b_end..]
                        );
                        let _ = write_validated(&binds_path, &next_b);
                    }
                }
            }
            return write_validated(&extra_path, &next_extra);
        }
    }

    let path = resolve_section_file("config.d/70-binds.kdl");
    let content = fs::read_to_string(&path).context("binds file not found")?;
    let (_, inner_start, inner_end, _) = find_block_bounds(&content, "binds", true)
        .ok_or_else(|| anyhow!("binds_block_not_found"))?;
    let block = &content[inner_start..inner_end];
    // Python uses split("\n"), not splitlines()/str::lines(), so the trailing
    // empty element before the closing brace is part of the surgical-edit
    // contract and must be preserved.
    let mut lines = block.split('\n').map(str::to_owned).collect::<Vec<_>>();
    let span = find_any_bind_span(&lines, target_combo, false)
        .or_else(|| {
            if target_combo != key_combo {
                find_any_bind_span(&lines, key_combo, false)
            } else {
                None
            }
        })
        .or_else(|| find_any_bind_span(&lines, target_combo, true))
        .or_else(|| {
            if target_combo != key_combo {
                find_any_bind_span(&lines, key_combo, true)
            } else {
                None
            }
        });
    if let Some((start, end)) = span {
        let indent = lines[start]
            .chars()
            .take_while(|value| value.is_whitespace())
            .collect::<String>();
        lines.splice(start..end, [format!("{indent}{rendered}")]);
    } else {
        let insert = lines
            .iter()
            .rposition(|line| !line.trim().is_empty())
            .map_or(0, |index| index + 1);
        lines.insert(insert, format!("    {rendered}"));
        // Match Python: a newly appended bind gets a blank separator before
        // the original trailing blank lines / closing brace.
        lines.insert(insert + 1, String::new());
    }
    let next = format!(
        "{}{}{}",
        &content[..inner_start],
        lines.join("\n"),
        &content[inner_end..]
    );
    write_validated(&path, &next)
}

fn remove_bind(key_combo: &str) -> Result<Outcome> {
    let path = resolve_section_file("config.d/70-binds.kdl");
    let extra_path = config_dir().join("config.d/90-user-extra.kdl");
    let mut removed_in_extra = false;

    if extra_path.is_file()
        && extra_path != path
        && let Ok(ex_content) = fs::read_to_string(&extra_path)
        && let Some((_, ex_start, ex_end, _)) = find_block_bounds(&ex_content, "binds", true)
    {
        let mut ex_lines = ex_content[ex_start..ex_end]
            .split('\n')
            .map(str::to_owned)
            .collect::<Vec<_>>();
        if let Some((s_idx, e_idx)) = find_any_bind_span(&ex_lines, key_combo, false) {
            comment_out_bind_span(&mut ex_lines, s_idx, e_idx);
            let next_extra = format!(
                "{}{}{}",
                &ex_content[..ex_start],
                ex_lines.join("\n"),
                &ex_content[ex_end..]
            );
            let outcome = write_validated(&extra_path, &next_extra)?;
            if outcome.code != 0 {
                return Ok(outcome);
            }
            removed_in_extra = true;
        }
    }

    let content = fs::read_to_string(&path).context("binds file not found")?;
    let Some((_, inner_start, inner_end, _)) = find_block_bounds(&content, "binds", true) else {
        if removed_in_extra {
            return Ok(Outcome::ok(
                json!({"success": true, "file": extra_path.to_string_lossy()}),
            ));
        }
        bail!("binds_block_not_found");
    };
    let block = &content[inner_start..inner_end];
    let mut lines = block.split('\n').map(str::to_owned).collect::<Vec<_>>();
    let span = find_bind_span(&lines, key_combo, false, false).or_else(|| {
        if !removed_in_extra {
            find_any_bind_span(&lines, key_combo, false)
        } else {
            None
        }
    });
    let Some((start, end)) = span else {
        if removed_in_extra {
            return Ok(Outcome::ok(
                json!({"success": true, "file": extra_path.to_string_lossy()}),
            ));
        }
        bail!("active_bind_not_found:{key_combo}");
    };

    comment_out_bind_span(&mut lines, start, end);

    let next = format!(
        "{}{}{}",
        &content[..inner_start],
        lines.join("\n"),
        &content[inner_end..]
    );
    write_validated(&path, &next)
}

#[cfg(test)]
mod tests {
    use std::fs;

    use super::{
        detect_window_transition, detect_window_transition_with_file, effective_shader_text,
        external_shader_targets, extract_block, extract_custom_shader_path, find_bind_span,
        find_block_bounds, find_output_bounds, format_kdl_string, has_custom_shader,
        hex_to_vec3_literal, mask_kdl_shader_strings, parse_binds_block,
        parse_bottom_edge_inset, parse_hot_corners, parse_include_directive, parse_liquid_opacity,
        parse_liquid_theme_colors, parse_open_screen_height, parse_open_screen_width,
        preceded_by_custom_shader, preceded_by_keyword, render_external_transition_kdl_body,
        render_window_transition_shader, set_line_in_block, split_kdl_header_statements,
        strip_line_comments, toggle_nested_flag,
    };

    #[test]
    fn preceded_by_keyword_handles_multibyte_utf8_prefix_without_panicking() {
        let text = "🦀🦀🦀🦀 \"hello\"";
        let quote_idx = text.find('"').unwrap();
        assert!(!preceded_by_keyword(text, quote_idx, "custom-shader"));

        let text2 = "ééééééé \"hello\"";
        let quote_idx2 = text2.find('"').unwrap();
        assert!(!preceded_by_keyword(text2, quote_idx2, "custom-shader"));

        let valid = "    custom-shader \"vec4 x() { return vec4(0); }\"";
        let quote_idx3 = valid.find('"').unwrap();
        assert!(preceded_by_keyword(valid, quote_idx3, "custom-shader"));
    }

    #[test]
    fn mask_kdl_shader_strings_handles_escaped_utf8_comments_and_byte_length() {
        // Escaped multi-byte UTF-8 inside a string must not panic
        let escaped_utf8 = "custom-shader \"\\é🦀\nline2\"";
        let masked = mask_kdl_shader_strings(escaped_utf8);
        assert_eq!(masked.len(), escaped_utf8.len());
        assert!(masked.contains('\n'));
        assert!(!masked.contains("line2"));

        // Line comment with stray quote must not swallow subsequent statements
        let with_comment = "// don't \"break parsing\nslowdown 1.5\n";
        let masked_comment = mask_kdl_shader_strings(with_comment);
        assert_eq!(masked_comment.len(), with_comment.len());
        assert!(masked_comment.contains("slowdown 1.5"));

        // Multi-byte UTF-8 inside multiline masked string preserves exact byte length
        let multi = "custom-shader \"tiếng việt 🦀\nfoo\"";
        let masked_multi = mask_kdl_shader_strings(multi);
        assert_eq!(masked_multi.len(), multi.len());
    }

    #[test]
    fn format_kdl_string_escapes_quotes_and_backslashes() {
        assert_eq!(format_kdl_string("us"), "\"us\"");
        assert_eq!(
            format_kdl_string(r#"foo\"bar"#),
            r#""foo\\\"bar""#
        );
        assert_eq!(format_kdl_string("a\nb"), "\"a\\nb\"");
    }

    #[test]
    fn spring_param_regex_replaces_scientific_notation_with_no_expand() {
        let params = "damping-ratio=1.0 stiffness=800 epsilon=1e-4";
        let param_re = regex::Regex::new(r"epsilon=[0-9eE.+-]+").unwrap();
        let replacement = "epsilon=0.0005";
        let replaced = param_re
            .replace(params, regex::NoExpand(replacement))
            .into_owned();
        assert_eq!(replaced, "damping-ratio=1.0 stiffness=800 epsilon=0.0005");

        let dollar_val = "epsilon=$1";
        let replaced_dollar = param_re
            .replace(params, regex::NoExpand(dollar_val))
            .into_owned();
        assert_eq!(replaced_dollar, "damping-ratio=1.0 stiffness=800 epsilon=$1");
    }

    #[test]
    fn hex_to_vec3_literal_handles_malformed_and_utf8_without_panicking() {
        assert_eq!(hex_to_vec3_literal("#ff0080"), "1.000, 0.000, 0.502");
        assert_eq!(hex_to_vec3_literal("00ff00"), "0.000, 1.000, 0.000");
        assert_eq!(hex_to_vec3_literal(""), "0.000, 0.000, 0.000");
        assert_eq!(hex_to_vec3_literal("#"), "0.000, 0.000, 0.000");
        assert_eq!(hex_to_vec3_literal("#é12345"), "0.000, 0.000, 0.000");
        assert_eq!(hex_to_vec3_literal("🦀🦀"), "0.000, 0.000, 0.000");
    }

    #[test]
    fn brace_scanner_ignores_comments_and_strings() {
        let text = "layout {\n    // } ignored\n    border { active-color \"#{x}\" }\n}\n";
        let bounds = find_block_bounds(text, "layout", true).unwrap();
        assert_eq!(
            &text[bounds.1..bounds.2],
            "\n    // } ignored\n    border { active-color \"#{x}\" }\n"
        );
    }

    #[test]
    fn brace_scanner_ignores_nested_kdl_block_comments() {
        let text = "/* outer { /* inner } */\nanimations {\n  slowdown 9.9\n}\nlayout {\n    gaps 99\n}\n*/\n/* also { nested \"// not line\" */\nlayout {\n    gaps 8\n}\n/* tail { */\n";
        let stripped = strip_line_comments(text);
        assert!(!stripped.contains("gaps 99"), "commented block leaked: {stripped}");
        let bounds_stripped = find_block_bounds(&stripped, "layout", true).unwrap();
        assert_eq!(&stripped[bounds_stripped.1..bounds_stripped.2], "\n    gaps 8\n");
        let bounds = find_block_bounds(text, "layout", true).unwrap();
        assert_eq!(&text[bounds.1..bounds.2], "\n    gaps 8\n");
        let next = set_line_in_block(text, "layout", "gaps", "25", true).unwrap();
        assert!(next.contains("gaps 25"));
        assert!(next.contains("gaps 99"));
    }

    #[test]
    fn find_output_bounds_matches_real_output_and_skips_comments_and_utf8() {
        let text = concat!(
            "// Tiếng Việt comment with UTF-8 🎨 and }\n",
            "/* /* output \"DP-1\" {\n    scale 9.9\n} */ */\n",
            "note r#\"\noutput \"DP-1\" {\n    scale 8.8\n}\n\"#\n",
            "wrapper {\n    output \"DP-1\" {\n        scale 7.7\n    }\n}\n",
            "output \"DP-1\" {\n    mode \"1920x1080@60\"\n    scale 1.0\n}\n",
        );
        let (_, inner_start, inner_end, _) =
            find_output_bounds(text, "DP-1").expect("must find real top-level output block");
        assert_eq!(
            &text[inner_start..inner_end],
            "\n    mode \"1920x1080@60\"\n    scale 1.0\n"
        );
        assert!(find_output_bounds(text, "HDMI-A-1").is_none());
    }

    #[test]
    fn surgical_set_preserves_unknown_lines() {
        let text = "layout {\\n    gaps 10\\n    unknown-setting 42\\n}\\n";
        let next = set_line_in_block(text, "layout", "gaps", "25", true).unwrap();
        assert!(next.contains("gaps 25"));
        assert!(next.contains("unknown-setting 42"));
    }

    #[test]
    fn nested_extract_works() {
        let text = "input {\n keyboard { xkb { layout \"us\" } }\n}\n";
        let input = extract_block(text, "input", true).unwrap();
        let keyboard = extract_block(&input, "keyboard", true).unwrap();
        assert!(
            extract_block(&keyboard, "xkb", true)
                .unwrap()
                .contains("layout")
        );
    }

    #[test]
    fn hot_corner_off_is_empty() {
        assert_eq!(parse_hot_corners(Some("\n off\n".into())), Some(Vec::new()));
    }

    #[test]
    fn remove_line_in_block_never_corrupts_prefix_matched_keys() {
        let shadow_text = "layout {\n    shadow {\n        softness 30\n        offset x=0 y=5\n        off\n    }\n}\n";
        let next_shadow = toggle_nested_flag(shadow_text, "layout", "shadow", "off", false, true).unwrap();
        assert!(next_shadow.contains("offset x=0 y=5"), "offset corrupted: {next_shadow}");
        assert!(!next_shadow.contains("\n        off\n"), "off flag not removed: {next_shadow}");

        let touchpad_text = "input {\n    touchpad {\n        tap-button-map \"left-right-middle\"\n        tap\n        dwtp\n        dwt\n    }\n}\n";
        let after_tap = toggle_nested_flag(touchpad_text, "input", "touchpad", "tap", false, true).unwrap();
        assert!(after_tap.contains("tap-button-map \"left-right-middle\""), "tap-button-map corrupted: {after_tap}");
        assert!(!after_tap.contains("\n        tap\n"), "tap flag not removed: {after_tap}");

        let after_dwt = toggle_nested_flag(&after_tap, "input", "touchpad", "dwt", false, true).unwrap();
        assert!(after_dwt.contains("dwtp"), "dwtp corrupted: {after_dwt}");
        assert!(!after_dwt.contains("\n        dwt\n"), "dwt flag not removed: {after_dwt}");
    }

    #[test]
    fn v2612_include_optional_and_custom_shader_path_parse_cleanly() {
        assert_eq!(
            parse_include_directive("include \"config.d/10.kdl\""),
            Some("config.d/10.kdl".to_owned())
        );
        assert_eq!(
            parse_include_directive("  include optional=true \"config.d/90.kdl\"; // note"),
            Some("config.d/90.kdl".to_owned())
        );
        assert_eq!(
            parse_include_directive("include \"config.d/90.kdl\" optional=false"),
            Some("config.d/90.kdl".to_owned())
        );
        assert_eq!(parse_include_directive("// include \"x.kdl\""), None);

        let block = "duration-ms 200\ncurve \"ease-out-quad\"\ncustom-shader path=\"shaders/{braces};open.glsl\"\n";
        let quote_idx = block.find("\"{braces}\"").unwrap_or_else(|| block.rfind('"').unwrap());
        let path_quote = block.find("shaders/").unwrap() - 1;
        assert!(preceded_by_custom_shader(block, path_quote));
        assert!(!preceded_by_custom_shader(block, quote_idx.min(block.find("ease").unwrap() - 1)));
        let inline_semi = "duration-ms 220; custom-shader path=\"shaders/{braces};open.glsl\"\n";
        let inline_quote = inline_semi.find("shaders/").unwrap() - 1;
        assert!(preceded_by_custom_shader(inline_semi, inline_quote));
        let masked_inline = mask_kdl_shader_strings(inline_semi);
        assert!(!masked_inline.contains("braces"));
        let masked = mask_kdl_shader_strings(block);
        assert!(!masked.contains("braces"));
        let stmts = split_kdl_header_statements(&masked);
        assert!(stmts.iter().any(|s| s == "duration-ms 200"));
        assert!(has_custom_shader(Some(block)));
        assert_eq!(detect_window_transition(Some(block), None), "custom");
    }

    #[test]
    fn v2612_nested_press_release_and_bare_modifier_binds_parse_cleanly() {
        let binds = concat!(
            "    Mod+T hotkey-overlay-title=\"Open {Term}\" { spawn \"kitty\"; }\n",
            "    Mod {\n",
            "        press {\n",
            "            toggle-overview;\n",
            "        }\n",
            "\n",
            "        release {\n",
            "            spawn \"notify-send\" \"released\";\n",
            "        }\n",
            "    }\n",
            "    Alt_L {\n",
            "        press { /* nothing */ }\n",
            "        release { close-window; }\n",
            "    }\n",
            "    Super_L repeat=false { spawn \"qs\" \"ipc\"; }\n",
            "    Mod+Return { spawn \"sh\" \"-c\" \"echo '}'\"; }\n",
        );
        let parsed = parse_binds_block(binds, 1).unwrap();
        assert_eq!(parsed.len(), 5, "must parse quoted braces and press/release cleanly: {parsed:?}");
        assert_eq!(parsed[0]["key_combo"], "Mod+T");
        assert_eq!(parsed[1]["key_combo"], "Mod");
        assert_eq!(parsed[1]["description"], "Niri Overview");
        assert_eq!(parsed[1]["category"], "System");
        assert_eq!(parsed[2]["key_combo"], "Alt_L");
        assert_eq!(parsed[2]["description"], "Close window");
        assert_eq!(parsed[2]["category"], "Window Management");
        assert_eq!(parsed[3]["key_combo"], "Super_L");
        assert_eq!(parsed[4]["key_combo"], "Mod+Return");

        let lines = binds.split('\n').map(str::to_owned).collect::<Vec<_>>();
        assert_eq!(find_bind_span(&lines, "Mod+T", false, false), Some((0, 1)));
        assert_eq!(find_bind_span(&lines, "Mod", false, false), Some((1, 10)));
        assert_eq!(find_bind_span(&lines, "Alt_L", false, false), Some((10, 14)));
        assert_eq!(find_bind_span(&lines, "Super_L", false, false), Some((14, 15)));
        assert_eq!(find_bind_span(&lines, "Mod+Return", false, false), Some((15, 16)));

        let commented_nested = concat!(
            "    // Mod {\n",
            "    //     press { toggle-overview; }\n",
            "\n",
            "    //     release { close-window; }\n",
            "    // }\n",
            "    Mod+Q { close-window; }\n",
        );
        let c_lines = commented_nested
            .split('\n')
            .map(str::to_owned)
            .collect::<Vec<_>>();
        assert_eq!(find_bind_span(&c_lines, "Mod", true, false), Some((0, 5)));
        assert_eq!(find_bind_span(&c_lines, "Mod+Q", false, false), Some((5, 6)));
    }

    #[test]
    fn v2612_external_shader_path_roundtrip_and_vrr_rule() {
        let dir = std::env::temp_dir().join(format!("alis-niri-extshader-{}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        let cfg = dir.join(".config/niri");
        let shaders = cfg.join("shaders");
        fs::create_dir_all(&shaders).unwrap();
        let anim_file = cfg.join("config.d/60-animations.kdl");
        fs::create_dir_all(anim_file.parent().unwrap()).unwrap();

        let (open_disk, open_kdl) = external_shader_targets(&anim_file, "window-open", None);
        let (close_disk, close_kdl) = external_shader_targets(&anim_file, "window-close", None);
        assert_eq!(open_kdl, "../shaders/alis-window-open.glsl");
        assert_eq!(close_kdl, "../shaders/alis-window-close.glsl");

        let (_, _, open_glsl) = render_window_transition_shader(
            "window-open",
            "abyss-liquid",
            1920.0,
            "#111111",
            "#aabbcc",
            1080.0,
            28.0,
            0.85,
        );
        let (_, _, close_glsl) = render_window_transition_shader(
            "window-close",
            "abyss-liquid",
            0.0,
            "#111111",
            "#aabbcc",
            0.0,
            28.0,
            0.85,
        );
        fs::write(&open_disk, format!("{open_glsl}\n")).unwrap();
        fs::write(&close_disk, format!("{close_glsl}\n")).unwrap();

        let kdl = format!(
            "animations {{\n    window-open {{\n{}    }}\n    window-close {{\n{}    }}\n}}\n",
            render_external_transition_kdl_body("window-open", "abyss-liquid", &open_kdl),
            render_external_transition_kdl_body("window-close", "abyss-liquid", &close_kdl),
        );
        fs::write(&anim_file, &kdl).unwrap();

        let clean = strip_line_comments(&kdl);
        let anim_blk = extract_block(&clean, "animations", true).unwrap();
        let open_blk = extract_block(&anim_blk, "window-open", true).unwrap();
        let close_blk = extract_block(&anim_blk, "window-close", true).unwrap();
        assert_eq!(
            extract_custom_shader_path(Some(&open_blk)).as_deref(),
            Some("../shaders/alis-window-open.glsl")
        );
        assert_eq!(
            detect_window_transition_with_file(Some(&open_blk), Some(&close_blk), &anim_file),
            "abyss-liquid"
        );
        let open_eff = effective_shader_text(Some(&open_blk), &anim_file);
        let close_eff = effective_shader_text(Some(&close_blk), &anim_file);
        assert!((parse_open_screen_width(Some(&open_eff)) - 1920.0).abs() < 1e-6);
        assert!((parse_open_screen_height(Some(&open_eff)) - 1080.0).abs() < 1e-6);
        assert!((parse_bottom_edge_inset(Some(&open_eff), Some(&close_eff)) - 28.0).abs() < 1e-6);
        assert_eq!(
            parse_liquid_theme_colors(Some(&open_eff), Some(&close_eff)),
            ("#111111".to_owned(), "#aabbcc".to_owned())
        );
        assert!((parse_liquid_opacity(Some(&open_eff), Some(&close_eff)) - 0.85).abs() < 1e-3);

        let _ = fs::remove_dir_all(&dir);
    }
}
