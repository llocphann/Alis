pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.functions

// Shared synced wallpaper renderer obeying WallpaperOverrides (flipH, flipV,
// fillMode, pan, and live WallpaperGrade.frag.qsb with 0-FBO bypass when neutral).
Item {
    id: root
    clip: true

    // Logical filesystem/config path used to look up WallpaperOverrides and dimensions.
    // Falls back to canonicalized `source` if omitted.
    property string wallpaperPath: ""
    // Resolved Image source URL (including video first-frame URL when wallpaperPath is a video).
    // Falls back to file:// URL derived from `wallpaperPath` if omitted.
    property string source: ""
    property string fillModeOverride: ""
    property bool applyTransform: true
    property bool applyGrading: true
    property bool asynchronous: true
    property bool cache: false
    property bool smooth: true
    property bool mipmap: false
    property size sourceSize: Qt.size(0, 0)
    property real extraScale: 1.0

    readonly property int status: img.status
    readonly property int imageImplicitWidth: img.implicitWidth
    readonly property int imageImplicitHeight: img.implicitHeight

    readonly property string effectiveLookupPath: {
        const raw = WallpaperOverrides.canonicalPath(root.wallpaperPath)
        if (raw.length > 0)
            return raw
        return WallpaperOverrides.canonicalPath(root.source)
    }

    function _toSafeFileUrl(rawPath: string): string {
        const s = String(rawPath ?? "").trim()
        if (s.length === 0)
            return ""
        if (s.startsWith("file://") || s.startsWith("qrc:") || s.startsWith("http://") || s.startsWith("https://"))
            return s
        return "file://" + s.split("/").map(seg => encodeURIComponent(seg)).join("/")
    }

    readonly property string effectiveSource: {
        const s = String(root.source ?? "").trim()
        if (s.length > 0)
            return root._toSafeFileUrl(s)
        return root._toSafeFileUrl(root.effectiveLookupPath)
    }

    readonly property var effectiveOverrides: WallpaperOverrides.resolvedFor(root.effectiveLookupPath)
    readonly property string effectiveFillMode: {
        const ovMode = String(root.fillModeOverride ?? "").trim()
        if (["fill", "fit", "center", "tile"].includes(ovMode))
            return ovMode
        const m = String(root.effectiveOverrides?.fillMode ?? "fill")
        return ["fill", "fit", "center", "tile"].includes(m) ? m : "fill"
    }

    readonly property bool flipH: root.applyTransform && Boolean(root.effectiveOverrides?.flipH ?? false)
    readonly property bool flipV: root.applyTransform && Boolean(root.effectiveOverrides?.flipV ?? false)
    readonly property var panOptions: root.effectiveOverrides?.pan ?? ({})
    readonly property real panX: WallpaperOverrides.clampNumber(root.panOptions.x, -1.0, 1.0, 0.0)
    readonly property real panY: WallpaperOverrides.clampNumber(root.panOptions.y, -1.0, 1.0, 0.0)
    readonly property real panZoom: WallpaperOverrides.clampNumber(root.panOptions.zoom, 1.0, 3.0, 1.0)
    readonly property bool hasPan: root.applyTransform
        && root.effectiveFillMode === "fill"
        && (root.panX !== 0.0 || root.panY !== 0.0 || root.panZoom !== 1.0)

    readonly property var gradingOpts: root.effectiveOverrides?.grading ?? ({})
    readonly property var _resolvedGrading: WallpaperOverrides.resolvedGrading(root.effectiveOverrides)
    readonly property real gradeBrightness: root._resolvedGrading.brightness
    readonly property real gradeContrast: root._resolvedGrading.contrast
    readonly property real gradeSaturation: root._resolvedGrading.saturation
    readonly property real gradeHue: root._resolvedGrading.hue
    readonly property real gradeTintStrength: root._resolvedGrading.tintStrength
    readonly property real gradeVignette: root._resolvedGrading.vignette
    readonly property bool hasActiveGrading: root.applyGrading
        && WallpaperOverrides.hasActiveGrading(root.effectiveOverrides)
    readonly property bool gradeShaderBackendAllowed: Quickshell.env("QT_QUICK_BACKEND") !== "software"
        && root.GraphicsInfo.api !== GraphicsInfo.Software
        && root.GraphicsInfo.api !== GraphicsInfo.Null
    readonly property bool gradeShaderAllowed: root.hasActiveGrading && root.gradeShaderBackendAllowed

    readonly property bool _needsWallpaperDimensions: root.hasPan || root.effectiveFillMode === "tile"
    readonly property var _cachedDims: root._needsWallpaperDimensions
        ? Wallpapers.wallpaperDimensionsFor(root.effectiveLookupPath)
        : null
    on_NeedsWallpaperDimensionsChanged: if (root._needsWallpaperDimensions && root.effectiveLookupPath) Wallpapers.ensureWallpaperDimensions(root.effectiveLookupPath)
    onEffectiveLookupPathChanged: if (root._needsWallpaperDimensions && root.effectiveLookupPath) Wallpapers.ensureWallpaperDimensions(root.effectiveLookupPath)
    Component.onCompleted: if (root._needsWallpaperDimensions && root.effectiveLookupPath) Wallpapers.ensureWallpaperDimensions(root.effectiveLookupPath)

    readonly property int wallpaperPixelWidth: Number(root._cachedDims?.width ?? 0) > 0
        ? Number(root._cachedDims.width)
        : (img.implicitWidth > 0 ? img.implicitWidth : Math.max(1, Math.round(root.width)))
    readonly property int wallpaperPixelHeight: Number(root._cachedDims?.height ?? 0) > 0
        ? Number(root._cachedDims.height)
        : (img.implicitHeight > 0 ? img.implicitHeight : Math.max(1, Math.round(root.height)))

    readonly property real viewW: Math.max(1, root.width)
    readonly property real viewH: Math.max(1, root.height)
    readonly property real baseWallpaperScale: Math.max(
        root.viewW / Math.max(1, root.wallpaperPixelWidth),
        root.viewH / Math.max(1, root.wallpaperPixelHeight)
    )
    readonly property real scaledWallpaperWidth: root.wallpaperPixelWidth * root.baseWallpaperScale * root.panZoom
    readonly property real scaledWallpaperHeight: root.wallpaperPixelHeight * root.baseWallpaperScale * root.panZoom
    readonly property real excessW: Math.max(0, root.scaledWallpaperWidth - root.viewW)
    readonly property real excessH: Math.max(0, root.scaledWallpaperHeight - root.viewH)
    readonly property real panOffsetX: root.hasPan ? (-(root.excessW * 0.5) + (root.panX * (root.excessW * 0.5))) : 0
    readonly property real panOffsetY: root.hasPan ? (-(root.excessH * 0.5) + (root.panY * (root.excessH * 0.5))) : 0

    readonly property size tileSourceSize: Wallpapers.tileSourceSizeFor(
        root.wallpaperPixelWidth,
        root.wallpaperPixelHeight,
        root.viewW,
        root.viewH,
        true
    )

    Component {
        id: wallpaperGradeEffectComponent
        ShaderEffect {
            property variant source
            property real brightness: root.gradeBrightness
            property real contrast: root.gradeContrast
            property real saturation: root.gradeSaturation
            property real hueRad: root.gradeHue * Math.PI / 180.0
            property real tintStrength: root.gradeTintStrength
            property real vignette: root.gradeVignette
            property color tintColor: Appearance.colors.colPrimary
            fragmentShader: Qt.resolvedUrl("../../background/shaders/WallpaperGrade.frag.qsb")
        }
    }

    Item {
        id: panHost
        x: root.panOffsetX
        y: root.panOffsetY
        width: root.hasPan ? root.scaledWallpaperWidth : root.width
        height: root.hasPan ? root.scaledWallpaperHeight : root.height

        Item {
            id: gradedHost
            anchors.fill: parent
            layer.enabled: root.gradeShaderAllowed && img.status === Image.Ready && width > 0 && height > 0
            layer.smooth: true
            layer.effect: wallpaperGradeEffectComponent

            Item {
                id: mediaHost
                anchors.fill: parent
                transform: Scale {
                    origin.x: mediaHost.width / 2
                    origin.y: mediaHost.height / 2
                    xScale: (root.flipH ? -1 : 1) * root.extraScale
                    yScale: (root.flipV ? -1 : 1) * root.extraScale
                }

                Image {
                    id: img
                    anchors.fill: parent
                    source: root.effectiveSource
                    fillMode: root.effectiveFillMode === "fit" ? Image.PreserveAspectFit
                        : root.effectiveFillMode === "tile" ? Image.Tile
                        : root.effectiveFillMode === "center" ? Image.Pad
                        : Image.PreserveAspectCrop
                    horizontalAlignment: root.effectiveFillMode === "tile" ? Image.AlignLeft : Image.AlignHCenter
                    verticalAlignment: root.effectiveFillMode === "tile" ? Image.AlignTop : Image.AlignVCenter
                    asynchronous: root.asynchronous
                    cache: root.cache
                    smooth: root.smooth
                    mipmap: root.mipmap
                    sourceSize: root.effectiveFillMode === "tile"
                        ? root.tileSourceSize
                        : (root.effectiveFillMode === "center"
                            ? Qt.size(0, 0)
                            : root.sourceSize)
                }
            }
        }
    }
}
