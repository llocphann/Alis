#!/usr/bin/env python3
"""Silent offscreen Quickshell runtime verification for AlisLoadingScreen,
gear-free SettingsPageLoadingOverlay, immediate AbyssBodyHost loading reveal,
Escape focus/input while loading, and single-spinner AbyssNexusContent continuity.
"""
import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

# Static contract checks on AbyssPerimeter Escape / keyboardFocus while loading
perimeter = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
for host_id in ("dashboardBody", "settings", "nexusBody", "plannerBody", "aux", "wallpaperBody", "clipboardBody", "utility", "leftPanel", "rightPanel"):
    assert f"({host_id}.ready || {host_id}.loadingPresentationActive)" in perimeter, (
        f"AbyssPerimeter WlrLayershell.keyboardFocus must accept {host_id}.loadingPresentationActive for Escape while loading"
    )
assert "!(host.ready || host.loadingPresentationActive)" in perimeter, (
    "AbyssPerimeter ensureEscapeFocus must include hosts in loadingPresentationActive"
)

# Static contract checks on standalone/Waffle Dashboard.qml cold-open loading shell & Escape
dashboard_standalone = (ROOT / "modules/dashboard/Dashboard.qml").read_text(encoding="utf-8")
for token in (
    'asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software") && status !== Loader.Ready',
    "visible: contentLoader.status === Loader.Ready",
    'objectName: "standaloneDashboardLoadingShell"',
    'objectName: "standaloneDashboardLoadingScreen"',
    "AlisLoadingScreen {",
    "root._contentPresented && contentLoader.status !== Loader.Ready",
    "transform: Translate { y: contentLoader.panelTranslateY }",
    'Translation.tr("Dashboard")',
    '"dashboard"',
    "enabled: GlobalStates.dashboardOpen && contentLoader.status !== Loader.Ready",
    "onActivated: panelRoot.hide()",
):
    assert token in dashboard_standalone, f"Dashboard.qml cold-open loading contract missing: {token}"

# Static contract checks on DashboardContent.qml _firstSurfaceReady latch & tabLoading formula
dashboard_content = (ROOT / "modules/dashboard/DashboardContent.qml").read_text(encoding="utf-8")
for token in (
    "property bool _firstSurfaceReady: false",
    "property bool _surfaceCompleted: false",
    "readonly property bool _rawContentReady:",
    "function _syncFirstSurfaceReady(): void {",
    "on_RawContentReadyChanged: root._syncFirstSurfaceReady()",
    "readonly property bool contentReady: _firstSurfaceReady || _rawContentReady",
    "(!root._rawContentReady && (!root.embeddedSurface || root._firstSurfaceReady))",
):
    assert token in dashboard_content, f"DashboardContent.qml _firstSurfaceReady contract missing: {token}"

qmlformat = "/usr/lib/qt6/bin/qmlformat"
if Path(qmlformat).is_file():
    for rel in (
        "services/SkeletonLayoutState.qml",
        "modules/dashboard/Dashboard.qml",
        "modules/dashboard/DashboardContent.qml",
        "modules/common/widgets/AlisLoadingScreen.qml",
        "modules/common/widgets/SettingsPageLoadingOverlay.qml",
    ):
        subprocess.run([qmlformat, str(ROOT / rel)], stdout=subprocess.DEVNULL, check=True)

if not shutil.which("qs"):
    print("SKIP: qs unavailable")
    raise SystemExit(0)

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
        if pname in seen or pname in ("id", "x", "y", "width", "height", "visible", "enabled", "opacity", "z", "parent", "data", "children", "anchors"):
            continue
        seen.add(pname)
        if ptype == "bool": default = "false"
        elif ptype in ("int", "real", "double"): default = "0"
        elif ptype == "string": default = '""'
        elif ptype in ("var", "Item", "QtObject", "Component"): default = "null"
        elif ptype == "color": default = '"transparent"'
        else: continue
        lines.append(f"    property {ptype} {pname}: {default}")
    lines.append("    default property alias _stubContent: host.data")
    lines.append("    function open() {}")
    lines.append("    function close() {}")
    lines.append("    function popup() {}")
    lines.append("    function toggle() {}")
    lines.append("    Item { id: host }")
    lines.append("}")
    return "\n".join(lines)

def copy_modules_with_stubs(src_root: Path, dst_root: Path, stubs: dict[str, str]):
    dst_root.mkdir(parents=True, exist_ok=True)
    for p in src_root.iterdir():
        rel = str(p.relative_to(ROOT))
        if rel in stubs:
            (dst_root / p.name).write_text(stubs[rel], encoding="utf-8")
        elif p.is_dir() and any(s.startswith(rel + "/") for s in stubs):
            copy_modules_with_stubs(p, dst_root / p.name, stubs)
        else:
            (dst_root / p.name).symlink_to(p)

def mount_services_with_local_music(target_root: Path) -> None:
    svc_dst = target_root / "services"
    svc_dst.mkdir()
    for p in (ROOT / "services").iterdir():
        if p.name == "AlisIntergration.qml":
            continue
        (svc_dst / p.name).symlink_to(p)
    (target_root / "DelayedMusicPage.qml").write_text(
        "import QtQuick\nItem {\n"
        "    property var backend: null\n"
        "    property bool presentationActive: false\n"
        "    Repeater { model: 24; delegate: Item { width: 10; height: 10 } }\n"
        "}\n",
        encoding="utf-8",
    )
    ai_src = (ROOT / "services/AlisIntergration.qml").read_text(encoding="utf-8")
    ai_src = ai_src.replace(
        'readonly property bool localMusicEnabled: isPluginInstalled("local_music") && Config.ready && options?.local_music === true',
        "readonly property bool localMusicEnabled: true",
    )
    ai_src = ai_src.replace(
        'function localMusicDashboardSource(): string {\n'
        '        if (!localMusicEnabled || !available) return ""',
        'function localMusicDashboardSource(): string {\n'
        '        if (!localMusicEnabled) return ""\n'
        '        return Qt.resolvedUrl("../DelayedMusicPage.qml")',
    )
    (svc_dst / "AlisIntergration.qml").write_text(ai_src, encoding="utf-8")


with tempfile.TemporaryDirectory(prefix="alis-loading-screen-rt-") as name:
    folder = Path(name)
    mount_services_with_local_music(folder)
    for entry in ["GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"]:
        (folder / entry).symlink_to(ROOT / entry)
    stubs = {
        "modules/bar/StyledPopup.qml": make_panelwindow_free_stub("modules/bar/StyledPopup.qml"),
        "modules/common/widgets/ContextMenu.qml": make_panelwindow_free_stub("modules/common/widgets/ContextMenu.qml"),
    }
    copy_modules_with_stubs(ROOT / "modules", folder / "modules", stubs)
    cfg = folder / "config/alis"
    cfg.mkdir(parents=True)
    data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
    data["panelFamily"] = "abyss"
    data["abyss"]["companion"]["enabled"] = False
    data.setdefault("dashboard", {})["customTabs"] = [{"id": "custom-1", "name": "Workspace"}]
    (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")

    # Slow dummy panel whose contentReady stays false until toggled by the test
    (folder / "DelayedPanel.qml").write_text(r'''
import QtQuick
Item {
    id: delayed
    property var participant: null
    property bool contentReady: false
    Rectangle { anchors.fill: parent; color: "#223344" }
}
''', encoding="utf-8")

    (folder / "shell.qml").write_text(r'''
import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss
import qs.modules.abyss.looks
import qs.modules.abyss.content
import qs.modules.dashboard

ShellRoot {
    id: root
    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
    }

    Item {
        id: stage
        width: 1000
        height: 700

        SettingsPageLoadingOverlay {
            id: settingsOverlay
            width: 400
            height: 300
            loading: true
            title: "Search & Services"
            icon: "settings"
        }

        AbyssSurfaceController {
            id: controller
            outputWidth: stage.width
            outputHeight: stage.height
            presentationItem: stage
        }

        // Opt-in immediate loading screen host (large surface)
        AbyssBodyHost {
            id: immediateHost
            anchors.fill: parent
            identity: "dashboard"
            edge: "bottom"
            controller: controller
            animatePresentation: false
            largeSurface: true
            showLoadingSurface: true
            loadingTitle: "Local Music"
            loadingIcon: "music_note"
            span: 680
            depth: 480
            along: 160
            open: true
            source: Qt.resolvedUrl("DelayedPanel.qml")
        }

        // Edge-connected host (Sidebar style) with immediate loading screen
        AbyssBodyHost {
            id: sidebarLoadingHost
            anchors.fill: parent
            identity: "leftPanel"
            edge: "left"
            controller: controller
            animatePresentation: false
            includeEdgeConnection: true
            showLoadingSurface: true
            loadingTitle: "Sidebar"
            loadingIcon: "view_sidebar"
            span: 320
            depth: 360
            along: 120
            open: true
            source: Qt.resolvedUrl("DelayedPanel.qml")
        }

        // Legacy default host (showLoadingSurface: false) must preserve original wait-for-ready contract
        AbyssBodyHost {
            id: legacyHost
            anchors.fill: parent
            identity: "legacyPopup"
            edge: "top"
            controller: controller
            animatePresentation: false
            largeSurface: true
            span: 400
            depth: 200
            along: 300
            open: true
            source: Qt.resolvedUrl("DelayedPanel.qml")
        }

        // Verify AbyssNexusContent mounts AlisLoadingScreen cleanly and avoids dual-spinner overlap
        AbyssNexusContent {
            id: nexusHostedPreview
            width: 400
            height: 300
            participant: ({ open: true, progress: 1, backgroundPreload: false, showLoadingSurface: true })
        }

        AbyssNexusContent {
            id: nexusStandalonePreview
            width: 400
            height: 300
            participant: ({ open: true, progress: 1, backgroundPreload: false, showLoadingSurface: false })
        }

        // Verify DashboardContent _firstSurfaceReady header stability & external tab jump loading
        DashboardContent {
            id: dashEmbedded
            width: 820
            height: 540
            embeddedSurface: true
            presentationActive: true
        }

        // Probe Skeleton Shimmer archetypes, Power Saver static mode & smoothExit dismissal
        AlisLoadingScreen {
            id: skelProbe
            objectName: "skelProbeScreen"
            width: 1200
            height: 700
            loading: true
            title: "Skeleton Probe"
            icon: "waves"
            smoothExit: true
        }
    }

    function findByObjectName(item, target) {
        if (!item) return null
        if (item.objectName === target) return item
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const found = findByObjectName(kids[i], target)
            if (found) return found
        }
        return null
    }

    function hasSettingsGear(item) {
        if (!item) return false
        if (item.text === "settings" && item.iconSize !== undefined) return true
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            if (hasSettingsGear(kids[i])) return true
        }
        return false
    }

    property int phase: 0
    property int _smoothExitWaits: 0
    Timer {
        interval: 180
        running: true
        repeat: true
        onTriggered: {
            try {
                if (root.phase === 0) {
                    // 1. SettingsPageLoadingOverlay mounts AlisLoadingScreen and NEVER renders settings gear even when page icon === "settings"
                    const screen = root.findByObjectName(settingsOverlay, "alisLoadingScreen")
                    if (!screen || !screen.visible)
                        throw new Error("SettingsPageLoadingOverlay missing visible AlisLoadingScreen")
                    if (root.hasSettingsGear(settingsOverlay))
                        throw new Error("SettingsPageLoadingOverlay still rendered retired settings gear glyph")
                    // Zero opacity must pause animations
                    screen.opacity = 0
                    if (screen.activeAnimation)
                        throw new Error("AlisLoadingScreen failed to pause animation when opacity === 0")
                    screen.opacity = 1
                    settingsOverlay.loading = false
                    if (settingsOverlay.visible || screen.activeAnimation)
                        throw new Error("SettingsPageLoadingOverlay failed to pause when loading=false")

                    // 2. Immediate host reveals popup with loading screen BEFORE contentReady becomes true
                    if (!immediateHost.contentItem.item || !sidebarLoadingHost.contentItem.item)
                        return // wait one tick for Loader
                    if (immediateHost.ready)
                        throw new Error("DelayedPanel became ready unexpectedly early")
                    if (immediateHost.availabilityProgress !== 1 || immediateHost.progress !== 1)
                        throw new Error("showLoadingSurface host did not reveal immediately: p=" + immediateHost.progress)
                    if (!immediateHost.loadingPresentationActive)
                        throw new Error("loadingPresentationActive was false while content unready")
                    const bodyLoader = root.findByObjectName(immediateHost, "abyssBodyLoadingScreen")
                    if (!bodyLoader || !bodyLoader.visible)
                        throw new Error("abyssBodyLoadingScreen not visible during unready reveal")
                    if (immediateHost.inputBounds.width <= 0)
                        throw new Error("loading popup must accept Escape input while loading")

                    // 2b. Edge-connected loading host keeps inputFrame enabled during loading
                    if (!sidebarLoadingHost.loadingPresentationActive || sidebarLoadingHost.inputBounds.width <= 0)
                        throw new Error("edge-connected loading host missing input bounds while loading")
                    if (!sidebarLoadingHost.hoverParent.enabled)
                        throw new Error("edge-connected loading host disabled inputFrame while loading")

                    // 3. Legacy host (showLoadingSurface: false) still waits for contentReady
                    if (legacyHost.progress !== 0 || legacyHost.inputBounds.width !== 0)
                        throw new Error("legacy host broke wait-for-ready contract")

                    // 4. AbyssNexusContent single-spinner continuity
                    const hostedLoad = root.findByObjectName(nexusHostedPreview, "nexusWorkspaceLoadingScreen")
                    const standaloneLoad = root.findByObjectName(nexusStandalonePreview, "nexusWorkspaceLoadingScreen")
                    if (!hostedLoad || !standaloneLoad)
                        throw new Error("nexusWorkspaceLoadingScreen missing in AbyssNexusContent")
                    if (hostedLoad.loading)
                        throw new Error("AbyssNexusContent rendered duplicate loading screen while host owns showLoadingSurface")
                    if (!standaloneLoad.loading)
                        throw new Error("Standalone AbyssNexusContent failed to show loading screen while workspaceLoader unready")

                    // 5. DashboardContent _firstSurfaceReady latch & external tab jump stability
                    const dashTabLoader = root.findByObjectName(dashEmbedded, "dashboardTabLoadingScreen")
                    if (!dashTabLoader)
                        throw new Error("dashboardTabLoadingScreen missing in DashboardContent")
                    // Before first page settles, embeddedSurface must NOT duplicate the host's loading screen
                    if (!dashEmbedded._firstSurfaceReady && dashTabLoader.tabLoading)
                        throw new Error("embedded DashboardContent showed duplicate tabLoading before _firstSurfaceReady")
                    if (!dashEmbedded.contentReady)
                        return // wait one tick for initial dashboardCanvas widgetsReady
                    if (!dashEmbedded._firstSurfaceReady)
                        throw new Error("DashboardContent did not latch _firstSurfaceReady after initial page settled")
                    if (dashTabLoader.tabLoading)
                        throw new Error("dashboardTabLoadingScreen stayed active after initial page settled")
                    // Trigger an external jump (not selectPage()) to custom-1 and verify:
                    // (a) contentReady stays latched true so AbyssBodyHost keeps header steady
                    // (b) tabLoading activates cleanly inside the viewport while custom-1 incubates
                    GlobalStates.dashboardPageId = "custom-1"
                    if (!dashEmbedded.contentReady)
                        throw new Error("DashboardContent contentReady dropped to false on external tab jump (would cover header)")
                    if (dashEmbedded._rawContentReady)
                        throw new Error("expected custom-1 to still be asynchronously incubating immediately after external jump")
                    if (!dashTabLoader.tabLoading)
                        throw new Error("dashboardTabLoadingScreen failed to activate on async external jump to custom-1")
                    if (dashTabLoader.title !== "Workspace" || dashTabLoader.icon !== "dashboard_customize")
                        throw new Error("dashboardTabLoadingScreen wrong metadata on external jump: " + dashTabLoader.title + "/" + dashTabLoader.icon)
                    // Also verify requestPage() to custom-1 keeps contentReady latched and shows Workspace loading screen
                    GlobalStates.dashboardPageId = "dashboard"
                    dashEmbedded.requestPage("custom-1")
                    if (!dashEmbedded.contentReady)
                        throw new Error("DashboardContent contentReady dropped on requestPage(custom-1)")
                    if (!dashTabLoader.tabLoading || dashTabLoader.title !== "Workspace" || dashTabLoader.icon !== "dashboard_customize")
                        throw new Error("dashboardTabLoadingScreen wrong state on requestPage(custom-1): loading=" + dashTabLoader.tabLoading + " title=" + dashTabLoader.title + " icon=" + dashTabLoader.icon)

                    // Now test Skeleton Shimmer archetypes & Power Saver static skeleton
                    const expectedKinds = [
                        ["dashboard", "dashboard"],
                        ["dashboardTab", "dashboardTab"],
                        ["settings", "settings"],
                        ["settingsPage", "settingsPage"],
                        ["files", "files"],
                        ["nexus", "nexus"],
                        ["spacedRepetition", "spacedRepetition"],
                        ["exercisesTracker", "exercisesTracker"],
                        ["localMusic", "localMusic"],
                        ["planner", "planner"],
                        ["wallpaper", "wallpaper"],
                        ["overview", "overview"],
                        ["taskview", "taskview"],
                        ["aux", "overview"],
                        ["clipboard", "clipboard"],
                        ["cheatsheet", "cheatsheet"],
                        ["elements", "elements"],
                        ["session", "session"],
                        ["update", "update"],
                        ["utility", "cheatsheet"],
                        ["editStageLeft", "editStageLeft"],
                        ["editStageRight", "editStageRight"],
                        ["editStageBottom", "editStageBottom"],
                        ["editStageTop", "editStageTop"],
                        ["list", "list"]
                    ]
                    for (let i = 0; i < expectedKinds.length; ++i) {
                        skelProbe.skeletonKind = expectedKinds[i][0]
                        if (skelProbe.resolvedKind !== expectedKinds[i][1])
                            throw new Error("skeletonKind mismatch for " + expectedKinds[i][0] + ": got " + skelProbe.resolvedKind)
                    }
                    // Also check icon/title fallback inference when skeletonKind is empty
                    skelProbe.skeletonKind = ""
                    skelProbe.icon = "hub"
                    skelProbe.title = ""
                    if (skelProbe.resolvedKind !== "nexus")
                        throw new Error("icon fallback failed for hub: got " + skelProbe.resolvedKind)
                    skelProbe.skeletonKind = "wallpaper"
                    // Compact strip vs grid threshold must keep valid geometry cleanly
                    skelProbe.height = 176
                    skelProbe.height = 700

                    // Now test dynamic layout adaptation across customizable surfaces
                    const origW = skelProbe.width
                    const origH = skelProbe.height
                    skelProbe.width = 1440
                    skelProbe.height = 900

                    const origWidgets = Config.options.dashboard.canvas.widgets
                    const origLayouts = Config.options.dashboard.customTabLayouts
                    const origDashRestored = GlobalStates.dashboardSelectionRestored
                    const origDashPage = GlobalStates.dashboardPageId
                    const origWallStyle = Config.options.wallpaperSelector.style

                    // 1. Dashboard dynamic canvas (move/resize/hide widgets & switch custom tab)
                    GlobalStates.dashboardSelectionRestored = true
                    GlobalStates.dashboardPageId = "dashboard"
                    skelProbe.skeletonKind = "dashboard"
                    Config.options.dashboard.canvas.widgets = [
                        { id: "welcome", x: 0.00, y: 0.00, w: 0.295, h: 0.17, visible: true },
                        { id: "clock", x: 0.45, y: 0.05, w: 0.40, h: 0.30, visible: true },
                        { id: "media", x: 0.67, y: 0.00, w: 0.33, h: 0.63, visible: false },
                        { id: "notes", x: 0.05, y: 0.40, w: 0.35, h: 0.25, visible: true }
                    ]
                    Config.revision += 1
                    const dashClock = root.findByObjectName(skelProbe, "skelDashWidget_clock")
                    if (!dashClock || root.findByObjectName(skelProbe, "skelDashWidget_media") !== null)
                        throw new Error("Dashboard skeleton failed to adapt to moved/hidden widgets")
                    if (dashClock.x <= 400 || dashClock.width <= 350)
                        throw new Error("Dashboard skeleton clock geometry did not adapt: x=" + dashClock.x + " w=" + dashClock.width)

                    Config.options.dashboard.customTabLayouts = [
                        { id: "custom-1", workspaceWidth: 1400, workspaceHeight: 840, widgets: [{ id: "notes", x: 0.05, y: 0.05, w: 0.90, h: 0.85, visible: true }] }
                    ]
                    GlobalStates.dashboardPageId = "custom-1"
                    Config.revision += 1
                    if (!root.findByObjectName(skelProbe, "skelDashWidget_notes") || root.findByObjectName(skelProbe, "skelDashWidget_clock") !== null)
                        throw new Error("Dashboard skeleton failed to adapt when switching to custom-1")

                    GlobalStates.dashboardPageId = origDashPage
                    GlobalStates.dashboardSelectionRestored = origDashRestored
                    Config.options.dashboard.canvas.widgets = origWidgets
                    Config.options.dashboard.customTabLayouts = origLayouts
                    Config.revision += 1

                    // 2. Nexus dynamic sidebars, Companion Workspace (right2), drag-to-left, and document split
                    skelProbe.skeletonKind = "nexus"
                    SkeletonLayoutState._testNexusOverride = {
                        leftSidebarOpen: true,
                        rightSidebarOpen: true,
                        rightWorkspace2Open: true,
                        activeView: "homepage",
                        splitPaneOpen: false,
                        sidebarLayout: {
                            left: [{ id: "explorer", tabs: ["files", "tags"], activeTab: "files", weight: 0.6 }],
                            right1: [{ id: "calendar", tabs: ["calendar"], activeTab: "calendar", weight: 0.5 }],
                            right2: [{ id: "companion", tabs: ["companion"], activeTab: "companion", weight: 1.0 }]
                        }
                    }
                    const nxRight2 = root.findByObjectName(skelProbe, "skelNexusCol_right2")
                    if (!nxRight2 || !nxRight2.visible || !root.findByObjectName(nxRight2, "skelNexusCard_companion"))
                        throw new Error("Nexus skeleton failed to show Companion Workspace in right2")

                    SkeletonLayoutState._testNexusOverride = {
                        leftSidebarOpen: true,
                        rightSidebarOpen: true,
                        rightWorkspace2Open: false,
                        activeView: "document",
                        splitPaneOpen: true,
                        splitPaneSide: "left",
                        sidebarLayout: {
                            left: [
                                { id: "explorer", tabs: ["files"], activeTab: "files", weight: 0.45 },
                                { id: "companion", tabs: ["companion"], activeTab: "companion", weight: 0.55 }
                            ],
                            right1: [{ id: "calendar", tabs: ["calendar"], activeTab: "calendar", weight: 1.0 }],
                            right2: []
                        }
                    }
                    const nxLeft = root.findByObjectName(skelProbe, "skelNexusCol_left")
                    const nxDoc = root.findByObjectName(skelProbe, "skelNexusCenter_document")
                    const nxSplit = root.findByObjectName(skelProbe, "skelNexusSplitDocPane")
                    if (nxRight2.visible || !nxLeft || !root.findByObjectName(nxLeft, "skelNexusCard_companion"))
                        throw new Error("Nexus skeleton failed to move companion card into left sidebar")
                    if (!nxDoc || !nxDoc.visible || !nxSplit || !nxSplit.visible)
                        throw new Error("Nexus skeleton failed to render document split pane")

                    // 3. Alis Files dynamic rail, inspector, split, grid mode, multi-tab + full-height list rows
                    skelProbe.skeletonKind = "files"
                    SkeletonLayoutState._testFilesOverride = {
                        railOpen: true,
                        inspectorOpen: true,
                        splitOpen: false,
                        viewMode: "list",
                        tabCount: 1
                    }
                    if (!root.findByObjectName(skelProbe, "skelFilesListRow_12"))
                        throw new Error("Alis Files list skeleton rendered too few rows at height=900")
                    SkeletonLayoutState._testFilesOverride = {
                        railOpen: false,
                        inspectorOpen: false,
                        splitOpen: true,
                        viewMode: "grid",
                        tabCount: 3
                    }
                    const flRail = root.findByObjectName(skelProbe, "skelFilesRail")
                    const flInsp = root.findByObjectName(skelProbe, "skelFilesInspector")
                    const flSplit = root.findByObjectName(skelProbe, "skelFilesSplitSecondary")
                    if (!flRail || flRail.visible || !flInsp || flInsp.visible || !flSplit || !flSplit.visible)
                        throw new Error("Alis Files skeleton failed to adapt rail/inspector/split visibility")

                    // 4. Session deck skeleton renders cleanly
                    skelProbe.skeletonKind = "session"
                    if (skelProbe.resolvedKind !== "session")
                        throw new Error("Session skeleton failed to resolve")

                    // 5. Planner week vs year grid + standalone plannerYearly body skeleton
                    skelProbe.skeletonKind = "planner"
                    SkeletonLayoutState._testPlannerOverride = "year"
                    const plYear = root.findByObjectName(skelProbe, "skelPlannerYearGrid")
                    const plWeek = root.findByObjectName(skelProbe, "skelPlannerWeekView")
                    const plBoard = root.findByObjectName(skelProbe, "skelPlannerYearBoard")
                    const plRow0 = root.findByObjectName(skelProbe, "skelPlannerYearMonthRow_0")
                    const plRow11 = root.findByObjectName(skelProbe, "skelPlannerYearMonthRow_11")
                    if (!plYear || !plYear.visible || !plWeek || plWeek.visible || !plBoard || !plRow0 || !plRow11)
                        throw new Error("Planner skeleton failed to switch to 12-month horizontal year board")
                    skelProbe.skeletonKind = "plannerYearly"
                    if (skelProbe.resolvedKind !== "plannerYearly"
                            || !root.findByObjectName(skelProbe, "skelPlannerYearBoard")
                            || !root.findByObjectName(skelProbe, "skelPlannerYearMonthRow_11"))
                        throw new Error("Standalone plannerYearly skeleton failed to render 12-month horizontal board")

                    // 6. Exercises Tracker body metrics toggle
                    skelProbe.skeletonKind = "exercisesTracker"
                    SkeletonLayoutState._testExercisesOverride = false
                    const exBody = root.findByObjectName(skelProbe, "skelExercisesBodyMetrics")
                    if (!exBody || exBody.visible)
                        throw new Error("Exercises Tracker skeleton failed to hide body metrics column")

                    // 7. Local Music collapsed rail & drawer toggle
                    skelProbe.skeletonKind = "localMusic"
                    SkeletonLayoutState._testMusicOverride = {
                        sidebarCollapsed: true,
                        rightDrawerOpen: false,
                        viewMode: "tracks"
                    }
                    const lmLeft = root.findByObjectName(skelProbe, "skelMusicLeftRail")
                    const lmRight = root.findByObjectName(skelProbe, "skelMusicRightDrawer")
                    if (!lmLeft || lmLeft.visible || !lmRight || lmRight.visible)
                        throw new Error("Local Music skeleton failed to adapt sidebar/drawer visibility")

                    // 8. Wallpaper style selector
                    skelProbe.skeletonKind = "wallpaper"
                    Config.options.wallpaperSelector.style = "coverflow"
                    const wpCf = root.findByObjectName(skelProbe, "skelWallpaperCoverflow")
                    if (!wpCf || !wpCf.visible)
                        throw new Error("Wallpaper skeleton failed to show coverflow mode")
                    Config.options.wallpaperSelector.style = "grid"
                    const wpGd = root.findByObjectName(skelProbe, "skelWallpaperGrid")
                    if (!wpGd || !wpGd.visible)
                        throw new Error("Wallpaper skeleton failed to show grid mode")
                    Config.options.wallpaperSelector.style = origWallStyle

                    // 9. TaskView dynamic workspace count
                    skelProbe.skeletonKind = "taskview"
                    SkeletonLayoutState._testTaskViewOverride = { count: 4, activeIndex: 2 }
                    if (!root.findByObjectName(skelProbe, "skelTaskViewCard_3") || root.findByObjectName(skelProbe, "skelTaskViewCard_4") !== null)
                        throw new Error("TaskView skeleton failed to adapt to 4 workspaces")

                    // 10. Settings per-page & per-sub-tab 1:1 adaptive skeletons (both settings & settingsPage)
                    const settingsCases = [
                        { kind: "settings", page: 2, sec: "surface", tabs: 2, body: "skelSettingsBody_abyssSurface", nav: 0 },
                        { kind: "settingsPage", page: 2, sec: "bar", tabs: 2, body: "skelSettingsBody_abyssSurface", nav: -1 },
                        { kind: "settings", page: 4, sec: "colors", tabs: 4, body: "skelSettingsBody_themesStyle", nav: 2 },
                        { kind: "settingsPage", page: 4, sec: "advanced", tabs: 4, body: "skelSettingsBody_customTheme", nav: -1 },
                        { kind: "settingsPage", page: 3, sec: "", tabs: 4, body: "skelSettingsBody_wallpaper", nav: -1 },
                        { kind: "settingsPage", page: 25, sec: "", tabs: 4, body: "skelSettingsBody_effects", nav: -1 },
                        { kind: "settingsPage", page: 22, sec: "", tabs: 3, body: "skelSettingsBody_sidebars", nav: -1 },
                        { kind: "settingsPage", page: 41, sec: "", tabs: 3, body: "skelSettingsBody_edgebars", nav: -1 },
                        { kind: "settingsPage", page: 23, sec: "", tabs: 3, body: "skelSettingsBody_sidebars", nav: -1 },
                        { kind: "settingsPage", page: 29, sec: "", tabs: 3, body: "skelSettingsBody_overview", nav: -1 },
                        { kind: "settingsPage", page: 12, sec: "displays", tabs: 3, body: "skelSettingsBody_niriDisplays", nav: -1 },
                        { kind: "settingsPage", page: 12, sec: "windows", tabs: 3, body: "skelSettingsBody_niriWindows", nav: -1 },
                        { kind: "settingsPage", page: 12, sec: "input", tabs: 3, body: "skelSettingsBody_niriInput", nav: -1 },
                        { kind: "settingsPage", page: 1, sec: "", tabs: 3, body: "skelSettingsBody_system", nav: -1 },
                        { kind: "settingsPage", page: 7, sec: "", tabs: 3, body: "skelSettingsBody_services", nav: -1 },
                        { kind: "settingsPage", page: 40, sec: "", tabs: 3, body: "skelSettingsBody_about", nav: -1 },
                        { kind: "settingsPage", page: 38, sec: "builtin", tabs: 2, body: "skelSettingsBody_integrations", nav: -1 },
                        { kind: "settingsPage", page: 39, sec: "primary", tabs: 4, body: "skelSettingsBody_appsDefault", nav: -1 },
                        { kind: "settingsPage", page: 39, sec: "portable", tabs: 4, body: "skelSettingsBody_appsPortable", nav: -1 },
                        { kind: "settingsPage", page: 39, sec: "autostart", tabs: 4, body: "skelSettingsBody_appsAutostart", nav: -1 },
                        { kind: "settingsPage", page: 6, sec: "recording", tabs: 2, body: "skelSettingsBody_tools", nav: -1 },
                        { kind: "settingsPage", page: 6, sec: "snipping", tabs: 2, body: "skelSettingsBody_toolsSnipping", nav: -1 }
                    ]
                    for (let si = 0; si < settingsCases.length; ++si) {
                        const sc = settingsCases[si]
                        skelProbe.skeletonKind = sc.kind
                        skelProbe.settingsPageIndex = sc.page
                        skelProbe.settingsSection = sc.sec
                        const bodyNode = root.findByObjectName(skelProbe, sc.body)
                        if (!bodyNode)
                            throw new Error("Settings skeleton missing body " + sc.body + " for page=" + sc.page + " sec=" + sc.sec)
                        const subBar = root.findByObjectName(skelProbe, "skelSettingsSubTabBar")
                        if (sc.tabs > 1) {
                            if (!subBar || !subBar.visible)
                                throw new Error("Settings sub-tab bar hidden unexpectedly for page=" + sc.page)
                            if (!root.findByObjectName(skelProbe, "skelSettingsSubTab_" + (sc.tabs - 1))
                                || root.findByObjectName(skelProbe, "skelSettingsSubTab_" + sc.tabs) !== null)
                                throw new Error("Settings sub-tab count mismatch for page=" + sc.page + " expected=" + sc.tabs)
                        } else if (subBar && subBar.visible) {
                            throw new Error("Settings sub-tab bar should be hidden for single-page Tools")
                        }
                        // Guard against vertical SetSegBar stretch & Wallpaper Studio preview crushing
                        const segBar = root.findByObjectName(bodyNode, "skelSetSegBar")
                        if (segBar && segBar.height > 34)
                            throw new Error("Settings SetSegBar stretched vertically on " + sc.body + ": h=" + segBar.height)
                        if (sc.body === "skelSettingsBody_wallpaper") {
                            const wpPrev = root.findByObjectName(bodyNode, "skelWallpaperStudioPreview")
                            if (!wpPrev || wpPrev.width < 240)
                                throw new Error("Wallpaper Studio preview box crushed horizontally: w=" + (wpPrev ? wpPrev.width : -1))
                        }
                        if (sc.body === "skelSettingsBody_themesStyle") {
                            const fp = root.findByObjectName(bodyNode, "skelThemesFilterPill")
                            if (!fp || fp.mapToItem(bodyNode, fp.width, 0).x < bodyNode.width * 0.85)
                                throw new Error("Themes preset filter pill not right-aligned: xEnd=" + (fp ? fp.mapToItem(bodyNode, fp.width, 0).x : -1) + " bodyW=" + bodyNode.width)
                        }
                        if (sc.body === "skelSettingsBody_effects") {
                            const ec = root.findByObjectName(bodyNode, "skelEffectsBlurCombo")
                            if (!ec || ec.mapToItem(bodyNode, ec.width, 0).x < bodyNode.width * 0.85)
                                throw new Error("Effects blur dropdown not right-aligned: xEnd=" + (ec ? ec.mapToItem(bodyNode, ec.width, 0).x : -1) + " bodyW=" + bodyNode.width)
                        }
                        if (sc.body === "skelSettingsBody_about") {
                            const ch = root.findByObjectName(bodyNode, "skelAboutQuickLinkChevron_0")
                            if (!ch || ch.mapToItem(bodyNode, ch.width, 0).x < bodyNode.width * 0.85)
                                throw new Error("About Quick Links chevron not right-aligned: xEnd=" + (ch ? ch.mapToItem(bodyNode, ch.width, 0).x : -1) + " bodyW=" + bodyNode.width)
                        }
                        if (sc.body === "skelSettingsBody_integrations") {
                            const cb = root.findByObjectName(bodyNode, "skelIntCheckUpdatesBtn")
                            const sw = root.findByObjectName(bodyNode, "skelIntRowSwitch_0")
                            if (!cb || cb.mapToItem(bodyNode, cb.width, 0).x < bodyNode.width * 0.70)
                                throw new Error("Integrations Check updates button not right-aligned: xEnd=" + (cb ? cb.mapToItem(bodyNode, cb.width, 0).x : -1))
                            if (!sw || sw.mapToItem(bodyNode, sw.width, 0).x < bodyNode.width * 0.80)
                                throw new Error("Integrations row switch not right-aligned: xEnd=" + (sw ? sw.mapToItem(bodyNode, sw.width, 0).x : -1))
                        }
                        if (sc.nav >= 0) {
                            const navNode = root.findByObjectName(skelProbe, "skelSettingsNavItem_" + sc.nav)
                            if (!navNode || !navNode.isActive)
                                throw new Error("Settings nav rail failed to highlight active category " + sc.nav + " for page=" + sc.page)
                        }
                    }
                    skelProbe.settingsPageIndex = -1
                    skelProbe.settingsSection = ""

                    // 10b. Cold Settings deep-link honors GlobalStates.settingsOverlayRequestedPage & Section
                    GlobalStates.settingsOverlayRequestedSection = "optional"
                    GlobalStates.settingsOverlayRequestedPage = 38
                    skelProbe.skeletonKind = "settings"
                    if (!root.findByObjectName(skelProbe, "skelSettingsBody_integrations")
                        || !root.findByObjectName(skelProbe, "skelSettingsNavItem_6")?.isActive)
                        throw new Error("Cold settings skeleton ignored GlobalStates.settingsOverlayRequestedPage=38")
                    GlobalStates.settingsOverlayRequestedPage = -1
                    GlobalStates.settingsOverlayRequestedSection = ""

                    // 10c. Exercises Tracker real 'compare' galleryMode & Local Music singular 'playlist'/'genre' track-list views
                    skelProbe.skeletonKind = "exercisesTracker"
                    SkeletonLayoutState._testExercisesOverride = { showBodyMetrics: true, galleryMode: "compare", templateCount: 8 }
                    if (!root.findByObjectName(skelProbe, "skelExercisesGallery_compare")?.visible
                        || root.findByObjectName(skelProbe, "skelExercisesGallery_body3d")?.visible)
                        throw new Error("Exercises Tracker skeleton failed to show compare mode for galleryMode='compare'")
                    skelProbe.skeletonKind = "localMusic"
                    SkeletonLayoutState._testMusicOverride = { sidebarCollapsed: false, rightDrawerOpen: true, rightDrawerTab: "queue", viewMode: "playlist" }
                    if (!root.findByObjectName(skelProbe, "skelMusicTrackListView")?.visible
                        || root.findByObjectName(skelProbe, "skelMusicGridView")?.visible)
                        throw new Error("Local Music skeleton failed to show track-list view for viewMode='playlist'")
                    SkeletonLayoutState._testMusicOverride = { sidebarCollapsed: false, rightDrawerOpen: true, rightDrawerTab: "queue", viewMode: "genre" }
                    if (!root.findByObjectName(skelProbe, "skelMusicTrackListView")?.visible)
                        throw new Error("Local Music skeleton failed to show track-list view for viewMode='genre'")

                    // 11. Spaced Repetition tabs, Sidebar, & Mode-Specific Edit Stage docks
                    skelProbe.skeletonKind = "spacedRepetition"
                    SkeletonLayoutState._testSpacedRepetitionOverride = { subTab: "library", dueCount: 12 }
                    if (!root.findByObjectName(skelProbe, "skelSrLibraryView")?.visible
                        || root.findByObjectName(skelProbe, "skelSrStudyView")?.visible)
                        throw new Error("Spaced Repetition skeleton failed to switch to library tab")
                    SkeletonLayoutState._testSpacedRepetitionOverride = { subTab: "capture", dueCount: 0 }
                    if (!root.findByObjectName(skelProbe, "skelSrCaptureView")?.visible)
                        throw new Error("Spaced Repetition skeleton failed to switch to capture tab")

                    skelProbe.skeletonKind = "sidebar"
                    if (!root.findByObjectName(skelProbe, "skelSidebar"))
                        throw new Error("Sidebar skeleton fell through to generic list")

                    const editStageModes = [
                        ["editStageTop", "skelEditStageTop"],
                        ["editStageLeftAbyss", "skelEditStageLeftAbyss"],
                        ["editStageLeftDashboard", "skelEditStageLeftDashboard"],
                        ["editStageRightDashboard", "skelEditStageRightDashboard"],
                        ["editStageRightWidget", "skelEditStageRightWidget"],
                        ["editStageBottomWidget", "skelEditStageBottomWidget"],
                        ["editStageBottomDashboard", "skelEditStageBottomDashboard"]
                    ]
                    for (let ei = 0; ei < editStageModes.length; ++ei) {
                        skelProbe.skeletonKind = editStageModes[ei][0]
                        if (!root.findByObjectName(skelProbe, editStageModes[ei][1]))
                            throw new Error("Missing mode-specific edit stage skeleton: " + editStageModes[ei][0])
                    }

                    // Clean up test overrides & dimensions
                    SkeletonLayoutState._testNexusOverride = null
                    SkeletonLayoutState._testFilesOverride = null
                    SkeletonLayoutState._testPlannerOverride = null
                    SkeletonLayoutState._testExercisesOverride = null
                    SkeletonLayoutState._testMusicOverride = null
                    SkeletonLayoutState._testTaskViewOverride = null
                    SkeletonLayoutState._testSpacedRepetitionOverride = null
                    SkeletonLayoutState._testSettingsOverride = null
                    skelProbe.width = origW
                    skelProbe.height = origH
                    skelProbe.skeletonKind = "wallpaper"

                    AbyssRenderPolicy._testProfileOverride = "power-saver"
                    if (!skelProbe.visible || !skelProbe._powerSaverStatic || skelProbe.activeAnimation)
                        throw new Error("Power Saver must render static skeleton with activeAnimation=false")
                    AbyssRenderPolicy._testProfileOverride = "balanced"
                    if (!skelProbe.activeAnimation)
                        throw new Error("Balanced profile failed to re-enable activeAnimation on skelProbe")

                    // Start smoothExit dismissal on skelProbe
                    skelProbe.loading = false
                    if (skelProbe.activeAnimation)
                        throw new Error("smoothExit failed to pause activeAnimation immediately when loading=false")

                    // Now mark DelayedPanel ready and verify loading screen dismisses cleanly
                    immediateHost.contentItem.item.contentReady = true
                    sidebarLoadingHost.contentItem.item.contentReady = true
                    root.phase = 1
                } else if (root.phase === 1) {
                    if (skelProbe.visible) {
                        if (++root._smoothExitWaits > 4)
                            throw new Error("skelProbe smoothExit failed to clear visible after fade-out")
                        return
                    }
                    AbyssRenderPolicy._testProfileOverride = ""
                    if (!immediateHost.ready || !sidebarLoadingHost.ready)
                        throw new Error("hosts did not become ready after contentReady=true")
                    if (immediateHost.loadingPresentationActive || sidebarLoadingHost.loadingPresentationActive)
                        throw new Error("loadingPresentationActive stayed true after ready")
                    const bodyLoader = root.findByObjectName(immediateHost, "abyssBodyLoadingScreen")
                    if (bodyLoader && bodyLoader.loading)
                        throw new Error("abyssBodyLoadingScreen remained in loading state")
                    // 5b. Cold-open DashboardContent truth table: embeddedSurface=true suppresses duplicate
                    // tabLoading before _firstSurfaceReady, while embeddedSurface=false activates tabLoading immediately.
                    GlobalStates.dashboardSelectionRestored = true
                    GlobalStates.dashboardPageId = "custom-1"
                    const dashComp = Qt.createComponent(Qt.resolvedUrl("modules/dashboard/DashboardContent.qml"))
                    if (dashComp.status !== Component.Ready)
                        throw new Error("DashboardContent component failed: " + dashComp.errorString())
                    const coldEmbedded = dashComp.createObject(stage, {
                        width: 820, height: 540, embeddedSurface: true, presentationActive: true
                    })
                    const coldStandalone = dashComp.createObject(stage, {
                        width: 820, height: 540, embeddedSurface: false, presentationActive: true
                    })
                    if (!coldEmbedded || !coldStandalone)
                        throw new Error("failed to create cold-open DashboardContent instances")
                    const coldEmbTab = root.findByObjectName(coldEmbedded, "dashboardTabLoadingScreen")
                    const coldStdTab = root.findByObjectName(coldStandalone, "dashboardTabLoadingScreen")
                    if (coldEmbedded._firstSurfaceReady || coldEmbedded._rawContentReady || coldEmbedded.contentReady)
                        throw new Error("coldEmbedded should be unready while custom-1 incubates (page=" + coldEmbedded.currentPageId + " first=" + coldEmbedded._firstSurfaceReady + " raw=" + coldEmbedded._rawContentReady + ")")
                    if (coldEmbTab.tabLoading)
                        throw new Error("coldEmbedded duplicated host loading screen before _firstSurfaceReady")
                    if (!coldStdTab.tabLoading || coldStdTab.title !== "Workspace" || coldStdTab.icon !== "dashboard_customize")
                        throw new Error("coldStandalone failed to show tab loading screen on cold open: loading=" + coldStdTab.tabLoading + " title=" + coldStdTab.title)
                    coldEmbedded.destroy()
                    coldStandalone.destroy()

                    // 5c. Hidden background preload (warmContent=true, presentationActive=false on "dashboard")
                    // must NOT prematurely latch _firstSurfaceReady=true while async widgets are still loading.
                    GlobalStates.dashboardPageId = "dashboard"
                    const hiddenWarm = dashComp.createObject(stage, {
                        width: 820, height: 540, embeddedSurface: true, presentationActive: false, warmContent: true
                    })
                    if (!hiddenWarm)
                        throw new Error("failed to create hiddenWarm DashboardContent")
                    if (!hiddenWarm._rawContentReady && (hiddenWarm._firstSurfaceReady || hiddenWarm.contentReady))
                        throw new Error("hiddenWarm prematurely latched _firstSurfaceReady=true during construction while _rawContentReady=false")
                    hiddenWarm.destroy()

                    console.info("ALIS_LOADING_SCREEN_RUNTIME_PASS")
                    Qt.quit()
                }
            } catch (e) {
                console.error("ALIS_LOADING_SCREEN_RUNTIME_FAIL", e.message)
                Qt.quit()
            }
        }
    }
}
''', encoding="utf-8")

    env = os.environ.copy()
    for k in ["WAYLAND_DISPLAY", "DISPLAY", "QS_CONFIG_PATH", "QS_CONFIG_NAME", "QS_MANIFEST"]:
        env.pop(k, None)
    env.update(
        QT_QPA_PLATFORM="offscreen",
        QT_QUICK_BACKEND="software",
        XDG_CONFIG_HOME=str(folder / "config"),
        XDG_STATE_HOME=str(folder / "state"),
        XDG_CACHE_HOME=str(folder / "cache"),
        XDG_DATA_HOME=str(folder / "data"),
    )
    res = subprocess.run(["qs", "-p", str(folder), "--no-color"], env=env, text=True, capture_output=True, timeout=25)
    log = res.stdout + res.stderr
    bad = ["ALIS_LOADING_SCREEN_RUNTIME_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "Cannot assign", "Cannot override FINAL", "Detected recursive rearrange"]
    if res.returncode != 0 or "ALIS_LOADING_SCREEN_RUNTIME_PASS" not in log or any(b in log for b in bad):
        print(log)
        raise SystemExit(1)

# ─── Part 2: Live offscreen Dashboard.qml async cold-open loading shell test ───
# Runs real Dashboard.qml (replacing only PanelWindow with an Item container in
# the temp dir) with QT_QUICK_BACKEND unset so asynchronous Loader incubation
# actually executes and proves:
# 1. standaloneDashboardLoadingShell appears immediately with dynamic page title/icon
# 2. inner dashboardTabLoadingScreen stays hidden (no duplicate animation) while incubating
# 3. standaloneDashboardLoadingShell dismisses once contentLoader reaches Loader.Ready
# 4. hide() dismisses cleanly
with tempfile.TemporaryDirectory(prefix="alis-dashboard-standalone-rt-") as name2:
    folder2 = Path(name2)
    mount_services_with_local_music(folder2)
    for entry in ["GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"]:
        (folder2 / entry).symlink_to(ROOT / entry)
    dash_test = dashboard_standalone.replace(
        "PanelWindow {\n        id: panelRoot",
        "Item {\n        id: panelRoot\n        property var screen: ({ width: 1920, height: 1080 })\n        width: 1920; height: 1080\n        property bool updatesEnabled\n        property real exclusiveZone\n        property color color\n        property var mask",
    )
    dash_test = re.sub(r"^\s*WlrLayershell\..*$", "", dash_test, flags=re.M)
    dash_test = re.sub(r"^\s*anchors\s*\{[^}]*\}", "", dash_test, flags=re.M | re.S)
    dash_test = re.sub(
        r"CompositorFocusGrab\s*\{.*?\n        \}",
        "Item { id: grab; property bool active: false }",
        dash_test,
        flags=re.S,
    )
    stubs2 = {
        "modules/bar/StyledPopup.qml": make_panelwindow_free_stub("modules/bar/StyledPopup.qml"),
        "modules/common/widgets/ContextMenu.qml": make_panelwindow_free_stub("modules/common/widgets/ContextMenu.qml"),
        "modules/dashboard/Dashboard.qml": dash_test,
    }
    copy_modules_with_stubs(ROOT / "modules", folder2 / "modules", stubs2)
    cfg2 = folder2 / "config/alis"
    cfg2.mkdir(parents=True)
    data2 = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
    data2["panelFamily"] = "waffle"
    data2["abyss"]["companion"]["enabled"] = False
    (cfg2 / "config.json").write_text(json.dumps(data2), encoding="utf-8")

    (folder2 / "shell.qml").write_text(r'''
import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.dashboard

ShellRoot {
    id: root
    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.dashboardSelectionRestored = true
        GlobalStates.dashboardPageId = "dashboard"
        GlobalStates.dashboardOpen = true
    }
    Dashboard { id: standaloneDash }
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
    property bool sawShellLoading: false
    property bool sawShellDismissed: false
    property int tick: 0
    Timer {
        interval: 15; running: true; repeat: true
        onTriggered: {
            try {
                root.tick++
                const win = standaloneDash.dashboardWindow
                const shell = win ? root.findByObjectName(win, "standaloneDashboardLoadingShell") : null
                const screen = win ? root.findByObjectName(win, "standaloneDashboardLoadingScreen") : null
                const tabLoad = win ? root.findByObjectName(win, "dashboardTabLoadingScreen") : null
                if (!shell || !screen)
                    throw new Error("standaloneDashboardLoadingShell or screen missing")
                if (shell.visible) {
                    root.sawShellLoading = true
                    if (screen.title !== "Dashboard" || screen.icon !== "dashboard")
                        throw new Error("wrong standalone loading metadata: " + screen.title + "/" + screen.icon)
                    if (tabLoad && tabLoad.visible)
                        throw new Error("duplicate inner dashboardTabLoadingScreen visible/animating behind standaloneDashboardLoadingShell")
                } else if (root.sawShellLoading) {
                    root.sawShellDismissed = true
                }
                if (root.sawShellDismissed) {
                    win.hide()
                    if (GlobalStates.dashboardOpen)
                        throw new Error("panelRoot.hide() did not clear GlobalStates.dashboardOpen")
                    console.info("STANDALONE_DASHBOARD_ASYNC_LOADING_PASS")
                    Qt.quit()
                } else if (root.tick >= 160) {
                    throw new Error("timeout waiting for standalone Dashboard async incubation: sawShell=" + root.sawShellLoading)
                }
            } catch (e) {
                console.error("STANDALONE_DASHBOARD_ASYNC_LOADING_FAIL", e.message)
                Qt.quit()
            }
        }
    }
}
''', encoding="utf-8")

    env2 = os.environ.copy()
    for k in ["WAYLAND_DISPLAY", "DISPLAY", "QS_CONFIG_PATH", "QS_CONFIG_NAME", "QS_MANIFEST", "QT_QUICK_BACKEND"]:
        env2.pop(k, None)
    env2.update(
        QT_QPA_PLATFORM="offscreen",
        XDG_CONFIG_HOME=str(folder2 / "config"),
        XDG_STATE_HOME=str(folder2 / "state"),
        XDG_CACHE_HOME=str(folder2 / "cache"),
        XDG_DATA_HOME=str(folder2 / "data"),
    )
    res2 = subprocess.run(["qs", "-p", str(folder2), "--no-color"], env=env2, text=True, capture_output=True, timeout=25)
    log2 = res2.stdout + res2.stderr
    bad2 = ["STANDALONE_DASHBOARD_ASYNC_LOADING_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "Cannot assign", "Cannot override FINAL"]
    if res2.returncode != 0 or "STANDALONE_DASHBOARD_ASYNC_LOADING_PASS" not in log2 or any(b in log2 for b in bad2):
        print(log2)
        raise SystemExit(1)

# ─── Part 3: AbyssBodyHost _contentWanted binding-loop & deferred teardown regression test ───
# Verifies non-software syncWrapperLoad hosts (filesBody/nexusBody style) never emit
# QML "Binding loop detected for property _contentWanted" when:
# 1. cold open + backgroundPreload / retainAfterFirstOpen activates while progress < _coldOpenProgressGate
# 2. MemoryPressureService.pressureExceeded() evicts a closed warm host and clears warmHeld
# 3. evictNow() -> immediate reopen cancels pending teardown cleanly without losing content
# 4. final evictNow() drains teardown timer and unloads the wrapper cleanly
with tempfile.TemporaryDirectory(prefix="alis-bodyhost-cw-rt-") as name3:
    folder3 = Path(name3)
    for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "defaults", "translations", "assets"):
        (folder3 / entry).symlink_to(ROOT / entry)
    (folder3 / "TeardownWrapper.qml").write_text(r'''
import QtQuick
Item {
    id: wrap
    property var participant: (parent && parent.hostParticipant !== undefined) ? parent.hostParticipant : null
    property string outputName: ""
    property bool _tearingDown: false
    property int teardownCalls: 0
    property int cancelCalls: 0
    readonly property bool contentReady: !_tearingDown && inner.status === Loader.Ready
    function prepareForTeardown(): int { teardownCalls++; _tearingDown = true; inner.active = false; return 32 }
    function cancelTeardown(): void { cancelCalls++; _tearingDown = false; inner.active = true }
    Loader {
        id: inner
        active: true
        asynchronous: true
        sourceComponent: Component { Rectangle { color: "#112233" } }
    }
}
''', encoding="utf-8")
    (folder3 / "shell.qml").write_text(r'''//@ pragma ShellId alis-bodyhost-cw-regression
import QtQuick
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss

ShellRoot {
    id: root
    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
    }
    Window {
        id: win
        width: 1920; height: 1080
        visible: true
        AbyssSurfaceController {
            id: ctrl
            outputName: "TEST-CW"
            outputWidth: 1920
            outputHeight: 1080
        }
        AbyssBodyHost {
            id: filesLike
            anchors.fill: parent
            identity: "files"
            controller: ctrl
            edge: "bottom"
            outputName: "TEST-CW"
            stableContentSize: true
            showLoadingSurface: true
            syncWrapperLoad: true
            warmContent: true
            retainAfterFirstOpen: true
            evictOnMemoryPressure: true
            monotonicNotificationReveal: true
            largeSurface: true
            animatePresentation: true
            singleExternalReveal: true
            externalProgress: 0
            span: 1400; depth: 900; along: 260
            open: false
            source: Qt.resolvedUrl("TeardownWrapper.qml")
        }
        AbyssBodyHost {
            id: nexusLike
            anchors.fill: parent
            identity: "nexus"
            controller: ctrl
            edge: "top"
            outputName: "TEST-CW"
            stableContentSize: true
            showLoadingSurface: true
            syncWrapperLoad: true
            warmContent: true
            retainAfterFirstOpen: false
            monotonicNotificationReveal: true
            largeSurface: true
            animatePresentation: true
            singleExternalReveal: true
            externalProgress: 0
            span: 400; depth: 200; along: 260
            open: false
            source: Qt.resolvedUrl("TeardownWrapper.qml")
        }
        AbyssBodyHost {
            id: evictRaceHost
            anchors.fill: parent
            identity: "spacedRepetition"
            controller: ctrl
            edge: "bottom"
            outputName: "TEST-CW"
            stableContentSize: true
            showLoadingSurface: true
            syncWrapperLoad: true
            warmContent: true
            retainAfterFirstOpen: true
            evictOnMemoryPressure: true
            largeSurface: true
            animatePresentation: true
            singleExternalReveal: true
            externalProgress: 0.7
            span: 800; depth: 500; along: 100
            open: false
            source: Qt.resolvedUrl("TeardownWrapper.qml")
        }
        AbyssBodyHost {
            id: idleTimerHost
            anchors.fill: parent
            identity: "clipboard"
            controller: ctrl
            edge: "right"
            outputName: "TEST-CW"
            stableContentSize: true
            showLoadingSurface: true
            syncWrapperLoad: true
            warmContent: true
            retainAfterFirstOpen: true
            idleUnloadEnabled: true
            idleUnloadMs: 60
            largeSurface: true
            animatePresentation: true
            singleExternalReveal: true
            externalProgress: 0.8
            span: 500; depth: 400; along: 100
            open: false
            source: Qt.resolvedUrl("TeardownWrapper.qml")
        }
        Loader {
            id: dynamicOutput
            anchors.fill: parent
            active: true
            sourceComponent: Component {
                AbyssBodyHost {
                    anchors.fill: parent
                    identity: "localMusic"
                    controller: ctrl
                    edge: "bottom"
                    outputName: "TEST-CW-DYN"
                    stableContentSize: true
                    showLoadingSurface: true
                    syncWrapperLoad: true
                    warmContent: true
                    retainAfterFirstOpen: true
                    largeSurface: true
                    animatePresentation: true
                    singleExternalReveal: true
                    externalProgress: 0.8
                    span: 800; depth: 500; along: 100
                    open: false
                    source: Qt.resolvedUrl("TeardownWrapper.qml")
                }
            }
        }
    }
    property int step: 0
    Timer {
        interval: 60
        running: true
        repeat: true
        onTriggered: {
            try {
                root.step++
                if (root.step === 1) {
                    filesLike.open = true
                    filesLike.backgroundPreload = true
                    nexusLike.open = true
                    nexusLike.openedOnce = true
                    nexusLike.retainAfterFirstOpen = true
                    // evictNow() while _contentWanted is true and _contentActive is still false must NEVER load
                    evictRaceHost.open = true
                    evictRaceHost.evictNow()
                    if (evictRaceHost._contentActive || evictRaceHost.contentItem.item !== null)
                        throw new Error("evictNow synchronously loaded content while _contentWanted was true")
                    evictRaceHost.open = false
                    evictRaceHost.externalProgress = 0
                    // Real idleUnloadTimer host + dynamic output host
                    idleTimerHost.open = true
                    dynamicOutput.item.open = true
                } else if (root.step === 3) {
                    if (!filesLike._contentActive || !filesLike.contentItem.item || !filesLike.openedOnce || !filesLike.warmHeld)
                        throw new Error("filesLike failed to load/latch warm state")
                    if (!nexusLike._contentActive || !nexusLike.contentItem.item || !nexusLike.warmHeld)
                        throw new Error("nexusLike failed to load/latch warm state")
                    if (evictRaceHost._contentActive || evictRaceHost.contentItem.item !== null)
                        throw new Error("evictRaceHost loaded after evictNow+close")
                    // Queued backgroundPreload cancelled by same-tick MemoryPressureService.pressureExceeded()
                    evictRaceHost._idleEvicted = false
                    evictRaceHost.backgroundPreload = true
                    MemoryPressureService.pressureExceeded()
                    if (evictRaceHost.backgroundPreload || !evictRaceHost._idleEvicted)
                        throw new Error("pressureExceeded missed queued backgroundPreload")
                    // Close filesLike + idleTimerHost (60ms real idleUnloadTimer)
                    filesLike.open = false
                    filesLike.externalProgress = 0
                    idleTimerHost.open = false
                    idleTimerHost.externalProgress = 0
                    // Multi-output teardown: evictNow -> immediate reopen -> immediate output destruction
                    const dh = dynamicOutput.item
                    dh.open = false
                    dh.externalProgress = 0
                    dh.evictNow()
                    dh.open = true
                    dh.externalProgress = 0.9
                    dynamicOutput.active = false
                } else if (root.step === 5) {
                    if (evictRaceHost._contentActive || evictRaceHost.contentItem.item !== null)
                        throw new Error("evictRaceHost loaded queued warmup after pressureExceeded")
                    if (filesLike.visualResident)
                        throw new Error("filesLike stayed visualResident after close")
                    MemoryPressureService.pressureExceeded()
                    if (!filesLike._idleEvicted || filesLike.warmHeld || filesLike.openedOnce || filesLike.backgroundPreload)
                        throw new Error("memory pressure eviction left stale warm flags")
                    // Remount dynamic output to test destruction mid-contentTeardownTimer
                    dynamicOutput.active = true
                    dynamicOutput.item.open = true
                    dynamicOutput.item.externalProgress = 0.9
                } else if (root.step === 7) {
                    const dh = dynamicOutput.item
                    dh.open = false
                    dh.externalProgress = 0
                    dh.evictNow()
                    dynamicOutput.active = false
                } else if (root.step === 8) {
                    if (filesLike._contentActive || filesLike.contentItem.item !== null)
                        throw new Error("filesLike did not complete deferred teardown after eviction")
                    if (!idleTimerHost._idleEvicted || idleTimerHost.warmHeld || idleTimerHost.openedOnce || idleTimerHost._contentActive || idleTimerHost.contentItem.item !== null)
                        throw new Error("real idleUnloadTimer did not clear warm flags and unload")
                    idleTimerHost.open = true
                    if (idleTimerHost._contentWanted)
                        throw new Error("idleTimerHost bypassed _coldOpenSlideReady on frame 0 after idleUnloadTimer")
                    idleTimerHost.open = false
                    filesLike.open = true
                    if (filesLike._contentWanted)
                        throw new Error("reopen after eviction bypassed _coldOpenSlideReady on frame 0")
                    filesLike.externalProgress = 0.06
                } else if (root.step === 10) {
                    if (!filesLike._contentActive || !filesLike.contentItem.item)
                        throw new Error("filesLike failed to load after progress gate")
                    filesLike.open = false
                    filesLike.externalProgress = 0
                    filesLike.evictNow()
                    if (!filesLike._contentTeardownPending)
                        throw new Error("evictNow did not enter deferred teardown")
                    filesLike.open = true
                    filesLike.externalProgress = 0.1
                } else if (root.step === 12) {
                    if (filesLike._contentTeardownPending || !filesLike._contentActive || !filesLike.contentItem.item || filesLike.contentItem.item.cancelCalls < 1)
                        throw new Error("reopen during teardown did not cancel cleanly")
                    filesLike.open = false
                    filesLike.externalProgress = 0
                    filesLike.evictNow()
                } else if (root.step === 15) {
                    if (filesLike._contentActive || filesLike._contentTeardownPending || filesLike.contentItem.item !== null)
                        throw new Error("final evictNow did not unload cleanly")
                    console.info("BODYHOST_CONTENT_WANTED_PASS")
                    Qt.quit()
                }
            } catch (e) {
                console.error("BODYHOST_CONTENT_WANTED_FAIL", e.message)
                Qt.exit(1)
            }
        }
    }
}
''', encoding="utf-8")
    env3 = os.environ.copy()
    for k in ["WAYLAND_DISPLAY", "DISPLAY", "QS_CONFIG_PATH", "QS_CONFIG_NAME", "QS_MANIFEST", "QT_QUICK_BACKEND"]:
        env3.pop(k, None)
    env3.update(
        QT_QPA_PLATFORM="offscreen",
        XDG_CONFIG_HOME=str(folder3 / "config"),
        XDG_STATE_HOME=str(folder3 / "state"),
        XDG_CACHE_HOME=str(folder3 / "cache"),
        XDG_DATA_HOME=str(folder3 / "data"),
    )
    res3 = subprocess.run(["qs", "-p", str(folder3), "--no-color"], env=env3, text=True, capture_output=True, timeout=25)
    log3 = res3.stdout + res3.stderr
    bad3 = ["BODYHOST_CONTENT_WANTED_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "Cannot assign", "Cannot override FINAL", "Cannot create delegate", "destroyed during incubation"]
    if res3.returncode != 0 or "BODYHOST_CONTENT_WANTED_PASS" not in log3 or any(b in log3 for b in bad3):
        print(log3)
        raise SystemExit(1)

print("ALIS_LOADING_SCREEN_RUNTIME_PASS")
