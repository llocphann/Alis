import QtQuick
import QtQuick.Controls
import qs.modules.common
import qs.modules.common.functions

ScrollBar {
    id: root

    readonly property bool isHorizontal: orientation === Qt.Horizontal

    policy: ScrollBar.AsNeeded
    topPadding: isHorizontal ? 0 : Appearance.rounding.normal
    bottomPadding: isHorizontal ? 0 : Appearance.rounding.normal
    leftPadding: isHorizontal ? Appearance.rounding.normal : 0
    rightPadding: isHorizontal ? Appearance.rounding.normal : 0

    contentItem: Rectangle {
        implicitWidth: root.isHorizontal ? 100 : 4
        implicitHeight: root.isHorizontal ? 4 : 100
        radius: (root.isHorizontal ? height : width) / 2
        color: Appearance.colors.colOnSurfaceVariant
        
        opacity: root.policy === ScrollBar.AlwaysOn || (root.active && root.size < 1.0) ? 0.5 : 0
        Behavior on opacity {
            NumberAnimation {
                duration: 350
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }
    }
}
