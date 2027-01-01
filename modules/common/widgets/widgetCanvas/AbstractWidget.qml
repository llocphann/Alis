import QtQuick
import Quickshell
import qs.modules.common

/*
 * Widget to be placed on a WidgetCanvas.
 * Item-based to allow children positioned outside bounds (toolbars) to receive input.
 */
Item {
    id: root

    default property alias contentData: _contentLayer.data
    readonly property alias contentLayer: _contentLayer

    property alias animateXPos: xBehavior.enabled
    property alias animateYPos: yBehavior.enabled
    property bool draggable: true
    property real dragThreshold: 6
    property real dragMinX: -100000
    property real dragMaxX: 100000
    property real dragMinY: -100000
    property real dragMaxY: 100000
    readonly property bool containsPress: _dragArea.pressed
    readonly property bool isDragging: _dragArea.drag.active

    signal pressed()
    signal released()
    signal canceled()

    function center() {
        root.x = (root.parent.width - root.width) / 2
        root.y = (root.parent.height - root.height) / 2
    }

    data: [
        MouseArea {
            id: _dragArea
            anchors.fill: parent
            // When the widget isn't draggable (NotesWidget out of edit mode, locked widgets,
            // etc.), keep this MouseArea passive so children like TextEdit can receive
            // clicks and keyboard focus. Otherwise the drag MouseArea swallows the press and
            // sticky notes / future interactive widgets become un-typeable.
            enabled: root.draggable
            drag.target: root.draggable ? root : undefined
            drag.minimumX: root.dragMinX
            drag.maximumX: Math.max(root.dragMinX, root.dragMaxX)
            drag.minimumY: root.dragMinY
            drag.maximumY: Math.max(root.dragMinY, root.dragMaxY)
            drag.threshold: root.dragThreshold
            cursorShape: (root.draggable && pressed) ? Qt.ClosedHandCursor : root.draggable ? Qt.OpenHandCursor : Qt.ArrowCursor
            onPressed: root.pressed()
            onReleased: root.released()
            onCanceled: root.canceled()
        },
        Item {
            id: _contentLayer
            objectName: "widgetContentLayer"
            anchors.fill: parent
            property bool powerActive: true
            property Item wallpaperSourceItem: null
            property bool wallpaperSourceReady: false
            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation {
                    duration: Appearance.animation.elementMoveFast.duration
                    easing.type: Appearance.animation.elementMoveFast.type
                    easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                }
            }
        }
    ]

    Behavior on x {
        id: xBehavior
        animation: NumberAnimation { duration: Appearance.animation.elementMove.duration; easing.type: Appearance.animation.elementMove.type; easing.bezierCurve: Appearance.animation.elementMove.bezierCurve }
    }
    Behavior on y {
        id: yBehavior
        animation: NumberAnimation { duration: Appearance.animation.elementMove.duration; easing.type: Appearance.animation.elementMove.type; easing.bezierCurve: Appearance.animation.elementMove.bezierCurve }
    }
}
