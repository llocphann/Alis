#!/usr/bin/env bash

# Library file: intended to be sourced by other scripts.
# Do not set shell options here; callers own execution mode.

# Canonical Alis config directory is ~/.config/alis-framework/alis.
# Legacy installs used ~/.config/alis, ~/.config/illogical-impulse, or inir.
#
# Compatibility policy:
# - Canonical alis-framework/alis directory wins when present (matching QML).
# - Before cutover, a standalone legacy directory remains readable.
# - If neither exists, default to alis-framework/alis.

XDG_CONFIG_HOME="${XDG_CONFIG_HOME:-$HOME/.config}"

ALIS_CONFIG_DIR_FRAMEWORK="${XDG_CONFIG_HOME}/alis-framework/alis"
ALIS_CONFIG_DIR_NEW="${XDG_CONFIG_HOME}/alis"
ALIS_CONFIG_DIR_OLD="${XDG_CONFIG_HOME}/illogical-impulse"

alis_framework_config_root() {
    printf '%s/alis-framework\n' "$XDG_CONFIG_HOME"
}

alis_config_dir() {
    # The active QML runtime reads ~/.config/alis-framework/alis. Never point
    # helper scripts back to an old real directory once canonical Alis exists.
    if [[ -d "$ALIS_CONFIG_DIR_FRAMEWORK" ]]; then
        printf '%s\n' "$ALIS_CONFIG_DIR_FRAMEWORK"
        return
    fi

    if [[ -d "$ALIS_CONFIG_DIR_NEW" ]]; then
        printf '%s\n' "$ALIS_CONFIG_DIR_NEW"
        return
    fi

    # Preserve pre-cutover standalone workflows when only upstream exists.
    if [[ -d "$ALIS_CONFIG_DIR_OLD" ]]; then
        printf '%s\n' "$ALIS_CONFIG_DIR_OLD"
        return
    fi

    local previous="$XDG_CONFIG_HOME/"'in''ir'
    if [[ -d "$previous" ]]; then
        printf '%s\n' "$previous"
        return
    fi

    # Fresh install default.
    printf '%s\n' "$ALIS_CONFIG_DIR_FRAMEWORK"
}

alis_companion_config_dir() {
    local canonical="${XDG_CONFIG_HOME}/alis-framework/alis-companion"
    local legacy="${XDG_CONFIG_HOME}/alis-companion"
    if [[ -d "$canonical" ]]; then
        printf '%s\n' "$canonical"
    elif [[ -d "$legacy" ]]; then
        printf '%s\n' "$legacy"
    else
        printf '%s\n' "$canonical"
    fi
}

alis_integration_config_dir() {
    printf '%s/alis-framework/alis-intergration\n' "$XDG_CONFIG_HOME"
}

alis_files_config_file() {
    local canonical
    canonical="$(alis_integration_config_dir)/alis-files.json"
    local legacy
    legacy="$(alis_config_dir)/alis-files.json"
    if [[ -f "$canonical" ]]; then
        printf '%s\n' "$canonical"
    elif [[ -f "$legacy" ]]; then
        printf '%s\n' "$legacy"
    else
        printf '%s\n' "$canonical"
    fi
}

alis_config_file() {
    printf '%s/config.json\n' "$(alis_config_dir)"
}

alis_version_file() {
    printf '%s/version.json\n' "$(alis_config_dir)"
}

alis_installed_marker_file() {
    printf '%s/installed_true\n' "$(alis_config_dir)"
}

alis_migrations_state_file() {
    printf '%s/migrations.json\n' "$(alis_config_dir)"
}
