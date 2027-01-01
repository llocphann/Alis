#!/usr/bin/env python3
"""100% silent zero-focus regression test for Timer module hover-popup & click removal:
1. Click-to-open is completely removed on TimerIndicator (linear/vertical/island)
   and AbyssCornerWrapContent timerComp (Left/Right/Middle click never opens
   Sidebar Right and never toggles active timers).
2. Hover opens the full interactive Timers popup (TimerIndicatorTooltip hosting
   PomodoroWidget matching Left Edgebar's Timers tab: Pomodoro / Timer / Stopwatch
   tabs, Hourglass visual, Customize panel, inline editing, lazy cold loading).
3. Active-tab auto-selection on open (Pomodoro -> 0, Countdown -> 1, Stopwatch -> 2,
   idle -> persisted Persistent.states.timer.tab).
4. Auto-hide Timer module stays visible (`showPopupIdle`) if the active timer is
   reset from inside its open hover popup, then auto-hides cleanly once hover leaves.
5. Inline TextInput editing (Countdown minutes/seconds) holds popup open and
   elevates keyboardFocus / closeOnOutsideClick, releasing cleanly on close.
6. Corner-Wrap and Detached Floating Island Timer modules open the same hover
   popup and suppress hover during Edit Desktop preview.
7. Boundary-size zero-clipping & zero-overlap parity across min (280x300),
   default (420x300), and max (720x640) popup dimensions.
"""
from __future__ import annotations

import json
import os
import tempfile
from pathlib import Path

from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]


def verify_static_contracts() -> None:
    ti = (ROOT / "modules/bar/TimerIndicator.qml").read_text(encoding="utf-8")
    tip = (ROOT / "modules/bar/TimerIndicatorTooltip.qml").read_text(encoding="utf-8")
    cw = (ROOT / "modules/abyss/bar/AbyssCornerWrapContent.qml").read_text(encoding="utf-8")
    bm = (ROOT / "modules/abyss/bar/AbyssBarModule.qml").read_text(encoding="utf-8")
    perim = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    sp = (ROOT / "modules/bar/StyledPopup.qml").read_text(encoding="utf-8")
    qn = (ROOT / "modules/screenCorners/QuickNotesPopup.qml").read_text(encoding="utf-8")
    cd = (ROOT / "modules/sidebarRight/pomodoro/CountdownTimer.qml").read_text(encoding="utf-8")

    # 1. Click-to-open completely removed on TimerIndicator
    assert "acceptedButtons: Qt.NoButton" in ti, "TimerIndicator must disable pointer click buttons"
    assert "cursorShape: Qt.ArrowCursor" in ti, "TimerIndicator must not show pointing-hand click cursor"
    assert "openTimerPanel" not in ti, "TimerIndicator must remove openTimerPanel()"
    assert "openSidebarRight" not in ti, "TimerIndicator must never open Sidebar Right"
    assert "onClicked:" not in ti, "TimerIndicator must not handle mouse click actions"
    assert "showPopupIdle" in ti and "_popupActiveHold" in ti, "TimerIndicator must preserve hover popup on active-timer reset"

    # 2. Corner-Wrap timerComp removes click-to-open and wires TimerIndicatorTooltip
    timer_block = cw.split("id: timerComp", 1)[1].split("id: updateComp", 1)[0]
    assert "acceptedButtons: Qt.NoButton" in timer_block, "Corner-wrap timerComp must disable pointer click buttons"
    assert "cursorShape: Qt.ArrowCursor" in timer_block, "Corner-wrap timerComp must not show click cursor"
    assert "openSidebarRight" not in timer_block, "Corner-wrap timerComp must never open Sidebar Right"
    assert "onClicked:" not in timer_block, "Corner-wrap timerComp must not handle mouse clicks"
    assert "Shared.TimerIndicatorTooltip {" in timer_block, "Corner-wrap timerComp must host TimerIndicatorTooltip"
    assert "hoverActivates: !timerWrap.showEditPreview" in timer_block, "Corner-wrap timer popup must disable hover during edit preview"

    # 3. TimerIndicatorTooltip matches Left Edgebar's Timers tab (PomodoroWidget)
    assert "StyledPopup {" in tip
    assert "PomodoroWidget {" in tip, "TimerIndicatorTooltip must host PomodoroWidget"
    assert "compactMode: true" in tip
    assert "showPinButton: false" in tip
    assert "showTabBar: true" in tip
    assert 'liquidPresentationKind: "timer"' in tip
    assert "keyboardFocusOnDemand: true" in tip
    assert "Config.options?.quickNotes?.popupWidth ?? 420" in tip
    assert "Config.options?.quickNotes?.popupHeight ?? 300" in tip
    assert "currentTab: root._openTab" in tip, "TimerIndicatorTooltip must seed PomodoroWidget currentTab before Component.onCompleted"
    assert "root.presentationWindow?.anyInteractiveBodyPresented" in tip, "TimerIndicatorTooltip must detect host interactive bodies via QsWindow presentationWindow"
    assert "Click to open timer settings" not in tip, "Legacy click-to-open hint must be removed"

    # 4. AbyssBarModule, StyledPopup, QuickNotesPopup, CountdownTimer & AbyssPerimeter integration
    assert "|| root._interactionHold" in sp, "StyledPopup humanVisibleRequest must preserve active _interactionHold across peer hovers"
    assert "activePopups.some(p => p && p !== root && Boolean(p.keyboardFocus))" in qn, "QuickNotesPopup Escape shortcut must yield to actively typing peer popups"
    assert "onEditModeChanged:" in cd and "minutesInput.focus = false" in cd, "CountdownTimer must drop input focus immediately on !editMode"
    assert "feature?._popupActiveHold" in bm, "AbyssBarModule conditionalLiveActive must honor _popupActiveHold"
    assert "kindLoader.item._popupActiveHold" in cw, "AbyssCornerWrapContent conditionalLiveActive must honor _popupActiveHold"
    assert '|| presentationKind === "timer"' in perim, "AbyssPerimeter singleExternalReveal and popupCanShrink must include timer"
    assert '"battery", "resources", "timer"' in perim, "AbyssPerimeter vacancyExpandHorizontal must include timer"
    assert '"battery", "timer"' in perim, "AbyssPerimeter vacancyExpandVertical must include timer"

    print("TIMER_HOVER_POPUP_STATIC_PASS")


QML = r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import Quickshell.Wayland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.bar as SharedBar
import qs.modules.screenCorners
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import "modules/abyss/looks/AbyssLayout.js" as Layout

ShellRoot {
    id: shellRoot

    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
        GlobalStates.desktopEditMode = false
        GlobalStates.abyssEditing = false
    }

    PanelWindow {
        id: win
        visible: true
        anchors { top: true; bottom: true; left: true; right: true }
        exclusiveZone: 0
        exclusionMode: ExclusionMode.Ignore
        focusable: true
        WlrLayershell.layer: WlrLayer.Overlay
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.Exclusive
        color: Appearance.colors.colLayer0Base

        property bool anyInteractiveBodyPresented: false
        property int perimEscapeCount: 0
        property int perimAmbiguousCount: 0

        Shortcut {
            id: simPerimeterEscape
            sequences: ["Escape"]
            context: Qt.WindowShortcut
            autoRepeat: false
            enabled: win.anyInteractiveBodyPresented && !ctrl.popupExclusiveFocus
            onActivated: win.perimEscapeCount++
            onActivatedAmbiguously: win.perimAmbiguousCount++
        }

        AbyssSurfaceController {
            id: ctrl
            outputName: "TEST-TIMER"
            outputWidth: win.width
            outputHeight: win.height
            presentationItem: win.contentItem
            sharedEdgeHoverEnabled: false
        }

        // Real popup host slot replicating AbyssPerimeter's styledPopupHost contentParent
        // sizing (requestedPopupWidth - 18 x requestedPopupHeight - 18)
        Repeater {
            model: ctrl.popupCapacity
            delegate: Item {
                id: slotHost
                required property int index
                readonly property var popup: ctrl.popupSlots[index]?.popup ?? null
                readonly property Item contentParent: innerHost
                readonly property string identity: "styledPopup" + index
                x: 60 + index * 440
                y: 80
                width: Math.max(1, popup?.contentItem?.implicitWidth ?? 402)
                height: Math.max(1, popup?.contentItem?.implicitHeight ?? 282)
                visible: Boolean(popup?.presentationActive)
                property rect inputBounds: visible ? Qt.rect(x, y, width, height) : Qt.rect(0, 0, 0, 0)

                Item {
                    id: innerHost
                    anchors.fill: parent
                }

                Component.onCompleted: {
                    ctrl.registerPopupHost(index, slotHost)
                    ctrl.participants[identity] = slotHost
                }
                Component.onDestruction: ctrl.unregisterPopupHost(index, slotHost)
            }
        }

        AbyssBar {
            id: bar
            anchors.fill: parent
            outputName: "TEST-TIMER"
            edge: "top"
            editing: false
            liquidController: ctrl
            draftOptions: ({
                gap: 8,
                edgeJoinModules: { top: false, right: false, bottom: false, left: false },
                edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false }
            })
            draftPlacements: Layout.normalize([
                { id: "alwaysTimer", kind: "timer", edge: "top", position: 0.20, autoHide: false },
                { id: "autoTimer", kind: "timer", edge: "top", position: 0.42, autoHide: true },
                { id: "islandTimer", kind: "timer", edge: "top", position: 0.65, detached: true, autoHide: false },
                { id: "peerBattery", kind: "battery", edge: "top", position: 0.84, autoHide: false },
                { id: "cwTimer", kind: "timer", edge: "bottom", position: 0.05, cornerWrap: true, autoHide: false }
            ], "top")
        }

        Item {
            id: qnAnchor
            x: 10
            y: 10
            width: 32
            height: 32
            property var liquidController: ctrl
            property string attachedEdge: "bottom"
            property string kind: "notesTimers"
        }

        QuickNotesPopup {
            id: qnPopup
            anchorItem: qnAnchor
            liquidPresentationKind: "notesTimers"
        }

        // Classic non-Abyss TimerIndicator (no _liquidController ancestor)
        Item {
            id: classicBarHost
            x: 20
            y: 520
            width: 180
            height: 36
            SharedBar.TimerIndicator {
                id: classicTimer
                alwaysShow: true
            }
        }

        TestCase {
            id: test
            when: false
            optional: true
            name: "TimerHoverPopupRuntime"

            function check(cond, msg) {
                if (!cond)
                    throw new Error(msg)
            }

            function waitFor(pred, timeoutMs, label) {
                const deadline = Date.now() + (timeoutMs || 4000)
                while (!pred()) {
                    if (Date.now() > deadline)
                        throw new Error("Timed out waiting for: " + (label || "condition"))
                    wait(20)
                }
            }

            function findByObjectName(item, targetName) {
                if (!item) return null
                if (item.objectName === targetName) return item
                const kids = item.children || []
                for (let i = 0; i < kids.length; ++i) {
                    const hit = findByObjectName(kids[i], targetName)
                    if (hit) return hit
                }
                const res = item.resources || []
                for (let j = 0; j < res.length; ++j) {
                    const hit = findByObjectName(res[j], targetName)
                    if (hit) return hit
                }
                return null
            }

            function rectIn(item, ancestor) {
                const tl = item.mapToItem(ancestor, 0, 0)
                return { x: tl.x, y: tl.y, w: item.width, h: item.height, right: tl.x + item.width, bottom: tl.y + item.height }
            }

            function assertInside(item, ancestor, label) {
                check(!!item && item.visible, label + " missing or hidden")
                const r = rectIn(item, ancestor)
                check(r.w > 1 && r.h > 1, label + " collapsed: " + r.w + "x" + r.h)
                check(r.x >= -1.5 && r.y >= -1.5
                        && r.right <= ancestor.width + 1.5
                        && r.bottom <= ancestor.height + 1.5,
                    label + " clipped outside container (" + ancestor.width + "x" + ancestor.height
                    + "): rect=(" + r.x.toFixed(1) + "," + r.y.toFixed(1) + "," + r.w.toFixed(1) + "x" + r.h.toFixed(1) + ")")
                return r
            }

            function resetAllTimers() {
                TimerService.resetPomodoro()
                TimerService.resetCountdown()
                TimerService.stopwatchReset()
                if (Persistent?.states?.timer) {
                    Persistent.states.timer.pinnedToBar = false
                    Persistent.states.timer.tab = 0
                }
            }

            function openPopupViaHover(popup) {
                popup._bodyHovered = true
                waitFor(() => popup.presentationActive && popup.timerWidget !== null, 2000, "popup presentationActive & widget load")
                wait(60)
            }

            function closePopupHover(popup) {
                popup._bodyHovered = false
                popup._contentHovered = false
                waitFor(() => !popup.presentationActive, 2500, "popup close")
                wait(60)
            }

            function run() {
                try {
                    waitFor(() => Config.ready && Persistent.ready, 4000, "Config & Persistent ready")
                    resetAllTimers()
                    GlobalStates.sidebarRightOpen = false
                    AbyssRenderPolicy._testProfileOverride = "performance"

                    waitFor(() => {
                        const a = bar.itemForId("alwaysTimer")
                        const au = bar.itemForId("autoTimer")
                        const isl = bar.itemForId("islandTimer")
                        const cw = bar.itemForId("cwTimer")
                        return a && a.feature && a.companionPopup
                            && au && au.feature && au.companionPopup
                            && isl && isl.feature && isl.companionPopup
                            && cw && cw.companionPopup
                    }, 4000, "All 4 timer modules & companion popups ready")
                    wait(80)

                    const alwaysMod = bar.itemForId("alwaysTimer")
                    const autoMod = bar.itemForId("autoTimer")
                    const islandMod = bar.itemForId("islandTimer")
                    const cwMod = bar.itemForId("cwTimer")
                    const alwaysFeat = alwaysMod.feature
                    const autoFeat = autoMod.feature
                    const alwaysPopup = alwaysMod.companionPopup
                    const autoPopup = autoMod.companionPopup
                    const islandPopup = islandMod.companionPopup
                    const cwPopup = cwMod.companionPopup

                    // 1. Click-to-open completely removed on TimerIndicator & Corner-Wrap timer
                    check(alwaysFeat.acceptedButtons === Qt.NoButton, "TimerIndicator acceptedButtons must be Qt.NoButton")
                    check(alwaysFeat.cursorShape === Qt.ArrowCursor, "TimerIndicator cursorShape must be Qt.ArrowCursor")
                    check(alwaysFeat.openTimerPanel === undefined, "TimerIndicator must not expose openTimerPanel")

                    const alwaysCenter = alwaysMod.mapToItem(win.contentItem, alwaysMod.width / 2, alwaysMod.height / 2)
                    mouseClick(win.contentItem, alwaysCenter.x, alwaysCenter.y, Qt.LeftButton)
                    mouseClick(win.contentItem, alwaysCenter.x, alwaysCenter.y, Qt.RightButton)
                    mouseClick(win.contentItem, alwaysCenter.x, alwaysCenter.y, Qt.MiddleButton)
                    wait(40)
                    check(GlobalStates.sidebarRightOpen === false, "Clicking idle TimerIndicator must NEVER open Sidebar Right")
                    check(!TimerService.pomodoroRunning && !TimerService.countdownRunning && !TimerService.stopwatchRunning,
                        "Clicking idle TimerIndicator must not start any timer")

                    // Also verify clicking an ACTIVE timer does not toggle it or open Sidebar Right
                    TimerService.startCountdown(60)
                    wait(40)
                    check(TimerService.countdownRunning && !TimerService.countdownPaused, "Countdown should be running")
                    mouseClick(win.contentItem, alwaysCenter.x, alwaysCenter.y, Qt.LeftButton)
                    mouseClick(win.contentItem, alwaysCenter.x, alwaysCenter.y, Qt.RightButton)
                    mouseClick(win.contentItem, alwaysCenter.x, alwaysCenter.y, Qt.MiddleButton)
                    wait(40)
                    check(GlobalStates.sidebarRightOpen === false, "Clicking active TimerIndicator must NEVER open Sidebar Right")
                    check(TimerService.countdownRunning && !TimerService.countdownPaused,
                        "Clicking active TimerIndicator must NOT pause/toggle countdown")

                    // Corner-wrap click check
                    const cwWrap = cwPopup.hoverTarget
                    check(!!cwWrap && cwWrap.acceptedButtons === Qt.NoButton, "Corner-wrap timerWrap acceptedButtons must be Qt.NoButton")
                    check(cwWrap.cursorShape === Qt.ArrowCursor, "Corner-wrap timerWrap cursorShape must be Qt.ArrowCursor")
                    const cwPt = cwMod.mapToItem(win.contentItem, cwMod.width / 2, 10)
                    mouseClick(win.contentItem, cwPt.x, cwPt.y, Qt.LeftButton)
                    mouseClick(win.contentItem, cwPt.x, cwPt.y, Qt.MiddleButton)
                    wait(40)
                    check(GlobalStates.sidebarRightOpen === false, "Clicking corner-wrap timer must NEVER open Sidebar Right")
                    check(TimerService.countdownRunning && !TimerService.countdownPaused,
                        "Clicking corner-wrap timer must NOT toggle countdown")

                    resetAllTimers()
                    wait(60)

                    // 2. Lazy cold state before hover
                    check(!alwaysPopup.presentationActive && alwaysPopup.timerWidget === null,
                        "Timer popup PomodoroWidget must stay cold before hover")
                    check(alwaysPopup.liquidPresentationKind === "timer",
                        "TimerIndicatorTooltip liquidPresentationKind must be 'timer'")
                    check(alwaysPopup.keyboardFocusOnDemand === true,
                        "TimerIndicatorTooltip must enable keyboardFocusOnDemand for inline inputs")
                    check(islandPopup._isFloatingIslandPopup === true,
                        "Detached island Timer popup must report _isFloatingIslandPopup=true")

                    // 3. Hover opens full interactive Timers popup matching Left Edgebar Timers tab
                    openPopupViaHover(alwaysPopup)
                    const pWidget = alwaysPopup.timerWidget
                    check(!!pWidget && pWidget.objectName === "timerPopupPomodoroWidget", "timerPopupPomodoroWidget missing")
                    check(pWidget.compactMode === true, "Timer popup PomodoroWidget must use compactMode=true")
                    check(pWidget.showTabBar === true, "Timer popup PomodoroWidget must show Pomodoro/Timer/Stopwatch tab bar")
                    check(pWidget.showPinButton === false, "Timer popup PomodoroWidget must hide legacy pin-to-bar button")
                    const tabBar = findByObjectName(alwaysPopup.contentItem, "timerModeTabBar")
                    check(!!tabBar && tabBar.visible && tabBar.tabs.length === 3,
                        "Timer popup must show 3-tab PillTabBar (Pomodoro / Timer / Stopwatch)")
                    const pHg = findByObjectName(alwaysPopup.contentItem, "pomodoroHourglass")
                    check(!!pHg && pHg.visible, "Pomodoro Hourglass must be visible inside Timer hover popup")

                    // Free tab switching inside open popup updates TimerService tab
                    pWidget.currentTab = 2
                    wait(50)
                    check(Persistent.states.timer.tab === 2, "Switching to Stopwatch tab inside popup must persist tab=2")
                    const swStage = findByObjectName(alwaysPopup.contentItem, "stopwatchStage")
                    check(!!swStage && swStage.visible, "Stopwatch stage must appear on tab 2")
                    closePopupHover(alwaysPopup)
                    check(alwaysPopup.timerWidget === null, "Closing Timer popup must unload timerViewLoader")

                    // Reopen while idle -> restores persisted tab 2 (Stopwatch)
                    openPopupViaHover(alwaysPopup)
                    check(alwaysPopup.timerWidget.currentTab === 2,
                        "Idle reopen must restore persisted tab 2, got " + alwaysPopup.timerWidget.currentTab)
                    closePopupHover(alwaysPopup)

                    // 4. Active-tab auto-selection & single-page lazy materialization on hover open
                    Persistent.states.timer.tab = 0
                    TimerService.startCountdown(90)
                    wait(40)
                    openPopupViaHover(alwaysPopup)
                    check(alwaysPopup.timerWidget.currentTab === 1,
                        "Active Countdown must auto-select tab 1, got " + alwaysPopup.timerWidget.currentTab)
                    check(alwaysPopup.timerWidget.pomodoroMaterialized === false
                        && alwaysPopup.timerWidget.countdownMaterialized === true,
                        "Opening directly on active Countdown must NOT wastefully materialize PomodoroTimer")
                    const cHg = findByObjectName(alwaysPopup.contentItem, "countdownHourglass")
                    check(!!cHg && cHg.visible, "Countdown Hourglass must be visible on tab 1")
                    closePopupHover(alwaysPopup)

                    TimerService.resetCountdown()
                    TimerService.toggleStopwatch()
                    wait(60)
                    openPopupViaHover(alwaysPopup)
                    check(alwaysPopup.timerWidget.currentTab === 2,
                        "Active Stopwatch must auto-select tab 2, got " + alwaysPopup.timerWidget.currentTab)
                    closePopupHover(alwaysPopup)

                    TimerService.stopwatchReset()
                    TimerService.togglePomodoro()
                    wait(60)
                    openPopupViaHover(alwaysPopup)
                    check(alwaysPopup.timerWidget.currentTab === 0,
                        "Active Pomodoro must auto-select tab 0, got " + alwaysPopup.timerWidget.currentTab)
                    closePopupHover(alwaysPopup)
                    resetAllTimers()
                    wait(100)

                    // 5. Auto-hide Timer module: Reset inside open hover popup must NOT slam popup shut!
                    waitFor(() => !autoMod.visible && !autoMod.contentAvailable && autoMod.naturalSpan === 0,
                        2500, "Idle autoHide timer module hidden with naturalSpan=0")
                    TimerService.startCountdown(45)
                    waitFor(() => autoMod.visible && autoMod.effectiveRevealProgress >= 0.99, 2500, "autoTimer reveal")
                    openPopupViaHover(autoPopup)
                    check(autoFeat._popupActiveHold === true, "autoTimer _popupActiveHold must latch true while popup is open")
                    check(autoPopup.timerWidget.currentTab === 1, "autoTimer popup must auto-select active Countdown tab")

                    // Reset timer while popup is open!
                    TimerService.resetCountdown()
                    wait(120)
                    check(!autoFeat.anyActive, "Countdown should now be inactive")
                    check(autoFeat.showPopupIdle === true,
                        "showPopupIdle must hold autoTimer visible while hover popup is open"
                        + " (hold=" + autoFeat._popupActiveHold
                        + " pinned=" + autoFeat.showPinnedIdle
                        + " any=" + autoFeat.anyActive
                        + " vis=" + autoFeat.visible
                        + " modVis=" + autoMod.visible
                        + " modEn=" + autoMod.enabled
                        + " popAct=" + autoPopup.presentationActive
                        + " popReq=" + autoPopup.requestedVisible
                        + " anchRdy=" + autoPopup._anchorReady
                        + " popHeld=" + autoMod.autoHidePopupHeld
                        + " condLive=" + autoMod.conditionalLiveActive + ")")
                    check(autoFeat.contentAvailable === true && autoFeat.visible === true,
                        "autoTimer must stay visible after Reset while hover popup remains open")
                    check(autoPopup.presentationActive === true,
                        "Hover popup must NOT slam shut when timer is reset inside it")

                    // Release hover -> popup closes -> autoTimer cleanly collapses back to 0!
                    closePopupHover(autoPopup)
                    waitFor(() => !autoMod.visible && !autoMod.contentAvailable && autoMod.naturalSpan === 0,
                        2500, "autoTimer clean collapse after hover leave")
                    check(autoFeat._popupActiveHold === false && autoFeat.showPopupIdle === false,
                        "autoTimer popup hold flags must clear after popup closes")

                    // 6. Inline TextInput focus hold (via real mouseClick), peer-hover survival, Return focus drop & Escape arbitration
                    const peerBattPopup = bar.itemForId("peerBattery").companionPopup
                    check(!!peerBattPopup, "peerBattery companionPopup missing")

                    resetAllTimers()
                    TimerService.setCountdownDuration(300)
                    Persistent.states.timer.tab = 1
                    openPopupViaHover(alwaysPopup)
                    check(alwaysPopup.timerWidget.currentTab === 1, "Expected Countdown tab")
                    const minInput = findByObjectName(alwaysPopup.contentItem, "countdownMinutesInput")
                    check(!!minInput && minInput.visible, "countdownMinutesInput missing in Countdown edit mode")
                    if (typeof win.requestActivate === "function")
                        win.requestActivate()
                    const minPt = minInput.mapToItem(win.contentItem, minInput.width / 2, minInput.height / 2)
                    mouseClick(win.contentItem, minPt.x, minPt.y, Qt.LeftButton)
                    waitFor(() => alwaysPopup._editableInputFocused === true, 1000, "real mouseClick editableInputFocused true")
                    check(alwaysPopup._interactionHold === true, "Inline TextInput focus must set _interactionHold=true")
                    check(alwaysPopup.keyboardFocus === true && alwaysPopup.closeOnOutsideClick === true,
                        "Inline TextInput focus must elevate keyboardFocus & closeOnOutsideClick")
                    check(alwaysPopup.fifoAutoClosable === false,
                        "Inline TextInput focus must disable fifoAutoClosable while typing")

                    // Pointer leaves popup AND brushes another module (Battery) -> popup MUST stay open while typing!
                    alwaysPopup._bodyHovered = false
                    alwaysPopup._contentHovered = false
                    peerBattPopup._bodyHovered = true
                    wait(320)
                    check(alwaysPopup.presentationActive === true && alwaysPopup._editableInputFocused === true,
                        "Screen Edge Timer popup must stay open while typing even if pointer brushes another module")
                    peerBattPopup._bodyHovered = false
                    waitFor(() => !peerBattPopup.presentationActive, 2500, "peerBattery close")

                    // Pressing Return starts Countdown and drops _editableInputFocused immediately (no 150ms fade linger)
                    keyClick(Qt.Key_Return)
                    wait(20)
                    check(TimerService.countdownRunning === true, "Return inside Countdown input must start countdown")
                    check(alwaysPopup._editableInputFocused === false, "Countdown start must drop editable input focus immediately")
                    TimerService.resetCountdown()
                    waitFor(() => !alwaysPopup.presentationActive, 2500, "popup close after Return released input focus")
                    check(!alwaysPopup._interactionHold && !alwaysPopup.keyboardFocus,
                        "Focus & interactionHold must clear on close")

                    // Detached Island typing must also survive pointer brushing a Screen Edge module
                    TimerService.setCountdownDuration(300)
                    Persistent.states.timer.tab = 1
                    openPopupViaHover(islandPopup)
                    const islMinInput = findByObjectName(islandPopup.contentItem, "countdownMinutesInput")
                    islMinInput.forceActiveFocus()
                    waitFor(() => islandPopup._editableInputFocused === true, 1000, "island editableInputFocused")
                    islandPopup._bodyHovered = false
                    peerBattPopup._bodyHovered = true
                    wait(320)
                    check(islandPopup.presentationActive === true && islandPopup._editableInputFocused === true,
                        "Detached Island Timer popup must stay open while typing even when pointer brushes another module")
                    peerBattPopup._bodyHovered = false
                    islandPopup.requestClose()
                    waitFor(() => !islandPopup.presentationActive && !peerBattPopup.presentationActive, 2500, "island & battery close")

                    // 6b. Escape shortcut arbitration (zero ambiguity across alone / Perimeter sidebar / QuickNotes)
                    openPopupViaHover(alwaysPopup)
                    keyClick(Qt.Key_Escape)
                    wait(350)
                    check(!alwaysPopup.presentationActive, "Escape on standalone Timer popup must retract it")
                    alwaysPopup._bodyHovered = false
                    waitFor(() => !alwaysPopup.presentationActive, 2500, "alone esc close")

                    win.anyInteractiveBodyPresented = true
                    win.perimEscapeCount = 0
                    win.perimAmbiguousCount = 0
                    openPopupViaHover(alwaysPopup)
                    keyClick(Qt.Key_Escape)
                    wait(80)
                    check(win.perimEscapeCount === 1 && win.perimAmbiguousCount === 0,
                        "Escape while Sidebar/interactive body is open & Timer passively hovered must route to Perimeter with 0 ambiguity"
                        + " (esc=" + win.perimEscapeCount + " amb=" + win.perimAmbiguousCount + ")")
                    win.anyInteractiveBodyPresented = false
                    closePopupHover(alwaysPopup)

                    // Pinned QuickNotes + typing in Timer -> Escape releases Timer input focus cleanly without touching QuickNotes
                    qnPopup.popupPinned = true
                    waitFor(() => qnPopup.presentationActive, 2000, "QuickNotes pinned open")
                    wait(60)
                    TimerService.setCountdownDuration(300)
                    Persistent.states.timer.tab = 1
                    openPopupViaHover(alwaysPopup)
                    const escMinInput = findByObjectName(alwaysPopup.contentItem, "countdownMinutesInput")
                    escMinInput.forceActiveFocus()
                    waitFor(() => alwaysPopup._editableInputFocused === true, 1000, "timer input focused over pinned QuickNotes")
                    wait(40)
                    keyClick(Qt.Key_Escape)
                    wait(100)
                    check(!alwaysPopup._editableInputFocused, "Escape must release Timer input focus even when QuickNotesPopup is pinned")
                    check(qnPopup.popupPinned && qnPopup.presentationActive, "Escape on Timer input must leave pinned QuickNotesPopup untouched")
                    closePopupHover(alwaysPopup)

                    // Editing QuickNotes + passively hovering Timer -> Escape still exits QuickNotes editor cleanly
                    qnPopup.editorFocused = true
                    wait(40)
                    openPopupViaHover(alwaysPopup)
                    keyClick(Qt.Key_Escape)
                    wait(100)
                    check(!qnPopup.editorFocused && qnPopup.escapeArmed,
                        "Escape while QuickNotes editor is active & Timer passively hovered must exit QuickNotes editor cleanly")
                    closePopupHover(alwaysPopup)
                    qnPopup.popupPinned = false
                    qnPopup.dismissPresentation()
                    waitFor(() => !qnPopup.presentationActive, 2500, "QuickNotes close")

                    // 6c. Classic non-Abyss StyledPopup (_liquidController === null)
                    let classicPopup = null
                    const cRes = classicTimer.resources || []
                    for (let ci = 0; ci < cRes.length; ++ci) {
                        if (cRes[ci].liquidPresentationKind === "timer")
                            classicPopup = cRes[ci]
                    }
                    check(!!classicPopup && classicPopup._liquidController === null, "Classic TimerIndicator must have _liquidController === null")
                    classicPopup._bodyHovered = true
                    waitFor(() => classicPopup.active && classicPopup.presentationActive && classicPopup.timerWidget !== null,
                        2500, "classic non-Abyss Timer popup open")
                    check(Boolean(classicPopup.presentationWindow), "Classic Timer popup must host a live PanelWindow")
                    classicPopup._bodyHovered = false
                    waitFor(() => !classicPopup.presentationActive, 2500, "classic Timer popup close")

                    // 7. Corner-wrap & Detached Island hover popups + Edit preview hover suppression
                    openPopupViaHover(cwPopup)
                    check(!!cwPopup.timerWidget && cwPopup.timerWidget.visible,
                        "Corner-wrap Timer must present PomodoroWidget on hover")
                    closePopupHover(cwPopup)

                    openPopupViaHover(islandPopup)
                    check(!!islandPopup.timerWidget && islandPopup.timerWidget.visible,
                        "Detached Island Timer must present PomodoroWidget on hover")
                    closePopupHover(islandPopup)

                    // Edit preview disables hover on idle autoTimer
                    bar.editing = true
                    waitFor(() => autoFeat.showEditPreview === true, 2000, "autoTimer edit preview")
                    check(autoFeat.hoverEnabled === false && autoPopup.hoverActivates === false,
                        "Edit preview must disable hover and hoverActivates on TimerIndicator")
                    bar.editing = false
                    waitFor(() => !autoMod.visible, 2500, "autoTimer exit edit mode")

                    // 8. Boundary-size zero-clipping & zero-overlap gate (min 280x300, default 420x300, max 720x640)
                    resetAllTimers()
                    TimerService.setCountdownDuration(300)
                    openPopupViaHover(alwaysPopup)
                    const presets = [
                        { name: "min", w: 280, h: 300 },
                        { name: "default", w: 420, h: 300 },
                        { name: "max", w: 720, h: 640 }
                    ]
                    const contentRoot = alwaysPopup.contentItem
                    for (const p of presets) {
                        Config.setNestedValue("quickNotes.popupWidth", p.w)
                        Config.setNestedValue("quickNotes.popupHeight", p.h)
                        wait(80)
                        check(Math.abs(contentRoot.implicitWidth - (p.w - 18)) <= 0.5,
                            p.name + ": implicitWidth mismatch " + contentRoot.implicitWidth + " vs " + (p.w - 18))
                        check(Math.abs(contentRoot.implicitHeight - (p.h - 18)) <= 0.5,
                            p.name + ": implicitHeight mismatch " + contentRoot.implicitHeight + " vs " + (p.h - 18))

                        // Tab bar centered & unclipped
                        const tb = findByObjectName(contentRoot, "timerModeTabBar")
                        const rTb = assertInside(tb, contentRoot, p.name + " timerModeTabBar")
                        check(Math.abs((rTb.x + rTb.w / 2) - contentRoot.width / 2) <= 2.0,
                            p.name + ": timerModeTabBar not horizontally centered")

                        // Tab 0: Pomodoro
                        alwaysPopup.timerWidget.currentTab = 0
                        wait(80)
                        const rHeader = assertInside(findByObjectName(contentRoot, "pomodoroFocusHeader"), contentRoot, p.name + " pomodoroHeader")
                        const rHg = assertInside(findByObjectName(contentRoot, "pomodoroHourglass"), contentRoot, p.name + " pomodoroHourglass")
                        const pControls = findByObjectName(contentRoot, "pomodoroControlsRow")
                        const rCtrl = assertInside(pControls, contentRoot, p.name + " pomodoroControlsRow")
                        check(rTb.bottom <= rHeader.y + 1, p.name + ": tabBar overlaps pomodoroHeader")
                        check(rHg.bottom <= rCtrl.y + 2, p.name + ": pomodoroHourglass overlaps controlsRow")
                        const rStart = assertInside(findByObjectName(contentRoot, "pomodoroStartButton"), pControls, p.name + " pStart")
                        const rReset = assertInside(findByObjectName(contentRoot, "pomodoroResetButton"), pControls, p.name + " pReset")
                        const rSkip = assertInside(findByObjectName(contentRoot, "pomodoroSkipButton"), pControls, p.name + " pSkip")
                        const rCust = assertInside(findByObjectName(contentRoot, "pomodoroCustomizeButton"), pControls, p.name + " pCust")
                        check(rStart.right + 1 <= rReset.x && rReset.right + 1 <= rSkip.x && rSkip.right + 1 <= rCust.x,
                            p.name + ": Pomodoro controls overlap")

                        // Tab 1: Countdown (edit row, presets, controls, Customize)
                        alwaysPopup.timerWidget.currentTab = 1
                        wait(80)
                        assertInside(findByObjectName(contentRoot, "countdownHourglass"), contentRoot, p.name + " countdownHourglass")
                        assertInside(findByObjectName(contentRoot, "countdownMinutesInput"), contentRoot, p.name + " countdownMinutesInput")
                        assertInside(findByObjectName(contentRoot, "countdownSecondsInput"), contentRoot, p.name + " countdownSecondsInput")
                        assertInside(findByObjectName(contentRoot, "countdownPresetsRow"), contentRoot, p.name + " countdownPresetsRow")
                        const cdCtrl = findByObjectName(contentRoot, "countdownControlsRow")
                        assertInside(cdCtrl, contentRoot, p.name + " countdownControlsRow")
                        const rCdS = assertInside(findByObjectName(contentRoot, "countdownStartButton"), cdCtrl, p.name + " cdStart")
                        const rCdR = assertInside(findByObjectName(contentRoot, "countdownResetButton"), cdCtrl, p.name + " cdReset")
                        const rCdC = assertInside(findByObjectName(contentRoot, "countdownCustomizeButton"), cdCtrl, p.name + " cdCust")
                        check(rCdS.right + 1 <= rCdR.x && rCdR.right + 1 <= rCdC.x, p.name + ": Countdown controls overlap")

                        // Tab 2: Stopwatch (idle + laps)
                        alwaysPopup.timerWidget.currentTab = 2
                        wait(80)
                        assertInside(findByObjectName(contentRoot, "stopwatchStage"), contentRoot, p.name + " stopwatchStage")
                        assertInside(findByObjectName(contentRoot, "stopwatchElapsed"), contentRoot, p.name + " stopwatchElapsed")
                        TimerService.toggleStopwatch()
                        for (let lap = 0; lap < 4; ++lap)
                            TimerService.stopwatchRecordLap()
                        wait(60)
                        assertInside(findByObjectName(contentRoot, "stopwatchElapsed"), contentRoot, p.name + " stopwatchElapsedWithLaps")
                        const swCtrl = findByObjectName(contentRoot, "stopwatchControlsRow")
                        assertInside(swCtrl, contentRoot, p.name + " stopwatchControlsRow")
                        TimerService.stopwatchReset()
                        wait(40)
                    }
                    Config.setNestedValue("quickNotes.popupWidth", 420)
                    Config.setNestedValue("quickNotes.popupHeight", 300)
                    closePopupHover(alwaysPopup)
                    resetAllTimers()

                    // 9. Idle countdownDuration / states reload must sync countdownSecondsLeft & pomodoroSecondsLeft so autoHide timer stays hidden
                    TimerService.startCountdown(60, "Rest")
                    waitFor(() => autoMod.visible && autoFeat.countdownActive === true, 2000, "autoTimer active on 60s rest countdown")
                    TimerService.stopCountdown()
                    waitFor(() => !autoMod.visible && !autoMod.contentAvailable && autoMod.naturalSpan === 0,
                        2500, "autoTimer hidden after stopCountdown")
                    Persistent.states.timer.countdown.duration = 130
                    wait(120)
                    check(TimerService.countdownDuration === 130 && TimerService.countdownSecondsLeft === 130,
                        "Idle persisted duration increase must sync countdownSecondsLeft (" + TimerService.countdownSecondsLeft + "/" + TimerService.countdownDuration + ")")
                    check(!autoFeat.countdownActive && !autoFeat.anyActive && !autoFeat.contentAvailable && !autoMod.visible,
                        "Auto-hide timer must stay hidden after idle countdownDuration increase")
                    TimerService.pomodoroSecondsLeft = Math.max(0, TimerService.pomodoroLapDuration - 45)
                    Persistent.states.timer.pomodoro.running = false
                    Persistent.states.timer.pomodoro.paused = false
                    TimerService._restorePersistedTimers()
                    wait(60)
                    check(TimerService.pomodoroSecondsLeft === TimerService.pomodoroLapDuration && !autoFeat.pomodoroActive,
                        "Restoring idle pomodoro must reset stale pomodoroSecondsLeft")
                    resetAllTimers()
                    AbyssRenderPolicy._testProfileOverride = ""

                    console.info("TIMER_HOVER_POPUP_RUNTIME_PASS")
                } catch (e) {
                    console.error("TIMER_HOVER_POPUP_RUNTIME_FAIL:", e.message, e.stack || "")
                }
                Qt.quit()
            }
        }

        Timer {
            interval: 100
            running: true
            onTriggered: test.run()
        }
    }
}
'''


PERIMETER_QML = r'''
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss
import qs.modules.abyss.looks

ShellRoot {
    id: root
    property int phase: 0
    property int ticks: 0
    property bool finished: false
    readonly property var outputNames: ["Virtual-0", "Virtual-1", "winit", "WL-1", "headless-1", ""]

    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.shellEntryReady = true
        GlobalStates.deferredPanelsReady = true
        GlobalStates.desktopEditMode = false
        GlobalStates.abyssEditing = false
    }

    AbyssPerimeter { id: perim }

    function fail(msg) {
        if (root.finished) return
        root.finished = true
        console.error("TIMER_PERIMETER_FAIL:", msg)
        Qt.quit()
    }

    function check(cond, msg) {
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
            const hit = findChild(kids[i], pred)
            if (hit) return hit
        }
        return null
    }

    function configureLayouts(activeOutput) {
        const base = [
            { id: "edgeTimer", kind: "timer", edge: "top", position: 0.30, enabled: true, autoHide: false },
            { id: "islandTimer", kind: "timer", edge: "top", position: 0.70, enabled: true, detached: true, autoHide: false }
        ]
        const names = root.outputNames.filter(n => n.length > 0)
        if (activeOutput && activeOutput.length > 0 && names.indexOf(activeOutput) < 0)
            names.push(activeOutput)
        const layouts = names.map(out => ({
            outputName: out,
            size: 1,
            gap: 8,
            edgeSizes: { top: 1, right: 1, bottom: 1, left: 1 },
            edgeThicknesses: { top: -1, right: -1, bottom: -1, left: -1 },
            edgeWidthAffectsModules: { top: false, right: false, bottom: false, left: false },
            edgeJoinModules: { top: false, right: false, bottom: false, left: false },
            singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" },
            placements: base.map(p => Object.assign({}, p))
        }))
        Config.setNestedValue("abyss.modules.outputLayouts", layouts)
    }

    property var _host: null
    property var _sceneRoot: null
    property var _edgePopup: null
    property var _islandPopup: null

    function findStyledHostFor(styledPopup) {
        return root.findChild(root._sceneRoot,
            c => String(c.identity ?? "").startsWith("styledPopup") && c.hostedPopup === styledPopup)
    }

    Timer {
        interval: 80
        running: !root.finished
        repeat: true
        onTriggered: {
            if (root.finished) return
            root.ticks++
            if (root.ticks > 120) {
                root.fail("timeout at phase " + root.phase)
                return
            }
            const host = perim.outputHosts && perim.outputHosts.length > 0 ? perim.outputHosts[0] : null
            if (!host || !host.nativeFieldReady) return
            const bar = host.widthModuleLayer
            const sceneRoot = bar ? bar.parent : null
            if (!bar || !sceneRoot) return

            if (root.phase === 0) {
                if (!Config.ready || !Persistent.ready) return
                Config.setNestedValue("panelFamily", "abyss")
                Config.setNestedValue("quickNotes.popupWidth", 520)
                Config.setNestedValue("quickNotes.popupHeight", 360)
                root.configureLayouts(String(host.outputName ?? ""))
                root._host = host
                root._sceneRoot = sceneRoot
                root.phase = 1
                root.ticks = 0
                return
            }
            if (root.phase === 1) {
                const em = bar.itemForId("edgeTimer")
                const im = bar.itemForId("islandTimer")
                if (!em || !em.companionPopup?._anchorReady || !em.companionPopup._liquidController
                        || !im || !im.companionPopup?._anchorReady || !im.companionPopup._liquidController)
                    return
                root._edgePopup = em.companionPopup
                root._islandPopup = im.companionPopup
                // Open Screen Edge Timer in Performance profile
                AbyssRenderPolicy._testProfileOverride = "performance"
                root._edgePopup._bodyHovered = true
                root.phase = 2
                root.ticks = 0
                return
            }
            if (root.phase === 2) {
                const h = root.findStyledHostFor(root._edgePopup)
                if (!h || !h.open || !root._edgePopup.timerWidget) return
                if (!root.check(h.presentationKind === "timer", "styledPopupHost presentationKind must be 'timer', got " + h.presentationKind)) return
                if (!root.check(h.singleExternalReveal === true, "styledPopupHost singleExternalReveal must be true for timer")) return
                if (!root.check(h.popupCanShrink === true, "styledPopupHost popupCanShrink must be true for timer")) return
                if (!root.check(h.minimumSpan === 280 && h.minimumDepth === 300,
                    "horizontal timer popup shrink floors must be 280x300, got " + h.minimumSpan + "x" + h.minimumDepth)) return
                if (!root.check(h.floatingPopup === false, "Screen Edge Timer host must not be floatingPopup")) return
                // Switch to Power Saver while closing, then re-open in Power Saver pure-fade!
                root._edgePopup._bodyHovered = false
                root.phase = 3
                root.ticks = 0
                return
            }
            if (root.phase === 3) {
                if (root._edgePopup.presentationActive) return
                AbyssRenderPolicy._testProfileOverride = "power-saver"
                root._edgePopup._bodyHovered = true
                root.phase = 4
                root.ticks = 0
                return
            }
            if (root.phase === 4) {
                const h = root.findStyledHostFor(root._edgePopup)
                if (!h || !h.open || !root._edgePopup.timerWidget) return
                if (!root.check(h.useFadePresentation === true && Boolean(h.record?.fadeSurface) === true,
                    "Power Saver Timer popup must use fade presentation (useFade=" + h.useFadePresentation + " fadeSurf=" + h.record?.fadeSurface + ")")) return
                root._edgePopup._bodyHovered = false
                root.phase = 5
                root.ticks = 0
                return
            }
            if (root.phase === 5) {
                if (root._edgePopup.presentationActive) return
                AbyssRenderPolicy._testProfileOverride = "performance"
                root._islandPopup._bodyHovered = true
                root.phase = 6
                root.ticks = 0
                return
            }
            if (root.phase === 6) {
                const h = root.findStyledHostFor(root._islandPopup)
                if (!h || !h.open || !root._islandPopup.timerWidget) return
                if (!root.check(h.presentationKind === "timer", "Island Timer host presentationKind must be 'timer'")) return
                if (!root.check(h.floatingPopup === true, "Detached Island Timer host must set floatingPopup=true")) return
                root._islandPopup._bodyHovered = false
                root.phase = 7
                root.ticks = 0
                return
            }
            if (root.phase === 7) {
                if (root._islandPopup.presentationActive) return
                AbyssRenderPolicy._testProfileOverride = ""
                root.finished = true
                console.info("TIMER_PERIMETER_PASS")
                Qt.quit()
            }
        }
    }
}
'''


def _run_qml_phase(qml_src: str, pass_token: str, fail_token: str, prefix: str) -> None:
    with tempfile.TemporaryDirectory(prefix=prefix) as td:
        folder = Path(td)
        for entry in ("modules", "services", "qmldir", "GlobalStates.qml", "assets", "scripts", "defaults", "translations"):
            (folder / entry).symlink_to(ROOT / entry)
        (folder / "shell.qml").write_text(qml_src, encoding="utf-8")

        cfg_dir = folder / "config/alis"
        cfg_dir.mkdir(parents=True, exist_ok=True)
        cfg = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
        cfg["panelFamily"] = "abyss"
        cfg["abyss"]["companion"]["enabled"] = False
        cfg["shellUpdates"]["enabled"] = False
        (cfg_dir / "config.json").write_text(json.dumps(cfg, indent=2), encoding="utf-8")

        with private_wayland(folder) as env:
            if env is None:
                env = {
                    "QT_QPA_PLATFORM": "offscreen",
                    "QT_QUICK_BACKEND": "software",
                    "XDG_CONFIG_HOME": str(folder / "config"),
                    "XDG_STATE_HOME": str(folder / "state"),
                    "XDG_CACHE_HOME": str(folder / "cache"),
                    "XDG_DATA_HOME": str(folder / "data"),
                }
            res = run_qs(folder, env, timeout=50)

        out = res.stdout.strip()
        bad = [
            fail_token,
            "ReferenceError:",
            "TypeError:",
            "Unable to assign",
            "Cannot assign",
            "Binding loop",
            "Failed to load configuration",
        ]
        if res.returncode != 0 or pass_token not in out or any(b in out for b in bad):
            print(out)
            raise SystemExit(1)
        print(pass_token)


def main() -> None:
    verify_static_contracts()
    _run_qml_phase(QML, "TIMER_HOVER_POPUP_RUNTIME_PASS", "TIMER_HOVER_POPUP_RUNTIME_FAIL", "alis-timer-hover-popup-")
    _run_qml_phase(PERIMETER_QML, "TIMER_PERIMETER_PASS", "TIMER_PERIMETER_FAIL", "alis-timer-perimeter-")


if __name__ == "__main__":
    main()
