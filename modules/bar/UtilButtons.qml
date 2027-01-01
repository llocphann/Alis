import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import QtQuick
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import Quickshell.Services.Pipewire

Item {
    id: root
    property bool borderless: Config.options?.bar?.borderless ?? false
    property bool vertical: false
    property real contentRotation: 0
    property var moduleSettings: null
    function _utilBool(key, fallback): bool {
        if (root.moduleSettings && typeof root.moduleSettings[key] === "boolean")
            return root.moduleSettings[key]
        return Boolean(Config.options?.bar?.utilButtons?.[key] ?? fallback)
    }
    property bool compactRequested: false
    property bool pinnedExpanded: false
    // Abyss Screen Edge enables the inline mic loudness + peak-hold meter bar.
    property bool abyssMicMeterEnabled: false
    property bool micMeterPinned: false
    property int micMeterHoverDelayMs: 450
    property bool _micButtonHovered: false
    property bool _micHoverSession: false
    // Abyss owns the connected Utilities popup; other families keep the shared
    // Quick Actions implementation without gaining a new popup route.
    property bool showUtilitiesLauncher: false
    readonly property bool _editBlocked: Boolean(GlobalStates.abyssEditing || GlobalStates.desktopEditMode || GlobalStates.widgetEditMode)
    enabled: !root._editBlocked
    on_EditBlockedChanged: {
        if (root._editBlocked) {
            micMeterExpandTimer.stop()
            micMeterCollapseTimer.stop()
            root.micMeterPinned = false
            root._micHoverSession = false
            root._micButtonHovered = false
            root.utilitiesHoverChanged(false)
        }
    }
    signal utilitiesRequested()
    signal utilitiesHoverChanged(bool hovered)
    readonly property color neutralIconColor: Appearance.colors.colOnLayer2
    readonly property color dangerIconColor: Appearance.colors.colError
    readonly property bool micAutoShowOnly: !root._utilBool("showMicToggle", false)
    readonly property bool micInUse: Privacy.micActive || (Audio?.micBeingAccessed ?? false)
    readonly property bool micSlotActive: root.utilityActive("mic")
    readonly property bool micMeterCanExpand: !root._editBlocked
        && root.abyssMicMeterEnabled
        && !root.vertical
        && root.micSlotActive
        && controlsLayout.width >= 54 * Appearance.sizes.barModuleScale
    readonly property bool micMeterExpanded: root.micMeterCanExpand
        && (root._micHoverSession || root.micMeterPinned)
    readonly property real micMeterProgress: micMeterLoader.item?.progress ?? 0
    readonly property real nonMicIconOpacity: Math.max(0, 1 - root.micMeterProgress * 1.8)
    readonly property real nonMicIconScale: 1 - 0.14 * root.micMeterProgress
    readonly property bool _micPointerInside: root._micButtonHovered
        || stageHover.hovered
        || (micMeterLoader.item?.hovered ?? false)
    readonly property bool hasUrgentState: RecorderStatus.isRecording
        || Privacy.micActive
        || (Audio?.micBeingAccessed ?? false)
        || (Persistent.states.screenCast.active ?? false)
    readonly property bool inlineExpanded: !root.compactRequested
        || inlineHover.hovered || root.pinnedExpanded
    readonly property real expandedMainAxisLength: root.vertical
        ? controlsLayout.implicitHeight : controlsLayout.implicitWidth
    readonly property real compactMainAxisLength: root.vertical
        ? compactTrigger.implicitHeight : compactTrigger.implicitWidth
    readonly property var defaultUtilityOrder: [
        "screenSnip","screenRecord","colorPicker","keyboard",
        "keyboardLayout","mic","screenCast","darkMode","performance","utilities"
    ]
    readonly property var utilityOrder: {
        const configured = Array.isArray(root.moduleSettings?.order)
            ? root.moduleSettings.order
            : (Config.options?.bar?.utilButtons?.order ?? [])
        const result = []
        for (const id of configured) {
            if (root.defaultUtilityOrder.includes(id) && !result.includes(id))
                result.push(id)
        }
        for (const id of root.defaultUtilityOrder)
            if (!result.includes(id)) result.push(id)
        return result
    }
    function utilityActive(id): bool {
        switch (id) {
        case "screenSnip": return root._utilBool("showScreenSnip", true)
        case "screenRecord": return root._utilBool("showScreenRecord", true)
        case "colorPicker": return root._utilBool("showColorPicker", false)
        case "keyboard": return root._utilBool("showKeyboardToggle", true)
        case "keyboardLayout": return root._utilBool("showKeyboardLayoutSwitch", false)
            && CompositorService.isNiri && NiriService.hasMultipleKeyboardLayouts
        case "mic": return root._utilBool("showMicToggle", false)
            || Privacy.micActive || (Audio?.micBeingAccessed ?? false)
        case "screenCast": return root._utilBool("showScreenCast", false)
            && CompositorService.isNiri
        case "darkMode": return root._utilBool("showDarkModeToggle", true)
        case "performance": return root._utilBool("showPerformanceProfileToggle", false)
        case "utilities": return root.showUtilitiesLauncher
        default: return false
        }
    }
    readonly property int visibleUtilityCount:
        root.utilityOrder.filter(id => root.utilityActive(id)).length
    function utilityIndex(id): int {
        return Math.max(0,root.utilityOrder.filter(
            candidate => root.utilityActive(candidate)).indexOf(id))
    }

    // Compact Utilities stays inside the Bar. Revealer animates the main axis
    // in-place instead of opening a popup/native surface.
    implicitWidth: inlineLayout.implicitWidth
    implicitHeight: inlineLayout.implicitHeight

    onCompactRequestedChanged: {
        if (!compactRequested)
            pinnedExpanded = false
    }

    function _syncMicHover(): void {
        if (!root.micMeterCanExpand) {
            micMeterExpandTimer.stop()
            micMeterCollapseTimer.stop()
            root._micHoverSession = false
            return
        }
        if (root._micPointerInside) {
            micMeterCollapseTimer.stop()
        } else if (root._micHoverSession) {
            micMeterCollapseTimer.restart()
        }
    }

    on_MicButtonHoveredChanged: {
        if (root._micButtonHovered && root.micMeterCanExpand) {
            micMeterCollapseTimer.stop()
            if (!root._micHoverSession && !root.micMeterPinned)
                micMeterExpandTimer.restart()
        } else {
            micMeterExpandTimer.stop()
            root._syncMicHover()
        }
    }

    on_MicPointerInsideChanged: root._syncMicHover()

    onMicInUseChanged: {
        if (!root.micInUse && root.micAutoShowOnly) {
            micMeterExpandTimer.stop()
            micMeterCollapseTimer.stop()
            root.micMeterPinned = false
            root._micHoverSession = false
            root._micButtonHovered = false
        }
    }

    onMicSlotActiveChanged: {
        if (!root.micSlotActive) {
            micMeterExpandTimer.stop()
            micMeterCollapseTimer.stop()
            root.micMeterPinned = false
            root._micHoverSession = false
            root._micButtonHovered = false
        }
    }

    onMicMeterCanExpandChanged: {
        if (!root.micMeterCanExpand) {
            micMeterExpandTimer.stop()
            micMeterCollapseTimer.stop()
            root.micMeterPinned = false
            root._micHoverSession = false
        }
    }

    onMicMeterExpandedChanged: {
        if (root.micMeterExpanded)
            root.utilitiesHoverChanged(false)
    }

    Timer {
        id: micMeterExpandTimer
        interval: root.micMeterHoverDelayMs
        repeat: false
        onTriggered: {
            if (root._micButtonHovered && root.micMeterCanExpand && !root._editBlocked) {
                root._micHoverSession = true
                micMeterCollapseTimer.stop()
            }
        }
    }

    Timer {
        id: micMeterCollapseTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (!root._micPointerInside)
                root._micHoverSession = false
        }
    }

    HoverHandler {
        id: inlineHover
        enabled: !root._editBlocked
    }

    GridLayout {
        id: inlineLayout
        anchors.centerIn: parent
        columns: root.vertical ? 1 : 2
        columnSpacing: root.vertical ? 0 : 4 * Appearance.sizes.barModuleScale
        rowSpacing: root.vertical ? 4 * Appearance.sizes.barModuleScale : 0

        CircleUtilButton {
            id: compactTrigger
            rotation: -root.contentRotation
            visible: root.compactRequested && root.expandedMainAxisLength > 0
            Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter
            Accessible.name: root.pinnedExpanded
                ? Translation.tr("Collapse utility buttons")
                : Translation.tr("Expand utility buttons")
            onClicked: root.pinnedExpanded = !root.pinnedExpanded

            Item {
                anchors.fill: parent

                MaterialSymbol {
                    anchors.centerIn: parent
                    horizontalAlignment: Qt.AlignHCenter
                    fill: root.inlineExpanded ? 1 : 0
                    text: "settings"
                    iconSize: Math.round(Appearance.font.pixelSize.large * Appearance.sizes.barModuleScale)
                    color: root.hasUrgentState
                        ? root.dangerIconColor : root.neutralIconColor
                }

                Rectangle {
                    visible: root.hasUrgentState
                    width: 6 * Appearance.sizes.barModuleScale
                    height: 6 * Appearance.sizes.barModuleScale
                    radius: 3 * Appearance.sizes.barModuleScale
                    color: root.dangerIconColor
                    anchors {
                        top: parent.top
                        right: parent.right
                    }
                }
            }
        }

        Revealer {
            id: controlsRevealer
            vertical: root.vertical
            reveal: root.inlineExpanded
            Layout.alignment: Qt.AlignHCenter | Qt.AlignVCenter

            Item {
                id: controlsStage
                implicitWidth: controlsLayout.implicitWidth
                implicitHeight: controlsLayout.implicitHeight
                width: controlsLayout.implicitWidth
                height: controlsLayout.implicitHeight

                HoverHandler {
                    id: stageHover
                    enabled: root.micMeterCanExpand && !root._editBlocked
                    onHoveredChanged: root._syncMicHover()
                }

                GridLayout {
                    id: controlsLayout
                    anchors.centerIn: parent

                    columns: root.vertical ? 1 : Math.max(1, root.visibleUtilityCount)
                    columnSpacing: root.vertical ? 0 : 4 * Appearance.sizes.barModuleScale
                    rowSpacing: root.vertical ? 4 * Appearance.sizes.barModuleScale : 0

        Loader {
            active: root.utilityActive("screenSnip")
            visible: active
            opacity: root.nonMicIconOpacity
            scale: root.nonMicIconScale
            enabled: !root.micMeterExpanded && root.micMeterProgress < 0.05
            Layout.row: root.vertical ? root.utilityIndex("screenSnip") : 0
            Layout.column: root.vertical ? 0 : root.utilityIndex("screenSnip")
            sourceComponent: CircleUtilButton {
                rotation: -root.contentRotation
                Layout.alignment: Qt.AlignVCenter
                Accessible.name: Translation.tr("Take screenshot")
                onClicked: Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "region", "screenshot"])
                MaterialSymbol {
                    horizontalAlignment: Qt.AlignHCenter
                    fill: 1
                    text: "screenshot_region"
                    iconSize: Math.round(Appearance.font.pixelSize.large * Appearance.sizes.barModuleScale)
                    color: root.neutralIconColor
                }
            }
        }

        Loader {
            active: root.utilityActive("screenRecord")
            visible: active
            opacity: root.nonMicIconOpacity
            scale: root.nonMicIconScale
            enabled: !root.micMeterExpanded && root.micMeterProgress < 0.05
            Layout.row: root.vertical ? root.utilityIndex("screenRecord") : 0
            Layout.column: root.vertical ? 0 : root.utilityIndex("screenRecord")
            sourceComponent: CircleUtilButton {
                id: screenRecordButton
                rotation: -root.contentRotation
                Layout.alignment: Qt.AlignVCenter

                readonly property bool isRecording: RecorderStatus.isRecording

                Accessible.name: screenRecordButton.isRecording
                    ? Translation.tr("Stop screen recording")
                    : Translation.tr("Start screen recording")

                onClicked: {
                    const args = ["/usr/bin/bash", Directories.recordScriptPath]
                    if (screenRecordButton.isRecording)
                        args.push("--stop")
                    else
                        args.push("--fullscreen", "--sound")
                    Quickshell.execDetached(args)
                    RecorderStatus.scheduleQuickCheck()
                }

                Item {
                    anchors.fill: parent

                    MaterialSymbol {
                        anchors.centerIn: parent
                        horizontalAlignment: Qt.AlignHCenter
                        fill: 1
                        text: "videocam"
                        iconSize: Math.round(Appearance.font.pixelSize.large * Appearance.sizes.barModuleScale)
                        color: screenRecordButton.isRecording
                            ? root.dangerIconColor
                            : root.neutralIconColor
                    }

                    // Pulsating indicator dot when recording
                    Rectangle {
                        scale: screenRecordButton.isRecording ? 1 : 0
                        visible: scale > 0
                        width: 6 * Appearance.sizes.barModuleScale
                        height: 6 * Appearance.sizes.barModuleScale
                        radius: 3 * Appearance.sizes.barModuleScale
                        color: root.dangerIconColor
                        anchors {
                            top: parent.top
                            right: parent.right
                        }

                        Behavior on scale {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation {
                                duration: Appearance.animation.elementMoveFast.duration
                                easing.type: Appearance.animation.elementMoveFast.type
                                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                            }
                        }

                        SequentialAnimation on opacity {
                            running: screenRecordButton.isRecording && root.visible
                                && (root.QsWindow.window?.visible ?? true)
                                && Appearance.animationsEnabled
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.4; duration: Appearance.animation.elementMove.duration * 2 }
                            NumberAnimation { to: 1.0; duration: Appearance.animation.elementMove.duration * 2 }
                        }
                    }
                }
            }
        }

        Loader {
            active: root.utilityActive("colorPicker")
            visible: active
            opacity: root.nonMicIconOpacity
            scale: root.nonMicIconScale
            enabled: !root.micMeterExpanded && root.micMeterProgress < 0.05
            Layout.row: root.vertical ? root.utilityIndex("colorPicker") : 0
            Layout.column: root.vertical ? 0 : root.utilityIndex("colorPicker")
            sourceComponent: CircleUtilButton {
                rotation: -root.contentRotation
                Layout.alignment: Qt.AlignVCenter
                Accessible.name: Translation.tr("Pick color")
                onClicked: ColorPickerService.start()
                MaterialSymbol {
                    horizontalAlignment: Qt.AlignHCenter
                    fill: 1
                    text: "colorize"
                    iconSize: Math.round(Appearance.font.pixelSize.large * Appearance.sizes.barModuleScale)
                    color: root.neutralIconColor
                }
            }
        }

        Loader {
            active: root.utilityActive("keyboard")
            visible: active
            opacity: root.nonMicIconOpacity
            scale: root.nonMicIconScale
            enabled: !root.micMeterExpanded && root.micMeterProgress < 0.05
            Layout.row: root.vertical ? root.utilityIndex("keyboard") : 0
            Layout.column: root.vertical ? 0 : root.utilityIndex("keyboard")
            sourceComponent: CircleUtilButton {
                rotation: -root.contentRotation
                Layout.alignment: Qt.AlignVCenter
                Accessible.name: Translation.tr("Toggle on-screen keyboard")
                onClicked: GlobalStates.oskOpen = !GlobalStates.oskOpen
                MaterialSymbol {
                    horizontalAlignment: Qt.AlignHCenter
                    fill: 0
                    text: "keyboard"
                    iconSize: Math.round(Appearance.font.pixelSize.large * Appearance.sizes.barModuleScale)
                    color: root.neutralIconColor
                }
            }
        }

        // Keyboard layout switch (Niri only)
        Loader {
            active: root.utilityActive("keyboardLayout")
            visible: active
            opacity: root.nonMicIconOpacity
            scale: root.nonMicIconScale
            enabled: !root.micMeterExpanded && root.micMeterProgress < 0.05
            Layout.row: root.vertical ? root.utilityIndex("keyboardLayout") : 0
            Layout.column: root.vertical ? 0 : root.utilityIndex("keyboardLayout")
            sourceComponent: CircleUtilButton {
                rotation: -root.contentRotation
                Layout.alignment: Qt.AlignVCenter
                Accessible.name: Translation.tr("Switch keyboard layout")
                onClicked: NiriService.switchLayout()
                Item {
                    anchors.fill: parent
                    MaterialSymbol {
                        anchors.centerIn: parent
                        horizontalAlignment: Qt.AlignHCenter
                        fill: 0
                        text: "language"
                        iconSize: Math.round(Appearance.font.pixelSize.large * Appearance.sizes.barModuleScale)
                        color: root.neutralIconColor
                    }
                }
            }
        }

        Loader {
            id: micLoader
            readonly property bool micInUse: Privacy.micActive || (Audio?.micBeingAccessed ?? false)
            active: root.utilityActive("mic")
            visible: active
            opacity: root.micMeterProgress > 0.001 ? 0 : 1
            enabled: root.micMeterProgress < 0.05
            Layout.row: root.vertical ? root.utilityIndex("mic") : 0
            Layout.column: root.vertical ? 0 : root.utilityIndex("mic")
            sourceComponent: CircleUtilButton {
                id: micButton
                rotation: -root.contentRotation
                Layout.alignment: Qt.AlignVCenter

                readonly property bool isMuted: Audio.micMuted
                readonly property bool isInUse: (Privacy.micActive || (Audio?.micBeingAccessed ?? false))

                Accessible.name: micButton.isMuted
                    ? Translation.tr("Unmute microphone")
                    : Translation.tr("Mute microphone")
                onClicked: {
                    micMeterExpandTimer.stop()
                    Audio.toggleMicMute()
                }
                Component.onDestruction: root._micButtonHovered = false
                onButtonHoveredChanged: root._micButtonHovered = buttonHovered

                Item {
                    anchors.fill: parent

                    MaterialSymbol {
                        anchors.centerIn: parent
                        horizontalAlignment: Qt.AlignHCenter
                        fill: micButton.isInUse ? 1 : 0
                        animateFill: true
                        text: micButton.isMuted ? "mic_off" : "mic"
                        iconSize: Math.round(Appearance.font.pixelSize.large * Appearance.sizes.barModuleScale)
                        color: micButton.isInUse && !micButton.isMuted
                            ? root.dangerIconColor
                            : root.neutralIconColor
                    }

                    Rectangle {
                        scale: micButton.isInUse && !micButton.isMuted ? 1 : 0
                        visible: scale > 0
                        width: 6 * Appearance.sizes.barModuleScale
                        height: 6 * Appearance.sizes.barModuleScale
                        radius: 3 * Appearance.sizes.barModuleScale
                        color: root.dangerIconColor
                        anchors { top: parent.top; right: parent.right }

                        Behavior on scale {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation {
                                duration: Appearance.animation.elementMoveFast.duration
                                easing.type: Appearance.animation.elementMoveFast.type
                                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                            }
                        }

                        SequentialAnimation on opacity {
                            running: micButton.isInUse && !micButton.isMuted && root.visible
                                && (root.QsWindow.window?.visible ?? true)
                                && Appearance.animationsEnabled
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.4; duration: Appearance.animation.elementMove.duration * 2 }
                            NumberAnimation { to: 1.0; duration: Appearance.animation.elementMove.duration * 2 }
                        }
                    }
                }
            }
        }

        // Screen casting toggle (PR #29 by levpr1c)
        // Toggles Niri dynamic casting to configured output
        Loader {
            active: root.utilityActive("screenCast")
            visible: active
            opacity: root.nonMicIconOpacity
            scale: root.nonMicIconScale
            enabled: !root.micMeterExpanded && root.micMeterProgress < 0.05
            Layout.row: root.vertical ? root.utilityIndex("screenCast") : 0
            Layout.column: root.vertical ? 0 : root.utilityIndex("screenCast")
            sourceComponent: CircleUtilButton {
                id: screenCastButton
                rotation: -root.contentRotation
                Layout.alignment: Qt.AlignVCenter

                readonly property bool isCasting: Persistent.states.screenCast.active

                Accessible.name: screenCastButton.isCasting
                    ? Translation.tr("Stop screen casting")
                    : Translation.tr("Start screen casting")
                onClicked: {
                    const configured = Config.options?.bar?.utilButtons?.screenCastOutput ?? "auto"
                    const output = DisplayMode.resolveScreenCastOutput(configured)

                    if (isCasting) {
                        Quickshell.execDetached(["niri", "msg", "action", "clear-dynamic-cast-target"])
                        Persistent.states.screenCast.active = false
                    } else if (output.length > 0) {
                        Quickshell.execDetached(["niri", "msg", "action", "set-dynamic-cast-monitor", output])
                        Persistent.states.screenCast.active = true
                    }
                }

                Item {
                    anchors.fill: parent

                    MaterialSymbol {
                        anchors.centerIn: parent
                        horizontalAlignment: Qt.AlignHCenter
                        fill: screenCastButton.isCasting ? 1 : 0
                        animateFill: true
                        text: "cast"
                        iconSize: Math.round(Appearance.font.pixelSize.large * Appearance.sizes.barModuleScale)
                        color: screenCastButton.isCasting
                            ? root.dangerIconColor
                            : root.neutralIconColor
                    }

                    Rectangle {
                        scale: screenCastButton.isCasting ? 1 : 0
                        visible: scale > 0
                        width: 6 * Appearance.sizes.barModuleScale
                        height: 6 * Appearance.sizes.barModuleScale
                        radius: 3 * Appearance.sizes.barModuleScale
                        color: root.dangerIconColor
                        anchors {
                            top: parent.top
                            right: parent.right
                        }

                        Behavior on scale {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation {
                                duration: Appearance.animation.elementMoveFast.duration
                                easing.type: Appearance.animation.elementMoveFast.type
                                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                            }
                        }

                        SequentialAnimation on opacity {
                            running: screenCastButton.isCasting && root.visible
                                && (root.QsWindow.window?.visible ?? true)
                                && Appearance.animationsEnabled
                            loops: Animation.Infinite
                            NumberAnimation { to: 0.4; duration: Appearance.animation.elementMove.duration * 2 }
                            NumberAnimation { to: 1.0; duration: Appearance.animation.elementMove.duration * 2 }
                        }
                    }
                }
            }
        }

        Loader {
            active: root.utilityActive("darkMode")
            visible: active
            opacity: root.nonMicIconOpacity
            scale: root.nonMicIconScale
            enabled: !root.micMeterExpanded && root.micMeterProgress < 0.05
            Layout.row: root.vertical ? root.utilityIndex("darkMode") : 0
            Layout.column: root.vertical ? 0 : root.utilityIndex("darkMode")
            sourceComponent: CircleUtilButton {
                rotation: -root.contentRotation
                Layout.alignment: Qt.AlignVCenter
                Accessible.name: Appearance.m3colors.darkmode
                    ? Translation.tr("Switch to light mode")
                    : Translation.tr("Switch to dark mode")
                onClicked: event => {
                    MaterialThemeLoader.setDarkMode(!Appearance.m3colors.darkmode)
                }
                MaterialSymbol {
                    horizontalAlignment: Qt.AlignHCenter
                    fill: 0
                    text: Appearance.m3colors.darkmode ? "light_mode" : "dark_mode"
                    iconSize: Math.round(Appearance.font.pixelSize.large * Appearance.sizes.barModuleScale)
                    color: root.neutralIconColor
                }
            }
        }

        Loader {
            active: root.utilityActive("performance")
            visible: active
            opacity: root.nonMicIconOpacity
            scale: root.nonMicIconScale
            enabled: !root.micMeterExpanded && root.micMeterProgress < 0.05
            Layout.row: root.vertical ? root.utilityIndex("performance") : 0
            Layout.column: root.vertical ? 0 : root.utilityIndex("performance")
            sourceComponent: CircleUtilButton {
                rotation: -root.contentRotation
                Layout.alignment: Qt.AlignVCenter
                Accessible.name: Translation.tr("Change power profile")
                onClicked: event => {
                    PowerProfileBridge.cycleProfile()
                }
                MaterialSymbol {
                    horizontalAlignment: Qt.AlignHCenter
                    fill: 0
                    text: switch(PowerProfileBridge.profile) {
                        case PowerProfileBridge.powerSaver: return "energy_savings_leaf"
                        case PowerProfileBridge.balanced: return "settings_slow_motion"
                        case PowerProfileBridge.performance: return "local_fire_department"
                    }
                    iconSize: Math.round(Appearance.font.pixelSize.large * Appearance.sizes.barModuleScale)
                    color: root.neutralIconColor
                }
            }
        }

        Loader {
            active: root.utilityActive("utilities")
            visible: active
            opacity: root.nonMicIconOpacity
            scale: root.nonMicIconScale
            enabled: !root.micMeterExpanded && root.micMeterProgress < 0.05
            Layout.row: root.vertical ? root.utilityIndex("utilities") : 0
            Layout.column: root.vertical ? 0 : root.utilityIndex("utilities")
            sourceComponent: CircleUtilButton {
                id: utilitiesButton
                rotation: -root.contentRotation
                Layout.alignment: Qt.AlignVCenter
                Accessible.name: Translation.tr("Open utilities")
                onClicked: if (!root._editBlocked) root.utilitiesRequested()
                Component.onDestruction: root.utilitiesHoverChanged(false)
                // RippleButton already exposes buttonHovered from its internal
                // MouseArea. Reuse that signal instead of inserting a
                // PointerHandler into CircleUtilButton's Item-only default property.
                onButtonHoveredChanged: root.utilitiesHoverChanged(!root._editBlocked && buttonHovered)
                MaterialSymbol {
                    horizontalAlignment: Qt.AlignHCenter
                    fill: 0
                    text: "tune"
                    iconSize: Math.round(Appearance.font.pixelSize.large * Appearance.sizes.barModuleScale)
                    color: root.neutralIconColor
                }
            }
        }
                }

                Loader {
                    id: micMeterLoader
                    objectName: "abyssMicMeterLoader"
                    z: 10
                    anchors.fill: parent
                    active: root.abyssMicMeterEnabled && !root.vertical && root.micSlotActive
                    visible: active
                    sourceComponent: AbyssMicMeterBar {
                        expanded: root.micMeterExpanded
                        pinned: root.micMeterPinned
                        isMuted: Audio.micMuted
                        isInUse: root.micInUse
                        contentRotation: root.contentRotation
                        anchorX: controlsLayout.x + micLoader.x
                        anchorWidth: micLoader.width > 0 ? micLoader.width : 26 * Appearance.sizes.barModuleScale
                        fullWidth: controlsStage.width
                        onMicClicked: Audio.toggleMicMute()
                        onPinToggled: {
                            root.micMeterPinned = !root.micMeterPinned
                            root._syncMicHover()
                        }
                    }
                }
            }
        }
    }
}
