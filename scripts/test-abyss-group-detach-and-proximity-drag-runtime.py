#!/usr/bin/env python3
"""Silent regression test for detaching a module from a group by dragging
and then dragging the remaining group close to it:
1. Corner-bent group (TL-4) -> drag bent member (cava) to separate -> clears stale groupId
   -> drag remaining TOP-3 group flush against cava (and into occupied corner) with zero
   "The group is blocked here" error, zero re-absorption, and zero phantom Corner guide.
2. Arm member dragged out of corner-bent group (checkedMove), 5-module & 2-arm middle-member
   splits preserving tail groups with distinct groupIds, bendModuleAtCorner, straightenModuleToPoint,
   partial-subset bendGroupAtCorner/slideTrainAroundCorner, checkedBatch (corner/cornerWrap/alignment),
   and alignEdgeModules all reconcile explicit groupIds cleanly.
3. Linear group hold-to-detach -> continued single-gesture drag into corner updates _dragOrigin
   so old groupId is never resurrected -> dragging remaining group flush against it (or against
   a straight-edge detached module, including gap=0 and edgeJoinModules=true/false) succeeds.
4. Pre-existing/legacy broken config fixtures (stale groupId on separated cornerWrap or linear peer)
   are automatically healed when dragging EITHER the remaining group OR the detached single module.
5. Vertical & horizontal arm snap ("5 px gap") + spacing guide parity against cornerWrap across all
   4 corners, Undo after drag-detach (preserving full corner-bent arm via sameIslandAdj), Esc
   mid-drag cancel after detach, and genuine locked-obstacle rejection.
6. Real MouseArea pointer-event synthesis in private kwin_wayland exercising the exact video
   click-twice-to-isolate -> drag cava -> drag TOP-3 flush sequence + linear hold-to-detach sequence.
"""

from __future__ import annotations

import json
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

NODE_TEST = r"""
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

function loadJs(relPath) {
    const src = fs.readFileSync(relPath, 'utf8').replace(/^\.pragma\s+library\s*$/m, "");
    const ctx = vm.createContext({ console, Math, Number, String, Boolean, Array, Object, Set, JSON, Infinity, NaN, isFinite, isNaN });
    vm.runInContext(src, ctx, { filename: relPath });
    return ctx;
}

const L = loadJs('modules/abyss/looks/AbyssLayout.js');
const W = 1920, H = 1200;
const opts = {
    gap: 5,
    size: 1,
    edgeThickness: 0,
    edgeThicknesses: { top: 0, right: 0, bottom: 0, left: 0 },
    edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
    edgeJoinModules: { top: false, right: false, bottom: false, left: false },
    editing: true,
};

// 1. Corner-bent TL-4 -> single-drag cava to center -> clears cava.groupId -> drag TOP-3 close to cava
{
    const seed = L.normalize([
        { id: 'cava', kind: 'cava', edge: 'top', position: 0.05, cornerWrap: true, cornerSlide: 0.20, detached: true, groupId: 'grp-1', autoHide: true },
        { id: 'launcher', kind: 'distroIcon', edge: 'top', position: 0.12, detached: true, groupId: 'grp-1' },
        { id: 'res', kind: 'resources', edge: 'top', position: 0.18, detached: true, groupId: 'grp-1' },
        { id: 'win', kind: 'activeWindow', edge: 'top', position: 0.25, detached: true, groupId: 'grp-1' },
    ], 'top');
    const bent = L.bendGroupAtCorner(seed, ['cava', 'launcher', 'res', 'win'], 'topLeft', 'top', W, H, opts, 1, 0.20);
    assert.equal(bent.rejected, '');
    const mCava = L.measureCornerTrainSpans(bent.placements, ['cava'], 'topLeft', W, H, opts, 1);
    const afterCava = L.slideTrainAroundCorner(bent.placements, ['cava'], 'topLeft', mCava.spans[0] * 0.5, W, H, opts, 1);
    assert.equal(afterCava.rejected, '');
    assert.equal('groupId' in afterCava.placements.find(p => p.id === 'cava'), false, 'detached cava must drop stale groupId');
    assert.ok(['launcher', 'res', 'win'].every(id => afterCava.placements.find(p => p.id === id).groupId === 'grp-1'));

    const recsAfter = L.geometry(afterCava.placements, W, H, opts, 1);
    const rCava = recsAfter.find(r => r.id === 'cava');
    const rLaun = recsAfter.find(r => r.id === 'launcher');
    for (const dx of [0, -5, -10, -15, -20, -30, -40, -100, -200]) {
        for (const snap of [false, true]) {
            const mv = L.checkedGroupMove(
                afterCava.placements, ['launcher', 'res', 'win'], 'launcher',
                rLaun.along + rLaun.span / 2 + dx, 24, W, H,
                Object.assign({}, opts, { dragEdge: 'top', preserveGroupTightGap: true }),
                1, snap, recsAfter
            );
            assert.equal(mv.rejected, '', `TOP-3 proximity drag failed at dx=${dx} snap=${snap}: ${mv.rejected}`);
            const postRecs = L.geometry(mv.placements, W, H, opts, 1);
            assert.equal(L.conflicts(postRecs).length, 0);
            const postGrps = L.moduleGroups(postRecs, W, H, opts);
            assert.equal(postGrps.length, 1);
            assert.deepEqual(Array.from(postGrps[0].memberIds), ['launcher', 'res', 'win'], 'must never re-absorb detached cava');
            const pL = postRecs.find(r => r.id === 'launcher');
            const pR = postRecs.find(r => r.id === 'res');
            const pW = postRecs.find(r => r.id === 'win');
            assert.ok(pL.along >= rCava.wrapReserveH - 0.5, 'launcher must not overlap cava');
            assert.ok(pR.along >= pL.along + pL.span + opts.gap - 0.5, 'launcher and res must not overlap');
            assert.ok(pW.along >= pR.along + pR.span + opts.gap - 0.5, 'res and win must not overlap');
        }
    }
}

// 2. Arm member dragged out of corner-bent group + bendModuleAtCorner + straightenModuleToPoint
for (const det of [false, true]) {
    const seed = L.normalize([
        { id: 'cava', kind: 'cava', edge: 'top', position: 0.05, cornerWrap: true, cornerSlide: 0.25, detached: det, groupId: 'grp-d' },
        { id: 'm1', kind: 'distroIcon', edge: 'top', position: 0.12, detached: det, groupId: 'grp-d' },
        { id: 'm2', kind: 'resources', edge: 'top', position: 0.18, detached: det, groupId: 'grp-d' },
        { id: 'm3', kind: 'activeWindow', edge: 'top', position: 0.26, detached: det, groupId: 'grp-d' },
    ], 'top');
    const bent = L.bendGroupAtCorner(seed, ['cava', 'm1', 'm2', 'm3'], 'topLeft', 'top', W, H, opts, 1, 0.25);
    const bRecs = L.geometry(bent.placements, W, H, opts, 1);
    const rM3 = bRecs.find(r => r.id === 'm3');
    const movedM3 = L.checkedMove(bent.placements, 'm3', rM3.along + rM3.span / 2 + 90, 20, W, H, opts, 1, false);
    assert.ok(!movedM3.rejected);
    assert.equal('groupId' in movedM3.placements.find(p => p.id === 'm3'), false, `det=${det}: detached arm m3 must clear groupId`);
    const bentTR = L.bendModuleAtCorner(bent.placements, 'cava', 'topRight', W, H, opts, 1, 0.5);
    assert.equal(bentTR.rejected, '');
    assert.equal('groupId' in bentTR.placements.find(p => p.id === 'cava'), false, `det=${det}: cava moved to topRight must clear groupId`);
    const strCava = L.straightenModuleToPoint(bent.placements, 'cava', W * 0.6, H - 20, W, H, opts, 1, false);
    assert.equal(strCava.rejected, '');
    assert.equal('groupId' in strCava.placements.find(p => p.id === 'cava'), false, `det=${det}: straightened cava must clear groupId`);
}

// 3. Pre-existing legacy broken fixture: separated cava still holds stale groupId="grp-legacy"
{
    const legacyStale = L.normalize([
        { id: 'cava', kind: 'cava', edge: 'top', position: 0.05, cornerWrap: true, cornerSlide: 0.50, detached: true, groupId: 'grp-legacy', autoHide: true },
        { id: 'launcher', kind: 'distroIcon', edge: 'top', position: 0.14, detached: true, groupId: 'grp-legacy' },
        { id: 'res', kind: 'resources', edge: 'top', position: 0.20, detached: true, groupId: 'grp-legacy' },
        { id: 'win', kind: 'activeWindow', edge: 'top', position: 0.28, detached: true, groupId: 'grp-legacy' },
    ], 'top');
    const r0 = L.geometry(legacyStale, W, H, opts, 1);
    const rL = r0.find(r => r.id === 'launcher');
    for (const dx of [0, -15, -35, -120]) {
        const mv = L.checkedGroupMove(
            legacyStale, ['launcher', 'res', 'win'], 'launcher',
            rL.along + rL.span / 2 + dx, 24, W, H,
            Object.assign({}, opts, { dragEdge: 'top', preserveGroupTightGap: true }),
            1, true, r0
        );
        assert.equal(mv.rejected, '', `legacy stale fixture failed at dx=${dx}: ${mv.rejected}`);
        assert.equal('groupId' in mv.placements.find(p => p.id === 'cava'), false, 'stale legacy cava groupId must be healed');
        const grps = L.moduleGroups(L.geometry(mv.placements, W, H, opts, 1), W, H, opts);
        assert.equal(grps.length, 1);
        assert.deepEqual(Array.from(grps[0].memberIds), ['launcher', 'res', 'win']);
    }
}

// 4. All 4 corners x H/V arm x attached/detached cornerWrap + groupSelectedModules proximity drag
for (const cwDet of [false, true]) {
    for (const grpDet of [false, true]) {
        for (const corner of ['topLeft', 'topRight', 'bottomLeft', 'bottomRight']) {
            const ce = L.cornerEdges(corner);
            const ct = L.cornerTargetPlacement(corner);
            for (const armEdge of [ce.horizontal, ce.vertical]) {
                const horiz = armEdge === 'top' || armEdge === 'bottom';
                const atStart = horiz ? ce.hStart : ce.vStart;
                let pls = L.normalize([
                    { id: 'cw', kind: 'cava', edge: ct.edge, position: ct.position, cornerWrap: true, detached: cwDet },
                    { id: 'g1', kind: 'distroIcon', edge: armEdge, position: 0.45, detached: grpDet },
                    { id: 'g2', kind: 'resources', edge: armEdge, position: 0.52, detached: grpDet },
                    { id: 'g3', kind: 'activeWindow', edge: armEdge, position: 0.60, detached: grpDet },
                ], armEdge);
                pls = L.groupSelectedModules(pls, ['g1', 'g2', 'g3'], W, H, opts, 1).placements;
                const recs = L.geometry(pls, W, H, opts, 1);
                const targetAlong = atStart ? 20 : ((horiz ? W : H) - 20);
                const tx = horiz ? targetAlong : (armEdge === 'left' ? 20 : W - 20);
                const ty = horiz ? (armEdge === 'top' ? 20 : H - 20) : targetAlong;
                const mv = L.checkedGroupMove(pls, ['g1', 'g2', 'g3'], 'g1', tx, ty, W, H,
                    Object.assign({}, opts, { dragEdge: armEdge, preserveGroupTightGap: true }), 1, true, recs);
                assert.equal(mv.rejected, '', `corner=${corner} arm=${armEdge} cwDet=${cwDet} grpDet=${grpDet}: ${mv.rejected}`);
            }
        }
    }
}

// 5. Legacy edgeJoinModules=true cap-trim allowance AND genuine locked-obstacle rejection
{
    const legOpts = Object.assign({}, opts, { edgeJoinModules: { top: true, right: false, bottom: false, left: false } });
    const legPls = L.normalize([
        { id: 'out', kind: 'distroIcon', edge: 'top', position: 0.15, detached: true },
        { id: 'g1', kind: 'resources', edge: 'top', position: 0.45, detached: true },
        { id: 'g2', kind: 'activeWindow', edge: 'top', position: 0.55, detached: true },
    ], 'top');
    const legRecs = L.geometry(legPls, W, H, legOpts, 1);
    const rOut = legRecs.find(r => r.id === 'out');
    const rG1 = legRecs.find(r => r.id === 'g1');
    for (const gapOff of [30, 20, 10, 5, 0, -50]) {
        const mv = L.checkedGroupMove(
            legPls, ['g1', 'g2'], 'g1',
            rOut.along + rOut.span + gapOff + rG1.span / 2, 20, W, H,
            Object.assign({}, legOpts, { dragEdge: 'top', preserveGroupTightGap: true }),
            1, true, legRecs
        );
        assert.equal(mv.rejected, '', `legacy edgeJoinModules drag failed at gapOff=${gapOff}: ${mv.rejected}`);
    }

    // Genuine blocked-group check: tiny 480px edge crowded with outsiders -> must still reject!
    const crowded = L.normalize([
        { id: 'blk1', kind: 'resources', edge: 'top', position: 0.30, detached: true, locked: true },
        { id: 'blk2', kind: 'resources', edge: 'top', position: 0.70, detached: true, locked: true },
        { id: 'mv1', kind: 'resources', edge: 'bottom', position: 0.40, detached: true, groupId: 'grp-mv' },
        { id: 'mv2', kind: 'activeWindow', edge: 'bottom', position: 0.60, detached: true, groupId: 'grp-mv' },
    ], 'top');
    const cRecs = L.geometry(crowded, 520, 400, opts, 1);
    const blockedRes = L.checkedGroupMove(crowded, ['mv1', 'mv2'], 'mv1', 260, 16, 520, 400,
        Object.assign({}, opts, { dragEdge: 'top', preserveGroupTightGap: true }), 1, false, cRecs);
    assert.ok(blockedRes.rejected.length > 0, 'genuinely blocked group drop must still reject');
}

// 6. 5-module & 2-arm corner-bent groups: detaching middle/first arm preserves split tail group with distinct groupId
{
    const seed5 = L.normalize([
        { id: 'cava', kind: 'cava', edge: 'top', position: 0.05, cornerWrap: true, cornerSlide: 0.25, detached: true, groupId: 'grp-5' },
        { id: 'm1', kind: 'distroIcon', edge: 'top', position: 0.10, detached: true, groupId: 'grp-5' },
        { id: 'm2', kind: 'resources', edge: 'top', position: 0.16, detached: true, groupId: 'grp-5' },
        { id: 'm3', kind: 'activeWindow', edge: 'top', position: 0.24, detached: true, groupId: 'grp-5' },
        { id: 'm4', kind: 'clock', edge: 'top', position: 0.32, detached: true, groupId: 'grp-5' },
    ], 'top');
    const bent5 = L.bendGroupAtCorner(seed5, ['cava', 'm1', 'm2', 'm3', 'm4'], 'topLeft', 'top', W, H, opts, 1, 0.25);
    assert.equal(bent5.rejected, '');
    const mvM2 = L.checkedMove(bent5.placements, 'm2', 1100, 20, W, H, opts, 1, false);
    assert.equal(mvM2.rejected || '', '');
    assert.equal(L.explicitGroupId(mvM2.placements.find(p => p.id === 'm2')), '');
    const gidA = L.explicitGroupId(mvM2.placements.find(p => p.id === 'cava'));
    const gidB = L.explicitGroupId(mvM2.placements.find(p => p.id === 'm3'));
    assert.ok(gidA && gidA === L.explicitGroupId(mvM2.placements.find(p => p.id === 'm1')));
    assert.ok(gidB && gidB === L.explicitGroupId(mvM2.placements.find(p => p.id === 'm4')));
    assert.notEqual(gidA, gidB);
    const recs5 = L.geometry(mvM2.placements, W, H, opts, 1);
    assert.equal(L.moduleGroups(recs5, W, H, opts).length, 2);
    const rM1 = recs5.find(r => r.id === 'm1');
    const rM3 = recs5.find(r => r.id === 'm3');
    const prox5 = L.checkedGroupMove(mvM2.placements, ['m3', 'm4'], 'm3', rM1.along + rM1.span + 5 + rM3.span * 0.5, 20, W, H,
        Object.assign({}, opts, { dragEdge: 'top', preserveGroupTightGap: true }), 1, true, recs5);
    assert.equal(prox5.rejected, '');
    assert.equal(L.moduleGroups(L.geometry(prox5.placements, W, H, opts, 1), W, H, opts).length, 2);

    const seed2Arm = L.normalize([
        { id: 'v1', kind: 'clock', edge: 'left', position: 0.20, detached: true, groupId: 'grp-2a' },
        { id: 'v2', kind: 'battery', edge: 'left', position: 0.14, detached: true, groupId: 'grp-2a' },
        { id: 'cava', kind: 'cava', edge: 'top', position: 0.05, cornerWrap: true, cornerSlide: 0.50, detached: true, groupId: 'grp-2a' },
        { id: 'h1', kind: 'distroIcon', edge: 'top', position: 0.10, detached: true, groupId: 'grp-2a' },
        { id: 'h2', kind: 'resources', edge: 'top', position: 0.16, detached: true, groupId: 'grp-2a' },
        { id: 'h3', kind: 'activeWindow', edge: 'top', position: 0.24, detached: true, groupId: 'grp-2a' },
    ], 'top');
    const m2a = L.measureCornerTrainSpans(seed2Arm, ['v1', 'v2', 'cava', 'h1', 'h2', 'h3'], 'topLeft', W, H, opts, 1);
    const placed2a = L.slideTrainAroundCorner(seed2Arm, ['v1', 'v2', 'cava', 'h1', 'h2', 'h3'], 'topLeft',
        m2a.spans[0] + m2a.gapOpt + m2a.spans[1] + m2a.gapOpt + m2a.spans[2] * 0.5, W, H, opts, 1);
    assert.equal(placed2a.rejected, '');
    const mvH1 = L.checkedMove(placed2a.placements, 'h1', 1200, 20, W, H, opts, 1, false);
    assert.equal(mvH1.rejected || '', '');
    assert.equal(L.moduleGroups(L.geometry(mvH1.placements, W, H, opts, 1), W, H, opts).length, 2);
}

// 7. Partial-subset corner bend (bendGroupAtCorner & slideTrainAroundCorner) + checkedBatch/alignEdgeModules reconciliation
{
    let pls = L.normalize([
        { id: 'm0', kind: 'distroIcon', edge: 'top', position: 0.30, detached: true },
        { id: 'm1', kind: 'resources', edge: 'top', position: 0.36, detached: true },
        { id: 'm2', kind: 'cava', edge: 'top', position: 0.44, detached: true },
        { id: 'm3', kind: 'activeWindow', edge: 'top', position: 0.52, detached: true },
    ], 'top');
    pls = L.groupSelectedModules(pls, ['m0', 'm1', 'm2', 'm3'], W, H, opts, 1).placements;
    const bg = L.bendGroupAtCorner(pls, ['m2', 'm3'], 'topRight', 'top', W, H, opts, 1, 0.5);
    assert.equal(bg.rejected, '');
    assert.notEqual(L.explicitGroupId(bg.placements.find(p => p.id === 'm0')), L.explicitGroupId(bg.placements.find(p => p.id === 'm2')));
    const mSub = L.measureCornerTrainSpans(pls, ['m2', 'm3'], 'topRight', W, H, opts, 1);
    const st = L.slideTrainAroundCorner(pls, ['m2', 'm3'], 'topRight', mSub.spans[0] * 0.5, W, H, opts, 1);
    assert.equal(st.rejected, '');
    assert.notEqual(L.explicitGroupId(st.placements.find(p => p.id === 'm0')), L.explicitGroupId(st.placements.find(p => p.id === 'm2')));

    const bAlign = L.checkedBatch(pls, ['m3'], 'alignment', 'end', W, H, opts, 1);
    assert.equal(bAlign.rejected, '');
    assert.equal(L.explicitGroupId(bAlign.placements.find(p => p.id === 'm3')), '');
    const bCw = L.checkedBatch(pls, ['m2'], 'cornerWrap', true, W, H, opts, 1);
    assert.equal(bCw.rejected, '');
    assert.equal(L.explicitGroupId(bCw.placements.find(p => p.id === 'm2')), '');
    const aMove = L.alignEdgeModules(pls, ['m0'], 'top', 'mirror', W, H, opts, 1);
    assert.equal(aMove.rejected, '');
    assert.equal(L.explicitGroupId(aMove.placements.find(p => p.id === 'm0')), '');

    const cwSeed = L.bendGroupAtCorner(pls, ['m2', 'm0', 'm1', 'm3'], 'topLeft', 'top', W, H, opts, 1, 0.25).placements;
    const bCorner = L.checkedBatch(cwSeed, ['m2'], 'corner', 'topRight', W, H, opts, 1);
    assert.equal(bCorner.rejected, '');
    assert.equal(L.explicitGroupId(bCorner.placements.find(p => p.id === 'm2')), '');
}

// 8. Vertical & horizontal arm "5 px gap" snap + spacing guide parity against cornerWrap across all 4 corners
for (const corner of ['topLeft', 'topRight', 'bottomLeft', 'bottomRight']) {
    const ce = L.cornerEdges(corner);
    const ct = L.cornerTargetPlacement(corner);
    for (const armEdge of [ce.horizontal, ce.vertical]) {
        const horiz = armEdge === 'top' || armEdge === 'bottom';
        const atStart = horiz ? ce.hStart : ce.vStart;
        const edgeLen = horiz ? W : H;
        let pls = L.normalize([
            { id: 'cw', kind: 'cava', edge: ct.edge, position: ct.position, cornerWrap: true, cornerSlide: 0.50, detached: true },
            { id: 'g1', kind: 'distroIcon', edge: armEdge, position: 0.45, detached: true },
            { id: 'g2', kind: 'clock', edge: armEdge, position: 0.52, detached: true },
        ], armEdge);
        pls = L.groupSelectedModules(pls, ['g1', 'g2'], W, H, opts, 1).placements;
        const recs = L.geometry(pls, W, H, opts, 1);
        const rCw = recs.find(r => r.id === 'cw');
        const rG1 = recs.find(r => r.id === 'g1');
        const rG2 = recs.find(r => r.id === 'g2');
        const totalSpan = (rG2.along + rG2.span) - rG1.along;
        const reserve = horiz ? rCw.wrapReserveH : rCw.wrapReserveV;
        const targetStart = atStart ? (reserve + 4) : (edgeLen - reserve - totalSpan - 4);
        const primCoord = targetStart + rG1.span * 0.5;
        const px = horiz ? primCoord : (armEdge === 'left' ? 20 : W - 20);
        const py = horiz ? (armEdge === 'top' ? 20 : H - 20) : primCoord;
        const mv = L.checkedGroupMove(pls, ['g1', 'g2'], 'g1', px, py, W, H,
            Object.assign({}, opts, { dragEdge: armEdge, preserveGroupTightGap: true }), 1, true, recs);
        assert.equal(mv.rejected, '', `snap parity corner=${corner} arm=${armEdge}: ${mv.rejected}`);
        assert.ok(mv.guides.some(g => g.label === '5 px gap'), `missing "5 px gap" guide on ${corner}/${armEdge}`);
        assert.ok(mv.guides.some(g => g.kind === 'spacing' && g.gapPx === 5), `missing 5px spacing guide on ${corner}/${armEdge}`);
    }
}

// 9. Pre-move legacy stale-groupId healing when dragging the detached SINGLE module back near its former group
{
    const staleCw = L.normalize([
        { id: 'cava', kind: 'cava', edge: 'top', position: 0.05, cornerWrap: true, cornerSlide: 0.50, detached: true, groupId: 'grp-s' },
        { id: 'l', kind: 'distroIcon', edge: 'top', position: 0.14, detached: true, groupId: 'grp-s' },
        { id: 'r', kind: 'resources', edge: 'top', position: 0.20, detached: true, groupId: 'grp-s' },
    ], 'top');
    const mC = L.measureCornerTrainSpans(staleCw, ['cava'], 'topLeft', W, H, opts, 1);
    const slid = L.slideTrainAroundCorner(staleCw, ['cava'], 'topLeft', mC.spans[0] * 0.15, W, H, opts, 1);
    assert.equal(slid.rejected, '');
    assert.equal(L.explicitGroupId(slid.placements.find(p => p.id === 'cava')), '', 'stale cava slid toward group must heal');
    const str = L.straightenModuleToPoint(staleCw, 'cava', 210, 20, W, H, opts, 1, false);
    assert.equal(str.rejected, '');
    assert.equal(L.explicitGroupId(str.placements.find(p => p.id === 'cava')), '', 'stale cava straightened near group must heal');

    const staleLin = L.normalize([
        { id: 'm0', kind: 'clock', edge: 'top', position: 0.70, detached: true, groupId: 'grp-sl' },
        { id: 'm1', kind: 'distroIcon', edge: 'top', position: 0.25, detached: true, groupId: 'grp-sl' },
        { id: 'm2', kind: 'resources', edge: 'top', position: 0.30, detached: true, groupId: 'grp-sl' },
    ], 'top');
    const rSL = L.geometry(staleLin, W, H, opts, 1);
    const rM2 = rSL.find(r => r.id === 'm2');
    const rM0 = rSL.find(r => r.id === 'm0');
    const mvLin = L.checkedMove(staleLin, 'm0', rM2.along + rM2.span + 5 + rM0.span * 0.5, 20, W, H, opts, 1, true);
    assert.equal(mvLin.rejected || '', '');
    assert.equal(L.explicitGroupId(mvLin.placements.find(p => p.id === 'm0')), '', 'stale linear m0 dragged near group must heal');
}

// 10. Linear group detachFromGroup -> drag remaining group flush & past straight-edge detached module (gap=0 & gap=5, attached/detached, edgeJoin T/F)
for (const gapVal of [0, 5]) {
    for (const legJoin of [false, true]) {
        for (const det of [true, false]) {
            const mOpts = Object.assign({}, opts, {
                gap: gapVal,
                edgeJoinModules: { top: legJoin, right: false, bottom: false, left: false },
            });
            let pls = L.normalize([
                { id: 'm0', kind: 'cava', edge: 'top', position: 0.25, detached: det },
                { id: 'm1', kind: 'distroIcon', edge: 'top', position: 0.27, detached: det },
                { id: 'm2', kind: 'resources', edge: 'top', position: 0.30, detached: det },
                { id: 'm3', kind: 'activeWindow', edge: 'top', position: 0.36, detached: det },
            ], 'top');
            if (!legJoin)
                pls = L.groupSelectedModules(pls, ['m0', 'm1', 'm2', 'm3'], W, H, mOpts, 1).placements;
            const recs0 = L.geometry(pls, W, H, mOpts, 1);
            const rM0 = recs0.find(r => r.id === 'm0');
            const dRes = L.detachFromGroup(pls, 'm0', ['m0', 'm1', 'm2', 'm3'], rM0.along + rM0.span * 0.5, 140, W, H, mOpts, 1);
            assert.equal(dRes.rejected, '', `linear detach gap=${gapVal} legJoin=${legJoin} det=${det}: ${dRes.rejected}`);
            const recs1 = L.geometry(dRes.placements, W, H, mOpts, 1);
            const rDet = recs1.find(r => r.id === 'm0');
            const rM1 = recs1.find(r => r.id === 'm1');
            for (const offset of [-60, 0, gapVal, 60]) {
                const mv = L.checkedGroupMove(dRes.placements, ['m1', 'm2', 'm3'], 'm1',
                    rDet.along + rDet.span + offset + rM1.span * 0.5, 20, W, H,
                    Object.assign({}, mOpts, { dragEdge: 'top', preserveGroupTightGap: true }), 1, true, recs1);
                assert.equal(mv.rejected, '', `linear proximity drag gap=${gapVal} legJoin=${legJoin} det=${det} off=${offset}: ${mv.rejected}`);
                const grps = L.moduleGroups(L.geometry(mv.placements, W, H, mOpts, 1), W, H, mOpts);
                assert.equal(grps.length, 1);
                assert.equal(Array.from(grps[0].memberIds).includes('m0'), false);
            }
        }
    }
}

console.log('NODE_GROUP_DETACH_PROXIMITY_DRAG_PASS');
"""


def run_node_tests() -> None:
    res = subprocess.run(
        ["node"],
        input=NODE_TEST,
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        timeout=25,
    )
    if res.returncode != 0 or "NODE_GROUP_DETACH_PROXIMITY_DRAG_PASS" not in res.stdout:
        print(res.stdout)
        print(res.stderr, file=sys.stderr)
        raise SystemExit(f"Node unit test failed (rc={res.returncode})")
    print("NODE_GROUP_DETACH_PROXIMITY_DRAG_PASS")


def _make_panelwindow_free_stub(rel_path: str) -> str:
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
        if ptype == "bool": default = "false"
        elif ptype in ("int", "real", "double"): default = "0"
        elif ptype == "string": default = '""'
        elif ptype in ("var", "Item", "QtObject", "Component"): default = "null"
        elif ptype == "color": default = '"transparent"'
        else: continue
        lines.append(f"    property {ptype} {pname}: {default}")
    lines.append("    default property alias _stubContent: host.data")
    lines.append("    function open() {}")
    lines.append("    function close() {}")
    lines.append("    function popup() {}")
    lines.append("    function toggle() {}")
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


def run_qml_runtime_tests() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-group-detach-drag-") as tmp:
        tmp_path = Path(tmp)
        for entry in ["services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"]:
            (tmp_path / entry).symlink_to(ROOT / entry)
        stubs = {
            "modules/bar/StyledPopup.qml": _make_panelwindow_free_stub("modules/bar/StyledPopup.qml"),
            "modules/common/widgets/ContextMenu.qml": _make_panelwindow_free_stub("modules/common/widgets/ContextMenu.qml"),
        }
        _copy_modules_with_stubs(ROOT / "modules", tmp_path / "modules", stubs)
        cfg = tmp_path / "config/alis"
        cfg.mkdir(parents=True)
        data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        data["panelFamily"] = "abyss"
        data["abyss"]["companion"]["enabled"] = False
        data["shellUpdates"]["enabled"] = False
        (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")
        harness = tmp_path / "shell.qml"
        harness.write_text(
            '''import QtQuick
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
    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
    }
    function fail(msg) {
        console.error("FAIL: " + msg)
        Qt.exit(1)
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: stage.width
        implicitHeight: stage.height
        color: "transparent"

        Item {
            id: stage
            width: 1440
            height: 900

            AbyssSurfaceController {
                id: controller
                outputWidth: stage.width
                outputHeight: stage.height
                presentationItem: stage
                edgeInsets: ({ left: 12, top: 10, right: 12, bottom: 12 })
            }

            AbyssBar {
                id: editBar
                anchors.fill: parent
                outputName: "TEST-DETACH-DRAG"
                edge: "top"
                editing: true
                liquidController: controller
                draftPlacements: editor.draft
                draftOptions: editor.draftOptions
            }

            AbyssEdgeEditor {
                id: editor
                anchors.fill: parent
                visible: true
                outputName: "TEST-DETACH-DRAG"
                moduleLayer: editBar
                controller: controller
                edgeInsets: ({ left: 12, top: 10, right: 12, bottom: 12 })
                detachHoldDurationMs: 140
                islandHoldDurationMs: 140
            }
        }
    }

    property int step: 0
    property int waitTicks: 0
    property real savedLauncherX: 0

    Timer {
        id: driver
        interval: 80
        repeat: true
        running: true
        onTriggered: {
            try {
                if (root.step === 0) {
                    editor.begin()
                    editor.gap = 5
                    editor.editingEdge = "top"
                    editor.edgeJoinModules = ({ top: false, right: false, bottom: false, left: false })
                    editor.edgeWidthAffectsModules = ({ top: false, right: false, bottom: false, left: false })
                    const seed = Layout.normalize([
                        { id: "cava", kind: "cava", edge: "top", position: 0.05, cornerWrap: true, cornerSlide: 0.20, detached: true, groupId: "grp-tl", autoHide: true },
                        { id: "launcher", kind: "distroIcon", edge: "top", position: 0.12, detached: true, groupId: "grp-tl" },
                        { id: "res", kind: "resources", edge: "top", position: 0.18, detached: true, groupId: "grp-tl" },
                        { id: "win", kind: "activeWindow", edge: "top", position: 0.26, detached: true, groupId: "grp-tl" }
                    ], "top")
                    const bent = Layout.bendGroupAtCorner(seed, ["cava", "launcher", "res", "win"], "topLeft", "top", stage.width, stage.height, editor._actionLayoutOptions(), 1, 0.20)
                    if (bent.rejected)
                        return root.fail("Seed bendGroupAtCorner failed: " + bent.rejected)
                    editor.draft = bent.placements
                    editor.refreshHandles()
                    root.step = 1
                    return
                }

                // Case 1: Video scenario — drag cava alone to corner center (0.50), then drag TOP-3 close to cava
                if (root.step === 1) {
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].memberIds.length !== 4 || !editor.editorGroups[0].cornerWrap)
                        return root.fail("Expected initial TL-4 corner-bent group, got " + JSON.stringify(editor.editorGroups))
                    const rCava0 = editBar.layoutRecords.find(r => r && r.id === "cava")
                    if (!rCava0) return
                    const sx = rCava0.wrapHorizontalRect.x + rCava0.wrapHorizontalRect.width * 0.5
                    const sy = rCava0.wrapHorizontalRect.y + rCava0.wrapHorizontalRect.height * 0.5
                    editor.select("cava")
                    editor.startDrag("cava", sx, sy)
                    const mCava = Layout.measureCornerTrainSpans(editor.draft, ["cava"], "topLeft", stage.width, stage.height, editor._actionLayoutOptions(), 1)
                    const targetU = (mCava.spans[0] * 0.5) - editor._dragCornerTrainGrabDeltaU
                    const moveX = targetU >= 0 ? 24 : (24 - targetU)
                    const moveY = targetU >= 0 ? (24 + targetU) : 24
                    editor.move("cava", moveX, moveY, true)
                    editor.endDrag()
                    root.step = 2
                    return
                }

                if (root.step === 2) {
                    const pCava = editor.draft.find(p => p && p.id === "cava")
                    if (!pCava || pCava.cornerWrap !== true)
                        return root.fail("cava should stay cornerWrap after sliding to center")
                    if ("groupId" in pCava && String(pCava.groupId || "").length > 0)
                        return root.fail("cava retained stale groupId after detaching by drag: " + JSON.stringify(pCava))
                    if (editor.editorGroups.length !== 1 || JSON.stringify(editor.editorGroups[0].memberIds) !== JSON.stringify(["launcher", "res", "win"]))
                        return root.fail("Expected detached TOP-3 group after sliding cava, got " + JSON.stringify(editor.editorGroups))

                    const rLaun = editBar.layoutRecords.find(r => r && r.id === "launcher")
                    const rCava = editBar.layoutRecords.find(r => r && r.id === "cava")
                    if (!rLaun || !rCava) return root.fail("Missing layout records after cava detach")
                    root.savedLauncherX = rLaun.along

                    // Select TOP-3 and drag LEFT across multiple steps right up to and into occupied topLeft corner
                    editor.selectGroup(["launcher", "res", "win"])
                    const gx0 = rLaun.content.x + rLaun.content.width * 0.5
                    const gy0 = rLaun.content.y + rLaun.content.height * 0.5
                    editor.startDrag("launcher", gx0, gy0)
                    const steps = [gx0 - 10, gx0 - 20, gx0 - 35, gx0 - 60, 24]
                    for (let i = 0; i < steps.length; ++i) {
                        editor.move("launcher", steps[i], gy0, true)
                        if (editor.feedback.length > 0)
                            return root.fail("Case 1 drag step " + i + " set error feedback: " + editor.feedback)
                        if (editor.guides.some(g => g && g.label === "Corner"))
                            return root.fail("Case 1 drag step " + i + " emitted phantom Corner guide for occupied corner")
                        if (editor.editorGroups.length !== 1 || editor.editorGroups[0].memberIds.length !== 3)
                            return root.fail("Case 1 drag step " + i + " corrupted editorGroups: " + JSON.stringify(editor.editorGroups))
                    }
                    editor.endDrag()
                    root.waitTicks = 0
                    root.step = 3
                    return
                }

                if (root.step === 3) {
                    if (editor._dragging && ++root.waitTicks < 20)
                        return
                    if (editor._dragging)
                        return root.fail("Case 1 endDrag did not settle")
                    if (editor.feedback.length > 0)
                        return root.fail("Case 1 feedback stuck after endDrag settle: " + editor.feedback)
                    if (editor.editorGroups.length !== 1 || JSON.stringify(editor.editorGroups[0].memberIds) !== JSON.stringify(["launcher", "res", "win"]))
                        return root.fail("Case 1 post-settle editorGroups mismatch: " + JSON.stringify(editor.editorGroups))
                    const rCava = editBar.layoutRecords.find(r => r && r.id === "cava")
                    const rLaun = editBar.layoutRecords.find(r => r && r.id === "launcher")
                    const rRes = editBar.layoutRecords.find(r => r && r.id === "res")
                    const rWin = editBar.layoutRecords.find(r => r && r.id === "win")
                    if (!(rLaun.along < root.savedLauncherX - 5))
                        return root.fail("Case 1 TOP-3 did not actually move closer to cava: before=" + root.savedLauncherX + " after=" + rLaun.along)
                    if (rLaun.along < rCava.wrapReserveH - 0.5)
                        return root.fail("Case 1 launcher overlapped cava: launcher=" + rLaun.along + " reserve=" + rCava.wrapReserveH)
                    if (rRes.along < rLaun.along + rLaun.span + 4 || rWin.along < rRes.along + rRes.span + 4)
                        return root.fail("Case 1 group members overlapped: L=" + rLaun.along + "+" + rLaun.span + " R=" + rRes.along + "+" + rRes.span + " W=" + rWin.along)

                    // Case 2: Linear Island Group -> hold-to-detach cava -> WITHOUT releasing, drag cava into topLeft corner -> drag remaining TOP-3 close
                    editor.draft = Layout.normalize([
                        { id: "cava2", kind: "cava", edge: "top", position: 0.25, detached: true, groupId: "grp-lin2" },
                        { id: "l2", kind: "distroIcon", edge: "top", position: 0.30, detached: true, groupId: "grp-lin2" },
                        { id: "r2", kind: "resources", edge: "top", position: 0.36, detached: true, groupId: "grp-lin2" },
                        { id: "w2", kind: "activeWindow", edge: "top", position: 0.44, detached: true, groupId: "grp-lin2" }
                    ], "top")
                    editor.draft = Layout.groupSelectedModules(editor.draft, ["cava2", "l2", "r2", "w2"], stage.width, stage.height, editor._actionLayoutOptions(), 1).placements
                    editor.refreshHandles()
                    root.step = 4
                    return
                }

                if (root.step === 4) {
                    const rc2 = editBar.layoutRecords.find(r => r && r.id === "cava2")
                    if (!rc2) return
                    editor.select("cava2")
                    editor.startDrag("cava2", rc2.content.x + rc2.content.width * 0.5, rc2.content.y + rc2.content.height * 0.5)
                    if (!editor._innerGroupDrag)
                        return root.fail("Case 2 expected _innerGroupDrag=true for linear group member")
                    // Pull straight down outside group to arm hold-to-detach ring
                    editor.move("cava2", rc2.content.x + rc2.content.width * 0.5, rc2.content.y + 110, true)
                    if (!editor._detachHoldActive)
                        return root.fail("Case 2 pull outside linear group did not arm detach hold ring")
                    root.waitTicks = 0
                    root.step = 5
                    return
                }

                if (root.step === 5) {
                    if (editor._detachHoldActive && ++root.waitTicks < 35)
                        return
                    if (editor._innerGroupDrag)
                        return root.fail("Case 2 detach hold did not complete")
                    // Continue SAME drag gesture (no endDrag!) straight into topLeft corner so cava2 bends
                    editor.move("cava2", 160, 24, true)
                    editor.move("cava2", 24, 24, false)
                    editor.endDrag()
                    const pCava2 = editor.draft.find(p => p && p.id === "cava2")
                    if (!pCava2 || pCava2.cornerWrap !== true)
                        return root.fail("Case 2 post-detach drag into topLeft did not bend cava2: " + JSON.stringify(pCava2))
                    if ("groupId" in pCava2 && String(pCava2.groupId || "").length > 0)
                        return root.fail("Case 2 stale _dragOrigin resurrected groupId on cava2: " + JSON.stringify(pCava2))
                    if (editor.editorGroups.length !== 1 || JSON.stringify(editor.editorGroups[0].memberIds) !== JSON.stringify(["l2", "r2", "w2"]))
                        return root.fail("Case 2 expected remaining [l2,r2,w2] group, got " + JSON.stringify(editor.editorGroups))

                    // Now drag remaining [l2, r2, w2] left right up against cava2!
                    const rl2 = editBar.layoutRecords.find(r => r && r.id === "l2")
                    editor.selectGroup(["l2", "r2", "w2"])
                    editor.startDrag("l2", rl2.content.x + rl2.content.width * 0.5, rl2.content.y + rl2.content.height * 0.5)
                    editor.move("l2", 80, 24, true)
                    editor.move("l2", 24, 24, true)
                    editor.endDrag()
                    root.waitTicks = 0
                    root.step = 6
                    return
                }

                if (root.step === 6) {
                    if (editor._dragging && ++root.waitTicks < 20)
                        return
                    if (editor.feedback.length > 0)
                        return root.fail("Case 2 group proximity drag errored: " + editor.feedback)
                    if (editor.editorGroups.length !== 1 || JSON.stringify(editor.editorGroups[0].memberIds) !== JSON.stringify(["l2", "r2", "w2"]))
                        return root.fail("Case 2 post-drag editorGroups mismatch: " + JSON.stringify(editor.editorGroups))

                    // Case 3: Pre-existing legacy stale-groupId fixture loaded directly into editor
                    editor.draft = Layout.normalize([
                        { id: "cava3", kind: "cava", edge: "top", position: 0.05, cornerWrap: true, cornerSlide: 0.50, detached: true, groupId: "grp-stale" },
                        { id: "l3", kind: "distroIcon", edge: "top", position: 0.16, detached: true, groupId: "grp-stale" },
                        { id: "r3", kind: "resources", edge: "top", position: 0.24, detached: true, groupId: "grp-stale" },
                        { id: "w3", kind: "activeWindow", edge: "top", position: 0.34, detached: true, groupId: "grp-stale" }
                    ], "top")
                    editor.refreshHandles()
                    root.step = 7
                    return
                }

                if (root.step === 7) {
                    const rl3 = editBar.layoutRecords.find(r => r && r.id === "l3")
                    if (!rl3) return
                    editor.selectGroup(["l3", "r3", "w3"])
                    editor.startDrag("l3", rl3.content.x + rl3.content.width * 0.5, rl3.content.y + rl3.content.height * 0.5)
                    editor.move("l3", 100, 24, true)
                    editor.move("l3", 24, 24, true)
                    editor.endDrag()
                    root.waitTicks = 0
                    root.step = 8
                    return
                }

                if (root.step === 8) {
                    if (editor._dragging && ++root.waitTicks < 20)
                        return
                    if (editor.feedback.length > 0)
                        return root.fail("Case 3 legacy stale fixture errored: " + editor.feedback)
                    const pCava3 = editor.draft.find(p => p && p.id === "cava3")
                    if ("groupId" in pCava3 && String(pCava3.groupId || "").length > 0)
                        return root.fail("Case 3 legacy stale cava3.groupId was not healed: " + JSON.stringify(pCava3))
                    if (editor.editorGroups.length !== 1 || JSON.stringify(editor.editorGroups[0].memberIds) !== JSON.stringify(["l3", "r3", "w3"]))
                        return root.fail("Case 3 legacy stale fixture corrupted editorGroups: " + JSON.stringify(editor.editorGroups))

                    // Case 4: Undo after drag-detach (with edgeSizes.top=0.85 & outputOnly=true) restores full TL-4 + Esc mid-drag cancel restores pre-drag groupId
                    editor.outputOnly = true
                    editor.edgeSizes = ({ top: 0.85, right: 1, bottom: 1, left: 1 })
                    const uSeed = Layout.normalize([
                        { id: "uc", kind: "cava", edge: "top", position: 0.05, cornerWrap: true, cornerSlide: 0.15, detached: true, groupId: "grp-u", autoHide: true },
                        { id: "ul", kind: "distroIcon", edge: "top", position: 0.12, detached: true, groupId: "grp-u" },
                        { id: "ur", kind: "resources", edge: "top", position: 0.18, detached: true, groupId: "grp-u" },
                        { id: "uw", kind: "activeWindow", edge: "top", position: 0.26, detached: true, groupId: "grp-u" }
                    ], "top")
                    editor.draft = Layout.bendGroupAtCorner(uSeed, ["uc", "ul", "ur", "uw"], "topLeft", "top", stage.width, stage.height, editor._actionLayoutOptions(), 1, 0.15).placements
                    editor.refreshHandles()
                    editor.rememberHistory()
                    root.step = 9
                    return
                }

                if (root.step === 9) {
                    const rUc = editBar.layoutRecords.find(r => r && r.id === "uc")
                    if (!rUc) return
                    editor.select("uc")
                    editor.startDrag("uc", rUc.wrapHorizontalRect.x + 20, rUc.wrapHorizontalRect.y + 10)
                    const mUc = Layout.measureCornerTrainSpans(editor.draft, ["uc"], "topLeft", stage.width, stage.height, editor._actionLayoutOptions(), 1)
                    const tU = (mUc.spans[0] * 0.5) - editor._dragCornerTrainGrabDeltaU
                    editor.move("uc", tU >= 0 ? 24 : (24 - tU), tU >= 0 ? (24 + tU) : 24, true)
                    editor.endDrag()
                    root.step = 10
                    return
                }

                if (root.step === 10) {
                    if (Layout.explicitGroupId(editor.draft.find(p => p && p.id === "uc")))
                        return root.fail("Case 4 uc did not detach on drag")
                    editor.undo()
                    if (Layout.explicitGroupId(editor.draft.find(p => p && p.id === "uc")) !== "grp-u")
                        return root.fail("Case 4 undo did not restore uc groupId=grp-u")
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].memberIds.length !== 4)
                        return root.fail("Case 4 undo did not restore full 4-member TL-4 group: " + JSON.stringify(editor.editorGroups.map(g => g.memberIds)))

                    // Esc mid-drag cancel after single-module checkedMove detach must restore pre-drag groupId
                    const rUw = editBar.layoutRecords.find(r => r && r.id === "uw")
                    if (!rUw) return root.fail("Case 4 missing uw record")
                    editor.select("uw")
                    editor.startDrag("uw", rUw.content.x + rUw.content.width * 0.5, rUw.content.y + rUw.content.height * 0.5)
                    editor.move("uw", 900, 24, false)
                    if (Layout.explicitGroupId(editor.draft.find(p => p && p.id === "uw")))
                        return root.fail("Case 4 uw should detach mid-drag")
                    if (!editor.handleInputSubEscape())
                        return root.fail("Case 4 Esc was not handled mid-drag")
                    if (Layout.explicitGroupId(editor.draft.find(p => p && p.id === "uw")) !== "grp-u")
                        return root.fail("Case 4 Esc cancel did not restore pre-drag groupId on uw")

                    // Case 5: Legacy stale single-module drag (linear m0 dragged close to [m1, m2]) heals instead of re-absorbing
                    editor.draft = Layout.normalize([
                        { id: "sm0", kind: "clock", edge: "top", position: 0.70, detached: true, groupId: "grp-sm" },
                        { id: "sm1", kind: "distroIcon", edge: "top", position: 0.25, detached: true, groupId: "grp-sm" },
                        { id: "sm2", kind: "resources", edge: "top", position: 0.30, detached: true, groupId: "grp-sm" }
                    ], "top")
                    editor.refreshHandles()
                    root.step = 11
                    return
                }

                if (root.step === 11) {
                    const rSm0 = editBar.layoutRecords.find(r => r && r.id === "sm0")
                    const rSm2 = editBar.layoutRecords.find(r => r && r.id === "sm2")
                    if (!rSm0 || !rSm2) return
                    editor.select("sm0")
                    editor.startDrag("sm0", rSm0.content.x + rSm0.content.width * 0.5, rSm0.content.y + rSm0.content.height * 0.5)
                    editor.move("sm0", rSm2.along + rSm2.span + 5 + rSm0.span * 0.5, 24, true)
                    editor.endDrag()
                    if (Layout.explicitGroupId(editor.draft.find(p => p && p.id === "sm0")))
                        return root.fail("Case 5 dragging stale linear sm0 close to [sm1,sm2] re-absorbed it instead of healing")
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].memberIds.length !== 2)
                        return root.fail("Case 5 editorGroups corrupted after stale linear drag: " + JSON.stringify(editor.editorGroups.map(g => g.memberIds)))

                    console.info("QML_GROUP_DETACH_PROXIMITY_DRAG_PASS")
                    driver.stop()
                    Qt.quit()
                }
            } catch (e) {
                root.fail(e.message + "\n" + (e.stack || ""))
            }
        }
    }
}
''',
            encoding="utf-8",
        )
        env = dict(os.environ)
        env.pop("WAYLAND_DISPLAY", None)
        env.pop("DISPLAY", None)
        env.pop("QT_QUICK_BACKEND", None)
        env["QT_QPA_PLATFORM"] = "offscreen"
        env["XDG_CONFIG_HOME"] = str(tmp_path / "config")
        env["XDG_STATE_HOME"] = str(tmp_path / "state")
        env["XDG_CACHE_HOME"] = str(tmp_path / "cache")
        env["QML_XHR_ALLOW_FILE_READ"] = "1"
        res = subprocess.run(["qs", "-p", str(harness)], cwd=str(tmp_path), env=env, capture_output=True, text=True, timeout=45)
        combined = res.stdout + "\n" + res.stderr
        bad = ["FAIL:", "TypeError:", "ReferenceError:", "Binding loop", "Cannot assign"]
        if res.returncode != 0 or "QML_GROUP_DETACH_PROXIMITY_DRAG_PASS" not in combined or any(b in combined for b in bad):
            print(combined, file=sys.stderr)
            raise SystemExit(f"QML runtime test failed (rc={res.returncode})")
        print("QML_GROUP_DETACH_PROXIMITY_DRAG_PASS")


def run_native_pointer_tests() -> None:
    sys.path.insert(0, str(ROOT / "scripts"))
    from native_test_session import private_wayland, run_qs

    with tempfile.TemporaryDirectory(prefix="alis-real-mouse-detach-prox-") as name:
        folder = Path(name)
        for entry in ["modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(
            r'''pragma ComponentBehavior: Bound
import QtQuick
import QtTest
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
    property int checks: 0
    Component.onCompleted: Quickshell.watchFiles = false
    AbyssSurfaceController { id: liquid }
    FloatingWindow {
        visible: true; implicitWidth: 1440; implicitHeight: 900; color: "#111820"
        Item {
            id: scene; anchors.fill: parent
            AbyssBar {
                id: layer; anchors.fill: parent; outputName: "REALPTR-DETACH"; edge: "top"
                editing: editor.visible
                draggedIds: editor._dragging ? editor.targetIds : []
                draftPlacements: !Config.ready ? [] : editor.visible ? editor.draft : null
                draftOptions: editor.visible ? editor.draftOptions : null
                liquidController: liquid
            }
            AbyssEdgeEditor {
                id: editor; anchors.fill: parent; outputName: "REALPTR-DETACH"
                moduleLayer: layer; controller: liquid; visible: GlobalStates.abyssEditing
                islandHoldDurationMs: 160
                detachHoldDurationMs: 160
            }
        }
    }
    TestCase {
        id: test; when: false; optional: true
        function check(v, label) { root.checks++; if (!v) throw new Error(label) }
        function findHandles(item, out) {
            if (!item) return out
            if (item.objectName === "abyssModuleHandle") out.push(item)
            const kids = item.children || []
            for (let i = 0; i < kids.length; ++i) findHandles(kids[i], out)
            return out
        }
        function handleFor(id) {
            return findHandles(editor, []).find(h => h.modelData === id) || null
        }
        function run() {
            try {
                tryCompare(Config, "ready", true, 6000)
                Config.setNestedValues({
                    "panelFamily": "abyss",
                    "performance.reduceAnimations": false,
                    "abyss.modules.configured": true,
                    "abyss.modules.gap": 5,
                    "abyss.modules.edgeSizes": { top: 0.85, right: 1, bottom: 1, left: 1 },
                    "abyss.modules.edgeWidthAffectsModules": { top: false, right: false, bottom: false, left: false },
                    "abyss.modules.edgeJoinModules": { top: false, right: false, bottom: false, left: false },
                    "abyss.modules.placements": [
                        { id: "cava", kind: "cava", edge: "top", position: 0.05, cornerWrap: true, cornerSlide: 0.15, detached: true, groupId: "grp-vid", autoHide: true },
                        { id: "launcher", kind: "distroIcon", edge: "top", position: 0.12, detached: true, groupId: "grp-vid" },
                        { id: "res", kind: "resources", edge: "top", position: 0.18, detached: true, groupId: "grp-vid" },
                        { id: "win", kind: "activeWindow", edge: "top", position: 0.26, detached: true, groupId: "grp-vid" }
                    ]
                })
                GlobalStates.deferredPanelsReady = true
                GlobalStates.abyssEditing = true
                wait(320)

                const bent = Layout.bendGroupAtCorner(
                    editor.draft, ["cava", "launcher", "res", "win"], "topLeft", "top",
                    scene.width, scene.height, editor._actionLayoutOptions(), 1, 0.15)
                check(!bent.rejected, "seed bendGroupAtCorner succeeded: " + bent.rejected)
                editor.draft = bent.placements
                editor.refreshHandles()
                wait(150)
                check(editor.editorGroups.length === 1 && editor.editorGroups[0].memberIds.length === 4 && editor.editorGroups[0].cornerWrap,
                    "initial TL-4 corner-bent group mounted: " + JSON.stringify(editor.editorGroups.map(g => g.memberIds)))

                // 1. Real MouseArea double-step click on cava (1st selects TL-4, 2nd isolates cava) -> drag cava down-left to corner center
                const hCava0 = handleFor("cava")
                check(hCava0 !== null, "cava handle mounted")
                const rCava0 = layer.layoutRecords.find(r => r && r.id === "cava")
                const cavaClickX = (rCava0.wrapHorizontalRect.x + rCava0.wrapHorizontalRect.width * 0.5) - hCava0.x
                const cavaClickY = (rCava0.wrapHorizontalRect.y + rCava0.wrapHorizontalRect.height * 0.5) - hCava0.y
                mouseClick(hCava0, cavaClickX, cavaClickY)
                wait(60)
                check(editor.targetIds.length === 4, "1st click on cava must select whole TL-4 group")
                mouseClick(hCava0, cavaClickX, cavaClickY)
                wait(60)
                check(editor.targetIds.length === 1 && editor.selectedId === "cava", "2nd click on cava must isolate cava")

                const hCavaStart = hCava0.mapToItem(scene, cavaClickX, cavaClickY)
                const mCavaPtr = Layout.measureCornerTrainSpans(editor.draft, ["cava"], "topLeft", scene.width, scene.height, editor._actionLayoutOptions(), 1)
                const targetDeltaU = mCavaPtr.spans[0] * (0.50 - 0.15)
                const halfShift = targetDeltaU * 0.5
                mousePress(hCava0, cavaClickX, cavaClickY)
                wait(40)
                for (let s = 1; s <= 6; ++s) {
                    const mx = Math.max(16, hCavaStart.x - halfShift * s / 6)
                    const my = hCavaStart.y + halfShift * s / 6
                    mouseMove(scene, mx, my, 0)
                    wait(25)
                }
                mouseRelease(scene, Math.max(16, hCavaStart.x - halfShift), hCavaStart.y + halfShift)
                wait(120)

                const pCavaDet = editor.draft.find(p => p && p.id === "cava")
                check(pCavaDet && pCavaDet.cornerWrap === true, "cava stays corner-wrapped after drag")
                check(!Layout.explicitGroupId(pCavaDet), "real mouse drag of cava must clear stale groupId: " + JSON.stringify(pCavaDet))
                check(editor.editorGroups.length === 1 && JSON.stringify(editor.editorGroups[0].memberIds) === JSON.stringify(["launcher", "res", "win"]),
                    "editorGroups must cleanly split into TOP-3: " + JSON.stringify(editor.editorGroups.map(g => g.memberIds)))

                // 2. Real MouseArea drag of TOP-3 left flush against cava AND into occupied topLeft corner
                const hLaun = handleFor("launcher")
                check(hLaun !== null, "launcher handle mounted")
                const rLaun0 = layer.layoutRecords.find(r => r && r.id === "launcher")
                const rCava1 = layer.layoutRecords.find(r => r && r.id === "cava")
                const launBeforeX = rLaun0.along
                const lp = hLaun.mapToItem(scene, hLaun.width * 0.5, hLaun.height * 0.5)
                mousePress(hLaun, hLaun.width * 0.5, hLaun.height * 0.5)
                wait(40)
                check(editor.targetIds.length === 3, "pressing launcher must select TOP-3 group")
                for (let s = 1; s <= 10; ++s) {
                    const tx = Math.max(18, lp.x - s * 12)
                    mouseMove(scene, tx, lp.y, 0)
                    wait(25)
                    check(editor.feedback.length === 0, "real TOP-3 proximity drag step " + s + " errored: " + editor.feedback)
                    check(!editor.guides.some(g => g && g.label === "Corner"), "phantom Corner guide on occupied corner at step " + s)
                }
                mouseRelease(scene, Math.max(18, lp.x - 120), lp.y)
                wait(150)

                check(editor.feedback.length === 0, "TOP-3 feedback stuck after release: " + editor.feedback)
                check(editor.editorGroups.length === 1 && JSON.stringify(editor.editorGroups[0].memberIds) === JSON.stringify(["launcher", "res", "win"]),
                    "TOP-3 group corrupted after real pointer proximity drag: " + JSON.stringify(editor.editorGroups.map(g => g.memberIds)))
                const rLaunAfter = layer.layoutRecords.find(r => r && r.id === "launcher")
                check(rLaunAfter.along < launBeforeX - 5, "TOP-3 must move closer to cava: before=" + launBeforeX + " after=" + rLaunAfter.along)
                check(rLaunAfter.along >= rCava1.wrapReserveH - 0.5, "launcher must not overlap cava")

                // 3. Real MouseArea linear hold-to-detach -> release -> real mouse drag of remaining group flush against detached module
                let linSeed = Layout.normalize([
                    { id: "lm1", kind: "clock", edge: "top", position: 0.35, detached: true },
                    { id: "lm2", kind: "weather", edge: "top", position: 0.42, detached: true },
                    { id: "lm3", kind: "battery", edge: "top", position: 0.50, detached: true }
                ], "top")
                linSeed = Layout.groupSelectedModules(linSeed, ["lm1", "lm2", "lm3"], scene.width, scene.height, editor._actionLayoutOptions(), 1).placements
                editor.draft = linSeed
                editor.clearSelection()
                editor.refreshHandles()
                wait(150)

                const hLm1 = handleFor("lm1")
                check(hLm1 !== null, "lm1 handle mounted")
                mouseClick(hLm1, hLm1.width * 0.5, hLm1.height * 0.5)
                wait(50)
                mouseClick(hLm1, hLm1.width * 0.5, hLm1.height * 0.5)
                wait(50)
                check(editor.targetIds.length === 1 && editor.selectedId === "lm1", "2nd click isolates lm1")
                const lm1p = hLm1.mapToItem(scene, hLm1.width * 0.5, hLm1.height * 0.5)
                mousePress(hLm1, hLm1.width * 0.5, hLm1.height * 0.5)
                wait(40)
                for (let s = 1; s <= 5; ++s) {
                    mouseMove(scene, lm1p.x, lm1p.y + s * 24, 0)
                    wait(20)
                }
                tryVerify(() => !editor._innerGroupDrag && !Layout.explicitGroupId(editor.draft.find(p => p && p.id === "lm1")), 1200,
                    "real mouse hold-to-detach did not detach lm1")
                mouseRelease(scene, lm1p.x, lm1p.y + 120)
                wait(120)

                const hLm2 = handleFor("lm2")
                const rLm1Det = layer.layoutRecords.find(r => r && r.id === "lm1")
                const lm2p = hLm2.mapToItem(scene, hLm2.width * 0.5, hLm2.height * 0.5)
                const destX = rLm1Det.along + rLm1Det.span + 5 + hLm2.width * 0.5
                mousePress(hLm2, hLm2.width * 0.5, hLm2.height * 0.5)
                wait(40)
                check(editor.targetIds.length === 2, "pressing lm2 selects remaining [lm2, lm3] group")
                for (let s = 1; s <= 8; ++s) {
                    const tx = lm2p.x + (destX - lm2p.x) * s / 8
                    mouseMove(scene, tx, lm2p.y, 0)
                    wait(25)
                    check(editor.feedback.length === 0, "real linear proximity drag errored at step " + s + ": " + editor.feedback)
                }
                mouseRelease(scene, destX, lm2p.y)
                wait(140)
                check(editor.feedback.length === 0, "linear proximity drag feedback stuck: " + editor.feedback)
                check(editor.editorGroups.length === 1 && JSON.stringify(editor.editorGroups[0].memberIds) === JSON.stringify(["lm2", "lm3"]),
                    "remaining linear group must stay [lm2, lm3] without re-absorbing lm1: " + JSON.stringify(editor.editorGroups.map(g => g.memberIds)))

                console.info("NATIVE_POINTER_DETACH_PROXIMITY_PASS", root.checks)
            } catch (e) {
                console.error("NATIVE_POINTER_DETACH_PROXIMITY_FAIL:", e.message, e.stack)
            }
            Qt.quit()
        }
    }
    Timer { interval: 100; running: true; onTriggered: test.run() }
}
''',
            encoding="utf-8",
        )
        with private_wayland(folder) as env:
            if env is None:
                print("NATIVE_POINTER_DETACH_PROXIMITY_SKIP (private_wayland unavailable)")
                return
            cfg = folder / "config/alis"
            cfg.mkdir(parents=True, exist_ok=True)
            data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            data["panelFamily"] = "abyss"
            data["abyss"]["companion"]["enabled"] = False
            data["shellUpdates"]["enabled"] = False
            (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")
            result = run_qs(folder, env, timeout=55)
            bad = ["NATIVE_POINTER_DETACH_PROXIMITY_FAIL:", "TypeError:", "ReferenceError:", "Binding loop", "Cannot assign"]
            if result.returncode != 0 or "NATIVE_POINTER_DETACH_PROXIMITY_PASS" not in result.stdout or any(b in result.stdout for b in bad):
                print(result.stdout, file=sys.stderr)
                raise SystemExit(f"Native pointer detach-proximity test failed (rc={result.returncode})")
            print("NATIVE_POINTER_DETACH_PROXIMITY_PASS")


if __name__ == "__main__":
    run_node_tests()
    run_qml_runtime_tests()
    run_native_pointer_tests()
    print("ABYSS_GROUP_DETACH_AND_PROXIMITY_DRAG_ALL_PASS")
