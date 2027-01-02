pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects

// Qt 6.8 fallback shadow renderer matching the RectangularShadow property surface
// when QtQuick.Effects.RectangularShadow (introduced in Qt 6.9) is unavailable.
Item {
    id: fallback
    property real radius: 0
    property real blur: 8
    property real spread: 0
    property vector2d offset: Qt.vector2d(0.0, 1.0)
    property color color: Qt.rgba(0, 0, 0, 0.45)
    property bool cached: false

    Rectangle {
        id: shadowRect
        x: -fallback.spread
        y: -fallback.spread
        width: fallback.width + fallback.spread * 2
        height: fallback.height + fallback.spread * 2
        radius: fallback.radius
        color: fallback.color
        visible: false
    }

    MultiEffect {
        x: shadowRect.x + fallback.offset.x
        y: shadowRect.y + fallback.offset.y
        width: shadowRect.width
        height: shadowRect.height
        source: shadowRect
        blurEnabled: true
        blur: 1.0
        blurMax: Math.max(2, Math.min(64, Math.round(fallback.blur * 2)))
        autoPaddingEnabled: true
    }
}
