#!/usr/bin/env python3
"""Silent QML runtime test for Abyss Dock Application Hover Popup positioning and motion."""
from __future__ import annotations

import json
from pathlib import Path
import re
import shutil
import sys
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]

QML_HARNESS = r'''//@ pragma ShellId alis-dock-app-hover-popup-runtime-test
pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.modules.dock
import qs.modules.abyss
import qs.modules.abyss.content
import qs.modules.abyss.looks

ShellRoot {
    id: root
    property int checks: 0
    property string testOutput: "TEST-DOCK-HOVER"

    function check(cond, msg) {
        root.checks++
        if (!cond) throw new Error(msg)
    }

    function near(a, b, eps = 2.0) {
        return Math.abs(Number(a) - Number(b)) <= eps
    }

    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
        GlobalStates.shellEntryReady = true
    }

    FloatingWindow {
        id: benchWindow
        visible: true
        implicitWidth: 1920
        implicitHeight: 1080
        color: "#11161c"

        AbyssSurfaceController {
            id: ctrl
            outputName: root.testOutput
            outputWidth: stage.width
            outputHeight: stage.height
            presentationItem: stage
            edgeInsets: ({ left: 12, top: 44, right: 12, bottom: 12 })
            sharedEdgeHoverEnabled: true
            sharedEdgeHoverActive: true
        }

        Item {
            id: stage
            anchors.fill: parent

            property string dockEdge: "bottom"
            property bool dockHovered: true
            property bool dockSuppressedByOverlay: false
            readonly property bool dockAppMenuRetractHold:
                popup.resident && popup.activeKind === "dockAppMenu"

            AbyssBodyHost {
                id: dock
                readonly property bool overlaySuppressed: stage.dockSuppressedByOverlay
                anchors.fill: parent
                identity: "dock"
                controller: ctrl
                outputName: root.testOutput
                edge: stage.dockEdge
                edgeInsets: ctrl.edgeInsets
                along: (stage.dockEdge === "top" || stage.dockEdge === "bottom") ? 660 : 240
                span: 600
                depth: 74
                padding: 12
                stableContentSize: true
                animatePresentation: false
                placementPriority: stage.dockHovered ? 2 : -1
                placementIntent: stage.dockHovered ? "explicit" : "hover"
                open: !stage.dockSuppressedByOverlay && (stage.dockHovered || stage.dockAppMenuRetractHold)
                embeddedItem: Item { implicitWidth: 576; implicitHeight: 50 }
            }

            AbyssGenericPopupPresenter {
                id: popup
                anchors.fill: parent
                controller: ctrl
                outputName: root.testOutput
                outputWidth: stage.width
                outputHeight: stage.height
                // Intentionally inject a saved generic "popup" override on top edge
                // to prove dockAppMenu stays anchored directly to the hovered Dock app.
                positions: [{ kind: "popup", edge: "top", alignment: "custom", position: 0.08 }]
                presentationInsets: ctrl.edgeInsets
                requestedKind: GlobalStates.abyssPopupKind
                transientOpen: GlobalStates.abyssPopupTransient
                requestedOpen: GlobalStates.abyssPopupKind.length > 0
                    && !(GlobalStates.abyssPopupKind === "dockAppMenu" && stage.dockSuppressedByOverlay)
                    && GlobalStates.abyssPopupTargetOutput === root.testOutput
                requestedFallbackEdge: GlobalStates.abyssPopupEdge || "bottom"
                requestedAlongCenter: GlobalStates.abyssPopupAlong
                // Simulate screenEdgeHoverSessionActive staying true (empty Dock space / Bar hover)
                peerHovered: true
                onCloseRequested: kind => {
                    if (GlobalStates.abyssPopupKind === kind) {
                        if (kind === "dockAppMenu") {
                            GlobalStates.abyssDockMenuOwnerId = ""
                            GlobalStates.abyssDockMenuTriggerHovered = false
                        }
                        GlobalStates.abyssPopupTransient = false
                        GlobalStates.abyssPopupKind = ""
                    }
                }
            }

            AbyssDockContent {
                id: dockContentProbe
                width: 576
                height: 50
                x: 672
                y: 1006
                outputName: root.testOutput
                edge: "bottom"
                participant: dock
            }

            DockAppButton {
                id: buttonProbe
                x: 700
                y: 1006
                appListRoot: dockContentProbe.appContent
                appToplevel: ({ uniqueId: "app-probe", appId: "firefox", originalAppId: "firefox", pinned: true, toplevels: [] })
            }
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function sampleModel(title, extraCount) {
            const list = [
                { iconName: "open_in_new", text: title, monochromeIcon: true, action: () => {} },
                { iconName: "keep", text: "Pin to dock", monochromeIcon: true, action: () => {} }
            ]
            for (let i = 0; i < extraCount; ++i)
                list.push({ iconName: "window", text: title + " Action " + (i + 1), monochromeIcon: true, action: () => {} })
            return list
        }

        function findBodyHost(presenter) {
            const kids = presenter.children ?? []
            for (let i = 0; i < kids.length; ++i) {
                if (kids[i].identity === "popup")
                    return kids[i]
            }
            return null
        }

        function run() {
            try {
                // Ensure animations are enabled so real slide-up, horizontal slide, and slide-down execute
                Config.setNestedValue("panelFamily", "abyss")
                Config.setNestedValue("performance.reduceAnimations", false)
                wait(60)

                const popupBody = findBodyHost(popup)
                root.check(popupBody !== null, "AbyssGenericPopupPresenter internal body host must exist")
                root.check(dock.open && dock.progress >= 0.99, "Dock host must start open")
                root.check(buttonProbe._abyssMenuOpenHere === false,
                    "DockAppButton must report _abyssMenuOpenHere=false before popup opens")
                const dockTopY = dock.record.surface.y

                // ── Test 1: Initial hover open at App A -> pure vertical slide-up, exact X, zero shrink/drift ──
                const appACenter = 800
                GlobalStates.abyssDockMenuModel = sampleModel("Firefox", 1)
                GlobalStates.abyssDockMenuOwnerId = "app-firefox"
                GlobalStates.abyssDockMenuTriggerHovered = true
                GlobalStates.abyssPopupTargetOutput = root.testOutput
                GlobalStates.abyssPopupEdge = "bottom"
                GlobalStates.abyssPopupAlong = appACenter
                GlobalStates.abyssPopupTransient = true
                GlobalStates.abyssPopupKind = "dockAppMenu"

                // Sample frames during initial open animation
                const openSamples = []
                for (let i = 0; i < 30; ++i) {
                    wait(16)
                    if (popup.resident && popup.progress > 0.02) {
                        openSamples.push({
                            p: popup.progress,
                            x: popup.record.surface.x,
                            w: popup.record.surface.width,
                            cy: popup.record.content.y,
                            ch: popup.record.content.height,
                            edge: popup.record.edge
                        })
                    }
                    if (popup.progress >= 0.999 && openSamples.length >= 3)
                        break
                }
                tryVerify(() => popup.resident && popup.ready && popup.progress >= 0.999, 1500)
                root.check(openSamples.length >= 2, "Initial open must animate across multiple frames, got " + openSamples.length)
                root.check(buttonProbe._abyssMenuOpenHere === true,
                    "DockAppButton must shorten hover debounce (_abyssMenuOpenHere=true) while dockAppMenu is open here")

                const settledA = popup.record
                root.check(settledA.edge === "bottom",
                    "dockAppMenu must ignore saved top-edge 'popup' override and stay on bottom edge, got " + settledA.edge)
                const settledACenter = settledA.surface.x + settledA.surface.width / 2
                root.check(root.near(settledACenter, appACenter, 2.5),
                    "Popup must center directly above App A (" + appACenter + "), got " + settledACenter)
                root.check(settledA.surface.y < dockTopY,
                    "Popup must sit above bottom Dock (popupY=" + settledA.surface.y + " dockTopY=" + dockTopY + ")")

                // Check ZERO horizontal shift or width resize during first vertical slide-up!
                for (let i = 0; i < openSamples.length; ++i) {
                    const s = openSamples[i]
                    root.check(root.near(s.x, settledA.surface.x, 1.5),
                        "Initial open drifted horizontally at frame " + i + " (p=" + s.p.toFixed(2)
                        + "): x=" + s.x.toFixed(1) + " vs settled=" + settledA.surface.x.toFixed(1))
                    root.check(root.near(s.w, settledA.surface.width, 1.5),
                        "Initial open resized width mid-reveal at frame " + i + " (p=" + s.p.toFixed(2)
                        + "): w=" + s.w.toFixed(1) + " vs settled=" + settledA.surface.width.toFixed(1))
                    if (i > 0) {
                        root.check(s.ch >= openSamples[i - 1].ch - 0.5,
                            "Initial vertical slide-up height must grow monotonically")
                        root.check(s.cy <= openSamples[i - 1].cy + 0.5,
                            "Initial vertical slide-up top edge must rise monotonically")
                    }
                }
                root.check(openSamples[0].ch < settledA.content.height - 8,
                    "First open must visibly slide vertically upward from collapsed state")

                // ── Test 2: Hover switch App A -> App B while open -> smooth horizontal slide (no vertical hide/reopen) ──
                const appBCenter = 1090
                GlobalStates.abyssDockMenuModel = sampleModel("Visual Studio Code Insiders", 3)
                GlobalStates.abyssDockMenuOwnerId = "app-vscode"
                GlobalStates.abyssDockMenuTriggerHovered = true
                GlobalStates.abyssPopupAlong = appBCenter

                let sawIntermediateHorizontal = false
                let minProgressDuringSwitch = 1.0
                for (let i = 0; i < 28; ++i) {
                    wait(16)
                    minProgressDuringSwitch = Math.min(minProgressDuringSwitch, popup.progress)
                    const cx = popup.record.surface.x + popup.record.surface.width / 2
                    if (cx > appACenter + 25 && cx < appBCenter - 25)
                        sawIntermediateHorizontal = true
                }
                wait(120)
                const settledB = popup.record
                const settledBCenter = settledB.surface.x + settledB.surface.width / 2
                root.check(popup.resident && minProgressDuringSwitch >= 0.99,
                    "Switching between Dock apps must stay open without vertical hide/reopen (minProgress=" + minProgressDuringSwitch + ")")
                root.check(sawIntermediateHorizontal,
                    "Switching from App A to App B must slide smoothly horizontally across intermediate positions")
                root.check(root.near(settledBCenter, appBCenter, 2.5),
                    "After sliding to App B, popup must center on App B (" + appBCenter + "), got " + settledBCenter)

                // ── Test 3: Mid-retract switch App B -> App C releases stale snapshot and retargets cleanly ──
                GlobalStates.abyssPopupKind = ""
                tryVerify(() => popup.progress < 0.78 && popup.progress > 0.15, 600)
                root.check(popupBody.pyramidClosing === true, "Mid-retract must be in pyramidClosing before retarget")
                const appCCenter = 740
                GlobalStates.abyssDockMenuModel = sampleModel("Terminal", 0)
                GlobalStates.abyssDockMenuOwnerId = "app-term"
                GlobalStates.abyssDockMenuTriggerHovered = true
                GlobalStates.abyssPopupAlong = appCCenter
                GlobalStates.abyssPopupTransient = true
                GlobalStates.abyssPopupKind = "dockAppMenu"
                wait(25)
                root.check(popupBody.pyramidReopening === false,
                    "Retargeting dockAppMenu mid-retract to a different app must release stale pyramidReopening lock")
                tryVerify(() => popup.progress >= 0.999 && root.near(popup.record.surface.x + popup.record.surface.width / 2, appCCenter, 3.0), 1200)
                const settledC = popup.record
                root.check(root.near(settledC.surface.x + settledC.surface.width / 2, appCCenter, 2.5),
                    "Mid-retract retarget must settle directly over App C (" + appCCenter + ")")

                // ── Test 4: Unhover dismiss ignores peerHovered, slides vertically DOWN, and holds auto-hide Dock until done ──
                stage.dockHovered = false
                root.check(stage.dockAppMenuRetractHold === true && dock.open === true,
                    "Auto-hide Dock must stay held open while dockAppMenu is resident")
                const dismissStartMs = Date.now()
                GlobalStates.abyssDockMenuTriggerHovered = false

                // Must dismiss responsively (~260ms) despite popup.peerHovered === true!
                tryVerify(() => GlobalStates.abyssPopupKind === "", 600)
                const dismissDelayMs = Date.now() - dismissStartMs
                root.check(dismissDelayMs >= 180 && dismissDelayMs < 550,
                    "dockAppMenu unhover dismiss must fire promptly (~260ms) ignoring peerHovered, took " + dismissDelayMs + "ms")

                const closeSamples = []
                let dockStayedOpenDuringRetract = true
                for (let i = 0; i < 32; ++i) {
                    wait(16)
                    if (popup.resident) {
                        if (!dock.open)
                            dockStayedOpenDuringRetract = false
                        if (popup.progress > 0.001) {
                            closeSamples.push({
                                p: popup.progress,
                                x: popup.record.surface.x,
                                cy: popup.record.content.y,
                                ch: popup.record.content.height
                            })
                        }
                    } else {
                        break
                    }
                }
                tryVerify(() => !popup.resident, 800)
                root.check(dockStayedOpenDuringRetract,
                    "Auto-hide Dock must stay open throughout dockAppMenu vertical slide-down")
                root.check(!stage.dockAppMenuRetractHold && !dock.open,
                    "Auto-hide Dock must release immediately once dockAppMenu finishes retracting")
                root.check(closeSamples.length >= 2, "Dismiss must animate vertically down across frames")
                for (let i = 0; i < closeSamples.length; ++i) {
                    root.check(root.near(closeSamples[i].x, settledC.surface.x, 1.5),
                        "Vertical slide-down must keep X fixed over App C (frame=" + i + " p=" + closeSamples[i].p.toFixed(2) + " x=" + closeSamples[i].x.toFixed(1) + " settledC.x=" + settledC.surface.x.toFixed(1) + " originX=" + (popupBody.pyramidOriginRecord?.surface?.x ?? -1) + " latchedX=" + (popupBody.pyramidLatchedFullRecord?.surface?.x ?? -1) + ")")
                    if (i > 0) {
                        root.check(closeSamples[i].ch <= closeSamples[i - 1].ch + 0.5,
                            "Vertical slide-down height must shrink monotonically")
                        root.check(closeSamples[i].cy >= closeSamples[i - 1].cy - 0.5,
                            "Vertical slide-down top edge must move downward monotonically")
                    }
                }

                // ── Test 5: AbyssDockContent openAppMenu transient flag + cross-button hover continuity + explicit right-click dismiss delay ──
                stage.dockHovered = true
                wait(20)
                dockContentProbe.openAppMenu(sampleModel("HoverApp", 0), 120, 25, "app-hover", true)
                root.check(GlobalStates.abyssPopupTransient === true,
                    "Hover-opened dockAppMenu must set GlobalStates.abyssPopupTransient = true")
                dockContentProbe.updateAppMenuHover("app-other", true)
                root.check(GlobalStates.abyssDockMenuTriggerHovered === true,
                    "Hovering a different Dock app icon must keep triggerHovered alive")
                dockContentProbe.openAppMenu(sampleModel("RightClickApp", 0), 220, 25, "app-rclick", false)
                root.check(GlobalStates.abyssPopupTransient === false,
                    "Right-click dockAppMenu must keep GlobalStates.abyssPopupTransient = false")
                tryVerify(() => popup.resident && popup.ready && popup.progress >= 0.999, 1500)
                root.check((popup.contentItem.item?.effectiveIdleDismissDelay ?? 0) >= 600,
                    "Right-click dockAppMenu must keep generous idleDismissDelay (~650ms) rather than snapping shut in 260ms")
                // Invoking an action closes the popup without clearing the menu model mid-retract
                let invoked = false
                const menuItem = popup.contentItem.item?.feature ?? null
                root.check(menuItem !== null && typeof menuItem.invoke === "function",
                    "AbyssDockAppMenuPopup must expose invoke()")
                menuItem.invoke({ action: () => { invoked = true } })
                root.check(GlobalStates.abyssPopupKind === "" && GlobalStates.abyssPopupTransient === false,
                    "invoke() must clear popupKind and transient flag")
                root.check((GlobalStates.abyssDockMenuModel?.length ?? 0) > 0,
                    "invoke() must preserve menu rows during vertical slide-down retraction")
                tryVerify(() => invoked && !popup.resident, 1500)
                root.check((GlobalStates.abyssDockMenuModel?.length ?? 0) === 0,
                    "finishRetract() must clear abyssDockMenuModel after slide-down completes")

                // ── Test 6: 2nd open after full close at distant wide App + mid-retract depth-only retarget ──
                GlobalStates.abyssDockMenuModel = sampleModel("Visual Studio Code Insiders Wide Label", 3)
                GlobalStates.abyssDockMenuTriggerHovered = true
                GlobalStates.abyssPopupTargetOutput = root.testOutput
                GlobalStates.abyssPopupEdge = "bottom"
                GlobalStates.abyssPopupAlong = 1140
                GlobalStates.abyssPopupTransient = true
                GlobalStates.abyssPopupKind = "dockAppMenu"
                const secondSamples = []
                for (let i = 0; i < 30; ++i) {
                    wait(16)
                    if (popup.resident && popup.progress > 0.02)
                        secondSamples.push({ x: popup.record.surface.x, w: popup.record.surface.width })
                    if (popup.progress >= 0.999 && secondSamples.length >= 2) break
                }
                tryVerify(() => popup.progress >= 0.999, 1000)
                const settledSecond = popup.record
                root.check(root.near(settledSecond.surface.x + settledSecond.surface.width / 2, 1140, 2.5),
                    "2nd open after full close must center directly over new App (1140)")
                for (const s of secondSamples) {
                    root.check(root.near(s.x, settledSecond.surface.x, 1.5) && root.near(s.w, settledSecond.surface.width, 1.5),
                        "2nd open after close must snap immediately to settled X/width with zero drift")
                }
                // Mid-retract depth-only change (identical widest label & along, fewer rows)
                const depthBefore = popupBody.depth
                GlobalStates.abyssPopupKind = ""
                tryVerify(() => popup.progress < 0.78 && popup.progress > 0.15, 600)
                GlobalStates.abyssDockMenuModel = [
                    { iconName: "open_in_new", text: "Visual Studio Code Insiders Wide Label", monochromeIcon: true, action: () => {} }
                ]
                GlobalStates.abyssDockMenuTriggerHovered = true
                GlobalStates.abyssPopupAlong = 1140
                GlobalStates.abyssPopupKind = "dockAppMenu"
                wait(30)
                root.check(popupBody.depth < depthBefore - 20 && popupBody.pyramidReopening === false,
                    "Mid-retract depth-only menu change must release stale pyramidReopening lock")
                tryVerify(() => popup.progress >= 0.999, 1200)
                GlobalStates.abyssDockMenuTriggerHovered = false
                GlobalStates.abyssPopupKind = ""
                tryVerify(() => !popup.resident, 1500)

                // ── Test 7: Vertical (left) Dock orientation -> normal slide-out + vertical tangent slide ──
                stage.dockEdge = "left"
                wait(60)
                GlobalStates.abyssDockMenuModel = sampleModel("Firefox", 1)
                GlobalStates.abyssDockMenuTriggerHovered = true
                GlobalStates.abyssPopupEdge = "left"
                GlobalStates.abyssPopupAlong = 360
                GlobalStates.abyssPopupTransient = true
                GlobalStates.abyssPopupKind = "dockAppMenu"
                const leftSamples = []
                for (let i = 0; i < 30; ++i) {
                    wait(16)
                    if (popup.resident && popup.progress > 0.02)
                        leftSamples.push({ y: popup.record.surface.y, h: popup.record.surface.height })
                    if (popup.progress >= 0.999 && leftSamples.length >= 2) break
                }
                tryVerify(() => popup.progress >= 0.999, 1000)
                const settledLeftA = popup.record
                root.check(settledLeftA.edge === "left"
                    && root.near(settledLeftA.surface.y + settledLeftA.surface.height / 2, 360, 2.5),
                    "Vertical left Dock menu must center on hovered App A (y=360)")
                for (const s of leftSamples) {
                    root.check(root.near(s.y, settledLeftA.surface.y, 1.5) && root.near(s.h, settledLeftA.surface.height, 1.5),
                        "Vertical left Dock initial reveal must slide purely horizontally out with zero Y drift")
                }
                GlobalStates.abyssDockMenuModel = sampleModel("Code", 2)
                GlobalStates.abyssPopupAlong = 680
                let sawIntermediateY = false
                for (let i = 0; i < 28; ++i) {
                    wait(16)
                    const cy = popup.record.surface.y + popup.record.surface.height / 2
                    if (cy > 390 && cy < 650) sawIntermediateY = true
                }
                wait(120)
                const settledLeftB = popup.record
                root.check(sawIntermediateY
                    && root.near(settledLeftB.surface.y + settledLeftB.surface.height / 2, 680, 2.5),
                    "Vertical left Dock hover switch must slide smoothly along vertical axis to App B (y=680)")
                GlobalStates.abyssDockMenuTriggerHovered = false
                GlobalStates.abyssPopupKind = ""
                tryVerify(() => !popup.resident, 1500)

                // ── Test 7: Overlay opening suppresses Dock & immediately slides down stale-hovered dockAppMenu ──
                stage.dockEdge = "bottom"
                stage.dockHovered = true
                stage.dockSuppressedByOverlay = false
                wait(40)
                dockContentProbe.openAppMenu(sampleModel("Virtual Machine Manager", 0), 288, 25, "app-vmm", true)
                tryVerify(() => popup.resident && popup.ready && popup.progress >= 0.999, 1500)
                GlobalStates.abyssDockMenuTriggerHovered = true
                stage.dockHovered = false
                stage.dockSuppressedByOverlay = true
                root.check(GlobalStates.abyssPopupKind === "" && GlobalStates.abyssDockMenuTriggerHovered === false,
                    "dockSuppressedByOverlay / menuBlocked must clear dockAppMenu state immediately even when triggerHovered was still true")
                const overlayCloseSamples = []
                for (let i = 0; i < 32; ++i) {
                    wait(16)
                    if (popup.resident && popup.progress > 0.001) {
                        overlayCloseSamples.push({
                            p: popup.progress,
                            cy: popup.record.content.y
                        })
                    }
                    if (!popup.resident)
                        break
                }
                tryVerify(() => !popup.resident, 1200)
                root.check(overlayCloseSamples.length >= 2,
                    "Overlay suppression must smoothly animate dockAppMenu downward before unmounting")
                for (let i = 1; i < overlayCloseSamples.length; ++i) {
                    root.check(overlayCloseSamples[i].cy >= overlayCloseSamples[i - 1].cy - 0.5,
                        "Overlay-triggered dockAppMenu close must move downward monotonically")
                }
                dockContentProbe.openAppMenu(sampleModel("BlockedApp", 0), 288, 25, "app-blocked", true)
                wait(40)
                root.check(GlobalStates.abyssPopupKind === "" && !popup.resident,
                    "openAppMenu must stay blocked while another Overlay suppresses the Dock")
                stage.dockSuppressedByOverlay = false

                console.info("DOCK_APP_HOVER_POPUP_RUNTIME_PASS", "checks=" + root.checks, "dismissMs=" + dismissDelayMs)
            } catch (err) {
                console.error("DOCK_APP_HOVER_POPUP_RUNTIME_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 100
        running: true
        repeat: false
        onTriggered: tc.run()
    }
}
'''


def test_source_contracts() -> None:
    perimeter = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    bar_qml = (ROOT / "modules/abyss/bar/AbyssBar.qml").read_text(encoding="utf-8")
    assert "readonly property bool dockSuppressedByOverlay:" in perimeter, (
        "AbyssPerimeter must expose dockSuppressedByOverlay for Dock hover popup dismissal"
    )
    assert "!(requestedKind === \"dockAppMenu\" && window.dockSuppressedByOverlay)" in perimeter, (
        "popup.requestedOpen must reject dockAppMenu immediately when dockSuppressedByOverlay is active"
    )
    assert "dockSuppressedByOverlay: window.dockSuppressedByOverlay" in perimeter, (
        "AbyssPerimeter must pass dockSuppressedByOverlay into AbyssBar for Dock modules"
    )
    assert "module.kind === \"dock\" && (root.dockSuppressedByOverlay" in bar_qml, (
        "AbyssBar must retract auto-hidden Dock modules when dockSuppressedByOverlay activates"
    )
    dock_content = (ROOT / "modules/abyss/content/AbyssDockContent.qml").read_text(encoding="utf-8")
    assert "readonly property bool menuBlocked: Boolean(root.participant?.overlaySuppressed)" in dock_content
    assert "if (!(anchor instanceof Item) || root.menuBlocked)" in dock_content
    assert "onMenuBlockedChanged: if (root.menuBlocked) root.closeAppMenu()" in dock_content
    print("DOCK_APP_HOVER_POPUP_SOURCE_PASS")


def main() -> None:
    test_source_contracts()
    qs = shutil.which("qs")
    if not qs:
        print("SKIP: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-dock-app-hover-popup-") as tmp:
        folder = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(QML_HARNESS, encoding="utf-8")

        with private_wayland(folder, capture_focus=False) as env:
            if env is None:
                print("SKIP: private Wayland unavailable")
                return
            cfg = Path(env["XDG_CONFIG_HOME"]) / "alis"
            cfg.mkdir(parents=True, exist_ok=True)
            data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            data["panelFamily"] = "abyss"
            data["performance"]["reduceAnimations"] = False
            data["abyss"]["companion"]["enabled"] = False
            data["shellUpdates"]["enabled"] = False
            (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")

            res = run_qs(folder, env, timeout=40)
            out = (res.stdout or "") + "\n" + (res.stderr or "")
            if (
                res.returncode != 0
                or "DOCK_APP_HOVER_POPUP_RUNTIME_PASS" not in out
                or re.search(
                    r"DOCK_APP_HOVER_POPUP_RUNTIME_FAIL|ReferenceError:|TypeError:|Binding loop|Unable to assign|is not a type",
                    out,
                )
            ):
                print(out)
                sys.exit(1)
            for line in out.splitlines():
                if "DOCK_APP_HOVER_POPUP_RUNTIME_PASS" in line:
                    print(line.strip())


if __name__ == "__main__":
    main()
