#!/usr/bin/env python3
"""Silent offscreen QML runtime test: Island popups must never disturb Abyss Waves
after hovering Screen Edge popups (slot reuse, simultaneous slots, and generic popup handoff).
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(Path(__file__).resolve().parent))
from native_test_session import private_wayland, run_qs

HARNESS_QML = r'''//@ pragma ShellId alis-island-popup-wave-isolation-test
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss
import qs.modules.abyss.looks

ShellRoot {
    id: root
    property int checks: 0
    property int step: 0
    property bool finished: false
    property var recordedImpulses: []
    property int waveBaseline: 0

    function check(cond, msg): void {
        if (!cond) {
            console.error("ISLAND_WAVE_ISO_FAIL:", msg)
            root.finished = true
            Qt.quit()
            return
        }
        root.checks++
    }

    // Intercept controller.impulse calls while delegating to real AbyssSurfaceController
    FloatingWindow {
        id: testWindow
        visible: true
        implicitWidth: 1920
        implicitHeight: 1080
        color: "#11161c"

    Item {
        id: stage
        width: 1920
        height: 1080

        AbyssSurfaceController {
            id: realController
            outputName: "offscreen-0"
            outputWidth: 1920
            outputHeight: 1080
            presented: true
            presentationItem: stage
        }

        // Spy wrapper around AbyssSurfaceController's public impulse + properties
        QtObject {
            id: spyController
            readonly property string outputName: realController.outputName
            readonly property real outputWidth: realController.outputWidth
            readonly property real outputHeight: realController.outputHeight
            readonly property bool presented: realController.presented
            readonly property var edgeInsets: realController.edgeInsets
            readonly property var cornerWidthInsets: realController.cornerWidthInsets
            readonly property var roundZeroCorners: realController.roundZeroCorners
            readonly property var participants: realController.participants
            readonly property var bodyPlacements: realController.bodyPlacements
            readonly property var pyramidCoordinator: realController.pyramidCoordinator
            readonly property var records: realController.records
            readonly property var sourceInputRegions: realController.sourceInputRegions
            readonly property real presentationOrder: realController.presentationOrder
            function nextPresentationOrder(): int { return realController.nextPresentationOrder() }
            function nextVacancyInteractionOrder(): int { return realController.nextVacancyInteractionOrder() }
            function registerParticipant(key, p): void { realController.registerParticipant(key, p) }
            function unregisterParticipant(key, p): void { realController.unregisterParticipant(key, p) }
            function clearHoverSurface(id): void { realController.clearHoverSurface(id) }
            function _onClosingSurfaceSettled(id): void {}
            function impulse(edge, along, span, strength, mass, channel): void {
                root.recordedImpulses = root.recordedImpulses.concat([{
                    edge: String(edge),
                    along: Number(along),
                    span: Number(span),
                    strength: Number(strength),
                    channel: String(channel ?? "module")
                }])
                realController.impulse(edge, along, span, strength, mass, channel)
            }
        }

        // Mock popup objects mimicking StyledPopup with _liquidAnchor.detached
        Item { id: edgePopupContent; implicitWidth: 260; implicitHeight: 180 }
        Item { id: islandPopupContent; implicitWidth: 260; implicitHeight: 180 }

        QtObject {
            id: edgePopup
            property var _liquidAnchor: ({ detached: false, edgebarCornerAnchor: false, kind: "clock", popupJoinedEdge: "" })
            property bool presentationActive: false
            property bool requestedVisible: false
            property bool hoverActivates: true
            property bool fifoAutoClosable: true
            property bool _lingerVisible: false
            property real revealProgress: 0
            property Item contentItem: edgePopupContent
            property string _attachmentEdge: "right"
            property real _mockAlong: 420
        }

        QtObject {
            id: islandPopup
            property var _liquidAnchor: ({ detached: true, edgebarCornerAnchor: false, kind: "weather", popupJoinedEdge: "" })
            property bool presentationActive: false
            property bool requestedVisible: false
            property bool hoverActivates: true
            property bool fifoAutoClosable: true
            property bool _lingerVisible: false
            property real revealProgress: 0
            property Item contentItem: islandPopupContent
            property string _attachmentEdge: "bottom"
            property real _mockAlong: 800
        }

        // Reproduces exact AbyssPerimeter.qml declaration order & dynamic hostedPopup bindings!
        property var slot0Popup: null
        property var slot1Popup: null

        AbyssBodyHost {
            id: styledSlot0
            anchors.fill: parent
            identity: "styledPopup0"
            controller: spyController
            outputName: "offscreen-0"
            includeEdgeConnection: true
            readonly property var hostedPopup: stage.slot0Popup
            readonly property bool followEdgebarCornerAnchor: Boolean(hostedPopup?._liquidAnchor?.edgebarCornerAnchor)
            floatingPopup: !followEdgebarCornerAnchor && Boolean(hostedPopup?._liquidAnchor?.detached)
            floatingPopupResolver: () => !styledSlot0.followEdgebarCornerAnchor && Boolean(styledSlot0.hostedPopup?._liquidAnchor?.detached)
            edge: hostedPopup?._attachmentEdge ?? "top"
            padding: 14
            span: ((edge === "top" || edge === "bottom")
                ? (hostedPopup?.contentItem?.implicitWidth ?? 1)
                : (hostedPopup?.contentItem?.implicitHeight ?? 1)) + padding * 2
            depth: ((edge === "top" || edge === "bottom")
                ? (hostedPopup?.contentItem?.implicitHeight ?? 1)
                : (hostedPopup?.contentItem?.implicitWidth ?? 1)) + padding * 2
            along: hostedPopup ? hostedPopup._mockAlong : -span / 2
            externalProgress: hostedPopup?.revealProgress ?? 0
            embeddedItem: hostedPopup?.contentItem ?? null
            open: Boolean(hostedPopup?.presentationActive)
                && (Boolean(hostedPopup?.requestedVisible)
                    || ((Boolean(hostedPopup?.hoverActivates) || floatingPopup) && Boolean(hostedPopup?._lingerVisible)))
        }

        AbyssBodyHost {
            id: styledSlot1
            anchors.fill: parent
            identity: "styledPopup1"
            controller: spyController
            outputName: "offscreen-0"
            includeEdgeConnection: true
            readonly property var hostedPopup: stage.slot1Popup
            readonly property bool followEdgebarCornerAnchor: Boolean(hostedPopup?._liquidAnchor?.edgebarCornerAnchor)
            floatingPopup: !followEdgebarCornerAnchor && Boolean(hostedPopup?._liquidAnchor?.detached)
            floatingPopupResolver: () => !styledSlot1.followEdgebarCornerAnchor && Boolean(styledSlot1.hostedPopup?._liquidAnchor?.detached)
            edge: hostedPopup?._attachmentEdge ?? "bottom"
            along: 800
            span: 288
            depth: 208
            externalProgress: hostedPopup?.revealProgress ?? 0
            embeddedItem: hostedPopup?.contentItem ?? null
            open: Boolean(hostedPopup?.presentationActive)
                && (Boolean(hostedPopup?.requestedVisible)
                    || ((Boolean(hostedPopup?.hoverActivates) || floatingPopup) && Boolean(hostedPopup?._lingerVisible)))
        }

        // Generic popup presenter test (Screen Edge wifi -> Island bluetooth across edges)
        property string genKind: ""
        property bool genOpen: false
        property string genEdge: "top"
        property real genAlong: 320
        property bool genDetached: false
        property bool simulatePerimeterCloseOrder: false

        AbyssGenericPopupPresenter {
            id: genericPopup
            anchors.fill: parent
            controller: spyController
            outputName: "offscreen-0"
            outputWidth: 1920
            outputHeight: 1080
            requestedKind: stage.genKind
            requestedOpen: stage.genOpen
            transientOpen: true
            requestedFallbackEdge: stage.genEdge
            requestedAlongCenter: stage.genAlong
            requestedSourceDetached: stage.simulatePerimeterCloseOrder
                ? (stage.genKind.length > 0 && stage.genDetached)
                : stage.genDetached
            sourceDetached: stage.simulatePerimeterCloseOrder
                ? ((activeKind.length > 0 || stage.genKind.length > 0) && stage.genDetached)
                : (activeKind === "bluetooth" || (activeKind === "wifi" && stage.genDetached))
            connectionSourceRect: Qt.rect(stage.genAlong - 24, 14, 48, 36)
            connectionPillRect: Qt.rect(stage.genAlong - 70, 14, 140, 36)
        }
    }
    }

    Timer {
        id: driver
        interval: 60
        repeat: true
        running: !root.finished
        onTriggered: {
            if (!Config.ready)
                return
            root.step++
            if (root.step === 1) {
                // Force Performance profile + waves enabled so waves are genuinely active
                AbyssRenderPolicy._testProfileOverride = "performance"
                Config.setNestedValue("performance.lowPower", false)
                Config.setNestedValue("performance.reduceAnimations", false)
                Config.setNestedValue("abyss.waves.enabled", true)
                realController.waves.wavesEnabled = true
                return
            }
            if (root.step === 2) {
                // Phase 1: Hover Screen Edge StyledPopup in slot 0 -> must emit open wave
                root.recordedImpulses = []
                edgePopup.presentationActive = true
                edgePopup.requestedVisible = true
                edgePopup._lingerVisible = true
                edgePopup.revealProgress = 1
                stage.slot0Popup = edgePopup
                return
            }
            if (root.step === 4) {
                root.check(!styledSlot0.floatingPopup, "Screen Edge popup in slot 0 must not be floating")
                root.check(root.recordedImpulses.some(i => i.channel === "open"), "Screen Edge popup open must emit open wave")
                root.check(realController.records.some(r => r.edge === "right" && r.floating !== true),
                    "Screen Edge popup must contribute non-floating geometry record on right edge")

                // Phase 2: While Screen Edge popup is STILL open in slot 0, hover Island popup in slot 1
                root.waveBaseline = root.recordedImpulses.length
                islandPopup.presentationActive = true
                islandPopup.requestedVisible = true
                islandPopup._lingerVisible = true
                islandPopup.revealProgress = 1
                stage.slot1Popup = islandPopup
                return
            }
            if (root.step === 6) {
                root.check(styledSlot1.floatingPopup === true, "Island popup in slot 1 must be floating")
                root.check(root.recordedImpulses.length === root.waveBaseline,
                    "Opening Island popup in slot 1 while Screen Edge popup is open emitted unexpected wave: " + JSON.stringify(root.recordedImpulses.slice(root.waveBaseline)))
                root.check(!realController.records.some(r => r.edge === "bottom"),
                    "Island popup in slot 1 must never leak into AbyssSurfaceController.records")

                // Close Island popup in slot 1 -> zero close wave!
                islandPopup.requestedVisible = false
                islandPopup._lingerVisible = false
                islandPopup.presentationActive = false
                islandPopup.revealProgress = 0
                stage.slot1Popup = null
                return
            }
            if (root.step === 8) {
                root.check(root.recordedImpulses.length === root.waveBaseline,
                    "Closing Island popup in slot 1 emitted unexpected wave: " + JSON.stringify(root.recordedImpulses.slice(root.waveBaseline)))

                // Phase 3: Close Screen Edge popup in slot 0 (legitimate close wave), then REUSE slot 0 for Island popup!
                edgePopup.requestedVisible = false
                edgePopup._lingerVisible = false
                edgePopup.presentationActive = false
                edgePopup.revealProgress = 0
                stage.slot0Popup = null
                return
            }
            if (root.step === 10) {
                const closeWaves = root.recordedImpulses.filter(i => i.channel === "close")
                root.check(closeWaves.length === 1,
                    "Closing Screen Edge popup in slot 0 must emit exactly 1 close wave: " + JSON.stringify(closeWaves))
                root.check(closeWaves[0].edge === "right" && closeWaves[0].span > 150 && closeWaves[0].along > 400,
                    "Closing Screen Edge popup after slot clear must use latched non-collapsed (edge, along, span): " + JSON.stringify(closeWaves[0]))
                root.waveBaseline = root.recordedImpulses.length

                // Reuse slot 0 immediately with Island popup (Qt6 LIFO open-before-floatingPopup hazard!)
                islandPopup.presentationActive = true
                islandPopup.requestedVisible = true
                islandPopup._lingerVisible = true
                islandPopup.revealProgress = 1
                stage.slot0Popup = islandPopup
                return
            }
            if (root.step === 12) {
                root.check(styledSlot0.floatingPopup === true, "Reused slot 0 with Island popup must be floating")
                root.check(root.recordedImpulses.length === root.waveBaseline,
                    "Reusing slot 0 for Island popup after Screen Edge popup emitted unexpected wave: " + JSON.stringify(root.recordedImpulses.slice(root.waveBaseline)))
                root.check(!realController.records.some(r => r.edge === "bottom"),
                    "Reused slot 0 Island popup leaked into controller.records")

                // Close reused slot 0 Island popup -> ZERO close wave!
                islandPopup.requestedVisible = false
                islandPopup._lingerVisible = false
                islandPopup.presentationActive = false
                islandPopup.revealProgress = 0
                stage.slot0Popup = null
                return
            }
            if (root.step === 14) {
                root.check(root.recordedImpulses.length === root.waveBaseline,
                    "Closing reused slot 0 Island popup emitted unexpected wave: " + JSON.stringify(root.recordedImpulses.slice(root.waveBaseline)))

                // Phase 3b: Reverse slot reuse (Island -> Screen Edge in slot 0) must still emit Screen Edge open wave!
                root.waveBaseline = root.recordedImpulses.length
                edgePopup.presentationActive = true
                edgePopup.requestedVisible = true
                edgePopup._lingerVisible = true
                edgePopup.revealProgress = 1
                stage.slot0Popup = edgePopup
                return
            }
            if (root.step === 16) {
                const newWaves = root.recordedImpulses.slice(root.waveBaseline)
                root.check(!styledSlot0.floatingPopup, "Reverse-reused slot 0 Screen Edge popup must not be floating")
                root.check(newWaves.some(i => i.channel === "open" && i.edge === "right"),
                    "Reverse-reused slot 0 Screen Edge popup must emit right-edge open wave: " + JSON.stringify(newWaves))
                edgePopup.requestedVisible = false
                edgePopup._lingerVisible = false
                edgePopup.presentationActive = false
                edgePopup.revealProgress = 0
                stage.slot0Popup = null
                return
            }
            if (root.step === 18) {
                // Phase 4: Direct rapid switch in Generic popup presenter: Screen Edge wifi -> Island bluetooth WITHOUT closing first
                root.recordedImpulses = []
                stage.genKind = "wifi"
                stage.genEdge = "top"
                stage.genAlong = 320
                stage.genDetached = false
                stage.genOpen = true
                return
            }
            if (root.step === 21) {
                root.check(!genericPopup.floatingPopup, "Generic Screen Edge wifi popup must not be floating")
                root.check(root.recordedImpulses.some(i => i.channel === "open"),
                    "Generic Screen Edge wifi popup must emit open wave")
                root.waveBaseline = root.recordedImpulses.length
                // Direct hover sweep from Screen Edge wifi straight onto Island bluetooth (genOpen stays true!)
                stage.genKind = "bluetooth"
                stage.genEdge = "bottom"
                stage.genAlong = 900
                stage.genDetached = true
                return
            }
            if (root.step === 30) {
                root.check(genericPopup.resident && genericPopup.activeKind === "bluetooth",
                    "Direct sweep to generic Island bluetooth popup latched cleanly")
                root.check(genericPopup.floatingPopup === true,
                    "Direct sweep generic Island bluetooth popup must latch floatingPopup=true")
                const sinceSweep = root.recordedImpulses.slice(root.waveBaseline)
                // Only wifi's legitimate top-edge close wave may appear; ZERO bottom-edge or open waves from Island bluetooth!
                root.check(!sinceSweep.some(i => i.channel === "open" || i.edge === "bottom"),
                    "Direct sweep to Island bluetooth emitted unexpected wave: " + JSON.stringify(sinceSweep))
                root.waveBaseline = root.recordedImpulses.length
                // Close Island bluetooth -> zero close wave!
                stage.genOpen = false
                return
            }
            if (root.step === 43) {
                root.check(!genericPopup.resident, "Generic Island bluetooth popup closed cleanly")
                root.check(root.recordedImpulses.length === root.waveBaseline,
                    "Closing generic Island popup emitted unexpected wave: " + JSON.stringify(root.recordedImpulses.slice(root.waveBaseline)))

                // Phase 5: Same-kind Screen Edge wifi -> Island wifi on SAME edge (requestedSourceDetached flips false -> true)
                root.recordedImpulses = []
                stage.genKind = "wifi"
                stage.genEdge = "top"
                stage.genAlong = 320
                stage.genDetached = false
                stage.genOpen = true
                return
            }
            if (root.step === 46) {
                root.check(genericPopup.resident && !genericPopup.floatingPopup,
                    "Same-kind phase Screen Edge wifi opened non-floating")
                root.waveBaseline = root.recordedImpulses.length
                // Switch to Island wifi on same edge
                stage.genAlong = 1400
                stage.genDetached = true
                return
            }
            if (root.step === 50) {
                root.check(genericPopup.resident && genericPopup.activeKind === "wifi" && genericPopup.floatingPopup === true,
                    "Same-kind switch to Island wifi must retract and re-latch as floatingPopup=true")
                const sinceSameKind = root.recordedImpulses.slice(root.waveBaseline)
                root.check(!sinceSameKind.some(i => i.channel === "open"),
                    "Same-kind switch to Island wifi must not emit an open wave: " + JSON.stringify(sinceSameKind))
                root.waveBaseline = root.recordedImpulses.length
                stage.genOpen = false
                return
            }
            if (root.step === 63) {
                root.check(!genericPopup.resident, "Same-kind Island wifi closed cleanly")
                root.check(root.recordedImpulses.length === root.waveBaseline,
                    "Closing same-kind Island wifi emitted unexpected wave: " + JSON.stringify(root.recordedImpulses.slice(root.waveBaseline)))

                // Phase 6: Utilities Island hover popup close with AbyssPerimeter binding-order race
                // (requestedKind cleared -> requestedSourceDetached drops false alongside requestedOpen -> false)
                GlobalStates.deferredPanelsReady = true
                root.recordedImpulses = []
                root.waveBaseline = 0
                stage.simulatePerimeterCloseOrder = true
                stage.genKind = "utilities"
                stage.genEdge = "top"
                stage.genAlong = 694
                stage.genDetached = true
                stage.genOpen = true
                return
            }
            if (root.step >= 64 && root.step < 76) {
                if (genericPopup.resident && genericPopup.activeKind === "utilities"
                        && genericPopup.ready && genericPopup.progress > 0.99) {
                    root.step = 76
                } else {
                    return
                }
            }
            if (root.step === 76) {
                root.check(genericPopup.resident && genericPopup.activeKind === "utilities"
                    && genericPopup.floatingPopup === true && genericPopup.progress > 0.99,
                    "Utilities Island popup opened with floatingPopup=true and settled cleanly (progress=" + genericPopup.progress + ")")
                root.waveBaseline = root.recordedImpulses.length
                // Clear requestedKind FIRST matching AbyssPerimeter.closeGenericPopup(), clearing requestedSourceDetached in same turn
                stage.genKind = ""
                stage.genOpen = false
                stage.genDetached = false
                return
            }
            if (root.step === 79) {
                root.check(genericPopup.resident === true && genericPopup.floatingPopup === true
                    && genericPopup.activeKind === "utilities"
                    && genericPopup.progress > 0.05 && genericPopup.progress < 0.95,
                    "Utilities Island popup must retain floatingPopup/LiquidMorph retraction during close (res="
                        + genericPopup.resident + " float=" + genericPopup.floatingPopup + " prog=" + genericPopup.progress + ")")
                return
            }
            if (root.step === 90) {
                root.check(!genericPopup.resident && genericPopup.activeKind === "",
                    "Utilities Island popup finished LiquidMorph retraction cleanly")
                root.check(root.recordedImpulses.length === root.waveBaseline,
                    "Closing Utilities Island popup emitted unexpected wave: " + JSON.stringify(root.recordedImpulses.slice(root.waveBaseline)))
                console.log("ISLAND_WAVE_ISO_PASS checks=" + root.checks)
                root.finished = true
                Qt.quit()
            }
        }
    }
}
'''


def main() -> int:
    with tempfile.TemporaryDirectory(prefix="alis-island-wave-iso-") as tmp:
        folder = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            src = ROOT / entry
            if src.exists():
                (folder / entry).symlink_to(src)
        (folder / "shell.qml").write_text(HARNESS_QML, encoding="utf-8")

        with private_wayland(folder, capture_focus=False) as env:
            if env is None:
                print("SKIP: private Wayland unavailable")
                return 0
            data = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
            data.setdefault("abyss", {}).setdefault("waves", {})["enabled"] = True
            data.setdefault("performance", {})["lowPower"] = False
            data["performance"]["reduceAnimations"] = False
            for cfg_name in ("alis", "illogical-impulse"):
                cfg = folder / "config" / cfg_name
                cfg.mkdir(parents=True, exist_ok=True)
                (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")

            proc = run_qs(folder, env, 40)
            out = (proc.stdout or "") + "\n" + (proc.stderr or "")
            if (
                proc.returncode != 0
                or "ISLAND_WAVE_ISO_PASS" not in out
                or re.search(r"ISLAND_WAVE_ISO_FAIL|ReferenceError:|TypeError:|Binding loop|is not a type", out)
            ):
                print(out)
                return 1
            for line in out.splitlines():
                if "ISLAND_WAVE_ISO_PASS" in line:
                    print(line.strip())
            return 0


if __name__ == "__main__":
    raise SystemExit(main())
