pragma ComponentBehavior: Bound

import QtQuick
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

Item {
    id: root
    objectName: "barCavaEqualizerModule"

    property bool vertical: false
    property real contentRotation: 0
    property string visualStyle: "bars"
    property var moduleSettings: null
    property bool editPreview: false
    readonly property string effectiveVisualStyle: {
        const s = String(root.visualStyle || "").trim().toLowerCase()
        if (s === "line" || s === "wave" || s === "ribbon" || s === "dots")
            return s
        return "bars"
    }
    // AbyssBarModule already rotates its Loader by contentRotation while passing
    // vertical: false and horizontal dimensions; only classic vertical BarContent
    // sets vertical: true and expects internal 90° rotation + swapped axes.
    readonly property bool isVertical: root.vertical
    readonly property bool contentAvailable: true

    readonly property int configuredWidth: {
        const overrideW = root.moduleSettings?.width
        const hasOverride = overrideW !== undefined && overrideW !== null
            && typeof overrideW !== "boolean"
            && String(overrideW).trim() !== ""
            && Number.isFinite(Number(overrideW))
        const configured = hasOverride
            ? Number(overrideW)
            : Number(Config.options?.bar?.cava?.width ?? 120)
        return Number.isFinite(configured)
            ? Math.max(48, Math.min(480, Math.round(configured)))
            : 120
    }
    readonly property int configuredHeight: Math.max(10, Math.min(30, Number(Config.options?.bar?.cava?.height ?? 22)))
    readonly property int barSpacing: Math.max(1, Math.min(6, Number(root.moduleSettings?.barSpacing ?? Config.options?.bar?.cava?.barSpacing ?? 2)))
    readonly property int barRadius: Math.max(0, Math.min(6, Number(Config.options?.bar?.cava?.barRadius ?? 2)))
    readonly property bool mirrorBars: Boolean(Config.options?.bar?.cava?.mirror ?? false)
    readonly property string configuredColorSource: String(root.moduleSettings?.colorSource ?? Config.options?.appearance?.cava?.colorSource ?? "theme")
    readonly property int configuredGradientCount: Math.max(1, Math.min(8, Math.round(Number(root.moduleSettings?.gradientCount ?? Config.options?.appearance?.cava?.gradientCount ?? 8) || 8)))
    readonly property bool stereoSource: root.moduleSettings?.stereo !== undefined
        ? Boolean(root.moduleSettings.stereo)
        : (Config.options?.appearance?.cava?.stereo ?? true)
    readonly property int configuredBarCount: Math.max(0, Math.min(200, Math.round(Number(root.moduleSettings?.bars ?? Config.options?.appearance?.cava?.bars ?? 0) || 0)))
    readonly property int configuredWaveOpacity: Math.max(5, Math.min(100, Math.round(Number(root.moduleSettings?.waveOpacity ?? Config.options?.appearance?.cava?.waveOpacity ?? 30) || 30)))

    readonly property real hostSpan: {
        const liveSpan = root.isVertical ? root.height : root.width
        return liveSpan > 1 ? liveSpan : root.configuredWidth
    }
    readonly property real hostCross: {
        const liveCross = root.isVertical ? root.width : root.height
        return liveCross > 1 ? liveCross : Number(Appearance.sizes.barHeight)
    }
    readonly property real innerSpan: Math.max(24, root.hostSpan - 10)
    readonly property real minBarWidth: 1.5
    readonly property real minBarGap: 1.0
    readonly property int maxFittingBars: Math.max(4, Math.floor((root.innerSpan + root.minBarGap) / (root.minBarWidth + root.minBarGap)))

    readonly property int effectiveBarCount: {
        if (root.configuredBarCount > 0) {
            return Math.max(4, Math.min(root.maxFittingBars, root.configuredBarCount))
        }
        const autoCount = Math.floor((root.innerSpan + root.barSpacing) / (3 + root.barSpacing))
        return Math.max(8, Math.min(root.maxFittingBars, Math.min(48, autoCount)))
    }

    readonly property real effectiveGap: {
        if (root.effectiveBarCount <= 1) return 0
        const maxAllowedGap = (root.innerSpan - root.effectiveBarCount * root.minBarWidth) / (root.effectiveBarCount - 1)
        return Math.max(root.minBarGap, Math.min(root.barSpacing, maxAllowedGap))
    }

    readonly property real barWidth: {
        if (root.effectiveBarCount <= 0) return root.minBarWidth
        return Math.max(1.2, (root.innerSpan - (root.effectiveBarCount - 1) * root.effectiveGap) / root.effectiveBarCount)
    }

    readonly property real barPitch: root.effectiveBarCount > 1
        ? (root.innerSpan - root.barWidth) / (root.effectiveBarCount - 1)
        : 0

    property bool audioWakeProbe: false
    readonly property bool audioSignalActive: cavaProcess.audioSignalActive

    clip: true
    implicitWidth: root.isVertical ? Number(Appearance.sizes.barHeight) : root.configuredWidth
    implicitHeight: root.isVertical ? root.configuredWidth : Number(Appearance.sizes.barHeight)

    CavaProcess {
        id: cavaProcess
        active: (root.visible || root.audioWakeProbe) && (MprisController.anyAudioPlaying || Audio.hasActivePlayback)
        sampleCount: Math.max(32, root.effectiveBarCount)
        mono: !root.stereoSource
    }

    property var _scratchA: []
    property var _scratchB: []
    property bool _scratchFlip: false
    readonly property var _idleNormalized: {
        const count = Math.max(1, root.effectiveBarCount)
        const out = new Array(count)
        out.fill(0)
        return out
    }
    readonly property var _previewNormalized: {
        const count = Math.max(1, root.effectiveBarCount)
        const out = new Array(count)
        for (let i = 0; i < count; ++i) {
            const t = count > 1 ? (i / (count - 1)) : 0.5
            const env = Math.pow(Math.sin(t * Math.PI), 1.2)
            const harmonic = 0.68 + 0.32 * Math.cos((t - 0.5) * Math.PI * 5.0)
            out[i] = Math.max(0.10, Math.min(0.95, 0.14 + env * harmonic * 0.78))
        }
        return out
    }

    // Upstream symmetric stereo presentation: CAVA outputs mirrored stereo frames
    // ([L_high..L_low, R_low..R_high]) so mapping samples directly across bars
    // keeps stereo bass symmetric at the center and highs tapering toward both edges,
    // while mono mode maps linearly left-to-right and silence settles to 0.
    function _fillNormalizedBars(pts, ceilingValue, barCount, isStereo, signalActive, out): var {
        const count = Math.max(1, Number(barCount) || 1)
        out.length = count
        const len = pts ? pts.length : 0
        if (!signalActive || len <= 0) {
            for (let i = 0; i < count; ++i) out[i] = 0
            return out
        }
        const ceiling = Math.max(1, Number(ceilingValue) || 20)
        const upsample = count > len && len > 1
        for (let idx = 0; idx < count; ++idx) {
            let level = 0
            if (upsample) {
                const pos = (idx * (len - 1)) / Math.max(1, count - 1)
                const lo = Math.floor(pos)
                const hi = Math.min(len - 1, lo + 1)
                const frac = pos - lo
                const vLo = Math.max(0, Number(pts[lo] || 0))
                const vHi = Math.max(0, Number(pts[hi] || 0))
                level = vLo * (1 - frac) + vHi * frac
            } else {
                const start = Math.floor(idx * len / count)
                const end = Math.min(len, Math.max(start + 1, Math.ceil((idx + 1) * len / count)))
                let sum = 0
                let peak = 0
                let cnt = 0
                for (let k = start; k < end; ++k) {
                    const s = Math.max(0, Number(pts[k] || 0))
                    sum += s
                    if (s > peak) peak = s
                    cnt++
                }
                const avg = cnt > 0 ? (sum / cnt) : 0
                level = avg * 0.62 + peak * 0.38
            }
            const clamped = Math.max(0, Math.min(1.0, level / ceiling))
            out[idx] = clamped > 0.002 ? Math.pow(clamped, 0.82) : 0
        }
        return out
    }

    function computeNormalizedBars(pts, ceilingValue, barCount, isStereo, signalActive): var {
        return root._fillNormalizedBars(pts, ceilingValue, barCount, isStereo, signalActive, new Array(Math.max(1, Number(barCount) || 1)))
    }

    readonly property var paletteColors: {
        void CavaTheme.themeColors
        void CavaTheme.vibrantColors
        void CavaTheme.coverColors
        const pal = CavaTheme.colorsFor(root.configuredColorSource, root.configuredGradientCount)
        if (pal && pal.length > 0) return pal
        return [
            Appearance.colors.colPrimary,
            Appearance.colors.colSecondary,
            Appearance.colors.colTertiary
        ]
    }

    function _lerpColor(a: color, b: color, t: real): color {
        const f = Math.max(0, Math.min(1, t))
        return Qt.rgba(
            a.r + (b.r - a.r) * f,
            a.g + (b.g - a.g) * f,
            a.b + (b.b - a.b) * f,
            a.a + (b.a - a.a) * f
        )
    }

    // Precomputed per-bar palette (mirrored symmetrically in stereo mode) — zero per-frame Qt.rgba() churn.
    readonly property var cachedBarColors: {
        const count = Math.max(1, root.effectiveBarCount)
        const pal = root.paletteColors
        const out = new Array(count)
        if (!pal || pal.length === 0) {
            out.fill(Appearance.colors.colPrimary)
            return out
        }
        if (pal.length === 1) {
            out.fill(pal[0])
            return out
        }
        const symmetric = root.stereoSource
        for (let idx = 0; idx < count; ++idx) {
            const linear = count > 1 ? (idx / (count - 1)) : 0
            const pos = symmetric ? (1.0 - Math.abs(linear * 2.0 - 1.0)) : linear
            const scaled = pos * (pal.length - 1)
            const lo = Math.max(0, Math.min(pal.length - 1, Math.floor(scaled)))
            const hi = Math.max(0, Math.min(pal.length - 1, lo + 1))
            out[idx] = root._lerpColor(pal[lo], pal[hi], scaled - lo)
        }
        return out
    }

    function barColorForIndex(idx: int, count: int, normVal: real): color {
        const cached = root.cachedBarColors
        if (cached && idx >= 0 && idx < cached.length)
            return cached[idx]
        return Appearance.colors.colPrimary
    }

    Item {
        id: barsContainer
        anchors.centerIn: parent
        width: root.innerSpan
        height: Math.min(root.configuredHeight, Math.max(6, root.hostCross - 4))
        rotation: root.vertical ? 90 : 0
        clip: true

        // Imperative double-buffered frame rebuild (matching BarCavaVisualizer) avoids
        // self-mutating QML binding loops and redundant ceiling-decay recomputation.
        property var targetNormalized: root._idleNormalized
        readonly property real activeOpacity: cavaProcess.audioSignalActive
            ? 0.96
            : (root.editPreview ? 0.84 : 0.34)
        readonly property real lineStroke: Math.max(2, Math.min(3.2, barsContainer.height * 0.14))

        function sampleX(idx: int): real {
            const count = Math.max(1, root.effectiveBarCount)
            if (count <= 1)
                return barsContainer.width * 0.5
            return (idx / (count - 1)) * barsContainer.width
        }

        function sampleY(level: real): real {
            const h = barsContainer.height
            const clamped = Math.max(0, Math.min(1, level))
            const pad = Math.max(1.5, barsContainer.lineStroke * 0.55)
            if (root.mirrorBars)
                return h * 0.5 - clamped * Math.max(1, h * 0.5 - pad)
            return (h - pad) - clamped * Math.max(1, h - pad * 2)
        }

        function rebuildTargetNormalized(): void {
            if (!root.visible) {
                if (targetNormalized !== root._idleNormalized)
                    targetNormalized = root._idleNormalized
                return
            }
            if (!cavaProcess.audioSignalActive) {
                const fallback = root.editPreview ? root._previewNormalized : root._idleNormalized
                if (targetNormalized !== fallback)
                    targetNormalized = fallback
                return
            }
            const count = root.effectiveBarCount
            const nextFlip = !root._scratchFlip
            const cand = nextFlip ? root._scratchA : root._scratchB
            root._fillNormalizedBars(
                cavaProcess.points,
                cavaProcess.normalizationCeiling,
                count,
                root.stereoSource,
                true,
                cand
            )
            const prev = barsContainer.targetNormalized
            if (prev && prev.length === count) {
                let maxDelta = 0
                for (let i = 0; i < count; ++i) {
                    const d = Math.abs(cand[i] - prev[i])
                    if (d > maxDelta) {
                        maxDelta = d
                        if (maxDelta > 0.004)
                            break
                    }
                }
                if (maxDelta <= 0.004)
                    return
            }
            root._scratchFlip = nextFlip
            targetNormalized = cand
        }

        Connections {
            target: cavaProcess
            function onPointsChanged(): void { barsContainer.rebuildTargetNormalized() }
            function onAudioSignalActiveChanged(): void { barsContainer.rebuildTargetNormalized() }
        }
        Connections {
            target: root
            function onVisibleChanged(): void { barsContainer.rebuildTargetNormalized() }
            function onEffectiveBarCountChanged(): void { barsContainer.rebuildTargetNormalized() }
            function on_PreviewNormalizedChanged(): void { barsContainer.rebuildTargetNormalized() }
            function on_IdleNormalizedChanged(): void { barsContainer.rebuildTargetNormalized() }
            function onStereoSourceChanged(): void { barsContainer.rebuildTargetNormalized() }
            function onEditPreviewChanged(): void { barsContainer.rebuildTargetNormalized() }
        }
        Component.onCompleted: barsContainer.rebuildTargetNormalized()

        // 1. Bars (default classic Cava equalizer)
        Repeater {
            model: (root.visible && root.effectiveVisualStyle === "bars") ? root.effectiveBarCount : 0

            Item {
                id: barSlot
                required property int index
                readonly property real slotWidth: root.barWidth
                x: root.effectiveBarCount > 1
                    ? (index * root.barPitch)
                    : (barsContainer.width - slotWidth) / 2
                y: 0
                width: slotWidth
                height: barsContainer.height

                property real normalizedPoint: (index < barsContainer.targetNormalized.length)
                    ? barsContainer.targetNormalized[index] : 0
                Behavior on normalizedPoint {
                    enabled: Appearance.animationsEnabled && root.visible
                    NumberAnimation { duration: 42; easing.type: Easing.OutQuad }
                }
                readonly property real activeBarHeight: Math.max(2, Math.round(normalizedPoint * barSlot.height))
                readonly property color activeColor: root.barColorForIndex(index, root.effectiveBarCount, 0)

                Rectangle {
                    objectName: "barCavaBarRect"
                    width: barSlot.slotWidth
                    height: barSlot.activeBarHeight
                    topLeftRadius: Math.min(root.barRadius, width / 2)
                    topRightRadius: Math.min(root.barRadius, width / 2)
                    bottomLeftRadius: root.mirrorBars ? topLeftRadius : Math.min(1, width / 2)
                    bottomRightRadius: root.mirrorBars ? topRightRadius : Math.min(1, width / 2)
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: root.mirrorBars
                        ? (barSlot.height - height) / 2
                        : (barSlot.height - height)
                    color: barSlot.activeColor
                    opacity: barsContainer.activeOpacity
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled && root.visible
                        NumberAnimation { duration: 160; easing.type: Easing.OutQuad }
                    }
                }
            }
        }

        // 2. Line (continuous GPU scene-graph polyline segments)
        Repeater {
            model: (root.visible && root.effectiveVisualStyle === "line") ? Math.max(0, root.effectiveBarCount - 1) : 0

            Item {
                id: lineSeg
                objectName: "barCavaLineSegment"
                required property int index
                property real level0: (index < barsContainer.targetNormalized.length)
                    ? barsContainer.targetNormalized[index] : 0
                property real level1: ((index + 1) < barsContainer.targetNormalized.length)
                    ? barsContainer.targetNormalized[index + 1] : 0
                Behavior on level0 {
                    enabled: Appearance.animationsEnabled && root.visible
                    NumberAnimation { duration: 42; easing.type: Easing.OutQuad }
                }
                Behavior on level1 {
                    enabled: Appearance.animationsEnabled && root.visible
                    NumberAnimation { duration: 42; easing.type: Easing.OutQuad }
                }
                readonly property real x0: barsContainer.sampleX(index)
                readonly property real x1: barsContainer.sampleX(index + 1)
                readonly property real y0: barsContainer.sampleY(level0)
                readonly property real y1: barsContainer.sampleY(level1)
                readonly property real dx: x1 - x0
                readonly property real dy: y1 - y0
                readonly property real segLen: Math.sqrt(dx * dx + dy * dy)
                readonly property real mirY0: barsContainer.height - y0
                readonly property real mirY1: barsContainer.height - y1
                readonly property real mirDy: mirY1 - mirY0
                readonly property real mirLen: Math.sqrt(dx * dx + mirDy * mirDy)
                readonly property color segColor: root.barColorForIndex(index, root.effectiveBarCount, 0)

                Rectangle {
                    x: lineSeg.x0
                    y: lineSeg.y0 - barsContainer.lineStroke * 0.5
                    width: lineSeg.segLen + barsContainer.lineStroke * 0.45
                    height: barsContainer.lineStroke
                    radius: height * 0.5
                    transformOrigin: Item.Left
                    rotation: Math.atan2(lineSeg.dy, lineSeg.dx) * 180 / Math.PI
                    color: lineSeg.segColor
                    opacity: barsContainer.activeOpacity
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled && root.visible
                        NumberAnimation { duration: 160; easing.type: Easing.OutQuad }
                    }
                }

                Rectangle {
                    visible: root.mirrorBars
                    x: lineSeg.x0
                    y: lineSeg.mirY0 - barsContainer.lineStroke * 0.5
                    width: lineSeg.mirLen + barsContainer.lineStroke * 0.45
                    height: barsContainer.lineStroke
                    radius: height * 0.5
                    transformOrigin: Item.Left
                    rotation: Math.atan2(lineSeg.mirDy, lineSeg.dx) * 180 / Math.PI
                    color: lineSeg.segColor
                    opacity: barsContainer.activeOpacity * 0.85
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled && root.visible
                        NumberAnimation { duration: 160; easing.type: Easing.OutQuad }
                    }
                }
            }
        }

        // 3 & 4. Wave (continuous smooth filled silhouette + crest) and Ribbon (centered symmetric silk ribbon)
        // Single unified Canvas polygon eliminates stair-step sub-strip gaps under steep wave slopes.
        Loader {
            id: waveRibbonLoader
            anchors.fill: parent
            active: root.visible && (root.effectiveVisualStyle === "wave" || root.effectiveVisualStyle === "ribbon")
            sourceComponent: Canvas {
                id: waveRibbonCanvas
                objectName: root.effectiveVisualStyle === "ribbon" ? "barCavaRibbonColumn" : "barCavaWaveColumn"
                anchors.fill: parent
                antialiasing: true
                readonly property bool isRibbon: root.effectiveVisualStyle === "ribbon" || root.mirrorBars
                readonly property var samples: barsContainer.targetNormalized
                readonly property int barCount: root.effectiveBarCount
                readonly property var colors: root.paletteColors
                readonly property bool stereo: root.stereoSource
                readonly property real waveFillAlpha: Math.max(0.05, Math.min(1.0, root.configuredWaveOpacity / 100))
                readonly property real strokeWidth: Math.max(1.8, barsContainer.lineStroke * 0.9)
                property var _displaySamples: new Float32Array(0)
                property var _upperX: new Float32Array(0)
                property var _upperY: new Float32Array(0)
                property var _lowerX: new Float32Array(0)
                property var _lowerY: new Float32Array(0)
                property var _cachedBrush: null
                property bool _brushDirty: true
                property real renderOpacity: barsContainer.activeOpacity
                Behavior on renderOpacity {
                    enabled: Appearance.animationsEnabled && root.visible
                    NumberAnimation { duration: 160; easing.type: Easing.OutQuad }
                }

                function _syncDisplaySamples(immediate: bool): void {
                    const target = waveRibbonCanvas.samples ?? []
                    const count = Math.max(1, waveRibbonCanvas.barCount)
                    const liveAudio = cavaProcess.audioSignalActive
                    let disp = waveRibbonCanvas._displaySamples
                    const sizeMatch = disp && disp.length === count
                    const animate = !immediate && Appearance.animationsEnabled && root.visible && sizeMatch
                    if (!sizeMatch) {
                        disp = new Float32Array(count)
                        waveRibbonCanvas._displaySamples = disp
                    }
                    if (!animate) {
                        for (let i = 0; i < count; ++i)
                            disp[i] = (i < target.length) ? Math.max(0, Math.min(1, Number(target[i]) || 0)) : 0
                        waveSmoothTimer.stop()
                        _schedulePaint()
                        return
                    }
                    let anyDelta = false
                    for (let i = 0; i < count; ++i) {
                        const tgt = (i < target.length) ? Math.max(0, Math.min(1, Number(target[i]) || 0)) : 0
                        const cur = disp[i]
                        const diff = tgt - cur
                        if (Math.abs(diff) > 0.008) {
                            const alpha = tgt >= cur ? 0.56 : 0.42
                            const nextVal = cur + diff * alpha
                            disp[i] = nextVal
                            if (Math.abs(tgt - nextVal) > 0.008)
                                anyDelta = true
                        } else {
                            disp[i] = tgt
                        }
                    }
                    // Restrict waveSmoothTimer strictly to silence decay so live Cava frames never double-step EMA.
                    if (anyDelta && !liveAudio) {
                        if (!waveSmoothTimer.running)
                            waveSmoothTimer.start()
                    } else {
                        waveSmoothTimer.stop()
                    }
                    _schedulePaint()
                }

                Timer {
                    id: waveSmoothTimer
                    interval: 33
                    repeat: true
                    running: false
                    onTriggered: {
                        if (cavaProcess.audioSignalActive) {
                            stop()
                            return
                        }
                        waveRibbonCanvas._syncDisplaySamples(false)
                    }
                }

                function _schedulePaint(): void {
                    if (visible && width > 1 && height > 1)
                        requestPaint()
                }

                onSamplesChanged: _syncDisplaySamples(!cavaProcess.audioSignalActive && root.editPreview)
                onBarCountChanged: _syncDisplaySamples(true)
                onColorsChanged: { _brushDirty = true; _schedulePaint() }
                onRenderOpacityChanged: _schedulePaint()
                onWaveFillAlphaChanged: _schedulePaint()
                onIsRibbonChanged: _schedulePaint()
                onStereoChanged: { _brushDirty = true; _schedulePaint() }
                onStrokeWidthChanged: _schedulePaint()
                onWidthChanged: { _brushDirty = true; _schedulePaint() }
                onHeightChanged: _schedulePaint()
                onVisibleChanged: {
                    if (!visible) waveSmoothTimer.stop()
                    else _syncDisplaySamples(true)
                }
                Component.onCompleted: _syncDisplaySamples(true)

                function _resolveBrush(ctx): var {
                    if (!waveRibbonCanvas._brushDirty && waveRibbonCanvas._cachedBrush !== null)
                        return waveRibbonCanvas._cachedBrush
                    const pal = waveRibbonCanvas.colors
                    let brush
                    if (!pal || pal.length === 0) {
                        brush = String(Qt.color(Appearance.colors.colPrimary))
                    } else if (pal.length === 1 || width < 1) {
                        brush = String(Qt.color(pal[0]))
                    } else {
                        const grad = ctx.createLinearGradient(0, 0, width, 0)
                        const last = pal.length - 1
                        if (waveRibbonCanvas.stereo) {
                            for (let i = 0; i <= last; ++i) {
                                const c = String(Qt.color(pal[i]))
                                const pos = last > 0 ? (i / last) * 0.5 : 0.5
                                grad.addColorStop(pos, c)
                                if (pos < 0.5)
                                    grad.addColorStop(1.0 - pos, c)
                            }
                        } else {
                            for (let i = 0; i <= last; ++i)
                                grad.addColorStop(last > 0 ? (i / last) : 0, String(Qt.color(pal[i])))
                        }
                        brush = grad
                    }
                    waveRibbonCanvas._cachedBrush = brush
                    waveRibbonCanvas._brushDirty = false
                    return brush
                }

                function _traceSmoothCoords(ctx, xs, ys, n: int, moveFirst: bool): void {
                    if (n <= 0)
                        return
                    if (moveFirst)
                        ctx.moveTo(xs[0], ys[0])
                    else
                        ctx.lineTo(xs[0], ys[0])
                    if (n === 1)
                        return
                    if (n === 2) {
                        ctx.lineTo(xs[1], ys[1])
                        return
                    }
                    for (let i = 1; i < n - 1; ++i) {
                        const xCur = xs[i]
                        const yCur = ys[i]
                        ctx.quadraticCurveTo(xCur, yCur, (xCur + xs[i + 1]) * 0.5, (yCur + ys[i + 1]) * 0.5)
                    }
                    ctx.lineTo(xs[n - 1], ys[n - 1])
                }

                onPaint: {
                    const ctx = getContext("2d")
                    ctx.reset()
                    ctx.clearRect(0, 0, width, height)
                    const count = Math.max(1, root.effectiveBarCount)
                    const arr = (waveRibbonCanvas._displaySamples && waveRibbonCanvas._displaySamples.length === count)
                        ? waveRibbonCanvas._displaySamples
                        : (waveRibbonCanvas.samples ?? [])
                    const ribbon = waveRibbonCanvas.isRibbon
                    const centerY = height * 0.5
                    const pad = Math.max(1.5, barsContainer.lineStroke * 0.5)
                    const spanY = ribbon ? Math.max(1, centerY - pad) : Math.max(1, height - pad * 2)
                    const invSpan = count > 1 ? (barsContainer.width / (count - 1)) : 0
                    const midX = barsContainer.width * 0.5

                    let ux = waveRibbonCanvas._upperX
                    let uy = waveRibbonCanvas._upperY
                    if (!ux || ux.length !== count) {
                        ux = new Float32Array(count)
                        uy = new Float32Array(count)
                        waveRibbonCanvas._upperX = ux
                        waveRibbonCanvas._upperY = uy
                    }
                    let lx = waveRibbonCanvas._lowerX
                    let ly = waveRibbonCanvas._lowerY
                    if (ribbon && (!lx || lx.length !== count)) {
                        lx = new Float32Array(count)
                        ly = new Float32Array(count)
                        waveRibbonCanvas._lowerX = lx
                        waveRibbonCanvas._lowerY = ly
                    }

                    const arrLen = arr.length
                    for (let i = 0; i < count; ++i) {
                        const x = count > 1 ? (i * invSpan) : midX
                        const lvl = (i < arrLen) ? Math.max(0, Math.min(1, Number(arr[i]) || 0)) : 0
                        const y = ribbon
                            ? (centerY - Math.max(1, lvl * spanY))
                            : ((height - pad) - lvl * spanY)
                        ux[i] = x
                        uy[i] = y
                        if (ribbon) {
                            const revIdx = count - 1 - i
                            lx[revIdx] = x
                            ly[revIdx] = centerY + Math.max(1, centerY - y)
                        }
                    }

                    const brush = waveRibbonCanvas._resolveBrush(ctx)
                    ctx.lineJoin = "round"
                    ctx.lineCap = "round"

                    if (count >= 2) {
                        ctx.beginPath()
                        waveRibbonCanvas._traceSmoothCoords(ctx, ux, uy, count, true)
                        if (ribbon) {
                            waveRibbonCanvas._traceSmoothCoords(ctx, lx, ly, count, false)
                        } else {
                            ctx.lineTo(ux[count - 1], height)
                            ctx.lineTo(ux[0], height)
                        }
                        ctx.closePath()
                        ctx.globalAlpha = waveRibbonCanvas.renderOpacity * waveRibbonCanvas.waveFillAlpha
                        ctx.fillStyle = brush
                        ctx.fill()
                    }

                    ctx.beginPath()
                    waveRibbonCanvas._traceSmoothCoords(ctx, ux, uy, count, true)
                    ctx.globalAlpha = waveRibbonCanvas.renderOpacity
                    ctx.strokeStyle = brush
                    ctx.lineWidth = waveRibbonCanvas.strokeWidth
                    ctx.stroke()

                    if (ribbon) {
                        ctx.beginPath()
                        waveRibbonCanvas._traceSmoothCoords(ctx, lx, ly, count, true)
                        ctx.globalAlpha = waveRibbonCanvas.renderOpacity * 0.92
                        ctx.strokeStyle = brush
                        ctx.lineWidth = waveRibbonCanvas.strokeWidth
                        ctx.stroke()
                    }
                }
            }
        }

        // 5. Dots (floating peak orbs with delicate frequency stems)
        Repeater {
            model: (root.visible && root.effectiveVisualStyle === "dots") ? root.effectiveBarCount : 0

            Item {
                id: dotSlot
                objectName: "barCavaDotSlot"
                required property int index
                readonly property real dotSize: Math.max(3, Math.min(6, root.barWidth + 1.4))
                x: root.effectiveBarCount > 1
                    ? (index * root.barPitch)
                    : (barsContainer.width - root.barWidth) / 2
                y: 0
                width: root.barWidth
                height: barsContainer.height

                property real normalizedPoint: (index < barsContainer.targetNormalized.length)
                    ? barsContainer.targetNormalized[index] : 0
                Behavior on normalizedPoint {
                    enabled: Appearance.animationsEnabled && root.visible
                    NumberAnimation { duration: 42; easing.type: Easing.OutQuad }
                }
                readonly property color dotColor: root.barColorForIndex(index, root.effectiveBarCount, 0)
                readonly property real topY: root.mirrorBars
                    ? (dotSlot.height * 0.5 - dotSize * 0.5 - normalizedPoint * Math.max(0, dotSlot.height * 0.5 - dotSize))
                    : ((dotSlot.height - dotSize) - normalizedPoint * Math.max(0, dotSlot.height - dotSize))
                readonly property real botY: dotSlot.height - dotSize - topY

                Rectangle {
                    visible: !root.mirrorBars && dotSlot.normalizedPoint > 0.04
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: dotSlot.topY + dotSlot.dotSize * 0.5
                    width: Math.max(1.2, dotSlot.dotSize * 0.34)
                    height: Math.max(0, dotSlot.height - y)
                    radius: width * 0.5
                    color: dotSlot.dotColor
                    opacity: barsContainer.activeOpacity * 0.28
                }

                Rectangle {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: dotSlot.topY
                    width: dotSlot.dotSize
                    height: dotSlot.dotSize
                    radius: width * 0.5
                    color: dotSlot.dotColor
                    opacity: barsContainer.activeOpacity
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled && root.visible
                        NumberAnimation { duration: 160; easing.type: Easing.OutQuad }
                    }
                }

                Rectangle {
                    visible: root.mirrorBars
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: dotSlot.botY
                    width: dotSlot.dotSize
                    height: dotSlot.dotSize
                    radius: width * 0.5
                    color: dotSlot.dotColor
                    opacity: barsContainer.activeOpacity * 0.88
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled && root.visible
                        NumberAnimation { duration: 160; easing.type: Easing.OutQuad }
                    }
                }
            }
        }
    }
}
