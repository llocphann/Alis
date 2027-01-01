import qs.modules.common
import qs.modules.common.functions
import QtQuick
import QtQuick.Window
import QtQuick.Shapes
import Qt5Compat.GraphicalEffects

Item {
    id: root

    property int implicitSize: 18
    property int lineWidth: 2
    property real value: 0
    property color colPrimary: Appearance.colors.colOnSecondaryContainer
    property color colSecondary: ColorUtils.transparentize(colPrimary, 0.5)
    property real gapAngle: 360 / 18
    property bool fill: true
    property int fillOverflow: 2
    property bool enableAnimation: true
    property int animationDuration: 800
    property var easingType: Easing.OutCubic
    property bool accountForLightBleeding: true
    default property Item textMask: Item {
        width: implicitSize
        height: implicitSize
        StyledText {
            anchors.centerIn: parent
            text: Math.round(root.value * 100)
            font.pixelSize: Appearance.font.pixelSize.smaller
            font.weight: Font.Medium
        }
    }

    implicitWidth: implicitSize
    implicitHeight: implicitSize

    readonly property real _safeValue: Number.isFinite(value) ? Math.max(0, Math.min(1, value)) : 0
    readonly property real _rawDegree: _safeValue * 360
    // Quantize compact progress arcs (<= 32px) to 1.8° steps (0.5% = ~0.28px arc length)
    // so sub-pixel periodic position ticks do not trigger 48-frame 60 FPS
    // CurveRenderer + OpacityMask FBO repaints when the arc has not visibly moved.
    property real degree: (root.implicitSize <= 32 && _rawDegree > 0 && _rawDegree < 360)
        ? (Math.round(_rawDegree / 1.8) * 1.8)
        : _rawDegree
    property real centerX: root.width / 2
    property real centerY: root.height / 2
    property real arcRadius: root.implicitSize / 2 - root.lineWidth / 2 - (0.5 * root.accountForLightBleeding)
    property real startAngle: -90

    readonly property bool _activelyPresented: root.visible && (root.Window.window?.visible ?? true) && root.width > 0 && root.height > 0

    Behavior on degree {
        enabled: root._activelyPresented && root.enableAnimation
        NumberAnimation {
            duration: root.animationDuration
            easing.type: root.easingType
        }

    }

    Item {
        id: maskHolder
        anchors.fill: parent
        visible: false
        children: root.textMask ? [root.textMask] : []
    }

    // Apply OpacityMask directly as contentItem's layer.effect instead of using a
    // standalone OpacityMask item: in Qt 6 (QGfxSourceProxy), toggling layer.enabled
    // on a separate invisible source Item leaves QGfxSourceProxy bound to a destroyed
    // texture provider, causing the ring and cutout icon to vanish permanently until resize.
    Rectangle {
        id: contentItem
        anchors.fill: parent
        radius: implicitSize / 2
        color: root.colSecondary
        visible: root._activelyPresented
        layer.enabled: root._activelyPresented
        layer.smooth: true
        layer.effect: OpacityMask {
            invert: true
            maskSource: maskHolder
        }

        Shape {
            anchors.fill: parent
            preferredRendererType: Shape.CurveRenderer

            ShapePath {
                id: primaryPath
                pathHints: ShapePath.PathSolid | ShapePath.PathNonIntersecting
                strokeColor: root.colPrimary
                strokeWidth: root.lineWidth
                capStyle: ShapePath.RoundCap
                fillColor: root.colPrimary

                startX: root.centerX
                startY: root.centerY

                PathAngleArc {
                    moveToStart: false
                    centerX: root.centerX
                    centerY: root.centerY
                    radiusX: root.arcRadius
                    radiusY: root.arcRadius
                    startAngle: root.startAngle
                    sweepAngle: root.degree
                }
                PathLine {
                    x: primaryPath.startX
                    y: primaryPath.startY
                }
            }
        }
    }
}
