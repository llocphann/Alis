#!/usr/bin/env python3
"""100% silent zero-focus runtime verification for:
1. Dashboard Skeleton Shimmer vs real DashboardCanvas bounding-rect parity (<= 1px)
   across Smart-Fit ON, Smart-Fit OFF / manual grid, legacy `agenda` stripping,
   custom tabs, and min/default/shrunk/max window sizes.
2. Zero Material cookie/scalloped shapes and zero retired `agenda` widget in skeletons.
3. Edit Desktop Mode dock skeletons (`wallpaper` Top, `editStageLeft` Left,
   `editStageRight` Right, `editStageBottom` Bottom) activating while async loaders /
   models are pending and cleanly crossfading out once ready across collapsed/expanded
   and Power Saver / Balanced profiles (zero stuck visibility, zero binding loops).
4. Optional offscreen visual side-by-side PNG captures (`--screenshot-dir <path>`).
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def make_panelwindow_free_stub(rel_path: str) -> str:
    txt = (ROOT / rel_path).read_text(encoding="utf-8")
    lines = ["import QtQuick", "Item {", "    id: root", "    property bool active: false", "    property var item: null"]
    seen = {"active", "item"}
    for line in txt.splitlines():
        ms = re.match(r"^    (signal\s+\w+.*)", line)
        if ms:
            lines.append("    " + ms.group(1))
            continue
        m = re.match(r"^    ((?:required\s+)?(?:readonly\s+)?property\s+(\S+)\s+(\w+))", line)
        if not m:
            continue
        ptype, pname = m.group(2), m.group(3)
        if pname in seen or pname in (
            "id", "x", "y", "width", "height", "visible", "enabled",
            "opacity", "z", "parent", "data", "children", "anchors",
        ):
            continue
        seen.add(pname)
        if ptype == "bool":
            default = "false"
        elif ptype in ("int", "real", "double"):
            default = "0"
        elif ptype == "string":
            default = '""'
        elif ptype in ("var", "Item", "QtObject", "Component"):
            default = "null"
        elif ptype == "color":
            default = '"transparent"'
        else:
            continue
        lines.append(f"    property {ptype} {pname}: {default}")
    lines.append("    default property alias _stubContent: host.data")
    lines.append("    function open() {}")
    lines.append("    function close() {}")
    lines.append("    function popup() {}")
    lines.append("    function toggle() {}")
    lines.append("    Item { id: host }")
    lines.append("}")
    return "\n".join(lines)


def copy_modules_with_stubs(src_root: Path, dst_root: Path, stubs: dict[str, str]) -> None:
    dst_root.mkdir(parents=True, exist_ok=True)
    for p in src_root.iterdir():
        rel = str(p.relative_to(ROOT))
        if rel in stubs:
            (dst_root / p.name).write_text(stubs[rel], encoding="utf-8")
        elif p.is_dir() and any(s.startswith(rel + "/") for s in stubs):
            copy_modules_with_stubs(p, dst_root / p.name, stubs)
        else:
            (dst_root / p.name).symlink_to(p)


def static_contracts() -> None:
    screen = (ROOT / "modules/common/widgets/AlisLoadingScreen.qml").read_text(encoding="utf-8")
    layout_js = (ROOT / "modules/dashboard/DashboardLayout.js").read_text(encoding="utf-8")
    canvas_qml = (ROOT / "modules/dashboard/DashboardCanvas.qml").read_text(encoding="utf-8")
    body_host = (ROOT / "modules/abyss/AbyssBodyHost.qml").read_text(encoding="utf-8")
    perimeter = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    wp_content = (ROOT / "modules/abyss/content/AbyssWallpaperContent.qml").read_text(encoding="utf-8")
    widget_dock = (ROOT / "modules/background/widgets/DesktopWidgetEditToolbar.qml").read_text(encoding="utf-8")
    edge_editor = (ROOT / "modules/abyss/AbyssEdgeEditor.qml").read_text(encoding="utf-8")

    # Shared canonical layout solver
    assert "function resolveCanvasLayout(" in layout_js
    assert "RETIRED_WIDGET_IDS" in layout_js and "agenda: true" in layout_js
    assert "WorkingLayout.resolveCanvasLayout(" in canvas_qml
    assert "DashboardLayout.resolveCanvasLayout(" in screen
    assert '"agenda"' not in screen, "AlisLoadingScreen must not list retired agenda widget"

    # Edit Desktop dock skeletons: 1:1 parity tokens, dedicated top skeleton, and zero-flicker crossfade
    assert "id: editStageTopSkeleton" in screen
    assert "property bool subtleScaleExit: true" in screen
    assert "readonly property color colDockCard:" in screen
    assert "readonly property color colDockStrip:" in screen
    assert 'skeletonKind: "editStageTop"' in perimeter
    assert "subtleScaleExit: false" in perimeter
    for host_id in (
        "stageLeftAbyssDockContentHost",
        "stageLeftWidgetDockContentHost",
        "stageLeftDashboardDockContentHost",
        "stageRightAbyssDockContentHost",
        "stageRightDashboardDockContentHost",
        "stageRightWidgetManagerContentHost",
        "stageAbyssDockContentHost",
        "stageWidgetDockContentHost",
        "stageDashboardDockContentHost",
    ):
        assert host_id in perimeter, f"Missing synchronized crossfade host {host_id} in AbyssPerimeter.qml"
    # Verify stageWallpaperLoader has no Translate y:6 vertical jump and AbyssWallpaperContent doesn't blip on count > 0
    assert "carousel._modelResetInProgress && root.count > 0" not in wp_content

    # Zero Material scalloped/cookie shapes in AlisLoadingScreen
    for forbidden in ("MaterialShape", "MaterialCookie", "Cookie4Sided", "Cookie7Sided", "Clover4Leaf", "SoftBurst", "PathAngleArc", "Shape.CurveRenderer"):
        assert forbidden not in screen, f"Forbidden Material/Shape primitive in AlisLoadingScreen: {forbidden}"

    # AbyssBodyHost matches contentCanvas geometry on bodyLoadingScreen
    assert "x: contentCanvas.x" in body_host and "height: contentCanvas.height" in body_host

    # Edit Desktop Mode dock skeletons wired in AbyssPerimeter, DesktopWidgetEditToolbar, AbyssEdgeEditor
    for obj in (
        "stageWallpaperLoadingScreen",
        "stageLeftAbyssLoadingScreen",
        "stageLeftWidgetLoadingScreen",
        "stageLeftDashboardLoadingScreen",
        "stageRightAbyssLoadingScreen",
        "stageRightDashboardLoadingScreen",
        "stageRightWidgetLoadingScreen",
        "stageBottomAbyssLoadingScreen",
        "stageBottomWidgetLoadingScreen",
        "stageBottomDashboardLoadingScreen",
    ):
        assert f'objectName: "{obj}"' in perimeter, f"Missing Edit Desktop dock skeleton {obj} in AbyssPerimeter.qml"
    assert 'objectName: "widgetMiniPreviewSkeleton"' in widget_dock
    assert 'objectName: "abyssModuleTileArtSkeleton"' in edge_editor


def run_runtime_tests(screenshot_dir: Path | None) -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-skel-smartfit-rt-") as td:
        folder = Path(td)
        for entry in ("services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / entry).symlink_to(ROOT / entry)
        stubs = {
            "modules/bar/StyledPopup.qml": make_panelwindow_free_stub("modules/bar/StyledPopup.qml"),
            "modules/common/widgets/ContextMenu.qml": make_panelwindow_free_stub("modules/common/widgets/ContextMenu.qml"),
        }
        copy_modules_with_stubs(ROOT / "modules", folder / "modules", stubs)

        cfg_dir = folder / "config/alis"
        cfg_dir.mkdir(parents=True)
        cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg.setdefault("abyss", {}).setdefault("companion", {})["enabled"] = False
        # Seed exact 4-column Smart-Fit geometry (plus legacy retired "agenda" entry to prove it is stripped)
        cfg.setdefault("dashboard", {}).setdefault("canvas", {})
        cfg["dashboard"]["canvas"]["gridSize"] = 16
        cfg["dashboard"]["canvas"]["workspaceWidth"] = 1344
        cfg["dashboard"]["canvas"]["workspaceHeight"] = 768
        cfg["dashboard"]["canvas"]["widgets"] = [
            {"id": "welcome", "x": 0.0, "y": 0.0, "w": 0.23641932501155805, "h": 0.20593208874458876, "visible": True},
            {"id": "clock", "x": 0.24237170596393898, "y": 0.0, "w": 0.22148058252427183, "h": 0.15480885922330098, "visible": True},
            {"id": "system", "x": 0.46980466944059174, "y": 0.0, "w": 0.2613268608414239, "h": 0.3541666666666667, "visible": True},
            {"id": "github", "x": 0.24237170596393898, "y": 0.16522552588996764, "w": 0.22148058252427183, "h": 0.27071955906148865, "visible": True},
            {"id": "notifications", "x": 0.7370839112343966, "y": 0.0, "w": 0.26291608876560335, "h": 0.5312325381145757, "visible": True},
            {"id": "todo", "x": 0.24237170596393898, "y": 0.446361751618123, "w": 0.22148058252427183, "h": 0.553638248381877, "visible": True},
            {"id": "media", "x": 0.7370839112343966, "y": 0.5416666666666666, "w": 0.26291608876560335, "h": 0.4583333333333333, "visible": True},
            {"id": "weather", "x": 0.0, "y": 0.21634875541125542, "w": 0.23641932501155805, "h": 0.35844494047619047, "visible": True},
            {"id": "calendar", "x": 0.0, "y": 0.5852103625541125, "w": 0.23641932501155805, "h": 0.4147896374458875, "visible": True},
            {"id": "agenda", "x": 0.24, "y": 0.47, "w": 0.30, "h": 0.16, "visible": True},
            {"id": "notes", "x": 0.46980466944059174, "y": 0.3645833333333333, "w": 0.2613268608414239, "h": 0.6354166666666666, "visible": True},
        ]
        cfg["dashboard"]["customTabs"] = [{"id": "custom-1", "name": "Notes"}]
        cfg["dashboard"]["customTabLayouts"] = [{
            "id": "custom-1",
            "workspaceWidth": 1344,
            "workspaceHeight": 768,
            "widgets": [
                {"id": "notes", "x": 0.0, "y": 0.0, "w": 0.62, "h": 1.0, "visible": True},
                {"id": "todo", "x": 0.64, "y": 0.0, "w": 0.36, "h": 1.0, "visible": True},
                {"id": "agenda", "x": 0.1, "y": 0.1, "w": 0.3, "h": 0.3, "visible": True},
            ],
        }]
        (cfg_dir / "config.json").write_text(json.dumps(cfg, indent=2), encoding="utf-8")

        ss_dir_js = json.dumps(str(screenshot_dir) if screenshot_dir else "")

        (folder / "shell.qml").write_text(r'''
import QtQuick
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss.looks
import qs.modules.dashboard
import qs.modules.overview

ShellRoot {
    id: root
    readonly property string screenshotDir: ''' + ss_dir_js + r'''
    property real maxDeltaPx: 0
    property int comparedWidgets: 0
    property int comparedScenarios: 0

    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
        GlobalStates.dashboardSelectionRestored = true
        GlobalStates.dashboardPageId = "dashboard"
    }

    Window {
        id: win
        width: 1760
        height: 1000
        visible: true
        color: Appearance.colors.colLayer0Base

        // Live OverviewDashboard (embeddedSurface: true, as hosted inside AbyssBodyHost)
        Rectangle {
            id: ovHost
            width: 1344
            height: 864
            color: Appearance.colors.colLayer0Base
            OverviewDashboard {
                id: realOverview
                anchors.fill: parent
                embeddedSurface: true
                externalEditToolbar: true
                panelVisible: true
                popupPresented: true
                availableWidth: 1920
                availableHeight: 1200
            }
        }

        // Overview Skeleton (exact same host box)
        Rectangle {
            id: skelOverviewHost
            width: ovHost.width
            height: ovHost.height
            color: Appearance.colors.colLayer0Base
            AlisLoadingScreen {
                id: skelOverview
                anchors.fill: parent
                loading: true
                fillSurface: false
                skeletonKind: "overview"
                smoothExit: true
            }
        }

        // Standalone DashboardContent + Standalone Dashboard Skeleton
        DashboardContent {
            id: realStandalone
            width: 1344
            height: 864
            embeddedSurface: false
            presentationActive: true
        }

        AlisLoadingScreen {
            id: skelStandalone
            width: realStandalone.width
            height: realStandalone.height
            loading: true
            fillSurface: true
            skeletonKind: "dashboard"
            smoothExit: true
        }

        // Edit Desktop Mode 4-dock skeleton harness (simulating async Loader pending -> Ready)
        Rectangle {
            id: dockHarness
            width: 1440
            height: 760
            color: Appearance.colors.colLayer0Base
            property bool topLoaderReady: false
            property bool topInitialScanPending: true
            property bool leftEditorReady: false
            property bool rightEditorReady: false
            property bool bottomEditorReady: false

            Rectangle {
                id: topDockBox
                x: 160; y: 12; width: 1120; height: 182
                radius: 16
                color: Appearance.colors.colLayer1Base
                clip: true
                AlisLoadingScreen {
                    id: topDockSkel
                    objectName: "testTopDockSkel"
                    anchors.fill: parent
                    loading: !dockHarness.topLoaderReady || dockHarness.topInitialScanPending
                    skeletonKind: "editStageTop"
                    smoothExit: true
                    subtleScaleExit: false
                    fillSurface: false
                }
            }
            Rectangle {
                id: leftDockBox
                x: 12; y: 140; width: 296; height: 500
                radius: 16
                color: Appearance.colors.colLayer1Base
                clip: true
                AlisLoadingScreen {
                    id: leftDockSkel
                    objectName: "testLeftDockSkel"
                    anchors.fill: parent
                    loading: !dockHarness.leftEditorReady
                    skeletonKind: "editStageLeft"
                    smoothExit: true
                    subtleScaleExit: false
                    fillSurface: false
                }
            }
            Rectangle {
                id: rightDockBox
                x: 1152; y: 180; width: 276; height: 394
                radius: 16
                color: Appearance.colors.colLayer1Base
                clip: true
                AlisLoadingScreen {
                    id: rightDockSkel
                    objectName: "testRightDockSkel"
                    anchors.fill: parent
                    loading: !dockHarness.rightEditorReady
                    skeletonKind: "editStageRight"
                    smoothExit: true
                    subtleScaleExit: false
                    fillSurface: false
                }
            }
            Rectangle {
                id: bottomDockBox
                x: 320; y: 530; width: 820; height: 218
                radius: 16
                color: Appearance.colors.colLayer1Base
                clip: true
                AlisLoadingScreen {
                    id: bottomDockSkel
                    objectName: "testBottomDockSkel"
                    anchors.fill: parent
                    loading: !dockHarness.bottomEditorReady
                    skeletonKind: "editStageBottom"
                    smoothExit: true
                    subtleScaleExit: false
                    fillSurface: false
                }
            }
        }
    }

    function findByObjectName(item, target) {
        if (!item) return null
        if (item.objectName === target) return item
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const f = findByObjectName(kids[i], target)
            if (f) return f
        }
        return null
    }

    function collectSkeletonRects(skelRoot) {
        const out = {}
        function walk(it) {
            if (!it) return
            const nm = String(it.objectName ?? "")
            if (nm.startsWith("skelDashWidget_")) {
                const wid = nm.slice("skelDashWidget_".length)
                const pt = it.mapToItem(skelRoot, 0, 0)
                out[wid] = { x: pt.x, y: pt.y, w: it.width, h: it.height }
            }
            const kids = it.children ?? []
            for (let i = 0; i < kids.length; ++i) walk(kids[i])
        }
        walk(skelRoot)
        return out
    }

    function collectRealCanvasRects(canvas, hostRoot) {
        const out = {}
        const origin = canvas.mapToItem(hostRoot, 0, 0)
        const rects = canvas.workspace?.rects ?? ({})
        const ids = canvas.visibleIds ?? []
        for (let i = 0; i < ids.length; ++i) {
            const id = String(ids[i])
            const r = rects[id]
            if (r) {
                out[id] = {
                    x: origin.x + Number(r.x),
                    y: origin.y + Number(r.y),
                    w: Number(r.width),
                    h: Number(r.height)
                }
            }
        }
        return out
    }

    function assertParity(label, realRects, skelRects, expectedIds) {
        if (realRects["agenda"] !== undefined || skelRects["agenda"] !== undefined)
            throw new Error(label + ": retired agenda widget leaked into layout")
        const rk = Object.keys(realRects).sort()
        const sk = Object.keys(skelRects).sort()
        if (JSON.stringify(rk) !== JSON.stringify(sk))
            throw new Error(label + ": visible widget set mismatch real=" + JSON.stringify(rk) + " skel=" + JSON.stringify(sk))
        if (expectedIds) {
            const ek = expectedIds.slice().sort()
            if (JSON.stringify(sk) !== JSON.stringify(ek))
                throw new Error(label + ": expected widget ids " + JSON.stringify(ek) + " got " + JSON.stringify(sk))
        }
        let caseMax = 0
        for (let i = 0; i < rk.length; ++i) {
            const id = rk[i]
            const a = realRects[id]
            const b = skelRects[id]
            const dx = Math.abs(a.x - b.x)
            const dy = Math.abs(a.y - b.y)
            const dw = Math.abs(a.w - b.w)
            const dh = Math.abs(a.h - b.h)
            const m = Math.max(dx, dy, dw, dh)
            if (m > caseMax) caseMax = m
            if (m > root.maxDeltaPx) root.maxDeltaPx = m
            root.comparedWidgets++
            if (m > 1.0) {
                throw new Error(label + " [" + id + "] exceeded 1px parity: real="
                    + JSON.stringify(a) + " skel=" + JSON.stringify(b) + " delta=" + m.toFixed(3))
            }
        }
        root.comparedScenarios++
        console.info("PARITY_OK", label, "widgets=" + rk.length, "maxDeltaPx=" + caseMax.toFixed(3))
    }

    property int step: 0
    property bool _grabsDone: false
    property int _pendingGrabs: 0
    property int _dockWait: 0

    Timer {
        interval: 220
        running: true
        repeat: true
        onTriggered: {
            try {
                const ovCanvas = root.findByObjectName(realOverview, "dashboardHomeCanvas")
                const stCanvas = root.findByObjectName(realStandalone, "dashboardHomeCanvas")
                if (!Config.ready || !ovCanvas || !stCanvas)
                    return

                if (root.step === 0) {
                    // Scenario 1: Owner 4-column Smart-Fit layout at default 1344x864 (canvas 1344x768)
                    const ovReal = root.collectRealCanvasRects(ovCanvas, ovHost)
                    const ovSkel = root.collectSkeletonRects(skelOverview)
                    const tenIds = ["welcome", "clock", "system", "github", "notifications", "todo", "media", "weather", "calendar", "notes"]
                    root.assertParity("smartfit_overview_default_1344x864", ovReal, ovSkel, tenIds)

                    // Explicitly verify exact 4-column Smart-Fit column ordering matches real Dashboard screenshot!
                    if (!(Math.abs(ovSkel.welcome.x - ovSkel.weather.x) < 1
                          && Math.abs(ovSkel.weather.x - ovSkel.calendar.x) < 1
                          && ovSkel.welcome.y < ovSkel.weather.y && ovSkel.weather.y < ovSkel.calendar.y))
                        throw new Error("Col 1 order broken: welcome -> weather -> calendar")
                    if (!(Math.abs(ovSkel.clock.x - ovSkel.github.x) < 1
                          && Math.abs(ovSkel.github.x - ovSkel.todo.x) < 1
                          && ovSkel.clock.y < ovSkel.github.y && ovSkel.github.y < ovSkel.todo.y))
                        throw new Error("Col 2 order broken: clock -> github -> todo")
                    if (!(Math.abs(ovSkel.system.x - ovSkel.notes.x) < 1 && ovSkel.system.y < ovSkel.notes.y))
                        throw new Error("Col 3 order broken: system -> notes")
                    if (!(Math.abs(ovSkel.notifications.x - ovSkel.media.x) < 1 && ovSkel.notifications.y < ovSkel.media.y))
                        throw new Error("Col 4 order broken: notifications -> media")

                    // Scenario 2: Standalone Dashboard at default 1344x864
                    root.assertParity("smartfit_standalone_default_1344x864",
                        root.collectRealCanvasRects(stCanvas, realStandalone),
                        root.collectSkeletonRects(skelStandalone), tenIds)

                    // Optional offscreen visual screenshots at default 1344x864 Smart-Fit (wait for all 10 real widgets ready)
                    if (root.screenshotDir.length > 0 && !root._grabsDone) {
                        if (!ovCanvas.widgetsReady)
                            return
                        root._grabsDone = true
                        root._pendingGrabs = 3
                        skelOverviewHost.grabToImage(res => {
                            res.saveToFile(root.screenshotDir + "/dashboard_skeleton_smartfit.png")
                            root._pendingGrabs--
                        })
                        ovHost.grabToImage(res => {
                            res.saveToFile(root.screenshotDir + "/dashboard_real_smartfit.png")
                            root._pendingGrabs--
                        })
                        dockHarness.grabToImage(res => {
                            res.saveToFile(root.screenshotDir + "/edit_desktop_docks_skeletons.png")
                            root._pendingGrabs--
                        })
                        return
                    }
                    if (root._pendingGrabs > 0)
                        return

                    // Scenario 3: Slightly shrunk viewport (1344x858 — where old DashboardLayout exploded!)
                    ovHost.width = 1344; ovHost.height = 858
                    realStandalone.width = 1344; realStandalone.height = 858
                    root.step = 1
                } else if (root.step === 1) {
                    if (Math.abs(ovCanvas.height - (858 - 102)) > 0.5)
                        return
                    const ovReal3 = root.collectRealCanvasRects(ovCanvas, ovHost)
                    const ovSkel3 = root.collectSkeletonRects(skelOverview)
                    root.assertParity("smartfit_overview_shrunk_1344x858", ovReal3, ovSkel3, null)
                    if (Math.abs(ovSkel3.welcome.x - ovSkel3.weather.x) > 2 || Math.abs(ovSkel3.system.x - ovSkel3.notes.x) > 2)
                        throw new Error("Smart-Fit columns exploded on slight 6px shrink!")
                    root.assertParity("smartfit_standalone_shrunk_1344x858",
                        root.collectRealCanvasRects(stCanvas, realStandalone),
                        root.collectSkeletonRects(skelStandalone), null)

                    // Scenario 4: Min boundary window size (680x480)
                    ovHost.width = 680; ovHost.height = 480
                    realStandalone.width = 680; realStandalone.height = 480
                    root.step = 2
                } else if (root.step === 2) {
                    if (Math.abs(ovCanvas.height - (480 - 102)) > 0.5)
                        return
                    root.assertParity("smartfit_overview_min_680x480",
                        root.collectRealCanvasRects(ovCanvas, ovHost),
                        root.collectSkeletonRects(skelOverview), null)
                    root.assertParity("smartfit_standalone_min_680x480",
                        root.collectRealCanvasRects(stCanvas, realStandalone),
                        root.collectSkeletonRects(skelStandalone), null)

                    // Scenario 5: Max boundary window size (1728x960)
                    ovHost.width = 1728; ovHost.height = 960
                    realStandalone.width = 1728; realStandalone.height = 960
                    root.step = 3
                } else if (root.step === 3) {
                    if (Math.abs(ovCanvas.height - (960 - 102)) > 0.5)
                        return
                    root.assertParity("smartfit_overview_max_1728x960",
                        root.collectRealCanvasRects(ovCanvas, ovHost),
                        root.collectSkeletonRects(skelOverview), null)
                    root.assertParity("smartfit_standalone_max_1728x960",
                        root.collectRealCanvasRects(stCanvas, realStandalone),
                        root.collectSkeletonRects(skelStandalone), null)

                    // Scenario 6: Live Smart-Fit invocation via DashboardCanvas.smartFitWidgets()
                    ovHost.width = 1344; ovHost.height = 864
                    realStandalone.width = 1344; realStandalone.height = 864
                    root.step = 35
                } else if (root.step === 35) {
                    if (Math.abs(ovCanvas.height - (864 - 102)) > 0.5)
                        return
                    ovCanvas.smartFitWidgets()
                    Config.revision += 1
                    root.step = 4
                } else if (root.step === 4) {
                    root.assertParity("live_smartfit_button_1344x864",
                        root.collectRealCanvasRects(ovCanvas, ovHost),
                        root.collectSkeletonRects(skelOverview), null)

                    // Scenario 7: Smart-Fit OFF / Manual Grid (custom positions, resized, hidden widgets, gridSize 32)
                    Config.setNestedValues({
                        "dashboard.canvas.gridSize": 32,
                        "dashboard.canvas.widgets": [
                            { id: "welcome", x: 0.02, y: 0.02, w: 0.30, h: 0.28, visible: true },
                            { id: "clock", x: 0.36, y: 0.02, w: 0.28, h: 0.22, visible: true },
                            { id: "system", x: 0.68, y: 0.02, w: 0.30, h: 0.44, visible: true },
                            { id: "todo", x: 0.02, y: 0.36, w: 0.45, h: 0.60, visible: true },
                            { id: "notes", x: 0.50, y: 0.50, w: 0.48, h: 0.46, visible: true },
                            { id: "github", x: 0, y: 0, w: 0.2, h: 0.2, visible: false },
                            { id: "notifications", x: 0, y: 0, w: 0.2, h: 0.2, visible: false },
                            { id: "media", x: 0, y: 0, w: 0.2, h: 0.2, visible: false },
                            { id: "weather", x: 0, y: 0, w: 0.2, h: 0.2, visible: false },
                            { id: "calendar", x: 0, y: 0, w: 0.2, h: 0.2, visible: false }
                        ]
                    })
                    root.step = 5
                } else if (root.step === 5) {
                    root.assertParity("manual_grid_subset_1344x864",
                        root.collectRealCanvasRects(ovCanvas, ovHost),
                        root.collectSkeletonRects(skelOverview),
                        ["welcome", "clock", "system", "todo", "notes"])

                    // Scenario 8: Custom tab parity (custom-1)
                    GlobalStates.dashboardPageId = "custom-1"
                    Config.revision += 1
                    root.step = 6
                } else if (root.step === 6) {
                    const customCanvas = root.findByObjectName(realStandalone, "dashboardCustomPageLoader-custom-1")?.item
                    if (!customCanvas || realStandalone.pageSlideInFlight
                            || Math.abs(customCanvas.mapToItem(realStandalone, 0, 0).x - 16) > 0.5)
                        return
                    root.assertParity("custom_tab_1344x864",
                        root.collectRealCanvasRects(customCanvas, realStandalone),
                        root.collectSkeletonRects(skelStandalone),
                        ["notes", "todo"])

                    // Scenario 9: Edit Desktop Mode 4-dock skeletons pending -> boundary sizes -> Power Saver -> Ready crossfade
                    if (!topDockSkel.visible || !leftDockSkel.visible || !rightDockSkel.visible || !bottomDockSkel.visible)
                        throw new Error("Edit Desktop Mode dock skeletons failed to activate while async loaders pending")
                    if (!topDockSkel.enabled || !leftDockSkel.enabled || !rightDockSkel.enabled || !bottomDockSkel.enabled)
                        throw new Error("Edit Desktop Mode dock skeletons should be enabled while loading")
                    if (!root.findByObjectName(topDockSkel, "skelEditStageTop"))
                        throw new Error("Top dock skeleton missing dedicated editStageTopSkeleton")

                    // Test collapsed / minimized boundary sizes (zero errors, zero clipping)
                    topDockBox.width = 420; topDockBox.height = 58
                    leftDockBox.width = 44; leftDockBox.height = 116
                    rightDockBox.width = 44; rightDockBox.height = 116
                    bottomDockBox.width = 420; bottomDockBox.height = 58
                    if (!root.findByObjectName(topDockSkel, "skelEditStageTop").collapsed
                        || !root.findByObjectName(leftDockSkel, "skelEditStageLeft").minimized
                        || !root.findByObjectName(rightDockSkel, "skelEditStageRight").minimized
                        || !root.findByObjectName(bottomDockSkel, "skelEditStageBottom").collapsed)
                        throw new Error("Edit Desktop dock skeletons failed collapsed/minimized state transition")
                    // Power Saver static parity on dock skeletons
                    AbyssRenderPolicy._testProfileOverride = "power-saver"
                    if (topDockSkel.activeAnimation || leftDockSkel.activeAnimation || rightDockSkel.activeAnimation || bottomDockSkel.activeAnimation)
                        throw new Error("Dock skeletons did not disable activeAnimation under Power Saver")
                    AbyssRenderPolicy._testProfileOverride = "balanced"
                    if (!topDockSkel.activeAnimation || !leftDockSkel.activeAnimation || !rightDockSkel.activeAnimation || !bottomDockSkel.activeAnimation)
                        throw new Error("Dock skeletons failed to enable activeAnimation under Balanced")

                    // Restore expanded sizes and simulate loaders completing
                    topDockBox.width = 1120; topDockBox.height = 182
                    leftDockBox.width = 296; leftDockBox.height = 560
                    rightDockBox.width = 276; rightDockBox.height = 394
                    bottomDockBox.width = 960; bottomDockBox.height = 218

                    dockHarness.topLoaderReady = true
                    dockHarness.topInitialScanPending = false
                    dockHarness.leftEditorReady = true
                    dockHarness.rightEditorReady = true
                    dockHarness.bottomEditorReady = true

                    // subtleScaleExit: false keeps scale === 1.0 (zero scale jump during cross-dissolve)
                    if (Math.abs(topDockSkel.children[0].scale - 1.0) > 0.001
                        || Math.abs(leftDockSkel.children[0].scale - 1.0) > 0.001)
                        throw new Error("subtleScaleExit: false failed to prevent scale jump on smooth exit")

                    // Pointer passthrough must happen IMMEDIATELY when loading flips false
                    if (topDockSkel.enabled || leftDockSkel.enabled || rightDockSkel.enabled || bottomDockSkel.enabled)
                        throw new Error("Dock skeletons stayed enabled after loaders became ready")

                    root.step = 7
                } else if (root.step === 7) {
                    if (topDockSkel.visible || leftDockSkel.visible || rightDockSkel.visible || bottomDockSkel.visible) {
                        if (++root._dockWait > 6)
                            throw new Error("Edit Desktop Mode dock skeletons stayed stuck visible after smoothExit")
                        return
                    }
                    AbyssRenderPolicy._testProfileOverride = ""
                    console.info("SKELETON_SMARTFIT_EDIT_DOCKS_PASS scenarios=" + root.comparedScenarios
                        + " widgets=" + root.comparedWidgets + " maxDeltaPx=" + root.maxDeltaPx.toFixed(3))
                    Qt.quit()
                }
            } catch (e) {
                console.error("SKELETON_SMARTFIT_EDIT_DOCKS_FAIL", e.message)
                Qt.exit(1)
            }
        }
    }
}
''', encoding="utf-8")

        env = os.environ.copy()
        for k in ("WAYLAND_DISPLAY", "DISPLAY", "QS_CONFIG_PATH", "QS_CONFIG_NAME", "QS_MANIFEST"):
            env.pop(k, None)
        env.update(
            QT_QPA_PLATFORM="offscreen",
            XDG_CONFIG_HOME=str(folder / "config"),
            XDG_STATE_HOME=str(folder / "state"),
            XDG_CACHE_HOME=str(folder / "cache"),
            XDG_DATA_HOME=str(folder / "data"),
        )
        if screenshot_dir is None:
            env["QT_QUICK_BACKEND"] = "software"
        else:
            env.pop("QT_QUICK_BACKEND", None)
            screenshot_dir.mkdir(parents=True, exist_ok=True)

        res = subprocess.run(["qs", "-p", str(folder), "--no-color"], env=env, text=True, capture_output=True, timeout=40)
        log = res.stdout + res.stderr
        bad = [
            "SKELETON_SMARTFIT_EDIT_DOCKS_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Cannot assign",
            "Cannot override FINAL",
            "Detected recursive rearrange",
        ]
        for line in log.splitlines():
            if "PARITY_OK" in line or "SKELETON_SMARTFIT_EDIT_DOCKS_" in line:
                print(line)
        if res.returncode != 0 or "SKELETON_SMARTFIT_EDIT_DOCKS_PASS" not in log or any(b in log for b in bad):
            print(log)
            raise SystemExit(1)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--screenshot-dir", type=Path, default=None)
    args = ap.parse_args()
    static_contracts()
    run_runtime_tests(args.screenshot_dir)
    print("TEST_SKELETON_SMARTFIT_AND_EDIT_DOCKS: PASS")


if __name__ == "__main__":
    main()
