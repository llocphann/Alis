import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks

import QtQuick
import QtQuick.Layouts

Item {
    id: root

    readonly property bool abyss: Config.options?.panelFamily === "abyss"
    // Detail cards share the field's palette; neutral Material fills remain
    // available for the other supported panel families.
    readonly property color cardColor: abyss
        ? ColorUtils.mix(AbyssStyle.contentLayer, AbyssStyle.accent, .88)
        : Appearance.colors.colSurfaceContainerHigh
    readonly property color ink: abyss
        ? ColorUtils.ensureReadable(AbyssStyle.textColor, cardColor, 4.5)
        : Appearance.colors.colOnSurface
    readonly property color mutedInk: abyss
        ? ColorUtils.readableSubtext(ink, cardColor, .7)
        : Appearance.colors.colOnSurfaceVariant
    readonly property color accent: abyss ? AbyssStyle.accent : Appearance.colors.colPrimary
    readonly property color outline: abyss ? Qt.alpha(ink, .2) : Appearance.colors.colOutlineVariant
    readonly property color softAccentBg: ColorUtils.applyAlpha(root.accent, Appearance.m3colors.darkmode ? 0.16 : 0.14)
    readonly property color softTrackBg: ColorUtils.applyAlpha(root.ink, Appearance.m3colors.darkmode ? 0.12 : 0.10)
    readonly property color subtleDivider: ColorUtils.applyAlpha(root.ink, 0.12)
    readonly property color uvBadgeColor: ColorUtils.ensureReadable(root.accent, root.cardColor, 4.5)

    property bool compact: false
    property bool verticalLayout: false
    readonly property real compactBreakpoint: 900
    readonly property real panelWidth: root.compact ? 344 : 372
    readonly property real orbitHeight: root.compact ? 250 : 276
    readonly property real detailContentHeight: Math.max(
        root.compact ? 228 : 248,
        detailColumn.implicitHeight + (root.compact ? 20 : 24))
    readonly property real panelHeight: root.verticalLayout
        ? (root.orbitHeight + 13 + root.detailContentHeight)
        : Math.max(root.orbitHeight, root.detailContentHeight)
    readonly property real orbitalInset: root.compact ? 6 : 8
    readonly property real orbitalRightInset: root.orbitalInset
    property date now: new Date()
    readonly property real sunProgress: {
        const sunrise = root.timeToMinutes(Weather.data?.sunrise)
        const sunset = root.timeToMinutes(Weather.data?.sunset)
        const current = root.now.getHours() * 60 + root.now.getMinutes()
        if (sunrise < 0 || sunset <= sunrise)
            return 0.5
        return Math.max(0, Math.min(1, (current - sunrise) / (sunset - sunrise)))
    }

    implicitWidth: root.verticalLayout ? root.panelWidth : (root.panelWidth * 2 + 13)
    implicitHeight: root.panelHeight

    function timeToMinutes(value): int {
        const match = String(value ?? "").trim()
            .match(/^(\d{1,2}):(\d{2})(?:\s*([AP]M))?/i)
        if (!match)
            return -1

        let hour = parseInt(match[1], 10)
        const minute = parseInt(match[2], 10)
        const suffix = String(match[3] ?? "").toUpperCase()
        if (suffix === "AM")
            hour = hour === 12 ? 0 : hour
        else if (suffix === "PM")
            hour = hour === 12 ? 12 : hour + 12
        if (isNaN(hour) || isNaN(minute))
            return -1
        return hour * 60 + minute
    }

    function parsePercentRatio(value): real {
        const match = String(value ?? "").match(/(-?\d+(?:\.\d+)?)/)
        if (!match)
            return -1
        const num = parseFloat(match[1])
        return isNaN(num) ? -1 : Math.max(0, Math.min(1, num / 100.0))
    }

    function parseUvRatio(value): real {
        const match = String(value ?? "").match(/(-?\d+(?:\.\d+)?)/)
        if (!match)
            return -1
        const num = parseFloat(match[1])
        return isNaN(num) ? -1 : Math.max(0, Math.min(1, num / 11.0))
    }

    function uvLevelLabel(value): string {
        const match = String(value ?? "").match(/(-?\d+(?:\.\d+)?)/)
        if (!match)
            return ""
        const num = parseFloat(match[1])
        if (isNaN(num))
            return ""
        if (num < 3)
            return Translation.tr("Low")
        if (num < 6)
            return Translation.tr("Moderate")
        if (num < 8)
            return Translation.tr("High")
        if (num < 11)
            return Translation.tr("Very high")
        return Translation.tr("Extreme")
    }

    readonly property string daylightDurationText: {
        const sunrise = root.timeToMinutes(Weather.data?.sunrise)
        const sunset = root.timeToMinutes(Weather.data?.sunset)
        if (sunrise < 0 || sunset <= sunrise)
            return Translation.tr("Daylight")
        const totalMins = sunset - sunrise
        const hrs = Math.floor(totalMins / 60)
        const mins = totalMins % 60
        return hrs + "h " + mins + "m"
    }

    Timer {
        interval: 30000
        repeat: true
        running: root.visible && root.width > 0 && root.height > 0
        onTriggered: root.now = new Date()
    }

    Item {
        id: weatherViewport
        anchors.fill: parent
        clip: true
        readonly property real viewportW: width > 0 ? width : root.implicitWidth
        readonly property real viewportH: height > 0 ? height : root.implicitHeight

    Rectangle {
        id: timeWeatherPanel
        x: 0
        y: 0
        width: root.verticalLayout ? weatherViewport.viewportW : root.panelWidth
        height: root.verticalLayout ? root.orbitHeight : weatherViewport.viewportH
        radius: Appearance.rounding.large
        color: "transparent"


        Loader {
            id: orbitalTimeline
            anchors {
                fill: parent
                leftMargin: root.orbitalInset
                rightMargin: root.orbitalRightInset
                topMargin: root.orbitalInset
                bottomMargin: root.orbitalInset
            }
            sourceComponent:Config.options?.panelFamily === "abyss" ? abyssOrbit : materialOrbit
        }
        Component { id:abyssOrbit;AbyssOrbitalWeather { now:root.now } }
        Component {
            id:materialOrbit
            OrbitalWeather {
                now: root.now
                liquidMode: true
                liquidAnimationActive: root.visible
            }
        }
    }

    Rectangle {
        id: sectionDivider
        x: root.verticalLayout ? 24 : (root.panelWidth + 6)
        y: root.verticalLayout
            ? (root.orbitHeight + 6)
            : Math.round((weatherViewport.viewportH - height) / 2)
        width: root.verticalLayout ? Math.max(120, weatherViewport.viewportW - 48) : 1
        height: root.verticalLayout
            ? 1
            : Math.max(120, Math.min(weatherViewport.viewportH - 40, weatherViewport.viewportH - 56))
        color: Appearance.colors.colPrimary
        opacity: 0.16
    }

    Rectangle {
        id: detailPanel
        x: root.verticalLayout ? 0 : (root.panelWidth + 13)
        y: root.verticalLayout ? (root.orbitHeight + 13) : 0
        width: root.verticalLayout
            ? weatherViewport.viewportW
            : Math.max(root.panelWidth, weatherViewport.viewportW - x)
        height: root.verticalLayout
            ? Math.max(root.detailContentHeight, weatherViewport.viewportH - y)
            : weatherViewport.viewportH
        radius: Appearance.rounding.small
        color: "transparent"

        ColumnLayout {
            id: detailColumn
            anchors {
                fill: parent
                leftMargin: root.compact ? 10 : 12
                rightMargin: root.compact ? 10 : 12
                topMargin: root.compact ? 10 : 12
                bottomMargin: root.compact ? 10 : 12
            }
            spacing: root.compact ? 6 : 7

            // Modern Hero Summary
            RowLayout {
                id: detailSummary
                Layout.fillWidth: true
                Layout.preferredHeight: root.compact ? 42 : 46
                spacing: root.compact ? 8 : 10

                Rectangle {
                    Layout.preferredWidth: root.compact ? 38 : 42
                    Layout.preferredHeight: root.compact ? 38 : 42
                    Layout.alignment: Qt.AlignVCenter
                    radius: 12
                    color: root.softAccentBg

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: Icons.getWeatherIcon(
                            Weather.data?.wCode,
                            Weather.isNightNow()) ?? "cloud"
                        iconSize: root.compact ? 22 : 24
                        color: root.accent
                    }
                }

                ColumnLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: -1

                    StyledText {
                        text: Weather.data?.temp ?? "--°"
                        color: root.ink
                        font {
                            pixelSize: root.compact ? 24 : 26
                            weight: Font.DemiBold
                            family: Appearance.font.family.numbers
                            features: ({ "tnum": 1 })
                        }
                    }

                    StyledText {
                        readonly property string hiLoSuffix:
                            (Weather.data?.tempMax && Weather.data?.tempMin)
                                ? (" · " + Weather.data.tempMax + "/" + Weather.data.tempMin)
                                : ""
                        text: Translation.tr("Feels like %1")
                            .arg(Weather.data?.tempFeelsLike ?? "--°") + hiLoSuffix
                        color: root.mutedInk
                        font.pixelSize: Appearance.font.pixelSize.smaller
                    }
                }

                Item { Layout.fillWidth: true }

                ColumnLayout {
                    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                    spacing: 2

                    StyledText {
                        Layout.alignment: Qt.AlignRight
                        text: Weather.data?.description ?? ""
                        color: root.ink
                        font {
                            pixelSize: Appearance.font.pixelSize.normal
                            weight: Font.DemiBold
                        }
                        elide: Text.ElideRight
                        Layout.maximumWidth: root.compact ? 126 : 140
                    }

                    RowLayout {
                        Layout.alignment: Qt.AlignRight
                        spacing: 6

                        RowLayout {
                            visible: Weather.showVisibleCity
                            spacing: 2
                            MaterialSymbol {
                                text: "location_on"
                                iconSize: 11
                                color: root.mutedInk
                            }
                            StyledText {
                                text: Weather.visibleCity
                                color: root.mutedInk
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                elide: Text.ElideRight
                                Layout.maximumWidth: root.compact ? 72 : 84
                            }
                        }

                        RowLayout {
                            spacing: 3
                            MaterialSymbol {
                                text: "schedule"
                                iconSize: 11
                                color: root.mutedInk
                            }
                            StyledText {
                                text: Weather.data?.lastRefresh ?? "--:--"
                                color: root.mutedInk
                                font {
                                    pixelSize: Appearance.font.pixelSize.smallest
                                    family: Appearance.font.family.numbers
                                    features: ({ "tnum": 1 })
                                }
                            }
                            StyledToolTip {
                                text: Translation.tr("Last refresh: %1")
                                    .arg(Weather.data?.lastRefresh ?? "--:--")
                            }
                        }
                    }
                }
            }

            // 2x2 Metric Tiles
            GridLayout {
                id: primaryMetrics
                Layout.fillWidth: true
                columns: 2
                columnSpacing: 6
                rowSpacing: root.compact ? 4 : 6
                uniformCellWidths: true

                PrimaryMetric {
                    title: Translation.tr("Humidity")
                    symbol: "humidity_low"
                    value: Weather.data?.humidity ?? "--"
                    progressRatio: root.parsePercentRatio(Weather.data?.humidity)
                }
                PrimaryMetric {
                    title: Translation.tr("Wind")
                    symbol: "air"
                    value: ((Weather.data?.windDir ?? "") + " "
                        + (Weather.data?.wind ?? "--")).trim()
                }
                PrimaryMetric {
                    title: Translation.tr("Precipitation")
                    symbol: "rainy_light"
                    value: Weather.data?.precip ?? "--"
                }
                PrimaryMetric {
                    title: Translation.tr("UV Index")
                    symbol: "wb_sunny"
                    value: Weather.data?.uv ?? "--"
                    badgeText: root.uvLevelLabel(Weather.data?.uv)
                    progressRatio: root.parseUvRatio(Weather.data?.uv)
                }
            }

            // Sleek Atmospheric Strip
            Rectangle {
                id: secondaryStrip
                objectName: "weatherSecondaryMetrics"
                Layout.fillWidth: true
                implicitHeight: root.compact ? 32 : 34
                radius: 12
                color: root.cardColor

                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 10
                    anchors.rightMargin: 10
                    spacing: 8

                    SecondaryMetric {
                        Layout.fillWidth: true
                        title: Translation.tr("Visibility")
                        symbol: "visibility"
                        value: Weather.data?.visib ?? "--"
                    }

                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 16
                        color: root.subtleDivider
                    }

                    SecondaryMetric {
                        Layout.fillWidth: true
                        title: Translation.tr("Pressure")
                        symbol: "readiness_score"
                        value: Weather.data?.press ?? "--"
                    }
                }
            }

            // Curved Daylight Arc Timeline
            Rectangle {
                id: sunTimeline
                objectName: "weatherSunTimeline"
                Layout.fillWidth: true
                implicitHeight: root.compact ? 54 : 58
                radius: 12
                color: root.cardColor

                onColorChanged: sunArcCanvas.repaint()

                Canvas {
                    id: sunArcCanvas
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        leftMargin: 12
                        rightMargin: 12
                        topMargin: 6
                    }
                    height: root.compact ? 24 : 26
                    antialiasing: true

                    function repaint(): void {
                        if (visible && available && width > 0 && height > 0)
                            requestPaint()
                    }

                    onVisibleChanged: repaint()
                    onAvailableChanged: repaint()
                    onWidthChanged: repaint()
                    onHeightChanged: repaint()

                    Connections {
                        target: root
                        function onSunProgressChanged(): void { sunArcCanvas.repaint() }
                        function onAccentChanged(): void { sunArcCanvas.repaint() }
                        function onInkChanged(): void { sunArcCanvas.repaint() }
                        function onCardColorChanged(): void { sunArcCanvas.repaint() }
                    }

                    onPaint: {
                        const ctx = getContext("2d")
                        if (!ctx || width <= 8 || height <= 8)
                            return
                        ctx.clearRect(0, 0, width, height)

                        const padX = 5
                        const x0 = padX
                        const x1 = width - padX
                        const cx = width * 0.5
                        const baseY = height - 4
                        // Quadratic Bezier control Y so apex sits near y=3
                        const ctrlY = 6 - baseY

                        // Subtle horizon baseline
                        ctx.strokeStyle = root.subtleDivider.toString()
                        ctx.lineWidth = 1
                        ctx.beginPath()
                        ctx.moveTo(x0, baseY + 0.5)
                        ctx.lineTo(x1, baseY + 0.5)
                        ctx.stroke()

                        // Background full daylight arc
                        ctx.strokeStyle = root.softTrackBg.toString()
                        ctx.lineWidth = 2
                        ctx.lineCap = "round"
                        ctx.beginPath()
                        ctx.moveTo(x0, baseY)
                        ctx.quadraticCurveTo(cx, ctrlY, x1, baseY)
                        ctx.stroke()

                        const t = Math.max(0, Math.min(1, root.sunProgress))
                        function evalX(u) {
                            return (1 - u) * (1 - u) * x0 + 2 * (1 - u) * u * cx + u * u * x1
                        }
                        function evalY(u) {
                            return (1 - u) * (1 - u) * baseY + 2 * (1 - u) * u * ctrlY + u * u * baseY
                        }

                        // Elapsed daylight arc segment
                        if (t > 0.01) {
                            ctx.strokeStyle = root.accent.toString()
                            ctx.lineWidth = 2.4
                            ctx.lineCap = "round"
                            ctx.beginPath()
                            ctx.moveTo(x0, baseY)
                            const steps = 24
                            for (let s = 1; s <= steps; ++s) {
                                const u = (t * s) / steps
                                ctx.lineTo(evalX(u), evalY(u))
                            }
                            ctx.stroke()
                        }

                        // Solar orb on curve with soft halo
                        const px = evalX(t)
                        const py = evalY(t)
                        ctx.fillStyle = ColorUtils.applyAlpha(root.accent, 0.25).toString()
                        ctx.beginPath()
                        ctx.arc(px, py, 5.5, 0, Math.PI * 2)
                        ctx.fill()

                        ctx.fillStyle = root.accent.toString()
                        ctx.beginPath()
                        ctx.arc(px, py, 3.2, 0, Math.PI * 2)
                        ctx.fill()

                        ctx.strokeStyle = root.cardColor.toString()
                        ctx.lineWidth = 1
                        ctx.stroke()
                    }
                }

                RowLayout {
                    anchors {
                        left: parent.left
                        right: parent.right
                        bottom: parent.bottom
                        leftMargin: 10
                        rightMargin: 10
                        bottomMargin: root.compact ? 5 : 6
                    }
                    spacing: 6

                    RowLayout {
                        spacing: 4
                        MaterialSymbol {
                            text: "wb_twilight"
                            iconSize: 14
                            color: root.accent
                        }
                        StyledText {
                            text: Weather.data?.sunrise ?? "--:--"
                            color: root.ink
                            font {
                                pixelSize: Appearance.font.pixelSize.smaller
                                weight: Font.Medium
                                family: Appearance.font.family.numbers
                                features: ({ "tnum": 1 })
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    StyledText {
                        text: root.daylightDurationText
                        color: root.mutedInk
                        font {
                            pixelSize: Appearance.font.pixelSize.smallest
                            weight: Font.Medium
                        }
                    }

                    Item { Layout.fillWidth: true }

                    RowLayout {
                        spacing: 4
                        StyledText {
                            text: Weather.data?.sunset ?? "--:--"
                            color: root.ink
                            font {
                                pixelSize: Appearance.font.pixelSize.smaller
                                weight: Font.Medium
                                family: Appearance.font.family.numbers
                                features: ({ "tnum": 1 })
                            }
                        }
                        MaterialSymbol {
                            text: "bedtime"
                            iconSize: 14
                            color: root.accent
                        }
                    }
                }
            }
        }
    }
    }

    component PrimaryMetric: Rectangle {
        id: primaryMetric
        objectName: "weatherPrimaryMetric"
        required property string title
        required property string symbol
        required property string value
        property string badgeText: ""
        property real progressRatio: -1

        Layout.fillWidth: true
        implicitHeight: root.compact ? 36 : 42
        radius: 12
        color: root.cardColor
        clip: true

        RowLayout {
            anchors {
                fill: parent
                leftMargin: 8
                rightMargin: 9
            }
            spacing: 8

            Rectangle {
                Layout.preferredWidth: root.compact ? 24 : 26
                Layout.preferredHeight: root.compact ? 24 : 26
                Layout.alignment: Qt.AlignVCenter
                radius: 8
                color: root.softAccentBg

                MaterialSymbol {
                    anchors.centerIn: parent
                    text: primaryMetric.symbol
                    iconSize: root.compact ? 14 : 15
                    color: root.accent
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignVCenter
                spacing: 0

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: primaryMetric.title
                        color: root.mutedInk
                        font {
                            pixelSize: Appearance.font.pixelSize.smallest
                            weight: Font.Medium
                        }
                        elide: Text.ElideRight
                    }

                    StyledText {
                        visible: primaryMetric.badgeText.length > 0
                        text: primaryMetric.badgeText
                        color: root.uvBadgeColor
                        font {
                            pixelSize: Appearance.font.pixelSize.smallest
                            weight: Font.DemiBold
                        }
                    }
                }

                StyledText {
                    Layout.fillWidth: true
                    text: primaryMetric.value
                    color: root.ink
                    font {
                        pixelSize: Appearance.font.pixelSize.small
                        weight: Font.DemiBold
                        family: Appearance.font.family.numbers
                        features: ({ "tnum": 1 })
                    }
                    elide: Text.ElideRight
                }
            }
        }

        // Subtle 2px bottom inset metric indicator bar (Humidity & UV Index)
        Rectangle {
            visible: primaryMetric.progressRatio >= 0
            anchors {
                left: parent.left
                right: parent.right
                bottom: parent.bottom
                leftMargin: 10
                rightMargin: 10
                bottomMargin: 2
            }
            height: 2
            radius: 1
            color: root.softTrackBg

            Rectangle {
                width: Math.max(0, Math.min(parent.width, parent.width * Math.max(0, primaryMetric.progressRatio)))
                height: parent.height
                radius: 1
                color: root.accent
            }
        }
    }

    component SecondaryMetric: RowLayout {
        id: secondaryMetric
        required property string title
        required property string symbol
        required property string value
        spacing: 5

        MaterialSymbol {
            text: secondaryMetric.symbol
            iconSize: 14
            color: root.accent
        }

        StyledText {
            text: secondaryMetric.title
            color: root.mutedInk
            font.pixelSize: Appearance.font.pixelSize.smallest
            elide: Text.ElideRight
        }

        Item { Layout.fillWidth: true }

        StyledText {
            text: secondaryMetric.value
            color: root.ink
            font {
                pixelSize: Appearance.font.pixelSize.smaller
                weight: Font.DemiBold
                family: Appearance.font.family.numbers
                features: ({ "tnum": 1 })
            }
        }
    }
}
