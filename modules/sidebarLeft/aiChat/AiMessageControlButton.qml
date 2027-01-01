import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services
import QtQuick

GroupButton {
    id: button
    property string buttonIcon
    property bool activated: false
    toggled: activated
    baseWidth: height
    colBackgroundHover: Appearance.angelEverywhere ? Appearance.angel.colGlassCardHover
        : Appearance.alisEverywhere ? Appearance.alis.colLayer2Hover
        : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurfaceHover
        : Appearance.zzzEverywhere ? Appearance.colors.colLayer1Hover : Appearance.colors.colSecondaryContainerHover
    colBackgroundActive: Appearance.angelEverywhere ? Appearance.angel.colGlassCardActive
        : Appearance.alisEverywhere ? Appearance.alis.colLayer2Active
        : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurfaceActive
        : Appearance.zzzEverywhere ? Appearance.colors.colLayer1Active : Appearance.colors.colSecondaryContainerActive
    colBackgroundToggled: Appearance.alisEverywhere ? Appearance.alis.colPrimaryContainer : Appearance.colors.colPrimaryContainer
    colBackgroundToggledHover: Appearance.alisEverywhere ? Appearance.alis.colPrimaryContainerHover : Appearance.colors.colPrimaryContainerHover
    colBackgroundToggledActive: Appearance.alisEverywhere ? Appearance.alis.colPrimaryContainerActive : Appearance.colors.colPrimaryContainerActive

    contentItem: MaterialSymbol {
        horizontalAlignment: Text.AlignHCenter
        iconSize: Appearance.font.pixelSize.larger
        text: buttonIcon
        color: button.activated
            ? ColorUtils.ensureReadable(
                Appearance.alisEverywhere ? Appearance.alis.colOnPrimaryContainer : Appearance.colors.colOnPrimaryContainer,
                button.colBackgroundToggled,
                5.0
            )
            : button.enabled ? (Appearance.alisEverywhere ? Appearance.alis.colText : Appearance.colors.colOnSurface) :
            (Appearance.alisEverywhere ? Appearance.alis.colTextDisabled : Appearance.colors.colOnLayer1Inactive)

        Behavior on color {
            enabled: Appearance.animationsEnabled
            animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }
    }
}
