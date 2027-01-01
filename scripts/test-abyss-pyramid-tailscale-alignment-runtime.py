#!/usr/bin/env python3
"""Silent regression test for PyramidPopup alignment across Tailscale, Tray, Bar popups & Recording.

Verifies:
1. Co-located / same-corner / heavily overlapping Pyramid peers (Tailscale + Battery + Wi-Fi,
   ShellUpdate, Resources, Media, ActiveWindow, wide external SysTrayMenu, TrayOverflow,
   Toast, Notification, Recording) stack cleanly in the Pyramid column (`lateralShift === 0`)
   with flush VacancyBorrowing alignment across all 4 edges instead of being shoved sideways.
2. Recording (`AbyssRecordingBody`) never translates laterally off-center under grazing popups.
3. Legitimate lateral shifts remain intact: slight grazing same-edge nudges that retain anchor
   ownership, perpendicular Sidebar avoidance, detached Island isolation, and vertical-exhaustion
   fallback (4th tall popup under Overview on 1080p).
4. Live offscreen Quickshell QML runtime reproduces the recorded sequence (Recording + Tailscale
   + Battery + Wi-Fi), verifies flush 3-tier Pyramid geometry, PyramidCoordinator lower-peer
   origins, FIFO cascade close order (Tailscale -> Wi-Fi -> Battery), and smooth click-opened
   tray retract during `_lingerVisible`.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]


def check_source_contracts() -> None:
    placement = (ROOT / "modules/abyss/looks/AbyssBodyPlacement.js").read_text(encoding="utf-8")
    recording = (ROOT / "modules/abyss/AbyssRecordingBody.qml").read_text(encoding="utf-8")
    perimeter = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    tray_menu = (ROOT / "modules/bar/SysTrayMenu.qml").read_text(encoding="utf-8")
    sys_tray = (ROOT / "modules/bar/SysTray.qml").read_text(encoding="utf-8")
    bar_ctx = (ROOT / "modules/bar/BarContextMenu.qml").read_text(encoding="utf-8")

    assert "function _isPyramidInwardCandidate(" in placement
    assert "function _hasSameEdgePyramidColumnCollision(" in placement
    assert "function _hasUpperTierSupport(" in placement
    assert "function tryShiftsAtTier(" in placement
    assert "function solveInwardAndFallback(" in placement
    assert "joinedEdge: Math.abs(shift) <= 160" in placement
    assert "placementCanShiftLaterally: false" in recording, (
        "AbyssRecordingBody must disable lateral shifting so Recording never jumps off-center"
    )
    assert "(singleExternalReveal && (hostedPopup?._lingerVisible ?? false))" in perimeter, (
        "styledPopupHost.open must keep singleExternalReveal tray popups open through _lingerVisible retract"
    )
    assert "onExplicitOrFocusedPopupChanged:" in perimeter, (
        "styledPopupHost must upgrade _latchedExplicitIntent when a hover popup becomes focused/pinned/explicit"
    )
    assert "readonly property string popupJoinedEdge:" in perimeter and "readonly property bool detached: floatingPopup" in perimeter, (
        "styledPopupHost must expose popupJoinedEdge and detached for nested overflow tray menus"
    )
    assert '|| presentationKind === "barContextMenu"' in perimeter, (
        "styledPopupHost.singleExternalReveal must include barContextMenu"
    )
    assert 'liquidPresentationKind: "tray"' in tray_menu, (
        "SysTrayMenu StyledPopup must explicitly declare liquidPresentationKind: tray"
    )
    assert 'liquidPresentationKind: "tray"' in sys_tray, (
        "SysTray overflowPopup must explicitly declare liquidPresentationKind: tray"
    )
    assert 'liquidPresentationKind: "barContextMenu"' in bar_ctx, (
        "BarContextMenu StyledPopup must explicitly declare liquidPresentationKind: barContextMenu"
    )
    print("PYRAMID_ALIGNMENT_SOURCE_CONTRACTS_PASS")


def run_js_matrix() -> None:
    def load_js(rel: str) -> str:
        return re.sub(r"^\s*\.pragma\s+library\s*$", "", (ROOT / rel).read_text(encoding="utf-8"), flags=re.MULTILINE)

    geo = load_js("modules/abyss/looks/AbyssGeometry.js")
    place = load_js("modules/abyss/looks/AbyssBodyPlacement.js")
    vac = load_js("modules/abyss/looks/AbyssVacancyBorrowing.js")

    harness = geo + "\n" + place + "\n" + vac + r"""
const assert = require("node:assert/strict");

function styledShift(span, axisLen = 1920) {
    return Math.min(Math.max(240, Math.round(axisLen * 0.24)), Math.max(160, Math.round(span * 0.85)));
}
function hostShift(span) {
    return Math.min(240, Math.max(120, span * 0.6));
}
function mk(id, edge, center, span, depth, order, opts = {}) {
    const W = opts.W ?? 1920, H = opts.H ?? 1200;
    const insets = opts.insets ?? { left: 10, right: 10, top: 46, bottom: 10 };
    const pad = opts.padding ?? 14;
    const je = opts.joinedEdge ?? "";
    const axisLen = (edge === "top" || edge === "bottom") ? W : H;
    const rec = panel(W, H, insets, edge, center - span / 2, span, depth, 1, pad, [], false, je);
    return {
        id,
        open: true,
        order,
        priority: opts.priority ?? 0,
        intentWeight: opts.intentWeight ?? 0,
        padding: pad,
        joinedEdge: je,
        minSpan: opts.minSpan ?? span,
        minDepth: opts.minDepth ?? depth,
        allowInward: opts.allowInward ?? true,
        allowLateralShift: opts.allowLateralShift ?? true,
        maxLateralShift: opts.maxLateralShift ?? styledShift(span, axisLen),
        stackPolicy: opts.stackPolicy ?? "pyramid",
        floatingPopup: opts.floatingPopup ?? false,
        minimumInward: opts.minimumInward ?? 0,
        edgeInsets: insets,
        record: rec
    };
}

let cases = 0;

// 1. Exact recorded scenario on 1920x1200 AND 1920x1080: Recording + Tailscale + Battery + Wi-Fi
for (const [W, H] of [[1920, 1200], [1920, 1080]]) {
    const insets = { left: 10, right: 10, top: 46, bottom: 10 };
    const reqs = [
        mk("recording", "top", W / 2, 220, 50, 1, { W, H, insets, priority: 1, padding: 10, allowLateralShift: false, maxLateralShift: 0 }),
        mk("tailscale", "top", W - 120, 404, 184, 2, { W, H, insets, joinedEdge: "right" }),
        mk("battery", "top", W - 30, 332, 458, 3, { W, H, insets, joinedEdge: "right" }),
        mk("wifi", "top", W - 90, 288, 358, 4, { W, H, insets, joinedEdge: "right", maxLateralShift: hostShift(288) }),
    ];
    const meta = [
        { id: "recording", role: "", expandHorizontal: false, expandVertical: false },
        { id: "tailscale", role: "", expandHorizontal: false, expandVertical: false },
        { id: "battery", role: "", expandHorizontal: true, expandVertical: true },
        { id: "wifi", role: "", expandHorizontal: true, expandVertical: true },
    ];
    const base = arrange(reqs, W, H, insets, 18, [], 24);
    const out = resolve(reqs, meta, base, W, H, insets, 18, [], 24);
    assert.equal(out.recording.visible, true);
    assert.equal(out.recording.inward, 0);
    assert.equal(out.recording.lateralShift, 0);
    assert.equal(out.battery.visible, true);
    assert.equal(out.wifi.visible, true);
    assert.equal(out.tailscale.visible, true);
    assert.equal(out.battery.inward, 0, `${W}x${H}: battery owns tier 0`);
    assert.ok(out.wifi.inward > 0, `${W}x${H}: wifi stacks in tier 1`);
    assert.ok(out.tailscale.inward > out.wifi.inward, `${W}x${H}: tailscale stacks in tier 2 under wifi`);
    assert.equal(out.tailscale.lateralShift, 0, `${W}x${H}: tailscale must NOT be pushed sideways`);
    assert.equal(out.wifi.lateralShift, 0);
    assert.equal(out.battery.lateralShift, 0);
    assert.equal(Math.round(out.battery.along), Math.round(out.tailscale.along), `${W}x${H}: battery aligns flush left with tailscale`);
    assert.equal(Math.round(out.wifi.along), Math.round(out.tailscale.along), `${W}x${H}: wifi aligns flush left with tailscale`);
    assert.equal(Math.round(out.battery.span), Math.round(out.tailscale.span));
    assert.equal(Math.round(out.wifi.span), Math.round(out.tailscale.span));
    cases++;
}

// 2. Same scenario WITHOUT joinedEdge (e.g. joinCorner=false or mid-bar placement) & bottom/left/right edges
for (const edge of ["top", "bottom", "left", "right"]) {
    const horizontal = edge === "top" || edge === "bottom";
    const W = 1920, H = 1200;
    const insets = horizontal
        ? { left: 10, right: 10, top: edge === "top" ? 46 : 10, bottom: edge === "bottom" ? 46 : 10 }
        : { left: edge === "left" ? 46 : 10, right: edge === "right" ? 46 : 10, top: 10, bottom: 10 };
    const anchor = horizontal ? 1400 : 880;
    const tsSpan = horizontal ? 404 : 184, tsDepth = horizontal ? 184 : 404;
    const batSpan = horizontal ? 332 : 458, batDepth = horizontal ? 458 : 332;
    const wifiSpan = horizontal ? 288 : 358, wifiDepth = horizontal ? 358 : 288;
    const reqs = [
        mk("tailscale", edge, anchor - 20, tsSpan, tsDepth, 1, { insets, joinedEdge: "" }),
        mk("battery", edge, anchor + 20, batSpan, batDepth, 2, { insets, joinedEdge: "" }),
        mk("wifi", edge, anchor, wifiSpan, wifiDepth, 3, { insets, joinedEdge: "", maxLateralShift: hostShift(wifiSpan) }),
    ];
    const out = arrange(reqs, W, H, insets, 18, [], 24);
    assert.equal(out.battery.inward, 0, `${edge}: battery at inward=0`);
    assert.ok(out.wifi.inward > 0 && out.wifi.lateralShift === 0, `${edge}: wifi stacks inward unshifted`);
    assert.ok(out.tailscale.inward > out.wifi.inward && out.tailscale.lateralShift === 0,
        `${edge}: tailscale stacks in tier 2 unshifted even without joinedEdge`);
    cases++;
}

// 3. Exhaustive sweep across ALL bar/tray/system popup kinds at same corner AND near-center
const allPopups = [
    { id: "tailscale_disc", span: 404, depth: 184, shift: styledShift(404) },
    { id: "battery", span: 332, depth: 458, shift: styledShift(332) },
    { id: "wifi", span: 288, depth: 358, shift: hostShift(288) },
    { id: "bluetooth", span: 288, depth: 358, shift: hostShift(288) },
    { id: "trayMenu_sm", span: 240, depth: 160, shift: styledShift(240) },
    { id: "trayMenu_wide", span: 360, depth: 160, shift: styledShift(360) },
    { id: "trayOverflow", span: 300, depth: 90, shift: styledShift(300) },
    { id: "shellUpdate", span: 388, depth: 200, shift: styledShift(388) },
    { id: "timer", span: 260, depth: 120, shift: styledShift(260) },
    { id: "resources", span: 390, depth: 190, shift: styledShift(390) },
    { id: "media", span: 408, depth: 340, shift: styledShift(408) },
    { id: "launcher", span: 238, depth: 182, shift: styledShift(238) },
    { id: "activeWindow", span: 380, depth: 120, shift: styledShift(380) },
    { id: "notification", span: 400, depth: 160, shift: hostShift(400), padding: 20 },
    { id: "toast", span: 400, depth: 70, shift: hostShift(400), padding: 8, priority: 1 },
    { id: "osd", span: 280, depth: 76, shift: hostShift(280) },
    { id: "recording", span: 220, depth: 50, shift: 0, allowLateralShift: false, padding: 10, priority: 1 },
];
for (let i = 0; i < allPopups.length; i++) {
    for (let j = i + 1; j < allPopups.length; j++) {
        const a = allPopups[i], b = allPopups[j];
        for (const mode of ["corner", "center"]) {
            const reqs = [a, b].map((x, idx) => mk(
                x.id, "top",
                mode === "corner" ? 1850 : (960 + idx * 20),
                x.span, x.depth, idx + 1,
                {
                    padding: x.padding ?? 14,
                    priority: x.priority ?? 0,
                    joinedEdge: mode === "corner" ? "right" : "",
                    allowLateralShift: x.allowLateralShift ?? true,
                    maxLateralShift: x.shift
                }
            ));
            const out = arrange(reqs, 1920, 1200, { left: 10, right: 10, top: 46, bottom: 10 }, 18, [], 24);
            assert.equal(out[a.id].visible, true, `${mode} ${a.id}+${b.id}: ${a.id} visible`);
            assert.equal(out[b.id].visible, true, `${mode} ${a.id}+${b.id}: ${b.id} visible`);
            assert.equal(out[a.id].lateralShift, 0, `${mode} ${a.id}+${b.id}: ${a.id} must not lateral-shift`);
            assert.equal(out[b.id].lateralShift, 0, `${mode} ${a.id}+${b.id}: ${b.id} must not lateral-shift`);
            assert.ok(out[a.id].inward > 0 || out[b.id].inward > 0, `${mode} ${a.id}+${b.id}: must stack inward`);
            cases++;
        }
    }
}

// 4. Overview + Battery + Tailscale: Tailscale stacks in Row 3 under Battery instead of shifting in Row 2
{
    const reqs = [
        mk("overview", "top", 960, 1700, 260, 1, { priority: 2, minSpan: 420, minDepth: 140 }),
        mk("battery", "top", 1890, 332, 458, 2, { joinedEdge: "right" }),
        mk("tailscale", "top", 1800, 404, 184, 3, { joinedEdge: "right" }),
    ];
    const out = arrange(reqs, 1920, 1200, { left: 10, right: 10, top: 46, bottom: 10 }, 18, [], 24);
    assert.equal(out.overview.inward, 0);
    assert.ok(out.battery.inward > 0 && out.battery.lateralShift === 0);
    assert.ok(out.tailscale.inward > out.battery.inward && out.tailscale.lateralShift === 0,
        "Tailscale under Overview+Battery must stack in Row 3 rather than shifting sideways in Row 2");
    cases++;
}

// 5. Recording at top-center + grazing Clock/Utilities: Recording never shifts laterally
for (const [label, peer] of [
    ["grazingClock", mk("clock", "top", 1280, 668, 340, 2)],
    ["grazingUtilities", mk("utilities", "top", 680, 588, 388, 2, { maxLateralShift: hostShift(588) })],
]) {
    const rec = mk("recording", "top", 960, 220, 50, 1, {
        priority: 1, padding: 10, allowLateralShift: false, maxLateralShift: 0
    });
    const out = arrange([rec, peer], 1920, 1200, { left: 10, right: 10, top: 46, bottom: 10 }, 18, [], 24);
    assert.equal(out.recording.visible, true, `${label}: recording visible`);
    assert.equal(out.recording.lateralShift, 0, `${label}: recording must not shift laterally`);
    assert.ok(out.recording.inward > 0, `${label}: recording stacks cleanly inward under larger overlapping popup`);
    cases++;
}

// 6. Preserved legitimate lateral shifts:
// 6a. Slight grazing side-by-side overlap (< 50%, centers outside each other, anchor stays inside shifted box)
{
    const a = mk("topA", "top", 580, 360, 200, 1, { priority: 1, maxLateralShift: 220 });
    const b = mk("topB", "top", 790, 260, 180, 2, { priority: 0, maxLateralShift: 220 });
    const out = arrange([a, b], 1920, 1080, { left: 14, right: 14, top: 40, bottom: 14 }, 24, [], 24);
    assert.equal(out.topB.inward, 0, "Slight grazing side-by-side peer still nudges at inward=0");
    assert.ok(out.topB.lateralShift > 50 && out.topB.lateralShift <= 116.5, "Anchor stays inside nudged box");
    cases++;
}
// 6b. Perpendicular Right Sidebar blocking top-right popup -> shifts left beside sidebar at inward=0
{
    const sb = mk("rightPanel", "right", 540, 700, 460, 1, {
        priority: 2, padding: 20, allowLateralShift: false, maxLateralShift: 0, stackPolicy: ""
    });
    const topRight = mk("tailscale", "top", 1800, 404, 184, 2, {
        priority: 0, maxLateralShift: 524, joinedEdge: "right"
    });
    const out = arrange([sb, topRight], 1920, 1200, { left: 10, right: 10, top: 46, bottom: 10 }, 18, [], 24);
    assert.equal(out.tailscale.visible, true);
    assert.equal(out.tailscale.inward, 0, "Perpendicular Sidebar still allows tangential top-edge shift");
    assert.ok(out.tailscale.lateralShift < -200);
    cases++;
}
// 6c. Vertical exhaustion fallback (1366x768 with 3 tall popups that cannot stack vertically) -> shifts at tier=0 rather than evicting
{
    const W = 1366, H = 768, insets = { left: 10, right: 10, top: 46, bottom: 10 };
    const reqs = [
        mk("battery", "top", W - 30, 332, 300, 1, { W, H, insets, joinedEdge: "right" }),
        mk("wifi", "top", W - 90, 288, 300, 2, { W, H, insets, joinedEdge: "right", maxLateralShift: hostShift(288) }),
        mk("tailscale", "top", W - 120, 404, 184, 3, { W, H, insets, joinedEdge: "right" }),
    ];
    const out = arrange(reqs, W, H, insets, 18, [], 24);
    assert.equal(out.tailscale.visible, true, "768p vertical-exhaustion fallback keeps 3rd popup visible instead of evicting");
    assert.equal(out.tailscale.evicted, false);
    assert.equal(out.tailscale.inward, 0, "768p fallback must attach directly at tier=0 with zero hanging SDF slab");
    cases++;
}

// 7. Shrinkable Pyramid popup under Overview + Battery on 1080p shrinks vertically in Row 3 (shift=0)
// instead of shoving sideways into Row 2 at full size.
{
    const W = 1920, H = 1080, insets = { left: 10, right: 10, top: 46, bottom: 10 };
    const reqs = [
        mk("overview", "top", 960, 1700, 260, 1, { W, H, insets, priority: 2, minSpan: 420, minDepth: 140 }),
        mk("battery", "top", 1880, 332, 430, 2, { W, H, insets, joinedEdge: "right" }),
        mk("notifCenter", "top", 1850, 330, 420, 3, { W, H, insets, joinedEdge: "right", minSpan: 240, minDepth: 180, maxLateralShift: 420 }),
    ];
    const out = arrange(reqs, W, H, insets, 18, [], 24);
    assert.equal(out.notifCenter.visible, true);
    assert.equal(out.notifCenter.lateralShift, 0, "Shrinkable Pyramid popup must shrink in-column before shifting sideways");
    assert.equal(out.notifCenter.shrunk, true);
    assert.ok(out.notifCenter.inward > out.battery.inward, "Shrinkable popup stacks in Row 3 under Battery");
    cases++;
}

// 8. Dead hanging SDF pillar prevention: on 1080p, Battery (332x430) + Wi-Fi (288x358) + TrayMenu (360x280, maxShift=306)
// must NEVER shift TrayMenu sideways at tier=420 where nothing covers its extruded 434px upward stalk.
{
    const W = 1920, H = 1080, insets = { left: 10, right: 10, top: 46, bottom: 10 };
    const reqs = [
        mk("battery", "top", 1880, 332, 430, 1, { W, H, insets, joinedEdge: "right" }),
        mk("wifi", "top", 1830, 288, 358, 2, { W, H, insets, joinedEdge: "right", maxLateralShift: hostShift(288) }),
        mk("trayMenu", "top", 1800, 360, 280, 3, { W, H, insets, joinedEdge: "right", maxLateralShift: styledShift(360, W) }),
    ];
    const out = arrange(reqs, W, H, insets, 18, [], 24);
    assert.ok(!out.trayMenu.visible || out.trayMenu.inward === 0,
        "Must never place a shifted Screen Edge popup at inward > 0 without upper-tier support");
    cases++;
}

// 9. Supported Row-2 lateral shift directly under wide Overview on 1080p (100% upper-tier support) remains allowed
{
    const W = 1920, H = 1080, insets = { left: 10, right: 10, top: 46, bottom: 10 };
    const reqs = [
        mk("overview", "top", 960, 1700, 260, 1, { W, H, insets, priority: 2, minSpan: 420, minDepth: 140 }),
        mk("battery", "top", 1880, 332, 430, 2, { W, H, insets, joinedEdge: "right" }),
        mk("tallNonShrink", "top", 1800, 340, 400, 3, { W, H, insets, joinedEdge: "right", maxLateralShift: 360 }),
    ];
    const out = arrange(reqs, W, H, insets, 18, [], 24);
    assert.equal(out.tallNonShrink.visible, true, "Non-shrinkable popup with 100% Overview upper support shifts cleanly in Row 2");
    assert.equal(out.tallNonShrink.inward, out.battery.inward);
    assert.ok(out.tallNonShrink.lateralShift < -200);
    cases++;
}

// 10. Top-left real eDP-1 modules (Launcher + Resources + ActiveWindow) & click-opened Tailscale (priority=1, intentWeight=1)
{
    const W = 1920, H = 1200, insets = { left: 10, right: 10, top: 46, bottom: 10 };
    const leftReqs = [
        mk("launcher", "top", W * 0.0064, 238, 182, 1, { W, H, insets, joinedEdge: "left" }),
        mk("resources", "top", W * 0.047, 390, 190, 2, { W, H, insets, joinedEdge: "left" }),
        mk("activeWindow", "top", W * 0.0986, 308, 120, 3, { W, H, insets, joinedEdge: "" }),
    ];
    const leftOut = arrange(leftReqs, W, H, insets, 18, [], 24);
    assert.equal(leftOut.resources.inward, 0);
    assert.ok(leftOut.launcher.inward > 0 && leftOut.launcher.lateralShift === 0);
    assert.ok(leftOut.activeWindow.inward > leftOut.launcher.inward && leftOut.activeWindow.lateralShift === 0);

    const clickReqs = [
        mk("tailscale", "top", W * 0.927, 404, 184, 1, { W, H, insets, joinedEdge: "right", priority: 1, intentWeight: 1 }),
        mk("battery", "top", W * 0.971, 332, 458, 2, { W, H, insets, joinedEdge: "right" }),
        mk("wifi", "top", W * 0.945, 288, 358, 3, { W, H, insets, joinedEdge: "right", maxLateralShift: hostShift(288) }),
    ];
    const clickOut = arrange(clickReqs, W, H, insets, 18, [], 24);
    assert.equal(clickOut.tailscale.inward, 0, "Click-opened explicit Tailscale holds Tier 0");
    assert.ok(clickOut.battery.inward > 0 && clickOut.battery.lateralShift === 0);
    assert.ok(clickOut.wifi.inward > clickOut.battery.inward && clickOut.wifi.lateralShift === 0);
    cases += 2;
}

console.log("PYRAMID_ALIGNMENT_JS_MATRIX_PASS cases=" + cases);
"""

    res = subprocess.run(["node"], input=harness, cwd=ROOT, capture_output=True, text=True)
    if res.returncode != 0 or "PYRAMID_ALIGNMENT_JS_MATRIX_PASS" not in res.stdout:
        sys.stderr.write(res.stdout + "\n" + res.stderr)
        raise SystemExit(1)
    print(res.stdout.strip())


QML_HARNESS = r'''//@ pragma ShellId alis-pyramid-tailscale-alignment-test
pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell
import qs
import qs.modules.abyss
import qs.modules.abyss.looks
import qs.modules.bar as Shared

ShellRoot {
    id: root
    property int checks: 0
    function check(cond, msg) {
        root.checks++
        if (!cond) throw new Error(msg)
    }
    function near(a, b, eps = 1.5) {
        return Math.abs(Number(a) - Number(b)) <= eps
    }

    AbyssSurfaceController {
        id: ctrl
        outputName: "TEST-PYRAMID-ALIGN"
        outputWidth: 1920
        outputHeight: 1200
        edgeInsets: ({ left: 10, top: 46, right: 10, bottom: 10 })
        fifoCloseStepMs: 25
        fifoWaitCapMs: 850
    }

    Item { id: dummyRec; implicitWidth: 200; implicitHeight: 30 }
    Item { id: dummyTailscale; implicitWidth: 376; implicitHeight: 156 }
    Item { id: dummyBattery; implicitWidth: 304; implicitHeight: 430 }
    Item { id: dummyWifi; implicitWidth: 260; implicitHeight: 330 }
    Item { id: dummyClock; implicitWidth: 640; implicitHeight: 312 }

    // 1. Recording at top-center (exact production policies: placementCanShiftLaterally: false)
    AbyssBodyHost {
        id: recordingHost
        width: 1920; height: 1200
        controller: ctrl
        outputName: "TEST-PYRAMID-ALIGN"
        identity: "recording"
        edge: "top"
        edgeInsets: ctrl.edgeInsets
        padding: 10
        span: 220; depth: 50
        along: (1920 - 220) / 2
        placementPriority: 1
        stackPolicy: "pyramid"
        pyramidAnchor: true
        placementCanResize: false
        placementCanShiftLaterally: false
        stableContentSize: true
        animatePresentation: false
        animatePlacementChanges: false
        externalProgress: 1
        embeddedItem: dummyRec
        open: true
    }

    // 2. Tailscale tray popup hosted via styledPopup0 (production maxLateralShift = 343px, joinedEdge = "right")
    AbyssBodyHost {
        id: tailscaleHost
        width: 1920; height: 1200
        controller: ctrl
        outputName: "TEST-PYRAMID-ALIGN"
        identity: "styledPopup0"
        edge: "top"
        joinedEdge: "right"
        edgeInsets: ctrl.edgeInsets
        padding: 14
        property real simDepth: 184
        property bool simExplicitOrFocused: false
        property bool _latchedExplicitIntent: false
        onSemanticOpenChanged: _latchedExplicitIntent = semanticOpen ? simExplicitOrFocused : false
        onSimExplicitOrFocusedChanged: if (semanticOpen && simExplicitOrFocused) _latchedExplicitIntent = true
        placementIntent: _latchedExplicitIntent ? "explicit" : "hover"
        placementPriority: _latchedExplicitIntent ? 1 : 0
        span: 404; depth: simDepth
        along: 1800 - 404 / 2
        stackPolicy: "pyramid"
        pyramidAnchor: true
        placementCanResize: false
        placementCanShiftLaterally: true
        maxLateralShift: Math.min(Math.max(240, Math.round(1920 * 0.24)), Math.max(160, Math.round(span * 0.85)))
        stableContentSize: true
        animatePresentation: false
        animatePlacementChanges: false
        singleExternalReveal: true
        embeddedItem: dummyTailscale
        property bool simOpen: false
        property bool simSemantic: false
        property real simProgress: 1
        open: simOpen
        semanticOpenOverride: simSemantic
        externalProgress: simProgress
    }

    // 3. Battery popup hosted via styledPopup1 (vacancyExpandHorizontal: true, joinedEdge = "right")
    AbyssBodyHost {
        id: batteryHost
        width: 1920; height: 1200
        controller: ctrl
        outputName: "TEST-PYRAMID-ALIGN"
        identity: "styledPopup1"
        edge: "top"
        joinedEdge: "right"
        edgeInsets: ctrl.edgeInsets
        padding: 14
        span: 332; depth: 458
        along: 1890 - 332 / 2
        stackPolicy: "pyramid"
        pyramidAnchor: true
        vacancyExpandHorizontal: true
        vacancyExpandVertical: true
        placementCanResize: false
        placementCanShiftLaterally: true
        maxLateralShift: Math.min(Math.max(240, Math.round(1920 * 0.24)), Math.max(160, Math.round(span * 0.85)))
        stableContentSize: true
        animatePresentation: false
        animatePlacementChanges: false
        singleExternalReveal: true
        embeddedItem: dummyBattery
        property bool simOpen: false
        property bool simSemantic: false
        property real simProgress: 1
        open: simOpen
        semanticOpenOverride: simSemantic
        externalProgress: simProgress
    }

    // 4. Wi-Fi generic popup hosted via popup (vacancyExpandHorizontal: true, joinedEdge = "right")
    AbyssBodyHost {
        id: wifiHost
        width: 1920; height: 1200
        controller: ctrl
        outputName: "TEST-PYRAMID-ALIGN"
        identity: "popup"
        edge: "top"
        joinedEdge: "right"
        edgeInsets: ctrl.edgeInsets
        padding: 14
        span: 288; depth: 358
        along: 1830 - 288 / 2
        stackPolicy: "pyramid"
        pyramidAnchor: true
        vacancyExpandHorizontal: true
        vacancyExpandVertical: true
        placementCanResize: false
        placementCanShiftLaterally: true
        stableContentSize: true
        animatePresentation: false
        animatePlacementChanges: false
        embeddedItem: dummyWifi
        property bool simOpen: false
        property bool simSemantic: false
        property real simProgress: 1
        open: simOpen
        semanticOpenOverride: simSemantic
        externalProgress: simProgress
    }

    // 5. Grazing Clock popup to verify Recording never shifts laterally
    AbyssBodyHost {
        id: grazingClockHost
        width: 1920; height: 1200
        controller: ctrl
        outputName: "TEST-PYRAMID-ALIGN"
        identity: "styledPopup2"
        edge: "top"
        edgeInsets: ctrl.edgeInsets
        padding: 14
        span: 668; depth: 340
        along: 1280 - 668 / 2
        stackPolicy: "pyramid"
        pyramidAnchor: true
        placementCanResize: false
        placementCanShiftLaterally: true
        stableContentSize: true
        animatePresentation: false
        animatePlacementChanges: false
        externalProgress: 1
        embeddedItem: dummyClock
        open: false
    }

    // 6. Real SysTrayMenu + StyledPopup host scene (click-opened pinned AND nested inside overflow AbyssBodyHost)
    FloatingWindow {
        id: realTrayWin
        visible: true
        implicitWidth: 1920; implicitHeight: 1200
        color: "#11161c"
        Item {
            id: realTrayScene
            anchors.fill: parent
            AbyssSurfaceController {
                id: realCtrl
                outputName: "TEST-REAL-TRAY"
                outputWidth: 1920
                outputHeight: 1200
                presentationItem: realTrayScene
                edgeInsets: ({ left: 10, top: 46, right: 10, bottom: 10 })
            }
            // Simulated top-right attached tray bar module anchor
            Item {
                id: fakeTrayModule
                property var liquidController: realCtrl
                property string kind: "tray"
                property string attachedEdge: "top"
                property string popupJoinedEdge: "right"
                property bool detached: false
                property rect inputRegion: Qt.rect(1760, 10, 60, 32)
                x: 1760; y: 10; width: 60; height: 32
                Item {
                    id: pinnedTailscaleAnchor
                    x: 4; y: 4; width: 22; height: 22
                }
                Shared.SysTrayMenu {
                    id: realPinnedMenu
                    anchorItem: pinnedTailscaleAnchor
                    openedByHover: false
                    customPopupUrl: Qt.resolvedUrl("DummyTailscale.qml")
                }
            }
            // Simulated parent overflow AbyssBodyHost (verifies nested overflow SysTrayMenu inherits joinedEdge & tray kind)
            Item { id: overflowContentDummy; implicitWidth: 140; implicitHeight: 80 }
            AbyssBodyHost {
                id: overflowParentHost
                anchors.fill: parent
                controller: realCtrl
                outputName: "TEST-REAL-TRAY"
                identity: "styledPopup0"
                readonly property string popupJoinedEdge: appliedJoinedEdge.length > 0 ? appliedJoinedEdge : joinedEdge
                readonly property bool detached: floatingPopup
                edge: "top"
                joinedEdge: "right"
                edgeInsets: realCtrl.edgeInsets
                padding: 14
                span: 168; depth: 108
                along: 1910 - 168
                stackPolicy: "pyramid"
                stableContentSize: true
                animatePresentation: false
                animatePlacementChanges: false
                embeddedItem: overflowContentDummy
                open: true
                Item {
                    id: nestedOverflowAnchor
                    parent: overflowParentHost.contentParent
                    x: 10; y: 10; width: 22; height: 22
                }
                Shared.SysTrayMenu {
                    id: realNestedMenu
                    anchorItem: nestedOverflowAnchor
                    openedByHover: false
                    customPopupUrl: Qt.resolvedUrl("DummyTailscale.qml")
                }
            }
            // Mirror production styledPopupHost binding for realPinnedMenu & realNestedMenu
            Repeater {
                id: realPopupHosts
                model: 2
                delegate: AbyssBodyHost {
                    id: rHost
                    required property int index
                    readonly property int slotIdx: index + 1
                    readonly property var popupEntry: realCtrl.popupSlots[slotIdx] ?? null
                    readonly property var hostedPopup: popupEntry?.popup ?? null
                    readonly property string presentationKind: {
                        const explicitKind = String(hostedPopup?.liquidPresentationKind ?? "")
                        return explicitKind.length > 0 ? explicitKind : (hostedPopup?._liquidAnchor?.kind ?? "popup")
                    }
                    identity: "styledPopup" + slotIdx
                    controller: realCtrl
                    anchors.fill: parent
                    outputName: "TEST-REAL-TRAY"
                    edge: hostedPopup?._attachmentEdge ?? "top"
                    joinedEdge: hostedPopup?._liquidAnchor?.popupJoinedEdge ?? ""
                    floatingPopup: Boolean(hostedPopup?._liquidAnchor?.detached)
                    stackPolicy: "pyramid"
                    singleExternalReveal: presentationKind === "tray" || presentationKind === "barContextMenu"
                    open: (hostedPopup?.presentationActive ?? false)
                        && ((hostedPopup?.requestedVisible ?? false)
                            || (((hostedPopup?.hoverActivates ?? false) || (hostedPopup?.fifoAutoClosable ?? false) || floatingPopup)
                                && (hostedPopup?._lingerVisible ?? false))
                            || (singleExternalReveal && (hostedPopup?._lingerVisible ?? false)))
                    semanticOpenOverride: hostedPopup?.liquidSemanticVisible ?? false
                    externalProgress: hostedPopup?.revealProgress ?? 0
                    embeddedItem: hostedPopup?.contentItem ?? null
                    edgeInsets: realCtrl.edgeInsets
                    padding: 14
                    span: (embeddedItem?.implicitWidth ?? 1) + padding * 2
                    depth: (embeddedItem?.implicitHeight ?? 1) + padding * 2
                    along: 1910 - span
                    readonly property rect sourceRectCheck: {
                        const source = hostedPopup?._liquidAnchor
                        const region = source?.inputRegion
                            ?? (source?.inputBounds && source.inputBounds.width > 0 && source.inputBounds.height > 0
                                ? source.inputBounds : null)
                        const hasRegion = region && region.width > 0 && region.height > 0
                        const isBodyHostAnchor = source?.inputBounds !== undefined && source?.inputRegion === undefined
                        const bx = hasRegion ? region.x : (isBodyHostAnchor ? 0 : Number(source?.x ?? 0))
                        const by = hasRegion ? region.y : (isBodyHostAnchor ? 0 : Number(source?.y ?? 0))
                        const bw = hasRegion ? region.width : (isBodyHostAnchor ? 0 : Number(source?.width ?? 0))
                        const bh = hasRegion ? region.height : (isBodyHostAnchor ? 0 : Number(source?.height ?? 0))
                        return Qt.rect(bx, by, bw, bh)
                    }
                    Component.onCompleted: realCtrl.registerPopupHost(slotIdx, rHost)
                    Component.onDestruction: realCtrl.unregisterPopupHost(slotIdx, rHost)
                }
            }
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true
        function run(): void {
            try {
                // Step 1: Recording open, then Tailscale opens at top-right (00:03 in video)
                tailscaleHost.simOpen = true
                tailscaleHost.simSemantic = true
                tailscaleHost.simProgress = 1
                tryVerify(() => recordingHost.placementVisible && tailscaleHost.placementVisible, 2000)
                root.check(root.near(tailscaleHost.placement.inward, 0), "Tailscale alone starts at inward=0")
                root.check(root.near(tailscaleHost.placement.along, 1506), "Tailscale starts at right corner along=1506, got " + tailscaleHost.placement.along)
                ctrl.noteHoverSurfaceActive("styledPopup0", true)

                // Step 2: Battery + Wi-Fi open at top-right (00:06-00:07 in video)
                batteryHost.simOpen = true
                batteryHost.simSemantic = true
                batteryHost.simProgress = 1
                wifiHost.simOpen = true
                wifiHost.simSemantic = true
                wifiHost.simProgress = 1
                ctrl.noteHoverSurfaceActive("popup", true)
                ctrl.noteHoverSurfaceActive("styledPopup1", true)

                tryVerify(() => batteryHost.placementVisible && wifiHost.placementVisible && tailscaleHost.placementVisible
                    && tailscaleHost.placement.inward > 500, 2000)

                // Verify exact Pyramid alignment (NO sideways push of Tailscale!)
                root.check(root.near(recordingHost.placement.inward, 0) && root.near(recordingHost.placement.lateralShift, 0),
                    "Recording stays undisturbed at top-center")
                root.check(root.near(batteryHost.placement.inward, 0) && root.near(batteryHost.placement.lateralShift, 0),
                    "Battery owns tier 0 at inward=0")
                root.check(wifiHost.placement.inward > 400 && root.near(wifiHost.placement.lateralShift, 0),
                    "Wi-Fi stacks cleanly in tier 1 under Battery")
                root.check(tailscaleHost.placement.inward > wifiHost.placement.inward + 200
                        && root.near(tailscaleHost.placement.lateralShift, 0),
                    "Tailscale stacks cleanly in tier 2 under Wi-Fi with zero lateralShift (got inward="
                        + tailscaleHost.placement.inward + ", shift=" + tailscaleHost.placement.lateralShift + ")")
                root.check(root.near(batteryHost.placement.along, 1506) && root.near(batteryHost.placement.span, 404),
                    "Battery auto-expands left flush with Tailscale (along=" + batteryHost.placement.along + ", span=" + batteryHost.placement.span + ")")
                root.check(root.near(wifiHost.placement.along, 1506) && root.near(wifiHost.placement.span, 404),
                    "Wi-Fi auto-expands left flush with Tailscale (along=" + wifiHost.placement.along + ", span=" + wifiHost.placement.span + ")")
                root.check(root.near(tailscaleHost.placement.along, 1506) && root.near(tailscaleHost.placement.span, 404),
                    "Tailscale keeps right-corner flush alignment (along=" + tailscaleHost.placement.along + ")")

                // Verify PyramidCoordinator lower peers for smooth contour collapse
                const tsLower = ctrl.pyramidCoordinator._lowerPeer(
                    "styledPopup0", ctrl.participants["styledPopup0"].placementRequest, tailscaleHost.placement)
                const wifiLower = ctrl.pyramidCoordinator._lowerPeer(
                    "popup", ctrl.participants["popup"].placementRequest, wifiHost.placement)
                root.check(tsLower !== null && tsLower.identity === "popup",
                    "Tailscale lower Pyramid peer must be Wi-Fi (popup), got " + (tsLower ? tsLower.identity : "null"))
                root.check(wifiLower !== null && wifiLower.identity === "styledPopup1",
                    "Wi-Fi lower Pyramid peer must be Battery (styledPopup1), got " + (wifiLower ? wifiLower.identity : "null"))

                // Step 2b: Dynamic resize mid-Pyramid (Tailscale expands 184 -> 360 -> 184 while Battery + Wi-Fi open)
                tailscaleHost.simDepth = 360
                tryVerify(() => tailscaleHost.placementVisible && wifiHost.placementVisible
                    && tailscaleHost.placement.inward < wifiHost.placement.inward, 2000)
                root.check(root.near(batteryHost.placement.inward, 0) && root.near(batteryHost.placement.lateralShift, 0),
                    "Dynamic resize: Battery remains Tier 0")
                root.check(tailscaleHost.placement.inward > 400 && tailscaleHost.placement.inward < wifiHost.placement.inward
                        && root.near(tailscaleHost.placement.lateralShift, 0),
                    "Dynamic resize: Expanded Tailscale cleanly swaps into Tier 1 with zero lateralShift")
                root.check(wifiHost.placement.inward > tailscaleHost.placement.inward && root.near(wifiHost.placement.lateralShift, 0),
                    "Dynamic resize: Wi-Fi cleanly drops to Tier 2 with zero lateralShift")
                root.check(root.near(batteryHost.placement.along, 1506) && root.near(batteryHost.placement.span, 404),
                    "Dynamic resize: Battery stays flush-aligned left with expanded Tailscale")
                // Shrink back to 184 -> restores Battery -> Wi-Fi -> Tailscale
                tailscaleHost.simDepth = 184
                tryVerify(() => tailscaleHost.placement.inward > wifiHost.placement.inward, 2000)
                root.check(root.near(tailscaleHost.placement.lateralShift, 0), "Dynamic shrink back keeps zero lateralShift")

                // Step 2c: Hover-to-explicit promotion mid-session (e.g. clicking into Tailscale search box)
                tailscaleHost.simExplicitOrFocused = true
                tryVerify(() => root.near(tailscaleHost.placement.inward, 0) && batteryHost.placement.inward > 100, 2000)
                root.check(tailscaleHost._latchedExplicitIntent === true,
                    "Hover-opened popup upgrades _latchedExplicitIntent when focused/explicit")
                root.check(root.near(tailscaleHost.placement.inward, 0) && root.near(tailscaleHost.placement.lateralShift, 0),
                    "Promoted explicit Tailscale moves cleanly to Tier 0")
                root.check(batteryHost.placement.inward > 0 && wifiHost.placement.inward > batteryHost.placement.inward
                        && root.near(batteryHost.placement.lateralShift, 0) && root.near(wifiHost.placement.lateralShift, 0),
                    "Battery and Wi-Fi stack cleanly in Tiers 1-2 beneath explicit Tailscale")
                // Reset back to hover intent before cascade close test
                tailscaleHost.simExplicitOrFocused = false
                tailscaleHost._latchedExplicitIntent = false
                tryVerify(() => root.near(batteryHost.placement.inward, 0) && tailscaleHost.placement.inward > wifiHost.placement.inward, 2000)

                // Step 3: Verify Pyramid Cascade Close order (Tailscale -> Wi-Fi -> Battery)
                const closedOrder = []
                ctrl.noteHoverSurfaceLeave("styledPopup0", true)
                ctrl.noteHoverSurfaceLeave("popup", true)
                ctrl.noteHoverSurfaceLeave("styledPopup1", true)
                // Request closes in reverse (base-first) order to prove Pyramid outer-tip-first sorting overrides it
                ctrl.requestHoverSurfaceClose("styledPopup1", () => {
                    closedOrder.push("battery")
                    batteryHost.simSemantic = false
                    batteryHost.simProgress = 0
                    batteryHost.simOpen = false
                })
                ctrl.requestHoverSurfaceClose("popup", () => {
                    closedOrder.push("wifi")
                    wifiHost.simSemantic = false
                    wifiHost.simProgress = 0
                    wifiHost.simOpen = false
                })
                ctrl.requestHoverSurfaceClose("styledPopup0", () => {
                    closedOrder.push("tailscale")
                    tailscaleHost.simSemantic = false
                    tailscaleHost.simProgress = 0
                    tailscaleHost.simOpen = false
                })
                tryVerify(() => closedOrder.length === 3, 2500)
                root.check(closedOrder[0] === "tailscale" && closedOrder[1] === "wifi" && closedOrder[2] === "battery",
                    "Pyramid cascade close must drain outer tip first: got " + JSON.stringify(closedOrder))

                // Step 4: Grazing Clock popup near Recording at top-center -> Recording must stack inward, NOT shift laterally
                grazingClockHost.open = true
                tryVerify(() => grazingClockHost.placementVisible && recordingHost.placement.inward > 200, 2000)
                root.check(root.near(recordingHost.placement.along, (1920 - 220) / 2),
                    "Recording keeps exact centered along under grazing Clock (got " + recordingHost.placement.along + ")")
                root.check(root.near(recordingHost.placement.lateralShift, 0),
                    "Recording lateralShift stays 0 under grazing Clock")
                grazingClockHost.open = false
                tryVerify(() => root.near(recordingHost.placement.inward, 0), 2000)

                // Step 5: Real SysTrayMenu + StyledPopup mount (click-opened pinned AND nested inside overflow AbyssBodyHost)
                tryVerify(() => overflowParentHost.placementVisible && overflowParentHost.inputBounds.width > 0, 2000)
                // Reserve slot 0 for overflowParentHost in realCtrl so realPinnedMenu & realNestedMenu take slots 1 & 2
                realCtrl.popupSlots = [{ popup: null, home: null, order: 0 }, null, null, null, null, null]
                realPinnedMenu.open()
                tryVerify(() => realPopupHosts.itemAt(0)?.hostedPopup !== null
                    && realPopupHosts.itemAt(0)?.placementVisible
                    && realPopupHosts.itemAt(0)?.progress > 0.95, 2500)
                const pinnedHost = realPopupHosts.itemAt(0)
                root.check(pinnedHost.presentationKind === "tray",
                    "Real pinned SysTrayMenu keeps presentationKind=tray, got " + pinnedHost.presentationKind)
                root.check(pinnedHost.joinedEdge === "right",
                    "Real pinned SysTrayMenu inherits joinedEdge=right, got " + pinnedHost.joinedEdge)
                root.check(pinnedHost.singleExternalReveal === true,
                    "Real pinned SysTrayMenu enables singleExternalReveal")
                // Click-close real pinned menu: verify it enters pyramidClosing and keeps open=true during _lingerVisible retract
                realPinnedMenu.close()
                wait(40)
                root.check(pinnedHost.open === true && pinnedHost.pyramidClosing === true && pinnedHost.progress > 0.01,
                    "Real click-closed SysTrayMenu stays open during _lingerVisible retract (open=" + pinnedHost.open
                        + ", closing=" + pinnedHost.pyramidClosing + ", progress=" + pinnedHost.progress + ")")
                tryVerify(() => !pinnedHost.visualResident && !pinnedHost.pyramidClosing, 2500)

                // Now open real nested SysTrayMenu inside overflowParentHost (unpinned tray item!)
                realNestedMenu.open()
                tryVerify(() => realPopupHosts.itemAt(0)?.hostedPopup !== null
                    && realPopupHosts.itemAt(0)?.placementVisible
                    && realPopupHosts.itemAt(0)?.progress > 0.95, 2500)
                const nestedHost = realPopupHosts.itemAt(0)
                root.check(nestedHost.presentationKind === "tray",
                    "Real nested overflow SysTrayMenu keeps presentationKind=tray, got " + nestedHost.presentationKind)
                root.check(nestedHost.joinedEdge === "right",
                    "Real nested overflow SysTrayMenu inherits parent overflow joinedEdge=right, got " + nestedHost.joinedEdge)
                root.check(nestedHost.sourceRectCheck.width > 0 && nestedHost.sourceRectCheck.width < 400,
                    "Real nested overflow SysTrayMenu uses bounded parent inputBounds instead of fullscreen 1920px, got " + nestedHost.sourceRectCheck.width)
                realNestedMenu.close()
                tryVerify(() => !nestedHost.visualResident, 2500)

                console.info("PYRAMID_ALIGNMENT_RUNTIME_PASS checks=" + root.checks)
                Qt.quit()
            } catch (err) {
                console.error("PYRAMID_ALIGNMENT_RUNTIME_FAIL:", err)
                Qt.exit(1)
            }
        }
    }

    Timer { interval: 60; running: true; repeat: false; onTriggered: tc.run() }
}
'''


def run_qml_runtime() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable")
        return
    with tempfile.TemporaryDirectory(prefix="alis-pyramid-align-rt-") as tmp:
        folder = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "DummyTailscale.qml").write_text(
            "import QtQuick\nItem { implicitWidth: 376; implicitHeight: 156 }\n",
            encoding="utf-8",
        )
        (folder / "shell.qml").write_text(QML_HARNESS, encoding="utf-8")
        with private_wayland(folder, capture_focus=False) as env:
            if env is None:
                print("SKIP: private Wayland unavailable")
                return
            cfg = Path(env["XDG_CONFIG_HOME"]) / "alis"
            cfg.mkdir(parents=True, exist_ok=True)
            data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            data["panelFamily"] = "abyss"
            data["abyss"]["companion"]["enabled"] = False
            data["shellUpdates"]["enabled"] = False
            (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")
            res = run_qs(folder, env, timeout=40)
            out = (res.stdout or "") + "\n" + (res.stderr or "")
            if (
                res.returncode != 0
                or "PYRAMID_ALIGNMENT_RUNTIME_PASS" not in out
                or re.search(
                    r"PYRAMID_ALIGNMENT_RUNTIME_FAIL|ReferenceError:|TypeError:|Binding loop|Unable to assign|is not a type",
                    out,
                )
            ):
                sys.stderr.write(out)
                raise SystemExit(1)
            for line in out.splitlines():
                if "PYRAMID_ALIGNMENT_RUNTIME_PASS" in line:
                    print(line.strip())


def main() -> int:
    check_source_contracts()
    run_js_matrix()
    run_qml_runtime()
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
