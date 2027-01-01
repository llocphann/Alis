#!/usr/bin/env bash
# Migration: Remove retired Alis keybinds from Niri config fragments.
# Drops leftover binds targeting permanently retired shell modules/IPC targets:
#   - overlay / iiOverlay (retired Crosshair / Alis Overlay, formerly Super+G)
#   - wull (retired legacy Companion IPC target name; replaced by aqua)
#   - mascot / orbit / workspaceStrip / automation (retired modules)
# Preserves all active user binds and comments byte-for-byte.

MIGRATION_ID="064-retire-legacy-keybinds"
MIGRATION_TITLE="Remove retired Alis keybinds from Niri config"
MIGRATION_DESCRIPTION="Removes leftover Niri keybinds targeting permanently retired Alis features (overlay toggle, legacy wull Companion target, mascot/orbit/workspaceStrip/automation) while keeping all active keybinds intact."
MIGRATION_TARGET_FILE="~/.config/niri/config.d/70-binds.kdl"
MIGRATION_REQUIRED=true

_retire_keybinds_py() {
    local mode="$1"
    local niri_dir="${XDG_CONFIG_HOME:-$HOME/.config}/niri"
    /usr/bin/python3 - "$mode" "$niri_dir" <<'PY'
import os
import re
import shutil
import sys
import tempfile
from pathlib import Path

mode = sys.argv[1]
niri_dir = Path(sys.argv[2])

CANDIDATE_FILES = (
    niri_dir / "config.kdl",
    niri_dir / "config.d/70-binds.kdl",
    niri_dir / "config.d/75-alis-launcher-binds.kdl",
    niri_dir / "config.d/90-user-extra.kdl",
)

# Match active or commented-out Niri keybind lines spawning retired Alis targets
# (strictly avoids active openOverlay / hotkey-overlay / settings --overlay commands)
RETIRED_BIND_PATTERNS = (
    re.compile(r'^\s*(?://\s*)?\S+[^{}\n]*\{\s*spawn\b[^}\n]*"overlay"(?:\s+"(?:toggle|open|close)")?(?:\s*;|\s*\})'),
    re.compile(r'^\s*(?://\s*)?\S+[^{}\n]*\{\s*spawn\b[^}\n]*\b(?:alis|qs\b[^}"\n]*ipc\s+call)\s+(?:ipc\s+(?:call\s+)?)?overlay(?:\s+(?:toggle|open|close))?(?=["\';}\s])[^}\n]*\}(?:\s*//.*)?\s*$'),
    re.compile(r'^\s*(?://\s*)?\S+[^{}\n]*\{\s*spawn\b[^}\n]*"iiOverlay"[^}\n]*\}(?:\s*//.*)?\s*$'),
    re.compile(r'^\s*(?://\s*)?\S+[^{}\n]*\{\s*spawn\b[^}\n]*"(?:wull|hadalird|hadanion|ytmusic)"[^}\n]*\}(?:\s*//.*)?\s*$'),
    re.compile(r'^\s*(?://\s*)?\S+[^{}\n]*\{\s*spawn\b[^}\n]*"(?:mascot|orbit|workspaceStrip|automation)"[^}\n]*\}(?:\s*//.*)?\s*$'),
    re.compile(r'^\s*(?://\s*)?\S+[^{}\n]*\{\s*spawn\b[^}\n]*\b(?:alis|qs\b[^}"\n]*ipc\s+call)\s+(?:ipc\s+(?:call\s+)?)?(?:iiOverlay|wull|hadalird|hadanion|ytmusic|mascot|orbit|workspaceStrip|automation)\b[^}\n]*\}(?:\s*//.*)?\s*$'),
)

RETIRED_COMMENT_PATTERN = re.compile(
    r'^\s*//\s*(?:Crosshair overlay|Alis overlay|ii Overlay|Companion\s*\(wull\)|wull|YouTube Music)\b',
    re.IGNORECASE,
)


def is_retired_bind(line: str) -> bool:
    return any(p.match(line) for p in RETIRED_BIND_PATTERNS)


def clean_lines(lines: list[str]) -> tuple[list[str], list[str]]:
    removed: list[str] = []
    out: list[str] = []
    i = 0
    n = len(lines)
    while i < n:
        line = lines[i]
        if is_retired_bind(line):
            # Also drop an immediately preceding single-line label comment for this retired bind
            if out and RETIRED_COMMENT_PATTERN.match(out[-1]):
                removed.append(out.pop().rstrip("\n"))
            removed.append(line.rstrip("\n"))
            # Collapse duplicate blank lines left behind by removing a standalone block
            if out and out[-1].strip() == "" and i + 1 < n and lines[i + 1].strip() == "":
                i += 1
            i += 1
            continue
        out.append(line)
        i += 1
    return out, removed


any_found = False
for path in CANDIDATE_FILES:
    if not path.is_file() or path.is_symlink():
        continue
    raw = path.read_text(encoding="utf-8")
    lines = raw.splitlines(keepends=True)
    cleaned, removed = clean_lines(lines)
    if not removed:
        continue
    any_found = True
    if mode == "check":
        sys.exit(0)
    if mode == "preview":
        print(f"In {path}:")
        for r in removed:
            print(f"  - {r.strip()}")
        continue
    if mode == "apply":
        backup = Path(str(path) + ".retire-keybinds.bak")
        if not backup.exists() and not backup.is_symlink():
            shutil.copy2(path, backup)
        fd, tmp_name = tempfile.mkstemp(prefix=path.name + ".alis-", dir=str(path.parent))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fp:
                fp.writelines(cleaned)
            shutil.copymode(path, tmp_name)
            os.replace(tmp_name, path)
        except Exception:
            try:
                os.unlink(tmp_name)
            except OSError:
                pass
            raise
        print(f"Removed {len(removed)} retired keybind line(s) from {path}")

if mode == "check":
    sys.exit(0 if any_found else 1)
PY
}

migration_check() {
    _retire_keybinds_py check
}

migration_preview() {
    _retire_keybinds_py preview
}

migration_apply() {
    migration_check || return 0
    _retire_keybinds_py apply
}
