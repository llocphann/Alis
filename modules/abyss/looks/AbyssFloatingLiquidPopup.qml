import QtQuick
import qs.modules.common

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
    property real hostWidth: 0
    property real hostHeight: 0
    property real progress: 0
    property bool closing: false
    property real cardRadius: 16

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
        enabled: root.linearProgress > 0.02 && root.linearProgress < 0.98 && AbyssStyle.motionEnabled
        NumberAnimation {
            duration: 90
            easing.type: Easing.InOutQuad
        }
    }

    readonly property color resolvedSurfaceColor: Qt.color(AbyssStyle.surfaceDeep)
    readonly property color resolvedAccentColor: Qt.color(Appearance.colors?.colPrimary ?? AbyssStyle.accent)
    readonly property bool shadowAllowed: AbyssStyle.surfaceOpacity > 0.02
        && !Boolean(Appearance.gameModeMinimal)
        && Appearance.effectsEnabled
        && AbyssStyle.quality !== "performance"
        && (Config.options?.appearance?.screenEdge?.physicalShadow?.enabled ?? true)
    readonly property real resolvedShadowStrength: root.shadowAllowed
        ? Math.max(0.16, Math.min(0.36, Number(Config.options?.appearance?.screenEdge?.physicalShadow?.opacity ?? 0.70) * 0.40))
        : 0.0

    // Expanded render quad covering card bloom (+20px) plus Island inward face (+4px)
    // and meniscus spread (+/-64px around clamped Island tangent anchor), clamped to host bounds.
    readonly property rect effectRect: {
        const c = root.cardRect
        const maxW = Math.max(0, root.hostWidth)
        const maxH = Math.max(0, root.hostHeight)
        if (c.width <= 0 || c.height <= 0 || maxW <= 0 || maxH <= 0)
            return Qt.rect(0, 0, 0, 0)
        const pad = 20
        let x0 = c.x - pad
        let y0 = c.y - pad
        let x1 = c.x + c.width + pad
        let y1 = c.y + c.height + pad
        const s = root.sourceRect
        if (s.width > 0.5 && s.height > 0.5) {
            if (root.edge === "top" || root.edge === "bottom") {
                const scx = Math.max(c.x - 48, Math.min(c.x + c.width + 48, s.x + s.width * 0.5))
                x0 = Math.min(x0, scx - 64)
                x1 = Math.max(x1, scx + 64)
                if (root.edge === "top") {
                    const faceY = s.y + s.height
                    y0 = Math.min(y0, faceY - 4)
                } else {
                    const faceY = s.y
                    y1 = Math.max(y1, faceY + 4)
                }
            } else {
                const scy = Math.max(c.y - 48, Math.min(c.y + c.height + 48, s.y + s.height * 0.5))
                y0 = Math.min(y0, scy - 64)
                y1 = Math.max(y1, scy + 64)
                if (root.edge === "left") {
                    const faceX = s.x + s.width
                    x0 = Math.min(x0, faceX - 4)
                } else {
                    const faceX = s.x
                    x1 = Math.max(x1, faceX + 4)
                }
            }
        }
        x0 = Math.max(0, Math.min(maxW, Math.floor(x0)))
        y0 = Math.max(0, Math.min(maxH, Math.floor(y0)))
        x1 = Math.max(x0, Math.min(maxW, Math.ceil(x1)))
        y1 = Math.max(y0, Math.min(maxH, Math.ceil(y1)))
        return Qt.rect(x0, y0, x1 - x0, y1 - y0)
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
        property vector4d animState: Qt.vector4d(
            Math.max(0, Math.min(1, root.progress)),
            Math.max(0, Math.min(1, root.closeMix)),
            root.edgeCode,
            root.phaseSeed)
        property vector4d styleParams: Qt.vector4d(
            Math.max(0, root.cardRadius),
            AbyssStyle.surfaceOpacity,
            root.resolvedShadowStrength,
            0.0)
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

        fragmentShader: Qt.resolvedUrl("AbyssFloatingLiquid.frag.qsb")
    }
}
