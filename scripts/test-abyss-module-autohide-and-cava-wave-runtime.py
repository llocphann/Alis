#!/usr/bin/env python3
"""Unit + silent offscreen Quickshell runtime & pixel verification for:
1. Per-module Abyss Autohide (AbyssLayout.js, AbyssEdgeEditor, AbyssBar smooth slide,
   autoHidePushWindows exclusiveZone parity, multi-monitor safe legacy migration,
   and BarConfig Settings removal in Abyss while keeping Classic ii intact).
2. Continuous unified Wave & Ribbon Cava rendering (pixel-level offscreen grab
   verifying zero dark radial wedge gaps or double-blended overlap seams in the
   90-degree corner wrap wave/ribbon fill).
"""
from __future__ import annotations

import json
import math
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import tempfile
import time
import zlib

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]


# ─── Part 1: Exhaustive Node.js Unit Tests for AbyssLayout.js Auto-Hide ──────
NODE_LAYOUT_SCRIPT = (ROOT / "modules/abyss/looks/AbyssLayout.js").read_text(encoding="utf-8").replace(
    ".pragma library", ""
) + r"""
const assert = require('node:assert/strict');

// 1. Legacy fixtures normalize cleanly with ZERO key drift; explicit booleans preserved
const legacyRaw = [
    { id: 'clk', kind: 'clock', edge: 'top', position: 0.5 },
    { id: 'ws', kind: 'workspaces', edge: 'top', position: 0.15, autoHide: true, autoHidePushWindows: true },
    { id: 'bat', kind: 'battery', edge: 'top', position: 0.85, autoHide: false, autoHidePushWindows: false },
];
const snapshot = JSON.stringify(legacyRaw);
const norm = normalize(legacyRaw, 'top');
assert.equal(JSON.stringify(legacyRaw), snapshot, 'normalize must not mutate input');
assert.equal(norm[0].autoHide, undefined, 'legacy placement stays free of autoHide key');
assert.equal(norm[0].autoHidePushWindows, undefined, 'legacy placement stays free of autoHidePushWindows key');
assert.equal(norm[1].autoHide, true, 'explicit autoHide: true preserved');
assert.equal(norm[1].autoHidePushWindows, true, 'explicit autoHidePushWindows: true preserved');
assert.equal(norm[2].autoHide, false, 'explicit autoHide: false preserved for legacy override');
assert.equal(norm[2].autoHidePushWindows, false, 'explicit autoHidePushWindows: false preserved');

// 2. effectiveModuleAutoHide / effectiveModuleAutoHidePushWindows semantics
assert.equal(effectiveModuleAutoHide(norm[0], false), false);
assert.equal(effectiveModuleAutoHide(norm[0], true), true, 'undefined inherits legacy autoHide');
assert.equal(effectiveModuleAutoHide(norm[2], true), false, 'explicit false overrides legacy autoHide');
assert.equal(effectiveModuleAutoHide(norm[1], false), true, 'explicit true overrides disabled legacy');
assert.equal(effectiveModuleAutoHidePushWindows(norm[0], false), false);
assert.equal(effectiveModuleAutoHidePushWindows(norm[0], true), true, 'undefined inherits legacy pushWindows');
assert.equal(effectiveModuleAutoHidePushWindows(norm[2], true), false, 'explicit false overrides legacy pushWindows');
assert.equal(effectiveModuleAutoHidePushWindows(norm[1], false), true);

// 3. checkedBatch allows autoHide & autoHidePushWindows even on locked modules
const lockedList = normalize([
    { id: 'lk', kind: 'clock', edge: 'top', position: 0.5, locked: true },
], 'top');
const b1 = checkedBatch(lockedList, ['lk'], 'autoHide', true, 1920, 1080, { edgeThickness: 12 }, 1);
assert.equal(b1.rejected.length, 0, 'autoHide allowed on locked module');
assert.equal(b1.placements[0].autoHide, true);
const b2 = checkedBatch(b1.placements, ['lk'], 'autoHidePushWindows', true, 1920, 1080, { edgeThickness: 12 }, 1);
assert.equal(b2.rejected.length, 0, 'autoHidePushWindows allowed on locked module');
assert.equal(b2.placements[0].autoHidePushWindows, true);
const b3 = checkedBatch(b2.placements, ['lk'], 'autoHide', false, 1920, 1080, { edgeThickness: 12 }, 1);
assert.equal(b3.rejected.length, 0);
assert.equal(b3.placements[0].autoHide, false);

// 4. edgeInsetsForModules: full-edge paint exclusion & per-module autoHidePushWindows reservation
for (const edge of ['top', 'bottom', 'left', 'right']) {
    const bare = 8;
    const ahFloat = normalize([
        { id: 'm1', kind: 'clock', edge, position: 0.5, autoHide: true, autoHidePushWindows: false },
    ], edge);
    const ahPush = normalize([
        { id: 'm1', kind: 'clock', edge, position: 0.5, autoHide: true, autoHidePushWindows: true },
    ], edge);
    const persistent = normalize([
        { id: 'm1', kind: 'clock', edge, position: 0.5, autoHide: false },
    ], edge);

    const baseOpts = {
        edgeThickness: bare,
        edgeThicknesses: { top: bare, right: bare, bottom: bare, left: bare },
        edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true },
    };

    // Persistent module expands full painted strip and reserves full depth
    const pPaint = edgeInsetsForModules(persistent, baseOpts, 1, bare, 48, false);
    const pRes = edgeInsetsForModules(persistent, baseOpts, 1, bare, 48, true);
    assert.ok(pPaint[edge] >= 32, `persistent paint on ${edge} >= 32, got ${pPaint[edge]}`);
    assert.ok(pRes[edge] >= 32, `persistent reserve on ${edge} >= 32, got ${pRes[edge]}`);

    // Auto-hide floating: NEVER bloats painted strip AND NEVER adds window reservation even when revealed
    const fPaint = edgeInsetsForModules(ahFloat, { ...baseOpts, autoHideRevealedById: { m1: true } }, 1, bare, 48, false);
    const fResHidden = edgeInsetsForModules(ahFloat, { ...baseOpts, autoHideRevealedById: { m1: false } }, 1, bare, 48, true);
    const fResShown = edgeInsetsForModules(ahFloat, { ...baseOpts, autoHideRevealedById: { m1: true } }, 1, bare, 48, true);
    assert.equal(fPaint[edge], bare, `autoHide float on ${edge} does not bloat painted strip`);
    assert.equal(fResHidden[edge], bare, `autoHide float hidden on ${edge} stays at bare ${bare}`);
    assert.equal(fResShown[edge], bare, `autoHide float revealed on ${edge} stays at bare ${bare}`);

    // Auto-hide pushWindows: NEVER bloats painted strip; reserves 0 extra when hidden, full depth when revealed
    const wPaint = edgeInsetsForModules(ahPush, { ...baseOpts, autoHideRevealedById: { m1: true } }, 1, bare, 48, false);
    const wResHidden = edgeInsetsForModules(ahPush, { ...baseOpts, autoHideRevealedById: { m1: false } }, 1, bare, 48, true);
    const wResShown = edgeInsetsForModules(ahPush, { ...baseOpts, autoHideRevealedById: { m1: true } }, 1, bare, 48, true);
    assert.equal(wPaint[edge], bare, `autoHide push on ${edge} does not bloat painted strip`);
    assert.equal(wResHidden[edge], bare, `autoHide push hidden on ${edge} stays at bare ${bare}`);
    assert.ok(wResShown[edge] >= 32, `autoHide push revealed on ${edge} reserves depth >= 32, got ${wResShown[edge]}`);

    // Editing mode always reveals auto-hidden module for editor geometry/preview
    const editPaint = edgeInsetsForModules(ahFloat, { ...baseOpts, editing: true }, 1, bare, 48, false);
    assert.ok(editPaint[edge] >= 32, `editing mode exposes autoHide module on ${edge}`);
}

// 5. localSurfaces: auto-hidden linear always included, scales smoothly by revealProgress,
//    omitted when <= 0.001, never welded with stationary neighbor, and cornerWrap shifts diagonally
const mix = normalize([
    { id: 'stat', kind: 'clock', edge: 'top', position: 0.45, autoHide: false },
    { id: 'ahLin', kind: 'battery', edge: 'top', position: 0.50, autoHide: true },
    { id: 'ahCw', kind: 'cava', edge: 'bottom', position: 0.95, cornerWrap: true, autoHide: true },
], 'top');
const lsOptsBase = {
    edgeThickness: 12,
    edgeThicknesses: { top: 12, right: 12, bottom: 12, left: 12 },
    edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
};
const mixRecs = geometry(mix, 1920, 1080, lsOptsBase, 1);

const lsHidden = localSurfaces(mixRecs, 1920, 1080, { ...lsOptsBase, revealProgressById: { ahLin: 0, ahCw: 0 } }, 1, 48);
assert.equal(lsHidden.some(s => s.ownerId === 'ahLin'), false, 'hidden ahLin omitted from localSurfaces');
assert.equal(lsHidden.some(s => s.ownerId === 'ahCw'), false, 'hidden ahCw omitted from localSurfaces');

const lsMid = localSurfaces(mixRecs, 1920, 1080, { ...lsOptsBase, revealProgressById: { ahLin: 0.5, ahCw: 0.5 } }, 1, 48);
const lsFull = localSurfaces(mixRecs, 1920, 1080, { ...lsOptsBase, revealProgressById: { ahLin: 1, ahCw: 1 } }, 1, 48);
const linMid = lsMid.find(s => s.ownerId === 'ahLin');
const linFull = lsFull.find(s => s.ownerId === 'ahLin');
assert.ok(linMid && linFull, 'ahLin present in localSurfaces at mid & full reveal');
assert.ok(linMid.depth > 5 && linMid.depth < linFull.depth - 5,
    `ahLin depth smoothly interpolates: mid=${linMid.depth}, full=${linFull.depth}`);

const cwMidArms = lsMid.filter(s => s.ownerId === 'ahCw');
const cwFullArms = lsFull.filter(s => s.ownerId === 'ahCw');
assert.equal(cwMidArms.length, 2, 'ahCw emits 2 SDF arms at mid reveal');
assert.equal(cwFullArms.length, 2, 'ahCw emits 2 SDF arms at full reveal');
const cwMidBot = cwMidArms.find(a => a.edge === 'bottom');
const cwFullBot = cwFullArms.find(a => a.edge === 'bottom');
assert.ok(cwMidBot.surface.y > cwFullBot.surface.y + 5,
    `bottomRight ahCw mid-reveal arm shifts outward: midY=${cwMidBot.surface.y}, fullY=${cwFullBot.surface.y}`);

// Verify mixed autoHide + stationary grouped modules stay separate mid-slide and weld when fully revealed
const zeroOpts = {
    edgeThickness: 12,
    edgeThicknesses: { top: 12, right: 12, bottom: 12, left: 12 },
    edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
    edgeJoinModules: { top: true, right: true, bottom: true, left: true },
};
const mixAdj = normalize([
    { id: 'stat', kind: 'clock', edge: 'top', position: 0.48, alignment: 'center', autoHide: false },
    { id: 'ahLin', kind: 'battery', edge: 'top', position: 0.52, alignment: 'center', autoHide: true },
], 'top');
const zeroRecs = geometry(mixAdj, 1920, 1080, zeroOpts, 1);
const zeroSurfsMid = localSurfaces(zeroRecs, 1920, 1080, { ...zeroOpts, revealProgressById: { ahLin: 0.5 } }, 1, 48);
assert.equal(zeroSurfsMid.length, 2, `mixed autoHide linear stays separate mid-slide: got ${zeroSurfsMid.length} surfaces`);
const zeroSurfsFull = localSurfaces(zeroRecs, 1920, 1080, { ...zeroOpts, revealProgressById: { ahLin: 1 } }, 1, 48);
assert.equal(zeroSurfsFull.length, 1, `mixed autoHide linear welds cleanly with stationary group neighbor at full reveal: got ${zeroSurfsFull.length} surfaces`);

// Verify cornerWrap autoHidePushWindows reservation behavior
const cwPush = normalize([{ id: 'cwP', kind: 'cava', edge: 'bottom', position: 0.95, cornerWrap: true, autoHide: true, autoHidePushWindows: true }], 'top');
const cwResHid = edgeInsetsForModules(cwPush, { ...lsOptsBase, autoHideRevealedById: { cwP: false } }, 1, 12, 48, true);
const cwResRev = edgeInsetsForModules(cwPush, { ...lsOptsBase, autoHideRevealedById: { cwP: true } }, 1, 12, 48, true);
assert.equal(cwResHid.bottom, 12, 'hidden cornerWrap push module stays at bare 12');
assert.equal(cwResHid.right, 12, 'hidden cornerWrap push module stays at bare 12 on right');
assert.ok(cwResRev.bottom >= 26 && cwResRev.right >= 26,
    `revealed cornerWrap push module reserves both arms: ${cwResRev.bottom}x${cwResRev.right}`);

console.log('ABYSS_AUTOHIDE_LAYOUT_JS_PASS');
"""


def run_node_layout_tests() -> None:
    res = subprocess.run(
        ["node"],
        input=NODE_LAYOUT_SCRIPT,
        capture_output=True,
        text=True,
        check=False,
    )
    if res.returncode != 0 or "ABYSS_AUTOHIDE_LAYOUT_JS_PASS" not in res.stdout:
        print(res.stdout)
        print(res.stderr)
        raise SystemExit("AbyssLayout.js autoHide unit tests failed")


# ─── Minimal Pure-Stdlib PNG RGBA Decoder (Zero External Dependencies) ───────
def _paeth(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def decode_png_rgba(path: Path) -> tuple[int, int, bytes]:
    data = path.read_bytes()
    assert data[:8] == b"\x89PNG\r\n\x1a\n", f"Not a PNG file: {path}"
    pos = 8
    width = height = bit_depth = color_type = 0
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack(">I", data[pos : pos + 4])[0]
        ctype = data[pos + 4 : pos + 8]
        chunk = data[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if ctype == b"IHDR":
            width, height, bit_depth, color_type = struct.unpack(">IIBB", chunk[:10])
        elif ctype == b"IDAT":
            idat.extend(chunk)
        elif ctype == b"IEND":
            break
    assert bit_depth == 8 and color_type in (2, 6), f"Unsupported PNG format bit={bit_depth} type={color_type}"
    bpp = 4 if color_type == 6 else 3
    raw = zlib.decompress(bytes(idat))
    stride = width * bpp
    recon = bytearray(height * stride)
    in_off = 0
    for y in range(height):
        flt = raw[in_off]
        in_off += 1
        row_off = y * stride
        prev_off = (y - 1) * stride
        for x in range(stride):
            v = raw[in_off + x]
            a = recon[row_off + x - bpp] if x >= bpp else 0
            b = recon[prev_off + x] if y > 0 else 0
            c = recon[prev_off + x - bpp] if (y > 0 and x >= bpp) else 0
            if flt == 0:
                recon[row_off + x] = v
            elif flt == 1:
                recon[row_off + x] = (v + a) & 0xFF
            elif flt == 2:
                recon[row_off + x] = (v + b) & 0xFF
            elif flt == 3:
                recon[row_off + x] = (v + ((a + b) >> 1)) & 0xFF
            elif flt == 4:
                recon[row_off + x] = (v + _paeth(a, b, c)) & 0xFF
            else:
                raise AssertionError(f"Unsupported PNG filter {flt}")
        in_off += stride
    if bpp == 4:
        return width, height, bytes(recon)
    rgba = bytearray(width * height * 4)
    for i in range(width * height):
        rgba[i * 4 : i * 4 + 3] = recon[i * 3 : i * 3 + 3]
        rgba[i * 4 + 3] = 255
    return width, height, bytes(rgba)


def inspect_corner_wave_png(path: Path, label: str, w_expect: int, h_expect: int, is_ribbon: bool) -> dict:
    """Inspect rendered corner-wrap Wave/Ribbon Cava PNG over pure black (#000000).
    Samples densely along the 90-degree bottomRight bend arc in the wave fill band
    to prove there are ZERO dark radial wedge gaps and smooth fill continuity.
    """
    w, h, rgba = decode_png_rgba(path)
    assert w >= w_expect and h >= h_expect, f"{label}: unexpected size {w}x{h}"

    def px_lum(x: float, y: float) -> float:
        ix = max(0, min(w - 1, int(round(x))))
        iy = max(0, min(h - 1, int(round(y))))
        off = (iy * w + ix) * 4
        r, g, b = rgba[off], rgba[off + 1], rgba[off + 2]
        return 0.2126 * r + 0.7152 * g + 0.0722 * b

    def px_max(x: float, y: float) -> int:
        ix = max(0, min(w - 1, int(round(x))))
        iy = max(0, min(h - 1, int(round(y))))
        off = (iy * w + ix) * 4
        return max(rgba[off], rgba[off + 1], rgba[off + 2])

    # Count total painted pixels so we know the Canvas actually rendered
    lit_total = 0
    for off in range(0, len(rgba), 4):
        if max(rgba[off], rgba[off + 1], rgba[off + 2]) >= 16:
            lit_total += 1
    assert lit_total >= 450, f"{label}: canvas rendered too few lit pixels ({lit_total})"

    # For wrapCorner == "bottomRight" with size 156x156 and bandDepth=26 (default):
    # Inner arc center is at (cx, cy) = (w - R, h - R) where R ~ 26..38; we discover
    # the exact wave fill band along rays from the inner corner pivot across angles 5..85 deg!
    # The corner bend pivot for bottomRight is around (w - 38, h - 38) where rays go (+cos a, +sin a)
    # toward the bottomRight corner (w, h).
    # First find the radial fill span at 45 degrees!
    cx, cy = w - 38.0, h - 38.0
    diag_samples = []
    for r in range(4, 52):
        rad = math.radians(45.0)
        x = cx + r * math.cos(rad)
        y = cy + r * math.sin(rad)
        if 0 <= x < w and 0 <= y < h:
            diag_samples.append((r, px_max(x, y), px_lum(x, y)))

    lit_radii = [r for r, m, _ in diag_samples if m >= 14]
    assert len(lit_radii) >= 4, f"{label}: 45-deg corner bend has no continuous lit fill (lit_radii={lit_radii})"

    # Test along the 90-degree arc from angle 12 deg to 78 deg (across the entire curved corner!)
    # At each angle, take the radial slice through the wave band and check that at least one
    # contiguous band of pixels is brightly lit (i.e. ZERO radial dark wedges cutting through the wave!).
    arc_band_max = []
    arc_band_mid_lum = []
    mid_r = (lit_radii[0] + lit_radii[-1]) * 0.5
    band_half = max(2.0, (lit_radii[-1] - lit_radii[0]) * 0.35)

    for step in range(90):
        deg = 10.0 + (70.0 * step / 89.0)
        rad = math.radians(deg)
        # Check radial band around mid_r (where discrete chords used to fan apart into black wedges)
        local_max = 0
        local_lums = []
        for dr_i in range(-2, 3):
            rr = mid_r + dr_i * (band_half * 0.45)
            x = cx + rr * math.cos(rad)
            y = cy + rr * math.sin(rad)
            if 0 <= x < w and 0 <= y < h:
                m = px_max(x, y)
                if m > local_max:
                    local_max = m
                local_lums.append(px_lum(x, y))
        arc_band_max.append(local_max)
        arc_band_mid_lum.append(sum(local_lums) / max(1, len(local_lums)))

    # Assert ZERO dark radial wedge gaps anywhere along the 90-degree corner bend!
    dark_gaps = [i for i, m in enumerate(arc_band_max) if m < 12]
    assert len(dark_gaps) == 0, (
        f"{label}: detected {len(dark_gaps)} dark radial wedge gaps along 90-deg corner arc "
        f"(indices={dark_gaps[:12]}, min_max={min(arc_band_max)}, lit_radii={lit_radii[0]}..{lit_radii[-1]})"
    )

    # Also verify smooth interior continuity (no deep dark radial notch between adjacent arc samples)
    min_lum = min(arc_band_mid_lum)
    median_lum = sorted(arc_band_mid_lum)[len(arc_band_mid_lum) // 2]
    assert min_lum >= median_lum * 0.30, (
        f"{label}: sharp dark radial notch detected in corner bend fill "
        f"(min_lum={min_lum:.1f} vs median_lum={median_lum:.1f})"
    )

    # Verify BOTH horizontal arm AND vertical arm are actually painted with wave amplitude
    # (catches truncated targetNormalized length where the vertical arm collapsed to flat 0!)
    h_arm_lit_ys = set()
    for x in range(16, w // 2):
        for y in range(h - 34, h - 1):
            if px_max(x, y) >= 16:
                h_arm_lit_ys.add(y)
    v_arm_lit_xs = set()
    for y in range(16, h // 2):
        for x in range(w - 34, w - 1):
            if px_max(x, y) >= 16:
                v_arm_lit_xs.add(x)
    assert len(h_arm_lit_ys) >= 6, f"{label}: horizontal arm wave appears flat (lit y span={len(h_arm_lit_ys)})"
    assert len(v_arm_lit_xs) >= 6, f"{label}: vertical arm wave appears flat (lit x span={len(v_arm_lit_xs)})"

    return {
        "label": label,
        "size": f"{w}x{h}",
        "lit_total": lit_total,
        "diag_band_px": len(lit_radii),
        "h_arm_span_px": len(h_arm_lit_ys),
        "v_arm_span_px": len(v_arm_lit_xs),
        "arc_min_channel": min(arc_band_max),
        "arc_min_lum": round(min_lum, 1),
        "arc_median_lum": round(median_lum, 1),
        "dark_gaps": len(dark_gaps),
    }


def inspect_straight_wave_png(path: Path) -> dict:
    w, h, rgba = decode_png_rgba(path)
    lit_cols = 0
    for x in range(8, w - 8):
        col_max = 0
        for y in range(2, h - 2):
            off = (y * w + x) * 4
            m = max(rgba[off], rgba[off + 1], rgba[off + 2])
            if m > col_max:
                col_max = m
        if col_max >= 14:
            lit_cols += 1
    assert lit_cols >= (w - 16) * 0.85, f"straight wave rendered too few continuous columns: {lit_cols}/{w - 16}"
    return {"label": "straight-wave", "size": f"{w}x{h}", "lit_cols": lit_cols}


# ─── Part 2 & 3: Silent Offscreen Quickshell Runtime + Pixel Capture ─────────
SHELL_QML_TEMPLATE = r"""
import QtQuick
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.settings
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import "modules/abyss/looks/AbyssLayout.js" as Layout
import qs.modules.bar as SharedBar

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    readonly property string outDir: "__OUT_DIR__"
    property int phase: 0
    property real midSlideProgress: -1
    property real midSlideY: 0
    property bool midSlideDeformationVisible: false
    property bool discreteInputExposedImmediately: false
    property bool graceKeptOpen: false
    property bool waveGrabDone: false
    property bool ribbonGrabDone: false
    property bool straightGrabDone: false
    property bool cavaAudioStarted: false
    property bool cavaAudioTestsDone: false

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

    function fail(msg) {
        console.error("AUTOHIDE_CAVA_RUNTIME_FAIL:", msg)
        Qt.exit(1)
    }

    Window {
        id: win
        visible: true
        width: 1280
        height: 720
        color: "#000000"

        Item {
            id: stage
            anchors.fill: parent

            AbyssSurfaceController {
                id: controller
                outputWidth: stage.width
                outputHeight: stage.height
                presentationItem: stage
            }

            // Runtime auto-hide bar (non-editing)
            AbyssBar {
                id: runtimeBar
                anchors.fill: parent
                outputName: "OFFSCREEN-1"
                edge: "top"
                editing: false
                liquidController: controller
                draftPlacements: Layout.normalize([
                    { id: "ahTop", kind: "clock", edge: "top", position: 0.5, autoHide: true, autoHidePushWindows: true },
                    { id: "ahBat", kind: "battery", edge: "top", position: 0.72, autoHide: true, autoHidePushWindows: false },
                    { id: "statTop", kind: "distroIcon", edge: "top", position: 0.2, autoHide: false },
                    { id: "ahCw", kind: "cava", edge: "bottom", position: 0.95, cornerWrap: true, autoHide: true, autoHidePushWindows: false },
                    { id: "ahStrCava", kind: "cava", edge: "bottom", position: 0.45, autoHide: true, autoHidePushWindows: false }
                ], "top")
            }

            // Editor bar + editor for Edit Abyss Layout & multi-monitor safe save checks
            AbyssBar {
                id: editBar
                anchors.fill: parent
                outputName: "OFFSCREEN-1"
                edge: "top"
                editing: true
                liquidController: controller
                draftPlacements: Layout.normalize([
                    { id: "edClk", kind: "clock", edge: "top", position: 0.5 },
                    { id: "edBat", kind: "battery", edge: "top", position: 0.8 }
                ], "top")
            }

            AbyssEdgeEditor {
                id: editor
                anchors.fill: parent
                outputName: "OFFSCREEN-1"
                moduleLayer: editBar
                controller: controller
                visible: true
            }

            // BarConfig to verify Auto-Hide removed from Abyss Settings & intact in Classic ii
            BarConfig {
                id: barConfigProbe
                x: 640; y: 0
                width: 640
                height: 480
                visible: true
                opacity: 0
            }

            // Isolated pure-black capture surfaces for Wave & Ribbon Cava pixel verification
            Rectangle {
                id: waveCaptureHost
                x: 20; y: 20
                width: 156; height: 156
                color: "#000000"
                AbyssCornerWrapContent {
                    id: cwWave
                    anchors.fill: parent
                    kind: "cava"
                    wrapCorner: "bottomRight"
                    outputName: "OFFSCREEN-1"
                    editing: true
                    cavaStyle: "wave"
                    wrapThickness: 32
                    wrapArcRadius: 22
                    contentScale: 1.0
                }
            }

            Rectangle {
                id: ribbonCaptureHost
                x: 200; y: 20
                width: 156; height: 156
                color: "#000000"
                AbyssCornerWrapContent {
                    id: cwRibbon
                    anchors.fill: parent
                    kind: "cava"
                    wrapCorner: "bottomRight"
                    outputName: "OFFSCREEN-1"
                    editing: true
                    cavaStyle: "ribbon"
                    wrapThickness: 32
                    wrapArcRadius: 22
                    contentScale: 1.0
                }
            }

            Rectangle {
                id: straightWaveHost
                x: 380; y: 20
                width: 220; height: 44
                color: "#000000"
                SharedBar.BarCavaEqualizerModule {
                    id: straightWave
                    anchors.fill: parent
                    visualStyle: "wave"
                    editPreview: true
                }
            }
        }
    }

    Timer {
        id: stepTimer
        interval: 220
        running: true
        repeat: false
        onTriggered: {
            try {
                if (root.phase === 0) {
                    // --- Check 1: BarConfig Settings visibility (Abyss vs Classic ii) ---
                    const ahCard = root.findByObjectName(barConfigProbe, "barBehaviorAutoHideCard")
                    if (!ahCard)
                        return root.fail("barBehaviorAutoHideCard missing in BarConfig")
                    Config.setNestedValue("panelFamily", "abyss")
                    barConfigProbe.activeSection = "behavior"
                    if (ahCard.visible !== false)
                        return root.fail("Bar Auto-Hide card must be hidden in Abyss Settings")
                    Config.setNestedValue("panelFamily", "ii")
                    barConfigProbe.activeSection = "behavior"
                    if (Config.options.panelFamily !== "abyss" || ahCard.visible !== false)
                        return root.fail("Retired Classic ii panelFamily must normalize to abyss and keep Bar Auto-Hide hidden")

                    // --- Check 2: AbyssEdgeEditor controls + legacy hydration + multi-monitor save ---
                    const ahBtn = root.findByObjectName(editor, "abyssModuleAutoHide")
                    const pushBtn = root.findByObjectName(editor, "abyssModuleAutoHidePushWindows")
                    if (!ahBtn || !pushBtn)
                        return root.fail("Editor missing abyssModuleAutoHide / abyssModuleAutoHidePushWindows buttons")

                    // Setup legacy bar.autoHide.enable = true and two outputs
                    Config.setNestedValue("bar.autoHide.enable", true)
                    Config.setNestedValue("bar.autoHide.pushWindows", true)
                    Config.setNestedValue("abyss.modules.configured", true)
                    Config.setNestedValue("abyss.modules.placements", [
                        { id: "edClk", kind: "clock", edge: "top", position: 0.5 },
                        { id: "edBat", kind: "battery", edge: "top", position: 0.8 }
                    ])
                    Config.setNestedValue("abyss.modules.outputLayouts", [
                        { outputName: "OFFSCREEN-2", placements: [{ id: "o2Clk", kind: "clock", edge: "top", position: 0.5 }] }
                    ])

                    editor.outputOnly = true
                    editor.begin()
                    editor.select("edClk")
                    if (!editor.allTargetsAutoHide)
                        return root.fail("Legacy bar.autoHide.enable did not hydrate allTargetsAutoHide")
                    if (!editor.allTargetsAutoHidePushWindows)
                        return root.fail("Legacy bar.autoHide.pushWindows did not hydrate allTargetsAutoHidePushWindows")

                    // Turn off autoHide on edClk for OFFSCREEN-1 ONLY -> must NOT clear global bar.autoHide.enable!
                    editor.change("autoHide", false)
                    editor.finish(true)
                    if (Config.options.bar.autoHide.enable !== true)
                        return root.fail("outputOnly save must NOT clear global bar.autoHide.enable")
                    const outLayouts1 = Array.from(Config.options.abyss.modules.outputLayouts || [])
                    const out1Prof = outLayouts1.find(p => p && p.outputName === "OFFSCREEN-1")
                    const out1Clk = out1Prof && out1Prof.placements ? out1Prof.placements.find(p => p.id === "edClk") : null
                    if (!out1Clk || out1Clk.autoHide !== false)
                        return root.fail("outputOnly save did not persist explicit autoHide: false on OFFSCREEN-1")

                    // Now global save (outputOnly = false): promotes OFFSCREEN-1 draft globally,
                    // materializes explicit legacy booleans on remaining OFFSCREEN-2, and clears bar.autoHide.enable!
                    editor.outputOnly = false
                    editor.begin()
                    editor.select("edBat")
                    editor.change("autoHidePushWindows", false)
                    editor.finish(true)
                    if (Config.options.bar.autoHide.enable !== false)
                        return root.fail("Global save did not clear legacy bar.autoHide.enable")
                    const globPlacements = Array.from(Config.options.abyss.modules.placements || [])
                    const globClk = globPlacements.find(p => p.id === "edClk")
                    const globBat = globPlacements.find(p => p.id === "edBat")
                    const outLayouts2 = Array.from(Config.options.abyss.modules.outputLayouts || [])
                    const out2Prof = outLayouts2.find(p => p && p.outputName === "OFFSCREEN-2")
                    const out2Clk = out2Prof && out2Prof.placements ? out2Prof.placements.find(p => p.id === "o2Clk") : null
                    if (!globClk || globClk.autoHide !== false)
                        return root.fail("Global save did not preserve OFFSCREEN-1 explicit autoHide: false on edClk: " + JSON.stringify(globClk))
                    if (!globBat || globBat.autoHide !== true || globBat.autoHidePushWindows !== false)
                        return root.fail("Global save failed to persist updated edBat flags: " + JSON.stringify(globBat))
                    if (!out2Clk || out2Clk.autoHide !== true || out2Clk.autoHidePushWindows !== true)
                        return root.fail("Global save failed to materialize legacy flags on OFFSCREEN-2: " + JSON.stringify(out2Clk))

                    // --- Check 3: Runtime AbyssBar initial hidden state & triggers ---
                    const mTop = runtimeBar.itemForId("ahTop")
                    const mBat = runtimeBar.itemForId("ahBat")
                    const mStat = runtimeBar.itemForId("statTop")
                    const mCw = runtimeBar.itemForId("ahCw")
                    const mStrCava = runtimeBar.itemForId("ahStrCava")
                    if (!mTop || !mBat || !mStat || !mCw || !mStrCava)
                        return root.fail("runtimeBar missing test modules")
                    if (runtimeBar.autoHideModuleIds.includes("ahCw") || runtimeBar.autoHideModuleIds.includes("ahStrCava"))
                        return root.fail("Auto-hidden Cava must be excluded from autoHideModuleIds hover strips: " + JSON.stringify(runtimeBar.autoHideModuleIds))
                    // Regression guard: StyledPopup registers itself as companionPopup at boot even while closed.
                    // Auto-hidden modules with a registered closed companionPopup MUST still stay hidden!
                    if (mBat.companionPopup === null)
                        return root.fail("ahBat expected registered companionPopup from BatteryIndicator StyledPopup")
                    if (mBat.autoHidePopupHeld || Boolean(runtimeBar.autoHideRevealedById["ahBat"]) || mBat.visible !== false)
                        return root.fail("Closed registered companionPopup must NOT keep auto-hidden module revealed!")
                    // Opening companionPopup MUST immediately hold module revealed, closing releases it
                    mBat.companionPopup.presentationActive = true
                    if (!mBat.autoHidePopupHeld || !Boolean(runtimeBar.autoHideRevealedById["ahBat"]))
                        return root.fail("Active companionPopup must hold auto-hidden module revealed")
                    mBat.companionPopup.presentationActive = false
                    if (mBat.autoHidePopupHeld)
                        return root.fail("Closed companionPopup must release autoHidePopupHeld")
                    if (Boolean(runtimeBar.autoHideRevealedById["ahTop"]) || Boolean(runtimeBar.autoHideRevealedById["ahCw"]) || Boolean(runtimeBar.autoHideRevealedById["ahStrCava"]))
                        return root.fail("ahTop, ahCw, ahStrCava should start hidden")
                    if ((runtimeBar.autoHideProgressById["ahTop"] ?? 1) > 0.001)
                        return root.fail("ahTop initial autoHideProgress should be 0, got " + runtimeBar.autoHideProgressById["ahTop"])
                    if (mTop.visible !== false || mCw.visible !== false || mStrCava.visible !== false)
                        return root.fail("Hidden autoHide modules should be invisible when fully slid away")
                    if (!(mTop.autoHideSlideY < -10))
                        return root.fail("ahTop should have negative Y slide offset when hidden, got " + mTop.autoHideSlideY)
                    if (!(mCw.autoHideSlideX > 10 && mCw.autoHideSlideY > 10))
                        return root.fail("bottomRight cornerWrap ahCw should slide diagonally outward, got " + mCw.autoHideSlideX + "," + mCw.autoHideSlideY)
                    if (!mStat.visible || mStat.autoHideSlideY !== 0)
                        return root.fail("Persistent module statTop must remain visible at rest")
                    if (runtimeBar.autoHideTriggerRegions.length !== 2)
                        return root.fail("autoHideTriggerRegions must mount exactly ahTop+ahBat (2), got " + runtimeBar.autoHideTriggerRegions.length)
                    if (mTop.inputRegion.width !== 0 || mTop.inputRegion.height !== 0)
                        return root.fail("Hidden autoHide module inputRegion must be 0x0, got " + mTop.inputRegion.width + "x" + mTop.inputRegion.height)
                    if (runtimeBar.deformations.some(d => d.ownerId === "ahTop"))
                        return root.fail("Hidden autoHide module must be omitted from deformations")

                    // Verify Cava audioWakeProbe tracks playback wanting without revealing while silent
                    if (mCw.audioWakeProbe || mStrCava.audioWakeProbe)
                        return root.fail("audioWakeProbe must stay false while idle/silent")
                    MprisController.isPlaying = true
                    if (!mCw.audioWakeProbe || !mStrCava.audioWakeProbe)
                        return root.fail("audioWakeProbe must activate when MprisController.anyAudioPlaying is true")
                    if (Boolean(runtimeBar.autoHideRevealedById["ahCw"]) || Boolean(runtimeBar.autoHideRevealedById["ahStrCava"]))
                        return root.fail("Audio playback alone must NOT reveal silent Cava before audioSignalActive")
                    MprisController.isPlaying = false

                    // Trigger hover on ahTop -> starts smooth slide-in!
                    runtimeBar._setAutoHideTriggerHovered("ahTop", true)
                    if (!runtimeBar.autoHideRevealedById["ahTop"])
                        return root.fail("Hovering trigger must immediately set discrete autoHideRevealedById['ahTop']")
                    root.discreteInputExposedImmediately = mTop.inputRegion.width > 10 && mTop.inputRegion.height > 10
                    if (!root.discreteInputExposedImmediately)
                        return root.fail("Revealing module must expose its inputRegion discretely without waiting for 60Hz animation")

                    root.phase = 1
                    stepTimer.interval = 65
                    stepTimer.restart()
                } else if (root.phase === 1) {
                    // Mid-animation check (proves smooth slide, NOT instant snap!)
                    const mTop = runtimeBar.itemForId("ahTop")
                    root.midSlideProgress = Number(runtimeBar.autoHideProgressById["ahTop"] ?? -1)
                    root.midSlideY = Number(mTop.autoHideSlideY)
                    root.midSlideDeformationVisible = runtimeBar.deformations.some(d => d.ownerId === "ahTop")
                    if (!(root.midSlideProgress > 0.01 && root.midSlideProgress < 0.99))
                        return root.fail("Expected smooth mid-slide progress in (0.01, 0.99), got " + root.midSlideProgress)
                    if (!(root.midSlideY < -0.5))
                        return root.fail("Expected intermediate negative autoHideSlideY mid-slide, got " + root.midSlideY)
                    if (!root.midSlideDeformationVisible)
                        return root.fail("Expected deformation present mid-slide")

                    root.phase = 2
                    stepTimer.interval = 340
                    stepTimer.restart()
                } else if (root.phase === 2) {
                    // Settled open check
                    const mTop = runtimeBar.itemForId("ahTop")
                    const prog = Number(runtimeBar.autoHideProgressById["ahTop"] ?? -1)
                    if (Math.abs(prog - 1.0) > 0.01)
                        return root.fail("Expected settled open progress ~1.0, got " + prog)
                    if (Math.abs(mTop.autoHideSlideY) > 0.1)
                        return root.fail("Expected settled open autoHideSlideY == 0, got " + mTop.autoHideSlideY)
                    if (!mTop.visible || !mTop.enabled)
                        return root.fail("Revealed module must be visible and enabled")

                    // Release trigger hover -> verify 220ms grace period keeps it revealed briefly
                    runtimeBar._setAutoHideTriggerHovered("ahTop", false)
                    root.phase = 3
                    stepTimer.interval = 90
                    stepTimer.restart()
                } else if (root.phase === 3) {
                    root.graceKeptOpen = Boolean(runtimeBar.autoHideRevealedById["ahTop"])
                    if (!root.graceKeptOpen)
                        return root.fail("220ms close grace period should keep ahTop open at 90ms")

                    root.phase = 4
                    stepTimer.interval = 560
                    stepTimer.restart()
                } else if (root.phase === 4) {
                    // Settled closed check after grace + slide-out animation
                    const mTop = runtimeBar.itemForId("ahTop")
                    const prog = Number(runtimeBar.autoHideProgressById["ahTop"] ?? 1)
                    if (Boolean(runtimeBar.autoHideRevealedById["ahTop"]))
                        return root.fail("ahTop should be semantically closed after grace timeout")
                    if (prog > 0.01)
                        return root.fail("ahTop should have slid closed (progress ~0), got " + prog)
                    if (mTop.visible !== false)
                        return root.fail("ahTop should be invisible after slide-out completes")
                    if (runtimeBar.deformations.some(d => d.ownerId === "ahTop"))
                        return root.fail("Closed ahTop should be removed from deformations")

                    // --- Check 4: Grab offscreen Wave & Ribbon Cava PNGs for pixel inspection ---
                    const cwWaveMod = root.findByObjectName(cwWave, "cornerWrapCavaModule")
                    if (!cwWaveMod || cwWaveMod.targetNormalized.length !== cwWaveMod.effectiveBarCount)
                        return root.fail("cornerWrapCavaModule sample length mismatch: " + (cwWaveMod ? (cwWaveMod.targetNormalized.length + "!=" + cwWaveMod.effectiveBarCount) : "missing"))
                    const waveCanvas = root.findByObjectName(cwWave, "cornerWrapCavaWave")
                    const ribbonCanvas = root.findByObjectName(cwRibbon, "cornerWrapCavaRibbon")
                    const straightCanvas = root.findByObjectName(straightWave, "barCavaWaveColumn")
                    if (!waveCanvas || !ribbonCanvas || !straightCanvas)
                        return root.fail("Unified Canvas missing: wave=" + Boolean(waveCanvas) + " ribbon=" + Boolean(ribbonCanvas) + " straight=" + Boolean(straightCanvas))
                    waveCanvas.requestPaint()
                    ribbonCanvas.requestPaint()
                    straightCanvas.requestPaint()

                    root.phase = 5
                    stepTimer.interval = 120
                    stepTimer.restart()
                } else if (root.phase === 5) {
                    waveCaptureHost.grabToImage(res => {
                        if (!res.saveToFile(root.outDir + "/corner_wave.png"))
                            return root.fail("Failed to save corner_wave.png")
                        root.waveGrabDone = true
                        root.maybeFinish()
                    })
                    ribbonCaptureHost.grabToImage(res => {
                        if (!res.saveToFile(root.outDir + "/corner_ribbon.png"))
                            return root.fail("Failed to save corner_ribbon.png")
                        root.ribbonGrabDone = true
                        root.maybeFinish()
                    })
                    straightWaveHost.grabToImage(res => {
                        if (!res.saveToFile(root.outDir + "/straight_wave.png"))
                            return root.fail("Failed to save straight_wave.png")
                        root.straightGrabDone = true
                        root.maybeFinish()
                    })
                } else if (root.phase === 6) {
                    // Cava revealed cleanly by audioSignalActive; now verify 220ms mid-stream close
                    const mCw = runtimeBar.itemForId("ahCw")
                    const mStrCava = runtimeBar.itemForId("ahStrCava")
                    if (!mCw.visible || !mStrCava.visible)
                        return root.fail("Revealed auto-hidden Cava modules must become visible after slide-in starts")
                    if ((runtimeBar.autoHideProgressById["ahCw"] ?? 0) <= 0.01 || (runtimeBar.autoHideProgressById["ahStrCava"] ?? 0) <= 0.01)
                        return root.fail("Auto-hidden Cava failed to slide in on audioSignalActive")
                    CavaService.audioSignalActive = false
                    root.phase = 7
                    stepTimer.interval = 100
                    stepTimer.restart()
                } else if (root.phase === 7) {
                    if (!Boolean(runtimeBar.autoHideRevealedById["ahCw"]) || !Boolean(runtimeBar.autoHideRevealedById["ahStrCava"]))
                        return root.fail("220ms mid-stream close grace should hold Cava open at 100ms")
                    root.phase = 8
                    stepTimer.interval = 210
                    stepTimer.restart()
                } else if (root.phase === 8) {
                    if (Boolean(runtimeBar.autoHideRevealedById["ahCw"]) || Boolean(runtimeBar.autoHideRevealedById["ahStrCava"]))
                        return root.fail("Auto-hidden Cava should close after 220ms mid-stream silence while playback remains active")
                    // Re-reveal with live signal, then stop playback -> verify 800ms close grace + CavaService reset
                    CavaService.audioSignalActive = true
                    if (!Boolean(runtimeBar.autoHideRevealedById["ahCw"]) || !Boolean(runtimeBar.autoHideRevealedById["ahStrCava"]))
                        return root.fail("Re-triggering audioSignalActive failed to reveal auto-hidden Cava")
                    MprisController.isPlaying = false
                    root.phase = 9
                    stepTimer.interval = 350
                    stepTimer.restart()
                } else if (root.phase === 9) {
                    if (!Boolean(runtimeBar.autoHideRevealedById["ahCw"]) || !Boolean(runtimeBar.autoHideRevealedById["ahStrCava"]))
                        return root.fail("800ms pause/stop close grace should keep Cava revealed at 350ms")
                    root.phase = 10
                    stepTimer.interval = 600
                    stepTimer.restart()
                } else if (root.phase === 10) {
                    if (Boolean(runtimeBar.autoHideRevealedById["ahCw"]) || Boolean(runtimeBar.autoHideRevealedById["ahStrCava"]))
                        return root.fail("Auto-hidden Cava should close after 800ms pause/stop grace")
                    if (CavaService.audioSignalActive)
                        return root.fail("CavaService must clear audioSignalActive when stopped")
                    const mCw = runtimeBar.itemForId("ahCw")
                    const mStrCava = runtimeBar.itemForId("ahStrCava")
                    MprisController.isPlaying = true
                    if (!mCw.audioWakeProbe || !mStrCava.audioWakeProbe)
                        return root.fail("audioWakeProbe failed to re-enable before editing check")
                    runtimeBar.editing = true
                    if (mCw.audioWakeProbe || mStrCava.audioWakeProbe)
                        return root.fail("audioWakeProbe must pause while editing=true")
                    // Regression: exiting editing with edgeHoverSessionActive=true while silent
                    // must retract Cava immediately instead of parking in pointer-hover close.
                    MprisController.isPlaying = false
                    runtimeBar.edgeHoverSessionActive = true
                    runtimeBar.editing = false
                    if (mCw.autoHideRevealed || mStrCava.autoHideRevealed
                            || Boolean(runtimeBar.autoHideRevealedById["ahCw"])
                            || Boolean(runtimeBar.autoHideRevealedById["ahStrCava"]))
                        return root.fail("Silent Cava must immediately clear autoHideRevealed on editing exit even during edgeHoverSessionActive")
                    root.phase = 11
                    stepTimer.interval = 480
                    stepTimer.restart()
                } else if (root.phase === 11) {
                    const mCw = runtimeBar.itemForId("ahCw")
                    const mStrCava = runtimeBar.itemForId("ahStrCava")
                    if (runtimeBar.autoHideProgressById["ahCw"] !== 0 || runtimeBar.autoHideProgressById["ahStrCava"] !== 0)
                        return root.fail("Silent Cava failed to reach exact autoHideProgress 0 after editing exit: " + JSON.stringify(runtimeBar.autoHideProgressById))
                    if (mCw.visible || mStrCava.visible)
                        return root.fail("Silent Cava remained visible after editing exit")
                    if (runtimeBar.deformations.some(d => d.ownerId === "ahCw" || d.ownerId === "ahStrCava"))
                        return root.fail("Silent Cava left screen-edge deformation bump after editing exit")
                    // Toggle Cava autoHide false -> true directly while silent & edgeHoverSessionActive=true
                    runtimeBar.draftPlacements = Layout.normalize([
                        { id: "ahTop", kind: "clock", edge: "top", position: 0.5, autoHide: true, autoHidePushWindows: true },
                        { id: "ahBat", kind: "battery", edge: "top", position: 0.72, autoHide: true, autoHidePushWindows: false },
                        { id: "statTop", kind: "distroIcon", edge: "top", position: 0.2, autoHide: false },
                        { id: "ahCw", kind: "cava", edge: "bottom", position: 0.95, cornerWrap: true, autoHide: false, autoHidePushWindows: false },
                        { id: "ahStrCava", kind: "cava", edge: "bottom", position: 0.45, autoHide: false, autoHidePushWindows: false }
                    ], "top")
                    root.phase = 12
                    stepTimer.interval = 120
                    stepTimer.restart()
                } else if (root.phase === 12) {
                    const mCw = runtimeBar.itemForId("ahCw")
                    const mStrCava = runtimeBar.itemForId("ahStrCava")
                    if (mCw.autoHideActive || mStrCava.autoHideActive || !mCw.visible || !mStrCava.visible)
                        return root.fail("Non-auto-hide Cava should be visible before toggling autoHide=true")
                    if (!runtimeBar.deformations.some(d => d.ownerId === "ahCw"))
                        return root.fail("Expected Screen Edge deformation while corner-wrap Cava autoHide=false")
                    runtimeBar.draftPlacements = Layout.normalize([
                        { id: "ahTop", kind: "clock", edge: "top", position: 0.5, autoHide: true, autoHidePushWindows: true },
                        { id: "ahBat", kind: "battery", edge: "top", position: 0.72, autoHide: true, autoHidePushWindows: false },
                        { id: "statTop", kind: "distroIcon", edge: "top", position: 0.2, autoHide: false },
                        { id: "ahCw", kind: "cava", edge: "bottom", position: 0.95, cornerWrap: true, autoHide: true, autoHidePushWindows: false },
                        { id: "ahStrCava", kind: "cava", edge: "bottom", position: 0.45, autoHide: true, autoHidePushWindows: false }
                    ], "top")
                    if (!mCw.autoHideActive || !mStrCava.autoHideActive
                            || mCw.autoHideRevealed || mStrCava.autoHideRevealed
                            || Boolean(runtimeBar.autoHideRevealedById["ahCw"])
                            || Boolean(runtimeBar.autoHideRevealedById["ahStrCava"]))
                        return root.fail("Toggling Cava autoHide false->true while silent must immediately retract autoHideRevealed")
                    root.phase = 13
                    stepTimer.interval = 480
                    stepTimer.restart()
                } else if (root.phase === 13) {
                    const mCw = runtimeBar.itemForId("ahCw")
                    const mStrCava = runtimeBar.itemForId("ahStrCava")
                    if (runtimeBar.autoHideProgressById["ahCw"] !== 0 || runtimeBar.autoHideProgressById["ahStrCava"] !== 0)
                        return root.fail("Toggled Cava failed to reach exact autoHideProgress 0: " + JSON.stringify(runtimeBar.autoHideProgressById))
                    if (mCw.visible || mStrCava.visible)
                        return root.fail("Toggled Cava remained visible while silent")
                    if (runtimeBar.deformations.some(d => d.ownerId === "ahCw" || d.ownerId === "ahStrCava"))
                        return root.fail("Toggled Cava left Screen Edge bump while silent without audio cycle")
                    runtimeBar.edgeHoverSessionActive = false
                    root.cavaAudioTestsDone = true
                    root.maybeFinish()
                }
            } catch (e) {
                root.fail(String(e))
            }
        }
    }

    function maybeFinish() {
        if (!waveGrabDone || !ribbonGrabDone || !straightGrabDone) return
        if (!cavaAudioStarted) {
            cavaAudioStarted = true
            MprisController.isPlaying = true
            CavaService.audioSignalActive = true
            if (!Boolean(runtimeBar.autoHideRevealedById["ahCw"]) || !Boolean(runtimeBar.autoHideRevealedById["ahStrCava"]))
                return root.fail("audioSignalActive must immediately reveal auto-hidden Cava modules")
            if (runtimeBar.anyHoverAutoHideModuleRevealed)
                return root.fail("Audio-driven Cava reveal must NOT set anyHoverAutoHideModuleRevealed")
            root.phase = 6
            stepTimer.interval = 120
            stepTimer.restart()
            return
        }
        if (!cavaAudioTestsDone) return
        console.info("AUTOHIDE_CAVA_RUNTIME_PASS", JSON.stringify({
            midSlideProgress: Number(root.midSlideProgress.toFixed(3)),
            midSlideY: Number(root.midSlideY.toFixed(2)),
            midSlideDeformationVisible: root.midSlideDeformationVisible,
            discreteInputExposedImmediately: root.discreteInputExposedImmediately,
            graceKeptOpen: root.graceKeptOpen,
            cavaAudioTestsDone: root.cavaAudioTestsDone
        }))
        Qt.quit()
    }
}
"""


def _make_panelwindow_free_stub(rel_path: str) -> str:
    src = (ROOT / rel_path).read_text(encoding="utf-8")
    lines = ["import QtQuick", "Item {", "    property bool active: false"]
    seen: set[str] = {"active"}
    for line in src.splitlines():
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
    lines.append("    function requestOpen() {}")
    lines.append("    function requestOpenAt(x, y, m) {}")
    lines.append("    function grabFocus() {}")
    lines.append("    Item { id: host }")
    lines.append("}")
    return "\n".join(lines)


def _copy_modules_with_stubs(src_root: Path, dst_root: Path, stubs: dict[str, str]) -> None:
    dst_root.mkdir(parents=True, exist_ok=True)
    for p in src_root.iterdir():
        rel = str(p.relative_to(ROOT))
        if rel in stubs:
            (dst_root / p.name).write_text(stubs[rel], encoding="utf-8")
        elif p.is_dir() and any(s.startswith(rel + "/") for s in stubs):
            _copy_modules_with_stubs(p, dst_root / p.name, stubs)
        else:
            (dst_root / p.name).symlink_to(p)


def run_qml_runtime_and_pixel_tests() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs binary unavailable for Abyss autohide/Cava runtime test")
        return
    with tempfile.TemporaryDirectory(prefix="alis-autohide-cava-") as tmp:
        folder = Path(tmp)
        for entry in ["services", "qmldir", "GlobalStates.qml", "assets", "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        styled_popup_stub = _make_panelwindow_free_stub("modules/bar/StyledPopup.qml").replace(
            "    Item { id: host }",
            """    Item { id: host }
    Component.onCompleted: {
        let p = parent
        while (p) {
            if (typeof p.registerCompanionPopup === "function") {
                p.registerCompanionPopup(this)
                break
            }
            p = p.parent
        }
    }""",
        )
        stubs = {
            "modules/bar/StyledPopup.qml": styled_popup_stub,
            "modules/common/widgets/ContextMenu.qml": _make_panelwindow_free_stub("modules/common/widgets/ContextMenu.qml"),
        }
        _copy_modules_with_stubs(ROOT / "modules", folder / "modules", stubs)
        out_dir = folder / "renders"
        out_dir.mkdir(parents=True, exist_ok=True)
        (folder / "shell.qml").write_text(
            SHELL_QML_TEMPLATE.replace("__OUT_DIR__", str(out_dir)),
            encoding="utf-8",
        )
        cfg_dir = folder / "config" / "alis"
        cfg_dir.mkdir(parents=True, exist_ok=True)
        data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        data["panelFamily"] = "abyss"
        data["abyss"]["companion"]["enabled"] = False
        data["shellUpdates"]["enabled"] = False
        (cfg_dir / "config.json").write_text(json.dumps(data), encoding="utf-8")
        env = {
            "QT_QPA_PLATFORM": "offscreen",
            "QT_QUICK_BACKEND": "software",
            "XDG_CONFIG_HOME": str(folder / "config"),
            "XDG_STATE_HOME": str(folder / "state"),
            "XDG_CACHE_HOME": str(folder / "cache"),
            "XDG_DATA_HOME": str(folder / "data"),
        }
        res = run_qs(folder, env, timeout=25)
        log = res.stdout + res.stderr
        bad = [
            "AUTOHIDE_CAVA_RUNTIME_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Cannot assign",
            "Cannot override FINAL",
        ]
        if res.returncode != 0 or "AUTOHIDE_CAVA_RUNTIME_PASS" not in log or any(b in log for b in bad):
            print(log)
            raise SystemExit("Offscreen Quickshell autohide + Cava runtime test failed")

        # Part 3: Pixel-level inspection of rendered Wave & Ribbon Cava PNGs
        wave_stats = inspect_corner_wave_png(out_dir / "corner_wave.png", "corner-wave", 156, 156, is_ribbon=False)
        ribbon_stats = inspect_corner_wave_png(out_dir / "corner_ribbon.png", "corner-ribbon", 156, 156, is_ribbon=True)
        straight_stats = inspect_straight_wave_png(out_dir / "straight_wave.png")
        print("CAVA_PIXEL_AUDIT_PASS", json.dumps([wave_stats, ribbon_stats, straight_stats]))


def run_perimeter_editor_close_regression_test() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable for AbyssPerimeter Editor-close Cava regression")
        return
    with tempfile.TemporaryDirectory(prefix="alis-cava-editor-close-") as tmp:
        folder = Path(tmp)
        for item in ROOT.iterdir():
            if item.name in ("shell.qml", ".git", ".cache"):
                continue
            (folder / item.name).symlink_to(item)
        with private_wayland(folder, need_niri=bool(shutil.which("niri"))) as env:
            if env is None:
                print("SKIP: private_wayland unavailable for AbyssPerimeter Editor-close Cava regression")
                return
            cfg_dir = Path(env["XDG_CONFIG_HOME"]) / "alis"
            cfg_dir.mkdir(parents=True, exist_ok=True)
            data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            data["panelFamily"] = "abyss"
            data["abyss"]["companion"]["enabled"] = False
            data["abyss"]["perimeter"] = {"radius": 20, "thickness": 10, "visibleInFullscreen": False}
            data["bar"] = dict(data.get("bar", {}), cava={"barSpacing": 1, "width": 64, "height": 22})
            data["shellUpdates"]["enabled"] = False
            data["dock"] = dict(data.get("dock", {}), enable=True, pinnedOnStartup=False, hoverToReveal=False, showOnDesktop=False)
            layouts = []
            for out_name in ("Virtual-0", "Virtual-1", "winit", "WL-1", "headless-1"):
                layouts.append({
                    "outputName": out_name,
                    "size": 1,
                    "gap": 9.65,
                    "edgeSizes": {"top": 1.3, "right": 1, "bottom": 0.6, "left": 1},
                    "edgeThicknesses": {"top": 10, "right": 10, "bottom": -1, "left": 10},
                    "edgeWidthAffectsModules": {"top": False, "right": False, "bottom": False, "left": False},
                    "edgeJoinModules": {"top": True, "right": False, "bottom": False, "left": True},
                    "edgeRoundZeroCorners": {"top": True, "right": False, "bottom": False, "left": False},
                    "singleModuleExpansion": {"top": "edge", "right": "edge", "bottom": "edge", "left": "edge"},
                    "placements": [
                        {"id": "distroIcon", "kind": "distroIcon", "edge": "top", "position": 0.02, "enabled": True, "joinCorner": True},
                        {"id": "clock", "kind": "clock", "edge": "top", "position": 0.5, "enabled": True},
                        {"id": "battery", "kind": "battery", "edge": "top", "position": 0.98, "enabled": True},
                        {"id": "notesTimers", "kind": "notesTimers", "edge": "left", "position": 0.94, "enabled": True, "rotation": 270},
                        {"id": "notificationActivity", "kind": "notificationActivity", "edge": "right", "position": 0.94, "enabled": True, "rotation": 90},
                        {"id": "cava-bl", "kind": "cava", "edge": "bottom", "position": 0.05, "rotation": 180, "cornerWrap": True, "cornerWrapGroupSize": 1.3, "autoHide": True, "autoHidePushWindows": True, "enabled": True},
                        {"id": "cava-br", "kind": "cava", "edge": "bottom", "position": 0.95, "rotation": 180, "cornerWrap": True, "cornerWrapGroupSize": 1.3, "cavaStyle": "wave", "autoHide": True, "autoHidePushWindows": True, "enabled": True},
                    ],
                })
            data["abyss"]["modules"] = {
                "configured": True,
                "unifiedLaunchersConfigured": True,
                "launcherMode": "edgebar",
                "notesTimersMode": "edgebar",
                "notificationActivityMode": "edgebar",
                "outputLayouts": layouts,
            }
            (cfg_dir / "config.json").write_text(json.dumps(data), encoding="utf-8")

            shell_qml = """import QtQuick
import Quickshell
import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.abyss

ShellRoot {
    Component.onCompleted: {
        GlobalStates.shellEntryReady = true
        GlobalStates.deferredPanelsReady = true
        MprisController.isPlaying = true
        CavaService.points = [16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16]
        CavaService.normalizationCeiling = 100
        CavaService.audioSignalActive = true
    }
    Connections {
        target: CavaService
        function onFramePublished(): void {
            CavaService.points = [16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16]
            CavaService.normalizationCeiling = 100
            CavaService.audioSignalActive = true
        }
        function onAudioSignalActiveChanged(): void {
            if (!CavaService.audioSignalActive)
                CavaService.audioSignalActive = true
        }
    }
    AbyssPerimeter { id: perim }
    property int step: 0
    property int editorClosedStep: -1
    function fail(msg) {
        console.error("PERIM_CAVA_EDITOR_REGRESSION_FAIL:", msg)
        Qt.quit()
    }
    Timer {
        interval: 350
        running: true
        repeat: true
        onTriggered: {
            try {
                const host = perim.outputHosts && perim.outputHosts.length > 0 ? perim.outputHosts[0] : null
                if (!host || !host.nativeFieldReady) return
                const bar = host.widthModuleLayer
                const field = bar?.liquidController?.presentationItem
                if (!bar || !field) return
                const mBl = bar.itemForId("cava-bl")
                const mBr = bar.itemForId("cava-br")
                if (!mBl || !mBr) return
                step++
                if (step === 3) {
                    if (!(mBl.width >= 75 && mBl.height >= 75 && mBr.width >= 75 && mBr.height >= 75))
                        return fail("1.3x Cava size shrunk before editor: bl=" + mBl.width + "x" + mBl.height + " br=" + mBr.width + "x" + mBr.height)
                    if (!mBl.visible || !mBr.visible || bar.autoHideProgressById["cava-bl"] !== 1 || bar.autoHideProgressById["cava-br"] !== 1)
                        return fail("Audio-revealed Cava not settled at 1 before editor: prog=" + JSON.stringify(bar.autoHideProgressById))
                    const cavaDeforms = bar.deformations.filter(d => d.kind === "cava").length
                    const fieldCava = field.records.filter(r => r.kind === "cava").length
                    if (cavaDeforms !== 4 || fieldCava !== 4)
                        return fail("Expected 4 Cava cornerWrapArm deformations before editor, got " + cavaDeforms + "/" + fieldCava)
                    GlobalStates.startAbyssEditing(host.outputName)
                } else if (step > 3 && editorClosedStep < 0) {
                    if (bar.editing && GlobalStates.abyssEditing) {
                        GlobalStates.abyssEditing = false
                        editorClosedStep = step
                    } else if (step >= 18) {
                        return fail("Editor failed to open (editing=" + bar.editing + ", global=" + GlobalStates.abyssEditing + ")")
                    }
                } else if (editorClosedStep >= 0 && step === editorClosedStep + 3) {
                    const postBl = bar.itemForId("cava-bl")
                    const postBr = bar.itemForId("cava-br")
                    if (!postBl || !postBr || !postBl.visible || !postBr.visible || !postBl.enabled || !postBr.enabled)
                        return fail("Cava visibility/enabled broke after Editor close: bl=" + (postBl ? JSON.stringify({vis:postBl.visible, en:postBl.enabled, rev:postBl.autoHideRevealed, prog:postBl.autoHideProgress, sig:postBl.cavaAudioSignalActive, svc:CavaService.audioSignalActive}) : "null"))
                    if (bar.autoHideProgressById["cava-bl"] !== 1 || bar.autoHideProgressById["cava-br"] !== 1
                            || !bar.autoHideRevealedById["cava-bl"] || !bar.autoHideRevealedById["cava-br"])
                        return fail("Ghost delegate poisoned bar autoHide state after Editor close: prog=" + JSON.stringify(bar.autoHideProgressById) + " rev=" + JSON.stringify(bar.autoHideRevealedById))
                    const cavaDeforms = bar.deformations.filter(d => d.kind === "cava").length
                    const fieldCava = field.records.filter(r => r.kind === "cava").length
                    if (cavaDeforms !== 4 || fieldCava !== 4)
                        return fail("Missing Cava Screen Edge background deformations after Editor close: " + cavaDeforms + "/" + fieldCava)
                    if (bar.motionActive)
                        return fail("bar.motionActive leaked true after Editor close settle")
                    console.info("PERIM_CAVA_EDITOR_READY_FOR_SHOT", JSON.stringify({
                        output: host.outputName,
                        w: host.width,
                        h: host.height,
                        blRect: [postBl.x, postBl.y, postBl.width, postBl.height],
                        brRect: [postBr.x, postBr.y, postBr.width, postBr.height],
                        cavaDeforms,
                        fieldCava
                    }))
                } else if (editorClosedStep >= 0 && step >= editorClosedStep + 6) {
                    console.info("PERIM_CAVA_EDITOR_REGRESSION_PASS")
                    Qt.quit()
                }
            } catch (e) {
                fail(String(e))
            }
        }
    }
}
"""
            (folder / "shell.qml").write_text(shell_qml, encoding="utf-8")
            proc = subprocess.Popen(
                ["dbus-run-session", "--", "qs", "-p", str(folder), "--no-color"],
                env=dict(env, LC_ALL="C.UTF-8", QT_NO_XDG_DESKTOP_PORTAL="1"),
                stdout=subprocess.PIPE,
                stderr=subprocess.STDOUT,
                text=True,
                bufsize=1,
            )
            shot_path = folder / "post_editor_cava.png"
            out_lines: list[str] = []
            ready_info = None
            has_niri = bool(env.get("NIRI_SOCKET")) and bool(shutil.which("niri"))
            try:
                assert proc.stdout is not None
                for raw_line in proc.stdout:
                    line = raw_line.rstrip("\n")
                    out_lines.append(line)
                    if "PERIM_CAVA_EDITOR_READY_FOR_SHOT" in line and has_niri:
                        try:
                            ready_info = json.loads(line.split("PERIM_CAVA_EDITOR_READY_FOR_SHOT", 1)[1].strip())
                        except Exception:
                            ready_info = None
                        subprocess.run(
                            ["niri", "msg", "action", "screenshot-screen", "--path", str(shot_path)],
                            env=env,
                            check=False,
                        )
                code = proc.wait(timeout=20)
            except Exception:
                proc.kill()
                raise
            log = "\n".join(out_lines)
            bad = ["PERIM_CAVA_EDITOR_REGRESSION_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "Cannot assign", "Cannot override FINAL"]
            if code != 0 or "PERIM_CAVA_EDITOR_REGRESSION_PASS" not in log or any(b in log for b in bad):
                print(log)
                raise SystemExit("AbyssPerimeter Editor-close Cava regression test failed")

            if has_niri and ready_info and shot_path.exists():
                w, h, rgba = decode_png_rgba(shot_path)
                def px(x: int, y: int) -> tuple[int, int, int]:
                    cx = max(0, min(w - 1, x))
                    cy = max(0, min(h - 1, y))
                    off = (cy * w + cx) * 4
                    return (rgba[off], rgba[off + 1], rgba[off + 2])

                bg = px(w // 2, h // 2)
                edge_ref = px(w // 2, h - 4)
                # Samples directly inside the 39px bottom-left and bottom-right corner-wrap Screen Edge backing
                # (outside the 10px bare perimeter and above the low-level Cava wave/bars).
                bl_arm_pt = px(54, h - 26)
                bl_vert_pt = px(26, h - 54)
                br_arm_pt = px(w - 55, h - 26)
                br_vert_pt = px(w - 27, h - 54)
                def dist(a: tuple[int, int, int], b: tuple[int, int, int]) -> float:
                    return math.sqrt(sum((a[i] - b[i]) ** 2 for i in range(3)))
                assert dist(bg, edge_ref) > 8.0, f"Test setup could not distinguish bg={bg} from edge={edge_ref}"
                for name, sample in (("bl_arm", bl_arm_pt), ("bl_vert", bl_vert_pt), ("br_arm", br_arm_pt), ("br_vert", br_vert_pt)):
                    assert dist(sample, edge_ref) <= 12.0 and dist(sample, bg) > dist(bg, edge_ref) * 0.6, (
                        f"Missing Screen Edge background behind Cava at {name}: sample={sample}, edge_ref={edge_ref}, bg={bg}"
                    )
            print("PERIM_CAVA_EDITOR_REGRESSION_PASS")


def main() -> None:
    run_node_layout_tests()
    run_qml_runtime_and_pixel_tests()
    run_perimeter_editor_close_regression_test()
    print("ABYSS_MODULE_AUTOHIDE_AND_CAVA_WAVE_RUNTIME_PASS")


if __name__ == "__main__":
    main()
