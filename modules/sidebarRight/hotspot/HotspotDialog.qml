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

WindowDialog {
    id: root
    property bool showPassword: false
    property string _pendingSsid: ""
    property bool _ssidDirty: false
    property string _pendingPassword: ""
    property bool _passwordDirty: false

    function _flushPendingHotspotConfig() {
        hotspotConfigDebounceTimer.stop()
        if (root._ssidDirty) {
            root._ssidDirty = false
            Config.setNestedValue("hotspot.ssid", root._pendingSsid)
        }
        if (root._passwordDirty) {
            root._passwordDirty = false
            Config.setNestedValue("hotspot.password", root._pendingPassword)
        }
    }

    Component.onDestruction: root._flushPendingHotspotConfig()

    Timer {
        id: hotspotConfigDebounceTimer
        interval: 250
        repeat: false
        onTriggered: root._flushPendingHotspotConfig()
    }

    readonly property color _colBase: root.effectiveEmbedded
        ? Appearance.colors.colLayer0Base
        : Appearance.colors.colSurfaceContainerHigh
    readonly property real _tonalDir: _colBase.hslLightness > 0.86 ? -1.0 : 1.0
    readonly property color _colTier1: ColorUtils.tonalStep(_colBase, _tonalDir * 0.022, 1.04)
    readonly property color _colTier2: ColorUtils.tonalStep(_colBase, _tonalDir * 0.044, 1.07)
    readonly property color _colTier2Hover: ColorUtils.tonalStep(_colBase, _tonalDir * 0.066, 1.08)

    readonly property bool is5Ghz: (Config.options?.hotspot?.band ?? "bg") === "a"
    readonly property real _modalPad: root.effectiveEmbedded ? 0 : 48
    readonly property real _desiredHeight: dialogHeader.implicitHeight + contentSpacing
        + hotspotContent.implicitHeight + 6 + _modalPad

    contentSpacing: 10
    backgroundWidth: 360
    backgroundHeight: Math.max(220, Math.min(460, Math.ceil(_desiredHeight)))

    // ── Compact Header ──
    RowLayout {
        id: dialogHeader
        objectName: "hotspotDialogHeader"
        Layout.fillWidth: true
        spacing: 8

        Rectangle {
            Layout.preferredWidth: 28
            Layout.preferredHeight: 28
            radius: 14
            color: Appearance.colors.colPrimaryContainer

            MaterialSymbol {
                anchors.centerIn: parent
                text: "wifi_tethering"
                iconSize: 16
                color: Appearance.colors.colOnPrimaryContainer
            }
        }

        StyledText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: Translation.tr("Hotspot")
            font.pixelSize: Appearance.font.pixelSize.normal
            font.weight: Font.DemiBold
            color: Appearance.colors.colOnLayer0
            elide: Text.ElideRight
        }

        Rectangle {
            implicitWidth: bandBadgeText.implicitWidth + 12
            implicitHeight: 20
            radius: 10
            color: Appearance.colors.colSecondaryContainer

            StyledText {
                id: bandBadgeText
                anchors.centerIn: parent
                text: root.is5Ghz ? "5 GHz" : "2.4 GHz"
                font.pixelSize: Appearance.font.pixelSize.smallest
                font.weight: Font.Medium
                font.family: Appearance.font.family.numbers
                font.features: ({ "tnum": 1 })
                color: Appearance.colors.colOnSecondaryContainer
            }
        }
    }

    // ── Scrollable Body (keeps header + card cleanly top-aligned at full sidebar height) ──
    StyledFlickable {
        id: hotspotFlickable
        Layout.fillWidth: true
        Layout.fillHeight: true
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        contentWidth: width
        contentHeight: hotspotContent.implicitHeight + 6
        showVerticalScrollBar: contentHeight > height + 2

        ColumnLayout {
            id: hotspotContent
            width: hotspotFlickable.width
            spacing: 10

            // ── Configuration Card ──
            Rectangle {
                id: hotspotCard
                Layout.fillWidth: true
                implicitHeight: hotspotCardCol.implicitHeight + 22
                radius: 14
                color: root._colTier1

                ColumnLayout {
                    id: hotspotCardCol
                    anchors.fill: parent
                    anchors.margins: 11
                    spacing: 10

                    // SSID Field
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        StyledText {
                            Layout.fillWidth: true
                            text: Translation.tr("Network name (SSID)")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.Medium
                            color: Appearance.colors.colSubtext
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: Math.max(38, Math.ceil(ssidField.contentHeight + 16))
                            radius: 10
                            color: ssidField.activeFocus ? root._colTier2Hover : root._colTier2
                            border.width: ssidField.activeFocus ? 1 : 0
                            border.color: ssidField.activeFocus ? Appearance.colors.colPrimary : "transparent"

                            Behavior on color {
                                enabled: Appearance.animationsEnabled
                                ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
                            }

                            RowLayout {
                                anchors {
                                    fill: parent
                                    leftMargin: 10
                                    rightMargin: 10
                                }
                                spacing: 8

                                MaterialSymbol {
                                    text: "router"
                                    iconSize: 17
                                    color: ssidField.activeFocus
                                        ? Appearance.colors.colPrimary
                                        : Appearance.colors.colSubtext
                                }

                                MaterialTextField {
                                    id: ssidField
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    enableSettingsSearch: false
                                    leftPadding: 0
                                    rightPadding: 0
                                    topPadding: 0
                                    bottomPadding: 0
                                    implicitHeight: Math.max(36, Math.ceil(contentHeight + 14))
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    placeholderText: Translation.tr("Network name (SSID)")
                                    text: Config.options?.hotspot?.ssid ?? "Alis Hotspot"
                                    background: Item {}
                                    onTextEdited: {
                                        root._pendingSsid = text
                                        root._ssidDirty = true
                                        hotspotConfigDebounceTimer.restart()
                                    }
                                    onEditingFinished: root._flushPendingHotspotConfig()
                                }
                            }
                        }
                    }

                    // Password Field
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 4

                        StyledText {
                            Layout.fillWidth: true
                            text: Translation.tr("Password")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.Medium
                            color: Appearance.colors.colSubtext
                            elide: Text.ElideRight
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: Math.max(38, Math.ceil(passwordField.contentHeight + 16))
                            radius: 10
                            color: passwordField.activeFocus ? root._colTier2Hover : root._colTier2
                            border.width: passwordField.activeFocus ? 1 : 0
                            border.color: passwordField.activeFocus ? Appearance.colors.colPrimary : "transparent"

                            Behavior on color {
                                enabled: Appearance.animationsEnabled
                                ColorAnimation { duration: Appearance.animation.elementMoveFast.duration }
                            }

                            RowLayout {
                                anchors {
                                    fill: parent
                                    leftMargin: 10
                                    rightMargin: 6
                                }
                                spacing: 8

                                MaterialSymbol {
                                    text: "lock"
                                    iconSize: 17
                                    color: passwordField.activeFocus
                                        ? Appearance.colors.colPrimary
                                        : Appearance.colors.colSubtext
                                }

                                MaterialTextField {
                                    id: passwordField
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    enableSettingsSearch: false
                                    leftPadding: 0
                                    rightPadding: 0
                                    topPadding: 0
                                    bottomPadding: 0
                                    implicitHeight: Math.max(36, Math.ceil(contentHeight + 14))
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    placeholderText: Translation.tr("Auto-generated (or min 8 chars)")
                                    text: Config.options?.hotspot?.password ?? ""
                                    echoMode: root.showPassword ? TextInput.Normal : TextInput.Password
                                    inputMethodHints: Qt.ImhSensitiveData
                                    background: Item {}
                                    onTextEdited: {
                                        root._pendingPassword = text
                                        root._passwordDirty = true
                                        hotspotConfigDebounceTimer.restart()
                                    }
                                    onEditingFinished: root._flushPendingHotspotConfig()
                                }

                                RippleButton {
                                    implicitWidth: 28
                                    implicitHeight: 28
                                    buttonRadius: 14
                                    colBackground: "transparent"
                                    colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer0, 0.08)
                                    colRipple: ColorUtils.applyAlpha(Appearance.colors.colOnLayer0, 0.14)
                                    Accessible.name: root.showPassword
                                        ? Translation.tr("Hide password")
                                        : Translation.tr("Show password")
                                    onClicked: root.showPassword = !root.showPassword

                                    contentItem: Item {
                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            text: root.showPassword ? "visibility_off" : "visibility"
                                            iconSize: 16
                                            color: Appearance.colors.colSubtext
                                        }
                                    }
                                    StyledToolTip {
                                        text: root.showPassword
                                            ? Translation.tr("Hide password")
                                            : Translation.tr("Show password")
                                    }
                                }
                            }
                        }
                    }

                    // 5 GHz Band Toggle
                    ConfigSwitch {
                        Layout.fillWidth: true
                        enableSettingsSearch: false
                        iconSize: Appearance.font.pixelSize.large
                        buttonIcon: "wifi_tethering"
                        text: Translation.tr("Use 5 GHz band")
                        description: Translation.tr("Requires adapter with AP mode support (802.11a)")
                        autoToggle: false
                        checked: root.is5Ghz
                        onToggledByUser: checked => Config.setNestedValue("hotspot.band", checked ? "a" : "bg")
                    }
                }
            }
        }
    }
}
