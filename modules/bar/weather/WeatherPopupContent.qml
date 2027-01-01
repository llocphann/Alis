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
    readonly property color _baseLayer: Qt.color(Appearance.colors.colLayer1Base).valid
        ? Appearance.colors.colLayer1Base
        : Appearance.colors.colLayer0Base
    readonly property bool _isDark: Qt.color(_baseLayer).hslLightness < 0.52
    readonly property real _tonalDir: Qt.color(_baseLayer).hslLightness > 0.86 ? -1 : 1

    // Stepped solid Abyss tonal surfaces anchored on colLayer1Base with gentle accent harmony
    readonly property color cardColor: abyss
        ? ColorUtils.applyAlpha(
            ColorUtils.mix(
                ColorUtils.tonalStep(_baseLayer, _tonalDir * 0.024, 1.05),
                AbyssStyle.accent,
                0.92
            ),
            Math.max(0.88, AbyssStyle.cardOpacity)
        )
        : Appearance.colors.colSurfaceContainerHigh
    readonly property color dialWellColor: ColorUtils.tonalStep(
        ColorUtils.applyAlpha(cardColor, 1.0),
        _tonalDir * (_isDark ? 0.032 : -0.026),
        1.04
    )
    readonly property color chipBg: ColorUtils.tonalStep(
        ColorUtils.applyAlpha(cardColor, 1.0),
        _tonalDir * 0.036,
        1.06
    )
    readonly property color ink: abyss
        ? ColorUtils.ensureReadable(AbyssStyle.textColor, cardColor, 5.5)
        : Appearance.colors.colOnSurface
    readonly property color mutedInk: abyss
        ? ColorUtils.readableSubtext(ink, cardColor, 0.72)
        : Appearance.colors.colOnSurfaceVariant
    readonly property color accent: ColorUtils.adaptAccent(
        abyss ? AbyssStyle.accent : Appearance.colors.colPrimary,
        cardColor,
        4.5
    )
    readonly property color surfaceAccent: ColorUtils.adaptAccent(
        abyss ? AbyssStyle.accent : Appearance.colors.colPrimary,
        _baseLayer,
        4.5
    )
    readonly property color surfaceInk: abyss
        ? ColorUtils.ensureReadable(AbyssStyle.textColor, _baseLayer, 5.5)
        : Appearance.colors.colOnLayer1
    readonly property color surfaceMutedInk: abyss
        ? ColorUtils.readableSubtext(surfaceInk, _baseLayer, 0.72)
        : Appearance.colors.colSubtext
    readonly property color outline: abyss ? Qt.alpha(ink, 0.14) : Appearance.colors.colOutlineVariant
    readonly property color softAccentBg: ColorUtils.applyAlpha(root.surfaceAccent, _isDark ? 0.16 : 0.13)
    readonly property color softTrackBg: ColorUtils.applyAlpha(root.ink, _isDark ? 0.14 : 0.12)
    readonly property color subtleDivider: ColorUtils.applyAlpha(root.ink, 0.12)
    readonly property color uvBadgeColor: ColorUtils.ensureReadable(root.uvSemanticColor, root.cardColor, 4.5)

    property bool compact: false
    property bool verticalLayout: false
    readonly property real compactBreakpoint: 900
    readonly property real panelWidth: root.compact ? 344 : 372
    readonly property real orbitHeight: root.compact ? 250 : 276
    readonly property real detailContentHeight: Math.max(
        root.compact ? 250 : 276,
        detailColumn.implicitHeight + (root.compact ? 20 : 22))
    readonly property real panelHeight: root.verticalLayout
        ? (root.orbitHeight + 13 + root.detailContentHeight)
        : Math.max(root.orbitHeight, root.detailContentHeight)
    readonly property real orbitalInset: root.compact ? 6 : 8
    readonly property real orbitalRightInset: root.orbitalInset
    property date now: new Date()

    readonly property bool isNightSky: {
        const sunrise = root.timeToMinutes(Weather.data?.sunrise)
        const sunset = root.timeToMinutes(Weather.data?.sunset)
        if (sunrise >= 0 && sunset > sunrise) {
            const current = root.now.getHours() * 60 + root.now.getMinutes()
            return current < sunrise || current >= sunset
        }
        const state = String(Weather.sunState ?? "")
        if (state === "night") return true
        if (state === "day") return false
        return Weather.isNightNow()
    }

    readonly property real sunProgress: {
        const sunrise = root.timeToMinutes(Weather.data?.sunrise)
        const sunset = root.timeToMinutes(Weather.data?.sunset)
        const current = root.now.getHours() * 60 + root.now.getMinutes()
        if (sunrise < 0 || sunset <= sunrise)
            return 0.5
        return Math.max(0, Math.min(1, (current - sunrise) / (sunset - sunrise)))
    }

    readonly property real nightProgress: {
        const sunrise = root.timeToMinutes(Weather.data?.sunrise)
        const sunset = root.timeToMinutes(Weather.data?.sunset)
        if (sunrise < 0 || sunset <= sunrise)
            return 0.5
        const current = root.now.getHours() * 60 + root.now.getMinutes()
        const nightDuration = (1440 - sunset) + sunrise
        if (nightDuration <= 0)
            return 0.5
        const elapsed = current >= sunset ? (current - sunset) : ((1440 - sunset) + current)
        return Math.max(0, Math.min(1, elapsed / nightDuration))
    }

    readonly property real tempCurrentNum: root.parseNumber(Weather.data?.temp, 24)
    readonly property real tempMinNum: root.parseNumber(Weather.data?.tempMin, root.tempCurrentNum - 4)
    readonly property real tempMaxNum: root.parseNumber(Weather.data?.tempMax, root.tempCurrentNum + 4)
    readonly property real thermalSpanRatio: {
        const span = root.tempMaxNum - root.tempMinNum
        if (!(span > 0.1))
            return 0.5
        return Math.max(0, Math.min(1, (root.tempCurrentNum - root.tempMinNum) / span))
    }
    readonly property real humidityRatio: Math.max(0, root.parsePercentRatio(Weather.data?.humidity))
    readonly property real uvNumber: root.parseNumber(Weather.data?.uv, 0)
    readonly property real uvRatio: Math.max(0, root.parseUvRatio(Weather.data?.uv))
    readonly property real windAngleDeg: root.compassToDegrees(Weather.data?.windDir)
    readonly property real precipAmountMm: root.parsePrecipMm(Weather.data?.precip)
    readonly property real pressureRatio: root.parsePressureRatio(Weather.data?.press)

    readonly property color humidityColor: ColorUtils.semanticStatus(root.accent, root.cardColor, 200, 0.58)
    readonly property color warmThermalColor: ColorUtils.semanticStatus(root.surfaceAccent, root._baseLayer, 26, 0.72)
    readonly property color coolThermalColor: ColorUtils.semanticStatus(root.surfaceAccent, root._baseLayer, 202, 0.62)
    readonly property color uvSemanticColor: {
        if (root.uvNumber >= 8)
            return ColorUtils.semanticStatus(root.accent, root.cardColor, 345, 0.68)
        if (root.uvNumber >= 6)
            return ColorUtils.semanticStatus(root.accent, root.cardColor, 24, 0.72)
        if (root.uvNumber >= 3)
            return ColorUtils.semanticStatus(root.accent, root.cardColor, 46, 0.68)
        return root.accent
    }
    readonly property color aqiStatusColor: {
        const aqi = root.parseNumber(Weather.airQuality?.aqi, -1)
        const isUs = String(Weather.airQuality?.scale ?? "") === "US AQI"
        if (aqi < 0) return root.accent
        const goodMax = isUs ? 50 : 20
        const fairMax = isUs ? 100 : 40
        const modMax = isUs ? 150 : 60
        if (aqi <= goodMax) return ColorUtils.semanticStatus(root.accent, root.cardColor, 145, 0.56)
        if (aqi <= fairMax) return ColorUtils.semanticStatus(root.accent, root.cardColor, 85, 0.58)
        if (aqi <= modMax) return ColorUtils.semanticStatus(root.accent, root.cardColor, 40, 0.68)
        return ColorUtils.semanticStatus(root.accent, root.cardColor, 5, 0.68)
    }

    implicitWidth: root.verticalLayout ? root.panelWidth : (root.panelWidth * 2 + 13)
    implicitHeight: root.panelHeight

    function parseNumber(value, fallback): real {
        const match = String(value ?? "").match(/(-?\d+(?:\.\d+)?)/)
        if (!match)
            return fallback
        const num = parseFloat(match[1])
        return isNaN(num) ? fallback : num
    }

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
        const num = root.parseNumber(value, -1)
        return num < 0 ? -1 : Math.max(0, Math.min(1, num / 100.0))
    }

    function parseUvRatio(value): real {
        const num = root.parseNumber(value, -1)
        return num < 0 ? -1 : Math.max(0, Math.min(1, num / 11.0))
    }

    function compassToDegrees(dir): real {
        const key = String(dir ?? "").trim().toUpperCase()
        const map = {
            "N": 0, "NNE": 22.5, "NE": 45, "ENE": 67.5,
            "E": 90, "ESE": 112.5, "SE": 135, "SSE": 157.5,
            "S": 180, "SSW": 202.5, "SW": 225, "WSW": 247.5,
            "W": 270, "WNW": 292.5, "NW": 315, "NNW": 337.5
        }
        return map[key] !== undefined ? map[key] : 0
    }

    function parsePrecipMm(value): real {
        const raw = String(value ?? "")
        const num = root.parseNumber(raw, 0)
        if (raw.toLowerCase().indexOf("in") >= 0)
            return Math.max(0, num * 25.4)
        return Math.max(0, num)
    }

    function parsePressureRatio(value): real {
        const raw = String(value ?? "")
        let num = root.parseNumber(raw, 1013)
        if (raw.toLowerCase().indexOf("inhg") >= 0)
            num = num * 33.8639
        // Standard sea-level barometric scale 980..1045 hPa
        return Math.max(0, Math.min(1, (num - 980) / 65.0))
    }

    function humidityTierLabel(value): string {
        const num = root.parseNumber(value, -1)
        if (num < 0) return ""
        if (num < 35) return Translation.tr("Dry")
        if (num <= 60) return Translation.tr("Ideal")
        if (num <= 78) return Translation.tr("Humid")
        return Translation.tr("Muggy")
    }

    function precipTierLabel(mm): string {
        if (mm <= 0.05) return Translation.tr("Dry")
        if (mm < 1.0) return Translation.tr("Trace")
        if (mm < 4.0) return Translation.tr("Light")
        if (mm < 12.0) return Translation.tr("Steady")
        return Translation.tr("Heavy")
    }

    function uvLevelLabel(value): string {
        const num = root.parseNumber(value, -1)
        if (num < 0) return ""
        if (num < 3) return Translation.tr("Low")
        if (num < 6) return Translation.tr("Moderate")
        if (num < 8) return Translation.tr("High")
        if (num < 11) return Translation.tr("Very high")
        return Translation.tr("Extreme")
    }

    readonly property string celestialCenterText: {
        if (root.isNightSky) {
            const phase = String(Weather.moonPhaseName ?? Translation.tr("Night"))
            const illum = Math.round(Number(Weather.moonIllumination ?? 0) * 100)
            return phase + " · " + illum + "%"
        }
        const sunrise = root.timeToMinutes(Weather.data?.sunrise)
        const sunset = root.timeToMinutes(Weather.data?.sunset)
        if (sunrise < 0 || sunset <= sunrise)
            return Translation.tr("Daylight")
        const current = root.now.getHours() * 60 + root.now.getMinutes()
        const rem = Math.max(0, sunset - current)
        if (rem > 0 && current >= sunrise) {
            const rh = Math.floor(rem / 60)
            const rm = rem % 60
            return rh > 0 ? (rh + "h " + rm + "m " + Translation.tr("left")) : (rm + "m " + Translation.tr("left"))
        }
        const totalMins = sunset - sunrise
        return Math.floor(totalMins / 60) + "h " + (totalMins % 60) + "m"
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
            sourceComponent: Config.options?.panelFamily === "abyss" ? abyssOrbit : materialOrbit
        }
        Component { id: abyssOrbit; AbyssOrbitalWeather { now: root.now } }
        Component {
            id: materialOrbit
            OrbitalWeather {
                now: root.now
                liquidMode: true
                liquidAnimationActive: root.visible
            }
        }
    }

    PopupPaneSeparator {
        id: sectionDivider
        objectName: "weatherSectionDivider"
        horizontal: root.verticalLayout
        variant: "weather"
        accentColor: root.accent
        inkColor: root.ink
        darkMode: root._isDark
        x: root.verticalLayout ? 24 : (root.panelWidth + 6)
        y: root.verticalLayout
            ? (root.orbitHeight + 6)
            : Math.round((weatherViewport.viewportH - height) / 2)
        width: root.verticalLayout
            ? (weatherViewport.viewportW > 24
                ? Math.max(Math.min(120, weatherViewport.viewportW - 24), weatherViewport.viewportW - 48)
                : 0)
            : 1
        height: root.verticalLayout
            ? 1
            : (weatherViewport.viewportH > 24
                ? Math.max(Math.min(120, weatherViewport.viewportH - 16), weatherViewport.viewportH - 48)
                : 0)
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
                topMargin: root.compact ? 9 : 10
                bottomMargin: root.compact ? 9 : 10
            }
            spacing: root.compact ? 6 : 7

            // ── 1. Frameless Editorial Atmospheric Hero ──────────────────────
            RowLayout {
                id: detailSummary
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.preferredHeight: root.compact ? 42 : 46
                spacing: root.compact ? 7 : 10

                // Borderless soft atmospheric weather emblem
                Rectangle {
                    Layout.preferredWidth: root.compact ? 36 : 40
                    Layout.preferredHeight: root.compact ? 36 : 40
                    Layout.alignment: Qt.AlignVCenter
                    radius: width / 2
                    color: root.softAccentBg

                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: Icons.getWeatherIcon(
                            Weather.data?.wCode,
                            root.isNightSky) ?? "cloud"
                        iconSize: root.compact ? 20 : 22
                        fill: 1
                        color: root.surfaceAccent
                    }
                }

                ColumnLayout {
                    Layout.alignment: Qt.AlignVCenter
                    Layout.minimumWidth: 0
                    spacing: 2

                    RowLayout {
                        Layout.minimumWidth: 0
                        spacing: root.compact ? 6 : 8

                        StyledText {
                            text: Weather.data?.temp ?? "--°"
                            color: root.surfaceInk
                            font {
                                pixelSize: root.compact ? 21 : 25
                                weight: Font.Bold
                                letterSpacing: -0.8
                                family: Appearance.font.family.numbers
                                features: ({ "tnum": 1 })
                            }
                        }

                        // Inline thermal spectrum pill (min° ━━●━━ max°)
                        RowLayout {
                            visible: Boolean(Weather.data?.tempMax && Weather.data?.tempMin)
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 4

                            StyledText {
                                text: Weather.data?.tempMin ?? ""
                                color: root.surfaceMutedInk
                                font {
                                    pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                                    weight: Font.Medium
                                    family: Appearance.font.family.numbers
                                    features: ({ "tnum": 1 })
                                }
                            }

                            Canvas {
                                id: thermalSpanCanvas
                                Layout.preferredWidth: root.compact ? 34 : 42
                                Layout.preferredHeight: 10
                                Layout.alignment: Qt.AlignVCenter
                                renderTarget: Canvas.Image
                                antialiasing: true

                                function repaint(): void {
                                    if (visible && available && width > 0 && height > 0)
                                        requestPaint()
                                }
                                onVisibleChanged: repaint()
                                onAvailableChanged: repaint()
                                onWidthChanged: repaint()

                                Connections {
                                    target: root
                                    function onThermalSpanRatioChanged(): void { thermalSpanCanvas.repaint() }
                                    function onCoolThermalColorChanged(): void { thermalSpanCanvas.repaint() }
                                    function onWarmThermalColorChanged(): void { thermalSpanCanvas.repaint() }
                                    function onSurfaceInkChanged(): void { thermalSpanCanvas.repaint() }
                                }

                                onPaint: {
                                    const ctx = getContext("2d")
                                    if (!ctx || width <= 6 || height <= 4) return
                                    ctx.clearRect(0, 0, width, height)
                                    const cy = height * 0.5
                                    const pad = 3.5
                                    const x0 = pad
                                    const x1 = width - pad
                                    const grad = ctx.createLinearGradient(x0, cy, x1, cy)
                                    grad.addColorStop(0.0, root.coolThermalColor.toString())
                                    grad.addColorStop(0.5, root.surfaceAccent.toString())
                                    grad.addColorStop(1.0, root.warmThermalColor.toString())

                                    ctx.strokeStyle = ColorUtils.applyAlpha(root.surfaceInk, 0.14).toString()
                                    ctx.lineWidth = 3.2
                                    ctx.lineCap = "round"
                                    ctx.beginPath()
                                    ctx.moveTo(x0, cy)
                                    ctx.lineTo(x1, cy)
                                    ctx.stroke()

                                    ctx.strokeStyle = grad
                                    ctx.lineWidth = 2.8
                                    ctx.lineCap = "round"
                                    ctx.beginPath()
                                    ctx.moveTo(x0, cy)
                                    ctx.lineTo(x1, cy)
                                    ctx.stroke()

                                    const mx = x0 + Math.max(0, Math.min(1, root.thermalSpanRatio)) * (x1 - x0)
                                    ctx.fillStyle = root._baseLayer.toString()
                                    ctx.beginPath()
                                    ctx.arc(mx, cy, 4.2, 0, Math.PI * 2)
                                    ctx.fill()

                                    ctx.fillStyle = root.surfaceInk.toString()
                                    ctx.beginPath()
                                    ctx.arc(mx, cy, 2.5, 0, Math.PI * 2)
                                    ctx.fill()
                                }
                            }

                            StyledText {
                                text: Weather.data?.tempMax ?? ""
                                color: root.surfaceMutedInk
                                font {
                                    pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                                    weight: Font.Medium
                                    family: Appearance.font.family.numbers
                                    features: ({ "tnum": 1 })
                                }
                            }
                        }
                    }

                    StyledText {
                        Layout.maximumWidth: root.compact ? 148 : 182
                        text: Translation.tr("Feels like %1")
                            .arg(Weather.data?.tempFeelsLike ?? "--°")
                        color: root.surfaceMutedInk
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        elide: Text.ElideRight
                    }
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignRight | Qt.AlignVCenter
                    spacing: 2

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 4

                        Item { Layout.fillWidth: true }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            horizontalAlignment: Text.AlignRight
                            text: Weather.data?.description ?? ""
                            color: root.surfaceInk
                            font {
                                pixelSize: root.compact ? Appearance.font.pixelSize.small : Appearance.font.pixelSize.normal
                                weight: Font.DemiBold
                            }
                            elide: Text.ElideRight
                        }

                        RippleButton {
                            id: refreshWeatherBtn
                            objectName: "weatherDetailRefreshBtn"
                            Layout.alignment: Qt.AlignVCenter
                            Layout.fillWidth: false
                            implicitWidth: 22
                            implicitHeight: 22
                            buttonRadius: 11
                            colBackground: "transparent"
                            colBackgroundHover: root.softAccentBg
                            onClicked: Weather.forceRefresh()
                            Accessible.name: Translation.tr("Refresh weather")

                            contentItem: Item {
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    text: "refresh"
                                    iconSize: 13
                                    color: root.surfaceMutedInk
                                }
                            }

                            StyledToolTip {
                                text: Translation.tr("Refresh weather · %1").arg(Weather.data?.lastRefresh ?? "--:--")
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 5

                        Item { Layout.fillWidth: true }

                        RowLayout {
                            visible: Weather.showVisibleCity
                            Layout.minimumWidth: 0
                            Layout.maximumWidth: root.compact ? 82 : 104
                            spacing: 2
                            MaterialSymbol {
                                text: "location_on"
                                iconSize: 11
                                color: root.surfaceMutedInk
                            }
                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: Weather.visibleCity
                                color: root.surfaceMutedInk
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                elide: Text.ElideRight
                            }
                        }

                        RowLayout {
                            Layout.fillWidth: false
                            spacing: 3
                            MaterialSymbol {
                                text: "schedule"
                                iconSize: 11
                                color: root.surfaceMutedInk
                            }
                            StyledText {
                                text: Weather.data?.lastRefresh ?? "--:--"
                                color: root.surfaceMutedInk
                                font {
                                    pixelSize: Appearance.font.pixelSize.smallest
                                    family: Appearance.font.family.numbers
                                    features: ({ "tnum": 1 })
                                }
                            }
                        }
                    }
                }
            }

            // ── 2. Elevated Day / Night Celestial Horizon Dome ───────────────
            Rectangle {
                id: sunTimeline
                objectName: "weatherSunTimeline"
                Layout.fillWidth: true
                implicitHeight: root.compact ? 56 : 62
                radius: 15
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
                        topMargin: 4
                    }
                    height: root.compact ? 29 : 33
                    renderTarget: Canvas.Image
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
                        function onNightProgressChanged(): void { sunArcCanvas.repaint() }
                        function onIsNightSkyChanged(): void { sunArcCanvas.repaint() }
                        function onAccentChanged(): void { sunArcCanvas.repaint() }
                        function onInkChanged(): void { sunArcCanvas.repaint() }
                        function onCardColorChanged(): void { sunArcCanvas.repaint() }
                    }

                    Connections {
                        target: Weather
                        function onMoonAgeChanged(): void { sunArcCanvas.repaint() }
                    }

                    onPaint: {
                        const ctx = getContext("2d")
                        if (!ctx || width <= 12 || height <= 8)
                            return
                        ctx.clearRect(0, 0, width, height)

                        const padX = 8
                        const x0 = padX
                        const x1 = width - padX
                        const cx = width * 0.5
                        const baseY = height - 4
                        const apexY = root.compact ? 7 : 8
                        const ctrlY = 2 * apexY - baseY

                        function evalX(u) {
                            return (1 - u) * (1 - u) * x0 + 2 * (1 - u) * u * cx + u * u * x1
                        }
                        function evalY(u) {
                            return (1 - u) * (1 - u) * baseY + 2 * (1 - u) * u * ctrlY + u * u * baseY
                        }

                        // Soft tapered horizon baseline
                        const baseGrad = ctx.createLinearGradient(x0, baseY, x1, baseY)
                        baseGrad.addColorStop(0.0, ColorUtils.applyAlpha(root.ink, 0.0).toString())
                        baseGrad.addColorStop(0.15, root.subtleDivider.toString())
                        baseGrad.addColorStop(0.85, root.subtleDivider.toString())
                        baseGrad.addColorStop(1.0, ColorUtils.applyAlpha(root.ink, 0.0).toString())
                        ctx.strokeStyle = baseGrad
                        ctx.lineWidth = 1
                        ctx.beginPath()
                        ctx.moveTo(x0, baseY + 0.5)
                        ctx.lineTo(x1, baseY + 0.5)
                        ctx.stroke()

                        if (root.isNightSky) {
                            ctx.save()
                            ctx.strokeStyle = ColorUtils.applyAlpha(root.ink, 0.16).toString()
                            ctx.lineWidth = 1.4
                            ctx.setLineDash([2.5, 4.5])
                            ctx.beginPath()
                            ctx.moveTo(x0, baseY)
                            ctx.quadraticCurveTo(cx, ctrlY, x1, baseY)
                            ctx.stroke()
                            ctx.restore()

                            const stars = [
                                [0.16, 0.34, 1.0],
                                [0.29, 0.22, 1.3],
                                [0.71, 0.24, 1.2],
                                [0.84, 0.38, 0.9],
                                [0.42, 0.45, 0.9],
                                [0.60, 0.42, 1.0]
                            ]
                            ctx.fillStyle = ColorUtils.applyAlpha(root.ink, 0.32).toString()
                            for (let si = 0; si < stars.length; si++) {
                                ctx.beginPath()
                                ctx.arc(x0 + (x1 - x0) * stars[si][0], baseY * stars[si][1], stars[si][2], 0, Math.PI * 2)
                                ctx.fill()
                            }

                            const nt = 0.14 + Math.max(0, Math.min(1, root.nightProgress)) * 0.72
                            const mr = root.compact ? 6.0 : 6.8
                            const mx = evalX(nt)
                            const my = Math.max(mr + 3.6, evalY(nt))

                            ctx.fillStyle = ColorUtils.applyAlpha(root.accent, 0.16).toString()
                            ctx.beginPath()
                            ctx.arc(mx, my, mr + 3.2, 0, Math.PI * 2)
                            ctx.fill()

                            ctx.fillStyle = ColorUtils.applyAlpha(root.ink, 0.18).toString()
                            ctx.beginPath()
                            ctx.arc(mx, my, mr, 0, Math.PI * 2)
                            ctx.fill()

                            const synodic = 29.530588853
                            const phase = ((Number(Weather.moonAge ?? 14.76) % synodic) + synodic) % synodic / synodic
                            const waxing = phase <= 0.5
                            const k = Math.cos(phase * Math.PI * 2)

                            ctx.save()
                            ctx.beginPath()
                            ctx.arc(mx, my, mr, 0, Math.PI * 2)
                            ctx.clip()

                            ctx.fillStyle = root.accent.toString()
                            ctx.beginPath()
                            if (waxing)
                                ctx.arc(mx, my, mr, -Math.PI / 2, Math.PI / 2, false)
                            else
                                ctx.arc(mx, my, mr, Math.PI / 2, -Math.PI / 2, false)
                            const rx = Math.abs(k) * mr
                            const steps = 18
                            for (let s = 0; s <= steps; s++) {
                                const theta = (waxing ? (Math.PI / 2 - (s / steps) * Math.PI) : (-Math.PI / 2 + (s / steps) * Math.PI))
                                const sign = waxing ? (k >= 0 ? 1 : -1) : (k >= 0 ? -1 : 1)
                                const tx = mx + sign * rx * Math.cos(theta)
                                const ty = my + mr * Math.sin(theta)
                                ctx.lineTo(tx, ty)
                            }
                            ctx.closePath()
                            ctx.fill()
                            ctx.restore()

                            ctx.strokeStyle = ColorUtils.applyAlpha(root.accent, 0.55).toString()
                            ctx.lineWidth = 0.9
                            ctx.beginPath()
                            ctx.arc(mx, my, mr, 0, Math.PI * 2)
                            ctx.stroke()
                            return
                        }

                        // Daytime vertical-fade solar dome fill under elapsed arc
                        const t = Math.max(0, Math.min(1, root.sunProgress))
                        if (t > 0.02) {
                            const domeGrad = ctx.createLinearGradient(cx, apexY, cx, baseY)
                            domeGrad.addColorStop(0.0, ColorUtils.applyAlpha(root.accent, root._isDark ? 0.22 : 0.18).toString())
                            domeGrad.addColorStop(1.0, ColorUtils.applyAlpha(root.accent, 0.0).toString())
                            ctx.fillStyle = domeGrad
                            ctx.beginPath()
                            ctx.moveTo(x0, baseY)
                            const fillSteps = 22
                            for (let s = 1; s <= fillSteps; ++s) {
                                const u = (t * s) / fillSteps
                                ctx.lineTo(evalX(u), evalY(u))
                            }
                            ctx.lineTo(evalX(t), baseY)
                            ctx.closePath()
                            ctx.fill()
                        }

                        ctx.save()
                        ctx.strokeStyle = root.softTrackBg.toString()
                        ctx.lineWidth = 1.6
                        ctx.lineCap = "round"
                        ctx.setLineDash([2.5, 3.5])
                        ctx.beginPath()
                        ctx.moveTo(x0, baseY)
                        ctx.quadraticCurveTo(cx, ctrlY, x1, baseY)
                        ctx.stroke()
                        ctx.restore()

                        // Solar zenith tick
                        ctx.strokeStyle = ColorUtils.applyAlpha(root.ink, 0.24).toString()
                        ctx.lineWidth = 1
                        ctx.beginPath()
                        ctx.moveTo(cx, apexY - 2)
                        ctx.lineTo(cx, apexY + 2)
                        ctx.stroke()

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

                        const px = evalX(t)
                        const py = evalY(t)
                        ctx.fillStyle = ColorUtils.applyAlpha(root.accent, 0.22).toString()
                        ctx.beginPath()
                        ctx.arc(px, py, 6.4, 0, Math.PI * 2)
                        ctx.fill()

                        ctx.fillStyle = root.accent.toString()
                        ctx.beginPath()
                        ctx.arc(px, py, 3.4, 0, Math.PI * 2)
                        ctx.fill()

                        ctx.strokeStyle = root.cardColor.toString()
                        ctx.lineWidth = 1.1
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
                            text: root.isNightSky ? "bedtime" : "wb_twilight"
                            iconSize: 13
                            color: root.accent
                        }
                        StyledText {
                            text: root.isNightSky
                                ? (Weather.data?.sunset ?? "--:--")
                                : (Weather.data?.sunrise ?? "--:--")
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
                        text: root.celestialCenterText
                        color: root.mutedInk
                        font {
                            pixelSize: Appearance.font.pixelSize.smallest
                            weight: Font.Medium
                        }
                        elide: Text.ElideRight
                    }

                    Item { Layout.fillWidth: true }

                    RowLayout {
                        spacing: 4
                        StyledText {
                            text: root.isNightSky
                                ? (Weather.data?.sunrise ?? "--:--")
                                : (Weather.data?.sunset ?? "--:--")
                            color: root.ink
                            font {
                                pixelSize: Appearance.font.pixelSize.smaller
                                weight: Font.Medium
                                family: Appearance.font.family.numbers
                                features: ({ "tnum": 1 })
                            }
                        }
                        MaterialSymbol {
                            text: root.isNightSky ? "wb_twilight" : "bedtime"
                            iconSize: 13
                            color: root.accent
                        }
                    }
                }
            }

            // ── 3. Creative 2x2 Borderless Atmospheric Micro-Instruments ─────
            GridLayout {
                id: primaryMetrics
                Layout.fillWidth: true
                columns: 2
                columnSpacing: 7
                rowSpacing: root.compact ? 6 : 7
                uniformCellWidths: true

                InstrumentTile {
                    title: Translation.tr("Humidity")
                    value: Weather.data?.humidity ?? "--"
                    badgeText: root.humidityTierLabel(Weather.data?.humidity)
                    badgeColor: root.humidityColor
                    gaugeType: "humidity"
                    metricRatio: root.humidityRatio
                    accentInk: root.humidityColor
                }

                InstrumentTile {
                    title: Translation.tr("Wind")
                    value: Weather.data?.wind ?? "--"
                    badgeText: String(Weather.data?.windDir ?? "").trim()
                    badgeColor: root.accent
                    gaugeType: "wind"
                    metricAngle: root.windAngleDeg
                    accentInk: root.accent
                }

                InstrumentTile {
                    title: Translation.tr("UV Index")
                    value: Weather.data?.uv ?? "--"
                    badgeText: root.uvLevelLabel(Weather.data?.uv)
                    badgeColor: root.uvBadgeColor
                    gaugeType: "uv"
                    metricRatio: root.uvRatio
                    metricCount: Math.round(root.uvNumber)
                    accentInk: root.uvSemanticColor
                }

                InstrumentTile {
                    title: Translation.tr("Precipitation")
                    value: Weather.data?.precip ?? "--"
                    badgeText: root.precipTierLabel(root.precipAmountMm)
                    badgeColor: root.precipAmountMm > 0.05 ? root.humidityColor : root.mutedInk
                    gaugeType: "precip"
                    metricRatio: Math.min(1, root.precipAmountMm / 12.0)
                    accentInk: root.humidityColor
                }
            }

            // ── 4. Unified Atmospheric Telemetry Capsule (Barometer + Visib + AQI) ──
            Rectangle {
                id: secondaryStrip
                objectName: "weatherSecondaryMetrics"
                Layout.fillWidth: true
                implicitHeight: root.compact ? 36 : 42
                radius: 15
                color: root.cardColor

                RowLayout {
                    anchors {
                        fill: parent
                        leftMargin: 10
                        rightMargin: 10
                    }
                    spacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 6

                        Canvas {
                            id: barometerCanvas
                            Layout.preferredWidth: 24
                            Layout.preferredHeight: 18
                            Layout.alignment: Qt.AlignVCenter
                            renderTarget: Canvas.Image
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
                                function onPressureRatioChanged(): void { barometerCanvas.repaint() }
                                function onAccentChanged(): void { barometerCanvas.repaint() }
                                function onInkChanged(): void { barometerCanvas.repaint() }
                                function onCardColorChanged(): void { barometerCanvas.repaint() }
                            }

                            onPaint: {
                                const ctx = getContext("2d")
                                if (!ctx || width <= 4 || height <= 4) return
                                ctx.clearRect(0, 0, width, height)
                                const cx = width * 0.5
                                const cy = height - 3
                                const r = Math.min(width * 0.44, height - 5)

                                ctx.strokeStyle = root.softTrackBg.toString()
                                ctx.lineWidth = 2.0
                                ctx.lineCap = "round"
                                ctx.beginPath()
                                ctx.arc(cx, cy, r, Math.PI, Math.PI * 2, false)
                                ctx.stroke()

                                ctx.strokeStyle = ColorUtils.applyAlpha(root.ink, 0.32).toString()
                                ctx.lineWidth = 1.0
                                for (let ti = 0; ti <= 4; ti++) {
                                    const ang = Math.PI + (ti / 4) * Math.PI
                                    ctx.beginPath()
                                    ctx.moveTo(cx + Math.cos(ang) * (r - 2.4), cy + Math.sin(ang) * (r - 2.4))
                                    ctx.lineTo(cx + Math.cos(ang) * (r + 0.5), cy + Math.sin(ang) * (r + 0.5))
                                    ctx.stroke()
                                }

                                const needleAng = Math.PI + Math.max(0, Math.min(1, root.pressureRatio)) * Math.PI
                                ctx.strokeStyle = root.accent.toString()
                                ctx.lineWidth = 1.8
                                ctx.lineCap = "round"
                                ctx.beginPath()
                                ctx.moveTo(cx, cy)
                                ctx.lineTo(cx + Math.cos(needleAng) * (r - 1.5), cy + Math.sin(needleAng) * (r - 1.5))
                                ctx.stroke()

                                ctx.fillStyle = root.accent.toString()
                                ctx.beginPath()
                                ctx.arc(cx, cy, 2.0, 0, Math.PI * 2)
                                ctx.fill()
                            }
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: -1

                            StyledText {
                                text: Translation.tr("Pressure")
                                color: root.mutedInk
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                            StyledText {
                                text: Weather.data?.press ?? "--"
                                color: root.ink
                                font {
                                    pixelSize: Appearance.font.pixelSize.smaller
                                    weight: Font.DemiBold
                                    family: Appearance.font.family.numbers
                                    features: ({ "tnum": 1 })
                                }
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                    }

                    Rectangle {
                        Layout.preferredWidth: 1
                        Layout.preferredHeight: 20
                        color: root.subtleDivider
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 6

                        MaterialSymbol {
                            Layout.alignment: Qt.AlignVCenter
                            text: "visibility"
                            iconSize: 15
                            color: root.accent
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: -1

                            StyledText {
                                text: Translation.tr("Visibility")
                                color: root.mutedInk
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                            StyledText {
                                text: Weather.data?.visib ?? "--"
                                color: root.ink
                                font {
                                    pixelSize: Appearance.font.pixelSize.smaller
                                    weight: Font.DemiBold
                                    family: Appearance.font.family.numbers
                                    features: ({ "tnum": 1 })
                                }
                                elide: Text.ElideRight
                                Layout.fillWidth: true
                            }
                        }
                    }

                    Rectangle {
                        visible: Boolean(Weather.airQuality?.available)
                        Layout.alignment: Qt.AlignVCenter
                        implicitHeight: 23
                        implicitWidth: aqiChipRow.implicitWidth + 12
                        radius: height / 2
                        color: root.chipBg

                        Row {
                            id: aqiChipRow
                            anchors.centerIn: parent
                            spacing: 4

                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: 6
                                height: 6
                                radius: 3
                                color: root.aqiStatusColor
                            }

                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "AQI " + String(Weather.airQuality?.aqi ?? "")
                                color: root.ink
                                font {
                                    pixelSize: Appearance.font.pixelSize.smallest
                                    weight: Font.DemiBold
                                    family: Appearance.font.family.numbers
                                    features: ({ "tnum": 1 })
                                }
                            }
                        }

                        StyledToolTip {
                            text: String(Weather.airQuality?.scale ?? "AQI") + ": "
                                + String(Weather.airQuality?.label ?? "")
                                + " · PM2.5 " + String(Weather.airQuality?.pm25 ?? "--")
                                + " · PM10 " + String(Weather.airQuality?.pm10 ?? "--")
                        }
                    }
                }
            }
        }
    }
    }

    // ── Bespoke Open Meteorological Instrument Tile (Zero Clunky Well Borders) ──
    component InstrumentTile: Rectangle {
        id: tile
        objectName: "weatherPrimaryMetric"
        required property string title
        required property string value
        required property string gaugeType // "humidity" | "wind" | "uv" | "precip"
        property string badgeText: ""
        property color badgeColor: root.accent
        property color accentInk: root.accent
        property real metricRatio: 0
        property real metricAngle: 0
        property int metricCount: 0

        Layout.fillWidth: true
        implicitHeight: root.compact ? 44 : 48
        radius: 15
        color: root.cardColor
        clip: true

        RowLayout {
            anchors {
                fill: parent
                leftMargin: 9
                rightMargin: 10
            }
            spacing: 8

            Canvas {
                id: gaugeCanvas
                Layout.preferredWidth: root.compact ? 28 : 31
                Layout.preferredHeight: root.compact ? 28 : 31
                Layout.alignment: Qt.AlignVCenter
                renderTarget: Canvas.Image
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
                    target: tile
                    function onMetricRatioChanged(): void { gaugeCanvas.repaint() }
                    function onMetricAngleChanged(): void { gaugeCanvas.repaint() }
                    function onMetricCountChanged(): void { gaugeCanvas.repaint() }
                    function onAccentInkChanged(): void { gaugeCanvas.repaint() }
                }
                Connections {
                    target: root
                    function onCardColorChanged(): void { gaugeCanvas.repaint() }
                    function onInkChanged(): void { gaugeCanvas.repaint() }
                }

                onPaint: {
                    const ctx = getContext("2d")
                    if (!ctx || width <= 8 || height <= 8) return
                    ctx.clearRect(0, 0, width, height)

                    const cx = width * 0.5
                    const cy = height * 0.5
                    const r = Math.min(cx, cy) - 1.5
                    const inkCol = tile.accentInk

                    if (tile.gaugeType === "humidity") {
                        // Sculpted open teardrop vessel with dual-wave liquid meniscus
                        const topY = cy - r * 0.92
                        const botY = cy + r * 0.88
                        const rx = r * 0.78

                        const traceDroplet = () => {
                            ctx.beginPath()
                            ctx.moveTo(cx, topY)
                            ctx.bezierCurveTo(cx + rx * 0.86, cy - r * 0.08, cx + rx, cy + r * 0.52, cx, botY)
                            ctx.bezierCurveTo(cx - rx, cy + r * 0.52, cx - rx * 0.86, cy - r * 0.08, cx, topY)
                            ctx.closePath()
                        }

                        ctx.fillStyle = ColorUtils.applyAlpha(inkCol, root._isDark ? 0.14 : 0.12).toString()
                        traceDroplet()
                        ctx.fill()

                        const pct = Math.max(0.08, Math.min(0.92, tile.metricRatio))
                        const levelY = botY - pct * (botY - topY)

                        ctx.save()
                        traceDroplet()
                        ctx.clip()

                        ctx.fillStyle = ColorUtils.applyAlpha(inkCol, 0.34).toString()
                        ctx.beginPath()
                        ctx.moveTo(cx - r, botY + 2)
                        for (let x = -r; x <= r; x += 1.5) {
                            const wy = levelY + Math.sin((x / r) * Math.PI * 1.15 + 1.1) * 1.5
                            ctx.lineTo(cx + x, wy)
                        }
                        ctx.lineTo(cx + r, botY + 2)
                        ctx.closePath()
                        ctx.fill()

                        ctx.fillStyle = ColorUtils.applyAlpha(inkCol, 0.84).toString()
                        ctx.beginPath()
                        ctx.moveTo(cx - r, botY + 2)
                        for (let x = -r; x <= r; x += 1.5) {
                            const wy = levelY + Math.sin((x / r) * Math.PI * 1.3) * 1.3
                            ctx.lineTo(cx + x, wy)
                        }
                        ctx.lineTo(cx + r, botY + 2)
                        ctx.closePath()
                        ctx.fill()
                        ctx.restore()

                        ctx.strokeStyle = ColorUtils.applyAlpha(inkCol, 0.52).toString()
                        ctx.lineWidth = 1.05
                        traceDroplet()
                        ctx.stroke()
                    } else if (tile.gaugeType === "wind") {
                        // Open hairline vector compass ring + rotated vector wind needle
                        ctx.strokeStyle = ColorUtils.applyAlpha(root.ink, 0.16).toString()
                        ctx.lineWidth = 1.1
                        ctx.beginPath()
                        ctx.arc(cx, cy, r - 1.5, 0, Math.PI * 2)
                        ctx.stroke()

                        for (let i = 0; i < 4; i++) {
                            const a = (i * Math.PI) / 2 - Math.PI / 2
                            ctx.strokeStyle = (i === 0)
                                ? inkCol.toString()
                                : ColorUtils.applyAlpha(root.ink, 0.34).toString()
                            ctx.lineWidth = (i === 0) ? 1.8 : 1.1
                            ctx.lineCap = "round"
                            ctx.beginPath()
                            ctx.moveTo(cx + Math.cos(a) * (r - 4.0), cy + Math.sin(a) * (r - 4.0))
                            ctx.lineTo(cx + Math.cos(a) * (r - 0.6), cy + Math.sin(a) * (r - 0.6))
                            ctx.stroke()
                        }

                        const rad = (tile.metricAngle - 90) * Math.PI / 180
                        ctx.save()
                        ctx.translate(cx, cy)
                        ctx.rotate(rad)

                        const tip = r - 4.2
                        ctx.fillStyle = inkCol.toString()
                        ctx.beginPath()
                        ctx.moveTo(tip, 0)
                        ctx.lineTo(-2.6, -3.5)
                        ctx.lineTo(-0.5, 0)
                        ctx.lineTo(-2.6, 3.5)
                        ctx.closePath()
                        ctx.fill()

                        ctx.strokeStyle = ColorUtils.applyAlpha(root.ink, 0.42).toString()
                        ctx.lineWidth = 1.3
                        ctx.lineCap = "round"
                        ctx.beginPath()
                        ctx.moveTo(-1.0, 0)
                        ctx.lineTo(-(r - 5.4), 0)
                        ctx.stroke()

                        ctx.fillStyle = root.cardColor.toString()
                        ctx.beginPath()
                        ctx.arc(0, 0, 1.4, 0, Math.PI * 2)
                        ctx.fill()
                        ctx.restore()
                    } else if (tile.gaugeType === "uv") {
                        // Open 220° solar-arc spectrometer + glowing sun core
                        const arcR = r - 2.0
                        const aStart = Math.PI * 0.78
                        const aSpan = Math.PI * 1.44
                        const ratio = Math.max(0.04, Math.min(1, tile.metricRatio))

                        ctx.strokeStyle = ColorUtils.applyAlpha(root.ink, 0.14).toString()
                        ctx.lineWidth = 2.6
                        ctx.lineCap = "round"
                        ctx.beginPath()
                        ctx.arc(cx, cy, arcR, aStart, aStart + aSpan, false)
                        ctx.stroke()

                        ctx.strokeStyle = inkCol.toString()
                        ctx.lineWidth = 2.6
                        ctx.lineCap = "round"
                        ctx.beginPath()
                        ctx.arc(cx, cy, arcR, aStart, aStart + aSpan * ratio, false)
                        ctx.stroke()

                        const totalRays = 11
                        const litRays = Math.max(0, Math.min(totalRays, tile.metricCount))
                        const coreR = r * 0.34
                        ctx.fillStyle = ColorUtils.applyAlpha(inkCol, litRays > 0 ? 0.88 : 0.28).toString()
                        ctx.beginPath()
                        ctx.arc(cx, cy + 0.5, coreR, 0, Math.PI * 2)
                        ctx.fill()

                        ctx.fillStyle = ColorUtils.applyAlpha(inkCol, 0.22).toString()
                        ctx.beginPath()
                        ctx.arc(cx, cy + 0.5, coreR + 2.6, 0, Math.PI * 2)
                        ctx.fill()
                    } else if (tile.gaugeType === "precip") {
                        // 5-streak slanted rainfall cadence visualizer
                        const ratio = Math.max(0, Math.min(1, tile.metricRatio))
                        const litStreaks = ratio <= 0.004 ? 0 : Math.max(1, Math.min(5, Math.ceil(ratio * 5)))
                        const xPositions = [-8.2, -4.1, 0.0, 4.1, 8.2]
                        const lengths = [6.2, 8.4, 9.8, 7.6, 5.8]

                        ctx.lineWidth = 2.2
                        ctx.lineCap = "round"
                        for (let si = 0; si < 5; si++) {
                            const active = si < litStreaks
                            const bx = cx + xPositions[si]
                            const halfLen = lengths[si] * 0.5
                            const skew = 2.1
                            ctx.strokeStyle = active
                                ? inkCol.toString()
                                : ColorUtils.applyAlpha(root.ink, 0.16).toString()
                            ctx.beginPath()
                            ctx.moveTo(bx + skew, cy - halfLen)
                            ctx.lineTo(bx - skew, cy + halfLen)
                            ctx.stroke()
                        }
                    }
                }
            }

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignVCenter
                spacing: 1

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 4

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: tile.title
                        color: root.mutedInk
                        font {
                            pixelSize: Appearance.font.pixelSize.smallest
                            weight: Font.Medium
                        }
                        elide: Text.ElideRight
                    }

                    StyledText {
                        visible: tile.badgeText.length > 0
                        text: tile.badgeText
                        color: ColorUtils.ensureReadable(tile.badgeColor, root.cardColor, 4.5)
                        font {
                            pixelSize: Appearance.font.pixelSize.smallest
                            weight: Font.DemiBold
                        }
                    }
                }

                StyledText {
                    Layout.fillWidth: true
                    text: tile.value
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
    }
}
