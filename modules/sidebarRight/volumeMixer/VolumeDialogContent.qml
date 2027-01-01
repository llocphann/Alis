pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell

ColumnLayout {
    id: root
    required property bool isSink
    required property bool dialogShown

    readonly property color _defaultBase: Appearance.colors.colLayer0Base
    readonly property real _defaultDir: _defaultBase.hslLightness > 0.86 ? -1.0 : 1.0
    property color colTier1: ColorUtils.tonalStep(_defaultBase, _defaultDir * 0.022, 1.04)
    property color colTier2: ColorUtils.tonalStep(_defaultBase, _defaultDir * 0.044, 1.07)
    property color colTier2Hover: ColorUtils.tonalStep(_defaultBase, _defaultDir * 0.066, 1.08)

    property bool devicePickerExpanded: false

    readonly property list<var> appPwNodes: isSink ? MprisController.mixerAppNodes : Audio.inputAppNodes
    readonly property list<var> devices: isSink ? Audio.selectableOutputDevices : Audio.selectableInputDevices
    readonly property bool hasApps: appPwNodes.length > 0
    readonly property var currentDevice: isSink ? (Audio.sink ?? Audio.defaultSink) : Audio.source
    readonly property bool masterMuted: isSink
        ? Boolean(Audio.sink?.audio?.muted ?? false)
        : Boolean(Audio.micMuted)
    readonly property real masterVolume: isSink
        ? Number(Audio.value ?? 0)
        : Number(Audio.micVolume ?? 0)
    readonly property bool masterAvailable: root.devices.length > 0
        || Boolean(root.isSink ? Audio.sink?.audio : Audio.source?.audio)
    readonly property string deviceLabel: root.isSink
        ? Translation.tr("Output device") : Translation.tr("Input device")
    readonly property string currentDeviceName: root.currentDevice
        ? Audio.friendlyDeviceName(root.currentDevice)
        : root.devices.length > 0
            ? (root.isSink ? Translation.tr("Select output…") : Translation.tr("Select input…"))
            : (root.isSink ? Translation.tr("No output devices") : Translation.tr("No input devices"))

    readonly property real _deviceListHeight: root.devicePickerExpanded && root.devices.length > 0
        ? Math.min(168, root.devices.length * 40 + Math.max(0, root.devices.length - 1) * 4)
        : 0
    readonly property real _targetDeviceCardHeight: deviceButton.implicitHeight
        + masterRow.implicitHeight + 8
        + (root._deviceListHeight > 0 ? root._deviceListHeight + 8 : 0) + 20
    readonly property real _appsEmptyHeight: Math.max(128,
        Math.ceil(appsHeaderRow.implicitHeight + appsEmptyCol.implicitHeight + 36))
    readonly property real _appsDesiredHeight: root.hasApps
        ? Math.min(260, root.appPwNodes.length * 72 + Math.max(0, root.appPwNodes.length - 1) * 6 + 44)
        : _appsEmptyHeight
    readonly property real preferredContentHeight: _targetDeviceCardHeight + spacing + _appsDesiredHeight

    spacing: 10

    onDialogShownChanged: {
        if (!dialogShown)
            devicePickerExpanded = false
    }

    // ── Card 1: Active Device, Master Volume & Inline Device Picker ──
    Rectangle {
        id: deviceCard
        Layout.fillWidth: true
        implicitHeight: deviceCardCol.implicitHeight + 20
        radius: 14
        color: root.colTier1

        ColumnLayout {
            id: deviceCardCol
            anchors {
                fill: parent
                margins: 10
            }
            spacing: 8

            // Clickable active device selector row
            RippleButton {
                id: deviceButton
                objectName: "volumeDeviceSelectorButton"
                Layout.fillWidth: true
                implicitHeight: 46
                pointingHandCursor: root.devices.length > 0
                pressScaleEnabled: root.devices.length > 0
                buttonRadius: 11
                colBackground: root.devices.length > 0 && root.devicePickerExpanded ? root.colTier2Hover : root.colTier2
                colBackgroundHover: root.devices.length > 0 ? root.colTier2Hover : root.colTier2
                colRipple: root.devices.length > 0 ? Appearance.colors.colLayer2Active : "transparent"
                Accessible.name: root.deviceLabel
                Accessible.description: root.currentDeviceName
                onClicked: {
                    if (root.devices.length > 0)
                        root.devicePickerExpanded = !root.devicePickerExpanded
                }

                contentItem: RowLayout {
                    anchors {
                        fill: parent
                        leftMargin: 10
                        rightMargin: 10
                    }
                    spacing: 9
                    opacity: root.devices.length > 0 ? 1.0 : 0.72

                    Rectangle {
                        Layout.preferredWidth: 28
                        Layout.preferredHeight: 28
                        radius: 14
                        color: root.masterMuted
                            ? (Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer)
                            : Appearance.colors.colPrimaryContainer

                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: root.isSink ? "speaker" : "mic"
                            iconSize: 16
                            color: root.masterMuted
                                ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                                : Appearance.colors.colOnPrimaryContainer
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 1

                        StyledText {
                            Layout.fillWidth: true
                            text: root.deviceLabel
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colSubtext
                            elide: Text.ElideRight
                        }

                        StyledText {
                            Layout.fillWidth: true
                            text: root.currentDeviceName
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.Medium
                            color: Appearance.colors.colOnLayer0
                            elide: Text.ElideRight
                        }
                    }

                    Rectangle {
                        implicitWidth: Math.max(40, masterPctText.implicitWidth + 12)
                        implicitHeight: 20
                        radius: 10
                        color: root.masterMuted
                            ? (Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer)
                            : Appearance.colors.colSecondaryContainer

                        StyledText {
                            id: masterPctText
                            anchors.centerIn: parent
                            text: root.masterMuted
                                ? Translation.tr("Muted")
                                : `${Math.round(masterSlider.value * 100)}%`
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.Medium
                            font.family: Appearance.font.family.numbers
                            font.features: ({ "tnum": 1 })
                            color: root.masterMuted
                                ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                                : Appearance.colors.colOnSecondaryContainer
                        }
                    }

                    MaterialSymbol {
                        visible: root.devices.length > 0
                        text: "expand_more"
                        iconSize: 18
                        color: Appearance.colors.colSubtext
                        rotation: root.devicePickerExpanded ? 180 : 0
                        Behavior on rotation {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation {
                                duration: Appearance.animation.elementMoveFast.duration
                                easing.type: Easing.OutCubic
                            }
                        }
                    }
                }
            }

            // Inline expandable device list (never clips outside dialog bounds)
            Item {
                id: deviceListClip
                Layout.fillWidth: true
                implicitHeight: root._deviceListHeight
                visible: implicitHeight > 0.5
                clip: true

                Behavior on implicitHeight {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Easing.OutCubic
                    }
                }

                ListView {
                    id: deviceList
                    anchors.fill: parent
                    clip: true
                    spacing: 4
                    boundsBehavior: Flickable.StopAtBounds
                    model: root.devices

                    delegate: RippleButton {
                        required property var modelData
                        required property int index
                        width: deviceList.width
                        implicitHeight: 40

                        readonly property bool isSelected: Boolean(modelData && root.currentDevice
                            && modelData.id === root.currentDevice.id)
                        buttonRadius: 10
                        colBackground: isSelected ? Appearance.colors.colPrimaryContainer : root.colTier2
                        colBackgroundHover: isSelected ? Appearance.colors.colPrimaryContainerHover : root.colTier2Hover
                        colRipple: isSelected ? Appearance.colors.colPrimaryContainerActive : Appearance.colors.colLayer2Active

                        contentItem: RowLayout {
                            anchors {
                                fill: parent
                                leftMargin: 10
                                rightMargin: 10
                            }
                            spacing: 8

                            MaterialSymbol {
                                text: isSelected ? "check_circle" : (root.isSink ? "speaker" : "mic")
                                fill: isSelected ? 1 : 0
                                iconSize: 16
                                color: isSelected
                                    ? Appearance.colors.colOnPrimaryContainer
                                    : Appearance.colors.colSubtext
                            }

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: Audio.friendlyDeviceName(modelData)
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: isSelected ? Font.DemiBold : Font.Normal
                                elide: Text.ElideRight
                                color: isSelected
                                    ? Appearance.colors.colOnPrimaryContainer
                                    : Appearance.colors.colOnLayer0
                            }
                        }

                        onClicked: {
                            if (root.isSink) {
                                ProjectAudio.releaseOwnership()
                                Audio.setDefaultSink(modelData)
                            } else Audio.setDefaultSource(modelData)
                            root.devicePickerExpanded = false
                        }
                    }
                }
            }

            // Master mute + master volume slider
            RowLayout {
                id: masterRow
                Layout.fillWidth: true
                spacing: 8

                RippleButton {
                    implicitWidth: 30
                    implicitHeight: 30
                    buttonRadius: 15
                    enabled: root.masterAvailable
                    toggled: root.masterMuted
                    colBackground: root.colTier2
                    colBackgroundHover: root.colTier2Hover
                    colRipple: Appearance.colors.colLayer2Active
                    colBackgroundToggled: Appearance.colors.colErrorContainer ?? Appearance.colors.colSecondaryContainer
                    colBackgroundToggledHover: Appearance.colors.colErrorContainerHover ?? Appearance.colors.colSecondaryContainerHover
                    Accessible.name: root.isSink
                        ? (root.masterMuted ? Translation.tr("Unmute output") : Translation.tr("Mute output"))
                        : (root.masterMuted ? Translation.tr("Unmute input") : Translation.tr("Mute input"))
                    onClicked: {
                        if (root.isSink) Audio.toggleMute()
                        else Audio.toggleMicMute()
                    }

                    contentItem: Item {
                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: root.isSink
                                ? (root.masterMuted ? "volume_off" : "volume_up")
                                : (root.masterMuted ? "mic_off" : "mic")
                            iconSize: 16
                            color: root.masterMuted
                                ? (Appearance.colors.colOnErrorContainer ?? Appearance.colors.colOnSecondaryContainer)
                                : Appearance.colors.colOnLayer0
                        }
                    }
                }

                StyledSlider {
                    id: masterSlider
                    Layout.fillWidth: true
                    enableSettingsSearch: false
                    configuration: StyledSlider.Configuration.S
                    enabled: root.masterAvailable
                    from: 0
                    to: Math.min(root.isSink ? 1.5 : 2.0, Audio.hardMaxValue)
                    opacity: root.masterMuted ? 0.55 : 1.0
                    tooltipContent: `${Math.round(value * 100)}%`
                    Accessible.name: root.isSink ? Translation.tr("Master output volume") : Translation.tr("Master input volume")

                    Binding {
                        target: masterSlider
                        property: "value"
                        value: root.masterVolume
                        when: !masterSlider.pressed && !masterSlider._userInteracting
                    }
                    onMoved: {
                        if (root.isSink) Audio.setSinkVolume(value)
                        else Audio.setSourceVolume(value)
                    }
                }
            }
        }
    }

    // ── Card 2: Application Streams ──
    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: 14
        color: root.colTier1

        ColumnLayout {
            anchors {
                fill: parent
                margins: 10
            }
            spacing: 8

            RowLayout {
                id: appsHeaderRow
                Layout.fillWidth: true
                spacing: 8

                Rectangle {
                    Layout.preferredWidth: 24
                    Layout.preferredHeight: 24
                    radius: 12
                    color: root.hasApps
                        ? Appearance.colors.colSecondaryContainer
                        : root.colTier2

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: root.isSink ? "equalizer" : "graphic_eq"
                        iconSize: 14
                        color: root.hasApps
                            ? Appearance.colors.colOnSecondaryContainer
                            : Appearance.colors.colSubtext
                    }
                }

                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.isSink ? Translation.tr("Applications") : Translation.tr("Recording apps")
                    font.pixelSize: Appearance.font.pixelSize.small
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colOnLayer0
                    elide: Text.ElideRight
                }

                Rectangle {
                    implicitWidth: Math.max(22, appCountLabel.implicitWidth + 10)
                    implicitHeight: 20
                    radius: 10
                    color: root.hasApps
                        ? Appearance.colors.colSecondaryContainer
                        : root.colTier2

                    StyledText {
                        id: appCountLabel
                        anchors.centerIn: parent
                        text: String(root.appPwNodes.length)
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: Font.Medium
                        font.family: Appearance.font.family.numbers
                        font.features: ({ "tnum": 1 })
                        color: root.hasApps
                            ? Appearance.colors.colOnSecondaryContainer
                            : Appearance.colors.colSubtext
                    }
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                StyledListView {
                    id: appsList
                    anchors.fill: parent
                    clip: true
                    spacing: 6
                    boundsBehavior: Flickable.StopAtBounds
                    animateAppearance: false
                    visible: root.hasApps

                    model: ScriptModel {
                        values: root.appPwNodes
                    }
                    delegate: VolumeMixerEntry {
                        required property var modelData
                        width: appsList.width
                        node: modelData
                        surfaceColor: root.colTier2
                        surfaceHoverColor: root.colTier2Hover
                    }
                }

                ColumnLayout {
                    id: appsEmptyCol
                    anchors.centerIn: parent
                    width: Math.max(0, parent.width - 24)
                    spacing: 4
                    visible: !root.hasApps

                    Rectangle {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: 34
                        Layout.preferredHeight: 34
                        radius: 17
                        color: root.colTier2

                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: root.isSink ? "music_off" : "mic_none"
                            iconSize: 18
                            color: Appearance.colors.colSubtext
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: Translation.tr("No active applications")
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnLayer0
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: root.isSink
                            ? Translation.tr("Apps playing audio will appear here")
                            : Translation.tr("Apps using the microphone will appear here")
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        color: Appearance.colors.colSubtext
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }
}
