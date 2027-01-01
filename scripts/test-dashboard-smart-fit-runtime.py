#!/usr/bin/env python3
"""100% silent zero-focus unit + real Quickshell runtime verification for Dashboard Smart Fit.

Verifies:
1. Content-aware 2D layout packing (DashboardSmartFit.js + DashboardLayout.js) across
   subsets, resolutions, collision gaps, font scales, welcome subtitle, and edge cases.
2. Real offscreen Quickshell mounting of DashboardCanvas + live Dash*.qml widgets at
   1320x730, 1600x900, 1080x640, and 800x520:
   - Zero overlap, strict bounds, shared top edge, and exact WorkingLayout.project stability.
   - Zero unintended fittingScale < 1 shrinkage on comfortable canvases (fixes Welcome strip).
   - Unclipped content heights for DashSystem (Fan control) and DashMedia (Player + EQ presets).
   - Compact non-bloated footprints for narrow/short cards (Clock, Welcome, GitHub).
   - Fast QV4 execution, idempotency, and Undo/Cancel/Done transactional integrity.
"""
from __future__ import annotations

import argparse
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT / "scripts") not in sys.path:
    sys.path.insert(0, str(ROOT / "scripts"))

from native_test_session import private_wayland, run_qs


NODE_TEST = r"""
const fs = require("fs");
const path = require("path");
const assert = require("assert");

const root = process.argv[1];
const smartFitCode = fs.readFileSync(path.join(root, "modules/dashboard/DashboardSmartFit.js"), "utf8").replace(/^\.pragma\s+library\s*$/m, "");
const layoutCode = fs.readFileSync(path.join(root, "modules/dashboard/DashboardLayout.js"), "utf8").replace(/^\.pragma\s+library\s*$/m, "");
const SmartFit = new Function(smartFitCode + "\nreturn { computeLayout };")();
const WorkingLayout = new Function(layoutCode + "\nreturn { project, overlaps };")();

const ALL = [
    "welcome", "clock", "system", "github", "notifications",
    "todo", "media", "weather", "calendar", "notes"
];
const COMFORT = {
    welcome: { width: 190, height: 142 },
    media: { width: 220, height: 185 },
    calendar: { width: 215, height: 155 },
    weather: { width: 170, height: 135 },
    todo: { width: 200, height: 130 },
    notifications: { width: 190, height: 110 },
    notes: { width: 185, height: 120 },
    system: { width: 190, height: 135 },
    clock: { width: 150, height: 75 },
    github: { width: 150, height: 75 }
};

function verify(label, ids, cw, ch, gap, opts) {
    const entries = SmartFit.computeLayout(ids, cw, ch, gap, opts);
    if (ids.length === 0) {
        assert.deepStrictEqual(entries, [], label + ": empty input");
        return null;
    }
    if (!entries) return null;
    assert.strictEqual(entries.length, new Set(ids).size, label + ": entry count");
    const rects = entries.map(e => ({
        id: e.id, x: e.x * cw, y: e.y * ch, w: e.w * cw, h: e.h * ch
    }));
    for (const r of rects) {
        assert(Number.isFinite(r.x) && Number.isFinite(r.y) && Number.isFinite(r.w) && Number.isFinite(r.h), label + ": finite");
        assert(r.x >= -0.01 && r.y >= -0.01, `${label}: negative origin ${r.id}`);
        assert(r.x + r.w <= cw + 0.05 && r.y + r.h <= ch + 0.05, `${label}: OOB ${r.id}`);
        assert(r.w >= Math.min(cw, 36) - 0.05 && r.h >= Math.min(ch, 32) - 0.05, `${label}: below floor ${r.id}`);
    }
    for (let i = 0; i < rects.length; i++) {
        for (let j = i + 1; j < rects.length; j++) {
            const a = rects[i], b = rects[j];
            assert(!WorkingLayout.overlaps(
                { x: a.x, y: a.y, width: a.w, height: a.h },
                { x: b.x, y: b.y, width: b.w, height: b.h },
                gap
            ), `${label}: overlap ${a.id} & ${b.id}`);
        }
    }
    const mins = {};
    for (const id of ids) mins[id] = { width: Math.min(cw, 36), height: Math.min(ch, 32) };
    const proj = WorkingLayout.project(entries, cw, ch, mins, gap, { width: cw, height: ch });
    assert.strictEqual(proj.overflow.length, 0, label + ": WorkingLayout.project overflow");
    for (const r of rects) {
        const pr = proj.rects[r.id];
        assert(pr, label + ": missing projected rect " + r.id);
        assert(Math.abs(pr.x - r.x) < 0.1 && Math.abs(pr.y - r.y) < 0.1
            && Math.abs(pr.width - r.w) < 0.1 && Math.abs(pr.height - r.h) < 0.1,
            `${label}: projection drifted ${r.id}`);
    }
    return Object.fromEntries(rects.map(r => [r.id, r]));
}

// Edge cases: empty, tiny, NaN, duplicates, unknown widget, input-order determinism
verify("empty", [], 1320, 730, 8, { comfortSizes: COMFORT });
assert.strictEqual(SmartFit.computeLayout(ALL, 0, 0, 8, {}), null);
assert.strictEqual(SmartFit.computeLayout(ALL, 30, 30, 8, {}), null);
assert.strictEqual(SmartFit.computeLayout(ALL, NaN, 730, 8, {}), null);

const owner10 = ALL.slice();
assert.deepStrictEqual(
    SmartFit.computeLayout(owner10, 1320, 730, 8, { comfortSizes: COMFORT }),
    SmartFit.computeLayout(owner10.concat(["agenda"]).reverse(), 1320, 730, 8, { comfortSizes: COMFORT }),
    "SmartFit must be deterministic regardless of input order and strip retired agenda"
);
verify("duplicates", ["clock", "clock", "media", "welcome"], 1320, 730, 8, { comfortSizes: COMFORT });
verify("unknown", ["clock", "media", "custom_future_card"], 1320, 730, 8, { comfortSizes: COMFORT });

// Ground-truth invariants for 9- and 10-module dashboards at 1320x730
const REALISTIC_OPTS = {
    comfortSizes: COMFORT,
    welcomeGreetingWidth: 252,
    githubSubtitleWidth: 240
};
for (const [name, set] of [
    ["owner10", owner10],
    ["default9", ALL.filter(id => id !== "notes")]
]) {
    for (const gap of [8, 11, 16]) {
        const m = verify(`${name}@1320x730/g${gap}`, set, 1320, 730, gap, REALISTIC_OPTS);
        assert(m, `${name} must compute layout`);
        assert(m.welcome.h >= 148, `${name}/g${gap}: welcome below unclipped height (${m.welcome.h})`);
        assert(m.welcome.w >= 280 && m.welcome.w <= 330, `${name}/g${gap}: welcome width out of unclipped compact range (${m.welcome.w})`);
        assert(m.system.h >= 244, `${name}/g${gap}: system clips fan control (${m.system.h})`);
        assert(m.system.w >= 338, `${name}/g${gap}: system too narrow and truncates RAM at 100% load (${m.system.w})`);
        assert(m.notifications.w >= 286, `${name}/g${gap}: notifications too narrow and overflows pill (${m.notifications.w})`);
        assert(m.media.h >= 364, `${name}/g${gap}: media clips EQ presets with status banner (${m.media.h})`);
        assert(m.clock.h >= 108 && m.clock.h <= 145, `${name}/g${gap}: clock height out of compact range (${m.clock.h})`);
        assert(m.clock.w <= 310, `${name}/g${gap}: clock stretched too wide (${m.clock.w})`);
        assert(m.github.w <= 345, `${name}/g${gap}: github stretched too wide (${m.github.w})`);
        for (const id of set) {
            assert(m[id].w >= COMFORT[id].width - 0.1, `${name}: ${id} below comfort width`);
            assert(m[id].h >= COMFORT[id].height - 0.1, `${name}: ${id} below comfort height`);
        }
    }
}

// EqualizerPanel transport-status banner (+30px) protection
const eqErr = verify("owner10_eq_err", owner10, 1320, 730, 8, Object.assign({}, REALISTIC_OPTS, { mediaEqExtraHeight: 30 }));
assert(eqErr.media.h >= 364, `media with EQ status banner clipped (${eqErr.media.h})`);

// Multi-line Welcome subtitle at fontSizeScale=1.25 must reserve wrapped height
const sub125 = verify("owner10_fs125_sub", owner10, 1320, 730, 8, {
    comfortSizes: COMFORT,
    fontSizeScale: 1.25,
    mediaControlsHeight: 188,
    welcomeGreetingWidth: 321,
    welcomeSubtitleWidth: 420,
    githubSubtitleWidth: 300
});
assert(sub125.welcome.h >= 208, `welcome 2-line subtitle at fs=1.25 clipped (${sub125.welcome.h})`);

// 3-widget (clock+welcome+calendar) stacks compact pair beside calendar (not 1-col totem or ragged 3-col strip)
const tri = verify("3_clk_wel_cal", ["clock", "welcome", "calendar"], 1320, 730, 8, REALISTIC_OPTS);
assert(Math.abs(tri.clock.x - tri.welcome.x) < 1 && Math.abs(tri.calendar.x - tri.clock.x) > 200,
    `3_clk_wel_cal should stack clock+welcome beside calendar`);

// 7-widget subset must stay balanced without a vertical chasm
const seven = verify("7_sub", ["clock", "welcome", "system", "calendar", "todo", "notes", "weather"], 1320, 730, 8, REALISTIC_OPTS);
const sevenColMaxY = {};
for (const r of Object.values(seven)) {
    const colKey = Math.round(r.x / 40);
    sevenColMaxY[colKey] = Math.max(sevenColMaxY[colKey] || 0, r.y + r.h);
}
const sevenYs = Object.values(sevenColMaxY);
assert(Math.max(...sevenYs) - Math.min(...sevenYs) <= 120,
    `7_sub vertical imbalance too high: ${Math.max(...sevenYs) - Math.min(...sevenYs)}`);

// Ultrawide short canvas (2400x650) expands to 5 columns without crushing vertical heights
const ultra = verify("ultra_2400x650", owner10, 2400, 650, 8, REALISTIC_OPTS);
const ultraCols = new Set(Object.values(ultra).map(r => Math.round(r.x / 50)));
assert(ultraCols.size >= 5, `2400x650 ultrawide should use >=5 columns, got ${ultraCols.size}`);
assert(ultra.system.h >= 244 && ultra.media.h >= 355 && ultra.weather.h >= 300,
    `2400x650 ultrawide crushed card height`);

// Singletons, pairs, all 11 10-module subsets, and resolution/font/subtitle sweep
let checks = 0;
for (const id of ALL) {
    const m = verify(`single_${id}`, [id], 1320, 730, 8, { comfortSizes: COMFORT });
    if (id === "clock") assert(m.clock.w <= 275 && m.clock.h <= 135, "single clock bloated");
    if (id === "welcome") assert(m.welcome.w <= 310 && m.welcome.h <= 180, "single welcome bloated");
    checks++;
}
for (let i = 0; i < ALL.length; i++) {
    for (let j = i + 1; j < ALL.length; j++) {
        verify(`pair_${ALL[i]}_${ALL[j]}`, [ALL[i], ALL[j]], 1320, 730, 8, { comfortSizes: COMFORT });
        checks++;
    }
}
for (const hidden of ALL) {
    const m = verify(`10_no_${hidden}`, ALL.filter(x => x !== hidden), 1320, 730, 8, REALISTIC_OPTS);
    if (m.system) assert(m.system.h >= 244, `10_no_${hidden}: system clipped`);
    if (m.media) assert(m.media.h >= 342, `10_no_${hidden}: media clipped`);
    if (m.welcome) assert(m.welcome.h >= 148, `10_no_${hidden}: welcome clipped`);
    if (m.clock) assert(m.clock.w <= 315 && m.clock.h <= 145, `10_no_${hidden}: clock bloated`);
    checks++;
}
for (const [cw, ch] of [[420,900],[500,200],[640,400],[800,520],[900,220],[1080,640],[1200,680],[1320,260],[1320,730],[1600,900],[1920,1000],[2400,650],[700,900]]) {
    for (const fs of [0.85, 1.0, 1.25]) {
        for (const sub of [false, true]) {
            verify(`all11_${cw}x${ch}_fs${fs}_sub${sub}`, ALL, cw, ch, 8, {
                fontSizeScale: fs,
                mediaControlsHeight: Math.round(150 * fs),
                hasWelcomeSubtitle: sub,
                comfortSizes: COMFORT
            });
            checks++;
        }
    }
}
// Verify 1600x900 aligns cleanly without ragged bottom holes or lone-pillar notes overstretch
const wide10 = verify("wide10_1600x900", owner10, 1600, 900, 8, REALISTIC_OPTS);
assert(wide10.welcome.w >= 280, `wide10_1600x900 welcome truncated (${wide10.welcome.w})`);
assert(wide10.notes.h <= 660, `wide10_1600x900 over-stretched notes into a lone pillar (${wide10.notes.h})`);
const wide10ColBots = {};
for (const r of Object.values(wide10)) {
    const colKey = Math.round(r.x / 50);
    wide10ColBots[colKey] = Math.max(wide10ColBots[colKey] || 0, r.y + r.h);
}
const wide10BotVals = Object.values(wide10ColBots);
assert(Math.max(...wide10BotVals) - Math.min(...wide10BotVals) <= 60,
    `wide10_1600x900 ragged bottom alignment: ${JSON.stringify(wide10BotVals)}`);

// Verify 1800x1050 uses wide horizontal space cleanly (>=4 cols, >=82% width) without bloating media past maxW
const wide11_1800 = verify("wide11_1800x1050", ALL, 1800, 1050, 8, REALISTIC_OPTS);
const cols1800 = new Set(Object.values(wide11_1800).map(r => Math.round(r.x / 50)));
const span1800 = Math.max(...Object.values(wide11_1800).map(r => r.x + r.w)) - Math.min(...Object.values(wide11_1800).map(r => r.x));
assert(cols1800.size >= 4 && span1800 >= 1800 * 0.82,
    `wide11_1800x1050 wasted wide canvas: cols=${cols1800.size} span=${Math.round(span1800)}/1800`);
assert(wide11_1800.media.w <= 445, `wide11_1800x1050 bloated media width (${wide11_1800.media.w})`);

// Verify small subsets (3-4 cards) never bloat media/notes past maxW just to touch right edge
const trio3 = verify("trio_clk_med_notes", ["clock", "media", "notes"], 1320, 730, 8, REALISTIC_OPTS);
assert(trio3.media.w <= 440 && trio3.notes.w <= 485,
    `trio bloated beyond maxW: media=${trio3.media.w} notes=${trio3.notes.w}`);

// Verify 12-hour+seconds clock auto-widens while 24h clock stays compact
const clk12 = verify("single_clock_12h", ["clock"], 1320, 730, 8, { comfortSizes: COMFORT, clockTimeWidth: 258, clockDateWidth: 120 });
assert(clk12.clock.w >= 286, `12h+seconds clock too narrow and clips digits (${clk12.clock.w})`);

// Verify wide-canvas 10-widget balance on 1920x1000 (5 crisp columns, no truncated Welcome, full span)
const wide10_1920 = verify("wide10_1920x1000", ALL, 1920, 1000, 8, REALISTIC_OPTS);
assert(wide10_1920.welcome.w >= 280, `wide10_1920x1000 welcome truncated (${wide10_1920.welcome.w})`);
const wide1920Cols = new Set(Object.values(wide10_1920).map(r => Math.round(r.x / 50)));
const wide1920Span = Math.max(...Object.values(wide10_1920).map(r => r.x + r.w)) - Math.min(...Object.values(wide10_1920).map(r => r.x));
assert(wide1920Cols.size >= 4 && wide1920Span >= 1920 * 0.85,
    `wide10_1920x1000 wasted wide canvas: cols=${wide1920Cols.size} span=${Math.round(wide1920Span)}/1920`);

console.log("SMART_FIT_NODE_PASS " + checks);
"""


QML_TEST = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.dashboard

Window {
    id: win
    visible: true
    width: 1320
    height: 730
    color: "#151210"
    Component.onCompleted: Quickshell.watchFiles = false

    DashboardCanvas {
        id: canvas
        anchors.fill: parent
        presentationActive: true
        warmContent: true
    }

    TestCase {
        id: tc
        when: false
        optional: true
        name: "DashboardSmartFitRuntime"
        property int checks: 0

        function check(cond, msg) {
            if (!cond) throw new Error(msg)
            checks++
        }

        function findCardWraps() {
            const result = ({})
            function walk(item) {
                if (!item) return
                if (item.hasOwnProperty("modelData") && item.hasOwnProperty("moduleItem")
                        && typeof item.modelData === "string") {
                    result[item.modelData] = item
                    return
                }
                const kids = item.children || []
                for (let i = 0; i < kids.length; ++i) walk(kids[i])
            }
            walk(canvas)
            return result
        }

        function findLoader(cardWrap) {
            function walk(item) {
                if (!item) return null
                if (item.hasOwnProperty("fittingScale")) return item
                const kids = item.children || []
                for (let i = 0; i < kids.length; ++i) {
                    const hit = walk(kids[i])
                    if (hit) return hit
                }
                return null
            }
            return walk(cardWrap)
        }

        function findByObjectName(rootItem, targetName) {
            if (!rootItem) return null
            if (String(rootItem.objectName || "") === targetName) return rootItem
            const kids = rootItem.children || []
            for (let i = 0; i < kids.length; ++i) {
                const hit = findByObjectName(kids[i], targetName)
                if (hit) return hit
            }
            return null
        }

        function findTruncatedTexts(rootItem) {
            const hits = []
            // External dynamic media track metadata is explicitly designed to elide on long song/artist names.
            const intentionallyElided = {
                "mediaPlayerTrackTitle": true,
                "mediaPlayerTrackArtist": true
            }
            function walk(item) {
                if (!item || !item.visible) return
                if (item.hasOwnProperty("truncated") && item.truncated === true && item.text) {
                    const objName = String(item.objectName || "")
                    if (!intentionallyElided[objName])
                        hits.push(String(item.text))
                }
                const kids = item.children || []
                for (let i = 0; i < kids.length; ++i) walk(kids[i])
            }
            walk(rootItem)
            return hits
        }

        function clockTimeRowWidth(clockCard) {
            let maxW = 0
            function walk(item) {
                if (!item || !item.visible) return
                if (item.hasOwnProperty("spacing") && !item.hasOwnProperty("columns")
                        && item.children && item.children.length >= 4) {
                    if (item.implicitWidth > maxW) maxW = item.implicitWidth
                }
                const kids = item.children || []
                for (let i = 0; i < kids.length; ++i) walk(kids[i])
            }
            walk(clockCard)
            return Math.ceil(maxW)
        }

        function countWeatherOrbitOverlaps(weatherCard) {
            const nodes = []
            let centerCol = null
            function walk(item) {
                if (!item || !item.visible) return
                if (item.objectName === "abyssWeatherNode") {
                    const p = item.mapToItem(weatherCard, 0, 0)
                    nodes.push({ x: p.x, y: p.y, w: item.width, h: item.height })
                }
                if (item.hasOwnProperty("radiusX") && item.hasOwnProperty("radiusY")) {
                    const kids = item.children || []
                    for (let i = 0; i < kids.length; ++i) {
                        const k = kids[i]
                        if (k.visible && k.width > 40 && k.height > 30
                                && k.objectName !== "abyssWeatherNode" && k.hasOwnProperty("spacing")) {
                            const p = k.mapToItem(weatherCard, 0, 0)
                            centerCol = { x: p.x, y: p.y, w: k.width, h: k.height }
                        }
                    }
                }
                const kids = item.children || []
                for (let i = 0; i < kids.length; ++i) walk(kids[i])
            }
            walk(weatherCard)
            if (!centerCol) return 0
            let overlaps = 0
            for (let i = 0; i < nodes.length; ++i) {
                const n = nodes[i]
                const ox = Math.min(n.x + n.w, centerCol.x + centerCol.w) - Math.max(n.x, centerCol.x)
                const oy = Math.min(n.y + n.h, centerCol.y + centerCol.h) - Math.max(n.y, centerCol.y)
                if (ox > 1 && oy > 1) overlaps++
            }
            return overlaps
        }

        function verifyVisibleGeometry(label, expectedCount, strictContent) {
            const vis = Array.from(canvas.visibleIds)
            check(vis.length === expectedCount, label + ": expected " + expectedCount + " visible, got " + vis.length)
            const wraps = findCardWraps()
            tryVerify(() => {
                for (let i = 0; i < vis.length; ++i) {
                    const w = wraps[String(vis[i])]
                    if (!w || !w.px) return false
                    if (Math.abs(w.x - w.px.x) > 0.5 || Math.abs(w.y - w.px.y) > 0.5
                            || Math.abs(w.width - w.px.width) > 0.5 || Math.abs(w.height - w.px.height) > 0.5)
                        return false
                }
                return true
            }, 1500)
            const rects = []
            let minY = Infinity
            for (let i = 0; i < vis.length; ++i) {
                const id = String(vis[i])
                const w = wraps[id]
                check(!!w && w.visible, label + ": missing visible cardWrap for " + id)
                check(w.x >= -0.5 && w.y >= -0.5, label + ": negative coords for " + id)
                check(w.x + w.width <= canvas.width + 1.0 && w.y + w.height <= canvas.height + 1.0,
                    label + ": OOB for " + id + " rect=" + w.x + "," + w.y + " " + w.width + "x" + w.height)
                if (w.y < minY) minY = w.y
                rects.push({ id: id, x: w.x, y: w.y, w: w.width, h: w.height, wrap: w })
            }
            // Pairwise non-overlap with collisionGap
            const gap = canvas.collisionGap
            for (let a = 0; a < rects.length; ++a) {
                for (let b = a + 1; b < rects.length; ++b) {
                    const ra = rects[a], rb = rects[b]
                    const ov = ra.x < rb.x + rb.w + gap - 0.5 && rb.x < ra.x + ra.w + gap - 0.5
                        && ra.y < rb.y + rb.h + gap - 0.5 && rb.y < ra.y + ra.h + gap - 0.5
                    check(!ov, label + ": overlap between " + ra.id + " and " + rb.id)
                }
            }
            // Top alignment: every column's topmost card shares minY
            const byId = ({})
            for (let i = 0; i < rects.length; ++i) byId[rects[i].id] = rects[i]
            if (strictContent) {
                for (let i = 0; i < rects.length; ++i) {
                    const r = rects[i]
                    const loader = findLoader(r.wrap)
                    check(!!loader, label + ": missing moduleContent Loader for " + r.id)
                    check(loader.fittingScale >= 0.999,
                        label + ": unintended fittingScale=" + loader.fittingScale + " for " + r.id
                        + " (" + Math.round(r.w) + "x" + Math.round(r.h) + ")")
                }
                if (byId.welcome) {
                    check(byId.welcome.h >= 148 && byId.welcome.w <= 330,
                        label + ": welcome bad size " + Math.round(byId.welcome.w) + "x" + Math.round(byId.welcome.h))
                    const item = byId.welcome.wrap.moduleItem
                    if (item && item.implicitHeight > 0)
                        check(byId.welcome.h >= item.implicitHeight - 1,
                            label + ": welcome clipped (" + byId.welcome.h + " < " + item.implicitHeight + ")")
                }
                if (byId.clock) {
                    // Check if clock shares a horizontal sub-row with a taller paired sibling (e.g. welcome on >=1600px)
                    let pairedWithOther = false
                    for (let i = 0; i < rects.length; ++i) {
                        const o = rects[i]
                        if (o.id !== "clock" && Math.abs(o.y - byId.clock.y) < 1
                                && Math.abs(o.h - byId.clock.h) < 1 && o.h > 140
                                && (Math.abs((byId.clock.x + byId.clock.w + gap) - o.x) < 2
                                    || Math.abs((o.x + o.w + gap) - byId.clock.x) < 2)) {
                            pairedWithOther = true
                            break
                        }
                    }
                    const maxClockH = pairedWithOther ? 164 : 145
                    check(byId.clock.w <= 310 && byId.clock.h >= 108 && byId.clock.h <= maxClockH,
                        label + ": clock bad size " + Math.round(byId.clock.w) + "x" + Math.round(byId.clock.h))
                    const item = byId.clock.wrap.moduleItem
                    if (item && item.implicitHeight > 0)
                        check(byId.clock.h >= item.implicitHeight - 1,
                            label + ": clock clipped (" + byId.clock.h + " < " + item.implicitHeight + ")")
                    if (item) {
                        const rowW = clockTimeRowWidth(item)
                        check(rowW + 24 <= byId.clock.w + 1,
                            label + ": clock digits clipped horizontally (" + (rowW + 24) + " > " + byId.clock.w + ")")
                    }
                }
                if (byId.system) {
                    check(byId.system.h >= 244 && byId.system.h <= 285,
                        label + ": system bad height " + Math.round(byId.system.h))
                    const item = byId.system.wrap.moduleItem
                    if (item && item.implicitHeight > 0)
                        check(byId.system.h >= item.implicitHeight - 1,
                            label + ": system clipped fan control (" + byId.system.h + " < " + item.implicitHeight + ")")
                }
                if (byId.media) {
                    check(byId.media.h >= 364 && byId.media.h <= 405,
                        label + ": media bad height " + Math.round(byId.media.h))
                }
                if (byId.weather && byId.weather.wrap.moduleItem) {
                    const ov = countWeatherOrbitOverlaps(byId.weather.wrap.moduleItem)
                    check(ov === 0, label + ": weather orbital nodes overlapped center column (" + ov + ")")
                }
                for (let i = 0; i < rects.length; ++i) {
                    const item = rects[i].wrap.moduleItem
                    if (!item) continue
                    const trunc = findTruncatedTexts(item)
                    check(trunc.length === 0,
                        label + ": truncated text in " + rects[i].id + ": " + JSON.stringify(trunc))
                }
            }
            return byId
        }

        function run() {
            try {
                console.info("SMART_FIT_RUN_START", "win=", win.width, win.height, "canvas=", canvas.width, canvas.height, "cfg=", Config.ready)
                tryVerify(() => Config.ready, 3000)
                tryVerify(() => canvas.width === 1320 && canvas.height === 730, 2000)
                // Hermetic check: live host MPD/MPRIS must never leak into the isolated test session
                check(MprisController.activePlayer === null,
                    "Hermetic test leaked host MPRIS player: " + String(MprisController.activePlayer?.trackTitle ?? ""))

                // Seed realistic populated Weather + GitHub + 100%-load System data so orbital ring,
                // heatmap, and 3-digit MetricTile widths ("100%") are strictly exercised.
                ResourceUsage.cpuUsage = 1.0
                ResourceUsage.memoryUsedPercentage = 1.0
                ResourceUsage.gpuUsage = 1.0
                ResourceUsage.cpuTemp = 88
                ResourceUsage.gpuTemp = 82
                ResourceUsage.diskUsedPercentage = 0.99
                Weather.data = {
                    temp: "25°C",
                    wCode: 2,
                    description: "Partly cloudy with scattered showers",
                    hourly: [
                        { label: "00:00", temp: "25°", code: 2, isNight: true },
                        { label: "03:00", temp: "24°", code: 3, isNight: true },
                        { label: "06:00", temp: "25°", code: 1, isNight: false },
                        { label: "09:00", temp: "29°", code: 61, isNight: false },
                        { label: "12:00", temp: "30°", code: 63, isNight: false },
                        { label: "15:00", temp: "30°", code: 80, isNight: false },
                        { label: "18:00", temp: "27°", code: 61, isNight: true },
                        { label: "21:00", temp: "25°", code: 2, isNight: true }
                    ]
                }
                const weeks = []
                for (let wk = 0; wk < 26; ++wk) {
                    const days = []
                    for (let d = 0; d < 7; ++d) days.push((wk * 3 + d) % 5)
                    weeks.push(days)
                }
                GlobalStates.githubContributionCache = {
                    "octocat": { total: 8135, weeks: weeks, fetchedAt: Date.now() }
                }

                canvas.beginEditMode()
                // 1. Configure Owner's exact 10-module layout (agenda removed)
                const allIds = Array.from(canvas._allIds)
                check(allIds.length === 10 && allIds.indexOf("agenda") === -1,
                    "DashboardCanvas._allIds must have 10 widgets without retired agenda, got " + JSON.stringify(allIds))
                wait(40)
                const t0 = Date.now()
                canvas.fitAllWidgets()
                const dt10 = Date.now() - t0
                console.info("SMART_FIT_10_MS", dt10)
                check(dt10 < 500, "Smart Fit 10 modules took too long in QV4: " + dt10 + "ms")
                tryVerify(() => canvas.widgetsReady, 3000)
                wait(80)
                const map10 = verifyVisibleGeometry("owner10@1320x730", 10, true)

                // 1b. Active PlayerControl with a long track title & artist AND EqualizerPanel
                // status banner ("backend-not-running" -> Start + "EasyEffects stopped") must fit
                // unclipped without truncating timestamps, EQ presets, or status pills (only
                // intentionally-elided track title/artist metadata may elide).
                const mediaItem = map10.media.wrap.moduleItem
                check(!!mediaItem, "owner10@1320x730: missing DashMedia moduleItem")
                const prevEqErr = EqualizerService.error
                EqualizerService.error = "backend-not-running"
                mediaItem.playbackAdapter = {
                    title: "Scenes from an Italian Restaurant (Album Version)",
                    artist: "Billy Joel — The Stranger (Legacy Edition)",
                    album: "The Stranger",
                    artUrl: "",
                    canSeek: true,
                    length: 457,
                    position: 123,
                    isPlaying: false,
                    canGoPrevious: true,
                    canGoNext: true,
                    shuffleSupported: true,
                    shuffle: false,
                    repeatSupported: true,
                    repeatMode: 0
                }
                tryVerify(() => mediaItem.hasPlayer === true, 1500)
                tryVerify(() => findByObjectName(mediaItem, "mediaPlayerTrackTitle") !== null
                    && findByObjectName(mediaItem, "mediaPlayerTrackArtist") !== null, 1500)
                wait(60)
                const titleItem = findByObjectName(mediaItem, "mediaPlayerTrackTitle")
                check(!!titleItem && titleItem.text.indexOf("Scenes from an Italian Restaurant") >= 0,
                    "owner10@1320x730: PlayerControl did not bind mock track title")
                check(map10.media.h >= mediaItem.implicitHeight - 1,
                    "owner10@1320x730: DashMedia with active PlayerControl + EQ banner clipped ("
                    + map10.media.h + " < " + mediaItem.implicitHeight + ")")
                const activeMediaTrunc = findTruncatedTexts(mediaItem)
                check(activeMediaTrunc.length === 0,
                    "owner10@1320x730: active DashMedia truncated non-metadata text: "
                    + JSON.stringify(activeMediaTrunc))
                EqualizerService.error = prevEqErr
                mediaItem.playbackAdapter = null
                wait(30)

                // 2. Idempotency: second Smart Fit must produce identical geometry and not add Undo step
                const snapshot1 = JSON.stringify(canvas._draftEntries)
                const undoBefore = canvas._undoEntries.length
                canvas.smartFitWidgets()
                wait(30)
                check(JSON.stringify(canvas._draftEntries) === snapshot1,
                    "Repeated smartFitWidgets() must be 100% idempotent")
                check(canvas._undoEntries.length === undoBefore,
                    "Idempotent smartFitWidgets() must not push duplicate undo entry")

                // 2b. Commit -> Reopen Edit Mode -> Smart Fit must be a true no-op (zero spurious Undo!)
                canvas.commitEditMode()
                wait(100)
                const previewPath = Quickshell.env("SMART_FIT_PREVIEW_PATH") || ""
                if (previewPath.length > 0) {
                    let saved = false
                    win.contentItem.grabToImage(result => {
                        result.saveToFile(previewPath)
                        saved = true
                    })
                    tryVerify(() => saved, 3000)
                }
                canvas.beginEditMode()
                wait(40)
                const undoReopenBefore = canvas._undoEntries.length
                canvas.smartFitWidgets()
                wait(40)
                check(canvas._undoEntries.length === undoReopenBefore,
                    "Save/reopen smartFitWidgets() pushed spurious Undo entry (delta="
                    + (canvas._undoEntries.length - undoReopenBefore) + ")")
                const map10AfterReopen = verifyVisibleGeometry("owner10_reopen@1320x730", 10, true)
                for (const id of Object.keys(map10)) {
                    const a = map10[id], b = map10AfterReopen[id]
                    check(Math.abs(a.x - b.x) < 0.5 && Math.abs(a.y - b.y) < 0.5
                        && Math.abs(a.w - b.w) < 0.5 && Math.abs(a.h - b.h) < 0.5,
                        "Save/reopen Smart Fit drifted for " + id)
                }

                // 3. Hide notes -> Show & Fit All (all 10 modules @ 1320x730)
                canvas.setWidgetVisible("notes", false)
                wait(40)
                const t1 = Date.now()
                canvas.fitAllWidgets()
                const dt11 = Date.now() - t1
                console.info("SMART_FIT_11_MS", dt11)
                check(dt11 < 500, "fitAllWidgets 10 modules took too long in QV4: " + dt11 + "ms")
                tryVerify(() => canvas.widgetsReady, 3000)
                wait(80)
                verifyVisibleGeometry("all10@1320x730", 10, true)

                // 4. Undo restores 9-module layout cleanly
                check(canvas.canUndo, "canUndo must be true after fitAllWidgets")
                canvas.undoLastEdit()
                wait(40)
                check(canvas.visibleIds.length === 9,
                    "Undo after fitAllWidgets must restore 9 visible widgets, got " + canvas.visibleIds.length)

                // 5. Compact 2-module subset (clock + welcome) stays compact, never stretched full-width
                for (let i = 0; i < allIds.length; ++i)
                    canvas.setWidgetVisible(allIds[i], allIds[i] === "clock" || allIds[i] === "welcome")
                wait(30)
                canvas.smartFitWidgets()
                wait(60)
                const map2 = verifyVisibleGeometry("pair_clock_welcome@1320x730", 2, true)
                check(map2.clock.w <= 280 && map2.welcome.w <= 315,
                    "2-module compact pair bloated horizontally: clock=" + map2.clock.w + " welcome=" + map2.welcome.w)

                // 6. Responsive canvas size matrix (1600x900, 1080x640, 800x520)
                const sizes = [[1600, 900, true], [1080, 640, false], [800, 520, false]]
                for (let si = 0; si < sizes.length; ++si) {
                    win.width = sizes[si][0]
                    win.height = sizes[si][1]
                    tryVerify(() => canvas.width === sizes[si][0] && canvas.height === sizes[si][1], 1500)
                    canvas.fitAllWidgets()
                    wait(60)
                    verifyVisibleGeometry("all10@" + sizes[si][0] + "x" + sizes[si][1], 10, sizes[si][2])
                }

                // 6b. Multi-line Welcome subtitle + active PlayerControl + EQ banner + stressed
                // DashSystem/DashTodo/DashGithub at fontSizeScale=1.25 stay unclipped & untruncated
                win.width = 1320
                win.height = 730
                tryVerify(() => canvas.width === 1320 && canvas.height === 730, 1500)
                Config.setNestedValues({
                    "dashboard.subtitle": "Stay focused today — ship clean, calm software every day",
                    "appearance.typography.sizeScale": 1.25
                })
                wait(80)
                for (let i = 0; i < allIds.length; ++i)
                    canvas.setWidgetVisible(allIds[i], true)
                canvas.smartFitWidgets()
                wait(80)
                const mapSub125 = verifyVisibleGeometry("owner10_sub_fs125@1320x730", 10, false)
                const welItem125 = mapSub125.welcome.wrap.moduleItem
                check(!!welItem125 && mapSub125.welcome.h >= welItem125.implicitHeight - 1,
                    "Welcome 2-line subtitle clipped at fs=1.25 (" + mapSub125.welcome.h + " < " + (welItem125?.implicitHeight ?? -1) + ")")
                const todoItem125 = mapSub125.todo.wrap.moduleItem
                check(!!todoItem125 && findTruncatedTexts(todoItem125).length === 0,
                    "DashTodo truncated at fs=1.25: " + JSON.stringify(findTruncatedTexts(todoItem125)))

                // 6b2. Roomy 1600x900 @ fs=1.25 with active PlayerControl + EQ banner + GitHub height parity
                win.width = 1600
                win.height = 900
                tryVerify(() => canvas.width === 1600 && canvas.height === 900, 1500)
                const media125Item = mapSub125.media.wrap.moduleItem
                const eqErrBefore125 = EqualizerService.error
                EqualizerService.error = "backend-not-running"
                media125Item.playbackAdapter = {
                    title: "Scenes from an Italian Restaurant (Album Version)",
                    artist: "Billy Joel — The Stranger (Legacy Edition)",
                    album: "The Stranger",
                    artUrl: "", canSeek: true, length: 457, position: 123,
                    isPlaying: false, canGoPrevious: true, canGoNext: true,
                    shuffleSupported: true, shuffle: false, repeatSupported: true, repeatMode: 0
                }
                canvas.fitAllWidgets()
                wait(80)
                const map1600_125 = verifyVisibleGeometry("all10_fs125@1600x900", 10, false)
                check(map1600_125.media.h >= media125Item.implicitHeight - 1,
                    "all11_fs125@1600x900: active DashMedia + EQ banner clipped ("
                    + map1600_125.media.h + " < " + media125Item.implicitHeight + ")")
                check(findTruncatedTexts(media125Item).length === 0,
                    "all11_fs125@1600x900: active DashMedia truncated non-metadata text: "
                    + JSON.stringify(findTruncatedTexts(media125Item)))
                const ghItem125 = map1600_125.github.wrap.moduleItem
                check(!!ghItem125 && map1600_125.github.h >= ghItem125.implicitHeight - 1,
                    "all11_fs125@1600x900: DashGithub clipped (" + map1600_125.github.h + " < " + (ghItem125?.implicitHeight ?? -1) + ")")
                EqualizerService.error = eqErrBefore125
                media125Item.playbackAdapter = null

                // 6b3. 12-hour + seconds clock format must auto-widen and never clip digits horizontally
                win.width = 1320
                win.height = 730
                tryVerify(() => canvas.width === 1320 && canvas.height === 730, 1500)
                Config.setNestedValues({
                    "dashboard.subtitle": "",
                    "appearance.typography.sizeScale": 1.0,
                    "time.format": "hh:mm:ss AP"
                })
                wait(100)
                for (let i = 0; i < allIds.length; ++i)
                    canvas.setWidgetVisible(allIds[i], allIds[i] === "clock")
                canvas.smartFitWidgets()
                wait(60)
                const mapClk12 = verifyVisibleGeometry("single_clock_12h@1320x730", 1, false)
                const clk12RowW = clockTimeRowWidth(mapClk12.clock.wrap.moduleItem)
                check(clk12RowW + 24 <= mapClk12.clock.w + 1,
                    "12h+seconds single DashClock clipped digits (" + (clk12RowW + 24) + " > " + mapClk12.clock.w + ")")
                Config.setNestedValues({ "time.format": "hh:mm" })
                wait(80)

                // 6b4. Hidden media -> fitAllWidgets() twice must be 100% idempotent even with EQ banner
                for (let i = 0; i < allIds.length; ++i)
                    canvas.setWidgetVisible(allIds[i], allIds[i] !== "media")
                wait(60)
                EqualizerService.error = "backend-not-running"
                canvas.fitAllWidgets()
                tryVerify(() => canvas.widgetsReady, 3000)
                wait(80)
                const snapHiddenMedia1 = JSON.stringify(canvas._draftEntries)
                const undoHiddenMedia1 = canvas._undoEntries.length
                canvas.fitAllWidgets()
                wait(60)
                check(JSON.stringify(canvas._draftEntries) === snapHiddenMedia1,
                    "Hidden-media fitAllWidgets() drifted on second invocation")
                check(canvas._undoEntries.length === undoHiddenMedia1,
                    "Hidden-media second fitAllWidgets() pushed spurious Undo entry")
                EqualizerService.error = eqErrBefore125
                wait(40)

                // 6c. Legacy waffle panelFamily normalizes cleanly to Abyss Smart Fit + Fit All
                Weather.data = Object.assign({}, Weather.data, { description: "Partly cloudy" })
                Config.setNestedValues({ "panelFamily": "waffle" })
                wait(60)
                check(Config.options.panelFamily === "abyss", "legacy waffle panelFamily did not normalize to abyss")
                canvas.fitAllWidgets()
                wait(60)
                verifyVisibleGeometry("abyss_short_weather_all10@1320x730", 10, true)
                Weather.data = Object.assign({}, Weather.data, { description: "Partly cloudy with scattered showers" })
                wait(60)

                // 7. Cancel discards draft without error
                canvas.cancelEditMode()
                wait(30)
                check(!canvas.editMode, "cancelEditMode must exit editMode")

                // 8. Custom tab empty Smart Fit populates default set cleanly
                canvas.customTabId = "custom-smart-fit-test"
                wait(40)
                canvas.beginEditMode()
                canvas.smartFitWidgets()
                wait(60)
                verifyVisibleGeometry("custom_tab_default@1320x730", 9, true)
                canvas.cancelEditMode()
                canvas.customTabId = ""

                console.info("SMART_FIT_QML_PASS", checks)
            } catch (e) {
                console.error("SMART_FIT_QML_FAIL", String(e), e?.message ?? "", e?.stack ?? "")
            }
            Qt.quit()
        }
    }

    Timer { interval: 180; running: true; onTriggered: tc.run() }
}
"""


def test_node() -> None:
    proc = subprocess.run(
        ["node", "-e", NODE_TEST, str(ROOT)],
        capture_output=True,
        text=True,
    )
    if proc.returncode != 0 or "SMART_FIT_NODE_PASS" not in proc.stdout:
        print(proc.stdout)
        print(proc.stderr)
        raise SystemExit(1)
    for line in proc.stdout.splitlines():
        if "SMART_FIT_NODE_PASS" in line:
            print(line)


def test_qml(preview_path: str = "") -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable")
        return
    with tempfile.TemporaryDirectory(prefix="alis-smart-fit-") as td:
        folder = Path(td)
        for name in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / name).symlink_to(ROOT / name)
        (folder / "shell.qml").write_text(QML_TEST, encoding="utf-8")

        with private_wayland(folder, capture_focus=False) as env:
            if env is None:
                print("SKIP: private_wayland unavailable")
                return
            if preview_path:
                env["SMART_FIT_PREVIEW_PATH"] = preview_path
                env.pop("QT_QUICK_BACKEND", None)
            cfg_file = folder / "config/alis/config.json"
            cfg_file.parent.mkdir(parents=True, exist_ok=True)
            sample = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            sample["panelFamily"] = "abyss"
            sample["performance"]["reduceAnimations"] = True
            sample["dashboard"]["music"]["enable"] = False
            sample["dashboard"]["canvas"]["gridSize"] = 16
            sample["dashboard"]["github"]["username"] = "octocat"
            sample["bar"]["weather"]["enable"] = True
            cfg_file.write_text(json.dumps(sample), encoding="utf-8")

            res = run_qs(folder, env, timeout=45)
        out = res.stdout + "\n" + (res.stderr or "")
        bad = ("SMART_FIT_QML_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "Unable to assign", "Cannot assign to non-existent property")
        if res.returncode != 0 or "SMART_FIT_QML_PASS" not in out or any(b in out for b in bad):
            print("QS_EXIT_CODE:", res.returncode)
            print(out)
            raise SystemExit(1)
        for line in out.splitlines():
            if any(tok in line for tok in ("SMART_FIT_QML_PASS", "SMART_FIT_10_MS", "SMART_FIT_11_MS")):
                print(line)


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--render-preview", default="", help="Optional PNG path to capture 1320x730 Smart Fit preview")
    args = parser.parse_args()
    test_node()
    test_qml(args.render_preview)
    print("DASHBOARD_SMART_FIT_PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
