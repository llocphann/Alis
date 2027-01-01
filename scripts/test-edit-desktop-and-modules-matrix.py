#!/usr/bin/env python3
"""Comprehensive silent combinatorial + live QML runtime test matrix for:
1. Smart Screen-Edge & Module avoidance for Edit Widgets controls
   (WidgetEditToolbarPlacement.js + AbyssPerimeter -> GlobalStates -> AbstractBackgroundWidget).
2. Edit Desktop Mode, Screen Edges Modules, Island Modules, Corner-Wrap L-bends,
   Screen Edge Width (0..40px), Group Modules, Auto-Hide, and Presets combinations.
"""
from pathlib import Path
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import zlib

if os.environ.get("ALIS_SILENT_TEST_MODE") != "1":
    raise SystemExit(
        subprocess.call(
            [
                sys.executable,
                str(Path(__file__).resolve().parent / "native_test_session.py"),
                "--",
                sys.executable,
                __file__,
                *sys.argv[1:],
            ]
        )
    )

ROOT = Path(__file__).resolve().parents[1]


def _write_solid_png(path: Path, width: int, height: int, rgb: bytes) -> None:
    def chunk(tag: bytes, payload: bytes) -> bytes:
        return (
            struct.pack(">I", len(payload))
            + tag
            + payload
            + struct.pack(">I", zlib.crc32(tag + payload) & 0xFFFFFFFF)
        )

    row = b"\x00" + rgb * width
    raw = zlib.compress(row * height, level=1)
    ihdr = struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0)
    path.write_bytes(
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", ihdr)
        + chunk(b"IDAT", raw)
        + chunk(b"IEND", b"")
    )


NODE_MATRIX = r"""
const fs = require("fs");
const assert = require("node:assert/strict");

const layoutSrc = fs.readFileSync("modules/abyss/looks/AbyssLayout.js", "utf8").replace(/^\.pragma\s+library\s*$/m, "");
const geomSrc = fs.readFileSync("modules/abyss/looks/AbyssGeometry.js", "utf8").replace(/^\.pragma\s+library\s*$/m, "");
const presetSrc = fs.readFileSync("modules/abyss/looks/AbyssLayoutPresets.js", "utf8").replace(/^\.pragma\s+library\s*$/m, "");
const toolbarSrc = fs.readFileSync("modules/background/widgets/WidgetEditToolbarPlacement.js", "utf8").replace(/^\.pragma\s+library\s*$/m, "");

const Layout = (new Function(
    layoutSrc +
    "; return { normalize, geometry, conflicts, edgeInsetsForModules, localSurfaces, detachedIslandGroups, detachedIslandOverlapRect, moduleGroups, checkedMove, checkedGroupMove, checkedBatch, detachFromGroup, cornerWrapCorner, cornerEdges, cornerWrapBandDepth, edgeThickness, effectiveModuleAutoHide, isUnifiedKind, canDetachModule, cornerForModule, seed, catalog, canCornerWrap, moduleSize, dragPoint, effectiveRotation };"
))();
const Geometry = (new Function(
    geomSrc + "; return { distance, physicalContactMask };"
))();
const Presets = (new Function(
    presetSrc +
    "; return { normalizePreset, normalizeUserPresets, builtInPresets };"
))();
const Toolbar = (new Function(
    toolbarSrc + "; return { resolve };"
))();

function rectDist(a, b) {
    const dx = Math.max(0, Math.max(b.x - (a.x + a.width), a.x - (b.x + b.width)));
    const dy = Math.max(0, Math.max(b.y - (a.y + a.height), a.y - (b.y + b.height)));
    return Math.hypot(dx, dy);
}
function cornerRadiiFor(insets, R, rzc) {
    const c = Geometry.physicalContactMask(insets, rzc || {});
    return {
        topLeft: ((insets.left > 0 && insets.top > 0) || (insets.left === 0 && insets.top > 0 && c[3]) || (insets.top === 0 && insets.left > 0 && c[0])) ? R : 0,
        topRight: ((insets.right > 0 && insets.top > 0) || (insets.right === 0 && insets.top > 0 && c[1]) || (insets.top === 0 && insets.right > 0 && c[0])) ? R : 0,
        bottomLeft: ((insets.left > 0 && insets.bottom > 0) || (insets.left === 0 && insets.bottom > 0 && c[3]) || (insets.bottom === 0 && insets.left > 0 && c[2])) ? R : 0,
        bottomRight: ((insets.right > 0 && insets.bottom > 0) || (insets.right === 0 && insets.bottom > 0 && c[1]) || (insets.bottom === 0 && insets.right > 0 && c[2])) ? R : 0,
    };
}
function minRectPerimeterSdf(rect, sw, sh, insets, R, rzc) {
    let m = Infinity;
    for (const [px, py] of [
        [rect.x, rect.y],
        [rect.x + rect.width, rect.y],
        [rect.x, rect.y + rect.height],
        [rect.x + rect.width, rect.y + rect.height]
    ]) {
        m = Math.min(m, Geometry.distance(px, py, sw, sh, insets, R, [], 22, R, rzc || {}));
    }
    return m;
}

let seed = 20261219;
function rnd() {
    seed = (seed * 1664525 + 1013904223) >>> 0;
    return seed / 4294967296;
}
function pick(arr) {
    return arr[Math.floor(rnd() * arr.length)];
}
function rectOverlap(a, b) {
    const ox = Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x);
    const oy = Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y);
    return ox > 0.5 && oy > 0.5 ? ox * oy : 0;
}

// ── PART 1A: WidgetEditToolbarPlacement.js exhaustive & fuzzed matrix ──
{
    // Exact screenshot scenario: worldClock top-left directly under Top-Left Screen Edge Module
    const sc = Toolbar.resolve({
        screenWidth: 1920, screenHeight: 1080,
        safeBounds: { left: 12, top: 12, right: 1908, bottom: 1068 },
        edgeInsets: { left: 14, top: 14, right: 14, bottom: 14 },
        obstacles: [
            { x: 0, y: 0, width: 520, height: 56 },
            { x: 860, y: 0, width: 200, height: 52 },
            { x: 1520, y: 0, width: 400, height: 52 }
        ],
        widget: { x: 46, y: 66, width: 320, height: 170 },
        toolbar: { width: 240, height: 40 },
        popover: { visible: false, width: 220, height: 140 },
        label: { width: 84, height: 18 }
    });
    assert.equal(sc.below, true, "flips below widget to clear Top-Left Screen Edge Module");
    assert.equal(sc.placement, "below");
    assert.equal(sc.edgeClear, true);
    assert.equal(sc.inBounds, true);
    assert.ok(sc.toolbarY >= 66 + 170 + 12 - 0.5);
    assert.ok(sc.labelY >= 56, "widgetNameLabel avoids Top-Left Screen Edge Module");

    // 40px Screen Edge + open popover + Top-Left module
    const sc40 = Toolbar.resolve({
        screenWidth: 1920, screenHeight: 1080,
        safeBounds: { left: 12, top: 12, right: 1908, bottom: 1068 },
        edgeInsets: { left: 40, top: 40, right: 40, bottom: 40 },
        obstacles: [{ x: 0, y: 0, width: 520, height: 64 }],
        widget: { x: 48, y: 70, width: 260, height: 140 },
        toolbar: { width: 240, height: 40 },
        popover: { visible: true, width: 260, height: 180 },
        label: { width: 80, height: 18 }
    });
    assert.equal(sc40.edgeClear, true);
    assert.equal(sc40.inBounds, true);
    assert.ok(sc40.toolbarX >= 40 && sc40.popoverX >= 40);
    assert.ok(sc40.toolbarY >= 64 && sc40.popoverY >= 64);

    // Tall widget filling vertical viewport -> places toolbar on right
    const tall = Toolbar.resolve({
        screenWidth: 1920, screenHeight: 1080,
        safeBounds: { left: 12, top: 12, right: 1908, bottom: 1068 },
        edgeInsets: { left: 16, top: 52, right: 16, bottom: 52 },
        obstacles: [],
        widget: { x: 80, y: 56, width: 280, height: 960 },
        toolbar: { width: 240, height: 40 },
        popover: { visible: false, width: 200, height: 120 },
        label: { width: 80, height: 18 }
    });
    assert.equal(tall.placement, "right");
    assert.equal(tall.edgeClear, true);

    // Floating Island module on 0px edge right above widget
    const island = Toolbar.resolve({
        screenWidth: 1920, screenHeight: 1080,
        safeBounds: { left: 12, top: 12, right: 1908, bottom: 1068 },
        edgeInsets: { left: 0, top: 0, right: 0, bottom: 0 },
        obstacles: [{ x: 760, y: 12, width: 400, height: 44 }],
        widget: { x: 820, y: 66, width: 280, height: 150 },
        toolbar: { width: 240, height: 40 },
        popover: { visible: false, width: 200, height: 120 },
        label: { width: 80, height: 18 }
    });
    assert.equal(island.edgeClear, true);
    assert.equal(island.placement, "below");

    // Tall semantic popover (260x260) near top edge must flip cleanly with toolbar & stay attached
    const tallPop = Toolbar.resolve({
        screenWidth: 1280, screenHeight: 800,
        safeBounds: { left: 12, top: 12, right: 1268, bottom: 788 },
        edgeInsets: { left: 16, top: 16, right: 16, bottom: 16 },
        cornerRadii: cornerRadiiFor({ left: 16, top: 16, right: 16, bottom: 16 }, 34, {}),
        obstacles: [],
        widget: { x: 400, y: 100, width: 320, height: 220 },
        toolbar: { width: 240, height: 40 },
        popover: { visible: true, width: 260, height: 260 },
        label: { width: 100, height: 22 }
    });
    assert.equal(tallPop.edgeClear, true);
    assert.equal(tallPop.popoverAttached, true, "tall popover stays attached to toolbar");
    assert.equal(tallPop.placement, "below", "toolbar+tall popover flip cleanly below widget");
    assert.ok(rectDist(
        { x: tallPop.toolbarX, y: tallPop.toolbarY, width: 240, height: 40 },
        { x: tallPop.popoverX, y: tallPop.popoverY, width: 260, height: 260 }
    ) <= 20, "tall popover distance to toolbar <= 20px");

    // Tight curved corner fillets (R=64, 16px/40px edges, and 0px + roundZeroCorners)
    for (const [label, wx, wy, ins, R, rzc] of [
        ["TL R64 e16", 16, 16, { left: 16, top: 16, right: 16, bottom: 16 }, 64, {}],
        ["TR R64 e40", 1100, 40, { left: 40, top: 40, right: 40, bottom: 40 }, 64, {}],
        ["BL R64 e0+rzc", 0, 700, { left: 0, top: 16, right: 16, bottom: 16 }, 64, { left: true }],
        ["BR R64 e0+rzc", 1140, 720, { left: 16, top: 16, right: 0, bottom: 16 }, 64, { right: true }]
    ]) {
        const cr = cornerRadiiFor(ins, R, rzc);
        const rCorner = Toolbar.resolve({
            screenWidth: 1280, screenHeight: 800,
            edgeInsets: ins, cornerRadii: cr, obstacles: [],
            widget: { x: wx, y: wy, width: 140, height: 80 },
            toolbar: { width: 220, height: 40 },
            popover: { visible: true, width: 260, height: 240 },
            label: { width: 100, height: 22 }
        });
        assert.equal(rCorner.edgeClear, true, `${label} edgeClear`);
        assert.equal(rCorner.popoverAttached, true, `${label} popoverAttached`);
        assert.ok(minRectPerimeterSdf({ x: rCorner.toolbarX, y: rCorner.toolbarY, width: 220, height: 40 }, 1280, 800, ins, R, rzc) >= -0.5, `${label} toolbar clears R=${R} fillet`);
        assert.ok(minRectPerimeterSdf({ x: rCorner.popoverX, y: rCorner.popoverY, width: 260, height: 240 }, 1280, 800, ins, R, rzc) >= -0.5, `${label} popover clears R=${R} fillet`);
        assert.ok(minRectPerimeterSdf({ x: rCorner.labelX, y: rCorner.labelY, width: 100, height: 22 }, 1280, 800, ins, R, rzc) >= -0.5, `${label} label clears R=${R} fillet`);
    }

    // 3000 randomized widget/edge/curved-corner/obstacle/tall-popover layouts
    for (let i = 0; i < 3000; i++) {
        const sw = pick([1280, 1366, 1600, 1920, 2560]);
        const sh = pick([720, 768, 900, 1080, 1440]);
        const edgeInsets = {
            left: pick([0, 0, 8, 16, 28, 40]),
            top: pick([0, 8, 16, 28, 40, 52]),
            right: pick([0, 0, 8, 16, 28, 40]),
            bottom: pick([0, 8, 16, 28, 40, 52])
        };
        const perimR = pick([0, 20, 34, 64]);
        const rzc = { top: rnd() > 0.5, right: rnd() > 0.5, bottom: rnd() > 0.5, left: rnd() > 0.5 };
        const cornerRadii = cornerRadiiFor(edgeInsets, perimR, rzc);
        const obsCount = Math.floor(rnd() * 6);
        const obstacles = [];
        for (let j = 0; j < obsCount; j++) {
            const e = j % 4;
            if (e === 0) obstacles.push({ x: rnd() * (sw - 200), y: 0, width: 120 + rnd() * 280, height: 44 + rnd() * 28 });
            else if (e === 1) obstacles.push({ x: rnd() * (sw - 200), y: sh - 70, width: 120 + rnd() * 280, height: 44 + rnd() * 26 });
            else if (e === 2) obstacles.push({ x: 0, y: rnd() * (sh - 200), width: 44 + rnd() * 26, height: 120 + rnd() * 240 });
            else obstacles.push({ x: sw - 70, y: rnd() * (sh - 200), width: 44 + rnd() * 26, height: 120 + rnd() * 240 });
        }
        const ww = 100 + rnd() * 420;
        const wh = 80 + rnd() * 340;
        const wx = rnd() * Math.max(10, sw - ww);
        const wy = rnd() * Math.max(10, sh - wh);
        const tbW = 220 + Math.floor(rnd() * 60);
        const popVis = rnd() > 0.5;
        const popW = 220 + Math.floor(rnd() * 60);
        const popH = 140 + Math.floor(rnd() * 140);
        const res = Toolbar.resolve({
            screenWidth: sw, screenHeight: sh,
            safeBounds: { left: 0, top: 0, right: sw, bottom: sh },
            edgeInsets, cornerRadii, obstacles,
            widget: { x: wx, y: wy, width: ww, height: wh },
            toolbar: { width: tbW, height: 40 },
            popover: { visible: popVis, width: popW, height: popH },
            label: { width: 80, height: 18 }
        });
        assert.ok(Number.isFinite(res.toolbarX) && Number.isFinite(res.toolbarY));
        assert.ok(Number.isFinite(res.popoverX) && Number.isFinite(res.popoverY));
        assert.ok(Number.isFinite(res.labelX) && Number.isFinite(res.labelY));
        assert.equal(res.inBounds, true, `toolbar OOB on trial ${i}`);
        assert.equal(res.edgeClear, true, `toolbar overlapped Screen Edge/module/fillet on trial ${i}`);
        if (popVis) {
            assert.equal(res.popoverAttached, true, `popover detached from toolbar on trial ${i}`);
            assert.ok(rectDist(
                { x: res.toolbarX, y: res.toolbarY, width: tbW, height: 40 },
                { x: res.popoverX, y: res.popoverY, width: popW, height: popH }
            ) <= 20, `popover distance > 20 on trial ${i}`);
        }
        assert.ok(minRectPerimeterSdf({ x: res.toolbarX, y: res.toolbarY, width: tbW, height: 40 }, sw, sh, edgeInsets, perimR, rzc) >= -0.5,
            `toolbar penetrated curved Screen Edge fillet on trial ${i}`);
        if (popVis) {
            assert.ok(minRectPerimeterSdf({ x: res.popoverX, y: res.popoverY, width: popW, height: popH }, sw, sh, edgeInsets, perimR, rzc) >= -0.5,
                `popover penetrated curved Screen Edge fillet on trial ${i}`);
        }
        assert.ok(minRectPerimeterSdf({ x: res.labelX, y: res.labelY, width: 80, height: 18 }, sw, sh, edgeInsets, perimR, rzc) >= -0.5,
            `label penetrated curved Screen Edge fillet on trial ${i}`);
    }
}

// ── PART 1B: AbyssLayout.js + AbyssLayoutPresets.js 4000-state + 15000-op fuzzer ──
{
    const EDGES = ["top", "right", "bottom", "left"];
    const KINDS = Layout.catalog.filter(k => !Layout.isUnifiedKind(k));

    for (let t = 0; t < 4000; t++) {
        const W = pick([1280, 1366, 1600, 1920, 2560]);
        const H = pick([720, 768, 900, 1080, 1440]);
        const fsScale = pick([0.85, 1.0, 1.15, 1.25]);
        const barThick = pick([48, 52, 56]);
        const editing = rnd() > 0.5;
        const edgeThicknesses = {}, edgeSizes = {}, edgeWidthAffectsModules = {}, edgeJoinModules = {}, edgeModuleRadii = {}, edgeRoundZeroCorners = {}, singleModuleExpansion = {};
        for (const e of EDGES) {
            edgeThicknesses[e] = pick([-1, 0, 4, 8, 16, 28, 40]);
            edgeSizes[e] = pick([0.7, 0.9, 1.0, 1.2, 1.5]);
            edgeWidthAffectsModules[e] = rnd() > 0.35;
            edgeJoinModules[e] = rnd() > 0.5;
            edgeModuleRadii[e] = pick([-1, 0, 12, 32, 48, 64]);
            edgeRoundZeroCorners[e] = rnd() > 0.5;
            singleModuleExpansion[e] = rnd() > 0.5 ? "local" : "edge";
        }
        const opts = {
            gap: pick([0, 4, 8, 16, 32]), size: pick([0.8, 1.0, 1.25]), edgeThickness: pick([0, 8, 16, 32, 40]),
            barThickness: barThick, cornerRadius: pick([12, 24, 34, 64]), cavaWidth: pick([64, 120, 240]), cavaHeight: pick([10, 22, 30]),
            editing, edgeThicknesses, edgeSizes, edgeWidthAffectsModules, edgeJoinModules, edgeModuleRadii, edgeRoundZeroCorners, singleModuleExpansion
        };
        const count = 2 + Math.floor(rnd() * 8);
        const raw = [];
        for (let i = 0; i < count; i++) {
            const kind = pick(KINDS);
            const edge = pick(EDGES);
            const cw = Layout.canCornerWrap(kind) && rnd() > 0.82;
            const det = !Layout.isUnifiedKind(kind) && rnd() > 0.65;
            raw.push({
                id: `m${i}`, kind, edge, position: rnd(),
                alignment: cw ? "free" : pick(["free", "free", "start", "center", "end"]),
                enabled: rnd() > 0.1, locked: rnd() > 0.85, detached: det, cornerWrap: cw,
                autoHide: rnd() > 0.72, autoHidePushWindows: rnd() > 0.5, ungrouped: rnd() > 0.8,
                joinCorner: !cw && !det && rnd() > 0.8, customSize: rnd() > 0.75, size: pick([0.7, 1.0, 1.35, 1.7]),
                rotation: pick([undefined, 0, 90, 180, 270])
            });
        }
        const placements = Layout.normalize(raw, "top");
        const recs = Layout.geometry(placements, W, H, opts, fsScale);
        const confs = Layout.conflicts(recs);
        const paintInsets = Layout.edgeInsetsForModules(placements, opts, fsScale, opts.edgeThickness, barThick, false);
        const reserveInsets = Layout.edgeInsetsForModules(placements, opts, fsScale, opts.edgeThickness, barThick, true);
        const local = Layout.localSurfaces(recs, W, H, opts, fsScale, barThick);

        if (confs.length === 0) {
            for (const r of recs) {
                if (!r.content) continue;
                const rects = r.cornerWrap ? [r.wrapHorizontalRect, r.wrapVerticalRect].filter(Boolean) : [r.content];
                for (const c of rects) {
                    assert.ok([c.x, c.y, c.width, c.height].every(Number.isFinite), `non-finite rect on trial ${t}`);
                    assert.ok(c.x >= -1 && c.y >= -1 && c.x + c.width <= W + 1 && c.y + c.height <= H + 1, `OOB rect on trial ${t}`);
                }
                if (r.detached && !r.cornerWrap) {
                    const c = r.content;
                    assert.ok(c.y >= paintInsets.top - 0.5, `detached linear overlaps top paintInset ${t}`);
                    assert.ok(c.y + c.height <= H - paintInsets.bottom + 0.5, `detached linear overlaps bottom paintInset ${t}`);
                    assert.ok(c.x >= paintInsets.left - 0.5, `detached linear overlaps left paintInset ${t}`);
                    assert.ok(c.x + c.width <= W - paintInsets.right + 0.5, `detached linear overlaps right paintInset ${t}`);
                }
                if (r.detached && (!(!editing && Layout.effectiveModuleAutoHide(r, false)))) {
                    const dBoxes = r.cornerWrap ? [r.wrapHorizontalRect, r.wrapVerticalRect].filter(Boolean) : [r.content];
                    for (const db of dBoxes) {
                        for (const s of local) {
                            if (s.surface)
                                assert.ok(rectOverlap(db, s.surface) <= 1.0, `detached Island ${r.id} overlaps attached localSurface ${s.ownerId} on trial ${t}`);
                        }
                    }
                }
                if (r.detached && r.cornerWrap) {
                    const ce = Layout.cornerEdges(r.wrapCorner);
                    const hr = r.wrapHorizontalRect, vr = r.wrapVerticalRect;
                    if (hr) {
                        const pH = paintInsets[ce.horizontal];
                        if (ce.horizontal === "top") assert.ok(hr.y >= pH - 0.5, `detached cw top overlaps paintInset ${t}`);
                        if (ce.horizontal === "bottom") assert.ok(hr.y + hr.height <= H - pH + 0.5, `detached cw bottom overlaps paintInset ${t}`);
                    }
                    if (vr) {
                        const pV = paintInsets[ce.vertical];
                        if (ce.vertical === "left") assert.ok(vr.x >= pV - 0.5, `detached cw left overlaps paintInset ${t}`);
                        if (ce.vertical === "right") assert.ok(vr.x + vr.width <= W - pV + 0.5, `detached cw right overlaps paintInset ${t}`);
                    }
                }
                const isAutoHidden = !editing && Layout.effectiveModuleAutoHide(r, false);
                if (!r.detached && !r.cornerWrap && !isAutoHidden) {
                    const c = r.content;
                    const needDepth = r.edge === "top" ? (c.y + c.height)
                        : r.edge === "bottom" ? (H - c.y)
                        : r.edge === "left" ? (c.x + c.width) : (W - c.x);
                    const coveredByEdge = paintInsets[r.edge] >= needDepth - 1;
                    const minRatio = r.kind === "cava" ? 0.5 : 0.9;
                    const coveredByLocal = local.some(s => s.edge === r.edge && s.surface && s.depth > 0 && rectOverlap(c, s.surface) >= c.width * c.height * minRatio);
                    assert.ok(coveredByEdge || coveredByLocal, `attached module missing backing on trial ${t}`);
                }
                if (r.cornerWrap && !isAutoHidden) {
                    const ce = Layout.cornerEdges(r.wrapCorner);
                    const isCavaAtt = r.kind === "cava" && !r.detached;
                    if (r.wrapHorizontalRect) {
                        const hr = r.wrapHorizontalRect;
                        const reachH = isCavaAtt
                            ? (r.wrapInsetY + opts.cavaHeight * fsScale * r.cornerWrapSize + 1.5)
                            : (ce.horizontal === "top" ? hr.y + hr.height : H - hr.y);
                        assert.ok(reserveInsets[ce.horizontal] >= reachH - 1.5, `cw reservation H < reach on trial ${t}`);
                    }
                    if (r.wrapVerticalRect) {
                        const vr = r.wrapVerticalRect;
                        const reachV = isCavaAtt
                            ? (r.wrapInsetX + opts.cavaHeight * fsScale * r.cornerWrapSize + 1.5)
                            : (ce.vertical === "left" ? vr.x + vr.width : W - vr.x);
                        assert.ok(reserveInsets[ce.vertical] >= reachV - 1.5, `cw reservation V < reach on trial ${t}`);
                    }
                }
            }
            for (let i = 0; i < recs.length; i++) {
                for (let j = i + 1; j < recs.length; j++) {
                    const a = recs[i], b = recs[j];
                    if (a.cornerWrap && b.cornerWrap) {
                        for (const ra of [a.wrapHorizontalRect, a.wrapVerticalRect].filter(Boolean)) {
                            for (const rb of [b.wrapHorizontalRect, b.wrapVerticalRect].filter(Boolean)) {
                                assert.ok(rectOverlap(ra, rb) <= 1.0, `cornerWrap arm overlap on trial ${t}`);
                            }
                        }
                        continue;
                    }
                    if (a.cornerWrap || b.cornerWrap) continue;
                    const sameEdge = a.edge === b.edge;
                    const oppEdge = (a.edge === "top" && b.edge === "bottom") || (a.edge === "bottom" && b.edge === "top") || (a.edge === "left" && b.edge === "right") || (a.edge === "right" && b.edge === "left");
                    if (sameEdge || oppEdge)
                        assert.ok(rectOverlap(a.content, b.content) <= 0.5, `overlap on trial ${t}`);
                }
            }
        }

        // Lossless preset normalization across 0..40px edgeThickness & 0..64px edgeModuleRadii
        const norm = Presets.normalizePreset({
            id: "p1", name: "fuzz",
            modules: {
                placements, gap: opts.gap, size: opts.size,
                edgeSizes, edgeThicknesses, edgeWidthAffectsModules, edgeJoinModules, edgeModuleRadii, edgeRoundZeroCorners, singleModuleExpansion
            },
            positions: [], companion: { edge: "bottom", along: 0.5 }
        }, Layout);
        for (const e of EDGES) {
            assert.equal(norm.modules.edgeThicknesses[e], edgeThicknesses[e]);
            assert.equal(norm.modules.edgeModuleRadii[e], edgeModuleRadii[e]);
        }
    }

    // 1000 x 15-step stateful interactive mutation sequences (15,000 ops)
    for (let s = 0; s < 1000; s++) {
        const W = pick([1280, 1600, 1920]);
        const H = pick([720, 900, 1080]);
        let opts = {
            gap: 8, size: 1, edgeThickness: 16, barThickness: 48, cornerRadius: 28, editing: true,
            edgeSizes: { top: 1, right: 1, bottom: 1, left: 1 },
            edgeThicknesses: { top: -1, right: -1, bottom: -1, left: -1 },
            edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true },
            edgeJoinModules: { top: false, right: false, bottom: false, left: false },
            edgeModuleRadii: { top: -1, right: -1, bottom: -1, left: -1 },
            edgeRoundZeroCorners: { top: false, right: false, bottom: false, left: false },
            singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" }
        };
        let pls = Layout.normalize([
            { id: "w", kind: "workspaces", edge: "top", position: 0.1 },
            { id: "c", kind: "clock", edge: "top", position: 0.5 },
            { id: "b", kind: "battery", edge: "top", position: 0.85 },
            { id: "we", kind: "weather", edge: "bottom", position: 0.5 },
            { id: "tr", kind: "tray", edge: "right", position: 0.5 }
        ], "top");
        for (let step = 0; step < 15; step++) {
            const preConfs = Layout.conflicts(Layout.geometry(pls, W, H, opts, 1));
            const op = Math.floor(rnd() * 10);
            const target = pick(pls.map(p => p.id));
            const lockVal = op === 6 ? (rnd() > 0.5) : false;
            let res = null;
            if (op === 0) res = Layout.checkedMove(pls, target, rnd() * W, rnd() * H, W, H, opts, 1, rnd() > 0.5);
            else if (op === 1) res = Layout.checkedBatch(pls, [target], "detached", rnd() > 0.5, W, H, opts, 1);
            else if (op === 2) res = Layout.checkedBatch(pls, [target], "cornerWrap", rnd() > 0.5, W, H, opts, 1);
            else if (op === 3) res = Layout.checkedBatch(pls, [target], "rotation", "step", W, H, opts, 1);
            else if (op === 4) res = Layout.checkedBatch(pls, [target], "autoHide", rnd() > 0.5, W, H, opts, 1);
            else if (op === 5) res = Layout.checkedBatch(pls, [target], "alignment", pick(["free", "start", "center", "end"]), W, H, opts, 1);
            else if (op === 6) res = Layout.checkedBatch(pls, [target], "locked", lockVal, W, H, opts, 1);
            else if (op === 7) {
                const sameEdge = pls.filter(p => p.edge === pls.find(q => q.id === target).edge && p.enabled && !p.locked && !p.cornerWrap);
                if (sameEdge.length >= 2)
                    res = Layout.checkedGroupMove(pls, sameEdge.slice(0, 2).map(p => p.id), sameEdge[0].id, rnd() * W, rnd() * H, W, H, opts, 1, false);
            } else if (op === 8) {
                const e = pick(EDGES);
                opts.edgeThicknesses[e] = pick([-1, 0, 8, 16, 40]);
                opts.edgeWidthAffectsModules[e] = rnd() > 0.4;
                opts.edgeJoinModules[e] = rnd() > 0.5;
                opts.singleModuleExpansion[e] = rnd() > 0.5 ? "local" : "edge";
            } else if (op === 9) {
                const groups = Layout.moduleGroups(Layout.geometry(pls, W, H, opts, 1), W, H, opts);
                if (groups.length > 0 && groups[0].memberIds.length >= 2)
                    res = Layout.detachFromGroup(pls, groups[0].memberIds[0], groups[0].memberIds, rnd() * W, rnd() * H, W, H, opts, 1);
            }
            if (res && !res.rejected && res.placements) {
                pls = res.placements;
                const confs = Layout.conflicts(Layout.geometry(pls, W, H, opts, 1));
                const isRepairOp = op === 4 || (op === 6 && !lockVal);
                if (preConfs.length === 0 || !isRepairOp)
                    assert.equal(confs.length, 0, `accepted op created conflict at s=${s} step=${step} op=${op}`);
            }
        }
    }

    // Targeted invariants for BUG-09, BUG-10, BUG-11, BUG-12
    const opts = { editing: true, edgeThickness: 16, barThickness: 48, edgeJoinModules: { top: true, right: true, bottom: true, left: true }, edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false } };
    const det = Layout.detachFromGroup(
        Layout.normalize([
            { id: "a", kind: "clock", edge: "top", position: 0.45, detached: true },
            { id: "b", kind: "battery", edge: "top", position: 0.52, detached: true }
        ], "top"),
        "a", ["a", "b"], 960, 1060, 1920, 1080, opts, 1
    );
    assert.equal(det.rejected, "");
    assert.equal(det.placements.find(p => p.id === "a").edge, "bottom");
    assert.equal(det.placements.find(p => p.id === "a").ungrouped, true);

    const gm = Layout.checkedGroupMove(
        Layout.normalize([
            { id: "a", kind: "clock", edge: "top", position: 0.3, ungrouped: true },
            { id: "b", kind: "battery", edge: "top", position: 0.5, ungrouped: true }
        ], "top"),
        ["a", "b"], "a", 960, 1060, 1920, 1080, opts, 1, false
    );
    assert.equal(gm.rejected, "");
    assert.ok(!gm.placements.find(p => p.id === "a").ungrouped && !gm.placements.find(p => p.id === "b").ungrouped);

    const gmCW = Layout.checkedGroupMove(
        Layout.normalize([
            { id: "a", kind: "clock", edge: "top", position: 0.05, cornerWrap: true },
            { id: "b", kind: "battery", edge: "top", position: 0.5, cornerWrap: false }
        ], "top"),
        ["a", "b"], "a", 960, 1060, 1920, 1080, opts, 1, false
    );
    assert.ok(gmCW.rejected.length > 0);

    const cwCenterBatch = Layout.checkedBatch(
        Layout.normalize([
            { id: "a", kind: "clock", edge: "top", position: 0.5, cornerWrap: false },
            { id: "b", kind: "battery", edge: "top", position: 0.5, cornerWrap: false }
        ], "top"),
        ["a", "b"], "cornerWrap", true, 1920, 1080, opts, 1
    );
    assert.equal(cwCenterBatch.rejected, "");
    assert.notEqual(
        Layout.cornerWrapCorner(cwCenterBatch.placements.find(p => p.id === "a")),
        Layout.cornerWrapCorner(cwCenterBatch.placements.find(p => p.id === "b"))
    );
    const cwOccupiedReject = Layout.checkedBatch(
        Layout.normalize([
            { id: "a", kind: "clock", edge: "top", position: 0.05, cornerWrap: true },
            { id: "b", kind: "battery", edge: "left", position: 0.05, cornerWrap: false }
        ], "top"),
        ["b"], "cornerWrap", true, 1920, 1080, opts, 1
    );
    assert.ok(cwOccupiedReject.rejected.length > 0);

    const ahPls = Layout.normalize([{ id: "i1", kind: "clock", edge: "top", position: 0.5, detached: true, autoHide: true }], "top");
    const ahHidden = { editing: false, edgeThickness: 16, barThickness: 48, revealProgressById: { i1: 0 } };
    const ahShown = { editing: false, edgeThickness: 16, barThickness: 48, revealProgressById: { i1: 1 } };
    const ahRecs = Layout.geometry(ahPls, 1920, 1080, ahHidden, 1);
    assert.equal(Layout.detachedIslandOverlapRect(ahRecs, "top", 800, 320, 1920, 1080, ahHidden), null);
    assert.ok(Layout.detachedIslandOverlapRect(ahRecs, "top", 800, 320, 1920, 1080, ahShown) !== null);

    // Unified launcher cross-edge transfer keeps vertical default rotation on left/right (checkedBatch & checkedGroupMove)
    const uniPls = Layout.normalize([
        { id: "nt", kind: "notesTimers", edge: "top", position: 0.5 },
        { id: "ws", kind: "workspaces", edge: "top", position: 0.2 }
    ], "top");
    const uniBatch = Layout.checkedBatch(uniPls, ["nt"], "edge", "left", 1280, 800, opts, 1);
    assert.equal(uniBatch.rejected, "");
    assert.equal(uniBatch.placements.find(p => p.id === "nt").rotation, 270);
    const uniGroup = Layout.checkedGroupMove(uniPls, ["nt", "ws"], "nt", 16, 400, 1280, 800, opts, 1, false);
    assert.equal(uniGroup.rejected, "");
    assert.equal(uniGroup.placements.find(p => p.id === "nt").rotation, 270);

    // joinCorner preserves cornerForModule popup inheritance while localSurfaces never paints over a closer detached Island
    const jcPls = Layout.normalize([
        { id: "isl", kind: "battery", edge: "top", position: 0.01, detached: true },
        { id: "att", kind: "clock", edge: "top", position: 0.03, joinCorner: true }
    ], "top");
    const jcOpts = { editing: true, edgeThickness: 0, edgeWidthAffectsModules: { top: false }, barThickness: 48 };
    const jcRecs = Layout.geometry(jcPls, 1920, 1200, jcOpts, 1);
    assert.equal(Layout.cornerForModule(jcRecs, "att", 1920, 1200), "left");
    const jcSurfs = Layout.localSurfaces(jcRecs, 1920, 1200, jcOpts, 1, 48);
    const islRect = jcRecs.find(r => r.id === "isl").content;
    for (const js of jcSurfs)
        assert.equal(rectOverlap(islRect, js.surface), 0, "joinCorner surface must not paint over detached Island");

    // Adjacent cornerWrap arm overlap flagged on narrow viewport
    const narrowCw = Layout.normalize([
        { id: "cw1", kind: "media", edge: "top", position: 0.05, cornerWrap: true, detached: true },
        { id: "cw2", kind: "workspaces", edge: "top", position: 0.95, cornerWrap: true, detached: true }
    ], "top");
    const narrowCwRecs = Layout.geometry(narrowCw, 300, 300, { editing: true, edgeThicknesses: { top: 40, right: 40, bottom: 40, left: 40 }, barThickness: 48 }, 1);
    assert.ok(Layout.conflicts(narrowCwRecs).length > 0, "overlapping cornerWrap arms must flag capacityConflict");

    // Fullscreen reveal progress on standard 2-module full-strip bar must not spawn spurious local surfaces
    const fsPls = Layout.normalize([
        { id: "a", kind: "workspaces", edge: "top", position: 0.2 },
        { id: "b", kind: "clock", edge: "top", position: 0.8 }
    ], "top");
    const fsOpts = { edgeThicknesses: { top: 16, right: 16, bottom: 16, left: 16 }, barThickness: 48, fullscreenRevealProgress: 0.5 };
    assert.equal(Layout.localSurfaces(Layout.geometry(fsPls, 1280, 800, fsOpts, 1), 1280, 800, fsOpts, 1, 48).length, 0);

    // edgeJoinModules must never bridge an attached strip across an intervening detached Island
    const bridgePls = Layout.normalize([
        { id: "a1", kind: "clock", edge: "top", position: 0.44 },
        { id: "d1", kind: "battery", edge: "top", position: 0.50, detached: true },
        { id: "a2", kind: "weather", edge: "top", position: 0.56 }
    ], "top");
    const bridgeOpts = { editing: true, gap: 16, edgeThicknesses: { top: 0, right: 0, bottom: 0, left: 0 }, edgeJoinModules: { top: true }, barThickness: 48 };
    const bridgeRecs = Layout.geometry(bridgePls, 1280, 800, bridgeOpts, 1);
    const bridgeSurfs = Layout.localSurfaces(bridgeRecs, 1280, 800, bridgeOpts, 1, 48);
    const d1Rect = bridgeRecs.find(r => r.id === "d1").content;
    for (const bs of bridgeSurfs)
        assert.equal(rectOverlap(d1Rect, bs.surface), 0, "joined strip must not bridge over detached Island");

    // 1) Widescreen 1920x1200 diagonal dragPoint from Top toward Left must NOT jump to Bottom
    const diagCtx = { edge: "top", originX: 960, originY: 40, dx: 0, dy: 0, along: 0, cross: 0 };
    const diagPt = Layout.dragPoint(diagCtx, 680, 620, 1920, 1200, 1);
    assert.equal(diagPt.edge, "left", "widescreen diagonal drag from top toward left must choose left, got " + diagPt.edge);

    // 2) Parallel group cross-edge auto-orientation & edge-invariant stableKey
    const grpPls = Layout.normalize([
        { id: "g_u", kind: "utilButtons", edge: "top", position: 0.38, detached: true },
        { id: "g_m", kind: "media", edge: "top", position: 0.44, detached: true },
        { id: "g_w", kind: "workspaces", edge: "top", position: 0.50, detached: true },
        { id: "g_c", kind: "clock", edge: "top", position: 0.56, detached: true }
    ], "top");
    const grpIds = ["g_u", "g_m", "g_w", "g_c"];
    const grpTopOpts = { editing: true, gap: 10, edgeThickness: 16, edgeJoinModules: { top: true, left: true, bottom: true, right: true }, barThickness: 48 };
    const grpRecsTop = Layout.geometry(grpPls, 1920, 1200, grpTopOpts, 1);
    const topGroupObj = Layout.moduleGroups(grpRecsTop, 1920, 1200, grpTopOpts)[0];
    assert.ok(topGroupObj && topGroupObj.memberIds.length === 4);
    const mvLeft = Layout.checkedGroupMove(grpPls, grpIds, "g_w", 24, 600, 1920, 1200, { ...grpTopOpts, dragEdge: "left", preserveGroupTightGap: true }, 1, false, grpRecsTop);
    assert.equal(mvLeft.rejected, "");
    for (const id of grpIds) {
        const pl = mvLeft.placements.find(p => p.id === id);
        assert.equal(pl.edge, "left");
        assert.equal(Layout.effectiveRotation(pl), 270, "group transfer Top->Left auto-orients vertical (270)");
    }
    const leftGroupObj = Layout.moduleGroups(Layout.geometry(mvLeft.placements, 1920, 1200, grpTopOpts, 1), 1920, 1200, grpTopOpts)[0];
    assert.equal(leftGroupObj.stableKey, topGroupObj.stableKey, "stableKey remains invariant across edges");
    const mvBottom = Layout.checkedGroupMove(mvLeft.placements, grpIds, "g_w", 960, 1180, 1920, 1200, { ...grpTopOpts, dragEdge: "bottom", preserveGroupTightGap: true }, 1, false);
    assert.equal(mvBottom.rejected, "");
    for (const id of grpIds) {
        assert.equal(Layout.effectiveRotation(mvBottom.placements.find(p => p.id === id)), 0, "group transfer Left->Bottom auto-orients horizontal (0)");
    }
    const mvRight = Layout.checkedGroupMove(mvBottom.placements, grpIds, "g_w", 1900, 600, 1920, 1200, { ...grpTopOpts, dragEdge: "right", preserveGroupTightGap: true }, 1, false);
    assert.equal(mvRight.rejected, "");
    for (const id of grpIds) {
        assert.equal(Layout.effectiveRotation(mvRight.placements.find(p => p.id === id)), 90, "group transfer Bottom->Right auto-orients vertical (90)");
    }

    // 3) Rotation preserves exact multi-select module order even across dramatic span changes
    const rotOrderPls = Layout.normalize([
        { id: "r1", kind: "utilButtons", edge: "right", position: 0.40, rotation: 0 },
        { id: "r2", kind: "workspaces", edge: "right", position: 0.44, rotation: 0 },
        { id: "r3", kind: "shellUpdate", edge: "right", position: 0.48, rotation: 0 },
        { id: "r4", kind: "clock", edge: "right", position: 0.52, rotation: 0 }
    ], "right");
    const rotIds = ["r1", "r2", "r3", "r4"];
    const rotOpts = { editing: true, gap: 10, edgeThickness: 16, barThickness: 48 };
    const rotStep1 = Layout.checkedBatch(rotOrderPls, rotIds, "rotation", "step", 1920, 1200, rotOpts, 1);
    assert.equal(rotStep1.rejected, "");
    const rotRecs1 = Layout.geometry(rotStep1.placements, 1920, 1200, rotOpts, 1).filter(r => rotIds.includes(r.id)).sort((a, b) => a.along - b.along).map(r => r.id);
    assert.deepEqual(rotRecs1, rotIds, "rotation step 1 must preserve exact module order");
    const rotStep2 = Layout.checkedBatch(rotStep1.placements, rotIds, "rotation", "step", 1920, 1200, rotOpts, 1);
    assert.equal(rotStep2.rejected, "");
    const rotRecs2 = Layout.geometry(rotStep2.placements, 1920, 1200, rotOpts, 1).filter(r => rotIds.includes(r.id)).sort((a, b) => a.along - b.along).map(r => r.id);
    assert.deepEqual(rotRecs2, rotIds, "rotation step 2 must preserve exact module order");

    // 4) Cross-edge group drag near top-left corner converges when destination edgeStart tightens
    const cornerGroupPls = Layout.normalize([
        { id: "c_dis", kind: "distroIcon", edge: "top", position: 0.01 },
        { id: "c_res", kind: "resources", edge: "top", position: 0.05 },
        { id: "c_u", kind: "utilButtons", edge: "top", position: 0.36, detached: true },
        { id: "c_w", kind: "workspaces", edge: "top", position: 0.50, detached: true },
        { id: "c_c", kind: "clock", edge: "top", position: 0.58, detached: true }
    ], "top");
    const cornerIds = ["c_u", "c_w", "c_c"];
    const cornerOpts = { editing: true, gap: 10, edgeThickness: 10, edgeJoinModules: { top: true, left: true, bottom: false, right: false }, barThickness: 48 };
    const cornerOrigin = Layout.geometry(cornerGroupPls, 1920, 1200, cornerOpts, 1);
    const cornerMv = Layout.checkedGroupMove(cornerGroupPls, cornerIds, "c_w", 360, 360, 1920, 1200, { ...cornerOpts, dragEdge: "left", preserveGroupTightGap: true }, 1, true, cornerOrigin);
    assert.equal(cornerMv.rejected, "", "corner-bound convergence must accept near-corner left transfer: " + cornerMv.rejected);
    for (const id of cornerIds)
        assert.equal(cornerMv.placements.find(p => p.id === id).edge, "left");
}

console.log("PART1_NODE_MATRIX_PASS: 3000 toolbar layouts + 4000 module states + 15000 mutation ops -> 0 failures");
"""

QML_RUNTIME_MATRIX = r"""
import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.modules.background
import qs.modules.abyss
import qs.modules.abyss.looks
import qs.services

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    Background { id: background }
    AbyssPerimeter { id: perimeter }

    TestCase {
        id: test
        when: false
        optional: true

        function check(cond, msg) {
            if (!cond)
                throw new Error(msg)
        }

        function findByObjectName(item, name) {
            if (!item) return null
            if (item.objectName === name) return item
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; ++i) {
                const found = findByObjectName(kids[i], name)
                if (found) return found
            }
            return null
        }

        function rectOverlap(a, b) {
            const ox = Math.min(a.x + a.width, b.x + b.width) - Math.max(a.x, b.x)
            const oy = Math.min(a.y + a.height, b.y + b.height) - Math.max(a.y, b.y)
            return ox > 0.5 && oy > 0.5 ? ox * oy : 0
        }

        function runChecks() {
            try {
                tryCompare(Config, "ready", true, 5000)
                GlobalStates.deferredPanelsReady = true

                const bgVariants = qtest_results.findChild(background, "desktopBackgroundOutputs")
                tryVerify(() => bgVariants?.instances?.length > 0, 5000)
                const bgWin = bgVariants.instances[0]
                const outName = bgWin.screenName

                // Find matching AbyssPerimeter window
                const perimVariants = perimeter.children[0] ?? qtest_results.findChild(perimeter, "")
                tryVerify(() => DesktopEditStage.hosted(outName), 5000)
                tryVerify(() => GlobalStates.desktopWidgetEditors[outName] !== undefined, 5000)
                const widgetToolbar = GlobalStates.desktopWidgetEditors[outName]
                const canvas = widgetToolbar.fallbackParent.parent
                tryVerify(() => canvas._loadedDesktopWidgets().some(w => w.configEntryName === "customImage"), 5000)
                const widget = canvas._loadedDesktopWidgets().find(w => w.configEntryName === "customImage")

                // Locate real AbyssPerimeter window via outputHosts
                tryVerify(() => (perimeter.outputHosts?.length ?? 0) > 0, 5000)
                let perimWin = null
                for (let i = 0; i < perimeter.outputHosts.length; ++i) {
                    if (perimeter.outputHosts[i]?.outputName === outName) {
                        perimWin = perimeter.outputHosts[i]
                        break
                    }
                }
                check(perimWin !== null, "found live AbyssPerimeter window for " + outName)

                // ── PHASE 1: Enter unified Edit Desktop Mode & test exact screenshot scenario ──
                GlobalStates.startDesktopEditing(outName, "all")
                tryVerify(() => GlobalStates.desktopEditMode && GlobalStates.abyssEditing && GlobalStates.widgetEditMode, 4000)
                tryVerify(() => perimWin.editCard.p > 0.99, 4000)
                tryVerify(() => perimWin.edgeEditor !== null && perimWin.edgeEditor.visible, 4000)
                const editor = perimWin.edgeEditor
                check(editor !== null && editor.visible, "AbyssEdgeEditor active in unified Edit Desktop Mode")

                // Verify live Screen Edge, curved cornerRadii, & Module obstacles are published to GlobalStates
                tryVerify(() => GlobalStates.abyssDesktopObstaclesFor(outName) !== null, 3000)
                const obsInitial = GlobalStates.abyssDesktopObstaclesFor(outName)
                check(obsInitial.insets && obsInitial.cornerRadii && obsInitial.obstacles && obsInitial.obstacles.length > 0,
                    "live Screen Edge obstacles & cornerRadii published: " + JSON.stringify(obsInitial))
                check(obsInitial.cornerRadii.topLeft > 0 && obsInitial.cornerRadii.bottomRight > 0,
                    "live cornerRadii published for rounded Screen Edges: " + JSON.stringify(obsInitial.cornerRadii))

                // Verify live max perimeterRadius (64px) publishes cornerRadii=64 and tight top-left widget avoids fillet
                const prevPerimR = Config.getNestedValue("abyss.perimeter.radius", 34)
                Config.setNestedValue("abyss.perimeter.radius", 64)
                wait(60)
                const obsR64 = GlobalStates.abyssDesktopObstaclesFor(outName)
                check(obsR64.cornerRadii && obsR64.cornerRadii.topLeft >= 63.5,
                    "live cornerRadii updates to 64px: " + JSON.stringify(obsR64.cornerRadii))
                const gR64 = widget._resolveEditControlsGeometry(18, 58, true)
                check(gR64.edgeClear === true && gR64.inBounds === true && gR64.popoverAttached === true,
                    "tight top-left widget clears 64px curved Screen Edge fillet with attached popover: " + JSON.stringify(gR64))
                Config.setNestedValue("abyss.perimeter.radius", prevPerimR)
                wait(40)

                // Verify real worldClock widget (exact screenshot widget) dodges Top-Left module too
                const wcWidget = canvas._loadedDesktopWidgets().find(w => w.configEntryName === "worldClock")
                if (wcWidget) {
                    wcWidget.x = 46
                    wcWidget.y = Math.max(58, (obsInitial.insets.top || 48) + 8)
                    GlobalStates.selectDesktopWidget(wcWidget.editInstanceKey)
                    wait(80)
                    const gWc = wcWidget._resolveEditControlsGeometry(wcWidget.x, wcWidget.y, false)
                    check(gWc.edgeClear === true && gWc.inBounds === true && gWc.below === true,
                        "worldClock top-left toolbar dodges Top-Left Screen Edge Module cleanly: " + JSON.stringify(gWc))
                    // Check widgetNameLabel also has 0 overlap with every live obstacle
                    const lblRect = { x: gWc.labelX, y: gWc.labelY, width: 80, height: 18 }
                    for (const ob of obsInitial.obstacles) {
                        check(rectOverlap(lblRect, ob) <= 0.5,
                            "worldClock widgetNameLabel overlaps obstacle: lbl=" + JSON.stringify(lblRect) + " ob=" + JSON.stringify(ob))
                    }
                }

                // Reproduce screenshot: place widget directly below Top-Left Screen Edge Module & select it
                DesktopWidgetLayout.setValues(outName, widget.configEntryName, {
                    x: 46,
                    y: Math.max(58, (obsInitial.insets.top || 48) + 8)
                })
                GlobalStates.selectDesktopWidget(widget.editInstanceKey)
                wait(80)

                const gTopLeft = widget._resolveEditControlsGeometry(widget.x, widget.y, false)
                check(gTopLeft.edgeClear === true && gTopLeft.inBounds === true,
                    "top-left widget toolbar dodges Top-Left Screen Edge Module: " + JSON.stringify(gTopLeft))
                check(gTopLeft.below === true,
                    "top-left widget toolbar flips below widget instead of hiding under Top-Left module: " + JSON.stringify(gTopLeft))

                // Verify BOTH toolbar AND open popover dodge Screen Edges across 8 perimeter positions
                const W = bgWin.width, H = bgWin.height
                const testPositions = [
                    { name: "topLeft", x: 24, y: 54 },
                    { name: "topCenter", x: W * 0.5 - widget.width * 0.5, y: 52 },
                    { name: "topRight", x: W - widget.width - 24, y: 54 },
                    { name: "midLeft", x: 18, y: H * 0.5 - widget.height * 0.5 },
                    { name: "midRight", x: W - widget.width - 18, y: H * 0.5 - widget.height * 0.5 },
                    { name: "bottomLeft", x: 24, y: H - widget.height - 24 },
                    { name: "bottomCenter", x: W * 0.5 - widget.width * 0.5, y: H - widget.height - 24 },
                    { name: "bottomRight", x: W - widget.width - 24, y: H - widget.height - 24 }
                ]
                for (const pos of testPositions) {
                    const gClosed = widget._resolveEditControlsGeometry(pos.x, pos.y, false)
                    check(gClosed.edgeClear && gClosed.inBounds,
                        "toolbar edgeClear failed at " + pos.name + ": " + JSON.stringify(gClosed))
                    const gOpen = widget._resolveEditControlsGeometry(pos.x, pos.y, true)
                    check(gOpen.edgeClear && gOpen.inBounds,
                        "toolbar+popover edgeClear failed at " + pos.name + ": " + JSON.stringify(gOpen))
                }

                // ── PHASE 2: Live draft reactivity (Screen Edge Width 0px -> 40px, Island Modules, Corner-Wrap) ──
                widget.x = 46
                widget.y = 66
                editor.edgeThicknesses = { top: 40, right: 40, bottom: 40, left: 40 }
                editor.edgeWidthAffectsModules = { top: false, right: false, bottom: false, left: false }
                wait(80)
                const obs40 = GlobalStates.abyssDesktopObstaclesFor(outName)
                check(obs40.insets.left >= 40 && obs40.insets.top >= 40 && obs40.insets.right >= 40 && obs40.insets.bottom >= 40,
                    "live 40px Screen Edge draft synced to GlobalStates obstacles: " + JSON.stringify(obs40.insets))
                const gAt40 = widget._resolveEditControlsGeometry(20, 66, false)
                check(gAt40.edgeClear && gAt40.toolbarX >= 40,
                    "widget toolbar dynamically clears live 40px left Screen Edge: " + JSON.stringify(gAt40))

                // Set Screen Edge Width to 0px and create detached Island modules & Corner-Wrap L-bend
                editor.edgeThicknesses = { top: 0, right: 0, bottom: 0, left: 0 }
                editor.edgeRoundZeroCorners = { top: true, right: true, bottom: true, left: true }
                wait(80)
                const firstMod = editor.draft.find(p => p.enabled && !p.locked)
                check(Boolean(firstMod), "has editable module in draft")
                editor.select(firstMod.id)
                editor.change("detached", true)
                wait(80)
                const obsIsland = GlobalStates.abyssDesktopObstaclesFor(outName)
                check(obsIsland.obstacles.length > 0, "Island module published as live obstacle at 0px edge")
                const gIsland = widget._resolveEditControlsGeometry(46, 56, false)
                check(gIsland.edgeClear && gIsland.inBounds, "toolbar dodges live Island module at 0px edge")

                // Verify Whole Edge toggle excludes Island & Corner-Wrap modules (BUG-05)
                editor.editingEdge = "bottom"
                const wholeEdgeBtn = qtest_results.findChild(perimWin, "abyssExpandWholeEdgeToggle")
                check(Boolean(wholeEdgeBtn), "found abyssExpandWholeEdgeToggle")
                editor.draft = [
                    { id: "att1", kind: "clock", edge: "bottom", position: 0.25, alignment: "free", enabled: true, detached: false, cornerWrap: false },
                    { id: "isl1", kind: "battery", edge: "bottom", position: 0.75, alignment: "free", enabled: true, detached: true, cornerWrap: false }
                ]
                wait(60)
                check(wholeEdgeBtn.enabled === true,
                    "Whole Edge toggle stays enabled with 1 attached linear + 1 Island module on same edge")
                editor.draft = [
                    { id: "islOnly", kind: "battery", edge: "bottom", position: 0.5, alignment: "free", enabled: true, detached: true, cornerWrap: false }
                ]
                wait(60)
                check(wholeEdgeBtn.enabled === false,
                    "Whole Edge toggle stays disabled when edge only has an Island module")

                // ── PHASE 3: Edit Desktop Mode interactions (Popups tab, docks, presets, commit-block, rollback) ──
                // BUG-15: switching Right Dock to "popups" with editingPopups=false must NOT hijack desktop clicks
                editor.rightDockTab = "popups"
                editor.editingPopups = false
                wait(40)
                check(perimWin.stageCapturesDesktop === false,
                    "Right Dock Popups tab without live preview must not capture desktop widget clicks")
                editor.editingPopups = true
                wait(40)
                check(perimWin.stageCapturesDesktop === true,
                    "enabling live IPC preview activates stageCapturesDesktop")
                editor.editingPopups = false
                editor.rightDockTab = "edge"
                wait(40)

                // BUG-13: Done/Cancel stay visible on Bottom Dock when wallpaperStageEnabled=false & Bottom Dock minimized
                const prevWpStage = Config.getNestedValue("abyss.editStage.wallpaperPreview", true)
                Config.setNestedValue("abyss.editStage.wallpaperPreview", false)
                GlobalStates.stageBottomDockExpanded = false
                GlobalStates.stageTopDockExpanded = true
                wait(40)
                check(editor.showBottomDockActions === true,
                    "Done/Cancel remain visible on minimized Bottom Dock when wallpaperStageEnabled=false")
                Config.setNestedValue("abyss.editStage.wallpaperPreview", prevWpStage)
                GlobalStates.stageBottomDockExpanded = true
                wait(40)

                // Toggle all 4 docks & exercise combinatorial module operations live
                editor.reset()
                wait(60)
                const clk = editor.draft.find(p => p.enabled)
                editor.select(clk.id)
                editor.change("detached", true)
                editor.change("cornerWrap", true)
                editor.change("autoHide", true)
                editor.change("rotation", "step")
                editor.change("cornerWrap", false)
                editor.change("detached", false)
                editor.change("autoHide", false)
                editor.edgeThicknesses = { top: 40, right: 0, bottom: 24, left: 16 }
                editor.edgeModuleRadii = { top: 56, right: 48, bottom: 32, left: 64 }
                editor.edgeJoinModules = { top: true, right: true, bottom: true, left: true }
                editor.gap = 12
                editor.moduleScale = 1.15
                wait(60)

                // BUG-08: Preset save & lossless restore of 40px thickness & 56/64px module radii
                editor.saveCurrentPreset("MatrixProbe")
                wait(60)
                const savedPreset = editor.availablePresets.find(p => p.name === "MatrixProbe")
                check(Boolean(savedPreset), "saved user preset MatrixProbe")
                check(savedPreset.modules.edgeThicknesses.top === 40 && savedPreset.modules.edgeModuleRadii.top === 56 && savedPreset.modules.edgeModuleRadii.left === 64,
                    "saved preset preserves 40px edge thickness & 56/64px radii: " + JSON.stringify(savedPreset.modules.edgeThicknesses) + " / " + JSON.stringify(savedPreset.modules.edgeModuleRadii))
                editor.reset()
                wait(60)
                editor.applyPreset(savedPreset)
                wait(60)
                check(editor.edgeThicknesses.top === 40 && editor.edgeModuleRadii.top === 56 && editor.edgeModuleRadii.left === 64,
                    "re-applying preset restores 40px thickness & 56/64px radii losslessly")
                editor.deleteUserPreset(savedPreset.id)
                wait(40)

                // ── PHASE 4: Live combinatorial interactive stress (all 4 edges, Island groups, width 0..40, lock, undo, 16 dock states) ──
                editor.reset()
                wait(60)
                // Test all 16 expand/minimize combinations of the 4 Edit Desktop Mode docks
                for (let mask = 0; mask < 16; ++mask) {
                    GlobalStates.stageTopDockExpanded = Boolean(mask & 1)
                    GlobalStates.stageLeftDockExpanded = Boolean(mask & 2)
                    GlobalStates.stageRightDockExpanded = Boolean(mask & 4)
                    GlobalStates.stageBottomDockExpanded = Boolean(mask & 8)
                    const c = perimWin.editCard
                    check(Number.isFinite(c.s) && c.s > 0.25 && c.s <= 1.0,
                        "editCard scale valid for dock mask " + mask + ": s=" + c.s)
                    check(c.x >= -1 && c.y >= -1 && c.right <= perimWin.width + 1 && c.bottom <= perimWin.height + 1,
                        "editCard in-bounds for dock mask " + mask)
                }
                GlobalStates.stageTopDockExpanded = true
                GlobalStates.stageLeftDockExpanded = true
                GlobalStates.stageRightDockExpanded = true
                GlobalStates.stageBottomDockExpanded = true
                wait(60)

                // Move modules freely across all 4 edges + Island + CornerWrap + Group + Width sweep 0->40->0
                const stressMods = editor.draft.filter(p => p.enabled && !p.locked && !["launcher", "dashboard", "notifications"].includes(p.kind)).slice(0, 3)
                check(stressMods.length >= 2, "at least 2 stress modules available")
                // Drag module 0 around all 4 edges via live editor.move()
                const dragPts = [
                    { edge: "top", x: W * 0.5, y: 12 },
                    { edge: "right", x: W - 12, y: H * 0.5 },
                    { edge: "bottom", x: W * 0.5, y: H - 12 },
                    { edge: "left", x: 12, y: H * 0.5 },
                    { edge: "bottom", x: W * 0.35, y: H - 12 }
                ]
                for (const pt of dragPts) {
                    editor.select(stressMods[0].id)
                    editor.move(stressMods[0].id, pt.x, pt.y, false)
                    wait(20)
                    check(editor.layoutConflicts.length === 0,
                        "live drag to " + pt.edge + " produced 0 conflicts: " + JSON.stringify(editor.layoutConflicts))
                }
                // Pair two Island modules nearby on bottom edge with Group Modules enabled
                editor.edgeJoinModules = { top: true, right: true, bottom: true, left: true }
                editor.select(stressMods[0].id)
                editor.change("detached", true)
                editor.move(stressMods[0].id, W * 0.44, H - 24, false)
                editor.select(stressMods[1].id)
                editor.change("detached", true)
                editor.move(stressMods[1].id, W * 0.52, H - 24, false)
                wait(60)
                check(editor.layoutConflicts.length === 0, "paired Island modules have 0 conflicts")

                // Sweep Screen Edge Width 0 -> 6 -> 16 -> 32 -> 40 -> 16 with Scale Modules toggled ON & OFF
                for (const affects of [false, true]) {
                    editor.edgeWidthAffectsModules = { top: affects, right: affects, bottom: affects, left: affects }
                    for (const thick of [0, 6, 16, 32, 40, 16]) {
                        editor.edgeThicknesses = { top: thick, right: thick, bottom: thick, left: thick }
                        wait(16)
                        if (!affects || thick <= 16) {
                            check(editor.layoutConflicts.length === 0,
                                "edge width sweep thick=" + thick + " affects=" + affects + " had 0 conflicts: " + JSON.stringify(editor.layoutConflicts))
                        }
                        const gSweep = widget._resolveEditControlsGeometry(46, 66, false)
                        check(gSweep.edgeClear && gSweep.inBounds,
                            "widget toolbar stays edgeClear during width sweep thick=" + thick + " affects=" + affects)
                    }
                }

                // Lock guard: locked module refuses move & keeps original position
                editor.select(stressMods[0].id)
                editor.lockSelection()
                const lockedBefore = JSON.stringify(editor.draft.find(p => p.id === stressMods[0].id))
                editor.move(stressMods[0].id, W * 0.8, H - 12, false)
                const lockedAfter = JSON.stringify(editor.draft.find(p => p.id === stressMods[0].id))
                check(lockedBefore === lockedAfter, "locked module ignores move cleanly")
                editor.lockSelection() // unlock

                // Undo restores cleanly without errors
                const undoDepth = editor.undoStack.length
                check(undoDepth > 0, "undoStack recorded interactive edits (depth=" + undoDepth + ")")
                for (let u = 0; u < Math.min(5, undoDepth); ++u) {
                    editor.undo()
                    wait(16)
                }

                // Verify editor.add() on Left/Right Screen Edges spawns parallel vertical rotation & distinct IDs
                editor.editingEdge = "left"
                const countBeforeAdd = editor.draft.length
                editor.add("workspaces")
                wait(40)
                const addedLeft = editor.selected
                check(Boolean(addedLeft) && addedLeft.edge === "left" && addedLeft.rotation === 270,
                    "editor.add('workspaces') on left edge must spawn vertical rotation=270, got " + JSON.stringify(addedLeft))
                const prevId1 = addedLeft.id
                editor.add("clock")
                const idClock1 = editor.selected?.id ?? ""
                editor.add("clock")
                const idClock2 = editor.selected?.id ?? ""
                check(idClock1.length > 0 && idClock2.length > 0 && idClock1 !== idClock2 && idClock1 !== prevId1,
                    "rapid back-to-back editor.add() produces distinct IDs: " + idClock1 + " vs " + idClock2)
                // Single-select editor.change("edge", ...) honors _dragging guard & clears stale ungrouped=true
                editor.change("ungrouped", true)
                check(editor.selected?.ungrouped === true, "marked selected module ungrouped=true")
                editor._dragging = true
                const edgeBeforeDragGuard = editor.selected.edge
                editor.change("edge", "bottom")
                check(editor.selected.edge === edgeBeforeDragGuard && editor.feedback.length > 0,
                    "single-select editor.change('edge') blocked while _dragging=true")
                editor._dragging = false
                editor.change("edge", "bottom")
                check(editor.selected.edge === "bottom" && !editor.selected.ungrouped,
                    "single-select editor.change('edge') moves to bottom and clears stale ungrouped=true")

                // Verify live popup state is dismissed on entering Edit Desktop Mode & standalone widgetEditMode
                GlobalStates.abyssPopupKind = "stalePopup"
                GlobalStates.cancelDesktopEditing()
                tryVerify(() => !GlobalStates.desktopEditMode && perimWin.editCard.p < 0.01, 4000)
                wait(60)
                GlobalStates.abyssPopupKind = "stalePopup"
                GlobalStates.setWidgetEditMode(true)
                tryVerify(() => GlobalStates.widgetEditMode, 3000)
                wait(60)
                check(GlobalStates.abyssPopupKind === "",
                    "entering standalone widgetEditMode dismisses stale open popups")
                const obsStandalone = GlobalStates.abyssDesktopObstaclesFor(outName)
                check(obsStandalone !== null && obsStandalone.insets && obsStandalone.cornerRadii,
                    "standalone widgetEditMode publishes insets & cornerRadii obstacles")
                GlobalStates.setWidgetEditMode(false)
                tryVerify(() => !GlobalStates.widgetEditMode, 3000)
                wait(60)
                const obsAfterStandalone = GlobalStates.abyssDesktopObstaclesFor(outName)
                check(obsAfterStandalone !== null && obsAfterStandalone.insets && Array.isArray(obsAfterStandalone.surfaceObstacles),
                    "exiting standalone widgetEditMode retains live desktop insets & surfaceObstacles for smart widget placement")

                // Verify multi-output isolation in GlobalStates.abyssDesktopObstacles
                GlobalStates.setAbyssDesktopObstacles("HDMI-OTHER-99", { insets: { left: 40, top: 40, right: 40, bottom: 40 }, obstacles: [] })
                check(GlobalStates.abyssDesktopObstaclesFor("HDMI-OTHER-99")?.insets?.left === 40
                    && GlobalStates.abyssDesktopObstaclesFor(outName)?.insets?.left === obsAfterStandalone.insets.left,
                    "per-output obstacle maps stay strictly isolated")
                GlobalStates.clearAbyssDesktopObstacles("HDMI-OTHER-99")
                check(GlobalStates.abyssDesktopObstaclesFor("HDMI-OTHER-99") === null
                    && GlobalStates.abyssDesktopObstaclesFor(outName) !== null,
                    "clearAbyssDesktopObstacles removes only target output cleanly")

                // Re-enter Edit Desktop Mode cleanly for commit-block, Cancel, and Commit persistence checks
                GlobalStates.startDesktopEditing(outName, "all")
                tryVerify(() => GlobalStates.desktopEditMode && perimWin.editCard.p > 0.99, 4000)
                tryVerify(() => perimWin.edgeEditor !== null && perimWin.edgeEditor.visible && perimWin.edgeEditor._draftInitialized, 4000)
                const editorBlock = perimWin.edgeEditor
                // BUG-14: commitDesktopEditing(false) must abort cleanly if layout commit fails (e.g. _dragging=true)
                editorBlock._dragging = true
                GlobalStates.commitDesktopEditing(false)
                wait(40)
                check(GlobalStates.desktopEditMode === true && editorBlock._draftInitialized === true,
                    "commitDesktopEditing aborts cleanly without wiping draft while _dragging=true")
                editorBlock._dragging = false

                // Cancel rolls back cleanly and retains live desktop obstacles without editor overlay rects
                GlobalStates.cancelDesktopEditing()
                tryVerify(() => !GlobalStates.desktopEditMode && perimWin.editCard.p < 0.01, 4000)
                wait(80)
                const obsAfterCancel = GlobalStates.abyssDesktopObstaclesFor(outName)
                check(obsAfterCancel !== null && obsAfterCancel.insets && Array.isArray(obsAfterCancel.surfaceObstacles),
                    "exiting Edit Desktop Mode retains live desktop surfaceObstacles for smart widget placement")

                // Re-enter, commit a valid edge thickness change (outputOnly profile), and confirm persistence
                GlobalStates.startDesktopEditing(outName, "all")
                tryVerify(() => GlobalStates.desktopEditMode && perimWin.editCard.p > 0.99, 4000)
                tryVerify(() => perimWin.edgeEditor !== null && perimWin.edgeEditor.visible && perimWin.edgeEditor._draftInitialized, 4000)
                const editor2 = perimWin.edgeEditor
                editor2.edgeThicknesses = { top: 20, right: 16, bottom: 16, left: 16 }
                wait(60)
                GlobalStates.commitDesktopEditing(false)
                tryVerify(() => !GlobalStates.desktopEditMode && perimWin.editCard.p < 0.01, 4000)
                const savedProfile = Array.from(Config.options.abyss.modules.outputLayouts ?? []).find(p => p.outputName === outName)
                const savedTop = editor2.outputOnly
                    ? Number(savedProfile?.edgeThicknesses?.top ?? -1)
                    : Number(Config.options.abyss.modules.edgeThicknesses.top ?? -1)
                check(savedTop === 20,
                    "clean commitDesktopEditing persists live draft changes to Config (got savedTop=" + savedTop
                    + ", outputOnly=" + editor2.outputOnly + ")")

                console.info("PART2_QML_MATRIX_PASS")
            } catch (e) {
                console.error("MATRIX_FAIL:", e.message, e.stack ?? "")
            }
            Qt.quit()
        }
    }
    Timer { interval: 150; running: true; onTriggered: test.runChecks() }
}
"""


def main() -> int:
    # Check 20 MB Target Size contract in ToolsConfig.qml & compress-discord.py build_plan
    tools_cfg = (ROOT / "modules" / "settings" / "ToolsConfig.qml").read_text()
    assert '{ value: 20, displayName: Translation.tr("20 MB") }' in tools_cfg, "ToolsConfig missing 20 MB option"
    import importlib.util
    spec = importlib.util.spec_from_file_location("compress_discord", ROOT / "scripts" / "videos" / "compress-discord.py")
    cd_mod = importlib.util.module_from_spec(spec)
    sys.modules["compress_discord"] = cd_mod
    spec.loader.exec_module(cd_mod)
    sample_info = cd_mod.MediaInfo(duration=45.0, size_bytes=35_000_000, width=1920, height=1200, has_audio=True)
    budget_bytes = int((20.0 - 0.5) * 1_000_000)
    plan20 = cd_mod.build_plan(sample_info, budget_bytes, 96, 1280)
    assert plan20.budget_bytes <= 19_500_000 and plan20.video_kbps > 0, f"Invalid 20MB encode plan: {plan20}"

    # Part 1: Node.js combinatorial + mutation fuzzer
    res_node = subprocess.run(
        ["node", "-e", NODE_MATRIX],
        cwd=ROOT,
        text=True,
        capture_output=True,
        timeout=60,
    )
    if res_node.returncode != 0 or "PART1_NODE_MATRIX_PASS" not in res_node.stdout:
        print(res_node.stdout)
        print(res_node.stderr)
        return 1
    print(res_node.stdout.strip())

    # Part 2: Live Quickshell QML runtime matrix in private headless Wayland
    if not shutil.which("qs") or not os.environ.get("WAYLAND_DISPLAY"):
        print("SKIP: Part 2 live QML runtime matrix (Quickshell/Wayland unavailable)")
        return 0

    sys.path.insert(0, str(ROOT / "scripts"))
    from native_test_session import private_wayland, run_qs

    with tempfile.TemporaryDirectory(prefix="alis-edit-desktop-matrix-") as tmp:
        folder = Path(tmp)
        for entry in [
            "modules", "services", "GlobalStates.qml", "qmldir",
            "assets", "scripts", "defaults", "translations",
        ]:
            (folder / entry).symlink_to(ROOT / entry)
        wallpaper = folder / "wallpaper.png"
        _write_solid_png(wallpaper, 1600, 900, b"\x16\x26\x34")
        (folder / "shell.qml").write_text(QML_RUNTIME_MATRIX)

        with private_wayland(folder) as env:
            if env is None:
                print("SKIP: Part 2 live QML runtime matrix requires private Niri")
                return 0
            cfg_dir = folder / "config/illogical-impulse"
            cfg_dir.mkdir(parents=True, exist_ok=True)
            data = json.loads((ROOT / "defaults/config.json").read_text())
            data["panelFamily"] = "abyss"
            data.setdefault("performance", {})["reduceAnimations"] = True
            data.setdefault("performance", {})["keepPanelsWarm"] = True
            data["abyss"]["companion"]["enabled"] = False
            data["background"]["wallpaperPath"] = str(wallpaper)
            data["background"]["transition"]["type"] = "alisMelt"
            data["background"]["effects"]["enableBlur"] = False
            data["background"]["widgets"] = {
                "clock": {"enable": False},
                "worldClock": {
                    "enable": True,
                    "x": 46,
                    "y": 66,
                },
                "customImage": {
                    "enable": True,
                    "path": str(wallpaper),
                    "contentWidth": 260,
                    "contentHeight": 150,
                    "x": 46,
                    "y": 66,
                },
            }
            (cfg_dir / "config.json").write_text(json.dumps(data))
            env.update(
                QSG_RHI_BACKEND="opengl",
                QT_QUICK_CONTROLS_STYLE="Basic",
                QT_QPA_PLATFORMTHEME="generic",
            )
            res_qs = run_qs(folder, env, timeout=45)

    failures = (
        "MATRIX_FAIL",
        "ReferenceError:",
        "TypeError:",
        "Binding loop",
        "Unable to assign",
        "Cannot anchor",
        "Failed to load configuration",
    )
    if (
        res_qs.returncode != 0
        or "PART2_QML_MATRIX_PASS" not in res_qs.stdout
        or any(f in res_qs.stdout or f in res_qs.stderr for f in failures)
    ):
        print("=== STDOUT ===")
        print(res_qs.stdout)
        print("=== STDERR ===")
        print(res_qs.stderr)
        return 1

    print("PART2_QML_MATRIX_PASS: live Background + AbyssPerimeter + Edit Desktop Mode + Smart Toolbar Avoidance + Island/Edge/Preset matrix")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
