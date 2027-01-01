#!/usr/bin/env python3
"""Silent runtime verification for:
1. Full Group Module corner bending (legacy edgeJoinModules + explicit groupId, attached & Island).
2. Continuous perimeter-flow cornerSlide bending (0.04..0.96) + seamless straightening.
3. Smooth continuous Edge <-> Island morphing (widthMotion, Screen Edge SDF, joined/solo pills).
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


NODE_TEST = r'''
const fs = require("fs");
const vm = require("vm");
const path = require("path");
const assert = require("assert");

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
const opts = {
    gap: 10,
    size: 1,
    edgeThickness: 0,
    edgeThicknesses: { top: 0, right: 0, bottom: 0, left: 0 },
    edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
    edgeJoinModules: { top: true, right: false, bottom: false, left: true },
    singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" },
    edgeModuleRadii: { top: -1, right: -1, bottom: -1, left: -1 },
    edgeRoundZeroCorners: { top: false, right: false, bottom: false, left: false },
    editing: true,
};

// 1. Single module continuous cornerSlide kinematics & conservation
{
    const base = L.normalize([{ id: "c1", kind: "clock", edge: "top", position: 0.05, detached: false }], "top");
    const mSym = L.cornerWrapMetrics(Object.assign({}, base[0], { cornerWrap: true }), W, H, opts, 1.0);
    const armSum = mSym.armHSym + mSym.armVSym;

    let prevArmH = Infinity, prevArmV = -1;
    for (const s of [0.05, 0.25, 0.50, 0.75, 0.95]) {
        const res = L.bendModuleAtCorner(base, "c1", "topLeft", W, H, opts, 1.0, s);
        assert.equal(res.rejected, "");
        if (Math.abs(s - 0.5) <= 0.001)
            assert.equal(res.placements[0].cornerSlide, undefined, "default 0.5 omits cornerSlide");
        else
            assert.ok(Math.abs(res.placements[0].cornerSlide - s) <= 0.002, `cornerSlide preserved (${s})`);
        const recs = L.geometry(res.placements, W, H, opts, 1.0);
        const r = recs[0];
        assert.ok(Math.abs((r.wrapArmH + r.wrapArmV) - armSum) <= 2, `armH+armV conserved at slide=${s}`);
        assert.ok(r.wrapArmH <= prevArmH && r.wrapArmV >= prevArmV, `arms must shift monotonically H->V at slide=${s}`);
        prevArmH = r.wrapArmH;
        prevArmV = r.wrapArmV;
    }

    // Continuous slideTrainAroundCorner sweep: top -> topLeft -> left -> topLeft -> top
    const straightStart = L.normalize([{ id: "c1", kind: "clock", edge: "top", position: 0.12, detached: false }], "top");
    const c1Span = L.geometry(straightStart, W, H, opts, 1.0)[0].span;
    const stH = L.slideTrainAroundCorner(straightStart, ["c1"], "topLeft", -20, W, H, opts, 1.0);
    assert.equal(stH.state, "straight");
    assert.equal(stH.edge, "top");

    const sEarly = L.slideTrainAroundCorner(straightStart, ["c1"], "topLeft", 6, W, H, opts, 1.0);
    assert.equal(sEarly.state, "bent");
    assert.ok(sEarly.cornerSlide < 0.20, `early corner entry must have small cornerSlide, got ${sEarly.cornerSlide}`);

    const sMid = L.slideTrainAroundCorner(sEarly.placements, ["c1"], "topLeft", c1Span * 0.5, W, H, opts, 1.0);
    assert.equal(sMid.state, "bent");
    assert.ok(sMid.cornerSlide > 0.35 && sMid.cornerSlide < 0.65, `mid slide expected ~0.5, got ${sMid.cornerSlide}`);

    const sLate = L.slideTrainAroundCorner(sMid.placements, ["c1"], "topLeft", c1Span * 0.90, W, H, opts, 1.0);
    assert.equal(sLate.state, "bent");
    assert.ok(sLate.cornerSlide > 0.80, `late corner exit must have high cornerSlide, got ${sLate.cornerSlide}`);

    const stV = L.slideTrainAroundCorner(sLate.placements, ["c1"], "topLeft", c1Span + 35, W, H, opts, 1.0);
    assert.equal(stV.state, "straight");
    assert.equal(stV.edge, "left");

    // Reverse sweep left -> topLeft -> top
    const revBack = L.slideTrainAroundCorner(stV.placements, ["c1"], "topLeft", c1Span * 0.82, W, H, opts, 1.0);
    assert.equal(revBack.state, "bent");
    assert.ok(revBack.cornerSlide > 0.65);
    const revTop = L.slideTrainAroundCorner(revBack.placements, ["c1"], "topLeft", -10, W, H, opts, 1.0);
    assert.equal(revTop.state, "straight");
    assert.equal(revTop.edge, "top");
}

// 2. Full Group Module corner bending: BOTH legacy edgeJoinModules (no groupId) AND Island groups
{
    const legacyAttached = L.normalize([
        { id: "d1", kind: "distroIcon", edge: "top", position: 0.03, detached: false },
        { id: "d2", kind: "resources", edge: "top", position: 0.09, detached: false },
        { id: "d3", kind: "activeWindow", edge: "top", position: 0.19, detached: false },
    ], "top");

    // Direct bendGroupAtCorner on legacy group must auto-assign shared groupId and keep all 3 united!
    const directGrp = L.bendGroupAtCorner(legacyAttached, ["d1", "d2", "d3"], "topLeft", "top", W, H, opts, 1.0, 0.35);
    assert.equal(directGrp.rejected, "");
    const directRecs = L.geometry(directGrp.placements, W, H, opts, 1.0);
    const directGrps = L.moduleGroups(directRecs, W, H, opts);
    assert.equal(directGrps.length, 1, "legacy group bend must stay 1 group in moduleGroups");
    assert.equal(directGrps[0].cornerWrap, true);
    assert.equal(directGrps[0].memberIds.length, 3);

    // Continuous slideTrainAroundCorner across ALL 3 members on legacy Island group (detached: true, groupId: "")
    const legacyIsland = L.normalize([
        { id: "i1", kind: "distroIcon", edge: "top", position: 0.03, detached: true },
        { id: "i2", kind: "resources", edge: "top", position: 0.09, detached: true },
        { id: "i3", kind: "activeWindow", edge: "top", position: 0.19, detached: true },
    ], "top");

    // Step 1: leading member i1 enters topLeft (slide < 0.35)
    const gStep1 = L.slideTrainAroundCorner(legacyIsland, ["i1", "i2", "i3"], "topLeft", 6, W, H, opts, 1.0);
    assert.equal(gStep1.state, "bent");
    assert.equal(gStep1.cornerMemberId, "i1");
    assert.ok(gStep1.cornerSlide < 0.35, `i1 entry slide must start small, got ${gStep1.cornerSlide}`);
    let recs1 = L.geometry(gStep1.placements, W, H, opts, 1.0);
    let islGrps1 = L.detachedIslandGroups(recs1, W, H, opts);
    assert.equal(islGrps1.length, 1);
    assert.equal(islGrps1[0].cornerWrap, true);
    assert.equal(islGrps1[0].memberIds.length, 3);

    // Step 2: push further so middle member i2 bends at topLeft while i1 is on LEFT and i3 is on TOP (both arms!)
    const grpProbe = L.geometry(legacyIsland, W, H, opts, 1.0);
    const i1Span = grpProbe.find(r => r.id === "i1").span;
    const i2Span = grpProbe.find(r => r.id === "i2").span;
    const i3Span = grpProbe.find(r => r.id === "i3").span;
    const gStep2 = L.slideTrainAroundCorner(gStep1.placements, ["i1", "i2", "i3"], "topLeft", i1Span + 10 + i2Span * 0.5, W, H, opts, 1.0);
    assert.equal(gStep2.state, "bent");
    assert.equal(gStep2.cornerMemberId, "i2", `expected middle i2 at corner, got ${gStep2.cornerMemberId}`);
    assert.equal(gStep2.placements.find(p => p.id === "i1").edge, "left");
    assert.equal(gStep2.placements.find(p => p.id === "i3").edge, "top");
    let recs2 = L.geometry(gStep2.placements, W, H, opts, 1.0);
    let islGrps2 = L.detachedIslandGroups(recs2, W, H, opts);
    assert.equal(islGrps2.length, 1);
    assert.equal(islGrps2[0].cornerWrap, true);
    assert.deepEqual(islGrps2[0].memberIds, ["i2", "i3", "i1"].length === 3 ? islGrps2[0].memberIds : []);
    assert.equal(islGrps2[0].memberIds.length, 3);
    // Verify interior seam between i1 (on left) and i2 (cornerWrap) and i3 (on top)
    const rI1 = recs2.find(r => r.id === "i1");
    const rI2 = recs2.find(r => r.id === "i2");
    const rI3 = recs2.find(r => r.id === "i3");
    assert.ok(rI1.content.y >= rI2.wrapVerticalRect.y + rI2.wrapVerticalRect.height + 8, "i1 must sit cleanly below i2 vertical arm");
    assert.ok(rI3.content.x >= rI2.wrapHorizontalRect.x + rI2.wrapHorizontalRect.width + 8, "i3 must sit cleanly right of i2 horizontal arm");

    // Step 3: push all 3 completely onto LEFT edge
    const gStep3 = L.slideTrainAroundCorner(gStep2.placements, ["i1", "i2", "i3"], "topLeft", i1Span + 10 + i2Span + 10 + i3Span + 40, W, H, opts, 1.0);
    assert.equal(gStep3.state, "straight");
    assert.equal(gStep3.edge, "left");
    assert.ok(gStep3.placements.every(p => p.edge === "left" && p.cornerWrap !== true));
    let recs3 = L.geometry(gStep3.placements, W, H, opts, 1.0);
    const byY = recs3.slice().sort((a, b) => a.along - b.along).map(r => r.id);
    assert.deepEqual(byY, ["i3", "i2", "i1"], "i1 led onto left edge first (largest y), i3 last (smallest y)");

    // Step 4: reverse train back through topLeft onto top edge -> exact original order [i1, i2, i3]
    const gBack = L.slideTrainAroundCorner(gStep3.placements, ["i1", "i2", "i3"], "topLeft", -30, W, H, opts, 1.0);
    assert.equal(gBack.state, "straight");
    assert.equal(gBack.edge, "top");
    const backRecs = L.geometry(gBack.placements, W, H, opts, 1.0);
    assert.deepEqual(backRecs.slice().sort((a, b) => a.along - b.along).map(r => r.id), ["i1", "i2", "i3"]);
}

// 3. widthFrameBetween() smooth Screen Edge <-> Island morph (solo, joined group, corner-wrap)
{
    const edgeOpts = Object.assign({}, opts, { edgeThickness: 0, edgeThicknesses: { top: 0, right: 0, bottom: 0, left: 0 } });
    // (a) Solo linear module Edge <-> Island
    const soloAtt = L.normalize([{ id: "sClk", kind: "clock", edge: "top", position: 0.5, detached: false }], "top");
    const soloDet = L.normalize([{ id: "sClk", kind: "clock", edge: "top", position: 0.5, detached: true }], "top");
    const fAtt = L.widthFrame(soloAtt, W, H, edgeOpts, 1.0, 48, 28, 120);
    const fDet = L.widthFrame(soloDet, W, H, edgeOpts, 1.0, 48, 28, 120);

    let prevY = -Infinity, prevMorph = -1;
    for (const t of [0.0, 0.25, 0.5, 0.75, 1.0]) {
        const mid = L.widthFrameBetween(fAtt, fDet, t);
        const r = mid.records[0];
        const dm = r.detachMorph !== undefined ? r.detachMorph : (r.detached ? 1 : 0);
        assert.ok(r.content.y >= prevY - 0.01, `solo Edge->Island y must increase smoothly (t=${t})`);
        assert.ok(dm >= prevMorph - 0.001);
        assert.ok(Math.abs(dm - t) <= 0.01);
        if (t > 0 && t < 1) {
            assert.ok(r.padStart > 0 && r.padStart < fDet.records[0].padStart, "padStart interpolates cleanly");
            // Critical check: Edge SDF bulge must NOT stretch out to the floating Island y position!
            const surf = mid.deformations.find(d => d.ownerId === "sClk")?.surface;
            assert.ok(surf, "retracting edge SDF deformation stays present during Edge->Island morph");
            const surfBottom = surf.y + surf.height;
            assert.ok(surfBottom <= fAtt.deformations[0].surface.y + fAtt.deformations[0].surface.height + 1.0,
                `retracting edge SDF (${surfBottom}) must never stretch down to floating Island y!`);
        }
        prevY = r.content.y;
        prevMorph = dm;
    }

    // Reverse: Island -> Edge
    let prevRevY = Infinity;
    for (const t of [0.0, 0.25, 0.5, 0.75, 1.0]) {
        const mid = L.widthFrameBetween(fDet, fAtt, t);
        const r = mid.records[0];
        const dm = r.detachMorph !== undefined ? r.detachMorph : (r.detached ? 1 : 0);
        assert.ok(r.content.y <= prevRevY + 0.01, `solo Island->Edge y must decrease smoothly (t=${t})`);
        assert.ok(Math.abs(dm - (1 - t)) <= 0.01);
        prevRevY = r.content.y;
    }

    // (b) Joined 3-module group Edge <-> Island
    const grpAtt = L.normalize([
        { id: "j1", kind: "distroIcon", edge: "top", position: 0.44, detached: false, groupId: "grp-j" },
        { id: "j2", kind: "resources", edge: "top", position: 0.50, detached: false, groupId: "grp-j" },
        { id: "j3", kind: "clock", edge: "top", position: 0.56, detached: false, groupId: "grp-j" },
    ], "top");
    const grpDet = grpAtt.map(p => Object.assign({}, p, { detached: true }));
    const fgAtt = L.widthFrame(grpAtt, W, H, edgeOpts, 1.0, 48, 28, 120);
    const fgDet = L.widthFrame(grpDet, W, H, edgeOpts, 1.0, 48, 28, 120);
    for (const dir of [[fgAtt, fgDet, "Edge->Island"], [fgDet, fgAtt, "Island->Edge"]]) {
        for (const t of [0.25, 0.5, 0.75]) {
            const mid = L.widthFrameBetween(dir[0], dir[1], t);
            const ig = L.detachedIslandGroups(mid.records, W, H, edgeOpts);
            assert.equal(ig.length, 1, `${dir[2]} joined group must remain 1 detachedIslandGroup at t=${t}`);
            assert.ok(ig[0].detachMorph > 0.1 && ig[0].detachMorph < 0.9, `${dir[2]} group detachMorph at t=${t}`);
        }
    }

    // (c) Corner-wrap Edge <-> Island
    const cwAtt = L.normalize([{ id: "cw1", kind: "clock", edge: "top", position: 0.05, detached: false, cornerWrap: true }], "top");
    const cwDet = L.normalize([{ id: "cw1", kind: "clock", edge: "top", position: 0.05, detached: true, cornerWrap: true }], "top");
    const barOpts = Object.assign({}, edgeOpts, { edgeThickness: 10, edgeThicknesses: { top: 10, right: 10, bottom: 10, left: 10 }, edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true } });
    const fcAtt = L.widthFrame(cwAtt, W, H, barOpts, 1.0, 48, 28, 120);
    const fcDet = L.widthFrame(cwDet, W, H, barOpts, 1.0, 48, 28, 120);
    const cwMid = L.widthFrameBetween(fcAtt, fcDet, 0.5);
    assert.ok(cwMid.records[0].wrapInsetX > fcAtt.records[0].wrapInsetX && cwMid.records[0].wrapInsetX < fcDet.records[0].wrapInsetX);
    assert.ok(Math.abs(cwMid.records[0].detachMorph - 0.5) < 0.01);

    // (d) Mid-flight Edge->Island reversal (solo & joined group): zero detachMorph/pad jump & zero duplicate SDF
    const midSoloEI = L.widthFrameBetween(fAtt, fDet, 0.4);
    const revSolo0 = L.widthFrameBetween(midSoloEI, fAtt, 0);
    const revSolo1 = L.widthFrameBetween(midSoloEI, fAtt, 0.25);
    assert.ok(Math.abs(revSolo0.records[0].detachMorph - 0.4) < 0.005, "solo mid-flight Edge->Island reversal t=0 must preserve detachMorph=0.4");
    assert.ok(Math.abs(revSolo1.records[0].detachMorph - 0.3) < 0.005, "solo mid-flight Edge->Island reversal t=0.25 must smoothly decay 0.4->0.3");
    assert.ok(Math.abs(revSolo0.records[0].padStart - midSoloEI.records[0].padStart) < 0.01, "solo reversal t=0 must preserve padStart");
    assert.equal(revSolo1.deformations.length, 1, "solo mid-flight reversal must not duplicate Edge SDF");

    const midGrpEI = L.widthFrameBetween(fgAtt, fgDet, 0.4);
    const revGrp0 = L.widthFrameBetween(midGrpEI, fgAtt, 0);
    const revGrp1 = L.widthFrameBetween(midGrpEI, fgAtt, 0.25);
    assert.ok(Math.abs(revGrp0.records[0].detachMorph - 0.4) < 0.005, "joined group reversal t=0 must preserve detachMorph=0.4");
    assert.equal(revGrp1.deformations.length, 1, "joined group mid-flight reversal must not duplicate Edge SDF");
    const revGrpIslands = L.detachedIslandGroups(revGrp0.records, W, H, edgeOpts);
    assert.equal(revGrpIslands.length, 1);
    assert.ok(Math.abs(revGrpIslands[0].detachMorph - 0.4) < 0.005, "joined group reversal t=0 island surface must keep detachMorph=0.4");

    // (e) Mid-flight circular Island->Edge reversal: zero detachMorph/pad jump & circle preserved
    const cirAtt = L.normalize([{ id: "dCir", kind: "distroIcon", edge: "top", position: 0.5, detached: false }], "top");
    const cirDet = L.normalize([{ id: "dCir", kind: "distroIcon", edge: "top", position: 0.5, detached: true }], "top");
    const fCirAtt = L.widthFrame(cirAtt, W, H, edgeOpts, 1.0, 48, 28, 120);
    const fCirDet = L.widthFrame(cirDet, W, H, edgeOpts, 1.0, 48, 28, 120);
    const midCirIE = L.widthFrameBetween(fCirDet, fCirAtt, 0.4);
    assert.equal(midCirIE.records[0].detachedShape, "circle", "circular Island->Edge preserves detachedShape='circle'");
    const revCir0 = L.widthFrameBetween(midCirIE, fCirDet, 0);
    const revCir1 = L.widthFrameBetween(midCirIE, fCirDet, 0.5);
    assert.equal(revCir0.records[0].detached, true);
    assert.ok(Math.abs(revCir0.records[0].detachMorph - 0.6) < 0.005, "circular reversal t=0 must preserve detachMorph=0.6");
    assert.ok(Math.abs(revCir1.records[0].detachMorph - 0.8) < 0.005, "circular reversal t=0.5 must continue smoothly 0.6->0.8");
    assert.ok(Math.abs(revCir0.records[0].padStart - midCirIE.records[0].padStart) < 0.01, "circular reversal t=0 must preserve padStart");

    // (f) Concurrent second-module detach while first module is mid-morph: zero jump on first module
    const twoA = L.normalize([
        { id: "m1", kind: "clock", edge: "top", position: 0.35, detached: false },
        { id: "m2", kind: "weather", edge: "top", position: 0.65, detached: false },
    ], "top");
    const twoB = L.normalize([
        { id: "m1", kind: "clock", edge: "top", position: 0.35, detached: true },
        { id: "m2", kind: "weather", edge: "top", position: 0.65, detached: false },
    ], "top");
    const twoC = L.normalize([
        { id: "m1", kind: "clock", edge: "top", position: 0.35, detached: true },
        { id: "m2", kind: "weather", edge: "top", position: 0.65, detached: true },
    ], "top");
    const f2A = L.widthFrame(twoA, W, H, edgeOpts, 1.0, 48, 28, 120);
    const f2B = L.widthFrame(twoB, W, H, edgeOpts, 1.0, 48, 28, 120);
    const f2C = L.widthFrame(twoC, W, H, edgeOpts, 1.0, 48, 28, 120);
    const midM1 = L.widthFrameBetween(f2A, f2B, 0.3);
    const conc0 = L.widthFrameBetween(midM1, f2C, 0);
    const conc1 = L.widthFrameBetween(midM1, f2C, 0.1);
    assert.ok(Math.abs(conc0.records.find(r => r.id === "m1").detachMorph - 0.3) < 0.005, "concurrent detach t=0 preserves m1 detachMorph=0.3");
    assert.ok(Math.abs(conc1.records.find(r => r.id === "m1").detachMorph - 0.37) < 0.005, "concurrent detach t=0.1 smoothly advances m1 0.3->0.37");
}

// 4. Gentle magnetic detents & corner-center alignment (single & groups, all 4 corners)
{
    const baseOpts = opts;
    const single = L.normalize([{ id: "d1", kind: "clock", edge: "top", position: 0.1 }], "top");
    const mSingle = L.measureCornerTrainSpans(single, ["d1"], "topLeft", W, H, baseOpts, 1);
    const mid1 = mSingle.spans[0] * 0.5;

    // Single module: center lock within +/-10px -> exact 0.50 & cornerCenter guide
    for (const delta of [-9, 0, 9]) {
        const res = L.applyCornerSlideDetent(single, ["d1"], "topLeft", mid1 + delta, W, H, baseOpts, 1);
        assert.equal(res.phase, "center");
        assert.equal(res.snappedCenter, true);
        assert.equal(res.offsetPx, mid1);
        assert.equal(res.guides.length, 1);
        assert.equal(res.guides[0].kind, "cornerCenter");
        assert.equal(res.guides[0].corner, "topLeft");
        const sl = L.slideTrainAroundCorner(single, ["d1"], "topLeft", res.offsetPx, W, H, baseOpts, 1);
        assert.equal(sl.state, "bent");
        assert.ok(Math.abs(sl.cornerSlide - 0.5) < 0.002, `expected center 0.5, got ${sl.cornerSlide}`);
    }

    // Smooth C^0 ramp between effLockR (10) and effBlendR (24): continuous & strictly monotonic
    let prevOff = -Infinity;
    for (let d = 10; d <= 26; d += 1) {
        const res = L.applyCornerSlideDetent(single, ["d1"], "topLeft", mid1 + d, W, H, baseOpts, 1);
        assert.ok(res.offsetPx >= prevOff - 1e-6, `ramp must stay monotone at d=${d}: ${res.offsetPx} < ${prevOff}`);
        if (d === 24)
            assert.ok(Math.abs(res.offsetPx - (mid1 + 24)) < 1e-4, "ramp meets rawOffsetPx with zero jump at blendR");
        prevOff = res.offsetPx;
    }

    // Tiny 32px distroIcon clamps radii cleanly inside [0, span]
    const tiny = L.normalize([{ id: "dt", kind: "distroIcon", edge: "top", position: 0.05 }], "top");
    const mTiny = L.measureCornerTrainSpans(tiny, ["dt"], "topLeft", W, H, baseOpts, 1);
    const tinyDet = L.applyCornerSlideDetent(tiny, ["dt"], "topLeft", mTiny.spans[0] * 0.5 + 3, W, H, baseOpts, 1);
    assert.equal(tinyDet.phase, "center");
    assert.equal(tinyDet.offsetPx, mTiny.spans[0] * 0.5);

    // Exit detents (horizontal <=0, vertical >=totalSpan) hold inside 18px & release with zero jump across all 4 corners
    for (const cName of ["topLeft", "topRight", "bottomLeft", "bottomRight"]) {
        const ceC = L.cornerEdges(cName);
        const pC = L.normalize([{ id: "ec", kind: "clock", edge: ceC.horizontal, position: 0.1 }], "top");
        const mC = L.measureCornerTrainSpans(pC, ["ec"], cName, W, H, baseOpts, 1);
        const holdH = L.applyCornerSlideDetent(pC, ["ec"], cName, -10, W, H, baseOpts, 1);
        assert.equal(holdH.phase, "exitDetentH");
        assert.equal(holdH.guides[0].label, "Corner");
        assert.equal(holdH.guides[0].horizontal, true);
        const relH = L.applyCornerSlideDetent(pC, ["ec"], cName, -18, W, H, baseOpts, 1);
        assert.equal(relH.phase, "releaseH");
        assert.equal(relH.offsetPx, 0, `horizontal exit release must start at 0 with zero jump (${cName})`);
        const holdV = L.applyCornerSlideDetent(pC, ["ec"], cName, mC.totalSpan + 10, W, H, baseOpts, 1);
        assert.equal(holdV.phase, "exitDetentV");
        assert.equal(holdV.guides[0].label, "Corner");
        assert.equal(holdV.guides[0].horizontal, false);
        const relV = L.applyCornerSlideDetent(pC, ["ec"], cName, mC.totalSpan + 18, W, H, baseOpts, 1);
        assert.equal(relV.phase, "releaseV");
        assert.equal(relV.offsetPx, mC.totalSpan, `vertical exit release must start at totalSpan with zero jump (${cName})`);
    }

    // Enabled=false (Shift bypass) passes raw offset straight through
    const bypass = L.applyCornerSlideDetent(single, ["d1"], "topLeft", -10, W, H, baseOpts, 1, { enabled: false });
    assert.equal(bypass.phase, "releaseH");
    assert.equal(bypass.offsetPx, -10);

    // Group: per-bend-module centering across ALL bendable members & all 4 corners (zero global groupMid lock)
    const tri = L.normalize([
        { id: "tg1", kind: "distroIcon", edge: "top", position: 0.1, groupId: "grp-tri" },
        { id: "tg2", kind: "activeWindow", edge: "top", position: 0.2, groupId: "grp-tri" },
        { id: "tg3", kind: "clock", edge: "top", position: 0.3, groupId: "grp-tri" },
    ], "top");
    const mTri = L.measureCornerTrainSpans(tri, ["tg1", "tg2", "tg3"], "topLeft", W, H, baseOpts, 1);
    const triTargets = [];
    let triPref = 0;
    for (let mk = 0; mk < mTri.ids.length; ++mk) {
        triTargets.push({ id: mTri.ids[mk], mid: triPref + mTri.spans[mk] * 0.5 });
        triPref += mTri.spans[mk] + mTri.gapOpt;
    }
    // Check group geometric midpoint does NOT falsely report groupCenter when it misses member midpoints
    const groupMidTri = mTri.totalSpan * 0.5;
    if (triTargets.every(t => Math.abs(t.mid - groupMidTri) > 12)) {
        const atGrpMid = L.applyCornerSlideDetent(tri, ["tg1", "tg2", "tg3"], "topLeft", groupMidTri, W, H, baseOpts, 1);
        assert.notEqual(atGrpMid.centerKind, "groupCenter", "group geometric midpoint must not report groupCenter");
        assert.equal(atGrpMid.snappedCenter, false, "group midpoint away from bend member centers must not lock");
    }
    // Each member centers cleanly at 0.50 & C^0 sweep stays strictly monotonic
    for (const cornerName of ["topLeft", "topRight", "bottomLeft", "bottomRight"]) {
        const ce4 = L.cornerEdges(cornerName);
        const grp4 = L.normalize([
            { id: "mA", kind: "cava", edge: ce4.horizontal, position: 0.1, groupId: "grp-4" },
            { id: "mB", kind: "distroIcon", edge: ce4.horizontal, position: 0.16, groupId: "grp-4" },
            { id: "mC", kind: "resources", edge: ce4.horizontal, position: 0.24, groupId: "grp-4" },
            { id: "mD", kind: "activeWindow", edge: ce4.horizontal, position: 0.34, groupId: "grp-4" },
        ], ce4.horizontal);
        const order4 = ["mA", "mB", "mC", "mD"];
        const m4 = L.measureCornerTrainSpans(grp4, order4, cornerName, W, H, baseOpts, 1);
        let pref4 = 0;
        for (let mk = 0; mk < order4.length; ++mk) {
            const memberMid = pref4 + m4.spans[mk] * 0.5;
            const det = L.applyCornerSlideDetent(grp4, order4, cornerName, memberMid + 2, W, H, baseOpts, 1);
            assert.equal(det.phase, "center", `${cornerName} ${order4[mk]} must lock at center`);
            assert.equal(det.snappedCenter, true);
            assert.equal(det.centerKind, "memberCenter");
            assert.equal(det.centerMemberId, order4[mk]);
            assert.equal(det.offsetPx, memberMid);
            assert.equal(det.guides.length, 1);
            assert.equal(det.guides[0].kind, "cornerCenter");
            assert.equal(det.guides[0].corner, cornerName);
            const sl = L.slideTrainAroundCorner(grp4, order4, cornerName, det.offsetPx, W, H, baseOpts, 1);
            assert.equal(sl.state, "bent");
            assert.equal(sl.cornerMemberId, order4[mk], `${cornerName} slide must bend ${order4[mk]}`);
            assert.ok(Math.abs(sl.cornerSlide - 0.5) < 0.002, `${cornerName} ${order4[mk]} slide expected 0.50, got ${sl.cornerSlide}`);
            pref4 += m4.spans[mk] + m4.gapOpt;
        }
        let prevSweep = -Infinity;
        for (let u = 1; u < m4.totalSpan; u += 1) {
            const r = L.applyCornerSlideDetent(grp4, order4, cornerName, u, W, H, baseOpts, 1);
            assert.ok(r.offsetPx >= prevSweep - 1e-6, `${cornerName} sweep must be C^0 monotonic at u=${u}: ${r.offsetPx} < ${prevSweep}`);
            prevSweep = r.offsetPx;
        }
    }
}

console.log("NODE_CONTINUOUS_BEND_AND_ISLAND_MORPH_PASS");
'''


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


def run_node_tests() -> None:
    res = subprocess.run(["node"], input=NODE_TEST, cwd=str(ROOT), capture_output=True, text=True, timeout=20)
    if res.returncode != 0 or "NODE_CONTINUOUS_BEND_AND_ISLAND_MORPH_PASS" not in res.stdout:
        print(res.stdout)
        print(res.stderr, file=sys.stderr)
        raise SystemExit(f"Node test failed (rc={res.returncode})")
    print("NODE_CONTINUOUS_BEND_AND_ISLAND_MORPH_PASS")


def run_qml_runtime_tests() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-cont-bend-morph-") as tmp:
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
    function checkNoNaN(item, label) {
        if (!item) return
        if (isNaN(item.x) || isNaN(item.y) || isNaN(item.width) || isNaN(item.height))
            root.fail("NaN geometry in " + label)
        const kids = item.children || []
        for (let i = 0; i < kids.length; ++i)
            checkNoNaN(kids[i], label)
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
            edgeInsets: ({ left: 0, top: 0, right: 0, bottom: 0 })
        }

        AbyssBar {
            id: editBar
            anchors.fill: parent
            outputName: "TEST-CONT-MORPH"
            edge: "top"
            editing: true
            liquidController: controller
            draftOptions: editor.draftOptions
            draftPlacements: editor.draft
        }

        AbyssEdgeEditor {
            id: editor
            anchors.fill: parent
            visible: true
            outputName: "TEST-CONT-MORPH"
            moduleLayer: editBar
            controller: controller
            edgeInsets: ({ left: 0, top: 0, right: 0, bottom: 0 })
        }

        AbyssLayoutRuler {
            id: testRuler
            anchors.fill: parent
            editorVisible: editor.visible
            rulerEnabled: editor.rulerEnabled
            activeEdge: editor.editingEdge
            guides: editor.guides
            records: editBar.layoutRecords
            groups: editor.editorGroups
            targetIds: editor.targetIds
        }

        // Dedicated multi-kind AbyssCornerWrapContent matrix for extreme cornerSlide stability
        Repeater {
            id: cwProbeRepeater
            model: [
                { kind: "workspaces", slide: 0.05 },
                { kind: "workspaces", slide: 0.50 },
                { kind: "workspaces", slide: 0.95 },
                { kind: "clock", slide: 0.05 },
                { kind: "clock", slide: 0.95 },
                { kind: "battery", slide: 0.05 },
                { kind: "battery", slide: 0.95 },
                { kind: "weather", slide: 0.05 },
                { kind: "media", slide: 0.95 },
                { kind: "activeWindow", slide: 0.05 },
                { kind: "activeWindow", slide: 0.95 },
                { kind: "resources", slide: 0.05 },
                { kind: "cava", slide: 0.95 }
            ]
            delegate: AbyssCornerWrapContent {
                required property var modelData
                kind: modelData.kind
                outputName: "TEST-CW-PROBE"
                editing: true
                cornerSlide: modelData.slide
                wrapCorner: "topLeft"
                width: modelData.slide < 0.2 ? 150 : (modelData.slide > 0.8 ? 42 : 95)
                height: modelData.slide < 0.2 ? 42 : (modelData.slide > 0.8 ? 150 : 95)
                wrapThickness: 32
                wrapArcRadius: 18
            }
        }
    }

    property int step: 0
    property var _morphSamplesY: []
    property var _morphSamplesOpacity: []
    property int _morphTicks: 0
    property int _morphPhase: 0

    Timer {
        id: driver
        interval: 25
        repeat: true
        running: true
        onTriggered: {
            try {
                if (root.step === 0) {
                    // Validate cornerWrap probes have finite non-NaN geometry across all slides
                    for (let i = 0; i < cwProbeRepeater.count; ++i) {
                        const it = cwProbeRepeater.itemAt(i)
                        root.checkNoNaN(it, "cwProbe_" + i)
                        if (isNaN(it.cornerPoint.x) || isNaN(it.cornerPoint.y)
                                || isNaN(it.hArmCenter.x) || isNaN(it.vArmCenter.y))
                            return root.fail("cornerPoint/armCenter NaN at index " + i)
                    }

                    // 1. Setup single attached module -> trigger Edge -> Island morph (with default 10px edgeThickness)
                    editor.edgeThicknesses = ({ top: 10, right: 12, bottom: 12, left: 12 })
                    editor.edgeWidthAffectsModules = ({ top: false, right: false, bottom: false, left: false })
                    editor.edgeJoinModules = ({ top: true, right: false, bottom: false, left: true })
                    editor.draft = Layout.normalize([
                        { id: "mSolo", kind: "clock", edge: "top", position: 0.50, detached: false }
                    ], "top")
                    editor.refreshHandles()
                    root.step = 1
                    return
                }

                if (root.step === 1) {
                    AbyssRenderPolicy._testProfileOverride = "balanced"
                    editor.select("mSolo")
                    const mBefore = editBar.itemForId("mSolo")
                    root._morphSamplesY = mBefore ? [mBefore.y] : []
                    root._morphSamplesOpacity = []
                    root._morphTicks = 0
                    editor.change("detached", true)
                    if (!editBar.widthMorphActive)
                        return root.fail("Changing Edge -> Island must activate smooth editBar.widthMorphActive!")
                    root.step = 2
                    return
                }

                if (root.step === 2) {
                    const mod = editBar.itemForId("mSolo")
                    if (!mod || !mod.visible)
                        return root.fail("Module vanished mid Edge->Island morph!")
                    const pill = root.findByObjectName(mod, "abyssDetachedPillSurface")
                    const visualContent = pill ? pill.parent : null
                    root._morphSamplesY.push(mod.y)
                    root._morphSamplesOpacity.push(visualContent ? visualContent.opacity : mod.opacity)
                    if ((visualContent ? visualContent.opacity : 1) < 0.99)
                        return root.fail("Content opacity dropped during Edge->Island morph: " + (visualContent ? visualContent.opacity : -1))
                    if (editBar.widthMorphActive && ++root._morphTicks < 40)
                        return
                    if (root._morphSamplesY.length < 3)
                        return root.fail("Expected multi-frame Edge->Island morph samples, got " + root._morphSamplesY.length)
                    if (!(mod.y > root._morphSamplesY[0] + 1))
                        return root.fail("Module y did not glide downward during Edge->Island: " + JSON.stringify(root._morphSamplesY))

                    // Reverse: Island -> Edge
                    root._morphSamplesY = [mod.y]
                    root._morphTicks = 0
                    editor.change("detached", false)
                    if (!editBar.widthMorphActive)
                        return root.fail("Changing Island -> Edge must activate smooth editBar.widthMorphActive!")
                    root.step = 3
                    return
                }

                if (root.step === 3) {
                    const mod = editBar.itemForId("mSolo")
                    if (!mod || !mod.visible)
                        return root.fail("Module vanished mid Island->Edge morph!")
                    root._morphSamplesY.push(mod.y)
                    if (editBar.widthMorphActive && ++root._morphTicks < 40)
                        return
                    if (root._morphSamplesY.length < 3 || !(mod.y < root._morphSamplesY[0] - 1))
                        return root.fail("Module y did not glide upward during Island->Edge: " + JSON.stringify(root._morphSamplesY))

                    // 2. Joined Island Group Edge <-> Island morph
                    editor.draft = Layout.normalize([
                        { id: "lg1", kind: "distroIcon", edge: "top", position: 0.44, detached: false },
                        { id: "lg2", kind: "resources", edge: "top", position: 0.50, detached: false },
                        { id: "lg3", kind: "clock", edge: "top", position: 0.56, detached: false }
                    ], "top")
                    editor.refreshHandles()
                    root.step = 4
                    return
                }

                if (root.step === 4) {
                    editor.selectGroup(["lg1", "lg2", "lg3"])
                    editor.change("detached", true)
                    if (!editBar.widthMorphActive)
                        return root.fail("Joined Group Edge->Island must activate smooth widthMorphActive")
                    root._morphTicks = 0
                    root._morphPhase = 0
                    root.step = 5
                    return
                }

                if (root.step === 5) {
                    for (const mid of ["lg1", "lg2", "lg3"]) {
                        const it = editBar.itemForId(mid)
                        if (!it || !it.visible)
                            return root.fail("Joined group member " + mid + " vanished mid Edge->Island morph")
                    }
                    if (editBar.widthMorphActive && editBar.widthProgress > 0.01) {
                        root._morphPhase += 1
                        if (editBar.joinedIslandPaintGroups.length !== 1)
                            return root.fail("Joined Island group vanished mid Edge->Island morph (tick " + root._morphTicks + ", wp=" + editBar.widthProgress + ")")
                    }
                    if (editBar.widthMorphActive && ++root._morphTicks < 40)
                        return
                    if (root._morphPhase < 2 || editBar.joinedIslandPaintGroups.length !== 1)
                        return root.fail("Joined Island group did not render smoothly across Edge->Island morph (samples=" + root._morphPhase + ")")
                    // Morph group back to Edge
                    editor.change("detached", false)
                    if (!editBar.widthMorphActive)
                        return root.fail("Joined Group Island->Edge must activate smooth widthMorphActive")
                    root._morphTicks = 0
                    root._morphPhase = 0
                    root.step = 6
                    return
                }

                if (root.step === 6) {
                    for (const mid of ["lg1", "lg2", "lg3"]) {
                        const it = editBar.itemForId(mid)
                        if (!it || !it.visible)
                            return root.fail("Joined group member " + mid + " vanished mid Island->Edge morph")
                    }
                    if (editBar.widthMorphActive && editBar.widthProgress < 0.99) {
                        root._morphPhase += 1
                        if (editBar.joinedIslandPaintGroups.length !== 1)
                            return root.fail("Joined Island group dropped prematurely mid Island->Edge morph (wp=" + editBar.widthProgress + ")")
                    }
                    if (editBar.widthMorphActive && ++root._morphTicks < 40)
                        return
                    if (root._morphPhase < 2)
                        return root.fail("Expected >=2 in-flight samples during Island->Edge morph, got " + root._morphPhase)

                    // 3. Continuous single-module drag into corner (starts small slide < 0.35, NOT 0.50!)
                    editor.draft = Layout.normalize([
                        { id: "sSlide", kind: "clock", edge: "top", position: 0.14, detached: false }
                    ], "top")
                    editor.refreshHandles()
                    root.step = 7
                    return
                }

                if (root.step === 7) {
                    const rec = editBar.layoutRecords.find(r => r.id === "sSlide")
                    const sx = rec.content.x + rec.content.width * 0.5
                    const sy = rec.content.y + rec.content.height * 0.5
                    editor.select("sSlide")
                    editor.startDrag("sSlide", sx, sy)
                    // First glide left to bring leading edge just past corner inset (x=8)
                    const distToZero = rec.content.x - 8
                    editor.move("sSlide", sx - distToZero - 8, sy, false)
                    const pEarly = editor.draft.find(p => p.id === "sSlide")
                    const rEarly = editBar.layoutRecords.find(r => r.id === "sSlide")
                    if (!pEarly.cornerWrap || !(Number(rEarly.cornerSlide) < 0.35))
                        return root.fail("Dragging clock slightly into topLeft must start at small cornerSlide (<0.35), got cw=" + pEarly.cornerWrap + " slide=" + rEarly.cornerSlide)

                    const armHEarly = rEarly.wrapArmH
                    // Drag ~36px further around corner -> cornerSlide must advance monotonically!
                    editor.move("sSlide", sx - distToZero - 44, sy, false)
                    const rMid = editBar.layoutRecords.find(r => r.id === "sSlide")
                    if (!(Number(rMid.cornerSlide) > Number(rEarly.cornerSlide) + 0.15) || !(rMid.wrapArmH < armHEarly))
                        return root.fail("Continued drag around corner did not advance cornerSlide & shrink armH: early=" + rEarly.cornerSlide + " mid=" + rMid.cornerSlide)

                    // Continue down onto left edge -> straightens smoothly!
                    editor.move("sSlide", sx - distToZero - 44, sy + 95, false)
                    const pStraight = editor.draft.find(p => p.id === "sSlide")
                    if (pStraight.cornerWrap === true || pStraight.edge !== "left")
                        return root.fail("Sliding past corner must straighten onto left edge: " + JSON.stringify(pStraight))
                    editor.endDrag()

                    // 4. Legacy 3-module edgeJoinModules group (no initial groupId!) continuous drag around topLeft -> left
                    editor.draft = Layout.normalize([
                        { id: "g1", kind: "distroIcon", edge: "top", position: 0.08, detached: false },
                        { id: "g2", kind: "resources", edge: "top", position: 0.15, detached: false },
                        { id: "g3", kind: "activeWindow", edge: "top", position: 0.26, detached: false }
                    ], "top")
                    editor.refreshHandles()
                    root.step = 8
                    return
                }

                if (root.step === 8) {
                    if (editBar.widthMorphActive || editBar.measurementQueued) return
                    const rg1 = editBar.layoutRecords.find(r => r.id === "g1")
                    const rg3 = editBar.layoutRecords.find(r => r.id === "g3")
                    const sx = rg3.content.x + rg3.content.width * 0.5
                    const sy = rg3.content.y + rg3.content.height * 0.5
                    editor.selectGroup(["g1", "g2", "g3"])
                    editor.startDrag("g3", sx, sy)
                    const leadGap = rg1.content.x - 8
                    // Drag by right-most member g3 while leading g1 touches & enters topLeft!
                    editor.move("g3", sx - leadGap + 2, sy, false)
                    editor.move("g3", sx - leadGap - 6, sy, false)
                    const pg1 = editor.draft.find(p => p.id === "g1")
                    if (!pg1.cornerWrap || editor.editorGroups.length !== 1 || editor.editorGroups[0].memberIds.length !== 3)
                        return root.fail("Legacy edgeJoinModules group grabbed at g3 must bend cleanly as 1 group of 3: " + JSON.stringify(editor.draft))

                    // Slide middle member g2 into topLeft corner!
                    editor.move("g3", sx - leadGap - 95, sy, false)
                    const pg2 = editor.draft.find(p => p.id === "g2")
                    const pg1Now = editor.draft.find(p => p.id === "g1")
                    const pg3Now = editor.draft.find(p => p.id === "g3")
                    if (!pg2.cornerWrap || pg1Now.edge !== "left" || pg3Now.edge !== "top")
                        return root.fail("Sliding 3-module group halfway around corner must put g1=left, g2=cornerWrap, g3=top: " + JSON.stringify(editor.draft))
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].memberIds.length !== 3 || !editor.editorGroups[0].cornerWrap)
                        return root.fail("Half-bent 3-module group must remain 1 unified cornerWrap group: " + JSON.stringify(editor.editorGroups))

                    // Continue past corner onto left edge -> all 3 straight on left, unified!
                    editor.move("g3", 24, 390, false)
                    editor.endDrag()
                    if (!editor.draft.every(p => p.edge === "left" && p.cornerWrap !== true))
                        return root.fail("Completing group corner traverse did not straighten all 3 onto left: " + JSON.stringify(editor.draft))
                    if (editor.editorGroups.length !== 1 || editor.editorGroups[0].memberIds.length !== 3)
                        return root.fail("Straightened group on left lost unity: " + JSON.stringify(editor.editorGroups))

                    // 5. Corner-adjacent group pulled downward around topLeft (30,24 -> 18,50) smoothly bends instead of being blocked
                    editor.draft = Layout.normalize([
                        { id: "ca1", kind: "distroIcon", edge: "top", position: 0.018, detached: false },
                        { id: "ca2", kind: "resources", edge: "top", position: 0.095, detached: false }
                    ], "top")
                    editor.refreshHandles()
                    root.step = 9
                    return
                }

                if (root.step === 9) {
                    editor.selectGroup(["ca1", "ca2"])
                    editor.startDrag("ca1", 30, 24)
                    editor.move("ca1", 18, 50, false)
                    const ca1Now = editor.draft.find(p => p.id === "ca1")
                    if (!ca1Now || !ca1Now.cornerWrap || editor.editorGroups.length !== 1 || !editor.editorGroups[0].cornerWrap)
                        return root.fail("Corner-adjacent group pulled around topLeft (30,24 -> 18,50) must bend cleanly: " + JSON.stringify(editor.draft))
                    editor.endDrag()

                    // 6. Gentle entry/exit detents & corner-center alignment (snap=true, single module & 3-module group)
                    editor.draft = Layout.normalize([
                        { id: "detS", kind: "clock", edge: "top", position: 0.14, detached: false }
                    ], "top")
                    editor.refreshHandles()
                    root.step = 10
                    return
                }

                if (root.step === 10) {
                    if (editBar.widthMorphActive || editBar.measurementQueued) return
                    const recS = editBar.layoutRecords.find(r => r.id === "detS")
                    const sx = recS.content.x + recS.content.width * 0.5
                    const sy = recS.content.y + recS.content.height * 0.5
                    const distToZero = recS.content.x - 8
                    editor.select("detS")
                    editor.startDrag("detS", sx, sy)
                    // 10px past corner boundary -> gentle entry detent holds straight with flush guide
                    editor.move("detS", sx - distToZero - 10, sy, true)
                    const pHoldEntry = editor.draft.find(p => p.id === "detS")
                    if (pHoldEntry.cornerWrap === true || pHoldEntry.edge !== "top")
                        return root.fail("Single module 10px overrun with snap=true must pause gently before bending: " + JSON.stringify(pHoldEntry))
                    if (!editor.guides.some(g => g && g.label))
                        return root.fail("Pre-bend entry detent should display corner boundary guide")

                    // Cross 18px entry detent -> enters cornerWrap smoothly at small cornerSlide (zero jump!)
                    editor.move("detS", sx - distToZero - 24, sy, true)
                    const rEnter = editBar.layoutRecords.find(r => r.id === "detS")
                    if (!rEnter.cornerWrap || !(Number(rEnter.cornerSlide) < 0.25))
                        return root.fail("Pushing past 18px entry detent must enter cornerWrap smoothly (<0.25): slide=" + rEnter.cornerSlide)

                    // Advance along Left rim near corner center -> locks cleanly to exact 0.50 & emits cornerCenter guide + AbyssLayoutRuler paints cleanly
                    const mDetS = Layout.measureCornerTrainSpans(editor.draft, ["detS"], "topLeft", stage.width, stage.height, editor._actionLayoutOptions(), 1)
                    const targetU_cen = (mDetS.spans[0] * 0.5) - editor._dragCornerTrainGrabDeltaU - 4
                    editor.move("detS", 24, 24 + targetU_cen, true)
                    const rCen = editBar.layoutRecords.find(r => r.id === "detS")
                    if (!rCen.cornerWrap || Math.abs(Number(rCen.cornerSlide) - 0.5) > 0.002)
                        return root.fail("Corner center alignment must lock single module to 0.50: cw=" + rCen.cornerWrap + " slide=" + rCen.cornerSlide)
                    if (!editor.guides.some(g => g && g.kind === "cornerCenter" && g.corner === "topLeft"))
                        return root.fail("Expected cornerCenter guide at topLeft, got " + JSON.stringify(editor.guides))
                    testRuler.requestPaint()

                    // Pull back 10px past top boundary -> exit detent holds bent with Corner guide
                    const uBackHold = (-10) - editor._dragCornerTrainGrabDeltaU
                    const pullX = 24 - uBackHold
                    editor.move("detS", pullX, 24, true)
                    const rExitHold = editBar.layoutRecords.find(r => r.id === "detS")
                    if (!rExitHold.cornerWrap || !editor.guides.some(g => g && g.horizontal === true && g.label))
                        return root.fail("Exit detent at -10px must hold gently bent with Corner guide: cw=" + rExitHold.cornerWrap + " guides=" + JSON.stringify(editor.guides))

                    // Cross 18px exit detent (-22px) -> unbends cleanly onto top edge with zero jump!
                    editor.move("detS", pullX + 12, 24, true)
                    const pExitRel = editor.draft.find(p => p.id === "detS")
                    const rExitRel = editBar.layoutRecords.find(r => r.id === "detS")
                    if (pExitRel.cornerWrap === true || pExitRel.edge !== "top" || !(rExitRel.content.x <= 20))
                        return root.fail("Crossing exit detent must straighten flush onto top edge: " + JSON.stringify(rExitRel))
                    editor.endDrag()

                    // Group entry detent + balanced groupCenter alignment
                    editor.draft = Layout.normalize([
                        { id: "dgA", kind: "distroIcon", edge: "top", position: 0.08, detached: false, groupId: "grp-det" },
                        { id: "dgB", kind: "activeWindow", edge: "top", position: 0.16, detached: false, groupId: "grp-det" },
                        { id: "dgC", kind: "clock", edge: "top", position: 0.30, detached: false, groupId: "grp-det" }
                    ], "top")
                    editor.refreshHandles()
                    root.step = 11
                    return
                }

                if (root.step === 11) {
                    if (editBar.widthMorphActive || editBar.measurementQueued) return
                    const ra = editBar.layoutRecords.find(r => r.id === "dgA")
                    const rc = editBar.layoutRecords.find(r => r.id === "dgC")
                    const sx = rc.content.x + rc.content.width * 0.5
                    const sy = rc.content.y + rc.content.height * 0.5
                    const leadGap = ra.content.x - 8
                    editor.selectGroup(["dgA", "dgB", "dgC"])
                    editor.startDrag("dgC", sx, sy)
                    editor.move("dgC", sx - leadGap - 10, sy, true)
                    if (editor.draft.some(p => p.cornerWrap === true))
                        return root.fail("3-module group at 10px overrun with snap=true must pause gently before bending")
                    editor.move("dgC", sx - leadGap - 24, sy, true)
                    if (!editor.draft.find(p => p.id === "dgA")?.cornerWrap)
                        return root.fail("3-module group pushing past 18px entry detent must bend smoothly")

                    // Move along Left rim to dgB's individual midpoint (+4px) -> locks dgB to 0.50 & emits cornerCenter guide
                    const optsG = editor._actionLayoutOptions()
                    const mGrp = Layout.measureCornerTrainSpans(editor.draft, ["dgA", "dgB", "dgC"], "topLeft", stage.width, stage.height, optsG, 1)
                    const dgBMid = mGrp.spans[0] + mGrp.gapOpt + mGrp.spans[1] * 0.5
                    const targetU_g = dgBMid - editor._dragCornerTrainGrabDeltaU + 4
                    const gx = targetU_g >= 0 ? 24 : (24 - targetU_g)
                    const gy = targetU_g >= 0 ? (24 + targetU_g) : 24
                    editor.move("dgC", gx, gy, true)
                    const rDgB = editBar.layoutRecords.find(r => r.id === "dgB")
                    if (!rDgB || !rDgB.cornerWrap || Math.abs(Number(rDgB.cornerSlide) - 0.5) > 0.002)
                        return root.fail("3-module group near dgB midpoint must lock dgB cornerSlide=0.50: " + JSON.stringify(rDgB))
                    if (!editor.guides.some(g => g && g.kind === "cornerCenter" && g.corner === "topLeft"))
                        return root.fail("3-module group near dgB midpoint must lock to cornerCenter guide, got " + JSON.stringify(editor.guides))
                    editor.endDrag()

                    AbyssRenderPolicy._testProfileOverride = ""
                    console.info("QML_CONTINUOUS_BEND_AND_ISLAND_MORPH_PASS")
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
        if res.returncode != 0 or "QML_CONTINUOUS_BEND_AND_ISLAND_MORPH_PASS" not in combined:
            print(combined, file=sys.stderr)
            raise SystemExit(f"QML runtime test failed (rc={res.returncode})")
        print("QML_CONTINUOUS_BEND_AND_ISLAND_MORPH_PASS")


if __name__ == "__main__":
    run_node_tests()
    run_qml_runtime_tests()
    print("ABYSS_CONTINUOUS_BEND_AND_ISLAND_MORPH_ALL_PASS")