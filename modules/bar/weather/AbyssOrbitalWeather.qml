pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks

// Precision horology-inspired Abyss Orbital Weather.
// Zero idle timers/shaders: Canvas repaints strictly on resize, hour change, selection, or theme switch.
Item {
    id: root
    property date now: new Date()
    property int activeIndex: -1
    readonly property var hours: (Weather.data?.hourly ?? []).slice(0, 8)
    readonly property var selectedHour: hours[activeIndex] ?? null

    // Stepped solid tonal surface tokens (Dark + Light WCAG >= 5.0 guaranteed)
    readonly property color _baseCanvas: Appearance.colors.colLayer1Base
    readonly property bool _isLightSurface: Qt.color(root._baseCanvas).hslLightness > 0.52
    readonly property int _stepDir: root._isLightSurface
        ? (Qt.color(root._baseCanvas).hslLightness > 0.86 ? -1 : 1)
        : 1
    readonly property color nodeBg: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.032, 1.05)
    readonly property color nodeBgHover: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.062, 1.08)
    readonly property color nodeBgActive: ColorUtils.ensureContrastSurface(Appearance.colors.colPrimary, !root._isLightSurface, 5.15)
    readonly property color nodeInk: ColorUtils.ensureReadable(Appearance.colors.colOnSurface, root.nodeBg, 5.2)
    readonly property color nodeMutedInk: ColorUtils.ensureReadable(Appearance.colors.colOnSurfaceVariant, root.nodeBg, 4.5)
    readonly property color nodeTimeInk: Appearance.m3colors.darkmode ? root.nodeMutedInk : "#000000"
    readonly property color nodeActiveInk: ColorUtils.ensureReadable(Appearance.colors.colOnPrimary, root.nodeBgActive, 5.1)
    readonly property color nodeBorder: Qt.alpha(Appearance.colors.colOutlineVariant, root._isLightSurface ? 0.52 : 0.36)
    readonly property color coreInk: ColorUtils.ensureReadable(Appearance.colors.colOnSurface, root._baseCanvas, 5.5)
    readonly property color coreSubInk: ColorUtils.ensureReadable(Appearance.colors.colOnSurfaceVariant, root._baseCanvas, 4.5)
    readonly property color accentColor: ColorUtils.ensureReadable(Appearance.colors.colPrimary, root._baseCanvas, 3.8)
    readonly property color trackColor: Qt.alpha(Appearance.colors.colOutlineVariant, root._isLightSurface ? 0.44 : 0.32)
    readonly property color secondaryInk: root.coreSubInk

    readonly property bool compactLayout: root.width < 290 || root.height < 215
    readonly property real nodeWidth: Math.min(Math.max(1, width - 16), Math.max(44, Math.min(68, 52 * Appearance.fontSizeScale, width * 0.165)))
    readonly property real nodeHeight: Math.min(Math.max(1, height - 16), Math.max(52, Math.min(72, 58 * Appearance.fontSizeScale, height * 0.255)))
    readonly property real radiusX: Math.max(0, (width - nodeWidth - 16) / 2)
    readonly property real radiusY: Math.max(0, (height - nodeHeight - 16) / 2)
    readonly property real nowAngle: {
        const h = root.now.getHours() + root.now.getMinutes() / 60.0
        return (h - 6) * Math.PI / 12 - Math.PI / 2
    }
    readonly property int nearestNowIndex: {
        if (root.hours.length === 0)
            return -1
        const curH = root.now.getHours() + root.now.getMinutes() / 60.0
        let bestIdx = 0
        let bestDist = 999
        for (let i = 0; i < root.hours.length; ++i) {
            const match = String(root.hours[i]?.label ?? "").match(/^(\d{1,2}):(\d{2})/)
            if (!match)
                continue
            const slotH = Number(match[1]) + Number(match[2]) / 60.0
            let d = Math.abs(slotH - curH)
            d = Math.min(d, 24 - d)
            if (d < bestDist) {
                bestDist = d
                bestIdx = i
            }
        }
        return bestIdx
    }

    implicitWidth: 360
    implicitHeight: 260

    function angle(label, index): real {
        const match = String(label ?? "").match(/^(\d{1,2}):(\d{2})/)
        const hour = match ? Number(match[1]) + Number(match[2]) / 60 : index * 24 / Math.max(1, hours.length)
        return (hour - 6) * Math.PI / 12 - Math.PI / 2
    }

    function _repaintDial(): void {
        if (orbitDial.available)
            orbitDial.requestPaint()
    }

    onWidthChanged: _repaintDial()
    onHeightChanged: _repaintDial()
    onActiveIndexChanged: _repaintDial()
    onNowChanged: _repaintDial()
    onHoursChanged: _repaintDial()
    onAccentColorChanged: _repaintDial()
    onTrackColorChanged: _repaintDial()
    onCoreInkChanged: _repaintDial()

    // Precision celestial orbital track + 24h micro-ticks + daylight arc + active pointer
    Canvas {
        id: orbitDial
        anchors.fill: parent
        visible: root.hours.length > 0 && root.radiusX > 16 && root.radiusY > 16
        antialiasing: true
        renderStrategy: Canvas.Cooperative
        onAvailableChanged: if (available) requestPaint()

        onPaint: {
            const ctx = getContext("2d")
            if (!ctx)
                return
            ctx.reset()
            ctx.clearRect(0, 0, width, height)

            const cx = width * 0.5
            const cy = height * 0.5
            const rx = root.radiusX
            const ry = root.radiusY
            if (rx <= 12 || ry <= 12)
                return

            const accent = Qt.color(root.accentColor)
            const track = Qt.color(root.trackColor)
            const warmTint = Qt.color(Appearance.colors.colTertiary)

            // Helper to trace an elliptical arc cleanly across any aspect ratio
            const traceEllipseArc = (a0, a1, rX, rY, steps) => {
                const n = Math.max(8, steps)
                for (let i = 0; i <= n; ++i) {
                    const a = a0 + (a1 - a0) * (i / n)
                    const px = cx + Math.cos(a) * rX
                    const py = cy + Math.sin(a) * rY
                    if (i === 0) ctx.moveTo(px, py)
                    else ctx.lineTo(px, py)
                }
            }

            // 2. Main smooth continuous orbital track
            ctx.save()
            ctx.strokeStyle = Qt.rgba(track.r, track.g, track.b, root._isLightSurface ? 0.58 : 0.42)
            ctx.lineWidth = 1.4
            ctx.beginPath()
            traceEllipseArc(0, Math.PI * 2, rx, ry, 96)
            ctx.closePath()
            ctx.stroke()

            // 3. Daylight solar arc (06:00 top -> 12:00 right -> 18:00 bottom: -PI/2 -> +PI/2)
            ctx.strokeStyle = Qt.rgba(accent.r, accent.g, accent.b, root._isLightSurface ? 0.46 : 0.48)
            ctx.lineWidth = 2.2
            ctx.lineCap = "round"
            ctx.beginPath()
            traceEllipseArc(-Math.PI * 0.5, Math.PI * 0.5, rx, ry, 48)
            ctx.stroke()

            // 4. Inner precision horology tick ring (24 hour ticks)
            const innerRx = Math.max(12, rx - root.nodeWidth * 0.44 - 3)
            const innerRy = Math.max(12, ry - root.nodeHeight * 0.44 - 3)
            if (innerRx > 36 && innerRy > 32) {
                for (let h = 0; h < 24; ++h) {
                    const a = (h - 6) * Math.PI / 12 - Math.PI / 2
                    const isMajor = (h % 6 === 0)
                    const tickLen = isMajor ? 4.5 : 2.2
                    const cosA = Math.cos(a)
                    const sinA = Math.sin(a)
                    const x0 = cx + cosA * innerRx
                    const y0 = cy + sinA * innerRy
                    const x1 = cx + cosA * Math.max(4, innerRx - tickLen)
                    const y1 = cy + sinA * Math.max(4, innerRy - tickLen)
                    ctx.strokeStyle = isMajor
                        ? Qt.rgba(accent.r, accent.g, accent.b, 0.55)
                        : Qt.rgba(track.r, track.g, track.b, 0.38)
                    ctx.lineWidth = isMajor ? 1.5 : 1.0
                    ctx.beginPath()
                    ctx.moveTo(x0, y0)
                    ctx.lineTo(x1, y1)
                    ctx.stroke()
                }
            }

            // 5. Active/current celestial pointer dot + subtle spoke toward selected hour
            const focusIdx = root.activeIndex >= 0 ? root.activeIndex : root.nearestNowIndex
            if (focusIdx >= 0 && focusIdx < root.hours.length) {
                const targetAngle = root.angle(root.hours[focusIdx]?.label, focusIdx)
                const cosT = Math.cos(targetAngle)
                const sinT = Math.sin(targetAngle)
                if (innerRx > 28 && innerRy > 24) {
                    const spokeLen = Math.min(7, Math.max(4, innerRy * 0.13))
                    const pStartRx = Math.max(10, innerRx - spokeLen)
                    const pStartRy = Math.max(10, innerRy - spokeLen)
                    const sx = cx + cosT * pStartRx
                    const sy = cy + sinT * pStartRy
                    const ex = cx + cosT * innerRx
                    const ey = cy + sinT * innerRy
                    ctx.strokeStyle = Qt.rgba(accent.r, accent.g, accent.b, 0.85)
                    ctx.lineWidth = 2.0
                    ctx.lineCap = "round"
                    ctx.beginPath()
                    ctx.moveTo(sx, sy)
                    ctx.lineTo(ex, ey)
                    ctx.stroke()

                    ctx.fillStyle = Qt.rgba(accent.r, accent.g, accent.b, 0.95)
                    ctx.beginPath()
                    ctx.arc(ex, ey, 2.8, 0, Math.PI * 2)
                    ctx.fill()
                }
            }

            // Subtle live current-time marker on the outer orbit
            const nx = cx + Math.cos(root.nowAngle) * rx
            const ny = cy + Math.sin(root.nowAngle) * ry
            ctx.fillStyle = Qt.rgba(warmTint.r, warmTint.g, warmTint.b, 0.92)
            ctx.beginPath()
            ctx.arc(nx, ny, 3.2, 0, Math.PI * 2)
            ctx.fill()
            ctx.restore()
        }
    }

    // Center hero readout (frameless: floats directly over shared surface without center pill/glow)
    ColumnLayout {
        id: centerHero
        anchors.centerIn: parent
        width: Math.max(92, Math.min(176, root.radiusX * 1.28))
        spacing: (root.compactLayout || root.radiusY < 86) ? 2 : 3

        // Top context indicator (transparent, borderless centered dot + text)
        Row {
            id: heroTagRow
            objectName: "abyssOrbitalCenterTag"
            Layout.alignment: Qt.AlignHCenter
            spacing: 5

            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                width: 5
                height: 5
                radius: 2.5
                color: root.accentColor
            }

            StyledText {
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, Math.max(24, centerHero.width - 10))
                text: root.selectedHour
                    ? String(root.selectedHour.label ?? "")
                    : Qt.formatDate(root.now, "ddd, MMM d")
                font.pixelSize: Appearance.font.pixelSize.smallest
                font.weight: Font.DemiBold
                font.family: Appearance.font.family.numbers
                font.variableAxes: Appearance.font.variableAxes.numbers
                color: root.activeIndex >= 0 ? root.accentColor : root.coreSubInk
                elide: Text.ElideRight
            }
        }

        // Primary weather glyph + hero temperature
        RowLayout {
            Layout.alignment: Qt.AlignHCenter
            spacing: root.compactLayout ? 4 : 6

            MaterialSymbol {
                Layout.alignment: Qt.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: Icons.getWeatherIcon(
                    root.selectedHour?.code ?? Weather.data?.wCode,
                    root.selectedHour?.isNight ?? Weather.isNightNow()
                ) ?? "cloud"
                iconSize: Math.round(((root.compactLayout || root.radiusY < 86) ? 22 : 28) * Appearance.fontSizeScale)
                fill: 1
                color: root.accentColor
            }

            StyledText {
                Layout.alignment: Qt.AlignVCenter
                text: root.selectedHour?.temp ?? Weather.data?.temp ?? "--°"
                font.pixelSize: Math.round(Math.min(((root.compactLayout || root.radiusY < 86) ? 24 : 32) * Appearance.fontSizeScale, root.width * 0.09, root.height * 0.12))
                font.weight: Font.Bold
                font.family: Appearance.font.family.numbers
                font.variableAxes: ({ "wght": 700 })
                font.letterSpacing: -0.8
                color: root.coreInk
            }
        }

        // Condition subtitle
        StyledText {
            Layout.fillWidth: true
            horizontalAlignment: Text.AlignHCenter
            text: root.selectedHour
                ? Weather.describeWeather(root.selectedHour.code)
                : (Weather.data?.description ?? "")
            font.pixelSize: Appearance.font.pixelSize.smallest
            font.weight: Font.Medium
            color: root.coreSubInk
            maximumLineCount: 1
            elide: Text.ElideRight
        }

        // Compact live telemetry strip (Feels like / Humidity) when inner dial clearance permits
        Row {
            id: telemetryStrip
            readonly property string feelsLikeValue: {
                const v = String(Weather.data?.tempFeelsLike ?? Weather.data?.feelsLike ?? "");
                return v === "--°C" || v === "--°F" ? "" : v;
            }
            readonly property string humidityValue: String(Weather.data?.humidity ?? "")
            Layout.alignment: Qt.AlignHCenter
            spacing: 8
            visible: !root.compactLayout
                && root.radiusY >= 86
                && root.selectedHour === null
                && (feelsLikeValue.length > 0 || humidityValue.length > 0)

            Row {
                spacing: 2
                visible: telemetryStrip.feelsLikeValue.length > 0
                MaterialSymbol {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "thermostat"
                    iconSize: 12
                    color: root.coreSubInk
                }
                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: telemetryStrip.feelsLikeValue
                    font.pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                    font.family: Appearance.font.family.numbers
                    color: root.coreSubInk
                }
            }

            Row {
                spacing: 2
                visible: telemetryStrip.humidityValue.length > 0
                MaterialSymbol {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "water_drop"
                    iconSize: 12
                    color: root.coreSubInk
                }
                StyledText {
                    anchors.verticalCenter: parent.verticalCenter
                    text: telemetryStrip.humidityValue
                    font.pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                    font.family: Appearance.font.family.numbers
                    color: root.coreSubInk
                }
            }
        }
    }

    // Elevated solid stepped tonal hourly satellite nodes (cleanly occlude track behind them)
    Repeater {
        id: nodes
        model: root.hours

        Item {
            id: nodeWrap
            required property var modelData
            required property int index
            readonly property real orbitAngle: root.angle(modelData.label, index)
            readonly property bool isSelected: root.activeIndex === index
            readonly property bool isNowSlot: root.nearestNowIndex === index

            width: root.nodeWidth
            height: root.nodeHeight
            x: Math.round(root.width * 0.5 + Math.cos(orbitAngle) * root.radiusX - width * 0.5)
            y: Math.round(root.height * 0.5 + Math.sin(orbitAngle) * root.radiusY - height * 0.5)
            z: isSelected ? 3 : (nodeBtn.hovered ? 2 : 1)

            RippleButton {
                id: nodeBtn
                objectName: "abyssWeatherNode"
                anchors.fill: parent
                toggled: nodeWrap.isSelected
                buttonRadius: Math.min(width, height) * 0.46
                colBackground: root.nodeBg
                colBackgroundHover: root.nodeBgHover
                colBackgroundToggled: root.nodeBgActive
                colBackgroundToggledHover: ColorUtils.tonalStep(root.nodeBgActive, root._isLightSurface ? -0.04 : 0.04, 1.04)
                Accessible.name: (nodeWrap.modelData.label ?? "") + " · " + (nodeWrap.modelData.temp ?? "--°")
                onHoveredChanged: if (hovered) root.activeIndex = nodeWrap.index
                onActiveFocusChanged: if (activeFocus) root.activeIndex = nodeWrap.index
                onClicked: root.activeIndex = (root.activeIndex === nodeWrap.index ? -1 : nodeWrap.index)

                scale: nodeWrap.isSelected ? 1.08 : (nodeBtn.hovered ? 1.04 : 1.0)
                Behavior on scale {
                    enabled: Appearance.animationsEnabled && !Appearance.reducedAnimations
                    NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                }

                // Crisp ring outline strictly on active current-time slot when unselected
                Rectangle {
                    anchors.fill: parent
                    radius: nodeBtn.buttonRadius
                    color: "transparent"
                    visible: !nodeWrap.isSelected && nodeWrap.isNowSlot
                    border.width: 1.4
                    border.color: Qt.alpha(root.accentColor, 0.72)
                }

                contentItem: Item {
                    ColumnLayout {
                        anchors.centerIn: parent
                        width: Math.max(1, parent.width - 4)
                        spacing: 1

                        StyledText {
                            Layout.alignment: Qt.AlignHCenter
                            horizontalAlignment: Text.AlignHCenter
                            text: nodeWrap.modelData.label ?? ""
                            font.pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                            font.weight: nodeWrap.isSelected || nodeWrap.isNowSlot ? Font.DemiBold : Font.Normal
                            font.family: Appearance.font.family.numbers
                            color: nodeWrap.isSelected
                                ? Qt.alpha(root.nodeActiveInk, 0.88)
                                : (Appearance.m3colors.darkmode && nodeWrap.isNowSlot ? root.accentColor : root.nodeTimeInk)
                        }

                        MaterialSymbol {
                            Layout.alignment: Qt.AlignHCenter
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: Icons.getWeatherIcon(nodeWrap.modelData.code, nodeWrap.modelData.isNight ?? false) ?? "cloud"
                            iconSize: Math.round(17 * Appearance.fontSizeScale)
                            fill: nodeWrap.isSelected ? 1 : 0
                            color: nodeWrap.isSelected ? root.nodeActiveInk : root.accentColor
                        }

                        StyledText {
                            Layout.alignment: Qt.AlignHCenter
                            horizontalAlignment: Text.AlignHCenter
                            text: nodeWrap.modelData.temp ?? "--°"
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: nodeWrap.isSelected ? Font.Bold : Font.DemiBold
                            font.family: Appearance.font.family.numbers
                            font.variableAxes: ({ "wght": nodeWrap.isSelected ? 700 : 600 })
                            color: nodeWrap.isSelected ? root.nodeActiveInk : root.nodeInk
                        }
                    }
                }
            }
        }
    }

    StyledText {
        anchors.horizontalCenter: parent.horizontalCenter
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 8
        visible: root.hours.length === 0
        text: Translation.tr("Hourly forecast unavailable")
        font.pixelSize: Appearance.font.pixelSize.smallest
        color: root.coreSubInk
    }
}
