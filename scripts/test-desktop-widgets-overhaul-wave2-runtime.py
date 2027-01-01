#!/usr/bin/env python3
"""100% silent zero-focus end-to-end verification for Desktop Widgets overhaul & Edit Desktop:
1. Behind Wallpaper Subject pixel accuracy on real Background.qml with active grading + flipH + dim.
2. Single-line Surface Preset & Palette pills with zero clipping across 264/296/320px dock widths.
3. Cookie style removal from Desktop Widgets + legacy "cookie" / "Cookie4Sided" read-time fallback.
4. Complete Quick Controls removal (toolbar button, context menu, ManifestPopover.qml, GlobalStates).
5. Smart obstacle-aware grid bounds, dot carving, obstacle dodging, and empty edge-space placement.
6. Smart multi-widget ranked placement (1st/2nd/3rd mostBusy & leastBusy via Rust + Python + QML,
   and multi-widget non-overlapping zone slots).
7. Per-preset Desktop Widgets capture, switching, undo, Esc restore, Done persistence, delete cleanup,
   and global powerSaving/editGrid preservation.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import native_test_session as nts  # noqa: E402


def write_rgba_png(path: Path, width: int, height: int, pixel_fn) -> None:
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        for x in range(width):
            r, g, b, a = pixel_fn(x, y)
            raw.extend((r & 255, g & 255, b & 255, a & 255))

    def chunk(tag: bytes, data: bytes) -> bytes:
        crc = zlib.crc32(tag + data) & 0xFFFFFFFF
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", crc)

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")
    path.write_bytes(png)


def read_png_pixel(path: Path, px: int, py: int) -> tuple[int, int, int, int]:
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", f"not a PNG: {path}"
    pos = 8
    width = height = bit_depth = color_type = 0
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack(">I", data[pos:pos + 4])[0]
        tag = data[pos + 4:pos + 8]
        payload = data[pos + 8:pos + 8 + length]
        pos += 12 + length
        if tag == b"IHDR":
            width, height, bit_depth, color_type = struct.unpack(">IIBB", payload[:10])
        elif tag == b"IDAT":
            idat.extend(payload)
        elif tag == b"IEND":
            break
    assert bit_depth == 8 and color_type in (2, 6), f"unsupported PNG mode depth={bit_depth} type={color_type}"
    bpp = 4 if color_type == 6 else 3
    stride = width * bpp
    raw = zlib.decompress(bytes(idat))
    prev = bytearray(stride)
    idx = 0
    for y in range(height):
        flt = raw[idx]
        idx += 1
        row = bytearray(raw[idx:idx + stride])
        idx += stride
        if flt == 1:
            for i in range(bpp, stride):
                row[i] = (row[i] + row[i - bpp]) & 255
        elif flt == 2:
            for i in range(stride):
                row[i] = (row[i] + prev[i]) & 255
        elif flt == 3:
            for i in range(stride):
                left = row[i - bpp] if i >= bpp else 0
                row[i] = (row[i] + ((left + prev[i]) >> 1)) & 255
        elif flt == 4:
            for i in range(stride):
                a = row[i - bpp] if i >= bpp else 0
                b = prev[i]
                c = prev[i - bpp] if i >= bpp else 0
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                row[i] = (row[i] + pr) & 255
        if y == py:
            off = px * bpp
            return (row[off], row[off + 1], row[off + 2], row[off + 3] if bpp == 4 else 255)
        prev = row
    raise ValueError(f"pixel ({px},{py}) out of bounds ({width}x{height})")


def verify_static_and_js() -> None:
    # 1. Quick Controls & Cookie removal static checks
    assert not (ROOT / "modules/background/widgets/ManifestPopover.qml").exists(), "ManifestPopover.qml must be deleted"
    qmldir = (ROOT / "modules/background/widgets/qmldir").read_text(encoding="utf-8")
    assert "ManifestPopover" not in qmldir, "ManifestPopover must not be in widgets/qmldir"
    abw = (ROOT / "modules/background/widgets/AbstractBackgroundWidget.qml").read_text(encoding="utf-8")
    for forbidden in ("popoverBtn", "editPopoverPanel", "editPopoverContent", "desktopWidgetQuickControls", 'Quick controls'):
        assert forbidden not in abw, f"AbstractBackgroundWidget.qml must not retain {forbidden}"
    clock_src = (ROOT / "modules/background/widgets/clock/ClockWidget.qml").read_text(encoding="utf-8")
    assert "CookieClock" not in clock_src and "cookieClockLoader" not in clock_src, "ClockWidget must not mount CookieClock"
    cfg_src = (ROOT / "modules/common/Config.qml").read_text(encoding="utf-8")
    assert 'property string shape: "Cookie4Sided"' not in cfg_src, "customImage.shape default must not be Cookie4Sided"

    # 2. Node.js tests for DesktopWidgetGridPlacement.js & AbyssLayoutPresets.js desktopWidgets
    assert shutil.which("node"), "node is required"
    grid_js = re.sub(
        r"^\.pragma\s+library\s*$", "",
        (ROOT / "modules/background/widgets/DesktopWidgetGridPlacement.js").read_text(encoding="utf-8"),
        flags=re.MULTILINE,
    )
    layout_js = re.sub(
        r"^\.pragma\s+library\s*$", "",
        (ROOT / "modules/abyss/looks/AbyssLayout.js").read_text(encoding="utf-8"),
        flags=re.MULTILINE,
    )
    presets_js = re.sub(
        r"^\.pragma\s+library\s*$", "",
        (ROOT / "modules/abyss/looks/AbyssLayoutPresets.js").read_text(encoding="utf-8"),
        flags=re.MULTILINE,
    )

    node_script = grid_js + r"""
const assert = require('node:assert/strict');

// Smart grid bounds with thin 6px Abyss perimeter unlocks full empty edges around Islands
const bounds = computeGridBounds(1920, 1080, { left: 6, top: 6, right: 6, bottom: 6 }, 8);
assert.deepEqual(bounds, { left: 14, top: 14, right: 1906, bottom: 1066, width: 1892, height: 1052 });

const topIsland = { x: 760, y: 12, width: 400, height: 42 };
const innerModuleDup = { x: 800, y: 14, width: 120, height: 38 };
const bottomDock = { x: 720, y: 1006, width: 480, height: 64 };
const obstacles = normalizeObstacles([topIsland, innerModuleDup, bottomDock], 1920, 1080);
// Subsumed inner module rect must be deduplicated cleanly so exclusion outlines never double-paint
assert.equal(obstacles.length, 2, `expected subsumed rect deduplicated, got ${obstacles.length}`);

// Grid dot carving skips only inside actual modules/islands, NOT empty edge spaces
assert.equal(pointInObstacles(960, 30, obstacles, 4), true);
assert.equal(pointInObstacles(120, 30, obstacles, 4), false);
assert.equal(pointInObstacles(1760, 1030, obstacles, 4), false);

// Snapping allows placing widgets in empty top-left / top-right / bottom-left / bottom-right edges
const emptyTopLeft = snapAndAvoidObstacles(20, 18, 220, 96, bounds, obstacles, 32, true, 12, 8);
assert.equal(emptyTopLeft.avoided, false);
assert.ok(emptyTopLeft.y <= 20, `expected widget near top edge, got y=${emptyTopLeft.y}`);
assert.ok(emptyTopLeft.x <= 20, `expected widget near left edge, got x=${emptyTopLeft.x}`);

const emptyBottomRight = snapAndAvoidObstacles(1670, 960, 220, 96, bounds, obstacles, 32, true, 12, 8);
assert.equal(emptyBottomRight.avoided, false);
assert.ok(emptyBottomRight.y >= 950, `expected widget near bottom edge, got y=${emptyBottomRight.y}`);
assert.ok(rectIsFree(emptyBottomRight.x, emptyBottomRight.y, 220, 96, obstacles, 8));

// Dropping directly onto top-center Island cleanly dodges outside the Island without overlap
const ontoIsland = snapAndAvoidObstacles(860, 14, 220, 96, bounds, obstacles, 32, true, 12, 8);
assert.equal(ontoIsland.avoided, true);
assert.ok(rectIsFree(ontoIsland.x, ontoIsland.y, 220, 96, obstacles, 8),
    `expected dodge clear of topIsland, got (${ontoIsland.x},${ontoIsland.y})`);

// 3 widgets sharing topRight zone receive 3 non-overlapping positions inside bounds
const placedZone = [];
for (let i = 0; i < 3; ++i) {
    const slot = resolveZoneSlot('topRight', 220, 100, bounds, obstacles, placedZone, 12, 12);
    assert.ok(rectIsFree(slot.x, slot.y, 220, 100, obstacles, 12), `zone ${i} hit obstacle`);
    assert.ok(rectIsFree(slot.x, slot.y, 220, 100, placedZone, 12), `zone ${i} overlapped prior widget`);
    placedZone.push({ x: slot.x, y: slot.y, width: 220, height: 100 });
}

// Widget on topCenter avoids the top-center Island cleanly
const tcSlot = resolveZoneSlot('topCenter', 240, 100, bounds, obstacles, [], 12, 12);
assert.ok(rectIsFree(tcSlot.x, tcSlot.y, 240, 100, obstacles, 12));
assert.ok(tcSlot.y >= topIsland.y + topIsland.height + 12 - 1);

console.log('SMART_GRID_JS_PASS');
"""
    res = subprocess.run(["node", "-"], input=node_script, capture_output=True, text=True, check=True)
    assert "SMART_GRID_JS_PASS" in res.stdout, res.stdout

    presets_node = (
        layout_js
        + "\nconst LayoutHelper = { normalize, checkedBatch, saveProfile, resolve, cavaStyles, normalizeCavaStyle };\n"
        + presets_js
        + r"""
const assert = require('node:assert/strict');

// Legacy presets without desktopWidgets keep key absent
assert.equal(normalizeDesktopWidgets(undefined), null);
assert.equal(normalizeDesktopWidgets(null), null);
const builtIns = builtInPresets(LayoutHelper);
assert.equal(Object.prototype.hasOwnProperty.call(builtIns[0], 'desktopWidgets'), false);

// Capture excludes global powerSaving / editGrid / surfaceSchemaVersion
const snapA = captureDesktopWidgets({
    background: {
        widgets: {
            surfaceSchemaVersion: 2,
            powerSaving: { enable: true, pauseOnFullscreen: true },
            editGrid: { size: 40, snap: true },
            clock: { enable: true, x: 120, y: 80, placementStrategy: 'free' },
            weather: { enable: true, placementStrategy: 'mostBusy' },
            layerOrder: ['eDP-1::clock'],
            outputOverrides: []
        }
    }
}, { myWidget: { enable: true, x: 50, y: 50 } });
assert.equal(Object.prototype.hasOwnProperty.call(snapA.widgets, 'powerSaving'), false);
assert.equal(Object.prototype.hasOwnProperty.call(snapA.widgets, 'editGrid'), false);
assert.equal(snapA.widgets.clock.enable, true);
assert.equal(snapA.custom.myWidget.enable, true);
assert.equal(countEnabledDesktopWidgets(snapA), 3);

// Empty baseline disables all builtin & custom widgets and resets per-widget fields cleanly
const emptyB = emptyDesktopWidgetsBaseline({ myWidget: { enable: true, x: 50, y: 50 } });
assert.equal(countEnabledDesktopWidgets(emptyB), 0);
assert.equal(emptyB.widgets.clock.enable, false);
assert.equal(emptyB.widgets.clock.behindSubject, false);
assert.equal(emptyB.widgets.clock.placementStrategy, 'free');
assert.equal(emptyB.widgets.clock.palette.primary, 'primary');
assert.equal(emptyB.custom.myWidget.enable, false);

// Config writes reset omitted keys to defaults (zero leakage from outgoing preset) without touching powerSaving/editGrid
const writesB = desktopWidgetsConfigWrites(emptyB, { myWidget: { enable: true, x: 50 } });
assert.equal(writesB['background.widgets'].clock.enable, false);
assert.equal(writesB['background.widgets'].clock.x, 100);
assert.equal(writesB['background.widgets'].clock.behindSubject, false);
assert.equal(writesB['background.widgets'].weather.enable, false);
assert.equal(writesB['background.widgets.custom'].myWidget.enable, false);
assert.equal(Object.prototype.hasOwnProperty.call(writesB['background.widgets'], 'powerSaving'), false);

// Legacy activePresetId="" upgrade matching detects matching preset so existing widgets are preserved
const matchedBuiltIn = matchPresetId(builtIns[0].modules.placements, builtIns[0].companion.edge, builtIns, LayoutHelper);
assert.equal(matchedBuiltIn, builtIns[0].id);

// Preset map upsert/get/remove roundtrip
let map = upsertPresetDesktopWidgets([], 'builtin-main', snapA);
assert.equal(getPresetDesktopWidgets(map, 'builtin-main').widgets.clock.x, 120);
map = removePresetDesktopWidgets(map, 'builtin-main');
assert.equal(getPresetDesktopWidgets(map, 'builtin-main'), null);

// capturePreset embeds desktopWidgets cleanly
const presetA = capturePreset('Desk A', {
    draft: [{ id: 'clock', kind: 'clock', edge: 'top', position: 0.5, enabled: true }],
    desktopWidgets: snapA
}, LayoutHelper);
assert.equal(presetA.desktopWidgets.widgets.clock.x, 120);
console.log('PER_PRESET_WIDGETS_JS_PASS');
"""
    )
    res2 = subprocess.run(["node", "-"], input=presets_node, capture_output=True, text=True, check=True)
    assert "PER_PRESET_WIDGETS_JS_PASS" in res2.stdout, res2.stdout
    print("STATIC_AND_JS_PASS")


def verify_rust_and_python_ranked_placement() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-region-rank-") as tmp_s:
        tmp = Path(tmp_s)
        img_path = tmp / "patches.png"
        # 600x300 wallpaper with 3 distinct busy patches (strongest left, 2nd center, 3rd right)
        def pix(x: int, y: int):
            if 40 <= x < 160 and 90 <= y < 210:
                v = 255 if (x + y) % 2 == 0 else 0
                return (v, v, v, 255)
            if 240 <= x < 360 and 90 <= y < 210:
                v = 215 if (x + y) % 2 == 0 else 40
                return (v, v, v, 255)
            if 440 <= x < 560 and 90 <= y < 210:
                v = 175 if (x + y) % 2 == 0 else 80
                return (v, v, v, 255)
            return (128, 128, 128, 255)

        write_rgba_png(img_path, 600, 300, pix)

        def check_backend(cmd_prefix: list[str], label: str) -> None:
            # 1. --top-k 3 busiest -> 3 ranked non-overlapping patches
            p1 = subprocess.run(
                cmd_prefix + [
                    "--screen-width", "600", "--screen-height", "300",
                    "--width", "100", "--height", "100",
                    "--min-x", "10", "--min-y", "10", "--max-x", "590", "--max-y", "290",
                    "--exclude-gap", "12", "--top-k", "3", "--busiest", str(img_path),
                ],
                capture_output=True, text=True, check=True,
            )
            d1 = json.loads(p1.stdout)
            cands = d1.get("candidates", [])
            assert len(cands) == 3, f"{label}: expected 3 candidates, got {d1}"
            assert cands[0]["variance"] > cands[1]["variance"] > cands[2]["variance"], f"{label}: non-monotonic {cands}"
            assert 40 <= cands[0]["center_x"] <= 160, f"{label}: rank 1 wrong patch {cands[0]}"
            assert 240 <= cands[1]["center_x"] <= 360, f"{label}: rank 2 wrong patch {cands[1]}"
            assert 440 <= cands[2]["center_x"] <= 560, f"{label}: rank 3 wrong patch {cands[2]}"

            # 2. Sequential --exclude picks 2nd busiest then 3rd busiest
            ex1 = f"{cands[0]['x']},{cands[0]['y']},100,100"
            p2 = subprocess.run(
                cmd_prefix + [
                    "--screen-width", "600", "--screen-height", "300",
                    "--width", "100", "--height", "100",
                    "--min-x", "10", "--min-y", "10", "--max-x", "590", "--max-y", "290",
                    "--exclude-gap", "12", "--exclude", ex1, "--busiest", str(img_path),
                ],
                capture_output=True, text=True, check=True,
            )
            d2 = json.loads(p2.stdout)
            assert 240 <= d2["center_x"] <= 360, f"{label}: 2nd sequential wrong patch {d2}"

            ex2 = f"{d2['center_x'] - 50},{d2['center_y'] - 50},100,100"
            p3 = subprocess.run(
                cmd_prefix + [
                    "--screen-width", "600", "--screen-height", "300",
                    "--width", "100", "--height", "100",
                    "--min-x", "10", "--min-y", "10", "--max-x", "590", "--max-y", "290",
                    "--exclude-gap", "12", "--exclude", ex1, "--exclude", ex2, "--busiest", str(img_path),
                ],
                capture_output=True, text=True, check=True,
            )
            d3 = json.loads(p3.stdout)
            assert 440 <= d3["center_x"] <= 560, f"{label}: 3rd sequential wrong patch {d3}"

        check_backend([str(ROOT / "native/bin/alis-theme"), "--least-busy-region"], "rust-alis-theme")
        venv_py = Path.home() / ".local/state/alis-framework/alis/.venv/bin/python3"
        py_bin = str(venv_py) if venv_py.is_file() else sys.executable
        check_backend([py_bin, str(ROOT / "scripts/images/least_busy_region.py")], "python-fallback")
        print("RUST_AND_PYTHON_RANKED_PLACEMENT_PASS")


def verify_ui_single_line_and_presets_offscreen() -> None:
    qml = r'''
import QtQuick
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.background.widgets
import qs.modules.background.widgets.clock
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks

Window {
    id: win
    visible: true
    width: 1920
    height: 1080
    color: "#0b1114"

    readonly property string outputName: Quickshell.screens[0]?.name ?? "ED_WAVE2"
    readonly property var nativeInsets: ({ left: 6, top: 6, right: 6, bottom: 6 })
    property int dockTestWidth: 236

    function fail(msg) {
        console.error("WAVE2_OFFSCREEN_FAIL:", msg)
        Qt.exit(1)
    }
    function check(ok, msg) {
        if (!ok) fail(msg)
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
    function collectTexts(item, out) {
        if (!item || !item.visible) return
        if (typeof item.text === "string" && item.text.length > 0 && item.font)
            out.push(item.text)
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i)
            collectTexts(kids[i], out)
    }
    function checkRowSingleLine(row, label) {
        check(row !== null, label + " not found")
        const btns = []
        const kids = row.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const k = kids[i]
            if (k && k.visible && k.width > 0 && k.height > 0 && typeof k.toggled === "boolean")
                btns.push(k)
        }
        check(btns.length === 4, label + " expected 4 pills, got " + btns.length)
        const baseY = btns[0].y
        for (let i = 0; i < btns.length; ++i) {
            const b = btns[i]
            check(Math.abs(b.y - baseY) <= 1.5, label + " pill " + i + " wrapped to y=" + b.y + " vs " + baseY)
            check(b.x >= -1 && b.x + b.width <= row.width + 2,
                label + " pill " + i + " overflowed row width " + row.width + " (x=" + b.x + " w=" + b.width + ")")
            check(b.width >= 40, label + " pill " + i + " crushed to w=" + b.width)
            let labelNode = null
            function findLabel(it) {
                if (!it || labelNode) return
                if (typeof it.truncated === "boolean" && typeof it.text === "string" && it.text.length > 0 && it.font && it.font.family !== "Material Symbols Rounded") {
                    labelNode = it
                    return
                }
                const ch = it.children ?? []
                for (let j = 0; j < ch.length; ++j) findLabel(ch[j])
            }
            findLabel(b)
            check(labelNode !== null, label + " pill " + i + " missing label text")
            check(labelNode.width >= 16 && !labelNode.truncated,
                label + " pill " + i + " text '" + labelNode.text + "' collapsed/truncated (w=" + labelNode.width + " impW=" + labelNode.implicitWidth + " trunc=" + labelNode.truncated + ")")
        }
    }

    Item {
        id: panelHost
        width: win.dockTestWidth
        height: 760
        WidgetManagerPanel {
            id: mgr
            anchors.fill: parent
            embeddedSurface: true
            outputName: win.outputName
            screenWidth: 1920
            screenHeight: 1080
        }
    }

    // Legacy "cookie" style clock must render digital cleanly with zero Quick Controls
    ClockWidget {
        id: legacyClock
        outputName: win.outputName
        screenWidth: 1920
        screenHeight: 1080
        scaledScreenWidth: 1920
        scaledScreenHeight: 1080
        wallpaperScale: 1
    }

    // AbyssEdgeEditor for live per-preset Desktop Widgets testing
    AbyssSurfaceController {
        id: liquid
        outputName: win.outputName
        outputWidth: win.width
        outputHeight: win.height
        presented: true
        presentationItem: field
        edgeInsets: win.nativeInsets
    }
    Item { id: field; anchors.fill: parent }
    AbyssBar {
        id: bar
        anchors.fill: parent
        outputName: win.outputName
        edge: "top"
        liquidController: liquid
        basePaintInsets: win.nativeInsets
        editing: editor.visible
        draftPlacements: editor.visible ? editor.draft : null
        draftOptions: editor.visible ? editor.draftOptions : null
    }
    AbyssEdgeEditor {
        id: editor
        anchors.fill: parent
        visible: false
        outputName: win.outputName
        moduleLayer: bar
        controller: liquid
        edgeInsets: win.nativeInsets
    }

    property int step: 0
    Timer {
        interval: 120
        running: true
        repeat: true
        onTriggered: {
            if (!Config.ready) return
            step++
            if (step === 1) {
                // Verify legacy cookie style fallback & no Quick Controls on ClockWidget
                Config.setNestedValues({
                    "background.widgets.clock.enable": true,
                    "background.widgets.clock.style": "cookie",
                    "background.widgets.clock.x": 555,
                    "background.widgets.clock.y": 333,
                    "background.widgets.clock.behindSubject": true,
                    "background.widgets.clock.placementStrategy": "mostBusy",
                    "background.widgets.clock.palette.primary": "tertiary",
                    "background.widgets.clock.palette.secondary": "tertiary",
                    "background.widgets.clock.palette.tertiary": "tertiary",
                    "background.widgets.weather.enable": true,
                    "background.widgets.systemMonitor.enable": false
                })
                GlobalStates.widgetEditMode = true
                GlobalStates.selectDesktopWidget(win.outputName + "::clock")
            } else if (step === 2) {
                check(legacyClock.clockStyle === "digital", "legacy cookie style must normalize to digital, got " + legacyClock.clockStyle)
                check(legacyClock.implicitWidth > 40 && legacyClock.implicitHeight > 20, "legacy clock must render non-zero digital size")
                const tb = findByName(legacyClock, "widgetEditToolbar")
                check(tb !== null, "clock edit toolbar missing")
                const tbTexts = []
                collectTexts(tb, tbTexts)
                check(!tbTexts.includes("tune"), "Quick controls tune button must be removed from toolbar")
                check(GlobalStates.desktopWidgetQuickControls === undefined, "GlobalStates.desktopWidgetQuickControls must be removed")

                // Check Surface preset, Palette & Placement 1-line with non-truncated text at exact min width (236px)
                checkRowSingleLine(findByName(mgr, "widgetSurfacePresetRow"), "SurfacePreset@236")
                checkRowSingleLine(findByName(mgr, "widgetPalettePresetRow"), "PalettePreset@236")
                checkRowSingleLine(findByName(mgr, "widgetPlacementPresetRow"), "PlacementPreset@236")

                // Verify Cookie options completely gone from Clock inspector
                const mgrTexts = []
                collectTexts(mgr, mgrTexts)
                for (const bad of ["Cookie", "Cookie sides", "Cookie size", "Dial numbers", "Constantly rotate"]) {
                    check(!mgrTexts.includes(bad), "Clock settings must not show retired option: " + bad)
                }

                // Resize to narrow dock (264px)
                win.dockTestWidth = 264
            } else if (step === 3) {
                checkRowSingleLine(findByName(mgr, "widgetSurfacePresetRow"), "SurfacePreset@264")
                checkRowSingleLine(findByName(mgr, "widgetPalettePresetRow"), "PalettePreset@264")
                checkRowSingleLine(findByName(mgr, "widgetPlacementPresetRow"), "PlacementPreset@264")
                win.dockTestWidth = 296
            } else if (step === 4) {
                checkRowSingleLine(findByName(mgr, "widgetSurfacePresetRow"), "SurfacePreset@296")
                checkRowSingleLine(findByName(mgr, "widgetPalettePresetRow"), "PalettePreset@296")
                checkRowSingleLine(findByName(mgr, "widgetPlacementPresetRow"), "PlacementPreset@296")
                win.dockTestWidth = 320
            } else if (step === 5) {
                checkRowSingleLine(findByName(mgr, "widgetSurfacePresetRow"), "SurfacePreset@320")
                checkRowSingleLine(findByName(mgr, "widgetPalettePresetRow"), "PalettePreset@320")
                checkRowSingleLine(findByName(mgr, "widgetPlacementPresetRow"), "PlacementPreset@320")

                // Per-preset Desktop Widgets end-to-end test in AbyssEdgeEditor
                editor.visible = true
                editor.begin()
            } else if (step === 6) {
                // Save Preset A with clock + weather enabled
                editor.saveCurrentPreset("Preset A")
                const presetA = editor.availablePresets.find(p => p.name === "Preset A")
                check(presetA !== undefined, "Preset A must be saved")
                check(presetA.desktopWidgets && presetA.desktopWidgets.widgets.clock.enable === true, "Preset A must save clock.enable=true")
                check(presetA.desktopWidgets.widgets.weather.enable === true, "Preset A must save weather.enable=true")
                check(editor.activePresetId === presetA.id, "activePresetId must point to Preset A")

                // Switch to built-in Main preset -> separate clean desktop widgets with zero leakage!
                const mainPreset = editor.availablePresets.find(p => p.id === "builtin-main")
                check(mainPreset !== undefined, "builtin-main must exist")
                editor.applyPreset(mainPreset)
            } else if (step === 7) {
                check(Config.getNestedValue("background.widgets.clock.enable", true) === false,
                    "builtin-main with no saved widgets must disable Preset A's clock")
                check(Config.getNestedValue("background.widgets.clock.x", 0) === 100,
                    "builtin-main must reset leaked clock.x to default 100, got " + Config.getNestedValue("background.widgets.clock.x"))
                check(Config.getNestedValue("background.widgets.clock.behindSubject", true) === false,
                    "builtin-main must reset leaked clock.behindSubject to false")
                check(Config.getNestedValue("background.widgets.clock.placementStrategy", "") === "free",
                    "builtin-main must reset leaked clock.placementStrategy to free")
                check(Config.getNestedValue("background.widgets.clock.palette.primary", "") === "primary",
                    "builtin-main must reset leaked clock.palette.primary to primary")
                check(Config.getNestedValue("background.widgets.weather.enable", true) === false,
                    "builtin-main with no saved widgets must disable Preset A's weather")
                // Enable systemMonitor on builtin-main
                Config.setNestedValue("background.widgets.systemMonitor.enable", true)
            } else if (step === 8) {
                // Switch back to Preset A -> restores clock & weather, hides systemMonitor
                const presetA = editor.availablePresets.find(p => p.name === "Preset A")
                editor.applyPreset(presetA)
            } else if (step === 9) {
                check(Config.getNestedValue("background.widgets.clock.enable", false) === true, "Preset A must restore clock")
                check(Config.getNestedValue("background.widgets.weather.enable", false) === true, "Preset A must restore weather")
                check(Config.getNestedValue("background.widgets.systemMonitor.enable", true) === false, "Preset A must turn off builtin-main's systemMonitor")

                // Switch back to builtin-main -> restores systemMonitor!
                const mainPreset = editor.availablePresets.find(p => p.id === "builtin-main")
                editor.applyPreset(mainPreset)
            } else if (step === 10) {
                check(Config.getNestedValue("background.widgets.systemMonitor.enable", false) === true, "builtin-main must restore systemMonitor")
                check(Config.getNestedValue("background.widgets.clock.enable", true) === false, "builtin-main must keep clock off")

                // Undo -> returns to Preset A
                editor.undo()
            } else if (step === 11) {
                check(Config.getNestedValue("background.widgets.clock.enable", false) === true, "Undo must restore Preset A clock")
                check(Config.getNestedValue("background.widgets.systemMonitor.enable", true) === false, "Undo must turn off systemMonitor")

                // Commit Done -> persists activePresetId & presetDesktopWidgets
                editor.finish(true)
            } else if (step === 12) {
                const presetA = Array.from(Config.options.abyss.layoutPresets ?? []).find(p => p.name === "Preset A")
                check(Config.options.abyss.activePresetId === presetA.id, "Done must persist activePresetId")
                const persisted = Array.from(Config.options.abyss.presetDesktopWidgets ?? [])
                check(persisted.some(e => e.id === "builtin-main"),
                    "Done must persist builtin-main separate desktopWidgets (got " + JSON.stringify(persisted.map(e => e.id)) + ")")
                check(persisted.some(e => e.id === presetA.id),
                    "Done must persist Preset A separate desktopWidgets")

                // Delete Preset A -> cleans up presetDesktopWidgets entry
                editor.deleteUserPreset(presetA.id)
            } else if (step === 13) {
                const persisted2 = Array.from(Config.options.abyss.presetDesktopWidgets ?? [])
                check(!persisted2.some(e => e.id !== "builtin-main"), "deleteUserPreset must remove its presetDesktopWidgets entry")
                // Also verify standalone Cancel (finish(false)) rolls back desktop widgets cleanly!
                editor.visible = true
                editor.begin()
            } else if (step === 14) {
                const mainPreset = editor.availablePresets.find(p => p.id === "builtin-main")
                editor.applyPreset(mainPreset)
            } else if (step === 15) {
                check(Config.getNestedValue("background.widgets.clock.enable", true) === false, "switch to builtin-main turned clock off before cancel")
                editor.finish(false)
            } else if (step === 16) {
                check(Config.getNestedValue("background.widgets.clock.enable", false) === true, "finish(false) cancel must restore pre-preset clock.enable=true")
                check(Config.getNestedValue("background.widgets.clock.x", 0) === 555, "finish(false) cancel must restore pre-preset clock.x=555")
                console.log("WAVE2_OFFSCREEN_PASS")
                Qt.quit()
            }
        }
    }
}
'''
    with tempfile.TemporaryDirectory(prefix="alis-wave2-offscreen-") as tmp_s:
        tmp = Path(tmp_s)
        (tmp / "shell.qml").write_text(qml, encoding="utf-8")
        for sub in ("modules", "services", "assets", "scripts", "translations", "defaults", "GlobalStates.qml", "qmldir"):
            src = ROOT / sub
            if src.exists():
                os.symlink(src, tmp / sub)
        with nts.private_wayland(tmp) as env:
            env["XDG_CONFIG_HOME"] = str(tmp / "xdg-config")
            env["XDG_STATE_HOME"] = str(tmp / "xdg-state")
            env["XDG_CACHE_HOME"] = str(tmp / "xdg-cache")
            proc = nts.run_qs(tmp, env, timeout=35)
            out = (proc.stdout or "") + "\n" + (proc.stderr or "")
            assert proc.returncode == 0 and "WAVE2_OFFSCREEN_PASS" in out, out[-3000:]
            print("UI_SINGLE_LINE_AND_PRESETS_PASS")


def verify_behind_subject_and_live_coordinated_placement_wayland() -> None:
    """Private Wayland test on REAL Background.qml verifying:
    1. Behind Wallpaper Subject pixel output with active WallpaperGrade shader + flipH + dim.
    2. Smart grid bounds expanding into empty edge areas around localized Islands.
    3. 3 widgets on mostBusy landing at 3 non-overlapping ranked positions AND
       3 widgets on topRight landing at 3 non-overlapping positions!
    """
    with tempfile.TemporaryDirectory(prefix="alis-wave2-wayland-") as tmp_s:
        tmp = Path(tmp_s)
        wp_path = tmp / "test_wall.png"
        # 960x540 wallpaper:
        # - Right half (which flips to LEFT half under flipH=true!) has bright cyan/orange stripes in center
        # - 3 distinct busy patches (y=[200..320]) at x=[60..180], x=[420..540], x=[760..880]
        def wp_pix(x: int, y: int):
            if 200 <= y < 320:
                if 60 <= x < 180:
                    v = 250 if (x + y) % 2 == 0 else 10
                    return (v, 40, 20, 255)
                if 420 <= x < 540:
                    v = 210 if (x + y) % 2 == 0 else 45
                    return (20, v, 60, 255)
                if 760 <= x < 880:
                    v = 175 if (x + y) % 2 == 0 else 80
                    return (30, 60, v, 255)
            # Strong distinct magenta/gold subject color on the right-middle (will flip to left-middle!)
            if 580 <= x < 780 and 80 <= y < 220:
                return (230, 120, 40, 255)
            return (24, 34, 48, 255)

        write_rgba_png(wp_path, 960, 540, wp_pix)

        # Subject mask matching the right-middle patch (in unflipped image coords -> flips to left-middle!)
        mask_path = tmp / "test_subject_mask.png"
        def mask_pix(x: int, y: int):
            if 580 <= x < 780 and 80 <= y < 220:
                return (255, 255, 255, 255)
            return (0, 0, 0, 0)
        write_rgba_png(mask_path, 960, 540, mask_pix)

        grab_path = tmp / "behind_subject_grab.png"
        cfg_dir = tmp / "xdg-config/alis-framework/alis"
        cfg_dir.mkdir(parents=True, exist_ok=True)
        cfg = {
            "panelFamily": "abyss",
            "background": {
                "wallpaperPath": "file://" + str(wp_path),
                "effects": {"enableBlur": False, "dim": 25},
                "wallpaperOverrides": {
                    str(wp_path): {
                        "flipH": True,
                        "grading": {
                            "brightness": -0.05,
                            "contrast": 1.15,
                            "saturation": 0.9,
                            "hue": 0,
                            "tintStrength": 0.0,
                            "vignette": 0.2
                        }
                    }
                },
                "widgets": {
                    "clock": {
                        "enable": True, "style": "digital", "behindSubject": True,
                        "placementStrategy": "free", "x": 200, "y": 140,
                        "showBackground": True, "backgroundOpacity": 1.0,
                        "widgetOpacity": 100, "dim": 0
                    },
                    "weather": {"enable": False, "placementStrategy": "mostBusy"},
                    "battery": {"enable": False, "placementStrategy": "mostBusy"},
                    "uptime": {"enable": False, "placementStrategy": "mostBusy"}
                }
            }
        }
        (cfg_dir / "config.json").write_text(json.dumps(cfg), encoding="utf-8")

        qml = f'''
import QtQuick
import QtQuick.Window
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.background

Scope {{
    id: root
    Background {{ id: bg }}
    Window {{
        visible: false
        width: 10; height: 10
        TestCase {{
            id: qtest
            optional: true
            when: false
            function findBgWin() {{
                const variants = qtest_results.findChild(bg, "desktopBackgroundOutputs")
                if (!variants || !variants.instances || variants.instances.length === 0)
                    return null
                return variants.instances[0]
            }}
        }}
    }}

    function findVariantWin(scopeObj) {{
        return qtest.findBgWin()
    }}
    function findByName(item, name) {{
        if (!item) return null
        if (item.objectName === name) return item
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {{
            const hit = findByName(kids[i], name)
            if (hit) return hit
        }}
        return null
    }}
    function rectsOverlap(a, b, gap) {{
        return a.x < b.x + b.width + gap && a.x + a.width + gap > b.x
            && a.y < b.y + b.height + gap && a.y + a.height + gap > b.y
    }}

    property int step: 0
    property var bgWin: null
    property var canvasObj: null
    Timer {{
        interval: 250
        running: true
        repeat: true
        onTriggered: {{
            if (!Config.ready || Quickshell.screens.length === 0) return
            const w = root.findVariantWin(bg)
            if (!w) return
            root.bgWin = w
            const stage = root.findByName(w.contentItem, "backgroundDesktopStage")
            const canvas = root.findByName(w.contentItem, "backgroundWidgetCanvas")
            if (!stage || !canvas) return
            root.canvasObj = canvas
            const outName = Quickshell.screens[0].name
            step++
            if (step === 1) {{
                WallpaperOverrides.setOverride("{wp_path}", {{
                    flipH: true,
                    grading: {{
                        brightness: -0.05,
                        contrast: 1.15,
                        saturation: 0.9,
                        hue: 0,
                        tintStrength: 0.0,
                        vignette: 0.2
                    }}
                }})
            }} else if (step === 3) {{
                // Inject our test subject mask & localized Island obstacle payload
                w.subjectMaskPath = "{mask_path}"
                w.subjectMaskReady = true
                w.subjectMaskPending = false
                GlobalStates.setAbyssDesktopObstacles(outName, {{
                    insets: {{ left: 6, top: 6, right: 6, bottom: 6 }},
                    cornerRadii: {{ topLeft: 16, topRight: 16, bottomLeft: 16, bottomRight: 16 }},
                    obstacles: [{{ x: 760, y: 12, width: 400, height: 42 }}],
                    surfaceObstacles: [{{ x: 760, y: 12, width: 400, height: 42 }}]
                }})
                // Position clock overlapping the flipped subject silhouette!
                // Screen is 1920x1080 (2x of 960x540); unflipped x=[580..780] flips to x=[180..380] -> screen x=[360..760], y=[160..440]
                // Place clock at x=420, y=220 (inside subject) with solid opaque background
                Config.setNestedValues({{
                    "background.widgets.clock.x": 420,
                    "background.widgets.clock.y": 220,
                    "background.widgets.clock.behindSubject": true
                }})
            }} else if (step === 7) {{
                // Grab pixel proof for Behind Wallpaper Subject!
                stage.grabToImage(function(res) {{
                    res.saveToFile("{grab_path}")
                    console.log("GRAB_SAVED")
                }})
                // Also verify smart editGridOverlay bounds unlocked empty edges!
                GlobalStates.widgetEditMode = true
            }} else if (step === 8) {{
                const kids = canvas.children
                let gridOv = null
                for (let i = 0; i < kids.length; ++i) {{
                    if (kids[i] && kids[i].gridSize !== undefined && kids[i].smartGridBounds !== undefined) {{
                        gridOv = kids[i]
                        break
                    }}
                }}
                if (!gridOv) {{ console.error("GRID_OV_MISSING"); Qt.exit(1); return }}
                console.log("SMART_GRID_BOUNDS", JSON.stringify(gridOv.smartGridBounds))
                if (gridOv.smartGridBounds.top > 18 || gridOv.smartGridBounds.left > 18 || gridOv.smartGridBounds.width < 1880) {{
                    console.error("SMART_GRID_BOUNDS_TOO_SMALL", JSON.stringify(gridOv.smartGridBounds))
                    Qt.exit(1)
                    return
                }}
                GlobalStates.widgetEditMode = false

                // Now test 3 widgets sharing mostBusy (using real DesktopWidgetLayout API)!
                DesktopWidgetLayout.setValues(outName, "clock", {{ enable: true, behindSubject: false, placementStrategy: "mostBusy" }})
                DesktopWidgetLayout.setValues(outName, "weather", {{ enable: true, placementStrategy: "mostBusy" }})
                DesktopWidgetLayout.setValues(outName, "uptime", {{ enable: true, placementStrategy: "mostBusy" }})
            }} else if (step === 16) {{
                const ws = canvas._loadedDesktopWidgets().filter(x => x.placementStrategy === "mostBusy")
                console.log("MOST_BUSY_COUNT=" + ws.length)
                if (ws.length !== 3) {{ console.error("EXPECTED_3_MOST_BUSY_GOT_" + ws.length); Qt.exit(1); return }}
                const rects = ws.map(x => ({{ key: x.configEntryName, x: Math.round(x.targetX), y: Math.round(x.targetY), width: Math.round(x.width), height: Math.round(x.height) }}))
                console.log("MOST_BUSY_RECTS=" + JSON.stringify(rects))
                for (let i = 0; i < rects.length; ++i) {{
                    for (let j = i + 1; j < rects.length; ++j) {{
                        if (root.rectsOverlap(rects[i], rects[j], 4)) {{
                            console.error("MOST_BUSY_OVERLAP", JSON.stringify(rects[i]), JSON.stringify(rects[j]))
                            Qt.exit(1)
                            return
                        }}
                    }}
                }}

                // Now test 3 widgets sharing topRight zone!
                DesktopWidgetLayout.setValues(outName, "clock", {{ placementStrategy: "topRight" }})
                DesktopWidgetLayout.setValues(outName, "weather", {{ placementStrategy: "topRight" }})
                DesktopWidgetLayout.setValues(outName, "uptime", {{ placementStrategy: "topRight" }})
            }} else if (step === 19) {{
                const ws = canvas._loadedDesktopWidgets().filter(x => x.placementStrategy === "topRight")
                if (ws.length !== 3) {{ console.error("EXPECTED_3_TOPRIGHT_GOT_" + ws.length); Qt.exit(1); return }}
                const rects = ws.map(x => ({{ key: x.configEntryName, x: Math.round(x.targetX), y: Math.round(x.targetY), width: Math.round(x.width), height: Math.round(x.height) }}))
                console.log("TOPRIGHT_RECTS=" + JSON.stringify(rects))
                for (let i = 0; i < rects.length; ++i) {{
                    for (let j = i + 1; j < rects.length; ++j) {{
                        if (root.rectsOverlap(rects[i], rects[j], 4)) {{
                            console.error("TOPRIGHT_OVERLAP", JSON.stringify(rects[i]), JSON.stringify(rects[j]))
                            Qt.exit(1)
                            return
                        }}
                    }}
                }}
                // Now test 3 widgets sharing default "center" Zone (clicked via Zone pill) + locking shifted widget!
                DesktopWidgetLayout.setValues(outName, "clock", {{ placementStrategy: "center", locked: false }})
                DesktopWidgetLayout.setValues(outName, "weather", {{ placementStrategy: "center", locked: false }})
                DesktopWidgetLayout.setValues(outName, "uptime", {{ placementStrategy: "center", locked: false }})
            }} else if (step === 22) {{
                const ws = canvas._loadedDesktopWidgets().filter(x => x.placementStrategy === "center")
                if (ws.length !== 3) {{ console.error("EXPECTED_3_CENTER_GOT_" + ws.length); Qt.exit(1); return }}
                const rects = ws.map(x => ({{ key: x.configEntryName, x: Math.round(x.targetX), y: Math.round(x.targetY), width: Math.round(x.width), height: Math.round(x.height) }}))
                console.log("CENTER_ZONE_RECTS=" + JSON.stringify(rects))
                for (let i = 0; i < rects.length; ++i) {{
                    for (let j = i + 1; j < rects.length; ++j) {{
                        if (root.rectsOverlap(rects[i], rects[j], 4)) {{
                            console.error("CENTER_ZONE_OVERLAP", JSON.stringify(rects[i]), JSON.stringify(rects[j]))
                            Qt.exit(1)
                            return
                        }}
                    }}
                }}
                // Lock the shifted weather widget -> must stay at its non-overlapping slot after coordinator re-runs!
                DesktopWidgetLayout.setValues(outName, "weather", {{ locked: true }})
            }} else if (step === 25) {{
                const ws = canvas._loadedDesktopWidgets().filter(x => x.placementStrategy === "center")
                const rects = ws.map(x => ({{ key: x.configEntryName, x: Math.round(x.targetX), y: Math.round(x.targetY), width: Math.round(x.width), height: Math.round(x.height) }}))
                for (let i = 0; i < rects.length; ++i) {{
                    for (let j = i + 1; j < rects.length; ++j) {{
                        if (root.rectsOverlap(rects[i], rects[j], 4)) {{
                            console.error("LOCKED_CENTER_ZONE_OVERLAP", JSON.stringify(rects[i]), JSON.stringify(rects[j]))
                            Qt.exit(1)
                            return
                        }}
                    }}
                }}
                // Simulate shell reload with BOTH clock and weather locked on "center" (unplaced NaN coords)
                DesktopWidgetLayout.setValues(outName, "clock", {{ locked: true }})
                const clkW = ws.find(x => x.configEntryName === "clock")
                const weaW = ws.find(x => x.configEntryName === "weather")
                clkW.clearCoordinatedZonePosition()
                weaW.clearCoordinatedZonePosition()
                canvas.runSmartPlacementNow()
            }} else if (step === 27) {{
                const ws = canvas._loadedDesktopWidgets().filter(x => x.placementStrategy === "center")
                const rects = ws.map(x => ({{ key: x.configEntryName, x: Math.round(x.targetX), y: Math.round(x.targetY), width: Math.round(x.width), height: Math.round(x.height) }}))
                for (let i = 0; i < rects.length; ++i) {{
                    for (let j = i + 1; j < rects.length; ++j) {{
                        if (root.rectsOverlap(rects[i], rects[j], 4)) {{
                            console.error("DUAL_LOCKED_RELOAD_CENTER_OVERLAP", JSON.stringify(rects[i]), JSON.stringify(rects[j]))
                            Qt.exit(1)
                            return
                        }}
                    }}
                }}
                // Switch locked weather from "center" -> "topRight" (must clear stale center coords immediately!)
                DesktopWidgetLayout.setValues(outName, "weather", {{ placementStrategy: "topRight", locked: true }})
            }} else if (step === 30) {{
                const weaW = canvas._loadedDesktopWidgets().find(x => x.configEntryName === "weather")
                if (!weaW || weaW.targetX < w.width * 0.5) {{
                    console.error("LOCKED_ZONE_SWITCH_STUCK", weaW ? JSON.stringify({{ x: weaW.targetX, y: weaW.targetY }}) : "missing")
                    Qt.exit(1)
                    return
                }}
                // Switch locked weather to "mostBusy" (simulates locked mostBusy reload -> must NOT stay at (0,0)!)
                DesktopWidgetLayout.setValues(outName, "weather", {{ placementStrategy: "mostBusy", locked: true }})
            }} else if (step === 36) {{
                const weaW = canvas._loadedDesktopWidgets().find(x => x.configEntryName === "weather")
                if (!weaW || !weaW._hasAutoPlaceResult || (Math.round(weaW.targetX) === 0 && Math.round(weaW.targetY) === 0)) {{
                    console.error("LOCKED_MOSTBUSY_STUCK_AT_ORIGIN", weaW ? JSON.stringify({{ hasRes: weaW._hasAutoPlaceResult, x: weaW.targetX, y: weaW.targetY }}) : "missing")
                    Qt.exit(1)
                    return
                }}
                console.log("WAYLAND_WAVE2_ALL_PASS")
                Qt.quit()
            }}
        }}
    }}
}}
'''
        (tmp / "shell.qml").write_text(qml, encoding="utf-8")
        for sub in ("modules", "services", "assets", "scripts", "translations", "defaults", "GlobalStates.qml", "qmldir"):
            src = ROOT / sub
            if src.exists():
                os.symlink(src, tmp / sub)
        with nts.private_wayland(tmp) as env:
            env["XDG_CONFIG_HOME"] = str(tmp / "xdg-config")
            env["XDG_STATE_HOME"] = str(tmp / "xdg-state")
            env["XDG_CACHE_HOME"] = str(tmp / "xdg-cache")
            proc = nts.run_qs(tmp, env, timeout=45)
            out = (proc.stdout or "") + "\n" + (proc.stderr or "")
            assert proc.returncode == 0 and "WAYLAND_WAVE2_ALL_PASS" in out, out[-3000:]
            assert "Binding loop detected" not in out, f"Unexpected QML binding loop:\n{out[-2000:]}"
            assert grab_path.is_file(), "behind_subject_grab.png was not saved"
            # Inside flipped subject silhouette (screen x=500, y=260), graded orange/amber subject MUST cover the clock!
            # (Orange RGB ~(230, 120, 40) graded+dimmed still has R >> B by > 60!)
            r, g, b, a = read_png_pixel(grab_path, 500, 260)
            assert a == 255 and r > b + 45 and r > 80, (
                f"Behind-subject cutout failed with active grading+flipH: pixel at (500,260) was RGBA=({r},{g},{b},{a})"
            )
            # Outside subject silhouette (screen x=100, y=100), dark blue-gray background (B > R)
            r2, g2, b2, a2 = read_png_pixel(grab_path, 100, 100)
            assert a2 == 255 and b2 >= r2, f"Background outside subject unexpected RGBA=({r2},{g2},{b2},{a2})"
            print(f"BEHIND_SUBJECT_AND_LIVE_PLACEMENT_PASS subjectPixel=({r},{g},{b},{a}) bgPixel=({r2},{g2},{b2},{a2})")


def main() -> int:
    verify_static_and_js()
    verify_rust_and_python_ranked_placement()
    verify_ui_single_line_and_presets_offscreen()
    verify_behind_subject_and_live_coordinated_placement_wayland()
    print("DESKTOP_WIDGETS_OVERHAUL_WAVE2_ALL_PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
