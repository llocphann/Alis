#!/usr/bin/env python3
"""100% silent regression suite covering Request #80 + the Island Dock
active-window edge trigger & focus/click-through fix:

1. Island Dock / detached active-window trigger threshold tightens flush to the
   Screen Edge (`activeWindowEdgeTriggerThickness`: 2px default, capped <= 4px
   even when `bar.autoHide.hoverRegionWidth` > 4) with Active Window open,
   exposes ZERO floating overlay mask over Active Window when hidden (fixing
   focus/clicks near Dock), and bridges without an outward halo when revealed.
   Also verified with real `zwlr_virtual_pointer_v1` inside nested Niri at 1.0x & 1.5x.
2. Edit Desktop preset drag-to-reorder (`Config.presetOrder`,
   `AbyssLayoutPresets.js`, `AbyssEdgeEditor.qml`).
3. Edit Desktop exit confirmation popup redesigned as Island Popup with
   LiquidMorph (`AbyssEditDiscardConfirmPopup.qml`).
4. Non-overlapping desktop widgets including newly added (`DesktopWidgetGridPlacement.js`,
   `Background.qml`).
5. Improved "Hide behind wallpaper subject" (`wallfx_helper.py` v6 / 1920 /
   `<0.8%` enclosed hole fill + `Background.qml` preview eligibility).
6. Preserved widget `placementStrategy` across Edit Desktop wallpaper previews
   and non-drag clicks (`AbstractBackgroundWidget.qml`).
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
VENV_PY = Path.home() / ".local/share/alis-framework/alis/wallfx-venv/venv/bin/python"

if shutil.which("qs") is None:
    print("SKIP: Quickshell unavailable")
    raise SystemExit(0)
if shutil.which("node") is None:
    print("SKIP: Node.js unavailable")
    raise SystemExit(0)


def check_static_contracts() -> None:
    perim = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    for frag in (
        "hasActiveWindow: window.desktopHasApps || Boolean(ToplevelManager.activeToplevel?.activated)",
        "AbyssEditDiscardConfirmPopup {",
        "id: editDiscardConfirmPopup",
    ):
        assert frag in perim, f"AbyssPerimeter missing contract: {frag}"

    bar = (ROOT / "modules/abyss/bar/AbyssBar.qml").read_text(encoding="utf-8")
    for frag in (
        "property bool hasActiveWindow: false",
        "readonly property real activeWindowEdgeTriggerThickness:",
        "readonly property bool isDock: placement?.kind === \"dock\"",
        "function _hiddenEdgeTriggerThick(edgeKey): real",
        "function _detachedTriggerRect(box, edgeOverride, extendCornerStart, extendCornerEnd): rect",
        "readonly property rect detachedLinearRect:",
        "readonly property rect detachedCwHRect:",
        "readonly property rect detachedCwVRect:",
        "function onHasActiveWindowChanged(): void { ahTrigger._invalidateTrigger() }",
        "function onActiveWindowEdgeTriggerThicknessChanged(): void { ahTrigger._invalidateTrigger() }",
    ):
        assert frag in bar, f"AbyssBar missing contract: {frag}"

    popup = (ROOT / "modules/abyss/AbyssEditDiscardConfirmPopup.qml").read_text(encoding="utf-8")
    for frag in (
        "AbyssDetachedIslandSurface {",
        'objectName: "editDiscardConfirmIslandSurface"',
        "popupBlurPolicy: true",
        "AbyssFloatingLiquidPopup {",
        'objectName: "editDiscardConfirmLiquidMorph"',
        "morphMode: 1",
    ):
        assert frag in popup, f"AbyssEditDiscardConfirmPopup missing contract: {frag}"

    cfg = (ROOT / "modules/common/Config.qml").read_text(encoding="utf-8")
    assert "property list<string> presetOrder: []" in cfg, "Config.qml missing presetOrder"

    editor = (ROOT / "modules/abyss/AbyssEdgeEditor.qml").read_text(encoding="utf-8")
    for frag in (
        "function reorderUserPreset(presetId, targetIndex): bool",
        'objectName: "abyssPresetDropIndicator"',
        "property real _dragGrabOffset:",
        "LayoutPresets.reorderPresetIds(",
    ):
        assert frag in editor, f"AbyssEdgeEditor missing contract: {frag}"

    abs_w = (ROOT / "modules/background/widgets/AbstractBackgroundWidget.qml").read_text(encoding="utf-8")
    for frag in (
        "const actuallyDragged = root._draggedDuringPress;",
        "if (!actuallyDragged)\n            return;",
    ):
        assert frag in abs_w, "AbstractBackgroundWidget missing non-drag placementStrategy guard"

    bg = (ROOT / "modules/background/Background.qml").read_text(encoding="utf-8")
    assert "(!Wallpapers.internalPreviewActive || bgRoot.hasBehindSubjectWidget)" in bg, (
        "Background.qml missing subject mask preview eligibility clause"
    )

    wh = (ROOT / "scripts/wallfx/wallfx_helper.py").read_text(encoding="utf-8")
    assert "SUBJECT_MASK_MAX = 1920" in wh
    assert "SUBJECT_MASK_SCHEMA_VERSION = 6" in wh
    assert "max_hole_ratio=0.008" in wh
    assert ("birefnet-" + "massive") not in wh, "Forbidden heavy model reference found in wallfx_helper.py"


def check_js_unit_contracts() -> None:
    node_script = rf'''
const assert = require("assert");
const fs = require("fs");
const vm = require("vm");

function loadPragmaLib(relPath) {{
    const src = fs.readFileSync(relPath, "utf8").replace(/^\s*\.pragma\s+library\s*/m, "");
    const sandbox = {{ console, Math, Number, Array, Object, String, Boolean, JSON, isNaN, isFinite }};
    vm.createContext(sandbox);
    vm.runInContext(src, sandbox, {{ filename: relPath }});
    return sandbox;
}}

const eq = (a, b) => assert.strictEqual(JSON.stringify(a), JSON.stringify(b));

const presets = loadPragmaLib({json.dumps(str(ROOT / "modules/abyss/looks/AbyssLayoutPresets.js"))});
const orig = ["builtin-main", "builtin-caelestia", "builtin-end4", "builtin-island"];
eq(
    presets.normalizePresetOrder([" builtin-island ", "builtin-main", "builtin-island", ""]),
    ["builtin-island", "builtin-main"]
);
eq(
    presets.reorderPresetIds(orig, "builtin-island", 0),
    ["builtin-island", "builtin-main", "builtin-caelestia", "builtin-end4"]
);
eq(
    presets.reorderPresetIds(orig, "builtin-main", 99),
    ["builtin-caelestia", "builtin-end4", "builtin-island", "builtin-main"]
);
eq(
    presets.reorderPresetIds(orig, "builtin-end4", -3),
    ["builtin-end4", "builtin-main", "builtin-caelestia", "builtin-island"]
);
eq(
    presets.reorderPresetIds(orig, "nonexistent", 1),
    orig
);
eq(
    presets.appendToPresetOrder(["builtin-island", "builtin-main"], "user-custom-1", orig),
    ["builtin-island", "builtin-main", "builtin-caelestia", "builtin-end4", "user-custom-1"]
);
eq(
    presets.removeFromPresetOrder(["builtin-island", "builtin-main"], "builtin-island"),
    ["builtin-main"]
);

const mockPlacement = {{
    seed() {{ return []; }},
    normalizeRecord(r) {{ return r; }},
    resolve(_raw, _out, fallback) {{ return fallback || []; }},
}};
const customSaved = [{{
    id: "user-test-1",
    name: "My Custom",
    icon: "star",
    options: {{ edgeThickness: 10, gap: 8 }},
    modules: {{ placements: [{{ id: "m1", kind: "clock", edge: "top", alignment: "start" }}] }},
}}];
const orderedAll = presets.allPresets(customSaved, mockPlacement, ["user-test-1", "builtin-island"]);
assert.strictEqual(orderedAll[0].id, "user-test-1");
assert.strictEqual(orderedAll[1].id, "builtin-island");
assert.ok(orderedAll.length >= 4);

const grid = loadPragmaLib({json.dumps(str(ROOT / "modules/background/widgets/DesktopWidgetGridPlacement.js"))});
const bounds = {{ left: 20, top: 20, right: 1900, bottom: 1060 }};
const existingWidget = {{ x: 100, y: 100, width: 320, height: 180 }};
const surfaceObs = [{{ x: 0, y: 0, width: 1920, height: 48 }}];

// Newly added overlapping free widget must shift >= 12px clear of existingWidget and surfaceObs
const movedFree = grid.findNonOverlappingFreePosition(
    100, 100, 300, 180, bounds, surfaceObs, [existingWidget], 32, false, 12, 12
);
assert.strictEqual(movedFree.moved, true);
assert.ok(grid.rectIsFree(movedFree.x, movedFree.y, 300, 180, [existingWidget].concat(surfaceObs), 12),
    "Newly added free widget still collides with existing widget/surface");

// Multiple widgets targeting the same zone ("topRight") must stack cleanly without overlap
const z1 = grid.resolveZoneSlot("topRight", 280, 160, bounds, surfaceObs, [], 12, 12);
const r1 = {{ x: z1.x, y: z1.y, width: 280, height: 160 }};
const z2 = grid.resolveZoneSlot("topRight", 280, 160, bounds, surfaceObs, [r1], 12, 12);
const r2 = {{ x: z2.x, y: z2.y, width: 280, height: 160 }};
assert.strictEqual(grid.rectOverlaps(r1, r2, 12), false, "Zone-placed sibling widgets overlap");

console.log("JS_CONTRACTS_PASS");
'''
    r = subprocess.run(["node", "-e", node_script], capture_output=True, text=True)
    if r.returncode != 0 or "JS_CONTRACTS_PASS" not in r.stdout:
        sys.stderr.write(r.stdout + "\n" + r.stderr)
        raise SystemExit(1)
    print(r.stdout.strip())


def check_wallfx_refine_python() -> None:
    py_script = rf'''
import importlib.util
import numpy as np

spec = importlib.util.spec_from_file_location("wallfx_helper", {json.dumps(str(ROOT / "scripts/wallfx/wallfx_helper.py"))})
mod = importlib.util.module_from_spec(spec)
spec.loader.exec_module(mod)

assert mod.SUBJECT_MASK_SCHEMA_VERSION == 6
assert mod.SUBJECT_MASK_MAX == 1920

h, w = 240, 320
rgb = np.full((h, w, 3), 24, dtype=np.uint8)
rgb[30:210, 60:260] = 220
prob = np.zeros((h, w), dtype=np.float32)
prob[30:210, 60:260] = 0.99

# Tiny enclosed interior hole (< 0.8% of mask area): ~5x5 = 25px inside 180x200 = 36000px
prob[110:115, 150:155] = 0.0
# Larger intentional limb/weapon gap (> 0.8% of mask area) / exterior notch: 40x25 at right edge + 30x25 cutout
prob[70:110, 235:260] = 0.0
prob[140:175, 100:130] = 0.0  # 1050px (~2.9% > 0.8%) -> must remain open!
# Faint mist in background (<= 0.04) -> must be crushed to 0.0
prob[5:20, 5:35] = 0.03

clean_bin = ((prob >= 0.42).astype(np.uint8) * 255)
alpha = mod._refine_subject_alpha(rgb, prob, clean_bin, "ai_birefnet")

hole_alpha = float(alpha[112, 152])
large_gap_alpha = float(alpha[155, 115])
notch_alpha = float(alpha[90, 250])
mist_alpha = float(alpha[10, 15])

assert hole_alpha >= 0.95, f"Tiny enclosed interior hole was not filled: {{hole_alpha}}"
assert large_gap_alpha <= 0.15, f"Large interior cutout should stay open: {{large_gap_alpha}}"
assert notch_alpha <= 0.15, f"Exterior limb/weapon notch collapsed: {{notch_alpha}}"
assert mist_alpha <= 0.01, f"Background mist was not crushed: {{mist_alpha}}"
print(f"WALLFX_SUBJECT_REFINE_PASS hole={{hole_alpha:.3f}} gap={{large_gap_alpha:.3f}} notch={{notch_alpha:.3f}} mist={{mist_alpha:.3f}}")
'''
    runner = str(VENV_PY) if VENV_PY.exists() else sys.executable
    r = subprocess.run([runner, "-c", py_script], capture_output=True, text=True)
    if r.returncode != 0 or "WALLFX_SUBJECT_REFINE_PASS" not in r.stdout:
        sys.stderr.write(r.stdout + "\n" + r.stderr)
        raise SystemExit(1)
    print(r.stdout.strip())


QML = r'''//@ pragma ShellId alis-request80-edge-trigger-test
pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import qs.modules.background.widgets

ShellRoot {
    id: root
    property int checks: 0
    Component.onCompleted: Quickshell.watchFiles = false

    function check(cond, msg) {
        root.checks++
        if (!cond)
            throw new Error(msg)
    }

    function regionRects(regList) {
        const out = []
        function visit(r) {
            if (!r) return
            if (r.width > 0 && r.height > 0)
                out.push({ x: r.x, y: r.y, width: r.width, height: r.height })
            const kids = r.regions ?? null
            if (kids && kids.length !== undefined) {
                for (let j = 0; j < kids.length; ++j)
                    visit(kids[j])
            }
        }
        if (!regList) return out
        for (let i = 0; i < regList.length; ++i)
            visit(regList[i])
        return out
    }

    function rectContains(r, px, py) {
        return r && r.width > 0 && r.height > 0
            && px >= r.x && px < (r.x + r.width)
            && py >= r.y && py < (r.y + r.height)
    }

    Window {
        id: barWin
        visible: true
        flags: Qt.FramelessWindowHint
        width: 1920
        height: 1080
        color: "#11161f"

        AbyssSurfaceController {
            id: liquid
            outputWidth: 1920
            outputHeight: 1080
        }

        AbyssBar {
            id: bar
            anchors.fill: parent
            liquidController: liquid
            outputName: "eDP-1"
            hasActiveWindow: true
            desktopEmptyForDock: false
            editing: false
            draftOptions: ({
                edgeThickness: 18,
                gap: 8,
                outerMargin: 12,
                detachedEdgeOffset: 16,
                detachedStyle: "pill"
            })
            draftPlacements: [
                {
                    id: "dock-bottom",
                    kind: "dock",
                    outputName: "eDP-1",
                    edge: "bottom",
                    alignment: "center",
                    position: 0.5,
                    enabled: true,
                    detached: true,
                    autoHide: true,
                    autoHidePushWindows: false,
                    pinnedApps: ["firefox", "kitty"]
                }
            ]
        }

        AbyssBar {
            id: multiEdgeBar
            anchors.fill: parent
            visible: false
            liquidController: liquid
            outputName: "eDP-1"
            hasActiveWindow: true
            desktopEmptyForDock: false
            editing: false
            draftOptions: ({
                edgeThickness: 18,
                gap: 8,
                outerMargin: 12,
                detachedEdgeOffset: 16,
                detachedStyle: "pill"
            })
            draftPlacements: [
                {
                    id: "dock-top",
                    kind: "dock",
                    outputName: "eDP-1",
                    edge: "top",
                    alignment: "center",
                    position: 0.5,
                    enabled: true,
                    detached: true,
                    autoHide: true,
                    autoHidePushWindows: false,
                    pinnedApps: ["firefox"]
                },
                {
                    id: "dock-left",
                    kind: "dock",
                    outputName: "eDP-1",
                    edge: "left",
                    alignment: "center",
                    position: 0.5,
                    enabled: true,
                    detached: true,
                    autoHide: true,
                    autoHidePushWindows: false,
                    pinnedApps: ["firefox"]
                },
                {
                    id: "dock-right",
                    kind: "dock",
                    outputName: "eDP-1",
                    edge: "right",
                    alignment: "center",
                    position: 0.5,
                    enabled: true,
                    detached: true,
                    autoHide: true,
                    autoHidePushWindows: false,
                    pinnedApps: ["firefox"]
                },
                {
                    id: "cw-br",
                    kind: "clock",
                    outputName: "eDP-1",
                    edge: "bottom",
                    alignment: "end",
                    cornerWrap: true,
                    wrapCorner: "bottomRight",
                    enabled: true,
                    detached: true,
                    autoHide: true
                }
            ]
        }
    }

    Window {
        id: popupWin
        visible: true
        width: 1280
        height: 720
        color: "#151a22"

        property int discardCount: 0
        property int cancelCount: 0

        AbyssEditDiscardConfirmPopup {
            id: confirmPopup
            anchors.fill: parent
            open: false
            onConfirmedDiscard: popupWin.discardCount++
            onCancelled: popupWin.cancelCount++
        }
    }

    Window {
        id: editorWin
        visible: true
        width: 1400
        height: 820
        color: "#151a22"

        AbyssBar {
            id: editorBar
            anchors.fill: parent
            liquidController: liquid
            outputName: "eDP-1"
            editing: editor.visible
            draftPlacements: editor.visible ? editor.draft : null
            draftOptions: editor.visible ? editor.draftOptions : null
        }

        AbyssEdgeEditor {
            id: editor
            anchors.fill: parent
            visible: true
            outputName: "eDP-1"
            moduleLayer: editorBar
            controller: liquid
            editorSection: "modules"
        }
    }

    Window {
        id: widgetWin
        visible: true
        width: 1920
        height: 1080
        color: "#10141c"

        AbstractBackgroundWidget {
            id: autoWidget
            configEntryName: "clock"
            outputName: "eDP-1"
            screenWidth: 1920
            screenHeight: 1080
            scaledScreenWidth: 1920
            scaledScreenHeight: 1080
            wallpaperScale: 1.0
            width: 240
            height: 120
        }

        AbstractBackgroundWidget {
            id: zoneWidget
            configEntryName: "weather"
            outputName: "eDP-1"
            screenWidth: 1920
            screenHeight: 1080
            scaledScreenWidth: 1920
            scaledScreenHeight: 1080
            wallpaperScale: 1.0
            width: 240
            height: 120
        }
    }

    TestCase {
        id: tc
        name: "Request80AndIslandDockTests"
        when: false
        optional: true

        function findObj(item, objName) {
            if (!item) return null
            if (item.objectName === objName) return item
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; ++i) {
                const found = findObj(kids[i], objName)
                if (found) return found
            }
            const res = item.resources ?? []
            for (let j = 0; j < res.length; ++j) {
                const foundR = findObj(res[j], objName)
                if (foundR) return foundR
            }
            return null
        }

        function findAllObj(item, objName, out) {
            if (!item) return out
            if (item.objectName === objName) out.push(item)
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; ++i)
                findAllObj(kids[i], objName, out)
            return out
        }

        function test_01_island_dock_active_window_edge_trigger_and_focus() {
            tryVerify(() => Config.ready, 4000, "Config not ready")
            tryVerify(() => {
                const rec = bar.presentedLayoutRecords.find(r => r.id === "dock-bottom")
                return !!rec && rec.content && rec.content.width > 20 && bar.autoHideTriggerRegions.length > 0
            }, 4000, "AbyssBar dock-bottom layout/trigger not ready")

            const rec = bar.presentedLayoutRecords.find(r => r.id === "dock-bottom")
            const c = rec.content
            const bw = bar.width
            const bh = bar.height
            const midX = Math.round(c.x + c.width * 0.5)
            const floatMidY = Math.round(c.y + c.height * 0.5)

            // Must stay hidden initially when desktopEmptyForDock is false
            root.check(!bar.autoHideRevealedById["dock-bottom"], "Island Dock should start hidden with Active Window")

            // 1. Trigger strip when hidden + Active Window MUST sit flush at Screen Edge (height === 2px default)
            //    and MUST NOT intersect the floating Dock area / Active Window above it!
            const hiddenTriggers = root.regionRects(bar.autoHideTriggerRegions)
            root.check(hiddenTriggers.length === 1, "Expected 1 hidden trigger rect, got " + hiddenTriggers.length)
            const hr = hiddenTriggers[0]
            root.check(Math.abs(hr.x - c.x) <= 1, "Hidden trigger x mismatch: " + JSON.stringify(hr) + " vs " + JSON.stringify(c))
            root.check(Math.abs(hr.width - c.width) <= 2, "Hidden trigger width mismatch: " + JSON.stringify(hr))
            root.check(hr.y === bh - bar.activeWindowEdgeTriggerThickness, "Hidden trigger y must sit flush at edge (" + (bh - bar.activeWindowEdgeTriggerThickness) + "), got " + hr.y)
            root.check(hr.height === bar.activeWindowEdgeTriggerThickness && hr.height === 2, "Hidden trigger thickness with default hoverRegionWidth=2 must equal 2px, got " + hr.height)
            root.check((hr.y + hr.height) === bh, "Hidden trigger must touch physical bottom edge " + bh + ", got " + (hr.y + hr.height))
            root.check(!root.rectContains(hr, midX, floatMidY), "Active window area above Dock overlapped by hidden trigger!")
            root.check(!root.rectContains(hr, midX, bh - 3), "Area 3px above bottom edge must pass clicks through to Active Window!")

            // Oversized bar.autoHide.hoverRegionWidth = 12 must STILL cap active-window Dock trigger at 4px
            Config.setNestedValue("bar.autoHide.hoverRegionWidth", 12)
            wait(20)
            const hrCapped = root.regionRects(bar.autoHideTriggerRegions)[0]
            root.check(hrCapped.height === 4 && hrCapped.y === bh - 4,
                "Active-window Island Dock trigger must clamp <= 4px even when hoverRegionWidth=12, got " + JSON.stringify(hrCapped))
            Config.setNestedValue("bar.autoHide.hoverRegionWidth", 2)
            wait(20)

            // Hidden Dock's module inputRegions must all be 0x0 so clicks near Dock go to Active Window
            const barInputRects = root.regionRects(bar.inputRegions)
            for (let i = 0; i < barInputRects.length; ++i) {
                root.check(!root.rectContains(barInputRects[i], midX, floatMidY),
                    "Hidden dock module inputRegion still blocks Active Window at center of dock: " + JSON.stringify(barInputRects[i]))
            }

            // 2. Real mouse hover inside the floating Dock region over Active Window MUST NOT reveal Dock!
            mouseMove(barWin, midX, floatMidY)
            wait(120)
            root.check(!bar.autoHideRevealedById["dock-bottom"],
                "Moving pointer near Dock at floating center (" + midX + "," + floatMidY + ") prematurely triggered hidden Dock!")
            mouseMove(barWin, midX, bh - 3)
            wait(120)
            root.check(!bar.autoHideRevealedById["dock-bottom"],
                "Moving pointer 3px from edge (" + midX + "," + (bh - 3) + ") prematurely triggered hidden Dock!")

            // 3. Moving pointer right onto Screen Edge (bh - 1) MUST reveal Dock without flicker!
            mouseMove(barWin, midX, bh - 1)
            tryVerify(() => Boolean(bar.autoHideRevealedById["dock-bottom"]), 1500,
                "Hovering flush Screen Edge (y=" + (bh - 1) + ") did not reveal Island Dock")
            wait(120)
            root.check(Boolean(bar.autoHideRevealedById["dock-bottom"]),
                "Island Dock flickered/closed while cursor remained at Screen Edge (y=" + (bh - 1) + ")")

            // 4. Revealed bridge must span [rc.x .. rc.x+rc.width, rc.y .. bh] with ZERO halo protruding into Active Window!
            const revRec = bar.presentedLayoutRecords.find(r => r.id === "dock-bottom")
            const rc = revRec.content
            const revealedTriggers = root.regionRects(bar.autoHideTriggerRegions)
            root.check(revealedTriggers.length === 1, "Expected 1 revealed bridge rect, got " + revealedTriggers.length)
            const rr = revealedTriggers[0]
            root.check(Math.abs(rr.x - rc.x) <= 1 && Math.abs(rr.width - rc.width) <= 2,
                "Revealed bridge must not protrude sideways into Active Window: " + JSON.stringify(rr) + " vs " + JSON.stringify(rc))
            root.check(Math.abs(rr.y - rc.y) <= 1 && (rr.y + rr.height) === bh,
                "Revealed bridge must span strictly from rc.y to " + bh + " (no upward halo): " + JSON.stringify(rr) + " vs " + JSON.stringify(rc))
            root.check(!root.rectContains(rr, midX, Math.floor(rc.y) - 4),
                "Revealed bridge still steals Active Window clicks 4px above Dock!")

            // Leave edge cleanly
            mouseMove(barWin, 400, 400)
            tryVerify(() => !bar.autoHideRevealedById["dock-bottom"], 2000,
                "Island Dock failed to auto-hide after leaving Screen Edge")

            // 5. Multi-edge + cornerWrap + dynamic hasActiveWindow toggle verification
            multiEdgeBar.visible = true
            tryVerify(() => multiEdgeBar.presentedLayoutRecords.length >= 4 && multiEdgeBar.autoHideTriggerRegions.length >= 4,
                4000, "multiEdgeBar layout/triggers not ready")
            const mbw = multiEdgeBar.width
            const mbh = multiEdgeBar.height
            const topRec = multiEdgeBar.presentedLayoutRecords.find(r => r.id === "dock-top")
            const leftRec = multiEdgeBar.presentedLayoutRecords.find(r => r.id === "dock-left")
            const rightRec = multiEdgeBar.presentedLayoutRecords.find(r => r.id === "dock-right")
            const cwRec = multiEdgeBar.presentedLayoutRecords.find(r => r.id === "cw-br")
            const mRects = root.regionRects(multiEdgeBar.autoHideTriggerRegions)

            const findRectAt = (px, py) => mRects.find(r => root.rectContains(r, px, py)) ?? null
            const rTop = findRectAt(Math.round(topRec.content.x + topRec.content.width * 0.5), 1)
            const rLeft = findRectAt(1, Math.round(leftRec.content.y + leftRec.content.height * 0.5))
            const rRight = findRectAt(mbw - 2, Math.round(rightRec.content.y + rightRec.content.height * 0.5))
            root.check(!!rTop && rTop.y === 0 && rTop.height === 2, "Top hidden edge trigger wrong: " + JSON.stringify(rTop))
            root.check(!!rLeft && rLeft.x === 0 && rLeft.width === 2, "Left hidden edge trigger wrong: " + JSON.stringify(rLeft))
            root.check(!!rRight && rRight.x === mbw - 2 && rRight.width === 2, "Right hidden edge trigger wrong: " + JSON.stringify(rRight))
            root.check(!findRectAt(Math.round(topRec.content.x + topRec.content.width * 0.5), Math.round(topRec.content.y + 10)),
                "Top hidden trigger leaked onto Active Window")
            root.check(!findRectAt(Math.round(leftRec.content.x + 10), Math.round(leftRec.content.y + 10)),
                "Left hidden trigger leaked onto Active Window")

            // CornerWrap cw-br has bottom & right flush 2px edge strips when hidden with Active Window
            const rCwH = findRectAt(mbw - 10, mbh - 1)
            const rCwV = findRectAt(mbw - 1, mbh - 10)
            root.check(!!rCwH && rCwH.y === mbh - 2 && rCwH.height === 2, "CornerWrap H strip not flush 2px: " + JSON.stringify(rCwH))
            root.check(!!rCwV && rCwV.x === mbw - 2 && rCwV.width === 2, "CornerWrap V strip not flush 2px: " + JSON.stringify(rCwV))
            root.check(!findRectAt(Math.round(cwRec.wrapHorizontalRect.x + 12), Math.round(cwRec.wrapHorizontalRect.y + 12)),
                "CornerWrap hidden trigger overlapped interior corner box!")

            // Toggle hasActiveWindow false -> non-dock detached cw-br widens beyond 4px to Layout.edgeThickness; true -> tightens back to 2px
            multiEdgeBar.hasActiveWindow = false
            wait(20)
            const rCwLoose = root.regionRects(multiEdgeBar.autoHideTriggerRegions).find(r => root.rectContains(r, mbw - 10, mbh - 10))
            root.check(!!rCwLoose && rCwLoose.height > 4, "Non-dock detached cw-br should widen beyond 4px when !hasActiveWindow, got " + JSON.stringify(rCwLoose))
            multiEdgeBar.hasActiveWindow = true
            wait(20)
            const rCwReTight = root.regionRects(multiEdgeBar.autoHideTriggerRegions).find(r => root.rectContains(r, mbw - 10, mbh - 10))
            root.check(!rCwReTight, "cw-br failed to re-tighten trigger when hasActiveWindow flipped true!")
            barWin.visible = false
        }

        function test_02_edit_discard_confirm_island_liquidmorph() {
            confirmPopup.open = true
            tryVerify(() => confirmPopup.visible && confirmPopup.morphProgress > 0.05, 2000,
                "AbyssEditDiscardConfirmPopup failed to open")
            const surf = findObj(confirmPopup, "editDiscardConfirmIslandSurface")
            const lmLoader = findObj(confirmPopup, "editDiscardConfirmLiquidMorphLoader")
            const yesBtn = findObj(confirmPopup, "editDiscardConfirmYesButton")
            const noBtn = findObj(confirmPopup, "editDiscardConfirmNoButton")
            root.check(!!surf && surf.shape === "pill" && surf.popupBlurPolicy === true,
                "Confirmation popup missing AbyssDetachedIslandSurface pill + popupBlurPolicy")
            root.check(!!lmLoader && lmLoader.active === confirmPopup.liquidMorphAllowed,
                "Confirmation popup LiquidMorph loader active mismatch")
            root.check(!!yesBtn && !!noBtn, "Confirmation popup Yes/No buttons missing")
            root.check(confirmPopup.selectedChoice === "no", "Default confirmation choice must be 'no'")

            // Keyboard selection & actions
            keyClick(Qt.Key_Left)
            wait(10)
            root.check(confirmPopup.selectedChoice === "yes", "Left arrow must select 'yes'")
            keyClick(Qt.Key_Tab)
            wait(10)
            root.check(confirmPopup.selectedChoice === "no", "Tab must toggle back to 'no'")
            const prevCancel = popupWin.cancelCount
            keyClick(Qt.Key_Escape)
            wait(10)
            root.check(popupWin.cancelCount === prevCancel + 1, "Escape must trigger cancelled")

            const prevDisc = popupWin.discardCount
            keyClick(Qt.Key_Y)
            wait(10)
            root.check(popupWin.discardCount === prevDisc + 1, "Y key must trigger confirmedDiscard")

            keyClick(Qt.Key_N)
            wait(10)
            root.check(popupWin.cancelCount === prevCancel + 2, "N key must trigger cancelled")

            // Real mouse click verification on Yes, No, and outside scrim
            tryVerify(() => confirmPopup.morphProgress >= 0.99, 2000, "Popup did not finish opening")
            mouseClick(yesBtn)
            wait(20)
            root.check(popupWin.discardCount === prevDisc + 2, "Clicking Yes button must emit confirmedDiscard")
            mouseClick(noBtn)
            wait(20)
            root.check(popupWin.cancelCount === prevCancel + 3, "Clicking No button must emit cancelled")
            mouseClick(popupWin, 16, 16)
            wait(20)
            root.check(popupWin.cancelCount === prevCancel + 4, "Clicking scrim must emit cancelled")

            confirmPopup.open = false
            popupWin.visible = false
        }

        function test_03_edit_desktop_preset_drag_reorder() {
            tryVerify(() => editor.availablePresets && editor.availablePresets.length >= 2,
                3000, "AbyssEdgeEditor presets unavailable")
            editor.editorSection = "presets"
            const beforeIds = editor.availablePresets.map(p => p.id)
            const lastId = beforeIds[beforeIds.length - 1]
            const ok = editor.reorderUserPreset(lastId, 0)
            root.check(ok === true, "reorderUserPreset failed")
            wait(30)
            const afterIds = editor.availablePresets.map(p => p.id)
            root.check(afterIds[0] === lastId, "Reordered preset must move to index 0")
            root.check(JSON.stringify(Config.options.abyss.presetOrder) === JSON.stringify(afterIds),
                "Config.options.abyss.presetOrder did not persist reordered list")

            // Real pointer drag-to-reorder on presetCard delegates (grabbing near left edge AND near right edge)
            let flick = null
            tryVerify(() => {
                flick = findObj(editorWin.contentItem, "abyssPresetsStripFlick")
                return !!flick && flick.visible && flick.width > 100
            }, 3000, "abyssPresetsStripFlick not ready")
            let cards = []
            tryVerify(() => {
                cards = findAllObj(flick, "abyssPresetCard", []).sort((a, b) => a.index - b.index)
                return cards.length >= 3 && cards[0].width > 50 && cards[0].height > 40
            }, 3000, "abyssPresetCard delegates not ready")
            const card0 = cards[0]
            const pt0 = card0.mapToItem(editorWin.contentItem, 14, Math.round(card0.height * 0.5))
            const dragStep = Math.round(flick._cardStep)
            mousePress(editorWin, pt0.x, pt0.y)
            wait(20)
            mouseMove(editorWin, pt0.x + 16, pt0.y)
            wait(20)
            mouseMove(editorWin, pt0.x + dragStep, pt0.y)
            wait(20)
            root.check(editor.draggingPresetId === afterIds[0], "Real pointer drag did not engage draggingPresetId")
            root.check(editor.draggingPresetDropIndex === 1, "Left-edge grab drag by 1 card step expected dropIndex=1, got " + editor.draggingPresetDropIndex)
            mouseRelease(editorWin, pt0.x + dragStep, pt0.y)
            wait(40)
            const afterDrag1 = editor.availablePresets.map(p => p.id)
            root.check(afterDrag1[1] === afterIds[0] && afterDrag1[0] === afterIds[1],
                "Real drag-to-reorder failed to swap card 0 and card 1: " + JSON.stringify(afterDrag1))

            // Second real drag: grab card 2 near its RIGHT edge and nudge only 15px left -> must NOT prematurely swap; then drag full step left -> swaps to index 1
            const cards2 = findAllObj(flick, "abyssPresetCard", []).sort((a, b) => a.index - b.index)
            const card2 = cards2[2]
            const pt2 = card2.mapToItem(editorWin.contentItem, Math.round(card2.width - 14), Math.round(card2.height * 0.5))
            mousePress(editorWin, pt2.x, pt2.y)
            wait(20)
            mouseMove(editorWin, pt2.x - 15, pt2.y)
            wait(20)
            root.check(editor.draggingPresetDropIndex === 2,
                "15px nudge from right edge must stay on slot 2, got " + editor.draggingPresetDropIndex)
            mouseMove(editorWin, pt2.x - dragStep, pt2.y)
            wait(20)
            root.check(editor.draggingPresetDropIndex === 1,
                "Full 1-step left drag from right edge must target slot 1, got " + editor.draggingPresetDropIndex)
            mouseRelease(editorWin, pt2.x - dragStep, pt2.y)
            wait(40)
            const afterDrag2 = editor.availablePresets.map(p => p.id)
            root.check(afterDrag2[1] === afterDrag1[2],
                "Second real drag-to-reorder failed: " + JSON.stringify(afterDrag2))

            Config.setNestedValue("abyss.presetOrder", [])
            editorWin.visible = false
        }

        function test_04_preserved_placement_strategy_on_click_and_preview() {
            tryVerify(() => Config.ready, 3000, "Config not ready")
            GlobalStates.setWidgetEditMode(true)
            GlobalStates.screenLocked = false
            DesktopWidgetLayout.setValues("eDP-1", "clock", {
                enable: true,
                placementStrategy: "leastBusy",
                x: 240,
                y: 220
            })
            DesktopWidgetLayout.setValues("eDP-1", "weather", {
                enable: true,
                placementStrategy: "topRight",
                x: 1500,
                y: 60
            })
            wait(80)
            root.check(autoWidget.placementStrategy === "leastBusy", "clock strategy init mismatch: " + autoWidget.placementStrategy)
            root.check(zoneWidget.placementStrategy === "topRight", "weather strategy init mismatch: " + zoneWidget.placementStrategy)

            // Non-drag click (even if widget x shifted slightly externally without drag) must preserve leastBusy
            mousePress(autoWidget, 100, 50)
            wait(10)
            autoWidget.x += 6
            wait(10)
            mouseRelease(autoWidget, 100, 50)
            wait(80)
            root.check(autoWidget.placementStrategy === "leastBusy",
                "Non-drag click clobbered leastBusy strategy to " + autoWidget.placementStrategy)
            root.check(DesktopWidgetLayout.value("eDP-1", "clock", "placementStrategy", "") === "leastBusy",
                "Persisted clock placementStrategy was clobbered on click!")

            mousePress(zoneWidget, 100, 50)
            wait(10)
            mouseRelease(zoneWidget, 100, 50)
            wait(80)
            root.check(zoneWidget.placementStrategy === "topRight",
                "Non-drag click clobbered topRight strategy to " + zoneWidget.placementStrategy)

            // Edit Desktop wallpaper preview cycle + click during preview must preserve placementStrategy
            Wallpapers.internalPreviewMonitor = "eDP-1"
            Wallpapers.internalPreviewPath = "/tmp/alis-req80-preview.png"
            wait(40)
            root.check(Wallpapers.internalPreviewActive === true, "internalPreviewActive did not activate")
            mousePress(autoWidget, 100, 50)
            wait(10)
            mouseRelease(autoWidget, 100, 50)
            wait(60)
            root.check(autoWidget.placementStrategy === "leastBusy",
                "Clicking widget during wallpaper preview clobbered placementStrategy to " + autoWidget.placementStrategy)
            Wallpapers.internalPreviewPath = ""
            Wallpapers.internalPreviewMonitor = ""
            wait(60)
            root.check(Wallpapers.internalPreviewActive === false, "internalPreviewActive did not clear")
            root.check(autoWidget.placementStrategy === "leastBusy" && zoneWidget.placementStrategy === "topRight",
                "Wallpaper preview cycle mutated placementStrategy")

            // Actual drag on leastBusy switches to free; actual drag on zone snaps to zone
            const ax0 = Math.round(autoWidget.x + 100)
            const ay0 = Math.round(autoWidget.y + 50)
            mousePress(widgetWin, ax0, ay0)
            wait(15)
            mouseMove(widgetWin, ax0 + 12, ay0 + 12)
            wait(15)
            mouseMove(widgetWin, ax0 + 45, ay0 + 40)
            wait(25)
            mouseRelease(widgetWin, ax0 + 45, ay0 + 40)
            tryVerify(() => autoWidget.placementStrategy === "free", 1500,
                "Real drag (>6px) on leastBusy did not convert to free (stuck at " + autoWidget.placementStrategy + ")")

            const zx0 = Math.round(zoneWidget.x + 100)
            const zy0 = Math.round(zoneWidget.y + 50)
            mousePress(widgetWin, zx0, zy0)
            wait(15)
            mouseMove(widgetWin, zx0 + 12, zy0 + 12)
            wait(15)
            mouseMove(widgetWin, zx0 + 45, zy0 + 40)
            wait(25)
            mouseRelease(widgetWin, zx0 + 45, zy0 + 40)
            wait(80)
            root.check(zoneWidget._snapZones.indexOf(zoneWidget.placementStrategy) >= 0,
                "Real drag on zone widget should remain snapped to a zone, got " + zoneWidget.placementStrategy)
            GlobalStates.setWidgetEditMode(false)
            widgetWin.visible = false
        }

        function runAll() {
            try {
                tryVerify(() => Config.ready && barWin.visible && popupWin.visible && editorWin.visible && widgetWin.visible,
                    6000, "Windows/Config not ready")
                GlobalStates.deferredPanelsReady = true
                test_01_island_dock_active_window_edge_trigger_and_focus()
                test_02_edit_discard_confirm_island_liquidmorph()
                test_03_edit_desktop_preset_drag_reorder()
                test_04_preserved_placement_strategy_on_click_and_preview()
                console.info("REQUEST80_AND_ISLAND_DOCK_RUNTIME_PASS checks=" + root.checks)
                Qt.quit()
            } catch (err) {
                console.error("REQUEST80_TEST_FAIL:", err.message, err.stack)
                Qt.exit(1)
            }
        }
    }

    Timer {
        interval: 150
        running: true
        repeat: false
        onTriggered: tc.runAll()
    }
}
'''


def check_qml_runtime() -> None:
    sys.path.insert(0, str(ROOT / "scripts"))
    from native_test_session import private_wayland, run_qs

    with tempfile.TemporaryDirectory(prefix="alis-req80-dock-rt-") as tmp:
        folder = Path(tmp)
        for name in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / name).symlink_to(ROOT / name)
        (folder / "shell.qml").write_text(QML, encoding="utf-8")

        with private_wayland(folder, capture_focus=False) as env:
            if not env:
                print("SKIP: private compositor unavailable for Request #80 / Dock runtime test")
                return
            for cfg_name in ("config/alis", "config/illogical-impulse"):
                cfg = folder / cfg_name
                cfg.mkdir(parents=True, exist_ok=True)
                data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
                data["abyss"]["companion"]["enabled"] = False
                (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")
            env.pop("QT_QUICK_BACKEND", None)
            res = run_qs(folder, env, timeout=45)

        out = res.stdout + "\n" + res.stderr
        bad = (
            "REQUEST80_TEST_FAIL",
            "FAIL!",
            "ReferenceError:",
            "TypeError:",
            "Unable to assign",
            "is not a type",
            "Failed to load configuration",
        )
        if res.returncode != 0 or "REQUEST80_AND_ISLAND_DOCK_RUNTIME_PASS" not in out or any(t in out for t in bad):
            sys.stderr.write(out)
            raise SystemExit(1)
        for line in out.splitlines():
            if "REQUEST80_AND_ISLAND_DOCK_RUNTIME_PASS" in line:
                print(line.strip())


def check_niri_native_pointer_focus_and_edge_trigger() -> None:
    sys.path.insert(0, str(ROOT / "scripts"))
    import signal
    import time
    from native_test_session import private_wayland
    from native_wayland_input import native_input

    niri_qml = r'''//@ pragma ShellId alis-niri-dock-native-test
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss

ShellRoot {
    id: root
    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.shellEntryReady = true
        GlobalStates.deferredPanelsReady = true
    }

    AbyssPerimeter {
        id: perim
    }

    FloatingWindow {
        id: clientWin
        title: "ActiveClientProbe"
        visible: true
        implicitWidth: 1280
        implicitHeight: 800
        color: "#1a222d"

        property int clickCount: 0
        property real lastClickX: -1
        property real lastClickY: -1

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            onClicked: mouse => {
                clientWin.clickCount++
                clientWin.lastClickX = mouse.x
                clientWin.lastClickY = mouse.y
            }
        }
    }

    IpcHandler {
        target: "dockNativeTest"
        function snapshot(): string {
            const host = (perim.outputHosts ?? [])[0] ?? null
            const bar = host?.widthModuleLayer ?? null
            const dockRec = bar ? (bar.presentedLayoutRecords ?? []).find(r => r && r.kind === "dock") : null
            const dockMod = bar && dockRec ? bar.itemForId(dockRec.id) : null
            const rects = []
            function collect(r) {
                if (!r) return
                if (r.width > 0 && r.height > 0) rects.push({x: r.x, y: r.y, w: r.width, h: r.height})
                const kids = r.regions ?? []
                for (let i = 0; i < kids.length; ++i) collect(kids[i])
            }
            if (bar) {
                for (const r of (bar.autoHideTriggerRegions ?? [])) collect(r)
            }
            return JSON.stringify({
                hostReady: Boolean(host && host.presented && host.nativeFieldReady),
                w: host?.width ?? 0,
                h: host?.height ?? 0,
                scale: host?.devicePixelRatio ?? 1,
                hasActiveWindow: Boolean(bar?.hasActiveWindow),
                hoverRegionWidth: Number(Config.options?.bar?.autoHide?.hoverRegionWidth ?? -1),
                activeThick: Number(bar?.activeWindowEdgeTriggerThickness ?? -1),
                dockRect: dockRec?.content ? { x: dockRec.content.x, y: dockRec.content.y, w: dockRec.content.width, h: dockRec.content.height } : null,
                dockRevealed: Boolean(dockMod?.autoHideRevealed),
                triggerRects: rects,
                clientClicks: clientWin.clickCount,
                clientLastClick: [clientWin.lastClickX, clientWin.lastClickY]
            })
        }
        function setHoverRegionWidth(px: int): void {
            Config.setNestedValue("bar.autoHide.hoverRegionWidth", px)
        }
        function quit(): void { Qt.quit() }
    }
}
'''

    with tempfile.TemporaryDirectory(prefix="alis-niri-dock-ptr-") as tmp:
        folder = Path(tmp)
        for name in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / name).symlink_to(ROOT / name)
        (folder / "shell.qml").write_text(niri_qml, encoding="utf-8")

        with private_wayland(folder, need_niri=True) as env:
            if not env:
                print("SKIP: private Niri unavailable for native pointer Dock test")
                return
            outputs = json.loads(subprocess.check_output(["niri", "msg", "--json", "outputs"], env=env, text=True, timeout=4))
            out_name = next(iter(outputs.values()))["name"]

            cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            cfg["panelFamily"] = "abyss"
            cfg["abyss"]["companion"]["enabled"] = False
            cfg["abyss"]["perimeter"]["thickness"] = 10
            cfg["bar"]["autoHide"]["enable"] = False
            cfg["bar"]["autoHide"]["hoverRegionWidth"] = 2
            cfg["abyss"]["modules"]["outputLayouts"] = [{
                "outputName": out_name,
                "dockModuleMigrated": True,
                "unifiedLaunchersConfigured": True,
                "edgeThicknesses": {"top": 0, "right": 0, "bottom": 0, "left": 0},
                "edgeWidthAffectsModules": {"top": False, "right": False, "bottom": False, "left": False},
                "placements": [{
                    "id": "dock",
                    "kind": "dock",
                    "edge": "bottom",
                    "position": 0.5,
                    "alignment": "center",
                    "enabled": True,
                    "detached": True,
                    "autoHide": True,
                    "autoHidePushWindows": False,
                    "settings": {"height": 60, "iconSize": 35, "showOnDesktop": True, "pinnedApps": ["firefox", "kitty"]}
                }]
            }]
            for rel in ("config/alis/config.json", "config/alis-framework/alis/config.json", "config/illogical-impulse/config.json"):
                p = folder / rel
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text(json.dumps(cfg), encoding="utf-8")

            log = folder / "qs-niri.log"
            with log.open("w") as stream:
                proc = subprocess.Popen(
                    ["dbus-run-session", "--", "qs", "-p", str(folder), "--no-color"],
                    env=env, stdout=stream, stderr=subprocess.STDOUT, start_new_session=True
                )

            def snap():
                r = subprocess.run(["qs", "-p", str(folder), "ipc", "call", "dockNativeTest", "snapshot"],
                                   env=env, capture_output=True, text=True, timeout=3)
                if r.returncode != 0:
                    raise RuntimeError(r.stderr)
                return json.loads(r.stdout)

            try:
                for _ in range(100):
                    try:
                        s = snap()
                        if s["hostReady"] and s["dockRect"] and not s["dockRevealed"]:
                            break
                    except Exception:
                        pass
                    time.sleep(0.12)
                else:
                    raise AssertionError("Niri AbyssPerimeter did not settle: " + log.read_text()[-2000:])

                wins = json.loads(subprocess.check_output(["niri", "msg", "--json", "windows"], env=env, text=True, timeout=4))
                cwin = next(w for w in wins if w["title"] == "ActiveClientProbe")
                win_id = int(cwin["id"])
                subprocess.run(["niri", "msg", "action", "focus-window", "--id", str(win_id)], env=env, check=True)
                if not cwin.get("is_floating", False):
                    subprocess.run(["niri", "msg", "action", "toggle-window-floating"], env=env, check=True)
                subprocess.run(["niri", "msg", "action", "set-window-width", "90%"], env=env, check=True)
                subprocess.run(["niri", "msg", "action", "set-window-height", "90%"], env=env, check=True)

                with native_input(folder, env) as ptr:
                    if ptr is None:
                        print("SKIP: virtual pointer unavailable for native Niri Dock test")
                        return
                    for scale in ("1.0", "1.5"):
                        subprocess.run(["niri", "msg", "output", out_name, "scale", scale], env=env, check=True)
                        s0 = None
                        for _ in range(40):
                            time.sleep(0.08)
                            cur = snap()
                            if cur["hostReady"] and cur["dockRect"] and not cur["dockRevealed"] and cur["triggerRects"]:
                                s0 = cur
                                break
                        assert s0 is not None, f"Perimeter did not settle at scale={scale}: {snap()}"
                        w, h = s0["w"], s0["h"]
                        wins_now = json.loads(subprocess.check_output(["niri", "msg", "--json", "windows"], env=env, text=True, timeout=4))
                        cw_now = next(item for item in wins_now if int(item["id"]) == win_id)
                        win_w, win_h = cw_now["layout"]["window_size"]
                        move_x = max(0, int(round((w - win_w) * 0.5)))
                        move_y = max(0, int(round(h - win_h)))
                        subprocess.run(["niri", "msg", "action", "focus-window", "--id", str(win_id)], env=env, check=True)
                        subprocess.run(["niri", "msg", "action", "move-floating-window", "-x", str(move_x), "-y", str(move_y)], env=env, check=True)
                        time.sleep(0.15)
                        s0 = snap()
                        dr = s0["dockRect"]
                        mid_x = dr["x"] + dr["w"] * 0.5
                        assert s0["hostReady"], f"Expected non-fullscreen active window to keep perimeter presented at scale={scale}: {s0}"
                        assert s0["hasActiveWindow"], f"Expected hasActiveWindow=True at scale={scale}: {s0}"
                        assert s0["triggerRects"] and s0["triggerRects"][0]["h"] == 2, f"Expected 2px trigger at scale={scale}: {s0}"

                        # With default hoverRegionWidth=2, h-30, h-10, h-3 all pass straight through to client window!
                        before_clicks = s0["clientClicks"]
                        for dy in (round(h - (dr["y"] + dr["h"] * 0.5)), 10, 3):
                            ptr.move(mid_x, h - dy, w, h)
                            time.sleep(0.12)
                            ptr.click(272)
                            time.sleep(0.08)
                            st = snap()
                            assert not st["dockRevealed"], f"Dock prematurely revealed at h-{dy} scale={scale}"
                            before_clicks += 1
                            assert st["clientClicks"] == before_clicks, f"Active window click swallowed at h-{dy} scale={scale}: {st}"

                        # Touch actual bottom edge (h-1): Dock must reveal
                        ptr.move(mid_x, h - 1, w, h)
                        for _ in range(20):
                            time.sleep(0.05)
                            if snap()["dockRevealed"]:
                                break
                        assert snap()["dockRevealed"], f"Dock failed to reveal at bottom edge h-1 scale={scale}"

                        # Leave onto active window, wait for auto-hide, and verify click-through re-arms dynamically!
                        ptr.move(mid_x, dr["y"] - 24, w, h)
                        for _ in range(30):
                            time.sleep(0.05)
                            if not snap()["dockRevealed"]:
                                break
                        assert not snap()["dockRevealed"], f"Dock failed to auto-hide scale={scale}"
                        ptr.move(mid_x, h - 3, w, h)
                        time.sleep(0.10)
                        ptr.click(272)
                        time.sleep(0.08)
                        before_clicks += 1
                        assert snap()["clientClicks"] == before_clicks, f"Post-hide click swallowed at h-3 scale={scale}"

                        # Move pointer away above Dock before changing hoverRegionWidth=12 (cursor was at h-3!)
                        ptr.move(mid_x, dr["y"] - 24, w, h)
                        time.sleep(0.08)

                        # Also verify oversized hoverRegionWidth=12 clamps trigger <= 4px (h-6 passes through, h-3 reveals)
                        subprocess.check_call(["qs", "-p", str(folder), "ipc", "call", "dockNativeTest", "setHoverRegionWidth", "12"], env=env)
                        s_capped = None
                        for _ in range(20):
                            time.sleep(0.05)
                            cur = snap()
                            if cur["triggerRects"] and cur["triggerRects"][0]["h"] == 4 and not cur["dockRevealed"]:
                                s_capped = cur
                                break
                        assert s_capped is not None, f"Expected clamped 4px trigger at scale={scale}: {snap()}"
                        ptr.move(mid_x, h - 6, w, h)
                        time.sleep(0.10)
                        ptr.click(272)
                        time.sleep(0.08)
                        before_clicks += 1
                        st_h6 = snap()
                        assert not st_h6["dockRevealed"], f"hoverRegionWidth=12 revealed at h-6 scale={scale}: {st_h6}"
                        assert st_h6["clientClicks"] == before_clicks, f"hoverRegionWidth=12 leaked at h-6 scale={scale}: {st_h6}"
                        ptr.move(mid_x, h - 3, w, h)
                        for _ in range(20):
                            time.sleep(0.05)
                            if snap()["dockRevealed"]:
                                break
                        assert snap()["dockRevealed"], f"Clamped 4px trigger failed to reveal at h-3 scale={scale}"
                        ptr.move(mid_x, dr["y"] - 24, w, h)
                        for _ in range(30):
                            time.sleep(0.05)
                            if not snap()["dockRevealed"]:
                                break
                        subprocess.check_call(["qs", "-p", str(folder), "ipc", "call", "dockNativeTest", "setHoverRegionWidth", "2"], env=env)
                        for _ in range(20):
                            time.sleep(0.05)
                            cur = snap()
                            if cur["triggerRects"] and cur["triggerRects"][0]["h"] == 2:
                                break

                subprocess.run(["qs", "-p", str(folder), "ipc", "call", "dockNativeTest", "quit"], env=env, capture_output=True, timeout=3)
                proc.wait(timeout=4)
                print("NIRI_NATIVE_POINTER_DOCK_PASS")
            finally:
                if proc.poll() is None:
                    os.killpg(proc.pid, signal.SIGTERM)
                    proc.wait(timeout=3)


def main() -> int:
    check_static_contracts()
    print("STATIC_CONTRACTS_PASS")
    check_js_unit_contracts()
    check_wallfx_refine_python()
    check_qml_runtime()
    check_niri_native_pointer_focus_and_edge_trigger()
    print("REQUEST80_AND_ISLAND_DOCK_ALL_PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
