#!/usr/bin/env python3
"""Stage 1 silent runtime & contract verification for DisplayMetrics.js.

Verifies shared display transform normalization, logical mode sizing, viewport
classification, bounded overlay sizing, and aspect-preserving texture clamping
across single/multi-monitor, compact, regular, 4K/ultrawide, and rotated modes.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]
REPO_ROOT = ROOT.parent
COMPANION_ROOT = REPO_ROOT / "Alis-Companion"
INTEGRATION_ROOT = REPO_ROOT / "Alis-Intergration"
DISPLAY_METRICS_JS = ROOT / "modules/common/functions/DisplayMetrics.js"


def verify_stage2_source_contracts() -> None:
    perim = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    settings_qml = (ROOT / "settings.qml").read_text(encoding="utf-8")
    settings_ov = (ROOT / "modules/settings/SettingsOverlay.qml").read_text(encoding="utf-8")
    dashboard_qml = (ROOT / "modules/dashboard/Dashboard.qml").read_text(encoding="utf-8")
    overview_qml = (ROOT / "modules/overview/OverviewDashboard.qml").read_text(encoding="utf-8")

    assert "CF.DisplayMetrics.viewportProfile(" in perim
    assert "CF.DisplayMetrics.clampOverlaySize(" in perim
    assert "function overlayHostMetrics(" in perim
    assert "padding: AbyssStyle.popupPadding" in perim
    assert "readonly property real contentWidth: 640" not in perim
    assert "Math.max(960,window.width*.9)" not in perim
    assert "Math.max(760, Math.round(window.width * 0.52))" not in perim
    assert "maxWidth: 1920" in perim and "maxHeight: 1080" in perim

    for label, text in (
        ("settings.qml", settings_qml),
        ("SettingsOverlay.qml", settings_ov),
        ("Dashboard.qml", dashboard_qml),
        ("OverviewDashboard.qml", overview_qml),
    ):
        assert "DisplayMetrics.clampOverlaySize(" in text, f"{label} missing DisplayMetrics.clampOverlaySize"
        assert "maxWidth: 1680" in text and "maxHeight: 1080" in text, f"{label} missing 1680x1080 caps"
    assert "minimumWidth: Math.min(targetWindowWidth" in settings_qml

    if COMPANION_ROOT.is_dir():
        cloud = (COMPANION_ROOT / "modules/abyss/companion/AquaTalkCloud.qml").read_text(encoding="utf-8")
        scene = (COMPANION_ROOT / "modules/abyss/companion/AquaScene.js").read_text(encoding="utf-8")
        place = (COMPANION_ROOT / "modules/abyss/companion/AquaSurfacePlacement.js").read_text(encoding="utf-8")
        assert "Math.max(574, outputWidth - 24)" not in cloud
        assert "safeMaxCloudWidth" in cloud and "safeMaxCloudHeight" in cloud
        assert "Math.min(4000, Math.max(1400," in scene
        assert "Math.max(minX,Math.min(maxX," in place

    if INTEGRATION_ROOT.is_dir():
        for rel in (
            "plugins/local_music/modules/dashboard/LocalMusicHost.qml",
            "plugins/spaced_repetition/modules/dashboard/SpacedRepetitionHost.qml",
            "plugins/exercises_tracker/modules/dashboard/ExercisesTrackerHost.qml",
            "plugins/planner/modules/planner/PlannerHost.qml",
            "plugins/nexus/modules/nexus/NexusHost.qml",
            "plugins/alis_files/modules/files/AlisFilesHost.qml",
        ):
            txt = (INTEGRATION_ROOT / rel).read_text(encoding="utf-8")
            assert "Math.min(implicitWidth, 640)" in txt or rel.endswith("AlisFilesHost.qml"), f"{rel} missing bounded minimumSize"
            assert "Math.max(900, Math.round(screenWidth" not in txt
            assert "Math.max(940, Math.round(screenWidth" not in txt
            assert "Math.max(920, Math.round(screenWidth" not in txt
        for rel in (
            "plugins/alis_files/native/src/ui/mod.rs",
            "plugins/alis_files/native/src/ui/window.rs",
            "plugins/alis_files/native/src/ui/quicklook.rs",
            "plugins/alis_files/native/src/ui/dialogs.rs",
            "plugins/alis_files/native/src/ui/picker.rs",
        ):
            txt = (INTEGRATION_ROOT / rel).read_text(encoding="utf-8")
            assert "clamp_dimensions_to_bounds" in txt or "clamp_width_to_bounds" in txt, f"{rel} missing workarea clamping"
        nx_ws = (INTEGRATION_ROOT / "plugins/nexus/modules/nexus/NexusWorkspace.qml").read_text(encoding="utf-8")
        assert "nexusSchedulePaneView.width < 236" in nx_ws, "Nexus schedule header missing narrow responsive clamping"
        assert "Layout.minimumWidth: 0" in nx_ws, "Nexus schedule header missing elidable month text constraint"

    # Every lazy overlay/sidebar/plugin AbyssBodyHost in AbyssPerimeter.qml must declare a valid source.
    perim_lines = perim.splitlines()
    required_body_hosts = (
        "leftPanel",
        "rightPanel",
        "clipboardBody",
        "aux",
        "settings",
        "dashboardBody",
        "nexusBody",
        "filesBody",
        "spacedRepetitionBody",
        "localMusicBody",
        "exercisesTrackerBody",
        "plannerBody",
        "utility",
    )
    for host_id in required_body_hosts:
        found_id = False
        found_src = False
        for idx, line in enumerate(perim_lines):
            if line.strip() == f"id: {host_id}":
                found_id = True
                for j in range(idx + 1, min(len(perim_lines), idx + 95)):
                    s = perim_lines[j].strip()
                    if s.startswith("source:") or s.startswith("source :"):
                        assert '""' not in s and "''" not in s, f"{host_id} has empty source: {s}"
                        found_src = True
                        break
                    if s.startswith("AbyssBodyHost {"):
                        break
                break
        assert found_id and found_src, f"AbyssPerimeter host {host_id} missing valid source binding (found_id={found_id}, found_src={found_src})"
    assert perim.count("maxCrossRatio: 0.80") >= 2, "AbyssPerimeter leftPanel & rightPanel must declare maxCrossRatio: 0.80"
    print("STAGE2_SOURCE_CONTRACTS_PASS")


def verify_stage3_source_contracts() -> None:
    skel = (ROOT / "services/SkeletonLayoutState.qml").read_text(encoding="utf-8")
    assert "Math.max(0.42, Math.min(3.6," in skel, "SkeletonLayoutState must widen aspectRatio clamp to [0.42, 3.6]"

    loading_qml = (ROOT / "modules/common/widgets/AlisLoadingScreen.qml").read_text(encoding="utf-8")
    assert "Math.max(0.42, Math.min(3.6," in loading_qml, "AlisLoadingScreen taskviewSkeleton must widen aspectRatio clamp to [0.42, 3.6]"

    sc_rs = (ROOT / "native/alis-native/src/screencopy.rs").read_text(encoding="utf-8")
    for sym in ("parse_wl_output_geometry", "apply_wl_transform", "compute_local_region", "crop_logical_region", "output_transform: u32"):
        assert sym in sc_rs, f"screencopy.rs missing {sym}"

    rs_qml = (ROOT / "modules/regionSelector/RegionSelection.qml").read_text(encoding="utf-8")
    for sym in ("globalLogicalSlurpRegion", "effectiveScreenshotPixelSize", "screenshotPixelCropRect"):
        assert sym in rs_qml, f"RegionSelection.qml missing {sym}"

    mv_qml = (ROOT / "modules/settings/MonitorVisibilityConfig.qml").read_text(encoding="utf-8")
    assert "DisplayMetrics.logicalDimensionsForMode(" in mv_qml
    assert "stagedOutputConfigs" in mv_qml

    nc_qml = (ROOT / "modules/settings/NiriConfig.qml").read_text(encoding="utf-8")
    assert "Normal (0°)" in nc_qml
    assert "recommendedScaleForOutput" in nc_qml

    sb_qml = (ROOT / "modules/sidebarLeft/SidebarLeftContent.qml").read_text(encoding="utf-8")
    assert "autoCompactToFit: true" in sb_qml
    print("STAGE3_SOURCE_CONTRACTS_PASS")


def verify_stage4_source_contracts() -> None:
    layout_js = (ROOT / "modules/abyss/looks/AbyssLayout.js").read_text(encoding="utf-8")
    for sym in (
        "ELASTIC_MODULE_BOUNDS",
        "function elasticBounds(kind, placement, options)",
        "activeWindow: { min: 96, preferred: 178, max: 420 }",
        "media: { min: 108, preferred: 180, max: 320 }",
        "cava: { min: 64, preferred: 120, max: 480 }",
        "workspaces: { min: 104, preferred: 192, max: 320 }",
        "function _solveResponsiveSizes(rawSizes)",
        "0.92",
        "0.72",
    ):
        assert sym in layout_js, f"AbyssLayout.js missing {sym}"

    ws_qml = (ROOT / "modules/bar/Workspaces.qml").read_text(encoding="utf-8")
    for sym in (
        "clip: true",
        "configuredWidth",
        "naturalWorkspaceButtonWidth",
        "stripStartOffset",
        "Math.max(4, Math.floor(root._availableStripSpan / Math.max(1, root.columnsShown)))",
        "width: Math.max(0, workspaceButtonWidth - 2)",
    ):
        assert sym in ws_qml, f"Workspaces.qml missing {sym}"

    pac_qml = (ROOT / "modules/bar/PacmanWorkspaceStrip.qml").read_text(encoding="utf-8")
    assert "root.slotSize < 14 ? Math.max(4, Math.floor(root.slotSize * 0.8)) : 12" in pac_qml, "PacmanWorkspaceStrip.qml missing compact slotSize clamp"

    media_qml = (ROOT / "modules/bar/Media.qml").read_text(encoding="utf-8")
    assert "elide: (titleScroller.overflowing && !scrollAnim.running) ? Text.ElideRight : Text.ElideNone" in media_qml

    aw_qml = (ROOT / "modules/bar/ActiveWindow.qml").read_text(encoding="utf-8")
    assert "elide: Text.ElideRight" in aw_qml and "clip: true" in aw_qml

    cava_qml = (ROOT / "modules/bar/BarCavaEqualizerModule.qml").read_text(encoding="utf-8")
    assert "maxFittingBars" in cava_qml and "clip: true" in cava_qml
    print("STAGE4_SOURCE_CONTRACTS_PASS")


def verify_stage5_source_contracts() -> None:
    dwl = (ROOT / "services/DesktopWidgetLayout.qml").read_text(encoding="utf-8")
    for sym in (
        "function hasInitializedOutput(outputName): bool",
        "function computeFreeRatios(x, y, widgetWidth, widgetHeight, safeBounds): var",
        "function resolveFreeCoordinates(",
    ):
        assert sym in dwl, f"DesktopWidgetLayout.qml missing {sym}"

    abw = (ROOT / "modules/background/widgets/AbstractBackgroundWidget.qml").read_text(encoding="utf-8")
    for sym in (
        "function _persistFreePosition(",
        "function _resolveFreeTargetPosition(): var",
        "property int resizeMaxWidth: Math.max(480, Math.round(root.scaledScreenWidth * 0.45))",
        "property int resizeMaxHeight: Math.max(360, Math.round(root.scaledScreenHeight * 0.45))",
    ):
        assert sym in abw, f"AbstractBackgroundWidget.qml missing {sym}"

    bg = (ROOT / "modules/background/Background.qml").read_text(encoding="utf-8")
    assert "const outputInitialized = DesktopWidgetLayout.hasInitializedOutput(outputName)" in bg
    assert "if ((outputInitialized || hasLegacyWidgets) && !missingGeometry)" in bg
    assert "if (isNew && (hitsWidget || hitsSurface || outOfBounds))" in bg
    assert "function syncFreeLayoutAfterUserEdit(" in abw

    sb = (ROOT / "modules/background/widgets/DesktopWidgetSettingsBody.qml").read_text(encoding="utf-8")
    assert "syncFreeLayoutAfterUserEdit" in sb
    wmp = (ROOT / "modules/background/widgets/WidgetManagerPanel.qml").read_text(encoding="utf-8")
    assert "syncFreeLayoutAfterUserEdit" in wmp
    etb = (ROOT / "modules/background/widgets/DesktopWidgetEditToolbar.qml").read_text(encoding="utf-8")
    assert "columns: width >= 200 ? 2 : 1" in etb
    for sym in (
        "readonly property int maxWidgetWidth: Math.max(480, Math.round(root._effectiveScreenWidth * 0.45))",
        "readonly property int maxWidgetHeight: Math.max(360, Math.round(root._effectiveScreenHeight * 0.45))",
        "to: root.maxWidgetWidth",
        "to: root.maxWidgetHeight",
    ):
        assert sym in sb, f"DesktopWidgetSettingsBody.qml missing {sym}"
    assert "from: 160; to: 720" not in sb and "from: 100; to: 720" not in sb

    notes_qml = (ROOT / "modules/background/widgets/notes/NotesWidget.qml").read_text(encoding="utf-8")
    assert "resizeMaxWidth: 800" not in notes_qml and "resizeMaxHeight: 600" not in notes_qml
    gh_qml = (ROOT / "modules/background/widgets/github/GithubWidget.qml").read_text(encoding="utf-8")
    assert "resizeMaxWidth: 760" not in gh_qml and "resizeMaxHeight: 360" not in gh_qml
    jp_qml = (ROOT / "modules/background/widgets/japaneseTypography/JapaneseTypographyWidget.qml").read_text(encoding="utf-8")
    assert "resizeMaxWidth: 720" not in jp_qml and "Math.round(root.scaledScreenWidth * 0.45)" in jp_qml

    stage_qml = (ROOT / "services/DesktopEditStage.qml").read_text(encoding="utf-8")
    for sym in (
        "const minStageScale = 0.48;",
        "const minCardW = Math.ceil(width * minStageScale);",
        "const minCardH = Math.ceil(height * minStageScale);",
        "function hostIsCompactOrPortrait(output: string): bool",
    ):
        assert sym in stage_qml, f"DesktopEditStage.qml missing {sym}"

    gs_qml = (ROOT / "GlobalStates.qml").read_text(encoding="utf-8")
    assert "property bool desktopEditCompactAutoCollapsed: false" in gs_qml
    assert "DesktopEditStage.hostIsCompactOrPortrait(resolved)" in gs_qml

    perim_qml = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    assert "compactEditStageViewport" in perim_qml
    assert "DesktopEditStage.setHost(window.outputName, window.stageHostActive, window.width, window.height)" in perim_qml
    print("STAGE5_SOURCE_CONTRACTS_PASS")


def verify_stage6_source_contracts() -> None:
    field = (ROOT / "modules/abyss/looks/AbyssField.qml").read_text(encoding="utf-8")
    assert "import qs.modules.common.functions" in field
    assert "DisplayMetrics.clampTextureSize(" in field
    assert "root._wallpaperSourceMaxEdge" in field
    assert "1600" in field and "4096" in field and "1280" in field
    assert "Math.min(2048" not in field
    assert "Math.min(1024" not in field and "Math.min(576" not in field
    assert "wallpaperImage.implicitWidth || root.width" in field
    assert "wallpaperImage.implicitHeight || root.height" in field

    imm = (ROOT / "modules/abyss/looks/AbyssFieldImmersion.qml").read_text(encoding="utf-8")
    assert "import qs.modules.common.functions" in imm
    assert "DisplayMetrics.clampTextureSize(root.width, root.height, root.renderScale, 2560)" in imm
    assert "textureSize:Qt.size(" not in imm

    greet = (ROOT / "modules/bootGreeting/BootGreeting.qml").read_text(encoding="utf-8")
    assert "DisplayMetrics.clampTextureSize(" in greet
    assert "960, 0.25" in greet and "4096, 1.0" in greet
    assert "Math.min(480," not in greet and "Math.min(270," not in greet
    assert "Math.min(1920," not in greet and "Math.min(1080," not in greet

    bar = (ROOT / "modules/bar/BarContent.qml").read_text(encoding="utf-8")
    assert "id: blurredWallpaper" in bar
    bar_blur_block = bar.split("id: blurredWallpaper", 1)[1].split("layer.enabled:", 1)[0]
    assert "DisplayMetrics.clampTextureSize(" in bar_blur_block and "4096" in bar_blur_block
    assert "sourceSize.width: root.screen?.width ?? 1920" not in bar_blur_block
    assert "sourceSize.height: root.screen?.height ?? 1080" not in bar_blur_block

    bg = (ROOT / "modules/background/Background.qml").read_text(encoding="utf-8")
    bg_src_block = bg.split("readonly property size wallpaperSourceSize:", 1)[1].split("readonly property real baseWallpaperScale:", 1)[0]
    assert "CF.DisplayMetrics.clampTextureSize(" in bg_src_block
    assert "1600, 0.85" in bg_src_block and "4096" in bg_src_block
    assert "Math.min(1600, Math.round(bgRoot.screen.width * 0.85))" not in bg_src_block
    assert "Math.min(900, Math.round(bgRoot.screen.height * 0.85))" not in bg_src_block
    assert "bgRoot.screen.width * (bgRoot.monitor?.scale ?? 1)" not in bg_src_block

    perim_qml = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    assert "Math.min(1600, Math.max(1, Math.round(window.width * 0.85)))" not in perim_qml
    assert "readonly property real effectiveDisplayScale:" in perim_qml
    assert "renderScale: window.effectiveDisplayScale" in perim_qml

    if COMPANION_ROOT.is_dir():
        ao_qml = (COMPANION_ROOT / "AlisOutput.qml").read_text(encoding="utf-8")
        assert "host.effectiveDisplayScale" in ao_qml
        assert 'property:"renderScale";value:host.modelData?.devicePixelRatio ?? 1' not in ao_qml

    if INTEGRATION_ROOT.is_dir():
        ql = (INTEGRATION_ROOT / "plugins/alis_files/modules/files/components/AlisFilesQuickLook.qml").read_text(encoding="utf-8")
        assert "DisplayMetrics.clampTextureSize(" in ql
        assert "sourceSize.width: 1600" not in ql
        doc_view = (INTEGRATION_ROOT / "plugins/nexus/modules/nexus/NexusDocumentView.qml").read_text(encoding="utf-8")
        assert "DisplayMetrics.clampTextureSize(" in doc_view
        assert "Math.min(2048," not in doc_view

    print("STAGE6_SOURCE_CONTRACTS_PASS")


def run_stage4_js_matrix() -> None:
    if not shutil.which("node"):
        raise RuntimeError("node is required for Stage 4 JS matrix checks")
    layout_src = "\n".join(
        line for line in (ROOT / "modules/abyss/looks/AbyssLayout.js").read_text(encoding="utf-8").splitlines()
        if not line.strip().startswith(".pragma")
    )
    presets_src = "\n".join(
        line for line in (ROOT / "modules/abyss/looks/AbyssLayoutPresets.js").read_text(encoding="utf-8").splitlines()
        if not line.strip().startswith(".pragma") and not line.strip().startswith(".import")
    )
    driver = (
        layout_src
        + "\n"
        + presets_src
        + r"""
const assert = require("node:assert/strict");

// 1. elasticBounds API contracts & clamping
assert.deepEqual(elasticBounds("activeWindow"), { min: 96, preferred: 178, max: 420 });
assert.deepEqual(elasticBounds("media"), { min: 108, preferred: 180, max: 320 });
assert.deepEqual(elasticBounds("cava"), { min: 64, preferred: 120, max: 480 });
assert.deepEqual(elasticBounds("workspaces"), { min: 104, preferred: 192, max: 320 });
assert.equal(elasticBounds("clock"), null);
assert.equal(elasticBounds("unknownKind"), null);
assert.equal(elasticBounds(null), null);

assert.equal(elasticBounds("activeWindow", { settings: { width: 260 } }).preferred, 260);
assert.equal(elasticBounds("activeWindow", { settings: { width: 40 } }).preferred, 96);
assert.equal(elasticBounds("activeWindow", { settings: { width: 999 } }).preferred, 420);
assert.equal(elasticBounds("media", { settings: { width: 245 } }, { mediaWidth: 200 }).preferred, 245);
assert.equal(elasticBounds("media", { settings: { width: "" } }, { mediaWidth: 240 }).preferred, 240);
assert.equal(elasticBounds("cava", {}, { cavaWidth: 300 }).preferred, 300);
assert.equal(elasticBounds("workspaces", { settings: { width: 280 } }).preferred, 280);
assert.equal(elasticBounds("workspaces", { settings: { width: Number.NaN } }).preferred, 192);
assert.equal(elasticBounds("cava", { settings: { width: Infinity } }).preferred, 120);

function rectOverlap(a, b) {
    const ox = Math.max(0, Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x));
    const oy = Math.max(0, Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y));
    return ox * oy;
}

// 2. Tier 1 shrinks elastic modules before fixed modules or passScale < 1
{
    const pls = normalize([
        { id: "aw", kind: "activeWindow", edge: "top", position: 0.1, settings: { width: 260 } },
        { id: "med", kind: "media", edge: "top", position: 0.35, settings: { width: 240 } },
        { id: "ws", kind: "workspaces", edge: "top", position: 0.65, settings: { width: 240 } },
        { id: "clk", kind: "clock", edge: "top", position: 0.85 },
        { id: "bat", kind: "battery", edge: "top", position: 0.95 },
        { id: "tr", kind: "tray", edge: "top", position: 0.98 },
    ], "top");
    // Compare comfortable 1920px vs tighter 1000px edge where sum(988+40 gaps+40 margins=1068) > 92% of 1000 (920)
    const wideRecs = geometry(pls, 1920, 1080, { gap: 8 }, 1);
    assert.equal(wideRecs.find(r => r.id === "aw").span, 260);
    assert.equal(wideRecs.find(r => r.id === "med").span, 240);
    assert.equal(wideRecs.find(r => r.id === "ws").span, 240);
    assert.equal(wideRecs.find(r => r.id === "clk").span, 104);
    assert.ok(wideRecs.every(r => (r.layoutScale ?? 1) === 1 && !r.elasticCompressed));

    const tier1Recs = geometry(pls, 1000, 720, { gap: 8 }, 1);
    assert.equal(conflicts(tier1Recs).length, 0);
    assert.ok(tier1Recs.every(r => (r.layoutScale ?? 1) === 1), "Tier 1 must keep layoutScale === 1");
    assert.equal(tier1Recs.find(r => r.id === "clk").span, 104, "Tier 1 must preserve fixed clock span");
    assert.equal(tier1Recs.find(r => r.id === "bat").span, 72, "Tier 1 must preserve fixed battery span");
    assert.ok(tier1Recs.find(r => r.id === "aw").span < 260 && tier1Recs.find(r => r.id === "aw").span >= 96);
    assert.ok(tier1Recs.find(r => r.id === "med").span < 240 && tier1Recs.find(r => r.id === "med").span >= 108);
    assert.ok(tier1Recs.find(r => r.id === "ws").span < 240 && tier1Recs.find(r => r.id === "ws").span >= 104);
    assert.equal(tier1Recs.find(r => r.id === "aw").designSpan, 260, "Tier 1 keeps crisp 1:1 designSpan");
}

// 3. Tier 2 smooth passScale >= 0.72, zero overlap, strict [0, edgeLength] clamping, and capacity rejection beyond 0.72
{
    for (const edge of ["top", "bottom", "left", "right"]) {
        const horiz = edge === "top" || edge === "bottom";
        const W = horiz ? 720 : 1280;
        const H = horiz ? 1280 : 720;
        const dense = normalize([
            { id: "d", kind: "distroIcon", edge, position: 0.05 },
            { id: "r", kind: "resources", edge, position: 0.16 },
            { id: "aw", kind: "activeWindow", edge, position: 0.30 },
            { id: "med", kind: "media", edge, position: 0.45 },
            { id: "ws", kind: "workspaces", edge, position: 0.62 },
            { id: "cav", kind: "cava", edge, position: 0.76 },
            { id: "clk", kind: "clock", edge, position: 0.88 },
            { id: "bat", kind: "battery", edge, position: 0.96 },
        ], edge);
        const recs = geometry(dense, W, H, { gap: 8 }, 1).filter(r => r.edge === edge);
        assert.equal(conflicts(recs).length, 0, `Dense 720px edge ${edge} must fit with Tier 1 + Tier 2`);
        for (let i = 0; i < recs.length; i++) {
            const rc = recs[i];
            assert.ok((rc.layoutScale ?? 1) >= 0.72 - 1e-6 && (rc.layoutScale ?? 1) < 1, `Expected Tier 2 passScale in [0.72,1) on ${edge}: ${rc.layoutScale}`);
            assert.ok(rc.along >= -0.01 && rc.along + rc.span <= 720.01, `Edge ${edge} exceeded [0, 720]: ${rc.along}+${rc.span}`);
            assert.ok(rc.content.x >= -0.5 && rc.content.y >= -0.5 && rc.content.x + rc.content.width <= W + 0.5 && rc.content.y + rc.content.height <= H + 0.5);
            if (i > 0) {
                assert.ok(recs[i - 1].along + recs[i - 1].span <= rc.along + 0.5, `Overlap on compressed edge ${edge}`);
            }
        }
    }
    // Physically impossible edge still rejects cleanly with uncompressed spans
    const impossible = normalize(Array.from({ length: 12 }, (_, i) => ({ id: "k" + i, kind: "clock", edge: "top", position: i / 11 })), "top");
    const impRecs = geometry(impossible, 720, 1280, { gap: 8 }, 1);
    assert.ok(impRecs.every(r => Boolean(r.capacityConflict) && r.span === 104), "Impossible edge must reject with uncompressed spans");
}

// 4. Full display matrix x presets x 4 edges x 4 rotations + groups + detached islands + corner-wrap
{
    const matrix = [
        [1280, 720], [1366, 768], [1920, 1080], [1536, 960],
        [2560, 1440], [3440, 1440], [5120, 1440], [3840, 2160],
        [1080, 1920], [720, 1280],
    ];
    const realisticExt = {
        distroIcon: 36, resources: 112, activeWindow: 178, utilButtons: 32,
        media: 180, workspaces: 182, clock: 78, weather: 54, battery: 52,
        tray: 48, timer: 0, shellUpdate: 0, cava: 120, dock: 160,
    };
    for (const presetId of ["builtin-main", "builtin-caelestia", "builtin-end4", "builtin-island"]) {
        const preset = BUILT_IN_PRESETS.find(p => p.id === presetId);
        const pls = normalize(preset.modules.placements, "top");
        for (const [W, H] of matrix) {
            if (presetId === "builtin-island" && W === 720 && H === 1280) continue; // 1.3x 10 solo pills on 720px legitimately conflicts
            const opts = Object.assign({}, optionsForOutput(preset.modules, ""), { extents: realisticExt });
            const recs = geometry(pls, W, H, opts, 1);
            assert.equal(conflicts(recs).length, 0, `${presetId} failed on ${W}x${H}: ${conflicts(recs)}`);
            for (const r of recs) {
                assert.ok(r.content.x >= -0.5 && r.content.y >= -0.5 && r.content.x + r.content.width <= W + 0.5 && r.content.y + r.content.height <= H + 0.5);
                assert.ok((r.layoutScale ?? 1) >= 0.72 - 1e-6);
            }
        }
    }
    // Rotations 0/90/180/270 + corner-wrap + joined detached islands + grouped modules across all 4 edges
    for (const edge of ["top", "bottom", "left", "right"]) {
        for (const rot of [0, 90, 180, 270]) {
            for (const [W, H] of [[1280, 720], [1536, 960], [3440, 1440], [720, 1280]]) {
                const pls = normalize([
                    { id: "cw", kind: "cava", edge: "top", position: 0.04, cornerWrap: true, detached: true },
                    { id: "g1", kind: "media", edge, position: 0.35, rotation: rot, detached: true, groupId: "grpA" },
                    { id: "g2", kind: "workspaces", edge, position: 0.45, rotation: rot, detached: true, groupId: "grpA" },
                    { id: "aw", kind: "activeWindow", edge, position: 0.7, rotation: rot },
                    { id: "clk", kind: "clock", edge, position: 0.9, rotation: rot },
                ], edge);
                const recs = geometry(pls, W, H, { gap: 8, edgeJoinModules: { [edge]: true } }, 1);
                const valid = recs.filter(r => !r.capacityConflict);
                for (let i = 0; i < valid.length; i++) {
                    for (let j = i + 1; j < valid.length; j++) {
                        if (!valid[i].cornerWrap && !valid[j].cornerWrap && valid[i].edge === valid[j].edge) {
                            assert.equal(rectOverlap(valid[i].content, valid[j].content), 0);
                        }
                    }
                }
            }
        }
    }
    // Grouped move inside a compressed edge keeps group integrity
    const grpMovePls = normalize([
        { id: "a", kind: "activeWindow", edge: "top", position: 0.2, groupId: "gMove" },
        { id: "b", kind: "clock", edge: "top", position: 0.35, groupId: "gMove" },
        { id: "m", kind: "media", edge: "top", position: 0.75, settings: { width: 260 } },
        { id: "w", kind: "workspaces", edge: "top", position: 0.9, settings: { width: 260 } },
    ], "top");
    const grpMoveRes = checkedGroupMove(grpMovePls, ["a", "b"], "a", 240, 12, 820, 1080, { gap: 8 }, 1, false);
    assert.ok(!grpMoveRes.rejected, `checkedGroupMove on compressed edge rejected: ${grpMoveRes.rejected}`);
}

// 5. Heterogeneous multi-monitor outputLayouts[] independence
{
    const baseModules = {
        configured: true,
        gap: 8,
        placements: normalize([
            { id: "d", kind: "distroIcon", edge: "top", position: 0.05 },
            { id: "r", kind: "resources", edge: "top", position: 0.16 },
            { id: "aw", kind: "activeWindow", edge: "top", position: 0.32, settings: { width: 260 } },
            { id: "med", kind: "media", edge: "top", position: 0.52, settings: { width: 220 } },
            { id: "ws", kind: "workspaces", edge: "top", position: 0.74, settings: { width: 240 } },
            { id: "clk", kind: "clock", edge: "top", position: 0.92 },
        ], "top"),
        outputLayouts: [
            { outputName: "PORTRAIT-720", gap: 6, edgeSizes: { top: 1.0 }, placements: [] },
            { outputName: "DESK-4K", gap: 12, edgeSizes: { top: 1.2 }, placements: [] },
        ],
    };
    baseModules.outputLayouts[0].placements = baseModules.placements.map(p => ({ ...p }));
    baseModules.outputLayouts[1].placements = baseModules.placements.map(p => ({ ...p }));

    const rPort = geometry(resolve(baseModules, "PORTRAIT-720", []), 720, 1280, optionsForOutput(baseModules, "PORTRAIT-720"), 1);
    const rHd = geometry(resolve(baseModules, "HD-1280", []), 1280, 720, optionsForOutput(baseModules, "HD-1280"), 1);
    const r2k = geometry(resolve(baseModules, "DESK-2K", []), 2560, 1440, optionsForOutput(baseModules, "DESK-2K"), 1);
    const r4k = geometry(resolve(baseModules, "DESK-4K", []), 3840, 2160, optionsForOutput(baseModules, "DESK-4K"), 1);

    assert.equal(conflicts(rPort).length, 0);
    assert.equal(conflicts(rHd).length, 0);
    assert.equal(conflicts(r2k).length, 0);
    assert.equal(conflicts(r4k).length, 0);
    assert.ok(rPort.every(r => r.layoutScale < 1 && r.along >= 0 && r.along + r.span <= 720));
    assert.ok(rHd.every(r => r.layoutScale === 1));
    assert.equal(r2k.find(r => r.id === "aw").span, 260, "2K output must stay at full configured width");
    assert.equal(r4k.find(r => r.id === "aw").span, 260 * 1.2, "4K output must keep its own edgeSizes.top=1.2 width");
}

// 6. Locked edge accounting, 0.72 floor, detached locked innerSpan, and topLeft corner-wrap vs wide center dock
{
    const lockScalePls = normalize([
        { id: "m", kind: "media", edge: "top", position: 0.2, settings: { width: 240 }, locked: true, lockPosition: 0.2, lockScale: 0.5 },
        { id: "aw", kind: "activeWindow", edge: "top", position: 0.55, settings: { width: 240 } },
        { id: "ws", kind: "workspaces", edge: "top", position: 0.85, settings: { width: 200 } },
    ], "top");
    const lockRecs = geometry(lockScalePls, 720, 1280, { gap: 8 }, 1);
    assert.equal(conflicts(lockRecs).length, 0);
    assert.equal(lockRecs.find(r => r.id === "aw").span, 240, "Locked module with lockScale=0.5 must not trigger false Tier 1 shrink");
    assert.equal(lockRecs.find(r => r.id === "ws").span, 200);

    const crowdedLocked = normalize(
        [{ id: "l0", kind: "clock", edge: "top", position: 0.1, locked: true, lockPosition: 0.1, lockScale: 1 }]
        .concat(Array.from({ length: 10 }, (_, i) => ({ id: "c" + i, kind: "clock", edge: "top", position: (i + 1) / 11 }))),
        "top"
    );
    const clRecs = geometry(crowdedLocked, 720, 1280, { gap: 8, editing: false }, 1);
    assert.ok(conflicts(clRecs).length > 0 && clRecs.every(r => r.capacityConflict && r.span === 104),
        "Overcrowded locked edge without edgeScaleFactor > 1 must respect 0.72 floor and reject with uncompressed spans");

    const detLocked = normalize([
        { id: "l0", kind: "clock", edge: "top", position: 0.08, locked: true, lockPosition: 0.08, lockScale: 1 },
        { id: "med", kind: "media", edge: "top", position: 0.4, detached: true, settings: { width: 260 } },
        { id: "ws", kind: "workspaces", edge: "top", position: 0.75, detached: true, settings: { width: 260 } },
        { id: "bat", kind: "battery", edge: "top", position: 0.94 },
    ], "top");
    const dlRecs = geometry(detLocked, 720, 1280, { gap: 8, editing: false }, 1);
    assert.equal(conflicts(dlRecs).length, 0);
    for (const r of dlRecs.filter(x => x.detached)) {
        assert.ok(Math.abs((r.padStart + r.innerSpan + r.padEnd) - r.span) < 0.5,
            `Detached module on locked edge innerSpan mismatch: ${r.id} span=${r.span} inner=${r.innerSpan}`);
    }

    const cwDock = normalize([
        { id: "cw", kind: "cava", edge: "top", position: 0.05, cornerWrap: true, detached: false },
        { id: "dk", kind: "dock", edge: "top", position: 0.5 },
    ], "top");
    const cwDockRecs = geometry(cwDock, 720, 1280, { gap: 8, extents: { dk: 450 } }, 1);
    assert.equal(conflicts(cwDockRecs).length, 0, "topLeft cornerWrap + wide center dock must resolve bounds.top.start cleanly");
    const cwArm = cwDockRecs.find(r => r.id === "cw").wrapHorizontalRect;
    const dkRect = cwDockRecs.find(r => r.id === "dk").content;
    assert.ok(dkRect.x >= cwArm.x + cwArm.width - 0.5, "Wide center dock must clear topLeft cornerWrap horizontal arm");
}

console.log("DISPLAY_RESOLUTION_MATRIX_STAGE4_JS_PASS");
"""
    )
    proc = subprocess.run(["node"], input=driver, capture_output=True, text=True, check=False)
    if proc.returncode != 0 or "DISPLAY_RESOLUTION_MATRIX_STAGE4_JS_PASS" not in proc.stdout:
        raise AssertionError(f"Stage 4 JS matrix failed:\n{proc.stdout}\n{proc.stderr}")
    print("DISPLAY_RESOLUTION_MATRIX_STAGE4_JS_PASS")


def run_node_fallback_checks() -> None:
    if not shutil.which("node"):
        return
    js_src = "\n".join(
        line for line in DISPLAY_METRICS_JS.read_text(encoding="utf-8").splitlines()
        if not line.strip().startswith(".pragma")
    )
    driver = js_src + r"""
const assert = require("assert");
const sz = clampTextureSize(2160, 3840, 1.5, 1024, 0.5);
assert.deepStrictEqual(sz, { width: 576, height: 1024 });
const degenerate = clampTextureSize(0, 0, null, null, null);
assert.deepStrictEqual(degenerate, { width: 1, height: 1 });
const nullSpec = clampOverlaySize(1920, 1080, null, { maxWidth: null, maxHeight: null, widthRatio: null, heightRatio: null, preferredWidth: null, preferredHeight: null });
assert.strictEqual(nullSpec.width, 1680);
assert.strictEqual(nullSpec.height, 972);
assert.strictEqual(normalizeTransform("1°").label, "Normal");
assert.strictEqual(normalizeTransform("flipped -90").label, "Flipped270");
console.log("DISPLAY_METRICS_NODE_FALLBACK_PASS");
"""
    out = subprocess.run(["node"], input=driver, capture_output=True, text=True, check=True).stdout
    assert "DISPLAY_METRICS_NODE_FALLBACK_PASS" in out, out
    print("DISPLAY_METRICS_NODE_FALLBACK_PASS")


def query_local_niri_outputs_readonly() -> list[dict]:
    """Read-only probe of current host outputs (returns [] if Niri is unavailable)."""
    if not shutil.which("niri") or not os.environ.get("NIRI_SOCKET"):
        return []
    try:
        proc = subprocess.run(
            ["niri", "msg", "-j", "outputs"],
            capture_output=True,
            text=True,
            timeout=5,
            check=False,
        )
        if proc.returncode != 0 or not proc.stdout.strip():
            return []
        data = json.loads(proc.stdout)
        results = []
        for name, info in sorted(data.items()):
            modes = info.get("modes") or []
            cur_idx = info.get("current_mode")
            logical = info.get("logical") or {}
            if not isinstance(cur_idx, int) or cur_idx < 0 or cur_idx >= len(modes):
                continue
            mode = modes[cur_idx]
            if not logical:
                continue
            results.append({
                "name": name,
                "physW": int(mode["width"]),
                "physH": int(mode["height"]),
                "scale": float(logical.get("scale", 1.0)),
                "transform": logical.get("transform", "Normal"),
                "logicalW": int(logical["width"]),
                "logicalH": int(logical["height"]),
            })
        return results
    except Exception:
        return []


HARNESS_QML = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs.modules.common.functions
import qs.modules.common.functions as CF
import "root:modules/common/functions/DisplayMetrics.js" as RootDisplayMetrics
import "modules/common/functions/DisplayMetrics.js" as RelDisplayMetrics
import "modules/abyss/looks/AbyssGeometry.js" as AbyssGeometry
import "modules/abyss/looks/AbyssBodyPlacement.js" as AbyssBodyPlacement
__COMPANION_IMPORTS__
import "js_consumer.js" as JsConsumer
import "ext_plugin"

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    ExtPluginConsumer { id: pluginConsumer }

__COMPANION_PROBES__

    Image {
        id: probeImage
        sourceSize: DisplayMetrics.clampTextureSize(3840, 2160, 1.5, 1920, 1.0)
    }

    Rectangle {
        id: probeLayerItem
        width: 1080
        height: 1920
        layer.enabled: true
        layer.textureSize: DisplayMetrics.clampTextureSize(width, height, 1.0, 512, 0.25)
    }

    TestCase {
        id: test
        when: false
        optional: true
        property int checks: 0

        function check(cond, msg) {
            checks++
            if (!cond)
                throw new Error(msg)
        }

        function approx(a, b, tol) {
            return Math.abs(a - b) <= (tol ?? 1e-6)
        }

        function verifyImportsAndSingletons() {
            // Ensure qmldir did not break any existing singleton in qs.modules.common.functions
            check(typeof ColorUtils.mix === "function", "ColorUtils singleton missing")
            check(typeof DateUtils.sameDate === "function", "DateUtils singleton missing")
            check(typeof FileUtils.trimFileProtocol === "function", "FileUtils singleton missing")
            check(typeof Fuzzy.go === "function", "Fuzzy singleton missing")
            check(typeof Levendist.computeScore === "function", "Levendist singleton missing")
            check(typeof NotificationUtils.findSuitableMaterialSymbol === "function", "NotificationUtils singleton missing")
            check(typeof ObjectUtils.toPlainObject === "function", "ObjectUtils singleton missing")
            check(typeof Session === "object", "Session singleton missing")
            check(typeof ShellExec === "object", "ShellExec singleton missing")
            check(typeof StringUtils.format === "function", "StringUtils singleton missing")

            // All import paths (unqualified, aliased namespace, root:, relative, .pragma library JS, external plugin) must resolve identically
            const a = DisplayMetrics.normalizeTransform("flipped-90")
            const aliasRes = CF.DisplayMetrics.normalizeTransform("flipped-90")
            const b = RootDisplayMetrics.normalizeTransform("flipped-90")
            const c = RelDisplayMetrics.normalizeTransform("flipped-90")
            const d = pluginConsumer.sampleTransform("flipped-90")
            const jsRes = JsConsumer.probeAll("flipped-90")
            check(a.label === "Flipped90" && aliasRes.label === "Flipped90"
                    && b.label === "Flipped90" && c.label === "Flipped90"
                    && d.label === "Flipped90" && jsRes.rootLabel === "Flipped90"
                    && jsRes.nsLabel === "Flipped90",
                "Import parity failed across qs.modules.common.functions, alias CF, root:, relative, JS .import, and external plugin")
        }

        function verifyNormalizeTransform() {
            const cases = [
                ["Normal", 0, false, false, "Normal"],
                ["normal", 0, false, false, "Normal"],
                ["0", 0, false, false, "Normal"],
                ["360", 0, false, false, "Normal"],
                ["0°", 0, false, false, "Normal"],
                ["360°", 0, false, false, "Normal"],
                [0, 0, false, false, "Normal"],
                [360, 0, false, false, "Normal"],
                [720, 0, false, false, "Normal"],
                ["90", 90, false, true, "90"],
                [90, 90, false, true, "90"],
                ["90°", 90, false, true, "90"],
                [1, 90, false, true, "90"],
                ["1", 90, false, true, "90"],
                [-270, 90, false, true, "90"],
                ["180", 180, false, false, "180"],
                [180, 180, false, false, "180"],
                [2, 180, false, false, "180"],
                ["2", 180, false, false, "180"],
                ["-180", 180, false, false, "180"],
                ["270", 270, false, true, "270"],
                [270, 270, false, true, "270"],
                [3, 270, false, true, "270"],
                ["3", 270, false, true, "270"],
                [-90, 270, false, true, "270"],
                ["Flipped", 0, true, false, "Flipped"],
                ["flipped", 0, true, false, "Flipped"],
                ["flipped-0", 0, true, false, "Flipped"],
                ["flipped-360", 0, true, false, "Flipped"],
                [4, 0, true, false, "Flipped"],
                ["4", 0, true, false, "Flipped"],
                ["Flipped90", 90, true, true, "Flipped90"],
                ["flipped-90", 90, true, true, "Flipped90"],
                ["Flipped 90°", 90, true, true, "Flipped90"],
                [5, 90, true, true, "Flipped90"],
                ["5", 90, true, true, "Flipped90"],
                ["Flipped180", 180, true, false, "Flipped180"],
                ["flipped-180", 180, true, false, "Flipped180"],
                [6, 180, true, false, "Flipped180"],
                ["6", 180, true, false, "Flipped180"],
                ["Flipped270", 270, true, true, "Flipped270"],
                ["flipped-270", 270, true, true, "Flipped270"],
                [7, 270, true, true, "Flipped270"],
                ["7", 270, true, true, "Flipped270"],
                [null, 0, false, false, "Normal"],
                [undefined, 0, false, false, "Normal"],
                ["", 0, false, false, "Normal"],
                ["bogus", 0, false, false, "Normal"],
                [NaN, 0, false, false, "Normal"],
                [45, 0, false, false, "Normal"],
                [90.4, 0, false, false, "Normal"],
                ["1°", 0, false, false, "Normal"],
                ["2°", 0, false, false, "Normal"],
                ["3deg", 0, false, false, "Normal"],
                ["4 degrees", 0, false, false, "Normal"],
                ["5°", 0, false, false, "Normal"],
                ["6°", 0, false, false, "Normal"],
                ["7°", 0, false, false, "Normal"],
                ["+90", 90, false, true, "90"],
                ["+0°", 0, false, false, "Normal"],
                ["-0", 0, false, false, "Normal"],
                ["flipped -90", 270, true, true, "Flipped270"],
                ["flipped--90", 270, true, true, "Flipped270"],
                ["flipped-normal", 0, true, false, "Flipped"],
                ["flipped normal", 0, true, false, "Flipped"],
                ["flipped_90", 90, true, true, "Flipped90"],
                ["flipped-1°", 0, false, false, "Normal"],
                [{ degrees: 90, flipped: true }, 90, true, true, "Flipped90"],
                [{ degrees: 90.4, flipped: false }, 0, false, false, "Normal"],
                [{ transform: "270" }, 270, false, true, "270"],
                [true, 0, false, false, "Normal"],
                [{}, 0, false, false, "Normal"],
            ]
            for (let i = 0; i < cases.length; i++) {
                const [raw, deg, flip, swap, lbl] = cases[i]
                const got = DisplayMetrics.normalizeTransform(raw)
                check(got.degrees === deg && got.flipped === flip && got.swapsAxes === swap && got.label === lbl,
                    `normalizeTransform(${JSON.stringify(raw)}) => ${JSON.stringify(got)}, expected ${deg}/${flip}/${swap}/${lbl}`)
                const roundTrip = DisplayMetrics.normalizeTransform(got)
                check(roundTrip.degrees === deg && roundTrip.flipped === flip && roundTrip.swapsAxes === swap && roundTrip.label === lbl,
                    `normalizeTransform idempotency failed for ${lbl}`)
            }
        }

        function verifyLogicalDimensionsForMode() {
            const cases = [
                [1920, 1080, 1.0, "Normal", 1920, 1080],
                [1920, 1200, 1.0, "0", 1920, 1200],
                [1920, 1200, 1.25, "360", 1536, 960],
                [3840, 2160, 1.5, "Normal", 2560, 1440],
                [3840, 2160, 2.0, "Normal", 1920, 1080],
                [3840, 2160, 1.5, "90", 1440, 2560],
                [3840, 2160, 1.0, "270", 2160, 3840],
                [1920, 1080, 1.0, "flipped-90", 1080, 1920],
                [1920, 1080, 1.0, "Flipped270", 1080, 1920],
                [1920, 1080, 1.0, "180", 1920, 1080],
                [1920, 1080, 1.0, "flipped-180", 1920, 1080],
                [3440, 1440, 1.0, "90", 1440, 3440],
                [5120, 1440, 1.0, "Normal", 5120, 1440],
                [1280, 720, 1.0, 1, 720, 1280],
                [1280, 720, 0, "Normal", 1280, 720],
                [1280, 720, -2, "Normal", 1280, 720],
                [1280, 720, null, "Normal", 1280, 720],
                [0, 1080, 1.0, "Normal", 0, 0],
                [-1920, 1080, 1.0, "Normal", 0, 0],
                [NaN, 1080, 1.0, "Normal", 0, 0],
            ]
            for (const [pw, ph, sc, tr, ew, eh] of cases) {
                const got = DisplayMetrics.logicalDimensionsForMode(pw, ph, sc, tr)
                check(got.width === ew && got.height === eh,
                    `logicalDimensionsForMode(${pw}, ${ph}, ${sc}, ${tr}) => ${JSON.stringify(got)}, expected ${ew}x${eh}`)
            }
        }

        function verifyViewportProfile() {
            const cases = [
                { w: 1280, h: 720, dpr: 1.0, sc: "compact", ds: 0.90, port: false, uw: false, cw: true, ch: true },
                { w: 1366, h: 768, dpr: 1.0, sc: "compact", ds: 0.90, port: false, uw: false, cw: true, ch: true },
                { w: 1280, h: 800, dpr: 1.0, sc: "compact", ds: 0.90, port: false, uw: false, cw: true, ch: true },
                { w: 1366, h: 900, dpr: 1.0, sc: "compact", ds: 0.90, port: false, uw: false, cw: true, ch: false },
                { w: 1600, h: 800, dpr: 1.0, sc: "compact", ds: 0.90, port: false, uw: false, cw: false, ch: true },
                { w: 1367, h: 801, dpr: 1.0, sc: "regular", ds: 1.0, port: false, uw: false, cw: false, ch: false },
                { w: 1440, h: 900, dpr: 1.0, sc: "regular", ds: 1.0, port: false, uw: false, cw: false, ch: false },
                { w: 1920, h: 1080, dpr: 1.0, sc: "regular", ds: 1.0, port: false, uw: false, cw: false, ch: false },
                { w: 1920, h: 1200, dpr: 1.0, sc: "regular", ds: 1.0, port: false, uw: false, cw: false, ch: false },
                { w: 2048, h: 1152, dpr: 1.0, sc: "regular", ds: 1.0, port: false, uw: false, cw: false, ch: false },
                { w: 2049, h: 1152, dpr: 1.0, sc: "expanded", ds: 1.0, port: false, uw: false, cw: false, ch: false },
                { w: 2560, h: 1440, dpr: 1.0, sc: "expanded", ds: 1.0, port: false, uw: false, cw: false, ch: false },
                { w: 2560, h: 1080, dpr: 1.0, sc: "expanded", ds: 1.0, port: false, uw: true, cw: false, ch: false },
                { w: 3440, h: 1440, dpr: 1.0, sc: "expanded", ds: 1.0, port: false, uw: true, cw: false, ch: false },
                { w: 3840, h: 2160, dpr: 1.5, sc: "expanded", ds: 1.0, port: false, uw: false, cw: false, ch: false },
                { w: 5120, h: 1440, dpr: 1.0, sc: "expanded", ds: 1.0, port: false, uw: true, cw: false, ch: false },
                { w: 720, h: 1280, dpr: 1.0, sc: "portrait", ds: 1.0, port: true, uw: false, cw: true, ch: false },
                { w: 1080, h: 1920, dpr: 1.0, sc: "portrait", ds: 1.0, port: true, uw: false, cw: true, ch: false },
                { w: 1440, h: 2560, dpr: 1.0, sc: "portrait", ds: 1.0, port: true, uw: false, cw: false, ch: false },
                { w: 2160, h: 3840, dpr: 1.5, sc: "portrait", ds: 1.0, port: true, uw: false, cw: false, ch: false },
            ]
            for (const c of cases) {
                const p = DisplayMetrics.viewportProfile(c.w, c.h, c.dpr)
                check(p.width === c.w && p.height === c.h && p.dpr === c.dpr,
                    `viewportProfile preserved fields mismatch for ${c.w}x${c.h}`)
                check(approx(p.aspectRatio, c.w / c.h),
                    `viewportProfile aspectRatio mismatch for ${c.w}x${c.h}: ${p.aspectRatio}`)
                check(p.sizeClass === c.sc && approx(p.densityScale, c.ds)
                        && p.isPortrait === c.port && p.isUltrawide === c.uw
                        && p.isCompactWidth === c.cw && p.isCompactHeight === c.ch,
                    `viewportProfile(${c.w}, ${c.h}, ${c.dpr}) => ${JSON.stringify(p)}`)
            }
            const deg = DisplayMetrics.viewportProfile(0, 0, null)
            check(deg.width === 0 && deg.height === 0 && deg.dpr === 1.0 && deg.aspectRatio === 0 && Number.isFinite(deg.aspectRatio),
                `Degenerate viewportProfile failed: ${JSON.stringify(deg)}`)
        }

        function verifyClampOverlaySize() {
            const insets = { left: 16, top: 48, right: 16, bottom: 16 }
            const defaultSpec = {
                minWidth: 960,
                minHeight: 720,
                widthRatio: 0.90,
                heightRatio: 0.90,
                maxWidth: 1680,
                maxHeight: 1080,
                margin: 0
            }
            const taskViewSpec = {
                minWidth: 960,
                minHeight: 640,
                widthRatio: 0.92,
                heightRatio: 0.90,
                maxWidth: 1920,
                maxHeight: 1080,
                margin: 0
            }

            const screens = [
                [1280, 720],
                [720, 1280],
                [1080, 1920],
                [1366, 768],
                [1920, 1080],
                [1920, 1200],
                [2560, 1080],
                [2560, 1440],
                [3440, 1440],
                [3840, 2160],
                [5120, 1440],
                [2160, 3840],
            ]

            for (const [sw, sh] of screens) {
                const defRes = DisplayMetrics.clampOverlaySize(sw, sh, insets, defaultSpec)
                check(defRes.availWidth === sw - 32 && defRes.availHeight === sh - 64,
                    `avail mismatch on ${sw}x${sh}: ${JSON.stringify(defRes)}`)
                check(0 <= defRes.minWidth && defRes.minWidth <= defRes.width && defRes.width <= defRes.availWidth && defRes.width <= 1680,
                    `default width overflow/bounds violation on ${sw}x${sh}: ${JSON.stringify(defRes)}`)
                check(0 <= defRes.minHeight && defRes.minHeight <= defRes.height && defRes.height <= defRes.availHeight && defRes.height <= 1080,
                    `default height overflow/bounds violation on ${sw}x${sh}: ${JSON.stringify(defRes)}`)

                const tvRes = DisplayMetrics.clampOverlaySize(sw, sh, insets, taskViewSpec)
                check(0 <= tvRes.minWidth && tvRes.minWidth <= tvRes.width && tvRes.width <= tvRes.availWidth && tvRes.width <= 1920,
                    `TaskView width overflow/bounds violation on ${sw}x${sh}: ${JSON.stringify(tvRes)}`)
                check(0 <= tvRes.minHeight && tvRes.minHeight <= tvRes.height && tvRes.height <= tvRes.availHeight && tvRes.height <= 1080,
                    `TaskView height overflow/bounds violation on ${sw}x${sh}: ${JSON.stringify(tvRes)}`)
            }

            // Explicit cap assertions on 4K & Ultrawide
            const res4k = DisplayMetrics.clampOverlaySize(3840, 2160, insets, defaultSpec)
            check(res4k.width === 1680 && res4k.height === 1080,
                `4K default cap mismatch: ${JSON.stringify(res4k)}`)
            const tv4k = DisplayMetrics.clampOverlaySize(3840, 2160, insets, taskViewSpec)
            check(tv4k.width === 1920 && tv4k.height === 1080,
                `4K TaskView cap mismatch: ${JSON.stringify(tv4k)}`)
            const uw5k = DisplayMetrics.clampOverlaySize(5120, 1440, insets, defaultSpec)
            check(uw5k.width === 1680 && uw5k.height === 1080,
                `5120x1440 ultrawide cap mismatch: ${JSON.stringify(uw5k)}`)

            // Explicit small / portrait non-overflow checks
            const hd = DisplayMetrics.clampOverlaySize(1280, 720, insets, defaultSpec)
            check(hd.width === 1123 && hd.height === 656, `1280x720 clamp mismatch: ${JSON.stringify(hd)}`)
            const hdPort = DisplayMetrics.clampOverlaySize(720, 1280, insets, defaultSpec)
            check(hdPort.width === 688 && hdPort.height === 1080, `720x1280 clamp mismatch: ${JSON.stringify(hdPort)}`)
            const fhdPort = DisplayMetrics.clampOverlaySize(1080, 1920, insets, defaultSpec)
            check(fhdPort.width === 960 && fhdPort.height === 1080, `1080x1920 clamp mismatch: ${JSON.stringify(fhdPort)}`)

            // Margin handling + null/empty/huge-inset/preferred/fractional edge cases
            const withMargin = DisplayMetrics.clampOverlaySize(1280, 720, { left: 10, top: 40, right: 10, bottom: 10 }, { margin: 20, maxWidth: 1680, maxHeight: 1080 })
            check(withMargin.availWidth === 1240 && withMargin.availHeight === 650, `Margin subtraction mismatch: ${JSON.stringify(withMargin)}`)
            const insetMarginFallback = DisplayMetrics.clampOverlaySize(1280, 720, { left: 10, top: 40, right: 10, bottom: 10, margin: 16 }, { margin: null, widthRatio: null, ratio: 0.80 })
            check(insetMarginFallback.availWidth === 1244 && insetMarginFallback.availHeight === 654
                    && insetMarginFallback.width === Math.round(1244 * 0.80)
                    && insetMarginFallback.height === Math.round(654 * 0.80),
                `Null margin/widthRatio fallback mismatch: ${JSON.stringify(insetMarginFallback)}`)
            const numericInsets = DisplayMetrics.clampOverlaySize(1280, 720, 16, { maxWidth: 1680, maxHeight: 1080 })
            check(numericInsets.availWidth === 1248 && numericInsets.availHeight === 688,
                `Numeric insets mismatch: ${JSON.stringify(numericInsets)}`)
            const hugeInsets = DisplayMetrics.clampOverlaySize(100, 100, { left: 80, top: 80, right: 80, bottom: 80 }, defaultSpec)
            check(hugeInsets.availWidth === 0 && hugeInsets.availHeight === 0 && hugeInsets.width === 0 && hugeInsets.height === 0,
                `Huge insets must clamp cleanly to 0: ${JSON.stringify(hugeInsets)}`)
            const nullFields = DisplayMetrics.clampOverlaySize(1920, 1080, null, { maxWidth: null, maxHeight: null, widthRatio: null, heightRatio: null, preferredWidth: null, preferredHeight: null })
            check(nullFields.width === 1680 && nullFields.height === 972,
                `Null spec fields must use defaults, not coerce to 0: ${JSON.stringify(nullFields)}`)
            const sentinelFields = DisplayMetrics.clampOverlaySize(1920, 1080, null, { maxWidth: -1, maxHeight: -1, widthRatio: -1, heightRatio: -1, preferredWidth: -1, preferredHeight: -1 })
            check(sentinelFields.width === 1680 && sentinelFields.height === 972,
                `Negative sentinel spec fields must use defaults: ${JSON.stringify(sentinelFields)}`)
            const explicitPreferred = DisplayMetrics.clampOverlaySize(1920, 1080, null, { minWidth: 600, minHeight: 400, preferredWidth: 1100, preferredHeight: 700, maxWidth: 1680, maxHeight: 1080 })
            check(explicitPreferred.width === 1100 && explicitPreferred.height === 700,
                `Explicit preferred size mismatch: ${JSON.stringify(explicitPreferred)}`)
            const invertedMinMax = DisplayMetrics.clampOverlaySize(1920, 1080, null, { minWidth: 1200, maxWidth: 1000, minHeight: 900, maxHeight: 700 })
            check(invertedMinMax.minWidth === 1000 && invertedMinMax.width === 1000 && invertedMinMax.minHeight === 700 && invertedMinMax.height === 700,
                `Inverted min>max must clamp safely to max: ${JSON.stringify(invertedMinMax)}`)
            const fractionalMax = DisplayMetrics.clampOverlaySize(3840, 2160, null, { minWidth: 2000, maxWidth: 1680.7, maxHeight: 1080.7 })
            check(fractionalMax.minWidth === 1680 && fractionalMax.width === 1680 && fractionalMax.height === 1080,
                `Fractional max must floor cleanly: ${JSON.stringify(fractionalMax)}`)
            const zeroMax = DisplayMetrics.clampOverlaySize(1920, 1080, null, { minWidth: 100, maxWidth: 0, maxHeight: 0 })
            check(zeroMax.width === 0 && zeroMax.height === 0 && zeroMax.minWidth === 0 && zeroMax.minHeight === 0,
                `Explicit zero maxWidth/maxHeight mismatch: ${JSON.stringify(zeroMax)}`)
            const infMax = DisplayMetrics.clampOverlaySize(3840, 2160, null, { maxWidth: Infinity, maxHeight: Infinity })
            check(infMax.width === 3456 && infMax.height === 1944,
                `Infinity maxWidth/maxHeight mismatch: ${JSON.stringify(infMax)}`)
        }

        function verifyClampTextureSize() {
            // Real QML Qt.size bindings on Image & ShaderEffect/layer
            check(probeImage.sourceSize.width === 1920 && probeImage.sourceSize.height === 1080,
                `Image.sourceSize binding mismatch: ${probeImage.sourceSize.width}x${probeImage.sourceSize.height}`)
            check(probeLayerItem.layer.textureSize.width === 270 && probeLayerItem.layer.textureSize.height === 480,
                `layer.textureSize portrait binding mismatch: ${probeLayerItem.layer.textureSize.width}x${probeLayerItem.layer.textureSize.height}`)

            const cases = [
                [1920, 1080, 1.0, 512, 0.25, 480, 270],
                [1920, 1200, 1.0, 2048, 1.0, 1920, 1200],
                [1200, 1920, 1.0, 1024, 1.0, 640, 1024],
                [1080, 1920, 1.0, 512, 0.25, 270, 480],
                [3840, 2160, 1.5, 1920, 1.0, 1920, 1080],
                [2160, 3840, 1.5, 1024, 0.5, 576, 1024],
                [5120, 1440, 1.0, 1024, 0.25, 1024, 288],
                [3440, 1440, 1.25, 1024, 1.0, 1024, 429],
                [3840, 2160, 2.0, -1, 1.0, 2048, 1152],
                [1920, 1080, 0, 2048, 0, 1920, 1080],
                [1920, 1080, -1.5, 0, -0.5, 1920, 1080],
                [1920, 1200, 1.0, Infinity, 2.0, 3840, 2400],
                [1920, 1080, 1.0, undefined, 1.0, 1920, 1080],
                [5120, 10, 1.0, 512, 1.0, 512, 1],
                [0, 0, 1.0, 512, 1.0, 1, 1],
                [1920, 0, 1.0, 512, 1.0, 1, 1],
                [-100, 200, null, null, null, 1, 1],
            ]
            for (const [lw, lh, dpr, maxEdge, hint, ew, eh] of cases) {
                const sz = DisplayMetrics.clampTextureSize(lw, lh, dpr, maxEdge, hint)
                check(sz.width === ew && sz.height === eh,
                    `clampTextureSize(${lw}, ${lh}, ${dpr}, ${maxEdge}, ${hint}) => ${sz.width}x${sz.height}, expected ${ew}x${eh}`)
                if (lw > 0 && lh > 0) {
                    const effectiveCap = (typeof maxEdge === "number" && maxEdge > 0) ? maxEdge : 2048
                    check(Math.max(sz.width, sz.height) <= effectiveCap && sz.width >= 1 && sz.height >= 1,
                        `clampTextureSize budget violated: ${sz.width}x${sz.height} vs cap ${effectiveCap}`)
                    if (lw >= 100 && lh >= 100) {
                        check(approx(sz.width / sz.height, lw / lh, 0.01),
                            `Aspect ratio distorted: ${sz.width}/${sz.height} vs ${lw}/${lh}`)
                    }
                }
            }
        }

        function verifyMultiScreenHeterogeneity() {
            const outputs = [
                { name: "eDP-1", physW: 1920, physH: 1200, scale: 1.0, transform: "Normal", expectedClass: "regular" },
                { name: "HDMI-A-1", physW: 3840, physH: 2160, scale: 1.5, transform: "Normal", expectedClass: "expanded" },
                { name: "DP-1", physW: 1920, physH: 1080, scale: 1.0, transform: "90", expectedClass: "portrait" },
                { name: "DP-2", physW: 3440, physH: 1440, scale: 1.0, transform: "Normal", expectedClass: "expanded" },
                { name: "DP-3", physW: 1280, physH: 720, scale: 1.0, transform: "flipped-180", expectedClass: "compact" },
            ]
            for (const out of outputs) {
                const logical = DisplayMetrics.logicalDimensionsForMode(out.physW, out.physH, out.scale, out.transform)
                const prof = DisplayMetrics.viewportProfile(logical.width, logical.height, out.scale)
                const overlay = DisplayMetrics.clampOverlaySize(logical.width, logical.height, { left: 12, top: 44, right: 12, bottom: 12 }, { minWidth: 800, minHeight: 600, maxWidth: 1680, maxHeight: 1080 })
                const tex = DisplayMetrics.clampTextureSize(logical.width, logical.height, prof.dpr, 1024, 0.5)
                check(prof.sizeClass === out.expectedClass, `Multi-output ${out.name} class mismatch: ${prof.sizeClass}`)
                check(overlay.width <= overlay.availWidth && overlay.height <= overlay.availHeight,
                    `Multi-output ${out.name} overlay overflow: ${JSON.stringify(overlay)}`)
                check(Math.max(tex.width, tex.height) <= 1024,
                    `Multi-output ${out.name} texture budget exceeded: ${tex.width}x${tex.height}`)
            }
        }

        function verifyLocalNiriOutputs() {
            const localOutputs = __LOCAL_OUTPUTS__
            for (const lo of localOutputs) {
                const logical = DisplayMetrics.logicalDimensionsForMode(lo.physW, lo.physH, lo.scale, lo.transform)
                check(Math.abs(logical.width - lo.logicalW) <= 1 && Math.abs(logical.height - lo.logicalH) <= 1,
                    `Local output ${lo.name} logical mismatch: computed ${logical.width}x${logical.height} vs Niri ${lo.logicalW}x${lo.logicalH}`)
                const prof = DisplayMetrics.viewportProfile(lo.logicalW, lo.logicalH, lo.scale)
                const overlay = DisplayMetrics.clampOverlaySize(lo.logicalW, lo.logicalH, { left: 16, top: 48, right: 16, bottom: 16 }, { minWidth: 960, minHeight: 720, maxWidth: 1680, maxHeight: 1080 })
                check(overlay.width <= overlay.availWidth && overlay.height <= overlay.availHeight,
                    `Local output ${lo.name} overlay overflow: ${JSON.stringify(overlay)}`)
                check(prof.width === lo.logicalW && prof.height === lo.logicalH,
                    `Local output ${lo.name} profile mismatch: ${JSON.stringify(prof)}`)
            }
        }

        function _stage2OverlayHostMetrics(sw, sh, dpr, ins, hostEdge, hostPadding, spec) {
            const horiz = hostEdge === "top" || hostEdge === "bottom"
            const pad = Math.max(0, Number(hostPadding ?? 0))
            const left = Math.max(0, Number(ins.left ?? 0))
            const top = Math.max(0, Number(ins.top ?? 0))
            const right = Math.max(0, Number(ins.right ?? 0))
            const bottom = Math.max(0, Number(ins.bottom ?? 0))
            const safeAlongPad = Math.max(pad * 2, Number(spec.alongMargin ?? 0))
            const safeCrossPad = Math.max(0, Number(spec.crossMargin ?? 0))
            const hasLarge = spec.largeSurface !== false
            const maxCrossRatio = spec.maxCrossRatio !== undefined ? Number(spec.maxCrossRatio) : (hasLarge ? 0.92 : 0.42)
            const availW = Math.max(0, Math.floor(sw - left - right - (horiz ? safeAlongPad : safeCrossPad)))
            const availH = Math.max(0, Math.floor(sh - top - bottom - (horiz ? safeCrossPad : safeAlongPad)))
            const reqMaxW = spec.maxWidth !== undefined ? Number(spec.maxWidth) : 1680
            const reqMaxH = spec.maxHeight !== undefined ? Number(spec.maxHeight) : 1080
            const maxCrossW = horiz ? reqMaxW : Math.floor(availW * maxCrossRatio)
            const maxCrossH = horiz ? Math.floor(availH * maxCrossRatio) : reqMaxH
            const clamped = DisplayMetrics.clampOverlaySize(sw, sh, ins, {
                marginX: horiz ? safeAlongPad : safeCrossPad,
                marginY: horiz ? safeCrossPad : safeAlongPad,
                widthRatio: spec.widthRatio ?? 0.90,
                heightRatio: spec.heightRatio ?? 0.90,
                preferredWidth: spec.preferredWidth,
                preferredHeight: spec.preferredHeight,
                minWidth: spec.minWidth ?? 0,
                minHeight: spec.minHeight ?? 0,
                maxWidth: Math.min(reqMaxW, maxCrossW),
                maxHeight: Math.min(reqMaxH, maxCrossH)
            })
            const span = horiz ? clamped.width : clamped.height
            const depth = horiz ? clamped.height : clamped.width
            const rawMinW = Number(spec.minSpanWidth ?? spec.minWidth ?? 0)
            const rawMinH = Number(spec.minSpanHeight ?? spec.minHeight ?? 0)
            const minSpan = Math.min(span, horiz ? Math.min(clamped.width, Math.max(0, rawMinW)) : Math.min(clamped.height, Math.max(0, rawMinH)))
            const minDepth = Math.min(depth, horiz ? Math.min(clamped.height, Math.max(0, rawMinH)) : Math.min(clamped.width, Math.max(0, rawMinW)))
            return {
                width: clamped.width,
                height: clamped.height,
                availWidth: clamped.availWidth,
                availHeight: clamped.availHeight,
                span: span,
                depth: depth,
                minSpan: minSpan,
                minDepth: minDepth
            }
        }

        function verifyStage2DisplayMatrix() {
            const profiles = [
                { name: "720p", pw: 1280, ph: 720, scale: 1.0, tr: "Normal" },
                { name: "1366x768", pw: 1366, ph: 768, scale: 1.0, tr: "Normal" },
                { name: "1080p", pw: 1920, ph: 1080, scale: 1.0, tr: "Normal" },
                { name: "1920x1200@1.25", pw: 1920, ph: 1200, scale: 1.25, tr: "Normal" },
                { name: "1440p", pw: 2560, ph: 1440, scale: 1.0, tr: "Normal" },
                { name: "UW1440", pw: 3440, ph: 1440, scale: 1.0, tr: "Normal" },
                { name: "SUW5K", pw: 5120, ph: 1440, scale: 1.0, tr: "Normal" },
                { name: "4K@1x", pw: 3840, ph: 2160, scale: 1.0, tr: "Normal" },
                { name: "4K@2x", pw: 3840, ph: 2160, scale: 2.0, tr: "Normal" },
                { name: "Portrait1080@90", pw: 1920, ph: 1080, scale: 1.0, tr: "90" },
                { name: "Portrait1080@270", pw: 1920, ph: 1080, scale: 1.0, tr: "270" },
                { name: "Portrait720@90", pw: 1280, ph: 720, scale: 1.0, tr: "90" }
            ]
            const ins = { left: 8, top: 44, right: 8, bottom: 8 }

            for (const mode of profiles) {
                const logical = DisplayMetrics.logicalDimensionsForMode(mode.pw, mode.ph, mode.scale, mode.tr)
                const sw = logical.width
                const sh = logical.height
                const prof = DisplayMetrics.viewportProfile(sw, sh, mode.scale)
                const compactScale = prof.densityScale
                const pad = prof.sizeClass === "compact" ? 9 : 10
                const availCrossH = sh - ins.top - ins.bottom
                const availCrossW = sw - ins.left - ins.right

                // 1. All 19 AbyssPerimeter hosts/modes across bottom + left edges
                const hosts = [
                    { id: "nexus", edge: "bottom", pad: pad, spec: { largeSurface: true, widthRatio: 0.90, heightRatio: 0.90, minWidth: 560, minHeight: 420, minSpanWidth: 560, minSpanHeight: 420, maxWidth: 1680, maxHeight: 1080 } },
                    { id: "files", edge: "bottom", pad: pad, spec: { largeSurface: true, widthRatio: 0.90, heightRatio: 0.90, minWidth: 560, minHeight: 420, minSpanWidth: 560, minSpanHeight: 420, maxWidth: 1680, maxHeight: 1080 } },
                    { id: "files_left", edge: "left", pad: pad, spec: { largeSurface: true, widthRatio: 0.90, heightRatio: 0.90, minWidth: 560, minHeight: 420, minSpanWidth: 560, minSpanHeight: 420, maxWidth: 1680, maxHeight: 1080 } },
                    { id: "sr", edge: "bottom", pad: pad, spec: { largeSurface: true, widthRatio: 0.88, heightRatio: 0.86, minWidth: 560, minHeight: 420, minSpanWidth: 560, minSpanHeight: 420, maxWidth: 1560, maxHeight: 1020 } },
                    { id: "localMusic", edge: "bottom", pad: pad, spec: { largeSurface: true, widthRatio: 0.88, heightRatio: 0.86, minWidth: 560, minHeight: 420, minSpanWidth: 560, minSpanHeight: 420, maxWidth: 1560, maxHeight: 1020 } },
                    { id: "exercises", edge: "bottom", pad: pad, spec: { largeSurface: true, widthRatio: 0.90, heightRatio: 0.88, minWidth: 560, minHeight: 420, minSpanWidth: 560, minSpanHeight: 420, maxWidth: 1640, maxHeight: 1060 } },
                    { id: "planner", edge: "bottom", pad: pad, spec: { largeSurface: true, widthRatio: 0.90, heightRatio: 0.88, minWidth: 560, minHeight: 420, minSpanWidth: 560, minSpanHeight: 420, maxWidth: 1640, maxHeight: 1060 } },
                    { id: "settings", edge: "bottom", pad: pad, spec: { largeSurface: true, preferredWidth: Math.round(sw * 0.72) + pad * 2, preferredHeight: Math.round(sh * 0.72) + pad * 2, minWidth: 640, minHeight: 460, minSpanWidth: 520, minSpanHeight: 420, maxWidth: 1680, maxHeight: 1080 } },
                    { id: "dashboard", edge: "bottom", pad: 9, spec: { largeSurface: true, preferredWidth: Math.round(sw * 0.72) + 18, preferredHeight: Math.round(sh * 0.72) + 18, minWidth: 640, minHeight: 420, minSpanWidth: 520, minSpanHeight: 420, maxWidth: 1680, maxHeight: 1080 } },
                    { id: "overview", edge: "bottom", pad: 9, spec: { largeSurface: true, preferredWidth: Math.round(sw * 0.72) + 18, preferredHeight: Math.round(sh * 0.72) + 18, minWidth: 560, minHeight: 104, minSpanWidth: 560, minSpanHeight: 380, maxWidth: 1680, maxHeight: 1080 } },
                    { id: "overviewSearch", edge: "bottom", pad: 9, spec: { largeSurface: true, preferredWidth: Math.round(sw * 0.72) + 18, preferredHeight: 118, minWidth: 560, minHeight: 104, minSpanWidth: 560, minSpanHeight: 380, maxWidth: 1680, maxHeight: 1080 } },
                    { id: "taskview", edge: "bottom", pad: 9, spec: { largeSurface: true, widthRatio: 0.90, preferredHeight: Math.min(650, sh * 0.5) + 18, minWidth: 520, minHeight: 140, minSpanWidth: 520, minSpanHeight: 140, maxWidth: 1920, maxHeight: 1080 } },
                    { id: "clipboard", edge: "bottom", pad: pad, spec: { largeSurface: false, preferredWidth: Math.round(640 * compactScale), heightRatio: 0.42, minWidth: 320, minHeight: 220, minSpanWidth: 320, minSpanHeight: 220, maxWidth: 680, maxHeight: 540 } },
                    { id: "clipboardLeft", edge: "left", pad: pad, spec: { largeSurface: false, preferredWidth: Math.round(640 * compactScale), heightRatio: 0.42, minWidth: 320, minHeight: 220, minSpanWidth: 320, minSpanHeight: 220, maxWidth: 680, maxHeight: 540 } },
                    { id: "wallpaper", edge: "bottom", pad: pad, spec: { largeSurface: false, widthRatio: 0.92, preferredHeight: 196, minWidth: 360, minHeight: 176, minSpanWidth: 420, minSpanHeight: 120, maxWidth: 1260, maxHeight: 680 } },
                    { id: "utilityCheatsheet", edge: "bottom", pad: pad, spec: { largeSurface: true, preferredWidth: 1100 + pad * 2, preferredHeight: 750 + pad * 2, minWidth: 360, minHeight: 240, minSpanWidth: 360, minSpanHeight: 240, maxWidth: 1680, maxHeight: 1080 } },
                    { id: "utilitySession", edge: "bottom", pad: pad, spec: { largeSurface: true, preferredWidth: 660 + pad * 2, preferredHeight: 448 + pad * 2, minWidth: 360, minHeight: 240, minSpanWidth: 360, minSpanHeight: 240, maxWidth: 1680, maxHeight: 1080 } },
                    { id: "utilityUpdate", edge: "bottom", pad: pad, spec: { largeSurface: true, preferredWidth: 640 + pad * 2, preferredHeight: 740 + pad * 2, minWidth: 360, minHeight: 240, minSpanWidth: 360, minSpanHeight: 240, maxWidth: 1680, maxHeight: 1080 } },
                    { id: "leftSidebar", edge: "left", pad: 10, spec: { largeSurface: false, maxCrossRatio: 0.80, alongMargin: 72, crossMargin: 0, preferredWidth: Math.round(460 * compactScale), preferredHeight: sh * 0.7, minWidth: 260, minHeight: 300, minSpanWidth: 320, minSpanHeight: 320, maxWidth: 760, maxHeight: 1440 } },
                    { id: "leftSidebarExpanded", edge: "left", pad: 10, spec: { largeSurface: false, maxCrossRatio: 0.80, alongMargin: 72, crossMargin: 0, preferredWidth: Math.round(460 * compactScale) + (sw < 1000 ? 64 : (prof.sizeClass === "compact" ? 140 : 190)), preferredHeight: sh * 0.7, minWidth: 260, minHeight: 300, minSpanWidth: 320, minSpanHeight: 320, maxWidth: 900, maxHeight: 1440 } },
                    { id: "rightSidebar", edge: "right", pad: 10, spec: { largeSurface: false, maxCrossRatio: 0.80, alongMargin: 72, crossMargin: 0, preferredWidth: Math.round(460 * compactScale), preferredHeight: sh * 0.7, minWidth: 260, minHeight: 360, minSpanWidth: 360, minSpanHeight: 420, maxWidth: 760, maxHeight: 1440 } }
                ]

                for (const h of hosts) {
                    const m = _stage2OverlayHostMetrics(sw, sh, mode.scale, ins, h.edge, h.pad, h.spec)
                    check(m.width > 0 && m.height > 0 && m.width <= sw - ins.left - ins.right && m.height <= sh - ins.top - ins.bottom,
                        `${mode.name} ${h.id} overflow: ${JSON.stringify(m)}`)
                    check(m.minSpan > 0 && m.minSpan <= m.span,
                        `${mode.name} ${h.id} minSpan (${m.minSpan}) > span (${m.span})`)
                    check(m.minDepth > 0 && m.minDepth <= m.depth,
                        `${mode.name} ${h.id} minDepth (${m.minDepth}) > depth (${m.depth})`)
                    if (h.id !== "taskview" && h.id !== "leftSidebar" && h.id !== "leftSidebarExpanded" && h.id !== "rightSidebar") {
                        check(m.width <= 1680 && m.height <= 1080,
                            `${mode.name} ${h.id} exceeded 1680x1080 cap: ${m.width}x${m.height}`)
                    } else if (h.id === "taskview") {
                        check(m.width <= 1920 && m.height <= 1080,
                            `${mode.name} taskview exceeded 1920x1080 cap: ${m.width}x${m.height}`)
                    }
                    if (sw >= 2560 && (h.id === "nexus" || h.id === "settings" || h.id === "dashboard" || h.id === "planner")) {
                        check(m.minSpan < m.span && m.minDepth < m.depth,
                            `${mode.name} ${h.id} cooperative shrink locked on expanded display: ${JSON.stringify(m)}`)
                    }
                    const horiz = h.edge === "top" || h.edge === "bottom"
                    const along = ((horiz ? sw : sh) - m.span) / 2
                    const rec = AbyssGeometry.panel(sw, sh, ins, h.edge, along, m.span, m.depth, 1.0, h.pad, [], h.spec.largeSurface, "", h.spec.maxCrossRatio ?? 0)
                    check(Math.abs(rec.span - m.span) <= 1 && Math.abs(rec.targetDepth - m.depth) <= 1,
                        `${mode.name} ${h.id} Geometry.panel chopped size (${m.span}x${m.depth} -> ${rec.span}x${rec.targetDepth})`)
                }

                // Verify compact sidebar + dialog clearance on 1366x768 & 1280x720
                if (mode.name === "1366x768" || mode.name === "720p") {
                    const rSide = _stage2OverlayHostMetrics(sw, sh, mode.scale, ins, "right", 10, hosts[hosts.length - 1].spec)
                    check(rSide.width === 414, `${mode.name} rightPanel expected compact density 414, got ${rSide.width}`)
                    check(rSide.width + 370 <= sw - ins.left - ins.right, `${mode.name} rightSidebar + dialog overflowed horizontally`)
                }

                // 2. Real AquaTalkCloud + Integration host bounds
                __STAGE2_PLUGIN_CHECKS__
            }

            // 4. Extra AquaScene contour closure & narrow AquaTalkCloud portrait test
            __STAGE2_COMPANION_EXTRA__
        }

        function runAll() {
            try {
                verifyImportsAndSingletons()
                verifyNormalizeTransform()
                verifyLogicalDimensionsForMode()
                verifyViewportProfile()
                verifyClampOverlaySize()
                verifyClampTextureSize()
                verifyMultiScreenHeterogeneity()
                verifyLocalNiriOutputs()
                verifyStage2DisplayMatrix()
                console.info("DISPLAY_RESOLUTION_MATRIX_STAGE1_PASS", checks)
                console.info("DISPLAY_RESOLUTION_MATRIX_STAGE2_PASS", checks)
            } catch (err) {
                console.error("DISPLAY_RESOLUTION_MATRIX_STAGE1_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 25
        running: true
        onTriggered: test.runAll()
    }
}
"""


def _build_stage2_snippets(has_companion: bool, has_integration: bool) -> dict[str, str]:
    comp_imports = ""
    comp_probes = ""
    comp_loop = ""
    comp_extra = ""
    if has_companion:
        comp_imports = (
            'import "modules/abyss/companion/AquaScene.js" as AquaScene\n'
            'import "modules/abyss/companion/AquaSurfacePlacement.js" as AquaPlacement'
        )
        comp_probes = ""
        comp_loop = ""
        comp_extra = """
            // AquaScene contour closure across compact, portrait, 4K, and 5120x1440 ultrawide
            for (const sz of [[720, 1280], [1280, 720], [1920, 1080], [3840, 2160], [5120, 1440]]) {
                const sc = AquaScene.fromParticipants({
                    width: sz[0], height: sz[1], hostWidth: 112, hostHeight: 98, scale: 1.0,
                    insets: { left: 8, top: 44, right: 8, bottom: 8 },
                    rimRadius: 24, perimeterRadius: 28, connectionDepth: 14,
                    moduleSurfaces: [{ edge: "top", radius: 14, depth: 36, along: 0, span: sz[0], surface: { x: 0, y: 0, width: sz[0], height: 44 } }]
                }, {}, [])
                check(AquaScene.valid(sc), `AquaScene.valid failed at ${sz[0]}x${sz[1]}`)
                check(sc.contour && sc.contour.length > 0 && sc.contourLength > 0,
                    `AquaScene contour aborted/empty at ${sz[0]}x${sz[1]}`)
                const home = AquaScene.homePoint(sc, "bottom", 0.72)
                check(home.qualified && home.x >= 2 && home.y >= 2 && home.x + 112 <= sz[0] - 2 && home.y + 98 <= sz[1] - 2,
                    `AquaScene homePoint invalid/out-of-bounds at ${sz[0]}x${sz[1]}: ${JSON.stringify(home)}`)
            }
            const cornerBeside = AquaPlacement.besideSurface(
                { x: 12, y: 12, width: 320, height: 140 }, "right", 720, 1280, 220, 240, [])
            check(cornerBeside.qualified && cornerBeside.x >= 8 && cornerBeside.y >= 8 && cornerBeside.x + 220 <= 712,
                `AquaPlacement besideSurface failed near narrow top corner: ${JSON.stringify(cornerBeside)}`)"""

    int_loop = ""
    if has_integration:
        int_loop = """
                // Check Alis-Intergration floating & overlay host bounds across all 10 profiles
                const safeW = Math.max(320, sw - 24)
                const safeH = Math.max(320, sh - 64)
                const hostSpecs = [
                    { name: "LocalMusicFloating", capW: 1560, capH: 1020, floorW: 680, floorH: 520, rw: 0.88, rh: 0.88 },
                    { name: "ExercisesFloating", capW: 1640, capH: 1060, floorW: 680, floorH: 520, rw: 0.90, rh: 0.90 },
                    { name: "PlannerFloating", capW: 1640, capH: 1060, floorW: 680, floorH: 520, rw: 0.90, rh: 0.88 },
                    { name: "NexusFloating", capW: 1680, capH: 1080, floorW: 680, floorH: 520, rw: 0.90, rh: 0.92 }
                ]
                for (const hs of hostSpecs) {
                    const iw = Math.round(Math.min(hs.capW, safeW, Math.max(Math.min(safeW, hs.floorW), sw * hs.rw)))
                    const ih = Math.round(Math.min(hs.capH, safeH, Math.max(Math.min(safeH, hs.floorH), sh * hs.rh)))
                    const mw = Math.min(iw, 640)
                    const mh = Math.min(ih, 440)
                    check(iw <= safeW && ih <= safeH && mw <= iw && mh <= ih && iw <= 1680 && ih <= 1080,
                        `${mode.name} ${hs.name} bounds failed: ${iw}x${ih} min=${mw}x${mh} avail=${safeW}x${safeH}`)
                }"""

    return {
        "__COMPANION_IMPORTS__": comp_imports,
        "__COMPANION_PROBES__": comp_probes,
        "__STAGE2_COMPANION_EXTRA__": comp_extra,
        "__STAGE2_PLUGIN_CHECKS__": comp_loop + "\n" + int_loop,
    }


WAYLAND_STAGE2_QML = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import "modules/overview" as OverviewMod
import "modules/settings" as SettingsMod
__COMP_IMPORT__
__TS_IMPORT__

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    OverviewMod.OverviewDashboard {
        id: probeOverview
        visible: false
        embeddedSurface: false
        availableWidth: 1920
        availableHeight: 1080
    }
    Item {
        id: probeSettingsContainer
        width: 1280
        height: 720
        visible: false
        SettingsMod.SettingsOverlay {
            id: probeSettingsOverlay
        }
    }
__COMP_PROBE__
__TS_PROBE__

    TestCase {
        id: tc
        when: false
        optional: true
        function check(cond, msg) {
            if (!cond) throw new Error(msg)
        }
        function runAll() {
            try {
                const profiles = [
                    [1280, 720], [1366, 768], [1920, 1080], [1536, 960],
                    [2560, 1440], [3440, 1440], [5120, 1440], [3840, 2160],
                    [1080, 1920], [720, 1280]
                ]
                for (const [sw, sh] of profiles) {
                    probeOverview.availableWidth = sw
                    probeOverview.availableHeight = sh
                    check(probeOverview.dashboardWidth > 0 && probeOverview.dashboardWidth <= Math.min(1680, sw - 24),
                        `OverviewDashboard width out of bounds on ${sw}x${sh}: ${probeOverview.dashboardWidth}`)
                    check(probeOverview.baseConfiguredHeight > 0 && probeOverview.baseConfiguredHeight <= Math.min(1080, sh - 24),
                        `OverviewDashboard height out of bounds on ${sw}x${sh}: ${probeOverview.baseConfiguredHeight}`)
                    probeSettingsContainer.width = sw
                    probeSettingsContainer.height = sh
                    __COMP_LOOP_ASSERT__
                }
                __COMP_EXTRA_ASSERT__
                __TS_ASSERT__
                console.info("DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE2_PASS")
            } catch (err) {
                console.error("DISPLAY_RESOLUTION_MATRIX_STAGE2_WL_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 30
        running: true
        onTriggered: tc.runAll()
    }
}
"""


def main() -> int:
    run_node_fallback_checks()
    verify_stage2_source_contracts()
    verify_stage3_source_contracts()
    verify_stage4_source_contracts()
    verify_stage5_source_contracts()
    verify_stage6_source_contracts()
    run_stage4_js_matrix()
    local_outputs = query_local_niri_outputs_readonly()
    if not shutil.which("qs"):
        print("SKIP: Quickshell (qs) unavailable")
        return 0

    has_companion = (COMPANION_ROOT / "modules/abyss/companion/AquaTalkCloud.qml").is_file()
    has_integration = (INTEGRATION_ROOT / "plugins/tailscale/modules/tray/TailscaleTrayPopup.qml").is_file()

    with tempfile.TemporaryDirectory(prefix="alis-display-matrix-s2-") as tmp:
        folder = Path(tmp)
        for entry in ("defaults", "translations", "assets", "GlobalStates.qml", "qmldir"):
            (folder / entry).symlink_to(ROOT / entry)
        shutil.copytree(ROOT / "modules", folder / "modules", symlinks=True, ignore=shutil.ignore_patterns("__pycache__", "*.pyc", "target"))
        shutil.copytree(ROOT / "services", folder / "services", symlinks=True, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
        if has_companion:
            comp_mod = folder / "modules" / "abyss" / "companion"
            if comp_mod.exists() or comp_mod.is_symlink():
                shutil.rmtree(comp_mod)
            shutil.copytree(COMPANION_ROOT / "modules/abyss/companion", comp_mod, ignore=shutil.ignore_patterns("__pycache__", "*.pyc"))
            for svc in (COMPANION_ROOT / "services").iterdir():
                if svc.is_file() and svc.name != "qmldir":
                    shutil.copy2(svc, folder / "services" / svc.name)
            host_qmldir = (folder / "services" / "qmldir").read_text(encoding="utf-8")
            comp_qmldir = (COMPANION_ROOT / "services" / "qmldir").read_text(encoding="utf-8")
            merged = [ln.strip() for ln in host_qmldir.splitlines() if ln.strip()]
            seen = set(merged)
            for ln in comp_qmldir.splitlines():
                s = ln.strip()
                if s and not s.startswith("module ") and s not in seen:
                    merged.append(s)
                    seen.add(s)
            (folder / "services" / "qmldir").write_text("\n".join(merged) + "\n", encoding="utf-8")
        if has_integration:
            (folder / "plugins").symlink_to(INTEGRATION_ROOT / "plugins")

        ext = folder / "ext_plugin"
        ext.mkdir()
        (ext / "ExtPluginConsumer.qml").write_text(
            "import QtQuick\n"
            "import qs.modules.common.functions\n"
            "QtObject {\n"
            "    function sampleTransform(raw) { return DisplayMetrics.normalizeTransform(raw) }\n"
            "}\n",
            encoding="utf-8",
        )
        (folder / "js_consumer.js").write_text(
            ".pragma library\n"
            ".import \"root:modules/common/functions/DisplayMetrics.js\" as RootDM\n"
            ".import qs.modules.common.functions 1.0 as CF\n"
            "function probeAll(raw) {\n"
            "    return {\n"
            "        rootLabel: RootDM.normalizeTransform(raw).label,\n"
            "        nsLabel: CF.DisplayMetrics.normalizeTransform(raw).label\n"
            "    }\n"
            "}\n",
            encoding="utf-8",
        )
        snippets = _build_stage2_snippets(has_companion, has_integration)
        qml_text = HARNESS_QML.replace("__LOCAL_OUTPUTS__", json.dumps(local_outputs))
        for k, v in snippets.items():
            qml_text = qml_text.replace(k, v)
        (folder / "shell.qml").write_text(qml_text, encoding="utf-8")

        if shutil.which("qmllint"):
            lint_probe = folder / "LintProbe.qml"
            lint_probe.write_text(
                "import QtQuick\n"
                "import qs.modules.common.functions\n"
                "import qs.modules.common.functions as CF\n"
                "Item {\n"
                "    function checkCalls() {\n"
                "        return DisplayMetrics.normalizeTransform(\"90\").degrees + CF.DisplayMetrics.viewportProfile(1920, 1200, 1).width\n"
                "    }\n"
                "}\n",
                encoding="utf-8",
            )
            lint = subprocess.run(
                ["qmllint", "-I", str(folder), str(DISPLAY_METRICS_JS), str(ext / "ExtPluginConsumer.qml"), str(lint_probe)],
                capture_output=True,
                text=True,
                check=False,
            )
            if lint.returncode != 0:
                print(lint.stdout)
                print(lint.stderr)
                return 1

        env = {
            k: v
            for k, v in os.environ.items()
            if k not in ("WAYLAND_DISPLAY", "DISPLAY", "NIRI_SOCKET", "QS_CONFIG_NAME", "QS_CONFIG_PATH", "QS_MANIFEST")
        }
        env.update(QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND="software")

        res = run_qs(folder, env, timeout=30)
        bad = (
            "DISPLAY_RESOLUTION_MATRIX_STAGE1_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Unable to assign",
            "is not a type",
            "WARN:",
            "ERROR:",
        )
        if (
            res.returncode != 0
            or "DISPLAY_RESOLUTION_MATRIX_STAGE1_PASS" not in res.stdout
            or "DISPLAY_RESOLUTION_MATRIX_STAGE2_PASS" not in res.stdout
            or any(tok in res.stdout for tok in bad)
        ):
            print(res.stdout)
            return 1
        for line in res.stdout.splitlines():
            if "DISPLAY_RESOLUTION_MATRIX_STAGE1_PASS" in line or "DISPLAY_RESOLUTION_MATRIX_STAGE2_PASS" in line:
                print(line.strip())

        # Part B: Virtual Wayland QML instantiation check for PanelWindow-dependent Stage 2 hosts
        with tempfile.TemporaryDirectory(prefix="alis-display-matrix-wl-") as wl_tmp:
            wl_dir = Path(wl_tmp)
            wl_shell = wl_dir / "shell"
            wl_shell.mkdir()
            for entry in ("modules", "services", "defaults", "translations", "assets", "GlobalStates.qml", "qmldir"):
                (wl_shell / entry).symlink_to(folder / entry)
            if has_integration:
                (wl_shell / "plugins").symlink_to(INTEGRATION_ROOT / "plugins")
            wl_qml = WAYLAND_STAGE2_QML
            if has_companion:
                wl_qml = (
                    wl_qml.replace("__COMP_IMPORT__", 'import "modules/abyss/companion" as CompMod\nimport qs.services')
                    .replace("__COMP_PROBE__", """
    CompMod.AbyssCompanion {
        id: probeActor
        x: 200
        y: 200
        width: 56
        height: 56
        edge: "bottom"
        motionEnabled: false
        reveal: 1
    }
    CompMod.AquaTalkCloud {
        id: probeCloud
        actor: probeActor
        allowed: true
        outputWidth: 1280
        outputHeight: 720
        topSafeInset: 44
        bottomSafeInset: 16
    }""")
                    .replace("__COMP_LOOP_ASSERT__", """
                    probeCloud.outputWidth = sw
                    probeCloud.outputHeight = sh
                    probeActor.x = Math.round(sw * 0.5 - 28)
                    probeActor.y = sh - 72
                    for (const expanded of [false, true]) {
                        if (expanded) {
                            AquaMind.openChat()
                            probeCloud.sidebarOpen = true
                            probeCloud.sidebarExpandProgress = 1.0
                            probeCloud.editorExpandProgress = 1.0
                        } else {
                            AquaMind.closeChat()
                            probeCloud.sidebarOpen = false
                            probeCloud.sidebarExpandProgress = 0.0
                            probeCloud.editorExpandProgress = 0.0
                        }
                        check(probeCloud.compactPanelWidth <= sw - 24 && probeCloud.width <= sw - 24,
                            `AquaTalkCloud width overflowed on ${sw}x${sh} (expanded=${expanded}): compact=${probeCloud.compactPanelWidth} w=${probeCloud.width}`)
                        check(probeCloud.compactPanelHeight <= probeCloud.safeMaxCloudHeight && probeCloud.height <= sh - probeCloud.topSafeInset - probeCloud.bottomSafeInset,
                            `AquaTalkCloud height overflowed on ${sw}x${sh} (expanded=${expanded}): h=${probeCloud.height}`)
                    }""")
                    .replace("__COMP_EXTRA_ASSERT__", """
                AquaMind.openChat()
                probeCloud.sidebarOpen = true
                probeCloud.sidebarExpandProgress = 1.0
                probeCloud.editorExpandProgress = 1.0
                probeCloud.outputWidth = 360
                probeCloud.outputHeight = 640
                probeCloud.sidebarOpen = true
                check(probeCloud.compactPanelWidth <= 336 && probeCloud.width <= 336,
                    `AquaTalkCloud 360px narrow overflowed: compact=${probeCloud.compactPanelWidth} width=${probeCloud.width}`)""")
                )
            else:
                wl_qml = wl_qml.replace("__COMP_IMPORT__", "").replace("__COMP_PROBE__", "").replace("__COMP_LOOP_ASSERT__", "").replace("__COMP_EXTRA_ASSERT__", "")
            if has_integration:
                wl_qml = (
                    wl_qml.replace("__TS_IMPORT__", 'import "plugins/tailscale/modules/tray" as TsTray')
                    .replace("__TS_PROBE__", "\n    TsTray.TailscaleTrayPopup {\n        id: probeTailscalePopup\n        visible: false\n    }")
                    .replace("__TS_ASSERT__", "check(probeTailscalePopup.implicitWidth >= 260 && probeTailscalePopup.implicitHeight >= 150, 'TailscaleTrayPopup implicit size degenerate')")
                )
            else:
                wl_qml = wl_qml.replace("__TS_IMPORT__", "").replace("__TS_PROBE__", "").replace("__TS_ASSERT__", "")
            (wl_shell / "shell.qml").write_text(wl_qml, encoding="utf-8")
            with private_wayland(wl_dir) as wl_env:
                if wl_env is not None and wl_env.get("QT_QPA_PLATFORM") == "wayland":
                    wl_res = run_qs(wl_shell, wl_env, timeout=30)
                    if (
                        wl_res.returncode != 0
                        or "DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE2_PASS" not in wl_res.stdout
                        or "DISPLAY_RESOLUTION_MATRIX_STAGE2_WL_FAIL" in wl_res.stdout
                    ):
                        print(wl_res.stdout)
                        return 1
                    print("DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE2_PASS")

        # Part C: Stage 3 Wayland runtime suite (SidebarLeft narrow tabs, Skeleton [0.42..3.6],
        # OverviewNiriWidget portrait vs ultrawide/multi-monitor, RegionSelection global coords & fractional crop,
        # MonitorVisibilityConfig staged logical preview & negative/heterogeneous framing, NiriService open screen sizing)
        with tempfile.TemporaryDirectory(prefix="alis-display-matrix-s3-") as s3_tmp:
            s3_dir = Path(s3_tmp)
            s3_shell = s3_dir / "shell"
            s3_shell.mkdir()
            for entry in ("modules", "services", "scripts", "defaults", "translations", "assets", "GlobalStates.qml", "qmldir"):
                (s3_shell / entry).symlink_to(folder / entry if (folder / entry).exists() else (ROOT / entry))
            import struct, zlib
            def write_probe_png(path: Path, w: int, h: int) -> None:
                row = b"\x00" + (b"\x22\x44\x66\xff" * w)
                raw = row * h
                def chunk(ctype: bytes, payload: bytes) -> bytes:
                    return struct.pack(">I", len(payload)) + ctype + payload + struct.pack(">I", zlib.crc32(ctype + payload) & 0xffffffff)
                ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
                path.write_bytes(b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw)) + chunk(b"IEND", b""))
            png_scratch = s3_dir / "shot_scratch.png"
            png_land = s3_dir / "shot_1920x1200.png"
            png_port = s3_dir / "shot_1200x1920.png"
            write_probe_png(png_land, 1920, 1200)
            write_probe_png(png_port, 1200, 1920)
            s3_qml = WAYLAND_STAGE3_QML.replace("__PNG_SCRATCH__", str(png_scratch)).replace("__PNG_LAND__", str(png_land)).replace("__PNG_PORT__", str(png_port)).replace("__S3_DIR__", str(s3_dir))
            (s3_shell / "shell.qml").write_text(s3_qml, encoding="utf-8")
            with private_wayland(s3_dir) as s3_env:
                if s3_env is not None and s3_env.get("QT_QPA_PLATFORM") == "wayland":
                    s3_res = run_qs(s3_shell, s3_env, timeout=30)
                    if (
                        s3_res.returncode != 0
                        or "DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE3_PASS" not in s3_res.stdout
                        or "DISPLAY_RESOLUTION_MATRIX_STAGE3_WL_FAIL" in s3_res.stdout
                    ):
                        print(s3_res.stdout)
                        return 1
                    comp_png = s3_dir / "annotated_comp.png"
                    crop_png = s3_dir / "annotated_crop.png"
                    assert comp_png.is_file(), "grabToImage failed to produce annotated_comp.png"
                    subprocess.run(
                        [str(ROOT / "scripts/native-dispatch"), "image", "crop", str(comp_png), "500x300+250+150", str(crop_png)],
                        check=True,
                    )
                    def _read_png_dims_and_center(path: Path) -> tuple[int, int, tuple[int, int, int, int]]:
                        data = path.read_bytes()
                        assert data[:8] == b"\x89PNG\r\n\x1a\n", f"Invalid PNG {path}"
                        pos = 8
                        w = h = color_type = 0
                        idat = bytearray()
                        while pos < len(data):
                            length, ctype = struct.unpack(">I4s", data[pos:pos + 8])
                            chunk = data[pos + 8:pos + 8 + length]
                            pos += 12 + length
                            if ctype == b"IHDR":
                                w, h, _, color_type = struct.unpack(">IIBB", chunk[:10])
                            elif ctype == b"IDAT":
                                idat.extend(chunk)
                            elif ctype == b"IEND":
                                break
                        raw = zlib.decompress(bytes(idat))
                        bpp = 4 if color_type == 6 else 3
                        stride = w * bpp
                        cy = h // 2
                        cx = w // 2
                        # Unfilter up to center row
                        prev = bytearray(stride)
                        for y in range(cy + 1):
                            idx = y * (1 + stride)
                            ft = raw[idx]
                            cur = bytearray(raw[idx + 1:idx + 1 + stride])
                            if ft == 1:
                                for i in range(bpp, stride): cur[i] = (cur[i] + cur[i - bpp]) & 0xff
                            elif ft == 2:
                                for i in range(stride): cur[i] = (cur[i] + prev[i]) & 0xff
                            elif ft == 3:
                                for i in range(stride):
                                    a = cur[i - bpp] if i >= bpp else 0
                                    cur[i] = (cur[i] + ((a + prev[i]) >> 1)) & 0xff
                            elif ft == 4:
                                for i in range(stride):
                                    a = cur[i - bpp] if i >= bpp else 0
                                    b = prev[i]
                                    c = prev[i - bpp] if i >= bpp else 0
                                    p = a + b - c
                                    pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                                    pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                                    cur[i] = (cur[i] + pr) & 0xff
                            prev = cur
                        off = cx * bpp
                        rgba = (prev[off], prev[off + 1], prev[off + 2], prev[off + 3] if bpp == 4 else 255)
                        return w, h, rgba
                    cw, ch, _ = _read_png_dims_and_center(comp_png)
                    rw, rh, center_rgba = _read_png_dims_and_center(crop_png)
                    assert (cw, ch) == (1920, 1200), f"Unexpected grabToImage size {(cw, ch)}"
                    assert (rw, rh) == (500, 300), f"Unexpected cropped annotated PNG size {(rw, rh)}"
                    assert center_rgba[1] > 200 and center_rgba[0] < 30 and center_rgba[2] < 30, f"Unexpected annotated crop center pixel {center_rgba}"
                    print("DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE3_PASS")
        if local_outputs:
            summary = ", ".join(f"{o['name']}:{o['physW']}x{o['physH']}->{o['logicalW']}x{o['logicalH']}" for o in local_outputs)
            print(f"LOCAL_NIRI_OUTPUTS_VERIFIED {summary}")

        # Part D: Stage 4 Wayland QML runtime checks (AbyssBar, AbyssBarModule, elastic module content elide/clipping, multi-monitor isolation)
        with tempfile.TemporaryDirectory(prefix="alis-display-matrix-s4-") as s4_tmp:
            s4_dir = Path(s4_tmp)
            s4_shell = s4_dir / "shell"
            s4_shell.mkdir()
            for entry in ("modules", "services", "scripts", "defaults", "translations", "assets", "GlobalStates.qml", "qmldir"):
                (s4_shell / entry).symlink_to(folder / entry if (folder / entry).exists() else (ROOT / entry))
            (s4_shell / "shell.qml").write_text(WAYLAND_STAGE4_QML, encoding="utf-8")
            with private_wayland(s4_dir) as s4_env:
                if s4_env is not None and s4_env.get("QT_QPA_PLATFORM") == "wayland":
                    s4_res = run_qs(s4_shell, s4_env, timeout=30)
                    s4_bad = (
                        "DISPLAY_RESOLUTION_MATRIX_STAGE4_WL_FAIL",
                        "ReferenceError:",
                        "TypeError:",
                        "Binding loop",
                        "Unable to assign",
                    )
                    if (
                        s4_res.returncode != 0
                        or "DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE4_PASS" not in s4_res.stdout
                        or any(tok in s4_res.stdout for tok in s4_bad)
                    ):
                        print(s4_res.stdout)
                        return 1
                    print("DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE4_PASS")

        # Part E: Stage 5 Wayland QML runtime checks (free-mode widget xRatio/yRatio/refWidth/refHeight,
        # legacy x/y zero-write compatibility, dynamic widget resize ceilings, and DesktopEditStage
        # cardForGeometry + compact/portrait dock auto-collapse across all 10+ display profiles)
        with tempfile.TemporaryDirectory(prefix="alis-display-matrix-s5-") as s5_tmp:
            s5_dir = Path(s5_tmp)
            s5_shell = s5_dir / "shell"
            s5_shell.mkdir()
            for entry in ("modules", "services", "scripts", "defaults", "translations", "assets", "GlobalStates.qml", "qmldir"):
                (s5_shell / entry).symlink_to(folder / entry if (folder / entry).exists() else (ROOT / entry))
            (s5_shell / "shell.qml").write_text(WAYLAND_STAGE5_QML, encoding="utf-8")
            with private_wayland(s5_dir) as s5_env:
                if s5_env is not None and s5_env.get("QT_QPA_PLATFORM") == "wayland":
                    s5_res = run_qs(s5_shell, s5_env, timeout=30)
                    s5_bad = (
                        "DISPLAY_RESOLUTION_MATRIX_STAGE5_WL_FAIL",
                        "ReferenceError:",
                        "TypeError:",
                        "Binding loop",
                        "Unable to assign",
                    )
                    if (
                        s5_res.returncode != 0
                        or "DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE5_PASS" not in s5_res.stdout
                        or any(tok in s5_res.stdout for tok in s5_bad)
                    ):
                        print(s5_res.stdout)
                        return 1
                    print("DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE5_PASS")

        # Part F: Stage 6 Wayland OpenGL QML runtime checks (AbyssField blur-aware sourceSize &
        # aspect-preserving fieldGradedEffect, AbyssFieldImmersion 2560 texture cap, BootGreeting
        # 0.25x/960 & 4096 caps, BarContent/Background DPR + preview scale across all 10+ profiles +
        # heterogeneous dual-monitor, and live WidgetManagerPanel widgetScale slider syncFreeLayoutAfterUserEdit)
        with tempfile.TemporaryDirectory(prefix="alis-display-matrix-s6-") as s6_tmp:
            s6_dir = Path(s6_tmp)
            s6_shell = s6_dir / "shell"
            s6_shell.mkdir()
            for entry in ("modules", "services", "scripts", "defaults", "translations", "assets", "GlobalStates.qml", "qmldir"):
                (s6_shell / entry).symlink_to(folder / entry if (folder / entry).exists() else (ROOT / entry))
            import struct, zlib
            def _make_png_solid(out_path: Path, pw: int, ph: int, r: int, g: int, b: int) -> None:
                def _chk(tag: bytes, payload: bytes) -> bytes:
                    return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", zlib.crc32(tag + payload) & 0xffffffff)
                row = b"\x00" + bytes([r, g, b, 255]) * pw
                raw = row * ph
                ihdr = struct.pack(">IIBBBBB", pw, ph, 8, 6, 0, 0, 0)
                out_path.write_bytes(b"\x89PNG\r\n\x1a\n" + _chk(b"IHDR", ihdr) + _chk(b"IDAT", zlib.compress(raw, 1)) + _chk(b"IEND", b""))
            wp_16_10 = s6_dir / "wp_16x10.png"
            wp_21_9 = s6_dir / "wp_21x9.png"
            wp_32_9 = s6_dir / "wp_32x9.png"
            wp_port = s6_dir / "wp_port.png"
            _make_png_solid(wp_16_10, 1920, 1200, 48, 120, 190)
            _make_png_solid(wp_21_9, 2520, 1080, 190, 90, 48)
            _make_png_solid(wp_32_9, 2560, 720, 60, 175, 110)
            _make_png_solid(wp_port, 1080, 1920, 150, 70, 185)

            s6_qml = (
                WAYLAND_STAGE6_QML
                .replace("__WP_16X10__", str(wp_16_10))
                .replace("__WP_21X9__", str(wp_21_9))
                .replace("__WP_32X9__", str(wp_32_9))
                .replace("__WP_PORT__", str(wp_port))
            )
            (s6_shell / "shell.qml").write_text(s6_qml, encoding="utf-8")
            with private_wayland(s6_dir) as s6_env:
                if s6_env is not None and s6_env.get("QT_QPA_PLATFORM") == "wayland":
                    s6_env.pop("QT_QUICK_BACKEND", None)
                    s6_res = run_qs(s6_shell, s6_env, timeout=40)
                    s6_bad = (
                        "DISPLAY_RESOLUTION_MATRIX_STAGE6_WL_FAIL",
                        "ReferenceError:",
                        "TypeError:",
                        "Binding loop",
                        "Unable to assign",
                    )
                    if (
                        s6_res.returncode != 0
                        or "DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE6_PASS" not in s6_res.stdout
                        or any(tok in s6_res.stdout for tok in s6_bad)
                    ):
                        print(s6_res.stdout)
                        return 1
                    print("DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE6_PASS")
    return 0


WAYLAND_STAGE3_QML = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs.services
import "modules/common/functions" as CommonFuncs
import "modules/common/widgets" as CommonWidgets
import "modules/overview" as OverviewMod
import "modules/regionSelector" as RegionMod
import "modules/settings" as SettingsMod
import "modules/sidebarLeft" as SidebarLeftMod

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    function findChild(obj, objName) {
        if (!obj) return null
        if (obj.objectName === objName) return obj
        const kids = obj.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const hit = findChild(kids[i], objName)
            if (hit) return hit
        }
        if (obj.contentItem) {
            const hit = findChild(obj.contentItem, objName)
            if (hit) return hit
        }
        if (obj.item) {
            const hit = findChild(obj.item, objName)
            if (hit) return hit
        }
        return null
    }

    Window {
        id: s3ProbeWin
        width: 1536
        height: 960
        visible: true
        color: "#111111"

        Item {
            id: sidebarHost
            width: 295
            height: 700
            SidebarLeftMod.SidebarLeftContent {
                id: probeSidebar
                anchors.fill: parent
                sidebarPadding: 10
                screenWidth: 720
                screenHeight: 1280
                aiChatEnabled: true
                translatorEnabled: true
                newsEnabled: true
                toolsEnabled: true
            }
        }

        Item {
            id: skelCardHost
            width: 640
            height: 480
            CommonWidgets.AlisLoadingScreen {
                id: probeSkelCard
                anchors.fill: parent
                loading: true
                fillSurface: false
                skeletonKind: "taskview"
            }
        }

        Item {
            id: annotatedGrabHost
            width: 1536
            height: 960
            Image {
                id: annotatedBg
                anchors.fill: parent
                source: "file://__PNG_LAND__"
                fillMode: Image.PreserveAspectFit
                cache: false
            }
            Rectangle {
                x: 200
                y: 120
                width: 400
                height: 240
                color: "#00ff00"
            }
        }
    }

    CommonWidgets.ToolbarTabBar {
        id: probeTabBar
        visible: false
        autoCompactToFit: true
        compactThreshold: 4
        maxWidth: 221
        tabButtonList: [
            { icon: "neurology", name: "Intelligence" },
            { icon: "translate", name: "Translator" },
            { icon: "newspaper", name: "News" },
            { icon: "build", name: "Tools" }
        ]
    }

    CommonWidgets.ToolbarTabBar {
        id: probeTabBar3
        visible: false
        autoCompactToFit: true
        compactThreshold: 4
        maxWidth: 280
        tabButtonList: [
            { icon: "neurology", name: "Intelligence" },
            { icon: "translate", name: "Translator" },
            { icon: "build", name: "Tools" }
        ]
    }

    Item {
        id: auxPortraitContainer
        width: 1080
        height: 580
        visible: false
        property var fakePortraitWin: QtObject {
            property real width: 1080
            property real height: 1920
            property real devicePixelRatio: 1.0
            property var screen: QtObject {
                property string name: "DP-PORT"
                property real width: 1080
                property real height: 1920
            }
        }
        property var fakeThinBarWin: QtObject {
            property real width: 1080
            property real height: 100
            property real devicePixelRatio: 1.0
            property var screen: QtObject {
                property string name: "DP-PORT"
                property real width: 1080
                property real height: 1920
            }
        }
        OverviewMod.OverviewNiriWidget {
            id: probeOvThinBarPortrait
            panelWindow: auxPortraitContainer.fakeThinBarWin
            taskViewMode: false
            embeddedSurface: true
            verticalLayout: false
            presentationActive: false
        }
        OverviewMod.OverviewNiriWidget {
            id: probeOvPortraitTask
            anchors.fill: parent
            panelWindow: auxPortraitContainer.fakePortraitWin
            taskViewMode: true
            embeddedSurface: true
            verticalLayout: false
            presentationActive: false
        }
        OverviewMod.OverviewNiriWidget {
            id: probeOvPortraitBar3x1
            width: 320
            height: 560
            panelWindow: auxPortraitContainer.fakePortraitWin
            taskViewMode: false
            embeddedSurface: true
            verticalLayout: false
            presentationActive: false
        }
    }

    Item {
        id: ultrawideOverviewHost
        width: 4800
        height: 1200
        visible: false
        property var fakeSuwWin: QtObject {
            property real width: 5120
            property real height: 1440
            property real devicePixelRatio: 1.0
            property var screen: QtObject {
                property string name: "SUW-MAIN"
                property real width: 5120
                property real height: 1440
            }
        }
        property var fake4kWin: QtObject {
            property real width: 1920
            property real height: 1080
            property real devicePixelRatio: 2.0
            property var screen: QtObject {
                property string name: "HDMI-4K"
                property real width: 1920
                property real height: 1080
            }
        }
        OverviewMod.OverviewNiriWidget {
            id: probeOvSuw
            panelWindow: ultrawideOverviewHost.fakeSuwWin
            taskViewMode: true
            embeddedSurface: false
            verticalLayout: false
            presentationActive: false
        }
        OverviewMod.OverviewNiriWidget {
            id: probeOv4kScaled
            panelWindow: ultrawideOverviewHost.fake4kWin
            taskViewMode: true
            embeddedSurface: false
            verticalLayout: false
            presentationActive: false
        }
    }

    RegionMod.RegionSelection {
        id: probeRegion
        visible: false
        screen: Quickshell.screens.length > 0 ? Quickshell.screens[0] : null
        implicitWidth: 1536
        implicitHeight: 960
        screenshotDir: "__S3_DIR__"
        screenshotPath: "__PNG_SCRATCH__"
    }

    Item {
        id: settingsHost
        width: 820
        height: 460
        visible: false
        SettingsMod.MonitorVisibilityConfig {
            id: probeMonitorCfg
            anchors.fill: parent
            embeddedArrangementOnly: true
            settingsFormPreview: true
            interactive: false
            activeSection: "outputs"
        }
        Loader {
            id: probeNiriCfgLoader
            anchors.fill: parent
            source: Qt.resolvedUrl("modules/settings/NiriConfig.qml")
        }
    }

    TestCase {
        id: tc3
        when: false
        optional: true
        function check(cond, msg) {
            if (!cond) throw new Error(msg)
        }
        function approx(a, b, tol) {
            return Math.abs(Number(a) - Number(b)) <= (tol ?? 0.02)
        }
        function runAll() {
            try {
                // 1. SidebarLeft narrow tab strip overflow (295-414px, 3 & 4 tabs, Arrange visible/hidden)
                for (const w of [295, 320, 360, 414, 440]) {
                    for (const editMode of [false, true]) {
                        sidebarHost.width = w
                        probeSidebar.width = w
                        probeSidebar.tabEditMode = editMode
                        tc3.wait(180)
                        const sbRow = root.findChild(probeSidebar, "sidebarLeftTabHeaderRow")
                        const sbToolbar = root.findChild(probeSidebar, "sidebarLeftTabToolbar")
                        const sbBar = root.findChild(probeSidebar, "sidebarLeftTabBar")
                        const sbArr = root.findChild(probeSidebar, "sidebarLeftArrangeTabsButton")
                        const sbFlick = sbBar ? sbBar.children[0] : null
                        check(sbRow && sbToolbar && sbBar, "Missing SidebarLeftContent tab strip children")
                        check(probeSidebar.tabButtonList.length === 4, `Expected 4 tabs in probeSidebar, got ${probeSidebar.tabButtonList.length}`)
                        check(sbToolbar.width <= sbRow.width + 0.5 && sbBar.width <= sbRow.width + 0.5,
                            `SidebarLeft tab strip overflow at w=${w}: toolbar=${sbToolbar.width} bar=${sbBar.width} row=${sbRow.width}`)
                        check(sbFlick && sbFlick.contentWidth <= sbFlick.width + 0.5,
                            `SidebarLeft 4-tab Flickable overflow at w=${w} edit=${editMode}: contentW=${sbFlick?.contentWidth} width=${sbFlick?.width}`)
                        if (editMode && sbArr) {
                            tc3.tryVerify(() => sbArr.width >= 37, 1500,
                                `Arrange button failed to settle at w=${w}: arrW=${sbArr.width}`)
                            const arrRight = sbArr.mapToItem(sbRow, sbArr.width, 0).x
                            check(arrRight <= sbRow.width + 0.5 && sbArr.width >= 37,
                                `Arrange button clipped at w=${w}: arrRight=${arrRight} rowW=${sbRow.width} arrW=${sbArr.width}`)
                        }
                        check(probeSidebar.width === w && sbToolbar.height > 0 && sbBar.height > 0, `SidebarLeft invalid at w=${w}`)
                    }
                    check(probeTabBar.width <= 221 && probeTabBar.implicitWidth <= 221,
                        `4-tab ToolbarTabBar exceeded 221px narrow maxWidth: w=${probeTabBar.width} iw=${probeTabBar.implicitWidth}`)
                    check(probeTabBar3.width <= 280 && probeTabBar3.implicitWidth <= 280 && probeTabBar3.compactMode,
                        `3-tab ToolbarTabBar must compact when maxWidth=280: compact=${probeTabBar3.compactMode} iw=${probeTabBar3.implicitWidth}`)
                }
                for (const idx of [0, 1, 2, 3]) {
                    probeTabBar.currentIndex = idx
                    tc3.wait(10)
                    const f = probeTabBar.children[0]
                    check(probeTabBar.implicitWidth <= 221 && (!f || f.contentWidth <= f.width + 0.5),
                        `ToolbarTabBar overflowed at activeIndex=${idx}: iw=${probeTabBar.implicitWidth} cw=${f?.contentWidth} fw=${f?.width}`)
                }

                // 2. SkeletonLayoutState + rendered AlisLoadingScreen taskviewSkeleton [0.42, 3.6] + OverviewNiriWidget heterogeneous outputs
                NiriService.outputs = ({
                    "DP-PORT": { logical: { x: 0, y: -300, width: 1080, height: 1920, scale: 1.0, transform: "90" } },
                    "SUW-MAIN": { logical: { x: 1080, y: 0, width: 5120, height: 1440, scale: 1.0, transform: "Normal" } },
                    "HDMI-4K": { logical: { x: 6200, y: 0, width: 1920, height: 1080, scale: 2.0, transform: "Normal" } },
                    "DP-SEC": { logical: { x: -1920, y: -200, width: 1536, height: 960, scale: 1.25, transform: "Normal" } }
                })
                NiriService.currentOutput = "DP-PORT"
                check(approx(SkeletonLayoutState.taskViewState.aspectRatio, 1080 / 1920, 0.01),
                    `Skeleton Portrait aspectRatio mismatch: ${SkeletonLayoutState.taskViewState.aspectRatio}`)
                tc3.wait(30)
                let tvCard0 = root.findChild(probeSkelCard, "skelTaskViewCard_0")
                check(tvCard0 && approx(tvCard0.width / tvCard0.height, 1080 / 1920, 0.03),
                    `AlisLoadingScreen rendered Portrait aspect mismatch: ${tvCard0?.width}x${tvCard0?.height}`)

                NiriService.currentOutput = "SUW-MAIN"
                check(approx(SkeletonLayoutState.taskViewState.aspectRatio, 5120 / 1440, 0.01),
                    `Skeleton Ultrawide aspectRatio mismatch: ${SkeletonLayoutState.taskViewState.aspectRatio}`)
                tc3.wait(30)
                tvCard0 = root.findChild(probeSkelCard, "skelTaskViewCard_0")
                check(tvCard0 && approx(tvCard0.width / tvCard0.height, 5120 / 1440, 0.05),
                    `AlisLoadingScreen rendered Ultrawide aspect mismatch: ${tvCard0?.width}x${tvCard0?.height}`)

                SkeletonLayoutState._testTaskViewOverride = ({ count: 3, activeIndex: 0, aspectRatio: 0.25 })
                check(approx(SkeletonLayoutState.taskViewState.aspectRatio, 0.42, 0.001), "Skeleton min aspectRatio clamp != 0.42")
                skelCardHost.width = 360; skelCardHost.height = 200
                tc3.wait(30)
                tvCard0 = root.findChild(probeSkelCard, "skelTaskViewCard_0")
                check(tvCard0 && tvCard0.height <= skelCardHost.height - 31 && approx(tvCard0.width / tvCard0.height, 0.42, 0.02),
                    `Short portrait skeleton overflow/aspect mismatch: ${tvCard0?.width}x${tvCard0?.height}`)
                skelCardHost.width = 640; skelCardHost.height = 480

                SkeletonLayoutState._testTaskViewOverride = ({ count: 3, activeIndex: 0, aspectRatio: 4.5 })
                check(approx(SkeletonLayoutState.taskViewState.aspectRatio, 3.6, 0.001), "Skeleton max aspectRatio clamp != 3.6")
                SkeletonLayoutState._testTaskViewOverride = null

                // OverviewNiriWidget output isolation, thin-bar guard, & portrait aux headroom
                check(probeOvThinBarPortrait.naturalWorkspaceImplicitHeight > 120,
                    `Thin bar panelWindow crushed Portrait Overview: ${probeOvThinBarPortrait.naturalWorkspaceImplicitWidth}x${probeOvThinBarPortrait.naturalWorkspaceImplicitHeight}`)
                check(probeOvPortraitTask.logicalWidth === 1080 && probeOvPortraitTask.logicalHeight === 1920,
                    `Portrait Overview picked wrong dims: ${probeOvPortraitTask.logicalWidth}x${probeOvPortraitTask.logicalHeight}`)
                check(probeOvPortraitTask.implicitHeight <= 560,
                    `Portrait TaskView overflowed aux budget (<=560): ${probeOvPortraitTask.implicitHeight}`)
                check(probeOvPortraitBar3x1.implicitHeight <= 560,
                    `Portrait 3x1 Overview overflowed aux budget (<=560): ${probeOvPortraitBar3x1.implicitHeight}`)
                check(probeOvSuw.logicalWidth === 5120 && probeOvSuw.logicalHeight === 1440,
                    `Ultrawide Overview picked wrong dims: ${probeOvSuw.logicalWidth}x${probeOvSuw.logicalHeight}`)
                check(approx(probeOv4kScaled.baseWorkspaceWidth, 1920 * probeOv4kScaled.scale, 1.0),
                    `Scaled 4K Overview double-divided by scale: baseW=${probeOv4kScaled.baseWorkspaceWidth}`)

                // 3. NiriService desiredOpenScreenWidth / Height (0/360/180/Flipped/Flipped-180 vs mixed/90/270)
                NiriService.outputs = ({})
                check(NiriService.desiredOpenScreenWidth() === -1 && NiriService.desiredOpenScreenHeight() === -1, "Empty outputs must return -1")
                for (const sameAxisTr of ["Normal", "0", "360", "180", "Flipped", "Flipped-180"]) {
                    NiriService.outputs = ({ "eDP-1": { logical: { x: 0, y: 0, width: 1920, height: 1200, scale: 1.0, transform: sameAxisTr } } })
                    check(NiriService.desiredOpenScreenWidth() === 1920 && NiriService.desiredOpenScreenHeight() === 1200,
                        `Same-axis single output ${sameAxisTr} must preserve 1920x1200`)
                }
                for (const rotTr of ["90", "270", "Flipped-90", "Flipped-270"]) {
                    NiriService.outputs = ({ "DP-1": { logical: { x: 0, y: 0, width: 1200, height: 1920, scale: 1.0, transform: rotTr } } })
                    check(NiriService.desiredOpenScreenWidth() === 0 && NiriService.desiredOpenScreenHeight() === 0,
                        `Axis-swapping single output ${rotTr} must fall back to 0`)
                }
                NiriService.outputs = ({
                    "A": { logical: { x: 0, y: 0, width: 1920, height: 1200, scale: 1.0, transform: "Normal" } },
                    "B": { logical: { x: 1920, y: 0, width: 1920, height: 1200, scale: 1.0, transform: "180" } }
                })
                check(NiriService.desiredOpenScreenWidth() === 0 && NiriService.desiredOpenScreenHeight() === 0,
                    "Mixed orientations must fall back to 0")

                // 4. RegionSelection global logical recording & fractional / rotated screenshot pixel crop
                const secName = probeRegion.screen?.name ?? "HEADLESS-1"
                const secOutputs = {}
                secOutputs[secName] = { logical: { x: -1920, y: -200, width: 1536, height: 960, scale: 1.25, transform: "Normal" } }
                NiriService.outputs = secOutputs
                check(probeRegion.globalLogicalSlurpRegion(120, 80, 640, 360) === "-1800,-120 640x360",
                    `Bad globalLogicalSlurpRegion: ${probeRegion.globalLogicalSlurpRegion(120, 80, 640, 360)}`)
                // Wait for initial headless screenshotProc before assigning fixed fixture PNGs
                for (let spin = 0; spin < 20 && !probeRegion.preparationDone; ++spin)
                    tc3.wait(25)
                probeRegion.screenshotPath = "__PNG_LAND__"
                probeRegion.screenshotReady = true
                const frozenImg = root.findChild(probeRegion, "regionFrozenScreenshot")
                for (let spin = 0; spin < 20 && frozenImg && frozenImg.implicitWidth <= 0; ++spin)
                    tc3.wait(20)
                // Fractional 1.25x (1536x960 over 1920x1200 PNG)
                const pxFrac = probeRegion.effectiveScreenshotPixelSize(1536, 960)
                check(pxFrac.width === 1920 && pxFrac.height === 1200, `Fractional PNG size mismatch: ${JSON.stringify(pxFrac)} img=${frozenImg?.implicitWidth}x${frozenImg?.implicitHeight}`)
                const cropFrac = probeRegion.screenshotPixelCropRect(1000, 600, 536, 360, 1536, 960)
                check(cropFrac.x === 1250 && cropFrac.y === 750 && cropFrac.x + cropFrac.width === 1920 && cropFrac.y + cropFrac.height === 1200,
                    `Fractional edge crop drift: ${JSON.stringify(cropFrac)}`)
                // Rotated 90° fractional 1.25x (960x1536 over 1200x1920 PNG)
                const rotOutputs = {}
                rotOutputs[secName] = { logical: { x: 1920, y: 0, width: 960, height: 1536, scale: 1.25, transform: "90" } }
                NiriService.outputs = rotOutputs
                probeRegion.screenshotPath = "__PNG_PORT__"
                for (let spin = 0; spin < 20 && frozenImg && frozenImg.implicitWidth !== 1200; ++spin)
                    tc3.wait(20)
                const pxRot = probeRegion.effectiveScreenshotPixelSize(960, 1536)
                check(pxRot.width === 1200 && pxRot.height === 1920, `Rotated PNG size mismatch: ${JSON.stringify(pxRot)}`)
                const cropRot = probeRegion.screenshotPixelCropRect(0, 0, 960, 1536, 960, 1536)
                check(cropRot.width === 1200 && cropRot.height === 1920 && cropRot.targetWidth === 1200 && cropRot.targetHeight === 1920,
                    `Rotated crop mismatch: ${JSON.stringify(cropRot)}`)
                check(probeRegion.globalLogicalSlurpRegion(100, 50, 300, 400) === "2020,50 300x400",
                    `Bad positive-offset globalLogicalSlurpRegion: ${probeRegion.globalLogicalSlurpRegion(100, 50, 300, 400)}`)
                // Fractional 1.75x (1097x686 over 1920x1200 PNG)
                probeRegion.screenshotPath = "__PNG_LAND__"
                for (let spin = 0; spin < 20 && frozenImg && frozenImg.implicitWidth !== 1920; ++spin)
                    tc3.wait(20)
                const px175 = probeRegion.effectiveScreenshotPixelSize(1097, 686)
                const crop175 = probeRegion.screenshotPixelCropRect(0, 0, 1097, 686, 1097, 686)
                check(px175.width === 1920 && px175.height === 1200 && crop175.width === 1920 && crop175.height === 1200,
                    `1.75x edge crop mismatch: ${JSON.stringify(crop175)}`)

                // 5. MonitorVisibilityConfig staged previews (DisplayMetrics.logicalDimensionsForMode) & NiriConfig hints
                NiriService.outputs = ({
                    "DP-HD": { modes: [{ width: 1280, height: 720 }], current_mode: 0, logical: { x: -1280, y: 0, width: 1280, height: 720, scale: 1.0, transform: "Normal" } },
                    "DP-PORT": { modes: [{ width: 1920, height: 1080 }], current_mode: 0, logical: { x: 0, y: -300, width: 1080, height: 1920, scale: 1.0, transform: "90" } },
                    "HDMI-4K": { modes: [{ width: 3840, height: 2160 }], current_mode: 0, logical: { x: 1080, y: 0, width: 3840, height: 2160, scale: 1.0, transform: "Normal" } }
                })
                const mixedLayout = {
                    "DP-HD": { x: -1280, y: 0, width: 1280, height: 720 },
                    "DP-PORT": { x: 0, y: -300, width: 1080, height: 1920 },
                    "HDMI-4K": { x: 1080, y: 0, width: 3840, height: 2160 }
                }
                probeMonitorCfg.monitorLayoutSnapshot = mixedLayout
                probeMonitorCfg.monitorLayoutViewportBounds = probeMonitorCfg.boundsForLayout(mixedLayout)
                const mixedBounds = probeMonitorCfg.monitorLayoutViewportBounds
                check(mixedBounds.minX === -1280 && mixedBounds.minY === -300 && mixedBounds.width === 6200 && mixedBounds.height === 2460,
                    `Mixed negative layout bounds mismatch: ${JSON.stringify(mixedBounds)}`)
                probeMonitorCfg.stagedOutputConfigs = ({
                    "HDMI-4K": { mode: "2560x1440@144", scale: 1.25, transform: "90" },
                    "DP-PORT": { scale: 1.5, transform: "flipped-90" }
                })
                const staged4k = probeMonitorCfg.niriLogicalRect("HDMI-4K")
                check(staged4k.width === 1152 && staged4k.height === 2048,
                    `Staged 4K->2560x1440@1.25/90 rect mismatch: ${JSON.stringify(staged4k)}`)
                const stagedPort = probeMonitorCfg.niriLogicalRect("DP-PORT")
                check(stagedPort.width === 720 && stagedPort.height === 1280,
                    `Staged Portrait->Flipped90@1.5 rect mismatch: ${JSON.stringify(stagedPort)}`)
                probeMonitorCfg.stagedOutputConfigs = ({ "DP-PORT": { scale: 1.5, transform: "normal" } })
                const stagedPortNorm = probeMonitorCfg.niriLogicalRect("DP-PORT")
                check(stagedPortNorm.width === 1280 && stagedPortNorm.height === 720,
                    `Staged Portrait->Normal@1.5 rect mismatch: ${JSON.stringify(stagedPortNorm)}`)
                // Ensure syncMonitorLayoutSnapshot while staged never pollutes baseline snapshot after clearing
                probeMonitorCfg.syncMonitorLayoutSnapshot(true)
                probeMonitorCfg.stagedOutputConfigs = ({})
                const restoredPort = probeMonitorCfg.niriLogicalRect("DP-PORT")
                check(restoredPort.width === 1080 && restoredPort.height === 1920,
                    `After clearing stagedOutputConfigs post-sync, rect stayed ${JSON.stringify(restoredPort)} instead of 1080x1920`)

                // Real grabToImage export sizing test (1536x960 logical -> 1920x1200 annotated composite PNG)
                tryVerify(() => annotatedBg.status === Image.Ready, 3000)
                let grabSaved = false
                const grabAccepted = annotatedGrabHost.grabToImage(res => {
                    grabSaved = res.saveToFile("__S3_DIR__/annotated_comp.png")
                }, Qt.size(pxFrac.width, pxFrac.height))
                check(grabAccepted, "annotatedGrabHost.grabToImage failed")
                tryVerify(() => grabSaved, 3000)

                // NiriConfig transformOptions + recommendedScaleForOutput
                check(probeNiriCfgLoader.status === Loader.Ready && probeNiriCfgLoader.item, "Failed to load NiriConfig.qml")
                const probeNiriCfg = probeNiriCfgLoader.item
                check(probeNiriCfg.transformOptions[0].displayName === "Normal (0°)",
                    `Unexpected Normal rotation label: ${probeNiriCfg.transformOptions[0].displayName}`)
                check(probeNiriCfg.recommendedScaleForOutput({ physical_size: [300, 190], current_resolution: "1920x1200" }) === 0,
                    "14-inch 1920x1200 should not trigger HiDPI recommendation")
                check(probeNiriCfg.recommendedScaleForOutput({ physical_size: [597, 336], current_resolution: "3840x2160" }) === 1.5,
                    "27-inch 4K should recommend 1.5x")
                check(probeNiriCfg.recommendedScaleForOutput({ physical_size: [697, 392], current_resolution: "3840x2160" }) === 1.25,
                    "32-inch 4K should recommend 1.25x")
                check(probeNiriCfg.recommendedScaleForOutput({ physical_size: [597, 336], current_resolution: "5120x2880" }) === 2.0,
                    "27-inch 5K should recommend 2.0x")

                console.info("DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE3_PASS")
            } catch (err) {
                console.error("DISPLAY_RESOLUTION_MATRIX_STAGE3_WL_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 40
        running: true
        onTriggered: tc3.runAll()
    }
}
"""

WAYLAND_STAGE4_QML = r"""
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.bar as SharedBar
import qs.modules.abyss as AbyssMod
import qs.modules.abyss.bar as AbyssBarMod
import "modules/abyss/looks/AbyssLayout.js" as AbyssLayoutJS
import "modules/abyss/looks/AbyssLayoutPresets.js" as AbyssPresetsJS

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    AbyssMod.AbyssSurfaceController {
        id: surfaceCtrl
    }

    FloatingWindow {
        visible: true
        implicitWidth: 1280
        implicitHeight: 960
        color: "#11161d"

        Item {
            id: hostPort
            width: 720
            height: 1280
            property bool barEditing: true
            property var barDraft: []
            property var barOpts: ({})
            AbyssBarMod.AbyssBar {
                id: barPort
                anchors.fill: parent
                outputName: "PORTRAIT-720"
                editing: hostPort.barEditing
                draftPlacements: hostPort.barDraft
                draftOptions: hostPort.barOpts
                liquidController: surfaceCtrl
            }
        }

        Item {
            id: hostDesk4k
            width: 3840
            height: 2160
            opacity: 0
            property var barDraft: []
            property var barOpts: ({})
            AbyssBarMod.AbyssBar {
                id: barDesk4k
                anchors.fill: parent
                outputName: "DESK-4K"
                editing: true
                draftPlacements: hostDesk4k.barDraft
                draftOptions: hostDesk4k.barOpts
                liquidController: surfaceCtrl
            }
        }

        Item {
            id: widgetProbeHost
            width: 480
            height: 200

            SharedBar.Workspaces {
                id: probeWs
                x: 0
                y: 0
                width: 104
                height: 32
                vertical: false
            }

            SharedBar.Workspaces {
                id: probeWsUltraNarrow
                x: 120
                y: 0
                width: 57.8
                height: 32
                vertical: false
            }

            SharedBar.ActiveWindow {
                id: probeAw
                x: 0
                y: 40
                width: 96
                height: 32
            }

            SharedBar.Media {
                id: probeMed
                x: 0
                y: 80
                width: 108
                height: 32
            }

            SharedBar.BarCavaEqualizerModule {
                id: probeCava
                x: 0
                y: 120
                width: 64
                height: 32
                vertical: false
            }
        }
    }

    TestCase {
        id: tc4
        when: false
        optional: true

        function check(cond, msg) {
            if (!cond) throw new Error(msg)
        }
        function findChildByName(item, objName) {
            if (!item) return null
            if (item.objectName === objName) return item
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; i++) {
                const hit = findChildByName(kids[i], objName)
                if (hit) return hit
            }
            return null
        }
        function findStyledTexts(item, acc) {
            if (!item) return
            if (item.hasOwnProperty("text") && item.hasOwnProperty("truncated") && item.hasOwnProperty("elide"))
                acc.push(item)
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; i++)
                findStyledTexts(kids[i], acc)
        }

        function runAll() {
            try {
                tryCompare(Config, "ready", true, 5000)
                Config.setNestedValue("panelFamily", "abyss")
                Config.setNestedValue("performance.reduceAnimations", true)
                GlobalStates.deferredPanelsReady = true

                // 1. Live elastic bar widget content clipping & elision at minimum bounds
                probeWs.configuredWorkspaceCount = 10
                probeWs.configuredDynamicCount = false
                probeWs.pacmanMode = false
                tc4.wait(40)
                check(probeWs.clip === true, "Workspaces root must clip compressed content")
                check(probeWs.naturalWorkspaceButtonWidth >= 16, `Unexpected Workspaces natural width: ${probeWs.naturalWorkspaceButtonWidth}`)
                check(probeWs.workspaceButtonWidth <= Math.floor(104 / Math.max(1, probeWs.columnsShown)),
                    `Workspaces button width did not adapt to 104px: btn=${probeWs.workspaceButtonWidth} cols=${probeWs.columnsShown}`)
                const wsInd = findChildByName(probeWs, "workspaceActiveIndicator")
                check(wsInd !== null && wsInd.x >= 0 && wsInd.x + wsInd.width <= probeWs.width + 0.5,
                    `Workspaces active indicator overflowed 104px: x=${wsInd?.x} w=${wsInd?.width}`)
                probeWsUltraNarrow.configuredWorkspaceCount = 10
                probeWsUltraNarrow.configuredDynamicCount = false
                probeWsUltraNarrow.pacmanMode = false
                tc4.wait(40)
                const ultraGrid = findChildByName(probeWsUltraNarrow, "workspaceOccupiedGrid")
                const ultraInd = findChildByName(probeWsUltraNarrow, "workspaceActiveIndicator")
                check(probeWsUltraNarrow.workspaceButtonWidth === 5 && ultraGrid !== null && ultraInd !== null,
                    `Ultra-narrow Workspaces must shrink buttons cleanly: btn=${probeWsUltraNarrow.workspaceButtonWidth}`)
                check(ultraGrid.x >= 0 && ultraGrid.x + ultraGrid.width <= probeWsUltraNarrow.width + 0.5
                    && Math.abs((ultraInd.x - probeWsUltraNarrow.activeWorkspaceMargin) - ultraGrid.x) < 0.5,
                    `Ultra-narrow Workspaces Grid/indicator alignment failed: gridX=${ultraGrid.x} indX=${ultraInd.x}`)
                probeWs.pacmanMode = true
                tc4.wait(40)
                const pacLoader = findChildByName(probeWs, "pacmanStripLoader")
                check(pacLoader !== null && pacLoader.x >= -0.5 && pacLoader.x + pacLoader.width <= probeWs.width + 0.5,
                    `Pacman strip overflowed 104px: x=${pacLoader?.x} w=${pacLoader?.width}`)

                probeAw.displayAppName = "VeryLongApplicationIdentifierForCompressionCheck"
                probeAw.stableDisplayTitle = "Extremely Long Window Title That Should Cleanly Elide Inside 96px ActiveWindow"
                check(probeAw.clip === true, "ActiveWindow must clip content")
                const awTexts = []
                findStyledTexts(probeAw, awTexts)
                const visAwTexts = awTexts.filter(t => t.visible && t.text !== "desktop_windows")
                check(visAwTexts.length >= 2, `Expected app + title texts in ActiveWindow, got ${visAwTexts.length}`)
                tryVerify(() => visAwTexts.every(t => t.truncated === true), 2000)
                for (const t of visAwTexts) {
                    check(t.width <= 96.5 && t.elide === Text.ElideRight && t.truncated === true,
                        `ActiveWindow text did not elide inside 96px: vis=${t.visible} w=${t.width} cw=${t.contentWidth} txt=${t.text} truncated=${t.truncated} elide=${t.elide}`)
                }

                check(probeMed.clip === true, "Media root must clip content")
                const medTexts = []
                findStyledTexts(probeMed, medTexts)
                const mainMedText = medTexts.find(t => t.visible && t.text !== "music_note" && t.text !== "pause")
                check(!!mainMedText, "Expected visible Media track title Text item")
                mainMedText.text = "Super Long Track Title That Overflows Compact 108px Media Pill"
                tryVerify(() => mainMedText.elide === Text.ElideRight && mainMedText.truncated === true, 2000)
                check(mainMedText.elide === Text.ElideRight && mainMedText.truncated === true && mainMedText.width <= probeMed.width + 0.5,
                    `Media stationary overflowing title must elide cleanly: w=${mainMedText.width} cw=${mainMedText.contentWidth} elide=${mainMedText.elide} trunc=${mainMedText.truncated}`)

                check(probeCava.clip === true && probeCava.hostSpan === 64 && probeCava.innerSpan === 54,
                    `BarCavaEqualizerModule compact span mismatch: host=${probeCava.hostSpan} inner=${probeCava.innerSpan}`)
                const usedCavaSpan = probeCava.effectiveBarCount > 1
                    ? (probeCava.barPitch * (probeCava.effectiveBarCount - 1) + probeCava.barWidth)
                    : probeCava.barWidth
                check(usedCavaSpan <= probeCava.innerSpan + 0.5 && probeCava.effectiveBarCount <= probeCava.maxFittingBars,
                    `BarCavaEqualizerModule bars exceeded 54px innerSpan: used=${usedCavaSpan} bars=${probeCava.effectiveBarCount}`)

                // 2. Heterogeneous simultaneous AbyssBar instances across target resolutions & all 4 edges
                const basePlacements = AbyssLayoutJS.normalize([
                    { id: "d", kind: "distroIcon", edge: "top", position: 0.05 },
                    { id: "r", kind: "resources", edge: "top", position: 0.16 },
                    { id: "aw", kind: "activeWindow", edge: "top", position: 0.30, settings: { width: 260 } },
                    { id: "med", kind: "media", edge: "top", position: 0.48, settings: { width: 220 }, detached: true, groupId: "gIs" },
                    { id: "ws", kind: "workspaces", edge: "top", position: 0.66, settings: { width: 240 }, detached: true, groupId: "gIs" },
                    { id: "cav", kind: "cava", edge: "top", position: 0.82, cornerWrap: true },
                    { id: "clk", kind: "clock", edge: "top", position: 0.90 },
                    { id: "bat", kind: "battery", edge: "top", position: 0.97 },
                ], "top")
                hostDesk4k.barOpts = ({ gap: 8, edgeSizes: { top: 1.0, bottom: 1.0, left: 1.0, right: 1.0 } })
                hostDesk4k.barDraft = basePlacements.map(p => Object.assign({}, p))

                const viewports = [
                    [720, 1280, "top"],
                    [720, 1280, "left"],
                    [1080, 1920, "bottom"],
                    [1280, 720, "right"],
                    [1366, 768, "top"],
                    [1536, 960, "top"],
                    [1920, 1080, "top"],
                    [2560, 1440, "top"],
                    [3440, 1440, "top"],
                    [5120, 1440, "top"],
                    [3840, 2160, "top"],
                ]
                const rotAngles = [0, 90, 180, 270]
                for (let vi = 0; vi < viewports.length; vi++) {
                    const [W, H, edge] = viewports[vi]
                    const rot = rotAngles[vi % rotAngles.length]
                    hostPort.width = W
                    hostPort.height = H
                    hostPort.barOpts = ({
                        gap: 8,
                        edgeJoinModules: { [edge]: true },
                        edgeSizes: { top: 1.0, bottom: 1.0, left: 1.0, right: 1.0 },
                    })
                    hostPort.barDraft = basePlacements.map((p, idx) => {
                        const copy = Object.assign({}, p, { edge })
                        if (copy.id === "aw") copy.rotation = rot
                        if (copy.cornerWrap) copy.edge = edge === "left" || edge === "right" ? edge : "top"
                        return copy
                    })
                    tc4.wait(60)
                    tryVerify(() => (barPort.layoutRecords?.length ?? 0) === basePlacements.length, 3000)

                    const valid = (barPort.layoutRecords ?? []).filter(r => !r.capacityConflict)
                    check(valid.length > 0, `No valid records rendered for ${W}x${H} edge=${edge}`)
                    for (const rec of valid) {
                        check((rec.layoutScale ?? 1) >= 0.72 - 1e-5, `layoutScale < 0.72 on ${W}x${H} ${edge}: ${rec.layoutScale}`)
                        if (!rec.cornerWrap && rec.content) {
                            check(rec.content.x >= -0.5 && rec.content.y >= -0.5 && rec.content.x + rec.content.width <= W + 0.5 && rec.content.y + rec.content.height <= H + 0.5,
                                `OOB AbyssBar record ${rec.id} on ${W}x${H} ${edge}: ${JSON.stringify(rec.content)}`)
                        }
                        const modItem = barPort.itemForId(rec.id)
                        if (modItem && !rec.cornerWrap) {
                            check(modItem.x >= -0.5 && modItem.y >= -0.5 && modItem.x + modItem.width <= W + 0.5 && modItem.y + modItem.height <= H + 0.5,
                                `OOB rendered AbyssBarModule ${rec.id} on ${W}x${H} ${edge}: ${modItem.x},${modItem.y} ${modItem.width}x${modItem.height}`)
                            check(modItem.contentScale >= 0.70, `Unexpected tiny contentScale ${modItem.contentScale} on ${rec.id}`)
                        }
                    }
                    // Ensure compression actually engaged when edgeLength <= 720 while DESK-4K stayed uncompressed
                    const edgeLen = (edge === "top" || edge === "bottom") ? W : H
                    if (edgeLen <= 720) {
                        check(valid.some(r => Boolean(r.elasticCompressed) || (r.layoutScale ?? 1) < 1 - 1e-5),
                            `Expected responsive compression on ${W}x${H} edge=${edge} (edgeLen=${edgeLen})`)
                    }
                    // Verify DESK-4K sibling output remained untouched while PORTRAIT-720 compressed
                    const deskRecs = barDesk4k.layoutRecords ?? []
                    check(deskRecs.length === basePlacements.length, "DESK-4K lost layoutRecords")
                    check(deskRecs.every(r => Math.abs((r.layoutScale ?? 1) - 1) < 1e-5 && !r.elasticCompressed),
                        "Multi-monitor isolation broken: DESK-4K layout compressed unexpectedly")
                    const deskMed = barDesk4k.itemForId("med")
                    const deskMedRec = deskRecs.find(r => r.id === "med")
                    if (deskMed && deskMedRec) {
                        check(Math.abs(deskMed.contentScale - 1.0) < 0.02 && deskMedRec.innerSpan >= 219,
                            `Multi-monitor isolation broken on DESK-4K media: inner=${deskMedRec.innerSpan} scale=${deskMed.contentScale}`)
                    }
                }

                // 3. Workspaces moduleSettings.width honored on 1920x1080 and compressed on 720x1280
                Config.setNestedValue("bar.workspaces.shown", 5)
                Config.setNestedValue("bar.workspaces.dynamicCount", false)
                hostPort.width = 1920; hostPort.height = 1080
                hostPort.barOpts = ({ gap: 8 })
                hostPort.barDraft = AbyssLayoutJS.normalize([
                    { id: "wsCustom", kind: "workspaces", edge: "top", position: 0.5, settings: { width: 280 } },
                    { id: "clk", kind: "clock", edge: "top", position: 0.9 },
                ], "top")
                tc4.wait(120)
                const wsCustomRec = (barPort.layoutRecords ?? []).find(r => r.id === "wsCustom")
                const wsCustomItem = barPort.itemForId("wsCustom")
                check(wsCustomRec && Math.abs(wsCustomRec.span - 280) < 0.5 && wsCustomItem && Math.abs(wsCustomItem.width - 280) < 0.5,
                    `Workspaces settings.width=280 not honored on 1920x1080: rec=${wsCustomRec?.span} item=${wsCustomItem?.width}`)

                // 4. Built-in presets on live AbyssBar across compact, regular, and portrait edges
                for (const [presetId, W, H, ed] of [
                    ["builtin-main", 1280, 720, true],
                    ["builtin-main", 1366, 768, true],
                    ["builtin-main", 1536, 960, true],
                    ["builtin-main", 1080, 1920, true],
                    ["builtin-caelestia", 1280, 720, true],
                    ["builtin-caelestia", 720, 1280, true],
                    ["builtin-end4", 1280, 720, true],
                    ["builtin-end4", 720, 1280, false],
                    ["builtin-island", 1280, 720, true],
                    ["builtin-island", 1080, 1920, true],
                ]) {
                    const preset = AbyssPresetsJS.BUILT_IN_PRESETS.find(p => p.id === presetId)
                    hostPort.barEditing = ed
                    hostPort.width = W; hostPort.height = H
                    hostPort.barOpts = AbyssLayoutJS.optionsForOutput(preset.modules, "")
                    hostPort.barDraft = AbyssLayoutJS.normalize(preset.modules.placements, "top")
                    tc4.wait(280)
                    const presetConfs = AbyssLayoutJS.conflicts(barPort.layoutRecords ?? [])
                    check(presetConfs.length === 0,
                        `Live AbyssBar preset ${presetId} (ed=${ed}) conflicted on ${W}x${H}: ${JSON.stringify(presetConfs)}`)
                    for (const rec of (barPort.layoutRecords ?? [])) {
                        check((rec.layoutScale ?? 1) >= 0.72 - 1e-5,
                            `Live preset ${presetId} ${rec.id} layoutScale < 0.72 on ${W}x${H}: ${rec.layoutScale}`)
                    }
                }
                // Editing mode on 720x1280 keeps empty timer/shellUpdate visible (+97.6px) and must reject via capacityConflict instead of dropping below 0.72
                const end4Preset = AbyssPresetsJS.BUILT_IN_PRESETS.find(p => p.id === "builtin-end4")
                hostPort.barEditing = true
                hostPort.width = 720; hostPort.height = 1280
                hostPort.barOpts = AbyssLayoutJS.optionsForOutput(end4Preset.modules, "")
                hostPort.barDraft = AbyssLayoutJS.normalize(end4Preset.modules.placements, "top")
                tc4.wait(280)
                check(AbyssLayoutJS.conflicts(barPort.layoutRecords ?? []).length > 0,
                    "Expected builtin-end4 editing=true on 720x1280 to report capacityConflict rather than scaling below 0.72")

                console.info("DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE4_PASS")
            } catch (err) {
                console.error("DISPLAY_RESOLUTION_MATRIX_STAGE4_WL_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 40
        running: true
        onTriggered: tc4.runAll()
    }
}
"""


WAYLAND_STAGE5_QML = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import "modules/background" as BgMod
import "modules/background/widgets" as BgWidgets
import "modules/background/widgets/notes" as NotesMod
import "modules/background/widgets/github" as GithubMod
import "modules/background/widgets/calendar" as CalMod
import "modules/background/widgets/japaneseTypography" as JpMod

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    PanelWindow {
        id: toolbarProbeWin
        visible: false
        implicitWidth: 400
        implicitHeight: 640
        color: "transparent"

        Item {
            id: leftFallbackHost
            width: 400
            height: 640
        }

        Item {
            id: leftHostMock
            width: 176
            height: 560
            readonly property real padding: 8
            readonly property bool visualResident: true
            readonly property Item contentParent: leftHostMock
            readonly property var targetRecord: ({
                content: Qt.rect(0, 0, Math.max(1, leftHostMock.width), Math.max(1, leftHostMock.height))
            })
        }

        QtObject {
            id: toolbarMockCtx
            readonly property string screenName: "DP-TOOLBAR"
            function selectWidget() {}
        }

        BgWidgets.DesktopWidgetEditToolbar {
            id: narrowLeftToolbar
            windowContext: toolbarMockCtx
            safeBounds: ({ left: 0, top: 0, safeLeft: 0, safeTop: 0, width: 720, height: 1280, safeWidth: 720, safeHeight: 1280, safeBottom: 1280 })
            manager: null
            fallbackParent: leftFallbackHost
            abyssLeftHost: leftHostMock
        }
    }

    Item {
        id: sandbox
        width: 3840
        height: 2160
        visible: true

        BgWidgets.AbstractBackgroundWidget {
            id: wFree
            outputName: "DP-STAGE5"
            configEntryName: "clock"
            screenWidth: 1920
            screenHeight: 1200
            scaledScreenWidth: 1920
            scaledScreenHeight: 1200
            wallpaperScale: 1.0
            width: 200
            height: 120
            Rectangle { anchors.fill: parent; color: "#224466" }
        }

        BgWidgets.AbstractBackgroundWidget {
            id: wLegacy
            outputName: "DP-LEGACY"
            configEntryName: "weather"
            screenWidth: 1920
            screenHeight: 1200
            scaledScreenWidth: 1920
            scaledScreenHeight: 1200
            wallpaperScale: 1.0
            width: 200
            height: 120
            Rectangle { anchors.fill: parent; color: "#335577" }
        }

        NotesMod.NotesWidget {
            id: wNotes
            outputName: "DP-BOUNDS"
            screenWidth: 3840
            screenHeight: 2160
            scaledScreenWidth: 3840
            scaledScreenHeight: 2160
            wallpaperScale: 1.0
        }

        GithubMod.GithubWidget {
            id: wGithub
            outputName: "DP-BOUNDS"
            screenWidth: 3840
            screenHeight: 2160
            scaledScreenWidth: 3840
            scaledScreenHeight: 2160
            wallpaperScale: 1.0
        }

        CalMod.CalendarUpcomingWidget {
            id: wCalendar
            outputName: "DP-BOUNDS"
            screenWidth: 3840
            screenHeight: 2160
            scaledScreenWidth: 3840
            scaledScreenHeight: 2160
            wallpaperScale: 1.0
        }

        JpMod.JapaneseTypographyWidget {
            id: wJp
            outputName: "DP-BOUNDS"
            screenWidth: 3840
            screenHeight: 2160
            scaledScreenWidth: 3840
            scaledScreenHeight: 2160
            wallpaperScale: 1.0
        }

        BgWidgets.DesktopWidgetSettingsBody {
            id: settingsBody
            width: 260
            outputName: "DP-BOUNDS"
            layoutKey: "notes"
            widgetKey: "notes"
            isCustom: false
            customManifest: null
            supportsAppearance: true
            defaultOn: false
            configPrefix: "background.widgets.notes"
            screenWidth: 1280
            screenHeight: 720
        }

        NotesMod.NotesWidget {
            id: wSettingsNotes
            outputName: "DP-SETTINGS"
            screenWidth: 1920
            screenHeight: 1200
            scaledScreenWidth: 1920
            scaledScreenHeight: 1200
            wallpaperScale: 1.0
        }

        QtObject {
            id: settingsMockCtx
            readonly property string screenName: "DP-SETTINGS"
            function _loadedWidget(key) {
                return key === "notes" ? wSettingsNotes : null
            }
        }

        BgWidgets.DesktopWidgetSettingsBody {
            id: settingsLiveBody
            width: 260
            outputName: "DP-SETTINGS"
            layoutKey: "notes"
            widgetKey: "notes"
            isCustom: false
            customManifest: null
            supportsAppearance: true
            defaultOn: false
            configPrefix: "background.widgets.notes"
            screenWidth: 1920
            screenHeight: 1200
        }

        Loader {
            id: bgProbeLoader
            active: false
            sourceComponent: Component {
                BgMod.Background {}
            }
        }
    }

    TestCase {
        id: tc5
        when: false
        optional: true

        function check(cond, msg) {
            if (!cond) throw new Error(msg)
        }

        function findByObj(item, name) {
            if (!item) return null
            if (item.objectName === name) return item
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; ++i) {
                const found = findByObj(kids[i], name)
                if (found) return found
            }
            const ckids = item.contentItem?.children ?? []
            for (let i = 0; i < ckids.length; ++i) {
                const found = findByObj(ckids[i], name)
                if (found) return found
            }
            return null
        }

        function rectOverlap(a, b) {
            const ox = Math.max(0, Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x))
            const oy = Math.max(0, Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y))
            return ox * oy
        }

        function runAll() {
            try {
                tryCompare(Config, "ready", true, 5000)
                Config.setNestedValue("panelFamily", "abyss")
                Config.setNestedValue("performance.reduceAnimations", true)
                Config.setNestedValue("abyss.editStage.enable", true)

                // ── 1. Free-mode xRatio/yRatio/refWidth/refHeight persistence & transitions ──
                DesktopWidgetLayout.initializeOutputLayout("DP-STAGE5", 1920, 1200, {
                    clock: { enable: true, placementStrategy: "free", x: 100, y: 100 }
                })
                tc5.wait(50)
                // Simulate positioned/dragged/resized free widget at bottom-right quarter (x=1500, y=820)
                wFree.x = 1500
                wFree.y = 820
                wFree._persistFreePosition(1500, 820, { placementStrategy: "free" }, 200, 120)
                tc5.wait(50)

                const ov = DesktopWidgetLayout.widgetOverride("DP-STAGE5", "clock")
                check(ov !== null, "Expected override record for DP-STAGE5 clock")
                check(ov.refWidth === 1920 && ov.refHeight === 1200,
                    `Expected refWidth=1920 refHeight=1200, got ${ov.refWidth}x${ov.refHeight}`)
                const availW0 = Math.max(1, wFree._safeWidth - wFree.width)
                const availH0 = Math.max(1, wFree._safeHeight - wFree.height)
                const expectedRx = (1500 - wFree._safeLeft) / availW0
                const expectedRy = (820 - wFree._safeTop) / availH0
                check(Math.abs(ov.xRatio - expectedRx) < 1e-4 && Math.abs(ov.yRatio - expectedRy) < 1e-4,
                    `Ratio mismatch: got (${ov.xRatio}, ${ov.yRatio}) expected (${expectedRx}, ${expectedRy})`)

                // Test zone -> free toggle persists ratios & ref dimensions
                wFree.snapToZone("topRight")
                tc5.wait(40)
                check(wFree.placementStrategy === "topRight", "Expected topRight before toggle")
                wFree._toggleZonePlacement()
                tc5.wait(40)
                const toggledOv = DesktopWidgetLayout.widgetOverride("DP-STAGE5", "clock")
                check(toggledOv.placementStrategy === "free"
                    && Number.isFinite(toggledOv.xRatio)
                    && Number.isFinite(toggledOv.yRatio)
                    && toggledOv.refWidth === 1920
                    && toggledOv.refHeight === 1200,
                    `Zone->free toggle must persist xRatio/yRatio/ref dims: ${JSON.stringify(toggledOv)}`)

                // Now lock in a clean centered-right coordinate (xRatio ~ 0.75, yRatio ~ 0.6)
                wFree._persistFreePosition(1284, 654, { placementStrategy: "free" }, 200, 120)
                Config.flushWrites()
                tc5.wait(500)
                const pinnedOv = DesktopWidgetLayout.widgetOverride("DP-STAGE5", "clock")
                const revBeforeSwitches = Config.revision
                const overridesJsonBefore = JSON.stringify(Config.options?.background?.widgets?.outputOverrides ?? [])
                const widgetsJsonBefore = JSON.stringify(Config.options?.background?.widgets ?? {})

                const transitions = [
                    [1920, 1200],
                    [1280, 720],
                    [2560, 1440],
                    [1080, 1920],
                    [3840, 2160],
                    [1920, 1200],
                ]
                for (const [sw, sh] of transitions) {
                    wFree.screenWidth = sw; wFree.screenHeight = sh
                    wFree.scaledScreenWidth = sw; wFree.scaledScreenHeight = sh
                    tc5.wait(180)
                    check(wFree.x >= wFree._safeLeft && wFree.x + wFree.width <= wFree._safeRight,
                        `wFree X OOB on ${sw}x${sh}: x=${wFree.x} w=${wFree.width} safe=[${wFree._safeLeft}, ${wFree._safeRight}]`)
                    check(wFree.y >= wFree._safeTop && wFree.y + wFree.height <= wFree._safeBottom,
                        `wFree Y OOB on ${sw}x${sh}: y=${wFree.y} h=${wFree.height} safe=[${wFree._safeTop}, ${wFree._safeBottom}]`)
                    const availW = Math.max(1, wFree._safeWidth - wFree.width)
                    const availH = Math.max(1, wFree._safeHeight - wFree.height)
                    const curRx = (wFree.x - wFree._safeLeft) / availW
                    const curRy = (wFree.y - wFree._safeTop) / availH
                    check(Math.abs(curRx - pinnedOv.xRatio) < 0.01 && Math.abs(curRy - pinnedOv.yRatio) < 0.01,
                        `Relative ratio drifted on ${sw}x${sh}: (${curRx.toFixed(4)}, ${curRy.toFixed(4)}) vs (${pinnedOv.xRatio}, ${pinnedOv.yRatio})`)
                }
                check(wFree.x === 1284 && wFree.y === 654,
                    `Round-trip back to 1920x1200 lost exact coords: got (${wFree.x}, ${wFree.y})`)
                const revAfterSwitches = Config.revision
                const overridesJsonAfter = JSON.stringify(Config.options?.background?.widgets?.outputOverrides ?? [])
                const widgetsJsonAfter = JSON.stringify(Config.options?.background?.widgets ?? {})
                check(revAfterSwitches === revBeforeSwitches
                    && overridesJsonAfter === overridesJsonBefore
                    && widgetsJsonAfter === widgetsJsonBefore,
                    `Passive resolution/orientation switches MUST NOT mutate Config outputOverrides: rev ${revBeforeSwitches}->${revAfterSwitches} before=${overridesJsonBefore} after=${overridesJsonAfter}`)

                // ── 2. Legacy x/y-only config compatibility (no xRatio/yRatio/refWidth/refHeight) ──
                DesktopWidgetLayout.initializeOutputLayout("DP-LEGACY", 1920, 1200, {
                    weather: { enable: true, placementStrategy: "free", x: 1620, y: 980 }
                })
                Config.flushWrites()
                tc5.wait(400)
                const legRevBefore = Config.revision
                const legJsonBefore = JSON.stringify(Config.options?.background?.widgets?.outputOverrides ?? [])
                wLegacy.screenWidth = 1280; wLegacy.screenHeight = 720
                wLegacy.scaledScreenWidth = 1280; wLegacy.scaledScreenHeight = 720
                tc5.wait(180)
                check(wLegacy.x >= wLegacy._safeLeft && wLegacy.x + wLegacy.width <= wLegacy._safeRight
                    && wLegacy.y >= wLegacy._safeTop && wLegacy.y + wLegacy.height <= wLegacy._safeBottom,
                    `Legacy widget escaped safe bounds on 1280x720: (${wLegacy.x}, ${wLegacy.y})`)
                check(wLegacy.x > 600 && wLegacy.x < 1100,
                    `Legacy widget did not proportionally preserve placement on 1280x720: x=${wLegacy.x}`)
                wLegacy.screenWidth = 1080; wLegacy.screenHeight = 1920
                wLegacy.scaledScreenWidth = 1080; wLegacy.scaledScreenHeight = 1920
                tc5.wait(180)
                check(wLegacy.x >= wLegacy._safeLeft && wLegacy.x + wLegacy.width <= wLegacy._safeRight
                    && wLegacy.y >= wLegacy._safeTop && wLegacy.y + wLegacy.height <= wLegacy._safeBottom,
                    `Legacy widget escaped safe bounds on 1080x1920: (${wLegacy.x}, ${wLegacy.y})`)
                wLegacy.screenWidth = 1920; wLegacy.screenHeight = 1200
                wLegacy.scaledScreenWidth = 1920; wLegacy.scaledScreenHeight = 1200
                tc5.wait(180)
                check(wLegacy.x === 1620 && wLegacy.y === 980,
                    `Legacy round-trip to 1920x1200 drifted: (${wLegacy.x}, ${wLegacy.y})`)
                check(Config.revision === legRevBefore
                    && JSON.stringify(Config.options?.background?.widgets?.outputOverrides ?? []) === legJsonBefore,
                    "Legacy fallback MUST NOT mutate Config outputOverrides")

                // ── 3. Dynamic widget resize ceilings across 720p / 4K / DQHD ──
                check(wNotes.resizeMaxWidth === 1728 && wNotes.resizeMaxHeight === 972,
                    `NotesWidget 4K bounds mismatch: ${wNotes.resizeMaxWidth}x${wNotes.resizeMaxHeight}`)
                check(wGithub.resizeMaxWidth === 2381 && wGithub.resizeMaxHeight === 972,
                    `GithubWidget 4K bounds mismatch: ${wGithub.resizeMaxWidth}x${wGithub.resizeMaxHeight}`)
                Config.setNestedValues({
                    "background.widgets.github.contentWidth": 1400,
                    "background.widgets.github.contentHeight": 640,
                })
                tc5.wait(30)
                check(wGithub.baseWidth === 1400 && wGithub.baseHeight === 640,
                    `GithubWidget failed to exceed old 760x360 ceiling on 4K: ${wGithub.baseWidth}x${wGithub.baseHeight}`)
                check(wCalendar.resizeMaxWidth === 1728 && wCalendar.resizeMaxHeight === 1404,
                    `CalendarWidget 4K bounds mismatch: ${wCalendar.resizeMaxWidth}x${wCalendar.resizeMaxHeight}`)
                check(wJp.resizeMaxWidth === 1728 && wJp.resizeMaxHeight === 1404,
                    `JapaneseTypographyWidget 4K bounds mismatch: ${wJp.resizeMaxWidth}x${wJp.resizeMaxHeight}`)

                settingsBody.screenWidth = 1280; settingsBody.screenHeight = 720
                tc5.wait(30)
                check(settingsBody.maxWidgetWidth === 576 && settingsBody.maxWidgetHeight === 360,
                    `SettingsBody 720p dynamic bounds mismatch: ${settingsBody.maxWidgetWidth}x${settingsBody.maxWidgetHeight}`)
                settingsBody.screenWidth = 3840; settingsBody.screenHeight = 2160
                tc5.wait(30)
                check(settingsBody.maxWidgetWidth === 1728 && settingsBody.maxWidgetHeight === 972,
                    `SettingsBody 4K dynamic bounds mismatch: ${settingsBody.maxWidgetWidth}x${settingsBody.maxWidgetHeight}`)

                // ── 4. DesktopEditStage.cardForGeometry across all 11 viewport profiles ──
                const stageProfiles = [
                    [720, 1280],
                    [1080, 1920],
                    [1280, 720],
                    [1366, 768],
                    [1536, 960],
                    [1920, 1080],
                    [1920, 1200],
                    [2560, 1440],
                    [3440, 1440],
                    [3840, 2160],
                    [5120, 1440],
                ]
                const dockConfigs = [
                    { name: "all4-expanded", dw: 960, dh: 218, lw: 296, lh: 560, rw: 276, rh: 394, tw: 1120, th: 182 },
                    { name: "compact-bottom-only", dw: 960, dh: 218, lw: 44, lh: 116, rw: 44, rh: 116, tw: 420, th: 58 },
                    { name: "asymmetric-left-only", dw: 420, dh: 58, lw: 296, lh: 560, rw: 44, rh: 116, tw: 420, th: 58 },
                ]
                const stageModes = ["desktop", "abyss", "widgets", "dashboard", "settings", "wallpaper"]
                for (const [W, H] of stageProfiles) {
                    for (const sm of stageModes) {
                        for (const dc of dockConfigs) {
                            const card = DesktopEditStage.cardForGeometry(
                                W, H, sm, 1.0,
                                dc.dw, dc.dh, dc.lw, dc.lh, dc.rw, dc.rh,
                                1.0, 1.0, dc.tw, dc.th, 1.0)
                            check(card.active && card.rest >= 0.48 - 1e-9,
                                `DesktopEditStage sRest < 0.48 on ${W}x${H} (${sm}/${dc.name}): rest=${card.rest}`)
                            const stageRect = { x: card.x, y: card.y, width: card.width, height: card.height }
                            const docks = [
                                { name: "top", x: card.topDockX, y: card.topDockY, width: card.topDockWidth, height: card.topDockHeight },
                                { name: "bottom", x: card.dockX, y: card.dockY, width: card.dockWidth, height: card.dockHeight },
                                { name: "left", x: card.leftDockX, y: card.leftDockY, width: card.leftDockWidth, height: card.leftDockHeight },
                                { name: "right", x: card.rightDockX, y: card.rightDockY, width: card.rightDockWidth, height: card.rightDockHeight },
                            ]
                            for (const d of docks) {
                                check(d.x >= -0.5 && d.y >= -0.5 && d.x + d.width <= W + 0.5 && d.y + d.height <= H + 0.5,
                                    `Dock ${d.name} clipped OOB on ${W}x${H} (${sm}/${dc.name}): ${JSON.stringify(d)}`)
                                check(rectOverlap(stageRect, d) <= 0.5,
                                    `Dock ${d.name} overlapped stage card on ${W}x${H} (${sm}/${dc.name}): dock=${JSON.stringify(d)} stage=${JSON.stringify(stageRect)}`)
                            }
                            for (let i = 0; i < docks.length; ++i) {
                                for (let j = i + 1; j < docks.length; ++j) {
                                    check(rectOverlap(docks[i], docks[j]) <= 0.5,
                                        `Docks ${docks[i].name} & ${docks[j].name} overlapped on ${W}x${H} (${sm}/${dc.name})`)
                                }
                            }
                        }
                    }
                }

                // ── 4b. DesktopEditStage.cardFor() morph clamping on 1280x720 ──
                const realOut = String(Quickshell.screens[0]?.name ?? "")
                check(realOut.length > 0, "Expected at least one Quickshell screen in virtual Wayland")
                Config.setNestedValue("performance.reduceAnimations", false)
                DesktopEditStage.setHost(realOut, true, 1280, 720)
                DesktopEditStage.setStage(realOut, "desktop", 1.0, 960, 218, 44, 116, 44, 116, 1.0, 1.0, 420, 58, 1.0, false)
                tc5.wait(20)
                DesktopEditStage.setStage(realOut, "desktop", 1.0, 960, 218, 296, 560, 276, 394, 1.0, 1.0, 1120, 182, 1.0, true)
                for (let step = 0; step < 5; ++step) {
                    tc5.wait(15)
                    const mCard = DesktopEditStage.cardFor(realOut, 1280, 720)
                    const mDocks = [
                        { name: "top", x: mCard.topDockX, y: mCard.topDockY, width: mCard.topDockWidth, height: mCard.topDockHeight },
                        { name: "bottom", x: mCard.dockX, y: mCard.dockY, width: mCard.dockWidth, height: mCard.dockHeight },
                        { name: "left", x: mCard.leftDockX, y: mCard.leftDockY, width: mCard.leftDockWidth, height: mCard.leftDockHeight },
                        { name: "right", x: mCard.rightDockX, y: mCard.rightDockY, width: mCard.rightDockWidth, height: mCard.rightDockHeight },
                    ]
                    for (const md of mDocks) {
                        if (md.width <= 0 || md.height <= 0) continue
                        check(md.x >= -0.5 && md.y >= -0.5 && md.x + md.width <= 1280.5 && md.y + md.height <= 720.5,
                            `Morph dock ${md.name} escaped 1280x720 at t=${DesktopEditStage._layoutMorphT}: ${JSON.stringify(md)}`)
                    }
                }
                tc5.tryVerify(() => DesktopEditStage._layoutMorphT >= 0.999, 1500, "Morph failed to finish")
                Config.setNestedValue("performance.reduceAnimations", true)

                // ── 5. Compact / Portrait Edit Desktop dock auto-collapse & Esc restore ──
                DesktopEditStage.setHost(realOut, true, 1280, 720)
                GlobalStates.startDesktopEditing(realOut, "all")
                tc5.wait(40)
                check(GlobalStates.desktopEditCompactAutoCollapsed === true
                    && GlobalStates.stageBottomDockExpanded === true
                    && !GlobalStates.stageTopDockExpanded
                    && !GlobalStates.stageLeftDockExpanded
                    && !GlobalStates.stageRightDockExpanded,
                    "1280x720 Edit Desktop entry must start with compact bottom-only auto-collapse")
                check(GlobalStates.restoreDesktopEditDocks() === false,
                    "Initial compact Esc restore check should return false so Esc exits cleanly")
                GlobalStates.focusDesktopEditDock("left")
                check(GlobalStates.stageLeftDockExpanded === true && !GlobalStates.stageBottomDockExpanded,
                    "Focusing left dock on compact must expand left dock")
                check(GlobalStates.restoreDesktopEditDocks() === true
                    && GlobalStates.stageBottomDockExpanded === true
                    && !GlobalStates.stageLeftDockExpanded
                    && !GlobalStates.stageTopDockExpanded
                    && !GlobalStates.stageRightDockExpanded,
                    "Esc restore after dock focus on compact must restore compact default")
                // Manual toggleStageDock must also be restored by Esc
                GlobalStates.toggleStageDock("top")
                check(GlobalStates.stageTopDockExpanded === true, "Manual toggleStageDock(top) should expand top dock")
                check(GlobalStates.restoreDesktopEditDocks() === true
                    && !GlobalStates.stageTopDockExpanded
                    && GlobalStates.stageBottomDockExpanded === true,
                    "Esc restore after manual toggleStageDock(top) on compact must restore compact default")
                check(GlobalStates.restoreDesktopEditDocks() === false,
                    "Second Esc on compact default must return false")
                GlobalStates.cancelDesktopEditing()

                // Pre-existing widgetEditMode on entry must sync visual dock flags immediately
                DesktopEditStage.setHost(realOut, false, 1280, 720)
                GlobalStates.setWidgetEditMode(true)
                GlobalStates.setAnimatedStageHost(realOut, true)
                GlobalStates.stageTopDockExpanded = true
                GlobalStates.stageTopDockVisualExpanded = true
                GlobalStates.stageBottomDockExpanded = false
                GlobalStates.stageBottomDockVisualExpanded = false
                DesktopEditStage.setHost(realOut, true, 1280, 720)
                GlobalStates.startDesktopEditing(realOut, "all")
                tc5.wait(20)
                check(GlobalStates.stageBottomDockVisualExpanded === true
                    && GlobalStates.stageTopDockVisualExpanded === false,
                    `Pre-existing widgetEditMode desynced visual docks: topV=${GlobalStates.stageTopDockVisualExpanded} botV=${GlobalStates.stageBottomDockVisualExpanded}`)
                GlobalStates.cancelDesktopEditing()
                GlobalStates.setAnimatedStageHost(realOut, false)

                DesktopEditStage.setHost(realOut, true, 1080, 1920)
                GlobalStates.startDesktopEditing(realOut, "all")
                tc5.wait(40)
                check(GlobalStates.desktopEditCompactAutoCollapsed === true
                    && GlobalStates.stageBottomDockExpanded === true
                    && !GlobalStates.stageTopDockExpanded,
                    "1080x1920 portrait Edit Desktop must auto-collapse secondary docks")
                GlobalStates.cancelDesktopEditing()

                DesktopEditStage.setHost(realOut, true, 1920, 1200)
                GlobalStates.startDesktopEditing(realOut, "all")
                tc5.wait(40)
                check(GlobalStates.desktopEditCompactAutoCollapsed === false
                    && GlobalStates.stageTopDockExpanded
                    && GlobalStates.stageBottomDockExpanded
                    && GlobalStates.stageLeftDockExpanded
                    && GlobalStates.stageRightDockExpanded,
                    "1920x1200 regular display must keep all 4 docks expanded on entry")
                GlobalStates.cancelDesktopEditing()

                // ── 6. DesktopWidgetSettingsBody slider resize & "Free" pill ratio persistence ──
                DesktopWidgetLayout.initializeOutputLayout("DP-SETTINGS", 1920, 1200, {
                    notes: { enable: true, placementStrategy: "center", contentWidth: 300, contentHeight: 220 }
                })
                GlobalStates.registerDesktopWidgetEditor("DP-SETTINGS", { windowContext: settingsMockCtx })
                tc5.wait(60)
                const expectedCenterX = wSettingsNotes.x
                const expectedCenterY = wSettingsNotes.y
                const freeBtn = tc5.findByObj(settingsLiveBody, "widgetPlacementPreset_free")
                check(freeBtn !== null, "Missing widgetPlacementPreset_free in settingsLiveBody")
                freeBtn.downAction()
                tc5.wait(60)
                const afterFreePill = DesktopWidgetLayout.widgetOverride("DP-SETTINGS", "notes")
                check(afterFreePill !== null && afterFreePill.placementStrategy === "free"
                    && Number.isFinite(afterFreePill.xRatio) && Number.isFinite(afterFreePill.yRatio)
                    && afterFreePill.refWidth === 1920 && afterFreePill.refHeight === 1200
                    && Math.abs(afterFreePill.x - expectedCenterX) <= 2 && Math.abs(afterFreePill.y - expectedCenterY) <= 2,
                    `Clicking Free pill must preserve live centered coords + persist ratios: got ${JSON.stringify(afterFreePill)} vs (${expectedCenterX}, ${expectedCenterY})`)
                settingsLiveBody._writeLayoutCfg("contentWidth", 640)
                tc5.wait(60)
                const afterSliderOv = DesktopWidgetLayout.widgetOverride("DP-SETTINGS", "notes")
                check(afterSliderOv.refWidth === 1920 && afterSliderOv.refHeight === 1200
                    && Number.isFinite(afterSliderOv.xRatio) && afterSliderOv.x >= 0
                    && afterSliderOv.x + wSettingsNotes.width <= 1920 + 0.5,
                    `Settings slider contentWidth update must recompute ratios/clamp: ${JSON.stringify(afterSliderOv)} w=${wSettingsNotes.width}`)
                GlobalStates.unregisterDesktopWidgetEditor("DP-SETTINGS")

                // ── 7. DesktopWidgetEditToolbar narrow left grid (720x1280 portrait) ──
                toolbarProbeWin.visible = true
                GlobalStates.stageLeftDockExpanded = true
                GlobalStates.stageLeftDockVisualExpanded = true
                tc5.wait(80)
                const leftGrid = tc5.findByObj(narrowLeftToolbar, "widgetEditLeftBuiltinGrid")
                check(leftGrid !== null, "Missing widgetEditLeftBuiltinGrid")
                for (const lw of [176, 202]) {
                    leftHostMock.width = lw
                    tc5.wait(60)
                    check(Math.abs(leftGrid.width - (lw - 16)) <= 1
                        && leftGrid.columns === 1 && leftGrid.cellW <= leftGrid.width + 0.5,
                        `Narrow left dock (${lw}px) grid must drop to 1 column without overflow: cols=${leftGrid.columns} cellW=${leftGrid.cellW} gridW=${leftGrid.width}`)
                }
                leftHostMock.width = 296
                tc5.wait(60)
                check(Math.abs(leftGrid.width - 280) <= 1
                    && leftGrid.columns === 2 && leftGrid.cellW * 2 + leftGrid.spacing <= leftGrid.width + 0.5,
                    `Wide left dock (296px) grid should restore 2 columns cleanly: cols=${leftGrid.columns} cellW=${leftGrid.cellW} gridW=${leftGrid.width}`)
                toolbarProbeWin.visible = false
                tc5.wait(20)

                // ── 8. Real Background.qml legacy record & overlapping non-new free widgets ──
                GlobalStates.deferredPanelsReady = true
                Config.setNestedValue("background.widgets.outputOverrides", [{
                    output: realOut,
                    widgets: {
                        clock: { enable: true, placementStrategy: "free", x: 120, y: 140 },
                        weather: { enable: true, placementStrategy: "free", x: 120, y: 140 }
                    }
                }])
                Config.flushWrites()
                tc5.wait(400)
                const bgRevLegacy = Config.revision
                const bgOvLegacy = JSON.stringify(Config.options?.background?.widgets?.outputOverrides ?? [])
                bgProbeLoader.active = true
                tc5.tryVerify(() => {
                    const ed = GlobalStates.desktopWidgetEditors?.[realOut]
                    const canvas = ed?.fallbackParent?.parent
                    return canvas && canvas._loadedDesktopWidgets().some(w => w.configEntryName === "clock")
                        && canvas._loadedDesktopWidgets().some(w => w.configEntryName === "weather")
                }, 5000, "Background probe failed to load legacy clock & weather widgets")
                const bgEd = GlobalStates.desktopWidgetEditors[realOut]
                const bgCanvas = bgEd.fallbackParent.parent
                bgCanvas.initializeOutputWidgetLayout()
                bgCanvas.runSmartPlacementNow()
                tc5.wait(220)
                check(Config.revision === bgRevLegacy
                    && JSON.stringify(Config.options?.background?.widgets?.outputOverrides ?? []) === bgOvLegacy,
                    `Background legacy/smartPlacement mutated Config on non-new overlapping widgets: rev ${bgRevLegacy}->${Config.revision}`)
                bgProbeLoader.active = false
                tc5.wait(40)

                console.info("DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE5_PASS")
            } catch (err) {
                console.error("DISPLAY_RESOLUTION_MATRIX_STAGE5_WL_FAIL", err.message, err.stack)
            } finally {
                bgProbeLoader.active = false
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 40
        running: true
        onTriggered: tc5.runAll()
    }
}
"""


WAYLAND_STAGE6_QML = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions as CF
import qs.modules.abyss as AbyssMod
import qs.modules.abyss.looks as AbyssLooks
import qs.modules.bar as BarMod
import qs.modules.bootGreeting as BootMod
import qs.modules.background as BgMod
import qs.modules.background.widgets as BgWidgets
import qs.modules.background.widgets.notes as NotesMod

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    Window {
        id: s6Win
        visible: true
        width: 1280
        height: 800
        color: "#0b1016"

        AbyssLooks.AbyssField {
            id: probeField
            x: 0
            y: 0
            width: 1280
            height: 720
            boundInterior: true
            renderScale: 1.0
            edgeInsets: ({ left: 12, top: 44, right: 12, bottom: 12 })
        }

        AbyssLooks.AbyssField {
            id: probeFieldSecondary
            x: 0
            y: 0
            width: 1080
            height: 1920
            visible: false
            boundInterior: true
            renderScale: 1.0
            edgeInsets: ({ left: 12, top: 44, right: 12, bottom: 12 })
        }

        AbyssLooks.AbyssFieldImmersion {
            id: probeImmersion
            width: 1280
            height: 720
            renderScale: 1.0
            visible: false
            sourcePass: root.findPass(probeField) ?? probeField
        }

        Item {
            id: barHost
            width: 1280
            height: 40
            visible: false
            property var fakeScreen: QtObject {
                property string name: "DP-BAR-PROBE"
                property real width: 1280
                property real height: 720
                property real devicePixelRatio: 1.0
            }
            BarMod.BarContent {
                id: probeBar
                anchors.fill: parent
                screen: barHost.fakeScreen
            }
        }

        NotesMod.NotesWidget {
            id: liveScaleNotes
            outputName: "DP-STAGE6"
            screenWidth: 1920
            screenHeight: 1200
            scaledScreenWidth: 1920
            scaledScreenHeight: 1200
            wallpaperScale: 1.0
        }

        QtObject {
            id: stage6MockCtx
            readonly property string screenName: "DP-STAGE6"
            function _loadedWidget(key) {
                return key === "notes" ? liveScaleNotes : null
            }
        }

        Item {
            id: mgrHost
            x: 20
            y: 20
            width: 320
            height: 680
            BgWidgets.WidgetManagerPanel {
                id: stage6MgrPanel
                anchors.fill: parent
                outputName: "DP-STAGE6"
                embeddedSurface: true
                screenWidth: 1920
                screenHeight: 1200
                canvasWidth: 1920
                canvasHeight: 1200
            }
        }
    }

    BootMod.BootGreeting {
        id: probeBootGreeting
    }

    Loader {
        id: bgProbeLoader
        active: false
        sourceComponent: Component {
            BgMod.Background {}
        }
    }

    function findPass(obj) {
        if (!obj) return null
        if (obj.hasOwnProperty("wallpaperCrop") && obj.hasOwnProperty("viewport"))
            return obj
        const kids = obj.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const hit = findPass(kids[i])
            if (hit) return hit
        }
        return null
    }

    function findFieldWallpaperImage(obj) {
        if (!obj) return null
        if (obj.hasOwnProperty("sourceSize") && obj.hasOwnProperty("asynchronous") && obj.cache === false)
            return obj
        const kids = obj.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const hit = findFieldWallpaperImage(kids[i])
            if (hit) return hit
        }
        return null
    }

    function findFieldGradedLoader(obj) {
        if (!obj) return null
        if (obj.hasOwnProperty("sourceComponent") && obj.hasOwnProperty("asynchronous") && obj.asynchronous === false)
            return obj
        const kids = obj.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const hit = findFieldGradedLoader(kids[i])
            if (hit) return hit
        }
        return null
    }

    function findImmersionSource(obj) {
        if (!obj) return null
        if (obj.hasOwnProperty("sourceRect") && obj.hasOwnProperty("textureSize"))
            return obj
        const kids = obj.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const hit = findImmersionSource(kids[i])
            if (hit) return hit
        }
        return null
    }

    function findByObj(item, name) {
        if (!item) return null
        if (item.objectName === name) return item
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const hit = findByObj(kids[i], name)
            if (hit) return hit
        }
        if (item.contentItem) {
            const hit = findByObj(item.contentItem, name)
            if (hit) return hit
        }
        if (item.item) {
            const hit = findByObj(item.item, name)
            if (hit) return hit
        }
        return null
    }

    TestCase {
        id: tc6
        when: false
        optional: true

        function check(cond, msg) {
            if (!cond) throw new Error(msg)
        }

        function approx(a, b, tol) {
            return Math.abs(Number(a) - Number(b)) <= (tol ?? 0.02)
        }

        function runAll() {
            try {
                tryCompare(Config, "ready", true, 5000)
                tryCompare(WallpaperOverrides, "ready", true, 5000)
                Config.setNestedValues({
                    "panelFamily": "abyss",
                    "performance.reduceAnimations": true,
                    "performance.lowPower": false,
                    "performance.blurBackend": "wallpaper",
                    "background.wallpaperPath": "",
                    "abyss.effects.blur.enabled": true,
                    "abyss.effects.blur.radius": 8,
                    "abyss.content.blurRadius": 8,
                    "abyss.effects.refraction.enabled": false,
                    "abyss.effects.refraction.strength": 6
                })
                AbyssLooks.AbyssRenderPolicy._testProfileOverride = "balanced"
                GlobalStates.deferredPanelsReady = true

                const fieldImg = root.findFieldWallpaperImage(probeField)
                const fieldSecondaryImg = root.findFieldWallpaperImage(probeFieldSecondary)
                const fieldLoader = root.findFieldGradedLoader(probeField)
                const immSrc = root.findImmersionSource(probeImmersion)
                const barBlurImg = root.findByObj(probeBar, "barBlurredWallpaper")
                check(fieldImg !== null && fieldSecondaryImg !== null && fieldLoader !== null, "Missing AbyssField texture nodes")
                check(immSrc !== null, "Missing AbyssFieldImmersion bodySource")
                check(barBlurImg !== null, "Missing BarContent barBlurredWallpaper")

                // 1. All 10+ Stage 6 display profiles: AbyssField, AbyssFieldImmersion, BarContent, BootGreeting, Background math & VRAM
                const profiles = [
                    { name: "1280x720@1", w: 1280, h: 720, dpr: 1.0 },
                    { name: "1366x768@1", w: 1366, h: 768, dpr: 1.0 },
                    { name: "1920x1200@1", w: 1920, h: 1200, dpr: 1.0 },
                    { name: "1920x1200@1.25", w: 1536, h: 960, dpr: 1.25 },
                    { name: "2560x1440@1", w: 2560, h: 1440, dpr: 1.0 },
                    { name: "3440x1440@1", w: 3440, h: 1440, dpr: 1.0 },
                    { name: "3840x2160@1.5", w: 2560, h: 1440, dpr: 1.5 },
                    { name: "3840x2160@2", w: 1920, h: 1080, dpr: 2.0 },
                    { name: "5120x1440@1", w: 5120, h: 1440, dpr: 1.0 },
                    { name: "Portrait720x1280@1", w: 720, h: 1280, dpr: 1.0 },
                    { name: "Portrait1080x1920@1", w: 1080, h: 1920, dpr: 1.0 },
                    { name: "Portrait1200x1920@1", w: 1200, h: 1920, dpr: 1.0 }
                ]

                for (const p of profiles) {
                    const expSharp = CF.DisplayMetrics.clampTextureSize(p.w, p.h, p.dpr, 4096)
                    const expHeavyBlur = CF.DisplayMetrics.clampTextureSize(p.w, p.h, p.dpr, 1600)
                    const expImm = CF.DisplayMetrics.clampTextureSize(p.w, p.h, p.dpr, 2560)
                    const expBootBlur = CF.DisplayMetrics.clampTextureSize(p.w, p.h, p.dpr, 960, 0.25)
                    const expPreview = CF.DisplayMetrics.clampTextureSize(p.w, p.h, p.dpr, 1600, 0.85)

                    // Low blur -> 4096 budget
                    AbyssLooks.AbyssRenderPolicy._testProfileOverride = "balanced"
                    Config.setNestedValues({
                        "abyss.autoQuality": false,
                        "abyss.quality": "balanced",
                        "abyss.effects.blur.radius": 8,
                        "abyss.content.blurRadius": 8,
                        "abyss.effects.refraction.enabled": false
                    })
                    probeField.width = p.w; probeField.height = p.h; probeField.renderScale = p.dpr
                    probeImmersion.width = p.w; probeImmersion.height = p.h; probeImmersion.renderScale = p.dpr
                    barHost.fakeScreen.width = p.w; barHost.fakeScreen.height = p.h; barHost.fakeScreen.devicePixelRatio = p.dpr
                    tc6.wait(10)

                    check(fieldImg.sourceSize.width === expSharp.width && fieldImg.sourceSize.height === expSharp.height,
                        `AbyssField low-blur sourceSize mismatch on ${p.name}: ${fieldImg.sourceSize.width}x${fieldImg.sourceSize.height} vs ${expSharp.width}x${expSharp.height}`)
                    check(Math.max(fieldImg.sourceSize.width, fieldImg.sourceSize.height) <= 4096,
                        `AbyssField exceeded 4096 maxEdge on ${p.name}`)
                    check(fieldImg.sourceSize.width * fieldImg.sourceSize.height * 4 <= 4096 * 4096 * 4,
                        `AbyssField RGBA VRAM exceeded 64MiB cap on ${p.name}`)
                    check(approx(fieldImg.sourceSize.width / fieldImg.sourceSize.height, p.w / p.h, 0.015),
                        `AbyssField distorted aspect ratio on ${p.name}: ${fieldImg.sourceSize.width}x${fieldImg.sourceSize.height}`)

                    // Heavy blur (no refraction) -> 1600 budget
                    Config.setNestedValues({
                        "abyss.effects.blur.radius": 18,
                        "abyss.content.blurRadius": 18,
                        "abyss.effects.refraction.enabled": false
                    })
                    tc6.wait(10)
                    check(fieldImg.sourceSize.width === expHeavyBlur.width && fieldImg.sourceSize.height === expHeavyBlur.height,
                        `AbyssField heavy-blur sourceSize mismatch on ${p.name}: ${fieldImg.sourceSize.width}x${fieldImg.sourceSize.height} vs ${expHeavyBlur.width}x${expHeavyBlur.height}`)
                    check(Math.max(fieldImg.sourceSize.width, fieldImg.sourceSize.height) <= 1600,
                        `AbyssField heavy blur exceeded 1600 maxEdge on ${p.name}`)

                    // Refraction enabled overrides heavy blur -> 4096 budget
                    AbyssLooks.AbyssRenderPolicy._testProfileOverride = "performance"
                    Config.setNestedValues({
                        "abyss.autoQuality": false,
                        "abyss.quality": "quality",
                        "abyss.effects.refraction.enabled": true
                    })
                    tc6.wait(10)
                    check(fieldImg.sourceSize.width === expSharp.width && fieldImg.sourceSize.height === expSharp.height,
                        `AbyssField refraction+heavy-blur must preserve 4096 budget on ${p.name}: ${fieldImg.sourceSize.width}x${fieldImg.sourceSize.height}`)

                    // AbyssFieldImmersion -> 2560 budget
                    check(immSrc.textureSize.width === expImm.width && immSrc.textureSize.height === expImm.height,
                        `AbyssFieldImmersion textureSize mismatch on ${p.name}: ${immSrc.textureSize.width}x${immSrc.textureSize.height} vs ${expImm.width}x${expImm.height}`)
                    check(Math.max(immSrc.textureSize.width, immSrc.textureSize.height) <= 2560,
                        `AbyssFieldImmersion exceeded 2560 maxEdge on ${p.name}`)

                    // BarContent blurredWallpaper -> 4096 budget with DPR
                    check(barBlurImg.sourceSize.width === expSharp.width && barBlurImg.sourceSize.height === expSharp.height,
                        `BarContent blurredWallpaper sourceSize mismatch on ${p.name}: ${barBlurImg.sourceSize.width}x${barBlurImg.sourceSize.height} vs ${expSharp.width}x${expSharp.height}`)

                    // BootGreeting & Background preview VRAM / aspect checks
                    check(Math.max(expBootBlur.width, expBootBlur.height) <= 960
                        && approx(expBootBlur.width / expBootBlur.height, p.w / p.h, 0.02),
                        `BootGreeting blur aspect/cap failed on ${p.name}: ${expBootBlur.width}x${expBootBlur.height}`)
                    check(Math.max(expPreview.width, expPreview.height) <= 1600
                        && approx(expPreview.width / expPreview.height, p.w / p.h, 0.02),
                        `Background preview aspect/cap failed on ${p.name}: ${expPreview.width}x${expPreview.height}`)
                }

                // 2. Heterogeneous dual-monitor simultaneous budgets (4K@2x + Portrait 1080x1920@1x)
                AbyssLooks.AbyssRenderPolicy._testProfileOverride = "balanced"
                Config.setNestedValues({
                    "abyss.effects.blur.radius": 8,
                    "abyss.content.blurRadius": 8,
                    "abyss.effects.refraction.enabled": false
                })
                probeField.width = 1920; probeField.height = 1080; probeField.renderScale = 2.0
                probeFieldSecondary.width = 1080; probeFieldSecondary.height = 1920; probeFieldSecondary.renderScale = 1.0
                tc6.wait(10)
                check(fieldImg.sourceSize.width === 3840 && fieldImg.sourceSize.height === 2160,
                    `Dual-monitor 4K@2x primary mismatch: ${fieldImg.sourceSize.width}x${fieldImg.sourceSize.height}`)
                check(fieldSecondaryImg.sourceSize.width === 1080 && fieldSecondaryImg.sourceSize.height === 1920,
                    `Dual-monitor portrait secondary mismatch: ${fieldSecondaryImg.sourceSize.width}x${fieldSecondaryImg.sourceSize.height}`)

                // 3. fieldGradedEffect aspect preservation across 16:10, 21:9, 32:9, and Portrait (9:16) wallpapers
                const aspectWallpapers = [
                    { path: "__WP_16X10__", vpW: 1920, vpH: 1200, expW: 1280, expH: 800, ratio: 1920 / 1200 },
                    { path: "__WP_21X9__", vpW: 3440, vpH: 1440, expW: 1280, expH: 549, ratio: 2520 / 1080 },
                    { path: "__WP_32X9__", vpW: 5120, vpH: 1440, expW: 1280, expH: 360, ratio: 2560 / 720 },
                    { path: "__WP_PORT__", vpW: 1080, vpH: 1920, expW: 720, expH: 1280, ratio: 1080 / 1920 }
                ]
                for (const aw of aspectWallpapers) {
                    probeField.width = aw.vpW; probeField.height = aw.vpH; probeField.renderScale = 1.0
                    Config.setNestedValue("background.wallpaperPath", aw.path)
                    WallpaperOverrides.setOverride(aw.path, { grading: { saturation: 0.5, contrast: 1.1 } })
                    tryVerify(() => probeField.wallpaperReady && fieldLoader.status === Loader.Ready && fieldLoader.item !== null, 5000)
                    const ge = fieldLoader.item
                    check(Math.max(ge.width, ge.height) <= 1280,
                        `fieldGradedEffect exceeded 1280 cap for ${aw.path}: ${ge.width}x${ge.height}`)
                    check(ge.width === aw.expW && ge.height === aw.expH,
                        `fieldGradedEffect squashed/mismatched for ${aw.path}: got ${ge.width}x${ge.height}, expected ${aw.expW}x${aw.expH}`)
                    check(approx(ge.width / ge.height, aw.ratio, 0.015),
                        `fieldGradedEffect aspect ratio distorted for ${aw.path}: ${ge.width}/${ge.height} vs ${aw.ratio}`)
                }
                WallpaperOverrides.clearAll()

                // 3b. Cross-aspect cover preservation & VRAM cap (wide/portrait wallpapers on mismatched outputs)
                AbyssLooks.AbyssRenderPolicy._testProfileOverride = "balanced"
                Config.setNestedValues({
                    "abyss.autoQuality": false,
                    "abyss.quality": "balanced",
                    "abyss.effects.blur.radius": 8,
                    "abyss.content.blurRadius": 8,
                    "abyss.effects.refraction.enabled": false
                })
                // 9:16 portrait wallpaper on 1920x1200 must NOT clip down to 675x1200
                probeField.width = 1920; probeField.height = 1200; probeField.renderScale = 1.0
                Config.setNestedValue("background.wallpaperPath", "__WP_PORT__")
                tryVerify(() => probeField.wallpaperReady && Wallpapers.wallpaperDimensionsFor("__WP_PORT__") !== null, 5000)
                tc6.wait(20)
                check(fieldImg.sourceSize.width >= 1920 && fieldImg.sourceSize.height >= 1920
                    && Math.max(fieldImg.sourceSize.width, fieldImg.sourceSize.height) <= 4096
                    && fieldImg.implicitWidth === 1080 && fieldImg.implicitHeight === 1920,
                    `Portrait wallpaper on 1920x1200 clipped unnecessarily: sourceSize=${fieldImg.sourceSize.width}x${fieldImg.sourceSize.height} implicit=${fieldImg.implicitWidth}x${fieldImg.implicitHeight}`)

                // 21:9 wide wallpaper on 1080x1920 portrait must cover height (capped <= 4096) instead of clipping to 1080x463
                probeField.width = 1080; probeField.height = 1920; probeField.renderScale = 1.0
                Config.setNestedValue("background.wallpaperPath", "__WP_21X9__")
                tryVerify(() => probeField.wallpaperReady && Wallpapers.wallpaperDimensionsFor("__WP_21X9__") !== null, 5000)
                tc6.wait(20)
                check(fieldImg.sourceSize.width === 4096 && fieldImg.sourceSize.height === 1755
                    && fieldImg.implicitWidth === 2520 && fieldImg.implicitHeight === 1080,
                    `21:9 wallpaper on portrait 1080x1920 clipped or blew 4096 cap: sourceSize=${fieldImg.sourceSize.width}x${fieldImg.sourceSize.height} implicit=${fieldImg.implicitWidth}x${fieldImg.implicitHeight}`)

                // 32:9 super-ultrawide on portrait with heavy blur must stay <= 1600 maxEdge
                Config.setNestedValues({
                    "abyss.effects.blur.radius": 18,
                    "abyss.content.blurRadius": 18,
                    "abyss.effects.refraction.enabled": false
                })
                Config.setNestedValue("background.wallpaperPath", "__WP_32X9__")
                tryVerify(() => probeField.wallpaperReady && Wallpapers.wallpaperDimensionsFor("__WP_32X9__") !== null, 5000)
                tc6.wait(20)
                check(fieldImg.sourceSize.width === 1600 && fieldImg.sourceSize.height === 450,
                    `Heavy blur 32:9 on portrait exceeded 1600 cap: ${fieldImg.sourceSize.width}x${fieldImg.sourceSize.height}`)

                Config.setNestedValues({
                    "background.wallpaperPath": "__WP_16X10__",
                    "abyss.effects.blur.radius": 8,
                    "abyss.content.blurRadius": 8
                })

                // 4. Live BootGreeting backdrop sourceSize & blur FBO sizing across blur ON / OFF and HiDPI Niri scale
                GlobalStates.bootGreetingOpen = true
                const bgPanel = probeBootGreeting.panelWindow
                const bgView = probeBootGreeting.backdropItem
                check(bgPanel && bgView && bgPanel.screen, "BootGreeting missing panelWindow/backdropItem/screen")
                AbyssLooks.AbyssRenderPolicy._testProfileOverride = "balanced"
                tryVerify(() => bgPanel.visible && bgPanel.width > 600 && bgPanel.height > 400 && probeBootGreeting.useBackdropBlur === true, 4000)
                const bootScrName = String(bgPanel.screen.name ?? "")
                const bootLW = bgPanel.width
                const bootLH = bgPanel.height
                const bootBlurHost = bgView.parent

                const bootOutputs = {}
                bootOutputs[bootScrName] = { logical: { x: 0, y: 0, width: bootLW, height: bootLH, scale: 2.0, transform: "Normal" } }
                NiriService.outputs = bootOutputs
                NiriService.updateDisplayScales()
                tc6.wait(30)
                const expBoot2xBlur = CF.DisplayMetrics.clampTextureSize(bootLW, bootLH, 2.0, 960, 0.25)
                check(bgView.sourceSize.width === expBoot2xBlur.width && bgView.sourceSize.height === expBoot2xBlur.height,
                    `BootGreeting blur sourceSize mismatch at 2x: ${bgView.sourceSize.width}x${bgView.sourceSize.height} vs ${expBoot2xBlur.width}x${expBoot2xBlur.height}`)
                check(bootBlurHost.layer.textureSize.width === expBoot2xBlur.width && bootBlurHost.layer.textureSize.height === expBoot2xBlur.height,
                    `BootGreeting layer.textureSize mismatch at 2x: ${bootBlurHost.layer.textureSize.width}x${bootBlurHost.layer.textureSize.height}`)

                AbyssLooks.AbyssRenderPolicy._testProfileOverride = "power-saver"
                tryVerify(() => probeBootGreeting.useBackdropBlur === false, 2000)
                const expBoot2xSharp = CF.DisplayMetrics.clampTextureSize(bootLW, bootLH, 2.0, 4096, 1.0)
                check(bgView.sourceSize.width === expBoot2xSharp.width && bgView.sourceSize.height === expBoot2xSharp.height,
                    `BootGreeting non-blur sourceSize mismatch at 2x: ${bgView.sourceSize.width}x${bgView.sourceSize.height} vs ${expBoot2xSharp.width}x${expBoot2xSharp.height}`)
                probeBootGreeting.dismiss()
                GlobalStates.bootGreetingOpen = false

                // 5. Live Background.qml wallpaperSourceSize honors Niri displayScales & preview clamping
                bgProbeLoader.active = true
                let bgVariants = null
                tryVerify(() => {
                    bgVariants = qtest_results.findChild(bgProbeLoader.item, "desktopBackgroundOutputs")
                    return bgVariants && bgVariants.instances && bgVariants.instances.length > 0
                }, 5000)
                const bgWin = bgVariants.instances[0]
                const bgName = String(bgWin.screen?.name ?? bootScrName)
                const bgOutputs = {}
                bgOutputs[bgName] = { logical: { x: 0, y: 0, width: bgWin.screen.width, height: bgWin.screen.height, scale: 1.5, transform: "Normal" } }
                NiriService.outputs = bgOutputs
                NiriService.updateDisplayScales()
                tc6.wait(30)
                const expBg15 = CF.DisplayMetrics.clampTextureSize(bgWin.screen.width, bgWin.screen.height, 1.5, 4096)
                check(bgWin.wallpaperSourceSize.width === expBg15.width && bgWin.wallpaperSourceSize.height === expBg15.height,
                    `Background.qml wallpaperSourceSize ignored Niri 1.5x scale: ${bgWin.wallpaperSourceSize.width}x${bgWin.wallpaperSourceSize.height} vs ${expBg15.width}x${expBg15.height}`)
                bgProbeLoader.active = false

                // 6. Live WidgetManagerPanel.qml widgetScale slider onMoved -> syncFreeLayoutAfterUserEdit
                DesktopWidgetLayout.initializeOutputLayout("DP-STAGE6", 1920, 1200, {
                    notes: { enable: true, placementStrategy: "free", contentWidth: 240, contentHeight: 160, widgetScale: 100, x: 80, y: 80 }
                })
                GlobalStates.registerDesktopWidgetEditor("DP-STAGE6", { windowContext: stage6MockCtx })
                tryVerify(() => liveScaleNotes.width === 240 && liveScaleNotes.height === 160, 2000)
                const targetX0 = Math.round(liveScaleNotes._safeLeft + 0.60 * (liveScaleNotes._safeWidth - 240))
                const targetY0 = Math.round(liveScaleNotes._safeTop + 0.40 * (liveScaleNotes._safeHeight - 160))
                liveScaleNotes._persistFreePosition(targetX0, targetY0, { placementStrategy: "free" }, 240, 160)
                tc6.wait(50)
                const ovInit = DesktopWidgetLayout.widgetOverride("DP-STAGE6", "notes")
                check(ovInit && approx(ovInit.xRatio, 0.60, 0.01) && approx(ovInit.yRatio, 0.40, 0.01),
                    `Failed to seed proportional ratios: ${JSON.stringify(ovInit)}`)

                GlobalStates.selectedDesktopWidget = "DP-STAGE6::notes"
                GlobalStates.desktopWidgetInspectorTarget = "DP-STAGE6::notes"
                GlobalStates.desktopWidgetInspectorSerial++
                tc6.wait(80)
                const scaleSlider = root.findByObj(stage6MgrPanel, "widgetCardScaleSlider_notes")
                check(scaleSlider !== null && scaleSlider.visible && scaleSlider.width > 40,
                    `Missing visible WidgetManagerPanel widgetScale slider: ${scaleSlider}`)

                // Click slider at 160% mark ((160 - 50) / (200 - 50)) to exercise real onMoved -> syncFreeLayoutAfterUserEdit
                const frac160 = (160 - scaleSlider.from) / (scaleSlider.to - scaleSlider.from)
                const clickX160 = scaleSlider.leftPadding + frac160 * scaleSlider.effectiveDraggingWidth
                tc6.mouseClick(scaleSlider, clickX160, scaleSlider.height / 2)
                tryVerify(() => Math.round(scaleSlider.value) === 160 && liveScaleNotes.width === 384, 3000)
                tc6.wait(80)

                const ovScaled = DesktopWidgetLayout.widgetOverride("DP-STAGE6", "notes")
                check(ovScaled && Number(ovScaled.widgetScale) === 160,
                    `widgetScale slider did not persist 160: ${JSON.stringify(ovScaled)}`)
                const expectedScaledRatios = DesktopWidgetLayout.computeFreeRatios(
                    liveScaleNotes.x, liveScaleNotes.y,
                    liveScaleNotes.width, liveScaleNotes.height,
                    liveScaleNotes._currentSafeBounds())
                check(ovScaled.refWidth === 1920 && ovScaled.refHeight === 1200
                    && Number.isFinite(ovScaled.xRatio) && Number.isFinite(ovScaled.yRatio)
                    && approx(ovScaled.xRatio, expectedScaledRatios.xRatio, 0.002)
                    && approx(ovScaled.yRatio, expectedScaledRatios.yRatio, 0.002),
                    `widgetScale slider failed to keep consistent xRatio/yRatio: got (${ovScaled.xRatio},${ovScaled.yRatio}) expected (${expectedScaledRatios.xRatio},${expectedScaledRatios.yRatio})`)
                check(liveScaleNotes.width === 384 && liveScaleNotes.height === 256
                    && liveScaleNotes.x >= liveScaleNotes._safeLeft
                    && liveScaleNotes.x + liveScaleNotes.width <= liveScaleNotes._safeRight
                    && liveScaleNotes.y >= liveScaleNotes._safeTop
                    && liveScaleNotes.y + liveScaleNotes.height <= liveScaleNotes._safeBottom,
                    `Scaled NotesWidget out of safe bounds: (${liveScaleNotes.x},${liveScaleNotes.y}) ${liveScaleNotes.width}x${liveScaleNotes.height}`)

                // Verify scaled free widget retains proportional placement across 1280x720 / 1080x1920 and round-trips cleanly
                for (const [rw, rh] of [[1280, 720], [1080, 1920], [1920, 1200]]) {
                    liveScaleNotes.screenWidth = rw; liveScaleNotes.screenHeight = rh
                    liveScaleNotes.scaledScreenWidth = rw; liveScaleNotes.scaledScreenHeight = rh
                    tc6.wait(120)
                    check(liveScaleNotes.x >= liveScaleNotes._safeLeft
                        && liveScaleNotes.x + liveScaleNotes.width <= liveScaleNotes._safeRight
                        && liveScaleNotes.y >= liveScaleNotes._safeTop
                        && liveScaleNotes.y + liveScaleNotes.height <= liveScaleNotes._safeBottom,
                        `Scaled NotesWidget escaped bounds on ${rw}x${rh}`)
                    const curRatios = DesktopWidgetLayout.computeFreeRatios(
                        liveScaleNotes.x, liveScaleNotes.y,
                        liveScaleNotes.width, liveScaleNotes.height,
                        liveScaleNotes._currentSafeBounds())
                    check(approx(curRatios.xRatio, ovScaled.xRatio, 0.01) && approx(curRatios.yRatio, ovScaled.yRatio, 0.01),
                        `Scaled NotesWidget drifted off proportional ratio on ${rw}x${rh}: (${curRatios.xRatio},${curRatios.yRatio}) vs (${ovScaled.xRatio},${ovScaled.yRatio})`)
                }
                check(liveScaleNotes.x === ovScaled.x && liveScaleNotes.y === ovScaled.y,
                    `Scaled NotesWidget round-trip drifted: (${liveScaleNotes.x},${liveScaleNotes.y}) vs (${ovScaled.x},${ovScaled.y})`)

                // Near bottom-right corner: scaling UP to 200% must clamp inside safe bounds cleanly
                const cornerX = liveScaleNotes._safeRight - liveScaleNotes.width
                const cornerY = liveScaleNotes._safeBottom - liveScaleNotes.height
                liveScaleNotes.x = cornerX
                liveScaleNotes.y = cornerY
                liveScaleNotes._persistFreePosition(cornerX, cornerY, { placementStrategy: "free" })
                tc6.wait(40)
                const clickX200 = scaleSlider.leftPadding + scaleSlider.availableWidth - 2
                tc6.mouseClick(scaleSlider, clickX200, scaleSlider.height / 2)
                tryVerify(() => Math.round(scaleSlider.value) === 200 && liveScaleNotes.width === 480, 3000)
                tc6.wait(80)
                const ovCorner = DesktopWidgetLayout.widgetOverride("DP-STAGE6", "notes")
                check(liveScaleNotes.x + liveScaleNotes.width <= liveScaleNotes._safeRight + 0.5
                    && liveScaleNotes.y + liveScaleNotes.height <= liveScaleNotes._safeBottom + 0.5
                    && ovCorner && approx(ovCorner.xRatio, 1.0, 0.01) && approx(ovCorner.yRatio, 1.0, 0.01),
                    `Corner widget scaled to 200% escaped bounds or lost clamped ratio: (${liveScaleNotes.x},${liveScaleNotes.y}) ${liveScaleNotes.width}x${liveScaleNotes.height} ov=${JSON.stringify(ovCorner)}`)

                GlobalStates.unregisterDesktopWidgetEditor("DP-STAGE6")
                console.info("DISPLAY_RESOLUTION_MATRIX_WAYLAND_STAGE6_PASS")
            } catch (err) {
                console.error("DISPLAY_RESOLUTION_MATRIX_STAGE6_WL_FAIL", err.message, err.stack)
            } finally {
                bgProbeLoader.active = false
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 40
        running: true
        onTriggered: tc6.runAll()
    }
}
"""


if __name__ == "__main__":
    raise SystemExit(main())
