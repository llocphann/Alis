import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

ContentPage {
    id: root
    settingsPageIndex: 1
    settingsPageName: Translation.tr("System")
    property bool showIntegrationSettings: false
    property string activeSection: "audio"

    readonly property bool _outputMuted: Boolean(Audio.sink?.audio?.muted)
    readonly property int _outputPercent: Math.round((Audio.osdSinkVolume ?? Audio.value ?? 0) * 100)
    readonly property int _inputPercent: Math.round((Audio.micVolume ?? 0) * 100)

    SettingsTaskNavigator {
        showTabBar: false
        showIntro: false
        icon: "browse"
        title: Translation.tr("System")
        description: Translation.tr("Audio, battery, time, window behavior and lock screen security.")
        summary: Translation.tr("Audio, Power & Time · Lock Screen & Security")
        currentValue: (root.activeSection === "input" || root.activeSection === "locale" || root.activeSection === "safety") ? root.activeSection : "audio"
        onSelected: value => root.activeSection = value
        options: [
            { displayName: Translation.tr("System & Security"), icon: "browse", value: "audio" }
        ]
    }

    // ==================== 01: SOUND DEVICES & APP MIXER ====================
    SettingsCardSection {
        id: soundDevicesSection
        objectName: "systemSoundDevicesSection"
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        settingsTaskSection: "audio"
        visible: true
        expanded: true
        icon: "speaker"
        title: Translation.tr("Sound Devices & App Mixer")

        SettingsGroup {
            GridLayout {
                Layout.fillWidth: true
                columns: width >= 620 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 12
                rowSpacing: 10

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: outputChannelCol.implicitHeight + 20
                    radius: 10
                    color: SettingsMaterialPreset.controlSurface
                    border.width: 1
                    border.color: SettingsMaterialPreset.controlBorderColor

                    ColumnLayout {
                        id: outputChannelCol
                        anchors {
                            left: parent.left
                            right: parent.right
                            top: parent.top
                            margins: 10
                        }
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            RippleButton {
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: 34
                                implicitHeight: 34
                                buttonRadius: 10
                                toggled: root._outputMuted
                                colBackground: SettingsMaterialPreset.cardColor
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                colBackgroundToggled: SettingsMaterialPreset.pillSelectedColor
                                colBackgroundToggledHover: SettingsMaterialPreset.pillSelectedHoverColor
                                onClicked: Audio.toggleMute()

                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: root._outputMuted ? "volume_off" : "volume_up"
                                    iconSize: Appearance.font.pixelSize.normal
                                    color: root._outputMuted
                                        ? SettingsMaterialPreset.pillSelectedTextColor
                                        : SettingsMaterialPreset.textColor
                                }
                            }

                            SettingsSliderRow {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                compactStacked: true
                                icon: ""
                                text: Translation.tr("Output volume")
                                from: 0
                                to: (Config.options?.audio?.protection?.enable ?? true)
                                    ? (Config.options?.audio?.protection?.maxAllowed ?? 100)
                                    : 150
                                stepSize: 1
                                value: root._outputPercent
                                displayValue: root._outputMuted ? Translation.tr("Muted") : (root._outputPercent + "%")
                                onMoved: nextVal => Audio.setSinkVolume(nextVal / 100.0)
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            visible: Audio.outputDevices.length > 0

                            Repeater {
                                model: Audio.outputDevices

                                delegate: RippleButton {
                                    id: sysSinkRow
                                    required property var modelData
                                    readonly property bool isDefault: (Audio.defaultSink?.id ?? -1) === (modelData?.id ?? -2)
                                        || (Audio.sink?.id ?? -1) === (modelData?.id ?? -2)

                                    Layout.fillWidth: true
                                    implicitHeight: 36
                                    buttonRadius: 8
                                    colBackground: isDefault
                                        ? SettingsMaterialPreset.accentTint
                                        : SettingsMaterialPreset.cardColor
                                    colBackgroundHover: isDefault
                                        ? SettingsMaterialPreset.accentTintHover
                                        : SettingsMaterialPreset.controlSurfaceHover
                                    onClicked: Audio.setDefaultSink(modelData)

                                    contentItem: RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 8

                                        MaterialSymbol {
                                            Layout.alignment: Qt.AlignVCenter
                                            text: sysSinkRow.isDefault ? "radio_button_checked" : "speaker"
                                            iconSize: Appearance.font.pixelSize.normal
                                            color: sysSinkRow.isDefault ? Appearance.colors.colPrimary : SettingsMaterialPreset.secondaryTextColor
                                        }

                                        StyledText {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            Layout.alignment: Qt.AlignVCenter
                                            text: Audio.friendlyDeviceName(sysSinkRow.modelData)
                                            font.pixelSize: Appearance.font.pixelSize.small
                                            font.weight: sysSinkRow.isDefault ? Font.DemiBold : Font.Normal
                                            color: sysSinkRow.isDefault ? Appearance.colors.colPrimary : SettingsMaterialPreset.textColor
                                            elide: Text.ElideRight
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignTop
                    implicitHeight: inputChannelCol.implicitHeight + 20
                    radius: 10
                    color: SettingsMaterialPreset.controlSurface
                    border.width: 1
                    border.color: SettingsMaterialPreset.controlBorderColor

                    ColumnLayout {
                        id: inputChannelCol
                        anchors {
                            left: parent.left
                            right: parent.right
                            top: parent.top
                            margins: 10
                        }
                        spacing: 8

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 10

                            RippleButton {
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: 34
                                implicitHeight: 34
                                buttonRadius: 10
                                toggled: Audio.micMuted
                                colBackground: SettingsMaterialPreset.cardColor
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                colBackgroundToggled: SettingsMaterialPreset.pillSelectedColor
                                colBackgroundToggledHover: SettingsMaterialPreset.pillSelectedHoverColor
                                onClicked: Audio.toggleMicMute()

                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: Audio.micMuted ? "mic_off" : "mic"
                                    iconSize: Appearance.font.pixelSize.normal
                                    color: Audio.micMuted
                                        ? SettingsMaterialPreset.pillSelectedTextColor
                                        : SettingsMaterialPreset.textColor
                                }
                            }

                            SettingsSliderRow {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                compactStacked: true
                                icon: ""
                                text: Translation.tr("Input volume")
                                from: 0
                                to: 150
                                stepSize: 1
                                value: root._inputPercent
                                displayValue: Audio.micMuted ? Translation.tr("Muted") : (root._inputPercent + "%")
                                onMoved: nextVal => Audio.setSourceVolume(nextVal / 100.0)
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            visible: Audio.inputDevices.length > 0

                            Repeater {
                                model: Audio.inputDevices

                                delegate: RippleButton {
                                    id: sysSourceRow
                                    required property var modelData
                                    readonly property bool isDefault: (Audio.source?.id ?? -1) === (modelData?.id ?? -2)

                                    Layout.fillWidth: true
                                    implicitHeight: 36
                                    buttonRadius: 8
                                    colBackground: isDefault
                                        ? SettingsMaterialPreset.accentTint
                                        : SettingsMaterialPreset.cardColor
                                    colBackgroundHover: isDefault
                                        ? SettingsMaterialPreset.accentTintHover
                                        : SettingsMaterialPreset.controlSurfaceHover
                                    onClicked: Audio.setDefaultSource(modelData)

                                    contentItem: RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        spacing: 8

                                        MaterialSymbol {
                                            Layout.alignment: Qt.AlignVCenter
                                            text: sysSourceRow.isDefault ? "radio_button_checked" : "mic"
                                            iconSize: Appearance.font.pixelSize.normal
                                            color: sysSourceRow.isDefault ? Appearance.colors.colPrimary : SettingsMaterialPreset.secondaryTextColor
                                        }

                                        StyledText {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            Layout.alignment: Qt.AlignVCenter
                                            text: Audio.friendlyDeviceName(sysSourceRow.modelData)
                                            font.pixelSize: Appearance.font.pixelSize.small
                                            font.weight: sysSourceRow.isDefault ? Font.DemiBold : Font.Normal
                                            color: sysSourceRow.isDefault ? Appearance.colors.colPrimary : SettingsMaterialPreset.textColor
                                            elide: Text.ElideRight
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            SettingsDivider {
                visible: Audio.outputAppNodes.length > 0
            }

            Repeater {
                model: Audio.outputAppNodes

                delegate: RowLayout {
                    id: sysAppStreamRow
                    required property var modelData
                    readonly property bool streamMuted: Boolean(modelData?.audio?.muted)
                    readonly property int streamPercent: Math.round((modelData?.audio?.volume ?? 0) * 100)

                    Layout.fillWidth: true
                    spacing: 10

                    RippleButton {
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 32
                        implicitHeight: 32
                        buttonRadius: 9
                        toggled: sysAppStreamRow.streamMuted
                        colBackground: SettingsMaterialPreset.controlSurface
                        colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                        colBackgroundToggled: SettingsMaterialPreset.pillSelectedColor
                        colBackgroundToggledHover: SettingsMaterialPreset.pillSelectedHoverColor
                        onClicked: {
                            if (sysAppStreamRow.modelData?.audio)
                                sysAppStreamRow.modelData.audio.muted = !sysAppStreamRow.streamMuted
                        }

                        contentItem: MaterialSymbol {
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: sysAppStreamRow.streamMuted ? "volume_off" : "graphic_eq"
                            iconSize: Appearance.font.pixelSize.small
                            color: sysAppStreamRow.streamMuted
                                ? SettingsMaterialPreset.pillSelectedTextColor
                                : Appearance.colors.colPrimary
                        }
                    }

                    SettingsSliderRow {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        icon: ""
                        text: Audio.appNodeDisplayName(sysAppStreamRow.modelData)
                        from: 0
                        to: 150
                        stepSize: 1
                        value: sysAppStreamRow.streamPercent
                        displayValue: sysAppStreamRow.streamMuted ? Translation.tr("Muted") : (sysAppStreamRow.streamPercent + "%")
                        onMoved: nextVal => {
                            if (sysAppStreamRow.modelData?.audio)
                                sysAppStreamRow.modelData.audio.volume = nextVal / 100.0
                        }
                    }
                }
            }
        }
    }

    // ==================== 02: AUDIO & SOUNDS ====================
    SettingsCardSection {
        id: batterySection
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        settingsTaskSection: "audio"
        visible: true
        expanded: true
        icon: "battery_saver"
        title: Translation.tr("Battery & Power")

        SettingsGroup {
            ConfigRow {
                uniform: true

                ConfigSpinBox {
                    objectName: "batteryLowWarningControl"
                    icon: "warning"
                    text: Translation.tr("Low battery (%)")
                    value: Config.options?.battery?.low ?? 20
                    from: 0
                    to: 100
                    stepSize: 5
                    onValueModified: value => {
                        const nextLow = Math.max(0, Math.min(100, value))
                        const currentCritical = Config.options?.battery?.critical ?? 5
                        const currentSuspend = Config.options?.battery?.suspend ?? 3
                        const nextCritical = Math.min(nextLow, currentCritical)
                        const updates = { "battery.low": nextLow }
                        if (currentCritical > nextLow)
                            updates["battery.critical"] = nextCritical
                        if (currentSuspend > nextCritical)
                            updates["battery.suspend"] = nextCritical
                        Config.setNestedValues(updates)
                    }
                }

                ConfigSpinBox {
                    objectName: "batteryCriticalWarningControl"
                    icon: "dangerous"
                    text: Translation.tr("Critical (%)")
                    from: 0
                    to: Math.max(0, Config.options?.battery?.low ?? 20)
                    value: Math.max(0, Math.min(to, Config.options?.battery?.critical ?? 5))
                    stepSize: 5
                    onValueModified: value => {
                        const maxCritical = Math.max(0, Config.options?.battery?.low ?? 20)
                        const nextCritical = Math.max(0, Math.min(maxCritical, value))
                        const currentSuspend = Config.options?.battery?.suspend ?? 3
                        const updates = { "battery.critical": nextCritical }
                        if (currentSuspend > nextCritical)
                            updates["battery.suspend"] = nextCritical
                        Config.setNestedValues(updates)
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    buttonIcon: "battery_charging_full"
                    text: Translation.tr("Notify when full")
                    checked: Config.options?.battery?.notifyFull ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("battery.notifyFull", nextChecked)
                }

                ConfigSpinBox {
                    objectName: "batteryFullWarningControl"
                    enabled: Config.options?.battery?.notifyFull ?? true
                    icon: "charger"
                    text: Translation.tr("Full alert (%)")
                    value: Math.min(100, Math.max(50, Config.options?.battery?.full ?? 100))
                    from: 50
                    to: 100
                    stepSize: 5
                    onValueModified: value => Config.setNestedValue("battery.full", Math.min(100, Math.max(50, value)))
                    StyledToolTip {
                        text: Translation.tr("Notify when battery reaches this level while charging")
                    }
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    objectName: "batteryAutomaticSuspendControl"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    buttonIcon: "pause"
                    text: Translation.tr("Auto-suspend on low battery")
                    checked: Config.options?.battery?.automaticSuspend ?? false
                    autoToggle: false
                    onToggledByUser: checked => Config.setNestedValue("battery.automaticSuspend", checked)
                }
                ConfigSpinBox {
                    objectName: "batterySuspendThresholdControl"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    enabled: Config.options?.battery?.automaticSuspend ?? false
                    text: Translation.tr("at (%)")
                    from: 0
                    to: Math.max(0, Math.min(Config.options?.battery?.low ?? 20, Config.options?.battery?.critical ?? 5))
                    value: Math.max(0, Math.min(to, Config.options?.battery?.suspend ?? 3))
                    stepSize: 5
                    onValueModified: value => {
                        const maxSuspend = Math.max(0, Math.min(Config.options?.battery?.low ?? 20, Config.options?.battery?.critical ?? 5))
                        Config.setNestedValue("battery.suspend", Math.max(0, Math.min(maxSuspend, value)))
                    }
                }
            }

            SettingsSwitch {
                Layout.fillWidth: true
                buttonIcon: "power_input"
                text: Translation.tr("Restore power profile on login")
                checked: Config.options?.powerProfiles?.restoreOnStart ?? true
                autoToggle: false
                onToggledByUser: nextChecked => Config.setNestedValue("powerProfiles.restoreOnStart", nextChecked)
            }

            SettingsDivider {}

            SettingsDrillDownRow {
                iconName: "bolt"
                title: Translation.tr("TLP & Charge Care")
                description: Translation.tr("Configure battery charge thresholds, CPU boost and TLP power profiles")
                statusText: AlisIntergration.tlpEnabled ? Translation.tr("Active") : ""
                onClicked: SettingsPageRegistry.navigateToKey("integrations", "TLP")
            }

            SettingsDivider {}

            SettingsDrillDownRow {
                iconName: "mode_fan"
                title: Translation.tr("ThinkFan Thermal Control")
                description: Translation.tr("Configure fan levels, sensor curves and per-profile cooling")
                statusText: AlisIntergration.thinkfanEnabled ? Translation.tr("Active") : ""
                onClicked: SettingsPageRegistry.navigateToKey("integrations", "Thinkfan")
            }
        }
    }

    SettingsCardSection {
        id: audioSoundsSection
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        settingsTaskSection: "audio"
        visible: true
        expanded: true
        icon: "volume_up"
        title: Translation.tr("Audio & Sounds")

        SettingsGroup {
            SettingsSwitch {
                Layout.fillWidth: true
                buttonIcon: "hearing"
                text: Translation.tr("Earbang protection")
                checked: Config.options?.audio?.protection?.enable ?? true
                autoToggle: false
                onToggledByUser: nextChecked => Config.setNestedValue("audio.protection.enable", nextChecked)
                StyledToolTip {
                    text: Translation.tr("Prevents abrupt volume spikes and enforces a safe maximum limit")
                }
            }

            ConfigRow {
                uniform: true

                ConfigSpinBox {
                    enabled: Config.options?.audio?.protection?.enable ?? true
                    icon: "vertical_align_top"
                    text: Translation.tr("Max volume (%)")
                    value: Config.options?.audio?.protection?.maxAllowed ?? 100
                    from: 20
                    to: 154
                    stepSize: 2
                    onValueModified: value => Config.setNestedValue("audio.protection.maxAllowed", value)
                    StyledToolTip {
                        text: Translation.tr("Maximum allowed volume percentage")
                    }
                }

                ConfigSpinBox {
                    enabled: Config.options?.audio?.protection?.enable ?? true
                    icon: "trending_up"
                    text: Translation.tr("Max step (%)")
                    value: Config.options?.audio?.protection?.maxAllowedIncrease ?? 10
                    from: 2
                    to: 50
                    stepSize: 2
                    onValueModified: value => Config.setNestedValue("audio.protection.maxAllowedIncrease", value)
                    StyledToolTip {
                        text: Translation.tr("Maximum volume jump allowed per step")
                    }
                }
            }

            SettingsPresetRow {
                icon: "notification_sound"
                text: Translation.tr("System sound volume")
                from: 0
                to: 1
                stepSize: 0.05
                value: Config.options?.sounds?.volume ?? 0.5
                displayValue: Math.round(liveValue * 100) + "%"
                presets: [
                    { label: "0%", value: 0.0 },
                    { label: "25%", value: 0.25 },
                    { label: "50%", value: 0.5 },
                    { label: "75%", value: 0.75 },
                    { label: "100%", value: 1.0 }
                ]
                settingsSearchLabel: Translation.tr("Sound volume")
                settingsSearchKeywords: ["sound", "volume", "audio", "event"]
                onMoved: nextVal => Config.setNestedValue("sounds.volume", nextVal)
            }

            ConfigRow {
                uniform: true
                SettingsSwitch {
                    buttonIcon: "notifications"
                    text: Translation.tr("Notifications")
                    checked: Config.options?.sounds?.notifications ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("sounds.notifications", nextChecked)
                }
                SettingsSwitch {
                    buttonIcon: "battery_android_full"
                    text: Translation.tr("Battery alerts")
                    checked: Config.options?.sounds?.battery ?? false
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("sounds.battery", nextChecked)
                }
            }

            ConfigRow {
                uniform: true
                SettingsSwitch {
                    buttonIcon: "hourglass_empty"
                    text: Translation.tr("Countdown timer")
                    checked: Config.options?.sounds?.timer ?? false
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("sounds.timer", nextChecked)
                }
                SettingsSwitch {
                    buttonIcon: "av_timer"
                    text: Translation.tr("Pomodoro timer")
                    checked: Config.options?.sounds?.pomodoro ?? false
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("sounds.pomodoro", nextChecked)
                }
            }
        }
    }

    SettingsCardSection {
        id: sessionActionsSection
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        settingsTaskSection: "audio"
        visible: true
        expanded: true
        icon: "power_settings_new"
        title: Translation.tr("Session & Power Actions")

        SettingsGroup {
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 460 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 16
                rowSpacing: 8

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "help"
                    text: Translation.tr("Confirm window close")
                    checked: Config.options?.closeConfirm?.enabled ?? false
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("closeConfirm.enabled", nextChecked)
                    StyledToolTip {
                        text: Translation.tr("Show a confirmation dialog when pressing Super+Q")
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "refresh"
                    text: Translation.tr("Shell reload notices")
                    checked: Config.options?.reloadToasts?.enable ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("reloadToasts.enable", nextChecked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "waving_hand"
                    text: Translation.tr("Boot greeting")
                    checked: Config.options?.bootGreeting?.enable ?? false
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("bootGreeting.enable", nextChecked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "layers_clear"
                    text: Translation.tr("Auto-clear tray conflicts")
                    checked: Config.options?.conflictKiller?.autoKillTrays ?? false
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("conflictKiller.autoKillTrays", nextChecked)
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "notifications_off"
                    text: Translation.tr("Clear alert conflicts")
                    checked: Config.options?.conflictKiller?.autoKillNotificationDaemons ?? false
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("conflictKiller.autoKillNotificationDaemons", nextChecked)
                }
            }
        }
    }

    SettingsCardSection {
        id: gameModeSection
        objectName: "systemGameModeSection"
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        settingsTaskSection: "audio"
        visible: true
        expanded: true
        icon: "sports_esports"
        title: Translation.tr("Game Mode")

        SettingsGroup {
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 460 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 16
                rowSpacing: 8

                SettingsSwitch {
                    objectName: "gameModeAutoDetectSwitch"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "fullscreen"
                    text: Translation.tr("Auto-detect GameMode")
                    checked: Config.options?.gameMode?.autoDetect ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("gameMode.autoDetect", nextChecked)
                    StyledToolTip {
                        text: Translation.tr("Automatically enable Game Mode when apps go fullscreen")
                    }
                }

                SettingsSwitch {
                    objectName: "gameModeMinimalShellSwitch"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "speed"
                    text: Translation.tr("Minimal shell")
                    checked: Config.options?.gameMode?.minimalMode ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("gameMode.minimalMode", nextChecked)
                    StyledToolTip {
                        text: Translation.tr("Pause shadows, spectrum and extra surfaces while gaming")
                    }
                }

                SettingsSwitch {
                    objectName: "gameModeDisableAnimationsSwitch"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "animation"
                    text: Translation.tr("Disable UI animations")
                    checked: Config.options?.gameMode?.disableAnimations ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("gameMode.disableAnimations", nextChecked)
                    StyledToolTip {
                        text: Translation.tr("Turn off UI animations when Game Mode is active")
                    }
                }

                SettingsSwitch {
                    objectName: "gameModeDisableEffectsSwitch"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "blur_off"
                    text: Translation.tr("Disable visual effects")
                    checked: Config.options?.gameMode?.disableEffects ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("gameMode.disableEffects", nextChecked)
                    StyledToolTip {
                        text: Translation.tr("Turn off blur and shadows when Game Mode is active")
                    }
                }

                SettingsSwitch {
                    objectName: "gameModeSuppressAlertsSwitch"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "notifications_paused"
                    text: Translation.tr("Suppress notifications")
                    checked: Config.options?.gameMode?.suppressNotifications ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("gameMode.suppressNotifications", nextChecked)
                    StyledToolTip {
                        text: Translation.tr("Hide notification popups while Game Mode is active")
                    }
                }

                SettingsSwitch {
                    objectName: "gameModeHideReloadToastsSwitch"
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "subtitles_off"
                    text: Translation.tr("Hide reload notices")
                    checked: Config.options?.gameMode?.disableReloadToasts ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("gameMode.disableReloadToasts", nextChecked)
                    StyledToolTip {
                        text: Translation.tr("Automatically suppress reload toasts when Game Mode is active")
                    }
                }
            }
        }
    }

    SettingsCardSection {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        settingsTaskSection: "safety"
        visible: true
        expanded: true
        icon: "shield_lock"
        title: Translation.tr("Security & Lock Behavior")

        SettingsGroup {
            SettingsSwitch {
                visible: CompositorService.isHyprland
                buttonIcon: "water_drop"
                text: Translation.tr("Use Hyprlock (instead of Quickshell)")
                checked: Config.options?.lock?.useHyprlock ?? false
                autoToggle: false
                onToggledByUser: nextChecked => Config.setNestedValue("lock.useHyprlock", nextChecked)
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    buttonIcon: "account_circle"
                    text: Translation.tr("Lock on startup")
                    checked: Config.options?.lock?.launchOnStartup ?? false
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.launchOnStartup", nextChecked)
                }

                SettingsSwitch {
                    buttonIcon: "settings_power"
                    text: Translation.tr("Password for power")
                    checked: Config.options?.lock?.security?.requirePasswordToPower ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.security.requirePasswordToPower", nextChecked)
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    buttonIcon: "key_vertical"
                    text: Translation.tr("Also unlock keyring")
                    checked: Config.options?.lock?.security?.unlockKeyring ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.security.unlockKeyring", nextChecked)
                }

                SettingsSwitch {
                    buttonIcon: "animation"
                    text: Translation.tr("Lock animations")
                    checked: Config.options?.lock?.enableAnimation ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.enableAnimation", nextChecked)
                }
            }

            ConfigRow {
                uniform: true
                SettingsSwitch {
                    buttonIcon: "notifications"
                    text: Translation.tr("Show notifications")
                    checked: Config.options?.lock?.notifications?.enable ?? false
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.notifications.enable", nextChecked)
                }

                SettingsSwitch {
                    enabled: Config.options?.lock?.notifications?.enable ?? false
                    buttonIcon: "visibility"
                    text: Translation.tr("Notification body")
                    checked: Config.options?.lock?.notifications?.showBody ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.notifications.showBody", nextChecked)
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    buttonIcon: "shapes"
                    text: Translation.tr("Shape password glyphs")
                    checked: Config.options?.lock?.materialShapeChars ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.materialShapeChars", nextChecked)
                }

                ConfigSpinBox {
                    enabled: Config.options?.lock?.notifications?.enable ?? false
                    icon: "format_list_numbered"
                    text: Translation.tr("Max lock alerts")
                    value: Config.options?.lock?.notifications?.maxCount ?? 3
                    from: 1
                    to: 10
                    stepSize: 1
                    onValueModified: value => Config.setNestedValue("lock.notifications.maxCount", value)
                }
            }
        }
    }

    SettingsCardSection {
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        settingsTaskSection: "safety"
        visible: true
        expanded: true
        icon: "lock"
        title: Translation.tr("Lock Screen Appearance")

        SettingsGroup {
            ConfigRow {
                uniform: true
                ContentSubsection {
                    title: Translation.tr("Clock style")

                    ConfigSelectionArray {
                        fillWidthSegments: true
                        currentValue: Config.options?.lock?.clock?.style ?? "default"
                        options: [
                            { displayName: Translation.tr("Default"), value: "default" },
                            { displayName: Translation.tr("Minimal"), value: "minimal" },
                            { displayName: Translation.tr("Analog"), value: "analog" }
                        ]
                        onSelected: newValue => Config.setNestedValue("lock.clock.style", newValue)
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Clock position")

                    ConfigSelectionArray {
                        fillWidthSegments: true
                        currentValue: Config.options?.lock?.clock?.position ?? "center"
                        options: [
                            { displayName: Translation.tr("Center"), value: "center" },
                            { displayName: Translation.tr("Top Left"), value: "topLeft" },
                            { displayName: Translation.tr("Bottom Left"), value: "bottomLeft" }
                        ]
                        onSelected: newValue => Config.setNestedValue("lock.clock.position", newValue)
                    }
                }
            }

            ConfigRow {
                uniform: true
                SettingsSwitch {
                    buttonIcon: "blur_on"
                    text: Translation.tr("Background blur")
                    checked: Config.options?.lock?.blur?.enable ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.blur.enable", nextChecked)
                }

                ConfigSpinBox {
                    enabled: Config.options?.lock?.blur?.enable ?? true
                    icon: "blur_linear"
                    text: Translation.tr("Blur radius")
                    value: Config.options?.lock?.blur?.radius ?? 100
                    from: 0
                    to: 200
                    stepSize: 10
                    onValueModified: value => Config.setNestedValue("lock.blur.radius", value)
                }
            }

            ConfigRow {
                uniform: true
                SettingsSwitch {
                    buttonIcon: "brightness_6"
                    text: Translation.tr("Dim wallpaper")
                    checked: Config.options?.lock?.dim?.enable ?? false
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.dim.enable", nextChecked)
                }

                ConfigSpinBox {
                    enabled: Config.options?.lock?.dim?.enable ?? false
                    text: Translation.tr("Dim (%)")
                    icon: "opacity"
                    value: Math.round((Config.options?.lock?.dim?.opacity ?? 0.3) * 100)
                    from: 10
                    to: 80
                    stepSize: 5
                    onValueModified: value => Config.setNestedValue("lock.dim.opacity", value / 100)
                }
            }

            ConfigRow {
                uniform: true
                SettingsSwitch {
                    buttonIcon: "info"
                    text: Translation.tr("Status icons")
                    checked: Config.options?.lock?.status?.enable ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.status.enable", nextChecked)
                }
                SettingsSwitch {
                    buttonIcon: "thermostat"
                    text: Translation.tr("Weather")
                    checked: Config.options?.lock?.widgets?.weather ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.widgets.weather", nextChecked)
                }
            }

            ConfigRow {
                uniform: true
                SettingsSwitch {
                    buttonIcon: "music_note"
                    text: Translation.tr("Media player")
                    checked: Config.options?.lock?.widgets?.media ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.widgets.media", nextChecked)
                }
                SettingsSwitch {
                    buttonIcon: "power_settings_new"
                    text: Translation.tr("Power buttons")
                    checked: Config.options?.lock?.widgets?.powerButtons ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.widgets.powerButtons", nextChecked)
                }
            }

            ConfigRow {
                uniform: true
                SettingsSwitch {
                    buttonIcon: "lightbulb"
                    text: Translation.tr("Unlock hint")
                    checked: Config.options?.lock?.widgets?.hintText ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.widgets.hintText", nextChecked)
                }
                SettingsSwitch {
                    buttonIcon: "badge"
                    text: Translation.tr("Locked label")
                    checked: Config.options?.lock?.showLockedText ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("lock.showLockedText", nextChecked)
                }
            }
        }
    }

    SettingsCardSection {
        id: timeDateSection
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        settingsTaskSection: "locale"
        visible: true
        expanded: true
        icon: "schedule"
        title: Translation.tr("Time, Date & Format")

        SettingsGroup {
            ConfigRow {
                uniform: true

                SettingsSwitch {
                    buttonIcon: "pace"
                    text: Translation.tr("Show clock seconds")
                    checked: Config.options?.time?.secondPrecision ?? false
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("time.secondPrecision", nextChecked)
                    StyledToolTip {
                        text: Translation.tr("Show seconds on the bar and lock screen clock")
                    }
                }

                ConfigSelectionArray {
                    Layout.alignment: Qt.AlignVCenter
                    fillWidthSegments: true
                    currentValue: Config.options?.time?.format ?? "hh:mm"
                    onSelected: newValue => Config.setNestedValue("time.format", newValue)
                    options: [
                        { displayName: Translation.tr("24h"), value: "hh:mm" },
                        { displayName: Translation.tr("12h am/pm"), value: "h:mm ap" },
                        { displayName: Translation.tr("12h AM/PM"), value: "h:mm AP" }
                    ]
                }
            }

            ConfigRow {
                uniform: true
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    ContentSubsectionLabel {
                        text: Translation.tr("Long date format")
                    }
                    MaterialTextField {
                        Layout.fillWidth: true
                        placeholderText: Translation.tr("e.g. dddd, MMMM dd")
                        text: Config.options?.time?.dateFormat ?? "ddd, dd/MM"
                        onEditingFinished: Config.setNestedValue("time.dateFormat", text)
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    ContentSubsectionLabel {
                        text: Translation.tr("Short date format")
                    }
                    MaterialTextField {
                        Layout.fillWidth: true
                        placeholderText: Translation.tr("e.g. dd/MM")
                        text: Config.options?.time?.shortDateFormat ?? "dd/MM"
                        onEditingFinished: Config.setNestedValue("time.shortDateFormat", text)
                    }
                }
            }

            SettingsDivider {}

            GridLayout {
                Layout.fillWidth: true
                columns: width >= 460 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 16
                rowSpacing: 8

                ConfigSpinBox {
                    id: focusDuration
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "av_timer"
                    text: Translation.tr("Pomodoro focus (m)")
                    value: Math.max(5, Math.round((Config.options?.time?.pomodoro?.focus ?? 1500) / 60))
                    from: 5
                    to: 120
                    stepSize: 5
                    onValueModified: value => Config.setNestedValue("time.pomodoro.focus", value * 60)
                }

                ConfigSpinBox {
                    id: breakDuration
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "free_breakfast"
                    text: Translation.tr("Short break (m)")
                    value: Math.max(1, Math.round((Config.options?.time?.pomodoro?.breakTime ?? 300) / 60))
                    from: 1
                    to: 60
                    stepSize: 1
                    onValueModified: value => Config.setNestedValue("time.pomodoro.breakTime", value * 60)
                }
            }
        }
    }
}
