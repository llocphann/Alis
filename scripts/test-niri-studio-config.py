#!/usr/bin/env python3
"""
Isolated unit & integration tests for the Zero-Code Niri Studio backend
(scripts/lib/niri_studio.py + scripts/niri-config.py + scripts/native-dispatch).

Runs 100% silently in temporary XDG_CONFIG_HOME directories — never touches the
user's real ~/.config/niri/ or live compositor. Validates generated KDL with
real `niri validate` when `niri` is installed on PATH.
"""

from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
NIRI_CONFIG_PY = ROOT / "scripts" / "niri-config.py"
NATIVE_DISPATCH = ROOT / "scripts" / "native-dispatch"
DEFAULTS_NIRI = ROOT / "defaults" / "niri"
HAS_NIRI = shutil.which("niri") is not None


def run_cmd(cmd: list[str], xdg_config: Path, expect_ok: bool = True) -> tuple[int, str, str]:
    env = os.environ.copy()
    env["XDG_CONFIG_HOME"] = str(xdg_config)
    env.pop("WAYLAND_DISPLAY", None)
    env.pop("DISPLAY", None)
    env.pop("NIRI_SOCKET", None)
    proc = subprocess.run(cmd, capture_output=True, text=True, env=env, timeout=20)
    if expect_ok and proc.returncode != 0:
        raise AssertionError(
            f"Command failed (rc={proc.returncode}): {cmd}\nSTDOUT:\n{proc.stdout}\nSTDERR:\n{proc.stderr}"
        )
    return proc.returncode, proc.stdout.strip(), proc.stderr.strip()


def run_studio(xdg_config: Path, *args: str, expect_ok: bool = True, via_dispatch: bool = True) -> tuple[int, dict]:
    cmd = [str(NATIVE_DISPATCH), "niri", *args] if via_dispatch else [sys.executable, str(NIRI_CONFIG_PY), *args]
    rc, out, err = run_cmd(cmd, xdg_config, expect_ok=expect_ok)
    try:
        parsed = json.loads(out) if out else {}
    except Exception as exc:
        raise AssertionError(f"Expected JSON from {cmd}, got:\n{out}\nSTDERR:\n{err}") from exc
    return rc, parsed


def assert_niri_valid(xdg_config: Path, label: str) -> None:
    if not HAS_NIRI:
        return
    cfg = xdg_config / "niri" / "config.kdl"
    proc = subprocess.run(["niri", "validate", "-c", str(cfg)], capture_output=True, text=True, timeout=15)
    if proc.returncode != 0:
        raise AssertionError(f"niri validate failed ({label}):\n{proc.stdout}\n{proc.stderr}")


def copy_defaults(tmpdir: Path) -> Path:
    xdg = tmpdir / "config"
    shutil.copytree(DEFAULTS_NIRI, xdg / "niri")
    return xdg


def test_fresh_modular_defaults() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-niri-studio-fresh-") as td:
        xdg = copy_defaults(Path(td))
        assert_niri_valid(xdg, "initial defaults")

        # Initial read via native-dispatch
        _, data = run_studio(xdg, "get-studio")
        assert data["general"]["prefer_no_csd"] is True, f"Expected prefer_no_csd=True, got {data['general']}"
        assert len(data["config_files"]) >= 8, f"Expected modular files, got {data['config_files']}"
        assert len(data["layer_rules"]) >= 1, f"Expected shipped layer rules, got {data['layer_rules']}"
        assert len(data["env_vars"]) >= 3, f"Expected shipped env vars, got {data['env_vars']}"

        # Core toggles & screenshot-path
        run_studio(xdg, "set-studio", "general.prefer-no-csd", "off")
        _, d = run_studio(xdg, "get-studio")
        assert d["general"]["prefer_no_csd"] is False
        run_studio(xdg, "set-studio", "general.prefer-no-csd", "on")
        _, d = run_studio(xdg, "get-studio")
        assert d["general"]["prefer_no_csd"] is True

        run_studio(xdg, "set-studio", "general.hotkey-overlay.skip-at-startup", "off")
        run_studio(xdg, "set-studio", "general.hotkey-overlay.hide-not-bound", "on")
        run_studio(xdg, "set-studio", "general.clipboard.disable-primary", "on")
        run_studio(xdg, "set-studio", "general.debug.honor-xdg-activation", "off")
        run_studio(xdg, "set-studio", "general.screenshot-path", "~/Pictures/Custom/shot-%Y.png")
        _, d = run_studio(xdg, "get-studio")
        assert d["general"]["hotkey_overlay_skip_at_startup"] is False
        assert d["general"]["hotkey_overlay_hide_not_bound"] is True
        assert d["general"]["disable_primary_clipboard"] is True
        assert d["general"]["honor_xdg_activation"] is False
        assert d["general"]["screenshot_disabled"] is False
        assert d["general"]["screenshot_path"] == "~/Pictures/Custom/shot-%Y.png"
        assert_niri_valid(xdg, "core flags + screenshot path")

        run_studio(xdg, "set-studio", "general.screenshot-path", "__null__")
        _, d = run_studio(xdg, "get-studio")
        assert d["general"]["screenshot_disabled"] is True
        assert_niri_valid(xdg, "screenshot-path null")

        # Input / cursor / hot-corners
        run_studio(xdg, "set-studio", "general.cursor.hide-after-inactive-ms", "3500")
        run_studio(xdg, "set-studio", "general.gestures.hot-corners", "top-left,bottom-right")
        _, d = run_studio(xdg, "get-studio")
        assert d["general"]["cursor_hide_after_inactive_ms"] == 3500
        assert d["general"]["hot_corners_mode"] == "custom"
        assert d["general"]["hot_corners"] == ["top-left", "bottom-right"]
        assert_niri_valid(xdg, "cursor idle + custom hot corners")

        run_studio(xdg, "set-studio", "general.cursor.hide-after-inactive-ms", "0")
        run_studio(xdg, "set-studio", "general.gestures.hot-corners", "off")
        _, d = run_studio(xdg, "get-studio")
        assert d["general"]["cursor_hide_after_inactive_ms"] == 0
        assert d["general"]["hot_corners_mode"] == "off"
        assert_niri_valid(xdg, "cursor idle off + hot corners off")

        run_studio(xdg, "set-studio", "general.gestures.hot-corners", "all")
        _, d = run_studio(xdg, "get-studio")
        assert d["general"]["hot_corners_mode"] == "all"
        assert_niri_valid(xdg, "hot corners all")

        # Overview + Recent Windows + Layout Extras
        run_studio(xdg, "set-studio", "general.overview.workspace-shadow", "off")
        run_studio(xdg, "set-studio", "general.recent-windows.open-delay-ms", "200")
        run_studio(xdg, "set-studio", "general.recent-windows.debounce-ms", "900")
        run_studio(xdg, "set-studio", "general.recent-windows.max-height", "480")
        run_studio(xdg, "set-studio", "general.recent-windows.max-scale", "0.65")
        run_studio(xdg, "set-studio", "layout_extra.border.active-color", "#44aaff")
        run_studio(xdg, "set-studio", "layout_extra.border.inactive-color", "#223344")
        run_studio(xdg, "set-studio", "layout_extra.border.urgent-color", "#ff5566")
        run_studio(xdg, "set-studio", "layout_extra.focus-ring.active-color", "#55cc99")
        run_studio(xdg, "set-studio", "layout_extra.shadow.color", "#00000088")
        run_studio(xdg, "set-studio", "layout_extra.shadow.draw-behind-window", "true")
        run_studio(xdg, "set-studio", "layout_extra.default-column-width", "fixed:1080")
        run_studio(
            xdg,
            "set-studio",
            "layout_extra.preset-column-widths",
            json.dumps([{"mode": "proportion", "value": 0.5}, {"mode": "fixed", "value": 1200}]),
        )
        run_studio(xdg, "set-studio", "layout_extra.tab-indicator.enabled", "on")
        run_studio(xdg, "set-studio", "layout_extra.tab-indicator.hide-when-single-tab", "on")
        run_studio(xdg, "set-studio", "layout_extra.tab-indicator.place-within-column", "on")
        run_studio(xdg, "set-studio", "layout_extra.tab-indicator.position", "top")
        run_studio(xdg, "set-studio", "layout_extra.tab-indicator.width", "6")
        run_studio(xdg, "set-studio", "layout_extra.tab-indicator.gap", "8")
        run_studio(xdg, "set-studio", "layout_extra.tab-indicator.corner-radius", "4")
        _, d = run_studio(xdg, "get-studio")
        assert d["general"]["overview_workspace_shadow"] is False
        assert d["general"]["recent_windows"]["open_delay_ms"] == 200
        assert d["general"]["recent_windows"]["debounce_ms"] == 900
        assert d["general"]["recent_windows"]["max_height"] == 480
        assert abs(d["general"]["recent_windows"]["max_scale"] - 0.65) < 0.01
        assert d["layout_extra"]["border"]["active_color"] == "#44aaff"
        assert d["layout_extra"]["focus_ring"]["active_color"] == "#55cc99"
        assert d["layout_extra"]["shadow"]["color"] == "#00000088"
        assert d["layout_extra"]["shadow"]["draw_behind_window"] is True
        assert d["layout_extra"]["default_column_width"] == {"mode": "fixed", "value": 1080}
        assert len(d["layout_extra"]["preset_column_widths"]) == 2
        assert d["layout_extra"]["preset_column_widths"][1] == {"mode": "fixed", "value": 1200}
        ti = d["layout_extra"]["tab_indicator"]
        assert ti["enabled"] is True and ti["hide_when_single_tab"] is True and ti["place_within_column"] is True
        assert ti["position"] == "top" and ti["width"] == 6 and ti["gap"] == 8 and ti["corner_radius"] == 4
        assert_niri_valid(xdg, "layout extras + tab indicator + recent windows")

        # Default column width auto & proportion
        run_studio(xdg, "set-studio", "layout_extra.default-column-width", "auto")
        _, d = run_studio(xdg, "get-studio")
        assert d["layout_extra"]["default_column_width"]["mode"] == "auto"
        assert_niri_valid(xdg, "default-column-width auto")

        # Global window defaults
        run_studio(xdg, "set-studio", "global_window_defaults.open-maximized", "true")
        run_studio(xdg, "set-studio", "global_window_defaults.open-focused", "false")
        _, d = run_studio(xdg, "get-studio")
        assert d["global_window_defaults"]["open_maximized"] == "true"
        assert d["global_window_defaults"]["open_focused"] == "false"
        assert_niri_valid(xdg, "global window defaults set")

        run_studio(xdg, "set-studio", "global_window_defaults.open-maximized", "unset")
        _, d = run_studio(xdg, "get-studio")
        assert d["global_window_defaults"]["open_maximized"] == "unset"
        assert_niri_valid(xdg, "global window defaults unset")

        # Output extra flags (off + focus-at-startup)
        run_studio(xdg, "set-studio", "output_extra.DP-1.focus-at-startup", "on")
        run_studio(xdg, "set-studio", "output_extra.DP-2.off", "on")
        _, d = run_studio(xdg, "get-studio")
        assert d["outputs_extra"]["DP-1"]["focus_at_startup"] is True
        assert d["outputs_extra"]["DP-2"]["off"] is True
        assert_niri_valid(xdg, "output extras on")

        run_studio(xdg, "set-studio", "output_extra.DP-2.off", "off")
        _, d = run_studio(xdg, "get-studio")
        assert d["outputs_extra"]["DP-2"]["off"] is False
        assert_niri_valid(xdg, "output extras off")

        # Workspaces CRUD + reorder
        run_studio(xdg, "save-workspace", json.dumps({"name": "code", "open_on_output": "DP-1"}))
        run_studio(xdg, "save-workspace", json.dumps({"name": "web", "open_on_output": ""}))
        run_studio(xdg, "save-workspace", json.dumps({"name": "chat", "open_on_output": "HDMI-A-1"}))
        _, d = run_studio(xdg, "get-studio")
        names = [w["name"] for w in d["workspaces"]]
        assert names == ["code", "web", "chat"], f"Unexpected workspaces: {names}"
        assert d["workspaces"][0]["open_on_output"] == "DP-1"
        assert_niri_valid(xdg, "workspaces created")

        # Edit workspace 1 ("web" -> "browser" on DP-2)
        ws1 = d["workspaces"][1]
        run_studio(
            xdg,
            "save-workspace",
            json.dumps({"file": ws1["file"], "index": ws1["index"], "name": "browser", "open_on_output": "DP-2"}),
        )
        # Move workspace 2 ("chat") up by -1
        ws2 = d["workspaces"][2]
        run_studio(xdg, "move-workspace", ws2["file"], str(ws2["index"]), "-1")
        _, d = run_studio(xdg, "get-studio")
        assert [w["name"] for w in d["workspaces"]] == ["code", "chat", "browser"]
        assert d["workspaces"][2]["open_on_output"] == "DP-2"
        assert_niri_valid(xdg, "workspaces edited & moved")

        # Delete first workspace
        ws0 = d["workspaces"][0]
        run_studio(xdg, "delete-workspace", ws0["file"], str(ws0["index"]))
        _, d = run_studio(xdg, "get-studio")
        assert [w["name"] for w in d["workspaces"]] == ["chat", "browser"]
        assert_niri_valid(xdg, "workspace deleted")

        # App Window Rules CRUD + slashdash toggle
        rule_payload = {
            "enabled": True,
            "comment": "Browser on workspace browser",
            "matches": [{"app-id": "^firefox$", "at-startup": "true"}],
            "excludes": [{"title": "^Picture-in-Picture$"}],
            "props": {
                "open_on_workspace": "browser",
                "open_floating": "false",
                "open_maximized": "true",
                "block_out_from": "screencast",
                "opacity": "0.95",
                "geometry_corner_radius": "12",
                "default_column_width_mode": "proportion",
                "default_column_width_value": 0.75,
                "floating_pos_enabled": True,
                "floating_pos_x": 32,
                "floating_pos_y": 48,
                "floating_pos_relative_to": "top-right",
                "border_off": True,
            },
            "extra_lines": [],
        }
        run_studio(xdg, "save-window-rule", json.dumps(rule_payload))
        _, d = run_studio(xdg, "get-studio")
        added_rules = [r for r in d["app_window_rules"] if r["matches"] and r["matches"][0].get("app-id") == "^firefox$"]
        assert len(added_rules) == 1, f"Expected added firefox rule, got {d['app_window_rules']}"
        r0 = added_rules[0]
        assert r0["enabled"] is True
        assert r0["excludes"][0]["title"] == "^Picture-in-Picture$"
        assert r0["props"]["open_on_workspace"] == "browser"
        assert r0["props"]["block_out_from"] == "screencast"
        assert r0["props"]["border_off"] is True
        assert r0["props"]["floating_pos_enabled"] is True and r0["props"]["floating_pos_x"] == 32
        assert_niri_valid(xdg, "window rule added")

        # Toggle OFF (slashdash) then ON
        run_studio(xdg, "toggle-window-rule", r0["file"], str(r0["index"]))
        _, d = run_studio(xdg, "get-studio")
        toggled_r = [r for r in d["app_window_rules"] if r["file"] == r0["file"] and r["index"] == r0["index"]][0]
        assert toggled_r["enabled"] is False
        assert_niri_valid(xdg, "window rule slashdashed off")

        run_studio(xdg, "toggle-window-rule", r0["file"], str(r0["index"]))
        _, d = run_studio(xdg, "get-studio")
        toggled_r = [r for r in d["app_window_rules"] if r["file"] == r0["file"] and r["index"] == r0["index"]][0]
        assert toggled_r["enabled"] is True
        assert_niri_valid(xdg, "window rule re-enabled")

        # Whole-number floats (opacity 0.0 / 1.0, proportion 1.0) must emit decimal points for Niri KDL
        run_studio(xdg, "set-studio", "layout_extra.default-column-width", "proportion:1.00")
        assert_niri_valid(xdg, "default-column-width proportion 1.0")
        run_studio(
            xdg,
            "set-studio",
            "layout_extra.preset-column-widths",
            json.dumps([{"mode": "proportion", "value": 0.5}, {"mode": "proportion", "value": 1.0}, {"mode": "fixed", "value": 960}]),
        )
        assert_niri_valid(xdg, "preset-column-widths includes 1.0")
        zero_op_rule = {
            "enabled": True,
            "comment": "Zero opacity + full proportion window rule",
            "matches": [{"app-id": "^xembedsniproxy$"}],
            "excludes": [],
            "props": {
                "opacity": "0.0",
                "default_column_width_mode": "proportion",
                "default_column_width_value": 1.0,
                "open_maximized_to_edges": "true",
            },
            "extra_lines": [],
        }
        run_studio(xdg, "save-window-rule", json.dumps(zero_op_rule))
        assert_niri_valid(xdg, "window rule with opacity 0.0 and proportion 1.0")

        # Delete window rule
        run_studio(xdg, "delete-window-rule", r0["file"], str(r0["index"]))
        _, d = run_studio(xdg, "get-studio")
        assert not [r for r in d["app_window_rules"] if r["matches"] and r["matches"][0].get("app-id") == "^firefox$"]
        assert_niri_valid(xdg, "window rule deleted")

        # Layer Rules CRUD + toggle
        run_studio(
            xdg,
            "save-layer-rule",
            json.dumps(
                {
                    "enabled": True,
                    "comment": "Hide notifications in capture",
                    "namespace": "^notifications$",
                    "place_within_backdrop": "false",
                    "opacity": "1.0",
                    "geometry_corner_radius": "14",
                    "block_out_from": "screen-capture",
                    "shadow_off": True,
                }
            ),
        )
        _, d = run_studio(xdg, "get-studio")
        lrs = [lr for lr in d["layer_rules"] if lr["namespace"] == "^notifications$"]
        assert len(lrs) == 1 and lrs[0]["block_out_from"] == "screen-capture" and lrs[0]["shadow_off"] is True and lrs[0]["opacity"] == "1.0"
        assert_niri_valid(xdg, "layer rule added with opacity 1.0")

        run_studio(xdg, "toggle-layer-rule", lrs[0]["file"], str(lrs[0]["index"]))
        _, d = run_studio(xdg, "get-studio")
        lr_off = [lr for lr in d["layer_rules"] if lr["file"] == lrs[0]["file"] and lr["index"] == lrs[0]["index"]][0]
        assert lr_off["enabled"] is False
        assert_niri_valid(xdg, "layer rule slashdashed off")

        run_studio(xdg, "delete-layer-rule", lrs[0]["file"], str(lrs[0]["index"]))
        _, d = run_studio(xdg, "get-studio")
        assert not [lr for lr in d["layer_rules"] if lr["namespace"] == "^notifications$"]
        assert_niri_valid(xdg, "layer rule deleted")

        # Environment Variables CRUD + unset null + toggle
        run_studio(xdg, "save-env", json.dumps({"key": "MY_STUDIO_VAR", "value": "wayland", "unset": False, "enabled": True}))
        run_studio(xdg, "save-env", json.dumps({"key": "UNSET_THIS_VAR", "value": "", "unset": True, "enabled": True}))
        _, d = run_studio(xdg, "get-studio")
        ev1 = [e for e in d["env_vars"] if e["key"] == "MY_STUDIO_VAR"][0]
        ev2 = [e for e in d["env_vars"] if e["key"] == "UNSET_THIS_VAR"][0]
        assert ev1["value"] == "wayland" and ev1["enabled"] is True and ev1["unset"] is False
        assert ev2["unset"] is True and ev2["enabled"] is True
        assert_niri_valid(xdg, "env vars added")

        run_studio(xdg, "toggle-env", ev1["file"], str(ev1["block_index"]), str(ev1["line_index"]))
        _, d = run_studio(xdg, "get-studio")
        ev1_off = [e for e in d["env_vars"] if e["key"] == "MY_STUDIO_VAR"][0]
        assert ev1_off["enabled"] is False
        assert_niri_valid(xdg, "env var toggled off")

        run_studio(
            xdg,
            "save-env",
            json.dumps(
                {
                    "file": ev1_off["file"],
                    "block_index": ev1_off["block_index"],
                    "line_index": ev1_off["line_index"],
                    "key": "MY_STUDIO_VAR",
                    "value": "updated",
                    "unset": False,
                    "enabled": True,
                }
            ),
        )
        _, d = run_studio(xdg, "get-studio")
        ev1_upd = [e for e in d["env_vars"] if e["key"] == "MY_STUDIO_VAR"][0]
        assert ev1_upd["value"] == "updated" and ev1_upd["enabled"] is True
        assert_niri_valid(xdg, "env var edited")

        run_studio(xdg, "delete-env", ev2["file"], str(ev2["block_index"]), str(ev2["line_index"]))
        run_studio(xdg, "delete-env", ev1_upd["file"], str(ev1_upd["block_index"]), str(ev1_upd["line_index"]))
        _, d = run_studio(xdg, "get-studio")
        assert not [e for e in d["env_vars"] if e["key"] in ("MY_STUDIO_VAR", "UNSET_THIS_VAR")]
        assert_niri_valid(xdg, "env vars deleted")

        # Negative / Security / Rollback checks
        layout_file = xdg / "niri" / "config.d" / "20-layout-and-overview.kdl"
        before_bytes = layout_file.read_bytes()
        rc, err = run_studio(xdg, "set-studio", "layout_extra.border.active-color", "not-a-color", expect_ok=False)
        assert rc != 0 and "error" in err
        assert layout_file.read_bytes() == before_bytes, "Invalid write must leave bytes untouched"

        rc, err = run_studio(xdg, "set-studio", "layout_extra.preset-column-widths", "[]", expect_ok=False)
        assert rc != 0 and "error" in err

        rc, err = run_studio(xdg, "save-env", json.dumps({"key": "123INVALID", "value": "x"}), expect_ok=False)
        assert rc != 0 and "error" in err

        rc, err = run_studio(xdg, "delete-workspace", "../../etc/passwd", "0", expect_ok=False)
        assert rc != 0 and "error" in err

        rc, err = run_studio(xdg, "toggle-window-rule", "../outside.kdl", "0", expect_ok=False)
        assert rc != 0 and "error" in err

        rc, err = run_studio(xdg, "delete-env", "../../etc/passwd", "0", "0", expect_ok=False)
        assert rc != 0 and "error" in err


def test_legacy_user_extra_preservation() -> None:
    """Verify real-world 90-user-extra.kdl configs with custom comments, multi-match rules,
    excludes, workspaces, and outputs are read and edited non-destructively."""
    with tempfile.TemporaryDirectory(prefix="alis-niri-studio-legacy-") as td:
        xdg = copy_defaults(Path(td))
        user_extra = xdg / "niri" / "config.d" / "90-user-extra.kdl"
        user_extra.write_text(
            """// Owner custom header comment — must survive every edit!
workspace "1"
workspace "2"
workspace "3"

output "eDP-1" {
    scale 1.25
    focus-at-startup
}

// Global override in 90-user-extra.kdl
window-rule {
    open-maximized true
    open-focused true
}

// Multi-match + exclude + extra KDL directive rule
window-rule {
    match app-id=r#"^org\\.example\\.SyncApp$"#
    match app-id=r#"^sync-helper$"# title=r#"^Upload$"#
    exclude title=r#"^Main Window$"#
    open-floating true
    min-width 320
}
""",
            encoding="utf-8",
        )
        assert_niri_valid(xdg, "legacy user-extra initial")

        _, d = run_studio(xdg, "get-studio")
        assert [w["name"] for w in d["workspaces"]] == ["1", "2", "3"]
        assert d["global_window_defaults"]["open_maximized"] == "true"
        assert d["global_window_defaults"]["open_focused"] == "true"
        assert d["outputs_extra"]["eDP-1"]["focus_at_startup"] is True

        sync_rules = [
            r for r in d["app_window_rules"]
            if r["matches"] and r["matches"][0].get("app-id") == r"^org\.example\.SyncApp$"
        ]
        assert len(sync_rules) == 1
        sr = sync_rules[0]
        assert len(sr["matches"]) == 2
        assert len(sr["excludes"]) == 1 and sr["excludes"][0]["title"] == "^Main Window$"
        assert sr["extra_lines"] == ["min-width 320"]

        # Edit global open-maximized to false: must update 90-user-extra.kdl (not shadowed!)
        run_studio(xdg, "set-studio", "global_window_defaults.open-maximized", "false")
        _, d = run_studio(xdg, "get-studio")
        assert d["global_window_defaults"]["open_maximized"] == "false"

        # Edit the multi-match rule (add opacity=0.92) while preserving matches[1], excludes, extra_lines, and comments
        edited_payload = {
            "file": sr["file"],
            "index": sr["index"],
            "enabled": sr["enabled"],
            "matches": sr["matches"],
            "excludes": sr["excludes"],
            "props": {**sr["props"], "opacity": "0.92"},
            "extra_lines": sr["extra_lines"],
        }
        run_studio(xdg, "save-window-rule", json.dumps(edited_payload))
        _, d = run_studio(xdg, "get-studio")
        sr2 = [
            r for r in d["app_window_rules"]
            if r["matches"] and r["matches"][0].get("app-id") == r"^org\.example\.SyncApp$"
        ][0]
        assert len(sr2["matches"]) == 2
        assert sr2["matches"][1]["app-id"] == "^sync-helper$"
        assert sr2["excludes"][0]["title"] == "^Main Window$"
        assert sr2["extra_lines"] == ["min-width 320"]
        assert sr2["props"]["opacity"] == "0.92"

        final_text = user_extra.read_text(encoding="utf-8")
        assert "// Owner custom header comment — must survive every edit!" in final_text
        assert 'scale 1.25' in final_text
        assert 'workspace "1"' in final_text
        assert_niri_valid(xdg, "legacy user-extra after edits")


def test_monolithic_single_file_config() -> None:
    """Verify Studio works cleanly on a monolithic single-file config.kdl without config.d/,
    and that layout border/shadow edits NEVER leak into earlier window-rule border/shadow blocks."""
    with tempfile.TemporaryDirectory(prefix="alis-niri-studio-mono-") as td:
        xdg = Path(td) / "config"
        niri_dir = xdg / "niri"
        niri_dir.mkdir(parents=True)
        cfg = niri_dir / "config.kdl"
        cfg.write_text(
            """// Single-file user Niri config
window-rule {
    match app-id="^xembedsniproxy$"
    border { off; }
    shadow { off; }
}

input {
    keyboard {
        xkb { layout "us"; }
    }
}

layout {
    gaps 12
}
""",
            encoding="utf-8",
        )
        assert_niri_valid(xdg, "monolithic initial")

        run_studio(xdg, "set-studio", "general.prefer-no-csd", "on")
        run_studio(xdg, "set-studio", "layout_extra.border.active-color", "#ff5500")
        run_studio(xdg, "set-studio", "layout_extra.shadow.color", "#112233aa")
        run_studio(xdg, "set-studio", "layout_extra.default-column-width", "proportion:0.5")
        run_studio(xdg, "save-workspace", json.dumps({"name": "main", "open_on_output": ""}))
        run_studio(
            xdg,
            "save-window-rule",
            json.dumps(
                {
                    "matches": [{"app-id": "^foot$"}],
                    "props": {"open_floating": "true"},
                }
            ),
        )
        run_studio(xdg, "save-layer-rule", json.dumps({"namespace": "^waybar$", "opacity": "0.95"}))
        run_studio(xdg, "save-env", json.dumps({"key": "QT_QPA_PLATFORM", "value": "wayland"}))

        _, d = run_studio(xdg, "get-studio")
        assert d["config_files"] == ["config.kdl"]
        assert d["general"]["prefer_no_csd"] is True
        assert d["layout_extra"]["border"]["active_color"] == "#ff5500"
        assert d["layout_extra"]["shadow"]["color"] == "#112233aa"
        assert d["workspaces"][0]["name"] == "main"
        assert any(r["matches"] and r["matches"][0].get("app-id") == "^foot$" for r in d["app_window_rules"])
        assert d["layer_rules"][0]["namespace"] == "^waybar$"
        assert d["env_vars"][0]["key"] == "QT_QPA_PLATFORM"
        final_mono = cfg.read_text(encoding="utf-8")
        assert "// Single-file user Niri config" in final_mono
        assert "border { off; }" in final_mono and "shadow { off; }" in final_mono, (
            f"Layout edit corrupted window-rule block:\n{final_mono}"
        )
        assert_niri_valid(xdg, "monolithic after full studio writes")


def test_override_shadowing_and_kdl_edge_cases() -> None:
    """Verify 90-user-extra.kdl overrides never shadow set-studio, raw strings with
    embedded quotes & braces parse cleanly, block comments are ignored, multi-match
    layer rules & comments survive edits, dot output names work, and invalid inputs
    always return structured JSON errors."""
    with tempfile.TemporaryDirectory(prefix="alis-niri-studio-edge-") as td:
        xdg = copy_defaults(Path(td))
        user_extra = xdg / "niri" / "config.d" / "90-user-extra.kdl"
        user_extra.write_text(
            r'''prefer-no-csd
screenshot-path "~/custom.png"
layout {
    border {
        active-color "#111111"
    }
    default-column-width { proportion 0.8; }
    tab-indicator { off; }
}
gestures {
    hot-corners { off; }
}
overview {
    workspace-shadow { off; }
}
cursor {
    hide-after-inactive-ms 5000
}
// Initial note
window-rule {
    match title=r#"foo \{ "bar" baz"#
    /* open-maximized true */
    open-floating true
    opacity 0.85
    geometry-corner-radius 12.5
}
layer-rule {
    match namespace="^layer-one$"
    match namespace="^layer-two$" at-startup=true
    place-within-backdrop true
}
''',
            encoding="utf-8",
        )
        assert_niri_valid(xdg, "edge cases initial")

        # 1. All overridden keys must take effect across 90-user-extra.kdl
        run_studio(xdg, "set-studio", "general.prefer-no-csd", "off")
        run_studio(xdg, "set-studio", "general.screenshot-path", "~/updated.png")
        run_studio(xdg, "set-studio", "layout_extra.border.active-color", "#22aaff")
        run_studio(xdg, "set-studio", "layout_extra.default-column-width", "proportion:0.5")
        run_studio(xdg, "set-studio", "layout_extra.tab-indicator.enabled", "on")
        run_studio(xdg, "set-studio", "general.gestures.hot-corners", "all")
        run_studio(xdg, "set-studio", "general.overview.workspace-shadow", "on")
        run_studio(xdg, "set-studio", "general.cursor.hide-after-inactive-ms", "0")
        run_studio(xdg, "set-studio", "output_extra.Dell Inc. U2720Q.focus-at-startup", "on")
        assert_niri_valid(xdg, "edge overrides applied")

        _, d = run_studio(xdg, "get-studio")
        assert d["general"]["prefer_no_csd"] is False
        assert d["general"]["screenshot_path"] == "~/updated.png"
        assert d["layout_extra"]["border"]["active_color"] == "#22aaff"
        assert d["layout_extra"]["default_column_width"] == {"mode": "proportion", "value": 0.5}
        assert d["layout_extra"]["tab_indicator"]["enabled"] is True
        assert d["general"]["hot_corners_mode"] == "all"
        assert d["general"]["overview_workspace_shadow"] is True
        assert d["general"]["cursor_hide_after_inactive_ms"] == 0
        assert d["outputs_extra"]["Dell Inc. U2720Q"]["focus_at_startup"] is True

        # 2. Raw string with quote + brace + block comment + comment edit + fractional radius
        wr = [r for r in d["app_window_rules"] if r["file"] == "config.d/90-user-extra.kdl"][0]
        assert wr["matches"][0]["title"] == r'foo \{ "bar" baz'
        assert wr["props"]["open_floating"] == "true" and wr["props"]["opacity"] == "0.85"
        assert wr["props"]["open_maximized"] == "unset"
        assert wr["props"]["geometry_corner_radius"] == "12.5"
        assert wr["comment"] == "Initial note"
        assert wr["extra_lines"] == []

        run_studio(xdg, "save-window-rule", json.dumps({**wr, "comment": "Updated note"}))
        assert_niri_valid(xdg, "window rule comment edited")
        _, d2 = run_studio(xdg, "get-studio")
        wr2 = [r for r in d2["app_window_rules"] if r["file"] == "config.d/90-user-extra.kdl"][0]
        assert wr2["comment"] == "Updated note"
        assert wr2["props"]["geometry_corner_radius"] == "12.5"

        # 3. Multi-match layer rule + at-startup preserved on edit
        lr = [r for r in d2["layer_rules"] if r["file"] == "config.d/90-user-extra.kdl"][0]
        assert len(lr["matches"]) == 2
        assert lr["matches"][0]["namespace"] == "^layer-one$"
        assert lr["matches"][1]["namespace"] == "^layer-two$" and lr["matches"][1]["at-startup"] == "true"
        run_studio(xdg, "save-layer-rule", json.dumps({**lr, "opacity": "0.9", "comment": "Dual layer"}))
        assert_niri_valid(xdg, "multi-match layer rule edited")
        _, d3 = run_studio(xdg, "get-studio")
        lr2 = [r for r in d3["layer_rules"] if r["file"] == "config.d/90-user-extra.kdl"][0]
        assert len(lr2["matches"]) == 2 and lr2["opacity"] == "0.9" and lr2["comment"] == "Dual layer"

        # 4. Invalid inputs return clean JSON errors with zero tracebacks
        for bad_args in (
            ("save-window-rule", json.dumps({"matches": [{"app-id": "^x$"}], "props": {"opacity": "abc"}})),
            ("save-window-rule", json.dumps({"matches": [], "props": {"open_floating": "true"}})),
            ("set-studio", "layout_extra.border.active-color", "#12345"),
            ("delete-workspace", "config.kdl", "notanint"),
            ("delete-env", "config.kdl", "0", "bad"),
        ):
            rc, parsed = run_studio(xdg, *bad_args, expect_ok=False)
            assert rc != 0 and "error" in parsed, f"Expected JSON error for {bad_args}, got rc={rc} {parsed}"


def main() -> int:
    test_fresh_modular_defaults()
    print("PASS: test_fresh_modular_defaults" + (" (with real niri validate)" if HAS_NIRI else " (niri absent)"))
    test_legacy_user_extra_preservation()
    print("PASS: test_legacy_user_extra_preservation" + (" (with real niri validate)" if HAS_NIRI else ""))
    test_monolithic_single_file_config()
    print("PASS: test_monolithic_single_file_config" + (" (with real niri validate)" if HAS_NIRI else ""))
    test_override_shadowing_and_kdl_edge_cases()
    print("PASS: test_override_shadowing_and_kdl_edge_cases" + (" (with real niri validate)" if HAS_NIRI else ""))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
