#!/usr/bin/env bash
set -u

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT_PATH="$SCRIPT_DIR/$(basename -- "${BASH_SOURCE[0]}")"
XDG_CFG="${XDG_CONFIG_HOME:-$HOME/.config}"
PACMAN_CACHE_DIR="${ALIS_PACMAN_CACHE_DIR:-/var/cache/pacman/pkg}"
PACMAN_DB_LOCK="${ALIS_PACMAN_DB_LOCK:-/var/lib/pacman/db.lck}"

expand_path() {
    local p="$1"
    p="${p#\"}"
    p="${p%\"}"
    p="${p#\'}"
    p="${p%\'}"
    p="${p/#\~/$HOME}"
    p="${p//\$HOME/$HOME}"
    p="${p//\$\{HOME\}/$HOME}"
    p="${p//\$XDG_CONFIG_HOME/$XDG_CFG}"
    p="${p//\$\{XDG_CONFIG_HOME\}/$XDG_CFG}"
    printf '%s' "$p"
}

resolve_fastfetch_config() {
    local cand=""
    for cand in "${ALIS_FASTFETCH_CONFIG:-}" "${FASTFETCH_CONFIG:-}"; do
        if [[ -n "$cand" ]]; then
            cand="$(expand_path "$cand")"
            if [[ -f "$cand" ]]; then
                printf '%s\n' "$cand"
                return 0
            fi
        fi
    done

    local rc_files=(
        "${ZDOTDIR:-$HOME}/.zshrc"
        "$HOME/.zshrc"
        "$HOME/.bashrc"
        "$XDG_CFG/fish/config.fish"
        "$XDG_CFG/fish/functions/fastfetch.fish"
        "$XDG_CFG/fish/functions/fish_greeting.fish"
    )
    if command -v python3 >/dev/null 2>&1; then
        local from_rc=""
        from_rc="$(python3 - "$HOME" "$XDG_CFG" "${rc_files[@]}" <<'PY' 2>/dev/null || true
import os, re, sys
home, xdg = sys.argv[1], sys.argv[2]
for path in sys.argv[3:]:
    if not os.path.isfile(path):
        continue
    try:
        text = open(path, "r", encoding="utf-8", errors="replace").read()
    except OSError:
        continue
    for line in text.splitlines():
        s = line.strip()
        if not s or s.startswith("#"):
            continue
        if "fastfetch" not in s:
            continue
        m = re.search(r"fastfetch[^\n#;]*(?:--config=|--config\s+|-c\s+)(\"[^\"]+\"|'[^']+'|\S+)", s)
        if not m:
            continue
        cand = m.group(1).strip("\"'")
        cand = cand.replace("${HOME}", home).replace("$HOME", home)
        cand = cand.replace("${XDG_CONFIG_HOME}", xdg).replace("$XDG_CONFIG_HOME", xdg)
        if cand.startswith("~/"):
            cand = os.path.join(home, cand[2:])
        cand = os.path.abspath(cand)
        if os.path.isfile(cand):
            print(cand)
            sys.exit(0)
PY
)"
        if [[ -n "$from_rc" && -f "$from_rc" ]]; then
            printf '%s\n' "$from_rc"
            return 0
        fi
    fi

    for cand in \
        "$XDG_CFG/fastfetch/config/config.json" \
        "$XDG_CFG/fastfetch/config/config.jsonc" \
        "$XDG_CFG/fastfetch/config.jsonc" \
        "$XDG_CFG/fastfetch/config.json"; do
        if [[ -f "$cand" ]]; then
            printf '%s\n' "$cand"
            return 0
        fi
    done

    return 0
}

bin_available() {
    local token="${1:-}"
    [[ -n "$token" ]] || return 1
    token="$(expand_path "$token")"
    if [[ "$token" == */* ]]; then
        [[ -x "$token" ]]
    else
        command -v "$token" >/dev/null 2>&1
    fi
}

resolve_terminal_bin() {
    local configured="${1:-}"
    configured="${configured#"${configured%%[![:space:]]*}"}"
    configured="${configured%"${configured##*[![:space:]]}"}"
    local first_tok="${configured%% *}"
    if bin_available "$first_tok"; then
        if [[ "$first_tok" == */* ]]; then
            printf '%s\n' "$(expand_path "$first_tok")"
        else
            command -v "$first_tok"
        fi
        return 0
    fi
    local fallback=""
    for fallback in kitty foot ghostty alacritty wezterm konsole gnome-terminal xdg-terminal-exec; do
        if command -v "$fallback" >/dev/null 2>&1; then
            command -v "$fallback"
            return 0
        fi
    done
    return 1
}

resolve_clean_tool() {
    if command -v paccache >/dev/null 2>&1; then
        printf 'paccache\n'
    elif command -v paru >/dev/null 2>&1; then
        printf 'paru\n'
    elif command -v yay >/dev/null 2>&1; then
        printf 'yay\n'
    elif command -v pacman >/dev/null 2>&1; then
        printf 'pacman\n'
    elif command -v dnf >/dev/null 2>&1; then
        printf 'dnf\n'
    elif command -v apt-get >/dev/null 2>&1; then
        printf 'apt\n'
    else
        printf 'none\n'
    fi
}

_configured_update_inner_cmd() {
    local raw="${1:-}"
    [[ -n "${raw// }" ]] || return 1
    local trimmed="${raw#"${raw%%[![:space:]]*}"}"
    local head="${trimmed%% *}"
    local inner=""
    case "$(basename -- "$head")" in
        kitty|foot|ghostty|alacritty|wezterm|konsole|gnome-terminal|xdg-terminal-exec)
            if [[ "$trimmed" == *" -e "* ]]; then
                inner="${trimmed#* -e }"
            elif [[ "$trimmed" == *" -- "* ]]; then
                inner="${trimmed#* -- }"
            else
                inner="$trimmed"
            fi
            ;;
        *)
            inner="$trimmed"
            ;;
    esac
    inner="${inner#"${inner%%[![:space:]]*}"}"
    local inner_bin="${inner%% *}"
    bin_available "$inner_bin" || return 1
    printf '%s\n' "$inner"
}

resolve_update_plan() {
    local configured="${1:-}"
    local inner=""
    if inner="$(_configured_update_inner_cmd "$configured")"; then
        printf 'configured:%s\n' "$inner"
        return 0
    fi
    if command -v paru >/dev/null 2>&1; then
        printf 'paru\n'
    elif command -v yay >/dev/null 2>&1; then
        printf 'yay\n'
    elif command -v pacman >/dev/null 2>&1; then
        printf 'pacman\n'
    elif command -v dnf >/dev/null 2>&1; then
        printf 'dnf\n'
    elif command -v apt-get >/dev/null 2>&1; then
        printf 'apt\n'
    else
        printf 'none\n'
    fi
}

terminal_launch_argv() {
    local term_bin="$1"
    shift
    local base
    base="$(basename -- "$term_bin")"
    case "$base" in
        wezterm)
            printf '%s\n' "$term_bin" "start" "--" "$@"
            ;;
        foot|gnome-terminal)
            printf '%s\n' "$term_bin" "--" "$@"
            ;;
        xdg-terminal-exec)
            printf '%s\n' "$term_bin" "$@"
            ;;
        *)
            printf '%s\n' "$term_bin" "-e" "$@"
            ;;
    esac
}

pause_prompt() {
    printf '\n'
    read -rp "Press Enter to close..." _ || true
}

exec_system_info() {
    local cfg=""
    cfg="$(resolve_fastfetch_config)"
    if command -v fastfetch >/dev/null 2>&1; then
        if [[ -n "$cfg" && -f "$cfg" ]]; then
            fastfetch -c "$cfg"
        else
            fastfetch
        fi
    elif command -v neofetch >/dev/null 2>&1; then
        neofetch
    else
        uname -a
    fi
    pause_prompt
}

print_pacman_cache_size() {
    if [[ -d "$PACMAN_CACHE_DIR" ]]; then
        du -sh "$PACMAN_CACHE_DIR" 2>/dev/null | awk '{print "Pacman cache: " $1}'
    fi
}

count_stale_pacman_downloads() {
    local dir_count=0
    local part_count=0
    if [[ -d "$PACMAN_CACHE_DIR" && "$PACMAN_CACHE_DIR" != "/" ]]; then
        dir_count="$(find "$PACMAN_CACHE_DIR" -mindepth 1 -maxdepth 1 -type d -name 'download-*' 2>/dev/null | wc -l | tr -d '[:space:]')"
        part_count="$(find "$PACMAN_CACHE_DIR" -mindepth 1 -maxdepth 1 -type f -name '*.part' 2>/dev/null | wc -l | tr -d '[:space:]')"
    fi
    printf '%s %s\n' "${dir_count:-0}" "${part_count:-0}"
}

clean_stale_pacman_downloads() {
    local dir_count=0
    local part_count=0
    read -r dir_count part_count <<< "$(count_stale_pacman_downloads)"
    local total=$((dir_count + part_count))
    if [[ "$total" -eq 0 ]]; then
        return 0
    fi
    if [[ -e "$PACMAN_DB_LOCK" ]]; then
        printf 'Pacman database lock (%s) is active; skipping cleanup of %s incomplete download entries.\n' "$PACMAN_DB_LOCK" "$total"
        return 0
    fi

    printf 'Found %s incomplete pacman download entries (%s download-* dirs, %s *.part files) in %s.\n' \
        "$total" "$dir_count" "$part_count" "$PACMAN_CACHE_DIR"
    printf "Leftover entries from interrupted downloads cause 'Error reading fd' / 'Truncated input file' errors during cache cleaning.\n"
    printf ':: Remove these %s stale incomplete download entries before cleaning cache? [Y/n] ' "$total"
    local reply=""
    if ! read -r reply; then
        printf '\nSkipping incomplete download cleanup (non-interactive input).\n'
        return 0
    fi
    if [[ -z "$reply" || "$reply" =~ ^[Yy]([Ee][Ss])?$ ]]; then
        if [[ -d "$PACMAN_CACHE_DIR" && "$PACMAN_CACHE_DIR" != "/" ]]; then
            if [[ -w "$PACMAN_CACHE_DIR" ]]; then
                find "$PACMAN_CACHE_DIR" -mindepth 1 -maxdepth 1 \( -type d -name 'download-*' -o -type f -name '*.part' \) -exec rm -rf -- {} + || true
            else
                sudo find "$PACMAN_CACHE_DIR" -mindepth 1 -maxdepth 1 \( -type d -name 'download-*' -o -type f -name '*.part' \) -exec rm -rf -- {} + || true
            fi
        fi
        local after_dirs=0
        local after_parts=0
        read -r after_dirs after_parts <<< "$(count_stale_pacman_downloads)"
        local after_total=$((after_dirs + after_parts))
        local removed=$((total - after_total))
        if [[ "$removed" -gt 0 ]]; then
            printf 'Removed %s incomplete download entries.\n' "$removed"
        fi
        if [[ "$after_total" -gt 0 ]]; then
            printf 'Warning: %s incomplete download entries still remain.\n' "$after_total" >&2
        fi
    fi
}

exec_clean_packages() {
    local tool=""
    tool="$(resolve_clean_tool)"
    print_pacman_cache_size
    case "$tool" in
        paccache|paru|yay|pacman)
            clean_stale_pacman_downloads
            ;;
    esac
    case "$tool" in
        paccache)
            printf 'Cleaning old package versions via paccache (-rk2) and uninstalled cache (-ruk0)...\n'
            sudo paccache -rk2 || true
            sudo paccache -ruk0 || true
            if command -v paru >/dev/null 2>&1; then
                paru -Sc --aur || true
            elif command -v yay >/dev/null 2>&1; then
                yay -Sc --aur || true
            fi
            ;;
        paru)
            printf 'Cleaning package cache via paru -Sc...\n'
            paru -Sc || true
            ;;
        yay)
            printf 'Cleaning package cache via yay -Sc...\n'
            yay -Sc || true
            ;;
        pacman)
            printf 'Cleaning package cache via sudo pacman -Sc...\n'
            sudo pacman -Sc || true
            ;;
        dnf)
            sudo dnf clean packages || true
            ;;
        apt)
            sudo apt-get clean || true
            ;;
        *)
            printf 'No supported package cache cleaner found.\n' >&2
            pause_prompt
            return 1
            ;;
    esac
    print_pacman_cache_size
    if command -v pacman >/dev/null 2>&1; then
        local orphans=""
        orphans="$(pacman -Qtdq 2>/dev/null || true)"
        if [[ -n "$orphans" ]]; then
            local orphan_count
            orphan_count="$(printf '%s\n' "$orphans" | wc -l)"
            printf '\nOrphan packages detected (%s). Review manually with:\n  pacman -Qtdq\n' "$orphan_count"
        else
            printf '\nNo orphan packages detected.\n'
        fi
    fi
    pause_prompt
}

exec_check_updates() {
    local plan=""
    plan="$(resolve_update_plan "${1:-}")"
    case "$plan" in
        configured:*)
            local cmd="${plan#configured:}"
            bash -lc "$cmd" || true
            ;;
        paru)
            paru -Syu || true
            ;;
        yay)
            yay -Syu || true
            ;;
        pacman)
            sudo pacman -Syu || true
            ;;
        dnf)
            sudo dnf upgrade || true
            ;;
        apt)
            sudo apt-get update && sudo apt-get upgrade || true
            ;;
        *)
            printf 'No supported system updater found.\n' >&2
            ;;
    esac
    pause_prompt
}

cmd="${1:-}"
case "$cmd" in
    --resolve-fastfetch-config)
        resolve_fastfetch_config
        ;;
    --plan)
        action="${2:-system-info}"
        cfg_term="${3:-}"
        cfg_upd="${4:-}"
        term_bin="$(resolve_terminal_bin "$cfg_term" || true)"
        mapfile -t term_argv < <(if [[ -n "$term_bin" ]]; then terminal_launch_argv "$term_bin" "/usr/bin/bash" "$SCRIPT_PATH" "--exec" "$action" "$cfg_upd"; fi)
        printf 'ACTION=%s\n' "$action"
        printf 'TERMINAL=%s\n' "$term_bin"
        printf 'TERMINAL_ARGV=%s\n' "${term_argv[*]:-}"
        printf 'FASTFETCH_CONFIG=%s\n' "$(resolve_fastfetch_config)"
        printf 'CLEAN_TOOL=%s\n' "$(resolve_clean_tool)"
        printf 'UPDATE_TOOL=%s\n' "$(resolve_update_plan "$cfg_upd")"
        read -r stale_dirs stale_parts <<< "$(count_stale_pacman_downloads)"
        printf 'STALE_PACMAN_DOWNLOADS=%s\n' "$((stale_dirs + stale_parts))"
        ;;
    --exec)
        action="${2:-}"
        cfg_upd="${3:-}"
        case "$action" in
            system-info) exec_system_info ;;
            clean-packages) exec_clean_packages ;;
            check-updates) exec_check_updates "$cfg_upd" ;;
            *)
                printf 'Unknown action: %s\n' "$action" >&2
                exit 2
                ;;
        esac
        ;;
    system-info|clean-packages|check-updates)
        cfg_term="${2:-}"
        cfg_upd="${3:-}"
        term_bin="$(resolve_terminal_bin "$cfg_term" || true)"
        if [[ -z "$term_bin" ]]; then
            printf 'No supported terminal emulator found.\n' >&2
            exit 1
        fi
        mapfile -t term_argv < <(terminal_launch_argv "$term_bin" "/usr/bin/bash" "$SCRIPT_PATH" "--exec" "$cmd" "$cfg_upd")
        exec "${term_argv[@]}"
        ;;
    *)
        printf 'Usage: %s [--resolve-fastfetch-config | --plan <action> [term] [update] | <system-info|clean-packages|check-updates> [term] [update]]\n' "$0" >&2
        exit 2
        ;;
esac
