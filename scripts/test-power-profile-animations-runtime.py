#!/usr/bin/env python3
"""100% Silent verification for 3-tier Power-Profile Adaptive Animations.

Verifies:
1. PowerRenderQuality.js policy matrix for power-saver (including manual lowPower),
   balanced, and performance across all 5 surface kinds + fade durations.
2. Live offscreen Quickshell runtime behavior across AbyssRenderPolicy,
   AbyssSurfaceController, AbyssBodyHost (large overlay, screen edge, island popup),
   and WallpaperCrossfader when switching between power-saver, balanced, and performance.
3. Niri "fade" window-transition preset round-trip in both scripts/niri-config.py
   and native/bin/alis-native, plus real `niri validate` if available.
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]
NATIVE_BIN = ROOT / "native" / "bin" / "alis-native"
NIRI_CONFIG_PY = ROOT / "scripts" / "niri-config.py"


def fail(msg: str) -> None:
    print(f"POWER_PROFILE_ANIM_FAIL: {msg}", file=sys.stderr)
    sys.exit(1)


def run_qml_runtime_test() -> dict:
    with tempfile.TemporaryDirectory(prefix="alis-power-anim-rt-") as td:
        folder = Path(td)
        for entry in ["modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"]:
            src = ROOT / entry
            if src.exists():
                (folder / entry).symlink_to(src)

        qml = r'''
import QtQuick
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss
import qs.modules.abyss.looks
import "modules/abyss/looks/PowerRenderQuality.js" as PRQ
import "modules/abyss/looks/AbyssGeometry.js" as Geometry
import "modules/common/PanelFamilyPolicy.js" as FamilyPolicy

ShellRoot {
    id: root
    property int checks: 0
    property var summary: ({})

    Component.onCompleted: {
        Quickshell.watchFiles = false
        runTimer.start()
    }

    function check(cond, msg) {
        checks++
        if (!cond)
            throw new Error(msg)
    }

    function checkPolicyJs() {
        // 1. Profile resolution
        check(PRQ.animationProfile("power-saver", false) === "power-saver", "JS power-saver resolution")
        check(PRQ.animationProfile("performance", true) === "power-saver", "JS manual lowPower overrides performance")
        check(PRQ.animationProfile("balanced", true) === "power-saver", "JS manual lowPower overrides balanced")
        check(PRQ.animationProfile("balanced", false) === "balanced", "JS balanced resolution")
        check(PRQ.animationProfile("performance", false) === "performance", "JS performance resolution")
        check(PRQ.animationProfile("", false) === "balanced", "JS unknown profile defaults to balanced")

        // 2. Power Saver -> ALL Fade
        for (const kind of ["largeOverlay", "screenEdge", "island", "window", "wallpaper"]) {
            check(PRQ.surfaceAnimationMode("power-saver", kind) === "fade",
                "JS power-saver must map " + kind + " to fade")
        }
        check(PRQ.surfaceFadeDuration("power-saver", 260) === 160, "JS power-saver fade duration cap")
        check(PRQ.surfaceFadeDuration("power-saver", 110) === 120, "JS power-saver fade duration floor")
        check(PRQ.surfaceFadeDuration("power-saver", 0) === 150, "JS power-saver default fade duration")

        // 3. Balanced -> Fade (large) + Slide (edge) + Liquid (island/window) + Configured (wallpaper)
        check(PRQ.surfaceAnimationMode("balanced", "largeOverlay") === "fade", "JS balanced largeOverlay=fade")
        check(PRQ.surfaceAnimationMode("balanced", "screenEdge") === "slide", "JS balanced screenEdge=slide")
        check(PRQ.surfaceAnimationMode("balanced", "island") === "liquid", "JS balanced island=liquid")
        check(PRQ.surfaceAnimationMode("balanced", "window") === "liquid", "JS balanced window=liquid")
        check(PRQ.surfaceAnimationMode("balanced", "wallpaper") === "configured", "JS balanced wallpaper=configured")
        check(PRQ.surfaceFadeDuration("balanced", 260) === 200, "JS balanced fade duration cap")
        check(PRQ.surfaceFadeDuration("balanced", 0) === 180, "JS balanced default fade duration")

        // 4. Performance -> Preserve existing animations
        check(PRQ.surfaceAnimationMode("performance", "largeOverlay") === "slide", "JS performance largeOverlay=slide")
        check(PRQ.surfaceAnimationMode("performance", "screenEdge") === "slide", "JS performance screenEdge=slide")
        check(PRQ.surfaceAnimationMode("performance", "island") === "liquid", "JS performance island=liquid")
        check(PRQ.surfaceAnimationMode("performance", "window") === "liquid", "JS performance window=liquid")
        check(PRQ.surfaceAnimationMode("performance", "wallpaper") === "configured", "JS performance wallpaper=configured")
        check(PRQ.surfaceFadeDuration("performance", 260) === 260, "JS performance keeps base duration")

        // 5. Startup migration always heals stale retired lowPower/reduceAnimations flags
        const startupHeal = FamilyPolicy.migrateRetiredToggles({
            performance: { lowPower: true, reduceAnimations: true, powerProfileManagedMigrated: true }
        }, true)
        check(startupHeal["performance.lowPower"] === false && startupHeal["performance.reduceAnimations"] === false
            && !("performance.powerProfileManagedMigrated" in startupHeal),
            "JS startup migration must heal stale lowPower/reduceAnimations even when already migrated")

        const reloadKeep = FamilyPolicy.migrateRetiredToggles({
            performance: { lowPower: true, powerProfileManagedMigrated: true }
        }, false)
        check(Object.keys(reloadKeep).length === 0,
            "JS runtime reload must not clobber active lowPower when already migrated")

        const firstMig = FamilyPolicy.migrateRetiredToggles({
            performance: { lowPower: true, reduceAnimations: true }
        }, false)
        check(firstMig["performance.powerProfileManagedMigrated"] === true
            && firstMig["performance.lowPower"] === false && firstMig["performance.reduceAnimations"] === false,
            "JS first migration clears retired lowPower/reduceAnimations")

        // 6. Connected Fade Surface geometry for stacked Pyramid Screen Edge Popups (Power Saver)
        const insets = { left: 10, top: 28, right: 10, bottom: 10 }
        // 3-tier right-joined stepped Pyramid (translucent seamOverlap=0)
        const t0 = { x: 870, y: 28, width: 400, height: 180 } // bottom=208, right=1270
        const t1 = { x: 930, y: 210, width: 340, height: 190 } // 2px gap below t0 -> must snap to 208
        const t2 = { x: 980, y: 398, width: 290, height: 160 } // 2px overlap into t1 -> must trim to 400
        const r0 = Geometry.connectedFadeSurface(t0, "top", false, ["right"], [t1, t2], 20, 0, insets, 1280, 720, 24)
        const r1 = Geometry.connectedFadeSurface(t1, "top", true, ["right"], [t0, t2], 20, 0, insets, 1280, 720, 24)
        const r2 = Geometry.connectedFadeSurface(t2, "top", true, ["right"], [t0, t1], 20, 0, insets, 1280, 720, 24)
        check(r0.radii.topLeft === 0 && r0.radii.topRight === 0 && r0.radii.bottomRight === 0 && r0.radii.bottomLeft === 20,
            "JS connectedFadeSurface tier-0 right-joined radii: " + JSON.stringify(r0.radii))
        check(Math.abs(r1.rect.y - 208) < 0.01 && r1.radii.topLeft === 0 && r1.radii.topRight === 0
            && r1.radii.bottomRight === 0 && r1.radii.bottomLeft === 20,
            "JS connectedFadeSurface tier-1 must snap flush to tier-0 with zero top/right corners: " + JSON.stringify(r1))
        check(Math.abs(r2.rect.y - 400) < 0.01 && r2.radii.topLeft === 0 && r2.radii.topRight === 0
            && r2.radii.bottomRight === 0 && r2.radii.bottomLeft === 20,
            "JS connectedFadeSurface tier-2 must trim overlap cleanly to tier-1 bottom with zero top/right corners: " + JSON.stringify(r2))
        // Equal-width stacked peers must flatten shared inner/outer corner so no wedge notch appears
        const eq0 = { x: 10, y: 28, width: 320, height: 160 }
        const eq1 = { x: 10, y: 188, width: 320, height: 160 }
        const eqR0 = Geometry.connectedFadeSurface(eq0, "top", false, ["left"], [eq1], 20, 1, insets, 1280, 720, 24)
        const eqR1 = Geometry.connectedFadeSurface(eq1, "top", true, ["left"], [eq0], 20, 1, insets, 1280, 720, 24)
        check(eqR0.radii.bottomRight === 0 && eqR0.radii.bottomLeft === 0 && eqR1.radii.topLeft === 0 && eqR1.radii.topRight === 0,
            "JS connectedFadeSurface equal-width stacked cards must flatten shared corners: " + JSON.stringify([eqR0.radii, eqR1.radii]))
        check(Math.abs(eqR1.rect.y - 187) < 0.01, "JS opaque seamOverlap=1 must overlap 1px into upper peer")
        // Stacked peer without explicit joinedEdge inherits right-edge flush when under corner-joined parent within margin
        const inh1 = { x: 930, y: 208, width: 328, height: 160 } // x1=1258, 12px short of 1270
        const inhR1 = Geometry.connectedFadeSurface(inh1, "top", true, [], [t0], 20, 0, insets, 1280, 720, 24)
        check(Math.abs((inhR1.rect.x + inhR1.rect.width) - 1270) < 0.01 && inhR1.radii.topRight === 0 && inhR1.radii.bottomRight === 0,
            "JS connectedFadeSurface stacked peer must inherit right-edge flush from upper peer: " + JSON.stringify(inhR1))
        // Unjoined tier-0 touching right edge above unjoined tier-1 snapping to right edge must NOT leave a rounded bottomRight notch
        const a0 = { x: 870, y: 28, width: 400, height: 180 }
        const a1 = { x: 930, y: 210, width: 328, height: 180 }
        const ra0 = Geometry.connectedFadeSurface(a0, "top", false, [], [a1], 20, 0, insets, 1280, 720, 24)
        const ra1 = Geometry.connectedFadeSurface(a1, "top", true, [], [a0], 20, 0, insets, 1280, 720, 24)
        check(ra0.radii.bottomRight === 0 && ra1.radii.topRight === 0 && Math.abs((ra1.rect.x + ra1.rect.width) - 1270) < 0.01,
            "JS connectedFadeSurface must eliminate tier-0 bottomRight notch above edge-snapped tier-1: " + JSON.stringify([ra0, ra1]))
        // Bottom-most joined child (tier-2) must propagate flush edge alignment UP through unjoined tier-1 and tier-0
        const c0 = { x: 858, y: 28, width: 400, height: 180 }
        const c1 = { x: 918, y: 210, width: 340, height: 180 }
        const c2 = { x: 980, y: 392, width: 290, height: 150 }
        const rc0 = Geometry.connectedFadeSurface(c0, "top", false, [], [c1, c2], 20, 0, insets, 1280, 720, 24)
        const rc1 = Geometry.connectedFadeSurface(c1, "top", true, [], [c0, c2], 20, 0, insets, 1280, 720, 24)
        const rc2 = Geometry.connectedFadeSurface(c2, "top", true, ["right"], [c0, c1], 20, 0, insets, 1280, 720, 24)
        check(Math.abs((rc0.rect.x + rc0.rect.width) - 1270) < 0.01
            && Math.abs((rc1.rect.x + rc1.rect.width) - 1270) < 0.01
            && Math.abs((rc2.rect.x + rc2.rect.width) - 1270) < 0.01
            && rc0.radii.bottomRight === 0 && rc1.radii.topRight === 0 && rc1.radii.bottomRight === 0,
            "JS connectedFadeSurface must propagate flush edge alignment upward from corner-joined child: " + JSON.stringify([rc0, rc1, rc2]))
        // Closing ghost overlapping a promoted survivor's slot must be ignored (must not corrupt seam or radii)
        const dGhost = { x: 870, y: 28, width: 400, height: 190, closing: true }
        const dLive0 = { x: 900, y: 28, width: 370, height: 170, closing: false }
        const dLive1 = { x: 950, y: 198, width: 320, height: 160, closing: false }
        const rdLive0 = Geometry.connectedFadeSurface(dLive0, "top", false, ["right"], [dGhost, dLive1], 20, 0, insets, 1280, 720, 24)
        const rdLive1 = Geometry.connectedFadeSurface(dLive1, "top", true, ["right"], [dGhost, dLive0], 20, 0, insets, 1280, 720, 24)
        check(rdLive0.radii.bottomLeft === 20 && Math.abs(rdLive1.rect.y - 198) < 0.01 && rdLive1.radii.topLeft === 0,
            "JS connectedFadeSurface must ignore slot-overlapping closing ghost: " + JSON.stringify([rdLive0, rdLive1]))
        // Bottom, Left, and Right edges with 0px perpendicular Screen Edge insets
        const zeroIn = { left: 0, top: 0, right: 0, bottom: 0 }
        const bot0 = { x: 900, y: 540, width: 380, height: 180 }
        const bot1 = { x: 960, y: 368, width: 311, height: 170 }
        const rBot0 = Geometry.connectedFadeSurface(bot0, "bottom", false, ["right"], [bot1], 20, 0, zeroIn, 1280, 720, 17)
        const rBot1 = Geometry.connectedFadeSurface(bot1, "bottom", true, [], [bot0], 20, 0, zeroIn, 1280, 720, 17)
        check(Math.abs((rBot1.rect.y + rBot1.rect.height) - 540) < 0.01
            && Math.abs((rBot1.rect.x + rBot1.rect.width) - 1280) < 0.01
            && rBot0.radii.topRight === 0 && rBot1.radii.bottomLeft === 0 && rBot1.radii.bottomRight === 0 && rBot1.radii.topRight === 0,
            "JS connectedFadeSurface bottom-edge 0px inset stack failed: " + JSON.stringify([rBot0, rBot1]))
        const left0 = { x: 0, y: 0, width: 220, height: 340 }
        const left1 = { x: 224, y: 9, width: 200, height: 260 }
        const rLeft1 = Geometry.connectedFadeSurface(left1, "left", true, [], [left0], 20, 0, zeroIn, 1280, 720, 17)
        check(Math.abs(rLeft1.rect.x - 220) < 0.01 && Math.abs(rLeft1.rect.y) < 0.01
            && rLeft1.radii.topLeft === 0 && rLeft1.radii.bottomLeft === 0 && rLeft1.radii.topRight === 0 && rLeft1.radii.bottomRight === 20,
            "JS connectedFadeSurface left-edge 0px inset stack failed: " + JSON.stringify(rLeft1))
        const right0 = { x: 1060, y: 380, width: 220, height: 340 }
        const right1 = { x: 856, y: 451, width: 200, height: 260 }
        const rRight1 = Geometry.connectedFadeSurface(right1, "right", true, [], [right0], 20, 0, zeroIn, 1280, 720, 17)
        check(Math.abs((rRight1.rect.x + rRight1.rect.width) - 1060) < 0.01
            && Math.abs((rRight1.rect.y + rRight1.rect.height) - 720) < 0.01
            && rRight1.radii.topRight === 0 && rRight1.radii.bottomRight === 0 && rRight1.radii.bottomLeft === 0 && rRight1.radii.topLeft === 20,
            "JS connectedFadeSurface right-edge 0px inset stack failed: " + JSON.stringify(rRight1))
        // Translucent perimeter-corner match avoids double-alpha corner triangle over AbyssField fillet; opaque stays 0
        const r0Perim = Geometry.connectedFadeSurface(t0, "top", false, ["right"], [t1, t2], 20, 0, insets, 1280, 720, 24, 34)
        const r1Perim = Geometry.connectedFadeSurface(t1, "top", true, ["right"], [t0, t2], 20, 0, insets, 1280, 720, 24, 34)
        const r0Opaque = Geometry.connectedFadeSurface(t0, "top", false, ["right"], [t1, t2], 20, 1, insets, 1280, 720, 24, 34)
        check(r0Perim.radii.topRight === 34 && r0Perim.radii.topLeft === 0 && r0Perim.radii.bottomRight === 0 && r0Perim.radii.bottomLeft === 20,
            "JS translucent tier-0 corner-joined popup must match perimeterRadius at outer corner: " + JSON.stringify(r0Perim.radii))
        check(r1Perim.radii.topRight === 0 && r1Perim.radii.topLeft === 0 && r1Perim.radii.bottomRight === 0,
            "JS translucent stacked tier-1 must keep square 0px top/right corners: " + JSON.stringify(r1Perim.radii))
        check(r0Opaque.radii.topRight === 0 && r0Opaque.radii.topLeft === 0 && r0Opaque.radii.bottomRight === 0,
            "JS opaque tier-0 corner-joined popup must keep 0px corner radius: " + JSON.stringify(r0Opaque.radii))
        // Translucent roundZeroCorners (0px left/right + 34px top) must also match AbyssField perimeterContact fillet
        const rzInsets = { left: 0, top: 34, right: 0, bottom: 0 }
        const rzContact = Geometry.physicalContactMask(rzInsets, { left: true, right: true, bottom: true })
        const rzNoContact = Geometry.physicalContactMask(rzInsets, { left: false, right: false, bottom: false })
        const rzLeft0 = { x: 0, y: 34, width: 320, height: 160 }
        const rzLeft1 = { x: 0, y: 194, width: 240, height: 140 }
        const rzRight0 = { x: 920, y: 34, width: 360, height: 160 }
        const rRzL0 = Geometry.connectedFadeSurface(rzLeft0, "top", false, ["left"], [rzLeft1], 20, 0, rzInsets, 1280, 720, 24, 34, rzContact)
        const rRzL1 = Geometry.connectedFadeSurface(rzLeft1, "top", true, ["left"], [rzLeft0], 20, 0, rzInsets, 1280, 720, 24, 34, rzContact)
        const rRzR0 = Geometry.connectedFadeSurface(rzRight0, "top", false, ["right"], [], 20, 0, rzInsets, 1280, 720, 24, 34, rzContact)
        const rRzOff = Geometry.connectedFadeSurface(rzLeft0, "top", false, ["left"], [rzLeft1], 20, 0, rzInsets, 1280, 720, 24, 34, rzNoContact)
        check(rRzL0.radii.topLeft === 34 && rRzR0.radii.topRight === 34 && rRzL1.radii.topLeft === 0 && rRzOff.radii.topLeft === 0,
            "JS translucent roundZeroCorners outer corner fillet mismatch: " + JSON.stringify([rRzL0.radii, rRzR0.radii, rRzL1.radii, rRzOff.radii]))
        // Large contentPadding overlap (dist = -28px) must still snap flush and flatten shared corners
        const padT0 = { x: 870, y: 28, width: 400, height: 180 }
        const padT1 = { x: 930, y: 180, width: 340, height: 180 } // 28px overlap into padT0 (y1=208)
        const rPadT1 = Geometry.connectedFadeSurface(padT1, "top", true, ["right"], [padT0], 20, 0, insets, 1280, 720, 24, 34)
        const rPadT0 = Geometry.connectedFadeSurface(padT0, "top", false, ["right"], [padT1], 20, 0, insets, 1280, 720, 24, 34)
        check(Math.abs(rPadT1.rect.y - 208) < 0.01 && rPadT1.radii.topLeft === 0 && rPadT0.radii.bottomRight === 0,
            "JS large-padding overlap (-28px) must snap flush without double-alpha overlap: " + JSON.stringify([rPadT0, rPadT1]))
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 1280
        implicitHeight: 720
        color: "#101418"

        Item {
            id: stage
            width: 1280
            height: 720

            AbyssSurfaceController {
                id: surfaceCtrl
                outputWidth: stage.width
                outputHeight: stage.height
                presentationItem: stage
            }

            AbyssBodyHost {
                id: largeBody
                anchors.fill: parent
                identity: "large-test"
                controller: surfaceCtrl
                edge: "bottom"
                open: true
                animatePresentation: true
                largeSurface: true
                span: 720
                depth: 340
                along: 200
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            AbyssBodyHost {
                id: wrapperLargeBody
                anchors.fill: parent
                identity: "nexus"
                controller: surfaceCtrl
                edge: "bottom"
                open: false
                animatePresentation: true
                largeSurface: true
                showLoadingSurface: true
                syncWrapperLoad: true
                span: 720
                depth: 340
                along: 200
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            AbyssBodyHost {
                id: edgePyramidLargeBody
                anchors.fill: parent
                identity: "popup"
                controller: surfaceCtrl
                edge: "top"
                open: true
                animatePresentation: true
                largeSurface: true
                includeEdgeConnection: true
                stackPolicy: "pyramid"
                span: 280
                depth: 310
                along: 120
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            AbyssBodyHost {
                id: editorPreviewBody
                anchors.fill: parent
                identity: "editorPreview"
                controller: surfaceCtrl
                edge: "bottom"
                open: false
                animatePresentation: true
                largeSurface: true
                span: 420
                depth: 320
                along: 160
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            AbyssBodyHost {
                id: edgeBody
                anchors.fill: parent
                identity: "edge-test"
                controller: surfaceCtrl
                edge: "right"
                open: true
                animatePresentation: true
                largeSurface: false
                span: 420
                depth: 360
                along: 150
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            AbyssBodyHost {
                id: islandBody
                anchors.fill: parent
                identity: "island-test"
                controller: surfaceCtrl
                edge: "top"
                open: true
                animatePresentation: true
                largeSurface: false
                floatingPopup: true
                span: 320
                depth: 280
                along: 400
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            Item {
                id: backdropParent
                anchors.fill: parent
                z: -0.5
            }

            AbyssSurfaceController {
                id: backdropCtrl
                outputWidth: stage.width
                outputHeight: stage.height
                presentationItem: stage
                fadeBackdropParent: backdropParent
                edgeInsets: ({ left: 10, top: 10, right: 10, bottom: 10 })
            }

            AbyssBodyHost {
                id: edgebarFadeBody
                anchors.fill: parent
                identity: "edgebar-fade-test"
                controller: backdropCtrl
                edge: "left"
                joinedEdge: "bottom"
                edgeInsets: ({ left: 23, top: 10, right: 10, bottom: 10 })
                open: true
                animatePresentation: true
                largeSurface: false
                includeEdgeConnection: true
                span: 320
                depth: 360
                along: 380
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            AbyssBodyHost {
                id: backdropFloatingBody
                anchors.fill: parent
                identity: "backdrop-float-test"
                controller: backdropCtrl
                edge: "bottom"
                open: true
                animatePresentation: true
                floatingPopup: true
                span: 240
                depth: 200
                along: 520
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            AbyssBodyHost {
                id: backdropModalDialogBody
                anchors.fill: parent
                identity: "dialog"
                controller: backdropCtrl
                edge: "right"
                joinedEdge: "bottom"
                edgeInsets: ({ left: 10, top: 10, right: 23, bottom: 10 })
                open: true
                animatePresentation: true
                largeSurface: false
                span: 320
                depth: 340
                along: 380
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            Item {
                id: pyramidBackdropParent
                anchors.fill: parent
                z: -0.5
            }

            AbyssSurfaceController {
                id: pyramidCtrl
                outputWidth: stage.width
                outputHeight: stage.height
                presentationItem: stage
                fadeBackdropParent: pyramidBackdropParent
                edgeInsets: ({ left: 10, top: 28, right: 10, bottom: 10 })
            }

            // 3-tier top-right Pyramid Screen Edge Popup stack (e.g. Tailscale -> Battery -> Wi-Fi)
            AbyssBodyHost {
                id: pyrRight0
                anchors.fill: parent
                identity: "styledPopup0"
                controller: pyramidCtrl
                edge: "top"
                joinedEdge: "right"
                edgeInsets: ({ left: 10, top: 34, right: 20, bottom: 10 })
                open: true
                animatePresentation: true
                includeEdgeConnection: true
                stackPolicy: "pyramid"
                padding: 9
                span: 380
                depth: 180
                along: 880
                activationOrder: 1
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            AbyssBodyHost {
                id: pyrRight1
                anchors.fill: parent
                identity: "styledPopup1"
                controller: pyramidCtrl
                edge: "top"
                joinedEdge: "right"
                edgeInsets: ({ left: 10, top: 34, right: 20, bottom: 10 })
                open: true
                animatePresentation: true
                includeEdgeConnection: true
                stackPolicy: "pyramid"
                padding: 9
                span: 320
                depth: 170
                along: 940
                activationOrder: 2
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            AbyssBodyHost {
                id: pyrRight2
                anchors.fill: parent
                identity: "styledPopup2"
                controller: pyramidCtrl
                edge: "top"
                joinedEdge: "right"
                edgeInsets: ({ left: 10, top: 34, right: 20, bottom: 10 })
                open: true
                animatePresentation: true
                includeEdgeConnection: true
                stackPolicy: "pyramid"
                padding: 9
                span: 270
                depth: 150
                along: 990
                activationOrder: 3
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            // 2-tier top-left Pyramid Screen Edge Popup stack (e.g. System Monitor -> Wave Preset)
            AbyssBodyHost {
                id: pyrLeft0
                anchors.fill: parent
                identity: "styledPopup3"
                controller: pyramidCtrl
                edge: "top"
                joinedEdge: "left"
                edgeInsets: ({ left: 16, top: 34, right: 10, bottom: 10 })
                open: true
                animatePresentation: true
                includeEdgeConnection: true
                stackPolicy: "pyramid"
                padding: 9
                span: 360
                depth: 170
                along: 16
                activationOrder: 4
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            AbyssBodyHost {
                id: pyrLeft1
                anchors.fill: parent
                identity: "styledPopup4"
                controller: pyramidCtrl
                edge: "top"
                joinedEdge: "left"
                edgeInsets: ({ left: 16, top: 34, right: 10, bottom: 10 })
                open: true
                animatePresentation: true
                includeEdgeConnection: true
                stackPolicy: "pyramid"
                padding: 9
                span: 240
                depth: 150
                along: 16
                activationOrder: 5
                source: Qt.resolvedUrl("DummyPanel.qml")
            }

            WallpaperCrossfader {
                id: wallFader
                width: 320
                height: 180
                visible: false
            }

            // ── Isolated stage for Bug A (Generic unready Bluetooth + Battery) ──
            Item {
                id: bugABackdropParent
                anchors.fill: parent
                z: -0.5
            }
            AbyssSurfaceController {
                id: bugACtrl
                outputWidth: stage.width
                outputHeight: stage.height
                presentationItem: stage
                fadeBackdropParent: bugABackdropParent
                edgeInsets: ({ left: 10, top: 28, right: 10, bottom: 10 })
            }
            AbyssBodyHost {
                id: bugABattery
                anchors.fill: parent
                identity: "styledPopup0"
                controller: bugACtrl
                edge: "top"
                joinedEdge: "right"
                edgeInsets: ({ left: 10, top: 34, right: 20, bottom: 10 })
                open: false
                animatePresentation: true
                includeEdgeConnection: true
                stackPolicy: "pyramid"
                padding: 9
                span: 370
                depth: 280
                along: stage.width - 370 - 20
                activationOrder: 1
                source: Qt.resolvedUrl("DummyPanel.qml")
                property real maxInwardSeen: 0
                onPlacementChanged: {
                    const cur = Number(placement?.inward ?? 0)
                    if (cur > maxInwardSeen) maxInwardSeen = cur
                }
                onVisualPlacementInwardChanged: {
                    if (visualPlacementInward > maxInwardSeen) maxInwardSeen = visualPlacementInward
                }
            }
            AbyssBodyHost {
                id: bugABluetooth
                anchors.fill: parent
                identity: "popup"
                includeEdgeConnection: true
                animatePlacementChanges: true
                animatePresentation: false
                placementCanResize: false
                stableContentSize: true
                stackPolicy: "pyramid"
                placementCanStackInward: true
                pyramidAnchor: true
                controller: bugACtrl
                edge: "top"
                joinedEdge: "right"
                edgeInsets: ({ left: 10, top: 34, right: 20, bottom: 10 })
                padding: 9
                span: (contentItem.item?.desiredWidth ?? 390) + padding * 2
                depth: (contentItem.item?.desiredHeight ?? 300) + padding * 2
                along: stage.width - span - 20
                activationOrder: 2
                open: false
                property real revealFraction: 0
                Behavior on revealFraction {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: AbyssRenderPolicy.fadeOnlyAnimations ? 150 : AbyssStyle.motionNormal
                        easing.type: AbyssRenderPolicy.fadeOnlyAnimations ? Easing.OutCubic : Easing.InOutCubic
                    }
                }
                externalProgress: revealFraction
                source: Qt.resolvedUrl("DummyDelayedGenericContent.qml")
                onReadyChanged: {
                    if (ready && open)
                        Qt.callLater(() => { if (bugABluetooth.open && bugABluetooth.ready) bugABluetooth.revealFraction = 1 })
                }
            }

            // ── Isolated stage for Bug B (Tailscale externalProgress=0 -> 0.25 over Battery + Wi-Fi) ──
            Item {
                id: bugBBackdropParent
                anchors.fill: parent
                z: -0.5
            }
            AbyssSurfaceController {
                id: bugBCtrl
                outputWidth: stage.width
                outputHeight: stage.height
                presentationItem: stage
                fadeBackdropParent: bugBBackdropParent
                edgeInsets: ({ left: 10, top: 28, right: 10, bottom: 10 })
            }
            AbyssBodyHost {
                id: bugBBattery
                anchors.fill: parent
                identity: "styledPopup0"
                controller: bugBCtrl
                edge: "top"
                joinedEdge: "right"
                edgeInsets: ({ left: 10, top: 34, right: 20, bottom: 10 })
                open: false
                animatePresentation: true
                includeEdgeConnection: true
                stackPolicy: "pyramid"
                padding: 9
                span: 280
                depth: 180
                along: stage.width - 280 - 20
                activationOrder: 1
                source: Qt.resolvedUrl("DummyPanel.qml")
            }
            AbyssBodyHost {
                id: bugBWifi
                anchors.fill: parent
                identity: "styledPopup1"
                controller: bugBCtrl
                edge: "top"
                joinedEdge: "right"
                edgeInsets: ({ left: 10, top: 34, right: 20, bottom: 10 })
                open: false
                animatePresentation: true
                includeEdgeConnection: true
                stackPolicy: "pyramid"
                padding: 9
                span: 240
                depth: 160
                along: stage.width - 240 - 20
                activationOrder: 2
                source: Qt.resolvedUrl("DummyPanel.qml")
            }
            Item { id: bugBTailscaleDummyContent; width: 342; height: 172; implicitWidth: 342; implicitHeight: 172 }
            AbyssBodyHost {
                id: bugBTailscale
                anchors.fill: parent
                identity: "styledPopup2"
                controller: bugBCtrl
                edge: "top"
                joinedEdge: "right"
                edgeInsets: ({ left: 10, top: 34, right: 20, bottom: 10 })
                open: false
                animatePresentation: false
                singleExternalReveal: true
                externalProgress: 0
                includeEdgeConnection: true
                stackPolicy: "pyramid"
                padding: 9
                span: 360
                depth: 190
                along: stage.width - 360 - 20
                activationOrder: 3
                embeddedItem: bugBTailscaleDummyContent
            }

            // ── Isolated stage for pure-fade eviction cycle-safety ──
            Item {
                id: evictBackdropParent
                anchors.fill: parent
                z: -0.5
            }
            AbyssSurfaceController {
                id: evictCtrl
                outputWidth: stage.width
                outputHeight: stage.height
                presentationItem: stage
                fadeBackdropParent: evictBackdropParent
                edgeInsets: ({ left: 10, top: 28, right: 10, bottom: 10 })
            }
            AbyssBodyHost {
                id: evictLow
                anchors.fill: parent
                identity: "evict-low"
                controller: evictCtrl
                edge: "top"
                open: false
                animatePresentation: true
                placementCanStackInward: false
                placementCanShiftLaterally: false
                placementPriority: 0
                span: 420
                depth: 220
                along: 200
                source: Qt.resolvedUrl("DummyPanel.qml")
            }
            AbyssBodyHost {
                id: evictHigh
                anchors.fill: parent
                identity: "evict-high"
                controller: evictCtrl
                edge: "top"
                open: false
                animatePresentation: true
                placementCanStackInward: false
                placementCanShiftLaterally: false
                placementPriority: 3
                span: 420
                depth: 220
                along: 200
                source: Qt.resolvedUrl("DummyPanel.qml")
            }
        }
    }

    function findChildByObjectName(parentObj, targetName) {
        if (!parentObj) return null
        if (parentObj.objectName === targetName) return parentObj
        const kids = parentObj.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const hit = findChildByObjectName(kids[i], targetName)
            if (hit) return hit
        }
        return null
    }

    property int step: 0

    Timer {
        id: runTimer
        interval: 60
        repeat: false
        onTriggered: {
            try {
                if (root.step === 0) {
                    if (!Config.ready) {
                        runTimer.interval = 30
                        runTimer.start()
                        return
                    }
                    GlobalStates.deferredPanelsReady = true
                    // Verify disk fixture with stale lowPower=true & powerProfileManagedMigrated=true healed automatically on startup
                    root.check(Config.options.performance.lowPower === false,
                        "startup Config load must heal stale performance.lowPower=true even when powerProfileManagedMigrated=true")
                    root.check(Config.options.performance.reduceAnimations === false,
                        "startup Config load must heal stale performance.reduceAnimations=true")
                    AbyssRenderPolicy._testProfileOverride = "performance"
                    root.check(AbyssRenderPolicy.animationProfile === "performance"
                        && AbyssRenderPolicy.fadeOnlyAnimations === false
                        && largeBody.useFadePresentation === false,
                        "healed Performance profile must keep slide animation enabled, not Power Saver fade")

                    Config.setNestedValue("background.transition.type", "wallfx")
                    root.checkPolicyJs()

                    // Switch to Power Saver
                    AbyssRenderPolicy._testProfileOverride = "power-saver"
                    root.step = 1
                    runTimer.interval = 260
                    runTimer.start()
                    return
                }
                if (root.step === 1) {
                    root.check(AbyssRenderPolicy.animationProfile === "power-saver", "policy profile=power-saver")
                    root.check(AbyssRenderPolicy.fadeOnlyAnimations === true, "power-saver fadeOnlyAnimations=true")
                    root.check(AbyssRenderPolicy.largeOverlayFadeAnimations === true, "power-saver largeOverlayFadeAnimations=true")
                    root.check(AbyssRenderPolicy.screenEdgeSlideAllowed === false, "power-saver screenEdgeSlideAllowed=false")
                    root.check(AbyssRenderPolicy.islandLiquidMorphAllowed === false, "power-saver islandLiquidMorphAllowed=false")
                    root.check(AbyssRenderPolicy.windowLiquidMorphAllowed === false, "power-saver windowLiquidMorphAllowed=false")
                    root.check(AbyssRenderPolicy.wallpaperFadeOnly === true, "power-saver wallpaperFadeOnly=true")

                    root.check(largeBody.ready && largeBody.progress > 0.99, "power-saver largeBody is ready and open")
                    root.check(edgeBody.ready && edgeBody.progress > 0.99, "power-saver edgeBody is ready and open")
                    root.check(largeBody.useFadePresentation === true, "power-saver largeBody uses fade")
                    root.check(edgeBody.useFadePresentation === true, "power-saver edgeBody uses fade")
                    root.check(edgePyramidLargeBody.useFadePresentation === true, "power-saver edgePyramidLargeBody uses fade")
                    root.check(editorPreviewBody.useFadePresentation === false, "power-saver editorPreview stays excluded from fade")
                    root.check(islandBody._islandLiquidAllowed === false, "power-saver islandBody disables liquid morph")
                    root.check(islandBody.floatingLiquidActive === false, "power-saver islandBody floatingLiquidActive=false")
                    root.check(largeBody._coldOpenProgressGate === 0.20, "power-saver non-wrapper largeBody coldOpenProgressGate=0.20 (strictly > 0)")
                    root.check(wrapperLargeBody._coldOpenProgressGate === 0.05, "power-saver wrapper largeBody coldOpenProgressGate=0.05 (strictly > 0)")
                    root.check(largeBody.record.fadeSurface === true, "power-saver largeBody fadeSurface=true")
                    root.check(edgeBody.record.fadeSurface === true, "power-saver edgeBody fadeSurface=true")
                    root.check(surfaceCtrl.records.length === 0,
                        "power-saver fade surfaces must be excluded from AbyssField SDF records, got " + surfaceCtrl.records.length)
                    root.check(surfaceCtrl.surfacesSettled === true,
                        "power-saver AbyssField surfacesSettled must remain true")
                    const largeBg = root.findChildByObjectName(largeBody, "abyssFloatingPopupSurface")
                    const islandBg = root.findChildByObjectName(islandBody, "abyssFloatingPopupSurface")
                    const edgebarFadeBg = root.findChildByObjectName(backdropParent, "abyssFloatingPopupSurface")
                    const backdropFloatBg = root.findChildByObjectName(backdropFloatingBody, "abyssFloatingPopupSurface")
                    const backdropDialogBg = root.findChildByObjectName(backdropModalDialogBody, "abyssFloatingPopupSurface")
                    root.check(largeBg !== null && largeBg.bottomLeftRadius === 0 && largeBg.bottomRightRadius === 0 && largeBg.topLeftRadius >= 12,
                        "bottom-attached fade overlay must keep flush bottom corners and rounded top corners")
                    root.check(islandBg !== null && islandBg.bottomLeftRadius >= 12 && islandBg.topLeftRadius >= 12,
                        "floating island popup must keep all four corners rounded")
                    root.check(edgebarFadeBody.ready && edgebarFadeBody.floatingCardRect.x >= 22.5,
                        "edgebarFadeBody floatingCardRect keeps cleared left margin (23px), got " + edgebarFadeBody.floatingCardRect.x)
                    root.check(edgebarFadeBg !== null && edgebarFadeBg.visible && edgebarFadeBg.parent === backdropParent,
                        "attached flush-fade backdrop must reparent into controller.fadeBackdropParent behind bar")
                    root.check(edgebarFadeBg.x <= 10.01 && edgebarFadeBg.x >= 9
                            && (edgebarFadeBg.y + edgebarFadeBg.height) >= stage.height - 10.01,
                        "power-saver left+bottom flush-fade Edgebar must extend to connectionInsets without 13px gap: rect="
                            + edgebarFadeBg.x + "," + edgebarFadeBg.y + " " + edgebarFadeBg.width + "x" + edgebarFadeBg.height)
                    const expectedPerimCorner = AbyssStyle.surfaceOpacity < 0.995 ? AbyssStyle.perimeterRadius : 0
                    root.check(edgebarFadeBg.topLeftRadius === 0 && edgebarFadeBg.bottomLeftRadius === expectedPerimCorner
                            && edgebarFadeBg.bottomRightRadius === 0 && edgebarFadeBg.topRightRadius >= 12,
                        "left+bottom corner-joined flush-fade Edgebar must keep flush seams and match translucent perimeter corner: "
                            + JSON.stringify([edgebarFadeBg.topLeftRadius, edgebarFadeBg.topRightRadius, edgebarFadeBg.bottomLeftRadius, edgebarFadeBg.bottomRightRadius]))
                    root.check(backdropParent.children.length === 1
                            && backdropFloatBg !== null && backdropFloatBg.parent !== backdropParent
                            && backdropDialogBg !== null && backdropDialogBg.parent !== backdropParent,
                        "floating island and dialog fade surfaces must remain inside their own host, not fadeBackdropParent")

                    // Verify 3-tier top-right & 2-tier top-left Pyramid Screen Edge Popups stay seamlessly connected in Power Saver
                    root.check(pyramidCtrl.records.length === 0 && pyramidCtrl.surfacesSettled === true,
                        "power-saver stacked Pyramid popups must stay out of AbyssField SDF with surfacesSettled=true")
                    root.check(pyrRight0.ready && pyrRight1.ready && pyrRight2.ready && pyrLeft0.ready && pyrLeft1.ready,
                        "stacked Pyramid popups must be ready in power-saver")
                    root.check(!pyrRight0.stackedInward && pyrRight1.stackedInward && pyrRight2.stackedInward,
                        "right Pyramid stack must have tier-0 at edge and tier-1/tier-2 stackedInward")
                    root.check(!pyrLeft0.stackedInward && pyrLeft1.stackedInward,
                        "left Pyramid stack must have tier-0 at edge and tier-1 stackedInward")
                    root.check(pyramidBackdropParent.children.length === 5,
                        "all 5 attached Pyramid fade backdrops must parent into fadeBackdropParent, got " + pyramidBackdropParent.children.length)
                    const pR0 = pyrRight0._fadeSurfaceRect, pR1 = pyrRight1._fadeSurfaceRect, pR2 = pyrRight2._fadeSurfaceRect
                    const pL0 = pyrLeft0._fadeSurfaceRect, pL1 = pyrLeft1._fadeSurfaceRect
                    const expectedRight = stage.width - 10
                    root.check(Math.abs((pR0.x + pR0.width) - expectedRight) <= 1.5
                            && Math.abs((pR1.x + pR1.width) - expectedRight) <= 1.5
                            && Math.abs((pR2.x + pR2.width) - expectedRight) <= 1.5,
                        "all 3 right-joined Pyramid tiers must align flush with right Screen Edge: r0="
                            + (pR0.x + pR0.width) + " r1=" + (pR1.x + pR1.width) + " r2=" + (pR2.x + pR2.width))
                    root.check(Math.abs(pR1.y - (pR0.y + pR0.height)) <= 1.5
                            && Math.abs(pR2.y - (pR1.y + pR1.height)) <= 1.5,
                        "right-joined Pyramid tiers must touch cleanly with zero gap: r0Bottom="
                            + (pR0.y + pR0.height) + " r1Top=" + pR1.y + " r1Bottom=" + (pR1.y + pR1.height) + " r2Top=" + pR2.y)
                    root.check(pyrRight1._connectedFadeLayout.radii.topLeft === 0
                            && pyrRight1._connectedFadeLayout.radii.topRight === 0
                            && pyrRight1._connectedFadeLayout.radii.bottomRight === 0
                            && pyrRight2._connectedFadeLayout.radii.topLeft === 0
                            && pyrRight2._connectedFadeLayout.radii.topRight === 0
                            && pyrRight2._connectedFadeLayout.radii.bottomRight === 0,
                        "stacked right-joined Pyramid popups must zero top and right corners: "
                            + JSON.stringify([pyrRight1._connectedFadeLayout.radii, pyrRight2._connectedFadeLayout.radii]))
                    root.check(pL0.x <= 10.5 && pL1.x <= 10.5 && Math.abs(pL1.y - (pL0.y + pL0.height)) <= 1.5,
                        "left-joined Pyramid tiers must align flush with left Screen Edge and touch cleanly: l0="
                            + JSON.stringify(pL0) + " l1=" + JSON.stringify(pL1))
                    root.check(pyrLeft0._connectedFadeLayout.radii.topLeft === expectedPerimCorner
                            && pyrRight0._connectedFadeLayout.radii.topRight === expectedPerimCorner,
                        "tier-0 corner-joined Pyramid popups must match translucent perimeter corner to prevent double-alpha triangle: "
                            + JSON.stringify([pyrLeft0._connectedFadeLayout.radii, pyrRight0._connectedFadeLayout.radii]))
                    root.check(pyrLeft1._connectedFadeLayout.radii.topLeft === 0
                            && pyrLeft1._connectedFadeLayout.radii.topRight === 0
                            && pyrLeft1._connectedFadeLayout.radii.bottomLeft === 0
                            && pyrLeft1._connectedFadeLayout.radii.bottomRight >= 12,
                        "stacked left-joined Pyramid popup must zero top/left corners and keep outer bottomRight rounded: "
                            + JSON.stringify(pyrLeft1._connectedFadeLayout.radii))

                    root.check(wallFader._normalizedTransitionType("wipe") === "crossfade",
                        "power-saver WallpaperCrossfader forces wipe -> crossfade")
                    root.check(wallFader.shaderTransitionRequested === false,
                        "power-saver WallpaperCrossfader disables shader transition")

                    root.summary.powerSaver = {
                        largeFade: largeBody.useFadePresentation,
                        edgeFade: edgeBody.useFadePresentation,
                        islandLiquid: islandBody._islandLiquidAllowed,
                        sdfRecords: surfaceCtrl.records.length,
                        surfacesSettled: surfaceCtrl.surfacesSettled,
                        wallWipeType: wallFader._normalizedTransitionType("wipe"),
                        wallShaderReq: wallFader.shaderTransitionRequested
                    }

                    // Switch to Balanced
                    AbyssRenderPolicy._testProfileOverride = "balanced"
                    root.step = 2
                    runTimer.interval = 260
                    runTimer.start()
                    return
                }
                if (root.step === 2) {
                    root.check(AbyssRenderPolicy.animationProfile === "balanced", "policy profile=balanced")
                    root.check(AbyssRenderPolicy.fadeOnlyAnimations === false, "balanced fadeOnlyAnimations=false")
                    root.check(AbyssRenderPolicy.largeOverlayFadeAnimations === true, "balanced largeOverlayFadeAnimations=true")
                    root.check(AbyssRenderPolicy.screenEdgeSlideAllowed === true, "balanced screenEdgeSlideAllowed=true")
                    root.check(AbyssRenderPolicy.islandLiquidMorphAllowed === true, "balanced islandLiquidMorphAllowed=true")
                    root.check(AbyssRenderPolicy.windowLiquidMorphAllowed === true, "balanced windowLiquidMorphAllowed=true")
                    root.check(AbyssRenderPolicy.wallpaperFadeOnly === false, "balanced wallpaperFadeOnly=false")

                    root.check(largeBody.useFadePresentation === true, "balanced largeBody uses fade")
                    root.check(largeBody.record.fadeSurface === true, "balanced largeBody fadeSurface=true")
                    root.check(largeBody._coldOpenProgressGate === 0.20, "balanced non-wrapper largeBody coldOpenProgressGate=0.20")
                    root.check(wrapperLargeBody._coldOpenProgressGate === 0.05, "balanced wrapper largeBody coldOpenProgressGate=0.05")
                    root.check(edgeBody.useFadePresentation === false, "balanced edgeBody uses slide")
                    root.check(!Boolean(edgeBody.record.fadeSurface), "balanced edgeBody fadeSurface=false")
                    root.check(edgePyramidLargeBody.useFadePresentation === false,
                        "balanced tall Screen Edge pyramid popup must keep slide + SDF weld, never hijack to fade")
                    root.check(islandBody._islandLiquidAllowed === true, "balanced islandBody allows liquid morph")
                    root.check(islandBody.useFadePresentation === false, "balanced islandBody not forced to non-liquid fade")
                    root.check(surfaceCtrl.records.length === 2,
                        "balanced AbyssField SDF should contain edgeBody + edgePyramidLargeBody (2), got " + surfaceCtrl.records.length)
                    root.check(wallFader._normalizedTransitionType("wipe") === "wipe",
                        "balanced WallpaperCrossfader preserves wipe")
                    root.check(wallFader.shaderTransitionRequested === true,
                        "balanced WallpaperCrossfader preserves configured wallfx shader")

                    root.summary.balanced = {
                        largeFade: largeBody.useFadePresentation,
                        edgeFade: edgeBody.useFadePresentation,
                        islandLiquid: islandBody._islandLiquidAllowed,
                        sdfRecords: surfaceCtrl.records.length,
                        wallWipeType: wallFader._normalizedTransitionType("wipe"),
                        wallShaderReq: wallFader.shaderTransitionRequested
                    }

                    // Switch to Performance
                    AbyssRenderPolicy._testProfileOverride = "performance"
                    root.step = 3
                    runTimer.interval = 260
                    runTimer.start()
                    return
                }
                if (root.step === 3) {
                    root.check(AbyssRenderPolicy.animationProfile === "performance", "policy profile=performance")
                    root.check(AbyssRenderPolicy.fadeOnlyAnimations === false, "performance fadeOnlyAnimations=false")
                    root.check(AbyssRenderPolicy.largeOverlayFadeAnimations === false, "performance largeOverlayFadeAnimations=false")
                    root.check(AbyssRenderPolicy.screenEdgeSlideAllowed === true, "performance screenEdgeSlideAllowed=true")
                    root.check(AbyssRenderPolicy.islandLiquidMorphAllowed === true, "performance islandLiquidMorphAllowed=true")
                    root.check(AbyssRenderPolicy.windowLiquidMorphAllowed === true, "performance windowLiquidMorphAllowed=true")
                    root.check(AbyssRenderPolicy.wallpaperFadeOnly === false, "performance wallpaperFadeOnly=false")

                    root.check(largeBody.useFadePresentation === false, "performance largeBody preserves slide")
                    root.check(largeBody._coldOpenProgressGate === 0.60, "performance non-wrapper largeBody preserves coldOpenProgressGate=0.60")
                    root.check(!Boolean(largeBody.record.fadeSurface), "performance largeBody fadeSurface=false")
                    root.check(edgeBody.useFadePresentation === false, "performance edgeBody preserves slide")
                    root.check(edgePyramidLargeBody.useFadePresentation === false, "performance edgePyramidLargeBody preserves slide")
                    root.check(islandBody._islandLiquidAllowed === true, "performance islandBody preserves liquid morph")
                    root.check(surfaceCtrl.records.length === 3,
                        "performance AbyssField SDF should contain largeBody + edgeBody + edgePyramidLargeBody (3), got " + surfaceCtrl.records.length)
                    root.check(wallFader._normalizedTransitionType("wipe") === "wipe",
                        "performance WallpaperCrossfader preserves wipe")
                    root.check(wallFader.shaderTransitionRequested === true,
                        "performance WallpaperCrossfader preserves configured wallfx shader")

                    root.summary.performance = {
                        largeFade: largeBody.useFadePresentation,
                        edgeFade: edgeBody.useFadePresentation,
                        islandLiquid: islandBody._islandLiquidAllowed,
                        sdfRecords: surfaceCtrl.records.length,
                        wallWipeType: wallFader._normalizedTransitionType("wipe"),
                        wallShaderReq: wallFader.shaderTransitionRequested
                    }

                    // Verify manual performance.lowPower overrides Performance profile into power-saver fade-only
                    Config.setNestedValue("performance.lowPower", true)
                    root.step = 4
                    runTimer.interval = 120
                    runTimer.start()
                    return
                }
                if (root.step === 4) {
                    root.check(AbyssRenderPolicy.animationProfile === "power-saver",
                        "manual performance.lowPower must force power-saver even when profile=performance")
                    root.check(AbyssRenderPolicy.fadeOnlyAnimations === true,
                        "manual performance.lowPower enables fadeOnlyAnimations")
                    root.check(largeBody.useFadePresentation === true && edgeBody.useFadePresentation === true,
                        "manual performance.lowPower forces fade on all surfaces")
                    root.check(islandBody._islandLiquidAllowed === false,
                        "manual performance.lowPower disables island liquid morph")

                    // Rapid open/close toggle mid-fade in Power Saver must settle cleanly to 0 with zero stuck input
                    wrapperLargeBody.open = true
                    root.step = 5
                    runTimer.interval = 45
                    runTimer.start()
                    return
                }
                if (root.step === 5) {
                    wrapperLargeBody.open = false
                    root.step = 6
                    runTimer.interval = 260
                    runTimer.start()
                    return
                }
                if (root.step === 6) {
                    root.check(wrapperLargeBody.progress <= 0.001 && !wrapperLargeBody.visualResident,
                        "rapid open/close mid-fade in power-saver must settle cleanly with progress=0")
                    root.check(!wrapperLargeBody.acceptsInput && wrapperLargeBody.inputBounds.width === 0,
                        "rapid open/close mid-fade must release inputBounds cleanly")

                    // Step 7: Bug A test in power-saver — settle Battery first before hovering two-phase Bluetooth mock
                    bugABattery.maxInwardSeen = 0
                    bugABattery.open = true
                    bugABluetooth.open = false
                    bugABluetooth.revealFraction = 0
                    root.step = 7
                    runTimer.interval = 260
                    runTimer.start()
                    return
                }
                if (root.step === 7) {
                    root.check(bugABattery.ready && bugABattery.progress > 0.99 && !bugABattery.stackedInward,
                        "Bug A setup: Battery must settle at tier 0 in power-saver")
                    bugABattery.maxInwardSeen = 0
                    bugABluetooth.open = true
                    // Verify synchronously on frame 0 that unready Bluetooth does NOT publish fallback 390x300 placement
                    root.check(Number(bugABattery.placement?.inward ?? 0) === 0 && bugABattery.maxInwardSeen === 0,
                        "Bug A frame-0: unready generic popup must not displace Battery downward, maxInward=" + bugABattery.maxInwardSeen)
                    root.step = 8
                    runTimer.interval = 380
                    runTimer.start()
                    return
                }
                if (root.step === 8) {
                    root.check(bugABluetooth.ready && bugABluetooth.progress > 0.99,
                        "Bug A power-saver: two-phase Bluetooth generic host must finish revealing")
                    const btSpan = Number(bugABluetooth.record?.span ?? 0)
                    root.check(btSpan > 200 && btSpan < 300,
                        "Bug A power-saver: generic popup must measure compact width (~278), got " + btSpan)
                    root.check(bugABattery.maxInwardSeen === 0 && !bugABattery.stackedInward,
                        "Bug A power-saver: Battery must NEVER jump down even for 1 frame while hovering generic popup, maxInwardSeen="
                            + bugABattery.maxInwardSeen)
                    const btPlacedInward = Number(bugABluetooth.placement?.inward ?? 0)
                    root.check(btPlacedInward > 200,
                        "Bug A power-saver: compact generic popup must stack at tier 1 below Battery, got inward=" + btPlacedInward)
                    root.check(bugABackdropParent.children.length === 2,
                        "Bug A power-saver: Battery + generic popup fade surfaces must both parent into fadeBackdropParent")

                    // Step 9: Bug A in performance profile — verify unready fallback 390x300 also never twitches Battery downward
                    bugABluetooth.open = false
                    bugABluetooth.revealFraction = 0
                    AbyssRenderPolicy._testProfileOverride = "performance"
                    root.step = 9
                    runTimer.interval = 280
                    runTimer.start()
                    return
                }
                if (root.step === 9) {
                    root.check(!bugABluetooth.visualResident, "Bug A perf setup: generic popup retracted cleanly")
                    bugABattery.maxInwardSeen = 0
                    bugABluetooth.open = true
                    root.check(Number(bugABattery.placement?.inward ?? 0) === 0 && bugABattery.maxInwardSeen === 0,
                        "Bug A perf frame-0: unready generic popup must not displace Battery, maxInward=" + bugABattery.maxInwardSeen)
                    root.step = 10
                    runTimer.interval = 380
                    runTimer.start()
                    return
                }
                if (root.step === 10) {
                    root.check(bugABluetooth.ready && bugABluetooth.progress > 0.99,
                        "Bug A perf: two-phase Bluetooth generic host settled")
                    root.check(bugABattery.maxInwardSeen === 0,
                        "Bug A perf: Battery must NEVER receive a 1-frame downward reflow twitch, maxInwardSeen=" + bugABattery.maxInwardSeen)
                    bugABattery.open = false
                    bugABluetooth.open = false
                    bugABluetooth.revealFraction = 0

                    // Step 11: Bug B in power-saver — Battery + Wi-Fi open, then Tailscale starts at externalProgress=0 -> 0.25
                    AbyssRenderPolicy._testProfileOverride = "power-saver"
                    bugBBattery.open = true
                    bugBWifi.open = true
                    root.step = 11
                    runTimer.interval = 260
                    runTimer.start()
                    return
                }
                if (root.step === 11) {
                    root.check(bugBBattery.ready && bugBBattery.progress > 0.99
                            && bugBWifi.ready && bugBWifi.progress > 0.99,
                        "Bug B setup: Battery + Wi-Fi settled in power-saver")
                    root.check(!bugBBattery.stackedInward && bugBWifi.stackedInward,
                        "Bug B setup: Battery at tier 0 and Wi-Fi at tier 1")
                    bugBTailscale.externalProgress = 0
                    bugBTailscale.open = true
                    let visibleCountAtZero = 0
                    for (let i = 0; i < bugBBackdropParent.children.length; ++i) {
                        if (bugBBackdropParent.children[i].visible) visibleCountAtZero++
                    }
                    root.check(bugBTailscale.placement === null && bugBBattery.visualPlacementInward === 0 && visibleCountAtZero === 2,
                        "Bug B frame-0 (progress=0): Tailscale must NOT push Battery/Wi-Fi down into a 1-frame empty hole, batteryInward="
                            + bugBBattery.visualPlacementInward + " visibleCards=" + visibleCountAtZero)

                    // First visible fade frame: peers shift down WITH Tailscale already visible & seam-welded
                    bugBTailscale.externalProgress = 0.25
                    root.check(bugBTailscale._fadePlacementArmed === true,
                        "Bug B frame-1 (progress=0.25): Tailscale arms placement immediately")
                    root.check(bugBTailscale.placement !== null && Number(bugBTailscale.placement.inward ?? 0) === 0,
                        "Bug B frame-1 (progress=0.25): Tailscale claims tier 0 immediately")
                    root.check(bugBBattery.visualPlacementInward > 150 && bugBWifi.visualPlacementInward > bugBBattery.visualPlacementInward,
                        "Bug B frame-1 (progress=0.25): Battery shifts to tier 1 and Wi-Fi to tier 2 synchronously")
                    const tsRect = bugBTailscale._fadeSurfaceRect
                    const batRectB = bugBBattery._fadeSurfaceRect
                    const wifiRectB = bugBWifi._fadeSurfaceRect
                    root.check(Math.abs(batRectB.y - (tsRect.y + tsRect.height)) <= 1.5
                            && Math.abs(wifiRectB.y - (batRectB.y + batRectB.height)) <= 1.5,
                        "Bug B frame-1 (progress=0.25): all 3 tiers touch with <=1.5px gap, ts="
                            + JSON.stringify(tsRect) + " bat=" + JSON.stringify(batRectB) + " wifi=" + JSON.stringify(wifiRectB))
                    root.check(bugBBattery._connectedFadeLayout.radii.topLeft === 0
                            && bugBBattery._connectedFadeLayout.radii.topRight === 0
                            && bugBWifi._connectedFadeLayout.radii.topLeft === 0
                            && bugBWifi._connectedFadeLayout.radii.topRight === 0,
                        "Bug B frame-1 (progress=0.25): Battery & Wi-Fi already weld top corners against Tailscale (zero detached corners)")
                    let visibleCountAtQuarter = 0
                    for (let i = 0; i < bugBBackdropParent.children.length; ++i) {
                        if (bugBBackdropParent.children[i].visible) visibleCountAtQuarter++
                    }
                    root.check(bugBBackdropParent.children.length === 3 && visibleCountAtQuarter === 3,
                        "Bug B frame-1 (progress=0.25): all 3 fade cards including Tailscale visible in fadeBackdropParent, visible="
                            + visibleCountAtQuarter + "/" + bugBBackdropParent.children.length)

                    // Eviction cycle-safety check in power-saver
                    bugBBattery.open = false
                    bugBWifi.open = false
                    bugBTailscale.open = false
                    evictLow.open = true
                    root.step = 12
                    runTimer.interval = 260
                    runTimer.start()
                    return
                }
                if (root.step === 12) {
                    root.check(evictLow.progress > 0.99 && evictLow._fadePlacementArmed === true && evictLow.placementVisible,
                        "Eviction setup: evictLow open and armed in power-saver")
                    evictHigh.open = true
                    root.step = 13
                    runTimer.interval = 260
                    runTimer.start()
                    return
                }
                if (root.step === 13) {
                    root.check(evictHigh.progress > 0.99 && evictHigh.placementVisible,
                        "Eviction: evictHigh became visible")
                    root.check(evictLow.semanticOpen && !evictLow.placementVisible && evictLow._fadePlacementArmed === true,
                        "Eviction: evictLow stays armed while temporarily evicted so it auto-restores cleanly")
                    evictHigh.open = false
                    root.step = 14
                    runTimer.interval = 260
                    runTimer.start()
                    return
                }
                if (root.step === 14) {
                    root.check(!evictHigh.visualResident && evictLow.placementVisible && evictLow.progress > 0.99,
                        "Eviction restore: evictLow restored cleanly once evictHigh closed")
                    evictLow.open = false
                    root.step = 15
                    runTimer.interval = 260
                    runTimer.start()
                    return
                }
                if (root.step === 15) {
                    root.check(evictLow.progress <= 0.001 && !evictLow._fadePlacementArmed,
                        "Eviction close: evictLow disarmed _fadePlacementArmed cleanly on semantic close")

                    AbyssRenderPolicy._testProfileOverride = ""
                    Config.setNestedValue("performance.lowPower", false)
                    console.info("POWER_PROFILE_ANIM_PASS", JSON.stringify({
                        checks: root.checks,
                        summary: root.summary
                    }))
                    Qt.quit()
                }
            } catch (err) {
                console.error("POWER_PROFILE_ANIM_FAIL", String(err))
                Qt.quit()
            }
        }
    }
}
'''
        (folder / "DummyPanel.qml").write_text("import QtQuick\nRectangle { color: '#1d2228' }\n", encoding="utf-8")
        (folder / "DummyDelayedGenericContent.qml").write_text(r'''
import QtQuick
FocusScope {
    id: root
    property string kind: "bluetooth"
    property bool _delayedReady: false
    readonly property bool contentReady: root._delayedReady && inner.item !== null
    readonly property real desiredWidth: inner.item?.implicitWidth || 390
    readonly property real desiredHeight: inner.item?.implicitHeight || 300
    Timer {
        interval: 45
        repeat: false
        running: true
        onTriggered: root._delayedReady = true
    }
    Loader {
        id: inner
        anchors.fill: parent
        active: root._delayedReady
        sourceComponent: Item {
            implicitWidth: 260
            implicitHeight: 330
        }
    }
}
''', encoding="utf-8")
        (folder / "shell.qml").write_text(qml, encoding="utf-8")

        env = os.environ.copy()
        for k in ("WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "NIRI_SOCKET"):
            env.pop(k, None)
        env["QT_QPA_PLATFORM"] = "offscreen"
        env["HOME"] = str(folder / "home")
        env["XDG_CONFIG_HOME"] = str(folder / "home" / ".config")
        env["XDG_CACHE_HOME"] = str(folder / "home" / ".cache")
        env["XDG_STATE_HOME"] = str(folder / "home" / ".local" / "state")
        (folder / "home" / ".config" / "alis").mkdir(parents=True, exist_ok=True)
        (folder / "home" / ".config" / "alis" / "config.json").write_text(
            json.dumps({
                "performance": {
                    "lowPower": True,
                    "reduceAnimations": True,
                    "powerProfileManagedMigrated": True,
                }
            }),
            encoding="utf-8",
        )

        proc = subprocess.run(
            ["qs", "-p", str(folder / "shell.qml")],
            env=env,
            text=True,
            capture_output=True,
            timeout=30,
        )
        combined = (proc.stdout or "") + "\n" + (proc.stderr or "")
        for err_tok in ("POWER_PROFILE_ANIM_FAIL", "Binding loop", "TypeError:", "ReferenceError:"):
            for line in combined.splitlines():
                if err_tok in line:
                    fail(line)
        for line in combined.splitlines():
            if "POWER_PROFILE_ANIM_PASS" in line:
                payload = line.split("POWER_PROFILE_ANIM_PASS", 1)[1].strip()
                return json.loads(payload)
        fail(f"QML harness did not emit PASS/FAIL (rc={proc.returncode}):\n{combined[-2500:]}")
    return {}


def run_niri_fade_preset_test() -> dict:
    backends: list[tuple[str, list[str]]] = [("python", [sys.executable, str(NIRI_CONFIG_PY)])]
    if NATIVE_BIN.is_file() and os.access(NATIVE_BIN, os.X_OK):
        backends.append(("rust", [str(NATIVE_BIN), "niri"]))
    else:
        fail(f"Missing executable Rust binary at {NATIVE_BIN}")

    results = {}
    niri_bin = shutil.which("niri")

    for label, cmd_prefix in backends:
        with tempfile.TemporaryDirectory(prefix=f"alis-niri-fade-{label}-") as td:
            home = Path(td)
            cfg_dir = home / ".config" / "niri"
            (cfg_dir / "config.d").mkdir(parents=True, exist_ok=True)
            (cfg_dir / "config.kdl").write_text('include "config.d/60-animations.kdl"\n', encoding="utf-8")
            (cfg_dir / "config.d" / "60-animations.kdl").write_text(
                "animations {\n    slowdown 1.0\n}\n", encoding="utf-8"
            )

            env = os.environ.copy()
            env["HOME"] = str(home)
            env["XDG_CONFIG_HOME"] = str(home / ".config")
            env.pop("NIRI_SOCKET", None)

            def invoke(*args: str) -> dict:
                res = subprocess.run([*cmd_prefix, *args], env=env, text=True, capture_output=True, timeout=15)
                if res.returncode != 0:
                    fail(f"{label} {args} exited {res.returncode}: {res.stderr} {res.stdout}")
                return json.loads(res.stdout)

            # 1. Switch to fade
            out_fade = invoke("set", "animations", "window-transition", "fade")
            if not out_fade.get("success"):
                fail(f"{label} set fade not ok: {out_fade}")
            anim_fade = invoke("get-animations")
            if anim_fade.get("window_transition") != "fade":
                fail(f"{label} expected window_transition=fade, got {anim_fade}")
            win_open = (anim_fade.get("types") or {}).get("window-open") or {}
            win_close = (anim_fade.get("types") or {}).get("window-close") or {}
            if win_open.get("duration_ms") != 160 or win_close.get("duration_ms") != 140:
                fail(f"{label} unexpected fade durations: {anim_fade}")

            kdl_text = (cfg_dir / "config.d" / "60-animations.kdl").read_text(encoding="utf-8")
            if "/* alis:window-transition=fade */" not in kdl_text:
                fail(f"{label} 60-animations.kdl missing fade marker")

            validated = False
            if niri_bin:
                vres = subprocess.run(
                    [niri_bin, "validate", "-c", str(cfg_dir / "config.kdl")],
                    env=env,
                    text=True,
                    capture_output=True,
                    timeout=10,
                )
                if vres.returncode != 0:
                    fail(f"{label} niri validate failed on fade preset:\n{vres.stderr}\n{kdl_text}")
                validated = True

            # 2. Switch to abyss-liquid
            invoke("set", "animations", "window-transition", "abyss-liquid")
            anim_liq = invoke("get-animations")
            if anim_liq.get("window_transition") != "abyss-liquid":
                fail(f"{label} expected window_transition=abyss-liquid, got {anim_liq}")

            # 3. Switch to standard
            invoke("set", "animations", "window-transition", "standard")
            anim_std = invoke("get-animations")
            if anim_std.get("window_transition") != "standard":
                fail(f"{label} expected window_transition=standard, got {anim_std}")

            results[label] = {
                "fade": anim_fade["window_transition"],
                "abyssLiquid": anim_liq["window_transition"],
                "standard": anim_std["window_transition"],
                "niriValidated": validated,
            }
    return results


def run_niri_service_autoswitch_test() -> dict:
    with tempfile.TemporaryDirectory(prefix="alis-niri-svc-ps-") as td:
        folder = Path(td)
        for entry in ["modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations", "native"]:
            src = ROOT / entry
            if src.exists():
                (folder / entry).symlink_to(src)

        home = folder / "home"
        (home / ".config" / "alis").mkdir(parents=True, exist_ok=True)
        (home / ".config" / "alis" / "config.json").write_text("{}", encoding="utf-8")
        niri_dir = home / ".config" / "niri"
        (niri_dir / "config.d").mkdir(parents=True, exist_ok=True)
        (niri_dir / "config.kdl").write_text('include "config.d/60-animations.kdl"\n', encoding="utf-8")
        (niri_dir / "config.d" / "60-animations.kdl").write_text(
            (ROOT / "defaults" / "niri" / "config.d" / "60-animations.kdl").read_text(encoding="utf-8"),
            encoding="utf-8",
        )

        qml = r'''
import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common

ShellRoot {
    id: root
    property int step: 0
    property int checks: 0
    Component.onCompleted: {
        Quickshell.watchFiles = false
        t.start()
    }
    function check(cond, msg) {
        checks++
        if (!cond) throw new Error(msg)
    }
    Timer {
        id: t
        interval: 120
        repeat: false
        onTriggered: {
            try {
                if (step === 0) {
                    if (!Config.ready || !Persistent.ready) { t.restart(); return }
                    CompositorService.isNiri = true
                    NiriService._testPowerProfileOverride = "performance"
                    NiriService.refreshAnimationState()
                    step = 1
                    t.interval = 350
                    t.start()
                    return
                }
                if (step === 1) {
                    check(NiriService.animationStateLoaded === true, "NiriService loaded animation state")
                    check(NiriService.windowTransitionStyle === "abyss-liquid", "initial style abyss-liquid")
                    NiriService._testPowerProfileOverride = "power-saver"
                    step = 2
                    t.interval = 650
                    t.start()
                    return
                }
                if (step === 2) {
                    check(NiriService.windowTransitionStyle === "fade", "power-saver switched Niri to fade")
                    check(NiriService.powerSaverFadeOverrideActive === true, "powerSaverFadeOverrideActive=true")
                    check(Persistent.states.niri.savedWindowTransition === "abyss-liquid", "savedWindowTransition=abyss-liquid")
                    // Selecting "standard" in Settings while on Power Saver saves preference without fighting fade
                    const handled = NiriService.recordManualWindowTransitionPreference("standard")
                    check(handled === true, "manual standard selection during power-saver handled without KDL fight")
                    check(Persistent.states.niri.savedWindowTransition === "standard", "savedWindowTransition updated to standard")
                    check(NiriService.windowTransitionStyle === "fade", "active KDL remains fade during power-saver")
                    // Leave Power Saver -> must restore saved "standard"
                    NiriService._testPowerProfileOverride = "balanced"
                    step = 3
                    t.interval = 650
                    t.start()
                    return
                }
                if (step === 3) {
                    check(NiriService.windowTransitionStyle === "standard", "balanced restored savedWindowTransition=standard")
                    check(NiriService.powerSaverFadeOverrideActive === false, "powerSaverFadeOverrideActive cleared on balanced")
                    // Re-enter Power Saver, then explicitly choose permanent "fade"
                    NiriService._testPowerProfileOverride = "power-saver"
                    step = 4
                    t.interval = 650
                    t.start()
                    return
                }
                if (step === 4) {
                    check(NiriService.windowTransitionStyle === "fade", "re-entered power-saver -> fade")
                    check(NiriService.powerSaverFadeOverrideActive === true, "override active on re-entry")
                    const handledFade = NiriService.recordManualWindowTransitionPreference("fade")
                    check(handledFade === true, "explicit fade pick handled cleanly")
                    check(Persistent.states.niri.powerSaverFadeOverride === false, "explicit fade clears override permanently")
                    NiriService._testPowerProfileOverride = "performance"
                    step = 5
                    t.interval = 650
                    t.start()
                    return
                }
                if (step === 5) {
                    check(NiriService.windowTransitionStyle === "fade", "explicit manual fade preserved on performance")
                    console.info("NIRI_SVC_PS_PASS", JSON.stringify({ checks: root.checks }))
                    Qt.quit()
                }
            } catch (err) {
                console.error("NIRI_SVC_PS_FAIL", String(err))
                Qt.quit()
            }
        }
    }
}
'''
        (folder / "shell.qml").write_text(qml, encoding="utf-8")
        env = os.environ.copy()
        for k in ("WAYLAND_DISPLAY", "DISPLAY", "HYPRLAND_INSTANCE_SIGNATURE", "NIRI_SOCKET"):
            env.pop(k, None)
        env["QT_QPA_PLATFORM"] = "offscreen"
        env["HOME"] = str(home)
        env["XDG_CONFIG_HOME"] = str(home / ".config")
        env["XDG_CACHE_HOME"] = str(home / ".cache")
        env["XDG_STATE_HOME"] = str(home / ".local" / "state")

        proc = subprocess.run(["qs", "-p", str(folder / "shell.qml")], env=env, text=True, capture_output=True, timeout=30)
        combined = (proc.stdout or "") + "\n" + (proc.stderr or "")
        for line in combined.splitlines():
            if "NIRI_SVC_PS_FAIL" in line:
                fail(line)
            if "NIRI_SVC_PS_PASS" in line:
                return json.loads(line.split("NIRI_SVC_PS_PASS", 1)[1].strip())
        fail(f"NiriService power-saver autoswitch test did not emit PASS/FAIL (rc={proc.returncode}):\n{combined[-2500:]}")
    return {}


def run_real_generic_popup_hover_flicker_test() -> dict:
    with tempfile.TemporaryDirectory(prefix="alis-real-bt-hover-") as td:
        folder = Path(td)
        for entry in ["modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"]:
            src = ROOT / entry
            if src.exists():
                (folder / entry).symlink_to(src)
        (folder / "DummyPanel.qml").write_text("import QtQuick\nRectangle { color: '#1d2228' }\n", encoding="utf-8")
        qml = r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss
import qs.modules.abyss.looks

ShellRoot {
    id: root
    property int checks: 0
    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
    }
    function check(cond, msg) {
        checks++
        if (!cond) throw new Error(msg)
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 1280
        implicitHeight: 720
        color: "#111820"
        Item {
            id: stage
            width: 1280
            height: 720

            Item {
                id: backdropParent
                anchors.fill: parent
                z: -0.5
            }

            AbyssSurfaceController {
                id: ctrl
                outputWidth: stage.width
                outputHeight: stage.height
                presentationItem: stage
                fadeBackdropParent: backdropParent
                edgeInsets: ({ left: 10, top: 28, right: 10, bottom: 10 })
            }

            AbyssBodyHost {
                id: batHost
                anchors.fill: parent
                identity: "styledPopup0"
                controller: ctrl
                edge: "top"
                joinedEdge: "right"
                edgeInsets: ({ left: 10, top: 34, right: 20, bottom: 10 })
                open: true
                animatePresentation: true
                includeEdgeConnection: true
                stackPolicy: "pyramid"
                padding: 9
                span: 370
                depth: 280
                along: stage.width - 370 - 20
                activationOrder: 1
                source: Qt.resolvedUrl("DummyPanel.qml")
                property real maxInwardSeen: 0
                onPlacementChanged: {
                    const cur = Number(placement?.inward ?? 0)
                    if (cur > maxInwardSeen) maxInwardSeen = cur
                }
                onVisualPlacementInwardChanged: {
                    if (visualPlacementInward > maxInwardSeen) maxInwardSeen = visualPlacementInward
                }
            }

            AbyssGenericPopupPresenter {
                id: btPopup
                anchors.fill: parent
                controller: ctrl
                outputName: "REAL-BT-HOVER-QA"
                outputWidth: stage.width
                outputHeight: stage.height
                requestedKind: "bluetooth"
                requestedFallbackEdge: "top"
                requestedAlongCenter: stage.width - 140
                sourceJoinedEdge: "right"
            }
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true
        function run() {
            try {
                tryCompare(Config, "ready", true, 5000)
                for (const profile of ["power-saver", "performance"]) {
                    AbyssRenderPolicy._testProfileOverride = profile
                    btPopup.requestedOpen = false
                    tryVerify(() => !btPopup.resident, 4000)
                    tryVerify(() => batHost.ready && batHost.progress > 0.99 && !batHost.stackedInward, 4000)
                    batHost.maxInwardSeen = 0

                    btPopup.requestedOpen = true
                    root.check(Number(batHost.placement?.inward ?? 0) === 0 && batHost.maxInwardSeen === 0,
                        profile + ": frame-0 unready real Bluetooth must not displace Battery")
                    tryVerify(() => btPopup.ready && btPopup.revealProgress > 0.999, 5000)

                    const btSpan = Number(btPopup.record?.span ?? 0)
                    root.check(btSpan > 200 && btSpan < 300,
                        profile + ": real Bluetooth measured span expected ~278, got " + btSpan)
                    root.check(batHost.maxInwardSeen === 0 && !batHost.stackedInward,
                        profile + ": Battery must NEVER jump down even for 1 frame during real Bluetooth open, maxInwardSeen=" + batHost.maxInwardSeen)
                    const btInward = Number(btPopup.controller?.bodyPlacements?.popup?.inward ?? 0)
                    root.check(btInward > 200,
                        profile + ": real Bluetooth must stack at tier 1 under Battery, inward=" + btInward)
                    const batRect = batHost.record?.content
                    const btRect = btPopup.record?.content
                    root.check(btRect && batRect && btRect.y > (batRect.y + batRect.height),
                        profile + ": real Bluetooth content must sit below Battery")
                    if (profile === "power-saver") {
                        root.check(backdropParent.children.length === 2,
                            "power-saver: Battery + real Bluetooth fade surfaces parented into fadeBackdropParent")
                        const c0 = backdropParent.children[0]
                        const c1 = backdropParent.children[1]
                        const upper = c0.y <= c1.y ? c0 : c1
                        const lower = c0.y <= c1.y ? c1 : c0
                        root.check(upper.visible && lower.visible,
                            "power-saver: both Battery and real Bluetooth fade cards visible")
                        root.check(Math.abs(lower.y - (upper.y + upper.height)) <= 1.5,
                            "power-saver: Battery + real Bluetooth touch cleanly with <=1.5px gap: upper="
                                + upper.y + "+" + upper.height + " lower=" + lower.y)
                        root.check(lower.topLeftRadius === 0 && lower.topRightRadius === 0,
                            "power-saver: stacked real Bluetooth top corners welded cleanly: "
                                + JSON.stringify([lower.topLeftRadius, lower.topRightRadius]))
                    }
                }
                btPopup.requestedOpen = false
                tryVerify(() => !btPopup.resident, 4000)
                AbyssRenderPolicy._testProfileOverride = ""
                console.info("REAL_BT_HOVER_PASS", JSON.stringify({ checks: root.checks }))
            } catch (err) {
                console.error("REAL_BT_HOVER_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }
    Timer { interval: 100; running: true; onTriggered: tc.run() }
}
'''
        (folder / "shell.qml").write_text(qml, encoding="utf-8")
        with private_wayland(folder) as env:
            if env is None:
                return {"skipped": "private_wayland unavailable"}
            config = folder / "config" / "alis"
            config.mkdir(parents=True, exist_ok=True)
            (config / "config.json").write_text((ROOT / "defaults" / "config.json").read_text(), encoding="utf-8")
            proc = run_qs(folder, env, 35)
            combined = (proc.stdout or "") + "\n" + (proc.stderr or "")
            for err_tok in ("REAL_BT_HOVER_FAIL", "Binding loop", "TypeError:", "ReferenceError:"):
                for line in combined.splitlines():
                    if err_tok in line:
                        fail(line)
            if proc.returncode != 0 or "REAL_BT_HOVER_PASS" not in combined:
                fail(f"real Bluetooth hover test failed (rc={proc.returncode}):\n{combined[-2500:]}")
            for line in combined.splitlines():
                if "REAL_BT_HOVER_PASS" in line:
                    return json.loads(line.split("REAL_BT_HOVER_PASS", 1)[1].strip())
    return {}


def main() -> int:
    rt = run_qml_runtime_test()
    real_bt = run_real_generic_popup_hover_flicker_test()
    niri = run_niri_fade_preset_test()
    niri_svc = run_niri_service_autoswitch_test()
    print("POWER_PROFILE_ANIM_ALL_PASS", json.dumps({"runtime": rt, "realBtHover": real_bt, "niri": niri, "niriService": niri_svc}))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
