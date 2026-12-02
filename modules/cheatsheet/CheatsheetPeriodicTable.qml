pragma ComponentBehavior: Bound

import "periodic_table.js" as PTable
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

StyledFlickable {
    id: root
    objectName: "cheatsheetPeriodicTable"

    readonly property var elements: PTable.elements
    readonly property var series: PTable.series
    readonly property var allElements: PTable.allElements

    property string searchText: ""
    property string activeCategory: "all"
    property var hoveredElement: null
    property var pinnedElement: null
    property bool inspectorCopied: false

    readonly property bool isFiltering: searchText.trim().length > 0 || activeCategory !== "all"
    readonly property int matchCount: {
        if (!isFiltering)
            return allElements.length
        let count = 0
        for (let i = 0; i < allElements.length; i++) {
            if (PTable.elementMatches(allElements[i], searchText, activeCategory))
                count++
        }
        return count
    }

    // Displayed element in inline inspector: live hover > pinned click > first filter match > Hydrogen
    readonly property var inspectedElement: {
        if (hoveredElement && hoveredElement.type !== "empty")
            return hoveredElement
        if (pinnedElement && pinnedElement.type !== "empty")
            return pinnedElement
        if (isFiltering) {
            for (let i = 0; i < allElements.length; i++) {
                if (PTable.elementMatches(allElements[i], searchText, activeCategory))
                    return allElements[i]
            }
        }
        return allElements[0]
    }

    readonly property var categoryPalettes: {
        const base = Appearance.colors.colLayer1Base
        const accent = Appearance.colors.colPrimary
        const map = ({})
        const cats = PTable.categoryOrder ?? []
        for (let i = 0; i < cats.length; ++i) {
            const cat = cats[i]
            map[cat] = PTable.categoryTheme(cat, base, accent, ColorUtils)
        }
        return map
    }

    readonly property var inspectedTheme: inspectedElement
        ? (root.categoryPalettes[PTable.normalizeCategory(inspectedElement.type)]
            ?? PTable.categoryTheme(inspectedElement.type, Appearance.colors.colLayer1Base, Appearance.colors.colPrimary, ColorUtils))
        : null

    // Stepped solid tonal surface hierarchy anchored on colLayer1Base (zero gradients)
    readonly property bool isDarkSurface: Qt.color(Appearance.colors.colLayer1Base).hslLightness < 0.52
    readonly property real tonalDir: Qt.color(Appearance.colors.colLayer1Base).hslLightness > 0.86 ? -1 : 1
    readonly property color colCardBase: Appearance.colors.colLayer1Base
    readonly property color colSurfaceL1: ColorUtils.tonalStep(colCardBase, tonalDir * 0.022, 1.06)
    readonly property color colSurfaceL2: ColorUtils.tonalStep(colCardBase, tonalDir * 0.044, 1.08)
    readonly property color colSurfaceL2Hover: ColorUtils.tonalStep(colCardBase, tonalDir * 0.068, 1.10)
    readonly property color colBorderSubtle: Qt.alpha(Appearance.colors.colOutlineVariant, isDarkSurface ? 0.24 : 0.30)

    // Dynamic tile sizing: fits 18 columns cleanly at default width, scrolls smoothly at 520px min width
    readonly property real tableMargin: 12
    readonly property real cardPadding: 10
    readonly property real tileSpacing: 3
    readonly property real availableForTiles: Math.max(0, width - tableMargin * 2 - cardPadding * 2)
    readonly property real tileSize: Math.max(36, Math.min(52, Math.floor((availableForTiles - 17 * tileSpacing) / 18)))
    readonly property real tableRowWidth: 18 * tileSize + 17 * tileSpacing

    function handleEscape(): bool {
        if (root.searchText.length > 0 || root.activeCategory !== "all") {
            root.searchText = ""
            elementSearchField.text = ""
            root.activeCategory = "all"
            return true
        }
        if (root.pinnedElement !== null) {
            root.pinnedElement = null
            return true
        }
        return false
    }

    function focusPrimarySurface(): void {
        root.forceActiveFocus()
    }

    clip: true
    contentWidth: width
    contentHeight: contentColumn.implicitHeight + tableMargin * 2

    Shortcut {
        sequences: [StandardKey.Find]
        enabled: root.visible
        onActivated: elementSearchField.forceActiveFocus()
    }

    Timer {
        id: inspectorCopyTimer
        interval: 1400
        repeat: false
        onTriggered: root.inspectorCopied = false
    }

    ColumnLayout {
        id: contentColumn
        width: Math.max(0, root.width - root.tableMargin * 2)
        anchors {
            top: parent.top
            left: parent.left
            margins: root.tableMargin
        }
        spacing: 8

        // ── Top Header + Live Search ────────────────────────────────────────
        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 8

            MaterialSymbol {
                text: "experiment"
                iconSize: Appearance.font.pixelSize.huge
                color: Appearance.colors.colPrimary
            }

            StyledText {
                text: Translation.tr("Periodic Table")
                font.pixelSize: Appearance.font.pixelSize.large
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnLayer1
                elide: Text.ElideRight
                Layout.minimumWidth: 0
            }

            Rectangle {
                implicitHeight: 22
                implicitWidth: matchCountLabel.implicitWidth + 14
                radius: Appearance.rounding.full
                color: root.colSurfaceL2
                border.width: 1
                border.color: root.colBorderSubtle

                StyledText {
                    id: matchCountLabel
                    anchors.centerIn: parent
                    text: root.isFiltering
                        ? `${root.matchCount} / ${root.allElements.length}`
                        : String(root.allElements.length)
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.family: Appearance.font.family.monospace
                    color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, root.colSurfaceL2, 5.0)
                }
            }

            Item { Layout.fillWidth: true }

            ToolbarTextField {
                id: elementSearchField
                objectName: "elementSearchInput"
                Layout.fillWidth: true
                Layout.maximumWidth: 260
                Layout.minimumWidth: 0
                Layout.preferredWidth: 210
                implicitHeight: 34
                colBackground: root.colSurfaceL1
                text: root.searchText
                placeholderText: Translation.tr("Search name, symbol, #…")
                onTextChanged: root.searchText = text
                Keys.onEscapePressed: event => {
                    if (text.length > 0) {
                        text = ""
                        event.accepted = true
                    }
                }
            }

            RippleButton {
                visible: root.isFiltering
                implicitWidth: 30
                implicitHeight: 30
                buttonRadius: Appearance.rounding.full
                colBackground: root.colSurfaceL2
                colBackgroundHover: root.colSurfaceL2Hover
                onClicked: {
                    elementSearchField.text = ""
                    root.searchText = ""
                    root.activeCategory = "all"
                }
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "close"
                    iconSize: 16
                    color: ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, root.colSurfaceL2, 5.0)
                }
                StyledToolTip {
                    text: Translation.tr("Clear filter")
                }
            }
        }

        // ── Compact Inline Element Inspector Card ───────────────────────────
        Rectangle {
            id: inspectorCard
            objectName: "elementInspectorCard"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            implicitHeight: inspectorRow.implicitHeight + 16
            radius: Appearance.rounding.normal
            color: root.colSurfaceL1
            border.width: 1
            border.color: root.colBorderSubtle

            RowLayout {
                id: inspectorRow
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: 12
                    rightMargin: 12
                }
                spacing: 12

                // Tinted symbol badge
                Rectangle {
                    id: inspectorBadge
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: 46
                    implicitHeight: 46
                    radius: Appearance.rounding.small
                    color: root.inspectedTheme ? root.inspectedTheme.tileSelected : root.colSurfaceL2
                    border.width: 1.5
                    border.color: root.inspectedTheme ? root.inspectedTheme.tileBorderSelected : root.colBorderSubtle

                    StyledText {
                        anchors {
                            top: parent.top
                            left: parent.left
                            topMargin: 2
                            leftMargin: 4
                        }
                        text: root.inspectedElement ? String(root.inspectedElement.number) : ""
                        font.pixelSize: 9
                        font.weight: Font.Medium
                        color: root.inspectedTheme ? root.inspectedTheme.subColorSelected : Appearance.colors.colOnLayer1
                    }

                    StyledText {
                        anchors.centerIn: parent
                        anchors.verticalCenterOffset: 4
                        text: root.inspectedElement?.symbol ?? ""
                        font.pixelSize: Appearance.font.pixelSize.large
                        font.weight: Font.Bold
                        color: root.inspectedTheme ? root.inspectedTheme.symbolColorSelected : Appearance.colors.colOnLayer1
                    }
                }

                // Name + category + responsive metadata chips
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 4

                    Flow {
                        Layout.fillWidth: true
                        spacing: 8

                        StyledText {
                            objectName: "inspectorElementName"
                            text: root.inspectedElement?.name ?? ""
                            font.pixelSize: Appearance.font.pixelSize.normal
                            font.weight: Font.DemiBold
                            color: ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, root.colSurfaceL1, 5.0)
                        }

                        // Localized category pill
                        Rectangle {
                            implicitHeight: 20
                            implicitWidth: catPillRow.implicitWidth + 12
                            radius: Appearance.rounding.full
                            color: root.inspectedTheme ? root.inspectedTheme.tileBg : root.colSurfaceL2
                            border.width: 1
                            border.color: root.inspectedTheme ? root.inspectedTheme.tileBorder : root.colBorderSubtle

                            RowLayout {
                                id: catPillRow
                                anchors.centerIn: parent
                                spacing: 5

                                Rectangle {
                                    Layout.alignment: Qt.AlignVCenter
                                    implicitWidth: 7
                                    implicitHeight: 7
                                    radius: 3.5
                                    color: root.inspectedTheme ? root.inspectedTheme.swatch : Appearance.colors.colPrimary
                                }

                                StyledText {
                                    Layout.alignment: Qt.AlignVCenter
                                    text: {
                                        const cat = PTable.normalizeCategory(root.inspectedElement?.type)
                                        return Translation.tr(PTable.niceTypes[cat] ?? cat)
                                    }
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.weight: Font.Medium
                                    color: root.inspectedTheme ? root.inspectedTheme.symbolColor : Appearance.colors.colOnLayer1
                                }
                            }
                        }

                        // Pinned indicator when clicked
                        Rectangle {
                            visible: root.pinnedElement !== null && root.hoveredElement === null
                            implicitHeight: 20
                            implicitWidth: pinnedPillRow.implicitWidth + 10
                            radius: Appearance.rounding.full
                            color: root.colSurfaceL2
                            border.width: 1
                            border.color: root.colBorderSubtle

                            RowLayout {
                                id: pinnedPillRow
                                anchors.centerIn: parent
                                spacing: 3

                                MaterialSymbol {
                                    Layout.alignment: Qt.AlignVCenter
                                    text: "push_pin"
                                    iconSize: 11
                                    color: Appearance.colors.colPrimary
                                }

                                StyledText {
                                    Layout.alignment: Qt.AlignVCenter
                                    text: Translation.tr("Pinned")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, root.colSurfaceL2, 5.0)
                                }
                            }
                        }
                    }

                    Flow {
                        id: inspectorMetaFlow
                        Layout.fillWidth: true
                        spacing: 12

                        StyledText {
                            objectName: "inspectorAtomicMass"
                            width: Math.min(implicitWidth, inspectorMetaFlow.width)
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            text: Translation.tr("Mass") + ": " + String(root.inspectedElement?.weight ?? "") + " u"
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, root.colSurfaceL1, 5.0)
                        }

                        StyledText {
                            objectName: "inspectorElectronConfig"
                            width: Math.min(implicitWidth, inspectorMetaFlow.width)
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            text: Translation.tr("Electron Config") + ": " + (root.inspectedElement?.config || PTable.getElectronConfig(root.inspectedElement?.number ?? -1))
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.family: Appearance.font.family.monospace
                            color: ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, root.colSurfaceL1, 5.0)
                        }
                    }
                }

                // One-click Copy Symbol button
                RippleButton {
                    id: copySymbolBtn
                    objectName: "inspectorCopySymbolBtn"
                    Layout.alignment: Qt.AlignVCenter
                    implicitHeight: 32
                    implicitWidth: copyBtnRow.implicitWidth + 18
                    buttonRadius: Appearance.rounding.small
                    toggled: root.inspectorCopied
                    colBackground: root.colSurfaceL2
                    colBackgroundHover: root.colSurfaceL2Hover
                    colBackgroundToggled: Appearance.colors.colPrimaryContainer
                    colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                    readonly property color resolvedBtnBg: ColorUtils.compositeOver(
                        copySymbolBtn.buttonColor,
                        root.colSurfaceL1
                    )
                    readonly property color btnInk: root.inspectorCopied
                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, resolvedBtnBg, 5.0)
                        : ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, resolvedBtnBg, 5.0)
                    onClicked: {
                        if (!root.inspectedElement)
                            return
                        Quickshell.clipboardText = root.inspectedElement.symbol
                        root.inspectorCopied = true
                        inspectorCopyTimer.restart()
                    }

                    contentItem: Item {
                        implicitWidth: copyBtnRow.implicitWidth
                        implicitHeight: copyBtnRow.implicitHeight
                        RowLayout {
                            id: copyBtnRow
                            anchors.centerIn: parent
                            spacing: 5

                            MaterialSymbol {
                                Layout.alignment: Qt.AlignVCenter
                                text: root.inspectorCopied ? "check" : "content_copy"
                                iconSize: 15
                                color: copySymbolBtn.btnInk
                            }

                            StyledText {
                                Layout.alignment: Qt.AlignVCenter
                                text: root.inspectorCopied ? Translation.tr("Copied") : Translation.tr("Copy")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Medium
                                color: copySymbolBtn.btnInk
                            }
                        }
                    }
                    StyledToolTip {
                        text: Translation.tr("Copy element symbol")
                    }
                }
            }
        }

        // ── Periodic Table Grid + Horizontal-First Interactive Legend ───────
        Rectangle {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            implicitHeight: tableCardColumn.implicitHeight + root.cardPadding * 2
            radius: Appearance.rounding.normal
            color: root.colCardBase
            border.width: 1
            border.color: root.colBorderSubtle

            ColumnLayout {
                id: tableCardColumn
                anchors {
                    top: parent.top
                    left: parent.left
                    right: parent.right
                    margins: root.cardPadding
                }
                spacing: 10

                Component {
                    id: elementTileComponent
                    ElementTile {
                        readonly property var cellData: parent?.cellData ?? null
                        element: cellData
                        categoryPalettes: root.categoryPalettes
                        tileSize: root.tileSize
                        selected: root.pinnedElement !== null
                            && cellData !== null
                            && root.pinnedElement.number === cellData.number
                        dimmed: root.isFiltering
                            && cellData !== null
                            && !PTable.elementMatches(cellData, root.searchText, root.activeCategory)
                        onHoveredChangedForElement: (el, isHov) => {
                            if (isHov)
                                root.hoveredElement = el
                            else if (root.hoveredElement && root.hoveredElement.number === el.number)
                                root.hoveredElement = null
                        }
                        onElementActivated: el => {
                            root.pinnedElement = el
                        }
                    }
                }

                // Inner horizontal Flickable prevents clipping at narrow 520px widths
                Flickable {
                    id: tableScroller
                    objectName: "periodicTableHorizontalScroller"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    readonly property bool hasHorizontalOverflow: contentWidth > width + 0.5
                    Layout.preferredHeight: tableGrid.implicitHeight + (hasHorizontalOverflow ? 10 : 0)
                    contentWidth: Math.max(width, root.tableRowWidth)
                    contentHeight: tableGrid.implicitHeight
                    flickableDirection: Flickable.HorizontalFlick
                    boundsBehavior: Flickable.StopAtBounds
                    clip: true

                    WheelHandler {
                        enabled: tableScroller.hasHorizontalOverflow
                        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                        onWheel: event => {
                            const delta = event.angleDelta.x !== 0 ? event.angleDelta.x : event.angleDelta.y
                            if (delta === 0) {
                                event.accepted = false
                                return
                            }
                            const maxX = Math.max(0, tableScroller.contentWidth - tableScroller.width)
                            const nextX = Math.max(0, Math.min(maxX, tableScroller.contentX - delta * 0.6))
                            if (Math.abs(nextX - tableScroller.contentX) > 0.5) {
                                tableScroller.contentX = nextX
                                event.accepted = true
                            } else {
                                event.accepted = false
                            }
                        }
                    }

                    ScrollBar.horizontal: StyledScrollBar {
                        policy: tableScroller.hasHorizontalOverflow
                            ? ScrollBar.AlwaysOn : ScrollBar.AlwaysOff
                    }

                    Column {
                        id: tableGrid
                        x: Math.max(0, Math.floor((tableScroller.width - root.tableRowWidth) / 2))
                        width: root.tableRowWidth
                        spacing: root.tileSpacing

                        // Main 7 periods
                        Repeater {
                            model: root.elements

                            delegate: Row {
                                id: mainRow
                                required property var modelData
                                spacing: root.tileSpacing

                                Repeater {
                                    model: mainRow.modelData

                                    delegate: Loader {
                                        required property var modelData
                                        readonly property var cellData: modelData
                                        width: root.tileSize
                                        height: root.tileSize
                                        active: modelData.type !== "empty"
                                        sourceComponent: active ? elementTileComponent : null
                                    }
                                }
                            }
                        }

                        // Spacer between main periods and f-block series
                        Item {
                            width: 1
                            height: Math.max(6, root.tileSpacing * 2)
                        }

                        // Lanthanide & Actinide rows
                        Repeater {
                            model: root.series

                            delegate: Row {
                                id: seriesRow
                                required property var modelData
                                spacing: root.tileSpacing

                                Repeater {
                                    model: seriesRow.modelData

                                    delegate: Loader {
                                        required property var modelData
                                        readonly property var cellData: modelData
                                        width: root.tileSize
                                        height: root.tileSize
                                        active: modelData.type !== "empty"
                                        sourceComponent: active ? elementTileComponent : null
                                    }
                                }
                            }
                        }
                    }
                }

                // Subtle separator before horizontal-first legend
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: root.colBorderSubtle
                }

                // Horizontal-first interactive category filter legend
                CheatsheetElementLegend {
                    id: elementLegend
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    activeCategory: root.activeCategory
                    categoryPalettes: root.categoryPalettes
                    onCategorySelected: cat => {
                        root.activeCategory = cat
                    }
                }
            }
        }
    }
}
