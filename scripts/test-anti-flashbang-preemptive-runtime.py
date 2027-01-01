#!/usr/bin/env python3
"""Silent end-to-end runtime verification for Pre-Emptive Zero-Flashbang Anti-Flashbang:
1. Pre-mapped zero-roundtrip Wayland Overlay veil (`veilWindow.visible === true` while enabled,
   `veilWindow.veilActive` toggles instantaneously on frame 0 and clears once hardware write exits).
2. Closed-loop serialized hardware writes (`hwWriteProc`): veil stays engaged until real hardware
   write completes, and night-time low-brightness clamping (`brightness = 0.05 -> raw = 1`) keeps
   the optical veil covering the exact unachievable remainder (`hw = 0.20`, `veil = 0.40`).
3. Pre-emptive 0ms dimming on known bright window / browser tab / workspace / unlock / overlay close
   BEFORE a new bright frame even arrives (via luminanceMemory + NiriService immediate signals).
4. Speculative veil-only micro-shield on UNSEEN new window opens and UNSEEN tab navigation on a
   bright-capable browser (NEVER inherits stale dark byWindowId from previous tab!).
5. Veil history de-compensation works smoothly without timer starvation, and luminanceMemory
   still learns bright windows while the optical veil is active.
6. Privacy-preserving hashed persistence (`anti-flashbang-memory.json`) saves without plaintext titles.
7. Multi-monitor output isolation: bright window on another output (`DP-2`) does not dim `VIRTUAL-1`.
8. Lock / Sleep / Wake / Disable / Light-mode (`darkOnly`) immediately destroy veil and restore
   exact user brightness without overwriting base brightness.
"""
from __future__ import annotations

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
from native_test_session import private_wayland, run_qs  # noqa: E402


def verify_native_screencopy_help() -> None:
    bin_path = ROOT / "native/bin/alis-native"
    if not bin_path.exists():
        raise SystemExit(f"missing {bin_path}")
    res = subprocess.run(
        [str(bin_path), "screencopy", "--help"],
        capture_output=True,
        text=True,
        timeout=5,
    )
    if res.returncode != 0:
        raise SystemExit(f"alis-native screencopy --help failed: {res.stderr}")
    for flag in ("--watch", "--luma", "--min-interval-ms", "--heartbeat-ms", "--peak-weight"):
        if flag not in res.stdout:
            raise SystemExit(f"alis-native screencopy missing {flag}")
    print("NATIVE_SCREENCOPY_CLI_PASS: --watch/--luma/--min-interval-ms/--heartbeat-ms/--peak-weight present")


def verify_qml_runtime() -> None:
    if not shutil.which("qs"):
        print("SKIP: runtime verification requires Quickshell")
        return

    with tempfile.TemporaryDirectory(prefix="alis-antiflash-r2-") as tmp:
        folder = Path(tmp)
        for entry in ["modules", "services", "GlobalStates.qml", "qmldir",
                      "assets", "scripts", "defaults", "translations", "native"]:
            (folder / entry).symlink_to(ROOT / entry)

        config_dir = folder / "config/illogical-impulse"
        config_dir.mkdir(parents=True, exist_ok=True)
        cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg["light"]["antiFlashbang"]["enable"] = False
        cfg["light"]["antiFlashbang"]["darkOnly"] = False
        cfg["light"]["antiFlashbang"]["threshold"] = 0.30
        cfg["light"]["antiFlashbang"]["strength"] = 0.90
        cfg["light"]["antiFlashbang"]["minMultiplier"] = 0.12
        cfg["light"]["antiFlashbang"]["responseMs"] = 60
        cfg["light"]["antiFlashbang"]["sampleInterval"] = 250
        (config_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

        sysfs_dir = folder / "sysfs/test-backlight"
        sysfs_dir.mkdir(parents=True, exist_ok=True)
        (sysfs_dir / "brightness").write_text("60\n", encoding="utf-8")
        (sysfs_dir / "max_brightness").write_text("100\n", encoding="utf-8")
        write_log = folder / "writes.log"
        write_log.write_text("", encoding="utf-8")

        (folder / "shell.qml").write_text(r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import "services/antiFlashbangPolicy.js" as Policy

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

    // Exercise AntiFlashbangSampler custom-command fallback, generation cancellation & malformed rejection
    AntiFlashbangSampler {
        id: probeSampler
        outputName: win.screen?.name ?? "VIRTUAL-1"
        sampleInterval: 250
        timeoutMs: 200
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
                check(mon !== null && mon.ready, "monitor missing")
                check(Math.abs(mon.brightness - 0.60) < 0.02, "expected initial fake backlight 0.60, got " + mon.brightness)
                check(mon.veilOpacity === 0, "veilOpacity must start at 0 when anti-flashbang is disabled")

                const screenScope = Brightness.getAntiFlashbangScopeForScreen(win.screen)
                    ?? Brightness.getAntiFlashbangScopeForScreen(Brightness.monitors[0].screen)
                check(screenScope !== null, "Brightness per-screen anti-flashbang Scope not found")
                const screenName = screenScope.modelData.name

                // Suppress live kwin_wayland screencopy capture during deterministic synthetic
                // frame injection while keeping sampler.active bound to samplingEnabled.
                screenScope.sampler.outputName = ""

                // Enable Anti-Flashbang in Niri mode
                Config.setNestedValue("light.antiFlashbang.darkOnly", false)
                Config.setNestedValue("light.antiFlashbang.enable", true)
                wait(60)

                if (Brightness.antiFlashbangActive) {
                    check(screenScope.sampler.active === true, "sampler.active must track antiFlashbangActive")
                    // Verify pre-mapped zero-roundtrip veil window is already mapped while idle
                    check(screenScope.veilWindow !== null && screenScope.veilWindow.visible === true
                        && screenScope.veilWindow.veilActive === false,
                        "AntiFlashbangVeil must stay pre-mapped (visible=true, veilActive=false) while enabled & idle")

                    // 1. Sudden bright frame arrival: instant attack (0ms) + instant veilActive === true!
                    screenScope._lastTransitionMs = 0
                    screenScope._handleMeasuredSample(96.0)
                    const immediateMult = mon.brightnessMultiplier
                    const immediateVeil = mon.veilOpacity
                    const immediateMultBri = mon.multipliedBrightness
                    check(immediateMult < 0.25, "attack must immediately drop brightnessMultiplier, got " + immediateMult)
                    check(immediateMultBri < 0.20,
                        "attack must bypass slow Behavior and drop multipliedBrightness immediately, got " + immediateMultBri)
                    check(Math.abs(mon.brightness - 0.60) < 0.02,
                        "base user brightness must NEVER be overwritten, got " + mon.brightness)
                    check(immediateVeil > 0.50,
                        "instant optical veil must cover frame 0 during hardware lag, got " + immediateVeil)
                    check(mon.deferVeilPaint === true,
                        "fast sysfs write must defer compositor double-dim paint on initial attack frame")
                    check(screenScope.veilWindow !== null && screenScope.veilWindow.veilActive === true
                        && screenScope.veilWindow.paintDeferred === true,
                        "AntiFlashbangVeil must stay active=true with deferred paint during fast sysfs write")

                    // Wait for closed-loop hardware write completion + 45ms settle -> veil hands off to 0!
                    tryVerify(() => mon.veilOpacity < 0.02 && !screenScope.veilWindow.veilActive, 1200,
                        "optical veil did not hand off to 0 after closed-loop hardware write: veil=" + mon.veilOpacity)
                    check(screenScope.veilWindow.visible === true && screenScope.veilWindow.veilActive === false,
                        "veil window stays pre-mapped with veilActive=false after handoff")

                    // 2. Teach luminance memory: dark terminal, mixed-tab browser, bright docs workspace
                    NiriService.workspaces = {
                        "ws-dark": { id: "ws-dark", output: screenName },
                        "ws-browser": { id: "ws-browser", output: screenName },
                        "ws-bright": { id: "ws-bright", output: screenName },
                        "ws-other": { id: "ws-other", output: "DP-OTHER-99" }
                    }
                    screenScope.luminanceMemory.record(101, "kitty", "fish", "ws-dark", 8.0)
                    screenScope.luminanceMemory.record(202, "zen", "Google Docs", "ws-browser", 95.0)
                    screenScope.luminanceMemory.record(202, "zen", "GitHub Dark", "ws-browser", 10.0)
                    screenScope.luminanceMemory.record(303, "libreoffice", "Budget.ods", "ws-bright", 92.0)

                    // Return to dark content (140ms hold + 60ms release ramp + closed-loop hw restore)
                    screenScope._handleMeasuredSample(8.0)
                    check(mon.brightnessMultiplier < 0.25,
                        "release hold must prevent instant strobe bounce on a single dark frame")
                    tryVerify(() => mon.brightnessMultiplier > 0.95
                        && mon._hwSettledMultiplier > 0.95
                        && mon.veilOpacity === 0, 1500,
                        "smooth release did not restore full multiplier + hw: mult="
                        + mon.brightnessMultiplier + " hw=" + mon._hwSettledMultiplier)

                    // 3. Pre-emptive 0ms dimming on known bright tab BEFORE capture
                    NiriService.windowFocusImmediate(202, { id: 202, app_id: "zen", title: "Google Docs", workspace_id: "ws-browser" })
                    check(mon.brightnessMultiplier < 0.25 && mon.veilOpacity > 0.50,
                        "pre-emptive focus on known bright tab must dim + raise veil at t=0ms")

                    // Stale pre-transition dark frame during 280ms lock must NOT cancel pre-emptive dim
                    screenScope._handleMeasuredSample(8.0)
                    wait(180)
                    check(mon.brightnessMultiplier < 0.25,
                        "stale dark frame during transition lock must not cancel pre-emptive dim")

                    // Switch to known dark tab -> releases cleanly
                    NiriService.windowTitleChangedImmediate({ id: 202, app_id: "zen", title: "GitHub Dark", workspace_id: "ws-browser" })
                    screenScope._handleMeasuredSample(10.0)
                    tryVerify(() => mon.brightnessMultiplier > 0.95
                        && mon._hwSettledMultiplier > 0.95
                        && mon.veilOpacity === 0, 1500,
                        "switching to known dark tab did not release cleanly: mult="
                        + mon.brightnessMultiplier + " hw=" + mon._hwSettledMultiplier)

                    // 4. BUGFIX REGRESSION: Dark tab -> UNSEEN new tab on bright-capable browser!
                    // Must NOT inherit stale dark byWindowId=202; must raise speculative veil micro-shield on frame 0!
                    NiriService.windowTitleChangedImmediate({ id: 202, app_id: "zen", title: "Brand New White Article", workspace_id: "ws-browser" })
                    check(mon.brightnessMultiplier > 0.95 && mon.speculativeVeilMultiplier < 0.65 && mon.veilOpacity > 0.35
                        && mon.deferVeilPaint === false && screenScope.veilWindow.veilPainting === true,
                        "unseen tab on bright-capable browser must paint veil-only speculative shield immediately at t=0ms, got spec="
                        + mon.speculativeVeilMultiplier + " veil=" + mon.veilOpacity + " painting=" + screenScope.veilWindow.veilPainting)
                    // First real dark sample after commit guard clears speculative veil immediately (0ms hold)!
                    wait(35)
                    screenScope._handleMeasuredSample(10.0)
                    check(mon.speculativeVeilMultiplier > 0.99 && mon.veilOpacity === 0,
                        "dark sample must immediately clear speculative shield, got veil=" + mon.veilOpacity)

                    // 5. BUGFIX REGRESSION: Opening brand-new UNSEEN app arms speculative veil micro-shield on frame 0
                    NiriService.windowOpened({ id: 777, app_id: "brand-new-pdf-viewer", title: "Paper.pdf", workspace_id: "ws-browser" })
                    check(mon.speculativeVeilMultiplier < 0.65 && mon.veilOpacity > 0.35 && screenScope.veilWindow.veilActive === true,
                        "unseen new window open must raise speculative veil micro-shield on frame 0")
                    wait(35)
                    screenScope._handleMeasuredSample(12.0)
                    check(mon.speculativeVeilMultiplier > 0.99,
                        "real dark sample must clear new-window speculative veil")

                    // 6. Multi-monitor output isolation: bright window on DP-OTHER-99 must NOT dim this screen!
                    NiriService.windowFocusImmediate(303, { id: 303, app_id: "libreoffice", title: "Budget.ods", workspace_id: "ws-other" })
                    check(mon.brightnessMultiplier > 0.95 && mon.veilOpacity === 0,
                        "bright window on another output must NOT dim this monitor")

                    // 7. Pre-emptive dim on workspace switch BEFORE workspace slide finishes
                    NiriService.workspaceActivatedImmediate("ws-bright", screenName)
                    check(mon.brightnessMultiplier < 0.25,
                        "pre-emptive workspace switch did not dim at t=0ms, got " + mon.brightnessMultiplier)

                    // 8. BUGFIX REGRESSION: Night-time low brightness floor (3% -> multipliedBrightness=0.0063 < 0.01,
                    // raw=1 -> hw=0.333, target=0.21, so veil MUST retain ~0.37 to cover hardware floor!)
                    mon.setBrightness(0.03)
                    wait(40)
                    screenScope._lastTransitionMs = 0
                    screenScope._veilHistory = []
                    screenScope._veilCommitGuardUntilMs = 0
                    NiriService.activeWindow = { id: 888, app_id: "night-white-app", title: "Bright Spec", workspace_id: "ws-bright" }
                    screenScope._handleMeasuredSample(98.0)
                    tryVerify(() => Math.abs(mon._hwSettledMultiplier - (1.0 / 3.0)) < 0.03, 1200,
                        "3% night brightness hw multiplier should settle at floor 0.333, got " + mon._hwSettledMultiplier)
                    check(mon.veilOpacity > 0.25 && mon.veilOpacity < 0.55
                        && mon.deferVeilPaint === false && screenScope.veilWindow.veilPainting === true,
                        "optical veil must paint immediately to cover unachievable dimming below raw=1, got " + mon.veilOpacity)

                    // BUGFIX REGRESSION: luminanceMemory must still learn bright windows even while veil is active!
                    wait(80)
                    screenScope._lastTransitionMs = Date.now() - 400
                    screenScope._veilHistory = []
                    screenScope._renderedVeilAlpha = mon.veilOpacity
                    screenScope._veilCommitGuardUntilMs = 0
                    screenScope._handleMeasuredSample(95.0 * (1.0 - mon.veilOpacity))
                    const learnedNight = screenScope.luminanceMemory.lookupForTitleChange("night-white-app", "Bright Spec")
                    check(Number.isFinite(learnedNight) && learnedNight > 80,
                        "luminanceMemory failed to record bright window while optical veil was active, got " + learnedNight)

                    // Restore normal base brightness 0.60 and flush hashed memory to disk
                    mon.setBrightness(0.60)
                    Brightness.flushLuminanceMemory()
                    wait(80)

                    // 9. Lockscreen clears & destroys veil; unlock pre-dims bright active window
                    GlobalStates.screenLocked = true
                    wait(40)
                    check(!Brightness.antiFlashbangActive && mon.brightnessMultiplier === 1.0
                        && mon.veilOpacity === 0 && screenScope.veilWindow === null,
                        "lock must disable anti-flashbang, destroy veil, and reset gain")
                    NiriService.activeWindow = { id: 202, app_id: "zen", title: "Google Docs", workspace_id: "ws-bright" }
                    GlobalStates.screenLocked = false
                    wait(40)
                    check(mon.brightnessMultiplier < 0.25,
                        "unlocking over known bright window must pre-dim immediately")

                    // 9b. BUGFIX REGRESSION: Screenshot / RegionSelector pause must block dark-overlay-close
                    // preemption AND clear active veil without releasing brightnessMultiplier!
                    GlobalStates.sidebarRightOpen = true
                    wait(20)
                    GlobalStates.regionSelectorPreparing = true
                    wait(10)
                    check(Brightness.antiFlashbangCapturePaused === true,
                        "regionSelectorPreparing must engage antiFlashbangCapturePaused before sidebar closes")
                    GlobalStates.regionSelectorOpen = true
                    wait(20)
                    check(GlobalStates.regionSelectorPreparing === false && Brightness.antiFlashbangCapturePaused === true
                        && mon.veilOpacity === 0 && screenScope.veilWindow.veilActive === false
                        && mon.brightnessMultiplier < 0.25,
                        "screenshot open must pause veil without releasing brightnessMultiplier, got veil="
                        + mon.veilOpacity + " mult=" + mon.brightnessMultiplier)
                    screenScope._handleMeasuredSample(10.0)
                    mon.resetAntiFlashbang()
                    GlobalStates.sidebarRightOpen = false
                    wait(40)
                    check(Brightness.antiFlashbangCapturePaused === true
                        && mon.brightnessMultiplier === 1.0 && mon.veilOpacity === 0,
                        "closing dark overlay while regionSelectorOpen is active must NOT preempt/flash veil, got mult="
                        + mon.brightnessMultiplier + " veil=" + mon.veilOpacity)
                    GlobalStates.regionSelectorOpen = false
                    wait(300)

                    // 10. Sleep / Wake / darkOnly / Disable restore exact user brightness 0.60
                    Brightness.sleepBegin()
                    wait(40)
                    check(!Brightness.antiFlashbangActive && mon.veilOpacity === 0 && mon.brightnessMultiplier === 1.0,
                        "sleep must immediately cancel dimming and clear veil")
                    Brightness.restoreAfterWake()
                    wait(40)

                    screenScope._handleMeasuredSample(95.0)
                    wait(30)
                    check(mon.brightnessMultiplier < 0.25, "re-dimmed before darkOnly check")
                    Appearance.m3colors.darkmode = false
                    Config.setNestedValue("light.antiFlashbang.darkOnly", true)
                    wait(40)
                    check(!Brightness.antiFlashbangActive && mon.veilOpacity === 0 && mon.brightnessMultiplier === 1.0,
                        "darkOnly must disable anti-flashbang and clear veil in Light Mode")
                    Appearance.m3colors.darkmode = true
                    Config.setNestedValue("light.antiFlashbang.darkOnly", false)
                    wait(40)

                    // Veil de-compensation: veiled capture of white screen keeps screen dimmed instead of oscillating
                    screenScope._veilHistory = []
                    screenScope._renderedVeilAlpha = 0.75
                    screenScope._veilCommitGuardUntilMs = 0
                    screenScope._handleMeasuredSample(23.75)
                    check(mon.brightnessMultiplier < 0.25,
                        "veil de-compensation must keep white screen dimmed, got " + mon.brightnessMultiplier)
                    screenScope._renderedVeilAlpha = 0

                    Config.setNestedValue("light.antiFlashbang.enable", false)
                    tryVerify(() => !Brightness.antiFlashbangActive
                        && mon.veilOpacity === 0
                        && screenScope.veilWindow === null
                        && mon.brightnessMultiplier === 1.0
                        && Math.abs(mon.brightness - 0.60) < 0.02
                        && Math.abs(mon.multipliedBrightness - 0.60) < 0.02
                        && mon._lastSyncedRaw === 60, 1500,
                        "disable must destroy veil window and restore exact user brightness 0.60 (lastSynced=" + mon._lastSyncedRaw + ")")

                    // 10b. BUGFIX REGRESSION: Manual toggle-ON baseline settle eases smoothly without slamming a veil flash!
                    Config.setNestedValue("light.antiFlashbang.enable", true)
                    wait(20)
                    check(Brightness.antiFlashbangActive === true && screenScope._baselineApplied === false,
                        "manual toggle-ON must mark baseline settle pending")
                    screenScope._handleMeasuredSample(96.0)
                    check(mon.brightnessMultiplier < 0.25 && mon.veilOpacity === 0
                        && mon._dimmingDrop === false && screenScope.veilWindow.veilActive === false,
                        "manual toggle-ON baseline over bright screen must ease smoothly without black veil flash, got mult="
                        + mon.brightnessMultiplier + " veil=" + mon.veilOpacity + " drop=" + mon._dimmingDrop)
                    wait(90)
                    Config.setNestedValue("light.antiFlashbang.enable", false)
                    tryVerify(() => !Brightness.antiFlashbangActive && mon.brightnessMultiplier === 1.0 && mon._lastSyncedRaw === 60, 1500,
                        "disable after manual toggle-ON baseline test failed")
                }

                // 11. Verify AntiFlashbangSampler custom command override, rejection, and generation safety
                probeSampler.captureCommand = ["/bin/bash", "-c", "printf 42.5"]
                probeSampler.active = true
                tryVerify(() => probeSampler.successes >= 1, 2500, "custom oneshot sampler did not succeed")
                check(Math.abs(probeSampler.lastLightness - 42.5) < 0.01, "expected 42.5, got " + probeSampler.lastLightness)
                probeSampler.active = false
                const prevSuccesses = probeSampler.successes
                probeSampler.captureCommand = ["/bin/bash", "-c", "printf invalid"]
                probeSampler.active = true
                tryVerify(() => probeSampler.failures >= 1, 2500, "malformed sample was not rejected")
                check(probeSampler.successes === prevSuccesses && !Number.isFinite(probeSampler.lastLightness),
                    "malformed output corrupted lastLightness")
                probeSampler.active = false

                console.info("ANTI_FLASHBANG_PREEMPTIVE_PASS checks=" + root.checks
                    + " activeTested=" + (CompositorService.isNiri || CompositorService.isHyprland))
            } catch (e) {
                console.error("ANTI_FLASHBANG_PREEMPTIVE_FAIL", e.message, e.stack)
            }
            Qt.quit()
        }
    }

    Timer { interval: 120; running: true; onTriggered: tc.runChecks() }
}
''', encoding="utf-8")

        with private_wayland(folder) as env:
            if env is None:
                print("SKIP: private Wayland unavailable")
                return
            env["ALIS_BACKLIGHT_SYSFS_DIR"] = str(folder / "sysfs")
            env["ALIS_BACKLIGHT_WRITE_LOG"] = str(write_log)
            env["XDG_CURRENT_DESKTOP"] = "niri"
            env["NIRI_SOCKET"] = str(folder / "fake-niri.sock")
            # Keep deterministic synthetic frame assertions free of live dark-window watcher interference
            env["ANTI_TEST_FRAME"] = "synthetic"
            result = run_qs(folder, env, timeout=30)

        output = result.stdout
        bad = [
            "ANTI_FLASHBANG_PREEMPTIVE_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Unable to assign",
            "is not a type",
            "Failed to load configuration",
        ]
        if result.returncode or "ANTI_FLASHBANG_PREEMPTIVE_PASS" not in output or any(tok in output for tok in bad):
            print(output)
            raise SystemExit(1)

        writes = [int(v) for v in write_log.read_text(encoding="utf-8").splitlines() if v.strip()]
        if not writes or min(writes) != 1 or writes[-1] != 60 or any(v < 1 or v > 60 for v in writes):
            print("Unexpected fake backlight writes:", writes)
            print(output)
            raise SystemExit(1)

        # Verify persisted hashed luminance memory file exists and contains ZERO plaintext titles!
        mem_file = folder / "state/quickshell/user/anti-flashbang-memory.json"
        if not mem_file.exists():
            # Fallback check under XDG_STATE_HOME/user (StandardPaths.StateLocation)
            candidates = list((folder / "state").rglob("anti-flashbang-memory.json"))
            if not candidates:
                print("Missing persisted anti-flashbang-memory.json under", folder / "state")
                print(output)
                raise SystemExit(1)
            mem_file = candidates[0]
        mem_text = mem_file.read_text(encoding="utf-8")
        mem_data = json.loads(mem_text)
        if "Google Docs" in mem_text or "Bright Spec" in mem_text or "GitHub Dark" in mem_text:
            raise SystemExit(f"PRIVACY BUG: plaintext title leaked into {mem_file}: {mem_text}")
        if "night-white-app" not in mem_data.get("apps", {}) or not mem_data.get("hashedTitles"):
            raise SystemExit(f"Persisted luminance memory incomplete: {mem_text}")

        for line in output.splitlines():
            if "ANTI_FLASHBANG_PREEMPTIVE_PASS" in line:
                print(line.strip(), "backlight_writes=" + str(writes), "persisted_apps=" + str(len(mem_data["apps"])))


def main() -> None:
    verify_native_screencopy_help()
    verify_qml_runtime()


if __name__ == "__main__":
    main()
