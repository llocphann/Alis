import qs.services
import qs.modules.common
import qs.modules.common.functions
import QtQuick
import QtQuick.Layouts

RippleButton { // Expand button
    id: root
    required property int count
    required property bool expanded
    property bool compactModern: false
    property real fontSize: Appearance?.font.pixelSize.small ?? 12
    property real iconSize: Appearance?.font.pixelSize.normal ?? 16
    buttonText: root.expanded ? Translation.tr("Collapse notifications") : Translation.tr("Expand notifications")
    Accessible.description: Translation.tr("%1 notifications").arg(root.count)
    implicitHeight: root.compactModern ? 26 : (fontSize + 4 * 2)
    implicitWidth: root.compactModern
        ? (root.count > 1 ? Math.max(26, contentItem.implicitWidth + 10) : 26)
        : Math.max(contentItem.implicitWidth + 5 * 2, 30)
    Layout.alignment: Qt.AlignVCenter
    Layout.fillHeight: false

    buttonRadius: Appearance.rounding.full
    colBackground: root.compactModern
        ? (root.expanded ? Appearance.colors.colPrimaryContainer : Appearance.colors.colLayer3)
        : ColorUtils.mix(Appearance.colors.colLayer2, Appearance.colors.colLayer2Hover, 0.5)
    colBackgroundHover: root.compactModern
        ? (root.expanded ? Appearance.colors.colPrimaryContainerHover : Appearance.colors.colSecondaryContainerHover)
        : Appearance.colors.colLayer2Hover
    colRipple: root.compactModern
        ? (root.expanded ? Appearance.colors.colPrimaryContainerActive : Appearance.colors.colSecondaryContainerActive)
        : Appearance.colors.colLayer2Active

    contentItem: Item {
        anchors.centerIn: parent
        implicitWidth: contentRow.implicitWidth
        RowLayout {
            id: contentRow
            anchors.centerIn: parent
            spacing: 2
            StyledText {
                Layout.leftMargin: root.compactModern ? 2 : 4
                visible: root.count > 1 && !root.compactModern
                text: root.count
                font.pixelSize: root.fontSize
                color: Appearance.colors.colOnLayer2
            }
            MaterialSymbol {
                text: "keyboard_arrow_down"
                iconSize: root.compactModern ? 16 : root.iconSize
                color: root.compactModern && root.expanded
                    ? Appearance.colors.colOnPrimaryContainer
                    : Appearance.colors.colOnLayer2
                rotation: expanded ? 180 : 0
                Behavior on rotation {
                    animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }
            }
        }
    }
}
