#!/usr/bin/env python3
"""Silent regression test for:
1. Selection-scoped Group Modules (only affects selected 2+ modules, auto-hides button
   when 0 or 1 module is selected, preserves legacy edgeJoinModules groups on upgrade).
2. Removal of retired Bend Module and Island Module toolbar buttons.
3. Hold & drag away from Screen Edges with circular rotating timing ring -> Island Module(s)
   (single module, multi-selection, and whole group) + push to edge rim -> re-attach.
4. Proximity auto-bend when dragging single modules or group modules near a screen corner
   (attached and Island L-bend groups) + automatic straightening when dragging away.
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

const baseOpts = {
    gap: 8,
    size: 1,
    edgeThickness: 12,
    edgeThicknesses: { top: 12, right: 12, bottom: 12, left: 12 },
    edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
    edgeJoinModules: { top: false, right: false, bottom: false, left: false },
    editing: true,
};

// 1. Selection-scoped grouping affects ONLY selected 2+ modules
const sixIslands = L.normalize([
    { id: 'mA', kind: 'distroIcon', edge: 'top', position: 0.30, detached: true },
    { id: 'mB', kind: 'clock', edge: 'top', position: 0.36, detached: true },
    { id: 'mC', kind: 'weather', edge: 'top', position: 0.42, detached: true },
    { id: 'mD', kind: 'battery', edge: 'top', position: 0.48, detached: true },
    { id: 'mE', kind: 'tray', edge: 'top', position: 0.54, detached: true },
    { id: 'mF', kind: 'timer', edge: 'top', position: 0.60, detached: true },
], 'top');
const packedSix = L.alignEdgeModules(sixIslands, sixIslands.map(p => p.id), 'top', 'center', 1920, 1080, baseOpts, 1).placements;

// Reject < 2 selected
assert.ok(L.groupSelectedModules(packedSix, [], 1920, 1080, baseOpts, 1).rejected.length > 0);
assert.ok(L.groupSelectedModules(packedSix, ['mB'], 1920, 1080, baseOpts, 1).rejected.length > 0);

// Group ONLY [mB, mC]
const grpBC = L.groupSelectedModules(packedSix, ['mB', 'mC'], 1920, 1080, baseOpts, 1);
assert.equal(grpBC.rejected, '');
assert.ok(grpBC.groupId.length > 0);
const recsBC = L.geometry(grpBC.placements, 1920, 1080, baseOpts, 1);
const groupsBC = L.moduleGroups(recsBC, 1920, 1080, baseOpts);
assert.equal(groupsBC.length, 1, 'only [mB, mC] must be grouped');
assert.deepEqual(Array.from(groupsBC[0].memberIds), ['mB', 'mC']);
// Verify interior padding dropped ONLY between mB and mC, while adjacent mA & mD stay solo
const byIdBC = Object.fromEntries(recsBC.map(r => [r.id, r]));
assert.equal(byIdBC.mB.padEnd, 0);
assert.equal(byIdBC.mC.padStart, 0);
assert.ok(byIdBC.mA.padEnd > 0 && byIdBC.mA.padStart > 0, 'adjacent unselected mA must remain solo');
assert.ok(byIdBC.mD.padStart > 0 && byIdBC.mD.padEnd > 0, 'adjacent unselected mD must remain solo');

// Group ONLY [mD, mE] -> must stay a SECOND distinct group even though touching mC!
const grpDE = L.groupSelectedModules(grpBC.placements, ['mD', 'mE'], 1920, 1080, baseOpts, 1);
assert.equal(grpDE.rejected, '');
assert.notEqual(grpDE.groupId, grpBC.groupId);
const recsDE = L.geometry(grpDE.placements, 1920, 1080, baseOpts, 1);
const groupsDE = L.moduleGroups(recsDE, 1920, 1080, baseOpts);
assert.equal(groupsDE.length, 2, 'must keep [mB,mC] and [mD,mE] as 2 distinct groups');
assert.deepEqual(Array.from(groupsDE[0].memberIds), ['mB', 'mC']);
assert.deepEqual(Array.from(groupsDE[1].memberIds), ['mD', 'mE']);

// Ungroup ONLY [mB, mC] -> [mD, mE] stays intact!
const ungrpBC = L.ungroupSelectedModules(grpDE.placements, ['mB', 'mC'], 1920, 1080, baseOpts, 1);
assert.equal(ungrpBC.rejected, '');
const groupsAfterUngrp = L.moduleGroups(L.geometry(ungrpBC.placements, 1920, 1080, baseOpts, 1), 1920, 1080, baseOpts);
assert.equal(groupsAfterUngrp.length, 1);
assert.deepEqual(Array.from(groupsAfterUngrp[0].memberIds), ['mD', 'mE']);

// Non-adjacent selection [mA, mF] packs contiguously into 1 clean group without touching [mD, mE]
const grpAF = L.groupSelectedModules(ungrpBC.placements, ['mA', 'mF'], 1920, 1080, baseOpts, 1);
assert.equal(grpAF.rejected, '');
const recsAF = L.geometry(grpAF.placements, 1920, 1080, baseOpts, 1);
assert.equal(L.conflicts(recsAF).length, 0);
const groupsAF = L.moduleGroups(recsAF, 1920, 1080, baseOpts);
assert.equal(groupsAF.length, 2);
assert.ok(groupsAF.some(g => JSON.stringify(g.memberIds.slice().sort()) === JSON.stringify(['mA', 'mF'])));
assert.ok(groupsAF.some(g => JSON.stringify(g.memberIds.slice().sort()) === JSON.stringify(['mD', 'mE'])));

// Attached localSurfaces welds ONLY explicitly grouped members on edgeWidthAffectsModules=false
const attFour = L.normalize([
    { id: 'a1', kind: 'clock', edge: 'top', position: 0.42 },
    { id: 'a2', kind: 'weather', edge: 'top', position: 0.48 },
    { id: 'a3', kind: 'battery', edge: 'top', position: 0.54 },
    { id: 'a4', kind: 'tray', edge: 'top', position: 0.60 },
], 'top');
const packedAtt = L.alignEdgeModules(attFour, ['a1', 'a2', 'a3', 'a4'], 'top', 'center', 1920, 1080, baseOpts, 1).placements;
const attGrouped = L.groupSelectedModules(packedAtt, ['a2', 'a3'], 1920, 1080, baseOpts, 1);
assert.equal(attGrouped.rejected, '');
const attRecs = L.geometry(attGrouped.placements, 1920, 1080, baseOpts, 1);
const attSurfs = L.localSurfaces(attRecs, 1920, 1080, baseOpts, 1, 48);
assert.equal(attSurfs.length, 3, '4 attached modules with 1 pair grouped must yield 3 local surfaces (a1, [a2+a3], a4)');

// Attached explicit group works even when edgeWidthAffectsModules=true
const coupledOpts = { ...baseOpts, edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true } };
const coupledGroups = L.moduleGroups(L.geometry(attGrouped.placements, 1920, 1080, coupledOpts, 1), 1920, 1080, coupledOpts);
assert.equal(coupledGroups.length, 1);
assert.deepEqual(Array.from(coupledGroups[0].memberIds), ['a2', 'a3']);

// Legacy edgeJoinModules migration parity: ungrouping 1 legacy cluster preserves the other legacy cluster
const legacyTwoClusters = L.normalize([
    { id: 'lA', kind: 'clock', edge: 'top', position: 0.15, detached: true },
    { id: 'lB', kind: 'weather', edge: 'top', position: 0.195, detached: true },
    { id: 'lC', kind: 'battery', edge: 'top', position: 0.80, detached: true },
    { id: 'lD', kind: 'tray', edge: 'top', position: 0.85, detached: true },
], 'top');
const legacyOpts = { ...baseOpts, edgeJoinModules: { top: true, right: false, bottom: false, left: false } };
const legacyRecs0 = L.geometry(legacyTwoClusters, 1920, 1080, legacyOpts, 1);
assert.equal(L.moduleGroups(legacyRecs0, 1920, 1080, legacyOpts).length, 2);
const ungrpLegacy = L.ungroupSelectedModules(legacyTwoClusters, ['lA', 'lB'], 1920, 1080, legacyOpts, 1);
assert.equal(ungrpLegacy.rejected, '');
assert.deepEqual(Array.from(ungrpLegacy.clearedEdgeJoinEdges), ['top']);
const postLegacyOpts = { ...baseOpts, edgeJoinModules: { top: false, right: false, bottom: false, left: false } };
const postLegacyGroups = L.moduleGroups(L.geometry(ungrpLegacy.placements, 1920, 1080, postLegacyOpts, 1), 1920, 1080, postLegacyOpts);
assert.equal(postLegacyGroups.length, 1, 'other legacy cluster [lC, lD] must survive ungrouping [lA, lB]');
assert.deepEqual(Array.from(postLegacyGroups[0].memberIds), ['lC', 'lD']);

// Orphan groupId cleanup on remove & partial edge move
const afterRemove = L.checkedBatch(grpBC.placements, ['mB'], 'remove', true, 1920, 1080, baseOpts, 1);
assert.equal(afterRemove.rejected, '');
assert.equal('groupId' in afterRemove.placements.find(p => p.id === 'mC'), false, 'sole survivor must clear orphan groupId');
const afterPartialEdge = L.checkedBatch(grpBC.placements, ['mB'], 'edge', 'bottom', 1920, 1080, baseOpts, 1);
assert.equal(afterPartialEdge.rejected, '');
assert.equal('groupId' in afterPartialEdge.placements.find(p => p.id === 'mB'), false);
assert.equal('groupId' in afterPartialEdge.placements.find(p => p.id === 'mC'), false);

// 2. Corner-bend proximity detection & hysteresis
assert.equal(L.detectCornerZone(30, 30, 1920, 1080, 1, 68, 116, ''), 'topLeft');
assert.equal(L.detectCornerZone(1890, 30, 1920, 1080, 1, 68, 116, ''), 'topRight');
assert.equal(L.detectCornerZone(30, 1050, 1920, 1080, 1, 68, 116, ''), 'bottomLeft');
assert.equal(L.detectCornerZone(1890, 1050, 1920, 1080, 1, 68, 116, ''), 'bottomRight');
assert.equal(L.detectCornerZone(90, 30, 1920, 1080, 1, 68, 116, ''), '', 'outside enterR must not trigger bend');
assert.equal(L.detectCornerZone(90, 30, 1920, 1080, 1, 68, 116, 'topLeft'), 'topLeft', 'hysteresis between enterR and exitR holds corner');
assert.equal(L.detectCornerZone(140, 30, 1920, 1080, 1, 68, 116, 'topLeft'), '', 'past exitR must straighten');

// Single module bend & straighten (preserving detached state)
const singleIsl = L.normalize([{ id: 's1', kind: 'clock', edge: 'top', position: 0.5, detached: true }], 'top');
const bentS1 = L.bendModuleAtCorner(singleIsl, 's1', 'topLeft', 1920, 1080, baseOpts, 1);
assert.equal(bentS1.rejected, '');
assert.equal(bentS1.placements[0].cornerWrap, true);
assert.equal(bentS1.placements[0].detached, true);
assert.equal(L.cornerWrapCorner(bentS1.placements[0]), 'topLeft');
const strS1 = L.straightenModuleToPoint(bentS1.placements, 's1', 20, 500, 1920, 1080, baseOpts, 1, false);
assert.equal(strS1.rejected, '');
assert.equal(Boolean(strS1.placements[0].cornerWrap), false);
assert.equal(strS1.placements[0].detached, true);
assert.equal(strS1.placements[0].edge, 'left');

// Corner-bent Island group + L-arm OSD overlap accuracy + straighten back to linear group
const islPair = L.normalize([
    { id: 'ig1', kind: 'clock', edge: 'top', position: 0.46, detached: true, groupId: 'grp-isl' },
    { id: 'ig2', kind: 'battery', edge: 'top', position: 0.52, detached: true, groupId: 'grp-isl' },
], 'top');
const bentGrp = L.bendGroupAtCorner(islPair, ['ig1', 'ig2'], 'topLeft', 'top', 1920, 1080, baseOpts, 1);
assert.equal(bentGrp.rejected, '');
assert.equal(bentGrp.cornerMemberId, 'ig1');
const bentGrpRecs = L.geometry(bentGrp.placements, 1920, 1080, baseOpts, 1);
assert.equal(L.conflicts(bentGrpRecs).length, 0);
const bentIslandGroups = L.detachedIslandGroups(bentGrpRecs, 1920, 1080, baseOpts);
assert.equal(bentIslandGroups.length, 1, 'corner-bent Island group must form 1 unified group');
assert.equal(bentIslandGroups[0].cornerWrap, true);
assert.equal(bentIslandGroups[0].wrapCorner, 'topLeft');
assert.deepEqual(Array.from(bentIslandGroups[0].memberIds).sort(), ['ig1', 'ig2']);
// OSD far from topLeft corner arms must NOT overlap
assert.equal(L.detachedIslandOverlapRect(bentGrpRecs, 'top', 800, 260, 1920, 1080, baseOpts), null);
// OSD overlapping top arm MUST detect overlap with compact arm depth (not full vertical arm height!)
const topArmOv = L.detachedIslandOverlapRect(bentGrpRecs, 'top', 40, 200, 1920, 1080, baseOpts);
assert.ok(topArmOv !== null);
assert.ok(topArmOv.depth < bentIslandGroups[0].y + bentIslandGroups[0].height, 'top arm overlap depth must match horizontal arm thickness, not full vertical arm');
// Straighten corner-bent group back to bottom edge
const strGrp = L.straightenGroupToPoint(bentGrp.placements, ['ig1', 'ig2'], 'ig1', 960, 1060, 1920, 1080, baseOpts, 1, false);
assert.equal(strGrp.rejected, '');
assert.ok(strGrp.placements.every(p => p.cornerWrap !== true && p.edge === 'bottom' && p.detached === true && p.groupId === 'grp-isl'));
const strIslandGroups = L.detachedIslandGroups(L.geometry(strGrp.placements, 1920, 1080, baseOpts, 1), 1920, 1080, baseOpts);
assert.equal(strIslandGroups.length, 1);
assert.equal(strIslandGroups[0].cornerWrap, false);

// All 4 corners + 3-module group bend & detach/reattach parity (both attached and Island)
const triGrp = L.normalize([
    { id: 't1', kind: 'clock', edge: 'top', position: 0.42, detached: false, groupId: 'grp-tri' },
    { id: 't2', kind: 'weather', edge: 'top', position: 0.48, detached: false, groupId: 'grp-tri' },
    { id: 't3', kind: 'battery', edge: 'top', position: 0.54, detached: false, groupId: 'grp-tri' },
], 'top');
for (const corner of ['topLeft', 'topRight', 'bottomLeft', 'bottomRight']) {
    const bTri = L.bendGroupAtCorner(triGrp, ['t1', 't2', 't3'], corner, corner.startsWith('top') ? 'top' : 'bottom', 1920, 1080, baseOpts, 1);
    assert.equal(bTri.rejected, '', `3-module attached group bend failed at ${corner}`);
    const bRecs = L.geometry(bTri.placements, 1920, 1080, baseOpts, 1);
    assert.equal(L.conflicts(bRecs).length, 0, `conflicts at ${corner}`);
    const bGrps = L.moduleGroups(bRecs, 1920, 1080, baseOpts);
    assert.equal(bGrps.length, 1, `expected 1 bent group at ${corner}`);
    assert.equal(bGrps[0].cornerWrap, true);
    assert.equal(bGrps[0].wrapCorner, corner);
    assert.equal(bGrps[0].memberIds.length, 3);
    // Detach entire corner-bent group -> stays 1 corner-bent Island group -> reattach cleanly
    const detTri = L.checkedBatch(bTri.placements, ['t1', 't2', 't3'], 'detached', true, 1920, 1080, baseOpts, 1, bRecs);
    assert.equal(detTri.rejected, '', `detach bent 3-module group failed at ${corner}`);
    const detGrps = L.detachedIslandGroups(L.geometry(detTri.placements, 1920, 1080, baseOpts, 1), 1920, 1080, baseOpts);
    assert.equal(detGrps.length, 1);
    assert.equal(detGrps[0].cornerWrap, true);
    assert.equal(detGrps[0].wrapCorner, corner);
    assert.equal(detGrps[0].memberIds.length, 3);
    const reattTri = L.checkedBatch(detTri.placements, ['t1', 't2', 't3'], 'detached', false, 1920, 1080, baseOpts, 1);
    assert.equal(reattTri.rejected, '', `reattach bent 3-module group failed at ${corner}`);
}

// Regression 1: Middle-split / middle-ungroup reconciles disconnected groupIds cleanly
{
    const gAll = L.groupSelectedModules(packedSix, ['mA', 'mB', 'mC', 'mD', 'mE', 'mF'], 1920, 1080, baseOpts, 1);
    assert.equal(gAll.rejected, '');
    // Split middle [mD, mE] into their own group -> isolated singleton mF must drop stale groupId!
    const splitMid = L.groupSelectedModules(gAll.placements, ['mD', 'mE'], 1920, 1080, baseOpts, 1);
    assert.equal(splitMid.rejected, '');
    assert.equal('groupId' in splitMid.placements.find(p => p.id === 'mF'), false, 'isolated right singleton mF must clear stale groupId after middle split');
    // Converting surviving [mA, mB, mC] to attached must preserve their 3-member group!
    const leftRecs = L.geometry(splitMid.placements, 1920, 1080, baseOpts, 1);
    const leftConv = L.checkedBatch(splitMid.placements, ['mA', 'mB', 'mC'], 'detached', false, 1920, 1080, baseOpts, 1, leftRecs);
    assert.equal(leftConv.rejected, '');
    const leftGrps = L.moduleGroups(L.geometry(leftConv.placements, 1920, 1080, baseOpts, 1), 1920, 1080, baseOpts);
    assert.equal(leftGrps.length, 2, 'surviving [mA,mB,mC] must remain grouped after converting detached state');
    assert.ok(leftGrps.some(g => g.memberIds.length === 3 && !g.detached));
    // Splitting middle [mC, mD] out of 6-member group by ungrouping must give [mA,mB] and [mE,mF] DISTINCT groupIds!
    const ungrpMid = L.ungroupSelectedModules(gAll.placements, ['mC', 'mD'], 1920, 1080, baseOpts, 1);
    assert.equal(ungrpMid.rejected, '');
    const gAB = ungrpMid.placements.find(p => p.id === 'mA').groupId;
    const gEF = ungrpMid.placements.find(p => p.id === 'mE').groupId;
    assert.ok(gAB && gEF && gAB !== gEF, 'disconnected halves [mA,mB] and [mE,mF] must have distinct groupIds');
}

// Regression 2: bendGroupAtCorner rejects mixed-edge and mixed-detached multi-selections
{
    const mixedEdge = L.normalize([
        { id: 'me1', kind: 'clock', edge: 'top', position: 0.5 },
        { id: 'me2', kind: 'weather', edge: 'bottom', position: 0.5 },
    ], 'top');
    assert.ok(L.bendGroupAtCorner(mixedEdge, ['me1', 'me2'], 'topLeft', 'top', 1920, 1080, baseOpts, 1).rejected.length > 0);
    const mixedDet = L.normalize([
        { id: 'md1', kind: 'clock', edge: 'top', position: 0.45, detached: false },
        { id: 'md2', kind: 'weather', edge: 'top', position: 0.52, detached: true },
    ], 'top');
    assert.ok(L.bendGroupAtCorner(mixedDet, ['md1', 'md2'], 'topLeft', 'top', 1920, 1080, baseOpts, 1).rejected.length > 0);
}

// Regression 3: topRight corner-bent group preserves spatial memberIds order [clock, battery]
{
    const trPair = L.normalize([
        { id: 'trA', kind: 'clock', edge: 'top', position: 0.45, detached: true, groupId: 'grp-tr' },
        { id: 'trB', kind: 'battery', edge: 'top', position: 0.52, detached: true, groupId: 'grp-tr' },
    ], 'top');
    const bentTR = L.bendGroupAtCorner(trPair, ['trA', 'trB'], 'topRight', 'top', 1920, 1080, baseOpts, 1);
    assert.equal(bentTR.rejected, '');
    assert.equal(bentTR.cornerMemberId, 'trB');
    const trGrps = L.detachedIslandGroups(L.geometry(bentTR.placements, 1920, 1080, baseOpts, 1), 1920, 1080, baseOpts);
    assert.equal(trGrps.length, 1);
    assert.deepEqual(Array.from(trGrps[0].memberIds), ['trA', 'trB'], 'topRight group memberIds must keep left->right spatial order');
    // Moving corner-bent group to bottom edge via checkedBatch keeps it intact as 1 corner-bent group
    const movedTR = L.checkedBatch(bentTR.placements, ['trA', 'trB'], 'edge', 'bottom', 1920, 1080, baseOpts, 1);
    assert.equal(movedTR.rejected, '');
    const movedGrps = L.detachedIslandGroups(L.geometry(movedTR.placements, 1920, 1080, baseOpts, 1), 1920, 1080, baseOpts);
    assert.equal(movedGrps.length, 1, 'checkedBatch edge move on corner-bent group must preserve unified group');
}

// Regression 4: Grouping an existing Bend module with linear modules preserves EVERY pre-group Bend attribute
{
    // 4a. Bent Island module + horizontal arm + vertical arm + customSize/cavaStyle preserved verbatim
    const bentIslSeed = L.normalize([
        { id: 'cwCava', kind: 'cava', edge: 'top', position: 0.05, cornerWrap: true, cornerSlide: 0.28, detached: true, customSize: true, size: 1.15, cavaStyle: 'wave' },
        { id: 'hRes', kind: 'resources', edge: 'top', position: 0.45, detached: true },
        { id: 'hAct', kind: 'activeWindow', edge: 'top', position: 0.62, detached: true },
        { id: 'vClk', kind: 'clock', edge: 'left', position: 0.50, detached: true },
    ], 'top');
    const grpBothArms = L.groupSelectedModules(bentIslSeed, ['hRes', 'cwCava', 'vClk', 'hAct'], 1920, 1080, baseOpts, 1);
    assert.equal(grpBothArms.rejected, '', 'grouping bent module with both arms must succeed');
    const keptCw = grpBothArms.placements.find(p => p.id === 'cwCava');
    assert.equal(keptCw.cornerWrap, true, 'cornerWrap must stay true');
    assert.ok(Math.abs(keptCw.cornerSlide - 0.28) < 0.002, `cornerSlide preserved (got ${keptCw.cornerSlide})`);
    assert.equal(keptCw.detached, true);
    assert.equal(keptCw.customSize, true);
    assert.equal(keptCw.size, 1.15);
    assert.equal(keptCw.cavaStyle, 'wave');
    const recsBoth = L.geometry(grpBothArms.placements, 1920, 1080, baseOpts, 1);
    const grpsBoth = L.moduleGroups(recsBoth, 1920, 1080, baseOpts);
    assert.equal(grpsBoth.length, 1, 'bent Island + arms must form 1 group');
    assert.equal(grpsBoth[0].cornerWrap, true);
    assert.deepEqual(Array.from(grpsBoth[0].memberIds).sort(), ['cwCava', 'hAct', 'hRes', 'vClk']);
    const rCw = recsBoth.find(r => r.id === 'cwCava');
    const rHRes = recsBoth.find(r => r.id === 'hRes');
    const rVClk = recsBoth.find(r => r.id === 'vClk');
    assert.ok(Math.abs(rHRes.along - (rCw.wrapHorizontalRect.x + rCw.wrapHorizontalRect.width + baseOpts.gap)) <= 1.5, 'horizontal arm packed beside bent cava');
    assert.ok(Math.abs(rVClk.along - (rCw.wrapVerticalRect.y + rCw.wrapVerticalRect.height + baseOpts.gap)) <= 1.5, 'vertical arm packed beside bent cava');

    // 4b. Attached bent module (detached: false, cornerSlide: 0.72) grouped with previously detached linear module -> inherits attached bent state
    const attCwSeed = L.normalize([
        { id: 'linFirst', kind: 'battery', edge: 'bottom', position: 0.50, detached: true },
        { id: 'attCw', kind: 'cava', edge: 'bottom', position: 0.05, rotation: 180, cornerWrap: true, cornerSlide: 0.72, detached: false },
    ], 'top');
    const grpAttCw = L.groupSelectedModules(attCwSeed, ['linFirst', 'attCw'], 1920, 1080, baseOpts, 1);
    assert.equal(grpAttCw.rejected, '');
    const keptAttCw = grpAttCw.placements.find(p => p.id === 'attCw');
    const armLin = grpAttCw.placements.find(p => p.id === 'linFirst');
    assert.equal(keptAttCw.cornerWrap, true);
    assert.equal(Boolean(keptAttCw.detached), false);
    assert.ok(Math.abs(keptAttCw.cornerSlide - 0.72) < 0.002);
    assert.equal(Boolean(armLin.detached), false, 'arm member adopts bent anchor attached state');
    const grpsAttCw = L.moduleGroups(L.geometry(grpAttCw.placements, 1920, 1080, baseOpts, 1), 1920, 1080, baseOpts);
    assert.equal(grpsAttCw.length, 1);
    assert.equal(grpsAttCw[0].cornerWrap, true);

    // 4c. Reject >1 bent module or non-adjacent edge
    const twoBent = L.normalize([
        { id: 'b1', kind: 'cava', edge: 'top', position: 0.05, cornerWrap: true },
        { id: 'b2', kind: 'cava', edge: 'bottom', position: 0.05, cornerWrap: true },
    ], 'top');
    assert.ok(L.groupSelectedModules(twoBent, ['b1', 'b2'], 1920, 1080, baseOpts, 1).rejected.length > 0);
    const farEdge = L.normalize([
        { id: 'tlCw', kind: 'cava', edge: 'top', position: 0.05, cornerWrap: true },
        { id: 'botMod', kind: 'clock', edge: 'bottom', position: 0.5 },
    ], 'top');
    assert.ok(L.groupSelectedModules(farEdge, ['tlCw', 'botMod'], 1920, 1080, baseOpts, 1).rejected.length > 0);
}

console.log('NODE_SELECTION_GROUP_AND_DRAG_GESTURES_PASS');
"""


def run_node_tests() -> None:
    res = subprocess.run(
        ["node"],
        input=NODE_TEST,
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        timeout=20,
    )
    if res.returncode != 0 or "NODE_SELECTION_GROUP_AND_DRAG_GESTURES_PASS" not in res.stdout:
        print(res.stdout)
        print(res.stderr, file=sys.stderr)
        raise SystemExit(f"Node unit test failed (rc={res.returncode})")
    print("NODE_SELECTION_GROUP_AND_DRAG_GESTURES_PASS")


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
    with tempfile.TemporaryDirectory(prefix="alis-sel-grp-gestures-") as tmp:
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
    function findAllByObjectName(item, name, out) {
        if (!item) return out
        if (item.objectName === name) out.push(item)
        const kids = item.children || []
        for (let i = 0; i < kids.length; ++i)
            findAllByObjectName(kids[i], name, out)
        return out
    }
    function findByObjectName(item, name) {
        const list = findAllByObjectName(item, name, [])
        return list.length ? list[0] : null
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
            outputName: "TEST-GESTURES"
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
            outputName: "TEST-GESTURES"
            moduleLayer: editBar
            controller: controller
            edgeInsets: ({ left: 12, top: 10, right: 12, bottom: 12 })
            islandHoldDurationMs: 150
            detachHoldDurationMs: 150
        }
    }
    }

    property int step: 0
    property int holdWaitTicks: 0

    Timer {
        id: driver
        interval: 80
        repeat: true
        running: true
        onTriggered: {
            try {
                if (root.step === 0) {
                    editor.begin()
                    editor.draft = Layout.normalize([
                        { id: "m0", kind: "distroIcon", edge: "top", position: 0.30, detached: true },
                        { id: "m1", kind: "clock", edge: "top", position: 0.38, detached: true },
                        { id: "m2", kind: "weather", edge: "top", position: 0.46, detached: true },
                        { id: "m3", kind: "battery", edge: "top", position: 0.54, detached: true },
                        { id: "m4", kind: "tray", edge: "top", position: 0.62, detached: true }
                    ], "top")
                    editor.editingEdge = "top"
                    editor.edgeJoinModules = ({ top: false, right: false, bottom: false, left: false })
                    editor.edgeWidthAffectsModules = ({ top: false, right: false, bottom: false, left: false })
                    editor.refreshHandles()
                    root.step = 1
                    return
                }

                if (root.step === 1) {
                    // Verify Bend and Island buttons are completely removed
                    if (root.findByObjectName(editor, "abyssModuleCornerWrap") !== null)
                        return root.fail("abyssModuleCornerWrap button must be removed")
                    if (root.findByObjectName(editor, "abyssModuleDetached") !== null)
                        return root.fail("abyssModuleDetached button must be removed")

                    // Verify Group button auto-hides for 0 and 1 selected module
                    const grpBtn = root.findByObjectName(editor, "abyssJoinNearbyModules")
                    if (!grpBtn)
                        return root.fail("abyssJoinNearbyModules button not found in inspector")
                    editor.clearSelection()
                    if (grpBtn.visible)
                        return root.fail("Group button must be hidden with 0 modules selected")
                    editor.select("m1")
                    if (grpBtn.visible)
                        return root.fail("Group button must be hidden with only 1 module selected")

                    // Ctrl-select m2 via gallery tile modifier signal -> Group button appears
                    const tiles = root.findAllByObjectName(editor, "abyssModuleGalleryTile", [])
                    const m2Tile = tiles.find(t => t.tileId === "m2")
                    if (!m2Tile)
                        return root.fail("m2 gallery tile not found")
                    m2Tile.clickedWithModifiers(Qt.ControlModifier)
                    if (editor.targetIds.length !== 2 || !grpBtn.visible || !grpBtn.enabled || grpBtn.checked)
                        return root.fail("Ctrl-selecting 2nd module via gallery must show enabled unchecked Group button: ids=" + JSON.stringify(editor.targetIds) + " vis=" + grpBtn.visible)

                    // Group ONLY [m1, m2]
                    editor.toggleGroupSelectedModules(true)
                    if (!grpBtn.checked || grpBtn.text !== "Ungroup modules")
                        return root.fail("After grouping, button must switch to checked 'Ungroup modules', got checked=" + grpBtn.checked + " text=" + grpBtn.text)
                    if (editor.edgeJoinModules.top !== false)
                        return root.fail("Selection-scoped grouping must NOT enable edge-wide edgeJoinModules.top")
                    if (editor.editorGroups.length !== 1 || JSON.stringify(editor.editorGroups[0].memberIds) !== JSON.stringify(["m1", "m2"]))
                        return root.fail("Expected only [m1,m2] grouped, got " + JSON.stringify(editor.editorGroups))
                    if (editBar.joinedIslandPaintGroups.length !== 1)
                        return root.fail("Expected 1 unified Island group surface, got " + editBar.joinedIslandPaintGroups.length)
                    if (editBar.itemForId("m0").joinedInIsland || editBar.itemForId("m3").joinedInIsland)
                        return root.fail("Unselected adjacent modules m0/m3 must not join [m1,m2]")

                    // Group [m3, m4] independently
                    editor.select("m3")
                    editor.select("m4", true, false)
                    editor.toggleGroupSelectedModules(true)
                    if (editor.editorGroups.length !== 2)
                        return root.fail("Expected 2 separate groups ([m1,m2] and [m3,m4]), got " + editor.editorGroups.length)

                    // Ungroup ONLY [m1, m2] -> [m3, m4] stays grouped
                    editor.selectGroup(["m1", "m2"])
                    editor.toggleGroupSelectedModules(false)
                    if (editor.editorGroups.length !== 1 || JSON.stringify(editor.editorGroups[0].memberIds) !== JSON.stringify(["m3", "m4"]))
                        return root.fail("Ungrouping [m1,m2] must preserve [m3,m4], got " + JSON.stringify(editor.editorGroups))

                    // Prepare Gesture A: Attached single module pulled away from Top edge -> circular timing ring -> Island!
                    editor.draft = Layout.normalize([
                        { id: "att1", kind: "clock", edge: "top", position: 0.45, detached: false },
                        { id: "att2", kind: "weather", edge: "top", position: 0.55, detached: false }
                    ], "top")
                    editor.refreshHandles()
                    editor.select("att1")
                    root.step = 2
                    return
                }

                if (root.step === 2) {
                    const ring = root.findByObjectName(editor, "abyssIslandHoldRing")
                    const ghost = root.findByObjectName(editor, "abyssIslandHoldGhost")
                    if (!ring || !ghost)
                        return root.fail("abyssIslandHoldRing or abyssIslandHoldGhost missing")

                    // Start dragging att1 and pull out away from Top edge -> ring activates
                    editor.startDrag("att1", 650, 22)
                    editor.move("att1", 650, 150, false)
                    if (!editor._islandHoldActive || editor._islandHoldMode !== "detach" || !ring.visible || !ghost.visible)
                        return root.fail("Pulling attached module away from edge must activate Island hold ring")

                    // Return back near edge BEFORE timing completes -> cancels cleanly
                    editor.move("att1", 650, 24, false)
                    if (editor._islandHoldActive || ring.visible || ghost.visible)
                        return root.fail("Moving back to edge before hold completes must cancel ring cleanly")
                    if (editor.draft.find(p => p.id === "att1").detached === true)
                        return root.fail("Canceled hold must not convert module to Island")

                    // Pull out again and let timing ring complete
                    editor.move("att1", 650, 160, false)
                    if (!editor._islandHoldActive)
                        return root.fail("Second pull-out did not restart Island hold ring")
                    root.holdWaitTicks = 0
                    root.step = 3
                    return
                }

                if (root.step === 3) {
                    if (editor._islandHoldActive && ++root.holdWaitTicks < 50)
                        return
                    const p1 = editor.draft.find(p => p.id === "att1")
                    if (!p1 || p1.detached !== true)
                        return root.fail("Completed pull-out hold ring did not convert att1 to Island: " + JSON.stringify(p1))
                    if (editor._islandHoldActive)
                        return root.fail("Island hold ring must deactivate after conversion")
                    const mod1 = editBar.itemForId("att1")
                    if (!mod1 || !mod1.detached)
                        return root.fail("AbyssBarModule att1 did not switch to detached=true")
                    editor.endDrag()

                    // Now push Island module att1 flush against Top edge rim -> attach timing ring -> Screen Edge!
                    editor.select("att1")
                    editor.startDrag("att1", 650, 36)
                    editor.move("att1", 650, 5, false)
                    if (!editor._islandHoldActive || editor._islandHoldMode !== "attach")
                        return root.fail("Pushing Island module into edge rim did not start attach hold ring")
                    root.holdWaitTicks = 0
                    root.step = 4
                    return
                }

                if (root.step === 4) {
                    if (editor._islandHoldActive && ++root.holdWaitTicks < 50)
                        return
                    const p1 = editor.draft.find(p => p.id === "att1")
                    if (!p1 || p1.detached === true)
                        return root.fail("Completed rim push hold did not re-attach att1 to Screen Edge: " + JSON.stringify(p1))
                    editor.endDrag()

                    // Now group [att1, att2] and pull the ENTIRE group away from Top edge -> converts BOTH to Island Group!
                    editor.select("att1")
                    editor.select("att2", true, false)
                    editor.toggleGroupSelectedModules(true)
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].detached !== false)
                        return root.fail("Expected 1 attached group before multi-pull")
                    editor.startDrag("att1", 700, 22)
                    editor.move("att1", 700, 165, false)
                    if (!editor._islandHoldActive || editor._islandHoldMode !== "detach" || editor._islandHoldIds.length !== 2)
                        return root.fail("Pulling grouped modules away from edge must arm Island hold ring for all 2 members")
                    root.holdWaitTicks = 0
                    root.step = 5
                    return
                }

                if (root.step === 5) {
                    if (editor._islandHoldActive && ++root.holdWaitTicks < 50)
                        return
                    editor.endDrag()
                    if (!editor.draft.every(p => p.detached === true))
                        return root.fail("Group pull-out must convert ALL selected group members to Island: " + JSON.stringify(editor.draft))
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].detached !== true || editor.editorGroups[0].memberIds.length !== 2)
                        return root.fail("Converted Island group must remain 1 unified group of 2: " + JSON.stringify(editor.editorGroups))

                    // Gesture B1: Drag single module near corner -> auto-renders as Bend module; drag out -> auto-straightens!
                    editor.selectGroup(["att1", "att2"])
                    editor.toggleGroupSelectedModules(false)
                    editor.select("att1")
                    editor.startDrag("att1", 700, 36)
                    editor.move("att1", 28, 28, false)
                    const bentP = editor.draft.find(p => p.id === "att1")
                    if (!bentP || bentP.cornerWrap !== true || Layout.cornerWrapCorner(bentP) !== "topLeft" || bentP.detached !== true)
                        return root.fail("Dragging single Island module into topLeft corner did not auto-bend: " + JSON.stringify(bentP))
                    // Move out along left edge past cornerExit -> auto-straightens onto left edge!
                    editor.move("att1", 32, 360, false)
                    const strP = editor.draft.find(p => p.id === "att1")
                    if (!strP || strP.cornerWrap === true || strP.edge !== "left" || strP.detached !== true)
                        return root.fail("Dragging bent module away along left edge did not auto-straighten: " + JSON.stringify(strP))
                    editor.endDrag()

                    // Gesture B2: Drag grouped Island modules linearly first (arming _dragRequest),
                    // then into topLeft corner, then endDrag() -> verify stale _dragRequest does NOT un-bend!
                    editor.draft = Layout.normalize([
                        { id: "gA", kind: "clock", edge: "top", position: 0.45, detached: true, groupId: "grp-bend" },
                        { id: "gB", kind: "battery", edge: "top", position: 0.52, detached: true, groupId: "grp-bend" }
                    ], "top")
                    editor.refreshHandles()
                    editor.selectGroup(["gA", "gB"])
                    editor.startDrag("gA", 680, 36)
                    editor.move("gA", 650, 36, false)
                    editor.move("gA", 28, 28, false)
                    editor.endDrag()
                    root.step = 6
                    return
                }

                if (root.step === 6) {
                    const gA = editor.draft.find(p => p.id === "gA")
                    const gB = editor.draft.find(p => p.id === "gB")
                    if (!gA || gA.cornerWrap !== true || Layout.cornerWrapCorner(gA) !== "topLeft")
                        return root.fail("Dragging Island group into topLeft did not stay bent after endDrag settle: " + JSON.stringify(editor.draft))
                    if (!gB || gB.groupId !== "grp-bend")
                        return root.fail("Group mate gB lost groupId during corner bend")
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].cornerWrap !== true)
                        return root.fail("Corner-bent Island group must remain 1 unified group in editorGroups: " + JSON.stringify(editor.editorGroups))
                    if (editBar.joinedIslandPaintGroups.length !== 1 || editBar.joinedIslandPaintGroups[0].cornerWrap !== true)
                        return root.fail("AbyssBar must render 1 unified L-bend Island group surface: " + JSON.stringify(editBar.joinedIslandPaintGroups))
                    const jBody = root.findByObjectName(editBar, "abyssJoinedIslandBody")
                    if (!jBody || jBody.shape !== "cornerWrap" || jBody.wrapCorner !== "topLeft")
                        return root.fail("abyssJoinedIslandBody must use shape='cornerWrap' at topLeft, got shape=" + (jBody ? jBody.shape : "null"))
                    const cwGrpOutline = root.findByObjectName(editor, "abyssCornerWrapGroupOutline")
                    if (!cwGrpOutline)
                        return root.fail("Corner-bent group must render L-shaped abyssCornerWrapGroupOutline")

                    // Start new drag on corner-bent group and pull out to bottom edge -> straightens cleanly into linear Island Group!
                    editor.startDrag("gA", 30, 30)
                    editor.move("gA", 720, stage.height - 32, false)
                    editor.endDrag()
                    const gA2 = editor.draft.find(p => p.id === "gA")
                    const gB2 = editor.draft.find(p => p.id === "gB")
                    if (!gA2 || !gB2 || gA2.cornerWrap === true || gB2.cornerWrap === true || gA2.edge !== "bottom" || gB2.edge !== "bottom")
                        return root.fail("Dragging corner-bent group out to bottom edge did not straighten cleanly: " + JSON.stringify(editor.draft))
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].cornerWrap === true || editor.editorGroups[0].edge !== "bottom")
                        return root.fail("Straightened group must remain 1 unified linear Island group on bottom: " + JSON.stringify(editor.editorGroups))

                    // Edge Case 1: Away-from-corner start guard -> linear module near corner dragged AWAY must NOT falsely bend
                    editor.draft = Layout.normalize([
                        { id: "near1", kind: "clock", edge: "top", position: 0.04, detached: false },
                        { id: "far1", kind: "weather", edge: "top", position: 0.55, detached: false }
                    ], "top")
                    editor.refreshHandles()
                    editor.select("near1")
                    editor.startDrag("near1", 34, 22)
                    editor.move("near1", 56, 22, false)
                    const nearP = editor.draft.find(p => p.id === "near1")
                    if (!nearP || nearP.cornerWrap === true)
                        return root.fail("Dragging linear module away from corner must NOT falsely trigger corner bend")
                    editor.endDrag()

                    // Edge Case 2: Ungrouped multi-selection pulled away from edge -> converts ALL selected to Island WITHOUT grouping them!
                    editor.select("near1")
                    editor.select("far1", true, false)
                    editor.startDrag("near1", 56, 22)
                    editor.move("near1", 260, 180, false)
                    if (!editor._islandHoldActive || editor._islandHoldIds.length !== 2)
                        return root.fail("Pulling ungrouped 2-module selection away from edge must arm Island hold for both")
                    root.holdWaitTicks = 0
                    root.step = 7
                    return
                }

                if (root.step === 7) {
                    if (editor._islandHoldActive && ++root.holdWaitTicks < 50)
                        return
                    editor.endDrag()
                    if (!editor.draft.every(p => p.detached === true))
                        return root.fail("Ungrouped multi-selection pull-out must convert BOTH modules to Island")
                    if (editor.editorGroups.length !== 0)
                        return root.fail("Ungrouped multi-selection pull-out must NOT falsely group them: " + JSON.stringify(editor.editorGroups))
                    // Undo must revert the Island conversion cleanly in 1 step!
                    editor.undo()
                    if (!editor.draft.every(p => p.detached !== true))
                        return root.fail("Undo after Island hold conversion must revert BOTH modules back to attached")

                    // Edge Case 3: Attached Bend module pulled diagonally inward -> stays cornerWrap=true AND converts to Island Bend under Power Saver!
                    AbyssRenderPolicy._testProfileOverride = "power-saver"
                    editor.draft = Layout.normalize([
                        { id: "cb1", kind: "clock", edge: "top", position: 0.02, detached: false, cornerWrap: true }
                    ], "top")
                    editor.refreshHandles()
                    editor.select("cb1")
                    editor.startDrag("cb1", 32, 32)
                    editor.move("cb1", 96, 96, false)
                    const ring = root.findByObjectName(editor, "abyssIslandHoldRing")
                    const spinner = root.findByObjectName(editor, "abyssIslandHoldSpinner")
                    if (!editor._islandHoldActive || !ring || !ring.visible)
                        return root.fail("Pulling attached Bend module diagonally inward must show Island hold ring")
                    if (spinner && spinner.visible)
                        return root.fail("Power Saver must hide infinite spinning orb accent on Island hold ring")
                    if (editor.draft.find(p => p.id === "cb1").cornerWrap !== true)
                        return root.fail("Attached Bend module must remain cornerWrap=true while Island hold ring fills")
                    root.holdWaitTicks = 0
                    root.step = 8
                    return
                }

                if (root.step === 8) {
                    if (editor._islandHoldActive && ++root.holdWaitTicks < 50)
                        return
                    editor.endDrag()
                    AbyssRenderPolicy._testProfileOverride = ""
                    const cb1 = editor.draft.find(p => p.id === "cb1")
                    if (!cb1 || cb1.cornerWrap !== true || cb1.detached !== true)
                        return root.fail("Completed diagonal pull on attached Bend must yield Island Bend (cornerWrap+detached): " + JSON.stringify(cb1))

                    // Edge Case 4: Boundary-size check (min 960x600, default 1440x900, max 2560x1440)
                    // across separate ticks so RowLayout polishes cleanly at each size
                    editor.draft = Layout.normalize([
                        { id: "b1", kind: "clock", edge: "top", position: 0.40, detached: true },
                        { id: "b2", kind: "weather", edge: "top", position: 0.50, detached: true }
                    ], "top")
                    editor.refreshHandles()
                    editor.select("b1")
                    editor.select("b2", true, false)
                    stage.width = 960
                    stage.height = 600
                    root.step = 9
                    return
                }

                if (root.step >= 9 && root.step <= 11) {
                    const label = root.step === 9 ? "960x600" : (root.step === 10 ? "1440x900" : "2560x1440")
                    const grpBtn = root.findByObjectName(editor, "abyssJoinNearbyModules")
                    if (!grpBtn || !grpBtn.visible)
                        return root.fail("abyssJoinNearbyModules missing/hidden at " + label)
                    const pRow = grpBtn.parent
                    if (!pRow || grpBtn.width < 18 || grpBtn.x < -0.5 || grpBtn.x + grpBtn.width > pRow.width + 1.5)
                        return root.fail("abyssJoinNearbyModules clipped at " + label + ": x=" + grpBtn.x + " w=" + grpBtn.width + " parentW=" + (pRow ? pRow.width : -1))
                    // Verify EVERY visible child on the inspector row stays inside pRow bounds with zero overlap
                    const visKids = []
                    for (let ki = 0; ki < pRow.children.length; ++ki) {
                        const ch = pRow.children[ki]
                        if (ch && ch.visible && ch.width > 0 && ch.height > 0)
                            visKids.push(ch)
                    }
                    visKids.sort((a, b) => a.x - b.x)
                    for (let ki = 0; ki < visKids.length; ++ki) {
                        const ch = visKids[ki]
                        if (ch.x < -1 || ch.x + ch.width > pRow.width + 2)
                            return root.fail("Inspector row child clipped at " + label + ": obj=" + ch.objectName + " x=" + ch.x + " w=" + ch.width + " rowW=" + pRow.width)
                        if (ki > 0 && ch.x < visKids[ki - 1].x + visKids[ki - 1].width - 1)
                            return root.fail("Inspector row overlap at " + label + " between " + visKids[ki - 1].objectName + " and " + ch.objectName)
                    }
                    if (root.step === 9) {
                        // Also confirm single-selection hides Group button cleanly at min width
                        editor.select("b1")
                        if (grpBtn.visible)
                            return root.fail("abyssJoinNearbyModules did not auto-hide for 1 selection at 960x600")
                        editor.select("b2", true, false)
                        stage.width = 1440
                        stage.height = 900
                        root.step = 10
                        return
                    }
                    if (root.step === 10) {
                        stage.width = 2560
                        stage.height = 1440
                        root.step = 11
                        return
                    }
                    stage.width = 1440
                    stage.height = 900

                    // Regression 4: Explicit group Move-to-Edge must NOT enable edgeJoinModules or tag unrelated peers
                    editor.draft = Layout.normalize([
                        { id: "eg1", kind: "clock", edge: "top", position: 0.42, detached: true },
                        { id: "eg2", kind: "weather", edge: "top", position: 0.50, detached: true },
                        { id: "bPeer", kind: "timer", edge: "bottom", position: 0.50, detached: true }
                    ], "top")
                    editor.edgeJoinModules = ({ top: false, right: false, bottom: false, left: false })
                    editor.refreshHandles()
                    editor.select("eg1"); editor.select("eg2", true, false)
                    editor.toggleGroupSelectedModules(true)
                    editor.change("edge", "bottom")
                    if (editor.edgeJoinModules.bottom === true)
                        return root.fail("Moving explicit group to bottom edge must NOT enable edgeJoinModules.bottom")
                    if (editor.draft.find(p => p.id === "bPeer")?.ungrouped === true)
                        return root.fail("Moving explicit group to bottom edge must NOT mark unrelated bPeer ungrouped")

                    // Regression 5: AbstractButton click/toggle on abyssJoinNearbyModules preserves checked binding even after rejection/switch
                    const grpBtn2 = root.findByObjectName(editor, "abyssJoinNearbyModules")
                    if (!grpBtn2 || grpBtn2.glyph !== "link_off")
                        return root.fail("Grouped selection button must show distinct 'link_off' glyph, got " + (grpBtn2 ? grpBtn2.glyph : "null"))
                    editor.select("eg1"); editor.select("bPeer", true, false)
                    if (grpBtn2.glyph !== "link")
                        return root.fail("Ungrouped selection button must show 'link' glyph, got " + grpBtn2.glyph)
                    // Simulate rejected toggle: checked must immediately resync to allTargetsInSameGroup (false)
                    grpBtn2.toggle(); grpBtn2.toggled()
                    if (grpBtn2.checked !== editor.allTargetsInSameGroup)
                        return root.fail("abyssJoinNearbyModules.checked desynced after toggle: checked=" + grpBtn2.checked + " expected=" + editor.allTargetsInSameGroup)

                    // Regression 6: Mixed-edge selection dragged into corner must NOT hijack bottom module to top
                    editor.draft = Layout.normalize([
                        { id: "mxTop", kind: "clock", edge: "top", position: 0.50, detached: false },
                        { id: "mxBot", kind: "weather", edge: "bottom", position: 0.50, detached: false }
                    ], "top")
                    editor.refreshHandles()
                    editor.select("mxTop"); editor.select("mxBot", true, false)
                    editor.startDrag("mxTop", 720, 22)
                    editor.move("mxTop", 25, 25, false)
                    editor.endDrag()
                    if (editor.draft.find(p => p.id === "mxBot")?.edge !== "bottom")
                        return root.fail("Dragging mixed-edge selection into corner hijacked bottom module!")

                    // Regression 7: Corner-bent group grabbed on arm member gB stays bent on downward pull toward Island hold zone
                    editor.draft = Layout.normalize([
                        { id: "armA", kind: "clock", edge: "top", position: 0.05, detached: false, cornerWrap: true, groupId: "grp-arm" },
                        { id: "armB", kind: "battery", edge: "top", position: 0.14, detached: false, groupId: "grp-arm" }
                    ], "top")
                    editor.refreshHandles()
                    root.step = 12
                    return
                }

                if (root.step === 12) {
                    const recArmB = editBar.layoutRecords.find(r => r.id === "armB")
                    const bx = recArmB ? (recArmB.content.x + recArmB.content.width * 0.5) : 180
                    const by = recArmB ? (recArmB.content.y + recArmB.content.height * 0.5) : 24
                    editor.selectGroup(["armA", "armB"])
                    editor.startDrag("armB", bx, by)
                    editor.move("armB", bx, by + 24, false)
                    if (!editor.draft.find(p => p.id === "armA")?.cornerWrap)
                        return root.fail("Pulling corner-bent group downward by arm member prematurely straightened it!")
                    // Dragging arm member smoothly further right past exitR DOES straighten cleanly!
                    editor.move("armB", bx + 160, by, false)
                    if (editor.draft.find(p => p.id === "armA")?.cornerWrap)
                        return root.fail("Dragging corner-bent group past exitR by arm member did not straighten it!")
                    editor.endDrag()

                    // Regression 8: Wide single cornerWrap module (workspaces) grabbed near arm tip stays bent on downward nudge
                    editor.draft = Layout.normalize([
                        { id: "wsWide", kind: "workspaces", edge: "top", position: 0.05, detached: false, cornerWrap: true }
                    ], "top")
                    editor.refreshHandles()
                    root.step = 13
                    return
                }

                if (root.step === 13) {
                    const recWs = editBar.layoutRecords.find(r => r.id === "wsWide")
                    const tipX = recWs ? (recWs.wrapHorizontalRect.x + recWs.wrapHorizontalRect.width - 8) : 120
                    const tipY = recWs ? (recWs.wrapHorizontalRect.y + recWs.wrapHorizontalRect.height * 0.5) : 24
                    editor.select("wsWide")
                    editor.startDrag("wsWide", tipX, tipY)
                    editor.move("wsWide", tipX, tipY + 14, false)
                    if (!editor.draft.find(p => p.id === "wsWide")?.cornerWrap)
                        return root.fail("Wide cornerWrap module grabbed near arm tip prematurely straightened on 14px downward nudge")
                    editor.endDrag()

                    // Regression 9: Dragging Island module into corner (8,8) stays Island Bend (never unwantedly re-attaches!)
                    editor.draft = Layout.normalize([
                        { id: "islCor", kind: "clock", edge: "top", position: 0.50, detached: true }
                    ], "top")
                    editor.refreshHandles()
                    editor.select("islCor")
                    editor.startDrag("islCor", 720, 36)
                    editor.move("islCor", 8, 8, false)
                    if (!editor.draft[0].cornerWrap || editor._islandHoldActive)
                        return root.fail("Dragging Island into corner (8,8) must bend without arming attach hold: cw=" + editor.draft[0].cornerWrap + " hold=" + editor._islandHoldActive)
                    root.holdWaitTicks = 0
                    root.step = 14
                    return
                }

                if (root.step === 14) {
                    if (++root.holdWaitTicks < 4)
                        return
                    editor.endDrag()
                    if (!editor.draft[0].detached || !editor.draft[0].cornerWrap)
                        return root.fail("Island dragged into corner (8,8) and held lost detached or cornerWrap: " + JSON.stringify(editor.draft[0]))

                    // Regression 10: Pushing Island module onto thick 28px Top Edge bar at y=18 triggers attach hold cleanly
                    editor.edgeThicknesses = ({ top: 28, right: -1, bottom: -1, left: -1 })
                    editor.draft = Layout.normalize([
                        { id: "islThick", kind: "clock", edge: "top", position: 0.50, detached: true }
                    ], "top")
                    editor.refreshHandles()
                    editor.select("islThick")
                    editor.startDrag("islThick", 720, 56)
                    editor.move("islThick", 720, 18, false)
                    if (!editor._islandHoldActive || editor._islandHoldMode !== "attach")
                        return root.fail("Pushing Island onto 28px Top Edge bar at y=18 must arm attach hold")
                    editor.endDrag()
                    editor.edgeThicknesses = ({ top: -1, right: -1, bottom: -1, left: -1 })

                    // Regression 11: Post-Island conversion deadzone prevents 6px release wiggle from jumping top -> left
                    editor.draft = Layout.normalize([
                        { id: "wig1", kind: "clock", edge: "top", position: 0.14, detached: false }
                    ], "top")
                    editor.refreshHandles()
                    editor.select("wig1")
                    editor.startDrag("wig1", 200, 22)
                    editor.move("wig1", 200, 250, false)
                    root.holdWaitTicks = 0
                    root.step = 15
                    return
                }

                if (root.step === 15) {
                    if (editor._islandHoldActive && ++root.holdWaitTicks < 50)
                        return
                    if (!editor.draft[0].detached || editor.draft[0].edge !== "top")
                        return root.fail("wig1 did not convert to top Island: " + JSON.stringify(editor.draft[0]))
                    editor.move("wig1", 206, 250, false)
                    if (editor.draft[0].edge !== "top")
                        return root.fail("6px release wiggle after Island conversion jumped wig1 from top to " + editor.draft[0].edge)
                    editor.endDrag()

                    // Regression 12: Preset save/apply + Config.json persistence round-trip with explicit groupId & corner-bent group
                    editor.draft = Layout.normalize([
                        { id: "ps1", kind: "clock", edge: "top", position: 0.05, detached: true, cornerWrap: true, groupId: "grp-persist" },
                        { id: "ps2", kind: "battery", edge: "left", position: 0.18, detached: true, groupId: "grp-persist" }
                    ], "top")
                    editor.refreshHandles()
                    const gEntry = editor.galleryEntries.find(e => e.isGroup)
                    if (!gEntry || !gEntry.cornerWrap || gEntry.corner !== "topLeft")
                        return root.fail("Corner-bent group galleryEntry must expose cornerWrap=true & corner='topLeft': " + JSON.stringify(gEntry))
                    editor.saveCurrentPreset("VerifyGroupPersist")
                    const savedPreset = editor.availablePresets.find(p => p.name === "VerifyGroupPersist")
                    if (!savedPreset || !(savedPreset.modules?.placements ?? []).every(p => p.groupId === "grp-persist"))
                        return root.fail("Saved preset lost explicit groupId")
                    if (!editor._commitDraftToConfig())
                        return root.fail("_commitDraftToConfig failed for explicit corner-bent group: " + editor.feedback)
                    const resolvedBack = Layout.resolve(Config.options?.abyss?.modules, "TEST-GESTURES", [])
                    if (!resolvedBack.every(p => p.groupId === "grp-persist"))
                        return root.fail("Config.json round-trip lost explicit groupId: " + JSON.stringify(resolvedBack))

                    // Regression 13: Grouping an existing bent module + left-edge module preserves cornerWrap & cornerSlide
                    editor.draft = Layout.normalize([
                        { id: "keepCw", kind: "cava", edge: "top", position: 0.05, cornerWrap: true, cornerSlide: 0.31, detached: true },
                        { id: "armBat", kind: "battery", edge: "left", position: 0.55, detached: true }
                    ], "top")
                    editor.refreshHandles()
                    editor.select("keepCw", false, false)
                    editor.select("armBat", true, false)
                    if (!editor.canGroupSelectedModules)
                        return root.fail("canGroupSelectedModules must be true when selecting topLeft bent module + left arm module")
                    editor.toggleGroupSelectedModules(true)
                    const kept = editor.draft.find(p => p.id === "keepCw")
                    if (!kept || !kept.cornerWrap || Math.abs(Number(kept.cornerSlide) - 0.31) > 0.002)
                        return root.fail("Grouping bent module must preserve cornerWrap=true & cornerSlide=0.31: " + JSON.stringify(kept))
                    if (editor.editorGroups.length !== 1 || !editor.editorGroups[0].cornerWrap)
                        return root.fail("Expected 1 cornerWrap group after grouping bent module: " + JSON.stringify(editor.editorGroups))

                    console.info("QML_SELECTION_GROUP_AND_DRAG_GESTURES_PASS")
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
        res = subprocess.run(
            ["qs", "-p", str(harness)],
            cwd=str(tmp_path),
            env=env,
            capture_output=True,
            text=True,
            timeout=45,
        )
        combined = res.stdout + "\n" + res.stderr
        bad = ["FAIL:", "ReferenceError:", "TypeError:", "Binding loop", "Cannot assign"]
        if res.returncode != 0 or "QML_SELECTION_GROUP_AND_DRAG_GESTURES_PASS" not in combined or any(b in combined for b in bad):
            print(combined, file=sys.stderr)
            raise SystemExit(f"QML runtime test failed (rc={res.returncode})")
        print("QML_SELECTION_GROUP_AND_DRAG_GESTURES_PASS")


def run_native_pointer_tests() -> None:
    sys.path.insert(0, str(ROOT / "scripts"))
    from native_test_session import private_wayland, run_qs

    with tempfile.TemporaryDirectory(prefix="alis-real-mouse-gestures-") as name:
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
        visible: true; implicitWidth: 1280; implicitHeight: 800; color: "#111820"
        Item {
            id: scene; anchors.fill: parent
            AbyssBar {
                id: layer; anchors.fill: parent; outputName: "REALPTR"; edge: "top"
                editing: editor.visible
                draggedIds: editor._dragging ? editor.targetIds : []
                draftPlacements: !Config.ready ? [] : editor.visible ? editor.draft : null
                draftOptions: editor.visible ? editor.draftOptions : null
                liquidController: liquid
            }
            AbyssEdgeEditor {
                id: editor; anchors.fill: parent; outputName: "REALPTR"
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
                    "abyss.modules.edgeWidthAffectsModules": { top: false, right: false, bottom: false, left: false },
                    "abyss.modules.edgeJoinModules": { top: false, right: false, bottom: false, left: false },
                    "abyss.modules.placements": [
                        { id: "m1", kind: "clock", edge: "top", position: 0.42 },
                        { id: "m2", kind: "weather", edge: "top", position: 0.52 },
                        { id: "m3", kind: "battery", edge: "top", position: 0.65 }
                    ]
                })
                GlobalStates.deferredPanelsReady = true
                GlobalStates.abyssEditing = true
                wait(300)

                const h1 = handleFor("m1"), h2 = handleFor("m2"), h3 = handleFor("m3")
                check(h1 && h2 && h3, "all 3 module handles mounted")

                // Real mouseClick on m1 -> Group hidden; Ctrl+click m2 -> Group visible; click Group -> groups ONLY [m1, m2]
                mouseClick(h1, h1.width / 2, h1.height / 2)
                wait(40)
                const grpBtn = findChild(editor, "abyssJoinNearbyModules")
                check(grpBtn !== null && !grpBtn.visible, "Group button must be hidden on single selection")
                mouseClick(h2, h2.width / 2, h2.height / 2, Qt.LeftButton, Qt.ControlModifier)
                wait(40)
                check(editor.targetIds.length === 2 && grpBtn.visible && grpBtn.enabled && !grpBtn.checked && grpBtn.glyph === "link",
                    "Ctrl+click 2nd handle must show unchecked Group button with link glyph")
                mouseClick(grpBtn, grpBtn.width / 2, grpBtn.height / 2)
                wait(60)
                check(editor.editorGroups.length === 1 && grpBtn.checked && grpBtn.glyph === "link_off",
                    "Real click on Group button must group only [m1,m2] and switch to checked link_off")
                check(!editor.editorGroups[0].memberIds.includes("m3"), "m3 must stay excluded from group")

                // Real MouseArea drag of m3 away from Top edge -> circular timing ring & spinner -> Island
                const h3p = h3.mapToItem(scene, h3.width / 2, h3.height / 2)
                mousePress(h3, h3.width / 2, h3.height / 2)
                wait(30)
                for (let step = 1; step <= 8; ++step) {
                    mouseMove(scene, h3p.x, h3p.y + step * 24, 0)
                    wait(20)
                }
                const ring = findChild(editor, "abyssIslandHoldRing")
                const spinner = findChild(editor, "abyssIslandHoldSpinner")
                check(editor._islandHoldActive && ring.visible && spinner.visible,
                    "Real mouse pull-out of m3 must activate Island hold ring & rotating spinner")
                tryVerify(() => editor.draft.find(p => p.id === "m3")?.detached === true, 1500,
                    "Real mouse hold did not convert m3 to Island")
                mouseMove(scene, h3p.x + 6, h3p.y + 192, 0)
                wait(30)
                mouseRelease(scene, h3p.x + 6, h3p.y + 192)
                wait(60)
                check(editor.draft.find(p => p.id === "m3")?.detached === true && editor.draft.find(p => p.id === "m3")?.edge === "top",
                    "m3 must remain top Island after release wiggle")

                // Real MouseArea rim push of Island m3 -> re-attaches to Screen Edge
                const h3Isl = handleFor("m3")
                const h3iP = h3Isl.mapToItem(scene, h3Isl.width / 2, h3Isl.height / 2)
                mousePress(h3Isl, h3Isl.width / 2, h3Isl.height / 2)
                wait(30)
                mouseMove(scene, h3iP.x, 6, 0)
                wait(30)
                check(editor._islandHoldActive && editor._islandHoldMode === "attach",
                    "Real mouse push onto Top rim must arm attach hold ring")
                tryVerify(() => editor.draft.find(p => p.id === "m3")?.detached !== true, 1500,
                    "Real mouse rim hold did not re-attach m3")
                mouseRelease(scene, h3iP.x, 6)
                wait(60)

                // Real MouseArea drag of grouped [m1, m2] into topLeft corner -> auto-bends & persists after release
                const h1Now = handleFor("m1")
                const h1p = h1Now.mapToItem(scene, h1Now.width / 2, h1Now.height / 2)
                mousePress(h1Now, h1Now.width / 2, h1Now.height / 2)
                wait(30)
                check(editor.targetIds.length === 2, "Pressing grouped m1 must select whole group [m1,m2]")
                for (let step = 1; step <= 8; ++step) {
                    const tx = h1p.x + (26 - h1p.x) * step / 8
                    const ty = h1p.y + (26 - h1p.y) * step / 8
                    mouseMove(scene, tx, ty, 0)
                    wait(20)
                }
                mouseRelease(scene, 26, 26)
                wait(120)
                check(editor.draft.find(p => p.id === "m1")?.cornerWrap === true && editor.editorGroups.length === 1 && editor.editorGroups[0].cornerWrap === true,
                    "Real mouse drag of [m1,m2] into topLeft must stay corner-bent after release")

                // Real MouseArea grab of arm member m2 -> smooth downward pull -> converts to L-bend Island Group without straightening
                const h2Arm = handleFor("m2")
                const h2p = h2Arm.mapToItem(scene, h2Arm.width / 2, h2Arm.height / 2)
                mousePress(h2Arm, h2Arm.width / 2, h2Arm.height / 2)
                wait(30)
                for (let step = 1; step <= 8; ++step) {
                    mouseMove(scene, h2p.x, h2p.y + step * 24, 0)
                    wait(20)
                    check(editor.draft.find(p => p.id === "m1")?.cornerWrap === true,
                        "Corner-bent group prematurely straightened during downward pull step " + step)
                }
                tryVerify(() => editor.draft.find(p => p.id === "m1")?.detached === true && editor.draft.find(p => p.id === "m2")?.detached === true, 1500,
                    "Downward pull by arm member did not convert corner-bent group to L-bend Island Group")
                mouseRelease(scene, h2p.x, h2p.y + 192)
                wait(80)
                check(editor.editorGroups.length === 1 && editor.editorGroups[0].cornerWrap === true && editor.editorGroups[0].detached === true,
                    "Corner-bent group must remain 1 unified L-bend Island Group")

                // Real MouseArea drag of L-bend Island Group out along top edge -> auto-straightens into linear Island Group
                const h1Bend = handleFor("m1")
                mousePress(h1Bend, 18, 18)
                wait(30)
                for (let step = 1; step <= 8; ++step) {
                    mouseMove(scene, 24 + step * 65, 34, 0)
                    wait(20)
                }
                mouseRelease(scene, 544, 34)
                wait(120)
                check(editor.draft.find(p => p.id === "m1")?.cornerWrap !== true
                    && editor.draft.find(p => p.id === "m2")?.cornerWrap !== true
                    && editor.editorGroups.length === 1
                    && editor.editorGroups[0].detached === true
                    && editor.editorGroups[0].cornerWrap !== true,
                    "Real mouse drag out of corner must straighten L-bend Island Group into linear Island Group")

                console.info("NATIVE_POINTER_GESTURES_PASS", root.checks)
            } catch (e) {
                console.error("NATIVE_POINTER_GESTURES_FAIL:", e.message, e.stack)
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
                print("NATIVE_POINTER_GESTURES_SKIP (private_wayland unavailable)")
                return
            cfg = folder / "config/alis"
            cfg.mkdir(parents=True, exist_ok=True)
            data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            data["panelFamily"] = "abyss"
            data["abyss"]["companion"]["enabled"] = False
            data["shellUpdates"]["enabled"] = False
            (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")
            result = run_qs(folder, env, timeout=55)
            bad = ["NATIVE_POINTER_GESTURES_FAIL:", "TypeError:", "ReferenceError:", "Binding loop", "Cannot assign"]
            if result.returncode != 0 or "NATIVE_POINTER_GESTURES_PASS" not in result.stdout or any(b in result.stdout for b in bad):
                print(result.stdout, file=sys.stderr)
                raise SystemExit(f"Native pointer gesture test failed (rc={result.returncode})")
            print("NATIVE_POINTER_GESTURES_PASS")


if __name__ == "__main__":
    run_node_tests()
    run_qml_runtime_tests()
    run_native_pointer_tests()
    print("ABYSS_SELECTION_GROUP_AND_DRAG_GESTURES_ALL_PASS")
