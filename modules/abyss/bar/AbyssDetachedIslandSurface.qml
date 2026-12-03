pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Effects
import QtQuick.Shapes
import Qt5Compat.GraphicalEffects as GE
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks

// Floating detached island surface (adapted from iNiR iRiS floating islands).
// Supports circle icons, linear pills, and detached curved L-bend corner islands
// with stepped tonal fill, optional frosted 0.25x wallpaper backdrop, crisp 1px
// glass rim + top specular catchlight, and contour-hugging shadow.
Item {
    id: root
    objectName: "abyssDetachedPillSurface"

    property bool active: true
    property string shape: "pill"
    property string wrapCorner: "topLeft"
    property real wrapThickness: 32 * Appearance.fontSizeScale
    property real wrapArcRadius: 22
    property bool hovered: false
    property real revealProgress: 1
    property real screenX: 0
    property real screenY: 0
    property real screenWidth: 1920
    property real screenHeight: 1080
    property string wallpaperUrlOverride: ""

    readonly property bool isCornerWrap: root.shape === "cornerWrap"
    readonly property real pillRadius: Math.min(width, height) * 0.5
    readonly property real radius: root.pillRadius
    readonly property bool isDarkSurface: ColorUtils.relativeLuminance(AbyssStyle.surfaceDeep) < 0.38
    readonly property bool hardwareEffectsReady: GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Null

    readonly property color baseSurfaceColor: AbyssStyle.surface
    readonly property color hoverSurfaceColor: ColorUtils.tonalStep(
        AbyssStyle.surface,
        AbyssStyle.surface.hslLightness > 0.86 ? -0.022 : 0.022,
        1.04
    )
    readonly property color resolvedFillColor: root.hovered ? root.hoverSurfaceColor : root.baseSurfaceColor

    readonly property color rimTint: root.isDarkSurface
        ? ColorUtils.mix(Appearance.colors.colOnLayer0, AbyssStyle.specular, 0.35)
        : ColorUtils.mix(Appearance.colors.colOnLayer0, Appearance.colors.colOutline, 0.55)
    readonly property real rimAlpha: root.hovered
        ? (root.isDarkSurface ? 0.24 : 0.26)
        : (root.isDarkSurface ? 0.16 : 0.19)
    readonly property color rimBorderColor: ColorUtils.applyAlpha(root.rimTint, root.rimAlpha)

    readonly property bool wantsSpecularHighlight: root.active
        && root.visible
        && root.width > 4 && root.height > 4
        && AbyssStyle.highlightStrength > 0
        && AbyssStyle.quality !== "performance"
        && !Appearance.gameModeMinimal
    readonly property real specularAlpha: Math.min(
        root.isDarkSurface ? 0.45 : 0.58,
        Math.max(0.10, AbyssStyle.highlightStrength * (root.isDarkSurface ? 0.42 : 0.48))
            + (root.hovered ? 0.08 : 0)
    )
    readonly property color specularRimColor: ColorUtils.applyAlpha(
        root.isDarkSurface ? AbyssStyle.specular : Qt.rgba(1, 1, 1, 1),
        root.specularAlpha
    )

    readonly property string wallpaperUrl: root.wallpaperUrlOverride.length > 0
        ? root.wallpaperUrlOverride
        : WallpaperListener.wallpaperUrlForScreen(root.QsWindow?.window?.screen ?? null)
    readonly property bool wantsFrostedBackdrop: root.active
        && root.visible
        && root.width > 0 && root.height > 0
        && Appearance.effectsEnabled
        && AbyssStyle.blurRadius > 0
        && AbyssStyle.surfaceOpacity < 0.999
        && AbyssStyle.quality !== "performance"
        && !Appearance.gameModeMinimal
        && root.hardwareEffectsReady
        && root.wallpaperUrl.length > 0
    readonly property real backdropBlurAmount: Math.max(0.45, Math.min(1.0, AbyssStyle.blurRadius / 14))

    readonly property real _surfacePresence: root.wantsFrostedBackdrop
        ? 1.0
        : Math.max(0, Math.min(1, AbyssStyle.surfaceOpacity))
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
            * root._surfacePresence
    )

    readonly property real _safeW: Math.max(8, root.width)
    readonly property real _safeH: Math.max(8, root.height)
    readonly property real _armT: Math.max(8, Math.min(Math.min(root._safeW, root._safeH) - 2, root.wrapThickness))
    readonly property real _outerR: Math.max(6, Math.min(root._armT * 0.49, Math.max(14, AbyssStyle.perimeterRadius * 0.65)))
    readonly property real _tipR: Math.max(
        4,
        Math.min(
            root._armT * 0.49,
            Math.max(0, root._safeW - root._armT) * 0.48,
            Math.max(0, root._safeH - root._armT) * 0.48
        )
    )
    readonly property real _innerR: Math.max(
        4,
        Math.min(
            root.wrapArcRadius,
            Math.max(0, root._safeW - root._armT - root._tipR),
            Math.max(0, root._safeH - root._armT - root._tipR)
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
        readonly property real armT: Math.max(6, root._armT)
        readonly property real outerR: Math.max(4, Math.min(root._outerR, (armT - pad * 2) * 0.49))
        readonly property real tipR: Math.max(3, Math.min(root._tipR, (armT - pad * 2) * 0.49))
        readonly property real innerR: Math.max(3, root._innerR)

        Shape {
            anchors.fill: parent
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
                PathLine { x: lShape.w - lShape.pad - lShape.tipR; y: lShape.pad }
                PathArc {
                    x: lShape.w - lShape.pad
                    y: lShape.pad + lShape.tipR
                    radiusX: lShape.tipR
                    radiusY: lShape.tipR
                    direction: PathArc.Clockwise
                }
                PathLine { x: lShape.w - lShape.pad; y: lShape.armT - lShape.pad - lShape.tipR }
                PathArc {
                    x: lShape.w - lShape.pad - lShape.tipR
                    y: lShape.armT - lShape.pad
                    radiusX: lShape.tipR
                    radiusY: lShape.tipR
                    direction: PathArc.Clockwise
                }
                PathLine { x: lShape.armT - lShape.pad + lShape.innerR; y: lShape.armT - lShape.pad }
                PathArc {
                    x: lShape.armT - lShape.pad
                    y: lShape.armT - lShape.pad + lShape.innerR
                    radiusX: lShape.innerR
                    radiusY: lShape.innerR
                    direction: PathArc.Counterclockwise
                }
                PathLine { x: lShape.armT - lShape.pad; y: lShape.h - lShape.pad - lShape.tipR }
                PathArc {
                    x: lShape.armT - lShape.pad - lShape.tipR
                    y: lShape.h - lShape.pad
                    radiusX: lShape.tipR
                    radiusY: lShape.tipR
                    direction: PathArc.Clockwise
                }
                PathLine { x: lShape.pad + lShape.tipR; y: lShape.h - lShape.pad }
                PathArc {
                    x: lShape.pad
                    y: lShape.h - lShape.pad - lShape.tipR
                    radiusX: lShape.tipR
                    radiusY: lShape.tipR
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
    StyledRectangularShadow {
        target: linearIslandFill
        radius: linearIslandFill.radius
        visible: !root.isCornerWrap && root.shadowVisible
        blur: root.shadowBlurPx
        spread: 0
        offset: Qt.vector2d(0, 2)
        color: root.shadowColor
    }

    Item {
        id: linearFrostedBackdrop
        objectName: "abyssDetachedFrostedBackdrop"
        anchors.fill: parent
        visible: !root.isCornerWrap && root.wantsFrostedBackdrop
        clip: true
        layer.enabled: visible
        layer.effect: GE.OpacityMask {
            maskSource: Rectangle {
                width: linearFrostedBackdrop.width
                height: linearFrostedBackdrop.height
                radius: root.pillRadius
                color: Qt.rgba(1, 1, 1, 1)
            }
        }

        Image {
            id: linearBlurredWallpaper
            x: -root.screenX
            y: -root.screenY
            width: Math.max(1, root.screenWidth)
            height: Math.max(1, root.screenHeight)
            visible: linearFrostedBackdrop.visible && status === Image.Ready
            source: linearFrostedBackdrop.visible ? root.wallpaperUrl : ""
            fillMode: Image.PreserveAspectCrop
            cache: true
            asynchronous: true
            sourceSize.width: Math.max(1, Math.round(root.screenWidth * 0.25))
            sourceSize.height: Math.max(1, Math.round(root.screenHeight * 0.25))

            layer.enabled: visible
            layer.smooth: true
            layer.textureSize: Qt.size(
                Math.max(1, Math.round(width * 0.25)),
                Math.max(1, Math.round(height * 0.25))
            )
            layer.effect: MultiEffect {
                autoPaddingEnabled: false
                saturation: 0.14
                blurEnabled: true
                blurMax: 64
                blur: root.backdropBlurAmount
            }
        }
    }

    Rectangle {
        id: linearIslandFill
        objectName: "abyssDetachedLinearSurface"
        anchors.fill: parent
        visible: !root.isCornerWrap
        radius: root.pillRadius
        color: root.resolvedFillColor
        border.width: 1
        border.color: root.rimBorderColor

        Behavior on color {
            enabled: AbyssStyle.motionEnabled
            ColorAnimation { duration: AbyssStyle.motionFast }
        }
        Behavior on border.color {
            enabled: AbyssStyle.motionEnabled
            ColorAnimation { duration: AbyssStyle.motionFast }
        }
    }

    // Curved top specular catchlight (IrisGlassEdge style, pure vector stroke)
    Shape {
        id: linearSpecularRim
        objectName: "abyssDetachedSpecularRim"
        anchors.fill: parent
        visible: !root.isCornerWrap && root.wantsSpecularHighlight
        antialiasing: true
        preferredRendererType: Shape.CurveRenderer

        readonly property real r: Math.max(2, root.pillRadius - 1)
        readonly property real shoulderAngle: 0.66 // ~38 deg from horizontal shoulder
        readonly property real shoulderDx: r * Math.cos(shoulderAngle)
        readonly property real shoulderDy: r * Math.sin(shoulderAngle)
        readonly property real leftCx: 1 + r
        readonly property real rightCx: Math.max(leftCx, width - 1 - r)
        readonly property real topCy: 1 + r

        ShapePath {
            fillColor: "transparent"
            strokeWidth: 1
            strokeColor: root.specularRimColor
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin

            startX: linearSpecularRim.leftCx - linearSpecularRim.shoulderDx
            startY: linearSpecularRim.topCy - linearSpecularRim.shoulderDy
            PathArc {
                x: linearSpecularRim.leftCx
                y: 1
                radiusX: linearSpecularRim.r
                radiusY: linearSpecularRim.r
                direction: PathArc.Clockwise
            }
            PathLine {
                x: linearSpecularRim.rightCx
                y: 1
            }
            PathArc {
                x: linearSpecularRim.rightCx + linearSpecularRim.shoulderDx
                y: linearSpecularRim.topCy - linearSpecularRim.shoulderDy
                radiusX: linearSpecularRim.r
                radiusY: linearSpecularRim.r
                direction: PathArc.Clockwise
            }
        }
    }

    // ─── Detached Curved L-Bend Path ───
    readonly property bool _useCornerWrapShadowEffect: root.isCornerWrap
        && root.shadowVisible
        && root.hardwareEffectsReady
    readonly property bool _cornerWrapFrostedReady: root.isCornerWrap
        && root.wantsFrostedBackdrop
        && cornerWrapBlurredWallpaper.status === Image.Ready

    // Direct-visible host so nested frosted wallpaper OpacityMask + MultiEffect
    // blur never stalls inside a visible:false layer parent.
    Item {
        id: cornerWrapComposite
        objectName: "abyssDetachedCornerWrapSurface"
        anchors.fill: parent
        visible: root.isCornerWrap

        // Opaque silhouette caster used under the frosted backdrop so contour-hugging
        // MultiEffect shadow hugs the curved L-bend cleanly (zero inner quadrant occlusion,
        // zero dark edge fringe because fill matches AbyssStyle.surfaceDeep).
        CornerWrapLShape {
            id: cornerWrapShadowCaster
            anchors.fill: parent
            visible: false
            layer.enabled: root._useCornerWrapShadowEffect && root._cornerWrapFrostedReady
            layer.smooth: true
            fillColor: AbyssStyle.surfaceDeep
            strokeWidth: 0
        }

        // Contour-hugging MultiEffect shadow strictly for detached curved L-bend.
        // Uses cornerWrapShadowCaster behind the opaque frosted backdrop when ready,
        // or cornerWrapFillShape directly when frosted blur is off/loading (zero dark bleed).
        MultiEffect {
            id: cornerWrapShadowEffect
            objectName: "abyssDetachedCornerWrapShadow"
            anchors.fill: parent
            source: root._cornerWrapFrostedReady ? cornerWrapShadowCaster : cornerWrapFillShape
            visible: root._useCornerWrapShadowEffect
            autoPaddingEnabled: true
            shadowEnabled: true
            shadowColor: root.shadowColor
            shadowHorizontalOffset: 0
            shadowVerticalOffset: 2
            shadowBlur: Math.max(0.18, Math.min(1.0, root.shadowBlurPx / 20))
            shadowScale: 1.0
        }

        Item {
            id: cornerWrapFrostedBackdrop
            objectName: "abyssDetachedCornerWrapFrostedBackdrop"
            anchors.fill: parent
            visible: root.isCornerWrap && root.wantsFrostedBackdrop
            clip: true
            layer.enabled: visible
            layer.effect: GE.OpacityMask {
                maskSource: CornerWrapLShape {
                    width: cornerWrapFrostedBackdrop.width
                    height: cornerWrapFrostedBackdrop.height
                    fillColor: Qt.rgba(1, 1, 1, 1)
                    strokeWidth: 0
                }
            }

            Image {
                id: cornerWrapBlurredWallpaper
                x: -root.screenX
                y: -root.screenY
                width: Math.max(1, root.screenWidth)
                height: Math.max(1, root.screenHeight)
                visible: cornerWrapFrostedBackdrop.visible && status === Image.Ready
                source: cornerWrapFrostedBackdrop.visible ? root.wallpaperUrl : ""
                fillMode: Image.PreserveAspectCrop
                cache: true
                asynchronous: true
                sourceSize.width: Math.max(1, Math.round(root.screenWidth * 0.25))
                sourceSize.height: Math.max(1, Math.round(root.screenHeight * 0.25))

                layer.enabled: visible
                layer.smooth: true
                layer.textureSize: Qt.size(
                    Math.max(1, Math.round(width * 0.25)),
                    Math.max(1, Math.round(height * 0.25))
                )
                layer.effect: MultiEffect {
                    autoPaddingEnabled: false
                    saturation: 0.14
                    blurEnabled: true
                    blurMax: 64
                    blur: root.backdropBlurAmount
                }
            }
        }

        CornerWrapLShape {
            id: cornerWrapFillShape
            objectName: "abyssDetachedCornerWrapShape"
            anchors.fill: parent
            visible: root.isCornerWrap && !(root._useCornerWrapShadowEffect && !root._cornerWrapFrostedReady)
            layer.enabled: root._useCornerWrapShadowEffect && !root._cornerWrapFrostedReady
            layer.smooth: true
            fillColor: root.resolvedFillColor
            strokeWidth: 1
            strokeColor: root.rimBorderColor

            Behavior on fillColor {
                enabled: AbyssStyle.motionEnabled
                ColorAnimation { duration: AbyssStyle.motionFast }
            }
            Behavior on strokeColor {
                enabled: AbyssStyle.motionEnabled
                ColorAnimation { duration: AbyssStyle.motionFast }
            }
        }

        // Top-edge specular catchlight following the exact upper shoulders of the L-island
        Shape {
            id: cornerWrapSpecularRim
            objectName: "abyssDetachedCornerWrapSpecularRim"
            anchors.fill: parent
            visible: root.isCornerWrap && root.wantsSpecularHighlight
            antialiasing: true
            preferredRendererType: Shape.CurveRenderer

            readonly property real pad: 1
            readonly property real w: Math.max(8, width)
            readonly property real h: Math.max(8, height)
            readonly property real armT: Math.max(6, root._armT)
            readonly property real outerR: Math.max(3, Math.min(root._outerR - 0.5, (armT - pad * 2) * 0.49))
            readonly property real tipR: Math.max(2.5, Math.min(root._tipR - 0.5, (armT - pad * 2) * 0.49))
            readonly property real shoulderAngle: 0.66
            readonly property real outerDx: outerR * Math.cos(shoulderAngle)
            readonly property real outerDy: outerR * Math.sin(shoulderAngle)
            readonly property real tipDx: tipR * Math.cos(shoulderAngle)
            readonly property real tipDy: tipR * Math.sin(shoulderAngle)
            readonly property real topLeftCx: pad + outerR
            readonly property real topRightCx: Math.max(topLeftCx, w - pad - tipR)
            readonly property real vLeftCx: pad + tipR
            readonly property real vRightCx: Math.max(vLeftCx, armT - pad - tipR)
            readonly property real shelfY: h - armT + pad
            readonly property real shelfEndX: Math.max(armT, w - pad - tipR)
            readonly property real shelfStartX: Math.min(shelfEndX, armT + root._innerR)
            readonly property bool hasBottomShelf: (w - pad - tipR) > (armT + root._innerR + 1)

            transform: Scale {
                origin.x: cornerWrapSpecularRim.width * 0.5
                origin.y: cornerWrapSpecularRim.height * 0.5
                xScale: root._mirrorX ? -1 : 1
                yScale: 1
            }

            // Top corners: smooth catchlight across outer elbow shoulder -> top arm -> tip shoulder.
            ShapePath {
                fillColor: "transparent"
                strokeWidth: !root._mirrorY ? 1 : 0
                strokeColor: !root._mirrorY ? root.specularRimColor : "transparent"
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin

                startX: cornerWrapSpecularRim.topLeftCx - cornerWrapSpecularRim.outerDx
                startY: cornerWrapSpecularRim.pad + cornerWrapSpecularRim.outerR - cornerWrapSpecularRim.outerDy
                PathArc {
                    x: cornerWrapSpecularRim.topLeftCx
                    y: cornerWrapSpecularRim.pad
                    radiusX: cornerWrapSpecularRim.outerR
                    radiusY: cornerWrapSpecularRim.outerR
                    direction: PathArc.Clockwise
                }
                PathLine {
                    x: cornerWrapSpecularRim.topRightCx
                    y: cornerWrapSpecularRim.pad
                }
                PathArc {
                    x: cornerWrapSpecularRim.topRightCx + cornerWrapSpecularRim.tipDx
                    y: cornerWrapSpecularRim.pad + cornerWrapSpecularRim.tipR - cornerWrapSpecularRim.tipDy
                    radiusX: cornerWrapSpecularRim.tipR
                    radiusY: cornerWrapSpecularRim.tipR
                    direction: PathArc.Clockwise
                }
            }

            // Bottom corners: exact capsule-shoulder catchlight on vertical arm top cap.
            ShapePath {
                fillColor: "transparent"
                strokeWidth: root._mirrorY ? 1 : 0
                strokeColor: root._mirrorY ? root.specularRimColor : "transparent"
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin

                startX: cornerWrapSpecularRim.vLeftCx - cornerWrapSpecularRim.tipDx
                startY: cornerWrapSpecularRim.pad + cornerWrapSpecularRim.tipR - cornerWrapSpecularRim.tipDy
                PathArc {
                    x: cornerWrapSpecularRim.vLeftCx
                    y: cornerWrapSpecularRim.pad
                    radiusX: cornerWrapSpecularRim.tipR
                    radiusY: cornerWrapSpecularRim.tipR
                    direction: PathArc.Clockwise
                }
                PathLine {
                    x: cornerWrapSpecularRim.vRightCx
                    y: cornerWrapSpecularRim.pad
                }
                PathArc {
                    x: cornerWrapSpecularRim.vRightCx + cornerWrapSpecularRim.tipDx
                    y: cornerWrapSpecularRim.pad + cornerWrapSpecularRim.tipR - cornerWrapSpecularRim.tipDy
                    radiusX: cornerWrapSpecularRim.tipR
                    radiusY: cornerWrapSpecularRim.tipR
                    direction: PathArc.Clockwise
                }
            }

            // Bottom corners: upper horizontal shelf + right tip shoulder (only when span > 1px).
            ShapePath {
                fillColor: "transparent"
                strokeWidth: (root._mirrorY && cornerWrapSpecularRim.hasBottomShelf) ? 1 : 0
                strokeColor: (root._mirrorY && cornerWrapSpecularRim.hasBottomShelf) ? root.specularRimColor : "transparent"
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin

                startX: cornerWrapSpecularRim.shelfStartX
                startY: cornerWrapSpecularRim.shelfY
                PathLine {
                    x: cornerWrapSpecularRim.shelfEndX
                    y: cornerWrapSpecularRim.shelfY
                }
                PathArc {
                    x: cornerWrapSpecularRim.shelfEndX + cornerWrapSpecularRim.tipDx
                    y: cornerWrapSpecularRim.shelfY + cornerWrapSpecularRim.tipR - cornerWrapSpecularRim.tipDy
                    radiusX: cornerWrapSpecularRim.tipR
                    radiusY: cornerWrapSpecularRim.tipR
                    direction: PathArc.Clockwise
                }
            }
        }
    }
}
