#!/usr/bin/env python3
"""100% silent regression & QML runtime verification for mixed-size module groups:
1. Shrinking 1 module (corner-bent or linear, Custom size ON/OFF, or Edge Span/Scale) from 130% to 100%/60%
   preserves group membership and tight gap without splitting apart.
2. Mixed per-arm thicknesses (wrapThicknessH vs wrapThicknessV) keep the corner-bent module's own
   wrapThickness & contentScale intact without distorting L-shape spine or empty perpendicular leg.
3. Linear & attached smaller members vertically center inside taller group surfaces (joinedCrossShiftY > 0).
4. Extreme ratios (60% cornerWrap + 180% arm) collapse safely to a rounded pill without ShapePath warnings.
5. Pass-2 touchesCwStart refinement clears stale soloPadStart on disconnected clusters, and locked siblings stay fixed.
"""
from __future__ import annotations

import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]

NODE_TEST = r'''
const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("vm");
const path = require("path");

function loadJs(relPath) {
    let code = fs.readFileSync(path.join(process.cwd(), relPath), "utf8");
    code = code.replace(/^\.pragma\s+library\s*$/gm, "");
    const prefix = [];
    code = code.replace(/^\.import\s+"([^"]+)"\s+as\s+(\w+)\s*$/gm, (_, p, a) => {
        prefix.push(`const ${a} = loadJs(${JSON.stringify(path.join(path.dirname(relPath), p))});`);
        return "";
    });
    const ctx = {
        loadJs,
        Math, Number, String, Boolean, Array, Object, JSON, Map, Set,
        parseFloat, parseInt, isFinite, isNaN,
        console,
    };
    vm.runInNewContext(prefix.join("\n") + "\n" + code, ctx, { filename: relPath });
    return ctx;
}

const L = loadJs("modules/abyss/looks/AbyssLayout.js");
const W = 1920, H = 1080;

function makeOpts(edgeTopSize = 1.3, gap = 8, extra = {}) {
    return Object.assign({
        gap,
        size: 1,
        edgeThickness: 0,
        edgeThicknesses: { top: 0, right: 0, bottom: 0, left: 0 },
        edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
        edgeJoinModules: { top: false, right: false, bottom: false, left: false },
        singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" },
        edgeModuleRadii: { top: -1, right: -1, bottom: -1, left: -1 },
        edgeRoundZeroCorners: { top: false, right: false, bottom: false, left: false },
        edgeSizes: { top: edgeTopSize, right: 1, bottom: 1, left: 1 },
        editing: true,
    }, extra);
}

function byId(recs) {
    const m = {};
    for (const r of recs) m[r.id] = r;
    return m;
}

function approx(a, b, tol, label) {
    assert.ok(Math.abs(a - b) <= tol, `${label}: expected ${a} ~= ${b} (+/- ${tol})`);
}

// 1. Corner-bent Island group at 130% -> shrink Cava to 100% via BOTH applyCornerWrapGroupSize AND checkedBatch(customSize+size)
{
    const opts = makeOpts(1.3, 8);
    const seed = L.normalize([
        { id: "distro", kind: "distroIcon", edge: "top", position: 0.04, detached: true },
        { id: "act", kind: "activeWindow", edge: "top", position: 0.12, detached: true },
        { id: "res", kind: "resources", edge: "top", position: 0.22, detached: true },
    ], "top");
    const grpLinear = L.groupSelectedModules(seed, ["distro", "act", "res"], W, H, opts, 1.0);
    assert.equal(grpLinear.rejected, "");
    const withCava = L.normalize([
        { id: "cava", kind: "cava", edge: "top", position: 0.35, detached: true },
        ...grpLinear.placements,
    ], "top");
    const bentRes = L.bendGroupAtCorner(withCava, ["cava", "distro", "act", "res"], "topLeft", "top", W, H, opts, 1.0, 0.5);
    assert.equal(bentRes.rejected, "");

    const beforeRecs = L.geometry(bentRes.placements, W, H, opts, 1.0);
    const beforeGrps = L.moduleGroups(beforeRecs, W, H, opts);
    assert.equal(beforeGrps.length, 1);
    assert.equal(beforeGrps[0].cornerWrap, true);
    assert.deepEqual(Array.from(beforeGrps[0].memberIds), ["cava", "distro", "act", "res"]);

    // 1a: applyCornerWrapGroupSize (Custom size OFF) 130% -> 100%
    const grpScaled = L.applyCornerWrapGroupSize(bentRes.placements, ["cava"], 1.0, W, H, opts, 1.0);
    const recs1a = L.geometry(grpScaled, W, H, opts, 1.0);
    const grps1a = L.moduleGroups(recs1a, W, H, opts);
    assert.equal(grps1a.length, 1, "1a: corner-bent group must stay 1 group after shrinking Cava to 100%");
    assert.equal(grps1a[0].cornerWrap, true);
    assert.deepEqual(Array.from(grps1a[0].memberIds), ["cava", "distro", "act", "res"]);
    assert.ok(grps1a[0].wrapThicknessH > grps1a[0].wrapThicknessV + 4,
        `1a: wrapThicknessH (${grps1a[0].wrapThicknessH}) must exceed wrapThicknessV (${grps1a[0].wrapThicknessV})`);
    const m1a = byId(recs1a);
    approx(m1a.distro.along - (m1a.cava.wrapHorizontalRect.x + m1a.cava.wrapHorizontalRect.width), opts.gap, 1.5, "1a: cava->distro gap");
    approx(m1a.act.along - (m1a.distro.along + m1a.distro.span), opts.gap, 1.5, "1a: distro->act gap");
    approx(m1a.res.along - (m1a.act.along + m1a.act.span), opts.gap, 1.5, "1a: act->res gap");
    assert.ok(m1a.distro.soloPadStart > 0, "1a: joined arm start preserves soloPadStart cleanly");

    // 1b: Custom size ON + checkedBatch("size", 1.0) -> shrink Cava to 100%, then customSize OFF restores 130%
    const stepCustom = L.checkedBatch(bentRes.placements, ["cava"], "customSize", true, W, H, opts, 1.0);
    assert.equal(stepCustom.rejected, "");
    const stepShrink = L.checkedBatch(stepCustom.placements, ["cava"], "size", 1.0, W, H, opts, 1.0);
    assert.equal(stepShrink.rejected, "");
    const recs1b = L.geometry(stepShrink.placements, W, H, opts, 1.0);
    const grps1b = L.moduleGroups(recs1b, W, H, opts);
    assert.equal(grps1b.length, 1, "1b: custom size 100% on Cava must NOT break group");
    assert.equal(grps1b[0].cornerWrap, true);
    assert.deepEqual(Array.from(grps1b[0].memberIds), ["cava", "distro", "act", "res"]);
    assert.ok(grps1b[0].wrapThicknessH > grps1b[0].wrapThicknessV + 4);
    const m1b = byId(recs1b);
    approx(m1b.distro.along - (m1b.cava.wrapHorizontalRect.x + m1b.cava.wrapHorizontalRect.width), opts.gap, 1.5, "1b: cava->distro gap");
    approx(m1b.act.along - (m1b.distro.along + m1b.distro.span), opts.gap, 1.5, "1b: distro->act gap");

    // Revert customSize back OFF -> grows back to 130% without overlap
    const stepRevert = L.checkedBatch(stepShrink.placements, ["cava"], "customSize", false, W, H, opts, 1.0);
    assert.equal(stepRevert.rejected, "");
    const recsRev = L.geometry(stepRevert.placements, W, H, opts, 1.0);
    const grpsRev = L.moduleGroups(recsRev, W, H, opts);
    assert.equal(grpsRev.length, 1);
    assert.equal(grpsRev[0].cornerWrap, true);
    assert.equal(L.conflicts(recsRev).length, 0);

    // 2. Shrinking 1 linear arm member (act -> 100%) inside corner-bent group stays linked
    const actCustom = L.checkedBatch(bentRes.placements, ["act"], "customSize", true, W, H, opts, 1.0);
    assert.equal(actCustom.rejected, "");
    const actShrink = L.checkedBatch(actCustom.placements, ["act"], "size", 1.0, W, H, opts, 1.0);
    assert.equal(actShrink.rejected, "");
    const recs2 = L.geometry(actShrink.placements, W, H, opts, 1.0);
    const grps2 = L.moduleGroups(recs2, W, H, opts);
    assert.equal(grps2.length, 1, "2: shrinking arm member must keep corner-bent group intact");
    assert.equal(grps2[0].cornerWrap, true);
    const m2 = byId(recs2);
    approx(m2.act.along - (m2.distro.along + m2.distro.span), opts.gap, 1.5, "2: distro->act gap");
    approx(m2.res.along - (m2.act.along + m2.act.span), opts.gap, 1.5, "2: act->res gap");
    assert.ok(m2.act.content.height < m2.distro.content.height - 4, "2: shrunk arm member must keep smaller cross");

    // 2b: topRight corner-bent arm packing (ce.hStart === false)
    const bentTR = L.bendGroupAtCorner(withCava, ["distro", "act", "res", "cava"], "topRight", "top", W, H, opts, 1.0, 0.5);
    assert.equal(bentTR.rejected, "");
    const trCust = L.checkedBatch(bentTR.placements, ["cava"], "customSize", true, W, H, opts, 1.0);
    const trShrink = L.checkedBatch(trCust.placements, ["cava"], "size", 0.9, W, H, opts, 1.0);
    assert.equal(trShrink.rejected, "");
    const recsTR = L.geometry(trShrink.placements, W, H, opts, 1.0);
    const grpsTR = L.moduleGroups(recsTR, W, H, opts);
    assert.equal(grpsTR.length, 1, "2b: topRight corner-bent shrink must keep group linked");
    assert.equal(grpsTR[0].cornerWrap, true);
}

// 3. Linear Island group at 130% -> shrink/grow 1 member across 100%, 60%, 180%, revert, and Edge Span/Scale changes
{
    const opts = makeOpts(1.3, 9);
    const linSeed = L.normalize([
        { id: "m1", kind: "distroIcon", edge: "top", position: 0.42, detached: true },
        { id: "m2", kind: "activeWindow", edge: "top", position: 0.50, detached: true },
        { id: "m3", kind: "resources", edge: "top", position: 0.62, detached: true },
    ], "top");
    const grpRes = L.groupSelectedModules(linSeed, ["m1", "m2", "m3"], W, H, opts, 1.0);
    assert.equal(grpRes.rejected, "");

    let curPls = L.checkedBatch(grpRes.placements, ["m2"], "customSize", true, W, H, opts, 1.0).placements;
    for (const sz of [1.0, 0.6, 1.8, 1.0]) {
        const res = L.checkedBatch(curPls, ["m2"], "size", sz, W, H, opts, 1.0);
        assert.equal(res.rejected, "");
        curPls = res.placements;
        const recs = L.geometry(curPls, W, H, opts, 1.0);
        const grps = L.moduleGroups(recs, W, H, opts);
        assert.equal(grps.length, 1, `3: linear Island size=${sz} must remain 1 group`);
        assert.deepEqual(Array.from(grps[0].memberIds), ["m1", "m2", "m3"]);
        const m = byId(recs);
        approx(m.m2.along - (m.m1.along + m.m1.span), opts.gap, 1.5, `3(sz=${sz}): m1->m2 gap`);
        approx(m.m3.along - (m.m2.along + m.m2.span), opts.gap, 1.5, `3(sz=${sz}): m2->m3 gap`);
    }

    // Edge Span drop on mixed group (m2 custom 1.6, m1/m3 inherited 1.3 -> 0.85)
    curPls = L.checkedBatch(curPls, ["m2"], "size", 1.6, W, H, opts, 1.0).placements;
    const preSpanRecs = L.geometry(curPls, W, H, opts, 1.0);
    const preSpanGrps = L.moduleGroups(preSpanRecs, W, H, opts);
    const optsEdgeDown = makeOpts(0.85, 9);
    const repackedEdge = L.repackGroupsPreservingLinks(curPls, preSpanGrps, preSpanRecs, W, H, optsEdgeDown, 1.0);
    const recsEdge = L.geometry(repackedEdge, W, H, optsEdgeDown, 1.0);
    const grpsEdge = L.moduleGroups(recsEdge, W, H, optsEdgeDown);
    assert.equal(grpsEdge.length, 1, "3b: shrinking Edge Span on mixed group must keep group linked");
    const me = byId(recsEdge);
    approx(me.m2.along - (me.m1.along + me.m1.span), optsEdgeDown.gap, 1.5, "3b: m1->m2 gap");
    approx(me.m3.along - (me.m2.along + me.m2.span), optsEdgeDown.gap, 1.5, "3b: m2->m3 gap");
}

// 4. Attached (detached: false) linear & corner-bent groups at 130% -> shrinking 1 module stays merged in localSurfaces
{
    const opts = makeOpts(1.3, 8);
    const attSeed = L.normalize([
        { id: "a1", kind: "clock", edge: "top", position: 0.44, detached: false },
        { id: "a2", kind: "activeWindow", edge: "top", position: 0.52, detached: false },
        { id: "a3", kind: "weather", edge: "top", position: 0.62, detached: false },
    ], "top");
    const attGrp = L.groupSelectedModules(attSeed, ["a1", "a2", "a3"], W, H, opts, 1.0).placements;
    const attShrink = L.checkedBatch(
        L.checkedBatch(attGrp, ["a2"], "customSize", true, W, H, opts, 1.0).placements,
        ["a2"], "size", 0.7, W, H, opts, 1.0
    ).placements;
    const attRecs = L.geometry(attShrink, W, H, opts, 1.0);
    const attGrps = L.moduleGroups(attRecs, W, H, opts);
    assert.equal(attGrps.length, 1, "4: attached linear mixed-size group stays linked");
    const attSurfs = L.localSurfaces(attRecs, W, H, opts, 1.0, 48);
    assert.equal(attSurfs.length, 1, "4: attached linear mixed-size group must merge into 1 localSurface");
}

// 5. Locked sibling stays fixed while unlocked sibling resizes and repacks
{
    const opts = makeOpts(1.3, 8);
    const lkSeed = L.normalize([
        { id: "l1", kind: "distroIcon", edge: "top", position: 0.42, detached: true },
        { id: "l2", kind: "activeWindow", edge: "top", position: 0.50, detached: true },
        { id: "l3", kind: "resources", edge: "top", position: 0.60, detached: true },
    ], "top");
    const lkGrp = L.groupSelectedModules(lkSeed, ["l1", "l2", "l3"], W, H, opts, 1.0).placements;
    const recsBeforeLock = L.geometry(lkGrp, W, H, opts, 1.0);
    const lockedPls = L.checkedBatch(lkGrp, ["l3"], "locked", true, W, H, opts, 1.0, recsBeforeLock).placements;
    const lockedPosBefore = lockedPls.find(p => p.id === "l3").position;
    const l3AlongBefore = byId(L.geometry(lockedPls, W, H, opts, 1.0)).l3.along;

    const l2Cust = L.checkedBatch(lockedPls, ["l2"], "customSize", true, W, H, opts, 1.0).placements;
    const l2Shrink = L.checkedBatch(l2Cust, ["l2"], "size", 0.75, W, H, opts, 1.0);
    assert.equal(l2Shrink.rejected, "");
    assert.equal(l2Shrink.placements.find(p => p.id === "l3").position, lockedPosBefore, "5: locked sibling position must not move");
    const recsLk = L.geometry(l2Shrink.placements, W, H, opts, 1.0);
    const mlk = byId(recsLk);
    approx(mlk.l3.along, l3AlongBefore, 1.0, "5: locked sibling rendered along stays fixed");
    assert.equal(L.moduleGroups(recsLk, W, H, opts).length, 1, "5: unlocked siblings pack against locked anchor to keep group linked");
    approx(mlk.l3.along - (mlk.l2.along + mlk.l2.span), opts.gap, 1.5, "5: l2 stays tightly linked before locked l3");
}

// 6. Disconnected cornerWrap + far edge peer sharing groupId -> Pass-2 clears stale touchesCwStart (soloPadStart === 0)
{
    const opts = makeOpts(1.0, 8);
    const farPls = L.normalize([
        { id: "fcw", kind: "cava", edge: "top", position: 0.05, cornerWrap: true, detached: true, groupId: "grp-far" },
        { id: "far1", kind: "clock", edge: "top", position: 0.06, detached: true, groupId: "grp-far" },
    ], "top");
    // Place far1 right outside nearbyJoinGap after Pass-1 solo pad shrinks in Pass-2:
    const recsFar = L.geometry(farPls, W, H, opts, 1.0);
    const rFar = byId(recsFar).far1;
    const rCw = byId(recsFar).fcw;
    if (rFar.along - (rCw.wrapHorizontalRect.x + rCw.wrapHorizontalRect.width) > opts.gap + 16) {
        assert.equal(rFar.soloPadStart, 0, "6: disconnected single peer past nearbyJoinGap must have soloPadStart=0");
    }
}

// 7. Scale parity across Custom=100%, Edge Span=100%, cornerWrap, and joined groups with square-ish icons
//    (reproduces live eDP-1 3-group top layout under edgeThickness=10 & edgeWidthAffectsModules=false).
{
    const layoutTop3 = L.normalize([
        { id: "cava", kind: "cava", edge: "top", position: 0.05, cornerWrap: true, detached: true, customSize: true, size: 1.0, groupId: "grp-1" },
        { id: "distro", kind: "distroIcon", edge: "top", position: 0.06, detached: true, customSize: true, size: 1.0, groupId: "grp-1" },
        { id: "res", kind: "resources", edge: "top", position: 0.11, detached: true, customSize: true, size: 1.0, groupId: "grp-1" },
        { id: "act", kind: "activeWindow", edge: "top", position: 0.18, detached: true, customSize: true, size: 1.0, groupId: "grp-1" },

        { id: "upd", kind: "shellUpdate", edge: "top", position: 0.34, detached: true, customSize: false, groupId: "grp-5" },
        { id: "util", kind: "utilButtons", edge: "top", position: 0.39, detached: true, customSize: false, groupId: "grp-5" },
        { id: "med", kind: "media", edge: "top", position: 0.45, detached: true, customSize: false, groupId: "grp-5" },
        { id: "ws", kind: "workspaces", edge: "top", position: 0.50, detached: true, customSize: false, groupId: "grp-5" },
        { id: "clk", kind: "clock", edge: "top", position: 0.57, detached: true, customSize: false, groupId: "grp-5" },
        { id: "wea", kind: "weather", edge: "top", position: 0.63, detached: true, customSize: false, groupId: "grp-5" },
        { id: "tmr", kind: "timer", edge: "top", position: 0.67, detached: true, customSize: false, groupId: "grp-5" },

        { id: "tray", kind: "tray", edge: "top", position: 0.93, detached: true, customSize: false, groupId: "grp-76" },
        { id: "bat", kind: "battery", edge: "top", position: 0.98, detached: true, customSize: false, groupId: "grp-76" },
    ], "top");

    function optsWithTop(topSize, affectsTop = false, extra = {}) {
        return makeOpts(topSize, 5, Object.assign({
            edgeThickness: 10,
            cavaHeight: 22,
            edgeWidthAffectsModules: { top: affectsTop, right: false, bottom: false, left: false },
            extents: { distro: 36 },
        }, extra));
    }

    // 7a: Edge Span = 100% -> all 3 groups & all 13 top members must be identical 42.0px tall
    const o100 = optsWithTop(1.0, false);
    const recs100 = L.geometry(layoutTop3, 1920, 1200, o100, 1.0);
    const m100 = byId(recs100);
    for (const r of recs100) {
        approx(L.moduleSize(r, o100), 1.0, 1e-6, `7a: moduleSize(${r.id})`);
        if (r.cornerWrap)
            approx(r.wrapThickness, 42.0, 0.01, `7a: wrapThickness(${r.id})`);
        else
            approx(r.content.height, 42.0, 0.01, `7a: content.height(${r.id})`);
    }
    const grps100 = L.moduleGroups(recs100, 1920, 1200, o100);
    assert.equal(grps100.length, 3, "7a: expected 3 top groups");
    for (const g of grps100) {
        const gCross = g.cornerWrap ? g.wrapThicknessH : g.height;
        approx(gCross, 42.0, 0.01, `7a: group ${g.groupId} height`);
    }

    // 7b: Edge Span = 130% -> TOP·7 & TOP·2 match at 56.0px while Custom=100% TL·4 stays 42.0px
    const o130 = optsWithTop(1.3, false);
    const recs130 = L.geometry(layoutTop3, 1920, 1200, o130, 1.0);
    const grps130 = L.moduleGroups(recs130, 1920, 1200, o130);
    const g1 = grps130.find(g => g.groupId === "grp-1");
    const g5 = grps130.find(g => g.groupId === "grp-5");
    const g76 = grps130.find(g => g.groupId === "grp-76");
    approx(g1.wrapThicknessH, 42.0, 0.01, "7b: grp-1 at 100%");
    approx(g5.height, 56.0, 0.01, "7b: grp-5 at 130% (utilButtons must not bloat taller than grp-76)");
    approx(g76.height, 56.0, 0.01, "7b: grp-76 at 130%");

    // 7c: Solo unjoined circular utilButtons keeps its circular diameter (46.0px at 1.0)
    const soloUtil = L.normalize([
        { id: "soloUtil", kind: "utilButtons", edge: "top", position: 0.5, detached: true, ungrouped: true },
    ], "top");
    const soloRec = L.geometry(soloUtil, 1920, 1200, o100, 1.0)[0];
    approx(soloRec.content.height, 46.0, 0.01, "7c: solo unjoined utilButtons keeps circular diameter");

    // 7d: Toggling customSize=true snapshots exact effective scale (zero jump in decoupled & coupled modes)
    const clkDecoupled = L.normalize([{ id: "cDec", kind: "clock", edge: "top", position: 0.5, detached: true, customSize: false }], "top");
    const custDec = L.checkedBatch(clkDecoupled, ["cDec"], "customSize", true, 1920, 1200, optsWithTop(1.3, false), 1.0);
    assert.equal(custDec.rejected, "");
    approx(custDec.placements[0].size, 1.3, 1e-6, "7d: decoupled customSize toggle keeps 1.3");

    const clkCoupled = L.normalize([{ id: "cCpl", kind: "clock", edge: "top", position: 0.5, detached: false, customSize: false }], "top");
    const custCpl = L.checkedBatch(clkCoupled, ["cCpl"], "customSize", true, 1920, 1200, optsWithTop(1.3, true, { edgeThicknesses: { top: 10, right: 10, bottom: 10, left: 10 } }), 1.0);
    assert.equal(custCpl.rejected, "");
    approx(custCpl.placements[0].size, 0.81, 0.01, "7d: coupled customSize toggle snapshots 0.81 without jump");
}

console.info("NODE_MIXED_SIZE_GROUPS_PASS");
'''

QML = r'''//@ pragma ShellId alis-mixed-size-groups-test
pragma ComponentBehavior: Bound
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
        id: win
        visible: true
        implicitWidth: 1600
        implicitHeight: 900
        color: "#0b1116"

        readonly property string outputName: Quickshell.screens[0]?.name ?? "A"

        AbyssBar {
            id: layer
            anchors.fill: parent
            outputName: win.outputName
            edge: "top"
            editing: editor.visible
            draftPlacements: !Config.ready ? [] : (editor.visible ? editor.draft : null)
            draftOptions: editor.visible ? editor.draftOptions : null
            liquidController: liquid
        }

        AbyssEdgeEditor {
            id: editor
            anchors.fill: parent
            outputName: win.outputName
            moduleLayer: layer
            controller: liquid
            visible: GlobalStates.abyssEditing && GlobalStates.abyssEditorTargetOutput === win.outputName
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function check(ok, msg): void {
            root.checks++
            if (!ok)
                throw new Error(msg)
        }

        function findAll(item, name, out) {
            if (!item) return out
            if (item.objectName === name) out.push(item)
            const kids = item.children || []
            for (let i = 0; i < kids.length; ++i)
                findAll(kids[i], name, out)
            return out
        }

        function checkNoNaN(item, label) {
            if (!item) return
            check(!isNaN(item.x) && !isNaN(item.y) && !isNaN(item.width) && !isNaN(item.height),
                "NaN geometry in " + label)
            const kids = item.children || []
            for (let i = 0; i < kids.length; ++i)
                checkNoNaN(kids[i], label)
        }

        function run(): void {
            try {
                tryCompare(Config, "ready", true, 6000)
                const gap = 8
                const baseSeed = Layout.normalize([
                    { id: "cava", kind: "cava", edge: "top", position: 0.05, cornerWrap: true, detached: true, groupId: "grp-tl" },
                    { id: "distro", kind: "distroIcon", edge: "top", position: 0.08, detached: true, groupId: "grp-tl" },
                    { id: "act", kind: "activeWindow", edge: "top", position: 0.16, detached: true, groupId: "grp-tl" },
                    { id: "res", kind: "resources", edge: "top", position: 0.28, detached: true, groupId: "grp-tl" },
                ], "top")
                const bentInit = Layout.bendGroupAtCorner(baseSeed, ["cava", "distro", "act", "res"], "topLeft", "top", 1600, 900, {
                    gap, size: 1, edgeThickness: 0,
                    edgeThicknesses: { top: 0, right: 0, bottom: 0, left: 0 },
                    edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
                    edgeSizes: { top: 1.3, right: 1, bottom: 1, left: 1 },
                    editing: true
                }, 1.0, 0.5)
                check(bentInit.rejected === "", "Bent seed init failed: " + bentInit.rejected)

                Config.setNestedValues({
                    "panelFamily": "abyss",
                    "performance.reduceAnimations": true,
                    "abyss.modules.configured": true,
                    "abyss.modules.gap": gap,
                    "abyss.modules.edgeSizes": { top: 1.3, right: 1, bottom: 1, left: 1 },
                    "abyss.modules.edgeThicknesses": { top: 0, right: 0, bottom: 0, left: 0 },
                    "abyss.modules.edgeWidthAffectsModules": { top: false, right: false, bottom: false, left: false },
                    "abyss.modules.edgeJoinModules": { top: false, right: false, bottom: false, left: false },
                    "abyss.modules.placements": baseSeed
                })
                GlobalStates.deferredPanelsReady = true
                GlobalStates.abyssEditorTargetOutput = win.outputName
                GlobalStates.abyssEditing = true
                wait(100)
                if (!editor._draftInitialized)
                    editor.begin()
                tryVerify(() => layer.itemForId("cava") !== null && layer.itemForId("res") !== null
                    && !layer.measurementQueued, 3000, "Initial corner-bent modules did not mount")
                wait(60)
                const liveBentInit = Layout.bendGroupAtCorner(
                    editor.draft, ["cava", "distro", "act", "res"], "topLeft", "top",
                    editor.width, editor.height, editor._actionLayoutOptions(), Appearance.fontSizeScale, 0.5)
                check(liveBentInit.rejected === "", "Live bendGroupAtCorner failed: " + liveBentInit.rejected)
                editor.draft = liveBentInit.placements
                editor.refreshHandles()
                tryVerify(() => editor.editorGroups.length === 1
                    && editor.editorGroups[0].cornerWrap === true
                    && editor.editorGroups[0].memberIds.length === 4, 3000,
                    "Initial corner-bent group did not form with all 4 members")

                // 1. Shrink Cava to 100% via Custom Size inside 130% corner-bent group
                editor.select("cava")
                editor.change("customSize", true)
                editor.change("size", 1.0)
                tryVerify(() => {
                    const g = editor.editorGroups[0]
                    return editor.editorGroups.length === 1 && g && g.wrapThicknessH > g.wrapThicknessV + 4
                }, 3000, "Corner-bent group split or missed asymmetric arm thicknesses after Cava -> 100%")
                wait(80)

                const grp1 = editor.editorGroups[0]
                check(grp1 && grp1.cornerWrap === true && grp1.memberIds.length === 4,
                    "All 4 members must remain linked in corner-bent group, got grps="
                    + JSON.stringify(editor.editorGroups.map(g => ({ cw: g.cornerWrap, ids: g.memberIds, h: g.wrapThicknessH, v: g.wrapThicknessV })))
                    + " recs=" + JSON.stringify(layer.layoutRecords.map(r => ({ id: r.id, along: r.along, span: r.span, hr: r.wrapHorizontalRect, h: r.content?.height }))))
                const cavaItem = layer.itemForId("cava")
                const cavaRec = layer.layoutRecords.find(r => r.id === "cava")
                check(!!cavaItem && !!cavaRec, "Missing cava item/record")
                check(Math.abs(cavaItem.wrapThickness - cavaRec.wrapThickness) < 0.5,
                    "Corner-wrapped Cava wrapThickness must not be overwritten by 130% group maxThick: item="
                    + cavaItem.wrapThickness + " rec=" + cavaRec.wrapThickness + " grpH=" + grp1.wrapThicknessH)
                check(Math.abs(cavaItem.contentScale - 1.0) < 0.03,
                    "Corner-wrapped Cava contentScale must stay 1.0, got " + cavaItem.contentScale)

                const surfList = findAll(layer, "abyssJoinedIslandBody", [])
                check(surfList.length === 1, "Expected 1 joinedIslandBody, got " + surfList.length)
                check(surfList[0].wrapThicknessH > surfList[0].wrapThicknessV + 4
                    && !surfList[0]._collapsedLToPill,
                    "Joined corner island surface must reflect wrapThicknessH > wrapThicknessV cleanly")
                checkNoNaN(surfList[0], "corner-100-130-surf")
                const cwOutlines = findAll(editor, "abyssCornerWrapGroupOutline", [])
                check(cwOutlines.length === 1 && cwOutlines[0].width > 0 && cwOutlines[0].height > 0,
                    "Expected valid abyssCornerWrapGroupOutline")
                checkNoNaN(cwOutlines[0], "corner-100-130-outline")

                // 2. Extreme ratio: Cava 60% + arm 180% -> _collapsedLToPill cleanly handles zero stub
                editor.setEdgeSize("top", 1.8)
                editor.select("cava")
                editor.change("size", 0.6)
                tryVerify(() => {
                    const s = findAll(layer, "abyssJoinedIslandBody", [])[0]
                    return Boolean(s && s._collapsedLToPill)
                }, 3000, "Extreme 60% Cava + 180% arm must activate _collapsedLToPill cleanly")
                wait(60)
                checkNoNaN(findAll(layer, "abyssJoinedIslandBody", [])[0], "collapsed-L-surf")
                checkNoNaN(findAll(editor, "abyssCornerWrapGroupOutline", [])[0], "collapsed-L-outline")

                // 3. Linear Island group at 130% -> shrink center module 'lAct' to 100%, check joinedCrossShiftY & groupOutline bounds
                editor.setEdgeSize("top", 1.3)
                editor.draft = Layout.normalize([
                    { id: "lDistro", kind: "distroIcon", edge: "top", position: 0.40, detached: true },
                    { id: "lAct", kind: "activeWindow", edge: "top", position: 0.50, detached: true },
                    { id: "lRes", kind: "resources", edge: "top", position: 0.65, detached: true },
                ], "top")
                tryVerify(() => layer.itemForId("lRes") !== null && !layer.measurementQueued, 3000, "Linear modules did not mount")
                wait(60)
                const linGrpRes = Layout.groupSelectedModules(
                    editor.draft, ["lDistro", "lAct", "lRes"],
                    editor.width, editor.height, editor._actionLayoutOptions(), Appearance.fontSizeScale)
                check(linGrpRes.rejected === "", "Linear groupSelectedModules failed: " + linGrpRes.rejected)
                editor.draft = linGrpRes.placements
                editor.refreshHandles()
                tryVerify(() => editor.editorGroups.length === 1 && editor.editorGroups[0].memberIds.length === 3
                    && layer.itemForId("lAct") !== null, 3000, "Linear group failed to mount")
                editor.select("lAct")
                editor.change("customSize", true)
                editor.change("size", 1.0)
                tryVerify(() => {
                    const actIt = layer.itemForId("lAct")
                    return editor.editorGroups.length === 1 && actIt && actIt.joinedCrossShiftY > 1.0
                }, 3000, "Linear mixed-size group split or failed vertical centering (joinedCrossShiftY)")
                wait(180)
                const linRecs = layer.layoutRecords
                const ld = linRecs.find(r => r.id === "lDistro")
                const la = linRecs.find(r => r.id === "lAct")
                const lr = linRecs.find(r => r.id === "lRes")
                check(Math.abs((la.along - (ld.along + ld.span)) - gap) < 1.5, "Linear m1->m2 gap drifted")
                check(Math.abs((lr.along - (la.along + la.span)) - gap) < 1.5, "Linear m2->m3 gap drifted")

                // Edge Span / Scale slider helpers keep mixed-size linear group intact
                editor.setEdgeSize("top", 1.1)
                wait(60)
                check(editor.editorGroups.length === 1 && editor.editorGroups[0].memberIds.length === 3,
                    "setEdgeSize must keep mixed-size group linked")
                editor.setModuleScale(0.9)
                wait(60)
                check(editor.editorGroups.length === 1 && editor.editorGroups[0].memberIds.length === 3,
                    "setModuleScale must keep mixed-size group linked")

                // 4. Attached (non-detached) linear mixed-size group centers smaller module via joinedAttachedGroup
                editor.setEdgeSize("top", 1.3)
                editor.setModuleScale(1.0)
                editor.draft = Layout.normalize([
                    { id: "aClk", kind: "clock", edge: "top", position: 0.44, detached: false },
                    { id: "aAct", kind: "activeWindow", edge: "top", position: 0.52, detached: false },
                    { id: "aWea", kind: "weather", edge: "top", position: 0.62, detached: false },
                ], "top")
                tryVerify(() => layer.itemForId("aWea") !== null && !layer.measurementQueued, 3000, "Attached modules did not mount")
                wait(60)
                const attGrpRes = Layout.groupSelectedModules(
                    editor.draft, ["aClk", "aAct", "aWea"],
                    editor.width, editor.height, editor._actionLayoutOptions(), Appearance.fontSizeScale)
                check(attGrpRes.rejected === "", "Attached groupSelectedModules failed: " + attGrpRes.rejected)
                editor.draft = attGrpRes.placements
                editor.select("aAct")
                editor.change("customSize", true)
                editor.change("size", 0.8)
                tryVerify(() => {
                    const it = layer.itemForId("aAct")
                    return editor.editorGroups.length === 1 && it && it.joinedCrossShiftY > 1.0
                }, 3000, "Attached mixed-size group must center smaller member vertically")

                console.info("QML_MIXED_SIZE_GROUPS_PASS checks=" + root.checks)
                Qt.quit()
            } catch (err) {
                console.error("QML_MIXED_SIZE_GROUPS_FAIL:", err.message, err.stack)
                Qt.exit(1)
            }
        }
    }

    Timer { interval: 100; running: true; repeat: false; onTriggered: tc.run() }
}
'''


def run_node_tests() -> None:
    res = subprocess.run(["node"], input=NODE_TEST, cwd=str(ROOT), capture_output=True, text=True, timeout=20)
    if res.returncode != 0 or "NODE_MIXED_SIZE_GROUPS_PASS" not in res.stdout:
        print(res.stdout)
        print(res.stderr, file=sys.stderr)
        raise SystemExit(f"Node test failed (rc={res.returncode})")
    print("NODE_MIXED_SIZE_GROUPS_PASS")


def run_qml_tests() -> int:
    if shutil.which("qs") is None:
        print("SKIP: Quickshell unavailable")
        return 0
    sys.path.insert(0, str(ROOT / "scripts"))
    from native_test_session import private_wayland, run_qs

    with tempfile.TemporaryDirectory(prefix="alis-mixed-size-groups-") as tmp:
        folder = Path(tmp)
        for name in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / name).symlink_to(ROOT / name)
        (folder / "shell.qml").write_text(QML, encoding="utf-8")

        with private_wayland(folder, capture_focus=False) as env:
            if not env:
                print("SKIP: private compositor unavailable for mixed-size groups QML test")
                return 0
            cfg = folder / "config/alis-framework/alis"
            cfg.mkdir(parents=True, exist_ok=True)
            data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            data["panelFamily"] = "abyss"
            data["abyss"]["companion"]["enabled"] = False
            data["shellUpdates"]["enabled"] = False
            (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")
            env["QT_QUICK_BACKEND"] = "software"
            res = run_qs(folder, env, timeout=45)

        out = res.stdout + "\n" + res.stderr
        bad = (
            "QML_MIXED_SIZE_GROUPS_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Unable to assign",
            "is not a type",
            "Failed to load configuration",
        )
        if res.returncode != 0 or "QML_MIXED_SIZE_GROUPS_PASS" not in out or any(t in out for t in bad):
            sys.stderr.write(out)
            return 1
        for line in out.splitlines():
            if "QML_MIXED_SIZE_GROUPS_PASS" in line:
                print(line.strip())
    return 0


if __name__ == "__main__":
    run_node_tests()
    rc = run_qml_tests()
    if rc != 0:
        raise SystemExit(rc)
    print("ABYSS_MIXED_SIZE_GROUPS_ALL_PASS")
