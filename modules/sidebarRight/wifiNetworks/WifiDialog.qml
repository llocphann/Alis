pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.services.network
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Layouts
import Quickshell

WindowDialog {
    id: root
    liquidVacancyRole: "connectivityDialog"
    property bool showEmbeddedFooter: true
    property var screen: root.QsWindow.window?.screen
    property var networksSource: Network.wifiNetworks

    readonly property color _colBase: root.effectiveEmbedded
        ? Appearance.colors.colLayer0Base
        : Appearance.colors.colSurfaceContainerHigh
    readonly property real _tonalDir: _colBase.hslLightness > 0.86 ? -1.0 : 1.0
    readonly property color _colTier1: ColorUtils.tonalStep(_colBase, _tonalDir * 0.022, 1.04)
    readonly property color _colTier2: ColorUtils.tonalStep(_colBase, _tonalDir * 0.044, 1.07)
    readonly property color _colTier2Hover: ColorUtils.tonalStep(_colBase, _tonalDir * 0.066, 1.08)

    readonly property real _viewportHeight: Number(root.liquidOwner?.outputHeight || root.screen?.height || 1080)

    contentSpacing: root.embeddedPresentation ? 6 : 10
    backgroundWidth: 370
    backgroundHeight: Math.max(360, Math.min(520, Math.round(_viewportHeight * 0.56)))

    // ── Header ──
    RowLayout {
        id: dialogHeader
        objectName: "wifiDialogHeader"
        Layout.fillWidth: true
        Layout.leftMargin: root.embeddedPresentation ? 2 : 0
        spacing: 8

        Rectangle {
            visible: !root.embeddedPresentation
            Layout.preferredWidth: 28
            Layout.preferredHeight: 28
            radius: 14
            color: Network.wifiEnabled
                ? Appearance.colors.colPrimaryContainer
                : root._colTier2

            MaterialSymbol {
                anchors.centerIn: parent
                text: Network.materialSymbol
                iconSize: 16
                color: Network.wifiEnabled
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
                text: Translation.tr("Connect to Wi-Fi")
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
                text: !Network.wifiEnabled
                    ? Translation.tr("Wi-Fi is off")
                    : Network.wifiScanning
                        ? Translation.tr("Scanning…")
                        : (Network.networkName && Network.networkName.length > 0
                            ? Network.networkName
                            : Translation.tr("Not connected"))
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
            toggled: Network.wifiEnabled
            colBackground: root._colTier1
            colBackgroundHover: root._colTier2Hover
            colBackgroundToggled: Appearance.colors.colPrimaryContainer
            colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
            colRipple: Appearance.colors.colLayer2Active
            Accessible.name: Network.wifiEnabled ? Translation.tr("Turn Wi-Fi off") : Translation.tr("Turn Wi-Fi on")
            onClicked: Network.toggleWifi()

            contentItem: Item {
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: Network.wifiEnabled ? "wifi" : "wifi_off"
                    iconSize: 16
                    color: Network.wifiEnabled
                        ? Appearance.colors.colOnPrimaryContainer
                        : Appearance.colors.colSubtext
                }
            }
            StyledToolTip {
                text: Network.wifiEnabled ? Translation.tr("Turn Wi-Fi off") : Translation.tr("Turn Wi-Fi on")
            }
        }

        RippleButton {
            visible: !root.embeddedPresentation
            implicitWidth: 28
            implicitHeight: 28
            buttonRadius: 14
            enabled: Network.wifiEnabled && !Network.wifiScanning
            opacity: enabled ? 1 : 0.45
            colBackground: root._colTier1
            colBackgroundHover: root._colTier2Hover
            colRipple: Appearance.colors.colLayer2Active
            Accessible.name: Translation.tr("Scan Wi-Fi")
            onClicked: Network.rescanWifi()

            contentItem: Item {
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: "refresh"
                    iconSize: 16
                    color: Appearance.colors.colSubtext
                }
            }
            StyledToolTip { text: Network.wifiScanning ? Translation.tr("Scanning…") : Translation.tr("Rescan") }
        }

        RippleButton {
            visible: !root.embeddedPresentation
            implicitWidth: 28
            implicitHeight: 28
            buttonRadius: 14
            colBackground: root._colTier1
            colBackgroundHover: root._colTier2Hover
            colRipple: Appearance.colors.colLayer2Active
            Accessible.name: Translation.tr("Network settings")
            onClicked: {
                AppLauncher.launchNetworkSettings(Network.ethernet)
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
            StyledToolTip { text: Translation.tr("Network settings") }
        }
    }

    // ── Networks Card ──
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
                visible: Network.wifiScanning
                opacity: Network.wifiScanning ? 1 : 0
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
                id: networkList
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
                    values: [...(root.networksSource ?? [])].sort((a, b) => {
                        if (a.active && !b.active)
                            return -1
                        if (!a.active && b.active)
                            return 1
                        return b.strength - a.strength
                    })
                }
                delegate: WifiNetworkItem {
                    required property WifiAccessPoint modelData
                    wifiNetwork: modelData
                    surfaceColor: root._colTier2
                    surfaceHoverColor: root._colTier2Hover
                    width: Math.max(0, networkList.width - networkList.leftMargin - networkList.rightMargin)
                }

                // Empty state: overlay centered inside the list so dynamic height never creates a binding loop
                ColumnLayout {
                    id: emptyStateCol
                    anchors.centerIn: parent
                    width: Math.max(0, parent.width - 28)
                    spacing: 6
                    visible: networkList.count === 0

                    Rectangle {
                        Layout.alignment: Qt.AlignHCenter
                        Layout.preferredWidth: 38
                        Layout.preferredHeight: 38
                        radius: 19
                        color: root._colTier2

                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: !Network.wifiEnabled ? "wifi_off"
                                : Network.wifiScanning ? "wifi_find" : "signal_wifi_off"
                            iconSize: 20
                            color: Appearance.colors.colSubtext
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        text: !Network.wifiEnabled
                            ? Translation.tr("Wi-Fi is off")
                            : Network.wifiScanning
                                ? Translation.tr("Scanning for networks…")
                                : Translation.tr("No networks found")
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.Medium
                        color: Appearance.colors.colSubtext
                        wrapMode: Text.WordWrap
                    }
                }
            }
        }
    }
}
