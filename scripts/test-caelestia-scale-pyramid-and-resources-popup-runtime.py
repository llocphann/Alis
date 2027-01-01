#!/usr/bin/env python3
"""Silent headless regression + visual verification for:
1. Caelestia preset & Scale modules (edgeWidthAffectsModules) strip-depth symmetry,
   width slider scaling (0/2/8/10/16px), and non-parallel widthRecord morphing.
2. Pyramid Screen Edge Popup simultaneous multi-tier opening (zero foreground overlap
   during rapid multi-tier expansion and inward-push reflow).
3. Redesigned System Monitor Popup (ResourcesPopup.qml): compact vertical layout
   without excessive horizontal void, monochrome Fan icon matching RAM/Thermal/Load,
   manual Fan slider visibility, cold/warm implicit-size invariance, and vacancy elasticity.
"""
from __future__ import annotations

import argparse
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("--capture-dir", type=Path, default=Path("/tmp/alis-caelestia-verify"))
args = parser.parse_args()
CAPTURE_DIR = args.capture_dir.resolve()
CAPTURE_DIR.mkdir(parents=True, exist_ok=True)

helper_spec = importlib.util.spec_from_file_location("alis_native_session", ROOT / "scripts/native_test_session.py")
helper = importlib.util.module_from_spec(helper_spec)
helper_spec.loader.exec_module(helper)
private_wayland, run_qs = helper.private_wayland, helper.run_qs

SHELL_QML = r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.bar
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import "modules/abyss/looks/AbyssLayout.js" as Layout
import "modules/abyss/looks/AbyssLayoutPresets.js" as Presets

ShellRoot {
    id: root
    property int checks: 0
    property var failures: []
    readonly property string captureDir: Quickshell.env("ALIS_VERIFY_CAPTURE_DIR")
    Component.onCompleted: Quickshell.watchFiles = false

    // 1. Scene A: Caelestia preset + AbyssField + AbyssBar (Left edge)
    FloatingWindow {
        id: barWin
        visible: true
        implicitWidth: 1200
        implicitHeight: 900
        color: "#0e1514"

        property bool scaleAffects: true
        property real leftThick: 16

        Item {
            id: barScene
            anchors.fill: parent
            clip: true

            AbyssField {
                id: barField
                anchors.fill: parent
                boundInterior: true
                renderScale: 1
                records: caelBar.deformations
                edgeInsets: Layout.edgeInsetsForModules(
                    caelBar.placements, caelBar.layoutOptions,
                    Appearance.fontSizeScale, AbyssStyle.perimeterThickness,
                    AbyssStyle.barThickness, false)
                cornerWidthInsets: Layout.edgeInsetsForModules(
                    [], caelBar.layoutOptions,
                    Appearance.fontSizeScale, AbyssStyle.perimeterThickness,
                    AbyssStyle.barThickness, false)
                roundZeroCorners: caelBar.layoutOptions.edgeRoundZeroCorners ?? ({})
            }

            AbyssBar {
                id: caelBar
                anchors.fill: parent
                outputName: "CAEL-VERIFY"
                edge: "left"
                draftPlacements: {
                    const cael = Presets.BUILT_IN_PRESETS.find(p => p.id === "builtin-caelestia")
                    return Layout.normalize(cael.modules.placements, "left")
                }
                draftOptions: {
                    const cael = Presets.BUILT_IN_PRESETS.find(p => p.id === "builtin-caelestia")
                    return Object.assign({}, cael.modules, {
                        edgeThickness: 10,
                        barThickness: 48,
                        cornerRadius: 12,
                        edgeThicknesses: Object.assign({}, cael.modules.edgeThicknesses, { left: barWin.leftThick }),
                        edgeWidthAffectsModules: Object.assign({}, cael.modules.edgeWidthAffectsModules, { left: barWin.scaleAffects })
                    })
                }
            }
        }
    }

    // 2. Scene B: Pyramid multi-tier simultaneous open overlap check
    FloatingWindow {
        id: pyrWin
        visible: true
        implicitWidth: 1600
        implicitHeight: 900
        color: "#0e1514"

        Item {
            id: pyrScene
            anchors.fill: parent
            clip: true

            AbyssSurfaceController {
                id: pyrCtrl
                outputName: "PYR-VERIFY"
                outputWidth: pyrScene.width
                outputHeight: pyrScene.height
                edgeInsets: ({ left: 48, right: 10, top: 10, bottom: 10 })
                cornerWidthInsets: ({ left: 10, right: 10, top: 10, bottom: 10 })
                roundZeroCorners: ({})
                connectionSoftness: 16
            }

            AbyssField {
                id: pyrField
                anchors.fill: parent
                boundInterior: true
                renderScale: 1
                records: pyrCtrl.records
                edgeInsets: pyrCtrl.edgeInsets
                cornerWidthInsets: pyrCtrl.cornerWidthInsets
                roundZeroCorners: pyrCtrl.roundZeroCorners
            }

            Rectangle {
                id: cardT0
                parent: tier0Workspaces.contentParent
                anchors.fill: parent
                color: "#223834"
                radius: 12
                Text { anchors.centerIn: parent; text: "TIER 0 WORKSPACES"; color: "#c9f2e3"; font.pixelSize: 18 }
            }
            AbyssBodyHost {
                id: tier0Workspaces
                anchors.fill: parent
                outputName: "PYR-VERIFY"
                identity: "t0_ws"
                controller: pyrCtrl
                edge: "left"
                along: 40
                span: 720
                depth: 300
                padding: 12
                stackPolicy: "pyramid"
                placementCanStackInward: true
                pyramidAnchor: true
                includeEdgeConnection: true
                stableContentSize: true
                edgeInsets: pyrCtrl.edgeInsets
                embeddedItem: cardT0
                property bool wantOpen: false
                open: wantOpen
                externalProgress: pVal
                property real pVal: 0
                Behavior on pVal {
                    enabled: pyrScene.animateOpen
                    NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
                }
            }

            Rectangle {
                id: cardT1
                parent: tier1Weather.contentParent
                anchors.fill: parent
                color: "#263640"
                radius: 12
                Text { anchors.left: parent.left; anchors.leftMargin: 12; anchors.verticalCenter: parent.verticalCenter; text: "TIER 1 WEATHER 31C"; color: "#bfe6ff"; font.pixelSize: 18 }
            }
            AbyssBodyHost {
                id: tier1Weather
                anchors.fill: parent
                outputName: "PYR-VERIFY"
                identity: "t1_weather"
                controller: pyrCtrl
                edge: "left"
                along: 60
                span: 520
                depth: 320
                padding: 12
                stackPolicy: "pyramid"
                placementCanStackInward: true
                pyramidAnchor: true
                includeEdgeConnection: true
                stableContentSize: true
                edgeInsets: pyrCtrl.edgeInsets
                embeddedItem: cardT1
                property bool wantOpen: false
                open: wantOpen
                externalProgress: pVal
                property real pVal: 0
                Behavior on pVal {
                    enabled: pyrScene.animateOpen
                    NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
                }
            }

            Rectangle {
                id: cardT2
                parent: tier2Calendar.contentParent
                anchors.fill: parent
                color: "#362b40"
                radius: 12
                Text { anchors.left: parent.left; anchors.leftMargin: 12; anchors.verticalCenter: parent.verticalCenter; text: "TIER 2 DEC 2026"; color: "#e6d2ff"; font.pixelSize: 18 }
            }
            AbyssBodyHost {
                id: tier2Calendar
                anchors.fill: parent
                outputName: "PYR-VERIFY"
                identity: "t2_calendar"
                controller: pyrCtrl
                edge: "left"
                along: 60
                span: 440
                depth: 280
                padding: 12
                stackPolicy: "pyramid"
                placementCanStackInward: true
                pyramidAnchor: true
                includeEdgeConnection: true
                stableContentSize: true
                edgeInsets: pyrCtrl.edgeInsets
                embeddedItem: cardT2
                property bool wantOpen: false
                open: wantOpen
                externalProgress: pVal
                property real pVal: 0
                Behavior on pVal {
                    enabled: pyrScene.animateOpen
                    NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
                }
            }

            Rectangle {
                id: cardT3
                parent: tier3Resources.contentParent
                anchors.fill: parent
                color: "#3d3326"
                radius: 12
                Text { anchors.left: parent.left; anchors.leftMargin: 12; anchors.verticalCenter: parent.verticalCenter; text: "TIER 3 RAM 10.4GB"; color: "#ffe4b5"; font.pixelSize: 18 }
            }
            AbyssBodyHost {
                id: tier3Resources
                anchors.fill: parent
                outputName: "PYR-VERIFY"
                identity: "t3_resources"
                controller: pyrCtrl
                edge: "left"
                along: 60
                span: 240
                depth: 220
                padding: 12
                stackPolicy: "pyramid"
                placementCanStackInward: true
                pyramidAnchor: true
                includeEdgeConnection: true
                stableContentSize: true
                edgeInsets: pyrCtrl.edgeInsets
                embeddedItem: cardT3
                property bool wantOpen: false
                open: wantOpen
                externalProgress: pVal
                property real pVal: 0
                Behavior on pVal {
                    enabled: pyrScene.animateOpen
                    NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
                }
            }

            property bool animateOpen: true
        }
    }

    // 3. Scene C: Redesigned ResourcesPopup (Vertical Profile ON, Vertical Manual, Horizontal Profile ON)
    FloatingWindow {
        id: resWin
        visible: true
        implicitWidth: 960
        implicitHeight: 540
        color: "#0b1110"

        Item {
            id: resScene
            anchors.fill: parent

            // Vertical (Left bar) - Profile ON
            Rectangle {
                id: vCardAuto
                x: 24; y: 24
                width: resVertAuto.contentItem.implicitWidth + 28
                height: resVertAuto.contentItem.implicitHeight + 28
                radius: 18
                color: Appearance.colors.colLayer0
                border.width: 1
                border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.35)

                Item {
                    id: vHostAuto
                    property string attachedEdge: "left"
                    anchors.fill: parent
                    anchors.margins: 14
                }
            }
            ResourcesPopup {
                id: resVertAuto
                embeddedHost: vHostAuto
                verticalLayout: true
            }

            // Vertical (Left bar) - Manual slider visible (Profile OFF simulated)
            Rectangle {
                id: vCardManual
                x: vCardAuto.x + vCardAuto.width + 24; y: 24
                width: resVertManual.contentItem.implicitWidth + 28
                height: resVertManual.contentItem.implicitHeight + 28
                radius: 18
                color: Appearance.colors.colLayer0
                border.width: 1
                border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.35)

                Item {
                    id: vHostManual
                    property string attachedEdge: "left"
                    anchors.fill: parent
                    anchors.margins: 14
                }
            }
            ResourcesPopup {
                id: resVertManual
                embeddedHost: vHostManual
                verticalLayout: true
            }

            // Horizontal (Top bar)
            Rectangle {
                id: hCard
                x: vCardManual.x + vCardManual.width + 24; y: 24
                width: resHoriz.contentItem.implicitWidth + 28
                height: resHoriz.contentItem.implicitHeight + 28
                radius: 18
                color: Appearance.colors.colLayer0
                border.width: 1
                border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.35)

                Item {
                    id: hHost
                    property string attachedEdge: "top"
                    anchors.fill: parent
                    anchors.margins: 14
                }
            }
            ResourcesPopup {
                id: resHoriz
                embeddedHost: hHost
                verticalLayout: false
            }

            // Vacancy-expanded vertical host (height = 460)
            Item {
                id: vHostExpanded
                property string attachedEdge: "left"
                x: hCard.x; y: hCard.y + hCard.height + 24
                width: 240
                height: 400
                visible: false
            }
            ResourcesPopup {
                id: resVertExpanded
                embeddedHost: vHostExpanded
                verticalLayout: true
            }
        }
    }

    // 4. Scene D: PyramidPopup 2D Tier-1 packing (Resources + Launcher + ActiveWindow)
    // Verifies ActiveWindow ("Desktop / Workspace 3") tucks directly underneath Launcher
    // in tier 1 beside Resources instead of jutting out into a hanging tier 2 column.
    FloatingWindow {
        id: tuckWin
        visible: true
        implicitWidth: 900
        implicitHeight: 540
        color: "#0e1514"

        Item {
            id: tuckScene
            anchors.fill: parent
            clip: true

            AbyssSurfaceController {
                id: tuckCtrl
                outputName: "TUCK-VERIFY"
                outputWidth: tuckScene.width
                outputHeight: tuckScene.height
                edgeInsets: ({ left: 48, right: 10, top: 10, bottom: 10 })
                cornerWidthInsets: ({ left: 10, right: 10, top: 10, bottom: 10 })
                roundZeroCorners: ({})
                connectionSoftness: 16
            }

            AbyssField {
                id: tuckField
                anchors.fill: parent
                boundInterior: true
                renderScale: 1
                records: tuckCtrl.records
                edgeInsets: tuckCtrl.edgeInsets
                cornerWidthInsets: tuckCtrl.cornerWidthInsets
                roundZeroCorners: tuckCtrl.roundZeroCorners
            }

            Rectangle {
                id: tuckResCard
                parent: tuckResHost.contentParent
                anchors.fill: parent
                color: "#1b2c2a"
                radius: 12
                Text { anchors.centerIn: parent; text: "RESOURCES\nRAM / Thermal\nLoad / Fan"; horizontalAlignment: Text.AlignHCenter; color: "#c9f2e3"; font.pixelSize: 15 }
            }
            AbyssBodyHost {
                id: tuckResHost
                anchors.fill: parent
                outputName: "TUCK-VERIFY"
                identity: "tuck_resources"
                controller: tuckCtrl
                edge: "left"
                joinedEdge: "top"
                along: 10
                span: 316
                depth: 216
                padding: 14
                stackPolicy: "pyramid"
                placementCanStackInward: true
                pyramidAnchor: true
                includeEdgeConnection: true
                stableContentSize: true
                edgeInsets: tuckCtrl.edgeInsets
                embeddedItem: tuckResCard
                property bool wantOpen: false
                open: wantOpen
                externalProgress: wantOpen ? 1 : 0
            }

            Rectangle {
                id: tuckLchCard
                parent: tuckLchHost.contentParent
                anchors.fill: parent
                color: "#1d3138"
                radius: 12
                Text { anchors.centerIn: parent; text: "LAUNCHER\nSurface Performance\nWave Preset"; horizontalAlignment: Text.AlignHCenter; color: "#bfe6ff"; font.pixelSize: 14 }
            }
            AbyssBodyHost {
                id: tuckLchHost
                anchors.fill: parent
                outputName: "TUCK-VERIFY"
                identity: "tuck_launcher"
                controller: tuckCtrl
                edge: "left"
                joinedEdge: "top"
                along: 10
                span: 156
                depth: 218
                padding: 14
                stackPolicy: "pyramid"
                placementCanStackInward: true
                pyramidAnchor: true
                includeEdgeConnection: true
                stableContentSize: true
                edgeInsets: tuckCtrl.edgeInsets
                embeddedItem: tuckLchCard
                property bool wantOpen: false
                open: wantOpen
                externalProgress: wantOpen ? 1 : 0
            }

            Rectangle {
                id: tuckAwCard
                parent: tuckAwHost.contentParent
                anchors.fill: parent
                color: "#2c2940"
                radius: 12
                Text { anchors.centerIn: parent; text: "Desktop\nWorkspace 3"; horizontalAlignment: Text.AlignHCenter; color: "#e6d2ff"; font.pixelSize: 14 }
            }
            AbyssBodyHost {
                id: tuckAwHost
                anchors.fill: parent
                outputName: "TUCK-VERIFY"
                identity: "tuck_activeWindow"
                controller: tuckCtrl
                edge: "left"
                along: 139
                span: 72
                depth: 176
                padding: 14
                stackPolicy: "pyramid"
                placementCanStackInward: true
                placementCanShiftLaterally: true
                maxLateralShift: 160
                pyramidAnchor: true
                includeEdgeConnection: true
                stableContentSize: true
                edgeInsets: tuckCtrl.edgeInsets
                embeddedItem: tuckAwCard
                property bool wantOpen: false
                open: wantOpen
                externalProgress: wantOpen ? 1 : 0
            }
        }
    }

    // 5. Scene E: Realistic live parameters (popupPadding=9, softness=24, neckRadius=29)
    // Top-left: Left-edge Resources + Launcher + Workspace (0px surface gap).
    // Bottom-left: Left-edge Resources + Launcher + Workspace (10px backed surface gap).
    // Top-right: Top-edge deeper + shallower symmetric perpendicular junction (0px surface gap).
    FloatingWindow {
        id: seamWin
        visible: true
        implicitWidth: 1120
        implicitHeight: 620
        color: "#0e1514"

        Item {
            id: seamScene
            anchors.fill: parent
            clip: true

            AbyssSurfaceController {
                id: seamCtrl
                outputName: "SEAM-VERIFY"
                outputWidth: seamScene.width
                outputHeight: seamScene.height
                edgeInsets: ({ left: 48, right: 10, top: 44, bottom: 10 })
                cornerWidthInsets: ({ left: 10, right: 10, top: 10, bottom: 10 })
                roundZeroCorners: ({})
                connectionSoftness: 24
            }

            AbyssField {
                id: seamField
                anchors.fill: parent
                boundInterior: true
                renderScale: 1
                records: seamCtrl.records
                edgeInsets: seamCtrl.edgeInsets
                cornerWidthInsets: seamCtrl.cornerWidthInsets
                roundZeroCorners: seamCtrl.roundZeroCorners
            }

            // Top-Left cluster (0px surface gap)
            Rectangle {
                id: slResCard
                parent: slResHost.contentParent
                anchors.fill: parent; color: "#1b2c2a"; radius: 12
                Text { anchors.centerIn: parent; text: "RESOURCES"; color: "#c9f2e3"; font.pixelSize: 13 }
            }
            AbyssBodyHost {
                id: slResHost
                anchors.fill: parent; outputName: "SEAM-VERIFY"; identity: "sl_res"; controller: seamCtrl
                edge: "left"; joinedEdge: "top"; along: 44; span: 230; depth: 196; padding: 9
                stackPolicy: "pyramid"; placementCanStackInward: true; pyramidAnchor: true
                includeEdgeConnection: true; stableContentSize: true; edgeInsets: seamCtrl.edgeInsets
                embeddedItem: slResCard; property bool wantOpen: false; open: wantOpen; externalProgress: wantOpen ? 1 : 0
            }
            Rectangle {
                id: slLchCard
                parent: slLchHost.contentParent
                anchors.fill: parent; color: "#1d3138"; radius: 12
                Text { anchors.centerIn: parent; text: "LAUNCHER"; color: "#bfe6ff"; font.pixelSize: 13 }
            }
            AbyssBodyHost {
                id: slLchHost
                anchors.fill: parent; outputName: "SEAM-VERIFY"; identity: "sl_lch"; controller: seamCtrl
                edge: "left"; joinedEdge: "top"; along: 44; span: 130; depth: 204; padding: 9
                stackPolicy: "pyramid"; placementCanStackInward: true; pyramidAnchor: true
                includeEdgeConnection: true; stableContentSize: true; edgeInsets: seamCtrl.edgeInsets
                embeddedItem: slLchCard; property bool wantOpen: false; open: wantOpen; externalProgress: wantOpen ? 1 : 0
            }
            Rectangle {
                id: slAwCard
                parent: slAwHost.contentParent
                anchors.fill: parent; color: "#2c2940"; radius: 12
                Text { anchors.centerIn: parent; text: "Workspace 3 (0px)"; color: "#e6d2ff"; font.pixelSize: 12 }
            }
            AbyssBodyHost {
                id: slAwHost
                anchors.fill: parent; outputName: "SEAM-VERIFY"; identity: "sl_aw"; controller: seamCtrl
                edge: "left"; along: 148; span: 56; depth: 148; padding: 9
                stackPolicy: "pyramid"; placementCanStackInward: true; placementCanShiftLaterally: true; maxLateralShift: 160
                pyramidAnchor: true; includeEdgeConnection: true; stableContentSize: true; edgeInsets: seamCtrl.edgeInsets
                embeddedItem: slAwCard; property bool wantOpen: false; open: wantOpen; externalProgress: wantOpen ? 1 : 0
            }

            // Bottom-Left cluster (10px backed surface gap)
            Rectangle {
                id: sblResCard
                parent: sblResHost.contentParent
                anchors.fill: parent; color: "#1b2c2a"; radius: 12
                Text { anchors.centerIn: parent; text: "RESOURCES\n(10px backed)"; horizontalAlignment: Text.AlignHCenter; color: "#c9f2e3"; font.pixelSize: 13 }
            }
            AbyssBodyHost {
                id: sblResHost
                anchors.fill: parent; outputName: "SEAM-VERIFY"; identity: "sbl_res"; controller: seamCtrl
                edge: "left"; along: 340; span: 230; depth: 196; padding: 9
                stackPolicy: "pyramid"; placementCanStackInward: true; pyramidAnchor: true
                includeEdgeConnection: true; stableContentSize: true; edgeInsets: seamCtrl.edgeInsets
                embeddedItem: sblResCard; property bool wantOpen: false; open: wantOpen; externalProgress: wantOpen ? 1 : 0
            }
            Rectangle {
                id: sblLchCard
                parent: sblLchHost.contentParent
                anchors.fill: parent; color: "#1d3138"; radius: 12
                Text { anchors.centerIn: parent; text: "LAUNCHER"; color: "#bfe6ff"; font.pixelSize: 13 }
            }
            AbyssBodyHost {
                id: sblLchHost
                anchors.fill: parent; outputName: "SEAM-VERIFY"; identity: "sbl_lch"; controller: seamCtrl
                edge: "left"; along: 340; span: 120; depth: 204; padding: 9
                stackPolicy: "pyramid"; placementCanStackInward: true; pyramidAnchor: true
                includeEdgeConnection: true; stableContentSize: true; edgeInsets: seamCtrl.edgeInsets
                embeddedItem: sblLchCard; property bool wantOpen: false; open: wantOpen; externalProgress: wantOpen ? 1 : 0
            }
            Rectangle {
                id: sblAwCard
                parent: sblAwHost.contentParent
                anchors.fill: parent; color: "#2c2940"; radius: 12
                Text { anchors.centerIn: parent; text: "Workspace (10px)"; color: "#e6d2ff"; font.pixelSize: 12 }
            }
            AbyssBodyHost {
                id: sblAwHost
                anchors.fill: parent; outputName: "SEAM-VERIFY"; identity: "sbl_aw"; controller: seamCtrl
                edge: "left"; along: 470; span: 56; depth: 148; padding: 9
                stackPolicy: "pyramid"; placementCanStackInward: true; placementCanShiftLaterally: true; maxLateralShift: 160
                pyramidAnchor: true; includeEdgeConnection: true; stableContentSize: true; edgeInsets: seamCtrl.edgeInsets
                embeddedItem: sblAwCard; property bool wantOpen: false; open: wantOpen; externalProgress: wantOpen ? 1 : 0
            }

            // Top-Right cluster (Top edge: deeper left + shallower right, 0px surface gap)
            Rectangle {
                id: stResCard
                parent: stResHost.contentParent
                anchors.fill: parent; color: "#1b2c2a"; radius: 12
                Text { anchors.centerIn: parent; text: "TOP BACK"; color: "#c9f2e3"; font.pixelSize: 12 }
            }
            AbyssBodyHost {
                id: stResHost
                anchors.fill: parent; outputName: "SEAM-VERIFY"; identity: "st_res"; controller: seamCtrl
                edge: "top"; along: 620; span: 380; depth: 110; padding: 9
                stackPolicy: "pyramid"; placementCanStackInward: true; pyramidAnchor: true
                includeEdgeConnection: true; stableContentSize: true; edgeInsets: seamCtrl.edgeInsets
                embeddedItem: stResCard; property bool wantOpen: false; open: wantOpen; externalProgress: wantOpen ? 1 : 0
            }
            Rectangle {
                id: stLchCard
                parent: stLchHost.contentParent
                anchors.fill: parent; color: "#1d3138"; radius: 12
                Text { anchors.centerIn: parent; text: "TOP DEEP"; color: "#bfe6ff"; font.pixelSize: 12 }
            }
            AbyssBodyHost {
                id: stLchHost
                anchors.fill: parent; outputName: "SEAM-VERIFY"; identity: "st_lch"; controller: seamCtrl
                edge: "top"; along: 620; span: 200; depth: 130; padding: 9
                stackPolicy: "pyramid"; placementCanStackInward: true; pyramidAnchor: true
                includeEdgeConnection: true; stableContentSize: true; edgeInsets: seamCtrl.edgeInsets
                embeddedItem: stLchCard; property bool wantOpen: false; open: wantOpen; externalProgress: wantOpen ? 1 : 0
            }
            Rectangle {
                id: stAwCard
                parent: stAwHost.contentParent
                anchors.fill: parent; color: "#2c2940"; radius: 12
                Text { anchors.centerIn: parent; text: "Workspace"; color: "#e6d2ff"; font.pixelSize: 12 }
            }
            AbyssBodyHost {
                id: stAwHost
                anchors.fill: parent; outputName: "SEAM-VERIFY"; identity: "st_aw"; controller: seamCtrl
                edge: "top"; along: 820; span: 130; depth: 76; padding: 9
                stackPolicy: "pyramid"; placementCanStackInward: true; placementCanShiftLaterally: true; maxLateralShift: 160
                pyramidAnchor: true; includeEdgeConnection: true; stableContentSize: true; edgeInsets: seamCtrl.edgeInsets
                embeddedItem: stAwCard; property bool wantOpen: false; open: wantOpen; externalProgress: wantOpen ? 1 : 0
            }
        }
    }

    TestCase {
        id: test
        when: false
        optional: true

        function check(cond, msg) {
            root.checks++
            if (!cond) root.failures = root.failures.concat([msg])
            return !!cond
        }
        function close(a, b, tol = 0.75) { return Math.abs(a - b) <= tol }
        function grab(item, filename) {
            let done = false
            check(item.grabToImage(res => {
                check(res.saveToFile(root.captureDir + "/" + filename), "save " + filename)
                done = true
            }), "grab " + filename)
            tryVerify(() => done, 4000)
        }
        function findContentFrame(host) {
            // Find child Item with clip === true and contentCanvas inside
            for (let i = 0; i < host.children.length; ++i) {
                const c = host.children[i]
                if (c && c.clip === true && c.visible !== undefined) return c
                if (c && c.children) {
                    for (let j = 0; j < c.children.length; ++j) {
                        const gc = c.children[j]
                        if (gc && gc.clip === true && gc.children && gc.children.length > 0) return gc
                    }
                }
            }
            return null
        }
        function sceneBox(item) {
            const pt = item.mapToItem(pyrScene, 0, 0)
            return { x: pt.x, y: pt.y, w: item.width, h: item.height }
        }

        function run() {
            try {
                tryCompare(Config, "ready", true, 6000)
                Config.setNestedValues({
                    "panelFamily": "abyss",
                    "abyss.perimeter.thickness": 10,
                    "performance.reduceAnimations": false
                })
                tryVerify(() => barField.ready && pyrField.ready && tuckField.ready && seamField.ready, 6000)
                wait(150)

                // --- PART 1: Caelestia preset & Scale modules width symmetry ---
                const cael = Presets.BUILT_IN_PRESETS.find(p => p.id === "builtin-caelestia")
                check(cael.modules.edgeSizes.left === 1, "Caelestia edgeSizes.left must be 1, got " + cael.modules.edgeSizes.left)
                check(cael.modules.edgeThicknesses.left === 16, "Caelestia edgeThicknesses.left must be 16, got " + cael.modules.edgeThicknesses.left)
                check(cael.modules.edgeWidthAffectsModules.bottom === false, "Caelestia edgeWidthAffectsModules.bottom must be false")
                const su = cael.modules.placements.find(p => p.id === "shellUpdate")
                check(su && su.rotation === 270, "Caelestia shellUpdate rotation must be 270, got " + su?.rotation)

                // 1a. Default 16px Scale ON
                barWin.scaleAffects = true; barWin.leftThick = 16
                wait(260)
                const clk16 = caelBar.itemForId("clock")
                check(clk16 !== null && clk16.visible, "Caelestia 16px clock visible")
                check(close(barField.edgeInsets.left, 48, 1), "Caelestia 16px paintLeft=48, got " + barField.edgeInsets.left)
                check(close(clk16.width, 32 * Appearance.fontSizeScale, 1), "Caelestia 16px clock width=32, got " + clk16.width)
                check(close(clk16.x, 8, 0.5) && close(barField.edgeInsets.left - clk16.x - clk16.width, 8, 1),
                    "Caelestia 16px clock centered 8/8: x=" + clk16.x + " w=" + clk16.width + " inset=" + barField.edgeInsets.left)
                grab(barScene, "01_caelestia_16px_scale_on.png")

                // 1b. Toggle Scale OFF at 16px -> NO size jump!
                barWin.scaleAffects = false
                wait(320)
                check(clk16.visible && close(clk16.width, 32 * Appearance.fontSizeScale, 1),
                    "Caelestia Scale OFF retains 32px width without jump, got " + clk16.width)
                grab(barScene, "02_caelestia_16px_scale_off.png")

                // 1c. Video scenario: 10px Scale ON -> bar shrinks to 36px, clock centered 8/8 (NOT 48px with 20px void!)
                barWin.leftThick = 10; barWin.scaleAffects = true
                wait(320)
                const expect10W = 32 * Appearance.fontSizeScale * (10 / 16)
                const expect10Bar = expect10W + 16
                check(close(barField.edgeInsets.left, expect10Bar, 1),
                    "Caelestia 10px Scale ON bar shrinks to " + expect10Bar + ", got " + barField.edgeInsets.left)
                check(close(clk16.width, expect10W, 1), "Caelestia 10px clock width=" + expect10W + ", got " + clk16.width)
                check(close(clk16.x, 8, 0.5) && close(barField.edgeInsets.left - clk16.x - clk16.width, 8, 1),
                    "Caelestia 10px clock centered 8/8: x=" + clk16.x + " w=" + clk16.width + " inset=" + barField.edgeInsets.left)
                grab(barScene, "03_caelestia_10px_scale_on.png")

                // 1d. Video scenario: 2px Scale ON -> bar shrinks to 20px (NOT 48px black slab!)
                barWin.leftThick = 2; barWin.scaleAffects = true
                wait(120)
                const expect2W = 32 * Appearance.fontSizeScale * (2 / 16)
                const expect2Bar = expect2W + 16
                check(close(barField.edgeInsets.left, expect2Bar, 1),
                    "Caelestia 2px Scale ON bar shrinks to " + expect2Bar + ", got " + barField.edgeInsets.left)
                check(close(barField.edgeInsets.left - clk16.x - clk16.width, 8, 1),
                    "Caelestia 2px clock centered 8/8: inset=" + barField.edgeInsets.left)
                grab(barScene, "04_caelestia_2px_scale_on.png")

                // 1e. 0px Scale ON -> hidden cleanly
                barWin.leftThick = 0; barWin.scaleAffects = true
                wait(100)
                check(barField.edgeInsets.left === 0 && !clk16.visible, "Caelestia 0px Scale ON hides inherited modules")

                // --- PART 2: Pyramid simultaneous 4-tier open overlap test ---
                // Simulate rapid sweep (smaller/higher-tier opens slightly before or alongside larger lower-tier)
                tier2Calendar.wantOpen = true; tier2Calendar.pVal = 1
                wait(35)
                tier1Weather.wantOpen = true; tier1Weather.pVal = 1
                wait(35)
                tier3Resources.wantOpen = true; tier3Resources.pVal = 1
                wait(35)
                tier0Workspaces.wantOpen = true; tier0Workspaces.pVal = 1

                const hosts = [tier0Workspaces, tier1Weather, tier2Calendar, tier3Resources]
                let capturedMid = false
                let maxOverlapPx = 0
                for (let step = 0; step < 30; ++step) {
                    wait(16)
                    // Check every pair (lower inward vs higher inward) for foreground overlap
                    for (let i = 0; i < hosts.length; ++i) {
                        for (let j = 0; j < hosts.length; ++j) {
                            if (i === j) continue
                            const a = hosts[i], b = hosts[j]
                            const aIn = Number(a.visualPlacement?.inward ?? 0)
                            const bIn = Number(b.visualPlacement?.inward ?? 0)
                            if (!(aIn < bIn - 0.5)) continue
                            if (a.progress <= 0.01 || b.progress <= 0.01) continue
                            const aSurf = a.record?.surface
                            const bFrame = findContentFrame(b)
                            if (!aSurf || !(aSurf.width > 0) || !bFrame || !bFrame.visible || bFrame.width <= 0.5) continue
                            const bBox = sceneBox(bFrame)
                            const aRight = aSurf.x + aSurf.width
                            const overlap = aRight - bBox.x
                            if (overlap > maxOverlapPx) maxOverlapPx = overlap
                            check(overlap <= 1.5,
                                "Step " + step + ": higher tier " + b.identity + " contentFrame.x=" + bBox.x.toFixed(1)
                                + " overlapped lower tier " + a.identity + " surface.right=" + aRight.toFixed(1)
                                + " by " + overlap.toFixed(1) + "px")
                        }
                    }
                    if (!capturedMid && tier0Workspaces.progress > 0.35 && tier0Workspaces.progress < 0.85) {
                        grab(pyrScene, "05_pyramid_midflight_open.png")
                        capturedMid = true
                    }
                }
                wait(200)
                grab(pyrScene, "06_pyramid_settled_open.png")
                console.info("PYRAMID_MAX_OVERLAP_PX", maxOverlapPx.toFixed(2))

                // --- PART 3: Redesigned ResourcesPopup visual & structural checks ---
                ResourceUsage.memoryTotal = 30.0 * 1024 * 1024
                ResourceUsage.memoryUsed = 10.4 * 1024 * 1024
                ResourceUsage.cpuTemp = 42
                ResourceUsage.gpuTemp = 39
                ResourceUsage.cpuUsage = 0.03
                ResourceUsage.gpuUsage = 0.17
                // Configure auto vs manual fan states
                Config.setNestedValue("powerProfiles.fanControl.enabled", true)
                wait(80)
                const autoW = resVertAuto.contentItem.implicitWidth
                const autoH = resVertAuto.contentItem.implicitHeight
                check(autoW >= 180 && autoW <= 220,
                    "Vertical ResourcesPopup width must be compact (180..220), got " + autoW)
                check(autoH > 150 && autoH < 340,
                    "Vertical ResourcesPopup height reasonable, got " + autoH)

                // Verify monochrome Fan icon (no colPrimary accent!)
                function findSymbols(item, out) {
                    if (!item) return
                    if (item.text === "mode_fan" && item.iconSize !== undefined) out.push(item)
                    const ch = item.children || []
                    for (let i = 0; i < ch.length; ++i) findSymbols(ch[i], out)
                }
                const fanIcons = []
                findSymbols(resVertAuto.contentItem, fanIcons)
                findSymbols(resHoriz.contentItem, fanIcons)
                check(fanIcons.length >= 2, "Found mode_fan icons: " + fanIcons.length)
                for (let fi = 0; fi < fanIcons.length; ++fi) {
                    const ic = fanIcons[fi]
                    check(String(ic.color) === String(Appearance.colors.colOnSurfaceVariant),
                        "Fan icon must be monochrome colOnSurfaceVariant (" + Appearance.colors.colOnSurfaceVariant + "), got " + ic.color)
                    check(ic.fill === 0, "Fan icon fill must be 0 to match section header icons, got " + ic.fill)
                }

                // Capture with Profile ON for vCardAuto & hCard, then flip Profile OFF for vCardManual capture
                grab(vCardAuto, "07_resources_vertical_profile_on.png")
                grab(hCard, "08_resources_horizontal_profile_on.png")
                Config.setNestedValue("powerProfiles.fanControl.enabled", false)
                wait(80)
                check(resVertManual.contentItem.implicitWidth === autoW,
                    "Toggling Profile OFF must not widen vertical popup: " + resVertManual.contentItem.implicitWidth + " vs " + autoW)
                grab(vCardManual, "09_resources_vertical_manual.png")
                grab(hCard, "10_resources_horizontal_manual.png")
                Config.setNestedValue("powerProfiles.fanControl.enabled", true)
                wait(40)

                // Vacancy vertical elasticity contract (mirrors test-abyss-vacancy-multitier-runtime.py)
                vHostExpanded.visible = true
                wait(40)
                const vGrid = resVertExpanded.contentItem.children[0]
                const vDiv = resVertExpanded.contentItem.children[1]
                const vFan = resVertExpanded.contentItem.children[2]
                check(Math.abs(vGrid.y) < 1, "Expanded vertical grid top-anchored: y=" + vGrid.y)
                check(Math.abs(vFan.y - (vDiv.y + vDiv.height) - 9) <= 2,
                    "Expanded vertical divider attached above fan section: gap=" + (vFan.y - (vDiv.y + vDiv.height)))
                check(Math.abs((vFan.y + vFan.height) - 400) <= 2,
                    "Expanded vertical fan section bottom-anchored: bottom=" + (vFan.y + vFan.height))

                // --- PART 4: PyramidPopup 2D Tier-1 packing (Workspace under Launcher) ---
                tuckResHost.wantOpen = true
                tuckLchHost.wantOpen = true
                tuckAwHost.wantOpen = true
                wait(260)
                const pRes = tuckCtrl.bodyPlacements["tuck_resources"]
                const pLch = tuckCtrl.bodyPlacements["tuck_launcher"]
                const pAw = tuckCtrl.bodyPlacements["tuck_activeWindow"]
                check(!!pRes && pRes.visible && pRes.inward === 0,
                    "Tuck: Resources owns tier 0, got " + JSON.stringify(pRes))
                check(!!pLch && pLch.visible && pLch.inward > 150,
                    "Tuck: Launcher owns tier 1, got " + JSON.stringify(pLch))
                check(!!pAw && pAw.visible && Math.abs(pAw.inward - pLch.inward) <= 1.0,
                    "Tuck: ActiveWindow must pack in tier 1 directly below Launcher (inward=" + pLch?.inward
                    + "), NOT tier 2! Got inward=" + pAw?.inward)
                check(pAw.content.y >= pLch.content.y + pLch.content.height + 10,
                    "Tuck: ActiveWindow must sit cleanly below Launcher: aw.y=" + pAw?.content?.y
                    + " lch.bottom=" + (pLch ? pLch.content.y + pLch.content.height : -1))
                check(pAw.content.y + pAw.content.height <= pRes.content.y + pRes.content.height + 1,
                    "Tuck: ActiveWindow must stay backed by Resources span")
                grab(tuckScene, "11_pyramid_tuck_under_launcher.png")

                // --- PART 5: Live-parameter perpendicular seam weld (0px, 10px backed, Top edge) ---
                Config.setNestedValue("abyss.surface.softness", 24)
                slResHost.wantOpen = true; slLchHost.wantOpen = true; slAwHost.wantOpen = true
                sblResHost.wantOpen = true; sblLchHost.wantOpen = true; sblAwHost.wantOpen = true
                stResHost.wantOpen = true; stLchHost.wantOpen = true; stAwHost.wantOpen = true
                wait(280)
                const slL = seamCtrl.bodyPlacements["sl_lch"]
                const slA = seamCtrl.bodyPlacements["sl_aw"]
                const sblL = seamCtrl.bodyPlacements["sbl_lch"]
                const sblA = seamCtrl.bodyPlacements["sbl_aw"]
                const stL = seamCtrl.bodyPlacements["st_lch"]
                const stA = seamCtrl.bodyPlacements["st_aw"]
                check(slA && slL && Math.abs(slA.inward - slL.inward) <= 1, "SceneE 0px left tuck tier-1")
                check(sblA && sblL && Math.abs(sblA.inward - sblL.inward) <= 1, "SceneE 10px backed left tuck tier-1")
                check(stA && stL && Math.abs(stA.inward - stL.inward) <= 1, "SceneE 0px top tuck tier-1")
                // Verify trimCoplanarOverlap extended shallower slAw, sblAw, stAw inside their deeper peer seam
                const recs = seamCtrl.records
                const rSlAw = slAwHost.record
                check(rSlAw && recs.some(r => r.edge === "left" && r.surface.y < slAwHost.record.surface.y - 20 && r.surface.height > slAwHost.record.surface.height + 20),
                    "SceneE 0px left shallow peer surface extended upward into Launcher for perpendicular fillet")
                check(sblAwHost.record && recs.some(r => r.edge === "left" && r.surface.y < sblAwHost.record.surface.y - 20 && r.surface.height > sblAwHost.record.surface.height + 20),
                    "SceneE 10px backed left shallow peer surface extended upward into Launcher for perpendicular fillet")
                check(recs.some(r => r.edge === "top" && r.surface.x < stAwHost.record.surface.x - 20 && r.surface.width > stAwHost.record.surface.width + 20),
                    "SceneE 0px top shallow peer surface extended leftward into Launcher for perpendicular fillet")
                grab(seamScene, "12_pyramid_live_perpendicular_cases.png")

                if (root.failures.length > 0) {
                    console.error("CAELESTIA_VERIFY_FAIL", root.failures.length, JSON.stringify(root.failures))
                } else {
                    console.info("CAELESTIA_VERIFY_PASS", root.checks, "checks")
                }
            } catch (e) {
                console.error("CAELESTIA_VERIFY_FAIL", e.message, e.stack)
            }
            Qt.quit()
        }
    }

    Timer { interval: 100; running: true; onTriggered: test.run() }
}
'''

with tempfile.TemporaryDirectory(prefix="alis-cael-verify-") as tmp:
    folder = Path(tmp)
    for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
        (folder / entry).symlink_to(ROOT / entry)
    (folder / "shell.qml").write_text(SHELL_QML)
    cfg_dir = folder / "config/alis"
    cfg_dir.mkdir(parents=True)
    data = json.loads((ROOT / "defaults/config.json").read_text())
    data["panelFamily"] = "abyss"
    data["abyss"]["companion"]["enabled"] = False
    data["abyss"]["spectrum"]["enabled"] = False
    data["abyss"]["waves"]["enabled"] = False
    (cfg_dir / "config.json").write_text(json.dumps(data))
    with private_wayland(folder, capture_focus=False) as env:
        if env is None:
            raise SystemExit("SKIP: requires private Wayland")
        env["ALIS_VERIFY_CAPTURE_DIR"] = str(CAPTURE_DIR)
        res = run_qs(folder, env, timeout=90)
    print(res.stdout)
    bad = ["CAELESTIA_VERIFY_FAIL", "TypeError:", "ReferenceError:", "Binding loop", "Unable to assign"]
    ok = res.returncode == 0 and "CAELESTIA_VERIFY_PASS" in res.stdout and not any(t in res.stdout for t in bad)
    if not ok:
        sys.exit(1)


def test_perpendicular_seam_sdf_and_fade_matrix() -> None:
    geom_src = (ROOT / "modules/abyss/looks/AbyssGeometry.js").read_text(encoding="utf-8").replace(".pragma library", "")
    node_js = geom_src + r"""
const assert = require("node:assert/strict");

function sdfUnionRects(rects, px, py, defaultR = 29, softness = 24) {
    let d = Infinity;
    for (const rc of rects) {
        if (!rc || !rc.surface || rc.surface.width <= 0 || rc.surface.height <= 0) continue;
        const s = rc.surface;
        const r = Number.isFinite(Number(rc.radius)) ? Number(rc.radius) : defaultR;
        const b = roundedDistance(px, py, s, r);
        d = smoothUnion(d, b, softness);
    }
    return d;
}

function solveContour(rects, edge, tCoord, outerLo, outerHi, scanFromLow, defaultR = 29, softness = 24) {
    // Trace desktop-facing boundary crossing: scan inward from desktop toward edge.
    const horiz = edge === "top" || edge === "bottom";
    const f = pos => {
        const px = horiz ? tCoord : pos;
        const py = horiz ? pos : tCoord;
        return sdfUnionRects(rects, px, py, defaultR, softness);
    };
    const step = scanFromLow ? 1 : -1;
    const start = scanFromLow ? outerLo : outerHi;
    const limit = scanFromLow ? outerHi : outerLo;
    for (let pos = start; scanFromLow ? pos <= limit : pos >= limit; pos += step) {
        if (f(pos) <= 0) {
            let a = pos - step, b = pos;
            for (let it = 0; it < 22; it++) {
                const m = 0.5 * (a + b);
                if (f(m) <= 0) b = m;
                else a = m;
            }
            return b;
        }
    }
    return NaN;
}

const SOFT = 24, R = 29;
let unitChecks = 0;

// 1. All 4 edges x (shallow after deep, shallow before deep) x (gap=0, gap=-10, backed gap=10, backed gap=18)
for (const edge of ["left", "right", "top", "bottom"]) {
    const horiz = edge === "top" || edge === "bottom";
    const inv = edge === "right" || edge === "bottom";
    const O = 1000;
    for (const order of ["after", "before"]) {
        for (const mode of ["gap0", "overlap10", "backed10", "backed18"]) {
            const backed = mode.startsWith("backed");
            const gap = mode === "gap0" ? 0 : mode === "overlap10" ? -10 : mode === "backed10" ? 10 : 18;
            function mkSurf(t0, t1, cw, id) {
                const c0 = inv ? (O + 50 - cw) : -50;
                const s = horiz
                    ? { x: t0, y: c0, width: t1 - t0, height: cw }
                    : { x: c0, y: t0, width: cw, height: t1 - t0 };
                return { edge, id, surface: s };
            }
            const recs = [];
            if (backed) recs.push(mkSurf(50, 420, 296, "back"));
            const deepT0 = order === "after" ? 50 : 250;
            const deepT1 = order === "after" ? 210 : 410;
            const shT0 = order === "after" ? (deepT1 + gap) : (deepT0 - gap - 90);
            const shT1 = order === "after" ? (shT0 + 90) : (deepT0 - gap);
            recs.push(mkSurf(deepT0, deepT1, 500, "deep"));
            recs.push(mkSurf(shT0, shT1, 410, "shallow"));

            const out = trimCoplanarOverlap(recs, SOFT, R);
            const shWall = inv ? (O + 50 - 410) : (-50 + 410);
            const juncStart = order === "after" ? (deepT1 - 12) : (shT1 - 4);
            const juncEnd = order === "after" ? (shT0 + 35) : (deepT0 + 12);
            // Sample straight into shallow popup seam: contour must stay >= shWall (never pinch inward!)
            for (let t = juncStart; t <= juncEnd; t += 4) {
                const c = solveContour(out, edge, t, -60, O + 60, inv, R, SOFT);
                assert(Number.isFinite(c), `missing contour on ${edge}/${order}/${mode} at t=${t}`);
                if (!inv) {
                    assert(c >= shWall - 0.15,
                        `Pinch on ${edge}/${order}/${mode} at t=${t}: c=${c.toFixed(2)} < shWall=${shWall}`);
                } else {
                    assert(c <= shWall + 0.15,
                        `Pinch on ${edge}/${order}/${mode} at t=${t}: c=${c.toFixed(2)} > shWall=${shWall}`);
                }
                unitChecks++;
            }
            // Check far corner straight edge of deep body stays crisp (no bulge > 0.25px)
            const farT = order === "after" ? deepT0 + R : deepT1 - R;
            const deepWall = inv ? (O + 50 - 500) : (-50 + 500);
            const cFar = solveContour(out, edge, farT, -60, O + 60, inv, R, SOFT);
            assert(Math.abs(cFar - deepWall) < 0.25,
                `Far corner bulge on ${edge}/${order}/${mode}: ${cFar.toFixed(2)} vs ${deepWall}`);
            unitChecks++;
        }
    }
}

// 2. Genuinely separated unbacked Tier-0 peers (gap=24 & gap=40) MUST NOT weld
for (const gap of [24, 40]) {
    const a = { edge: "left", surface: { x: -50, y: 60, width: 320, height: 140 } };
    const b = { edge: "left", surface: { x: -50, y: 200 + gap, width: 280, height: 80 } };
    const out = trimCoplanarOverlap([a, b], SOFT, R);
    assert.equal(out[1].surface.y, 200 + gap, `Separated unbacked gap=${gap} must not weld`);
    unitChecks++;
}

// 3. Equal-depth 2- and 3-popup merges -> single merged surface, zero pinch/bulge
{
    const a = { edge: "left", surface: { x: -50, y: 50, width: 350, height: 100 } };
    const b = { edge: "left", surface: { x: -50, y: 150, width: 350, height: 90 } };
    const c = { edge: "left", surface: { x: -50, y: 245, width: 350, height: 80 } };
    const out = trimCoplanarOverlap([a, b, c], SOFT, R);
    const active = out.filter(r => r.surface.width > 0 && r.surface.height > 0);
    assert.equal(active.length, 1, "3 equal-depth coplanar peers should merge into 1");
    assert.equal(active[0].surface.y, 50);
    assert.equal(active[0].surface.height, 275);
    unitChecks++;
}

// 4. 3-popup staircase (A > B > C) & Sandwich (A1 > B < A2)
{
    const a = { edge: "left", surface: { x: -50, y: 40, width: 520, height: 120 } };
    const b = { edge: "left", surface: { x: -50, y: 160, width: 420, height: 100 } };
    const c = { edge: "left", surface: { x: -50, y: 260, width: 320, height: 90 } };
    const st = trimCoplanarOverlap([a, b, c], SOFT, R);
    assert(st[1].surface.y < 140, "Staircase B extends into A");
    assert(st[2].surface.y < 240, "Staircase C extends into B");
    const cBC = solveContour(st, "left", 260, -60, 600, false, R, SOFT);
    assert(cBC >= 270 - 0.15, `Staircase B->C junction must not pinch: ${cBC}`);

    const topA = { edge: "left", surface: { x: -50, y: 40, width: 480, height: 100 } };
    const midB = { edge: "left", surface: { x: -50, y: 140, width: 360, height: 90 } };
    const botA = { edge: "left", surface: { x: -50, y: 230, width: 480, height: 100 } };
    const sw = trimCoplanarOverlap([topA, midB, botA], SOFT, R);
    assert(sw[1].surface.y < 120 && sw[1].surface.y + sw[1].surface.height > 250,
        "Sandwich midB extends into both topA and botA");
    unitChecks += 3;
}

// 5. Cross-edge perpendicular L-junctions (all 4 corners)
for (const [wEdge, mEdge, wSurf, mSurf, checkPt] of [
    ["left", "top", { x: -50, y: -50, width: 250, height: 350 }, { x: 200, y: -50, width: 180, height: 140 }, [200, 90]],
    ["right", "top", { x: 800, y: -50, width: 250, height: 350 }, { x: 620, y: -50, width: 180, height: 140 }, [800, 90]],
    ["left", "bottom", { x: -50, y: 300, width: 250, height: 350 }, { x: 200, y: 510, width: 180, height: 140 }, [200, 510]],
    ["right", "bottom", { x: 800, y: 300, width: 250, height: 350 }, { x: 620, y: 510, width: 180, height: 140 }, [800, 510]],
]) {
    const out = trimCoplanarOverlap([{ edge: wEdge, surface: wSurf }, { edge: mEdge, surface: mSurf }], SOFT, R);
    const d = sdfUnionRects(out, checkPt[0], checkPt[1], R, SOFT);
    assert(d < -5, `Cross-edge ${wEdge}+${mEdge} corner must weld deeply without notch: d=${d}`);
    unitChecks++;
}

// 6. Crossover continuity across delta = 2..15px -> smooth contour without overshoot spike
for (let aRight = 350; aRight <= 370; aRight += 2) {
    const res = { edge: "left", surface: { x: -50, y: -50, width: 296, height: 362 } };
    const a = { edge: "left", surface: { x: -50, y: -50, width: aRight + 50, height: 211 } };
    const b = { edge: "left", surface: { x: -50, y: 161, width: 410, height: 64 } };
    const out = trimCoplanarOverlap([res, a, b], SOFT, R);
    const wallMin = Math.min(aRight, 360);
    const c161 = solveContour(out, "left", 161, -60, 420, false, R, SOFT);
    assert(c161 >= wallMin - 0.15 && c161 <= Math.max(aRight, 360) + 1.5,
        `Crossover continuity out of bounds at aRight=${aRight}: c161=${c161}`);
    unitChecks++;
}

// 7. connectedFadeSurface Pass C matrix (all 4 edges, translucent & opaque, 0px & 10px backed gaps)
const fadeIn = { left: 48, right: 48, top: 44, bottom: 44 };
for (const overlap of [0, 1]) {
    for (const gap of [0, 10]) {
        // Left edge stacked Tier-1 pair (Resources supports Launcher + Workspace)
        const lLch = { x: 246, y: 44, width: 210, height: 140 };
        const lAw = { x: 246, y: 184 + gap, width: 160, height: 64 };
        const lBack = { x: 48, y: 44, width: 198, height: 320 };
        const rLch = connectedFadeSurface(lLch, "left", true, [], [lBack, lAw], 20, overlap, fadeIn, 1200, 800, 24);
        const rAw = connectedFadeSurface(lAw, "left", true, [], [lBack, lLch], 20, overlap, fadeIn, 1200, 800, 24);
        const expectY = 184 - overlap;
        assert(Math.abs(rAw.rect.y - expectY) < 0.01,
            `Left Pass C overlap=${overlap} gap=${gap}: aw.y=${rAw.rect.y} != ${expectY}`);
        assert(rAw.radii.topLeft === 0 && rAw.radii.topRight === 0,
            `Left Pass C top corners must be 0: ${JSON.stringify(rAw.radii)}`);
        assert(rLch.radii.bottomLeft === 0,
            `Left Pass C deeper peer outer corner must be 0: ${JSON.stringify(rLch.radii)}`);

        // Equal-depth Top pair: earlier peer keeps exact width, later peer snaps left cleanly (0 double-alpha for overlap=0)
        const tA = { x: 100, y: 44, width: 180, height: 130 };
        const tB = { x: 280 + gap, y: 44, width: 150, height: 130 };
        const rtA = connectedFadeSurface(tA, "top", false, [], [tB], 20, overlap, fadeIn, 1200, 800, 18);
        const rtB = connectedFadeSurface(tB, "top", false, [], [tA], 20, overlap, fadeIn, 1200, 800, 18);
        assert(Math.abs(rtA.rect.x + rtA.rect.width - 280) < 0.01, "Equal-depth earlier peer width invariant");
        assert(Math.abs(rtB.rect.x - (280 - overlap)) < 0.01, "Equal-depth later peer snaps to earlier peer");
        assert(rtA.radii.bottomRight === 0 && rtB.radii.bottomLeft === 0, "Equal-depth inner seam corners 0");

        // Shallower BEFORE deeper on Bottom & Right
        const bSh = { x: 100, y: 650, width: 140, height: 90 };
        const bDp = { x: 240 + gap, y: 590, width: 180, height: 150 };
        const rbSh = connectedFadeSurface(bSh, "bottom", false, [], [bDp], 20, overlap, fadeIn, 1200, 800, 18);
        assert(Math.abs((rbSh.rect.x + rbSh.rect.width) - (240 + gap + overlap)) < 0.01,
            `Bottom shallower-before-deeper end=${rbSh.rect.x + rbSh.rect.width}`);
        assert(rbSh.radii.topRight === 0 && rbSh.radii.bottomRight === 0);

        const rSh = { x: 1020, y: 100, width: 120, height: 80 };
        const rDp = { x: 960, y: 180 + gap, width: 180, height: 150 };
        const rrSh = connectedFadeSurface(rSh, "right", false, [], [rDp], 20, overlap, fadeIn, 1200, 800, 18);
        assert(Math.abs((rrSh.rect.y + rrSh.rect.height) - (180 + gap + overlap)) < 0.01,
            `Right shallower-before-deeper end=${rrSh.rect.y + rrSh.rect.height}`);
        assert(rrSh.radii.bottomLeft === 0 && rrSh.radii.bottomRight === 0);
        unitChecks += 4;
    }
}

console.log("PERPENDICULAR_SEAM_MATRIX_PASS checks=" + unitChecks);
"""
    res = subprocess.run(["node", "-e", node_js], capture_output=True, text=True, check=False)
    print(res.stdout.strip())
    if res.returncode != 0 or "PERPENDICULAR_SEAM_MATRIX_PASS" not in res.stdout:
        sys.stderr.write(res.stderr)
        raise SystemExit(1)


test_perpendicular_seam_sdf_and_fade_matrix()
if not ok:
    sys.exit(1)
