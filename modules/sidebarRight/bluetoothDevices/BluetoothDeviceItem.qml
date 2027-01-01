pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services
import QtQuick
import QtQuick.Layouts

DialogListItem {
    id: root
    required property var device
    property color surfaceColor: Appearance.colors.colLayer2
    property color surfaceHoverColor: Appearance.colors.colLayer2Hover
    property bool expanded: false
    property bool actionPending: false
    property string pendingAction: ""
    property bool _closingActions: false
    property var _boundDevice: null

    readonly property bool isConnected: Boolean(root.device?.connected ?? false)
    readonly property bool isPaired: Boolean(root.device?.paired ?? false)
    readonly property real _collapsedHeight: headerRow.implicitHeight + root.verticalPadding * 2

    pointingHandCursor: !expanded
    buttonText: root.device?.name || Translation.tr("Unknown device")
    active: root.isConnected

    horizontalPadding: 10
    verticalPadding: 8
    buttonRadius: 11

    colBackground: root.isConnected
        ? Appearance.colors.colPrimaryContainer
        : root.surfaceColor
    colBackgroundHover: root.isConnected
        ? Appearance.colors.colPrimaryContainerHover
        : root.surfaceHoverColor
    colRipple: root.isConnected
        ? Appearance.colors.colPrimaryContainerActive
        : Appearance.colors.colLayer2Active

    readonly property color _primaryInk: root.isConnected
        ? Appearance.colors.colOnPrimaryContainer
        : Appearance.colors.colOnLayer0
    readonly property color _secondaryInk: root.isConnected
        ? ColorUtils.applyAlpha(Appearance.colors.colOnPrimaryContainer, 0.78)
        : Appearance.colors.colSubtext

    function beginAction(action: string): bool {
        if (!root.device || root.actionPending)
            return false
        root.actionPending = true
        root.pendingAction = action
        actionTimeout.restart()
        return true
    }

    function finishAction(): void {
        root.actionPending = false
        root.pendingAction = ""
        actionTimeout.stop()
    }

    onDeviceChanged: {
        if (root._boundDevice !== null && root._boundDevice !== root.device) {
            root.expanded = false
            root._closingActions = false
        }
        root._boundDevice = root.device
        root.finishAction()
    }
    onExpandedChanged: {
        if (root.expanded) {
            root._closingActions = false
        } else if (Appearance.animationsEnabled && root.height > root._collapsedHeight + 1) {
            root._closingActions = true
        } else {
            root._closingActions = false
        }
    }
    onHeightChanged: {
        if (root._closingActions && root.height <= root._collapsedHeight + 1)
            root._closingActions = false
    }
    on_CollapsedHeightChanged: {
        if (root._closingActions && root.height <= root._collapsedHeight + 1)
            root._closingActions = false
    }
    onClicked: expanded = !expanded
    altAction: () => expanded = !expanded

    Connections {
        target: Appearance
        function onAnimationsEnabledChanged() {
            if (!Appearance.animationsEnabled)
                root._closingActions = false
        }
    }

    Connections {
        target: root.device
        function onConnectedChanged() {
            if (root.pendingAction === "connect" || root.pendingAction === "disconnect")
                root.finishAction()
        }
        function onPairedChanged() {
            if (root.pendingAction === "forget" && !(root.device?.paired ?? false))
                root.finishAction()
        }
    }

    Timer {
        id: actionTimeout
        interval: 15000
        repeat: false
        onTriggered: root.finishAction()
    }

    component ActionButton: RippleButton {
        id: actionBtn
        property color colText: Appearance.colors.colOnPrimary
        property real hPad: root.width < 290 ? 9 : 12
        implicitHeight: Math.max(30, Math.ceil(actionLabel.implicitHeight + 12))
        implicitWidth: Math.ceil(actionLabel.implicitWidth + hPad * 2)
        buttonRadius: Appearance?.rounding.full ?? 9999
        colBackground: Appearance.colors.colPrimary
        colBackgroundHover: Appearance.colors.colPrimaryHover
        colRipple: Appearance.colors.colPrimaryActive
        opacity: root.actionPending ? 0.72 : 1.0
        buttonColor: (buttonHovered && enabled) ? colBackgroundHover : colBackground
        Accessible.name: actionBtn.buttonText

        contentItem: StyledText {
            id: actionLabel
            anchors.fill: parent
            anchors.leftMargin: actionBtn.hPad
            anchors.rightMargin: actionBtn.hPad
            text: actionBtn.buttonText
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
            elide: Text.ElideRight
            font.pixelSize: root.width < 290
                ? Appearance.font.pixelSize.smaller
                : Appearance.font.pixelSize.small
            font.family: Appearance.font.family.main
            font.weight: Font.Medium
            color: actionBtn.colText
        }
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
            id: headerRow
            Layout.fillWidth: true
            spacing: 9

            Rectangle {
                Layout.preferredWidth: 30
                Layout.preferredHeight: 30
                radius: 15
                color: root.isConnected
                    ? Appearance.colors.colPrimary
                    : root.isPaired
                        ? Appearance.colors.colSecondaryContainer
                        : ColorUtils.applyAlpha(Appearance.colors.colOnLayer0, 0.08)

                MaterialSymbol {
                    anchors.centerIn: parent
                    iconSize: 16
                    text: Icons.getBluetoothDeviceMaterialSymbol(root.device?.icon || "")
                    color: root.isConnected
                        ? Appearance.colors.colOnPrimary
                        : root.isPaired
                            ? Appearance.colors.colOnSecondaryContainer
                            : root._secondaryInk
                }
            }

            ColumnLayout {
                spacing: 1
                Layout.fillWidth: true
                Layout.minimumWidth: 0

                StyledText {
                    Layout.fillWidth: true
                    color: root._primaryInk
                    font.pixelSize: Appearance.font.pixelSize.small
                    font.weight: root.isConnected ? Font.DemiBold : Font.Medium
                    elide: Text.ElideRight
                    text: root.device?.name || Translation.tr("Unknown device")
                }

                StyledText {
                    visible: root.isConnected || root.isPaired
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    color: root._secondaryInk
                    elide: Text.ElideRight
                    text: {
                        if (!root.isPaired && !root.isConnected) return ""
                        let statusText = root.isConnected ? Translation.tr("Connected") : Translation.tr("Paired")
                        if (!root.device?.batteryAvailable) return statusText
                        statusText += ` · ${Math.round(root.device.battery * 100)}%`
                        return statusText
                    }
                }
            }

            MaterialSymbol {
                text: "keyboard_arrow_down"
                iconSize: 18
                color: root._secondaryInk
                rotation: root.expanded ? 180 : 0
                Behavior on rotation {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }
            }
        }

        Item {
            id: actionsContainer
            objectName: "bluetoothDeviceActionsContainer"
            readonly property real topGap: 8
            Layout.fillWidth: true
            Layout.minimumHeight: 0
            Layout.preferredHeight: root.expanded ? (actionsRow.implicitHeight + topGap) : 0
            Layout.maximumHeight: Layout.preferredHeight
            enabled: root.expanded
            visible: root.expanded || root._closingActions
            implicitHeight: Layout.preferredHeight
            Layout.topMargin: 0

            RowLayout {
                id: actionsRow
                objectName: "bluetoothDeviceActionsRow"
                y: actionsContainer.topGap
                width: parent.width
                spacing: 6

                Item {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                }

                ActionButton {
                    id: connectBtn
                    objectName: "bluetoothDeviceConnectButton"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.maximumWidth: connectBtn.implicitWidth
                    enabled: !root.actionPending
                    buttonText: {
                        if (root.pendingAction === "connect") return Translation.tr("Connecting…")
                        if (root.pendingAction === "disconnect") return Translation.tr("Disconnecting…")
                        return root.isConnected ? Translation.tr("Disconnect") : Translation.tr("Connect")
                    }

                    onClicked: {
                        const disconnecting = root.isConnected
                        if (!root.beginAction(disconnecting ? "disconnect" : "connect"))
                            return
                        if (disconnecting) {
                            root.device?.disconnect()
                        } else {
                            root.device.trusted = true
                            root.device?.connect()
                        }
                    }
                }

                ActionButton {
                    id: forgetBtn
                    objectName: "bluetoothDeviceForgetButton"
                    visible: root.isPaired
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.maximumWidth: forgetBtn.implicitWidth
                    enabled: !root.actionPending
                    colBackground: Appearance.colors.colError
                    colBackgroundHover: Appearance.colors.colErrorHover
                    colRipple: Appearance.colors.colErrorActive
                    colText: Appearance.colors.colOnError
                    buttonText: root.pendingAction === "forget"
                        ? Translation.tr("Forgetting…") : Translation.tr("Forget")
                    onClicked: {
                        if (root.beginAction("forget"))
                            root.device?.forget()
                    }
                }
            }
        }

        Item {
            Layout.fillHeight: true
        }
    }
}
