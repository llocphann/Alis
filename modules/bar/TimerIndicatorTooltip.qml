pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import qs.modules.common
import qs.modules.sidebarRight.pomodoro
import qs.services
import "../common/functions/PopupFocus.js" as PopupFocus

StyledPopup {
    id: root

    property bool pomodoroActive: (TimerService?.pomodoroRunning ?? false)
        || (TimerService?.pomodoroSecondsLeft ?? 0) < (TimerService?.pomodoroLapDuration ?? 0)
    property bool countdownActive: !(!(TimerService?.countdownRunning ?? false)
            && (TimerService?.countdownSecondsLeft ?? 0) <= 0
            && (TimerService?.countdownDuration ?? 0) > 0)
        && ((TimerService?.countdownRunning ?? false)
            || (TimerService?.countdownSecondsLeft ?? 0) < (TimerService?.countdownDuration ?? 0))
    property bool stopwatchActive: (TimerService?.stopwatchRunning ?? false)
        || (TimerService?.stopwatchTime ?? 0) > 0
        || ((TimerService?.stopwatchLaps?.length ?? 0) > 0)
    property bool paused: false
    property bool pinnedIdle: false

    // Match Left Edgebar's Timers tab envelope so switching between Pomodoro,
    // Timer, and Stopwatch never resizes the popup underneath the pointer.
    readonly property real requestedPopupWidth: Math.max(280, Math.min(720,
        Config.options?.quickNotes?.popupWidth ?? 420))
    readonly property real requestedPopupHeight: Math.max(300,
        Math.min(640, Config.options?.quickNotes?.popupHeight ?? 300))

    readonly property bool _editableInputFocused: Boolean(
        root.presentationActive
        && contentRoot.Window.window !== null
        && PopupFocus.editableDescendant(contentRoot.Window.window.activeFocusItem, contentRoot))
    readonly property bool _peerHasKeyboardFocus: Boolean(
        root._liquidController?.activePopups?.some(p => p && p !== root
            && (Boolean(p.keyboardFocus) || Boolean(p.editorFocused) || Boolean(p.escapeArmed))))
    readonly property bool _hostInteractiveBodyActive: Boolean(
        root.presentationWindow?.anyInteractiveBodyPresented)
    property int _openTab: 0
    property bool _widgetMounted: false
    readonly property var timerWidget: timerViewLoader.item

    liquidPresentationKind: "timer"
    popupBackgroundMargin: 0
    // Pre-arm click-to-focus for inline Countdown duration & Pomodoro inputs
    // without stealing focus during passive hover.
    keyboardFocusOnDemand: true
    keyboardFocus: root._editableInputFocused
    exclusiveKeyboardFocus: true
    outsideClickBackdropBelowPopup: true
    closeOnOutsideClick: root._editableInputFocused
    fifoAutoClosable: root.hoverActivates && !root.alternativeVisibleCondition && !root._editableInputFocused

    function _preferredInitialTab(): int {
        if (root.pomodoroActive)
            return 0
        if (root.countdownActive)
            return 1
        if (root.stopwatchActive)
            return 2
        return Math.max(0, Math.min(2, Number(Persistent.states?.timer?.tab ?? 0)))
    }

    function _releaseActiveInputFocus(): void {
        const focused = contentRoot.Window.window?.activeFocusItem ?? null
        if (focused && PopupFocus.editableDescendant(focused, contentRoot))
            focused.focus = false
        contentRoot.focus = false
    }

    property QtObject _windowActiveConnections: Connections {
        target: contentRoot.Window.window
        ignoreUnknownSignals: true
        function onActiveChanged(): void {
            if (contentRoot.Window.window && !contentRoot.Window.window.active
                    && root._editableInputFocused)
                root._releaseActiveInputFocus()
        }
    }

    on_EditableInputFocusedChanged: {
        root._interactionHold = root._editableInputFocused
    }

    onRequestClose: {
        root._interactionHold = false
        root._releaseActiveInputFocus()
    }

    onPresentationActiveChanged: {
        if (root.presentationActive) {
            root._openTab = root._preferredInitialTab()
            root._widgetMounted = true
            if (timerViewLoader.item && timerViewLoader.item.currentTab !== root._openTab)
                timerViewLoader.item.currentTab = root._openTab
        } else {
            root._widgetMounted = false
            root._interactionHold = false
            root._releaseActiveInputFocus()
        }
    }

    Component.onCompleted: {
        if (root.presentationActive) {
            root._openTab = root._preferredInitialTab()
            root._widgetMounted = true
        }
    }

    Component.onDestruction: {
        root._widgetMounted = false
        root._interactionHold = false
    }

    Item {
        id: contentRoot
        objectName: "timerPopupContent"

        function focusPrimarySurface(): void {
            const focused = contentRoot.Window.window?.activeFocusItem ?? null
            if (focused && PopupFocus.editableDescendant(focused, contentRoot))
                return
            contentRoot.forceActiveFocus()
        }

        Shortcut {
            sequences: [StandardKey.Cancel]
            context: Qt.WindowShortcut
            enabled: root.presentationActive
                && !Boolean(root._liquidController?.activeDialog)
                && (root._editableInputFocused
                    || (!root._peerHasKeyboardFocus
                        && (!root._liquidController
                            || ((root._liquidController.popupFocusOwner === null
                                    || root._liquidController.popupFocusOwner === root)
                                && !root._hostInteractiveBodyActive))))
            onActivated: {
                if (root._editableInputFocused) {
                    root._releaseActiveInputFocus()
                } else if (typeof root.retractPresentation === "function") {
                    root.retractPresentation()
                }
            }
        }

        implicitWidth: Math.max(1,
            root.requestedPopupWidth - root._contentPadding * 2)
        implicitHeight: Math.max(1,
            root.requestedPopupHeight - root._contentPadding * 2)
        width: parent ? parent.width : implicitWidth
        height: parent ? parent.height : implicitHeight

        Loader {
            id: timerViewLoader
            objectName: "timerPopupWidgetLoader"
            anchors.fill: parent
            // Keep Pomodoro/Countdown/Stopwatch cold until hovered; live state
            // remains service-owned in TimerService.
            active: root.presentationActive && root._widgetMounted
            sourceComponent: PomodoroWidget {
                objectName: "timerPopupPomodoroWidget"
                compactMode: true
                showPinButton: false
                showTabBar: true
                currentTab: root._openTab
            }
        }
    }
}
