#!/usr/bin/env python3
"""Silent regression test: large overlays (Files, Nexus, SR, Local Music, Exercises Tracker, Dashboard, Settings) yield space to Brightness/Volume OSD."""
from __future__ import annotations

import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]


def test_source_contracts() -> None:
    perimeter = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    osd_block = perimeter.split("id: osd\n", 1)[1].split("AbyssRecordingBody {", 1)[0]
    assert "readonly property bool _largeOverlayResident:" in osd_block
    for body in (
        "nexusBody.visualResident",
        "filesBody.visualResident",
        "spacedRepetitionBody.visualResident",
        "localMusicBody.visualResident",
        "exercisesTrackerBody.visualResident",
        "dashboardBody.visualResident",
        "settings.visualResident",
    ):
        assert body in osd_block, f"OSD _largeOverlayResident missing {body}"
    assert "placementPriority: osd._largeOverlayResident ? 3.5 : 0" in osd_block
    assert 'placementIntent: osd._largeOverlayResident ? "explicit" : "hover"' in osd_block
    osd_content = (ROOT / "modules/abyss/content/AbyssOsdContent.qml").read_text(encoding="utf-8")
    assert "readonly property bool verticalEdge:" in osd_content
    assert "id: indicatorColumn" in osd_content and "visible: root.verticalEdge" in osd_content
    print("OSD_OVERLAY_YIELD_SOURCE_PASS")


def test_allocator_matrix() -> None:
    program = (
        (ROOT / "modules/abyss/looks/AbyssGeometry.js").read_text(encoding="utf-8")
        + "\n"
        + (ROOT / "modules/abyss/looks/AbyssBodyPlacement.js").read_text(encoding="utf-8")
    ).replace(".pragma library", "") + r"""
const assert = require('node:assert/strict');

function overlap(a, b, gap = 0) {
    return a.x < b.x + b.width + gap && a.x + a.width + gap > b.x
        && a.y < b.y + b.height + gap && a.y + a.height + gap > b.y;
}

function makeOverlay(id, w, h, insets, spanRatio, depthRatio, minSpanFloor, minDepthFloor, spanMax, depthMax, minSpanRatio = 0.52, padding = 20) {
    const edge = 'bottom';
    const span = Math.min(spanMax, Math.max(900, w * spanRatio));
    const depth = Math.min(depthMax, Math.max(660, h * depthRatio));
    const minSpan = Math.min(span, Math.max(minSpanFloor, Math.round(w * minSpanRatio)));
    const minDepth = Math.min(depth, Math.max(minDepthFloor, Math.round(h * 0.6)));
    const along = (w - span) / 2;
    const record = panel(w, h, insets, edge, along, span, depth, 1, padding, [], true);
    return {
        id, open: true, order: 1, priority: 3, intentWeight: 2, intent: 'overlay',
        padding, allowInward: true, allowLateralShift: true, allowPerpendicularShift: true,
        maxLateralShift: Math.min(360, Math.max(120, span * 0.6)),
        cooperativeShrink: true, cooperativePeer: false,
        stackPolicy: '', preserveAspect: false,
        minSpan, minDepth, edgeInsets: insets, record
    };
}

function makeOsd(edge, w, h, insets, desiredW, desiredH, priority, intentWeight, intent) {
    const padding = 12;
    const horizontal = edge === 'top' || edge === 'bottom';
    const span = (horizontal ? desiredW : desiredH) + padding * 2;
    const depth = (horizontal ? desiredH : desiredW) + padding * 2;
    const along = ((horizontal ? w : h) - span) / 2;
    const record = panel(w, h, insets, edge, along, span, depth, 1, padding, [], false);
    return {
        id: 'osd', open: true, order: 2, priority, intentWeight, intent,
        padding, allowInward: true, allowLateralShift: true,
        maxLateralShift: Math.min(240, Math.max(120, span * 0.6)),
        stackPolicy: 'pyramid', stackProximity: 24,
        minSpan: span, minDepth: depth, edgeInsets: insets, record
    };
}

// Negative control: old priority=0 OSD gets evicted by Files/Nexus on 1920x1080 (realistic 60px OSD) and 1536x864 / 1366x768
{
    const insets = { left: 10, right: 10, top: 40, bottom: 10 };
    const files1080 = makeOverlay('files', 1920, 1080, insets, 0.90, 0.90, 760, 520, 1680, 1080, 0.52, 14);
    const oldOsd1080 = makeOsd('top', 1920, 1080, insets, 260, 62, 0, 0, 'hover');
    const bad1080 = arrange([files1080, oldOsd1080], 1920, 1080, insets);
    assert.equal(bad1080.osd.visible, false, 'negative control (1920x1080, 62px OSD) must reproduce pre-fix OSD eviction');

    const nexusHidpi = makeOverlay('nexus', 1536, 864, insets, 0.90, 0.90, 760, 520, 1680, 1080, 0.52, 20);
    const oldOsdHidpi = makeOsd('top', 1536, 864, insets, 260, 62, 0, 0, 'hover');
    const badHidpi = arrange([nexusHidpi, oldOsdHidpi], 1536, 864, insets);
    assert.equal(badHidpi.osd.visible, false, 'negative control (1536x864 HiDPI, padding=20) must reproduce pre-fix OSD eviction');
}

const overlays = [
    ['files', 0.90, 0.90, 760, 520, 1680, 1080, 0.52],
    ['nexus', 0.90, 0.90, 760, 520, 1680, 1080, 0.52],
    ['spacedRepetition', 0.88, 0.86, 720, 520, 1560, 1020, 0.52],
    ['localMusic', 0.88, 0.86, 720, 520, 1560, 1020, 0.52],
    ['exercisesTracker', 0.90, 0.88, 760, 540, 1640, 1060, 0.54],
];

const viewports = [
    [1280, 720],
    [1366, 768],
    [1536, 864],
    [1920, 1080],
    [2560, 1440],
];

let checks = 0;
for (const [w, h] of viewports) {
    for (const osdEdge of ['top', 'bottom', 'left', 'right']) {
        const insets = {
            top: osdEdge === 'top' ? 40 : 10,
            bottom: osdEdge === 'bottom' ? 40 : 10,
            left: osdEdge === 'left' ? 48 : 10,
            right: osdEdge === 'right' ? 48 : 10,
        };
        const osdVariants = (osdEdge === 'left' || osdEdge === 'right')
            ? [[260, 62, 'single'], [260, 132, 'dual-stacked']]
            : [[260, 62, 'single'], [530, 62, 'dual-vol-bright']];
        for (const [desiredW, desiredH, modeLabel] of osdVariants) {
            for (const ovSpec of overlays) {
                const ov = makeOverlay(ovSpec[0], w, h, insets, ovSpec[1], ovSpec[2], ovSpec[3], ovSpec[4], ovSpec[5], ovSpec[6], ovSpec[7], 20);
                const osd = makeOsd(osdEdge, w, h, insets, desiredW, desiredH, 3.5, 1, 'explicit');
                const res = arrange([ov, osd], w, h, insets);
                const label = `${ovSpec[0]} ${w}x${h} osd=${osdEdge} ${modeLabel}`;
                assert.equal(res.osd.visible, true, `${label}: OSD must stay visible`);
                assert.equal(res.osd.inward, 0, `${label}: OSD must anchor directly at physical edge`);
                assert.equal(res.osd.shrunk, false, `${label}: OSD must keep full readable size`);
                assert.equal(res[ovSpec[0]].visible, true, `${label}: overlay must yield instead of being evicted`);
                assert.equal(overlap(res.osd.content, res[ovSpec[0]].content, 23.9), false, `${label}: zero overlap + 24px gap`);

                // Also verify real AbyssGeometry.placedPanel() rendering geometry (must not clamp back onto OSD!)
                const ovPl = res[ovSpec[0]];
                const osdPl = res.osd;
                const ovRec = placedPanel(w, h, insets, 'bottom', ov.record.along, ov.record.span, ov.record.depth, 1, 20, [], true, ovPl);
                const osdRec = placedPanel(w, h, insets, osdEdge, osd.record.along, osd.record.span, osd.record.depth, 1, 12, [], false, osdPl);
                assert.equal(overlap(osdRec.content, ovRec.content, 23.9), false, `${label}: placedPanel() content must not overlap OSD (${JSON.stringify(osdRec.content)} vs ${JSON.stringify(ovRec.content)})`);

                // Closing OSD must immediately restore full overlay geometry
                const closed = arrange([ov, { ...osd, open: false }], w, h, insets);
                assert.equal(closed[ovSpec[0]].visible, true, `${label}: overlay visible after OSD closes`);
                assert.equal(closed[ovSpec[0]].shrunk, false, `${label}: overlay restores full size after OSD closes`);
                assert.equal(closed[ovSpec[0]].inward, 0, `${label}: overlay restores inward=0 after OSD closes`);
                checks++;
            }
        }
    }
}
console.log(`OSD_OVERLAY_YIELD_ALLOCATOR_PASS cases=${checks}`);
"""
    res = subprocess.run(["node", "-"], input=program, capture_output=True, text=True)
    if res.returncode != 0:
        sys.stderr.write(res.stdout + "\n" + res.stderr)
        raise SystemExit(res.returncode)
    print(res.stdout.strip())


def test_qml_runtime() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable")
        return
    with tempfile.TemporaryDirectory(prefix="alis-osd-yield-qml-") as tmp:
        folder = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "defaults", "translations"):
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(
            r'''//@ pragma ShellId alis-osd-overlay-yield-test
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs.modules.abyss
import qs.modules.abyss.looks

ShellRoot {
    id: root
    AbyssSurfaceController {
        id: ctrl
        outputName: "TEST-OSD"
        outputWidth: 1366
        outputHeight: 768
        edgeInsets: ({ left: 48, top: 40, right: 48, bottom: 40 })
    }
    Item { id: dummyOverlay; implicitWidth: 100; implicitHeight: 100 }
    Item { id: dummyOsd; implicitWidth: 260; implicitHeight: 48 }

    property string activeId: "files"
    property bool overlayOpen: true
    property bool osdOpen: false
    property string osdEdge: "top"

    AbyssBodyHost {
        id: overlayHost
        controller: ctrl
        outputName: "TEST-OSD"
        identity: root.activeId
        edge: "bottom"
        edgeInsets: ctrl.edgeInsets
        open: root.overlayOpen
        largeSurface: true
        cooperativeShrink: true
        placementIntent: "overlay"
        placementCanShiftPerpendicular: true
        minimumSpan: Math.min(span, 760)
        minimumDepth: Math.min(depth, 540)
        span: 1230
        along: (1366 - 1230) / 2
        depth: 690
        width: 1366; height: 768
        animatePresentation: false
        animatePlacementChanges: false
        embeddedItem: dummyOverlay
    }

    AbyssBodyHost {
        id: osdHost
        width: 1366; height: 768
        controller: ctrl
        outputName: "TEST-OSD"
        identity: "osd"
        stackPolicy: "pyramid"
        externalProgress: 1
        edge: root.osdEdge
        edgeInsets: ctrl.edgeInsets
        open: root.osdOpen
        placementPriority: overlayHost.visualResident ? 3.5 : 0
        placementPriorityResolver: () => overlayHost.visualResident ? 3.5 : 0
        placementIntent: overlayHost.visualResident ? "explicit" : "hover"
        padding: 12
        span: (root.osdEdge === "top" || root.osdEdge === "bottom") ? 284 : 86
        along: ((root.osdEdge === "top" || root.osdEdge === "bottom") ? (1366 - 284) : (768 - 86)) / 2
        depth: (root.osdEdge === "top" || root.osdEdge === "bottom") ? 86 : 284
        animatePresentation: false
        animatePlacementChanges: false
        embeddedItem: dummyOsd
    }

    TestCase {
        id: tc
        when: false
        optional: true
        function rectsOverlap(a, b, gap): bool {
            return a.x < b.x + b.width + gap && a.x + a.width + gap > b.x
                && a.y < b.y + b.height + gap && a.y + a.height + gap > b.y
        }
        function run(): void {
            try {
                let checked = 0
                for (const id of ["files", "nexus", "spacedRepetition", "localMusic", "exercisesTracker"]) {
                    root.overlayOpen = false
                    root.osdOpen = false
                    wait(20)
                    root.activeId = id
                    root.overlayOpen = true
                    tryVerify(() => overlayHost.placementVisible && !overlayHost.placement.shrunk, 2000)

                    for (const edge of ["top", "bottom", "left", "right"]) {
                        root.osdEdge = edge
                        root.osdOpen = true
                        tryVerify(() => osdHost.placementVisible && overlayHost.placementVisible, 2000)
                        if (osdHost.placement.inward !== 0)
                            throw new Error(id + "/" + edge + " OSD inward != 0")
                        if (edge === "top" && !(overlayHost.placement.depth < 690))
                            throw new Error(id + "/top overlay did not yield depth: " + overlayHost.placement.depth)
                        if (edge === "bottom" && !(overlayHost.placement.inward > 0))
                            throw new Error(id + "/bottom overlay did not stack above bottom OSD")
                        const oc = osdHost.record.content
                        const vc = overlayHost.record.content
                        if (rectsOverlap(oc, vc, 17.5))
                            throw new Error(id + "/" + edge + " real record.content overlaps OSD: " + JSON.stringify(oc) + " vs " + JSON.stringify(vc))
                        checked++
                        root.osdOpen = false
                        tryVerify(() => !osdHost.visualResident && !overlayHost.placement.shrunk && overlayHost.placement.inward === 0, 2000)
                    }
                }
                console.info("OSD_OVERLAY_YIELD_RUNTIME_PASS checks=" + checked)
                Qt.quit()
            } catch (err) {
                console.error("OSD_OVERLAY_YIELD_RUNTIME_FAIL:", err)
                Qt.exit(1)
            }
        }
    }
    Timer { interval: 80; running: true; repeat: false; onTriggered: tc.run() }
}
''',
            encoding="utf-8",
        )
        env = os.environ.copy()
        env.pop("WAYLAND_DISPLAY", None)
        env.pop("DISPLAY", None)
        env["QT_QPA_PLATFORM"] = "offscreen"
        res = subprocess.run(
            ["qs", "-p", str(folder), "--no-color"],
            env=env,
            capture_output=True,
            text=True,
            timeout=30,
        )
        out = res.stdout + "\n" + res.stderr
        if res.returncode != 0 or "OSD_OVERLAY_YIELD_RUNTIME_PASS" not in out:
            sys.stderr.write(out)
            raise SystemExit(1)
        for line in out.splitlines():
            if "OSD_OVERLAY_YIELD_RUNTIME_PASS" in line:
                print(line.strip())


if __name__ == "__main__":
    test_source_contracts()
    test_allocator_matrix()
    test_qml_runtime()
