pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services
import QtQuick
import QtQuick.Layouts

Item {
    id: root
    objectName: "batteryHistoryCard"

    property bool active: true
    property bool cardFrame: true
    property color cardColor: Appearance.colors.colLayer1
    property color chartColor: "transparent"
    property color accentColor: Appearance.colors.colPrimary
    property string headerTitle: Translation.tr("History")
    property string headerIcon: "health_and_safety"
    property bool showHeaderIcon: false
    property bool showHealthValue: false
    property int sparklineHeight: 42

    readonly property bool hasHistoryData: Battery.available
        && ((Battery.healthHistory?.length ?? 0) > 0 || (Number.isFinite(Battery.healthPercentage) && Battery.healthPercentage >= 0))
    readonly property string healthValueText: (Number.isFinite(Battery.healthPercentage) && Battery.healthPercentage >= 0)
        ? `${Math.round(Battery.healthPercentage)}%` : "—"

    implicitHeight: root.cardFrame
        ? (historyCol.implicitHeight + 20)
        : historyCol.implicitHeight

    Rectangle {
        anchors.fill: parent
        visible: root.cardFrame
        radius: Appearance.rounding.normal
        color: root.cardColor
    }

    ColumnLayout {
        id: historyCol
        anchors.fill: parent
        anchors.margins: root.cardFrame ? 10 : 0
        spacing: root.cardFrame ? 4 : 6

        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            MaterialSymbol {
                visible: root.showHeaderIcon
                text: root.headerIcon
                iconSize: 18
                color: root.accentColor
            }

            StyledText {
                Layout.fillWidth: !root.showHeaderIcon ? false : (hoveredDateText.visible ? false : true)
                Layout.minimumWidth: 0
                elide: Text.ElideRight
                text: root.headerTitle
                font.pixelSize: root.cardFrame
                    ? Appearance.font.pixelSize.smaller
                    : Appearance.font.pixelSize.small
                font.weight: root.cardFrame ? Font.DemiBold : Font.Medium
                color: root.cardFrame
                    ? ColorUtils.ensureReadable(root.accentColor, root.cardColor, 4.5)
                    : Appearance.colors.colOnLayer1
            }

            Item {
                visible: !root.showHeaderIcon || hoveredDateText.visible
                Layout.fillWidth: true
                implicitWidth: 1
            }

            StyledText {
                id: hoveredDateText
                visible: historySparkline.hoveredIndex >= 0
                    && historySparkline.hoveredIndex < historySparkline._plottedPoints.length
                text: {
                    const idx = historySparkline.hoveredIndex
                    const pts = historySparkline._plottedPoints
                    if (idx < 0 || idx >= pts.length)
                        return ""
                    return Qt.formatDate(new Date(Number(pts[idx].t) * 1000), "MMM d")
                }
                font.pixelSize: Appearance.font.pixelSize.smallest
                color: Appearance.colors.colSubtext
            }

            StyledText {
                visible: root.showHealthValue && !hoveredDateText.visible
                text: root.healthValueText
                font.pixelSize: Appearance.font.pixelSize.normal
                font.weight: Font.Bold
                font.family: Appearance.font.family.numbers
                color: ColorUtils.ensureReadable(root.accentColor, root.cardColor, 4.5)
            }
        }

        StyledText {
            id: historySummaryText
            objectName: "batteryHistorySummaryText"
            visible: root.cardFrame
            Layout.fillWidth: true
            font.pixelSize: Appearance.font.pixelSize.smaller
            font.features: ({ "tnum": 1 })
            color: ColorUtils.ensureReadable(Appearance.colors.colTertiary, root.cardColor, 4.5)
            elide: Text.ElideRight
            text: {
                const idx = historySparkline.hoveredIndex
                const pts = historySparkline._plottedPoints
                if (idx >= 0 && idx < pts.length) {
                    const pt = pts[idx]
                    const cyc = Number(pt.c ?? -1)
                    return cyc >= 0
                        ? Translation.tr("%1% health · %2 cycles").arg(Number(pt.h).toFixed(1)).arg(cyc)
                        : Translation.tr("%1% health").arg(Number(pt.h).toFixed(1))
                }
                return String(Battery.healthHistorySummary?.summaryText ?? "")
            }
        }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: root.sparklineHeight
            Layout.topMargin: root.cardFrame ? 2 : 0
            implicitHeight: root.sparklineHeight

            Rectangle {
                anchors.fill: parent
                visible: root.chartColor !== "transparent" && root.chartColor.a > 0.001
                radius: 4
                color: root.chartColor
            }

            Canvas {
                id: historySparkline
                objectName: "batteryHistorySparkline"
                anchors.fill: parent
                anchors.margins: (root.chartColor !== "transparent" && root.chartColor.a > 0.001) ? 2 : 0
                implicitHeight: root.sparklineHeight
                antialiasing: true

                property int hoveredIndex: -1
                property var _plottedPoints: []

                function _repaintIfVisible(): void {
                    if (root.active && width > 0 && height > 0)
                        requestPaint()
                }

                Component.onCompleted: _repaintIfVisible()
                onVisibleChanged: _repaintIfVisible()
                onAvailableChanged: _repaintIfVisible()
                onWidthChanged: _repaintIfVisible()
                onHeightChanged: _repaintIfVisible()
                onHoveredIndexChanged: _repaintIfVisible()

                Connections {
                    target: root
                    function onAccentColorChanged(): void { historySparkline._repaintIfVisible() }
                    function onCardColorChanged(): void { historySparkline._repaintIfVisible() }
                    function onChartColorChanged(): void { historySparkline._repaintIfVisible() }
                    function onActiveChanged(): void {
                        if (!root.active)
                            historySparkline.hoveredIndex = -1
                        else
                            historySparkline._repaintIfVisible()
                    }
                }

                Connections {
                    target: Battery
                    function onHealthHistoryChanged(): void {
                        if (historySparkline.hoveredIndex >= 0)
                            historySparkline.hoveredIndex = -1
                        historySparkline._repaintIfVisible()
                    }
                    function on_HistoryRevisionChanged(): void {
                        historySparkline._repaintIfVisible()
                    }
                    function onHealthPercentageChanged(): void {
                        if ((Battery.healthHistory?.length ?? 0) === 0)
                            historySparkline._repaintIfVisible()
                    }
                }

                onPaint: {
                    const ctx = getContext("2d")
                    if (!ctx || width <= 0 || height <= 0)
                        return
                    ctx.clearRect(0, 0, width, height)

                    let src = Array.isArray(Battery.healthHistory) ? Battery.healthHistory : []
                    if (src.length === 0 && Battery.healthPercentage >= 0) {
                        src = [{
                            t: Math.floor(Date.now() / 1000),
                            h: Math.round(Battery.healthPercentage * 100) / 100,
                            c: Battery.chargeCycles >= 0 ? Battery.chargeCycles : -1
                        }]
                    }
                    if (src.length === 0) {
                        historySparkline._plottedPoints = []
                        return
                    }

                    const maxPts = 160
                    const sampled = []
                    if (src.length <= maxPts) {
                        for (let i = 0; i < src.length; ++i)
                            sampled.push(src[i])
                    } else {
                        for (let i = 0; i < maxPts; ++i) {
                            const idx = i === maxPts - 1
                                ? (src.length - 1)
                                : Math.floor((i * (src.length - 1)) / Math.max(1, maxPts - 1))
                            sampled.push(src[idx])
                        }
                    }

                    const bgRef = (root.chartColor !== "transparent" && root.chartColor.a > 0.001)
                        ? root.chartColor : root.cardColor
                    const strokeColor = ColorUtils.ensureReadable(root.accentColor, bgRef, 3.5).toString()
                    const mutedColor = ColorUtils.applyAlpha(root.accentColor, 0.35).toString()
                    const ringColor = bgRef.toString()
                    const padX = 3
                    const padY = 5
                    const drawW = Math.max(1, width - padX * 2)
                    const drawH = Math.max(1, height - padY * 2)

                    if (sampled.length === 1) {
                        const midY = height * 0.5
                        const dotX = width - padX - 2
                        historySparkline._plottedPoints = [{
                            x: dotX,
                            y: midY,
                            t: sampled[0].t,
                            h: sampled[0].h,
                            c: sampled[0].c
                        }]
                        ctx.strokeStyle = mutedColor
                        ctx.lineWidth = 1.5
                        ctx.lineCap = "round"
                        ctx.beginPath()
                        ctx.moveTo(padX, midY)
                        ctx.lineTo(dotX, midY)
                        ctx.stroke()

                        ctx.fillStyle = strokeColor
                        ctx.beginPath()
                        ctx.arc(dotX, midY, 3, 0, Math.PI * 2)
                        ctx.fill()
                        return
                    }

                    let minH = Number(sampled[0].h)
                    let maxH = minH
                    let tMin = Number(sampled[0].t)
                    let tMax = Number(sampled[sampled.length - 1].t)
                    for (let i = 1; i < sampled.length; ++i) {
                        const hVal = Number(sampled[i].h)
                        if (hVal < minH) minH = hVal
                        if (hVal > maxH) maxH = hVal
                    }

                    let loH
                    let hiH
                    const rawSpan = maxH - minH
                    if (rawSpan < 2.0) {
                        const midH = (minH + maxH) * 0.5
                        loH = Math.max(0, midH - 1.0)
                        hiH = Math.min(100, loH + 2.0)
                        if (hiH - loH < 2.0)
                            loH = Math.max(0, hiH - 2.0)
                    } else {
                        const padH = rawSpan * 0.14
                        loH = Math.max(0, minH - padH)
                        hiH = Math.min(100, maxH + padH)
                    }
                    const hSpan = Math.max(0.01, hiH - loH)
                    const tSpan = tMax - tMin

                    const plotted = []
                    for (let i = 0; i < sampled.length; ++i) {
                        const pt = sampled[i]
                        const tx = tSpan > 0
                            ? ((Number(pt.t) - tMin) / tSpan)
                            : (i / Math.max(1, sampled.length - 1))
                        const px = padX + drawW * Math.max(0, Math.min(1, tx))
                        const normY = (Number(pt.h) - loH) / hSpan
                        const py = padY + drawH * (1 - Math.max(0, Math.min(1, normY)))
                        plotted.push({
                            x: px,
                            y: py,
                            t: pt.t,
                            h: pt.h,
                            c: pt.c
                        })
                    }
                    historySparkline._plottedPoints = plotted

                    ctx.strokeStyle = strokeColor
                    ctx.lineWidth = 2.0
                    ctx.lineCap = "round"
                    ctx.lineJoin = "round"
                    ctx.beginPath()
                    ctx.moveTo(plotted[0].x, plotted[0].y)
                    for (let i = 1; i < plotted.length; ++i)
                        ctx.lineTo(plotted[i].x, plotted[i].y)
                    ctx.stroke()

                    const hIdx = historySparkline.hoveredIndex
                    if (hIdx >= 0 && hIdx < plotted.length) {
                        const hp = plotted[hIdx]
                        ctx.strokeStyle = ColorUtils.applyAlpha(Appearance.colors.colOnLayer0, 0.22).toString()
                        ctx.lineWidth = 1.0
                        ctx.beginPath()
                        ctx.moveTo(hp.x, padY * 0.5)
                        ctx.lineTo(hp.x, height - padY * 0.5)
                        ctx.stroke()

                        ctx.fillStyle = ringColor
                        ctx.beginPath()
                        ctx.arc(hp.x, hp.y, 4.5, 0, Math.PI * 2)
                        ctx.fill()

                        ctx.fillStyle = strokeColor
                        ctx.beginPath()
                        ctx.arc(hp.x, hp.y, 2.8, 0, Math.PI * 2)
                        ctx.fill()
                    }
                }

                MouseArea {
                    anchors.fill: parent
                    enabled: root.active && historySparkline._plottedPoints.length > 0
                    hoverEnabled: true
                    acceptedButtons: Qt.NoButton

                    onPositionChanged: mouse => {
                        const pts = historySparkline._plottedPoints
                        if (!pts || pts.length === 0)
                            return
                        let bestIdx = 0
                        let bestDist = Math.abs(mouse.x - pts[0].x)
                        for (let i = 1; i < pts.length; ++i) {
                            const d = Math.abs(mouse.x - pts[i].x)
                            if (d < bestDist) {
                                bestDist = d
                                bestIdx = i
                            }
                        }
                        if (historySparkline.hoveredIndex !== bestIdx)
                            historySparkline.hoveredIndex = bestIdx
                    }
                    onExited: historySparkline.hoveredIndex = -1
                }
            }
        }

        StyledText {
            visible: !root.cardFrame
            Layout.fillWidth: true
            font.pixelSize: Appearance.font.pixelSize.smallest
            font.features: ({ "tnum": 1 })
            color: Appearance.colors.colSubtext
            elide: Text.ElideRight
            text: historySummaryText.text
        }
    }
}
