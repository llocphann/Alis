#!/usr/bin/env python3
"""Unit + silent offscreen Quickshell runtime verification for joined-strip corner
inheritance (`joinedCornerForModule`, `cornerForModule`, `localSurfaces`, and
`AbyssBar.popupJoinedEdge` / `AbyssEdgeEditor.joinedStripCorner`).
"""
from __future__ import annotations

import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from native_test_session import run_qs

ROOT = Path(__file__).resolve().parents[1]

NODE_TEST_SCRIPT = (
    (ROOT / "modules/abyss/looks/AbyssLayout.js").read_text(encoding="utf-8").replace(".pragma library", "")
    + "\n"
    + """
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

const geomCtx = vm.createContext({});
vm.runInContext(
    fs.readFileSync('modules/abyss/looks/AbyssGeometry.js', 'utf8').replace(/^\\.pragma.*$/mg, ''),
    geomCtx
);

// 1. Exact sanitized live config reproduction: distroIcon (start, joinCorner:true)
// + resources (moved, detached, re-attached, returned -> joinCorner:false)
// + activeWindow + tray + battery (end, joinCorner:true) on top edge.
const userLikeOpts = {
    edgeThickness: 10,
    cornerRadius: 20,
    edgeThicknesses: { top: 10, right: 10, bottom: -1, left: 10 },
    edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
    edgeJoinModules: { top: true, right: false, bottom: false, left: true },
    edgeSizes: { top: 1.3, right: 1, bottom: 0.6, left: 1 },
    gap: 9.65,
    size: 1,
    editing: false,
    extents: {
        distroIcon: 20.4,
        resources: 147.8,
        activeWindow: 120.0,
        clock: 195.0,
        tray: 107.0,
        battery: 70.0,
    }
};

const userStart = normalize([
    { id: 'distroIcon', kind: 'distroIcon', edge: 'top', alignment: 'start', position: 0.0083, joinCorner: true, locked: true, lockPosition: 0.0083, lockScale: 1 },
    { id: 'resources', kind: 'resources', edge: 'top', alignment: 'free', position: 0.0475, joinCorner: true },
    { id: 'activeWindow', kind: 'activeWindow', edge: 'top', alignment: 'free', position: 0.083, joinCorner: false },
    { id: 'clock', kind: 'clock', edge: 'top', alignment: 'center', position: 0.50 },
    { id: 'tray', kind: 'tray', edge: 'top', alignment: 'free', position: 0.96, joinCorner: false },
    { id: 'battery', kind: 'battery', edge: 'top', alignment: 'end', position: 0.9915, joinCorner: true, locked: true, lockPosition: 0.9915, lockScale: 1 },
], 'top');

// Simulate user workflow: move resources away -> detach -> re-attach -> move back beside distroIcon
const editOpts = { ...userLikeOpts, editing: true };
const movedAway = checkedMove(userStart, 'resources', 520, 12, 1920, 1200, editOpts, 1, true);
assert.equal(movedAway.rejected || '', '');
const detachedRes = checkedBatch(movedAway.placements, ['resources'], 'detached', true, 1920, 1200, editOpts, 1);
assert.equal(detachedRes.rejected, '');
assert.equal(detachedRes.placements.find(p => p.id === 'resources').joinCorner, false);
const reattachedRes = checkedBatch(detachedRes.placements, ['resources'], 'detached', false, 1920, 1200, editOpts, 1);
assert.equal(reattachedRes.rejected, '');
const returnedRes = checkedMove(reattachedRes.placements, 'resources', 90, 12, 1920, 1200, editOpts, 1, true);
assert.equal(returnedRes.rejected || '', '');
assert.equal(returnedRes.placements.find(p => p.id === 'resources').joinCorner, true);

const recs = geometry(returnedRes.placements, 1920, 1200, userLikeOpts, 1);
const surfs = localSurfaces(recs, 1920, 1200, userLikeOpts, 1, 36);

// Inner modules keep cornerForModule === '' while inheriting joinedCornerForModule!
assert.equal(cornerForModule(recs, 'distroIcon', 1920, 1200), 'left');
assert.equal(cornerForModule(recs, 'resources', 1920, 1200), '');
assert.equal(cornerForModule(recs, 'activeWindow', 1920, 1200), '');
assert.equal(cornerForModule(recs, 'tray', 1920, 1200), '');
assert.equal(cornerForModule(recs, 'battery', 1920, 1200), 'right');

assert.equal(joinedCornerForModule(recs, 'distroIcon', 1920, 1200, userLikeOpts), 'left');
assert.equal(joinedCornerForModule(recs, 'resources', 1920, 1200, userLikeOpts), 'left');
assert.equal(joinedCornerForModule(recs, 'activeWindow', 1920, 1200, userLikeOpts), 'left');
assert.equal(joinedCornerForModule(recs, 'clock', 1920, 1200, userLikeOpts), '');
assert.equal(joinedCornerForModule(recs, 'tray', 1920, 1200, userLikeOpts), 'right');
assert.equal(joinedCornerForModule(recs, 'battery', 1920, 1200, userLikeOpts), 'right');

// Verify SDF geometry at (14, 150) where ResourcesPopup left edge meets left Screen Edge
const nativeInsets = edgeInsetsForModules(returnedRes.placements, userLikeOpts, 1, 10, 36, false);
const bInsets = clearanceInsets(nativeInsets, surfs, 'top', 0, 340, '');
const resRec = recs.find(r => r.id === 'resources');
const resPopupRaw = geomCtx.placedPanel(1920, 1200, bInsets, 'top', resRec.along + resRec.span / 2 - 170, 340, 170, 1, 14, null, false, null);
const inheritedCorner = joinedCornerForModule(recs, 'resources', 1920, 1200, userLikeOpts);
const resPopupJoined = geomCtx.joinCorner(resPopupRaw, inheritedCorner, 1920, 1200, bInsets);
assert.equal(resPopupJoined.joinedEdge, 'left');
const dUnjoined = geomCtx.distance(14, 150, 1920, 1200, nativeInsets, 20, surfs.concat([resPopupRaw]), 20, 20, {}, nativeInsets);
const dJoined = geomCtx.distance(14, 150, 1920, 1200, nativeInsets, 20, surfs.concat([resPopupJoined]), 20, 20, {}, nativeInsets);
assert.ok(dUnjoined > 0, `without corner weld, notch stays outside SDF: ${dUnjoined}`);
assert.ok(dJoined < 0, `with inherited corner weld, popup welds flush into left Screen Edge: ${dJoined}`);

// 2. All 16 catalog module kinds across all 4 edges & both corners after move -> detach -> reattach -> return
for (const edge of ['top', 'right', 'bottom', 'left']) {
    const horizontal = edge === 'top' || edge === 'bottom';
    const length = horizontal ? 1920 : 1200;
    const baseOpts = {
        edgeThickness: 10,
        cornerRadius: 20,
        edgeThicknesses: { [edge]: 10 },
        edgeWidthAffectsModules: { [edge]: false },
        edgeJoinModules: { [edge]: true },
        gap: 8,
        editing: false,
    };
    const startCorner = horizontal ? 'left' : 'top';
    const endCorner = horizontal ? 'right' : 'bottom';
    for (const kind of catalog) {
        for (const isEnd of [false, true]) {
            const anchorId = 'anchor_' + edge + '_' + (isEnd ? 'end' : 'start');
            const targetId = kind === 'distroIcon' ? 'target_distro' : kind;
            const anchorKind = kind === 'distroIcon' ? 'clock' : 'distroIcon';
            const initial = normalize([
                { id: anchorId, kind: anchorKind, edge, alignment: isEnd ? 'end' : 'start', position: isEnd ? 0.99 : 0.01, joinCorner: true },
                { id: targetId, kind, edge, alignment: 'free', position: isEnd ? 0.92 : 0.08, joinCorner: true },
            ], edge);
            const tEdit = { ...baseOpts, editing: true };
            const midPt = horizontal ? [960, edge === 'top' ? 12 : 1188] : [edge === 'left' ? 12 : 1908, 600];
            const returnCoord = isEnd ? length - 95 : 95;
            const retPt = horizontal ? [returnCoord, edge === 'top' ? 12 : 1188] : [edge === 'left' ? 12 : 1908, returnCoord];
            const s1 = checkedMove(initial, targetId, midPt[0], midPt[1], 1920, 1200, tEdit, 1, true);
            assert.equal(s1.rejected || '', '', `${kind} on ${edge}: move away`);
            const s2 = checkedBatch(s1.placements, [targetId], 'detached', true, 1920, 1200, tEdit, 1);
            assert.equal(s2.rejected, '', `${kind} on ${edge}: detach`);
            const s3 = checkedBatch(s2.placements, [targetId], 'detached', false, 1920, 1200, tEdit, 1);
            assert.equal(s3.rejected, '', `${kind} on ${edge}: reattach`);
            const s4 = checkedMove(s3.placements, targetId, retPt[0], retPt[1], 1920, 1200, tEdit, 1, true);
            assert.equal(s4.rejected || '', '', `${kind} on ${edge}: move back`);
            const checkRecs = geometry(s4.placements, 1920, 1200, baseOpts, 1);
            const expected = isEnd ? endCorner : startCorner;
            if (isDefaultAutoHideKind(kind)) {
                assert.equal(joinedCornerForModule(checkRecs, targetId, 1920, 1200, baseOpts), '',
                    `${kind} on ${edge} (${expected}): unrevealed default-autoHide must not inherit corner`);
                const revealedOpts = { ...baseOpts, autoHideRevealedById: { [targetId]: true } };
                assert.equal(joinedCornerForModule(checkRecs, targetId, 1920, 1200, revealedOpts), expected,
                    `${kind} on ${edge} (${expected}): revealed default-autoHide expected ${expected}`);
            } else {
                const actual = joinedCornerForModule(checkRecs, targetId, 1920, 1200, baseOpts);
                assert.equal(actual, expected, `${kind} on ${edge} (${expected}): expected ${expected}, got ${actual}`);
            }
        }
    }
}

// 3. Guardrails
// 3a. edgeJoinModules: false prevents inner module inheritance while preserving explicit outer joinCorner
assert.equal(joinedCornerForModule(recs, 'resources', 1920, 1200, { ...userLikeOpts, edgeJoinModules: { top: false } }), '');
assert.equal(joinedCornerForModule(recs, 'tray', 1920, 1200, { ...userLikeOpts, edgeJoinModules: { top: false } }), '');
assert.equal(joinedCornerForModule(recs, 'distroIcon', 1920, 1200, { ...userLikeOpts, edgeJoinModules: { top: false } }), 'left');

// 3b. edgeWidthAffectsModules: true with non-zero thickness prevents strip join inheritance
//     while popupCornerForModule still welds near-corner popups on a continuous full-edge bar
assert.equal(joinedCornerForModule(recs, 'resources', 1920, 1200, { ...userLikeOpts, edgeWidthAffectsModules: { top: true } }), '');
assert.equal(popupCornerForModule(recs, 'resources', 1920, 1200, { ...userLikeOpts, edgeWidthAffectsModules: { top: true } }), 'left');
assert.equal(popupCornerForModule(recs, 'clock', 1920, 1200, { ...userLikeOpts, edgeWidthAffectsModules: { top: true } }), '');
assert.equal(popupCornerForModule(recs, 'resources', 1920, 1200, { ...userLikeOpts, edgeJoinModules: { top: false } }), '');

// 3c. Legacy configs/presets with joinCorner: false upgrade automatically to default-ON
const legacyExplicitOff = normalize([
    { id: 'distroIcon', kind: 'distroIcon', edge: 'top', alignment: 'start', position: 0.0083, joinCorner: false },
    { id: 'resources', kind: 'resources', edge: 'top', alignment: 'free', position: 0.05, joinCorner: false },
], 'top');
assert.equal(legacyExplicitOff[0].joinCorner, true);
assert.equal(legacyExplicitOff[1].joinCorner, true);
assert.equal(joinedCornerForModule(geometry(legacyExplicitOff, 1920, 1200, userLikeOpts, 1), 'resources', 1920, 1200, userLikeOpts), 'left');

// 3d. Distant module (> 260px from corner) even in a continuous strip does not inherit corner edge
const longStrip = normalize([
    { id: 'a', kind: 'distroIcon', edge: 'top', position: 0.01, joinCorner: true },
    { id: 'b', kind: 'resources', edge: 'top', position: 0.055 },
    { id: 'c', kind: 'activeWindow', edge: 'top', position: 0.11 },
    { id: 'd', kind: 'clock', edge: 'top', position: 0.17 },
], 'top');
const longOpts = {
    edgeThickness: 16,
    edgeThicknesses: { top: 0 },
    edgeWidthAffectsModules: { top: false },
    edgeJoinModules: { top: true },
    gap: 12,
    extents: { a: 60, b: 80, c: 96, d: 120 },
};
const longRecs = geometry(longStrip, 1920, 1200, longOpts, 1);
assert.equal(joinedCornerForModule(longRecs, 'c', 1920, 1200, longOpts), 'left');
assert.equal(joinedCornerForModule(longRecs, 'd', 1920, 1200, longOpts), '', 'module past 260px stays unjoined');

// 3e. Detached module and autoHide module never inherit corner edge
const detRes = geometry(normalize([
    { id: 'distroIcon', kind: 'distroIcon', edge: 'top', alignment: 'start', position: 0.008, joinCorner: true },
    { id: 'resources', kind: 'resources', edge: 'top', position: 0.06, detached: true },
], 'top'), 1920, 1200, userLikeOpts, 1);
assert.equal(joinedCornerForModule(detRes, 'resources', 1920, 1200, userLikeOpts), '', 'detached module never inherits corner');
assert.equal(cornerForModule(detRes, 'distroIcon', 1920, 1200), 'left', 'detached neighbor never blocks cornerForModule');

const detOuter = geometry(normalize([
    { id: 'floating', kind: 'distroIcon', edge: 'top', position: 0.01, detached: true },
    { id: 'attached', kind: 'resources', edge: 'top', position: 0.03, joinCorner: true },
], 'top'), 1920, 1200, userLikeOpts, 1);
assert.equal(cornerForModule(detOuter, 'attached', 1920, 1200), 'left', 'detached pill near corner must not block outermost attached module');

const ahRes = geometry(normalize([
    { id: 'distroIcon', kind: 'distroIcon', edge: 'top', alignment: 'start', position: 0.008, joinCorner: true },
    { id: 'resources', kind: 'resources', edge: 'top', position: 0.06, autoHide: true },
], 'top'), 1920, 1200, userLikeOpts, 1);
assert.equal(joinedCornerForModule(ahRes, 'resources', 1920, 1200, userLikeOpts), '', 'autoHide module outside editing never inherits corner');

// 4. cornerWrap arm welding inheritance (non-detached vs detached cornerWrap)
const cwAttached = geometry(normalize([
    { id: 'cw', kind: 'distroIcon', edge: 'top', position: 0.05, cornerWrap: true },
    { id: 'resources', kind: 'resources', edge: 'top', position: 0.08 },
], 'top'), 1920, 1200, userLikeOpts, 1);
assert.equal(joinedCornerForModule(cwAttached, 'cw', 1920, 1200, userLikeOpts), 'left');
assert.equal(joinedCornerForModule(cwAttached, 'resources', 1920, 1200, userLikeOpts), 'left');

const cwDetached = geometry(normalize([
    { id: 'cw', kind: 'distroIcon', edge: 'top', position: 0.05, cornerWrap: true, detached: true },
    { id: 'resources', kind: 'resources', edge: 'top', position: 0.08 },
], 'top'), 1920, 1200, userLikeOpts, 1);
assert.equal(joinedCornerForModule(cwDetached, 'cw', 1920, 1200, userLikeOpts), '', 'detached cornerWrap emits empty corner edge');
assert.equal(joinedCornerForModule(cwDetached, 'resources', 1920, 1200, userLikeOpts), '', 'detached cornerWrap never grants corner edge to attached neighbor');
assert.equal(popupCornerForModule(cwDetached, 'resources', 1920, 1200, { ...userLikeOpts, edgeWidthAffectsModules: { top: true } }), '', 'detached cornerWrap blocks continuous-edge corner weld');
assert.equal(popupCornerForModule(cwAttached, 'resources', 1920, 1200, { ...userLikeOpts, edgeWidthAffectsModules: { top: true } }), 'left', 'attached cornerWrap permits continuous-edge corner weld');

// 5. localSurfaces must produce identical merged strips even when input records are unsorted across edges/positions
const multiEdgePlacements = normalize([
    { id: 't1', kind: 'distroIcon', edge: 'top', position: 0.01, joinCorner: true },
    { id: 't2', kind: 'resources', edge: 'top', position: 0.06 },
    { id: 'l1', kind: 'clock', edge: 'left', position: 0.08, joinCorner: true },
    { id: 'l2', kind: 'weather', edge: 'left', position: 0.16 },
    { id: 'b1', kind: 'tray', edge: 'bottom', position: 0.92 },
    { id: 'b2', kind: 'battery', edge: 'bottom', position: 0.99, joinCorner: true },
], 'top');
const allEdgeOpts = {
    edgeThickness: 10,
    edgeThicknesses: { top: 10, right: 10, bottom: 10, left: 10 },
    edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
    edgeJoinModules: { top: true, right: true, bottom: true, left: true },
    gap: 8,
};
const orderedRecs = geometry(multiEdgePlacements, 1920, 1200, allEdgeOpts, 1);
const shuffledRecs = [orderedRecs[5], orderedRecs[1], orderedRecs[3], orderedRecs[0], orderedRecs[4], orderedRecs[2]];
const surfsOrdered = localSurfaces(orderedRecs, 1920, 1200, allEdgeOpts, 1, 36);
const surfsShuffled = localSurfaces(shuffledRecs, 1920, 1200, allEdgeOpts, 1, 36);
assert.deepEqual(
    surfsShuffled.map(s => ({ edge: s.edge, along: Math.round(s.along * 100), span: Math.round(s.span * 100), depth: Math.round(s.depth * 100) })),
    surfsOrdered.map(s => ({ edge: s.edge, along: Math.round(s.along * 100), span: Math.round(s.span * 100), depth: Math.round(s.depth * 100) })),
    'localSurfaces must remain invariant under unsorted renderedRecords input'
);

console.log('NODE_JOINED_STRIP_CORNER_PASS');
"""
)

SHELL_QML_TEMPLATE = r"""
import QtQuick
import QtQuick.Window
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
    Component.onCompleted: Quickshell.watchFiles = false

    property int step: 0
    property bool edgeJoined: true
    property bool resourcesDetached: false
    property var basePlacements: Layout.normalize([
        { id: "distroIcon", kind: "distroIcon", edge: "top", alignment: "start", position: 0.0083, joinCorner: true, locked: true, lockPosition: 0.0083, lockScale: 1 },
        { id: "resources", kind: "resources", edge: "top", alignment: "free", position: 0.0475, joinCorner: false },
        { id: "activeWindow", kind: "activeWindow", edge: "top", alignment: "free", position: 0.095, joinCorner: false },
        { id: "tray", kind: "tray", edge: "top", alignment: "free", position: 0.96, joinCorner: false },
        { id: "battery", kind: "battery", edge: "top", alignment: "end", position: 0.9915, joinCorner: true, locked: true, lockPosition: 0.9915, lockScale: 1 },
        { id: "cwDetached", kind: "clock", edge: "bottom", position: 0.95, cornerWrap: true, detached: true }
    ], "top")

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
        console.error("JOINED_STRIP_RUNTIME_FAIL:", msg)
        Qt.exit(1)
    }

    Window {
        id: win
        visible: true
        width: 1920
        height: 1200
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

            AbyssBar {
                id: runtimeBar
                anchors.fill: parent
                outputName: "OFFSCREEN-1"
                edge: "top"
                editing: false
                liquidController: controller
                draftOptions: ({
                    gap: 9.65,
                    size: 1.0,
                    edgeThickness: 10,
                    cornerRadius: 20,
                    edgeThicknesses: { top: 10, right: 10, bottom: 10, left: 10 },
                    edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
                    edgeJoinModules: { top: root.edgeJoined, right: false, bottom: false, left: false },
                    edgeSizes: { top: 1.3, right: 1, bottom: 1, left: 1 }
                })
                draftPlacements: root.basePlacements.map(p => p.id === "resources" ? Object.assign({}, p, { detached: root.resourcesDetached }) : p)
            }

            AbyssBar {
                id: editBar
                anchors.fill: parent
                outputName: "OFFSCREEN-1"
                edge: "top"
                editing: GlobalStates.abyssEditing
                liquidController: controller
                draftPlacements: editor.visible ? editor.draft : null
                draftOptions: editor.visible ? editor.draftOptions : null
            }

            AbyssEdgeEditor {
                id: editor
                anchors.fill: parent
                outputName: "OFFSCREEN-1"
                moduleLayer: editBar
                controller: controller
                visible: GlobalStates.abyssEditing
            }
        }
    }

    Timer {
        id: driver
        interval: 120
        repeat: true
        running: Config.ready
        onTriggered: {
            const res = runtimeBar.itemForId("resources")
            const distro = runtimeBar.itemForId("distroIcon")
            const tray = runtimeBar.itemForId("tray")
            const bat = runtimeBar.itemForId("battery")
            const cwDet = runtimeBar.itemForId("cwDetached")

            if (root.step === 0) {
                if (!res || !distro || !tray || !bat || !cwDet)
                    return
                if (res.width <= 0 || tray.width <= 0)
                    return
                if (distro.popupJoinedEdge !== "left")
                    root.fail("distroIcon popupJoinedEdge expected left, got " + distro.popupJoinedEdge)
                if (res.popupJoinedEdge !== "left")
                    root.fail("resources popupJoinedEdge expected left when joined beside distroIcon, got " + res.popupJoinedEdge)
                if (tray.popupJoinedEdge !== "right")
                    root.fail("tray popupJoinedEdge expected right when joined beside battery, got " + tray.popupJoinedEdge)
                if (bat.popupJoinedEdge !== "right")
                    root.fail("battery popupJoinedEdge expected right, got " + bat.popupJoinedEdge)
                if (cwDet.popupJoinedEdge !== "")
                    root.fail("detached cornerWrap popupJoinedEdge expected empty, got " + cwDet.popupJoinedEdge)

                Config.setNestedValue("abyss.modules.outputLayouts", [{
                    outputName: "OFFSCREEN-1",
                    gap: 9.65,
                    size: 1.0,
                    edgeThicknesses: { top: 10, right: 10, bottom: 10, left: 10 },
                    edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
                    edgeJoinModules: { top: true, right: false, bottom: false, left: false },
                    edgeSizes: { top: 1.3, right: 1, bottom: 1, left: 1 },
                    placements: root.basePlacements
                }])
                GlobalStates.abyssEditing = true
                root.step = 1
                return
            }

            if (root.step === 1) {
                if (!editor.visible || !editBar.itemForId("resources"))
                    return
                editor.selectedId = "resources"
                root.step = 2
                return
            }

            if (root.step === 2) {
                if (editor.nearbyCorner !== "")
                    root.fail("editor.nearbyCorner expected empty for inner resources, got " + editor.nearbyCorner)
                if (editor.joinedStripCorner !== "left")
                    root.fail("editor.joinedStripCorner expected left, got " + editor.joinedStripCorner)
                if (root.findByObjectName(editor, "abyssModuleJoinCorner") !== null)
                    root.fail("abyssModuleJoinCorner button must stay removed")
                GlobalStates.abyssEditing = false

                root.edgeJoined = false
                root.step = 3
                return
            }

            if (root.step === 3) {
                if (res.popupJoinedEdge !== "")
                    root.fail("resources popupJoinedEdge should clear when edgeJoinModules.top=false, got " + res.popupJoinedEdge)
                if (tray.popupJoinedEdge !== "")
                    root.fail("tray popupJoinedEdge should clear when edgeJoinModules.top=false, got " + tray.popupJoinedEdge)
                if (distro.popupJoinedEdge !== "left")
                    root.fail("distroIcon popupJoinedEdge should remain left when edgeJoinModules.top=false")

                root.edgeJoined = true
                root.resourcesDetached = true
                root.step = 4
                return
            }

            if (root.step === 4) {
                if (!res.detached)
                    root.fail("resources failed to enter detached state")
                if (res.popupJoinedEdge !== "")
                    root.fail("detached resources must have empty popupJoinedEdge, got " + res.popupJoinedEdge)

                root.resourcesDetached = false
                root.step = 5
                return
            }

            if (root.step === 5) {
                if (res.detached)
                    root.fail("reattached resources stayed detached")
                if (res.popupJoinedEdge !== "left")
                    root.fail("reattached resources failed to recover popupJoinedEdge=left, got " + res.popupJoinedEdge)
                stop()
                console.info("JOINED_STRIP_RUNTIME_PASS")
                Qt.quit()
            }
        }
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


def run_node_tests() -> None:
    subprocess.run(["node"], input=NODE_TEST_SCRIPT, text=True, cwd=ROOT, check=True)


def run_qml_runtime_tests() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs binary unavailable for joined-strip corner runtime test")
        return
    with tempfile.TemporaryDirectory(prefix="alis-joined-strip-") as tmp:
        folder = Path(tmp)
        for entry in ["services", "qmldir", "GlobalStates.qml", "assets", "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        stubs = {
            "modules/bar/StyledPopup.qml": _make_panelwindow_free_stub("modules/bar/StyledPopup.qml"),
            "modules/common/widgets/ContextMenu.qml": _make_panelwindow_free_stub("modules/common/widgets/ContextMenu.qml"),
        }
        _copy_modules_with_stubs(ROOT / "modules", folder / "modules", stubs)
        (folder / "shell.qml").write_text(SHELL_QML_TEMPLATE, encoding="utf-8")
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
            "JOINED_STRIP_RUNTIME_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Cannot assign",
            "Cannot override FINAL",
        ]
        unexpected_loop = any(
            "Binding loop" in line and not ("AbyssBarModule.qml" in line and 'property "width"' in line)
            for line in log.splitlines()
        )
        if res.returncode != 0 or "JOINED_STRIP_RUNTIME_PASS" not in log or unexpected_loop or any(b in log for b in bad):
            print(log)
            raise SystemExit("Offscreen Quickshell joined-strip corner runtime test failed")


def main() -> None:
    run_node_tests()
    run_qml_runtime_tests()
    print("ABYSS_JOINED_STRIP_CORNER_POPUP_PASS")


if __name__ == "__main__":
    main()
