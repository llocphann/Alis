import QtQuick
import qs.modules.common
import qs.modules.common.widgets.shapes
import "shapes/material-shapes.js" as MaterialShapes

Item {
    id: root
    enum Shape {
        Circle,
        Square,
        Slanted,
        Arch,
        Fan,
        Arrow,
        SemiCircle,
        Oval,
        Pill,
        Triangle,
        Diamond,
        ClamShell,
        Pentagon,
        Gem,
        Sunny,
        VerySunny,
        Cookie4Sided,
        Cookie6Sided,
        Cookie7Sided,
        Cookie9Sided,
        Cookie12Sided,
        Ghostish,
        Clover4Leaf,
        Clover8Leaf,
        Burst,
        SoftBurst,
        Boom,
        SoftBoom,
        Flower,
        Puffy,
        PuffyDiamond,
        PixelCircle,
        PixelTriangle,
        Bun,
        Heart
    }

    required property var shape
    property double implicitSize: 0
    property color color: Appearance.colors.colPrimary
    property color strokeColor: "transparent"
    property real strokeWidth: 0
    property bool polygonIsNormalized: true
    property bool fitToCanvas: false
    property Animation animation: null

    implicitHeight: implicitSize
    implicitWidth: implicitSize

    readonly property bool _isCircularShape: root.shape === MaterialShape.Shape.Circle
        || root.shape === MaterialShape.Shape.Pill
    // Only pure non-scalloped geometric cutouts fall back to ShapeCanvas.
    // All Material expressive / scalloped / cookie / clover / burst / sunny /
    // flower / ghostish / puffy / bun / pixel shapes map to crisp Abyss
    // rounded-square or circle geometry with zero Canvas overhead.
    readonly property bool _usePolygonShape: root.shape === MaterialShape.Shape.Heart
        || root.shape === MaterialShape.Shape.Diamond
        || root.shape === MaterialShape.Shape.Triangle
        || root.shape === MaterialShape.Shape.Oval
        || root.shape === MaterialShape.Shape.Arch
        || root.shape === MaterialShape.Shape.SemiCircle
        || root.shape === MaterialShape.Shape.Pentagon
    readonly property bool isAbyssRoundedRect: !root._usePolygonShape
    readonly property real effectiveRadius: {
        const minDim = Math.min(root.width, root.height)
        if (minDim <= 0)
            return 0
        if (root._isCircularShape)
            return minDim / 2
        return Math.min(minDim / 2, Math.max(4, Math.round(minDim * 0.28)))
    }
    readonly property var roundedPolygon: {
        if (!root._usePolygonShape)
            return null
        switch (root.shape) {
            case MaterialShape.Shape.Arch: return MaterialShapes.getArch();
            case MaterialShape.Shape.SemiCircle: return MaterialShapes.getSemiCircle();
            case MaterialShape.Shape.Oval: return MaterialShapes.getOval();
            case MaterialShape.Shape.Triangle: return MaterialShapes.getTriangle();
            case MaterialShape.Shape.Diamond: return MaterialShapes.getDiamond();
            case MaterialShape.Shape.Pentagon: return MaterialShapes.getPentagon();
            case MaterialShape.Shape.Heart: return MaterialShapes.getHeart();
            default: return null;
        }
    }

    Rectangle {
        id: abyssFace
        z: -1
        anchors.fill: parent
        visible: !root._usePolygonShape
        color: root.color
        radius: root.effectiveRadius
        border.color: root.strokeColor
        border.width: root.strokeWidth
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
                duration: Appearance.animation.elementMoveFast.duration
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }
    }

    Loader {
        id: polygonLoader
        z: -1
        anchors.fill: parent
        active: root._usePolygonShape
        sourceComponent: ShapeCanvas {
            color: root.color
            strokeColor: root.strokeColor
            strokeWidth: root.strokeWidth
            polygonIsNormalized: root.polygonIsNormalized
            fitToCanvas: root.fitToCanvas
            roundedPolygon: root.roundedPolygon
        }
    }
}
