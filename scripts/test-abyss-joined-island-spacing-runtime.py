#!/usr/bin/env python3
"""Silent regression suite for Direction-2 joined Island module spacing, custom gaps, and QML geometry."""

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

function loadJs(relPath) {
    let code = fs.readFileSync(path.join(process.cwd(), relPath), "utf8");
    code = code.replace(/^\.pragma\s+library\s*$/gm, "");
    const importRe = /^\.import\s+"([^"]+)"\s+as\s+(\w+)\s*$/gm;
    const prefix = [];
    code = code.replace(importRe, (_, p, alias) => {
        const resolved = path.join(path.dirname(relPath), p);
        prefix.push(`const ${alias} = loadJs(${JSON.stringify(resolved)});`);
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

const Layout = loadJs("modules/abyss/looks/AbyssLayout.js");

function assert(cond, msg) {
    if (!cond) {
        console.error("ASSERTION FAILED: " + msg);
        process.exit(1);
    }
}

function approx(a, b, tol, msg) {
    if (!(Math.abs(a - b) <= tol)) {
        console.error(`ASSERTION FAILED: ${msg} (got ${a}, expected ${b} ± ${tol})`);
        process.exit(1);
    }
}

function recMap(recs) {
    const out = {};
    for (const r of recs) out[r.id] = r;
    return out;
}

function horizontalGap(a, b) {
    return b.content.x - (a.content.x + a.content.width);
}

function verticalGap(a, b) {
    return b.content.y - (a.content.y + a.content.height);
}

// ---------------------------------------------------------------------------
// (a) Live eDP-1-style 3-cluster top edge separation & zero interior double-padding
// ---------------------------------------------------------------------------
{
    const W = 1920, H = 1200;
    const gap = 9.65;
    const opts = {
        gap,
        size: 1,
        edgeThickness: 10,
        edgeThicknesses: { top: 10, right: 12, bottom: 12, left: 12 },
        edgeSizes: { top: 1.3, right: 1, bottom: 1, left: 1 },
        edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true },
        edgeJoinModules: { top: true, right: false, bottom: false, left: false },
        singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" },
        edgeModuleRadii: { top: -1, right: -1, bottom: -1, left: -1 },
        edgeRoundZeroCorners: { top: false, right: false, bottom: false, left: false },
    };
    const pls = Layout.normalize([
        { id: "c0_distro", kind: "distroIcon", edge: "top", position: 0.025, alignment: "free", detached: true, autoHide: false },
        { id: "c0_res", kind: "resources", edge: "top", position: 0.065, alignment: "free", detached: true, autoHide: false },
        { id: "c0_act", kind: "activeWindow", edge: "top", position: 0.145, alignment: "free", detached: true, autoHide: false },

        { id: "c1_util", kind: "utilButtons", edge: "top", position: 0.41, alignment: "free", detached: true, autoHide: true },
        { id: "c1_med", kind: "media", edge: "top", position: 0.45, alignment: "free", detached: true, autoHide: true },
        { id: "c1_ws", kind: "workspaces", edge: "top", position: 0.50, alignment: "free", detached: true, autoHide: false },
        { id: "c1_clk", kind: "clock", edge: "top", position: 0.54, alignment: "free", detached: true, autoHide: true },
        { id: "c1_wea", kind: "weather", edge: "top", position: 0.58, alignment: "free", detached: true, autoHide: true },

        { id: "c2_tray", kind: "tray", edge: "top", position: 0.945, alignment: "free", detached: true, autoHide: false },
        { id: "c2_bat", kind: "battery", edge: "top", position: 0.975, alignment: "free", detached: true, autoHide: false },
    ], "top");

    const recs = Layout.geometry(pls, W, H, opts, 1.0);
    const byId = recMap(recs);
    const restingGroups = Layout.moduleGroups(recs, W, H, opts).filter(g => g.detached);
    const staticGroups = Layout.moduleGroups(recs, W, H, Object.assign({}, opts, { ignoreReveal: true })).filter(g => g.detached);
    const revealMap = {};
    for (const r of recs) revealMap[r.id] = 1;
    const groups = Layout.detachedIslandGroups(recs, W, H, Object.assign({}, opts, { revealProgressById: revealMap }));
    assert(restingGroups.length === 2, `expected 2 resting visible island clusters on eDP-1 top, got ${restingGroups.length}: ${JSON.stringify(restingGroups.map(g => g.memberIds))}`);
    assert(staticGroups.length === 3, `expected 3 static island clusters on eDP-1 top, got ${staticGroups.length}: ${JSON.stringify(staticGroups.map(g => g.memberIds))}`);
    assert(groups.length === 3, `expected 3 revealed island clusters on eDP-1 top, got ${groups.length}: ${JSON.stringify(groups.map(g => g.memberIds))}`);

    const expectedClusters = [
        ["c0_distro", "c0_res", "c0_act"],
        ["c1_util", "c1_med", "c1_ws", "c1_clk", "c1_wea"],
        ["c2_tray", "c2_bat"],
    ];
    for (let gi = 0; gi < expectedClusters.length; ++gi) {
        const exp = expectedClusters[gi];
        assert(JSON.stringify(groups[gi].memberIds) === JSON.stringify(exp), `cluster ${gi} mismatch: ${JSON.stringify(groups[gi].memberIds)}`);
        assert(byId[exp[0]].padStart > 0 && byId[exp[0]].soloPadStart === 0, `cluster ${gi} start cap must keep outer padStart and zero soloPadStart`);
        assert(byId[exp[exp.length - 1]].padEnd > 0 && byId[exp[exp.length - 1]].soloPadEnd === 0, `cluster ${gi} end cap must keep outer padEnd and zero soloPadEnd`);
        for (let i = 0; i < exp.length - 1; ++i) {
            const a = byId[exp[i]], b = byId[exp[i + 1]];
            assert(a.padEnd === 0 && b.padStart === 0 && a.soloPadEnd > 0 && b.soloPadStart > 0, `interior seam ${a.id}->${b.id} must drop padEnd/padStart and reserve soloPadEnd/soloPadStart (got pad=${a.padEnd}/${b.padStart}, solo=${a.soloPadEnd}/${b.soloPadStart})`);
            const vg = horizontalGap(a, b);
            approx(vg, gap, 1.0, `interior visual gap ${a.id}->${b.id}`);
        }
    }
    const bridgeGap = byId["c2_tray"].along - (byId["c1_wea"].along + byId["c1_wea"].span);
    assert(bridgeGap > 120, `expected >120px clear separation between weather and tray, got ${bridgeGap}`);
}

// ---------------------------------------------------------------------------
// (b) Direction 2: custom dragged gap inside joined group + split past threshold
// ---------------------------------------------------------------------------
{
    const W = 1600, H = 900;
    const gap = 10;
    const opts = {
        gap,
        size: 1,
        edgeThickness: 10,
        edgeThicknesses: { top: 10, right: 12, bottom: 12, left: 12 },
        edgeSizes: { top: 1, right: 1, bottom: 1, left: 1 },
        edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true },
        edgeJoinModules: { top: true, right: false, bottom: false, left: false },
        singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" },
        edgeModuleRadii: { top: -1, right: -1, bottom: -1, left: -1 },
        edgeRoundZeroCorners: { top: false, right: false, bottom: false, left: false },
    };
    let pls = Layout.normalize([
        { id: "mA", kind: "distroIcon", edge: "top", position: 0.46, alignment: "free", detached: true, autoHide: false },
        { id: "mB", kind: "resources", edge: "top", position: 0.50, alignment: "free", detached: true, autoHide: false },
        { id: "mC", kind: "clock", edge: "top", position: 0.55, alignment: "free", detached: true, autoHide: false },
    ], "top");

    let recs = Layout.geometry(pls, W, H, opts, 1.0);
    let byId = recMap(recs);
    assert(Layout.detachedIslandGroups(recs, W, H, opts).length === 1, "initial [mA,mB,mC] must form 1 group");
    approx(horizontalGap(byId.mB, byId.mC), gap, 1.0, "initial gap mB->mC");

    // Drag mC rightward slightly wider (target +8px wider content gap via checkedMove)
    const wideCenterX = byId.mC.content.x + byId.mC.content.width * 0.5 + 8;
    const movedWide = Layout.checkedMove(pls, "mC", wideCenterX, 18, W, H, opts, 1.0, false);
    assert(!movedWide.rejected, `checkedMove slightly wider inside group must succeed: ${movedWide.rejected}`);
    pls = movedWide.placements;
    recs = Layout.geometry(pls, W, H, opts, 1.0);
    byId = recMap(recs);
    const groupsWide = Layout.detachedIslandGroups(recs, W, H, opts);
    assert(groupsWide.length === 1, `slightly widened [mA,mB,mC] must stay in 1 joined group, got ${groupsWide.length}`);
    assert(byId.mB.padEnd === 0 && byId.mC.padStart === 0, "custom-spaced joined pair must keep zero seam double-padding");
    const customGap = horizontalGap(byId.mB, byId.mC);
    assert(customGap >= 16 && customGap <= 21, `Direction 2 must preserve wider custom content gap (~18px), got ${customGap}`);
    approx(horizontalGap(byId.mA, byId.mB), gap, 1.0, "unmoved pair mA->mB stays at default gap");

    // Drag mC well past join threshold (+70px) -> splits into [mA, mB] + solo mC
    const splitCenterX = byId.mC.content.x + byId.mC.content.width * 0.5 + 70;
    const movedSplit = Layout.checkedMove(pls, "mC", splitCenterX, 18, W, H, opts, 1.0, false);
    assert(!movedSplit.rejected, `checkedMove past split threshold must succeed: ${movedSplit.rejected}`);
    const splitRecs = Layout.geometry(movedSplit.placements, W, H, opts, 1.0);
    const splitById = recMap(splitRecs);
    const splitGroups = Layout.detachedIslandGroups(splitRecs, W, H, opts);
    assert(splitGroups.length === 1 && JSON.stringify(splitGroups[0].memberIds) === JSON.stringify(["mA", "mB"]),
        `expected only [mA,mB] joined after mC split, got ${JSON.stringify(splitGroups.map(g => g.memberIds))}`);
    assert(splitById.mA.padEnd === 0 && splitById.mB.padStart === 0, "remaining [mA,mB] interior seam keeps padEnd/padStart=0");
    assert(splitById.mB.padEnd > 0 && splitById.mB.soloPadEnd === 0, "mB becomes outer right cap with padEnd > 0 and soloPadEnd=0");
    assert(splitById.mC.islandClusterKey === "", "solo mC must have empty islandClusterKey");
    assert(splitById.mC.padStart > 0 && Math.abs(splitById.mC.padStart - splitById.mC.padEnd) < 0.01 && splitById.mC.soloPadStart === 0 && splitById.mC.soloPadEnd === 0,
        "solo mC must receive symmetric outer padStart/padEnd and zero soloPadStart/soloPadEnd");
}

// ---------------------------------------------------------------------------
// (c) Vertical left/right joined Island spacing
// ---------------------------------------------------------------------------
{
    const W = 1600, H = 1000;
    const gap = 8;
    const opts = {
        gap,
        size: 1,
        edgeThickness: 12,
        edgeThicknesses: { top: 10, right: 12, bottom: 12, left: 12 },
        edgeSizes: { top: 1, right: 1, bottom: 1, left: 1 },
        edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true },
        edgeJoinModules: { top: false, right: true, bottom: false, left: true },
        singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" },
        edgeModuleRadii: { top: -1, right: -1, bottom: -1, left: -1 },
        edgeRoundZeroCorners: { top: false, right: false, bottom: false, left: false },
    };
    const pls = Layout.normalize([
        { id: "v0", kind: "distroIcon", edge: "left", position: 0.44, alignment: "center", detached: true, autoHide: false },
        { id: "v1", kind: "workspaces", edge: "left", position: 0.49, alignment: "center", detached: true, autoHide: false },
        { id: "v2", kind: "clock", edge: "left", position: 0.54, alignment: "center", detached: true, autoHide: false },
        { id: "v3", kind: "battery", edge: "left", position: 0.59, alignment: "center", detached: true, autoHide: false },
    ], "left");
    const recs = Layout.geometry(pls, W, H, opts, 1.0);
    const byId = recMap(recs);
    const groups = Layout.detachedIslandGroups(recs, W, H, opts);
    assert(groups.length === 1 && groups[0].memberIds.length === 4, `expected 1 vertical joined group of 4, got ${JSON.stringify(groups)}`);
    assert(byId.v0.padStart > 0 && byId.v0.soloPadStart === 0, "vertical v0 start cap preserved");
    assert(byId.v3.padEnd > 0 && byId.v3.soloPadEnd === 0, "vertical v3 end cap preserved");
    for (let i = 0; i < 3; ++i) {
        const a = byId[`v${i}`], b = byId[`v${i + 1}`];
        assert(a.padEnd === 0 && b.padStart === 0, `vertical seam ${a.id}->${b.id} must clear interior padding`);
        approx(verticalGap(a, b), gap, 1.0, `vertical visual gap ${a.id}->${b.id}`);
    }
}

// ---------------------------------------------------------------------------
// (d) lockPlacement (lockScale === 1) and 2 adjacent locked joined modules
// ---------------------------------------------------------------------------
{
    const W = 1600, H = 900;
    const gap = 10;
    const opts = {
        gap,
        size: 1,
        edgeThickness: 10,
        edgeThicknesses: { top: 10, right: 12, bottom: 12, left: 12 },
        edgeSizes: { top: 1, right: 1, bottom: 1, left: 1 },
        edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true },
        edgeJoinModules: { top: true, right: false, bottom: false, left: false },
        singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" },
        edgeModuleRadii: { top: -1, right: -1, bottom: -1, left: -1 },
        edgeRoundZeroCorners: { top: false, right: false, bottom: false, left: false },
    };
    let pls = Layout.normalize([
        { id: "lA", kind: "distroIcon", edge: "top", position: 0.45, alignment: "center", detached: true, autoHide: false },
        { id: "lB", kind: "resources", edge: "top", position: 0.50, alignment: "center", detached: true, autoHide: false },
        { id: "lC", kind: "clock", edge: "top", position: 0.56, alignment: "center", detached: true, autoHide: false },
    ], "top");

    let tA = Layout.checkedBatch(pls, ["lA"], "locked", true, W, H, opts, 1.0);
    assert(!tA.rejected, `lock lA failed: ${tA.rejected}`);
    pls = tA.placements;
    let tB = Layout.checkedBatch(pls, ["lB"], "locked", true, W, H, opts, 1.0);
    assert(!tB.rejected, `lock adjacent joined lB failed: ${tB.rejected}`);
    pls = tB.placements;

    const lockedRecs = Layout.geometry(pls, W, H, opts, 1.0);
    const lById = recMap(lockedRecs);
    assert(Math.abs(lById.lA.lockScale - 1) < 0.01 && Math.abs(lById.lB.lockScale - 1) < 0.01, `expected lockScale === 1 on joined locked members, got ${lById.lA.lockScale}/${lById.lB.lockScale}`);
    assert(!lById.lA.lockConflict && !lById.lB.lockConflict && !lById.lC.lockConflict, "expected zero lockConflict for adjacent locked joined modules");
    approx(horizontalGap(lById.lA, lById.lB), gap, 1.2, "locked adjacent joined gap lA->lB");
    approx(horizontalGap(lById.lB, lById.lC), gap, 1.2, "locked->unlocked joined gap lB->lC");

    const unlockedA = Layout.checkedBatch(pls, ["lA"], "locked", false, W, H, opts, 1.0);
    assert(!unlockedA.rejected && !recMap(Layout.geometry(unlockedA.placements, W, H, opts, 1.0)).lA.locked, "unlock lA failed");
}

// ---------------------------------------------------------------------------
// (e) checkedGroupMove (same-edge + top->left), reorderGroupMember, detachFromGroup
// ---------------------------------------------------------------------------
{
    const W = 1600, H = 900;
    const gap = 10;
    const opts = {
        gap,
        size: 1,
        edgeThickness: 10,
        edgeThicknesses: { top: 10, right: 12, bottom: 12, left: 12 },
        edgeSizes: { top: 1, right: 1, bottom: 1, left: 1 },
        edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true },
        edgeJoinModules: { top: true, right: false, bottom: false, left: true },
        singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" },
        edgeModuleRadii: { top: -1, right: -1, bottom: -1, left: -1 },
        edgeRoundZeroCorners: { top: false, right: false, bottom: false, left: false },
    };
    let pls = Layout.normalize([
        { id: "gA", kind: "utilButtons", edge: "top", position: 0.44, alignment: "center", detached: true, autoHide: true },
        { id: "gB", kind: "media", edge: "top", position: 0.50, alignment: "center", detached: true, autoHide: false },
        { id: "gC", kind: "clock", edge: "top", position: 0.57, alignment: "center", detached: true, autoHide: false },
    ], "top");

    const origRecs = Layout.geometry(pls, W, H, opts, 1.0);
    const origById = recMap(origRecs);
    const ids = ["gA", "gB", "gC"];

    // 1. Same-edge checkedGroupMove
    const sameMove = Layout.checkedGroupMove(pls, ids, "gB", W * 0.25, 16, W, H, opts, 1.0, false, origRecs);
    assert(!sameMove.rejected, `same-edge checkedGroupMove failed: ${sameMove.rejected}`);
    const sameRecs = Layout.geometry(sameMove.placements, W, H, opts, 1.0);
    const sameGroups = Layout.detachedIslandGroups(sameRecs, W, H, Object.assign({}, opts, { ignoreReveal: true }));
    assert(sameGroups.length === 1 && JSON.stringify(sameGroups[0].memberIds) === JSON.stringify(ids),
        `same-edge group move broke membership: ${JSON.stringify(sameGroups)}`);
    const sameById = recMap(sameRecs);
    approx(horizontalGap(sameById.gA, sameById.gB), gap, 1.0, "same-edge group move gA->gB gap");
    approx(horizontalGap(sameById.gB, sameById.gC), gap, 1.0, "same-edge group move gB->gC gap");

    // 2. Cross-edge checkedGroupMove (top -> left)
    const crossMove = Layout.checkedGroupMove(sameMove.placements, ids, "gB", 16, H * 0.50, W, H, opts, 1.0, false, sameRecs);
    assert(!crossMove.rejected, `top->left checkedGroupMove failed: ${crossMove.rejected}`);
    const crossRecs = Layout.geometry(crossMove.placements, W, H, opts, 1.0);
    const crossGroups = Layout.detachedIslandGroups(crossRecs, W, H, Object.assign({}, opts, { ignoreReveal: true }));
    assert(crossGroups.length === 1 && crossGroups[0].edge === "left", `expected left joined group after cross-edge move, got ${JSON.stringify(crossGroups)}`);
    const crossById = recMap(crossRecs);
    for (let i = 0; i < crossGroups[0].memberIds.length - 1; ++i) {
        const a = crossById[crossGroups[0].memberIds[i]];
        const b = crossById[crossGroups[0].memberIds[i + 1]];
        assert(a.padEnd === 0 && b.padStart === 0, `cross-edge left seam ${a.id}->${b.id} must clear padEnd/padStart`);
        approx(verticalGap(a, b), gap, 1.0, `cross-edge left vertical gap ${a.id}->${b.id}`);
    }

    // 3. Reorder back on top edge
    const reordered = Layout.reorderGroupMember(pls, "gA", ids, origById.gC.along + origById.gC.span + 10, W, H, opts, 1.0);
    assert(!reordered.rejected && reordered.changed, `reorderGroupMember gA to end failed: ${JSON.stringify(reordered)}`);
    const roRecs = Layout.geometry(reordered.placements, W, H, opts, 1.0);
    const roGroups = Layout.detachedIslandGroups(roRecs, W, H, Object.assign({}, opts, { ignoreReveal: true }));
    assert(roGroups.length === 1 && JSON.stringify(roGroups[0].memberIds) === JSON.stringify(["gB", "gC", "gA"]),
        `expected order [gB,gC,gA], got ${JSON.stringify(roGroups[0].memberIds)}`);
    const roById = recMap(roRecs);
    assert(roById.gB.padStart > 0 && roById.gB.padEnd === 0 && roById.gC.padStart === 0 && roById.gC.padEnd === 0 && roById.gA.padStart === 0 && roById.gA.padEnd > 0,
        "reordered outer caps and interior zero-padding mismatch");

    // 4. detachFromGroup
    const detached = Layout.detachFromGroup(reordered.placements, "gA", ["gB", "gC", "gA"], W * 0.85, 16, W, H, opts, 1.0);
    assert(!detached.rejected, `detachFromGroup failed: ${JSON.stringify(detached)}`);
    const detRecs = Layout.geometry(detached.placements, W, H, opts, 1.0);
    const detGroups = Layout.detachedIslandGroups(detRecs, W, H, Object.assign({}, opts, { ignoreReveal: true }));
    assert(detGroups.length === 1 && JSON.stringify(detGroups[0].memberIds) === JSON.stringify(["gB", "gC"]),
        `expected remaining [gB,gC] after detach, got ${JSON.stringify(detGroups)}`);
    const detById = recMap(detRecs);
    assert(detById.gA.islandClusterKey === "" && detById.gA.padStart > 0 && Math.abs(detById.gA.padStart - detById.gA.padEnd) < 0.01 && detById.gA.soloPadStart === 0 && detById.gA.soloPadEnd === 0,
        "detached gA must become solo pill with symmetric outer caps");
}

console.log("NODE_JOINED_ISLAND_SPACING_PASS");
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
    res = subprocess.run(
        ["node"],
        input=NODE_TEST,
        cwd=str(ROOT),
        capture_output=True,
        text=True,
        timeout=20,
    )
    if res.returncode != 0 or "NODE_JOINED_ISLAND_SPACING_PASS" not in res.stdout:
        print(res.stdout)
        print(res.stderr, file=sys.stderr)
        raise SystemExit(f"Node unit test failed (rc={res.returncode})")
    print("NODE_JOINED_ISLAND_SPACING_PASS")


def run_qml_runtime_tests() -> None:
    with tempfile.TemporaryDirectory(prefix="alis-island-spacing-test-") as tmp:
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
    function findLoadedFeature(item) {
        if (!item) return null
        const kids = item.children || []
        for (let i = 0; i < kids.length; ++i) {
            const k = kids[i]
            if (k.item && k.sourceComponent !== undefined && k.item.width > 0)
                return k.item
            const sub = findLoadedFeature(k)
            if (sub) return sub
        }
        return null
    }

    Item {
        id: stage
        width: 1600
        height: 900

        AbyssSurfaceController {
            id: controller
            outputWidth: stage.width
            outputHeight: stage.height
            presentationItem: stage
            edgeInsets: ({ left: 12, top: 10, right: 12, bottom: 12 })
        }

        AbyssBar {
            id: topJoinedBar
            anchors.fill: parent
            outputName: "TEST-ISLAND-SPACE-1"
            edge: "top"
            editing: false
            liquidController: controller
            draftOptions: ({
                gap: 10,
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
                { id: "tDistro", kind: "distroIcon", edge: "top", position: 0.08, alignment: "center", detached: true, autoHide: false },
                { id: "tRes", kind: "resources", edge: "top", position: 0.14, alignment: "center", detached: true, autoHide: false },
                { id: "tAct", kind: "activeWindow", edge: "top", position: 0.25, alignment: "center", detached: true, autoHide: false }
            ], "top")
        }

        AbyssBar {
            id: mixedBar
            anchors.fill: parent
            outputName: "TEST-ISLAND-SPACE-2"
            edge: "top"
            editing: false
            liquidController: controller
            draftOptions: ({
                gap: 10,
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
                { id: "xMed", kind: "media", edge: "top", position: 0.44, alignment: "center", detached: true, autoHide: true },
                { id: "xWs", kind: "workspaces", edge: "top", position: 0.50, alignment: "center", detached: true, autoHide: false },
                { id: "xClk", kind: "clock", edge: "top", position: 0.56, alignment: "center", detached: true, autoHide: true }
            ], "top")
        }
    }

    property int ticks: 0
    property int stableTicks: 0
    Timer {
        id: driver
        interval: 90
        repeat: true
        running: true
        onTriggered: {
            try {
                root.ticks += 1
                if (!Config.ready) {
                    if (root.ticks > 30) return root.fail("Config did not become ready")
                    return
                }
                const mDistro = topJoinedBar.itemForId("tDistro")
                const mRes = topJoinedBar.itemForId("tRes")
                const mAct = topJoinedBar.itemForId("tAct")
                const mWs = mixedBar.itemForId("xWs")
                if (!mDistro || !mRes || !mAct || !mWs) {
                    if (root.ticks > 30) return root.fail("delegates did not instantiate")
                    return
                }
                const fDistro = root.findLoadedFeature(mDistro)
                const fRes = root.findLoadedFeature(mRes)
                const fAct = root.findLoadedFeature(mAct)
                const fWs = root.findLoadedFeature(mWs)
                if (!fDistro || !fRes || !fAct || !fWs) {
                    if (root.ticks > 30) return root.fail("module feature loaders did not settle")
                    return
                }
                if (topJoinedBar.measurementQueued || mixedBar.measurementQueued
                        || topJoinedBar.motionActive || mixedBar.motionActive) {
                    root.stableTicks = 0
                    if (root.ticks > 30) return root.fail("bar layout/placement motion did not settle")
                    return
                }
                root.stableTicks += 1
                if (root.stableTicks < 2)
                    return

                // 1. Joined Island visual gap parity on live QML delegates
                const joinedBodies = root.findAllByObjectName(topJoinedBar, "abyssJoinedIslandBody", [])
                const visibleBodies = joinedBodies.filter(b => b.visible)
                if (visibleBodies.length !== 1)
                    return root.fail("expected 1 visible abyssJoinedIslandBody in topJoinedBar, got " + visibleBodies.length)
                const body = visibleBodies[0]
                const bodyRect = body.mapToItem(topJoinedBar, 0, 0, body.width, body.height)

                if (!mDistro.joinedInIsland || !mRes.joinedInIsland || !mAct.joinedInIsland)
                    return root.fail("topJoinedBar modules must all have joinedInIsland=true")
                if (mDistro._soloPadActive || mRes._soloPadActive || mAct._soloPadActive)
                    return root.fail("joined topJoinedBar modules must have _soloPadActive=false")

                const rDistro = fDistro.mapToItem(topJoinedBar, 0, 0, fDistro.width, fDistro.height)
                const rRes = fRes.mapToItem(topJoinedBar, 0, 0, fRes.width, fRes.height)
                const rAct = fAct.mapToItem(topJoinedBar, 0, 0, fAct.width, fAct.height)
                const gap1 = rRes.x - (rDistro.x + rDistro.width)
                const gap2 = rAct.x - (rRes.x + rRes.width)
                if (Math.abs(gap1 - 10) > 1.5)
                    return root.fail("visual QML gap distro->resources expected ~10px, got " + gap1 + " (rDistro=" + JSON.stringify(rDistro) + ", rRes=" + JSON.stringify(rRes) + ")")
                if (Math.abs(gap2 - 10) > 1.5)
                    return root.fail("visual QML gap resources->activeWindow expected ~10px, got " + gap2 + " (rRes=" + JSON.stringify(rRes) + ", rAct=" + JSON.stringify(rAct) + ")")
                if (rAct.x + rAct.width > bodyRect.x + bodyRect.width + 0.5)
                    return root.fail("activeWindow feature overflows joined island right cap: actRight=" + (rAct.x + rAct.width) + " bodyRight=" + (bodyRect.x + bodyRect.width))

                // 2. Resting solo auto-hide neighbor receives soloPadStart/soloPadEnd pill + hit-test
                if (mWs.joinedInIsland)
                    return root.fail("resting workspaces in mixedBar must have joinedInIsland=false when autoHide peers are hidden")
                if (!mWs._soloPadActive || mWs.soloPadStart <= 0 || mWs.soloPadEnd <= 0)
                    return root.fail("resting solo workspaces must activate soloPadStart/soloPadEnd (active=" + mWs._soloPadActive + " start=" + mWs.soloPadStart + " end=" + mWs.soloPadEnd + ")")

                const pillBg = root.findByObjectName(mWs, "abyssDetachedPillSurface")
                if (!pillBg || !pillBg.visible)
                    return root.fail("abyssDetachedPillSurface must be visible on resting solo mWs")
                const pillRect = pillBg.mapToItem(mixedBar, 0, 0, pillBg.width, pillBg.height)
                const staticGroups = mixedBar.joinedIslandStaticGroups
                if (staticGroups.length !== 1)
                    return root.fail("expected 1 static group in mixedBar, got " + staticGroups.length)
                const rStatic = staticGroups.find(g => g.detached && g.memberIds.indexOf("xWs") >= 0)
                if (!rStatic)
                    return root.fail("static group containing xWs not found")
                const rWs = mixedBar.presentedLayoutRecords.find(r => r.id === "xWs")
                if (!rWs)
                    return root.fail("presentedLayoutRecord xWs not found")
                const expectedSoloX = rWs.content.x - rWs.soloPadStart
                const expectedSoloW = rWs.content.width + rWs.soloPadStart + rWs.soloPadEnd
                if (Math.abs(pillRect.x - (mWs.x + mWs._soloX)) > 0.5 || Math.abs(pillRect.width - mWs._soloW) > 0.5
                    || Math.abs(pillRect.y - (mWs.y + mWs._soloY)) > 0.5 || Math.abs(pillRect.height - mWs._soloH) > 0.5)
                    return root.fail("detachedPillSurface rect " + JSON.stringify(pillRect) + " mismatches _solo bounds " + JSON.stringify({x: mWs.x + mWs._soloX, y: mWs.y + mWs._soloY, w: mWs._soloW, h: mWs._soloH}))
                if (Math.abs(pillRect.x - expectedSoloX) > 0.5 || Math.abs(pillRect.width - expectedSoloW) > 0.5)
                    return root.fail("solo resting pillRect " + JSON.stringify(pillRect) + " mismatches expected solo rect x=" + expectedSoloX + " w=" + expectedSoloW)
                // Also verify mixedReveal group anchor matches resting solo pill rect!
                const mixedRevealMap = { xMed: 0.01, xWs: 1.0, xClk: 0.01 }
                const mixedGroup = Layout.detachedIslandGroups(mixedBar.presentedLayoutRecords, mixedBar.width, mixedBar.height, Object.assign({}, mixedBar.configuredLayoutOptions, { revealProgressById: mixedRevealMap }))[0]
                if (!mixedGroup || !mixedGroup.mixedReveal)
                    return root.fail("expected mixedReveal group when xMed/xClk begin revealing")
                if (Math.abs(mixedGroup.x - expectedSoloX) > 3.5 || Math.abs(mixedGroup.width - expectedSoloW) > 7.0)
                    return root.fail("mixedReveal group start bounds " + JSON.stringify({x: mixedGroup.x, w: mixedGroup.width}) + " diverge from solo resting pill " + JSON.stringify({x: expectedSoloX, w: expectedSoloW}))

                const midY = mWs._soloY + mWs._soloH * 0.5
                if (!mWs.containsPointerPoint(mWs._soloX + 2, midY) || !mWs.containsPointerPoint(mWs._soloX + mWs._soloW - 2, midY))
                    return root.fail("containsPointerPoint failed inside soloPadStart/soloPadEnd cap areas")
                if (mWs.containsPointerPoint(mWs._soloX - 4, midY) || mWs.containsPointerPoint(mWs._soloX + mWs._soloW + 4, midY))
                    return root.fail("containsPointerPoint accepted points outside solo pill bounds")

                console.info("QML_JOINED_ISLAND_SPACING_RUNTIME_PASS")
                driver.stop()
                Qt.quit()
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
        if res.returncode != 0 or "QML_JOINED_ISLAND_SPACING_RUNTIME_PASS" not in combined:
            print(combined, file=sys.stderr)
            raise SystemExit(f"QML runtime test failed (rc={res.returncode})")
        print("QML_JOINED_ISLAND_SPACING_RUNTIME_PASS")


if __name__ == "__main__":
    run_node_tests()
    run_qml_runtime_tests()
    print("ABYSS_JOINED_ISLAND_SPACING_RUNTIME_PASS")
