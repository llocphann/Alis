pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.onScreenKeyboard

/**
 * Lockscreen virtual keyboard built directly on the shared Abyss On-screen Keyboard
 * design (OskContent + OskKey + Abyss vertical control rail) in directInput mode
 * so key presses stay inside LockSurface without invoking Ydotool.
 */
Rectangle {
    id: kbd

    signal keyClicked(string key)
    signal backspaceClicked()
    signal enterClicked()
    signal escapeClicked()
    signal closeRequested()

    function resetModifiers(): void {
        oskContent.resetDirectModifiers()
    }

    readonly property real contentPadding: 10
    readonly property real naturalInnerWidth: oskContent.implicitWidth + 53
    readonly property real naturalInnerHeight: Math.max(oskContent.implicitHeight, railControls.implicitHeight)
    readonly property real naturalWidth: naturalInnerWidth + contentPadding * 2
    readonly property real naturalHeight: naturalInnerHeight + contentPadding * 2

    readonly property color _railBase: Appearance.colors.colLayer1Base
    readonly property real _tonalDir: _railBase.hslLightness > 0.86 ? -1.0 : 1.0
    readonly property color _railHover: ColorUtils.tonalStep(_railBase, _tonalDir * 0.028, 1.05)

    implicitWidth: naturalWidth
    implicitHeight: naturalHeight
    radius: Appearance.rounding.windowRounding
    clip: true
    color: ColorUtils.applyAlpha(Appearance.colors.colLayer0, 0.96)
    border.width: 1
    border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.28)

    Behavior on color {
        enabled: Appearance.animationsEnabled
        ColorAnimation {
            duration: Appearance.animation.elementMoveFast.duration
            easing.type: Appearance.animation.elementMoveFast.type
            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
        }
    }

    // Absorb clicks on keyboard padding/gaps so they never bubble to the lock backdrop.
    MouseArea {
        anchors.fill: parent
        onClicked: mouse => mouse.accepted = true
    }

    Item {
        anchors.centerIn: parent
        width: kbd.naturalInnerWidth
        height: kbd.naturalInnerHeight
        scale: Math.min(
            1,
            Math.max(0.1, (kbd.width - kbd.contentPadding * 2) / Math.max(1, width)),
            Math.max(0.1, (kbd.height - kbd.contentPadding * 2) / Math.max(1, height))
        )

        RowLayout {
            anchors.fill: parent
            spacing: 8

            // Abyss slim 36px left vertical control rail matching AbyssKeyboardContent
            ColumnLayout {
                id: railControls
                Layout.preferredWidth: 36
                Layout.fillHeight: true
                spacing: 6

                RippleButton {
                    id: layoutButton
                    objectName: "lockOskLayoutButton"
                    Layout.fillWidth: true
                    implicitHeight: 34
                    buttonRadius: Appearance.rounding.small
                    colBackground: kbd._railBase
                    colBackgroundHover: kbd._railHover
                    Accessible.name: Translation.tr("Switch keyboard layout")
                    onClicked: oskContent.cycleLayout()

                    contentItem: Item {
                        anchors.fill: parent

                        Rectangle {
                            anchors.fill: parent
                            radius: layoutButton.buttonEffectiveRadius
                            color: "transparent"
                            border.width: 1
                            border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.24)
                        }

                        StyledText {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            text: oskContent.currentLayout?.name_short ?? "US"
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnLayer1
                        }
                    }

                    StyledToolTip {
                        text: Translation.tr("Switch keyboard layout")
                    }
                }

                RippleButton {
                    id: closeButton
                    objectName: "lockOskCloseButton"
                    Layout.fillWidth: true
                    implicitHeight: 34
                    buttonRadius: Appearance.rounding.small
                    colBackground: kbd._railBase
                    colBackgroundHover: kbd._railHover
                    Accessible.name: Translation.tr("Hide keyboard")
                    onClicked: kbd.closeRequested()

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
                    Layout.fillHeight: true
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
                id: oskContent
                objectName: "lockOskContent"
                directInput: true
                Layout.fillWidth: true
                onDirectKeyPressed: text => kbd.keyClicked(text)
                onDirectBackspace: kbd.backspaceClicked()
                onDirectEnter: kbd.enterClicked()
                onDirectEscape: kbd.escapeClicked()
            }
        }
    }
}
