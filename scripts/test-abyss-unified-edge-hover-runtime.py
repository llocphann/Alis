#!/usr/bin/env python3
"""Wave C-3 silent verification: Unified Screen Edges hover continuity, FIFO, bridge & capacity=6."""
from __future__ import annotations

import json
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]


def check_source_contracts() -> None:
    content_qml = (ROOT / "modules/abyss/content/AbyssPopupContent.qml").read_text(encoding="utf-8")
    for token in (
        "property bool peerHovered: false",
        "readonly property bool bodyHovered: root.enabled && popupHover.hovered",
        "ctrl.noteHoverSurfaceActive(pid, !root.editorFocusHeld)",
        "ctrl.cancelHoverSurfaceClose(pid)",
    ):
        assert token in content_qml, f"AbyssPopupContent missing contract: {token}"

    presenter_qml = (ROOT / "modules/abyss/AbyssGenericPopupPresenter.qml").read_text(encoding="utf-8")
    for token in (
        "property bool peerHovered: false",
        "readonly property bool bodyHovered: Boolean(body.contentItem?.item?.bodyHovered)",
        "readonly property bool triggerHovered: Boolean(body.triggerHovered)",
        "readonly property bool contentFocused: Boolean(body.contentFocused)",
        "property bool peerHovered: root.peerHovered",
    ):
        assert token in presenter_qml, f"AbyssGenericPopupPresenter missing contract: {token}"

    companion_qml = (ROOT / "modules/abyss/AlisCompanionSurface.qml").read_text(encoding="utf-8")
    assert "readonly property bool directInteracting:" in companion_qml, "AlisCompanionSurface missing directInteracting"
    assert "active: root.session !== null" in companion_qml, "AlisCompanionSurface lost active: root.session !== null"

    ctrl_qml = (ROOT / "modules/abyss/AbyssSurfaceController.qml").read_text(encoding="utf-8")
    for token in (
        "readonly property int popupCapacity: 6",
        "property var popupSlots: [null, null, null, null, null, null]",
        "property bool sharedEdgeHoverEnabled: false",
        "property bool sharedEdgeHoverActive: false",
        "if (!root.sharedEdgeHoverEnabled || root._isFloatingIslandPopup(popup))",
        "oldest.retractPresentation()",
    ):
        assert token in ctrl_qml, f"AbyssSurfaceController missing contract: {token}"

    styled_qml = (ROOT / "modules/bar/StyledPopup.qml").read_text(encoding="utf-8")
    for token in (
        "function _armSharedHoldEligibility(): void",
        "root._sharedHoldEligible = false",
        "readonly property bool _sharedEdgeSessionHeld:",
        "readonly property bool _sharedPeerHeld: root._sharedEdgeSessionHeld && root.hoverActivates",
        "|| root._sharedPeerHeld",
        "|| (root._liquidController.sharedEdgeHoverEnabled && !root._isFloatingIslandPopup)",
        "root._liquidController?.sharedEdgeHoverEnabled",
    ):
        assert token in styled_qml, f"StyledPopup missing contract: {token}"

    overview_qml = (ROOT / "modules/bar/BarWorkspaceOverview.qml").read_text(encoding="utf-8")
    assert "!root._sharedEdgeSessionHeld" in overview_qml, "BarWorkspaceOverview missing _sharedEdgeSessionHeld gate"
    assert "fifoAutoClosable: true" in overview_qml, "BarWorkspaceOverview missing fifoAutoClosable: true"
    assert "onRequestClose: root.close()" in overview_qml, "BarWorkspaceOverview missing onRequestClose"

    preview_qml = (ROOT / "modules/bar/BarTaskbarPreview.qml").read_text(encoding="utf-8")
    assert "!root._sharedEdgeSessionHeld" in preview_qml, "BarTaskbarPreview missing _sharedEdgeSessionHeld gate"
    assert "fifoAutoClosable: true" in preview_qml, "BarTaskbarPreview missing fifoAutoClosable: true"
    assert "onRequestClose: root.close()" in preview_qml, "BarTaskbarPreview missing onRequestClose"

    corners_qml = (ROOT / "modules/abyss/AbyssCorners.qml").read_text(encoding="utf-8")
    assert "readonly property bool centerHoverDirectInteracting:" in corners_qml
    assert "readonly property bool notesHoverDirectInteracting:" in corners_qml

    perim_qml = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    for token in (
        "sharedEdgeHoverEnabled: true",
        "sharedEdgeHoverActive: window.screenEdgeHoverSessionActive",
        "readonly property bool screenEdgeDirectHoverActive:",
        "readonly property bool screenEdgeHoverSessionActive:",
        "id: edgeSessionBridgeTimer",
        "interval: 180",
        "readonly property bool sharedPeerHovered:",
        "window.screenEdgeHoverSessionActive",
        "|| liquid.waves.idleDisturbance",
        "placementPriority: window.dockHovered ? 2 : -1",
        'placementIntent: window.dockHovered ? "explicit" : "hover"',
    ):
        assert token in perim_qml, f"AbyssPerimeter missing contract: {token}"

    m_styled_direct = re.search(
        r"readonly property bool anyStyledPopupDirectInteracting:(.*?)readonly property bool genericPopupDirectInteracting:",
        perim_qml,
        re.S,
    )
    assert m_styled_direct, "Failed to locate anyStyledPopupDirectInteracting block"
    assert "popupPinned" not in m_styled_direct.group(1), (
        "anyStyledPopupDirectInteracting must not include popupPinned"
    )
    assert '["0","1","2","3"]' not in perim_qml and '["0", "1", "2", "3"]' not in perim_qml, (
        "AbyssPerimeter still contains hardcoded 4-slot popup host loop"
    )

    m = re.search(
        r"readonly property bool screenEdgeDirectHoverActive:(.*?)readonly property bool edgeOverlayBlocked:",
        perim_qml,
        re.S,
    )
    assert m, "Failed to locate screenEdgeDirectHoverActive block"
    direct_block = m.group(1)
    for forbidden in (
        "peerHovered",
        "_sharedPeerHeld",
        "exitGraceHeld",
        "effectiveContentHovered",
        "edgeSessionBridgeHeld",
        "notificationCenterDirectInteracting",
        "centerDirectInteracting",
        "notesDirectInteracting",
        "quickNotesDirectInteracting",
        "popupPinned",
    ):
        assert forbidden not in direct_block, (
            f"screenEdgeDirectHoverActive must stay strictly acyclic; found {forbidden}"
        )

    print("UNIFIED_EDGE_HOVER_SOURCE_CONTRACTS_PASS")


QML_RUNTIME_HARNESS = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.bar
import qs.modules.abyss
import qs.modules.abyss.content
import qs.modules.abyss.looks
import "modules/abyss/looks/AbyssBodyPlacement.js" as BodyPlacement
import "modules/abyss/looks/AbyssGeometry.js" as Geometry

ShellRoot {
    id: root
    property int checks: 0

    function check(cond, msg) {
        checks++
        if (!cond) throw new Error(msg)
    }

    function rectsOverlap(a, b) {
        if (!a || !b || a.width <= 0 || a.height <= 0 || b.width <= 0 || b.height <= 0)
            return false
        return a.x < b.x + b.width && a.x + a.width > b.x
            && a.y < b.y + b.height && a.y + a.height > b.y
    }

    Component.onCompleted: Quickshell.watchFiles = false

    // Real AbyssPerimeter integration probe on the output
    AbyssPerimeter {
        id: realPerimeter
    }

    // Controlled unified screen-edge testbench matching AbyssPerimeter wiring
    FloatingWindow {
        id: benchWindow
        visible: true
        implicitWidth: 1600
        implicitHeight: 900
        color: "#11161c"

        Item {
            id: scene
            anchors.fill: parent

            property bool bridgeLatch: false
            property bool suppressBridge: false
            property bool overlayBlocked: false
            readonly property bool bridgeHeld: scene.bridgeLatch && !scene.directHoverActive && !scene.overlayBlocked
            property string genericKind: ""
            property bool genericTransient: true
            property string genericHoverKind: ""
            property bool companionDirect: false
            property bool dockDirect: false
            property bool dockHovered: false
            property bool barAutoHideDirect: false
            property bool barRevealed: false

            function _hosts() {
                const list = []
                for (let i = 0; i < ctrl.popupCapacity; ++i) {
                    const h = ctrl.popupHosts[String(i)]
                    if (h) list.push(h)
                }
                return list
            }

            readonly property bool anyPopupDirect: _hosts().some(h => Boolean(h.hostedPopup?._lingerVisible) && (h.directHovered || h.contentFocused))
            readonly property bool directHoverActive:
                clockAnchor.hovered
                || weatherAnchor.hovered
                || notesAnchor.hovered
                || overviewAnchor.hovered
                || taskbarAnchor.hovered
                || extraAnchor1.hovered
                || extraAnchor2.hovered
                || extraAnchor3.hovered
                || bottomAnchor.hovered
                || leftReveal.edgeHovered
                || leftReveal.bodyHovered
                || scene.anyPopupDirect
                || scene.genericHoverKind.length > 0
                || (genPopup.open && (genPopup.bodyHovered || genPopup.triggerHovered || genPopup.contentFocused))
                || scene.dockDirect
                || scene.companionDirect
                || scene.barAutoHideDirect

            readonly property bool hasHoverableOpen:
                scene.dockHovered || scene.barRevealed || leftReveal.open || genPopup.open
                || _hosts().some(h => Boolean(h.hostedPopup?._lingerVisible))

            readonly property bool sessionActive: !scene.overlayBlocked && (scene.directHoverActive || scene.bridgeLatch)

            function clearBridge() {
                bridgeTimer.stop()
                scene.bridgeLatch = false
            }

            function closeAll() {
                scene.suppressBridge = true
                scene.clearBridge()
                ctrl.dismissPopups()
                scene.genericKind = ""
                scene.genericHoverKind = ""
                leftReveal.open = false
                leftReveal.ownedOpen = false
                overviewPopup.previewOpen = false
                taskbarPreview.previewOpen = false
                scene.dockHovered = false
                scene.barRevealed = false
                Qt.callLater(() => { scene.suppressBridge = false })
            }

            Timer {
                id: bridgeTimer
                interval: 180
                repeat: false
                onTriggered: scene.bridgeLatch = false
            }

            onDirectHoverActiveChanged: {
                if (scene.directHoverActive) {
                    bridgeTimer.stop()
                    if (!scene.suppressBridge && !scene.overlayBlocked)
                        scene.bridgeLatch = true
                    return
                }
                if (scene.suppressBridge || scene.overlayBlocked || !scene.hasHoverableOpen) {
                    scene.clearBridge()
                    return
                }
                scene.bridgeLatch = true
                bridgeTimer.restart()
            }

            onOverlayBlockedChanged: {
                if (scene.overlayBlocked)
                    scene.clearBridge()
            }

            AbyssSurfaceController {
                id: ctrl
                outputName: "BENCH-1"
                outputWidth: scene.width
                outputHeight: scene.height
                presentationItem: scene
                sharedEdgeHoverEnabled: true
                sharedEdgeHoverActive: scene.sessionActive
                edgeInsets: ({left: 8, top: 44, right: 8, bottom: 8})
                fifoWaitCapMs: 900
                fifoCloseStepMs: 50
            }

            Repeater {
                model: ctrl.popupCapacity
                delegate: AbyssBodyHost {
                    id: hostSlot
                    required property int index
                    readonly property var entry: ctrl.popupSlots[index] ?? null
                    readonly property var hostedPopup: entry?.popup ?? null
                    identity: "styledPopup" + index
                    controller: ctrl
                    anchors.fill: parent
                    outputName: "BENCH-1"
                    edge: hostedPopup?._attachmentEdge ?? "top"
                    open: hostedPopup?.presentationActive ?? false
                    externalProgress: hostedPopup?.revealProgress ?? 0
                    embeddedItem: hostedPopup?.contentItem ?? null
                    along: (hostedPopup?._attachmentEdge ?? "top") === "bottom"
                        ? ((scene.width - 240) / 2)
                        : (60 + index * 210)
                    span: (hostedPopup?._attachmentEdge ?? "top") === "bottom" ? 240 : 180
                    depth: 120
                    padding: 10
                    edgeInsets: ({left: 8, top: 44, right: 8, bottom: 8})
                    Component.onCompleted: ctrl.registerPopupHost(index, hostSlot)
                    Component.onDestruction: ctrl.unregisterPopupHost(index, hostSlot)

                    property bool bodyHoverOverride: false
                    readonly property bool directHovered:
                        bodyHoverOverride
                        || (hostedPopup?._anchorHovered ?? false)
                        || (hostedPopup?.hoverTarget?.hovered ?? false)
                        || (hostedPopup?.moduleHoverActive ?? false)
                    readonly property bool sharedPeerHovered: open && scene.sessionActive
                    readonly property bool effectiveContentHovered: bodyHoverOverride || sharedPeerHovered
                    readonly property bool fifoAutoClosable: Boolean(hostedPopup?.fifoAutoClosable ?? false)

                    function _syncFifo(): void {
                        if (!ctrl) return
                        if (directHovered || (open && effectiveContentHovered)) {
                            ctrl.noteHoverSurfaceActive(identity, fifoAutoClosable)
                        } else if (!open) {
                            ctrl.clearHoverSurface(identity)
                        } else {
                            ctrl.noteHoverSurfaceLeave(identity, fifoAutoClosable)
                        }
                    }

                    onDirectHoveredChanged: _syncFifo()
                    onOpenChanged: _syncFifo()
                    onBodyHoverOverrideChanged: {
                        if (hostedPopup) hostedPopup._contentHovered = bodyHoverOverride
                    }
                    onEffectiveContentHoveredChanged: _syncFifo()
                    onHostedPopupChanged: {
                        if (hostedPopup) hostedPopup._contentHovered = bodyHoverOverride
                        _syncFifo()
                    }
                }
            }

            // Mock Bar triggers
            Item { id: clockAnchor; x: 100; y: 4; width: 60; height: 32; property bool hovered: false; property var liquidController: ctrl; property string attachedEdge: "top"; property string kind: "clock" }
            Item { id: weatherAnchor; x: 280; y: 4; width: 60; height: 32; property bool hovered: false; property var liquidController: ctrl; property string attachedEdge: "top"; property string kind: "weather" }
            Item { id: notesAnchor; x: 460; y: 4; width: 60; height: 32; property bool hovered: false; property var liquidController: ctrl; property string attachedEdge: "top"; property string kind: "notesTimers" }
            Item { id: overviewAnchor; x: 640; y: 4; width: 60; height: 32; property bool hovered: false; property var liquidController: ctrl; property string attachedEdge: "top"; property string kind: "workspaces" }
            Item { id: taskbarAnchor; x: 820; y: 4; width: 60; height: 32; property bool hovered: false; property var liquidController: ctrl; property string attachedEdge: "top"; property string kind: "taskbar" }
            Item { id: extraAnchor1; x: 960; y: 4; width: 60; height: 32; property bool hovered: false; property var liquidController: ctrl; property string attachedEdge: "top"; property string kind: "battery" }
            Item { id: extraAnchor2; x: 1100; y: 4; width: 60; height: 32; property bool hovered: false; property var liquidController: ctrl; property string attachedEdge: "top"; property string kind: "resources" }
            Item { id: extraAnchor3; x: 1240; y: 4; width: 60; height: 32; property bool hovered: false; property var liquidController: ctrl; property string attachedEdge: "top"; property string kind: "media" }
            Item { id: bottomAnchor; x: 760; y: 864; width: 80; height: 32; property bool hovered: false; property var liquidController: ctrl; property string attachedEdge: "bottom"; property string kind: "bottomTest" }

            StyledPopup {
                id: bottomPopup
                hoverTarget: bottomAnchor
                hoverActivates: true
                attachmentEdgeOverride: "bottom"
                Item { implicitWidth: 220; implicitHeight: 110 }
            }

            AbyssBodyHost {
                id: dockHost
                identity: "dock"
                controller: ctrl
                anchors.fill: parent
                outputName: "BENCH-1"
                edge: "bottom"
                open: scene.dockHovered
                placementPriority: scene.dockHovered ? 2 : -1
                placementIntent: scene.dockHovered ? "explicit" : "hover"
                along: (scene.width - 360) / 2
                span: 360
                depth: 72
                padding: 10
                edgeInsets: ({left: 8, top: 44, right: 8, bottom: 8})
                Item { implicitWidth: 340; implicitHeight: 52 }
            }

            StyledPopup {
                id: clockPopup
                hoverTarget: clockAnchor
                hoverActivates: true
                Item { implicitWidth: 160; implicitHeight: 90 }
            }
            StyledPopup {
                id: weatherPopup
                hoverTarget: weatherAnchor
                hoverActivates: true
                Item { implicitWidth: 160; implicitHeight: 90 }
            }
            StyledPopup {
                id: notesPopup
                hoverTarget: notesAnchor
                hoverActivates: true
                Item { implicitWidth: 160; implicitHeight: 90 }
            }
            StyledPopup {
                id: extraPopup1
                hoverTarget: extraAnchor1
                hoverActivates: true
                Item { implicitWidth: 140; implicitHeight: 80 }
            }
            StyledPopup {
                id: extraPopup2
                hoverTarget: extraAnchor2
                hoverActivates: true
                Item { implicitWidth: 140; implicitHeight: 80 }
            }
            StyledPopup {
                id: extraPopup3
                hoverTarget: extraAnchor3
                hoverActivates: true
                Item { implicitWidth: 140; implicitHeight: 80 }
            }

            BarWorkspaceOverview {
                id: overviewPopup
                dockHovered: scene.dockHovered
            }
            BarTaskbarPreview {
                id: taskbarPreview
                dockHovered: scene.dockHovered
                barPosition: "top"
            }

            Item { id: leftPanelBody; x: 8; y: 120; width: 220; height: 320 }
            AbyssSidebarReveal {
                id: leftReveal
                controller: ctrl
                surfaceId: "leftPanel"
                bodyItem: leftPanelBody
                revealDelay: 10
                closeDelay: 160
                peerHovered: scene.sessionActive
                onRevealRequested: leftReveal.open = true
                onHideRequested: leftReveal.open = false
            }

            AbyssGenericPopupPresenter {
                id: genPopup
                anchors.fill: parent
                controller: ctrl
                outputName: "BENCH-1"
                outputWidth: scene.width
                outputHeight: scene.height
                requestedKind: scene.genericKind
                transientOpen: scene.genericTransient
                requestedOpen: scene.genericKind.length > 0
                requestedFallbackEdge: "top"
                requestedAlongCenter: 1050
                hoverKind: scene.genericHoverKind
                peerHovered: scene.sessionActive
                onCloseRequested: kind => {
                    if (scene.genericKind === kind) scene.genericKind = ""
                }
            }
        }

        // Second independent output controller to verify per-output isolation
        Item {
            id: scene2
            anchors.fill: parent

            readonly property bool anyPopupDirect: [0, 1, 2, 3, 4, 5].some(i => {
                const h = ctrl2.popupHosts[String(i)]
                return Boolean(h && h.hostedPopup?._lingerVisible && (h.directHovered || h.contentFocused))
            })
            readonly property bool sessionActive: clockAnchor2.hovered || weatherAnchor2.hovered || anyPopupDirect

            AbyssSurfaceController {
                id: ctrl2
                outputName: "BENCH-2"
                outputWidth: scene2.width
                outputHeight: scene2.height
                presentationItem: scene2
                sharedEdgeHoverEnabled: true
                sharedEdgeHoverActive: scene2.sessionActive
                edgeInsets: ({left: 8, top: 44, right: 8, bottom: 8})
                fifoWaitCapMs: 900
                fifoCloseStepMs: 50
            }

            Repeater {
                model: ctrl2.popupCapacity
                delegate: AbyssBodyHost {
                    id: hostSlot2
                    required property int index
                    readonly property var entry: ctrl2.popupSlots[index] ?? null
                    readonly property var hostedPopup: entry?.popup ?? null
                    identity: "styledPopup" + index
                    controller: ctrl2
                    anchors.fill: parent
                    outputName: "BENCH-2"
                    edge: "top"
                    open: hostedPopup?.presentationActive ?? false
                    externalProgress: hostedPopup?.revealProgress ?? 0
                    embeddedItem: hostedPopup?.contentItem ?? null
                    along: 60 + index * 210
                    span: 180
                    depth: 120
                    padding: 10
                    edgeInsets: ({left: 8, top: 44, right: 8, bottom: 8})
                    Component.onCompleted: ctrl2.registerPopupHost(index, hostSlot2)
                    Component.onDestruction: ctrl2.unregisterPopupHost(index, hostSlot2)

                    readonly property bool directHovered:
                        (hostedPopup?._anchorHovered ?? false)
                        || (hostedPopup?.hoverTarget?.hovered ?? false)
                        || (hostedPopup?.moduleHoverActive ?? false)
                    readonly property bool sharedPeerHovered: open && scene2.sessionActive
                    readonly property bool effectiveContentHovered: sharedPeerHovered
                    readonly property bool fifoAutoClosable: Boolean(hostedPopup?.fifoAutoClosable ?? false)
                    function _syncFifo(): void {
                        if (!ctrl2) return
                        if (directHovered || (open && effectiveContentHovered)) {
                            ctrl2.noteHoverSurfaceActive(identity, fifoAutoClosable)
                        } else if (!open) {
                            ctrl2.clearHoverSurface(identity)
                        } else {
                            ctrl2.noteHoverSurfaceLeave(identity, fifoAutoClosable)
                        }
                    }
                    onDirectHoveredChanged: _syncFifo()
                    onOpenChanged: _syncFifo()
                    onEffectiveContentHoveredChanged: _syncFifo()
                    onHostedPopupChanged: _syncFifo()
                }
            }

            Item { id: clockAnchor2; x: 100; y: 4; width: 60; height: 32; property bool hovered: false; property var liquidController: ctrl2; property string attachedEdge: "top"; property string kind: "clock" }
            Item { id: weatherAnchor2; x: 280; y: 4; width: 60; height: 32; property bool hovered: false; property var liquidController: ctrl2; property string attachedEdge: "top"; property string kind: "weather" }

            StyledPopup {
                id: clockPopup2
                hoverTarget: clockAnchor2
                hoverActivates: true
                Item { implicitWidth: 160; implicitHeight: 90 }
            }
            StyledPopup {
                id: weatherPopup2
                hoverTarget: weatherAnchor2
                hoverActivates: true
                Item { implicitWidth: 160; implicitHeight: 90 }
            }
        }
    }

    TestCase {
        id: tc
        name: "UnifiedEdgeHoverRuntime"
        when: false

        function run() {
            const findLiquid = (obj) => {
                if (!obj) return null
                if (obj.popupCapacity !== undefined && obj.sharedEdgeHoverEnabled !== undefined) return obj
                const kids = obj.children ?? []
                for (let i = 0; i < kids.length; ++i) { const r = findLiquid(kids[i]); if (r) return r }
                const res = obj.resources ?? []
                for (let i = 0; i < res.length; ++i) { const r = findLiquid(res[i]); if (r) return r }
                return null
            }
            const findByProp = (obj, prop) => {
                if (!obj) return null
                if (obj[prop] !== undefined) return obj
                const kids = obj.children ?? []
                for (let i = 0; i < kids.length; ++i) { const r = findByProp(kids[i], prop); if (r) return r }
                const res = obj.resources ?? []
                for (let i = 0; i < res.length; ++i) { const r = findByProp(res[i], prop); if (r) return r }
                return null
            }
            try {
                wait(80)
                // 0. Check real AbyssPerimeter wiring & live state transitions on output
                if ((realPerimeter.outputHosts?.length ?? 0) > 0) {
                    const pw = realPerimeter.outputHosts[0]
                    root.check(pw.screenEdgeHoverSessionActive === false, "Real perimeter idle session should start false")
                    const realLiquid = findLiquid(pw.contentItem) ?? findLiquid(pw)
                    root.check(realLiquid !== null, "Real perimeter liquid controller must exist")
                    root.check(realLiquid.sharedEdgeHoverEnabled === true, "Real perimeter liquid must enable sharedEdgeHoverEnabled")
                    root.check(realLiquid.popupCapacity === 6 && realLiquid.popupSlots.length === 6, "Real perimeter liquid must have capacity 6")
                    const realBar = findByProp(pw.contentItem, "hoveredModuleKinds") ?? findByProp(pw, "hoveredModuleKinds")
                    root.check(realBar !== null, "Real perimeter AbyssBar must exist")
                    realBar.setModuleKindHovered("clock", true)
                    wait(20)
                    root.check(pw.screenEdgeDirectHoverActive === true && pw.screenEdgeHoverSessionActive === true,
                        "Real perimeter Bar module hover must activate screenEdgeHoverSessionActive")
                    realBar.setModuleKindHovered("clock", false)
                    wait(20)
                    root.check(pw.screenEdgeHoverSessionActive === false || pw.hasHoverableEdgeSurfaceOpen,
                        "Real perimeter without open surface clears immediately")
                    pw.closePopup()
                    wait(20)
                    root.check(!pw.edgeSessionBridgeHeld, "Real perimeter closePopup() must clear bridge instantaneously")
                } else {
                    root.check(false, "Expected realPerimeter.outputHosts.length > 0")
                }

                // Force animations off for deterministic slot timing tests
                GlobalStates.deferredPanelsReady = true
                GlobalStates.shellEntryReady = true
                Config.setNestedValue("performance.reduceAnimations", true)
                wait(40)

                // (a) Clock -> Weather coexistence
                clockAnchor.hovered = true
                tryVerify(() => clockPopup.presentationActive && ctrl.activePopups.length === 1, 1500)
                clockAnchor.hovered = false
                weatherAnchor.hovered = true
                tryVerify(() => weatherPopup.presentationActive && ctrl.activePopups.length === 2, 1500)
                wait(240)
                root.check(clockPopup.presentationActive && weatherPopup.presentationActive,
                    "Case (a): Clock must stay open when moving onto Weather")

                // Reset
                scene.closeAll()
                weatherAnchor.hovered = false
                tryVerify(() => ctrl.activePopups.length === 0, 1000)

                // (b) Clock -> Left Sidebar -> QuickNotes coexistence + FIFO drain
                clockAnchor.hovered = true
                tryVerify(() => clockPopup.presentationActive, 1000)
                wait(25)
                clockAnchor.hovered = false
                leftReveal.edgeHovered = true
                tryVerify(() => leftReveal.open === true, 1000)
                wait(25)
                leftReveal.edgeHovered = false
                notesAnchor.hovered = true
                tryVerify(() => notesPopup.presentationActive, 1000)
                wait(240)
                root.check(clockPopup.presentationActive && leftReveal.open && notesPopup.presentationActive,
                    "Case (b): Clock + Left Sidebar + QuickNotes must all remain open simultaneously")

                const cSlot = "styledPopup" + ctrl._popupSlot(clockPopup)
                const nSlot = "styledPopup" + ctrl._popupSlot(notesPopup)
                const fifoOrder = []
                // Leave all screen edge triggers -> 180ms bridge -> FIFO drain
                notesAnchor.hovered = false
                wait(40)
                root.check(scene.sessionActive === true && scene.bridgeHeld === true,
                    "Case (b/d): 180ms bridge must hold session during initial exit")

                // Wait for bridge expiry and track close order cleanly
                const watchTimer = Qt.createQmlObject('import QtQuick; Timer { interval: 15; repeat: true }', tc)
                let cDone = false, lDone = false, nDone = false
                watchTimer.triggered.connect(() => {
                    if (!cDone && !clockPopup.presentationActive) { cDone = true; fifoOrder.push("clock") }
                    if (!lDone && !leftReveal.open) { lDone = true; fifoOrder.push("leftSidebar") }
                    if (!nDone && !notesPopup.presentationActive) { nDone = true; fifoOrder.push("quickNotes") }
                })
                watchTimer.start()
                tryVerify(() => cDone && lDone && nDone, 2500)
                watchTimer.stop()
                watchTimer.destroy()
                root.check(JSON.stringify(fifoOrder) === JSON.stringify(["clock", "leftSidebar", "quickNotes"]),
                    "Case (b): strict FIFO drain expected [clock,leftSidebar,quickNotes], got " + JSON.stringify(fifoOrder))
                root.check(cSlot.length > 0 && nSlot.length > 0, "Case (b) slot ids valid")

                // (c) Generic popup (utilities) <-> Bar StyledPopup (Clock) + Companion coexistence
                scene.genericHoverKind = "utilities"
                scene.genericKind = "utilities"
                tryVerify(() => genPopup.open && genPopup.presented, 1500)
                scene.genericHoverKind = ""
                clockAnchor.hovered = true
                tryVerify(() => clockPopup.presentationActive, 1000)
                wait(750) // longer than generic popup 650ms idleDismissDelay!
                root.check(genPopup.open && scene.genericKind === "utilities" && clockPopup.presentationActive,
                    "Case (c): Utilities generic popup must coexist with Clock StyledPopup without idle eviction")
                // Moving onto Companion keeps Clock & Utilities open cleanly
                clockAnchor.hovered = false
                scene.companionDirect = true
                wait(320)
                root.check(genPopup.open && clockPopup.presentationActive && scene.sessionActive,
                    "Case (c2): Companion direct interaction holds Clock and Utilities open")
                // Leaving all edges allows generic idleDismiss + Clock to close cleanly
                scene.companionDirect = false
                tryVerify(() => !clockPopup.presentationActive && !genPopup.open, 2200)

                // (d) 180ms bare-rim bridge linger (<180ms keeps alive, >250ms drops)
                clockAnchor.hovered = true
                tryVerify(() => clockPopup.presentationActive, 1000)
                clockAnchor.hovered = false
                wait(80)
                root.check(scene.bridgeHeld === true && scene.sessionActive === true && clockPopup.presentationActive,
                    "Case (d): 80ms gap must keep 180ms bridge and Clock alive")
                // Re-entering another edge module cancels bridge cleanly
                weatherAnchor.hovered = true
                tryVerify(() => weatherPopup.presentationActive && !scene.bridgeHeld && scene.sessionActive, 1000)
                root.check(clockPopup.presentationActive, "Case (d): Clock survived 80ms rim jump onto Weather")
                weatherAnchor.hovered = false
                wait(260)
                root.check(!scene.bridgeHeld && !scene.sessionActive,
                    "Case (d): >250ms off-edge must clear bridge and session")
                tryVerify(() => !clockPopup.presentationActive && !weatherPopup.presentationActive, 1200)

                // (e) Escape / closeAll() instant dismissal with zero bridge linger
                clockAnchor.hovered = true
                tryVerify(() => clockPopup.presentationActive, 1000)
                clockAnchor.hovered = false
                weatherAnchor.hovered = true
                tryVerify(() => weatherPopup.presentationActive, 1000)
                leftReveal.open = true
                leftReveal.ownedOpen = true
                scene.genericKind = "wifi"
                scene.genericHoverKind = "wifi"
                tryVerify(() => genPopup.open, 1000)
                weatherAnchor.hovered = false
                scene.genericHoverKind = ""
                scene.closeAll()
                wait(20)
                root.check(!scene.bridgeHeld && !scene.sessionActive
                    && !clockPopup.presentationActive && !weatherPopup.presentationActive
                    && !leftReveal.open && scene.genericKind === "",
                    "Case (e): closeAll/Escape must instantaneously dismiss everything with zero bridge linger")

                // (f) Overlay preemption clears bridge instantaneously
                clockAnchor.hovered = true
                tryVerify(() => clockPopup.presentationActive, 1000)
                clockAnchor.hovered = false
                wait(50)
                root.check(scene.bridgeHeld === true, "Case (f) pre-overlay bridge active")
                scene.overlayBlocked = true
                wait(10)
                root.check(!scene.bridgeHeld && !scene.sessionActive, "Case (f): overlay preemption must clear bridge immediately")
                scene.overlayBlocked = false
                scene.closeAll()
                tryVerify(() => ctrl.activePopups.length === 0, 1000)

                // (g) BarWorkspaceOverview & BarTaskbarPreview edge session hold + close
                overviewPopup.showWorkspace(1, overviewAnchor)
                tryVerify(() => overviewPopup.presentationActive, 1000)
                clockAnchor.hovered = true
                tryVerify(() => clockPopup.presentationActive, 1000)
                wait(320) // > 220ms overview timer!
                root.check(overviewPopup.presentationActive && overviewPopup.previewOpen,
                    "Case (g): BarWorkspaceOverview must remain open during shared Screen Edge session")
                clockAnchor.hovered = false
                tryVerify(() => !overviewPopup.presentationActive && !clockPopup.presentationActive, 1500)

                taskbarPreview.anchorItem = taskbarAnchor
                taskbarPreview.previewToplevels = [{ title: "Dummy", appId: "dummy" }]
                taskbarPreview.previewOpen = true
                tryVerify(() => taskbarPreview.presentationActive, 1000)
                weatherAnchor.hovered = true
                wait(350) // > 250ms taskbarPreview timer!
                root.check(taskbarPreview.presentationActive && taskbarPreview.previewOpen,
                    "Case (g): BarTaskbarPreview must remain open during shared Screen Edge session")
                weatherAnchor.hovered = false
                tryVerify(() => !taskbarPreview.presentationActive && !weatherPopup.presentationActive, 1500)

                // (h) Capacity 6 + smooth 7th overflow without spin
                clockAnchor.hovered = true; tryVerify(() => clockPopup.presentationActive, 1000); clockAnchor.hovered = false
                weatherAnchor.hovered = true; tryVerify(() => weatherPopup.presentationActive, 1000); weatherAnchor.hovered = false
                notesAnchor.hovered = true; tryVerify(() => notesPopup.presentationActive, 1000); notesAnchor.hovered = false
                extraAnchor1.hovered = true; tryVerify(() => extraPopup1.presentationActive, 1000); extraAnchor1.hovered = false
                extraAnchor2.hovered = true; tryVerify(() => extraPopup2.presentationActive, 1000); extraAnchor2.hovered = false
                extraAnchor3.hovered = true; tryVerify(() => extraPopup3.presentationActive, 1000)
                root.check(ctrl.activePopups.length === 6,
                    "Case (h): capacity=6 must host 6 simultaneous popups, got " + ctrl.activePopups.length)
                // Open 7th (overviewPopup) -> smoothly retracts oldest (clockPopup) and hosts 7th
                overviewPopup.showWorkspace(1, overviewAnchor)
                tryVerify(() => !clockPopup.presentationActive && overviewPopup.presentationActive && ctrl.activePopups.length === 6, 1500)
                extraAnchor3.hovered = false
                scene.closeAll()
                tryVerify(() => ctrl.activePopups.length === 0, 1200)

                // (i) Boundary-size min/default/max AbyssBodyPlacement non-overlap for 6 popups
                const sizes = [
                    { name: "min", w: 1280, h: 720 },
                    { name: "default", w: 1920, h: 1080 },
                    { name: "max", w: 3840, h: 2160 }
                ]
                for (const sz of sizes) {
                    const insets = { left: 10, top: 44, right: 10, bottom: 10 }
                    const reqs = []
                    for (let i = 0; i < 6; ++i) {
                        reqs.push({
                            id: "p" + i,
                            open: true,
                            order: i + 1,
                            priority: 0,
                            intentWeight: 0,
                            padding: 12,
                            minSpan: 180,
                            minDepth: 110,
                            allowInward: true,
                            allowLateralShift: true,
                            allowPerpendicularShift: false,
                            maxLateralShift: 220,
                            cooperativeShrink: false,
                            cooperativePeer: false,
                            intent: "hover",
                            edgeInsets: insets,
                            record: Geometry.panel(sz.w, sz.h, insets, "top",
                                40 + i * Math.floor((sz.w - 160) / 6), 240, 180, 1, 12, [], false)
                        })
                    }
                    const placed = BodyPlacement.arrange(reqs, sz.w, sz.h, insets, 24, [], 24)
                    const vis = []
                    for (const k of Object.keys(placed)) {
                        if (placed[k]?.visible !== false && placed[k]?.surface)
                            vis.push(placed[k].surface)
                    }
                    for (let a = 0; a < vis.length; ++a) {
                        for (let b = a + 1; b < vis.length; ++b) {
                            root.check(!root.rectsOverlap(vis[a], vis[b]),
                                "Boundary placement overlap on " + sz.name + " between " + JSON.stringify(vis[a]) + " and " + JSON.stringify(vis[b]))
                        }
                    }
                }

                // (j) Dock overlapping bottom popup must NOT be evicted when hovered
                bottomAnchor.hovered = true
                tryVerify(() => bottomPopup.presentationActive, 1500)
                scene.dockDirect = true
                scene.dockHovered = true
                tryVerify(() => dockHost.presented && dockHost.placementVisible, 1500)
                wait(40)
                root.check(dockHost.presented && !Boolean(dockHost.placement?.evicted),
                    "Case (j): Hover-revealed dock must claim bottom edge instead of getting evicted by overlapping bottom popup")
                root.check(bottomPopup.presentationActive,
                    "Case (j): Overlapping bottom popup must stay visible (stacked inward/shifted) while dock is hovered")
                if (dockHost.effectivePlacement?.surface && bottomPopup._liquidHost?.effectivePlacement?.surface) {
                    root.check(!root.rectsOverlap(dockHost.effectivePlacement.surface, bottomPopup._liquidHost.effectivePlacement.surface),
                        "Case (j): Dock and overlapping bottom popup must have non-overlapping placed surfaces")
                }
                bottomAnchor.hovered = false
                scene.dockDirect = false
                scene.dockHovered = false
                scene.closeAll()
                tryVerify(() => ctrl.activePopups.length === 0 && !dockHost.presented, 1200)

                // (k) Pinned QuickNotes on real AbyssPerimeter must NOT trap screenEdgeHoverSessionActive
                if ((realPerimeter.outputHosts?.length ?? 0) > 0) {
                    const pw = realPerimeter.outputHosts[0]
                    const realCorners = findByProp(pw.contentItem, "notesDirectInteracting") ?? findByProp(pw, "notesDirectInteracting")
                    const realBar2 = findByProp(pw.contentItem, "hoveredModuleKinds") ?? findByProp(pw, "hoveredModuleKinds")
                    root.check(realCorners !== null && realBar2 !== null, "Case (k): realCorners and realBar must exist")
                    const realNotesPopup = findByProp(realCorners, "popupPinned")
                    root.check(realNotesPopup !== null, "Case (k): realNotesPopup with popupPinned must exist")
                    realNotesPopup.popupPinned = true
                    realBar2.setModuleKindHovered("clock", true)
                    wait(20)
                    root.check(pw.screenEdgeHoverSessionActive === true,
                        "Case (k): clock hover activates session even with pinned notes")
                    realBar2.setModuleKindHovered("clock", false)
                    wait(260)
                    root.check(pw.screenEdgeDirectHoverActive === false && pw.screenEdgeHoverSessionActive === false,
                        "Case (k): Pinned QuickNotes must NOT keep screenEdgeHoverSessionActive alive after pointer leaves edge")
                    realNotesPopup.popupPinned = false
                }

                // (l) Animated mid-retract no-resurrection + direct-hover re-arming
                Config.setNestedValue("performance.reduceAnimations", false)
                wait(40)
                try {
                    clockAnchor.hovered = true
                    tryVerify(() => clockPopup.presentationActive && clockPopup._sharedHoldEligible, 1500)
                    clockAnchor.hovered = false
                    // Wait through 180ms bridge + 90ms hoverTransfer until _beginRetract starts while _lingerVisible stays true
                    tryVerify(() => !clockPopup.requestedVisible && !clockPopup.liquidSemanticVisible && clockPopup._lingerVisible, 1500)
                    // Now another peer on the edge becomes hovered mid-retract
                    weatherAnchor.hovered = true
                    wait(80)
                    root.check(!clockPopup.requestedVisible && !clockPopup.liquidSemanticVisible && !clockPopup._sharedHoldEligible,
                        "Case (l): Mid-retract clockPopup must NOT resurrect when peer weatherAnchor is hovered")
                    tryVerify(() => !clockPopup._lingerVisible && !clockPopup.presentationActive && weatherPopup.presentationActive, 1500)
                    weatherAnchor.hovered = false
                    scene.closeAll()
                    tryVerify(() => ctrl.activePopups.length === 0 && !clockPopup._lingerVisible && !weatherPopup._lingerVisible, 1500)

                    // Direct re-hover during retract must re-arm _sharedHoldEligible for subsequent peer transition
                    clockAnchor.hovered = true
                    tryVerify(() => clockPopup.presentationActive && clockPopup._sharedHoldEligible, 1500)
                    clockAnchor.hovered = false
                    tryVerify(() => !clockPopup.requestedVisible && !clockPopup.liquidSemanticVisible && clockPopup._lingerVisible, 1500)
                    clockAnchor.hovered = true
                    tryVerify(() => clockPopup.requestedVisible && clockPopup.presentationActive && clockPopup._sharedHoldEligible, 1500)
                    clockAnchor.hovered = false
                    weatherAnchor.hovered = true
                    wait(260)
                    root.check(clockPopup.presentationActive && weatherPopup.presentationActive,
                        "Case (l): Direct re-hover mid-retract must re-arm _sharedHoldEligible across peer transitions")
                    weatherAnchor.hovered = false
                    scene.closeAll()
                    tryVerify(() => ctrl.activePopups.length === 0, 1500)
                } finally {
                    Config.setNestedValue("performance.reduceAnimations", true)
                    wait(20)
                }

                // (m) Multi-output isolation: active session on BENCH-1 must NOT hold BENCH-2 popups open
                clockAnchor2.hovered = true
                tryVerify(() => clockPopup2.presentationActive, 1200)
                clockAnchor.hovered = true
                tryVerify(() => clockPopup.presentationActive, 1200)
                clockAnchor2.hovered = false
                tryVerify(() => !clockPopup2.presentationActive, 1500)
                root.check(clockPopup.presentationActive,
                    "Case (m): BENCH-2 popup must auto-close cleanly even while BENCH-1 has an active edge session")
                clockAnchor.hovered = false
                scene.closeAll()
                tryVerify(() => ctrl.activePopups.length === 0 && ctrl2.activePopups.length === 0, 1200)

                // (n) Real perimeter auto-hide detached Island hover popup + zero Screen Edge session leak
                if ((realPerimeter.outputHosts?.length ?? 0) > 0) {
                    const pw = realPerimeter.outputHosts[0]
                    const realBar = findByProp(pw.contentItem, "hoveredModuleKinds") ?? findByProp(pw, "hoveredModuleKinds")
                    root.check(realBar !== null, "Case (n): realPerimeter AbyssBar must exist")
                    const findPopOn = (item) => findByProp(item, "hoverActivates")
                    const origDraft = realBar.draftPlacements
                    realBar.draftPlacements = [
                        { id: "islClk", kind: "clock", edge: "top", position: 0.45, enabled: true, detached: true, autoHide: true },
                        { id: "islWea", kind: "weather", edge: "top", position: 0.62, enabled: true, detached: true, autoHide: true },
                        { id: "edgeBat", kind: "battery", edge: "top", position: 0.95, enabled: true, detached: false, autoHide: false }
                    ]
                    Config.setNestedValue("performance.reduceAnimations", false)
                    wait(120)
                    try {
                        const mClk = realBar.itemForId("islClk")
                        const mWea = realBar.itemForId("islWea")
                        root.check(mClk !== null && mWea !== null, "Case (n): detached Island clock & weather modules must mount")
                        const clkPop = findPopOn(mClk)
                        const weaPop = findPopOn(mWea)
                        root.check(clkPop !== null && weaPop !== null, "Case (n): Island modules must own StyledPopups")
                        mouseMove(pw.contentItem, Math.round(mClk.x + mClk.width * 0.5), Math.round(mClk.y + mClk.height * 0.5))
                        tryVerify(() => mClk.autoHideRevealed && mClk.hovered && clkPop.presentationActive, 1800)
                        wait(40)
                        root.check(pw.screenEdgeDirectHoverActive === false && pw.screenEdgeHoverSessionActive === false,
                            "Case (n): Hovering floating Island module + popup must NOT leak screenEdgeHoverSessionActive")
                        mouseMove(pw.contentItem, Math.round(mWea.x + mWea.width * 0.5), Math.round(mWea.y + mWea.height * 0.5))
                        tryVerify(() => mWea.autoHideRevealed && mWea.hovered && weaPop.presentationActive && !clkPop.presentationActive, 1800)
                        wait(40)
                        root.check(pw.screenEdgeDirectHoverActive === false && pw.screenEdgeHoverSessionActive === false,
                            "Case (n): Hover switching between Island modules must keep Screen Edge session isolated")
                        mouseMove(pw.contentItem, Math.round(pw.width * 0.5), Math.round(pw.height * 0.5))
                    } finally {
                        Config.setNestedValue("performance.reduceAnimations", true)
                        realBar.draftPlacements = origDraft
                        pw.closePopup()
                        wait(80)
                    }
                }

                console.info("UNIFIED_EDGE_HOVER_RUNTIME_PASS", "checks=" + root.checks)
            } catch (err) {
                console.error("UNIFIED_EDGE_HOVER_RUNTIME_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 120
        running: true
        repeat: false
        onTriggered: tc.run()
    }
}
"""


def run_runtime_tests() -> None:
    qs = shutil.which("qs")
    if not qs:
        print("SKIP: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-unified-edge-hover-") as tmp:
        folder = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(QML_RUNTIME_HARNESS, encoding="utf-8")

        with private_wayland(folder, capture_focus=False) as env:
            if env is None:
                print("SKIP: private Wayland unavailable")
                return
            cfg = Path(env["XDG_CONFIG_HOME"]) / "alis"
            cfg.mkdir(parents=True, exist_ok=True)
            data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            data["panelFamily"] = "abyss"
            data["abyss"]["companion"]["enabled"] = False
            data["shellUpdates"]["enabled"] = False
            (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")

            res = run_qs(folder, env, timeout=40)
            out = (res.stdout or "") + "\n" + (res.stderr or "")
            if (
                res.returncode != 0
                or "UNIFIED_EDGE_HOVER_RUNTIME_PASS" not in out
                or re.search(
                    r"UNIFIED_EDGE_HOVER_RUNTIME_FAIL|ReferenceError:|TypeError:|Binding loop|Unable to assign|is not a type",
                    out,
                )
            ):
                print(out)
                sys.exit(1)
            for line in out.splitlines():
                if "UNIFIED_EDGE_HOVER_RUNTIME_PASS" in line:
                    print(line.strip())


if __name__ == "__main__":
    check_source_contracts()
    run_runtime_tests()
