import QtQuick
import QtQuick.Effects
import Qt5Compat.GraphicalEffects as GE
import Quickshell
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.services

// Style-aware widget background surface.
// Adapts to the active ii style: blur for aurora/angel, border-only for alis, solid for material.
// Parent widget must set screenX/screenY for correct blur alignment.
Rectangle {
    id: root

    property real screenX: 0
    property real screenY: 0
    property real screenWidth: 1920
    property real screenHeight: 1080

    // Widget customization passthrough
    property real surfaceOpacity: 0.76
    property real surfaceBorderWidth: 1
    property real surfaceBorderOpacity: 0.18
    property color surfaceColor: Appearance.colors.colOnLayer0
    property color surfaceFill: Appearance.colors.colLayer1
    // Auto preserves each global style's native plate. Explicit ink modes
    // force the opposite plate polarity so the selected ink remains visible.
    property string colorMode: "auto"
    // The widget's accent identity (usually root.widgetAccent) — gives the plate
    // an actual color seat instead of a neutral wallpaper-luminance scrim.
    property color surfaceAccent: Appearance.colors.colPrimary
    property real surfaceRadius: Appearance.zzzEverywhere ? Appearance.zzz.controlRadius : Appearance.rounding.normal
    // Allows per-widget blur override across Panel and Island surfaces.
    property bool surfaceUseBlur: true

    // Follow the owning widget's per-output power state and shared wallpaper source.
    // Works both when parented directly to AbstractBackgroundWidget or via its contentLayer.
    property bool powerActive: parent?.powerActive ?? parent?.parent?.powerActive ?? WidgetPowerManager.widgetsActive
    property Item wallpaperSourceItem: parent?.wallpaperSourceItem ?? parent?.parent?.wallpaperSourceItem ?? null
    property bool wallpaperSourceReady: parent?.wallpaperSourceReady ?? parent?.parent?.wallpaperSourceReady ?? false

    readonly property real _liveBlurScale: 0.5
    readonly property real _fallbackBlurScale: 0.25
    readonly property int _blurMargin: 40

    readonly property string _surfaceDialect: (Config.options?.background?.widgets?.style ?? "panel") === "island"
        ? "island" : Appearance.globalStyle
    readonly property bool _angel: root._surfaceDialect === "angel"
    readonly property bool _aurora: root._surfaceDialect === "aurora" || root._angel
    readonly property bool _alis: root._surfaceDialect === "alis"
    readonly property bool _zzz: root._surfaceDialect === "zzz"
    readonly property bool _cookie: root._surfaceDialect === "cookie"
    readonly property bool _regalia: root._surfaceDialect === "regalia"
    readonly property bool _island: root._surfaceDialect === "island"
    readonly property real _surfaceStrength: Math.max(0, Math.min(1, Number(root.surfaceOpacity) || 0))
    readonly property bool _blurBackendReady: Appearance.effectsEnabled
        && Appearance.blurBackendFor("widgets", Appearance.blurTopology.unsupported) === "wallpaper"
    readonly property bool _glass: root.surfaceUseBlur && root._blurBackendReady
        && !root._zzz && !root._cookie && !root._regalia
    readonly property bool _backgroundVisible: root._surfaceStrength > 0.001
    // True linear plate opacity (0.0..1.0) in both Panel and Island modes.
    // Legacy v1 configs (<= 0.30) are migrated once by Config/PanelFamilyPolicy.
    readonly property real _plateAlpha: root._backgroundVisible ? root._surfaceStrength : 0
    readonly property bool _useLiveWallpaperCapture: root._glass
        && root.wallpaperSourceItem !== null && root.wallpaperSourceReady
        && root.width > 0 && root.height > 0
    readonly property string _wallpaperPath: WallpaperListener.wallpaperPathForScreen(root.QsWindow?.window?.screen ?? null)
    readonly property string _wallpaperUrl: WallpaperListener.wallpaperUrlForScreen(root.QsWindow?.window?.screen ?? null)

    // Wallpaper region brightness behind the widget (0-1; -1 = unknown).
    property real regionBrightness: -1
    readonly property bool _regionBright: regionBrightness >= 0
        ? regionBrightness > 0.55
        : !Appearance.m3colors.darkmode

    readonly property color _plateDark: {
        const p = Qt.color(root.surfaceAccent);
        return Qt.hsla(p.hslHue, Math.min(0.22, p.hslSaturation), 0.11, 1.0);
    }
    readonly property color _plateLight: {
        const p = Qt.color(root.surfaceAccent);
        return Qt.hsla(p.hslHue, Math.min(0.20, p.hslSaturation), 0.93, 1.0);
    }
    readonly property bool _plateIsDark: root.colorMode === "light" ? true
        : root.colorMode === "dark" ? false
        : ColorUtils.relativeLuminance(root.surfaceFill) < 0.38
    readonly property color _plate: root._plateIsDark ? root._plateDark : root._plateLight
    readonly property color _resolvedFillBase: root.colorMode === "auto" ? root.surfaceFill : root._plate
    readonly property color _islandTonalBase: root.colorMode === "auto"
        ? ColorUtils.tonalStep(Appearance.colors.colLayer1Base,
            Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -0.022 : 0.022, 1.04)
        : root._plate
    readonly property color _flatFill: ColorUtils.applyAlpha(root._resolvedFillBase, root._plateAlpha)
    readonly property color _cookieFillBase: root._resolvedFillBase
    readonly property color _cookieFill: root._backgroundVisible
        ? ColorUtils.applyAlpha(root._cookieFillBase, root._plateAlpha)
        : "transparent"
    readonly property color _cookieStrokeBase: root.colorMode === "auto"
        ? Appearance.cookie.onColor : ColorUtils.contrastColor(root._plate)
    readonly property string surfaceReport: JSON.stringify({
        style: root._cookie ? "cookie"
            : root._zzz ? "zzz"
            : root._regalia ? "regalia"
            : root._island ? "island"
            : root._angel ? "angel"
            : root._aurora ? "aurora"
            : root._alis ? "alis" : "material",
        cookie: root._cookie,
        island: root._island,
        glass: root._glass,
        liveBlur: root._useLiveWallpaperCapture,
        visible: root.visible,
        backgroundOpacity: root.surfaceOpacity,
        plateAlpha: root._plateAlpha,
        backgroundVisible: root._backgroundVisible,
        borderWidth: root.surfaceBorderWidth,
        borderOpacity: root.surfaceBorderOpacity,
        radius: root.radius,
        fill: String(root._cookie ? root._cookieFill : root._flatFill)
    })

    radius: surfaceRadius
    color: _island ? "transparent"
        : _glass ? "transparent"
        : _zzz ? "transparent"
        : _cookie ? "transparent"
        : _regalia ? "transparent"
        : _alis ? "transparent"
        : root._backgroundVisible ? _flatFill : "transparent"
    border.width: 0
    border.color: "transparent"
    clip: true

    ZzzPlate {
        anchors.fill: parent
        visible: root._zzz
        fillColor: root._backgroundVisible
            ? ColorUtils.applyAlpha(root.colorMode === "auto" ? Appearance.zzz.paper : root._plate,
                root._plateAlpha)
            : "transparent"
        strokeColor: ColorUtils.applyAlpha(Appearance.zzz.onColor,
            Math.min(0.5, root.surfaceBorderOpacity))
        strokeWidth: root.surfaceBorderWidth > 0 ? Appearance.zzz.hairlineThick : 0
        chamfer: Appearance.zzz.cutCorner
        radius: Appearance.zzz.round ? root.radius : 0
    }

    Loader {
        anchors.fill: parent
        active: root._cookie && root.visible
            && (root.surfaceOpacity > 0
                || (root.surfaceBorderWidth > 0 && root.surfaceBorderOpacity > 0))
        sourceComponent: CookieFace {
            role: "card"
            radius: root.radius
            color: root._cookieFill
            strokeWidth: root.surfaceBorderWidth
            strokeColor: ColorUtils.applyAlpha(root._cookieStrokeBase, root.surfaceBorderOpacity)
        }
    }

    Behavior on radius {
        enabled: Appearance.animationsEnabled
        NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
    }
    Behavior on color {
        enabled: Appearance.animationsEnabled
        ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
    }

    // Isolated glass backdrop layer (masked cleanly so z: 5 border overlay never bleeds through FBO)
    Item {
        id: glassBackdropLayer
        anchors.fill: parent
        z: 0
        visible: root._glass && root.visible && root.powerActive
        layer.enabled: visible
        layer.effect: GE.OpacityMask {
            maskSource: Rectangle {
                width: glassBackdropLayer.width
                height: glassBackdropLayer.height
                radius: root.radius
            }
        }

        // Primary blur path: live 40px-margin ShaderEffectSource crop from wallpaperContainer at 0.5x
        // Clamped strictly inside wallpaperSourceItem bounds so widgets near screen edges never sample
        // transparent black out-of-bounds pixels into the blur kernel (zero edge vignette).
        Item {
            id: liveBlurHost
            readonly property real _wpX: root.wallpaperSourceItem?.x ?? 0
            readonly property real _wpY: root.wallpaperSourceItem?.y ?? 0
            readonly property real _wpW: Math.max(1, root.wallpaperSourceItem?.width ?? root.screenWidth)
            readonly property real _wpH: Math.max(1, root.wallpaperSourceItem?.height ?? root.screenHeight)
            readonly property real _relX: root.screenX - _wpX
            readonly property real _relY: root.screenY - _wpY
            readonly property real _cropX: Math.max(0, Math.min(_wpW - 1, _relX - root._blurMargin))
            readonly property real _cropY: Math.max(0, Math.min(_wpH - 1, _relY - root._blurMargin))
            readonly property real _cropRight: Math.max(_cropX + 1, Math.min(_wpW, _relX + root.width + root._blurMargin))
            readonly property real _cropBottom: Math.max(_cropY + 1, Math.min(_wpH, _relY + root.height + root._blurMargin))
            readonly property real _cropW: Math.max(1, _cropRight - _cropX)
            readonly property real _cropH: Math.max(1, _cropBottom - _cropY)

            x: _cropX - _relX
            y: _cropY - _relY
            width: _cropW
            height: _cropH
            visible: root._useLiveWallpaperCapture

            ShaderEffectSource {
                id: liveWallpaperCrop
                anchors.fill: parent
                visible: false
                live: glassBackdropLayer.visible && root._useLiveWallpaperCapture
                smooth: true
                sourceItem: live ? root.wallpaperSourceItem : null
                sourceRect: Qt.rect(
                    liveBlurHost._cropX,
                    liveBlurHost._cropY,
                    liveBlurHost._cropW,
                    liveBlurHost._cropH
                )
                textureSize: Qt.size(
                    Math.max(2, Math.round(liveBlurHost._cropW * root._liveBlurScale)),
                    Math.max(2, Math.round(liveBlurHost._cropH * root._liveBlurScale))
                )
            }

            MultiEffect {
                anchors.fill: parent
                source: liveWallpaperCrop
                visible: liveWallpaperCrop.live
                autoPaddingEnabled: false
                saturation: root._angel
                    ? (Appearance.angel.blurSaturation * Appearance.angel.colorStrength)
                    : 0.14
                blurEnabled: true
                blurMax: Math.max(1, Math.round(64 * root._liveBlurScale))
                blur: root._angel ? Appearance.angel.blurIntensity : 0.85
            }
        }

        // Fallback blur path (awww external wallpaper or standalone previews): shared 0.25x cached image
        SyncedWallpaperView {
            id: blurredWallpaper
            x: -root.screenX
            y: -root.screenY
            width: root.screenWidth
            height: root.screenHeight
            visible: glassBackdropLayer.visible && !root._useLiveWallpaperCapture && status === Image.Ready
            wallpaperPath: root._wallpaperPath
            source: (glassBackdropLayer.visible && !root._useLiveWallpaperCapture) ? root._wallpaperUrl : ""
            cache: true
            asynchronous: true
            sourceSize: Qt.size(
                Math.max(1, Math.round(root.screenWidth * root._fallbackBlurScale)),
                Math.max(1, Math.round(root.screenHeight * root._fallbackBlurScale))
            )

            layer.enabled: visible
            layer.smooth: true
            layer.textureSize: Qt.size(
                Math.max(1, Math.round(width * root._fallbackBlurScale)),
                Math.max(1, Math.round(height * root._fallbackBlurScale))
            )
            layer.effect: MultiEffect {
                autoPaddingEnabled: false
                saturation: root._angel
                    ? (Appearance.angel.blurSaturation * Appearance.angel.colorStrength)
                    : 0.14
                blurEnabled: true
                blurMax: Math.max(1, Math.round(64 * root._fallbackBlurScale))
                blur: root._angel ? Appearance.angel.blurIntensity : 0.85
            }
        }
    }

    // Glass tint overlay — honors surfaceOpacity (linear), surfaceFill, and colorMode
    Rectangle {
        id: glassTintOverlay
        anchors.fill: parent
        z: 1
        radius: root.radius
        visible: root._glass && !root._island && root._backgroundVisible
        color: ColorUtils.applyAlpha(root._resolvedFillBase, root._plateAlpha)
    }

    // Island tonal solid surface (linear opacity, zero per-box Gradient; blur handled by glassBackdropLayer)
    RicelinSurface {
        anchors.fill: parent
        z: 1
        visible: root._island && root._backgroundVisible
        radius: root.radius
        glassEnabled: false
        solidTonalMode: true
        fillOpacityOverride: root._plateAlpha
        surfaceFillOverride: root._islandTonalBase
        screen: root.QsWindow?.window?.screen ?? null
        glassScreenX: root.screenX
        glassScreenY: root.screenY
        glassScreenWidth: root.screenWidth
        glassScreenHeight: root.screenHeight
        shadow: false
    }

    // Alis subtle fill (true linear opacity)
    Rectangle {
        anchors.fill: parent
        z: 1
        visible: root._alis && !root._glass && root._backgroundVisible
        radius: root.radius
        color: ColorUtils.applyAlpha(root._resolvedFillBase, root._plateAlpha)
    }

    // Regalia desktop widgets use the same fitted chassis/content construction as shell panels.
    RegaliaPlate {
        id: regaliaCard
        anchors.fill: parent
        z: 1
        visible: root._regalia && root._backgroundVisible
        radius: root.radius
        fillColor: ColorUtils.applyAlpha(root._resolvedFillBase, root._plateAlpha)
        inset: Appearance.regalia.surfaceInset
        elevated: true
    }

    // Subtle specular top hairline on frosted glass cards and solid Abyss plates
    Rectangle {
        z: 4
        anchors {
            top: parent.top
            left: parent.left
            right: parent.right
            topMargin: 1
            leftMargin: Math.min(root.width * 0.25, Math.max(8, root.radius * 0.65))
            rightMargin: Math.min(root.width * 0.25, Math.max(8, root.radius * 0.65))
        }
        height: 1
        readonly property bool _isAbyssPlate: root._backgroundVisible
            && ((Config.options?.panelFamily ?? "ii") === "abyss")
        visible: !root._angel && (
            (root._glass && !root._island && (root._backgroundVisible || root.surfaceBorderOpacity > 0.02))
            || _isAbyssPlate)
        color: ColorUtils.applyAlpha(
            root._plateIsDark ? Qt.rgba(1, 1, 1, 1) : Qt.rgba(0, 0, 0, 1),
            (root._glass && !root._island) ? 0.14 : (root._plateIsDark ? 0.065 : 0.045))
    }

    // Inset glow — angel only
    Rectangle {
        z: 4
        anchors { top: parent.top; left: parent.left; right: parent.right }
        height: Appearance.angel.insetGlowHeight
        visible: root._angel && root._backgroundVisible
        color: Appearance.angel.colInsetGlow
    }

    // Unified border overlay at z: 5 — sits crisply above Panel, Island, and Glass surfaces
    // Uses linear surfaceBorderOpacity (no harsh x2 multiplier) and never bleeds into FBO.
    Rectangle {
        id: borderOverlay
        anchors.fill: parent
        z: 5
        radius: root.radius
        color: "transparent"
        visible: !root._zzz && !root._cookie && !root._regalia && !root._angel
            && root.surfaceBorderWidth > 0 && root.surfaceBorderOpacity > 0
        border.width: root.surfaceBorderWidth
        border.color: root._alis
            ? ColorUtils.applyAlpha(Appearance.alis.colBorder, Math.min(1, root.surfaceBorderOpacity))
            : root._aurora
                ? ColorUtils.applyAlpha(Appearance.aurora.colTooltipBorder, root.surfaceBorderOpacity)
                : ColorUtils.applyAlpha(
                    ColorUtils.mix(root.surfaceColor, root.surfaceAccent, 0.28),
                    root.surfaceBorderOpacity)
    }

    Rectangle {
        anchors.fill: parent
        z: 5
        visible: root._regalia && root.surfaceBorderWidth > 0
            && root.surfaceBorderOpacity > 0
        radius: root.radius
        color: "transparent"
        border.width: root.surfaceBorderWidth
        border.color: ColorUtils.applyAlpha(root.surfaceColor,
            Math.min(0.65, root.surfaceBorderOpacity))
    }

    // Partial border — angel only
    AngelPartialBorder {
        z: 5
        visible: root._angel && root.surfaceBorderWidth > 0 && root.surfaceBorderOpacity > 0
        targetRadius: root.radius
        borderWidth: Math.max(1, root.surfaceBorderWidth)
        borderColor: ColorUtils.applyAlpha(Appearance.angel.colBorder,
            root.surfaceBorderOpacity)
    }
}
