import qs
import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss.looks
import qs.services

/**
 * Compact timer indicator for the ii bar.
 * Shows when pomodoro, countdown, or stopwatch is active.
 */
MouseArea {
    id: root
    // A pointer click can retain activeFocus after hover ends. Keep popup
    // keyboard focus affordance without treating pointer focus as hover.
    property bool _pointerFocused: false
    onPressed: root._pointerFocused = true
    onActiveFocusChanged: {
        if (!root.activeFocus)
            root._pointerFocused = false
    }
    property bool vertical: false
    property real contentRotation: 0
    property bool editPreview: GlobalStates.abyssEditing
        && (Config.options?.panelFamily ?? "abyss") === "abyss"
        && (GlobalStates.abyssEditorTargetOutput === ""
            || !root.QsWindow.window?.screen?.name
            || GlobalStates.abyssEditorTargetOutput === root.QsWindow.window.screen.name)
    property bool alwaysShow: false
    property bool _live: true
    property bool _popupActiveHold: false
    Component.onDestruction: root._live = false
    readonly property bool verticalContent: Math.abs(root.contentRotation) === 90

    readonly property bool pinnedToBar: Persistent.states?.timer?.pinnedToBar ?? false

    readonly property bool pomodoroRunning: TimerService?.pomodoroRunning ?? false
    readonly property bool countdownRunning: TimerService?.countdownRunning ?? false
    readonly property bool stopwatchRunning: TimerService?.stopwatchRunning ?? false

    readonly property bool pomodoroActive: pomodoroRunning || (TimerService?.pomodoroSecondsLeft ?? 0) < (TimerService?.pomodoroLapDuration ?? 0)
    readonly property bool countdownFinished: !countdownRunning && (TimerService?.countdownSecondsLeft ?? 0) <= 0
        && (TimerService?.countdownDuration ?? 0) > 0

    readonly property bool countdownActive: !countdownFinished && (countdownRunning
        || (TimerService?.countdownSecondsLeft ?? 0) < (TimerService?.countdownDuration ?? 0))
    readonly property bool stopwatchActive: stopwatchRunning || (TimerService?.stopwatchTime ?? 0) > 0 || ((TimerService?.stopwatchLaps?.length ?? 0) > 0)

    readonly property bool anyActive: pomodoroActive || countdownActive || stopwatchActive

    readonly property bool showPinnedIdle: (pinnedToBar || alwaysShow) && !anyActive
    readonly property bool showPopupIdle: _popupActiveHold && !anyActive && !showPinnedIdle
    readonly property bool showIdleFace: showPinnedIdle || showPopupIdle
    readonly property bool showEditPreview: editPreview && !anyActive && !showIdleFace
    readonly property bool contentAvailable: anyActive || pinnedToBar || alwaysShow || _popupActiveHold || editPreview

    readonly property bool currentRunning: {
        if (root.pomodoroActive) return root.pomodoroRunning && !(TimerService?.pomodoroPaused ?? false)
        if (root.countdownActive) return root.countdownRunning && !(TimerService?.countdownPaused ?? false)
        if (root.stopwatchActive) return root.stopwatchRunning && !(TimerService?.stopwatchPaused ?? false)
        return false
    }

    readonly property bool paused: root.anyActive && !root.currentRunning

    readonly property string timeText: {
        if (pomodoroActive) {
            const secs = TimerService?.pomodoroSecondsLeft ?? 0
            const mins = Math.floor(secs / 60).toString().padStart(2, '0')
            const s = Math.floor(secs % 60).toString().padStart(2, '0')
            return `${mins}:${s}`
        }
        if (countdownActive) {
            const secs = TimerService?.countdownSecondsLeft ?? 0
            const mins = Math.floor(secs / 60).toString().padStart(2, '0')
            const s = Math.floor(secs % 60).toString().padStart(2, '0')
            return `${mins}:${s}`
        }
        if (stopwatchActive) {
            const total = TimerService?.stopwatchTime ?? 0
            const secs = Math.floor(total / 100)
            const mins = Math.floor(secs / 60)
            const s = secs % 60
            return `${mins.toString().padStart(2, '0')}:${s.toString().padStart(2, '0')}`
        }
        if (showEditPreview)
            return "25:00"
        return ""
    }

    readonly property string iconName: {
        if (pomodoroActive)
            return (TimerService?.pomodoroBreak ?? false) ? "coffee" : "target"
        if (countdownActive)
            return "hourglass_top"
        if (stopwatchActive)
            return "timer"
        return "schedule"
    }

    readonly property color accentColor: {
        if (pomodoroActive || showEditPreview) {
            return (pomodoroActive && (TimerService?.pomodoroBreak ?? false))
                ? Appearance.colors.colTertiary
                : Appearance.colors.colPrimary
        }
        if (countdownActive)
            return Appearance.colors.colSecondary
        return Appearance.colors.colOnLayer1
    }

    readonly property real _targetImplicitWidth: root.contentAvailable
        ? (root.vertical ? 34 * Appearance.sizes.barModuleScale : pill.width + 4 * Appearance.sizes.barModuleScale) : 0
    property real _animatedImplicitWidth: _targetImplicitWidth
    visible: root.contentAvailable
    implicitWidth: root.contentAvailable
        ? (root.showEditPreview ? _targetImplicitWidth : _animatedImplicitWidth) : 0
    implicitHeight: root.vertical
        ? (root.contentAvailable ? 34 * Appearance.sizes.barModuleScale : 0)
        : Appearance.sizes.barHeight

    hoverEnabled: !root.showEditPreview
    cursorShape: Qt.ArrowCursor
    acceptedButtons: Qt.NoButton
    activeFocusOnTab: root.visible && !root.showEditPreview

    Accessible.role: Accessible.StaticText
    Accessible.name: root.showIdleFace
        ? Translation.tr("Timer")
        : Translation.tr("Timer %1").arg(root.timeText)
    Accessible.focusable: root.visible && !root.showEditPreview

    Behavior on _animatedImplicitWidth {
        // Closing immediately releases Screen Edge geometry and hit testing.
        // Edit-mode sample preview and Abyss slide/liquid reveals snap cleanly.
        enabled: Appearance.animationsEnabled && root.contentAvailable && !root.showEditPreview
            && (Config.options?.panelFamily ?? "ii") !== "abyss"
        NumberAnimation {
            duration: Appearance.animation.elementMoveFast.duration
            easing.type: Appearance.animation.elementMoveFast.type
            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
        }
    }

    // Background pill
    Rectangle {
        id: pill
        anchors.centerIn: parent
        width: root.vertical ? 30 * Appearance.sizes.barModuleScale : contentRow.implicitWidth + 12 * Appearance.sizes.barModuleScale
        height: root.vertical ? 30 * Appearance.sizes.barModuleScale : contentRow.implicitHeight + 8 * Appearance.sizes.barModuleScale
        radius: height / 2
        color: {
            if (root.paused)
                return root.containsMouse
                    ? Appearance.colors.colLayer2Active
                    : Appearance.colors.colLayer2Hover
            if (root.containsMouse)
                return Appearance.colors.colLayer1Hover
            return "transparent"
        }

        Behavior on color {
            enabled: Appearance.animationsEnabled
            animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }
    }

    KeyboardFocusRing {
        anchors.fill: pill
        focusVisible: root.activeFocus
        radius: pill.radius
    }

    RowLayout {
        id: contentRow
        anchors.centerIn: pill
        spacing: 4 * Appearance.sizes.barModuleScale
        layoutDirection: root.contentRotation < 0 ? Qt.RightToLeft : Qt.LeftToRight

        Item {
            id: indicatorGlyph
            readonly property bool useHourglass: !root.showIdleFace
                && ((root.pomodoroActive || root.countdownActive) || root.showEditPreview)
            readonly property real activeProgress: root.pomodoroActive
                ? (TimerService.pomodoroSecondsLeft / Math.max(1, TimerService.pomodoroLapDuration))
                : (root.countdownActive
                    ? (TimerService.countdownSecondsLeft / Math.max(1, TimerService.countdownDuration))
                    : (root.showEditPreview ? 0.65 : 1.0))
            readonly property color glyphColor: root.paused
                ? Appearance.colors.colOnLayer1Inactive
                : root.accentColor

            implicitWidth: barMaterialIcon.implicitWidth
            implicitHeight: barMaterialIcon.implicitHeight
            Layout.alignment: Qt.AlignVCenter
            rotation: -root.contentRotation

            MaterialSymbol {
                id: barMaterialIcon
                anchors.centerIn: parent
                visible: !indicatorGlyph.useHourglass
                text: root.showIdleFace ? "schedule" : root.iconName
                iconSize: Math.round(Appearance.font.pixelSize.normal * Appearance.sizes.barModuleScale)
                color: indicatorGlyph.glyphColor
            }

            HourglassBarIcon {
                id: barHourglassIcon
                objectName: "barHourglassIcon"
                anchors.centerIn: parent
                visible: indicatorGlyph.useHourglass
                visualStyle: TimerService?.visualStyle ?? "turned"
                progress: indicatorGlyph.activeProgress
                paused: root.paused
                color: indicatorGlyph.glyphColor
                iconSize: barMaterialIcon.iconSize
            }

            SequentialAnimation on opacity {
                id: pomodoroAttentionPulse
                running: root.visible && (root.QsWindow.window?.visible ?? true)
                    && root.pomodoroActive && root.pomodoroRunning
                    && !(TimerService?.pomodoroBreak ?? false)
                    && !AbyssRenderPolicy.powerSaver
                loops: 2
                NumberAnimation { to: 0.5; duration: 700; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1.0; duration: 700; easing.type: Easing.InOutSine }
            }
        }

        Item {
            visible: !root.vertical && (!root.verticalContent || !root.showIdleFace)
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: root.verticalContent
                ? timerLabel.implicitHeight
                : timerLabel.implicitWidth
            implicitHeight: root.verticalContent
                ? Math.min(Math.round(28 * Appearance.sizes.barModuleScale), timerLabel.implicitWidth)
                : timerLabel.implicitHeight

            StyledText {
                id: timerLabel
                objectName: "timerIndicatorLabel"
                anchors.centerIn: parent
                width: root.verticalContent ? Math.round(28 * Appearance.sizes.barModuleScale) : implicitWidth
                horizontalAlignment: Text.AlignHCenter
                text: root.verticalContent
                    ? root.timeText.replace(":", "\n")
                    : (root.showIdleFace ? Translation.tr("Timer") : root.timeText)
                font.pixelSize: Math.round((root.verticalContent ? Appearance.font.pixelSize.smaller : Appearance.font.pixelSize.small) * Appearance.sizes.barModuleScale)
                minimumPixelSize: root.verticalContent ? 8 : 0
                fontSizeMode: root.verticalContent ? Text.HorizontalFit : Text.FixedSize
                lineHeight: root.verticalContent ? 0.85 : 1.0
                rotation: -root.contentRotation
                color: root.paused
                    ? Appearance.colors.colOnLayer1Inactive
                    : Appearance.colors.colOnLayer1
            }
        }

        Item {
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: root.paused && !root.vertical ? pauseIcon.implicitWidth : 0
            implicitHeight: pauseIcon.implicitHeight
            visible: implicitWidth > 0.5
            clip: true

            Behavior on implicitWidth {
                enabled: Appearance.animationsEnabled
                animation: NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve }
            }

            MaterialSymbol {
                id: pauseIcon
                anchors.centerIn: parent
                text: "pause"
                iconSize: Math.round(Appearance.font.pixelSize.small * Appearance.sizes.barModuleScale)
                rotation: -root.contentRotation
                color: Appearance.colors.colOnLayer1Inactive
            }
        }
    }

    // Interactive Timers hover popup (matching Left Edgebar's Timers tab)
    TimerIndicatorTooltip {
        id: timerPopup
        hoverTarget: root
        hoverActivates: !root.showEditPreview
        alternativeVisibleCondition: root.activeFocus && !root._pointerFocused
        pomodoroActive: root.pomodoroActive
        countdownActive: root.countdownActive
        stopwatchActive: root.stopwatchActive
        paused: root.paused
        pinnedIdle: root.showIdleFace
        onPresentationActiveChanged: {
            if (timerPopup.presentationActive)
                root._popupActiveHold = true
            else
                Qt.callLater(() => {
                    if (root && root._live && !timerPopup.presentationActive)
                        root._popupActiveHold = false
                })
        }
    }
}
