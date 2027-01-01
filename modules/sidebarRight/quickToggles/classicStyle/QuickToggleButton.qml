import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Layouts

GroupButton {
    id: button
    property string buttonIcon
    property string customIconSource: ""
    property string accessibleName: ""
    property bool abyssTile: false
    property string tileLabel: ""
    Accessible.name: button.accessibleName.length > 0
        ? button.accessibleName
        : (button.tileLabel.length > 0 ? button.tileLabel : button.buttonIcon.replace(/_/g, " "))
    Accessible.checkable: true
    Accessible.checked: button.toggled
    baseWidth: button.abyssTile ? 64 : 40
    baseHeight: button.abyssTile ? 52 : 40
    clickedWidth: button.abyssTile ? baseWidth : (baseWidth + 20)
    bounce: !button.abyssTile
    enableImplicitWidthAnimation: !button.abyssTile
    enableImplicitHeightAnimation: !button.abyssTile
    padding: button.abyssTile ? 0 : 6
    leftPadding: button.abyssTile ? 0 : padding
    rightPadding: button.abyssTile ? 0 : padding
    topPadding: button.abyssTile ? 0 : padding
    bottomPadding: button.abyssTile ? 0 : padding
    toggled: false
    // A standalone square control: cookie mode reads "on" as a six-lobed face
    // instead of a filled circle.
    cookieMorphing: !button.abyssTile

    readonly property color _tileBase: ColorUtils.applyAlpha(
        Qt.color(Appearance.colors.colLayer1Base).valid
            ? Appearance.colors.colLayer1Base
            : Appearance.colors.colLayer0Base,
        1.0
    )
    readonly property real _tonalDir: Qt.color(button._tileBase).hslLightness > 0.86 ? -1 : 1
    // Flat solid stepped tonal progression anchored on Layer 1 (matching DashCard & QuickSliders)
    readonly property color _abyssIdleBg: button._tileBase
    readonly property color _abyssHoverBg: ColorUtils.applyAlpha(
        ColorUtils.tonalStep(button._tileBase, button._tonalDir * 0.022, 1.05),
        1.0
    )
    readonly property color _abyssActiveBg: ColorUtils.applyAlpha(
        ColorUtils.tonalStep(button._tileBase, button._tonalDir * 0.044, 1.09),
        1.0
    )

    scale: (button.abyssTile && button.down) ? 0.96 : 1.0
    Behavior on scale {
        enabled: button.abyssTile && Appearance.animationsEnabled
        NumberAnimation {
            duration: Appearance.animation.elementMoveFast.duration
            easing.type: Easing.OutCubic
        }
    }

    // Abyss Panel Style surfaces are borderless solid tonal layers.
    selectionOutlineWidth: 0
    selectionOutlineColor: "transparent"

    buttonRadius: button.abyssTile ? 14
        : Appearance.regaliaEverywhere ? Appearance.regalia.controlRadius
        : Appearance.zzzEverywhere ? Appearance.zzz.controlRadius
        : Appearance.angelEverywhere ? Appearance.angel.roundingSmall
        : Appearance.alisEverywhere ? Appearance.alis.roundingSmall
        : ((altAction && toggled) ? Appearance?.rounding.normal : Math.min(baseHeight, baseWidth) / 2)
    buttonRadiusPressed: button.abyssTile ? 11
        : Appearance.regaliaEverywhere ? Appearance.regalia.controlRadius
        : Appearance.zzzEverywhere ? Appearance.zzz.cornerRadius
        : Appearance.angelEverywhere ? Appearance.angel.roundingSmall
        : Appearance.alisEverywhere ? Appearance.alis.roundingSmall : Appearance?.rounding?.small
    // ZZZ: the visible surface is the chamfered ZzzPlate below; hold the GroupButton
    // rounded rect transparent.
    colBackground: button.abyssTile ? button._abyssIdleBg
        : Appearance.regaliaEverywhere ? Appearance.regalia.controlPlate
        : Appearance.zzzEverywhere ? "transparent"
        : Appearance.angelEverywhere ? Appearance.angel.colGlassCard
        : Appearance.alisEverywhere ? Appearance.alis.colLayer2
        : Appearance.auroraEverywhere ? "transparent" : Appearance.colors.colLayer2
    colBackgroundHover: button.abyssTile ? button._abyssHoverBg
        : Appearance.regaliaEverywhere ? Appearance.regalia.controlPlateHover
        : Appearance.zzzEverywhere ? "transparent"
        : Appearance.angelEverywhere ? Appearance.angel.colGlassCardHover
        : Appearance.alisEverywhere ? Appearance.alis.colLayer2Hover
        : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurfaceHover : Appearance.colors.colLayer2Hover
    colBackgroundActive: button.abyssTile ? button._abyssActiveBg : Appearance.colors.colLayer1Active
    readonly property color _abyssToggledBg: ColorUtils.ensureContrastSurface(
        Appearance.colors.colPrimaryContainer,
        Appearance.m3colors?.darkmode ?? true,
        5.15
    )
    readonly property color _abyssToggledHoverBg: ColorUtils.ensureContrastSurface(
        Appearance.colors.colPrimaryContainerHover,
        Appearance.m3colors?.darkmode ?? true,
        5.15
    )
    readonly property color _abyssToggledActiveBg: ColorUtils.ensureContrastSurface(
        Appearance.colors.colPrimaryContainerActive,
        Appearance.m3colors?.darkmode ?? true,
        5.15
    )

    colBackgroundToggled: button.abyssTile ? button._abyssToggledBg
        : Appearance.regaliaEverywhere ? Appearance.regalia.primaryPlate
        : Appearance.zzzEverywhere ? "transparent"
        : Appearance.angelEverywhere ? ColorUtils.transparentize(Appearance.angel.colPrimary, 0.45)
        : Appearance.alisEverywhere ? Appearance.alis.colPrimaryContainer : button._abyssToggledBg
    colBackgroundToggledHover: button.abyssTile ? button._abyssToggledHoverBg
        : Appearance.regaliaEverywhere ? Appearance.regalia.primaryPlateHover
        : Appearance.zzzEverywhere ? "transparent"
        : Appearance.angelEverywhere ? ColorUtils.transparentize(Appearance.angel.colPrimaryHover, 0.35)
        : Appearance.alisEverywhere ? Appearance.alis.colPrimaryContainerHover : button._abyssToggledHoverBg
    colBackgroundToggledActive: button.abyssTile ? button._abyssToggledActiveBg : button._abyssToggledActiveBg

    readonly property color _abyssSurfaceBg: button.toggled
        ? (button.down ? button.colBackgroundToggledActive
            : button.hovered ? button.colBackgroundToggledHover : button.colBackgroundToggled)
        : (button.down ? button._abyssActiveBg
            : button.hovered ? button._abyssHoverBg : button._abyssIdleBg)
    readonly property color _classicSurfaceBg: ColorUtils.compositeOver(button.color, Appearance.colors.colLayer1Base)

    readonly property color effectiveGlyphColor: button.abyssTile
        ? (button.toggled
            ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, button._abyssSurfaceBg, 5.0)
            : (button.hovered
                ? ColorUtils.ensureReadable(Appearance.colors.colPrimary, button._abyssSurfaceBg, 5.0)
                : ColorUtils.ensureReadable(Appearance.colors.colOnSurface, button._abyssSurfaceBg, 5.0)))
        : Appearance.regaliaEverywhere
        ? (button.toggled ? Appearance.regalia.primaryPlateInk
            : button.hovered ? Appearance.regalia.onColor : Appearance.regalia.onMuted)
        : Appearance.zzzEverywhere
        ? (button.toggled ? Appearance.zzz.accent : button.hovered ? Appearance.zzz.ink : Appearance.zzz.inkMuted)
        : Appearance.angelEverywhere
        ? (button.toggled ? Appearance.angel.colOnPrimary : Appearance.angel.colText)
        : Appearance.alisEverywhere
        ? (button.toggled ? Appearance.alis.colOnPrimaryContainer : Appearance.alis.colText)
        : (button.toggled
            ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, button._classicSurfaceBg, 5.0)
            : ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, button._classicSurfaceBg, 5.0))

    readonly property color effectiveLabelColor: button.abyssTile
        ? (button.toggled
            ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, button._abyssSurfaceBg, 5.0)
            : ColorUtils.ensureReadable(
                ColorUtils.mix(Appearance.colors.colOnSurface, button._abyssSurfaceBg, 0.88),
                button._abyssSurfaceBg,
                5.0
            ))
        : button.effectiveGlyphColor

    contentItem: Item {
        // ZZZ console key: a real chamfered plate (geometry, not a sticker). The
        // fill carries the active state; a subtle hairline frames it when idle.
        ZzzPlate {
            anchors.fill: parent
            visible: !button.abyssTile && Appearance.zzzEverywhere
            chamfer: button.hovered ? Appearance.zzz.cutCorner : Appearance.zzz.cutCorner * 0.65
            fillColor: button.toggled ? Appearance.zzz.chrome
                : button.hovered ? Appearance.zzz.chrome : "transparent"
            strokeColor: button.toggled ? Appearance.zzz.hairlineStrong
                : button.hovered ? Appearance.zzz.hairline : "transparent"
            strokeWidth: 1
        }

        // Subtle right-click affordance indicator on Abyss tiles with altAction
        Rectangle {
            objectName: "abyssToggleAltDot"
            visible: button.abyssTile && Boolean(button.altAction)
            anchors.top: parent.top
            anchors.right: parent.right
            anchors.topMargin: 6
            anchors.rightMargin: 6
            width: 4
            height: 4
            radius: 2
            color: button.toggled
                ? button.effectiveGlyphColor
                : ColorUtils.ensureReadable(Appearance.colors.colPrimary, button._abyssSurfaceBg, 4.5)
            opacity: button.toggled ? 0.72 : 0.55
        }

        ColumnLayout {
            anchors.centerIn: parent
            width: button.abyssTile ? Math.max(0, parent.width - 8) : implicitWidth
            spacing: button.abyssTile && button.tileLabel.length > 0 ? 3 : 0

            Item {
                Layout.alignment: Qt.AlignHCenter
                implicitWidth: 20
                implicitHeight: 20

                MaterialSymbol {
                    anchors.centerIn: parent
                    visible: button.customIconSource.length === 0
                    iconSize: button.abyssTile ? 19 : 20
                    fill: button.toggled ? 1 : 0
                    animateFill: true
                    color: button.effectiveGlyphColor
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: button.buttonIcon

                    Behavior on color {
                        enabled: Appearance.animationsEnabled
                        animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                    }
                }

                Loader {
                    anchors.centerIn: parent
                    active: button.customIconSource.length > 0
                    visible: active
                    width: button.abyssTile ? 17 : 16
                    height: button.abyssTile ? 17 : 16
                    sourceComponent: CustomIcon {
                        source: button.customIconSource
                        width: button.abyssTile ? 17 : 16
                        height: button.abyssTile ? 17 : 16
                        colorize: true
                        color: button.effectiveGlyphColor

                        Behavior on color {
                            enabled: Appearance.animationsEnabled
                            animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                        }
                    }
                }
            }

            StyledText {
                objectName: "abyssToggleTileLabel"
                visible: button.abyssTile && button.tileLabel.length > 0
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignHCenter
                text: button.tileLabel
                font.pixelSize: Appearance.font.pixelSize.smallest
                font.weight: button.toggled ? Font.DemiBold : Font.Medium
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                color: button.effectiveLabelColor
                opacity: 1.0

                Behavior on color {
                    enabled: Appearance.animationsEnabled
                    ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }
            }
        }
    }
}
