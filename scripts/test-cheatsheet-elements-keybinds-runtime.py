#!/usr/bin/env python3
"""Silent headless runtime test for Batch 2B:
1. Modern Elements tab (horizontal-first Flow legend, zero tile text overflow,
   520px narrow horizontal scroll, WCAG >= 5.0 contrast in Dark & Light modes,
   all 118 electron configs, inline inspector + filtering + Escape).
2. Cheatsheet cold-open native size on frame 0 (0px horizontal width/x delta,
   monotonic vertical slide without overshoot, kind-aware loading header).
3. Unified Keybinds (Wayland-safe modifier chips + interactive recorder,
   category filter pills + Disabled tab + one-click Re-enable, actionable
   conflict jump, layered Escape, Settings -> Keybinds handoff).
"""
from __future__ import annotations

import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]


def run_cli_ipc_and_kdl_checks() -> None:
    """Verify standalone Settings IPC dispatch (no double `call`) & Niri KDL round-trip."""
    # 1. Verify SettingsPageRegistry.openKeybindsPopup() passes valid argv to scripts/alis
    registry_src = (ROOT / "modules/settings/SettingsPageRegistry.qml").read_text(encoding="utf-8")
    if '"ipc", "call", "cheatsheet", "openKeybinds"' in registry_src:
        raise SystemExit("SettingsPageRegistry.openKeybindsPopup() still uses double-call `alis ipc call`")

    with tempfile.TemporaryDirectory(prefix="alis-batch2b-ipc-") as tmp:
        t = Path(tmp)
        fake_qs = t / "fake-qs"
        fake_qs.write_text(
            f"""#!/usr/bin/env bash
if [[ "$1" == "list" ]]; then
    echo "Instance 1: Config path: {ROOT}/shell.qml"
    exit 0
fi
printf 'QS_ARGV:'
printf ' [%s]' "$@"
printf '\\n'
""",
            encoding="utf-8",
        )
        fake_qs.chmod(0o755)
        env = os.environ.copy()
        env.pop("WAYLAND_DISPLAY", None)
        env.pop("DISPLAY", None)
        env["ALIS_QS_BIN"] = str(fake_qs)
        env["ALIS_CONFIG_DIR"] = str(ROOT)
        res = subprocess.run(
            [str(ROOT / "scripts/alis"), "cheatsheet", "openKeybinds", 'spawn "kitty"', "Kitty"],
            capture_output=True,
            text=True,
            env=env,
            timeout=15,
        )
        if res.returncode != 0:
            raise SystemExit(f"alis cheatsheet openKeybinds failed: rc={res.returncode} err={res.stderr}")
        expected_tail = '[call] [cheatsheet] [openKeybinds] [spawn "kitty"] [Kitty]'
        if expected_tail not in res.stdout or "[call] [call]" in res.stdout:
            raise SystemExit(f"Unexpected qs IPC argv: {res.stdout!r}")

    # 2. Verify niri-config.py get-binds / set-bind (re-enable) / remove-bind on isolated temp KDL
    with tempfile.TemporaryDirectory(prefix="alis-batch2b-kdl-") as tmp:
        cfg_dir = Path(tmp) / "niri"
        (cfg_dir / "config.d").mkdir(parents=True)
        binds_file = cfg_dir / "config.d/70-binds.kdl"
        binds_file.write_text(
            'binds {\n'
            '    Mod+Return { spawn "kitty"; }\n'
            '    // Mod+Shift+D repeat=false { toggle-overview; }\n'
            '}\n',
            encoding="utf-8",
        )
        (cfg_dir / "config.kdl").write_text('include "config.d/70-binds.kdl"\n', encoding="utf-8")
        env = os.environ.copy()
        env["XDG_CONFIG_HOME"] = tmp
        g1 = subprocess.run(["python3", str(ROOT / "scripts/niri-config.py"), "get-binds"], capture_output=True, text=True, env=env, timeout=15)
        if g1.returncode != 0:
            raise SystemExit(f"niri-config.py get-binds failed: {g1.stdout} {g1.stderr}")
        parsed1 = json.loads(g1.stdout)
        disabled = [b for b in parsed1["binds"] if b.get("commented")]
        if len(disabled) != 1 or disabled[0]["key_combo"] != "Mod+Shift+D":
            raise SystemExit(f"Expected 1 commented bind Mod+Shift+D, got: {disabled}")

        s1 = subprocess.run(
            ["python3", str(ROOT / "scripts/niri-config.py"), "set-bind", "Mod+Shift+D", "toggle-overview", "--options", "repeat=false"],
            capture_output=True,
            text=True,
            env=env,
            timeout=15,
        )
        if s1.returncode != 0 or '"success": true' not in s1.stdout:
            raise SystemExit(f"niri-config.py re-enable failed: {s1.stdout} {s1.stderr}")

        r1 = subprocess.run(["python3", str(ROOT / "scripts/niri-config.py"), "remove-bind", "Mod+Shift+D"], capture_output=True, text=True, env=env, timeout=15)
        if r1.returncode != 0 or '"success": true' not in r1.stdout:
            raise SystemExit(f"niri-config.py remove-bind failed: {r1.stdout} {r1.stderr}")

    print("BATCH2B_CLI_IPC_KDL_PASS")


def run_offscreen_components_test() -> None:
    shell_qml = r'''
import QtQuick
import QtQuick.Controls
import QtTest
import Quickshell
import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.functions
import qs.modules.cheatsheet
import qs.modules.settings
import "modules/cheatsheet/periodic_table.js" as PTable

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false

    FloatingWindow {
        id: hostWin
        visible: true
        implicitWidth: 1100
        implicitHeight: 750
        color: "#111318"

        Item {
            id: stage
            width: 920
            height: 700

            CheatsheetPeriodicTable {
                id: periodic
                anchors.fill: parent
            }

            CheatsheetKeybinds {
                id: keybinds
                anchors.fill: parent
                visible: false
            }
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true

        function check(cond, msg) {
            if (!cond) throw new Error(msg)
        }

        function findObj(node, name) {
            if (!node) return null
            if (node.objectName === name) return node
            const kids = node.children ?? []
            for (let i = 0; i < kids.length; i++) {
                const hit = findObj(kids[i], name)
                if (hit) return hit
            }
            if (node.contentItem) {
                const hit = findObj(node.contentItem, name)
                if (hit) return hit
            }
            return null
        }

        function findAll(node, pred, out, seen) {
            if (!node) return out
            const visited = seen ?? new Set()
            if (visited.has(node)) return out
            visited.add(node)
            if (pred(node)) out.push(node)
            const kids = node.children ?? []
            for (let i = 0; i < kids.length; i++)
                findAll(kids[i], pred, out, visited)
            if (node.contentItem && node.contentItem !== node)
                findAll(node.contentItem, pred, out, visited)
            return out
        }

        function runAll() {
            try {
                tryCompare(Config, "ready", true, 5000)
                wait(120)

                // ── 1. Dataset & 118 electron configurations ────────────────
                check(PTable.allElements.length === 118, "Expected 118 elements, got " + PTable.allElements.length)
                check(PTable.categoryOrder.length === 9, "Expected 9 IUPAC categories")
                check(!PTable.categoryOrder.includes("lanthanum") && !PTable.categoryOrder.includes("actinium"),
                    "Legacy Lanthanum/Actinium categories leaked into categoryOrder")
                for (let n = 1; n <= 118; n++) {
                    const cfg = PTable.getElectronConfig(n)
                    check(typeof cfg === "string" && cfg.length > 0, "Missing electron config for Z=" + n)
                }

                // ── 2. Horizontal-first Flow legend (centered wrapped rows, clickable) ──
                const legendFlow = findObj(periodic, "elementLegendFlow")
                check(legendFlow !== null, "elementLegendFlow not found")
                wait(80)
                const pills = []
                for (const key of ["all"].concat(PTable.categoryOrder)) {
                    const p = findObj(legendFlow, "elementLegendPill_" + key)
                    check(p !== null, "Missing legend pill " + key)
                    pills.push(p)
                }
                const firstRowY = pills[0].y
                const firstRowPills = pills.filter(p => Math.abs(p.y - firstRowY) < 2)
                check(firstRowPills.length >= 4,
                    "Legend must lay out horizontally before wrapping; row 1 only had " + firstRowPills.length + " pills")
                for (let i = 1; i < firstRowPills.length; i++) {
                    check(firstRowPills[i].x > firstRowPills[i - 1].x,
                        "Legend pills on row 1 are not laid out left-to-right")
                }

                function verifyLegendCentered(widthLabel) {
                    const byY = {}
                    for (const p of pills) {
                        const yk = Math.round(p.y)
                        if (!byY[yk]) byY[yk] = []
                        byY[yk].push(p)
                    }
                    for (const yk of Object.keys(byY)) {
                        const row = byY[yk].sort((a, b) => a.x - b.x)
                        const minVisX = row[0].mapToItem(legendFlow, 0, 0).x
                        const maxVisX = row[row.length - 1].mapToItem(legendFlow, row[row.length - 1].width, 0).x
                        const leftGap = minVisX
                        const rightGap = legendFlow.width - maxVisX
                        check(Math.abs(leftGap - rightGap) <= 3,
                            `Legend row y=${yk} (${widthLabel}) not centered: leftGap=${leftGap.toFixed(1)} rightGap=${rightGap.toFixed(1)}`)
                    }
                }
                verifyLegendCentered("920px")
                // Verify real mouseClick hits translated legend pill cleanly
                const noblePill = findObj(legendFlow, "elementLegendPill_nobleGas")
                mouseClick(noblePill)
                wait(30)
                check(periodic.activeCategory === "nobleGas", "mouseClick on centered nobleGas pill did not activate filter")
                mouseClick(findObj(legendFlow, "elementLegendPill_all"))
                wait(30)
                check(periodic.activeCategory === "all", "mouseClick on centered All pill did not reset filter")

                // ── 3. Zero tile text overflow & always-visible atomic numbers ──
                const tiles = findAll(periodic, n => n.element !== undefined && n.tileSize !== undefined && n.symbolInk !== undefined, [])
                check(tiles.length === 118, "Expected 118 real ElementTiles (no ghost empty RippleButtons), got " + tiles.length)
                const longNames = ["Rutherfordium", "Praseodymium", "Darmstadtium", "Roentgenium", "Lawrencium", "Oganesson"]
                for (const lname of longNames) {
                    const tile = tiles.find(t => t.element && t.element.name === lname)
                    check(tile !== undefined, "Tile missing for " + lname)
                    const nameItem = findObj(tile, "elementTileName")
                    const numItem = findObj(tile, "elementTileNumber")
                    check(nameItem !== null && numItem !== null, "Missing text items for " + lname)
                    check(numItem.visible === true, "Atomic number hidden on " + lname)
                    check(nameItem.elide === Text.ElideRight, "Name elide not ElideRight on " + lname)
                    check(nameItem.width <= tile.width, "Name overflows tile width on " + lname + ": " + nameItem.width + " > " + tile.width)
                }

                // ── 4. WCAG >= 5.0 contrast in Dark/OLED/Light/BrightLight across all 9 IUPAC groups & all 4 tile states ──
                const palettes = [
                    { name: "dark", darkmode: true, bg: "#111318", l1: "#191c20", primary: "#a7c8ff", onPrimary: "#06305f", pc: "#244777", onPc: "#d5e3ff", onSurf: "#e2e2e9", onSurfVar: "#c4c6d0" },
                    { name: "oled", darkmode: true, bg: "#000000", l1: "#090a0c", primary: "#a7c8ff", onPrimary: "#06305f", pc: "#244777", onPc: "#d5e3ff", onSurf: "#e2e2e9", onSurfVar: "#c4c6d0" },
                    { name: "light", darkmode: false, bg: "#f8f9ff", l1: "#f0f2f9", primary: "#2a5ea7", onPrimary: "#ffffff", pc: "#d6e3ff", onPc: "#001b3d", onSurf: "#191c20", onSurfVar: "#44474e" },
                    { name: "brightLight", darkmode: false, bg: "#ffffff", l1: "#f8f9fa", primary: "#1a73e8", onPrimary: "#ffffff", pc: "#d6e3ff", onPc: "#001b3d", onSurf: "#191c20", onSurfVar: "#44474e" }
                ]
                for (const pal of palettes) {
                    Appearance.m3colors.darkmode = pal.darkmode
                    Appearance.m3colors.m3background = pal.bg
                    Appearance.m3colors.m3surface = pal.bg
                    Appearance.m3colors.m3surfaceContainerLow = pal.l1
                    Appearance.m3colors.m3surfaceContainer = pal.l1
                    Appearance.m3colors.m3primary = pal.primary
                    Appearance.m3colors.m3onPrimary = pal.onPrimary
                    Appearance.m3colors.m3primaryContainer = pal.pc
                    Appearance.m3colors.m3onPrimaryContainer = pal.onPc
                    Appearance.m3colors.m3onSurface = pal.onSurf
                    Appearance.m3colors.m3onSurfaceVariant = pal.onSurfVar
                    wait(20)
                    const base = Appearance.colors.colLayer1Base
                    for (const cat of PTable.categoryOrder) {
                        const theme = PTable.categoryTheme(cat, base, Appearance.colors.colPrimary, ColorUtils)
                        const bgComp = ColorUtils.compositeOver(theme.tileBg, base)
                        const hovComp = ColorUtils.compositeOver(theme.tileHover, base)
                        const selComp = ColorUtils.compositeOver(theme.tileSelected, base)
                        const selHovComp = ColorUtils.compositeOver(theme.tileSelectedHover, base)
                        const ratios = [
                            ColorUtils.contrastRatio(theme.symbolColor, bgComp),
                            ColorUtils.contrastRatio(theme.subColor, bgComp),
                            ColorUtils.contrastRatio(theme.symbolColor, hovComp),
                            ColorUtils.contrastRatio(theme.subColor, hovComp),
                            ColorUtils.contrastRatio(theme.symbolColorSelected, selComp),
                            ColorUtils.contrastRatio(theme.subColorSelected, selComp),
                            ColorUtils.contrastRatio(theme.symbolColorSelected, selHovComp),
                            ColorUtils.contrastRatio(theme.subColorSelected, selHovComp)
                        ]
                        check(ratios.every(r => r >= 5.0),
                            `Contrast < 5.0 in ${pal.name}/${cat}: ${ratios.map(r => r.toFixed(2)).join(",")}`)
                    }
                }
                // Restore dark palette
                Appearance.m3colors.darkmode = true
                Appearance.m3colors.m3background = "#111318"
                Appearance.m3colors.m3surfaceContainerLow = "#191c20"
                wait(20)

                // ── 5. Inline Inspector + Search + Category Filter + Escape ──
                const goldTile = tiles.find(t => t.element.number === 79)
                check(goldTile !== undefined, "Gold tile missing")
                goldTile.elementActivated(goldTile.element)
                wait(20)
                const inspName = findObj(periodic, "inspectorElementName")
                const inspCfg = findObj(periodic, "inspectorElectronConfig")
                check(inspName.text === "Gold", "Inspector did not pin Gold: " + inspName.text)
                check(inspCfg.text.includes("4f¹⁴ 5d¹⁰ 6s¹"), "Inspector missing Gold electron config: " + inspCfg.text)

                periodic.activeCategory = "nobleGas"
                wait(20)
                check(periodic.matchCount === 7, "Expected 7 noble gases, got " + periodic.matchCount)
                const heTile = tiles.find(t => t.element.number === 2)
                check(!heTile.dimmed && goldTile.dimmed, "Category filter did not dim non-matching tiles")
                check(periodic.handleEscape() === true, "First Elements Escape should clear filter")
                check(periodic.activeCategory === "all", "Elements Escape did not reset category")
                check(periodic.handleEscape() === true, "Second Elements Escape should unpin Gold")
                check(periodic.pinnedElement === null, "Second Elements Escape did not clear pin")
                check(periodic.handleEscape() === false, "Final Elements Escape should return false to close popup")

                // ── 6. Narrow boundary width (520px popup => 436px content): horizontal scroll, sleek scrollbar, centered legend, bounded inspector ──
                const ogTile = tiles.find(t => t.element.number === 118)
                if (ogTile) ogTile.elementActivated(ogTile.element)
                stage.width = 436
                wait(80)
                const scroller = findObj(periodic, "periodicTableHorizontalScroller")
                check(scroller !== null, "periodicTableHorizontalScroller missing")
                check(periodic.tileSize >= 36, "tileSize dropped below 36px at narrow width: " + periodic.tileSize)
                check(scroller.contentWidth > scroller.width,
                    "Horizontal scroller did not activate at narrow width: contentWidth=" + scroller.contentWidth + " width=" + scroller.width)
                const hbar = scroller.ScrollBar.horizontal
                check(hbar !== null && hbar.height <= 16,
                    "Horizontal scrollbar too tall at narrow width: height=" + (hbar ? hbar.height : "null"))
                verifyLegendCentered("436px")
                const copyBtn = findObj(periodic, "inspectorCopySymbolBtn")
                const cfgRight = inspCfg.mapToItem(periodic, inspCfg.width, 0).x
                const copyLeft = copyBtn.mapToItem(periodic, 0, 0).x
                check(cfgRight <= copyLeft + 1,
                    "Long Oganesson electron config overflowed into Copy button at 436px: cfgRight=" + cfgRight + " copyLeft=" + copyLeft)
                periodic.pinnedElement = null
                stage.width = 920
                wait(80)
                verifyLegendCentered("920px-restored")

                // ── 7. Unified Keybinds: Recorder, Mod Chips, Action Selector, Disabled tab, Conflict, Escape, Handoff ──
                stage.width = 920
                periodic.visible = false
                keybinds.visible = true
                keybinds.canEdit = true
                NiriKeybinds.allBinds = [
                    { key_combo: "Super+Shift+Q", action: "quit", description: "Quit Niri", options: "", commented: false },
                    { key_combo: "Control+Alt+T", action: 'spawn "kitty"', description: "Open Terminal", options: "", commented: false },
                    { key_combo: "Mod+E", action: 'spawn "nautilus"', description: "File Manager", options: "", commented: false },
                    { key_combo: "Mod+Shift+D", action: "toggle-overview", description: "Old Overview", options: "repeat=false", commented: true }
                ]
                NiriKeybinds.enrichedCategories = [
                    { name: "Applications", binds: [1, 2] },
                    { name: "System", binds: [0, 3] }
                ]
                wait(60)

                // Verify Disabled category filter pill exists, filters to commented binds, and auto-resets when last disabled bind is re-enabled
                const disabledPill = findObj(keybinds, "keybindCategoryPill_disabled")
                check(disabledPill !== null, "Disabled category filter pill missing when commented binds exist")
                keybinds.selectedCategory = "disabled"
                wait(30)
                check(keybinds.visibleKeybindCount === 1, "Disabled tab should show 1 commented bind, got " + keybinds.visibleKeybindCount)
                const reenableBtn = findObj(keybinds, "reenableBindBtn")
                check(reenableBtn !== null && reenableBtn.visible, "One-click Re-enable button missing on disabled bind")
                NiriKeybinds.allBinds = NiriKeybinds.allBinds.map(b => Object.assign({}, b, { commented: false }))
                wait(30)
                check(keybinds.selectedCategory === "all" && keybinds.visibleKeybindCount === 4,
                    "selectedCategory did not auto-reset from vanished 'disabled' tab: " + keybinds.selectedCategory)
                // Restore disabled bind for subsequent checks
                NiriKeybinds.allBinds = NiriKeybinds.allBinds.map((b, i) => i === 3 ? Object.assign({}, b, { commented: true }) : b)
                wait(30)

                // Open Add drawer, verify Action mode selector is full-width (not crushed!)
                keybinds.addKeybindExpanded = true
                wait(120)
                const modeSel = findObj(keybinds, "shortcutActionModeSelector")
                check(modeSel !== null && modeSel.width >= 300,
                    "ShortcutActionBuilder ConfigSelectionArray collapsed: width=" + (modeSel ? modeSel.width : "null"))

                const addInput = findObj(keybinds, "addKeyComboInput")
                check(addInput !== null, "addKeyComboInput missing")
                addInput.toggleModifier("Mod")
                addInput.toggleModifier("Shift")
                check(addInput.comboText === "Mod+Shift", "Mod+Shift chips produced: " + addInput.comboText)
                check(!addInput.hasCompleteCombo, "Modifier-only combo must not be marked complete")
                const submitBtn = findObj(keybinds, "submitAddKeybindBtn")
                check(submitBtn !== null && !submitBtn.enabled, "Add button must stay disabled for modifier-only combo")

                addInput.startRecording()
                check(keybinds.capturingKey === true, "capturingKey should be true while recording")
                // Escape layer 1: cancels recording while keeping Add drawer open
                check(keybinds.handleEscape() === true, "Escape layer 1 should cancel recording")
                check(keybinds.capturingKey === false && keybinds.addKeybindExpanded === true, "Escape layer 1 broke drawer state")

                // Real Qt keyClick delivery into captureScope (K and Tab) + shifted digit Shift+1 (Key_Exclam)
                addInput.startRecording()
                wait(40)
                keyClick(Qt.Key_K)
                wait(30)
                check(addInput.comboText === "Mod+Shift+K" && !keybinds.capturingKey, "Real keyClick K failed: " + addInput.comboText)

                addInput.comboText = ""
                addInput.toggleModifier("Mod")
                addInput.startRecording()
                wait(40)
                keyClick(Qt.Key_Tab)
                wait(30)
                check(addInput.comboText === "Mod+Tab" && !keybinds.capturingKey, "Real keyClick Tab failed: " + addInput.comboText)

                addInput.comboText = ""
                addInput.toggleModifier("Mod")
                addInput.startRecording()
                check(addInput.handleCapturedKey(Qt.Key_Exclam, Qt.ShiftModifier, "!") === true, "Recorder failed to capture Shift+1 (Key_Exclam)")
                check(addInput.comboText === "Mod+Shift+1", "Expected Mod+Shift+1, got " + addInput.comboText)

                // Re-recording Ctrl+K over existing Mod+Shift+1 replaces old modifiers cleanly
                addInput.startRecording()
                check(addInput.handleCapturedKey(Qt.Key_K, Qt.ControlModifier, "k") === true, "Re-record Ctrl+K failed")
                check(addInput.comboText === "Ctrl+K", "Re-record leaked old modifiers: " + addInput.comboText)

                // Focusing comboField cancels active recording
                addInput.startRecording()
                findObj(addInput, "keyComboTextField").forceActiveFocus()
                wait(30)
                check(!addInput.recording && !keybinds.capturingKey, "Focusing comboField did not cancel recording")

                // Canonical conflict detection (Super vs Mod, modifier order, Control vs Ctrl) + jumpToConflict
                check(keybinds.findConflict("Mod+Shift+Q") !== null, "findConflict missed Mod+Shift+Q vs Super+Shift+Q")
                check(keybinds.findConflict("Shift+Mod+Q") !== null, "findConflict missed Shift+Mod+Q vs Super+Shift+Q")
                check(keybinds.findConflict("Ctrl+Alt+T") !== null, "findConflict missed Ctrl+Alt+T vs Control+Alt+T")
                addInput.comboText = "Mod+E"
                wait(20)
                check(addInput.conflict !== null && addInput.conflict.combo === "Mod+E", "Conflict not detected for Mod+E")
                const conflictBar = findObj(keybinds, "keyComboConflictBar")
                check(conflictBar !== null && conflictBar.visible, "Conflict bar not visible")
                keybinds.jumpToConflict(addInput.conflict.combo)
                wait(20)
                check(!keybinds.addKeybindExpanded && keybinds.searchText === "Mod+E" && keybinds.visibleKeybindCount === 1,
                    "jumpToConflict failed: expanded=" + keybinds.addKeybindExpanded + " search=" + keybinds.searchText + " count=" + keybinds.visibleKeybindCount)

                // SettingsPageRegistry.iconForPage(9) null-safety on retired Shortcuts slot
                check(SettingsPageRegistry.iconForPage(9) === "settings", "iconForPage(9) must safely return 'settings'")

                // Escape layers: expandedRow -> addDrawer -> search -> false
                keybinds.expandedRowKey = "Applications:1:Mod+E"
                keybinds.expandedRowMode = "editing"
                keybinds.addKeybindExpanded = true
                check(keybinds.handleEscape() === true && keybinds.expandedRowKey === "", "Escape did not collapse expanded edit row")
                check(keybinds.handleEscape() === true && !keybinds.addKeybindExpanded, "Escape did not collapse add drawer")
                check(keybinds.handleEscape() === true && keybinds.searchText === "", "Escape did not clear search text")
                check(keybinds.handleEscape() === false, "Final Keybinds Escape should return false")

                // Settings -> Keybinds handoff (in-shell overlay mode)
                GlobalStates.settingsOverlayOpen = true
                GlobalStates.cheatsheetOpen = false
                if (Persistent.states?.cheatsheet) Persistent.states.cheatsheet.tabIndex = 1
                AppLauncher.prepareShortcutForCommand("kitty", "Kitty")
                check(SettingsPageRegistry.navigateToKey("shortcuts", "") === true, "navigateToKey('shortcuts') returned false")
                wait(40)
                check(GlobalStates.settingsOverlayOpen === false, "Settings overlay did not close on Keybinds handoff")
                check(GlobalStates.cheatsheetOpen === true, "Cheatsheet did not open on Keybinds handoff")
                check((Persistent.states?.cheatsheet?.tabIndex ?? -1) === 0, "Keybinds handoff did not select tabIndex 0")
                check(keybinds.addKeybindExpanded === true, "Keybinds did not expand Add drawer for pending shortcut")

                // Boundary width check on Keybinds (520px and 1500px)
                stage.width = 520
                wait(40)
                stage.width = 1500
                wait(40)

                console.info("BATCH2B_OFFSCREEN_PASS", "elements+legend+contrast+inspector+keybinds+recorder+conflict+escape+handoff")
            } catch (err) {
                console.error("BATCH2B_OFFSCREEN_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer { interval: 100; running: true; onTriggered: tc.runAll() }
}
'''
    if not shutil.which("qs"):
        print("SKIP: qs binary unavailable for Batch 2B components runtime test")
        return
    with tempfile.TemporaryDirectory(prefix="alis-batch2b-offscreen-") as tmp:
        folder = Path(tmp)
        for entry in ["modules", "services", "GlobalStates.qml", "qmldir", "assets",
                      "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(shell_qml, encoding="utf-8")
        with private_wayland(folder) as env:
            if env is None:
                print("SKIP: Private Wayland unavailable for Batch 2B components runtime test")
                return
            cfg = folder / "config/illogical-impulse"
            cfg.mkdir(parents=True, exist_ok=True)
            (cfg / "config.json").write_text((ROOT / "defaults/config.json").read_text(encoding="utf-8"), encoding="utf-8")
            env["QSG_RHI_BACKEND"] = "opengl"
            res = run_qs(folder, env, 35)
            errors = ["BATCH2B_OFFSCREEN_FAIL", "Binding loop", "ReferenceError:", "TypeError:", "Failed to load configuration"]
            if res.returncode != 0 or "BATCH2B_OFFSCREEN_PASS" not in res.stdout or any(e in res.stdout for e in errors):
                print(res.stdout)
                raise SystemExit("Batch 2B components runtime test failed")
            for line in res.stdout.splitlines():
                if "BATCH2B_OFFSCREEN_PASS" in line:
                    print(line)


def run_cold_open_geometry_test() -> None:
    shell_qml = r'''
import QtQuick
import QtQuick.Controls
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    AbyssPerimeter { id: perimeter }

    TestCase {
        id: tc
        when: false
        optional: true

        function check(cond, msg) {
            if (!cond) throw new Error(msg)
        }

        function find(item, pred) {
            if (!item) return null
            if (pred(item)) return item
            for (const c of item.children ?? []) {
                const hit = find(c, pred)
                if (hit) return hit
            }
            if (item.contentItem && item.contentItem !== item) {
                const hit = find(item.contentItem, pred)
                if (hit) return hit
            }
            return null
        }

        function runChecks() {
            try {
                tryCompare(Config, "ready", true, 5000)
                GlobalStates.deferredPanelsReady = true
                tryVerify(() => perimeter.outputHosts.length > 0, 5000)
                const host = perimeter.outputHosts[0]
                const utility = find(host.contentItem, i => i.identity === "utility" && i.contentItem !== undefined)
                check(utility !== null, "utility AbyssBodyHost not found")
                check(utility.monotonicNotificationReveal === true, "utility must enable monotonicNotificationReveal")
                check(utility.stableContentSize === true, "utility must keep stableContentSize")

                // Cold-open Cheatsheet and sample surface width/x across the entire vertical slide
                const widths = []
                const xs = []
                let maxProgress = 0
                if (Persistent.states?.cheatsheet) Persistent.states.cheatsheet.tabIndex = 0
                GlobalStates.cheatsheetOpen = true

                check(utility.loadingTitle === "Keybinds", "Expected kind-aware loadingTitle 'Keybinds', got: " + utility.loadingTitle)
                check(utility.loadingIcon === "keyboard", "Expected kind-aware loadingIcon 'keyboard', got: " + utility.loadingIcon)

                const deadline = Date.now() + 5000
                while (Date.now() < deadline) {
                    const surf = utility.record?.surface
                    if (surf && surf.width > 1) {
                        widths.push(surf.width)
                        xs.push(surf.x)
                    }
                    if (utility.progress > maxProgress)
                        maxProgress = utility.progress
                    if (utility.ready && utility.progress >= 0.999)
                        break
                    wait(16)
                }
                check(utility.ready && utility.progress >= 0.999,
                    "Cheatsheet cold open did not settle: ready=" + utility.ready + " progress=" + utility.progress)
                check(widths.length >= 2, "Insufficient geometry samples during cold open: " + widths.length)
                const minW = Math.min(...widths), maxW = Math.max(...widths)
                const minX = Math.min(...xs), maxX = Math.max(...xs)
                check(maxW - minW < 0.5, "Cheatsheet expanded horizontally during cold open: minW=" + minW + " maxW=" + maxW)
                check(maxX - minX < 0.5, "Cheatsheet shifted horizontally during cold open: minX=" + minX + " maxX=" + maxX)
                check(maxProgress <= 1.001, "Monotonic vertical slide overshot progress=" + maxProgress)

                // Verify standalone scale stays locked to 1 and AbyssPerimeter Escape layers over active recording
                const feature = utility.contentItem.item.feature
                check(feature !== null && feature.presentationContent.scale === 1,
                    "Cheatsheet presentationContent.scale must remain 1")
                const kb = feature.activePage
                check(kb !== null && kb.objectName === "cheatsheetKeybinds", "Keybinds page not active")
                kb.canEdit = true
                kb.addKeybindExpanded = true
                wait(60)
                const addIn = find(kb, i => i.objectName === "addKeyComboInput")
                check(addIn !== null, "addKeyComboInput missing in AbyssPerimeter")
                addIn.startRecording()
                wait(40)
                const escFallback = find(host.contentItem, i => i.objectName === "perimeterEscapeFallback")
                check(escFallback !== null, "perimeterEscapeFallback missing")
                escFallback.triggerEscape()
                wait(30)
                check(!kb.capturingKey && kb.addKeybindExpanded && GlobalStates.cheatsheetOpen,
                    "Perimeter Escape did not cancel only recording")
                escFallback.triggerEscape()
                wait(30)
                check(!kb.addKeybindExpanded && GlobalStates.cheatsheetOpen,
                    "Second Perimeter Escape did not close only Add drawer")
                escFallback.triggerEscape()
                tryVerify(() => !GlobalStates.cheatsheetOpen, 2000)
                tryVerify(() => !utility.visualResident && !utility.ready, 3500)

                // Reopen on Elements tab (tabIndex=1) after Session and verify 0px horizontal jump
                GlobalStates.sessionOpen = true
                tryVerify(() => utility.ready && utility.progress >= 0.999, 4000)
                GlobalStates.sessionOpen = false
                tryVerify(() => !utility.visualResident && !utility.ready, 3500)
                if (Persistent.states?.cheatsheet) Persistent.states.cheatsheet.tabIndex = 1
                const elWidths = []
                GlobalStates.cheatsheetOpen = true
                check(utility.loadingTitle === "Elements", "Expected loadingTitle 'Elements', got: " + utility.loadingTitle)
                check(utility.loadingIcon === "experiment", "Expected loadingIcon 'experiment', got: " + utility.loadingIcon)
                const elDeadline = Date.now() + 5000
                while (Date.now() < elDeadline) {
                    const surf = utility.record?.surface
                    if (surf && surf.width > 1) elWidths.push(surf.width)
                    if (utility.ready && utility.progress >= 0.999) break
                    wait(16)
                }
                check(utility.ready && elWidths.length >= 2 && (Math.max(...elWidths) - Math.min(...elWidths)) < 0.5,
                    "Elements cold open after Session expanded horizontally: " + JSON.stringify(elWidths))
                GlobalStates.cheatsheetOpen = false
                tryVerify(() => !utility.visualResident && !utility.ready, 3500)

                console.info("BATCH2B_COLD_OPEN_PASS", JSON.stringify({
                    samples: widths.length,
                    width: Math.round(maxW),
                    widthDelta: Number((maxW - minW).toFixed(3)),
                    xDelta: Number((maxX - minX).toFixed(3)),
                    maxProgress: Number(maxProgress.toFixed(4))
                }))
            } catch (err) {
                console.error("BATCH2B_COLD_OPEN_FAIL", err.message, err.stack)
            }
            Qt.quit()
        }
    }

    Timer { interval: 100; running: true; onTriggered: tc.runChecks() }
}
'''
    if not shutil.which("qs"):
        print("SKIP: qs binary unavailable for cold-open geometry test")
        return
    with tempfile.TemporaryDirectory(prefix="alis-batch2b-coldopen-") as tmp:
        folder = Path(tmp)
        for entry in ["modules", "services", "GlobalStates.qml", "qmldir", "assets",
                      "scripts", "defaults", "translations"]:
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(shell_qml, encoding="utf-8")
        with private_wayland(folder) as env:
            if env is None:
                print("SKIP: Private Wayland unavailable for cold-open geometry test")
                return
            cfg = folder / "config/illogical-impulse"
            cfg.mkdir(parents=True, exist_ok=True)
            data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            data["enabledPanels"] = ["iiCheatsheet", "iiShellUpdate", "abyssSessionScreen"]
            data["abyss"]["companion"]["enabled"] = False
            (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")
            env["QSG_RHI_BACKEND"] = "opengl"
            res = run_qs(folder, env, 30)
            errors = ["BATCH2B_COLD_OPEN_FAIL", "Binding loop", "ReferenceError:", "TypeError:", "Failed to load configuration"]
            if res.returncode != 0 or "BATCH2B_COLD_OPEN_PASS" not in res.stdout or any(e in res.stdout for e in errors):
                print(res.stdout)
                raise SystemExit("Batch 2B cold-open geometry test failed")
            for line in res.stdout.splitlines():
                if "BATCH2B_COLD_OPEN_PASS" in line:
                    print(line)


def main() -> None:
    run_cli_ipc_and_kdl_checks()
    run_offscreen_components_test()
    run_cold_open_geometry_test()
    print("BATCH2B_RUNTIME_ALL_PASS")


if __name__ == "__main__":
    main()
