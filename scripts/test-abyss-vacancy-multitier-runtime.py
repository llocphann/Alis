#!/usr/bin/env python3
"""Comprehensive 100% silent regression suite for unified multi-tier Abyss vacancy borrowing.

Covers:
1. All 12 real user-reported topologies (SS1-SS12) via real AbyssBodyPlacement.arrange +
   AbyssVacancyBorrowing.resolve + AbyssGeometry.placedPanel:
   - SS1: Right-edge 3-tier cascade (Edgebar -> SidebarRight -> NotificationCenter expands both ends)
   - SS2: Left-edge 4-tier cascade (Resources -> Calendar expands up -> Weather matches bottom, clamped by non-elastic ActiveWindow)
   - SS3: Left-edge 2-tier Media + Battery (Media expands downward to match Battery bottom)
   - SS4: Left-edge 3-tier Media -> non-elastic Workspaces -> SidebarLeft (SidebarLeft expands both ends)
   - SS5: Left-edge 4-tier Calendar -> Weather -> non-elastic Workspaces -> SidebarLeft (cascade + both ends)
   - SS6: Left-edge 4-tier Calendar -> Weather -> SidebarLeft -> non-elastic Workspaces (SidebarLeft fills void above)
   - SS7: Left-edge 2-tier Resources -> Calendar (Calendar expands upward & reaches top safe bound)
   - SS8: Left-edge 5-tier crowded topology (Resources -> Calendar -> Weather/Utilities -> SidebarLeft clamped by SurfacePerformance -> Workspaces)
   - SS9 & SS12: Top-edge 3-tier (Resources + Media + Calendar -> Utilities expands left across Resources pillar, Weather bounded)
   - SS10: Top-edge 3-tier (Media under wider Calendar -> zero spurious expansion)
   - SS11: Top-edge 3-tier split gap (Calendar/Media vs Battery/Wi-Fi separated by open wallpaper -> SDF fuse cluster prevents cross-gap jumping)
2. Combined Pass 1 + Pass 3 edge cases (shrunk body partially expanded by Pass 1 still restores in Pass 3 cleanly on same or opposite side).
3. Modal gap isolation & Companion externalBlockers capping in Pass 1.
4. Headless Quickshell runtime verification:
   - Live AbyssSurfaceController + AbyssBodyHost multi-tier cascade & non-elastic host exclusion.
   - Dual-edge corner weld (`joinedEdge: "top"` + borrowed `"bottom"`): both edges welded, primary `appliedJoinedEdge` preserved, shoulders emitted.
   - Close-frame weld retention (`AbyssPyramidMotion.clonePlacement` preserves borrowed weld on close frame 0).
   - Real popup internal elasticity (`ClockCalendarContent`, `BarMediaPopup`/`EqualizerPanel`, `BatteryPopup`/`BatteryHealthHistoryCard`, `ResourcesPopup`, `NotificationCenterPopup`).
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]


def test_js_topologies_and_edge_cases() -> None:
    parts = ["const g={}, b={}, v={}, m={};"]
    for name, filename, exports in (
        ("g", "AbyssGeometry.js", "panel,placedPanel,joinCorner,trimCoplanarOverlap"),
        ("b", "AbyssBodyPlacement.js", "arrange"),
        ("v", "AbyssVacancyBorrowing.js", "resolve"),
        ("m", "AbyssPyramidMotion.js", "clonePlacement"),
    ):
        src = (ROOT / "modules/abyss/looks" / filename).read_text(encoding="utf-8")
        parts.append(f"Object.assign({name},(function(){{{src}\nreturn {{{exports}}};}})());")

    parts.append(r"""
const assert = require("node:assert/strict");
const W = 1920, H = 1080, IN = { left: 48, right: 10, top: 10, bottom: 10 }, G = 24, S = 24;
const TOP_IN = { left: 10, right: 10, top: 44, bottom: 10 };
const RIGHT_IN = { left: 10, right: 10, top: 10, bottom: 10 };

function mk(id, edge, along, span, depth, order, opts = {}) {
    const insets = opts.insets ?? IN;
    const padding = opts.padding ?? 14;
    const elasticH = opts.elasticH !== undefined ? opts.elasticH : (opts.elastic !== false);
    const elasticV = opts.elasticV !== undefined ? opts.elasticV : (opts.elastic !== false);
    const rec = g.panel(opts.W ?? W, opts.H ?? H, insets, edge, along, span, depth, 1, padding, [], opts.largeSurface ?? false);
    return {
        req: {
            id, open: true, order,
            priority: opts.priority ?? 0,
            intentWeight: opts.intentWeight ?? 0,
            intent: opts.intent ?? "hover",
            padding,
            minSpan: opts.minSpan ?? Math.min(span, 200),
            minDepth: opts.minDepth ?? Math.min(depth, 120),
            allowInward: true,
            allowLateralShift: opts.allowLateralShift ?? false,
            maxLateralShift: opts.maxLateralShift ?? 0,
            stackPolicy: opts.stackPolicy ?? "",
            record: rec
        },
        meta: {
            id,
            role: opts.role ?? "",
            expandHorizontal: elasticH,
            expandVertical: elasticV
        }
    };
}

function runArranged(items, insets = IN, width = W, height = H, ext = []) {
    const reqs = items.map(x => x.req);
    const metas = items.map(x => x.meta);
    const base = b.arrange(reqs, width, height, insets, G, ext, S);
    const out = v.resolve(reqs, metas, base, width, height, insets, G, ext, S);
    verifyAllInvariant(reqs, out, width, height, insets);
    return { base, out };
}

function mkDirect(id, edge, placement, order, opts = {}) {
    const padding = opts.padding ?? 14;
    const elasticH = opts.elasticH !== undefined ? opts.elasticH : (opts.elastic !== false);
    const elasticV = opts.elasticV !== undefined ? opts.elasticV : (opts.elastic !== false);
    return {
        req: {
            id, open: true, order,
            priority: opts.priority ?? 0,
            intentWeight: opts.intentWeight ?? 0,
            intent: opts.intent ?? "hover",
            padding,
            record: {
                edge,
                along: opts.reqAlong ?? placement.along,
                span: opts.reqSpan ?? placement.span,
                targetDepth: placement.depth,
                depth: placement.depth,
                content: placement.content
            }
        },
        meta: { id, role: opts.role ?? "", expandHorizontal: elasticH, expandVertical: elasticV },
        placement
    };
}

function runDirect(items, insets = IN, width = W, height = H, ext = []) {
    const reqs = items.map(x => x.req);
    const metas = items.map(x => x.meta);
    const base = Object.fromEntries(items.map(x => [x.req.id, x.placement]));
    const out = v.resolve(reqs, metas, base, width, height, insets, G, ext, S);
    verifyAllInvariant(reqs, out, width, height, insets);
    return { base, out };
}

function verifyAllInvariant(reqs, out, width, height, insets) {
    const visible = reqs.filter(r => r.open && out[r.id] && out[r.id].visible !== false);
    for (let i = 0; i < visible.length; i++) {
        const ra = visible[i], pa = out[ra.id];
        const placed = g.placedPanel(width, height, insets, ra.record.edge,
            ra.record.along, ra.record.span, ra.record.targetDepth, 1, ra.padding, [], false, pa);
        for (const k of ["x", "y", "width", "height"]) {
            assert(Math.abs(placed.content[k] - pa.content[k]) < 0.05,
                `placedPanel.${k} mismatch on ${ra.id}: placed=${placed.content[k]} vs out=${pa.content[k]}`);
        }
        for (let j = i + 1; j < visible.length; j++) {
            const rb = visible[j], pb = out[rb.id];
            const a = pa.content, c = pb.content;
            const modalGap = (ra.intent === "modal" || rb.intent === "modal")
                ? Math.max(G, ra.padding + rb.padding + S + 8)
                : G;
            const collides = a.x < c.x + c.width + modalGap - 0.05
                && a.x + a.width + modalGap - 0.05 > c.x
                && a.y < c.y + c.height + modalGap - 0.05
                && a.y + a.height + modalGap - 0.05 > c.y;
            assert(!collides, `Collision between ${ra.id} (${JSON.stringify(a)}) and ${rb.id} (${JSON.stringify(c)}) gap=${modalGap}`);
        }
    }
}

// ─── SS1: Right-edge 3-tier cascade (QuickNotes -> SidebarRight -> NotificationCenter) ───
{
    const notes = mkDirect("notes", "right", { visible: true, along: 24, inward: 940, span: 420, depth: 420, content: { x: 564, y: 38, width: 392, height: 392 } }, 1, { role: "quickNotes" });
    const sidebar = mkDirect("rightPanel", "right", { visible: true, along: 50, inward: 460, span: 900, depth: 460, content: { x: 1004, y: 64, width: 432, height: 872 } }, 2, { role: "systemSidebar" });
    const notif = mkDirect("notif", "right", { visible: true, along: 260, inward: 0, span: 280, depth: 440, content: { x: 1484, y: 274, width: 412, height: 252 } }, 3, { role: "notificationCenter" });
    const { out } = runDirect([notes, sidebar, notif], RIGHT_IN);
    assert.equal(out.rightPanel.vacancyBorrowed, true, "SS1: SidebarRight aligns top with deeper QuickNotes");
    assert.equal(out.rightPanel.along, 24);
    assert.equal(out.notif.vacancyBorrowed, true, "SS1: NotificationCenter expands both ends to match SidebarRight");
    assert.equal(out.notif.vacancyDirection, "both");
    assert.equal(out.notif.along, 24);
    assert.equal(out.notif.along + out.notif.span, 950);
    assert.notEqual(out.notes.vacancyBorrowed, true, "SS1: innermost QuickNotes stays untouched");
}

// ─── SS2: Left-edge 4-tier cascade (Resources -> Calendar -> Weather, clamped by non-elastic ActiveWindow -> Workspaces) ───
{
    const workspaces = mkDirect("ws", "left", { visible: true, along: 80, inward: 0, span: 860, depth: 260, content: { x: 62, y: 94, width: 232, height: 832 } }, 4, { elastic: false });
    const activeWin = mkDirect("activeWin", "left", { visible: true, along: 56, inward: 260, span: 84, depth: 360, content: { x: 322, y: 70, width: 332, height: 56 } }, 3, { elastic: false });
    const weather = mkDirect("weather", "left", { visible: true, along: 164, inward: 260, span: 440, depth: 360, content: { x: 322, y: 178, width: 332, height: 412 } }, 3);
    const calendar = mkDirect("calendar", "left", { visible: true, along: 200, inward: 644, span: 460, depth: 300, content: { x: 706, y: 214, width: 272, height: 432 } }, 2);
    const resources = mkDirect("resources", "left", { visible: true, along: 24, inward: 968, span: 260, depth: 280, content: { x: 1030, y: 38, width: 252, height: 232 } }, 1);
    const { out } = runDirect([workspaces, activeWin, weather, calendar, resources]);
    assert.equal(out.calendar.vacancyBorrowed, true, "SS2: Calendar expands upward to Resources top");
    assert.equal(out.calendar.vacancyDirection, "top");
    assert.equal(out.calendar.along, 24);
    assert.equal(out.weather.vacancyBorrowed, true, "SS2: Weather expands up to ActiveWindow+gap and down to Calendar bottom");
    assert.equal(out.weather.vacancyDirection, "both");
    assert.equal(out.weather.along + out.weather.span, 660);
    assert.equal(out.weather.content.y, activeWin.placement.content.y + activeWin.placement.content.height + G,
        "SS2: Weather stops cleanly at ActiveWindow + gap above");
    assert.notEqual(out.activeWin.vacancyBorrowed, true, "SS2: non-elastic ActiveWindow stays fixed");
    assert.notEqual(out.ws.vacancyBorrowed, true, "SS2: non-elastic Workspaces stays fixed");
}

// ─── SS3: Left-edge 2-tier Media + Battery ───
{
    const media = mkDirect("media", "left", { visible: true, along: 70, inward: 0, span: 480, depth: 420, content: { x: 62, y: 84, width: 392, height: 452 } }, 2);
    const battery = mkDirect("battery", "left", { visible: true, along: 250, inward: 444, span: 650, depth: 332, content: { x: 506, y: 264, width: 304, height: 622 } }, 1);
    const { out } = runDirect([media, battery]);
    assert.equal(out.media.vacancyBorrowed, true, "SS3: Media expands downward to Battery bottom");
    assert.equal(out.media.vacancyDirection, "bottom");
    assert.equal(out.media.along + out.media.span, 900);
}

// ─── SS4: Left-edge 3-tier Media -> Workspaces -> SidebarLeft ───
{
    const sidebar = mkDirect("leftPanel", "left", { visible: true, along: 220, inward: 0, span: 560, depth: 460, content: { x: 62, y: 234, width: 432, height: 532 } }, 3, { role: "featureSidebar" });
    const ws = mkDirect("ws", "left", { visible: true, along: 80, inward: 484, span: 850, depth: 260, content: { x: 546, y: 94, width: 232, height: 822 } }, 2, { elastic: false });
    const media = mkDirect("media", "left", { visible: true, along: 540, inward: 768, span: 300, depth: 420, content: { x: 830, y: 554, width: 392, height: 272 } }, 1);
    const { out } = runDirect([sidebar, ws, media]);
    assert.equal(out.leftPanel.vacancyBorrowed, true, "SS4: SidebarLeft expands both ends to Workspaces envelope");
    assert.equal(out.leftPanel.vacancyDirection, "both");
    assert.equal(out.leftPanel.along, 80);
    assert.equal(out.leftPanel.along + out.leftPanel.span, 930);
    assert.notEqual(out.ws.vacancyBorrowed, true);
}

// ─── SS5: Left-edge 4-tier Calendar -> Weather -> Workspaces -> SidebarLeft ───
{
    const sidebar = mkDirect("leftPanel", "left", { visible: true, along: 220, inward: 0, span: 560, depth: 460, content: { x: 62, y: 234, width: 432, height: 532 } }, 4, { role: "featureSidebar" });
    const ws = mkDirect("ws", "left", { visible: true, along: 80, inward: 484, span: 850, depth: 260, content: { x: 546, y: 94, width: 232, height: 822 } }, 3, { elastic: false });
    const weather = mkDirect("weather", "left", { visible: true, along: 120, inward: 768, span: 500, depth: 380, content: { x: 830, y: 134, width: 352, height: 472 } }, 2);
    const calendar = mkDirect("calendar", "left", { visible: true, along: 200, inward: 1172, span: 450, depth: 300, content: { x: 1234, y: 214, width: 272, height: 422 } }, 1);
    const { out } = runDirect([sidebar, ws, weather, calendar]);
    assert.equal(out.weather.vacancyBorrowed, true, "SS5: Weather matches Calendar bottom");
    assert.equal(out.weather.along + out.weather.span, 650);
    assert.equal(out.leftPanel.vacancyDirection, "both", "SS5: SidebarLeft fills both ends");
    assert.equal(out.leftPanel.along, 80);
    assert.equal(out.leftPanel.along + out.leftPanel.span, 930);
}

// ─── SS6: Left-edge 4-tier Calendar -> Weather -> SidebarLeft -> Workspaces ───
{
    const ws = mkDirect("ws", "left", { visible: true, along: 80, inward: 0, span: 850, depth: 260, content: { x: 62, y: 94, width: 232, height: 822 } }, 4, { elastic: false });
    const sidebar = mkDirect("leftPanel", "left", { visible: true, along: 220, inward: 284, span: 560, depth: 460, content: { x: 346, y: 234, width: 432, height: 532 } }, 3, { role: "featureSidebar" });
    const weather = mkDirect("weather", "left", { visible: true, along: 110, inward: 768, span: 520, depth: 380, content: { x: 830, y: 124, width: 352, height: 492 } }, 2);
    const calendar = mkDirect("calendar", "left", { visible: true, along: 190, inward: 1172, span: 470, depth: 300, content: { x: 1234, y: 204, width: 272, height: 442 } }, 1);
    const { out } = runDirect([ws, sidebar, weather, calendar]);
    assert.equal(out.weather.vacancyBorrowed, true);
    assert.equal(out.weather.along + out.weather.span, 660);
    assert.equal(out.leftPanel.vacancyBorrowed, true, "SS6: SidebarLeft expands upward to Weather top");
    assert.equal(out.leftPanel.vacancyDirection, "top");
    assert.equal(out.leftPanel.along, 110);
    assert.notEqual(out.ws.vacancyBorrowed, true);
}

// ─── SS7: Left-edge 2-tier Resources -> Calendar ───
{
    const calendar = mkDirect("calendar", "left", { visible: true, along: 310, inward: 0, span: 640, depth: 320, content: { x: 62, y: 324, width: 292, height: 612 } }, 2);
    const resources = mkDirect("resources", "left", { visible: true, along: 24, inward: 344, span: 386, depth: 300, content: { x: 406, y: 38, width: 272, height: 358 } }, 1);
    const { out } = runDirect([calendar, resources]);
    assert.equal(out.calendar.vacancyBorrowed, true, "SS7: Calendar expands upward to top safe bound");
    assert.equal(out.calendar.vacancyDirection, "top");
    assert.equal(out.calendar.along, 24);
}

// ─── SS8: Left-edge 5-tier crowded topology ───
{
    const ws = mkDirect("ws", "left", { visible: true, along: 80, inward: 0, span: 850, depth: 240, content: { x: 62, y: 94, width: 212, height: 822 } }, 6, { elastic: false });
    const perf = mkDirect("perf", "left", { visible: true, along: 24, inward: 264, span: 120, depth: 360, content: { x: 326, y: 38, width: 332, height: 92 } }, 5, { elastic: false });
    const sidebar = mkDirect("leftPanel", "left", { visible: true, along: 230, inward: 264, span: 550, depth: 360, content: { x: 326, y: 244, width: 332, height: 522 } }, 4, { role: "featureSidebar" });
    const weather = mkDirect("weather", "left", { visible: true, along: 120, inward: 648, span: 460, depth: 360, content: { x: 710, y: 134, width: 332, height: 432 } }, 3);
    const util = mkDirect("utilities", "left", { visible: true, along: 610, inward: 648, span: 300, depth: 360, content: { x: 710, y: 624, width: 332, height: 272 } }, 3);
    const calendar = mkDirect("calendar", "left", { visible: true, along: 160, inward: 1032, span: 440, depth: 290, content: { x: 1094, y: 174, width: 262, height: 412 } }, 2);
    const resources = mkDirect("resources", "left", { visible: true, along: 24, inward: 1346, span: 250, depth: 260, content: { x: 1408, y: 38, width: 232, height: 222 } }, 1);
    const { out } = runDirect([ws, perf, sidebar, weather, util, calendar, resources]);
    assert.equal(out.calendar.along, 24, "SS8: Calendar reaches Resources top");
    assert.equal(out.weather.along, 24, "SS8: Weather cascades up to Calendar/Resources top");
    assert.equal(out.leftPanel.vacancyDirection, "both", "SS8: SidebarLeft expands up (clamped by Perf) and down (matching Utilities bottom)");
    assert.equal(out.leftPanel.content.y, perf.placement.content.y + perf.placement.content.height + G, "SS8: SidebarLeft stops cleanly at Perf + gap");
    assert.equal(out.leftPanel.along + out.leftPanel.span, 910, "SS8: SidebarLeft bottom aligns with Utilities bottom");
}

// ─── SS9 & SS12: Top-edge 3-tier Utilities expands left to cover Resources pillar ───
{
    const ws = mkDirect("ws", "top", { visible: true, along: 120, inward: 0, span: 1680, depth: 200, content: { x: 134, y: 58, width: 1652, height: 172 } }, 5, { elastic: false });
    const util = mkDirect("utilities", "top", { visible: true, along: 280, inward: 224, span: 580, depth: 290, content: { x: 294, y: 282, width: 552, height: 262 } }, 4);
    const weather = mkDirect("weather", "top", { visible: true, along: 884, inward: 224, span: 760, depth: 290, content: { x: 898, y: 282, width: 732, height: 262 } }, 4);
    const resources = mkDirect("resources", "top", { visible: true, along: 24, inward: 538, span: 420, depth: 180, content: { x: 38, y: 596, width: 392, height: 152 } }, 3);
    const media = mkDirect("media", "top", { visible: true, along: 468, inward: 538, span: 392, depth: 310, content: { x: 482, y: 596, width: 364, height: 282 } }, 2);
    const calendar = mkDirect("calendar", "top", { visible: true, along: 884, inward: 538, span: 620, depth: 310, content: { x: 898, y: 596, width: 592, height: 282 } }, 1);
    const { out } = runDirect([ws, util, weather, resources, media, calendar], TOP_IN);
    assert.equal(out.utilities.vacancyBorrowed, true, "SS9/SS12: Utilities expands left over Resources pillar");
    assert.equal(out.utilities.vacancyDirection, "left");
    assert.equal(out.utilities.along, 24);
    assert.equal(out.utilities.along + out.utilities.span, 860, "SS9/SS12: Utilities right edge stays bounded by Weather");
    assert.notEqual(out.weather.vacancyBorrowed, true, "SS9/SS12: Weather stays untouched");
}

// ─── SS10: Top-edge 3-tier Media under Calendar (both aligned no-op AND real left-shifted Media -> Calendar expands left) ───
{
    const ws = mkDirect("ws", "top", { visible: true, along: 120, inward: 0, span: 1680, depth: 200, content: { x: 134, y: 58, width: 1652, height: 172 } }, 3, { elastic: false });
    const calendar = mkDirect("calendar", "top", { visible: true, along: 660, inward: 224, span: 600, depth: 280, content: { x: 674, y: 282, width: 572, height: 252 } }, 2);
    const media = mkDirect("media", "top", { visible: true, along: 660, inward: 528, span: 410, depth: 300, content: { x: 674, y: 586, width: 382, height: 272 } }, 1);
    const { base, out } = runDirect([ws, calendar, media], TOP_IN);
    assert.strictEqual(out, base, "SS10-aligned: no wasted void -> strict identity no-op");
}
{
    const { out } = runArranged([
        mk("ws", "top", 120, 1680, 200, 1, { insets: TOP_IN, priority: 2, elastic: false }),
        mk("calendar", "top", 780, 620, 300, 2, { insets: TOP_IN, priority: 0, stackPolicy: "pyramid" }),
        mk("media", "top", 650, 420, 340, 3, { insets: TOP_IN, priority: 0, stackPolicy: "pyramid" }),
    ], TOP_IN);
    assert.equal(out.calendar.vacancyBorrowed, true, "SS10-arranged: Calendar expands left over shifted Media");
    assert.equal(out.calendar.vacancyDirection, "left");
    assert.equal(out.calendar.along, 650);
}

// ─── Real BodyPlacement.arrange() multi-tier end-to-end (SS3, SS7, SS12, narrow 1366x768) ───
{
    const ss3 = runArranged([
        mk("media", "left", 300, 440, 420, 1, { stackPolicy: "pyramid" }),
        mk("battery", "left", 520, 480, 332, 2, { stackPolicy: "pyramid" }),
    ], IN);
    assert.equal(ss3.out.media.vacancyBorrowed, true, "SS3-arranged: Media expands downward to Battery bottom");
    assert.equal(ss3.out.media.vacancyDirection, "bottom");
    assert.equal(ss3.out.media.along + ss3.out.media.span, 1000);

    const ss7Narrow = runArranged([
        mk("resources", "left", 24, 290, 274, 1, { W: 1366, H: 768, stackPolicy: "pyramid" }),
        mk("calendar", "left", 220, 460, 320, 2, { W: 1366, H: 768, stackPolicy: "pyramid" }),
    ], IN, 1366, 768);
    assert.equal(ss7Narrow.out.calendar.vacancyBorrowed, true, "SS7-1366x768: Calendar expands upward cleanly");
    assert.equal(ss7Narrow.out.calendar.along, 24);

    const ss12 = runArranged([
        mk("ws", "top", 120, 1680, 200, 1, { insets: TOP_IN, priority: 2, elastic: false, stackPolicy: "pyramid" }),
        mk("utilities", "top", 300, 588, 388, 2, { insets: TOP_IN, priority: 0, stackPolicy: "pyramid" }),
        mk("weather", "top", 920, 785, 304, 3, { insets: TOP_IN, priority: 0, stackPolicy: "pyramid" }),
        mk("resources", "top", 24, 390, 190, 4, { insets: TOP_IN, priority: 0, stackPolicy: "pyramid" }),
        mk("media", "top", 460, 408, 340, 5, { insets: TOP_IN, priority: 0, stackPolicy: "pyramid" }),
        mk("calendar", "top", 920, 620, 300, 6, { insets: TOP_IN, priority: 0, stackPolicy: "pyramid" }),
    ], TOP_IN);
    assert.equal(ss12.out.utilities.vacancyBorrowed, true, "SS12-arranged: Utilities expands left over Resources");
    assert.equal(ss12.out.utilities.along, 24);
}

// ─── Top-bar Overview + Weather + Calendar + Media (ba2c6c98 regression: no Media depth crush; flush Row2->Row3) ───
{
    for (const [mW, mH] of [[1920, 1200], [1920, 1080]]) {
        for (const wDepth of [324, 304]) {
            const mkBarCard = (id, kind, along, span, depth, order, opts = {}) => {
                const canShrink = kind === "workspaces";
                const maxShift = Math.min(Math.max(240, Math.round(mW * 0.24)), Math.max(160, Math.round(span * 0.85)));
                const item = mk(id, "top", along, span, depth, order, {
                    W: mW, H: mH, insets: TOP_IN,
                    priority: opts.priority ?? 0,
                    elastic: kind !== "workspaces",
                    minSpan: canShrink ? Math.min(span, 420) : span,
                    minDepth: canShrink ? Math.min(depth, 140) : depth,
                    allowLateralShift: true,
                    maxLateralShift: maxShift,
                    stackPolicy: "pyramid"
                });
                item.req.preserveAspect = kind === "workspaces";
                return item;
            };
            const ov = mkBarCard("ov", "workspaces", Math.round(mW * 0.05), Math.min(mW - Math.round(mW * 0.1), 1700), 260, 1, { priority: 2 });
            const weather = mkBarCard("weather", "weather", Math.round(mW * 0.66) - 384, 768, wDepth, 2);
            const cal = mkBarCard("cal", "clock", Math.round(mW * 0.60) - 334, 668, 364, 3);
            const media = mkBarCard("media", "media", Math.round(mW * 0.45) - 204, 408, 338, 4);
            const { out } = runArranged([ov, weather, cal, media], TOP_IN, mW, mH);
            assert.equal(out.media.visible, true, `${mW}x${mH} w=${wDepth}: media remains visible`);
            assert.equal(out.media.shrunk, false, `${mW}x${mH} w=${wDepth}: media never crushed vertically`);
            assert.equal(out.media.depth, 338, `${mW}x${mH} w=${wDepth}: media retains full 338 depth`);
            if (wDepth === 324) {
                assert.equal(out.weather.vacancyBorrowed, true, "Row 2 weather expands left to align flush with Row 3 cal");
                assert.equal(out.weather.vacancyDirection, "left");
                assert.equal(out.weather.along, out.cal.along);
            } else {
                assert.equal(out.cal.vacancyBorrowed, true, "Row 2 cal expands right to align flush with Row 3 weather");
                assert.equal(out.cal.vacancyDirection, "right");
                assert.equal(out.cal.along + out.cal.span, out.weather.along + out.weather.span);
            }
        }
    }
}

// ─── Pass 3 preserveAspect protection (shrunk Workspaces must NEVER stretch along a single axis) ───
{
    const ws = mkDirect("ws", "left",
        { visible: true, shrunk: true, along: 280, inward: 0, span: 520, depth: 200, content: { x: 62, y: 294, width: 172, height: 492 } },
        2, { elastic: false, reqAlong: 100, reqSpan: 860 });
    ws.req.preserveAspect = true;
    const { base, out } = runDirect([ws]);
    assert.strictEqual(out, base, "Pass 3 must not stretch preserveAspect body along one axis");
}

// ─── Pass 1 + Pass 2 coexistence: Sidebar expands in Pass 1 while perpendicular Edgebar & ConnectivityDialog still borrow in Pass 2 ───
{
    const perp = runArranged([
        mk("rightPanel", "right", 220, 560, 460, 1, { insets: RIGHT_IN, padding: 12, priority: 2, allowLateralShift: false, stackPolicy: "", role: "systemSidebar" }),
        mk("media", "right", 40, 380, 400, 2, { insets: RIGHT_IN, padding: 14, priority: 0, stackPolicy: "pyramid" }),
        mk("notes", "bottom", 980, 380, 320, 3, { insets: RIGHT_IN, padding: 14, priority: 2, role: "quickNotes" }),
    ], RIGHT_IN);
    assert.equal(perp.out.rightPanel.vacancyBorrowed, true, "Pass1+Pass2: rightPanel expands up in Pass 1");
    assert.equal(perp.out.rightPanel.vacancyDirection, "top");
    assert.equal(perp.out.notes.vacancyBorrowed, true, "Pass1+Pass2: perpendicular quickNotes still borrows in Pass 2");
    assert.equal(perp.out.notes.vacancyDirection, "right");
}

// ─── SS11: Top-edge 3-tier split gap (Calendar/Media vs Battery/Wi-Fi) -> zero cross-gap jump ───
{
    const ws = mkDirect("ws", "top", { visible: true, along: 120, inward: 0, span: 1680, depth: 200, content: { x: 134, y: 58, width: 1652, height: 172 } }, 5, { elastic: false });
    const calendar = mkDirect("calendar", "top", { visible: true, along: 660, inward: 224, span: 600, depth: 280, content: { x: 674, y: 282, width: 572, height: 252 } }, 4);
    const media = mkDirect("media", "top", { visible: true, along: 660, inward: 528, span: 410, depth: 300, content: { x: 674, y: 586, width: 382, height: 272 } }, 3);
    const battery = mkDirect("battery", "top", { visible: true, along: 1560, inward: 224, span: 332, depth: 280, content: { x: 1574, y: 282, width: 304, height: 252 } }, 2);
    const wifi = mkDirect("wifi", "top", { visible: true, along: 1580, inward: 528, span: 312, depth: 330, content: { x: 1594, y: 586, width: 284, height: 302 } }, 1);
    const { base, out } = runDirect([ws, calendar, media, battery, wifi], TOP_IN);
    assert.strictEqual(out, base, "SS11: Calendar must NOT jump across open wallpaper gap to Wi-Fi");
}

// ─── Pass 1 + Pass 3 combined: shrunk outer sidebar borrows upward in Pass 1 AND restores downward in Pass 3 ───
{
    // Sidebar requested along=190, span=700 (end=890), shrunk symmetrically to along=280, span=520 (end=800).
    // Deeper same-edge peer sits at [210..500] -> Pass 1 borrows upward 70px to [210..800] (span=590 < 700).
    // Pass 3 restores downward: baseWant=90 + oppositeShift*0.5 (20*0.5=10) = 100px -> [210..900] (span=690)!
    const sidebar = mkDirect("leftPanel", "left",
        { visible: true, shrunk: true, along: 280, inward: 0, span: 520, depth: 460, content: { x: 62, y: 294, width: 432, height: 492 } },
        2, { role: "featureSidebar", reqAlong: 190, reqSpan: 700 });
    const deeper = mkDirect("deeper", "left",
        { visible: true, along: 210, inward: 484, span: 290, depth: 300, content: { x: 546, y: 224, width: 272, height: 262 } },
        1);
    const { out } = runDirect([sidebar, deeper]);
    assert.equal(out.leftPanel.vacancyBorrowed, true, "Pass1+Pass3 combined borrowed");
    assert.equal(out.leftPanel.vacancyDirection, "both", "Pass1 up + Pass3 down merges into 'both'");
    assert.equal(out.leftPanel.along, 210, "Pass1 top expansion preserved");
    assert.equal(out.leftPanel.along + out.leftPanel.span, 900, "Pass3 bottom restoration applied cleanly");
    assert.equal(out.leftPanel.startDelta, 70);
    assert.equal(out.leftPanel.endDelta, 100);
    assert.equal(out.leftPanel.vacancyDelta, 170);
}

// ─── Pass 1 + Pass 3 same-side merge: top blocked, deeper peer gives partial bottom borrow, Pass 3 finishes bottom ───
{
    const blockerTop = mkDirect("topBlock", "left",
        { visible: true, along: 100, inward: 0, span: 156, depth: 460, content: { x: 62, y: 114, width: 432, height: 128 } },
        3, { elastic: false });
    const sidebar = mkDirect("leftPanel", "left",
        { visible: true, shrunk: true, along: 280, inward: 0, span: 520, depth: 460, content: { x: 62, y: 294, width: 432, height: 492 } },
        2, { role: "featureSidebar", reqAlong: 190, reqSpan: 700 });
    const deeper = mkDirect("deeper", "left",
        { visible: true, along: 500, inward: 484, span: 340, depth: 300, content: { x: 546, y: 514, width: 272, height: 312 } },
        1);
    const { out } = runDirect([blockerTop, sidebar, deeper]);
    assert.equal(out.leftPanel.vacancyBorrowed, true);
    assert.equal(out.leftPanel.vacancyDirection, "bottom", "Pass1 bottom (40px) + Pass3 bottom merges into 'bottom'");
    assert.equal(out.leftPanel.along, 280);
    assert.equal(out.leftPanel.along + out.leftPanel.span, 935, "40px Pass1 + 95px Pass3 = 135px total bottom growth");
    assert.equal(out.leftPanel.vacancyDelta, 135);
}

// ─── Pass 1 modal gap guard & Companion externalBlocker guard ───
{
    // Modal body sits above Media on left edge; Media must stop at modalBottom + modalGap (14+14+24+8 = 60).
    const modal = mkDirect("polkit", "left", { visible: true, along: 40, inward: 0, span: 200, depth: 420, content: { x: 62, y: 54, width: 392, height: 172 } }, 3, { elastic: false, intent: "modal" });
    const media = mkDirect("media", "left", { visible: true, along: 420, inward: 0, span: 360, depth: 420, content: { x: 62, y: 434, width: 392, height: 332 } }, 2);
    const deeper = mkDirect("battery", "left", { visible: true, along: 40, inward: 480, span: 900, depth: 332, content: { x: 542, y: 54, width: 304, height: 872 } }, 1);
    const extCloud = [{ x: 100, y: 840, width: 220, height: 100 }];
    const { out } = runDirect([modal, media, deeper], IN, W, H, extCloud);
    const expectedModalGap = 14 + 14 + S + 8; // 60
    assert.equal(out.media.vacancyDirection, "both");
    assert.equal(out.media.content.y, modal.placement.content.y + modal.placement.content.height + expectedModalGap,
        "Pass 1 respects modal clearance above");
    assert.equal(out.media.content.y + out.media.content.height, 840 - G,
        "Pass 1 stops cleanly at externalBlocker - gap below");
}

// ─── AbyssPyramidMotion.clonePlacement preserves borrowed weld metadata ───
{
    const borrowed = {
        visible: true, evicted: false, along: 24, inward: 0, span: 900, depth: 420, shrunk: false,
        content: { x: 62, y: 38, width: 392, height: 872 },
        vacancyBorrowed: true, vacancyDirection: "both", vacancyDelta: 300, startDelta: 120, endDelta: 180
    };
    const cloned = m.clonePlacement(borrowed);
    assert.equal(cloned.vacancyBorrowed, true);
    assert.equal(cloned.vacancyDirection, "both");
    assert.equal(cloned.vacancyDelta, 300);
    assert.equal(cloned.startDelta, 120);
    assert.equal(cloned.endDelta, 180);

    const plain = { visible: true, evicted: false, along: 100, inward: 0, span: 400, depth: 300, shrunk: false, content: { x: 10, y: 114, width: 272, height: 372 } };
    const plainCloned = m.clonePlacement(plain);
    assert.equal(plainCloned.vacancyBorrowed, undefined, "non-borrowed clone keeps minimal shape");

    const depthBorrowed = {
        visible: true, evicted: false, along: 24, inward: 0, span: 480, depth: 460, shrunk: false,
        content: { x: 62, y: 38, width: 432, height: 452 },
        vacancyBorrowed: true, vacancyDirection: "right", vacancyDelta: 140, vacancyDepthDelta: 140
    };
    const depthCloned = m.clonePlacement(depthBorrowed);
    assert.equal(depthCloned.vacancyDepthDelta, 140, "clonePlacement preserves vacancyDepthDelta");
}

// ─── 43be4330 exact 7-popup Top-bar layout + Overview tangent opt-in (eliminates left/right black pillars) ───
{
    const mkBarOptIn = (id, kind, along, span, depth, order, opts = {}) => {
        const canShrink = kind === "workspaces";
        const maxShift = Math.min(Math.max(240, Math.round(W * 0.24)), Math.max(160, Math.round(span * 0.85)));
        const it = mk(id, "top", along, span, depth, order, {
            W, H: 1200, insets: TOP_IN,
            priority: opts.priority ?? 0,
            elasticH: kind === "workspaces" || ["clock", "weather", "media", "battery", "resources", "utilities"].includes(kind),
            elasticV: kind !== "workspaces" && ["clock", "weather", "media", "battery", "utilities"].includes(kind),
            minSpan: canShrink ? Math.min(span, 420) : span,
            minDepth: canShrink ? Math.min(depth, 140) : depth,
            allowLateralShift: true, maxLateralShift: maxShift, stackPolicy: "pyramid"
        });
        it.req.preserveAspect = kind === "workspaces";
        return it;
    };
    const { out } = runArranged([
        mkBarOptIn("ov", "workspaces", 110, 1700, 260, 1, { priority: 2 }),
        mkBarOptIn("surfPerf", "launcher", 24, 210, 154, 2),
        mkBarOptIn("displays", "utilities", 250, 588, 388, 3),
        mkBarOptIn("weather", "weather", 900, 768, 304, 4),
        mkBarOptIn("res", "resources", 24, 355, 202, 5),
        mkBarOptIn("cal", "clock", 860, 668, 340, 6),
        mkBarOptIn("bat", "battery", 1560, 332, 480, 7),
    ], TOP_IN, W, 1200);
    assert.equal(out.ov.vacancyBorrowed, true, "43be4330: Overview aligns tangentially across Row 2/3 envelope");
    assert.equal(out.ov.vacancyDirection, "both");
    assert.equal(out.ov.along, 24);
    assert.equal(out.ov.along + out.ov.span, 1892);
    assert.equal(out.displays.vacancyBorrowed, true);
    assert.equal(out.displays.along, 230, "displays expands left cleanly until hitting surfPerf + gap");
    assert.equal(out.weather.vacancyBorrowed, true);
    assert.equal(out.weather.vacancyDirection, "both");
}

// ─── Pass 1B Cross-Axis Depth Borrowing across all 4 edges + Pass 1A+1B combined + guards ───
{
    // Left edge: narrow Calendar (w=320) above wide LeftSidebar (w=460), Weather in Col 2 behind both -> Calendar grows depth 320->460!
    const calLeft = mkDirect("cal", "left", { visible: true, along: 24, inward: 0, span: 480, depth: 320, content: { x: 62, y: 38, width: 292, height: 452 } }, 1);
    const sbLeft = mkDirect("leftPanel", "left", { visible: true, along: 528, inward: 0, span: 520, depth: 460, content: { x: 62, y: 542, width: 432, height: 492 } }, 2, { role: "featureSidebar" });
    const wLeft = mkDirect("weather", "left", { visible: true, along: 200, inward: 456, span: 560, depth: 388, content: { x: 518, y: 214, width: 360, height: 532 } }, 3);
    const resLeft = runDirect([calLeft, sbLeft, wLeft]);
    assert.equal(resLeft.out.cal.vacancyBorrowed, true, "Pass 1B left: narrow Calendar grows inward toward Weather");
    assert.equal(resLeft.out.cal.depth, 460);
    assert.equal(resLeft.out.cal.vacancyDepthDelta, 140);

    // Left edge: narrow Resources (w=270) above wide Media (w=420), Battery in Col 2 -> Resources grows 270->420!
    const rLeft = runDirect([
        mkDirect("res", "left", { visible: true, along: 24, inward: 0, span: 330, depth: 270, content: { x: 62, y: 38, width: 242, height: 302 } }, 1),
        mkDirect("media", "left", { visible: true, along: 380, inward: 0, span: 440, depth: 420, content: { x: 62, y: 394, width: 392, height: 412 } }, 2),
        mkDirect("bat", "left", { visible: true, along: 200, inward: 416, span: 500, depth: 332, content: { x: 478, y: 214, width: 304, height: 472 } }, 3),
    ]);
    assert.equal(rLeft.out.res.vacancyBorrowed, true, "Pass 1B left: narrow Resources grows depth 270->420");
    assert.equal(rLeft.out.res.depth, 420);

    // Right edge symmetric Pass 1B (RIGHT_IN.right = 10; 1920-10-depth+14)
    const resRight = runDirect([
        mkDirect("cal", "right", { visible: true, along: 24, inward: 0, span: 480, depth: 320, content: { x: 1604, y: 38, width: 292, height: 452 } }, 1),
        mkDirect("rightPanel", "right", { visible: true, along: 528, inward: 0, span: 520, depth: 460, content: { x: 1464, y: 542, width: 432, height: 492 } }, 2, { role: "systemSidebar" }),
        mkDirect("weather", "right", { visible: true, along: 200, inward: 456, span: 560, depth: 388, content: { x: 1080, y: 214, width: 360, height: 532 } }, 3),
    ], RIGHT_IN);
    assert.equal(resRight.out.cal.vacancyBorrowed, true, "Pass 1B right: narrow Calendar grows inward toward Weather");
    assert.equal(resRight.out.cal.depth, 460);
    assert.equal(resRight.out.cal.vacancyDepthDelta, 140);

    // Bottom edge symmetric Pass 1B (BOT_IN.bottom = 44, H = 1080)
    const BOT_IN = { left: 10, right: 10, top: 10, bottom: 44 };
    const resBot = runDirect([
        mkDirect("bat", "bottom", { visible: true, along: 250, inward: 0, span: 332, depth: 388, content: { x: 264, y: 662, width: 304, height: 360 } }, 1),
        mkDirect("media", "bottom", { visible: true, along: 606, inward: 0, span: 408, depth: 310, content: { x: 620, y: 740, width: 380, height: 282 } }, 2),
        mkDirect("cal", "bottom", { visible: true, along: 400, inward: 384, span: 640, depth: 340, content: { x: 414, y: 326, width: 612, height: 312 } }, 3),
    ], BOT_IN);
    assert.equal(resBot.out.media.vacancyBorrowed, true, "Pass 1B bottom: shorter Media grows upward toward Calendar");
    assert.equal(resBot.out.media.depth, 388);
    assert.equal(resBot.out.media.vacancyDepthDelta, 78);

    // Top edge Pass 1A + Pass 1B COMBINED: Media expands BOTH tangentially (1A right) AND cross-axis depth (1B downward), preserving tangent direction!
    const topCombined = runDirect([
        mkDirect("bat", "top", { visible: true, along: 250, inward: 0, span: 332, depth: 420, content: { x: 264, y: 58, width: 304, height: 392 } }, 1),
        mkDirect("media", "top", { visible: true, along: 606, inward: 0, span: 408, depth: 338, content: { x: 620, y: 58, width: 380, height: 310 } }, 2),
        mkDirect("cal", "top", { visible: true, along: 700, inward: 416, span: 640, depth: 340, content: { x: 714, y: 474, width: 612, height: 312 } }, 3),
    ], TOP_IN);
    assert.equal(topCombined.out.media.vacancyBorrowed, true);
    assert.equal(topCombined.out.media.vacancyDirection, "right", "Pass 1A+1B keeps tangent corner-weld direction");
    assert.equal(topCombined.out.media.span, 734, "Pass 1A tangent expansion aligned with Row 2 Calendar");
    assert.equal(topCombined.out.media.depth, 420, "Pass 1B depth expansion aligned with Battery");
    assert.equal(topCombined.out.media.vacancyDepthDelta, 82);

    // Grazing-corner guard (< 35% / 80px overlap does NOT trigger Pass 1B when tangent doesn't merge)
    const graze = runDirect([
        mkDirect("media", "top", { visible: true, along: 100, inward: 0, span: 500, depth: 300, content: { x: 114, y: 58, width: 472, height: 272 } }, 1, { elasticH: false, elasticV: true }),
        mkDirect("cal", "top", { visible: true, along: 550, inward: 400, span: 400, depth: 300, content: { x: 564, y: 458, width: 372, height: 272 } }, 2),
    ], TOP_IN);
    assert.equal(graze.out.media.depth, 300, "Grazing 50px/500px overlap must NOT trigger Pass 1B cross-axis stretch");

    // preserveAspect body NEVER stretches cross-axis in Pass 1B even if taller/wider peer sits behind it
    const paGuard = mkDirect("ws", "top", { visible: true, along: 200, inward: 0, span: 800, depth: 200, content: { x: 214, y: 58, width: 772, height: 172 } }, 2, { elasticH: true, elasticV: true });
    paGuard.req.preserveAspect = true;
    const deeperForPa = mkDirect("cal", "top", { visible: true, along: 200, inward: 300, span: 800, depth: 300, content: { x: 214, y: 358, width: 772, height: 272 } }, 1);
    const { base: paBase, out: paOut } = runDirect([paGuard, deeperForPa], TOP_IN);
    assert.strictEqual(paOut, paBase, "preserveAspect body must NEVER stretch depth in Pass 1B");
}

console.log("MULTITIER_JS_MATRIX_PASS");
""")

    res = subprocess.run(["node"], input="\n".join(parts), cwd=ROOT, capture_output=True, text=True)
    if res.returncode != 0 or "MULTITIER_JS_MATRIX_PASS" not in res.stdout:
        print(res.stdout)
        print(res.stderr, file=sys.stderr)
        raise SystemExit(1)
    print("MULTITIER_JS_MATRIX_PASS")


QML_RUNTIME_HARNESS = r'''//@ pragma ShellId alis-vacancy-multitier-runtime-test
pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtTest
import Quickshell
import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss
import qs.modules.bar
import qs.modules.mediaControls
import qs.modules.notificationCenter
import qs.modules.overview

ShellRoot {
    id: root
    property int checks: 0
    Component.onCompleted: Quickshell.watchFiles = false

    function check(cond, msg) {
        root.checks++
        if (!cond) throw new Error(msg)
    }

    AbyssSurfaceController {
        id: liquid
        outputName: "TEST-MT"
        outputWidth: 1920
        outputHeight: 1080
        edgeInsets: ({ left: 48, right: 10, top: 10, bottom: 10 })
    }

    Item { id: canvas; width: 1920; height: 1080 }

    // 1. Live multi-tier left-edge hosts (SS2/SS3/SS7 style) + non-elastic Workspaces
    Item { id: resContent; implicitWidth: 272; implicitHeight: 232 }
    Item { id: calContent; implicitWidth: 272; implicitHeight: 432 }
    Item { id: mediaContent; implicitWidth: 392; implicitHeight: 452 }
    Item { id: wsContent; implicitWidth: 232; implicitHeight: 832 }

    AbyssBodyHost {
        id: resourcesHost
        parent: canvas; anchors.fill: parent; controller: liquid
        identity: "styledPopup0"; edge: "left"
        along: 24; span: 386; depth: 300; padding: 14
        edgeInsets: liquid.edgeInsets
        placementPriority: 0
        placementCanShiftLaterally: false
        vacancyExpandHorizontal: true
        vacancyExpandVertical: true
        stackPolicy: "pyramid"; externalProgress: 1
        embeddedItem: resContent
        animatePresentation: false; animatePlacementChanges: false
        stableContentSize: true; open: false
    }

    AbyssBodyHost {
        id: calendarHost
        parent: canvas; anchors.fill: parent; controller: liquid
        identity: "styledPopup1"; edge: "left"
        along: 310; span: 640; depth: 320; padding: 14
        edgeInsets: liquid.edgeInsets
        placementPriority: 1
        vacancyExpandHorizontal: true
        vacancyExpandVertical: true
        stackPolicy: "pyramid"; externalProgress: 1
        property bool semOpen: false
        semanticOpenOverride: semOpen
        embeddedItem: calContent
        animatePresentation: false; animatePlacementChanges: false
        stableContentSize: true; open: false
    }

    AbyssBodyHost {
        id: wsHost
        parent: canvas; anchors.fill: parent; controller: liquid
        identity: "styledPopup2"; edge: "left"
        along: 80; span: 860; depth: 260; padding: 14
        edgeInsets: liquid.edgeInsets
        placementPriority: 2
        vacancyExpandHorizontal: false
        vacancyExpandVertical: false
        stackPolicy: "pyramid"; externalProgress: 1
        embeddedItem: wsContent
        animatePresentation: false; animatePlacementChanges: false
        stableContentSize: true; open: false
    }

    // 2. Dual-edge corner weld host: configured joinedEdge="top", borrows downward to bottom screen edge
    Item { id: dualOuterContent; implicitWidth: 392; implicitHeight: 272 }
    Item { id: dualInnerContent; implicitWidth: 420; implicitHeight: 980 }

    AbyssBodyHost {
        id: dualInner
        parent: canvas; anchors.fill: parent; controller: liquid
        identity: "rightPanel"; edge: "right"
        along: 24; span: 1032; depth: 460; padding: 14
        edgeInsets: ({ left: 10, right: 10, top: 10, bottom: 10 })
        placementPriority: 1
        vacancyRole: "systemSidebar"
        embeddedItem: dualInnerContent
        animatePresentation: false; animatePlacementChanges: false
        stableContentSize: true; open: false
    }

    AbyssBodyHost {
        id: dualOuter
        parent: canvas; anchors.fill: parent; controller: liquid
        identity: "styledPopup3"; edge: "right"; joinedEdge: "top"
        includeEdgeConnection: true
        along: 24; span: 300; depth: 420; padding: 14
        edgeInsets: ({ left: 10, right: 10, top: 10, bottom: 10 })
        placementPriority: 2
        vacancyRole: "quickNotes"
        stackPolicy: "pyramid"; externalProgress: 1
        embeddedItem: dualOuterContent
        animatePresentation: false; animatePlacementChanges: false
        stableContentSize: true; open: false
    }

    // 3. Popup internal elasticity fixtures
    Item {
        id: popupBench
        width: 900; height: 900

        ClockCalendarContent {
            id: calWidget
            verticalLayout: false
            width: implicitWidth
            height: implicitHeight
        }

        BarMediaPopup {
            id: barMedia
            presentationActive: false
            width: implicitWidth
            height: implicitHeight
        }

        FloatingWindow {
            id: eqWin
            visible: true
            implicitWidth: 380
            implicitHeight: 340
            Item {
                id: eqShellBox
                width: 380
                height: 340
                ColumnLayout {
                    anchors.fill: parent
                    spacing: 6
                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 150
                        implicitHeight: 150
                    }
                    EqualizerPanel {
                        id: tightEq
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        fillGraphHeight: true
                        compactLayout: true
                        active: false
                    }
                }
            }
        }

        EqualizerPanel {
            id: standaloneEq
            active: false
            compactLayout: true
            width: 340
            height: 360
        }

        ResourcesPopup {
            id: resPopup
            verticalLayout: false
            embeddedHost: resEmbedHost
        }
        Item { id: resEmbedHost; property string attachedEdge: "top"; width: 520; height: 220 }

        ResourcesPopup {
            id: resPopupVertical
            verticalLayout: true
            embeddedHost: resEmbedHostVertical
        }
        Item { id: resEmbedHostVertical; property string attachedEdge: "left"; width: 260; height: 700 }

        BatteryHealthHistoryCard {
            id: histCard
            active: false
            width: 304
            height: 200
            sparklineHeight: 42
        }

        NotificationCenterPopup {
            id: notifPopup
            anchorItem: notifAnchor
            outputName: "TEST-MT"
            embeddedHost: notifEmbedHost
        }
        Item { id: notifAnchor; width: 24; height: 24 }
        Item { id: notifEmbedHost; property string attachedEdge: "right"; width: 420; height: 820 }

        // 4. Pass 1B + 1A combined live AbyssBodyHost check (both content axes expand + tangent corner weld retained)
        Item { id: pass1bNeighborContent; implicitWidth: 402; implicitHeight: 392 }
        Item { id: pass1bOwnerContent; implicitWidth: 352; implicitHeight: 272 }
        Item { id: pass1bDeeperContent; implicitWidth: 572; implicitHeight: 272 }

        AbyssSurfaceController {
            id: topCombLiquid
            outputName: "TEST-COMB"
            outputWidth: 1920
            outputHeight: 1200
            edgeInsets: ({ left: 10, right: 10, top: 44, bottom: 10 })
        }
        Item { id: topCombCanvas; width: 1920; height: 1200 }

        AbyssBodyHost {
            id: topNeighbor
            parent: topCombCanvas; anchors.fill: parent; controller: topCombLiquid
            identity: "styledPopup0"; edge: "top"
            along: 24; span: 430; depth: 420; padding: 14
            edgeInsets: topCombLiquid.edgeInsets
            placementPriority: 0
            placementCanShiftLaterally: false
            vacancyExpandHorizontal: true; vacancyExpandVertical: true
            stackPolicy: "pyramid"; externalProgress: 1
            embeddedItem: pass1bNeighborContent
            animatePresentation: false; animatePlacementChanges: false
            stableContentSize: true; open: false
        }
        AbyssBodyHost {
            id: topOwner
            parent: topCombCanvas; anchors.fill: parent; controller: topCombLiquid
            identity: "styledPopup1"; edge: "top"
            along: 478; span: 380; depth: 300; padding: 14
            edgeInsets: topCombLiquid.edgeInsets
            placementPriority: 1
            placementIntent: "explicit"
            placementCanShiftLaterally: false
            vacancyExpandHorizontal: true; vacancyExpandVertical: true
            stackPolicy: "pyramid"; externalProgress: 1
            property bool semOpen: false
            semanticOpenOverride: semOpen
            embeddedItem: pass1bOwnerContent
            animatePresentation: false; animatePlacementChanges: false
            stableContentSize: true; open: false
        }
        AbyssBodyHost {
            id: topDeeper
            parent: topCombCanvas; anchors.fill: parent; controller: topCombLiquid
            identity: "styledPopup2"; edge: "top"
            along: 400; span: 600; depth: 300; padding: 14
            edgeInsets: topCombLiquid.edgeInsets
            placementPriority: 0
            placementCanShiftLaterally: false
            vacancyExpandHorizontal: true; vacancyExpandVertical: true
            stackPolicy: "pyramid"; externalProgress: 1
            embeddedItem: pass1bDeeperContent
            animatePresentation: false; animatePlacementChanges: false
            stableContentSize: true; open: false
        }

        // 5. Embedded OverviewNiriWidget tangent spacing distribution check (preserving 16:10 thumbnail aspect)
        Item { id: ovPanelWin; property var screen: ({ name: "TEST-MT" }); width: 1920; height: 1200 }
        OverviewNiriWidget {
            id: ovBenchH
            panelWindow: ovPanelWin
            embeddedSurface: true
            verticalLayout: false
            presentationActive: false
            width: implicitWidth
            height: implicitHeight
        }
        OverviewNiriWidget {
            id: ovBenchV
            panelWindow: ovPanelWin
            embeddedSurface: true
            verticalLayout: true
            presentationActive: false
            width: implicitWidth
            height: implicitHeight
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function run() {
            try {
                GlobalStates.deferredPanelsReady = true

                // A. Live SS7 topology + close-frame weld retention
                resourcesHost.open = true
                wait(30)
                calendarHost.semOpen = true
                calendarHost.open = true
                wait(40)
                root.check(calendarHost.placement.inward === 0, "Calendar stays outer")
                root.check(resourcesHost.placement.inward > 0, "Resources stacks inward behind Calendar")
                root.check(calendarHost.placement.vacancyBorrowed === true, "Calendar borrows upward in live QML")
                root.check(calendarHost.placement.vacancyDirection === "top", "Calendar vacancyDirection === top")
                root.check(calendarHost.contentParent.height > 612, "Calendar contentParent expanded vertically")
                root.check(calendarHost.effectiveJoinedEdges.includes("top"), "Calendar welded to top screen edge")
                root.check(calendarHost.record.surface.y === -50, "Calendar welded surface.y === -50")

                // Close Calendar (semantic close while externalProgress stays 0.85 mid-close) -> weld MUST NOT snap off!
                calendarHost.externalProgress = 0.85
                calendarHost.semOpen = false
                wait(20)
                root.check(calendarHost.pyramidClosing === true, "Calendar entered pyramidClosing")
                root.check(calendarHost.visualPlacement?.vacancyBorrowed === true,
                    "Close-frame placement preserved vacancyBorrowed via clonePlacement")
                root.check(calendarHost.effectiveJoinedEdges.includes("top"),
                    "Close-frame retained top borrowed weld instead of snapping off")
                root.check(calendarHost.record.surface.y === -50,
                    "Close-frame kept surface.y === -50, got " + calendarHost.record.surface.y)

                calendarHost.externalProgress = 0
                calendarHost.open = false
                resourcesHost.open = false
                wait(30)

                // B. Non-elastic Workspaces NEVER borrows even when deeper peer is taller
                resourcesHost.along = 24
                resourcesHost.span = 960
                resourcesHost.open = true
                wait(20)
                wsHost.open = true
                wait(40)
                root.check(wsHost.placement.vacancyBorrowed !== true, "Non-elastic Workspaces must never borrow")
                wsHost.open = false
                resourcesHost.open = false
                wait(30)

                // C. Dual-edge corner weld: configured joinedEdge="top" + borrowed "bottom" -> BOTH welded, primary preserved!
                dualInner.open = true
                wait(20)
                dualOuter.open = true
                wait(40)
                root.check(dualOuter.placement.vacancyBorrowed === true, "dualOuter borrowed downward")
                root.check(dualOuter.placement.vacancyDirection === "bottom", "dualOuter direction === bottom")
                root.check(dualOuter.effectiveJoinedEdges.length === 2
                    && dualOuter.effectiveJoinedEdges.includes("top")
                    && dualOuter.effectiveJoinedEdges.includes("bottom"),
                    "dualOuter welded BOTH top and bottom, got " + JSON.stringify(dualOuter.effectiveJoinedEdges))
                root.check(dualOuter.appliedJoinedEdge === "top",
                    "dualOuter preserved primary configured joinedEdge='top', got '" + dualOuter.appliedJoinedEdge + "'")
                root.check(dualOuter.record.surface.y === -50, "dualOuter welded top surface.y === -50")
                root.check(dualOuter.record.surface.y + dualOuter.record.surface.height === 1130,
                    "dualOuter welded bottom to 1130, got " + (dualOuter.record.surface.y + dualOuter.record.surface.height))
                root.check(dualOuter.connectionRects.length > 0, "dualOuter generated shoulder connectionRects")
                dualOuter.open = false
                dualInner.open = false
                wait(30)

                // D. Popup internal elasticity verification
                // D1: ClockCalendarContent horizontal width expansion
                const calBaseW = calWidget.implicitWidth
                calWidget.width = calBaseW + 180
                wait(20)
                const calHost = calWidget.children[0]
                const calEvents = calHost.children[0]
                const calDiv = calHost.children[1]
                const calMonth = calHost.children[2]
                root.check(calEvents.width > calWidget.paneWidth + 150,
                    "ClockCalendarContent horizontal eventsPane absorbed extra width: " + calEvents.width)
                root.check(Math.abs(calDiv.x - (calEvents.width + 12)) < 0.5, "ClockCalendarContent divider tracks eventsPane")
                root.check(Math.abs(calMonth.x - (calEvents.width + 25)) < 0.5, "ClockCalendarContent monthViewHost tracks eventsPane")

                // D2: BarMediaPopup EqualizerPanel expands while standalone EqualizerPanel stays fixed
                const barBaseH = barMedia.implicitHeight
                barMedia.height = barBaseH + 180
                wait(20)
                const barCol = barMedia.children[0]
                let barEq = null
                for (let i = 0; i < barCol.children.length; ++i) {
                    if (barCol.children[i].fillGraphHeight !== undefined) { barEq = barCol.children[i]; break }
                }
                root.check(barEq !== null && barEq.fillGraphHeight === true, "BarMediaPopup opts EqualizerPanel into fillGraphHeight")
                root.check(barEq.height > 250, "BarMediaPopup EqualizerPanel stretched vertically: " + barEq.height)
                const barEqCol = barEq.children[barEq.children.length - 1]
                const barGraphFrame = barEqCol.children[2]
                const barPresetRow = barEqCol.children[3]
                root.check(barGraphFrame.height > 200, "BarMediaPopup EQ graphFrame stretched: " + barGraphFrame.height)
                root.check(barPresetRow.y + barPresetRow.height <= barEq.height + 0.5,
                    "BarMediaPopup expanded preset RowLayout stays inside EqualizerPanel: bottom="
                    + (barPresetRow.y + barPresetRow.height) + " eqH=" + barEq.height)
                const standEqCol = standaloneEq.children[standaloneEq.children.length - 1]
                const standGraphFrame = standEqCol.children[2]
                root.check(standaloneEq.fillGraphHeight === false, "Standalone EqualizerPanel defaults fillGraphHeight=false")
                root.check(Math.abs(standGraphFrame.height - 112) < 1,
                    "Standalone compact EqualizerPanel keeps fixed 112px graph height, got " + standGraphFrame.height)

                // D2b: EqualizerPanel resting, tight compressed, and expanded preset-strip non-clipping
                const tightEqCol = tightEq.children[tightEq.children.length - 1]
                const tightGraph = tightEqCol.children[2]
                const tightPresets = tightEqCol.children[3]
                const restShellH = 150 + 6 + (tightEq.showTransportStatus ? 184 : 154)
                const tightShellH = restShellH - 41
                const tallShellH = restShellH + 130

                eqWin.implicitHeight = restShellH; eqShellBox.height = restShellH
                wait(40)
                root.check(tightGraph.height >= 112 && tightGraph.height <= 122,
                    "EqualizerPanel at resting height keeps >= 112px graph, got " + tightGraph.height)
                root.check(tightPresets.y + tightPresets.height <= tightEq.height + 0.5,
                    "EqualizerPanel at resting height keeps preset RowLayout unclipped")

                eqWin.implicitHeight = tightShellH; eqShellBox.height = tightShellH
                wait(40)
                root.check(tightGraph.height >= 72 && tightGraph.height < 112,
                    "EqualizerPanel at compressed height yields graphFrame >= 72px, got " + tightGraph.height)
                root.check(tightPresets.y + tightPresets.height <= tightEq.height + 0.5,
                    "EqualizerPanel at compressed height keeps preset RowLayout unclipped: bottom="
                    + (tightPresets.y + tightPresets.height) + " eqH=" + tightEq.height)

                eqWin.implicitHeight = tallShellH; eqShellBox.height = tallShellH
                wait(40)
                root.check(tightGraph.height > 200,
                    "EqualizerPanel at expanded height grows graphFrame > 200px, got " + tightGraph.height)
                root.check(tightPresets.y + tightPresets.height <= tightEq.height + 0.5,
                    "EqualizerPanel at expanded height keeps preset RowLayout anchored inside bottom")

                // D3: BatteryHealthHistoryCard sparkline stretches vertically when taller
                const histCol = histCard.children[1]
                const sparkWrap = histCol.children[2]
                root.check(sparkWrap.height > 100, "BatteryHealthHistoryCard sparkline expanded to fill card: " + sparkWrap.height)

                // D4: NotificationCenterPopup _effectiveContentHeight expands beyond requestedPopupHeight
                notifEmbedHost.height = 780
                wait(20)
                root.check(notifPopup._effectiveContentHeight >= 779,
                    "NotificationCenterPopup _effectiveContentHeight uncapped for expanded height, got " + notifPopup._effectiveContentHeight)

                // D5: ResourcesPopup horizontal & vertical expansion
                resEmbedHost.width = 520
                wait(20)
                const resGrid = resPopup.contentItem.children[0]
                const fanSec = resPopup.contentItem.children[2]
                root.check(resGrid.width >= 518, "ResourcesPopup horizontal GridLayout fills expanded width: " + resGrid.width)
                root.check(fanSec.width >= 518, "ResourcesPopup fanCompactSection fills expanded width: " + fanSec.width)

                const resVGrid = resPopupVertical.contentItem.children[0]
                const resVDiv = resPopupVertical.contentItem.children[1]
                const resVFan = resPopupVertical.contentItem.children[2]
                root.check(Math.abs(resVGrid.y) < 1, "ResourcesPopup vertical grid stays top-anchored at y=0, got " + resVGrid.y)
                root.check(resVGrid.height >= 550, "ResourcesPopup vertical grid absorbs extra height cleanly: " + resVGrid.height)
                root.check(Math.abs(resVFan.y - (resVDiv.y + resVDiv.height) - 9) <= 2,
                    "ResourcesPopup vertical fan divider stays attached directly above fanCompactSection, gap=" + (resVFan.y - resVDiv.y))
                root.check(Math.abs((resVFan.y + resVFan.height) - 700) <= 2,
                    "ResourcesPopup vertical fanCompactSection stays bottom-anchored, bottom=" + (resVFan.y + resVFan.height))

                // E. Live AbyssBodyHost Pass 1A + 1B combined + close-frame vacancyDepthDelta retention
                topNeighbor.open = true
                topDeeper.open = true
                wait(30)
                topOwner.semOpen = true
                topOwner.open = true
                wait(40)
                root.check(topOwner.placement.vacancyBorrowed === true, "topOwner combined Pass 1A+1B borrowed")
                root.check(topOwner.placement.span > 500, "topOwner expanded right in Pass 1A: " + topOwner.placement.span)
                root.check(topOwner.placement.depth >= 419, "topOwner expanded depth in Pass 1B: " + topOwner.placement.depth)
                root.check(topOwner.placement.vacancyDepthDelta >= 119, "topOwner recorded vacancyDepthDelta: " + topOwner.placement.vacancyDepthDelta)
                root.check(topOwner.contentParent.width > 480 && topOwner.contentParent.height > 390,
                    "topOwner contentParent expanded on BOTH axes: " + topOwner.contentParent.width + "x" + topOwner.contentParent.height)
                topOwner.semOpen = false
                wait(20)
                root.check(topOwner.visualPlacement?.vacancyDepthDelta >= 119,
                    "Close-frame preserved vacancyDepthDelta via clonePlacement")
                topOwner.open = false
                topDeeper.open = false
                topNeighbor.open = false
                wait(30)

                // F. OverviewNiriWidget tangent spacing distribution preserves 16:10 aspect ratio
                Config.options.overview.rows = 1
                Config.options.overview.columns = 5
                wait(40)
                const baseOvW = ovBenchH.implicitWidth
                const baseRatioH = ovBenchH.workspaceImplicitWidth / ovBenchH.workspaceImplicitHeight
                ovBenchH.width = baseOvW
                wait(20)
                root.check(Math.abs(ovBenchH.effectiveColumnSpacing - ovBenchH.workspaceSpacing) < 0.01,
                    "Overview horizontal at resting width keeps exact workspaceSpacing")
                ovBenchH.width = baseOvW + 200
                wait(20)
                const stretchedRatioH = ovBenchH.workspaceImplicitWidth / ovBenchH.workspaceImplicitHeight
                root.check(Math.abs(stretchedRatioH - baseRatioH) < 0.001,
                    "Overview horizontal preserves exact thumbnail aspect ratio when stretched tangentially")
                root.check(ovBenchH.effectiveColumnSpacing > ovBenchH.workspaceSpacing
                    && ovBenchH.effectiveColumnSpacing <= ovBenchH.workspaceSpacing + 28.01,
                    "Overview horizontal distributes extra space up to +28px per gap: " + ovBenchH.effectiveColumnSpacing)

                const baseOvV = ovBenchV.implicitHeight
                ovBenchV.height = baseOvV + 200
                wait(20)
                const stretchedRatioV = ovBenchV.workspaceImplicitWidth / ovBenchV.workspaceImplicitHeight
                root.check(Math.abs(stretchedRatioV - baseRatioH) < 0.001,
                    "Overview vertical preserves exact thumbnail aspect ratio when stretched tangentially")
                root.check(ovBenchV.effectiveRowSpacing > ovBenchV.workspaceSpacing
                    && ovBenchV.effectiveRowSpacing <= ovBenchV.workspaceSpacing + 28.01,
                    "Overview vertical distributes extra space up to +28px per gap: " + ovBenchV.effectiveRowSpacing)

                console.info("MULTITIER_RUNTIME_PASS", "checks=" + root.checks)
            } catch (err) {
                console.error("MULTITIER_RUNTIME_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 80
        running: true
        repeat: false
        onTriggered: tc.run()
    }
}
'''


def test_quickshell_runtime() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-vacancy-multitier-") as tmp:
        folder = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(QML_RUNTIME_HARNESS, encoding="utf-8")

        env = os.environ.copy()
        for key in ("WAYLAND_DISPLAY", "DISPLAY", "QT_QUICK_BACKEND", "QS_CONFIG_NAME", "QS_CONFIG_PATH"):
            env.pop(key, None)
        env["QT_QPA_PLATFORM"] = "offscreen"
        env["XDG_CONFIG_HOME"] = str(folder / "config")
        env["XDG_STATE_HOME"] = str(folder / "state")
        env["XDG_CACHE_HOME"] = str(folder / "cache")
        env["XDG_DATA_HOME"] = "/nonexistent"
        env["XDG_DATA_DIRS"] = "/nonexistent"
        cfg_dir = folder / "config/alis"
        cfg_dir.mkdir(parents=True, exist_ok=True)
        data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        data["abyss"]["companion"]["enabled"] = False
        (cfg_dir / "config.json").write_text(json.dumps(data), encoding="utf-8")

        with private_wayland(folder) as wl_env:
            run_env = dict(wl_env)
            run_env.pop("QT_QUICK_BACKEND", None)
            run_env["XDG_CONFIG_HOME"] = str(folder / "config")
            run_env["XDG_STATE_HOME"] = str(folder / "state")
            run_env["XDG_CACHE_HOME"] = str(folder / "cache")
            run_env["XDG_DATA_HOME"] = "/nonexistent"
            run_env["XDG_DATA_DIRS"] = "/nonexistent"
            res = run_qs(folder, run_env, timeout=25)
        out = (res.stdout or "") + "\n" + (res.stderr or "")
        if res.returncode != 0 or "MULTITIER_RUNTIME_PASS" not in out:
            print(out, file=sys.stderr)
            raise SystemExit(1)
        for bad in ("MULTITIER_RUNTIME_FAIL", "TypeError:", "ReferenceError:", "Binding loop", "Unable to assign", "Failed to load configuration"):
            if bad in out:
                print(out, file=sys.stderr)
                raise SystemExit(1)
        for line in out.splitlines():
            if "MULTITIER_RUNTIME_PASS" in line:
                print(line.strip())


if __name__ == "__main__":
    test_js_topologies_and_edge_cases()
    test_quickshell_runtime()
    print("PASS: Unified multi-tier Abyss vacancy borrowing & popup elasticity (SS1-SS12 + runtime)")
