pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.functions
import QtQuick

// Creative observatory-meridian pane separator shared by Calendar & Weather popups.
// Preserves a 1px logical spine (width=1 vertical / height=1 horizontal) so caller
// layout and elasticity geometry remain exact while painting a tapered luminous rail
// with a bespoke centered ornament inside the gutter.
Item {
    id: root

    property bool horizontal: false
    property string variant: "calendar" // "calendar" | "weather"
    property color accentColor: Appearance.colors.colPrimary
    property color inkColor: Appearance.colors.colOnSurface
    property bool darkMode: Appearance.m3colors.darkmode
    property real ornamentThickness: 11

    clip: false

    Canvas {
        id: separatorCanvas
        anchors.centerIn: parent
        width: root.horizontal ? Math.max(1, root.width) : root.ornamentThickness
        height: root.horizontal ? root.ornamentThickness : Math.max(1, root.height)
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
            function onHorizontalChanged(): void { separatorCanvas.repaint() }
            function onVariantChanged(): void { separatorCanvas.repaint() }
            function onAccentColorChanged(): void { separatorCanvas.repaint() }
            function onInkColorChanged(): void { separatorCanvas.repaint() }
            function onDarkModeChanged(): void { separatorCanvas.repaint() }
            function onOrnamentThicknessChanged(): void { separatorCanvas.repaint() }
        }

        onPaint: {
            const ctx = getContext("2d")
            if (!ctx || width <= 0 || height <= 0)
                return
            ctx.clearRect(0, 0, width, height)

            const horiz = root.horizontal
            const len = horiz ? width : height
            const cross = (horiz ? height : width) * 0.5
            if (len < 16)
                return

            const mid = len * 0.5
            const isWeather = root.variant === "weather"
            const showPearls = len >= 92
            // Leave a clean breathing gap around centerpiece (and detached pearls when wide enough)
            const centerGap = len >= 76 ? (isWeather ? 9.5 : 9.0) : Math.max(5.5, len * 0.13)
            const pearlDist = centerGap + 2.8
            const railStop = showPearls ? (pearlDist + 4.4) : centerGap

            const railTint = ColorUtils.mix(root.accentColor, root.inkColor, 0.68)
            const peakAlpha = root.darkMode ? 0.62 : 0.68
            const midAlpha = root.darkMode ? 0.28 : 0.32
            const accentAlpha = root.darkMode ? 0.88 : 0.92

            function px(along, perp) { return horiz ? along : (cross + perp) }
            function py(along, perp) { return horiz ? (cross + perp) : along }

            function drawTaperedHalf(startAlong, endAlong) {
                // Soft inner luminous whisper near centerpiece
                const glowGrad = horiz
                    ? ctx.createLinearGradient(startAlong, cross, endAlong, cross)
                    : ctx.createLinearGradient(cross, startAlong, cross, endAlong)
                glowGrad.addColorStop(0.0, ColorUtils.applyAlpha(root.accentColor, 0.0).toString())
                glowGrad.addColorStop(0.65, ColorUtils.applyAlpha(root.accentColor, 0.0).toString())
                glowGrad.addColorStop(1.0, ColorUtils.applyAlpha(root.accentColor, root.darkMode ? 0.16 : 0.12).toString())

                ctx.strokeStyle = glowGrad
                ctx.lineWidth = 3.0
                ctx.lineCap = "round"
                ctx.beginPath()
                ctx.moveTo(px(startAlong, 0), py(startAlong, 0))
                ctx.lineTo(px(endAlong, 0), py(endAlong, 0))
                ctx.stroke()

                // Crisp primary tapered meridian filament
                const grad = horiz
                    ? ctx.createLinearGradient(startAlong, cross, endAlong, cross)
                    : ctx.createLinearGradient(cross, startAlong, cross, endAlong)
                grad.addColorStop(0.0, ColorUtils.applyAlpha(railTint, 0.0).toString())
                grad.addColorStop(0.30, ColorUtils.applyAlpha(railTint, midAlpha).toString())
                grad.addColorStop(0.84, ColorUtils.applyAlpha(railTint, peakAlpha).toString())
                grad.addColorStop(1.0, ColorUtils.applyAlpha(root.accentColor, peakAlpha).toString())

                ctx.strokeStyle = grad
                ctx.lineWidth = 1.15
                ctx.lineCap = "round"
                ctx.beginPath()
                ctx.moveTo(px(startAlong, 0), py(startAlong, 0))
                ctx.lineTo(px(endAlong, 0), py(endAlong, 0))
                ctx.stroke()
            }

            // Twin tapered luminous filaments dissolving smoothly toward outer ends
            if (mid - railStop > 6) {
                drawTaperedHalf(2, mid - railStop)
                drawTaperedHalf(len - 2, mid + railStop)
            }

            // Precision vernier quarter-ticks & cleanly detached constellation pinpoints
            if (showPearls) {
                const tickOffsets = [len * 0.22, len * 0.78]
                ctx.strokeStyle = ColorUtils.applyAlpha(railTint, root.darkMode ? 0.30 : 0.34).toString()
                ctx.lineWidth = 1.0
                ctx.lineCap = "round"
                for (let i = 0; i < tickOffsets.length; ++i) {
                    const pos = tickOffsets[i]
                    ctx.beginPath()
                    ctx.moveTo(px(pos, -2.1), py(pos, -2.1))
                    ctx.lineTo(px(pos, 2.1), py(pos, 2.1))
                    ctx.stroke()
                }

                // Detached flanking constellation pearls sitting cleanly in the breathing gap
                ctx.fillStyle = ColorUtils.applyAlpha(root.accentColor, root.darkMode ? 0.70 : 0.76).toString()
                for (const sign of [-1, 1]) {
                    const pos = mid + sign * pearlDist
                    ctx.beginPath()
                    ctx.arc(px(pos, 0), py(pos, 0), 1.15, 0, Math.PI * 2)
                    ctx.fill()
                }
            }

            // Soft focal aura behind centerpiece
            ctx.fillStyle = ColorUtils.applyAlpha(root.accentColor, root.darkMode ? 0.13 : 0.11).toString()
            ctx.beginPath()
            ctx.arc(px(mid, 0), py(mid, 0), 5.0, 0, Math.PI * 2)
            ctx.fill()

            if (isWeather) {
                // Celestial Orbital Node: faint outer track, crisp primary ring,
                // orbiting satellite bead, and luminous star-core
                ctx.strokeStyle = ColorUtils.applyAlpha(root.accentColor, root.darkMode ? 0.24 : 0.22).toString()
                ctx.lineWidth = 0.85
                ctx.beginPath()
                ctx.arc(px(mid, 0), py(mid, 0), 4.6, 0, Math.PI * 2)
                ctx.stroke()

                ctx.strokeStyle = ColorUtils.applyAlpha(root.accentColor, accentAlpha).toString()
                ctx.lineWidth = 1.15
                ctx.beginPath()
                ctx.arc(px(mid, 0), py(mid, 0), 3.1, 0, Math.PI * 2)
                ctx.stroke()

                // Tiny orbiting satellite bead on the outer celestial track
                const satAng = horiz ? -Math.PI * 0.25 : -Math.PI * 0.25
                const satAlong = Math.cos(satAng) * 4.6
                const satPerp = Math.sin(satAng) * 4.6
                ctx.fillStyle = ColorUtils.applyAlpha(root.accentColor, 0.94).toString()
                ctx.beginPath()
                ctx.arc(px(mid + satAlong, satPerp), py(mid + satAlong, satPerp), 1.0, 0, Math.PI * 2)
                ctx.fill()

                // Radiant star core
                ctx.fillStyle = ColorUtils.applyAlpha(root.accentColor, 0.98).toString()
                ctx.beginPath()
                ctx.arc(px(mid, 0), py(mid, 0), 1.35, 0, Math.PI * 2)
                ctx.fill()
            } else {
                // Chrono Meridian Diamond: faceted outer halo + crisp horology diamond + luminous jewel core
                const rAlong = 4.6
                const rPerp = 3.4
                ctx.beginPath()
                ctx.moveTo(px(mid - rAlong, 0), py(mid - rAlong, 0))
                ctx.lineTo(px(mid, rPerp), py(mid, rPerp))
                ctx.lineTo(px(mid + rAlong, 0), py(mid + rAlong, 0))
                ctx.lineTo(px(mid, -rPerp), py(mid, -rPerp))
                ctx.closePath()

                ctx.fillStyle = ColorUtils.applyAlpha(root.accentColor, root.darkMode ? 0.18 : 0.15).toString()
                ctx.fill()
                ctx.strokeStyle = ColorUtils.applyAlpha(root.accentColor, accentAlpha).toString()
                ctx.lineWidth = 1.15
                ctx.lineJoin = "round"
                ctx.stroke()

                // Precision inner horology core
                ctx.fillStyle = ColorUtils.applyAlpha(root.accentColor, 0.98).toString()
                ctx.beginPath()
                ctx.arc(px(mid, 0), py(mid, 0), 1.35, 0, Math.PI * 2)
                ctx.fill()
            }
        }
    }
}
