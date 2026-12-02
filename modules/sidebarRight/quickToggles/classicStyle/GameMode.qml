import QtQuick
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services

QuickToggleButton {
    id: root
    accessibleName: Translation.tr("Game mode")
    buttonIcon: "gamepad"
    toggled: GameMode.active

    onClicked: {
        GameMode.toggle()
    }

    // Visual indicator when auto-detected
    Rectangle {
        objectName: "gameModeAutoDot"
        visible: opacity > 0
        opacity: (GameMode.active && GameMode.autoDetect && !GameMode.manuallyActivated) ? 1 : 0
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.margins: root.abyssTile ? 6 : 4
        width: root.abyssTile ? 6 : 8
        height: root.abyssTile ? 6 : 8
        radius: height * 0.5
        color: root.toggled
            ? root.effectiveGlyphColor
            : ColorUtils.ensureReadable(
                Appearance.colors.colPrimary,
                root.abyssTile
                    ? root._abyssSurfaceBg
                    : ColorUtils.compositeOver(root.color, Appearance.colors.colLayer1Base),
                4.5
            )
        Behavior on opacity {
            enabled: Appearance.animationsEnabled
            NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }
    }

    StyledToolTip {
        text: GameMode.active 
            ? Translation.tr("Game mode") + " (" + Translation.tr("active") + ")"
            : Translation.tr("Game mode")
    }
}
