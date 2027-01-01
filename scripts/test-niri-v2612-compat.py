#!/usr/bin/env python3
"""100% Silent regression suite for Niri v26.12 compatibility (keeping v26.04 parity).

Covers:
1. RegionSelection.qml activeWorkspaceId + windowRegions output/active-workspace/bounds filtering.
2. Fullscreen click-outside backdrops (ContextMenu, StyledPopup, ShellIiPanelsImpl dualSidebarBackdrop)
   in private nested Niri with real wl_pointer clicks verifying Overlay promotion and mask punch-outs.
3. KDL v26.12 parser/writer/Studio parity across alis-native, niri-config.py, parse_niri_keybinds.py,
   niri_studio.py, and brand-niri-runtime-paths.py:
   - nested press { ... } / release { ... } bind blocks
   - bare modifier triggers (Mod, Super_L, Alt_L)
   - include optional=true "..."
   - multiple open-on-output fallback lines (workspace & window-rule)
   - block-out-from ... kind="hide" (window-rule & layer-rule)
   - variable-refresh-rate "fullscreen-only" (outputs & window-rules)
   - custom-shader path="..."
4. capture-windows.sh conditional -n false guard for Niri >= 26.12 vs < 26.12.
"""
from __future__ import annotations

import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from native_test_session import private_wayland
from native_wayland_input import native_input

ROOT = Path(__file__).resolve().parents[1]
NATIVE_BIN = ROOT / "native" / "bin" / "alis-native"
NIRI_CONFIG_PY = ROOT / "scripts" / "niri-config.py"
PARSE_KEYBINDS_PY = ROOT / "scripts" / "parse_niri_keybinds.py"
BRAND_PATHS_PY = ROOT / "scripts" / "brand-niri-runtime-paths.py"
CAPTURE_WINDOWS_SH = ROOT / "scripts" / "capture-windows.sh"


def fail(msg: str) -> None:
    print(f"NIRI_V2612_COMPAT_FAIL: {msg}", file=sys.stderr)
    raise SystemExit(1)


def _env_for_config(xdg_cfg: Path, mock_bin: Path | None = None) -> dict[str, str]:
    env = dict(os.environ)
    env["XDG_CONFIG_HOME"] = str(xdg_cfg)
    env["ALIS_NIRI_SKIP_RELOAD"] = "1"
    env.pop("NIRI_SOCKET", None)
    if mock_bin is not None:
        env["PATH"] = f"{mock_bin}:{env.get('PATH', '')}"
    return env


def _run_both_niri(xdg_cfg: Path, args: list[str], *, check_parity: bool = True, mock_bin: Path | None = None) -> dict:
    env = _env_for_config(xdg_cfg, mock_bin=mock_bin)
    py_proc = subprocess.run(
        ["python3", str(NIRI_CONFIG_PY), *args],
        capture_output=True, text=True, env=env, timeout=15,
    )
    if py_proc.returncode != 0:
        fail(f"niri-config.py {args} failed ({py_proc.returncode}): {py_proc.stdout} {py_proc.stderr}")
    py_data = json.loads(py_proc.stdout)

    if NATIVE_BIN.exists():
        rs_proc = subprocess.run(
            [str(NATIVE_BIN), "niri", *args],
            capture_output=True, text=True, env=env, timeout=15,
        )
        if rs_proc.returncode != 0:
            fail(f"alis-native niri {args} failed ({rs_proc.returncode}): {rs_proc.stdout} {rs_proc.stderr}")
        rs_data = json.loads(rs_proc.stdout)
        if check_parity and py_data != rs_data:
            fail(f"Rust/Python mismatch for {args}:\n  py={py_data}\n  rs={rs_data}")
    return py_data


def _load_niri_config_mod():
    spec = importlib.util.spec_from_file_location("niri_config_mod", str(NIRI_CONFIG_PY))
    mod = importlib.util.module_from_spec(spec)
    assert spec and spec.loader
    spec.loader.exec_module(mod)
    return mod


def test_kdl_parsers_and_studio() -> None:
    niri_cfg_mod = _load_niri_config_mod()

    # 1. include optional=true, nested press/release binds, bare modifiers, multi fallback outputs,
    #    block-out-from kind="hide", vrr "fullscreen-only", custom-shader path="..."
    with tempfile.TemporaryDirectory(prefix="alis-niri-v2612-kdl-") as td:
        xdg = Path(td)
        cfg_dir = xdg / "niri"
        conf_d = cfg_dir / "config.d"
        conf_d.mkdir(parents=True, exist_ok=True)
        (cfg_dir / "shaders").mkdir(parents=True, exist_ok=True)
        (cfg_dir / "shaders" / "open.glsl").write_text("vec4 open_color(vec3 p) { return vec4(1.0); }\n")

        (cfg_dir / "config.kdl").write_text(
            'prefer-no-csd\n'
            'include "config.d/15-outputs.kdl"\n'
            'include optional=true "config.d/30-window-rules.kdl"\n'
            'include "config.d/60-animations.kdl" optional=true;\n'
            'include optional=true "config.d/70-binds.kdl" // inline comment\n'
            'include optional=true "config.d/80-layer-rules.kdl"\n'
            'include optional=true "config.d/90-user-extra.kdl"\n'
            'include optional=true "config.d/99-does-not-exist.kdl"\n',
            encoding="utf-8",
        )
        (conf_d / "15-outputs.kdl").write_text(
            'output "DP-1" {\n'
            '    mode "2560x1440@144.000"\n'
            '    scale 1.0\n'
            '    variable-refresh-rate "fullscreen-only"\n'
            '}\n'
            'output "eDP-1" {\n'
            '    mode "1920x1080@60.000"\n'
            '    variable-refresh-rate on-demand=true\n'
            '}\n',
            encoding="utf-8",
        )
        (conf_d / "60-animations.kdl").write_text(
            'animations {\n'
            '    slowdown 1.25\n'
            '    window-open {\n'
            '        duration-ms 220; custom-shader path="shaders/{braces};open.glsl"\n'
            '        curve "ease-out-quad"\n'
            '    }\n'
            '    window-close {\n'
            '        duration-ms 180\n'
            '        curve "ease-out-quad"\n'
            '    }\n'
            '}\n',
            encoding="utf-8",
        )
        (conf_d / "70-binds.kdl").write_text(
            'binds {\n'
            '    Mod+T hotkey-overlay-title="Open {Term}" { spawn "kitty"; }\n'
            '    Mod {\n'
            '        press {\n'
            '            toggle-overview;\n'
            '        }\n'
            '\n'
            '        release {\n'
            '            spawn "notify-send" "mod released";\n'
            '        }\n'
            '    }\n'
            '    Super_L repeat=false { spawn "qs" "-c" "alis" "ipc" "call" "overview" "toggle"; }\n'
            '    Alt_L { press { /* nothing */ }; release { close-window; }; }\n'
            '    Mod+Q { close-window; }\n'
            '}\n',
            encoding="utf-8",
        )
        (conf_d / "30-window-rules.kdl").write_text(
            'workspace "code" { open-on-output "DP-1"; open-on-output "HDMI-A-1"; open-on-output "eDP-1"; }\n'
            '\n'
            '// Keep secret windows hidden\n'
            'window-rule {\n'
            '    match app-id="org.keepassxc.KeePassXC"\n'
            '    open-on-output "DP-1"; open-on-output "eDP-1";\n'
            '    block-out-from "screencast" kind="hide"\n'
            '    variable-refresh-rate "fullscreen-only"\n'
            '}\n',
            encoding="utf-8",
        )
        (conf_d / "80-layer-rules.kdl").write_text(
            '// Hide notifications\n'
            'layer-rule {\n'
            '    match namespace="^notifications$"\n'
            '    block-out-from kind="hide" "screen-capture"\n'
            '    shadow { off; }\n'
            '}\n',
            encoding="utf-8",
        )

        # A. brand-niri-runtime-paths --dry-run tolerates optional=true (and missing optional files)
        brand_res = subprocess.run(
            ["python3", str(BRAND_PATHS_PY), "--dry-run"],
            capture_output=True, text=True, env=_env_for_config(xdg), timeout=10,
        )
        if brand_res.returncode != 0:
            fail(f"brand-niri-runtime-paths failed on optional=true includes: {brand_res.stdout} {brand_res.stderr}")

        # B. read_vrr_modes & persist-output VRR "fullscreen-only" parity
        prev_xdg = os.environ.get("XDG_CONFIG_HOME")
        os.environ["XDG_CONFIG_HOME"] = str(xdg)
        try:
            vrr = niri_cfg_mod.read_vrr_modes()
            assert vrr == {"DP-1": "fullscreen-only", "eDP-1": "on-demand"}, f"Unexpected vrr modes: {vrr}"
        finally:
            if prev_xdg is None:
                os.environ.pop("XDG_CONFIG_HOME", None)
            else:
                os.environ["XDG_CONFIG_HOME"] = prev_xdg

        # Test persist-output round-trip for fullscreen-only -> off -> fullscreen-only on both Rust & Python
        # Use a schema-lenient validator shim for synthetic v26.12 syntax while Niri 26.04 is installed locally
        mock_bin = xdg / "mock-niri-bin"
        mock_bin.mkdir(parents=True, exist_ok=True)
        shim_niri = mock_bin / "niri"
        shim_niri.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
        shim_niri.chmod(0o755)

        env = _env_for_config(xdg, mock_bin=mock_bin)
        orig_outputs = (conf_d / "15-outputs.kdl").read_text()
        subprocess.run(["python3", str(NIRI_CONFIG_PY), "persist-output", "DP-1", "vrr=off"], check=True, env=env)
        py_after_off = (conf_d / "15-outputs.kdl").read_text()
        subprocess.run(["python3", str(NIRI_CONFIG_PY), "persist-output", "DP-1", "vrr=fullscreen-only"], check=True, env=env)
        py_after_fs = (conf_d / "15-outputs.kdl").read_text()
        assert 'variable-refresh-rate "fullscreen-only"' in py_after_fs

        if NATIVE_BIN.exists():
            (conf_d / "15-outputs.kdl").write_text(orig_outputs)
            subprocess.run([str(NATIVE_BIN), "niri", "persist-output", "DP-1", "vrr=off"], check=True, env=env)
            rs_after_off = (conf_d / "15-outputs.kdl").read_text()
            subprocess.run([str(NATIVE_BIN), "niri", "persist-output", "DP-1", "vrr=fullscreen-only"], check=True, env=env)
            rs_after_fs = (conf_d / "15-outputs.kdl").read_text()
            if rs_after_off != py_after_off or rs_after_fs != py_after_fs:
                fail(f"persist-output fullscreen-only parity mismatch:\npy={py_after_fs}\nrs={rs_after_fs}")

        # C. custom-shader path="..." animations read & non-corrupting edits (both Rust & Python)
        anim = _run_both_niri(xdg, ["get-animations"], mock_bin=mock_bin)
        assert anim["window_transition"] == "custom", f"Expected custom window_transition: {anim}"
        assert anim["slowdown"] == 1.25
        assert anim["types"]["window-open"]["duration_ms"] == 220

        _run_both_niri(xdg, ["set", "animations", "slowdown", "1.5"], check_parity=False, mock_bin=mock_bin)
        anim_after = _run_both_niri(xdg, ["get-animations"], mock_bin=mock_bin)
        assert anim_after["slowdown"] == 1.5
        assert anim_after["window_transition"] == "custom"
        assert 'custom-shader path="shaders/{braces};open.glsl"' in (conf_d / "60-animations.kdl").read_text()

        # D. get-binds / set-bind / remove-bind across Rust & Python + parse_niri_keybinds.py
        binds_res = _run_both_niri(xdg, ["get-binds"], mock_bin=mock_bin)
        combos = [b["key_combo"] for b in binds_res["binds"]]
        assert combos == ["Mod+T", "Mod", "Super_L", "Alt_L", "Mod+Q"], f"Unexpected parsed combos (press/release leak or dropped title brace?): {combos}"
        alt_bind = next(b for b in binds_res["binds"] if b["key_combo"] == "Alt_L")
        assert alt_bind["description"] == "Close window" and alt_bind["category"] == "Window Management", alt_bind
        assert "press" not in combos and "release" not in combos

        pk_proc = subprocess.run(
            ["python3", str(PARSE_KEYBINDS_PY), str(cfg_dir / "config.kdl")],
            capture_output=True, text=True, env=env, timeout=10,
        )
        assert pk_proc.returncode == 0, pk_proc.stderr
        pk_json = json.loads(pk_proc.stdout)
        pk_entries = [kb for cat in pk_json["children"] for g in cat["children"] for kb in g["keybinds"]]
        pk_keys = [kb["key"] for kb in pk_entries]
        assert "T" in pk_keys and "Mod" in pk_keys and "Super_L" in pk_keys and "Alt_L" in pk_keys and "Q" in pk_keys, f"parse_niri_keybinds keys={pk_keys}"
        assert any(kb["key"] == "Alt_L" and kb["comment"] == "Close window" for kb in pk_entries), pk_entries
        assert "press" not in pk_keys and "release" not in pk_keys, f"parse_niri_keybinds leaked press/release: {pk_keys}"

        # Parity test removing & restoring multi-line nested `Mod { press { ... } release { ... } }`
        orig_binds = (conf_d / "70-binds.kdl").read_text()
        subprocess.run(["python3", str(NIRI_CONFIG_PY), "remove-bind", "Mod"], check=True, env=env)
        py_rm = (conf_d / "70-binds.kdl").read_text()
        subprocess.run(["python3", str(NIRI_CONFIG_PY), "set-bind", "Mod", "press { toggle-overview; }"], check=True, env=env)
        py_set = (conf_d / "70-binds.kdl").read_text()
        assert "Mod { press { toggle-overview; }; }" in py_set, py_set

        if NATIVE_BIN.exists():
            (conf_d / "70-binds.kdl").write_text(orig_binds)
            subprocess.run([str(NATIVE_BIN), "niri", "remove-bind", "Mod"], check=True, env=env)
            rs_rm = (conf_d / "70-binds.kdl").read_text()
            subprocess.run([str(NATIVE_BIN), "niri", "set-bind", "Mod", "press { toggle-overview; }"], check=True, env=env)
            rs_set = (conf_d / "70-binds.kdl").read_text()
            if rs_rm != py_rm or rs_set != py_set:
                fail(f"nested press/release bind edit parity mismatch:\npy_set={py_set}\nrs_set={rs_set}")

        # Verify commented nested bind is cleanly recognized as 1 commented entry and restorable
        (conf_d / "70-binds.kdl").write_text(py_rm)
        commented_binds = _run_both_niri(xdg, ["get-binds"])
        mod_entries = [b for b in commented_binds["binds"] if b["key_combo"] == "Mod"]
        assert len(mod_entries) == 1 and mod_entries[0]["commented"] is True, f"Broken commented nested bind: {commented_binds}"
        assert all(b["key_combo"] not in ("press", "release") for b in commented_binds["binds"])

        # E. Studio get-studio / save-workspace / save-window-rule / save-layer-rule
        studio_res = subprocess.run(
            ["python3", str(NIRI_CONFIG_PY), "get-studio"],
            capture_output=True, text=True, env=env, timeout=15,
        )
        assert studio_res.returncode == 0, studio_res.stderr
        studio = json.loads(studio_res.stdout)

        ws = studio["workspaces"][0]
        assert ws["open_on_output"] == "DP-1", ws
        assert ws["open_on_outputs"] == ["DP-1", "HDMI-A-1", "eDP-1"], ws
        assert 'open-on-output "HDMI-A-1"' in ws["extra_lines"] and 'open-on-output "eDP-1"' in ws["extra_lines"], ws

        # Edit primary output -> fallback monitors stay intact and non-duplicated
        subprocess.run(
            ["python3", str(NIRI_CONFIG_PY), "save-workspace", json.dumps({
                "file": ws["file"], "index": ws["index"], "name": "code",
                "open_on_output": "HDMI-A-1", "extra_lines": ws["extra_lines"],
            })],
            check=True, env=env,
        )
        studio2 = json.loads(subprocess.check_output(["python3", str(NIRI_CONFIG_PY), "get-studio"], env=env, text=True))
        ws2 = studio2["workspaces"][0]
        assert ws2["open_on_outputs"] == ["HDMI-A-1", "eDP-1"], f"Duplicate or lost fallback output: {ws2}"

        wr = studio["app_window_rules"][0]
        assert wr["props"]["open_on_output"] == "DP-1", wr
        assert wr["props"]["open_on_outputs"] == ["DP-1", "eDP-1"], wr
        assert wr["props"]["block_out_from"] == "screencast", wr
        assert wr["props"]["block_out_from_kind"] == "hide", wr
        assert wr["props"]["variable_refresh_rate"] == "fullscreen-only", wr
        assert not any("block-out-from" in line for line in wr["extra_lines"]), wr["extra_lines"]

        # Re-save window rule keeping kind="hide" & "fullscreen-only" (including when block_out_from_kind omitted!)
        wr_props = dict(wr["props"])
        wr_props.pop("block_out_from_kind", None)
        wr_props["opacity"] = "0.95"
        subprocess.run(
            ["python3", str(NIRI_CONFIG_PY), "save-window-rule", json.dumps({
                "file": wr["file"], "index": wr["index"], "enabled": True,
                "comment": wr["comment"], "matches": wr["matches"], "excludes": wr["excludes"],
                "props": wr_props, "extra_lines": wr["extra_lines"],
            })],
            check=True, env=env,
        )
        wr_kdl = (conf_d / "30-window-rules.kdl").read_text()
        assert wr_kdl.count("block-out-from") == 1, f"Duplicate block-out-from:\n{wr_kdl}"
        assert 'block-out-from "screencast" kind="hide"' in wr_kdl, wr_kdl
        assert 'variable-refresh-rate "fullscreen-only"' in wr_kdl, wr_kdl
        assert 'open-on-output "DP-1"' in wr_kdl and 'open-on-output "eDP-1"' in wr_kdl, wr_kdl

        lr = studio["layer_rules"][0]
        assert lr["block_out_from"] == "screen-capture" and lr["block_out_from_kind"] == "hide", lr
        subprocess.run(
            ["python3", str(NIRI_CONFIG_PY), "save-layer-rule", json.dumps({
                "file": lr["file"], "index": lr["index"], "enabled": True,
                "comment": lr["comment"], "matches": lr["matches"], "excludes": lr["excludes"],
                "place_within_backdrop": lr["place_within_backdrop"],
                "opacity": "0.9", "geometry_corner_radius": lr["geometry_corner_radius"],
                "block_out_from": lr["block_out_from"], "block_out_from_kind": lr["block_out_from_kind"],
                "shadow_off": lr["shadow_off"], "extra_lines": lr["extra_lines"],
            })],
            check=True, env=env,
        )
        lr_kdl = (conf_d / "80-layer-rules.kdl").read_text()
        assert lr_kdl.count("block-out-from") == 1, lr_kdl
        assert 'block-out-from "screen-capture" kind="hide"' in lr_kdl, lr_kdl

        # Validate v26.04 defaults still pass real `/usr/bin/niri validate` if available
        real_niri = shutil.which("niri")
        if real_niri:
            v2604_dir = xdg / "v2604" / "niri"
            shutil.copytree(ROOT / "defaults" / "niri", v2604_dir)
            val = subprocess.run([real_niri, "validate", "-c", str(v2604_dir / "config.kdl")], capture_output=True, text=True)
            assert val.returncode == 0, f"defaults/niri failed niri validate: {val.stdout} {val.stderr}"

    print("PASS: KDL v26.12 syntax, parity, Studio, and keybind parser checks")


def test_capture_windows_version_guard() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-capture-ver-") as td:
        d = Path(td)
        mock_bin = d / "mock-bin"
        mock_bin.mkdir()
        log_file = d / "args.log"
        mock_niri = mock_bin / "niri"
        mock_niri.write_text(
            '#!/usr/bin/env bash\n'
            'set -euo pipefail\n'
            'if [[ "${1:-}" == "--version" ]]; then\n'
            '  printf "%s\\n" "$FAKE_NIRI_VERSION"\n'
            '  exit 0\n'
            'fi\n'
            'if [[ "${1:-}" == "msg" && "${2:-}" == "-j" && "${3:-}" == "workspaces" ]]; then\n'
            '  printf \'[{"id":1,"is_active":true}]\\n\'\n'
            '  exit 0\n'
            'fi\n'
            'if [[ "${1:-}" == "msg" && "${2:-}" == "-j" && "${3:-}" == "windows" ]]; then\n'
            '  printf \'[{"id":42,"workspace_id":1}]\\n\'\n'
            '  exit 0\n'
            'fi\n'
            'if [[ "${1:-}" == "msg" && "${2:-}" == "action" && "${3:-}" == "screenshot-window" ]]; then\n'
            '  printf "%s\\n" "$*" >> "$LOG_FILE"\n'
            '  out=""\n'
            '  shift 3\n'
            '  while [[ $# -gt 0 ]]; do\n'
            '    if [[ "$1" == "--path" ]]; then out="$2"; shift 2; else shift; fi\n'
            '  done\n'
            '  printf "PNGDATA" > "$out"\n'
            '  exit 0\n'
            'fi\n'
            'exit 1\n',
            encoding="utf-8",
        )
        mock_niri.chmod(0o755)
        mock_dispatch = mock_bin / "native-dispatch"
        mock_dispatch.write_text("#!/usr/bin/env bash\nexit 0\n", encoding="utf-8")
        mock_dispatch.chmod(0o755)

        patched_cap = d / "capture-windows.sh"
        raw = CAPTURE_WINDOWS_SH.read_text(encoding="utf-8")
        patched = raw.replace('niri_bin="/usr/bin/niri"', f'niri_bin="{mock_niri}"')
        patched = patched.replace('native_dispatch="$SCRIPT_DIR/native-dispatch"', f'native_dispatch="{mock_dispatch}"')
        assert patched != raw
        patched_cap.write_text(patched, encoding="utf-8")
        patched_cap.chmod(0o755)

        cases = [
            ("niri 26.04 (v26.04-modified)", False),
            ("niri 26.11 (v26.11)", False),
            ("niri 26.12 (v26.12.0)", True),
            ("niri 27.0 (v27.0)", True),
        ]
        for ver_str, expect_flag in cases:
            log_file.unlink(missing_ok=True)
            env = dict(os.environ, XDG_CACHE_HOME=str(d / "cache"), FAKE_NIRI_VERSION=ver_str, LOG_FILE=str(log_file))
            proc = subprocess.run(["bash", str(patched_cap), "42"], capture_output=True, text=True, env=env, timeout=15)
            assert proc.returncode == 0, f"capture-windows failed for {ver_str}: {proc.stderr}"
            recorded = log_file.read_text(encoding="utf-8").strip()
            has_flag = "-n false" in recorded
            if has_flag != expect_flag:
                fail(f"Version {ver_str}: expected -n false={expect_flag}, got args={recorded!r}")

    print("PASS: capture-windows.sh -n false version gate (26.04 / 26.11 / 26.12 / 27.0)")


def test_region_and_fullscreen_backdrops_runtime() -> None:
    if shutil.which("qs") is None or shutil.which("dbus-run-session") is None:
        print("SKIP: Quickshell unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-v2612-rt-", ignore_cleanup_errors=True) as td:
        folder = Path(td)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            src = ROOT / entry
            if src.exists():
                (folder / entry).symlink_to(src)

        (folder / "shell.qml").write_text(r'''
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.bar
import qs.modules.regionSelector
import qs.modules.ii

ShellRoot {
    id: root
    property int insidePopupClicks: 0
    property int insideLatePopupClicks: 0
    property int insideAbyssClicks: 0
    property int insideSidebarClicks: 0
    property int overlayMenuActions: 0
    property int topMenuActions: 0
    property bool popupPinned: false
    property bool latePopupPinned: false
    property bool latePopupBackdropArmed: false
    property bool abyssPinned: false
    property bool forceFakeFullscreen: false

    Component.onCompleted: Quickshell.watchFiles = false

    function applyFakeFullscreen(enabled: bool): void {
        root.forceFakeFullscreen = enabled
        const screenName = String(barHost.screen?.name ?? "")
        if (!screenName) return
        NiriService.outputs = { [screenName]: { logical: { width: barHost.screen.width, height: barHost.screen.height } } }
        if (enabled) {
            NiriService.workspaces = { 1: { id: 1, idx: 1, output: screenName, is_active: true, is_focused: true, active_window_id: 99 } }
            NiriService.allWorkspaces = [NiriService.workspaces[1]]
            NiriService.windows = [{ id: 99, workspace_id: 1, is_focused: true, layout: { window_size: [barHost.screen.width, barHost.screen.height] } }]
        } else {
            NiriService.workspaces = { 1: { id: 1, idx: 1, output: screenName, is_active: true, is_focused: true, active_window_id: 98 } }
            NiriService.allWorkspaces = [NiriService.workspaces[1]]
            NiriService.windows = [{ id: 98, workspace_id: 1, is_focused: true, layout: { window_size: [600, 400] } }]
        }
    }

    Connections {
        target: NiriService
        function onWindowsChanged(): void {
            if (root.forceFakeFullscreen && NiriService.windows.length === 0)
                Qt.callLater(() => root.applyFakeFullscreen(true))
        }
    }

    // Dummy host window on Top (like non-fullscreen Bar / ScreenEdges) for StyledPopup & Top-layer ContextMenu
    PanelWindow {
        id: barHost
        anchors { top: true; left: true; right: true }
        implicitHeight: 40
        color: "#223344"
        exclusiveZone: 0
        WlrLayershell.layer: WlrLayer.Top
        WlrLayershell.namespace: "probe:bar-host"
        Item { id: anchorItem; x: 100; y: 5; width: 100; height: 30 }
        Item { id: ctxAnchor; x: 400; y: 5; width: 40; height: 30 }
    }

    // Overlay-layer host (like Niri Bar / Dock / SidebarHost) for Overlay ContextMenu & late-armed StyledPopup
    PanelWindow {
        id: overlayHost
        anchors { top: true; left: true; right: true }
        implicitHeight: 40
        color: "transparent"
        exclusiveZone: 0
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "probe:overlay-host"
        mask: Region { item: overlayCtxAnchor }
        Item { id: overlayCtxAnchor; x: 240; y: 5; width: 60; height: 30 }
        Item { id: latePopupAnchor; x: 920; y: 5; width: 60; height: 30 }
    }

    // Mock AbyssPerimeter Overlay surface + controller for testing StyledPopup _liquidController !== null path
    PanelWindow {
        id: abyssHost
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        exclusiveZone: 0
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "probe:abyss-host"
        visible: root.abyssPinned
        mask: Region { x: 600; y: 60; width: 260; height: 160 }
        QtObject {
            id: mockLiquidController
            property var inputBounds: [Qt.rect(600, 60, 260, 160)]
            property bool sharedEdgeHoverEnabled: false
            property bool sharedEdgeHoverActive: false
            property bool hoverInteractionsSuppressed: false
            property var hoveredPopup: null
            function claimPopupHover(p): void {}
            function releasePopupHover(p): void {}
            function cancelHoverSurfaceClose(id): void {}
        }
        Item {
            id: abyssAnchor
            x: 600; y: 0; width: 80; height: 30
            property var liquidController: mockLiquidController
        }
        Rectangle {
            x: 600; y: 60; width: 260; height: 160; color: "#2d4c5c"
            MouseArea {
                anchors.fill: parent
                onClicked: root.insideAbyssClicks++
            }
        }
    }

    // Simulated SidebarHost surface on Overlay matching dualSidebarBackdrop cutout
    PanelWindow {
        id: simSidebarOverlay
        visible: GlobalStates.sidebarLeftOpen
        anchors { top: true; bottom: true; left: true; right: true }
        color: "transparent"
        exclusiveZone: 0
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.namespace: "probe:sim-sidebar"
        mask: Region { x: 0; y: 120; width: 280; height: 480 }
        Rectangle {
            x: 0; y: 120; width: 280; height: 480; color: "#334455"
            MouseArea {
                anchors.fill: parent
                onClicked: root.insideSidebarClicks++
            }
        }
    }

    // Simulated ShellIiPanelsImpl dualSidebarBackdrop contract using real GlobalStates & GameMode
    PanelWindow {
        id: dualSidebarBackdrop
        readonly property string _screenName: String(dualSidebarBackdrop.screen?.name ?? "")
        readonly property bool leftPresented: GlobalStates.sidebarLeftOpen
        readonly property bool rightPresented: GlobalStates.sidebarRightOpen
        readonly property bool fullscreenOnScreen:
            dualSidebarBackdrop._screenName.length > 0
            && GameMode.hasFullscreenOnOutput(dualSidebarBackdrop._screenName)
        readonly property bool anyPresented: leftPresented || rightPresented
        readonly property rect leftSidebarCutout:
            dualSidebarBackdrop.fullscreenOnScreen && dualSidebarBackdrop.anyPresented
                ? GlobalStates.sidebarInputBounds("left", dualSidebarBackdrop._screenName)
                : Qt.rect(0, 0, 0, 0)
        visible: leftPresented || rightPresented
        color: Qt.rgba(0, 0, 0, 1/255)
        exclusiveZone: 0
        exclusionMode: dualSidebarBackdrop.fullscreenOnScreen ? ExclusionMode.Ignore : ExclusionMode.Normal
        WlrLayershell.layer: dualSidebarBackdrop.fullscreenOnScreen ? WlrLayer.Overlay : WlrLayer.Top
        WlrLayershell.namespace: "quickshell:dualSidebarBackdrop"
        anchors { top: true; bottom: true; left: true; right: true }
        Item { id: emptyDualSidebarMask; width: 0; height: 0 }
        mask: Region {
            Region { item: dualSidebarBackdrop.anyPresented ? dualSidebarBackdropArea : emptyDualSidebarMask }
            Region {
                x: dualSidebarBackdrop.leftSidebarCutout.x
                y: dualSidebarBackdrop.leftSidebarCutout.y
                width: dualSidebarBackdrop.leftSidebarCutout.width
                height: dualSidebarBackdrop.leftSidebarCutout.height
                intersection: Intersection.Subtract
            }
        }
        MouseArea {
            id: dualSidebarBackdropArea
            anchors.fill: parent
            enabled: dualSidebarBackdrop.anyPresented
            onClicked: {
                if (dualSidebarBackdrop.leftPresented)
                    GlobalStates.closeSidebarLeft()
            }
        }
    }

    StyledPopup {
        id: testPopup
        hoverTarget: anchorItem
        hoverActivates: false
        alternativeVisibleCondition: root.popupPinned
        onRequestClose: root.popupPinned = false
        closeOnOutsideClick: true
        outsideClickBackdropBelowPopup: true
        Rectangle {
            implicitWidth: 260
            implicitHeight: 160
            color: "#3b5260"
            MouseArea {
                anchors.fill: parent
                onClicked: root.insidePopupClicks++
            }
        }
    }

    StyledPopup {
        id: latePopup
        hoverTarget: latePopupAnchor
        hoverActivates: false
        alternativeVisibleCondition: root.latePopupPinned
        closeOnOutsideClick: root.latePopupBackdropArmed
        onRequestClose: { root.latePopupPinned = false; root.latePopupBackdropArmed = false }
        Rectangle {
            implicitWidth: 220
            implicitHeight: 140
            color: "#3b6052"
            MouseArea {
                anchors.fill: parent
                onClicked: root.insideLatePopupClicks++
            }
        }
    }

    StyledPopup {
        id: abyssPopup
        hoverTarget: abyssAnchor
        hoverActivates: false
        alternativeVisibleCondition: root.abyssPinned
        onRequestClose: root.abyssPinned = false
        closeOnOutsideClick: true
        Rectangle { implicitWidth: 180; implicitHeight: 90 }
    }

    ContextMenu {
        id: testContextMenu
        anchorItem: ctxAnchor
        cursorAnchorWindow: barHost
        cursorSlide: true
        popupAbove: false
        closeOnOutsideClick: true
        closeOnHoverLost: false
        model: [{ text: "Top Action", action: () => root.topMenuActions++ }]
    }

    ContextMenu {
        id: overlayContextMenu
        anchorItem: overlayCtxAnchor
        cursorAnchorWindow: overlayHost
        cursorSlide: true
        popupAbove: false
        closeOnOutsideClick: true
        closeOnHoverLost: false
        model: [{ text: "Overlay Action", action: () => root.overlayMenuActions++ }]
    }

    Loader {
        id: regionLoader
        active: true
        sourceComponent: RegionSelection {
            visible: false
            screen: barHost.screen
            width: 1280
            height: 800
            onVisibleChanged: {
                if (visible)
                    visible = false
            }
        }
    }

    IpcHandler {
        target: "compatProbe"
        function verifyRegion(): string {
            const screenName = String(barHost.screen?.name ?? "")
            NiriService.outputs = { [screenName]: { logical: { width: 1280, height: 800 } }, "DP-9": { logical: { width: 1920, height: 1080 } } }
            NiriService.workspaces = {
                10: { id: 10, idx: 1, output: screenName, is_active: true, is_focused: false, active_window_id: 1 },
                11: { id: 11, idx: 2, output: screenName, is_active: false, is_focused: false, active_window_id: 2 },
                20: { id: 20, idx: 1, output: "DP-9", is_active: true, is_focused: true, active_window_id: 3 }
            }
            NiriService.allWorkspaces = [
                NiriService.workspaces[10],
                NiriService.workspaces[11],
                NiriService.workspaces[20]
            ]
            // Deliberately set focusedWorkspaceIndex=2 (pointing to DP-9 ws 20, NOT ws 10!)
            NiriService.focusedWorkspaceIndex = 2
            NiriService.focusedWorkspaceId = "20"
            NiriService.windows = [
                // Active on this screen
                { id: 1, workspace_id: 10, app_id: "active-on-screen", title: "Visible", layout: { tile_pos_in_workspace_view: [100, 60], tile_size: [500, 400] } },
                // Partial offscreen on this screen (must remain selectable)
                { id: 4, workspace_id: 10, app_id: "partial-visible", title: "Partial", layout: { tile_pos_in_workspace_view: [-150, 80], tile_size: [300, 400] } },
                // Completely scrolled off left on active ws (must be filtered out)
                { id: 5, workspace_id: 10, app_id: "scrolled-off", title: "Offscreen", layout: { tile_pos_in_workspace_view: [-700, 60], tile_size: [500, 400] } },
                // v26.12 inactive workspace populates tile_pos_in_workspace_view globally (must be filtered out)
                { id: 2, workspace_id: 11, app_id: "inactive-ws-leak", title: "Inactive", layout: { tile_pos_in_workspace_view: [200, 100], tile_size: [600, 500] } },
                // v26.12 other output window (must be filtered out)
                { id: 3, workspace_id: 20, app_id: "other-output-leak", title: "OtherOut", layout: { tile_pos_in_workspace_view: [120, 120], tile_size: [700, 500] } },
                // null workspace_id trap (Number(null) === 0)
                { id: 6, workspace_id: null, app_id: "null-ws", title: "NullWs", layout: { tile_pos_in_workspace_view: [10, 10], tile_size: [100, 100] } }
            ]
            const regionSel = regionLoader.item
            const apps = []
            let partialRect = null
            for (let i = 0; i < regionSel.windowRegions.length; ++i) {
                const r = regionSel.windowRegions[i]
                apps.push(r.class)
                if (r.class === "partial-visible")
                    partialRect = { at: r.at, size: r.size }
            }
            const res = JSON.stringify({
                screenName: screenName,
                activeWorkspaceId: regionSel.activeWorkspaceId,
                apps: apps,
                partialRect: partialRect
            })
            regionLoader.active = false
            return res
        }

        function setFullscreen(enabled: bool): void {
            root.applyFakeFullscreen(enabled)
        }

        function openPopup(): void { root.popupPinned = true }
        function closePopup(): void { root.popupPinned = false }
        function openLatePopup(): void { root.latePopupBackdropArmed = false; root.latePopupPinned = true }
        function armLatePopupBackdrop(): void { root.latePopupBackdropArmed = true }
        function openAbyssPopup(): void { root.abyssPinned = true }
        function openMenu(): void { testContextMenu.requestOpenAt(400, 40) }
        function closeMenu(): void { testContextMenu.close() }
        function openOverlayMenu(): void { overlayContextMenu.requestOpenAt(240, 40) }
        function closeOverlayMenu(): void { overlayContextMenu.close() }
        function openSidebar(): void {
            const screenName = String(barHost.screen?.name ?? "")
            GlobalStates.setSidebarInputBounds("left", screenName, Qt.rect(0, 120, 280, 480))
            GlobalStates.sidebarLeftOpen = true
        }
        function snapshot(): string {
            const screenName = String(barHost.screen?.name ?? "")
            const bd = testPopup._clickOutsideBackdropObject
            const lbd = latePopup._clickOutsideBackdropObject
            const abd = abyssPopup._clickOutsideBackdropObject
            function findCtxLayer(menuLoader) {
                if (!menuLoader.item) return -1
                const lists = [menuLoader.item.data, menuLoader.item.resources]
                for (let li = 0; li < lists.length; ++li) {
                    const arr = lists[li]
                    if (!arr) continue
                    for (let i = 0; i < arr.length; ++i) {
                        const obj = arr[i]
                        if (obj && obj.WlrLayershell && obj.WlrLayershell.namespace === "quickshell:contextMenuBackdrop")
                            return Number(obj.WlrLayershell.layer)
                    }
                }
                return -1
            }
            const rect = testPopup.presentationWindow ? testPopup.presentationWindow.connectedBodyRect : Qt.rect(0,0,0,0)
            const lrect = latePopup.presentationWindow ? latePopup.presentationWindow.connectedBodyRect : Qt.rect(0,0,0,0)
            return JSON.stringify({
                w: barHost.screen?.width ?? 0,
                h: barHost.screen?.height ?? 0,
                fullscreen: screenName.length > 0 ? GameMode.hasFullscreenOnOutput(screenName) : false,
                popupOpen: testPopup.requestedVisible,
                popupBackdropLayer: Number(bd.WlrLayershell.layer),
                popupBackdropHasMask: bd.mask !== null,
                popupRect: [rect.x, rect.y, rect.width, rect.height],
                insidePopupClicks: root.insidePopupClicks,
                latePopupOpen: latePopup.requestedVisible,
                latePopupBackdropLayer: Number(lbd.WlrLayershell.layer),
                latePopupBackdropHasMask: lbd.mask !== null,
                latePopupRect: [lrect.x, lrect.y, lrect.width, lrect.height],
                insideLatePopupClicks: root.insideLatePopupClicks,
                abyssOpen: abyssPopup.requestedVisible,
                abyssBackdropLayer: Number(abd.WlrLayershell.layer),
                abyssBackdropHasMask: abd.mask !== null,
                insideAbyssClicks: root.insideAbyssClicks,
                ctxLayer: findCtxLayer(testContextMenu),
                topMenuActive: testContextMenu.active,
                topMenuSize: testContextMenu.item ? [testContextMenu.item.width, testContextMenu.item.height] : null,
                topMenuActions: root.topMenuActions,
                overlayCtxLayer: findCtxLayer(overlayContextMenu),
                overlayMenuActive: overlayContextMenu.active,
                overlayMenuSize: overlayContextMenu.item ? [overlayContextMenu.item.width, overlayContextMenu.item.height] : null,
                overlayMenuActions: root.overlayMenuActions,
                sidebarOpen: GlobalStates.sidebarLeftOpen,
                sidebarBackdropLayer: Number(dualSidebarBackdrop.WlrLayershell.layer),
                insideSidebarClicks: root.insideSidebarClicks,
                layerTop: Number(WlrLayer.Top),
                layerOverlay: Number(WlrLayer.Overlay)
            })
        }
        function quit(): void { Qt.quit() }
    }
}
''', encoding="utf-8")

        with private_wayland(folder, need_niri=True) as wl_env:
            if not wl_env:
                print("SKIP: private nested Niri unavailable")
                return

            cfg_dir = folder / "config" / "illogical-impulse"
            cfg_dir.mkdir(parents=True, exist_ok=True)
            cfg = json.loads((ROOT / "defaults" / "config.json").read_text())
            cfg["panelFamily"] = "ii"
            (cfg_dir / "config.json").write_text(json.dumps(cfg))

            log = folder / "compat-runtime.log"
            with log.open("wb") as stream:
                proc = subprocess.Popen(
                    ["dbus-run-session", "--", "qs", "-p", str(folder), "--no-color"],
                    env=dict(wl_env, QT_QPA_PLATFORM="wayland", LC_ALL="C.UTF-8"),
                    stdout=stream, stderr=subprocess.STDOUT, start_new_session=True,
                )

            def ipc(method: str, *args: str) -> str:
                r = subprocess.run(
                    ["qs", "-p", str(folder), "ipc", "call", "compatProbe", method, *args],
                    env=wl_env, capture_output=True, text=True, timeout=5,
                )
                if r.returncode != 0:
                    raise RuntimeError(f"ipc {method} failed: {r.stderr}")
                return r.stdout.strip()

            try:
                snap = None
                for _ in range(50):
                    time.sleep(0.15)
                    try:
                        snap = json.loads(ipc("snapshot"))
                        if snap["w"] > 500:
                            break
                    except Exception:
                        pass
                assert snap and snap["w"] > 500, f"Panel failed to configure: {snap}"

                # 1. Verify RegionSelection activeWorkspaceId + windowRegions filtering + visible viewport clamping
                reg = json.loads(ipc("verifyRegion"))
                assert reg["activeWorkspaceId"] == 10, f"Expected activeWorkspaceId=10 (not index 2), got: {reg}"
                assert reg["apps"] == ["active-on-screen", "partial-visible"], f"Unexpected filtered windows: {reg}"
                assert reg["partialRect"] == {"at": [0, 80], "size": [150, 400]}, f"Expected clamped visible bounds: {reg}"

                # 2. Verify non-fullscreen layering (must keep WlrLayer.Top and null mask)
                ipc("setFullscreen", "false")
                ipc("openPopup")
                ipc("openMenu")
                time.sleep(0.25)
                s_norm = json.loads(ipc("snapshot"))
                assert s_norm["fullscreen"] is False
                assert s_norm["popupBackdropLayer"] == s_norm["layerTop"], f"Non-FS popup backdrop must stay Top: {s_norm}"
                assert s_norm["popupBackdropHasMask"] is False
                assert s_norm["ctxLayer"] == s_norm["layerTop"], f"Non-FS ContextMenu backdrop must stay Top: {s_norm}"
                ipc("openOverlayMenu")
                time.sleep(0.25)
                s_norm_ov = json.loads(ipc("snapshot"))
                assert s_norm_ov["overlayCtxLayer"] == s_norm_ov["layerTop"], f"Non-FS Overlay-parent ContextMenu backdrop must stay Top: {s_norm_ov}"

                # 3. Verify fullscreen layering + real wl_pointer click-inside vs click-outside
                ipc("closePopup")
                ipc("closeOverlayMenu")
                time.sleep(0.3)
                ipc("setFullscreen", "true")
                ipc("openMenu")
                time.sleep(0.3)
                s_fs_top = json.loads(ipc("snapshot"))
                assert s_fs_top["fullscreen"] is True
                # Top-parent ContextMenu must NOT promote its backdrop to Overlay (otherwise backdrop covers Top xdg_popup!)
                assert s_fs_top["ctxLayer"] == s_fs_top["layerTop"], f"Top-parent ContextMenu must stay Top: {s_fs_top}"

                w, h = s_fs_top["w"], s_fs_top["h"]

                with native_input(folder, wl_env) as pointer:
                    assert pointer is not None, "native_input unavailable"
                    # Top-parent ContextMenu inside click still executes action (not stolen by backdrop)
                    tmw, tmh = s_fs_top["topMenuSize"]
                    pointer.move(400 + tmw / 2, 40 + tmh / 2, w, h)
                    time.sleep(0.05)
                    pointer.click()
                    time.sleep(0.25)
                    after_top_menu = json.loads(ipc("snapshot"))
                    assert after_top_menu["topMenuActions"] == 1 and after_top_menu["topMenuActive"] is False, f"Top ContextMenu click failed: {after_top_menu}"

                    # Overlay-parent ContextMenu promotes to Overlay in fullscreen AND both inside action & outside dismiss work!
                    ipc("openOverlayMenu")
                    time.sleep(0.35)
                    s_fs_ov = json.loads(ipc("snapshot"))
                    assert s_fs_ov["overlayCtxLayer"] == s_fs_ov["layerOverlay"], f"FS Overlay-parent ContextMenu must promote to Overlay: {s_fs_ov}"
                    omw, omh = s_fs_ov["overlayMenuSize"]
                    pointer.move(240 + omw / 2, 40 + omh / 2, w, h)
                    time.sleep(0.05)
                    pointer.click()
                    time.sleep(0.25)
                    after_ov_in = json.loads(ipc("snapshot"))
                    assert after_ov_in["overlayMenuActions"] == 1 and after_ov_in["overlayMenuActive"] is False, f"Overlay ContextMenu inside click failed: {after_ov_in}"

                    ipc("openOverlayMenu")
                    time.sleep(0.35)
                    pointer.move(w - 60, h - 60, w, h)
                    time.sleep(0.05)
                    pointer.click()
                    time.sleep(0.25)
                    after_ov_out = json.loads(ipc("snapshot"))
                    assert after_ov_out["overlayMenuActive"] is False and after_ov_out["overlayMenuActions"] == 1, f"Overlay ContextMenu outside click failed: {after_ov_out}"

                    # StyledPopup with outsideClickBackdropBelowPopup=false where closeOnOutsideClick arms AFTER popupWindow mapped:
                    # cutout mask prevents Overlay backdrop from swallowing inside clicks!
                    ipc("openLatePopup")
                    time.sleep(0.3)
                    ipc("armLatePopupBackdrop")
                    time.sleep(0.2)
                    s_late = json.loads(ipc("snapshot"))
                    assert s_late["latePopupBackdropLayer"] == s_late["layerOverlay"] and s_late["latePopupBackdropHasMask"] is True, s_late
                    lpx, lpy, lpw, lph = s_late["latePopupRect"]
                    pointer.move(lpx + lpw / 2, lpy + lph / 2, w, h)
                    time.sleep(0.05)
                    pointer.click()
                    time.sleep(0.25)
                    after_late_in = json.loads(ipc("snapshot"))
                    assert after_late_in["insideLatePopupClicks"] == 1 and after_late_in["latePopupOpen"] is True, f"Late-armed Overlay backdrop swallowed inside click: {after_late_in}"
                    pointer.move(50, h - 50, w, h)
                    time.sleep(0.05)
                    pointer.click()
                    time.sleep(0.25)
                    after_late_out = json.loads(ipc("snapshot"))
                    assert after_late_out["latePopupOpen"] is False, f"Late-armed Overlay backdrop outside click failed: {after_late_out}"

                    # Reopen StyledPopup in fullscreen and verify Overlay backdrop + mask cutout
                    ipc("openPopup")
                    time.sleep(0.3)
                    s_fs_pop = json.loads(ipc("snapshot"))
                    assert s_fs_pop["popupOpen"] is True
                    assert s_fs_pop["popupBackdropLayer"] == s_fs_pop["layerOverlay"], f"FS StyledPopup backdrop must promote to Overlay: {s_fs_pop}"
                    assert s_fs_pop["popupBackdropHasMask"] is True, f"FS StyledPopup Overlay backdrop must have cutout mask: {s_fs_pop}"
                    px, py, pw, ph = s_fs_pop["popupRect"]
                    assert pw > 100 and ph > 50, f"Invalid popup body rect: {s_fs_pop}"

                    # Click inside StyledPopup -> passes through Overlay backdrop mask hole to popup!
                    pointer.move(px + pw / 2, py + ph / 2, w, h)
                    time.sleep(0.05)
                    pointer.click()
                    time.sleep(0.2)
                    after_in = json.loads(ipc("snapshot"))
                    assert after_in["insidePopupClicks"] == 1 and after_in["popupOpen"] is True, f"Backdrop swallowed inside popup click: {after_in}"

                    # Click outside StyledPopup -> hits Overlay backdrop -> dismisses popup!
                    pointer.move(w - 50, h - 50, w, h)
                    time.sleep(0.05)
                    pointer.click()
                    time.sleep(0.2)
                    after_out = json.loads(ipc("snapshot"))
                    assert after_out["popupOpen"] is False, f"Outside click in fullscreen failed to dismiss popup: {after_out}"

                    # Abyss _liquidController != null popup backdrop in fullscreen:
                    # click inside controller.inputBounds hits abyssHost, outside dismisses
                    ipc("openAbyssPopup")
                    time.sleep(0.25)
                    s_ab = json.loads(ipc("snapshot"))
                    assert s_ab["abyssOpen"] is True
                    assert s_ab["abyssBackdropLayer"] == s_ab["layerOverlay"], s_ab
                    assert s_ab["abyssBackdropHasMask"] is True, s_ab
                    pointer.move(730, 140, w, h)
                    time.sleep(0.05)
                    pointer.click()
                    time.sleep(0.2)
                    ab_in = json.loads(ipc("snapshot"))
                    assert ab_in["insideAbyssClicks"] == 1 and ab_in["abyssOpen"] is True, f"Abyss backdrop swallowed inside click: {ab_in}"
                    pointer.move(50, h - 50, w, h)
                    time.sleep(0.05)
                    pointer.click()
                    time.sleep(0.2)
                    ab_out = json.loads(ipc("snapshot"))
                    assert ab_out["abyssOpen"] is False, f"Outside click in fullscreen failed to dismiss Abyss popup: {ab_out}"

                    # Sidebar backdrop in fullscreen: click inside cutout hits sidebar; outside closes it
                    ipc("openSidebar")
                    time.sleep(0.2)
                    s_sb = json.loads(ipc("snapshot"))
                    assert s_sb["sidebarOpen"] is True
                    assert s_sb["sidebarBackdropLayer"] == s_sb["layerOverlay"], s_sb

                    pointer.move(140, 300, w, h)
                    time.sleep(0.05)
                    pointer.click()
                    time.sleep(0.2)
                    sb_in = json.loads(ipc("snapshot"))
                    assert sb_in["insideSidebarClicks"] == 1 and sb_in["sidebarOpen"] is True, f"Sidebar backdrop swallowed inside sidebar click: {sb_in}"

                    pointer.move(900, 300, w, h)
                    time.sleep(0.05)
                    pointer.click()
                    time.sleep(0.2)
                    sb_out = json.loads(ipc("snapshot"))
                    assert sb_out["sidebarOpen"] is False, f"Outside click in fullscreen failed to close sidebar: {sb_out}"

                ipc("quit")
                proc.wait(timeout=4)
                log_text = log.read_text(errors="replace")
                for err_tok in ("TypeError:", "ReferenceError:", "Binding loop", "Failed to load configuration"):
                    assert err_tok not in log_text, f"QML runtime error {err_tok}:\n{log_text[-2000:]}"

                print("PASS: RegionSelection filter & fullscreen Overlay backdrop click-through/dismissal")
            finally:
                if proc.poll() is None:
                    proc.terminate()
                    try:
                        proc.wait(timeout=3)
                    except subprocess.TimeoutExpired:
                        proc.kill()
                        proc.wait(timeout=2)


if __name__ == "__main__":
    test_kdl_parsers_and_studio()
    test_capture_windows_version_guard()
    test_region_and_fullscreen_backdrops_runtime()
    print("ALL_NIRI_V2612_COMPAT_OK")
