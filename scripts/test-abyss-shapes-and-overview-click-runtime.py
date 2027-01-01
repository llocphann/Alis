#!/usr/bin/env python3
"""100% Silent/Zero-Focus contract + headless Quickshell runtime verification for:
1. Elimination of Material expressive/scalloped/cookie/clover shapes across
   shared primitives and direct callers (Dark & Light WCAG >= 4.5 contrast +
   centered icon alignment + legacy persisted shape compatibility).
2. Workspace Overview empty-workspace click parity (stays open when
   keepOverviewOpenOnWindowClick is true, closes when false or in Task View,
   and survives Niri dynamic workspace Repeater anchor destruction).
"""
from __future__ import annotations

import argparse
import json
import os
from pathlib import Path
import re
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]
INTERGRATION_ROOT = Path(os.environ.get("ALIS_INTERGRATION_ROOT", str(ROOT.parent / "Alis-Intergration"))).resolve()
COMPANION_ROOT = Path(os.environ.get("ALIS_COMPANION_ROOT", str(ROOT.parent / "Alis-Companion"))).resolve()

BANNED_SHAPE_RE = re.compile(
    r"MaterialShape\.Shape\.(Cookie4Sided|Cookie6Sided|Cookie7Sided|Cookie9Sided|Cookie12Sided|"
    r"Clover4Leaf|Clover8Leaf|Flower|Sunny|VerySunny|Burst|SoftBurst|Boom|SoftBoom|"
    r"Ghostish|Puffy|PuffyDiamond|PixelCircle|PixelTriangle|Bun|ClamShell|Slanted|Fan|Arrow|Gem)\b"
)

OWNED_SHAPE_CLEAN_FILES = [
    "modules/common/widgets/MaterialShapeWrappedMaterialSymbol.qml",
    "modules/common/widgets/MaterialCookie.qml",
    "modules/common/widgets/CookiePlate.qml",
    "modules/common/widgets/MaterialPlaceholderMessage.qml",
    "modules/common/widgets/PagePlaceholder.qml",
    "modules/common/widgets/NotificationAppIcon.qml",
    "modules/dashboard/DashMedia.qml",
    "modules/dashboard/DashGithub.qml",
    "modules/dashboard/DashWeather.qml",
    "modules/overview/SearchBar.qml",
    "modules/sidebarRight/notifications/NotificationList.qml",
    "modules/notificationCenter/NotificationCenterContent.qml",
    "modules/sidebarLeft/AiChat.qml",
    "modules/settings/QuickConfig.qml",
    "modules/settings/ThemesConfig.qml",
    "modules/settings/SettingsFocus.qml",
    "modules/settings/CustomThemeEditor.qml",
    "modules/mediaControls/presets/ExpandingLyricsPlayer.qml",
    "modules/lock/PasswordChars.qml",
    "modules/background/widgets/worldClock/WorldClockWidget.qml",
    "modules/background/widgets/weather/WeatherWidget.qml",
    "modules/background/widgets/systemMonitor/SystemMonitorWidget.qml",
    "modules/background/widgets/newsTicker/NewsTickerWidget.qml",
    "modules/background/widgets/mediaControls/MediaControlsWidget.qml",
    "modules/background/widgets/calendar/CalendarUpcomingWidget.qml",
    "modules/background/widgets/clock/dateIndicator/BubbleDate.qml",
    "modules/background/widgets/CustomImageWidget.qml",
    "modules/background/widgets/DesktopWidgetSettingsBody.qml",
]


def check_static_contracts() -> None:
    for rel in OWNED_SHAPE_CLEAN_FILES:
        src = (ROOT / rel).read_text(encoding="utf-8")
        m = BANNED_SHAPE_RE.search(src)
        assert m is None, f"{rel} still references retired Material shape {m.group(0)}"
        assert "MaterialCookie {" not in src, f"{rel} still instantiates MaterialCookie"

    ms = (ROOT / "modules/common/widgets/MaterialShape.qml").read_text(encoding="utf-8")
    assert "readonly property bool isAbyssRoundedRect:" in ms
    assert "Rectangle {" in ms and "id: abyssFace" in ms
    assert "getCookie4Sided" not in ms and "getClover4Leaf" not in ms and "getSoftBurst" not in ms

    mc = (ROOT / "modules/common/widgets/MaterialCookie.qml").read_text(encoding="utf-8")
    assert "ShapeCanvas" not in mc and "material-shapes.js" not in mc

    cp = (ROOT / "modules/common/widgets/CookiePlate.qml").read_text(encoding="utf-8")
    assert "ShapeCanvas" not in cp and "material-shapes.js" not in cp

    msw = (ROOT / "modules/common/widgets/MaterialShapeWrappedMaterialSymbol.qml").read_text(encoding="utf-8")
    assert "shape: MaterialShape.Shape.Square" in msw
    assert "ColorUtils.ensureReadable(" in msw
    assert "ColorUtils.compositeOver(" in msw
    assert "anchors.centerIn: parent" in msw

    for extra_root in (INTERGRATION_ROOT / "plugins", COMPANION_ROOT / "modules"):
        if not extra_root.exists():
            continue
        for qml_file in sorted(extra_root.rglob("*.qml")):
            txt = qml_file.read_text(encoding="utf-8", errors="replace")
            for forbidden in ("MaterialShape {", "MaterialShapeWrappedMaterialSymbol {", "MaterialCookie {", "CookiePlate {"):
                assert forbidden not in txt, f"{qml_file} unexpectedly uses {forbidden}"

    niri_ov = (ROOT / "modules/overview/OverviewNiriWidget.qml").read_text(encoding="utf-8")
    ws_area = niri_ov.split("id: workspaceArea", 1)[1].split("DropArea {", 1)[0]
    assert "NiriService.switchToWorkspaceById(workspace.workspaceObj.id)" in ws_area
    assert "if (!root.keepOverviewOpenOnWindowClick)" in ws_area
    assert "root.requestPresentationClose()" in ws_area

    bar_ov = (ROOT / "modules/bar/BarWorkspaceOverview.qml").read_text(encoding="utf-8")
    assert "property Item fallbackAnchorItem: null" in bar_ov
    assert "root.anchorItem = root.fallbackAnchorItem ?? button" in bar_ov


def check_headless_runtime(screenshot_dark: Path | None = None, screenshot_light: Path | None = None) -> None:
    compile_targets = [
        "modules/common/widgets/MaterialShape.qml",
        "modules/common/widgets/MaterialShapeWrappedMaterialSymbol.qml",
        "modules/common/widgets/MaterialCookie.qml",
        "modules/common/widgets/CookiePlate.qml",
        "modules/common/widgets/MaterialPlaceholderMessage.qml",
        "modules/common/widgets/PagePlaceholder.qml",
        "modules/common/widgets/NotificationAppIcon.qml",
        "modules/dashboard/DashMedia.qml",
        "modules/dashboard/DashGithub.qml",
        "modules/dashboard/DashWeather.qml",
        "modules/overview/SearchBar.qml",
        "modules/sidebarRight/notifications/NotificationList.qml",
        "modules/notificationCenter/NotificationCenterContent.qml",
        "modules/sidebarLeft/AiChat.qml",
        "modules/settings/QuickConfig.qml",
        "modules/settings/ThemesConfig.qml",
        "modules/settings/SettingsFocus.qml",
        "modules/settings/CustomThemeEditor.qml",
        "modules/mediaControls/presets/ExpandingLyricsPlayer.qml",
        "modules/lock/PasswordChars.qml",
        "modules/background/widgets/worldClock/WorldClockWidget.qml",
        "modules/background/widgets/weather/WeatherWidget.qml",
        "modules/background/widgets/systemMonitor/SystemMonitorWidget.qml",
        "modules/background/widgets/newsTicker/NewsTickerWidget.qml",
        "modules/background/widgets/mediaControls/MediaControlsWidget.qml",
        "modules/background/widgets/calendar/CalendarUpcomingWidget.qml",
        "modules/background/widgets/clock/dateIndicator/BubbleDate.qml",
        "modules/background/widgets/CustomImageWidget.qml",
        "modules/background/widgets/DesktopWidgetSettingsBody.qml",
        "modules/overview/OverviewNiriWidget.qml",
        "modules/overview/OverviewWidget.qml",
        "modules/bar/BarWorkspaceOverview.qml",
        "modules/bar/Workspaces.qml",
        "modules/abyss/content/AbyssOverviewContent.qml",
    ]

    shell_qml = r"""
import QtQuick
import QtQuick.Layouts
import QtTest
import Quickshell
import Quickshell.Services.Notifications
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.bar
import qs.modules.overview
import qs.modules.lock

ShellRoot {
    id: rootShell
    Component.onCompleted: Quickshell.watchFiles = false

    readonly property string shotDark: __SHOT_DARK__
    readonly property string shotLight: __SHOT_LIGHT__

    Window {
        id: hostWin
        visible: true
        width: 1280
        height: 720
        color: Appearance.colors.colLayer0Base

        TestCase {
            id: qtest
            name: "AbyssShapesAndOverview"
            when: false
        }

        Item {
            id: stage
            anchors.fill: parent

            Item {
                id: stableStripAnchor
                width: 160
                height: 40
            }

            BarWorkspaceOverview {
                id: overviewPopup
                fallbackAnchorItem: stableStripAnchor
                dockHovered: false
                barPosition: "top"
            }

            OverviewNiriWidget {
                id: niriOv
                x: 20
                y: 440
                width: 900
                height: 220
                panelWindow: hostWin
                embeddedSurface: true
                presentationActive: true
                taskViewMode: false
                property int closeRequestCount: 0
                onPresentationCloseRequested: closeRequestCount += 1
            }

            OverviewNiriWidget {
                id: niriTaskView
                x: 20
                y: 440
                visible: false
                width: 900
                height: 220
                panelWindow: hostWin
                embeddedSurface: true
                presentationActive: true
                taskViewMode: true
                property int closeRequestCount: 0
                onPresentationCloseRequested: closeRequestCount += 1
            }

            Rectangle {
                id: visualShowcase
                x: 24
                y: 24
                width: 680
                height: 360
                radius: Appearance.rounding.large
                color: Appearance.colors.colLayer1Base

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 20
                    spacing: 16

                    StyledText {
                        text: Appearance.m3colors.darkmode ? "Abyss Shapes Showcase (Dark)" : "Abyss Shapes Showcase (Light)"
                        font.pixelSize: Appearance.font.pixelSize.large
                        font.weight: Font.DemiBold
                        color: Appearance.colors.colOnLayer1
                    }

                    RowLayout {
                        spacing: 18

                        Column {
                            spacing: 6
                            MaterialShapeWrappedMaterialSymbol {
                                id: badgeDefault
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 52
                                height: 52
                                text: "music_note"
                                iconSize: 26
                                padding: 7
                            }
                            StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Media"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }
                        }

                        Column {
                            spacing: 6
                            MaterialShapeWrappedMaterialSymbol {
                                id: badgeLegacyCookie
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 44
                                height: 44
                                shape: MaterialShape.Shape.Cookie4Sided
                                text: "checklist"
                                iconSize: 22
                                padding: 6
                            }
                            StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Legacy Cookie4"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }
                        }

                        Column {
                            spacing: 6
                            MaterialShapeWrappedMaterialSymbol {
                                id: badgeSearchCircle
                                anchors.horizontalCenter: parent.horizontalCenter
                                width: 38
                                height: 38
                                shape: MaterialShape.Shape.Circle
                                text: "search"
                                iconSize: 22
                                padding: 6
                            }
                            StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "SearchBar"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }
                        }

                        Column {
                            spacing: 6
                            NotificationAppIcon {
                                id: urgentNotifProbe
                                anchors.horizontalCenter: parent.horizontalCenter
                                urgency: NotificationUrgency.Critical
                                summary: "Critical battery"
                            }
                            StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Urgent Notif"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }
                        }

                        Column {
                            spacing: 6
                            NotificationAppIcon {
                                id: normalNotifProbe
                                anchors.horizontalCenter: parent.horizontalCenter
                                urgency: NotificationUrgency.Normal
                                summary: "Screenshot saved"
                            }
                            StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Normal Notif"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }
                        }

                        Column {
                            spacing: 6
                            MaterialCookie {
                                id: cookieDialProbe
                                anchors.horizontalCenter: parent.horizontalCenter
                                implicitSize: 48
                                sides: 15
                                color: Appearance.colors.colPrimaryContainer
                            }
                            StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Dial (15)"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }
                        }

                        Column {
                            spacing: 6
                            MaterialCookie {
                                id: cookieSwatchProbe
                                anchors.horizontalCenter: parent.horizontalCenter
                                implicitSize: 28
                                sides: 6
                                color: Appearance.colors.colPrimary
                            }
                            StyledText {
                                anchors.horizontalCenter: parent.horizontalCenter
                                text: "Swatch (6)"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }
                        }
                    }

                    RowLayout {
                        spacing: 16
                        Rectangle {
                            width: 210
                            height: 36
                            radius: 10
                            color: Appearance.colors.colLayer2
                            PasswordChars {
                                id: pwdCharsProbe
                                anchors.fill: parent
                                anchors.margins: 4
                                length: 12
                            }
                        }
                        CookiePlate {
                            id: cookiePlateProbe
                            width: 40
                            height: 40
                            shape: "cookie12"
                            color: Appearance.colors.colSecondaryContainer
                        }
                    }

                    MaterialPlaceholderMessage {
                        Layout.alignment: Qt.AlignHCenter
                        compact: true
                        icon: "notifications_active"
                        text: "All caught up"
                    }
                }
            }
        }
    }

    function fail(msg) {
        console.error("TEST_FAIL:", msg)
        Qt.exit(1)
    }

    function applyPalette(p) {
        Appearance.m3colors.darkmode = p.darkmode
        Appearance.m3colors.m3background = p.bg
        Appearance.m3colors.m3surface = p.bg
        Appearance.m3colors.m3surfaceContainerLow = p.l1
        Appearance.m3colors.m3surfaceContainer = p.l1
        Appearance.m3colors.m3surfaceContainerHigh = p.l2
        Appearance.m3colors.m3onSurface = p.onSurf
        Appearance.m3colors.m3secondaryContainer = p.secCont
        Appearance.m3colors.m3onSecondaryContainer = p.onSecCont
        Appearance.m3colors.m3primaryContainer = p.primCont
        Appearance.m3colors.m3onPrimaryContainer = p.onPrimCont
        Appearance.m3colors.m3primary = p.prim
    }

    readonly property var darkPalette: ({
        name: "dark",
        darkmode: true,
        bg: "#111318", l1: "#191c20", l2: "#22262c",
        onSurf: "#e2e2e9",
        secCont: "#3a2e2c", onSecCont: "#f2dad6",
        primCont: "#244777", onPrimCont: "#d5e3ff",
        prim: "#a7c8ff"
    })
    readonly property var lightBrightPalette: ({
        name: "light-bright",
        darkmode: false,
        bg: "#f8f9ff", l1: "#f0f2f9", l2: "#e4e7ee",
        onSurf: "#191c20",
        secCont: "#dbe2f9", onSecCont: "#141b2c",
        primCont: "#d6e3ff", onPrimCont: "#001b3d",
        prim: "#2a5ea7"
    })
    readonly property var lightInvertedPalette: ({
        name: "light-inverted-tint",
        darkmode: false,
        bg: "#84beb7", l1: "#8fc9c2", l2: "#9cd0c7",
        onSurf: "#0b2421",
        secCont: "#1d3330", onSecCont: "#d8f0ec",
        primCont: "#173c38", onPrimCont: "#d2f5ef",
        prim: "#0f4c45"
    })

    function findAll(rootItem, pred, out) {
        if (!rootItem) return out
        if (pred(rootItem)) out.push(rootItem)
        const kids = rootItem.children || []
        for (let i = 0; i < kids.length; ++i)
            findAll(kids[i], pred, out)
        return out
    }

    Timer {
        interval: 80
        running: true
        repeat: false
        onTriggered: {
            // 1. Compile all modified QML modules with zero errors
            const targets = __COMPILE_TARGETS__
            for (const rel of targets) {
                const comp = Qt.createComponent(Qt.resolvedUrl(rel))
                if (comp.status !== Component.Ready) {
                    rootShell.fail("Compile failed for " + rel + ": " + comp.errorString())
                    return
                }
            }

            // 2. Verify ALL retired scalloped/expressive MaterialShape enum values render as clean Abyss rounded rects
            const msComp = Qt.createComponent(Qt.resolvedUrl("modules/common/widgets/MaterialShape.qml"))
            const retiredEnums = [
                MaterialShape.Shape.Square,
                MaterialShape.Shape.Circle,
                MaterialShape.Shape.Pill,
                MaterialShape.Shape.Cookie4Sided,
                MaterialShape.Shape.Cookie6Sided,
                MaterialShape.Shape.Cookie7Sided,
                MaterialShape.Shape.Cookie9Sided,
                MaterialShape.Shape.Cookie12Sided,
                MaterialShape.Shape.Clover4Leaf,
                MaterialShape.Shape.Clover8Leaf,
                MaterialShape.Shape.Flower,
                MaterialShape.Shape.Sunny,
                MaterialShape.Shape.VerySunny,
                MaterialShape.Shape.Burst,
                MaterialShape.Shape.SoftBurst,
                MaterialShape.Shape.Boom,
                MaterialShape.Shape.SoftBoom,
                MaterialShape.Shape.Ghostish,
                MaterialShape.Shape.Puffy,
                MaterialShape.Shape.PuffyDiamond,
                MaterialShape.Shape.PixelCircle,
                MaterialShape.Shape.PixelTriangle,
                MaterialShape.Shape.Bun,
                MaterialShape.Shape.ClamShell,
                MaterialShape.Shape.Slanted,
                MaterialShape.Shape.Fan,
                MaterialShape.Shape.Arrow,
                MaterialShape.Shape.Gem
            ]
            for (const enumVal of retiredEnums) {
                const obj = msComp.createObject(stage, { shape: enumVal, implicitSize: 48 })
                if (!obj) {
                    rootShell.fail("Failed to instantiate MaterialShape for enum " + enumVal)
                    return
                }
                if (!obj.isAbyssRoundedRect) {
                    rootShell.fail("MaterialShape enum " + enumVal + " did not map to Abyss rounded rect")
                    return
                }
                if (obj.roundedPolygon !== null) {
                    rootShell.fail("MaterialShape enum " + enumVal + " still constructed a RoundedPolygon")
                    return
                }
                const expectCircle = (enumVal === MaterialShape.Shape.Circle || enumVal === MaterialShape.Shape.Pill)
                if (expectCircle && Math.abs(obj.effectiveRadius - 24) > 0.5) {
                    rootShell.fail("Circle/Pill radius mismatch: " + obj.effectiveRadius)
                    return
                }
                if (!expectCircle && !(obj.effectiveRadius >= 10 && obj.effectiveRadius <= 16)) {
                    rootShell.fail("Abyss rounded-square radius out of range for 48px: " + obj.effectiveRadius)
                    return
                }
                obj.destroy()
            }

            // 3. Verify MaterialCookie & CookiePlate Abyss geometry
            if (!cookieDialProbe.isAbyssRoundedRect || Math.abs(cookieDialProbe.effectiveRadius - 24) > 0.5) {
                rootShell.fail("MaterialCookie dial (sides=15, size=48) should be circular, got r=" + cookieDialProbe.effectiveRadius)
                return
            }
            if (!cookieSwatchProbe.isAbyssRoundedRect || cookieSwatchProbe.effectiveRadius >= 14 || cookieSwatchProbe.effectiveRadius < 6) {
                rootShell.fail("MaterialCookie swatch (sides=6, size=28) should be rounded-square, got r=" + cookieSwatchProbe.effectiveRadius)
                return
            }
            if (cookiePlateProbe.radius < 8 || cookiePlateProbe.radius >= 20) {
                rootShell.fail("CookiePlate should be rounded-square, got r=" + cookiePlateProbe.radius)
                return
            }

            // 4. Verify NotificationAppIcon urgent badge is clean Square (not VerySunny/SoftBurst)
            if (urgentNotifProbe.shape !== MaterialShape.Shape.Square || !urgentNotifProbe.isAbyssRoundedRect) {
                rootShell.fail("Urgent NotificationAppIcon must be Abyss Square, got shape=" + urgentNotifProbe.shape)
                return
            }
            if (normalNotifProbe.shape !== MaterialShape.Shape.Circle || !normalNotifProbe.isAbyssRoundedRect) {
                rootShell.fail("Normal NotificationAppIcon must be Circle, got shape=" + normalNotifProbe.shape)
                return
            }

            // 5. Verify badge icon centering + Dark & Light WCAG >= 4.5 contrast
            for (const p of [rootShell.darkPalette, rootShell.lightBrightPalette, rootShell.lightInvertedPalette]) {
                rootShell.applyPalette(p)
                for (const badge of [badgeDefault, badgeLegacyCookie, badgeSearchCircle]) {
                    const bg = ColorUtils.compositeOver(badge.color, Appearance.colors.colLayer1Base)
                    const ratio = ColorUtils.contrastRatio(badge.effectiveSymbolColor, bg)
                    if (ratio < 4.5) {
                        rootShell.fail("Badge contrast < 4.5 in " + p.name + ": ratio=" + ratio.toFixed(2))
                        return
                    }
                    if (!badge.isAbyssRoundedRect) {
                        rootShell.fail("Badge did not render as Abyss rounded rect")
                        return
                    }
                    const syms = rootShell.findAll(badge, item => item && item !== badge && item.hasOwnProperty("iconSize") && item.text === badge.text, [])
                    if (syms.length !== 1) {
                        rootShell.fail("Expected 1 centered MaterialSymbol inside badge, found " + syms.length)
                        return
                    }
                    const sym = syms[0]
                    const cxDiff = Math.abs((sym.x + sym.width / 2) - (badge.width / 2))
                    const cyDiff = Math.abs((sym.y + sym.height / 2) - (badge.height / 2))
                    if (cxDiff > 1.5 || cyDiff > 1.5) {
                        rootShell.fail("Badge icon not centered: dx=" + cxDiff + " dy=" + cyDiff)
                        return
                    }
                }
            }

            // 6. Verify PasswordChars renders clean circular Abyss dots (zero ShapeCanvas)
            const pwdCanvases = rootShell.findAll(pwdCharsProbe, item => item && item.hasOwnProperty("roundedPolygon"), [])
            if (pwdCanvases.length !== 0) {
                rootShell.fail("PasswordChars must not instantiate ShapeCanvas/MaterialShape polygons")
                return
            }

            // 7. Verify legacy CustomImageWidget.shapeForName("Cookie4Sided") maps cleanly to Square
            const ciwComp = Qt.createComponent(Qt.resolvedUrl("modules/background/widgets/CustomImageWidget.qml"))
            const ciw = ciwComp.createObject(stage, {
                visible: false,
                screenWidth: 1920,
                screenHeight: 1080,
                scaledScreenWidth: 1920,
                scaledScreenHeight: 1080,
                wallpaperScale: 1.0
            })
            if (!ciw) {
                rootShell.fail("Failed to instantiate CustomImageWidget")
                return
            }
            if (ciw.shapeForName("Cookie4Sided") !== MaterialShape.Shape.Square
                    || ciw.shapeForName("Clover4Leaf") !== MaterialShape.Shape.Square
                    || ciw.shapeForName("Circle") !== MaterialShape.Shape.Circle) {
                rootShell.fail("CustomImageWidget.shapeForName legacy mapping failed")
                return
            }
            ciw.destroy()

            // 8. Verify Workspace Overview empty-workspace click behavior (Deliverable 2)
            const outName = hostWin.screen ? hostWin.screen.name : ""
            NiriService.allWorkspaces = [
                { id: 101, idx: 1, output: outName, is_active: true, is_focused: true },
                { id: 102, idx: 2, output: outName, is_active: false, is_focused: false },
                { id: 103, idx: 3, output: outName, is_active: false, is_focused: false }
            ]
            NiriService.windows = [
                { id: 501, app_id: "kitty", title: "term", workspace_id: 101, is_focused: true, layout: { pos_in_scrolling_layout: [1, 1] } }
            ]
            Config.setNestedValue("overview.rows", 1)
            Config.setNestedValue("overview.columns", 3)
            Config.setNestedValue("overview.keepOverviewOpenOnWindowClick", true)

            wsClickCheckTimer.start()
        }
    }

    Timer {
        id: wsClickCheckTimer
        interval: 50
        repeat: false
        onTriggered: {
            const wsAreas = rootShell.findAll(niriOv, item =>
                item && item.hasOwnProperty("acceptedButtons")
                    && item.parent && item.parent.hasOwnProperty("workspaceObj"), [])
            if (wsAreas.length < 3) {
                rootShell.fail("Expected >= 3 workspace MouseAreas in OverviewNiriWidget, found " + wsAreas.length)
                return
            }
            const emptyArea2 = wsAreas.find(a => a.parent.workspaceObj && a.parent.workspaceObj.id === 102)
            const emptyArea3 = wsAreas.find(a => a.parent.workspaceObj && a.parent.workspaceObj.id === 103)
            if (!emptyArea2 || !emptyArea3) {
                rootShell.fail("Could not locate empty workspace MouseAreas (102/103)")
                return
            }

            // 8a. Default Workspace Overview popup (keepOverviewOpenOnWindowClick === true):
            // clicking an EMPTY workspace must NOT emit presentationCloseRequested!
            if (niriOv.keepOverviewOpenOnWindowClick !== true) {
                rootShell.fail("Expected niriOv.keepOverviewOpenOnWindowClick === true by default")
                return
            }
            niriOv.closeRequestCount = 0
            qtest.mouseClick(emptyArea2, emptyArea2.width / 2, emptyArea2.height / 2, Qt.LeftButton)
            qtest.mouseClick(emptyArea3, emptyArea3.width / 2, emptyArea3.height / 2, Qt.LeftButton)
            if (niriOv.closeRequestCount !== 0) {
                rootShell.fail("Empty workspace click in Workspace Overview unexpectedly closed popup (count=" + niriOv.closeRequestCount + ")")
                return
            }

            // 8b. When keepOverviewOpenOnWindowClick is explicitly false: empty workspace click DOES close!
            Config.setNestedValue("overview.keepOverviewOpenOnWindowClick", false)
            if (niriOv.keepOverviewOpenOnWindowClick !== false) {
                rootShell.fail("Expected niriOv.keepOverviewOpenOnWindowClick to update to false")
                return
            }
            niriOv.closeRequestCount = 0
            qtest.mouseClick(emptyArea2, emptyArea2.width / 2, emptyArea2.height / 2, Qt.LeftButton)
            if (niriOv.closeRequestCount !== 1) {
                rootShell.fail("Empty workspace click must close when keepOverviewOpenOnWindowClick=false, got count=" + niriOv.closeRequestCount)
                return
            }
            Config.setNestedValue("overview.keepOverviewOpenOnWindowClick", true)

            // 8c. Task View mode (taskViewMode === true): empty workspace click closes Task View
            niriOv.visible = false
            niriTaskView.visible = true
            const tvAreas = rootShell.findAll(niriTaskView, item =>
                item && item.hasOwnProperty("acceptedButtons")
                    && item.parent && item.parent.hasOwnProperty("workspaceObj"), [])
            const tvEmpty2 = tvAreas.find(a => a.parent.workspaceObj && a.parent.workspaceObj.id === 102)
            if (!tvEmpty2) {
                rootShell.fail("Could not locate empty workspace MouseArea in TaskView")
                return
            }
            niriTaskView.closeRequestCount = 0
            qtest.mouseClick(tvEmpty2, tvEmpty2.width / 2, tvEmpty2.height / 2, Qt.LeftButton)
            if (niriTaskView.closeRequestCount !== 1) {
                rootShell.fail("TaskView empty workspace click should close TaskView, got count=" + niriTaskView.closeRequestCount)
                return
            }
            niriTaskView.visible = false
            niriOv.visible = true

            // 8d. BarWorkspaceOverview anchor resilience when dynamic Repeater button is destroyed
            const tempButton = Qt.createQmlObject('import QtQuick; Item { width: 26; height: 40 }', stableStripAnchor)
            overviewPopup.showWorkspace(102, tempButton)
            if (!overviewPopup.previewOpen) {
                rootShell.fail("BarWorkspaceOverview failed to open")
                return
            }
            if (overviewPopup.hoverTarget !== stableStripAnchor) {
                rootShell.fail("BarWorkspaceOverview must use stable fallbackAnchorItem as hoverTarget")
                return
            }
            tempButton.destroy()
            anchorDestroyVerifyTimer.start()
        }
    }

    Timer {
        id: anchorDestroyVerifyTimer
        interval: 30
        repeat: false
        onTriggered: {
            if (!overviewPopup.previewOpen) {
                rootShell.fail("BarWorkspaceOverview closed when ephemeral workspace button was destroyed")
                return
            }
            if (overviewPopup.hoverTarget !== stableStripAnchor) {
                rootShell.fail("BarWorkspaceOverview lost stable fallbackAnchorItem after anchorItem destruction")
                return
            }
            overviewPopup.close()

            if (rootShell.shotDark.length > 0) {
                rootShell.applyPalette(rootShell.darkPalette)
                grabDarkTimer.start()
            } else {
                rootShell.finishPass()
            }
        }
    }

    Timer {
        id: grabDarkTimer
        interval: 120
        repeat: false
        onTriggered: {
            visualShowcase.grabToImage(res => {
                res.saveToFile(rootShell.shotDark)
                if (rootShell.shotLight.length > 0) {
                    rootShell.applyPalette(rootShell.lightBrightPalette)
                    grabLightTimer.start()
                } else {
                    rootShell.finishPass()
                }
            })
        }
    }

    Timer {
        id: grabLightTimer
        interval: 120
        repeat: false
        onTriggered: {
            visualShowcase.grabToImage(res => {
                res.saveToFile(rootShell.shotLight)
                rootShell.finishPass()
            })
        }
    }

    function finishPass() {
        console.info("ABYSS_SHAPES_AND_OVERVIEW_CLICK_RUNTIME_PASS", JSON.stringify({
            compiledModules: __COMPILE_COUNT__,
            niriEmptyClickKeepOpen: true,
            niriEmptyClickCloseWhenDisabled: true,
            taskViewEmptyClickClose: true,
            barOverviewAnchorStable: true
        }))
        Qt.quit()
    }
}
"""
    with tempfile.TemporaryDirectory(prefix="alis-shapes-overview-test-") as tmp:
        folder = Path(tmp)
        for entry in ["services", "modules", "qmldir", "GlobalStates.qml", "assets", "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        rendered_shell = (
            shell_qml
            .replace("__COMPILE_TARGETS__", json.dumps(compile_targets))
            .replace("__COMPILE_COUNT__", str(len(compile_targets)))
            .replace("__SHOT_DARK__", json.dumps(str(screenshot_dark) if screenshot_dark else ""))
            .replace("__SHOT_LIGHT__", json.dumps(str(screenshot_light) if screenshot_light else ""))
        )
        (folder / "shell.qml").write_text(rendered_shell, encoding="utf-8")
        config = folder / "config" / "alis"
        config.mkdir(parents=True, exist_ok=True)
        (config / "config.json").write_text((ROOT / "defaults/config.json").read_text(encoding="utf-8"), encoding="utf-8")
        with private_wayland(folder, isolate_xdg=True) as wl_env:
            if wl_env is None:
                raise SystemExit("Silent virtual Wayland session unavailable")
            env = dict(wl_env)
            env["XDG_CONFIG_HOME"] = str(folder / "config")
            env["XDG_STATE_HOME"] = str(folder / "state")
            env["XDG_CACHE_HOME"] = str(folder / "cache")
            env["XDG_DATA_HOME"] = str(folder / "data")
            # Omit QT_QUICK_BACKEND=software when grabbing images so GL/llvmpipe renders cleanly
            if screenshot_dark or screenshot_light:
                env.pop("QT_QUICK_BACKEND", None)
            res = run_qs(folder, env, timeout=25)
        output = (res.stdout or "") + "\n" + (res.stderr or "")
        if res.returncode != 0 or "ABYSS_SHAPES_AND_OVERVIEW_CLICK_RUNTIME_PASS" not in output:
            print(output)
            raise SystemExit(f"Headless shapes/overview runtime test failed (rc={res.returncode})")
        for bad in ("ReferenceError", "TypeError", "Binding loop", "TEST_FAIL"):
            assert bad not in output, f"Runtime log contained {bad}:\n{output}"


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--screenshot-dark", type=Path, default=None)
    parser.add_argument("--screenshot-light", type=Path, default=None)
    args = parser.parse_args()
    check_static_contracts()
    check_headless_runtime(args.screenshot_dark, args.screenshot_light)
    print("ABYSS_SHAPES_AND_OVERVIEW_CLICK_PASS")


if __name__ == "__main__":
    main()
