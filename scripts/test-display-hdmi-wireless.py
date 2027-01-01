#!/usr/bin/env python3
"""Comprehensive 100% silent test suite for HDMI & Wireless Display end-to-end.

Covers:
1. CAST-F01-network-displays.py diagnose, user-space repair (temp HOME),
   journal failure classification, never-stuck stop() fallback, active-unit reattach.
2. Niri outputs Python + Rust parity on disabled/off HDMI displays (current_mode: null)
   and defaults/niri/config.d/30-window-rules.kdl wl-mirror rule validation.
3. DisplayModePlan.js & ProjectAudioPolicy.js edge cases (UCM2 HiFi__HDMI1__sink,
   unavailable port filtering, EDID hint disambiguation, hotplug auto-mode,
   zero-active fallback, wl-mirror args, screen-cast target resolution).
4. Silent headless QML runtime test (offscreen): boundary widths (440/740/1100px),
   NiriConfig setProcess/studioActionProcess serialization, black-screen disable guard,
   wireless audio preservation on output changes, and Settings search index.
"""
from __future__ import annotations

import importlib.util
import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import native_test_session  # noqa: E402


def load_cast_module():
    script = ROOT / "scripts/CAST-F01-network-displays.py"
    text = script.read_text(encoding="utf-8")
    assert "nmcli" not in text, "CAST-F01-network-displays.py must never reference nmcli"
    spec = importlib.util.spec_from_file_location("cast_bridge_test", str(script))
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)
    return mod


def test_wireless_bridge_diagnose_repair_stop_journal() -> None:
    mod = load_cast_module()

    # 1. Journal root-cause classifier
    cases = [
        ("ScreenCast portal request cancelled by user (response=1)", "portal_cancelled"),
        ("RTSP connection timed out on port 7236", "firewall_timeout"),
        ("Wi-Fi P2P GO negotiation failed with peer", "p2p_handshake_failed"),
        ("GStreamer error: caps not-negotiated; no h264 encoder", "codec_missing"),
        ("xdg-desktop-portal PipeWire screencast failed: permission denied", "portal_error"),
        ("RTSP TEARDOWN received; connection closed", "tv_closed"),
        ("Normal startup log line", ""),
        ("", ""),
    ]
    for sample, expected_code in cases:
        code, msg = mod.classify_stream_journal_text(sample)
        assert code == expected_code, (sample, code, expected_code)
        if expected_code:
            assert msg and "192.168" not in msg, msg

    # 2. Isolated user-space repair (temp HOME & XDG_CONFIG_HOME) + idempotency
    with tempfile.TemporaryDirectory(prefix="alis-cast-repair-") as td:
        tmp_home = Path(td) / "home"
        tmp_cfg = tmp_home / ".config"
        tmp_cfg.mkdir(parents=True)
        # Both legacy illogical-impulse/config.json and current alis/config.json exist:
        # alis/config.json MUST take precedence over legacy illogical-impulse/config.json.
        (tmp_cfg / "illogical-impulse").mkdir(parents=True)
        (tmp_cfg / "illogical-impulse/config.json").write_text(
            json.dumps({"display": {"wireless": {"preferredEncoder": "openh264"}}}), encoding="utf-8"
        )
        (tmp_cfg / "alis").mkdir(parents=True)
        (tmp_cfg / "alis/config.json").write_text(
            json.dumps({"display": {"wireless": {"preferredEncoder": "x264"}}}), encoding="utf-8"
        )

        # Pre-existing niri-portals.conf without ScreenCast line -> must preserve other keys!
        portal_file = tmp_cfg / "xdg-desktop-portal/niri-portals.conf"
        portal_file.parent.mkdir(parents=True)
        portal_file.write_text("[preferred]\ndefault = gtk\norg.freedesktop.impl.portal.FileChooser = gtk\n", encoding="utf-8")

        fake_proc_ok = subprocess.CompletedProcess(args=[], returncode=0, stdout="", stderr="")
        repair_run_calls = []

        def fake_repair_run(args, **kwargs):
            repair_run_calls.append(list(args))
            return fake_proc_ok

        # On headless CI runners without libgstreamer dev headers, synthesize a tiny host-arch
        # ELF shared library fixture so user-space shim sync & drop-in idempotency still run 100%.
        effective_repo_shim = mod.repo_shim_path()
        if not effective_repo_shim.is_file():
            stub_c = Path(td) / "shim_stub.c"
            stub_so = Path(td) / "libalis_nd_screencast_fix.so"
            stub_c.write_text("int alis_nd_shim_stub(void) { return 0; }\n", encoding="utf-8")
            gcc_bin = shutil.which("gcc") or shutil.which("cc")
            if gcc_bin:
                subprocess.run([gcc_bin, "-shared", "-fPIC", str(stub_c), "-o", str(stub_so)], check=True)
                effective_repo_shim = stub_so

        with mock.patch.dict(os.environ, {"HOME": str(tmp_home), "XDG_CONFIG_HOME": str(tmp_cfg)}), \
             mock.patch.object(mod, "repo_shim_path", return_value=effective_repo_shim), \
             mock.patch.object(mod, "name_owned", return_value=False), \
             mock.patch.object(mod, "daemon_executable", return_value="/usr/bin/gnome-network-displays-daemon"), \
             mock.patch.object(mod, "stream_binary_available", return_value=True), \
             mock.patch.object(mod, "_user_service_active", side_effect=lambda svc: svc == "xdg-desktop-portal.service"), \
             mock.patch.object(mod, "_portal_gnome_installed", return_value=True), \
             mock.patch.object(mod, "_system_service_active", return_value=True), \
             mock.patch.object(mod, "_gst_has", return_value=True), \
             mock.patch.object(mod, "_has_nm_p2p_device", return_value=True), \
             mock.patch.object(mod, "firewall_status", return_value={"active": False, "backend": "none", "status": "ok", "message": "OK", "fixCommand": ""}), \
             mock.patch.object(mod, "active_stream_units", return_value=[]), \
             mock.patch.object(mod, "refresh_stale_daemon", return_value=False), \
             mock.patch.object(mod.subprocess, "run", side_effect=fake_repair_run):

            # Config priority: alis/config.json overrides legacy illogical-impulse/config.json
            assert mod.configured_encoder() == "x264", f"Expected alis/config.json precedence, got {mod.configured_encoder()}"

            before = mod.diagnose(encoder="x264")
            assert before["ok"] is True
            assert before["userFixable"] is True, f"Expected userFixable before repair: {before}"

            repaired = mod.repair(encoder="x264")
            assert repaired["ok"] is True
            assert repaired["ready"] is True, f"On-demand gnome.portal should be ready even when gnome portal daemon is idle: {repaired}"
            assert repaired["userFixable"] is False, f"Expected clean state after repair: {repaired}"
            assert repaired["actionsTaken"], "First repair should record performed actions"
            assert any(c == ["systemctl", "--user", "restart", "xdg-desktop-portal.service"] for c in repair_run_calls), (
                f"repair() must restart xdg-desktop-portal after updating niri-portals.conf: {repair_run_calls}"
            )

            shim = tmp_home / ".local/lib/alis/libalis_nd_screencast_fix.so"
            assert shim.is_file(), "Shim must be synced to temp HOME"
            dropin = tmp_home / ".config/systemd/user/gnome-network-displays-stream-.service.d/alis-screencast.conf"
            dropin_text = dropin.read_text(encoding="utf-8")
            assert f'Environment="LD_PRELOAD={shim}"' in dropin_text
            assert 'Environment="ALIS_ND_ENCODER=x264"' in dropin_text

            portal_text = portal_file.read_text(encoding="utf-8")
            assert "org.freedesktop.impl.portal.ScreenCast = gnome" in portal_text
            assert "org.freedesktop.impl.portal.FileChooser = gtk" in portal_text, "Must preserve existing portal entries"

            # Second repair must be strictly idempotent (zero duplicate edits)
            repaired2 = mod.repair(encoder="x264")
            assert repaired2["actionsTaken"] == [], f"Second repair was not idempotent: {repaired2['actionsTaken']}"

            # Switching back to auto removes ALIS_ND_ENCODER line cleanly
            repaired_auto = mod.repair(encoder="auto")
            assert "ALIS_ND_ENCODER" not in dropin.read_text(encoding="utf-8")
            assert repaired_auto["userFixable"] is False

        # Missing gnome.portal package must report error even when niri-portals.conf is absent
        portal_file.unlink()
        with mock.patch.dict(os.environ, {"HOME": str(tmp_home), "XDG_CONFIG_HOME": str(tmp_cfg)}), \
             mock.patch.object(mod, "name_owned", return_value=False), \
             mock.patch.object(mod, "daemon_executable", return_value="/usr/bin/gnome-network-displays-daemon"), \
             mock.patch.object(mod, "stream_binary_available", return_value=True), \
             mock.patch.object(mod, "_user_service_active", return_value=False), \
             mock.patch.object(mod, "_portal_gnome_installed", return_value=False), \
             mock.patch.object(mod, "_system_service_active", return_value=True), \
             mock.patch.object(mod, "_gst_has", return_value=True), \
             mock.patch.object(mod, "_has_nm_p2p_device", return_value=True), \
             mock.patch.object(mod, "firewall_status", return_value={"active": False, "backend": "none", "status": "ok", "message": "OK", "fixCommand": ""}), \
             mock.patch.object(mod, "active_stream_units", return_value=[]):
            missing_portal = mod.diagnose(encoder="auto")
            portal_chk = next(c for c in missing_portal["checks"] if c["id"] == "portal")
            assert portal_chk["status"] == "error", f"Missing gnome.portal must be error: {portal_chk}"
            assert missing_portal["ready"] is False

    # 3. Never-stuck stop() fallback when D-Bus StopStream fails
    unit = "gnome-network-displays-stream-aabbccdd.service"
    calls = []

    def fake_sys_run(args, **kwargs):
        calls.append(args)
        if args[:3] == ["systemctl", "--user", "is-active"]:
            return subprocess.CompletedProcess(args, 0, stdout="active\n", stderr="")
        return subprocess.CompletedProcess(args, 0, stdout="", stderr="")

    with mock.patch.object(mod, "bus", side_effect=mod.CastError("daemon died")), \
         mock.patch.object(mod.subprocess, "run", side_effect=fake_sys_run):
        res = mod.stop(unit)
        assert res["ok"] is True
        assert any(c[:3] == ["systemctl", "--user", "stop"] and c[3] == unit for c in calls), calls

    # Already inactive unit must also succeed without getting trapped
    calls.clear()
    def fake_sys_inactive(args, **kwargs):
        calls.append(args)
        if args[:3] == ["systemctl", "--user", "is-active"]:
            return subprocess.CompletedProcess(args, 3, stdout="inactive\n", stderr="")
        return subprocess.CompletedProcess(args, 0, stdout="", stderr="")

    with mock.patch.object(mod, "bus", side_effect=mod.CastError("already gone")), \
         mock.patch.object(mod.subprocess, "run", side_effect=fake_sys_inactive):
        res = mod.stop(unit)
        assert res["ok"] is True
        assert not any(c[:3] == ["systemctl", "--user", "stop"] for c in calls), calls

    # Systemd bus error (empty stdout / unknown state) MUST raise CastError, never lie ok=True
    def fake_sys_bus_down(args, **kwargs):
        return subprocess.CompletedProcess(args, 1, stdout="", stderr="Failed to connect to bus")

    with mock.patch.object(mod, "bus", side_effect=mod.CastError("daemon died")), \
         mock.patch.object(mod.subprocess, "run", side_effect=fake_sys_bus_down):
        try:
            mod.stop(unit)
            raise AssertionError("stop() must raise CastError when systemd is-active fails to connect to bus")
        except mod.CastError:
            pass

    # Invocation-scoped journal check in status() prevents stale errors from earlier attempts
    journal_cmds = []
    inv_id = "0123456789abcdef0123456789abcdef"

    def fake_journal_run(args, **kwargs):
        journal_cmds.append(list(args))
        return subprocess.CompletedProcess(args, 0, stdout="ScreenCast portal request cancelled by user\n", stderr="")

    with mock.patch.object(
             mod, "run",
             return_value=f"ActiveState=failed\nSubState=failed\nResult=exit-code\nInvocationID={inv_id}\n"), \
         mock.patch.object(mod, "bus", side_effect=mod.CastError("no sink")), \
         mock.patch.object(mod.shutil, "which", return_value="/usr/bin/journalctl"), \
         mock.patch.object(mod.subprocess, "run", side_effect=fake_journal_run):
        st = mod.status(unit)
        assert st["errorCode"] == "portal_cancelled", st
        assert any(f"_SYSTEMD_INVOCATION_ID={inv_id}" in cmd for cmd in journal_cmds), journal_cmds

    # Invalid unit must still be rejected
    for bogus in ("", "sshd.service", "gnome-network-displays-stream-bad;rm.service"):
        try:
            mod.stop(bogus)
            raise AssertionError(f"Expected CastError for {bogus!r}")
        except mod.CastError:
            pass

    # 4. Active stream unit parsing for seamless reattach
    assert mod.unit_to_uuid(unit) == "aabbccdd"
    assert mod.unit_to_uuid("not-a-valid.service") == ""

    # 5. Live compiled libalis_nd_screencast_fix.so ELF PLT interposition verification
    shim_bin = ROOT / "native/nd-screencast-fix/libalis_nd_screencast_fix.so"
    if (shim_bin.is_file() and mod.elf_matches_host(shim_bin)
            and shutil.which("gcc") and shutil.which("pkg-config")
            and subprocess.run(["pkg-config", "--exists", "gstreamer-1.0"], capture_output=True).returncode == 0):
        has_x264 = subprocess.run(["gst-inspect-1.0", "x264enc"], capture_output=True).returncode == 0
        has_o264 = subprocess.run(["gst-inspect-1.0", "openh264enc"], capture_output=True).returncode == 0
        has_va = (
            subprocess.run(["gst-inspect-1.0", "vah264enc"], capture_output=True).returncode == 0
            or subprocess.run(["gst-inspect-1.0", "vaapih264enc"], capture_output=True).returncode == 0
        )
        if has_x264 and has_o264:
            with tempfile.TemporaryDirectory(prefix="alis-shim-plt-") as td:
                src = Path(td) / "probe.c"
                exe = Path(td) / "probe"
                src.write_text(
                    '#include <stdio.h>\n'
                    '#include <gst/gst.h>\n'
                    'int main(int argc, char **argv) {\n'
                    '    gst_init(&argc, &argv);\n'
                    '    GstElementFactory *x = gst_element_factory_find("x264enc");\n'
                    '    GstElementFactory *o = gst_element_factory_find("openh264enc");\n'
                    '    printf("%d,%d\\n", x != NULL, o != NULL);\n'
                    '    if (x) gst_object_unref(x);\n'
                    '    if (o) gst_object_unref(o);\n'
                    '    return 0;\n'
                    '}\n',
                    encoding="utf-8",
                )
                cflags = subprocess.check_output(
                    ["pkg-config", "--cflags", "--libs", "gstreamer-1.0"], text=True
                ).split()
                subprocess.run(["gcc", str(src), *cflags, "-o", str(exe)], check=True)
                cases = [
                    ("auto", "1,0"),
                    ("x264", "1,0"),
                    ("vaapi", "0,0" if has_va else "1,0"),
                    ("openh264", "0,1"),
                ]
                for enc_val, expected_pair in cases:
                    env_p = os.environ.copy()
                    env_p["LD_PRELOAD"] = str(shim_bin)
                    env_p["ALIS_ND_ENCODER"] = enc_val
                    got = subprocess.check_output([str(exe)], env=env_p, text=True).strip()
                    assert got == expected_pair, (
                        f"ALIS_ND_ENCODER={enc_val}: expected x264,openh264={expected_pair}, got {got}"
                    )
    print("PASS: wireless bridge diagnose, repair, idempotency, journal classifier, stop fallback, shim encoder modes")


def test_niri_disabled_hdmi_outputs_parity_and_mirror_rule() -> None:
    mock_outputs = {
        "eDP-1": {
            "name": "eDP-1",
            "make": "Lenovo Group Limited",
            "model": "0x403D",
            "serial": None,
            "physical_size": [300, 190],
            "modes": [
                {"width": 1920, "height": 1200, "refresh_rate": 60002, "is_preferred": True},
                {"width": 1920, "height": 1080, "refresh_rate": 60002, "is_preferred": False},
            ],
            "current_mode": 0,
            "vrr_supported": True,
            "vrr_enabled": False,
            "logical": {"x": 0, "y": 0, "width": 1920, "height": 1200, "scale": 1.0, "transform": "Normal"},
        },
        "HDMI-A-1": {
            "name": "HDMI-A-1",
            "make": "LG Electronics",
            "model": "OLED TV",
            "serial": "123",
            "physical_size": [1210, 680],
            "modes": [
                {"width": 3840, "height": 2160, "refresh_rate": 60000, "is_preferred": False},
                {"width": 1920, "height": 1080, "refresh_rate": 60000, "is_preferred": True},
            ],
            "current_mode": None,
            "vrr_supported": False,
            "vrr_enabled": False,
            "logical": None,
        },
    }

    with tempfile.TemporaryDirectory(prefix="alis-niri-off-hdmi-") as td:
        tmp = Path(td)
        mock_bin = tmp / "bin"
        mock_bin.mkdir()
        mock_niri = mock_bin / "niri"
        mock_niri.write_text(
            "#!/usr/bin/env bash\n"
            f"cat <<'EOF'\n{json.dumps(mock_outputs)}\nEOF\n",
            encoding="utf-8",
        )
        mock_niri.chmod(0o755)

        env = os.environ.copy()
        env["HOME"] = str(tmp)
        env["XDG_CONFIG_HOME"] = str(tmp / ".config")
        env["PATH"] = str(mock_bin) + os.pathsep + env.get("PATH", "")
        env.pop("NIRI_SOCKET", None)

        py_proc = subprocess.run(
            [sys.executable, str(ROOT / "scripts/niri-config.py"), "outputs"],
            env=env, capture_output=True, text=True, check=True, timeout=10,
        )
        py_data = json.loads(py_proc.stdout)
        by_name_py = {o["name"]: o for o in py_data}
        assert by_name_py["eDP-1"]["enabled"] is True
        assert by_name_py["eDP-1"]["preferred_mode"] == "1920x1200@60.002"
        assert by_name_py["HDMI-A-1"]["enabled"] is False
        assert by_name_py["HDMI-A-1"]["current_resolution"] == ""
        assert by_name_py["HDMI-A-1"]["preferred_mode"] == "1920x1080@60.000"

        rust_bin = ROOT / "native/bin/alis-native"
        if rust_bin.is_file():
            rs_proc = subprocess.run(
                [str(rust_bin), "niri", "outputs"],
                env=env, capture_output=True, text=True, check=True, timeout=10,
            )
            rs_data = json.loads(rs_proc.stdout)
            by_name_rs = {o["name"]: o for o in rs_data}
            assert by_name_py == by_name_rs, f"Python vs Rust outputs mismatch:\nPY={by_name_py}\nRS={by_name_rs}"

    # Verify shipped wl-mirror rule, existing-user ensure-mirror-rule upgrade (Python & Rust parity), & niri validate
    rules_text = (ROOT / "defaults/niri/config.d/30-window-rules.kdl").read_text(encoding="utf-8")
    assert r'match app-id=r#"^at\.yrlf\.wl_mirror$"' in rules_text
    assert "opacity 1.0" in rules_text
    assert "geometry-corner-radius 0" in rules_text

    legacy_rules = (
        '// Pre-existing user rule must survive intact\n'
        'window-rule {\n'
        '    match app-id=r#"^custom\\.app$"#\n'
        '    open-floating true\n'
        '}\n'
    )
    rust_bin = ROOT / "native/bin/alis-native"
    outputs_by_impl = {}
    for impl_name, cmd in (
        ("python", [sys.executable, str(ROOT / "scripts/niri-config.py"), "ensure-mirror-rule"]),
        ("rust", [str(rust_bin), "niri", "ensure-mirror-rule"]),
    ):
        if impl_name == "rust" and not rust_bin.is_file():
            continue
        with tempfile.TemporaryDirectory(prefix=f"alis-ensure-mirror-{impl_name}-") as td:
            xdg = Path(td) / "config"
            shutil.copytree(ROOT / "defaults/niri", xdg / "niri")
            rules_file = xdg / "niri/config.d/30-window-rules.kdl"
            rules_file.write_text(legacy_rules, encoding="utf-8")
            env_m = os.environ.copy()
            env_m["HOME"] = td
            env_m["XDG_CONFIG_HOME"] = str(xdg)
            env_m.pop("NIRI_SOCKET", None)

            first = subprocess.run(cmd, env=env_m, capture_output=True, text=True, check=True, timeout=10)
            first_json = json.loads(first.stdout)
            assert first_json["success"] is True and first_json["changed"] is True, first_json
            upgraded = rules_file.read_text(encoding="utf-8")
            assert 'match app-id=r#"^custom\\.app$"' in upgraded, "Existing user rule was lost!"
            assert 'match app-id=r#"^at\\.yrlf\\.wl_mirror$"' in upgraded, "wl_mirror rule not added!"

            # Idempotent second run
            second = subprocess.run(cmd, env=env_m, capture_output=True, text=True, check=True, timeout=10)
            second_json = json.loads(second.stdout)
            assert second_json["success"] is True and second_json["changed"] is False, second_json
            assert rules_file.read_text(encoding="utf-8") == upgraded, "Second ensure-mirror-rule mutated file!"

            if shutil.which("niri"):
                v = subprocess.run(["niri", "validate", "-c", str(xdg / "niri/config.kdl")],
                                   capture_output=True, text=True, timeout=10)
                assert v.returncode == 0, f"niri validate failed ({impl_name}):\n{v.stdout}\n{v.stderr}"
            outputs_by_impl[impl_name] = upgraded

    if "python" in outputs_by_impl and "rust" in outputs_by_impl:
        assert outputs_by_impl["python"] == outputs_by_impl["rust"], (
            f"ensure-mirror-rule Python vs Rust mismatch:\nPY={outputs_by_impl['python']!r}\nRS={outputs_by_impl['rust']!r}"
        )
    print("PASS: niri disabled-HDMI outputs parity (Python & Rust) + wl-mirror rule upgrade & parity")


def test_js_policies() -> None:
    display_plan = (ROOT / "services/DisplayModePlan.js").read_text(encoding="utf-8")
    audio_policy = (ROOT / "services/ProjectAudioPolicy.js").read_text(encoding="utf-8")

    js_display = display_plan + r"""
const assert = require('node:assert/strict');
assert.equal(classifyConnector('eDP-1'), 'internal');
assert.equal(classifyConnector('LVDS-1'), 'internal');
assert.equal(classifyConnector('DSI-1'), 'internal');
assert.equal(classifyConnector('HDMI-A-1'), 'hdmi');
assert.equal(classifyConnector('HDMI-A-2'), 'hdmi');
assert.equal(classifyConnector('DP-1'), 'dp');
assert.equal(classifyConnector('DisplayPort-2'), 'dp');
assert.equal(classifyConnector('VGA-1'), 'external');

assert.deepEqual(externalOutputs(['eDP-1', 'HDMI-A-1', 'DP-1']), ['HDMI-A-1', 'DP-1']);
assert.deepEqual(addedExternalOutputs([], ['eDP-1', 'HDMI-A-1']), [], 'startup must not trigger hotplug');
assert.deepEqual(addedExternalOutputs(['eDP-1'], ['eDP-1', 'HDMI-A-1']), ['HDMI-A-1']);
assert.deepEqual(addedExternalOutputs(['eDP-1', 'HDMI-A-1'], ['eDP-1']), []);
assert.deepEqual(addedExternalOutputs(['HDMI-A-1'], ['HDMI-A-1', 'eDP-1']), [], 'internal output is not external');

assert.equal(zeroActiveFallback(['eDP-1'], [], ['eDP-1', 'HDMI-A-1']), 'eDP-1');
assert.equal(zeroActiveFallback(['eDP-1', 'DP-1'], ['DP-1'], ['eDP-1', 'DP-1', 'HDMI-A-1']), '');
assert.equal(zeroActiveFallback(['eDP-1'], [], ['eDP-1']), '', 'no external disappeared');
assert.equal(zeroActiveFallback(['DP-1'], [], ['DP-1', 'HDMI-A-1']), '', 'no internal panel to recover');

assert.deepEqual(mirrorCommandArgs('eDP-1', 'HDMI-A-1', 'cover', false),
    ['wl-mirror', '--fullscreen-output', 'HDMI-A-1', '--scaling', 'cover', '--no-show-cursor', 'eDP-1']);
assert.deepEqual(mirrorCommandArgs('eDP-1', 'HDMI-A-1', 'fit', true),
    ['wl-mirror', '--fullscreen-output', 'HDMI-A-1', '--scaling', 'fit', '--show-cursor', 'eDP-1']);
assert.deepEqual(mirrorCommandArgs('eDP-1', 'eDP-1', 'fit', true), []);

assert.equal(resolveScreenCastOutput('auto', ['eDP-1', 'HDMI-A-2'], 'eDP-1'), 'HDMI-A-2');
assert.equal(resolveScreenCastOutput('HDMI-A-1', ['eDP-1', 'DP-1'], 'eDP-1'), 'DP-1');
assert.equal(resolveScreenCastOutput('HDMI-A-1', ['eDP-1'], 'eDP-1'), 'eDP-1');
assert.equal(resolveScreenCastOutput('eDP-1', ['eDP-1', 'HDMI-A-1'], 'eDP-1'), 'eDP-1');
assert.equal(resolveScreenCastOutput('auto', [], ''), '');
console.log('PASS: DisplayModePlan.js extended HDMI/mirror/hotplug policies');
"""
    subprocess.run(["node", "-e", js_display], cwd=ROOT, check=True)

    js_audio = audio_policy + r"""
const assert = require('node:assert/strict');
const mk = (n, id, props={}) => ({id, name: n, isSink: true, isStream: false, properties: {'node.name': n, ...props}});
const spk = mk('alsa_output.pci-0000_64_00.6.HiFi__Speaker__sink', 59);
const ucmHdmi1 = mk('alsa_output.pci-0000_64_00.1.HiFi__HDMI1__sink', 61, {
    'port.type': 'hdmi', 'port.available': 'yes', 'node.description': 'Radeon HDMI / DisplayPort 1 Output (LG OLED TV)'
});
const ucmHdmi2Unavail = mk('alsa_output.pci-0000_64_00.1.HiFi__HDMI2__sink', 62, {
    'port.type': 'hdmi', 'port.available': 'no', 'node.description': 'Radeon HDMI / DisplayPort 2 Output'
});
const ucmHdmi3Unavail = mk('alsa_output.pci-0000_64_00.1.HiFi__HDMI3__sink', 63, {
    'port.type': 'hdmi', 'port.available': 'not available', 'node.description': 'Radeon HDMI / DisplayPort 3 Output'
});
const ucmHdmi2Live = mk('alsa_output.pci-0000_64_00.1.HiFi__HDMI2__sink', 64, {
    'port.type': 'hdmi', 'port.available': 'yes', 'node.description': 'Radeon HDMI / DisplayPort 2 Output (DELL U2723QE)'
});

assert.equal(isTvSink(ucmHdmi1), true, 'UCM2 HiFi__HDMI1__sink must match isTvSink');
assert.equal(isTvSink(spk), false);
assert.equal(chooseTvSink([spk, ucmHdmi1, ucmHdmi2Unavail, ucmHdmi3Unavail]), ucmHdmi1,
    'unavailable UCM2 dummy HDMI ports must be filtered so active HDMI1 is uniquely chosen');
assert.equal(chooseTvSink([spk, ucmHdmi1, ucmHdmi2Live]), null,
    'two available HDMI sinks remain ambiguous without hint');
assert.equal(chooseTvSinkByHint([spk, ucmHdmi1, ucmHdmi2Live], 'LG Electronics OLED TV (HDMI-A-1)'), ucmHdmi1,
    'EDID hint uniquely selects matching HDMI sink');
assert.equal(chooseTvSinkByHint([spk, ucmHdmi1, ucmHdmi2Live], 'DELL U2723QE (DP-1)'), ucmHdmi2Live);
assert.equal(chooseTvSinkByHint([spk, ucmHdmi1, ucmHdmi2Live], 'Unknown Monitor'), null);
console.log('PASS: ProjectAudioPolicy.js UCM2 HDMI1/2/3 + availability + EDID disambiguation');
"""
    subprocess.run(["node", "-e", js_audio], cwd=ROOT, check=True)


RUNTIME_QML = r'''pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.settings
import qs.modules.abyss.content

FloatingWindow {
    id: win
    visible: true
    implicitWidth: 1200
    implicitHeight: 900

    DisplayProjectionCard {
        id: hdmiCard
        x: 0; y: 0
        width: 740
    }

    WirelessDisplayCard {
        id: wirelessCard
        x: 0; y: 0
        width: 740
    }

    Loader {
        id: niriPageLoader
        x: 0; y: 0
        width: 760
        height: 800
        source: Qt.resolvedUrl("modules/settings/NiriConfig.qml")
    }

    AbyssUtilitiesPopup {
        id: utilities
        x: 0; y: 0
        outputName: "eDP-1"
    }

    TestCase {
        id: tc
        when: false
        optional: true
        property int checks: 0

        function check(cond, msg) {
            if (!cond) throw Error(msg)
            checks++
        }

        function findChild(item, objectName) {
            if (!item) return null
            if (item.objectName === objectName) return item
            const kids = item.children || []
            for (let i = 0; i < kids.length; ++i) {
                const found = findChild(kids[i], objectName)
                if (found) return found
            }
            if (item.contentItem) {
                const found = findChild(item.contentItem, objectName)
                if (found) return found
            }
            return null
        }

        function runAll() {
            try {
                tryCompare(Config, "ready", true, 5000)
                tryVerify(() => niriPageLoader.status === Loader.Ready && niriPageLoader.item !== null, 5000)
                const niriPage = niriPageLoader.item

                // 1. Boundary width checks (min=440, default=740, max=1100) for both Settings cards
                const grid = findChild(hdmiCard, "hdmiProjectionModeGrid")
                check(grid !== null, "hdmiProjectionModeGrid missing")
                for (const w of [440, 740, 1100]) {
                    hdmiCard.width = w
                    wirelessCard.width = w
                    wait(30)
                    check(grid.columns === (w < 460 ? 1 : 2), "Expected adaptive columns at width " + w + ", got " + grid.columns)
                    check(hdmiCard.implicitHeight > 120, "DisplayProjectionCard collapsed at width " + w)
                    check(wirelessCard.implicitHeight > 120, "WirelessDisplayCard collapsed at width " + w)
                    const scanBtn = findChild(wirelessCard, "wirelessScanButton")
                    const repairBtn = findChild(wirelessCard, "wirelessRepairButton")
                    check(scanBtn !== null && scanBtn.width <= w, "wirelessScanButton overflows width " + w)
                    check(repairBtn !== null && repairBtn.width <= w, "wirelessRepairButton overflows width " + w)
                }

                // 2. NiriConfig black-screen guard on Disable output
                NiriService.outputs = {
                    "eDP-1": { name: "eDP-1", logical: { x: 0, y: 0, width: 1920, height: 1200, scale: 1.0, transform: "Normal" } }
                }
                niriPage.outputList = [{ name: "eDP-1", enabled: true, preferred_mode: "1920x1200@60.000", current_resolution: "1920x1200", current_rate: 60, current_rate_string: "60.000", scale: 1.0, transform: "Normal", position: { x: 0, y: 0 }, resolutions: [] }]
                niriPage.selectedOutputIndex = 0
                niriPage.studioData = { outputs_extra: { "eDP-1": { off: false, focus_at_startup: false } } }
                wait(30)
                check(niriPage.canDisableCurrentOutput === false, "Must block disabling sole active output")

                // Re-enabling an already off output must always remain allowed
                niriPage.studioData = { outputs_extra: { "eDP-1": { off: true, focus_at_startup: false } } }
                wait(20)
                check(niriPage.canDisableCurrentOutput === true, "Re-enabling an off output must remain allowed")

                // With a 2nd active HDMI output, disabling is allowed
                niriPage.studioData = { outputs_extra: { "eDP-1": { off: false, focus_at_startup: false } } }
                NiriService.outputs = {
                    "eDP-1": { name: "eDP-1", logical: { x: 0, y: 0, width: 1920, height: 1200, scale: 1.0, transform: "Normal" } },
                    "HDMI-A-1": { name: "HDMI-A-1", logical: { x: 1920, y: 0, width: 1920, height: 1080, scale: 1.0, transform: "Normal" } }
                }
                wait(30)
                check(niriPage.canDisableCurrentOutput === true, "Disabling allowed when another active display exists")

                // 3. DisplayMode must NOT end wireless ProjectAudio on output change
                ProjectAudio._sessionOutput = "wireless:deadbeef"
                NiriService.outputs = {
                    "eDP-1": { name: "eDP-1", logical: { x: 0, y: 0, width: 1920, height: 1200, scale: 1.0, transform: "Normal" } }
                }
                wait(50)
                check(ProjectAudio.activeOutput === "wireless:deadbeef", "DisplayMode must not kill wireless audio on HDMI output change")
                ProjectAudio._sessionOutput = ""

                // 4. NiriConfig serialized write queue contract (persistOutputQueue + setRequestQueue + studioActionQueue)
                check(typeof niriPage.drainNextNiriWrite === "function", "NiriConfig.drainNextNiriWrite missing")
                check(typeof niriPage._niriWriteBusy === "boolean", "NiriConfig._niriWriteBusy missing")
                check(Array.isArray(niriPage.persistOutputQueue), "NiriConfig.persistOutputQueue missing")
                // Queue persistOutput, setConfig, and setStudio together and verify strict 1-at-a-time serialization
                niriPage.persistOutputQueue = [{ outputName: "eDP-1", changes: ["scale=1.0"], purpose: "adhoc", key: "scale", value: "1.0", rollbackKey: "", rollbackValue: "" }]
                niriPage.setRequestQueue = [{ section: "layout", key: "gaps", value: "16" }]
                niriPage.studioActionQueue = [{ cmdArgs: ["set-studio", "general.prefer-no-csd", "on"], label: "test", refreshTargets: ["studio"] }]
                niriPage.drainNextNiriWrite()
                check(niriPage.persistOutputQueue.length === 0 && niriPage.setRequestQueue.length === 1 && niriPage.studioActionQueue.length === 1,
                    "drainNextNiriWrite must serialize persistOutput before setProcess and studioActionProcess (got persist="
                    + niriPage.persistOutputQueue.length + ", set=" + niriPage.setRequestQueue.length + ", studio=" + niriPage.studioActionQueue.length + ")")
                // Wait for all 3 serialized KDL writes to drain to completion
                tryVerify(() => !niriPage._niriWriteBusy && niriPage.persistOutputQueue.length === 0 && niriPage.setRequestQueue.length === 0 && niriPage.studioActionQueue.length === 0, 8000)

                // 4b. NetworkDisplays reattach updates placeholder name once receiver list arrives
                NetworkDisplays.displays = []
                NetworkDisplays._reattachActiveStream("gnome-network-displays-stream-mira-1111.service", "mira-1111")
                check(NetworkDisplays.activeName === "Wireless TV", "Initial reattach placeholder expected")
                NetworkDisplays.displays = [
                    { uuid: "mira-1111", name: "Samsung TV", protocol: "Miracast P2P", protocolId: 1, state: "streaming" }
                ]
                NetworkDisplays._reattachActiveStream("gnome-network-displays-stream-mira-1111.service", "mira-1111")
                check(NetworkDisplays.activeName === "Samsung TV", "Reattach must upgrade placeholder name to real TV name, got: " + NetworkDisplays.activeName)
                NetworkDisplays._reset("")

                // 4c. ProjectAudio._forgetRoute clears _sessionOutput so ProjectAudio.active doesn't get stuck
                ProjectAudio._sessionOutput = "hdmi-manual:fake"
                ProjectAudio._owned = true
                ProjectAudio._forgetRoute()
                check(ProjectAudio.active === false && ProjectAudio.activeOutput === "", "ProjectAudio._forgetRoute must clear _sessionOutput")

                // 5. Settings search index has HDMI & Wireless Display entries
                const idx = SettingsPageRegistryData.searchIndex()
                check(idx.some(e => e.pageIndex === 12 && e.label === "HDMI & Projection"), "Search index missing HDMI & Projection")
                check(idx.some(e => e.pageIndex === 12 && e.label === "Wireless Display"), "Search index missing Wireless Display")

                // 6. Utilities Cast tab loads cleanly with synthetic Miracast + Chromecast receivers
                NetworkDisplays.displays = [
                    { uuid: "mira-1111", name: "Samsung TV", protocol: "Miracast P2P", protocolId: 1, state: "disconnected", signalStrength: 82, signalQuality: "Strong" },
                    { uuid: "cast-2222", name: "Living Room Cast", protocol: "Chromecast", protocolId: 3, state: "disconnected", connectionLatencyMs: 18, connectionQuality: "Responsive" },
                    { uuid: "cast-3333", name: "Classroom Cast", protocol: "Chromecast", protocolId: 3, state: "disconnected" }
                ]
                utilities.currentPage = 1
                tryVerify(() => utilities.currentFeature !== null, 1500)
                wait(60)
                check(utilities.currentPage === 1, "Utilities Project & Cast page failed to activate")

                console.info("DISPLAY_HDMI_WIRELESS_RUNTIME_PASS", checks)
            } catch (error) {
                console.error("DISPLAY_HDMI_WIRELESS_RUNTIME_FAIL", error.message, error.stack ?? "")
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 150
        running: true
        onTriggered: tc.runAll()
    }
}
'''


def test_qml_runtime_offscreen() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs binary unavailable for display/HDMI/wireless QML runtime test")
        return
    with tempfile.TemporaryDirectory(prefix="alis-display-qml-") as td:
        folder = Path(td)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "scripts", "assets", "defaults", "translations"):
            src = ROOT / entry
            if src.exists():
                (folder / entry).symlink_to(src)
        (folder / "shell.qml").write_text(RUNTIME_QML, encoding="utf-8")

        with native_test_session.private_wayland(folder, isolate_xdg=True) as env:
            if not env:
                print("SKIP: Private Wayland/offscreen test session unavailable")
                return
            cfg = folder / "config" / "alis"
            cfg.mkdir(parents=True, exist_ok=True)
            defaults = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
            defaults["sounds"]["notifications"] = False
            defaults["panelFamily"] = "abyss"
            (cfg / "config.json").write_text(json.dumps(defaults), encoding="utf-8")
            # Also seed isolated Niri defaults so NiriConfig's isolated load/write never touches user ~/.config/niri
            shutil.copytree(ROOT / "defaults" / "niri", folder / "config" / "niri")
            res = native_test_session.run_qs(folder, env, timeout=30)

        combined = (res.stdout or "") + "\n" + (res.stderr or "")
        assert "DISPLAY_HDMI_WIRELESS_RUNTIME_PASS" in combined, (
            f"Silent QML runtime check failed (rc={res.returncode}):\n{combined}"
        )
        assert "DISPLAY_HDMI_WIRELESS_RUNTIME_FAIL" not in combined, combined
        for bad in ("TypeError:", "ReferenceError:", "Binding loop", "Unable to assign", "is not a type"):
            assert bad not in combined, f"QML runtime error ({bad}) detected:\n{combined}"
    print("PASS: silent QML runtime (boundary sizes, serialization, safety guard, Cast UI)")


def main() -> int:
    test_wireless_bridge_diagnose_repair_stop_journal()
    test_niri_disabled_hdmi_outputs_parity_and_mirror_rule()
    test_js_policies()
    test_qml_runtime_offscreen()
    print("ALL_DISPLAY_HDMI_WIRELESS_TESTS_PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
