import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs
import qs.services
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import "root:"

Item {
    id: root
    property int margin: 10
    property QtObject resourceMonitor: ResourceUsageMonitor {
        network: true
        disk: true
        target: root
        active: GlobalStates.sidebarRightOpen
    }
    property QtObject batteryTelemetryLease: ServiceLease {
        active: GlobalStates.sidebarRightOpen && root.visible && Battery.available
        value: true
        acquire: () => {
            Battery.liveTelemetryConsumers = Battery.liveTelemetryConsumers + 1
            Battery.refreshTelemetry()
            return true
        }
        release: () => {
            Battery.liveTelemetryConsumers = Math.max(0, Battery.liveTelemetryConsumers - 1)
        }
    }

    // Style tokens
    readonly property color colText: Appearance.colors.colOnLayer1
    readonly property color colTextSecondary: Appearance.colors.colSubtext
    readonly property color colBg: Appearance.colors.colLayer0
    readonly property color colBorder: Appearance.colors.colLayer0Border
    readonly property int borderWidth: 1
    readonly property real radius: Appearance.rounding.normal

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: root.margin
        spacing: 10

        // Header with refresh button
        RowLayout {
            Layout.fillWidth: true
            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("System Monitor")
                font.pixelSize: Appearance.font.pixelSize.larger
                font.weight: Font.Medium
                color: root.colText
            }
            
            RippleButton {
                implicitWidth: 28; implicitHeight: 28
                buttonRadius: 14
                colBackground: "transparent"
                colBackgroundHover: Appearance.colors.colLayer1Hover
                onClicked: {
                    ResourceUsage.ensureRunning()
                    if (Battery.available)
                        Battery.refreshTelemetry()
                }
                contentItem: MaterialSymbol { anchors.centerIn: parent; text: "refresh"; iconSize: 16; color: root.colTextSecondary }
                StyledToolTip { text: Translation.tr("Refresh") }
            }
        }

        // Scrollable content
        Rectangle {
            Layout.fillWidth: true
            Layout.fillHeight: true
            radius: root.radius
            color: root.colBg
            border.width: root.borderWidth
            border.color: root.colBorder
            clip: true

            Flickable {
                anchors.fill: parent
                contentHeight: statsColumn.implicitHeight + 20
                clip: true
                ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded; width: 4 }
                boundsBehavior: Flickable.StopAtBounds

                ColumnLayout {
                    id: statsColumn
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.top: parent.top
                    anchors.margins: 10
                    spacing: 14

                    // CPU Section
                    SysStatCard {
                        icon: "memory"
                        title: "CPU"
                        valueText: Math.round(ResourceUsage.cpuUsage * 100) + "%"
                        subText: ResourceUsage.maxAvailableCpuString
                        graphValues: ResourceUsage.cpuUsageHistory
                        graphColor: Appearance.colors.colPrimary
                        showGraph: true
                    }

                    // Combined RAM & Swap Section (dual-line chart)
                    MemoryStats {}

                    // Disk Section
                    SysStatCard {
                        icon: "hard_drive"
                        title: Translation.tr("Disk")
                        valueText: Math.round(ResourceUsage.diskUsedPercentage * 100) + "%"
                        subText: formatBytes(ResourceUsage.diskUsed) + " / " + formatBytes(ResourceUsage.diskTotal)
                        progressValue: ResourceUsage.diskUsedPercentage
                        progressColor: ResourceUsage.diskUsedPercentage > 0.9 ? (Appearance.colors?.colError ?? "transparent") : (Appearance.colors?.colPrimary ?? "transparent")
                        showGraph: false
                    }

                    // Temperature Section (only if sensors detected)
                    SysStatCard {
                        visible: ResourceUsage.cpuTemp > 0 || ResourceUsage.gpuTemp > 0
                        icon: "thermostat"
                        title: Translation.tr("Temperature")
                        valueText: ResourceUsage.maxTemp + "°C"
                        subText: {
                            let parts = []
                            if (ResourceUsage.cpuTemp > 0) parts.push("CPU: " + ResourceUsage.cpuTemp + "°C")
                            if (ResourceUsage.gpuTemp > 0) parts.push("GPU: " + ResourceUsage.gpuTemp + "°C")
                            return parts.join(" • ")
                        }
                        progressValue: ResourceUsage.tempPercentage
                        progressColor: ResourceUsage.maxTemp >= ResourceUsage.tempWarningThreshold
                            ? (Appearance.colors?.colError ?? "transparent")
                            : ResourceUsage.maxTemp >= 60
                                ? (Appearance.colors?.colWarning ?? "transparent")
                                : (Appearance.colors?.colPrimary ?? "transparent")
                        showGraph: false
                    }

                    // Network Section (2-line Download / Upload Graph)
                    NetworkStats {}

                    // Battery Health History Section
                    BatteryHealthHistoryCard {
                        id: sysmonBatteryHistory
                        Layout.fillWidth: true
                        visible: Battery.available && (Battery.healthHistory.length > 0 || Battery.healthPercentage >= 0)
                        active: GlobalStates.sidebarRightOpen && root.visible
                        cardFrame: false
                        cardColor: root.colBg
                        chartColor: Appearance.colors.colLayer1
                        accentColor: (Battery.isCritical && !Battery.isCharging)
                            ? Appearance.colors.colError
                            : Appearance.colors.colPrimary
                        headerTitle: Translation.tr("Battery History")
                        showHeaderIcon: true
                        showHealthValue: true
                        sparklineHeight: 50
                    }
                }
            }
        }
    }

    // Helper function
    function formatBytes(bytes) {
        if (bytes < 1024) return bytes + " B"
        if (bytes < 1024 * 1024) return (bytes / 1024).toFixed(1) + " KB"
        if (bytes < 1024 * 1024 * 1024) return (bytes / (1024 * 1024)).toFixed(1) + " MB"
        return (bytes / (1024 * 1024 * 1024)).toFixed(1) + " GB"
    }

    function formatBytesCompactPair(usedBytes, totalBytes): string {
        const units = ["B", "KB", "MB", "GB"]
        const thresholds = [1, 1024, 1024 * 1024, 1024 * 1024 * 1024]
        let unitIdx = 0
        const maxVal = Math.max(usedBytes, totalBytes)
        for (let i = units.length - 1; i >= 1; --i) {
            if (maxVal >= thresholds[i]) {
                unitIdx = i
                break
            }
        }
        if (unitIdx > 0 && usedBytes < thresholds[unitIdx] && usedBytes > 0)
            return formatBytes(usedBytes) + " / " + formatBytes(totalBytes)
        const div = thresholds[unitIdx]
        const uStr = unitIdx === 0 ? Math.round(usedBytes) : (usedBytes / div).toFixed(1)
        const tStr = unitIdx === 0 ? Math.round(totalBytes) : (totalBytes / div).toFixed(1)
        return uStr + " / " + tStr + " " + units[unitIdx]
    }

    // ═══════════════════════════════════════════
    // INLINE COMPONENTS
    // ═══════════════════════════════════════════

    component DualLineGraph: Item {
        id: dualGraph
        property string graphObjectName: ""
        property var primaryValues: []
        property var secondaryValues: []
        property bool showSecondary: true
        property real scaleCap: 1.0
        property color primaryColor: Appearance.colors.colPrimary
        property color secondaryColor: Appearance.colors.colTertiary
        property real primaryFillOpacity: 0.22
        property real secondaryFillOpacity: 0.14
        property real primaryLineWidth: 2.0
        property real secondaryLineWidth: 1.8
        property real graphHeight: 54

        Layout.fillWidth: true
        Layout.preferredHeight: graphHeight

        onPrimaryValuesChanged: dualCanvas.repaint()
        onSecondaryValuesChanged: dualCanvas.repaint()
        onShowSecondaryChanged: dualCanvas.repaint()
        onScaleCapChanged: dualCanvas.repaint()
        onPrimaryColorChanged: dualCanvas.repaint()
        onSecondaryColorChanged: dualCanvas.repaint()

        Rectangle {
            anchors.fill: parent
            radius: 4
            color: Appearance.colors.colLayer1
        }

        Canvas {
            id: dualCanvas
            objectName: dualGraph.graphObjectName
            anchors.fill: parent
            anchors.margins: 2
            antialiasing: true

            function repaint(): void {
                if (visible && available && GlobalStates.sidebarRightOpen && width > 0 && height > 0)
                    requestPaint()
            }

            function _drawSeries(ctx, series, cap, strokeCol, fillOpacity, lineW): void {
                if (!series || series.length === 0 || width <= 0 || height <= 0)
                    return
                const safeCap = Math.max(0.0001, cap)
                const maxSlots = Math.max(2, ResourceUsage.historyLength || 60)
                const count = Math.min(maxSlots, series.length)
                if (count < 2) {
                    const val = Math.max(0, Math.min(1, (Number(series[series.length - 1]) || 0) / safeCap))
                    const yPos = Math.max(1, Math.min(height - 1, height - val * (height - 4) - 1))
                    ctx.strokeStyle = strokeCol
                    ctx.lineWidth = lineW
                    ctx.beginPath()
                    ctx.moveTo(0, yPos)
                    ctx.lineTo(width, yPos)
                    ctx.stroke()
                    return
                }

                const dx = width / (maxSlots - 1)
                const startSlot = Math.max(0, maxSlots - count)
                const startIdx = series.length - count
                const drawH = Math.max(1, height - 4)

                function ptY(idx) {
                    const norm = Math.max(0, Math.min(1, (Number(series[idx]) || 0) / safeCap))
                    return (height - 2) - norm * drawH
                }

                const firstX = startSlot * dx
                const firstY = ptY(startIdx)
                let prevX = firstX
                let prevY = firstY
                let lastX = firstX

                ctx.save()
                ctx.beginPath()
                ctx.moveTo(firstX, height)
                ctx.lineTo(firstX, firstY)

                for (let i = 1; i < count; ++i) {
                    const cx = (startSlot + i) * dx
                    const cy = ptY(startIdx + i)
                    const cpx = (prevX + cx) / 2
                    ctx.bezierCurveTo(cpx, prevY, cpx, cy, cx, cy)
                    prevX = cx
                    prevY = cy
                    lastX = cx
                }
                ctx.lineTo(lastX, height)
                ctx.closePath()
                ctx.fillStyle = ColorUtils.transparentize(strokeCol, 1 - fillOpacity)
                ctx.fill()

                ctx.beginPath()
                ctx.moveTo(firstX, firstY)
                prevX = firstX
                prevY = firstY
                for (let i = 1; i < count; ++i) {
                    const cx = (startSlot + i) * dx
                    const cy = ptY(startIdx + i)
                    const cpx = (prevX + cx) / 2
                    ctx.bezierCurveTo(cpx, prevY, cpx, cy, cx, cy)
                    prevX = cx
                    prevY = cy
                }
                ctx.strokeStyle = strokeCol
                ctx.lineWidth = lineW
                ctx.lineJoin = "round"
                ctx.lineCap = "round"
                ctx.stroke()
                ctx.restore()
            }

            onVisibleChanged: repaint()
            onAvailableChanged: repaint()
            onWidthChanged: repaint()
            onHeightChanged: repaint()

            Connections {
                target: GlobalStates
                function onSidebarRightOpenChanged(): void { dualCanvas.repaint() }
            }
            Connections {
                target: Appearance
                function onColorsChanged(): void { dualCanvas.repaint() }
            }

            onPaint: {
                const ctx = getContext("2d")
                if (!ctx || width <= 0 || height <= 0)
                    return
                ctx.clearRect(0, 0, width, height)

                // Subtle 50% horizontal guide line
                ctx.strokeStyle = ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.08).toString()
                ctx.lineWidth = 1
                ctx.beginPath()
                ctx.moveTo(0, Math.round(height * 0.5) + 0.5)
                ctx.lineTo(width, Math.round(height * 0.5) + 0.5)
                ctx.stroke()

                const prim = dualGraph.primaryValues ?? []
                const sec = dualGraph.showSecondary ? (dualGraph.secondaryValues ?? []) : []
                if (prim.length < 2 && sec.length < 2) {
                    ctx.strokeStyle = ColorUtils.applyAlpha(dualGraph.primaryColor, 0.35).toString()
                    ctx.lineWidth = 1.5
                    ctx.beginPath()
                    ctx.moveTo(0, height - 2)
                    ctx.lineTo(width, height - 2)
                    ctx.stroke()
                    return
                }

                _drawSeries(ctx, prim, dualGraph.scaleCap, dualGraph.primaryColor,
                    dualGraph.primaryFillOpacity, dualGraph.primaryLineWidth)
                if (dualGraph.showSecondary) {
                    _drawSeries(ctx, sec, dualGraph.scaleCap, dualGraph.secondaryColor,
                        dualGraph.secondaryFillOpacity, dualGraph.secondaryLineWidth)
                }
            }
        }
    }

    component MemoryStats: ColumnLayout {
        id: memStats
        Layout.fillWidth: true
        spacing: 6

        readonly property bool hasSwap: ResourceUsage.swapTotal > 1024

        // Header with compact live RAM & Swap percentages
        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            MaterialSymbol {
                text: "memory_alt"
                iconSize: 18
                color: Appearance.colors.colPrimary
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: memStats.hasSwap ? Translation.tr("Memory") : Translation.tr("RAM")
                font.pixelSize: Appearance.font.pixelSize.small
                font.weight: Font.Medium
                color: root.colText
                elide: Text.ElideRight
            }

            RowLayout {
                spacing: 4
                Rectangle {
                    visible: memStats.hasSwap
                    width: 6; height: 6; radius: 3
                    color: Appearance.colors.colPrimary
                }
                StyledText {
                    text: Math.round(ResourceUsage.memoryUsedPercentage * 100) + "%"
                    font.pixelSize: memStats.hasSwap
                        ? Appearance.font.pixelSize.smaller
                        : Appearance.font.pixelSize.normal
                    font.weight: memStats.hasSwap ? Font.DemiBold : Font.Bold
                    font.family: Appearance.font.family.numbers
                    font.features: ({ "tnum": 1 })
                    color: Appearance.colors.colPrimary
                }
            }

            RowLayout {
                visible: memStats.hasSwap
                spacing: 4
                Rectangle {
                    width: 6; height: 6; radius: 3
                    color: Appearance.colors.colTertiary
                }
                StyledText {
                    text: Math.round(ResourceUsage.swapUsedPercentage * 100) + "%"
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.DemiBold
                    font.family: Appearance.font.family.numbers
                    font.features: ({ "tnum": 1 })
                    color: Appearance.colors.colTertiary
                }
            }
        }

        // Combined 2-line RAM & Swap Graph on shared 0..100% scale
        DualLineGraph {
            graphObjectName: "sysmonMemoryGraph"
            primaryValues: ResourceUsage.memoryUsageHistory
            secondaryValues: ResourceUsage.swapUsageHistory
            showSecondary: memStats.hasSwap
            scaleCap: 1.0
            primaryColor: Appearance.colors.colPrimary
            secondaryColor: Appearance.colors.colTertiary
        }

        // Compact legend & live memory capacities
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            RowLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 4
                Rectangle {
                    width: 6; height: 6; radius: 3
                    color: Appearance.colors.colPrimary
                }
                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: (memStats.hasSwap ? Translation.tr("RAM") + " " : "")
                        + root.formatBytesCompactPair(ResourceUsage.memoryUsed * 1024, ResourceUsage.memoryTotal * 1024)
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.family: Appearance.font.family.numbers
                    font.features: ({ "tnum": 1 })
                    color: root.colTextSecondary
                    elide: Text.ElideRight
                }
            }

            RowLayout {
                visible: memStats.hasSwap
                spacing: 4
                Rectangle {
                    width: 6; height: 6; radius: 3
                    color: Appearance.colors.colTertiary
                }
                StyledText {
                    text: Translation.tr("Swap") + " "
                        + root.formatBytesCompactPair(ResourceUsage.swapUsed * 1024, ResourceUsage.swapTotal * 1024)
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.family: Appearance.font.family.numbers
                    font.features: ({ "tnum": 1 })
                    color: root.colTextSecondary
                }
            }
        }
    }

    component SysStatCard: ColumnLayout {
        required property string icon
        required property string title
        required property string valueText
        property string subText: ""
        property list<real> graphValues: []
        property color graphColor: Appearance.colors.colPrimary
        property real progressValue: -1
        property color progressColor: Appearance.colors.colPrimary
        property bool showGraph: false

        Layout.fillWidth: true
        spacing: 6

        // Header row
        RowLayout {
            Layout.fillWidth: true
            spacing: 8

            MaterialSymbol {
                text: icon
                iconSize: 18
                color: graphColor
            }

            StyledText {
                text: title
                font.pixelSize: Appearance.font.pixelSize.small
                font.weight: Font.Medium
                color: root.colText
            }

            Item { Layout.fillWidth: true }

            StyledText {
                text: valueText
                font.pixelSize: Appearance.font.pixelSize.normal
                font.weight: Font.Bold
                font.family: Appearance.font.family.numbers
                color: graphColor
            }
        }

        // Graph (for CPU/RAM/Swap)
        Item {
            visible: showGraph && graphValues.length > 0
            Layout.fillWidth: true
            Layout.preferredHeight: 50

            Rectangle {
                anchors.fill: parent
                radius: 4
                color: Appearance.colors.colLayer1
            }

            Graph {
                anchors.fill: parent
                anchors.margins: 2

                // graphValues are already 0.0-1.0 fractions; pass them
                // directly so 11% RAM draws at 11% height, not normalized
                // to the history max.
                values: graphValues

                color: graphColor
                fillOpacity: 0.25
                alignment: Graph.Alignment.Right
            }
        }

        // Progress bar (for Disk/Temp)
        StyledProgressBar {
            visible: !showGraph && progressValue >= 0
            Layout.fillWidth: true
            value: progressValue
            highlightColor: progressColor
            trackColor: Appearance.colors.colSecondaryContainer
        }

        // Subtext
        StyledText {
            visible: subText !== ""
            Layout.fillWidth: true
            text: subText
            font.pixelSize: Appearance.font.pixelSize.smallest
            color: root.colTextSecondary
        }
    }

    component NetworkStats: ColumnLayout {
        id: netStats
        Layout.fillWidth: true
        spacing: 6

        readonly property string rxSpeed:
            formatSpeed(ResourceUsage.networkRxBytesPerSec)
        readonly property string txSpeed:
            formatSpeed(ResourceUsage.networkTxBytesPerSec)
        readonly property real scaleMax: {
            const rxHist = ResourceUsage.networkRxHistory ?? []
            const txHist = ResourceUsage.networkTxHistory ?? []
            let peak = 10240 // 10 KB/s baseline prevents flat-noise scaling spikes
            for (let i = 0; i < rxHist.length; ++i)
                peak = Math.max(peak, Number(rxHist[i]) || 0)
            for (let i = 0; i < txHist.length; ++i)
                peak = Math.max(peak, Number(txHist[i]) || 0)
            return peak * 1.15
        }

        function formatSpeed(bytesPerSec) {
            if (bytesPerSec < 1024) return bytesPerSec.toFixed(0) + " B/s"
            if (bytesPerSec < 1024 * 1024) return (bytesPerSec / 1024).toFixed(1) + " KB/s"
            return (bytesPerSec / (1024 * 1024)).toFixed(1) + " MB/s"
        }

        // Header with compact live Down/Up readouts
        RowLayout {
            Layout.fillWidth: true
            spacing: 6

            MaterialSymbol {
                text: "swap_vert"
                iconSize: 18
                color: Appearance.colors.colTertiary
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: Translation.tr("Network")
                font.pixelSize: Appearance.font.pixelSize.small
                font.weight: Font.Medium
                color: root.colText
                elide: Text.ElideRight
            }

            RowLayout {
                spacing: 2
                MaterialSymbol { text: "arrow_downward"; iconSize: 13; color: Appearance.colors.colPrimary }
                StyledText {
                    text: netStats.rxSpeed
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.DemiBold
                    font.family: Appearance.font.family.numbers
                    font.features: ({ "tnum": 1 })
                    color: Appearance.colors.colPrimary
                }
            }

            RowLayout {
                spacing: 2
                MaterialSymbol { text: "arrow_upward"; iconSize: 13; color: Appearance.colors.colTertiary }
                StyledText {
                    text: netStats.txSpeed
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.DemiBold
                    font.family: Appearance.font.family.numbers
                    font.features: ({ "tnum": 1 })
                    color: Appearance.colors.colTertiary
                }
            }
        }

        // Dual-series Graph (Download + Upload)
        DualLineGraph {
            graphObjectName: "sysmonNetworkGraph"
            primaryValues: ResourceUsage.networkRxHistory
            secondaryValues: ResourceUsage.networkTxHistory
            showSecondary: true
            scaleCap: Math.max(10240, netStats.scaleMax)
            primaryColor: Appearance.colors.colPrimary
            secondaryColor: Appearance.colors.colTertiary
        }

        // Legend + current auto-scale ceiling
        RowLayout {
            Layout.fillWidth: true
            spacing: 10

            RowLayout {
                spacing: 4
                Rectangle {
                    width: 6; height: 6; radius: 3
                    color: Appearance.colors.colPrimary
                }
                StyledText {
                    text: Translation.tr("Down")
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    color: root.colTextSecondary
                }
            }

            RowLayout {
                spacing: 4
                Rectangle {
                    width: 6; height: 6; radius: 3
                    color: Appearance.colors.colTertiary
                }
                StyledText {
                    text: Translation.tr("Up")
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    color: root.colTextSecondary
                }
            }

            Item { Layout.fillWidth: true }

            StyledText {
                text: Translation.tr("Peak") + ": " + netStats.formatSpeed(netStats.scaleMax)
                font.pixelSize: Appearance.font.pixelSize.smallest
                font.family: Appearance.font.family.numbers
                font.features: ({ "tnum": 1 })
                color: root.colTextSecondary
            }
        }
    }
}
