import "periodic_table.js" as PTable
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts

/**
 * ElementTooltip - Detailed tooltip content for periodic table elements.
 * Retained in qmldir for compatibility; CheatsheetPeriodicTable pairs tiles
 * with an inline inspector card for zero-flicker exploration.
 */
Item {
    id: root
    required property var element
    property bool shown: false
    property string text: root.element?.name ?? ""

    function getCategoryName(type) {
        const cat = PTable.normalizeCategory(type)
        if (!cat || cat === "empty") return ""
        return Translation.tr(PTable.niceTypes[cat] ?? cat)
    }

    readonly property string electronConfig: root.element?.config
        || PTable.getElectronConfig(root.element?.number ?? -1)

    implicitWidth: contentLayout.implicitWidth + 2 * Appearance.sizes.spacingSmall
    implicitHeight: contentLayout.implicitHeight + 2 * Appearance.sizes.spacingSmall
    opacity: shown ? 1 : 0
    scale: shown ? 1 : 0.94

    Behavior on opacity {
        enabled: Appearance.animationsEnabled
        NumberAnimation {
            duration: Appearance.animation.elementMoveFast.duration
            easing.type: Appearance.animation.elementMoveFast.type
            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
        }
    }

    Behavior on scale {
        enabled: Appearance.animationsEnabled
        NumberAnimation {
            duration: Appearance.animation.elementMoveFast.duration
            easing.type: Appearance.animation.elementMoveFast.type
            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
        }
    }

    Rectangle {
        anchors.fill: parent
        color: Appearance.colors.colTooltip
        radius: Appearance.rounding.small

        Behavior on color {
            enabled: Appearance.animationsEnabled
            animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }
    }

    ColumnLayout {
        id: contentLayout
        anchors.centerIn: parent
        spacing: Appearance.sizes.spacingSmall / 2

        RowLayout {
            spacing: Appearance.sizes.spacingSmall

            StyledText {
                text: root.element?.name ?? ""
                font.pixelSize: Appearance.font.pixelSize.normal
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnTooltip
            }

            StyledText {
                text: "(" + (root.element?.symbol ?? "") + ")"
                font.pixelSize: Appearance.font.pixelSize.small
                color: ColorUtils.transparentize(Appearance.colors.colOnTooltip, 0.25)
            }
        }

        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 1
            color: ColorUtils.transparentize(Appearance.colors.colOnTooltip, 0.8)
        }

        RowLayout {
            spacing: Appearance.sizes.spacingSmall / 2

            StyledText {
                text: Translation.tr("Atomic Number") + ":"
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: ColorUtils.transparentize(Appearance.colors.colOnTooltip, 0.25)
            }

            StyledText {
                text: String(root.element?.number ?? "")
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colOnTooltip
            }
        }

        RowLayout {
            spacing: Appearance.sizes.spacingSmall / 2

            StyledText {
                text: Translation.tr("Atomic Mass") + ":"
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: ColorUtils.transparentize(Appearance.colors.colOnTooltip, 0.25)
            }

            StyledText {
                text: String(root.element?.weight ?? "") + " u"
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colOnTooltip
            }
        }

        RowLayout {
            visible: root.electronConfig.length > 0
            spacing: Appearance.sizes.spacingSmall / 2

            StyledText {
                text: Translation.tr("Electron Config") + ":"
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: ColorUtils.transparentize(Appearance.colors.colOnTooltip, 0.25)
            }

            StyledText {
                text: root.electronConfig
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colOnTooltip
            }
        }

        RowLayout {
            spacing: Appearance.sizes.spacingSmall / 2

            StyledText {
                text: Translation.tr("Category") + ":"
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: ColorUtils.transparentize(Appearance.colors.colOnTooltip, 0.25)
            }

            StyledText {
                text: root.getCategoryName(root.element?.type)
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colOnTooltip
            }
        }
    }
}
