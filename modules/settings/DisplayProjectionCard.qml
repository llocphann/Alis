pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

ColumnLayout {
    id: root
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    spacing: 10

    signal refreshOutputsRequested()

    property int selectedTvSinkIndex: 0
    readonly property bool hasExternal: DisplayMode.externalOutputs.length > 0
    readonly property bool hasMultipleExternals: DisplayMode.connectedOutputs.length > 2
    readonly property bool narrowLayout: width > 0 && width < 460
    readonly property var chosenTvSink: {
        const sinks = ProjectAudio.tvAudioSinks ?? []
        if (!sinks.length) return null
        const idx = Math.max(0, Math.min(selectedTvSinkIndex, sinks.length - 1))
        return sinks[idx]
    }

    readonly property string currentModeLabel: {
        switch (DisplayMode.currentMode) {
        case "primary-only": return Translation.tr("PC screen only")
        case "mirror": return Translation.tr("Duplicate")
        case "extend": return Translation.tr("Extend")
        case "second-only": return Translation.tr("Second screen only")
        default: return Translation.tr("Custom")
        }
    }

    readonly property var autoModeOptions: [
        { displayName: Translation.tr("Keep compositor layout"), value: "keep" },
        { displayName: Translation.tr("Extend displays"), value: "extend" },
        { displayName: Translation.tr("Duplicate (Mirror)"), value: "mirror" },
        { displayName: Translation.tr("Second screen only"), value: "second-only" },
        { displayName: Translation.tr("PC screen only"), value: "primary-only" }
    ]

    readonly property var mirrorScalingOptions: [
        { displayName: Translation.tr("Fit (preserve aspect)"), value: "fit" },
        { displayName: Translation.tr("Cover (fill screen)"), value: "cover" },
        { displayName: Translation.tr("Exact (pixel-aligned)"), value: "exact" }
    ]

    readonly property var screenCastOutputOptions: {
        const opts = [{ displayName: Translation.tr("Auto (external / primary)"), value: "auto" }]
        const outs = DisplayMode.connectedOutputs ?? []
        for (let i = 0; i < outs.length; ++i) {
            const name = String(outs[i] ?? "")
            if (name.length > 0)
                opts.push({ displayName: DisplayMode.outputLabel(name), value: name })
        }
        const saved = String(Config.options?.bar?.utilButtons?.screenCastOutput ?? "HDMI-A-1")
        if (saved.length > 0 && saved !== "auto" && !opts.some(o => o.value === saved))
            opts.push({ displayName: saved + " (" + Translation.tr("Disconnected") + ")", value: saved })
        return opts
    }

    function optionIndex(options, value): int {
        const target = String(value ?? "")
        for (let i = 0; i < options.length; ++i) {
            if (String(options[i]?.value ?? "") === target)
                return i
        }
        return 0
    }

    function activateMode(mode): void {
        if (mode === "primary-only") {
            DisplayMode.apply("primary-only")
        } else if (mode === "mirror") {
            if (DisplayMode.currentMode === "mirror") DisplayMode.stopMirror(true)
            else DisplayMode.apply("mirror")
        } else if (mode === "extend") {
            DisplayMode.apply("extend")
        } else if (mode === "second-only") {
            DisplayMode.apply("second-only")
        }
    }

    function syncCombos(): void {
        if (typeof autoModeCombo !== "undefined")
            autoModeCombo.currentIndex = optionIndex(autoModeOptions, Config.options?.display?.hdmi?.autoMode ?? "keep")
        if (typeof mirrorScalingCombo !== "undefined")
            mirrorScalingCombo.currentIndex = optionIndex(mirrorScalingOptions, Config.options?.display?.hdmi?.mirrorScaling ?? "fit")
        if (typeof screenCastOutputCombo !== "undefined")
            screenCastOutputCombo.currentIndex = optionIndex(screenCastOutputOptions, Config.options?.bar?.utilButtons?.screenCastOutput ?? "HDMI-A-1")
    }

    Component.onCompleted: Qt.callLater(syncCombos)

    Connections {
        target: Config
        function onRevisionChanged(): void { Qt.callLater(root.syncCombos) }
    }

    Connections {
        target: DisplayMode
        function onConnectedOutputsChanged(): void { Qt.callLater(root.syncCombos) }
    }

    // ── Live Connection Summary Row ──
    RowLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 8

        Rectangle {
            Layout.preferredWidth: 28
            Layout.preferredHeight: 28
            radius: 14
            color: root.hasExternal ? Appearance.colors.colPrimaryContainer : Appearance.colors.colLayer2

            MaterialSymbol {
                anchors.centerIn: parent
                text: root.hasExternal ? "settings_input_hdmi" : "laptop"
                iconSize: 16
                color: root.hasExternal ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colSubtext
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 1

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: root.hasExternal
                    ? Translation.tr("External display connected (%1)").arg(DisplayMode.externalOutputs.join(", "))
                    : Translation.tr("No external HDMI or DisplayPort display detected")
                font.pixelSize: Appearance.font.pixelSize.small
                font.weight: Font.Medium
                color: Appearance.colors.colOnLayer1
                elide: Text.ElideRight
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: Translation.tr("Active mode: %1 · %2 connected")
                    .arg(root.currentModeLabel)
                    .arg(DisplayMode.connectedOutputs.length)
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colSubtext
                elide: Text.ElideRight
            }
        }

        RippleButton {
            implicitWidth: Math.max(82, refreshOutputsRow.implicitWidth + 18)
            implicitHeight: 30
            buttonRadius: Appearance.rounding.small
            colBackground: Appearance.colors.colLayer2
            colBackgroundHover: Appearance.colors.colLayer2Hover
            colRipple: Appearance.colors.colLayer2Active
            onClicked: {
                NiriService.fetchOutputs()
                DisplayMode.probeMirrorHelper()
                root.refreshOutputsRequested()
            }

            contentItem: Item {
                Row {
                    id: refreshOutputsRow
                    anchors.centerIn: parent
                    spacing: 5
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "refresh"
                        iconSize: 15
                        color: Appearance.colors.colOnLayer2
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Translation.tr("Refresh")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnLayer2
                    }
                }
            }
        }
    }

    // ── Projection Mode Tiles (4 Modes) ──
    GridLayout {
        objectName: "hdmiProjectionModeGrid"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        columns: root.narrowLayout ? 1 : 2
        columnSpacing: 8
        rowSpacing: 8

        Repeater {
            model: [
                { key: "primary-only", title: Translation.tr("PC screen only"), glyph: "monitor" },
                { key: "mirror", title: Translation.tr("Duplicate"), glyph: "filter_none" },
                { key: "extend", title: Translation.tr("Extend"), glyph: "view_week" },
                { key: "second-only", title: Translation.tr("Second screen only"), glyph: "tv" }
            ]

            delegate: RippleButton {
                id: modeBtn
                required property var modelData
                readonly property bool selected: DisplayMode.currentMode === modelData.key
                readonly property bool canApply: CompositorService.isNiri
                    && !DisplayMode.applying
                    && (modelData.key === "primary-only"
                        || (modelData.key === "extend" && DisplayMode.connectedOutputs.length > 1)
                        || (modelData.key === "mirror"
                            && DisplayMode.connectedOutputs.length > 1
                            && DisplayMode.mirrorAvailable
                            && DisplayMode.mirrorSource.length > 0
                            && DisplayMode.mirrorTarget.length > 0)
                        || (modelData.key === "second-only" && DisplayMode.selectedSecondary.length > 0))

                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: 44
                buttonRadius: Appearance.rounding.small
                enabled: canApply
                opacity: canApply ? 1.0 : 0.48
                toggled: selected
                colBackground: Appearance.colors.colLayer2
                colBackgroundHover: Appearance.colors.colLayer2Hover
                colRipple: Appearance.colors.colLayer2Active
                colBackgroundToggled: Appearance.colors.colPrimaryContainer
                colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                onClicked: root.activateMode(modelData.key)

                contentItem: Item {
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 8

                        MaterialSymbol {
                            text: modeBtn.modelData.glyph
                            iconSize: 17
                            color: modeBtn.selected
                                ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                : Appearance.colors.colPrimary
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: modeBtn.modelData.title
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: modeBtn.selected ? Font.DemiBold : Font.Medium
                            color: modeBtn.selected
                                ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                : Appearance.colors.colOnLayer2
                            elide: Text.ElideRight
                        }

                        MaterialSymbol {
                            visible: modeBtn.selected
                            text: "check_circle"
                            fill: 1
                            iconSize: 16
                            color: ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                        }
                    }
                }
            }
        }
    }

    // ── Multi-External Target Selectors (3+ monitors) ──
    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: root.hasMultipleExternals
        spacing: 6

        ContentSubsection {
            title: Translation.tr("Second screen target")
            StyledComboBox {
                Layout.fillWidth: true
                enableSettingsSearch: false
                readonly property var outputIds: DisplayMode.connectedOutputs.filter(o => o !== DisplayMode.primaryOutput)
                model: outputIds.map(o => DisplayMode.outputLabel(o))
                currentIndex: Math.max(0, outputIds.indexOf(DisplayMode.selectedSecondary))
                enabled: outputIds.length > 0 && !DisplayMode.applying
                onActivated: {
                    const selected = outputIds[currentIndex]
                    if (selected) DisplayMode.selectedSecondary = selected
                }
            }
        }

        ConfigRow {
            uniform: true
            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Mirror source")
                StyledComboBox {
                    Layout.fillWidth: true
                    enableSettingsSearch: false
                    model: DisplayMode.connectedOutputs.map(o => DisplayMode.outputLabel(o))
                    currentIndex: Math.max(0, DisplayMode.connectedOutputs.indexOf(DisplayMode.mirrorSource))
                    enabled: DisplayMode.connectedOutputs.length > 1 && !DisplayMode.applying
                    onActivated: DisplayMode.setMirrorSource(DisplayMode.connectedOutputs[currentIndex])
                }
            }

            ContentSubsection {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                title: Translation.tr("Mirror target")
                StyledComboBox {
                    Layout.fillWidth: true
                    enableSettingsSearch: false
                    readonly property var outputIds: DisplayMode.connectedOutputs.filter(o => o !== DisplayMode.mirrorSource)
                    model: outputIds.map(o => DisplayMode.outputLabel(o))
                    currentIndex: Math.max(0, outputIds.indexOf(DisplayMode.mirrorTarget))
                    enabled: outputIds.length > 0 && !DisplayMode.applying
                    onActivated: DisplayMode.setMirrorTarget(outputIds[currentIndex])
                }
            }
        }
    }

    SettingsNote {
        visible: DisplayMode.mirrorProbeComplete && !DisplayMode.mirrorAvailable
        warning: true
        icon: "info"
        text: Translation.tr("Duplicate mode requires wl-mirror. Install wl-mirror to mirror displays over HDMI or DisplayPort.")
    }

    SettingsNote {
        visible: DisplayMode.lastError.length > 0
        warning: true
        icon: "error"
        text: DisplayMode.lastError
    }

    SettingsNote {
        visible: DisplayMode.lastError.length === 0 && DisplayMode.statusMessage.length > 0
        icon: "check_circle"
        text: DisplayMode.statusMessage
    }

    // ── Quick HDMI / TV Audio Routing Row ──
    Rectangle {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: ProjectAudio.tvAudioSinks.length > 0 || ProjectAudio.audioRoutedToTv
        implicitHeight: hdmiAudioCol.implicitHeight + 16
        radius: Appearance.rounding.small
        color: Appearance.colors.colLayer2

        ColumnLayout {
            id: hdmiAudioCol
            anchors.fill: parent
            anchors.margins: 8
            spacing: 8

            RowLayout {
                id: hdmiAudioRow
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 8

                MaterialSymbol {
                    text: ProjectAudio.audioRoutedToTv ? "volume_up" : "settings_input_hdmi"
                    iconSize: 18
                    color: Appearance.colors.colPrimary
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 1

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: ProjectAudio.audioRoutedToTv
                            ? Translation.tr("Audio routed to HDMI / TV")
                            : Translation.tr("HDMI / DisplayPort audio detected")
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnLayer2
                        elide: Text.ElideRight
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        visible: text.length > 0
                        text: ProjectAudio.lastError.length > 0
                            ? ProjectAudio.lastError
                            : (ProjectAudio.statusMessage.length > 0
                                ? ProjectAudio.statusMessage
                                : (root.chosenTvSink
                                    ? Audio.friendlyDeviceName(root.chosenTvSink) : ""))
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: ProjectAudio.lastError.length > 0 ? Appearance.colors.colError : Appearance.colors.colSubtext
                        elide: Text.ElideRight
                    }
                }

                RippleButton {
                    visible: !ProjectAudio.audioRoutedToTv && root.chosenTvSink !== null
                    enabled: !ProjectAudio.busy
                    implicitWidth: Math.max(92, useHdmiAudioRow.implicitWidth + 18)
                    implicitHeight: 30
                    buttonRadius: Appearance.rounding.small
                    colBackground: Appearance.colors.colPrimary
                    colBackgroundHover: Appearance.colors.colPrimaryHover
                    colRipple: Appearance.colors.colPrimaryActive
                    onClicked: {
                        if (root.chosenTvSink)
                            ProjectAudio.selectTvSink(root.chosenTvSink)
                    }

                    contentItem: Item {
                        Row {
                            id: useHdmiAudioRow
                            anchors.centerIn: parent
                            spacing: 5
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "volume_up"
                                iconSize: 14
                                color: Appearance.colors.colOnPrimary
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Translation.tr("Use TV audio")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Medium
                                color: Appearance.colors.colOnPrimary
                            }
                        }
                    }
                }

                RippleButton {
                    visible: ProjectAudio.audioRoutedToTv
                    enabled: !ProjectAudio.busy
                    implicitWidth: Math.max(92, restoreAudioRow.implicitWidth + 18)
                    implicitHeight: 30
                    buttonRadius: Appearance.rounding.small
                    colBackground: Appearance.colors.colSecondaryContainer
                    colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                    colRipple: Appearance.colors.colSecondaryContainerActive
                    onClicked: ProjectAudio.restorePreviousAudio()

                    contentItem: Item {
                        Row {
                            id: restoreAudioRow
                            anchors.centerIn: parent
                            spacing: 5
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "undo"
                                iconSize: 14
                                color: Appearance.colors.colOnSecondaryContainer
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Translation.tr("Restore audio")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Medium
                                color: Appearance.colors.colOnSecondaryContainer
                            }
                        }
                    }
                }
            }

            StyledComboBox {
                visible: ProjectAudio.tvAudioSinks.length > 1
                Layout.fillWidth: true
                enableSettingsSearch: false
                enabled: !ProjectAudio.busy
                model: ProjectAudio.tvAudioSinks.map(s => Audio.friendlyDeviceName(s))
                currentIndex: Math.max(0, Math.min(root.selectedTvSinkIndex, ProjectAudio.tvAudioSinks.length - 1))
                onActivated: {
                    root.selectedTvSinkIndex = currentIndex
                    if (ProjectAudio.audioRoutedToTv && root.chosenTvSink)
                        ProjectAudio.selectTvSink(root.chosenTvSink)
                }
            }
        }
    }

    SettingsDivider {}

    // ── HDMI & Hotplug Automation Preferences ──
    ConfigRow {
        uniform: true

        ContentSubsection {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            title: Translation.tr("On HDMI / external connect")
            tooltip: Translation.tr("Automatic projection mode applied when plugging in an external monitor or TV.")

            StyledComboBox {
                id: autoModeCombo
                Layout.fillWidth: true
                model: root.autoModeOptions
                textRole: "displayName"
                onActivated: {
                    const val = model[currentIndex]?.value ?? "keep"
                    Config.setNestedValue("display.hdmi.autoMode", val)
                }
            }
        }

        ContentSubsection {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            title: Translation.tr("Mirror scaling")
            tooltip: Translation.tr("How Duplicate mode fits aspect ratios such as 16:10 laptop to 16:9 HDMI TV.")

            StyledComboBox {
                id: mirrorScalingCombo
                Layout.fillWidth: true
                model: root.mirrorScalingOptions
                textRole: "displayName"
                onActivated: {
                    const val = model[currentIndex]?.value ?? "fit"
                    Config.setNestedValue("display.hdmi.mirrorScaling", val)
                    DisplayMode.restartActiveMirror()
                }
            }
        }
    }

    ConfigRow {
        uniform: true

        SettingsSwitch {
            Layout.fillWidth: true
            buttonIcon: "volume_up"
            text: Translation.tr("Auto-switch HDMI audio")
            autoToggle: false
            checked: Config.options?.display?.hdmi?.autoSwitchAudio ?? true
            onToggledByUser: nextChecked => Config.setNestedValue("display.hdmi.autoSwitchAudio", nextChecked)
            StyledToolTip {
                text: Translation.tr("Automatically switch audio output to HDMI or DisplayPort speakers and restore when unplugged.")
            }
        }

        SettingsSwitch {
            Layout.fillWidth: true
            buttonIcon: "shield"
            text: Translation.tr("Auto-recover laptop display")
            autoToggle: false
            checked: Config.options?.display?.hdmi?.autoRecoverInternal ?? true
            onToggledByUser: nextChecked => Config.setNestedValue("display.hdmi.autoRecoverInternal", nextChecked)
            StyledToolTip {
                text: Translation.tr("Automatically power on the built-in display if unplugging HDMI leaves no active screens.")
            }
        }
    }

    ConfigRow {
        uniform: true

        SettingsSwitch {
            Layout.fillWidth: true
            buttonIcon: "mouse"
            text: Translation.tr("Show cursor in Duplicate")
            autoToggle: false
            checked: Config.options?.display?.hdmi?.mirrorShowCursor ?? true
            onToggledByUser: nextChecked => {
                Config.setNestedValue("display.hdmi.mirrorShowCursor", nextChecked)
                DisplayMode.restartActiveMirror()
            }
        }

        ContentSubsection {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            title: Translation.tr("Quick Screen Cast monitor")
            tooltip: Translation.tr("Target output used by the bar Screen Cast utility toggle.")

            StyledComboBox {
                id: screenCastOutputCombo
                Layout.fillWidth: true
                model: root.screenCastOutputOptions
                textRole: "displayName"
                onActivated: {
                    const val = model[currentIndex]?.value ?? "auto"
                    Config.setNestedValue("bar.utilButtons.screenCastOutput", val)
                }
            }
        }
    }
}
