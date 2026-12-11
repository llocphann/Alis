pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell.Io
import Quickshell
import Quickshell.Wayland

WindowDialog {
    id: root
    property var screen: root.QsWindow.window?.screen
    // Brightness monitor may be unavailable on some outputs; guard access.
    property var brightnessMonitor: screen ? Brightness.getMonitorForScreen(screen) : null

    readonly property color _colBase: root.effectiveEmbedded
        ? Appearance.colors.colLayer0Base
        : Appearance.colors.colSurfaceContainerHigh
    readonly property real _tonalDir: _colBase.hslLightness > 0.86 ? -1.0 : 1.0
    readonly property color _colTier1: ColorUtils.tonalStep(_colBase, _tonalDir * 0.022, 1.04)
    readonly property color _colTier2: ColorUtils.tonalStep(_colBase, _tonalDir * 0.044, 1.07)
    readonly property color _colTier2Hover: ColorUtils.tonalStep(_colBase, _tonalDir * 0.066, 1.08)

    readonly property real _maxDialogHeight: Math.max(360,
        Math.min(580, Math.round((root.screen?.height ?? 1080) * 0.66)))
    readonly property real _modalPad: root.effectiveEmbedded ? 0 : 48
    readonly property real _desiredHeight: (dialogHeader.visible ? dialogHeader.implicitHeight + contentSpacing : 0)
        + protectionContent.implicitHeight + 6 + _modalPad

    contentSpacing: root.embeddedPresentation ? 8 : 10
    backgroundWidth: 380
    backgroundHeight: Math.max(260, Math.min(_maxDialogHeight, Math.ceil(_desiredHeight)))

    component EmbeddedSliderRow: RowLayout {
        id: inlineSlider

        property string label: ""
        property string valueText: ""
        property alias from: embeddedSliderControl.from
        property alias to: embeddedSliderControl.to
        property alias stepSize: embeddedSliderControl.stepSize
        property alias value: embeddedSliderControl.value
        property alias stopIndicatorValues: embeddedSliderControl.stopIndicatorValues
        property alias tooltipContent: embeddedSliderControl.tooltipContent
        signal moved()

        spacing: 8

        StyledText {
            Layout.preferredWidth: 190
            Layout.minimumWidth: 0
            Layout.maximumWidth: Math.min(190, Math.max(72, Math.round(protectionFlickable.width * 0.36)))
            text: inlineSlider.label
            color: Appearance.colors.colSubtext
            font.pixelSize: Appearance.font.pixelSize.smaller
            elide: Text.ElideRight
            verticalAlignment: Text.AlignVCenter
        }

        StyledSlider {
            id: embeddedSliderControl
            Layout.fillWidth: true
            Layout.minimumWidth: 96
            enableSettingsSearch: false
            configuration: StyledSlider.Configuration.S
            Accessible.name: inlineSlider.label
            onMoved: inlineSlider.moved()
        }

        StyledText {
            id: embeddedSliderValue
            Layout.preferredWidth: 68
            text: inlineSlider.valueText
            color: Appearance.colors.colSubtext
            font.pixelSize: Appearance.font.pixelSize.small
            font.family: Appearance.font.family.numbers
            font.features: ({ "tnum": 1 })
            horizontalAlignment: Text.AlignRight
            verticalAlignment: Text.AlignVCenter
        }
    }

    component CompactSliderRow: ColumnLayout {
        id: sliderRow

        property string label: ""
        property string valueText: ""
        property alias from: sliderControl.from
        property alias to: sliderControl.to
        property alias stepSize: sliderControl.stepSize
        property alias value: sliderControl.value
        property alias stopIndicatorValues: sliderControl.stopIndicatorValues
        property alias tooltipContent: sliderControl.tooltipContent
        signal moved()

        spacing: 2

        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: sliderRow.label
                color: Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smaller
                elide: Text.ElideRight
            }

            StyledText {
                text: sliderRow.valueText
                color: Appearance.colors.colOnLayer0
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: Font.Medium
                font.family: Appearance.font.family.numbers
                font.features: ({ "tnum": 1 })
                horizontalAlignment: Text.AlignRight
            }
        }

        StyledSlider {
            id: sliderControl
            Layout.fillWidth: true
            Layout.minimumWidth: 96
            enableSettingsSearch: false
            configuration: StyledSlider.Configuration.S
            Accessible.name: sliderRow.label
            onMoved: sliderRow.moved()
        }
    }

    // ── Compact Header (hidden when embedded in AbyssUtilitiesPopup tab) ──
    RowLayout {
        id: dialogHeader
        objectName: "nightLightDialogHeader"
        visible: !root.embeddedPresentation
        Layout.fillWidth: true
        spacing: 8

        Rectangle {
            Layout.preferredWidth: 28
            Layout.preferredHeight: 28
            radius: 14
            color: Hyprsunset.active
                ? Appearance.colors.colPrimaryContainer
                : root._colTier2

            MaterialSymbol {
                anchors.centerIn: parent
                text: "nightlight"
                iconSize: 16
                fill: Hyprsunset.active ? 1 : 0
                color: Hyprsunset.active
                    ? Appearance.colors.colOnPrimaryContainer
                    : Appearance.colors.colPrimary
            }
        }

        StyledText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: Translation.tr("Eye protection")
            font.pixelSize: Appearance.font.pixelSize.normal
            font.weight: Font.DemiBold
            color: Appearance.colors.colOnLayer0
            elide: Text.ElideRight
        }
    }

    StyledFlickable {
        id: protectionFlickable
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: protectionContent.implicitHeight + 6
        showVerticalScrollBar: contentHeight > height + 2

        ColumnLayout {
            id: protectionContent
            width: protectionFlickable.width
            spacing: root.embeddedPresentation ? 8 : 10

            // ── Section 1: Night Light Card ──
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: nightCardCol.implicitHeight + 20
                radius: 14
                color: root._colTier1

                ColumnLayout {
                    id: nightCardCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.preferredWidth: 24
                            Layout.preferredHeight: 24
                            radius: 12
                            color: Hyprsunset.active
                                ? Appearance.colors.colPrimaryContainer
                                : root._colTier2

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: "nightlight"
                                iconSize: 14
                                fill: Hyprsunset.active ? 1 : 0
                                color: Hyprsunset.active
                                    ? Appearance.colors.colOnPrimaryContainer
                                    : Appearance.colors.colSubtext
                            }
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: Translation.tr("Night Light")
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnLayer0
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            implicitWidth: nightBadgeText.implicitWidth + 12
                            implicitHeight: 20
                            radius: 10
                            color: Hyprsunset.active
                                ? Appearance.colors.colSecondaryContainer
                                : root._colTier2

                            StyledText {
                                id: nightBadgeText
                                anchors.centerIn: parent
                                text: Hyprsunset.active
                                    ? `${Math.round(Config.options?.light?.night?.colorTemperature ?? 4500)} K`
                                    : Translation.tr("Off")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.Medium
                                font.family: Appearance.font.family.numbers
                                font.features: ({ "tnum": 1 })
                                color: Hyprsunset.active
                                    ? Appearance.colors.colOnSecondaryContainer
                                    : Appearance.colors.colSubtext
                            }
                        }
                    }

                    GridLayout {
                        id: nightLightPrimaryToggles
                        Layout.fillWidth: true
                        columns: root.embeddedPresentation ? 2 : 1
                        columnSpacing: root.embeddedPresentation ? 8 : 0
                        rowSpacing: 2

                        ConfigSwitch {
                            Layout.fillWidth: true
                            enableSettingsSearch: false
                            iconSize: Appearance.font.pixelSize.large
                            buttonIcon: "lightbulb"
                            text: root.embeddedPresentation
                                ? Translation.tr("Enable")
                                : Translation.tr("Enable now")
                            autoToggle: false
                            checked: Hyprsunset.active
                            onToggledByUser: checked => Hyprsunset.toggle(checked)
                        }

                        ConfigSwitch {
                            Layout.fillWidth: true
                            enableSettingsSearch: false
                            iconSize: Appearance.font.pixelSize.large
                            buttonIcon: "night_sight_auto"
                            text: Translation.tr("Automatic")
                            autoToggle: false
                            checked: Config.options?.light?.night?.automatic ?? false
                            onToggledByUser: checked => Config.setNestedValue("light.night.automatic", checked)
                        }
                    }

                    // Schedule settings (only visible when automatic is enabled)
                    GridLayout {
                        Layout.fillWidth: true
                        columns: root.embeddedPresentation ? 2 : 1
                        columnSpacing: root.embeddedPresentation ? 8 : 0
                        rowSpacing: 4
                        visible: Config.options?.light?.night?.automatic ?? false
                        opacity: visible ? 1 : 0

                        Behavior on opacity {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation {
                                duration: Appearance.animation.elementMoveFast.duration
                                easing.type: Appearance.animation.elementMoveFast.type
                                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                            }
                        }

                        ConfigTimeInput {
                            Layout.fillWidth: true
                            Layout.leftMargin: 0
                            Layout.rightMargin: 0
                            compact: true
                            icon: "wb_twilight"
                            text: Translation.tr("Turn on at")
                            value: Config.options?.light?.night?.from ?? "19:00"
                            onTimeChanged: (newTime) => {
                                Config.setNestedValue("light.night.from", newTime)
                            }
                        }

                        ConfigTimeInput {
                            Layout.fillWidth: true
                            Layout.leftMargin: 0
                            Layout.rightMargin: 0
                            compact: true
                            icon: "wb_sunny"
                            text: Translation.tr("Turn off at")
                            value: Config.options?.light?.night?.to ?? "06:30"
                            onTimeChanged: (newTime) => {
                                Config.setNestedValue("light.night.to", newTime)
                            }
                        }
                    }

                    CompactSliderRow {
                        visible: !root.embeddedPresentation
                        Layout.fillWidth: true
                        label: Translation.tr("Intensity")
                        from: 6500
                        to: 1200
                        stopIndicatorValues: [5000, to]
                        value: Config.options?.light?.night?.colorTemperature ?? 4500
                        valueText: `${Math.round(value)} K`
                        tooltipContent: valueText
                        onMoved: Config.setNestedValue("light.night.colorTemperature", value)
                    }

                    EmbeddedSliderRow {
                        visible: root.embeddedPresentation
                        Layout.fillWidth: true
                        label: Translation.tr("Intensity")
                        from: 6500
                        to: 1200
                        stopIndicatorValues: [5000, to]
                        value: Config.options?.light?.night?.colorTemperature ?? 4500
                        valueText: `${Math.round(value)} K`
                        tooltipContent: valueText
                        onMoved: Config.setNestedValue("light.night.colorTemperature", value)
                    }
                }
            }

            // ── Section 2: Anti-flashbang Card ──
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: flashCardCol.implicitHeight + 20
                radius: 14
                color: root._colTier1

                ColumnLayout {
                    id: flashCardCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.preferredWidth: 24
                            Layout.preferredHeight: 24
                            radius: 12
                            color: (Config.options?.light?.antiFlashbang?.enable ?? false)
                                ? Appearance.colors.colPrimaryContainer
                                : root._colTier2

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: "flash_off"
                                iconSize: 14
                                color: (Config.options?.light?.antiFlashbang?.enable ?? false)
                                    ? Appearance.colors.colOnPrimaryContainer
                                    : Appearance.colors.colSubtext
                            }
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: Translation.tr("Anti-flashbang")
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnLayer0
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            readonly property bool activeOn: Config.options?.light?.antiFlashbang?.enable ?? false
                            implicitWidth: flashBadgeText.implicitWidth + 12
                            implicitHeight: 20
                            radius: 10
                            color: activeOn
                                ? Appearance.colors.colSecondaryContainer
                                : root._colTier2

                            StyledText {
                                id: flashBadgeText
                                anchors.centerIn: parent
                                text: parent.activeOn ? Translation.tr("On") : Translation.tr("Off")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.Medium
                                color: parent.activeOn
                                    ? Appearance.colors.colOnSecondaryContainer
                                    : Appearance.colors.colSubtext
                            }
                        }
                    }

                    GridLayout {
                        id: antiFlashbangPrimaryToggles
                        Layout.fillWidth: true
                        columns: root.embeddedPresentation ? 2 : 1
                        columnSpacing: root.embeddedPresentation ? 6 : 0
                        rowSpacing: 2

                        ConfigSwitch {
                            Layout.fillWidth: true
                            enableSettingsSearch: false
                            iconSize: Appearance.font.pixelSize.large
                            buttonIcon: "flash_off"
                            text: Translation.tr("Enable")
                            autoToggle: false
                            checked: Config.options?.light?.antiFlashbang?.enable ?? false
                            onToggledByUser: checked => Config.setNestedValue("light.antiFlashbang.enable", checked)
                            StyledToolTip {
                                text: Translation.tr("Dim bright content automatically while preserving your selected brightness")
                            }
                        }

                        ConfigSwitch {
                            Layout.fillWidth: true
                            enableSettingsSearch: false
                            iconSize: Appearance.font.pixelSize.large
                            buttonIcon: "dark_mode"
                            text: Translation.tr("Only Dark Mode")
                            autoToggle: false
                            checked: Config.options?.light?.antiFlashbang?.darkOnly ?? true
                            onToggledByUser: checked => Config.setNestedValue("light.antiFlashbang.darkOnly", checked)
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        visible: Config.options?.light?.antiFlashbang?.enable ?? false
                        spacing: 6

                        Repeater {
                            model: [
                                { label: "Bright content threshold", key: "threshold", fallback: 0.30, from: 0, to: 0.95, unit: "%", scale: 100 },
                                { label: "Dimming strength", key: "strength", fallback: 0.90, from: 0, to: 1, unit: "%", scale: 100 },
                                { label: "Minimum brightness multiplier", key: "minMultiplier", fallback: 0.12, from: 0.05, to: 1, unit: "%", scale: 100 },
                                { label: "Sampling interval", key: "sampleInterval", fallback: 500, from: 250, to: 3000, unit: "ms", scale: 1 },
                                { label: "Response duration", key: "responseMs", fallback: 80, from: 40, to: 500, unit: "ms", scale: 1 },
                                { label: "Capture scale", key: "sampleScale", fallback: 0.10, from: 0.05, to: 0.50, unit: "%", scale: 100 }
                            ]
                            delegate: Item {
                                id: flashSliderWrap
                                required property var modelData
                                Layout.fillWidth: true
                                implicitHeight: root.embeddedPresentation
                                    ? embeddedFlashSlider.implicitHeight
                                    : compactFlashSlider.implicitHeight

                                CompactSliderRow {
                                    id: compactFlashSlider
                                    visible: !root.embeddedPresentation
                                    width: parent.width
                                    label: Translation.tr(parent.modelData.label)
                                    from: parent.modelData.from
                                    to: parent.modelData.to
                                    stepSize: parent.modelData.scale === 100 ? 0.01 : 10
                                    value: Config.options?.light?.antiFlashbang?.[parent.modelData.key]
                                        ?? parent.modelData.fallback
                                    valueText: Math.round(value * parent.modelData.scale) + " " + parent.modelData.unit
                                    tooltipContent: valueText
                                    onMoved: Config.setNestedValue(
                                        "light.antiFlashbang." + parent.modelData.key, value)
                                }

                                EmbeddedSliderRow {
                                    id: embeddedFlashSlider
                                    visible: root.embeddedPresentation
                                    width: parent.width
                                    label: Translation.tr(parent.modelData.label)
                                    from: parent.modelData.from
                                    to: parent.modelData.to
                                    stepSize: parent.modelData.scale === 100 ? 0.01 : 10
                                    value: Config.options?.light?.antiFlashbang?.[parent.modelData.key]
                                        ?? parent.modelData.fallback
                                    valueText: Math.round(value * parent.modelData.scale) + " " + parent.modelData.unit
                                    tooltipContent: valueText
                                    onMoved: Config.setNestedValue(
                                        "light.antiFlashbang." + parent.modelData.key, value)
                                }
                            }
                        }
                    }
                }
            }

            // ── Section 3: Brightness Card ──
            Rectangle {
                Layout.fillWidth: true
                visible: !!root.brightnessMonitor
                implicitHeight: brightnessCardCol.implicitHeight + 20
                radius: 14
                color: root._colTier1

                ColumnLayout {
                    id: brightnessCardCol
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6

                    RowLayout {
                        visible: !root.embeddedPresentation
                        Layout.fillWidth: true
                        spacing: 8

                        Rectangle {
                            Layout.preferredWidth: 24
                            Layout.preferredHeight: 24
                            radius: 12
                            color: Appearance.colors.colSecondaryContainer

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: "brightness_6"
                                iconSize: 14
                                color: Appearance.colors.colOnSecondaryContainer
                            }
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: Translation.tr("Brightness")
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnLayer0
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            implicitWidth: Math.max(42, brightnessBadgeText.implicitWidth + 12)
                            implicitHeight: 20
                            radius: 10
                            color: Appearance.colors.colSecondaryContainer

                            StyledText {
                                id: brightnessBadgeText
                                anchors.centerIn: parent
                                text: `${Math.round((root.brightnessMonitor?.brightness ?? 0) * 100)}%`
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.Medium
                                font.family: Appearance.font.family.numbers
                                font.features: ({ "tnum": 1 })
                                color: Appearance.colors.colOnSecondaryContainer
                            }
                        }
                    }

                    StyledSlider {
                        visible: !root.embeddedPresentation
                        Layout.fillWidth: true
                        enableSettingsSearch: false
                        configuration: StyledSlider.Configuration.S
                        Accessible.name: Translation.tr("Brightness")
                        value: root.brightnessMonitor?.brightness ?? 0
                        tooltipContent: `${Math.round(value * 100)}%`
                        onMoved: root.brightnessMonitor?.setBrightness(value)
                    }

                    EmbeddedSliderRow {
                        visible: root.embeddedPresentation
                        Layout.fillWidth: true
                        label: Translation.tr("Brightness")
                        value: root.brightnessMonitor?.brightness ?? 0
                        valueText: `${Math.round(value * 100)} %`
                        tooltipContent: valueText
                        onMoved: root.brightnessMonitor?.setBrightness(value)
                    }
                }
            }
        }
    }
}
