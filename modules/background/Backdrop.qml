pragma ComponentBehavior: Bound

import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions as CF
import qs.modules.common.models
import QtQuick
import QtQuick.Effects
import QtMultimedia
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import "root:modules/common/functions/md5.js" as MD5

Variants {
    id: root
    model: Quickshell.screens

    Scope {
        id: backdropScope
        required property var modelData
        readonly property string outputName: String(modelData?.name ?? "")
        readonly property string surfaceId: outputName.length > 0 ? ("backdrop:" + outputName) : ""
        readonly property var iiBackdrop: Config.options?.background?.backdrop ?? {}
        readonly property int backdropBlurRadius: iiBackdrop.blurRadius ?? 32
        readonly property bool syncMainOverrides: (iiBackdrop.useMainWallpaper ?? true) === true
        readonly property var effectiveOverrides: syncMainOverrides
            ? WallpaperOverrides.resolvedFor(wallpaperPathRaw) : null
        readonly property string fillMode: {
            const raw = (syncMainOverrides && effectiveOverrides?.fillMode)
                ? String(effectiveOverrides.fillMode)
                : String(iiBackdrop.fillMode ?? "fill")
            return ["fill", "fit", "center", "tile"].includes(raw) ? raw : "fill"
        }
        readonly property int backdropDim: iiBackdrop.dim ?? 35
        readonly property real backdropSaturation: iiBackdrop.saturation ?? 0
        readonly property real backdropContrast: iiBackdrop.contrast ?? 0
        readonly property bool vignetteEnabled: iiBackdrop.vignetteEnabled ?? false
        readonly property bool barVignetteEnabled: Config.options?.bar?.vignette?.enabled ?? false
        readonly property bool useAuroraStyle: iiBackdrop.useAuroraStyle ?? false
        readonly property bool enableAnimation: iiBackdrop.enableAnimation ?? false

        readonly property string _perMonitorMainPath: {
            if (WallpaperListener.multiMonitorEnabled) {
                const monName = WallpaperListener.getMonitorName(backdropScope.modelData)
                const data = WallpaperListener.effectivePerMonitor[monName]
                if (data && data.path) return data.path
            }
            return Config.options?.background?.wallpaperPath ?? ""
        }
        readonly property string _perMonitorBackdropPath: {
            if (WallpaperListener.multiMonitorEnabled) {
                const monName = WallpaperListener.getMonitorName(backdropScope.modelData)
                const data = WallpaperListener.effectivePerMonitor[monName]
                if (data && data.backdropPath) return data.backdropPath
            }
            return ""
        }
        readonly property string wallpaperPathRaw: {
            const useMain = iiBackdrop.useMainWallpaper ?? true;
            const mainPath = _perMonitorMainPath;
            if (!useMain) {
                const perMonBd = _perMonitorBackdropPath
                if (perMonBd) return perMonBd
                const globalBd = iiBackdrop.wallpaperPath || ""
                if (globalBd) return globalBd
            }
            return mainPath;
        }
        readonly property bool wallpaperIsVideo: WallpaperListener.isVideoPath(wallpaperPathRaw)
        readonly property bool wallpaperIsGif: WallpaperListener.isGifPath(wallpaperPathRaw)

        readonly property var _mainOverrides: (iiBackdrop.useMainWallpaper ?? true)
            ? WallpaperOverrides.resolvedFor(wallpaperPathRaw) : null
        readonly property string _mainOverrideFillMode: String(_mainOverrides?.fillMode ?? "fill")
        readonly property bool _mainHasPan: Boolean(_mainOverrides && _mainOverrideFillMode === "fill"
            && ((_mainOverrides.pan?.x ?? 0) !== 0
                || (_mainOverrides.pan?.y ?? 0) !== 0
                || (_mainOverrides.pan?.zoom ?? 1) !== 1))
        readonly property bool _mainHasTransformOrGrade: Boolean(_mainOverrides && (
            Boolean(_mainOverrides.flipH)
            || Boolean(_mainOverrides.flipV)
            || _mainHasPan
            || WallpaperOverrides.hasActiveGrading(_mainOverrides)
            || (_mainOverrideFillMode !== fillMode)
        ))

        property bool _nativeFallback: false
        onWallpaperPathRawChanged: _nativeFallback = false

        readonly property bool useNativeBackdrop: NativeLayerBridge.enabled
            && surfaceId.length > 0
            && !backdropScope._nativeFallback
            && !backdropScope._mainHasTransformOrGrade
            && (backdropScope.fillMode === "fill" || backdropScope.fillMode === "fit")
            && !backdropScope.useAuroraStyle
            && !backdropScope.enableAnimation
            && !backdropScope.wallpaperIsGif
            && !backdropScope.wallpaperIsVideo
            && !backdropScope.vignetteEnabled
            && !backdropScope.barVignetteEnabled
            && backdropScope.wallpaperPathRaw.length > 0

        readonly property string _nativeSyncKey: [
            useNativeBackdrop, outputName, wallpaperPathRaw,
            modelData?.width ?? 1920, modelData?.height ?? 1080,
            backdropBlurRadius, backdropDim, backdropSaturation, backdropContrast,
            fillMode, String(Appearance.colors.colLayer0Base)
        ].join("|")

        function _syncNative(): void {
            if (!useNativeBackdrop) {
                if (surfaceId.length > 0)
                    NativeLayerBridge.remove(surfaceId)
                return
            }
            NativeLayerBridge.upsert({
                id: surfaceId,
                kind: "backdrop",
                output: outputName,
                namespace: "quickshell:iiBackdrop",
                layer: "background",
                imagePath: wallpaperPathRaw,
                width: Math.round(modelData?.width ?? 1920),
                height: Math.round(modelData?.height ?? 1080),
                blurRadius: backdropBlurRadius,
                dim: backdropDim,
                saturation: backdropSaturation,
                contrast: backdropContrast,
                fillMode: fillMode,
                bgColor: String(Appearance.colors.colLayer0Base),
                visible: true
            })
        }

        on_NativeSyncKeyChanged: _syncNative()
        Component.onCompleted: _syncNative()
        Component.onDestruction: {
            if (surfaceId.length > 0)
                NativeLayerBridge.remove(surfaceId)
        }

        Connections {
            target: NativeLayerBridge
            enabled: backdropScope.useNativeBackdrop
            function onSurfaceFallback(sid: string, _reason: string): void {
                if (sid === backdropScope.surfaceId) {
                    backdropScope._nativeFallback = true
                    NativeLayerBridge.remove(backdropScope.surfaceId)
                }
            }
        }

        Loader {
            active: !backdropScope.useNativeBackdrop
            sourceComponent: PanelWindow {
                id: backdropWindow
                readonly property var modelData: backdropScope.modelData

                screen: modelData

        WlrLayershell.layer: WlrLayer.Background
        WlrLayershell.namespace: "quickshell:iiBackdrop"
        WlrLayershell.exclusionMode: ExclusionMode.Ignore

        anchors.top: true
        anchors.bottom: true
        anchors.left: true
        anchors.right: true

        color: "transparent"
        visible: true

        // Material ii backdrop config (independent)
        readonly property var iiBackdrop: Config.options?.background?.backdrop ?? {}

        readonly property int backdropBlurRadius: iiBackdrop.blurRadius ?? 32

        // The backdrop is a blurred wallpaper, so decoding the source at native
        // screen resolution buys detail the blur immediately destroys — and the
        // crossfader holds two of them. Halve the decoded size whenever a blur is
        // actually applied; fall back to full resolution when the user turned the
        // blur off, because then the backdrop IS the sharp image.
        readonly property real backdropSourceScale: backdropBlurRadius > 0 ? 0.5 : 1.0
        readonly property var _tileDims: fillMode === "tile"
            ? Wallpapers.wallpaperDimensionsFor(wallpaperPathRaw) : null
        readonly property size backdropTileSize: Wallpapers.tileSourceSizeFor(
            _tileDims?.width ?? (screen?.width ?? 1920),
            _tileDims?.height ?? (screen?.height ?? 1080),
            screen?.width ?? 1920,
            screen?.height ?? 1080,
            true)
        readonly property size backdropSourceSize: fillMode === "tile"
            ? backdropTileSize
            : (fillMode === "center"
                ? Qt.size(0, 0)
                : Qt.size(
                    Math.round((screen?.width ?? 1920) * backdropSourceScale),
                    Math.round((screen?.height ?? 1080) * backdropSourceScale)))
        onFillModeChanged: if ((fillMode === "tile" || hasPan) && wallpaperPathRaw) Wallpapers.ensureWallpaperDimensions(wallpaperPathRaw)
        onHasPanChanged: if (hasPan && wallpaperPathRaw) Wallpapers.ensureWallpaperDimensions(wallpaperPathRaw)
        onWallpaperPathRawChanged: if ((fillMode === "tile" || hasPan) && wallpaperPathRaw) Wallpapers.ensureWallpaperDimensions(wallpaperPathRaw)
        Component.onCompleted: if ((fillMode === "tile" || hasPan) && wallpaperPathRaw) Wallpapers.ensureWallpaperDimensions(wallpaperPathRaw)
        readonly property int thumbnailBlurStrength: Config.options?.background?.effects?.thumbnailBlurStrength ?? 50
        readonly property bool enableAnimatedBlur: iiBackdrop.enableAnimatedBlur ?? false
        readonly property bool syncMainOverrides: (iiBackdrop.useMainWallpaper ?? true) === true
        readonly property var effectiveOverrides: syncMainOverrides
            ? WallpaperOverrides.resolvedFor(wallpaperPathRaw) : null
        readonly property string fillMode: {
            const raw = (syncMainOverrides && effectiveOverrides?.fillMode)
                ? String(effectiveOverrides.fillMode)
                : String(iiBackdrop.fillMode ?? "fill")
            return ["fill", "fit", "center", "tile"].includes(raw) ? raw : "fill"
        }
        readonly property bool flipH: syncMainOverrides && Boolean(effectiveOverrides?.flipH ?? false)
        readonly property bool flipV: syncMainOverrides && Boolean(effectiveOverrides?.flipV ?? false)
        readonly property var panOptions: (syncMainOverrides && effectiveOverrides?.pan) ? effectiveOverrides.pan : ({})
        readonly property real panX: WallpaperOverrides.clampNumber(panOptions.x, -1.0, 1.0, 0.0)
        readonly property real panY: WallpaperOverrides.clampNumber(panOptions.y, -1.0, 1.0, 0.0)
        readonly property real panZoom: WallpaperOverrides.clampNumber(panOptions.zoom, 1.0, 3.0, 1.0)
        readonly property bool hasPan: syncMainOverrides && fillMode === "fill"
            && (panX !== 0.0 || panY !== 0.0 || panZoom !== 1.0)
        readonly property var gradingOpts: (syncMainOverrides && effectiveOverrides?.grading) ? effectiveOverrides.grading : ({})
        readonly property bool hasActiveGrading: syncMainOverrides && WallpaperOverrides.hasActiveGrading(effectiveOverrides)
        readonly property bool gradeShaderAllowed: hasActiveGrading
            && Quickshell.env("QT_QUICK_BACKEND") !== "software"
            && backdropWindow.GraphicsInfo.api !== GraphicsInfo.Software
            && backdropWindow.GraphicsInfo.api !== GraphicsInfo.Null
        readonly property bool fitWallpaper: fillMode === "fit"
        readonly property int imageFillMode: fillMode === "fit" ? Image.PreserveAspectFit
            : fillMode === "tile" ? Image.Tile
            : fillMode === "center" ? Image.Pad
            : Image.PreserveAspectCrop
        readonly property int videoFillMode: fillMode === "fit" ? VideoOutput.PreserveAspectFit : VideoOutput.PreserveAspectCrop
        readonly property int backdropDim: iiBackdrop.dim ?? 35
        readonly property real backdropSaturation: iiBackdrop.saturation ?? 0
        readonly property real backdropContrast: iiBackdrop.contrast ?? 0
        readonly property bool vignetteEnabled: iiBackdrop.vignetteEnabled ?? false
        readonly property real vignetteIntensity: iiBackdrop.vignetteIntensity ?? 0.5
        readonly property real vignetteRadius: iiBackdrop.vignetteRadius ?? 0.7
        readonly property bool useAuroraStyle: iiBackdrop.useAuroraStyle ?? false
        readonly property real auroraOverlayOpacity: iiBackdrop.auroraOverlayOpacity ?? 0.38
        readonly property bool enableAnimation: iiBackdrop.enableAnimation ?? false

        // Per-monitor main wallpaper path (resolves per-monitor when multi-monitor enabled)
        readonly property string _perMonitorMainPath: {
            if (WallpaperListener.multiMonitorEnabled) {
                const monName = WallpaperListener.getMonitorName(backdropWindow.modelData)
                const data = WallpaperListener.effectivePerMonitor[monName]
                if (data && data.path) return data.path
            }
            return Config.options?.background?.wallpaperPath ?? ""
        }

        // Per-monitor backdrop path (if multi-monitor enabled and monitor has custom backdrop)
        readonly property string _perMonitorBackdropPath: {
            if (WallpaperListener.multiMonitorEnabled) {
                const monName = WallpaperListener.getMonitorName(backdropWindow.modelData)
                const data = WallpaperListener.effectivePerMonitor[monName]
                if (data && data.backdropPath) return data.backdropPath
            }
            return ""
        }

        // Raw wallpaper path (before thumbnail substitution)
        readonly property string wallpaperPathRaw: {
            const useMain = iiBackdrop.useMainWallpaper ?? true;
            const mainPath = _perMonitorMainPath;
            // Per-monitor backdrop takes priority, then global backdrop, then main wallpaper
            if (!useMain) {
                const perMonBd = _perMonitorBackdropPath
                if (perMonBd) return perMonBd
                const globalBd = iiBackdrop.wallpaperPath || ""
                if (globalBd) return globalBd
            }
            return mainPath;
        }
        
        readonly property bool wallpaperIsVideo: WallpaperListener.isVideoPath(wallpaperPathRaw)
        
        readonly property bool wallpaperIsGif: WallpaperListener.isGifPath(wallpaperPathRaw)

        readonly property string effectiveWallpaperPath: wallpaperPathRaw
        readonly property string frozenVideoFramePath: {
            const _dep = Wallpapers.videoFirstFrames
            if (!wallpaperIsVideo || enableAnimation)
                return ""
            const frame = Wallpapers.getVideoFirstFramePath(wallpaperPathRaw)
            if (!frame) {
                Wallpapers.ensureVideoFirstFrame(wallpaperPathRaw)
                return ""
            }
            return frame.startsWith("file://") ? frame : ("file://" + frame)
        }
        readonly property bool useFrozenVideoFrame: frozenVideoFramePath.length > 0

        // For ColorQuantizer: needs an image source (can't decode video files)
        // Uses first-frame cache for videos, config thumbnail as fallback
        readonly property string colorSourcePath: {
            if (wallpaperIsVideo) {
                const _dep = Wallpapers.videoFirstFrames // reactive binding
                const ff = Wallpapers.getVideoFirstFramePath(wallpaperPathRaw)
                // Cache-bust so ColorQuantizer reloads when the first frame appears.
                if (ff) return ff + "?ff=1"
                Wallpapers.ensureVideoFirstFrame(wallpaperPathRaw)
                return Wallpapers._videoThumbDir + "/" + MD5.hash(wallpaperPathRaw) + ".jpg?ff=0"
            }
            return wallpaperPathRaw
        }

        // Color quantizer for aurora-style adaptive colors
        ColorQuantizer {
            id: backdropColorQuantizer
            source: (Appearance.auroraEverywhere || Appearance.angelEverywhere)
                ? (backdropWindow.colorSourcePath
                    ? (backdropWindow.colorSourcePath.startsWith("file://")
                        ? backdropWindow.colorSourcePath
                        : "file://" + backdropWindow.colorSourcePath)
                    : "")
                : ""
            depth: 0
            rescaleSize: 10
        }

        readonly property color wallpaperDominantColor: (backdropColorQuantizer?.colors?.[0] ?? Appearance.colors.colPrimary)
        readonly property QtObject blendedColors: AdaptedMaterialScheme {
            color: CF.ColorUtils.mix(backdropWindow.wallpaperDominantColor, Appearance.colors.colPrimaryContainer, 0.8) || Appearance.colors.colSecondaryContainer
        }

        Item {
            id: backdropContentClip
            anchors.fill: parent
            clip: true

            // Blur edge compensation: MultiEffect fades at boundaries because the
            // Gaussian kernel has no pixels beyond the item edge. To fix this, all
            // wallpaper source items are oversized by blurMax (64px) on every side,
            // and this parent clips the result to exact screen bounds.
            readonly property int blurOverflow: 64
            readonly property int mediaMargin: (backdropWindow.fitWallpaper || backdropWindow.fillMode === "center") ? 0 : -blurOverflow
            readonly property var _panDims: backdropWindow.hasPan
                ? Wallpapers.wallpaperDimensionsFor(backdropWindow.wallpaperPathRaw) : null
            readonly property real _natW: Number(_panDims?.width ?? 0) > 0
                ? Number(_panDims.width)
                : (backdropWindow.screen?.width ?? 1920)
            readonly property real _natH: Number(_panDims?.height ?? 0) > 0
                ? Number(_panDims.height)
                : (backdropWindow.screen?.height ?? 1080)
            readonly property real _baseScale: Math.max(
                Math.max(1, width) / Math.max(1, _natW),
                Math.max(1, height) / Math.max(1, _natH))
            readonly property real _panW: backdropWindow.hasPan ? (_natW * _baseScale * backdropWindow.panZoom) : width
            readonly property real _panH: backdropWindow.hasPan ? (_natH * _baseScale * backdropWindow.panZoom) : height
            readonly property real _excessX: Math.max(0, _panW - width)
            readonly property real _excessY: Math.max(0, _panH - height)
            readonly property real _panOffX: backdropWindow.hasPan ? (-(_excessX * 0.5) + (backdropWindow.panX * (_excessX * 0.5))) : 0
            readonly property real _panOffY: backdropWindow.hasPan ? (-(_excessY * 0.5) + (backdropWindow.panY * (_excessY * 0.5))) : 0

            Component {
                id: backdropGradeEffectComponent
                ShaderEffect {
                    readonly property var _gr: WallpaperOverrides.resolvedGrading(backdropWindow.gradingOpts)
                    property variant source
                    property real brightness: _gr.brightness
                    property real contrast: _gr.contrast
                    property real saturation: _gr.saturation
                    property real hueRad: _gr.hue * Math.PI / 180.0
                    property real tintStrength: _gr.tintStrength
                    property real vignette: _gr.vignette
                    property color tintColor: Appearance.colors.colPrimary
                    fragmentShader: Qt.resolvedUrl("shaders/WallpaperGrade.frag.qsb")
                }
            }

            Rectangle {
                anchors.fill: parent
                visible: backdropWindow.fitWallpaper || backdropWindow.fillMode === "center"
                color: Appearance.colors.colLayer0Base
            }

            Item {
                id: backdropPanHost
                x: backdropContentClip._panOffX
                y: backdropContentClip._panOffY
                width: backdropContentClip._panW
                height: backdropContentClip._panH

                Item {
                    id: backdropGradedHost
                    anchors.fill: parent
                    layer.enabled: backdropWindow.gradeShaderAllowed && width > 0 && height > 0
                    layer.smooth: true
                    layer.effect: backdropGradeEffectComponent

                    Item {
                        id: backdropMediaHost
                        anchors.fill: parent
                        transform: Scale {
                            origin.x: backdropMediaHost.width / 2
                            origin.y: backdropMediaHost.height / 2
                            xScale: backdropWindow.flipH ? -1 : 1
                            yScale: backdropWindow.flipV ? -1 : 1
                        }

                        property string _backdropGifHandoffSource: ""
                        readonly property var _backdropGifSecondaryTileSize: (backdropWindow.fillMode === "tile" && backdropWindow.backdropTileSize.width > 0 && backdropWindow.backdropTileSize.height > 0)
                            ? backdropWindow.backdropTileSize
                            : undefined

                        function _cleanMediaPath(p): string {
                            return CF.FileUtils.trimFileProtocol(String(p ?? "")).trim()
                        }

                        function _mediaFileUrl(p): string {
                            const s = String(p ?? "")
                            if (!s) return ""
                            return s.startsWith("file://") ? s : (s.startsWith("/") ? ("file://" + s) : s)
                        }

                        Timer {
                            id: backdropGifHandoffTimer
                            interval: 1500
                            repeat: false
                            onTriggered: backdropMediaHost._backdropGifHandoffSource = ""
                        }

            // Unified wallpaper with crossfade/shader transitions (shares workspace transition settings)
            WallpaperCrossfader {
                id: wallpaper
                anchors.fill: parent
                anchors.margins: backdropContentClip.mediaMargin
                z: 10
                wallfxAllowed: false
                enableAnimatedMedia: !backdropWindow.useAuroraStyle
                fillMode: backdropWindow.imageFillMode
                source: (!backdropWindow.useAuroraStyle && (backdropWindow.wallpaperIsGif || backdropWindow.wallpaperIsVideo))
                    ? (backdropWindow.useFrozenVideoFrame
                        ? backdropWindow.frozenVideoFramePath
                        : (backdropWindow.wallpaperPathRaw
                            ? (backdropWindow.wallpaperPathRaw.startsWith("file://")
                                ? backdropWindow.wallpaperPathRaw
                                : "file://" + backdropWindow.wallpaperPathRaw)
                            : ""))
                    : ((backdropWindow.effectiveWallpaperPath && !backdropWindow.wallpaperIsGif && !backdropWindow.wallpaperIsVideo)
                        ? (backdropWindow.effectiveWallpaperPath.startsWith("file://")
                            ? backdropWindow.effectiveWallpaperPath
                            : "file://" + backdropWindow.effectiveWallpaperPath)
                        : "")
                visible: !backdropWindow.useAuroraStyle
                // Constrain decoded size — no need for native resolution since the
                // backdrop is always screen-sized, and halved again while blurred.
                sourceSize: backdropWindow.backdropSourceSize
                resolveExternalMediaItem: function(path) {
                    const clean = backdropMediaHost._cleanMediaPath(path)
                    if (!clean) return null
                    if (WallpaperListener.isVideoPath(clean))
                        return backdropVideoLoader.item ? backdropVideoLoader.item.outputForSource(clean) : null
                    if (WallpaperListener.isGifPath(clean)) {
                        const secItem = backdropGifSecondaryLoader.item
                        if (secItem && backdropMediaHost._cleanMediaPath(secItem.source) === clean)
                            return secItem
                        if (backdropMediaHost._cleanMediaPath(gifWallpaper.source) === clean)
                            return gifWallpaper
                    }
                    return null
                }
                isExternalMediaReady: function(path) {
                    const clean = backdropMediaHost._cleanMediaPath(path)
                    if (!clean) return false
                    if (WallpaperListener.isVideoPath(clean))
                        return backdropVideoLoader.item ? backdropVideoLoader.item.isSourceReady(clean) : false
                    if (WallpaperListener.isGifPath(clean)) {
                        const secItem = backdropGifSecondaryLoader.item
                        if (secItem && backdropMediaHost._cleanMediaPath(secItem.source) === clean)
                            return secItem.status === AnimatedImage.Ready
                        if (backdropMediaHost._cleanMediaPath(gifWallpaper.source) === clean)
                            return gifWallpaper.status === AnimatedImage.Ready
                    }
                    return false
                }
                externalMediaSizeFor: function(path) {
                    const clean = backdropMediaHost._cleanMediaPath(path)
                    if (!clean) return Qt.size(0, 0)
                    if (WallpaperListener.isVideoPath(clean))
                        return backdropVideoLoader.item ? backdropVideoLoader.item.videoSizeForSource(clean) : Qt.size(0, 0)
                    if (WallpaperListener.isGifPath(clean)) {
                        const secItem = backdropGifSecondaryLoader.item
                        if (secItem && backdropMediaHost._cleanMediaPath(secItem.source) === clean)
                            return Qt.size(secItem.implicitWidth, secItem.implicitHeight)
                        if (backdropMediaHost._cleanMediaPath(gifWallpaper.source) === clean)
                            return Qt.size(gifWallpaper.implicitWidth, gifWallpaper.implicitHeight)
                    }
                    return Qt.size(0, 0)
                }

                onExternalMediaCommitted: (committedSource) => {
                    const cleanDisp = backdropMediaHost._cleanMediaPath(committedSource)
                    if (WallpaperListener.isVideoPath(cleanDisp) && backdropVideoLoader.item)
                        backdropVideoLoader.item.commitExternalTransition(committedSource)
                    if (WallpaperListener.isGifPath(cleanDisp)) {
                        if (backdropMediaHost._cleanMediaPath(gifWallpaper.source) !== cleanDisp) {
                            backdropMediaHost._backdropGifHandoffSource = committedSource
                            backdropGifHandoffTimer.restart()
                        } else {
                            backdropMediaHost._backdropGifHandoffSource = ""
                            backdropGifHandoffTimer.stop()
                        }
                    } else {
                        backdropMediaHost._backdropGifHandoffSource = ""
                        backdropGifHandoffTimer.stop()
                    }
                }

                layer.enabled: visible && width > 0 && height > 0 && !wallpaper.showingExternalMedia && (backdropWindow.backdropBlurRadius > 0 || backdropWindow.backdropSaturation !== 0 || backdropWindow.backdropContrast !== 0)
                layer.smooth: true
                layer.textureSize: backdropWindow.backdropBlurRadius > 0
                    ? Qt.size(Math.max(64, Math.round(width * 0.5)), Math.max(64, Math.round(height * 0.5)))
                    : Qt.size(0, 0)
                layer.effect: MultiEffect {
                    blurEnabled: backdropWindow.backdropBlurRadius > 0
                    blur: backdropWindow.backdropBlurRadius / 100.0
                    blurMax: backdropWindow.backdropBlurRadius > 0 ? 32 : 0
                    saturation: backdropWindow.backdropSaturation
                    contrast: backdropWindow.backdropContrast
                }
            }
            
            // Animated GIF wallpaper
            // Always loaded for GIFs: plays when animation enabled, frozen (first frame) when disabled
            AnimatedImage {
                id: gifWallpaper
                anchors.fill: parent
                anchors.margins: backdropContentClip.mediaMargin
                z: 1
                fillMode: backdropWindow.imageFillMode
                horizontalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                verticalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                sourceSize: (backdropWindow.fillMode === "tile" && backdropWindow.backdropTileSize.width > 0 && backdropWindow.backdropTileSize.height > 0)
                    ? backdropWindow.backdropTileSize
                    : undefined
                source: backdropWindow.useAuroraStyle
                    ? ""
                    : (wallpaper.secondaryGifSource !== "" && wallpaper.retainedGifSource !== "")
                        ? backdropMediaHost._mediaFileUrl(wallpaper.retainedGifSource)
                        : (backdropWindow.wallpaperIsGif && backdropWindow.wallpaperPathRaw)
                            ? (backdropWindow.wallpaperPathRaw.startsWith("file://")
                                ? backdropWindow.wallpaperPathRaw
                                : "file://" + backdropWindow.wallpaperPathRaw)
                            : backdropMediaHost._mediaFileUrl(wallpaper.retainedGifSource)
                asynchronous: true
                cache: false
                smooth: true
                mipmap: false
                visible: !backdropWindow.useAuroraStyle && (backdropWindow.wallpaperIsGif || wallpaper.retainedGifSource !== "")
                playing: visible && backdropWindow.enableAnimation && !GlobalStates.screenLocked && !Appearance._gameModeActive && !Wallpapers.batteryPauseActive

                onStatusChanged: {
                    if (status === AnimatedImage.Ready) {
                        wallpaper.notifyExternalMediaReady(String(source))
                        if (backdropMediaHost._backdropGifHandoffSource !== ""
                                && backdropMediaHost._cleanMediaPath(source) === backdropMediaHost._cleanMediaPath(backdropMediaHost._backdropGifHandoffSource)) {
                            backdropMediaHost._backdropGifHandoffSource = ""
                            backdropGifHandoffTimer.stop()
                        }
                    } else if (status === AnimatedImage.Error) {
                        wallpaper.notifyExternalMediaError(String(source))
                    }
                }

                layer.enabled: visible && Appearance.effectsEnabled
                    && backdropWindow.enableAnimatedBlur
                    && backdropWindow.backdropBlurRadius > 0
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blur: (backdropWindow.backdropBlurRadius * Math.max(0, Math.min(1, backdropWindow.thumbnailBlurStrength / 100))) / 100.0
                    blurMax: 64
                    saturation: backdropWindow.backdropSaturation
                    contrast: backdropWindow.backdropContrast
                }
            }

            Loader {
                id: backdropGifSecondaryLoader
                anchors.fill: parent
                anchors.margins: backdropContentClip.mediaMargin
                z: 0
                active: !backdropWindow.useAuroraStyle
                    && (wallpaper.secondaryGifSource !== "" || backdropMediaHost._backdropGifHandoffSource !== "")
                asynchronous: false
                sourceComponent: AnimatedImage {
                    anchors.fill: parent
                    visible: opacity > 0
                    opacity: status === AnimatedImage.Ready ? 1 : 0
                    fillMode: backdropWindow.imageFillMode
                    horizontalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                    verticalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                    sourceSize: backdropMediaHost._backdropGifSecondaryTileSize
                    source: backdropMediaHost._mediaFileUrl(
                        wallpaper.secondaryGifSource !== "" ? wallpaper.secondaryGifSource : backdropMediaHost._backdropGifHandoffSource)
                    asynchronous: true
                    cache: false
                    smooth: true
                    mipmap: false
                    playing: visible && backdropWindow.enableAnimation && !GlobalStates.screenLocked && !Appearance._gameModeActive && !Wallpapers.batteryPauseActive

                    onStatusChanged: {
                        if (status === AnimatedImage.Ready)
                            wallpaper.notifyExternalMediaReady(String(source))
                        else if (status === AnimatedImage.Error)
                            wallpaper.notifyExternalMediaError(String(source))
                    }

                    layer.enabled: visible && Appearance.effectsEnabled
                        && backdropWindow.enableAnimatedBlur
                        && backdropWindow.backdropBlurRadius > 0
                    layer.effect: MultiEffect {
                        blurEnabled: true
                        blur: (backdropWindow.backdropBlurRadius * Math.max(0, Math.min(1, backdropWindow.thumbnailBlurStrength / 100))) / 100.0
                        blurMax: 64
                        saturation: backdropWindow.backdropSaturation
                        contrast: backdropWindow.backdropContrast
                    }
                }
            }

            // A disabled animated backdrop is visually a still image. Once the
            // representative frame exists, render that image and release FFmpeg
            // instead of retaining a paused fullscreen decoder indefinitely.
            Image {
                id: frozenVideoWallpaper
                anchors.fill: parent
                anchors.margins: backdropContentClip.mediaMargin
                visible: !backdropWindow.useAuroraStyle && backdropWindow.useFrozenVideoFrame && !wallpaper.visible
                source: visible ? backdropWindow.frozenVideoFramePath : ""
                fillMode: backdropWindow.imageFillMode
                horizontalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                verticalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                asynchronous: true
                cache: false
                smooth: true
                sourceSize: backdropWindow.backdropSourceSize

                layer.enabled: visible && Appearance.effectsEnabled
                    && backdropWindow.enableAnimatedBlur
                    && backdropWindow.backdropBlurRadius > 0
                layer.effect: MultiEffect {
                    blurEnabled: true
                    blur: (backdropWindow.backdropBlurRadius * Math.max(0, Math.min(1, backdropWindow.thumbnailBlurStrength / 100))) / 100.0
                    blurMax: 64
                    saturation: backdropWindow.backdropSaturation
                    contrast: backdropWindow.backdropContrast
                }
            }

            // Video wallpaper. Keep the decoder only while animation is enabled,
            // or briefly while the cached still frame is being generated.
            Loader {
                id: backdropVideoLoader
                anchors.fill: parent
                anchors.margins: backdropContentClip.mediaMargin
                active: !backdropWindow.useAuroraStyle && !backdropWindow.useFrozenVideoFrame
                    && (backdropWindow.wallpaperIsVideo || wallpaper.retainedVideoSource !== "")
                asynchronous: false
                sourceComponent: VideoCrossfader {
                    id: videoWallpaper
                    anchors.fill: parent
                    externalTransitionOwned: true
                    visible: !backdropWindow.useAuroraStyle && !backdropWindow.useFrozenVideoFrame
                        && (backdropWindow.wallpaperIsVideo || wallpaper.retainedVideoSource !== "")
                    source: {
                        // The Aurora branch owns its own player. Keep this pipeline
                        // completely unloaded while that style is visible.
                        if (backdropWindow.useAuroraStyle || backdropWindow.useFrozenVideoFrame) return "";
                        if (backdropWindow.wallpaperIsVideo) return backdropWindow.wallpaperPathRaw;
                        return wallpaper.retainedVideoSource;
                    }
                    fillMode: backdropWindow.videoFillMode
                    enableTransitions: Config.options?.background?.transition?.enable ?? true
                    transitionBaseDuration: Config.options?.background?.transition?.duration ?? 800
                    shouldPlay: visible && backdropWindow.enableAnimation && !GlobalStates.screenLocked && !Appearance._gameModeActive && !Wallpapers.batteryPauseActive
                    onSlotFrameReady: (normalizedSource, _slotIndex, _frameSize) => wallpaper.notifyExternalMediaReady(normalizedSource)
                    onSlotMediaError: (normalizedSource) => wallpaper.notifyExternalMediaError(normalizedSource)

                    layer.enabled: visible && Appearance.effectsEnabled
                        && backdropWindow.enableAnimatedBlur
                        && backdropWindow.backdropBlurRadius > 0
                    layer.effect: MultiEffect {
                        blurEnabled: true
                        blur: (backdropWindow.backdropBlurRadius * Math.max(0, Math.min(1, backdropWindow.thumbnailBlurStrength / 100))) / 100.0
                        blurMax: 64
                        saturation: backdropWindow.backdropSaturation
                        contrast: backdropWindow.backdropContrast
                    }
                }
            }

            // Aurora-style blur (same as sidebars)
            Image {
                id: auroraWallpaper
                anchors.fill: parent
                anchors.margins: backdropContentClip.mediaMargin
                fillMode: backdropWindow.imageFillMode
                horizontalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                verticalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                source: (backdropWindow.useAuroraStyle && !backdropWindow.wallpaperIsGif && !backdropWindow.wallpaperIsVideo)
                    ? wallpaper.source : ""
                asynchronous: true
                cache: false
                smooth: true
                mipmap: false
                visible: backdropWindow.useAuroraStyle && status === Image.Ready && !backdropWindow.wallpaperIsGif && !backdropWindow.wallpaperIsVideo
                // Aurora is always blurred at full strength, so both the decoded
                // source and the effect's own texture run at reduced resolution. The
                // blur radius is scaled with them, keeping the visible blur identical.
                sourceSize: backdropWindow.fillMode === "tile"
                    ? backdropWindow.backdropTileSize
                    : (backdropWindow.fillMode === "center"
                        ? Qt.size(0, 0)
                        : Qt.size(
                            Math.round((backdropWindow.screen?.width ?? 1920) * 0.5),
                            Math.round((backdropWindow.screen?.height ?? 1080) * 0.5)))

                layer.enabled: visible && Appearance.effectsEnabled
                layer.smooth: true
                layer.textureSize: Qt.size(Math.max(64, Math.round(width * 0.25)), Math.max(64, Math.round(height * 0.25)))
                layer.effect: MultiEffect {
                    source: auroraWallpaper
                    anchors.fill: source
                    saturation: Appearance.angelEverywhere
                        ? Appearance.angel.blurSaturation
                        : (Appearance.effectsEnabled ? 0.2 : 0)
                    blurEnabled: Appearance.effectsEnabled
                    blurMax: 32
                    blur: Appearance.effectsEnabled ? 1 : 0
                }
            }
            
            // Aurora-style for GIFs
            AnimatedImage {
                id: auroraGifWallpaper
                anchors.fill: parent
                anchors.margins: backdropContentClip.mediaMargin
                fillMode: backdropWindow.imageFillMode
                horizontalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                verticalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                sourceSize: (backdropWindow.fillMode === "tile" && backdropWindow.backdropTileSize.width > 0 && backdropWindow.backdropTileSize.height > 0)
                    ? backdropWindow.backdropTileSize
                    : undefined
                source: (backdropWindow.useAuroraStyle && backdropWindow.wallpaperIsGif && backdropWindow.wallpaperPathRaw)
                    ? (backdropWindow.wallpaperPathRaw.startsWith("file://")
                        ? backdropWindow.wallpaperPathRaw
                        : "file://" + backdropWindow.wallpaperPathRaw)
                    : ""
                asynchronous: true
                cache: false
                smooth: true
                mipmap: false
                visible: backdropWindow.useAuroraStyle && backdropWindow.wallpaperIsGif
                playing: visible && backdropWindow.enableAnimation && !GlobalStates.screenLocked && !Appearance._gameModeActive && !Wallpapers.batteryPauseActive

                layer.enabled: visible && Appearance.effectsEnabled
                    && backdropWindow.enableAnimatedBlur
                layer.effect: MultiEffect {
                    source: auroraGifWallpaper
                    anchors.fill: source
                    saturation: Appearance.angelEverywhere
                        ? Appearance.angel.blurSaturation
                        : (Appearance.effectsEnabled ? 0.2 : 0)
                    blurEnabled: Appearance.effectsEnabled
                    blurMax: 64
                    blur: Appearance.effectsEnabled ? 1 : 0
                }
            }

            Image {
                id: auroraFrozenVideoWallpaper
                anchors.fill: parent
                anchors.margins: backdropContentClip.mediaMargin
                visible: backdropWindow.useAuroraStyle && backdropWindow.useFrozenVideoFrame
                source: visible ? backdropWindow.frozenVideoFramePath : ""
                fillMode: backdropWindow.imageFillMode
                horizontalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                verticalAlignment: backdropWindow.fillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                asynchronous: true
                cache: false
                smooth: true
                sourceSize: backdropWindow.fillMode === "tile"
                    ? backdropWindow.backdropTileSize
                    : (backdropWindow.fillMode === "center"
                        ? Qt.size(0, 0)
                        : Qt.size(
                            Math.round((backdropWindow.screen?.width ?? 1920) * 0.5),
                            Math.round((backdropWindow.screen?.height ?? 1080) * 0.5)))

                layer.enabled: visible && Appearance.effectsEnabled
                layer.smooth: true
                layer.textureSize: Qt.size(Math.max(64, Math.round(width * 0.25)), Math.max(64, Math.round(height * 0.25)))
                layer.effect: MultiEffect {
                    source: auroraFrozenVideoWallpaper
                    anchors.fill: source
                    saturation: Appearance.angelEverywhere
                        ? Appearance.angel.blurSaturation
                        : (Appearance.effectsEnabled ? 0.2 : 0)
                    blurEnabled: Appearance.effectsEnabled
                    blurMax: 64
                    blur: Appearance.effectsEnabled ? 1 : 0
                }
            }

            // Aurora-style for Videos
            Loader {
                anchors.fill: parent
                anchors.margins: backdropContentClip.mediaMargin
                active: backdropWindow.useAuroraStyle && backdropWindow.wallpaperIsVideo
                    && !backdropWindow.useFrozenVideoFrame
                sourceComponent: Video {
                    id: auroraVideoWallpaper
                    anchors.fill: parent
                    visible: backdropWindow.useAuroraStyle && backdropWindow.wallpaperIsVideo
                        && !backdropWindow.useFrozenVideoFrame
                    source: {
                        // Do not borrow videoWallpaper.source: that kept the hidden
                        // non-Aurora MediaPlayer loaded as a second decoder.
                        if (!auroraVideoWallpaper.visible) return "";
                        const path = backdropWindow.wallpaperPathRaw;
                        if (!path) return "";
                        return path.startsWith("file://") ? path : ("file://" + path);
                    }
                    fillMode: backdropWindow.videoFillMode
                    loops: MediaPlayer.Infinite
                    muted: true
                    autoPlay: true

                    readonly property bool shouldPlay: backdropWindow.enableAnimation && !GlobalStates.screenLocked && !Appearance._gameModeActive && !Wallpapers.batteryPauseActive

                    function pauseAndShowFirstFrame() {
                        pause()
                        seek(0)
                    }

                    onPlaybackStateChanged: {
                        if (playbackState === MediaPlayer.PlayingState && !shouldPlay) {
                            pauseAndShowFirstFrame()
                        }
                        if (playbackState === MediaPlayer.StoppedState && visible && shouldPlay) {
                            play()
                        }
                    }

                    onShouldPlayChanged: {
                        if (visible && backdropWindow.wallpaperIsVideo) {
                            if (shouldPlay) play()
                            else pauseAndShowFirstFrame()
                        }
                    }

                    onVisibleChanged: {
                        if (visible && backdropWindow.wallpaperIsVideo) {
                            if (shouldPlay) play()
                            else pauseAndShowFirstFrame()
                        } else {
                            pause()
                        }
                    }

                    layer.enabled: visible && Appearance.effectsEnabled
                        && backdropWindow.enableAnimatedBlur
                    layer.effect: MultiEffect {
                        source: auroraVideoWallpaper
                        anchors.fill: source
                        saturation: Appearance.angelEverywhere
                            ? Appearance.angel.blurSaturation
                            : (Appearance.effectsEnabled ? 0.2 : 0)
                        blurEnabled: Appearance.effectsEnabled
                        blurMax: 64
                        blur: Appearance.effectsEnabled ? 1 : 0
                    }
                }
            }
                    }
                }
            }

            // Aurora-style color overlay
            Rectangle {
                anchors.fill: parent
                visible: backdropWindow.useAuroraStyle
                color: CF.ColorUtils.transparentize(
                    (backdropWindow.blendedColors?.colLayer0 ?? Appearance.colors.colLayer0Base), 
                    backdropWindow.auroraOverlayOpacity
                )
            }

            // Legacy dim overlay (non-aurora)
            Rectangle {
                anchors.fill: parent
                visible: !backdropWindow.useAuroraStyle
                color: "black"
                opacity: backdropWindow.backdropDim / 100.0
            }

            // Vignette effect at bar level
            Rectangle {
                id: barVignette
                readonly property bool isVertical: Config.options?.bar?.vertical ?? false
                readonly property bool isBarAtTop: !isVertical && !(Config.options?.bar?.bottom ?? false)
                readonly property bool isBarAtLeft: isVertical && !(Config.options?.bar?.bottom ?? false)
                readonly property bool barVignetteEnabled: Config.options?.bar?.vignette?.enabled ?? false
                readonly property real barVignetteIntensity: Config.options?.bar?.vignette?.intensity ?? 0.6
                readonly property real barVignetteRadius: Config.options?.bar?.vignette?.radius ?? 0.5

                anchors {
                    left: isVertical ? (isBarAtLeft ? parent.left : undefined) : parent.left
                    right: isVertical ? (isBarAtLeft ? undefined : parent.right) : parent.right
                    top: isVertical ? parent.top : (isBarAtTop ? parent.top : undefined)
                    bottom: isVertical ? parent.bottom : (isBarAtTop ? undefined : parent.bottom)
                }

                width: isVertical ? Math.max(200, backdropWindow.modelData.width * barVignetteRadius) : undefined
                height: isVertical ? undefined : Math.max(200, backdropWindow.modelData.height * barVignetteRadius)
                visible: barVignetteEnabled
                
                gradient: Gradient {
                    orientation: barVignette.isVertical ? Gradient.Horizontal : Gradient.Vertical
                    
                    GradientStop { 
                        position: 0.0
                        color: (barVignette.isBarAtTop || barVignette.isBarAtLeft)
                            ? Qt.rgba(0, 0, 0, barVignette.barVignetteIntensity)
                            : "transparent"
                    }
                    GradientStop { 
                        position: barVignette.barVignetteRadius
                        color: "transparent"
                    }
                    GradientStop { 
                        position: 1.0
                        color: (barVignette.isBarAtTop || barVignette.isBarAtLeft)
                            ? "transparent"
                            : Qt.rgba(0, 0, 0, barVignette.barVignetteIntensity)
                    }
                }
            }
            
            // Legacy vignette effect (bottom gradient)
            Rectangle {
                anchors.fill: parent
                visible: backdropWindow.vignetteEnabled
                gradient: Gradient {
                    GradientStop { position: 0.0; color: "transparent" }
                    GradientStop { position: backdropWindow.vignetteRadius; color: "transparent" }
                    GradientStop { position: 1.0; color: Qt.rgba(0, 0, 0, backdropWindow.vignetteIntensity) }
                }
            }
        }
            }
        }
    }
}
