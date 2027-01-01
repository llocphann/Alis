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
import Quickshell.Bluetooth
import Quickshell
import Quickshell.Wayland

WindowDialog {
    id: root
    liquidVacancyRole: "connectivityDialog"
    property bool showEmbeddedFooter: true
    property var screen: root.QsWindow.window?.screen
    property var devicesSource: Bluetooth.devices.values

    readonly property color _colBase: root.effectiveEmbedded
        ? Appearance.colors.colLayer0Base
        : Appearance.colors.colSurfaceContainerHigh
    readonly property real _tonalDir: _colBase.hslLightness > 0.86 ? -1.0 : 1.0
    readonly property color _colTier1: ColorUtils.tonalStep(_colBase, _tonalDir * 0.022, 1.04)
    readonly property color _colTier2: ColorUtils.tonalStep(_colBase, _tonalDir * 0.044, 1.07)
    readonly property color _colTier2Hover: ColorUtils.tonalStep(_colBase, _tonalDir * 0.066, 1.08)

    readonly property bool _discovering: Boolean(Bluetooth.defaultAdapter?.discovering ?? false)
    readonly property real _viewportHeight: Number(root.liquidOwner?.outputHeight || root.screen?.height || 1080)

    contentSpacing: root.embeddedPresentation ? 6 : 10
    backgroundWidth: 370
    backgroundHeight: Math.max(360, Math.min(520, Math.round(_viewportHeight * 0.56)))

    // ── Header ──
    RowLayout {
        id: dialogHeader
        objectName: "bluetoothDialogHeader"
        Layout.fillWidth: true
        Layout.leftMargin: root.embeddedPresentation ? 2 : 0
        spacing: 8

        Rectangle {
            visible: !root.embeddedPresentation
            Layout.preferredWidth: 28
            Layout.preferredHeight: 28
            radius: 14
            color: BluetoothStatus.enabled
                ? Appearance.colors.colPrimaryContainer
                : root._colTier2

            MaterialSymbol {
                anchors.centerIn: parent
                text: BluetoothStatus.activeIcon
                iconSize: 16
                color: BluetoothStatus.enabled
                    ? Appearance.colors.colOnPrimaryContainer
                    : Appearance.colors.colSubtext
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 0

            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("Bluetooth devices")
                font.pixelSize: root.embeddedPresentation
                    ? Appearance.font.pixelSize.small
                    : Appearance.font.pixelSize.normal
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnLayer0
                elide: Text.ElideRight
            }

            StyledText {
                visible: !root.embeddedPresentation
                Layout.fillWidth: true
                text: !BluetoothStatus.available
                    ? Translation.tr("Unavailable")
                    : !BluetoothStatus.enabled
                        ? Translation.tr("Bluetooth is off")
                        : root._discovering
                            ? Translation.tr("Discovering…")
                            : Translation.tr("Ready")
                font.pixelSize: Appearance.font.pixelSize.smallest
                color: Appearance.colors.colSubtext
                elide: Text.ElideRight
            }
        }

        // Compact action buttons when hosted in Right-sidebar (AbyssNetworkPopup has its own toolbar)
        RippleButton {
            visible: !root.embeddedPresentation
            implicitWidth: 28
            implicitHeight: 28
            buttonRadius: 14
            enabled: BluetoothStatus.available
            opacity: enabled ? 1 : 0.45
            toggled: BluetoothStatus.enabled
            colBackground: root._colTier1
            colBackgroundHover: root._colTier2Hover
            colBackgroundToggled: Appearance.colors.colPrimaryContainer
            colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
            colRipple: Appearance.colors.colLayer2Active
            Accessible.name: BluetoothStatus.enabled ? Translation.tr("Turn Bluetooth off") : Translation.tr("Turn Bluetooth on")
            onClicked: BluetoothStatus.toggle()

            contentItem: Item {
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: BluetoothStatus.enabled ? "bluetooth" : "bluetooth_disabled"
                    iconSize: 16
                    color: BluetoothStatus.enabled
                        ? Appearance.colors.colOnPrimaryContainer
                        : Appearance.colors.colSubtext
                }
            }
            StyledToolTip {
                text: BluetoothStatus.enabled ? Translation.tr("Turn Bluetooth off") : Translation.tr("Turn Bluetooth on")
            }
        }

        RippleButton {
            visible: !root.embeddedPresentation
            implicitWidth: 28
            implicitHeight: 28
            buttonRadius: 14
            enabled: BluetoothStatus.enabled && !!Bluetooth.defaultAdapter
            opacity: enabled ? 1 : 0.45
            toggled: root._discovering
            colBackground: root._colTier1
            colBackgroundHover: root._colTier2Hover
            colBackgroundToggled: Appearance.colors.colSecondaryContainer
            colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover
            colRipple: Appearance.colors.colLayer2Active
            Accessible.name: root._discovering ? Translation.tr("Stop Bluetooth scan") : Translation.tr("Scan Bluetooth")
            onClicked: {
                if (Bluetooth.defaultAdapter)
                    Bluetooth.defaultAdapter.discovering = !Bluetooth.defaultAdapter.discovering
            }

            contentItem: Item {
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: root._discovering ? "bluetooth_searching" : "refresh"
                    iconSize: 16
                    color: root._discovering
                        ? Appearance.colors.colOnSecondaryContainer
                        : Appearance.colors.colSubtext
                }
            }
            StyledToolTip {
                text: root._discovering ? Translation.tr("Stop scanning") : Translation.tr("Scan for devices")
            }
        }

        RippleButton {
            visible: !root.embeddedPresentation
            implicitWidth: 28
            implicitHeight: 28
            buttonRadius: 14
            colBackground: root._colTier1
            colBackgroundHover: root._colTier2Hover
            colRipple: Appearance.colors.colLayer2Active
            Accessible.name: Translation.tr("Bluetooth settings")
            onClicked: {
                AppLauncher.launch("bluetooth")
                GlobalStates.sidebarRightOpen = false
            }

            contentItem: Item {
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: "settings"
                    iconSize: 16
                    color: Appearance.colors.colSubtext
                }
            }
            StyledToolTip { text: Translation.tr("Bluetooth settings") }
        }
    }

    // ── Devices Card ──
    Rectangle {
        Layout.fillWidth: true
        Layout.fillHeight: true
        radius: 14
        color: root._colTier1
        clip: true

        ColumnLayout {
            anchors.fill: parent
            spacing: 0

            StyledIndeterminateProgressBar {
                id: scanProgressBar
                Layout.fillWidth: true
                Layout.leftMargin: 10
                Layout.rightMargin: 10
                Layout.topMargin: 6
                visible: root._discovering
                opacity: root._discovering ? 1 : 0
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }
            }

            StyledListView {
                id: deviceList
                Layout.fillHeight: true
                Layout.fillWidth: true
                leftMargin: 6
                rightMargin: 6
                topMargin: 6
                bottomMargin: 6
                clip: true
                spacing: 5
                boundsBehavior: Flickable.StopAtBounds
                animateAppearance: false

                model: ScriptModel {
                    values: [...(root.devicesSource ?? [])].sort((a, b) => {
                        let conn = (Boolean(b?.connected) - Boolean(a?.connected)) || (Boolean(b?.paired) - Boolean(a?.paired))
                        if (conn !== 0) return conn

                        const aName = String(a?.name ?? "")
                        const bName = String(b?.name ?? "")
                        const macRegex = /^([0-9A-Fa-f]{2}-){5}[0-9A-Fa-f]{2}$/
                        const aIsMac = macRegex.test(aName)
                        const bIsMac = macRegex.test(bName)
                        if (aIsMac !== bIsMac) return aIsMac ? 1 : -1

                        return aName.localeCompare(bName)
                    })
                }
                delegate: BluetoothDeviceItem {
                    required property var modelData
                    device: modelData
                    surfaceColor: root._colTier2
                    surfaceHoverColor: root._colTier2Hover
                    width: Math.max(0, deviceList.width - deviceList.leftMargin - deviceList.rightMargin)
                }

                // Empty state: overlay centered inside the list so dynamic height never creates a binding loop
                ColumnLayout {
                    id: emptyStateCol
                    anchors.centerIn: parent
                    width: Math.max(0, parent.width - 28)
                    spacing: 6
                    visible: deviceList.count === 0

                    Rectangle {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: 38
                        Layout.preferredHeight: 38
                        radius: 19
                        color: root._colTier2

                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: !BluetoothStatus.available || !BluetoothStatus.enabled
                                ? "bluetooth_disabled"
                                : "bluetooth_searching"
                            iconSize: 20
                            color: Appearance.colors.colSubtext
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: !BluetoothStatus.available
                            ? Translation.tr("Bluetooth is unavailable")
                            : !BluetoothStatus.enabled
                                ? Translation.tr("Bluetooth is off")
                                : root._discovering
                                    ? Translation.tr("Searching for Bluetooth devices…")
                                    : Translation.tr("No Bluetooth devices found")
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.Medium
                        color: Appearance.colors.colSubtext
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }
}
