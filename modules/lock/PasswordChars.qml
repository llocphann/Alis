pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import Quickshell

StyledFlickable {
    id: root
    required property int length
    property color charColor: Appearance.colors.colOnLayer1
    property color accentColor: Appearance.colors.colPrimary
    clip: true
    contentWidth: dotsRow.implicitWidth + 8
    contentX: Math.max(contentWidth - width, 0)
    Behavior on contentX {
        enabled: Appearance.animationsEnabled
        animation: NumberAnimation { duration: Appearance.animation.elementMoveEnter.duration; easing.type: Appearance.animation.elementMoveEnter.type; easing.bezierCurve: Appearance.animation.elementMoveEnter.bezierCurve }
    }
    Row {
        id: dotsRow
        anchors {
            left: parent.left
            verticalCenter: parent.verticalCenter
            leftMargin: 4
        }
        spacing: 10
        Repeater {
            model: ScriptModel {
                values: Array(root.length)
            }
            delegate: Item {
                id: charItem
                required property int index
                implicitWidth: 10
                implicitHeight: 10
                Rectangle {
                    id: passwordDot
                    anchors.centerIn: parent
                    // Animate on appearance while keeping final color reactively bound to root.charColor
                    property real _accentMix: Appearance.animationsEnabled ? 1.0 : 0.0
                    property real dotSize: Appearance.animationsEnabled ? 0 : 10
                    width: dotSize
                    height: dotSize
                    radius: width / 2
                    antialiasing: true
                    color: ColorUtils.mix(root.accentColor, root.charColor, passwordDot._accentMix)
                    opacity: Appearance.animationsEnabled ? 0 : 1
                    scale: Appearance.animationsEnabled ? 0.5 : 1
                    Component.onCompleted: {
                        if (Appearance.animationsEnabled)
                            appearAnim.start();
                    }
                    ParallelAnimation {
                        id: appearAnim
                        NumberAnimation {
                            target: passwordDot
                            properties: "opacity"
                            to: 1
                            duration: 50
                            easing.type: Appearance.animation.elementMoveFast.type
                            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                        }
                        NumberAnimation {
                            target: passwordDot
                            properties: "scale"
                            to: 1
                            duration: 180
                            easing.type: Appearance.animation.elementMoveFast.type
                            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                        }
                        NumberAnimation {
                            target: passwordDot
                            properties: "dotSize"
                            to: 10
                            duration: 180
                            easing.type: Appearance.animation.elementMoveFast.type
                            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                        }
                        NumberAnimation {
                            target: passwordDot
                            properties: "_accentMix"
                            from: 1.0
                            to: 0.0
                            duration: 1000
                            easing.type: Appearance.animation.elementMoveFast.type
                            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                        }
                    }
                }
            }
        }
    }
}
