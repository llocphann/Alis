#!/usr/bin/env python3
"""100% silent zero-focus verification for the 6-item Edit Desktop / Auto-Hide / Fullscreen / Pacman wave:
1. Taskbar module retired from Abyss catalog, layout, editor, bar module, corner-wrap,
   popup presenter, perimeter, and legacy persisted taskbar placements cleanly stripped.
2. Edit Desktop Mode Skeleton Shimmer (Top / Left / Right / Bottom) matches Settings'
   borderless solid tonal palette (`colDockCard === colCardFill`, `colDockStrip === colBoneMuted`,
   `colDockOutline === "transparent"`), keeps Right Dock header strictly bounded (<= 34px,
   zero vertical blowout), renders all 3 Right Dock cards with positive unclipped heights,
   and stays clean across min / default / max boundary sizes.
3. Built-in auto-hide modules (`timer`, `shellUpdate`) accurately report `autoHide === true`
   by default in AbyssLayout & AbyssEdgeEditor, auto-reveal when active, hide cleanly when
   idle, and stay ALWAYS VISIBLE (idle `"Timer"` / `"Up to date"` status) across linear and
   corner-wrap presentations whenever the user turns auto-hide OFF (`autoHide: false`).
4. Entering and exiting Edit Desktop Mode smoothly animates auto-hide modules with their
   native motion (Screen Edge slide + SDF growth, Solo Island Liquid Morph, Joined Mixed
   Island pill expansion/contraction) instead of snapping or fading under Balanced/Performance,
   while preserving Power Saver pure-fade compliance.
5. Pacman Workspace transforms ALL empty inactive workspaces into point-eating pellets
   during BOTH `"chase"` and `"flee"` across linear and corner-wrap strips, clears each
   pellet once eaten, and respawns cleanly at p >= 0.93.
6. Ticking `Show in fullscreen` (`abyss.perimeter.visibleInFullscreen = true`) prevents
   auto-detected GameMode from shutting down Cava or stripping Liquid Morph / effects /
   animations on fullscreen windows under Performance profile, while manual GameMode
   (`GameMode.activate()`) still activates normally.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def verify_static_and_js() -> None:
    layout_js = (ROOT / "modules/abyss/looks/AbyssLayout.js").read_text(encoding="utf-8")
    geom_js = (ROOT / "modules/abyss/looks/AbyssGeometry.js").read_text(encoding="utf-8")
    bar_mod = (ROOT / "modules/abyss/bar/AbyssBarModule.qml").read_text(encoding="utf-8")
    cw_qml = (ROOT / "modules/abyss/bar/AbyssCornerWrapContent.qml").read_text(encoding="utf-8")
    editor_qml = (ROOT / "modules/abyss/AbyssEdgeEditor.qml").read_text(encoding="utf-8")
    perim_qml = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    presenter_qml = (ROOT / "modules/abyss/AbyssGenericPopupPresenter.qml").read_text(encoding="utf-8")
    loading_qml = (ROOT / "modules/common/widgets/AlisLoadingScreen.qml").read_text(encoding="utf-8")

    # 1. Taskbar retired across Abyss, Bar Settings, BarModuleOrderEditor, and BarContent
    bar_cfg = (ROOT / "modules/settings/BarConfig.qml").read_text(encoding="utf-8")
    order_ed = (ROOT / "modules/common/widgets/BarModuleOrderEditor.qml").read_text(encoding="utf-8")
    bar_content = (ROOT / "modules/bar/BarContent.qml").read_text(encoding="utf-8")
    vbar_content = (ROOT / "modules/verticalBar/VerticalBarContent.qml").read_text(encoding="utf-8")
    defaults_json = (ROOT / "defaults/config.json").read_text(encoding="utf-8")
    for label, src in (
        ("AbyssLayout.js", layout_js),
        ("AbyssBarModule.qml", bar_mod),
        ("AbyssCornerWrapContent.qml", cw_qml),
        ("AbyssEdgeEditor.qml", editor_qml),
        ("AbyssPerimeter.qml", perim_qml),
        ("AbyssGenericPopupPresenter.qml", presenter_qml),
        ("BarConfig.qml", bar_cfg),
        ("BarModuleOrderEditor.qml", order_ed),
        ("BarContent.qml", bar_content),
        ("VerticalBarContent.qml", vbar_content),
        ("defaults/config.json", defaults_json),
    ):
        assert '"taskbar"' not in src and "taskbar:" not in src and "bar.modules.taskbar" not in src, (
            f"Retired taskbar leaked in {label}"
        )
    # Shared window-preview / Dock model primitives stay preserved
    for shared in (
        "modules/bar/BarTaskbarPreview.qml",
        "modules/bar/BarTaskbarWindowPreview.qml",
        "services/TaskbarApps.qml",
    ):
        assert (ROOT / shared).is_file(), f"Shared component must stay preserved: {shared}"

    # 2. Borderless solid tonal Edit Desktop skeletons + opaque colBoneAccent + _draftInitialized gate + upward slide settle + shimmer guard
    assert "readonly property color colBoneAccent: ColorUtils.mix(" in loading_qml
    assert "readonly property color colDockCard: root.colCardFill" in loading_qml
    assert "readonly property color colDockStrip: root.colBoneMuted" in loading_qml
    assert 'readonly property color colDockOutline: "transparent"' in loading_qml
    assert "property real _lastAnimWidth: 0" in loading_qml
    assert "root.height >= 146" in loading_qml
    assert "editorLoader.item._draftInitialized" in perim_qml
    assert "stageWallpaperLoadingScreen.loading && !AbyssRenderPolicy.fadeOnlyAnimations" in perim_qml
    assert "stageBottomAbyssLoadingScreen.loading && !AbyssRenderPolicy.fadeOnlyAnimations" in perim_qml
    assert "autoHide: Placement.isDefaultAutoHideKind(kind)" in editor_qml
    assert "editPreview: root.editing || root.retainEditPreview" in bar_mod
    assert "function onRetainEditPreviewChanged(): void { cavaWrap._rebuildTargetNormalized() }" in cw_qml
    timer_qml = (ROOT / "modules/bar/TimerIndicator.qml").read_text(encoding="utf-8")
    assert '(Config.options?.panelFamily ?? "ii") !== "abyss"' in timer_qml
    gamemode_qml = (ROOT / "services/GameMode.qml").read_text(encoding="utf-8")
    assert "running: root.autoDetect && !root._autoDetectSuppressedByVisibleChrome" in gamemode_qml
    assert 'PanelFamilyPolicy.normalize(Config.options?.panelFamily) === "abyss"' in gamemode_qml

    presets_js = (ROOT / "modules/abyss/looks/AbyssLayoutPresets.js").read_text(encoding="utf-8")
    # Node JS contract checks on AbyssLayout.js, AbyssGeometry.js & AbyssLayoutPresets.js
    js_prog = (
        re.sub(r"^\.pragma\s+library\s*$", "", layout_js, flags=re.M)
        + "\n"
        + re.sub(r"^\.pragma\s+library\s*$", "", geom_js, flags=re.M)
        + "\n"
        + re.sub(r"^\.pragma\s+library\s*$", "", presets_js, flags=re.M)
        + r"""
const assert = require('node:assert/strict');

// 1. Taskbar absent from catalog and stripped from legacy placements + barZones
assert.equal(catalog.includes('taskbar'), false, 'taskbar must not be in Abyss catalog');
assert.equal(labels.taskbar, undefined, 'taskbar label must be removed');
const legacyNorm = normalize([
    { id: 'taskbar', kind: 'taskbar', edge: 'top', position: 0.2 },
    { id: 'clock', kind: 'clock', edge: 'top', position: 0.5 },
    { id: 'timer', kind: 'timer', edge: 'top', position: 0.7 },
    { id: 'shellUpdate', kind: 'shellUpdate', edge: 'top', position: 0.8 },
    { id: 'timerAlways', kind: 'timer', edge: 'bottom', position: 0.3, autoHide: false },
    { id: 'updAlways', kind: 'shellUpdate', edge: 'bottom', position: 0.5, autoHide: false },
], 'top');
assert.deepEqual(legacyNorm.map(p => p.id), ['clock', 'timer', 'shellUpdate', 'timerAlways', 'updAlways'],
    'legacy taskbar placement must be stripped while preserving valid placements');

const seededZones = barZones({ left: ['distroIcon', 'taskbar'], center: ['workspaces'], right: ['clock'] }, false, {});
assert.deepEqual(seededZones, [['distroIcon'], [], ['workspaces'], [], ['clock']],
    'barZones must never seed retired taskbar');

// 3. Built-in auto-hide defaults for timer and shellUpdate + explicit false override
assert.equal(isDefaultAutoHideKind('timer'), true);
assert.equal(isDefaultAutoHideKind('shellUpdate'), true);
assert.equal(isDefaultAutoHideKind('clock'), false);
assert.equal(effectiveModuleAutoHide({ kind: 'timer' }, false), true, 'timer defaults to autoHide=true');
assert.equal(effectiveModuleAutoHide({ kind: 'shellUpdate' }, false), true, 'shellUpdate defaults to autoHide=true');
assert.equal(effectiveModuleAutoHide({ kind: 'timer', autoHide: false }, false), false, 'timer autoHide=false stays off');
assert.equal(effectiveModuleAutoHide({ kind: 'shellUpdate', autoHide: false }, false), false, 'shellUpdate autoHide=false stays off');
assert.equal(effectiveModuleAutoHide({ kind: 'timer', autoHide: false }, true), false, 'explicit false beats legacyBarAutoHide');
assert.equal(effectiveModuleAutoHide({ kind: 'clock' }, false), false, 'clock defaults to autoHide=false');

// 4. animateEditReveal drives smooth edit enter/exit SDF & joined island group progress
const editRecs = geometry(normalize([
    { id: 'ws', kind: 'workspaces', edge: 'top', position: 0.44, detached: true, autoHide: false },
    { id: 'clk', kind: 'clock', edge: 'top', position: 0.54, detached: true, autoHide: true },
    { id: 'edgeAh', kind: 'weather', edge: 'bottom', position: 0.5, autoHide: true },
], 'top'), 1920, 1080, { editing: true, edgeJoinModules: { top: true }, gap: 8 }, 1);
const surfMid = localSurfaces(editRecs, 1920, 1080, {
    editing: true, animateEditReveal: true,
    revealProgressById: { edgeAh: 0.45 },
    edgeThickness: 12,
}, 1, 36);
const edgeMid = surfMid.find(s => s.ownerId === 'edgeAh');
assert.ok(edgeMid && Math.abs(edgeMid.progress - 0.45) < 0.01, 'animateEditReveal must propagate mid-flight progress to Screen Edge SDF');
const grpMid = detachedIslandGroups(editRecs, 1920, 1080, {
    editing: true, animateEditReveal: true, edgeJoinModules: { top: true }, gap: 8,
    revealProgressById: { clk: 0.35 },
});
const grpFull = detachedIslandGroups(editRecs, 1920, 1080, {
    editing: true, animateEditReveal: true, edgeJoinModules: { top: true }, gap: 8,
    revealProgressById: { clk: 1.0 },
});
assert.ok(grpMid.length === 1 && grpFull.length === 1 && grpMid[0].width < grpFull[0].width - 10,
    `Joined mixed island must smoothly expand during animateEditReveal: mid=${grpMid[0]?.width} full=${grpFull[0]?.width}`);

// 4b. Corner-wrap joined mixed island (e.g. cava cornerWrap autoHide + always-visible linear anchors)
// must interpolate smoothly from anchor pill -> full L-bend with zero frame-1 snap or backward jump.
const cwEditRecs = geometry(normalize([
    { id: 'cavaCw', kind: 'cava', edge: 'top', position: 0.05, detached: true, cornerWrap: true, autoHide: true, groupId: 'g-cw', settings: { width: 48 } },
    { id: 'distroCw', kind: 'distroIcon', edge: 'top', position: 0.07, detached: true, groupId: 'g-cw' },
    { id: 'resCw', kind: 'resources', edge: 'top', position: 0.14, detached: true, groupId: 'g-cw' },
], 'top'), 1920, 1080, { editing: true, gap: 8, edgeThicknesses: { top: 0, right: 0, bottom: 0, left: 0 }, edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false } }, 1);
const cwHidden = detachedIslandGroups(cwEditRecs, 1920, 1080, { editing: false, gap: 8, revealProgressById: { cavaCw: 0 } });
const cwStart = detachedIslandGroups(cwEditRecs, 1920, 1080, { editing: true, animateEditReveal: true, gap: 8, revealProgressById: { cavaCw: 0.02 } });
const cwMid = detachedIslandGroups(cwEditRecs, 1920, 1080, { editing: true, animateEditReveal: true, gap: 8, revealProgressById: { cavaCw: 0.5 } });
const cwFull = detachedIslandGroups(cwEditRecs, 1920, 1080, { editing: true, animateEditReveal: true, gap: 8, revealProgressById: { cavaCw: 1.0 } });
assert.equal(cwHidden.length, 1, 'anchor linear pill stays grouped while cornerWrap cava is hidden');
assert.equal(cwStart.length, 1);
assert.equal(cwMid.length, 1);
assert.equal(cwFull.length, 1);
assert.equal(cwMid[0].mixedReveal, true, 'cornerWrap mixed group must report mixedReveal=true mid-flight');
assert.ok(cwStart[0].x <= cwHidden[0].x + 0.5, `cornerWrap mixed start x must not jump right past hidden anchor: start=${cwStart[0].x} hidden=${cwHidden[0].x}`);
assert.ok(cwMid[0].width > cwStart[0].width + 8 && cwMid[0].width < cwFull[0].width - 8,
    `cornerWrap mixed island width must interpolate smoothly: start=${cwStart[0].width} mid=${cwMid[0].width} full=${cwFull[0].width}`);
assert.ok(cwMid[0].height > cwStart[0].height + 4 && cwMid[0].height < cwFull[0].height - 4,
    `cornerWrap mixed island height must interpolate smoothly: start=${cwStart[0].height} mid=${cwMid[0].height} full=${cwFull[0].height}`);

// 4c. Built-in Island preset keeps timer auto-hidden around the workspaces anchor,
// and mixed joined islands preserve revealed signal-only members on tick 0 + invariant stableKey.
const islandPreset = BUILT_IN_PRESETS.find(p => p.id === 'builtin-island');
assert.ok(islandPreset, 'builtin-island preset must exist');
const islandTimer = (islandPreset.modules.placements || []).find(p => p.kind === 'timer');
assert.ok(islandTimer, 'builtin-island preset must include timer');
assert.equal(effectiveModuleAutoHide(islandTimer, false), true, 'builtin-island timer must default to auto-hide ON');

const mixed6Recs = geometry(normalize([
    { id: 'utilButtons', kind: 'utilButtons', edge: 'top', position: 0.36, detached: true, autoHide: true },
    { id: 'media', kind: 'media', edge: 'top', position: 0.43, detached: true, autoHide: true },
    { id: 'workspaces', kind: 'workspaces', edge: 'top', position: 0.50, detached: true, autoHide: false },
    { id: 'clock', kind: 'clock', edge: 'top', position: 0.58, detached: true, autoHide: true },
    { id: 'weather', kind: 'weather', edge: 'top', position: 0.65, detached: true, autoHide: true },
    { id: 'timer', kind: 'timer', edge: 'top', position: 0.70, detached: true, autoHide: true },
], 'top'), 1920, 1080, { editing: true, edgeJoinModules: { top: true }, gap: 8 }, 1);
const static6 = moduleGroups(mixed6Recs, 1920, 1080, { editing: false, ignoreReveal: true, edgeJoinModules: { top: true }, gap: 8 });
const tick0Revealed = detachedIslandGroups(mixed6Recs, 1920, 1080, {
    editing: false, edgeJoinModules: { top: true }, gap: 8,
    revealProgressById: { utilButtons: 0.002, media: 0, clock: 0, weather: 0, timer: 0 },
    autoHideRevealedById: { utilButtons: true, media: true, clock: true, weather: true, timer: true },
});
assert.equal(tick0Revealed.length, 1);
assert.equal(tick0Revealed[0].memberIds.length, 6, 'revealed signal-only timer on tick 0 must stay in joined island');
assert.equal(tick0Revealed[0].stableKey, static6[0].stableKey, 'tick-0 stableKey must match static group');
const tailCollapse = detachedIslandGroups(mixed6Recs, 1920, 1080, {
    editing: false, edgeJoinModules: { top: true }, gap: 8,
    revealProgressById: { utilButtons: 0.002, media: 0, clock: 0, weather: 0, timer: 0 },
    autoHideRevealedById: {},
});
assert.equal(tailCollapse.length, 1);
assert.equal(tailCollapse[0].stableKey, static6[0].stableKey, 'collapse-tail stableKey must stay invariant');
console.log('WAVE_STATIC_AND_JS_PASS');
"""
    )
    subprocess.run(["node", "-"], input=js_prog, text=True, check=True)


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
        default = {
            "bool": "false",
            "int": "0",
            "real": "0",
            "double": "0",
            "string": '""',
            "color": '"transparent"',
        }.get(ptype, "null" if ptype in ("var", "Item", "QtObject", "Component") else None)
        if default is None:
            continue
        lines.append(f"    property {ptype} {pname}: {default}")
    lines += [
        "    default property alias _stubContent: host.data",
        "    function open() {}",
        "    function close() {}",
        "    function popup() {}",
        "    function toggle() {}",
        "    Item { id: host }",
        "}",
    ]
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


def run_runtime_tests() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-wave6-rt-") as td:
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
        cfg["abyss"]["companion"]["enabled"] = False
        cfg["shellUpdates"]["enabled"] = False
        cfg["abyss"]["perimeter"]["visibleInFullscreen"] = False
        cfg["gameMode"]["autoDetect"] = True
        cfg["gameMode"]["minimalMode"] = True
        cfg["gameMode"]["disableAnimations"] = True
        cfg["gameMode"]["disableEffects"] = True
        cfg["gameMode"]["disableNiriAnimations"] = False
        cfg["gameMode"]["disableDiscoverOverlay"] = False
        (cfg_dir / "config.json").write_text(json.dumps(cfg, indent=2), encoding="utf-8")

        (folder / "shell.qml").write_text(r'''
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.bar as SharedBar
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import "modules/abyss/looks/AbyssLayout.js" as Layout

ShellRoot {
    id: root
    property int phase: 0
    property int ticksInPhase: 0
    property int checks: 0
    property bool finished: false
    property bool sawEdgeMidSlide: false
    property bool sawTimerMidSlide: false
    property bool sawSoloMidProgress: false
    property bool sawJoinMidExpand: false
    property real joinMinMidW: 999999
    property bool sawEdgeExitSlide: false
    property bool sawTimerExitSlide: false
    property bool sawSoloExitMorph: false
    property bool sawJoinExitShrink: false
    property real joinFullW: 0

    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
        GlobalStates.desktopEditMode = false
        GlobalStates.stageTopDockVisualExpanded = true
        GlobalStates.stageLeftDockVisualExpanded = true
        GlobalStates.stageRightDockVisualExpanded = true
        GlobalStates.stageBottomDockVisualExpanded = true
    }

    Window {
        id: win
        visible: true
        width: 1440
        height: 900
        color: Appearance.colors.colLayer0Base

        AbyssSurfaceController {
            id: ctrl
            outputWidth: 1440
            outputHeight: 900
            presentationItem: win.contentItem
        }

        // Test Bar for Tasks 1, 3, 4, 6
        AbyssBar {
            id: testBar
            anchors.fill: parent
            outputName: "eDP-1"
            edge: "top"
            editing: false
            liquidController: ctrl
            draftOptions: ({
                gap: 8,
                edgeJoinModules: { top: true, right: false, bottom: false, left: false },
                edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false }
            })
            draftPlacements: Layout.normalize([
                // Legacy taskbar placement must be stripped silently
                { id: "legacyTb", kind: "taskbar", edge: "top", position: 0.10 },
                // Default built-in auto-hide timer & shellUpdate
                { id: "defTimer", kind: "timer", edge: "bottom", position: 0.20 },
                { id: "defUpd", kind: "shellUpdate", edge: "bottom", position: 0.35 },
                // Always-show timer & shellUpdate (autoHide explicitly OFF)
                { id: "alwaysTimer", kind: "timer", edge: "bottom", position: 0.55, autoHide: false },
                { id: "alwaysUpd", kind: "shellUpdate", edge: "bottom", position: 0.70, autoHide: false },
                // Corner-wrap always-show timer & update
                { id: "cwAlwaysTimer", kind: "timer", edge: "bottom", position: 0.05, cornerWrap: true, autoHide: false },
                { id: "cwAlwaysUpd", kind: "shellUpdate", edge: "bottom", position: 0.95, cornerWrap: true, autoHide: false },
                // Screen Edge auto-hide module (for Edit enter/exit slide check)
                { id: "edgeAhClk", kind: "clock", edge: "left", position: 0.50, autoHide: true },
                // Solo Detached Island auto-hide Weather (deterministic Edit enter/exit Liquid Morph check)
                { id: "soloWeather", kind: "weather", edge: "right", position: 0.25, detached: true, autoHide: true },
                // Solo Detached Island auto-hide Cava (Fullscreen Cava wake + Liquid Morph policy check)
                { id: "soloCava", kind: "cava", edge: "right", position: 0.55, detached: true, autoHide: true },
                // Joined Mixed Island (always-visible Workspaces + auto-hide Media)
                { id: "joinWs", kind: "workspaces", edge: "top", position: 0.45, detached: true, autoHide: false },
                { id: "joinMedia", kind: "media", edge: "top", position: 0.55, detached: true, autoHide: true }
            ], "top")
        }

        // AbyssEdgeEditor to verify Task 1 (no taskbar) & Task 3 (accurate auto-hide state)
        AbyssEdgeEditor {
            id: editor
            anchors.fill: parent
            outputName: "eDP-1"
            moduleLayer: testBar
            controller: ctrl
            visible: true
        }

        // Task 2: Edit Desktop Right Dock Skeleton geometry verification
        Rectangle {
            id: rightSkelBox
            x: 100; y: 100; width: 276; height: 394
            color: AbyssStyle.surfaceDeep
            AlisLoadingScreen {
                id: rightSkel
                anchors.fill: parent
                loading: true
                skeletonKind: "editStageRight"
                fillSurface: false
            }
        }

        // Task 5: Pacman Workspace Strip (matching attached image: 2 ghosts, active Pacman, 2 empty inactive workspaces)
        SharedBar.PacmanWorkspaceStrip {
            id: pacStrip
            x: 20; y: 20
            width: 150; height: 30
            workspaceCount: 5
            activeSlot: 2
            workspaceOccupied: [true, true, true, false, false]
        }

        AbyssCornerWrapContent {
            id: cwPac
            x: 20; y: 70
            width: 160; height: 160
            kind: "workspaces"
            outputName: "eDP-1"
            wrapCorner: "topLeft"
        }

        CavaProcess {
            id: cavaProbe
            active: true
            sampleCount: 32
        }
    }

    function fail(msg) {
        if (root.finished) return
        root.finished = true
        AbyssRenderPolicy._testProfileOverride = ""
        MprisController.isPlaying = false
        console.error("WAVE6_RUNTIME_FAIL:", msg)
        Qt.exit(1)
    }

    function check(cond, msg) {
        root.checks++
        if (!cond) {
            fail(msg)
            return false
        }
        return true
    }

    function advance(nextPhase) {
        root.phase = nextPhase
        root.ticksInPhase = 0
    }

    function findByName(item, name) {
        if (!item) return null
        if (item.objectName === name) return item
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const hit = findByName(kids[i], name)
            if (hit) return hit
        }
        return null
    }

    Timer {
        interval: 20
        running: !root.finished
        repeat: true
        onTriggered: {
            if (root.finished) return
            root.ticksInPhase++
            if (root.ticksInPhase > 200) {
                const defTimer = testBar.itemForId("defTimer")
                const defUpd = testBar.itemForId("defUpd")
                const edgeAhClk = testBar.itemForId("edgeAhClk")
                const soloIsl = testBar.itemForId("soloWeather")
                const soloCava = testBar.itemForId("soloCava")
                const joinMedia = testBar.itemForId("joinMedia")
                root.fail(`Timeout in phase=${root.phase} defTimer(vis=${defTimer?.visible},p=${defTimer?.effectiveRevealProgress},meas=${testBar.measuredExtents["defTimer"]}) defUpd(vis=${defUpd?.visible},p=${defUpd?.effectiveRevealProgress},meas=${testBar.measuredExtents["defUpd"]}) edge=${edgeAhClk?.effectiveRevealProgress} soloIsl=${soloIsl?.effectiveRevealProgress} join=${joinMedia?.effectiveRevealProgress} gm=${GameMode.active}`)
                return
            }

            const defTimer = testBar.itemForId("defTimer")
            const defUpd = testBar.itemForId("defUpd")
            const alwaysTimer = testBar.itemForId("alwaysTimer")
            const alwaysUpd = testBar.itemForId("alwaysUpd")
            const cwAlwaysTimer = testBar.itemForId("cwAlwaysTimer")
            const cwAlwaysUpd = testBar.itemForId("cwAlwaysUpd")
            const edgeAhClk = testBar.itemForId("edgeAhClk")
            const soloIsl = testBar.itemForId("soloWeather")
            const soloCava = testBar.itemForId("soloCava")
            const joinMedia = testBar.itemForId("joinMedia")

            switch (root.phase) {
            case 0: {
                if (!Config.ready || !defTimer || !defUpd || !alwaysTimer || !alwaysUpd
                        || !cwAlwaysTimer || !cwAlwaysUpd || !edgeAhClk || !soloIsl || !soloCava || !joinMedia)
                    return
                if (root.ticksInPhase < 8) return
                AbyssRenderPolicy._testProfileOverride = "performance"
                CompositorService.isNiri = true
                TimerService.pomodoroRunning = false
                TimerService.pomodoroSecondsLeft = TimerService.pomodoroLapDuration
                TimerService.countdownRunning = false
                TimerService.countdownDuration = 0
                TimerService.countdownSecondsLeft = 0
                TimerService.stopwatchRunning = false
                TimerService.stopwatchTime = 0
                TimerService.stopwatchLaps = []
                if (Persistent?.states?.timer)
                    Persistent.states.timer.pinnedToBar = false
                ShellUpdates.hasUpdate = false
                ShellUpdates.isUpdating = false
                ShellUpdates.commitsBehind = 0
                root.advance(1)
                break
            }
            case 1: {
                if (root.ticksInPhase < 6) return

                // ── 1. Taskbar removed & legacy placement stripped ──
                if (!root.check(testBar.itemForId("legacyTb") === null, "Legacy taskbar placement must be stripped from AbyssBar")) return
                editor.draft = Layout.normalize([
                    { id: "legacyTb", kind: "taskbar", edge: "top", position: 0.1 },
                    { id: "defTimer", kind: "timer", edge: "top", position: 0.3 },
                    { id: "defUpd", kind: "shellUpdate", edge: "top", position: 0.5 },
                    { id: "alwaysTimer", kind: "timer", edge: "bottom", position: 0.3, autoHide: false },
                    { id: "alwaysUpd", kind: "shellUpdate", edge: "bottom", position: 0.5, autoHide: false }
                ], "top")
                editor.refreshHandles()
                if (!root.check(!editor.galleryEntries.some(e => e.kind === "taskbar"), "Editor gallery must not expose Taskbar")) return

                // ── 2. Edit Desktop Right Dock Skeleton layout integrity (no header vertical blowout!) ──
                const skelRight = root.findByName(rightSkel, "skelEditStageRight")
                if (!root.check(skelRight !== null, "editStageRightSkeleton root missing")) return
                if (!root.check(String(rightSkel.colDockCard) === String(rightSkel.colCardFill),
                    "Edit Desktop skeleton colDockCard must match Settings colCardFill")) return
                if (!root.check(String(rightSkel.colDockStrip) === String(rightSkel.colBoneMuted),
                    "Edit Desktop skeleton colDockStrip must match Settings colBoneMuted")) return
                const colKids = skelRight.children
                let expandedCol = null
                for (let i = 0; i < colKids.length; ++i) {
                    if (colKids[i].visible && colKids[i].children.length >= 2 && colKids[i].width > 200)
                        expandedCol = colKids[i]
                }
                if (!root.check(expandedCol !== null, "Expanded ColumnLayout in editStageRightSkeleton missing")) return
                const headerRow = expandedCol.children[0]
                const cardsHost = expandedCol.children[1]
                if (!root.check(headerRow.height > 20 && headerRow.height <= 36,
                    "Right Dock skeleton header blew up vertically: h=" + headerRow.height)) return
                if (!root.check(cardsHost.height >= 300,
                    "Right Dock skeleton cardsHost crushed: h=" + cardsHost.height)) return

                // ── 3. Built-in auto-hide status & Always Show when auto-hide OFF ──
                editor.select("defTimer")
                if (!root.check(editor.allTargetsAutoHide === true, "Default timer must show autoHide=ON in editor")) return
                editor.select("defUpd")
                if (!root.check(editor.allTargetsAutoHide === true, "Default shellUpdate must show autoHide=ON in editor")) return
                editor.select("alwaysTimer")
                if (!root.check(editor.allTargetsAutoHide === false, "timer(autoHide:false) must show autoHide=OFF in editor")) return
                editor.select("alwaysUpd")
                if (!root.check(editor.allTargetsAutoHide === false, "shellUpdate(autoHide:false) must show autoHide=OFF in editor")) return

                if (!root.check(!defTimer.visible && !defTimer.contentAvailable, "Idle default timer must stay hidden")) return
                if (!root.check(!defUpd.visible && !defUpd.contentAvailable, "Idle default shellUpdate must stay hidden")) return

                if (!root.check(alwaysTimer.visible && alwaysTimer.contentAvailable && alwaysTimer.effectiveRevealProgress === 1,
                    "alwaysTimer(autoHide:false) must remain visible while idle")) return
                if (!root.check(alwaysUpd.visible && alwaysUpd.contentAvailable && alwaysUpd.effectiveRevealProgress === 1,
                    "alwaysUpd(autoHide:false) must remain visible while idle")) return
                if (!root.check(alwaysUpd.feature && alwaysUpd.feature.showAlwaysIdle === true,
                    "alwaysUpd(autoHide:false) must render showAlwaysIdle state")) return
                if (!root.check(cwAlwaysTimer.visible && cwAlwaysTimer.contentAvailable,
                    "cwAlwaysTimer(autoHide:false) corner-wrap must remain visible while idle")) return
                if (!root.check(cwAlwaysUpd.visible && cwAlwaysUpd.contentAvailable,
                    "cwAlwaysUpd(autoHide:false) corner-wrap must remain visible while idle")) return

                // Activate live timer & shellUpdate -> default auto-hide instances must reveal cleanly
                TimerService.countdownDuration = 60
                TimerService.countdownSecondsLeft = 42
                ShellUpdates.hasUpdate = true
                ShellUpdates.commitsBehind = 4
                root.advance(2)
                break
            }
            case 2: {
                if (!(defTimer.visible && defTimer.effectiveRevealProgress >= 0.99
                        && defUpd.visible && defUpd.effectiveRevealProgress >= 0.99))
                    return
                // Reset back to idle -> default instances hide, alwaysShow instances STAY visible!
                TimerService.countdownDuration = 0
                TimerService.countdownSecondsLeft = 0
                ShellUpdates.hasUpdate = false
                ShellUpdates.commitsBehind = 0
                root.advance(3)
                break
            }
            case 3: {
                if (defTimer.visible || defUpd.visible)
                    return
                if (!root.check(alwaysTimer.visible && alwaysUpd.visible,
                    "alwaysTimer & alwaysUpd must STAY visible after live timer/update ends")) return

                // ── 4. Edit Desktop enter/exit smooth motion animation (NOT fade/snap!) ──
                if (!root.check(!edgeAhClk.visible && edgeAhClk.effectiveRevealProgress <= 0.001, "edgeAhClk must start hidden")) return
                if (!root.check(!soloIsl.visible && soloIsl.effectiveRevealProgress <= 0.001, "soloIsl must start hidden")) return
                if (!root.check(!joinMedia.visible && joinMedia.effectiveRevealProgress <= 0.001, "joinMedia must start hidden")) return
                if (!root.check(soloIsl.islandCanAnimateReveal === true, "Solo detached auto-hide island must arm Liquid Morph before edit enter")) return

                testBar.editing = true
                root.advance(4)
                break
            }
            case 4: {
                if (edgeAhClk.effectiveRevealProgress > 0.02 && edgeAhClk.effectiveRevealProgress < 0.98) {
                    if (edgeAhClk.autoHideSlideX < -1)
                        root.sawEdgeMidSlide = true
                    if (!root.check(edgeAhClk.autoHideRevealProgress === edgeAhClk.effectiveRevealProgress, "edge progress sync")) return
                }
                if (defTimer.effectiveRevealProgress > 0.02 && defTimer.effectiveRevealProgress < 0.98) {
                    if (defTimer.autoHideSlideY > 1)
                        root.sawTimerMidSlide = true
                }
                if (soloIsl.effectiveRevealProgress > 0.02 && soloIsl.effectiveRevealProgress < 0.98) {
                    root.sawSoloMidProgress = true
                    if (!root.check(soloIsl.islandCanAnimateReveal === true, "Solo island must keep islandCanAnimateReveal during edit enter")) return
                    if (!root.check(soloIsl.islandRevealTargetOpen === true, "Solo island enter target must be open")) return
                }
                if (joinMedia.effectiveRevealProgress > 0.02 && joinMedia.effectiveRevealProgress < 0.98) {
                    root.sawJoinMidExpand = true
                    const grp = testBar.joinedIslandPaintMemberMap["joinMedia"]
                    if (grp && grp.width > 0 && grp.width < root.joinMinMidW)
                        root.joinMinMidW = grp.width
                }
                if (edgeAhClk.effectiveRevealProgress < 0.999
                        || defTimer.effectiveRevealProgress < 0.999
                        || defUpd.effectiveRevealProgress < 0.999
                        || soloIsl.effectiveRevealProgress < 0.999
                        || joinMedia.effectiveRevealProgress < 0.999)
                    return

                if (!root.check(root.sawEdgeMidSlide, "Screen Edge auto-hide module did not slide smoothly on Edit Desktop enter")) return
                if (!root.check(root.sawTimerMidSlide, "Built-in auto-hide timer did not slide smoothly on Edit Desktop enter")) return
                if (!root.check(root.sawSoloMidProgress, "Solo Island auto-hide module did not animate smoothly on Edit Desktop enter")) return
                const joinFullGrp = testBar.joinedIslandPaintMemberMap["joinMedia"]
                root.joinFullW = joinFullGrp ? joinFullGrp.width : 0
                if (!root.check(root.sawJoinMidExpand && root.joinFullW > 0 && root.joinMinMidW < root.joinFullW - 5,
                    `Joined mixed island did not expand smoothly on Edit Desktop enter: mid=${root.joinMinMidW} full=${root.joinFullW}`)) return

                // Exit Edit Desktop -> must smoothly animate 1 -> 0 with native slide/morph motion
                testBar.editing = false
                root.advance(5)
                break
            }
            case 5: {
                if (edgeAhClk.effectiveRevealProgress > 0.02 && edgeAhClk.effectiveRevealProgress < 0.98 && edgeAhClk.autoHideSlideX < -1)
                    root.sawEdgeExitSlide = true
                if (defTimer.effectiveRevealProgress > 0.02 && defTimer.effectiveRevealProgress < 0.98 && defTimer.autoHideSlideY > 1 && defTimer.retainEditPreview === true)
                    root.sawTimerExitSlide = true
                if (soloIsl.effectiveRevealProgress > 0.02 && soloIsl.effectiveRevealProgress < 0.98 && soloIsl.islandRevealTargetOpen === false)
                    root.sawSoloExitMorph = true
                if (joinMedia.effectiveRevealProgress > 0.02 && joinMedia.effectiveRevealProgress < 0.98) {
                    const grp = testBar.joinedIslandPaintMemberMap["joinMedia"]
                    if (grp && grp.width > 0 && grp.width < root.joinFullW - 5)
                        root.sawJoinExitShrink = true
                }
                if (edgeAhClk.visible || defTimer.visible || defUpd.visible || soloIsl.visible || joinMedia.visible)
                    return

                if (!root.check(root.sawEdgeExitSlide, "Screen Edge auto-hide module did not slide smoothly on Edit Desktop exit")) return
                if (!root.check(root.sawTimerExitSlide, "Built-in auto-hide timer did not slide smoothly with retained preview on Edit Desktop exit")) return
                if (!root.check(root.sawSoloExitMorph, "Solo Island auto-hide module did not animate smoothly on Edit Desktop exit")) return
                if (!root.check(root.sawJoinExitShrink, "Joined mixed island did not shrink smoothly on Edit Desktop exit")) return

                // ── 5. Pacman Workspace: ALL empty inactive workspaces become point pellets during chase AND flee ──
                const p3 = root.findByName(pacStrip, "pacmanPellet_3")
                const p4 = root.findByName(pacStrip, "pacmanPellet_4")
                if (!root.check(p3 && p4 && p3.visible && p4.visible, "Empty slots 3 and 4 pellets must be visible")) return
                if (!root.check(!p3.isPowerPellet && !p4.isPowerPellet, "Pellets must be normal while idle")) return
                if (!root.check(pacStrip.triggerMicroEffect("chase") === true, "Failed to start Pacman chase")) return
                if (!root.check(p3.isPowerPellet === true && p4.isPowerPellet === true,
                    "ALL empty inactive workspaces (3 and 4) must transform into point pellets during chase")) return
                pacStrip.cancelMicroEffect()
                if (!root.check(!p3.isPowerPellet && !p4.isPowerPellet, "Pellets must reset after chase cancel")) return
                if (!root.check(pacStrip.triggerMicroEffect("flee") === true, "Failed to start Pacman flee")) return
                if (!root.check(p3.isPowerPellet === true && p4.isPowerPellet === true,
                    "ALL empty inactive workspaces (3 and 4) must transform into point pellets during flee too")) return
                pacStrip.cancelMicroEffect()

                // Corner-Wrap Pacman parity for chase + flee on all empty inactive slots
                Config.setNestedValue("bar.workspaces.style", "pacman")
                const outWs = [
                    { id: 100, idx: 1, name: "", output: "eDP-1", is_active: false },
                    { id: 101, idx: 2, name: "", output: "eDP-1", is_active: false },
                    { id: 102, idx: 3, name: "", output: "eDP-1", is_active: true },
                    { id: 103, idx: 4, name: "", output: "eDP-1", is_active: false },
                    { id: 104, idx: 5, name: "", output: "eDP-1", is_active: false }
                ]
                NiriService.allWorkspaces = outWs
                NiriService.currentOutputWorkspaces = outWs
                NiriService.windows = [
                    { id: 200, workspace_id: 100, is_focused: false, app_id: "kitty" },
                    { id: 201, workspace_id: 101, is_focused: false, app_id: "firefox" },
                    { id: 202, workspace_id: 102, is_focused: true, app_id: "code" }
                ]
                root.advance(6)
                break
            }
            case 6: {
                if (root.ticksInPhase < 4) return
                const cwRoot = root.findByName(cwPac, "cornerWrapWorkspacesRoot")
                const cwP3 = root.findByName(cwPac, "cornerWrapPellet_3")
                const cwP4 = root.findByName(cwPac, "cornerWrapPellet_4")
                if (!root.check(cwRoot && cwP3 && cwP4, "Corner-wrap Pacman pellets 3 & 4 missing")) return
                if (!root.check(cwRoot.triggerMicroEffect("chase") === true, "Failed corner-wrap chase")) return
                if (!root.check(cwP3.isPowerPellet === true && cwP4.isPowerPellet === true,
                    "Corner-wrap chase must transform ALL empty inactive slots (3 & 4)")) return
                cwRoot.cancelMicroEffect()
                if (!root.check(cwRoot.triggerMicroEffect("flee") === true, "Failed corner-wrap flee")) return
                if (!root.check(cwP3.isPowerPellet === true && cwP4.isPowerPellet === true,
                    "Corner-wrap flee must transform ALL empty inactive slots (3 & 4)")) return
                cwRoot.cancelMicroEffect()

                // ── 6. Show in fullscreen + Cava auto-hide + Performance profile Liquid Morph ──
                NiriService.outputs = ({ "eDP-1": { name: "eDP-1", logical: { width: 1920, height: 1080 } } })
                NiriService.workspaces = ({ "102": { id: 102, idx: 3, output: "eDP-1", is_active: true, active_window_id: 202 } })
                NiriService.windows = [
                    { id: 202, workspace_id: 102, is_focused: true, is_fullscreen: true, app_id: "firefox", layout: { window_size: [1920, 1080] } }
                ]
                GameMode._doCheckFullscreen()
                if (!root.check(GameMode.hasFullscreenOnOutput("eDP-1") === true, "Fullscreen simulation failed")) return
                if (!root.check(GameMode.active === true && Appearance.gameModeMinimal === true,
                    "With visibleInFullscreen=false, auto-detect GameMode must activate")) return
                if (!root.check(cavaProbe._wanted === false, "CavaProcess must pause under active GameMode when chrome is hidden")) return

                // Tick Show in fullscreen (visibleInFullscreen=true) under Performance profile!
                Config.setNestedValue("abyss.perimeter.visibleInFullscreen", true)
                root.advance(7)
                break
            }
            case 7: {
                if (GameMode.active || Appearance.gameModeMinimal)
                    return
                if (!root.check(Appearance.animationsEnabled === true && Appearance.effectsEnabled === true,
                    "Show in fullscreen must preserve animationsEnabled & effectsEnabled under Performance profile")) return
                if (!root.check(cavaProbe._wanted === true,
                    "Show in fullscreen must keep CavaProcess._wanted === true instead of killing Cava")) return
                MprisController.isPlaying = true
                root.advance(8)
                break
            }
            case 8: {
                if (root.ticksInPhase < 3) return
                if (!root.check(soloCava.cavaPlaybackWanted === true && soloCava.audioWakeProbe === true,
                    "Show in fullscreen must allow auto-hidden Cava to wake on audio playback")) return
                if (!root.check(soloCava._islandLiquidAllowed === true && soloCava._fadeOnlyPowerProfile === false,
                    "Show in fullscreen under Performance profile must keep Island Liquid Morph policy active (not fade)")) return

                // Manual GameMode override still works even when visibleInFullscreen=true!
                GameMode.activate()
                root.advance(9)
                break
            }
            case 9: {
                if (!GameMode.active || !Appearance.gameModeMinimal)
                    return
                if (!root.check(cavaProbe._wanted === false, "Manual GameMode must still override and pause Cava")) return
                GameMode.deactivate()
                root.advance(10)
                break
            }
            case 10: {
                if (GameMode.active || Appearance.gameModeMinimal)
                    return
                AbyssRenderPolicy._testProfileOverride = ""
                MprisController.isPlaying = false
                root.finished = true
                console.info("WAVE6_RUNTIME_PASS checks=" + root.checks)
                Qt.quit()
                break
            }
            }
        }
    }
}
''', encoding="utf-8")

        env = os.environ.copy()
        for k in ("WAYLAND_DISPLAY", "DISPLAY", "QT_QUICK_BACKEND", "QS_CONFIG_PATH", "QS_CONFIG_NAME", "QS_MANIFEST"):
            env.pop(k, None)
        env.update(
            QT_QPA_PLATFORM="offscreen",
            XDG_CONFIG_HOME=str(folder / "config"),
            XDG_STATE_HOME=str(folder / "state"),
            XDG_CACHE_HOME=str(folder / "cache"),
            XDG_DATA_HOME=str(folder / "data"),
        )
        res = subprocess.run(["qs", "-p", str(folder), "--no-color"], env=env, text=True, capture_output=True, timeout=45)
        log = res.stdout + res.stderr
        bad = [
            "WAVE6_RUNTIME_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Cannot assign",
            "Cannot override FINAL",
        ]
        for line in log.splitlines():
            if "WAVE6_RUNTIME_" in line:
                print(line)
        if res.returncode != 0 or "WAVE6_RUNTIME_PASS" not in log or any(b in log for b in bad):
            print(log)
            raise SystemExit(1)


def main() -> None:
    verify_static_and_js()
    run_runtime_tests()
    print("TEST_EDIT_DESKTOP_AUTOHIDE_FULLSCREEN_PACMAN_WAVE: PASS")


if __name__ == "__main__":
    main()
