#!/usr/bin/env bash
set -euo pipefail
# LM Studio auto-theming module: generates Material You CSS using LM Studio's
# RGB-triplet token schema, maintains a desktop launch wrapper for CDP, and
# hot-reloads CSS into any running CDP-enabled LM Studio window.

source "$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib/module-runtime.sh"
COLOR_MODULE_ID="lm-studio"

XDG_DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
APPS_DIR="$XDG_DATA_HOME/applications"
REGISTRY_FILE="$XDG_DATA_HOME/alis-framework/alis/applications/registry.json"
[[ -f "$REGISTRY_FILE" ]] || REGISTRY_FILE="$XDG_DATA_HOME/alis/applications/registry.json"
LAUNCHER_SCRIPT="$SCRIPT_DIR/lm-studio-launch.sh"
INJECT_SCRIPT="$SCRIPT_DIR/lm-studio-css-inject.py"
GENERATED_CSS="$GENERATED_DIR/lm-studio-theme.css"
CDP_PORT="${ALIS_LM_STUDIO_CDP_PORT:-9224}"

COLORS_JSON="$GENERATED_DIR/app-palette.json"
[[ -f "$COLORS_JSON" ]] || COLORS_JSON="$GENERATED_DIR/palette.json"
[[ -f "$COLORS_JSON" ]] || COLORS_JSON="$GENERATED_DIR/colors.json"

LMS_EXEC=""
LMS_DESKTOP=""
LMS_CONFIG_DIR="$HOME/.lmstudio"
LMS_STATE_DIR="$XDG_CONFIG_HOME/LM Studio"

detect_lm_studio() {
  local reg_exec="" reg_desktop=""
  if [[ -f "$REGISTRY_FILE" ]] && alis_json_available; then
    local reg_row=""
    if command -v jq >/dev/null 2>&1; then
      reg_row="$(jq -r '(.apps // [])[] | select(.id == "lm-studio") | [(.execPath // .storedPath // ""), (.desktopFile // "")] | @tsv' "$REGISTRY_FILE" 2>/dev/null | head -1 || true)"
    elif command -v python3 >/dev/null 2>&1; then
      reg_row="$(python3 - "$REGISTRY_FILE" <<'PY' 2>/dev/null || true
import json, sys
data = json.load(open(sys.argv[1], encoding="utf-8"))
apps = data.get("apps", data) if isinstance(data, dict) else data
for item in (apps if isinstance(apps, list) else []):
    if isinstance(item, dict) and item.get("id") == "lm-studio":
        print(f"{item.get('execPath') or item.get('storedPath') or ''}\t{item.get('desktopFile') or ''}")
        break
PY
)"
    fi
    if [[ -n "$reg_row" ]]; then
      IFS=$'\t' read -r reg_exec reg_desktop <<< "$reg_row"
    fi
  fi

  if [[ -n "$reg_desktop" && -f "$reg_desktop" ]]; then
    LMS_DESKTOP="$reg_desktop"
  elif [[ -f "$APPS_DIR/alis-app-lm-studio.desktop" ]]; then
    LMS_DESKTOP="$APPS_DIR/alis-app-lm-studio.desktop"
  elif [[ -f "$APPS_DIR/lm-studio.desktop" ]]; then
    LMS_DESKTOP="$APPS_DIR/lm-studio.desktop"
  elif [[ -f "/usr/share/applications/lm-studio.desktop" ]]; then
    LMS_DESKTOP="/usr/share/applications/lm-studio.desktop"
  fi

  if [[ -n "$reg_exec" && -e "$reg_exec" ]]; then
    LMS_EXEC="$reg_exec"
  elif command -v lm-studio >/dev/null 2>&1; then
    LMS_EXEC="$(command -v lm-studio)"
  elif command -v lmstudio >/dev/null 2>&1; then
    LMS_EXEC="$(command -v lmstudio)"
  elif [[ -n "$LMS_DESKTOP" && -f "$LMS_DESKTOP" ]]; then
    local orig_exec
    orig_exec="$(sed -n 's/^X-Alis-Original-Exec=//p' "$LMS_DESKTOP" | head -1 || true)"
    if [[ -n "$orig_exec" ]]; then
      LMS_EXEC="$orig_exec"
    fi
  fi

  if [[ -n "$LMS_EXEC" || -n "$LMS_DESKTOP" || -d "$LMS_CONFIG_DIR" || -d "$LMS_STATE_DIR" ]]; then
    return 0
  fi
  return 1
}

declare -A _LMS_COLORS=()
_LMS_COLORS_LOADED=0

_load_lms_colors() {
  (( _LMS_COLORS_LOADED == 1 )) && return 0
  _LMS_COLORS_LOADED=1
  [[ -f "$COLORS_JSON" ]] || return 0
  local k v
  while IFS=$'\t' read -r k v; do
    [[ -n "$k" ]] && _LMS_COLORS["$k"]="$v"
  done < <(alis_json_kv_dump "$COLORS_JSON")
}

read_hex() {
  local expr="$1" fallback="${2:-#000000}"
  _load_lms_colors
  local rest="$expr" part key hex=""
  while [[ -n "$rest" ]]; do
    if [[ "$rest" == *"//"* ]]; then
      part="${rest%%//*}"
      rest="${rest#*//}"
    else
      part="$rest"
      rest=""
    fi
    key="${part#"${part%%[![:space:]]*}"}"
    key="${key%"${key##*[![:space:]]}"}"
    key="${key#.}"
    if [[ -n "$key" && -n "${_LMS_COLORS[$key]:-}" && "${_LMS_COLORS[$key]}" != "false" ]]; then
      hex="${_LMS_COLORS[$key]}"
      break
    fi
  done
  if [[ -n "$hex" ]]; then
    printf '%s' "$hex"
  else
    printf '%s' "$fallback"
  fi
}

hex_to_triplet() {
  local hex="${1#\#}"
  if [[ ${#hex} -ge 6 && "$hex" =~ ^[0-9a-fA-F]{6} ]]; then
    printf '%d %d %d' "0x${hex:0:2}" "0x${hex:2:2}" "0x${hex:4:2}"
  else
    printf '33 33 33'
  fi
}

is_dark_hex() {
  local hex="${1#\#}"
  if [[ ${#hex} -ge 6 && "$hex" =~ ^[0-9a-fA-F]{6} ]]; then
    local r=$((16#${hex:0:2})) g=$((16#${hex:2:2})) b=$((16#${hex:4:2}))
    local luma=$((299 * r + 587 * g + 114 * b))
    (( luma < 128000 )) && return 0
    return 1
  fi
  return 0
}

mix_hex_triplet() {
  local hex_a="${1#\#}" hex_b="${2#\#}" pct_b="${3:-50}"
  if [[ ! "$hex_a" =~ ^[0-9a-fA-F]{6} ]] || [[ ! "$hex_b" =~ ^[0-9a-fA-F]{6} ]]; then
    hex_to_triplet "$1"
    return 0
  fi
  local ar=$((16#${hex_a:0:2})) ag=$((16#${hex_a:2:2})) ab=$((16#${hex_a:4:2}))
  local br=$((16#${hex_b:0:2})) bg=$((16#${hex_b:2:2})) bb=$((16#${hex_b:4:2}))
  local pa=$((100 - pct_b))
  local rr=$(( (ar * pa + br * pct_b) / 100 ))
  local rg=$(( (ag * pa + bg * pct_b) / 100 ))
  local rb=$(( (ab * pa + bb * pct_b) / 100 ))
  printf '%d %d %d' "$rr" "$rg" "$rb"
}

_DETECTED_MODE="dark"

generate_css_from_colors_json() {
  _load_lms_colors

  local bg_hex sidebar_hex card_hex surf1_hex surf2_hex surf3_hex surf4_hex
  local fg_hex fg_sub_hex fg_muted_hex border_hex border_sub_hex
  local accent_hex on_accent_hex accent_ctr_hex secondary_hex tertiary_hex
  local success_hex on_success_hex error_hex on_error_hex

  bg_hex=$(read_hex 'app_background // .surface // .background' "#141619")
  sidebar_hex=$(read_hex 'app_sidebar_bg // .app_surface // .surface_container_low' "$bg_hex")
  card_hex=$(read_hex 'app_card_bg // .app_surface // .surface_container_low' "$bg_hex")
  surf1_hex=$(read_hex 'app_surface_elevated // .surface_container' "#1c2024")
  surf2_hex=$(read_hex 'app_surface_popup // .app_dialog_bg // .surface_container_high' "#252a30")
  surf3_hex=$(read_hex 'app_surface_elevated_hover // .surface_variant // .surface_container_highest' "#2f363d")
  surf4_hex=$(read_hex 'app_surface_popup_active // .app_thumbnail_bg // .surface_container_highest' "#39424a")
  fg_hex=$(read_hex 'app_foreground // .on_background // .on_surface' "#e6ecf2")
  fg_sub_hex=$(read_hex 'app_on_surface // .on_surface_variant' "#b6c2cc")
  fg_muted_hex=$(read_hex 'app_subtext // .outline' "#86929c")
  border_hex=$(read_hex 'app_border // .outline' "#6d7882")
  border_sub_hex=$(read_hex 'app_border_subtle // .outline_variant' "#3e4750")
  accent_hex=$(read_hex 'app_accent // .primary' "#7cc8ff")
  on_accent_hex=$(read_hex 'app_on_accent // .on_primary' "#0c2233")
  accent_ctr_hex=$(read_hex 'app_accent_container // .primary_container' "#1e4b6b")
  secondary_hex=$(read_hex 'secondary // .tertiary // .primary' "$accent_hex")
  tertiary_hex=$(read_hex 'tertiary // .secondary // .primary' "$accent_hex")
  success_hex=$(read_hex 'app_success // .success // .tertiary' "#7fd999")
  on_success_hex=$(read_hex 'app_on_status // .on_success' "$on_accent_hex")
  error_hex=$(read_hex 'app_error // .error' "#fa746f")
  on_error_hex=$(read_hex 'on_error // .app_on_status' "$on_accent_hex")

  local scheme="dark"
  if is_dark_hex "$bg_hex"; then
    scheme="dark"
  else
    scheme="light"
  fi
  _DETECTED_MODE="$scheme"

  local rgb_bg rgb_sidebar rgb_card rgb_surf1 rgb_surf2 rgb_surf3 rgb_surf4
  local rgb_fg rgb_fg_sub rgb_fg_muted rgb_border rgb_border_sub
  local rgb_accent rgb_on_accent rgb_accent_ctr rgb_secondary rgb_tertiary
  local rgb_success rgb_on_success rgb_error rgb_on_error
  local rgb_shade5 rgb_shade6 rgb_shade7 rgb_shade8 rgb_shade9

  rgb_bg="$(hex_to_triplet "$bg_hex")"
  rgb_sidebar="$(hex_to_triplet "$sidebar_hex")"
  rgb_card="$(hex_to_triplet "$card_hex")"
  rgb_surf1="$(hex_to_triplet "$surf1_hex")"
  rgb_surf2="$(hex_to_triplet "$surf2_hex")"
  rgb_surf3="$(hex_to_triplet "$surf3_hex")"
  rgb_surf4="$(hex_to_triplet "$surf4_hex")"
  rgb_fg="$(hex_to_triplet "$fg_hex")"
  rgb_fg_sub="$(hex_to_triplet "$fg_sub_hex")"
  rgb_fg_muted="$(hex_to_triplet "$fg_muted_hex")"
  rgb_border="$(hex_to_triplet "$border_hex")"
  rgb_border_sub="$(hex_to_triplet "$border_sub_hex")"
  rgb_accent="$(hex_to_triplet "$accent_hex")"
  rgb_on_accent="$(hex_to_triplet "$on_accent_hex")"
  rgb_accent_ctr="$(hex_to_triplet "$accent_ctr_hex")"
  rgb_secondary="$(hex_to_triplet "$secondary_hex")"
  rgb_tertiary="$(hex_to_triplet "$tertiary_hex")"
  rgb_success="$(hex_to_triplet "$success_hex")"
  rgb_on_success="$(hex_to_triplet "$on_success_hex")"
  rgb_error="$(hex_to_triplet "$error_hex")"
  rgb_on_error="$(hex_to_triplet "$on_error_hex")"

  rgb_shade5="$(mix_hex_triplet "$surf4_hex" "$fg_hex" 20)"
  rgb_shade6="$(mix_hex_triplet "$surf4_hex" "$fg_hex" 38)"
  rgb_shade7="$(mix_hex_triplet "$surf4_hex" "$fg_hex" 55)"
  rgb_shade8="$rgb_fg_muted"
  rgb_shade9="$rgb_fg_sub"

  cat <<EOCSS
/**
 * Alis Material You — LM Studio
 * Auto-generated from wallpaper colors. Do not edit.
 */

:root,
html,
body,
body.dark,
body.lmdark,
body.lmlight,
body.overrides,
[data-bionic-theme] {
  color-scheme: ${scheme} !important;

  /* Core semantic palette (R G B triplets used by rgb(var(--*)) and color-mix) */
  --theme-swatch-shade-0: ${rgb_bg} !important;
  --theme-swatch-shade-1: ${rgb_surf1} !important;
  --theme-swatch-shade-2: ${rgb_surf2} !important;
  --theme-swatch-shade-3: ${rgb_surf3} !important;
  --theme-swatch-shade-4: ${rgb_surf4} !important;
  --theme-swatch-shade-5: ${rgb_shade5} !important;
  --theme-swatch-shade-6: ${rgb_shade6} !important;
  --theme-swatch-shade-7: ${rgb_shade7} !important;
  --theme-swatch-shade-8: ${rgb_shade8} !important;
  --theme-swatch-shade-9: ${rgb_shade9} !important;
  --theme-swatch-shade-10: ${rgb_fg} !important;

  --background: ${rgb_bg} !important;
  --surface-0: ${rgb_card} !important;
  --surface-1: ${rgb_surf1} !important;
  --surface-2: ${rgb_surf2} !important;
  --surface-3: ${rgb_surf3} !important;
  --surface-4: ${rgb_surf4} !important;

  --foreground: ${rgb_fg} !important;
  --neutral-foreground: ${rgb_fg} !important;
  --foreground-subdued: ${rgb_fg_sub} / 0.90 !important;
  --foreground-muted: ${rgb_fg_muted} / 0.85 !important;
  --foreground-faint: ${rgb_fg_muted} / 0.55 !important;

  --border-raw: ${rgb_border} !important;
  --border-accent: ${rgb_accent} / 0.45 !important;

  /* Brand, primary actions, links & rings */
  --lm-indigo: ${rgb_accent} !important;
  --lm-indigo-foreground: ${rgb_on_accent} !important;
  --lm-blue: ${rgb_accent} !important;
  --lm-blue-foreground: ${rgb_on_accent} !important;
  --lm-teal: ${rgb_tertiary} !important;
  --lm-purple: ${rgb_secondary} !important;
  --lm-green: ${rgb_success} !important;
  --lm-green-foreground: ${rgb_on_success} !important;
  --lm-red: ${rgb_error} !important;
  --lm-red-foreground: ${rgb_on_error} !important;

  --brand: ${rgb_accent} !important;
  --brand-foreground: ${rgb_on_accent} !important;
  --action: ${rgb_accent} !important;
  --action-foreground: ${rgb_on_accent} !important;
  --active: ${rgb_accent} !important;
  --active-foreground: ${rgb_on_accent} !important;
  --success: ${rgb_success} !important;
  --success-foreground: ${rgb_on_success} !important;
  --destructive: ${rgb_error} !important;
  --destructive-foreground: ${rgb_on_error} !important;
  --ring: ${rgb_accent} !important;
  --focus-border: rgb(${rgb_accent}) !important;

  /* Component surfaces */
  --appsidebar: ${rgb_sidebar} !important;
  --appsidepanel: ${rgb_card} !important;
  --appheader: ${rgb_bg} !important;
  --chatbody: ${rgb_bg} !important;
  --chatbody-foreground: ${rgb_fg} !important;
  --chatbubble: ${rgb_surf2} !important;
  --chatinput: ${rgb_surf1} !important;
  --modal: ${rgb_surf2} !important;
  --backdrop: ${rgb_bg} / 0.72 !important;
  --ascii-logo: ${rgb_accent} !important;

  /* Bionic / Agent UI tokens */
  --bio-background: ${rgb_bg} !important;
  --bio-background-2: ${rgb_card} !important;
  --bio-background-3: ${rgb_surf1} !important;
  --agent-control-background: ${rgb_surf1} !important;
  --agent-control-foreground: ${rgb_fg} !important;
  --agent-control-danger: ${rgb_error} !important;
  --agent-control-danger-foreground: ${rgb_on_error} !important;

  /* Tab chrome & markdown code blocks */
  --lmstudio-tab-strip-background: rgb(${rgb_surf1} / 0.45) !important;
  --lmstudio-tab-panel-background: rgb(${rgb_bg}) !important;
  --lmstudio-chat-body-background: transparent !important;
  --bionic-transcript-code-block-bg: rgb(${rgb_card}) !important;
  --separator-border: rgb(${rgb_border_sub}) !important;
}

html,
body {
  background-color: rgb(var(--background)) !important;
  color: rgb(var(--foreground)) !important;
}

::selection {
  background-color: rgb(${rgb_accent_ctr}) !important;
  color: rgb(${rgb_fg}) !important;
}
EOCSS
}

ensure_desktop_wrapper() {
  [[ -n "$LMS_DESKTOP" || -n "$LMS_EXEC" ]] || return 0
  mkdir -p "$APPS_DIR"

  local target_desktop="$LMS_DESKTOP"
  if [[ -z "$target_desktop" ]]; then
    target_desktop="$APPS_DIR/lm-studio.desktop"
  elif [[ "$target_desktop" != "$APPS_DIR/"* ]]; then
    local base_name
    base_name="$(basename "$target_desktop")"
    local user_copy="$APPS_DIR/$base_name"
    [[ -f "$user_copy" ]] || cp "$target_desktop" "$user_copy"
    target_desktop="$user_copy"
  fi
  [[ -f "$target_desktop" ]] || return 0

  python3 - "$target_desktop" "$LAUNCHER_SCRIPT" "$LMS_EXEC" <<'PY' 2>/dev/null || return 0
import os, shlex, sys

desktop_path, launcher_path, resolved_exec = sys.argv[1], sys.argv[2], sys.argv[3]
raw = open(desktop_path, encoding="utf-8", errors="ignore").read()
lines = raw.splitlines()

def fmt_desktop_tok(tok: str) -> str:
    if any(c in tok for c in ' \t\n"\'\\><~|&;$*?#()`'):
        escaped = tok.replace("\\", "\\\\").replace('"', '\\"').replace("`", "\\`").replace("$", "\\$")
        return f'"{escaped}"'
    return tok

orig_exec = ""
orig_args = ""
current_exec = ""
in_entry = False
for ln in lines:
    stripped = ln.strip()
    if stripped.startswith("[") and stripped.endswith("]"):
        in_entry = (stripped == "[Desktop Entry]")
        continue
    if not in_entry:
        continue
    if ln.startswith("X-Alis-Original-Exec="):
        orig_exec = ln.split("=", 1)[1].strip()
    elif ln.startswith("X-Alis-Original-Args="):
        orig_args = ln.split("=", 1)[1].strip()
    elif ln.startswith("Exec="):
        current_exec = ln.split("=", 1)[1].strip()

# Resolve real underlying binary path (prefer verified registry exec when missing or upgraded)
real_bin = orig_exec
extra_args = orig_args
if not real_bin or not extra_args:
    if current_exec:
        try:
            parts = shlex.split(current_exec)
        except ValueError:
            parts = current_exec.split()
        if parts:
            if parts[0].endswith("lm-studio-launch.sh") and len(parts) >= 2:
                if not real_bin:
                    real_bin = parts[1]
                if not extra_args:
                    extra_args = " ".join(fmt_desktop_tok(p) for p in parts[2:])
            else:
                if not real_bin:
                    real_bin = parts[0]
                if not extra_args:
                    extra_args = " ".join(fmt_desktop_tok(p) for p in parts[1:])

if not extra_args:
    extra_args = "%U"

if resolved_exec and os.path.exists(resolved_exec):
    if not real_bin or not os.path.exists(real_bin) or os.path.basename(desktop_path) == "alis-app-lm-studio.desktop":
        real_bin = resolved_exec

if not real_bin:
    sys.exit(0)

new_exec_line = f"Exec={fmt_desktop_tok(launcher_path)} {fmt_desktop_tok(real_bin)} {extra_args}".strip()
new_try_exec = f"TryExec={real_bin}"

out = []
saw_orig = False
saw_args = False
saw_try = False
in_entry = False
inserted_entry_tail = False

def flush_entry_tail() -> None:
    global inserted_entry_tail
    if inserted_entry_tail:
        return
    if not saw_try and os.path.exists(real_bin):
        out.append(new_try_exec)
    if not saw_orig:
        out.append(f"X-Alis-Original-Exec={real_bin}")
    if not saw_args:
        out.append(f"X-Alis-Original-Args={extra_args}")
    inserted_entry_tail = True

for ln in lines:
    stripped = ln.strip()
    if stripped.startswith("[") and stripped.endswith("]"):
        if in_entry:
            flush_entry_tail()
        in_entry = (stripped == "[Desktop Entry]")
        out.append(ln)
        continue
    if not in_entry:
        out.append(ln)
        continue
    if ln.startswith("Exec="):
        out.append(new_exec_line)
    elif ln.startswith("TryExec=") and os.path.exists(real_bin):
        out.append(new_try_exec)
        saw_try = True
    elif ln.startswith("X-Alis-Original-Exec="):
        out.append(f"X-Alis-Original-Exec={real_bin}")
        saw_orig = True
    elif ln.startswith("X-Alis-Original-Args="):
        out.append(f"X-Alis-Original-Args={extra_args}")
        saw_args = True
    else:
        out.append(ln)

if in_entry:
    flush_entry_tail()

updated = "\n".join(out) + "\n"
if updated != raw:
    with open(desktop_path, "w", encoding="utf-8") as fh:
        fh.write(updated)
PY
}

restore_desktop_wrapper() {
  local candidate
  local -a candidates=("$APPS_DIR/alis-app-lm-studio.desktop" "$APPS_DIR/lm-studio.desktop")
  if [[ -d "$APPS_DIR" ]]; then
    for candidate in "$APPS_DIR"/*.desktop; do
      [[ -f "$candidate" ]] || continue
      if [[ "$candidate" != "$APPS_DIR/alis-app-lm-studio.desktop" && "$candidate" != "$APPS_DIR/lm-studio.desktop" ]] \
        && grep -q '^X-Alis-Original-Exec=' "$candidate" 2>/dev/null \
        && grep -q 'lm-studio-launch\.sh' "$candidate" 2>/dev/null; then
        candidates+=("$candidate")
      fi
    done
  fi
  for candidate in "${candidates[@]}"; do
    [[ -f "$candidate" ]] || continue
    python3 - "$candidate" <<'PY' 2>/dev/null || true
import shlex, sys

path = sys.argv[1]
raw = open(path, encoding="utf-8", errors="ignore").read()
lines = raw.splitlines()

def fmt_desktop_tok(tok: str) -> str:
    if any(c in tok for c in ' \t\n"\'\\><~|&;$*?#()`'):
        escaped = tok.replace("\\", "\\\\").replace('"', '\\"').replace("`", "\\`").replace("$", "\\$")
        return f'"{escaped}"'
    return tok

orig = ""
orig_args = ""
current_exec = ""
in_entry = False
for ln in lines:
    stripped = ln.strip()
    if stripped.startswith("[") and stripped.endswith("]"):
        in_entry = (stripped == "[Desktop Entry]")
        continue
    if not in_entry:
        continue
    if ln.startswith("X-Alis-Original-Exec="):
        orig = ln.split("=", 1)[1].strip()
    elif ln.startswith("X-Alis-Original-Args="):
        orig_args = ln.split("=", 1)[1].strip()
    elif ln.startswith("Exec="):
        current_exec = ln.split("=", 1)[1].strip()
if not orig:
    sys.exit(0)

if not orig_args and current_exec:
    try:
        parts = shlex.split(current_exec)
    except ValueError:
        parts = current_exec.split()
    if len(parts) >= 2 and parts[0].endswith("lm-studio-launch.sh"):
        orig_args = " ".join(fmt_desktop_tok(p) for p in parts[2:])

restore_args = orig_args or "%U"
out = []
in_entry = False
for ln in lines:
    stripped = ln.strip()
    if stripped.startswith("[") and stripped.endswith("]"):
        in_entry = (stripped == "[Desktop Entry]")
        out.append(ln)
        continue
    if not in_entry:
        out.append(ln)
        continue
    if ln.startswith("Exec="):
        tok = fmt_desktop_tok(orig)
        out.append(f"Exec={tok} {restore_args}".strip())
    elif ln.startswith("X-Alis-Original-Exec=") or ln.startswith("X-Alis-Original-Args="):
        continue
    else:
        out.append(ln)
updated = "\n".join(out) + "\n"
if updated != raw:
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(updated)
PY
  done
}

disable_theming() {
  rm -f "$GENERATED_CSS"
  restore_desktop_wrapper
  if curl -s --connect-timeout 1 "http://127.0.0.1:${CDP_PORT}/json" >/dev/null 2>&1; then
    local py
    py="$(venv_python)"
    [[ -f "$INJECT_SCRIPT" ]] && "$py" "$INJECT_SCRIPT" --remove --port "$CDP_PORT" 2>/dev/null || true
  fi
  log_module "disabled — removed generated CSS and restored launcher"
}

inject_css_cdp() {
  local css_file="$1"
  if ! curl -s --connect-timeout 1 "http://127.0.0.1:${CDP_PORT}/json" >/dev/null 2>&1; then
    return 1
  fi
  local py
  py="$(venv_python)"
  if [[ -f "$INJECT_SCRIPT" ]] && "$py" "$INJECT_SCRIPT" "$css_file" --port "$CDP_PORT" --mode "$_DETECTED_MODE" 2>/dev/null; then
    log_module "injected CSS via CDP (live update)"
    return 0
  fi
  return 1
}

main() {
  if [[ "${1:-}" == "--disable" ]]; then
    disable_theming
    exit 0
  fi

  local enabled
  enabled=$(config_bool '.appearance.wallpaperTheming.enableLmStudio' true)
  [[ "$enabled" == 'true' ]] || {
    disable_theming
    exit 0
  }

  if ! detect_lm_studio; then
    log_module "lm-studio not installed — skipping"
    exit 0
  fi

  if [[ ! -f "$COLORS_JSON" ]]; then
    log_module "no generated palette — skipping"
    exit 0
  fi

  alis_json_available || { log_module "neither jq nor python3 installed — skipping"; exit 0; }
  ensure_generated_dirs
  generate_css_from_colors_json > "$GENERATED_CSS"
  log_module "generated CSS: $GENERATED_CSS"

  ensure_desktop_wrapper

  if ! inject_css_cdp "$GENERATED_CSS"; then
    if pgrep -f 'LM-Studio|lm-studio' >/dev/null 2>&1; then
      log_module "CDP unavailable — CSS ready and will apply on next launch"
    else
      log_module "lm-studio not running"
    fi
  fi

  log_module "done"
}

main "$@"
