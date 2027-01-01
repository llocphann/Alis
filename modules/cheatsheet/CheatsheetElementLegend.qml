pragma ComponentBehavior: Bound

import "periodic_table.js" as PTable
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services
import QtQuick
import QtQuick.Layouts

Item {
    id: root
    objectName: "cheatsheetElementLegend"

    property string activeCategory: "all"
    property var categoryPalettes: null
    signal categorySelected(string category)

    // Non-circular height driven solely from the horizontal-first Flow
    implicitHeight: legendFlow.implicitHeight

    readonly property bool isDarkSurface: Qt.color(Appearance.colors.colLayer1Base).hslLightness < 0.52
    readonly property real tonalDir: Qt.color(Appearance.colors.colLayer1Base).hslLightness > 0.86 ? -1 : 1
    readonly property color pillBg: ColorUtils.tonalStep(Appearance.colors.colLayer1Base, tonalDir * 0.024, 1.08)
    readonly property color pillBgHover: ColorUtils.tonalStep(Appearance.colors.colLayer1Base, tonalDir * 0.048, 1.10)
    readonly property color pillBgToggled: Appearance.colors.colPrimaryContainer
    readonly property color pillBgToggledHover: Appearance.colors.colPrimaryContainerHover
    readonly property color pillBorder: Qt.alpha(Appearance.colors.colOutlineVariant, isDarkSurface ? 0.24 : 0.30)

    readonly property var filterItems: {
        const list = [{ key: "all", label: Translation.tr("All") }]
        for (let i = 0; i < PTable.categoryOrder.length; i++) {
            const key = PTable.categoryOrder[i]
            list.push({
                key: key,
                label: Translation.tr(PTable.niceTypes[key] ?? key)
            })
        }
        return list
    }

    function scheduleRecenter(): void {
        recenterTimer.restart()
    }

    onWidthChanged: {
        if (width > 0) {
            legendFlow.forceLayout()
            root.scheduleRecenter()
        }
    }

    Timer {
        id: recenterTimer
        interval: 16
        repeat: false
        onTriggered: {
            if (legendFlow.width > 0)
                legendFlow.forceLayout()
            root.centerFlowRows()
        }
    }

    function centerFlowRows(): void {
        if (legendFlow.width <= 0)
            return
        const rows = []
        for (let i = 0; i < legendRepeater.count; i++) {
            const item = legendRepeater.itemAt(i)
            if (!item || !item.visible || item.width <= 0)
                continue
            let group = null
            for (let r = 0; r < rows.length; r++) {
                if (Math.abs(rows[r].y - item.y) < 1.5) {
                    group = rows[r]
                    break
                }
            }
            if (!group) {
                group = { y: item.y, items: [] }
                rows.push(group)
            }
            group.items.push(item)
        }
        for (let r = 0; r < rows.length; r++) {
            const items = rows[r].items
            let minX = items[0].x
            let maxX = items[0].x + items[0].width
            for (let j = 1; j < items.length; j++) {
                if (items[j].x < minX) minX = items[j].x
                if (items[j].x + items[j].width > maxX) maxX = items[j].x + items[j].width
            }
            const rowWidth = maxX - minX
            const idealOffset = Math.round((legendFlow.width - rowWidth) / 2 - minX)
            const maxSafeOffset = Math.max(0, Math.floor(legendFlow.width - maxX))
            const offset = Math.max(0, Math.min(maxSafeOffset, idealOffset))
            for (let j = 0; j < items.length; j++)
                items[j]._centerOffset = offset
        }
    }

    Flow {
        id: legendFlow
        objectName: "elementLegendFlow"
        width: root.width
        flow: Flow.LeftToRight
        spacing: 8

        onPositioningComplete: root.scheduleRecenter()
        onWidthChanged: {
            if (width > 0)
                legendFlow.forceLayout()
            root.scheduleRecenter()
        }
        onImplicitHeightChanged: root.scheduleRecenter()

        Repeater {
            id: legendRepeater
            model: root.filterItems

            delegate: RippleButton {
                id: pillBtn
                required property var modelData
                objectName: "elementLegendPill_" + modelData.key
                property real _centerOffset: 0

                transform: Translate { x: pillBtn._centerOffset }
                onXChanged: root.scheduleRecenter()
                onYChanged: root.scheduleRecenter()
                onWidthChanged: root.scheduleRecenter()

                readonly property bool isAll: modelData.key === "all"
                readonly property bool isActive: root.activeCategory === modelData.key
                readonly property var catTheme: isAll
                    ? null
                    : ((root.categoryPalettes && root.categoryPalettes[modelData.key])
                        ?? PTable.categoryTheme(
                            modelData.key,
                            Appearance.colors.colLayer1Base,
                            Appearance.colors.colPrimary,
                            ColorUtils
                        ))

                toggled: isActive
                implicitHeight: 28
                implicitWidth: legendFlow.width > 0
                    ? Math.min(legendFlow.width, pillContentRow.implicitWidth + 20)
                    : (pillContentRow.implicitWidth + 20)
                width: implicitWidth
                height: implicitHeight
                buttonRadius: Appearance.rounding.full

                colBackground: root.pillBg
                colBackgroundHover: root.pillBgHover
                colBackgroundToggled: isAll ? root.pillBgToggled : catTheme.tileSelected
                colBackgroundToggledHover: isAll
                    ? root.pillBgToggledHover
                    : catTheme.tileSelectedHover

                readonly property color resolvedBg: ColorUtils.compositeOver(
                    pillBtn.buttonColor,
                    Appearance.colors.colLayer1Base
                )
                readonly property color inkColor: isActive
                    ? (isAll
                        ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, resolvedBg, 5.0)
                        : catTheme.symbolColorSelected)
                    : ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, resolvedBg, 5.0)

                onClicked: {
                    if (isAll) {
                        root.categorySelected("all")
                    } else {
                        root.categorySelected(isActive ? "all" : modelData.key)
                    }
                }

                // Crisp tonal outline
                Rectangle {
                    anchors.fill: parent
                    radius: pillBtn.buttonEffectiveRadius
                    color: "transparent"
                    border.width: 1
                    border.color: pillBtn.isActive
                        ? (pillBtn.isAll ? Qt.alpha(Appearance.colors.colPrimary, 0.45) : pillBtn.catTheme.tileBorderSelected)
                        : root.pillBorder
                }

                contentItem: Item {
                    implicitWidth: pillContentRow.implicitWidth
                    implicitHeight: pillContentRow.implicitHeight

                    RowLayout {
                        id: pillContentRow
                        anchors.centerIn: parent
                        spacing: 6

                        MaterialSymbol {
                            visible: pillBtn.isAll
                            Layout.alignment: Qt.AlignVCenter
                            text: "grid_view"
                            iconSize: 14
                            color: pillBtn.inkColor
                        }

                        Rectangle {
                            visible: !pillBtn.isAll
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: 10
                            implicitHeight: 10
                            radius: 5
                            color: pillBtn.isAll ? "transparent" : pillBtn.catTheme.swatch
                            border.width: pillBtn.isActive ? 1 : 0
                            border.color: pillBtn.inkColor
                        }

                        StyledText {
                            Layout.alignment: Qt.AlignVCenter
                            text: pillBtn.modelData.label
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: pillBtn.isActive ? Font.DemiBold : Font.Medium
                            color: pillBtn.inkColor
                        }
                    }
                }
            }
        }
    }
}
