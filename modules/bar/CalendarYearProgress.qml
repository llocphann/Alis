pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import qs.services
import QtQuick
import QtQuick.Layouts
import "CalendarYearProgress.js" as YearProgress

// Ultra-compact inline 12-month quarter-grouped Year Progress strip for the
// Calendar Popup: transparent surface matching the Calendar Popup backdrop,
// inline progress bar + percentage readout, click/keyboard month jump, zero
// hover tooltip clutter and zero idle animations or polling timers.
Rectangle {
    id: root
    objectName: "calendarYearProgress"

    property date today: DateTime.todayDate
    property date now: DateTime.minuteDate
    property date viewingDate: DateTime.todayDate
    property var locale: Qt.locale()

    signal monthSelected(int monthIndex)

    property int hoveredMonth: -1
    property int focusedMonth: -1
    readonly property int activeMonth: root.hoveredMonth >= 0 ? root.hoveredMonth : root.focusedMonth

    activeFocusOnTab: true
    Accessible.role: Accessible.Slider
    Accessible.name: Translation.tr("Year progress %1").arg(root.yearProgressData.percentText)
    Accessible.focusable: true

    onActiveFocusChanged: {
        if (activeFocus) {
            root.focusedMonth = root.viewingMonthInCurrentYear >= 0
                ? root.viewingMonthInCurrentYear
                : root.yearProgressData.monthIndex
        } else {
            root.focusedMonth = -1
        }
    }

    Keys.onLeftPressed: event => {
        const cur = root.focusedMonth >= 0 ? root.focusedMonth : root.yearProgressData.monthIndex
        root.focusedMonth = (cur + 11) % 12
        event.accepted = true
    }
    Keys.onRightPressed: event => {
        const cur = root.focusedMonth >= 0 ? root.focusedMonth : root.yearProgressData.monthIndex
        root.focusedMonth = (cur + 1) % 12
        event.accepted = true
    }
    Keys.onPressed: event => {
        if (event.isAutoRepeat
                || (event.key !== Qt.Key_Return
                    && event.key !== Qt.Key_Enter
                    && event.key !== Qt.Key_Space))
            return
        const target = root.focusedMonth >= 0 ? root.focusedMonth : root.yearProgressData.monthIndex
        root.monthSelected(target)
        event.accepted = true
    }

    readonly property var yearProgressData: YearProgress.computeYearProgress(root.today, root.now)
    readonly property real progressRatio: Number(yearProgressData?.progress ?? 0)
    readonly property int viewingMonthInCurrentYear: (
        root.viewingDate instanceof Date
        && !isNaN(root.viewingDate.getTime())
        && root.viewingDate.getFullYear() === root.yearProgressData.year
    ) ? root.viewingDate.getMonth() : -1

    readonly property bool abyss: Config.options?.panelFamily === "abyss"
    // Match the Calendar Popup surface directly (no distinct card background).
    readonly property color popupSurfaceColor: abyss
        ? AbyssStyle.surfaceDeep
        : (Qt.color(Appearance.colors.colLayer1Base).valid
            ? Appearance.colors.colLayer1Base
            : Appearance.colors.colLayer0Base)
    readonly property bool _isDark: Qt.color(popupSurfaceColor).hslLightness < 0.52

    readonly property color ink: abyss
        ? ColorUtils.ensureReadable(AbyssStyle.textColor, popupSurfaceColor, 5.5)
        : Appearance.colors.colOnSurface
    readonly property color accent: ColorUtils.adaptAccent(
        abyss ? AbyssStyle.accent : Appearance.colors.colPrimary,
        popupSurfaceColor,
        4.5
    )
    readonly property color softTrackBg: ColorUtils.applyAlpha(root.ink, _isDark ? 0.14 : 0.12)

    implicitHeight: Math.max(18, contentRow.implicitHeight + 2)
    radius: 6
    color: "transparent"
    border.width: root.activeFocus ? 1 : 0
    border.color: ColorUtils.applyAlpha(root.accent, 0.72)
    clip: true

    RowLayout {
        id: contentRow
        anchors {
            left: parent.left
            right: parent.right
            verticalCenter: parent.verticalCenter
        }
        spacing: 8

        // Interactive 12-Month Quarter-Grouped Chrono-Capsule Bar
        Item {
            id: chronoMatrix
            objectName: "calendarYearProgressMatrix"
            Layout.fillWidth: true
            Layout.minimumWidth: 72
            Layout.preferredHeight: 18
            Layout.alignment: Qt.AlignVCenter

            Canvas {
                id: matrixCanvas
                anchors.fill: parent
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
                    function onYearProgressDataChanged(): void { matrixCanvas.repaint() }
                    function onActiveMonthChanged(): void { matrixCanvas.repaint() }
                    function onViewingMonthInCurrentYearChanged(): void { matrixCanvas.repaint() }
                    function onAccentChanged(): void { matrixCanvas.repaint() }
                    function onInkChanged(): void { matrixCanvas.repaint() }
                    function onSoftTrackBgChanged(): void { matrixCanvas.repaint() }
                    function onPopupSurfaceColorChanged(): void { matrixCanvas.repaint() }
                    function on_IsDarkChanged(): void { matrixCanvas.repaint() }
                }

                onPaint: {
                    const ctx = getContext("2d")
                    if (!ctx || width <= 8 || height <= 6) return
                    ctx.clearRect(0, 0, width, height)

                    const data = root.yearProgressData
                    const rects = YearProgress.computeMonthRects(width)
                    if (!rects.length) return

                    const capH = 6.5
                    const capY = Math.max(2.0, Math.round((height - capH) * 0.5) - 0.5)
                    const capR = capH * 0.5

                    function traceCapsule(x, y, w, h, r) {
                        const rad = Math.min(r, w * 0.5, h * 0.5)
                        ctx.beginPath()
                        ctx.moveTo(x + rad, y)
                        ctx.lineTo(x + w - rad, y)
                        ctx.arcTo(x + w, y, x + w, y + rad, rad)
                        ctx.lineTo(x + w, y + h - rad)
                        ctx.arcTo(x + w, y + h, x + w - rad, y + h, rad)
                        ctx.lineTo(x + rad, y + h)
                        ctx.arcTo(x, y + h, x, y + h - rad, rad)
                        ctx.lineTo(x, y + rad)
                        ctx.arcTo(x, y, x + rad, y, rad)
                        ctx.closePath()
                    }

                    // Delicate vertical quarter-boundary hairlines inside the 3 quarter gaps
                    ctx.strokeStyle = ColorUtils.applyAlpha(root.ink, root._isDark ? 0.16 : 0.14).toString()
                    ctx.lineWidth = 1.0
                    ctx.lineCap = "round"
                    for (const qIdx of [2, 5, 8]) {
                        const leftEnd = rects[qIdx].x + rects[qIdx].width
                        const rightStart = rects[qIdx + 1].x
                        const divX = (leftEnd + rightStart) * 0.5
                        ctx.beginPath()
                        ctx.moveTo(divX, capY + 0.8)
                        ctx.lineTo(divX, capY + capH - 0.8)
                        ctx.stroke()
                    }

                    for (let i = 0; i < rects.length; ++i) {
                        const r = rects[i]
                        const m = data.months[i]
                        const isActive = root.activeMonth === i
                        const isViewing = root.viewingMonthInCurrentYear === i

                        // Base capsule track
                        traceCapsule(r.x, capY, r.width, capH, capR)
                        if (m.state === "past") {
                            const sameQuarter = m.quarter === data.quarter
                            const baseAlpha = sameQuarter
                                ? (root._isDark ? 0.82 : 0.86)
                                : ((root._isDark ? 0.54 : 0.62) + (i / 11) * 0.20)
                            ctx.fillStyle = ColorUtils.applyAlpha(root.accent, isActive ? 0.98 : baseAlpha).toString()
                            ctx.fill()
                        } else if (m.state === "current") {
                            ctx.fillStyle = root.softTrackBg.toString()
                            ctx.fill()

                            // Live fractional fill inside current month capsule
                            if (m.fill > 0.005) {
                                const fillW = Math.max(1.8, r.width * m.fill)
                                ctx.save()
                                traceCapsule(r.x, capY, r.width, capH, capR)
                                ctx.clip()
                                ctx.fillStyle = ColorUtils.applyAlpha(root.accent, 0.94).toString()
                                ctx.fillRect(r.x, capY, fillW, capH)
                                ctx.restore()
                            }

                            // Crisp rim framing the active month
                            traceCapsule(r.x + 0.5, capY + 0.5, Math.max(1, r.width - 1), capH - 1, Math.max(1, capR - 0.5))
                            ctx.strokeStyle = ColorUtils.applyAlpha(root.accent, isActive ? 0.98 : 0.68).toString()
                            ctx.lineWidth = 1.0
                            ctx.stroke()

                            // Luminous live playhead needle at exact today-progress
                            // Cut a clean transparent halo out of the capsule so opaque or translucent
                            // Calendar Popup surfaces show through without any color mismatch.
                            const needleX = Math.max(r.x + 1.5, Math.min(r.x + r.width - 1.5, r.x + r.width * m.fill))
                            ctx.save()
                            ctx.globalCompositeOperation = "destination-out"
                            ctx.strokeStyle = "#000000"
                            ctx.lineWidth = 2.6
                            ctx.lineCap = "round"
                            ctx.beginPath()
                            ctx.moveTo(needleX, capY - 1.0)
                            ctx.lineTo(needleX, capY + capH + 1.0)
                            ctx.stroke()
                            ctx.restore()

                            ctx.strokeStyle = root.accent.toString()
                            ctx.lineWidth = 1.5
                            ctx.beginPath()
                            ctx.moveTo(needleX, capY - 1.0)
                            ctx.lineTo(needleX, capY + capH + 1.0)
                            ctx.stroke()
                        } else {
                            ctx.fillStyle = isActive
                                ? ColorUtils.applyAlpha(root.accent, root._isDark ? 0.28 : 0.24).toString()
                                : root.softTrackBg.toString()
                            ctx.fill()
                        }

                        // Subtle hover/keyboard-focus outline for non-current months
                        if (isActive && m.state !== "current") {
                            traceCapsule(r.x + 0.5, capY + 0.5, Math.max(1, r.width - 1), capH - 1, Math.max(1, capR - 0.5))
                            ctx.strokeStyle = ColorUtils.applyAlpha(root.accent, 0.82).toString()
                            ctx.lineWidth = 1.0
                            ctx.stroke()
                        }

                        // Sleek horizontal accent underline pill beneath the viewed month when browsing another month
                        if (isViewing && i !== data.monthIndex) {
                            const pillW = Math.min(r.width * 0.62, 8.0)
                            const pillH = 2.0
                            const pillX = r.x + (r.width - pillW) * 0.5
                            const pillY = Math.min(height - pillH - 0.5, capY + capH + 2.5)
                            traceCapsule(pillX, pillY, pillW, pillH, pillH * 0.5)
                            ctx.fillStyle = ColorUtils.applyAlpha(root.accent, 0.94).toString()
                            ctx.fill()
                        }
                    }
                }
            }

            MouseArea {
                id: matrixMouse
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onPositionChanged: mouse => {
                    root.hoveredMonth = YearProgress.monthIndexAtX(mouse.x, width)
                }
                onExited: root.hoveredMonth = -1
                onClicked: mouse => {
                    const idx = YearProgress.monthIndexAtX(mouse.x, width)
                    if (idx >= 0 && idx < 12)
                        root.monthSelected(idx)
                }
            }
        }

        // Inline Year Progress Percentage alongside the progress bar
        StyledText {
            id: percentText
            objectName: "calendarYearProgressPercent"
            Layout.alignment: Qt.AlignVCenter
            text: root.yearProgressData.percentText
            color: root.accent
            font {
                pixelSize: Appearance.font.pixelSize.smaller
                weight: Font.DemiBold
                family: Appearance.font.family.numbers
                features: ({ "tnum": 1 })
            }
        }
    }
}
