#!/usr/bin/env python3
"""Silent QML runtime test for Dock drag-to-pin, reorder, cancellation, and related fixes."""
from __future__ import annotations

from pathlib import Path
import json
import re
import shutil
import sys
import tempfile

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]

QML_HARNESS = r'''//@ pragma ShellId alis-dock-drag-pin-runtime-test
pragma ComponentBehavior: Bound

import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.dock
import qs.modules.bar

ShellRoot {
    id: root
    property int checks: 0

    function check(cond, msg) {
        root.checks++
        if (!cond) throw new Error(msg)
    }

    function arrayEq(a, b) {
        if (!Array.isArray(a) || !Array.isArray(b) || a.length !== b.length)
            return false
        for (let i = 0; i < a.length; i++) {
            if (a[i] !== b[i]) return false
        }
        return true
    }

    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
        GlobalStates.shellEntryReady = true
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 960
        implicitHeight: 600
        color: "#11161c"

        DockApps {
            id: dockApps
            x: 20
            y: 20
            residentDelegates: true
            vertical: false
            dockPosition: "bottom"
        }
    }

    Connections {
        target: AppSearch
        function on_CacheRevisionChanged() {
            if (tc._fakeAppsRef)
                Qt.callLater(() => tc.installFakeApps())
        }
    }

    TestCase {
        id: tc
        when: false
        optional: true
        property var _fakeAppsRef: null

        function makeToplevel(winId, appId, title, activated) {
            return {
                appId: appId,
                title: title || appId,
                activated: Boolean(activated),
                niriWindowId: winId,
                _sourceKey: "niri:" + winId,
                activate: function() {},
                close: function() {}
            }
        }

        function installFakeApps() {
            const fakeApps = [
                { id: "firefox", name: "Firefox", icon: "firefox", startupClass: "firefox", command: ["firefox"] },
                { id: "kitty", name: "Kitty", icon: "kitty", startupClass: "kitty", command: ["kitty"] },
                { id: "code", name: "VS Code", icon: "code", startupClass: "code", command: ["code"] },
                { id: "discord", name: "Discord", icon: "discord", startupClass: "discord", command: ["discord"] },
                { id: "spotify", name: "Spotify", icon: "spotify", startupClass: "spotify", command: ["spotify"] },
                { id: "gimp", name: "GIMP", icon: "gimp", startupClass: "gimp", command: ["gimp"] },
                { id: "vlc", name: "VLC", icon: "vlc", startupClass: "vlc", command: ["vlc"] },
                { id: "org.mozilla.firefox", name: "Firefox Alt", icon: "firefox", startupClass: "firefox-alt", command: ["firefox-alt"] },
                { id: "hiddenApp", name: "Hidden App", icon: "application-x-executable", startupClass: "hiddenapp", command: ["hiddenapp"] }
            ]
            tc._fakeAppsRef = fakeApps
            AppSearch._cachedList = fakeApps
            const scMap = {}, ebMap = {}, idMap = {}
            for (const entry of fakeApps) {
                scMap[entry.startupClass.toLowerCase()] = entry
                ebMap[entry.command[0].toLowerCase()] = entry
                idMap[entry.id.toLowerCase()] = entry
            }
            AppSearch._startupClassMap = scMap
            AppSearch._execBasenameMap = ebMap
            AppSearch._desktopIdStemMap = idMap
        }

        function setRunningWindows(list) {
            installFakeApps()
            CompositorService.isNiri = true
            CompositorService.sortedToplevels = list
            dockApps._doRebuildDockItems()
            wait(20)
        }

        function itemIds() {
            return (dockApps.dockItems ?? []).map(i => i.appId)
        }

        function buttonStub(idx) {
            const item = dockApps.dockItems[idx]
            return {
                appToplevel: item,
                isSeparator: item?.appId === "SEPARATOR"
            }
        }

        function pinnedList() {
            return Array.from(Config.options?.dock?.pinnedApps ?? [])
        }

        function run() {
            try {
                installFakeApps()

                // ── Mode 1: separatePinnedFromRunning = false (horizontal) ──
                Config.setNestedValues({
                    "dock.separatePinnedFromRunning": false,
                    "dock.pinnedApps": ["firefox", "hiddenApp", "kitty", "code"],
                    "dock.hiddenPinnedApps": ["hiddenApp"]
                })
                setRunningWindows([
                    makeToplevel(101, "spotify", "Spotify", false),
                    makeToplevel(102, "discord", "Discord", true)
                ])
                root.check(root.arrayEq(itemIds(), ["firefox", "kitty", "code", "SEPARATOR", "spotify", "discord"]),
                    "Mode 1 initial dockItems mismatch: " + JSON.stringify(itemIds()))

                // 1a. Drag unpinned 'discord' (idx 5) -> slight move inside running zone stays unpinned, then cross SEP to slot 0
                dockApps.beginAppDrag(buttonStub(5), dockApps.itemAxisStart(5) + 25, 25)
                root.check(dockApps.dragCanPin === true, "Unpinned app drag with visible pinned apps must set dragCanPin=true")
                root.check(dockApps.dragWillPin === false, "Initial dragWillPin must be false")

                // Move left to spotify slot (idx 4, still right of SEP)
                dockApps.updateAppDrag(dockApps.itemAxisStart(4) + 25)
                root.check(dockApps.dragWillPin === false, "Dragging within running apps must keep dragWillPin=false")
                root.check(dockApps.draggedTargetIndex === 4, "Expected running slot 4, got " + dockApps.draggedTargetIndex)
                root.check(dockApps.visualOffsetForIndex(3, dockApps.dragPointerAxis, dockApps.draggedTargetIndex) === 0,
                    "Separator must not shift while still in running zone")

                // Cross SEP all the way to slot 0 (before firefox)
                dockApps.updateAppDrag(dockApps.itemAxisStart(0) + 25)
                root.check(dockApps.dragWillPin === true, "Dragging into pinned slot 0 must set dragWillPin=true")
                root.check(dockApps.draggedTargetIndex === 0, "Expected pinned slot 0, got " + dockApps.draggedTargetIndex)
                root.check(dockApps.visualOffsetForIndex(0, dockApps.dragPointerAxis, dockApps.draggedTargetIndex) === 52,
                    "Pinned slot 0 must shift +52")
                root.check(dockApps.visualOffsetForIndex(3, dockApps.dragPointerAxis, dockApps.draggedTargetIndex) === 52,
                    "Separator must shift +52 when crossing into pinned zone")
                root.check(dockApps.visualOffsetForIndex(4, dockApps.dragPointerAxis, dockApps.draggedTargetIndex) === 52,
                    "Running app between target and source must shift +52")

                // Release -> pins discord at slot 0, preserving hiddenApp!
                dockApps.endAppDrag(false)
                root.check(root.arrayEq(pinnedList(), ["discord", "firefox", "hiddenApp", "kitty", "code"]),
                    "Expected discord pinned at index 0 preserving hiddenApp, got " + JSON.stringify(pinnedList()))
                root.check(root.arrayEq(itemIds(), ["discord", "firefox", "kitty", "code", "SEPARATOR", "spotify"]),
                    "Expected in-place dockItems update after pin drop, got " + JSON.stringify(itemIds()))
                root.check(dockApps.dockItems[0].pinned === true && dockApps.dockItems[0].section === "pinned",
                    "Dropped item must immediately become pinned in pinned section")

                // 1b. Drag sole remaining unpinned app 'spotify' (idx 5):
                //     - micro-drag (15px left) does NOT accidentally pin
                //     - cross SEP -> lands at slot 4 (append after code!)
                //     - nudge into gap center -> hysteresis keeps dragWillPin=true
                //     - drag all the way back to dragMaxAxis -> exits pinned cleanly!
                //     - drag back across SEP to slot 4 and drop -> appends to pinned AND strips orphan SEP!
                const sepIdx1b = 4
                const sepCenter1b = dockApps.itemAxisStart(sepIdx1b) + 4
                const spotStart = dockApps.itemAxisStart(5)
                dockApps.beginAppDrag(buttonStub(5), spotStart + 25, 25)
                dockApps.updateAppDrag(spotStart + 25 - 15)
                root.check(dockApps.dragWillPin === false, "15px micro-drag of first running app must not accidentally pin")

                // Cross just left of separator center
                dockApps.updateAppDrag(sepCenter1b - 2)
                root.check(dockApps.dragWillPin === true, "Crossing separator center must enter pinned zone")
                root.check(dockApps.draggedTargetIndex === sepIdx1b,
                    "Just left of separator must target append-to-pinned slot " + sepIdx1b + ", got " + dockApps.draggedTargetIndex)
                root.check(dockApps.visualOffsetForIndex(sepIdx1b, dockApps.dragPointerAxis, dockApps.draggedTargetIndex) === 52,
                    "Separator must slide right +52 to open append-to-pinned gap")

                // Nudge slightly right inside gap hysteresis band
                dockApps.updateAppDrag(sepCenter1b + 12)
                root.check(dockApps.dragWillPin === true, "Hysteresis band must keep dragWillPin=true without flicker")

                // Drag all the way back to right edge (dragMaxAxis) -> must escape pinned zone even as sole running app
                dockApps.updateAppDrag(dockApps.dragMaxAxis + 25)
                root.check(dockApps.dragWillPin === false, "Dragging back to right edge must cleanly cancel pinning even for sole running app")

                // Drag back across separator to append slot and release
                dockApps.updateAppDrag(sepCenter1b - 3)
                root.check(dockApps.dragWillPin === true && dockApps.draggedTargetIndex === sepIdx1b,
                    "Re-entering append-to-pinned slot must target sepIdx")
                dockApps.endAppDrag(false)
                root.check(root.arrayEq(pinnedList(), ["discord", "firefox", "hiddenApp", "kitty", "code", "spotify"]),
                    "Expected spotify appended to pinnedApps, got " + JSON.stringify(pinnedList()))
                root.check(root.arrayEq(itemIds(), ["discord", "firefox", "kitty", "code", "spotify"]),
                    "Trailing orphan SEPARATOR must be stripped after pinning last unpinned app, got " + JSON.stringify(itemIds()))

                // 1c. Drag canceled via endAppDrag(true) must NOT pin or mutate pinnedApps
                setRunningWindows([
                    makeToplevel(101, "spotify", "Spotify", false),
                    makeToplevel(102, "discord", "Discord", false),
                    makeToplevel(103, "gimp", "GIMP", true)
                ])
                const gimpIdx = itemIds().indexOf("gimp")
                root.check(gimpIdx === 6, "Expected gimp at index 6, got " + gimpIdx)
                const beforeCancelPins = pinnedList()
                dockApps.beginAppDrag(buttonStub(gimpIdx), dockApps.itemAxisStart(gimpIdx) + 25, 25)
                dockApps.updateAppDrag(dockApps.itemAxisStart(1) + 25)
                root.check(dockApps.dragWillPin === true, "Dragging gimp onto pinned slot 1 must arm dragWillPin")
                dockApps.endAppDrag(true)
                root.check(root.arrayEq(pinnedList(), beforeCancelPins),
                    "Canceled drag must not pin gimp, got " + JSON.stringify(pinnedList()))

                // ── Mode 2: separatePinnedFromRunning = true (DEFAULT!) ──
                // 2a. Layout 2A: pinned-only + SEP + unpinned running
                Config.setNestedValues({
                    "dock.separatePinnedFromRunning": true,
                    "dock.pinnedApps": ["firefox", "kitty"],
                    "dock.hiddenPinnedApps": []
                })
                setRunningWindows([
                    makeToplevel(201, "discord", "Discord", true)
                ])
                root.check(root.arrayEq(itemIds(), ["firefox", "kitty", "SEPARATOR", "discord"]),
                    "Mode 2A initial layout mismatch: " + JSON.stringify(itemIds()))

                dockApps.beginAppDrag(buttonStub(3), dockApps.itemAxisStart(3) + 25, 25)
                dockApps.updateAppDrag(dockApps.itemAxisStart(1) + 25)
                root.check(dockApps.dragWillPin === true && dockApps.draggedTargetIndex === 1,
                    "Mode 2A drag to slot 1 failed: willPin=" + dockApps.dragWillPin + " target=" + dockApps.draggedTargetIndex)
                dockApps.endAppDrag(false)
                root.check(root.arrayEq(pinnedList(), ["firefox", "discord", "kitty"]),
                    "Mode 2A expected discord inserted between firefox and kitty, got " + JSON.stringify(pinnedList()))
                const discordItem2a = dockApps.dockItems.find(i => i.appId === "discord")
                root.check(Boolean(discordItem2a && discordItem2a.pinned === true && discordItem2a.section === "running"),
                    "Mode 2A newly pinned running app must immediately reflect pinned=true in running section")

                // 2b. Layout 2B: pinned-only + SEP + pinned-running + unpinned-running
                Config.setNestedValues({
                    "dock.pinnedApps": ["firefox", "kitty", "code"]
                })
                setRunningWindows([
                    makeToplevel(210, "kitty", "Kitty", false),
                    makeToplevel(211, "spotify", "Spotify", true)
                ])
                root.check(root.arrayEq(itemIds(), ["firefox", "code", "SEPARATOR", "kitty", "spotify"]),
                    "Mode 2B initial layout mismatch: " + JSON.stringify(itemIds()))

                // Drag spotify onto kitty (pinned-running at idx 3) -> pins before kitty
                dockApps.beginAppDrag(buttonStub(4), dockApps.itemAxisStart(4) + 25, 25)
                dockApps.updateAppDrag(dockApps.itemAxisStart(3) + 25)
                root.check(dockApps.dragWillPin === true && dockApps.draggedTargetIndex === 3,
                    "Mode 2B drag onto pinned-running kitty must arm pin at idx 3")
                dockApps.endAppDrag(false)
                root.check(root.arrayEq(pinnedList(), ["firefox", "spotify", "kitty", "code"]),
                    "Mode 2B expected spotify inserted before kitty, got " + JSON.stringify(pinnedList()))

                // Drag vlc all the way past kitty & SEP to append-after-code slot (idx 2)
                setRunningWindows([
                    makeToplevel(210, "kitty", "Kitty", false),
                    makeToplevel(211, "spotify", "Spotify", false),
                    makeToplevel(212, "vlc", "VLC", true)
                ])
                const vlcIdx = itemIds().indexOf("vlc")
                const sep2b = itemIds().indexOf("SEPARATOR")
                root.check(sep2b === 2 && vlcIdx === 5, "Mode 2B second layout mismatch: " + JSON.stringify(itemIds()))
                dockApps.beginAppDrag(buttonStub(vlcIdx), dockApps.itemAxisStart(vlcIdx) + 25, 25)
                dockApps.updateAppDrag(dockApps.itemAxisStart(sep2b) + 2)
                root.check(dockApps.dragWillPin === true && dockApps.draggedTargetIndex === sep2b,
                    "Mode 2B drag across SEP must target slot " + sep2b + ", got " + dockApps.draggedTargetIndex)
                dockApps.endAppDrag(false)
                root.check(root.arrayEq(pinnedList(), ["firefox", "spotify", "kitty", "code", "vlc"]),
                    "Mode 2B expected vlc appended after code, got " + JSON.stringify(pinnedList()))

                // 2c. Layout 2C: ALL pinned apps running (NO separator!)
                Config.setNestedValues({
                    "dock.pinnedApps": ["firefox", "kitty"]
                })
                setRunningWindows([
                    makeToplevel(220, "firefox", "Firefox", false),
                    makeToplevel(221, "kitty", "Kitty", false),
                    makeToplevel(222, "discord", "Discord", true)
                ])
                root.check(root.arrayEq(itemIds(), ["firefox", "kitty", "discord"]),
                    "Mode 2C layout mismatch: " + JSON.stringify(itemIds()))
                dockApps.beginAppDrag(buttonStub(2), dockApps.itemAxisStart(2) + 25, 25)
                dockApps.updateAppDrag(dockApps.itemAxisStart(0) + 25)
                root.check(dockApps.dragWillPin === true && dockApps.draggedTargetIndex === 0,
                    "Mode 2C drag onto pinned firefox must arm pin at slot 0")
                dockApps.endAppDrag(false)
                root.check(root.arrayEq(pinnedList(), ["discord", "firefox", "kitty"]),
                    "Mode 2C expected discord pinned before firefox, got " + JSON.stringify(pinnedList()))

                // 2d. No pinned apps at all -> dragCanPin must be false (running reorder only)
                Config.setNestedValues({ "dock.pinnedApps": [] })
                setRunningWindows([
                    makeToplevel(230, "discord", "Discord", false),
                    makeToplevel(231, "spotify", "Spotify", true)
                ])
                dockApps.beginAppDrag(buttonStub(1), dockApps.itemAxisStart(1) + 25, 25)
                root.check(dockApps.dragCanPin === false, "With zero pinned apps, dragCanPin must be false")
                dockApps.updateAppDrag(dockApps.itemAxisStart(0) + 25)
                root.check(dockApps.dragWillPin === false, "With zero pinned apps, dragWillPin must stay false")
                dockApps.endAppDrag(false)
                root.check(pinnedList().length === 0, "Reordering running apps with no pinned apps must not pin anything")

                // ── Mode 3: Vertical Dock parity ──
                dockApps.vertical = true
                dockApps.dockPosition = "left"
                Config.setNestedValues({
                    "dock.separatePinnedFromRunning": false,
                    "dock.pinnedApps": ["firefox", "kitty"]
                })
                setRunningWindows([
                    makeToplevel(301, "gimp", "GIMP", true)
                ])
                root.check(root.arrayEq(itemIds(), ["firefox", "kitty", "SEPARATOR", "gimp"]),
                    "Vertical dock layout mismatch: " + JSON.stringify(itemIds()))
                dockApps.beginAppDrag(buttonStub(3), dockApps.itemAxisStart(3) + 25, 25)
                dockApps.updateAppDrag(dockApps.itemAxisStart(1) + 25)
                root.check(dockApps.dragWillPin === true && dockApps.draggedTargetIndex === 1,
                    "Vertical dock drag-to-pin must work identically to horizontal")
                dockApps.endAppDrag(false)
                root.check(root.arrayEq(pinnedList(), ["firefox", "gimp", "kitty"]),
                    "Vertical dock expected gimp pinned between firefox and kitty, got " + JSON.stringify(pinnedList()))

                // ── Mode 4: separatePinnedFromRunning desktop-ID duplicate bugfix + pinned-running reorder safety ──
                Config.setNestedValues({
                    "dock.separatePinnedFromRunning": true,
                    "dock.pinnedApps": ["kitty", "org.mozilla.firefox"]
                })
                setRunningWindows([
                    makeToplevel(401, "kitty", "Kitty", false),
                    makeToplevel(402, "firefox-alt", "Firefox Alt", true)
                ])
                root.check(root.arrayEq(itemIds(), ["kitty", "firefox-alt"]),
                    "separatePinnedFromRunning must not duplicate pinned app matched via desktop entry ID, got " + JSON.stringify(itemIds()))
                root.check(dockApps.dockItems[1].pinned === true && dockApps.dockItems[1].originalAppId === "org.mozilla.firefox",
                    "Matched pinned running app must carry pinned=true and original pinned config id")
                // Reorder pinned running apps where appId ('firefox-alt') != config id ('org.mozilla.firefox'):
                // must swap cleanly to ['org.mozilla.firefox', 'kitty'] without deleting 'kitty' or duplicating!
                dockApps.beginAppDrag(buttonStub(1), dockApps.itemAxisStart(1) + 25, 25)
                dockApps.updateAppDrag(dockApps.itemAxisStart(0) + 25)
                dockApps.endAppDrag(false)
                root.check(root.arrayEq(pinnedList(), ["org.mozilla.firefox", "kitty"]),
                    "Reordering pinned-running app with desktop-stem mismatch must preserve all entries, got " + JSON.stringify(pinnedList()))

                // ── Mode 4a: Mid-drag window open/close must flush cleanly after drop settles ──
                Config.setNestedValues({
                    "dock.separatePinnedFromRunning": false,
                    "dock.pinnedApps": ["firefox", "kitty"],
                    "dock.hiddenPinnedApps": []
                })
                setRunningWindows([
                    makeToplevel(405, "spotify", "Spotify", true)
                ])
                dockApps.beginAppDrag(buttonStub(3), dockApps.itemAxisStart(3) + 25, 25)
                dockApps.updateAppDrag(dockApps.itemAxisStart(0) + 25)
                // Simulate a new window 'vlc' opening mid-drag while reorderingActive === true
                CompositorService.sortedToplevels = [
                    makeToplevel(405, "spotify", "Spotify", false),
                    makeToplevel(406, "vlc", "VLC", true)
                ]
                dockApps.rebuildDockItems()
                root.check(dockApps._pendingRebuildAfterDrag === true,
                    "rebuildDockItems() during active drag must arm _pendingRebuildAfterDrag")
                dockApps.endAppDrag(false)
                // Wait past commitReorderResetTimer (180ms) + rebuildTimer (80ms)
                tryVerify(() => itemIds().indexOf("vlc") >= 0, 1200)
                root.check(root.arrayEq(itemIds(), ["spotify", "firefox", "kitty", "SEPARATOR", "vlc"]),
                    "Mid-drag opened window must appear on Dock after reorder settles, got " + JSON.stringify(itemIds()))

                // ── Mode 4b: DockAppButton real pointer drag -> pin + cancelAction + case-insensitive Pin/Unpin ──
                dockApps.vertical = false
                dockApps.dockPosition = "bottom"
                Config.setNestedValues({
                    "dock.separatePinnedFromRunning": false,
                    "dock.pinnedApps": ["Firefox", "kitty"],
                    "dock.hiddenPinnedApps": []
                })
                setRunningWindows([
                    makeToplevel(410, "discord", "Discord", true)
                ])
                wait(40)
                // Locate real DockAppButton delegates inside DockApps ListView
                let discordDelegate = null
                const lv = dockApps.children.find(c => c && c.contentItem)
                if (lv && lv.contentItem) {
                    const delegates = lv.contentItem.children
                    for (let i = 0; i < delegates.length; i++) {
                        if (delegates[i]?.appToplevel?.appId === "discord") {
                            discordDelegate = delegates[i]
                            break
                        }
                    }
                }
                root.check(discordDelegate !== null, "Real DockAppButton delegate for 'discord' must exist in ListView")

                // Simulate pointer press -> drag >= 6px into slot 0 -> cancelAction (must NOT pin!)
                discordDelegate.down = true
                discordDelegate.downAction({ x: 25, y: 25 })
                const toSlot0Local = dockApps.mapToItem(discordDelegate, dockApps.itemAxisStart(0) + 25, 25)
                discordDelegate.moveAction({ x: toSlot0Local.x, y: toSlot0Local.y })
                root.check(dockApps.reorderingActive === true && dockApps.dragWillPin === true && discordDelegate.isDragged === true,
                    "Real DockAppButton moveAction into pinned slot must activate reorderingActive + dragWillPin")
                // Simulate RippleButton onCanceled order: down = false fires BEFORE cancelAction()
                discordDelegate.down = false
                discordDelegate.cancelAction()
                root.check(dockApps.reorderingActive === false, "cancelAction must end drag cleanly")
                root.check(root.arrayEq(pinnedList(), ["Firefox", "kitty"]),
                    "Pointer cancelAction must NOT pin discord even though down=false fired first, got " + JSON.stringify(pinnedList()))

                // Now simulate real pointer press -> drag into slot 1 -> releaseAction (MUST pin between Firefox and kitty!)
                discordDelegate.down = true
                discordDelegate.downAction({ x: 25, y: 25 })
                const toSlot1Local = dockApps.mapToItem(discordDelegate, dockApps.itemAxisStart(1) + 25, 25)
                discordDelegate.moveAction({ x: toSlot1Local.x, y: toSlot1Local.y })
                root.check(dockApps.dragWillPin === true && dockApps.draggedTargetIndex === 1,
                    "Real DockAppButton moveAction into slot 1 must target slot 1")
                // Simulate RippleButton onReleased order: down = false fires BEFORE releaseAction()
                discordDelegate.down = false
                discordDelegate.releaseAction()
                root.check(root.arrayEq(pinnedList(), ["Firefox", "discord", "kitty"]),
                    "Real pointer releaseAction must pin discord at slot 1, got " + JSON.stringify(pinnedList()))

                // Case-insensitive Pin/Unpin without duplicates
                Config.setNestedValues({
                    "dock.pinnedApps": ["Firefox", "kitty"]
                })
                const unpinComp = Qt.createComponent(Qt.resolvedUrl("modules/dock/DockAppButton.qml"))
                root.check(unpinComp.status === Component.Ready, "DockAppButton component must load cleanly")
                const unpinBtn = unpinComp.createObject(win.contentItem, {
                    appListRoot: dockApps,
                    appToplevel: {
                        uniqueId: "app-firefox",
                        appId: "firefox",
                        originalAppId: "firefox",
                        pinned: true,
                        section: "pinned",
                        toplevels: []
                    }
                })
                root.check(unpinBtn !== null, "DockAppButton instance must create cleanly")
                const menuItems = unpinBtn.buildContextMenuModel()
                const unpinEntry = menuItems.find(m => m && m.iconName === "keep_off")
                root.check(Boolean(unpinEntry), "Pinned button context menu must expose Unpin action")
                unpinEntry.action()
                root.check(root.arrayEq(pinnedList(), ["kitty"]),
                    "Case-insensitive Unpin must remove 'Firefox' instead of duplicating 'firefox', got " + JSON.stringify(pinnedList()))
                unpinBtn.destroy()

                // BarTaskbarButton case-insensitive + desktop-stem Unpin parity
                Config.setNestedValues({
                    "dock.pinnedApps": ["org.mozilla.firefox", "kitty"]
                })
                const barBtnComp = Qt.createComponent(Qt.resolvedUrl("modules/bar/BarTaskbarButton.qml"))
                root.check(barBtnComp.status === Component.Ready, "BarTaskbarButton component must load cleanly")
                const barStubRoot = Qt.createQmlObject('import QtQuick; QtObject { signal closeAllContextMenus(); property bool contextMenuOpen: false }', root)
                const barBtn = barBtnComp.createObject(win.contentItem, {
                    taskbarRoot: barStubRoot,
                    appEntry: {
                        uniqueId: "app-firefox-alt",
                        appId: "firefox-alt",
                        originalAppId: "firefox-alt",
                        pinned: true,
                        section: "running",
                        toplevels: []
                    }
                })
                root.check(barBtn !== null, "BarTaskbarButton instance must create cleanly")
                const barMenu = barBtn.children.find(c => c && Array.isArray(c.model))
                const barUnpinEntry = barMenu?.model?.find(m => m && m.iconName === "keep_off")
                root.check(Boolean(barUnpinEntry), "BarTaskbarButton context menu must expose Unpin action")
                barUnpinEntry.action()
                root.check(root.arrayEq(pinnedList(), ["kitty"]),
                    "BarTaskbarButton desktop-stem Unpin must remove 'org.mozilla.firefox' without duplication, got " + JSON.stringify(pinnedList()))
                barBtn.destroy()
                barStubRoot.destroy()

                // ── Mode 5: NiriService bucketed sortToplevels parity ──
                NiriService.workspaces = { 1: { id: 1, idx: 1, output: "eDP-1", active_window_id: 502 } }
                NiriService.outputs = { "eDP-1": { logical: { x: 0, y: 0 } } }
                NiriService.windows = [
                    { id: 501, app_id: "kitty", title: "Shell A", workspace_id: 1, is_focused: false, layout: { pos_in_scrolling_layout: [1, 1] } },
                    { id: 502, app_id: "kitty", title: "Shell B", workspace_id: 1, is_focused: true, layout: { pos_in_scrolling_layout: [2, 1] } }
                ]
                const rawTls = [
                    { appId: "ghost-app", title: "Closed Ghost" },
                    { appId: "kitty", title: "Shell B" },
                    { appId: "kitty", title: "Shell A" }
                ]
                const sortedTls = NiriService.sortToplevels(rawTls)
                root.check(sortedTls.length === 2, "sortToplevels must filter ghosts and return 2 windows, got " + sortedTls.length)
                root.check(sortedTls[0].niriWindowId === 501 && sortedTls[0].title === "Shell A",
                    "Bucketed sortToplevels must match exact title Shell A to window 501")
                root.check(sortedTls[1].niriWindowId === 502 && sortedTls[1].title === "Shell B" && sortedTls[1].activated === true,
                    "Bucketed sortToplevels must match exact title Shell B to focused window 502")

                // ── Mode 6: Notifications WeakMap-cached countForApp parity + single-evaluation binding ──
                const probeObj = Qt.createQmlObject(
                    'import QtQuick; import qs.services; QtObject { property var box: ({ evals: 0 }); readonly property int c: { box.evals += 1; return Notifications.countForApp(["Alpha App", "alpha-app.desktop"]); } }',
                    root
                )
                root.check(probeObj.c === 0, "Empty popup cache must return 0")
                const evalsBefore = probeObj.box.evals
                const nullProtoGroups = Object.create(null)
                nullProtoGroups["Alpha App"] = { notifications: [{ id: 1 }, { id: 2 }], time: 10 }
                nullProtoGroups["alpha-app.desktop"] = { notifications: [{ id: 3 }], time: 20 }
                Notifications._cachedPopupGroupsByAppName = nullProtoGroups
                root.check(probeObj.c === 3,
                    "WeakMap countForApp must handle Object.create(null) groups and sum distinct identities, got " + probeObj.c)
                root.check(probeObj.box.evals === evalsBefore + 1,
                    "Updating popupGroupsByAppName must re-evaluate countForApp binding exactly once (not 3x), got delta " + (probeObj.box.evals - evalsBefore))
                root.check(Notifications.countForApp(["Alpha App", "Alpha App", "alpha-app.desktop"]) === 3,
                    "WeakMap countForApp must sum distinct normalized identities without double counting")
                root.check(Notifications.countForApp(["Unrelated"]) === 0,
                    "WeakMap countForApp must return 0 for unrelated app")
                Notifications._cachedPopupGroupsByAppName = Object.create(null)
                root.check(Notifications.countForApp(["Alpha App"]) === 0,
                    "Cleared popup cache must return 0")
                probeObj.destroy()

                console.log("DOCK_DRAG_PIN_AND_REORDER_RUNTIME_PASS checks=" + root.checks)
                Qt.quit()
            } catch (err) {
                console.error("DOCK_DRAG_PIN_AND_REORDER_RUNTIME_FAIL:", err)
                Qt.exit(1)
            }
        }
    }

    Timer {
        interval: 250
        running: true
        repeat: false
        onTriggered: tc.run()
    }
}
'''


def main() -> int:
    qs = shutil.which("qs")
    if not qs:
        print("SKIP: qs unavailable")
        return 0

    with tempfile.TemporaryDirectory(prefix="alis-dock-drag-pin-test-") as tmp:
        folder = Path(tmp)
        for name in (
            "modules",
            "services",
            "assets",
            "scripts",
            "defaults",
            "translations",
            "GlobalStates.qml",
            "qmldir",
        ):
            src = ROOT / name
            if src.exists():
                (folder / name).symlink_to(src)
        (folder / "shell.qml").write_text(QML_HARNESS, encoding="utf-8")

        with private_wayland(folder, capture_focus=False) as env:
            if env is None:
                print("SKIP: private Wayland unavailable")
                return 0
            cfg = Path(env["XDG_CONFIG_HOME"]) / "alis"
            cfg.mkdir(parents=True, exist_ok=True)
            data = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
            data["panelFamily"] = "abyss"
            data["abyss"]["companion"]["enabled"] = False
            data["shellUpdates"]["enabled"] = False
            (cfg / "config.json").write_text(json.dumps(data), encoding="utf-8")

            res = run_qs(folder, env, timeout=40)
        output = (res.stdout or "") + "\n" + (res.stderr or "")
        for line in output.splitlines():
            if "DOCK_DRAG_PIN_AND_REORDER_RUNTIME_" in line:
                print(line.strip())
        if (
            res.returncode != 0
            or "DOCK_DRAG_PIN_AND_REORDER_RUNTIME_PASS" not in output
            or re.search(
                r"DOCK_DRAG_PIN_AND_REORDER_RUNTIME_FAIL|ReferenceError:|TypeError:|Binding loop|Unable to assign|is not a type",
                output,
            )
        ):
            print(output, file=sys.stderr)
            return 1
        return 0


if __name__ == "__main__":
    raise SystemExit(main())
