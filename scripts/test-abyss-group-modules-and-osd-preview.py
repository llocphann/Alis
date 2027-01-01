#!/usr/bin/env python3
"""Silent regression test for:
1. Island Module fixed background color (identical to Screen Edge on hover).
2. Group Modules workflow (collapsed/expanded group card, unified group border,
   group rulers, inner-group reorder, drag-outside circular loading ring & detach,
   mixed auto-hide peer reveal & merging, backward-compatible config persistence).
3. OSD preview & live positioning when an Island Module occupies the same edge slot.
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
const G = loadJs('modules/abyss/looks/AbyssGeometry.js');
const P = loadJs('modules/abyss/looks/AbyssPresentation.js');

// 1. Mixed autoHide 6-module top Island cluster (matches user live layout)
const mixedTop = L.normalize([
    { id: 'utilButtons', kind: 'utilButtons', edge: 'top', position: 0.34, detached: true, autoHide: true },
    { id: 'media', kind: 'media', edge: 'top', position: 0.40, detached: true, autoHide: true },
    { id: 'workspaces', kind: 'workspaces', edge: 'top', position: 0.48, detached: true, autoHide: false },
    { id: 'clock', kind: 'clock', edge: 'top', position: 0.56, detached: true, autoHide: true },
    { id: 'weather', kind: 'weather', edge: 'top', position: 0.62, detached: true, autoHide: true },
    { id: 'timer', kind: 'timer', edge: 'top', position: 0.68, detached: true, autoHide: true },
], 'top');

const joinTopOpts = {
    gap: 8,
    edgeThickness: 10,
    edgeThicknesses: { top: 10, right: 16, bottom: 16, left: 16 },
    edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true },
    edgeJoinModules: { top: true, right: false, bottom: false, left: false },
    editing: true,
};
// Place them tightly packed around center
const centeredMixed = L.alignEdgeModules(mixedTop, mixedTop.map(p => p.id), 'top', 'center', 1920, 1080, joinTopOpts, 1).placements;
const recsEdit = L.geometry(centeredMixed, 1920, 1080, joinTopOpts, 1);

// 1a. Edit mode: all 6 grouped into ONE unified island group despite mixed autoHide
const editGroups = L.moduleGroups(recsEdit, 1920, 1080, joinTopOpts);
assert.equal(editGroups.length, 1, `expected 1 edit group, got ${editGroups.length}`);
assert.equal(editGroups[0].detached, true);
assert.equal(editGroups[0].memberIds.length, 6);
assert.equal(editGroups[0].hasAlwaysVisible, true);
assert.equal(editGroups[0].alwaysVisibleCount, 1);
assert.equal(editGroups[0].hasAutoHidden, true);

// 1b. Live static peers (ignoreReveal=true): all 6 in ONE static group
const staticGroups = L.moduleGroups(recsEdit, 1920, 1080, { ...joinTopOpts, editing: false, ignoreReveal: true });
assert.equal(staticGroups.length, 1);
assert.equal(staticGroups[0].memberIds.length, 6);
assert.equal(staticGroups[0].hasAlwaysVisible, true);
assert.equal(staticGroups[0].alwaysVisibleCount, 1);
assert.equal(staticGroups[0].hasAutoHidden, true);

// 1c. Live resting (unrevealed autoHide): only workspaces visible -> 0 island groups
const restGroups = L.detachedIslandGroups(recsEdit, 1920, 1080, {
    ...joinTopOpts,
    editing: false,
    revealProgressById: { utilButtons: 0, media: 0, clock: 0, weather: 0, timer: 0 },
});
assert.equal(restGroups.length, 0, 'resting mixed group must leave workspaces solo');

// 1c-2. Sequential first-tick / last-tick stability: if outer peer utilButtons crosses 0.001
//       while intermediate media/clock/weather/timer are still at 0, cluster MUST stay ONE unified
//       group with constant stableKey (zero standalone pill fracture, zero Repeater surface thrash!)
const partialTickGrp = L.detachedIslandGroups(recsEdit, 1920, 1080, {
    ...joinTopOpts,
    editing: false,
    revealProgressById: { utilButtons: 0.002, media: 0, clock: 0, weather: 0, timer: 0 },
    autoHideRevealedById: { utilButtons: true, media: true, clock: true, weather: true, timer: true },
});
assert.equal(partialTickGrp.length, 1, 'partial first-tick mixed island must not fracture');
assert.equal(partialTickGrp[0].memberIds.length, 6, 'partial first-tick mixed island must keep all 6 members');
assert.equal(partialTickGrp[0].stableKey, staticGroups[0].stableKey, 'partial first-tick stableKey must match full group key');
const collapseTailGrp = L.detachedIslandGroups(recsEdit, 1920, 1080, {
    ...joinTopOpts,
    editing: false,
    revealProgressById: { utilButtons: 0.002, media: 0, clock: 0, weather: 0, timer: 0 },
    autoHideRevealedById: {},
});
assert.equal(collapseTailGrp.length, 1, 'collapse last-tick mixed island must not fracture');
assert.equal(collapseTailGrp[0].stableKey, staticGroups[0].stableKey, 'collapse last-tick stableKey must stay constant');

// 1d. Live mid-reveal (peers at 0.002, 0.35, 0.65, 0.985, 1.0 while workspaces stays 1.0):
//     MUST remain ONE smoothly growing unified pill with zero fracturing or snapping!
//     Anchor expands from its resting solo pill bounds (including symmetric soloPadStart/soloPadEnd)
//     while interior members carry zero double-padding (exact gap between content boxes).
const wsFullRec = recsEdit.find(r => r.id === 'workspaces');
const wsRec = wsFullRec.content;
const anchorStartX0 = wsRec.x - (wsFullRec.soloPadStart || 0);
const anchorStartX1 = wsRec.x + wsRec.width + (wsFullRec.soloPadEnd || 0);
const sortedEditRecs = recsEdit.slice().sort((a, b) => a.along - b.along);
for (let mi = 1; mi < sortedEditRecs.length; ++mi) {
    const prevR = sortedEditRecs[mi - 1];
    const curR = sortedEditRecs[mi];
    assert.equal(prevR.padEnd, 0, `${prevR.id} must drop trailing interior padEnd inside joined island`);
    assert.equal(curR.padStart, 0, `${curR.id} must drop leading interior padStart inside joined island`);
    assert.ok(Math.abs((curR.along + curR.padStart) - (prevR.along + prevR.padStart + prevR.innerSpan) - joinTopOpts.gap) < 1.0,
        `interior visual content gap ${prevR.id}->${curR.id} must equal gap (${joinTopOpts.gap})`);
}
const fullRect = {
    x0: Math.min(...recsEdit.map(r => r.content.x)),
    y0: Math.min(...recsEdit.map(r => r.content.y)),
    x1: Math.max(...recsEdit.map(r => r.content.x + r.content.width)),
    y1: Math.max(...recsEdit.map(r => r.content.y + r.content.height)),
};
let prevSpan = anchorStartX1 - anchorStartX0;
for (const p of [0.002, 0.35, 0.65, 0.985, 1.0]) {
    const grps = L.detachedIslandGroups(recsEdit, 1920, 1080, {
        ...joinTopOpts,
        editing: false,
        revealProgressById: { utilButtons: p, media: p, clock: p, weather: p, timer: p },
    });
    assert.equal(grps.length, 1, `mixed group at progress=${p} must remain 1 unified pill, got ${grps.length}`);
    assert.equal(grps[0].memberIds.length, 6, `mixed group at progress=${p} must retain all 6 members`);
    assert.equal(grps[0].progress, 1, `mixed group with always-visible anchor at progress=${p} must stay solid progress=1`);
    assert.equal(grps[0].mixedReveal, p < 0.999, `mixedReveal flag mismatch at progress=${p}`);
    const expX0 = anchorStartX0 + (fullRect.x0 - anchorStartX0) * p;
    const expX1 = anchorStartX1 + (fullRect.x1 - anchorStartX1) * p;
    assert.ok(Math.abs(grps[0].x - expX0) < 0.25, `progress=${p} x=${grps[0].x} expected=${expX0}`);
    assert.ok(Math.abs((grps[0].x + grps[0].width) - expX1) < 0.25, `progress=${p} x1=${grps[0].x + grps[0].width} expected=${expX1}`);
    assert.ok(grps[0].width >= prevSpan - 0.01, `mixed group width must grow monotonically at progress=${p}`);
    prevSpan = grps[0].width;
}
// 1d-2. 2-member mixed autoHide group [workspaces(NO-AH), clock(AH)] on horizontal AND vertical edges
for (const edge of ['top', 'left']) {
    const horiz = edge === 'top';
    const pairOpts = {
        gap: 8,
        edgeThickness: 10,
        edgeThicknesses: { top: 10, right: 12, bottom: 12, left: 10 },
        edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true },
        edgeJoinModules: { top: edge === 'top', right: false, bottom: false, left: edge === 'left' },
        editing: true,
    };
    const pairPl = L.normalize([
        { id: 'wsPair', kind: 'workspaces', edge, position: 0.48, alignment: 'center', detached: true, autoHide: false },
        { id: 'clkPair', kind: 'clock', edge, position: 0.54, alignment: 'center', detached: true, autoHide: true },
    ], edge);
    const pairCentered = L.alignEdgeModules(pairPl, ['wsPair', 'clkPair'], edge, 'center', 1920, 1080, pairOpts, 1).placements;
    const pairRecs = L.geometry(pairCentered, 1920, 1080, pairOpts, 1);
    const anchorRec = pairRecs.find(r => r.id === 'wsPair');
    const anchorC = anchorRec.content;
    assert.equal(L.detachedIslandGroups(pairRecs, 1920, 1080, { ...pairOpts, editing: false, revealProgressById: { clkPair: 0 } }).length, 0);
    const g35 = L.detachedIslandGroups(pairRecs, 1920, 1080, { ...pairOpts, editing: false, revealProgressById: { clkPair: 0.35 } });
    const g65 = L.detachedIslandGroups(pairRecs, 1920, 1080, { ...pairOpts, editing: false, revealProgressById: { clkPair: 0.65 } });
    const g100 = L.detachedIslandGroups(pairRecs, 1920, 1080, { ...pairOpts, editing: false, revealProgressById: { clkPair: 1.0 } });
    assert.equal(g35.length, 1, `2-member mixed ${edge} group fractured at p=0.35`);
    assert.equal(g65.length, 1, `2-member mixed ${edge} group fractured at p=0.65`);
    assert.equal(g100.length, 1, `2-member mixed ${edge} group failed at p=1.0`);
    const anchorSpan = (horiz ? anchorC.width : anchorC.height) + (anchorRec.soloPadStart || 0) + (anchorRec.soloPadEnd || 0);
    assert.ok(g35[0].span > anchorSpan && g65[0].span > g35[0].span && g100[0].span > g65[0].span,
        `2-member mixed ${edge} span must grow strictly smoothly: anchor=${anchorSpan} g35=${g35[0].span} g65=${g65[0].span} g100=${g100[0].span}`);
}
// 1d-3. All-autoHide 2-member group still uses unified progress morph (mixedReveal=false, hasAlwaysVisible=false)
const allAhPair = L.normalize([
    { id: 'ah1', kind: 'clock', edge: 'top', position: 0.48, alignment: 'center', detached: true, autoHide: true },
    { id: 'ah2', kind: 'battery', edge: 'top', position: 0.54, alignment: 'center', detached: true, autoHide: true },
], 'top');
const allAhRecs = L.geometry(L.alignEdgeModules(allAhPair, ['ah1', 'ah2'], 'top', 'center', 1920, 1080, joinTopOpts, 1).placements, 1920, 1080, joinTopOpts, 1);
const allAh35 = L.detachedIslandGroups(allAhRecs, 1920, 1080, { ...joinTopOpts, editing: false, revealProgressById: { ah1: 0.35, ah2: 0.35 } });
assert.equal(allAh35.length, 1);
assert.equal(allAh35[0].mixedReveal, false);
assert.equal(allAh35[0].hasAlwaysVisible, false);
assert.equal(allAh35[0].hasAutoHidden, true);
assert.ok(Math.abs(allAh35[0].progress - 0.35) < 0.001);

// 1d-3b. All-always-visible 2-member island group has hasAlwaysVisible=true, hasAutoHidden=false
const allVisPair = L.normalize([
    { id: 'vis1', kind: 'clock', edge: 'top', position: 0.48, alignment: 'center', detached: true, autoHide: false },
    { id: 'vis2', kind: 'battery', edge: 'top', position: 0.54, alignment: 'center', detached: true, autoHide: false },
], 'top');
const allVisRecs = L.geometry(L.alignEdgeModules(allVisPair, ['vis1', 'vis2'], 'top', 'center', 1920, 1080, joinTopOpts, 1).placements, 1920, 1080, joinTopOpts, 1);
const allVisGrp = L.detachedIslandGroups(allVisRecs, 1920, 1080, { ...joinTopOpts, editing: false, ignoreReveal: true });
assert.equal(allVisGrp.length, 1);
assert.equal(allVisGrp[0].hasAlwaysVisible, true);
assert.equal(allVisGrp[0].hasAutoHidden, false);

// 1d-4. Stationary open autoHide member + independently animating peer grows monotonically past 0.985 with zero cliff snap
let prevStagW = 0;
for (const p2 of [0.002, 0.35, 0.65, 0.984, 0.986, 0.995, 1.0]) {
    const stag = L.detachedIslandGroups(allAhRecs, 1920, 1080, { ...joinTopOpts, editing: false, revealProgressById: { ah1: 1.0, ah2: p2 } });
    assert.equal(stag.length, 1);
    assert.equal(stag[0].mixedReveal, p2 < 0.999, `staggered autoHide mixedReveal mismatch at p2=${p2}`);
    assert.ok(stag[0].width >= prevStagW - 0.01, `staggered autoHide width must not jump backward at p2=${p2}`);
    prevStagW = stag[0].width;
}

// 1e. Live full-reveal (all at 1.0): merges cleanly into ONE 6-module pill
const fullGroups = L.detachedIslandGroups(recsEdit, 1920, 1080, {
    ...joinTopOpts,
    editing: false,
    revealProgressById: { utilButtons: 1, media: 1, clock: 1, weather: 1, timer: 1 },
});
assert.equal(fullGroups.length, 1, `full-reveal mixed group must merge into 1 pill, got ${fullGroups.length}`);
assert.equal(fullGroups[0].memberIds.length, 6);
assert.equal(fullGroups[0].mixedReveal, false);

// Source hygiene contracts: zero shelf_auto_hide tofu in AbyssEdgeEditor, floating joinedEdge guards, clean translations
const edgeEditorSrc = fs.readFileSync('modules/abyss/AbyssEdgeEditor.qml', 'utf8').replace(/^\.pragma\s+library\s*$/m, "");
assert.ok(!edgeEditorSrc.includes('shelf_auto_hide'), 'AbyssEdgeEditor.qml must not reference broken shelf_auto_hide glyph');
assert.ok(edgeEditorSrc.includes('joinedEdge: previewBody.floatingPopup ? ""'), 'AbyssEdgeEditor previewBody must guard joinedEdge when floatingPopup is true');
const perimeterSrc = fs.readFileSync('modules/abyss/AbyssPerimeter.qml', 'utf8').replace(/^\.pragma\s+library\s*$/m, "");
assert.ok(perimeterSrc.includes('!osd.floatingPopup'), 'AbyssPerimeter osd must guard joinedEdge when floatingPopup is true');
const enUs = JSON.parse(fs.readFileSync('translations/en_US.json', 'utf8').replace(/^\.pragma\s+library\s*$/m, ""));
assert.ok('Group modules' in enUs, 'translations/en_US.json must contain Group modules');
assert.ok(!('Join modules' in enUs), 'translations/en_US.json must not retain orphaned Join modules');

// 2. Attached Screen Edge group detection & mixed autoHide welding
const edgeMixed = L.normalize([
    { id: 'eA', kind: 'clock', edge: 'bottom', position: 0.48, alignment: 'center', autoHide: false },
    { id: 'eB', kind: 'battery', edge: 'bottom', position: 0.52, alignment: 'center', autoHide: true },
], 'bottom');
const edgeJoinOpts = {
    gap: 8,
    edgeThickness: 12,
    edgeWidthAffectsModules: { top: true, right: true, bottom: false, left: true },
    edgeJoinModules: { top: false, right: false, bottom: true, left: false },
    editing: true,
};
const edgeRecs = L.geometry(edgeMixed, 1920, 1080, edgeJoinOpts, 1);
const edgeGroups = L.moduleGroups(edgeRecs, 1920, 1080, edgeJoinOpts);
assert.equal(edgeGroups.length, 1);
assert.equal(edgeGroups[0].detached, false);
assert.deepEqual(Array.from(edgeGroups[0].memberIds), ['eA', 'eB']);

// 3. Reorder inside group works for BOTH alignment:"center" and alignment:"free"
const firstOrder = editGroups[0].memberIds.slice();
const lastId = firstOrder[firstOrder.length - 1];
const firstRec = recsEdit.find(r => r.id === firstOrder[0]);
const reordered = L.reorderGroupMember(centeredMixed, lastId, firstOrder, firstRec.along + 4, 1920, 1080, joinTopOpts, 1);
assert.equal(reordered.rejected, '');
assert.equal(reordered.changed, true);
assert.equal(reordered.order[0], lastId, `expected ${lastId} moved to index 0, got ${reordered.order}`);
const recsAfterReorder = L.geometry(reordered.placements, 1920, 1080, joinTopOpts, 1);
const groupsAfterReorder = L.moduleGroups(recsAfterReorder, 1920, 1080, joinTopOpts);
assert.equal(groupsAfterReorder.length, 1);
assert.equal(groupsAfterReorder[0].memberIds[0], lastId, 'visual geometry must match new reordered index 0');
assert.equal(groupsAfterReorder[0].stableKey, editGroups[0].stableKey, 'stableKey must stay invariant across reorder');

// Locked member in group blocks reorder cleanly
const withLocked = centeredMixed.map(p => p.id === 'workspaces' ? { ...p, locked: true } : p);
const lockedReorder = L.reorderGroupMember(withLocked, lastId, firstOrder, firstRec.along + 4, 1920, 1080, joinTopOpts, 1);
assert.ok(lockedReorder.rejected.length > 0, 'locked member must reject reorder');

// 4. Detach from group: straight-down pops cleanly outside remaining intact 5-member group
const midMember = firstOrder[2]; // workspaces in middle
const midRec = recsEdit.find(r => r.id === midMember);
const detachedSameEdge = L.detachFromGroup(
    centeredMixed, midMember, firstOrder,
    midRec.along + midRec.span / 2, 130,
    1920, 1080, joinTopOpts, 1
);
assert.equal(detachedSameEdge.rejected, '');
const detPlacement = detachedSameEdge.placements.find(p => p.id === midMember);
assert.equal(detPlacement.ungrouped, true, 'detached member must be marked ungrouped=true');
const recsAfterDetach = L.geometry(detachedSameEdge.placements, 1920, 1080, joinTopOpts, 1);
const groupsAfterDetach = L.moduleGroups(recsAfterDetach, 1920, 1080, joinTopOpts);
assert.equal(groupsAfterDetach.length, 1, 'remaining 5 modules must stay ONE intact group (not split in two)');
assert.equal(groupsAfterDetach[0].memberIds.length, 5);
assert.ok(!groupsAfterDetach[0].memberIds.includes(midMember));

// Detach to another edge (bottom)
const detachedOtherEdge = L.detachFromGroup(
    centeredMixed, midMember, firstOrder,
    960, 1050,
    1920, 1080, joinTopOpts, 1
);
assert.equal(detachedOtherEdge.rejected, '');
assert.equal(detachedOtherEdge.detachedEdge, 'bottom');
assert.equal(detachedOtherEdge.placements.find(p => p.id === midMember).edge, 'bottom');
assert.equal(detachedOtherEdge.placements.find(p => p.id === midMember).ungrouped, true);

// Legacy fixture compatibility: ungrouped omitted unless explicitly true
const legacyNorm = L.normalize([{ id: 'leg1', kind: 'clock', edge: 'top', position: 0.5 }], 'top');
assert.equal('ungrouped' in legacyNorm[0], false, 'legacy placements must not gain ungrouped key');

// 5. checkedGroupMove smart guides (center 50% snap)
const movedGrp = L.checkedGroupMove(
    centeredMixed, firstOrder, firstOrder[0],
    firstRec.along + firstRec.span / 2 + 2, 24,
    1920, 1080, joinTopOpts, 1, true, recsEdit
);
assert.equal(movedGrp.rejected, '');
assert.ok(Array.isArray(movedGrp.guides), 'checkedGroupMove must return guides array');

// 6. detachedIslandOverlapRect detects overlapping island and ignores distant/other-edge islands
const osdAlong = 960 - 150;
const osdSpan = 300;
const overlapHit = L.detachedIslandOverlapRect(recsEdit, 'top', osdAlong, osdSpan, 1920, 1080, joinTopOpts);
assert.ok(overlapHit !== null, 'OSD centered over top island group must detect overlap');
assert.ok(overlapHit.depth >= overlapHit.y + overlapHit.height + 5);
const overlapMissEdge = L.detachedIslandOverlapRect(recsEdit, 'bottom', osdAlong, osdSpan, 1920, 1080, joinTopOpts);
assert.equal(overlapMissEdge, null, 'OSD on bottom edge with no bottom islands must return null');
const overlapMissAlong = L.detachedIslandOverlapRect(recsEdit, 'top', 10, 80, 1920, 1080, joinTopOpts);
assert.equal(overlapMissAlong, null, 'OSD far away from top island group must return null');

// 6b. Geometry.clampedPanelAlong catches alignment:"start" and "end" OSD overlaps inside the +padding/-padding clamp zone
const baseInsets = { left: 12, top: 10, right: 12, bottom: 12 };
for (const [align, islPos] of [['start', 367 / 1440], ['end', 1072 / 1440]]) {
    const nearPl = L.normalize([{ id: 'nearIsl', kind: 'clock', edge: 'top', position: islPos, alignment: 'free', detached: true, autoHide: false }], 'top');
    const nearRecs = L.geometry(nearPl, 1440, 900, joinTopOpts, 1);
    const rawAlong = P.along({ edge: 'top', alignment: align }, 'top', 304, 1440, 900, (1440 - 304) / 2, baseInsets);
    const clampedAlong = G.clampedPanelAlong(1440, 900, baseInsets, 'top', rawAlong, 304, 12);
    const ov = L.detachedIslandOverlapRect(nearRecs, 'top', clampedAlong, 304, 1440, 900, joinTopOpts);
    const clr = L.clearanceInsets(baseInsets, L.detachedClearanceRecords(nearRecs, 1440, 900, joinTopOpts), 'top', clampedAlong, 304);
    const pan = G.panel(1440, 900, clr, 'top', rawAlong, 304, 72, 1, 12, [], false);
    assert.ok(ov !== null, `clampedPanelAlong must detect Island overlap for alignment=${align}`);
    assert.ok(pan.content.y - 12 >= nearRecs[0].content.y + nearRecs[0].content.height + 4, `OSD must clear Island for alignment=${align}`);
}

console.log('NODE_GROUP_MODULES_AND_OSD_PASS');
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
    if res.returncode != 0 or "NODE_GROUP_MODULES_AND_OSD_PASS" not in res.stdout:
        print(res.stdout)
        print(res.stderr, file=sys.stderr)
        raise SystemExit(f"Node unit test failed (rc={res.returncode})")
    print("NODE_GROUP_MODULES_AND_OSD_PASS")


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
    with tempfile.TemporaryDirectory(prefix="alis-group-osd-test-") as tmp:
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

        // 1. Standalone AbyssDetachedIslandSurface hover color immutability harness
        AbyssDetachedIslandSurface {
            id: islandPillProbe
            width: 120; height: 36
            active: true
            shape: "pill"
            hovered: false
        }
        AbyssDetachedIslandSurface {
            id: islandCircleProbe
            width: 38; height: 38
            active: true
            shape: "circle"
            hovered: false
        }
        AbyssDetachedIslandSurface {
            id: islandCornerProbe
            width: 140; height: 140
            active: true
            shape: "cornerWrap"
            wrapCorner: "topLeft"
            wrapThickness: 32
            hovered: false
        }

        // 2. Live AbyssBar for mixed autoHide peer reveal verification
        AbyssBar {
            id: liveBar
            anchors.fill: parent
            outputName: "TEST-GROUP-1"
            edge: "top"
            editing: false
            liquidController: controller
            draftOptions: ({
                gap: 8,
                size: 1,
                edgeThickness: 10,
                edgeThicknesses: { top: 10, right: 12, bottom: 12, left: 12 },
                edgeWidthAffectsModules: { top: true, right: true, bottom: false, left: true },
                edgeJoinModules: { top: true, right: false, bottom: true, left: false },
                edgeSizes: { top: 1, right: 1, bottom: 1, left: 1 },
                singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" },
                edgeModuleRadii: { top: -1, right: -1, bottom: -1, left: -1 },
                edgeRoundZeroCorners: { top: false, right: false, bottom: false, left: false }
            })
            draftPlacements: Layout.normalize([
                { id: "mUtil", kind: "utilButtons", edge: "top", position: 0.42, alignment: "center", detached: true, autoHide: true },
                { id: "mWs", kind: "workspaces", edge: "top", position: 0.48, alignment: "center", detached: true, autoHide: false },
                { id: "mWea", kind: "weather", edge: "top", position: 0.52, alignment: "center", detached: true, autoHide: false },
                { id: "mClk", kind: "clock", edge: "top", position: 0.58, alignment: "center", detached: true, autoHide: true, size: 1.4 },
                { id: "eStat", kind: "distroIcon", edge: "bottom", position: 0.48, alignment: "center", detached: false, autoHide: false },
                { id: "eAh", kind: "battery", edge: "bottom", position: 0.52, alignment: "center", detached: false, autoHide: true }
            ], "top")
        }

        // 2b. Dedicated 1-always-visible + N-autoHide Island group live pacing probe
        AbyssBar {
            id: soloAnchorBar
            anchors.fill: parent
            outputName: "TEST-GROUP-PACING"
            edge: "top"
            editing: false
            liquidController: controller
            draftOptions: ({
                gap: 8,
                size: 1,
                edgeThickness: 10,
                edgeThicknesses: { top: 10, right: 12, bottom: 12, left: 12 },
                edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true },
                edgeJoinModules: { top: true, right: false, bottom: false, left: false },
                edgeSizes: { top: 1, right: 1, bottom: 1, left: 1 },
                singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" },
                edgeModuleRadii: { top: -1, right: -1, bottom: -1, left: -1 },
                edgeRoundZeroCorners: { top: false, right: false, bottom: false, left: false }
            })
            draftPlacements: Layout.normalize([
                { id: "pUtil", kind: "utilButtons", edge: "top", position: 0.36, alignment: "center", detached: true, autoHide: true },
                { id: "pMed", kind: "media", edge: "top", position: 0.43, alignment: "center", detached: true, autoHide: true },
                { id: "pWs", kind: "workspaces", edge: "top", position: 0.50, alignment: "center", detached: true, autoHide: false },
                { id: "pClk", kind: "clock", edge: "top", position: 0.57, alignment: "center", detached: true, autoHide: true },
                { id: "pWea", kind: "weather", edge: "top", position: 0.64, alignment: "center", detached: true, autoHide: true }
            ], "top")
            onJoinedIslandKeysChanged: {
                if (root._soloTrackingKeys)
                    root._soloKeyTransitions += 1
            }
            onAutoHideProgressByIdChanged: {
                if (!root._soloTrackingKeys)
                    return
                for (const id of ["pUtil", "pMed", "pClk", "pWea"]) {
                    const it = soloAnchorBar.itemForId(id)
                    if (it && it.visible && !it.joinedInIsland && it.effectiveRevealProgress > 0.001)
                        root._soloFractures += 1
                }
            }
        }

        // 3. Edit-mode AbyssBar + AbyssEdgeEditor
        AbyssBar {
            id: editBar
            anchors.fill: parent
            outputName: "TEST-GROUP-1"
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
            outputName: "TEST-GROUP-1"
            moduleLayer: editBar
            controller: controller
            edgeInsets: ({ left: 12, top: 10, right: 12, bottom: 12 })
            detachHoldDurationMs: 160
        }
    }

    property int step: 0
    property string _reorderedMemberId: ""
    property string _preReorderJoinedKey: ""
    property string _targetDetachId: ""
    property int _detachWaitTicks: 0
    property var _initialGroupOrder: []
    property real _pacingMidProgress: -1
    property bool _soloTrackingKeys: false
    property int _soloKeyTransitions: 0
    property int _soloFractures: 0

    Timer {
        id: driver
        interval: 90
        repeat: true
        running: true
        onTriggered: {
            try {
                if (root.step === 0) {
                    // Verify Island surface background stays fixed to AbyssStyle.surface on hover
                    for (const probe of [islandPillProbe, islandCircleProbe, islandCornerProbe]) {
                        const baseCol = String(AbyssStyle.surface)
                        probe.hovered = false
                        const c0 = String(probe.resolvedFillColor)
                        probe.hovered = true
                        const c1 = String(probe.resolvedFillColor)
                        probe.hovered = false
                        if (c0 !== baseCol || c1 !== baseCol)
                            return root.fail("Island surface changed color on hover (" + probe.shape + "): base=" + baseCol + " rest=" + c0 + " hover=" + c1)
                    }
                    // Verify mixed autoHide liveBar static peer grouping & hover reveal (including 2 consecutive non-autoHide peers)
                    if (liveBar.joinedIslandStaticGroups.length !== 1 || liveBar.joinedIslandStaticGroups[0].memberIds.length !== 4)
                        return root.fail("liveBar expected 1 static mixed island group of 4, got " + JSON.stringify(liveBar.joinedIslandStaticGroups))
                    if (liveBar.joinedStaticGroups.length !== 2)
                        return root.fail("liveBar expected 2 static groups (top island + bottom edge), got " + liveBar.joinedStaticGroups.length)
                    const mUtil = liveBar.itemForId("mUtil")
                    const mWs = liveBar.itemForId("mWs")
                    const mWea = liveBar.itemForId("mWea")
                    const mClk = liveBar.itemForId("mClk")
                    const eAh = liveBar.itemForId("eAh")
                    if (!mUtil || !mWs || !mWea || !mClk || !eAh)
                        return root.fail("liveBar delegates not ready yet")
                    if (mUtil.autoHideRevealed || mClk.autoHideRevealed || eAh.autoHideRevealed)
                        return root.fail("autoHide peers should start hidden before hover")
                    AbyssRenderPolicy._testProfileOverride = "balanced"
                    // Mixed autoHide island members must use calmly paced expansion duration (>=360ms), while 1-anchor solo islands slow slightly further (>=450ms) and attached edge autoHide keeps normal duration
                    if (!mUtil.inMixedAutoHideIslandGroup || !mClk.inMixedAutoHideIslandGroup || eAh.inMixedAutoHideIslandGroup)
                        return root.fail("inMixedAutoHideIslandGroup mismatch: util=" + mUtil.inMixedAutoHideIslandGroup + " clk=" + mClk.inMixedAutoHideIslandGroup + " edgeAh=" + eAh.inMixedAutoHideIslandGroup)
                    if (mUtil.inSoloAnchorAutoHideIslandGroup || mClk.inSoloAnchorAutoHideIslandGroup)
                        return root.fail("2-anchor liveBar must not mark inSoloAnchorAutoHideIslandGroup=true")
                    if (mUtil.autoHideAnimDurationMs < 360 || mUtil.autoHideAnimDurationMs !== liveBar.mixedIslandExpandDurationMs)
                        return root.fail("Mixed island autoHideAnimDurationMs must be >=360ms, got " + mUtil.autoHideAnimDurationMs)
                    if (eAh.autoHideAnimDurationMs !== AbyssStyle.motionNormal)
                        return root.fail("Attached edge autoHideAnimDurationMs must stay AbyssStyle.motionNormal (" + AbyssStyle.motionNormal + "), got " + eAh.autoHideAnimDurationMs)
                    // Power Saver must still collapse mixed & solo-anchor island fade durations cleanly to 150ms
                    AbyssRenderPolicy._testProfileOverride = "power-saver"
                    if (liveBar.mixedIslandExpandDurationMs !== 150 || liveBar.soloAnchorIslandExpandDurationMs !== 150 || mUtil.autoHideAnimDurationMs !== 150)
                        return root.fail("Power Saver must keep mixed/solo island duration=150, got " + liveBar.mixedIslandExpandDurationMs + "/" + liveBar.soloAnchorIslandExpandDurationMs + "/" + mUtil.autoHideAnimDurationMs)
                    AbyssRenderPolicy._testProfileOverride = "balanced"
                    if (liveBar.mixedIslandExpandDurationMs < 360 || liveBar.soloAnchorIslandExpandDurationMs < 450)
                        return root.fail("Restoring normal power profile did not restore island durations: " + liveBar.mixedIslandExpandDurationMs + "/" + liveBar.soloAnchorIslandExpandDurationMs)
                    // Hover non-autoHide workspaces -> both autoHide island peers must reveal
                    liveBar.setModuleIdHovered("mWs", true)
                    if (!liveBar._joinedPeerDirectHeld("mUtil") || !liveBar._joinedPeerDirectHeld("mClk"))
                        return root.fail("hovering non-autoHide island peer mWs did not hold autoHide peers")
                    if (!mUtil.autoHideRevealed || !mClk.autoHideRevealed)
                        return root.fail("hovering non-autoHide island peer mWs did not reveal autoHide peers")
                    // Revealed ahTrigger for grouped mixed autoHide island must bridge the full group span (zero dead hole over mWs/mWea)
                    const islGrp = liveBar.joinedIslandStaticGroups[0]
                    const gapMidX = (mWs.x + mWs.width + mWea.x) * 0.5
                    const gapMidY = islGrp.y + islGrp.height * 0.5
                    const hasFullBridge = (liveBar.autoHideTriggerRegions ?? []).some(r =>
                        r && r.width >= islGrp.width && gapMidX >= r.x && gapMidX <= r.x + r.width && gapMidY >= r.y && gapMidY <= r.y + r.height)
                    if (!hasFullBridge)
                        return root.fail("revealed mixed autoHide island trigger must bridge full group span over non-autoHide peers")
                    // Mid-animation (progress = 0.35 and 0.65) in liveBar must stay ONE unified smoothly growing pill
                    liveBar._setAutoHideProgress("mUtil", 0.35, true)
                    liveBar._setAutoHideProgress("mClk", 0.35, true)
                    mUtil.autoHideProgress = 0.35
                    mClk.autoHideProgress = 0.35
                    if (liveBar.joinedIslandPaintGroups.length !== 1 || liveBar.joinedIslandKeys.length !== 1)
                        return root.fail("liveBar mid-animation p=0.35 fractured into " + liveBar.joinedIslandPaintGroups.length + " paint groups")
                    const mid35Grp = liveBar.joinedIslandPaintGroups[0]
                    if (!mid35Grp.mixedReveal || mid35Grp.progress !== 1 || mid35Grp.memberIds.length !== 4)
                        return root.fail("liveBar p=0.35 group contract mismatch: " + JSON.stringify(mid35Grp))
                    if (!mUtil.joinedInIsland || !mClk.joinedInIsland || !mWs.joinedInIsland || !mWea.joinedInIsland)
                        return root.fail("liveBar p=0.35 members must all be joinedInIsland=true (no separate pills)")
                    if (!mUtil._mixedIslandClipActive || !mClk._mixedIslandClipActive || mWs._mixedIslandClipActive)
                        return root.fail("liveBar p=0.35 clip state mismatch: util=" + mUtil._mixedIslandClipActive + " clk=" + mClk._mixedIslandClipActive + " ws=" + mWs._mixedIslandClipActive)
                    const midSurfaces35 = root.findAllByObjectName(liveBar, "abyssJoinedIslandSurface", [])
                    if (midSurfaces35.length !== 1 || midSurfaces35[0].liquidActive || midSurfaces35[0].revealProgress !== 1)
                        return root.fail("liveBar p=0.35 expected 1 solid non-liquid unified surface, got " + midSurfaces35.length)
                    // Mixed-height group must stay cross-axis locked with 0px paint-vs-layout drift and never allocate liquid shader
                    const midLay35 = liveBar.joinedIslandLayoutGroups[0]
                    if (!midLay35 || Math.abs(mid35Grp.y - midLay35.y) > 0.25 || Math.abs(mid35Grp.height - midLay35.height) > 0.25)
                        return root.fail("liveBar mixed-height paint vs layout drift at p=0.35: paint=" + JSON.stringify(mid35Grp) + " layout=" + JSON.stringify(midLay35))
                    if (mWs.placementAnimating || mClk.placementAnimating)
                        return root.fail("liveBar mixed-height cross-axis centering must not lag behind Behavior on y")
                    const liquidLdrs = root.findAllByObjectName(liveBar, "abyssJoinedIslandLiquidLoader", [])
                    if (liquidLdrs.some(l => l.active))
                        return root.fail("Mixed-autoHide group with always-visible anchor must not eagerly activate AbyssFloatingLiquidPopup")
                    const w35 = mid35Grp.width
                    liveBar._setAutoHideProgress("mUtil", 0.65, true)
                    liveBar._setAutoHideProgress("mClk", 0.65, true)
                    mUtil.autoHideProgress = 0.65
                    mClk.autoHideProgress = 0.65
                    if (liveBar.joinedIslandPaintGroups.length !== 1)
                        return root.fail("liveBar mid-animation p=0.65 fractured into " + liveBar.joinedIslandPaintGroups.length + " paint groups")
                    const w65 = liveBar.joinedIslandPaintGroups[0].width
                    const anchorW = (mWea.x + mWea.width) - mWs.x
                    const fullW = islGrp.width
                    if (!(anchorW < w35 && w35 < w65 && w65 < fullW))
                        return root.fail("liveBar mixed island width must grow smoothly: anchor=" + anchorW + " w35=" + w35 + " w65=" + w65 + " full=" + fullW)
                    mUtil.autoHideProgress = 1
                    mClk.autoHideProgress = 1
                    liveBar._setAutoHideProgress("mUtil", 1, true)
                    liveBar._setAutoHideProgress("mClk", 1, true)
                    liveBar.setModuleIdHovered("mWs", false)
                    // Hover non-autoHide attached edge peer eStat -> attached autoHide peer eAh must reveal
                    liveBar.setModuleIdHovered("eStat", true)
                    if (!liveBar._joinedPeerDirectHeld("eAh") || !eAh.autoHideRevealed)
                        return root.fail("hovering non-autoHide edge peer eStat did not reveal eAh")
                    liveBar.setModuleIdHovered("eStat", false)

                    // Seed editor with 4 top Island modules (mixed autoHide) + 1 bottom module
                    editor.begin()
                    editor.draft = Layout.normalize([
                        { id: "gUtil", kind: "utilButtons", edge: "top", position: 0.40, alignment: "center", detached: true, autoHide: true },
                        { id: "gWs", kind: "workspaces", edge: "top", position: 0.46, alignment: "center", detached: true, autoHide: false },
                        { id: "gClk", kind: "clock", edge: "top", position: 0.54, alignment: "center", detached: true, autoHide: true },
                        { id: "gBat", kind: "battery", edge: "top", position: 0.60, alignment: "center", detached: true, autoHide: true },
                        { id: "soloBot", kind: "tray", edge: "bottom", position: 0.5, alignment: "center", detached: false, autoHide: false }
                    ], "top")
                    editor.editingEdge = "top"
                    editor.edgeJoinModules = ({ top: false, right: false, bottom: false, left: false })
                    editor.refreshHandles()
                    root.step = 1
                    return
                }

                if (root.step === 1) {
                    if (editor.editorGroups.length !== 0)
                        return root.fail("Expected 0 editorGroups before enabling Group modules")
                    const joinBtn = root.findByObjectName(editor, "abyssJoinNearbyModules")
                    if (!joinBtn || joinBtn.text !== "Group modules")
                        return root.fail("Expected Group modules button text, got " + (joinBtn ? joinBtn.text : "null"))
                    editor.setGroupModulesForEdge("top", true)
                    root.step = 2
                    return
                }

                if (root.step === 2) {
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].memberIds.length !== 4)
                        return root.fail("Expected 1 group of 4 after Group modules, got " + JSON.stringify(editor.editorGroups))
                    const grp = editor.editorGroups[0]
                    root._initialGroupOrder = grp.memberIds.slice()
                    const grpEntries = editor.filteredGalleryEntries.filter(e => e.isGroup)
                    const memberEntries = editor.filteredGalleryEntries.filter(e => e.isGroupMember)
                    if (grpEntries.length !== 1 || memberEntries.length !== 0)
                        return root.fail("Collapsed group must emit 1 group entry and 0 member entries; got grp=" + grpEntries.length + " mem=" + memberEntries.length)
                    if (editor._galleryEntryWidth(grpEntries[0]) <= 140)
                        return root.fail("Collapsed group tile must be wider than regular tile, got " + editor._galleryEntryWidth(grpEntries[0]))
                    const outlines = root.findAllByObjectName(editor, "abyssModuleGroupOutline", [])
                    if (outlines.length !== 1 || !outlines[0].visible)
                        return root.fail("Expected 1 visible abyssModuleGroupOutline, got " + outlines.length)
                    // Verify GroupTileArt renders actual member count & icon list (guards against QVariantList Array.isArray bug)
                    const galleryTiles = root.findAllByObjectName(editor, "abyssModuleGalleryTile", [])
                    const grpTile = galleryTiles.find(t => String(t.tileId || "").startsWith("group:"))
                    if (!grpTile)
                        return root.fail("Collapsed group gallery tile not found in Repeater")
                    let grpArtFound = false
                    const scanArt = (item) => {
                        if (!item) return
                        if (item.totalMembers !== undefined && item.shownKinds !== undefined) {
                            grpArtFound = true
                            if (item.totalMembers !== 4 || item.shownKinds.length !== 4)
                                throw new Error("GroupTileArt must render 4 members/icons, got total=" + item.totalMembers + " shown=" + item.shownKinds.length)
                        }
                        const ch = item.children || []
                        for (let i = 0; i < ch.length; ++i) scanArt(ch[i])
                    }
                    scanArt(grpTile)
                    if (!grpArtFound)
                        return root.fail("GroupTileArt child not found inside collapsed group tile")
                    editor.moduleSearchText = "clock"
                    const searchHits = editor.filteredGalleryEntries
                    if (!searchHits.some(e => !e.isGroup && e.placementId === "gClk"))
                        return root.fail("Searching clock while group is collapsed must include gClk member entry")
                    editor.moduleSearchText = ""

                    editor.selectGroup(grp.memberIds)
                    const ruler = root.findByObjectName(editor, "abyssLayoutRuler")
                    if (!ruler)
                        return root.fail("abyssLayoutRuler not found")
                    const grpBands = ruler.activeReadoutBands()
                    if (grpBands.length !== 1 || grpBands[0].kind !== "group" || Math.abs(grpBands[0].span - grp.span) > 2)
                        return root.fail("Whole-group ruler expected 1 group band matching grp.span=" + grp.span + ", got " + JSON.stringify(grpBands))
                    // Verify vertical left/right ruler badge clearance with real measured pill width (140px)
                    const leftBox = { x: 18, y: 200, width: 34, height: 220 }
                    const leftCx = ruler._badgeCrossPos("left", 22, 1, leftBox, 140)
                    if (leftCx - 70 < leftBox.x + leftBox.width + 8)
                        return root.fail("Left vertical ruler pill overlaps Island: leftEdge=" + (leftCx - 70) + " boxRight=" + (leftBox.x + leftBox.width))
                    const rightBox = { x: 1228, y: 200, width: 34, height: 220 }
                    const rightCx = ruler._badgeCrossPos("right", 1258, -1, rightBox, 140)
                    if (rightCx + 70 > rightBox.x - 8)
                        return root.fail("Right vertical ruler pill overlaps Island: rightEdge=" + (rightCx + 70) + " boxLeft=" + rightBox.x)

                    editor.toggleGroupExpanded(grp.stableKey)
                    const expandedMembers = editor.filteredGalleryEntries.filter(e => e.isGroupMember)
                    if (expandedMembers.length !== 4)
                        return root.fail("Expanded group expected 4 member entries, got " + expandedMembers.length)
                    // Verify ModuleTileArt inside expanded group tiles has zero shelf_auto_hide tofu glyphs
                    // and uses auto_awesome_motion for autoHide member tiles
                    let foundAutoMotionInMemberArt = false
                    const scanGlyphs = (item, insideAutoHideMemberArt) => {
                        if (!item) return
                        const isAutoHideMemberArt = insideAutoHideMemberArt
                            || (item.inGroup === true && item.autoHide === true && item.kind !== undefined)
                        if (item.text === "shelf_auto_hide")
                            throw new Error("Found broken shelf_auto_hide tofu glyph in gallery!")
                        if (isAutoHideMemberArt && item.text === "auto_awesome_motion")
                            foundAutoMotionInMemberArt = true
                        const ch = item.children || []
                        for (let i = 0; i < ch.length; ++i) scanGlyphs(ch[i], isAutoHideMemberArt)
                    }
                    const expandedTiles = root.findAllByObjectName(editor, "abyssModuleGalleryTile", [])
                    for (let i = 0; i < expandedTiles.length; ++i)
                        scanGlyphs(expandedTiles[i], false)
                    if (!foundAutoMotionInMemberArt)
                        return root.fail("Expected auto_awesome_motion badge inside expanded autoHide ModuleTileArt")

                    const targetId = grp.memberIds[grp.memberIds.length - 1]
                    root._reorderedMemberId = targetId
                    editor.select(targetId)
                    const innerBands = ruler.activeReadoutBands()
                    if (!innerBands.some(b => b.kind === "groupContext") || !innerBands.some(b => b.kind === "module" && b.id === targetId))
                        return root.fail("Inner member ruler expected groupContext + module band, got " + JSON.stringify(innerBands))

                    const startX = grp.x + grp.width - 10
                    const midY = grp.y + grp.height * 0.5
                    root._preReorderJoinedKey = String(editBar.joinedIslandKeys[0] || "")
                    editor.startDrag(targetId, startX, midY)
                    if (!editor._innerGroupDrag)
                        return root.fail("Dragging selected inner member must enter _innerGroupDrag")
                    editor.move(targetId, grp.x + 8, midY)
                    if (editor._detachHoldActive)
                        return root.fail("Reordering inside group must not trigger detach loading ring")
                    root.step = 3
                    return
                }

                if (root.step === 3) {
                    const grp = editor.editorGroups[0]
                    if (!grp || grp.memberIds[0] !== root._reorderedMemberId)
                        return root.fail("Inner-group reorder did not move " + root._reorderedMemberId + " to index 0; order=" + JSON.stringify(grp?.memberIds))
                    if (root._preReorderJoinedKey.length > 0 && String(editBar.joinedIslandKeys[0] || "") !== root._preReorderJoinedKey)
                        return root.fail("Inner-group reorder must keep joinedIslandKeys stable (no surface recreation): before=" + root._preReorderJoinedKey + " after=" + editBar.joinedIslandKeys[0])
                    const detachRing = root.findByObjectName(editor, "abyssGroupDetachRing")
                    const detachGhost = root.findByObjectName(editor, "abyssGroupDetachGhost")
                    if (!detachRing || !detachGhost)
                        return root.fail("abyssGroupDetachRing or abyssGroupDetachGhost not found")
                    editor.move(root._reorderedMemberId, grp.x + grp.width * 0.5, grp.y + grp.height + 90)
                    if (!editor._detachHoldActive || !detachRing.visible || !detachGhost.visible)
                        return root.fail("Dragging outside group must activate abyssGroupDetachGhost and abyssGroupDetachRing")
                    if (detachGhost.y < grp.y + grp.height + 20 || detachRing.y < grp.y + grp.height + 20)
                        return root.fail("Detach ghost/ring must stay clear below top Island group: ghostY=" + detachGhost.y + " ringY=" + detachRing.y + " grpBottom=" + (grp.y + grp.height))
                    const besideRight = detachRing.x >= detachGhost.x + detachGhost.width + 4
                    const besideLeft = detachRing.x + detachRing.width <= detachGhost.x - 4
                    if (!besideRight && !besideLeft)
                        return root.fail("Detach ring must sit horizontally beside detach ghost: ghost=(" + detachGhost.x + "," + detachGhost.width + ") ring=(" + detachRing.x + "," + detachRing.width + ")")
                    editor.move(root._reorderedMemberId, grp.x + 12, grp.y + grp.height * 0.5)
                    if (editor._detachHoldActive || detachRing.visible || detachGhost.visible || editor._detachHoldProgress !== 0)
                        return root.fail("Moving back inside group must cancel detach loading ring cleanly")
                    editor.endDrag()

                    root._targetDetachId = grp.memberIds[1]
                    editor.select(root._targetDetachId)
                    editor.startDrag(root._targetDetachId, grp.x + grp.width * 0.5, grp.y + grp.height * 0.5)
                    editor.move(root._targetDetachId, grp.x + grp.width * 0.5, grp.y + grp.height + 110)
                    if (!editor._detachHoldActive)
                        return root.fail("Second outside drag did not start detachHoldAnim")
                    root._detachWaitTicks = 0
                    root.step = 4
                    driver.interval = 60
                    return
                }

                if (root.step === 4) {
                    if (editor._detachHoldActive && ++root._detachWaitTicks < 40)
                        return
                    driver.interval = 90
                    const poppedBeforeJitter = editor.draft.find(p => p && p.id === root._targetDetachId)?.position
                    // Minor hand jitter (< 14px) right after detach completes must NOT jump or re-split the remaining group
                    editor.move(root._targetDetachId, editor._detachPointerX + 5, editor._detachPointerY + 4)
                    const afterJitter = editor.draft.find(p => p && p.id === root._targetDetachId)?.position
                    if (Math.abs(afterJitter - poppedBeforeJitter) > 0.0001)
                        return root.fail("Post-detach minor jitter must keep cleanly popped position: before=" + poppedBeforeJitter + " after=" + afterJitter)
                    editor.endDrag()
                    const detP = editor.draft.find(p => p && p.id === root._targetDetachId)
                    if (!detP || detP.ungrouped !== true)
                        return root.fail("Hold-to-detach did not mark " + root._targetDetachId + " ungrouped=true; draft=" + JSON.stringify(detP))
                    if (editor._detachHoldActive)
                        return root.fail("Detach ring must deactivate after detach completes")
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].memberIds.length !== 3)
                        return root.fail("Remaining group after detach must have 3 intact members, got " + JSON.stringify(editor.editorGroups))
                    // Expansion must persist onto the remaining 3-member group
                    const expandedAfterDetach = editor.filteredGalleryEntries.filter(e => e.isGroupMember)
                    if (expandedAfterDetach.length !== 3)
                        return root.fail("Detaching from an expanded group must keep remaining 3-member group expanded, got " + expandedAfterDetach.length)
                    // Contextual Rejoin group action must be active for the detached module
                    const rejoinBtn = root.findByObjectName(editor, "abyssModuleRejoinGroup")
                    if (!editor.anyTargetUngrouped || !rejoinBtn || !rejoinBtn.enabled)
                        return root.fail("abyssModuleRejoinGroup must be enabled when an ungrouped module on a grouped edge is selected (anyTargetUngrouped=" + editor.anyTargetUngrouped + ", btn=" + Boolean(rejoinBtn) + ")")
                    // Test Rejoin group -> restores 4-member group cleanly, then Undo back to detached state
                    editor.batch("ungrouped", false)
                    if (editor.anyTargetUngrouped || editor.draft.find(p => p && p.id === root._targetDetachId)?.ungrouped === true)
                        return root.fail("batch('ungrouped', false) must clear ungrouped flag")
                    editor.undo()
                    // Dragging detached module intentionally to another edge clears ungrouped cleanly without phantom offset
                    editor.startDrag(root._targetDetachId, 600, 120)
                    editor.move(root._targetDetachId, 640, stage.height - 16)
                    editor.endDrag()
                    const movedEdgeP = editor.draft.find(p => p && p.id === root._targetDetachId)
                    if (!movedEdgeP || movedEdgeP.edge !== "bottom" || movedEdgeP.ungrouped === true)
                        return root.fail("Moving detached module to another edge must land on bottom and clear ungrouped: " + JSON.stringify(movedEdgeP))
                    editor.undo()
                    editor.undo()
                    root.step = 5
                    return
                }

                if (root.step === 5) {
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].memberIds.length !== 4)
                        return root.fail("Undo after detach must restore 4-member group, got " + JSON.stringify(editor.editorGroups))
                    editor.editingPopups = true
                    editor.previewKind = "osd"
                    editor.draftPositions = [{ kind: "osd", outputName: "TEST-GROUP-1", edge: "top", alignment: "center" }]
                    root.step = 6
                    return
                }

                if (root.step === 6) {
                    const ruler = root.findByObjectName(editor, "abyssLayoutRuler")
                    if (ruler && ruler.activeReadoutBands().length !== 0)
                        return root.fail("Ruler must hide module selection bands while editingPopups=true, got " + JSON.stringify(ruler.activeReadoutBands()))
                    const pv = editor.previewHost
                    const topGrp = editor.editorGroups[0]
                    if (!pv._isOsdPreview)
                        return root.fail("previewHost expected _isOsdPreview=true for kind='osd'")
                    if (pv.padding !== 10)
                        return root.fail("OSD preview padding expected 10 matching live OSD, got " + pv.padding)
                    if (!pv._detachedOverlapRect || !pv.floatingPopup)
                        return root.fail("OSD preview over top Island group must set floatingPopup=true and _detachedOverlapRect")
                    if (pv.joinedEdge !== "")
                        return root.fail("Floating OSD preview must clear joinedEdge, got '" + pv.joinedEdge + "'")
                    if (pv.record?.floating !== true)
                        return root.fail("Floating OSD preview record must set floating=true so SDF chimney is suppressed")
                    const islandBottom = topGrp.y + topGrp.height
                    if (pv.floatingCardRect.y < islandBottom + 4)
                        return root.fail("OSD preview overlaps top Island group: cardY=" + pv.floatingCardRect.y + " islandBottom=" + islandBottom)
                    // Verify edge hint on preview edge ("TOP") is hidden and no visible hint overlaps previewBody
                    const topHint = root.findByObjectName(editor, "abyssEdgeHint_top")
                    if (!topHint || topHint.visible)
                        return root.fail("abyssEdgeHint_top must hide while OSD preview sits on top edge")
                    for (const edgeName of ["top", "right", "bottom", "left"]) {
                        const hint = root.findByObjectName(editor, "abyssEdgeHint_" + edgeName)
                        if (hint && hint.visible) {
                            const r = pv.floatingCardRect
                            const overlap = hint.x < r.x + r.width && hint.x + hint.width > r.x
                                && hint.y < r.y + r.height && hint.y + hint.height > r.y
                            if (overlap)
                                return root.fail("Visible edge hint " + edgeName + " overlaps floating OSD preview")
                        }
                    }
                    // Seed an Island on every edge (top corner+center, bottom center, left center, right center)
                    // to verify dragging OSD preview onto & off Islands cleanly on all 4 edges + corner joinedEdge guard!
                    editor.draft = Layout.normalize([
                        { id: "tCorner", kind: "clock", edge: "top", position: 0.04, alignment: "free", detached: true, autoHide: false },
                        { id: "tCenter", kind: "workspaces", edge: "top", position: 0.50, alignment: "center", detached: true, autoHide: false },
                        { id: "bCenter", kind: "workspaces", edge: "bottom", position: 0.50, alignment: "center", detached: true, autoHide: false },
                        { id: "lCenter", kind: "workspaces", edge: "left", position: 0.50, alignment: "center", detached: true, autoHide: false },
                        { id: "rCenter", kind: "workspaces", edge: "right", position: 0.50, alignment: "center", detached: true, autoHide: false }
                    ], "top")
                    editor.refreshHandles()
                    // Corner Island with joinCorner=true -> must still float with joinedEdge === ""
                    editor.draftPositions = [{ kind: "osd", outputName: "TEST-GROUP-1", edge: "top", alignment: "left", joinCorner: true }]
                    root.step = 65
                    return
                }

                if (root.step === 65) {
                    const pv = editor.previewHost
                    if (!pv.floatingPopup || pv.joinedEdge !== "")
                        return root.fail("Corner-island OSD with joinCorner=true must float with empty joinedEdge: float=" + pv.floatingPopup + " joined='" + pv.joinedEdge + "'")
                    // Drag OSD preview onto and off each Island across all 4 edges via editor.movePreview
                    const recs = editBar.layoutRecords
                    const checks = [
                        { id: "tCenter", edge: "top", onPt: [stage.width * 0.5, 22], offPt: [stage.width * 0.85, 22] },
                        { id: "bCenter", edge: "bottom", onPt: [stage.width * 0.5, stage.height - 22], offPt: [stage.width * 0.85, stage.height - 22] },
                        { id: "lCenter", edge: "left", onPt: [22, stage.height * 0.5], offPt: [22, stage.height * 0.14] },
                        { id: "rCenter", edge: "right", onPt: [stage.width - 22, stage.height * 0.5], offPt: [stage.width - 22, stage.height * 0.14] }
                    ]
                    for (const chk of checks) {
                        const isl = recs.find(r => r && r.id === chk.id)?.content
                        if (!isl) return root.fail("Missing test island " + chk.id)
                        editor.movePreview(chk.onPt[0], chk.onPt[1])
                        if (pv.edge !== chk.edge || !pv.floatingPopup || pv.joinedEdge !== "" || pv.record?.floating !== true)
                            return root.fail("Drag onto " + chk.edge + " Island failed: edge=" + pv.edge + " float=" + pv.floatingPopup + " joined='" + pv.joinedEdge + "'")
                        const cr = pv.floatingCardRect
                        if (!(cr.width > 40 && cr.height > 40 && cr.x >= 0 && cr.y >= 0 && cr.x + cr.width <= stage.width + 0.5 && cr.y + cr.height <= stage.height + 0.5))
                            return root.fail("Floating OSD bounds broken on " + chk.edge + ": " + JSON.stringify(cr))
                        const clear = (chk.edge === "top" && cr.y >= isl.y + isl.height + 4)
                            || (chk.edge === "bottom" && cr.y + cr.height <= isl.y - 4)
                            || (chk.edge === "left" && cr.x >= isl.x + isl.width + 4)
                            || (chk.edge === "right" && cr.x + cr.width <= isl.x - 4)
                        if (!clear)
                            return root.fail("Floating OSD overlaps " + chk.edge + " Island: card=" + JSON.stringify(cr) + " isl=" + JSON.stringify(isl))
                        const activeHint = root.findByObjectName(editor, "abyssEdgeHint_" + chk.edge)
                        if (activeHint && activeHint.visible)
                            return root.fail("Edge hint abyssEdgeHint_" + chk.edge + " stayed visible over OSD preview")
                        // Now drag OFF the Island on the same edge -> must re-attach cleanly
                        editor.movePreview(chk.offPt[0], chk.offPt[1])
                        if (pv.edge !== chk.edge || pv.floatingPopup !== false || pv.record?.floating === true)
                            return root.fail("Drag off " + chk.edge + " Island did not re-attach cleanly: edge=" + pv.edge + " float=" + pv.floatingPopup)
                        const surf = pv.record?.surface
                        if (!surf || !(surf.width > 40 && surf.height > 40))
                            return root.fail("Attached OSD surface bounds broken on " + chk.edge + ": " + JSON.stringify(surf))
                    }
                    // Verify clamped-along OSD overlap at alignment:"start" (Island positioned right inside Geometry.panel's +padding clamp zone)
                    const startSpan = pv.span
                    const startEdgeRight = 12 + startSpan
                    const clampIslX = startEdgeRight + 10 // > raw along+span+8, but < clampedAlong+span+8!
                    editor.draft = Layout.normalize([
                        { id: "clampIsl", kind: "clock", edge: "top", position: (clampIslX + 42) / stage.width, alignment: "free", detached: true, autoHide: false }
                    ], "top")
                    editor.refreshHandles()
                    editor.draftPositions = [{ kind: "osd", outputName: "TEST-GROUP-1", edge: "top", alignment: "start" }]
                    root.step = 66
                    return
                }

                if (root.step === 66) {
                    const pv = editor.previewHost
                    const clampIsl = editBar.layoutRecords.find(r => r && r.id === "clampIsl")?.content
                    if (!clampIsl)
                        return root.fail("Missing clampIsl record")
                    if (!pv.floatingPopup || pv.joinedEdge !== "" || pv.floatingCardRect.y < clampIsl.y + clampIsl.height + 4)
                        return root.fail("Clamped alignment:'start' OSD preview failed to detect Island inside +padding clamp zone: float=" + pv.floatingPopup + " card=" + JSON.stringify(pv.floatingCardRect) + " isl=" + JSON.stringify(clampIsl))
                    // Reset to clean bottom (no bottom island) and left checks
                    editor.draft = Layout.normalize([
                        { id: "gUtil", kind: "utilButtons", edge: "top", position: 0.40, alignment: "center", detached: true, autoHide: true },
                        { id: "gWs", kind: "workspaces", edge: "top", position: 0.46, alignment: "center", detached: true, autoHide: false },
                        { id: "gClk", kind: "clock", edge: "top", position: 0.54, alignment: "center", detached: true, autoHide: true },
                        { id: "gBat", kind: "battery", edge: "top", position: 0.60, alignment: "center", detached: true, autoHide: true },
                        { id: "soloBot", kind: "tray", edge: "bottom", position: 0.5, alignment: "center", detached: false, autoHide: false }
                    ], "top")
                    editor.refreshHandles()
                    editor.draftPositions = [{ kind: "osd", outputName: "TEST-GROUP-1", edge: "bottom", alignment: "center" }]
                    root.step = 7
                    return
                }

                if (root.step === 7) {
                    const pv = editor.previewHost
                    if (pv._detachedOverlapRect !== null || pv.floatingPopup !== false)
                        return root.fail("OSD preview on bottom edge without islands must not float")
                    editor.draftPositions = [{ kind: "osd", outputName: "TEST-GROUP-1", edge: "left", alignment: "center" }]
                    root.step = 8
                    return
                }

                if (root.step === 8) {
                    const pv = editor.previewHost
                    if (pv.edge !== "left")
                        return root.fail("OSD preview expected edge='left', got " + pv.edge)
                    if (!(pv.span > 40 && pv.depth > 100 && pv.placementVisible))
                        return root.fail("Left-edge OSD preview collapsed or evicted: span=" + pv.span + " depth=" + pv.depth + " vis=" + pv.placementVisible)
                    const previewItem = pv.contentItem?.item
                    if (!previewItem || previewItem.kind !== "osd")
                        return root.fail("OSD preview content item missing: status=" + pv.contentItem?.status)
                    // Verify AbyssLayoutPreview routed kind='osd' to AbyssOsdContent and forwarded participant -> verticalEdge=true
                    const kids = previewItem.children || []
                    let osdVertFound = false
                    for (let i = 0; i < kids.length; ++i) {
                        const loaderItem = kids[i]?.item
                        if (loaderItem && loaderItem.verticalEdge === true)
                            osdVertFound = true
                    }
                    if (!osdVertFound)
                        return root.fail("AbyssLayoutPreview did not forward participant to AbyssOsdContent for vertical left-edge OSD preview")
                    // Also verify vertical (left) 2-member Island group detach dissolves into 2 standalone tiles
                    editor.editingPopups = false
                    editor.draft = Layout.normalize([
                        { id: "vA", kind: "clock", edge: "left", position: 0.45, alignment: "center", detached: true, autoHide: false },
                        { id: "vB", kind: "battery", edge: "left", position: 0.55, alignment: "center", detached: true, autoHide: true }
                    ], "left")
                    editor.editingEdge = "left"
                    editor.edgeJoinModules = ({ top: false, right: false, bottom: false, left: true })
                    editor.refreshHandles()
                    root.step = 9
                    return
                }

                if (root.step === 9) {
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].edge !== "left" || editor.editorGroups[0].memberIds.length !== 2)
                        return root.fail("Expected 1 vertical left Island group of 2, got " + JSON.stringify(editor.editorGroups))
                    const vGrp = editor.editorGroups[0]
                    const vFirst = vGrp.memberIds[0]
                    editor.select(vFirst)
                    editor.startDrag(vFirst, vGrp.x + vGrp.width * 0.5, vGrp.y + 8)
                    editor.move(vFirst, vGrp.x + vGrp.width * 0.5, vGrp.y + vGrp.height - 6)
                    editor.endDrag()
                    if (editor.editorGroups[0].memberIds[1] !== vFirst)
                        return root.fail("Vertical left group reorder failed: order=" + JSON.stringify(editor.editorGroups[0].memberIds))
                    editor.select(vFirst)
                    editor.startDrag(vFirst, vGrp.x + vGrp.width * 0.5, vGrp.y + vGrp.height - 6)
                    editor.move(vFirst, vGrp.x + vGrp.width + 95, vGrp.y + vGrp.height * 0.5)
                    if (!editor._detachHoldActive)
                        return root.fail("Vertical group outside drag did not start detach ring")
                    root.step = 10
                    driver.interval = 260
                    return
                }

                if (root.step === 10) {
                    driver.interval = 90
                    editor.endDrag()
                    if (editor.editorGroups.length !== 0)
                        return root.fail("Detaching from a 2-member vertical group must dissolve the group into 2 standalone modules, got " + JSON.stringify(editor.editorGroups))
                    const grpTilesLeft = editor.filteredGalleryEntries.filter(e => e.isGroup)
                    if (grpTilesLeft.length !== 0)
                        return root.fail("Dissolved 2-member group must leave 0 group tiles in gallery")
                    // Trigger live expansion on soloAnchorBar (1 non-autoHide anchor + 4 autoHide peers)
                    // and verify: slowed >=450ms solo-anchor duration, zero key thrash, zero fractures,
                    // smooth mid-flight pacing at ~200ms, and clean full settlement + collapse.
                    const pUtil = soloAnchorBar.itemForId("pUtil")
                    const pMed = soloAnchorBar.itemForId("pMed")
                    const pWs = soloAnchorBar.itemForId("pWs")
                    const pClk = soloAnchorBar.itemForId("pClk")
                    const pWea = soloAnchorBar.itemForId("pWea")
                    if (!pUtil || !pMed || !pWs || !pClk || !pWea || !pUtil.inSoloAnchorAutoHideIslandGroup || !pClk.inSoloAnchorAutoHideIslandGroup)
                        return root.fail("soloAnchorBar 1-anchor mixed island delegates not ready")
                    if (pUtil.autoHideAnimDurationMs < 450 || pUtil.autoHideAnimDurationMs !== soloAnchorBar.soloAnchorIslandExpandDurationMs)
                        return root.fail("1-anchor mixed island duration must be >=450ms, got " + pUtil.autoHideAnimDurationMs)
                    if (pUtil.autoHideAnimDurationMs <= soloAnchorBar.mixedIslandExpandDurationMs)
                        return root.fail("1-anchor island duration (" + pUtil.autoHideAnimDurationMs + ") must be slower than multi-anchor mixed duration (" + soloAnchorBar.mixedIslandExpandDurationMs + ")")
                    if (pUtil.autoHideProgress > 0.001 || pClk.autoHideProgress > 0.001)
                        return root.fail("soloAnchorBar autoHide peers must start at 0 before hover")
                    root._soloKeyTransitions = 0
                    root._soloFractures = 0
                    root._soloTrackingKeys = true
                    soloAnchorBar.setModuleIdHovered("pWs", true)
                    if (!pUtil.autoHideRevealed || !pMed.autoHideRevealed || !pClk.autoHideRevealed || !pWea.autoHideRevealed)
                        return root.fail("Hovering sole non-autoHide anchor pWs did not reveal all autoHide peers")
                    root.step = 11
                    driver.interval = 190
                    return
                }

                if (root.step === 11) {
                    const pUtil = soloAnchorBar.itemForId("pUtil")
                    const pClk = soloAnchorBar.itemForId("pClk")
                    root._pacingMidProgress = pUtil.autoHideProgress
                    if (!(pUtil.autoHideProgress > 0.08 && pUtil.autoHideProgress < 0.85)
                            || !(pClk.autoHideProgress > 0.08 && pClk.autoHideProgress < 0.85))
                        return root.fail("Mixed 1-anchor island expansion mid-flight should be cleanly between 0.08..0.85, got util=" + pUtil.autoHideProgress + " clk=" + pClk.autoHideProgress)
                    if (root._soloFractures !== 0 || root._soloKeyTransitions !== 1)
                        return root.fail("1-anchor mixed island expand thrashed surfaces or fractured: fractures=" + root._soloFractures + " keyTransitions=" + root._soloKeyTransitions)
                    root.step = 12
                    driver.interval = 560
                    return
                }

                if (root.step === 12) {
                    const pUtil = soloAnchorBar.itemForId("pUtil")
                    const pClk = soloAnchorBar.itemForId("pClk")
                    if (pUtil.autoHideProgress < 0.99 || pClk.autoHideProgress < 0.99)
                        return root.fail("Mixed 1-anchor island expansion did not settle cleanly to 1.0 after ~750ms: util=" + pUtil.autoHideProgress + " clk=" + pClk.autoHideProgress)
                    soloAnchorBar.setModuleIdHovered("pWs", false)
                    root.step = 13
                    driver.interval = 950
                    return
                }

                if (root.step === 13) {
                    const pUtil = soloAnchorBar.itemForId("pUtil")
                    const pClk = soloAnchorBar.itemForId("pClk")
                    root._soloTrackingKeys = false
                    if (pUtil.autoHideProgress > 0.01 || pClk.autoHideProgress > 0.01)
                        return root.fail("Mixed 1-anchor island collapse did not settle cleanly to 0.0: util=" + pUtil.autoHideProgress + " clk=" + pClk.autoHideProgress)
                    if (root._soloFractures !== 0 || root._soloKeyTransitions !== 2)
                        return root.fail("1-anchor mixed island full hover+collapse cycle must have 0 fractures and exactly 2 key transitions, got fractures=" + root._soloFractures + " keyTransitions=" + root._soloKeyTransitions)
                    editor.draft = Layout.normalize([
                        { id: "hintMod", kind: "clock", edge: "left", position: 0.14, alignment: "free", detached: false, autoHide: false }
                    ], "top")
                    editor.editingPopups = false
                    editor.refreshHandles()
                    root.step = 14
                    driver.interval = 80
                    return
                }

                if (root.step === 14) {
                    const checkHintDodges = (label, edgeName, obstaclesList) => {
                        editor.liveObstacleRects = obstaclesList
                        const hint = root.findByObjectName(editor, "abyssEdgeHint_" + edgeName)
                        if (!hint || !hint.visible)
                            return root.fail(label + ": abyssEdgeHint_" + edgeName + " must remain visible when clear alternate slot exists")
                        const hp = hint.hintPlacement
                        const hw = Math.max(1, hint.width || hint.implicitWidth)
                        const hh = Math.max(1, hint.height || hint.implicitHeight)
                        for (const o of obstaclesList) {
                            const hits = hp.x < o.x + o.width + 8 && hp.x + hw > o.x - 8
                                && hp.y < o.y + o.height + 8 && hp.y + hh > o.y - 8
                            if (hits)
                                return root.fail(label + ": abyssEdgeHint_" + edgeName + " overlaps obstacle " + JSON.stringify(o) + " at " + JSON.stringify(hp))
                        }
                        return true
                    }
                    // 1) Expanded top-center Recording OSD
                    if (!checkHintDodges("Expanded top Recording OSD", "top", [
                        { x: stage.width * 0.5 - 120, y: 12, width: 240, height: 110 }
                    ]))
                        return
                    // 2) Minimized circular Recording dot right behind TOP default hint
                    if (!checkHintDodges("Minimized circular Recording OSD dot", "top", [
                        { x: stage.width * 0.5 - 18, y: 48, width: 36, height: 36 }
                    ]))
                        return
                    // 3) Default center obstacles on ALL 4 edges simultaneously
                    const allFourObstacles = [
                        { x: stage.width * 0.5 - 90, y: 12, width: 180, height: 95 },
                        { x: stage.width * 0.5 - 90, y: stage.height - 110, width: 180, height: 95 },
                        { x: 12, y: stage.height * 0.5 - 70, width: 120, height: 140 },
                        { x: stage.width - 132, y: stage.height * 0.5 - 70, width: 120, height: 140 }
                    ]
                    for (const eName of ["top", "bottom", "left", "right"]) {
                        if (!checkHintDodges("All-4-edges simultaneous obstacles (" + eName + ")", eName, allFourObstacles))
                            return
                    }
                    // 4) Fully blocked top edge band -> hides gracefully while other edges stay visible
                    editor.liveObstacleRects = [
                        { x: 0, y: 0, width: stage.width, height: stage.height * 0.28 }
                    ]
                    const blockedTop = root.findByObjectName(editor, "abyssEdgeHint_top")
                    const clearBot = root.findByObjectName(editor, "abyssEdgeHint_bottom")
                    if (!blockedTop || blockedTop.visible)
                        return root.fail("abyssEdgeHint_top must hide gracefully when entire top edge band is blocked")
                    if (!clearBot || !clearBot.visible)
                        return root.fail("abyssEdgeHint_bottom must remain visible when only top band is blocked")
                    editor.liveObstacleRects = []
                    AbyssRenderPolicy._testProfileOverride = ""
                    console.info("QML_GROUP_MODULES_AND_OSD_RUNTIME_PASS")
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
        if res.returncode != 0 or "QML_GROUP_MODULES_AND_OSD_RUNTIME_PASS" not in combined:
            print(combined, file=sys.stderr)
            raise SystemExit(f"QML runtime test failed (rc={res.returncode})")
        print("QML_GROUP_MODULES_AND_OSD_RUNTIME_PASS")


if __name__ == "__main__":
    run_node_tests()
    run_qml_runtime_tests()
    print("ABYSS_GROUP_MODULES_AND_OSD_PREVIEW_PASS")
