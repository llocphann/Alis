#!/usr/bin/env python3
"""Unit & integration tests for Stage 2 Alis-Framework XDG unification."""
from __future__ import annotations

import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

ALIS_ROOT = Path(__file__).resolve().parents[1]
MIGRATOR = ALIS_ROOT / "scripts" / "lib" / "migrate-xdg-framework.py"
MIGRATION_SH = ALIS_ROOT / "sdata" / "migrations" / "066-alis-framework-xdg-unification.sh"
CONFIG_PATH_SH = ALIS_ROOT / "scripts" / "lib" / "config-path.sh"
STATE_PATHS_SH = ALIS_ROOT / "scripts" / "lib" / "state-paths.sh"


def _run_migrator(
    cfg: Path,
    data: Path,
    cache: Path,
    state: Path,
    *extra: str,
) -> tuple[int, dict]:
    cmd = [
        sys.executable,
        str(MIGRATOR),
        "--config-home",
        str(cfg),
        "--data-home",
        str(data),
        "--cache-home",
        str(cache),
        "--state-home",
        str(state),
        "--json",
        *extra,
    ]
    res = subprocess.run(cmd, capture_output=True, text=True, check=False)
    doc = json.loads(res.stdout) if res.stdout.strip() else {}
    return res.returncode, doc


class Stage2XdgMigrationTests(unittest.TestCase):
    def test_fresh_install_dry_run_and_apply_idempotent(self) -> None:
        with tempfile.TemporaryDirectory(prefix="alis-stage2-fresh-") as td:
            root = Path(td)
            cfg, data, cache, state = root / "config", root / "data", root / "cache", root / "state"
            for d in (cfg, data, cache, state):
                d.mkdir()
            rc, doc = _run_migrator(cfg, data, cache, state, "--dry-run")
            self.assertEqual(rc, 0)
            self.assertTrue(doc["ok"])
            self.assertEqual(doc["pendingActions"], 0)

            rc2, doc2 = _run_migrator(cfg, data, cache, state, "--apply", "--prune-legacy")
            self.assertEqual(rc2, 0)
            self.assertTrue(doc2["ok"])
            receipt = state / "alis-framework" / "migration-xdg-v2.json"
            self.assertTrue(receipt.is_file())
            self.assertEqual(receipt.stat().st_mode & 0o777, 0o600)
            self.assertFalse((data / "alis-companion").is_symlink())
            self.assertFalse((data / "alis-intergration").is_symlink())

    def test_full_legacy_migration_rewrites_and_inode_preservation(self) -> None:
        with tempfile.TemporaryDirectory(prefix="alis-stage2-full-") as td:
            root = Path(td)
            cfg, data, cache, state = root / "config", root / "data", root / "cache", root / "state"
            for d in (cfg, data, cache, state):
                d.mkdir()

            # Config fixtures
            (cfg / "alis/themes").mkdir(parents=True)
            (cfg / "alis/config.json").write_text('{"theme":"dark"}\n', encoding="utf-8")
            (cfg / "alis/alis-files.json").write_text('{"view_mode":"grid"}\n', encoding="utf-8")
            (cfg / "alis/themes/custom.json").write_text('{"ok":true}\n', encoding="utf-8")
            (cfg / "alis-companion").mkdir(parents=True)
            (cfg / "alis-companion/mcp.json").write_text('{"mcpServers":{}}\n', encoding="utf-8")
            (cfg / "quickshell/alis").mkdir(parents=True)
            (cfg / "quickshell/alis/shell.qml").write_text("// shell\n", encoding="utf-8")
            (cfg / "systemd/user").mkdir(parents=True)
            (cfg / "systemd/user/alis.service").write_text("[Unit]\n", encoding="utf-8")
            (cfg / "niri/config.d").mkdir(parents=True)
            (cfg / "niri/config.d/40-environment.kdl").write_text(
                'environment {\n    ALIS_VENV "$HOME/.local/state/quickshell/.venv"\n    ILLOGICAL_IMPULSE_VIRTUAL_ENV "$HOME/.local/state/quickshell/.venv"\n}\n',
                encoding="utf-8",
            )
            (cfg / "fish/conf.d").mkdir(parents=True)
            (cfg / "fish/conf.d/alis-env.fish").write_text(
                f'set -gx ALIS_VENV "{state}/quickshell/.venv"\n', encoding="utf-8"
            )

            # Data fixtures: Alis portable apps + wallfx-venv
            app_img = data / "alis/applications/appimages/Antigravity.AppImage"
            app_img.parent.mkdir(parents=True)
            app_img.write_bytes(b"ELF-APPIMAGE-FIXTURE")
            app_img.chmod(0o755)
            orig_inode = app_img.stat().st_ino
            (data / "alis/applications/icons").mkdir(parents=True)
            (data / "alis/applications/icons/antigravity.png").write_bytes(b"PNG")
            (data / "alis/applications/registry.json").write_text(
                json.dumps({
                    "version": 1,
                    "apps": [{
                        "id": "antigravity",
                        "storedPath": str(app_img),
                        "execPath": str(app_img),
                        "iconPath": str(data / "alis/applications/icons/antigravity.png"),
                    }],
                }),
                encoding="utf-8",
            )
            (data / "alis/applications/operation-status.json").write_text(
                json.dumps({"result": {"apps": [{"storedPath": str(app_img)}]}}),
                encoding="utf-8",
            )
            (data / "applications").mkdir(parents=True)
            (data / "applications/alis-app-antigravity.desktop").write_text(
                f"[Desktop Entry]\nExec={app_img} %U\nTryExec={app_img}\nIcon={data / 'alis/applications/icons/antigravity.png'}\n",
                encoding="utf-8",
            )
            (data / "applications/alis-app-lm-studio.desktop").write_text(
                f"[Desktop Entry]\nExec={cfg / 'quickshell/alis/scripts/colors/lm-studio-launch.sh'} {data / 'alis/applications/appimages/LM.AppImage'} %U\nX-Alis-Original-Exec={data / 'alis/applications/appimages/LM.AppImage'}\n",
                encoding="utf-8",
            )
            wf_venv = data / "alis/wallfx-venv/venv"
            (wf_venv / "bin").mkdir(parents=True)
            (wf_venv / "pyvenv.cfg").write_text(f"home = /usr/bin\ncommand = /usr/bin/python -m venv {wf_venv}\n", encoding="utf-8")
            (wf_venv / "bin/activate").write_text(f"VIRTUAL_ENV='{wf_venv}'\nexport VIRTUAL_ENV\n", encoding="utf-8")
            (wf_venv / "bin/rembg").write_text(f"#!{wf_venv}/bin/python\nprint('ok')\n", encoding="utf-8")
            (wf_venv / "bin/rembg").chmod(0o755)
            (data / "alis/lyrics").mkdir(parents=True)
            (data / "alis/lyrics/song.lrc").write_text("[00:01.00]la\n", encoding="utf-8")
            (data / "alis/tessdata").mkdir(parents=True)
            (data / "alis/tessdata/eng.traineddata").symlink_to("/usr/share/tessdata/eng.traineddata")
            (data / "alis/japanese-dictionaries.sqlite3").write_bytes(b"sqlite")

            # Data fixtures: Alis-Companion (with loose stale items & thinking-router venv)
            comp = data / "alis-companion"
            (comp / "releases/sha1").mkdir(parents=True)
            (comp / "releases/sha1/AlisSession.qml").write_text("// ok\n", encoding="utf-8")
            (comp / "current").symlink_to("releases/sha1")
            (comp / "AlisSession.qml").write_text("// stale loose\n", encoding="utf-8")
            (comp / "modules/stale").mkdir(parents=True)
            (comp / "modules/stale/Foo.qml").write_text("// stale\n", encoding="utf-8")
            tr_venv = comp / "thinking-router/venv"
            (tr_venv / "bin").mkdir(parents=True)
            (tr_venv / "pyvenv.cfg").write_text(f"command = uv venv {tr_venv}\n", encoding="utf-8")
            (tr_venv / "bin/activate").write_text(f"VIRTUAL_ENV='{tr_venv}'\n", encoding="utf-8")

            # Data fixtures: Alis-Intergration
            integ = data / "alis-intergration"
            (integ / "releases/sha2/plugins/nexus").mkdir(parents=True)
            (integ / "releases/sha2/AlisSession.qml").write_text("// base\n", encoding="utf-8")
            (integ / "current").symlink_to("releases/sha2")
            (integ / "installed-plugins.json").write_text('{"schemaVersion":1,"plugins":["nexus"]}\n', encoding="utf-8")

            # Cache fixtures (Alis + Companion + Integration + excluded Cargo targets + Qt quickshell)
            (cache / "alis/wallfx").mkdir(parents=True)
            (cache / "alis/wallfx/cut.png").write_bytes(b"PNG")
            (cache / "alis/theme-seeds").mkdir(parents=True)
            (cache / "alis/theme-seeds/v1.json").write_text("{}\n", encoding="utf-8")
            (cache / "alis/companion/source").mkdir(parents=True)
            (cache / "alis/companion/source/HEAD").write_text("ref: refs/heads/main\n", encoding="utf-8")
            (cache / "alis/tools/blender-4.5.17-linux-x64").mkdir(parents=True)
            (cache / "alis/tools/blender-4.5.17-linux-x64/blender").write_bytes(b"BLENDER")
            (cache / "alis/tools/human-base-meshes").mkdir(parents=True)
            (cache / "alis/tools/human-base-meshes/m.blend").write_bytes(b"BLEND")
            (cache / "alis/tools/gym_equipment_raw").mkdir(parents=True)
            (cache / "alis/tools/gym_equipment_raw/g.glb").write_bytes(b"GLB")
            (cache / "alis/sr-tts").mkdir(parents=True)
            (cache / "alis/sr-tts/abc.mp3").write_bytes(b"MP3")
            (cache / "alis/alis-files-build.sha256").write_text("deadbeef\n", encoding="utf-8")
            (cache / "alis/cargo-target/debug").mkdir(parents=True)
            (cache / "alis/cargo-target/debug/bin").write_bytes(b"OBJ")
            (cache / "quickshell/qmlcache").mkdir(parents=True)
            (cache / "quickshell/qmlcache/test.qmlc").write_bytes(b"QMLC")

            # State fixtures: .venv + nexus_history + generated compat symlink
            qs_venv = state / "quickshell/.venv"
            (qs_venv / "bin").mkdir(parents=True)
            (qs_venv / "pyvenv.cfg").write_text(f"command = uv venv {qs_venv}\n", encoding="utf-8")
            (qs_venv / "bin/edge-tts").write_text(f"#!{qs_venv}/bin/python3\n", encoding="utf-8")
            (qs_venv / "bin/edge-tts").chmod(0o755)
            (qs_venv / "bin/python").symlink_to("/usr/bin/python3")
            (state / "quickshell/user/nexus_history/abc/def").mkdir(parents=True)
            (state / "quickshell/user/nexus_history/abc/def/snap1.json").write_text('{"content":"hi"}\n', encoding="utf-8")
            (state / "alis-framework/alis/generated").mkdir(parents=True)
            (state / "quickshell/user/generated").symlink_to("../../alis-framework/alis/generated")

            # Dry run leaves filesystem completely untouched
            rc_dry, doc_dry = _run_migrator(cfg, data, cache, state, "--dry-run")
            self.assertEqual(rc_dry, 0)
            self.assertTrue(doc_dry["ok"])
            self.assertGreater(doc_dry["pendingActions"], 5)
            self.assertTrue((cfg / "alis").is_dir() and not (cfg / "alis").is_symlink())
            self.assertFalse((cfg / "alis-framework").exists())

            # Apply
            rc_app, doc_app = _run_migrator(cfg, data, cache, state, "--apply", "--prune-legacy")
            self.assertEqual(rc_app, 0, doc_app)
            self.assertTrue(doc_app["ok"], doc_app)

            # Config verification + compat symlinks + untouched systemd/quickshell
            self.assertEqual(os.readlink(cfg / "alis"), "alis-framework/alis")
            self.assertEqual(os.readlink(cfg / "alis-companion"), "alis-framework/alis-companion")
            self.assertTrue((cfg / "alis-framework/alis/config.json").is_file())
            self.assertFalse((cfg / "alis-framework/alis/alis-files.json").exists())
            self.assertTrue((cfg / "alis-framework/alis-intergration/alis-files.json").is_file())
            self.assertTrue((cfg / "quickshell/alis/shell.qml").is_file())
            self.assertTrue((cfg / "systemd/user/alis.service").is_file())
            self.assertIn("$HOME/.local/state/alis-framework/alis/.venv", (cfg / "niri/config.d/40-environment.kdl").read_text())

            # Data verification: inode preserved, desktop/registry/venvs rewritten, NO share symlinks for companion/integration
            new_app_img = data / "alis-framework/alis/applications/appimages/Antigravity.AppImage"
            self.assertTrue(new_app_img.is_file())
            self.assertEqual(new_app_img.stat().st_ino, orig_inode)
            self.assertEqual(os.readlink(data / "alis"), "alis-framework/alis")
            self.assertFalse((data / "alis-companion").exists() or (data / "alis-companion").is_symlink())
            self.assertFalse((data / "alis-intergration").exists() or (data / "alis-intergration").is_symlink())
            self.assertTrue((data / "alis-framework/alis-companion/current").is_symlink())
            self.assertFalse((data / "alis-framework/alis-companion/AlisSession.qml").exists())
            self.assertFalse((data / "alis-framework/alis-companion/modules").exists())
            self.assertTrue((data / "alis-framework/alis-intergration/current").is_symlink())

            dt1 = (data / "applications/alis-app-antigravity.desktop").read_text()
            self.assertIn("alis-framework/alis/applications", dt1)
            self.assertNotIn(str(data / "alis/applications"), dt1)
            dt2 = (data / "applications/alis-app-lm-studio.desktop").read_text()
            self.assertIn("lm-studio-launch.sh", dt2)
            self.assertIn("alis-framework/alis/applications", dt2)
            reg_txt = (data / "alis-framework/alis/applications/registry.json").read_text()
            self.assertNotIn(str(data / "alis/applications"), reg_txt)
            self.assertIn("alis-framework/alis/wallfx-venv", (data / "alis-framework/alis/wallfx-venv/venv/bin/rembg").read_text())
            self.assertIn("alis-framework/alis-companion/thinking-router", (data / "alis-framework/alis-companion/thinking-router/venv/pyvenv.cfg").read_text())

            # Cache verification
            self.assertTrue((cache / "alis-framework/alis/wallfx/cut.png").is_file())
            self.assertTrue((cache / "alis-framework/alis-companion/source/HEAD").is_file())
            self.assertTrue((cache / "alis-framework/alis-intergration/tools/blender-4.5.17-linux-x64/blender").is_file())
            self.assertTrue((cache / "alis-framework/alis-intergration/tools/human-base-meshes/m.blend").is_file())
            self.assertTrue((cache / "alis-framework/alis-intergration/tools/gym_equipment_raw/g.glb").is_file())
            self.assertTrue((cache / "alis-framework/alis-intergration/sr-tts/abc.mp3").is_file())
            self.assertTrue((cache / "alis/cargo-target/debug/bin").is_file(), "Cargo target must be left for explicit cleanup")
            self.assertTrue((cache / "quickshell/qmlcache/test.qmlc").is_file())

            # State verification
            self.assertTrue((state / "alis-framework/alis/.venv/bin/edge-tts").is_file())
            self.assertIn("alis-framework/alis/.venv", (state / "alis-framework/alis/.venv/bin/edge-tts").read_text())
            self.assertTrue((state / "alis-framework/alis-intergration/nexus/history/abc/def/snap1.json").is_file())
            self.assertEqual(os.readlink(state / "quickshell/user/generated"), "../../alis-framework/alis/generated")

            # Idempotency check
            rc_after, doc_after = _run_migrator(cfg, data, cache, state, "--dry-run")
            self.assertEqual(rc_after, 0)
            self.assertEqual(doc_after["pendingActions"], 0, doc_after)

    def test_symlink_traversal_rejected(self) -> None:
        with tempfile.TemporaryDirectory(prefix="alis-stage2-sym-") as td:
            root = Path(td)
            cfg, data, cache, state = root / "config", root / "data", root / "cache", root / "state"
            for d in (cfg, data, cache, state):
                d.mkdir()
            evil = root / "evil"
            evil.mkdir()
            (cfg / "alis").mkdir()
            (cfg / "alis/config.json").write_text("{}\n", encoding="utf-8")
            (cfg / "alis-framework").symlink_to(evil)
            rc, doc = _run_migrator(cfg, data, cache, state, "--apply")
            self.assertNotEqual(rc, 0)
            self.assertFalse(doc["ok"])
            self.assertFalse((evil / "alis").exists())

    def test_bash_resolvers_and_066_shell(self) -> None:
        subprocess.run(["bash", "-n", str(MIGRATION_SH)], check=True)
        subprocess.run(["bash", "-n", str(CONFIG_PATH_SH)], check=True)
        subprocess.run(["bash", "-n", str(STATE_PATHS_SH)], check=True)
        with tempfile.TemporaryDirectory(prefix="alis-stage2-sh-") as td:
            root = Path(td)
            cfg, data, cache, state = root / "config", root / "data", root / "cache", root / "state"
            for d in (cfg, data, cache, state):
                d.mkdir()
            (cfg / "alis").mkdir()
            (cfg / "alis/config.json").write_text("{}\n", encoding="utf-8")
            env = {
                **os.environ,
                "XDG_CONFIG_HOME": str(cfg),
                "XDG_DATA_HOME": str(data),
                "XDG_CACHE_HOME": str(cache),
                "XDG_STATE_HOME": str(state),
                "REPO_ROOT": str(ALIS_ROOT),
            }
            chk1 = subprocess.run(
                ["bash", "-c", f'source "{MIGRATION_SH}"; migration_check'],
                env=env,
                check=False,
            )
            self.assertEqual(chk1.returncode, 0)
            subprocess.run(
                ["bash", "-c", f'set -euo pipefail; source "{MIGRATION_SH}"; migration_apply'],
                env=env,
                check=True,
            )
            chk2 = subprocess.run(
                ["bash", "-c", f'source "{MIGRATION_SH}"; migration_check'],
                env=env,
                check=False,
            )
            self.assertNotEqual(chk2.returncode, 0)
            resolved_cfg = subprocess.check_output(
                ["bash", "-c", f'source "{CONFIG_PATH_SH}"; alis_config_dir'],
                env=env,
                text=True,
            ).strip()
            self.assertEqual(resolved_cfg, str(cfg / "alis-framework/alis"))

    def test_raw_symlink_root_and_empty_merge_and_matugen_fish_rewrite(self) -> None:
        with tempfile.TemporaryDirectory(prefix="alis-stage2-edge-") as td:
            root = Path(td)
            evil = root / "evil"
            evil.mkdir()
            raw_cfg = root / "cfg_link"
            raw_cfg.symlink_to(evil)
            data, cache, state = root / "data", root / "cache", root / "state"
            for d in (data, cache, state):
                d.mkdir()
            rc_sym, doc_sym = _run_migrator(raw_cfg, data, cache, state, "--dry-run")
            self.assertNotEqual(rc_sym, 0)
            self.assertFalse(doc_sym["ok"])

        with tempfile.TemporaryDirectory(prefix="alis-stage2-merge-") as td:
            root = Path(td)
            cfg, data, cache, state = root / "config", root / "data", root / "cache", root / "state"
            for d in (cfg, data, cache, state):
                d.mkdir()
            # Empty residual source dir + existing destination (no compat symlink)
            (data / "alis-companion").mkdir(parents=True)
            (data / "alis-framework/alis-companion/current").mkdir(parents=True)
            # Conflicting file in cache
            (cache / "alis").mkdir()
            (cache / "alis/theme-seeds").mkdir()
            (cache / "alis/theme-seeds/v1.json").write_text('{"old":1}\n', encoding="utf-8")
            (cache / "alis-framework/alis/theme-seeds").mkdir(parents=True)
            (cache / "alis-framework/alis/theme-seeds/v1.json").write_text('{"new":2}\n', encoding="utf-8")
            # Legacy inir-env.fish & kde-material-you-colors-wrapper.sh
            (cfg / "fish/conf.d").mkdir(parents=True)
            (cfg / "fish/conf.d/inir-env.fish").write_text(
                f'set -gx INIR_VENV "{state}/quickshell/.venv"\nset -gx ILLOGICAL_IMPULSE_VIRTUAL_ENV "$INIR_VENV"\n',
                encoding="utf-8",
            )
            (cfg / "matugen/templates/kde").mkdir(parents=True)
            (cfg / "matugen/templates/kde/kde-material-you-colors-wrapper.sh").write_text(
                '#!/usr/bin/env bash\n'
                'XDG_STATE_HOME="${XDG_STATE_HOME:-$HOME/.local/state}"\n'
                'color=$(tr -d \'\\n\' < "$XDG_STATE_HOME/quickshell/user/generated/color.txt")\n'
                'case "$scheme_variant_str" in\n'
                '    scheme-expressive) sv_num=1 ;;\n'
                'esac\n'
                'source "$(eval echo ${ALIS_VENV:-$ILLOGICAL_IMPULSE_VIRTUAL_ENV})/bin/activate"\n',
                encoding="utf-8",
            )
            (state / "quickshell/.venv/bin").mkdir(parents=True)
            (state / "quickshell/.venv/pyvenv.cfg").write_text("home = /usr/bin\n", encoding="utf-8")

            rc_d, doc_d = _run_migrator(cfg, data, cache, state, "--dry-run")
            self.assertEqual(rc_d, 0, doc_d)
            self.assertGreater(doc_d["pendingActions"], 0)
            rc_a, doc_a = _run_migrator(cfg, data, cache, state, "--apply", "--prune-legacy")
            self.assertEqual(rc_a, 0, doc_a)
            self.assertFalse((data / "alis-companion").exists())
            self.assertGreater(len(doc_a["warnings"]), 0)
            self.assertIn("alis-framework/alis/.venv", (cfg / "fish/conf.d/inir-env.fish").read_text())
            wrap = (cfg / "matugen/templates/kde/kde-material-you-colors-wrapper.sh").read_text()
            self.assertNotIn("eval echo", wrap)
            self.assertIn("scheme-gradient", wrap)
            self.assertIn("alis-framework/alis/generated/color.txt", wrap)


if __name__ == "__main__":
    unittest.main(verbosity=2)
