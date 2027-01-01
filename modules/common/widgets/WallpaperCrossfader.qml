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
    property var incomingEffects: null
    property bool enableAnimatedMedia: false
    property var resolveExternalMediaItem: null
    property var isExternalMediaReady: null
    property var externalMediaSizeFor: null

    readonly property bool _fadeOnlyPowerProfile: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
        ? Boolean(AbyssRenderPolicy.wallpaperFadeOnly ?? AbyssRenderPolicy.powerSaver ?? false)
        : false
    // Transition config — read from Config with sensible defaults
    property int transitionBaseDuration: Config.options?.background?.transition?.duration ?? 800
    property int transitionDuration: root._fadeOnlyPowerProfile
        ? Math.min(280, Appearance.calcEffectiveDuration(transitionBaseDuration))
        : Appearance.calcEffectiveDuration(transitionBaseDuration)
    property string transitionType: Config.options?.background?.transition?.type ?? "alisMelt"
    property string transitionDirection: Config.options?.background?.transition?.direction ?? "right"
    property bool enableTransitions: Config.options?.background?.transition?.enable ?? true
    readonly property list<real> _defaultBezier: [0.54, 0.0, 0.34, 0.99]
    readonly property var _configuredBezier: Config.options?.background?.transition?.bezier ?? _defaultBezier
    readonly property list<real> _effectiveBezier: _normalizeBezier(_configuredBezier)
    readonly property list<real> transitionBezierCurve: [_effectiveBezier[0], _effectiveBezier[1], _effectiveBezier[2], _effectiveBezier[3], 1, 1]
    readonly property list<real> transitionMoveCurve: _positionCurveFor(_effectiveType)
    readonly property int transitionMoveEasingType: Easing.BezierSpline

    // Animated-media slot tracking (active only when enableAnimatedMedia === true)
    property int _externalProxyRevision: 0
    property string _slot0Source: ""
    property string _slot1Source: ""
    property string _slot0Kind: "image"
    property string _slot1Kind: "image"

    readonly property bool activeSlotIsAnimated: root._slotIsAnimated(internal.activeIndex)
    readonly property bool showingExternalMedia: root.enableAnimatedMedia
        && root.activeSlotIsAnimated
        && !root._transitioning
        && !root._shaderTexturePrimePending
        && internal.pendingSource === ""
        && internal.loadingSource === ""
    readonly property bool holdIncomingVideoFrameZero: root.enableAnimatedMedia
        && root._activeShader === "wallfx"
        && root._wallfxMode > 0.5
        && (root._shaderTexturePrimePending
            || (root._transitioning && transitionState.progress < 0.26))
    readonly property string retainedVideoSource: {
        if (!root.enableAnimatedMedia)
            return ""
        const pending = internal.pendingSource
        if (pending !== "" && root._mediaKindFor(pending) === "video")
            return pending
        const toIdx = internal.transitionToIndex
        if (toIdx >= 0 && root._slotKind(toIdx) === "video")
            return root._slotLogicalSource(toIdx)
        if (root._slotKind(internal.activeIndex) === "video")
            return root._slotLogicalSource(internal.activeIndex)
        const fromIdx = internal.transitionFromIndex
        if (fromIdx >= 0 && root._slotKind(fromIdx) === "video")
            return root._slotLogicalSource(fromIdx)
        return ""
    }
    readonly property string retainedGifSource: {
        if (!root.enableAnimatedMedia)
            return ""
        const activeIsGif = root._slotKind(internal.activeIndex) === "gif"
        const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
        const inactiveIsGif = root._slotKind(inactiveIdx) === "gif"
        if (activeIsGif && inactiveIsGif)
            return root._slotLogicalSource(internal.activeIndex)
        if (activeIsGif)
            return root._slotLogicalSource(internal.activeIndex)
        if (inactiveIsGif)
            return root._slotLogicalSource(inactiveIdx)
        const pending = internal.pendingSource
        if (pending !== "" && root._mediaKindFor(pending) === "gif")
            return pending
        return ""
    }
    readonly property string secondaryGifSource: {
        if (!root.enableAnimatedMedia)
            return ""
        const activeIdx = internal.activeIndex
        const inactiveIdx = activeIdx === 0 ? 1 : 0
        if (root._slotKind(activeIdx) !== "gif" || root._slotKind(inactiveIdx) !== "gif")
            return ""
        const aSrc = root._slotLogicalSource(activeIdx)
        const bSrc = root._slotLogicalSource(inactiveIdx)
        if (!aSrc || !bSrc || root._sameSource(aSrc, bSrc))
            return ""
        return bSrc
    }

    // Read-only state — `ready` stays true during transitions so that
    // external consumers (blur layers, visibility guards) don't flicker.
    readonly property bool ready: root._slotIsReady(0) || root._slotIsReady(1)
    readonly property alias activeIndex: internal.activeIndex
    readonly property bool perSlotEffectsActive: root.incomingEffects !== null
        && (root._outgoingEffectsFrozen
            || root._transitioning
            || root._shaderTexturePrimePending
            || internal.pendingSource !== ""
            || internal.loadingSource !== ""
            || root._incomingPathMismatch)

    // Transition signals for external consumers (e.g. defer magick identify)
    signal transitionStarted()
    signal transitionFinished()
    signal externalMediaCommitted(string source)

    function _cleanSource(path): string {
        return FileUtils.trimFileProtocol(String(path ?? "")).trim()
    }

    function _sameSource(a, b): bool {
        const ca = root._cleanSource(a)
        const cb = root._cleanSource(b)
        return ca !== "" && ca === cb
    }

    function _mediaKindFor(path): string {
        if (!root.enableAnimatedMedia)
            return "image"
        const clean = root._cleanSource(path)
        if (!clean)
            return "image"
        if (WallpaperListener.isVideoPath(clean))
            return "video"
        if (WallpaperListener.isGifPath(clean))
            return "gif"
        return "image"
    }

    function _slotKind(slotIndex: int): string {
        return slotIndex === 0 ? root._slot0Kind : root._slot1Kind
    }

    function _slotIsAnimated(slotIndex: int): bool {
        const k = root._slotKind(slotIndex)
        return root.enableAnimatedMedia && (k === "video" || k === "gif")
    }

    function _slotLogicalSource(slotIndex: int): string {
        if (root._slotIsAnimated(slotIndex))
            return slotIndex === 0 ? root._slot0Source : root._slot1Source
        return String(internal.slotImage(slotIndex).source ?? "")
    }

    function _slotHasSource(slotIndex: int): bool {
        return root._slotIsAnimated(slotIndex)
            ? root._slotLogicalSource(slotIndex) !== ""
            : String(internal.slotImage(slotIndex).source) !== ""
    }

    function _setSlotMeta(slotIndex: int, src: string, kind: string): void {
        if (slotIndex === 0) {
            root._slot0Source = String(src ?? "")
            root._slot0Kind = kind || "image"
        } else {
            root._slot1Source = String(src ?? "")
            root._slot1Kind = kind || "image"
        }
        root._externalProxyRevision++
    }

    function _clearSlotMeta(slotIndex: int): void {
        root._setSlotMeta(slotIndex, "", "image")
    }

    function _slotIsReady(slotIndex: int): bool {
        if (root._slotIsAnimated(slotIndex)) {
            const src = root._slotLogicalSource(slotIndex)
            if (!src)
                return false
            return root.isExternalMediaReady ? Boolean(root.isExternalMediaReady(src)) : false
        }
        return internal.slotImage(slotIndex).status === Image.Ready
    }

    function _isSlotReadyFor(slotIndex: int, expectedSource: string): bool {
        const exp = String(expectedSource ?? "")
        if (!exp)
            return false
        if (root._slotIsAnimated(slotIndex))
            return root._sameSource(root._slotLogicalSource(slotIndex), exp) && root._slotIsReady(slotIndex)
        return String(internal.slotImage(slotIndex).source) === exp
            && internal.slotImage(slotIndex).status === Image.Ready
    }

    function _externalProxySourceItem(slotIndex: int): Item {
        void root._externalProxyRevision
        if (!root.enableAnimatedMedia || root.showingExternalMedia || !root._slotIsAnimated(slotIndex))
            return null
        if (!root.resolveExternalMediaItem)
            return null
        const src = root._slotLogicalSource(slotIndex)
        if (!src)
            return null
        return root.resolveExternalMediaItem(src) ?? null
    }

    function isIncomingSource(path: string): bool {
        const cand = String(path ?? "")
        if (!cand)
            return false
        if (internal.pendingSource !== "" && root._sameSource(cand, internal.pendingSource))
            return true
        if (internal.loadingSource !== "" && root._sameSource(cand, internal.loadingSource))
            return true
        if (internal.transitionToIndex >= 0 && root._sameSource(cand, root._slotLogicalSource(internal.transitionToIndex)))
            return true
        return false
    }

    property bool _destroyed: false
    property var _queuedExternalReady: []
    property var _queuedExternalError: []

    Timer {
        id: externalMediaFlushTimer
        interval: 0
        repeat: false
        onTriggered: {
            if (!root._destroyed)
                root._flushExternalMediaNotifications()
        }
    }

    Timer {
        id: deferredExternalPrimeTimer
        interval: 0
        repeat: false
        onTriggered: {
            if (!root._destroyed && !root._transitioning && internal.pendingSource !== "")
                root._primeShaderTexturesForPending()
        }
    }

    function _scheduleExternalMediaFlush(): void {
        if (root._destroyed)
            return
        if (!externalMediaFlushTimer.running)
            externalMediaFlushTimer.restart()
    }

    function _flushExternalMediaNotifications(): void {
        if (root._destroyed || !root.enableAnimatedMedia) {
            root._queuedExternalReady = []
            root._queuedExternalError = []
            return
        }
        const errs = root._queuedExternalError
        const readys = root._queuedExternalReady
        root._queuedExternalError = []
        root._queuedExternalReady = []

        for (let i = 0; i < errs.length; i++) {
            const cleanErr = errs[i]
            root._externalProxyRevision++
            const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
            if (root._slotIsAnimated(inactiveIdx) && root._sameSource(cleanErr, root._slotLogicalSource(inactiveIdx))) {
                externalMediaLoadTimeout.stop()
                internal.handleError(inactiveIdx, internal.pendingSource || root._slotLogicalSource(inactiveIdx))
            }
        }

        for (let i = 0; i < readys.length; i++) {
            const clean = readys[i]
            root._externalProxyRevision++
            if (!root._transitioning && internal.pendingSource !== "" && root._sameSource(clean, internal.pendingSource)) {
                const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
                if (root._slotIsAnimated(inactiveIdx) && root._sameSource(clean, root._slotLogicalSource(inactiveIdx))) {
                    externalMediaLoadTimeout.stop()
                    internal.handleReady(inactiveIdx, internal.pendingSource)
                    continue
                }
            }
            if (!root._transitioning && root._slotIsAnimated(internal.activeIndex)
                    && root._sameSource(clean, root._slotLogicalSource(internal.activeIndex))
                    && internal.displayedSource === "") {
                internal.displayedSource = root._slotLogicalSource(internal.activeIndex)
            }
        }
    }

    function notifyExternalMediaReady(path: string): void {
        if (!root.enableAnimatedMedia)
            return
        const clean = root._cleanSource(path)
        if (!clean)
            return
        const next = root._queuedExternalReady.slice()
        if (next.indexOf(clean) < 0)
            next.push(clean)
        root._queuedExternalReady = next
        root._scheduleExternalMediaFlush()
    }

    function notifyExternalMediaError(path: string): void {
        if (!root.enableAnimatedMedia)
            return
        const clean = root._cleanSource(path)
        if (!clean)
            return
        const next = root._queuedExternalError.slice()
        if (next.indexOf(clean) < 0)
            next.push(clean)
        root._queuedExternalError = next
        root._scheduleExternalMediaFlush()
    }

    function renderState(): var {
        return {source: root.source, displayedSource: internal.displayedSource, activeIndex: internal.activeIndex,
            pendingSource: internal.pendingSource, loadingSource: internal.loadingSource,
            transitioning: root._transitioning, primePending: root._shaderTexturePrimePending,
            primeSwaps: root._shaderTexturePrimeSwaps, shader: root._activeShader,
            shaderReady: shaderTransition.shaderReady, shaderPresented: shaderTransition.shaderPresented,
            slot0Status: img0.status, slot1Status: img1.status, visible: root.visible,
            slot0Kind: root._slot0Kind, slot1Kind: root._slot1Kind,
            showingExternalMedia: root.showingExternalMedia, activeSlotIsAnimated: root.activeSlotIsAnimated,
            windowVisible: root.Window.window?.visible ?? false, graphicsApi: root.GraphicsInfo.api,
            shaderStatus: shaderTransition.status, opacity: root.opacity,
            configuredTransition: root.transitionType, effectiveType: root._effectiveType,
            shaderRequested: root.shaderTransitionRequested, canTransition: root._canTransition,
            shaderFallbackCount: root._shaderFallbackCount, shaderSuccessCount: root._shaderSuccessCount,
            lastShaderFallback: root._lastShaderFallback,
            shaderPrimePulseCount: root._shaderPrimePulseCount,
            shaderFrameSwapCount: root._shaderFrameSwapCount,
            perSlotEffectsActive: root.perSlotEffectsActive}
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
        : String(transitionType ?? "alisMelt")
    readonly property string _effectiveGeometricType: _activeConfiguredType === "shaderRandom"
        ? _randomShaderPickedType
        : _activeConfiguredType
    readonly property bool shaderTransitionRequested: Quickshell.env("ALIS_DISABLE_LIQUID_SHADER") !== "1"
        && !root._fadeOnlyPowerProfile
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
    readonly property real _crossfadeIncomingScale: root._fadeOnlyPowerProfile ? 1.0 : 1.018
    readonly property real _crossfadeOutgoingScale: root._fadeOnlyPowerProfile ? 1.0 : 0.985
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
    property int _validShaderTextureSlot: -1
    property string _validShaderTextureSource: ""
    property size _slot0LatchedSourceSize: Qt.size(0, 0)
    property size _slot1LatchedSourceSize: Qt.size(0, 0)

    function _latchSlotSourceSize(slotIndex: int): void {
        const s = Qt.size(
            Math.max(0, Number(root.sourceSize.width) || 0),
            Math.max(0, Number(root.sourceSize.height) || 0)
        )
        if (slotIndex === 0)
            root._slot0LatchedSourceSize = s
        else
            root._slot1LatchedSourceSize = s
    }

    onSourceSizeChanged: {
        // Never force a re-decode of the already-displayed active wallpaper
        // solely because preview mode lowered root.sourceSize (except Tile mode,
        // where tileSourceSize updates once image header dimensions settle).
        if ((!Wallpapers.internalPreviewActive || root.fillMode === Image.Tile)
                && !root._transitioning && !root._shaderTexturePrimePending)
            root._latchSlotSourceSize(internal.activeIndex)
    }
    onWidthChanged: { root._validShaderTextureSlot = -1; root._validShaderTextureSource = "" }
    onHeightChanged: { root._validShaderTextureSlot = -1; root._validShaderTextureSource = "" }
    onFillModeChanged: { root._validShaderTextureSlot = -1; root._validShaderTextureSource = "" }

    // Per-slot latched color grading & flip state so outgoing wallpapers keep
    // their exact look across randomize-on-shuffle, async decode, shader
    // priming, and transitions without ever flashing original ungraded pixels.
    property bool _outgoingEffectsFrozen: false
    property string _frozenTargetSource: ""
    property var _slot0Effects: null
    property var _slot1Effects: null
    readonly property bool _incomingPathMismatch: root._isIncomingPathMismatch()

    function _isIncomingPathMismatch(): bool {
        if (root.incomingEffects === null)
            return false
        const inPath = root._cleanEffectsPath(root.incomingEffects.path)
        const dispPath = root._cleanEffectsPath(internal.displayedSource)
        return inPath.length > 0 && dispPath.length > 0 && inPath !== dispPath
    }

    function _cleanEffectsPath(path): string {
        return FileUtils.trimFileProtocol(String(path ?? "")).trim()
    }

    function _cloneEffects(eff): var {
        if (!eff || typeof eff !== "object")
            return null
        const clampNum = (v, lo, hi, fb) => {
            const n = Number(v)
            return Number.isFinite(n) ? Math.max(lo, Math.min(hi, n)) : fb
        }
        return {
            path: root._cleanEffectsPath(eff.path),
            brightness: clampNum(eff.brightness, -0.5, 0.5, 0.0),
            contrast: clampNum(eff.contrast, 0.5, 1.8, 1.0),
            saturation: clampNum(eff.saturation, 0.0, 2.0, 1.0),
            hue: clampNum(eff.hue, -180.0, 180.0, 0.0),
            tintStrength: clampNum(eff.tintStrength, 0.0, 1.0, 0.0),
            vignette: clampNum(eff.vignette, 0.0, 1.0, 0.0),
            flipH: Boolean(eff.flipH ?? false),
            flipV: Boolean(eff.flipV ?? false),
            tintColor: eff.tintColor ?? Appearance.colors.colPrimary,
            shaderAllowed: Boolean(eff.shaderAllowed ?? true)
        }
    }

    function _effectsHasActiveGrading(eff): bool {
        if (!eff)
            return false
        return Math.abs(eff.brightness) > 0.001
            || Math.abs(eff.contrast - 1.0) > 0.001
            || Math.abs(eff.saturation - 1.0) > 0.001
            || Math.abs(eff.hue) > 0.05
            || eff.tintStrength > 0.001
            || eff.vignette > 0.001
    }

    function _slotEffectsFor(slotIndex: int): var {
        return slotIndex === 0 ? root._slot0Effects : root._slot1Effects
    }

    function _slotHasNonNeutralEffects(slotIndex: int): bool {
        const eff = root._slotEffectsFor(slotIndex)
        if (!eff)
            return false
        return Boolean(eff.flipH || eff.flipV || root._effectsHasActiveGrading(eff))
    }

    function _slotGradeLayerEnabled(slotIndex: int): bool {
        if (!root.perSlotEffectsActive)
            return false
        const eff = root._slotEffectsFor(slotIndex)
        return Boolean(eff && eff.shaderAllowed && root._effectsHasActiveGrading(eff))
    }

    function _slotFlipX(slotIndex: int): real {
        const eff = root._slotEffectsFor(slotIndex)
        return (root.perSlotEffectsActive && eff && eff.flipH) ? -1 : 1
    }

    function _slotFlipY(slotIndex: int): real {
        const eff = root._slotEffectsFor(slotIndex)
        return (root.perSlotEffectsActive && eff && eff.flipV) ? -1 : 1
    }

    function _latchSlotEffects(slotIndex: int, snapshot: var): void {
        const cloned = root._cloneEffects(snapshot)
        if (slotIndex === 0)
            root._slot0Effects = cloned
        else
            root._slot1Effects = cloned
        root._validShaderTextureSlot = -1
        root._validShaderTextureSource = ""
    }

    function _syncIncomingEffectsForTarget(slotIndex: int, targetPath: string): void {
        if (root.incomingEffects === null)
            return
        const inPath = root._cleanEffectsPath(root.incomingEffects.path)
        const tgtPath = root._cleanEffectsPath(targetPath)
        if (inPath === "" || inPath === tgtPath)
            root._latchSlotEffects(slotIndex, root.incomingEffects)
    }

    function _releaseFrozenOutgoingEffects(): void {
        frozenEffectsDeadline.stop()
        root._outgoingEffectsFrozen = false
        root._frozenTargetSource = ""
    }

    function freezeOutgoingEffects(snapshot: var, targetPath = ""): void {
        if (!root._transitioning && internal.pendingSource === "" && internal.loadingSource === "") {
            const snap = snapshot || root.incomingEffects
            if (snap)
                root._latchSlotEffects(internal.activeIndex, snap)
        }
        root._outgoingEffectsFrozen = true
        root._frozenTargetSource = root._cleanEffectsPath(targetPath)
        root._validShaderTextureSlot = -1
        root._validShaderTextureSource = ""
        frozenEffectsDeadline.restart()
    }

    Timer {
        id: frozenEffectsDeadline
        interval: 2500
        repeat: false
        onTriggered: {
            if (!root._transitioning && internal.pendingSource === "" && internal.loadingSource === "")
                root._releaseFrozenOutgoingEffects()
        }
    }

    onIncomingEffectsChanged: {
        root._validShaderTextureSlot = -1
        root._validShaderTextureSource = ""
        if (root.incomingEffects === null)
            return
        if (!root._outgoingEffectsFrozen
                && !root._transitioning
                && !root._shaderTexturePrimePending
                && internal.pendingSource === ""
                && internal.loadingSource === ""
                && !root._isIncomingPathMismatch()) {
            root._latchSlotEffects(internal.activeIndex, root.incomingEffects)
        } else if (internal.pendingSource !== "" && !root._transitioning) {
            const inPath = root._cleanEffectsPath(root.incomingEffects.path)
            const pendPath = root._cleanEffectsPath(internal.pendingSource)
            if (inPath === "" || inPath === pendPath) {
                const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
                root._latchSlotEffects(inactiveIdx, root.incomingEffects)
                if (root._shaderTexturePrimePending)
                    Qt.callLater(root._requestShaderPrimeFrame)
            }
        }
    }

    Component {
        id: slot0GradeEffectComponent
        ShaderEffect {
            property variant source
            property real brightness: Number(root._slot0Effects?.brightness ?? 0.0)
            property real contrast: Number(root._slot0Effects?.contrast ?? 1.0)
            property real saturation: Number(root._slot0Effects?.saturation ?? 1.0)
            property real hueRad: Number(root._slot0Effects?.hue ?? 0.0) * Math.PI / 180.0
            property real tintStrength: Number(root._slot0Effects?.tintStrength ?? 0.0)
            property real vignette: Number(root._slot0Effects?.vignette ?? 0.0)
            property color tintColor: root._slot0Effects?.tintColor ?? Appearance.colors.colPrimary
            fragmentShader: Qt.resolvedUrl("../../background/shaders/WallpaperGrade.frag.qsb")
        }
    }

    Component {
        id: slot1GradeEffectComponent
        ShaderEffect {
            property variant source
            property real brightness: Number(root._slot1Effects?.brightness ?? 0.0)
            property real contrast: Number(root._slot1Effects?.contrast ?? 1.0)
            property real saturation: Number(root._slot1Effects?.saturation ?? 1.0)
            property real hueRad: Number(root._slot1Effects?.hue ?? 0.0) * Math.PI / 180.0
            property real tintStrength: Number(root._slot1Effects?.tintStrength ?? 0.0)
            property real vignette: Number(root._slot1Effects?.vignette ?? 0.0)
            property color tintColor: root._slot1Effects?.tintColor ?? Appearance.colors.colPrimary
            fragmentShader: Qt.resolvedUrl("../../background/shaders/WallpaperGrade.frag.qsb")
        }
    }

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

        let iw = Math.max(1, Number(incomingImg?.implicitWidth) || 0)
        let ih = Math.max(1, Number(incomingImg?.implicitHeight) || 0)
        const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
        if (root._slotIsAnimated(inactiveIdx) && root.externalMediaSizeFor) {
            const extSz = root.externalMediaSizeFor(root._slotLogicalSource(inactiveIdx))
            if (extSz && Number(extSz.width) > 0 && Number(extSz.height) > 0) {
                iw = Math.max(1, Number(extSz.width))
                ih = Math.max(1, Number(extSz.height))
            }
        }
        iw = Math.max(1, iw || root.width || 1920)
        ih = Math.max(1, ih || root.height || 1080)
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
        if (root._fadeOnlyPowerProfile || !root.wallfxAllowed || !clean || !root.isWallfxTransitionType(root.transitionType) || !Wallpapers.isFavourite(clean)) {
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
            const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
            if (pending !== "" && root._isSlotReadyFor(inactiveIdx, pending))
                root._primeShaderTexturesForPending()
            return
        }
        if (root._wallfxMapsReady()) {
            const pending = String(internal.pendingSource ?? "")
            const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
            if (pending !== "" && pending === root._wallfxTargetSource
                    && root._isSlotReadyFor(inactiveIdx, pending)) {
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
                || !shaderTransition.shaderPresented || transitionAnim.running || fastFinishAnim.running)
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
        // invalidate texture snapshots and request the next compositor frame;
        // otherwise no priming frame arrives and Liquid always times out into
        // the ordinary crossfade. Skip re-capturing the active outgoing slot
        // when its FBO already holds the current displayedSource.
        const activeIdx = internal.activeIndex
        const activeAlreadyCaptured = root._shaderTexturesWarm
            && root._validShaderTextureSlot === activeIdx
            && root._validShaderTextureSource === internal.displayedSource
            && internal.displayedSource !== ""
        if (!activeAlreadyCaptured || activeIdx === 1)
            shaderSlot0Texture.scheduleUpdate()
        if (!activeAlreadyCaptured || activeIdx === 0)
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
            const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
            if (internal.pendingSource !== "" && root._isSlotReadyFor(inactiveIdx, internal.pendingSource))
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
        const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
        // `Image.source` is a QML url object while pendingSource is a JS string.
        // Their printed paths can be identical and still fail strict equality.
        // Normalize the url before comparing or the Ready frame is discarded and
        // shader priming never starts, which can reintroduce the wallpaper flash.
        if (pending === "" || !root._isSlotReadyFor(inactiveIdx, pending))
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
        root._syncIncomingEffectsForTarget(inactiveIdx, pending)
        if (root._slotHasNonNeutralEffects(0) || root._slotHasNonNeutralEffects(1)
                || root._slotIsAnimated(0) || root._slotIsAnimated(1)) {
            root._validShaderTextureSlot = -1
            root._validShaderTextureSource = ""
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
        if (root._fadeOnlyPowerProfile)
            return String(rawType ?? "crossfade") === "none" ? "none" : "crossfade"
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
        const latched = slotIndex === 0 ? root._slot0LatchedSourceSize : root._slot1LatchedSourceSize
        if (latched.width > 0 && latched.height > 0)
            return latched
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

    // When the user clicks/steps to another wallpaper mid-preview, smoothly
    // finish the superseded transition in ~110ms instead of stalling 700ms+
    // on an abandoned preview or jumping abruptly.
    NumberAnimation {
        id: fastFinishAnim
        target: transitionState
        property: "progress"
        to: 1
        duration: 110
        easing.type: Easing.OutCubic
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
            fastFinishAnim.stop()
            transitionDeadline.stop()
            externalMediaLoadTimeout.stop()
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
                root._clearSlotMeta(0)
                root._clearSlotMeta(1)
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

            if ((newSource === displayedSource || root._sameSource(newSource, displayedSource)) && !root._transitioning) {
                pendingSource = ""
                loadingSource = ""
                externalMediaLoadTimeout.stop()
                root._cancelShaderTexturePrime()
                inactiveImage().source = ""
                root._clearSlotMeta(activeIndex === 0 ? 1 : 0)
                return
            }

            if (root._transitioning) {
                // Keep the current animation intact and coalesce rapid source
                // changes into the latest pending wallpaper. During live preview
                // browsing, gently accelerate a superseded in-flight animation so
                // clicking rapidly never feels stalled behind old transitions.
                if (Wallpapers.internalPreviewActive
                        && transitionAnim.running
                        && !fastFinishAnim.running
                        && internal.transitionToIndex >= 0
                        && !root._sameSource(root._slotLogicalSource(internal.transitionToIndex), newSource)) {
                    const remaining = Math.max(0.0, 1.0 - transitionState.progress)
                    if (remaining > 0.08) {
                        transitionAnim.stop()
                        fastFinishAnim.from = transitionState.progress
                        fastFinishAnim.duration = Math.max(60, Math.round(110 * remaining))
                        fastFinishAnim.restart()
                    }
                }
                return
            }

            loadPending()
        }

        function loadPending(): void {
            if (root._transitioning)
                return

            if (pendingSource === "" || pendingSource === displayedSource || root._sameSource(pendingSource, displayedSource)) {
                pendingSource = ""
                loadingSource = ""
                externalMediaLoadTimeout.stop()
                return
            }

            const inactive = inactiveImage()
            const inactiveIndex = activeIndex === 0 ? 1 : 0
            frozenEffectsDeadline.stop()
            if (!root._slotEffectsFor(activeIndex) && root.incomingEffects !== null)
                root._latchSlotEffects(activeIndex, root.incomingEffects)
            root._syncIncomingEffectsForTarget(inactiveIndex, pendingSource)
            if (root.isWallfxTransitionType(root.transitionType))
                root._startWallfxResolveForSource(pendingSource)

            const kind = root._mediaKindFor(pendingSource)
            root._setSlotMeta(inactiveIndex, pendingSource, kind)

            if (kind === "image") {
                externalMediaLoadTimeout.stop()
                // Keep source identity normalized for the same url-vs-string reason as
                // the shader prime guard above. Do not simplify this to `===` on the
                // raw QML url object.
                if (String(inactive.source) === pendingSource && inactive.status === Image.Ready) {
                    loadingSource = ""
                    root._primeShaderTexturesForPending()
                    return
                }

                root._latchSlotSourceSize(inactiveIndex)
                loadingSource = pendingSource
                inactive.source = pendingSource
                return
            }

            // Animated media (video / GIF) is decoded by parent external players
            // and proxied into slot*LiveProxy.
            inactive.source = ""
            if (root.isExternalMediaReady && root.isExternalMediaReady(pendingSource)) {
                loadingSource = ""
                externalMediaLoadTimeout.stop()
                deferredExternalPrimeTimer.restart()
                return
            }

            loadingSource = pendingSource
            externalMediaLoadTimeout.restart()
        }

        function handleReady(slotIndex: int, loadedSource: string): void {
            if (slotIndex === activeIndex && !root._transitioning) {
                if (loadedSource !== "") displayedSource = loadedSource
                if (!root._outgoingEffectsFrozen && !root._isIncomingPathMismatch()
                        && root.incomingEffects !== null && !root._slotEffectsFor(slotIndex))
                    root._latchSlotEffects(slotIndex, root.incomingEffects)
                return
            }
            if (loadedSource === "" || (loadedSource !== pendingSource && !root._sameSource(loadedSource, pendingSource)))
                return

            const inactiveIndex = activeIndex === 0 ? 1 : 0
            if (slotIndex !== inactiveIndex || root._transitioning)
                return

            loadingSource = ""
            externalMediaLoadTimeout.stop()
            root._primeShaderTexturesForPending()
        }

        function handleError(slotIndex: int, failedSource: string): void {
            const inactiveIndex = activeIndex === 0 ? 1 : 0
            if (slotIndex !== inactiveIndex)
                return

            if (failedSource !== pendingSource && failedSource !== loadingSource
                    && !root._sameSource(failedSource, pendingSource)
                    && !root._sameSource(failedSource, loadingSource))
                return

            externalMediaLoadTimeout.stop()
            loadingSource = ""
            pendingSource = ""
            root._clearSlotMeta(inactiveIndex)
            root._cancelShaderTexturePrime()
            root._releaseFrozenOutgoingEffects()
        }

        function performSwitch(skipShader = false): void {
            if (pendingSource === "" || pendingSource === displayedSource || root._sameSource(pendingSource, displayedSource)) {
                pendingSource = ""
                loadingSource = ""
                externalMediaLoadTimeout.stop()
                return
            }

            const inactiveIndex = activeIndex === 0 ? 1 : 0
            if (!root._isSlotReadyFor(inactiveIndex, pendingSource))
                return

            root._syncIncomingEffectsForTarget(inactiveIndex, pendingSource)

            if (!root._canTransition || !root.visible || !root.Window.window?.visible
                    || displayedSource === "" || !root._slotIsReady(activeIndex)) {
                transitionToIndex = inactiveIndex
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
            const activeLatched = activeIndex === 0 ? root._slot0LatchedSourceSize : root._slot1LatchedSourceSize
            root._transitionSourceSizeSnapshot = (activeLatched.width > 0 && activeLatched.height > 0)
                ? activeLatched
                : Qt.size(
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
        fastFinishAnim.stop()
        transitionDeadline.stop()
        externalMediaLoadTimeout.stop()
        if (internal.transitionToIndex >= 0 && root._slotIsReady(internal.transitionToIndex))
            internal.activeIndex = internal.transitionToIndex
        _transitioning = false
        transitionState.progress = 0
        internal.displayedSource = root._slotIsAnimated(internal.activeIndex)
            ? root._slotLogicalSource(internal.activeIndex)
            : String(internal.activeImage().source)
        if (root._shaderTexturesWarm && internal.displayedSource !== "" && !root._slotIsAnimated(internal.activeIndex)) {
            root._validShaderTextureSlot = internal.activeIndex
            root._validShaderTextureSource = internal.displayedSource
        } else {
            root._validShaderTextureSlot = -1
            root._validShaderTextureSource = ""
        }
        internal.loadingSource = ""
        if (internal.pendingSource === internal.displayedSource || root._sameSource(internal.pendingSource, internal.displayedSource))
            internal.pendingSource = ""
        internal.transitionFromIndex = -1
        internal.transitionToIndex = -1

        // Release the old wallpaper texture from the inactive slot.
        // Without this, every wallpaper ever displayed stays in Qt's
        // QPixmapCache because cache:true retains decoded pixmaps by URL.
        // Only clear when there's no pending source that needs the slot.
        const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
        if (internal.pendingSource === "" || internal.pendingSource === internal.displayedSource || root._sameSource(internal.pendingSource, internal.displayedSource)) {
            internal.inactiveImage().source = ""
            root._clearSlotMeta(inactiveIdx)
            root._resetWallfxState(true)
            root._releaseFrozenOutgoingEffects()
            if (!root._isIncomingPathMismatch() && root.incomingEffects !== null)
                root._latchSlotEffects(internal.activeIndex, root.incomingEffects)
        } else if (root._outgoingEffectsFrozen) {
            frozenEffectsDeadline.restart()
        }

        _activeShader = ""
        if (!Wallpapers.internalPreviewActive || root.fillMode === Image.Tile)
            root._latchSlotSourceSize(internal.activeIndex)
        if (root.enableAnimatedMedia)
            externalMediaCommitted(internal.displayedSource)
        if (notify) transitionFinished()
        if (internal.pendingSource !== "" && internal.pendingSource !== internal.displayedSource && !root._sameSource(internal.pendingSource, internal.displayedSource))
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

    Timer {
        id: externalMediaLoadTimeout
        interval: 5000
        repeat: false
        onTriggered: {
            const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
            if (root._slotIsAnimated(inactiveIdx) && internal.loadingSource !== "") {
                console.warn("[WallpaperCrossfader] Timed out waiting for external media frame:", internal.loadingSource)
                internal.handleError(inactiveIdx, internal.loadingSource)
            }
        }
    }

    // No idle polling. A failed render/compile handoff must not pin the old
    // wallpaper forever, even if the backend never emits ShaderEffect.Error.
    Timer {
        interval: 1500
        running: root._shaderTexturePrimePending
            || (root._shaderRequestedActive && !transitionAnim.running && !fastFinishAnim.running)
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
                && !transitionAnim.running && !fastFinishAnim.running)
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
            const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
            if (pending === "" || pending !== root._shaderTexturePrimeSource
                    || !root._isSlotReadyFor(inactiveIdx, pending)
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
        if (root.showingExternalMedia)
            return false
        if (_shaderTexturePrimePending || _shaderRequestedActive)
            return root._slotHasSource(slotIndex)
        if (_transitioning)
            return internal.transitionFromIndex === slotIndex || internal.transitionToIndex === slotIndex
        return internal.activeIndex === slotIndex && root._slotHasSource(slotIndex)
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

        Item {
            id: slot0CaptureRoot
            x: root._slotX(0)
            y: root._slotY(0)
            width: root._slotRenderWidth(0)
            height: root._slotRenderHeight(0)
            opacity: root._slotOpacity(0)
            scale: root._slotScale(0)
            transformOrigin: Item.Center

            Item {
                id: slot0Graded
                anchors.fill: parent
                layer.enabled: root._slotGradeLayerEnabled(0)
                layer.smooth: true
                layer.effect: slot0GradeEffectComponent

                Item {
                    id: slot0Flipped
                    anchors.fill: parent
                    transform: Scale {
                        origin.x: slot0Flipped.width / 2
                        origin.y: slot0Flipped.height / 2
                        xScale: root._slotFlipX(0)
                        yScale: root._slotFlipY(0)
                    }

                    Image {
                        id: img0
                        anchors.fill: parent
                        visible: !root._slotIsAnimated(0)
                        fillMode: root.fillMode
                        horizontalAlignment: root.fillMode === Image.Tile ? Image.AlignLeft : Image.AlignHCenter
                        verticalAlignment: root.fillMode === Image.Tile ? Image.AlignTop : Image.AlignVCenter
                        sourceSize: root._slotSourceSize(0)
                        asynchronous: true
                        cache: false
                        mipmap: false
                        smooth: true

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

                    ShaderEffectSource {
                        id: slot0LiveProxy
                        anchors.fill: parent
                        visible: sourceItem !== null
                        hideSource: sourceItem !== null
                        live: sourceItem !== null && (!root.holdIncomingVideoFrameZero || internal.transitionToIndex !== 0)
                        sourceItem: root._externalProxySourceItem(0)

                        layer.enabled: visible && root._canTransition && Appearance.effectsEnabled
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

        Item {
            id: slot1CaptureRoot
            x: root._slotX(1)
            y: root._slotY(1)
            width: root._slotRenderWidth(1)
            height: root._slotRenderHeight(1)
            opacity: root._slotOpacity(1)
            scale: root._slotScale(1)
            transformOrigin: Item.Center

            Item {
                id: slot1Graded
                anchors.fill: parent
                layer.enabled: root._slotGradeLayerEnabled(1)
                layer.smooth: true
                layer.effect: slot1GradeEffectComponent

                Item {
                    id: slot1Flipped
                    anchors.fill: parent
                    transform: Scale {
                        origin.x: slot1Flipped.width / 2
                        origin.y: slot1Flipped.height / 2
                        xScale: root._slotFlipX(1)
                        yScale: root._slotFlipY(1)
                    }

                    Image {
                        id: img1
                        anchors.fill: parent
                        visible: !root._slotIsAnimated(1)
                        fillMode: root.fillMode
                        horizontalAlignment: root.fillMode === Image.Tile ? Image.AlignLeft : Image.AlignHCenter
                        verticalAlignment: root.fillMode === Image.Tile ? Image.AlignTop : Image.AlignVCenter
                        sourceSize: root._slotSourceSize(1)
                        asynchronous: true
                        cache: false
                        mipmap: false
                        smooth: true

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

                    ShaderEffectSource {
                        id: slot1LiveProxy
                        anchors.fill: parent
                        visible: sourceItem !== null
                        hideSource: sourceItem !== null
                        live: sourceItem !== null && (!root.holdIncomingVideoFrameZero || internal.transitionToIndex !== 1)
                        sourceItem: root._externalProxySourceItem(1)

                        layer.enabled: visible && root._canTransition && Appearance.effectsEnabled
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
        } else if (root._shaderTexturesWarm && !Wallpapers._wallpaperPickerOpen) {
            shaderTextureReleaseTimer.restart()
        }
    }
    Connections {
        target: Wallpapers
        function on_WallpaperPickerOpenChanged(): void {
            if (Wallpapers._wallpaperPickerOpen && root.shaderTransitionRequested && root._canTransition && root.visible) {
                shaderTextureReleaseTimer.stop()
                root._shaderTexturesWarm = true
            } else if (!Wallpapers._wallpaperPickerOpen && root._shaderTexturesWarm && !root._shaderTexturesActive) {
                shaderTextureReleaseTimer.restart()
            }
        }
        function onInternalPreviewActiveChanged(): void {
            if (!Wallpapers.internalPreviewActive && !root._transitioning && !root._shaderTexturePrimePending)
                root._latchSlotSourceSize(internal.activeIndex)
        }
    }
    readonly property bool _shaderTexturesNeeded: root._shaderTexturesActive
        || (root._shaderTexturesWarm && root.shaderTransitionRequested && root._canTransition && root.visible)

    Timer {
        id: shaderTextureReleaseTimer
        interval: 2500
        repeat: false
        onTriggered: {
            if (!Wallpapers._wallpaperPickerOpen) {
                root._shaderTexturesWarm = false
                root._validShaderTextureSlot = -1
                root._validShaderTextureSource = ""
            }
        }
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

    readonly property bool _slot0ReuseCapture: root._shaderTexturesWarm
        && root._validShaderTextureSlot === 0
        && root._validShaderTextureSource === internal.displayedSource
        && internal.displayedSource !== ""
        && internal.activeIndex === 0
        && !root._slotHasNonNeutralEffects(0)
        && !root._slotIsAnimated(0)
    readonly property bool _slot1ReuseCapture: root._shaderTexturesWarm
        && root._validShaderTextureSlot === 1
        && root._validShaderTextureSource === internal.displayedSource
        && internal.displayedSource !== ""
        && internal.activeIndex === 1
        && !root._slotHasNonNeutralEffects(1)
        && !root._slotIsAnimated(1)

    ShaderEffectSource {
        id: shaderSlot0Texture
        anchors.fill: parent
        visible: false
        hideSource: root._hideShaderSlotSource(0)
        live: ((root._shaderTexturePrimePending
                    || (root._shaderRequestedActive && !shaderTransition.shaderPresented))
                && !root._slot0ReuseCapture)
            || (root._shaderRequestedActive && root._slotIsAnimated(0)
                && (!root.holdIncomingVideoFrameZero || internal.transitionToIndex !== 0))
        sourceItem: root._shaderTexturesNeeded ? slot0CaptureRoot : null
    }

    ShaderEffectSource {
        id: shaderSlot1Texture
        anchors.fill: parent
        visible: false
        hideSource: root._hideShaderSlotSource(1)
        live: ((root._shaderTexturePrimePending
                    || (root._shaderRequestedActive && !shaderTransition.shaderPresented))
                && !root._slot1ReuseCapture)
            || (root._shaderRequestedActive && root._slotIsAnimated(1)
                && (!root.holdIncomingVideoFrameZero || internal.transitionToIndex !== 1))
        sourceItem: root._shaderTexturesNeeded ? slot1CaptureRoot : null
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
                const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
                if (!root._transitioning && pending !== "" && root._isSlotReadyFor(inactiveIdx, pending))
                    root._primeShaderTexturesForPending()
            }
        }
        onExited: (exitCode) => {
            if (exitCode !== 0 && wallfxResolveProc.targetSource === root._wallfxTargetSource && root._wallfxResolvePending) {
                root._wallfxResolvePending = false
                root._wallfxResolvedEligible = false
                const pending = String(internal.pendingSource ?? "")
                const inactiveIdx = internal.activeIndex === 0 ? 1 : 0
                if (!root._transitioning && pending !== "" && root._isSlotReadyFor(inactiveIdx, pending))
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
        property vector2d wallfxFlip: Qt.vector2d(root._slotFlipX(samplerToIndex) < 0 ? 1.0 : 0.0, root._slotFlipY(samplerToIndex) < 0 ? 1.0 : 0.0)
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
        root._clearSlotMeta(1)
        const initKind = root._mediaKindFor(root.source)
        root._setSlotMeta(0, root.source, initKind)
        root._latchSlotSourceSize(0)
        if (root.incomingEffects !== null)
            root._latchSlotEffects(0, root.incomingEffects)
        if (initKind === "image") {
            img0.source = root.source
            internal.displayedSource = img0.status === Image.Ready ? root.source : ""
        } else {
            img0.source = ""
            internal.displayedSource = root.source
        }
    }

    Component.onDestruction: {
        root._destroyed = true
        externalMediaFlushTimer.stop()
        deferredExternalPrimeTimer.stop()
        externalMediaLoadTimeout.stop()
    }
}
