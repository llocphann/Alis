pragma ComponentBehavior: Bound

import QtQuick
import qs.modules.common

// Cohesive Abyss geometric plate replacing legacy scalloped cookie polygons.
Rectangle {
    id: root

    property string shape: "pill" // pill | cookie6 | cookie9 | cookie12
    property color strokeColor: "transparent"
    property real strokeWidth: 0
    implicitWidth: 0
    implicitHeight: 0

    color: Appearance.colors.colPrimary
    border.color: root.strokeColor
    border.width: root.strokeWidth
    radius: {
        const minDim = Math.min(width, height)
        if (minDim <= 0)
            return 0
        return root.shape === "pill"
            ? minDim / 2
            : Math.min(minDim / 2, Math.max(4, Math.round(minDim * 0.28)))
    }
    antialiasing: true

    Behavior on color {
        enabled: Appearance.animationsEnabled && root.visible
        ColorAnimation {
            duration: Appearance.animation.elementMoveFast.duration
            easing.type: Appearance.animation.elementMoveFast.type
            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
        }
    }
}
