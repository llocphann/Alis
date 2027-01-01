#!/usr/bin/env bash
# Migration: Unify Alis-Framework XDG config, data, cache, and remaining state
# (.venv, nexus_history) under $XDG_{CONFIG,DATA,CACHE,STATE}_HOME/alis-framework/.

MIGRATION_ID="066-alis-framework-xdg-unification"
MIGRATION_TITLE="Unify Alis-Framework XDG config, data, cache, and venv roots"
MIGRATION_DESCRIPTION="Moves Alis, Alis-Companion, and Alis-Intergration config/data/cache directories under alis-framework/ with atomic inode-preserving renames, compatibility symlinks where permitted (never on share/alis-{companion,intergration}), rewrites portable app .desktop/registry/venv paths, and moves .venv and nexus_history."
MIGRATION_TARGET_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/alis-framework/migration-xdg-v2.json"
MIGRATION_REQUIRED=true

_alis_xdg_unification_migrator() {
    if [[ -n "${REPO_ROOT:-}" && -f "${REPO_ROOT}/scripts/lib/migrate-xdg-framework.py" ]]; then
        printf '%s\n' "${REPO_ROOT}/scripts/lib/migrate-xdg-framework.py"
        return 0
    fi
    local self_dir
    self_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
    local cand
    cand="$(cd -- "${self_dir}/../.." && pwd)/scripts/lib/migrate-xdg-framework.py"
    [[ -f "$cand" ]] && { printf '%s\n' "$cand"; return 0; }
    printf '%s\n' "${XDG_CONFIG_HOME:-$HOME/.config}/quickshell/alis/scripts/lib/migrate-xdg-framework.py"
}

migration_check() {
    local migrator
    migrator="$(_alis_xdg_unification_migrator)"
    [[ -f "$migrator" ]] || return 1
    local state_home="${XDG_STATE_HOME:-$HOME/.local/state}"
    local receipt="${state_home}/alis-framework/migration-xdg-v2.json"
    if [[ ! -f "$receipt" ]]; then
        return 0
    fi
    /usr/bin/python3 - "$migrator" <<'PY'
import json, subprocess, sys
res = subprocess.run(["/usr/bin/python3", sys.argv[1], "--dry-run", "--json"], capture_output=True, text=True)
if res.returncode != 0:
    if res.stderr:
        sys.stderr.write(res.stderr)
    sys.exit(2)
doc = json.loads(res.stdout)
sys.exit(0 if int(doc.get("pendingActions") or 0) > 0 else 1)
PY
}

migration_preview() {
    local migrator
    migrator="$(_alis_xdg_unification_migrator)"
    [[ -f "$migrator" ]] || return 1
    /usr/bin/python3 "$migrator" --dry-run
}

migration_apply() {
    local migrator
    migrator="$(_alis_xdg_unification_migrator)"
    [[ -f "$migrator" ]] || return 1
    /usr/bin/python3 "$migrator" --apply --prune-legacy
}
