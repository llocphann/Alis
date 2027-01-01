#!/usr/bin/env python3
"""Isolated regression suite for Stage 1 Alis-Framework state unification."""
from __future__ import annotations

import json
import os
from pathlib import Path
import sqlite3
import stat
import subprocess
import sys
import tempfile
import unittest

ALIS_ROOT = Path(__file__).resolve().parents[1]
MIGRATOR = ALIS_ROOT / "scripts" / "lib" / "migrate-state-framework.py"
MIGRATION_SH = ALIS_ROOT / "sdata" / "migrations" / "065-alis-framework-state-unification.sh"
COMP_AQUA = ALIS_ROOT.parent / "Alis-Companion" / "scripts" / "aqua"


def _seed_sqlite_wal(path: Path, table: str, rows: list[tuple[int, str]], *, leave_uncheckpointed: bool = False) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    conn = sqlite3.connect(str(path))
    conn.execute("PRAGMA journal_mode=WAL")
    conn.execute(f"CREATE TABLE IF NOT EXISTS {table} (id INTEGER PRIMARY KEY, val TEXT NOT NULL)")
    if leave_uncheckpointed:
        conn.execute("PRAGMA wal_autocheckpoint=0")
    conn.executemany(f"INSERT INTO {table}(id, val) VALUES(?, ?)", rows)
    conn.commit()
    conn.close()


class StateFrameworkMigrationTests(unittest.TestCase):
    def test_fresh_state_creates_layout_and_compat_symlink(self) -> None:
        with tempfile.TemporaryDirectory(prefix="alis-mig-fresh-") as td:
            root = Path(td)
            state_home = root / "state"
            cfg_home = root / "config"
            cache_home = root / "cache"
            res = subprocess.run(
                [
                    sys.executable,
                    str(MIGRATOR),
                    "--apply",
                    "--state-home", str(state_home),
                    "--config-home", str(cfg_home),
                    "--cache-home", str(cache_home),
                    "--json",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            doc = json.loads(res.stdout)
            self.assertTrue(doc["ok"])
            self.assertEqual(doc["errors"], [])
            fw = state_home / "alis-framework"
            self.assertTrue((fw / "alis").is_dir())
            self.assertTrue((fw / "alis-companion").is_dir())
            self.assertTrue((fw / "alis-intergration" / "planner").is_dir())
            self.assertTrue((fw / "migration-state-v1.json").is_file())
            gen_link = state_home / "quickshell" / "user" / "generated"
            self.assertTrue(gen_link.is_symlink())
            self.assertEqual(os.readlink(gen_link), "../../alis-framework/alis/generated")

    def test_legacy_wal_sqlite_config_secrets_pins_and_idempotency(self) -> None:
        with tempfile.TemporaryDirectory(prefix="alis-mig-legacy-") as td:
            root = Path(td)
            state_home = root / "state"
            cfg_home = root / "config"
            cache_home = root / "cache"

            # 1. Seed WAL SQLite DBs with uncheckpointed transactions
            _seed_sqlite_wal(state_home / "alis/aqua/chat.sqlite3", "msgs", [(1, "hello"), (2, "world")], leave_uncheckpointed=True)
            _seed_sqlite_wal(state_home / "alis/aqua/memory.sqlite3", "memories", [(1, "pref")])
            _seed_sqlite_wal(state_home / "alis/companion/pocket.sqlite3", "items", [(1, "/tmp/a.md")])
            _seed_sqlite_wal(state_home / "alis-companion/agent_runs.sqlite3", "agent_runs", [(1, "ok"), (2, "done"), (3, "run3")])
            _seed_sqlite_wal(state_home / "quickshell/user/nexus_rag.db", "nexus_fts", [(1, "doc")])

            # 2. Seed generated theme, desktop-items, gcal, nexus, clipboard cache, companion pins
            gen_dir = state_home / "quickshell/user/generated"
            gen_dir.mkdir(parents=True, exist_ok=True)
            (gen_dir / "colors.json").write_text('{"primary":"#82c2cf"}\n', encoding="utf-8")
            (state_home / "quickshell/states.json").write_text('{"test":1}\n', encoding="utf-8")
            (state_home / "quickshell/user/desktop-items.json").write_text('{"version":1,"items":{}}\n', encoding="utf-8")
            (state_home / "quickshell/user/google-calendar-tokens.json").write_text('{"refresh_token":"1//test-refresh"}\n', encoding="utf-8")
            (state_home / "quickshell/user/nexus_workspace.json").write_text('{"left":[]}\n', encoding="utf-8")
            (state_home / "alis/native-backend").write_text("rust\n", encoding="utf-8")
            (state_home / "alis/companion/pocket-pins.json").write_text('{"version":1,"paths":["/tmp/a.md"]}\n', encoding="utf-8")
            (cache_home / "alis/clipboard").mkdir(parents=True, exist_ok=True)
            (cache_home / "alis/clipboard/100.dat").write_bytes(b"clip-data")

            # Seed MCP internal symlink + Python venv symlinks & path rewrite test
            mcp_bin = state_home / "alis-companion/mcp/demo-mcp/node_modules/.bin"
            mcp_bin.mkdir(parents=True, exist_ok=True)
            target_js = state_home / "alis-companion/mcp/demo-mcp/node_modules/cli.js"
            target_js.write_text("#!/usr/bin/env node\n", encoding="utf-8")
            os.symlink("../cli.js", mcp_bin / "demo-cli")

            venv_dir = state_home / "alis-companion/mcp/fetch-mcp/venv"
            (venv_dir / "bin").mkdir(parents=True, exist_ok=True)
            (venv_dir / "lib").mkdir(parents=True, exist_ok=True)
            os.symlink("lib", venv_dir / "lib64")
            os.symlink(sys.executable if str(sys.executable).startswith("/usr/bin") else "/usr/bin/python3", venv_dir / "bin/python")
            (venv_dir / "pyvenv.cfg").write_text(f"command = /usr/bin/python3 -m venv {venv_dir}\n", encoding="utf-8")
            entry_bin = venv_dir / "bin/mcp-server-fetch"
            entry_bin.write_text(f"#!{venv_dir}/bin/python\nprint('ok')\n", encoding="utf-8")
            os.chmod(entry_bin, 0o755)
            (state_home / "alis-companion/mcp_servers.json").write_text(
                json.dumps({"servers": [{"name": "fetch-mcp", "command": str(entry_bin)}]}),
                encoding="utf-8",
            )

            # Malicious outside symlink should be skipped safely
            outside = root / "secret_outside.txt"
            outside.write_text("do_not_copy", encoding="utf-8")
            os.symlink(outside, state_home / "quickshell/user/notifications.json")

            # 3. Seed config.json with C1, C3 (GCal secret + PAT pin + safe pin), C5
            (cfg_home / "alis").mkdir(parents=True, exist_ok=True)
            dummy_secret = "GOCSPX-" + "fixtureSecretToken12345"
            dummy_pat = "ghp_" + "fixturePatToken0123456789ABCDEF"
            cfg_obj = {
                "todo": {"backend": "internal", "nexus": {"notePath": "00_Capture/08_Todo/Todo.md", "vaultPath": "/tmp/vault"}},
                "calendar": {"google": {"enable": True, "clientId": "cid-123", "clientSecret": dummy_secret}},
                "clipboard": {"pinned": ["safe pinned snippet", dummy_pat]},
                "integrations": {"alisIntergration": {"nexus": True}},
                "unrelated": {"keep": 42},
            }
            (cfg_home / "alis/config.json").write_text(json.dumps(cfg_obj, indent=4), encoding="utf-8")

            # Dry run must leave disk untouched
            dry = subprocess.run(
                [
                    sys.executable,
                    str(MIGRATOR),
                    "--dry-run",
                    "--unpin-sensitive",
                    "--state-home", str(state_home),
                    "--config-home", str(cfg_home),
                    "--cache-home", str(cache_home),
                    "--json",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            dry_doc = json.loads(dry.stdout)
            self.assertNotIn(dummy_secret, dry.stdout)
            self.assertNotIn(dummy_pat, dry.stdout)
            self.assertFalse((state_home / "alis-framework").exists())
            self.assertEqual(dry_doc["mode"], "dry-run")

            # Apply + unpin-sensitive
            app = subprocess.run(
                [
                    sys.executable,
                    str(MIGRATOR),
                    "--apply",
                    "--unpin-sensitive",
                    "--state-home", str(state_home),
                    "--config-home", str(cfg_home),
                    "--cache-home", str(cache_home),
                    "--json",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            app_doc = json.loads(app.stdout)
            self.assertTrue(app_doc["ok"])
            self.assertEqual(app_doc["errors"], [])
            self.assertNotIn(dummy_secret, app.stdout)
            self.assertNotIn(dummy_pat, app.stdout)

            fw = state_home / "alis-framework"
            # Verify SQLite row counts + 0o600
            for db_rel, tbl, expected_cnt in (
                ("alis-companion/chat.sqlite3", "msgs", 2),
                ("alis-companion/memory.sqlite3", "memories", 1),
                ("alis-companion/pocket.sqlite3", "items", 1),
                ("alis-companion/agent_runs.sqlite3", "agent_runs", 3),
                ("alis-companion/nexus_rag.db", "nexus_fts", 1),
            ):
                dbp = fw / db_rel
                self.assertEqual(stat.S_IMODE(dbp.lstat().st_mode), 0o600)
                c = sqlite3.connect(str(dbp))
                self.assertEqual(c.execute(f"SELECT COUNT(*) FROM {tbl}").fetchone()[0], expected_cnt)
                c.close()

            # Outside symlink skipped
            self.assertFalse((fw / "alis/notifications.json").exists())
            # Only outside symlink warns; internal MCP + venv symlinks/path rewrites must produce zero warnings
            self.assertEqual(len(app_doc["warnings"]), 1, app_doc["warnings"])
            self.assertIn("notifications.json", app_doc["warnings"][0])
            self.assertTrue((fw / "alis-companion/mcp/demo-mcp/node_modules/.bin/demo-cli").is_symlink())
            self.assertTrue((fw / "alis-companion/mcp/fetch-mcp/venv/lib64").is_symlink())
            self.assertTrue((fw / "alis-companion/mcp/fetch-mcp/venv/bin/python").is_symlink())
            migrated_cfg_txt = (fw / "alis-companion/mcp/fetch-mcp/venv/pyvenv.cfg").read_text(encoding="utf-8")
            self.assertIn("alis-framework/alis-companion/mcp/fetch-mcp/venv", migrated_cfg_txt)
            self.assertNotIn(str(state_home / "alis-companion/mcp"), migrated_cfg_txt)
            migrated_entry = (fw / "alis-companion/mcp/fetch-mcp/venv/bin/mcp-server-fetch").read_text(encoding="utf-8")
            self.assertIn("alis-framework/alis-companion/mcp/fetch-mcp/venv/bin/python", migrated_entry)
            migrated_mcp_json = (fw / "alis-companion/mcp_servers.json").read_text(encoding="utf-8")
            self.assertIn("alis-framework/alis-companion/mcp/fetch-mcp/venv/bin/mcp-server-fetch", migrated_mcp_json)
            # Generated symlink + colors.json intact
            gen_link = state_home / "quickshell/user/generated"
            self.assertTrue(gen_link.is_symlink())
            self.assertTrue((gen_link / "colors.json").is_file())
            # Config normalized
            new_cfg = json.loads((cfg_home / "alis/config.json").read_text(encoding="utf-8"))
            self.assertEqual(new_cfg["todo"]["backend"], "nexus")
            self.assertNotIn("notePath", new_cfg["todo"]["nexus"])
            self.assertEqual(new_cfg["calendar"]["google"]["clientSecret"], "")
            self.assertEqual(new_cfg["clipboard"]["pinned"], [])
            self.assertTrue(new_cfg["integrations"]["alisIntergration"]["planner"])
            self.assertTrue(new_cfg["integrations"]["alisIntergration"]["local_music"])
            self.assertEqual(new_cfg["unrelated"]["keep"], 42)
            # Secrets extracted securely to 0o600 files
            creds = fw / "alis-intergration/planner/google-calendar-credentials.json"
            self.assertEqual(stat.S_IMODE(creds.lstat().st_mode), 0o600)
            self.assertEqual(json.loads(creds.read_text(encoding="utf-8"))["client_secret"], dummy_secret)
            pins = fw / "alis/clipboard/pins.json"
            self.assertEqual(stat.S_IMODE(pins.lstat().st_mode), 0o600)
            self.assertEqual(json.loads(pins.read_text(encoding="utf-8")), ["safe pinned snippet"])

            # Mutate destination and re-run to verify idempotent non-clobbering
            c2 = sqlite3.connect(str(fw / "alis-companion/chat.sqlite3"))
            c2.execute("INSERT INTO msgs(id, val) VALUES(3, 'new-post-cutover')")
            c2.commit()
            c2.close()
            app2 = subprocess.run(
                [
                    sys.executable,
                    str(MIGRATOR),
                    "--apply",
                    "--unpin-sensitive",
                    "--state-home", str(state_home),
                    "--config-home", str(cfg_home),
                    "--cache-home", str(cache_home),
                    "--json",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            self.assertTrue(json.loads(app2.stdout)["ok"])
            c3 = sqlite3.connect(str(fw / "alis-companion/chat.sqlite3"))
            self.assertEqual(c3.execute("SELECT COUNT(*) FROM msgs").fetchone()[0], 3)
            c3.close()

    def test_companion_state_paths_runtime_upgrade_and_065_shell(self) -> None:
        if str(COMP_AQUA) not in sys.path:
            sys.path.insert(0, str(COMP_AQUA))
        import state_paths

        with tempfile.TemporaryDirectory(prefix="alis-sp-test-") as td:
            root = Path(td)
            old_xdg = os.environ.get("XDG_STATE_HOME")
            try:
                os.environ["XDG_STATE_HOME"] = str(root)
                legacy_db = root / "alis" / "aqua" / "chat.sqlite3"
                _seed_sqlite_wal(legacy_db, "threads", [(1, "abc")], leave_uncheckpointed=True)
                target = state_paths.resolve_state_file(
                    state_paths.companion_state_dir() / "chat.sqlite3",
                    (state_paths.legacy_aqua_dir() / "chat.sqlite3",),
                    is_sqlite=True,
                )
                self.assertEqual(target, root / "alis-framework" / "alis-companion" / "chat.sqlite3")
                self.assertEqual(stat.S_IMODE(target.lstat().st_mode), 0o600)
                c = sqlite3.connect(str(target))
                self.assertEqual(c.execute("SELECT COUNT(*) FROM threads").fetchone()[0], 1)
                c.close()
            finally:
                if old_xdg is None:
                    os.environ.pop("XDG_STATE_HOME", None)
                else:
                    os.environ["XDG_STATE_HOME"] = old_xdg

        bash_chk = subprocess.run(["bash", "-n", str(MIGRATION_SH)], capture_output=True, text=True)
        self.assertEqual(bash_chk.returncode, 0, bash_chk.stderr)

    def test_prune_legacy_preserves_generated_through_compat_symlink(self) -> None:
        with tempfile.TemporaryDirectory(prefix="alis-mig-prune-") as td:
            root = Path(td)
            state_home = root / "state"
            cfg_home = root / "config"
            cache_home = root / "cache"

            gen_dir = state_home / "quickshell/user/generated"
            nvim_colors = gen_dir / "alis.nvim/colors"
            nvim_colors.mkdir(parents=True, exist_ok=True)
            colors_payload = '{"primary":"#7ec8d6"}\n'
            nvim_payload = "-- alis nvim theme\nreturn {}\n"
            (gen_dir / "colors.json").write_text(colors_payload, encoding="utf-8")
            (nvim_colors / "alis.lua").write_text(nvim_payload, encoding="utf-8")
            (state_home / "quickshell/user/desktop-items.json").write_text('{"version":1,"items":{"a":1}}\n', encoding="utf-8")

            res = subprocess.run(
                [
                    sys.executable,
                    str(MIGRATOR),
                    "--apply",
                    "--prune-legacy",
                    "--state-home", str(state_home),
                    "--config-home", str(cfg_home),
                    "--cache-home", str(cache_home),
                    "--json",
                ],
                capture_output=True,
                text=True,
                check=True,
            )
            doc = json.loads(res.stdout)
            self.assertTrue(doc["ok"])
            self.assertEqual(doc["errors"], [])

            fw = state_home / "alis-framework"
            gen_link = state_home / "quickshell/user/generated"
            self.assertTrue(gen_link.is_symlink())
            self.assertEqual(os.readlink(gen_link), "../../alis-framework/alis/generated")
            self.assertEqual((fw / "alis/generated/colors.json").read_text(encoding="utf-8"), colors_payload)
            self.assertEqual((gen_link / "colors.json").read_text(encoding="utf-8"), colors_payload)
            self.assertEqual((fw / "alis/generated/alis.nvim/colors/alis.lua").read_text(encoding="utf-8"), nvim_payload)
            self.assertEqual((gen_link / "alis.nvim/colors/alis.lua").read_text(encoding="utf-8"), nvim_payload)
            self.assertFalse((state_home / "quickshell/user/desktop-items.json").exists())
            self.assertTrue((fw / "alis/desktop-items.json").is_file())


if __name__ == "__main__":
    unittest.main()
