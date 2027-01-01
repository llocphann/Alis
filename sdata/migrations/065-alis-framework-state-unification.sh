#!/usr/bin/env bash
# Migration: Unify Alis-Framework runtime databases & state under
# $XDG_STATE_HOME/alis-framework/{alis,alis-companion,alis-intergration}/
# while preserving user Obsidian/Nexus Vault databases and XDG_CONFIG_HOME files.

MIGRATION_ID="065-alis-framework-state-unification"
MIGRATION_TITLE="Unify Alis-Framework runtime state directories"
MIGRATION_DESCRIPTION="Consolidates Alis, Alis-Companion, and Alis-Intergration runtime state and SQLite DBs under ~/.local/state/alis-framework/ with integrity checks, preserves ~/.local/state/quickshell/user/generated compatibility symlink, and moves Google OAuth secret / clipboard pins out of config.json with 0600 permissions."
MIGRATION_TARGET_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/alis-framework/migration-state-v1.json"
MIGRATION_REQUIRED=true

_alis_state_unification_migrator() {
    if [[ -n "${REPO_ROOT:-}" && -f "${REPO_ROOT}/scripts/lib/migrate-state-framework.py" ]]; then
        printf '%s\n' "${REPO_ROOT}/scripts/lib/migrate-state-framework.py"
        return 0
    fi
    local self_dir
    self_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
    local cand
    cand="$(cd -- "${self_dir}/../.." && pwd)/scripts/lib/migrate-state-framework.py"
    [[ -f "$cand" ]] && { printf '%s\n' "$cand"; return 0; }
    printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/alis/scripts/lib/migrate-state-framework.py"
}

migration_check() {
    local migrator
    migrator="$(_alis_state_unification_migrator)"
    [[ -f "$migrator" ]] || return 1
    local state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
    local receipt="${state_home}/alis-framework/migration-state-v1.json"
    if [[ ! -f "$receipt" ]]; then
        return 0
    fi
    /usr/bin/python3 - "$migrator" <<'PY'
import json, subprocess, sys
res = subprocess.run(["/usr/bin/python3", sys.argv[1], "--dry-run", "--json"], capture_output=True, text=True)
if res.returncode != 0:
    sys.exit(1)
doc = json.loads(res.stdout)
sys.exit(0 if int(doc.get("pendingActions") or 0) > 0 else 1)
PY
}

migration_preview() {
    local migrator
    migrator="$(_alis_state_unification_migrator)"
    [[ -f "$migrator" ]] || return 1
    /usr/bin/python3 "$migrator" --dry-run
}

migration_apply() {
    local migrator
    migrator="$(_alis_state_unification_migrator)"
    [[ -f "$migrator" ]] || return 1
    /usr/bin/python3 "$migrator" --apply
}
