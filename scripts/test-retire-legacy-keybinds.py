#!/usr/bin/env python3
"""Verify retired keybinds are absent from Alis defaults/parsers/docs and 064 migration cleans legacy user configs."""
from __future__ import annotations

import os
from pathlib import Path
import re
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[1]
MIGRATION = ROOT / "sdata/migrations/064-retire-legacy-keybinds.sh"


def check_source_clean() -> None:
    files_to_check = [
        ROOT / "defaults/niri/config.d/70-binds.kdl",
        ROOT / "defaults/niri/config.d/75-alis-launcher-binds.kdl",
        ROOT / "services/deferred/NiriKeybinds.qml",
        ROOT / "scripts/parse_niri_keybinds.py",
        ROOT / "scripts/niri-config.py",
        ROOT / "native/alis-native/src/keybind_labels.rs",
        ROOT / "sdata/subcmd-install/3.files.sh",
        ROOT / "README.md",
    ]
    forbidden = [
        (re.compile(r'["\']overlay["\']\s*,\s*["\']toggle["\']'), "retired ('overlay', 'toggle') mapping"),
        (re.compile(r'"overlay"\s+"toggle"'), 'retired "overlay" "toggle" bind'),
        (re.compile(r'Alis Overlay'), "retired 'Alis Overlay' label"),
        (re.compile(r'\bwull\b'), "retired 'wull' Companion target"),
        (re.compile(r'Super\s*\+\s*G[^\n]*(?:overlay|iiOverlay|Crosshair)', re.IGNORECASE), "retired Super+G overlay shortcut"),
        (re.compile(r'Super\+Shift\+W[^\n]*cycle panel families', re.IGNORECASE), "stale Super+Shift+W panel-family shortcut"),
    ]
    for path in files_to_check:
        text = path.read_text(encoding="utf-8")
        for pat, desc in forbidden:
            assert not pat.search(text), f"{path.relative_to(ROOT)} still contains {desc}"


def run_migration_fn(fn_name: str, xdg_config: Path) -> subprocess.CompletedProcess:
    cmd = f'source "{MIGRATION}" && {fn_name}'
    env = dict(os.environ)
    env["XDG_CONFIG_HOME"] = str(xdg_config)
    return subprocess.run(["bash", "-c", cmd], env=env, capture_output=True, text=True, check=False)


def check_migration() -> None:
    assert MIGRATION.is_file(), f"Missing {MIGRATION}"

    # 1. Fresh clean config: migration_check must return non-zero (no-op)
    with tempfile.TemporaryDirectory(prefix="alis-retire-kb-fresh-") as tmp:
        xdg = Path(tmp)
        binds = xdg / "niri/config.d/70-binds.kdl"
        binds.parent.mkdir(parents=True)
        clean_src = (ROOT / "defaults/niri/config.d/70-binds.kdl").read_text(encoding="utf-8")
        binds.write_text(clean_src, encoding="utf-8")
        res = run_migration_fn("migration_check", xdg)
        assert res.returncode != 0, f"Clean default 70-binds.kdl falsely triggered migration: {res.stdout}"

    # 2. Legacy pre-patch config with active + commented retired binds + mixed active user binds
    legacy_70 = """binds {
    Mod+Tab repeat=false { toggle-overview; }
    Alt+Tab { spawn "/home/user/.local/bin/alis" "altSwitcher" "next"; }

    // Crosshair overlay toggle.
    Super+G { spawn "/home/user/.local/bin/alis" "overlay" "toggle"; }

    // Alis app launcher / overview.
    Mod+Space repeat=false { spawn "/home/user/.local/bin/alis" "overview" "toggle"; }
    Mod+Comma { spawn "/home/user/.local/bin/alis" "settings" "--overlay"; }
    Super+O { spawn "/home/user/.local/bin/alis" "nexus" "openOverlay"; }
    Super+M { spawn "/home/user/.local/bin/alis" "local-music" "toggle"; }
    Super+Shift+M { spawn "/home/user/.local/bin/alis" "local-music" "openWindow"; }
    Super+G { spawn "/home/user/.local/bin/alis" "exercises-tracker" "toggle"; }
    Super+Shift+G { spawn "/home/user/.local/bin/alis" "exercises-tracker" "openWindow"; }
    Super+U { spawn "/home/user/.local/bin/alis" "spaced-repetition" "toggle"; }
    Super+Shift+U { spawn "/home/user/.local/bin/alis" "spaced-repetition" "openWindow"; }
    // Mod+Alt+Comma repeat=false { spawn "/home/user/.local/bin/alis" "ipc" "wull" "chat"; }
    Mod+Slash { spawn "/home/user/.local/bin/alis" "cheatsheet" "toggle"; }
    Mod+F8 { spawn "/home/user/.local/bin/alis" "ytmusic" "playPause"; } // trailing comment
    Mod+F9 { spawn "/home/user/.local/bin/alis" "mascot" "toggle"; } // old mascot
    Mod+F10 { spawn "/home/user/.local/bin/alis" "automation" "run"; }
    Mod+F11 { spawn "/home/user/.local/bin/alis" "hadalird" "refresh"; }
    Mod+Shift+G { spawn "sh" "-c" "qs -c alis ipc call overlay toggle"; }
    Mod+Alt+G { spawn "bash" "-c" "alis ipc wull chat"; }
}
"""
    legacy_extra = """binds {
    Mod+P { spawn "my-custom-tool"; }
    Super+Shift+G { spawn "alis" "ipc" "wull" "chat"; }
}
"""
    legacy_mono = """binds {
    Mod+Tab { toggle-overview; }
    // ii Overlay
    Mod+G { spawn "qs" "-c" "alis" "ipc" "call" "overlay" "open"; }
}
"""
    with tempfile.TemporaryDirectory(prefix="alis-retire-kb-legacy-") as tmp:
        xdg = Path(tmp)
        d = xdg / "niri/config.d"
        d.mkdir(parents=True)
        b70 = d / "70-binds.kdl"
        b90 = d / "90-user-extra.kdl"
        bmono = xdg / "niri/config.kdl"
        b70.write_text(legacy_70, encoding="utf-8")
        b90.write_text(legacy_extra, encoding="utf-8")
        bmono.write_text(legacy_mono, encoding="utf-8")

        assert run_migration_fn("migration_check", xdg).returncode == 0, "Expected migration_check to trigger"
        prev = run_migration_fn("migration_preview", xdg)
        assert prev.returncode == 0 and "overlay" in prev.stdout and "wull" in prev.stdout

        app = run_migration_fn("migration_apply", xdg)
        assert app.returncode == 0, f"migration_apply failed: {app.stdout} {app.stderr}"

        after_70 = b70.read_text(encoding="utf-8")
        after_90 = b90.read_text(encoding="utf-8")
        after_mono = bmono.read_text(encoding="utf-8")
        for retired in ('"overlay" "toggle"', '"overlay" "open"', "ipc call overlay toggle", "alis ipc wull chat", "Crosshair overlay", "ii Overlay", '"wull"', '"ytmusic"', '"hadalird"', '"mascot"', '"automation"'):
            assert retired not in after_70, f"{retired} remained in 70-binds.kdl:\n{after_70}"
            assert retired not in after_90, f"{retired} remained in 90-user-extra.kdl:\n{after_90}"
            assert retired not in after_mono, f"{retired} remained in config.kdl:\n{after_mono}"
        for keep in (
            "Mod+Tab",
            "Alt+Tab",
            "Mod+Space",
            '"settings" "--overlay"',
            "Mod+Slash",
            '"nexus" "openOverlay"',
            '"local-music" "toggle"',
            '"local-music" "openWindow"',
            '"exercises-tracker" "toggle"',
            '"exercises-tracker" "openWindow"',
            '"spaced-repetition" "toggle"',
            '"spaced-repetition" "openWindow"',
        ):
            assert keep in after_70, f"Active bind {keep} lost from 70-binds.kdl"
        assert "Mod+Tab { toggle-overview; }" in after_mono, "Active bind lost from monolithic config.kdl"
        assert 'Mod+P { spawn "my-custom-tool"; }' in after_90, "User custom bind lost from 90-user-extra.kdl"

        # Backups created & original preserved
        assert (d / "70-binds.kdl.retire-keybinds.bak").read_text(encoding="utf-8") == legacy_70
        assert (d / "90-user-extra.kdl.retire-keybinds.bak").read_text(encoding="utf-8") == legacy_extra
        assert (xdg / "niri/config.kdl.retire-keybinds.bak").read_text(encoding="utf-8") == legacy_mono

        # 3. Idempotent on second run
        assert run_migration_fn("migration_check", xdg).returncode != 0, "Migration not idempotent"
        assert run_migration_fn("migration_apply", xdg).returncode == 0
        assert b70.read_text(encoding="utf-8") == after_70
        assert b90.read_text(encoding="utf-8") == after_90

    # 4. Symlink safety: never modify symlinked target
    with tempfile.TemporaryDirectory(prefix="alis-retire-kb-sym-") as tmp:
        xdg = Path(tmp)
        d = xdg / "niri/config.d"
        d.mkdir(parents=True)
        real_f = xdg / "external.kdl"
        real_f.write_text(legacy_70, encoding="utf-8")
        (d / "70-binds.kdl").symlink_to(real_f)
        assert run_migration_fn("migration_check", xdg).returncode != 0
        assert real_f.read_text(encoding="utf-8") == legacy_70


def main() -> None:
    check_source_clean()
    check_migration()
    print("RETIRE_LEGACY_KEYBINDS_PASS")


if __name__ == "__main__":
    main()
