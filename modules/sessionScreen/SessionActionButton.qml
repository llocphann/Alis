import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.abyss.looks
import QtQuick
import QtQuick.Layouts

RippleButton {
    id: button

    property string buttonIcon: ""
    property string buttonText: ""
    property string buttonSubtext: ""
    property string hotkey: ""
    property string tone: "primary" // "primary" | "neutral" | "danger"
    property bool compact: false
    property bool selected: false
    property bool keyboardDown: false
    property real size: 120

    readonly property bool _isLight: Qt.color(Appearance.colors.colLayer1Base).hslLightness > 0.55
    readonly property real _tonalDir: _isLight ? -1.0 : 1.0
    readonly property color _baseLayer1: Qt.color(Appearance.colors.colLayer1Base).valid
        ? Appearance.colors.colLayer1Base : Appearance.colors.colLayer0Base
    readonly property color _restBg: button.compact
        ? ColorUtils.tonalStep(_baseLayer1, _tonalDir * 0.024, 1.04)
        : _baseLayer1
    readonly property color _hoverBg: button.tone === "danger"
        ? ColorUtils.mix(Appearance.colors.colError, _restBg, _isLight ? 0.14 : 0.18)
        : ColorUtils.tonalStep(_restBg, _tonalDir * 0.034, 1.05)

    readonly property color _semanticAccent: button.tone === "danger"
        ? Appearance.colors.colError
        : (button.tone === "neutral"
            ? Appearance.colors.colSecondary
            : Appearance.colors.colPrimary)
    readonly property color _semanticOnAccent: button.tone === "danger"
        ? ColorUtils.ensureReadable(Appearance.colors.colOnError, _semanticAccent, 5.0)
        : (button.tone === "neutral"
            ? ColorUtils.ensureReadable(Appearance.colors.colOnSecondary, _semanticAccent, 5.0)
            : ColorUtils.ensureReadable(Appearance.colors.colOnPrimary, _semanticAccent, 5.0))
    readonly property color _selectedBg: button.tone === "danger"
        ? Appearance.colors.colErrorContainer
        : (button.tone === "neutral"
            ? Appearance.colors.colSecondaryContainer
            : Appearance.colors.colPrimaryContainer)
    readonly property color _selectedHoverBg: ColorUtils.tonalStep(_selectedBg, _tonalDir * 0.032, 1.05)
    readonly property color _selectedFg: button.tone === "danger"
        ? ColorUtils.ensureReadable(Appearance.colors.colOnErrorContainer, _selectedBg, 5.0)
        : (button.tone === "neutral"
            ? ColorUtils.ensureReadable(Appearance.colors.colOnSecondaryContainer, _selectedBg, 5.0)
            : ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, _selectedBg, 5.0))

    // Single source of truth: SessionScreen keeps activeActionId and keyboard focus in sync
    // so only one action is ever highlighted at a time.
    readonly property bool _highlighted: button.selected || button.down || button.keyboardDown
    readonly property color _surfaceBg: button._highlighted ? button._selectedBg : button._restBg

    readonly property color _iconBadgeBg: button._highlighted
        ? button._semanticAccent
        : ColorUtils.mix(button._semanticAccent, button._restBg, button._isLight ? 0.13 : 0.17)
    readonly property color _iconColor: button._highlighted
        ? button._semanticOnAccent
        : ColorUtils.ensureReadable(
            button.tone === "neutral" ? Appearance.colors.colOnLayer1 : button._semanticAccent,
            button._iconBadgeBg,
            4.8
        )
    readonly property color colText: button._highlighted
        ? button._selectedFg
        : ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, button._restBg, 5.0)
    readonly property color _colSubtext: button._highlighted
        ? ColorUtils.ensureReadable(Qt.alpha(button._selectedFg, 0.82), button._selectedBg, 4.5)
        : ColorUtils.ensureReadable(Appearance.colors.colSubtext, button._restBg, 4.5)
    readonly property color _hotkeyBg: button._highlighted
        ? ColorUtils.mix(button._semanticAccent, button._selectedBg, button._isLight ? 0.20 : 0.26)
        : ColorUtils.tonalStep(button._restBg, button._tonalDir * 0.042, 1.04)
    readonly property color _hotkeyFg: button._highlighted
        ? ColorUtils.ensureReadable(button._selectedFg, button._hotkeyBg, 5.0)
        : ColorUtils.ensureReadable(Appearance.colors.colSubtext, button._hotkeyBg, 4.5)

    readonly property bool _powerSaver: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
        ? Boolean(AbyssRenderPolicy.powerSaver || AbyssRenderPolicy.fadeOnlyAnimations)
        : Boolean(Appearance.lowPowerMode)

    buttonRadius: button.compact ? 13 : 16
    colBackground: button._highlighted ? button._selectedBg : button._restBg
    colBackgroundHover: button._highlighted ? button._selectedHoverBg : button._hoverBg
    colRipple: Qt.alpha(button._semanticAccent, 0.22)

    Layout.fillWidth: true
    Layout.fillHeight: true
    Layout.minimumWidth: 0
    implicitWidth: button.compact ? 84 : 160
    implicitHeight: button.compact ? 76 : 98

    scale: (!button._powerSaver && Appearance.animationsEnabled && (button.down || button.keyboardDown)) ? 0.975 : 1.0
    Behavior on scale {
        enabled: Appearance.animationsEnabled && !button._powerSaver
        NumberAnimation { duration: 110; easing.type: Easing.OutCubic }
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            keyboardDown = true
            button.clicked()
            event.accepted = true
        }
    }
    Keys.onReleased: event => {
        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter || event.key === Qt.Key_Space) {
            keyboardDown = false
            event.accepted = true
        }
    }

    contentItem: Item {
        anchors.fill: parent

        // Subtle crisp accent rim strictly on the active/selected action
        Rectangle {
            anchors.fill: parent
            radius: button.buttonRadius
            color: "transparent"
            border.width: button._highlighted ? 1.5 : 0
            border.color: Qt.alpha(button._semanticAccent, button._isLight ? 0.72 : 0.65)
            Behavior on border.color {
                enabled: Appearance.animationsEnabled
                ColorAnimation { duration: 150; easing.type: Easing.OutCubic }
            }
        }

        // Full sculptural tile layout (2x2 Quick Session Deck)
        Item {
            anchors.fill: parent
            anchors.margins: 12
            visible: !button.compact

            Rectangle {
                id: tileIconBadge
                anchors.left: parent.left
                anchors.top: parent.top
                width: 36
                height: 36
                radius: 11
                color: button._iconBadgeBg
                Behavior on color {
                    enabled: Appearance.animationsEnabled
                    ColorAnimation { duration: 150; easing.type: Easing.OutCubic }
                }

                MaterialSymbol {
                    anchors.centerIn: parent
                    text: button.buttonIcon
                    iconSize: 20
                    color: button._iconColor
                    horizontalAlignment: Text.AlignHCenter
                }
            }

            Rectangle {
                visible: button.hotkey.length > 0
                anchors.right: parent.right
                anchors.top: parent.top
                width: 22
                height: 22
                radius: 7
                color: button._hotkeyBg

                StyledText {
                    anchors.centerIn: parent
                    text: button.hotkey
                    font.pixelSize: 11
                    font.weight: Font.DemiBold
                    horizontalAlignment: Text.AlignHCenter
                    color: button._hotkeyFg
                }
            }

            Column {
                anchors.left: parent.left
                anchors.right: parent.right
                anchors.bottom: parent.bottom
                spacing: 1

                StyledText {
                    width: parent.width
                    text: button.buttonText
                    font.pixelSize: Appearance.font.pixelSize.normal
                    font.weight: Font.DemiBold
                    color: button.colText
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignLeft
                }

                StyledText {
                    visible: button.buttonSubtext.length > 0
                    width: parent.width
                    text: button.buttonSubtext
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    color: button._colSubtext
                    elide: Text.ElideRight
                    horizontalAlignment: Text.AlignLeft
                }
            }
        }

        // Compact sculptural power capsule layout (Bottom Power Deck — 3 or 4 buttons without crowding)
        Item {
            anchors.fill: parent
            anchors.margins: 6
            visible: button.compact

            Rectangle {
                visible: button.hotkey.length > 0
                anchors.right: parent.right
                anchors.top: parent.top
                width: 17
                height: 17
                radius: 5
                color: button._hotkeyBg

                StyledText {
                    anchors.centerIn: parent
                    text: button.hotkey
                    font.pixelSize: 10
                    font.weight: Font.DemiBold
                    horizontalAlignment: Text.AlignHCenter
                    color: button._hotkeyFg
                }
            }

            Column {
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: 2
                spacing: 5
                width: parent.width - 4

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 28
                    height: 28
                    radius: 9
                    color: button._iconBadgeBg
                    Behavior on color {
                        enabled: Appearance.animationsEnabled
                        ColorAnimation { duration: 150; easing.type: Easing.OutCubic }
                    }

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: button.buttonIcon
                        iconSize: 16
                        color: button._iconColor
                        horizontalAlignment: Text.AlignHCenter
                    }
                }

                StyledText {
                    width: parent.width
                    text: button.buttonText
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.DemiBold
                    color: button.colText
                    horizontalAlignment: Text.AlignHCenter
                    elide: Text.ElideRight
                }
            }
        }
    }

    StyledToolTip {
        text: button.hotkey.length > 0
            ? `${button.buttonText} (${button.hotkey})`
            : button.buttonText
    }
}
