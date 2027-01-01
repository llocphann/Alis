import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import QtQuick
import QtQuick.Layouts

RippleButton {
    id: root
    property string displayText: ""
    property string badgeText: ""
    property string tooltipText: ""
    property bool activeSelection: false

    readonly property bool abyssMode: Config.options?.panelFamily === "abyss"
    readonly property color tonalBase: ColorUtils.applyAlpha(
        Qt.color(Appearance.colors.colLayer1Base).valid
            ? Appearance.colors.colLayer1Base
            : Appearance.colors.colLayer0Base,
        1.0
    )
    readonly property real tonalDir: Qt.color(root.tonalBase).hslLightness > 0.86 ? -1 : 1

    property real boxPaddingX: 10
    property real boxPaddingY: 6

    Layout.minimumWidth: 0
    Accessible.name: root.displayText

    colBackground: root.activeSelection
        ? Appearance.colors.colPrimaryContainer
        : (root.abyssMode
            ? Qt.alpha(AbyssStyle.textColor, 0.055)
            : (Appearance.angelEverywhere ? Appearance.angel.colGlassCard
                : Appearance.alisEverywhere ? Appearance.alis.colLayer2
                : Appearance.auroraEverywhere ? "transparent"
                : ColorUtils.tonalStep(root.tonalBase, root.tonalDir * 0.045, 1.05)))
    colBackgroundHover: root.activeSelection
        ? Appearance.colors.colPrimaryContainerHover
        : (root.abyssMode
            ? Qt.alpha(AbyssStyle.accent, 0.14)
            : (Appearance.angelEverywhere ? Appearance.angel.colGlassCardHover
                : Appearance.alisEverywhere ? Appearance.alis.colLayer2Hover
                : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurfaceHover
                : Appearance.colors.colLayer2Hover))
    colRipple: root.abyssMode
        ? Qt.alpha(AbyssStyle.accent, 0.22)
        : (Appearance.angelEverywhere ? Appearance.angel.colGlassCardActive
            : Appearance.alisEverywhere ? Appearance.alis.colLayer2Active
            : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurfaceActive
            : Appearance.colors.colLayer2Active)
    buttonRadius: root.abyssMode ? 10
        : (Appearance.angelEverywhere ? Appearance.angel.roundingSmall
            : Appearance.alisEverywhere ? Appearance.alis.roundingSmall : Appearance.rounding.small)

    implicitWidth: Math.max(76, languageRow.implicitWidth + boxPaddingX * 2)
    implicitHeight: Math.max(32, languageRow.implicitHeight + boxPaddingY * 2)

    contentItem: Item {
        implicitWidth: languageRow.implicitWidth
        implicitHeight: languageRow.implicitHeight

        RowLayout {
            id: languageRow
            anchors {
                fill: parent
                leftMargin: root.boxPaddingX
                rightMargin: root.boxPaddingX - 2
            }
            spacing: 5

            StyledText {
                id: languageText
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignVCenter
                text: root.displayText
                elide: Text.ElideRight
                maximumLineCount: 1
                font.pixelSize: Appearance.font.pixelSize.small
                font.weight: Font.Medium
                color: root.activeSelection
                    ? ColorUtils.ensureReadable(
                        Appearance.colors.colOnPrimaryContainer,
                        Appearance.colors.colPrimaryContainer,
                        5.0
                    )
                    : (root.abyssMode
                        ? AbyssStyle.textColor
                        : (Appearance.alisEverywhere ? Appearance.alis.colText : Appearance.colors.colOnLayer2))
            }

            StyledText {
                visible: root.badgeText.length > 0 && root.width >= 152
                Layout.alignment: Qt.AlignVCenter
                text: root.badgeText
                font.pixelSize: Appearance.font.pixelSize.smallest
                font.weight: Font.DemiBold
                color: root.abyssMode ? AbyssStyle.textColorMuted : Appearance.colors.colSubtext
            }

            MaterialSymbol {
                Layout.alignment: Qt.AlignVCenter
                iconSize: Appearance.font.pixelSize.normal
                text: "expand_more"
                color: root.abyssMode
                    ? AbyssStyle.textColorMuted
                    : (Appearance.alisEverywhere ? Appearance.alis.colText : Appearance.colors.colSubtext)
            }
        }
    }

    StyledToolTip {
        text: root.tooltipText.length > 0 ? root.tooltipText : root.displayText
    }
}
