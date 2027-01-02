pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Effects
import QtQuick.Layouts
import QtMultimedia
import Qt5Compat.GraphicalEffects
import Quickshell
import Quickshell.Services.UPower
import Quickshell.Services.Mpris
import Quickshell.Services.Notifications
import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import qs.modules.background.widgets.clock as BackgroundClock

/**
 * Abyss Atelier Lockscreen
 *
 * Sculpted gallery passe-partout lockscreen in Abyss Style:
 * - Outer stepped tonal Abyss mat framing a pure, borderless rounded artwork viewport
 * - Architectural top mat header rail strictly outside the wallpaper (live lock beacon,
 *   centered contextual status slot for Caps Lock / Keep Awake / PAM verifying / errors /
 *   power cancel, and hairline system telemetry)
 * - Sculpted organic Abyss concave arch emerging seamlessly from the bottom mat with a
 *   living horizon accent filament cradling the exact screen-centered Auth Capsule
 * - Curatorial bottom gallery plaque: bold tabular clock + Abyss vertical accent rule +
 *   uppercase tracked weekday/date + optional weather left; screen-centered Auth Capsule;
 *   compositor session stamp + virtual keyboard & tactile power controls right
 */
MouseArea {
    id: root
    required property LockContext context

    // Views: "clock" (ambient framed artwork) | "login" (focused auth pill)
    property string currentView: "clock"
    readonly property bool showLoginView: currentView === "login"
    property bool hasAttemptedUnlock: false
    property bool oskVisible: false
    onOskVisibleChanged: {
        if (!root.oskVisible) {
            if (lockKeyboardLoader.item)
                lockKeyboardLoader.item.resetModifiers()
        } else {
            root.closeTopDrawers()
        }
    }
    onHasActiveMediaChanged: {
        if (root.hasActiveMedia)
            MediaArtwork.refresh()
        else {
            root.mediaDrawerPinned = false
            root._mediaHoverOpen = false
        }
    }
    onHasAuthRibbonContentChanged: {
        if (root.hasAuthRibbonContent)
            root.closeTopDrawers()
    }
    onHasLockNotificationsChanged: {
        if (!root.hasLockNotifications) {
            root.notifDrawerPinned = false
            root._notifHoverOpen = false
        }
    }
    property bool passwordRevealed: false
    property bool ctrlHeld: false

    readonly property bool _fadeOnlyPowerProfile: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
        ? Boolean(AbyssRenderPolicy.fadeOnlyAnimations ?? AbyssRenderPolicy.powerSaver ?? false)
        : false

    // User configuration bindings (all Config.options.lock.* keys honored)
    readonly property bool requirePasswordToPower: Config.options?.lock?.security?.requirePasswordToPower ?? false
    readonly property bool blurEnabled: Config.options?.lock?.blur?.enable ?? true
    readonly property bool useSafeBlurPipeline: CompositorService.isNiri
    readonly property real blurAmount: 0.35
    readonly property real blurRadius: Config.options?.lock?.blur?.radius ?? 100
    readonly property real blurZoom: Config.options?.lock?.blur?.extraZoom ?? 1.04
    readonly property bool enableAnimation: Config.options?.lock?.enableAnimation ?? false
    readonly property bool statusEnabled: Config.options?.lock?.status?.enable ?? true
    readonly property bool showLockedText: Config.options?.lock?.showLockedText ?? true
    readonly property string clockStyle: Config.options?.lock?.clock?.style ?? "default"
    readonly property bool showWeather: Config.options?.lock?.widgets?.weather ?? true
    readonly property bool showMedia: Config.options?.lock?.widgets?.media ?? true
    readonly property bool showPowerButtons: Config.options?.lock?.widgets?.powerButtons ?? true
    readonly property bool showHintText: Config.options?.lock?.widgets?.hintText ?? true
    readonly property bool dimEnabled: Config.options?.lock?.dim?.enable ?? false
    readonly property real dimOpacity: Config.options?.lock?.dim?.opacity ?? 0.25
    readonly property bool lockNotifEnabled: Config.options?.lock?.notifications?.enable ?? false
    readonly property string lockNotifPosition: {
        const pos = Config.options?.lock?.notifications?.position ?? "auto"
        if (pos === "auto")
            return "right"
        return pos
    }
    readonly property bool hasLockNotifications: root.lockNotifEnabled && Notifications.appNameList.length > 0

    // Responsive gallery passepartout geometry
    readonly property bool narrowPlaque: root.width < 980 || (DateTime.time.length >= 9 && root.width < 1080)
    readonly property bool ultraNarrowPlaque: root.width < 840
    readonly property bool compactHeight: root.height < 720
    readonly property bool ultraCompactOsk: root.oskVisible && root.height < 760
    readonly property bool tightOsk: root.oskVisible && root.height < 680
    readonly property bool showElevatedClock: false

    // Transient top-edge media & notification drawer states (wallpaper geometry never changes)
    property bool mediaDrawerPinned: false
    property bool _mediaHoverOpen: false
    property bool notifDrawerPinned: false
    property bool _notifHoverOpen: false

    readonly property bool hasAuthRibbonContent: root.context.unlockInProgress
        || GlobalStates.screenUnlockFailed
        || root.context.targetAction !== LockContext.ActionEnum.Unlock
        || KeyboardIndicators.capsLock
        || (root.ctrlHeld && root.showLoginView)
    readonly property bool topMediaEligible: root.hasActiveMedia && !root.oskVisible && !root.hasAuthRibbonContent
    readonly property bool mediaDrawerOpen: root.topMediaEligible && (root.mediaDrawerPinned || root._mediaHoverOpen)
    readonly property bool notifChipVisible: root.hasLockNotifications && !root.oskVisible
    readonly property bool notifDrawerOpen: root.notifChipVisible && !root.hasAuthRibbonContent && (root.notifDrawerPinned || root._notifHoverOpen)
    readonly property bool showTopMatHeader: root.statusEnabled || root.hasAuthRibbonContent || root.hasActiveMedia || root.hasLockNotifications
    readonly property bool compactTopAuthCopy: root.width < 1120 || Appearance.fontSizeScale > 1.25

    readonly property real matSide: Math.round(Math.max(14, Math.min(26, root.width * 0.015)))
    readonly property real matGap: Math.round(Math.max(10, Math.min(18, root.matSide * 0.72)))
    readonly property real matTop: root.showTopMatHeader
        ? (root.compactHeight || root.ultraCompactOsk ? 38 : 44)
        : Math.round(Math.max(14, Math.min(22, root.height * 0.018)))
    readonly property real frameRadius: Math.max(18, Math.min(28, Appearance.rounding.windowRounding))
    readonly property real edgeMargin: root.matSide
    readonly property real topIslandMargin: 0
    readonly property real bottomPlaqueHeight: root.narrowPlaque
        ? Math.round(Math.max(114, Math.min(138, 122 * Math.min(1.18, Appearance.fontSizeScale))))
        : Math.round(Math.max(76, Math.min(98, 84 * Math.min(1.18, Appearance.fontSizeScale))))
    readonly property real artworkBottomY: root.height - root.bottomPlaqueHeight
    readonly property real innerMatSpanW: Math.max(200, root.width - root.matSide * 2)
    readonly property real innerMatSpanH: Math.max(120, root.artworkBottomY - root.matTop)
    readonly property real artworkX: root.matSide
    readonly property real artworkWidth: root.innerMatSpanW
    readonly property real artworkHeight: root.innerMatSpanH

    // Abyss stepped solid tonal palette (Dark + Light WCAG >= 5.0 guaranteed)
    readonly property color _baseCanvas: Appearance.colors.colLayer0Base
    readonly property bool _isLightSurface: Qt.color(root._baseCanvas).hslLightness > 0.52
    readonly property int _stepDir: root._isLightSurface
        ? (Qt.color(root._baseCanvas).hslLightness > 0.86 ? -1 : 1)
        : 1
    readonly property color surfaceMat: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.012, 1.03)
    readonly property color surfaceCardSolid: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.026, 1.05)
    readonly property color surfaceCard: ColorUtils.applyAlpha(root.surfaceCardSolid, 0.92)
    readonly property color surfaceCapsuleSolid: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.032, 1.06)
    readonly property color surfaceCapsule: ColorUtils.applyAlpha(root.surfaceCapsuleSolid, 0.88)
    readonly property color surfaceControl: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.050, 1.08)
    readonly property color surfaceControlHover: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.080, 1.10)
    readonly property color surfaceControlActive: ColorUtils.tonalStep(root._baseCanvas, root._stepDir * 0.110, 1.12)
    readonly property color surfaceHairline: Qt.alpha(Appearance.colors.colOutlineVariant, root._isLightSurface ? 0.54 : 0.38)
    readonly property color surfaceText: ColorUtils.ensureReadable(Appearance.colors.colOnSurface, root.surfaceMat, 5.4)
    readonly property color surfaceSubtext: ColorUtils.ensureReadable(Appearance.colors.colOnSurfaceVariant, root.surfaceMat, 4.5)
    readonly property color accentFill: ColorUtils.ensureContrastSurface(Appearance.colors.colPrimary, !root._isLightSurface, 5.15)
    readonly property color accentFillHover: ColorUtils.tonalStep(root.accentFill, root._isLightSurface ? -0.04 : 0.04, 1.04)
    readonly property color accentInk: ColorUtils.ensureReadable(Appearance.colors.colOnPrimary, root.accentFill, 5.1)
    readonly property color errorSurface: ColorUtils.ensureContrastSurface(Appearance.colors.colErrorContainer, !root._isLightSurface, 5.15)
    readonly property color errorInk: ColorUtils.ensureReadable(Appearance.colors.colOnErrorContainer, root.errorSurface, 5.1)
    readonly property color tertiarySurface: ColorUtils.ensureContrastSurface(Appearance.colors.colTertiaryContainer, !root._isLightSurface, 5.15)
    readonly property color tertiaryInk: ColorUtils.ensureReadable(Appearance.colors.colOnTertiaryContainer, root.tertiarySurface, 5.1)

    readonly property bool hasActiveMedia: root.showMedia
        && MprisController.activePlayer !== null
        && MprisController.activePlayer.playbackState !== MprisPlaybackState.Stopped
        && Boolean(MprisController.activePlayer.trackTitle && MprisController.activePlayer.trackTitle.length > 0)

    readonly property string compositorSessionLabel: CompositorService.isNiri
        ? "Niri"
        : (CompositorService.isHyprland ? "Hyprland" : "Wayland")

    readonly property string lockStateText: {
        if (root.context.unlockInProgress)
            return Translation.tr("Verifying")
        if (GlobalStates.screenUnlockFailed)
            return Translation.tr("Try again")
        if (root.context.targetAction === LockContext.ActionEnum.Poweroff)
            return Translation.tr("Shut down")
        if (root.context.targetAction === LockContext.ActionEnum.Reboot)
            return Translation.tr("Restart")
        if (root.ctrlHeld && root.showLoginView)
            return Translation.tr("Keep awake")
        return Translation.tr("Locked")
    }

    readonly property string lockStateIcon: {
        if (root.context.unlockInProgress)
            return "hourglass_top"
        if (GlobalStates.screenUnlockFailed)
            return "error"
        if (root.context.targetAction === LockContext.ActionEnum.Poweroff)
            return "power_settings_new"
        if (root.context.targetAction === LockContext.ActionEnum.Reboot)
            return "restart_alt"
        if (root.ctrlHeld && root.showLoginView)
            return "emoji_food_beverage"
        return "lock"
    }

    function safeLockNotificationImage(source): string {
        const value = String(source ?? "")
        return value.startsWith("image://qsimage/") ? "" : value
    }

    // Wallpaper path resolution (multi-monitor aware + per-wallpaper overrides)
    readonly property string _wallpaperSource: WallpaperListener.wallpaperPathForScreen(root.QsWindow?.window?.screen ?? null)
    readonly property string _wallpaperThumbnail: Config.options?.background?.thumbnailPath ?? ""
    readonly property var _wallpaperOverrides: WallpaperOverrides.resolvedFor(root._wallpaperSource)
    readonly property string _wallpaperFillMode: String(root._wallpaperOverrides?.fillMode ?? (Config.options?.background?.fillMode ?? "fill"))
    readonly property bool _wallpaperFlipH: Boolean(root._wallpaperOverrides?.flipH ?? false)
    readonly property bool _wallpaperFlipV: Boolean(root._wallpaperOverrides?.flipV ?? false)
    readonly property var _wallpaperPanOpts: root._wallpaperOverrides?.pan ?? ({})
    readonly property real _wallpaperPanX: WallpaperOverrides.clampNumber(root._wallpaperPanOpts.x, -1.0, 1.0, 0.0)
    readonly property real _wallpaperPanY: WallpaperOverrides.clampNumber(root._wallpaperPanOpts.y, -1.0, 1.0, 0.0)
    readonly property real _wallpaperPanZoom: WallpaperOverrides.clampNumber(root._wallpaperPanOpts.zoom, 1.0, 3.0, 1.0)
    readonly property bool _wallpaperHasPan: root._wallpaperFillMode === "fill"
        && (root._wallpaperPanX !== 0.0 || root._wallpaperPanY !== 0.0 || root._wallpaperPanZoom !== 1.0)
    readonly property var _wallpaperGradingOpts: root._wallpaperOverrides?.grading ?? ({})
    readonly property bool _wallpaperHasGrading: WallpaperOverrides.hasActiveGrading(root._wallpaperOverrides)
    readonly property bool _wallpaperGradeAllowed: root._wallpaperHasGrading
        && Quickshell.env("QT_QUICK_BACKEND") !== "software"
        && root.GraphicsInfo.api !== GraphicsInfo.Software
        && root.GraphicsInfo.api !== GraphicsInfo.Null
    readonly property bool _blurShaderAllowed: root.blurEnabled
        && Quickshell.env("QT_QUICK_BACKEND") !== "software"
        && root.GraphicsInfo.api !== GraphicsInfo.Software
        && root.GraphicsInfo.api !== GraphicsInfo.Null
    readonly property string _tileDimPath: wallpaperIsGif ? _wallpaperSource : _staticWallpaperPath
    readonly property var _tileDims: _wallpaperFillMode === "tile"
        ? Wallpapers.wallpaperDimensionsFor(_tileDimPath) : null
    readonly property var _panDims: _wallpaperHasPan
        ? Wallpapers.wallpaperDimensionsFor(_tileDimPath) : null
    readonly property size _tileSourceSize: Wallpapers.tileSourceSizeFor(
        _tileDims?.width ?? Math.max(1, Math.round(root.width || 1920)),
        _tileDims?.height ?? Math.max(1, Math.round(root.height || 1080)),
        Math.max(1, Math.round(root.width || 1920)),
        Math.max(1, Math.round(root.height || 1080)),
        true)
    on_WallpaperFillModeChanged: if (_wallpaperFillMode === "tile" && _tileDimPath) Wallpapers.ensureWallpaperDimensions(_tileDimPath)
    on_WallpaperHasPanChanged: if (_wallpaperHasPan && _tileDimPath) Wallpapers.ensureWallpaperDimensions(_tileDimPath)
    on_TileDimPathChanged: if ((_wallpaperFillMode === "tile" || _wallpaperHasPan) && _tileDimPath) Wallpapers.ensureWallpaperDimensions(_tileDimPath)
    readonly property int _imageFillMode: _wallpaperFillMode === "fit" ? Image.PreserveAspectFit
        : _wallpaperFillMode === "tile" ? Image.Tile
        : _wallpaperFillMode === "center" ? Image.Pad
        : Image.PreserveAspectCrop
    readonly property int _videoFillMode: _wallpaperFillMode === "fit" ? VideoOutput.PreserveAspectFit : VideoOutput.PreserveAspectCrop
    readonly property bool wallpaperIsVideo: WallpaperListener.isVideoPath(_wallpaperSource)
    readonly property bool wallpaperIsGif: WallpaperListener.isGifPath(_wallpaperSource)
    readonly property string _staticWallpaperPath: {
        if (!_wallpaperSource)
            return ""
        if (wallpaperIsVideo || wallpaperIsGif) {
            void Wallpapers.videoFirstFrames
            const ff = wallpaperIsVideo ? Wallpapers.getVideoFirstFramePath(_wallpaperSource) : ""
            if (ff) return ff.startsWith("file://") ? ff : ("file://" + ff)
            return _wallpaperThumbnail || _wallpaperSource
        }
        return _wallpaperSource
    }
    Component {
        id: lockWallpaperGradeComponent
        ShaderEffect {
            readonly property var _gr: WallpaperOverrides.resolvedGrading(root._wallpaperGradingOpts)
            property variant source
            property real brightness: _gr.brightness
            property real contrast: _gr.contrast
            property real saturation: _gr.saturation
            property real hueRad: _gr.hue * Math.PI / 180.0
            property real tintStrength: _gr.tintStrength
            property real vignette: _gr.vignette
            property color tintColor: Appearance.colors.colPrimary
            fragmentShader: Qt.resolvedUrl("../background/shaders/WallpaperGrade.frag.qsb")
        }
    }

    // =========================================================================
    // LAYER 0: OUTER ABYSS PASSEPARTOUT MAT
    // =========================================================================

    Rectangle {
        id: passepartoutMat
        objectName: "lockPassepartoutMat"
        anchors.fill: parent
        color: root.surfaceMat
        z: -5

        // Architectural side mat registration ticks (strictly outside wallpaper)
        Rectangle {
            visible: root.matSide >= 16 && !root.narrowPlaque
            x: Math.round((root.matSide - width) / 2)
            y: Math.round(artworkFrame.y + (artworkFrame.height - height) / 2)
            width: 2
            height: root.showLoginView || loginPasswordField.activeFocus ? 44 : 24
            radius: 1
            color: GlobalStates.screenUnlockFailed
                ? Appearance.colors.colError
                : (root.showLoginView || loginPasswordField.activeFocus ? root.accentFill : root.surfaceHairline)
            opacity: root.showLoginView || loginPasswordField.activeFocus ? 0.72 : 0.45

            Behavior on height {
                enabled: Appearance.animationsEnabled && !root._fadeOnlyPowerProfile
                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
            }
            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation { duration: 180 }
            }
        }

        Rectangle {
            visible: root.matSide >= 16 && !root.narrowPlaque
            x: Math.round(root.width - root.matSide + (root.matSide - width) / 2)
            y: Math.round(artworkFrame.y + (artworkFrame.height - height) / 2)
            width: 2
            height: root.showLoginView || loginPasswordField.activeFocus ? 44 : 24
            radius: 1
            color: GlobalStates.screenUnlockFailed
                ? Appearance.colors.colError
                : (root.showLoginView || loginPasswordField.activeFocus ? root.accentFill : root.surfaceHairline)
            opacity: root.showLoginView || loginPasswordField.activeFocus ? 0.72 : 0.45

            Behavior on height {
                enabled: Appearance.animationsEnabled && !root._fadeOnlyPowerProfile
                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
            }
            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation { duration: 180 }
            }
        }
    }

    // =========================================================================
    // LAYER 0.5: FRAMED ROUNDED ARTWORK VIEWPORT (Pure Borderless — Zero Bars Inside)
    // =========================================================================

    Item {
        id: artworkFrame
        objectName: "lockArtworkFrame"
        x: root.artworkX
        y: root.matTop
        width: root.artworkWidth
        height: root.artworkHeight
        z: 0

        // Clipped rounded artwork canvas
        Item {
            id: artworkCanvas
            anchors.fill: parent
            clip: true
            layer.enabled: Quickshell.env("QT_QUICK_BACKEND") !== "software" && visible
                && root.GraphicsInfo.api !== GraphicsInfo.Software
                && root.GraphicsInfo.api !== GraphicsInfo.Null
            layer.effect: OpacityMask {
                maskSource: Rectangle {
                    width: artworkCanvas.width
                    height: artworkCanvas.height
                    radius: root.frameRadius
                }
            }

            readonly property real _naturalW: Number(root._panDims?.width ?? 0) > 0
                ? Number(root._panDims.width)
                : (backgroundWallpaper.implicitWidth > 0 ? backgroundWallpaper.implicitWidth
                    : (backgroundWallpaperSource.implicitWidth > 0 ? backgroundWallpaperSource.implicitWidth
                        : Math.max(1, artworkCanvas.width)))
            readonly property real _naturalH: Number(root._panDims?.height ?? 0) > 0
                ? Number(root._panDims.height)
                : (backgroundWallpaper.implicitHeight > 0 ? backgroundWallpaper.implicitHeight
                    : (backgroundWallpaperSource.implicitHeight > 0 ? backgroundWallpaperSource.implicitHeight
                        : Math.max(1, artworkCanvas.height)))
            readonly property real _baseScale: Math.max(
                Math.max(1, artworkCanvas.width) / Math.max(1, _naturalW),
                Math.max(1, artworkCanvas.height) / Math.max(1, _naturalH))
            readonly property real _panW: root._wallpaperHasPan ? (_naturalW * _baseScale * root._wallpaperPanZoom) : artworkCanvas.width
            readonly property real _panH: root._wallpaperHasPan ? (_naturalH * _baseScale * root._wallpaperPanZoom) : artworkCanvas.height
            readonly property real _excessX: Math.max(0, _panW - artworkCanvas.width)
            readonly property real _excessY: Math.max(0, _panH - artworkCanvas.height)
            readonly property real _panOffX: root._wallpaperHasPan ? (-(_excessX * 0.5) + (root._wallpaperPanX * (_excessX * 0.5))) : 0
            readonly property real _panOffY: root._wallpaperHasPan ? (-(_excessY * 0.5) + (root._wallpaperPanY * (_excessY * 0.5))) : 0

            Rectangle {
                anchors.fill: parent
                color: ColorUtils.tonalStep(root.surfaceMat, root._isLightSurface ? -0.05 : 0.05, 1.06)
            }

            // Direct pipeline (!useSafeBlurPipeline): pan -> WallpaperGrade -> flip -> blur/zoom
            Item {
                id: lockDirectHost
                anchors.fill: parent
                visible: !root.useSafeBlurPipeline
                clip: true

                Item {
                    id: lockDirectPanHost
                    x: artworkCanvas._panOffX
                    y: artworkCanvas._panOffY
                    width: artworkCanvas._panW
                    height: artworkCanvas._panH

                    Item {
                        id: lockDirectBlurHost
                        anchors.fill: parent
                        layer.enabled: root._blurShaderAllowed && lockDirectHost.visible && visible && width > 0 && height > 0
                        layer.effect: FastBlur {
                            radius: root.blurRadius
                        }
                        transform: Scale {
                            origin.x: lockDirectBlurHost.width / 2
                            origin.y: lockDirectBlurHost.height / 2
                            xScale: root.blurEnabled ? root.blurZoom : 1
                            yScale: root.blurEnabled ? root.blurZoom : 1
                        }

                        Item {
                            id: lockDirectGradedHost
                            anchors.fill: parent
                            layer.enabled: root._wallpaperGradeAllowed && lockDirectHost.visible && visible && width > 0 && height > 0
                            layer.smooth: true
                            layer.effect: lockWallpaperGradeComponent

                            Item {
                                id: lockDirectMediaHost
                                anchors.fill: parent
                                transform: Scale {
                                    origin.x: lockDirectMediaHost.width / 2
                                    origin.y: lockDirectMediaHost.height / 2
                                    xScale: root._wallpaperFlipH ? -1 : 1
                                    yScale: root._wallpaperFlipV ? -1 : 1
                                }

                                Image {
                                    id: backgroundWallpaper
                                    anchors.fill: parent
                                    source: root.useSafeBlurPipeline ? "" : root._staticWallpaperPath
                                    fillMode: root._imageFillMode
                                    horizontalAlignment: root._wallpaperFillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                                    verticalAlignment: root._wallpaperFillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                                    asynchronous: true
                                    sourceSize: root._wallpaperFillMode === "tile"
                                        ? root._tileSourceSize
                                        : (root._wallpaperFillMode === "center"
                                            ? Qt.size(0, 0)
                                            : Qt.size(Math.max(1, Math.round(root.width)), Math.max(1, Math.round(root.height))))
                                    cache: false
                                    visible: !root.wallpaperIsGif && !root.wallpaperIsVideo && !root.useSafeBlurPipeline
                                    onStatusChanged: {
                                        if (status === Image.Error)
                                            console.error("[LockSurface] Image load error:", source)
                                    }
                                }

                                AnimatedImage {
                                    id: gifWallpaper
                                    anchors.fill: parent
                                    visible: root.wallpaperIsGif && !root.useSafeBlurPipeline
                                    source: (root.wallpaperIsGif && !root.useSafeBlurPipeline) ? root._wallpaperSource : ""
                                    fillMode: root._imageFillMode
                                    horizontalAlignment: root._wallpaperFillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                                    verticalAlignment: root._wallpaperFillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                                    sourceSize: (root._wallpaperFillMode === "tile" && root._tileSourceSize.width > 0 && root._tileSourceSize.height > 0)
                                        ? root._tileSourceSize
                                        : undefined
                                    asynchronous: true
                                    cache: false
                                    playing: visible && root.enableAnimation && !Wallpapers.batteryPauseActive
                                    onStatusChanged: {
                                        if (status === Image.Error)
                                            console.error("[LockSurface] GIF load error:", source)
                                    }
                                }

                                Loader {
                                    anchors.fill: parent
                                    active: root.wallpaperIsVideo && !root.useSafeBlurPipeline
                                    asynchronous: Quickshell.env("QT_QUICK_BACKEND") !== "software" && status !== Loader.Ready
                                    sourceComponent: Video {
                                        id: videoWallpaper
                                        anchors.fill: parent
                                        visible: root.wallpaperIsVideo && !root.useSafeBlurPipeline
                                        source: {
                                            if (!root.wallpaperIsVideo || root.useSafeBlurPipeline || !root._wallpaperSource)
                                                return ""
                                            const path = root._wallpaperSource
                                            return path.startsWith("file://") ? path : ("file://" + path)
                                        }
                                        fillMode: root._videoFillMode
                                        loops: MediaPlayer.Infinite
                                        muted: true
                                        autoPlay: true

                                        readonly property bool shouldPlay: root.enableAnimation && !Wallpapers.batteryPauseActive

                                        function pauseAndShowFirstFrame(): void {
                                            pause()
                                            seek(0)
                                        }

                                        onPlaybackStateChanged: {
                                            if (playbackState === MediaPlayer.PlayingState && !shouldPlay)
                                                pauseAndShowFirstFrame()
                                            if (playbackState === MediaPlayer.StoppedState && visible && shouldPlay)
                                                play()
                                        }
                                        onShouldPlayChanged: {
                                            if (visible && root.wallpaperIsVideo) {
                                                if (shouldPlay) play()
                                                else pauseAndShowFirstFrame()
                                            }
                                        }
                                        onVisibleChanged: {
                                            if (visible && root.wallpaperIsVideo) {
                                                if (shouldPlay) play()
                                                else pauseAndShowFirstFrame()
                                            } else {
                                                pause()
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Safe blur pipeline (useSafeBlurPipeline): Qt 6.12 0x0 visible:true offscreen host
            // so nested WallpaperGrade.frag.qsb updates cleanly before MultiEffect blur.
            Item {
                id: lockSafeOffscreenHost
                width: 0
                height: 0
                clip: true
                enabled: false
                visible: root.useSafeBlurPipeline

                Item {
                    id: lockSafeSourceHost
                    width: Math.max(1, artworkCanvas.width)
                    height: Math.max(1, artworkCanvas.height)
                    visible: true
                    clip: true

                    Item {
                        id: lockSafePanHost
                        x: artworkCanvas._panOffX
                        y: artworkCanvas._panOffY
                        width: artworkCanvas._panW
                        height: artworkCanvas._panH

                        Item {
                            id: lockSafeGradedHost
                            anchors.fill: parent
                            layer.enabled: root._wallpaperGradeAllowed && root.useSafeBlurPipeline && visible && width > 0 && height > 0
                            layer.smooth: true
                            layer.effect: lockWallpaperGradeComponent

                            Item {
                                id: lockSafeMediaHost
                                anchors.fill: parent
                                transform: Scale {
                                    origin.x: lockSafeMediaHost.width / 2
                                    origin.y: lockSafeMediaHost.height / 2
                                    xScale: root._wallpaperFlipH ? -1 : 1
                                    yScale: root._wallpaperFlipV ? -1 : 1
                                }

                                Image {
                                    id: backgroundWallpaperSource
                                    anchors.fill: parent
                                    source: root.useSafeBlurPipeline && !root.wallpaperIsGif && !root.wallpaperIsVideo ? root._staticWallpaperPath : ""
                                    fillMode: root._imageFillMode
                                    horizontalAlignment: root._wallpaperFillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                                    verticalAlignment: root._wallpaperFillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                                    asynchronous: true
                                    sourceSize: root._wallpaperFillMode === "tile"
                                        ? root._tileSourceSize
                                        : (root._wallpaperFillMode === "center"
                                            ? Qt.size(0, 0)
                                            : Qt.size(Math.max(1, Math.round(root.width)), Math.max(1, Math.round(root.height))))
                                    cache: false
                                    visible: !root.wallpaperIsGif && !root.wallpaperIsVideo
                                    onStatusChanged: {
                                        if (status === Image.Error)
                                            console.error("[LockSurface] Image source load error:", source)
                                    }
                                }

                                AnimatedImage {
                                    id: gifWallpaperSource
                                    anchors.fill: parent
                                    source: root.useSafeBlurPipeline && root.wallpaperIsGif ? root._wallpaperSource : ""
                                    fillMode: root._imageFillMode
                                    horizontalAlignment: root._wallpaperFillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                                    verticalAlignment: root._wallpaperFillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                                    sourceSize: (root._wallpaperFillMode === "tile" && root._tileSourceSize.width > 0 && root._tileSourceSize.height > 0)
                                        ? root._tileSourceSize
                                        : undefined
                                    asynchronous: true
                                    cache: false
                                    playing: root.enableAnimation && !Wallpapers.batteryPauseActive && root.wallpaperIsGif && root.useSafeBlurPipeline
                                    visible: root.wallpaperIsGif
                                    onStatusChanged: {
                                        if (status === Image.Error)
                                            console.error("[LockSurface] GIF source load error:", source)
                                    }
                                }

                                Loader {
                                    id: videoWallpaperSourceLoader
                                    anchors.fill: parent
                                    visible: root.wallpaperIsVideo
                                    active: root.useSafeBlurPipeline && root.wallpaperIsVideo
                                    asynchronous: Quickshell.env("QT_QUICK_BACKEND") !== "software" && status !== Loader.Ready
                                    sourceComponent: Video {
                                        id: videoWallpaperSource
                                        anchors.fill: parent
                                        visible: true
                                        source: {
                                            if (!root.useSafeBlurPipeline || !root.wallpaperIsVideo || !root._wallpaperSource)
                                                return ""
                                            const path = root._wallpaperSource
                                            return path.startsWith("file://") ? path : ("file://" + path)
                                        }
                                        fillMode: root._videoFillMode
                                        loops: MediaPlayer.Infinite
                                        muted: true
                                        autoPlay: true

                                        readonly property bool shouldPlay: root.enableAnimation && !Wallpapers.batteryPauseActive

                                        function pauseAndShowFirstFrame(): void {
                                            pause()
                                            seek(0)
                                        }

                                        onPlaybackStateChanged: {
                                            if (playbackState === MediaPlayer.PlayingState && !shouldPlay)
                                                pauseAndShowFirstFrame()
                                            if (playbackState === MediaPlayer.StoppedState && root.useSafeBlurPipeline && root.wallpaperIsVideo && shouldPlay)
                                                play()
                                        }
                                        onShouldPlayChanged: {
                                            if (root.useSafeBlurPipeline && root.wallpaperIsVideo) {
                                                if (shouldPlay) play()
                                                else pauseAndShowFirstFrame()
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            MultiEffect {
                id: backgroundWallpaperSafe
                anchors.fill: parent
                source: lockSafeSourceHost
                visible: root.useSafeBlurPipeline

                blurEnabled: root._blurShaderAllowed
                blur: root._blurShaderAllowed ? root.blurAmount : 0
                blurMax: root._blurShaderAllowed ? root.blurRadius : 0
                saturation: root._blurShaderAllowed ? 0.12 : 0

                transform: Scale {
                    origin.x: backgroundWallpaperSafe.width / 2
                    origin.y: backgroundWallpaperSafe.height / 2
                    xScale: root.blurEnabled ? root.blurZoom : 1
                    yScale: root.blurEnabled ? root.blurZoom : 1
                }
            }

            // Gentle atmospheric scrim when OSK or user dim is active
            Rectangle {
                id: backdropScrim
                anchors.fill: parent
                color: Appearance.colors.colScrim
                opacity: root.oskVisible ? 0.34 : (root.showLoginView ? 0.14 : 0.06)
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation { duration: root._fadeOnlyPowerProfile ? 150 : 240; easing.type: Easing.OutCubic }
                }
            }

            // Optional user-configured wallpaper dim
            Rectangle {
                id: userDimOverlay
                anchors.fill: parent
                color: Appearance.colors.colScrim
                opacity: root.dimEnabled ? Math.max(0, Math.min(1, root.dimOpacity)) : 0
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                }
            }
        }
    }

    // Unlock completion veil
    Rectangle {
        id: unlockOverlay
        anchors.fill: parent
        color: Appearance.colors.colLayer0Base
        opacity: 0
        z: 100

        NumberAnimation {
            id: unlockFadeAnim
            target: unlockOverlay
            property: "opacity"
            from: 0
            to: 1
            duration: 220
            easing.type: Easing.InQuad
        }
    }

    Connections {
        target: root.context
        function onUnlocked(action) {
            unlockFadeAnim.start()
        }
    }

    // =========================================================================
    // LAYER 1: ARCHITECTURAL TOP MAT HEADER RAIL (Strictly OUTSIDE Wallpaper)
    // =========================================================================

    Item {
        id: statusIsland
        objectName: "lockStatusIsland"
        z: 20
        visible: root.showTopMatHeader
        x: root.matSide
        y: 0
        width: root.innerMatSpanW
        height: root.matTop

        readonly property real _centerHalfSpan: authStatusRibbon.visible
            ? (authStatusRibbon.neededWidth / 2)
            : (topMediaPill.visible ? (topMediaPill.preferredWidth / 2) : 0)
        readonly property real _rightNotifReserve: notifMatTrigger.visible ? (notifMatTrigger.implicitWidth + 10) : 0
        readonly property bool rightTelemetryYield: (authStatusRibbon.visible || topMediaPill.visible)
            && (_centerHalfSpan + telemetryRow.implicitWidth + _rightNotifReserve + 24 > statusIsland.width / 2)
        readonly property bool rightNotifYield: authStatusRibbon.visible
            && (_centerHalfSpan + _rightNotifReserve + 18 > statusIsland.width / 2)
        readonly property bool leftStateLabelYield: (authStatusRibbon.visible || topMediaPill.visible)
            && (_centerHalfSpan + (lockedStateLabel.implicitWidth + 52) + 20 > statusIsland.width / 2)

        // Centered top mat symmetry hairline when contextual auth & media pills are idle
        Rectangle {
            visible: !authStatusRibbon.visible && !topMediaPill.visible && !root.narrowPlaque
            anchors.centerIn: parent
            width: root.showLoginView || loginPasswordField.activeFocus ? 48 : 28
            height: 2
            radius: 1
            color: root.showLoginView || loginPasswordField.activeFocus ? root.accentFill : root.surfaceHairline
            opacity: root.showLoginView || loginPasswordField.activeFocus ? 0.58 : 0.42

            Behavior on width {
                enabled: Appearance.animationsEnabled && !root._fadeOnlyPowerProfile
                NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
            }
            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation { duration: 180 }
            }
        }

        // Left: Concentric living Abyss status beacon + tracked state text
        RowLayout {
            id: lockStateSegment
            objectName: "lockStateSegment"
            visible: root.statusEnabled || root.hasAuthRibbonContent
            anchors {
                left: parent.left
                leftMargin: 6
                verticalCenter: parent.verticalCenter
            }
            spacing: 7

            // Concentric living status beacon
            Item {
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: 12
                implicitHeight: 12

                Rectangle {
                    id: statusBeaconHalo
                    anchors.centerIn: parent
                    width: 12
                    height: 12
                    radius: 6
                    color: "transparent"
                    border.width: 1.2
                    border.color: GlobalStates.screenUnlockFailed || root.context.targetAction === LockContext.ActionEnum.Poweroff
                        ? Qt.alpha(Appearance.colors.colError, 0.55)
                        : (root.ctrlHeld && root.showLoginView
                            ? Qt.alpha(Appearance.colors.colTertiary, 0.55)
                            : Qt.alpha(root.accentFill, 0.42))
                    opacity: root.context.unlockInProgress || GlobalStates.screenUnlockFailed || root.showLoginView ? 1.0 : 0.65
                }

                Rectangle {
                    id: statusBeaconDot
                    anchors.centerIn: parent
                    width: 5.5
                    height: 5.5
                    radius: 2.75
                    color: GlobalStates.screenUnlockFailed || root.context.targetAction === LockContext.ActionEnum.Poweroff
                        ? Appearance.colors.colError
                        : (root.ctrlHeld && root.showLoginView
                            ? Appearance.colors.colTertiary
                            : root.accentFill)

                    SequentialAnimation on opacity {
                        running: (root.context.unlockInProgress || GlobalStates.screenUnlockFailed)
                            && root.visible && Appearance.animationsEnabled && !root._fadeOnlyPowerProfile
                        loops: Animation.Infinite
                        onRunningChanged: if (!running) statusBeaconDot.opacity = 1.0
                        NumberAnimation { to: 0.25; duration: 480; easing.type: Easing.InOutSine }
                        NumberAnimation { to: 1.0; duration: 480; easing.type: Easing.InOutSine }
                    }
                }
            }

            MaterialSymbol {
                Layout.alignment: Qt.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: root.lockStateIcon
                iconSize: 14
                fill: 1
                color: GlobalStates.screenUnlockFailed
                    ? Appearance.colors.colError
                    : (root.context.targetAction === LockContext.ActionEnum.Poweroff
                        ? Appearance.colors.colError
                        : (root.ctrlHeld && root.showLoginView
                            ? Appearance.colors.colTertiary
                            : Appearance.colors.colPrimary))
            }

            StyledText {
                id: lockedStateLabel
                objectName: "lockStateLabel"
                visible: !statusIsland.leftStateLabelYield
                    && (root.showLockedText || root.context.unlockInProgress
                        || GlobalStates.screenUnlockFailed
                        || root.context.targetAction !== LockContext.ActionEnum.Unlock
                        || (root.ctrlHeld && root.showLoginView))
                Layout.alignment: Qt.AlignVCenter
                text: root.lockStateText
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: Font.DemiBold
                font.letterSpacing: 0.6
                color: GlobalStates.screenUnlockFailed
                    ? Appearance.colors.colError
                    : root.surfaceText
            }
        }

        // Far-right compact notification pill when lock notifications are enabled
        Rectangle {
            id: notifMatTrigger
            objectName: "lockNotifTrigger"
            visible: root.notifChipVisible && !statusIsland.rightNotifYield
            anchors {
                right: parent.right
                rightMargin: 6
                verticalCenter: parent.verticalCenter
            }
            implicitWidth: notifTrigRow.implicitWidth + 14
            implicitHeight: 24
            radius: height / 2
            color: root.notifDrawerOpen
                ? root.accentFill
                : (notifTrigHover.hovered ? root.surfaceControlHover : root.surfaceControl)
            border.width: 1
            border.color: root.notifDrawerOpen ? root.accentFill : root.surfaceHairline

            Behavior on color {
                enabled: Appearance.animationsEnabled
                ColorAnimation { duration: 140 }
            }

            HoverHandler {
                id: notifTrigHover
            }

            MouseArea {
                anchors.fill: parent
                cursorShape: Qt.PointingHandCursor
                onClicked: mouse => {
                    mouse.accepted = true
                    root.toggleNotifDrawer()
                }
            }

            RowLayout {
                id: notifTrigRow
                anchors.centerIn: parent
                spacing: 4

                MaterialSymbol {
                    Layout.alignment: Qt.AlignVCenter
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: "notifications"
                    iconSize: 13
                    fill: 1
                    color: root.notifDrawerOpen ? root.accentInk : Appearance.colors.colPrimary
                }

                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    text: String(Notifications.list.length)
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.Bold
                    font.family: Appearance.font.family.numbers
                    font.variableAxes: ({ "wght": 700 })
                    color: root.notifDrawerOpen ? root.accentInk : root.surfaceText
                }
            }
        }

        // Right: Editorial hairline telemetry directly on the mat (zero floating pill box)
        RowLayout {
            id: telemetryRow
            objectName: "lockTelemetryRow"
            anchors {
                right: notifMatTrigger.visible ? notifMatTrigger.left : parent.right
                rightMargin: notifMatTrigger.visible ? 10 : 6
                verticalCenter: parent.verticalCenter
            }
            spacing: 10
            opacity: root.statusEnabled && !statusIsland.rightTelemetryYield ? 1 : 0
            visible: opacity > 0.02

            Behavior on opacity {
                enabled: Appearance.animationsEnabled
                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
            }

            RowLayout {
                visible: Network.wifiEnabled
                spacing: 4

                MaterialSymbol {
                    Layout.alignment: Qt.AlignVCenter
                    text: Network.materialSymbol ?? "signal_wifi_off"
                    iconSize: 14
                    color: root.surfaceText
                }

                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    text: Network.networkName ?? ""
                    visible: text.length > 0 && text.length < 16 && root.width >= 1160
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: root.surfaceSubtext
                }
            }

            Rectangle {
                visible: Network.wifiEnabled && BluetoothStatus.enabled
                Layout.alignment: Qt.AlignVCenter
                width: 3
                height: 3
                radius: 1.5
                color: root.surfaceHairline
            }

            MaterialSymbol {
                visible: BluetoothStatus.enabled
                Layout.alignment: Qt.AlignVCenter
                text: BluetoothStatus.connected ? "bluetooth_connected" : "bluetooth"
                iconSize: 14
                color: BluetoothStatus.connected ? Appearance.colors.colPrimary : root.surfaceText
            }

            Rectangle {
                visible: KeyboardIndicators.currentLayoutCodeInline.length > 0
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: layoutCodeLabel.implicitWidth + 10
                implicitHeight: 20
                radius: 6
                color: root.surfaceControl
                border.width: 1
                border.color: Qt.alpha(Appearance.colors.colOutlineVariant, 0.28)

                StyledText {
                    id: layoutCodeLabel
                    anchors.centerIn: parent
                    text: KeyboardIndicators.currentLayoutCodeInline
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.DemiBold
                    font.family: Appearance.font.family.monospace
                    color: root.surfaceText
                }
            }

            Rectangle {
                visible: Network.wifiEnabled || BluetoothStatus.enabled || KeyboardIndicators.currentLayoutCodeInline.length > 0
                Layout.alignment: Qt.AlignVCenter
                width: 3
                height: 3
                radius: 1.5
                color: root.surfaceHairline
            }

            RowLayout {
                spacing: 4

                MaterialSymbol {
                    Layout.alignment: Qt.AlignVCenter
                    text: (Audio.sink?.audio?.muted ?? false) || Audio.value <= 0 ? "volume_off"
                        : Audio.value < 0.33 ? "volume_mute"
                        : Audio.value < 0.66 ? "volume_down"
                        : "volume_up"
                    iconSize: 14
                    color: root.surfaceText
                }

                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    text: Math.round((Audio.value ?? 0) * 100) + "%"
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.family: Appearance.font.family.numbers
                    font.variableAxes: Appearance.font.variableAxes.numbers
                    color: root.surfaceSubtext
                }
            }

            Rectangle {
                visible: islandBatteryRow.visible
                Layout.alignment: Qt.AlignVCenter
                width: 3
                height: 3
                radius: 1.5
                color: root.surfaceHairline
            }

            RowLayout {
                id: islandBatteryRow
                visible: UPower.displayDevice?.isPresent ?? false
                spacing: 4

                readonly property int level: Math.round((UPower.displayDevice?.percentage ?? 0) * 100)
                readonly property bool charging: UPower.displayDevice?.state === UPowerDeviceState.Charging

                MaterialSymbol {
                    Layout.alignment: Qt.AlignVCenter
                    text: {
                        if (islandBatteryRow.charging) return "battery_charging_full"
                        if (islandBatteryRow.level <= 10) return "battery_alert"
                        if (islandBatteryRow.level <= 30) return "battery_2_bar"
                        if (islandBatteryRow.level <= 60) return "battery_4_bar"
                        if (islandBatteryRow.level <= 80) return "battery_5_bar"
                        return "battery_full"
                    }
                    iconSize: 14
                    color: (islandBatteryRow.level <= 15 && !islandBatteryRow.charging)
                        ? Appearance.colors.colError
                        : (islandBatteryRow.charging ? Appearance.colors.colPrimary : root.surfaceText)
                }

                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    text: islandBatteryRow.level + "%"
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.family: Appearance.font.family.numbers
                    font.variableAxes: Appearance.font.variableAxes.numbers
                    color: (islandBatteryRow.level <= 15 && !islandBatteryRow.charging)
                        ? Appearance.colors.colError
                        : root.surfaceSubtext
                }
            }
        }
    }

    // Optional Analog CookieClock displayed inside the artwork frame when lock.clock.style === "analog"
    Loader {
        id: analogClockLoader
        objectName: "lockAnalogClockLoader"
        z: 10
        active: root.clockStyle === "analog"
        asynchronous: true
        visible: active && !root.oskVisible
        anchors.horizontalCenter: artworkFrame.horizontalCenter
        y: Math.round(artworkFrame.y + (artworkFrame.height - height) * 0.44)

        sourceComponent: Item {
            id: analogClockFrame
            readonly property int targetDim: Math.round(Math.min(228 * Appearance.fontSizeScale, Math.max(156, root.artworkHeight * 0.34)))
            implicitWidth: targetDim
            implicitHeight: targetDim

            BackgroundClock.CookieClock {
                id: cookieClock
                objectName: "lockAnalogCookieClock"
                anchors.centerIn: parent
                implicitSize: 230
                scale: analogClockFrame.targetDim / 230
                transformOrigin: Item.Center
                readonly property string _cfgHourHand: String(Config.getNestedValue("background.widgets.clock.cookie.hourHandStyle", "hollow") || "hollow")
                readonly property string _cfgMinuteHand: String(Config.getNestedValue("background.widgets.clock.cookie.minuteHandStyle", "hide") || "hide")
                hourHandStyle: (_cfgHourHand === "hide" || _cfgHourHand === "none") ? "fill" : _cfgHourHand
                minuteHandStyle: (_cfgMinuteHand === "hide" || _cfgMinuteHand === "none") ? "medium" : _cfgMinuteHand
                dateStyle: "hide"
            }
        }
    }

    // =========================================================================
    // LAYER 2: TOP-MAT COMPACT MEDIA PILL & ABYSS TOP-EDGE DROPDOWN DRAWERS
    // Wallpaper geometry stays 100% invariant; controls never sit on wallpaper.
    // =========================================================================

    readonly property bool _mediaAnyHovered: root.topMediaEligible
        && (topMediaPillHover.hovered
            || mediaBridgeHover.hovered
            || mediaDrawerHover.hovered
            || Boolean(mediaWidgetLoader.item?.seeking))
    on_MediaAnyHoveredChanged: {
        if (root._mediaAnyHovered) {
            mediaDrawerHideTimer.stop()
            if (!root.mediaDrawerPinned && !root._mediaHoverOpen)
                mediaDrawerOpenTimer.restart()
        } else {
            mediaDrawerOpenTimer.stop()
            if (root._mediaHoverOpen)
                mediaDrawerHideTimer.restart()
        }
    }

    readonly property bool _notifAnyHovered: root.notifChipVisible
        && !root.hasAuthRibbonContent
        && (notifTrigHover.hovered
            || notifBridgeHover.hovered
            || notifDrawerHover.hovered)
    on_NotifAnyHoveredChanged: {
        if (root._notifAnyHovered) {
            notifDrawerHideTimer.stop()
            if (!root.notifDrawerPinned && !root._notifHoverOpen)
                notifDrawerOpenTimer.restart()
        } else {
            notifDrawerOpenTimer.stop()
            if (root._notifHoverOpen)
                notifDrawerHideTimer.restart()
        }
    }

    Timer {
        id: mediaDrawerOpenTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (root._mediaAnyHovered && root.topMediaEligible) {
                root.notifDrawerPinned = false
                root._notifHoverOpen = false
                notifDrawerOpenTimer.stop()
                notifDrawerHideTimer.stop()
                root._mediaHoverOpen = true
            }
        }
    }

    Timer {
        id: mediaDrawerHideTimer
        interval: 380
        repeat: false
        onTriggered: {
            if (!root._mediaAnyHovered)
                root._mediaHoverOpen = false
        }
    }

    Timer {
        id: notifDrawerOpenTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (root._notifAnyHovered && root.notifChipVisible && !root.hasAuthRibbonContent) {
                root.mediaDrawerPinned = false
                root._mediaHoverOpen = false
                mediaDrawerOpenTimer.stop()
                mediaDrawerHideTimer.stop()
                root._notifHoverOpen = true
            }
        }
    }

    Timer {
        id: notifDrawerHideTimer
        interval: 380
        repeat: false
        onTriggered: {
            if (!root._notifAnyHovered)
                root._notifHoverOpen = false
        }
    }

    function closeTopDrawers(): void {
        root.mediaDrawerPinned = false
        root._mediaHoverOpen = false
        root.notifDrawerPinned = false
        root._notifHoverOpen = false
        mediaDrawerOpenTimer.stop()
        mediaDrawerHideTimer.stop()
        notifDrawerOpenTimer.stop()
        notifDrawerHideTimer.stop()
    }

    function toggleMediaDrawer(): void {
        if (!root.topMediaEligible)
            return
        if (root.mediaDrawerPinned) {
            root.mediaDrawerPinned = false
            root._mediaHoverOpen = false
            mediaDrawerOpenTimer.stop()
            mediaDrawerHideTimer.stop()
        } else {
            root.notifDrawerPinned = false
            root._notifHoverOpen = false
            notifDrawerOpenTimer.stop()
            notifDrawerHideTimer.stop()
            mediaDrawerHideTimer.stop()
            root.mediaDrawerPinned = true
        }
    }

    function toggleNotifDrawer(): void {
        if (!root.notifChipVisible || root.hasAuthRibbonContent)
            return
        if (root.notifDrawerPinned) {
            root.notifDrawerPinned = false
            root._notifHoverOpen = false
            notifDrawerOpenTimer.stop()
            notifDrawerHideTimer.stop()
        } else {
            root.mediaDrawerPinned = false
            root._mediaHoverOpen = false
            mediaDrawerOpenTimer.stop()
            mediaDrawerHideTimer.stop()
            notifDrawerHideTimer.stop()
            root.notifDrawerPinned = true
        }
    }

    // Centered compact Now Playing pill docked inside outer top mat header (y: 0..matTop)
    Rectangle {
        id: topMediaPill
        objectName: "lockTopMediaPill"
        z: 23
        visible: root.topMediaEligible
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.max(0, Math.round((root.matTop - height) / 2))
        height: Math.min(root.matTop - 8, 28)

        readonly property MprisPlayer activePlayer: MprisController.activePlayer
        readonly property real _rawLen: MprisController.effectiveLengthForPlayer(activePlayer)
        readonly property real _effLen: StringUtils.validMediaDuration(_rawLen)
        readonly property real _rawPos: MprisController.effectivePositionForPlayer(activePlayer, _effLen)
        readonly property real _effPos: StringUtils.boundedMediaPosition(_rawPos, _effLen)
        readonly property real trackProgress: _effLen > 0 ? Math.max(0, Math.min(1, _effPos / _effLen)) : 0

        readonly property real _preferredMaxWidth: root.width < 900 ? 256 : (root.width < 1200 ? 324 : 392)
        readonly property real preferredWidth: Math.min(_preferredMaxWidth, Math.max(176, topMediaRow.implicitWidth + 14))
        readonly property real _leftReserve: root.statusEnabled
            ? ((statusIsland.leftStateLabelYield ? 50 : (lockStateSegment.implicitWidth + 10)) + 14)
            : 14
        readonly property real _rightReserve: ((!statusIsland.rightTelemetryYield && root.statusEnabled)
                ? (telemetryRow.implicitWidth + 12)
                : 0)
            + (notifMatTrigger.visible ? (notifMatTrigger.implicitWidth + 12) : 0)
            + 14
        readonly property real _maxHalfSpan: Math.max(70, statusIsland.width / 2 - Math.max(_leftReserve, _rightReserve))
        width: Math.min(Math.floor(_maxHalfSpan * 2), preferredWidth)

        radius: height / 2
        color: (root.mediaDrawerOpen || topMediaPillHover.hovered)
            ? root.surfaceControlHover
            : root.surfaceControl
        border.width: 1
        border.color: root.mediaDrawerPinned
            ? Qt.alpha(root.accentFill, 0.72)
            : (root.mediaDrawerOpen ? Qt.alpha(root.accentFill, 0.45) : root.surfaceHairline)
        clip: true

        Behavior on color {
            enabled: Appearance.animationsEnabled
            ColorAnimation { duration: 140 }
        }
        Behavior on border.color {
            enabled: Appearance.animationsEnabled
            ColorAnimation { duration: 140 }
        }

        // Quiet playback progress hairline along pill floor
        Timer {
            running: topMediaPill.visible
                && !mediaDrawerContainer.visible
                && GlobalStates.screenLocked
                && (root.QsWindow.window?.visible ?? false)
                && (topMediaPill.activePlayer?.playbackState === MprisPlaybackState.Playing)
            interval: 1000
            repeat: true
            triggeredOnStart: true
            onTriggered: topMediaPill.activePlayer?.positionChanged()
        }

        Item {
            anchors {
                left: parent.left
                right: parent.right
                bottom: parent.bottom
                leftMargin: 14
                rightMargin: 14
            }
            height: 1.5
            visible: topMediaPill._effLen > 0

            Rectangle {
                anchors.fill: parent
                radius: height / 2
                color: root.surfaceHairline
                opacity: 0.35
            }

            Rectangle {
                width: Math.round(parent.width * topMediaPill.trackProgress)
                height: parent.height
                radius: height / 2
                color: root.accentFill
                opacity: 0.80
            }
        }

        HoverHandler {
            id: topMediaPillHover
        }

        MouseArea {
            id: topMediaPillMouse
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onClicked: mouse => {
                mouse.accepted = true
                root.toggleMediaDrawer()
            }
        }

        RowLayout {
            id: topMediaRow
            anchors {
                fill: parent
                leftMargin: 5
                rightMargin: 7
            }
            spacing: 6

            // Mini square-rounded album cover with live playing pulse dot
            Rectangle {
                id: topMiniCoverBox
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 20
                Layout.preferredHeight: 20
                radius: 6
                color: root.surfaceCardSolid
                clip: true

                Image {
                    id: topMiniCoverArt
                    anchors.fill: parent
                    source: MediaArtwork.displaySource
                    fillMode: Image.PreserveAspectCrop
                    asynchronous: true
                    cache: false
                    sourceSize: Qt.size(48, 48)
                    visible: status === Image.Ready && MediaArtwork.displaySource.length > 0

                    layer.enabled: topMediaPill.visible && visible && Appearance.effectsEnabled
                    layer.effect: OpacityMask {
                        maskSource: Rectangle {
                            width: topMiniCoverBox.width
                            height: topMiniCoverBox.height
                            radius: topMiniCoverBox.radius
                        }
                    }
                }

                MaterialSymbol {
                    anchors.centerIn: parent
                    visible: !topMiniCoverArt.visible
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: "music_note"
                    iconSize: 12
                    color: root.surfaceSubtext
                }
            }

            // Live track title
            StyledText {
                objectName: "lockTopMediaTitle"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignVCenter
                text: StringUtils.cleanMusicTitle(topMediaPill.activePlayer?.trackTitle) || "—"
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: Font.Medium
                color: root.surfaceText
                elide: Text.ElideRight
                maximumLineCount: 1
            }

            Rectangle {
                Layout.alignment: Qt.AlignVCenter
                width: 1
                height: 12
                color: root.surfaceHairline
            }

            // Inline compact transport buttons inside the top pill
            Row {
                Layout.alignment: Qt.AlignVCenter
                spacing: 2

                RippleButton {
                    id: topMediaPrevBtn
                    objectName: "lockTopMediaPrevBtn"
                    anchors.verticalCenter: parent.verticalCenter
                    implicitWidth: 20
                    implicitHeight: 20
                    buttonRadius: 10
                    enabled: MprisController.canGoPrevious
                    opacity: enabled ? 1.0 : 0.36
                    colBackground: "transparent"
                    colBackgroundHover: root.surfaceControlActive
                    onClicked: MprisController.previous()

                    contentItem: Item {
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: "skip_previous"
                            iconSize: 14
                            fill: 1
                            color: root.surfaceText
                        }
                    }
                }

                RippleButton {
                    id: topMediaPlayBtn
                    objectName: "lockTopMediaPlayBtn"
                    anchors.verticalCenter: parent.verticalCenter
                    implicitWidth: 20
                    implicitHeight: 20
                    buttonRadius: 10
                    colBackground: (topMediaPill.activePlayer?.isPlaying ?? false)
                        ? root.accentFill
                        : "transparent"
                    colBackgroundHover: (topMediaPill.activePlayer?.isPlaying ?? false)
                        ? root.accentFillHover
                        : root.surfaceControlActive
                    onClicked: MprisController.togglePlaying()

                    contentItem: Item {
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: (topMediaPill.activePlayer?.isPlaying ?? false) ? "pause" : "play_arrow"
                            iconSize: 14
                            fill: 1
                            color: (topMediaPill.activePlayer?.isPlaying ?? false)
                                ? root.accentInk
                                : root.surfaceText
                        }
                    }
                }

                RippleButton {
                    id: topMediaNextBtn
                    objectName: "lockTopMediaNextBtn"
                    anchors.verticalCenter: parent.verticalCenter
                    implicitWidth: 20
                    implicitHeight: 20
                    buttonRadius: 10
                    enabled: MprisController.canGoNext
                    opacity: enabled ? 1.0 : 0.36
                    colBackground: "transparent"
                    colBackgroundHover: root.surfaceControlActive
                    onClicked: MprisController.next()

                    contentItem: Item {
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            verticalAlignment: Text.AlignVCenter
                            text: "skip_next"
                            iconSize: 14
                            fill: 1
                            color: root.surfaceText
                        }
                    }
                }
            }

            MaterialSymbol {
                Layout.alignment: Qt.AlignVCenter
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: "expand_more"
                iconSize: 14
                color: root.mediaDrawerPinned ? root.accentFill : root.surfaceSubtext
                rotation: root.mediaDrawerOpen ? 180 : 0

                Behavior on rotation {
                    enabled: Appearance.animationsEnabled && !root._fadeOnlyPowerProfile
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }
            }
        }
    }

    // Invisible hover bridge spanning the gap between topMediaPill and mediaDrawerContainer
    Item {
        id: mediaHoverBridge
        visible: root.topMediaEligible
        z: 25
        x: root._mediaHoverOpen ? Math.min(topMediaPill.x, mediaDrawerContainer.x) : topMediaPill.x
        y: topMediaPill.y + topMediaPill.height
        width: root._mediaHoverOpen ? Math.max(topMediaPill.width, mediaDrawerContainer.width) : topMediaPill.width
        height: Math.max(4, root.matTop - (topMediaPill.y + topMediaPill.height) + 6)

        HoverHandler {
            id: mediaBridgeHover
        }
    }

    // Sculpted Abyss Top-Edge Media Dropdown Drawer (transient; never resizes wallpaper)
    Item {
        id: mediaDrawerContainer
        objectName: "lockMediaDrawer"
        z: 26
        anchors.horizontalCenter: parent.horizontalCenter
        y: root.matTop
        readonly property real _shoulderSpan: 22
        readonly property real _bottomPad: 10
        width: Math.min(404, root.innerMatSpanW - 12)
        readonly property real _cardHeight: mediaWidgetLoader.item
            ? Math.max(root.height < 480 ? 84 : 122, mediaWidgetLoader.item.implicitHeight)
            : 156
        height: Math.min(Math.max(96, root.innerMatSpanH - 12), _cardHeight + _bottomPad)
        clip: true

        property real revealProgress: root.mediaDrawerOpen ? 1.0 : 0.0
        Behavior on revealProgress {
            enabled: Appearance.animationsEnabled
            NumberAnimation {
                duration: root._fadeOnlyPowerProfile ? 150 : 220
                easing.type: Easing.OutCubic
            }
        }

        opacity: root._fadeOnlyPowerProfile ? revealProgress : Math.min(1.0, revealProgress * 1.45)
        visible: revealProgress > 0.005
        enabled: root.mediaDrawerOpen

        Item {
            id: mediaDrawerShell
            width: parent.width
            height: parent.height
            y: root._fadeOnlyPowerProfile
                ? 0
                : Math.round(-(1.0 - mediaDrawerContainer.revealProgress) * height)

            HoverHandler {
                id: mediaDrawerHover
            }

            // Sculpted Abyss top-edge mat apron cradling the media card smoothly
            Canvas {
                id: mediaDrawerApron
                anchors.fill: parent
                readonly property color fillMatColor: root.surfaceMat
                readonly property color accentLineColor: Qt.alpha(root.accentFill, 0.38)
                onFillMatColorChanged: requestPaint()
                onAccentLineColorChanged: requestPaint()
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                Component.onCompleted: requestPaint()

                onPaint: {
                    const ctx = getContext("2d")
                    if (!ctx || width <= 8 || height <= 8)
                        return
                    ctx.reset()
                    const w = width
                    const h = height
                    const s = Math.min(mediaDrawerContainer._shoulderSpan, w * 0.14)
                    const r = 20
                    ctx.beginPath()
                    ctx.moveTo(0, 0)
                    ctx.lineTo(w, 0)
                    ctx.bezierCurveTo(w - s * 0.56, 0, w - s * 0.44, 16, w - s, 26)
                    ctx.lineTo(w - s, h - r)
                    ctx.quadraticCurveTo(w - s, h, w - s - r, h)
                    ctx.lineTo(s + r, h)
                    ctx.quadraticCurveTo(s, h, s, h - r)
                    ctx.lineTo(s, 26)
                    ctx.bezierCurveTo(s * 0.44, 16, s * 0.56, 0, 0, 0)
                    ctx.closePath()
                    ctx.fillStyle = fillMatColor
                    ctx.fill()
                }
            }

            Loader {
                id: mediaWidgetLoader
                objectName: "lockMediaLoader"
                asynchronous: true
                active: root.hasActiveMedia && !root.oskVisible
                visible: active && mediaDrawerContainer.visible
                anchors.horizontalCenter: parent.horizontalCenter
                y: 2
                width: Math.min(352, Math.max(200, parent.width - mediaDrawerContainer._shoulderSpan * 2 - 14))

                sourceComponent: LockMediaWidget {
                    player: MprisController.activePlayer
                    compact: root.height < 480
                    drawerVisible: mediaDrawerContainer.visible
                    width: mediaWidgetLoader.width
                }
            }
        }
    }

    // Invisible hover bridge spanning the gap between notifMatTrigger and notifDrawerContainer
    Item {
        id: notifHoverBridge
        visible: notifMatTrigger.visible && !root.hasAuthRibbonContent
        z: 24
        x: root.matSide + notifMatTrigger.x - 16
        y: notifMatTrigger.y + notifMatTrigger.height
        width: notifMatTrigger.width + 24
        height: Math.max(4, root.matTop - (notifMatTrigger.y + notifMatTrigger.height) + 6)

        HoverHandler {
            id: notifBridgeHover
        }
    }

    // Sculpted Abyss Top-Edge Notification Dropdown Drawer (optional lock.notifications.enable)
    Item {
        id: notifDrawerContainer
        objectName: "lockNotificationsDrawer"
        z: 25
        readonly property real _shoulderSpan: 20
        width: Math.min(396, root.innerMatSpanW - 12)
        x: Math.max(root.matSide, Math.round(root.width - root.matSide - width + _shoulderSpan * 0.35))
        y: root.matTop
        readonly property real _contentH: lockNotificationsLoader.item
            ? Math.max(92, lockNotificationsLoader.item.contentHeight + 18)
            : 180
        height: Math.min(Math.max(112, root.innerMatSpanH - 20), _contentH)
        clip: true

        property real revealProgress: root.notifDrawerOpen ? 1.0 : 0.0
        Behavior on revealProgress {
            enabled: Appearance.animationsEnabled
            NumberAnimation {
                duration: root._fadeOnlyPowerProfile ? 150 : 220
                easing.type: Easing.OutCubic
            }
        }

        opacity: root._fadeOnlyPowerProfile ? revealProgress : Math.min(1.0, revealProgress * 1.45)
        visible: revealProgress > 0.005
        enabled: root.notifDrawerOpen

        Item {
            id: notifDrawerShell
            width: parent.width
            height: parent.height
            y: root._fadeOnlyPowerProfile
                ? 0
                : Math.round(-(1.0 - notifDrawerContainer.revealProgress) * height)

            HoverHandler {
                id: notifDrawerHover
            }

            Canvas {
                id: notifDrawerApron
                anchors.fill: parent
                readonly property color fillMatColor: root.surfaceMat
                onFillMatColorChanged: requestPaint()
                onWidthChanged: requestPaint()
                onHeightChanged: requestPaint()
                Component.onCompleted: requestPaint()

                onPaint: {
                    const ctx = getContext("2d")
                    if (!ctx || width <= 8 || height <= 8)
                        return
                    ctx.reset()
                    const w = width
                    const h = height
                    const s = Math.min(notifDrawerContainer._shoulderSpan, w * 0.14)
                    const r = 18
                    ctx.beginPath()
                    ctx.moveTo(0, 0)
                    ctx.lineTo(w, 0)
                    ctx.bezierCurveTo(w - s * 0.56, 0, w - s * 0.44, 14, w - s, 22)
                    ctx.lineTo(w - s, h - r)
                    ctx.quadraticCurveTo(w - s, h, w - s - r, h)
                    ctx.lineTo(s + r, h)
                    ctx.quadraticCurveTo(s, h, s, h - r)
                    ctx.lineTo(s, 22)
                    ctx.bezierCurveTo(s * 0.44, 14, s * 0.56, 0, 0, 0)
                    ctx.closePath()
                    ctx.fillStyle = fillMatColor
                    ctx.fill()
                }
            }

            Loader {
                id: lockNotificationsLoader
                objectName: "lockNotificationsLoader"
                readonly property bool lockNotifEnabled: root.lockNotifEnabled
                readonly property int lockNotifMaxCount: Config.options?.lock?.notifications?.maxCount ?? 3
                readonly property bool lockNotifShowBody: Config.options?.lock?.notifications?.showBody ?? true
                readonly property string lockNotifPosition: root.lockNotifPosition

                active: root.hasLockNotifications && !root.oskVisible
                visible: active && notifDrawerContainer.visible
                asynchronous: true
                anchors.horizontalCenter: parent.horizontalCenter
                y: 4
                width: Math.min(352, Math.max(200, parent.width - notifDrawerContainer._shoulderSpan * 2 - 12))
                height: Math.max(56, parent.height - 14)

                sourceComponent: Flickable {
                    id: notifFlickable
                    objectName: "lockNotificationsFlickable"
                    clip: true
                    contentWidth: width
                    contentHeight: notifCol.implicitHeight
                    boundsBehavior: Flickable.StopAtBounds
                    interactive: contentHeight > height

                    Column {
                        id: notifCol
                        objectName: "lockNotificationsColumn"
                        width: notifFlickable.width
                        spacing: 8

                        Repeater {
                            model: {
                                const apps = Notifications.appNameList
                                const max = Math.max(1, lockNotificationsLoader.lockNotifMaxCount)
                                return apps.length > max ? apps.slice(0, max) : apps
                            }

                            delegate: Item {
                                id: groupDelegate
                                required property var modelData
                                readonly property var group: Notifications.groupsByAppName[modelData] ?? null
                                readonly property var allNotifs: group?.notifications ?? []
                                readonly property var latestNotif: allNotifs.length > 0
                                    ? allNotifs[allNotifs.length - 1]
                                    : null
                                readonly property var olderNotifs: allNotifs.length > 1
                                    ? allNotifs.slice(0, -1).reverse()
                                    : []
                                readonly property int groupCount: allNotifs.length
                                property bool expanded: false

                                width: parent.width
                                height: groupCol.implicitHeight
                                visible: latestNotif !== null

                                Column {
                                    id: groupCol
                                    width: parent.width
                                    spacing: 4

                                    Rectangle {
                                        id: groupCard
                                        width: parent.width
                                        height: groupContent.implicitHeight + 18
                                        radius: 15
                                        color: groupMouseArea.containsMouse
                                            ? root.surfaceControlHover
                                            : root.surfaceCardSolid
                                        border.width: 0

                                        // Crisp critical accent hairline on left edge inside mat card
                                        Rectangle {
                                            visible: Boolean(groupDelegate.group?.hasCritical)
                                            anchors {
                                                left: parent.left
                                                verticalCenter: parent.verticalCenter
                                                leftMargin: 3
                                            }
                                            width: 3
                                            height: Math.max(18, parent.height - 20)
                                            radius: 1.5
                                            color: Appearance.colors.colError
                                        }

                                        MouseArea {
                                            id: groupMouseArea
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: groupDelegate.groupCount > 1 ? Qt.PointingHandCursor : Qt.ArrowCursor
                                            onClicked: mouse => {
                                                mouse.accepted = true
                                                if (groupDelegate.groupCount > 1)
                                                    groupDelegate.expanded = !groupDelegate.expanded
                                            }
                                        }

                                        RowLayout {
                                            id: groupContent
                                            anchors {
                                                left: parent.left
                                                right: parent.right
                                                verticalCenter: parent.verticalCenter
                                                leftMargin: 12
                                                rightMargin: 12
                                            }
                                            spacing: 10

                                            Item {
                                                Layout.alignment: Qt.AlignTop
                                                Layout.preferredWidth: 34
                                                Layout.preferredHeight: 34

                                                LockNotifIconBadge {
                                                    anchors.fill: parent
                                                    badgeSize: 34
                                                    appIcon: groupDelegate.latestNotif?.appIcon ?? ""
                                                    image: groupDelegate.latestNotif?.image ?? ""
                                                    summary: groupDelegate.latestNotif?.summary ?? ""
                                                    urgency: groupDelegate.group?.hasCritical
                                                        ? NotificationUrgency.Critical
                                                        : (groupDelegate.latestNotif?.urgency ?? NotificationUrgency.Normal)
                                                }

                                                Rectangle {
                                                    visible: groupDelegate.groupCount > 1
                                                    anchors {
                                                        right: parent.right
                                                        top: parent.top
                                                        rightMargin: -4
                                                        topMargin: -4
                                                    }
                                                    width: Math.max(18, badgeText.implicitWidth + 8)
                                                    height: 18
                                                    radius: height / 2
                                                    color: root.accentFill
                                                    z: 1

                                                    StyledText {
                                                        id: badgeText
                                                        anchors.centerIn: parent
                                                        text: String(groupDelegate.groupCount)
                                                        font.pixelSize: 10
                                                        font.weight: Font.Bold
                                                        font.family: Appearance.font.family.numbers
                                                        font.variableAxes: ({ "wght": 700 })
                                                        color: root.accentInk
                                                    }
                                                }
                                            }

                                            ColumnLayout {
                                                Layout.fillWidth: true
                                                Layout.minimumWidth: 0
                                                spacing: 2

                                                RowLayout {
                                                    Layout.fillWidth: true
                                                    spacing: 6

                                                    StyledText {
                                                        Layout.fillWidth: true
                                                        Layout.minimumWidth: 0
                                                        text: String(groupDelegate.modelData ?? "")
                                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                                        font.weight: Font.Medium
                                                        color: root.surfaceSubtext
                                                        elide: Text.ElideRight
                                                        visible: text.length > 0
                                                    }

                                                    MaterialSymbol {
                                                        visible: groupDelegate.groupCount > 1
                                                        text: groupDelegate.expanded ? "expand_less" : "expand_more"
                                                        iconSize: 16
                                                        color: root.surfaceSubtext
                                                    }
                                                }

                                                StyledText {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    text: groupDelegate.latestNotif?.summary ?? ""
                                                    font.pixelSize: Appearance.font.pixelSize.small
                                                    font.weight: Font.DemiBold
                                                    color: root.surfaceText
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 1
                                                }

                                                StyledText {
                                                    Layout.fillWidth: true
                                                    Layout.minimumWidth: 0
                                                    visible: lockNotificationsLoader.lockNotifShowBody && text.length > 0
                                                    text: groupDelegate.latestNotif?.body ?? ""
                                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                                    color: root.surfaceSubtext
                                                    elide: Text.ElideRight
                                                    maximumLineCount: 2
                                                    wrapMode: Text.WordWrap
                                                }
                                            }
                                        }
                                    }

                                    Column {
                                        id: expandedCol
                                        width: parent.width - 14
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        spacing: 4
                                        visible: groupDelegate.expanded && groupDelegate.olderNotifs.length > 0
                                        clip: true

                                        Repeater {
                                            model: groupDelegate.expanded ? groupDelegate.olderNotifs : []

                                            delegate: Rectangle {
                                                id: expandedCard
                                                required property var modelData
                                                width: parent.width
                                                height: expandedContent.implicitHeight + 14
                                                radius: 12
                                                color: root.surfaceControl
                                                border.width: 0

                                                MouseArea {
                                                    anchors.fill: parent
                                                    onClicked: mouse => mouse.accepted = true
                                                }

                                                RowLayout {
                                                    id: expandedContent
                                                    anchors {
                                                        left: parent.left
                                                        right: parent.right
                                                        verticalCenter: parent.verticalCenter
                                                        leftMargin: 10
                                                        rightMargin: 10
                                                    }
                                                    spacing: 8

                                                    LockNotifIconBadge {
                                                        Layout.alignment: Qt.AlignTop
                                                        Layout.preferredWidth: 22
                                                        Layout.preferredHeight: 22
                                                        badgeSize: 22
                                                        appIcon: expandedCard.modelData?.appIcon ?? ""
                                                        image: expandedCard.modelData?.image ?? ""
                                                        summary: expandedCard.modelData?.summary ?? ""
                                                        urgency: expandedCard.modelData?.urgency ?? NotificationUrgency.Normal
                                                    }

                                                    ColumnLayout {
                                                        Layout.fillWidth: true
                                                        Layout.minimumWidth: 0
                                                        spacing: 1

                                                        StyledText {
                                                            Layout.fillWidth: true
                                                            Layout.minimumWidth: 0
                                                            text: expandedCard.modelData?.summary ?? ""
                                                            font.pixelSize: Appearance.font.pixelSize.smaller
                                                            font.weight: Font.Medium
                                                            color: root.surfaceText
                                                            elide: Text.ElideRight
                                                            maximumLineCount: 1
                                                        }

                                                        StyledText {
                                                            Layout.fillWidth: true
                                                            Layout.minimumWidth: 0
                                                            visible: lockNotificationsLoader.lockNotifShowBody && text.length > 0
                                                            text: expandedCard.modelData?.body ?? ""
                                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                                            color: root.surfaceSubtext
                                                            elide: Text.ElideRight
                                                            maximumLineCount: 2
                                                            wrapMode: Text.WordWrap
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        Rectangle {
                            visible: Notifications.appNameList.length > Math.max(1, lockNotificationsLoader.lockNotifMaxCount)
                            anchors.horizontalCenter: parent.horizontalCenter
                            implicitWidth: overflowNotifLabel.implicitWidth + 18
                            implicitHeight: 24
                            radius: height / 2
                            color: root.surfaceCapsuleSolid
                            border.width: 0

                            StyledText {
                                id: overflowNotifLabel
                                anchors.centerIn: parent
                                text: "+" + (Notifications.appNameList.length - Math.max(1, lockNotificationsLoader.lockNotifMaxCount)) + " " + Translation.tr("more")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.Medium
                                color: root.surfaceSubtext
                            }
                        }
                    }
                }
            }
        }
    }

    // =========================================================================
    // LAYER 3: CONTEXTUAL AUTH STATUS RIBBON (Docked in Top Mat Header — Outside Wallpaper)
    // =========================================================================

    Item {
        id: authStatusRibbon
        objectName: "lockAuthStatusRibbon"
        z: 24
        clip: true
        readonly property bool hasContent: root.hasAuthRibbonContent
        readonly property real neededWidth: authStatusRow.implicitWidth + 16
        visible: hasContent
        anchors.horizontalCenter: parent.horizontalCenter
        y: Math.max(0, Math.round((root.matTop - height) / 2))
        readonly property real _leftSideReserve: (root.statusEnabled || root.hasAuthRibbonContent)
            ? (statusIsland.leftStateLabelYield ? 50 : (lockStateSegment.implicitWidth + 12))
            : 12
        readonly property real _rightSideReserve: notifMatTrigger.visible
            ? (notifMatTrigger.implicitWidth + 16)
            : (root.statusEnabled ? 50 : 12)
        readonly property real _leftReserved: Math.max(_leftSideReserve, _rightSideReserve) * 2 + 16
        readonly property real _maxRibbonWidth: Math.max(180, root.innerMatSpanW - _leftReserved)
        width: Math.min(_maxRibbonWidth, neededWidth)
        height: hasContent ? Math.min(root.matTop - 4, Math.max(26, authStatusRow.implicitHeight + 6)) : 0

        RowLayout {
            id: authStatusRow
            anchors.centerIn: parent
            width: Math.min(implicitWidth, Math.max(0, authStatusRibbon.width - 8))
            spacing: 8

            // Live Caps Lock warning chip
            Rectangle {
                id: capsLockPill
                objectName: "lockCapsLockPill"
                visible: KeyboardIndicators.capsLock
                implicitWidth: capsLockRow.implicitWidth + 14
                implicitHeight: 24
                radius: height / 2
                color: root.errorSurface

                RowLayout {
                    id: capsLockRow
                    anchors.centerIn: parent
                    spacing: 4

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        text: "keyboard_capslock"
                        iconSize: 13
                        color: root.errorInk
                    }

                    StyledText {
                        Layout.alignment: Qt.AlignVCenter
                        text: Translation.tr("Caps Lock")
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: Font.DemiBold
                        color: root.errorInk
                    }
                }
            }

            // Ctrl-held keep-awake badge
            Rectangle {
                objectName: "lockKeepAwakePill"
                visible: root.ctrlHeld && root.showLoginView
                implicitWidth: keepAwakeRow.implicitWidth + 14
                implicitHeight: 24
                radius: height / 2
                color: root.accentFill
                border.width: 0

                RowLayout {
                    id: keepAwakeRow
                    anchors.centerIn: parent
                    spacing: 4

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        text: "emoji_food_beverage"
                        iconSize: 13
                        color: root.accentInk
                    }

                    StyledText {
                        Layout.alignment: Qt.AlignVCenter
                        text: Translation.tr("Keep awake")
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: Font.DemiBold
                        color: root.accentInk
                    }
                }
            }

            Loader {
                Layout.alignment: Qt.AlignVCenter
                active: root.context.unlockInProgress
                visible: active
                sourceComponent: StyledIndeterminateProgressBar {
                    width: 120
                }
            }

            StyledText {
                objectName: "lockErrorFeedback"
                visible: GlobalStates.screenUnlockFailed && !root.context.unlockInProgress
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: root.compactTopAuthCopy
                    ? Translation.tr("Wrong password")
                    : Translation.tr("Authentication failed. Try again.")
                font.pixelSize: Appearance.font.pixelSize.smaller
                font.weight: Font.Medium
                color: Appearance.colors.colError
                elide: Text.ElideRight
                maximumLineCount: 1
            }

            RippleButton {
                objectName: "lockCancelPowerButton"
                visible: root.context.targetAction !== LockContext.ActionEnum.Unlock && !root.context.unlockInProgress
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: cancelActionLabel.implicitWidth + 18
                implicitHeight: 24
                buttonRadius: height / 2
                colBackground: root.surfaceControl
                colBackgroundHover: root.surfaceControlHover
                onClicked: {
                    root.context.resetTargetAction()
                    loginPasswordField.forceActiveFocus()
                }

                contentItem: StyledText {
                    id: cancelActionLabel
                    anchors.centerIn: parent
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    text: root.compactTopAuthCopy
                        ? Translation.tr("Cancel")
                        : Translation.tr("Cancel power action")
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.Medium
                    color: root.surfaceText
                }
            }
        }
    }

    // =========================================================================
    // LAYER 3.5: SCULPTED ABYSS MAT PEDESTAL ARCH & LIVING HORIZON FILAMENT
    // =========================================================================

    Item {
        id: authPedestalArch
        objectName: "lockAuthPedestalArch"
        z: 16
        readonly property real archRise: 14
        readonly property real shoulderSpan: 34
        readonly property real desiredWidth: authCard.width + shoulderSpan * 2
        readonly property real desiredLeft: Math.round((root.width - desiredWidth) / 2)
        readonly property bool fitsArtworkEdge: !root.narrowPlaque
            && authCard.width > 160
            && desiredLeft >= (artworkFrame.x + root.frameRadius)
            && (desiredLeft + desiredWidth) <= (artworkFrame.x + artworkFrame.width - root.frameRadius)
        visible: fitsArtworkEdge
        width: Math.max(0, desiredWidth)
        height: archRise + 1
        x: desiredLeft
        y: Math.round(root.artworkBottomY - archRise)

        Canvas {
            id: pedestalCanvas
            anchors.fill: parent
            readonly property color fillMatColor: root.surfaceMat
            onFillMatColorChanged: requestPaint()
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
            Component.onCompleted: requestPaint()

            onPaint: {
                const ctx = getContext("2d")
                if (!ctx || width <= 4 || height <= 2)
                    return
                ctx.reset()
                const w = width
                const h = height
                const rise = authPedestalArch.archRise
                const s = Math.min(authPedestalArch.shoulderSpan, w * 0.22)
                const crestTop = h - rise
                ctx.beginPath()
                ctx.moveTo(0, h)
                ctx.bezierCurveTo(s * 0.56, h, s * 0.44, crestTop, s, crestTop)
                ctx.lineTo(w - s, crestTop)
                ctx.bezierCurveTo(w - s * 0.44, crestTop, w - s * 0.56, h, w, h)
                ctx.closePath()
                ctx.fillStyle = fillMatColor
                ctx.fill()
            }
        }

        // Living Abyss Horizon Accent Filament embedded cleanly in the sculpted mat crest
        Item {
            id: horizonFilamentTrack
            anchors {
                horizontalCenter: parent.horizontalCenter
                top: parent.top
                topMargin: 7
            }
            width: Math.max(48, authCard.width - 56)
            height: 2.5
            clip: true

            Rectangle {
                id: horizonFilamentBar
                anchors.centerIn: parent
                readonly property real idleSpan: horizonFilamentTrack.width * 0.20
                readonly property real typedSpan: Math.min(
                    horizonFilamentTrack.width * 0.86,
                    horizonFilamentTrack.width * (0.34 + loginPasswordField.text.length * 0.045)
                )
                width: root.context.unlockInProgress
                    ? horizonFilamentTrack.width * 0.34
                    : (GlobalStates.screenUnlockFailed
                        ? horizonFilamentTrack.width * 0.78
                        : (loginPasswordField.activeFocus || root.showLoginView ? typedSpan : idleSpan))
                height: parent.height
                radius: height / 2
                color: GlobalStates.screenUnlockFailed || root.context.targetAction === LockContext.ActionEnum.Poweroff
                    ? Appearance.colors.colError
                    : (root.ctrlHeld && root.showLoginView
                        ? Appearance.colors.colTertiary
                        : root.accentFill)
                opacity: GlobalStates.screenUnlockFailed || root.context.unlockInProgress
                    ? 0.96
                    : (loginPasswordField.activeFocus || root.showLoginView ? 0.85 : 0.34)

                property real sweepX: 0
                transform: Translate { x: horizonFilamentBar.sweepX }

                Behavior on width {
                    enabled: Appearance.animationsEnabled && !root._fadeOnlyPowerProfile
                    NumberAnimation { duration: 220; easing.type: Easing.OutCubic }
                }
                Behavior on opacity {
                    enabled: Appearance.animationsEnabled
                    NumberAnimation { duration: 180; easing.type: Easing.OutCubic }
                }
                Behavior on color {
                    enabled: Appearance.animationsEnabled
                    ColorAnimation { duration: 180 }
                }

                SequentialAnimation {
                    running: root.context.unlockInProgress && root.visible
                        && Appearance.animationsEnabled && !root._fadeOnlyPowerProfile
                    loops: Animation.Infinite
                    onRunningChanged: if (!running) horizonFilamentBar.sweepX = 0
                    NumberAnimation {
                        target: horizonFilamentBar
                        property: "sweepX"
                        from: -(horizonFilamentTrack.width * 0.32)
                        to: horizonFilamentTrack.width * 0.32
                        duration: 720
                        easing.type: Easing.InOutSine
                    }
                    NumberAnimation {
                        target: horizonFilamentBar
                        property: "sweepX"
                        from: horizonFilamentTrack.width * 0.32
                        to: -(horizonFilamentTrack.width * 0.32)
                        duration: 720
                        easing.type: Easing.InOutSine
                    }
                }
            }
        }
    }

    // Compact living horizon filament fallback when pedestal arch yields on narrow/shelf layouts
    Item {
        objectName: "lockHorizonFilamentFallback"
        visible: !authPedestalArch.visible
            && authCard.width > 120
            && (!root.narrowPlaque || loginView.y >= heroClockStage.y + heroClockStage.height + 6)
        z: 23
        x: Math.round((root.width - width) / 2)
        y: Math.round(bottomDock.y + loginView.y - 6)
        width: Math.max(48, authCard.width - 56)
        height: 2.5

        Rectangle {
            anchors.centerIn: parent
            readonly property real idleSpan: parent.width * 0.22
            readonly property real typedSpan: Math.min(
                parent.width * 0.86,
                parent.width * (0.34 + loginPasswordField.text.length * 0.045)
            )
            width: root.context.unlockInProgress
                ? parent.width * 0.34
                : (GlobalStates.screenUnlockFailed
                    ? parent.width * 0.78
                    : (loginPasswordField.activeFocus || root.showLoginView ? typedSpan : idleSpan))
            height: parent.height
            radius: height / 2
            color: GlobalStates.screenUnlockFailed || root.context.targetAction === LockContext.ActionEnum.Poweroff
                ? Appearance.colors.colError
                : (root.ctrlHeld && root.showLoginView
                    ? Appearance.colors.colTertiary
                    : root.accentFill)
            opacity: GlobalStates.screenUnlockFailed || root.context.unlockInProgress
                ? 0.96
                : (loginPasswordField.activeFocus || root.showLoginView ? 0.85 : 0.34)
        }
    }

    // =========================================================================
    // LAYER 4: ON-SCREEN VIRTUAL KEYBOARD (Floats cleanly above Bottom Plaque)
    // =========================================================================

    readonly property real _oskTopFloor: root.matTop + 14
    readonly property real _oskBottomCeil: bottomDock.y - (authPedestalArch.visible ? (authPedestalArch.archRise + 12) : 14)
    readonly property real _oskAvailSpan: Math.max(120, root._oskBottomCeil - root._oskTopFloor)
    property bool _oskDeferredReady: false
    Timer {
        id: oskDeferTimer
        interval: 80
        repeat: false
        running: true
        onTriggered: root._oskDeferredReady = true
    }

    Loader {
        id: lockKeyboardLoader
        z: 25
        active: root.oskVisible || root._oskDeferredReady
        asynchronous: !root.oskVisible && Quickshell.env("QT_QUICK_BACKEND") !== "software" && status !== Loader.Ready
        sourceComponent: LockKeyboard {
            id: lockKeyboard
            objectName: "lockVirtualKeyboard"
            visible: root.oskVisible
            readonly property real _maxW: Math.min(root.innerMatSpanW - 28, 900)
            readonly property real _maxH: Math.min(
                root.tightOsk ? 210 : 300,
                Math.max(120, root._oskAvailSpan - 12)
            )
            readonly property real _fitScale: Math.max(
                0.1,
                Math.min(1.0, _maxW / Math.max(1, naturalWidth), _maxH / Math.max(1, naturalHeight))
            )
            width: Math.round(naturalWidth * _fitScale)
            height: Math.round(naturalHeight * _fitScale)
            x: Math.round((root.width - width) / 2)
            y: Math.max(root._oskTopFloor, Math.round(root._oskBottomCeil - height))

            Behavior on y {
                enabled: Appearance.animationsEnabled && !root._fadeOnlyPowerProfile
                NumberAnimation { duration: 240; easing.type: Easing.OutCubic }
            }

            onKeyClicked: key => {
                if (!root.showLoginView)
                    root.switchToLogin()
                loginPasswordField.text += key
                loginPasswordField.cursorPosition = loginPasswordField.text.length
                loginPasswordField.forceActiveFocus()
            }
            onBackspaceClicked: {
                if (loginPasswordField.text.length > 0) {
                    loginPasswordField.text = loginPasswordField.text.slice(0, -1)
                    loginPasswordField.cursorPosition = loginPasswordField.text.length
                }
                loginPasswordField.forceActiveFocus()
            }
            onEnterClicked: root.submitUnlock()
            onEscapeClicked: root.handleEscapeKey()
            onCloseRequested: {
                root.oskVisible = false
                root.forceFieldFocus()
            }
        }
    }

    // =========================================================================
    // LAYER 5: CURATORIAL BOTTOM PLAQUE (Symmetrical Around Exact Screen Center)
    // =========================================================================

    Item {
        id: bottomDock
        objectName: "lockBottomDock"
        z: 22
        x: root.matSide
        y: root.artworkBottomY
        width: root.innerMatSpanW
        height: root.bottomPlaqueHeight

        readonly property real _wingPad: 6
        readonly property real _wingGap: root.width < 1120 ? 12 : 18
        readonly property real _safeDesktopHalfSpan: Math.min(
            bottomDock.width / 2 - (heroClockStage.implicitWidth + _wingPad + _wingGap),
            bottomDock.width / 2 - (powerDock.implicitWidth + _wingPad + _wingGap)
        )
        readonly property real _centeredAuthWidth: root.narrowPlaque
            ? Math.min(436, Math.max(220, bottomDock.width - 8))
            : Math.max(200, Math.min(436, Math.floor(Math.max(100, _safeDesktopHalfSpan) * 2)))

        // ── ZONE A (Left Wing): Editorial Gallery Clock + Vertical Accent Rule + Stacked Date + Weather ──
        Item {
            id: heroClockStage
            objectName: "lockClockStage"
            x: bottomDock._wingPad
            y: root.narrowPlaque
                ? 8
                : Math.round((bottomDock.height - height) / 2)
            width: implicitWidth
            height: implicitHeight
            implicitWidth: clockPlaqueRow.implicitWidth
            implicitHeight: clockPlaqueRow.implicitHeight

            RowLayout {
                id: clockPlaqueRow
                anchors.verticalCenter: parent.verticalCenter
                spacing: root.ultraNarrowPlaque ? 9 : 13

                // Crisp bold tabular gallery clock
                Text {
                    id: clockText
                    objectName: "lockClockText"
                    Layout.alignment: Qt.AlignVCenter
                    text: DateTime.time
                    font.pixelSize: Math.round((root.narrowPlaque ? 32 : (root.width < 1160 ? 36 : (root.clockStyle === "minimal" ? 38 : 42))) * Math.min(1.18, Appearance.fontSizeScale))
                    font.weight: root.clockStyle === "minimal" ? Font.Light : Font.Bold
                    font.variableAxes: ({ "wght": root.clockStyle === "minimal" ? 300 : 700 })
                    font.family: Appearance.font.family.numbers
                    font.letterSpacing: -0.6
                    color: root.surfaceText
                }

                // Signature vertical Abyss accent rule separating time & curatorial date
                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    width: 2.5
                    height: Math.round(clockText.implicitHeight * 0.58)
                    radius: 1.25
                    color: root.accentFill
                }

                // Editorial tracked uppercase Weekday + crisp Day Month
                ColumnLayout {
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 2

                    StyledText {
                        id: weekdayText
                        text: Qt.formatDate(DateTime.clock.date, "dddd")
                        font.pixelSize: Math.round(10.5 * Math.min(1.16, Appearance.fontSizeScale))
                        font.weight: Font.Bold
                        font.letterSpacing: 1.2
                        font.capitalization: Font.AllUppercase
                        font.family: Appearance.font.family.title
                        color: root.surfaceSubtext
                    }

                    StyledText {
                        id: dateText
                        objectName: "lockDateText"
                        text: Qt.formatDate(DateTime.clock.date, "d MMMM")
                        font.pixelSize: Math.round(13 * Math.min(1.16, Appearance.fontSizeScale))
                        font.weight: Font.DemiBold
                        color: root.surfaceText
                    }
                }

                // Minimal inline weather readout (yields gracefully on tight widths so auth bar stays dead-center)
                Rectangle {
                    visible: weatherCapsule.visible
                    Layout.alignment: Qt.AlignVCenter
                    width: 1
                    height: 22
                    color: root.surfaceHairline
                }

                Item {
                    id: weatherCapsule
                    objectName: "lockWeatherCapsule"
                    readonly property string _cleanTemp: String(Weather.data?.temp ?? "").trim()
                    readonly property bool _hasValidTemp: _cleanTemp.length > 0
                        && !_cleanTemp.startsWith("--")
                        && _cleanTemp !== "?"
                    visible: root.showWeather
                        && _hasValidTemp
                        && !root.narrowPlaque
                        && root.width >= (Appearance.fontSizeScale > 1.2 ? 1420 : 1240)
                    Layout.alignment: Qt.AlignVCenter
                    implicitWidth: visible ? weatherRow.implicitWidth : 0
                    implicitHeight: visible ? weatherRow.implicitHeight : 0

                    RowLayout {
                        id: weatherRow
                        anchors.centerIn: parent
                        spacing: 7

                        MaterialSymbol {
                            Layout.alignment: Qt.AlignVCenter
                            text: Icons.getWeatherIcon(Weather.data?.wCode ?? "113", Weather.isNightNow()) ?? "cloud"
                            iconSize: 19
                            fill: 1
                            color: Appearance.colors.colPrimary
                        }

                        ColumnLayout {
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 0

                            StyledText {
                                text: weatherCapsule._cleanTemp
                                font.pixelSize: Appearance.font.pixelSize.small
                                font.weight: Font.DemiBold
                                font.family: Appearance.font.family.numbers
                                font.variableAxes: ({ "wght": 600 })
                                color: root.surfaceText
                            }

                            StyledText {
                                objectName: "lockWeatherCity"
                                visible: Weather.showVisibleCity && text.length > 0 && root.width >= 1400
                                Layout.maximumWidth: 112
                                text: Weather.visibleCity
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: root.surfaceSubtext
                                elide: Text.ElideRight
                                maximumLineCount: 1
                            }
                        }
                    }
                }
            }
        }

        // ── ZONE B (EXACT HORIZONTAL SCREEN CENTER): Signature Abyss Auth Capsule ──
        Item {
            id: loginView
            objectName: "lockLoginView"
            anchors.horizontalCenter: parent.horizontalCenter
            y: root.narrowPlaque
                ? Math.max(heroClockStage.y + heroClockStage.height + 10, bottomDock.height - height - 8)
                : Math.max(4, Math.round((bottomDock.height - height) / 2) - 4)
            width: bottomDock._centeredAuthWidth
            height: authCard.height
            implicitWidth: width
            implicitHeight: authCard.height

            Rectangle {
                id: authCard
                objectName: "lockAuthCard"
                anchors.centerIn: parent
                width: parent.width
                height: Math.round(Math.max(44, Math.min(52, 46 * Math.min(1.15, Appearance.fontSizeScale))))
                radius: height / 2
                color: GlobalStates.screenUnlockFailed
                    ? ColorUtils.mix(root.surfaceControl, Appearance.colors.colErrorContainer, 0.76)
                    : (loginPasswordField.activeFocus || root.showLoginView
                        ? root.surfaceControlHover
                        : root.surfaceControl)
                border.width: loginPasswordField.activeFocus || GlobalStates.screenUnlockFailed ? 1.6 : 1
                border.color: GlobalStates.screenUnlockFailed
                    ? Appearance.colors.colError
                    : (root.context.unlockInProgress
                        ? Appearance.colors.colPrimary
                        : (loginPasswordField.activeFocus || root.showLoginView
                            ? Qt.alpha(Appearance.colors.colPrimary, 0.72)
                            : root.surfaceHairline))

                property real shakeOffset: 0
                transform: Translate { x: authCard.shakeOffset }

                Behavior on color {
                    enabled: Appearance.animationsEnabled
                    ColorAnimation { duration: 150 }
                }
                Behavior on border.color {
                    enabled: Appearance.animationsEnabled
                    ColorAnimation { duration: 150 }
                }

                MouseArea {
                    anchors.fill: parent
                    onClicked: mouse => {
                        mouse.accepted = true
                        if (!root.showLoginView)
                            root.switchToLogin()
                        else
                            root.forceFieldFocus()
                    }
                }

                RowLayout {
                    id: passwordContainer
                    objectName: "lockPasswordContainer"
                    anchors {
                        fill: parent
                        leftMargin: 6
                        rightMargin: 6
                    }
                    spacing: 8

                    // User circular avatar medallion with dual-ring live status halo
                    Item {
                        id: avatarContainer
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 34
                        implicitHeight: 34

                        Rectangle {
                            id: avatarRing
                            anchors.centerIn: parent
                            width: 34
                            height: 34
                            radius: 17
                            color: "transparent"
                            border.width: root.context.unlockInProgress || GlobalStates.screenUnlockFailed ? 2 : 1.25
                            border.color: GlobalStates.screenUnlockFailed
                                ? Appearance.colors.colError
                                : (root.context.targetAction === LockContext.ActionEnum.Poweroff
                                    ? Appearance.colors.colError
                                    : (loginPasswordField.activeFocus || root.context.unlockInProgress
                                        ? Appearance.colors.colPrimary
                                        : root.surfaceHairline))

                            SequentialAnimation {
                                running: root.context.unlockInProgress && root.visible
                                    && Appearance.animationsEnabled && !root._fadeOnlyPowerProfile
                                loops: Animation.Infinite
                                onRunningChanged: if (!running) avatarRing.opacity = 1.0
                                NumberAnimation { target: avatarRing; property: "opacity"; to: 0.30; duration: 500; easing.type: Easing.InOutSine }
                                NumberAnimation { target: avatarRing; property: "opacity"; to: 1.0; duration: 500; easing.type: Easing.InOutSine }
                            }
                        }

                        Rectangle {
                            id: avatarCircle
                            anchors.centerIn: parent
                            width: 30
                            height: 30
                            radius: 15
                            color: root.accentFill
                            clip: true

                            Image {
                                id: avatarImage
                                anchors.fill: parent
                                source: lockAvatarResolver.resolvedSource
                                fillMode: Image.PreserveAspectCrop
                                asynchronous: true
                                cache: true
                                smooth: true
                                mipmap: true
                                sourceSize: Qt.size(64, 64)
                                visible: false
                            }

                            OpacityMask {
                                anchors.fill: avatarCircle
                                source: avatarImage
                                maskSource: Rectangle {
                                    width: avatarCircle.width
                                    height: avatarCircle.height
                                    radius: avatarCircle.radius
                                }
                                visible: avatarImage.status === Image.Ready
                            }

                            QtObject {
                                id: lockAvatarResolver
                                property int avatarIndex: 0
                                readonly property string resolvedSource: Directories.avatarSourceAt(avatarIndex)
                                readonly property string primaryWatch: Directories.userAvatarSourcePrimary
                                onPrimaryWatchChanged: avatarIndex = 0
                                readonly property int imgStatus: avatarImage.status
                                onImgStatusChanged: {
                                    if (imgStatus === Image.Error) {
                                        const nextIdx = avatarIndex + 1
                                        if (nextIdx < Directories.userAvatarPaths.length) {
                                            Qt.callLater(() => {
                                                if (lockAvatarResolver && nextIdx < Directories.userAvatarPaths.length)
                                                    lockAvatarResolver.avatarIndex = nextIdx
                                            })
                                        }
                                    }
                                }
                            }

                            StyledText {
                                anchors.centerIn: parent
                                text: (SystemInfo.displayName || SystemInfo.username || "?").charAt(0).toUpperCase()
                                font.pixelSize: 13
                                font.weight: Font.Bold
                                color: root.accentInk
                                visible: avatarImage.status !== Image.Ready
                            }
                        }
                    }

                    // Username label + crisp vertical divider
                    StyledText {
                        id: userNameLabel
                        visible: authCard.width >= 270
                        Layout.alignment: Qt.AlignVCenter
                        Layout.maximumWidth: authCard.width < 340 ? 74 : 112
                        text: SystemInfo.username || SystemInfo.displayName || ""
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.DemiBold
                        color: root.surfaceText
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }

                    Rectangle {
                        visible: userNameLabel.visible
                        Layout.alignment: Qt.AlignVCenter
                        width: 1
                        height: 16
                        color: root.surfaceHairline
                    }

                    // Fingerprint icon cue when configured
                    MaterialSymbol {
                        visible: root.context.fingerprintsConfigured && loginPasswordField.text.length === 0
                        Layout.alignment: Qt.AlignVCenter
                        text: "fingerprint"
                        iconSize: 17
                        fill: 1
                        color: loginPasswordField.activeFocus ? Appearance.colors.colPrimary : root.surfaceSubtext
                    }

                    // Password input field + Material PasswordChars
                    TextInput {
                        id: loginPasswordField
                        objectName: "lockPasswordInput"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 64
                        verticalAlignment: Text.AlignVCenter
                        clip: true

                        readonly property bool useMaterialShapes: (Config.options?.lock?.materialShapeChars ?? true) && !root.passwordRevealed
                        echoMode: root.passwordRevealed ? TextInput.Normal : TextInput.Password
                        inputMethodHints: Qt.ImhSensitiveData
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.family: Appearance.font.family.main
                        color: useMaterialShapes ? "transparent" : root.surfaceText
                        selectionColor: root.accentFill
                        selectedTextColor: root.accentInk
                        enabled: !root.context.unlockInProgress

                        cursorDelegate: Rectangle {
                            id: lockCaretRect
                            visible: !loginPasswordField.useMaterialShapes && loginPasswordField.activeFocus
                            width: visible ? 1.8 : 0
                            radius: 1
                            color: root.surfaceText

                            SequentialAnimation on opacity {
                                running: lockCaretRect.visible && Appearance.animationsEnabled
                                loops: Animation.Infinite
                                NumberAnimation { from: 1; to: 1; duration: 520 }
                                NumberAnimation { from: 0; to: 0; duration: 520 }
                            }
                        }

                        StyledText {
                            anchors.fill: parent
                            verticalAlignment: Text.AlignVCenter
                            visible: loginPasswordField.text.length === 0
                            text: GlobalStates.screenUnlockFailed
                                ? Translation.tr("Incorrect password")
                                : (root.context.targetAction === LockContext.ActionEnum.Poweroff
                                    ? Translation.tr("Password to shut down")
                                    : (root.context.targetAction === LockContext.ActionEnum.Reboot
                                        ? Translation.tr("Password to restart")
                                        : (!root.showLoginView && root.showHintText
                                            ? Translation.tr("Type password to unlock")
                                            : Translation.tr("Password"))))
                            font.pixelSize: loginPasswordField.font.pixelSize
                            font.family: loginPasswordField.font.family
                            color: GlobalStates.screenUnlockFailed
                                ? Appearance.colors.colError
                                : root.surfaceSubtext
                            elide: Text.ElideRight
                        }

                        onActiveFocusChanged: {
                            if (activeFocus && !root.showLoginView)
                                root.currentView = "login"
                        }

                        onTextChanged: {
                            root.context.currentText = text
                            if (text.length === 0)
                                root.passwordRevealed = false
                        }

                        onAccepted: root.submitUnlock()

                        Connections {
                            target: root.context
                            function onCurrentTextChanged() {
                                if (loginPasswordField.text !== root.context.currentText)
                                    loginPasswordField.text = root.context.currentText
                            }
                        }

                        Keys.onPressed: event => {
                            if (!root.isNonWakeKey(event))
                                root.context.resetClearTimer()
                        }

                        Loader {
                            active: loginPasswordField.useMaterialShapes && loginPasswordField.text.length > 0
                            anchors {
                                fill: parent
                                leftMargin: 2
                                rightMargin: 2
                            }
                            sourceComponent: PasswordChars {
                                objectName: "lockPasswordChars"
                                length: root.context.currentText.length
                                charColor: GlobalStates.screenUnlockFailed
                                    ? ColorUtils.ensureReadable(root.surfaceText, authCard.color, 5.2)
                                    : root.surfaceText
                                accentColor: GlobalStates.screenUnlockFailed || root.context.targetAction === LockContext.ActionEnum.Poweroff
                                    ? Appearance.colors.colError
                                    : root.accentFill
                            }
                        }
                    }

                    // Subtle clear/back button when in login view with empty field
                    RippleButton {
                        id: backToClockBtn
                        objectName: "lockBackButton"
                        visible: root.showLoginView && loginPasswordField.text.length === 0 && !root.context.unlockInProgress
                        Accessible.name: Translation.tr("Back")
                        implicitWidth: 28
                        implicitHeight: 28
                        buttonRadius: 14
                        colBackground: "transparent"
                        colBackgroundHover: root.surfaceControlActive
                        onClicked: root.returnToClock()

                        contentItem: Item {
                            MaterialSymbol {
                                anchors.centerIn: parent
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                text: "close"
                                iconSize: 15
                                color: root.surfaceSubtext
                            }
                        }

                        StyledToolTip { text: Translation.tr("Clear focus") }
                    }

                    // Password peek toggle
                    RippleButton {
                        id: peekButton
                        objectName: "lockPasswordPeekButton"
                        visible: loginPasswordField.text.length > 0 && !root.context.unlockInProgress
                        Accessible.name: root.passwordRevealed ? Translation.tr("Hide password") : Translation.tr("Show password")
                        implicitWidth: 30
                        implicitHeight: 30
                        buttonRadius: 15
                        toggled: root.passwordRevealed
                        colBackground: "transparent"
                        colBackgroundHover: root.surfaceControlHover
                        colBackgroundToggled: root.surfaceControlActive
                        colBackgroundToggledHover: root.surfaceControlHover
                        onClicked: {
                            root.passwordRevealed = !root.passwordRevealed
                            loginPasswordField.forceActiveFocus()
                        }

                        contentItem: Item {
                            MaterialSymbol {
                                anchors.centerIn: parent
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                text: root.passwordRevealed ? "visibility_off" : "visibility"
                                iconSize: 17
                                color: root.passwordRevealed ? Appearance.colors.colPrimary : root.surfaceSubtext
                            }
                        }

                        StyledToolTip {
                            text: root.passwordRevealed ? Translation.tr("Hide password") : Translation.tr("Show password")
                        }
                    }

                    // Symmetrical circular submit medallion (quiet tonal cue when idle -> vibrant accent when ready)
                    RippleButton {
                        id: submitButton
                        objectName: "lockSubmitButton"
                        readonly property bool readyToSubmit: loginPasswordField.text.length > 0
                            || root.context.targetAction !== LockContext.ActionEnum.Unlock
                            || root.context.unlockInProgress
                        Accessible.name: Translation.tr("Unlock")
                        implicitWidth: 34
                        implicitHeight: 34
                        buttonRadius: 17
                        enabled: !root.context.unlockInProgress
                        colBackground: root.context.targetAction === LockContext.ActionEnum.Poweroff
                            ? root.errorSurface
                            : (readyToSubmit ? root.accentFill : root.surfaceControlActive)
                        colBackgroundHover: root.context.targetAction === LockContext.ActionEnum.Poweroff
                            ? ColorUtils.tonalStep(root.errorSurface, root._isLightSurface ? -0.04 : 0.04, 1.04)
                            : (readyToSubmit ? root.accentFillHover : root.surfaceControlHover)
                        colRipple: root.context.targetAction === LockContext.ActionEnum.Poweroff
                            ? Qt.alpha(Appearance.colors.colError, 0.30)
                            : Appearance.colors.colPrimaryActive
                        onClicked: {
                            if (loginPasswordField.text.length > 0)
                                root.submitUnlock()
                            else if (!root.showLoginView)
                                root.switchToLogin()
                            else
                                loginPasswordField.forceActiveFocus()
                        }

                        contentItem: Item {
                            MaterialSymbol {
                                anchors.centerIn: parent
                                horizontalAlignment: Text.AlignHCenter
                                verticalAlignment: Text.AlignVCenter
                                text: {
                                    if (root.context.targetAction === LockContext.ActionEnum.Poweroff)
                                        return "power_settings_new"
                                    if (root.context.targetAction === LockContext.ActionEnum.Reboot)
                                        return "restart_alt"
                                    if (!submitButton.readyToSubmit)
                                        return "arrow_forward"
                                    return root.ctrlHeld ? "emoji_food_beverage" : "arrow_forward"
                                }
                                iconSize: 18
                                color: root.context.targetAction === LockContext.ActionEnum.Poweroff
                                    ? root.errorInk
                                    : (submitButton.readyToSubmit ? root.accentInk : root.surfaceSubtext)
                            }
                        }
                    }
                }

                SequentialAnimation {
                    id: wrongPasswordShakeAnim
                    NumberAnimation { target: authCard; property: "shakeOffset"; to: -12; duration: 45 }
                    NumberAnimation { target: authCard; property: "shakeOffset"; to: 12; duration: 45 }
                    NumberAnimation { target: authCard; property: "shakeOffset"; to: -7; duration: 38 }
                    NumberAnimation { target: authCard; property: "shakeOffset"; to: 7; duration: 38 }
                    NumberAnimation { target: authCard; property: "shakeOffset"; to: 0; duration: 30 }
                }

                Connections {
                    target: GlobalStates
                    function onScreenUnlockFailedChanged() {
                        if (GlobalStates.screenUnlockFailed && root.hasAttemptedUnlock)
                            wrongPasswordShakeAnim.restart()
                    }
                }
            }
        }

        // ── ZONE C (Right Wing): Compositor Session Stamp + Sculpted OSK & Power Controls ──
        Item {
            id: powerDock
            objectName: "lockPowerDock"
            x: Math.round(bottomDock.width - width - bottomDock._wingPad)
            y: root.narrowPlaque
                ? Math.round(heroClockStage.y + (heroClockStage.height - height) / 2)
                : Math.round((bottomDock.height - height) / 2)
            width: implicitWidth
            height: implicitHeight
            implicitWidth: powerDockRow.implicitWidth
            implicitHeight: Math.max(36, powerDockRow.implicitHeight)

            MouseArea {
                anchors.fill: parent
                onClicked: mouse => mouse.accepted = true
            }

            RowLayout {
                id: powerDockRow
                anchors.centerIn: parent
                spacing: root.ultraNarrowPlaque ? 4 : 6

                // Compositor session stamp (e.g., monitor icon + "Niri")
                RowLayout {
                    visible: !root.ultraNarrowPlaque && !(root.width < 1100 && Appearance.fontSizeScale > 1.25)
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 5

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignVCenter
                        text: "desktop_windows"
                        iconSize: 15
                        color: root.surfaceSubtext
                    }

                    StyledText {
                        objectName: "lockSessionLabel"
                        Layout.alignment: Qt.AlignVCenter
                        text: root.compositorSessionLabel
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.Medium
                        color: root.surfaceSubtext
                    }
                }

                Rectangle {
                    visible: !root.ultraNarrowPlaque && !(root.width < 1100 && Appearance.fontSizeScale > 1.25)
                    Layout.alignment: Qt.AlignVCenter
                    width: 1
                    height: 16
                    color: root.surfaceHairline
                }

                LockDockButton {
                    objectName: "lockOskButton"
                    iconName: "keyboard"
                    tooltip: Translation.tr("Virtual keyboard")
                    toggled: root.oskVisible
                    onClicked: {
                        if (!root.showLoginView) {
                            root.switchToLogin()
                            root.oskVisible = true
                        } else {
                            root.oskVisible = !root.oskVisible
                            if (!root.oskVisible)
                                root.forceFieldFocus()
                        }
                    }
                }

                LockDockButton {
                    objectName: "lockSleepButton"
                    visible: root.showPowerButtons
                    iconName: "dark_mode"
                    tooltip: Translation.tr("Sleep")
                    onClicked: Session.suspend()
                }

                LockDockButton {
                    objectName: "lockRestartButton"
                    visible: root.showPowerButtons
                    iconName: "restart_alt"
                    tooltip: Translation.tr("Restart")
                    toggled: root.context.targetAction === LockContext.ActionEnum.Reboot
                    onClicked: root.triggerPowerAction(LockContext.ActionEnum.Reboot)
                }

                LockDockButton {
                    objectName: "lockPoweroffButton"
                    visible: root.showPowerButtons
                    iconName: "power_settings_new"
                    tooltip: Translation.tr("Shut down")
                    destructive: true
                    toggled: root.context.targetAction === LockContext.ActionEnum.Poweroff
                    onClicked: root.triggerPowerAction(LockContext.ActionEnum.Poweroff)
                }
            }
        }
    }

    // =========================================================================
    // INPUT, FOCUS & LIFECYCLE COORDINATION
    // =========================================================================

    hoverEnabled: true
    acceptedButtons: Qt.LeftButton
    focus: true
    activeFocusOnTab: true

    function submitUnlock(): void {
        if (root.context.currentText.length === 0 || root.context.unlockInProgress)
            return
        root.hasAttemptedUnlock = true
        root.context.tryUnlock(root.ctrlHeld)
    }

    function triggerPowerAction(action): void {
        if (!root.requirePasswordToPower) {
            root.context.unlocked(action)
            return
        }
        if (root.context.targetAction === action) {
            root.context.resetTargetAction()
        } else {
            root.context.targetAction = action
            if (!root.showLoginView)
                root.switchToLogin()
            else
                loginPasswordField.forceActiveFocus()
        }
    }

    function forceFieldFocus(): void {
        if (root.showLoginView)
            loginPasswordField.forceActiveFocus()
    }

    function switchToLogin(): void {
        root.currentView = "login"
        loginPasswordField.forceActiveFocus()
        Qt.callLater(() => {
            if (root.showLoginView)
                loginPasswordField.forceActiveFocus()
        })
    }

    function returnToClock(): void {
        root.closeTopDrawers()
        root.passwordRevealed = false
        root.oskVisible = false
        if (lockKeyboardLoader.item) lockKeyboardLoader.item.resetModifiers()
        root.ctrlHeld = false
        root.context.resetTargetAction()
        root.context.clearText()
        GlobalStates.screenUnlockFailed = false
        root.currentView = "clock"
        Qt.callLater(() => root.forceActiveFocus())
    }

    function handleEscapeKey(): void {
        if (root.mediaDrawerOpen || root.notifDrawerOpen) {
            root.closeTopDrawers()
        } else if (root.context.currentText.length > 0) {
            root.context.currentText = ""
            root.passwordRevealed = false
        } else if (root.context.targetAction !== LockContext.ActionEnum.Unlock) {
            root.context.resetTargetAction()
        } else if (root.oskVisible) {
            root.oskVisible = false
            root.forceFieldFocus()
        } else if (root.showLoginView) {
            root.returnToClock()
        }
    }

    onClicked: {
        if (root.mediaDrawerOpen || root.notifDrawerOpen) {
            root.closeTopDrawers()
            return
        }
        if (!root.showLoginView)
            root.switchToLogin()
        else
            root.forceFieldFocus()
    }

    onPositionChanged: {
        if (root.showLoginView)
            root.forceFieldFocus()
    }

    Connections {
        target: root.context
        function onShouldReFocus() {
            if (root.showLoginView)
                root.forceFieldFocus()
            else
                root.forceActiveFocus()
        }
    }

    function isNonWakeKey(event): bool {
        const k = event.key
        if (k === Qt.Key_Shift || k === Qt.Key_Control || k === Qt.Key_Alt
                || k === Qt.Key_AltGr || k === Qt.Key_Meta || k === Qt.Key_CapsLock
                || k === Qt.Key_NumLock || k === Qt.Key_ScrollLock
                || k === Qt.Key_Super_L || k === Qt.Key_Super_R
                || k === Qt.Key_Hyper_L || k === Qt.Key_Hyper_R
                || k === Qt.Key_Menu || k === Qt.Key_Mode_switch) {
            return true
        }
        if (k === Qt.Key_Pause || k === Qt.Key_Print || k === Qt.Key_SysReq
                || k === Qt.Key_Help || k === Qt.Key_Direction_L || k === Qt.Key_Direction_R) {
            return true
        }
        if (k >= Qt.Key_F1 && k <= Qt.Key_F35)
            return true
        if ((k >= Qt.Key_Back && k <= Qt.Key_Redo)
                || (k >= Qt.Key_Cancel && k <= Qt.Key_Exit)
                || (k >= Qt.Key_Context1 && k <= Qt.Key_CameraFocus)
                || k === Qt.Key_MediaLast) {
            return true
        }
        if (k === Qt.Key_VolumeUp || k === Qt.Key_VolumeDown || k === Qt.Key_VolumeMute
                || k === Qt.Key_MicMute || k === Qt.Key_MicVolumeUp || k === Qt.Key_MicVolumeDown
                || k === Qt.Key_MediaPlay || k === Qt.Key_MediaPause
                || k === Qt.Key_MediaTogglePlayPause || k === Qt.Key_MediaNext
                || k === Qt.Key_MediaPrevious || k === Qt.Key_MediaStop
                || k === Qt.Key_MonBrightnessUp || k === Qt.Key_MonBrightnessDown
                || k === Qt.Key_KeyboardBrightnessUp || k === Qt.Key_KeyboardBrightnessDown
                || k === Qt.Key_KeyboardLightOnOff
                || k === Qt.Key_Sleep || k === Qt.Key_PowerOff || k === Qt.Key_PowerDown
                || k === Qt.Key_Suspend || k === Qt.Key_Hibernate || k === Qt.Key_WakeUp
                || k === Qt.Key_ScreenSaver) {
            return true
        }
        if (k === Qt.Key_unknown && (!event.text || event.text.length === 0))
            return true
        return false
    }

    Keys.onPressed: event => {
        if (event.key === Qt.Key_Control) {
            root.ctrlHeld = true
            event.accepted = false
            return
        }

        if (root.isNonWakeKey(event)) {
            event.accepted = false
            return
        }

        root.context.resetClearTimer()

        if (event.key === Qt.Key_Escape) {
            root.handleEscapeKey()
            event.accepted = true
            return
        }

        const hasCtrlAltMeta = Boolean(event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier))
        const isFirstKeyChar = event.key !== Qt.Key_Space
            && event.text.length === 1
            && event.text.charCodeAt(0) > 32
            && !hasCtrlAltMeta
        const isPrintable = event.text.length === 1
            && event.text.charCodeAt(0) >= 32
            && !hasCtrlAltMeta
        if (!root.showLoginView) {
            if (hasCtrlAltMeta) {
                event.accepted = false
                return
            }
            root.currentView = "login"
            if (isFirstKeyChar) {
                loginPasswordField.text += event.text
                loginPasswordField.cursorPosition = loginPasswordField.text.length
            }
            loginPasswordField.forceActiveFocus()
            Qt.callLater(() => {
                if (root.showLoginView)
                    loginPasswordField.forceActiveFocus()
            })
            event.accepted = true
            return
        }

        if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            root.submitUnlock()
            event.accepted = true
            return
        }

        if (!loginPasswordField.activeFocus) {
            if (isPrintable) {
                loginPasswordField.text += event.text
                loginPasswordField.cursorPosition = loginPasswordField.text.length
                event.accepted = true
            }
            loginPasswordField.forceActiveFocus()
        }
    }

    Keys.onReleased: event => {
        if (event.key === Qt.Key_Control)
            root.ctrlHeld = false
        if (root.showLoginView && !root.isNonWakeKey(event))
            root.forceFieldFocus()
        event.accepted = false
    }

    Component.onCompleted: {
        root.closeTopDrawers()
        root.currentView = "clock"
        root.passwordRevealed = false
        root.oskVisible = false
        root.ctrlHeld = false
        GlobalStates.screenUnlockFailed = false
        root.hasAttemptedUnlock = false
        if (root.hasActiveMedia)
            MediaArtwork.refresh()
        if (root._wallpaperFillMode === "tile" && root._tileDimPath)
            Wallpapers.ensureWallpaperDimensions(root._tileDimPath)
        Qt.callLater(() => root.forceActiveFocus())
    }

    Connections {
        target: GlobalStates
        function onScreenLockedChanged() {
            root.closeTopDrawers()
            if (GlobalStates.screenLocked) {
                root.currentView = "clock"
                root.passwordRevealed = false
                root.oskVisible = false
                if (lockKeyboardLoader.item) lockKeyboardLoader.item.resetModifiers()
                root.ctrlHeld = false
                root.hasAttemptedUnlock = false
                GlobalStates.screenUnlockFailed = false
                if (root.hasActiveMedia)
                    MediaArtwork.refresh()
                focusEnsureTimer.attempts = 0
                focusEnsureTimer._needsFocusRetry = true
                Qt.callLater(() => root.forceActiveFocus())
            } else {
                root.passwordRevealed = false
                root.oskVisible = false
                if (lockKeyboardLoader.item) lockKeyboardLoader.item.resetModifiers()
                root.ctrlHeld = false
                focusEnsureTimer._needsFocusRetry = false
            }
        }
    }

    onVisibleChanged: {
        if (root.visible && GlobalStates.screenLocked) {
            focusEnsureTimer.attempts = 0
            focusEnsureTimer._needsFocusRetry = true
        }
    }

    Timer {
        id: focusEnsureTimer
        interval: 100
        property bool _needsFocusRetry: true
        property int attempts: 0
        running: GlobalStates.screenLocked && root.visible && _needsFocusRetry
        repeat: true
        onTriggered: {
            attempts++
            if (attempts > 30) {
                _needsFocusRetry = false
                return
            }
            if (root.showLoginView) {
                if (!loginPasswordField.activeFocus)
                    loginPasswordField.forceActiveFocus()
                else
                    _needsFocusRetry = false
            } else if (!root.activeFocus) {
                root.forceActiveFocus()
            } else {
                _needsFocusRetry = false
            }
        }
        onRunningChanged: {
            if (running)
                attempts = 0
        }
    }

    // =========================================================================
    // COMPONENT: LockNotifIconBadge (Adaptive backing for dark symbolic & app icons)
    // =========================================================================

    component LockNotifIconBadge: Rectangle {
        id: iconBadge
        objectName: "lockNotifIconBadge"
        property var appIcon: ""
        property var image: ""
        property var summary: ""
        property var urgency: NotificationUrgency.Normal
        property int badgeSize: 34

        readonly property int _normalizedUrgency: {
            if (iconBadge.urgency === NotificationUrgency.Critical || iconBadge.urgency === 2)
                return NotificationUrgency.Critical
            if (typeof iconBadge.urgency === "string") {
                const s = iconBadge.urgency.trim().toLowerCase()
                if (s === "critical" || s === "2")
                    return NotificationUrgency.Critical
                if (s === "low" || s === "0")
                    return NotificationUrgency.Low
                return NotificationUrgency.Normal
            }
            if (iconBadge.urgency === NotificationUrgency.Low || iconBadge.urgency === 0)
                return NotificationUrgency.Low
            return NotificationUrgency.Normal
        }

        readonly property bool isCritical: notifIcon.isUrgent
        readonly property bool rendersThemeIcon: !notifIcon.hasVisualImage
            && !notifIcon.preferMaterialSymbol
            && notifIcon.effectiveAppIcon !== ""

        function _midContrastWell(hue: real, sat: real): color {
            let best = Qt.hsla(hue, sat, 0.47, 1.0)
            let bestScore = -1
            for (let l = 0.34; l <= 0.581; l += 0.02) {
                const candidate = Qt.hsla(hue, sat, l, 1.0)
                const score = Math.min(
                    ColorUtils.contrastRatio("#232629", candidate),
                    ColorUtils.contrastRatio("#dedede", candidate)
                )
                if (score > bestScore) {
                    bestScore = score
                    best = candidate
                }
            }
            return best
        }

        readonly property real _wellHue: Appearance.colors.colPrimary.hslSaturation > 0.03
            ? Appearance.colors.colPrimary.hslHue
            : root.surfaceCardSolid.hslHue
        readonly property real _wellSat: iconBadge.isCritical
            ? Math.min(0.46, Math.max(0.28, Appearance.colors.colPrimary.hslSaturation * 0.72))
            : Math.min(0.18, Appearance.colors.colPrimary.hslSaturation * 0.35)
        readonly property color _themeIconWellColor: iconBadge._midContrastWell(iconBadge._wellHue, iconBadge._wellSat)
        readonly property color _symbolWellColor: iconBadge.isCritical
            ? Appearance.colors.colPrimaryContainer
            : (ColorUtils.contrastRatio(Appearance.colors.colOnSecondaryContainer, root.surfaceControl) >= 4.5
                ? root.surfaceControl
                : Appearance.colors.colSecondaryContainer)

        implicitWidth: badgeSize
        implicitHeight: badgeSize
        radius: notifIcon.hasVisualImage ? badgeSize / 2 : Math.round(badgeSize * 0.30)
        color: notifIcon.hasVisualImage
            ? "transparent"
            : (iconBadge.rendersThemeIcon ? iconBadge._themeIconWellColor : iconBadge._symbolWellColor)
        border.width: notifIcon.hasVisualImage ? 0 : 1
        border.color: iconBadge.isCritical
            ? Qt.alpha(Appearance.colors.colPrimary, root._isLightSurface ? 0.75 : 0.90)
            : (iconBadge.rendersThemeIcon
                ? Qt.alpha(root.surfaceText, root._isLightSurface ? 0.22 : 0.26)
                : Qt.alpha(Appearance.colors.colOutlineVariant, 0.32))

        NotificationAppIcon {
            id: notifIcon
            anchors.centerIn: parent
            implicitSize: iconBadge.badgeSize
            appIcon: iconBadge.appIcon
            image: root.safeLockNotificationImage(iconBadge.image)
            summary: iconBadge.summary
            urgency: iconBadge._normalizedUrgency
            color: "transparent"
        }
    }

    // =========================================================================
    // COMPONENT: LockDockButton (WCAG >= 5.0 explicit toggled contrast)
    // =========================================================================

    component LockDockButton: RippleButton {
        id: dockBtn
        required property string iconName
        property string tooltip: ""
        property bool destructive: false

        readonly property color activeBg: dockBtn.destructive
            ? root.errorSurface
            : root.accentFill
        readonly property color activeBgHover: ColorUtils.tonalStep(
            dockBtn.activeBg, root._isLightSurface ? -0.04 : 0.04, 1.04)
        readonly property color activeInkColor: dockBtn.destructive
            ? root.errorInk
            : root.accentInk

        implicitWidth: 34
        implicitHeight: 34
        buttonRadius: height / 2
        colBackground: "transparent"
        colBackgroundHover: dockBtn.destructive
            ? Qt.alpha(Appearance.colors.colError, 0.16)
            : root.surfaceControlHover
        colBackgroundToggled: dockBtn.activeBg
        colBackgroundToggledHover: dockBtn.activeBgHover
        colRipple: dockBtn.destructive
            ? Qt.alpha(Appearance.colors.colError, 0.28)
            : root.surfaceControlActive

        contentItem: Item {
            MaterialSymbol {
                anchors.centerIn: parent
                horizontalAlignment: Text.AlignHCenter
                verticalAlignment: Text.AlignVCenter
                text: dockBtn.iconName
                iconSize: 18
                color: dockBtn.toggled
                    ? dockBtn.activeInkColor
                    : (dockBtn.destructive && dockBtn.buttonHovered
                        ? Appearance.colors.colError
                        : root.surfaceText)
            }
        }

        StyledToolTip {
            position: "top"
            extraVisibleCondition: dockBtn.tooltip.length > 0
            text: dockBtn.tooltip
        }
    }
}
