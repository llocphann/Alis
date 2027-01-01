#!/usr/bin/env bash

XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"
XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"
CACHE_DIR="$XDG_CACHE_HOME/quickshell"
STATE_DIR="$XDG_STATE_HOME/quickshell"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SHELL_ROOT="$(cd "$SCRIPT_DIR/../.." 2>/dev/null && pwd)"

# shellcheck source=scripts/lib/config-path.sh
source "$SCRIPT_DIR/../lib/config-path.sh"
# shellcheck source=scripts/lib/state-paths.sh
source "$SCRIPT_DIR/../lib/state-paths.sh"
GENERATED_DIR="$(alis_generated_dir)"
# shellcheck source=scripts/colors/lib/publish-if-changed.sh
source "$SCRIPT_DIR/lib/publish-if-changed.sh"
# shellcheck source=scripts/colors/lib/theme-profile.sh
source "$SCRIPT_DIR/lib/theme-profile.sh"
# shellcheck source=scripts/colors/lib/json-compat.sh
source "$SCRIPT_DIR/lib/json-compat.sh"
SHELL_CONFIG_FILE="$(alis_config_file)"
TEMPLATE_DIR="$XDG_CONFIG_HOME/matugen"
terminalscheme="$SCRIPT_DIR/terminal/scheme-base.json"

# Validate critical runtime JSON tooling early (jq preferred, python3 fallback)
if ! alis_json_available; then
    echo "[switchwall.sh] Missing required JSON dependency: install jq or python3" >&2
    exit 1
fi

# Serialized config.json write — flock prevents concurrent writes from
# clobbering each other. QML's FileView doesn't participate in this lock;
# ThemeService uses a 100ms delay to let FileView flush before invoking us.
_config_locked_write() {
    local lockfile="$SHELL_CONFIG_FILE.lock"
    (
        flock -w 5 200 || { echo "[switchwall.sh] config lock timeout" >&2; return 1; }
        jq "$@" "$SHELL_CONFIG_FILE" > "$SHELL_CONFIG_FILE.tmp" && \
            mv "$SHELL_CONFIG_FILE.tmp" "$SHELL_CONFIG_FILE"
    ) 200>"$lockfile"
}

_config_locked_set_string() {
    local dotpath="$1"
    local val="$2"
    if command -v jq >/dev/null 2>&1; then
        _config_locked_write --arg val "$val" ".${dotpath} = \$val"
        return $?
    fi
    local lockfile="$SHELL_CONFIG_FILE.lock"
    (
        flock -w 5 200 || { echo "[switchwall.sh] config lock timeout" >&2; return 1; }
        python3 - "$SHELL_CONFIG_FILE" "$SHELL_CONFIG_FILE.tmp" "$dotpath" "$val" <<'PY'
import json, os, sys
src, tmp, dotpath, val = sys.argv[1:5]
with open(src, encoding="utf-8") as fh:
    data = json.load(fh)
cur = data
parts = dotpath.lstrip(".").split(".")
for p in parts[:-1]:
    nxt = cur.get(p)
    if not isinstance(nxt, dict):
        nxt = {}
        cur[p] = nxt
    cur = nxt
cur[parts[-1]] = val
with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
    fh.write("\n")
os.replace(tmp, src)
PY
    ) 200>"$lockfile"
}

_config_locked_set_monitor_wallpaper() {
    local monitor="$1"
    local path="$2"
    local startWs="${3:-1}"
    local endWs="${4:-10}"
    if command -v jq >/dev/null 2>&1; then
        _config_locked_write --arg monitor "$monitor" \
           --arg path "$path" \
           --argjson startWs "$startWs" \
           --argjson endWs "$endWs" \
           '.background.wallpapersByMonitor = (
               (.background.wallpapersByMonitor // []) |
               map(select(.monitor != $monitor)) +
               [{
                   "monitor": $monitor,
                   "path": $path,
                   "workspaceFirst": $startWs,
                   "workspaceLast": $endWs
               }]
           )'
        return $?
    fi
    local lockfile="$SHELL_CONFIG_FILE.lock"
    (
        flock -w 5 200 || { echo "[switchwall.sh] config lock timeout" >&2; return 1; }
        python3 - "$SHELL_CONFIG_FILE" "$SHELL_CONFIG_FILE.tmp" "$monitor" "$path" "$startWs" "$endWs" <<'PY'
import json, os, sys
src, tmp, monitor, path, start_ws, end_ws = sys.argv[1:7]
with open(src, encoding="utf-8") as fh:
    data = json.load(fh)
bg = data.get("background")
if not isinstance(bg, dict):
    bg = {}
    data["background"] = bg
arr = bg.get("wallpapersByMonitor")
if not isinstance(arr, list):
    arr = []
arr = [item for item in arr if not (isinstance(item, dict) and item.get("monitor") == monitor)]
arr.append({
    "monitor": monitor,
    "path": path,
    "workspaceFirst": int(start_ws),
    "workspaceLast": int(end_ws),
})
bg["wallpapersByMonitor"] = arr
with open(tmp, "w", encoding="utf-8") as fh:
    json.dump(data, fh, indent=2)
    fh.write("\n")
os.replace(tmp, src)
PY
    ) 200>"$lockfile"
}

pre_process() {
    local mode_flag="$1"

    # Set GNOME color-scheme if mode_flag is dark or light
    if [[ "$mode_flag" == "dark" ]]; then
        gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
        gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3-dark'
    elif [[ "$mode_flag" == "light" ]]; then
        gsettings set org.gnome.desktop.interface color-scheme 'prefer-light'
        gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3'
    fi

    if [ ! -d "$CACHE_DIR"/user/generated ]; then
        mkdir -p "$CACHE_DIR"/user/generated
    fi
    alis_ensure_generated_compat_symlink
    mkdir -p "$GENERATED_DIR" "$GENERATED_DIR/wallpaper" "$GENERATED_DIR/terminal"
}

post_process() {
    local screen_width="$1"
    local screen_height="$2"
    local wallpaper_path="$3"
    # Editor theming is handled by modules/30-editors.sh via applycolor.sh.
}

hex_to_rgb_triplet() {
    local hex="$1"
    hex="${hex#\#}"
    [[ "$hex" =~ ^[A-Fa-f0-9]{6}$ ]] || return 1
    printf "%d,%d,%d\n" "0x${hex:0:2}" "0x${hex:2:2}" "0x${hex:4:2}"
}

write_chromium_theme_contract() {
    local source_json="$1"
    local output_path="$2"
    local hex_color=""
    local rgb_color=""

    [[ -f "$source_json" ]] || return 1
    hex_color=$(alis_json_pick "$source_json" "" app_headerbar_bg app_surface surface_container_low surface background)
    [[ "$hex_color" =~ ^#[A-Fa-f0-9]{6}$ ]] || return 1
    rgb_color=$(hex_to_rgb_triplet "$hex_color") || return 1
    printf '%s\n' "$rgb_color" > "$output_path"
}

write_generated_wallpaper_path() {
    local wallpaper_path="$1"
    local wallpaper_state_path="$GENERATED_DIR/wallpaper/path.txt"

    mkdir -p "$(dirname "$wallpaper_state_path")"
    printf '%s\n' "$wallpaper_path" > "$wallpaper_state_path"
}

get_max_monitor_resolution() {
    local width=1920
    local height=1080
    # Try Niri first
    if command -v niri >/dev/null 2>&1 && niri msg outputs >/dev/null 2>&1; then
        # Parse niri msg outputs for resolution (e.g., "  Current mode: 1920x1080@60.000")
        local res=$(niri msg outputs 2>/dev/null | grep -oP 'Current mode: \K\d+x\d+' | sort -t'x' -k1 -nr | head -1)
        if [[ -n "$res" ]]; then
            width=$(echo "$res" | cut -d'x' -f1)
            height=$(echo "$res" | cut -d'x' -f2)
        fi
    # Fallback to Hyprland
    elif command -v hyprctl >/dev/null 2>&1; then
        if command -v jq >/dev/null 2>&1; then
            width="$(hyprctl monitors -j 2>/dev/null | jq '([.[].width] | max)' | xargs)"
            height="$(hyprctl monitors -j 2>/dev/null | jq '([.[].height] | max)' | xargs)"
        elif command -v python3 >/dev/null 2>&1; then
            read -r width height < <(hyprctl monitors -j 2>/dev/null | python3 -c '
import json, sys
try:
    mons = json.load(sys.stdin)
    ws = [int(m.get("width", 0)) for m in mons if isinstance(m, dict)]
    hs = [int(m.get("height", 0)) for m in mons if isinstance(m, dict)]
    print(max(ws) if ws else 1920, max(hs) if hs else 1080)
except Exception:
    print(1920, 1080)
' 2>/dev/null) || true
        fi
    fi
    echo "$width $height"
}

check_and_prompt_upscale() {
    local img="$1"

    # Check if upscale notifications are disabled in config
    if [[ "$cfg_hide_upscale" == "true" ]]; then
        return
    fi

    local min_width_desired="" min_height_desired=""
    read -r min_width_desired min_height_desired <<< "$(get_max_monitor_resolution)"

    if [ -f "$img" ]; then
        local img_width="" img_height=""
        if is_video "$img"; then # Not check resolution for videos, just let em pass
            img_width=$min_width_desired
            img_height=$min_height_desired
        else
            local img_dims=""
            if [[ -x "$SHELL_ROOT/scripts/native-dispatch" ]]; then
                img_dims=$("$SHELL_ROOT/scripts/native-dispatch" image identify "$img" 2>/dev/null || true)
            fi
            read -r img_width img_height <<< "$img_dims"
            if { ! [[ "$img_width" =~ ^[0-9]+$ && "$img_height" =~ ^[0-9]+$ ]] || (( 10#$img_width <= 0 || 10#$img_height <= 0 )); } && command -v identify &>/dev/null; then
                local identify_target="$img"
                [[ "$identify_target" == -* ]] && identify_target="./$identify_target"
                img_dims=$(identify -ping -format "%w %h\n" "$identify_target" 2>/dev/null | head -n 1 || true)
                read -r img_width img_height <<< "$img_dims"
            fi
        fi
        if [[ "$img_width" =~ ^[0-9]+$ && "$img_height" =~ ^[0-9]+$ && "$min_width_desired" =~ ^[0-9]+$ && "$min_height_desired" =~ ^[0-9]+$ ]] && \
           (( 10#$img_width > 0 && 10#$img_height > 0 && 10#$min_width_desired > 0 && 10#$min_height_desired > 0 )) && \
           (( 10#$img_width < 10#$min_width_desired || 10#$img_height < 10#$min_height_desired )); then
            action=$(notify-send "Upscale?" \
                "Image resolution (${img_width}x${img_height}) is lower than screen resolution (${min_width_desired}x${min_height_desired})" \
                -A "open_upscayl=Open Upscayl"\
                -a "Wallpaper switcher")
            if [[ "$action" == "open_upscayl" ]]; then
                if command -v upscayl &>/dev/null; then
                    nohup upscayl > /dev/null 2>&1 &
                else
                    action2=$(notify-send \
                        -a "Wallpaper switcher" \
                        -c "im.error" \
                        -A "install_upscayl=Install Upscayl (Arch)" \
                        "Install Upscayl?" \
                        "yay -S upscayl-bin")
                    if [[ "$action2" == "install_upscayl" ]]; then
                        kitty -1 yay -S upscayl-bin
                        if command -v upscayl &>/dev/null; then
                            nohup upscayl > /dev/null 2>&1 &
                        fi
                    fi
                fi
            fi
        fi
    fi
}

CUSTOM_DIR="$XDG_CACHE_HOME/quickshell"
RESTORE_SCRIPT_DIR="$CUSTOM_DIR/scripts"
RESTORE_SCRIPT="$RESTORE_SCRIPT_DIR/__restore_video_wallpaper.sh"
THUMBNAIL_DIR="$CUSTOM_DIR/video_thumbnails"

is_video() {
    local extension="${1##*.}"
    [[ "$extension" == "mp4" || "$extension" == "webm" || "$extension" == "mkv" || "$extension" == "avi" || "$extension" == "mov" ]] && return 0 || return 1
}

is_gif() {
    local extension="${1##*.}"
    [[ "${extension,,}" == "gif" ]] && return 0 || return 1
}

has_valid_file() {
    local path="$1"
    [[ -n "$path" && -f "$path" && -s "$path" ]]
}

kill_existing_mpvpaper() {
    pkill -f -9 mpvpaper || true
}

# The mpvpaper restore-script machinery is gone: video wallpapers are played by
# Qt Multimedia natively (CHANGELOG: "Replaced mpvpaper with Qt Multimedia"), so
# start_mpvpaper_for_all_outputs() had no callers and the script written by
# create_restore_script() was executed by nothing in the tree. Generating it was
# not harmless — it interpolated the wallpaper's file name, unescaped, into a
# chmod +x bash script, so a name like 'holiday $(cmd).mp4' embedded live shell
# code. remove_restore() now deletes that artifact instead of blanking it, so the
# file an older version left behind is cleared on upgrade.
remove_restore() {
    rm -f "$RESTORE_SCRIPT"
}

set_wallpaper_path() {
    local path="$1"
    [[ -n "$path" && ! -d "$path" ]] || return 0
    if [ -f "$SHELL_CONFIG_FILE" ]; then
        _config_locked_set_string "background.wallpaperPath" "$path"
    fi
}

set_wallpaper_path_per_monitor() {
    local path="$1"
    local monitor="$2"
    local startWs="${3:-1}"
    local endWs="${4:-10}"

    if [ -f "$SHELL_CONFIG_FILE" ]; then
        _config_locked_set_monitor_wallpaper "$monitor" "$path" "$startWs" "$endWs"
    fi
}

set_thumbnail_path() {
    local path="$1"
    if [ -f "$SHELL_CONFIG_FILE" ]; then
        _config_locked_set_string "background.thumbnailPath" "$path"
    fi
}

set_backdrop_thumbnail_path() {
    local path="$1"
    if [ -f "$SHELL_CONFIG_FILE" ]; then
        _config_locked_set_string "background.backdrop.thumbnailPath" "$path"
    fi
}

get_focused_monitor_name() {
    if command -v niri >/dev/null 2>&1 && niri msg -j focused-output >/dev/null 2>&1; then
        if command -v jq >/dev/null 2>&1; then
            niri msg -j focused-output 2>/dev/null | jq -r '.name // ""'
        elif command -v python3 >/dev/null 2>&1; then
            niri msg -j focused-output 2>/dev/null | python3 -c 'import json,sys; d=json.load(sys.stdin); print(d.get("name","") if isinstance(d,dict) else "")' 2>/dev/null || echo ""
        else
            echo ""
        fi
        return
    fi
    if command -v hyprctl >/dev/null 2>&1; then
        if command -v jq >/dev/null 2>&1; then
            hyprctl monitors -j 2>/dev/null | jq -r '.[] | select(.focused == true) | .name' | head -1
        elif command -v python3 >/dev/null 2>&1; then
            hyprctl monitors -j 2>/dev/null | python3 -c 'import json,sys; ms=json.load(sys.stdin); print(next((m.get("name","") for m in ms if isinstance(m,dict) and m.get("focused") is True), ""))' 2>/dev/null || echo ""
        else
            echo ""
        fi
        return
    fi
    echo ""
 }

 resolve_effective_theming_wallpaper() {
    local focused_monitor
    focused_monitor="$(get_focused_monitor_name)"
    if command -v jq >/dev/null 2>&1; then
        jq -r --arg focused_monitor "$focused_monitor" '
            def monitor_entry: if ((.background.multiMonitor.enable // false) and ($focused_monitor != ""))
                then ((.background.wallpapersByMonitor // []) | map(select(.monitor == $focused_monitor)) | .[0])
                else null end;
            def main_path: (monitor_entry.path // .background.wallpaperPath // "");
            def monitor_backdrop: (monitor_entry.backdropPath // "");
            if (.appearance.wallpaperTheming.useBackdropForColors // false) then
                (if monitor_backdrop != "" then monitor_backdrop else (if (.background.backdrop.useMainWallpaper // "true") == true then main_path else (.background.backdrop.wallpaperPath // main_path) end) end)
            else
                main_path
            end // ""
        ' "$SHELL_CONFIG_FILE" 2>/dev/null || echo ""
        return
    fi
    python3 - "$SHELL_CONFIG_FILE" "$focused_monitor" <<'PY' 2>/dev/null || echo ""
import json, sys
cfg_path, focused_monitor = sys.argv[1], sys.argv[2]
with open(cfg_path, encoding="utf-8") as fh:
    cfg = json.load(fh)
def get(obj, *keys):
    cur = obj
    for k in keys:
        if isinstance(cur, dict) and k in cur:
            cur = cur[k]
        else:
            return None
    return cur
def jq_or(v, default):
    return default if (v is None or v is False) else v
monitor_entry = None
if jq_or(get(cfg, "background", "multiMonitor", "enable"), False) and focused_monitor:
    for item in jq_or(get(cfg, "background", "wallpapersByMonitor"), []):
        if isinstance(item, dict) and item.get("monitor") == focused_monitor:
            monitor_entry = item
            break
mon_path = monitor_entry.get("path") if isinstance(monitor_entry, dict) else None
main_path = jq_or(jq_or(mon_path, get(cfg, "background", "wallpaperPath")), "")
mon_bd = monitor_entry.get("backdropPath") if isinstance(monitor_entry, dict) else None
monitor_backdrop = jq_or(mon_bd, "")
if jq_or(get(cfg, "appearance", "wallpaperTheming", "useBackdropForColors"), False):
    if monitor_backdrop != "":
        res = monitor_backdrop
    else:
        ib_use_main = jq_or(get(cfg, "background", "backdrop", "useMainWallpaper"), "true")
        res = main_path if ib_use_main is True else jq_or(get(cfg, "background", "backdrop", "wallpaperPath"), main_path)
else:
    res = main_path
print(jq_or(res, ""))
PY
 }

 # Wallpaper loops routinely open on black or a fade-in, so frame 0 produces a
# nearly black palette and a misleading accent. ffmpeg's thumbnail filter scores
# a batch of frames and returns a representative one instead.
extract_representative_frame() {
    local media_path="$1"
    local out_path="$2"
    mkdir -p "$(dirname "$out_path")"

    if nice -n 19 ffmpeg -y -threads 1 -i "$media_path" -threads 1 -vf "thumbnail=n=100" -frames:v 1 -update 1 -q:v 2 \
        "$out_path" >/dev/null 2>&1 && [ -s "$out_path" ]; then
        return 0
    fi
    # Very short or unusual clips can defeat the filter; fall back to frame 0.
    nice -n 19 ffmpeg -y -threads 1 -i "$media_path" -threads 1 -vframes 1 -update 1 -q:v 2 "$out_path" >/dev/null 2>&1
}

ensure_color_preview_for_media() {
    local media_path="$1"
    local out_path="$2"
    mkdir -p "$(dirname "$out_path")"

    if is_video "$media_path"; then
        if ! command -v ffmpeg >/dev/null 2>&1; then
            echo "[switchwall.sh] Missing ffmpeg for video color preview generation" >&2
            return 1
        fi
        extract_representative_frame "$media_path" "$out_path"
        return $?
    fi

    if is_gif "$media_path"; then
        if [[ -x "$SCRIPT_DIR/../native-dispatch" ]] && "$SCRIPT_DIR/../native-dispatch" image first-frame "$media_path" "$out_path" >/dev/null 2>&1; then
            return 0
        fi
        if command -v magick >/dev/null 2>&1; then
            MAGICK_THREAD_LIMIT=1 magick -limit thread 1 "$media_path[0]" "$out_path" >/dev/null 2>&1
            return $?
        fi
        if command -v ffmpeg >/dev/null 2>&1; then
            extract_representative_frame "$media_path" "$out_path"
            return $?
        fi
        echo "[switchwall.sh] Missing native image helper/ffmpeg for gif color preview generation" >&2
        return 1
    fi

    return 1
 }

switch() {
    local _theme_perf_total="" _theme_perf_generate="" _theme_perf_publish="" _theme_perf_dark=""
    if [[ "${ALIS_THEME_PROFILE:-}" == "1" ]]; then
        _theme_perf_total="$(date +%s%N)"
    fi
    imgpath="$1"
    mode_flag="$2"
    type_flag="$3"
    color_flag="$4"
    color="$5"
    skip_config_write="$6"
    noswitch_flag="${7:-}"

    # Per-monitor wallpaper changes: only update config, skip color generation
    # Global theme colors should only change from global wallpaper changes
    if [[ -n "$monitor_name" && -n "$imgpath" ]]; then
        set_wallpaper_path_per_monitor "$imgpath" "$monitor_name" "$start_workspace" "$end_workspace"
        echo "[switchwall.sh] Per-monitor wallpaper set for $monitor_name, skipping global color generation"
        return
    fi

    # Start Gemini auto-categorization if enabled
    if [[ "$cfg_ai_styling" == "true" ]]; then
        "$SCRIPT_DIR/../ai/gemini-categorize-wallpaper.sh" "$imgpath" > "$GENERATED_DIR/wallpaper/category.txt" &
    fi

    # Hyprland-specific cursor/monitor math: only run if hyprctl is available.
    # On Niri or other compositors we fall back to centered defaults to avoid
    # spamming errors while still producing valid colors.
    if command -v hyprctl >/dev/null 2>&1; then
        focused_monitor_info=$(hyprctl monitors -j 2>/dev/null | python3 -c 'import json,sys
try:
 m=next((x for x in json.load(sys.stdin) if x.get("focused")), None)
 if m: print(f"{m.get(\"scale\",1)} {m.get(\"x\",0)} {m.get(\"y\",0)} {m.get(\"height\",1080)}")
except Exception: pass' 2>/dev/null)
        if [[ -n "$focused_monitor_info" ]]; then
            read scale screenx screeny screensizey <<< "$focused_monitor_info"
            cursor_json=$(hyprctl cursorpos -j 2>/dev/null)
            read cursorposx cursorposy <<< "$(printf '%s' "$cursor_json" | python3 -c 'import json,sys
try:
 c=json.load(sys.stdin)
 if "x" in c and "y" in c: print(f"{c[\"x\"]} {c[\"y\"]}")
except Exception: pass' 2>/dev/null)"
            if [[ -n "$cursorposx" && -n "$cursorposy" ]]; then
                cursorposx=$(awk -v cx="$cursorposx" -v sx="$screenx" -v sc="$scale" 'BEGIN { printf "%d", (cx - sx) * sc }')
                cursorposy=$(awk -v cy="$cursorposy" -v sy="$screeny" -v sc="$scale" 'BEGIN { printf "%d", (cy - sy) * sc }')
            else
                cursorposx=960
                cursorposy=540
            fi
            cursorposy_inverted=$((screensizey - cursorposy))
        else
            scale=1
            screenx=0
            screeny=0
            screensizey=1080
            cursorposx=960
            cursorposy=540
            cursorposy_inverted=$((screensizey - cursorposy))
        fi
    else
        scale=1
        screenx=0
        screeny=0
        screensizey=1080
        cursorposx=960
        cursorposy=540
        cursorposy_inverted=$((screensizey - cursorposy))
    fi

    if [[ "$color_flag" != "1" ]]; then
        if [[ -n "$noswitch_flag" ]]; then
            # --noswitch without --image: read current wallpaper from config for color regeneration
            if [[ -z "$imgpath" ]]; then
                imgpath=$(resolve_effective_theming_wallpaper)
            fi
            if [[ -z "$imgpath" || ! -f "$imgpath" ]]; then
                local meta_file="$GENERATED_DIR/theme-meta.json"
                local meta_source="" meta_seed=""
                if [[ -s "$meta_file" ]]; then
                    if command -v jq >/dev/null 2>&1; then
                        meta_source="$(jq -r '.source_path // empty' "$meta_file" 2>/dev/null || true)"
                        meta_seed="$(jq -r '.seed_color // empty' "$meta_file" 2>/dev/null || true)"
                    else
                        meta_source="$(alis_json_pick "$meta_file" "" source_path)"
                        meta_seed="$(alis_json_pick "$meta_file" "" seed_color)"
                    fi
                fi
                if [[ -n "$meta_source" && -f "$meta_source" ]]; then
                    echo "[switchwall.sh] --noswitch: Wallpaper path '${imgpath:-<empty>}' invalid, falling back to theme-meta source_path: $meta_source" >&2
                    if [[ -n "$imgpath" && -d "$imgpath" ]]; then
                        set_wallpaper_path "$meta_source"
                    fi
                    imgpath="$meta_source"
                elif [[ "$meta_seed" =~ ^#?[[:xdigit:]]{6}$ ]]; then
                    echo "[switchwall.sh] --noswitch: Wallpaper path '${imgpath:-<empty>}' invalid, falling back to theme-meta seed_color: $meta_seed" >&2
                    color_flag="1"
                    color="$meta_seed"
                    imgpath=""
                elif [[ -f "$GENERATED_DIR/color.txt" ]]; then
                    local cached_color=""
                    cached_color="$(head -n 1 "$GENERATED_DIR/color.txt" 2>/dev/null | tr -d '[:space:]')"
                    if [[ "$cached_color" =~ ^#?[[:xdigit:]]{6}$ ]]; then
                        echo "[switchwall.sh] --noswitch: Wallpaper path '${imgpath:-<empty>}' invalid, falling back to cached color.txt: $cached_color" >&2
                        color_flag="1"
                        color="$cached_color"
                        imgpath=""
                    else
                        echo "[switchwall.sh] --noswitch: No valid wallpaper path or cached seed color available" >&2
                        exit 1
                    fi
                else
                    echo "[switchwall.sh] --noswitch: No valid wallpaper path or cached seed color available" >&2
                    exit 1
                fi
            else
                echo "[switchwall.sh] --noswitch: Using current wallpaper for color regeneration: $imgpath"
            fi
        else
            if [[ -z "$imgpath" ]]; then
                echo 'Aborted'
                exit 0
            fi
            if [[ ! -f "$imgpath" ]]; then
                echo "[switchwall.sh] Invalid wallpaper path (not a regular file): $imgpath" >&2
                exit 1
            fi
        fi
    fi

    if [[ "$color_flag" == "1" ]]; then
        # Static/custom themes keep their palette, but an explicit wallpaper
        # selection must still update the wallpaper path. Previously this branch
        # skipped set_wallpaper_path() entirely, so online "Set as wallpaper"
        # appeared to do nothing whenever appearance.theme was not "auto".
        if [[ -n "$imgpath" && -f "$imgpath" && "$skip_config_write" != "1" ]]; then
            set_wallpaper_path "$imgpath"
            set_thumbnail_path ""
            remove_restore
        fi
        generate_colors_material_args=(--color "$color")
    else
        check_and_prompt_upscale "$imgpath" &
        kill_existing_mpvpaper

        if is_video "$imgpath"; then
            mkdir -p "$THUMBNAIL_DIR"

            # Only check for ffmpeg (needed for thumbnail generation)
            # mpvpaper is no longer needed - Qt Multimedia handles video playback natively
            if ! command -v ffmpeg &> /dev/null; then
                echo "Missing dependency: ffmpeg"
                echo "Arch: sudo pacman -S ffmpeg"
                action=$(notify-send \
                    -a "Wallpaper switcher" \
                    -c "im.error" \
                    -A "install_arch=Install (Arch)" \
                    "Can't switch to video wallpaper" \
                    "Missing dependency: ffmpeg (needed for thumbnail generation)")
                if [[ "$action" == "install_arch" ]]; then
                    kitty -1 sudo pacman -S ffmpeg
                    if command -v ffmpeg &>/dev/null; then
                        notify-send 'Wallpaper switcher' 'Alright, try again!' -a "Wallpaper switcher"
                    fi
                fi
                exit 0
            fi

            # Extract first frame for thumbnail (used for color generation)
            # Use md5sum hash of full path to avoid collisions between videos with same basename
            thumbnail="$THUMBNAIL_DIR/$(echo -n "$imgpath" | md5sum | cut -d' ' -f1).jpg"
            config_thumbnail="${cfg_thumbnail_path#file://}"
            local cfg_wp_clean="${cfg_wallpaper_path#file://}"
            local img_clean="${imgpath#file://}"

            # Only reuse config_thumbnail if it belongs to this exact video;
            # during video-to-video switches with --skip-config-write, config.json
            # may still hold the PREVIOUS video's thumbnailPath.
            if [[ -n "$config_thumbnail" && "$cfg_wp_clean" == "$img_clean" ]] && has_valid_file "$config_thumbnail"; then
                thumbnail="$config_thumbnail"
            elif ! has_valid_file "$thumbnail"; then
                extract_representative_frame "$imgpath" "$thumbnail"
            fi

            if ! has_valid_file "$thumbnail"; then
                echo "Cannot create thumbnail for color generation"
                remove_restore
                exit 1
            fi

            # Set wallpaper path (Qt Multimedia Video component will handle playback)
            if [[ "$skip_config_write" != "1" ]]; then
                set_wallpaper_path "$imgpath"
            fi

            # Set thumbnail path (used for color generation and as fallback)
            if [[ "$skip_config_write" != "1" ]]; then
                set_thumbnail_path "$thumbnail"
            fi

            # Use thumbnail for color generation
            generate_colors_material_args=(--path "$thumbnail")
            remove_restore
        else
            color_source="$imgpath"
            if is_gif "$imgpath"; then
                color_preview="$THUMBNAIL_DIR/$(echo -n "$imgpath" | md5sum | cut -d' ' -f1).jpg"
                if ensure_color_preview_for_media "$imgpath" "$color_preview"; then
                    color_source="$color_preview"
                fi
            fi
            generate_colors_material_args=(--path "$color_source")
            # Update wallpaper path in config
            if [[ "$skip_config_write" != "1" ]]; then
                set_wallpaper_path "$imgpath"
            fi
            # Clear video thumbnail path (prevents stale video colors)
            if [[ "$skip_config_write" != "1" ]]; then
                set_thumbnail_path ""
            fi
            remove_restore
        fi
    fi

    # If useBackdropForColors is enabled, override color source to use backdrop wallpaper
    local using_separate_backdrop="0"
    if [[ "$color_flag" != "1" ]]; then
        if [[ "$cfg_use_backdrop" == "true" ]]; then
            local backdrop_use_main="$cfg_ii_backdrop_use_main"
            local backdrop_path="$cfg_ii_backdrop_path"

            if [[ "$backdrop_use_main" != "true" && -n "$backdrop_path" && -f "$backdrop_path" ]]; then
                using_separate_backdrop="1"
                echo "[switchwall.sh] Using backdrop wallpaper for color generation ($cfg_panel_family): $backdrop_path"
                # Check if backdrop is a video - use its thumbnail instead
                if is_video "$backdrop_path"; then
                    local backdrop_thumb="$THUMBNAIL_DIR/$(echo -n "$backdrop_path" | md5sum | cut -d' ' -f1).jpg"
                    if [[ -f "$backdrop_thumb" ]]; then
                        generate_colors_material_args=(--path "$backdrop_thumb")
                    fi
                else
                    generate_colors_material_args=(--path "$backdrop_path")
                fi
            fi
        elif [[ "$cfg_backdrop_enable" == "true" && "$cfg_backdrop_hide_wallpaper" == "true" && "$cfg_ii_backdrop_use_main" != "true" && -n "$cfg_ii_backdrop_path" && "${imgpath#file://}" == "${cfg_ii_backdrop_path#file://}" ]]; then
            using_separate_backdrop="1"
        fi
    fi

    # Resolve live wallpaper color & effects grading so auto-theming extracts
    # colors from the edited/graded wallpaper (not only the raw source image).
    local -a grade_args=()
    if [[ "$color_flag" != "1" && "$using_separate_backdrop" != "1" && "$grade_disabled" != "1" ]]; then
        local eff_b="$grade_brightness"
        local eff_c="$grade_contrast"
        local eff_s="$grade_saturation"
        local eff_h="$grade_hue"
        local eff_v="$grade_vignette"
        local eff_ts="$grade_tint_strength"
        local eff_tc="$grade_tint_color"

        if [[ "$grade_explicit" != "1" ]]; then
            eff_b="${cfg_grade_brightness:-0}"
            eff_c="${cfg_grade_contrast:-1}"
            eff_s="${cfg_grade_saturation:-1}"
            eff_h="${cfg_grade_hue:-0}"
            eff_v="${cfg_grade_vignette:-0}"
            eff_ts="0"
            eff_tc=""

            if [[ "$cfg_per_wallpaper_overrides" == "true" && -n "$imgpath" ]]; then
                local overrides_file=""
                overrides_file="$(alis_resolve_state_file "$(alis_state_dir)/wallpaper-overrides.json" "$(alis_xdg_state_home)/alis/wallpaper-overrides.json")"
                if [[ -s "$overrides_file" ]]; then
                    local canonical_img="${imgpath#file://}"
                    while [[ ${#canonical_img} -gt 1 && "$canonical_img" == */ ]]; do
                        canonical_img="${canonical_img%/}"
                    done
                    local -a _ov_grade=()
                    if command -v jq >/dev/null 2>&1; then
                        mapfile -t _ov_grade < <(jq -r --arg key "$canonical_img" '
                            (.entries[$key].grading // null) as $g |
                            if ($g | type) == "object" then [
                                (if $g.brightness != null then ($g.brightness | tostring) else "" end),
                                (if $g.contrast != null then ($g.contrast | tostring) else "" end),
                                (if $g.saturation != null then ($g.saturation | tostring) else "" end),
                                (if $g.hue != null then ($g.hue | tostring) else "" end),
                                (if $g.vignette != null then ($g.vignette | tostring) else "" end)
                            ] | .[] else empty end
                        ' "$overrides_file" 2>/dev/null || true)
                    elif command -v python3 >/dev/null 2>&1; then
                        mapfile -t _ov_grade < <(python3 - "$overrides_file" "$canonical_img" <<'PY' 2>/dev/null || true
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        data = json.load(fh)
except Exception:
    sys.exit(0)
entries = data.get("entries") if isinstance(data, dict) else None
entry = entries.get(sys.argv[2]) if isinstance(entries, dict) else None
g = entry.get("grading") if isinstance(entry, dict) else None
if isinstance(g, dict):
    for key in ("brightness", "contrast", "saturation", "hue", "vignette"):
        val = g.get(key)
        print("" if val is None else str(val))
PY
                        )
                    fi
                    if (( ${#_ov_grade[@]} >= 5 )); then
                        [[ -n "${_ov_grade[0]}" ]] && eff_b="${_ov_grade[0]}"
                        [[ -n "${_ov_grade[1]}" ]] && eff_c="${_ov_grade[1]}"
                        [[ -n "${_ov_grade[2]}" ]] && eff_s="${_ov_grade[2]}"
                        [[ -n "${_ov_grade[3]}" ]] && eff_h="${_ov_grade[3]}"
                        [[ -n "${_ov_grade[4]}" ]] && eff_v="${_ov_grade[4]}"
                    fi
                fi
            fi
        fi

        [[ -z "$eff_b" || "$eff_b" == "null" ]] && eff_b="0"
        [[ -z "$eff_c" || "$eff_c" == "null" ]] && eff_c="1"
        [[ -z "$eff_s" || "$eff_s" == "null" ]] && eff_s="1"
        [[ -z "$eff_h" || "$eff_h" == "null" ]] && eff_h="0"
        [[ -z "$eff_v" || "$eff_v" == "null" ]] && eff_v="0"
        [[ -z "$eff_ts" || "$eff_ts" == "null" ]] && eff_ts="0"
        [[ "$eff_tc" == "null" ]] && eff_tc=""

        if LC_ALL=C awk -v b="$eff_b" -v c="$eff_c" -v s="$eff_s" -v h="$eff_h" -v v="$eff_v" -v ts="$eff_ts" -v tc="$eff_tc" 'BEGIN {
            b += 0; c += 0; s += 0; h += 0; v += 0; ts += 0
            ab = (b < 0 ? -b : b)
            ac = ((c - 1.0) < 0 ? -(c - 1.0) : (c - 1.0))
            as = ((s - 1.0) < 0 ? -(s - 1.0) : (s - 1.0))
            ah = (h < 0 ? -h : h)
            active = (ab > 0.001 || ac > 0.001 || as > 0.001 || ah > 0.05 || v > 0.001 || (ts > 0.001 && tc != ""))
            exit(active ? 0 : 1)
        }'; then
            grade_args=(
                --grade-brightness "$eff_b"
                --grade-contrast "$eff_c"
                --grade-saturation "$eff_s"
                --grade-hue "$eff_h"
                --grade-vignette "$eff_v"
            )
            if [[ -n "$eff_tc" ]] && LC_ALL=C awk -v ts="$eff_ts" 'BEGIN { exit !((ts + 0) > 0.001) }'; then
                grade_args+=(--grade-tint-strength "$eff_ts" --grade-tint-color "$eff_tc")
            fi
        fi
    fi

    # Auto light/dark reads the exact image used for color generation
    # (including backdrop/video thumbnail and active wallpaper grading), with alpha removed from luminance.
    if [[ -z "$mode_flag" && "$cfg_auto_dark_light" == "true" ]]; then
        local lum_source="$imgpath" lum_index
        for ((lum_index = 0; lum_index < ${#generate_colors_material_args[@]} - 1; lum_index++)); do
            [[ "${generate_colors_material_args[lum_index]}" == "--path" ]] && lum_source="${generate_colors_material_args[lum_index + 1]}"
        done
        if [[ -f "$lum_source" ]]; then
            wp_lum=""
            if [[ -x "$SCRIPT_DIR/../native-dispatch" ]]; then
                wp_lum=$("$SCRIPT_DIR/../native-dispatch" image luma "${grade_args[@]}" -- "$lum_source" 2>/dev/null || true)
            fi
            if [[ -z "$wp_lum" ]]; then
                local _luma_py=""
                _luma_py="$(alis_resolve_venv_python)"
                if command -v "$_luma_py" >/dev/null 2>&1 || [[ -x "$_luma_py" ]]; then
                    wp_lum=$("$_luma_py" "$SCRIPT_DIR/generate_colors_material.py" --path="$lum_source" --luma-only "${grade_args[@]}" 2>/dev/null || true)
                fi
            fi
            if [[ -z "$wp_lum" ]] && command -v magick >/dev/null 2>&1; then
                wp_lum=$(MAGICK_THREAD_LIMIT=1 magick "${lum_source}[0]" -alpha off -resize 64x64\! -colorspace Gray -format '%[fx:mean]' info: 2>/dev/null)
            fi
            if [[ -n "$wp_lum" ]]; then
                if LC_ALL=C awk -v l="$wp_lum" 'BEGIN { exit !(l > 0.5) }'; then mode_flag="light"; else mode_flag="dark"; fi
                echo "[switchwall.sh] auto dark/light: luminance ${wp_lum} of ${lum_source} -> ${mode_flag}"
            fi
        fi
    fi
    if [[ -z "$mode_flag" ]]; then
        [[ "$cfg_preferred_darkmode" == "false" ]] && mode_flag="light" || mode_flag="dark"
    fi
    generate_colors_material_args+=(--mode "$mode_flag")

    [[ -n "$type_flag" ]] && generate_colors_material_args+=(--scheme "$type_flag")
    generate_colors_material_args+=(--termscheme "$terminalscheme" --blend_bg_fg)
    generate_colors_material_args+=(--cache "$GENERATED_DIR/color.txt")
    if (( ${#grade_args[@]} > 0 )); then
        generate_colors_material_args+=("${grade_args[@]}")
    fi

    pre_process "$mode_flag"
    write_generated_wallpaper_path "$imgpath"

    # Check if app and shell theming is enabled in config
    local enable_apps_shell="$cfg_enable_apps_shell"
    local enable_terminal="$cfg_enable_terminal"

    # Skip entirely only if BOTH app theming AND terminal theming are disabled
    if [ "$enable_apps_shell" == "false" ] && [ "$enable_terminal" == "false" ]; then
        echo "Both app/shell and terminal theming disabled, skipping color generation"
        return
    fi

    # Set terminal generation properties from config (batched reads from cfg_*)
    [[ "$cfg_term_saturation" != "null" && -n "$cfg_term_saturation" ]] && generate_colors_material_args+=(--term_saturation "$cfg_term_saturation")
    [[ "$cfg_term_brightness" != "null" && -n "$cfg_term_brightness" ]] && generate_colors_material_args+=(--term_brightness "$cfg_term_brightness")
    [[ "$cfg_term_harmony" != "null" && -n "$cfg_term_harmony" ]] && generate_colors_material_args+=(--harmony "$cfg_term_harmony")
    [[ "$cfg_term_bg_brightness" != "null" && -n "$cfg_term_bg_brightness" ]] && generate_colors_material_args+=(--term_bg_brightness "$cfg_term_bg_brightness")
    [[ "$cfg_color_strength" != "null" && -n "$cfg_color_strength" ]] && generate_colors_material_args+=(--color-strength "$cfg_color_strength")
    [[ "$cfg_harmonize_threshold" != "null" && -n "$cfg_harmonize_threshold" ]] && generate_colors_material_args+=(--harmonize_threshold "$cfg_harmonize_threshold")
    [[ "$cfg_term_fg_boost" != "null" && -n "$cfg_term_fg_boost" ]] && generate_colors_material_args+=(--term_fg_boost "$cfg_term_fg_boost")
    [[ "$cfg_soften_colors" == "true" ]] && generate_colors_material_args+=(--soften)
    [[ "$cfg_color_invert" == "true" ]] && generate_colors_material_args+=(--invert-hue)

    # Generate colors and render templates through the reversible native
    # selector. The selector resolves the Python interpreter only if fallback
    # is actually needed, so Rust mode does not activate a Python venv.

    local _tmp_tag="tmp.$$"
    _scss_tmp="$GENERATED_DIR/material_colors.scss.${_tmp_tag}"
    _json_tmp="$GENERATED_DIR/colors.json.${_tmp_tag}"
    _json_out="$GENERATED_DIR/colors.json"
    _palette_tmp="$GENERATED_DIR/palette.json.${_tmp_tag}"
    _palette_out="$GENERATED_DIR/palette.json"
    _app_palette_tmp="$GENERATED_DIR/app-palette.json.${_tmp_tag}"
    _app_palette_out="$GENERATED_DIR/app-palette.json"
    _terminal_tmp="$GENERATED_DIR/terminal.json.${_tmp_tag}"
    _terminal_out="$GENERATED_DIR/terminal.json"
    _meta_tmp="$GENERATED_DIR/theme-meta.json.${_tmp_tag}"
    _meta_out="$GENERATED_DIR/theme-meta.json"
    _chromium_tmp="$GENERATED_DIR/chromium.theme.${_tmp_tag}"
    _chromium_out="$GENERATED_DIR/chromium.theme"
    force_dark_terminal="$cfg_force_dark_terminal"
    local theme_generation_succeeded=false
    # The default generator stderr is intentionally silenced. In opt-in
    # profiling mode expose its stage timers to the invoking terminal/log.
    local _theme_perf_stderr="/dev/null"
    if [[ "${ALIS_THEME_PROFILE:-}" == "1" ]]; then
        _theme_perf_stderr="/dev/stderr"
        if [[ -n "${ALIS_THEME_PROFILE_LOG:-}" && -f "$ALIS_THEME_PROFILE_LOG" && ! -L "$ALIS_THEME_PROFILE_LOG" ]]; then
            _theme_perf_stderr="$ALIS_THEME_PROFILE_LOG"
        fi
    fi

    # 1) Generate authoritative shell/UI colors.json + render app templates.
    if [[ "${ALIS_THEME_PROFILE:-}" == "1" ]]; then
        _theme_perf_generate="$(date +%s%N)"
    fi
    if "$SCRIPT_DIR/../native-dispatch" theme "${generate_colors_material_args[@]}" \
        --json-output "$_json_tmp" \
        --palette-output "$_palette_tmp" \
        --app-palette-output "$_app_palette_tmp" \
        --terminal-output "$_terminal_tmp" \
        --meta-output "$_meta_tmp" \
        --scss-output "$_scss_tmp" \
        --render-templates "$TEMPLATE_DIR" \
        > /dev/null 2>>"$_theme_perf_stderr" && [[ -s "$_json_tmp" ]]; then
        theme_generation_succeeded=true
        theme_perf_stage switchwall native_generation "$_theme_perf_generate"
        if [[ "${ALIS_THEME_PROFILE:-}" == "1" ]]; then
            _theme_perf_publish="$(date +%s%N)"
        fi
        # colors.json remains the authoritative compatibility notification for
        # MaterialThemeLoader until the pipeline has a separate generation-ready
        # signal. Preserve its replacement semantics, but avoid rewriting the
        # auxiliary outputs when their content is identical.
        mv "$_json_tmp" "$_json_out"
        [[ -s "$_palette_tmp" ]] && publish_if_changed "$_palette_tmp" "$_palette_out" || rm -f "$_palette_tmp"
        [[ -s "$_app_palette_tmp" ]] && publish_if_changed "$_app_palette_tmp" "$_app_palette_out" || rm -f "$_app_palette_tmp"
        if [[ "$force_dark_terminal" == "true" && "$mode_flag" != "dark" ]]; then
            rm -f "$_terminal_tmp"
        else
            [[ -s "$_terminal_tmp" ]] && publish_if_changed "$_terminal_tmp" "$_terminal_out" || rm -f "$_terminal_tmp"
        fi
        [[ -s "$_meta_tmp" ]] && publish_if_changed "$_meta_tmp" "$_meta_out" || rm -f "$_meta_tmp"
        if [[ "$force_dark_terminal" != "true" || "$mode_flag" == "dark" ]]; then
            [[ -s "$_scss_tmp" ]] && publish_if_changed "$_scss_tmp" "$GENERATED_DIR/material_colors.scss" || rm -f "$_scss_tmp"
        fi
        if write_chromium_theme_contract "$_app_palette_out" "$_chromium_tmp" && [[ -s "$_chromium_tmp" ]]; then
            publish_if_changed "$_chromium_tmp" "$_chromium_out" || rm -f "$_chromium_tmp"
        else
            rm -f "$_chromium_tmp"
        fi
        theme_perf_stage switchwall file_publication "$_theme_perf_publish"
    else
        theme_perf_stage switchwall native_generation_failed "$_theme_perf_generate"
        echo "[switchwall] Warning: colors.json generation failed, keeping previous JSON" >&2
        rm -f "$_json_tmp"
        rm -f "$_palette_tmp"
        rm -f "$_app_palette_tmp"
        rm -f "$_terminal_tmp"
        rm -f "$_meta_tmp"
        rm -f "$_scss_tmp"
        rm -f "$_chromium_tmp"
    fi

    if [[ "$force_dark_terminal" == "true" ]]; then
        if [[ "${ALIS_THEME_PROFILE:-}" == "1" ]]; then
            _theme_perf_dark="$(date +%s%N)"
        fi
        if [[ "$mode_flag" == "dark" && "$theme_generation_succeeded" == "true" ]]; then
            theme_perf_stage switchwall forced_dark_terminal "$_theme_perf_dark"
        else
        scss_generate_args=("${generate_colors_material_args[@]}")

        # Reuse the first generation's exact seed and resolved scheme when it
        # succeeded from an image, avoiding a second image decode/quantization.
        # Source-path validation keeps stale metadata from affecting retries.
        if [[ "$theme_generation_succeeded" == "true" ]]; then
            local source_image_path="" cached_seed="" cached_scheme="" meta_source=""
            for ((i = 0; i + 1 < ${#generate_colors_material_args[@]}; i++)); do
                if [[ "${generate_colors_material_args[$i]}" == "--path" ]]; then
                    source_image_path="${generate_colors_material_args[$((i + 1))]}"
                    break
                fi
            done
            if [[ -n "$source_image_path" && -s "$_meta_out" ]]; then
                if command -v jq >/dev/null 2>&1; then
                    meta_source="$(jq -r '.source_path // empty' "$_meta_out" 2>/dev/null || true)"
                    cached_seed="$(jq -r '.seed_color // empty' "$_meta_out" 2>/dev/null || true)"
                    cached_scheme="$(jq -r '.scheme // empty' "$_meta_out" 2>/dev/null || true)"
                else
                    meta_source="$(alis_json_pick "$_meta_out" "" source_path)"
                    cached_seed="$(alis_json_pick "$_meta_out" "" seed_color)"
                    cached_scheme="$(alis_json_pick "$_meta_out" "" scheme)"
                fi
                if [[ "$meta_source" == "$source_image_path" && "$cached_seed" =~ ^#?[[:xdigit:]]{6}$ && "$cached_scheme" =~ ^(scheme-content|scheme-expressive|scheme-gradient|scheme-fidelity|scheme-fruit-salad|scheme-monochrome|scheme-neutral|scheme-rainbow|scheme-tonal-spot|scheme-vibrant)$ ]]; then
                    local -a cached_args=()
                    local replaced_path=false replaced_scheme=false
                    for ((i = 0; i < ${#scss_generate_args[@]}; i++)); do
                        case "${scss_generate_args[$i]}" in
                            --path)
                                i=$((i + 1))
                                cached_args+=(--color "$cached_seed")
                                replaced_path=true
                                ;;
                            --scheme)
                                i=$((i + 1))
                                cached_args+=(--scheme "$cached_scheme")
                                replaced_scheme=true
                                ;;
                            *) cached_args+=("${scss_generate_args[$i]}") ;;
                        esac
                    done
                    if [[ "$replaced_path" == "true" && "$replaced_scheme" == "true" ]]; then
                        scss_generate_args=("${cached_args[@]}")
                    fi
                fi
            fi
        fi

        for i in "${!scss_generate_args[@]}"; do
            if [[ "${scss_generate_args[$i]}" == "--mode" && $((i + 1)) -lt ${#scss_generate_args[@]} ]]; then
                scss_generate_args[$((i + 1))]="dark"
                break
            fi
        done
        _terminal_force_tmp="$GENERATED_DIR/terminal.json.force.${_tmp_tag}"

        scss_cmd=("$SCRIPT_DIR/../native-dispatch" theme "${scss_generate_args[@]}")
        scss_cmd+=(--terminal-output "$_terminal_force_tmp")

        if "${scss_cmd[@]}" > "$_scss_tmp" 2>>"$_theme_perf_stderr" && [[ -s "$_scss_tmp" && -s "$_terminal_force_tmp" ]]; then
            publish_if_changed "$_scss_tmp" "$GENERATED_DIR/material_colors.scss" || rm -f "$_scss_tmp"
            # Keep terminal outputs aligned with forced-dark generation path when enabled.
            publish_if_changed "$_terminal_force_tmp" "$_terminal_out" || rm -f "$_terminal_force_tmp"
        else
            echo "[switchwall] Warning: material_colors.scss generation failed, keeping previous SCSS" >&2
            rm -f "$_scss_tmp"
            rm -f "$_terminal_force_tmp"
        fi
        theme_perf_stage switchwall forced_dark_terminal "$_theme_perf_dark"
        fi
    else
        rm -f "$_scss_tmp"
    fi

    # Generate Vesktop theme if enabled (only when app theming is on)
    if [ "$enable_apps_shell" != "false" ]; then
        if [[ "$cfg_enable_vesktop" != "false" ]]; then
            "$SCRIPT_DIR/system24_palette.sh"
        fi
    fi

    # Note: applycolor.sh is NOT invoked here.  The shell's MaterialThemeLoader
    # watches colors.json and runs applycolor.sh exactly once when the file
    # changes (see services/MaterialThemeLoader.qml — delayedExternalApply).
    # Running it here on top caused 2x app theming per regen and races between
    # the parallel module workers.  CLI standalone use (shell not running) can
    # invoke applycolor.sh manually if app theming is desired.
    # Pass screen width, height, and wallpaper path to post_process (only when app theming is on).
    # post_process is a no-op hook by default; avoid spawning compositor/xrandr queries unless overridden.
    if [ "$enable_apps_shell" != "false" ]; then
        max_width_desired=""
        max_height_desired=""
        post_process "$max_width_desired" "$max_height_desired" "$imgpath"
    fi
    # THEME-PERF-09: complete-publication signal for the running QML shell.
    # colors.json intentionally appears earlier so Alis itself recolors at
    # once; external modules must wait until *all* auxiliary outputs, forced
    # dark terminals, Vesktop and post-process have finished publishing.
    # Write a unique token atomically in the same generated directory. This is
    # advisory: a failed marker write leaves the existing 600ms fallback intact.
    if [[ "$theme_generation_succeeded" == "true" ]]; then
        local _ready_dir="$GENERATED_DIR" _ready_tmp=""
        _ready_tmp="$(mktemp "$_ready_dir/.theme-generation-ready.XXXXXXXX" 2>/dev/null)" || _ready_tmp=""
        if [[ -n "$_ready_tmp" ]]; then
            if printf '%s-%s\n' "$(date +%s%N)" "$BASHPID" > "$_ready_tmp"; then
                mv -f -- "$_ready_tmp" "$_ready_dir/theme-generation-ready.txt" \
                    || rm -f -- "$_ready_tmp"
            else
                rm -f -- "$_ready_tmp"
            fi
        fi
        theme_perf_stage switchwall generation_ready "$_theme_perf_total"
    fi
    theme_perf_stage switchwall total "$_theme_perf_total"
    if [[ "$theme_generation_succeeded" != "true" ]]; then
        return 1
    fi
    if [[ "$mode_flag" == "dark" || "$mode_flag" == "light" ]]; then
        _niri_force_frame_callbacks
    fi
}

_niri_force_frame_callbacks() {
    [[ -n "${NIRI_SOCKET:-}" ]] || return 0
    command -v niri >/dev/null 2>&1 || return 0
    local ver_out=""
    ver_out="$(niri msg version 2>/dev/null || true)"
    if [[ "$ver_out" =~ Compositor\ version:\ ([0-9]+)\.([0-9]+) ]]; then
        local maj="${BASH_REMATCH[1]}"
        local min="${BASH_REMATCH[2]}"
        if (( 10#$maj > 26 || (10#$maj == 26 && 10#$min >= 12) )); then
            niri msg action force-send-frame-callbacks >/dev/null 2>&1 || true
        fi
    fi
}

main() {
    imgpath=""
    mode_flag=""
    type_flag=""
    color_flag=""
    color=""
    noswitch_flag=""
    skip_config_write=""
    skip_accent_write=""
    grade_explicit="0"
    grade_disabled="0"
    grade_brightness="0"
    grade_contrast="1"
    grade_saturation="1"
    grade_hue="0"
    grade_vignette="0"
    grade_tint_strength="0"
    grade_tint_color=""

    # Batch-read all config values in one jq (or python3) call (replaces ~20 individual spawns)
    if [[ -f "$SHELL_CONFIG_FILE" ]]; then
        if command -v jq >/dev/null 2>&1; then
            mapfile -t _cfg < <(jq -r '[
                (.appearance.palette.type | tostring),
                (.appearance.palette.accentColor | tostring),
                (.appearance.theme // "auto"),
                (.background.clock.cookie.aiStyling | tostring),
                (.background.thumbnailPath // ""),
                (.appearance.wallpaperTheming.useBackdropForColors // false),
                (.panelFamily // "abyss"),
                (if .background.backdrop.useMainWallpaper == null then true else .background.backdrop.useMainWallpaper end),
                (.background.backdrop.wallpaperPath // ""),
                (if .appearance.wallpaperTheming.enableAppsAndShell == null then true else .appearance.wallpaperTheming.enableAppsAndShell end),
                (if .appearance.wallpaperTheming.enableTerminal == null then true else .appearance.wallpaperTheming.enableTerminal end),
                (.appearance.wallpaperTheming.terminalColorAdjustments.saturation // 0.65),
                (.appearance.wallpaperTheming.terminalColorAdjustments.brightness // 0.60),
                (.appearance.wallpaperTheming.terminalColorAdjustments.harmony // .appearance.wallpaperTheming.terminalGenerationProps.harmony // 0.40),
                (.appearance.wallpaperTheming.terminalColorAdjustments.backgroundBrightness // 0.50),
                (.appearance.wallpaperTheming.colorStrength // 1.0),
                (.appearance.wallpaperTheming.terminalGenerationProps.harmonizeThreshold // 100),
                (.appearance.wallpaperTheming.terminalGenerationProps.termFgBoost // 0.35),
                (.appearance.softenColors | tostring),
                (.appearance.wallpaperTheming.terminalGenerationProps.forceDarkMode // false),
                (if .appearance.wallpaperTheming.enableVesktop == null then true else .appearance.wallpaperTheming.enableVesktop end),
                (.background.hideUpscaleNotification // false),
                (if .appearance.customTheme.darkmode == null then true else .appearance.customTheme.darkmode end),
                (.appearance.wallpaperTheming.autoDarkLightMode // false),
                (.appearance.colorInvert // false),
                (if .background.grading.brightness == null then 0 else .background.grading.brightness end),
                (if .background.grading.contrast == null then 1 else .background.grading.contrast end),
                (if .background.grading.saturation == null then 1 else .background.grading.saturation end),
                (if .background.grading.hue == null then 0 else .background.grading.hue end),
                (if .background.grading.vignette == null then 0 else .background.grading.vignette end),
                (if .background.perWallpaperOverrides.enable == null then true else .background.perWallpaperOverrides.enable end),
                (.background.wallpaperPath // ""),
                (.background.backdrop.enable // false),
                (.background.backdrop.hideWallpaper // false)
            ] | .[]' "$SHELL_CONFIG_FILE" 2>/dev/null)
        elif command -v python3 >/dev/null 2>&1; then
            mapfile -t _cfg < <(python3 - "$SHELL_CONFIG_FILE" <<'PY' 2>/dev/null
import json, sys
try:
    with open(sys.argv[1], encoding="utf-8") as fh:
        d = json.load(fh)
except Exception:
    sys.exit(0)
def get(*keys):
    cur = d
    for k in keys:
        if isinstance(cur, dict) and k in cur:
            cur = cur[k]
        else:
            return None
    return cur
def to_str(v):
    if v is None:
        return "null"
    if isinstance(v, bool):
        return "true" if v else "false"
    return str(v)
def jq_or(v, default):
    return default if (v is None or v is False) else v
def null_or(v, default):
    return default if v is None else v
harmony = get("appearance", "wallpaperTheming", "terminalColorAdjustments", "harmony")
if harmony is None or harmony is False:
    harmony = get("appearance", "wallpaperTheming", "terminalGenerationProps", "harmony")
vals = [
    to_str(get("appearance", "palette", "type")),
    to_str(get("appearance", "palette", "accentColor")),
    to_str(jq_or(get("appearance", "theme"), "auto")),
    to_str(get("background", "clock", "cookie", "aiStyling")),
    to_str(jq_or(get("background", "thumbnailPath"), "")),
    to_str(jq_or(get("appearance", "wallpaperTheming", "useBackdropForColors"), False)),
    to_str(jq_or(get("panelFamily"), "abyss")),
    to_str(null_or(get("background", "backdrop", "useMainWallpaper"), True)),
    to_str(jq_or(get("background", "backdrop", "wallpaperPath"), "")),
    to_str(null_or(get("appearance", "wallpaperTheming", "enableAppsAndShell"), True)),
    to_str(null_or(get("appearance", "wallpaperTheming", "enableTerminal"), True)),
    to_str(jq_or(get("appearance", "wallpaperTheming", "terminalColorAdjustments", "saturation"), 0.65)),
    to_str(jq_or(get("appearance", "wallpaperTheming", "terminalColorAdjustments", "brightness"), 0.60)),
    to_str(jq_or(harmony, 0.40)),
    to_str(jq_or(get("appearance", "wallpaperTheming", "terminalColorAdjustments", "backgroundBrightness"), 0.50)),
    to_str(jq_or(get("appearance", "wallpaperTheming", "colorStrength"), 1.0)),
    to_str(jq_or(get("appearance", "wallpaperTheming", "terminalGenerationProps", "harmonizeThreshold"), 100)),
    to_str(jq_or(get("appearance", "wallpaperTheming", "terminalGenerationProps", "termFgBoost"), 0.35)),
    to_str(get("appearance", "softenColors")),
    to_str(jq_or(get("appearance", "wallpaperTheming", "terminalGenerationProps", "forceDarkMode"), False)),
    to_str(null_or(get("appearance", "wallpaperTheming", "enableVesktop"), True)),
    to_str(jq_or(get("background", "hideUpscaleNotification"), False)),
    to_str(null_or(get("appearance", "customTheme", "darkmode"), True)),
    to_str(jq_or(get("appearance", "wallpaperTheming", "autoDarkLightMode"), False)),
    to_str(jq_or(get("appearance", "colorInvert"), False)),
    to_str(null_or(get("background", "grading", "brightness"), 0)),
    to_str(null_or(get("background", "grading", "contrast"), 1)),
    to_str(null_or(get("background", "grading", "saturation"), 1)),
    to_str(null_or(get("background", "grading", "hue"), 0)),
    to_str(null_or(get("background", "grading", "vignette"), 0)),
    to_str(null_or(get("background", "perWallpaperOverrides", "enable"), True)),
    to_str(jq_or(get("background", "wallpaperPath"), "")),
    to_str(jq_or(get("background", "backdrop", "enable"), False)),
    to_str(jq_or(get("background", "backdrop", "hideWallpaper"), False)),
]
for v in vals:
    print(v)
PY
            )
        fi
    fi
    cfg_palette_type="${_cfg[0]:-auto}"
    cfg_accent_color="${_cfg[1]:-}"
    cfg_theme="${_cfg[2]:-auto}"
    cfg_ai_styling="${_cfg[3]:-false}"
    cfg_thumbnail_path="${_cfg[4]:-}"
    cfg_use_backdrop="${_cfg[5]:-false}"
    cfg_panel_family="${_cfg[6]:-abyss}"
    cfg_ii_backdrop_use_main="${_cfg[7]:-true}"
    cfg_ii_backdrop_path="${_cfg[8]:-}"
    cfg_enable_apps_shell="${_cfg[9]:-true}"
    cfg_enable_terminal="${_cfg[10]:-true}"
    cfg_term_saturation="${_cfg[11]:-0.65}"
    cfg_term_brightness="${_cfg[12]:-0.60}"
    cfg_term_harmony="${_cfg[13]:-0.40}"
    cfg_term_bg_brightness="${_cfg[14]:-0.50}"
    cfg_color_strength="${_cfg[15]:-1.0}"
    cfg_harmonize_threshold="${_cfg[16]:-100}"
    cfg_term_fg_boost="${_cfg[17]:-0.35}"
    cfg_soften_colors="${_cfg[18]:-null}"
    cfg_force_dark_terminal="${_cfg[19]:-false}"
    cfg_enable_vesktop="${_cfg[20]:-true}"
    cfg_hide_upscale="${_cfg[21]:-false}"
    cfg_preferred_darkmode="${_cfg[22]:-true}"
    cfg_auto_dark_light="${_cfg[23]:-false}"
    cfg_color_invert="${_cfg[24]:-false}"
    cfg_grade_brightness="${_cfg[25]:-0}"
    cfg_grade_contrast="${_cfg[26]:-1}"
    cfg_grade_saturation="${_cfg[27]:-1}"
    cfg_grade_hue="${_cfg[28]:-0}"
    cfg_grade_vignette="${_cfg[29]:-0}"
    cfg_per_wallpaper_overrides="${_cfg[30]:-true}"
    cfg_wallpaper_path="${_cfg[31]:-}"
    cfg_backdrop_enable="${_cfg[32]:-false}"
    cfg_backdrop_hide_wallpaper="${_cfg[33]:-false}"

    set_accent_color() {
        local color="$1"
        _config_locked_set_string "appearance.palette.accentColor" "$color"
    }

    while [[ $# -gt 0 ]]; do
        case "$1" in
            --mode)
                mode_flag="$2"
                shift 2
                ;;
            --type)
                type_flag="$2"
                shift 2
                ;;
            --color)
                if [[ "$2" =~ ^#?[A-Fa-f0-9]{6}$ ]]; then
                    [[ "$skip_accent_write" != "1" ]] && set_accent_color "$2"
                    color_flag="1"
                    color="$2"
                    shift 2
                elif [[ "$2" == "clear" ]]; then
                    [[ "$skip_accent_write" != "1" ]] && set_accent_color ""
                    shift 2
                else
                    picked_color="$("$SHELL_ROOT/scripts/alis" colorpicker --config "$SHELL_ROOT")" || exit 1
                    set_accent_color "$picked_color"
                    shift
                fi
                ;;
            --image)
                imgpath="$2"
                shift 2
                ;;
            --noswitch)
                noswitch_flag="1"
                skip_config_write="1"
                shift
                ;;
            --skip-config-write)
                skip_config_write="1"
                shift
                ;;
            --skip-accent-write)
                skip_accent_write="1"
                shift
                ;;
            --monitor)
                monitor_name="$2"
                shift 2
                ;;
            --start-workspace)
                start_workspace="$2"
                shift 2
                ;;
            --end-workspace)
                end_workspace="$2"
                shift 2
                ;;
            --no-grade)
                grade_disabled="1"
                shift
                ;;
            --grade-brightness)
                grade_brightness="$2"
                grade_explicit="1"
                shift 2
                ;;
            --grade-brightness=*)
                grade_brightness="${1#*=}"
                grade_explicit="1"
                shift
                ;;
            --grade-contrast)
                grade_contrast="$2"
                grade_explicit="1"
                shift 2
                ;;
            --grade-contrast=*)
                grade_contrast="${1#*=}"
                grade_explicit="1"
                shift
                ;;
            --grade-saturation)
                grade_saturation="$2"
                grade_explicit="1"
                shift 2
                ;;
            --grade-saturation=*)
                grade_saturation="${1#*=}"
                grade_explicit="1"
                shift
                ;;
            --grade-hue)
                grade_hue="$2"
                grade_explicit="1"
                shift 2
                ;;
            --grade-hue=*)
                grade_hue="${1#*=}"
                grade_explicit="1"
                shift
                ;;
            --grade-vignette)
                grade_vignette="$2"
                grade_explicit="1"
                shift 2
                ;;
            --grade-vignette=*)
                grade_vignette="${1#*=}"
                grade_explicit="1"
                shift
                ;;
            --grade-tint-strength)
                grade_tint_strength="$2"
                grade_explicit="1"
                shift 2
                ;;
            --grade-tint-strength=*)
                grade_tint_strength="${1#*=}"
                grade_explicit="1"
                shift
                ;;
            --grade-tint-color)
                grade_tint_color="$2"
                grade_explicit="1"
                shift 2
                ;;
            --grade-tint-color=*)
                grade_tint_color="${1#*=}"
                grade_explicit="1"
                shift
                ;;
            *)
                if [[ -z "$imgpath" ]]; then
                    imgpath="$1"
                fi
                shift
                ;;
        esac
    done

    # If type_flag is not set, get it from config
    if [[ -z "$type_flag" ]]; then
        type_flag="$cfg_palette_type"
    fi

    # If accentColor is set in config, use it for static themes only.
    # For auto themes, colors must come from the wallpaper — a stale accentColor
    # from a previous static-theme variant would override wallpaper extraction.
    if [[ -z "$color_flag" ]]; then
        if [[ "$cfg_theme" != "auto" ]]; then
            if [[ "$cfg_accent_color" =~ ^#?[A-Fa-f0-9]{6}$ ]]; then
                color_flag="1"
                color="$cfg_accent_color"
            fi
        fi
    fi

    # Validate type_flag (allow 'auto' as well)
    allowed_types=(scheme-content scheme-expressive scheme-gradient scheme-fidelity scheme-fruit-salad scheme-monochrome scheme-neutral scheme-rainbow scheme-tonal-spot scheme-vibrant auto)
    valid_type=0
    for t in "${allowed_types[@]}"; do
        if [[ "$type_flag" == "$t" ]]; then
            valid_type=1
            break
        fi
    done
    if [[ $valid_type -eq 0 ]]; then
        echo "[switchwall.sh] Warning: Invalid type '$type_flag', defaulting to 'auto'" >&2
        type_flag="auto"
    fi

    # Only prompt for wallpaper if not using --color and not using --noswitch and no imgpath set
    if [[ -z "$imgpath" && -z "$color_flag" && -z "$noswitch_flag" ]]; then
        cd "$(xdg-user-dir PICTURES)/Wallpapers/showcase" 2>/dev/null || cd "$(xdg-user-dir PICTURES)/Wallpapers" 2>/dev/null || cd "$(xdg-user-dir PICTURES)" || return 1
        local _dialog_rc=2
        local _raw_dialog=""
        if [[ -x "$SCRIPT_DIR/../native-dispatch" ]]; then
            _raw_dialog="$("$SCRIPT_DIR/../native-dispatch" file-dialog --title 'Choose wallpaper' --current-folder "$PWD" 2>/dev/null)"
            _dialog_rc=$?
            imgpath="${_raw_dialog%%$'\n'*}"
        fi
        # Exit code 1 from file-dialog means the user explicitly cancelled; only fall back on portal/tool error.
        if [[ -z "$imgpath" && $_dialog_rc -ne 0 && $_dialog_rc -ne 1 ]]; then
            if command -v zenity >/dev/null 2>&1; then
                imgpath="$(zenity --file-selection --title='Choose wallpaper' 2>/dev/null || true)"
            elif command -v kdialog >/dev/null 2>&1; then
                imgpath="$(kdialog --getopenfilename . --title 'Choose wallpaper' 2>/dev/null || true)"
            fi
        fi
    fi

    # --noswitch should regenerate from the current effective theming source.
    # If no explicit image was passed, force resolution now so monitor/backdrop
    # wallpaper settings are honored.
    if [[ -z "$imgpath" && -n "$noswitch_flag" && -z "$color_flag" ]]; then
        imgpath="$(resolve_effective_theming_wallpaper)"
    fi

    # type_flag "auto" is passed directly to generate_colors_material.py which
    # auto-detects the scheme from the already-loaded resized image. This avoids
    # a separate Python+cv2 process (~600ms on high-res images).

    switch "$imgpath" "$mode_flag" "$type_flag" "$color_flag" "$color" "$skip_config_write" "$noswitch_flag"
}

main "$@"
