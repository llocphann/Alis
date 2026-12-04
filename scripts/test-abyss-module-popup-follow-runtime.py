#!/usr/bin/env python3
"""Silent QML runtime & source contract test: Abyss module popups always follow their owning module."""
from __future__ import annotations

import json
import os
from pathlib import Path
import re
import shutil
import sys
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]

CANDIDATE_OUTPUTS = ["Virtual-0", "Virtual-1", "winit", "WL-1", "headless-1", ""]


def check_source_contracts() -> None:
    presenter_src = (ROOT / "modules/abyss/AbyssGenericPopupPresenter.qml").read_text(encoding="utf-8")
    perimeter_src = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    style_src = (ROOT / "modules/abyss/settings/AbyssStyleSettings.qml").read_text(encoding="utf-8")

    assert "function followsSourceModule(kind): bool" in presenter_src, "missing followsSourceModule helper"
    for required_kind in (
        '"dockAppMenu"',
        '"wifi"',
        '"bluetooth"',
        '"utilities"',
        '"clock"',
        '"calendar"',
        '"resources"',
        '"battery"',
        '"media"',
        '"weather"',
        '"workspaces"',
        '"tray"',
        '"audio"',
        '"launcher"',
        '"timer"',
        '"shellUpdate"',
        '"taskbar"',
        '"notesTimers"',
        '"notificationActivity"',
    ):
        assert required_kind in presenter_src, f"followsSourceModule missing {required_kind}"

    for token in (
        "function popupModuleKind(kind): string",
        "readonly property var requestedSourceModule:",
        "readonly property bool followModuleAnchor:",
    ):
        assert token in perimeter_src, f"AbyssPerimeter.qml missing {token}"

    pos_block_match = re.search(r"AbyssPositionSettings\s*\{(.*?)\}", style_src, re.DOTALL)
    assert pos_block_match, "AbyssStyleSettings.qml missing AbyssPositionSettings block"
    pos_block = pos_block_match.group(1)
    assert "allowedKinds:" in pos_block, "AbyssStyleSettings.qml must restrict allowedKinds on AbyssPositionSettings"
    for forbidden_kind in (
        '"popup"',
        '"wifi"',
        '"utilities"',
        '"clock"',
        '"battery"',
        '"resources"',
        '"media"',
        '"weather"',
        '"workspaces"',
        '"tray"',
        '"launcher"',
    ):
        assert forbidden_kind not in pos_block, (
            f"AbyssStyleSettings.qml Popups & OSD allowedKinds must exclude module-owned {forbidden_kind}"
        )
    print("ABYSS_MODULE_POPUP_FOLLOW_CONTRACT_PASS")


QML_HARNESS = r'''//@ pragma ShellId alis-module-popup-follow-runtime-test
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss

ShellRoot {
    id: root
    property int phase: 0
    property int ticksInPhase: 0
    property int checks: 0
    property bool finished: false
    readonly property var outputNames: ["Virtual-0", "Virtual-1", "winit", "WL-1", "headless-1", ""]

    Item { id: testLeaseOwner }

    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.shellEntryReady = true
        GlobalStates.deferredPanelsReady = true
    }

    AbyssPerimeter { id: perim }

    function fail(msg) {
        if (root.finished) return
        root.finished = true
        console.error("ABYSS_MODULE_POPUP_FOLLOW_FAIL:", msg)
        Qt.quit()
    }

    function check(cond, msg) {
        root.checks++
        if (!cond) {
            fail(msg)
            return false
        }
        return true
    }

    function findChild(item, pred) {
        if (!item) return null
        if (pred(item)) return item
        const kids = item.children ?? []
        for (let i = 0; i < kids.length; ++i) {
            const match = findChild(kids[i], pred)
            if (match) return match
        }
        return null
    }

    function setTrayPlacement(edgeName, pos, joinCornerFlag, detachedFlag) {
        const base = [
            { id: "distroIcon", kind: "distroIcon", edge: "left", position: 0.012, enabled: true, alignment: "start", joinCorner: true },
            { id: "resources", kind: "resources", edge: "left", position: 0.16, enabled: true, alignment: "free", joinCorner: true },
            { id: "clock", kind: "clock", edge: "left", position: 0.418, enabled: true, alignment: "free", joinCorner: false },
            { id: "utilButtons", kind: "utilButtons", edge: "left", position: 0.562, enabled: true, alignment: "free", joinCorner: false },
            { id: "tray", kind: "tray", edge: edgeName, position: pos, enabled: true, alignment: "free", joinCorner: joinCornerFlag, detached: detachedFlag },
            { id: "battery", kind: "battery", edge: "left", position: 0.997, enabled: true, alignment: "end", joinCorner: true }
        ]
        const layouts = root.outputNames.filter(n => n.length > 0).map(out => ({
            outputName: out,
            size: 1,
            gap: 8,
            edgeSizes: { top: 1, right: 1, bottom: 1, left: 1 },
            edgeThicknesses: { top: -1, right: -1, bottom: -1, left: -1 },
            edgeWidthAffectsModules: { top: false, right: false, bottom: true, left: true },
            edgeJoinModules: { top: true, right: false, bottom: false, left: true },
            singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" },
            placements: base.map(p => Object.assign({}, p))
        }))
        Config.setNestedValue("abyss.modules.outputLayouts", layouts)
    }

    function advance(nextPhase) {
        root.phase = nextPhase
        root.ticksInPhase = 0
    }

    Timer {
        interval: 80
        running: !root.finished
        repeat: true
        onTriggered: {
            if (root.finished) return
            root.ticksInPhase++
            if (root.ticksInPhase > 80) {
                root.fail("Timeout waiting in phase=" + root.phase)
                return
            }

            const host = perim.outputHosts && perim.outputHosts.length > 0 ? perim.outputHosts[0] : null
            if (!host || !host.nativeFieldReady) return
            const bar = host.widthModuleLayer
            const sceneRoot = bar ? bar.parent : null
            const popup = root.findChild(sceneRoot, c => typeof c.followsSourceModule === "function" && typeof c.latch === "function")
            const popupBody = root.findChild(popup, c => c.identity === "popup")
            const osdHost = root.findChild(sceneRoot, c => c.identity === "osd")
            if (!bar || !popup || !popupBody || !osdHost) return

            const mTray = bar.itemForId("tray")
            const mUtil = bar.itemForId("utilButtons")
            const mClock = bar.itemForId("clock")
            const mBattery = bar.itemForId("battery")
            const mDistro = bar.itemForId("distroIcon")

            function findStyledHostFor(styledPopup) {
                return root.findChild(sceneRoot, c => String(c.identity ?? "").startsWith("styledPopup") && c.hostedPopup === styledPopup)
            }

            switch (root.phase) {
            case 0: {
                // Wait for initial left-edge bar layout and companion popups to attach
                if (!mTray?.inputRegion || !mUtil?.inputRegion
                        || !mClock?.companionPopup?._anchorReady || !mClock.companionPopup._liquidController
                        || !mBattery?.companionPopup?._anchorReady || !mBattery.companionPopup._liquidController
                        || !mDistro?.companionPopup?._anchorReady || !mDistro.companionPopup._liquidController)
                    return
                mTray.hoverRequest("wifi")
                root.advance(1)
                break
            }
            case 1: {
                if (!(popup.resident && popup.activeKind === "wifi" && popup.ready && popup.progress >= 0.99))
                    return
                const rec = popup.record
                if (!root.check(rec?.edge === "left", "wifi must open on tray edge left (got " + rec?.edge + ")")) return
                if (!root.check(rec.surface.y + rec.surface.height > host.height - 150,
                        "wifi surface must sit at bottom-left beside tray, got y=" + rec.surface.y + " h=" + rec.surface.height)) return
                if (!root.check(popupBody.joinedEdge === "bottom",
                        "wifi must join bottom corner like tray, got joinedEdge=" + popupBody.joinedEdge)) return
                if (!root.check(popup.connectionSourceRect.x < 60 && popup.connectionSourceRect.y > host.height - 200,
                        "wifi connectionSourceRect must sit on bottom-left tray, got " + JSON.stringify(popup.connectionSourceRect))) return

                mTray.hoverRequest("bluetooth")
                root.advance(2)
                break
            }
            case 2: {
                if (!(popup.resident && popup.activeKind === "bluetooth" && popup.ready && popup.progress >= 0.99))
                    return
                const rec = popup.record
                if (!root.check(rec?.edge === "left", "bluetooth must open on left edge (got " + rec?.edge + ")")) return
                if (!root.check(rec.surface.y + rec.surface.height > host.height - 150,
                        "bluetooth must sit at bottom-left beside tray, got y=" + rec.surface.y)) return
                if (!root.check(popupBody.joinedEdge === "bottom",
                        "bluetooth must join bottom corner, got joinedEdge=" + popupBody.joinedEdge)) return

                // Force external stale edge + along before requesting wifi again
                GlobalStates.abyssPopupKind = ""
                root.advance(3)
                break
            }
            case 3: {
                if (popup.resident) return
                GlobalStates.abyssPopupTargetOutput = host.outputName
                GlobalStates.abyssPopupEdge = "top"
                GlobalStates.abyssPopupAlong = 1900
                GlobalStates.abyssPopupTransient = false
                GlobalStates.abyssPopupKind = "wifi"
                root.advance(4)
                break
            }
            case 4: {
                if (!(popup.resident && popup.activeKind === "wifi" && popup.ready && popup.progress >= 0.99))
                    return
                if (!root.check(popup.record?.edge === "left",
                        "external wifi request with stale top edge must still follow tray to left (got " + popup.record?.edge + ")")) return
                if (!root.check(popupBody.joinedEdge === "bottom",
                        "external wifi must join bottom corner, got " + popupBody.joinedEdge)) return

                GlobalStates.abyssPopupKind = ""
                root.advance(5)
                break
            }
            case 5: {
                if (popup.resident) return
                mUtil.hoverRequest("utilities")
                root.advance(6)
                break
            }
            case 6: {
                if (!(popup.resident && popup.activeKind === "utilities" && popup.ready && popup.progress >= 0.99))
                    return
                const rec = popup.record
                const surfCenterY = rec.surface.y + rec.surface.height * 0.5
                const utilCenterY = mUtil.y + mUtil.height * 0.5
                if (!root.check(rec?.edge === "left", "utilities must open on left edge (got " + rec?.edge + ")")) return
                if (!root.check(Math.abs(surfCenterY - utilCenterY) < 120,
                        "utilities must track utilButtons Y (surfCy=" + surfCenterY + " utilCy=" + utilCenterY + ")")) return
                if (!root.check(popupBody.joinedEdge === "",
                        "centered utilities must not falsely join corner, got " + popupBody.joinedEdge)) return

                GlobalStates.abyssPopupKind = ""
                root.advance(7)
                break
            }
            case 7: {
                if (popup.resident) return
                if (!root.check(mClock.companionPopup.acquireCompanion(testLeaseOwner), "acquire clock StyledPopup")) return
                root.advance(8)
                break
            }
            case 8: {
                const h = findStyledHostFor(mClock.companionPopup)
                if (!(h && h.open && h.ready && h.progress >= 0.99)) return
                const cy = h.record.surface.y + h.record.surface.height * 0.5
                const mCy = mClock.y + mClock.height * 0.5
                if (!root.check(h.edge === "left", "clock StyledPopup must ignore override and use left (got " + h.edge + ")")) return
                if (!root.check(Math.abs(cy - mCy) < 220, "clock StyledPopup must stay near clock Y (cy=" + cy + " mod=" + mCy + ")")) return
                mClock.companionPopup.releaseCompanion(testLeaseOwner)
                mClock.companionPopup.dismissPresentation()
                root.advance(9)
                break
            }
            case 9: {
                if (mClock.companionPopup.presentationActive) return
                if (!root.check(mBattery.companionPopup.acquireCompanion(testLeaseOwner), "acquire battery StyledPopup")) return
                root.advance(10)
                break
            }
            case 10: {
                const h = findStyledHostFor(mBattery.companionPopup)
                if (!(h && h.open && h.ready && h.progress >= 0.99)) return
                if (!root.check(h.edge === "left", "battery StyledPopup must ignore override and use left (got " + h.edge + ")")) return
                if (!root.check(h.record.surface.y + h.record.surface.height > host.height - 150,
                        "battery StyledPopup must sit at bottom-left, got y=" + h.record.surface.y + " h=" + h.record.surface.height)) return
                if (!root.check(h.joinedEdge === "bottom", "battery StyledPopup must join bottom corner, got " + h.joinedEdge)) return
                mBattery.companionPopup.releaseCompanion(testLeaseOwner)
                mBattery.companionPopup.dismissPresentation()
                root.advance(11)
                break
            }
            case 11: {
                if (mBattery.companionPopup.presentationActive) return
                if (!root.check(mDistro.companionPopup.acquireCompanion(testLeaseOwner), "acquire distroIcon launcher StyledPopup")) return
                root.advance(12)
                break
            }
            case 12: {
                const h = findStyledHostFor(mDistro.companionPopup)
                if (!(h && h.open && h.ready && h.progress >= 0.99)) return
                if (!root.check(h.edge === "left", "launcher StyledPopup must ignore override and use left (got " + h.edge + ")")) return
                if (!root.check(h.record.surface.y < 120, "launcher StyledPopup must sit near top-left distroIcon, got y=" + h.record.surface.y + " diag=" + JSON.stringify({ surf: h.record.surface, joinedEdge: h.joinedEdge, modJoin: mDistro.popupJoinedEdge, mod: [mDistro.x, mDistro.y, mDistro.width, mDistro.height], recs: bar.layoutRecords.map(r => ({id: r.id, edge: r.edge, along: r.along, span: r.span, pos: r.position})) }))) return
                if (!root.check(h.joinedEdge === "top", "launcher StyledPopup must join top corner, got " + h.joinedEdge)) return
                mDistro.companionPopup.releaseCompanion(testLeaseOwner)
                mDistro.companionPopup.dismissPresentation()
                root.advance(13)
                break
            }
            case 13: {
                if (mDistro.companionPopup.presentationActive) return
                // Move tray to RIGHT edge (middle, joinCorner=false)
                root.setTrayPlacement("right", 0.5, false, false)
                root.advance(14)
                break
            }
            case 14: {
                if (!(mTray?.geometry?.edge === "right" && mTray.inputRegion)) return
                mTray.hoverRequest("wifi")
                root.advance(15)
                break
            }
            case 15: {
                if (!(popup.resident && popup.activeKind === "wifi" && popup.ready && popup.progress >= 0.99))
                    return
                if (!root.check(popup.record?.edge === "right", "wifi must follow moved tray to right (got " + popup.record?.edge + ")")) return
                if (!root.check(popupBody.joinedEdge === "", "centered right tray wifi must have empty joinedEdge (got " + popupBody.joinedEdge + ")")) return
                GlobalStates.abyssPopupKind = ""
                root.advance(16)
                break
            }
            case 16: {
                if (popup.resident) return
                // Move tray to BOTTOM edge (left side pos=0.25, joinCorner=false)
                root.setTrayPlacement("bottom", 0.25, false, false)
                root.advance(17)
                break
            }
            case 17: {
                if (!(mTray?.geometry?.edge === "bottom" && mTray.inputRegion)) return
                mTray.hoverRequest("wifi")
                root.advance(18)
                break
            }
            case 18: {
                if (!(popup.resident && popup.activeKind === "wifi" && popup.ready && popup.progress >= 0.99))
                    return
                if (!root.check(popup.record?.edge === "bottom", "wifi must follow moved tray to bottom (got " + popup.record?.edge + ")")) return
                if (!root.check(popup.record.surface.x < 600, "bottom-left tray wifi x must be < 600 (got " + popup.record.surface.x + ")")) return
                if (!root.check(popupBody.joinedEdge === "", "bottom pos=0.25 wifi must have empty joinedEdge (got " + popupBody.joinedEdge + ")")) return
                GlobalStates.abyssPopupKind = ""
                root.advance(19)
                break
            }
            case 19: {
                if (popup.resident) return
                // Move tray to TOP edge (near right pos=0.96, joinCorner=true)
                root.setTrayPlacement("top", 0.96, true, false)
                root.advance(20)
                break
            }
            case 20: {
                if (!(mTray?.geometry?.edge === "top" && mTray.inputRegion && mTray.geometry.along > host.width - 260)) return
                mTray.hoverRequest("wifi")
                root.advance(21)
                break
            }
            case 21: {
                if (!(popup.resident && popup.activeKind === "wifi" && popup.ready && popup.progress >= 0.99))
                    return
                if (!root.check(popup.record?.edge === "top", "wifi must follow moved tray to top (got " + popup.record?.edge + ")")) return
                if (!root.check(popupBody.joinedEdge === "right", "top-right tray wifi must join right corner (got " + popupBody.joinedEdge + ")")) return
                GlobalStates.abyssPopupKind = ""
                root.advance(22)
                break
            }
            case 22: {
                if (popup.resident) return
                // Move tray back to LEFT as detached floating pill (pos=0.5, detached=true)
                root.setTrayPlacement("left", 0.5, false, true)
                root.advance(23)
                break
            }
            case 23: {
                if (!(mTray?.geometry?.edge === "left" && mTray.detached === true && mTray.inputRegion)) return
                mTray.hoverRequest("wifi")
                root.advance(24)
                break
            }
            case 24: {
                if (!(popup.resident && popup.activeKind === "wifi" && popup.ready && popup.progress >= 0.99))
                    return
                if (!root.check(popup.record?.edge === "left", "detached left tray wifi must use left edge (got " + popup.record?.edge + ")")) return
                if (!root.check(popupBody.floatingPopup === true, "detached tray wifi must be floatingPopup")) return
                if (!root.check(popupBody.joinedEdge === "", "detached tray wifi must have empty joinedEdge (got " + popupBody.joinedEdge + ")")) return
                GlobalStates.abyssPopupKind = ""
                root.advance(25)
                break
            }
            case 25: {
                if (popup.resident) return
                // Independent non-module OSD ("volume") MUST still honor its abyss.positions override ("right")
                GlobalStates.abyssOsdKind = "volume"
                GlobalStates.osdVolumeOpen = true
                root.advance(26)
                break
            }
            case 26: {
                if (!(osdHost.open && osdHost.ready && osdHost.progress >= 0.99)) return
                if (!root.check(osdHost.record?.edge === "right",
                        "independent volume OSD must still honor abyss.positions right override (got " + osdHost.record?.edge + ")")) return
                GlobalStates.osdVolumeOpen = false
                root.finished = true
                console.info("ABYSS_MODULE_POPUP_FOLLOW_RUNTIME_PASS checks=" + root.checks)
                Qt.quit()
                break
            }
            }
        }
    }
}
'''


def main() -> None:
    check_source_contracts()

    qs = shutil.which("qs")
    if not qs:
        print("SKIP: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-module-popup-follow-") as tmp:
        folder = Path(tmp)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(QML_HARNESS, encoding="utf-8")

        with private_wayland(folder, capture_focus=False) as env:
            if env is None:
                print("SKIP: private Wayland unavailable")
                return

            cfg = Path(env["XDG_CONFIG_HOME"]) / "alis"
            cfg.mkdir(parents=True, exist_ok=True)
            data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            data["panelFamily"] = "abyss"
            data["performance"]["reduceAnimations"] = True
            data["abyss"]["companion"]["enabled"] = False
            data["shellUpdates"]["enabled"] = False
            data["dock"] = dict(data.get("dock", {}), enable=False)
            data["bar"] = dict(data.get("bar", {}), autoHide=dict(data.get("bar", {}).get("autoHide", {}), enable=False))
            enabled = list(data.get("enabledPanels") or [])
            for panel in ("abyssPopup", "abyssBar", "abyssOnScreenDisplay"):
                if panel not in enabled:
                    enabled.append(panel)
            data["enabledPanels"] = enabled

            # Inject stale legacy overrides for every module kind across candidate outputs + global
            positions = []
            for out in CANDIDATE_OUTPUTS:
                positions.extend([
                    {"kind": "wifi", "outputName": out, "edge": "top", "alignment": "custom", "position": 1, "joinCorner": True},
                    {"kind": "popup", "outputName": out, "edge": "top", "alignment": "start", "joinCorner": True},
                    {"kind": "clock", "outputName": out, "edge": "right", "alignment": "end"},
                    {"kind": "battery", "outputName": out, "edge": "top", "alignment": "start"},
                    {"kind": "utilities", "outputName": out, "edge": "bottom", "alignment": "center"},
                    {"kind": "launcher", "outputName": out, "edge": "right", "alignment": "start", "joinCorner": True},
                    {"kind": "volume", "outputName": out, "edge": "right", "alignment": "center"},
                ])
            data["abyss"]["positions"] = positions

            base_placements = [
                {"id": "distroIcon", "kind": "distroIcon", "edge": "left", "position": 0.012, "enabled": True, "alignment": "start", "joinCorner": True},
                {"id": "resources", "kind": "resources", "edge": "left", "position": 0.16, "enabled": True, "alignment": "free", "joinCorner": True},
                {"id": "clock", "kind": "clock", "edge": "left", "position": 0.418, "enabled": True, "alignment": "free", "joinCorner": False},
                {"id": "utilButtons", "kind": "utilButtons", "edge": "left", "position": 0.562, "enabled": True, "alignment": "free", "joinCorner": False},
                {"id": "tray", "kind": "tray", "edge": "left", "position": 0.939, "enabled": True, "alignment": "free", "joinCorner": True},
                {"id": "battery", "kind": "battery", "edge": "left", "position": 0.997, "enabled": True, "alignment": "end", "joinCorner": True},
            ]
            data["abyss"]["modules"] = {
                "configured": True,
                "unifiedLaunchersConfigured": True,
                "launcherMode": "module",
                "notesTimersMode": "edgebar",
                "notificationActivityMode": "edgebar",
                "edgeSizes": {"top": 1, "right": 1, "bottom": 1, "left": 1},
                "edgeThicknesses": {"top": -1, "right": -1, "bottom": -1, "left": -1},
                "edgeWidthAffectsModules": {"top": False, "right": False, "bottom": True, "left": True},
                "edgeJoinModules": {"top": True, "right": False, "bottom": False, "left": True},
                "outputLayouts": [
                    {
                        "outputName": out,
                        "size": 1,
                        "gap": 8,
                        "edgeSizes": {"top": 1, "right": 1, "bottom": 1, "left": 1},
                        "edgeThicknesses": {"top": -1, "right": -1, "bottom": -1, "left": -1},
                        "edgeWidthAffectsModules": {"top": False, "right": False, "bottom": True, "left": True},
                        "edgeJoinModules": {"top": True, "right": False, "bottom": False, "left": True},
                        "singleModuleExpansion": {"top": "edge", "right": "edge", "bottom": "edge", "left": "edge"},
                        "placements": [dict(p) for p in base_placements],
                    }
                    for out in CANDIDATE_OUTPUTS if out
                ],
            }
            (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")

            res = run_qs(folder, env, timeout=50)
            out = (res.stdout or "") + "\n" + (res.stderr or "")
            if (
                res.returncode != 0
                or "ABYSS_MODULE_POPUP_FOLLOW_RUNTIME_PASS" not in out
                or re.search(
                    r"ABYSS_MODULE_POPUP_FOLLOW_FAIL|ReferenceError:|TypeError:|Binding loop|Unable to assign|is not a type",
                    out,
                )
            ):
                print(out)
                sys.exit(1)
            for line in out.splitlines():
                if "ABYSS_MODULE_POPUP_FOLLOW_RUNTIME_PASS" in line:
                    print(line.strip())


if __name__ == "__main__":
    main()
