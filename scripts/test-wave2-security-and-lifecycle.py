#!/usr/bin/env python3
"""Focused regression tests for Alis Wave-2 security, lifecycle, and performance fixes."""
from __future__ import annotations

import importlib.util
import json
import os
from pathlib import Path
import re
import struct
import subprocess
import sys
import tempfile
from unittest import mock
import zlib

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))


def _check_static_contracts() -> None:
    cw = (ROOT / "services/CustomWidgets.qml").read_text(encoding="utf-8")
    assert "/^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$/" in cw, "CustomWidgets regex missing"
    assert '"/usr/bin/rm", "-rf", "--"' in cw, "CustomWidgets must use direct rm argv"
    assert 'rm -rf "${root.widgetsDir}' not in cw, "CustomWidgets must not shell-interpolate rm"
    assert "cat > \"$dir/widget.json\" << 'MANIFEST'" not in cw, "CustomWidgets must not heredoc-interpolate"

    fav = (ROOT / "modules/common/widgets/Favicon.qml").read_text(encoding="utf-8")
    assert "/^[a-z0-9.-]{1,253}$/i" in fav, "Favicon domain regex missing"
    assert "--connect-timeout 4 --max-time 8" in fav, "Favicon curl timeouts missing"
    assert "layer.enabled: root.visible && root.status === Image.Ready" in fav, "Favicon layer gating missing"
    assert "'${root.faviconUrl}'" not in fav, "Favicon must pass URL as positional argv"

    rs = (ROOT / "modules/regionSelector/RegionSelection.qml").read_text(encoding="utf-8")
    assert "'${root.fileUploadApiEndpoint}'" not in rs, "RegionSelection primary upload URL unescaped"
    assert "'${root.fileUploadApiFallback}'" not in rs, "RegionSelection fallback1 upload URL unescaped"
    assert "'${root.fileUploadApiFallback2}'" not in rs, "RegionSelection fallback2 upload URL unescaped"
    assert '"${root.effectiveImageSearchEngineBaseUrl}$uploaded_url"' not in rs, "RegionSelection xdg-open double-quote interpolation remains"
    assert '/usr/bin/xdg-open "$1$uploaded_url"' in rs, "RegionSelection must pass search base URL via $1"

    ae = (ROOT / "modules/regionSelector/AnnotationEditor.qml").read_text(encoding="utf-8")
    assert "rm -f '${root._outPath}'" not in ae, "AnnotationEditor cleanupProc unescaped path"
    assert "cp '${root._outPath}'" not in ae, "AnnotationEditor saveProc unescaped path"
    assert '/usr/bin/rm -f -- "$1"' in ae, "AnnotationEditor cleanupProc must pass path as $1"
    assert 'cp -- "$_src" "$_ss"' in ae, "AnnotationEditor saveProc must pass paths via positional argv"

    ai_chat = (ROOT / "modules/sidebarLeft/AiChat.qml").read_text(encoding="utf-8")
    assert "Cliphist.entryId(entry)" in ai_chat, "AiChat must use Cliphist.entryId"
    assert "Cliphist.decodeCommand(entry)" in ai_chat, "AiChat must use Cliphist.decodeCommand"
    assert "${Cliphist.cliphistBinary} decode" not in ai_chat, "AiChat still references legacy cliphistBinary decode"

    net = (ROOT / "services/Network.qml").read_text(encoding="utf-8")
    assert '["nmcli", "--", "dev", "wifi", "connect", accessPoint.ssid]' in net, "Network connect missing -- delimiter"
    assert '["nmcli", "--", "connection", "down", "id", active.ssid]' in net, "Network down missing id delimiter"
    assert '["nmcli", "--", "connection", "modify", "id", network.ssid, "wifi-sec.psk", password]' in net, "Network modify missing id delimiter"

    wave = (ROOT / "modules/common/widgets/WaveVisualizer.qml").read_text(encoding="utf-8")
    assert "if (!root.visible || !root.live)" in wave, "WaveVisualizer must gate before reading points"
    assert wave.index("if (!root.visible || !root.live)") < wave.index("const source = root.points"), "WaveVisualizer must return before reading points"
    assert "const edges = root._edgeFactors" in wave, "WaveVisualizer must reuse _edgeFactors"

    cava = (ROOT / "modules/common/widgets/CavaVisualizer.qml").read_text(encoding="utf-8")
    assert "if (!root.visible || !root.live)" in cava, "CavaVisualizer must gate before reading points"
    assert cava.index("if (!root.visible || !root.live)") < cava.index("const pts = root.points"), "CavaVisualizer must return before reading points"

    presets = sorted((ROOT / "modules/mediaControls/presets").glob("*Player.qml"))
    assert len(presets) == 9, f"Expected 9 media presets, found {len(presets)}"
    for p in presets:
        txt = p.read_text(encoding="utf-8")
        assert "layer.enabled: true" not in txt, f"{p.name} still has unconditional layer.enabled: true"
        assert "layer.enabled: root.visible" in txt, f"{p.name} missing layer.enabled: root.visible"
        assert "live: visible && playerBase.effectiveIsPlaying" in txt, f"{p.name} missing visible-gated visualizer live"

    audio = (ROOT / "services/Audio.qml").read_text(encoding="utf-8")
    assert "property real _rampCurrent:" in audio, "Audio missing synthetic _rampCurrent"
    assert "readonly property int _rampMaxTicks: 60" in audio, "Audio missing _rampMaxTicks cap"

    qc = (ROOT / "modules/settings/QuickConfig.qml").read_text(encoding="utf-8")
    assert "layer.enabled: heroCard.visible" in qc, "QuickConfig heroCard layer not visibility-gated"
    assert "sourceSize: (width > 0 && height > 0)" in qc, "QuickConfig wallpaperPreview missing bounded sourceSize"

    si = (ROOT / "services/SystemInfo.qml").read_text(encoding="utf-8")
    assert "onLoaded: root._applyOsRelease(fileOsRelease.text())" in si, "SystemInfo os-release must parse in onLoaded"
    assert "onLoaded: root._applyHostname(fileHostname.text())" in si, "SystemInfo hostname must parse in onLoaded"

    ls = (ROOT / "modules/lock/LockSurface.qml").read_text(encoding="utf-8")
    assert "playing: root.enableAnimation && !Wallpapers.batteryPauseActive && root.wallpaperIsGif && root.useSafeBlurPipeline" in ls
    for ln in ls.splitlines():
        if "layer.enabled:" in ln:
            assert "&& visible" in ln, f"LockSurface layer.enabled missing && visible: {ln}"

    wls = (ROOT / "modules/waffle/lock/WaffleLockSurface.qml").read_text(encoding="utf-8")
    assert "visible: !root.wallpaperIsGif && !root.wallpaperIsVideo" in wls
    assert "source: root._wallpaperPath && !root.wallpaperIsGif && !root.wallpaperIsVideo ? root._wallpaperPath : \"\"" in wls
    for ln in wls.splitlines():
        if "layer.enabled:" in ln:
            assert "&& visible" in ln, f"WaffleLockSurface layer.enabled missing && visible: {ln}"

    ci = (ROOT / "modules/common/widgets/CliphistImage.qml").read_text(encoding="utf-8")
    assert "cache: false" in ci, "CliphistImage missing cache: false"
    assert "layer.enabled: root.visible && image.status === Image.Ready" in ci
    assert "sourceSize: root._knownOversized" in ci, "CliphistImage missing oversized-only sourceSize binding"
    assert "root.maxWidth > 0 && root.maxHeight > 0" in ci

    print("PASS: static contracts across all Alis Wave-2 files")


def _check_intergration_manager_hooks() -> None:
    spec = importlib.util.spec_from_file_location("manager", ROOT / "scripts/alis-intergration-manager.py")
    manager = importlib.util.module_from_spec(spec)
    assert spec.loader is not None
    spec.loader.exec_module(manager)

    with tempfile.TemporaryDirectory(prefix="alis-wave2-mgr-") as tmp:
        base = Path(tmp)
        home = base / "data/alis-intergration"
        shell = base / "shell"
        shell.mkdir(parents=True)
        (shell / "defaults").mkdir()
        log_file = base / "hook_events.jsonl"

        # Use a real non-alis_files plugin ID ("nexus") to verify generalized hooks
        bundled = base / "bundled"
        plugin_scripts = bundled / "plugins/nexus/scripts"
        plugin_scripts.mkdir(parents=True)
        (bundled / "manifest.json").write_text(json.dumps({"id": "alis-intergration", "version": "1.0.0", "hostApi": 1}), encoding="utf-8")
        installer_code = f"""#!/usr/bin/env python3
import json, pathlib, sys
args = sys.argv[1:]
plugin_dir = pathlib.Path(__file__).resolve().parents[1]
event = {{"args": args, "pluginDirExisted": plugin_dir.is_dir()}}
with open({str(log_file)!r}, "a", encoding="utf-8") as fh:
    fh.write(json.dumps(event) + "\\n")
print(json.dumps({{"ok": True, "hook": "nexus", "uninstall": "--uninstall" in args}}))
"""
        inst_path = plugin_scripts / "install_nexus.py"
        inst_path.write_text(installer_code, encoding="utf-8")
        inst_path.chmod(0o755)

        # 1. Generalized _post_install_plugin_hook works for non-alis_files plugins
        res = manager._post_install_plugin_hook(home, "nexus", package_dir=bundled)
        assert res and res.get("hook") == "nexus" and res.get("uninstall") is False, res

        # 2. Built-in nexus cannot be removed via remove-plugin; removable plugins run _pre_remove_plugin_hook BEFORE rmtree
        installed_plugin = home / "plugins/nexus/scripts"
        installed_plugin.mkdir(parents=True)
        p_inst = installed_plugin / "install_nexus.py"
        p_inst.write_text(installer_code, encoding="utf-8")
        p_inst.chmod(0o755)
        sr_plugin = home / "plugins/spaced_repetition/scripts"
        sr_plugin.mkdir(parents=True)
        sr_inst = sr_plugin / "install_spaced_repetition.py"
        sr_inst.write_text(installer_code.replace('"nexus"', '"spaced_repetition"'), encoding="utf-8")
        sr_inst.chmod(0o755)
        manager.discovery.save_installed_plugins(home, ["nexus", "spaced_repetition"])

        try:
            manager.operate("remove-plugin", home, shell, plugin_id="nexus")
            raise AssertionError("Built-in nexus plugin removal must be rejected")
        except ValueError:
            pass
        assert (home / "plugins/nexus").exists(), "built-in nexus dir must remain intact"

        log_file.unlink(missing_ok=True)
        rm_res = manager.operate("remove-plugin", home, shell, plugin_id="spaced_repetition")
        assert rm_res["ok"] is True
        assert not (home / "plugins/spaced_repetition").exists(), "removable plugin dir should be removed"
        events = [json.loads(line) for line in log_file.read_text(encoding="utf-8").splitlines() if line.strip()]
        assert len(events) == 1 and "--uninstall" in events[0]["args"] and events[0]["pluginDirExisted"] is True, events

        # 3. _pre_remove_plugin_hook runs BEFORE shutil.rmtree in remove (full package)
        #    covering BOTH home/plugins AND release package_dir/plugins
        if not installed_plugin.exists():
            installed_plugin.mkdir(parents=True)
            p_inst.write_text(installer_code, encoding="utf-8")
            p_inst.chmod(0o755)
        fake_sha = "a" * 40
        rel_dir = home / "releases" / fake_sha
        rel_tlp_scripts = rel_dir / "plugins/tlp/scripts"
        rel_tlp_scripts.mkdir(parents=True)
        (rel_dir / "manifest.json").write_text(
            json.dumps({"id": "alis-intergration", "version": "1.0.0", "hostApi": 1}),
            encoding="utf-8",
        )
        tlp_inst = rel_tlp_scripts / "install_tlp.py"
        tlp_inst.write_text(installer_code.replace('"nexus"', '"tlp"'), encoding="utf-8")
        tlp_inst.chmod(0o755)
        manager.switch(home, fake_sha)
        log_file.unlink(missing_ok=True)
        with mock.patch.object(manager, "package_good", return_value=True):
            rm_all = manager.operate("remove", home, shell)
        assert rm_all["ok"] is True
        assert not (home / "plugins").exists()
        events = [json.loads(line) for line in log_file.read_text(encoding="utf-8").splitlines() if line.strip()]
        assert len(events) == 2 and all("--uninstall" in e["args"] and e["pluginDirExisted"] is True for e in events), events

    print("PASS: alis-intergration-manager pre-remove & generalized post-install hooks")


def _make_png(w: int, h: int) -> bytes:
    raw = b"".join(b"\x00" + b"\x40\x80\xc0\xff" * w for _ in range(h))
    def chunk(tag: bytes, data: bytes) -> bytes:
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(raw))
        + chunk(b"IEND", b"")
    )


def _check_qml_runtime() -> None:
    qs_bin = subprocess.run(["which", "qs"], capture_output=True, text=True).stdout.strip()
    if not qs_bin:
        print("SKIP: qs binary not available for offscreen QML runtime checks")
        return

    with tempfile.TemporaryDirectory(prefix="alis-wave2-qml-") as tmp:
        folder = Path(tmp)
        for entry in ["modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        clip_dir = folder / "clipdecode"
        clip_dir.mkdir()
        (clip_dir / "1").write_bytes(_make_png(800, 400))
        (clip_dir / "2").write_bytes(_make_png(40, 20))
        (folder / "shell.qml").write_text(
            r'''
import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.sidebarRight.pomodoro

Scope {
    id: root
    Component.onCompleted: {
        Quickshell.watchFiles = false
    }

    Favicon {
        id: badFav
        visible: false
        url: "https://vertexaisearch.google.com/foo"
        displayText: "evil'$(id)../etc"
    }
    Favicon {
        id: dotdotFav
        visible: false
        url: "https://a..b.example.com/x"
    }
    Favicon {
        id: goodFav
        visible: false
        url: "https://archlinux.org/packages/"
    }

    CliphistImage {
        id: clipBig
        visible: true
        entry: "1\t[[ binary data 20 KiB png 800x400 ]]"
        imageDecodePath: "__CLIP_DIR__"
        maxWidth: 160
        maxHeight: 100
    }
    CliphistImage {
        id: clipSmall
        visible: true
        entry: "2\t[[ binary data 1 KiB png 40x20 ]]"
        imageDecodePath: "__CLIP_DIR__"
        maxWidth: 160
        maxHeight: 100
    }
    CliphistImage {
        id: clipZero
        visible: true
        entry: "2\t[[ binary data 1 KiB png 40x20 ]]"
        imageDecodePath: "__CLIP_DIR__"
        maxWidth: 0
        maxHeight: 0
    }

    Loader {
        id: swLoader
        active: false
        sourceComponent: Stopwatch {
            width: 320
            height: 240
            visible: true
        }
    }

    Timer {
        interval: 250
        running: true
        repeat: false
        onTriggered: {
            try {
                function check(cond, msg) {
                    if (!cond) throw new Error(msg)
                }

                // 1. CustomWidgets ID validation
                check(CustomWidgets.isValidWidgetId("my-widget_01"), "valid id rejected")
                check(!CustomWidgets.isValidWidgetId(""), "empty id accepted")
                check(!CustomWidgets.isValidWidgetId("../escape"), "traversal id accepted")
                check(!CustomWidgets.isValidWidgetId("a/b"), "slash id accepted")
                check(!CustomWidgets.isValidWidgetId("-leading-dash"), "leading dash accepted")
                check(!CustomWidgets.isValidWidgetId("bad$(id)"), "shell sub accepted")
                check(!CustomWidgets.isValidWidgetId("a".repeat(65)), "65-char id accepted")
                check(CustomWidgets.isValidWidgetId("a".repeat(64)), "64-char id rejected")

                // 2. Favicon domain validation + layer gating
                check(badFav.domainName === "", "malicious favicon domain not rejected: " + badFav.domainName)
                check(badFav.faviconUrl === "", "malicious favicon url not cleared")
                check(dotdotFav.domainName === "", "dotdot favicon domain not rejected")
                check(goodFav.domainName === "archlinux.org", "valid favicon domain rejected: " + goodFav.domainName)
                check(goodFav.layer.enabled === false, "hidden favicon must not enable layer")

                // 3. TimerService stopwatch gating
                check(TimerService._stopwatchHighFreqConsumers === 0, "expected 0 stopwatch consumers initially")
                check(TimerService._stopwatchHighFreqActive === false, "high-freq stopwatch must be inactive without UI")
                swLoader.active = true
                check(TimerService._stopwatchHighFreqConsumers === 1, "mounted Stopwatch must register consumer")
                check(TimerService._stopwatchHighFreqActive === true, "high-freq stopwatch must activate when mounted & unlocked")
                GlobalStates.screenLocked = true
                check(TimerService._stopwatchHighFreqActive === false, "high-freq stopwatch must stop while screenLocked")
                GlobalStates.screenLocked = false
                check(TimerService._stopwatchHighFreqActive === true, "high-freq stopwatch must resume on unlock")
                swLoader.active = false
                check(TimerService._stopwatchHighFreqConsumers === 0, "destroyed Stopwatch must unregister consumer")

                // 4. Audio REAL _stepRamp() convergence + max-ticks protection-safe cap
                const oldMaxTicks = Audio._rampMaxTicks
                check(oldMaxTicks === 60, "expected _rampMaxTicks === 60")
                Config.options.audio.protection.enable = true
                Config.options.audio.protection.maxAllowedIncrease = 10
                Audio._rampTarget = 0.80
                Audio._rampCurrent = 0.10
                Audio._rampTicks = 0
                let steps = 0
                while (Audio._stepRamp(true)) {
                    steps++
                    check(steps <= 65, "Audio._stepRamp failed to terminate")
                }
                check(Math.abs(Audio._rampCurrent - 0.80) < 1e-6, "Audio._stepRamp did not converge to 0.80: " + Audio._rampCurrent)
                check(Audio._rampTicks <= 60, "Audio._stepRamp exceeded max ticks: " + Audio._rampTicks)

                // With tiny maxAllowedIncrease (1%, step=0.008), 0.0 -> 1.0 hits cap at tick 60
                // and MUST stop safely without an illegal upward jump to 1.0
                Config.options.audio.protection.maxAllowedIncrease = 1
                Audio._rampTarget = 1.0
                Audio._rampCurrent = 0.0
                Audio._rampTicks = 0
                let capSteps = 0
                while (Audio._stepRamp(true)) {
                    capSteps++
                    check(capSteps <= 65, "capped Audio._stepRamp failed to terminate")
                }
                check(Audio._rampTicks === 60, "expected cap hit at tick 60, got " + Audio._rampTicks)
                check(Audio._rampCurrent > 0.45 && Audio._rampCurrent < 0.52,
                    "capped upward ramp must not make an illegal jump straight to 1.0: " + Audio._rampCurrent)

                // Downward jump hitting cap is always safe to finish at target
                Audio._rampTarget = 0.0
                Audio._rampCurrent = 1.0
                Audio._rampTicks = 0
                while (Audio._stepRamp(true)) {}
                check(Audio._rampTicks === 60 && Audio._rampCurrent === 0.0,
                    "capped downward ramp should finish cleanly at target: " + Audio._rampCurrent)

                // 5. CliphistImage oversized bounding + small non-upscale + zero-bounds non-blank
                const bigImg = clipBig.children.find(c => c.objectName === "clipboardDecodedImage")
                const smallImg = clipSmall.children.find(c => c.objectName === "clipboardDecodedImage")
                const zeroImg = clipZero.children.find(c => c.objectName === "clipboardDecodedImage")
                check(clipBig._knownOversized === true, "800x400 must be flagged _knownOversized")
                check(bigImg.status === Image.Ready && bigImg.implicitWidth < 800 && bigImg.implicitHeight <= 200,
                    "800x400 should decode bounded below native size, got " + bigImg.implicitWidth + "x" + bigImg.implicitHeight)
                check(clipBig.implicitWidth === 160 && clipBig.implicitHeight === 80,
                    "clipBig layout size should stay 160x80, got " + clipBig.implicitWidth + "x" + clipBig.implicitHeight)
                check(clipSmall._knownOversized === false, "40x20 must NOT be flagged _knownOversized")
                check(smallImg.status === Image.Ready && smallImg.implicitWidth === 40 && smallImg.implicitHeight === 20,
                    "40x20 must NOT upscale, got " + smallImg.implicitWidth + "x" + smallImg.implicitHeight)
                check(clipSmall.implicitWidth === 40 && clipSmall.implicitHeight === 20,
                    "clipSmall layout size must remain 40x20, got " + clipSmall.implicitWidth + "x" + clipSmall.implicitHeight)
                check(clipZero._knownOversized === false && zeroImg.status === Image.Ready && zeroImg.implicitWidth === 40,
                    "zero maxWidth/maxHeight must not blank decode")

                console.info("WAVE2_QML_RUNTIME_PASS")
            } catch (e) {
                console.error("WAVE2_QML_RUNTIME_FAIL:", e.message)
            }
            Qt.quit()
        }
    }
}
'''.replace("__CLIP_DIR__", str(clip_dir)),
            encoding="utf-8",
        )

        env = os.environ.copy()
        env.pop("WAYLAND_DISPLAY", None)
        env.pop("DISPLAY", None)
        env["QT_QPA_PLATFORM"] = "offscreen"
        env["QT_QUICK_BACKEND"] = "software"
        env["XDG_CONFIG_HOME"] = str(folder / "cfg")
        env["XDG_STATE_HOME"] = str(folder / "state")
        env["XDG_CACHE_HOME"] = str(folder / "cache")

        proc = subprocess.run(
            [qs_bin, "-p", str(folder)],
            env=env,
            capture_output=True,
            text=True,
            timeout=20,
        )
        combined = proc.stdout + "\n" + proc.stderr
        if proc.returncode != 0 or "WAVE2_QML_RUNTIME_PASS" not in combined or "WAVE2_QML_RUNTIME_FAIL" in combined:
            print(combined)
            raise SystemExit(1)
    print("PASS: offscreen QML runtime checks (CustomWidgets, Favicon, TimerService/Stopwatch, Audio ramp)")


if __name__ == "__main__":
    _check_static_contracts()
    _check_intergration_manager_hooks()
    _check_qml_runtime()
    print("ALL ALIS WAVE-2 REGRESSION CHECKS PASSED")
