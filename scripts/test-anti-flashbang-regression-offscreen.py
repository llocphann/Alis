#!/usr/bin/env python3
"""Silent offscreen regression test for Anti-Flashbang attack, JND restore, veil sync,
speculative-shield debouncing, and 3-tier PowerRenderQuality sampler cadence.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def main() -> int:
    if not shutil.which("qs"):
        print("SKIP: offscreen anti-flashbang regression requires Quickshell")
        return 0

    with tempfile.TemporaryDirectory(prefix="alis-antiflash-offscreen-") as tmp:
        folder = Path(tmp)
        for entry in [
            "modules",
            "services",
            "GlobalStates.qml",
            "qmldir",
            "assets",
            "scripts",
            "defaults",
            "translations",
            "native",
        ]:
            (folder / entry).symlink_to(ROOT / entry)

        config_dir = folder / "config/alis"
        config_dir.mkdir(parents=True, exist_ok=True)
        cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg["light"]["antiFlashbang"]["enable"] = False
        cfg["light"]["antiFlashbang"]["darkOnly"] = False
        cfg["light"]["antiFlashbang"]["threshold"] = 0.25
        cfg["light"]["antiFlashbang"]["strength"] = 0.90
        cfg["light"]["antiFlashbang"]["minMultiplier"] = 0.15
        cfg["light"]["antiFlashbang"]["responseMs"] = 50
        (config_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

        sysfs_dir = folder / "sysfs/test-backlight"
        sysfs_dir.mkdir(parents=True, exist_ok=True)
        (sysfs_dir / "brightness").write_text("6000\n", encoding="utf-8")
        (sysfs_dir / "max_brightness").write_text("10000\n", encoding="utf-8")
        write_log = folder / "writes.log"
        write_log.write_text("", encoding="utf-8")

        (folder / "shell.qml").write_text(
            r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss.looks

ShellRoot {
    id: root
    property int checks: 0
    Component.onCompleted: Quickshell.watchFiles = false

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 640
        implicitHeight: 480
        color: "#0b0f14"
    }

    AntiFlashbangSampler {
        id: cadenceSampler
        outputName: "eDP-1"
        active: false
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function check(ok, msg) {
            root.checks++
            if (!ok) throw new Error(msg)
        }

        function runChecks() {
            try {
                tryCompare(Config, "ready", true, 6000)
                tryVerify(() => Brightness.monitors.length > 0 && Brightness.monitors[0].ready, 6000,
                    "Brightness monitor did not initialize")
                const mon = Brightness.getMonitorForScreen(win.screen) ?? Brightness.monitors[0]
                check(mon !== null && mon.ready && mon.rawMaxBrightness === 10000,
                    "expected rawMaxBrightness=10000, got " + (mon ? mon.rawMaxBrightness : "null"))
                check(Math.abs(mon.brightness - 0.60) < 0.002,
                    "expected base brightness=0.60, got " + mon.brightness)

                // 1. 3-tier PowerRenderQuality sampler cadence checks
                AbyssRenderPolicy._testProfileOverride = "performance"
                wait(10)
                check(cadenceSampler.steadyWatchIntervalMs === 80 && cadenceSampler.burstWatchIntervalMs === 33,
                    "performance tier cadence mismatch: " + cadenceSampler.steadyWatchIntervalMs + "/" + cadenceSampler.burstWatchIntervalMs)
                AbyssRenderPolicy._testProfileOverride = "balanced"
                wait(10)
                check(cadenceSampler.steadyWatchIntervalMs === 120 && cadenceSampler.burstWatchIntervalMs === 33,
                    "balanced tier cadence mismatch: " + cadenceSampler.steadyWatchIntervalMs + "/" + cadenceSampler.burstWatchIntervalMs)
                AbyssRenderPolicy._testProfileOverride = "power-saver"
                wait(10)
                check(cadenceSampler.steadyWatchIntervalMs === 180 && cadenceSampler.burstWatchIntervalMs === 50,
                    "power-saver tier cadence mismatch: " + cadenceSampler.steadyWatchIntervalMs + "/" + cadenceSampler.burstWatchIntervalMs)
                AbyssRenderPolicy._testProfileOverride = ""

                const screenScope = Brightness.getAntiFlashbangScopeForScreen(win.screen)
                    ?? Brightness.getAntiFlashbangScopeForScreen(Brightness.monitors[0].screen)
                check(screenScope !== null, "Brightness per-screen anti-flashbang Scope not found")
                const screenName = screenScope.modelData.name
                screenScope.sampler.outputName = ""

                Config.setNestedValue("light.antiFlashbang.darkOnly", false)
                Config.setNestedValue("light.antiFlashbang.enable", true)
                wait(50)
                check(Brightness.antiFlashbangActive === true, "antiFlashbangActive did not turn true")

                // 2. Urgent _dimmingDrop MUST bypass 32ms setTimer cooldown on flash onset!
                screenScope._lastTransitionMs = 0
                screenScope._handleMeasuredSample(32.0) // moderate dim starts setTimer
                check(mon.brightnessMultiplier < 0.99, "moderate bright sample did not dim")
                screenScope._handleMeasuredSample(98.0) // immediate white spike (< 5ms later!)
                check(mon._dimmingDrop === true && mon.multipliedBrightness < 0.16,
                    "urgent flashbang spike did not drop multipliedBrightness immediately")
                check(mon._lastSyncedRaw <= 2200,
                    "urgent _dimmingDrop was delayed by setTimer! _lastSyncedRaw=" + mon._lastSyncedRaw)

                // Wait for hwWrite + veilSyncTimer and verify _effectivePaintedVeilAlpha stays 0 while deferVeilPaint=true
                tryVerify(() => mon.veilOpacity < 0.02, 1200, "optical veil did not clear after hw settle")
                wait(30)
                check(screenScope._renderedVeilAlpha < 0.02,
                    "_renderedVeilAlpha leaked non-zero despite deferVeilPaint=true: " + screenScope._renderedVeilAlpha)

                // 3. Returning to dark must restore EXACT raw=6000 even if intermediate release was near 6000 (JND deadband check)
                // Simulate settling near 0.995 * 6000 = 5970 (within 0.6% JND deadband) then exact 1.0 -> 6000!
                mon.setBrightnessMultiplier(0.995, false)
                tryVerify(() => Math.abs(mon.brightnessMultiplier - 0.995) < 0.001, 500, "near-full mult settle failed")
                screenScope._handleMeasuredSample(4.0)
                tryVerify(() => mon.brightnessMultiplier === 1.0 && mon._lastSyncedRaw === 6000, 1500,
                    "exact raw=6000 restore was blocked by JND deadband! _lastSyncedRaw=" + mon._lastSyncedRaw)

                // 4. Speculative shield must NOT be cleared by stale dark frame at t < 28ms,
                //    MUST hand off immediately on bright frame even at t < 28ms,
                //    and MUST clear cleanly on dark frame at t >= 28ms.
                NiriService.workspaces = { "ws-a": { id: "ws-a", output: screenName } }
                NiriService.windowOpened({ id: 901, app_id: "new-app", title: "Loading", workspace_id: "ws-a" })
                check(mon.speculativeVeilMultiplier < 0.65 && mon.deferVeilPaint === false,
                    "new unseen window did not raise painted speculative shield")
                wait(30)
                check(screenScope._effectivePaintedVeilAlpha > 0.35 && screenScope._renderedVeilAlpha > 0.35,
                    "_effectivePaintedVeilAlpha must reflect painted speculative veil")

                // Fresh unseen window: stale dark sample at t~2ms (< 28ms) must NOT drop speculative shield
                NiriService.windowOpened({ id: 902, app_id: "new-app-2", title: "WhiteDoc", workspace_id: "ws-a" })
                screenScope._handleMeasuredSample(5.0)
                check(mon.speculativeVeilMultiplier < 0.65,
                    "stale dark sample < 28ms prematurely cleared speculative shield!")

                // Bright sample even at < 28ms MUST immediately engage full dimming & clear speculative veil
                screenScope._handleMeasuredSample(95.0)
                check(mon.brightnessMultiplier < 0.25 && mon.speculativeVeilMultiplier > 0.99,
                    "bright sample must immediately replace speculative shield with real dimming")

                // Wait past the 26ms commit guard before feeding post-recovery dark sample
                wait(35)
                screenScope._handleMeasuredSample(4.0)
                tryVerify(() => mon.brightnessMultiplier === 1.0 && mon._hwSettledMultiplier > 0.99 && mon._lastSyncedRaw === 6000,
                    1500, "reset to dark failed")
                NiriService.windowOpened({ id: 903, app_id: "dark-app", title: "DarkTerm", workspace_id: "ws-a" })
                check(mon.speculativeVeilMultiplier < 0.65, "expected speculative shield for ws-a dark-app")
                wait(36)
                screenScope._handleMeasuredSample(5.0)
                check(mon.speculativeVeilMultiplier > 0.99 && mon.veilOpacity === 0,
                    "post-paint dark sample >= 32ms did not clear speculative shield: spec="
                    + mon.speculativeVeilMultiplier + " veil=" + mon.veilOpacity
                    + " age=" + (Date.now() - screenScope._lastTransitionMs)
                    + " guard=" + (screenScope._veilCommitGuardUntilMs - Date.now()))

                Config.setNestedValue("light.antiFlashbang.enable", false)
                tryVerify(() => !Brightness.antiFlashbangActive && mon._lastSyncedRaw === 6000, 1200,
                    "disable did not restore raw=6000")

                console.info("ANTI_FLASHBANG_OFFSCREEN_PASS checks=" + root.checks)
            } catch (e) {
                console.error("ANTI_FLASHBANG_OFFSCREEN_FAIL", e.message, e.stack)
            }
            Qt.quit()
        }
    }

    Timer { interval: 100; running: true; onTriggered: tc.runChecks() }
}
''',
            encoding="utf-8",
        )

        env = dict(
            os.environ,
            QT_QPA_PLATFORM="offscreen",
            QSG_RHI_BACKEND="software",
            XDG_RUNTIME_DIR=str(folder / "runtime"),
            XDG_CONFIG_HOME=str(folder / "config"),
            XDG_STATE_HOME=str(folder / "state"),
            XDG_CACHE_HOME=str(folder / "cache"),
            XDG_DATA_HOME=str(folder / "data"),
            ALIS_BACKLIGHT_SYSFS_DIR=str(folder / "sysfs"),
            ALIS_BACKLIGHT_WRITE_LOG=str(write_log),
            XDG_CURRENT_DESKTOP="niri",
            NIRI_SOCKET=str(folder / "fake-niri.sock"),
            ANTI_TEST_FRAME="synthetic",
        )
        (folder / "runtime").mkdir(mode=0o700, exist_ok=True)
        for key in ("WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "QS_CONFIG_NAME", "QS_CONFIG_PATH", "QS_MANIFEST"):
            env.pop(key, None)

        proc = subprocess.run(
            ["qs", "-p", str(folder), "--no-color"],
            env=env,
            capture_output=True,
            text=True,
            timeout=25,
        )
        output = proc.stdout + "\n" + proc.stderr
        bad = [
            "ANTI_FLASHBANG_OFFSCREEN_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Unable to assign",
            "is not a type",
        ]
        if proc.returncode or "ANTI_FLASHBANG_OFFSCREEN_PASS" not in output or any(tok in output for tok in bad):
            print(output)
            return 1

        writes = [int(v) for v in write_log.read_text(encoding="utf-8").splitlines() if v.strip()]
        if not writes or writes[-1] != 6000 or min(writes) > 2200:
            print("Unexpected backlight write sequence:", writes)
            return 1

        for line in output.splitlines():
            if "ANTI_FLASHBANG_OFFSCREEN_PASS" in line:
                print(line.strip(), "writes=" + str(writes))
        print("PASS: urgent drop bypasses setTimer, exact JND restore, painted-only veil history & speculative shield timing")
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
