#!/usr/bin/env bash
# Launch the configured terminal emulator
# Reads from Alis config (including Flatpak / .desktop identities), falls back to kitty

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/lib/config-path.sh
source "$SCRIPT_DIR/lib/config-path.sh"

CONFIG_FILE="$(alis_config_file)"
HELPER_PY="$SCRIPT_DIR/default_apps_helper.py"

TARGET_CWD=""
if [[ "${1:-}" == "--cwd" && -n "${2:-}" ]]; then
    TARGET_CWD="$2"
    shift 2
elif [[ "${1:-}" == --cwd=* ]]; then
    TARGET_CWD="${1#--cwd=}"
    shift
fi

_systemd_cwd_args=()
if [[ -n "$TARGET_CWD" && -d "$TARGET_CWD" ]]; then
    cd "$TARGET_CWD" || true
    _systemd_cwd_args=(--working-directory="$TARGET_CWD")
fi

FINAL_ARGV=()
_inject_terminal_cwd() {
    FINAL_ARGV=("$@")
    [[ -n "$TARGET_CWD" && -d "$TARGET_CWD" && $# -gt 0 ]] || return 0

    local arg=""
    for arg in "$@"; do
        case "$arg" in
            --working-directory|--working-directory=*|--workdir|--workdir=*|--working-dir|--working-dir=*|--directory|--directory=*|--cwd|--cwd=*)
                return 0
                ;;
        esac
    done

    local bin_base="${1##*/}"
    if [[ "$bin_base" == "flatpak" && "${2:-}" == "run" ]]; then
        FINAL_ARGV=("$1" "$2" "--cwd=$TARGET_CWD" "${@:3}")
        return 0
    fi

    case "$bin_base" in
        kitty|foot|footclient|alacritty|ghostty|gnome-terminal|ptyxis|tilix|terminator|xfce4-terminal)
            FINAL_ARGV=("$1" "--working-directory=$TARGET_CWD" "${@:2}")
            ;;
        konsole)
            FINAL_ARGV=("$1" "--workdir" "$TARGET_CWD" "${@:2}")
            ;;
        rio)
            FINAL_ARGV=("$1" "--working-dir" "$TARGET_CWD" "${@:2}")
            ;;
        wezterm)
            if [[ "${2:-}" == "start" ]]; then
                FINAL_ARGV=("$1" "start" "--cwd" "$TARGET_CWD" "${@:3}")
            else
                FINAL_ARGV=("$1" "start" "--cwd" "$TARGET_CWD" "${@:2}")
            fi
            ;;
    esac
}

_exec_terminal() {
    _inject_terminal_cwd "$@"
    if [[ "${ALIS_LAUNCH_DRY_RUN:-0}" == "1" ]]; then
        python3 -c 'import json, sys; print(json.dumps({"ok": True, "argv": sys.argv[1:]}))' "${FINAL_ARGV[@]}"
        exit 0
    fi
    # Already escaped into a detached transient scope (e.g. via alis-files scoped_detached_command):
    # never nest systemd-run --user --scope on the same PID (systemd 263 fails with "Unit run-p... already loaded").
    if grep -qE '\.scope$' /proc/self/cgroup 2>/dev/null && ! grep -q 'alis\.service' /proc/self/cgroup 2>/dev/null; then
        exec "${FINAL_ARGV[@]}"
    fi
    if command -v systemd-run &>/dev/null && [[ -S "${XDG_RUNTIME_DIR:-}/systemd/private" ]]; then
        local unit="alis-terminal-$$-${RANDOM}.scope"
        exec systemd-run --user --scope --quiet --collect --unit="$unit" "${_systemd_cwd_args[@]}" --property="Description=Alis Terminal" -- "${FINAL_ARGV[@]}"
    fi
    exec "${FINAL_ARGV[@]}"
}

if [[ -f "$HELPER_PY" ]] && command -v python3 &>/dev/null; then
    RESOLVED_JSON="$(python3 "$HELPER_PY" resolve-launch terminal "$CONFIG_FILE" -- "$@" 2>/dev/null || true)"
    if [[ -n "$RESOLVED_JSON" ]]; then
        mapfile -t RESOLVED_ARGV < <(python3 -c '
import json, sys
data = json.loads(sys.argv[1])
if data.get("ok") and data.get("argv"):
    for item in data["argv"]:
        print(item)
' "$RESOLVED_JSON" 2>/dev/null || true)
        if [[ ${#RESOLVED_ARGV[@]} -gt 0 ]]; then
            _exec_terminal "${RESOLVED_ARGV[@]}"
        fi
    fi
fi

if [[ -f "$CONFIG_FILE" ]]; then
    TERMINAL=$(grep -o '"terminal"[[:space:]]*:[[:space:]]*"[^"]*"' "$CONFIG_FILE" \
        | head -1 \
        | sed 's/.*"terminal"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/')
fi

TERMINAL="${TERMINAL:-kitty}"

if command -v "$TERMINAL" &>/dev/null; then
    _exec_terminal "$TERMINAL" "$@"
fi

# Fallback chain: project default first, then popular alternatives
for fallback in kitty foot ghostty alacritty wezterm konsole xterm; do
    if command -v "$fallback" &>/dev/null; then
        _exec_terminal "$fallback" "$@"
    fi
done

echo "No terminal emulator found" >&2
exit 1
