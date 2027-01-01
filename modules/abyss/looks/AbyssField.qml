import QtQuick
import QtQuick.Window
import Quickshell
import qs.modules.common
import qs.modules.common.functions
import qs.services
import "AbyssGeometry.js" as Geometry

Item {
    id: root
    property string outputName: ""
    property real renderScale: 1
    readonly property real effectiveBlurRadius: AbyssStyle.edgeBlurPolicyAllowed ? AbyssStyle.blurRadius : 0
    readonly property real effectiveContentBlurRadius: AbyssStyle.panelBlurPolicyAllowed ? AbyssStyle.contentBlurRadius : 0
    readonly property bool _hasLowWallpaperBlur: (root.effectiveBlurRadius > 0 && root.effectiveBlurRadius < 12)
        || (root.effectiveContentBlurRadius > 0 && root.effectiveContentBlurRadius < 12)
    readonly property bool _heavyWallpaperBlur: AbyssStyle.refractionStrength <= 0
        && !root._hasLowWallpaperBlur
        && Math.max(root.effectiveBlurRadius, root.effectiveContentBlurRadius) >= 12
    readonly property int _wallpaperSourceMaxEdge: root._heavyWallpaperBlur ? 1600 : 4096
    readonly property bool wantsWallpaper: effectiveBlurRadius > 0 || effectiveContentBlurRadius > 0 || AbyssStyle.refractionStrength > 0
    // Reuse the stable wallpaper-backdrop resolver. It is output-aware and gives
    // Image a safe still URL for video wallpapers instead of dropping to gray.
    readonly property string wallpaperPathRaw: root.wantsWallpaper
        ? WallpaperListener.wallpaperPathForScreen(root.Window.window?.screen ?? null) : ""
    readonly property string wallpaperUrl: wantsWallpaper
        ? WallpaperListener.wallpaperUrlForScreen(root.Window.window?.screen ?? null) : ""
    readonly property string _logicalWallpaperPath: WallpaperOverrides.canonicalPath(root.wallpaperPathRaw)
        || WallpaperOverrides.canonicalPath(root.wallpaperUrl)
    readonly property string _dimLookupPath: WallpaperListener.isVideoPath(root.wallpaperPathRaw)
        ? WallpaperOverrides.canonicalPath(root.wallpaperUrl)
        : root._logicalWallpaperPath
    readonly property var _wallpaperNatDims: (root.wantsWallpaper && root._dimLookupPath.length > 0)
        ? Wallpapers.wallpaperDimensionsFor(root._dimLookupPath)
        : null
    readonly property size _wallpaperSourceSize: {
        const maxEdge = root._wallpaperSourceMaxEdge
        if (root.width <= 0 || root.height <= 0)
            return DisplayMetrics.clampTextureSize(root.width, root.height, root.renderScale, maxEdge)
        const dpr = Number(root.renderScale) > 0 ? Number(root.renderScale) : 1.0
        const nat = root._wallpaperNatDims
        const nw = Number(nat?.width ?? 0)
        const nh = Number(nat?.height ?? 0)
        if (nw > 0 && nh > 0) {
            const targetW = root.width * dpr
            const targetH = root.height * dpr
            const fillMode = String(root._wallpaperOverrides?.fillMode ?? "fill")
            const scale = (fillMode === "fit")
                ? Math.min(targetW / nw, targetH / nh)
                : Math.max(targetW / nw, targetH / nh)
            return DisplayMetrics.clampTextureSize(nw * scale, nh * scale, 1.0, maxEdge)
        }
        return DisplayMetrics.clampTextureSize(root.width, root.height, dpr, maxEdge)
    }
    on_DimLookupPathChanged: {
        if (root.wantsWallpaper && root._dimLookupPath.length > 0)
            Wallpapers.ensureWallpaperDimensions(root._dimLookupPath)
    }
    onWantsWallpaperChanged: {
        if (root.wantsWallpaper && root._dimLookupPath.length > 0)
            Wallpapers.ensureWallpaperDimensions(root._dimLookupPath)
    }
    readonly property var _wallpaperOverrides: WallpaperOverrides.resolvedFor(root._logicalWallpaperPath)
    readonly property bool _hasActiveGrading: WallpaperOverrides.hasActiveGrading(root._wallpaperOverrides)
    readonly property var _gradingOpts: root._wallpaperOverrides?.grading ?? ({})
    readonly property bool _gradeShaderAllowed: root._hasActiveGrading
        && root.wallpaperReady
        && Quickshell.env("QT_QUICK_BACKEND") !== "software"
        && root.GraphicsInfo.api !== GraphicsInfo.Software
        && root.GraphicsInfo.api !== GraphicsInfo.Null
    readonly property bool wallpaperReady: wallpaperImage.status === Image.Ready
    property var records: []
    // Opt in only from the owned full-screen perimeter; arbitrary callers retain
    // the full shader and its original observable reads.
    property bool boundInterior: false
    property var waveTexture: null
    property var waterLink: null
    property real bottomBridgeStrength: 0
    property real bottomBridgeCenterX: 0
    property real bottomBridgeHalfWidth: 0
    property var edgeInsets: ({left:8,top:8,right:8,bottom:8})
    property var roundZeroCorners: ({})
    // Configured Edge widths, not module-expanded paint insets, own 0px choices.
    // Default retains the geometry-only fixture contract.
    property var cornerWidthInsets: root.edgeInsets
    readonly property var physicalContactEdges: Geometry.physicalContactMask(
        root.cornerWidthInsets ?? root.edgeInsets,root.roundZeroCorners)
    readonly property int capacity: 40
    // Qt's QSB reflection cache can render a recreated effect while its new
    // manager still reports Uncompiled. Gate input on a presented frame and
    // supported backend instead; malformed packages still report Error.
    property bool framePresented: false
    readonly property bool ready: framePresented && GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Null && pass.status !== ShaderEffect.Error
    Window.onWindowChanged: root.framePresented = false
    Connections {
        target: root.Window.window
        enabled: !root.framePresented
        function onFrameSwapped(): void { root.framePresented = true }
    }
    readonly property string diagnostic: pass.log
    readonly property Component immersionComponent:Component {
        AbyssFieldImmersion {sourcePass:pass}
    }
    readonly property vector4d _zeroRect: Qt.vector4d(0,0,0,0)
    property int _prevRecordCount: 0
    property int activeRectCount: 0
    function _syncRecordUniforms(): void {
        const recs = root.records ?? []
        const defaultR = AbyssStyle.neckRadius
        // Pack only non-degenerate active rects contiguously at the front of rect0..rect39
        // so empty trailing slots hit the scalar fast-path immediately without altering order.
        const packedRects = []
        const packedRadii = []
        for (let i = 0; i < recs.length && packedRects.length < 40; ++i) {
            const rec = recs[i]
            const r = rec?.surface
            if (r && r.width > 0 && r.height > 0) {
                packedRects.push(Qt.vector4d(r.x, r.y, r.width, r.height))
                packedRadii.push(rec?.radius ?? defaultR)
            }
        }
        const n = packedRects.length
        const limit = Math.max(n, root._prevRecordCount)
        for (let i = 0; i < limit; ++i) {
            const v = i < n ? packedRects[i] : root._zeroRect
            const prop = "rect" + i
            if (pass[prop] !== v)
                pass[prop] = v
        }
        const groups = Math.ceil(limit / 4)
        for (let g = 0; g < groups; ++g) {
            const base = g * 4
            const r0 = base < n ? packedRadii[base] : defaultR
            const r1 = (base + 1) < n ? packedRadii[base + 1] : defaultR
            const r2 = (base + 2) < n ? packedRadii[base + 2] : defaultR
            const r3 = (base + 3) < n ? packedRadii[base + 3] : defaultR
            const rv = Qt.vector4d(r0, r1, r2, r3)
            const rprop = "radii" + g
            if (pass[rprop] !== rv)
                pass[rprop] = rv
        }
        root._prevRecordCount = n
        root.activeRectCount = n
    }
    onRecordsChanged: root._syncRecordUniforms()
    Connections {
        target: AbyssStyle
        function onNeckRadiusChanged(): void {
            root._prevRecordCount = 40
            root._syncRecordUniforms()
        }
    }
    Component.onCompleted: {
        root._prevRecordCount = 40
        root._syncRecordUniforms()
        if (root.wantsWallpaper && root._dimLookupPath.length > 0)
            Wallpapers.ensureWallpaperDimensions(root._dimLookupPath)
    }
    function packed(index) {
        const r = root.records[index]?.surface
        return r ? Qt.vector4d(r.x,r.y,r.width,r.height) : Qt.vector4d(0,0,0,0)
    }
    function packedRadii(group) {
        const first=group*4
        const radius=i=>root.records[i]?.radius ?? AbyssStyle.neckRadius
        return Qt.vector4d(radius(first),radius(first+1),radius(first+2),radius(first+3))
    }
    // Static texture provider; no offscreen pass or live screen capture.
    // cache: false stops QPixmapCache from pinning replaced 2K/4K wallpapers in RAM.
    Image {
        id: wallpaperImage
        visible: false
        asynchronous: true
        cache: false
        source: root.wallpaperUrl
        sourceSize: root._wallpaperSourceSize
        smooth: true
    }
    // Strict 0-FBO bypass when all grading params are neutral; otherwise wrap in
    // Qt 6.12 0x0 visible:true offscreen host so ShaderEffect texture always updates.
    Item {
        id: fieldGradedOffscreenHost
        width: 0
        height: 0
        clip: true
        enabled: false
        visible: root._gradeShaderAllowed
        Loader {
            id: fieldGradedLoader
            active: root._gradeShaderAllowed
            asynchronous: false
            sourceComponent: Component {
                ShaderEffect {
                    id: fieldGradedEffect
                    readonly property size _gradedTextureSize: DisplayMetrics.clampTextureSize(
                        wallpaperImage.implicitWidth || root.width,
                        wallpaperImage.implicitHeight || root.height,
                        1.0, 1280)
                    width: _gradedTextureSize.width
                    height: _gradedTextureSize.height
                    visible: true
                    layer.enabled: true
                    layer.smooth: true
                    readonly property var _gr: WallpaperOverrides.resolvedGrading(root._gradingOpts)
                    property variant source: wallpaperImage
                    property real brightness: _gr.brightness
                    property real contrast: _gr.contrast
                    property real saturation: _gr.saturation
                    property real hueRad: _gr.hue * Math.PI / 180.0
                    property real tintStrength: _gr.tintStrength
                    property real vignette: _gr.vignette
                    property color tintColor: Appearance.colors.colPrimary
                    fragmentShader: Qt.resolvedUrl("../../background/shaders/WallpaperGrade.frag.qsb")
                }
            }
        }
    }
    ShaderEffect {
        id: pass
        anchors.fill: parent
        vertexShader: Qt.resolvedUrl("AbyssField.vert.qsb")
        fragmentShader: Qt.resolvedUrl("AbyssField.frag.qsb")
        readonly property vector4d viewport: Qt.vector4d(root.width,root.height,0,0)
        readonly property vector4d renderRect:Qt.vector4d(0,0,root.width,root.height)
        readonly property real maskOnly:0
        readonly property real interiorEnabled: root.boundInterior && root.renderScale>=.5 ? 1 : 0
        readonly property var bodyTexture: (root._gradeShaderAllowed && fieldGradedLoader.item) ? fieldGradedLoader.item : wallpaperImage
        readonly property vector4d insets: Qt.vector4d(root.edgeInsets.left,root.edgeInsets.top,root.edgeInsets.right,root.edgeInsets.bottom)
        readonly property vector4d zeroCorners: {
            const flags=Geometry.zeroCornerMask(root.cornerWidthInsets ?? root.edgeInsets,root.roundZeroCorners)
            return Qt.vector4d(flags[0]?1:0,flags[1]?1:0,flags[2]?1:0,flags[3]?1:0)
        }
        readonly property vector4d contactEdges: {
            const flags=root.physicalContactEdges
            return Qt.vector4d(flags[0]?1:0,flags[1]?1:0,flags[2]?1:0,flags[3]?1:0)
        }
        readonly property vector4d material: Qt.vector4d(AbyssStyle.perimeterRadius,AbyssStyle.connectionDepth,AbyssStyle.neckRadius,AbyssStyle.highlightStrength)
        readonly property vector4d liquidContact: root.waterLink?.contact ?? Qt.vector4d(0,0,0,0)
        readonly property vector4d liquidContactNormal: root.waterLink?.contactNormal ?? Qt.vector4d(0,0,0,0)
        readonly property vector4d liquidRipple: root.waterLink?.ripple ?? Qt.vector4d(0,0,1,0)
        readonly property vector4d liquidRippleNormal: root.waterLink?.rippleNormal ?? Qt.vector4d(0,0,0,0)
        readonly property var wallpaper: (root._gradeShaderAllowed && fieldGradedLoader.item) ? fieldGradedLoader.item : wallpaperImage
        readonly property var waveSamples: root.waveTexture
        readonly property vector4d waveMaterial: Qt.vector4d(root.waveTexture?.width ?? 0,
            root.waveTexture?.activeProfile ? 1 : 0,Appearance.effectsEnabled ? 1 : 0,
            root.boundInterior ? (root.waveTexture?.activePeakHeight ?? root.waveTexture?.encodedHeightCeiling ?? 0) : 0)
        readonly property vector4d effects: Qt.vector4d(root.effectiveBlurRadius,AbyssStyle.refractionStrength,root.wallpaperReady ? 1 : 0,Math.max(0,Math.min(1,root.bottomBridgeStrength)))
        readonly property vector4d contentMaterial: Qt.vector4d(AbyssStyle.contentOpacity,root.effectiveContentBlurRadius,root.bottomBridgeCenterX,Math.max(0,root.bottomBridgeHalfWidth))
        readonly property vector4d wallpaperCrop: WallpaperOverrides.cropRectFor(
            wallpaperImage.implicitWidth, wallpaperImage.implicitHeight,
            root.width, root.height, root._wallpaperOverrides, false)
        readonly property color surface: AbyssStyle.surface
        readonly property color raised: AbyssStyle.surfaceRaised
        readonly property color rim: AbyssStyle.specular
        readonly property color shadow: AbyssStyle.shadow
        readonly property color glow: AbyssStyle.glow
        property vector4d radii0: Qt.vector4d(29,29,29,29)
        property vector4d radii1: Qt.vector4d(29,29,29,29)
        property vector4d radii2: Qt.vector4d(29,29,29,29)
        property vector4d radii3: Qt.vector4d(29,29,29,29)
        property vector4d radii4: Qt.vector4d(29,29,29,29)
        property vector4d radii5: Qt.vector4d(29,29,29,29)
        property vector4d radii6: Qt.vector4d(29,29,29,29)
        property vector4d radii7: Qt.vector4d(29,29,29,29)
        property vector4d radii8: Qt.vector4d(29,29,29,29)
        property vector4d radii9: Qt.vector4d(29,29,29,29)
        property vector4d rect0: Qt.vector4d(0,0,0,0)
        property vector4d rect1: Qt.vector4d(0,0,0,0)
        property vector4d rect2: Qt.vector4d(0,0,0,0)
        property vector4d rect3: Qt.vector4d(0,0,0,0)
        property vector4d rect4: Qt.vector4d(0,0,0,0)
        property vector4d rect5: Qt.vector4d(0,0,0,0)
        property vector4d rect6: Qt.vector4d(0,0,0,0)
        property vector4d rect7: Qt.vector4d(0,0,0,0)
        property vector4d rect8: Qt.vector4d(0,0,0,0)
        property vector4d rect9: Qt.vector4d(0,0,0,0)
        property vector4d rect10: Qt.vector4d(0,0,0,0)
        property vector4d rect11: Qt.vector4d(0,0,0,0)
        property vector4d rect12: Qt.vector4d(0,0,0,0)
        property vector4d rect13: Qt.vector4d(0,0,0,0)
        property vector4d rect14: Qt.vector4d(0,0,0,0)
        property vector4d rect15: Qt.vector4d(0,0,0,0)
        property vector4d rect16: Qt.vector4d(0,0,0,0)
        property vector4d rect17: Qt.vector4d(0,0,0,0)
        property vector4d rect18: Qt.vector4d(0,0,0,0)
        property vector4d rect19: Qt.vector4d(0,0,0,0)
        property vector4d rect20: Qt.vector4d(0,0,0,0)
        property vector4d rect21: Qt.vector4d(0,0,0,0)
        property vector4d rect22: Qt.vector4d(0,0,0,0)
        property vector4d rect23: Qt.vector4d(0,0,0,0)
        property vector4d rect24: Qt.vector4d(0,0,0,0)
        property vector4d rect25: Qt.vector4d(0,0,0,0)
        property vector4d rect26: Qt.vector4d(0,0,0,0)
        property vector4d rect27: Qt.vector4d(0,0,0,0)
        property vector4d rect28: Qt.vector4d(0,0,0,0)
        property vector4d rect29: Qt.vector4d(0,0,0,0)
        property vector4d rect30: Qt.vector4d(0,0,0,0)
        property vector4d rect31: Qt.vector4d(0,0,0,0)
        property vector4d rect32: Qt.vector4d(0,0,0,0)
        property vector4d rect33: Qt.vector4d(0,0,0,0)
        property vector4d rect34: Qt.vector4d(0,0,0,0)
        property vector4d rect35: Qt.vector4d(0,0,0,0)
        property vector4d rect36: Qt.vector4d(0,0,0,0)
        property vector4d rect37: Qt.vector4d(0,0,0,0)
        property vector4d rect38: Qt.vector4d(0,0,0,0)
        property vector4d rect39: Qt.vector4d(0,0,0,0)
        onStatusChanged: if (status === ShaderEffect.Error) console.error("[AbyssField]", log)
    }
}
