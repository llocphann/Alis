import QtQuick
import QtQuick.Effects
import qs.services
import qs.modules.common
import qs.modules.common.widgets

// GPU liquid droplet emergence / re-absorption effect for Island (detached)
// module popups. Zero idle GPU burn: captureSource and effect stay disabled
// whenever progress is settled (0.0 or 1.0) or fallback mode is active.
Item {
    id: root
    objectName: "abyssFloatingLiquidPopup"

    property bool active: false
    property Item contentItem: null
    property string edge: "top"
    property rect cardRect: Qt.rect(0, 0, 0, 0)
    property rect contentRect: Qt.rect(0, 0, 0, 0)
    property rect sourceRect: Qt.rect(0, 0, 0, 0)
    property rect pillRect: Qt.rect(0, 0, 0, 0)
    readonly property rect effectivePillRect: (root.pillRect.width > 0.5 && root.pillRect.height > 0.5)
        ? root.pillRect
        : root.sourceRect
    property real hostWidth: 0
    property real hostHeight: 0
    property real backdropScreenX: 0
    property real backdropScreenY: 0
    property real backdropScreenWidth: 0
    property real backdropScreenHeight: 0
    readonly property real _effectiveScreenW: root.backdropScreenWidth > 0 ? root.backdropScreenWidth : root.hostWidth
    readonly property real _effectiveScreenH: root.backdropScreenHeight > 0 ? root.backdropScreenHeight : root.hostHeight
    property real progress: 0
    property bool closing: false
    property real cardRadius: 16
    property real pillRadiusOverride: 0
    property int morphMode: 0
    property string wallpaperPath: ""
    property string wallpaperUrl: ""
    readonly property string _logicalWallpaperPath: root.wallpaperPath.length > 0
        ? root.wallpaperPath
        : WallpaperOverrides.canonicalPath(root.wallpaperUrl)
    readonly property var _wallpaperOverrides: WallpaperOverrides.resolvedFor(root._logicalWallpaperPath)
    property bool preloadBackdrop: false
    property Item externalBackdropTex: null
    property bool externalBackdropReady: false
    property bool frostedAllowed: AbyssStyle.islandPopupBlurPolicyAllowed
    readonly property real effectiveOpacity: AbyssStyle.contentOpacity
    readonly property real effectiveBlurRadius: root.frostedAllowed ? AbyssStyle.contentBlurRadius : 0
    readonly property real backdropBlurAmount: Math.max(0.0, Math.min(1.0, root.effectiveBlurRadius / 24.0))
    readonly property bool pillFrosted: root.effectiveOpacity > 0.001
        && root.effectiveBlurRadius > 0
        && Appearance.effectsEnabled
        && AbyssStyle.quality !== "performance"
        && !Boolean(Appearance.gameModeMinimal)
    readonly property bool _useExternalBackdrop: root.pillFrosted
        && root.externalBackdropReady
        && root.externalBackdropTex !== null
    readonly property bool wantsBackdropTex: root.pillFrosted
        && !root._useExternalBackdrop
        && root.wallpaperUrl.length > 0
        && root._effectiveScreenW > 0 && root._effectiveScreenH > 0
        && (root.active || root.preloadBackdrop)
    readonly property bool _localBackdropReady: !root._useExternalBackdrop
        && root.pillFrosted
        && root._effectiveScreenW > 0 && root._effectiveScreenH > 0
        && backdropWallpaperImage.status === Image.Ready
    readonly property bool backdropTexReady: root.active
        && root.pillFrosted
        && (root._useExternalBackdrop || root._localBackdropReady)
    readonly property bool _localBackdropLayerEnabled: root.active
        && !root._useExternalBackdrop
        && root.pillFrosted
        && root.wallpaperUrl.length > 0
        && root._effectiveScreenW > 0 && root._effectiveScreenH > 0
    readonly property int _backdropTexW: Math.min(512, Math.max(64, Math.round(Math.max(1, root._effectiveScreenW) * 0.25)))
    readonly property int _backdropTexH: Math.min(320, Math.max(64, Math.round(Math.max(1, root._effectiveScreenH) * 0.25)))

    readonly property bool shaderReady: effect.status !== ShaderEffect.Error
    readonly property bool captureLive: captureSource.live
    readonly property bool effectVisible: effect.visible

    readonly property real edgeCode: root.edge === "top" ? 1.0
        : root.edge === "right" ? 2.0
        : root.edge === "left" ? 3.0
        : 0.0
    readonly property real phaseSeed: {
        const raw = root.cardRect.x * 0.013 + root.cardRect.y * 0.017
        return ((raw % 1.0) + 1.0) % 1.0
    }

    readonly property real linearProgress: {
        const c = Math.max(0, Math.min(1, root.progress))
        if (c <= 0)
            return 0
        if (c >= 1)
            return 1
        return c < 0.5
            ? Math.pow(c * 0.25, 1.0 / 3.0)
            : 1.0 - Math.pow((1.0 - c) * 0.25, 1.0 / 3.0)
    }

    property real closeMix: root.closing ? 1.0 : 0.0
    Behavior on closeMix {
        // Never cross-fade when close has already finished absorbing (pClose >= 0.88 -> linearProgress <= 0.12)
        // or when nearly settled open, preventing a 50% translucent ghost bump on fast re-hover.
        enabled: root.linearProgress > 0.12 && root.linearProgress < 0.95 && AbyssStyle.motionEnabled
        NumberAnimation {
            duration: 90
            easing.type: Easing.InOutQuad
        }
    }

    readonly property color resolvedSurfaceColor: Qt.color(AbyssStyle.surfaceDeep)
    readonly property color resolvedAccentColor: Qt.color(Appearance.colors?.colPrimary ?? AbyssStyle.accent)
    readonly property bool shadowAllowed: AbyssStyle.contentOpacity > 0.02
        && !Boolean(Appearance.gameModeMinimal)
        && Appearance.effectsEnabled
        && AbyssStyle.quality !== "performance"
        && (Config.options?.appearance?.screenEdge?.physicalShadow?.enabled ?? true)
    readonly property real resolvedShadowStrength: root.shadowAllowed
        ? Math.max(0.16, Math.min(0.36, Number(Config.options?.appearance?.screenEdge?.physicalShadow?.opacity ?? 0.70) * 0.40))
        : 0.0

    // Expanded render quad covering card bloom (+20px) plus the real Island pill's
    // rounded cap curvature and meniscus spread (+/-72px around anchor), clamped to host bounds.
    readonly property rect effectRect: {
        const c = root.cardRect
        const maxW = Math.max(0, root.hostWidth)
        const maxH = Math.max(0, root.hostHeight)
        if (c.width <= 0 || c.height <= 0 || maxW <= 0 || maxH <= 0)
            return Qt.rect(0, 0, 0, 0)
        const pad = root.morphMode > 0 ? 16 : 20
        let x0 = c.x - pad
        let y0 = c.y - pad
        let x1 = c.x + c.width + pad
        let y1 = c.y + c.height + pad
        const s = root.sourceRect
        const pill = root.effectivePillRect
        if (root.morphMode === 0 && pill.width > 0.5 && pill.height > 0.5) {
            const hasS = s.width > 0.5 && s.height > 0.5
            if (root.edge === "top" || root.edge === "bottom") {
                const rawCx = hasS ? (s.x + s.width * 0.5) : (pill.x + pill.width * 0.5)
                const scx = Math.max(pill.x, Math.min(pill.x + pill.width, rawCx))
                x0 = Math.min(x0, scx - 72)
                x1 = Math.max(x1, scx + 72)
                if (root.edge === "top") {
                    y0 = Math.min(y0, pill.y)
                } else {
                    y1 = Math.max(y1, pill.y + pill.height)
                }
            } else {
                const rawCy = hasS ? (s.y + s.height * 0.5) : (pill.y + pill.height * 0.5)
                const scy = Math.max(pill.y, Math.min(pill.y + pill.height, rawCy))
                y0 = Math.min(y0, scy - 72)
                y1 = Math.max(y1, scy + 72)
                if (root.edge === "left") {
                    x0 = Math.min(x0, pill.x)
                } else {
                    x1 = Math.max(x1, pill.x + pill.width)
                }
            }
        }
        x0 = Math.max(0, Math.min(maxW, Math.floor(x0)))
        y0 = Math.max(0, Math.min(maxH, Math.floor(y0)))
        x1 = Math.max(x0, Math.min(maxW, Math.ceil(x1)))
        y1 = Math.max(y0, Math.min(maxH, Math.ceil(y1)))
        return Qt.rect(x0, y0, x1 - x0, y1 - y0)
    }

    // Qt 6.12 0x0 visible:true offscreen host so SyncedWallpaperView WallpaperGrade
    // + MultiEffect update reliably even when externalBackdropTex is unavailable.
    Item {
        id: localBackdropOffscreenHost
        width: 0
        height: 0
        clip: true
        enabled: false
        visible: root.wantsBackdropTex

        SyncedWallpaperView {
            id: backdropWallpaperImage
            objectName: "abyssFloatingLiquidBackdropImage"
            visible: true
            width: Math.max(1, root._effectiveScreenW)
            height: Math.max(1, root._effectiveScreenH)
            wallpaperPath: root._logicalWallpaperPath
            source: root.wantsBackdropTex ? root.wallpaperUrl : ""
            cache: true
            asynchronous: true
            smooth: true
            sourceSize: Qt.size(root._backdropTexW, root._backdropTexH)
            layer.enabled: root._localBackdropLayerEnabled
            layer.smooth: true
            layer.textureSize: Qt.size(root._backdropTexW, root._backdropTexH)
        }

        MultiEffect {
            id: backdropBlurredEffect
            objectName: "abyssFloatingLiquidBackdropEffect"
            visible: true
            width: backdropWallpaperImage.width
            height: backdropWallpaperImage.height
            source: backdropWallpaperImage
            autoPaddingEnabled: false
            saturation: 0.14
            blurEnabled: true
            blurMax: 64
            blur: root.backdropBlurAmount
            layer.enabled: root._localBackdropLayerEnabled
            layer.smooth: true
            layer.textureSize: Qt.size(root._backdropTexW, root._backdropTexH)
        }
    }

    ShaderEffectSource {
        id: captureSource
        objectName: "abyssFloatingLiquidCapture"
        visible: false
        sourceItem: root.active ? root.contentItem : null
        hideSource: root.active
        live: root.active
        smooth: true
    }

    ShaderEffect {
        id: effect
        objectName: "abyssFloatingLiquidEffect"
        x: root.effectRect.x
        y: root.effectRect.y
        width: root.effectRect.width
        height: root.effectRect.height
        visible: root.active && width > 0 && height > 0 && root.shaderReady

        property var contentTex: captureSource
        property var backdropTex: root._useExternalBackdrop
            ? root.externalBackdropTex
            : (root._localBackdropLayerEnabled && root._localBackdropReady ? backdropBlurredEffect : null)
        property vector4d quadRect: Qt.vector4d(
            x, y,
            Math.max(1, width), Math.max(1, height))
        property vector4d cardRect: Qt.vector4d(
            root.cardRect.x, root.cardRect.y,
            Math.max(1, root.cardRect.width), Math.max(1, root.cardRect.height))
        property vector4d contentRect: Qt.vector4d(
            root.contentRect.x, root.contentRect.y,
            Math.max(1, root.contentRect.width), Math.max(1, root.contentRect.height))
        property vector4d sourceRect: Qt.vector4d(
            root.sourceRect.x, root.sourceRect.y,
            Math.max(0, root.sourceRect.width), Math.max(0, root.sourceRect.height))
        property vector4d pillRect: Qt.vector4d(
            root.effectivePillRect.x, root.effectivePillRect.y,
            Math.max(0, root.effectivePillRect.width), Math.max(0, root.effectivePillRect.height))
        property vector4d animState: Qt.vector4d(
            Math.max(0, Math.min(1, root.progress)),
            Math.max(0, Math.min(1, root.closeMix)),
            root.edgeCode,
            root.phaseSeed)
        property vector4d styleParams: Qt.vector4d(
            Math.max(0, root.cardRadius),
            root.effectiveOpacity,
            root.resolvedShadowStrength,
            root.morphMode)
        property vector4d materialParams: Qt.vector4d(
            AbyssStyle.highlightStrength,
            root.pillFrosted ? 1.0 : 0.0,
            Math.max(0, root.pillRadiusOverride),
            root.backdropTexReady ? -1.0 : 0.0)
        property vector4d backdropParams: Qt.vector4d(
            Math.max(1, root._effectiveScreenW),
            Math.max(1, root._effectiveScreenH),
            root.backdropTexReady ? 1.0 : 0.0,
            root._backdropTexW)
        property vector4d wallpaperCrop: {
            const iw = backdropWallpaperImage.imageImplicitWidth
            const ih = backdropWallpaperImage.imageImplicitHeight
            if (iw <= 0 || ih <= 0 || root._effectiveScreenW <= 0 || root._effectiveScreenH <= 0)
                return Qt.vector4d(0, 0, 1, 1)
            return WallpaperOverrides.cropRectFor(
                iw, ih, root._effectiveScreenW, root._effectiveScreenH,
                root._wallpaperOverrides, false)
        }
        property vector4d themeSurface: Qt.vector4d(
            root.resolvedSurfaceColor.r,
            root.resolvedSurfaceColor.g,
            root.resolvedSurfaceColor.b,
            1.0)
        property vector4d themeAccent: Qt.vector4d(
            root.resolvedAccentColor.r,
            root.resolvedAccentColor.g,
            root.resolvedAccentColor.b,
            1.0)
        property vector4d screenOffset: Qt.vector4d(
            root.backdropScreenX,
            root.backdropScreenY,
            0.0,
            0.0)

        fragmentShader: Qt.resolvedUrl("AbyssFloatingLiquid.frag.qsb")
    }
}
