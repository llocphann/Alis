#!/usr/bin/env bash
# Seed integrations.alisIntergration.local_music from existing Local Music
# preferences without modifying user dashboard.music.* or sidebar.music.* keys.
MIGRATION_ID="063-local-music-integration-preferences"
MIGRATION_TITLE="Retain Local Music integration preference"
MIGRATION_DESCRIPTION="Seeds integrations.alisIntergration.local_music from existing dashboard.music.enable while preserving MPD endpoint, library folder, and Dashboard tab order."
MIGRATION_REQUIRED=true
_local_music_integration_config() {
    if declare -F resolve_alis_config_dir >/dev/null 2>&1; then
        printf '%s/config.json' "$(resolve_alis_config_dir)"
    elif [[ -f "${XDG_CONFIG_HOME:-$HOME/.config}/alis/config.json" ]]; then
        printf '%s/alis/config.json' "${XDG_CONFIG_HOME:-$HOME/.config}"
    else
        printf '%s/illogical-impulse/config.json' "${XDG_CONFIG_HOME:-$HOME/.config}"
    fi
}
MIGRATION_TARGET_FILE="$(_local_music_integration_config)"
_local_music_integration_migrate() {
    local conf; conf="$(_local_music_integration_config)"
    [[ -f "$conf" ]] || return 1
    python3 - "$conf" "$1" <<'PYTHON'
import json, os, stat, sys, tempfile
from pathlib import Path

path = Path(sys.argv[1])
before = path.read_bytes()
data = json.loads(before)
if not isinstance(data, dict):
    raise ValueError("Config root must be an object")

def get(*keys):
    value = data
    for key in keys:
        if not isinstance(value, dict):
            return None
        value = value.get(key)
    return value

integrations = data.get("integrations")
if not isinstance(integrations, dict):
    integrations = {}
    data["integrations"] = integrations
options = integrations.get("alisIntergration")
if not isinstance(options, dict):
    options = {}
    integrations["alisIntergration"] = options

if not isinstance(options.get("local_music"), bool):
    dash_enable = get("dashboard", "music", "enable")
    if isinstance(dash_enable, bool):
        options["local_music"] = dash_enable
    else:
        sidebar_enable = get("sidebar", "music", "enable")
        options["local_music"] = sidebar_enable if isinstance(sidebar_enable, bool) else True

if data == json.loads(before):
    sys.exit(1 if sys.argv[2] == "check" else 0)
if sys.argv[2] == "check":
    sys.exit(0)

mode = stat.S_IMODE(path.stat().st_mode)
with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as output:
    temporary = Path(output.name)
    output.write((json.dumps(data, indent=4, ensure_ascii=False) + "\n").encode())
try:
    temporary.chmod(mode)
    if path.read_bytes() != before:
        raise RuntimeError("Config changed during migration; retry")
    os.replace(temporary, path)
finally:
    temporary.unlink(missing_ok=True)
PYTHON
}
migration_check() { _local_music_integration_migrate check; }
migration_preview() { printf '%s\n' '+ Local Music plugin enabled state seeded from existing dashboard.music.enable; MPD and library settings preserved.'; }
migration_apply() {
    [[ -f "$(_local_music_integration_config)" ]] || return 0
    _local_music_integration_migrate apply
}
