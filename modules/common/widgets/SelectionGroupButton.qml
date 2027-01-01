import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

GroupButton {
    id: root
    Accessible.checkable: true
    Accessible.checked: root.toggled
    property bool abyssTaskNavigation: false
    horizontalPadding: root.abyssTaskNavigation ? 14 * Appearance.fontSizeScale : 11
    verticalPadding: root.abyssTaskNavigation ? 9 * Appearance.fontSizeScale : 6
    baseHeight: Math.max(contentItem.implicitHeight + verticalPadding * 2,
        root.abyssTaskNavigation ? SettingsMaterialPreset.taskTabHeight : 0)
    bounce: false
    property bool useAbyssPillShape: true
    waveFace: !root.abyssTaskNavigation && root.useAbyssPillShape && Config.options?.panelFamily === "abyss"
    property string buttonIcon
    property real customIconSize: -1
    property real customIconSpacing: -1
    // Opt-in high contrast for compact category tabs on dense Settings pages.
    property bool highContrastSelection: false
    property bool dimmed: false
    readonly property bool _visualDisabled: !root.enabled || root.dimmed
    selectionOutlineWidth: root.abyssTaskNavigation && root.visualFocus ? 1
        : root.highContrastSelection && root.toggled ? 2 : 0
    selectionOutlineColor: root.abyssTaskNavigation
        ? SettingsMaterialPreset.taskTabFocusColor
        : (root._visualDisabled ? Appearance.colors.colOutlineVariant : Appearance.colors.colPrimary)
    colBackgroundToggled: root.abyssTaskNavigation
        ? SettingsMaterialPreset.taskTabSelectedColor
        : Appearance.colors.colPrimaryContainer
    colBackgroundToggledHover: root.abyssTaskNavigation
        ? ColorUtils.mix(SettingsMaterialPreset.taskTabSelectedColor, SettingsMaterialPreset.taskTabHoverColor, .88)
        : Appearance.colors.colPrimaryContainerHover
    colBackgroundToggledActive: root.abyssTaskNavigation
        ? ColorUtils.mix(SettingsMaterialPreset.taskTabSelectedColor, SettingsMaterialPreset.taskTabPressedColor, .8)
        : Appearance.colors.colPrimaryContainerActive
    property string buttonPreviewKind: ""
    property real maxTextWidth: 180
    // Opt-in only. Most segmented controls keep their centered label; callers
    // such as the TLP category browser can request a tidy left-aligned list
    // without changing alignment shell-wide.
    property bool leftAlignContent: false
    // Opt-in for Planner: keep the source label mounted and reveal its clipped
    // width left-to-right. Collapse retracts the right edge without dropping text.
    property bool revealActiveLabelOnly: false
    // The group coordinates which label expands, independently of the
    // highlighted selection. Keeps rightward selection swaps deterministic.
    property bool selectedLabelExpanded: root.toggled
    readonly property bool labelExpanded: !root.revealActiveLabelOnly
        || root.selectedLabelExpanded
    clip: root.revealActiveLabelOnly
    property bool leftmost: false
    property bool rightmost: false
    property color customBackgroundColor: "transparent"
    property real customButtonRadius: -1
    readonly property bool _hasCustomBg: root.customBackgroundColor.a > 0.001
    readonly property bool showZzzPreview: false
    leftRadius: root.customButtonRadius >= 0
        ? root.customButtonRadius
        : (root.abyssTaskNavigation ? Math.min(height / 2, SettingsMaterialPreset.taskTabRadius) : ((root.useAbyssPillShape && Config.options?.panelFamily === "abyss") || toggled || leftmost)
            ? (height / 2) : Appearance.rounding.unsharpenmore)
    rightRadius: root.customButtonRadius >= 0
        ? root.customButtonRadius
        : (root.abyssTaskNavigation ? Math.min(height / 2, SettingsMaterialPreset.taskTabRadius) : ((root.useAbyssPillShape && Config.options?.panelFamily === "abyss") || toggled || rightmost)
            ? (height / 2) : Appearance.rounding.unsharpenmore)
    Behavior on leftRadius {
        enabled: Appearance.animationsEnabled
        animation: NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve }
    }
    Behavior on rightRadius {
        enabled: Appearance.animationsEnabled
        animation: NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve }
    }
    colBackground: root.abyssTaskNavigation ? "transparent"
        : root._hasCustomBg ? root.customBackgroundColor
        : root.useAbyssPillShape && Config.options?.panelFamily === "abyss"
        ? Qt.alpha(Appearance.colors.colPrimary,.1) : Appearance.colors.colLayer2
    colBackgroundHover: root.abyssTaskNavigation ? SettingsMaterialPreset.taskTabHoverColor
        : root._hasCustomBg ? ColorUtils.mix(root.customBackgroundColor, Appearance.colors.colOnSurface, 0.90)
        : root.useAbyssPillShape && Config.options?.panelFamily === "abyss"
        ? Qt.alpha(Appearance.colors.colPrimary,.18) : Appearance.colors.colLayer2Hover
    colBackgroundActive: root.abyssTaskNavigation ? SettingsMaterialPreset.taskTabPressedColor
        : root._hasCustomBg ? ColorUtils.mix(root.customBackgroundColor, Appearance.colors.colOnSurface, 0.82)
        : root.useAbyssPillShape && Config.options?.panelFamily === "abyss"
        ? Qt.alpha(Appearance.colors.colPrimary,.26) : Appearance.colors.colLayer2Active

    readonly property color _unselectedInk: root._hasCustomBg
        ? ColorUtils.ensureReadable(
            Appearance.colors.colOnSurface,
            ColorUtils.compositeOver(root.customBackgroundColor, Appearance.colors.colLayer1Base),
            5.0
        )
        : (root.useAbyssPillShape && Config.options?.panelFamily === "abyss")
        ? ColorUtils.ensureReadable(
            Appearance.colors.colOnLayer1,
            ColorUtils.mix(Appearance.colors.colPrimary, Appearance.colors.colLayer1Base, 0.14),
            5.0
        )
        : ColorUtils.ensureReadable(Appearance.colors.colOnLayer2, Appearance.colors.colLayer2, 5.0)
    readonly property color _disabledSelectedFill: root.abyssTaskNavigation
        ? Appearance.colors.colLayer2Base
        : Appearance.colors.colSecondaryContainer
    readonly property color _disabledUnselectedFill: root.abyssTaskNavigation
        ? "transparent"
        : ColorUtils.mix(Appearance.colors.colLayer2Base, Appearance.colors.colLayer1Base, 0.45)
    readonly property color _disabledSelectedInk: ColorUtils.ensureReadable(
        Appearance.colors.colOnLayer1,
        root._disabledSelectedFill,
        5.0
    )
    readonly property color _disabledUnselectedInk: ColorUtils.ensureReadable(
        Appearance.colors.colSubtext,
        root.abyssTaskNavigation ? SettingsMaterialPreset.taskRailBase : root._disabledUnselectedFill,
        5.0
    )
    readonly property color _foregroundInk: root._visualDisabled
        ? (root.toggled ? root._disabledSelectedInk : root._disabledUnselectedInk)
        : root.abyssTaskNavigation
            ? (root.toggled ? SettingsMaterialPreset.taskTabSelectedInk : SettingsMaterialPreset.taskTabInk)
            : root.toggled
                ? ColorUtils.ensureReadable(
                    Appearance.colors.colOnPrimaryContainer,
                    ColorUtils.compositeOver(
                        root.color.a > 0.01 ? root.color : Appearance.colors.colPrimaryContainer,
                        Appearance.colors.colLayer1Base
                    ),
                    5.0
                )
                : root._unselectedInk
    color: root._visualDisabled
        ? (root.toggled ? root._disabledSelectedFill : root._disabledUnselectedFill)
        : (root.toggled
            ? (root.down ? root.colBackgroundToggledActive
                : root.hovered ? root.colBackgroundToggledHover
                : root.colBackgroundToggled)
            : (root.down ? root.colBackgroundActive
                : root.hovered ? root.colBackgroundHover
                : root.colBackground))

    contentItem: Item {
        implicitWidth: innerRow.implicitWidth
        implicitHeight: innerRow.implicitHeight
        clip: root.revealActiveLabelOnly

        RowLayout {
            id: innerRow
            anchors.verticalCenter: parent.verticalCenter
            anchors.left: (root.leftAlignContent || root.revealActiveLabelOnly) ? parent.left : undefined
            anchors.horizontalCenter: (!root.leftAlignContent && !root.revealActiveLabelOnly) ? parent.horizontalCenter : undefined
            // Keep the icon fixed at the leading edge while the clipped text
            // viewport slides open from left to right (and retracts from the right).
            spacing: root.buttonIcon?.length > 0 && root.buttonText?.length > 0
                && root.labelExpanded ? (root.customIconSpacing >= 0 ? root.customIconSpacing : 6) : 0

            Behavior on spacing {
                enabled: Appearance.animationsEnabled && root.enableImplicitWidthAnimation
                NumberAnimation { duration: 160; easing.type: Easing.InOutCubic }
            }

            Item {
                id: iconReveal
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: root.buttonIcon?.length > 0 ? materialSymbol.implicitWidth : 0
                implicitHeight: materialSymbol.implicitHeight
                opacity: root.buttonIcon?.length > 0 ? 1 : 0
                visible: opacity > 0
                clip: true

                Behavior on implicitWidth {
                    enabled: Appearance.animationsEnabled && root.enableImplicitWidthAnimation
                    animation: NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve }
                }
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled && root.enableImplicitWidthAnimation
                    animation: NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
                }

                MaterialSymbol {
                    id: materialSymbol
                    anchors.centerIn: parent
                    verticalAlignment: Text.AlignVCenter
                    text: root.buttonIcon
                    iconSize: root.customIconSize > 0 ? root.customIconSize : Appearance.font.pixelSize.normal
                    color: root._foregroundInk
                }
            }

            Item {
                Layout.alignment: Qt.AlignVCenter
                Layout.minimumWidth: 0
                implicitWidth: root.buttonText?.length > 0 && root.labelExpanded
                    ? Math.min(Math.ceil(naturalTextMetrics.implicitWidth) + 2, root.maxTextWidth) : 0
                implicitHeight: Math.ceil(naturalTextMetrics.implicitHeight)
                // Do not unmount or fade a label during selection changes: fading
                // and visible:opacity>0 could drop the text on rapid toggles.
                visible: root.buttonText?.length > 0
                clip: true

                Behavior on implicitWidth {
                    enabled: Appearance.animationsEnabled && root.revealActiveLabelOnly && root.enableImplicitWidthAnimation
                    NumberAnimation { duration: 190; easing.type: Easing.InOutCubic }
                }
                Text {
                    id: naturalTextMetrics
                    visible: false
                    renderType: textItem.renderType
                    font.family: textItem.font.family
                    font.pixelSize: textItem.font.pixelSize
                    font.weight: textItem.font.weight
                    font.variableAxes: textItem.font.variableAxes
                    font.letterSpacing: textItem.font.letterSpacing
                    text: root.buttonText || "Abc"
                }

                StyledText {
                    id: textItem
                    // The glyphs remain at full natural width behind a clipping
                    // viewport. Animating the viewport edge reveals left->right
                    // and collapses right->left without intermediate ellipses.
                    x: 0
                    y: 0
                    width: root.revealActiveLabelOnly
                        ? Math.min(implicitWidth, root.maxTextWidth) : parent.width
                    height: parent.height
                    horizontalAlignment: root.revealActiveLabelOnly || root.leftAlignContent || textItem._marqueeOverflow
                        ? Text.AlignLeft : Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    marquee: !root.revealActiveLabelOnly
                    elide: Text.ElideNone
                    maximumLineCount: 1
                    color: root._foregroundInk
                    font.weight: root.highContrastSelection && root.toggled
                        ? Font.DemiBold : Font.Normal
                    text: root.buttonText
                }
            }
        }
    }
}
