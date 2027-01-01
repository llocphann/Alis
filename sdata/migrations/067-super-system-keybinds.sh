#!/usr/bin/env bash
# Migration: Move non-Super system Niri keybinds under Mod (Super) so Alt+ remains strictly window-scoped.

MIGRATION_ID="067-super-system-keybinds"
MIGRATION_TITLE="Move system Niri keybinds under Super (Mod+)"
MIGRATION_DESCRIPTION="Updates Ctrl+Alt+T -> Mod+Alt+T, Ctrl+Shift+S -> Mod+Ctrl+S, Alt+Print -> Mod+Print, and Ctrl+Print -> Mod+Shift+Print in ~/.config/niri/config.d/{70-binds,75-alis-launcher-binds}.kdl."
MIGRATION_TARGET_FILE="~/.config/niri/config.d/70-binds.kdl"
MIGRATION_REQUIRED=true

_super_system_keybinds_py() {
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
    niri_dir / "config.d/70-binds.kdl",
    niri_dir / "config.d/75-alis-launcher-binds.kdl",
    niri_dir / "config.kdl",
)

REPLACEMENTS = (
    (re.compile(r'^(\s*)Ctrl\+Alt\+T\b([^\n]*wallpaperSelector)'), r'\1Mod+Alt+T\2'),
    (re.compile(r'^(\s*)Ctrl\+Shift\+S\b([^\n]*"region"\s+"menu")'), r'\1Mod+Ctrl+S\2'),
    (re.compile(r'^(\s*)Alt\+Print\b([^\n]*screenshot-window)'), r'\1Mod+Print\2'),
    (re.compile(r'^(\s*)Ctrl\+Print\b([^\n]*screenshot-screen)'), r'\1Mod+Shift+Print\2'),
)

any_changed = False
for path in CANDIDATE_FILES:
    if not path.is_file() or path.is_symlink():
        continue
    raw = path.read_text(encoding="utf-8")
    lines = raw.splitlines(keepends=True)
    out = []
    changed = 0
    for line in lines:
        new_line = line
        for pat, repl in REPLACEMENTS:
            cand = pat.sub(repl, new_line, count=1)
            if cand != new_line:
                new_line = cand
                changed += 1
                break
        out.append(new_line)
    if changed == 0:
        continue
    any_changed = True
    if mode == "check":
        sys.exit(0)
    if mode == "preview":
        print(f"In {path}: update {changed} system bind(s) to Mod+ (Super)")
        continue
    if mode == "apply":
        backup = Path(str(path) + ".super-system-keybinds.bak")
        if not backup.exists() and not backup.is_symlink():
            shutil.copy2(path, backup)
        fd, tmp_name = tempfile.mkstemp(prefix=path.name + ".alis-", dir=str(path.parent))
        try:
            with os.fdopen(fd, "w", encoding="utf-8") as fp:
                fp.writelines(out)
            shutil.copymode(path, tmp_name)
            os.replace(tmp_name, path)
        except Exception:
            try:
                os.unlink(tmp_name)
            except OSError:
                pass
            raise
        print(f"Updated {changed} system keybind(s) in {path}")

if mode == "check":
    sys.exit(0 if any_changed else 1)
PY
}

migration_check() {
    _super_system_keybinds_py check
}

migration_preview() {
    _super_system_keybinds_py preview
}

migration_apply() {
    migration_check || return 0
    _super_system_keybinds_py apply
}
