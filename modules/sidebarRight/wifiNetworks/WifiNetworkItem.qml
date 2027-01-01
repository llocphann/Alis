pragma ComponentBehavior: Bound

import qs
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services
import qs.services.network
import QtQuick
import QtQuick.Layouts

DialogListItem {
    id: root
    required property WifiAccessPoint wifiNetwork
    property color surfaceColor: Appearance.colors.colLayer2
    property color surfaceHoverColor: Appearance.colors.colLayer2Hover
    property bool showPassword: false

    buttonText: root.wifiNetwork?.ssid ?? Translation.tr("Unknown")
    enabled: !(Network.wifiConnectTarget === root.wifiNetwork && !wifiNetwork?.active)

    readonly property bool isConnected: Boolean(wifiNetwork?.active ?? false)
    readonly property bool isAskingPassword: Boolean(wifiNetwork?.askingPassword ?? false)
    active: isConnected || isAskingPassword

    horizontalPadding: 10
    verticalPadding: 8
    buttonRadius: 11

    colBackground: root.active
        ? Appearance.colors.colPrimaryContainer
        : root.surfaceColor
    colBackgroundHover: root.active
        ? Appearance.colors.colPrimaryContainerHover
        : root.surfaceHoverColor
    colRipple: root.active
        ? Appearance.colors.colPrimaryContainerActive
        : Appearance.colors.colLayer2Active

    readonly property color _primaryInk: root.active
        ? Appearance.colors.colOnPrimaryContainer
        : Appearance.colors.colOnLayer0
    readonly property color _secondaryInk: root.active
        ? ColorUtils.applyAlpha(Appearance.colors.colOnPrimaryContainer, 0.78)
        : Appearance.colors.colSubtext

    onClicked: {
        if (!root.isAskingPassword)
            Network.connectToWifiNetwork(wifiNetwork)
    }

    contentItem: ColumnLayout {
        anchors {
            fill: parent
            topMargin: root.verticalPadding
            bottomMargin: root.verticalPadding
            leftMargin: root.horizontalPadding
            rightMargin: root.horizontalPadding
        }
        spacing: 0

        RowLayout {
            Layout.fillWidth: true
            spacing: 9

            Rectangle {
                Layout.preferredWidth: 30
                Layout.preferredHeight: 30
                radius: 15
                color: root.isConnected
                    ? Appearance.colors.colPrimary
                    : ColorUtils.applyAlpha(Appearance.colors.colOnLayer0, 0.08)

                MaterialSymbol {
                    anchors.centerIn: parent
                    iconSize: 16
                    property int strength: root.wifiNetwork?.strength ?? 0
                    text: strength > 80 ? "signal_wifi_4_bar"
                        : strength > 60 ? "network_wifi_3_bar"
                        : strength > 40 ? "network_wifi_2_bar"
                        : strength > 20 ? "network_wifi_1_bar"
                        : "signal_wifi_0_bar"
                    color: root.isConnected
                        ? Appearance.colors.colOnPrimary
                        : root._secondaryInk
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 1

                StyledText {
                    Layout.fillWidth: true
                    color: root._primaryInk
                    font.pixelSize: Appearance.font.pixelSize.small
                    font.weight: root.isConnected ? Font.DemiBold : Font.Medium
                    elide: Text.ElideRight
                    text: root.wifiNetwork?.ssid ?? Translation.tr("Unknown")
                }

                Revealer {
                    vertical: true
                    reveal: root.isConnected
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    StyledText {
                        width: parent.width
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        color: root._secondaryInk
                        elide: Text.ElideRight
                        text: {
                            if (!root.isConnected) return ""
                            const details = Network.accessPointDetails(root.wifiNetwork, true).split(" | ").join(" · ")
                            return details.length > 0
                                ? `${Translation.tr("Connected")} · ${details}`
                                : Translation.tr("Connected")
                        }
                    }
                }
            }

            MaterialSymbol {
                visible: Boolean((root.wifiNetwork?.isSecure || root.isConnected) ?? false)
                text: root.isConnected
                    ? "check_circle"
                    : Network.wifiConnectTarget === root.wifiNetwork ? "hourglass_top" : "lock"
                fill: root.isConnected ? 1 : 0
                iconSize: 16
                color: root.isConnected ? Appearance.colors.colOnPrimaryContainer : root._secondaryInk
            }
        }

        ColumnLayout { // Password prompt
            id: passwordPrompt
            Layout.fillWidth: true
            Layout.topMargin: 8
            spacing: 6
            visible: root.isAskingPassword

            Rectangle {
                Layout.fillWidth: true
                implicitHeight: Math.max(36, Math.ceil(passwordField.contentHeight + 14))
                radius: 9
                color: ColorUtils.applyAlpha(Appearance.colors.colLayer0Base, 0.55)
                border.width: passwordField.activeFocus ? 1 : 0
                border.color: passwordField.activeFocus ? Appearance.colors.colPrimary : "transparent"

                RowLayout {
                    anchors {
                        fill: parent
                        leftMargin: 10
                        rightMargin: 6
                    }
                    spacing: 6

                    MaterialTextField {
                        id: passwordField
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        enableSettingsSearch: false
                        leftPadding: 0
                        rightPadding: 0
                        topPadding: 0
                        bottomPadding: 0
                        implicitHeight: Math.max(34, Math.ceil(contentHeight + 12))
                        font.pixelSize: Appearance.font.pixelSize.small
                        placeholderText: Translation.tr("Password")
                        echoMode: root.showPassword ? TextInput.Normal : TextInput.Password
                        inputMethodHints: Qt.ImhSensitiveData
                        background: Item {}
                        onAccepted: {
                            Network.changePassword(root.wifiNetwork, passwordField.text)
                        }
                    }

                    RippleButton {
                        implicitWidth: 26
                        implicitHeight: 26
                        buttonRadius: 13
                        colBackground: "transparent"
                        colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnLayer0, 0.10)
                        Accessible.name: root.showPassword
                            ? Translation.tr("Hide password")
                            : Translation.tr("Show password")
                        onClicked: root.showPassword = !root.showPassword

                        contentItem: Item {
                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: root.showPassword ? "visibility_off" : "visibility"
                                iconSize: 15
                                color: Appearance.colors.colSubtext
                            }
                        }
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 6

                Item {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                }

                DialogButton {
                    Layout.minimumWidth: 0
                    implicitHeight: 30
                    padding: root.width < 290 ? 10 : 12
                    colBackground: ColorUtils.applyAlpha(Appearance.colors.colOnPrimaryContainer, 0.10)
                    colBackgroundHover: ColorUtils.applyAlpha(Appearance.colors.colOnPrimaryContainer, 0.16)
                    colText: Appearance.colors.colOnPrimaryContainer
                    buttonText: Translation.tr("Cancel")
                    onClicked: {
                        root.wifiNetwork.askingPassword = false
                    }
                }

                DialogButton {
                    Layout.minimumWidth: 0
                    implicitHeight: 30
                    padding: root.width < 290 ? 10 : 12
                    colBackground: Appearance.colors.colPrimary
                    colBackgroundHover: Appearance.colors.colPrimaryHover
                    colRipple: Appearance.colors.colPrimaryActive
                    colText: Appearance.colors.colOnPrimary
                    buttonText: Translation.tr("Connect")
                    onClicked: {
                        Network.changePassword(root.wifiNetwork, passwordField.text)
                    }
                }
            }
        }

        ColumnLayout { // Public wifi login page
            id: publicWifiPortal
            Layout.fillWidth: true
            Layout.topMargin: 8
            visible: Boolean(root.isConnected && (root.wifiNetwork?.security ?? "").trim().length === 0)

            DialogButton {
                Layout.fillWidth: true
                implicitHeight: 32
                buttonText: Translation.tr("Open network portal")
                colBackground: Appearance.colors.colPrimary
                colBackgroundHover: Appearance.colors.colPrimaryHover
                colRipple: Appearance.colors.colPrimaryActive
                colText: Appearance.colors.colOnPrimary
                onClicked: {
                    Network.openPublicWifiPortal()
                    GlobalStates.sidebarRightOpen = false
                }
            }
        }

        Item {
            Layout.fillHeight: true
        }
    }
}
