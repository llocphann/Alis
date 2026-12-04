pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.common.widgets.widgetCanvas
import qs.modules.background.widgets

AbstractBackgroundWidget {
    id: root

    configEntryName: "github"
    defaultConfig: ({
        placementStrategy: "free",
        username: "",
        range: "6m",
        showStats: true,
        contentWidth: 360,
        contentHeight: 196,
        widgetScale: 100,
        widgetOpacity: 100,
        showBackground: true,
        useBlur: false,
        showBorder: true,
        backgroundOpacity: 0.78,
        borderWidth: 1,
        borderOpacity: 0.18,
        cornerRadius: -1,
        colorMode: "auto",
        dim: 0,
        behindSubject: false,
        x: 120,
        y: 340
    })

    readonly property int baseWidth: Math.max(260, Math.min(760, Number(root._readConfigKey("contentWidth") ?? 360)))
    readonly property int baseHeight: Math.max(150, Math.min(360, Number(root._readConfigKey("contentHeight") ?? 196)))
    implicitWidth: Math.round(root.baseWidth * root.scaleFactor)
    implicitHeight: Math.round(root.baseHeight * root.scaleFactor)
    resizableAxes: ({ width: "contentWidth", height: "contentHeight" })
    resizeMinWidth: 260
    resizeMinHeight: 150
    resizeMaxWidth: 760
    resizeMaxHeight: 360
    needsColText: true

    readonly property string overrideUsername: String(root._readConfigKey("username") ?? "").trim().replace(/^@+/, "")
    readonly property string username: root.overrideUsername.length > 0
        ? root.overrideUsername
        : String(Config.options?.dashboard?.github?.username ?? "").trim().replace(/^@+/, "")
    readonly property bool configured: root.username.length > 0
    readonly property string timeRange: {
        const r = String(root._readConfigKey("range") ?? "6m")
        return (r === "3m" || r === "6m" || r === "1y") ? r : "6m"
    }
    readonly property int weekSpan: root.timeRange === "3m" ? 13 : (root.timeRange === "1y" ? 52 : 26)
    readonly property string rangeBadge: root.timeRange === "3m" ? "3M" : (root.timeRange === "1y" ? "1Y" : "6M")
    readonly property string rangeSubtitle: root.timeRange === "3m"
        ? Translation.tr("Last 3 months")
        : (root.timeRange === "1y" ? Translation.tr("Last year") : Translation.tr("Last 6 months"))
    readonly property bool showStats: Boolean(root._readConfigKey("showStats") ?? true)

    readonly property var summary: GithubContributions.summaryFor(root.username)
    readonly property var weeks: GithubContributions.weeksFor(root.username, root.weekSpan)
    readonly property bool hasData: Boolean(root.summary.hasData) && root.weeks.length > 0
    readonly property bool loading: Boolean(root.summary.loading)
    readonly property int rangeTotal: root.timeRange === "3m"
        ? Number(root.summary.total3m ?? 0)
        : (root.timeRange === "1y" ? Number(root.summary.total1y ?? 0) : Number(root.summary.total6m ?? 0))

    readonly property color subSurfaceColor: root._isAbyssFamily
        ? root.widgetSubSurface
        : (root.widgetHasSurface
            ? ColorUtils.tonalStep(root.widgetPlateColor, root.widgetPlateIsDark ? 0.032 : -0.025, 1.04)
            : ColorUtils.applyAlpha(root.widgetInk, 0.08))
    readonly property color emptyCellColor: root._isAbyssFamily
        ? ColorUtils.applyAlpha(root.widgetInk, 0.10)
        : (root.widgetHasSurface
            ? ColorUtils.tonalStep(root.subSurfaceColor, root.widgetPlateIsDark ? 0.035 : -0.03, 1.02)
            : ColorUtils.applyAlpha(root.widgetInk, 0.14))
    readonly property color accentCellColor: root.widgetAccentVisible
    readonly property bool compactHeight: root.height < Math.round(174 * root.scaleFactor)
    readonly property bool narrowWidth: root.width < Math.round(300 * root.scaleFactor)
    readonly property bool compactStatChips: root.width < Math.round(332 * root.scaleFactor)

    function cycleRange(): void {
        const order = ["3m", "6m", "1y"]
        const idx = order.indexOf(root.timeRange)
        Config.setNestedValue("background.widgets.github.range", order[(idx + 1) % order.length])
    }

    function _ensureData(): void {
        const user = root.username.trim()
        if (user.length > 0 && root.visible && root.powerActive)
            GithubContributions.ensureLoaded(user, false)
    }

    onUsernameChanged: root._ensureData()
    onVisibleChanged: if (root.visible) root._ensureData()
    onPowerActiveChanged: if (root.powerActive) root._ensureData()
    Component.onCompleted: Qt.callLater(root._ensureData)

    // Refresh automatically every hour while active
    Timer {
        interval: 3600 * 1000
        repeat: true
        running: root.configured && root.visible && root.powerActive
        onTriggered: GithubContributions.ensureLoaded(root.username, false)
    }

    Connections {
        target: GithubContributions
        function onRevisionChanged(): void {
            if (heatmapCanvas.available)
                heatmapCanvas.requestPaint()
        }
    }

    editPopoverContent: Component {
        ColumnLayout {
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                Repeater {
                    model: [
                        { label: "3M", value: "3m" },
                        { label: "6M", value: "6m" },
                        { label: "1Y", value: "1y" }
                    ]
                    SelectionGroupButton {
                        required property var modelData
                        Layout.fillWidth: true
                        leftmost: true
                        rightmost: true
                        buttonText: modelData.label
                        toggled: root.timeRange === modelData.value
                        onClicked: Config.setNestedValue("background.widgets.github.range", modelData.value)
                    }
                }
            }

            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                SelectionGroupButton {
                    Layout.fillWidth: true
                    leftmost: true
                    rightmost: true
                    buttonIcon: "local_fire_department"
                    buttonText: Translation.tr("Stats")
                    toggled: root.showStats
                    onClicked: Config.setNestedValue("background.widgets.github.showStats", !root.showStats)
                }
                SelectionGroupButton {
                    Layout.fillWidth: true
                    leftmost: true
                    rightmost: true
                    buttonIcon: "refresh"
                    buttonText: Translation.tr("Refresh")
                    toggled: false
                    onClicked: if (root.configured) GithubContributions.refresh(root.username)
                }
            }
        }
    }

    HoverHandler {
        id: cardHover
    }

    WidgetSurface {
        id: surfaceBg
        anchors.fill: parent
        regionBrightness: root.regionBrightness
        surfaceRadius: root.cornerRadiusOverride >= 0 ? root.cornerRadiusOverride : root.widgetCardRadius
        surfaceOpacity: root.backgroundOpacity
        surfaceBorderWidth: root.borderWidth
        surfaceBorderOpacity: root.borderOpacity
        surfaceColor: root.widgetSurfaceInk
        colorMode: root.colorMode
        surfaceAccent: root.widgetAccent
        surfaceFill: root.widgetPlateColor
        surfaceUseBlur: root.effectiveBlur
        screenX: root.x
        screenY: root.y
        screenWidth: root.scaledScreenWidth
        screenHeight: root.scaledScreenHeight
        visible: root.backgroundOpacity > 0 || root.borderWidth > 0 || root.effectiveBlur
    }

    ColumnLayout {
        anchors.fill: parent
        anchors.margins: Math.round(14 * root.scaleFactor)
        spacing: Math.round(8 * root.scaleFactor)

        // ── Header Row ───────────────────────────────────────────────────
        RowLayout {
            Layout.fillWidth: true
            spacing: Math.round(8 * root.scaleFactor)

            Rectangle {
                implicitWidth: Math.round(28 * root.scaleFactor)
                implicitHeight: Math.round(28 * root.scaleFactor)
                radius: height / 2
                color: root._isAbyssFamily
                    ? root.widgetMedallionBg
                    : ColorUtils.applyAlpha(root.accentCellColor, 0.14)

                CustomIcon {
                    anchors.centerIn: parent
                    width: Math.round(16 * root.scaleFactor)
                    height: Math.round(16 * root.scaleFactor)
                    source: "github-symbolic.svg"
                    colorize: true
                    color: root.accentCellColor
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 0

                StyledText {
                    Layout.fillWidth: true
                    text: root.configured ? ("@" + root.username) : "GitHub"
                    color: root.widgetInk
                    font.pixelSize: Math.round(Appearance.font.pixelSize.small * root.scaleFactor)
                    font.weight: Font.DemiBold
                    elide: Text.ElideRight
                }

                StyledText {
                    Layout.fillWidth: true
                    visible: !root.narrowWidth
                    text: root.configured ? root.rangeSubtitle : Translation.tr("Contributions")
                    color: root.widgetInkMuted
                    font.pixelSize: Math.round(Appearance.font.pixelSize.smallest * root.scaleFactor)
                    elide: Text.ElideRight
                }
            }

            StyledText {
                visible: root.configured
                text: root.hasData
                    ? root.rangeTotal.toLocaleString(Qt.locale(), 'f', 0)
                    : (root.loading ? "…" : "—")
                color: root.accentCellColor
                font.family: Appearance.font.family.numbers
                font.pixelSize: Math.round(Appearance.font.pixelSize.large * root.scaleFactor)
                font.weight: Font.Bold
                font.features: ({ "tnum": 1 })
            }

            RippleButton {
                visible: root.configured
                implicitWidth: rangePillText.implicitWidth + Math.round(14 * root.scaleFactor)
                implicitHeight: Math.round(22 * root.scaleFactor)
                padding: 0
                buttonRadius: height / 2
                colBackground: root.subSurfaceColor
                colBackgroundHover: ColorUtils.tonalStep(root.subSurfaceColor, root.widgetPlateIsDark ? 0.04 : -0.04, 1.04)
                colRipple: ColorUtils.applyAlpha(root.accentCellColor, 0.16)
                onClicked: root.cycleRange()
                contentItem: StyledText {
                    id: rangePillText
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: root.rangeBadge
                    color: root.widgetInk
                    font.pixelSize: Math.round(Appearance.font.pixelSize.smallest * root.scaleFactor)
                    font.weight: Font.DemiBold
                }
                StyledToolTip { text: Translation.tr("Switch window (3M / 6M / 1Y)") }
            }

            RippleButton {
                visible: root.configured && (cardHover.hovered || root.loading || GlobalStates.widgetEditMode)
                implicitWidth: Math.round(24 * root.scaleFactor)
                implicitHeight: Math.round(24 * root.scaleFactor)
                padding: 0
                buttonRadius: height / 2
                enabled: !root.loading
                colBackground: "transparent"
                colBackgroundHover: root.subSurfaceColor
                colRipple: ColorUtils.applyAlpha(root.accentCellColor, 0.16)
                onClicked: GithubContributions.refresh(root.username)
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "refresh"
                    iconSize: Math.round(14 * root.scaleFactor)
                    color: root.widgetInkMuted
                }
                StyledToolTip { text: Translation.tr("Refresh contributions") }
            }
        }

        // ── Heatmap Surface ──────────────────────────────────────────────
        Rectangle {
            id: heatmapCard
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: Math.round(52 * root.scaleFactor)
            radius: root._isAbyssFamily
                ? root.widgetInnerRadius
                : Math.max(8, Math.round(10 * root.scaleFactor))
            color: root.subSurfaceColor

            // Unconfigured empty state
            ColumnLayout {
                anchors.centerIn: parent
                width: Math.max(0, parent.width - Math.round(24 * root.scaleFactor))
                visible: !root.configured
                spacing: Math.round(4 * root.scaleFactor)

                StyledText {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: Translation.tr("Set GitHub username in Settings")
                    color: root.widgetInkMuted
                    font.pixelSize: Math.round(Appearance.font.pixelSize.smaller * root.scaleFactor)
                    wrapMode: Text.WordWrap
                }
            }

            // Loading / Error state
            ColumnLayout {
                anchors.centerIn: parent
                width: Math.max(0, parent.width - Math.round(24 * root.scaleFactor))
                visible: root.configured && !root.hasData
                spacing: Math.round(6 * root.scaleFactor)

                Row {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: 4
                    Repeater {
                        model: 5
                        Rectangle {
                            required property int index
                            width: Math.round(10 * root.scaleFactor)
                            height: Math.round(10 * root.scaleFactor)
                            radius: 3
                            color: index === 0
                                ? root.emptyCellColor
                                : Qt.alpha(root.accentCellColor, 0.25 + 0.18 * index)
                        }
                    }
                }

                StyledText {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    text: root.loading
                        ? Translation.tr("Loading contributions…")
                        : Translation.tr("Contributions unavailable")
                    color: root.widgetInkMuted
                    font.pixelSize: Math.round(Appearance.font.pixelSize.smaller * root.scaleFactor)
                    elide: Text.ElideRight
                }
            }

            Canvas {
                id: heatmapCanvas
                visible: root.configured && root.hasData
                anchors.fill: parent
                anchors.margins: Math.round(8 * root.scaleFactor)

                property int hoveredCol: -1
                property int hoveredRow: -1
                property var hoveredDay: null
                property real _xOff: 0
                property real _yOff: 0
                property real _pitch: 8
                property real _cell: 6
                property int _cols: 0

                readonly property color cellColor: root.accentCellColor
                readonly property color emptyColor: root.emptyCellColor

                onAvailableChanged: if (visible && available) requestPaint()
                onCellColorChanged: if (visible && available) requestPaint()
                onEmptyColorChanged: if (visible && available) requestPaint()
                onWidthChanged: if (visible && available) requestPaint()
                onHeightChanged: if (visible && available) requestPaint()
                onHoveredColChanged: if (visible && available) requestPaint()
                onHoveredRowChanged: if (visible && available) requestPaint()

                Connections {
                    target: root
                    function onWeeksChanged(): void {
                        if (heatmapCanvas.available)
                            heatmapCanvas.requestPaint()
                    }
                }

                onPaint: {
                    const ctx = getContext("2d")
                    ctx.clearRect(0, 0, width, height)

                    const wk = root.weeks
                    if (!wk.length || width <= 0 || height <= 0)
                        return

                    const cols = wk.length
                    const pitch = Math.max(1.2, Math.min(
                        Math.round(14 * root.scaleFactor),
                        width / Math.max(1, cols),
                        height / 7.0))
                    const gap = Math.max(0.5, Math.min(2.2, pitch * 0.20))
                    const cell = Math.max(0.7, pitch - gap)
                    const gridW = cols * pitch - gap
                    const gridH = 7 * pitch - gap
                    const xOff = Math.max(0, (width - gridW) / 2)
                    const yOff = Math.max(0, (height - gridH) / 2)
                    const rad = Math.max(1.0, Math.min(3.0, cell * 0.30))

                    heatmapCanvas._xOff = xOff
                    heatmapCanvas._yOff = yOff
                    heatmapCanvas._pitch = pitch
                    heatmapCanvas._cell = cell
                    heatmapCanvas._cols = cols

                    for (let c = 0; c < cols; ++c) {
                        const week = wk[c] ?? []
                        for (let r = 0; r < week.length && r < 7; ++r) {
                            const day = week[r]
                            const level = Number(day?.level ?? 0)
                            ctx.fillStyle = level <= 0
                                ? heatmapCanvas.emptyColor
                                : Qt.alpha(heatmapCanvas.cellColor, 0.24 + 0.76 * Math.min(level, 4) / 4.0)
                            const cx = xOff + c * pitch
                            const cy = yOff + r * pitch
                            ctx.beginPath()
                            ctx.roundedRect(cx, cy, cell, cell, rad, rad)
                            ctx.fill()

                            if (c === heatmapCanvas.hoveredCol && r === heatmapCanvas.hoveredRow) {
                                ctx.strokeStyle = root.widgetInk
                                ctx.lineWidth = Math.max(1, cell * 0.14)
                                ctx.beginPath()
                                ctx.roundedRect(cx, cy, cell, cell, rad, rad)
                                ctx.stroke()
                            }
                        }
                    }
                }

                MouseArea {
                    id: heatmapHoverArea
                    anchors.fill: parent
                    enabled: heatmapCanvas.visible && !GlobalStates.widgetEditMode
                    hoverEnabled: true
                    acceptedButtons: Qt.NoButton

                    function _updateHover(mx: real, my: real): void {
                        const c = Math.floor((mx - heatmapCanvas._xOff) / Math.max(0.1, heatmapCanvas._pitch))
                        const r = Math.floor((my - heatmapCanvas._yOff) / Math.max(0.1, heatmapCanvas._pitch))
                        const wk = root.weeks
                        if (c >= 0 && c < wk.length && r >= 0 && r < (wk[c]?.length ?? 0)) {
                            heatmapCanvas.hoveredCol = c
                            heatmapCanvas.hoveredRow = r
                            heatmapCanvas.hoveredDay = wk[c][r]
                        } else {
                            heatmapCanvas.hoveredCol = -1
                            heatmapCanvas.hoveredRow = -1
                            heatmapCanvas.hoveredDay = null
                        }
                    }

                    onPositionChanged: mouse => _updateHover(mouse.x, mouse.y)
                    onEntered: _updateHover(mouseX, mouseY)
                    onExited: {
                        heatmapCanvas.hoveredCol = -1
                        heatmapCanvas.hoveredRow = -1
                        heatmapCanvas.hoveredDay = null
                    }
                }

                StyledToolTip {
                    position: "top"
                    extraVisibleCondition: heatmapHoverArea.containsMouse && heatmapCanvas.hoveredDay !== null
                    text: {
                        const d = heatmapCanvas.hoveredDay
                        if (!d)
                            return ""
                        const cnt = Number(d.count ?? 0)
                        const dateStr = String(d.date ?? "")
                        const countStr = cnt === 0
                            ? Translation.tr("No contributions")
                            : (cnt === 1 ? Translation.tr("1 contribution") : Translation.tr("%1 contributions").arg(cnt))
                        return dateStr.length > 0 ? (dateStr + " · " + countStr) : countStr
                    }
                }
            }
        }

        // ── Bottom Stats Row (Today / Streak / Best) ─────────────────────
        RowLayout {
            Layout.fillWidth: true
            visible: root.configured && root.hasData && root.showStats && !root.compactHeight
            spacing: Math.round(6 * root.scaleFactor)

            Repeater {
                model: [
                    {
                        icon: "today",
                        label: Translation.tr("Today"),
                        value: String(root.summary.todayCount ?? 0),
                        tint: root.widgetAccentVisible
                    },
                    {
                        icon: "local_fire_department",
                        label: Translation.tr("Streak"),
                        value: String(root.summary.currentStreak ?? 0) + "d",
                        tint: root.widgetAccent2Visible
                    },
                    {
                        icon: "emoji_events",
                        label: Translation.tr("Best"),
                        value: String(root.summary.maxDayCount ?? 0),
                        tint: root.widgetAccent3Visible
                    }
                ]

                delegate: Rectangle {
                    id: statChip
                    required property var modelData
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: Math.round(28 * root.scaleFactor)
                    radius: root._isAbyssFamily
                        ? root.widgetInnerRadius
                        : Math.max(7, Math.round(8 * root.scaleFactor))
                    color: root.subSurfaceColor
                    clip: true

                    Row {
                        anchors.centerIn: parent
                        spacing: Math.round(4 * root.scaleFactor)

                        MaterialSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: statChip.modelData.icon
                            iconSize: Math.round(13 * root.scaleFactor)
                            color: statChip.modelData.tint
                        }

                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: statChip.modelData.value
                            color: root.widgetInk
                            font.family: Appearance.font.family.numbers
                            font.pixelSize: Math.round(Appearance.font.pixelSize.smaller * root.scaleFactor)
                            font.weight: Font.DemiBold
                            font.features: ({ "tnum": 1 })
                        }

                        StyledText {
                            visible: !root.compactStatChips
                            anchors.verticalCenter: parent.verticalCenter
                            text: statChip.modelData.label
                            color: root.widgetInkMuted
                            font.pixelSize: Math.round(Appearance.font.pixelSize.smallest * root.scaleFactor)
                        }
                    }
                }
            }
        }
    }
}
