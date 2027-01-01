import QtQuick
import QtQuick.Controls
import qs.modules.common

Slider {
    id: root
    from: 0; to: 1
    property string unit:"%"
    // Editor-only value gutter; other slider consumers keep original metrics.
    property bool editorCompact:false
    property real displayScale:unit === "%" ? 100 : 1
    stepSize:unit === "%" ? .01 : 1
    snapMode: stepSize > 0 ? Slider.SnapAlways : Slider.NoSnap
    readonly property string valueText: unit.length > 0 ? (Math.round(value*displayScale)+" "+unit) : String(Math.round(value*displayScale))
    readonly property color sliderInk: Appearance.m3colors.darkmode
        ? AbyssStyle.textColor : "#000000"
    readonly property color sliderMutedInk: Appearance.m3colors.darkmode
        ? AbyssStyle.textColorMuted : "#1a1a1a"
    leftPadding: 0
    rightPadding: root.editorCompact
        ? Math.max(52 * Appearance.fontSizeScale, Math.ceil(valueLabel.implicitWidth) + 12 * Appearance.fontSizeScale)
        : Math.max(52, Math.ceil(valueLabel.implicitWidth) + 10)
    implicitHeight: editorCompact ? 30*Appearance.fontSizeScale : 32
    background: Rectangle {
        x: root.leftPadding; y: (root.height-height)/2
        width: root.availableWidth; height: 2
        color: Qt.alpha(root.sliderInk,0.16)
        Rectangle { width: root.visualPosition*parent.width; height: 2; color: AbyssStyle.accent }
    }
    handle: Rectangle {
        x: root.leftPadding+root.visualPosition*(root.availableWidth-width)
        y: (root.height-height)/2
        width: root.pressed ? 12 : 10; height: width; radius: width/2
        color: AbyssStyle.specular
        Behavior on width {
            enabled: Appearance.animationsEnabled && !Appearance.reducedAnimations
            NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
        }
    }
    AbyssLabel {
        id: valueLabel
        anchors.right: parent.right
        anchors.verticalCenter: parent.verticalCenter
        text: root.valueText
        color: root.sliderMutedInk
        font.pixelSize: root.editorCompact
            ? Appearance.font.pixelSize.smaller
            : Appearance.font.pixelSize.small
        font.family: Appearance.font.family.numbers
        horizontalAlignment: Text.AlignRight
        verticalAlignment: Text.AlignVCenter
    }
}
