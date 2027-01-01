#!/usr/bin/env python3
"""100% silent zero-focus verification for multi-anchor mixed auto-hide group slide reveals:
1. Detached linear groups with 2+ non-autoHide anchors bracketing auto-hide modules
   (including the exact user topology: outer wing + Workspaces(F) + Clock(A) + Weather(A) + Timer(F)):
   - Must expand separate sliding pill segments outward from each anchor run instead of
     instantly bridging the gap and fading middle modules in place.
   - Middle auto-hide modules must stay clipped to their anchor's expanding pill segment
     (_mixedIslandClipActive === true, _mixedIslandCoverFraction < 0.90 mid-flight) and
     merge seamlessly into one unified pill once the growing caps touch.
   - Closing (unhover) and Edit Desktop enter/exit must symmetrically split & retract.
2. Analogous mixed topologies across all 4 edges (top, bottom, left, right) and all 4
   corners (topLeft, topRight, bottomLeft, bottomRight):
   - Single middle auto-hide module between 2 anchors (both balanced with outer wing and bare).
   - 3+ non-contiguous anchors with multiple gaps and partial/asymmetric reveal progress.
   - Contiguous multi-member anchor clusters bracketing gaps.
   - Signal-only peer wake (Cava/Timer) while hover peers are already settled open.
   - All-autoHide group with 2 active signal anchors bracketing hover auto-hide peers.
   - Closing tick-0 asymmetry (revealed=false prevents stale progress=1 from acting as anchor).
   - Detached corner-wrap groups (anchors on corner + far arm, anchors on both arms across
     auto-hide corner, single far-arm anchor 2-stage bend with zero floating mid-air V-leg,
     and disconnected hidden signal-only arm gap).
   - Attached Screen Edge bracketed mixed groups (pure Screen Edge slide, zero fade).
   - Power Saver pure-fade compliance and single-anchor group zero-regression parity.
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


def verify_js_topologies() -> None:
    layout_js = (ROOT / "modules/abyss/looks/AbyssLayout.js").read_text(encoding="utf-8")
    js_prog = (
        re.sub(r"^\.pragma\s+library\s*$", "", layout_js, flags=re.M)
        + r"""
const assert = require('node:assert/strict');

const baseOpts = {
    editing: false,
    gap: 8,
    edgeThicknesses: { top: 0, right: 0, bottom: 0, left: 0 },
    edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
};

function makeRecs(placements, extraOpts = {}) {
    const opts = Object.assign({}, baseOpts, { editing: true }, extraOpts);
    return geometry(normalize(placements, 'top'), 1920, 1080, opts, 1);
}

// 1. Exact video topology: [util(A), media(A), ws(F), clock(A), weather(A), timer(F)]
{
    const placements = [
        { id: 'util', kind: 'utilButtons', edge: 'top', position: 0.40, alignment: 'center', detached: true, autoHide: true, groupId: 'g-vid' },
        { id: 'media', kind: 'media', edge: 'top', position: 0.44, alignment: 'center', detached: true, autoHide: true, groupId: 'g-vid' },
        { id: 'ws', kind: 'workspaces', edge: 'top', position: 0.48, alignment: 'center', detached: true, autoHide: false, groupId: 'g-vid' },
        { id: 'clk', kind: 'clock', edge: 'top', position: 0.52, alignment: 'center', detached: true, autoHide: true, groupId: 'g-vid' },
        { id: 'wea', kind: 'weather', edge: 'top', position: 0.56, alignment: 'center', detached: true, autoHide: true, groupId: 'g-vid' },
        { id: 'tmr', kind: 'timer', edge: 'top', position: 0.60, alignment: 'center', detached: true, autoHide: false, groupId: 'g-vid' },
    ];
    const recs = makeRecs(placements);
    const wsRec = recs.find(r => r.id === 'ws');
    const tmrRec = recs.find(r => r.id === 'tmr');
    const clkRec = recs.find(r => r.id === 'clk');
    const weaRec = recs.find(r => r.id === 'wea');
    assert.ok(wsRec && tmrRec && clkRec && weaRec, 'video topology records missing');

    const staticGrps = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }));
    assert.equal(staticGrps.length, 1, 'static video group must be 1 group');
    const staticKey = staticGrps[0].stableKey;

    // Idle (p=0): ws and tmr separated by hidden clk+wea -> 0 joined groups
    const idleGrps = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { util: 0, media: 0, clk: 0, wea: 0 },
        autoHideRevealedById: {},
    }));
    assert.equal(idleGrps.length, 0, 'idle separated anchors must emit 0 joined groups');

    // Frame 1 (p=0.02): MUST emit 2 disjoint expanding segments, NOT 1 bridged pill!
    const startGrps = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { util: 0.02, media: 0.02, clk: 0.02, wea: 0.02 },
        autoHideRevealedById: { util: true, media: true, clk: true, wea: true },
    }));
    assert.equal(startGrps.length, 2, `tick-1 bracketed group must emit 2 expanding segments, got ${startGrps.length}`);
    const s0 = startGrps[0], s1 = startGrps[1];
    assert.equal(s0.stableKey, staticKey, 'primary segment keeps base stableKey');
    assert.equal(s0.clusterStableKey, staticKey);
    assert.equal(s1.clusterStableKey, staticKey);
    assert.notEqual(s1.stableKey, staticKey, 'secondary segment must have distinct stableKey');
    assert.equal(s0.mixedReveal, true);
    assert.equal(s1.mixedReveal, true);
    assert.ok(s0.memberIds.includes('ws') && s0.memberIds.includes('clk'), 'seg0 must own ws + clk');
    assert.ok(s1.memberIds.includes('tmr') && s1.memberIds.includes('wea'), 'seg1 must own wea + tmr');
    const startGap = s1.x - (s0.x + s0.width);
    assert.ok(startGap > 40, `tick-1 must preserve clear gap between growing anchors, got ${startGap}`);
    // Neither clk nor wea should be fully covered on frame 1!
    const clkOverlapStart = Math.max(0, Math.min(clkRec.content.x + clkRec.content.width, s0.x + s0.width) - Math.max(clkRec.content.x, s0.x));
    const weaOverlapStart = Math.max(0, Math.min(weaRec.content.x + weaRec.content.width, s1.x + s1.width) - Math.max(weaRec.content.x, s1.x));
    assert.ok(clkOverlapStart / clkRec.content.width < 0.25, `clk must not be covered at p=0.02: frac=${clkOverlapStart / clkRec.content.width}`);
    assert.ok(weaOverlapStart / weaRec.content.width < 0.35, `wea must not be covered at p=0.02: frac=${weaOverlapStart / weaRec.content.width}`);

    // Monotonic slide progression across p = 0.10 .. 0.85
    let prevLeft = s0.x;
    let prevRight0 = s0.x + s0.width;
    let prevLeft1 = s1.x;
    let prevGap = startGap;
    for (const p of [0.15, 0.35, 0.55, 0.75, 0.88]) {
        const gs = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
            revealProgressById: { util: p, media: p, clk: p, wea: p },
            autoHideRevealedById: { util: true, media: true, clk: true, wea: true },
        }));
        assert.equal(gs.length, 2, `at p=${p} must still have 2 separate growing segments`);
        const g0 = gs[0], g1 = gs[1];
        const gap = g1.x - (g0.x + g0.width);
        assert.ok(g0.x < prevLeft - 1, `seg0 left wing must expand leftward at p=${p}`);
        assert.ok(g0.x + g0.width > prevRight0 + 1, `seg0 right edge must slide rightward across clk at p=${p}`);
        assert.ok(g1.x < prevLeft1 - 1, `seg1 left edge must slide leftward across wea at p=${p}`);
        assert.ok(gap > 0 && gap < prevGap - 1, `gap must shrink monotonically at p=${p}: prev=${prevGap} cur=${gap}`);
        prevLeft = g0.x;
        prevRight0 = g0.x + g0.width;
        prevLeft1 = g1.x;
        prevGap = gap;
    }

    // Full reveal (p=1.0): merges cleanly into 1 unified pill with base stableKey
    const fullGrps = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { util: 1, media: 1, clk: 1, wea: 1 },
        autoHideRevealedById: { util: true, media: true, clk: true, wea: true },
    }));
    assert.equal(fullGrps.length, 1, 'full reveal must merge into 1 unified pill');
    assert.equal(fullGrps[0].stableKey, staticKey);
    assert.equal(fullGrps[0].mixedReveal, false);
    assert.equal(fullGrps[0].memberIds.length, 6);
    assert.ok(Math.abs(fullGrps[0].x - staticGrps[0].x) < 0.5 && Math.abs(fullGrps[0].width - staticGrps[0].width) < 0.5);
}

// 2. Single middle auto-hide module between 2 anchors (bare: [ws(F), clk(A), tmr(F)])
{
    const recs = makeRecs([
        { id: 'ws', kind: 'workspaces', edge: 'top', position: 0.46, alignment: 'center', detached: true, autoHide: false, groupId: 'g-1mid' },
        { id: 'clk', kind: 'clock', edge: 'top', position: 0.50, alignment: 'center', detached: true, autoHide: true, groupId: 'g-1mid' },
        { id: 'tmr', kind: 'timer', edge: 'top', position: 0.54, alignment: 'center', detached: true, autoHide: false, groupId: 'g-1mid' },
    ]);
    const tmrRec = recs.find(r => r.id === 'tmr');
    const tmrSoloLeft = tmrRec.content.x - (tmrRec.soloPadStart || 0);
    const p10 = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { clk: 0.10 }, autoHideRevealedById: { clk: true },
    }));
    const p50 = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { clk: 0.50 }, autoHideRevealedById: { clk: true },
    }));
    const p100 = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { clk: 1.0 }, autoHideRevealedById: { clk: true },
    }));
    assert.equal(p10.length, 1);
    assert.deepEqual(p10[0].memberIds, ['ws', 'clk'], 'bare 1-middle gap expands from ws while tmr stays solo until contact');
    assert.ok(p10[0].x + p10[0].width < tmrSoloLeft - 10, 'must not bridge to tmr at p=0.10');
    assert.ok(p50[0].width > p10[0].width + 10 && p50[0].x + p50[0].width < tmrSoloLeft - 5, 'must slide progressively at p=0.50');
    assert.equal(p100.length, 1);
    assert.equal(p100[0].memberIds.length, 3, 'merges all 3 members at p=1.0');
}

// 3. Load-balanced 1-module gap + heavy outer wing: [util(A), media(A), ws(F), clk(A), tmr(F)]
{
    const recs = makeRecs([
        { id: 'util', kind: 'utilButtons', edge: 'top', position: 0.42, alignment: 'center', detached: true, autoHide: true, groupId: 'g-bal' },
        { id: 'media', kind: 'media', edge: 'top', position: 0.46, alignment: 'center', detached: true, autoHide: true, groupId: 'g-bal' },
        { id: 'ws', kind: 'workspaces', edge: 'top', position: 0.50, alignment: 'center', detached: true, autoHide: false, groupId: 'g-bal' },
        { id: 'clk', kind: 'clock', edge: 'top', position: 0.54, alignment: 'center', detached: true, autoHide: true, groupId: 'g-bal' },
        { id: 'tmr', kind: 'timer', edge: 'top', position: 0.58, alignment: 'center', detached: true, autoHide: false, groupId: 'g-bal' },
    ]);
    const p30 = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { util: 0.30, media: 0.30, clk: 0.30 },
        autoHideRevealedById: { util: true, media: true, clk: true },
    }));
    assert.equal(p30.length, 2, 'load balancing must give clk to tmr so BOTH anchors expand simultaneously');
    assert.ok(p30[0].memberIds.includes('ws') && !p30[0].memberIds.includes('clk'));
    assert.ok(p30[1].memberIds.includes('tmr') && p30[1].memberIds.includes('clk'));
    assert.ok(p30[1].x - (p30[0].x + p30[0].width) > 10, 'disjoint segments mid-flight');
}

// 4. 3 anchors + 2 gaps (symmetric + partial merge): [ws(F), clk(A), bat(F), wea(A), tmr(F)]
{
    const recs = makeRecs([
        { id: 'ws', kind: 'workspaces', edge: 'top', position: 0.42, alignment: 'center', detached: true, autoHide: false, groupId: 'g-3a' },
        { id: 'clk', kind: 'clock', edge: 'top', position: 0.46, alignment: 'center', detached: true, autoHide: true, groupId: 'g-3a' },
        { id: 'bat', kind: 'battery', edge: 'top', position: 0.50, alignment: 'center', detached: true, autoHide: false, groupId: 'g-3a' },
        { id: 'wea', kind: 'weather', edge: 'top', position: 0.54, alignment: 'center', detached: true, autoHide: true, groupId: 'g-3a' },
        { id: 'tmr', kind: 'timer', edge: 'top', position: 0.58, alignment: 'center', detached: true, autoHide: false, groupId: 'g-3a' },
    ]);
    const p30 = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { clk: 0.30, wea: 0.30 }, autoHideRevealedById: { clk: true, wea: true },
    }));
    assert.equal(p30.length, 2, '3-anchor symmetric 1-mod gaps: outer anchors expand inward symmetrically while center bat stays solo');
    assert.deepEqual(p30[0].memberIds, ['ws', 'clk']);
    assert.deepEqual(p30[1].memberIds, ['wea', 'tmr']);
    // Partial merge: clk=1.0 merges ws+clk+bat while wea=0.3 stays separate with tmr
    const partial = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { clk: 1.0, wea: 0.30 }, autoHideRevealedById: { clk: true, wea: true },
    }));
    assert.equal(partial.length, 2, 'partial merge keeps merged left run + growing right segment');
    assert.deepEqual(partial[0].memberIds, ['ws', 'clk', 'bat']);
    assert.deepEqual(partial[1].memberIds, ['wea', 'tmr']);
}

// 5. Multi-module contiguous anchor clusters bracketing gap: [distro(F), ws(F), clk(A), wea(A), bat(F), tmr(F)]
{
    const recs = makeRecs([
        { id: 'dis', kind: 'distroIcon', edge: 'top', position: 0.40, alignment: 'center', detached: true, autoHide: false, groupId: 'g-clus' },
        { id: 'ws', kind: 'workspaces', edge: 'top', position: 0.44, alignment: 'center', detached: true, autoHide: false, groupId: 'g-clus' },
        { id: 'clk', kind: 'clock', edge: 'top', position: 0.48, alignment: 'center', detached: true, autoHide: true, groupId: 'g-clus' },
        { id: 'wea', kind: 'weather', edge: 'top', position: 0.52, alignment: 'center', detached: true, autoHide: true, groupId: 'g-clus' },
        { id: 'bat', kind: 'battery', edge: 'top', position: 0.56, alignment: 'center', detached: true, autoHide: false, groupId: 'g-clus' },
        { id: 'tmr', kind: 'timer', edge: 'top', position: 0.60, alignment: 'center', detached: true, autoHide: false, groupId: 'g-clus' },
    ]);
    const idle = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { clk: 0, wea: 0 }, autoHideRevealedById: {},
    }));
    assert.equal(idle.length, 2, 'two contiguous 2-anchor clusters emit 2 idle groups');
    const mid = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { clk: 0.40, wea: 0.40 }, autoHideRevealedById: { clk: true, wea: true },
    }));
    assert.equal(mid.length, 2);
    assert.deepEqual(mid[0].memberIds, ['dis', 'ws', 'clk']);
    assert.deepEqual(mid[1].memberIds, ['wea', 'bat', 'tmr']);
    assert.ok(mid[1].x - (mid[0].x + mid[0].width) > 10, 'gap remains between expanding anchor clusters');
}

// 6. All 4 edges (top, bottom, left, right): vertical left/right & bottom bracketed mixed groups
for (const edge of ['bottom', 'left', 'right']) {
    const horiz = edge === 'top' || edge === 'bottom';
    const recs = makeRecs([
        { id: 'f1', kind: 'workspaces', edge, position: 0.44, alignment: 'center', detached: true, autoHide: false, groupId: 'g-' + edge },
        { id: 'a1', kind: 'clock', edge, position: 0.48, alignment: 'center', detached: true, autoHide: true, groupId: 'g-' + edge },
        { id: 'a2', kind: 'weather', edge, position: 0.52, alignment: 'center', detached: true, autoHide: true, groupId: 'g-' + edge },
        { id: 'f2', kind: 'battery', edge, position: 0.56, alignment: 'center', detached: true, autoHide: false, groupId: 'g-' + edge },
    ]);
    const stEdge = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }));
    assert.equal(stEdge.length, 1, `${edge}: static fixture must form 1 group`);
    assert.equal(stEdge[0].memberIds.length, 4, `${edge}: static fixture must include all 4 members`);
    const gStart = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { a1: 0.05, a2: 0.05 }, autoHideRevealedById: { a1: true, a2: true },
    }));
    const gMid = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { a1: 0.50, a2: 0.50 }, autoHideRevealedById: { a1: true, a2: true },
    }));
    const gFull = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { a1: 1.0, a2: 1.0 }, autoHideRevealedById: { a1: true, a2: true },
    }));
    assert.equal(gStart.length, 2, `${edge}: p=0.05 must have 2 separate segments`);
    assert.equal(gMid.length, 2, `${edge}: p=0.50 must have 2 separate segments`);
    const gapStart = horiz ? (gStart[1].x - (gStart[0].x + gStart[0].width)) : (gStart[1].y - (gStart[0].y + gStart[0].height));
    const gapMid = horiz ? (gMid[1].x - (gMid[0].x + gMid[0].width)) : (gMid[1].y - (gMid[0].y + gMid[0].height));
    assert.ok(gapStart > 20 && gapMid > 5 && gapMid < gapStart - 5, `${edge}: gap must shrink smoothly (${gapStart} -> ${gapMid})`);
    assert.equal(gFull.length, 1, `${edge}: p=1.0 must merge into 1 pill`);
}

// 7. Signal-only peer (cava) waking while hover peer (clk) is already settled open
{
    const recs = makeRecs([
        { id: 'f1', kind: 'workspaces', edge: 'top', position: 0.44, alignment: 'center', detached: true, autoHide: false, groupId: 'g-sig' },
        { id: 'clk', kind: 'clock', edge: 'top', position: 0.48, alignment: 'center', detached: true, autoHide: true, groupId: 'g-sig' },
        { id: 'cav', kind: 'cava', edge: 'top', position: 0.52, alignment: 'center', detached: true, autoHide: true, groupId: 'g-sig', settings: { width: 80 } },
        { id: 'f2', kind: 'battery', edge: 'top', position: 0.56, alignment: 'center', detached: true, autoHide: false, groupId: 'g-sig' },
    ]);
    assert.equal(detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }))[0]?.memberIds.length, 4);
    const clkRec = recs.find(r => r.id === 'clk');
    const wakeMid = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { clk: 1.0, cav: 0.25 },
        autoHideRevealedById: { clk: true, cav: true },
    }));
    assert.equal(wakeMid.length, 2, 'solid [f1, clk] anchor run + expanding [cav, f2] segment');
    const solidSeg = wakeMid[0], cavSeg = wakeMid[1];
    assert.deepEqual(solidSeg.memberIds, ['f1', 'clk']);
    assert.equal(solidSeg.mixedReveal, false, 'already-settled [f1, clk] stays rock-solid');
    assert.ok(solidSeg.x <= clkRec.content.x + 0.5 && solidSeg.x + solidSeg.width >= clkRec.content.x + clkRec.content.width - 0.5,
        'already-open clk must stay 100% covered while cava wakes');
    assert.deepEqual(cavSeg.memberIds, ['cav', 'f2']);
    assert.equal(cavSeg.mixedReveal, true, 'waking cava slides out from f2');
    assert.ok(cavSeg.x - (solidSeg.x + solidSeg.width) > 10, 'must maintain clear gap while cava is at 0.25');
}

// 8. All-autoHide group with 2 active signal anchors (timer + cava at p=1) bracketing hover peers
{
    const recs = makeRecs([
        { id: 'tmr', kind: 'timer', edge: 'top', position: 0.44, alignment: 'center', detached: true, autoHide: true, groupId: 'g-all' },
        { id: 'clk', kind: 'clock', edge: 'top', position: 0.48, alignment: 'center', detached: true, autoHide: true, groupId: 'g-all' },
        { id: 'wea', kind: 'weather', edge: 'top', position: 0.52, alignment: 'center', detached: true, autoHide: true, groupId: 'g-all' },
        { id: 'cav', kind: 'cava', edge: 'top', position: 0.56, alignment: 'center', detached: true, autoHide: true, groupId: 'g-all', settings: { width: 80 } },
    ]);
    assert.equal(detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }))[0]?.memberIds.length, 4);
    const mid = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { tmr: 1.0, clk: 0.35, wea: 0.35, cav: 1.0 },
        autoHideRevealedById: { tmr: true, clk: true, wea: true, cav: true },
    }));
    assert.equal(mid.length, 2, '2 active signal anchors in all-autoHide group must expand 2 sliding segments');
    assert.equal(mid[0].mixedReveal, true);
    assert.equal(mid[1].mixedReveal, true);
    assert.ok(mid[1].x - (mid[0].x + mid[0].width) > 10);
}

// 9. Closing tick-0 asymmetry: clk still at p=1.0 but revealed=false must NOT act as anchor!
{
    const recs = makeRecs([
        { id: 'ws', kind: 'workspaces', edge: 'top', position: 0.44, alignment: 'center', detached: true, autoHide: false, groupId: 'g-cls' },
        { id: 'clk', kind: 'clock', edge: 'top', position: 0.48, alignment: 'center', detached: true, autoHide: true, groupId: 'g-cls' },
        { id: 'wea', kind: 'weather', edge: 'top', position: 0.52, alignment: 'center', detached: true, autoHide: true, groupId: 'g-cls' },
        { id: 'tmr', kind: 'timer', edge: 'top', position: 0.56, alignment: 'center', detached: true, autoHide: false, groupId: 'g-cls' },
    ]);
    assert.equal(detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }))[0]?.memberIds.length, 4);
    const closeTick = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { clk: 0.999, wea: 0.60 },
        autoHideRevealedById: {},
    }));
    assert.equal(closeTick.length, 2, 'closing with asymmetric progress must split cleanly into 2 segments');
    assert.ok(closeTick[1].x - (closeTick[0].x + closeTick[0].width) > 5);
}

// 10. Detached corner-wrap mixed topologies across ALL 4 corners
for (const cfg of [
    { corner: 'topLeft', hEdge: 'top', vEdge: 'left', cwPos: 0.04, hAlign: 'start', vAlign: 'start', hPos: [0.08, 0.14, 0.20], vPos: [0.14, 0.22] },
    { corner: 'topRight', hEdge: 'top', vEdge: 'right', cwPos: 0.96, hAlign: 'end', vAlign: 'start', hPos: [0.92, 0.86, 0.80], vPos: [0.14, 0.22] },
    { corner: 'bottomLeft', hEdge: 'bottom', vEdge: 'left', cwPos: 0.04, hAlign: 'start', vAlign: 'end', hPos: [0.08, 0.14, 0.20], vPos: [0.86, 0.78] },
    { corner: 'bottomRight', hEdge: 'bottom', vEdge: 'right', cwPos: 0.96, hAlign: 'end', vAlign: 'end', hPos: [0.92, 0.86, 0.80], vPos: [0.86, 0.78] },
]) {
    const gid = 'g-cw-' + cfg.corner;
    // CW-1: [cw(F), h0(A), h1(A), h2(F)]
    const recsH = makeRecs([
        { id: 'cw', kind: 'workspaces', edge: cfg.hEdge, position: cfg.cwPos, cornerWrap: true, wrapCorner: cfg.corner, detached: true, autoHide: false, groupId: gid },
        { id: 'h0', kind: 'clock', edge: cfg.hEdge, position: cfg.hPos[0], alignment: cfg.hAlign, detached: true, autoHide: true, groupId: gid },
        { id: 'h1', kind: 'weather', edge: cfg.hEdge, position: cfg.hPos[1], alignment: cfg.hAlign, detached: true, autoHide: true, groupId: gid },
        { id: 'h2', kind: 'battery', edge: cfg.hEdge, position: cfg.hPos[2], alignment: cfg.hAlign, detached: true, autoHide: false, groupId: gid },
    ]);
    assert.equal(detachedIslandGroups(recsH, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }))[0]?.memberIds.length, 4, `${cfg.corner} CW-1 static fixture`);
    const hMid = detachedIslandGroups(recsH, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { h0: 0.35, h1: 0.35 }, autoHideRevealedById: { h0: true, h1: true },
    }));
    const hFull = detachedIslandGroups(recsH, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { h0: 1.0, h1: 1.0 }, autoHideRevealedById: { h0: true, h1: true },
    }));
    assert.equal(hMid.length, 2, `${cfg.corner} CW-1 mid must emit 2 segments (L-bend + linear H-pill), got ${hMid.length}`);
    const cwSeg = hMid.find(g => g.cornerWrap === true);
    const linSeg = hMid.find(g => g.cornerWrap === false);
    assert.ok(cwSeg && linSeg, `${cfg.corner} CW-1 must have 1 cornerWrap + 1 linear segment`);
    const ce = cornerEdges(cfg.corner);
    const armGap = ce.hStart
        ? (linSeg.x - (cwSeg.x + cwSeg.width))
        : (cwSeg.x - (linSeg.x + linSeg.width));
    assert.ok(armGap > 10, `${cfg.corner} CW-1 must maintain positive gap mid-flight, got ${armGap}`);
    assert.equal(hFull.length, 1, `${cfg.corner} CW-1 must merge into 1 L-bend at p=1.0`);
    assert.equal(hFull[0].cornerWrap, true);

    // CW-2: [v0(F), cw(A), h0(F)] — anchors on BOTH arms bracketing auto-hide corner!
    const gid2 = 'g-cw2-' + cfg.corner;
    const recsBoth = makeRecs([
        { id: 'v0', kind: 'battery', edge: cfg.vEdge, position: cfg.vPos[0], alignment: cfg.vAlign, detached: true, autoHide: false, groupId: gid2 },
        { id: 'cw', kind: 'workspaces', edge: cfg.hEdge, position: cfg.cwPos, cornerWrap: true, wrapCorner: cfg.corner, detached: true, autoHide: true, groupId: gid2 },
        { id: 'h0', kind: 'clock', edge: cfg.hEdge, position: cfg.hPos[0], alignment: cfg.hAlign, detached: true, autoHide: false, groupId: gid2 },
    ]);
    assert.equal(detachedIslandGroups(recsBoth, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }))[0]?.memberIds.length, 3, `${cfg.corner} CW-2 static fixture`);
    const bStart = detachedIslandGroups(recsBoth, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { cw: 0.05 }, autoHideRevealedById: { cw: true },
    }));
    const bFull = detachedIslandGroups(recsBoth, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { cw: 1.0 }, autoHideRevealedById: { cw: true },
    }));
    assert.equal(bStart.length, 1);
    assert.equal(bStart[0].memberIds.length, 2, `${cfg.corner} CW-2 must not snap across v0+cw+h0 at p=0.05`);
    assert.ok(bStart[0].height < bFull[0].height - 20, `${cfg.corner} CW-2 height must start compact at p=0.05`);
    assert.equal(bFull.length, 1);
    assert.equal(bFull[0].memberIds.length, 3, `${cfg.corner} CW-2 merges all 3 at p=1.0`);

    // CW-3: [v1(F), v0(A), cw(A), h0(A), h1(F)] — anchors on far arms with multi-module corner gap
    const gid3 = 'g-cw3-' + cfg.corner;
    const recsFar = makeRecs([
        { id: 'v1', kind: 'battery', edge: cfg.vEdge, position: cfg.vPos[1], alignment: cfg.vAlign, detached: true, autoHide: false, groupId: gid3 },
        { id: 'v0', kind: 'weather', edge: cfg.vEdge, position: cfg.vPos[0], alignment: cfg.vAlign, detached: true, autoHide: true, groupId: gid3 },
        { id: 'cw', kind: 'workspaces', edge: cfg.hEdge, position: cfg.cwPos, cornerWrap: true, wrapCorner: cfg.corner, detached: true, autoHide: true, groupId: gid3 },
        { id: 'h0', kind: 'clock', edge: cfg.hEdge, position: cfg.hPos[0], alignment: cfg.hAlign, detached: true, autoHide: true, groupId: gid3 },
        { id: 'h1', kind: 'tray', edge: cfg.hEdge, position: cfg.hPos[1], alignment: cfg.hAlign, detached: true, autoHide: false, groupId: gid3 },
    ]);
    assert.equal(detachedIslandGroups(recsFar, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }))[0]?.memberIds.length, 5, `${cfg.corner} CW-3 static fixture`);
    const fMid = detachedIslandGroups(recsFar, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { v0: 0.30, cw: 0.30, h0: 0.30 },
        autoHideRevealedById: { v0: true, cw: true, h0: true },
    }));
    const fFull = detachedIslandGroups(recsFar, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { v0: 1.0, cw: 1.0, h0: 1.0 },
        autoHideRevealedById: { v0: true, cw: true, h0: true },
    }));
    assert.equal(fMid.length, 2, `${cfg.corner} CW-3 must emit 2 expanding segments mid-flight`);
    assert.equal(fFull.length, 1);
    assert.equal(fFull[0].memberIds.length, 5);
    // Zero floating mid-air perpendicular leg across EVERY progress sample on CW-2 & CW-3!
    const assertNoFloatingLeg = (label, recsArg, progObj, revObj) => {
        const fullRef = detachedIslandGroups(recsArg, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }))[0];
        const cEdgeX = ce.hStart ? fullRef.x : (fullRef.x + fullRef.width);
        const cEdgeY = ce.vStart ? fullRef.y : (fullRef.y + fullRef.height);
        for (const p of [0.10, 0.30, 0.50, 0.65, 0.75, 0.85, 0.92, 0.98]) {
            const rp = {};
            for (const k of Object.keys(progObj)) rp[k] = p;
            const gs = detachedIslandGroups(recsArg, 1920, 1080, Object.assign({}, baseOpts, {
                revealProgressById: rp, autoHideRevealedById: revObj,
            }));
            const cwSeg = gs.find(g => g.cornerWrap === true);
            if (!cwSeg) continue;
            const collapsed = (cwSeg.height - cwSeg.wrapThicknessH) <= 4 || (cwSeg.width - cwSeg.wrapThicknessV) <= 4;
            if (!collapsed) {
                const curX = ce.hStart ? cwSeg.x : (cwSeg.x + cwSeg.width);
                const curY = ce.vStart ? cwSeg.y : (cwSeg.y + cwSeg.height);
                assert.ok(Math.abs(curX - cEdgeX) <= 1.5 && Math.abs(curY - cEdgeY) <= 1.5,
                    `${cfg.corner} ${label} p=${p}: floating mid-air leg dX=${(curX - cEdgeX).toFixed(1)} dY=${(curY - cEdgeY).toFixed(1)}`);
            }
        }
    };
    assertNoFloatingLeg('CW-2', recsBoth, { cw: 1 }, { cw: true });
    assertNoFloatingLeg('CW-3', recsFar, { v0: 1, cw: 1, h0: 1 }, { v0: true, cw: true, h0: true });
}

// CW-4 & CW-4V: Single far H-arm / V-arm anchors complete Stage 1 to corner outer edge before bending perpendicularly (zero floating mid-air leg)
{
    const recsH = makeRecs([
        { id: 'v0', kind: 'weather', edge: 'left', position: 0.14, alignment: 'start', detached: true, autoHide: true, groupId: 'g-cw4' },
        { id: 'cw', kind: 'workspaces', edge: 'top', position: 0.04, cornerWrap: true, wrapCorner: 'topLeft', detached: true, autoHide: true, groupId: 'g-cw4' },
        { id: 'h0', kind: 'clock', edge: 'top', position: 0.08, alignment: 'start', detached: true, autoHide: true, groupId: 'g-cw4' },
        { id: 'h1', kind: 'battery', edge: 'top', position: 0.14, alignment: 'start', detached: true, autoHide: false, groupId: 'g-cw4' },
    ]);
    const fullH = detachedIslandGroups(recsH, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }))[0];
    assert.equal(fullH?.memberIds.length, 4, 'CW-4 static fixture');
    const h1Rec = recsH.find(r => r.id === 'h1');
    for (const p of [0.10, 0.30, 0.50, 0.65, 0.75, 0.85, 0.95]) {
        const g = detachedIslandGroups(recsH, 1920, 1080, Object.assign({}, baseOpts, {
            revealProgressById: { v0: p, cw: p, h0: p },
            autoHideRevealedById: { v0: true, cw: true, h0: true },
        }))[0];
        const collapsed = (g.height - g.wrapThicknessH) <= 4 || (g.width - g.wrapThicknessV) <= 4;
        if (!collapsed) {
            assert.ok(Math.abs(g.x - fullH.x) <= 1.5, `CW-4 p=${p}: V-leg must not drop in mid-air (x=${g.x} vs fullX=${fullH.x})`);
        }
    }
    const p15 = detachedIslandGroups(recsH, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { v0: 0.15, cw: 0.15, h0: 0.15 },
        autoHideRevealedById: { v0: true, cw: true, h0: true },
    }))[0];
    assert.ok(p15.height <= h1Rec.content.height + 1.5, 'CW-4 Stage 1 stays pure horizontal pill');
    const p85 = detachedIslandGroups(recsH, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { v0: 0.85, cw: 0.85, h0: 0.85 },
        autoHideRevealedById: { v0: true, cw: true, h0: true },
    }))[0];
    assert.ok(p85.height > h1Rec.content.height + 20 && Math.abs(p85.x - fullH.x) <= 0.5, 'CW-4 Stage 2 bends down flush at full corner X');

    // CW-4V: Single far V-arm anchor [v1(F), v0(A), cw(A), h0(A)]
    const recsV = makeRecs([
        { id: 'v1', kind: 'battery', edge: 'left', position: 0.22, alignment: 'start', detached: true, autoHide: false, groupId: 'g-cw4v' },
        { id: 'v0', kind: 'weather', edge: 'left', position: 0.14, alignment: 'start', detached: true, autoHide: true, groupId: 'g-cw4v' },
        { id: 'cw', kind: 'workspaces', edge: 'top', position: 0.04, cornerWrap: true, wrapCorner: 'topLeft', detached: true, autoHide: true, groupId: 'g-cw4v' },
        { id: 'h0', kind: 'clock', edge: 'top', position: 0.08, alignment: 'start', detached: true, autoHide: true, groupId: 'g-cw4v' },
    ]);
    const fullV = detachedIslandGroups(recsV, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }))[0];
    for (const p of [0.10, 0.30, 0.50, 0.70, 0.85, 0.95]) {
        const g = detachedIslandGroups(recsV, 1920, 1080, Object.assign({}, baseOpts, {
            revealProgressById: { v0: p, cw: p, h0: p },
            autoHideRevealedById: { v0: true, cw: true, h0: true },
        }))[0];
        const collapsed = (g.height - g.wrapThicknessH) <= 4 || (g.width - g.wrapThicknessV) <= 4;
        if (!collapsed) {
            assert.ok(Math.abs(g.y - fullV.y) <= 1.5, `CW-4V p=${p}: H-leg must not extend in mid-air (y=${g.y} vs fullY=${fullV.y})`);
        }
    }
}

// CW-6: Mixed-size corner-wrap interpolates wrapThicknessH smoothly (no frame-1 jump) & Stage 1 stays collapsed
{
    const recs = makeRecs([
        { id: 'cw', kind: 'workspaces', edge: 'top', position: 0.04, cornerWrap: true, wrapCorner: 'topLeft', detached: true, autoHide: false, groupId: 'g-cwm', customSize: true, size: 1.0 },
        { id: 'h0', kind: 'clock', edge: 'top', position: 0.08, alignment: 'start', detached: true, autoHide: true, groupId: 'g-cwm', customSize: true, size: 1.5 },
        { id: 'h1', kind: 'weather', edge: 'top', position: 0.14, alignment: 'start', detached: true, autoHide: true, groupId: 'g-cwm', customSize: true, size: 1.0 },
        { id: 'h2', kind: 'battery', edge: 'top', position: 0.20, alignment: 'start', detached: true, autoHide: false, groupId: 'g-cwm', customSize: true, size: 1.0 },
    ]);
    const cwBaseThick = recs.find(r => r.id === 'cw').wrapThickness;
    const h0Height = recs.find(r => r.id === 'h0').content.height;
    assert.ok(h0Height > cwBaseThick + 12, 'mixed-size CW fixture must have taller autoHide member');
    const p02 = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { h0: 0.02, h1: 0.02 }, autoHideRevealedById: { h0: true, h1: true },
    }));
    const p50 = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { h0: 0.50, h1: 0.50 }, autoHideRevealedById: { h0: true, h1: true },
    }));
    assert.equal(p02.length, 2);
    assert.ok(Math.abs(p02[0].wrapThicknessH - p02[1].height) < 0.5 && p02[0].wrapThicknessH < cwBaseThick + 2,
        `mixed-size CW must not jump wrapThicknessH on frame 1: cw=${p02[0].wrapThicknessH} h2=${p02[1].height}`);
    assert.ok(Math.abs(p50[0].wrapThicknessH - p50[1].height) < 0.5 && p50[0].wrapThicknessH > cwBaseThick + 6 && p50[0].wrapThicknessH < h0Height - 6,
        `mixed-size CW must smoothly match arm thickness mid-flight: cw=${p50[0].wrapThicknessH} h2=${p50[1].height}`);
}

// 13. Mixed-size 1-middle linear [ws(F,1.0), clk(A,1.5), tmr(F,1.0)] cross-syncs both anchors smoothly (zero merge teleport)
{
    const recs = makeRecs([
        { id: 'ws', kind: 'workspaces', edge: 'top', position: 0.46, alignment: 'center', detached: true, autoHide: false, groupId: 'g-mix1', customSize: true, size: 1.0 },
        { id: 'clk', kind: 'clock', edge: 'top', position: 0.50, alignment: 'center', detached: true, autoHide: true, groupId: 'g-mix1', customSize: true, size: 1.5 },
        { id: 'tmr', kind: 'timer', edge: 'top', position: 0.54, alignment: 'center', detached: true, autoHide: false, groupId: 'g-mix1', customSize: true, size: 1.0 },
    ]);
    const p50 = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { clk: 0.50 }, autoHideRevealedById: { clk: true },
    }));
    assert.equal(p50.length, 2, 'mixed-size 1-middle linear emits cross-synced solo anchor segment to prevent merge teleport');
    assert.ok(Math.abs(p50[0].height - p50[1].height) < 0.5 && p50[1].mixedReveal === true,
        `both anchors must grow identically: ${p50[0].height} vs ${p50[1].height}`);
}

// 14. Legacy edgeJoinModules proximity grouping (no groupId) also splits multi-anchor gaps cleanly
{
    const legOpts = Object.assign({}, baseOpts, { edgeJoinModules: { top: true, right: false, bottom: false, left: false } });
    const recs = makeRecs([
        { id: 'ws', kind: 'workspaces', edge: 'top', position: 0.44, alignment: 'center', detached: true, autoHide: false },
        { id: 'clk', kind: 'clock', edge: 'top', position: 0.48, alignment: 'center', detached: true, autoHide: true },
        { id: 'wea', kind: 'weather', edge: 'top', position: 0.52, alignment: 'center', detached: true, autoHide: true },
        { id: 'tmr', kind: 'timer', edge: 'top', position: 0.56, alignment: 'center', detached: true, autoHide: false },
    ], legOpts);
    const mid = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, legOpts, {
        revealProgressById: { clk: 0.35, wea: 0.35 }, autoHideRevealedById: { clk: true, wea: true },
    }));
    const full = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, legOpts, {
        revealProgressById: { clk: 1.0, wea: 1.0 }, autoHideRevealedById: { clk: true, wea: true },
    }));
    assert.equal(mid.length, 2, 'legacy edgeJoinModules bracketed group must also expand as 2 sliding pills');
    assert.ok(mid[1].x - (mid[0].x + mid[0].width) > 10);
    assert.equal(full.length, 1);
}

// CW-5: Disconnected hidden signal-only Cava on corner arm must not falsely weld cw to far active suffix
{
    const recs = makeRecs([
        { id: 'cw', kind: 'workspaces', edge: 'top', position: 0.04, cornerWrap: true, wrapCorner: 'topLeft', detached: true, autoHide: false, groupId: 'g-cw5' },
        { id: 'hCav', kind: 'cava', edge: 'top', position: 0.08, alignment: 'start', detached: true, autoHide: true, groupId: 'g-cw5', settings: { width: 80 } },
        { id: 'hClk', kind: 'clock', edge: 'top', position: 0.14, alignment: 'start', detached: true, autoHide: true, groupId: 'g-cw5' },
        { id: 'hBat', kind: 'battery', edge: 'top', position: 0.20, alignment: 'start', detached: true, autoHide: false, groupId: 'g-cw5' },
    ]);
    assert.equal(detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }))[0]?.memberIds.length, 4, 'CW-5 static fixture');
    const hoverSilent = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { hCav: 0, hClk: 0.5 },
        autoHideRevealedById: { hClk: true },
    }));
    assert.equal(hoverSilent.length, 1);
    assert.equal(hoverSilent[0].cornerWrap, false, 'far active pair [hClk, hBat] must form separate linear pill without grabbing cw across silent cava');
    assert.deepEqual(hoverSilent[0].memberIds, ['hClk', 'hBat']);
}

// 11. Attached Screen Edge bracketed mixed group [eF1, eA1, eA2, eF2]
{
    const recs = makeRecs([
        { id: 'eF1', kind: 'workspaces', edge: 'top', position: 0.44, alignment: 'center', detached: false, autoHide: false, groupId: 'g-att' },
        { id: 'eA1', kind: 'clock', edge: 'top', position: 0.48, alignment: 'center', detached: false, autoHide: true, groupId: 'g-att' },
        { id: 'eA2', kind: 'weather', edge: 'top', position: 0.52, alignment: 'center', detached: false, autoHide: true, groupId: 'g-att' },
        { id: 'eF2', kind: 'battery', edge: 'top', position: 0.56, alignment: 'center', detached: false, autoHide: false, groupId: 'g-att' },
    ]);
    const midSurfs = localSurfaces(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { eA1: 0.45, eA2: 0.45 }, autoHideRevealedById: { eA1: true, eA2: true },
    }), 1, 36);
    const fullSurfs = localSurfaces(recs, 1920, 1080, Object.assign({}, baseOpts, {
        revealProgressById: { eA1: 1.0, eA2: 1.0 }, autoHideRevealedById: { eA1: true, eA2: true },
    }), 1, 36);
    assert.equal(midSurfs.length, 3, 'attached bracketed group keeps [eF1], sliding [eA1+eA2], and [eF2] separate mid-slide');
    assert.equal(fullSurfs.length, 1, 'attached bracketed group welds cleanly into 1 strip at full reveal');
}

// 12. Single-anchor zero-regression: emits 1 group with invariant stableKey throughout
{
    const recs = makeRecs([
        { id: 'u', kind: 'utilButtons', edge: 'top', position: 0.46, alignment: 'center', detached: true, autoHide: true, groupId: 'g-solo' },
        { id: 'w', kind: 'workspaces', edge: 'top', position: 0.50, alignment: 'center', detached: true, autoHide: false, groupId: 'g-solo' },
        { id: 'c', kind: 'clock', edge: 'top', position: 0.54, alignment: 'center', detached: true, autoHide: true, groupId: 'g-solo' },
    ]);
    const st = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, { ignoreReveal: true }))[0];
    for (const p of [0.02, 0.40, 0.85, 1.0]) {
        const gs = detachedIslandGroups(recs, 1920, 1080, Object.assign({}, baseOpts, {
            revealProgressById: { u: p, c: p }, autoHideRevealedById: { u: true, c: true },
        }));
        assert.equal(gs.length, 1, `single-anchor must keep 1 group at p=${p}`);
        assert.equal(gs[0].stableKey, st.stableKey);
    }
}

console.log('MIXED_ANCHOR_JS_TOPOLOGIES_PASS');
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
            "bool": "false", "int": "0", "real": "0", "double": "0",
            "string": '""', "color": '"transparent"',
        }.get(ptype, "null" if ptype in ("var", "Item", "QtObject", "Component") else None)
        if default is None:
            continue
        lines.append(f"    property {ptype} {pname}: {default}")
    lines += [
        "    default property alias _stubContent: host.data",
        "    function open() {}", "    function close() {}", "    function popup() {}", "    function toggle() {}",
        "    Item { id: host }", "}",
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


def run_qml_runtime() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-mixed-anchor-rt-") as td:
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
        (cfg_dir / "config.json").write_text(json.dumps(cfg, indent=2), encoding="utf-8")

        (folder / "shell.qml").write_text(r'''
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import "modules/abyss/looks/AbyssLayout.js" as Layout

ShellRoot {
    id: root
    property int phase: 0
    property int ticks: 0
    property int checks: 0
    property bool finished: false

    // Sampled mid-flight observations
    property bool sawTopTwoSegsOpen: false
    property bool sawTopClipSlideOpen: false
    property bool sawTopTwoSegsClose: false
    property bool sawTopRehoverReversal: false
    property bool sawTopRightAnchorHover: false
    property bool sawTopEditTwoSegs: false
    property bool sawVertTwoSegs: false
    property bool sawCwTwoSegs: false
    property bool sawCw2Stage1: false
    property bool sawCw2Stage2Flush: false
    property bool sawCw2FloatingLeg: false
    property real mix1MaxDy: 0
    property bool sawEdgeSlide: false

    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
        GlobalStates.desktopEditMode = false
    }

    Window {
        id: win
        visible: true
        width: 1920
        height: 1080
        color: Appearance.colors.colLayer0Base

        AbyssSurfaceController {
            id: ctrl
            outputWidth: 1920
            outputHeight: 1080
            presentationItem: win.contentItem
        }

        AbyssBar {
            id: bar
            anchors.fill: parent
            outputName: "eDP-1"
            edge: "top"
            editing: false
            liquidController: ctrl
            draftOptions: ({
                gap: 8,
                edgeThicknesses: { top: 0, right: 0, bottom: 0, left: 0 },
                edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
                edgeJoinModules: { top: false, right: false, bottom: false, left: false }
            })
            draftPlacements: Layout.normalize([
                // 1. Exact video topology on top (detached)
                { id: "vUtil", kind: "utilButtons", edge: "top", position: 0.40, alignment: "center", detached: true, autoHide: true, groupId: "g-top" },
                { id: "vMed", kind: "media", edge: "top", position: 0.44, alignment: "center", detached: true, autoHide: true, groupId: "g-top" },
                { id: "vWs", kind: "workspaces", edge: "top", position: 0.48, alignment: "center", detached: true, autoHide: false, groupId: "g-top" },
                { id: "vClk", kind: "clock", edge: "top", position: 0.52, alignment: "center", detached: true, autoHide: true, groupId: "g-top" },
                { id: "vWea", kind: "weather", edge: "top", position: 0.56, alignment: "center", detached: true, autoHide: true, groupId: "g-top" },
                { id: "vTmr", kind: "timer", edge: "top", position: 0.60, alignment: "center", detached: true, autoHide: false, groupId: "g-top" },
                // 2. Vertical detached bracketed group on right
                { id: "rF1", kind: "workspaces", edge: "right", position: 0.44, alignment: "center", detached: true, autoHide: false, groupId: "g-right" },
                { id: "rA1", kind: "clock", edge: "right", position: 0.48, alignment: "center", detached: true, autoHide: true, groupId: "g-right" },
                { id: "rA2", kind: "weather", edge: "right", position: 0.52, alignment: "center", detached: true, autoHide: true, groupId: "g-right" },
                { id: "rF2", kind: "battery", edge: "right", position: 0.56, alignment: "center", detached: true, autoHide: false, groupId: "g-right" },
                // 3. Corner-wrap detached bracketed group at bottomRight (also exercises mirrored corner orientation!)
                { id: "cwF1", kind: "workspaces", edge: "bottom", position: 0.96, cornerWrap: true, wrapCorner: "bottomRight", detached: true, autoHide: false, groupId: "g-cw" },
                { id: "cwA1", kind: "clock", edge: "bottom", position: 0.90, alignment: "end", detached: true, autoHide: true, groupId: "g-cw" },
                { id: "cwA2", kind: "weather", edge: "bottom", position: 0.84, alignment: "end", detached: true, autoHide: true, groupId: "g-cw" },
                { id: "cwF2", kind: "battery", edge: "bottom", position: 0.78, alignment: "end", detached: true, autoHide: false, groupId: "g-cw" },
                // 4. Attached Screen Edge bracketed group on bottom
                { id: "eF1", kind: "workspaces", edge: "bottom", position: 0.44, alignment: "center", detached: false, autoHide: false, groupId: "g-edge" },
                { id: "eA1", kind: "clock", edge: "bottom", position: 0.48, alignment: "center", detached: false, autoHide: true, groupId: "g-edge" },
                { id: "eA2", kind: "weather", edge: "bottom", position: 0.52, alignment: "center", detached: false, autoHide: true, groupId: "g-edge" },
                { id: "eF2", kind: "battery", edge: "bottom", position: 0.56, alignment: "center", detached: false, autoHide: false, groupId: "g-edge" },
                // 5. Mixed-size 1-middle detached group on left (verifies zero cross-axis teleport on merge)
                { id: "mF1", kind: "workspaces", edge: "left", position: 0.44, alignment: "center", detached: true, autoHide: false, groupId: "g-mix1", customSize: true, size: 1.0 },
                { id: "mA1", kind: "clock", edge: "left", position: 0.50, alignment: "center", detached: true, autoHide: true, groupId: "g-mix1", customSize: true, size: 1.5 },
                { id: "mF2", kind: "timer", edge: "left", position: 0.56, alignment: "center", detached: true, autoHide: false, groupId: "g-mix1", customSize: true, size: 1.0 },
                // 6. CW-2 detached corner-wrap with auto-hide corner bracketed by 2 arm anchors at bottomLeft
                { id: "cw2V", kind: "battery", edge: "left", position: 0.86, alignment: "end", detached: true, autoHide: false, groupId: "g-cw2" },
                { id: "cw2C", kind: "workspaces", edge: "bottom", position: 0.04, cornerWrap: true, wrapCorner: "bottomLeft", detached: true, autoHide: true, groupId: "g-cw2" },
                { id: "cw2H", kind: "clock", edge: "bottom", position: 0.12, alignment: "start", detached: true, autoHide: false, groupId: "g-cw2" }
            ], "top")
        }
    }

    function fail(msg) {
        if (root.finished) return
        root.finished = true
        AbyssRenderPolicy._testProfileOverride = ""
        console.error("MIXED_ANCHOR_RT_FAIL:", msg)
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

    function advance(next) {
        root.phase = next
        root.ticks = 0
    }

    function groupsForCluster(gid) {
        return (bar.joinedIslandPaintGroups ?? []).filter(g => g && g.groupId === gid)
    }

    Timer {
        interval: 16
        running: !root.finished
        repeat: true
        onTriggered: {
            if (root.finished) return
            root.ticks++
            if (root.ticks > 220) {
                const vClk = bar.itemForId("vClk")
                const vWea = bar.itemForId("vWea")
                const rA1 = bar.itemForId("rA1")
                const cwA1 = bar.itemForId("cwA1")
                const eA1 = bar.itemForId("eA1")
                root.fail(`Timeout in phase=${root.phase} cwA1(vis=${cwA1?.visible},p=${cwA1?.effectiveRevealProgress},rev=${cwA1?.autoHideRevealed},ptr=${cwA1?.autoHidePointerHeld},hov=${cwA1?.hovered},trig=${cwA1?.autoHideTriggerHovered},pop=${cwA1?.autoHidePopupHeld},peer=${bar._joinedPeerDirectHeld("cwA1")}) hoveredIds=${JSON.stringify(bar.hoveredModuleIds)} trigIds=${JSON.stringify(bar.autoHideTriggerHoveredById)}`)
                return
            }

            const vWs = bar.itemForId("vWs")
            const vClk = bar.itemForId("vClk")
            const vWea = bar.itemForId("vWea")
            const vTmr = bar.itemForId("vTmr")
            const rF1 = bar.itemForId("rF1")
            const rA1 = bar.itemForId("rA1")
            const rA2 = bar.itemForId("rA2")
            const rF2 = bar.itemForId("rF2")
            const cwF1 = bar.itemForId("cwF1")
            const cwA1 = bar.itemForId("cwA1")
            const cwA2 = bar.itemForId("cwA2")
            const cwF2 = bar.itemForId("cwF2")
            const eF1 = bar.itemForId("eF1")
            const eA1 = bar.itemForId("eA1")
            const eA2 = bar.itemForId("eA2")
            const mF1 = bar.itemForId("mF1")
            const mA1 = bar.itemForId("mA1")
            const mF2 = bar.itemForId("mF2")
            const cw2V = bar.itemForId("cw2V")
            const cw2C = bar.itemForId("cw2C")
            const cw2H = bar.itemForId("cw2H")

            switch (root.phase) {
            case 0: {
                if (!Config.ready || !vWs || !vClk || !vWea || !vTmr || !rF1 || !rA1 || !rA2 || !rF2 || !cwF1 || !cwA1 || !cwA2 || !cwF2 || !eF1 || !eA1 || !eA2 || !mF1 || !mA1 || !mF2 || !cw2V || !cw2C || !cw2H)
                    return
                if (root.ticks < 8) return
                AbyssRenderPolicy._testProfileOverride = "performance"
                // Idle checks
                if (!root.check(root.groupsForCluster("g-top").length === 0, "g-top idle must have 0 joined groups")) return
                if (!root.check(vWs.visible && vTmr.visible && !vClk.visible && !vWea.visible, "g-top idle visibility mismatch")) return
                if (!root.check(root.groupsForCluster("g-right").length === 0, "g-right idle must have 0 joined groups")) return
                if (!root.check(root.groupsForCluster("g-cw").length === 0, "g-cw idle must have 0 joined groups")) return
                // Trigger hover on vWs (left anchor of g-top)
                bar.setModuleIdHovered("vWs", true)
                root.advance(1)
                break
            }
            case 1: {
                const p = vClk.effectiveRevealProgress
                const gs = root.groupsForCluster("g-top")
                if (p > 0.12 && p < 0.72) {
                    if (gs.length === 2 && (gs[1].x - (gs[0].x + gs[0].width)) > 8)
                        root.sawTopTwoSegsOpen = true
                    if (vClk._mixedIslandClipActive && vWea._mixedIslandClipActive
                            && vClk._mixedIslandCoverFraction < 0.88 && vWea._mixedIslandCoverFraction < 0.88)
                        root.sawTopClipSlideOpen = true
                }
                if (p < 0.999 || vWea.effectiveRevealProgress < 0.999)
                    return
                if (!root.check(root.sawTopTwoSegsOpen, "g-top open did not expand as 2 disjoint sliding pills")) return
                if (!root.check(root.sawTopClipSlideOpen, "g-top middle modules (vClk, vWea) faded in place instead of clipping/sliding from the 2 anchors")) return
                if (!root.check(gs.length === 1 && gs[0].memberIds.length === 6 && !gs[0].mixedReveal,
                    "g-top settled open must merge into 1 unified 6-member pill, got len=" + gs.length)) return
                // Unhover vWs -> verify symmetric split & retract
                bar.setModuleIdHovered("vWs", false)
                root.advance(2)
                break
            }
            case 2: {
                const p = vClk.effectiveRevealProgress
                const gs = root.groupsForCluster("g-top")
                if (p > 0.12 && p < 0.72 && gs.length === 2 && (gs[1].x - (gs[0].x + gs[0].width)) > 8
                        && vClk._mixedIslandClipActive && vClk._mixedIslandCoverFraction < 0.88) {
                    root.sawTopTwoSegsClose = true
                }
                if (vClk.visible || vWea.visible)
                    return
                if (!root.check(root.sawTopTwoSegsClose, "g-top close did not split and slide back into the 2 anchors")) return
                if (!root.check(root.groupsForCluster("g-top").length === 0 && vWs.visible && vTmr.visible,
                    "g-top settled closed must return to 2 solo anchors")) return

                // Hover right vertical bracketed group (rF2)
                bar.setModuleIdHovered("rF2", true)
                root.advance(3)
                break
            }
            case 3: {
                const p = rA1.effectiveRevealProgress
                const gs = root.groupsForCluster("g-right")
                if (p > 0.12 && p < 0.72 && gs.length === 2 && (gs[1].y - (gs[0].y + gs[0].height)) > 8
                        && rA1._mixedIslandClipActive && rA2._mixedIslandClipActive
                        && rA1._mixedIslandCoverFraction < 0.88 && rA2._mixedIslandCoverFraction < 0.88) {
                    root.sawVertTwoSegs = true
                }
                if (p < 0.999 || rA2.effectiveRevealProgress < 0.999)
                    return
                if (!root.check(root.sawVertTwoSegs, "Vertical right bracketed group did not slide from 2 anchors")) return
                if (!root.check(gs.length === 1 && gs[0].memberIds.length === 4, "Vertical right group did not merge cleanly")) return
                bar.setModuleIdHovered("rF2", false)
                // Hover corner-wrap bracketed group (cwF2)
                bar.setModuleIdHovered("cwF2", true)
                root.advance(4)
                break
            }
            case 4: {
                const p = cwA1.effectiveRevealProgress
                const gs = root.groupsForCluster("g-cw")
                if (p > 0.12 && p < 0.72 && gs.length === 2) {
                    const cwS = gs.find(g => g.cornerWrap === true)
                    const linS = gs.find(g => g.cornerWrap === false)
                    if (cwS && linS && (cwS.x - (linS.x + linS.width)) > 8
                            && cwA1._mixedIslandClipActive && cwA2._mixedIslandClipActive
                            && cwA1._mixedIslandCoverFraction < 0.88 && cwA2._mixedIslandCoverFraction < 0.88) {
                        root.sawCwTwoSegs = true
                    }
                }
                if (p < 0.999 || cwA2.effectiveRevealProgress < 0.999)
                    return
                if (!root.check(root.sawCwTwoSegs, "Corner-wrap bracketed group did not expand 2 sliding segments (L-bend + H-pill)")) return
                if (!root.check(gs.length === 1 && gs[0].cornerWrap === true && gs[0].memberIds.length === 4,
                    "Corner-wrap bracketed group did not merge cleanly into 1 L-bend")) return
                bar.setModuleIdHovered("cwF2", false)
                // Hover attached Screen Edge bracketed group (eF1)
                bar.setModuleIdHovered("eF1", true)
                root.advance(5)
                break
            }
            case 5: {
                const p = eA1.effectiveRevealProgress
                if (p > 0.10 && p < 0.85 && eA1.autoHideSlideY > 2 && eA2.autoHideSlideY > 2)
                    root.sawEdgeSlide = true
                if (p < 0.999 || eA2.effectiveRevealProgress < 0.999)
                    return
                if (!root.check(root.sawEdgeSlide, "Attached bottom bracketed group did not slide smoothly from Screen Edge")) return
                if (!root.check(Math.abs(eA1.autoHideSlideY) < 0.1 && Math.abs(eA2.autoHideSlideY) < 0.1, "Attached group did not settle at slideY=0")) return
                bar.setModuleIdHovered("eF1", false)
                root.advance(6)
                break
            }
            case 6: {
                if (rA1.visible || cwA1.visible || eA1.visible)
                    return
                // Hover mixed-size 1-middle group (mF1) + CW-2 bracketed auto-hide corner (cw2H) + right anchor (vTmr)
                bar.setModuleIdHovered("mF1", true)
                bar.setModuleIdHovered("cw2H", true)
                bar.setModuleIdHovered("vTmr", true)
                root.advance(10)
                break
            }
            case 10: {
                // Track cross-axis alignment on mixed-size 1-middle (vertical left -> x must stay locked!)
                const dx = Math.abs(mF1.x - mF2.x)
                if (dx > root.mix1MaxDy) root.mix1MaxDy = dx
                // Track right-anchor hover on g-top
                const gsTop = root.groupsForCluster("g-top")
                if (vClk.effectiveRevealProgress > 0.12 && vClk.effectiveRevealProgress < 0.72
                        && gsTop.length === 2 && (gsTop[1].x - (gsTop[0].x + gsTop[0].width)) > 8) {
                    root.sawTopRightAnchorHover = true
                }
                // Track 2-stage bend on CW-2 at bottomLeft (corner X = cw2C.geometry.x)
                const gsCw2 = root.groupsForCluster("g-cw2")
                if (gsCw2.length > 0 && cw2C.effectiveRevealProgress > 0.05 && cw2C.effectiveRevealProgress < 0.995) {
                    const g2 = gsCw2[0]
                    const fullX = Number(cw2C.geometry?.content?.x ?? 10)
                    const collapsed = (g2.height - g2.wrapThicknessH) <= 4
                    if (collapsed && g2.x > fullX + 4)
                        root.sawCw2Stage1 = true
                    if (!collapsed) {
                        if (Math.abs(g2.x - fullX) <= 1.5)
                            root.sawCw2Stage2Flush = true
                        else
                            root.sawCw2FloatingLeg = true
                    }
                }
                if (mA1.effectiveRevealProgress < 0.999 || cw2C.effectiveRevealProgress < 0.999 || vClk.effectiveRevealProgress < 0.999)
                    return
                if (!root.check(root.mix1MaxDy < 0.5, "Mixed-size 1-middle anchors drifted/teleported cross-axis: maxDx=" + root.mix1MaxDy.toFixed(2))) return
                if (!root.check(root.sawTopRightAnchorHover, "Hovering right anchor vTmr did not trigger 2-segment slide")) return
                if (!root.check(!root.sawCw2FloatingLeg && root.sawCw2Stage1 && root.sawCw2Stage2Flush,
                    `CW-2 2-stage bend check failed: stage1=${root.sawCw2Stage1} stage2Flush=${root.sawCw2Stage2Flush} floating=${root.sawCw2FloatingLeg}`)) return
                bar.setModuleIdHovered("mF1", false)
                bar.setModuleIdHovered("cw2H", false)
                bar.setModuleIdHovered("vTmr", false)
                root.advance(11)
                break
            }
            case 11: {
                // Mid-flight reversal test: wait until vClk drops below 0.65, then immediately re-hover vWs!
                if (vClk.effectiveRevealProgress < 0.65 && vClk.effectiveRevealProgress > 0.05) {
                    bar.setModuleIdHovered("vWs", true)
                    root.advance(12)
                }
                break
            }
            case 12: {
                const p = vClk.effectiveRevealProgress
                const gs = root.groupsForCluster("g-top")
                if (p > 0.12 && p < 0.82 && gs.length === 2 && (gs[1].x - (gs[0].x + gs[0].width)) > 4)
                    root.sawTopRehoverReversal = true
                if (p < 0.999 || vWea.effectiveRevealProgress < 0.999)
                    return
                if (!root.check(root.sawTopRehoverReversal, "Mid-flight close->rehover reversal did not keep clean 2-segment slide")) return
                bar.setModuleIdHovered("vWs", false)
                root.advance(13)
                break
            }
            case 13: {
                if (vClk.visible || vWea.visible || mA1.visible || cw2C.visible)
                    return
                // Edit Desktop enter on bracketed group must also use smooth 2-segment slide!
                bar.editing = true
                root.advance(7)
                break
            }
            case 7: {
                const p = vClk.effectiveRevealProgress
                const gs = root.groupsForCluster("g-top")
                if (p > 0.12 && p < 0.72 && gs.length === 2 && (gs[1].x - (gs[0].x + gs[0].width)) > 8)
                    root.sawTopEditTwoSegs = true
                if (p < 0.999 || vWea.effectiveRevealProgress < 0.999)
                    return
                if (!root.check(root.sawTopEditTwoSegs, "Edit Desktop enter on g-top did not use 2-segment sliding reveal")) return
                bar.editing = false
                root.advance(8)
                break
            }
            case 8: {
                if (vClk.visible || vWea.visible)
                    return
                // Power Saver pure-fade compliance: discrete full group, no mixed clip!
                AbyssRenderPolicy._testProfileOverride = "power-saver"
                bar.setModuleIdHovered("vWs", true)
                root.advance(9)
                break
            }
            case 9: {
                if (root.ticks < 2) return
                const gs = root.groupsForCluster("g-top")
                if (!root.check(gs.length === 1 && gs[0].mixedReveal === false,
                    "Power Saver must preserve pure-fade discrete group (mixedReveal=false), got len=" + gs.length)) return
                if (!root.check(!vClk._mixedIslandClipActive, "Power Saver must disable mixed clip slide")) return
                bar.setModuleIdHovered("vWs", false)
                AbyssRenderPolicy._testProfileOverride = ""
                root.finished = true
                console.log("MIXED_ANCHOR_RT_PASS checks=" + root.checks)
                Qt.exit(0)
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
            "MIXED_ANCHOR_RT_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Cannot assign",
            "Cannot override FINAL",
        ]
        for line in log.splitlines():
            if "MIXED_ANCHOR_RT_" in line:
                print(line)
        if res.returncode != 0 or "MIXED_ANCHOR_RT_PASS" not in log or any(b in log for b in bad):
            print(log)
            raise SystemExit(1)


def main() -> None:
    verify_js_topologies()
    run_qml_runtime()
    print("TEST_ABYSS_MIXED_ANCHOR_AUTOHIDE_SLIDE_RUNTIME: PASS")


if __name__ == "__main__":
    main()
