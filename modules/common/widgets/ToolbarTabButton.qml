import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

RippleButton {
    id: root
    required property string materialSymbol
    required property bool current
    Accessible.checkable: true
    Accessible.checked: root.current
    property bool showLabel: true
    property real tabHeight: 40
    property real iconSize: 22
    property real labelPixelSize: Appearance.font.pixelSize.normal
    property real maxLabelWidth: -1
    horizontalPadding: 10

    implicitHeight: root.tabHeight
    readonly property real _iconOnlyImplicitWidth: icon.implicitWidth + horizontalPadding * 2
    implicitWidth: contentRow.implicitWidth + horizontalPadding * 2
    buttonRadius: height / 2

    // Material is the only shell-wide Global Theme. Keep the existing terminal
    // Material interaction path without retaining unreachable style faces.
    cookieMorphing: false
    toggled: root.current
    colBackgroundToggled: "transparent"
    colBackgroundToggledHover: ColorUtils.transparentize(Appearance.colors.colOnSecondaryContainer, 0.92)

    colBackground: "transparent"
    colBackgroundHover: current ? ColorUtils.transparentize(Appearance.colors.colOnSecondaryContainer, 0.92)
        : ColorUtils.transparentize(Appearance.colors.colOnSurface, 0.95)
    colRipple: current ? Appearance.colors.colSecondaryContainerActive
        : ColorUtils.transparentize(Appearance.colors.colOnSurface, 0.95)

    contentItem: Item {
        implicitWidth: contentRow.implicitWidth
        implicitHeight: contentRow.implicitHeight

        Row {
            id: contentRow
            anchors.centerIn: parent
            spacing: root.showLabel ? 6 : 0

            Behavior on spacing {
                enabled: Appearance.animationsEnabled
                animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
            }

            MaterialSymbol {
                id: icon
                anchors.verticalCenter: parent.verticalCenter
                iconSize: root.iconSize
                text: root.materialSymbol

                color: root.current ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurface
            }
            Item {
                id: labelReveal
                anchors.verticalCenter: parent.verticalCenter
                readonly property real targetLabelWidth: root.maxLabelWidth >= 0
                    ? Math.min(labelText.implicitWidth, root.maxLabelWidth)
                    : labelText.implicitWidth
                property real _animatedRevealWidth: root.showLabel ? targetLabelWidth : 0
                Behavior on _animatedRevealWidth {
                    enabled: Appearance.animationsEnabled
                    animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }
                width: root.maxLabelWidth >= 0
                    ? Math.min(root.maxLabelWidth, Math.max(0, _animatedRevealWidth))
                    : Math.max(0, _animatedRevealWidth)
                implicitWidth: width
                implicitHeight: labelText.implicitHeight
                opacity: root.showLabel ? 1 : 0
                visible: width > 0.5 || opacity > 0
                clip: true

                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }

                StyledText {
                    id: labelText
                    anchors.left: parent.left
                    anchors.verticalCenter: parent.verticalCenter
                    width: parent.width
                    elide: (root.maxLabelWidth >= 0 && labelText.implicitWidth > root.maxLabelWidth + 0.5) ? Text.ElideRight : Text.ElideNone
                    verticalAlignment: Text.AlignVCenter
                    text: root.text
                    font.family: Appearance.font.family.main
                    font.pixelSize: root.labelPixelSize
                    font.weight: root.current ? Font.Medium : Font.Normal
                    color: root.current ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurface
                }
            }
        }
    }
}
