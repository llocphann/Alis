import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets

Loader {
    id: root
    property bool vertical: false
    property color color: Appearance.colors.colOnSurfaceVariant
    readonly property bool _rotatedAxes: Math.abs(Math.round(root.rotation) % 180) === 90
    active: KeyboardIndicators.hasPanelIndicators
    visible: active
    Layout.preferredWidth: active && item ? (root._rotatedAxes ? item.implicitHeight : item.implicitWidth) : 0
    Layout.preferredHeight: active && item ? (root._rotatedAxes ? item.implicitWidth : item.implicitHeight) : 0

    sourceComponent: Item {
        implicitWidth: root.vertical ? indicatorColumn.implicitWidth : indicatorRow.implicitWidth
        implicitHeight: root.vertical ? indicatorColumn.implicitHeight : indicatorRow.implicitHeight

        Row {
            id: indicatorRow
            visible: !root.vertical
            anchors.centerIn: parent
            spacing: Appearance.sizes.spacingSmall * Appearance.sizes.barModuleScale

            MaterialSymbol {
                opacity: KeyboardIndicators.capsLockVisible ? 1 : 0
                visible: opacity > 0
                text: KeyboardIndicators.capsMaterialIcon
                iconSize: Math.round(Appearance.font.pixelSize.larger * Appearance.sizes.barModuleScale)
                fill: 1
                color: root.color
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }
            }

            MaterialSymbol {
                opacity: KeyboardIndicators.touchpadVisible ? 1 : 0
                visible: opacity > 0
                text: KeyboardIndicators.touchpadMaterialIcon
                iconSize: Math.round(Appearance.font.pixelSize.larger * Appearance.sizes.barModuleScale)
                fill: 0
                color: root.color

                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }
            }

            MaterialSymbol {
                opacity: KeyboardIndicators.numLockVisible ? 1 : 0
                visible: opacity > 0
                text: KeyboardIndicators.numMaterialIcon
                iconSize: Math.round(Appearance.font.pixelSize.larger * Appearance.sizes.barModuleScale)
                fill: 1
                color: root.color
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }
            }

            StyledText {
                opacity: KeyboardIndicators.layoutVisible ? 1 : 0
                visible: opacity > 0
                horizontalAlignment: Text.AlignHCenter
                text: KeyboardIndicators.currentLayoutCodeInline
                font.pixelSize: Math.round(Appearance.font.pixelSize.small * Appearance.sizes.barModuleScale)
                color: root.color
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }
            }
        }

        Column {
            id: indicatorColumn
            visible: root.vertical
            anchors.centerIn: parent
            spacing: Appearance.sizes.spacingSmall * Appearance.sizes.barModuleScale / 2

            MaterialSymbol {
                opacity: KeyboardIndicators.capsLockVisible ? 1 : 0
                visible: opacity > 0
                anchors.horizontalCenter: parent.horizontalCenter
                text: KeyboardIndicators.capsMaterialIcon
                iconSize: Math.round(Appearance.font.pixelSize.larger * Appearance.sizes.barModuleScale)
                fill: 1
                color: root.color
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }
            }

            MaterialSymbol {
                opacity: KeyboardIndicators.touchpadVisible ? 1 : 0
                visible: opacity > 0
                anchors.horizontalCenter: parent.horizontalCenter
                text: KeyboardIndicators.touchpadMaterialIcon
                iconSize: Math.round(Appearance.font.pixelSize.larger * Appearance.sizes.barModuleScale)
                fill: 0
                color: root.color

                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }
            }

            MaterialSymbol {
                opacity: KeyboardIndicators.numLockVisible ? 1 : 0
                visible: opacity > 0
                anchors.horizontalCenter: parent.horizontalCenter
                text: KeyboardIndicators.numMaterialIcon
                iconSize: Math.round(Appearance.font.pixelSize.larger * Appearance.sizes.barModuleScale)
                fill: 1
                color: root.color
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }
            }

            StyledText {
                opacity: KeyboardIndicators.layoutVisible ? 1 : 0
                visible: opacity > 0
                anchors.horizontalCenter: parent.horizontalCenter
                horizontalAlignment: Text.AlignHCenter
                text: KeyboardIndicators.currentLayoutCodeMultiline
                font.pixelSize: text.includes("\n") ? Appearance.font.pixelSize.smallie : Appearance.font.pixelSize.small
                color: root.color
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }
            }
        }
    }
}
