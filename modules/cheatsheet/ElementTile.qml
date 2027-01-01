import "periodic_table.js" as PTable
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts
import Quickshell

RippleButton {
    id: root
    required property var element
    property var categoryPalettes: null
    property real tileSize: 48
    property bool selected: false
    property bool dimmed: false
    property bool justCopied: false

    signal hoveredChangedForElement(var element, bool isHovered)
    signal elementActivated(var element)

    readonly property bool isEmpty: !element || element.type === "empty"
    readonly property var palette: isEmpty
        ? null
        : ((root.categoryPalettes && root.categoryPalettes[PTable.normalizeCategory(element.type)])
            ?? PTable.categoryTheme(
                element.type,
                Appearance.colors.colLayer1Base,
                Appearance.colors.colPrimary,
                ColorUtils
            ))

    enabled: !isEmpty
    toggled: selected
    opacity: isEmpty ? 0 : (dimmed ? 0.24 : 1.0)
    implicitWidth: tileSize
    implicitHeight: tileSize
    width: tileSize
    height: tileSize
    buttonRadius: Math.max(6, Math.min(10, Math.round(tileSize * 0.16)))
    clip: true

    colBackground: isEmpty ? "transparent" : palette.tileBg
    colBackgroundHover: isEmpty ? "transparent" : palette.tileHover
    colBackgroundToggled: isEmpty ? "transparent" : palette.tileSelected
    colBackgroundToggledHover: isEmpty ? "transparent" : palette.tileSelectedHover

    readonly property color symbolInk: isEmpty
        ? "transparent"
        : (selected ? palette.symbolColorSelected : palette.symbolColor)
    readonly property color subInk: isEmpty
        ? "transparent"
        : (selected ? palette.subColorSelected : palette.subColor)
    readonly property color tileBorderColor: isEmpty
        ? "transparent"
        : ((selected || buttonHovered) ? palette.tileBorderSelected : palette.tileBorder)

    onButtonHoveredChanged: {
        if (!isEmpty)
            root.hoveredChangedForElement(root.element, buttonHovered)
    }

    onClicked: {
        if (isEmpty)
            return
        Quickshell.clipboardText = element.symbol
        justCopied = true
        copyConfirmTimer.restart()
        root.elementActivated(root.element)
    }

    Timer {
        id: copyConfirmTimer
        interval: 1400
        repeat: false
        onTriggered: root.justCopied = false
    }

    // Subtle crisp frame that highlights on hover or pinned selection
    Rectangle {
        anchors.fill: parent
        z: 2
        radius: root.buttonEffectiveRadius
        color: "transparent"
        border.width: root.isEmpty ? 0 : ((root.selected || root.buttonHovered) ? 1.5 : 1)
        border.color: root.tileBorderColor

        Behavior on border.color {
            enabled: Appearance.animationsEnabled
            ColorAnimation {
                duration: Appearance.animation.elementMoveFast.duration
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }
    }

    contentItem: Item {
        anchors.fill: parent
        clip: true

        // Atomic number — always visible top-left
        StyledText {
            id: elementNumber
            objectName: "elementTileNumber"
            visible: !root.isEmpty
            anchors {
                top: parent.top
                left: parent.left
                topMargin: Math.max(2, Math.round(root.tileSize * 0.05))
                leftMargin: Math.max(3, Math.round(root.tileSize * 0.08))
            }
            color: root.subInk
            text: root.isEmpty ? "" : String(root.element.number)
            font.pixelSize: Math.max(8, Math.round(root.tileSize * 0.175))
            font.weight: Font.Medium
            lineHeight: 1.0
        }

        // Bold centered chemical symbol
        StyledText {
            id: elementSymbol
            objectName: "elementTileSymbol"
            visible: !root.isEmpty
            anchors.centerIn: parent
            anchors.verticalCenterOffset: -1
            width: parent.width - 4
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            maximumLineCount: 1
            color: root.symbolInk
            font.pixelSize: Math.max(12, Math.round(root.tileSize * 0.34))
            font.weight: Font.Bold
            text: root.isEmpty ? "" : root.element.symbol
        }

        // Bounded elided element name (zero overflow even on 13-char names)
        StyledText {
            id: elementName
            objectName: "elementTileName"
            visible: !root.isEmpty && !root.justCopied
            anchors {
                left: parent.left
                right: parent.right
                leftMargin: 2
                rightMargin: 2
                bottom: parent.bottom
                bottomMargin: Math.max(2, Math.round(root.tileSize * 0.055))
            }
            horizontalAlignment: Text.AlignHCenter
            elide: Text.ElideRight
            maximumLineCount: 1
            font.pixelSize: Math.max(7, Math.round(root.tileSize * 0.15))
            color: root.subInk
            text: root.isEmpty ? "" : root.element.name
        }

        // Copy confirmation badge
        RowLayout {
            visible: !root.isEmpty && root.justCopied
            anchors {
                horizontalCenter: parent.horizontalCenter
                bottom: parent.bottom
                bottomMargin: Math.max(2, Math.round(root.tileSize * 0.055))
            }
            spacing: 2

            MaterialSymbol {
                text: "check"
                iconSize: Math.max(8, Math.round(root.tileSize * 0.18))
                color: root.symbolInk
            }

            StyledText {
                visible: root.tileSize >= 44
                text: Translation.tr("Copied")
                font.pixelSize: Math.max(7, Math.round(root.tileSize * 0.145))
                font.weight: Font.DemiBold
                color: root.symbolInk
            }
        }
    }
}
