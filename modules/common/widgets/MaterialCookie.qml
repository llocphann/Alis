import QtQuick
import qs.modules.common

// Cohesive Abyss geometric plate preserving the legacy MaterialCookie API.
// Circular for dials/large counts (sides <= 1 or >= 9) and rounded-square for
// compact swatch tokens — zero scalloped Material cookie polygons.
Item {
    id: root
    property int sides: 12
    property int implicitSize: 100
    property color color: Appearance.colors.colPrimary

    implicitWidth: implicitSize
    implicitHeight: implicitSize

    readonly property bool isAbyssRoundedRect: true
    readonly property real effectiveRadius: {
        const minDim = Math.min(root.width, root.height)
        if (minDim <= 0)
            return 0
        if (root.sides <= 1 || root.sides >= 9)
            return minDim / 2
        return Math.min(minDim / 2, Math.max(4, Math.round(minDim * 0.28)))
    }

    Rectangle {
        id: abyssFace
        z: -1
        anchors.fill: parent
        color: root.color
        radius: root.effectiveRadius
        antialiasing: true

        Behavior on color {
            enabled: Appearance.animationsEnabled && root.visible
            ColorAnimation {
                duration: Appearance.animation.elementMoveFast.duration
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }
        Behavior on radius {
            enabled: Appearance.animationsEnabled && root.visible
            NumberAnimation {
                duration: Appearance.animation.elementResize.duration
                easing.type: Appearance.animation.elementResize.type
                easing.bezierCurve: Appearance.animation.elementResize.bezierCurve
            }
        }
    }
}
