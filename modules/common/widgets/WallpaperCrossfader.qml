pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import Quickshell
import Quickshell.Io

import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.abyss.looks

Item {
    id: root

    // ── Public API ──────────────────────────────────────────────────────
    property string source
    property int fillMode: Image.PreserveAspectCrop
    property size sourceSize
    property bool wallfxAllowed: true

    // Transition config — read from Config with sensible defaults
    property int transitionBaseDuration: Config.options?.background?.transition?.duration ?? 800
    property int transitionDuration: Appearance.calcEffectiveDuration(transitionBaseDuration)
    property string transitionType: Config.options?.background?.transition?.type ?? "crossfade"
    property string transitionDirection: Config.options?.background?.transition?.direction ?? "right"
    property bool enableTransitions: Config.options?.background?.transition?.enable ?? true
    readonly property list<real> _defaultBezier: [0.54, 0.0, 0.34, 0.99]
    readonly property var _configuredBezier: Config.options?.background?.transition?.bezier ?? _defaultBezier
    readonly property list<real> _effectiveBezier: _normalizeBezier(_configuredBezier)
    readonly property list<real> transitionBezierCurve: [_effectiveBezier[0], _effectiveBezier[1], _effectiveBezier[2], _effectiveBezier[3], 1, 1]
    readonly property list<real> transitionMoveCurve: _positionCurveFor(_effectiveType)
    readonly property int transitionMoveEasingType: Easing.BezierSpline

    // Read-only state — `ready` stays true during transitions so that
    // external consumers (blur layers, visibility guards) don't flicker.
    readonly property bool ready: img0.status === Image.Ready || img1.status === Image.Ready
    readonly property alias activeIndex: internal.activeIndex

    // Transition signals for external consumers (e.g. defer magick identify)
    signal transitionStarted()
    signal transitionFinished()

    function renderState(): var {
        return {source: root.source, displayedSource: internal.displayedSource, activeIndex: internal.activeIndex,
            pendingSource: internal.pendingSource, loadingSource: internal.loadingSource,
            transitioning: root._transitioning, primePending: root._shaderTexturePrimePending,
            primeSwaps: root._shaderTexturePrimeSwaps, shader: root._activeShader,
            shaderReady: shaderTransition.shaderReady, shaderPresented: shaderTransition.shaderPresented,
            slot0Status: img0.status, slot1Status: img1.status, visible: root.visible,
            windowVisible: root.Window.window?.visible ?? false, graphicsApi: root.GraphicsInfo.api,
            shaderStatus: shaderTransition.status, opacity: root.opacity,
            configuredTransition: root.transitionType, effectiveType: root._effectiveType,
            shaderRequested: root.shaderTransitionRequested, canTransition: root._canTransition,
            shaderFallbackCount: root._shaderFallbackCount, shaderSuccessCount: root._shaderSuccessCount,
            lastShaderFallback: root._lastShaderFallback,
            shaderPrimePulseCount: root._shaderPrimePulseCount,
            shaderFrameSwapCount: root._shaderFrameSwapCount}
    }

    function activeTransitionDescriptor(): var {
        const shader = String(root._activeShader ?? "")
        const geom = String(root._effectiveGeometricType ?? "")
        const resolved = shader === "wallfx" ? "wallfx"
            : shader === "alisMelt" ? "alisMelt"
            : shader === "alisTransitions" ? geom
            : String(root._effectiveType ?? "crossfade")
        return {
            source: FileUtils.trimFileProtocol(String(internal.pendingSource || root.source)),
            type: resolved,
            direction: root._resolvedTransitionDirection(),
            originX: Number(root._shaderOrigin.x),
            originY: Number(root._shaderOrigin.y),
            angleRad: root._geometricTransitionAngleRad(),
            wallfxActive: shader === "wallfx",
            wallfxMode: Number(root._wallfxMode),
            durationMs: shader === "wallfx"
                ? Math.max(root.transitionDuration, Appearance.calcEffectiveDuration(root._wallfxMode > 0.5 ? 1450 : 1300))
                : root.transitionDuration
        }
    }

    // ── Internal state ─────────────────────────────────────────────────
    property bool _transitioning: false
    // Liquid is a real shader transition by default, not a disguised fade.
    // A local opt-out is retained for driver recovery; unsupported renderers,
    // compile errors and stalled frames fall back to the Ready-slot crossfade.
    // Aliases resolve to one compiled QSB, including shaderRandom.
    readonly property var shaderTransitionTypes: ["alisMelt", "grow", "outer", "center", "any", "wave", "wipe"]
    readonly property var geometricShaderTypes: ["grow", "outer", "center", "any", "wave", "wipe"]
    property string _randomPickedType: "wipe"
    property string _randomShaderPickedType: "grow"
    property vector2d _shaderOrigin: Qt.vector2d(0.5, 0.5)
    readonly property string _activeConfiguredType: String(transitionType ?? "") === "random"
        ? _randomPickedType
        : String(transitionType ?? "crossfade")
    readonly property string _effectiveGeometricType: _activeConfiguredType === "shaderRandom"
        ? _randomShaderPickedType
        : _activeConfiguredType
    readonly property bool shaderTransitionRequested: Quickshell.env("ALIS_DISABLE_LIQUID_SHADER") !== "1"
        && (isShaderTransitionType(_activeConfiguredType)
            || (root.wallfxAllowed && isWallfxTransitionType(_activeConfiguredType))
            || _activeConfiguredType === "shaderRandom")
    readonly property bool transitionBusy: _transitioning
        || internal.pendingSource !== "" || internal.loadingSource !== ""
    readonly property bool shaderTransitionBusy: shaderTransitionRequested && transitionBusy
    property string _activeShader: ""
    // Render-path counters for the existing read-only Background.wallpaperState
    // IPC. They survive transition completion and never contain wallpaper paths.
    property int _shaderFallbackCount: 0
    property int _shaderSuccessCount: 0
    property string _lastShaderFallback: ""
    property int _shaderPrimePulseCount: 0
    property int _shaderFrameSwapCount: 0
    function _noteShaderFallback(reason: string): void {
        if (!root.shaderTransitionRequested)
            return
        root._lastShaderFallback = reason
        root._shaderFallbackCount++
    }
    readonly property bool _shaderRequestedActive: _transitioning && _activeShader !== ""
    readonly property bool _shaderRenderActive: _shaderRequestedActive
        && shaderTransition.shaderReady && shaderTransition.shaderPresented
    readonly property bool _canTransition: enableTransitions && Appearance.animationsEnabled && _normalizedTransitionType(transitionType) !== "none"
    readonly property string _effectiveType: _canTransition ? _normalizedTransitionType(transitionType) : "none"
    readonly property real _zoomEnterFrom: 1.12
    readonly property real _zoomExitTo: 0.9
    readonly property real _wipeIncomingParallax: 0.08
    readonly property real _wipeOutgoingParallax: 0.045
    readonly property real _slideExitDistance: 0.32
    readonly property real _pushDistance: 1.05
    readonly property real _crossfadeIncomingScale: 1.018
    readonly property real _crossfadeOutgoingScale: 0.985
    readonly property real _blurFadeIncomingScale: 1.035
    readonly property real _blurFadeOutgoingScale: 0.96
    readonly property real _blurFadeMax: 0.82
    readonly property list<real> transitionProgressCurve: _progressCurveFor(_effectiveType)
    property real _transitionWidthSnapshot: 0
    property real _transitionHeightSnapshot: 0
    property size _transitionSourceSizeSnapshot: Qt.size(0, 0)
    property bool _shaderTexturePrimePending: false
    property string _shaderTexturePrimeSource: ""
    property int _shaderTexturePrimeSwaps: 0

    // Pocket-Dots (`wallfx`) Favourite-only shader state (`contagio` & `perfil`).
    property string _wallfxTargetSource: ""
    property bool _wallfxResolvePending: false
    property bool _wallfxResolvedEligible: false
    property real _wallfxMode: 0
    property real _wallfxGlow: 1.0
    property real _wallfxLineW: 2.2
    property real _wallfxSdRange: 16.0
    property real _wallfxSeed: 0.37
    property vector4d _wallfxMapCrop: Qt.vector4d(0, 0, 1, 1)
    property color _wallfxEmber: "#ffaa66"
    property color _wallfxInk: "#f4f4f8"
    property string _wallfxResolvedInkHex: ""
    property string _wallfxResolvedEmberHex: ""

    function _normalizeBezier(raw): list<real> {
        if (!raw || raw.length !== 4)
            return _defaultBezier

        const result = []
        for (let i = 0; i < 4; i++) {
            const value = Number(raw[i])
            if (!Number.isFinite(value))
                return _defaultBezier
            result.push(value)
        }
        return result
    }

    function _positionCurveFor(type: string): list<real> {
        switch (type) {
        case "slide":
            return Appearance.animationCurves.expressiveSlowSpatial
        case "push":
            return Appearance.animationCurves.expressiveDefaultSpatial
        case "wipe":
            return Appearance.animationCurves.expressiveDefaultSpatial
        default:
            return transitionBezierCurve
        }
    }

    function _progressCurveFor(type: string): list<real> {
        switch (type) {
        case "slide":
            return _positionCurveFor(type)
        case "push":
            return _positionCurveFor(type)
        case "wipe":
            return _positionCurveFor(type)
        case "zoom":
        case "zoomOut":
            return Appearance.animationCurves.emphasizedDecel
        case "fadeThrough":
            return Appearance.animationCurves.emphasized
        case "blurFade":
            return Appearance.animationCurves.expressiveEffects
        default:
            return transitionBezierCurve
        }
    }

    function _clamp01(value: real): real {
        return Math.max(0, Math.min(1, value))
    }

    function isShaderTransitionType(rawType): bool {
        const value = String(rawType ?? "")
        return value === "alisMelt" || value === "inirMelt" || shaderTransitionTypes.indexOf(value) >= 0
    }

    function isWallfxTransitionType(rawType): bool {
        return String(rawType ?? "") === "wallfx"
    }

    function isGeometricShaderType(rawType): bool {
        return geometricShaderTypes.indexOf(String(rawType ?? "")) >= 0
    }

    function _geometricTransitionMode(rawType): real {
        switch (String(rawType ?? "")) {
        case "grow": return 0.0
        case "outer": return 1.0
        case "center": return 2.0
        case "any": return 3.0
        case "wave": return 4.0
        case "wipe": return 5.0
        default: return 0.0
        }
    }

    function _geometricTransitionAngleRad(): real {
        switch (_resolvedTransitionDirection()) {
        case "left": return Math.PI
        case "top": return Math.PI * 0.5
        case "bottom": return Math.PI * 1.5
        default: return 0.0
        }
    }

    function _resolvedShaderName(): string {
        const raw = root._activeConfiguredType
        if (raw === "shaderRandom") {
            const index = Math.floor(Math.random() * shaderTransitionTypes.length)
            const picked = shaderTransitionTypes[Math.max(0, Math.min(shaderTransitionTypes.length - 1, index))]
            root._randomShaderPickedType = picked
            if (picked === "any")
                root._shaderOrigin = Qt.vector2d(0.15 + Math.random() * 0.7, 0.15 + Math.random() * 0.7)
            else
                root._shaderOrigin = Qt.vector2d(0.5, 0.5)
            return isGeometricShaderType(picked) ? "alisTransitions" : "alisMelt"
        }
        if (isGeometricShaderType(raw))
            return "alisTransitions"
        return isShaderTransitionType(raw) ? "alisMelt" : ""
    }

    function _resetWallfxState(clearMaps = false): void {
        root._wallfxResolvePending = false
        root._wallfxResolvedEligible = false
        root._wallfxTargetSource = ""
        root._wallfxResolvedInkHex = ""
        root._wallfxResolvedEmberHex = ""
        if (wallfxResolveProc.running)
            wallfxResolveProc.running = false
        if (clearMaps) {
            wallfxFieldImg.source = ""
            wallfxLineImg.source = ""
        }
    }

    function _updateWallfxColorsAndCrop(incomingImg): void {
        const hexRe = /^#[0-9a-fA-F]{6}$/
        const hasInk = hexRe.test(root._wallfxResolvedInkHex)
        const hasEmber = hexRe.test(root._wallfxResolvedEmberHex)
        if (hasInk && hasEmber) {
            root._wallfxInk = Qt.color(root._wallfxResolvedInkHex)
            root._wallfxEmber = Qt.color(root._wallfxResolvedEmberHex)
        } else {
            const candidates = [
                Appearance.colors.colPrimary,
                Appearance.colors.colSecondary,
                Appearance.colors.colTertiary,
                Appearance.m3colors.m3primary,
                Appearance.m3colors.m3tertiary
            ]
            let best = candidates[0]
            let bestScore = -1
            for (let i = 0; i < candidates.length; i++) {
                const c = candidates[i]
                if (!c) continue
                const score = Math.max(0, c.hsvSaturation) * (0.55 + 0.45 * Math.max(0, c.hsvValue))
                if (score > bestScore) {
                    bestScore = score
                    best = c
                }
            }
            const h = (best && best.hsvHue >= 0) ? best.hsvHue : 0.08
            const s = Math.max(0.45, best ? Math.max(0, best.hsvSaturation) : 0.65)
            const v = Math.max(0.78, best ? Math.max(0, best.hsvValue) : 0.88)
            root._wallfxEmber = hasEmber ? Qt.color(root._wallfxResolvedEmberHex) : Qt.hsva(h, s, v, 1.0)
            root._wallfxInk = hasInk ? Qt.color(root._wallfxResolvedInkHex) : Qt.hsva(h, Math.min(0.18, s * 0.25), 0.96, 1.0)
        }

        const iw = Math.max(1, Number(incomingImg?.implicitWidth) || root.width || 1920)
        const ih = Math.max(1, Number(incomingImg?.implicitHeight) || root.height || 1080)
        const sw = Math.max(1, root.width || 1920)
        const sh = Math.max(1, root.height || 1080)
        const imgAspect = iw / ih
        const scrAspect = sw / sh
        if (Math.abs(imgAspect - scrAspect) < 0.0005) {
            root._wallfxMapCrop = Qt.vector4d(0, 0, 1, 1)
        } else if (root.fillMode === Image.PreserveAspectFit) {
            if (imgAspect > scrAspect) {
                const fitH = scrAspect / imgAspect
                const padY = (1 - fitH) * 0.5
                root._wallfxMapCrop = Qt.vector4d(0, -padY / fitH, 1, 1 / fitH)
            } else {
                const fitW = imgAspect / scrAspect
                const padX = (1 - fitW) * 0.5
                root._wallfxMapCrop = Qt.vector4d(-padX / fitW, 0, 1 / fitW, 1)
            }
        } else if (root.fillMode !== Image.PreserveAspectCrop) {
            root._wallfxMapCrop = Qt.vector4d(0, 0, 1, 1)
        } else if (imgAspect > scrAspect) {
            const visW = scrAspect / imgAspect
            root._wallfxMapCrop = Qt.vector4d((1 - visW) * 0.5, 0, visW, 1)
        } else {
            const visH = imgAspect / scrAspect
            root._wallfxMapCrop = Qt.vector4d(0, (1 - visH) * 0.5, 1, visH)
        }
    }

    function _applyWallfxInfo(info: var): bool {
        if (!info || !info.eligible || !info.field || !info.line)
            return false
        root._wallfxMode = (info.mode === "perfil" || info.mode === 1 || info.modeId === 1) ? 1 : 0
        root._wallfxGlow = Number(info.glow ?? 1.0)
        root._wallfxLineW = Number(info.lineW ?? 2.2)
        root._wallfxSdRange = Number(info.sdRange ?? 16.0)
        root._wallfxResolvedInkHex = String(info.inkHex ?? "")
        root._wallfxResolvedEmberHex = String(info.emberHex ?? "")
        root._wallfxResolvedEligible = true
        const fUrl = String(info.field).startsWith("file://") ? String(info.field) : ("file://" + String(info.field))
        const lUrl = String(info.line).startsWith("file://") ? String(info.line) : ("file://" + String(info.line))
        wallfxFieldImg.source = fUrl
        wallfxLineImg.source = lUrl
        return true
    }

    function _startWallfxResolveForSource(sourceUrl: string): void {
        const clean = FileUtils.trimFileProtocol(String(sourceUrl ?? ""))
        if (!root.wallfxAllowed || !clean || !root.isWallfxTransitionType(root.transitionType) || !Wallpapers.isFavourite(clean)) {
            root._resetWallfxState(false)
            return
        }
        if (root._wallfxTargetSource === sourceUrl && (root._wallfxResolvePending || root._wallfxResolvedEligible))
            return
        root._resetWallfxState(true)
        root._wallfxTargetSource = sourceUrl
        root._wallfxSeed = Math.random()
        const cached = Wallpapers.cachedWallfxResolve(clean)
        if (cached && root._applyWallfxInfo(cached)) {
            root._wallfxResolvePending = false
            if (root._wallfxMapsReady())
                root._onWallfxMapStatusChanged()
            return
        }
        root._wallfxResolvePending = true
        wallfxResolveProc.targetSource = sourceUrl
        wallfxResolveProc.command = [
            "/usr/bin/python3",
            Wallpapers.wallfxHelperPath,
            "resolve",
            clean,
            "--favourite", "1",
            "--favourites-file", Wallpapers.favouritesCachePath
        ]
        wallfxResolveProc.running = true
    }

    function _wallfxMapsReady(): bool {
        return root._wallfxResolvedEligible
            && String(wallfxFieldImg.source) !== ""
            && String(wallfxLineImg.source) !== ""
            && wallfxFieldImg.status === Image.Ready
            && wallfxLineImg.status === Image.Ready
    }

    function _onWallfxMapStatusChanged(): void {
        if (root._transitioning || !root.isWallfxTransitionType(root.transitionType))
            return
        if (wallfxFieldImg.status === Image.Error || wallfxLineImg.status === Image.Error) {
            root._wallfxResolvedEligible = false
            root._wallfxResolvePending = false
            const pending = String(internal.pendingSource ?? "")
            const inactive = internal.inactiveImage()
            if (pending !== "" && String(inactive.source) === pending && inactive.status === Image.Ready)
                root._primeShaderTexturesForPending()
            return
        }
        if (root._wallfxMapsReady()) {
            const pending = String(internal.pendingSource ?? "")
            const inactive = internal.inactiveImage()
            if (pending !== "" && pending === root._wallfxTargetSource
                    && String(inactive.source) === pending && inactive.status === Image.Ready) {
                root._primeShaderTexturesForPending()
            }
        }
    }

    function _shaderBackendSupported(): bool {
        return root.GraphicsInfo.api !== GraphicsInfo.Software
            && root.GraphicsInfo.api !== GraphicsInfo.Null
    }

    function _shaderStatusAcceptable(): bool {
        if (shaderTransition.fragmentShader === "" || !root._shaderBackendSupported())
            return false
        // Qt's QSB reflection cache can keep secondary or recreated ShaderEffect
        // instances in ShaderEffect.Uncompiled (1) while rendering normally; only
        // malformed or missing QSBs emit ShaderEffect.Error (2).
        return shaderTransition.status === ShaderEffect.Compiled
            || shaderTransition.status !== ShaderEffect.Error
    }

    function _handleShaderCompileError(): void {
        console.warn("[WallpaperCrossfader] Shader failed:", shaderTransition.log)
        root._noteShaderFallback("shader_compile_error")
        shaderTransition.shaderReady = false
        shaderTransition.shaderPresented = false
        root._activeShader = ""
        if (root._shaderTexturePrimePending) {
            root._cancelShaderTexturePrime()
            internal.performSwitch(true)
        }
        if (root._transitioning && !transitionAnim.running)
            transitionAnim.restart()
    }

    function _startShaderTransitionIfReady(): void {
        if (!root._shaderRequestedActive || !shaderTransition.shaderReady
                || !shaderTransition.shaderPresented || transitionAnim.running)
            return
        root._shaderSuccessCount++
        root._lastShaderFallback = ""
        transitionAnim.restart()
    }

    function _cancelShaderTexturePrime(): void {
        root._shaderTexturePrimePending = false
        root._shaderTexturePrimeSource = ""
        root._shaderTexturePrimeSwaps = 0
        if (!root._transitioning)
            root._activeShader = ""
    }

    function _requestShaderPrimeFrame(): void {
        const window = root.Window.window
        if (!root._shaderTexturePrimePending || !root.visible || !window?.visible)
            return
        if (shaderTransition.status === ShaderEffect.Error) {
            root._handleShaderCompileError()
            return
        }
        // When the QSB is already compiled (for example from an earlier
        // transition), its status may not emit another statusChanged after
        // the texture-prime lease begins. Reconcile it on each bounded pulse.
        if (shaderTransition.status === ShaderEffect.Compiled)
            shaderTransition.shaderReady = true
        // A static wallpaper does not itself drive frameSwapped. Explicitly
        // invalidate both texture snapshots and request the next compositor
        // frame; otherwise no priming frame arrives and Liquid always times
        // out into the ordinary crossfade.
        shaderSlot0Texture.scheduleUpdate()
        shaderSlot1Texture.scheduleUpdate()
        root._shaderPrimePulseCount++
        window.update()
    }

    function _requestShaderPresentationFrame(): void {
        const window = root.Window.window
        if (!root._shaderRequestedActive || shaderTransition.shaderPresented
                || !root.visible || !window?.visible)
            return
        if (shaderTransition.status === ShaderEffect.Error) {
            root._handleShaderCompileError()
            return
        }
        if (shaderTransition.status === ShaderEffect.Compiled || root._shaderStatusAcceptable())
            shaderTransition.shaderReady = true
        if (shaderTransition.shaderReady)
            window.update()
    }

    function _finishShaderWaitWithoutShader(): void {
        if (root._shaderTexturePrimePending)
            root._noteShaderFallback(root._shaderTexturePrimeSwaps === 0
                ? "prime_no_frame" : "prime_incomplete")
        else if (root._shaderRequestedActive)
            root._noteShaderFallback("presentation_timeout")
        root._cancelShaderTexturePrime()
        if (root._transitioning) {
            root._activeShader = ""
            if (!transitionAnim.running)
                transitionAnim.restart()
        } else {
            const inactive = internal.inactiveImage()
            if (String(inactive.source) === internal.pendingSource && inactive.status === Image.Ready)
                internal.performSwitch(true)
            else
                internal.loadPending()
        }
    }

    function _primeShaderTexturesForPending(): void {
        if (!root.shaderTransitionRequested || !root._canTransition) {
            root._cancelShaderTexturePrime()
            internal.performSwitch()
            return
        }

        const pending = String(internal.pendingSource ?? "")
        const inactive = internal.inactiveImage()
        // `Image.source` is a QML url object while pendingSource is a JS string.
        // Their printed paths can be identical and still fail strict equality.
        // Normalize the url before comparing or the Ready frame is discarded and
        // shader priming never starts, which can reintroduce the wallpaper flash.
        if (pending === "" || String(inactive.source) !== pending || inactive.status !== Image.Ready)
            return

        // ShaderEffect is unsupported by the software renderer and an unshown
        // window cannot present texture frames. Applying the image must still
        // finish; the existing image-slot crossfade works in both cases.
        if (!root._shaderBackendSupported() || !root.visible
                || !root.Window.window?.visible) {
            root._noteShaderFallback(!root._shaderBackendSupported()
                ? "software_renderer" : "window_not_presented")
            root._cancelShaderTexturePrime()
            internal.performSwitch(true)
            return
        }

        if (root.isWallfxTransitionType(root.transitionType)) {
            const cleanPending = FileUtils.trimFileProtocol(pending)
            // Pocket-Dots (`wallfx`) applies strictly to ♥ Favourite wallpapers.
            // Non-favourite wallpapers fall back immediately to `alisMelt` (`Liquid`)
            // with zero AI cutout or map resolution overhead.
            if (!root.wallfxAllowed) {
                root._resetWallfxState(true)
                root._activeShader = "alisMelt"
            } else if (!Wallpapers.isFavourite(cleanPending)) {
                root._resetWallfxState(true)
                root._activeShader = "alisMelt"
            } else {
                if (root._wallfxTargetSource !== pending)
                    root._startWallfxResolveForSource(pending)
                if (root._wallfxResolvePending)
                    return
                if (root._wallfxResolvedEligible) {
                    if (!root._wallfxMapsReady())
                        return
                    root._updateWallfxColorsAndCrop(inactive)
                    root._activeShader = "wallfx"
                } else {
                    root._activeShader = "alisMelt"
                }
            }
        } else {
            root._activeShader = root._resolvedShaderName()
        }
        if (root._activeShader === "") {
            root._cancelShaderTexturePrime()
            internal.performSwitch()
            return
        }
        root._shaderTexturePrimeSource = pending
        root._shaderTexturePrimeSwaps = 0
        root._shaderTexturePrimePending = true
        if (shaderTransition.status === ShaderEffect.Error) {
            root._handleShaderCompileError()
            return
        }
        Qt.callLater(root._requestShaderPrimeFrame)
    }

    function _normalizedTransitionType(rawType: string): string {
        const effectiveRaw = String(rawType ?? "crossfade") === "random"
            ? root._randomPickedType
            : String(rawType ?? "crossfade")
        switch (effectiveRaw) {
        case "wallfx":
        case "alisMelt":
        case "inirMelt":
        case "shaderRandom":
            return "crossfade"
        case "none":
            return "none"
        case "simple":
        case "fade":
            return "crossfade"
        case "left":
        case "right":
        case "top":
        case "bottom":
            return "slide"
        case "wave":
        case "wipe":
            return "wipe"
        case "grow":
        case "center":
            return "zoom"
        case "outer":
            return "zoomOut"
        case "any":
            return "zoom"
        default:
            return effectiveRaw
        }
    }

    function _resolvedTransitionDirection(): string {
        if (["left", "right", "top", "bottom"].includes(transitionType))
            return transitionType
        return transitionDirection
    }

    function _lerp(from: real, to: real, progress: real): real {
        return from + ((to - from) * progress)
    }

    function _isVerticalDirection(): bool {
        const direction = _resolvedTransitionDirection()
        return direction === "top" || direction === "bottom"
    }

    function _directionSign(): real {
        const direction = _resolvedTransitionDirection()
        return direction === "right" || direction === "bottom" ? 1 : -1
    }

    function _travelDistance(): real {
        return _isVerticalDirection() ? root.height : root.width
    }

    function _transitionWidth(): real {
        return Math.max(1, root._transitioning ? root._transitionWidthSnapshot : root.width)
    }

    function _transitionHeight(): real {
        return Math.max(1, root._transitioning ? root._transitionHeightSnapshot : root.height)
    }

    function _slotRenderWidth(slotIndex: int): real {
        if (_transitioning && internal.transitionFromIndex === slotIndex)
            return _transitionWidth()
        return root.width
    }

    function _slotRenderHeight(slotIndex: int): real {
        if (_transitioning && internal.transitionFromIndex === slotIndex)
            return _transitionHeight()
        return root.height
    }

    function _slotSourceSize(slotIndex: int): size {
        if (_transitioning && internal.transitionFromIndex === slotIndex)
            return _transitionSourceSizeSnapshot
        return root.sourceSize
    }

    QtObject {
        id: transitionState
        property real progress: 0
    }

    NumberAnimation {
        id: transitionAnim
        target: transitionState
        property: "progress"
        from: 0
        to: 1
        duration: root._activeShader === "wallfx"
            ? Math.max(root.transitionDuration, Appearance.calcEffectiveDuration(root._wallfxMode > 0.5 ? 1450 : 1300))
            : root.transitionDuration
        easing.type: root._activeShader === "wallfx" ? Easing.Linear : Easing.BezierSpline
        easing.bezierCurve: root.transitionProgressCurve
        onFinished: root._onTransitionEnd()
    }

    QtObject {
        id: internal
        property int activeIndex: 0
        property int transitionFromIndex: -1
        property int transitionToIndex: -1
        property string displayedSource: ""
        property string pendingSource: ""
        property string loadingSource: ""

        function slotImage(slotIndex: int): Item {
            return slotIndex === 0 ? img0 : img1
        }

        function activeImage(): Item {
            return slotImage(activeIndex)
        }

        function inactiveImage(): Item {
            return slotImage(activeIndex === 0 ? 1 : 0)
        }

        function resetTransition(): void {
            transitionAnim.stop()
            transitionDeadline.stop()
            root._cancelShaderTexturePrime()
            transitionState.progress = 0
            transitionFromIndex = -1
            transitionToIndex = -1
            root._transitionWidthSnapshot = 0
            root._transitionHeightSnapshot = 0
            root._transitionSourceSizeSnapshot = Qt.size(0, 0)
        }

        function switchTo(newSource: string): void {
            if (newSource === "") {
                resetTransition()
                root._transitioning = false
                img0.source = ""
                img1.source = ""
                displayedSource = ""
                pendingSource = ""
                loadingSource = ""
                activeIndex = 0
                return
            }

            if (String(root.transitionType ?? "") === "random") {
                const pool = ["alisMelt", "wipe", "wave", "slide", "grow", "center", "outer", "any", "blurFade"]
                const filtered = pool.filter(item => item !== root._randomPickedType)
                root._randomPickedType = filtered[Math.floor(Math.random() * filtered.length)]
            }
            if (root._activeConfiguredType === "any") {
                root._shaderOrigin = Qt.vector2d(0.15 + Math.random() * 0.7, 0.15 + Math.random() * 0.7)
            } else {
                root._shaderOrigin = Qt.vector2d(0.5, 0.5)
            }
            pendingSource = newSource

            // A newer selection can arrive during a frame lease, before
            // _transitioning becomes true. Cancel the old lease so the latest
            // Ready image is loaded rather than leaving the queue stranded.
            if (root._shaderTexturePrimePending && newSource !== root._shaderTexturePrimeSource)
                root._cancelShaderTexturePrime()

            // Always decode into the spare slot, including reduced motion.
            // A failed selection must not replace the last successfully shown
            // image or publish a source which has never reached Image.Ready.
            if (!root._canTransition && root._transitioning) {
                root._onTransitionEnd()
                return
            }

            if (newSource === displayedSource && !root._transitioning) {
                pendingSource = ""
                loadingSource = ""
                root._cancelShaderTexturePrime()
                inactiveImage().source = ""
                return
            }

            if (root._transitioning) {
                // Keep the current animation intact and coalesce rapid source
                // changes into the latest pending wallpaper.
                return
            }

            loadPending()
        }

        function loadPending(): void {
            if (root._transitioning)
                return

            if (pendingSource === "" || pendingSource === displayedSource) {
                pendingSource = ""
                loadingSource = ""
                return
            }

            const inactive = inactiveImage()
            if (root.isWallfxTransitionType(root.transitionType))
                root._startWallfxResolveForSource(pendingSource)
            // Keep source identity normalized for the same url-vs-string reason as
            // the shader prime guard above. Do not simplify this to `===` on the
            // raw QML url object.
            if (String(inactive.source) === pendingSource && inactive.status === Image.Ready) {
                loadingSource = ""
                root._primeShaderTexturesForPending()
                return
            }

            loadingSource = pendingSource
            inactive.source = pendingSource
        }

        function handleReady(slotIndex: int, loadedSource: string): void {
            if (slotIndex === activeIndex && !root._transitioning) {
                if (loadedSource !== "") displayedSource = loadedSource
                return
            }
            if (loadedSource === "" || loadedSource !== pendingSource)
                return

            const inactiveIndex = activeIndex === 0 ? 1 : 0
            if (slotIndex !== inactiveIndex || root._transitioning)
                return

            loadingSource = ""
            root._primeShaderTexturesForPending()
        }

        function handleError(slotIndex: int, failedSource: string): void {
            const inactiveIndex = activeIndex === 0 ? 1 : 0
            if (slotIndex !== inactiveIndex)
                return

            if (failedSource !== pendingSource && failedSource !== loadingSource)
                return

            loadingSource = ""
            pendingSource = ""
            root._cancelShaderTexturePrime()
        }

        function performSwitch(skipShader = false): void {
            if (pendingSource === "" || pendingSource === displayedSource) {
                pendingSource = ""
                loadingSource = ""
                return
            }

            const incoming = inactiveImage()
            if (String(incoming.source) !== pendingSource || incoming.status !== Image.Ready)
                return

            if (!root._canTransition || !root.visible || !root.Window.window?.visible
                    || displayedSource === "" || activeImage().status !== Image.Ready) {
                transitionToIndex = activeIndex === 0 ? 1 : 0
                root._onTransitionEnd(false)
                return
            }

            if (skipShader || !root.shaderTransitionRequested)
                root._activeShader = ""
            else if (root._activeShader === "")
                root._activeShader = root._resolvedShaderName()
            root._transitioning = true
            root._transitionWidthSnapshot = Math.max(1, root.width)
            root._transitionHeightSnapshot = Math.max(1, root.height)
            root._transitionSourceSizeSnapshot = Qt.size(
                Math.max(0, Number(root.sourceSize.width) || 0),
                Math.max(0, Number(root.sourceSize.height) || 0)
            )
            transitionStarted()
            transitionFromIndex = activeIndex
            transitionToIndex = activeIndex === 0 ? 1 : 0
            transitionState.progress = 0
            transitionDeadline.interval = Math.max(1500, transitionAnim.duration + 600)
            transitionDeadline.restart()
            if (root._activeShader === "")
                transitionAnim.restart()
            else if (shaderTransition.status === ShaderEffect.Error)
                root._handleShaderCompileError()
            else {
                if (shaderTransition.status === ShaderEffect.Compiled || root._shaderStatusAcceptable())
                    shaderTransition.shaderReady = true
                // Compilation is NOT proof of a presented shader frame.
                // Keep the old Ready image visible until frameSwapped.
                Qt.callLater(root._requestShaderPresentationFrame)
            }
        }
    }

    function _onTransitionEnd(notify = true): void {
        transitionAnim.stop()
        transitionDeadline.stop()
        const incoming = internal.transitionToIndex >= 0
            ? internal.slotImage(internal.transitionToIndex) : null
        if (incoming?.status === Image.Ready)
            internal.activeIndex = internal.transitionToIndex
        _transitioning = false
        transitionState.progress = 0
        internal.displayedSource = internal.activeImage().source
        internal.loadingSource = ""
        if (internal.pendingSource === internal.displayedSource)
            internal.pendingSource = ""
        internal.transitionFromIndex = -1
        internal.transitionToIndex = -1

        // Release the old wallpaper texture from the inactive slot.
        // Without this, every wallpaper ever displayed stays in Qt's
        // QPixmapCache because cache:true retains decoded pixmaps by URL.
        // Only clear when there's no pending source that needs the slot.
        if (internal.pendingSource === "" || internal.pendingSource === internal.displayedSource) {
            internal.inactiveImage().source = ""
            root._resetWallfxState(true)
        }

        _activeShader = ""
        if (notify) transitionFinished()
        if (internal.pendingSource !== "" && internal.pendingSource !== internal.displayedSource)
            internal.loadPending()
    }

    onSourceChanged: internal.switchTo(source)
    on_CanTransitionChanged: {
        if (!root._canTransition) {
            if (root._transitioning) root._onTransitionEnd()
            else if (root._shaderTexturePrimePending) root._finishShaderWaitWithoutShader()
        }
    }
    onVisibleChanged: {
        if (!visible) {
            if (root._transitioning) root._onTransitionEnd()
            else if (root._shaderTexturePrimePending) root._finishShaderWaitWithoutShader()
        }
    }

    // A running animation can also stop receiving presentation updates. Only
    // this in-flight switch owns a deadline; there is no idle polling.
    Timer {
        id: transitionDeadline
        repeat: false
        onTriggered: {
            console.warn("[WallpaperCrossfader] Transition timed out; applying the ready image")
            root._onTransitionEnd()
        }
    }

    // No idle polling. A failed render/compile handoff must not pin the old
    // wallpaper forever, even if the backend never emits ShaderEffect.Error.
    Timer {
        interval: 1500
        running: root._shaderTexturePrimePending
            || (root._shaderRequestedActive && !transitionAnim.running)
        onTriggered: root._finishShaderWaitWithoutShader()
    }

    // Drive the static scene only while the shader handoff is pending. This
    // timer stops as soon as frameSwapped confirms the texture snapshots and
    // the shader is presented; it does not poll while Liquid is animating or
    // while the wallpaper is idle. The 1500ms deadline above bounds failures.
    Timer {
        interval: 32
        repeat: true
        running: root._shaderTexturePrimePending
            || (root._shaderRequestedActive && !shaderTransition.shaderPresented
                && !transitionAnim.running)
        onTriggered: {
            if (root._shaderTexturePrimePending)
                root._requestShaderPrimeFrame()
            else
                root._requestShaderPresentationFrame()
        }
    }

    Connections {
        target: root.Window.window
        enabled: root._shaderTexturePrimePending || root._transitioning

        function onVisibleChanged(): void {
            if (!root.Window.window.visible) {
                if (root._transitioning) root._onTransitionEnd()
                else root._finishShaderWaitWithoutShader()
            }
        }

        function onFrameSwapped(): void {
            root._shaderFrameSwapCount++
            if ((root._shaderRequestedActive || root._shaderTexturePrimePending)
                    && shaderTransition.status === ShaderEffect.Error) {
                root._handleShaderCompileError()
                return
            }
            // First render with the shader at near-zero opacity; only then
            // reveal it and start progress. A compiler callback alone can
            // precede a usable texture on Qt/Wayland.
            if (root._shaderRequestedActive && shaderTransition.shaderReady
                    && !shaderTransition.shaderPresented
                    && root._shaderStatusAcceptable()) {
                shaderTransition.shaderPresented = true
                Qt.callLater(root._startShaderTransitionIfReady)
            }
            if (!root._shaderTexturePrimePending)
                return

            const pending = String(internal.pendingSource ?? "")
            const inactive = internal.inactiveImage()
            if (pending === "" || pending !== root._shaderTexturePrimeSource
                    || String(inactive.source) !== pending || inactive.status !== Image.Ready
                    || root._transitioning) {
                root._cancelShaderTexturePrime()
                return
            }

            if (!root._shaderStatusAcceptable()) {
                Qt.callLater(root._requestShaderPrimeFrame)
                return
            }

            root._shaderTexturePrimeSwaps++
            if (root._shaderTexturePrimeSwaps < 2) {
                // A static background has no animation to request another
                // frame. Explicitly present the second texture snapshot.
                Qt.callLater(root._requestShaderPrimeFrame)
                return
            }

            root._shaderTexturePrimeSource = ""
            root._shaderTexturePrimeSwaps = 0
            // Enter transitioning state before clearing the prime flag so
            // shaderTransition.visible does not drop between prime and present.
            internal.performSwitch()
            root._shaderTexturePrimePending = false
        }
    }

    clip: true

    function _transitionDirection(): int {
        return _directionSign()
    }

    function _slotVisible(slotIndex: int): bool {
        if (_shaderTexturePrimePending || _shaderRequestedActive)
            return internal.slotImage(slotIndex).source !== ""
        if (_transitioning)
            return internal.transitionFromIndex === slotIndex || internal.transitionToIndex === slotIndex
        return internal.activeIndex === slotIndex && internal.slotImage(slotIndex).source !== ""
    }

    function _slotOpacity(slotIndex: int): real {
        if (_shaderTexturePrimePending || _shaderRequestedActive)
            return 1

        if (!_transitioning)
            return internal.activeIndex === slotIndex ? 1 : 0

        if (_shaderRenderActive)
            return internal.transitionFromIndex === slotIndex
                || internal.transitionToIndex === slotIndex ? 1 : 0

        const progress = _clamp01(transitionState.progress)
        const isFrom = internal.transitionFromIndex === slotIndex
        const isTo = internal.transitionToIndex === slotIndex

        switch (_effectiveType) {
        case "slide":
        case "push":
            return (isFrom || isTo) ? 1 : 0
        case "wipe":
            return isFrom ? _lerp(1, 0.86, progress) : isTo ? _lerp(0.74, 1, progress) : 0
        case "zoom":
        case "zoomOut":
            return isFrom ? (1 - progress) : isTo ? progress : 0
        case "blurFade":
            return isFrom ? (1 - progress) : isTo ? _clamp01((progress - 0.08) / 0.92) : 0
        case "fadeThrough": {
            const outProgress = _clamp01(progress / 0.4)
            const inProgress = progress <= 0.5 ? 0 : _clamp01((progress - 0.5) / 0.5)
            return isFrom ? (1 - outProgress) : isTo ? inProgress : 0
        }
        default:
            return isFrom ? (1 - progress) : isTo ? progress : 0
        }
    }

    function _slotX(slotIndex: int): real {
        if (!_transitioning)
            return 0
        if (_shaderRenderActive)
            return 0

        const progress = _clamp01(transitionState.progress)
        const travelWidth = _transitionWidth()
        const vertical = _isVerticalDirection()
        const direction = _transitionDirection()
        const isFrom = internal.transitionFromIndex === slotIndex
        const isTo = internal.transitionToIndex === slotIndex

        if (vertical)
            return 0

        switch (_effectiveType) {
        case "slide":
            if (isFrom)
                return -direction * travelWidth * _slideExitDistance * progress
            if (isTo)
                return direction * travelWidth * (1 - progress)
            return 0
        case "push":
            if (isFrom)
                return -direction * travelWidth * _pushDistance * progress
            if (isTo)
                return direction * travelWidth * _pushDistance * (1 - progress)
            return 0
        case "wipe":
            if (isFrom)
                return -direction * travelWidth * _wipeOutgoingParallax * progress
            if (isTo)
                return direction * travelWidth * _wipeIncomingParallax * (1 - progress)
            return 0
        default:
            return 0
        }
    }

    function _slotY(slotIndex: int): real {
        if (!_transitioning)
            return 0
        if (_shaderRenderActive)
            return 0

        const progress = _clamp01(transitionState.progress)
        const travelHeight = _transitionHeight()
        const vertical = _isVerticalDirection()
        const direction = _transitionDirection()
        const isFrom = internal.transitionFromIndex === slotIndex
        const isTo = internal.transitionToIndex === slotIndex

        if (!vertical)
            return 0

        switch (_effectiveType) {
        case "slide":
            if (isFrom)
                return -direction * travelHeight * _slideExitDistance * progress
            if (isTo)
                return direction * travelHeight * (1 - progress)
            return 0
        case "push":
            if (isFrom)
                return -direction * travelHeight * _pushDistance * progress
            if (isTo)
                return direction * travelHeight * _pushDistance * (1 - progress)
            return 0
        case "wipe":
            if (isFrom)
                return -direction * travelHeight * _wipeOutgoingParallax * progress
            if (isTo)
                return direction * travelHeight * _wipeIncomingParallax * (1 - progress)
            return 0
        default:
            return 0
        }
    }

    function _slotZ(slotIndex: int): real {
        if (_shaderRequestedActive)
            return internal.transitionFromIndex === slotIndex ? 2 : 1
        if (_transitioning)
            return internal.transitionToIndex === slotIndex ? 2 : internal.transitionFromIndex === slotIndex ? 1 : 0
        return internal.activeIndex === slotIndex ? 1 : 0
    }

    function _slotScale(slotIndex: int): real {
        if (_shaderTexturePrimePending || _shaderRequestedActive)
            return 1

        if (!_transitioning) {
            if (_effectiveType === "zoom")
                return internal.activeIndex === slotIndex ? 1 : 0.86
            if (_effectiveType === "zoomOut")
                return internal.activeIndex === slotIndex ? 1 : _zoomEnterFrom
            return 1
        }

        if (_shaderRenderActive)
            return 1

        const progress = _clamp01(transitionState.progress)
        const isFrom = internal.transitionFromIndex === slotIndex
        const isTo = internal.transitionToIndex === slotIndex

        switch (_effectiveType) {
        case "crossfade":
            if (isFrom)
                return _lerp(1, _crossfadeOutgoingScale, progress)
            if (isTo)
                return _lerp(_crossfadeIncomingScale, 1, progress)
            return 1
        case "wipe":
            if (isFrom)
                return _lerp(1, 0.975, progress)
            if (isTo)
                return _lerp(1.04, 1, progress)
            return 1
        case "zoom":
            if (isFrom)
                return _lerp(1, 1.08, progress)
            if (isTo)
                return _lerp(0.86, 1, progress)
            return 1
        case "zoomOut":
            if (isFrom)
                return _lerp(1, _zoomExitTo, progress)
            if (isTo)
                return _lerp(_zoomEnterFrom, 1, progress)
            return 1
        case "blurFade":
            if (isFrom)
                return _lerp(1, _blurFadeOutgoingScale, progress)
            if (isTo)
                return _lerp(_blurFadeIncomingScale, 1, progress)
            return 1
        case "fadeThrough": {
            const outProgress = _clamp01(progress / 0.4)
            const inProgress = progress <= 0.5 ? 0 : _clamp01((progress - 0.5) / 0.5)
            if (isFrom)
                return _lerp(1, 0.96, outProgress)
            if (isTo)
                return _lerp(0.92, 1, inProgress)
            return 1
        }
        default:
            return 1
        }
    }

    function _slotBlur(slotIndex: int): real {
        if (!_transitioning || _effectiveType !== "blurFade")
            return 0
        if (internal.transitionFromIndex !== slotIndex)
            return 0
        return _blurFadeMax * _clamp01(transitionState.progress)
    }

    function _slotClipEnabled(slotIndex: int): bool {
        return _transitioning && _effectiveType === "wipe" && internal.transitionToIndex === slotIndex
    }

    function _slotWrapperX(slotIndex: int): real {
        if (!_slotClipEnabled(slotIndex) || _isVerticalDirection())
            return 0

        const progress = _clamp01(transitionState.progress)
        const width = _transitionWidth() * progress
        return _resolvedTransitionDirection() === "right" ? _transitionWidth() - width : 0
    }

    function _slotWrapperY(slotIndex: int): real {
        if (!_slotClipEnabled(slotIndex) || !_isVerticalDirection())
            return 0

        const progress = _clamp01(transitionState.progress)
        const height = _transitionHeight() * progress
        return _resolvedTransitionDirection() === "bottom" ? _transitionHeight() - height : 0
    }

    function _slotWrapperWidth(slotIndex: int): real {
        if (!_slotClipEnabled(slotIndex) || _isVerticalDirection())
            return _slotRenderWidth(slotIndex)
        return Math.max(1, _transitionWidth() * _clamp01(transitionState.progress))
    }

    function _slotWrapperHeight(slotIndex: int): real {
        if (!_slotClipEnabled(slotIndex) || !_isVerticalDirection())
            return _slotRenderHeight(slotIndex)
        return Math.max(1, _transitionHeight() * _clamp01(transitionState.progress))
    }

    Item {
        id: slot0
        x: root._slotWrapperX(0)
        y: root._slotWrapperY(0)
        width: root._slotWrapperWidth(0)
        height: root._slotWrapperHeight(0)
        clip: root._slotClipEnabled(0)
        visible: root._slotVisible(0)
        opacity: root._shaderRenderActive ? 0 : 1
        z: root._slotZ(0)

        Image {
            id: img0
            x: root._slotX(0)
            y: root._slotY(0)
            width: root._slotRenderWidth(0)
            height: root._slotRenderHeight(0)
            fillMode: root.fillMode
            sourceSize: root._slotSourceSize(0)
            asynchronous: true
            cache: false
            mipmap: false
            smooth: true
            opacity: root._slotOpacity(0)
            scale: root._slotScale(0)
            transformOrigin: Item.Center

            onStatusChanged: {
                if (status === Image.Ready)
                    internal.handleReady(0, source)
                else if (status === Image.Error)
                    internal.handleError(0, source)
            }

            layer.enabled: root._canTransition && Appearance.effectsEnabled
                           && root._effectiveType === "blurFade"
                           && root._transitioning
                           && internal.transitionFromIndex === 0
            layer.effect: MultiEffect {
                blurEnabled: true
                blur: root._slotBlur(0)
                blurMax: 64
            }
        }
    }

    Item {
        id: slot1
        x: root._slotWrapperX(1)
        y: root._slotWrapperY(1)
        width: root._slotWrapperWidth(1)
        height: root._slotWrapperHeight(1)
        clip: root._slotClipEnabled(1)
        visible: root._slotVisible(1)
        opacity: root._shaderRenderActive ? 0 : 1
        z: root._slotZ(1)

        Image {
            id: img1
            x: root._slotX(1)
            y: root._slotY(1)
            width: root._slotRenderWidth(1)
            height: root._slotRenderHeight(1)
            fillMode: root.fillMode
            sourceSize: root._slotSourceSize(1)
            asynchronous: true
            cache: false
            mipmap: false
            smooth: true
            opacity: root._slotOpacity(1)
            scale: root._slotScale(1)
            transformOrigin: Item.Center

            onStatusChanged: {
                if (status === Image.Ready)
                    internal.handleReady(1, source)
                else if (status === Image.Error)
                    internal.handleError(1, source)
            }

            layer.enabled: root._canTransition && Appearance.effectsEnabled
                           && root._effectiveType === "blurFade"
                           && root._transitioning
                           && internal.transitionFromIndex === 1
            layer.effect: MultiEffect {
                blurEnabled: true
                blur: root._slotBlur(1)
                blurMax: 64
            }
        }
    }

    // ShaderEffect samples Image texture providers without applying Image.fillMode.
    // Render each slot first so shader transitions receive the exact same
    // aspect-correct crop/fit pixels that the user sees before and after them.
    property bool _shaderTexturesWarm: false
    readonly property bool _shaderTexturesActive: root._shaderTexturePrimePending || root._shaderRequestedActive
    on_ShaderTexturesActiveChanged: {
        if (root._shaderTexturesActive) {
            shaderTextureReleaseTimer.stop()
            root._shaderTexturesWarm = true
        } else if (root._shaderTexturesWarm) {
            shaderTextureReleaseTimer.restart()
        }
    }
    readonly property bool _shaderTexturesNeeded: root._shaderTexturesActive
        || (root._shaderTexturesWarm && root.shaderTransitionRequested && root._canTransition && root.visible)

    Timer {
        id: shaderTextureReleaseTimer
        interval: 2500
        repeat: false
        onTriggered: root._shaderTexturesWarm = false
    }

    function _hideShaderSlotSource(slotIndex: int): bool {
        if (_shaderRenderActive)
            return true
        if (_shaderTexturePrimePending)
            return slotIndex !== internal.activeIndex
        if (_shaderRequestedActive)
            return slotIndex !== internal.transitionFromIndex
        return false
    }

    ShaderEffectSource {
        id: shaderSlot0Texture
        anchors.fill: parent
        visible: false
        hideSource: root._hideShaderSlotSource(0)
        live: root._shaderTexturePrimePending
            || (root._shaderRequestedActive && !shaderTransition.shaderPresented)
        sourceItem: root._shaderTexturesNeeded ? img0 : null
    }

    ShaderEffectSource {
        id: shaderSlot1Texture
        anchors.fill: parent
        visible: false
        hideSource: root._hideShaderSlotSource(1)
        live: root._shaderTexturePrimePending
            || (root._shaderRequestedActive && !shaderTransition.shaderPresented)
        sourceItem: root._shaderTexturesNeeded ? img1 : null
    }


    Image {
        id: wallfxFieldImg
        visible: false
        cache: false
        asynchronous: true
        mipmap: false
        smooth: root._wallfxMode > 0.5
        onStatusChanged: root._onWallfxMapStatusChanged()
    }

    Image {
        id: wallfxLineImg
        visible: false
        cache: false
        asynchronous: true
        mipmap: false
        smooth: false
        onStatusChanged: root._onWallfxMapStatusChanged()
    }

    Process {
        id: wallfxResolveProc
        property string targetSource: ""
        stdout: StdioCollector {
            onStreamFinished: {
                if (wallfxResolveProc.targetSource !== root._wallfxTargetSource)
                    return
                root._wallfxResolvePending = false
                try {
                    const info = JSON.parse((text ?? "").trim() || "{}")
                    if (root._applyWallfxInfo(info)) {
                        Wallpapers.cacheWallfxResolve(wallfxResolveProc.targetSource, info)
                        if (root._wallfxMapsReady())
                            root._onWallfxMapStatusChanged()
                        return
                    }
                } catch (e) {}
                root._wallfxResolvedEligible = false
                const pending = String(internal.pendingSource ?? "")
                const inactive = internal.inactiveImage()
                if (!root._transitioning && pending !== "" && String(inactive.source) === pending && inactive.status === Image.Ready)
                    root._primeShaderTexturesForPending()
            }
        }
        onExited: (exitCode) => {
            if (exitCode !== 0 && wallfxResolveProc.targetSource === root._wallfxTargetSource && root._wallfxResolvePending) {
                root._wallfxResolvePending = false
                root._wallfxResolvedEligible = false
                const pending = String(internal.pendingSource ?? "")
                const inactive = internal.inactiveImage()
                if (!root._transitioning && pending !== "" && String(inactive.source) === pending && inactive.status === Image.Ready)
                    root._primeShaderTexturesForPending()
            }
        }
    }

    ShaderEffect {
        id: shaderTransition
        anchors.fill: parent
        z: (root._shaderTexturePrimePending || root._shaderRequestedActive) ? 20 : -1
        visible: root._shaderTexturePrimePending || root._shaderRequestedActive
        opacity: root._shaderTexturePrimePending || (root._shaderRequestedActive && !shaderPresented)
            ? 0.001 : (shaderPresented ? 1 : 0)
        property bool shaderReady: false
        property bool shaderPresented: false

        property int samplerFromIndex: internal.transitionFromIndex >= 0
            ? internal.transitionFromIndex : internal.activeIndex
        property int samplerToIndex: internal.transitionToIndex >= 0
            ? internal.transitionToIndex : (internal.activeIndex === 0 ? 1 : 0)
        property var fromImage: samplerFromIndex === 0 ? shaderSlot0Texture : shaderSlot1Texture
        property var toImage: samplerToIndex === 0 ? shaderSlot0Texture : shaderSlot1Texture
        // Qt's default fragment shader is active while no transition QSB is
        // selected and expects a sampler named `source`. Keep it bound to the
        // outgoing image so the idle ShaderEffect is valid too; transition QSBs
        // use their own fromImage/toImage or source1/source2 samplers.
        property var source: fromImage
        property var source1: fromImage
        property var source2: toImage
        property var fieldTex: root._activeShader === "wallfx" && wallfxFieldImg.status === Image.Ready ? wallfxFieldImg : shaderSlot0Texture
        property var lineTex: root._activeShader === "wallfx" && wallfxLineImg.status === Image.Ready ? wallfxLineImg : shaderSlot0Texture
        property real wallfxMode: root._wallfxMode
        property real sw: Math.max(1, width)
        property real sh: Math.max(1, height)
        property real fw: Math.max(1, wallfxFieldImg.implicitWidth || 480)
        property real fh: Math.max(1, wallfxFieldImg.implicitHeight || 270)
        property real lw: Math.max(1, wallfxLineImg.implicitWidth || 480)
        property real lh: Math.max(1, wallfxLineImg.implicitHeight || 270)
        property real wallfxGlow: root._wallfxGlow
        property real wallfxLineW: root._wallfxLineW
        property real wallfxSdRange: root._wallfxSdRange
        property real wallfxSeed: root._wallfxSeed
        property vector4d mapCrop: root._wallfxMapCrop
        property color wallfxEmber: root._wallfxEmber
        property color wallfxInk: root._wallfxInk
        // The Liquid front is the same material as the Abyss Panel shader:
        // the source of these values is precisely AbyssField's surface,
        // raised, rim, shadow and glow, not a second accent-colored palette.
        // Surface opacity, quality/effects policy and live theme follow
        // AbyssStyle automatically without adding any texture captures.
        property color liquidSurface: AbyssStyle.surface
        property color liquidRaised: AbyssStyle.surfaceRaised
        property color liquidRim: AbyssStyle.specular
        property color liquidShadow: AbyssStyle.shadow
        property color liquidGlow: AbyssStyle.glow
        property real liquidHighlightStrength: AbyssStyle.highlightStrength
        property real liquidMotionIntensity: AbyssStyle.motionIntensity
        property real progress: root._clamp01(transitionState.progress)
        property real time: root._shaderRenderActive ? progress * (root.transitionDuration / 1000) : 0
        property real aspectX: width / Math.max(1, height)
        property real aspectY: 1
        property vector2d aspectRatio: Qt.vector2d(aspectX, aspectY)
        property vector2d origin: root._shaderOrigin
        property real transitionMode: root._geometricTransitionMode(root._effectiveGeometricType)
        property real transitionAngle: root._geometricTransitionAngleRad()

        fragmentShader: root._activeShader !== ""
            ? Qt.resolvedUrl("wallpaperTransitions/" + root._activeShader + ".frag.qsb")
            : ""

        onFragmentShaderChanged: {
            shaderReady = false
            shaderPresented = false
            if (fragmentShader === "")
                return
            Qt.callLater(() => {
                if (status === ShaderEffect.Error) {
                    if (root._shaderRequestedActive || root._shaderTexturePrimePending)
                        root._handleShaderCompileError()
                } else if (status === ShaderEffect.Compiled || root._shaderStatusAcceptable()) {
                    shaderReady = true
                    if (root._shaderRequestedActive)
                        root._requestShaderPresentationFrame()
                }
            })
        }
        onStatusChanged: {
            if (!root._shaderRequestedActive && !root._shaderTexturePrimePending)
                return
            if (status === ShaderEffect.Compiled) {
                shaderReady = true
                if (root._shaderRequestedActive)
                    Qt.callLater(root._requestShaderPresentationFrame)
            } else if (status === ShaderEffect.Error) {
                root._handleShaderCompileError()
            }
        }
        onVisibleChanged: {
            if (!visible) {
                shaderReady = false
                shaderPresented = false
                return
            }
            // The slot textures were captured before performSwitch(). Reusing an
            // already-compiled QSB can therefore present immediately without a
            // second render handoff.
            if (root._shaderRequestedActive && fragmentShader !== ""
                    && (status === ShaderEffect.Compiled || root._shaderStatusAcceptable())) {
                shaderReady = true
                Qt.callLater(root._requestShaderPresentationFrame)
            }
        }
    }

    Component.onCompleted: {
        // Construction can assign source before this handler, starting a load
        // into the inactive slot. Initial presentation is immediate: discard
        // that pending transition as well as its prime/compile wait.
        internal.resetTransition()
        root._transitioning = false
        internal.activeIndex = 0
        internal.pendingSource = ""
        internal.loadingSource = ""
        img1.source = ""
        img0.source = root.source
        internal.displayedSource = img0.status === Image.Ready ? root.source : ""
    }
}
