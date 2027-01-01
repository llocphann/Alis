pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import Quickshell.Hyprland
import Quickshell.Services.Mpris
import Quickshell.Services.SystemTray
import Quickshell.Wayland
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.bar as Shared
import qs.modules.bar.weather
import qs.modules.mediaControls
import qs.modules.abyss.looks
import qs.modules.abyss.content
import qs.modules.dock

// Native curved corner-wrap presentation for Screen Edge modules.
// Arranges each module's live interactive elements along a smooth 90-degree
// rounded corner spine (horizontal arm -> circular arc -> vertical arm).
Item {
    id: root
    required property string kind
    required property string outputName
    property bool editing: GlobalStates.abyssEditing
        || GlobalStates.desktopEditMode
        || GlobalStates.widgetEditMode
        && (GlobalStates.abyssEditorTargetOutput === "" || GlobalStates.abyssEditorTargetOutput === root.outputName)
    property bool detached: false
    property string wrapCorner: "topLeft"
    property real cornerSlide: 0.5
    property real wrapThickness: 32 * Appearance.fontSizeScale
    property real wrapArcRadius: 22
    property real contentScale: 1
    property string cavaStyle: "bars"
    property var moduleSettings: null
    property string placementId: ""
    property var onCommitDockPinnedApps: null
    property var dockMenuAnchorRoot: null
    property bool audioWakeProbe: false
    property bool alwaysShow: false
    property bool retainEditPreview: false
    readonly property bool cavaAudioSignalActive: root.kind === "cava"
        && Boolean(kindLoader.item?.cavaAudioSignalActive)
    readonly property bool conditionalLiveActive: kindLoader.item
        ? Boolean(root.kind === "timer"
            ? (kindLoader.item.anyActive || kindLoader.item.pinnedToBar || root.alwaysShow || kindLoader.item._popupActiveHold)
            : (kindLoader.item.liveContentAvailable || kindLoader.item.showAlwaysIdle))
        : false
    // Inherits rotation from parent Loader -> AbyssBarModule without coupling files.
    property int moduleRotation: Number(parent?.parent?.moduleRotation ?? parent?.parent?.parent?.moduleRotation ?? -1)
    readonly property bool contentAvailable: kindLoader.item
        ? (kindLoader.item.contentAvailable ?? true)
        : (root.editing || root.retainEditPreview || root.alwaysShow || (root.kind !== "timer" && root.kind !== "shellUpdate"))
    readonly property real naturalCornerSpan: Number(kindLoader.item?.naturalCornerSpan ?? 0)
    signal request(string kind)
    signal hoverRequest(string kind)
    signal hoverState(string kind, bool hovered)

    readonly property bool mirrorX: wrapCorner === "topRight" || wrapCorner === "bottomRight"
    readonly property bool mirrorY: wrapCorner === "bottomLeft" || wrapCorner === "bottomRight"
    readonly property int _cavaConfigHeight: Math.max(10, Math.min(30, Number(Config.options?.bar?.cava?.height ?? 22)))
    readonly property real _cavaSizeScale: root.contentScale
    readonly property real halfT: (root.kind === "cava" && !root.detached)
        ? Math.max(4, root._cavaConfigHeight * root._cavaSizeScale * 0.5 + 1.5)
        : Math.max(4, wrapThickness * 0.5)
    readonly property real safeRadius: Math.max(4, Math.min(wrapArcRadius, Math.max(4, Math.min(width, height) - halfT - 4)))
    readonly property real endPad: Math.max(4, halfT * 0.55)
    readonly property real segH: Math.max(0, (width - endPad) - (halfT + safeRadius))
    readonly property real segArc: Math.PI * 0.5 * safeRadius
    readonly property real segV: Math.max(0, (height - endPad) - (halfT + safeRadius))
    readonly property real totalPathLength: Math.max(1, segH + segArc + segV)

    // Parametric position, inward unit normal, and tangent angle along the
    // corner spine for t in [0, 1] (0 = horizontal arm tip, 0.5 ~= corner apex, 1 = vertical arm tip).
    function pointAt(t: real): var {
        const clamped = Math.max(0, Math.min(1, Number(t) || 0))
        const s = clamped * totalPathLength
        let lx = halfT
        let ly = halfT
        let nx = 0
        let ny = 1
        if (s <= segH) {
            lx = (width - endPad) - s
            ly = halfT
            nx = 0
            ny = 1
        } else if (s <= segH + segArc && safeRadius > 0.01) {
            const a = Math.max(0, Math.min(Math.PI * 0.5, (s - segH) / safeRadius))
            lx = halfT + safeRadius - safeRadius * Math.sin(a)
            ly = halfT + safeRadius - safeRadius * Math.cos(a)
            nx = Math.sin(a)
            ny = Math.cos(a)
        } else {
            const s2 = Math.max(0, s - segH - segArc)
            lx = halfT
            ly = halfT + safeRadius + s2
            nx = 1
            ny = 0
        }
        const x = mirrorX ? (width - lx) : lx
        const y = mirrorY ? (height - ly) : ly
        const inX = mirrorX ? -nx : nx
        const inY = mirrorY ? -ny : ny
        const radialDeg = Math.atan2(inY, inX) * 180 / Math.PI - 90
        return { x: x, y: y, nx: inX, ny: inY, angle: radialDeg }
    }

    // Extended corner spine helper allowing t < 0 (linear extrapolation past the
    // horizontal arm tip) and t > 1 (linear extrapolation past the vertical arm tip)
    // without altering pointAt(t) for other modules.
    function pointAtExtended(t: real): var {
        const rawT = Number(t) || 0
        if (rawT > 0 && rawT <= 1)
            return root.pointAt(rawT)
        const s = rawT * totalPathLength
        let lx = halfT
        let ly = halfT
        let nx = 0
        let ny = 1
        if (rawT <= 0) {
            lx = (halfT + safeRadius + segH) - s
            ly = halfT
            nx = 0
            ny = 1
        } else {
            const s2 = Math.max(0, s - segH - segArc)
            lx = halfT
            ly = halfT + safeRadius + s2
            nx = 1
            ny = 0
        }
        const x = mirrorX ? (width - lx) : lx
        const y = mirrorY ? (height - ly) : ly
        const inX = mirrorX ? -nx : nx
        const inY = mirrorY ? -ny : ny
        const radialDeg = Math.atan2(inY, inX) * 180 / Math.PI - 90
        return { x: x, y: y, nx: inX, ny: inY, angle: radialDeg }
    }

    readonly property var cornerPoint: Math.abs(root.cornerSlide - 0.5) <= 0.01
        ? pointAt((segH + segArc * 0.5) / totalPathLength)
        : pointAt(0.5)
    // Distinct names (never shadow QQuickItem's FINAL horizontalCenter/verticalCenter).
    // Start straight arm content cleanly past the corner arc so arm labels never collide with corner apex icons.
    readonly property var hArmCenter: {
        if (Math.abs(root.cornerSlide - 0.5) > 0.01) {
            const pt = pointAt(0.18)
            const onH = (0.18 * totalPathLength) <= (segH + segArc * 0.35)
            const span = onH
                ? Math.max(18, Math.min(totalPathLength * 0.32, Math.max(24, segH - 4)))
                : Math.max(18, Math.min(width - endPad, root.wrapThickness - 4))
            return { x: pt.x, y: pt.y, span: span }
        }
        const armStart = Math.min(width - endPad - 16, halfT + safeRadius + 2)
        const start = Math.max(halfT + 14, armStart)
        const span = Math.max(16, (width - endPad * 0.5) - start)
        const lx = start + span * 0.5
        return { x: mirrorX ? (width - lx) : lx, y: mirrorY ? (height - halfT) : halfT, span: span }
    }
    readonly property var vArmCenter: {
        if (Math.abs(root.cornerSlide - 0.5) > 0.01) {
            const pt = pointAt(0.82)
            const onV = (0.82 * totalPathLength) >= (segH + segArc * 0.65)
            const span = onV
                ? Math.max(18, Math.min(totalPathLength * 0.32, Math.max(24, segV - 4)))
                : Math.max(18, Math.min(height - endPad, root.wrapThickness - 4))
            return { x: pt.x, y: pt.y, span: span }
        }
        const armStart = Math.min(height - endPad - 16, halfT + safeRadius + 2)
        const start = Math.max(halfT + 14, armStart)
        const span = Math.max(16, (height - endPad * 0.5) - start)
        const ly = start + span * 0.5
        return { x: mirrorX ? (width - halfT) : halfT, y: mirrorY ? (height - ly) : ly, span: span }
    }

    // L-shaped hit-testing helper so the empty inner desktop quadrant never
    // steals hover or clicks when another AbyssPerimeter popup overlaps it.
    function containsArmPoint(px: real, py: real): bool {
        if (width <= 0 || height <= 0 || px < 0 || py < 0 || px > width || py > height)
            return false
        const strip = Math.max(24, wrapThickness) + 3
        const inHorizontalArm = mirrorY ? (py >= height - strip) : (py <= strip)
        const inVerticalArm = mirrorX ? (px >= width - strip) : (px <= strip)
        return inHorizontalArm || inVerticalArm
    }

    QtObject {
        id: armContainmentMask
        function contains(point: point): bool {
            return root.containsArmPoint(point.x, point.y)
        }
    }

    containmentMask: armContainmentMask

    Loader {
        id: kindLoader
        anchors.fill: parent
        sourceComponent: root.kind === "cava" ? cavaComp
            : root.kind === "workspaces" ? workspacesComp
            : root.kind === "resources" ? resourcesComp
            : root.kind === "clock" ? clockComp
            : root.kind === "media" ? mediaComp
            : root.kind === "battery" ? batteryComp
            : root.kind === "weather" ? weatherComp
            : root.kind === "activeWindow" ? activeWindowComp
            : root.kind === "utilButtons" ? utilButtonsComp
            : root.kind === "dock" ? dockComp
            : root.kind === "tray" ? trayComp
            : root.kind === "distroIcon" ? distroComp
            : root.kind === "timer" ? timerComp
            : root.kind === "shellUpdate" ? updateComp
            : fallbackComp
    }

    // ─── Cava Equalizer: Radial symmetric stereo bars curving around the 90° corner ───
    Component {
        id: cavaComp
        Item {
            id: cavaWrap
            anchors.fill: parent
            objectName: "cornerWrapCavaModule"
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
            // Rotation 180° flips bar growth: from screen edges inward toward the desktop.
            readonly property bool invertBars: root.moduleRotation === 180
            readonly property string configuredColorSource: String(root.moduleSettings?.colorSource ?? Config.options?.appearance?.cava?.colorSource ?? "theme")
            readonly property int configuredGradientCount: Math.max(1, Math.min(8, Math.round(Number(root.moduleSettings?.gradientCount ?? Config.options?.appearance?.cava?.gradientCount ?? 8) || 8)))
            readonly property bool stereoSource: root.moduleSettings?.stereo !== undefined
                ? Boolean(root.moduleSettings.stereo)
                : (Config.options?.appearance?.cava?.stereo ?? true)
            readonly property int configuredBarCount: Math.max(0, Math.min(200, Math.round(Number(root.moduleSettings?.bars ?? Config.options?.appearance?.cava?.bars ?? 0) || 0)))
            readonly property int configuredWaveOpacity: Math.max(5, Math.min(100, Math.round(Number(root.moduleSettings?.waveOpacity ?? Config.options?.appearance?.cava?.waveOpacity ?? 30) || 30)))

            readonly property real pathSpan: Math.max(24, root.totalPathLength)
            readonly property int autoBarCount: Math.max(6, Math.min(72, Math.floor((pathSpan + barSpacing * root.contentScale) / ((4 + barSpacing) * root.contentScale))))
            readonly property int effectiveBarCount: configuredBarCount > 0
                ? Math.max(1, Math.min(configuredBarCount, Math.max(1, Math.floor((pathSpan + barSpacing) / (2 + barSpacing)))))
                : autoBarCount
            readonly property real barWidth: {
                const count = Math.max(1, effectiveBarCount)
                const gapTotal = Math.max(0, count - 1) * barSpacing * Math.min(1.2, root.contentScale)
                return Math.max(1.5, Math.min(10, (pathSpan - gapTotal) / count))
            }
            readonly property real maxBarHeight: Math.max(6, Math.min(root.wrapThickness * 0.88, configuredHeight * root._cavaSizeScale))
            readonly property bool audioActive: MprisController.anyAudioPlaying || Audio.hasActivePlayback
            readonly property bool cavaAudioSignalActive: cornerCavaProc.audioSignalActive
            readonly property var paletteColors: {
                void CavaTheme.themeColors
                void CavaTheme.vibrantColors
                void CavaTheme.coverColors
                const pal = CavaTheme.colorsFor(cavaWrap.configuredColorSource, cavaWrap.configuredGradientCount)
                if (pal && pal.length > 0) return pal
                return [Appearance.colors.colPrimary, Appearance.colors.colSecondary, Appearance.colors.colTertiary]
            }

            // Precompute bar palette once per count/theme change to avoid per-frame Qt.rgba() churn.
            readonly property var cachedBarColors: {
                const count = Math.max(1, cavaWrap.effectiveBarCount)
                const pal = cavaWrap.paletteColors
                const out = new Array(count)
                if (!pal || pal.length === 0) {
                    out.fill(Appearance.colors.colPrimary)
                    return out
                }
                if (pal.length === 1) {
                    out.fill(pal[0])
                    return out
                }
                const symmetric = cavaWrap.stereoSource
                for (let idx = 0; idx < count; ++idx) {
                    const linear = count > 1 ? idx / (count - 1) : 0
                    const t = symmetric ? (1.0 - Math.abs(linear * 2.0 - 1.0)) : linear
                    const scaled = t * (pal.length - 1)
                    const lo = Math.min(pal.length - 1, Math.floor(scaled))
                    const hi = Math.min(pal.length - 1, lo + 1)
                    const f = scaled - lo
                    const a = Qt.color(pal[lo])
                    const b = Qt.color(pal[hi])
                    out[idx] = Qt.rgba(a.r + (b.r - a.r) * f, a.g + (b.g - a.g) * f, a.b + (b.b - a.b) * f, a.a + (b.a - a.a) * f)
                }
                return out
            }

            function barColorForIndex(idx: int, count: int): color {
                const cached = cavaWrap.cachedBarColors
                if (cached && idx >= 0 && idx < cached.length)
                    return cached[idx]
                return Appearance.colors.colPrimary
            }

            property var _scratchA: []
            property var _scratchB: []
            property bool _scratchFlip: false
            readonly property var _idleNormalized: {
                const count = Math.max(1, cavaWrap.effectiveBarCount)
                const out = new Array(count)
                out.fill(0)
                return out
            }
            readonly property var _previewNormalized: {
                const count = Math.max(1, cavaWrap.effectiveBarCount)
                const out = new Array(count)
                for (let i = 0; i < count; ++i) {
                    const t = count > 1 ? (i / (count - 1)) : 0.5
                    const env = Math.pow(Math.sin(t * Math.PI), 1.2)
                    const harmonic = 0.68 + 0.32 * Math.cos((t - 0.5) * Math.PI * 5.0)
                    out[i] = Math.max(0.10, Math.min(0.95, 0.14 + env * harmonic * 0.78))
                }
                return out
            }
            readonly property string effectiveVisualStyle: {
                const s = String(root.cavaStyle || "").trim().toLowerCase()
                if (s === "line" || s === "wave" || s === "ribbon" || s === "dots")
                    return s
                return "bars"
            }
            readonly property real activeOpacity: cornerCavaProc.audioSignalActive
                ? 0.96
                : ((root.editing || root.retainEditPreview) ? 0.84 : 0.34)
            readonly property real lineStroke: Math.max(2, Math.min(3.2, cavaWrap.maxBarHeight * 0.14))

            function curvePointForSample(idx: int, level: real, mirroredSide: int): var {
                const count = Math.max(1, cavaWrap.effectiveBarCount)
                const t = count > 1 ? (idx / (count - 1)) : 0.5
                const pt = root.pointAt(t)
                const lvl = Math.max(0, Math.min(1, Number(level) || 0))
                const halfH = Math.max(2, cavaWrap.maxBarHeight * 0.5 - cavaWrap.lineStroke * 0.45)
                let offset = 0
                if (mirroredSide !== 0) {
                    offset = mirroredSide * Math.max(1, lvl * halfH)
                } else if (cavaWrap.invertBars) {
                    offset = -halfH + lvl * (halfH * 2)
                } else {
                    offset = halfH - lvl * (halfH * 2)
                }
                const maxInward = Math.max(1.5, root.safeRadius - 0.75)
                if (offset > maxInward)
                    offset = maxInward
                return {
                    x: pt.x + pt.nx * offset,
                    y: pt.y + pt.ny * offset,
                    pt: pt
                }
            }

            // Upstream symmetric stereo presentation: CAVA outputs mirrored stereo
            // [L_high..L_low, R_low..R_high] so mapping samples directly across bars
            // places bass symmetrically at the center / corner apex and highs toward both tips.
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
                        const pos = (idx / Math.max(1, count - 1)) * (len - 1)
                        const lo = Math.floor(pos)
                        const hi = Math.min(len - 1, lo + 1)
                        const frac = pos - lo
                        const vLo = Math.max(0, Number(pts[lo] || 0))
                        const vHi = Math.max(0, Number(pts[hi] || 0))
                        level = vLo * (1 - frac) + vHi * frac
                    } else {
                        const binStart = Math.floor((idx * len) / count)
                        const binEnd = Math.min(len, Math.max(binStart + 1, Math.ceil(((idx + 1) * len) / count)))
                        let sum = 0
                        let peak = 0
                        let cnt = 0
                        for (let k = binStart; k < binEnd; ++k) {
                            const v = Math.max(0, Number(pts[k] || 0))
                            sum += v
                            if (v > peak) peak = v
                            cnt++
                        }
                        const avg = cnt > 0 ? (sum / cnt) : 0
                        level = avg * 0.62 + peak * 0.38
                    }
                    const norm = Math.max(0, Math.min(1, level / ceiling))
                    out[idx] = norm > 0.002 ? Math.pow(norm, 0.82) : 0
                }
                return out
            }

            function computeNormalizedBars(pts, ceilingValue, barCount, isStereo, signalActive): var {
                return cavaWrap._fillNormalizedBars(pts, ceilingValue, barCount, isStereo, signalActive, new Array(Math.max(1, Number(barCount) || 1)))
            }

            CavaProcess {
                id: cornerCavaProc
                active: (cavaWrap.visible || root.audioWakeProbe) && cavaWrap.audioActive
                sampleCount: Math.max(32, cavaWrap.effectiveBarCount)
                mono: !cavaWrap.stereoSource
                onPointsChanged: cavaWrap._rebuildTargetNormalized()
                onAudioSignalActiveChanged: cavaWrap._rebuildTargetNormalized()
            }

            // Imperative double-buffered frame rebuild with single-pass EMA
            // smoothing avoids per-bar Behavior/NumberAnimation storms inside
            // AbyssPerimeter while preserving smooth decay on silence.
            property var targetNormalized: cavaWrap._idleNormalized
            property var _rawFrameBuf: []

            Timer {
                id: cavaDecayTimer
                interval: 33
                repeat: true
                running: false
                onTriggered: {
                    if (!cavaWrap.visible || cornerCavaProc.audioSignalActive) {
                        stop()
                        return
                    }
                    const prev = cavaWrap.targetNormalized ?? []
                    const count = cavaWrap.effectiveBarCount
                    if (prev.length !== count) {
                        cavaWrap.targetNormalized = cavaWrap._idleNormalized
                        stop()
                        return
                    }
                    cavaWrap._scratchFlip = !cavaWrap._scratchFlip
                    const out = cavaWrap._scratchFlip ? cavaWrap._scratchA : cavaWrap._scratchB
                    out.length = count
                    let anyAlive = false
                    for (let i = 0; i < count; ++i) {
                        const next = (Number(prev[i]) || 0) * 0.65
                        if (next > 0.015) {
                            out[i] = next
                            anyAlive = true
                        } else {
                            out[i] = 0
                        }
                    }
                    if (!anyAlive) {
                        cavaWrap.targetNormalized = cavaWrap._idleNormalized
                        stop()
                    } else {
                        cavaWrap.targetNormalized = out
                    }
                }
            }

            function _rebuildTargetNormalized(): void {
                if (!cavaWrap.visible) {
                    cavaDecayTimer.stop()
                    if (cavaWrap.targetNormalized !== cavaWrap._idleNormalized)
                        cavaWrap.targetNormalized = cavaWrap._idleNormalized
                    return
                }
                if (!cornerCavaProc.audioSignalActive) {
                    if (root.editing || root.retainEditPreview) {
                        cavaDecayTimer.stop()
                        if (cavaWrap.targetNormalized !== cavaWrap._previewNormalized)
                            cavaWrap.targetNormalized = cavaWrap._previewNormalized
                        return
                    }
                    if (Appearance.animationsEnabled && cavaWrap.targetNormalized !== cavaWrap._idleNormalized
                            && cavaWrap.targetNormalized !== cavaWrap._previewNormalized) {
                        if (!cavaDecayTimer.running)
                            cavaDecayTimer.start()
                    } else {
                        cavaDecayTimer.stop()
                        if (cavaWrap.targetNormalized !== cavaWrap._idleNormalized)
                            cavaWrap.targetNormalized = cavaWrap._idleNormalized
                    }
                    return
                }
                cavaDecayTimer.stop()
                const count = cavaWrap.effectiveBarCount
                const raw = cavaWrap._fillNormalizedBars(
                    cornerCavaProc.points,
                    cornerCavaProc.normalizationCeiling,
                    count,
                    cavaWrap.stereoSource,
                    true,
                    cavaWrap._rawFrameBuf
                )
                const nextFlip = !cavaWrap._scratchFlip
                const cand = nextFlip ? cavaWrap._scratchA : cavaWrap._scratchB
                cand.length = count
                const prev = cavaWrap.targetNormalized
                const hasPrev = Boolean(prev && prev.length === count)
                const smooth = Appearance.animationsEnabled && hasPrev
                const alpha = smooth ? 0.58 : 1.0
                let maxDelta = hasPrev ? 0 : 1
                for (let i = 0; i < count; ++i) {
                    const target = raw[i]
                    const val = smooth ? (prev[i] + (target - prev[i]) * alpha) : target
                    cand[i] = val
                    if (hasPrev) {
                        const d = Math.abs(val - prev[i])
                        if (d > maxDelta) maxDelta = d
                    }
                }
                if (hasPrev && maxDelta <= 0.004)
                    return
                cavaWrap._scratchFlip = nextFlip
                cavaWrap.targetNormalized = cand
            }

            onVisibleChanged: cavaWrap._rebuildTargetNormalized()
            onEffectiveBarCountChanged: cavaWrap._rebuildTargetNormalized()
            on_PreviewNormalizedChanged: cavaWrap._rebuildTargetNormalized()
            on_IdleNormalizedChanged: cavaWrap._rebuildTargetNormalized()
            onStereoSourceChanged: cavaWrap._rebuildTargetNormalized()
            Connections {
                target: root
                function onEditingChanged(): void { cavaWrap._rebuildTargetNormalized() }
                function onRetainEditPreviewChanged(): void { cavaWrap._rebuildTargetNormalized() }
            }
            Component.onCompleted: cavaWrap._rebuildTargetNormalized()

            // 1. Bars (default corner-wrapped radial bars)
            Repeater {
                model: cavaWrap.effectiveVisualStyle === "bars" ? cavaWrap.effectiveBarCount : 0
                delegate: Item {
                    id: barNode
                    required property int index
                    readonly property real t: cavaWrap.effectiveBarCount > 1 ? index / (cavaWrap.effectiveBarCount - 1) : 0.5
                    readonly property var pt: root.pointAt(t)
                    readonly property real level: (index < cavaWrap.targetNormalized.length)
                        ? cavaWrap.targetNormalized[index] : 0
                    readonly property real barH: Math.max(2, Math.round(2 + Math.max(0, Math.min(1, level)) * Math.max(2, cavaWrap.maxBarHeight - 2)))
                    x: pt.x
                    y: pt.y
                    width: 0
                    height: 0
                    rotation: pt.angle

                    Rectangle {
                        objectName: "cornerWrapCavaBar"
                        x: -cavaWrap.barWidth * 0.5
                        y: cavaWrap.mirrorBars
                            ? (-barNode.barH * 0.5)
                            : cavaWrap.invertBars
                                ? (-cavaWrap.maxBarHeight * 0.5)
                                : (cavaWrap.maxBarHeight * 0.5 - barNode.barH)
                        width: cavaWrap.barWidth
                        height: barNode.barH
                        radius: Math.min(cavaWrap.barWidth * 0.5, cavaWrap.barRadius * root.contentScale)
                        color: cavaWrap.barColorForIndex(barNode.index, cavaWrap.effectiveBarCount)
                        opacity: cavaWrap.activeOpacity
                    }
                }
            }

            // 2. Line (continuous curved polyline around 90° corner)
            Repeater {
                model: cavaWrap.effectiveVisualStyle === "line" ? Math.max(0, cavaWrap.effectiveBarCount - 1) : 0
                delegate: Item {
                    id: cwLineSeg
                    objectName: "cornerWrapCavaLineSegment"
                    required property int index
                    readonly property real lvl0: (index < cavaWrap.targetNormalized.length) ? cavaWrap.targetNormalized[index] : 0
                    readonly property real lvl1: ((index + 1) < cavaWrap.targetNormalized.length) ? cavaWrap.targetNormalized[index + 1] : 0
                    readonly property var p0: cavaWrap.curvePointForSample(index, lvl0, cavaWrap.mirrorBars ? -1 : 0)
                    readonly property var p1: cavaWrap.curvePointForSample(index + 1, lvl1, cavaWrap.mirrorBars ? -1 : 0)
                    readonly property real dx: p1.x - p0.x
                    readonly property real dy: p1.y - p0.y
                    readonly property real segLen: Math.sqrt(dx * dx + dy * dy)
                    readonly property var mp0: cavaWrap.mirrorBars ? cavaWrap.curvePointForSample(index, lvl0, 1) : p0
                    readonly property var mp1: cavaWrap.mirrorBars ? cavaWrap.curvePointForSample(index + 1, lvl1, 1) : p1
                    readonly property real mdx: mp1.x - mp0.x
                    readonly property real mdy: mp1.y - mp0.y
                    readonly property real mLen: Math.sqrt(mdx * mdx + mdy * mdy)
                    readonly property color segColor: cavaWrap.barColorForIndex(index, cavaWrap.effectiveBarCount)

                    Rectangle {
                        x: cwLineSeg.p0.x
                        y: cwLineSeg.p0.y - cavaWrap.lineStroke * 0.5
                        width: cwLineSeg.segLen + cavaWrap.lineStroke * 0.45
                        height: cavaWrap.lineStroke
                        radius: height * 0.5
                        transformOrigin: Item.Left
                        rotation: Math.atan2(cwLineSeg.dy, cwLineSeg.dx) * 180 / Math.PI
                        color: cwLineSeg.segColor
                        opacity: cavaWrap.activeOpacity
                    }

                    Rectangle {
                        visible: cavaWrap.mirrorBars
                        x: cwLineSeg.mp0.x
                        y: cwLineSeg.mp0.y - cavaWrap.lineStroke * 0.5
                        width: cwLineSeg.mLen + cavaWrap.lineStroke * 0.45
                        height: cavaWrap.lineStroke
                        radius: height * 0.5
                        transformOrigin: Item.Left
                        rotation: Math.atan2(cwLineSeg.mdy, cwLineSeg.mdx) * 180 / Math.PI
                        color: cwLineSeg.segColor
                        opacity: cavaWrap.activeOpacity * 0.85
                    }
                }
            }

            // 3 & 4. Wave (continuous curved filled silhouette + crest) and Ribbon (curved symmetric silk ribbon)
            // Single unified Canvas polygon eliminates discrete-chord radial wedge gaps on the
            // outer arc and double-blended overlap seams on the inner arc of the 90° corner.
            Loader {
                id: cwWaveLoader
                anchors.fill: parent
                active: cavaWrap.effectiveVisualStyle === "wave" || cavaWrap.effectiveVisualStyle === "ribbon"
                sourceComponent: Canvas {
                    id: cwWaveCanvas
                    objectName: cavaWrap.effectiveVisualStyle === "ribbon" ? "cornerWrapCavaRibbon" : "cornerWrapCavaWave"
                    anchors.fill: parent
                    antialiasing: true
                    readonly property bool isRibbon: cavaWrap.effectiveVisualStyle === "ribbon" || cavaWrap.mirrorBars
                    readonly property var samples: cavaWrap.targetNormalized
                    readonly property var colors: cavaWrap.paletteColors
                    readonly property real renderOpacity: cavaWrap.activeOpacity
                    readonly property real waveFillAlpha: Math.max(0.05, Math.min(1.0, cavaWrap.configuredWaveOpacity / 100))
                    readonly property bool inverted: cavaWrap.invertBars
                    readonly property bool stereo: cavaWrap.stereoSource
                    readonly property string cornerKey: root.wrapCorner
                    readonly property int barCount: cavaWrap.effectiveBarCount
                    readonly property real maxBarH: cavaWrap.maxBarHeight
                    readonly property real arcR: root.safeRadius
                    readonly property real spineHalfT: root.halfT
                    readonly property real strokeWidth: Math.max(1.8, cavaWrap.lineStroke * 0.9)
                    property var _spineX: new Float32Array(0)
                    property var _spineY: new Float32Array(0)
                    property var _spineNX: new Float32Array(0)
                    property var _spineNY: new Float32Array(0)
                    property var _baseX: new Float32Array(0)
                    property var _baseY: new Float32Array(0)
                    property int _baseSteps: 0
                    property var _upperX: new Float32Array(0)
                    property var _upperY: new Float32Array(0)
                    property var _lowerX: new Float32Array(0)
                    property var _lowerY: new Float32Array(0)
                    property bool _geomDirty: true
                    property var _cachedBrush: null
                    property bool _brushDirty: true

                    function _schedulePaint(): void {
                        if (visible && width > 1 && height > 1)
                            requestPaint()
                    }

                    function _markGeomDirty(): void {
                        _geomDirty = true
                        _schedulePaint()
                    }

                    function _markGeomAndBrushDirty(): void {
                        _geomDirty = true
                        _brushDirty = true
                        _schedulePaint()
                    }

                    onSamplesChanged: _schedulePaint()
                    onColorsChanged: { _brushDirty = true; _schedulePaint() }
                    onRenderOpacityChanged: _schedulePaint()
                    onWaveFillAlphaChanged: _schedulePaint()
                    onIsRibbonChanged: _schedulePaint()
                    onInvertedChanged: _markGeomDirty()
                    onStereoChanged: { _brushDirty = true; _schedulePaint() }
                    onCornerKeyChanged: _markGeomAndBrushDirty()
                    onBarCountChanged: _markGeomDirty()
                    onMaxBarHChanged: _markGeomDirty()
                    onArcRChanged: _markGeomAndBrushDirty()
                    onSpineHalfTChanged: _markGeomAndBrushDirty()
                    onStrokeWidthChanged: _schedulePaint()
                    onWidthChanged: _markGeomAndBrushDirty()
                    onHeightChanged: _markGeomAndBrushDirty()
                    onVisibleChanged: _schedulePaint()
                    Component.onCompleted: _schedulePaint()

                    function _ensureStaticGeometry(count: int): void {
                        if (!cwWaveCanvas._geomDirty && cwWaveCanvas._spineX && cwWaveCanvas._spineX.length === count)
                            return
                        let sx = cwWaveCanvas._spineX
                        let sy = cwWaveCanvas._spineY
                        let snx = cwWaveCanvas._spineNX
                        let sny = cwWaveCanvas._spineNY
                        if (!sx || sx.length !== count) {
                            sx = new Float32Array(count)
                            sy = new Float32Array(count)
                            snx = new Float32Array(count)
                            sny = new Float32Array(count)
                            cwWaveCanvas._spineX = sx
                            cwWaveCanvas._spineY = sy
                            cwWaveCanvas._spineNX = snx
                            cwWaveCanvas._spineNY = sny
                        }
                        for (let i = 0; i < count; ++i) {
                            const t = count > 1 ? (i / (count - 1)) : 0.5
                            const pt = root.pointAt(t)
                            sx[i] = pt.x
                            sy[i] = pt.y
                            snx[i] = pt.nx
                            sny[i] = pt.ny
                        }
                        // Precompute the subdivided 90° spine baseline in reverse order so the
                        // outer/inner arc stays razor-smooth with zero per-frame trig ops.
                        const rawBaseOffset = cwWaveCanvas.inverted
                            ? (-cavaWrap.maxBarHeight * 0.5)
                            : (cavaWrap.maxBarHeight * 0.5)
                        const maxInward = Math.max(1.5, root.safeRadius - 0.75)
                        const baseOffset = rawBaseOffset > maxInward ? maxInward : rawBaseOffset
                        const baseSteps = Math.max(count, 48)
                        let bx = cwWaveCanvas._baseX
                        let by = cwWaveCanvas._baseY
                        if (!bx || bx.length !== baseSteps) {
                            bx = new Float32Array(baseSteps)
                            by = new Float32Array(baseSteps)
                            cwWaveCanvas._baseX = bx
                            cwWaveCanvas._baseY = by
                        }
                        for (let i = 0; i < baseSteps; ++i) {
                            const revIdx = baseSteps - 1 - i
                            const t = baseSteps > 1 ? (revIdx / (baseSteps - 1)) : 0.5
                            const pt = root.pointAt(t)
                            bx[i] = pt.x + pt.nx * baseOffset
                            by[i] = pt.y + pt.ny * baseOffset
                        }
                        cwWaveCanvas._baseSteps = baseSteps
                        cwWaveCanvas._geomDirty = false
                    }

                    function _resolveBrush(ctx): var {
                        if (!cwWaveCanvas._brushDirty && cwWaveCanvas._cachedBrush !== null)
                            return cwWaveCanvas._cachedBrush
                        const pal = cwWaveCanvas.colors
                        let brush
                        if (!pal || pal.length === 0) {
                            brush = String(Qt.color(Appearance.colors.colPrimary))
                        } else if (pal.length === 1) {
                            brush = String(Qt.color(pal[0]))
                        } else {
                            const p0 = root.pointAt(0)
                            const p1 = root.pointAt(1)
                            let grad = null
                            if (cwWaveCanvas.stereo) {
                                // Tips (p0, p1) project to chord midpoint M; apex projects to cornerPoint.
                                const mx = (p0.x + p1.x) * 0.5
                                const my = (p0.y + p1.y) * 0.5
                                const apex = root.cornerPoint
                                if (Math.hypot(apex.x - mx, apex.y - my) >= 1)
                                    grad = ctx.createLinearGradient(mx, my, apex.x, apex.y)
                            } else {
                                if (Math.hypot(p1.x - p0.x, p1.y - p0.y) >= 1)
                                    grad = ctx.createLinearGradient(p0.x, p0.y, p1.x, p1.y)
                            }
                            if (grad === null) {
                                brush = String(Qt.color(pal[0]))
                            } else {
                                const last = pal.length - 1
                                for (let i = 0; i <= last; ++i)
                                    grad.addColorStop(last > 0 ? (i / last) : 0, String(Qt.color(pal[i])))
                                brush = grad
                            }
                        }
                        cwWaveCanvas._cachedBrush = brush
                        cwWaveCanvas._brushDirty = false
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
                        const count = Math.max(1, cavaWrap.effectiveBarCount)
                        cwWaveCanvas._ensureStaticGeometry(count)
                        const arr = cwWaveCanvas.samples ?? []
                        const arrLen = arr.length
                        const ribbon = cwWaveCanvas.isRibbon
                        const inverted = cwWaveCanvas.inverted
                        const halfH = Math.max(2, cavaWrap.maxBarHeight * 0.5 - cavaWrap.lineStroke * 0.45)
                        const fullH = halfH * 2
                        const maxInward = Math.max(1.5, root.safeRadius - 0.75)

                        let ux = cwWaveCanvas._upperX
                        let uy = cwWaveCanvas._upperY
                        if (!ux || ux.length !== count) {
                            ux = new Float32Array(count)
                            uy = new Float32Array(count)
                            cwWaveCanvas._upperX = ux
                            cwWaveCanvas._upperY = uy
                        }
                        let lx = cwWaveCanvas._lowerX
                        let ly = cwWaveCanvas._lowerY
                        if (ribbon && (!lx || lx.length !== count)) {
                            lx = new Float32Array(count)
                            ly = new Float32Array(count)
                            cwWaveCanvas._lowerX = lx
                            cwWaveCanvas._lowerY = ly
                        }

                        const sx = cwWaveCanvas._spineX
                        const sy = cwWaveCanvas._spineY
                        const snx = cwWaveCanvas._spineNX
                        const sny = cwWaveCanvas._spineNY

                        for (let i = 0; i < count; ++i) {
                            const lvl = (i < arrLen) ? Math.max(0, Math.min(1, Number(arr[i]) || 0)) : 0
                            const px = sx[i]
                            const py = sy[i]
                            const nx = snx[i]
                            const ny = sny[i]
                            let upperOff
                            if (ribbon) {
                                upperOff = -Math.max(1, lvl * halfH)
                            } else if (inverted) {
                                upperOff = -halfH + lvl * fullH
                            } else {
                                upperOff = halfH - lvl * fullH
                            }
                            if (upperOff > maxInward)
                                upperOff = maxInward
                            ux[i] = px + nx * upperOff
                            uy[i] = py + ny * upperOff
                            if (ribbon) {
                                let lowerOff = Math.max(1, lvl * halfH)
                                if (lowerOff > maxInward)
                                    lowerOff = maxInward
                                const revIdx = count - 1 - i
                                lx[revIdx] = px + nx * lowerOff
                                ly[revIdx] = py + ny * lowerOff
                            }
                        }

                        const brush = cwWaveCanvas._resolveBrush(ctx)
                        ctx.lineJoin = "round"
                        ctx.lineCap = "round"

                        // Unified filled polygon (zero seams, zero wedge gaps)
                        if (count >= 2) {
                            ctx.beginPath()
                            cwWaveCanvas._traceSmoothCoords(ctx, ux, uy, count, true)
                            if (ribbon) {
                                cwWaveCanvas._traceSmoothCoords(ctx, lx, ly, count, false)
                            } else {
                                cwWaveCanvas._traceSmoothCoords(ctx, cwWaveCanvas._baseX, cwWaveCanvas._baseY, cwWaveCanvas._baseSteps, false)
                            }
                            ctx.closePath()
                            ctx.globalAlpha = cwWaveCanvas.renderOpacity * cwWaveCanvas.waveFillAlpha
                            ctx.fillStyle = brush
                            ctx.fill()
                        }

                        // Continuous smooth upper crest stroke
                        ctx.beginPath()
                        cwWaveCanvas._traceSmoothCoords(ctx, ux, uy, count, true)
                        ctx.globalAlpha = cwWaveCanvas.renderOpacity
                        ctx.strokeStyle = brush
                        ctx.lineWidth = cwWaveCanvas.strokeWidth
                        ctx.stroke()

                        // Continuous smooth lower crest stroke for ribbon/mirror mode
                        if (ribbon) {
                            ctx.beginPath()
                            cwWaveCanvas._traceSmoothCoords(ctx, lx, ly, count, true)
                            ctx.globalAlpha = cwWaveCanvas.renderOpacity * 0.92
                            ctx.strokeStyle = brush
                            ctx.lineWidth = cwWaveCanvas.strokeWidth
                            ctx.stroke()
                        }
                    }
                }
            }

            // 5. Dots (floating radial orbs curving around the 90° corner)
            Repeater {
                model: cavaWrap.effectiveVisualStyle === "dots" ? cavaWrap.effectiveBarCount : 0
                delegate: Item {
                    id: cwDotNode
                    objectName: "cornerWrapCavaDot"
                    required property int index
                    readonly property real lvl: (index < cavaWrap.targetNormalized.length) ? cavaWrap.targetNormalized[index] : 0
                    readonly property real dotSz: Math.max(3, Math.min(6, cavaWrap.barWidth + 1.4))
                    readonly property var pTop: cavaWrap.curvePointForSample(index, lvl, cavaWrap.mirrorBars ? -1 : 0)
                    readonly property var pBot: cavaWrap.mirrorBars ? cavaWrap.curvePointForSample(index, lvl, 1) : pTop
                    readonly property color dotColor: cavaWrap.barColorForIndex(index, cavaWrap.effectiveBarCount)

                    Rectangle {
                        x: cwDotNode.pTop.x - cwDotNode.dotSz * 0.5
                        y: cwDotNode.pTop.y - cwDotNode.dotSz * 0.5
                        width: cwDotNode.dotSz
                        height: cwDotNode.dotSz
                        radius: width * 0.5
                        color: cwDotNode.dotColor
                        opacity: cavaWrap.activeOpacity
                    }

                    Rectangle {
                        visible: cavaWrap.mirrorBars
                        x: cwDotNode.pBot.x - cwDotNode.dotSz * 0.5
                        y: cwDotNode.pBot.y - cwDotNode.dotSz * 0.5
                        width: cwDotNode.dotSz
                        height: cwDotNode.dotSz
                        radius: width * 0.5
                        color: cwDotNode.dotColor
                        opacity: cavaWrap.activeOpacity * 0.88
                    }
                }
            }
        }
    }

    // ─── Workspaces: Clickable workspace indicators curving around the corner ───
    Component {
        id: workspacesComp
        Item {
            id: wsWrap
            objectName: "cornerWrapWorkspacesRoot"
            anchors.fill: parent
            readonly property real naturalCornerSpan: Math.max(48, wsWrap.workspaceList.length * 20 + 16)
            readonly property bool pacmanMode: ((root.moduleSettings?.style === "pacman" || root.moduleSettings?.style === "default")
                ? root.moduleSettings.style
                : (Config.options?.bar?.workspaces?.style ?? "default")) === "pacman"
            readonly property bool columnMode: CompositorService.isNiri
                && ((root.moduleSettings?.scrollBehavior === "column" || root.moduleSettings?.scrollBehavior === "workspace")
                    ? root.moduleSettings.scrollBehavior
                    : (Config.options?.bar?.workspaces?.scrollBehavior ?? "workspace")) === "column"
            readonly property bool animationActive: wsWrap.visible
                && (root.QsWindow.window?.visible ?? root.Window.window?.visible ?? true)
                && Appearance.animationsEnabled
                && !GameMode.active
                && !Appearance.lowPowerMode
            property int idleTimeoutSeconds: 12
            property bool idleStateOverride: false
            property int idleScheduleOverrideMs: 0
            property bool _fallbackIdle: false
            property bool _burstActive: true
            property int _hoverCount: 0
            property string effectMode: "idle" // "idle" | "chase" | "flee"
            property int effectGhostSlot: -1
            property string _lastEffectKind: ""
            property real _chaseProgress: 0
            property real _ghostPhase: 0
            property real pacMouthAngle: 26
            readonly property bool fastMotion: wsWrap.effectMode !== "idle" || wsWrap._pacTransitActive
            readonly property bool motionActive: wsWrap.pacmanMode && wsWrap.animationActive
                && (wsWrap._burstActive || wsWrap.fastMotion || wsWrap._hoverCount > 0)
            readonly property bool _waylandIdleSupported: Quickshell.env("QT_QPA_PLATFORM") !== "offscreen"
                && String(Quickshell.env("WAYLAND_DISPLAY") ?? "").length > 0
            readonly property bool _waylandIdleMonitorLive: Boolean(cwIdleMonitorLoader.item && cwIdleMonitorLoader.item.enabled)
            readonly property bool isMachineIdle: wsWrap.idleStateOverride
                || (wsWrap._waylandIdleMonitorLive ? Boolean(cwIdleMonitorLoader.item.isIdle) : wsWrap._fallbackIdle)

            readonly property color activeColor: {
                const autoColor = Config.options?.bar?.workspaces?.automaticIndicatorColor ?? true
                const custom = String(Config.options?.bar?.workspaces?.indicatorColor ?? "")
                if (!autoColor && custom.length > 0) {
                    const parsed = Qt.color(custom)
                    if (parsed.valid) return parsed
                }
                return Appearance.colors.colPrimary
            }
            readonly property color inactiveReadable: ColorUtils.ensureReadable(
                Appearance.colors.colOnLayer1Inactive,
                Appearance.colors.colLayer1Base,
                4.5
            )
            readonly property var rawWorkspaceList: {
                if (CompositorService.isNiri) {
                    const perMon = Config.options?.bar?.workspaces?.perMonitor ?? true
                    const all = NiriService.allWorkspaces ?? []
                    const list = (perMon && root.outputName.length > 0)
                        ? all.filter(w => w.output === root.outputName)
                        : (NiriService.currentOutputWorkspaces ?? all)
                    return list.slice(0, 10)
                }
                const count = Math.max(1, Math.min(10, Number(Config.options?.bar?.workspaces?.shown ?? 5)))
                const focusedId = CompositorService.isHyprland ? Number(Hyprland.focusedWorkspace?.id ?? 1) : 1
                const out = []
                for (let i = 1; i <= count; ++i)
                    out.push({ id: i, idx: i, is_active: i === focusedId })
                return out
            }
            readonly property var currentColumnWindows: {
                if (!wsWrap.columnMode)
                    return []
                const activeWs = wsWrap.rawWorkspaceList.find(w => Boolean(w?.is_focused))
                    ?? wsWrap.rawWorkspaceList.find(w => Boolean(w?.is_active))
                if (!activeWs)
                    return []
                return (NiriService.windows ?? []).filter(w => w.workspace_id === activeWs.id).slice(0, 10)
            }
            property int _lastFocusedColumnIndex: 0
            readonly property int _rawFocusedColumnIndex: wsWrap.columnMode
                ? wsWrap.currentColumnWindows.findIndex(w => Boolean(w?.is_focused))
                : -1
            on_RawFocusedColumnIndexChanged: {
                if (wsWrap._rawFocusedColumnIndex >= 0)
                    wsWrap._lastFocusedColumnIndex = wsWrap._rawFocusedColumnIndex
            }
            onCurrentColumnWindowsChanged: {
                if (wsWrap._rawFocusedColumnIndex >= 0)
                    wsWrap._lastFocusedColumnIndex = wsWrap._rawFocusedColumnIndex
                else if (wsWrap._lastFocusedColumnIndex >= wsWrap.currentColumnWindows.length)
                    wsWrap._lastFocusedColumnIndex = Math.max(0, wsWrap.currentColumnWindows.length - 1)
            }
            readonly property var workspaceList: {
                if (wsWrap.columnMode) {
                    const wins = wsWrap.currentColumnWindows
                    if (wins.length === 0)
                        return [{ id: -1, idx: 1, is_active: true, _isColumn: true, _emptyColumn: true }]
                    const activeIdx = wsWrap._rawFocusedColumnIndex >= 0
                        ? wsWrap._rawFocusedColumnIndex
                        : Math.max(0, Math.min(wins.length - 1, wsWrap._lastFocusedColumnIndex))
                    return wins.map((w, idx) => ({
                        id: w.id,
                        idx: idx + 1,
                        is_active: idx === activeIdx,
                        is_focused: Boolean(w.is_focused),
                        _isColumn: true,
                        _emptyColumn: false
                    }))
                }
                return wsWrap.rawWorkspaceList
            }
            readonly property var occupiedIds: {
                const map = ({})
                if (!wsWrap.pacmanMode)
                    return map
                if (wsWrap.columnMode) {
                    const wins = wsWrap.currentColumnWindows
                    for (let i = 0; i < wins.length; ++i) {
                        if (wins[i]?.id !== undefined && wins[i]?.id !== null)
                            map[String(wins[i].id)] = true
                    }
                    return map
                }
                if (CompositorService.isNiri) {
                    const wins = NiriService.windows ?? []
                    for (let i = 0; i < wins.length; ++i) {
                        const wsId = wins[i]?.workspace_id
                        if (wsId !== undefined && wsId !== null)
                            map[String(wsId)] = true
                    }
                    return map
                }
                const hList = Hyprland.workspaces?.values ?? []
                for (let i = 0; i < hList.length; ++i) {
                    const ws = hList[i]
                    if (ws && ws.id !== undefined && (ws.toplevels?.values?.length ?? 1) > 0)
                        map[String(ws.id)] = true
                }
                return map
            }
            readonly property int activeIndex: {
                for (let i = 0; i < wsWrap.workspaceList.length; ++i) {
                    const w = wsWrap.workspaceList[i]
                    if (Boolean(w?.is_active || w?.is_focused))
                        return i
                }
                return 0
            }
            readonly property bool hasOccupiedSubSlots: {
                const list = wsWrap.workspaceList
                for (let i = 0; i < list.length; ++i) {
                    if (i === wsWrap.activeIndex)
                        continue
                    const item = list[i]
                    if (!item?._emptyColumn && Boolean(wsWrap.occupiedIds[String(item?.id)]))
                        return true
                }
                return false
            }
            property int _prevActiveIndex: -1
            property int travelDir: 1
            property int _transitId: 0
            property int _transitFromIdx: -1
            property int _transitToIdx: -1
            property bool _transitDestWasGhost: false
            property bool _transitDestWasPellet: false
            property bool _pacTransitActive: false
            property bool _cwTransitPelletHold: false
            property real _pacTransitFromT: 0.5
            property real _pacTransitToT: 0.5
            property real _pacTransitT: 0.5
            property int _resetEatSeq: 0
            property real _pacGulpScale: 1.0
            property int _eatenGhostCount: 0
            property int _eatenPelletCount: 0
            function _syncBurstTimer(): void {
                if (wsWrap.pacmanMode && wsWrap.animationActive && wsWrap._burstActive
                        && !wsWrap.fastMotion && wsWrap._hoverCount === 0) {
                    if (!cwBurstSettleTimer.running)
                        cwBurstSettleTimer.restart()
                } else {
                    cwBurstSettleTimer.stop()
                }
            }
            function _syncFallbackIdleTimer(): void {
                const shouldRun = wsWrap.pacmanMode && wsWrap.animationActive
                    && !wsWrap._waylandIdleMonitorLive && !wsWrap.idleStateOverride
                    && !wsWrap._fallbackIdle && wsWrap._hoverCount === 0
                if (shouldRun) {
                    if (!cwFallbackIdleTimer.running)
                        cwFallbackIdleTimer.restart()
                } else {
                    cwFallbackIdleTimer.stop()
                }
            }
            function _syncIdleScheduleTimer(initialBurst: bool, forceRestart: bool): void {
                const shouldRun = wsWrap.pacmanMode && wsWrap.animationActive
                    && wsWrap.hasOccupiedSubSlots && wsWrap.isMachineIdle
                    && wsWrap.effectMode === "idle"
                if (!shouldRun) {
                    cwIdleScheduleTimer.stop()
                    return
                }
                if (forceRestart || !cwIdleScheduleTimer.running) {
                    cwIdleScheduleTimer.interval = wsWrap.idleScheduleOverrideMs > 0
                        ? wsWrap.idleScheduleOverrideMs
                        : (initialBurst
                            ? (2200 + Math.floor(Math.random() * 2000))
                            : (11000 + Math.floor(Math.random() * 9000)))
                    cwIdleScheduleTimer.restart()
                }
            }
            function _triggerBurst(): void {
                wsWrap._burstActive = true
                if (wsWrap.pacmanMode && wsWrap.animationActive && !wsWrap.fastMotion && wsWrap._hoverCount === 0)
                    cwBurstSettleTimer.restart()
                else
                    cwBurstSettleTimer.stop()
            }
            function _noteActivity(): void {
                wsWrap._fallbackIdle = false
                cwFallbackIdleTimer.stop()
                wsWrap._syncFallbackIdleTimer()
            }
            function _nearestGhostIndex(): int {
                const list = wsWrap.workspaceList
                let best = -1
                let bestDist = 999999
                for (let i = 0; i < list.length; ++i) {
                    if (i === wsWrap.activeIndex)
                        continue
                    const item = list[i]
                    if (item?._emptyColumn || !Boolean(wsWrap.occupiedIds[String(item?.id)]))
                        continue
                    const d = Math.abs(i - wsWrap.activeIndex)
                    if (d < bestDist) {
                        bestDist = d
                        best = i
                    }
                }
                return best
            }
            function _pickEffectGhostIndex(preferredDir: int): int {
                const list = wsWrap.workspaceList
                let leftIdx = -1
                let leftDist = 999999
                let rightIdx = -1
                let rightDist = 999999
                for (let i = 0; i < list.length; ++i) {
                    if (i === wsWrap.activeIndex)
                        continue
                    const item = list[i]
                    if (item?._emptyColumn || !Boolean(wsWrap.occupiedIds[String(item?.id)]))
                        continue
                    const d = Math.abs(i - wsWrap.activeIndex)
                    if (i < wsWrap.activeIndex && d < leftDist) {
                        leftDist = d
                        leftIdx = i
                    } else if (i > wsWrap.activeIndex && d < rightDist) {
                        rightDist = d
                        rightIdx = i
                    }
                }
                if (leftIdx >= 0 && rightIdx >= 0) {
                    if (preferredDir < 0) return leftIdx
                    if (preferredDir > 0) return rightIdx
                    return Math.random() < 0.5 ? leftIdx : rightIdx
                }
                return leftIdx >= 0 ? leftIdx : rightIdx
            }
            function isCounterChaseGhost(slotIdx: int): bool {
                if (!wsWrap.pacmanMode || wsWrap.effectMode !== "chase" || wsWrap.effectGhostSlot < 0)
                    return false
                if (slotIdx === wsWrap.activeIndex)
                    return false
                return (slotIdx - wsWrap.activeIndex) * wsWrap._chaseDir < 0
            }
            function _counterGhostLap(): real {
                return wsWrap._seg(wsWrap._chaseProgress, 0.00, 0.78)
            }
            function triggerMicroEffect(kind: string): bool {
                return wsWrap.triggerMicroEffectInDir(kind, 0)
            }
            function triggerMicroEffectInDir(kind: string, preferredDir: int): bool {
                if (!wsWrap.pacmanMode || !wsWrap.animationActive || !wsWrap.hasOccupiedSubSlots)
                    return false
                if (kind !== "chase" && kind !== "flee")
                    return false
                const target = wsWrap._pickEffectGhostIndex(preferredDir)
                if (target < 0)
                    return false
                cwChaseAnim.stop()
                cwPacTransitAnim.stop()
                cwPelletRespawnTimer.stop()
                wsWrap._pacTransitActive = false
                wsWrap._cwTransitPelletHold = false
                wsWrap._resetEatSeq += 1
                wsWrap._chaseProgress = 0
                wsWrap.effectGhostSlot = target
                wsWrap._lastEffectKind = kind
                wsWrap.effectMode = kind
                cwChaseAnim.restart()
                return true
            }
            function cancelMicroEffect(): void {
                cwChaseAnim.stop()
                cwPacTransitAnim.stop()
                cwPelletRespawnTimer.stop()
                cwPacGulpAnim.stop()
                wsWrap._pacTransitActive = false
                wsWrap._cwTransitPelletHold = false
                wsWrap._transitFromIdx = -1
                wsWrap._transitToIdx = -1
                wsWrap._transitDestWasGhost = false
                wsWrap._transitDestWasPellet = false
                wsWrap._chaseProgress = 0
                wsWrap._pacGulpScale = 1.0
                wsWrap.effectMode = "idle"
                wsWrap.effectGhostSlot = -1
                wsWrap._resetEatSeq += 1
                wsWrap._noteActivity()
            }
            readonly property int powerPelletIndex: {
                if (!wsWrap.pacmanMode || wsWrap.effectMode !== "chase")
                    return -1
                const list = wsWrap.workspaceList
                const dir = wsWrap._chaseDir
                let best = -1
                let bestDist = 999999
                let bestAhead = false
                for (let i = 0; i < list.length; ++i) {
                    if (i === wsWrap.activeIndex)
                        continue
                    const item = list[i]
                    const occ = !item?._emptyColumn && Boolean(wsWrap.occupiedIds[String(item?.id)])
                    if (occ)
                        continue
                    const d = Math.abs(i - wsWrap.activeIndex)
                    const ahead = (i - wsWrap.activeIndex) * dir > 0
                    if (d < bestDist || (d === bestDist && ahead && !bestAhead)) {
                        bestDist = d
                        best = i
                        bestAhead = ahead
                    }
                }
                return best
            }
            readonly property int _towardGhost: wsWrap.effectGhostSlot > wsWrap.activeIndex ? 1 : -1
            readonly property int _chaseDir: wsWrap.effectMode === "flee" ? -wsWrap._towardGhost : wsWrap._towardGhost
            readonly property real _padT: Math.min(0.22, (16 * root.contentScale) / Math.max(40, root.totalPathLength))
            readonly property real _trackSpanT: 1.0 + 2.0 * wsWrap._padT
            function _wrapTrackT(rawT: real): real {
                const span = Math.max(1.0, wsWrap._trackSpanT)
                const offset = rawT + wsWrap._padT
                return (((offset % span) + span) % span) - wsWrap._padT
            }
            function _smooth(u: real): real {
                const t = Math.max(0, Math.min(1, u))
                return t * t * (3 - 2 * t)
            }
            function _seg(p: real, a: real, b: real): real {
                if (b <= a)
                    return p >= b ? 1 : 0
                return wsWrap._smooth((p - a) / (b - a))
            }
            function _minCyclicActorGapT(slotIdx: int): real {
                const count = Math.max(1, wsWrap.workspaceList.length)
                const span = Math.max(1.0, wsWrap._trackSpanT)
                const pacHomeT = (wsWrap.activeIndex + 0.5) / count
                const list = wsWrap.workspaceList
                let minGap = span
                for (let i = 0; i < list.length; ++i) {
                    if (i === wsWrap.activeIndex)
                        continue
                    const item = list[i]
                    const occ = !item?._emptyColumn && Boolean(wsWrap.occupiedIds[String(item?.id)])
                    if (!occ && i !== wsWrap.effectGhostSlot && i !== slotIdx)
                        continue
                    const gHomeT = (i + 0.5) / count
                    const fwd = (((gHomeT - pacHomeT) % span) + span) % span
                    const back = span - fwd
                    const gap = Math.min(fwd, back)
                    if (gap < minGap)
                        minGap = gap
                }
                return minGap
            }
            function _pacChaseLap(): real {
                const p = wsWrap._chaseProgress
                if (wsWrap.effectMode === "chase")
                    return wsWrap._seg(p, 0.04, 0.90)
                if (wsWrap.effectMode === "flee")
                    return wsWrap._seg(p, 0.06, 0.92)
                return 0
            }
            function _ghostChaseLap(slotIdx: int): real {
                const p = wsWrap._chaseProgress
                const pacLap = wsWrap._pacChaseLap()
                if (wsWrap.effectMode !== "flee" && wsWrap.effectMode !== "chase")
                    return 0
                const span = Math.max(1.0, wsWrap._trackSpanT)
                const minGapT = wsWrap._minCyclicActorGapT(slotIdx)
                const pacSizePx = Math.max(10, Math.round(13 * root.contentScale / 2) * 2)
                const ghostMaxPx = Math.max(9, Math.round(12 * root.contentScale))
                const minSepT = (pacSizePx * 0.5 + ghostMaxPx * 0.5 + 1) / Math.max(1, root.totalPathLength)
                const maxDeltaT = Math.max(0, Math.min(minGapT * 0.34, minGapT - minSepT))
                const maxDeltaFrac = maxDeltaT / span
                if (wsWrap.effectMode === "flee") {
                    const leadScale = Math.min(1.0, maxDeltaFrac / 0.105)
                    const ghostEarly = wsWrap._seg(p, 0.00, 0.86)
                    return pacLap + leadScale * (ghostEarly - pacLap)
                }
                const closeScale = Math.min(1.0, maxDeltaFrac / 0.09)
                const ghostBase = wsWrap._seg(p, 0.08, 0.96)
                return pacLap - closeScale * Math.max(0.0, pacLap - ghostBase)
            }
            function _edgeOpacity(t: real): real {
                if (t >= 0 && t <= 1)
                    return 1.0
                const pad = Math.max(0.001, wsWrap._padT)
                if (t < 0)
                    return wsWrap._smooth(1.0 + t / pad)
                return wsWrap._smooth(1.0 - (t - 1.0) / pad)
            }
            function effectiveTForSlot(slotIdx: int, isActive: bool, isGhost: bool, baseT: real): real {
                if (!wsWrap.pacmanMode)
                    return baseT
                if (wsWrap.effectMode === "idle" || wsWrap.effectGhostSlot < 0)
                    return (isActive && wsWrap._pacTransitActive) ? wsWrap._pacTransitT : baseT
                const count = Math.max(1, wsWrap.workspaceList.length)
                if (count < 2)
                    return baseT
                if (isActive) {
                    const homeT = (wsWrap.activeIndex + 0.5) / count
                    return wsWrap._wrapTrackT(homeT + wsWrap._chaseDir * wsWrap._pacChaseLap() * wsWrap._trackSpanT)
                }
                if (isGhost) {
                    const homeT = (slotIdx + 0.5) / count
                    if (wsWrap.isCounterChaseGhost(slotIdx))
                        return wsWrap._wrapTrackT(homeT - wsWrap._chaseDir * wsWrap._counterGhostLap() * wsWrap._trackSpanT)
                    return wsWrap._wrapTrackT(homeT + wsWrap._chaseDir * wsWrap._ghostChaseLap(slotIdx) * wsWrap._trackSpanT)
                }
                return baseT
            }
            function tunnelOpacityForSlot(slotIdx: int, isActive: bool, isGhost: bool): real {
                if (!wsWrap.pacmanMode || wsWrap.effectMode === "idle" || wsWrap.effectGhostSlot < 0)
                    return 1.0
                const count = Math.max(1, wsWrap.workspaceList.length)
                if (count < 2)
                    return 1.0
                const baseT = (slotIdx + 0.5) / count
                return wsWrap._edgeOpacity(wsWrap.effectiveTForSlot(slotIdx, isActive, isGhost, baseT))
            }
            readonly property real activeEffectiveT: {
                const count = Math.max(1, wsWrap.workspaceList.length)
                const baseT = count > 1 ? (wsWrap.activeIndex + 0.5) / count : 0.5
                return wsWrap.effectiveTForSlot(wsWrap.activeIndex, true, false, baseT)
            }
            readonly property int effectivePacDir: {
                if (wsWrap.effectMode === "idle" || wsWrap.effectGhostSlot < 0)
                    return wsWrap.travelDir
                return wsWrap._chaseDir
            }
            onActiveIndexChanged: {
                if (wsWrap._prevActiveIndex >= 0 && wsWrap.activeIndex !== wsWrap._prevActiveIndex) {
                    const prevIdx = wsWrap._prevActiveIndex
                    const nextIdx = wsWrap.activeIndex
                    const count = Math.max(1, wsWrap.workspaceList.length)
                    const startT = wsWrap._pacTransitActive
                        ? wsWrap._pacTransitT
                        : (count > 1 ? (prevIdx + 0.5) / count : 0.5)
                    const endT = count > 1 ? (nextIdx + 0.5) / count : 0.5
                    const nextItem = wsWrap.workspaceList[nextIdx] ?? null
                    const destOcc = Boolean(nextItem && !nextItem._emptyColumn && wsWrap.occupiedIds[String(nextItem.id)])
                    wsWrap.travelDir = nextIdx > prevIdx ? 1 : -1
                    wsWrap.cancelMicroEffect()
                    if (wsWrap.pacmanMode && wsWrap.animationActive) {
                        wsWrap._transitFromIdx = prevIdx
                        wsWrap._transitToIdx = nextIdx
                        wsWrap._transitDestWasGhost = destOcc
                        wsWrap._transitDestWasPellet = !destOcc
                        wsWrap._pacTransitFromT = startT
                        wsWrap._pacTransitToT = endT
                        wsWrap._pacTransitT = startT
                        wsWrap._pacTransitActive = true
                        wsWrap._cwTransitPelletHold = false
                        cwPelletRespawnTimer.stop()
                        wsWrap._transitId += 1
                        cwPacTransitAnim.restart()
                    }
                    wsWrap._triggerBurst()
                }
                wsWrap._prevActiveIndex = wsWrap.activeIndex
            }
            onColumnModeChanged: wsWrap.cancelMicroEffect()
            onPacmanModeChanged: {
                wsWrap.cancelMicroEffect()
                if (wsWrap.pacmanMode)
                    wsWrap._triggerBurst()
                wsWrap._syncBurstTimer()
                wsWrap._syncFallbackIdleTimer()
                wsWrap._syncIdleScheduleTimer(true, true)
            }
            onAnimationActiveChanged: {
                if (!wsWrap.animationActive)
                    wsWrap.cancelMicroEffect()
                wsWrap._syncBurstTimer()
                wsWrap._syncFallbackIdleTimer()
                wsWrap._syncIdleScheduleTimer(false, false)
            }
            onHasOccupiedSubSlotsChanged: {
                if (!wsWrap.hasOccupiedSubSlots && wsWrap.effectMode !== "idle")
                    wsWrap.cancelMicroEffect()
                wsWrap._syncIdleScheduleTimer(false, false)
            }
            onWorkspaceListChanged: {
                if (wsWrap.effectMode !== "idle") {
                    const list = wsWrap.workspaceList
                    const targetItem = (wsWrap.effectGhostSlot >= 0 && wsWrap.effectGhostSlot < list.length)
                        ? list[wsWrap.effectGhostSlot] : null
                    const targetValid = targetItem !== null
                        && wsWrap.effectGhostSlot !== wsWrap.activeIndex
                        && !targetItem._emptyColumn
                        && Boolean(wsWrap.occupiedIds[String(targetItem.id)])
                    if (!targetValid)
                        wsWrap.cancelMicroEffect()
                }
            }
            onOccupiedIdsChanged: {
                if (wsWrap.effectMode !== "idle") {
                    const list = wsWrap.workspaceList
                    const targetItem = (wsWrap.effectGhostSlot >= 0 && wsWrap.effectGhostSlot < list.length)
                        ? list[wsWrap.effectGhostSlot] : null
                    const targetValid = targetItem !== null
                        && wsWrap.effectGhostSlot !== wsWrap.activeIndex
                        && !targetItem._emptyColumn
                        && Boolean(wsWrap.occupiedIds[String(targetItem.id)])
                    if (!targetValid)
                        wsWrap.cancelMicroEffect()
                }
            }
            onFastMotionChanged: {
                wsWrap._syncBurstTimer()
                Qt.callLater(() => {
                    if (cwChompAnim.running)
                        cwChompAnim.restart()
                    if (cwGhostPhaseAnim.running)
                        cwGhostPhaseAnim.restart()
                })
            }
            on_HoverCountChanged: {
                wsWrap._syncBurstTimer()
                wsWrap._syncFallbackIdleTimer()
            }
            on_WaylandIdleMonitorLiveChanged: wsWrap._syncFallbackIdleTimer()
            onIdleStateOverrideChanged: {
                wsWrap._syncFallbackIdleTimer()
                wsWrap._syncIdleScheduleTimer(true, true)
            }
            onIdleScheduleOverrideMsChanged: {
                if (wsWrap.isMachineIdle && wsWrap.effectMode === "idle")
                    wsWrap._syncIdleScheduleTimer(true, true)
            }
            onIsMachineIdleChanged: {
                wsWrap._syncFallbackIdleTimer()
                wsWrap._syncIdleScheduleTimer(true, true)
            }
            onEffectModeChanged: {
                if (wsWrap.effectMode === "idle")
                    wsWrap._syncIdleScheduleTimer(false, true)
                else
                    cwIdleScheduleTimer.stop()
                wsWrap._syncBurstTimer()
            }
            Component.onCompleted: {
                wsWrap._prevActiveIndex = wsWrap.activeIndex
                if (wsWrap.pacmanMode)
                    wsWrap._triggerBurst()
                wsWrap._syncFallbackIdleTimer()
                wsWrap._syncIdleScheduleTimer(true, true)
            }

            Loader {
                id: cwIdleMonitorLoader
                active: wsWrap.pacmanMode && wsWrap.animationActive && wsWrap._waylandIdleSupported
                sourceComponent: Component {
                    IdleMonitor {
                        enabled: true
                        timeout: Math.max(1, wsWrap.idleTimeoutSeconds)
                        respectInhibitors: false
                    }
                }
            }

            Timer {
                id: cwFallbackIdleTimer
                interval: Math.max(1000, wsWrap.idleTimeoutSeconds * 1000)
                repeat: false
                onTriggered: wsWrap._fallbackIdle = true
            }

            Timer {
                id: cwBurstSettleTimer
                interval: 3000
                repeat: false
                onTriggered: wsWrap._burstActive = false
            }

            Timer {
                id: cwIdleScheduleTimer
                interval: 2500
                repeat: false
                onTriggered: {
                    if (!wsWrap.pacmanMode || !wsWrap.animationActive || !wsWrap.hasOccupiedSubSlots || !wsWrap.isMachineIdle)
                        return
                    const nextKind = wsWrap._lastEffectKind === "chase"
                        ? (Math.random() < 0.75 ? "flee" : "chase")
                        : (wsWrap._lastEffectKind === "flee"
                            ? (Math.random() < 0.75 ? "chase" : "flee")
                            : (Math.random() < 0.5 ? "chase" : "flee"))
                    wsWrap.triggerMicroEffect(nextKind)
                }
            }

            NumberAnimation {
                id: cwChaseAnim
                target: wsWrap
                property: "_chaseProgress"
                from: 0
                to: 1
                duration: 3400
                easing.type: Easing.Linear
                onFinished: {
                    wsWrap._chaseProgress = 0
                    wsWrap.effectMode = "idle"
                    wsWrap.effectGhostSlot = -1
                    wsWrap._resetEatSeq += 1
                }
            }

            NumberAnimation {
                id: cwPacTransitAnim
                target: wsWrap
                property: "_pacTransitT"
                from: wsWrap._pacTransitFromT
                to: wsWrap._pacTransitToT
                duration: Math.max(180, Appearance.animation.elementMoveFast.duration)
                easing.type: Easing.OutCubic
                onFinished: {
                    wsWrap._pacTransitActive = false
                    wsWrap._cwTransitPelletHold = true
                    cwPelletRespawnTimer.restart()
                }
            }

            Timer {
                id: cwPelletRespawnTimer
                interval: 220
                repeat: false
                onTriggered: wsWrap._cwTransitPelletHold = false
            }

            SequentialAnimation {
                id: cwPacGulpAnim
                NumberAnimation {
                    target: wsWrap
                    property: "_pacGulpScale"
                    from: 1.0
                    to: 1.16
                    duration: 65
                    easing.type: Easing.OutQuad
                }
                NumberAnimation {
                    target: wsWrap
                    property: "_pacGulpScale"
                    from: 1.16
                    to: 1.0
                    duration: 115
                    easing.type: Easing.OutCubic
                }
            }

            SequentialAnimation {
                id: cwChompAnim
                running: wsWrap.motionActive
                loops: Animation.Infinite
                onRunningChanged: {
                    if (!running)
                        wsWrap.pacMouthAngle = 26
                }
                NumberAnimation {
                    target: wsWrap
                    property: "pacMouthAngle"
                    from: 8
                    to: 34
                    duration: wsWrap.fastMotion ? 85 : 210
                    easing.type: Easing.InOutSine
                }
                NumberAnimation {
                    target: wsWrap
                    property: "pacMouthAngle"
                    from: 34
                    to: 8
                    duration: wsWrap.fastMotion ? 85 : 210
                    easing.type: Easing.InOutSine
                }
            }

            NumberAnimation {
                id: cwGhostPhaseAnim
                target: wsWrap
                property: "_ghostPhase"
                from: 0
                to: 1
                duration: wsWrap.fastMotion ? 280 : 620
                loops: Animation.Infinite
                running: wsWrap.motionActive && wsWrap.hasOccupiedSubSlots
                onRunningChanged: {
                    if (!running)
                        wsWrap._ghostPhase = 0
                }
            }

            function ghostColorForIndex(slotIdx: int): color {
                const idx = Math.max(0, slotIdx) % 4
                if (idx === 0) return Appearance.colors.colSecondary
                if (idx === 1) return Appearance.colors.colTertiary
                if (idx === 2) return ColorUtils.mix(Appearance.colors.colPrimary, Appearance.colors.colTertiary, 0.5)
                return ColorUtils.mix(Appearance.colors.colError, Appearance.colors.colSecondary, 0.45)
            }
            function occupiedRankForIndex(slotIdx: int): int {
                const list = wsWrap.workspaceList
                let rank = 0
                for (let i = 0; i < slotIdx && i < list.length; ++i) {
                    const item = list[i]
                    const active = Boolean(item?.is_active || item?.is_focused)
                    const occ = !item?._emptyColumn && Boolean(wsWrap.occupiedIds[String(item?.id)])
                    if (!active && occ)
                        rank++
                }
                return rank
            }

            Repeater {
                id: cwWsRepeater
                model: wsWrap.workspaceList.length
                delegate: Item {
                    id: wsNode
                    required property int index
                    readonly property var slotItem: wsWrap.workspaceList[index] ?? null
                    readonly property int count: Math.max(1, wsWrap.workspaceList.length)
                    readonly property real baseT: count > 1 ? (index + 0.5) / count : 0.5
                    readonly property bool isActive: Boolean(slotItem?.is_active || slotItem?.is_focused)
                    readonly property bool isOccupied: !slotItem?._emptyColumn && Boolean(wsWrap.occupiedIds[String(slotItem?.id)])
                    readonly property bool isGhost: !isActive && isOccupied
                    readonly property real t: wsWrap.effectiveTForSlot(index, isActive, isGhost, baseT)
                    readonly property var pt: root.pointAtExtended(t)
                    readonly property int tangentSign: (root.mirrorX !== root.mirrorY) ? 1 : -1
                    property int _cwEatenTransitId: -1
                    property int _cwEatenPelletTransitId: -1
                    property bool cwIdleChaseEaten: false
                    property real cwEatAtT: -1
                    property bool cwEatActive: false
                    property bool cwBodyEaten: false
                    property bool cwEatenDest: false
                    property real cwEatBurst: 0
                    property real cwEatEyes: 0
                    readonly property bool _cwIsCounterChase: wsNode.isGhost && wsWrap.isCounterChaseGhost(wsNode.index)
                    readonly property real _cwCounterOppLap: _cwIsCounterChase ? wsWrap._counterGhostLap() : 0
                    readonly property bool _cwCounterPacCollision: {
                        if (!wsNode._cwIsCounterChase)
                            return false
                        if (wsWrap._chaseProgress <= 0.02 || wsWrap._chaseProgress >= 0.76)
                            return false
                        const pacT = wsWrap.activeEffectiveT
                        if (pacT < -0.02 || pacT > 1.02)
                            return false
                        const span = Math.max(1.0, wsWrap._trackSpanT)
                        const rawDiff = Math.abs(pacT - wsNode.t)
                        const cycDist = Math.min(rawDiff, span - rawDiff)
                        return cycDist <= 0.48 / Math.max(2, wsNode.count)
                    }
                    readonly property bool cwInTransitPath: {
                        if (!wsWrap._pacTransitActive || wsWrap._transitFromIdx < 0 || wsWrap._transitToIdx < 0)
                            return false
                        const dir = wsWrap._transitToIdx > wsWrap._transitFromIdx ? 1 : -1
                        return dir > 0
                            ? (wsNode.index > wsWrap._transitFromIdx && wsNode.index <= wsWrap._transitToIdx)
                            : (wsNode.index < wsWrap._transitFromIdx && wsNode.index >= wsWrap._transitToIdx)
                    }
                    readonly property bool cwIsTransitGhostTarget: cwInTransitPath
                        && ((wsNode.index === wsWrap._transitToIdx) ? wsWrap._transitDestWasGhost : wsNode.isGhost)
                    readonly property bool cwIsTransitPelletTarget: cwInTransitPath
                        && (wsNode.index === wsWrap._transitToIdx) && wsWrap._transitDestWasPellet
                    readonly property bool cwWasEatenThisTransit: _cwEatenTransitId === wsWrap._transitId && wsWrap._transitId > 0
                    readonly property bool cwWasPelletEatenThisTransit: _cwEatenPelletTransitId === wsWrap._transitId && wsWrap._transitId > 0
                    readonly property bool cwIsDestPelletTransit: wsNode.index === wsWrap._transitToIdx
                        && (wsWrap._pacTransitActive || wsWrap._cwTransitPelletHold)
                        && wsWrap._transitDestWasPellet
                    readonly property bool cwIsDestWaitingPellet: wsNode.index === wsWrap._transitToIdx
                        && wsWrap._pacTransitActive
                        && wsWrap._transitDestWasPellet
                        && !wsNode.cwWasPelletEatenThisTransit
                        && wsNode._cwInPhysicalSweep
                    readonly property bool _cwTransitPelletEaten: wsWrap.effectMode === "idle"
                        && (wsWrap._pacTransitActive || wsWrap._cwTransitPelletHold)
                        && wsNode.cwWasPelletEatenThisTransit
                    readonly property bool _cwChasePelletEaten: {
                        if (!wsWrap.pacmanMode || wsWrap.effectMode === "idle"
                                || wsWrap.effectGhostSlot < 0 || wsWrap.effectGhostSlot === wsWrap.activeIndex)
                            return false
                        if (wsNode.isActive || wsNode.isOccupied)
                            return false
                        if (wsWrap._chaseProgress >= 0.93)
                            return false
                        const lap = wsWrap._pacChaseLap()
                        if (lap <= 0.0001)
                            return false
                        const count = Math.max(1, wsWrap.workspaceList.length)
                        if (count < 2)
                            return false
                        const spanT = Math.max(1.0, wsWrap._trackSpanT)
                        const homeT = (wsWrap.activeIndex + 0.5) / count
                        const dir = wsWrap._chaseDir
                        const rawDeltaT = (wsNode.baseT - homeT) * dir
                        const distAheadT = ((rawDeltaT % spanT) + spanT) % spanT
                        if (distAheadT <= 0.0001)
                            return false
                        const traveledT = lap * spanT
                        const pacSizePx = Math.max(10, Math.round(13 * root.contentScale / 2) * 2)
                        const eatMarginT = Math.min(0.22 / Math.max(2, count), (pacSizePx * 0.20) / Math.max(1, root.totalPathLength))
                        return traveledT >= distAheadT - eatMarginT
                    }
                    on_CwChasePelletEatenChanged: {
                        if (wsNode._cwChasePelletEaten) {
                            wsWrap._eatenPelletCount += 1
                            if ((wsWrap.effectMode === "chase" || wsWrap.effectMode === "flee") && wsWrap.animationActive)
                                cwPacGulpAnim.restart()
                        }
                    }
                    readonly property real _cwReachT: 0.42 / Math.max(2, wsNode.count)
                    readonly property bool _cwInPhysicalSweep: {
                        if (!wsWrap._pacTransitActive || !wsNode.cwInTransitPath)
                            return false
                        const dir = wsWrap._transitToIdx > wsWrap._transitFromIdx ? 1 : -1
                        return dir > 0
                            ? (wsWrap._pacTransitFromT <= wsNode.baseT + _cwReachT)
                            : (wsWrap._pacTransitFromT >= wsNode.baseT - _cwReachT)
                    }
                    readonly property bool cwIsTransitThreatened: wsNode.cwIsTransitGhostTarget
                        && !wsNode.cwWasEatenThisTransit
                        && !wsNode.cwEatActive
                        && wsNode._cwInPhysicalSweep
                    readonly property bool _cwPacReached: {
                        if (!wsWrap._pacTransitActive || !wsNode.cwInTransitPath || !wsNode._cwInPhysicalSweep)
                            return false
                        const dir = wsWrap._transitToIdx > wsWrap._transitFromIdx ? 1 : -1
                        return dir > 0
                            ? (wsWrap._pacTransitT >= wsNode.baseT - _cwReachT)
                            : (wsWrap._pacTransitT <= wsNode.baseT + _cwReachT)
                    }
                    function _maybeTriggerCwEat(): void {
                        if (!wsWrap.pacmanMode || !wsWrap.animationActive || !wsWrap._pacTransitActive)
                            return
                        if (!wsNode._cwPacReached)
                            return
                        if (wsNode.cwIsTransitGhostTarget && !wsNode.cwWasEatenThisTransit) {
                            wsNode._cwEatenTransitId = wsWrap._transitId
                            wsNode.cwEatenDest = (wsNode.index === wsWrap._transitToIdx)
                            wsNode.cwEatAtT = wsNode.baseT
                            wsNode.cwEatActive = true
                            wsNode.cwBodyEaten = true
                            wsNode.cwEatBurst = 0
                            wsNode.cwEatEyes = 0
                            wsWrap._eatenGhostCount += 1
                            cwPacGulpAnim.restart()
                            cwEatAnim.restart()
                        }
                        if (wsNode.cwIsTransitPelletTarget && !wsNode.cwWasPelletEatenThisTransit) {
                            wsNode._cwEatenPelletTransitId = wsWrap._transitId
                            wsWrap._eatenPelletCount += 1
                        }
                    }
                    function _triggerCwIdleChaseEat(eatT: real): void {
                        if (!wsWrap.pacmanMode || !wsWrap.animationActive || wsNode.cwIdleChaseEaten)
                            return
                        wsNode.cwIdleChaseEaten = true
                        wsNode.cwEatenDest = false
                        wsNode.cwEatAtT = Math.max(0.04, Math.min(0.96, eatT))
                        wsNode.cwEatActive = true
                        wsNode.cwBodyEaten = true
                        wsNode.cwEatBurst = 0
                        wsNode.cwEatEyes = 0
                        wsWrap._eatenGhostCount += 1
                        cwPacGulpAnim.restart()
                        cwIdleChaseEatAnim.restart()
                    }
                    function _resetCwEat(): void {
                        cwEatAnim.stop()
                        cwIdleChaseEatAnim.stop()
                        wsNode._cwEatenPelletTransitId = -1
                        wsNode.cwIdleChaseEaten = false
                        wsNode.cwEatAtT = -1
                        wsNode.cwEatActive = false
                        wsNode.cwBodyEaten = false
                        wsNode.cwEatenDest = false
                        wsNode.cwEatBurst = 0
                        wsNode.cwEatEyes = 0
                    }
                    on_CwCounterPacCollisionChanged: {
                        if (wsNode._cwCounterPacCollision && !wsNode.cwIdleChaseEaten)
                            wsNode._triggerCwIdleChaseEat((wsWrap.activeEffectiveT + wsNode.t) * 0.5)
                    }
                    readonly property bool _cwCounterRespawnReady: wsNode.cwIdleChaseEaten
                        && wsNode._cwCounterOppLap >= 0.985
                        && wsWrap._chaseProgress >= 0.93
                    on_CwCounterRespawnReadyChanged: {
                        if (wsNode._cwCounterRespawnReady && wsNode.cwBodyEaten)
                            wsNode.cwBodyEaten = false
                    }
                    on_CwPacReachedChanged: {
                        if (wsNode._cwPacReached)
                            wsNode._maybeTriggerCwEat()
                    }
                    Connections {
                        target: wsWrap
                        function on_TransitIdChanged(): void {
                            Qt.callLater(wsNode._maybeTriggerCwEat)
                        }
                        function on_ResetEatSeqChanged(): void {
                            wsNode._resetCwEat()
                        }
                        function onAnimationActiveChanged(): void {
                            if (!wsWrap.animationActive)
                                wsNode._resetCwEat()
                        }
                        function onPacmanModeChanged(): void {
                            if (!wsWrap.pacmanMode)
                                wsNode._resetCwEat()
                        }
                    }
                    SequentialAnimation {
                        id: cwIdleChaseEatAnim
                        ParallelAnimation {
                            NumberAnimation {
                                target: wsNode
                                property: "cwEatBurst"
                                from: 0
                                to: 1
                                duration: 240
                                easing.type: Easing.OutCubic
                            }
                            NumberAnimation {
                                target: wsNode
                                property: "cwEatEyes"
                                from: 0
                                to: 1
                                duration: 480
                                easing.type: Easing.InOutSine
                            }
                        }
                        onFinished: {
                            wsNode.cwEatActive = false
                            wsNode.cwEatBurst = 0
                            wsNode.cwEatEyes = 0
                        }
                    }
                    SequentialAnimation {
                        id: cwEatAnim
                        ParallelAnimation {
                            NumberAnimation {
                                target: wsNode
                                property: "cwEatBurst"
                                from: 0
                                to: 1
                                duration: 200
                                easing.type: Easing.OutCubic
                            }
                            NumberAnimation {
                                target: wsNode
                                property: "cwEatEyes"
                                from: 0
                                to: 0.5
                                duration: 200
                                easing.type: Easing.OutQuad
                            }
                        }
                        NumberAnimation {
                            target: wsNode
                            property: "cwEatEyes"
                            from: 0.5
                            to: 1.0
                            duration: 240
                            easing.type: Easing.InOutSine
                        }
                        ScriptAction { script: wsNode.cwBodyEaten = false }
                        PauseAnimation { duration: 160 }
                        onFinished: {
                            wsNode.cwEatActive = false
                            wsNode.cwEatenDest = false
                            wsNode.cwEatBurst = 0
                            wsNode.cwEatEyes = 0
                        }
                    }
                    z: isActive ? 3 : (isGhost ? 2 : 1)
                    x: pt.x - width * 0.5
                    y: pt.y - height * 0.5
                    width: isActive ? 22 * root.contentScale : 14 * root.contentScale
                    height: 14 * root.contentScale
                    rotation: pt.angle

                    Rectangle {
                        visible: !wsWrap.pacmanMode
                        anchors.centerIn: parent
                        width: wsNode.isActive ? 18 * root.contentScale : 8 * root.contentScale
                        height: 8 * root.contentScale
                        radius: height * 0.5
                        color: wsNode.isActive
                            ? wsWrap.activeColor
                            : (wsMouse.containsMouse ? Appearance.colors.colOnLayer1 : Appearance.colors.colOnLayer1Inactive)
                        Behavior on width {
                            enabled: Appearance.animationsEnabled
                            NumberAnimation { duration: 140; easing.type: Easing.OutCubic }
                        }
                    }

                    // Corner-Wrap Pacman sprite (active workspace/column, aligned tangent to pt.angle)
                    Loader {
                        anchors.centerIn: parent
                        active: wsWrap.pacmanMode && wsNode.isActive
                        visible: active
                        sourceComponent: Item {
                            id: cwPac
                            objectName: "cornerWrapPacman_" + wsNode.index
                            readonly property real pacSize: Math.max(10, Math.round(13 * root.contentScale / 2) * 2)
                            readonly property real pacHalf: pacSize * 0.5
                            readonly property real mouthAngle: wsWrap.pacMouthAngle
                            width: pacSize
                            height: pacSize
                            rotation: (wsNode.tangentSign * wsWrap.effectivePacDir) >= 0 ? 0 : 180
                            scale: wsWrap._pacGulpScale
                            opacity: wsWrap._edgeOpacity(wsNode.t)

                            Rectangle {
                                objectName: "cornerWrapPowerHalo"
                                anchors.centerIn: parent
                                visible: wsWrap.effectMode === "chase" && wsWrap.powerPelletIndex < 0
                                width: cwPac.pacSize + 4
                                height: cwPac.pacSize + 4
                                radius: width * 0.5
                                color: "transparent"
                                border.width: 1.4
                                border.color: Appearance.colors.colTertiary
                                opacity: visible ? (0.55 + 0.35 * Math.sin(wsWrap._ghostPhase * Math.PI * 2)) : 0
                                scale: visible ? (0.96 + 0.12 * Math.sin(wsWrap._ghostPhase * Math.PI * 2)) : 0.85
                            }

                            Item {
                                x: 0
                                y: 0
                                width: cwPac.pacSize
                                height: cwPac.pacHalf
                                clip: true
                                transform: Rotation {
                                    origin.x: cwPac.pacHalf
                                    origin.y: cwPac.pacHalf
                                    angle: -cwPac.mouthAngle
                                }
                                Rectangle {
                                    x: 0
                                    y: 0
                                    width: cwPac.pacSize
                                    height: cwPac.pacSize
                                    radius: cwPac.pacHalf
                                    color: wsWrap.activeColor
                                }
                            }
                            Item {
                                x: 0
                                y: cwPac.pacHalf
                                width: cwPac.pacSize
                                height: cwPac.pacHalf
                                clip: true
                                transform: Rotation {
                                    origin.x: cwPac.pacHalf
                                    origin.y: 0
                                    angle: cwPac.mouthAngle
                                }
                                Rectangle {
                                    x: 0
                                    y: -cwPac.pacHalf
                                    width: cwPac.pacSize
                                    height: cwPac.pacSize
                                    radius: cwPac.pacHalf
                                    color: wsWrap.activeColor
                                }
                            }
                        }
                    }

                    // Corner-Wrap Ghost sprite (occupied non-active workspace/column, counter-rotated upright)
                    Loader {
                        anchors.centerIn: parent
                        active: wsWrap.pacmanMode && wsNode.isGhost
                        visible: active
                        sourceComponent: Item {
                            id: cwGhost
                            objectName: "cornerWrapGhost_" + wsNode.index
                            width: Math.max(8, Math.round(11 * root.contentScale))
                            height: Math.max(9, Math.round(12 * root.contentScale))
                            rotation: -wsNode.pt.angle
                            opacity: wsWrap._edgeOpacity(wsNode.t)
                            readonly property bool isFrightened: wsWrap.effectMode === "chase"
                                || (wsNode.cwIsTransitThreatened && !wsNode.cwBodyEaten)
                            readonly property bool isWarningFlash: wsWrap.effectMode === "chase" && wsWrap._chaseProgress >= 0.78
                                && (Math.floor(wsWrap._chaseProgress * 24) % 2 === 0)
                            readonly property color bodyColor: wsWrap.ghostColorForIndex(wsWrap.occupiedRankForIndex(wsNode.index))
                            readonly property color effectiveBodyColor: isFrightened
                                ? (isWarningFlash ? Appearance.colors.colSecondaryContainer : Appearance.colors.colPrimaryContainer)
                                : bodyColor
                            readonly property color scleraColor: wsNode.cwBodyEaten
                                ? ColorUtils.ensureReadable(Appearance.colors.colOnLayer0, Appearance.colors.colLayer0Base, 4.5)
                                : ColorUtils.ensureReadable(
                                    isFrightened
                                        ? (isWarningFlash ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnPrimaryContainer)
                                        : Appearance.colors.colOnPrimary,
                                    effectiveBodyColor,
                                    4.5
                                )
                            readonly property color pupilColor: ColorUtils.contrastRatio(Appearance.colors.colLayer0Base, scleraColor) >= 3.0
                                ? Appearance.colors.colLayer0Base
                                : ColorUtils.ensureReadable(Appearance.colors.colOnLayer0, scleraColor, 4.5)
                            readonly property real _phaseRad: ((wsWrap._ghostPhase + wsNode.index * 0.29) % 1.0) * Math.PI * 2.0
                            readonly property real skirtWave: wsWrap.motionActive ? Math.sin(_phaseRad) : 0
                            readonly property real skirtWaveCos: wsWrap.motionActive ? Math.cos(_phaseRad) : 0
                            readonly property real bobY: wsWrap.motionActive ? (Math.sin(_phaseRad) * (wsWrap.fastMotion ? 1.4 : 0.9)) : 0
                            readonly property real swayDeg: wsWrap.motionActive ? (Math.cos(_phaseRad) * (wsWrap.fastMotion ? 5.0 : 2.6)) : 0
                            readonly property real eyeW: Math.max(2.6, width * 0.26)
                            readonly property real pupilSize: Math.max(1.3, eyeW * 0.46)
                            readonly property real _maxPupilShift: Math.max(0.2, (eyeW - pupilSize) * 0.42)
                            readonly property int _lookDirT: {
                                if (wsWrap.effectMode === "flee")
                                    return wsWrap._chaseDir
                                return wsWrap.activeIndex > wsNode.index ? 1 : (wsWrap.activeIndex < wsNode.index ? -1 : 0)
                            }
                            readonly property var _lookVec: {
                                if (_lookDirT === 0)
                                    return { x: 0, y: 0 }
                                const rad = wsNode.pt.angle * Math.PI / 180.0
                                const sign = wsNode.tangentSign * _lookDirT
                                return { x: Math.cos(rad) * sign, y: Math.sin(rad) * sign }
                            }
                            readonly property real pupilOffsetX: _maxPupilShift * _lookVec.x
                            readonly property real pupilOffsetY: _maxPupilShift * _lookVec.y

                            Item {
                                id: cwGhostVisual
                                x: 0
                                y: cwGhost.bobY
                                width: cwGhost.width
                                height: cwGhost.height
                                rotation: cwGhost.swayDeg

                                Shape {
                                    id: cwGhostShape
                                    anchors.fill: parent
                                    preferredRendererType: Shape.CurveRenderer
                                    opacity: wsNode.cwBodyEaten ? 0 : 1
                                    scale: wsNode.cwBodyEaten ? 0.15 : 1.0
                                    Behavior on opacity {
                                        enabled: wsWrap.animationActive
                                        NumberAnimation { duration: wsNode.cwBodyEaten ? 70 : 160; easing.type: Easing.OutCubic }
                                    }
                                    Behavior on scale {
                                        enabled: wsWrap.animationActive
                                        NumberAnimation { duration: wsNode.cwBodyEaten ? 70 : 170; easing.type: wsNode.cwBodyEaten ? Easing.InBack : Easing.OutBack }
                                    }
                                    ShapePath {
                                        strokeWidth: 0
                                        strokeColor: "transparent"
                                        fillColor: cwGhost.effectiveBodyColor
                                        PathMove { x: 0; y: cwGhostShape.height * 0.46 }
                                        PathArc {
                                            x: cwGhostShape.width
                                            y: cwGhostShape.height * 0.46
                                            radiusX: cwGhostShape.width * 0.5
                                            radiusY: cwGhostShape.height * 0.46
                                            useLargeArc: false
                                            direction: PathArc.Clockwise
                                        }
                                        PathLine {
                                            x: cwGhostShape.width
                                            y: cwGhostShape.height * (0.85 - 0.045 * cwGhost.skirtWave)
                                        }
                                        PathQuad {
                                            x: cwGhostShape.width * (2 / 3)
                                            y: cwGhostShape.height * (0.85 + 0.05 * cwGhost.skirtWave)
                                            controlX: cwGhostShape.width * (5 / 6 + 0.025 * cwGhost.skirtWaveCos)
                                            controlY: cwGhostShape.height * (1.07 + 0.08 * cwGhost.skirtWave)
                                        }
                                        PathQuad {
                                            x: cwGhostShape.width * (1 / 3)
                                            y: cwGhostShape.height * (0.85 - 0.05 * cwGhost.skirtWave)
                                            controlX: cwGhostShape.width * (0.5 - 0.025 * cwGhost.skirtWaveCos)
                                            controlY: cwGhostShape.height * (1.07 - 0.08 * cwGhost.skirtWave)
                                        }
                                        PathQuad {
                                            x: 0
                                            y: cwGhostShape.height * (0.85 + 0.045 * cwGhost.skirtWave)
                                            controlX: cwGhostShape.width * (1 / 6 + 0.025 * cwGhost.skirtWaveCos)
                                            controlY: cwGhostShape.height * (1.07 + 0.08 * cwGhost.skirtWave)
                                        }
                                        PathLine { x: 0; y: cwGhostShape.height * 0.46 }
                                    }
                                }

                                Rectangle {
                                    visible: !cwGhost.isFrightened || wsNode.cwBodyEaten
                                    x: cwGhost.width * 0.19
                                    y: cwGhost.height * 0.25
                                    width: cwGhost.eyeW
                                    height: Math.max(2.8, cwGhost.height * 0.25)
                                    radius: width * 0.5
                                    color: cwGhost.scleraColor
                                    Rectangle {
                                        width: cwGhost.pupilSize
                                        height: cwGhost.pupilSize
                                        radius: width * 0.5
                                        color: cwGhost.pupilColor
                                        x: (parent.width - width) * 0.5 + cwGhost.pupilOffsetX
                                        y: (parent.height - height) * 0.5 + cwGhost.pupilOffsetY
                                    }
                                }
                                Rectangle {
                                    visible: !cwGhost.isFrightened || wsNode.cwBodyEaten
                                    x: cwGhost.width * 0.55
                                    y: cwGhost.height * 0.25
                                    width: cwGhost.eyeW
                                    height: Math.max(2.8, cwGhost.height * 0.25)
                                    radius: width * 0.5
                                    color: cwGhost.scleraColor
                                    Rectangle {
                                        width: cwGhost.pupilSize
                                        height: cwGhost.pupilSize
                                        radius: width * 0.5
                                        color: cwGhost.pupilColor
                                        x: (parent.width - width) * 0.5 + cwGhost.pupilOffsetX
                                        y: (parent.height - height) * 0.5 + cwGhost.pupilOffsetY
                                    }
                                }
                                Rectangle {
                                    visible: cwGhost.isFrightened && !wsNode.cwBodyEaten
                                    x: cwGhost.width * 0.26
                                    y: cwGhost.height * 0.28
                                    width: Math.max(1.8, cwGhost.width * 0.16)
                                    height: width
                                    radius: width * 0.5
                                    color: cwGhost.scleraColor
                                }
                                Rectangle {
                                    visible: cwGhost.isFrightened && !wsNode.cwBodyEaten
                                    x: cwGhost.width * 0.58
                                    y: cwGhost.height * 0.28
                                    width: Math.max(1.8, cwGhost.width * 0.16)
                                    height: width
                                    radius: width * 0.5
                                    color: cwGhost.scleraColor
                                }
                                Shape {
                                    id: cwFrightenedMouth
                                    objectName: "cornerWrapGhostMouth_" + wsNode.index
                                    visible: cwGhost.isFrightened && !wsNode.cwBodyEaten
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    y: Math.round(cwGhost.height * 0.56)
                                    width: Math.max(5, Math.round(cwGhost.width * 0.66))
                                    height: Math.max(2.5, Math.round(cwGhost.height * 0.18))
                                    preferredRendererType: Shape.CurveRenderer
                                    readonly property real chatter: cwGhost.skirtWave * height * 0.16
                                    ShapePath {
                                        strokeWidth: Math.max(1.0, cwGhost.width * 0.08)
                                        strokeColor: cwGhost.scleraColor
                                        fillColor: "transparent"
                                        capStyle: ShapePath.RoundCap
                                        joinStyle: ShapePath.RoundJoin
                                        PathMove { x: 0; y: cwFrightenedMouth.height * 0.62 + cwFrightenedMouth.chatter }
                                        PathLine { x: cwFrightenedMouth.width * 0.25; y: cwFrightenedMouth.height * 0.18 - cwFrightenedMouth.chatter }
                                        PathLine { x: cwFrightenedMouth.width * 0.50; y: cwFrightenedMouth.height * 0.82 + cwFrightenedMouth.chatter }
                                        PathLine { x: cwFrightenedMouth.width * 0.75; y: cwFrightenedMouth.height * 0.18 - cwFrightenedMouth.chatter }
                                        PathLine { x: cwFrightenedMouth.width; y: cwFrightenedMouth.height * 0.62 + cwFrightenedMouth.chatter }
                                    }
                                }
                            }
                        }
                    }

                    // Corner-Wrap Pellet dot (empty non-active workspace)
                    Rectangle {
                        id: cwPelletDot
                        objectName: "cornerWrapPellet_" + wsNode.index
                        visible: wsWrap.pacmanMode && !wsNode.isActive && !wsNode.isOccupied
                        anchors.centerIn: parent
                        width: Math.max(3, Math.round(5 * root.contentScale))
                        height: width
                        radius: width * 0.5
                        readonly property bool isPowerPellet: (wsWrap.effectMode === "chase" || wsWrap.effectMode === "flee")
                            && !wsNode.isActive && !wsNode.isOccupied
                            && wsWrap._chaseProgress < 0.93
                            && !wsNode._cwChasePelletEaten
                        readonly property bool pelletEaten: wsNode._cwChasePelletEaten
                        scale: pelletEaten ? 0.0 : (isPowerPellet ? 1.55 : 1.0)
                        opacity: pelletEaten ? 0.0 : 1.0
                        color: isPowerPellet ? Appearance.colors.colTertiary : Qt.alpha(wsWrap.inactiveReadable, 0.72)

                        Behavior on scale {
                            enabled: wsWrap.animationActive
                            NumberAnimation {
                                duration: cwPelletDot.pelletEaten
                                    ? 65
                                    : (cwPelletDot.isPowerPellet ? Appearance.animation.elementMoveFast.duration : 180)
                                easing.type: cwPelletDot.pelletEaten
                                    ? Easing.InQuad
                                    : (cwPelletDot.isPowerPellet ? Easing.OutCubic : Easing.OutBack)
                            }
                        }
                        Behavior on opacity {
                            enabled: wsWrap.animationActive
                            NumberAnimation {
                                duration: cwPelletDot.pelletEaten ? 65 : 160
                                easing.type: Easing.OutCubic
                            }
                        }
                        Behavior on color {
                            enabled: wsWrap.animationActive
                            ColorAnimation {
                                duration: Appearance.animation.elementMoveFast.duration
                                easing.type: Easing.OutCubic
                            }
                        }
                    }

                    MouseArea {
                        id: wsMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.RightButton
                        cursorShape: Qt.PointingHandCursor
                        property bool _countedHover: false
                        onContainsMouseChanged: {
                            if (containsMouse && !_countedHover) {
                                _countedHover = true
                                wsWrap._hoverCount = wsWrap._hoverCount + 1
                                wsWrap._noteActivity()
                                if (wsWrap.pacmanMode)
                                    wsWrap._triggerBurst()
                            } else if (!containsMouse && _countedHover) {
                                _countedHover = false
                                wsWrap._hoverCount = Math.max(0, wsWrap._hoverCount - 1)
                            }
                        }
                        Component.onDestruction: {
                            if (_countedHover) {
                                _countedHover = false
                                wsWrap._hoverCount = Math.max(0, wsWrap._hoverCount - 1)
                            }
                        }
                        onClicked: mouse => {
                            wsWrap.cancelMicroEffect()
                            if (mouse.button === Qt.RightButton) {
                                GlobalStates.toggleOverview(root.outputName)
                                return
                            }
                            if (wsWrap.columnMode) {
                                if (!wsNode.slotItem?._emptyColumn && wsNode.slotItem?.id !== undefined)
                                    NiriService.focusWindow(wsNode.slotItem.id)
                                return
                            }
                            if (CompositorService.isNiri && wsNode.slotItem?.id !== undefined)
                                NiriService.switchToWorkspaceById(wsNode.slotItem.id)
                            else if (CompositorService.isHyprland && wsNode.slotItem?.id !== undefined)
                                Hyprland.dispatch("workspace " + wsNode.slotItem.id)
                        }
                    }
                }
            }

            // Corner-Wrap top overlay (z: 5 > wsNode z: 3) for waiting destination frightened ghost
            // + arcade chomp burst ring, radial sparkles, and retreating ghost eyes anchored at baseT.
            Repeater {
                id: cwEatOverlayRepeater
                model: wsWrap.pacmanMode ? wsWrap.workspaceList.length : 0
                delegate: Item {
                    id: cwEatFx
                    required property int index
                    objectName: "cornerWrapEatFx_" + cwEatFx.index
                    z: 5
                    readonly property int _nodeCount: cwWsRepeater.count
                    readonly property var nodeItem: (index >= 0 && index < _nodeCount) ? cwWsRepeater.itemAt(index) : null
                    readonly property int count: Math.max(1, wsWrap.workspaceList.length)
                    readonly property real baseT: count > 1 ? (index + 0.5) / count : 0.5
                    readonly property real fxT: (nodeItem && nodeItem.cwEatAtT >= 0) ? nodeItem.cwEatAtT : baseT
                    readonly property var basePt: root.pointAt(fxT)
                    readonly property real burstVal: Number(nodeItem?.cwEatBurst ?? 0)
                    readonly property real eyesVal: Number(nodeItem?.cwEatEyes ?? 0)
                    readonly property bool destWaiting: Boolean(nodeItem?.cwIsTransitThreatened) && (index === wsWrap._transitToIdx)
                    readonly property bool destPelletTransit: Boolean(nodeItem?.cwIsDestPelletTransit) && (index === wsWrap._transitToIdx)
                    readonly property bool destPelletWaiting: Boolean(nodeItem?.cwIsDestWaitingPellet) && (index === wsWrap._transitToIdx)
                    readonly property bool destPelletEaten: Boolean(nodeItem?.cwWasPelletEatenThisTransit)
                    readonly property bool fxVisible: Boolean(nodeItem?.cwEatActive)
                    width: Math.max(14, Math.round(18 * root.contentScale))
                    height: width
                    x: basePt.x - width * 0.5
                    y: basePt.y - height * 0.5
                    visible: wsWrap.pacmanMode && (fxVisible || destWaiting || destPelletWaiting || (destPelletTransit && cwDestWaitingPellet.opacity > 0.01))

                    // Stationary destination empty pellet anchored at basePt until Pacman arrives and eats it
                    Rectangle {
                        id: cwDestWaitingPellet
                        objectName: "cornerWrapDestPellet_" + cwEatFx.index
                        visible: cwEatFx.destPelletWaiting || (cwEatFx.destPelletTransit && opacity > 0.01)
                        anchors.centerIn: parent
                        width: Math.max(3, Math.round(5 * root.contentScale))
                        height: width
                        radius: width * 0.5
                        color: Qt.alpha(wsWrap.inactiveReadable, 0.72)
                        scale: cwEatFx.destPelletEaten ? 0.0 : 1.0
                        opacity: cwEatFx.destPelletEaten ? 0.0 : 1.0
                        Behavior on scale {
                            enabled: wsWrap.animationActive
                            NumberAnimation {
                                duration: 65
                                easing.type: Easing.InQuad
                            }
                        }
                        Behavior on opacity {
                            enabled: wsWrap.animationActive
                            NumberAnimation {
                                duration: 65
                                easing.type: Easing.OutCubic
                            }
                        }
                    }

                    // Frightened destination ghost waiting at basePt until Pacman reaches and eats it
                    Rectangle {
                        id: cwDestWaitingGhost
                        visible: cwEatFx.destWaiting
                        anchors.centerIn: parent
                        width: Math.max(8, Math.round(11 * root.contentScale))
                        height: Math.max(9, Math.round(12 * root.contentScale))
                        topLeftRadius: width * 0.5
                        topRightRadius: width * 0.5
                        bottomLeftRadius: 2
                        bottomRightRadius: 2
                        color: Appearance.colors.colPrimaryContainer
                        readonly property color eyeCol: ColorUtils.ensureReadable(
                            Appearance.colors.colOnPrimaryContainer,
                            Appearance.colors.colPrimaryContainer,
                            4.5
                        )
                        Rectangle {
                            x: parent.width * 0.24
                            y: parent.height * 0.28
                            width: Math.max(1.8, parent.width * 0.16)
                            height: width
                            radius: width * 0.5
                            color: cwDestWaitingGhost.eyeCol
                        }
                        Rectangle {
                            x: parent.width * 0.58
                            y: parent.height * 0.28
                            width: Math.max(1.8, parent.width * 0.16)
                            height: width
                            radius: width * 0.5
                            color: cwDestWaitingGhost.eyeCol
                        }
                    }

                    Rectangle {
                        visible: cwEatFx.fxVisible
                        anchors.centerIn: parent
                        width: cwEatFx.width * (0.38 + 0.78 * cwEatFx.burstVal)
                        height: width
                        radius: width * 0.5
                        color: "transparent"
                        border.width: Math.max(1, 1.8 * (1 - cwEatFx.burstVal))
                        border.color: Appearance.colors.colTertiary
                        opacity: cwEatFx.burstVal > 0 && cwEatFx.burstVal < 1 ? (1 - cwEatFx.burstVal) * 0.92 : 0
                    }

                    Repeater {
                        model: 4
                        delegate: Rectangle {
                            required property int index
                            visible: cwEatFx.fxVisible
                            readonly property real rad: (index * 90 + 45) * Math.PI / 180
                            readonly property real dist: cwEatFx.width * (0.14 + 0.42 * cwEatFx.burstVal)
                            width: Math.max(2, cwEatFx.width * 0.14)
                            height: width
                            radius: width * 0.5
                            x: cwEatFx.width * 0.5 + Math.cos(rad) * dist - width * 0.5
                            y: cwEatFx.height * 0.5 + Math.sin(rad) * dist - height * 0.5
                            opacity: cwEatFx.burstVal > 0 && cwEatFx.burstVal < 1 ? (1 - cwEatFx.burstVal) : 0
                            color: (index % 2 === 0) ? Appearance.colors.colTertiary : Appearance.colors.colPrimary
                        }
                    }

                    Item {
                        id: cwDestEyes
                        objectName: "cornerWrapDestEatenEyes_" + cwEatFx.index
                        visible: cwEatFx.fxVisible && Boolean(cwEatFx.nodeItem?.cwEatenDest) && Boolean(cwEatFx.nodeItem?.cwBodyEaten)
                        anchors.centerIn: parent
                        width: Math.max(8, Math.round(11 * root.contentScale))
                        height: Math.max(9, Math.round(12 * root.contentScale))
                        readonly property color scleraCol: ColorUtils.ensureReadable(Appearance.colors.colOnLayer0, Appearance.colors.colLayer0Base, 4.5)
                        readonly property color pupilCol: ColorUtils.contrastRatio(Appearance.colors.colLayer0Base, scleraCol) >= 3.0
                            ? Appearance.colors.colLayer0Base
                            : ColorUtils.ensureReadable(Appearance.colors.colOnLayer0, scleraCol, 4.5)
                        readonly property real eyeW: Math.max(2.6, width * 0.26)
                        readonly property real pupilSz: Math.max(1.3, eyeW * 0.46)
                        opacity: cwEatFx.eyesVal < 0.55 ? 1.0 : Math.max(0, 1.0 - (cwEatFx.eyesVal - 0.55) / 0.45)

                        Rectangle {
                            x: cwDestEyes.width * 0.19
                            y: cwDestEyes.height * 0.25 - cwEatFx.eyesVal * 4.5
                            width: cwDestEyes.eyeW
                            height: Math.max(2.8, cwDestEyes.height * 0.25)
                            radius: width * 0.5
                            color: cwDestEyes.scleraCol
                            Rectangle {
                                anchors.centerIn: parent
                                width: cwDestEyes.pupilSz
                                height: cwDestEyes.pupilSz
                                radius: width * 0.5
                                color: cwDestEyes.pupilCol
                            }
                        }
                        Rectangle {
                            x: cwDestEyes.width * 0.55
                            y: cwDestEyes.height * 0.25 - cwEatFx.eyesVal * 4.5
                            width: cwDestEyes.eyeW
                            height: Math.max(2.8, cwDestEyes.height * 0.25)
                            radius: width * 0.5
                            color: cwDestEyes.scleraCol
                            Rectangle {
                                anchors.centerIn: parent
                                width: cwDestEyes.pupilSz
                                height: cwDestEyes.pupilSz
                                radius: width * 0.5
                                color: cwDestEyes.pupilCol
                            }
                        }
                    }
                }
            }
        }
    }

    // ─── System Resources: Telemetry chips curved around the corner ───
    Component {
        id: resourcesComp
        MouseArea {
            id: resWrap
            anchors.fill: parent
            readonly property real naturalCornerSpan: Math.max(48, resWrap.entries.length * 32 + 12)
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            containmentMask: armContainmentMask

            property QtObject resourceMonitor: ResourceUsageMonitor {
                network: false
                histories: false
                target: resWrap
                active: !GameMode.active
            }

            readonly property bool showMemory: typeof root.moduleSettings?.showMemoryIndicator === "boolean"
                ? root.moduleSettings.showMemoryIndicator
                : (Config.options?.bar?.resources?.showMemoryIndicator ?? true)
            readonly property bool showTemp: Config.options?.bar?.resources?.showTempIndicator ?? true
            readonly property bool showCpu: typeof root.moduleSettings?.showCpuIndicator === "boolean"
                ? root.moduleSettings.showCpuIndicator
                : (Config.options?.bar?.resources?.showCpuIndicator ?? true)
            readonly property bool showGpu: typeof root.moduleSettings?.showGpuIndicator === "boolean"
                ? root.moduleSettings.showGpuIndicator
                : (Config.options?.bar?.resources?.showGpuIndicator ?? true)
            // Keep model keys static (visibility-only) so 1 Hz sensor ticks never
            // destroy and recreate Repeater delegates every second.
            readonly property var entries: {
                const list = []
                if (resWrap.showMemory)
                    list.push("memory")
                if (resWrap.showTemp)
                    list.push("temp")
                if (resWrap.showCpu)
                    list.push("cpu")
                if (resWrap.showGpu)
                    list.push("gpu")
                return list
            }
            function entryIcon(kind: string): string {
                if (kind === "memory") return "storage"
                if (kind === "temp") return "thermostat"
                if (kind === "cpu") return "memory"
                return "developer_board"
            }
            function entryPct(kind: string): int {
                const clampPct = v => Math.max(0, Math.min(100, Math.round((Number(v) || 0) * 100)))
                if (kind === "memory") return clampPct(ResourceUsage.memoryUsedPercentage)
                if (kind === "temp") return clampPct(ResourceUsage.tempPercentage)
                if (kind === "cpu") return clampPct(ResourceUsage.cpuUsage)
                return clampPct(ResourceUsage.gpuUsage)
            }

            Repeater {
                model: resWrap.entries
                delegate: Item {
                    required property string modelData
                    required property int index
                    readonly property int count: Math.max(1, resWrap.entries.length)
                    readonly property real t: count > 1 ? (index + 0.5) / count : 0.5
                    readonly property var pt: root.pointAt(t)
                    x: pt.x - width * 0.5
                    y: pt.y - height * 0.5
                    width: 28 * root.contentScale
                    height: 24 * root.contentScale

                    Column {
                        anchors.centerIn: parent
                        spacing: 0
                        MaterialSymbol {
                            anchors.horizontalCenter: parent.horizontalCenter
                            horizontalAlignment: Text.AlignHCenter
                            text: resWrap.entryIcon(modelData)
                            iconSize: 13 * Appearance.fontSizeScale * root.contentScale
                            color: Appearance.colors.colOnLayer1
                        }
                        StyledText {
                            anchors.horizontalCenter: parent.horizontalCenter
                            horizontalAlignment: Text.AlignHCenter
                            text: resWrap.entryPct(modelData) + "%"
                            font.pixelSize: 9 * Appearance.fontSizeScale * root.contentScale
                            font.features: ({ "tnum": 1 })
                            color: Appearance.colors.colSubtext
                        }
                    }
                }
            }

            Shared.ResourcesPopup {
                hoverTarget: resWrap
            }
        }
    }

    // ─── Clock: Time on horizontal arm, dot at corner bend, date on vertical arm ───
    Component {
        id: clockComp
        MouseArea {
            id: clockWrap
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            containmentMask: armContainmentMask

            // Horizontal arm: Time
            StyledText {
                x: root.hArmCenter.x - width * 0.5
                y: root.hArmCenter.y - height * 0.5
                width: Math.max(24, root.hArmCenter.span - 4)
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: DateTime.timeDisplay
                font.pixelSize: Appearance.font.pixelSize.normal * root.contentScale
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
                color: Appearance.colors.colOnLayer1
            }

            // Corner apex accent dot
            Rectangle {
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                width: 6 * root.contentScale
                height: width
                radius: width * 0.5
                color: Appearance.colors.colPrimary
            }

            // Vertical arm: Date (compact stacked lines)
            Column {
                x: root.vArmCenter.x - width * 0.5
                y: root.vArmCenter.y - height * 0.5
                spacing: 1
                Repeater {
                    model: String(DateTime.date ?? "").split(/[\s,]+/).filter(s => s.length > 0).slice(0, 3)
                    delegate: StyledText {
                        required property string modelData
                        anchors.horizontalCenter: parent.horizontalCenter
                        horizontalAlignment: Text.AlignHCenter
                        text: modelData.length > 5 ? modelData.slice(0, 5) : modelData
                        font.pixelSize: 10 * Appearance.fontSizeScale * root.contentScale
                        color: Appearance.colors.colSubtext
                    }
                }
            }

            Shared.ClockCalendarPopup {
                hoverTarget: clockWrap
            }
        }
    }

    // ─── Media: Corner play/pause badge + title on horizontal arm + prev/next on vertical arm ───
    Component {
        id: mediaComp
        MouseArea {
            id: mediaWrap
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            containmentMask: armContainmentMask
            readonly property MprisPlayer activePlayer: MprisController.activePlayer
            readonly property bool playing: activePlayer?.playbackState === MprisPlaybackState.Playing
            readonly property string trackTitle: StringUtils.cleanMusicTitle(activePlayer?.trackTitle) || Translation.tr("No media")

            // Corner apex: Play/Pause circle button
            Rectangle {
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                width: 24 * root.contentScale
                height: width
                radius: width * 0.5
                color: Qt.alpha(Appearance.colors.colPrimary, playMouse.containsMouse ? 0.30 : 0.18)

                MaterialSymbol {
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    text: mediaWrap.playing ? "pause" : "play_arrow"
                    fill: 1
                    iconSize: 15 * Appearance.fontSizeScale * root.contentScale
                    color: Appearance.colors.colPrimary
                }
                MouseArea {
                    id: playMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: MprisController.togglePlaying()
                }
            }

            // Horizontal arm: Track title
            StyledText {
                x: root.hArmCenter.x - width * 0.5
                y: root.hArmCenter.y - height * 0.5
                width: Math.max(24, root.hArmCenter.span - 6)
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: mediaWrap.trackTitle
                font.pixelSize: 11 * Appearance.fontSizeScale * root.contentScale
                color: Appearance.colors.colOnLayer1
            }

            // Vertical arm: Prev / Next transport controls
            Column {
                x: root.vArmCenter.x - width * 0.5
                y: root.vArmCenter.y - height * 0.5
                spacing: 4
                MaterialSymbol {
                    anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: "skip_previous"
                    iconSize: 15 * Appearance.fontSizeScale * root.contentScale
                    color: prevMouse.containsMouse ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                    MouseArea {
                        id: prevMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: MprisController.previous()
                    }
                }
                MaterialSymbol {
                    anchors.horizontalCenter: parent.horizontalCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: "skip_next"
                    iconSize: 15 * Appearance.fontSizeScale * root.contentScale
                    color: nextMouse.containsMouse ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
                    MouseArea {
                        id: nextMouse
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: MprisController.next()
                    }
                }
            }

            Shared.StyledPopup {
                id: cornerMediaPopup
                hoverTarget: mediaWrap
                hoverActivates: true
                popupBackgroundMargin: 0
                BarMediaPopup {
                    presentationActive: cornerMediaPopup.presentationActive
                }
            }
        }
    }

    // ─── Battery: Corner glyph + % on horizontal arm + state on vertical arm ───
    Component {
        id: batteryComp
        MouseArea {
            id: batWrap
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            containmentMask: armContainmentMask
            readonly property int pct: Math.round((Battery.percentage ?? 0) * 100)
            readonly property bool low: (Battery.percentage ?? 1) <= (Config.options?.battery?.low ?? 20) / 100
            readonly property bool acHeld: !Battery.isCharging
                && (Battery.isChargeLimited || Battery.isNotCharging || Battery.isFullyCharged || Battery.isPluggedIn)

            Shared.BatteryGlyph {
                objectName: "cornerWrapBatteryGlyph"
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                percentage: Battery.percentage
                isCharging: Battery.isCharging
                isPluggedIn: Battery.isPluggedIn
                isNotCharging: Battery.isNotCharging
                isChargeLimited: Battery.isChargeLimited
                isFullyCharged: Battery.isFullyCharged
                isLow: batWrap.low
                showStatusBadge: false
                scaleFactor: 0.9 * Appearance.fontSizeScale * root.contentScale
            }

            StyledText {
                x: root.hArmCenter.x - width * 0.5
                y: root.hArmCenter.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: batWrap.pct + "%"
                font.pixelSize: 11 * Appearance.fontSizeScale * root.contentScale
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
                color: Appearance.colors.colOnLayer1
            }

            MaterialSymbol {
                objectName: "cornerWrapBatteryStateIcon"
                x: root.vArmCenter.x - width * 0.5
                y: root.vArmCenter.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: Battery.isCharging
                    ? "bolt"
                    : batWrap.acHeld
                        ? "power"
                        : PowerProfileBridge.isPowerSaver
                            ? "energy_savings_leaf"
                            : PowerProfileBridge.isPerformance
                                ? "local_fire_department"
                                : "battery_std"
                iconSize: 14 * Appearance.fontSizeScale * root.contentScale
                fill: batWrap.acHeld ? 0 : 1
                color: Battery.isCharging
                    ? Appearance.colors.colPrimary
                    : batWrap.acHeld
                        ? Appearance.colors.colOnLayer1
                        : PowerProfileBridge.isPerformance
                            ? Appearance.colors.colTertiary
                            : PowerProfileBridge.isPowerSaver
                                ? Appearance.colors.colPrimary
                                : Appearance.colors.colSubtext
            }

            Shared.BatteryPopup {
                hoverTarget: batWrap
            }
        }
    }

    // ─── Weather: Corner glyph + temp on horizontal arm + feels-like on vertical arm ───
    Component {
        id: weatherComp
        MouseArea {
            id: weatherWrap
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.RightButton
            containmentMask: armContainmentMask
            onClicked: Weather.forceRefresh()

            MaterialSymbol {
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: Icons.getWeatherIcon(Weather.data?.wCode, Weather.isNightNow()) ?? "cloud"
                iconSize: 17 * Appearance.fontSizeScale * root.contentScale
                color: Appearance.colors.colPrimary
            }

            StyledText {
                x: root.hArmCenter.x - width * 0.5
                y: root.hArmCenter.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: Weather.data?.temp ?? "--°"
                font.pixelSize: 11 * Appearance.fontSizeScale * root.contentScale
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnLayer1
            }

            StyledText {
                x: root.vArmCenter.x - width * 0.5
                y: root.vArmCenter.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: Weather.data?.tempFeelsLike ?? ""
                font.pixelSize: 9 * Appearance.fontSizeScale * root.contentScale
                color: Appearance.colors.colSubtext
            }

            WeatherPopup {
                hoverTarget: weatherWrap
            }
        }
    }

    // ─── Active Window: Icon at corner + title along horizontal arm + rotated app name on vertical arm ───
    Component {
        id: activeWindowComp
        Item {
            id: activeWinWrap
            anchors.fill: parent
            readonly property string appName: CompositorService.isNiri
                ? String(NiriService.activeWindow?.app_id ?? "")
                : String(ToplevelManager.activeToplevel?.appId ?? "")
            readonly property string winTitle: CompositorService.isNiri
                ? String(NiriService.activeWindow?.title ?? Translation.tr("Desktop"))
                : String(ToplevelManager.activeToplevel?.title ?? Translation.tr("Desktop"))
            readonly property bool hasActiveApp: activeWinWrap.appName.trim().length > 0
            readonly property int cornerIconSize: Math.max(12, Math.round(16 * Appearance.fontSizeScale * root.contentScale))

            SmartAppIcon {
                objectName: "cornerWrapActiveWindowAppIcon"
                visible: activeWinWrap.hasActiveApp
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                icon: activeWinWrap.appName
                fallback: "application-x-executable"
                iconSize: activeWinWrap.cornerIconSize
            }

            MaterialSymbol {
                objectName: "cornerWrapActiveWindowDesktopIcon"
                visible: !activeWinWrap.hasActiveApp
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: "desktop_windows"
                iconSize: activeWinWrap.cornerIconSize
                color: Appearance.colors.colPrimary
            }

            StyledText {
                x: root.hArmCenter.x - width * 0.5
                y: root.hArmCenter.y - height * 0.5
                width: Math.max(24, root.hArmCenter.span - 6)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: winTitle
                font.pixelSize: 11 * Appearance.fontSizeScale * root.contentScale
                color: Appearance.colors.colOnLayer1
            }

            StyledText {
                x: root.vArmCenter.x - width * 0.5
                y: root.vArmCenter.y - height * 0.5
                width: Math.max(24, root.vArmCenter.span - 6)
                rotation: root.mirrorX ? 90 : -90
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: appName.split(".").pop() || "Alis"
                font.pixelSize: 9 * Appearance.fontSizeScale * root.contentScale
                color: Appearance.colors.colSubtext
            }
        }
    }

    // ─── Quick Actions (UtilButtons): Configured action icons curving around the corner ───
    Component {
        id: utilButtonsComp
        Item {
            id: utilWrap
            anchors.fill: parent
            readonly property real naturalCornerSpan: Math.max(36, utilWrap.actions.length * 26 + 8)
            readonly property var defaultOrder: [
                "screenSnip", "screenRecord", "colorPicker", "keyboard",
                "keyboardLayout", "mic", "screenCast", "darkMode", "performance", "utilities"
            ]
            readonly property var actions: {
                const cfg = Object.assign({}, Config.options?.bar?.utilButtons ?? {},
                    (root.moduleSettings && typeof root.moduleSettings === "object") ? root.moduleSettings : {})
                const configured = cfg.order ?? []
                const ordered = []
                for (const id of configured) {
                    if (defaultOrder.includes(id) && !ordered.includes(id))
                        ordered.push(id)
                }
                for (const id of defaultOrder) {
                    if (!ordered.includes(id))
                        ordered.push(id)
                }
                const out = []
                for (const id of ordered) {
                    if (id === "screenSnip" && (cfg.showScreenSnip ?? true))
                        out.push({ id: id, icon: "screenshot_region", tip: Translation.tr("Take screenshot"), danger: false })
                    else if (id === "screenRecord" && (cfg.showScreenRecord ?? true))
                        out.push({ id: id, icon: "videocam", tip: RecorderStatus.isRecording ? Translation.tr("Stop screen recording") : Translation.tr("Start screen recording"), danger: RecorderStatus.isRecording })
                    else if (id === "colorPicker" && (cfg.showColorPicker ?? false))
                        out.push({ id: id, icon: "colorize", tip: Translation.tr("Pick color"), danger: false })
                    else if (id === "keyboard" && (cfg.showKeyboardToggle ?? true))
                        out.push({ id: id, icon: "keyboard", tip: Translation.tr("Toggle on-screen keyboard"), danger: false })
                    else if (id === "keyboardLayout" && (cfg.showKeyboardLayoutSwitch ?? false) && CompositorService.isNiri && NiriService.hasMultipleKeyboardLayouts)
                        out.push({ id: id, icon: "language", tip: Translation.tr("Switch keyboard layout"), danger: false })
                    else if (id === "mic" && ((cfg.showMicToggle ?? false) || Privacy.micActive || (Audio?.micBeingAccessed ?? false)))
                        out.push({ id: id, icon: Audio.micMuted ? "mic_off" : "mic", tip: Audio.micMuted ? Translation.tr("Unmute microphone") : Translation.tr("Mute microphone"), danger: !Audio.micMuted && (Privacy.micActive || (Audio?.micBeingAccessed ?? false)) })
                    else if (id === "screenCast" && (cfg.showScreenCast ?? false) && CompositorService.isNiri)
                        out.push({ id: id, icon: "cast", tip: Persistent.states.screenCast.active ? Translation.tr("Stop screen casting") : Translation.tr("Start screen casting"), danger: Boolean(Persistent.states.screenCast.active) })
                    else if (id === "darkMode" && (cfg.showDarkModeToggle ?? true))
                        out.push({ id: id, icon: Appearance.m3colors.darkmode ? "light_mode" : "dark_mode", tip: Appearance.m3colors.darkmode ? Translation.tr("Switch to light mode") : Translation.tr("Switch to dark mode"), danger: false })
                    else if (id === "performance" && (cfg.showPerformanceProfileToggle ?? false))
                        out.push({ id: id, icon: PowerProfileBridge.isPowerSaver ? "energy_savings_leaf" : PowerProfileBridge.isPerformance ? "local_fire_department" : "settings_slow_motion", tip: Translation.tr("Change power profile"), danger: false })
                    else if (id === "utilities" && (cfg.showUtilitiesLauncher ?? true))
                        out.push({ id: id, icon: "tune", tip: Translation.tr("Utilities"), danger: false })
                }
                return out.length > 0 ? out.slice(0, 7) : [{ id: "utilities", icon: "tune", tip: Translation.tr("Utilities"), danger: false }]
            }

            Repeater {
                model: utilWrap.actions
                delegate: Rectangle {
                    id: actBtn
                    required property var modelData
                    required property int index
                    readonly property int count: Math.max(1, utilWrap.actions.length)
                    readonly property real t: count > 1 ? (index + 0.5) / count : 0.5
                    readonly property var pt: root.pointAt(t)
                    x: pt.x - width * 0.5
                    y: pt.y - height * 0.5
                    width: 24 * root.contentScale
                    height: width
                    radius: width * 0.5
                    color: actMouse.containsMouse ? Appearance.colors.colLayer1Hover : "transparent"

                    MaterialSymbol {
                        anchors.centerIn: parent
                        horizontalAlignment: Text.AlignHCenter
                        text: actBtn.modelData.icon
                        iconSize: 15 * Appearance.fontSizeScale * root.contentScale
                        color: actBtn.modelData.danger
                            ? Appearance.colors.colError
                            : (actMouse.containsMouse ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1)
                    }

                    MouseArea {
                        id: actMouse
                        anchors.fill: parent
                        enabled: !root.editing
                        hoverEnabled: !root.editing
                        cursorShape: root.editing ? Qt.ArrowCursor : Qt.PointingHandCursor
                        onContainsMouseChanged: {
                            if (actBtn.modelData.id === "utilities") {
                                if (root.editing) {
                                    root.hoverState("utilities", false)
                                    return
                                }
                                root.hoverState("utilities", containsMouse)
                                if (containsMouse) root.hoverRequest("utilities")
                            }
                        }
                        onClicked: {
                            if (root.editing)
                                return
                            const aid = actBtn.modelData.id
                            if (aid === "utilities") {
                                root.request("utilities")
                            } else if (aid === "screenSnip") {
                                Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "region", "screenshot"])
                            } else if (aid === "screenRecord") {
                                const args = ["/usr/bin/bash", Directories.recordScriptPath]
                                if (RecorderStatus.isRecording) args.push("--stop")
                                else args.push("--fullscreen", "--sound")
                                Quickshell.execDetached(args)
                                RecorderStatus.scheduleQuickCheck()
                            } else if (aid === "colorPicker") {
                                ColorPickerService.start()
                            } else if (aid === "keyboard") {
                                GlobalStates.oskOpen = !GlobalStates.oskOpen
                            } else if (aid === "keyboardLayout") {
                                NiriService.switchLayout()
                            } else if (aid === "mic") {
                                Audio.toggleMicMute()
                            } else if (aid === "screenCast") {
                                const configured = Config.options?.bar?.utilButtons?.screenCastOutput ?? "auto"
                                const output = DisplayMode.resolveScreenCastOutput(configured)
                                if (Persistent.states.screenCast.active) {
                                    Quickshell.execDetached(["niri", "msg", "action", "clear-dynamic-cast-target"])
                                    Persistent.states.screenCast.active = false
                                } else if (output.length > 0) {
                                    Quickshell.execDetached(["niri", "msg", "action", "set-dynamic-cast-monitor", output])
                                    Persistent.states.screenCast.active = true
                                }
                            } else if (aid === "darkMode") {
                                MaterialThemeLoader.setDarkMode(!Appearance.m3colors.darkmode)
                            } else if (aid === "performance") {
                                PowerProfileBridge.cycleProfile()
                            }
                        }
                    }

                    StyledToolTip {
                        extraVisibleCondition: !root.editing && actMouse.containsMouse && actBtn.modelData.id !== "utilities"
                        text: actBtn.modelData.tip
                    }
                }
            }
        }
    }

    // ─── Dock: Pinned & running app icons curving around the corner ───
    Component {
        id: dockComp
        Item {
            id: dockWrap
            anchors.fill: parent
            readonly property string cornerHorizEdge: root.wrapCorner.toLowerCase().includes("top") ? "top" : "bottom"
            readonly property var appEntries: (dockWrapModel.dockItems ?? []).filter(it => it && it.appId !== "SEPARATOR")
            readonly property real naturalCornerSpan: (root.editing && dockWrap.appEntries.length === 0)
                ? 96
                : Math.max(40, dockWrapModel.axisExtent + 24)
            DockApps {
                id: dockWrapModel
                visible: false
                residentDelegates: true
                vertical: false
                dockPosition: dockWrap.cornerHorizEdge
                outputName: root.outputName
                modulePlacementId: root.placementId
                moduleSettings: root.moduleSettings
                onCommitPinnedApps: (nextPinned, nextHidden) => {
                    if (typeof root.onCommitDockPinnedApps === "function")
                        root.onCommitDockPinnedApps(root.placementId, nextPinned, nextHidden)
                }
                parentWindow: root.QsWindow.window
            }
            Repeater {
                model: dockWrap.appEntries
                delegate: Item {
                    id: cwDockNode
                    required property var modelData
                    required property int index
                    readonly property int count: Math.max(1, dockWrap.appEntries.length)
                    readonly property real t: count > 1 ? (index + 0.5) / count : 0.5
                    readonly property var pt: root.pointAt(t)
                    readonly property var nodeToplevels: dockWrapModel.toplevelsByUniqueId?.[modelData.uniqueId] ?? modelData.toplevels ?? []
                    readonly property var desktopEntry: AppSearch.lookupDesktopEntry(modelData.originalAppId ?? modelData.appId)
                    readonly property real iconPx: Math.max(14, Math.min(root.wrapThickness * 0.92, dockWrapModel.effectiveIconSize * root.contentScale))
                    x: pt.x - width * 0.5
                    y: pt.y - height * 0.5
                    width: Math.max(24, dockWrapModel.effectiveSlotSize * root.contentScale)
                    height: width

                    SmartAppIcon {
                        anchors.centerIn: parent
                        icon: cwDockNode.desktopEntry?.icon || cwDockNode.modelData.originalAppId || cwDockNode.modelData.appId
                        iconSize: cwDockNode.iconPx
                    }

                    Rectangle {
                        visible: cwDockNode.nodeToplevels.length > 0
                        anchors.bottom: parent.bottom
                        anchors.horizontalCenter: parent.horizontalCenter
                        width: 6
                        height: 3
                        radius: 1.5
                        color: Appearance.colors.colPrimary
                    }

                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        acceptedButtons: Qt.LeftButton | Qt.MiddleButton
                        cursorShape: Qt.PointingHandCursor
                        onClicked: mouse => {
                            if (mouse.button === Qt.MiddleButton) {
                                const fn = cwDockNode.desktopEntry?.execute
                                if (typeof fn === "function") fn()
                                else if (cwDockNode.modelData.appId) Quickshell.execDetached([cwDockNode.modelData.appId])
                                return
                            }
                            const list = cwDockNode.nodeToplevels
                            if (list.length > 0 && list[0]?.activate) {
                                list[0].activate()
                            } else {
                                const fn = cwDockNode.desktopEntry?.execute
                                if (typeof fn === "function") fn()
                                else if (cwDockNode.modelData.appId) Quickshell.execDetached([cwDockNode.modelData.appId])
                            }
                        }
                    }
                }
            }
            MaterialSymbol {
                visible: dockWrap.appEntries.length === 0
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: "call_to_action"
                iconSize: 16 * Appearance.fontSizeScale * root.contentScale
                color: Appearance.colors.colSubtext
            }
        }
    }

    // ─── System Tray: Tray items curving around the corner ───
    Component {
        id: trayComp
        Item {
            id: trayWrap
            anchors.fill: parent
            readonly property real naturalCornerSpan: Math.max(36, trayWrap.items.length * 24 + 8)
            readonly property bool filterPassive: typeof root.moduleSettings?.filterPassive === "boolean"
                ? root.moduleSettings.filterPassive
                : (Config.options?.bar?.tray?.filterPassive ?? true)
            readonly property var monochromeOverride: typeof root.moduleSettings?.monochromeIcons === "boolean"
                ? root.moduleSettings.monochromeIcons
                : undefined
            readonly property var items: TrayService.uniqueItems.filter(i => {
                if (!TrayService.isValidItem(i)) return false
                const id = (i.id || "").toLowerCase()
                const title = (i.title || "").toLowerCase()
                const isSpotify = id.indexOf("spotify") !== -1 || title.indexOf("spotify") !== -1
                return !trayWrap.filterPassive || i.status !== Status.Passive || isSpotify || TrayService.isAutostartTrayItem(i)
            }).slice(0, 8)
            Repeater {
                model: trayWrap.items
                delegate: Item {
                    id: trayNode
                    required property var modelData
                    required property int index
                    readonly property int count: Math.max(1, trayWrap.items.length)
                    readonly property real t: count > 1 ? (index + 0.5) / count : 0.5
                    readonly property var pt: root.pointAt(t)
                    x: pt.x - width * 0.5
                    y: pt.y - height * 0.5
                    width: 22 * root.contentScale
                    height: width

                    Shared.SysTrayItem {
                        anchors.fill: parent
                        item: trayNode.modelData
                        monochromeOverride: trayWrap.monochromeOverride
                    }
                }
            }
            MaterialSymbol {
                visible: trayWrap.items.length === 0
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: "dock_to_bottom"
                iconSize: 16 * Appearance.fontSizeScale * root.contentScale
                color: Appearance.colors.colSubtext
            }
        }
    }

    Component {
        id: distroComp
        MouseArea {
            id: distroWrap
            anchors.fill: parent
            readonly property real naturalCornerSpan: 32 * Appearance.fontSizeScale
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            containmentMask: armContainmentMask
            Shared.DistroIcon {
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
            }
            Shared.StyledPopup {
                hoverTarget: distroWrap
                liquidPresentationKind: "launcher"
                AbyssLauncherControlsPopup {}
            }
        }
    }

    // ─── Timer: Live pomodoro / countdown / stopwatch readout along corner ───
    Component {
        id: timerComp
        MouseArea {
            id: timerWrap
            anchors.fill: parent
            hoverEnabled: !timerWrap.showEditPreview
            cursorShape: Qt.ArrowCursor
            acceptedButtons: Qt.NoButton
            containmentMask: armContainmentMask
            property bool _live: true
            property bool _popupActiveHold: false
            Component.onDestruction: timerWrap._live = false
            readonly property bool pinnedToBar: Persistent.states?.timer?.pinnedToBar ?? false
            readonly property bool pomodoroRunning: TimerService?.pomodoroRunning ?? false
            readonly property bool countdownRunning: TimerService?.countdownRunning ?? false
            readonly property bool stopwatchRunning: TimerService?.stopwatchRunning ?? false
            readonly property bool pomodoroActive: pomodoroRunning || (TimerService?.pomodoroSecondsLeft ?? 0) < (TimerService?.pomodoroLapDuration ?? 0)
            readonly property bool countdownFinished: !countdownRunning && (TimerService?.countdownSecondsLeft ?? 0) <= 0 && (TimerService?.countdownDuration ?? 0) > 0
            readonly property bool countdownActive: !countdownFinished && (countdownRunning || (TimerService?.countdownSecondsLeft ?? 0) < (TimerService?.countdownDuration ?? 0))
            readonly property bool stopwatchActive: stopwatchRunning || (TimerService?.stopwatchTime ?? 0) > 0 || ((TimerService?.stopwatchLaps?.length ?? 0) > 0)
            readonly property bool anyActive: pomodoroActive || countdownActive || stopwatchActive
            readonly property bool showPinnedIdle: (pinnedToBar || root.alwaysShow) && !anyActive
            readonly property bool showPopupIdle: _popupActiveHold && !anyActive && !showPinnedIdle
            readonly property bool showIdleFace: showPinnedIdle || showPopupIdle
            readonly property bool showEditPreview: (root.editing || root.retainEditPreview) && !anyActive && !showIdleFace
            readonly property bool contentAvailable: anyActive || pinnedToBar || root.alwaysShow || _popupActiveHold || root.editing || root.retainEditPreview
            readonly property bool useHourglass: !showIdleFace
                && (pomodoroActive || countdownActive || showEditPreview)
            readonly property real activeProgress: pomodoroActive
                ? (TimerService.pomodoroSecondsLeft / Math.max(1, TimerService.pomodoroLapDuration))
                : (countdownActive
                    ? (TimerService.countdownSecondsLeft / Math.max(1, TimerService.countdownDuration))
                    : (showEditPreview ? 0.65 : 1.0))
            readonly property bool isRunning: pomodoroActive
                ? (pomodoroRunning && !(TimerService?.pomodoroPaused ?? false))
                : (countdownActive
                    ? (countdownRunning && !(TimerService?.countdownPaused ?? false))
                    : (stopwatchActive && stopwatchRunning && !(TimerService?.stopwatchPaused ?? false)))
            readonly property bool paused: anyActive && !isRunning
            readonly property color glyphColor: paused
                ? Appearance.colors.colOnLayer1Inactive
                : ((pomodoroActive && (TimerService?.pomodoroBreak ?? false))
                    ? Appearance.colors.colTertiary
                    : (countdownActive
                        ? Appearance.colors.colSecondary
                        : ((anyActive || showEditPreview) ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1)))
            visible: contentAvailable
            readonly property string timeText: {
                if (pomodoroActive) {
                    const secs = TimerService?.pomodoroSecondsLeft ?? 0
                    return `${Math.floor(secs / 60).toString().padStart(2, '0')}:${Math.floor(secs % 60).toString().padStart(2, '0')}`
                }
                if (countdownActive) {
                    const secs = TimerService?.countdownSecondsLeft ?? 0
                    return `${Math.floor(secs / 60).toString().padStart(2, '0')}:${Math.floor(secs % 60).toString().padStart(2, '0')}`
                }
                if (stopwatchActive) {
                    const secs = Math.floor((TimerService?.stopwatchTime ?? 0) / 100)
                    return `${Math.floor(secs / 60).toString().padStart(2, '0')}:${(secs % 60).toString().padStart(2, '0')}`
                }
                if (showEditPreview)
                    return "25:00"
                if (showIdleFace)
                    return Translation.tr("Timer")
                return ""
            }

            MaterialSymbol {
                visible: !timerWrap.useHourglass
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: timerWrap.showIdleFace ? "schedule" : "timer"
                iconSize: 16 * Appearance.fontSizeScale * root.contentScale
                color: timerWrap.glyphColor
            }

            HourglassBarIcon {
                objectName: "cornerWrapTimerHourglass"
                visible: timerWrap.useHourglass
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                visualStyle: TimerService?.visualStyle ?? "turned"
                progress: timerWrap.activeProgress
                paused: timerWrap.paused
                color: timerWrap.glyphColor
                iconSize: Math.round(16 * Appearance.fontSizeScale * root.contentScale)
            }

            StyledText {
                objectName: "cornerWrapTimerLabel"
                x: root.hArmCenter.x - width * 0.5
                y: root.hArmCenter.y - height * 0.5
                width: Math.max(12, root.hArmCenter.span - 4)
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: timerWrap.timeText
                font.pixelSize: 11 * Appearance.fontSizeScale * root.contentScale
                font.weight: Font.DemiBold
                font.features: ({ "tnum": 1 })
                color: timerWrap.paused ? Appearance.colors.colOnLayer1Inactive : Appearance.colors.colOnLayer1
            }

            MaterialSymbol {
                visible: timerWrap.anyActive || timerWrap.showEditPreview
                x: root.vArmCenter.x - width * 0.5
                y: root.vArmCenter.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: (timerWrap.isRunning || timerWrap.showEditPreview) ? "play_arrow" : "pause"
                iconSize: 13 * Appearance.fontSizeScale * root.contentScale
                color: (timerWrap.isRunning || timerWrap.showEditPreview) ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
            }

            Shared.TimerIndicatorTooltip {
                id: cornerTimerPopup
                hoverTarget: timerWrap
                hoverActivates: !timerWrap.showEditPreview
                pomodoroActive: timerWrap.pomodoroActive
                countdownActive: timerWrap.countdownActive
                stopwatchActive: timerWrap.stopwatchActive
                paused: timerWrap.paused
                pinnedIdle: timerWrap.showIdleFace
                onPresentationActiveChanged: {
                    if (cornerTimerPopup.presentationActive)
                        timerWrap._popupActiveHold = true
                    else
                        Qt.callLater(() => {
                            if (timerWrap && timerWrap._live && !cornerTimerPopup.presentationActive)
                                timerWrap._popupActiveHold = false
                        })
                }
            }
        }
    }

    // ─── Updates: Live ShellUpdates indicator + overlay launch / dismiss ───
    Component {
        id: updateComp
        MouseArea {
            id: updWrap
            anchors.fill: parent
            hoverEnabled: !updWrap.showEditPreview
            cursorShape: (updWrap.showEditPreview || ShellUpdates.isUpdating) ? Qt.ArrowCursor : Qt.PointingHandCursor
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            containmentMask: armContainmentMask
            readonly property bool liveContentAvailable: ShellUpdates.showUpdate || ShellUpdates.isUpdating
            readonly property bool showEditPreview: (root.editing || root.retainEditPreview) && !liveContentAvailable && !root.alwaysShow
            readonly property bool showAlwaysIdle: root.alwaysShow && !liveContentAvailable
            readonly property bool contentAvailable: liveContentAvailable || showEditPreview || showAlwaysIdle
            visible: contentAvailable
            onClicked: mouse => {
                if (updWrap.showEditPreview || ShellUpdates.isUpdating) return
                if (mouse.button === Qt.RightButton) {
                    if (!updWrap.showAlwaysIdle)
                        ShellUpdates.dismiss()
                } else {
                    ShellUpdates.openOverlay()
                }
            }

            MaterialSymbol {
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: ShellUpdates.isUpdating ? "settings" : (updWrap.showAlwaysIdle ? "system_update_alt" : "upgrade")
                iconSize: 16 * Appearance.fontSizeScale * root.contentScale
                color: (updWrap.liveContentAvailable || updWrap.showEditPreview) ? Appearance.colors.colPrimary : Appearance.colors.colOnLayer1
            }

            StyledText {
                objectName: "cornerWrapUpdateLabel"
                x: root.hArmCenter.x - width * 0.5
                y: root.hArmCenter.y - height * 0.5
                width: Math.max(12, root.hArmCenter.span - 4)
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                text: ShellUpdates.isUpdating
                    ? Translation.tr("Updating")
                    : (updWrap.showAlwaysIdle ? Translation.tr("Up to date") : Translation.tr("Update"))
                font.pixelSize: 10 * Appearance.fontSizeScale * root.contentScale
                font.weight: Font.DemiBold
                color: Appearance.colors.colOnLayer1
            }

            StyledText {
                objectName: "cornerWrapUpdateBadge"
                x: root.vArmCenter.x - width * 0.5
                y: root.vArmCenter.y - height * 0.5
                width: Math.max(12, root.vArmCenter.span - 4)
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                elide: Text.ElideRight
                visible: text !== ""
                text: {
                    if (ShellUpdates.isUpdating) {
                        return (ShellUpdates.updateStep > 0 && ShellUpdates.updateTotalSteps > 0)
                            ? (ShellUpdates.updateStep + "/" + ShellUpdates.updateTotalSteps)
                            : ""
                    }
                    if (updWrap.showEditPreview)
                        return "3"
                    if (updWrap.showAlwaysIdle)
                        return ""
                    return ShellUpdates.commitsBehind > 0 ? String(ShellUpdates.commitsBehind) : "!"
                }
                font.pixelSize: 11 * Appearance.fontSizeScale * root.contentScale
                font.weight: Font.DemiBold
                color: Appearance.colors.colPrimary
            }
        }
    }

    Component {
        id: fallbackComp
        Item {
            anchors.fill: parent
            MaterialSymbol {
                x: root.cornerPoint.x - width * 0.5
                y: root.cornerPoint.y - height * 0.5
                horizontalAlignment: Text.AlignHCenter
                text: "widgets"
                iconSize: 16 * Appearance.fontSizeScale * root.contentScale
                color: Appearance.colors.colPrimary
            }
        }
    }
}
