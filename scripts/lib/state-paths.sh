#!/usr/bin/env bash

# Shared Alis Framework XDG state path resolver.
# Intended to be sourced by scripts across Alis, Companion, and Integrations.
# Do not alter caller shell options (set -e / pipefail) here.

alis_xdg_config_home() {
    local raw="${XDG_CONFIG_HOME:-}"
    raw="${raw%/}"
    if [[ -n "$raw" ]]; then
        printf '%s\n' "$raw"
    else
        printf '%s\n' "${HOME:-/tmp}/.config"
    fi
}

alis_xdg_data_home() {
    local raw="${XDG_DATA_HOME:-}"
    raw="${raw%/}"
    if [[ -n "$raw" ]]; then
        printf '%s\n' "$raw"
    else
        printf '%s\n' "${HOME:-/tmp}/.local/share"
    fi
}

alis_xdg_cache_home() {
    local raw="${XDG_CACHE_HOME:-}"
    raw="${raw%/}"
    if [[ -n "$raw" ]]; then
        printf '%s\n' "$raw"
    else
        printf '%s\n' "${HOME:-/tmp}/.cache"
    fi
}

alis_xdg_state_home() {
    local raw="${XDG_STATE_HOME:-}"
    raw="${raw%/}"
    if [[ -n "$raw" ]]; then
        printf '%s\n' "$raw"
    else
        printf '%s\n' "${HOME:-/tmp}/.local/state"
    fi
}

alis_framework_data_root() {
    printf '%s/alis-framework\n' "$(alis_xdg_data_home)"
}

alis_data_dir() {
    printf '%s/alis\n' "$(alis_framework_data_root)"
}

alis_resolve_data_dir() {
    local canonical legacy
    canonical="$(alis_data_dir)"
    legacy="$(alis_xdg_data_home)/alis"
    if [[ -d "$canonical" ]]; then
        printf '%s\n' "$canonical"
    elif [[ -d "$legacy" ]]; then
        printf '%s\n' "$legacy"
    else
        printf '%s\n' "$canonical"
    fi
}

alis_companion_data_dir() {
    local canonical legacy
    canonical="$(alis_framework_data_root)/alis-companion"
    legacy="$(alis_xdg_data_home)/alis-companion"
    if [[ -d "$canonical/current" || -L "$canonical/current" ]] || { [[ -d "$canonical" ]] && [[ ! -d "$legacy" ]]; }; then
        printf '%s\n' "$canonical"
    elif [[ -d "$legacy" ]]; then
        printf '%s\n' "$legacy"
    else
        printf '%s\n' "$canonical"
    fi
}

alis_integration_data_dir() {
    local canonical legacy
    canonical="$(alis_framework_data_root)/alis-intergration"
    legacy="$(alis_xdg_data_home)/alis-intergration"
    if [[ -d "$canonical/current" || -L "$canonical/current" ]] || { [[ -d "$canonical" ]] && [[ ! -d "$legacy" ]]; }; then
        printf '%s\n' "$canonical"
    elif [[ -d "$legacy" ]]; then
        printf '%s\n' "$legacy"
    else
        printf '%s\n' "$canonical"
    fi
}

alis_framework_cache_root() {
    printf '%s/alis-framework\n' "$(alis_xdg_cache_home)"
}

alis_cache_dir() {
    printf '%s/alis\n' "$(alis_framework_cache_root)"
}

alis_companion_cache_dir() {
    printf '%s/alis-companion\n' "$(alis_framework_cache_root)"
}

alis_integration_cache_dir() {
    printf '%s/alis-intergration\n' "$(alis_framework_cache_root)"
}

alis_framework_state_root() {
    printf '%s/alis-framework\n' "$(alis_xdg_state_home)"
}

alis_state_dir() {
    printf '%s/alis\n' "$(alis_framework_state_root)"
}

alis_venv_dir() {
    local canonical legacy
    canonical="$(alis_state_dir)/.venv"
    legacy="$(alis_xdg_state_home)/quickshell/.venv"
    if [[ -n "${ALIS_VENV:-}" && -d "${ALIS_VENV}" ]]; then
        printf '%s\n' "${ALIS_VENV%/}"
    elif [[ -n "${ILLOGICAL_IMPULSE_VIRTUAL_ENV:-}" && -d "${ILLOGICAL_IMPULSE_VIRTUAL_ENV}" ]]; then
        printf '%s\n' "${ILLOGICAL_IMPULSE_VIRTUAL_ENV%/}"
    elif [[ -d "$canonical" ]]; then
        printf '%s\n' "$canonical"
    elif [[ -d "$legacy" ]]; then
        printf '%s\n' "$legacy"
    else
        printf '%s\n' "$canonical"
    fi
}

alis_resolve_venv_python() {
    local venv
    venv="$(alis_venv_dir)"
    if [[ -x "${venv}/bin/python3" ]]; then
        printf '%s\n' "${venv}/bin/python3"
    elif [[ -x "${venv}/bin/python" ]]; then
        printf '%s\n' "${venv}/bin/python"
    else
        printf 'python3\n'
    fi
}

alis_nexus_history_dir() {
    printf '%s/history\n' "$(alis_nexus_state_dir)"
}

alis_generated_dir() {
    printf '%s/generated\n' "$(alis_state_dir)"
}

alis_clipboard_state_dir() {
    printf '%s/clipboard\n' "$(alis_state_dir)"
}

alis_companion_state_dir() {
    if [[ -n "${ALIS_COMPANION_STATE_DIR:-}" ]]; then
        printf '%s\n' "${ALIS_COMPANION_STATE_DIR%/}"
        return
    fi
    printf '%s/alis-companion\n' "$(alis_framework_state_root)"
}

alis_integration_state_dir() {
    printf '%s/alis-intergration\n' "$(alis_framework_state_root)"
}

alis_nexus_state_dir() {
    printf '%s/nexus\n' "$(alis_integration_state_dir)"
}

alis_planner_state_dir() {
    printf '%s/planner\n' "$(alis_integration_state_dir)"
}

alis_local_music_state_dir() {
    printf '%s/local_music\n' "$(alis_integration_state_dir)"
}

alis_legacy_quickshell_user_dir() {
    printf '%s/quickshell/user\n' "$(alis_xdg_state_home)"
}

alis_legacy_generated_dir() {
    printf '%s/generated\n' "$(alis_legacy_quickshell_user_dir)"
}

# Resolve a state file preferring canonical new_path and falling back to
# legacy_path when the canonical file does not exist yet.
alis_resolve_state_file() {
    local new_path="$1"
    local legacy_path="$2"
    if [[ -e "$new_path" || -L "$new_path" ]]; then
        printf '%s\n' "$new_path"
    elif [[ -e "$legacy_path" ]]; then
        printf '%s\n' "$legacy_path"
    else
        printf '%s\n' "$new_path"
    fi
}

# Resolve the active generated directory for readers/writers:
# canonical alis-framework/alis/generated unless only legacy quickshell/user/generated
# already contains generated artifacts before migration.
alis_resolve_generated_dir() {
    local canonical legacy
    canonical="$(alis_generated_dir)"
    legacy="$(alis_legacy_generated_dir)"
    if [[ -d "$canonical" ]] && {
        [[ -f "$canonical/colors.json" ]] \
            || [[ -f "$canonical/palette.json" ]] \
            || [[ -f "$canonical/app-palette.json" ]] \
            || [[ -f "$canonical/material_colors.scss" ]]
    }; then
        printf '%s\n' "$canonical"
        return
    fi
    if [[ ! -L "$legacy" && -d "$legacy" ]] && {
        [[ -f "$legacy/colors.json" ]] \
            || [[ -f "$legacy/palette.json" ]] \
            || [[ -f "$legacy/app-palette.json" ]] \
            || [[ -f "$legacy/material_colors.scss" ]]
    }; then
        printf '%s\n' "$legacy"
        return
    fi
    printf '%s\n' "$canonical"
}

# Ensure $XDG_STATE_HOME/alis-framework/alis/generated exists and keep a
# non-intrusive compatibility symlink at $XDG_STATE_HOME/quickshell/user/generated
# for external apps/scripts (Neovim, Firefox, Steam, pywalfox, legacy callers).
alis_ensure_generated_compat_symlink() {
    local canonical legacy_parent legacy
    canonical="$(alis_generated_dir)"
    legacy_parent="$(alis_legacy_quickshell_user_dir)"
    legacy="$legacy_parent/generated"
    mkdir -p "$canonical" "$canonical/wallpaper" "$canonical/terminal" 2>/dev/null || return 0
    if [[ ! -e "$legacy" && ! -L "$legacy" ]]; then
        mkdir -p "$legacy_parent" 2>/dev/null || return 0
        ln -sfn "../../alis-framework/alis/generated" "$legacy" 2>/dev/null || true
    fi
}
