pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services
import qs.services.deferred

Item {
    id: root
    property var participant: null
    property string outputName: ""
    property bool pinned: Config.options?.osk?.pinnedOnStartup ?? true
    property bool open: participant?.open ?? false
    property bool layoutPickerOpen: false

    readonly property color _railBase: Appearance.colors.colLayer1Base
    readonly property real _tonalDir: _railBase.hslLightness > 0.86 ? -1.0 : 1.0
    readonly property color _railHover: ColorUtils.tonalStep(_railBase, _tonalDir * 0.028, 1.05)

    // 36px slim control rail + 8px gap + 1px hairline + 8px gap = 53px
    implicitWidth: keyboard.implicitWidth + 53
    implicitHeight: Math.max(keyboard.implicitHeight, controls.implicitHeight)
    onOpenChanged: {
        if (!open) {
            root.layoutPickerOpen = false;
            Ydotool.releaseAllKeys();
        }
    }
    Component.onDestruction: if (open) Ydotool.releaseAllKeys()

    Item {
        anchors.centerIn: parent
        width: root.implicitWidth
        height: root.implicitHeight
        scale: Math.min(1, root.width / width, root.height / height)

        RowLayout {
            anchors.fill: parent
            spacing: 8

            // Keep exact 4-parent chain: oskPin -> controls -> RowLayout -> centered Item -> root
            ColumnLayout {
                id: controls
                Layout.preferredWidth: 36
                Layout.fillHeight: true
                spacing: 6

                RippleButton {
                    id: pinButton
                    objectName: "oskPin"
                    Layout.fillWidth: true
                    implicitHeight: 34
                    toggled: root.pinned
                    buttonRadius: Appearance.rounding.small
                    colBackground: root._railBase
                    colBackgroundHover: root._railHover
                    colBackgroundToggled: Appearance.colors.colPrimaryContainer
                    colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                    Accessible.name: Translation.tr("Pin position")
                    onClicked: {
                        root.layoutPickerOpen = false;
                        root.pinned = !root.pinned;
                    }
                    altAction: () => {
                        root.layoutPickerOpen = false;
                        Config.setNestedValue("osk.keepOnTop", !(Config.options?.osk?.keepOnTop ?? true));
                    }

                    contentItem: Item {
                        anchors.fill: parent
                        Rectangle {
                            anchors.fill: parent
                            radius: pinButton.buttonEffectiveRadius
                            color: "transparent"
                            border.width: pinButton.toggled ? 0 : 1
                            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)
                        }
                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: root.pinned ? "lock" : "keep"
                            iconSize: 17
                            color: pinButton.toggled
                                ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                : Appearance.colors.colOnLayer1
                        }
                        Rectangle {
                            visible: Config.options?.osk?.keepOnTop ?? true
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.margins: 4
                            width: 4
                            height: 4
                            radius: 2
                            color: pinButton.toggled
                                ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                : Appearance.colors.colPrimary
                        }
                    }

                    StyledToolTip {
                        text: root.pinned
                            ? Translation.tr("Unlock position")
                            : Translation.tr("Pin position")
                    }
                }

                RippleButton {
                    id: layoutButton
                    objectName: "oskLayout"
                    Layout.fillWidth: true
                    implicitHeight: 34
                    toggled: root.layoutPickerOpen
                    buttonRadius: Appearance.rounding.small
                    colBackground: root._railBase
                    colBackgroundHover: root._railHover
                    colBackgroundToggled: Appearance.colors.colPrimaryContainer
                    colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                    Accessible.name: Translation.tr("Keyboard layout: %1").arg(keyboard.activeLayoutName)
                    onClicked: root.layoutPickerOpen = !root.layoutPickerOpen
                    altAction: () => {
                        keyboard.cycleLayout();
                        root.layoutPickerOpen = false;
                    }

                    contentItem: Item {
                        anchors.fill: parent
                        Rectangle {
                            anchors.fill: parent
                            radius: layoutButton.buttonEffectiveRadius
                            color: "transparent"
                            border.width: layoutButton.toggled ? 0 : 1
                            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)
                        }
                        StyledText {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            text: keyboard.currentLayout?.name_short ?? "US"
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.DemiBold
                            color: layoutButton.toggled
                                ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                : Appearance.colors.colOnLayer1
                        }
                    }

                    StyledToolTip {
                        text: Translation.tr("Keyboard layout: %1").arg(keyboard.activeLayoutName)
                    }
                }

                RippleButton {
                    id: closeButton
                    objectName: "oskClose"
                    Layout.fillWidth: true
                    implicitHeight: 34
                    buttonRadius: Appearance.rounding.small
                    colBackground: root._railBase
                    colBackgroundHover: root._railHover
                    Accessible.name: Translation.tr("Hide keyboard")
                    onClicked: GlobalStates.oskOpen = false

                    contentItem: Item {
                        anchors.fill: parent
                        Rectangle {
                            anchors.fill: parent
                            radius: closeButton.buttonEffectiveRadius
                            color: "transparent"
                            border.width: 1
                            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)
                        }
                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: "keyboard_hide"
                            iconSize: 17
                            color: Appearance.colors.colOnLayer1
                        }
                    }

                    StyledToolTip {
                        text: Translation.tr("Hide keyboard")
                    }
                }

                Item {
                    id: dragArea
                    objectName: "oskDrag"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 40
                    opacity: root.pinned ? 0.22 : (dragHover.hovered ? 0.92 : 0.52)

                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled
                        NumberAnimation { duration: Appearance.animation.elementMoveFast.duration }
                    }

                    HoverHandler {
                        id: dragHover
                        cursorShape: root.pinned ? Qt.ArrowCursor : Qt.OpenHandCursor
                    }

                    Rectangle {
                        anchors.centerIn: parent
                        width: 4
                        height: Math.min(34, Math.max(18, parent.height * 0.42))
                        radius: 2
                        color: Appearance.colors.colSubtext
                    }

                    DragHandler {
                        enabled: !root.pinned
                        target: null
                        onActiveChanged: {
                            if (active) {
                                root.layoutPickerOpen = false;
                                root.participant?.beginKeyboardDrag();
                            } else {
                                root.participant?.finishKeyboardDrag();
                            }
                        }
                        onTranslationChanged: if (active) root.participant?.moveKeyboardDrag(translation.x, translation.y)
                    }
                }
            }

            Rectangle {
                Layout.fillHeight: true
                Layout.topMargin: 10
                Layout.bottomMargin: 10
                implicitWidth: 1
                color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)
            }

            OskContent {
                id: keyboard
                objectName: "abyssKeyboardKeys"
                persistLayout: true
                Layout.fillWidth: true
            }
        }

        MouseArea {
            visible: root.layoutPickerOpen
            z: 9
            x: keyboard.x
            y: keyboard.y
            width: keyboard.width
            height: keyboard.height
            onClicked: root.layoutPickerOpen = false
        }

        Rectangle {
            id: layoutPicker
            objectName: "oskLayoutPicker"
            visible: root.layoutPickerOpen
            z: 10
            readonly property real maxInnerWidth: Math.max(80, keyboard.width - 28)
            readonly property real naturalRowWidth: {
                let total = 0;
                const count = layoutOptionRepeater.count;
                for (let i = 0; i < count; ++i) {
                    const item = layoutOptionRepeater.itemAt(i);
                    if (item) {
                        if (total > 0)
                            total += layoutPickerFlow.spacing;
                        total += item.naturalButtonWidth;
                    }
                }
                return Math.max(1, total);
            }
            x: keyboard.x + 6
            y: keyboard.y + 6
            width: Math.min(Math.max(0, keyboard.width - 12), Math.ceil(layoutPickerFlow.width) + 16)
            height: Math.min(Math.max(0, keyboard.height - 12), Math.ceil(layoutPickerFlow.implicitHeight) + 12)
            radius: Appearance.rounding.normal
            color: ColorUtils.tonalStep(root._railBase, root._tonalDir * 0.022, 1.04)
            border.width: 1
            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.34)
            clip: true

            Flow {
                id: layoutPickerFlow
                anchors.centerIn: parent
                width: Math.min(layoutPicker.maxInnerWidth, layoutPicker.naturalRowWidth)
                spacing: 6

                Repeater {
                    id: layoutOptionRepeater
                    model: keyboard.layoutNames

                    delegate: RippleButton {
                        id: layoutOptionButton
                        required property string modelData
                        readonly property bool isSelected: keyboard.activeLayoutName === modelData
                        readonly property string shortCode: keyboard.layouts[modelData]?.name_short ?? ""
                        readonly property string labelText: shortCode.length > 0 ? (shortCode + " · " + modelData) : modelData
                        readonly property real naturalButtonWidth: Math.max(76, Math.ceil(optionMetrics.advanceWidth) + 24)

                        objectName: "oskLayoutOption_" + (shortCode.length > 0 ? shortCode : modelData)
                        toggled: isSelected
                        implicitHeight: 32
                        implicitWidth: Math.min(layoutPickerFlow.width, naturalButtonWidth)
                        width: implicitWidth
                        buttonRadius: Appearance.rounding.small
                        colBackground: root._railBase
                        colBackgroundHover: root._railHover
                        colBackgroundToggled: Appearance.colors.colPrimaryContainer
                        colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                        Accessible.name: modelData
                        onClicked: {
                            keyboard.selectLayout(modelData);
                            root.layoutPickerOpen = false;
                        }

                        TextMetrics {
                            id: optionMetrics
                            font.family: Appearance.font.family.main
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: layoutOptionButton.isSelected ? Font.DemiBold : Font.Medium
                            text: layoutOptionButton.labelText
                        }

                        contentItem: Item {
                            anchors.fill: parent
                            StyledText {
                                anchors.centerIn: parent
                                width: Math.min(implicitWidth, Math.max(0, parent.width - 12))
                                horizontalAlignment: Text.AlignHCenter
                                elide: Text.ElideRight
                                text: layoutOptionButton.labelText
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: layoutOptionButton.isSelected ? Font.DemiBold : Font.Medium
                                color: layoutOptionButton.isSelected
                                    ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                    : Appearance.colors.colOnLayer1
                            }
                        }
                    }
                }
            }
        }
    }
}
