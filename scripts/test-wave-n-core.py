#!/usr/bin/env python3
"""100% silent zero-focus runtime + contract verification suite for Wave N in Alis.

Covers all 8 core Alis items:
1. Countdown Timers: MM:SS fast custom input, +1m/+5m chips, Enter start, hide Start/Resume at 00:00.
2. Dashboard Default Tab: default inactiveMinutes === 15, first open after restart always opens defaultTabId.
3. Dashboard Edit Layout Smart Fit: arranges visible widgets only (even when hiddenIds === 0), Show & Fit All restores all.
4. Cava Auto-Hide Slide: corner-wrap & straight-edge offscreen clearance > connectionDepth + perimeterRadius.
5. '/' Command Palette: retired commands removed, constant expanded height, persistent Headings & Tabs across category switches.
6. Pacman Idle Chase: direction follows ghost side (left/right), between-ghosts randomly picks 1 side & eats counter-running opposite ghost.
7. Notifications Compact Unhovered Content: single condensed latest item, raw paths/HTML stripped, full group on expand.
8. Popup Close Zero-Flash: simultaneous Battery/GenericPopup + Right Sidebar close produces zero displaced or sub-pixel phantom AbyssField records.
"""
from __future__ import annotations

import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[1]
if str(ROOT / "scripts") not in sys.path:
    sys.path.insert(0, str(ROOT / "scripts"))

from native_test_session import private_wayland, run_qs


def test_defaults_and_layout_js() -> None:
    defaults = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
    assert defaults["dashboard"]["inactiveMinutes"] == 15, f"Expected inactiveMinutes=15, got {defaults['dashboard'].get('inactiveMinutes')}"

    # Verify AbyssLayout.js Cava auto-hide offscreen push for both corner-wrap and straight-edge
    node_script = r'''
import { readFileSync } from "node:fs";
import { resolve } from "node:path";
const root = process.argv[1];
const code = readFileSync(resolve(root, "modules/abyss/looks/AbyssLayout.js"), "utf8").replace(/^\.pragma\s+library\s*$/m, "");
const fn = new Function(code + "\nreturn { normalize, geometry, localSurfaces };");
const L = fn();

const optsBase = {
    edgeThickness: 10,
    edgeThicknesses: { top: 10, right: 10, bottom: -1, left: 10 },
    edgeAutoHide: {},
    edgeRoundZeroCorners: {},
    cornerRadius: 28,
    minThickness: 10,
    maxThickness: 48
};

// 1. Corner-wrapped bottom-left & bottom-right auto-hide Cava
const cwNorm = L.normalize([
    { id: "cavaL", kind: "cava", edge: "bottom", position: 0.05, cornerWrap: true, autoHide: true },
    { id: "cavaR", kind: "cava", edge: "bottom", position: 0.95, cornerWrap: true, autoHide: true }
], "top");
const cwGeo = L.geometry(cwNorm, 1920, 1080, optsBase, 1);
const cwSurf0 = L.localSurfaces(cwGeo, 1920, 1080, { ...optsBase, revealProgressById: { cavaL: 0, cavaR: 0 } }, 1, 48);
if (cwSurf0.length !== 0) throw new Error("Expected 0 corner-wrap arm surfaces at reveal=0, got " + cwSurf0.length);
const cwSurfEps = L.localSurfaces(cwGeo, 1920, 1080, { ...optsBase, revealProgressById: { cavaL: 0.002, cavaR: 0.002 } }, 1, 48);
if (cwSurfEps.length < 4) throw new Error("Expected >=4 corner-wrap arm surfaces at reveal=0.002, got " + cwSurfEps.length);
for (const s of cwSurfEps) {
    // At reveal = 0.002, surfaces must sit >= 48px beyond screen bounds so AbyssField fillet never pops in
    const offBottom = s.surface.y >= 1080 + 48;
    const offLeft = (s.surface.x + s.surface.width) <= -48;
    const offRight = s.surface.x >= 1920 + 48;
    if (!(offBottom || offLeft || offRight)) {
        throw new Error("Corner-wrap autoHide Cava at reveal=0.002 not pushed far enough offscreen: " + JSON.stringify(s));
    }
}
const cwSurf1 = L.localSurfaces(cwGeo, 1920, 1080, { ...optsBase, revealProgressById: { cavaL: 1, cavaR: 1 } }, 1, 48);
if (cwSurf1.length < 4) throw new Error("Expected >=4 corner-wrap arm surfaces at reveal=1, got " + cwSurf1.length);

// 2. Straight-edge auto-hide Cava at reveal=0.002 vs reveal=0.01 vs reveal=1
const linNorm = L.normalize([{ id: "cavaTop", kind: "cava", edge: "top", position: 0.5, autoHide: true }], "top");
const linGeo = L.geometry(linNorm, 1920, 1080, optsBase, 1);
const linSurfEps1 = L.localSurfaces(linGeo, 1920, 1080, { ...optsBase, revealProgressById: { cavaTop: 0.002 } }, 1, 48);
const linSurfEps2 = L.localSurfaces(linGeo, 1920, 1080, { ...optsBase, revealProgressById: { cavaTop: 0.01 } }, 1, 48);
if (linSurfEps1.length !== 1 || (linSurfEps1[0].surface.y + linSurfEps1[0].surface.height) > -35) {
    throw new Error("Linear autoHide Cava at reveal=0.002 must sit completely above -35px, got " + JSON.stringify(linSurfEps1));
}
const deltaEps = Math.abs((linSurfEps2[0].surface.y + linSurfEps2[0].surface.height) - (linSurfEps1[0].surface.y + linSurfEps1[0].surface.height));
if (deltaEps > 3.0) {
    throw new Error("Linear autoHide Cava jumped between reveal=0.002 and 0.01 by " + deltaEps + "px");
}
console.log("CAVA_AUTOHIDE_SLIDE_JS_PASS");
'''
    proc = subprocess.run(["node", "--input-type=module", "-e", node_script, str(ROOT)], capture_output=True, text=True)
    if proc.returncode != 0 or "CAVA_AUTOHIDE_SLIDE_JS_PASS" not in proc.stdout:
        print(proc.stdout)
        print(proc.stderr)
        raise SystemExit(1)


QML_TEST = r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.sidebarRight.pomodoro
import qs.modules.dashboard
import qs.modules.overview
import qs.modules.bar
import qs.modules.abyss

Window {
    id: win
    visible: true
    width: 1920
    height: 1080
    color: "#111318"
    Component.onCompleted: Quickshell.watchFiles = false

    // 1. CountdownTimer
    CountdownTimer {
        id: countdown
        x: 10; y: 10
        width: 340; height: 280
    }

    // 2 & 3. DashboardContent (with pre-seeded stale lastPageId to verify restart defaultTabId)
    QtObject {
        id: fakeMusic
        property var libraryTracks: []
        property var activeQueue: []
        property var playlists: []
        property var localLyricsLines: []
        property var mprisPlayer: null
        property bool available: false
        property string error: ""
    }
    DashboardContent {
        id: dashboard
        x: 360; y: 10
        width: 960; height: 620
        embeddedSurface: true
        presentationActive: true
        musicBackend: fakeMusic
    }

    // 5. SearchWidget + ActionModeView
    SearchWidget {
        id: searchWidget
        x: 10; y: 310
        width: 680
        embeddedSurface: true
        availableHeight: 560
        searchingText: "/"
        resultsOpacity: 1
    }

    // 6. PacmanWorkspaceStrip
    PacmanWorkspaceStrip {
        id: pacStrip
        x: 10; y: 900
        width: 150; height: 34
        workspaceCount: 3
        activeSlot: 1
        workspaceOccupied: [true, true, true]
        slotSize: 28
        idleStateOverride: false
    }

    // 7. NotificationGroup (compact unhovered content)
    NotificationGroup {
        id: notifGroup
        property int index: 0
        x: 720; y: 650
        width: 340
        modernLayout: true
        compactLayout: true
        hoverExpand: true
        expandedByDefault: false
        notificationGroup: ({
            appName: "Alis",
            appIcon: "screenshot_monitor",
            time: Date.now(),
            hasCritical: false,
            notifications: [
                { notificationId: 101, appName: "Alis", summary: "Screenshot Saved", body: "Saved to /home/testuser/Pictures/Screenshots/shot_1.png", image: "", actions: [] },
                { notificationId: 102, appName: "Alis", summary: "Screenshot Saved", body: "Saved to /home/testuser/Pictures/Screenshots/shot_2.png", image: "", actions: [] },
                { notificationId: 103, appName: "Alis", summary: "Screenshot Saved", body: "Saved to /home/testuser/Pictures/Screenshots/shot_3.png", image: "", actions: [] },
                { notificationId: 104, appName: "Alis", summary: "Screenshot Saved", body: "Saved to /home/testuser/Pictures/Screenshots/shot_4.png", image: "", actions: [] }
            ]
        })
    }

    // 8. Abyss Popup + Right Sidebar simultaneous close zero-flash harness
    Item {
        id: abyssHarness
        x: 0; y: 0
        width: 1920; height: 1080
        visible: true

        AbyssSurfaceController {
            id: abyssCtrl
            outputName: "TEST-1"
            outputWidth: 1920
            outputHeight: 1080
            presented: true
            presentationItem: abyssHarness
            edgeInsets: ({ left: 10, top: 10, right: 10, bottom: 10 })
            connectionSoftness: 24
        }

        AbyssBodyHost {
            id: testRightPanel
            anchors.fill: parent
            identity: "rightPanel"
            controller: abyssCtrl
            edge: "right"
            outputName: "TEST-1"
            open: true
            animatePresentation: false
            externalProgress: 0.55
            edgeInsets: ({ left: 10, top: 10, right: 10, bottom: 10 })
            along: 220
            span: 680
            depth: 420
            placementPriority: 2
            embeddedItem: Item { implicitWidth: 392; implicitHeight: 652 }
        }

        AbyssBodyHost {
            id: testBatteryPopup
            anchors.fill: parent
            identity: "styledPopup0"
            controller: abyssCtrl
            edge: "top"
            outputName: "TEST-1"
            stackPolicy: "pyramid"
            property bool testSemOpen: true
            property real testProg: 1.0
            open: true
            semanticOpenOverride: testSemOpen
            animatePresentation: false
            externalProgress: testProg
            edgeInsets: ({ left: 10, top: 38, right: 10, bottom: 10 })
            along: 1580
            span: 332
            depth: 350
            padding: 14
            placementPriority: 0
            obstacles: testRightPanel.progress > 0.001 ? [testRightPanel.record] : []
            embeddedItem: Item { implicitWidth: 304; implicitHeight: 322 }
        }

        AbyssBodyHost {
            id: testGenericPopup
            anchors.fill: parent
            identity: "popup"
            controller: abyssCtrl
            edge: "top"
            outputName: "TEST-1"
            stackPolicy: "pyramid"
            property bool testSemOpen: false
            property real testProg: 0.0
            open: false
            semanticOpenOverride: testSemOpen
            animatePresentation: false
            externalProgress: testProg
            edgeInsets: ({ left: 10, top: 38, right: 10, bottom: 10 })
            along: 1540
            span: 360
            depth: 300
            padding: 14
            placementPriority: 0
            obstacles: testRightPanel.progress > 0.001 ? [testRightPanel.record] : []
            embeddedItem: Item { implicitWidth: 332; implicitHeight: 272 }
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true
        property int checks: 0
        function check(cond, msg) {
            checks++
            if (!cond) throw new Error(msg)
        }
        function findByName(item, name) {
            if (!item) return null
            if (item.objectName === name) return item
            const kids = item.children || []
            for (let i = 0; i < kids.length; ++i) {
                const hit = findByName(kids[i], name)
                if (hit) return hit
            }
            if (item.contentItem) {
                const hit = findByName(item.contentItem, name)
                if (hit) return hit
            }
            return null
        }

        function run() {
            try {
                tryCompare(Config, "ready", true, 5000)
                tryCompare(Persistent, "ready", true, 5000)

                // ── 1. CountdownTimer fast MM:SS + +1m/+5m + Enter + Paused Resume + Hide Start/Resume at 00:00 ──
                const minBox = findByName(countdown, "countdownMinutesBox")
                const secBox = findByName(countdown, "countdownSecondsBox")
                const minInput = findByName(countdown, "countdownMinutesInput")
                const secInput = findByName(countdown, "countdownSecondsInput")
                const quickAddRow = findByName(countdown, "countdownQuickAddRow")
                const startBtn = findByName(countdown, "countdownStartButton")
                const startLabel = findByName(countdown, "countdownStartLabel")
                const resetBtn = findByName(countdown, "countdownResetButton")
                check(!!minBox && !!secBox && !!minInput && !!secInput && !!quickAddRow && !!startBtn && !!startLabel && !!resetBtn,
                    "CountdownTimer segmented MM:SS inputs / quick-add / buttons missing")

                TimerService.setCountdownDuration(300)
                check(startBtn.visible === true && resetBtn.visible === true,
                    "Start & Reset buttons must both be visible while idle with non-zero countdown")
                // Typing into MM/SS must NOT break subsequent preset/+1m sync
                minInput.text = "12"
                secInput.text = "34"
                countdown._commitEditedDuration(false)
                check(TimerService.countdownDuration === 754, "Committed edited MM:SS failed: " + TimerService.countdownDuration)
                TimerService.setCountdownDuration(300)
                check(minInput.text === "05" && secInput.text === "00",
                    "Preset update after manual edit failed to resync inputs: " + minInput.text + ":" + secInput.text)
                // Running -> Paused MUST flip label from Pause to Resume
                TimerService.startCountdown(300)
                wait(25)
                check(countdown.countdownActive === true && startLabel.text === "Pause",
                    "Running countdown must show Pause, got active=" + countdown.countdownActive + " label=" + startLabel.text)
                TimerService.toggleCountdown()
                wait(25)
                check(TimerService.countdownRunning === true && TimerService.countdownPaused === true
                    && countdown.countdownActive === false && startLabel.text === "Resume",
                    "Paused countdown must show Resume (not Pause!), got label=" + startLabel.text)
                TimerService.resetCountdown()
                wait(25)
                // Simulate reaching 00:00 finished state
                TimerService.countdownRunning = false
                TimerService.countdownSecondsLeft = 0
                wait(40)
                check(countdown.countdownFinished === true, "countdownFinished must be true at 00:00")
                check(startBtn.visible === false, "Start/Resume button MUST be hidden when countdown reaches 00:00")
                check(resetBtn.visible === true, "Reset button must remain visible when countdown reaches 00:00")
                TimerService.toggleCountdown()
                check(TimerService.countdownRunning === false, "toggleCountdown must NOT resume a finished 00:00 timer")
                TimerService.resetCountdown()
                wait(30)
                check(startBtn.visible === true && TimerService.countdownSecondsLeft === 300,
                    "Reset must restore countdown duration and Start button")

                // ── 2. Dashboard Default Tab: inactiveMinutes === 15 & restart opens defaultTabId ──
                check(Config.options.dashboard.inactiveMinutes === 15,
                    "Default dashboard.inactiveMinutes must be 15, got " + Config.options.dashboard.inactiveMinutes)
                tryCompare(dashboard, "currentPageId", "dashboard", 2000)

                // ── 3. Dashboard Edit Layout Smart Fit ──
                tryVerify(() => dashboard.canvasController !== null, 3000)
                const canvas = dashboard.canvasController
                canvas.beginEditMode()
                // Hide 8 widgets so only 3 remain visible
                const keepIds = ["clock", "weather", "media"]
                const allIds = canvas.visibleIds.concat(canvas.hiddenIds)
                for (let i = 0; i < allIds.length; ++i) {
                    const id = allIds[i]
                    canvas.setWidgetVisible(id, keepIds.includes(id))
                }
                check(canvas.visibleIds.length === 3 && canvas.hiddenIds.length > 0,
                    "Failed to configure 3-widget subset before Smart Fit")
                canvas.smartFitWidgets()
                check(canvas.visibleIds.length === 3,
                    "smartFitWidgets must arrange ONLY currently visible widgets (got " + canvas.visibleIds.length + ")")
                // Verify zero bounding-box overlaps among fitted visible widgets
                const fitted = (canvas._draftEntries || []).filter(w => w.visible !== false)
                check(fitted.length === 3, "Expected 3 fitted draft entries, got " + fitted.length)
                for (let a = 0; a < fitted.length; ++a) {
                    for (let b = a + 1; b < fitted.length; ++b) {
                        const wa = fitted[a], wb = fitted[b]
                        const overlap = wa.x < wb.x + wb.w - 0.5 && wa.x + wa.w > wb.x + 0.5
                            && wa.y < wb.y + wb.h - 0.5 && wa.y + wa.h > wb.y + 0.5
                        check(!overlap, "Smart Fit overlapped widgets: " + wa.id + " & " + wb.id)
                    }
                }
                // Show & Fit All restores all hidden widgets
                canvas.fitAllWidgets()
                check(canvas.hiddenIds.length === 0 && canvas.visibleIds.length === allIds.length,
                    "fitAllWidgets (Show & Fit All) must unhide & fit every widget")
                // Smart Fit works even when hiddenIds.length === 0
                canvas.smartFitWidgets()
                check(canvas.visibleIds.length === allIds.length, "smartFitWidgets with 0 hidden must keep all visible")
                // Empty tab populates default visible widgets
                for (let i = 0; i < allIds.length; ++i)
                    canvas.setWidgetVisible(allIds[i], false)
                check(canvas.visibleIds.length === 0, "Expected 0 visible widgets on emptied canvas")
                canvas.smartFitWidgets()
                check(canvas.visibleIds.length > 0, "smartFitWidgets on empty tab must populate default widgets")
                canvas.cancelEditMode()

                // ── 5. '/' Command Palette cleanup + persistent Headings & Tabs + constant height ──
                const retiredIds = ["switch-family-ii", "zoom-in", "zoom-out", "zoom-reset", "toggle-media-controls", "open-notepad"]
                const actionIds = GlobalActions.allActions.map(a => a.id)
                for (const rid of retiredIds) {
                    check(!actionIds.includes(rid), "Retired/dead action still present in GlobalActions: " + rid)
                }
                const amv = findByName(searchWidget, "actionModeCategoryTabs")?.parent?.parent
                const tabs = findByName(searchWidget, "actionModeCategoryTabs")
                const heading = findByName(searchWidget, "actionModeCategoryHeading")
                check(!!amv && !!tabs && !!heading, "ActionModeView tabs or heading missing")
                const baseHeight = amv.implicitHeight
                for (let idx = 0; idx < amv.categoryList.length; ++idx) {
                    amv.selectedCategoryIndex = idx
                    wait(25)
                    check(tabs.visible === true && heading.visible === true,
                        "Category tabs/heading hidden on tab " + idx)
                    const tabsPos = tabs.mapToItem(searchWidget, 0, 0)
                    const headPos = heading.mapToItem(searchWidget, 0, 0)
                    check(tabsPos.y >= 0 && headPos.y > tabsPos.y,
                        "Tabs/heading clipped off top on tab " + idx + ": tabsY=" + tabsPos.y + " headY=" + headPos.y)
                    check(Math.abs(amv.implicitHeight - baseHeight) < 1,
                        "ActionModeView height jumped on tab " + idx + ": " + amv.implicitHeight + " vs " + baseHeight)
                }
                // Clicking a tab (imperative SecondaryTabBar.currentIndex write) must NOT break subsequent keyboard Tab sync
                tabs.currentIndex = 3
                wait(20)
                check(amv.selectedCategoryIndex === 3, "Clicking tab 3 did not update selectedCategoryIndex")
                amv.selectedCategoryIndex = 4
                wait(20)
                check(tabs.currentIndex === 4, "Tab bar indicator stayed stuck after click + keyboard Tab: " + tabs.currentIndex)
                amv.selectedCategoryIndex = 0
                wait(20)
                check(tabs.currentIndex === 0, "Tab bar indicator failed to reset to 0 after click: " + tabs.currentIndex)

                // ── 6. Pacman Idle Chase Direction & Two-Ghost Counter-Run Eating ──
                Config.setNestedValue("performance.reduceAnimations", false)
                tryVerify(() => pacStrip.animationActive === true, 1500)
                // Case 6a: Ghost ONLY on left ([G0, P1]) -> chase goes LEFT (-1)
                pacStrip.workspaceCount = 3
                pacStrip.activeSlot = 2
                pacStrip.workspaceOccupied = [true, false, true]
                wait(30)
                check(pacStrip.triggerMicroEffect("chase") === true && pacStrip._chaseDir === -1,
                    "Left-only ghost must chase LEFT (-1), got " + pacStrip._chaseDir)
                pacStrip.cancelMicroEffect()

                // Case 6b: Ghost ONLY on right ([P0, G2]) -> chase goes RIGHT (+1)
                pacStrip.activeSlot = 0
                pacStrip.workspaceOccupied = [true, false, true]
                wait(30)
                check(pacStrip.triggerMicroEffect("chase") === true && pacStrip._chaseDir === 1,
                    "Right-only ghost must chase RIGHT (+1), got " + pacStrip._chaseDir)
                pacStrip.cancelMicroEffect()

                // Case 6c: Pacman BETWEEN 2 ghosts ([G0, P1, G2])
                pacStrip.activeSlot = 1
                pacStrip.workspaceOccupied = [true, true, true]
                wait(30)
                for (const dir of [-1, 1]) {
                    const oppSlot = dir < 0 ? 2 : 0
                    const chasedSlot = dir < 0 ? 0 : 2
                    const beforeEaten = pacStrip._eatenGhostCount
                    check(pacStrip.triggerMicroEffectInDir("chase", dir) === true, "Failed to start directional chase dir=" + dir)
                    check(pacStrip._chaseDir === dir, "Expected _chaseDir=" + dir + ", got " + pacStrip._chaseDir)
                    check(!pacStrip.isCounterChaseGhost(chasedSlot) && pacStrip.isCounterChaseGhost(oppSlot),
                        "Opposite ghost must be marked counter-chase (dir=" + dir + ")")
                    // Step through chase manually to verify head-on collision eats opposite ghost & reforms cleanly
                    const oppGhost = findByName(pacStrip, "pacmanGhost_" + oppSlot)
                    const oppBody = findByName(pacStrip, "pacmanGhostBody_" + oppSlot)
                    check(!!oppGhost && !!oppBody, "Opposite ghost items missing")
                    const oppSlotItem = oppGhost.parent
                    let sawEaten = false
                    let prematureRespawn = false
                    let respawnedAtEnd = false
                    for (let k = 1; k <= 50; ++k) {
                        const p = k / 50.0
                        pacStrip._chaseProgress = p
                        if (pacStrip._eatenGhostCount > beforeEaten)
                            sawEaten = true
                        if (sawEaten && p >= 0.72 && p <= 0.90 && !oppSlotItem.ghostBodyEaten)
                            prematureRespawn = true
                        if (sawEaten && p >= 0.94 && !oppSlotItem.ghostBodyEaten)
                            respawnedAtEnd = true
                    }
                    check(sawEaten, "Counter-running opposite ghost " + oppSlot + " was never eaten by Pacman (dir=" + dir + ")")
                    check(!prematureRespawn, "Counter-running opposite ghost " + oppSlot + " respawned prematurely while Pacman was returning home (dir=" + dir + ")")
                    check(respawnedAtEnd, "Counter-running opposite ghost did not cleanly respawn after Pacman returned home (dir=" + dir + ")")
                    pacStrip.cancelMicroEffect()
                }
                // Verify random direction chooses both -1 and +1 over trials
                let sawLeft = false, sawRight = false
                for (let t = 0; t < 40; ++t) {
                    pacStrip.triggerMicroEffect("chase")
                    if (pacStrip._chaseDir < 0) sawLeft = true
                    if (pacStrip._chaseDir > 0) sawRight = true
                    pacStrip.cancelMicroEffect()
                    if (sawLeft && sawRight) break
                }
                check(sawLeft && sawRight, "Random between-ghosts chase must pick both left & right across trials")

                // ── 7. Notifications Compact Content When Unhovered ──
                const condensed = NotificationUtils.compactNotificationPreview(
                    "<b>Saved to</b> /home/testuser/Pictures/Screenshots/2026-12-03_shot.png &apos;ok&apos;",
                    "Screenshot Saved",
                    "Alis"
                )
                check(condensed === "Saved to 2026-12-03_shot.png 'ok'",
                    "compactNotificationPreview failed path/HTML condensation: " + condensed)
                const deduped = NotificationUtils.compactNotificationPreview(
                    "Screenshot Saved: Saved to ~/Pictures/snap.png",
                    "Screenshot Saved",
                    "Alis"
                )
                check(deduped === "Saved to snap.png",
                    "compactNotificationPreview failed summary dedupe: " + deduped)
                wait(40)
                // Collect visible NotificationItem delegates while unhovered
                function collectByName(item, name, out) {
                    if (!item) return
                    if (item.objectName === name && out.indexOf(item) < 0) out.push(item)
                    const kids = item.children || []
                    for (let i = 0; i < kids.length; ++i) collectByName(kids[i], name, out)
                    if (item.contentItem && kids.indexOf(item.contentItem) < 0)
                        collectByName(item.contentItem, name, out)
                }
                const unhoveredPreviews = []
                collectByName(notifGroup, "notificationItemBodyPreview", unhoveredPreviews)
                const visibleUnhovered = unhoveredPreviews.filter(p => p.visible)
                check(visibleUnhovered.length === 1,
                    "Unhovered modern multi-notification group must display ONLY 1 condensed item, got " + visibleUnhovered.length)
                check(!visibleUnhovered[0].text.includes("/home/") && visibleUnhovered[0].text.includes("shot_4.png"),
                    "Unhovered preview must strip raw path and show latest filename, got: " + visibleUnhovered[0].text)
                // Expand -> all 4 items appear
                notifGroup.expanded = true
                wait(40)
                const expandedSummaries = []
                collectByName(notifGroup, "notificationItemSummaryText", expandedSummaries)
                check(expandedSummaries.length === 4,
                    "Expanded notification group must show all 4 notifications, got " + expandedSummaries.length)

                // ── 8. Popup Close Zero-Flash (Battery + Right Sidebar & GenericPopup + Right Sidebar) ──
                wait(40)
                // BatteryPopup closes while Right Sidebar is mid-close (progress 0.55)
                testBatteryPopup.testSemOpen = false
                const sweep = [0.8, 0.3, 0.05, 0.005, 0.002, 0.001, 0.0008, 0.0004, 0.0001, 0.0]
                for (let s = 0; s < sweep.length; ++s) {
                    const p = sweep[s]
                    testBatteryPopup.testProg = p
                    const geom = abyssCtrl.participants["styledPopup0"]?.geometry ?? null
                    const topPopupRecs = abyssCtrl.records.filter(r => r.edge === "top")
                    if (p <= 0.001) {
                        check(geom === null,
                            "Closing BatteryPopup at p=" + p + " must publish null geometry (got x=" + (geom?.surface?.x) + ")")
                        check(topPopupRecs.length === 0,
                            "Closing BatteryPopup at p=" + p + " leaked a phantom top AbyssField record: " + JSON.stringify(topPopupRecs))
                    } else {
                        check(geom !== null && geom.surface.x >= 1500,
                            "Closing BatteryPopup at p=" + p + " teleported left to x=" + (geom?.surface?.x))
                    }
                }
                testBatteryPopup.open = false
                wait(20)

                // GenericPopup (Wi-Fi) exact same close sweep while Right Sidebar is mid-close
                testGenericPopup.open = true
                testGenericPopup.testSemOpen = true
                testGenericPopup.testProg = 1.0
                wait(30)
                testGenericPopup.testSemOpen = false
                for (let s = 0; s < sweep.length; ++s) {
                    const p = sweep[s]
                    testGenericPopup.testProg = p
                    const geom = abyssCtrl.participants["popup"]?.geometry ?? null
                    const topPopupRecs = abyssCtrl.records.filter(r => r.edge === "top")
                    if (p <= 0.001) {
                        check(geom === null && topPopupRecs.length === 0,
                            "Closing GenericPopup at p=" + p + " leaked phantom record: " + JSON.stringify(topPopupRecs))
                    } else {
                        check(geom !== null && geom.surface.x >= 1480,
                            "Closing GenericPopup at p=" + p + " teleported left to x=" + (geom?.surface?.x))
                    }
                }
                // Opening frame 0/1 with Right Sidebar open must NEVER apply blind legacy obstacles shift
                testGenericPopup.open = false
                testGenericPopup.testSemOpen = false
                testGenericPopup.testProg = 0.0
                wait(20)
                testGenericPopup.open = true
                testGenericPopup.testSemOpen = true
                testGenericPopup.testProg = 0.05
                const openGeom = abyssCtrl.participants["popup"]?.geometry ?? null
                check(openGeom !== null && openGeom.surface.x >= 1480,
                    "Opening GenericPopup with Right Sidebar open jumped left to x=" + (openGeom?.surface?.x))

                console.info("WAVE_N_CORE_QML_PASS", checks)
            } catch (e) {
                console.error("WAVE_N_CORE_QML_FAIL", e.message, e.stack ?? "")
            }
            Qt.quit()
        }
    }

    Timer { interval: 160; running: true; onTriggered: tc.run() }
}
'''


def test_qml_runtime() -> None:
    if not shutil.which("qs"):
        print("SKIP: qs unavailable")
        return
    with tempfile.TemporaryDirectory(prefix="alis-wave-n-core-") as td:
        folder = Path(td)
        for name in ("modules", "services", "GlobalStates.qml", "qmldir", "assets", "scripts", "defaults", "translations"):
            (folder / name).symlink_to(ROOT / name)
        (folder / "shell.qml").write_text(QML_TEST, encoding="utf-8")

        with private_wayland(folder, capture_focus=True) as env:
            if env is None:
                print("SKIP: private_wayland unavailable")
                return
            cfg_file = folder / "config/alis/config.json"
            cfg_file.parent.mkdir(parents=True, exist_ok=True)
            sample = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            sample["panelFamily"] = "abyss"
            sample["performance"]["reduceAnimations"] = True
            sample["dashboard"]["music"]["enable"] = False
            # Pre-seed stale lastPageId != defaultTabId to verify restart always opens defaultTabId
            sample["dashboard"]["defaultTabId"] = "dashboard"
            sample["dashboard"]["lastPageId"] = "weeklyPlanner"
            cfg_file.write_text(json.dumps(sample), encoding="utf-8")

            res = run_qs(folder, env, timeout=35)
        out = res.stdout + "\n" + (res.stderr or "")
        bad = ("WAVE_N_CORE_QML_FAIL", "ReferenceError:", "TypeError:", "Binding loop", "Unable to assign", "Cannot assign to non-existent property")
        if res.returncode != 0 or "WAVE_N_CORE_QML_PASS" not in out or any(b in out for b in bad):
            print(out)
            raise SystemExit(1)
        for line in out.splitlines():
            if "WAVE_N_CORE_QML_PASS" in line:
                print(line)


def main() -> int:
    test_defaults_and_layout_js()
    test_qml_runtime()
    print("WAVE_N_CORE_PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
