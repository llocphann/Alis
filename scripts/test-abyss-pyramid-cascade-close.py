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

ROOT = Path(__file__).resolve().parents[1]

QML_HARNESS = r'''//@ pragma ShellId alis-pyramid-cascade-close-test
pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell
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
    AbyssBodyHost { id: probeControls; width: 1920; height: 1080; controller: ctrl; outputName: "TEST-CASCADE"; identity: "controls"; edge: "right"; edgeInsets: ctrl.edgeInsets; along: 200; span: 400; depth: 300; embeddedItem: dummyAnchorItem }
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
                for (const h of [probeDock, probeDashboard, probeControls, probeClipboard, probeLeftPanel, probeRightPanel, probeToast]) {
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


def main() -> None:
    qs = shutil.which("qs")
    if not qs:
        print("SKIP: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-pyramid-cascade-close-") as tmp:
        root = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (root / entry).symlink_to(ROOT / entry)
        (root / "shell.qml").write_text(QML_HARNESS, encoding="utf-8")

        env = os.environ.copy()
        env.pop("WAYLAND_DISPLAY", None)
        env.pop("DISPLAY", None)
        env["QT_QPA_PLATFORM"] = "offscreen"
        env["QT_QUICK_BACKEND"] = "software"
        env["XDG_CONFIG_HOME"] = str(root / "config")
        env["XDG_STATE_HOME"] = str(root / "state")
        env["XDG_CACHE_HOME"] = str(root / "cache")
        env["XDG_DATA_HOME"] = "/nonexistent"
        env["XDG_DATA_DIRS"] = "/nonexistent"
        (root / "config/alis").mkdir(parents=True, exist_ok=True)
        (root / "config/alis/config.json").write_text(
            (ROOT / "defaults/config.json").read_text(encoding="utf-8"), encoding="utf-8"
        )

        res = subprocess.run(
            [qs, "-p", str(root / "shell.qml"), "--no-color"],
            env=env,
            capture_output=True,
            text=True,
            timeout=30,
        )
        out = (res.stdout or "") + "\n" + (res.stderr or "")
        if (
            res.returncode != 0
            or "PYRAMID_CASCADE_CLOSE_PASS" not in out
            or re.search(
                r"PYRAMID_CASCADE_CLOSE_FAIL|ReferenceError:|TypeError:|Binding loop|Unable to assign",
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
