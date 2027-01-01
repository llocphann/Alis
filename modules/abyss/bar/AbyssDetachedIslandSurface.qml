pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import QtQuick.Window
import Qt5Compat.GraphicalEffects as GE
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks

// Floating detached island surface (adapted from iNiR iRiS floating islands).
// Supports borderless circle icons, linear pills, and detached curved L-bend corner
// islands with stepped tonal fill, optional frosted 0.25x wallpaper backdrop, and
// contour-hugging shadow.
Item {
    id: root
    objectName: "abyssDetachedPillSurface"

    property bool active: true
    property string shape: "pill"
    property string wrapCorner: "topLeft"
    property real wrapThickness: 32 * Appearance.fontSizeScale
    property real wrapThicknessH: -1
    property real wrapThicknessV: -1
    property real wrapArcRadius: 22
    property real cornerRadiusOverride: -1
    property bool popupBlurPolicy: false
    property bool hovered: false
    property real revealProgress: 1
    property real morphProgress: 1
    property real screenX: 0
    property real screenY: 0
    property real screenWidth: 1920
    property real screenHeight: 1080
    property string wallpaperUrlOverride: ""
    property Item externalBackdropTex: null
    property bool externalBackdropReady: false
    property var liquidBridge: null
    property var liquidBridges: []

    readonly property bool isCornerWrap: root.shape === "cornerWrap"
    readonly property real _basePillRadius: root.cornerRadiusOverride >= 0
        ? Math.min(Math.min(width, height) * 0.5, root.cornerRadiusOverride)
        : (root.shape === "circle"
            ? Math.min(width, height) * 0.5
            : Math.min(Math.min(width, height) * 0.5, Math.round(28 * Appearance.fontSizeScale)))
    readonly property real pillRadius: root.morphProgress >= 0.999
        ? root._basePillRadius
        : (Math.min(root._basePillRadius, Math.round(10 * Appearance.fontSizeScale)) * (1 - root.morphProgress)
            + root._basePillRadius * root.morphProgress)
    readonly property real radius: root.pillRadius
    readonly property bool hardwareEffectsReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Null

    // Match Screen Edge surface/panel material tokens and stay fixed on hover
    // (zero automatic hover background tint shifts).
    readonly property bool _blurPolicyAllowed: root.popupBlurPolicy
        ? AbyssStyle.islandPopupBlurPolicyAllowed
        : AbyssStyle.islandBlurPolicyAllowed
    readonly property real effectiveOpacity: AbyssStyle.contentOpacity
    readonly property real effectiveBlurRadius: root._blurPolicyAllowed ? AbyssStyle.contentBlurRadius : 0
    readonly property color baseSurfaceColor: (Config.options?.abyss?.content?.opacity ?? -1) < 0
        ? AbyssStyle.surface
        : (root.effectiveOpacity >= 0.999
            ? AbyssStyle.surfaceDeep
            : Qt.alpha(AbyssStyle.surfaceDeep, root.effectiveOpacity))
    readonly property color resolvedFillColor: root.baseSurfaceColor

    readonly property string wallpaperPath: root.wallpaperUrlOverride.length > 0
        ? ""
        : WallpaperListener.wallpaperPathForScreen(root.Window.window?.screen ?? root.QsWindow?.window?.screen ?? null)
    readonly property string wallpaperUrl: root.wallpaperUrlOverride.length > 0
        ? root.wallpaperUrlOverride
        : WallpaperListener.wallpaperUrlForScreen(root.Window.window?.screen ?? root.QsWindow?.window?.screen ?? null)
    readonly property bool wantsFrostedBackdrop: root.active
        && root.visible
        && root.width > 0 && root.height > 0
        && Appearance.effectsEnabled
        && root.effectiveBlurRadius > 0
        && root.effectiveOpacity > 0.001
        && AbyssStyle.quality !== "performance"
        && !Appearance.gameModeMinimal
        && root.hardwareEffectsReady
        && root.wallpaperUrl.length > 0
    readonly property real backdropBlurAmount: Math.max(0.0, Math.min(1.0, root.effectiveBlurRadius / 24.0))
    readonly property real backdropPresenceOpacity: Math.max(0.0, Math.min(1.0, root.effectiveOpacity / 0.12))
    readonly property bool _useExternalBackdrop: root.wallpaperUrlOverride.length === 0
        && root.wantsFrostedBackdrop
        && root.externalBackdropReady
        && root.externalBackdropTex !== null
    readonly property bool _linearFrostedReady: !root.isCornerWrap
        && root.wantsFrostedBackdrop
        && (root._useExternalBackdrop || linearBlurredWallpaper.status === Image.Ready)
    readonly property bool _frostedBackdropReady: root.isCornerWrap
        ? root._cornerWrapFrostedReady
        : root._linearFrostedReady
    // Match AbyssField.frag (~14.5% blurred wallpaper glass wash even at 100% opacity when blur > 0)
    readonly property color _renderedFillColor: (root._frostedBackdropReady && root.effectiveOpacity > 0.855)
        ? Qt.alpha(AbyssStyle.surfaceDeep, 0.855)
        : root.resolvedFillColor

    readonly property real _surfacePresence: root.wantsFrostedBackdrop
        ? root.backdropPresenceOpacity
        : Math.max(0, Math.min(1, root.effectiveOpacity))
    readonly property bool shadowVisible: root.active
        && root.visible
        && root.width > 0 && root.height > 0
        && root.revealProgress > 0.01
        && root._surfacePresence > 0.02
        && !Appearance.gameModeMinimal
        && AbyssStyle.quality !== "performance"
        && (Config.options?.appearance?.screenEdge?.physicalShadow?.enabled ?? true)
    readonly property int shadowBlurPx: Math.max(
        4,
        Math.min(20, Math.round((Config.options?.appearance?.screenEdge?.physicalShadow?.size ?? 15) * 0.75))
    )
    readonly property color shadowColor: Qt.alpha(
        Appearance.m3colors.m3shadow,
        Math.max(0.18, Math.min(0.65, Number(Config.options?.appearance?.screenEdge?.physicalShadow?.opacity ?? 0.70) * 0.65))
            * Math.max(0, Math.min(1, root.revealProgress))
            * Math.max(0, Math.min(1, root.morphProgress))
            * root._surfacePresence
    )

    readonly property real _safeW: Math.max(8, root.width)
    readonly property real _safeH: Math.max(8, root.height)
    readonly property real _rawArmTH: root.wrapThicknessH > 0 ? root.wrapThicknessH : root.wrapThickness
    readonly property real _rawArmTV: root.wrapThicknessV > 0 ? root.wrapThicknessV : root.wrapThickness
    readonly property real _armTH: Math.max(8, Math.min(root._safeH, root._rawArmTH))
    readonly property real _armTV: Math.max(8, Math.min(root._safeW, root._rawArmTV))
    readonly property real _armT: Math.min(root._armTH, root._armTV)
    readonly property bool _collapsedLToPill: (root._safeH - root._armTH) <= 4 || (root._safeW - root._armTV) <= 4
    readonly property real _outerR: Math.max(6, Math.min(root._armT * 0.49, Math.max(14, AbyssStyle.perimeterRadius * 0.65)))
    readonly property real _tipRH: Math.max(
        4,
        Math.min(
            root._armTH * 0.49,
            Math.max(0, root._safeW - root._armTV) * 0.48
        )
    )
    readonly property real _tipRV: Math.max(
        4,
        Math.min(
            root._armTV * 0.49,
            Math.max(0, root._safeH - root._armTH) * 0.48
        )
    )
    readonly property real _innerR: Math.max(
        0,
        Math.min(
            root.wrapArcRadius,
            Math.max(0, root._safeW - root._armTV - root._tipRH),
            Math.max(0, root._safeH - root._armTH - root._tipRV)
        )
    )
    readonly property bool _mirrorX: root.wrapCorner === "topRight" || root.wrapCorner === "bottomRight"
    readonly property bool _mirrorY: root.wrapCorner === "bottomLeft" || root.wrapCorner === "bottomRight"

    visible: root.active && root.width > 0 && root.height > 0

    // Reusable L-shape curved path for mask & filled surface.
    // Keep the mirror Scale transform on an inner Shape child so layer.enabled
    // FBO captures (MultiEffect shadow & OpacityMask) always bake the mirrored corner!
    component CornerWrapLShape: Item {
        id: lShape
        property color fillColor: "transparent"
        property color strokeColor: "transparent"
        property real strokeWidth: 0
        readonly property real pad: strokeWidth > 0 ? strokeWidth * 0.5 : 0
        readonly property real w: Math.max(8, width)
        readonly property real h: Math.max(8, height)
        readonly property real armTH: Math.max(6, Math.min(h - pad * 2, root._armTH))
        readonly property real armTV: Math.max(6, Math.min(w - pad * 2, root._armTV))
        readonly property real outerR: Math.max(4, Math.min(root._outerR, (Math.min(armTH, armTV) - pad * 2) * 0.49))
        readonly property real tipRH: Math.max(3, Math.min(root._tipRH, (armTH - pad * 2) * 0.49, Math.max(0, w - armTV) * 0.48))
        readonly property real tipRV: Math.max(3, Math.min(root._tipRV, (armTV - pad * 2) * 0.49, Math.max(0, h - armTH) * 0.48))
        readonly property real innerR: Math.max(0, Math.min(root._innerR, Math.max(0, w - armTV - tipRH), Math.max(0, h - armTH - tipRV)))

        Rectangle {
            anchors.fill: parent
            anchors.margins: lShape.pad
            visible: root._collapsedLToPill
            radius: Math.max(2, Math.min(Math.min(width, height) * 0.49, root._outerR))
            color: lShape.fillColor
            border.width: lShape.strokeWidth
            border.color: lShape.strokeColor
        }

        Shape {
            anchors.fill: parent
            visible: !root._collapsedLToPill
            antialiasing: true
            preferredRendererType: Shape.CurveRenderer
            transform: Scale {
                origin.x: lShape.width * 0.5
                origin.y: lShape.height * 0.5
                xScale: root._mirrorX ? -1 : 1
                yScale: root._mirrorY ? -1 : 1
            }

            ShapePath {
                fillColor: lShape.fillColor
                strokeWidth: lShape.strokeWidth
                strokeColor: lShape.strokeColor
                joinStyle: ShapePath.RoundJoin
                capStyle: ShapePath.RoundCap

                startX: lShape.pad + lShape.outerR
                startY: lShape.pad
                PathLine { x: lShape.w - lShape.pad - lShape.tipRH; y: lShape.pad }
                PathArc {
                    x: lShape.w - lShape.pad
                    y: lShape.pad + lShape.tipRH
                    radiusX: lShape.tipRH
                    radiusY: lShape.tipRH
                    direction: PathArc.Clockwise
                }
                PathLine { x: lShape.w - lShape.pad; y: lShape.armTH - lShape.pad - lShape.tipRH }
                PathArc {
                    x: lShape.w - lShape.pad - lShape.tipRH
                    y: lShape.armTH - lShape.pad
                    radiusX: lShape.tipRH
                    radiusY: lShape.tipRH
                    direction: PathArc.Clockwise
                }
                PathLine { x: lShape.armTV - lShape.pad + lShape.innerR; y: lShape.armTH - lShape.pad }
                PathArc {
                    x: lShape.armTV - lShape.pad
                    y: lShape.armTH - lShape.pad + lShape.innerR
                    radiusX: lShape.innerR
                    radiusY: lShape.innerR
                    direction: PathArc.Counterclockwise
                }
                PathLine { x: lShape.armTV - lShape.pad; y: lShape.h - lShape.pad - lShape.tipRV }
                PathArc {
                    x: lShape.armTV - lShape.pad - lShape.tipRV
                    y: lShape.h - lShape.pad
                    radiusX: lShape.tipRV
                    radiusY: lShape.tipRV
                    direction: PathArc.Clockwise
                }
                PathLine { x: lShape.pad + lShape.tipRV; y: lShape.h - lShape.pad }
                PathArc {
                    x: lShape.pad
                    y: lShape.h - lShape.pad - lShape.tipRV
                    radiusX: lShape.tipRV
                    radiusY: lShape.tipRV
                    direction: PathArc.Clockwise
                }
                PathLine { x: lShape.pad; y: lShape.pad + lShape.outerR }
                PathArc {
                    x: lShape.pad + lShape.outerR
                    y: lShape.pad
                    radiusX: lShape.outerR
                    radiusY: lShape.outerR
                    direction: PathArc.Clockwise
                }
            }
        }
    }

    // ─── Circle / Linear Pill Path ───
    readonly property real _shadowPad: Math.ceil(root.shadowBlurPx + 6)
    readonly property var _activeLiquidBridges: {
        const out = []
        if (Array.isArray(root.liquidBridges) && root.liquidBridges.length > 0) {
            for (let i = 0; i < root.liquidBridges.length && out.length < 2; ++i) {
                const b = root.liquidBridges[i]
                if (b && b.active && Number(b.strength ?? 0) > 0.001)
                    out.push(b)
            }
        } else if (root.liquidBridge && root.liquidBridge.active
                && Number(root.liquidBridge.strength ?? 0) > 0.001) {
            out.push(root.liquidBridge)
        }
        return out
    }
    function _bridgeEdgeCode(b): real {
        const e = String(b?.edge ?? "top")
        return e === "top" ? 1.0 : e === "right" ? 2.0 : e === "left" ? 3.0 : 0.0
    }
    function _bridgeUniformVec(b, pad): vector4d {
        if (!b || !b.active)
            return Qt.vector4d(0, 54, 0, 0)
        const strength = Math.max(0, Math.min(1, Number(b.strength ?? 0)))
        if (strength <= 0.001)
            return Qt.vector4d(0, 54, 0, 0)
        const e = String(b.edge ?? "top")
        const horiz = e === "top" || e === "bottom"
        const screenCoord = horiz
            ? Number(b.x ?? (root.screenX + root.width * 0.5))
            : Number(b.y ?? (root.screenY + root.height * 0.5))
        const alongLocal = (screenCoord - (horiz ? root.screenX : root.screenY)) + pad
        const px = Number(b.pillX ?? root.screenX)
        const py = Number(b.pillY ?? root.screenY)
        const pw = Number(b.pillW ?? root.width)
        const ph = Number(b.pillH ?? root.height)
        const faceLocal = e === "bottom"
            ? ((py - root.screenY) + pad)
            : e === "top"
                ? (((py + ph) - root.screenY) + pad)
                : e === "right"
                    ? ((px - root.screenX) + pad)
                    : (((px + pw) - root.screenX) + pad)
        return Qt.vector4d(alongLocal, Math.max(16, Number(b.halfWidth ?? 54)), faceLocal, strength)
    }
    readonly property var _bridgeEntry0: root._activeLiquidBridges.length > 0 ? root._activeLiquidBridges[0] : null
    readonly property var _bridgeEntry1: root._activeLiquidBridges.length > 1 ? root._activeLiquidBridges[1] : null
    readonly property bool _liquidShadowMaskActive: !root.isCornerWrap
        && root.shadowVisible
        && root.effectiveOpacity < 0.995
        && root._activeLiquidBridges.length > 0
        && root.hardwareEffectsReady

    Item {
        id: linearShadowWrap
        objectName: "abyssDetachedLinearShadowWrap"
        x: -root._shadowPad
        y: -root._shadowPad
        width: root.width + root._shadowPad * 2
        height: root.height + root._shadowPad * 2
        visible: !root.isCornerWrap && root.shadowVisible
        layer.enabled: root._liquidShadowMaskActive
        layer.smooth: true
        layer.effect: ShaderEffect {
            property variant source
            property vector4d itemBounds: Qt.vector4d(
                Math.max(1, linearShadowWrap.width),
                Math.max(1, linearShadowWrap.height),
                root._bridgeEdgeCode(root._bridgeEntry0),
                root._bridgeEdgeCode(root._bridgeEntry1))
            property vector4d bridge0: root._bridgeUniformVec(root._bridgeEntry0, root._shadowPad)
            property vector4d bridge1: root._bridgeUniformVec(root._bridgeEntry1, root._shadowPad)
            property vector4d extraParams: Qt.vector4d(0.0, 0.0, 0.0, 0.0)
            fragmentShader: Qt.resolvedUrl("../looks/AbyssIslandShadowMask.frag.qsb")
        }

        Item {
            id: linearShadowTargetProxy
            x: root._shadowPad
            y: root._shadowPad
            width: root.width
            height: root.height
            property real radius: root.pillRadius
        }

        StyledRectangularShadow {
            target: linearShadowTargetProxy
            radius: root.pillRadius
            visible: linearShadowWrap.visible
            blur: root.shadowBlurPx
            spread: 0
            offset: Qt.vector2d(0, 2)
            color: root.shadowColor
        }
    }

    Item {
        id: linearFrostedBackdrop
        objectName: "abyssDetachedFrostedBackdrop"
        anchors.fill: parent
        visible: !root.isCornerWrap && root.wantsFrostedBackdrop
        clip: true
        layer.enabled: visible
        layer.smooth: true
        layer.effect: GE.OpacityMask {
            maskSource: Rectangle {
                width: linearFrostedBackdrop.width
                height: linearFrostedBackdrop.height
                radius: root.pillRadius
                color: Qt.rgba(1, 1, 1, 1)
            }
        }

        ShaderEffectSource {
            id: linearSharedBackdropProxy
            anchors.fill: parent
            visible: linearFrostedBackdrop.visible && root._useExternalBackdrop
            opacity: root.backdropPresenceOpacity
            sourceItem: visible ? root.externalBackdropTex : null
            sourceRect: Qt.rect(root.screenX, root.screenY, Math.max(1, root.width), Math.max(1, root.height))
            live: visible
            smooth: true
        }

        SyncedWallpaperView {
            id: linearBlurredWallpaper
            x: -root.screenX
            y: -root.screenY
            width: Math.max(1, root.screenWidth)
            height: Math.max(1, root.screenHeight)
            visible: linearFrostedBackdrop.visible && !root._useExternalBackdrop && status === Image.Ready
            opacity: root.backdropPresenceOpacity
            wallpaperPath: root.wallpaperPath
            source: (linearFrostedBackdrop.visible && !root._useExternalBackdrop) ? root.wallpaperUrl : ""
            cache: true
            asynchronous: true
            sourceSize: Qt.size(512, 512)

            layer.enabled: visible
            layer.smooth: true
            layer.textureSize: Qt.size(
                Math.min(512, Math.max(64, Math.round(root.screenWidth * 0.25))),
                Math.min(320, Math.max(64, Math.round(root.screenHeight * 0.25)))
            )
            layer.effect: MultiEffect {
                autoPaddingEnabled: false
                saturation: 0.14
                blurEnabled: true
                blurMax: 64
                blur: root.backdropBlurAmount
            }
        }

        // Composite the surface tint inside the masked FBO before applying
        // OpacityMask once so anti-aliased and fractional-pixel edges never
        // show a bright un-tinted wallpaper rim.
        Rectangle {
            id: linearFrostedTintFill
            objectName: "abyssDetachedFrostedTintFill"
            anchors.fill: parent
            anchors.margins: -2
            visible: linearFrostedBackdrop.visible
            color: root._renderedFillColor
            border.width: 0
            border.color: "transparent"
        }
    }

    Rectangle {
        id: linearIslandFill
        objectName: "abyssDetachedLinearSurface"
        anchors.fill: parent
        visible: !root.isCornerWrap && !root.wantsFrostedBackdrop
        radius: root.pillRadius
        color: root._renderedFillColor
        border.width: 0
        border.color: "transparent"
    }

    // ─── Detached Curved L-Bend Path ───
    readonly property bool _useCornerWrapShadowEffect: root.isCornerWrap
        && root.shadowVisible
        && root.hardwareEffectsReady
    readonly property bool _cornerWrapFrostedReady: root.isCornerWrap
        && root.wantsFrostedBackdrop
        && (root._useExternalBackdrop || cornerWrapBlurredWallpaper.status === Image.Ready)
    readonly property bool _cornerWrapPlainTranslucent: root._useCornerWrapShadowEffect
        && !root.wantsFrostedBackdrop
        && root.effectiveOpacity < 0.995
    readonly property bool _cornerWrapStripShadowCaster: root._useCornerWrapShadowEffect
        && (root.wantsFrostedBackdrop || root._cornerWrapPlainTranslucent)
    readonly property bool _cornerWrapShadowMaskActive: root._useCornerWrapShadowEffect
        && (root._cornerWrapStripShadowCaster
            || (root.effectiveOpacity < 0.995 && root._activeLiquidBridges.length > 0))

    // Direct-visible host so nested frosted wallpaper OpacityMask + MultiEffect
    // blur never stalls inside a visible:false layer parent.
    Item {
        id: cornerWrapComposite
        objectName: "abyssDetachedCornerWrapSurface"
        anchors.fill: parent
        visible: root.isCornerWrap

        // Opaque silhouette caster used under frosted or plain-translucent L-bends so
        // contour-hugging MultiEffect shadow hugs the curved L-bend cleanly; stripped to
        // pure exterior shadow in AbyssIslandShadowMask so no caster rim bleeds past AA edges.
        CornerWrapLShape {
            id: cornerWrapShadowCaster
            anchors.fill: parent
            visible: false
            layer.enabled: root._cornerWrapStripShadowCaster
            layer.smooth: true
            fillColor: Qt.rgba(1, 1, 1, 1)
            strokeWidth: 0
        }

        // Contour-hugging MultiEffect shadow strictly for detached curved L-bend,
        // locally shadow-notched via AbyssIslandShadowMask when translucent necks attach.
        Item {
            id: cornerWrapShadowWrap
            objectName: "abyssDetachedCornerWrapShadowWrap"
            x: -root._shadowPad
            y: -root._shadowPad
            width: root.width + root._shadowPad * 2
            height: root.height + root._shadowPad * 2
            visible: root._useCornerWrapShadowEffect
            layer.enabled: root._cornerWrapShadowMaskActive
            layer.smooth: true
            layer.effect: ShaderEffect {
                property variant source
                property vector4d itemBounds: Qt.vector4d(
                    Math.max(1, cornerWrapShadowWrap.width),
                    Math.max(1, cornerWrapShadowWrap.height),
                    root._bridgeEdgeCode(root._bridgeEntry0),
                    root._bridgeEdgeCode(root._bridgeEntry1))
                property vector4d bridge0: root._bridgeUniformVec(root._bridgeEntry0, root._shadowPad)
                property vector4d bridge1: root._bridgeUniformVec(root._bridgeEntry1, root._shadowPad)
                property vector4d extraParams: Qt.vector4d(root._cornerWrapStripShadowCaster ? 1.0 : 0.0, 0.0, 0.0, 0.0)
                fragmentShader: Qt.resolvedUrl("../looks/AbyssIslandShadowMask.frag.qsb")
            }

            MultiEffect {
                id: cornerWrapShadowEffect
                objectName: "abyssDetachedCornerWrapShadow"
                x: root._shadowPad
                y: root._shadowPad
                width: root.width
                height: root.height
                source: root._cornerWrapStripShadowCaster
                    ? cornerWrapShadowCaster
                    : cornerWrapFillShape
                visible: cornerWrapShadowWrap.visible
                autoPaddingEnabled: true
                shadowEnabled: true
                shadowColor: root.shadowColor
                shadowHorizontalOffset: 0
                shadowVerticalOffset: 2
                shadowBlur: Math.max(0.18, Math.min(1.0, root.shadowBlurPx / 20))
                shadowScale: 1.0
            }
        }

        Item {
            id: cornerWrapFrostedBackdrop
            objectName: "abyssDetachedCornerWrapFrostedBackdrop"
            anchors.fill: parent
            visible: root.isCornerWrap && root.wantsFrostedBackdrop
            clip: true
            layer.enabled: visible
            layer.smooth: true
            layer.effect: GE.OpacityMask {
                maskSource: CornerWrapLShape {
                    width: cornerWrapFrostedBackdrop.width
                    height: cornerWrapFrostedBackdrop.height
                    fillColor: Qt.rgba(1, 1, 1, 1)
                    strokeWidth: 0
                }
            }

            ShaderEffectSource {
                id: cornerWrapSharedBackdropProxy
                anchors.fill: parent
                visible: cornerWrapFrostedBackdrop.visible && root._useExternalBackdrop
                opacity: root.backdropPresenceOpacity
                sourceItem: visible ? root.externalBackdropTex : null
                sourceRect: Qt.rect(root.screenX, root.screenY, Math.max(1, root.width), Math.max(1, root.height))
                live: visible
                smooth: true
            }

            SyncedWallpaperView {
                id: cornerWrapBlurredWallpaper
                x: -root.screenX
                y: -root.screenY
                width: Math.max(1, root.screenWidth)
                height: Math.max(1, root.screenHeight)
                visible: cornerWrapFrostedBackdrop.visible && !root._useExternalBackdrop && status === Image.Ready
                opacity: root.backdropPresenceOpacity
                wallpaperPath: root.wallpaperPath
                source: (cornerWrapFrostedBackdrop.visible && !root._useExternalBackdrop) ? root.wallpaperUrl : ""
                cache: true
                asynchronous: true
                sourceSize: Qt.size(512, 512)

                layer.enabled: visible
                layer.smooth: true
                layer.textureSize: Qt.size(
                    Math.min(512, Math.max(64, Math.round(root.screenWidth * 0.25))),
                    Math.min(320, Math.max(64, Math.round(root.screenHeight * 0.25)))
                )
                layer.effect: MultiEffect {
                    autoPaddingEnabled: false
                    saturation: 0.14
                    blurEnabled: true
                    blurMax: 64
                    blur: root.backdropBlurAmount
                }
            }

            Rectangle {
                id: cornerWrapFrostedTintFill
                objectName: "abyssDetachedCornerWrapFrostedTintFill"
                anchors.fill: parent
                anchors.margins: -2
                visible: cornerWrapFrostedBackdrop.visible
                color: root._renderedFillColor
                border.width: 0
                border.color: "transparent"
            }
        }

        CornerWrapLShape {
            id: cornerWrapFillShape
            objectName: "abyssDetachedCornerWrapShape"
            anchors.fill: parent
            visible: root.isCornerWrap && !root.wantsFrostedBackdrop && !(root._useCornerWrapShadowEffect && !root._cornerWrapPlainTranslucent)
            layer.enabled: root.isCornerWrap && !root.wantsFrostedBackdrop && root._useCornerWrapShadowEffect && !root._cornerWrapPlainTranslucent
            layer.smooth: true
            fillColor: root._renderedFillColor
            strokeWidth: 0
            strokeColor: "transparent"
        }
    }
}
