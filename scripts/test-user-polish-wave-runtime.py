#!/usr/bin/env python3
"""100% silent zero-focus offscreen runtime & contract verification for:
1. Pacman Eating Ghost Workspaces effect (straight strip + corner-wrap, intermediate & destination ghosts,
   empty-slot non-trigger, rapid re-transit, !animationActive & showNumbers reset).
2. Modern Abyss Panel Style 4-column Quick Toggles grid in CompactSidebarRightContent
   (min/default/max boundary sizes, uniform radius, equal column widths, WCAG contrast, altAction cues).
3. Simplified Right Sidebar rail (sole Reorder sections action button; reload/settings/session/layout removed).
4. Dashboard Header buttons cleanup (Wallpapers, Do Not Disturb, Lock Screen removed; Edit/Settings/Session kept).
5. Per-module Cava visualization style in Edit Abyss Layout (bars/line/wave/ribbon/dots applied individually
   to selected Cava module without affecting other Cava modules; straight + corner-wrap + legacy parity + Undo).
"""
from __future__ import annotations

import json
import os
import re
import shutil
import struct
import subprocess
import tempfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def verify_static_and_js() -> None:
    # 1. qmlformat syntax check on all modified QML files
    qmlformat = "/usr/lib/qt6/bin/qmlformat"
    if Path(qmlformat).is_file():
        for rel in (
            "modules/bar/PacmanWorkspaceStrip.qml",
            "modules/bar/BarCavaEqualizerModule.qml",
            "modules/dashboard/DashboardHeader.qml",
            "modules/sidebarRight/CompactSidebarRightContent.qml",
            "modules/sidebarRight/quickToggles/AndroidQuickPanel.qml",
            "modules/sidebarRight/quickToggles/ClassicQuickPanel.qml",
            "modules/sidebarRight/quickToggles/ControlsCard.qml",
            "modules/sidebarRight/quickToggles/classicStyle/QuickToggleButton.qml",
            "modules/sidebarRight/quickToggles/classicStyle/CloudflareWarp.qml",
            "modules/sidebarRight/quickToggles/classicStyle/EasyEffectsToggle.qml",
            "modules/sidebarRight/quickToggles/classicStyle/GameMode.qml",
            "modules/sidebarRight/quickToggles/classicStyle/HotspotToggle.qml",
            "modules/sidebarRight/quickToggles/androidStyle/AndroidQuickToggleButton.qml",
            "modules/sidebarRight/quickToggles/androidStyle/AndroidCloudflareWarpToggle.qml",
            "modules/common/models/quickToggles/CloudflareWarpToggle.qml",
            "modules/common/functions/ColorUtils.qml",
            "modules/common/widgets/CustomIcon.qml",
            "modules/common/widgets/ButtonGroup.qml",
            "modules/common/widgets/GroupButton.qml",
            "modules/abyss/bar/AbyssBar.qml",
            "modules/abyss/bar/AbyssBarModule.qml",
            "modules/abyss/bar/AbyssCornerWrapContent.qml",
            "modules/abyss/AbyssEdgeEditor.qml",
        ):
            subprocess.run([qmlformat, str(ROOT / rel)], stdout=subprocess.DEVNULL, check=True)

    # 2. Zero hardcoded hex colors in Pacman strip & Corner-Wrap workspacesComp
    hex_re = re.compile(r"#[0-9a-fA-F]{3,8}\b")
    strip_src = (ROOT / "modules/bar/PacmanWorkspaceStrip.qml").read_text(encoding="utf-8")
    assert not hex_re.search(strip_src), f"Hardcoded hex in PacmanWorkspaceStrip.qml: {hex_re.findall(strip_src)}"
    cw_src = (ROOT / "modules/abyss/bar/AbyssCornerWrapContent.qml").read_text(encoding="utf-8")
    cw_ws = cw_src.split("id: workspacesComp", 1)[1].split("MouseArea {", 1)[0]
    assert not hex_re.search(cw_ws), f"Hardcoded hex in corner-wrap workspacesComp: {hex_re.findall(cw_ws)}"

    # 3. DashboardHeader removed buttons check
    dash_hdr = (ROOT / "modules/dashboard/DashboardHeader.qml").read_text(encoding="utf-8")
    for forbidden in ('iconName: "notifications_paused"', 'iconName: "wallpaper"', 'iconName: "lock"'):
        assert forbidden not in dash_hdr, f"DashboardHeader.qml must not keep {forbidden}"
    for required in ('objectName: "dashboardEditLayoutButton"', 'iconName: "settings"', 'iconName: "power_settings_new"'):
        assert required in dash_hdr, f"DashboardHeader.qml missing {required}"

    # 4. CompactSidebarRightContent rail cleanup check
    compact_src = (ROOT / "modules/sidebarRight/CompactSidebarRightContent.qml").read_text(encoding="utf-8")
    rail_block = compact_src.split("id: leftRail", 1)[1].split("// ── RIGHT CONTENT AREA", 1)[0]
    for forbidden in ("restart_alt", "power_settings_new", "view_agenda", "Switch to default layout", "Reload Quickshell"):
        assert forbidden not in rail_block, f"CompactSidebarRightContent rail must not keep {forbidden}"
    assert 'objectName: "compactSidebarReorderAction"' in rail_block
    assert 'text: root.layoutEditMode ? "check" : "reorder"' in rail_block

    # 4b. Anti-deadlock & quick-toggle contract static guards
    grid_block = compact_src.split("id: abyssQuickTogglesGrid", 1)[1].split("QuickToggleButton {", 1)[0]
    count_expr = grid_block.split("visibleToggleCount:", 1)[1].split("visible:", 1)[0]
    assert ".visible" not in count_expr, (
        f"abyssQuickTogglesGrid.visibleToggleCount must not read child.visible (causes closed-at-boot deadlock): {count_expr}"
    )
    classic_panel_src = (ROOT / "modules/sidebarRight/quickToggles/ClassicQuickPanel.qml").read_text(encoding="utf-8")
    assert 'execDetachedArgs(["easyeffects"]' not in classic_panel_src, (
        "ClassicQuickPanel must inherit EasyEffectsToggle's EasyEffects.openSettings() AUDIO-I01 guard"
    )
    and_btn_src = (ROOT / "modules/sidebarRight/quickToggles/androidStyle/AndroidQuickToggleButton.qml").read_text(encoding="utf-8")
    assert "buttonHovered" not in and_btn_src, "AndroidQuickToggleButton must use GroupButton's root.hovered, not undefined root.buttonHovered"
    assert "mouseArea.containsMouse" not in and_btn_src, "AndroidQuickToggleButton must not rely on unhovered mouseArea.containsMouse"
    for warp_rel in (
        "modules/sidebarRight/quickToggles/classicStyle/CloudflareWarp.qml",
        "modules/sidebarRight/quickToggles/androidStyle/AndroidCloudflareWarpToggle.qml",
        "modules/common/models/quickToggles/CloudflareWarpToggle.qml",
    ):
        wsrc = (ROOT / warp_rel).read_text(encoding="utf-8")
        assert 'test -x "$1" || exit 127; "$1" status 2>&1' in wsrc and "exitCode === 127" in wsrc, (
            f"{warp_rel} must guard missing warp-cli with exit 127 and capture stderr (2>&1)"
        )

    # 5. AbyssLayout.js + AbyssLayoutPresets.js per-module cavaStyle unit tests in Node.js
    js_test = (
        re.sub(r"^\.pragma\s+library\s*$", "", (ROOT / "modules/abyss/looks/AbyssLayout.js").read_text(encoding="utf-8"), flags=re.MULTILINE)
        + "\nconst LayoutHelper = { normalize, checkedBatch, saveProfile, resolve, cavaStyles, normalizeCavaStyle };\n"
        + "(function() {\n"
        + re.sub(r"^\.pragma\s+library\s*$", "", (ROOT / "modules/abyss/looks/AbyssLayoutPresets.js").read_text(encoding="utf-8"), flags=re.MULTILINE)
        + "\nglobalThis.PresetsHelper = { capturePreset, normalizePreset };\n})();\n"
        + r"""
const assert = require('node:assert/strict');

// Legacy Cava placement without cavaStyle normalizes cleanly with zero key drift
const legacy = [
    { id: 'cava-top', kind: 'cava', edge: 'top', position: 0.3 },
    { id: 'cava-btm', kind: 'cava', edge: 'bottom', position: 0.7 },
    { id: 'clk', kind: 'clock', edge: 'top', position: 0.5 }
];
const legacySnap = JSON.stringify(legacy);
const norm = normalize(legacy, 'top');
assert.equal(JSON.stringify(legacy), legacySnap, 'legacy placements must not be mutated');
assert.equal(norm[0].cavaStyle, undefined, 'default bars omits cavaStyle key');
assert.equal(norm[1].cavaStyle, undefined, 'second cava stays default bars');
assert.equal(norm[2].cavaStyle, undefined, 'non-cava never gets cavaStyle');

// Individual style update changes ONLY selected cava-top, leaving cava-btm untouched
const opts = { edgeThickness: 16, gap: 8 };
const r1 = checkedBatch(norm, ['cava-top'], 'cavaStyle', 'line', 1920, 1080, opts, 1);
assert.equal(r1.rejected, '', 'cavaStyle line should succeed');
assert.equal(r1.placements.find(p => p.id === 'cava-top').cavaStyle, 'line');
assert.equal(r1.placements.find(p => p.id === 'cava-btm').cavaStyle, undefined, 'unselected cava-btm must remain bars');

// Independent second Cava update to wave leaves first Cava on line
const r2 = checkedBatch(r1.placements, ['cava-btm'], 'cavaStyle', 'wave', 1920, 1080, opts, 1);
assert.equal(r2.rejected, '');
assert.equal(r2.placements.find(p => p.id === 'cava-top').cavaStyle, 'line');
assert.equal(r2.placements.find(p => p.id === 'cava-btm').cavaStyle, 'wave');

// Locked Cava module still allows visual style change
const lockedCava = checkedBatch(r2.placements, ['cava-top'], 'locked', true, 1920, 1080, opts, 1);
assert.equal(lockedCava.rejected, '');
const rLocked = checkedBatch(lockedCava.placements, ['cava-top'], 'cavaStyle', 'ribbon', 1920, 1080, opts, 1);
assert.equal(rLocked.rejected, '', 'locked cava must allow style switching');
assert.equal(rLocked.placements.find(p => p.id === 'cava-top').cavaStyle, 'ribbon');

// Returning to default 'bars' omits cavaStyle cleanly
const rBars = checkedBatch(rLocked.placements, ['cava-top'], 'cavaStyle', 'bars', 1920, 1080, opts, 1);
assert.equal(rBars.rejected, '');
assert.equal(rBars.placements.find(p => p.id === 'cava-top').cavaStyle, undefined);
assert.equal(rBars.placements.find(p => p.id === 'cava-btm').cavaStyle, 'wave');

// Non-cava and invalid style rejected cleanly
const rNonCava = checkedBatch(r2.placements, ['clk'], 'cavaStyle', 'line', 1920, 1080, opts, 1);
assert.ok(rNonCava.rejected.length > 0, 'non-cava module must reject cavaStyle');
const rMixed = checkedBatch(r2.placements, ['cava-top', 'clk'], 'cavaStyle', 'dots', 1920, 1080, opts, 1);
assert.ok(rMixed.rejected.length > 0, 'mixed selection with non-cava must reject cavaStyle');
const rInvalid = checkedBatch(r2.placements, ['cava-top'], 'cavaStyle', 'fireworks', 1920, 1080, opts, 1);
assert.ok(rInvalid.rejected.length > 0, 'invalid cavaStyle must be rejected');

// Non-geometric cavaStyle change succeeds even when layout is tight/overfull
const overfull = normalize([
    { id: 'cava-o', kind: 'cava', edge: 'top', position: 0.2 },
    { id: 'm1', kind: 'activeWindow', edge: 'top', position: 0.4 },
    { id: 'm2', kind: 'media', edge: 'top', position: 0.6 },
    { id: 'm3', kind: 'dock', edge: 'top', position: 0.8 },
], 'top');
const rTight = checkedBatch(overfull, ['cava-o'], 'cavaStyle', 'wave', 360, 240, opts, 1);
assert.equal(rTight.rejected, '', 'cavaStyle must never be blocked by unrelated tight-edge geometry conflicts');
assert.equal(rTight.placements.find(p => p.id === 'cava-o').cavaStyle, 'wave');

// Per-output & global saveProfile -> resolve roundtrip preserves independent cavaStyle values
const savedPerOut = saveProfile({}, 'DP-1', r2.placements, 8, true);
const relPerOut = resolve({ outputLayouts: savedPerOut['abyss.modules.outputLayouts'] }, 'DP-1', []);
assert.equal(relPerOut.find(p => p.id === 'cava-top').cavaStyle, 'line');
assert.equal(relPerOut.find(p => p.id === 'cava-btm').cavaStyle, 'wave');

const savedGlobal = saveProfile({}, 'DP-1', r2.placements, 8, false);
const relGlobal = resolve({
    configured: savedGlobal['abyss.modules.configured'],
    placements: savedGlobal['abyss.modules.placements'],
    outputLayouts: savedGlobal['abyss.modules.outputLayouts']
}, 'HDMI-A-1', []);
assert.equal(relGlobal.find(p => p.id === 'cava-top').cavaStyle, 'line');
assert.equal(relGlobal.find(p => p.id === 'cava-btm').cavaStyle, 'wave');

// Presets roundtrip preserves per-module cavaStyle
const preset = globalThis.PresetsHelper.capturePreset('Dual Cava', { draft: r2.placements }, LayoutHelper);
const normPreset = globalThis.PresetsHelper.normalizePreset(preset, LayoutHelper);
assert.equal(normPreset.modules.placements.find(p => p.id === 'cava-top').cavaStyle, 'line');
assert.equal(normPreset.modules.placements.find(p => p.id === 'cava-btm').cavaStyle, 'wave');

console.log('PER_MODULE_CAVA_JS_PASS');
"""
    )
    subprocess.run(["node"], input=js_test, text=True, check=True, timeout=15)
    print("POLISH_STATIC_AND_JS_PASS")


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


QML_TEST = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.bar
import qs.modules.dashboard
import qs.modules.sidebarRight
import qs.modules.sidebarRight.quickToggles.classicStyle
import qs.modules.abyss
import qs.modules.abyss.bar
import "modules/abyss/looks/AbyssLayout.js" as Layout

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    Window {
        id: win
        visible: true
        width: 1280
        height: 820
        color: "#11161d"

        // 1. Pacman Workspaces (straight + corner-wrap)
        Workspaces {
            id: ws
            x: 10
            y: 10
        }

        AbyssCornerWrapContent {
            id: cwWs
            x: 10
            y: 60
            width: 150
            height: 150
            kind: "workspaces"
            outputName: ""
            wrapCorner: "topLeft"
        }

        // 2 & 3. CompactSidebarRightContent mounted inside a closed-at-boot host
        // (matching real AbyssBodyHost lifecycle where panel starts visible: false)
        Item {
            id: compactSbHost
            x: 200
            y: 10
            width: 440
            height: 760
            visible: false

            Rectangle {
                anchors.fill: parent
                color: Appearance.colors.colLayer0Base
            }

            CompactSidebarRightContent {
                id: compactSb
                anchors.fill: parent
                sidebarWidth: width
                panelVisible: compactSbHost.visible
                externalConnectedSurface: true
            }
        }

        // 2b. Interactive pointer harness for QuickToggleButton (hover / left / right / long-press)
        Item {
            id: qtInteractHost
            x: 660
            y: 660
            width: 240
            height: 90
            visible: true
            z: 50
            property int leftClicks: 0
            property int rightClicks: 0

            QuickToggleButton {
                id: qtInteractBtn
                x: 10
                y: 10
                width: 90
                height: 54
                abyssTile: true
                tileLabel: "Night"
                buttonIcon: "bedtime"
                toggled: false
                onClicked: qtInteractHost.leftClicks++
                altAction: () => { qtInteractHost.rightClicks++ }
                StyledToolTip {
                    id: qtInteractTip
                    text: "Night Light | Right-click for settings"
                }
            }
        }

        // 2c. Closed-at-boot Android Quick Toggles sidebar host
        Loader {
            id: androidBootHost
            x: 200
            y: 10
            width: 460
            height: 760
            active: false
            visible: false
            sourceComponent: Item {
                anchors.fill: parent
                Rectangle {
                    anchors.fill: parent
                    color: Appearance.colors.colLayer0Base
                }
                CompactSidebarRightContent {
                    id: androidBootSb
                    objectName: "androidBootCompactSb"
                    anchors.fill: parent
                    sidebarWidth: width
                    panelVisible: androidBootHost.visible
                    externalConnectedSurface: true
                }
            }
        }

        // 4. DashboardHeader
        DashboardHeader {
            id: dashHeader
            x: 660
            y: 10
            width: 580
            pageCount: 3
            pageIds: ["dashboard", "music", "weeklyPlanner"]
            showActions: true
        }

        // 5. Dual Cava + Corner-Wrap Cava inside AbyssBar + AbyssEdgeEditor
        Item {
            id: abyssStage
            x: 0
            y: 0
            width: 1280
            height: 720
            visible: true

            AbyssSurfaceController {
                id: liquidCtrl
                outputWidth: abyssStage.width
                outputHeight: abyssStage.height
                presentationItem: abyssStage
            }

            AbyssBar {
                id: abyssBar
                anchors.fill: parent
                outputName: "OFFSCREEN-1"
                edge: "top"
                deferModules: !Config.ready
                editing: edgeEditor.visible
                liquidController: liquidCtrl
                draftPlacements: edgeEditor.visible ? edgeEditor.draft : null
            }

            AbyssEdgeEditor {
                id: edgeEditor
                anchors.fill: parent
                visible: false
                outputName: "OFFSCREEN-1"
                moduleLayer: abyssBar
                controller: liquidCtrl
            }
        }
    }

    TestCase {
        id: test
        when: false
        optional: true
        property int checks: 0

        function check(cond, msg) {
            checks++
            if (!cond) throw new Error(msg)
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

        function collectByName(item, name, out) {
            if (!item) return out
            if (item.objectName === name) out.push(item)
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; ++i)
                collectByName(kids[i], name, out)
            return out
        }

        function collectMaterialIcons(item, out) {
            if (!item) return out
            if (item.visible && typeof item.text === "string" && typeof item.iconSize === "number")
                out.push(item.text)
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; ++i)
                collectMaterialIcons(kids[i], out)
            return out
        }

        function setMockNiriState(activeIdx, occupiedSlotIndices) {
            const outName = ws.screenName
            const list = []
            const wins = []
            for (let i = 0; i < 5; ++i) {
                const wsId = 100 + i
                list.push({ id: wsId, idx: i + 1, name: "", output: outName, is_active: i === activeIdx })
                if (occupiedSlotIndices.includes(i))
                    wins.push({ id: 1000 + i, workspace_id: wsId, is_focused: i === activeIdx, app_id: "kitty" })
            }
            NiriService.allWorkspaces = list
            NiriService.currentOutputWorkspaces = list
            NiriService.windows = wins
            ws.doUpdateWorkspaceOccupied()
        }

        function run() {
            try {
                tryCompare(Config, "ready", true, 5000)
                CompositorService.isNiri = true
                Config.setNestedValues({
                    "panelFamily": "abyss",
                    "bar.workspaces.style": "pacman",
                    "bar.workspaces.scrollBehavior": "workspace",
                    "sidebar.quickToggles.style": "classic",
                    "performance.reduceAnimations": false,
                    "performance.lowPower": false
                })

                // ── 1. PACMAN EATING GHOST WORKSPACES (STRAIGHT + CORNER-WRAP) ──
                setMockNiriState(0, [0, 2, 4])
                const pacLoader = findByName(ws, "pacmanStripLoader")
                tryVerify(() => pacLoader && pacLoader.active && pacLoader.item !== null, 3000)
                const strip = pacLoader.item
                tryVerify(() => strip._readyForMotion === true, 1500)
                const cwRoot = findByName(cwWs, "cornerWrapWorkspacesRoot")
                check(cwRoot !== null && cwRoot.pacmanMode === true, "cornerWrapWorkspacesRoot missing")

                // Move 0 -> 4 passing over intermediate Ghost 2 AND landing on occupied Ghost 4
                const beforeEat = strip._eatenGhostCount
                const cwBeforeEat = cwRoot._eatenGhostCount
                const pacActor = findByName(strip, "pacmanActor")
                const g2 = findByName(strip, "pacmanGhost_2")
                const g4 = findByName(strip, "pacmanGhost_4")
                const fx2 = findByName(strip, "pacmanEatFx_2")
                const fx4 = findByName(strip, "pacmanEatFx_4")
                const cwFx2 = findByName(cwWs, "cornerWrapEatFx_2")
                const cwFx4 = findByName(cwWs, "cornerWrapEatFx_4")
                check(pacActor !== null && fx2 !== null && fx4 !== null && cwFx2 !== null && cwFx4 !== null,
                    "Pacman actor or eat FX overlays missing")
                check(fx2.z > pacActor.z && fx4.z > pacActor.z,
                    "Eat FX overlay must stack ABOVE pacmanActor (fx.z=" + fx4.z + " vs pac.z=" + pacActor.z + ")")
                check(cwFx2.z > 3 && cwFx4.z > 3,
                    "Corner-wrap eat FX overlay must stack ABOVE wsNode active z:3 (got " + cwFx4.z + ")")

                setMockNiriState(4, [0, 2, 4])
                tryVerify(() => strip.clampedActiveSlot === 4, 1500)
                // Immediately after switch starts (while Pacman is still approaching slot 4),
                // destination Ghost 4 must stay visible & frightened rather than vanishing prematurely!
                check(g4 && g4.visible === true,
                    "Destination Ghost 4 must stay visible & frightened while Pacman approaches it")
                // Corner-wrap Pacman must transit smoothly along the corner spine rather than teleporting
                check(cwRoot._pacTransitActive === true,
                    "Corner-wrap Pacman must animate smoothly along the corner spine on switch")

                // Both Ghost 2 and Ghost 4 should get eaten during transit (straight + corner-wrap)
                tryVerify(() => strip._eatenGhostCount >= beforeEat + 2, 2000)
                tryVerify(() => cwRoot._eatenGhostCount >= cwBeforeEat + 2, 2000)

                check(g2 && g2.visible === true && g2.opacity === 1, "Intermediate Ghost 2 must keep visible=true & opacity=1 while eaten")
                check(g4 && g4.visible === false, "Active destination slot 4 must hide pacmanGhost_4 once eaten")

                // Wait for eaten ghosts to respawn cleanly back to normal
                const body2 = findByName(strip, "pacmanGhostBody_2")
                check(body2 !== null, "pacmanGhostBody_2 missing")
                tryVerify(() => fx2.visible === false && fx4.visible === false && body2.opacity > 0.95, 2000)

                // Mid-flight reversal test: start 0 -> 4, immediately reverse 4 -> 0 before Pacman reaches slots 2 & 3 ->
                // slots 2 & 3 must NOT be falsely eaten remotely!
                setMockNiriState(0, [0, 2, 3, 4])
                tryVerify(() => strip.clampedActiveSlot === 0, 1500)
                tryVerify(() => Math.abs(pacActor.liveCenterAlong - strip.slotCenterAxis(0)) < 2.0, 1500)
                tryVerify(() => !fx2.visible && !fx4.visible, 1500)
                const beforeRev = strip._eatenGhostCount
                setMockNiriState(4, [0, 2, 3, 4])
                tryVerify(() => strip.clampedActiveSlot === 4, 500)
                // Reverse while Pacman is still near slot 0 (before reaching slot 2)
                setMockNiriState(0, [0, 2, 3, 4])
                tryVerify(() => strip.clampedActiveSlot === 0, 500)
                wait(320)
                check(strip._eatenGhostCount <= beforeRev + 1,
                    "Mid-flight reversal near slot 0 must NOT remotely eat unreached ghosts 2, 3, 4 (delta=" + (strip._eatenGhostCount - beforeRev) + ")")

                // Move 4 -> 1 (passes over Ghost 2, lands on empty Pellet 1 -> eats ONLY Ghost 2)
                setMockNiriState(4, [0, 2, 4])
                tryVerify(() => strip.clampedActiveSlot === 4, 1500)
                tryVerify(() => Math.abs(pacActor.liveCenterAlong - strip.slotCenterAxis(4)) < 2.0, 1500)
                tryVerify(() => !fx2.visible && !fx4.visible, 2000)
                const countBeforeEmptyDest = strip._eatenGhostCount
                setMockNiriState(1, [0, 2, 4])
                tryVerify(() => strip.clampedActiveSlot === 1, 1500)
                tryVerify(() => strip._eatenGhostCount === countBeforeEmptyDest + 1, 1500)
                wait(320)
                check(strip._eatenGhostCount === countBeforeEmptyDest + 1,
                    "Landing on empty pellet 1 must eat only intermediate Ghost 2, got delta=" + (strip._eatenGhostCount - countBeforeEmptyDest))

                // Rapid back-and-forth transit 1 -> 4 -> 0 resets & retriggers cleanly; showNumbers immediately clears FX
                setMockNiriState(4, [0, 2, 4])
                tryVerify(() => strip.clampedActiveSlot === 4, 1500)
                ws.showNumbers = true
                tryVerify(() => fx2.visible === false && fx4.visible === false && body2.opacity > 0.9, 1500)
                ws.showNumbers = false
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => strip.clampedActiveSlot === 0, 1500)

                // ── 2 & 3. RIGHT SIDEBAR MODERN ABYSS QUICK TOGGLES + SOLE REORDER RAIL BUTTON ──
                // First assert zero visibility deadlock while host starts CLOSED (AbyssBodyHost boot state)
                const grid = findByName(compactSb, "compactAbyssQuickTogglesGrid")
                check(grid !== null, "compactAbyssQuickTogglesGrid missing while closed")
                check(grid.visibleToggleCount >= 6,
                    "Closed-at-boot visibleToggleCount must stay >= 6 (not 0 deadlock), got " + grid.visibleToggleCount)
                check(grid.columns >= 3,
                    "Closed-at-boot grid.columns must stay >= 3 (not 1-col collapse), got " + grid.columns)
                check(grid.implicitHeight <= 130,
                    "Closed-at-boot grid.implicitHeight must stay compact <= 130 (not 318px blank void), got " + grid.implicitHeight)

                // Now open the host (simulating user opening Right Sidebar) and verify live visibility!
                compactSbHost.visible = true
                wait(80)
                check(grid.visible === true, "compactAbyssQuickTogglesGrid deadlocked invisible after opening from closed state")
                check(grid.height >= 90 && grid.height <= 130,
                    "Opened grid height unexpected (expected 90..130, got " + grid.height + ")")

                // Close & reopen host repeatedly — must NEVER deadlock
                compactSbHost.visible = false
                wait(40)
                compactSbHost.visible = true
                wait(60)
                check(grid.visible === true && grid.columns >= 3 && grid.height <= 130,
                    "Grid deadlocked after close/reopen: vis=" + grid.visible + " cols=" + grid.columns + " h=" + grid.height)

                const reorderBtn = findByName(compactSb, "compactSidebarReorderAction")
                check(reorderBtn !== null && reorderBtn.visible, "compactSidebarReorderAction missing")
                const railItem = reorderBtn.parent.parent // leftRail
                const railIcons = collectMaterialIcons(railItem, [])
                check(railIcons.includes("reorder"), "Rail must show reorder icon, got " + JSON.stringify(railIcons))
                for (const banned of ["restart_alt", "settings", "power_settings_new", "view_agenda"]) {
                    check(!railIcons.includes(banned), "Right Sidebar rail must NOT contain " + banned + ", got " + JSON.stringify(railIcons))
                }

                // Clicking Reorder while on a non-Controls section automatically switches to Controls (0);
                // switching away from Controls auto-exits layoutEditMode cleanly AND must not deadlock Quick Toggles!
                if (compactSb.sections.length > 1) {
                    compactSb.activeSection = 1
                    wait(120)
                    mouseClick(reorderBtn, reorderBtn.width * 0.5, reorderBtn.height * 0.5)
                    wait(80)
                    check(compactSb.activeSection === 0 && compactSb.layoutEditMode === true,
                        "Clicking Reorder from section 1 must switch to Controls (0) and enable layoutEditMode")
                    check(grid.visible === true && grid.height <= 130,
                        "Quick Toggles grid deadlocked after switching back from section 1")
                    compactSb.activeSection = 1
                    wait(120)
                    check(compactSb.layoutEditMode === false,
                        "Switching away from Controls must automatically exit layoutEditMode")
                    compactSb.activeSection = 0
                    wait(80)
                    check(grid.visible === true && grid.columns >= 3 && grid.height <= 130,
                        "Quick Toggles grid deadlocked after tab roundtrip")
                }

                // Toggle layoutEditMode and verify icon flips reorder -> check, then resets on sidebar close
                compactSb.layoutEditMode = true
                wait(40)
                const railIconsEditing = collectMaterialIcons(railItem, [])
                check(railIconsEditing.includes("check"), "Reorder button should flip to check when layoutEditMode is active")
                GlobalStates.sidebarRightOpen = true
                wait(20)
                GlobalStates.sidebarRightOpen = false
                tryVerify(() => compactSb.layoutEditMode === false, 1000)

                // Verify modern adaptive Abyss Quick Toggles grid across min(360), default(440), max(900) widths
                check(grid !== null && grid.visible, "compactAbyssQuickTogglesGrid missing")
                const expectedCols = grid.visibleToggleCount <= 4
                    ? Math.max(1, grid.visibleToggleCount)
                    : ((grid.visibleToggleCount === 5 || grid.visibleToggleCount === 6) ? 3 : 4)
                check(grid.columns === expectedCols,
                    "Quick Toggles grid columns mismatch: visible=" + grid.visibleToggleCount + " cols=" + grid.columns + " expected=" + expectedCols)

                const toggleIds = [
                    "compactToggleDarkMode",
                    "compactToggleDnd",
                    "compactToggleNightLight",
                    "compactToggleGameMode",
                    "compactToggleIdleInhibitor",
                    "compactToggleHotspot"
                ]
                const altActionIds = ["compactToggleNightLight", "compactToggleHotspot"]
                const nonAltIds = ["compactToggleDarkMode", "compactToggleDnd", "compactToggleGameMode", "compactToggleIdleInhibitor"]

                for (const w of [360, 440, 900]) {
                    compactSbHost.width = w
                    wait(60)
                    const widths = []
                    for (const tid of toggleIds) {
                        const btn = findByName(grid, tid)
                        check(btn !== null && btn.visible, `Missing visible toggle ${tid} at width=${w}`)
                        check(btn.abyssTile === true, `${tid} must enable abyssTile`)
                        check(btn.selectionOutlineWidth === 0, `${tid} must be borderless Abyss Panel Style`)
                        check(btn.buttonRadius === 14, `${tid} must have uniform Abyss radius 14, got ${btn.buttonRadius}`)
                        check(btn.width >= 48 && btn.height >= 46 && btn.x >= -0.5 && (btn.x + btn.width) <= grid.width + 1.0,
                            `${tid} clipped or collapsed at width=${w}: x=${btn.x} w=${btn.width} h=${btn.height} gridW=${grid.width}`)
                        widths.push(btn.width)
                        const dot = findByName(btn, "abyssToggleAltDot")
                        if (altActionIds.includes(tid))
                            check(dot && dot.visible === true, `${tid} with altAction must show subtle corner dot`)
                        if (nonAltIds.includes(tid))
                            check(dot && dot.visible === false, `${tid} without altAction must hide corner dot`)
                    }
                    const minW = Math.min(...widths)
                    const maxW = Math.max(...widths)
                    check(maxW - minW <= 2.5, `All Abyss quick toggle tiles must have equal width at ${w}: min=${minW} max=${maxW}`)
                }
                // Also verify 8-visible case switches dynamically to 4 columns with equal widths even at min width 360
                const warpBtn = findByName(grid, "compactToggleWarp")
                const eeBtn = findByName(grid, "compactToggleEasyEffects")
                if (warpBtn && eeBtn) {
                    const prevWarpAvail = warpBtn.warpAvailable
                    const prevEeAvail = eeBtn.tileAvailable
                    warpBtn.warpAvailable = true
                    eeBtn.tileAvailable = true
                    compactSbHost.width = 360
                    wait(60)
                    check(grid.visibleToggleCount === 8 && grid.columns === 4,
                        "8 visible toggles must pack cleanly into 4x2 grid, got count=" + grid.visibleToggleCount + " cols=" + grid.columns)
                    check(warpBtn.visible === true && warpBtn.width >= 54 && (warpBtn.x + warpBtn.width) <= grid.width + 1.0,
                        "WARP tile clipped at min width 360 in 4x2 grid: w=" + warpBtn.width + " gridW=" + grid.width)
                    warpBtn.warpAvailable = prevWarpAvail
                    eeBtn.tileAvailable = prevEeAvail
                }
                compactSbHost.width = 440

                // Interactive pointer verification on QuickToggleButton (hover + tooltip + left + right + long-press)
                mouseMove(qtInteractBtn, qtInteractBtn.width * 0.5, qtInteractBtn.height * 0.5)
                wait(60)
                check(qtInteractBtn.hovered === true, "Hovering QuickToggleButton must set hovered=true")
                check(qtInteractTip.parentHoverState === true && qtInteractTip.internalVisibleCondition === true,
                    "Hovering QuickToggleButton must activate StyledToolTip")
                qtInteractHost.leftClicks = 0
                qtInteractHost.rightClicks = 0
                mouseClick(qtInteractBtn, qtInteractBtn.width * 0.5, qtInteractBtn.height * 0.5, Qt.LeftButton)
                wait(40)
                check(qtInteractHost.leftClicks === 1 && qtInteractHost.rightClicks === 0,
                    "Left-click must fire clicked once only: L=" + qtInteractHost.leftClicks + " R=" + qtInteractHost.rightClicks)
                qtInteractHost.leftClicks = 0
                qtInteractHost.rightClicks = 0
                mouseClick(qtInteractBtn, qtInteractBtn.width * 0.5, qtInteractBtn.height * 0.5, Qt.RightButton)
                wait(40)
                check(qtInteractHost.leftClicks === 0 && qtInteractHost.rightClicks === 1,
                    "Right-click must fire altAction once only: L=" + qtInteractHost.leftClicks + " R=" + qtInteractHost.rightClicks)
                qtInteractHost.leftClicks = 0
                qtInteractHost.rightClicks = 0
                mousePress(qtInteractBtn, qtInteractBtn.width * 0.5, qtInteractBtn.height * 0.5, Qt.LeftButton)
                wait(580)
                mouseRelease(qtInteractBtn, qtInteractBtn.width * 0.5, qtInteractBtn.height * 0.5, Qt.LeftButton)
                wait(40)
                check(qtInteractHost.leftClicks === 0 && qtInteractHost.rightClicks === 1,
                    "Long-press must fire altAction and suppress clicked: L=" + qtInteractHost.leftClicks + " R=" + qtInteractHost.rightClicks)
                qtInteractHost.visible = false

                // Right-click on Night Light tile inside CompactSidebarRightContent opens NightLightDialog
                const nlTile = findByName(grid, "compactToggleNightLight")
                compactSb.showNightLightDialog = false
                mouseClick(nlTile, nlTile.width * 0.5, nlTile.height * 0.5, Qt.RightButton)
                wait(60)
                check(compactSb.showNightLightDialog === true, "Right-clicking Night Light tile must open NightLightDialog")
                compactSb.showNightLightDialog = false
                wait(40)

                // Verify GameMode auto-detect indicator dot meets >= 4.5 contrast when toggled ON
                const gmTile = findByName(grid, "compactToggleGameMode")
                const gmDot = findByName(gmTile, "gameModeAutoDot")
                check(gmDot !== null, "gameModeAutoDot missing in GameMode toggle")
                const prevGmToggled = gmTile.toggled
                gmTile.toggled = true
                wait(30)
                const gmDotRatio = ColorUtils.contrastRatio(gmDot.color, gmTile.colBackgroundToggled)
                check(gmDotRatio >= 4.5, "GameMode auto-detect dot unreadable on toggled background: " + gmDotRatio)
                gmTile.toggled = prevGmToggled

                // Verify Dark Mode tile pairs Moon icon with Dark and Sun icon with Light,
                // and verify strict WCAG >= 5.0 contrast across REAL Dark, REAL Light, and Mid-Tone palettes
                const darkBtn = findByName(grid, "compactToggleDarkMode")
                const dndBtn = findByName(grid, "compactToggleDnd")
                const dndLabel = findByName(dndBtn, "abyssToggleTileLabel")
                check(dndLabel !== null && dndLabel.opacity === 1.0, "Abyss tile label must be opaque solid color")
                const realDarkPalette = JSON.stringify({
                    background: "#0A0F0F", surface: "#0A0F0F", surface_container_low: "#0E1515",
                    surface_container: "#131B1B", surface_container_high: "#192121", surface_container_highest: "#1D2828",
                    on_background: "#DCE8E7", on_surface: "#DCE8E7", on_surface_variant: "#A2ADAD",
                    primary: "#80D4D6", on_primary: "#0C4849", primary_container: "#255A5B", on_primary_container: "#B8EDEE",
                    secondary: "#B0CCCC", on_secondary: "#2B4445", secondary_container: "#274040", on_secondary_container: "#A9C4C5",
                    outline: "#6D7877", outline_variant: "#3F4A4A", error: "#FA746F", on_error: "#490006"
                })
                const realLightPalette = JSON.stringify({
                    background: "#F4FAF9", surface: "#F4FAF9", surface_container_low: "#EEF5F4",
                    surface_container: "#E9EFEE", surface_container_high: "#E3E9E9", surface_container_highest: "#DDE4E3",
                    on_background: "#161D1D", on_surface: "#161D1D", on_surface_variant: "#3F4949",
                    primary: "#00696C", on_primary: "#FFFFFF", primary_container: "#9CF0F4", on_primary_container: "#002021",
                    secondary: "#4A6364", on_secondary: "#FFFFFF", secondary_container: "#CCE8E8", on_secondary_container: "#051F20",
                    outline: "#6F7979", outline_variant: "#BEC9C8", error: "#BA1A1A", on_error: "#FFFFFF"
                })
                const midTonePalette = JSON.stringify({
                    background: "#0A0F0F", surface: "#0A0F0F", surface_container_low: "#0E1515",
                    surface_container: "#131B1B", surface_container_high: "#192121", surface_container_highest: "#1D2828",
                    on_background: "#DCE8E7", on_surface: "#DCE8E7", on_surface_variant: "#A2ADAD",
                    primary: "#80D4D6", on_primary: "#0C4849", primary_container: "#337D7F", on_primary_container: "#E2FCFC",
                    secondary: "#B0CCCC", on_secondary: "#2B4445", secondary_container: "#274040", on_secondary_container: "#A9C4C5",
                    outline: "#6D7877", outline_variant: "#3F4A4A", error: "#FA746F", on_error: "#490006"
                })
                const palettes = [
                    ["dark", true, realDarkPalette],
                    ["light", false, realLightPalette],
                    ["midTone", true, midTonePalette]
                ]
                for (const [pname, expectDark, pjson] of palettes) {
                    MaterialThemeLoader.applyColors(pjson)
                    Notifications.silent = false
                    wait(50)
                    check(darkBtn.buttonIcon === (expectDark ? "dark_mode" : "light_mode"),
                        `palette=${pname} Dark Mode tile icon mismatch: got ${darkBtn.buttonIcon}`)
                    const idleIconRatio = ColorUtils.contrastRatio(dndBtn.colBackground, dndBtn.effectiveGlyphColor)
                    const idleLabelRatio = ColorUtils.contrastRatio(dndBtn.colBackground, dndBtn.effectiveLabelColor)
                    check(idleIconRatio >= 5.0, `palette=${pname} idle icon contrast < 5.0: ${idleIconRatio}`)
                    check(idleLabelRatio >= 5.0, `palette=${pname} idle label contrast < 5.0: ${idleLabelRatio}`)
                    if (expectDark) {
                        check(idleLabelRatio >= 7.0, `palette=${pname} idle label washed out (inverted mix?): ${idleLabelRatio}`)
                    }
                    Notifications.silent = true
                    wait(50)
                    check(dndBtn.toggled === true, "DND tile must reflect Notifications.silent")
                    const actIconRatio = ColorUtils.contrastRatio(dndBtn.colBackgroundToggled, dndBtn.effectiveGlyphColor)
                    const actLabelRatio = ColorUtils.contrastRatio(dndBtn.colBackgroundToggled, dndBtn.effectiveLabelColor)
                    check(actIconRatio >= 5.0, `palette=${pname} active icon contrast < 5.0: ${actIconRatio}`)
                    check(actLabelRatio >= 5.0, `palette=${pname} active label contrast < 5.0: ${actLabelRatio}`)
                    dndBtn.down = true
                    wait(30)
                    const actDownRatio = ColorUtils.contrastRatio(dndBtn.colBackgroundToggledActive, dndBtn.effectiveGlyphColor)
                    check(actDownRatio >= 5.0, `palette=${pname} active+down icon contrast < 5.0: ${actDownRatio}`)
                    dndBtn.down = false
                }
                MaterialThemeLoader.applyColors(realDarkPalette)
                Notifications.silent = false

                // Verify Android quick toggles style starting CLOSED AT BOOT recovers cleanly with zero clipping across 360/460/900
                // and meets >= 5.0 WCAG contrast on dark, light, and mid-tone palettes
                Config.setNestedValue("sidebar.quickToggles.style", "android")
                wait(40)
                androidBootHost.active = true
                wait(80)
                androidBootHost.visible = true
                wait(120)
                function findByTypePrefix(item, prefix) {
                    if (!item) return null
                    if (item.toString().startsWith(prefix)) return item
                    const kids = item.children ?? []
                    for (let i = 0; i < kids.length; ++i) {
                        const hit = findByTypePrefix(kids[i], prefix)
                        if (hit) return hit
                    }
                    return null
                }
                function findAndroidToggleBtn(item) {
                    if (!item) return null
                    if (item.colIcon !== undefined && item.baseCellWidth !== undefined) return item
                    const kids = item.children ?? []
                    for (let i = 0; i < kids.length; ++i) {
                        const hit = findAndroidToggleBtn(kids[i])
                        if (hit) return hit
                    }
                    return null
                }
                const androidSb = findByName(androidBootHost.item, "androidBootCompactSb")
                const androidPanel = findByTypePrefix(androidSb, "AndroidQuickPanel")
                const ctrlCard = findByTypePrefix(androidSb, "ControlsCard")
                check(androidPanel !== null && ctrlCard !== null, "AndroidQuickPanel or ControlsCard missing in closed-at-boot android style")
                tryVerify(() => androidPanel.visible && androidPanel.height >= 56 && androidPanel.baseCellWidth > 40, 1500)
                for (const aw of [360, 460, 900]) {
                    androidBootHost.width = aw
                    wait(80)
                    const aRow = findByTypePrefix(androidPanel, "ButtonGroup")
                    check(aRow !== null && aRow.width > 0 && aRow.width <= androidPanel.width - androidPanel.padding * 2 + 1.0,
                        `AndroidQuickPanel row clipped at w=${aw}: rowW=${aRow?.width ?? -1} maxW=${androidPanel.width - androidPanel.padding * 2}`)
                    const ctrlRow = ctrlCard.children[0]
                    check(ctrlRow !== null, "ControlsCard RowLayout missing")
                    for (let ci = 0; ci < ctrlRow.children.length; ++ci) {
                        const ch = ctrlRow.children[ci]
                        if (ch.visible && ch.width >= 16) {
                            const rightEdge = ctrlRow.x + ch.x + ch.width
                            check(ctrlRow.x + ch.x >= -0.5 && rightEdge <= ctrlCard.width + 1.0,
                                `ControlsCard button clipped at w=${aw}: x=${ctrlRow.x + ch.x} right=${rightEdge} cardW=${ctrlCard.width}`)
                        }
                    }
                }
                const sampleAndBtn = findAndroidToggleBtn(androidPanel)
                check(sampleAndBtn !== null, "Sample AndroidQuickToggleButton missing")
                for (const [pname, _dm, pjson] of palettes) {
                    MaterialThemeLoader.applyColors(pjson)
                    wait(40)
                    const prevAndT = sampleAndBtn.toggled
                    for (const tog of [false, true]) {
                        sampleAndBtn.toggled = tog
                        wait(30)
                        const effBg = ColorUtils.compositeOver(sampleAndBtn.color, Appearance.colors.colLayer0Base)
                        const ratio = ColorUtils.contrastRatio(sampleAndBtn.colIcon, effBg)
                        check(ratio >= 5.0, `Android toggle palette=${pname} toggled=${tog} contrast < 5.0: ${ratio}`)
                    }
                    sampleAndBtn.toggled = prevAndT
                }
                MaterialThemeLoader.applyColors(realDarkPalette)
                androidBootHost.visible = false
                androidBootHost.active = false

                Config.setNestedValue("sidebar.quickToggles.style", "classic")
                wait(80)
                const gridAfterStyleSwitch = findByName(compactSb, "compactAbyssQuickTogglesGrid")
                check(gridAfterStyleSwitch !== null && gridAfterStyleSwitch.visible && gridAfterStyleSwitch.height <= 130,
                    "Classic Quick Toggles grid failed to restore after android->classic switch")

                // Verify disabling & re-enabling configurable toggles dynamically adapts columns and recovers cleanly
                Config.setNestedValues({
                    "sidebar.widgets.controlsCard.showDarkMode": false,
                    "sidebar.widgets.controlsCard.showDnd": false,
                    "sidebar.widgets.controlsCard.showNightLight": false,
                    "sidebar.widgets.controlsCard.showGameMode": false
                })
                wait(60)
                const reducedCount = gridAfterStyleSwitch.visibleToggleCount
                check(reducedCount >= 2 && reducedCount <= 4 && gridAfterStyleSwitch.columns === reducedCount && gridAfterStyleSwitch.visible,
                    "Reduced toggles should pack into single row of " + reducedCount + " cols, got cols=" + gridAfterStyleSwitch.columns)
                Config.setNestedValues({
                    "sidebar.widgets.controlsCard.showDarkMode": true,
                    "sidebar.widgets.controlsCard.showDnd": true,
                    "sidebar.widgets.controlsCard.showNightLight": true,
                    "sidebar.widgets.controlsCard.showGameMode": true
                })
                wait(60)
                check(gridAfterStyleSwitch.visibleToggleCount >= 6 && gridAfterStyleSwitch.columns >= 3 && gridAfterStyleSwitch.visible,
                    "Re-enabling configurable toggles failed to restore multi-column grid: count=" + gridAfterStyleSwitch.visibleToggleCount + " cols=" + gridAfterStyleSwitch.columns)

                // ── 4. DASHBOARD HEADER REMOVED BUTTONS CHECK ──
                const editDashBtn = findByName(dashHeader, "dashboardEditLayoutButton")
                check(editDashBtn !== null && editDashBtn.visible, "Dashboard Edit button missing")
                const actionsRow = editDashBtn.parent
                const dashIcons = collectMaterialIcons(actionsRow, [])
                check(dashIcons.includes("edit") && dashIcons.includes("settings") && dashIcons.includes("power_settings_new"),
                    "DashboardHeader must keep edit, settings, power_settings_new; got " + JSON.stringify(dashIcons))
                for (const removed of ["notifications_paused", "wallpaper", "lock"]) {
                    check(!dashIcons.includes(removed), "DashboardHeader must NOT render " + removed + "; got " + JSON.stringify(dashIcons))
                }

                // ── 5. PER-MODULE CAVA STYLE IN EDIT ABYSS LAYOUT ──
                edgeEditor.visible = true
                wait(60)
                edgeEditor.draft = Layout.normalize([
                    { id: "cavaA", kind: "cava", edge: "top", position: 0.30 },
                    { id: "cavaB", kind: "cava", edge: "bottom", position: 0.50 },
                    { id: "cavaCW", kind: "cava", edge: "top", position: 0.05, cornerWrap: true },
                    { id: "clk1", kind: "clock", edge: "top", position: 0.72 }
                ], "top")
                wait(120)

                const styleCombo = findByName(edgeEditor, "abyssModuleCavaStyle")
                check(styleCombo !== null, "abyssModuleCavaStyle selector missing in AbyssEdgeEditor")

                // Selecting non-Cava hides style selector
                edgeEditor.select("clk1")
                wait(40)
                check(edgeEditor.allTargetsCava === false && styleCombo.visible === false,
                    "Cava style selector must hide when non-Cava module is selected")

                // Selecting cavaA shows selector at default "bars"
                edgeEditor.select("cavaA")
                wait(40)
                check(edgeEditor.allTargetsCava === true && styleCombo.visible === true && edgeEditor.selectedCavaStyle === "bars",
                    "Selecting cavaA must show Cava style selector on 'bars'")

                const modA = abyssBar.itemForId("cavaA")
                const modB = abyssBar.itemForId("cavaB")
                const modCW = abyssBar.itemForId("cavaCW")
                check(modA !== null && modB !== null && modCW !== null, "All 3 Cava modules must mount in AbyssBar")

                // Change ONLY cavaA through line, wave, ribbon, dots — verify cavaB & cavaCW stay untouched on "bars"
                const styleCheckMap = [
                    ["line", "barCavaLineSegment"],
                    ["wave", "barCavaWaveColumn"],
                    ["ribbon", "barCavaRibbonColumn"],
                    ["dots", "barCavaDotSlot"]
                ]
                for (const [styleKey, expectedObj] of styleCheckMap) {
                    edgeEditor.change("cavaStyle", styleKey)
                    wait(80)
                    check(edgeEditor.selectedCavaStyle === styleKey, "selectedCavaStyle did not update to " + styleKey)
                    check(modA.cavaStyle === styleKey, `modA.cavaStyle expected ${styleKey}, got ${modA.cavaStyle}`)
                    check(modB.cavaStyle === "bars", `Changing cavaA to ${styleKey} must NOT alter cavaB (${modB.cavaStyle})`)
                    check(modCW.cavaStyle === "bars", `Changing cavaA to ${styleKey} must NOT alter cavaCW (${modCW.cavaStyle})`)
                    const aNodes = collectByName(modA, expectedObj, [])
                    const bBars = collectByName(modB, "barCavaBarRect", [])
                    check(aNodes.length > 0, `modA rendered zero ${expectedObj} delegates for style=${styleKey}`)
                    check(bBars.length > 0, `modB must keep rendering barCavaBarRect while modA is ${styleKey}`)
                    if (styleKey === "wave" || styleKey === "ribbon") {
                        for (let wi = 0; wi + 1 < aNodes.length; ++wi) {
                            const cur = aNodes[wi]
                            const nxt = aNodes[wi + 1]
                            if (cur.hasNext && nxt.hasNext) {
                                check(cur.segRightPx <= nxt.segLeftPx,
                                    `Wave/Ribbon fill strips must not overlap horizontally: seg[${wi}].right=${cur.segRightPx} > seg[${wi + 1}].left=${nxt.segLeftPx}`)
                            }
                        }
                    }
                }

                // Undo restores cavaA from dots -> ribbon without touching cavaB
                edgeEditor.undo()
                wait(80)
                check(modA.cavaStyle === "ribbon" && modB.cavaStyle === "bars",
                    `Undo expected modA=ribbon modB=bars, got modA=${modA.cavaStyle} modB=${modB.cavaStyle}`)

                // Select corner-wrapped cavaCW and switch through all styles independently
                edgeEditor.select("cavaCW")
                wait(40)
                const cwStyleMap = [
                    ["line", "cornerWrapCavaLineSegment"],
                    ["wave", "cornerWrapCavaWave"],
                    ["ribbon", "cornerWrapCavaRibbon"],
                    ["dots", "cornerWrapCavaDot"],
                    ["bars", "cornerWrapCavaBar"]
                ]
                for (const [styleKey, expectedObj] of cwStyleMap) {
                    edgeEditor.change("cavaStyle", styleKey)
                    wait(80)
                    check(modCW.cavaStyle === styleKey, `modCW.cavaStyle expected ${styleKey}, got ${modCW.cavaStyle}`)
                    check(modA.cavaStyle === "ribbon" && modB.cavaStyle === "bars",
                        `Changing corner-wrap cavaCW to ${styleKey} must NOT alter straight Cava modules`)
                    const cwNodes = collectByName(modCW, expectedObj, [])
                    check(cwNodes.length > 0, `Corner-wrap cavaCW rendered zero ${expectedObj} for style=${styleKey}`)
                }

                // Verify finish(true) persists independent per-module cavaStyle into Config.options.abyss.modules
                edgeEditor.select("cavaA")
                edgeEditor.change("cavaStyle", "line")
                edgeEditor.select("cavaCW")
                edgeEditor.change("cavaStyle", "wave")
                wait(60)
                edgeEditor.finish(true)
                wait(60)
                const persisted = Layout.resolve(Config.options?.abyss?.modules, "OFFSCREEN-1", [])
                const pA = persisted.find(p => p.id === "cavaA")
                const pB = persisted.find(p => p.id === "cavaB")
                const pCW = persisted.find(p => p.id === "cavaCW")
                check(pA && pA.cavaStyle === "line", "Persisted cavaA must retain cavaStyle=line, got " + JSON.stringify(pA))
                check(pB && pB.cavaStyle === undefined, "Persisted cavaB must remain default bars, got " + JSON.stringify(pB))
                check(pCW && pCW.cavaStyle === "wave", "Persisted cavaCW must retain cavaStyle=wave, got " + JSON.stringify(pCW))

                // Verify pixel rendering of the opened Quick Toggles grid via grabToImage
                const grabPath = Quickshell.env("ALIS_QT_GRAB_PATH")
                const grabRect = gridAfterStyleSwitch.mapToItem(compactSbHost, 0, 0, gridAfterStyleSwitch.width, gridAfterStyleSwitch.height)
                console.info("QT_GRID_RECT", Math.round(grabRect.x), Math.round(grabRect.y), Math.round(grabRect.width), Math.round(grabRect.height))
                if (grabPath && grabPath.length > 0) {
                    const savedChecks = checks
                    compactSbHost.grabToImage(function(res) {
                        const saved = res.saveToFile(grabPath)
                        if (!saved) {
                            console.error("USER_POLISH_WAVE_RUNTIME_FAIL grabToImage saveToFile returned false")
                            Qt.exit(1)
                            return
                        }
                        console.info("USER_POLISH_WAVE_RUNTIME_PASS", savedChecks)
                        Qt.quit()
                    })
                    return
                }

                console.info("USER_POLISH_WAVE_RUNTIME_PASS", checks)
                Qt.quit()
            } catch (e) {
                console.error("USER_POLISH_WAVE_RUNTIME_FAIL", e.message, e.stack)
                Qt.exit(1)
            }
        }
    }

    Timer {
        interval: 120
        running: true
        repeat: false
        onTriggered: test.run()
    }
}
"""


def verify_offscreen_runtime() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs binary unavailable for user polish wave offscreen runtime test")
        return
    with tempfile.TemporaryDirectory(prefix="alis-user-polish-rt-") as tmp:
        folder = Path(tmp)
        for entry in ["services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"]:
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
        data["shellUpdates"]["enabled"] = False
        (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")
        (folder / "shell.qml").write_text(QML_TEST, encoding="utf-8")

        grab_path = folder / "quick-toggles-verify.png"
        env = os.environ.copy()
        for drop in ("WAYLAND_DISPLAY", "DISPLAY", "NIRI_SOCKET", "HYPRLAND_INSTANCE_SIGNATURE", "QS_CONFIG_NAME", "QS_CONFIG_PATH", "QS_MANIFEST"):
            env.pop(drop, None)
        env.update({
            "QT_QPA_PLATFORM": "offscreen",
            "QT_QUICK_BACKEND": "software",
            "ALIS_QT_GRAB_PATH": str(grab_path),
            "XDG_CONFIG_HOME": str(folder / "config"),
            "XDG_STATE_HOME": str(folder / "state"),
            "XDG_CACHE_HOME": str(folder / "cache"),
            "XDG_DATA_HOME": str(folder / "data"),
        })
        proc = subprocess.run(
            ["qs", "-p", str(folder), "--no-color"],
            env=env,
            capture_output=True,
            text=True,
            timeout=35,
        )
        out = proc.stdout + "\n" + proc.stderr
        bad_tokens = [
            "USER_POLISH_WAVE_RUNTIME_FAIL",
            "TypeError:",
            "ReferenceError:",
            "Binding loop",
            "Unable to assign",
            "Cannot assign",
        ]
        if proc.returncode != 0 or "USER_POLISH_WAVE_RUNTIME_PASS" not in out or any(t in out for t in bad_tokens):
            print(out)
            raise SystemExit(f"Offscreen runtime verification failed (rc={proc.returncode})")

        # Verify actual rendered pixels inside the Quick Toggles rect are non-blank
        m_rect = re.search(r"QT_GRID_RECT\s+(\d+)\s+(\d+)\s+(\d+)\s+(\d+)", out)
        assert m_rect and grab_path.is_file(), f"Missing QT_GRID_RECT or grab PNG: {out}"
        gx, gy, gw, gh = (int(m_rect.group(i)) for i in range(1, 5))
        assert gw >= 200 and 80 <= gh <= 140, f"Unexpected QT_GRID_RECT dimensions: {(gx, gy, gw, gh)}"
        _assert_png_region_non_blank(grab_path, gx, gy, gw, gh)

        for line in out.splitlines():
            if "USER_POLISH_WAVE_RUNTIME_PASS" in line:
                print(line.strip())


def _assert_png_region_non_blank(png_path: Path, rx: int, ry: int, rw: int, rh: int) -> None:
    raw = png_path.read_bytes()
    assert raw[:8] == b"\x89PNG\r\n\x1a\n", "Invalid PNG header"
    pos = 8
    idat = bytearray()
    w = h = ctype = 0
    while pos < len(raw):
        ln, typ = struct.unpack(">I4s", raw[pos : pos + 8])
        data = raw[pos + 8 : pos + 8 + ln]
        pos += 12 + ln
        if typ == b"IHDR":
            w, h, bitd, ctype, _, _, _ = struct.unpack(">IIBBBBB", data)
            assert bitd == 8 and ctype in (2, 6), f"Unsupported PNG format bitd={bitd} ctype={ctype}"
        elif typ == b"IDAT":
            idat.extend(data)
    dec = zlib.decompress(bytes(idat))
    bpp = 3 if ctype == 2 else 4
    stride = w * bpp
    rows: list[bytearray] = []
    prev = bytearray(stride)
    idx = 0
    for _ in range(h):
        ft = dec[idx]
        idx += 1
        row = bytearray(dec[idx : idx + stride])
        idx += stride
        if ft == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 0xFF
        elif ft == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 0xFF
        elif ft == 3:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((a + prev[i]) >> 1)) & 0xFF
        elif ft == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p0 = a + b - c
                pa, pb, pc = abs(p0 - a), abs(p0 - b), abs(p0 - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 0xFF
        rows.append(row)
        prev = row

    x0, y0 = max(0, rx), max(0, ry)
    x1, y1 = min(w, rx + rw), min(h, ry + rh)
    uniq: set[tuple[int, int, int]] = set()
    bright_pixels = 0
    for y in range(y0, y1):
        r = rows[y]
        for x in range(x0, x1):
            px = (r[x * bpp], r[x * bpp + 1], r[x * bpp + 2])
            uniq.add(px)
            if max(px) >= 120:
                bright_pixels += 1
    assert len(uniq) >= 20 and bright_pixels >= 120, (
        f"Quick Toggles region {(rx, ry, rw, rh)} rendered blank or washed out: uniq={len(uniq)} bright={bright_pixels}"
    )


if __name__ == "__main__":
    verify_static_and_js()
    verify_offscreen_runtime()
