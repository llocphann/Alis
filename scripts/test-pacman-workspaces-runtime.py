#!/usr/bin/env python3
"""100% silent zero-focus offscreen runtime verification for Pacman Workspace Mode.

Verifies:
1. Static contracts: zero hardcoded arcade hex colors in PacmanWorkspaceStrip.qml,
   Pacman sections of Workspaces.qml / AbyssCornerWrapContent.qml, and valid defaults.
2. Default `"style": "default"` has zero cost (`pacmanStripLoader.active === false`) in both
   workspace and Cycle columns modes.
3. `"style": "pacman"` activates Pacman / Ghost / Pellet visuals, hides `alwaysShowNumbers`
   digits unless `showNumbers === true`, preserves clickable Button hitboxes, and dims
   Pacman to 0.22 while showing readable digits during Super-key `showNumbers`.
4. Ghosts animate alongside Pacman (`skirtWave`, `bobCross`, `bodySwayDeg` animating smoothly
   and staggered per slot during active motion, settling cleanly when `!animationActive`).
5. `columnMode` (`Cycle columns`) keeps `pacmanStripLoader` active, renders Pacman on the active
   column and Ghosts on other columns, handles focus-loss retention, 0-window empty workspaces,
   Super-key column numbers, power-up halo chase with zero empty pellets, and restores classic
   column indicators cleanly when switching back to `"default"`.
6. `contentRotation` (-90 / +90 on Left/Right Abyss edges) keeps Ghosts upright (`-contentRotation`)
   while Pacman tracks travel direction (`0`/`180` horizontal, `+90`/`-90` vertical).
7. One-direction off-edge cyclic `"chase"` and `"flee"` effects enable strip clipping (`clip === true`),
   exit past the forward edge (`> axisSpan` or `< 0`) and emerge from the opposite edge at full opacity
   with zero reversals, zero wall stalling, zero overlap/collision, exact return to home slots,
   off-edge pellet guards, auto-trigger when `isMachineIdle` is true (and never while non-idle), and
   cancel instantaneously on workspace/column change, click, Super-key, or `!animationActive`.
8. `!animationActive` (hidden window, `reduceAnimations`, `GameMode.active`, `lowPower`) stops chomp,
   ghost motion, and chase/flee effects.
9. `AbyssCornerWrapContent` (`kind: "workspaces"`) renders animated tangent-aligned Pacman,
   animated counter-rotated `-pt.angle` Ghosts, Pellets, `columnMode`, `pointAtExtended(t)` linear
   off-tip extrapolation, and 1-direction off-tip chase/flee wrap cleanly across all 4 corners.
10. `BarConfig` (`Default` | `Pacman`) writes `bar.workspaces.style`, stays enabled in both
   `Switch workspaces` and `Cycle columns` modes, subtly dims number/icon toggles in Pacman mode,
   fits cleanly across `min`/`default`/`max` widths, and `SettingsPageRegistryData` indexes
   `pacman` / `ghost` / `pellet` / `style`.
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def verify_static_contracts() -> None:
    strip_src = (ROOT / "modules/bar/PacmanWorkspaceStrip.qml").read_text(encoding="utf-8")
    ws_src = (ROOT / "modules/bar/Workspaces.qml").read_text(encoding="utf-8")
    cw_src = (ROOT / "modules/abyss/bar/AbyssCornerWrapContent.qml").read_text(encoding="utf-8")
    cfg_qml = (ROOT / "modules/common/Config.qml").read_text(encoding="utf-8")
    defaults = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
    qmldir = (ROOT / "modules/bar/qmldir").read_text(encoding="utf-8")

    hex_re = re.compile(r"#[0-9a-fA-F]{3,8}\b")
    assert not hex_re.search(strip_src), f"Hardcoded hex color found in PacmanWorkspaceStrip.qml: {hex_re.findall(strip_src)}"

    ws_pacman_block = ws_src.split("id: pacmanStripLoader", 1)[1].split("// Workspaces - numbers", 1)[0]
    assert not hex_re.search(ws_pacman_block), "Hardcoded hex color found in Workspaces.qml pacmanStripLoader"

    cw_ws_block = cw_src.split("id: workspacesComp", 1)[1].split("MouseArea {", 1)[0]
    assert not hex_re.search(cw_ws_block), "Hardcoded hex color found in AbyssCornerWrapContent.qml workspacesComp"

    assert 'property string style: "default"' in cfg_qml, "Config.qml missing bar.workspaces.style default"
    assert defaults["bar"]["workspaces"]["style"] == "default", "defaults/config.json bar.workspaces.style must be 'default'"
    assert "PacmanWorkspaceStrip 1.0 PacmanWorkspaceStrip.qml" in qmldir, "modules/bar/qmldir missing PacmanWorkspaceStrip"

    qmlformat = "/usr/lib/qt6/bin/qmlformat"
    if Path(qmlformat).is_file():
        for rel in (
            "modules/bar/PacmanWorkspaceStrip.qml",
            "modules/bar/Workspaces.qml",
            "modules/abyss/bar/AbyssCornerWrapContent.qml",
            "modules/settings/BarConfig.qml",
            "modules/settings/SettingsPageRegistryData.qml",
        ):
            subprocess.run([qmlformat, str(ROOT / rel)], stdout=subprocess.DEVNULL, check=True)

    print("PACMAN_STATIC_CONTRACTS_PASS")


def make_panelwindow_free_stub(rel_path: str) -> str:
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
    lines.append("    Item { id: host }")
    lines.append("}")
    return "\n".join(lines)


def copy_modules_with_stubs(src_root: Path, dst_root: Path, stubs: dict[str, str]) -> None:
    dst_root.mkdir(parents=True, exist_ok=True)
    for p in src_root.iterdir():
        rel = str(p.relative_to(ROOT))
        if rel in stubs:
            (dst_root / p.name).write_text(stubs[rel], encoding="utf-8")
        elif p.is_dir() and any(s.startswith(rel + "/") for s in stubs):
            copy_modules_with_stubs(p, dst_root / p.name, stubs)
        else:
            (dst_root / p.name).symlink_to(p)


QML_TEST = r"""
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.bar
import qs.modules.abyss.bar
import qs.modules.settings

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    Window {
        id: win
        visible: true
        width: 1120
        height: 820
        color: "#11161d"

        Workspaces {
            id: ws
            x: 20
            y: 20
        }

        Workspaces {
            id: wsVertical
            x: 20
            y: 280
            vertical: true
        }

        AbyssCornerWrapContent {
            id: cwWs
            x: 20
            y: 90
            width: 160
            height: 160
            kind: "workspaces"
            outputName: ""
            wrapCorner: "topLeft"
        }

        AbyssCornerWrapContent {
            id: cwCompact
            x: 20
            y: 480
            width: 48
            height: 48
            kind: "workspaces"
            outputName: ""
            wrapCorner: "topLeft"
            wrapThickness: 32
            wrapArcRadius: 26
            contentScale: 1.0
        }

        AbyssCornerWrapContent {
            id: cwLowScale
            x: 90
            y: 480
            width: 80
            height: 80
            kind: "workspaces"
            outputName: ""
            wrapCorner: "topLeft"
            wrapThickness: 16
            wrapArcRadius: 22
            contentScale: 0.5
        }

        BarConfig {
            id: barConfig
            x: 220
            y: 20
            width: 560
            height: 760
            embedded: true
            activeSection: "modules"
        }
    }

    TestCase {
        id: test
        when: false
        optional: true
        property int checks: 0

        function check(cond, msg) {
            checks++
            if (!cond)
                throw new Error(msg)
        }

        function findByName(item, name) {
            if (!item) return null
            if (item.objectName === name) return item
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; ++i) {
                const found = findByName(kids[i], name)
                if (found) return found
            }
            return null
        }

        function collectByName(item, name, out) {
            if (!item) return out
            if (item.objectName === name)
                out.push(item)
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; ++i)
                collectByName(kids[i], name, out)
            return out
        }

        function collectTruncated(item, out) {
            if (!item || !item.visible) return
            if (item.truncated === true && typeof item.text === "string" && item.text.length > 0 && item.width > 0)
                out.push(`${item.text} (w=${Math.round(item.width)})`)
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; ++i)
                collectTruncated(kids[i], out)
        }

        function findSwitchByText(item, label) {
            if (!item) return null
            if (typeof item.text === "string" && item.text === label && item.hasOwnProperty("checked"))
                return item
            const kids = item.children ?? []
            for (let i = 0; i < kids.length; ++i) {
                const found = findSwitchByText(kids[i], label)
                if (found) return found
            }
            return null
        }

        function setMockNiriState(activeIdx, occupiedSlotIndices) {
            const outName = ws.screenName
            const list = []
            const wins = []
            for (let i = 0; i < 5; ++i) {
                const wsId = 100 + i
                list.push({ id: wsId, idx: i + 1, name: "", output: outName, is_active: i === activeIdx })
                if (occupiedSlotIndices.includes(i))
                    wins.push({ id: 1000 + i, workspace_id: wsId, is_focused: i === activeIdx, app_id: "kitty" })
            }
            NiriService.allWorkspaces = list
            NiriService.currentOutputWorkspaces = list
            NiriService.windows = wins
            ws.doUpdateWorkspaceOccupied()
            wsVertical.doUpdateWorkspaceOccupied()
        }

        function setMockColumnWindows(windowCount, focusedIdx) {
            const outName = ws.screenName
            const list = [
                { id: 100, idx: 1, name: "", output: outName, is_active: true },
                { id: 101, idx: 2, name: "", output: outName, is_active: false },
                { id: 102, idx: 3, name: "", output: outName, is_active: false }
            ]
            const wins = []
            const apps = ["kitty", "firefox", "code", "obsidian", "dolphin"]
            for (let i = 0; i < windowCount; ++i) {
                wins.push({
                    id: 2000 + i,
                    workspace_id: 100,
                    is_focused: i === focusedIdx,
                    app_id: apps[i % apps.length]
                })
            }
            NiriService.allWorkspaces = list
            NiriService.currentOutputWorkspaces = list
            NiriService.windows = wins
            ws.doUpdateWorkspaceOccupied()
            wsVertical.doUpdateWorkspaceOccupied()
        }

        function run() {
            try {
                tryCompare(Config, "ready", true, 5000)

                // Setup mock Niri workspace state: 5 workspaces, slot 0 active, slots 2 and 4 occupied
                CompositorService.isNiri = true
                Config.setNestedValues({
                    "bar.workspaces.style": "default",
                    "bar.workspaces.scrollBehavior": "workspace",
                    "bar.workspaces.alwaysShowNumbers": true,
                    "bar.workspaces.showAppIcons": false,
                    "performance.reduceAnimations": false,
                    "performance.lowPower": false
                })
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => ws.renderedWorkspaceCount === 5 && ws.pacmanMode === false, 3000)

                // 1. Default mode: zero cost (pacmanStripLoader inactive), classic indicators visible
                const loader = findByName(ws, "pacmanStripLoader")
                const occGrid = findByName(ws, "workspaceOccupiedGrid")
                const activeInd = findByName(ws, "workspaceActiveIndicator")
                check(loader !== null, "pacmanStripLoader missing from Workspaces.qml")
                check(loader.active === false && loader.item === null, "Default style must keep pacmanStripLoader inactive and null")
                check(occGrid && occGrid.visible === true, "Default style must keep occupied grid visible")
                check(activeInd && activeInd.visible === true, "Default style must keep active indicator visible")
                const defaultDigits = collectByName(ws, "workspaceNumberText", [])
                check(defaultDigits.length === 5 && defaultDigits.every(t => t.opacity === 1),
                    "Default style with alwaysShowNumbers must show all digits")

                // 2. Enable Pacman mode
                Config.setNestedValue("bar.workspaces.style", "pacman")
                tryVerify(() => ws.pacmanMode === true && loader.active === true && loader.status === Loader.Ready && loader.item !== null, 3000)
                wait(80)
                check(occGrid.visible === false && activeInd.visible === false,
                    "Pacman mode must hide classic occupied pill grid and active indicator")
                const strip = loader.item
                check(strip.objectName === "pacmanWorkspaceStrip", "PacmanWorkspaceStrip root missing")

                // alwaysShowNumbers=true must NOT paint digits over Pacman/Ghosts unless showNumbers===true
                const pacDigits = collectByName(ws, "workspaceNumberText", [])
                check(pacDigits.length === 5, "Expected 5 workspaceNumberText items")
                tryVerify(() => pacDigits.every(t => t.opacity === 0), 1500)

                // Verify Pacman, Ghosts, and Pellets match active=0, occupied=[0,2,4], empty=[1,3]
                const pac = findByName(strip, "pacmanActor")
                const topJaw = findByName(strip, "pacmanTopJaw")
                const botJaw = findByName(strip, "pacmanBottomJaw")
                check(pac && topJaw && botJaw, "Pacman actor and 2 semicircle jaws missing")
                check(strip.animationActive === true, "Expected animationActive true in normal state")

                const g0 = findByName(strip, "pacmanGhost_0")
                const p0 = findByName(strip, "pacmanPellet_0")
                const g1 = findByName(strip, "pacmanGhost_1")
                const p1 = findByName(strip, "pacmanPellet_1")
                const g2 = findByName(strip, "pacmanGhost_2")
                const p2 = findByName(strip, "pacmanPellet_2")
                const g3 = findByName(strip, "pacmanGhost_3")
                const p3 = findByName(strip, "pacmanPellet_3")
                const g4 = findByName(strip, "pacmanGhost_4")
                const p4 = findByName(strip, "pacmanPellet_4")
                check(!g0.visible && !p0.visible, "Active slot 0 must not render Ghost or Pellet")
                check(!g1.visible && p1.visible, "Empty slot 1 must render Pellet")
                check(g2.visible && !p2.visible, "Occupied non-active slot 2 must render Ghost")
                check(!g3.visible && p3.visible, "Empty slot 3 must render Pellet")
                check(g4.visible && !p4.visible, "Occupied non-active slot 4 must render Ghost")
                check(String(g2.ghostColor) !== String(g4.ghostColor), "Distinct occupied slots should cycle theme-token ghost colors")

                // Verify BOTH Pacman chomp AND Ghost animations run during normal motion burst
                check(strip.motionActive === true, "Expected unified motionActive during initial burst")
                const m1 = pac.mouthAngle
                const gw1 = g2.skirtWave
                const gb1 = g2.bobCross
                const gs1 = g2.bodySwayDeg
                wait(150)
                const m2 = pac.mouthAngle
                const gw2 = g2.skirtWave
                const gb2 = g2.bobCross
                const gs2 = g2.bodySwayDeg
                check(m1 !== m2 || (m1 >= 6 && m1 <= 36), "Pacman mouthAngle out of expected chomp bounds: " + m1 + " -> " + m2)
                check(g2.ghostMotionActive === true && g4.ghostMotionActive === true,
                    "Ghosts must animate alongside Pacman when motionActive is true")
                check(Math.abs(gw2 - gw1) > 0.01 || Math.abs(gb2 - gb1) > 0.01 || Math.abs(gs2 - gs1) > 0.01,
                    `Ghost skirtWave/bobCross/bodySwayDeg must visibly animate: wave ${gw1}->${gw2}, bob ${gb1}->${gb2}, sway ${gs1}->${gs2}`)
                check(Math.abs(g2.skirtWave - g4.skirtWave) > 0.01 || Math.abs(g2.bodySwayDeg - g4.bodySwayDeg) > 0.01,
                    "Distinct ghosts should animate out-of-phase rather than rigid lockstep")

                // Verify wsMarker and mainAppIcon + monochrome shader Loader stay hidden/inactive even when showAppIcons & monochromeIcons are enabled
                Config.setNestedValues({
                    "bar.workspaces.alwaysShowNumbers": false,
                    "bar.workspaces.showAppIcons": true,
                    "bar.workspaces.monochromeIcons": true
                })
                wait(60)
                const monoLoaders = collectByName(ws, "workspaceAppIconMonochromeLoader", [])
                check(monoLoaders.length === 5 && monoLoaders.every(ml => ml.active === false && ml.item === null),
                    "Pacman mode must deactivate workspaceAppIconMonochromeLoader to avoid unused shader allocation")
                Config.setNestedValues({
                    "bar.workspaces.alwaysShowNumbers": true,
                    "bar.workspaces.showAppIcons": false
                })
                wait(40)

                // 3. Super-key overlay (`showNumbers === true`) dims Pacman and reveals digits + cancels active effect
                check(strip.triggerMicroEffect("chase") === true && strip.effectMode === "chase", "Failed to trigger chase micro-effect")
                check(p1.isPowerPellet === true && p3.isPowerPellet === true,
                    "All empty inactive slots (1 and 3) must transform into point pellets during chase")
                check(g2.isFrightened === true && g4.isFrightened === true, "Ghosts must enter frightened state during chase")
                const fMouth2 = findByName(g2, "pacmanGhostMouth_2")
                check(fMouth2 && fMouth2.visible === true, "Frightened wavy mouth must be visible during chase")
                tryVerify(() => Math.abs(p1.scale - 1.55) < 0.05 && Math.abs(p3.scale - 1.55) < 0.05, 1000)

                ws.showNumbers = true
                tryVerify(() => strip.effectMode === "idle" && loader.opacity < 0.3 && pacDigits.every(t => t.opacity > 0.9), 1500)
                ws.showNumbers = false
                tryVerify(() => loader.opacity > 0.95 && pacDigits.every(t => t.opacity < 0.05), 1500)

                // 4. Travel direction & instant cancellation on workspace change (and ALL empty slots transform during flee too!)
                check(strip.triggerMicroEffect("flee") === true && strip.effectMode === "flee", "Failed to trigger flee micro-effect")
                check(p1.isPowerPellet === true && p3.isPowerPellet === true,
                    "All empty inactive slots (1 and 3) must transform into point pellets during flee as well")
                check(pac.facingAngle === 180, "During flee from right-side ghost, Pacman must flip away (180 deg), got " + pac.facingAngle)
                setMockNiriState(3, [0, 2, 4])
                tryVerify(() => strip.clampedActiveSlot === 3 && strip.effectMode === "idle", 1500)
                check(pac.facingAngle === 0, "Moving 0 -> 3 must face forward (0 deg), got " + pac.facingAngle)
                setMockNiriState(1, [0, 2, 4])
                tryVerify(() => strip.clampedActiveSlot === 1, 1500)
                check(pac.facingAngle === 180, "Moving 3 -> 1 must face backward (180 deg), got " + pac.facingAngle)

                // Check vertical orientation (+90 / -90) on dedicated vertical Workspaces strip
                const vLoader = findByName(wsVertical, "pacmanStripLoader")
                tryVerify(() => vLoader && vLoader.active && vLoader.item !== null, 2000)
                const vStrip = vLoader.item
                const vPac = findByName(vStrip, "pacmanActor")
                check(vPac !== null && vPac.facingAngle === -90, "After 3 -> 1 move, vertical strip facingAngle must be -90, got " + (vPac ? vPac.facingAngle : "null"))
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => vStrip.clampedActiveSlot === 0, 1500)
                check(vPac.facingAngle === -90, "Moving 1 -> 0 in vertical strip must face -90 deg, got " + vPac.facingAngle)
                setMockNiriState(3, [0, 2, 4])
                tryVerify(() => vStrip.clampedActiveSlot === 3, 1500)
                check(vPac.facingAngle === 90, "Moving 0 -> 3 in vertical strip must face +90 deg, got " + vPac.facingAngle)
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => strip.clampedActiveSlot === 0 && vStrip.clampedActiveSlot === 0, 1500)

                // Verify pointer press on workspace button cancels active micro-effect immediately
                check(strip.triggerMicroEffect("chase") === true && strip.effectMode === "chase", "Chase before pointer press")
                mouseClick(ws, ws.workspaceButtonWidth * 0.5, ws.height * 0.5)
                tryVerify(() => strip.effectMode === "idle", 1500)

                // 5. contentRotation (-90 / +90 on Abyss Left/Right edges) keeps Ghosts upright
                ws.contentRotation = -90
                wait(30)
                check(g2.rotation === 90, "Left edge contentRotation -90 must counter-rotate Ghost to +90, got " + g2.rotation)
                check(Math.abs(g2.pupilOffsetY - 1.2) < 0.05 && Math.abs(g2.pupilOffsetX) < 0.05,
                    "Left edge Ghost pupils must look vertically toward Pacman: x=" + g2.pupilOffsetX + " y=" + g2.pupilOffsetY)
                ws.contentRotation = 90
                wait(30)
                check(g2.rotation === -90, "Right edge contentRotation +90 must counter-rotate Ghost to -90, got " + g2.rotation)
                ws.contentRotation = 0

                // 6. One-direction off-edge wrap during Chase & Flee + strip clip + auto-settle + idle-gated auto-trigger
                check(strip.clip === false, "PacmanWorkspaceStrip clip must be false while idle")

                function verifyStripOneWaySweep(targetStrip, mode, ghostSlot, label) {
                    const savedRunning = targetStrip._chaseAnimRunning
                    targetStrip.effectGhostSlot = ghostSlot
                    targetStrip.effectMode = mode
                    targetStrip.effectLungeActive = true
                    targetStrip._chaseProgress = 0
                    const dir = targetStrip._chaseDir
                    const span = targetStrip._trackSpan
                    const pad = targetStrip._tunnelPad
                    const pacHome = targetStrip.slotCenterAxis(targetStrip.clampedActiveSlot)
                    const gHome = targetStrip.slotCenterAxis(ghostSlot)
                    check(targetStrip.clip === true, `${label}: strip.clip must be true during ${mode}`)
                    check(targetStrip.effectiveFacingDir === dir, `${label}: effectiveFacingDir must equal _chaseDir`)

                    let prevPac = targetStrip.computePacCenterAlong()
                    let prevG = targetStrip.computeGhostCenterAlong(ghostSlot, 0, 1, targetStrip.axisSpan - 1)
                    check(Math.abs(prevPac - pacHome) < 0.01 && Math.abs(prevG - gHome) < 0.01,
                        `${label}: start position mismatch pac=${prevPac}/${pacHome} ghost=${prevG}/${gHome}`)
                    let totalPac = 0
                    let totalG = 0
                    let sawPacExit = false
                    let sawPacReenter = false
                    let sawGExit = false
                    let sawGReenter = false
                    let minCyclicDist = 9999
                    const steps = 120
                    for (let k = 1; k <= steps; ++k) {
                        const p = k / steps
                        targetStrip._chaseProgress = p
                        const curPac = targetStrip.computePacCenterAlong()
                        const curG = targetStrip.computeGhostCenterAlong(ghostSlot, 0, 1, targetStrip.axisSpan - 1)
                        check(curPac >= -pad - 0.01 && curPac <= targetStrip.axisSpan + pad + 0.01,
                            `${label}: Pacman out of cyclic track bounds: ${curPac}`)
                        check(curG >= -pad - 0.01 && curG <= targetStrip.axisSpan + pad + 0.01,
                            `${label}: Ghost out of cyclic track bounds: ${curG}`)
                        check(targetStrip.effectiveFacingDir === dir,
                            `${label}: effectiveFacingDir flipped mid-wrap at p=${p}`)

                        const rawPacDiff = (curPac - prevPac) * dir
                        const pacStep = rawPacDiff < -span * 0.5 ? (rawPacDiff + span) : rawPacDiff
                        check(pacStep >= -0.001 && pacStep < span * 0.25,
                            `${label}: Pacman reversed or jumped at p=${p}: prev=${prevPac} cur=${curPac} dir=${dir} step=${pacStep}`)
                        const rawGDiff = (curG - prevG) * dir
                        const gStep = rawGDiff < -span * 0.5 ? (rawGDiff + span) : rawGDiff
                        check(gStep >= -0.001 && gStep < span * 0.25,
                            `${label}: Ghost reversed or jumped at p=${p}: prev=${prevG} cur=${curG} dir=${dir} step=${gStep}`)

                        if (p >= 0.18 && p <= 0.82) {
                            check(pacStep > 0.1, `${label}: Pacman stalled at p=${p}, step=${pacStep}`)
                            check(gStep > 0.1, `${label}: Ghost stalled at p=${p}, step=${gStep}`)
                        }

                        totalPac += pacStep
                        totalG += gStep
                        if (dir > 0 ? curPac > targetStrip.axisSpan : curPac < 0) sawPacExit = true
                        if (dir > 0 ? curPac < 0 : curPac > targetStrip.axisSpan) sawPacReenter = true
                        if (dir > 0 ? curG > targetStrip.axisSpan : curG < 0) sawGExit = true
                        if (dir > 0 ? curG < 0 : curG > targetStrip.axisSpan) sawGReenter = true

                        const rawSep = Math.abs(curPac - curG)
                        const cycSep = Math.min(rawSep, span - rawSep)
                        if (cycSep < minCyclicDist) minCyclicDist = cycSep

                        prevPac = curPac
                        prevG = curG
                    }
                    check(sawPacExit && sawPacReenter,
                        `${label}: Pacman must exit forward edge and re-enter opposite edge (exit=${sawPacExit} reenter=${sawPacReenter})`)
                    check(sawGExit && sawGReenter,
                        `${label}: Ghost must exit forward edge and re-enter opposite edge (exit=${sawGExit} reenter=${sawGReenter})`)
                    check(Math.abs(totalPac - span) < 0.5 && Math.abs(totalG - span) < 0.5,
                        `${label}: cyclic lap length mismatch pac=${totalPac}/${span} ghost=${totalG}/${span}`)
                    check(Math.abs(prevPac - pacHome) < 0.5 && Math.abs(prevG - gHome) < 0.5,
                        `${label}: end position must return to exact home pac=${prevPac}/${pacHome} ghost=${prevG}/${gHome}`)
                    const minAllowed = targetStrip.pacHalf + Math.min(targetStrip.ghostWidth, targetStrip.ghostHeight) * 0.5
                    check(minCyclicDist > minAllowed,
                        `${label}: Pacman/Ghost cyclic collision: minDist=${minCyclicDist} minAllowed=${minAllowed}`)
                    targetStrip.cancelMicroEffect()
                    targetStrip._chaseAnimRunning = savedRunning
                    check(targetStrip.clip === false, `${label}: strip.clip must reset to false after cancel`)
                }

                verifyStripOneWaySweep(strip, "chase", 2, "5ws-chase")
                verifyStripOneWaySweep(strip, "flee", 2, "5ws-flee")
                verifyStripOneWaySweep(vStrip, "chase", 2, "vertical-chase")
                verifyStripOneWaySweep(vStrip, "flee", 2, "vertical-flee")

                // Off-edge pellet guard: empty slot 0 pellet must never transition to eaten while Pacman is off-edge
                setMockNiriState(4, [2, 4])
                tryVerify(() => strip.clampedActiveSlot === 4 && !findByName(strip, "pacmanGhost_0").visible && findByName(strip, "pacmanPellet_0").visible, 1500)
                const edgePel0 = findByName(strip, "pacmanPellet_0")
                strip.effectGhostSlot = 2
                strip.effectMode = "flee"
                strip.effectLungeActive = true
                let sawOffEdge = false
                let prevEdgeEaten = false
                for (let k = 0; k <= 100; ++k) {
                    strip._chaseProgress = k / 100.0
                    const nowEaten = edgePel0.pelletEaten
                    if (pac.centerAlong < 0 || pac.centerAlong > strip.axisSpan) {
                        sawOffEdge = true
                        check(!(!prevEdgeEaten && nowEaten),
                            `Off-edge Pacman (${pac.centerAlong}) must not eat edge pellet 0`)
                    }
                    prevEdgeEaten = nowEaten
                }
                check(sawOffEdge, "Expected Pacman to pass off-edge while verifying pellet guard")
                strip.cancelMicroEffect()
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => strip.clampedActiveSlot === 0, 1500)

                // Live animated Chase & Flee: verify real playback exits off-edge, wraps, stays opaque, and settles cleanly
                for (const mode of ["chase", "flee"]) {
                    check(strip.triggerMicroEffect(mode) === true && strip.effectMode === mode, `${mode} should start`)
                    check(strip.clip === true, `strip.clip must be true during live ${mode}`)
                    const dir = strip._chaseDir
                    const span = strip._trackSpan
                    let prevPac = pac.centerAlong
                    let prevG2 = g2.clampedAlongCenter
                    let sawPacOffEdge = false
                    let sawG2OffEdge = false
                    for (let step = 0; step < 48; ++step) {
                        wait(80)
                        if (strip.effectMode !== mode)
                            break
                        const curPac = pac.centerAlong
                        const curG2 = g2.clampedAlongCenter
                        check(pac.opacity === 1 && g2.opacity === 1,
                            `Sprites must remain opacity 1.0 during live ${mode}: pac=${pac.opacity} g2=${g2.opacity}`)
                        const pDiff = (curPac - prevPac) * dir
                        const pStep = pDiff < -span * 0.5 ? (pDiff + span) : pDiff
                        check(pStep >= -0.05, `Live ${mode} Pacman reversed: ${prevPac} -> ${curPac} (dir=${dir})`)
                        const gDiff = (curG2 - prevG2) * dir
                        const gStep = gDiff < -span * 0.5 ? (gDiff + span) : gDiff
                        check(gStep >= -0.05, `Live ${mode} Ghost reversed: ${prevG2} -> ${curG2} (dir=${dir})`)
                        if (curPac < 0 || curPac > strip.axisSpan) sawPacOffEdge = true
                        if (curG2 < 0 || curG2 > strip.axisSpan) sawG2OffEdge = true
                        prevPac = curPac
                        prevG2 = curG2
                    }
                    check(sawPacOffEdge && sawG2OffEdge,
                        `Live ${mode} must slide sprites past module edges (pac=${sawPacOffEdge} g2=${sawG2OffEdge})`)
                    tryVerify(() => strip.effectMode === "idle", 4200)
                    check(strip.clip === false, `strip.clip must return to false after live ${mode}`)
                    check(Math.abs(pac.centerAlong - pac.baseCenterAlong) < 0.5 && Math.abs(g2.clampedAlongOffset) < 0.5,
                        `After ${mode} ends, Pacman and Ghosts must settle cleanly back to exact slots`)
                }

                // Verify machine-idle auto-trigger across repeated idle/active cycles: stays idle when not idle, auto-launches chase/flee every time machine enters idle!
                strip.idleScheduleOverrideMs = 120
                strip.idleStateOverride = false
                strip._fallbackIdle = false
                wait(260)
                check(strip.isMachineIdle === false && strip.effectMode === "idle",
                    "Special chase/flee must NOT auto-trigger when machine is not idle")
                strip.idleStateOverride = true
                tryVerify(() => strip.isMachineIdle === true && (strip.effectMode === "chase" || strip.effectMode === "flee"), 1500)
                strip.idleStateOverride = false
                strip.cancelMicroEffect()
                tryVerify(() => strip.effectMode === "idle", 1000)
                // Re-enter idle a second time to verify timer lifecycle is never broken after first cycle
                strip.idleStateOverride = true
                tryVerify(() => strip.isMachineIdle === true && (strip.effectMode === "chase" || strip.effectMode === "flee"), 1500)
                strip.idleStateOverride = false
                strip.idleScheduleOverrideMs = 0
                strip.cancelMicroEffect()
                tryVerify(() => strip.effectMode === "idle", 1000)

                // No-occupied-subworkspaces guard
                setMockNiriState(0, [0])
                tryVerify(() => !strip.hasOccupiedSubWorkspaces, 1500)
                check(strip.triggerMicroEffect("flee") === false && strip.effectMode === "idle",
                    "Micro-effect must not start when no non-active workspaces are occupied")
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => strip.hasOccupiedSubWorkspaces, 1500)

                // 7. animationActive gate (reduceAnimations, GameMode, lowPower, hidden window) stops BOTH Pacman & Ghosts
                check(strip.triggerMicroEffect("chase") === true, "Chase before reduceAnimations")
                Config.setNestedValue("performance.reduceAnimations", true)
                tryVerify(() => strip.animationActive === false && strip.effectMode === "idle", 1500)
                check(g2.skirtWave === 0 && g2.bobCross === 0 && g2.bodySwayDeg === 0,
                    "Disabling animations must freeze Ghost motion cleanly at rest")
                Config.setNestedValue("performance.reduceAnimations", false)
                tryVerify(() => strip.animationActive === true, 1500)

                Config.setNestedValue("performance.lowPower", true)
                tryVerify(() => strip.animationActive === false, 1500)
                Config.setNestedValue("performance.lowPower", false)
                tryVerify(() => strip.animationActive === true, 1500)

                GameMode.activate()
                tryVerify(() => GameMode.active === true && strip.animationActive === false, 1500)
                GameMode.deactivate()
                tryVerify(() => GameMode.active === false && strip.animationActive === true, 1500)

                win.visible = false
                tryVerify(() => strip.animationActive === false, 1500)
                win.visible = true
                tryVerify(() => strip.animationActive === true, 1500)

                // 8. Cycle columns (`columnMode`) full Pacman support + zero-cost default fallback
                setMockColumnWindows(4, 1)
                Config.setNestedValue("bar.workspaces.scrollBehavior", "column")
                tryVerify(() => ws.columnMode === true && loader.active === true && loader.item !== null && strip.workspaceCount === 4, 2500)
                wait(60)
                const colOccGrid = findByName(ws, "columnOccupiedGrid")
                const colActiveInd = findByName(ws, "columnActiveIndicator")
                const colIconBoxes = collectByName(ws, "columnAppIconContainer", [])
                const colMonoLoaders = collectByName(ws, "columnAppIconMonochromeLoader", [])
                check(colOccGrid && colOccGrid.visible === false, "Pacman Cycle columns must hide classic columnOccupiedGrid")
                check(colActiveInd && colActiveInd.visible === false, "Pacman Cycle columns must hide classic columnActiveIndicator")
                check(colIconBoxes.length === 4 && colIconBoxes.every(b => b.visible === false),
                    "Pacman Cycle columns must hide app icon containers")
                check(colMonoLoaders.length === 4 && colMonoLoaders.every(ml => ml.active === false && ml.item === null),
                    "Pacman Cycle columns must deactivate column monochrome shader loaders")
                check(strip.clampedActiveSlot === 1 && strip.hasOccupiedSubWorkspaces === true,
                    "Cycle columns focused window 1 must place Pacman at slot 1 with ghosts on other columns")
                const cg0 = findByName(strip, "pacmanGhost_0")
                const cg1 = findByName(strip, "pacmanGhost_1")
                const cg2 = findByName(strip, "pacmanGhost_2")
                const cg3 = findByName(strip, "pacmanGhost_3")
                check(cg0 && cg0.visible && cg1 && !cg1.visible && cg2 && cg2.visible && cg3 && cg3.visible,
                    "Cycle columns must render Ghosts on non-active columns 0, 2, 3 and Pacman on active column 1")

                // Focus change in column mode moves Pacman & updates facingAngle
                setMockColumnWindows(4, 3)
                tryVerify(() => strip.clampedActiveSlot === 3, 1500)
                check(pac.facingAngle === 0, "Moving column 1 -> 3 must face forward (0 deg), got " + pac.facingAngle)
                setMockColumnWindows(4, 0)
                tryVerify(() => strip.clampedActiveSlot === 0, 1500)
                check(pac.facingAngle === 180, "Moving column 3 -> 0 must face backward (180 deg), got " + pac.facingAngle)

                // Focus momentarily leaves all windows (e.g. Settings overlay open): Pacman holds last valid column slot
                setMockColumnWindows(4, 2)
                tryVerify(() => strip.clampedActiveSlot === 2, 1500)
                setMockColumnWindows(4, -1)
                wait(40)
                check(strip.clampedActiveSlot === 2,
                    "Temporary focus loss in Cycle columns must hold last focused slot 2, got " + strip.clampedActiveSlot)
                setMockColumnWindows(4, 1)
                tryVerify(() => strip.clampedActiveSlot === 1, 1500)

                // Chase in Cycle columns (no empty pellets) shows powerHalo in colTertiary within slotSize & cancels on Super-key or click
                check(strip.triggerMicroEffect("chase") === true && strip.effectMode === "chase",
                    "Chase must work in Cycle columns mode even with zero empty pellets")
                const powerHalo = findByName(strip, "pacmanPowerHalo")
                check(strip.powerPelletSlot === -1 && powerHalo && powerHalo.visible === true,
                    "Cycle columns chase with no empty pellets must display pacmanPowerHalo")
                check(powerHalo.width === pac.width + 3 && powerHalo.height === pac.height + 3
                        && powerHalo.width * powerHalo.scale <= strip.slotSize + 0.01,
                    `powerHalo must stay strictly inside slotSize (${strip.slotSize}) when clipped: w=${powerHalo.width} scale=${powerHalo.scale}`)
                ws.showNumbers = true
                const colDigits = collectByName(ws, "columnNumberText", [])
                check(colDigits.length === 4, "Expected 4 columnNumberText items in Cycle columns mode")
                tryVerify(() => strip.effectMode === "idle" && loader.opacity < 0.3 && colDigits.every(t => t.opacity > 0.9), 1500)
                ws.showNumbers = false
                tryVerify(() => loader.opacity > 0.95 && colDigits.every(t => t.opacity < 0.05), 1500)

                // Clicking column button cancels active chase
                check(strip.triggerMicroEffect("flee") === true && strip.effectMode === "flee", "Flee in Cycle columns")
                mouseClick(ws, ws.workspaceButtonWidth * 0.5, ws.height * 0.5)
                tryVerify(() => strip.effectMode === "idle", 1500)

                // Empty workspace (0 windows) in Cycle columns + Pacman stays clean with 1 slot & no crash
                setMockColumnWindows(0, -1)
                tryVerify(() => strip.workspaceCount === 1 && strip.clampedActiveSlot === 0 && !strip.hasOccupiedSubWorkspaces, 1500)
                check(strip.triggerMicroEffect("chase") === false, "0-window Cycle columns must not trigger chase")
                setMockColumnWindows(4, 1)
                tryVerify(() => strip.workspaceCount === 4 && strip.clampedActiveSlot === 1, 1500)

                // Switching style to "default" in Cycle columns cleanly unloads Pacman & restores classic column UI
                Config.setNestedValue("bar.workspaces.style", "default")
                tryVerify(() => loader.active === false && loader.item === null && colOccGrid.visible === true && colActiveInd.visible === true, 2000)
                Config.setNestedValue("bar.workspaces.style", "pacman")
                tryVerify(() => loader.active === true && loader.item !== null && colOccGrid.visible === false && colActiveInd.visible === false, 2000)

                // Corner-Wrap Cycle columns + Pacman parity
                wait(60)
                const cwColPac1 = findByName(cwWs, "cornerWrapPacman_1")
                const cwColGhost0 = findByName(cwWs, "cornerWrapGhost_0")
                const cwColGhost2 = findByName(cwWs, "cornerWrapGhost_2")
                check(cwColPac1 && cwColPac1.visible && cwColGhost0 && cwColGhost0.visible && cwColGhost2 && cwColGhost2.visible,
                    "Corner-wrap Cycle columns must render Pacman on active column 1 and Ghosts on other columns")

                // Return to Workspace mode and restore 5-workspace state
                Config.setNestedValue("bar.workspaces.scrollBehavior", "workspace")
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => ws.columnMode === false && loader.active === true && loader.item !== null && ws.renderedWorkspaceCount === 5, 2500)

                // 9. Corner-Wrap parity across all 4 corners + animated Pacman & Ghost (AbyssCornerWrapContent)
                Config.setNestedValue("bar.workspaces.style", "default")
                wait(60)
                check(findByName(cwWs, "cornerWrapPacman_0") === null, "Corner-wrap default mode must not mount Pacman")
                Config.setNestedValue("bar.workspaces.style", "pacman")
                for (const corner of ["topLeft", "topRight", "bottomLeft", "bottomRight"]) {
                    cwWs.wrapCorner = corner
                    let cwPac0 = null
                    tryVerify(() => {
                        cwPac0 = findByName(cwWs, "cornerWrapPacman_0")
                        return cwPac0 !== null && cwPac0.visible
                    }, 2000)
                    const cwPel1 = findByName(cwWs, "cornerWrapPellet_1")
                    const cwGhost2 = findByName(cwWs, "cornerWrapGhost_2")
                    const cwGhost4 = findByName(cwWs, "cornerWrapGhost_4")
                    check(cwPel1 && cwPel1.visible, `Corner-wrap (${corner}) empty slot 1 must show Pellet`)
                    check(cwGhost2 && cwGhost2.visible, `Corner-wrap (${corner}) occupied slot 2 must show Ghost`)
                    check(cwGhost4 && cwGhost4.visible, `Corner-wrap (${corner}) occupied slot 4 must show Ghost`)
                    check(String(cwGhost2.bodyColor) === String(Appearance.colors.colSecondary)
                        && String(cwGhost4.bodyColor) === String(Appearance.colors.colTertiary),
                        `Corner-wrap (${corner}) Ghosts must cycle occupied-rank palette colors cleanly`)
                    check(Math.abs(cwGhost2.rotation + cwGhost2.parent.parent.pt.angle) < 0.01,
                        `Corner-wrap (${corner}) Ghost must counter-rotate -pt.angle`)
                }
                cwWs.wrapCorner = "topLeft"
                const cwRoot = findByName(cwWs, "cornerWrapWorkspacesRoot")
                const cwGhost2Anim = findByName(cwWs, "cornerWrapGhost_2")
                const cwPac0Anim = findByName(cwWs, "cornerWrapPacman_0")
                check(cwRoot && cwGhost2Anim && cwPac0Anim, "Corner-wrap animation roots missing")
                const cwM1 = cwPac0Anim.mouthAngle
                const cwW1 = cwGhost2Anim.skirtWave
                wait(150)
                const cwGhost2After = findByName(cwWs, "cornerWrapGhost_2")
                const cwPac0After = findByName(cwWs, "cornerWrapPacman_0")
                check(cwGhost2After && cwPac0After, "Corner-wrap Pacman and Ghost must remain mounted during active burst")
                check(Math.abs(cwPac0After.mouthAngle - cwM1) > 0.01 && Math.abs(cwGhost2After.skirtWave - cwW1) > 0.01,
                    `Corner-wrap Pacman and Ghost must both animate during active burst: m=${cwM1}->${cwPac0After.mouthAngle}, w=${cwW1}->${cwGhost2After.skirtWave}`)
                check(cwRoot.triggerMicroEffect("chase") === true && cwRoot.effectMode === "chase",
                    "Corner-wrap idle chase must trigger cleanly")
                cwRoot.cancelMicroEffect()
                check(cwRoot.effectMode === "idle", "Corner-wrap chase must cancel cleanly")

                // Corner-wrap pointAtExtended(t) linear off-tip extrapolation + 1-direction chase/flee parity across all 4 corners
                for (const corner of ["topLeft", "topRight", "bottomLeft", "bottomRight"]) {
                    cwWs.wrapCorner = corner
                    const p0 = cwWs.pointAt(0)
                    const p0Ext = cwWs.pointAtExtended(0)
                    const pMid = cwWs.pointAt(0.5)
                    const pMidExt = cwWs.pointAtExtended(0.5)
                    const p1 = cwWs.pointAt(1)
                    const p1Ext = cwWs.pointAtExtended(1)
                    check(Math.abs(p0.x - p0Ext.x) < 0.01 && Math.abs(p0.y - p0Ext.y) < 0.01
                            && Math.abs(pMid.x - pMidExt.x) < 0.01 && Math.abs(pMid.y - pMidExt.y) < 0.01
                            && Math.abs(p1.x - p1Ext.x) < 0.01 && Math.abs(p1.y - p1Ext.y) < 0.01,
                        `Corner-wrap (${corner}) pointAtExtended must match pointAt on [0, 1]`)
                    const negT = -0.05
                    const pNeg = cwWs.pointAtExtended(negT)
                    const expectedDelta = Math.abs(negT) * cwWs.totalPathLength
                    check(Math.abs(pNeg.y - p0.y) < 0.01 && Math.abs(Math.abs(pNeg.x - p0.x) - expectedDelta) < 0.1,
                        `Corner-wrap (${corner}) pointAtExtended(${negT}) must extrapolate horizontally past arm tip`)
                    const posT = 1.05
                    const pPos = cwWs.pointAtExtended(posT)
                    check(Math.abs(pPos.x - p1.x) < 0.01 && Math.abs(Math.abs(pPos.y - p1.y) - expectedDelta) < 0.1,
                        `Corner-wrap (${corner}) pointAtExtended(${posT}) must extrapolate vertically past arm tip`)
                }
                cwWs.wrapCorner = "topLeft"
                for (const mode of ["chase", "flee"]) {
                    cwRoot.effectGhostSlot = 2
                    cwRoot.effectMode = mode
                    cwRoot._chaseProgress = 0
                    const dir = cwRoot._chaseDir
                    const spanT = cwRoot._trackSpanT
                    const padT = cwRoot._padT
                    const pacBaseT = (cwRoot.activeIndex + 0.5) / cwRoot.workspaceList.length
                    const g2BaseT = (2 + 0.5) / cwRoot.workspaceList.length
                    let prevPacT = cwRoot.effectiveTForSlot(0, true, false, pacBaseT)
                    let prevG2T = cwRoot.effectiveTForSlot(2, false, true, g2BaseT)
                    const expectedRot = findByName(cwWs, "cornerWrapPacman_0").rotation
                    let totalPacT = 0
                    let totalG2T = 0
                    let sawExitT = false
                    let sawReenterT = false
                    let sawFadeOutside = false
                    let minSepT = 99
                    const cwPel1 = findByName(cwWs, "cornerWrapPellet_1")
                    let prevCwPel1Eaten = false
                    for (let k = 1; k <= 120; ++k) {
                        cwRoot._chaseProgress = k / 120.0
                        const curPacT = cwRoot.effectiveTForSlot(0, true, false, pacBaseT)
                        const curG2T = cwRoot.effectiveTForSlot(2, false, true, g2BaseT)
                        const pacOp = cwRoot.tunnelOpacityForSlot(0, true, false)
                        const g2Op = cwRoot.tunnelOpacityForSlot(2, false, true)
                        const nowCwPel1Eaten = cwPel1.pelletEaten
                        check(curPacT >= -padT - 0.001 && curPacT <= 1.0 + padT + 0.001,
                            `Corner-wrap ${mode} Pacman t out of bounds: ${curPacT}`)
                        if (curPacT >= 0 && curPacT <= 1) {
                            check(pacOp === 1.0, `Corner-wrap ${mode} Pacman opacity must stay 1.0 inside [0, 1], got ${pacOp} at t=${curPacT}`)
                        } else {
                            if (pacOp < 0.99) sawFadeOutside = true
                            check(!(!prevCwPel1Eaten && nowCwPel1Eaten),
                                `Corner-wrap ${mode} off-tip Pacman (t=${curPacT}) must not eat pellet`)
                        }
                        prevCwPel1Eaten = nowCwPel1Eaten
                        if (curG2T >= 0 && curG2T <= 1) {
                            check(g2Op === 1.0, `Corner-wrap ${mode} Ghost opacity must stay 1.0 inside [0, 1], got ${g2Op} at t=${curG2T}`)
                        }
                        const curRot = findByName(cwWs, "cornerWrapPacman_0").rotation
                        check(curRot === expectedRot,
                            `Corner-wrap ${mode} Pacman rotation flipped at t=${curPacT}: ${expectedRot} -> ${curRot}`)

                        const pDiff = (curPacT - prevPacT) * dir
                        const pStep = pDiff < -spanT * 0.5 ? (pDiff + spanT) : pDiff
                        check(pStep >= -0.0005 && pStep < spanT * 0.25,
                            `Corner-wrap ${mode} Pacman reversed: ${prevPacT} -> ${curPacT} (dir=${dir})`)
                        const gDiff = (curG2T - prevG2T) * dir
                        const gStep = gDiff < -spanT * 0.5 ? (gDiff + spanT) : gDiff
                        check(gStep >= -0.0005 && gStep < spanT * 0.25,
                            `Corner-wrap ${mode} Ghost reversed: ${prevG2T} -> ${curG2T} (dir=${dir})`)

                        totalPacT += pStep
                        totalG2T += gStep
                        if (dir > 0 ? curPacT > 1 : curPacT < 0) sawExitT = true
                        if (dir > 0 ? curPacT < 0 : curPacT > 1) sawReenterT = true

                        const rawSep = Math.abs(curPacT - curG2T)
                        const cycSep = Math.min(rawSep, spanT - rawSep)
                        if (cycSep < minSepT) minSepT = cycSep

                        prevPacT = curPacT
                        prevG2T = curG2T
                    }
                    check(sawExitT && sawReenterT && sawFadeOutside,
                        `Corner-wrap ${mode} must exit past tip, fade outside [0,1], and re-enter opposite tip: exit=${sawExitT} reenter=${sawReenterT} fade=${sawFadeOutside}`)
                    check(Math.abs(totalPacT - spanT) < 0.01 && Math.abs(totalG2T - spanT) < 0.01,
                        `Corner-wrap ${mode} lap length mismatch: pac=${totalPacT}/${spanT} ghost=${totalG2T}/${spanT}`)
                    check(Math.abs(prevPacT - pacBaseT) < 0.002 && Math.abs(prevG2T - g2BaseT) < 0.002,
                        `Corner-wrap ${mode} must return to exact baseT: pac=${prevPacT}/${pacBaseT} ghost=${prevG2T}/${g2BaseT}`)
                    check(minSepT * cwWs.totalPathLength > 10.0,
                        `Corner-wrap ${mode} collision: minSepPx=${minSepT * cwWs.totalPathLength}`)
                    cwRoot.cancelMicroEffect()
                }

                // 10. BarConfig UI, subtle dimming, interactive click, responsiveness across min/default/max widths & Search registry
                const styleSelector = findByName(barConfig, "barWorkspacesStyleSelector")
                check(styleSelector !== null && styleSelector.visible, "barWorkspacesStyleSelector missing in BarConfig")
                check(styleSelector.enabled === true && styleSelector.currentValue === "pacman",
                    "barWorkspacesStyleSelector state mismatch")

                const swAlwaysNum = findSwitchByText(barConfig, "Always show numbers")
                const swShowIcons = findSwitchByText(barConfig, "Show app icons")
                const swTintIcons = findSwitchByText(barConfig, "Tint app icons")
                const swDynCount = findSwitchByText(barConfig, "Dynamic count")
                check(swAlwaysNum && swShowIcons && swTintIcons && swDynCount, "BarConfig Workspaces switches missing")
                tryVerify(() => swAlwaysNum.opacity < 0.7 && swShowIcons.opacity < 0.7 && swTintIcons.opacity < 0.7, 1500)
                check(swDynCount.opacity === 1, "Dynamic count switch must remain undimmed in Pacman mode")

                // Clicking Default segment switches config back to "default" and restores switch opacity
                mouseClick(styleSelector, styleSelector.width * 0.25, styleSelector.height * 0.5)
                tryVerify(() => Config.options.bar.workspaces.style === "default" && swAlwaysNum.opacity === 1, 1500)
                // Clicking Pacman segment switches config back to "pacman"
                mouseClick(styleSelector, styleSelector.width * 0.75, styleSelector.height * 0.5)
                tryVerify(() => Config.options.bar.workspaces.style === "pacman" && swAlwaysNum.opacity < 0.7, 1500)

                for (const w of [300, 560, 920]) {
                    barConfig.width = w
                    wait(60)
                    const truncated = []
                    collectTruncated(styleSelector, truncated)
                    check(truncated.length === 0, `Workspace style selector clipped at width=${w}: ${truncated.join(", ")}`)
                    for (let i = 0; i < styleSelector.children.length; ++i) {
                        const ch = styleSelector.children[i]
                        if (ch && ch.visible && ch.width > 0)
                            check(ch.x >= -0.5 && ch.x + ch.width <= styleSelector.width + 1,
                                `Workspace style segment out of bounds at width=${w}: x=${ch.x} w=${ch.width} host=${styleSelector.width}`)
                    }
                }
                barConfig.width = 560

                // In Cycle columns mode, BarConfig styleSelector stays enabled & clickable!
                Config.setNestedValue("bar.workspaces.scrollBehavior", "column")
                tryVerify(() => ws.columnMode === true && styleSelector.enabled === true && styleSelector.opacity === 1, 1500)
                mouseClick(styleSelector, styleSelector.width * 0.25, styleSelector.height * 0.5)
                tryVerify(() => Config.options.bar.workspaces.style === "default", 1500)
                mouseClick(styleSelector, styleSelector.width * 0.75, styleSelector.height * 0.5)
                tryVerify(() => Config.options.bar.workspaces.style === "pacman", 1500)

                // Hyprland parity: persisted scrollBehavior="column" keeps styleSelector enabled & Workspaces Pacman mode active
                CompositorService.isNiri = false
                CompositorService.isHyprland = true
                tryVerify(() => ws.columnMode === false && loader.active === true && styleSelector.enabled === true && styleSelector.opacity === 1, 1500)
                CompositorService.isHyprland = false
                CompositorService.isNiri = true
                tryVerify(() => ws.columnMode === true && loader.active === true && styleSelector.enabled === true, 1500)

                Config.setNestedValue("bar.workspaces.scrollBehavior", "workspace")
                tryVerify(() => ws.columnMode === false && styleSelector.enabled === true && styleSelector.opacity === 1, 1500)

                // 11. Late mount when activeSlot > 0 must not emit spurious workspaceTransitChomp
                Config.setNestedValue("bar.workspaces.style", "default")
                setMockNiriState(3, [0, 2, 3, 4])
                tryVerify(() => ws.pacmanMode === false && ws.workspaceIndexInGroup === 3, 2000)
                Config.setNestedValue("bar.workspaces.style", "pacman")
                tryVerify(() => ws.pacmanMode === true && loader.status === Loader.Ready && loader.item !== null, 3000)
                wait(50)
                check(loader.item.clampedActiveSlot === 3 && loader.item.workspaceTransitChomp === false,
                    "Late mount on activeSlot 3 must not trigger spurious transit chomp")

                const idx = SettingsPageRegistryData.searchIndex()
                for (const kw of ["pacman", "ghost", "pellet", "style"]) {
                    const hit = idx.some(entry => (entry.label === "Workspaces" || entry.section === "Workspaces") && entry.keywords.includes(kw))
                    check(hit, "SettingsPageRegistryData Workspaces entry missing keyword: " + kw)
                }

                // 12. Regression guards: wide-host alignment, vertical hover, collision-free pursuit,
                //     narrow pupil bounds, vanished ghost cancel, hover-on-destroy cleanup,
                //     corner-wrap parity & outputName fallback, and fastChomp live speedup.
                const curStrip = loader.item
                const curPac = findByName(curStrip, "pacmanActor")
                const cwRootReg = findByName(cwWs, "cornerWrapWorkspacesRoot")

                // 12a. Wide host in Cycle columns: Pacman aligns 0px with centered columnButton & tight axisSpan
                Config.setNestedValue("bar.workspaces.scrollBehavior", "column")
                setMockColumnWindows(2, 0)
                const origWsWidth = ws.width
                ws.width = 192
                tryVerify(() => ws.columnMode === true && curStrip.workspaceCount === 2, 1500)
                wait(80)
                const wideColNums = collectByName(ws, "columnNumberText", [])
                check(wideColNums.length === 2, "Expected 2 columnNumberText items for wide-host alignment")
                const wideBtn0X = wideColNums[0].mapToItem(ws, wideColNums[0].width * 0.5, 0).x
                tryVerify(() => Math.abs(curPac.mapToItem(ws, curPac.width * 0.5, 0).x - wideBtn0X) < 1.0, 1500)
                const widePacX = curPac.mapToItem(ws, curPac.width * 0.5, 0).x
                check(Math.abs(widePacX - wideBtn0X) < 1.0 && Math.abs(curStrip.axisSpan - 2 * curStrip.slotSize) < 1.0,
                    `Wide-host Cycle columns misaligned: pacX=${widePacX} btn0X=${wideBtn0X} axisSpan=${curStrip.axisSpan}`)
                ws.width = Qt.binding(() => ws.implicitWidth)

                // 12b. 2-column strip collision-free one-way flee & chase + exact settle across full cyclic track
                for (const mode of ["flee", "chase"]) {
                    curStrip.effectGhostSlot = 1
                    curStrip.effectMode = mode
                    curStrip.effectLungeActive = true
                    const span2 = curStrip._trackSpan
                    let minDist2Col = 999
                    for (let k = 0; k <= 80; ++k) {
                        curStrip._chaseProgress = k / 80.0
                        const rawD = Math.abs(curStrip.computePacCenterAlong() - curStrip.computeGhostCenterAlong(1, 0, 6, curStrip.axisSpan - 6))
                        const cycD = Math.min(rawD, span2 - rawD)
                        if (cycD < minDist2Col) minDist2Col = cycD
                    }
                    check(minDist2Col > curStrip.pacHalf + curStrip.ghostWidth * 0.5,
                        `2-column ${mode} had cyclic collision: minDist=${minDist2Col}`)
                    curStrip.cancelMicroEffect()
                }

                // 12c. Narrow 12-column strip (bar.height=24 -> slotSize=16): ghost pupils stay strictly inside sclera + zero ghost/Pac collision
                setMockColumnWindows(12, 0)
                Config.setNestedValue("bar.height", 24)
                tryVerify(() => curStrip.workspaceCount === 12 && curStrip.slotSize === 16, 1500)
                wait(60)
                const gNarrow = findByName(curStrip, "pacmanGhost_1")
                const pupNarrow = findByName(gNarrow, "pacmanGhostPupilL_1")
                check(pupNarrow && pupNarrow.x >= -0.05 && (pupNarrow.x + pupNarrow.width) <= pupNarrow.parent.width + 0.05,
                    `Narrow 12-column ghost pupil overflowed sclera: x=${pupNarrow?.x} w=${pupNarrow?.width} scleraW=${pupNarrow?.parent?.width}`)
                for (const mode of ["chase", "flee"]) {
                    curStrip.effectGhostSlot = 1
                    curStrip.effectMode = mode
                    curStrip.effectLungeActive = true
                    const span12 = curStrip._trackSpan
                    let minAnySep12 = 999
                    for (let k = 0; k <= 60; ++k) {
                        curStrip._chaseProgress = k / 60.0
                        const pPos = curStrip.computePacCenterAlong()
                        const g1Pos = curStrip.computeGhostCenterAlong(1, 0, 1, curStrip.axisSpan - 1)
                        const g2Pos = curStrip.computeGhostCenterAlong(2, 1, 1, curStrip.axisSpan - 1)
                        const dPG = Math.min(Math.abs(pPos - g1Pos), span12 - Math.abs(pPos - g1Pos))
                        const dGG = Math.min(Math.abs(g1Pos - g2Pos), span12 - Math.abs(g1Pos - g2Pos))
                        if (dPG < minAnySep12) minAnySep12 = dPG
                        if (dGG < minAnySep12) minAnySep12 = dGG
                    }
                    check(minAnySep12 > curStrip.pacHalf + curStrip.ghostWidth * 0.5,
                        `12-column narrow ${mode} had collision: minAnySep=${minAnySep12}`)
                    curStrip.cancelMicroEffect()
                }
                Config.setNestedValue("bar.height", 40)
                tryVerify(() => curStrip.slotSize >= 24, 1500)

                // 12d. Destroyed hovered column button must not leak columnButtonHovered or cwRoot._hoverCount
                setMockColumnWindows(3, 0)
                tryVerify(() => curStrip.workspaceCount === 3, 1500)
                wait(60)
                mouseMove(ws, ws.workspaceButtonWidth * 2.5, ws.height * 0.5)
                wait(50)
                check(ws.columnButtonHovered === true, "Expected columnButtonHovered true before destroy")
                const cwGhostDel = findByName(cwWs, "cornerWrapGhost_2")
                const cwDelPt = cwGhostDel.mapToItem(cwWs, cwGhostDel.width * 0.5, cwGhostDel.height * 0.5)
                mouseMove(cwWs, cwDelPt.x, cwDelPt.y)
                wait(50)
                check(cwRootReg._hoverCount >= 1, "Expected corner-wrap _hoverCount >= 1 before destroy")
                setMockColumnWindows(2, 0)
                tryVerify(() => curStrip.workspaceCount === 2, 1500)
                wait(60)
                check(ws.columnButtonHovered === false, "Destroying hovered column button must clear columnButtonHovered")
                check(cwRootReg._hoverCount === 0, "Destroying hovered corner-wrap node must clear _hoverCount")

                // 12e. Corner-wrap Cycle columns power halo + mid-chase ghost vanish cancellation
                check(cwRootReg.triggerMicroEffect("chase") === true && cwRootReg.effectMode === "chase",
                    "Corner-wrap Cycle columns chase should start")
                wait(40)
                const cwHalo = findByName(cwWs, "cornerWrapPowerHalo")
                const cwMouthCol = findByName(cwWs, "cornerWrapGhostMouth_1")
                check(cwHalo && cwHalo.visible === true, "Corner-wrap Cycle columns chase must display cornerWrapPowerHalo")
                check(cwMouthCol && cwMouthCol.visible === true, "Corner-wrap chase must display frightened zigzag mouth")
                setMockColumnWindows(1, 0)
                tryVerify(() => cwRootReg.effectMode === "idle" && cwRootReg.effectGhostSlot === -1, 1500)

                // 12f. Workspace mode: vertical hover, vanished ghost cancel, collision-free slot-0 & slot-2 flee,
                //      corner-wrap outputName="" fallback, and fastChomp live speedup
                Config.setNestedValue("bar.workspaces.scrollBehavior", "workspace")
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => ws.columnMode === false && curStrip.workspaceCount === 5, 2000)
                wait(60)

                // Vertical bar hover activates motionActive without triggering horizontal hover popup flag
                const vStripReg = findByName(wsVertical, "pacmanStripLoader").item
                vStripReg._chompBurstActive = false
                wait(40)
                mouseMove(wsVertical, wsVertical.width * 0.5, wsVertical.workspaceButtonWidth * 1.5)
                wait(60)
                check(wsVertical.anyWorkspaceButtonHovered === true && wsVertical.workspaceButtonHovered === false
                    && vStripReg.motionActive === true,
                    "Vertical bar hover must activate Pacman/Ghost motionActive without triggering horizontal popups")

                // Vanished chased ghost slot cancels active chase even when another ghost remains
                check(curStrip.triggerMicroEffect("chase") === true && curStrip.effectGhostSlot === 2, "Chase slot 2")
                setMockNiriState(0, [0, 4])
                tryVerify(() => curStrip.effectMode === "idle" && curStrip.effectGhostSlot === -1, 1500)
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => curStrip.hasOccupiedSubWorkspaces, 1500)

                // Zero cyclic collisions during flee & chase from slot 0 and slot 2
                for (const [aSlot, gSlot] of [[0, 2], [2, 4]]) {
                    setMockNiriState(aSlot, [aSlot, gSlot])
                    wait(40)
                    for (const mode of ["flee", "chase"]) {
                        curStrip.effectGhostSlot = gSlot
                        curStrip.effectMode = mode
                        curStrip.effectLungeActive = true
                        const span5 = curStrip._trackSpan
                        let minVis = 999
                        for (let k = 0; k <= 80; ++k) {
                            curStrip._chaseProgress = k / 80.0
                            const rawD = Math.abs(curStrip.computePacCenterAlong() - curStrip.computeGhostCenterAlong(gSlot, 0, 10, curStrip.axisSpan - 10))
                            const cycD = Math.min(rawD, span5 - rawD)
                            if (cycD < minVis) minVis = cycD
                        }
                        check(minVis > curStrip.pacHalf + curStrip.ghostWidth * 0.5,
                            `${mode} from slot ${aSlot} had cyclic collision with ghost ${gSlot}: minVis=${minVis}`)
                        curStrip.cancelMicroEffect()
                    }
                }
                setMockNiriState(0, [0, 2, 4])
                wait(60)

                // fastChomp live speedup: wait for transitChomp to finish so slow rate measures fastChomp===false
                tryVerify(() => curStrip.fastChomp === false && curStrip.motionActive === true, 1500)
                wait(40)
                const slow0 = curStrip._ghostPhase
                wait(120)
                const slow1 = curStrip._ghostPhase
                const slowRate = (slow1 - slow0 + 1.0) % 1.0
                check(curStrip.triggerMicroEffect("chase") === true, "Chase for speed check")
                wait(40)
                const fast0 = curStrip._ghostPhase
                wait(120)
                const fast1 = curStrip._ghostPhase
                const fastRate = (fast1 - fast0 + 1.0) % 1.0
                check(fastRate > slowRate * 1.5,
                    `fastChomp must live-accelerate ghostPhaseAnim (>1.5x): slow=${slowRate.toFixed(3)} fast=${fastRate.toFixed(3)}`)
                curStrip.cancelMicroEffect()

                // Corner-wrap perMonitor=true with empty outputName falls back to currentOutputWorkspaces
                const namedList = [
                    { id: 300, idx: 1, name: "", output: "eDP-1", is_active: true },
                    { id: 301, idx: 2, name: "", output: "eDP-1", is_active: false },
                    { id: 302, idx: 3, name: "", output: "eDP-1", is_active: false }
                ]
                NiriService.allWorkspaces = namedList
                NiriService.currentOutputWorkspaces = namedList
                Config.setNestedValue("bar.workspaces.perMonitor", true)
                wait(60)
                check(cwRootReg.rawWorkspaceList.length === 3,
                    "Corner-wrap perMonitor=true with empty outputName must fall back to currentOutputWorkspaces, got " + cwRootReg.rawWorkspaceList.length)

                // 13. Edge-case guards: mid-wrap off-edge cancel (zero Behavior bleed), compact bar.height=24 halo,
                //     compact segH===0 Corner-Wrap continuity & zero rotation/look flip, low-scale Corner-Wrap collision,
                //     multi-ghost middle/end slot sweeps, and rotated Abyss edge eye-tracking during flee.
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => curStrip.workspaceCount === 5 && curStrip.clampedActiveSlot === 0, 1500)
                wait(60)
                const curG2 = findByName(curStrip, "pacmanGhost_2")

                // 13a. Live mid-wrap cancel while Pacman is actually off-edge (< -1px) snaps cleanly with zero Behavior bleed
                for (const cancelKind of ["cancel", "super", "switch"]) {
                    setMockNiriState(0, [0, 2, 4])
                    tryVerify(() => curStrip.clampedActiveSlot === 0, 1500)
                    wait(40)
                    check(curStrip.triggerMicroEffect("flee") === true, `13a(${cancelKind}): flee start`)
                    let caughtOff = false
                    for (let step = 0; step < 60; ++step) {
                        wait(30)
                        if (curPac.centerAlong < -1) {
                            caughtOff = true
                            if (cancelKind === "cancel") {
                                curStrip.cancelMicroEffect()
                            } else if (cancelKind === "super") {
                                ws.showNumbers = true
                                tryVerify(() => curStrip.effectMode === "idle", 1000)
                            } else {
                                setMockNiriState(3, [0, 2, 4])
                                tryVerify(() => curStrip.clampedActiveSlot === 3 && curStrip.effectMode === "idle", 1500)
                            }
                            check(curStrip.clip === false && curStrip.effectMode === "idle",
                                `13a(${cancelKind}): must immediately return to idle with clip=false`)
                            check(curPac.x >= -0.5 && curPac.x + curPac.width <= curStrip.axisSpan + 0.5,
                                `13a(${cancelKind}): Pacman leaked off-edge after cancel: x=${curPac.x} w=${curPac.width} span=${curStrip.axisSpan}`)
                            const g2AbsX = curG2.parent.x + curG2.x
                            check(g2AbsX >= -0.5 && g2AbsX + curG2.width <= curStrip.axisSpan + 0.5,
                                `13a(${cancelKind}): Ghost leaked off-edge after cancel: g2AbsX=${g2AbsX} span=${curStrip.axisSpan}`)
                            if (cancelKind === "super") {
                                ws.showNumbers = false
                                tryVerify(() => loader.opacity > 0.95, 1000)
                            }
                            break
                        }
                    }
                    check(caughtOff, `13a(${cancelKind}): expected to catch Pacman off-edge during live flee`)
                }

                // 13b. Compact bar.height = 24 keeps powerHalo strictly within slotSize
                Config.setNestedValue("bar.height", 24)
                setMockNiriState(1, [0, 1, 2, 3, 4])
                tryVerify(() => curStrip.slotSize <= 18 && curStrip.clampedActiveSlot === 1, 1500)
                wait(40)
                check(curStrip.triggerMicroEffect("chase") === true, "13b: chase on compact bar.height=24")
                const compactHalo = findByName(curStrip, "pacmanPowerHalo")
                check(compactHalo && compactHalo.visible === true
                        && compactHalo.width * compactHalo.scale <= curStrip.slotSize + 0.01,
                    `13b: compact bar.height=24 powerHalo exceeded slotSize=${curStrip.slotSize}: w=${compactHalo?.width} scale=${compactHalo?.scale}`)
                curStrip.cancelMicroEffect()
                Config.setNestedValue("bar.height", 40)
                tryVerify(() => curStrip.slotSize >= 24, 1500)

                // 13c. Multi-ghost sweeps: Pacman in middle ([Ghost 0, Pac 1, Ghost 2]) and at last slot ([Ghost 0, Empty 1, Empty 2, Pac 3])
                for (const cfg of [[3, 1, [0, 1, 2]], [4, 3, [0, 3]]]) {
                    const outName = ws.screenName
                    const list = []
                    const wins = []
                    for (let i = 0; i < cfg[0]; ++i) {
                        list.push({ id: 400 + i, idx: i + 1, name: "", output: outName, is_active: i === cfg[1] })
                        if (cfg[2].includes(i))
                            wins.push({ id: 4000 + i, workspace_id: 400 + i, is_focused: i === cfg[1], app_id: "kitty" })
                    }
                    NiriService.allWorkspaces = list
                    NiriService.currentOutputWorkspaces = list
                    NiriService.windows = wins
                    ws.doUpdateWorkspaceOccupied()
                    tryVerify(() => curStrip.workspaceCount === cfg[0] && curStrip.clampedActiveSlot === cfg[1], 1500)
                    wait(40)
                    const gSlot = curStrip.nearestOccupiedSlot()
                    verifyStripOneWaySweep(curStrip, "chase", gSlot, `multi-${cfg[0]}-${cfg[1]}-chase`)
                    verifyStripOneWaySweep(curStrip, "flee", gSlot, `multi-${cfg[0]}-${cfg[1]}-flee`)
                }

                // 13d. Rotated Left/Right Abyss edge (-90/+90): Ghost stays upright & pupils track _chaseDir during flee
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => curStrip.workspaceCount === 5 && curStrip.clampedActiveSlot === 0, 1500)
                wait(40)
                for (const rot of [-90, 90]) {
                    ws.contentRotation = rot
                    wait(20)
                    curStrip.effectGhostSlot = 2
                    curStrip.effectMode = "flee"
                    curStrip.effectLungeActive = true
                    curStrip._chaseProgress = 0.45
                    const g2Rot = findByName(curStrip, "pacmanGhost_2")
                    check(g2Rot.rotation === -rot, `13d(${rot}): Ghost must counter-rotate to ${-rot}, got ${g2Rot.rotation}`)
                    const expectedYSign = rot === -90 ? 1 : -1
                    check(g2Rot.pupilOffsetY * expectedYSign > 0.5 && Math.abs(g2Rot.pupilOffsetX) < 0.05,
                        `13d(${rot}): Ghost flee pupils misaligned: x=${g2Rot.pupilOffsetX} y=${g2Rot.pupilOffsetY}`)
                    curStrip.cancelMicroEffect()
                }
                ws.contentRotation = 0

                // 13e. Compact Corner-Wrap (48x48, segH===0, segV===0) across all 4 corners:
                //      continuous pointAtExtended(t) across t=0 & t=1, zero Pacman rotation flip, zero Ghost eye flip
                const cwCompactRoot = findByName(cwCompact, "cornerWrapWorkspacesRoot")
                check(cwCompactRoot !== null && cwCompact.segH === 0,
                    `13e: expected compact Corner-Wrap segH===0, got ${cwCompact.segH}`)
                for (const corner of ["topLeft", "topRight", "bottomLeft", "bottomRight"]) {
                    cwCompact.wrapCorner = corner
                    wait(20)
                    const pNeg = cwCompact.pointAtExtended(-0.001)
                    const pZero = cwCompact.pointAtExtended(0)
                    const pPos = cwCompact.pointAtExtended(0.001)
                    const step0 = Math.hypot(pPos.x - pNeg.x, pPos.y - pNeg.y)
                    check(step0 < 0.002 * cwCompact.totalPathLength + 0.25
                            && Math.hypot(pZero.x - pNeg.x, pZero.y - pNeg.y) < 0.001 * cwCompact.totalPathLength + 0.15,
                        `13e(${corner}): pointAtExtended jumped across t=0 when segH===0: step=${step0}`)
                    const p1Neg = cwCompact.pointAtExtended(0.999)
                    const p1Pos = cwCompact.pointAtExtended(1.001)
                    const step1 = Math.hypot(p1Pos.x - p1Neg.x, p1Pos.y - p1Neg.y)
                    check(step1 < 0.002 * cwCompact.totalPathLength + 0.25,
                        `13e(${corner}): pointAtExtended jumped across t=1 when segV===0: step=${step1}`)
                    cwCompactRoot.effectGhostSlot = 2
                    cwCompactRoot.effectMode = "flee"
                    cwCompactRoot._chaseProgress = 0
                    const cPac = findByName(cwCompact, "cornerWrapPacman_0")
                    const cG2 = findByName(cwCompact, "cornerWrapGhost_2")
                    const cG2Node = cG2.parent.parent
                    const initRot = cPac.rotation
                    const expTanSign = (cwCompact.mirrorX !== cwCompact.mirrorY) ? 1 : -1
                    for (let k = 0; k <= 120; ++k) {
                        cwCompactRoot._chaseProgress = k / 120.0
                        check(cPac.rotation === initRot,
                            `13e(${corner}): compact Corner-Wrap Pacman rotation flipped at k=${k}`)
                        const rad = cG2Node.pt.angle * Math.PI / 180.0
                        const expX = Math.cos(rad) * expTanSign * cwCompactRoot._chaseDir
                        const expY = Math.sin(rad) * expTanSign * cwCompactRoot._chaseDir
                        const dotLook = cG2._lookVec.x * expX + cG2._lookVec.y * expY
                        check(dotLook > 0.99,
                            `13e(${corner}): compact Corner-Wrap Ghost _lookVec flipped at k=${k}: dot=${dotLook}`)
                    }
                    cwCompactRoot.cancelMicroEffect()
                }

                // 13f. Low contentScale=0.5 Corner-Wrap collision immunity with 10 occupied workspaces
                const list10 = []
                const wins10 = []
                for (let i = 0; i < 10; ++i) {
                    list10.push({ id: 500 + i, idx: i + 1, name: "", output: ws.screenName, is_active: i === 0 })
                    wins10.push({ id: 5000 + i, workspace_id: 500 + i, is_focused: i === 0, app_id: "kitty" })
                }
                NiriService.allWorkspaces = list10
                NiriService.currentOutputWorkspaces = list10
                NiriService.windows = wins10
                ws.doUpdateWorkspaceOccupied()
                const cwLowRoot = findByName(cwLowScale, "cornerWrapWorkspacesRoot")
                tryVerify(() => cwLowRoot && cwLowRoot.workspaceList.length === 10, 1500)
                wait(40)
                const cwLowPac = findByName(cwLowScale, "cornerWrapPacman_0")
                const cwLowG1 = findByName(cwLowScale, "cornerWrapGhost_1")
                const minLowAllowedPx = cwLowPac.pacSize * 0.5 + Math.max(cwLowG1.width, cwLowG1.height) * 0.5
                for (const mode of ["chase", "flee"]) {
                    cwLowRoot.effectGhostSlot = 1
                    cwLowRoot.effectMode = mode
                    const spanLow = cwLowRoot._trackSpanT
                    let minLowPx = 999
                    for (let k = 0; k <= 120; ++k) {
                        cwLowRoot._chaseProgress = k / 120.0
                        const pT = cwLowRoot.effectiveTForSlot(0, true, false, 0.05)
                        const gT = cwLowRoot.effectiveTForSlot(1, false, true, 0.15)
                        const raw = Math.abs(pT - gT)
                        const cyc = Math.min(raw, spanLow - raw) * cwLowScale.totalPathLength
                        if (cyc < minLowPx) minLowPx = cyc
                    }
                    check(minLowPx > minLowAllowedPx,
                        `13f(${mode}): low-scale Corner-Wrap collision: minPx=${minLowPx.toFixed(2)} <= ${minLowAllowedPx.toFixed(2)}`)
                    cwLowRoot.cancelMicroEffect()
                }

                // 14. Persistent pellet eating during chase/flee (straight horizontal, reverse, wrap & Corner-Wrap) + transit
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => curStrip.workspaceCount === 5 && curStrip.clampedActiveSlot === 0, 1500)
                wait(40)
                const eatPel1 = findByName(curStrip, "pacmanPellet_1")
                const eatPel3 = findByName(curStrip, "pacmanPellet_3")
                check(eatPel1 && eatPel3 && eatPel1.visible && eatPel3.visible, "14a: empty pellets 1 and 3 must be visible")

                // 14a. Forward chase (dir=+1): eats power pellet 1 first, then pellet 3, stays eaten behind Pacman, respawns at p>=0.93
                const pelCountBefore = curStrip._eatenPelletCount
                curStrip.effectGhostSlot = 2
                curStrip.effectMode = "chase"
                curStrip.effectLungeActive = true
                curStrip._chaseProgress = 0.02
                check(eatPel1.pelletEaten === false && eatPel3.pelletEaten === false && eatPel1.isPowerPellet === true,
                    "14a: pellets must remain uneaten at start of chase before Pacman moves")
                let pel1EatP = -1
                let pel3EatP = -1
                let pel1StayedEatenAfterPass = false
                let bothEatenNearLapEnd = false
                for (let k = 1; k <= 100; ++k) {
                    const p = k / 100.0
                    curStrip._chaseProgress = p
                    if (pel1EatP < 0 && eatPel1.pelletEaten) pel1EatP = p
                    if (pel3EatP < 0 && eatPel3.pelletEaten) pel3EatP = p
                    if (p >= 0.60 && p <= 0.65 && eatPel1.pelletEaten)
                        pel1StayedEatenAfterPass = true
                    if (p >= 0.86 && p <= 0.90 && eatPel1.pelletEaten && eatPel3.pelletEaten)
                        bothEatenNearLapEnd = true
                }
                check(pel1EatP > 0.05 && pel3EatP > pel1EatP && pel3EatP < 0.85,
                    `14a: pellets must be eaten sequentially as Pacman passes: p1=${pel1EatP} p3=${pel3EatP}`)
                check(pel1StayedEatenAfterPass,
                    "14a: eaten pellet 1 must STAY eaten behind Pacman instead of popping back up")
                check(bothEatenNearLapEnd,
                    "14a: both empty pellets 1 and 3 must stay eaten through end of Pacman's chase lap")
                check(curStrip._eatenPelletCount >= pelCountBefore + 2,
                    `14a: _eatenPelletCount must count both eaten pellets, got delta=${curStrip._eatenPelletCount - pelCountBefore}`)
                curStrip._chaseProgress = 0.95
                check(eatPel1.pelletEaten === false && eatPel3.pelletEaten === false && eatPel1.isPowerPellet === false,
                    "14a: pellets must cleanly respawn to normal state at p>=0.93 before chase ends")
                curStrip.cancelMicroEffect()

                // 14b. Live animated chase drives real opacity/scale to 0 behind Pacman and back to 1 on finish
                check(curStrip.triggerMicroEffect("chase") === true, "14b: live chase trigger failed")
                let sawPel1OpacityZero = false
                let sawPel3OpacityZero = false
                for (let step = 0; step < 50; ++step) {
                    wait(75)
                    if (curStrip.effectMode !== "chase")
                        break
                    if (eatPel1.pelletEaten && eatPel1.opacity < 0.05 && eatPel1.scale < 0.05)
                        sawPel1OpacityZero = true
                    if (eatPel3.pelletEaten && eatPel3.opacity < 0.05 && eatPel3.scale < 0.05)
                        sawPel3OpacityZero = true
                }
                check(sawPel1OpacityZero && sawPel3OpacityZero,
                    `14b: live chase must visibly vanish pellets to opacity=0/scale=0 (p1=${sawPel1OpacityZero} p3=${sawPel3OpacityZero})`)
                tryVerify(() => curStrip.effectMode === "idle" && eatPel1.opacity > 0.95 && eatPel3.opacity > 0.95 && Math.abs(eatPel1.scale - 1.0) < 0.05, 2500)

                // 14c. Reverse chase (dir=-1 from slot 4: eats 3 -> 1 -> 0) and wrap flee (dir=+1 from slot 4: eats 0 -> 1 -> 3 after wrapping)
                setMockNiriState(4, [2, 4])
                tryVerify(() => curStrip.clampedActiveSlot === 4, 1500)
                wait(40)
                const revP0 = findByName(curStrip, "pacmanPellet_0")
                const revP1 = findByName(curStrip, "pacmanPellet_1")
                const revP3 = findByName(curStrip, "pacmanPellet_3")
                curStrip.effectGhostSlot = 2
                curStrip.effectMode = "chase"
                curStrip.effectLungeActive = true
                let r3 = -1, r1 = -1, r0 = -1
                for (let k = 1; k <= 100; ++k) {
                    const p = k / 100.0
                    curStrip._chaseProgress = p
                    if (r3 < 0 && revP3.pelletEaten) r3 = p
                    if (r1 < 0 && revP1.pelletEaten) r1 = p
                    if (r0 < 0 && revP0.pelletEaten) r0 = p
                }
                check(r3 > 0 && r1 > r3 && r0 > r1 && r0 < 0.90,
                    `14c(chase dir=-1): expected eat order 3 -> 1 -> 0, got p3=${r3} p1=${r1} p0=${r0}`)
                curStrip.cancelMicroEffect()

                curStrip.effectGhostSlot = 2
                curStrip.effectMode = "flee"
                curStrip.effectLungeActive = true
                let f0 = -1, f1 = -1, f3 = -1
                for (let k = 1; k <= 100; ++k) {
                    const p = k / 100.0
                    curStrip._chaseProgress = p
                    if (f0 < 0 && revP0.pelletEaten) {
                        check(curPac.centerAlong >= 0 && curPac.centerAlong <= curStrip.axisSpan,
                            `14c(flee wrap): pellet 0 eaten while Pacman off-edge (${curPac.centerAlong})`)
                        f0 = p
                    }
                    if (f1 < 0 && revP1.pelletEaten) f1 = p
                    if (f3 < 0 && revP3.pelletEaten) f3 = p
                }
                check(f0 > 0 && f1 > f0 && f3 > f1 && f3 < 0.92,
                    `14c(flee wrap dir=+1): expected eat order 0 -> 1 -> 3, got p0=${f0} p1=${f1} p3=${f3}`)
                // Cancel mid-flee immediately un-eats all pellets
                curStrip._chaseProgress = 0.85
                check(revP0.pelletEaten && revP1.pelletEaten && revP3.pelletEaten, "14c: pellets should be eaten at p=0.85")
                curStrip.cancelMicroEffect()
                check(!revP0.pelletEaten && !revP1.pelletEaten && !revP3.pelletEaten, "14c: cancelMicroEffect must clear pelletEaten")

                // 14d. Workspace transit keeps intermediate empty pellets visible & uneaten (0 -> 4 leaves slots 1 and 3 intact) while still eating ghosts 2 & 4
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => curStrip.clampedActiveSlot === 0 && Math.abs(curPac.liveCenterAlong - curStrip.slotCenterAxis(0)) < 2.0, 1500)
                tryVerify(() => !curStrip._transitActive, 1000)
                const trPelBefore = curStrip._eatenPelletCount
                const trGhostBefore = curStrip._eatenGhostCount
                setMockNiriState(4, [0, 2, 4])
                let sampledTransit = false
                for (let step = 0; step < 30; ++step) {
                    wait(20)
                    check(eatPel1.visible && eatPel1.opacity > 0.99 && Math.abs(eatPel1.scale - 1.0) < 0.01 && !eatPel1.pelletEaten,
                        "14d: intermediate pellet 1 must never vanish during user workspace transit")
                    check(eatPel3.visible && eatPel3.opacity > 0.99 && Math.abs(eatPel3.scale - 1.0) < 0.01 && !eatPel3.pelletEaten,
                        "14d: intermediate pellet 3 must never vanish during user workspace transit")
                    if (curStrip._eatenGhostCount >= trGhostBefore + 2)
                        sampledTransit = true
                }
                check(sampledTransit, "14d: transit 0->4 must still eat ghosts 2 and 4")
                tryVerify(() => !curStrip._transitActive && eatPel1.opacity > 0.95 && eatPel3.opacity > 0.95, 1500)
                check(curStrip._eatenGhostCount === trGhostBefore + 2,
                    `14d: transit 0->4 must keep _eatenGhostCount strictly for ghosts (2), got ${curStrip._eatenGhostCount - trGhostBefore}`)
                check(curStrip._eatenPelletCount === trPelBefore,
                    `14d: transit 0->4 must not eat intermediate empty pellets (1 & 3), got ${curStrip._eatenPelletCount - trPelBefore}`)

                // 14e. Corner-Wrap chase persistently eats empty pellets 1 and 3 in order and respawns cleanly
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => cwRootReg.workspaceList.length === 5 && cwRootReg.activeIndex === 0, 1500)
                wait(40)
                const cwP1 = findByName(cwWs, "cornerWrapPellet_1")
                const cwP3 = findByName(cwWs, "cornerWrapPellet_3")
                const cwPelBefore = cwRootReg._eatenPelletCount
                cwRootReg.effectGhostSlot = 2
                cwRootReg.effectMode = "chase"
                cwRootReg._chaseProgress = 0.02
                check(cwP1 && cwP3 && !cwP1.pelletEaten && !cwP3.pelletEaten && cwP1.isPowerPellet && cwP3.isPowerPellet,
                    "14e: Corner-Wrap pellets must start uneaten with all empty inactive slots (1 and 3) transformed into point pellets")
                let cwp1 = -1, cwp3 = -1, cwp1Stayed = false
                for (let k = 1; k <= 100; ++k) {
                    const p = k / 100.0
                    cwRootReg._chaseProgress = p
                    if (cwp1 < 0 && cwP1.pelletEaten) cwp1 = p
                    if (cwp3 < 0 && cwP3.pelletEaten) cwp3 = p
                    if (p >= 0.60 && p <= 0.65 && cwP1.pelletEaten) cwp1Stayed = true
                }
                check(cwp1 > 0.05 && cwp3 > cwp1 && cwp3 < 0.85 && cwp1Stayed,
                    `14e: Corner-Wrap chase must eat pellets 1 -> 3 and keep them eaten: p1=${cwp1} p3=${cwp3} stayed=${cwp1Stayed}`)
                check(cwRootReg._eatenPelletCount >= cwPelBefore + 2,
                    `14e: Corner-Wrap _eatenPelletCount mismatch: delta=${cwRootReg._eatenPelletCount - cwPelBefore}`)
                cwRootReg._chaseProgress = 0.95
                check(!cwP1.pelletEaten && !cwP3.pelletEaten && !cwP1.isPowerPellet,
                    "14e: Corner-Wrap pellets must respawn cleanly at p>=0.93")
                cwRootReg.cancelMicroEffect()

                // 14f. Power Pellet prefers slot ahead in _chaseDir on equidistant ties and clears isPowerPellet as soon as eaten
                setMockNiriState(2, [2, 4])
                tryVerify(() => curStrip.clampedActiveSlot === 2 && cwRootReg.activeIndex === 2, 1500)
                wait(40)
                curStrip.effectGhostSlot = 4
                curStrip.effectMode = "chase"
                curStrip.effectLungeActive = true
                curStrip._chaseProgress = 0.02
                check(curStrip._chaseDir === 1 && curStrip.powerPelletSlot === 3,
                    `14f: expected ahead Power Pellet slot 3 when active=2 dir=+1 empty=[0,1,3], got ${curStrip.powerPelletSlot}`)
                const aheadPel3 = findByName(curStrip, "pacmanPellet_3")
                check(aheadPel3 && aheadPel3.isPowerPellet === true, "14f: ahead slot 3 must start as Power Pellet")
                curStrip._chaseProgress = 0.55
                check(aheadPel3.pelletEaten === true && aheadPel3.isPowerPellet === false,
                    "14f: Power Pellet must clear isPowerPellet once eaten so respawn at p>=0.93 has zero colTertiary color flash")
                curStrip.cancelMicroEffect()

                cwRootReg.effectGhostSlot = 4
                cwRootReg.effectMode = "chase"
                cwRootReg._chaseProgress = 0.02
                check(cwRootReg._chaseDir === 1 && cwRootReg.powerPelletIndex === 3,
                    `14f(cw): expected ahead Power Pellet index 3 when active=2 dir=+1, got ${cwRootReg.powerPelletIndex}`)
                const cwAheadP3 = findByName(cwWs, "cornerWrapPellet_3")
                cwRootReg._chaseProgress = 0.55
                check(cwAheadP3 && cwAheadP3.pelletEaten === true && cwAheadP3.isPowerPellet === false,
                    "14f(cw): Corner-Wrap Power Pellet must clear isPowerPellet once eaten")
                cwRootReg.cancelMicroEffect()

                // 14g. Corner-Wrap transit to empty destination (0 -> 3) keeps intermediate pellet 1 uneaten and destination pellet stationary at basePt
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => cwRootReg.activeIndex === 0 && !cwRootReg._pacTransitActive && !curStrip._transitActive, 1500)
                wait(40)
                const cwTrPelBefore = cwRootReg._eatenPelletCount
                const strTrPelBefore = curStrip._eatenPelletCount
                setMockNiriState(3, [0, 2, 4])
                const cwDestPel = findByName(cwWs, "cornerWrapDestPellet_3")
                const cwInnerPel3 = findByName(cwWs, "cornerWrapPellet_3")
                check(cwInnerPel3 && cwInnerPel3.visible === false,
                    "14g(cw): active wsNode's inner cornerWrapPellet_3 must stay hidden during transit so it never rides with Pacman")
                check(cwDestPel && cwDestPel.visible === true,
                    "14g(cw): stationary cornerWrapDestPellet_3 must appear at destination basePt during transit 0 -> 3")
                const cwDestFx = cwDestPel.parent
                const expDestPt = cwWs.pointAt((3 + 0.5) / 5)
                const destCenterX = cwDestFx.x + cwDestFx.width * 0.5
                const destCenterY = cwDestFx.y + cwDestFx.height * 0.5
                check(Math.hypot(destCenterX - expDestPt.x, destCenterY - expDestPt.y) < 1.0,
                    `14g(cw): cornerWrapDestPellet_3 must sit stationary at basePt (${expDestPt.x.toFixed(1)},${expDestPt.y.toFixed(1)}), got (${destCenterX.toFixed(1)},${destCenterY.toFixed(1)})`)
                tryVerify(() => cwRootReg._eatenPelletCount >= cwTrPelBefore + 1 && curStrip._eatenPelletCount >= strTrPelBefore + 1, 1500)
                tryVerify(() => !cwRootReg._pacTransitActive && !cwRootReg._cwTransitPelletHold && !cwDestPel.visible, 1500)
                tryVerify(() => !curStrip._transitActive, 1500)
                check(cwP1.visible && !cwP1.pelletEaten && cwP1.opacity > 0.99 && !eatPel1.pelletEaten && eatPel1.opacity > 0.99,
                    "14g: intermediate empty pellet 1 must remain uneaten during transit 0 -> 3")
                check(cwRootReg._eatenPelletCount === cwTrPelBefore + 1 && curStrip._eatenPelletCount === strTrPelBefore + 1,
                    `14g: transit 0->3 must only clear destination empty pellet (1), got cw=${cwRootReg._eatenPelletCount - cwTrPelBefore} strip=${curStrip._eatenPelletCount - strTrPelBefore}`)

                // 14h. Corner-Wrap eatMarginT stays bounded to Pacman's physical radius on 3-slot long arm (no premature distant eat)
                const list3 = [
                    { id: 700, idx: 1, name: "", output: ws.screenName, is_active: true },
                    { id: 701, idx: 2, name: "", output: ws.screenName, is_active: false },
                    { id: 702, idx: 3, name: "", output: ws.screenName, is_active: false },
                ]
                NiriService.allWorkspaces = list3
                NiriService.currentOutputWorkspaces = list3
                NiriService.windows = [
                    { id: 7000, workspace_id: 700, is_focused: true, app_id: "kitty" },
                    { id: 7002, workspace_id: 702, is_focused: false, app_id: "kitty" },
                ]
                ws.doUpdateWorkspaceOccupied()
                tryVerify(() => cwRootReg.workspaceList.length === 3 && cwRootReg.activeIndex === 0, 1500)
                wait(40)
                const cw3P1 = findByName(cwWs, "cornerWrapPellet_1")
                cwRootReg.effectGhostSlot = 2
                cwRootReg.effectMode = "chase"
                const cw3PacSize = Math.max(10, Math.round(13 * cwWs.contentScale / 2) * 2)
                let cw3EatDistPx = -1
                for (let k = 1; k <= 200; ++k) {
                    cwRootReg._chaseProgress = k / 200.0
                    if (cw3P1.pelletEaten) {
                        const pacT = cwRootReg.activeEffectiveT
                        cw3EatDistPx = Math.abs(0.5 - pacT) * cwWs.totalPathLength
                        break
                    }
                }
                check(cw3EatDistPx >= 0 && cw3EatDistPx <= cw3PacSize * 0.55,
                    `14h(cw): 3-slot Corner-Wrap ate pellet too far away: dist=${cw3EatDistPx.toFixed(1)}px > pacHalf=${(cw3PacSize * 0.5).toFixed(1)}px`)
                cwRootReg.cancelMicroEffect()
                setMockNiriState(0, [0, 2, 4])
                tryVerify(() => curStrip.workspaceCount === 5, 1500)

                console.info("PACMAN_WORKSPACES_RUNTIME_PASS", checks)
            } catch (err) {
                console.error("PACMAN_WORKSPACES_RUNTIME_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 120
        running: true
        repeat: false
        onTriggered: test.run()
    }
}
"""


def run_runtime_tests() -> None:
    if not shutil.which("qs"):
        print("SKIP_OFFSCREEN_RUNTIME: qs unavailable")
        return

    with tempfile.TemporaryDirectory(prefix="alis-pacman-ws-rt-") as name:
        folder = Path(name)
        for entry in ["services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        stubs = {
            "modules/bar/StyledPopup.qml": make_panelwindow_free_stub("modules/bar/StyledPopup.qml"),
            "modules/common/widgets/ContextMenu.qml": make_panelwindow_free_stub("modules/common/widgets/ContextMenu.qml"),
        }
        copy_modules_with_stubs(ROOT / "modules", folder / "modules", stubs)

        cfg = folder / "config/alis"
        cfg.mkdir(parents=True)
        data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        data["panelFamily"] = "abyss"
        data["abyss"]["companion"]["enabled"] = False
        data["shellUpdates"]["enabled"] = False
        (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")

        (folder / "shell.qml").write_text(QML_TEST, encoding="utf-8")

        env = os.environ.copy()
        for k in ["WAYLAND_DISPLAY", "DISPLAY", "NIRI_SOCKET", "HYPRLAND_INSTANCE_SIGNATURE", "QS_CONFIG_PATH", "QS_CONFIG_NAME", "QS_MANIFEST"]:
            env.pop(k, None)
        env.update(
            QT_QPA_PLATFORM="offscreen",
            QT_QUICK_BACKEND="software",
            XDG_CONFIG_HOME=str(folder / "config"),
            XDG_STATE_HOME=str(folder / "state"),
            XDG_CACHE_HOME=str(folder / "cache"),
            XDG_DATA_HOME=str(folder / "data"),
        )
        res = subprocess.run(["qs", "-p", str(folder), "--no-color"], env=env, text=True, capture_output=True, timeout=35)
        log = res.stdout + res.stderr
        bad = [
            "PACMAN_WORKSPACES_RUNTIME_FAIL",
            "ReferenceError:",
            "TypeError:",
            "Binding loop",
            "Cannot assign",
            "Cannot override FINAL",
        ]
        if res.returncode != 0 or "PACMAN_WORKSPACES_RUNTIME_PASS" not in log or any(b in log for b in bad):
            print(log)
            raise SystemExit(1)
        for line in log.splitlines():
            if "PACMAN_WORKSPACES_RUNTIME_PASS" in line:
                print(line.strip())


if __name__ == "__main__":
    verify_static_contracts()
    run_runtime_tests()
