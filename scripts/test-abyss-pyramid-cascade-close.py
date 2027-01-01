#!/usr/bin/env python3
"""Silent regression test for ordered Abyss Pyramid cascade close across all Screen Edges."""
from __future__ import annotations

import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]

QML_HARNESS = r'''//@ pragma ShellId alis-pyramid-cascade-close-test
pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.abyss
import qs.modules.abyss.looks

ShellRoot {
    id: root
    property int checks: 0

    function check(cond, msg) {
        root.checks++
        if (!cond) throw new Error(msg)
    }

    function near(a, b, eps = 1.5) {
        return Math.abs(Number(a) - Number(b)) <= eps
    }

    function edgeBoundary(edge, rec) {
        const s = rec.surface
        if (edge === "top") return s.y + s.height
        if (edge === "bottom") return s.y
        if (edge === "left") return s.x + s.width
        return s.x
    }

    function originBoundary(edge, rec) {
        const c = rec.content
        return (edge === "top" || edge === "bottom") ? c.y : c.x
    }

    AbyssSurfaceController {
        id: ctrl
        outputName: "TEST-CASCADE"
        outputWidth: 1920
        outputHeight: 1080
        edgeInsets: ({ left: 16, top: 16, right: 16, bottom: 16 })
        fifoCloseStepMs: 30
        fifoWaitCapMs: 850
    }

    // Case 1 & 2: 3-tier Pyramid stack (Large -> Medium -> Small) parameterized by edge
    property string testEdge: "top"
    property bool useLiveHosts: true

    Item { id: dummyLarge; implicitWidth: 100; implicitHeight: 100 }
    Item { id: dummyMedium; implicitWidth: 100; implicitHeight: 100 }
    Item { id: dummySmall; implicitWidth: 100; implicitHeight: 100 }

    AbyssBodyHost {
        id: hostLarge
        width: 1920; height: 1080
        controller: ctrl
        outputName: "TEST-CASCADE"
        identity: "styledPopup0"
        stackPolicy: "pyramid"
        edge: root.testEdge
        edgeInsets: ctrl.edgeInsets
        along: 600; span: 560; depth: 220; padding: 14
        placementCanResize: false
        placementCanShiftLaterally: false
        stableContentSize: true
        animatePresentation: false
        animatePlacementChanges: false
        embeddedItem: dummyLarge
        property bool simOpen: false
        property bool simSemantic: false
        property real simProgress: 1
        open: root.useLiveHosts && simOpen
        semanticOpenOverride: simSemantic
        externalProgress: simProgress
    }

    AbyssBodyHost {
        id: hostMedium
        width: 1920; height: 1080
        controller: ctrl
        outputName: "TEST-CASCADE"
        identity: "styledPopup1"
        stackPolicy: "pyramid"
        edge: root.testEdge
        edgeInsets: ctrl.edgeInsets
        along: 690; span: 380; depth: 160; padding: 14
        placementCanResize: false
        placementCanShiftLaterally: false
        stableContentSize: true
        animatePresentation: false
        animatePlacementChanges: false
        embeddedItem: dummyMedium
        property bool simOpen: false
        property bool simSemantic: false
        property real simProgress: 1
        open: root.useLiveHosts && simOpen
        semanticOpenOverride: simSemantic
        externalProgress: simProgress
    }

    // Note: declared AFTER hostMedium and using identity "osd" or "styledPopup2"
    AbyssBodyHost {
        id: hostSmall
        width: 1920; height: 1080
        controller: ctrl
        outputName: "TEST-CASCADE"
        identity: "styledPopup2"
        stackPolicy: "pyramid"
        edge: root.testEdge
        edgeInsets: ctrl.edgeInsets
        along: 770; span: 220; depth: 110; padding: 14
        placementCanResize: false
        placementCanShiftLaterally: false
        stableContentSize: true
        animatePresentation: false
        animatePlacementChanges: false
        embeddedItem: dummySmall
        property bool simOpen: false
        property bool simSemantic: false
        property real simProgress: 1
        open: root.useLiveHosts && simOpen
        semanticOpenOverride: simSemantic
        externalProgress: simProgress
    }

    // Universal Screen-Edge hosts for pyramidAnchor & Dock+OSD / non-pyramid inward collapse tests
    Item { id: dummyAnchorItem; implicitWidth: 100; implicitHeight: 100 }
    AbyssBodyHost { id: probeDock; width: 1920; height: 1080; controller: ctrl; outputName: "TEST-CASCADE"; identity: "dock"; edge: "bottom"; edgeInsets: ctrl.edgeInsets; along: 700; span: 520; depth: 96; padding: 12; placementPriority: 2; placementCanShiftLaterally: false; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false; embeddedItem: dummyAnchorItem }
    AbyssBodyHost { id: probeDashboard; width: 1920; height: 1080; controller: ctrl; outputName: "TEST-CASCADE"; identity: "dashboard"; edge: "bottom"; edgeInsets: ctrl.edgeInsets; along: 500; span: 600; depth: 300; embeddedItem: dummyAnchorItem }
    AbyssBodyHost { id: probeClipboard; width: 1920; height: 1080; controller: ctrl; outputName: "TEST-CASCADE"; identity: "clipboard"; edge: "bottom"; edgeInsets: ctrl.edgeInsets; along: 500; span: 400; depth: 200; embeddedItem: dummyAnchorItem }
    AbyssBodyHost { id: probeLeftPanel; width: 1920; height: 1080; controller: ctrl; outputName: "TEST-CASCADE"; identity: "leftPanel"; edge: "left"; edgeInsets: ctrl.edgeInsets; along: 200; span: 400; depth: 300; embeddedItem: dummyAnchorItem }
    AbyssBodyHost { id: probeRightPanel; width: 1920; height: 1080; controller: ctrl; outputName: "TEST-CASCADE"; identity: "rightPanel"; edge: "right"; edgeInsets: ctrl.edgeInsets; along: 200; span: 400; depth: 300; embeddedItem: dummyAnchorItem }
    AbyssBodyHost { id: probeToast; width: 1920; height: 1080; controller: ctrl; outputName: "TEST-CASCADE"; identity: "toast"; stackPolicy: "pyramid"; edge: "top"; edgeInsets: ctrl.edgeInsets; along: 1500; span: 200; depth: 70; embeddedItem: dummyAnchorItem }
    AbyssBodyHost { id: probeEditor; width: 1920; height: 1080; controller: ctrl; outputName: "TEST-CASCADE"; identity: "edgeEditor"; edge: "top"; edgeInsets: ctrl.edgeInsets; along: 100; span: 200; depth: 70; embeddedItem: dummyAnchorItem }
    AbyssBodyHost { id: probePreview; width: 1920; height: 1080; controller: ctrl; outputName: "TEST-CASCADE"; identity: "editorPreview"; edge: "top"; edgeInsets: ctrl.edgeInsets; along: 100; span: 200; depth: 70; embeddedItem: dummyAnchorItem }
    AbyssBodyHost { id: probeWidgetEd; width: 1920; height: 1080; controller: ctrl; outputName: "TEST-CASCADE"; identity: "widgetEditor"; edge: "bottom"; edgeInsets: ctrl.edgeInsets; along: 100; span: 200; depth: 70; embeddedItem: dummyAnchorItem }

    AbyssBodyHost {
        id: probeOsd
        width: 1920; height: 1080
        controller: ctrl
        outputName: "TEST-CASCADE"
        identity: "osd"
        stackPolicy: "pyramid"
        edge: "top"
        edgeInsets: ctrl.edgeInsets
        along: 780; span: 200; depth: 80; padding: 12
        placementCanResize: false
        stableContentSize: true
        animatePresentation: false
        animatePlacementChanges: false
        embeddedItem: dummyAnchorItem
        property bool simOpen: false
        property bool simSemantic: false
        property real simProgress: 1
        open: simOpen
        semanticOpenOverride: simSemantic
        externalProgress: simProgress
    }

    AbyssBodyHost {
        id: probeCustomInward
        width: 1920; height: 1080
        controller: ctrl
        outputName: "TEST-CASCADE"
        identity: "customModule"
        edge: "bottom"
        edgeInsets: ctrl.edgeInsets
        along: 800; span: 240; depth: 120; padding: 12
        placementPriority: -2
        placementCanResize: false
        stableContentSize: true
        animatePresentation: false
        animatePlacementChanges: false
        embeddedItem: dummyAnchorItem
        property bool simOpen: false
        property bool simSemantic: false
        property real simProgress: 1
        open: simOpen
        semanticOpenOverride: simSemantic
        externalProgress: simProgress
    }

    // Case 6 & 7 dedicated controller (clean isolated geometry for multi-column & FIFO tests)
    AbyssSurfaceController {
        id: isoCtrl
        outputName: "TEST-ISO"
        outputWidth: 1920
        outputHeight: 1080
        edgeInsets: ({ left: 16, top: 16, right: 16, bottom: 16 })
        fifoCloseStepMs: 30
        fifoWaitCapMs: 850
    }

    Item { id: dummyIso; implicitWidth: 100; implicitHeight: 100 }
    AbyssBodyHost { id: colABase; width: 1920; height: 1080; controller: isoCtrl; outputName: "TEST-ISO"; identity: "styledPopup0"; stackPolicy: "pyramid"; edge: "top"; edgeInsets: isoCtrl.edgeInsets; along: 100; span: 280; depth: 100; padding: 12; placementCanResize: false; placementCanShiftLaterally: false; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false; embeddedItem: dummyIso }
    AbyssBodyHost { id: colATier1; width: 1920; height: 1080; controller: isoCtrl; outputName: "TEST-ISO"; identity: "styledPopup1"; stackPolicy: "pyramid"; edge: "top"; edgeInsets: isoCtrl.edgeInsets; along: 120; span: 220; depth: 80; padding: 12; placementCanResize: false; placementCanShiftLaterally: false; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false; embeddedItem: dummyIso }
    AbyssBodyHost { id: colBBase; width: 1920; height: 1080; controller: isoCtrl; outputName: "TEST-ISO"; identity: "styledPopup2"; stackPolicy: "pyramid"; edge: "top"; edgeInsets: isoCtrl.edgeInsets; along: 460; span: 280; depth: 300; padding: 12; placementCanResize: false; placementCanShiftLaterally: false; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false; embeddedItem: dummyIso }
    AbyssBodyHost { id: colBTarget; width: 1920; height: 1080; controller: isoCtrl; outputName: "TEST-ISO"; identity: "styledPopup3"; stackPolicy: "pyramid"; edge: "top"; edgeInsets: isoCtrl.edgeInsets; along: 510; span: 180; depth: 90; padding: 12; placementCanResize: false; placementCanShiftLaterally: false; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false; embeddedItem: dummyIso }

    // Non-stacked side-by-side + cross-edge hosts for Case 7 (FIFO preservation)
    AbyssBodyHost { id: fifoTopLeft; width: 1920; height: 1080; controller: isoCtrl; outputName: "TEST-ISO"; identity: "styledPopup4"; stackPolicy: "pyramid"; edge: "top"; edgeInsets: isoCtrl.edgeInsets; along: 100; span: 220; depth: 120; padding: 12; placementCanResize: false; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false; embeddedItem: dummyIso }
    AbyssBodyHost { id: fifoTopRight; width: 1920; height: 1080; controller: isoCtrl; outputName: "TEST-ISO"; identity: "styledPopup5"; stackPolicy: "pyramid"; edge: "top"; edgeInsets: isoCtrl.edgeInsets; along: 900; span: 220; depth: 120; padding: 12; placementCanResize: false; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false; embeddedItem: dummyIso }
    AbyssBodyHost { id: fifoLeftSide; width: 1920; height: 1080; controller: isoCtrl; outputName: "TEST-ISO"; identity: "leftPanel"; edge: "left"; edgeInsets: isoCtrl.edgeInsets; along: 300; span: 300; depth: 260; padding: 16; placementCanResize: false; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false; embeddedItem: dummyIso }

    // Case 8 dedicated controller mirroring Overview + Left/Right Sidebars + NotificationCenter
    Item {
        id: tearScene
        width: 1920; height: 1200
        AbyssSurfaceController {
            id: tearCtrl
            outputName: "TEST-TEAR"
            outputWidth: 1920
            outputHeight: 1200
            edgeInsets: ({ left: 10, top: 46, right: 10, bottom: 10 })
            fifoCloseStepMs: 30
            fifoWaitCapMs: 850
        }
        readonly property bool overviewPopupOpen: tearOverview.open
        readonly property int earliestSidebarOrder: {
            const l = tearLeftPanel.open && tearLeftPanel.activationOrder > 0 ? tearLeftPanel.activationOrder : 0
            const r = tearRightPanel.open && tearRightPanel.activationOrder > 0 ? tearRightPanel.activationOrder : 0
            if (l > 0 && r > 0) return Math.min(l, r)
            return l > 0 ? l : r
        }
        readonly property int earliestOverviewOrder: tearOverview.open && tearOverview.activationOrder > 0 ? tearOverview.activationOrder : 0
        function liveOverviewPopupOpen() { return tearOverview.open }
        function liveEarliestSidebarOrder() {
            const l = tearLeftPanel.open && tearLeftPanel.activationOrder > 0 ? tearLeftPanel.activationOrder : 0
            const r = tearRightPanel.open && tearRightPanel.activationOrder > 0 ? tearRightPanel.activationOrder : 0
            if (l > 0 && r > 0) return Math.min(l, r)
            return l > 0 ? l : r
        }
        function liveEarliestOverviewOrder() {
            return tearOverview.open && tearOverview.activationOrder > 0 ? tearOverview.activationOrder : 0
        }
        function liveSidebarPlacementPriority(panel) {
            const ovOrder = tearScene.liveEarliestOverviewOrder()
            return tearScene.liveOverviewPopupOpen()
                && ((tearLeftPanel.open && tearRightPanel.open)
                    || (ovOrder > 0 && (panel.activationOrder <= 0 || ovOrder < panel.activationOrder)))
                ? 1 : 2
        }
        function liveOverviewPlacementPriority(orderValue) {
            const sbOrder = tearScene.liveEarliestSidebarOrder()
            return (tearLeftPanel.open && tearRightPanel.open)
                || !(sbOrder > 0 && (orderValue <= 0 || sbOrder < orderValue))
                ? 2 : 1
        }
        Item { id: tearDummyOv; implicitWidth: 1722; implicitHeight: 212 }
        Item { id: tearDummyLeft; implicitWidth: 432; implicitHeight: 672 }
        Item { id: tearDummyNotif; implicitWidth: 392; implicitHeight: 532 }
        Item { id: tearDummyRight; implicitWidth: 432; implicitHeight: 672 }
        property var notifPlacementTrace: []
        property var notifEffTrace: []
        property var rightPlacementTrace: []
        property bool traceActive: false

        AbyssBodyHost {
            id: tearLeftPanel
            width: 1920; height: 1200; controller: tearCtrl; outputName: "TEST-TEAR"; identity: "leftPanel"
            edge: "left"; edgeInsets: tearCtrl.edgeInsets; along: 250; span: 700; depth: 460; padding: 14
            minimumSpan: 320; minimumDepth: 320; placementCanShiftLaterally: false; placementCanShiftPerpendicular: true
            vacancyRole: "featureSidebar"; embeddedItem: tearDummyLeft; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false
            placementPriority: tearScene.overviewPopupOpen
                && ((tearLeftPanel.open && tearRightPanel.open)
                    || (tearScene.earliestOverviewOrder > 0
                        && (tearLeftPanel.activationOrder <= 0 || tearScene.earliestOverviewOrder < tearLeftPanel.activationOrder)))
                ? 1 : 2
            placementPriorityResolver: () => tearScene.liveSidebarPlacementPriority(tearLeftPanel)
        }
        AbyssBodyHost {
            id: tearRightPanel
            width: 1920; height: 1200; controller: tearCtrl; outputName: "TEST-TEAR"; identity: "rightPanel"
            edge: "right"; edgeInsets: tearCtrl.edgeInsets; along: 250; span: 700; depth: 460; padding: 14
            minimumSpan: 420; minimumDepth: 360; placementCanShiftLaterally: false; placementCanShiftPerpendicular: true
            vacancyRole: "systemSidebar"; embeddedItem: tearDummyRight; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false
            property string simIntent: "hover"
            placementIntent: simIntent
            placementPriority: tearScene.overviewPopupOpen
                && ((tearLeftPanel.open && tearRightPanel.open)
                    || (tearScene.earliestOverviewOrder > 0
                        && (tearRightPanel.activationOrder <= 0 || tearScene.earliestOverviewOrder < tearRightPanel.activationOrder)))
                ? 1 : 2
            placementPriorityResolver: () => tearScene.liveSidebarPlacementPriority(tearRightPanel)
            onPlacementChanged: {
                if (tearScene.traceActive && placement)
                    tearScene.rightPlacementTrace.push({ inward: Number(placement.inward ?? 0), along: Number(placement.along ?? 0) })
            }
        }
        AbyssBodyHost {
            id: tearOverview
            width: 1920; height: 1200; controller: tearCtrl; outputName: "TEST-TEAR"; identity: "styledPopup0"
            stackPolicy: "pyramid"; edge: "top"; edgeInsets: tearCtrl.edgeInsets; along: 85; span: 1750; depth: 240; padding: 14
            minimumSpan: 420; minimumDepth: 140; preserveAspect: true
            vacancyExpandHorizontal: true; vacancyExpandVertical: false
            embeddedItem: tearDummyOv; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false
            property bool simOpen: false; property bool simSem: false; property real simProg: 1
            open: simOpen; semanticOpenOverride: simSem; externalProgress: simProg
            placementPriority: (tearLeftPanel.open && tearRightPanel.open)
                || !(tearScene.earliestSidebarOrder > 0
                    && (tearOverview.activationOrder <= 0 || tearScene.earliestSidebarOrder < tearOverview.activationOrder))
                ? 2 : 1
            placementPriorityResolver: () => tearScene.liveOverviewPlacementPriority(tearOverview.activationOrder)
        }
        AbyssBodyHost {
            id: tearNotif
            width: 1920; height: 1200; controller: tearCtrl; outputName: "TEST-TEAR"; identity: "styledPopup1"
            stackPolicy: "pyramid"; edge: "right"; edgeInsets: tearCtrl.edgeInsets; along: 915; span: 560; depth: 420; padding: 14
            minimumSpan: 240; minimumDepth: 180; placementCanShiftLaterally: false; maxLateralShift: 0
            vacancyRole: "notificationCenter"; vacancyExpandHorizontal: true; vacancyExpandVertical: true
            embeddedItem: tearDummyNotif; stableContentSize: true; animatePresentation: false; animatePlacementChanges: false
            property bool simOpen: false; property bool simSem: false; property real simProg: 1
            open: simOpen; semanticOpenOverride: simSem; externalProgress: simProg
            placementPriority: tearRightPanel.placementPriority
            placementPriorityResolver: () => tearScene.liveSidebarPlacementPriority(tearRightPanel)
            onPlacementChanged: {
                if (tearScene.traceActive && placement)
                    tearScene.notifPlacementTrace.push({ inward: Number(placement.inward ?? 0), along: Number(placement.along ?? 0) })
            }
            onEffectivePlacementChanged: {
                if (tearScene.traceActive && effectivePlacement)
                    tearScene.notifEffTrace.push({ inward: Number(effectivePlacement.inward ?? 0), along: Number(effectivePlacement.along ?? 0) })
            }
        }
        function resetTear() {
            traceActive = false
            notifPlacementTrace = []
            notifEffTrace = []
            rightPlacementTrace = []
            tearCtrl._fifoStaggerTimer.stop(); tearCtrl._fifoWaitTimer.stop(); tearCtrl._fifoBatchTimer.stop()
            tearCtrl._fifoHoverSeq = 0; tearCtrl._fifoHoverState = ({}); tearCtrl._fifoLastClosedId = ""; tearCtrl._fifoLastCloseStartedMs = 0
            tearCtrl._externalClosingStartedMs = ({})
            tearOverview.simOpen = false; tearOverview.simSem = false; tearOverview.simProg = 1
            tearNotif.simOpen = false; tearNotif.simSem = false; tearNotif.simProg = 1
            tearLeftPanel.open = false
            tearRightPanel.open = false; tearRightPanel.simIntent = "hover"
        }
        function clearTearOwners() {
            tearOverview.resetPresentationOwner()
            tearNotif.resetPresentationOwner()
            tearLeftPanel.resetPresentationOwner()
            tearRightPanel.resetPresentationOwner()
        }
    }

    // Case 9: Generic Popup (AbyssGenericPopupPresenter) transient close ordering + FIFO hover regression guard
    FloatingWindow {
        id: genBugWindow
        visible: true
        implicitWidth: 1920; implicitHeight: 1080
        color: "#11161c"
        Item {
            id: genBugScene
            anchors.fill: parent
        AbyssSurfaceController {
            id: genBugCtrl
            outputName: "TEST-GENBUG"
            outputWidth: 1920
            outputHeight: 1080
            edgeInsets: ({ left: 16, top: 16, right: 16, bottom: 16 })
            fifoCloseStepMs: 30
            fifoWaitCapMs: 850
        }
        property string wifiKind: ""
        property bool wifiTransient: true
        property bool traceActive: false
        property var trayEffTrace: []
        property var batteryPlacementTrace: []
        property var batteryEffTrace: []

        Item { id: bugDummyTray; implicitWidth: 412; implicitHeight: 242 }
        Item { id: bugDummyBattery; implicitWidth: 332; implicitHeight: 282 }

        AbyssBodyHost {
            id: bugTray
            width: 1920; height: 1080; controller: genBugCtrl; outputName: "TEST-GENBUG"; identity: "styledPopup1"
            stackPolicy: "pyramid"; edge: "top"; edgeInsets: genBugCtrl.edgeInsets
            along: 1380; span: 440; depth: 270; padding: 14
            placementCanResize: false; placementCanShiftLaterally: false; stableContentSize: true
            animatePresentation: false; animatePlacementChanges: true
            embeddedItem: bugDummyTray
            onEffectivePlacementChanged: {
                if (genBugScene.traceActive && effectivePlacement)
                    genBugScene.trayEffTrace.push({ inward: Number(effectivePlacement.inward ?? 0), along: Number(effectivePlacement.along ?? 0) })
            }
        }

        AbyssBodyHost {
            id: bugBattery
            width: 1920; height: 1080; controller: genBugCtrl; outputName: "TEST-GENBUG"; identity: "styledPopup0"
            stackPolicy: "pyramid"; edge: "top"; edgeInsets: genBugCtrl.edgeInsets
            along: 1450; span: 360; depth: 310; padding: 14
            placementCanResize: false; placementCanShiftLaterally: false; stableContentSize: true
            animatePresentation: false; animatePlacementChanges: true
            embeddedItem: bugDummyBattery
            onPlacementChanged: {
                if (genBugScene.traceActive && placement)
                    genBugScene.batteryPlacementTrace.push({ inward: Number(placement.inward ?? 0), along: Number(placement.along ?? 0) })
            }
            onEffectivePlacementChanged: {
                if (genBugScene.traceActive && effectivePlacement)
                    genBugScene.batteryEffTrace.push({ inward: Number(effectivePlacement.inward ?? 0), along: Number(effectivePlacement.along ?? 0) })
            }
        }

        AbyssGenericPopupPresenter {
            id: bugWifi
            anchors.fill: parent
            controller: genBugCtrl
            outputName: "TEST-GENBUG"
            outputWidth: 1920
            outputHeight: 1080
            presentationInsets: genBugCtrl.edgeInsets
            requestedKind: genBugScene.wifiKind
            transientOpen: genBugScene.wifiTransient
            requestedOpen: genBugScene.wifiKind.length > 0
            requestedFallbackEdge: "top"
            requestedAlongCenter: 1620
            onCloseRequested: kind => {
                if (genBugScene.wifiKind === kind) {
                    genBugScene.wifiKind = ""
                    genBugScene.wifiTransient = true
                }
            }
        }

        function resetGenBug() {
            traceActive = false
            trayEffTrace = []
            batteryPlacementTrace = []
            batteryEffTrace = []
            genBugCtrl._fifoStaggerTimer.stop()
            genBugCtrl._fifoWaitTimer.stop()
            genBugCtrl._fifoBatchTimer.stop()
            genBugCtrl._fifoHoverSeq = 0
            genBugCtrl._fifoHoverState = ({})
            genBugCtrl._fifoLastClosedId = ""
            genBugCtrl._fifoLastCloseStartedMs = 0
            genBugCtrl._externalClosingStartedMs = ({})
            wifiKind = ""
            wifiTransient = true
            bugTray.open = false
            bugBattery.open = false
        }
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function resetCascadeCtrl() {
            ctrl._fifoStaggerTimer.stop()
            ctrl._fifoWaitTimer.stop()
            ctrl._fifoBatchTimer.stop()
            ctrl._fifoHoverSeq = 0
            ctrl._fifoHoverState = ({})
            ctrl._fifoLastClosedId = ""
            ctrl._fifoLastCloseStartedMs = 0
            ctrl._externalClosingStartedMs = ({})
            hostLarge.simOpen = false; hostLarge.simSemantic = false; hostLarge.simProgress = 1
            hostMedium.simOpen = false; hostMedium.simSemantic = false; hostMedium.simProgress = 1
            hostSmall.simOpen = false; hostSmall.simSemantic = false; hostSmall.simProgress = 1
            probeDock.open = false; probeOsd.simOpen = false; probeOsd.simSemantic = false; probeOsd.simProgress = 1
            probeCustomInward.simOpen = false; probeCustomInward.simSemantic = false; probeCustomInward.simProgress = 1
            wait(20)
            hostLarge.resetPresentationOwner()
            hostMedium.resetPresentationOwner()
            hostSmall.resetPresentationOwner()
            probeOsd.resetPresentationOwner()
            probeCustomInward.resetPresentationOwner()
        }

        function run() {
            try {
                // ── Case 1 & 2: 3-tier Pyramid hover cascade across all 4 edges + z-order ──
                const edges = ["top", "bottom", "left", "right"]
                for (const e of edges) {
                    resetCascadeCtrl()
                    root.useLiveHosts = true
                    root.testEdge = e
                    wait(20)

                    // Open Large (1st), Medium (2nd), Small (3rd)
                    hostLarge.simSemantic = true; hostLarge.simOpen = true; hostLarge.simProgress = 1
                    ctrl.noteHoverSurfaceActive("styledPopup0", true)
                    wait(20)
                    hostMedium.simSemantic = true; hostMedium.simOpen = true; hostMedium.simProgress = 1
                    ctrl.noteHoverSurfaceActive("styledPopup1", true)
                    wait(20)
                    hostSmall.simSemantic = true; hostSmall.simOpen = true; hostSmall.simProgress = 1
                    ctrl.noteHoverSurfaceActive("styledPopup2", true)
                    wait(30)

                    root.check(hostLarge.placement.inward === 0,
                        e + ": Large must stay at base inward=0, got " + hostLarge.placement?.inward)
                    root.check(hostMedium.placement.inward > 0,
                        e + ": Medium must stack inward above Large")
                    root.check(hostSmall.placement.inward > hostMedium.placement.inward,
                        e + ": Small must stack deeper than Medium")
                    root.check(hostLarge.z > hostMedium.z && hostMedium.z > hostSmall.z && hostSmall.z > -1,
                        e + ": Monotonic z order failed: L=" + hostLarge.z + " M=" + hostMedium.z + " S=" + hostSmall.z)

                    // Leave all 3, and request close in WORST ORDER: Large FIRST, then Medium, then Small!
                    let closed = []
                    ctrl.noteHoverSurfaceLeave("styledPopup0", true)
                    ctrl.noteHoverSurfaceLeave("styledPopup1", true)
                    ctrl.noteHoverSurfaceLeave("styledPopup2", true)

                    ctrl.requestHoverSurfaceClose("styledPopup0", () => {
                        closed.push("large")
                        hostLarge.simSemantic = false
                        hostLarge.simProgress = 0.5
                    })
                    ctrl.requestHoverSurfaceClose("styledPopup1", () => {
                        closed.push("medium")
                        hostMedium.simSemantic = false
                        hostMedium.simProgress = 0.5
                    })
                    ctrl.requestHoverSurfaceClose("styledPopup2", () => {
                        closed.push("small")
                        hostSmall.simSemantic = false
                        hostSmall.simProgress = 0.4
                    })

                    tryVerify(() => closed.length >= 1, 600)
                    root.check(closed.length === 1 && closed[0] === "small",
                        e + ": Smallest/deepest tier MUST close first even when Large requested close first, got " + JSON.stringify(closed))
                    root.check(hostSmall.pyramidClosing === true,
                        e + ": Small must enter pyramidClosing")
                    root.check(root.near(root.originBoundary(e, hostSmall.pyramidOriginRecord), root.edgeBoundary(e, hostMedium.record)),
                        e + ": Small must collapse into Medium's boundary (" + root.originBoundary(e, hostSmall.pyramidOriginRecord) + " vs " + root.edgeBoundary(e, hostMedium.record) + ")")

                    // While Small has progress = 0.4 (> 0.015), Medium & Large stay waiting and frozen
                    wait(80)
                    root.check(closed.length === 1,
                        e + ": Medium & Large must wait while Small is mid-retract (got " + JSON.stringify(closed) + ")")
                    root.check(hostMedium.placementFrozenForExit === true && hostLarge.placementFrozenForExit === true,
                        e + ": Lower tiers waiting to close must hold placementFrozenForExit")

                    // Finish Small -> Medium immediately starts closing into Large
                    hostSmall.simProgress = 0.01
                    hostSmall.simOpen = false
                    tryVerify(() => closed.length >= 2, 600)
                    root.check(closed.length === 2 && closed[1] === "medium",
                        e + ": Medium must close strictly second, got " + JSON.stringify(closed))
                    root.check(root.near(root.originBoundary(e, hostMedium.pyramidOriginRecord), root.edgeBoundary(e, hostLarge.record)),
                        e + ": Medium must collapse into Large's boundary (" + root.originBoundary(e, hostMedium.pyramidOriginRecord) + " vs " + root.edgeBoundary(e, hostLarge.record) + ")")

                    // While Medium has progress = 0.5, Large waits
                    wait(80)
                    root.check(closed.length === 2,
                        e + ": Large must wait while Medium is mid-retract")

                    // Finish Medium -> Large immediately starts closing into Screen Edge
                    hostMedium.simProgress = 0.01
                    hostMedium.simOpen = false
                    tryVerify(() => closed.length === 3, 600)
                    root.check(JSON.stringify(closed) === JSON.stringify(["small", "medium", "large"]),
                        e + ": Strict cascade close order violated: " + JSON.stringify(closed))
                    const largeOrigDepth = hostLarge.pyramidOriginRecord?.depth ?? -1
                    root.check(root.near(largeOrigDepth, 0),
                        e + ": Base tier Large must collapse to depth=0 at Screen Edge, got " + largeOrigDepth)

                    hostLarge.simProgress = 0.0
                    hostLarge.simOpen = false
                    wait(20)
                }

                // ── Case 3: Universal pyramidAnchor & Dock+OSD / custom-module inward collapse ──
                for (const h of [probeDock, probeDashboard, probeClipboard, probeLeftPanel, probeRightPanel, probeToast]) {
                    root.check(h.pyramidAnchor === true, h.identity + " must have pyramidAnchor === true")
                }
                for (const h of [probeEditor, probePreview, probeWidgetEd]) {
                    root.check(h.pyramidAnchor === false, h.identity + " editor host must keep pyramidAnchor === false")
                }

                resetCascadeCtrl()
                root.useLiveHosts = false
                probeDock.open = true
                wait(20)
                probeCustomInward.simSemantic = true
                probeCustomInward.simOpen = true
                probeCustomInward.simProgress = 1
                wait(30)
                root.check(probeDock.placement.inward === 0 && probeCustomInward.placement.inward > 0,
                    "customModule must stack inward behind Dock on bottom edge")
                root.check(probeCustomInward.pyramidMotionEnabled === true && probeDock.z > probeCustomInward.z,
                    "non-pyramid module stacked inward behind Dock must engage pyramidMotionEnabled and lower z")
                const dockTop = probeDock.record.surface.y
                probeCustomInward.simSemantic = false
                probeCustomInward.simProgress = 0.4
                wait(10)
                root.check(probeCustomInward.pyramidClosing === true && probeCustomInward.pyramidOriginRecord !== null,
                    "stacked customModule must enter pyramidClosing")
                root.check(root.near(probeCustomInward.pyramidOriginRecord.content.y, dockTop),
                    "customModule stacked behind Dock must collapse into Dock boundary (got y=" + probeCustomInward.pyramidOriginRecord.content.y + ", expected=" + dockTop + ")")

                // Also test OSD above Dock on bottom edge
                probeCustomInward.simOpen = false; probeCustomInward.simProgress = 1
                probeOsd.edge = "bottom"
                probeOsd.along = 860
                probeOsd.simSemantic = true; probeOsd.simOpen = true; probeOsd.simProgress = 1
                wait(30)
                root.check(probeOsd.placement.inward > 0, "OSD must stack inward above Dock")
                probeOsd.simSemantic = false; probeOsd.simProgress = 0.4
                wait(10)
                root.check(root.near(probeOsd.pyramidOriginRecord.content.y, dockTop),
                    "OSD above Dock must collapse into Dock boundary")
                probeOsd.simProgress = 0; probeOsd.simOpen = false; probeDock.open = false

                // ── Case 4: Non-FIFO OSD mid-retract blocks lower hover popup until OSD settles ──
                resetCascadeCtrl()
                root.useLiveHosts = true
                root.testEdge = "top"
                probeOsd.edge = "top"
                probeOsd.along = 780
                wait(20)

                hostLarge.simSemantic = true; hostLarge.simOpen = true; hostLarge.simProgress = 1
                ctrl.noteHoverSurfaceActive("styledPopup0", true)
                wait(20)
                probeOsd.simSemantic = true; probeOsd.simOpen = true; probeOsd.simProgress = 1
                wait(30)
                root.check(probeOsd.placement.inward > 0, "Case 4: OSD must stack above hovered base popup")

                // Non-FIFO OSD begins closing while holding at 0.5; base popup tries to close via hover
                probeOsd.simSemantic = false
                probeOsd.simProgress = 0.5
                wait(10)
                let osdPeerClosed = false
                ctrl.noteHoverSurfaceLeave("styledPopup0", true)
                ctrl.requestHoverSurfaceClose("styledPopup0", () => { osdPeerClosed = true })
                wait(90)
                root.check(osdPeerClosed === false,
                    "Case 4: Lower hover popup MUST wait while non-FIFO OSD above it is still closing")
                // OSD finishes closing -> settled callback releases lower hover popup cleanly
                probeOsd.simProgress = 0.01
                probeOsd.simOpen = false
                tryVerify(() => osdPeerClosed === true, 400)
                root.check(osdPeerClosed === true,
                    "Case 4: Lower hover popup must release immediately after OSD settles")

                // ── Case 5: Live lower-peer boundary tracking (liveOriginFor) + Reopening snapshot lock ──
                resetCascadeCtrl()
                root.useLiveHosts = true
                root.testEdge = "top"
                wait(20)
                hostLarge.simSemantic = true; hostLarge.simOpen = true; hostLarge.simProgress = 1
                wait(15)
                hostMedium.simSemantic = true; hostMedium.simOpen = true; hostMedium.simProgress = 1
                wait(15)
                hostSmall.simSemantic = true; hostSmall.simOpen = true; hostSmall.simProgress = 1
                wait(30)

                const medBottomFull = root.edgeBoundary("top", hostMedium.record)
                const largeBottomFull = root.edgeBoundary("top", hostLarge.record)
                hostSmall.simSemantic = false
                hostSmall.simProgress = 0.5
                wait(10)
                root.check(root.near(root.originBoundary("top", hostSmall._effectivePyramidOrigin), medBottomFull),
                    "Case 5: Initial Small origin matches full Medium boundary")

                // Now Medium moves/retracts halfway while Small is still closing
                hostMedium.simSemantic = false
                hostMedium.simProgress = 0.5
                wait(10)
                const medBottomHalf = root.edgeBoundary("top", hostMedium.record)
                root.check(medBottomHalf < medBottomFull - 20 && medBottomHalf > largeBottomFull + 20,
                    "Case 5: Medium moved inward while retracting")
                root.check(root.near(root.originBoundary("top", hostSmall._effectivePyramidOrigin), medBottomHalf),
                    "Case 5: Small _effectivePyramidOrigin must track live moving Medium boundary ("
                        + root.originBoundary("top", hostSmall._effectivePyramidOrigin) + " vs " + medBottomHalf + ")")

                // Now reopen Small mid-retract -> reopening keeps static pyramidOriginRecord (zero reversal jump)
                const staticSmallOrigin = root.originBoundary("top", hostSmall.pyramidOriginRecord)
                hostSmall.simSemantic = true
                wait(10)
                root.check(hostSmall.pyramidReopening === true, "Case 5: Small entered pyramidReopening")
                root.check(root.near(root.originBoundary("top", hostSmall._effectivePyramidOrigin), staticSmallOrigin),
                    "Case 5: Reopening must lock static pyramidOriginRecord instead of moving with Medium")

                hostSmall.simOpen = false; hostMedium.simOpen = false; hostLarge.simOpen = false
                resetCascadeCtrl()
                root.useLiveHosts = false

                // ── Case 6: Multi-column _lowerPeer & laterally-shifted _descriptor ──
                colABase.open = true; colATier1.open = true; colBBase.open = true; colBTarget.open = true
                wait(30)
                root.check(colBBase.placement.inward === 0 && colBTarget.placement.inward > 0,
                    "Case 6a setup: colBBase inward=" + colBBase.placement?.inward + " colBTarget inward=" + colBTarget.placement?.inward)
                const lowerTarget = isoCtrl.pyramidCoordinator._lowerPeer(
                    "styledPopup3", isoCtrl.participants["styledPopup3"]?.placementRequest,
                    colBTarget.placement)
                root.check(lowerTarget && lowerTarget.identity === "styledPopup2",
                    "Case 6a: Target directly under Column B must pick Column B (styledPopup2), got " + (lowerTarget ? lowerTarget.identity : "null"))
                colABase.open = false; colATier1.open = false; colBBase.open = false; colBTarget.open = false
                wait(20)

                // Laterally-shifted descriptor test
                const shiftCoord = isoCtrl.pyramidCoordinator
                const baseReq = { stackProximity: 24, record: { edge: "top", along: 100, span: 280, content: { x: 112, y: 28, width: 256, height: 140 } } }
                const shiftedPlacement = { inward: 0, along: 500, span: 280, depth: 140, content: { x: 512, y: 28, width: 256, height: 140 } }
                const shiftedDesc = shiftCoord._descriptor(baseReq, shiftedPlacement)
                root.check(root.near(shiftedDesc.tangentStart, 512) && root.near(shiftedDesc.tangentEnd, 768),
                    "Case 6b: _descriptor must use shifted placement.content when provided")

                // ── Case 7: Non-stacked side-by-side + cross-edge pure FIFO order preserved ──
                isoCtrl._fifoStaggerTimer.stop(); isoCtrl._fifoWaitTimer.stop(); isoCtrl._fifoBatchTimer.stop()
                isoCtrl._fifoHoverSeq = 0; isoCtrl._fifoHoverState = ({}); isoCtrl._fifoLastClosedId = ""; isoCtrl._fifoLastCloseStartedMs = 0
                fifoTopLeft.open = true; fifoLeftSide.open = true; fifoTopRight.open = true
                wait(30)
                root.check(fifoTopLeft.placement.inward === 0 && fifoLeftSide.placement.inward === 0 && fifoTopRight.placement.inward === 0,
                    "Case 7: Non-stacked FIFO participants sit at inward=0")
                let fifoClosed = []
                isoCtrl.noteHoverSurfaceActive("styledPopup4", true)
                isoCtrl.noteHoverSurfaceActive("leftPanel", true)
                isoCtrl.noteHoverSurfaceActive("styledPopup5", true)
                isoCtrl.noteHoverSurfaceLeave("styledPopup4", true)
                isoCtrl.noteHoverSurfaceLeave("leftPanel", true)
                isoCtrl.noteHoverSurfaceLeave("styledPopup5", true)
                isoCtrl.requestHoverSurfaceClose("styledPopup5", () => { fifoClosed.push("topRight"); fifoTopRight.open = false; isoCtrl.clearHoverSurface("styledPopup5") })
                isoCtrl.requestHoverSurfaceClose("leftPanel", () => { fifoClosed.push("leftSide"); fifoLeftSide.open = false; isoCtrl.clearHoverSurface("leftPanel") })
                isoCtrl.requestHoverSurfaceClose("styledPopup4", () => { fifoClosed.push("topLeft"); fifoTopLeft.open = false; isoCtrl.clearHoverSurface("styledPopup4") })
                tryVerify(() => fifoClosed.length === 3, 1500)
                root.check(JSON.stringify(fifoClosed) === JSON.stringify(["topLeft", "leftSide", "topRight"]),
                    "Case 7: Non-stacked/cross-edge FIFO order violated: " + JSON.stringify(fifoClosed))

                // ── Case 8: Eliminated torn priority & freeze latching on Overview close + explicit yield ──
                // 8a: Overview -> Left -> Notifications -> Right open; pointer leaves all; Overview closes.
                // Notifications stacked inward behind Right Sidebar must NEVER steal inward=0 or pop above Right Sidebar.
                tearScene.resetTear(); wait(20); tearScene.clearTearOwners()
                tearOverview.simSem = true; tearOverview.simOpen = true; tearCtrl.noteHoverSurfaceActive("styledPopup0", true); wait(15)
                tearLeftPanel.open = true; tearCtrl.noteHoverSurfaceActive("leftPanel", true); wait(15)
                tearNotif.simSem = true; tearNotif.simOpen = true; tearCtrl.noteHoverSurfaceActive("styledPopup1", true); wait(15)
                tearRightPanel.open = true; tearCtrl.noteHoverSurfaceActive("rightPanel", true); wait(25)

                root.check(tearRightPanel.placement.inward === 0 && tearNotif.placement.inward > 300,
                    "Case 8a setup: Right must own inward=0 and Notifications inward>300 (R="
                        + tearRightPanel.placement?.inward + ", N=" + tearNotif.placement?.inward + ")")
                root.check(tearRightPanel.z > tearNotif.z,
                    "Case 8a setup: Outer Right Sidebar must render above inward Notifications")

                tearCtrl.noteHoverSurfaceLeave("styledPopup0", true)
                tearCtrl.noteHoverSurfaceLeave("leftPanel", true)
                tearCtrl.noteHoverSurfaceLeave("styledPopup1", true)
                tearCtrl.noteHoverSurfaceLeave("rightPanel", true)
                wait(20)
                root.check(tearNotif.placementFrozenForExit === true,
                    "Case 8a: Unhovered stacked-inward Notifications waiting for FIFO must hold placementFrozenForExit")

                tearScene.traceActive = true
                tearOverview.simSem = false; tearOverview.simProg = 0.5; wait(20)
                tearOverview.simProg = 0; tearOverview.simOpen = false; wait(25)
                tearScene.traceActive = false

                root.check(tearScene.notifPlacementTrace.every(e => e.inward > 300 && e.along > 500),
                    "Case 8a: Torn priority detected! Notifications placement transiently swapped: " + JSON.stringify(tearScene.notifPlacementTrace))
                root.check(tearScene.notifEffTrace.every(e => e.inward > 300 && e.along > 500),
                    "Case 8a: Notifications effectivePlacement drifted during Overview close: " + JSON.stringify(tearScene.notifEffTrace))
                root.check(tearNotif.placementFrozenForExit === true && tearNotif.effectivePlacement.inward > 300,
                    "Case 8a: Notifications must remain frozen inward behind Right Sidebar")
                root.check(tearRightPanel.z > tearNotif.z,
                    "Case 8a: Right Sidebar z must stay above Notifications after Overview closes (R.z="
                        + tearRightPanel.z + ", N.z=" + tearNotif.z + ")")

                const rightBoundaryX = tearRightPanel.record.surface.x
                tearNotif.simSem = false; tearNotif.simProg = 0.4; wait(15)
                root.check(tearNotif.pyramidClosing === true && tearRightPanel.z > tearNotif.z,
                    "Case 8a: Closing Notifications must stay behind Right Sidebar with lower z")
                root.check(root.near(tearNotif.pyramidOriginRecord.content.x, rightBoundaryX),
                    "Case 8a: Closing Notifications must collapse behind Right Sidebar left boundary (got x="
                        + tearNotif.pyramidOriginRecord?.content?.x + ", expected=" + rightBoundaryX + ")")
                tearNotif.simProg = 0; tearNotif.simOpen = false; wait(15)

                // 8b: Reverse open order while actively hovered — Notifications outer, Right inward — Overview closes with zero swap
                tearScene.resetTear(); wait(20); tearScene.clearTearOwners()
                tearOverview.simSem = true; tearOverview.simOpen = true; tearCtrl.noteHoverSurfaceActive("styledPopup0", true); wait(15)
                tearLeftPanel.open = true; tearCtrl.noteHoverSurfaceActive("leftPanel", true); wait(15)
                tearRightPanel.open = true; tearCtrl.noteHoverSurfaceActive("rightPanel", true); wait(15)
                tearNotif.simSem = true; tearNotif.simOpen = true; tearCtrl.noteHoverSurfaceActive("styledPopup1", true); wait(25)

                root.check(tearNotif.placement.inward === 0 && tearRightPanel.placement.inward > 300,
                    "Case 8b setup: Newer Notifications must own inward=0 and older Right inward>300")
                tearScene.traceActive = true
                tearOverview.simSem = false; tearOverview.simProg = 0; tearOverview.simOpen = false; wait(25)
                tearScene.traceActive = false
                root.check(tearScene.notifPlacementTrace.every(e => e.inward <= 0.5),
                    "Case 8b: Newer Notifications lost inward=0 during Overview close: " + JSON.stringify(tearScene.notifPlacementTrace))
                root.check(tearScene.rightPlacementTrace.every(e => e.inward > 300),
                    "Case 8b: Older Right jumped outward during Overview close: " + JSON.stringify(tearScene.rightPlacementTrace))

                // 8c: Frozen unhovered hover-only Notifications at inward=0 yields when explicit Right Sidebar opens
                tearScene.resetTear(); wait(20); tearScene.clearTearOwners()
                tearNotif.simSem = true; tearNotif.simOpen = true; tearCtrl.noteHoverSurfaceActive("styledPopup1", true); wait(20)
                root.check(tearNotif.placement.inward === 0, "Case 8c setup: Notifications alone owns inward=0")
                tearCtrl.noteHoverSurfaceLeave("styledPopup1", true); wait(20)
                root.check(tearNotif.placementFrozenForExit === true && tearNotif.effectivePlacement.inward === 0,
                    "Case 8c: Unhovered Notifications freezes at inward=0 while waiting close")
                tearRightPanel.simIntent = "explicit"
                tearRightPanel.open = true; wait(25)
                root.check(tearRightPanel.placement.inward === 0,
                    "Case 8c: Explicit Right Sidebar takes outer tier inward=0")
                root.check(tearNotif.effectivePlacement.inward > 300 && tearRightPanel.z > tearNotif.z,
                    "Case 8c: Frozen unhovered Notifications must yield deeper inward behind explicit Right Sidebar (N.inward="
                        + tearNotif.effectivePlacement?.inward + ", N.z=" + tearNotif.z + ", R.z=" + tearRightPanel.z + ")")
                tearScene.resetTear(); wait(20); tearScene.clearTearOwners()

                // ── Case 9: Generic Popup close must NEVER spike priority and teleport hover-frozen peer ──
                // 9a: 2-tier Battery (inward=0) + Wi-Fi (hover, stacked inward below Battery)
                GlobalStates.deferredPanelsReady = true
                genBugScene.resetGenBug(); wait(20)
                bugBattery.resetPresentationOwner(); bugTray.resetPresentationOwner()
                bugBattery.open = true
                genBugCtrl.noteHoverSurfaceActive("styledPopup0", true)
                wait(25)
                genBugScene.wifiTransient = true
                genBugScene.wifiKind = "wifi"
                tryVerify(() => bugWifi.open && bugWifi.presented && bugWifi.ready && bugWifi.progress > 0.99, 2500)
                genBugCtrl.noteHoverSurfaceActive("popup", true)
                wait(25)
                root.check(bugBattery.effectivePlacement.inward <= 0.5,
                    "Case 9a setup: Battery must own inward=0, got " + bugBattery.effectivePlacement?.inward)
                const wifiReq9a = genBugCtrl.participants["popup"]?.placementRequest
                root.check(wifiReq9a && wifiReq9a.priority === 0 && wifiReq9a.intent === "hover",
                    "Case 9a setup: Hover Wi-Fi must have priority=0/intent=hover, got " + JSON.stringify(wifiReq9a))
                root.check((bugWifi.record?.content?.y ?? 0) > (bugBattery.record?.content?.y ?? 0) + (bugBattery.record?.content?.height ?? 0) - 20
                        && Number(genBugCtrl.participants["popup"]?.visualPlacement?.inward ?? 0) > 200,
                    "Case 9a setup: Wi-Fi must stack below Battery (wifi=" + JSON.stringify(bugWifi.record?.content) + ", battery=" + JSON.stringify(bugBattery.record?.content) + ", wifiInw=" + genBugCtrl.participants["popup"]?.visualPlacement?.inward + ")")

                // Pointer leaves both -> Battery freezes at inward=0 while waiting for Wi-Fi
                genBugCtrl.noteHoverSurfaceLeave("styledPopup0", true)
                genBugCtrl.noteHoverSurfaceLeave("popup", true)
                wait(20)
                root.check(bugBattery.placementFrozenForExit === true && bugBattery.effectivePlacement.inward <= 0.5,
                    "Case 9a: Battery waiting on Wi-Fi must freeze at inward=0")

                // Trace during adversarial close (transientOpen = false BEFORE requestedKind = "")
                genBugScene.traceActive = true
                genBugScene.wifiTransient = false
                genBugScene.wifiKind = ""
                wait(40)
                genBugScene.traceActive = false
                root.check(genBugScene.batteryPlacementTrace.every(e => e.inward <= 0.5),
                    "Case 9a: Wi-Fi close spiked priority and displaced Battery placement! trace=" + JSON.stringify(genBugScene.batteryPlacementTrace))
                root.check(genBugScene.batteryEffTrace.every(e => e.inward <= 0.5),
                    "Case 9a: Battery teleported inward on Wi-Fi close! effTrace=" + JSON.stringify(genBugScene.batteryEffTrace))
                root.check(bugBattery.effectivePlacement.inward <= 0.5,
                    "Case 9a: Battery must remain at inward=0 while Wi-Fi retracts, got " + bugBattery.effectivePlacement?.inward)

                // 9b: 3-tier Tailscale (inward=0) + Battery (inward~270) + Wi-Fi (inward~580)
                genBugScene.resetGenBug(); wait(20)
                bugBattery.resetPresentationOwner(); bugTray.resetPresentationOwner()
                bugBattery.open = true; genBugCtrl.noteHoverSurfaceActive("styledPopup0", true); wait(20)
                genBugScene.wifiTransient = true; genBugScene.wifiKind = "wifi"
                tryVerify(() => bugWifi.open && bugWifi.presented && bugWifi.ready && bugWifi.progress > 0.99, 2500)
                genBugCtrl.noteHoverSurfaceActive("popup", true); wait(20)
                bugTray.open = true; genBugCtrl.noteHoverSurfaceActive("styledPopup1", true)
                tryVerify(() => bugTray.effectivePlacement && bugTray.effectivePlacement.inward <= 0.5 && bugBattery.effectivePlacement.inward > 200, 1500)
                const baseBattInward9b = Number(bugBattery.effectivePlacement.inward)
                genBugCtrl.noteHoverSurfaceLeave("styledPopup0", true)
                genBugCtrl.noteHoverSurfaceLeave("popup", true)
                genBugCtrl.noteHoverSurfaceLeave("styledPopup1", true)
                wait(20)
                root.check(bugBattery.placementFrozenForExit === true && bugTray.placementFrozenForExit === true,
                    "Case 9b: Lower tiers must be hover-frozen")
                genBugScene.traceActive = true
                genBugScene.wifiTransient = false
                genBugScene.wifiKind = ""
                wait(40)
                genBugScene.traceActive = false
                root.check(genBugScene.trayEffTrace.every(e => e.inward <= 0.5),
                    "Case 9b: Tray teleported during Wi-Fi close! " + JSON.stringify(genBugScene.trayEffTrace))
                root.check(genBugScene.batteryEffTrace.every(e => Math.abs(e.inward - baseBattInward9b) <= 1.0),
                    "Case 9b: Battery dropped/jumped from inward=" + baseBattInward9b + " during Wi-Fi close! " + JSON.stringify(genBugScene.batteryEffTrace))

                // 9c: Click-to-explicit promotion on an open hover generic popup still promotes cleanly
                genBugScene.resetGenBug(); wait(20)
                genBugScene.wifiTransient = true
                genBugScene.wifiKind = "wifi"
                tryVerify(() => bugWifi.open && bugWifi.presented && bugWifi.ready, 2500)
                root.check(genBugCtrl.participants["popup"]?.placementRequest?.priority === 0,
                    "Case 9c setup: Generic hover popup starts at priority=0")
                genBugScene.wifiTransient = false
                wait(30)
                root.check(genBugCtrl.participants["popup"]?.placementRequest?.priority === 1
                        && genBugCtrl.participants["popup"]?.placementRequest?.intent === "explicit",
                    "Case 9c: Clearing transientOpen while staying open must still promote to explicit/priority=1")
                genBugScene.resetGenBug(); wait(20)

                // ── Case 10: Unhovered newly-latched tip registration & closing FIFO entry ──
                genBugCtrl.noteHoverSurfaceLeave("ghost", true)
                root.check(genBugCtrl._fifoHoverState["ghost"] === undefined,
                    "Case 10a: Default createIfMissing=false must not create ghost FIFO entry")
                genBugCtrl.noteHoverSurfaceActive("styledPopup0", true)
                genBugCtrl.noteHoverSurfaceLeave("styledPopup0", true)
                // Simulate newly latched generic tip arriving unhovered before leave
                genBugCtrl.noteHoverSurfaceLeave("popup", true, true)
                root.check(genBugCtrl._fifoHoverState["popup"]?.hovered === false
                        && genBugCtrl._fifoHoverState["popup"]?.autoClosable === true,
                    "Case 10b: createIfMissing=true must register unhovered autoClosable tip in FIFO state")
                bugBattery.open = true
                genBugScene.wifiTransient = true
                genBugScene.wifiKind = "wifi"
                tryVerify(() => bugWifi.open && bugWifi.presented && bugWifi.ready, 2500)
                let order10 = []
                genBugCtrl.requestHoverSurfaceClose("styledPopup0", () => {
                    order10.push("base")
                    bugBattery.open = false
                    genBugCtrl.clearHoverSurface("styledPopup0")
                })
                wait(80)
                root.check(order10.length === 0,
                    "Case 10b: Base must wait for newly-latched unhovered tip registered via createIfMissing=true")
                genBugCtrl.requestHoverSurfaceClose("popup", () => {
                    order10.push("tip")
                    genBugScene.wifiKind = ""
                    genBugCtrl.clearHoverSurface("popup")
                })
                tryVerify(() => order10.length === 2, 1500)
                root.check(JSON.stringify(order10) === JSON.stringify(["tip", "base"]),
                    "Case 10b: Expected [tip, base], got " + JSON.stringify(order10))
                genBugScene.resetGenBug(); wait(20)

                console.info("PYRAMID_CASCADE_CLOSE_PASS", "checks=" + root.checks)
            } catch (err) {
                console.error("PYRAMID_CASCADE_CLOSE_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 80
        running: true
        repeat: false
        onTriggered: tc.run()
    }
}
'''


def test_source_contracts() -> None:
    perimeter = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    m_close = re.search(r"function closeGenericPopup\(.*?function closePopup\(", perimeter, re.S)
    assert m_close, "Missing closeGenericPopup in AbyssPerimeter.qml"
    close_body = m_close.group(0)
    idx_kind = close_body.find('GlobalStates.abyssPopupKind = ""')
    idx_trans = close_body.find("GlobalStates.abyssPopupTransient = false")
    assert 0 <= idx_kind < idx_trans, (
        "closeGenericPopup must clear GlobalStates.abyssPopupKind BEFORE GlobalStates.abyssPopupTransient"
    )
    assert '|| presentationKind === "tray"' in perimeter and '|| presentationKind === "battery"' in perimeter, (
        "styledPopupHost.singleExternalReveal must include tray and battery to prevent double-eased reveal gaps"
    )

    for rel in (
        "modules/abyss/content/AbyssDockAppMenuPopup.qml",
        "modules/abyss/content/AbyssDockContent.qml",
    ):
        txt = (ROOT / rel).read_text(encoding="utf-8")
        ik = txt.find('GlobalStates.abyssPopupKind = ""')
        it = txt.find("GlobalStates.abyssPopupTransient = false")
        assert 0 <= ik < it, f"{rel} must clear abyssPopupKind before abyssPopupTransient"

    presenter = (ROOT / "modules/abyss/AbyssGenericPopupPresenter.qml").read_text(encoding="utf-8")
    for token in (
        "property bool _latchedExplicitIntent: false",
        "onTransientOpenChanged:",
        "body.semanticOpen && (!root.transientOpen || body.contentFocused)",
        "placementIntent: _latchedExplicitIntent ? \"explicit\" : \"hover\"",
    ):
        assert token in presenter, f"AbyssGenericPopupPresenter missing {token}"

    pc = (ROOT / "modules/abyss/content/AbyssPopupContent.qml").read_text(encoding="utf-8")
    assert "!(entry && entry.closing)" in pc, "AbyssPopupContent must preserve FIFO closing state on disable"
    assert "ctrl.noteHoverSurfaceLeave(pid, true, true)" in pc, (
        "AbyssPopupContent must register newly-latched unhovered popups via createIfMissing=true"
    )

    ctrl = (ROOT / "modules/abyss/AbyssSurfaceController.qml").read_text(encoding="utf-8")
    assert "function noteHoverSurfaceLeave(surfaceId, autoClosable = true, createIfMissing = false): void" in ctrl

    host = (ROOT / "modules/abyss/AbyssBodyHost.qml").read_text(encoding="utf-8")
    assert host.count("&& !root._closingFreezeDesired") >= 4, (
        "AbyssBodyHost placement Behaviors must freeze only on _closingFreezeDesired"
    )
    print("PYRAMID_SOURCE_CONTRACTS_PASS")


def main() -> None:
    test_source_contracts()
    qs = shutil.which("qs")
    if not qs:
        print("SKIP: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-pyramid-cascade-close-") as tmp:
        root = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (root / entry).symlink_to(ROOT / entry)
        (root / "shell.qml").write_text(QML_HARNESS, encoding="utf-8")

        import json
        with private_wayland(root, capture_focus=False) as env:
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

            res = run_qs(root, env, timeout=40)
            out = (res.stdout or "") + "\n" + (res.stderr or "")
            if (
                res.returncode != 0
                or "PYRAMID_CASCADE_CLOSE_PASS" not in out
                or re.search(
                    r"PYRAMID_CASCADE_CLOSE_FAIL|ReferenceError:|TypeError:|Binding loop|Unable to assign|is not a type",
                    out,
                )
            ):
                print(out)
                sys.exit(1)
            for line in out.splitlines():
                if "PYRAMID_CASCADE_CLOSE_PASS" in line:
                    print(line.strip())


if __name__ == "__main__":
    main()
