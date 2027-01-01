pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Window
import Quickshell
import qs.modules.common
import qs.modules.common.functions
import qs.services
import "root:modules/common/functions/md5.js" as MD5

// Renders the Overview/Hot-Corners-synced backdrop surround outside the shrunk
// Desktop Stage and smooth-unions (`fuse`) the outer Desktop Stage Abyss bezel
// with the external Customization Control Dock below it using AbyssStyle settings.
Item {
    id: root

    property var card: ({
        p: 0,
        x: 0,
        y: 0,
        width: width,
        height: height,
        cornerRadius: 0,
        bezel: 0,
        dockRadius: 34,
        dockX: 0,
        dockY: height,
        dockWidth: 0,
        dockHeight: 0
    })

    property bool warmBackdrop: false
    property vector4d dockSlideOffsets: Qt.vector4d(0, 0, 0, 0)
    readonly property real progress: Math.max(0, Math.min(1, Number(root.card?.p ?? 0)))
    visible: root.progress > 0.001

    readonly property var screenObj: root.QsWindow.window?.screen ?? null
    readonly property string monitorName: WallpaperListener.getMonitorName(root.screenObj)
    readonly property var iiBackdrop: Config.options?.background?.backdrop ?? ({})

    readonly property bool useAuroraStyle: (root.iiBackdrop.useAuroraStyle ?? false) === true
    readonly property real auroraOverlayOpacity: Math.max(0, Math.min(1, Number(root.iiBackdrop.auroraOverlayOpacity ?? 0.38)))
    readonly property real backdropBlurRadius: root.useAuroraStyle
        ? (Appearance.effectsEnabled ? 64 : 0)
        : (Appearance.effectsEnabled ? Math.max(0, Math.min(100, Number(root.iiBackdrop.blurRadius ?? 32))) : 0)
    readonly property real backdropDim: root.useAuroraStyle
        ? 0
        : (Math.max(0, Math.min(100, Number(root.iiBackdrop.dim ?? 35))) / 100.0)
    readonly property real backdropSaturation: root.useAuroraStyle
        ? (Appearance.angelEverywhere ? Appearance.angel.blurSaturation : (Appearance.effectsEnabled ? 0.2 : 0))
        : Math.max(-1, Math.min(1, Number(root.iiBackdrop.saturation ?? 0)))
    readonly property real backdropContrast: root.useAuroraStyle
        ? 0
        : Math.max(-1, Math.min(1, Number(root.iiBackdrop.contrast ?? 0)))
    readonly property bool vignetteEnabled: (root.iiBackdrop.vignetteEnabled ?? false) === true
    readonly property real vignetteIntensity: Math.max(0, Math.min(1, Number(root.iiBackdrop.vignetteIntensity ?? 0.5)))
    readonly property real vignetteRadius: Math.max(0, Math.min(0.99, Number(root.iiBackdrop.vignetteRadius ?? 0.7)))
    readonly property bool fitWallpaper: (root.iiBackdrop.fillMode ?? "fill") === "fit"

    function _pathToSafeImageUrl(rawPath: string): string {
        const clean = FileUtils.trimFileProtocol(String(rawPath ?? ""));
        if (!clean)
            return "";
        if (Wallpapers.isVideoFile(clean)) {
            void Wallpapers.videoFirstFrames;
            const ff = Wallpapers.getVideoFirstFramePath(clean);
            if (ff) {
                const cleanFf = FileUtils.trimFileProtocol(ff);
                return "file://" + cleanFf.split("/").map(seg => encodeURIComponent(seg)).join("/") + "?ff=1";
            }
            const expected = Wallpapers._videoThumbDir + "/" + MD5.hash(clean) + ".jpg";
            Wallpapers.ensureVideoFirstFrame(clean);
            return "file://" + expected.split("/").map(seg => encodeURIComponent(seg)).join("/") + "?ff=0";
        }
        // When the outer Edit Stage surround is blurred, decoding an existing
        // 128px/256px Freedesktop thumbnail is visually identical and avoids a
        // multi-MB parallel full-res decode competing with WallpaperCrossfader.
        if (root.backdropBlurRadius >= 8) {
            const sizes = root.backdropBlurRadius > 20 ? ["normal", "large"] : ["large", "normal"];
            for (let i = 0; i < sizes.length; ++i) {
                const thumb = Wallpapers.getExpectedThumbnailPath(clean, sizes[i]);
                if (thumb && Wallpapers.hasKnownThumbnail(thumb))
                    return "file://" + thumb.split("/").map(seg => encodeURIComponent(seg)).join("/");
            }
        }
        return "file://" + clean.split("/").map(seg => encodeURIComponent(seg)).join("/");
    }

    readonly property string logicalWallpaperPath: {
        if (!root.visible && !root.warmBackdrop)
            return "";
        if (Wallpapers.internalPreviewActive && Wallpapers.internalPreviewPath.length > 0
                && (Wallpapers.internalPreviewMonitor.length === 0 || Wallpapers.internalPreviewMonitor === root.monitorName)) {
            return FileUtils.trimFileProtocol(String(Wallpapers.internalPreviewPath));
        }
        if (!(root.iiBackdrop.useMainWallpaper ?? true)) {
            if (WallpaperListener.multiMonitorEnabled && root.monitorName.length > 0) {
                const monData = WallpaperListener.effectivePerMonitor[root.monitorName] ?? null;
                if (monData && monData.backdropPath)
                    return FileUtils.trimFileProtocol(String(monData.backdropPath));
            }
            const globalBd = String(root.iiBackdrop.wallpaperPath ?? "");
            if (globalBd.length > 0)
                return FileUtils.trimFileProtocol(globalBd);
        }
        return FileUtils.trimFileProtocol(String(WallpaperListener.wallpaperPathForScreen(root.screenObj) ?? ""));
    }

    readonly property bool useMainWallpaper: (root.iiBackdrop.useMainWallpaper ?? true) === true
    readonly property var effectiveOverrides: root.useMainWallpaper
        ? WallpaperOverrides.resolvedFor(root.logicalWallpaperPath)
        : null
    readonly property bool hasActiveGrading: root.useMainWallpaper
        && WallpaperOverrides.hasActiveGrading(root.effectiveOverrides)
    readonly property var gradingOpts: root.effectiveOverrides?.grading ?? ({})
    readonly property bool gradeShaderBackendAllowed: Quickshell.env("QT_QUICK_BACKEND") !== "software"
        && root.GraphicsInfo.api !== GraphicsInfo.Software
        && root.GraphicsInfo.api !== GraphicsInfo.Null
    readonly property bool gradeShaderAllowed: root.hasActiveGrading && root.gradeShaderBackendAllowed

    readonly property string wallpaperUrl: {
        const lp = root.logicalWallpaperPath;
        if (!lp)
            return "";
        return root._pathToSafeImageUrl(lp);
    }
    readonly property int decodeWidth: root.backdropBlurRadius > 20 ? 320 : (root.backdropBlurRadius >= 8 ? 480 : 960)
    readonly property int decodeHeight: root.backdropBlurRadius > 20 ? 180 : (root.backdropBlurRadius >= 8 ? 270 : 540)

    property int _activeSlot: 0
    property string _displayedUrl: ""
    property string _pendingUrl: ""
    property string _slot0LogicalPath: ""
    property string _slot1LogicalPath: ""
    property real _wallMix: 0

    readonly property var activeWallpaperImage: root._activeSlot === 0 ? wallpaperImage0 : wallpaperImage1
    readonly property var nextWallpaperImage: root._activeSlot === 0 ? wallpaperImage1 : wallpaperImage0
    readonly property bool wallpaperReady: activeWallpaperImage.status === Image.Ready
    readonly property bool nextWallpaperReady: nextWallpaperImage.status === Image.Ready
    readonly property bool transitionsEnabled: Appearance.animationsEnabled
        && (Config.options?.background?.transition?.enable ?? true)
        && String(Config.options?.background?.transition?.type ?? "alisMelt") !== "none"
    readonly property var _configuredBezier: Config.options?.background?.transition?.bezier ?? [0.54, 0.0, 0.34, 0.99]
    readonly property list<real> _transitionBezierCurve: [
        Number(_configuredBezier?.[0] ?? 0.54) || 0,
        Number(_configuredBezier?.[1] ?? 0.0) || 0,
        Number(_configuredBezier?.[2] ?? 0.34) || 0,
        Number(_configuredBezier?.[3] ?? 0.99) || 0,
        1, 1
    ]
    property int _transMode: 0
    property real _transOriginX: 0.5
    property real _transOriginY: 0.5
    property real _transAngleRad: 0.0
    property int _transDurationMs: Appearance.calcEffectiveDuration(
        Config.options?.background?.transition?.duration ?? 800
    )

    function _modeNumberForType(rawType: string, targetPath: string): int {
        const t = String(rawType ?? "alisMelt");
        if (t === "wallfx")
            return Wallpapers.isFavourite(targetPath) ? 6 : 1;
        if (t === "alisMelt" || t === "inirMelt" || t === "shaderRandom")
            return 1;
        if (t === "grow" || t === "center" || t === "any")
            return 2;
        if (t === "outer")
            return 3;
        if (t === "wave")
            return 4;
        if (t === "wipe" || t === "slide" || t === "push"
                || t === "left" || t === "right" || t === "top" || t === "bottom")
            return 5;
        return 0;
    }

    function _angleForDirection(dir: string): real {
        switch (String(dir ?? "right")) {
        case "left": return Math.PI;
        case "top": return Math.PI * 0.5;
        case "bottom": return Math.PI * 1.5;
        default: return 0.0;
        }
    }

    function _syncActiveTransitionParams(targetUrl: string): void {
        const cleanPath = FileUtils.trimFileProtocol(String(targetUrl ?? ""));
        const previewOriginPath = Wallpapers.internalPreviewActive
            ? FileUtils.trimFileProtocol(String(Wallpapers.internalPreviewPath ?? ""))
            : "";
        const matchPath = previewOriginPath.length > 0 ? previewOriginPath : cleanPath;
        const meta = Wallpapers.activeTransitionMeta;
        const baseDur = Appearance.calcEffectiveDuration(
            Config.options?.background?.transition?.duration ?? 800
        );
        if ((typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
                && Boolean(AbyssRenderPolicy.wallpaperFadeOnly ?? AbyssRenderPolicy.powerSaver ?? false)) {
            root._transMode = 0;
            root._transOriginX = 0.5;
            root._transOriginY = 0.5;
            root._transAngleRad = 0.0;
            root._transDurationMs = Math.min(280, Math.max(120, baseDur));
            return;
        }
        if (meta && (String(meta.source ?? "") === cleanPath || String(meta.source ?? "") === matchPath)
                && String(meta.type ?? "").length > 0) {
            root._transMode = root._modeNumberForType(meta.type, matchPath);
            root._transOriginX = Number.isFinite(Number(meta.originX)) ? Number(meta.originX) : 0.5;
            root._transOriginY = Number.isFinite(Number(meta.originY)) ? Number(meta.originY) : 0.5;
            root._transAngleRad = Number.isFinite(Number(meta.angleRad)) ? Number(meta.angleRad) : root._angleForDirection(meta.direction);
            root._transDurationMs = Math.max(120, Number(meta.durationMs) || baseDur);
            return;
        }
        let cfgType = String(Config.options?.background?.transition?.type ?? "alisMelt");
        if (cfgType === "random") {
            const pool = ["alisMelt", "wipe", "wave", "grow", "center", "outer", "any", "fade"];
            cfgType = pool[Math.floor(Math.random() * pool.length)];
        }
        const cfgDir = ["left", "right", "top", "bottom"].includes(cfgType)
            ? cfgType
            : String(Config.options?.background?.transition?.direction ?? "right");
        root._transMode = root._modeNumberForType(cfgType, cleanPath);
        if (cfgType === "any") {
            root._transOriginX = 0.15 + Math.random() * 0.7;
            root._transOriginY = 0.15 + Math.random() * 0.7;
        } else {
            root._transOriginX = 0.5;
            root._transOriginY = 0.5;
        }
        root._transAngleRad = root._angleForDirection(cfgDir);
        root._transDurationMs = root._transMode === 6
            ? Math.max(baseDur, Appearance.calcEffectiveDuration(1450))
            : baseDur;
    }

    function _cropForImage(imgItem, urlPath): vector4d {
        const lookupPath = WallpaperOverrides.canonicalPath(urlPath || root.logicalWallpaperPath);
        const ov = root.useMainWallpaper ? WallpaperOverrides.resolvedFor(lookupPath) : null;
        return WallpaperOverrides.cropRectFor(
            imgItem.implicitWidth, imgItem.implicitHeight,
            root.width, root.height, ov, root.fitWallpaper);
    }

    function _loadNextPending(): void {
        if (wallMixAnim.running || fastWallMixAnim.running)
            return;
        const target = String(root._pendingUrl ?? "");
        if (!target || target === root._displayedUrl) {
            root._pendingUrl = "";
            return;
        }
        if (root._displayedUrl === "" || !root.wallpaperReady) {
            const activeImg = root.activeWallpaperImage;
            if (root._activeSlot === 0)
                root._slot0LogicalPath = root.logicalWallpaperPath;
            else
                root._slot1LogicalPath = root.logicalWallpaperPath;
            if (String(activeImg.source) === target && activeImg.status === Image.Ready) {
                root._displayedUrl = target;
                root._pendingUrl = "";
                return;
            }
            activeImg.source = target;
            return;
        }
        const nextImg = root.nextWallpaperImage;
        if (root._activeSlot === 0)
            root._slot1LogicalPath = root.logicalWallpaperPath;
        else
            root._slot0LogicalPath = root.logicalWallpaperPath;
        if (String(nextImg.source) === target && nextImg.status === Image.Ready) {
            root._beginBackdropCrossfade();
            return;
        }
        nextImg.source = target;
    }

    function _beginBackdropCrossfade(): void {
        if (root.nextWallpaperImage.status !== Image.Ready)
            return;
        if (!root.transitionsEnabled || !root.visible) {
            root._finishBackdropCrossfade();
            return;
        }
        root._syncActiveTransitionParams(String(root.nextWallpaperImage.source));
        root._wallMix = 0;
        wallMixAnim.restart();
    }

    function _finishBackdropCrossfade(): void {
        wallMixAnim.stop();
        fastWallMixAnim.stop();
        const prevImg = root.activeWallpaperImage;
        const nextImg = root.nextWallpaperImage;
        if (nextImg.status === Image.Ready) {
            root._activeSlot = root._activeSlot === 0 ? 1 : 0;
            root._displayedUrl = String(nextImg.source);
        }
        root._wallMix = 0;
        if (root._pendingUrl === root._displayedUrl)
            root._pendingUrl = "";
        if (root._pendingUrl === "")
            prevImg.source = "";
        else
            Qt.callLater(root._loadNextPending);
    }

    onWallpaperUrlChanged: {
        const url = String(root.wallpaperUrl ?? "");
        if (!url) {
            wallMixAnim.stop();
            fastWallMixAnim.stop();
            root._wallMix = 0;
            root._displayedUrl = "";
            root._pendingUrl = "";
            wallpaperImage0.source = "";
            wallpaperImage1.source = "";
            root._activeSlot = 0;
            return;
        }
        root._pendingUrl = url;
        if (wallMixAnim.running && !fastWallMixAnim.running && url !== String(root.nextWallpaperImage.source)) {
            const remaining = Math.max(0.0, 1.0 - root._wallMix);
            if (remaining > 0.08) {
                wallMixAnim.stop();
                fastWallMixAnim.from = root._wallMix;
                fastWallMixAnim.duration = Math.max(55, Math.round(95 * remaining));
                fastWallMixAnim.restart();
            }
            return;
        }
        root._loadNextPending();
    }

    Component.onCompleted: {
        if (root.wallpaperUrl) {
            root._pendingUrl = String(root.wallpaperUrl);
            root._loadNextPending();
        }
    }

    NumberAnimation {
        id: wallMixAnim
        target: root
        property: "_wallMix"
        from: 0
        to: 1
        duration: Math.max(120, root._transDurationMs)
        easing.type: root._transMode === 6 ? Easing.Linear : Easing.BezierSpline
        easing.bezierCurve: root._transitionBezierCurve
        onFinished: root._finishBackdropCrossfade()
    }

    NumberAnimation {
        id: fastWallMixAnim
        target: root
        property: "_wallMix"
        to: 1
        duration: 95
        easing.type: Easing.OutCubic
        onFinished: root._finishBackdropCrossfade()
    }

    Image {
        id: wallpaperImage0
        visible: false
        asynchronous: true
        cache: false
        smooth: true
        sourceSize: Qt.size(root.decodeWidth, root.decodeHeight)
        onStatusChanged: {
            if (status === Image.Ready) {
                if (root._activeSlot === 0 && root._displayedUrl === "") {
                    root._displayedUrl = String(source);
                    if (root._pendingUrl === root._displayedUrl)
                        root._pendingUrl = "";
                    else if (root._pendingUrl !== "")
                        Qt.callLater(root._loadNextPending);
                } else if (root._activeSlot === 1 && String(source) === root._pendingUrl && !wallMixAnim.running && !fastWallMixAnim.running) {
                    Qt.callLater(root._beginBackdropCrossfade);
                }
            }
        }
    }

    Image {
        id: wallpaperImage1
        visible: false
        asynchronous: true
        cache: false
        smooth: true
        sourceSize: Qt.size(root.decodeWidth, root.decodeHeight)
        onStatusChanged: {
            if (status === Image.Ready) {
                if (root._activeSlot === 1 && root._displayedUrl === "") {
                    root._displayedUrl = String(source);
                    if (root._pendingUrl === root._displayedUrl)
                        root._pendingUrl = "";
                    else if (root._pendingUrl !== "")
                        Qt.callLater(root._loadNextPending);
                } else if (root._activeSlot === 0 && String(source) === root._pendingUrl && !wallMixAnim.running && !fastWallMixAnim.running) {
                    Qt.callLater(root._beginBackdropCrossfade);
                }
            }
        }
    }

    // Strict 0-FBO bypass when neutral; otherwise grade active/next slots in
    // Qt 6.12 0x0 visible:true offscreen hosts so ShaderEffect updates cleanly.
    Item {
        id: editStageGradedOffscreenHost
        width: 0
        height: 0
        clip: true
        enabled: false
        visible: stageActiveGradedLoader.wantsGrade || stageNextGradedLoader.wantsGrade

        Loader {
            id: stageActiveGradedLoader
            readonly property string slotPath: root._activeSlot === 0 ? root._slot0LogicalPath : root._slot1LogicalPath
            readonly property var slotOv: root.useMainWallpaper ? WallpaperOverrides.resolvedFor(slotPath || root.logicalWallpaperPath) : null
            readonly property var slotGr: slotOv?.grading ?? ({})
            readonly property bool wantsGrade: root.gradeShaderBackendAllowed && root.useMainWallpaper && root.wallpaperReady && WallpaperOverrides.hasActiveGrading(slotOv)
            active: wantsGrade
            asynchronous: false
            sourceComponent: Component {
                ShaderEffect {
                    width: Math.max(1, root.activeWallpaperImage.implicitWidth)
                    height: Math.max(1, root.activeWallpaperImage.implicitHeight)
                    visible: true
                    layer.enabled: true
                    layer.smooth: true
                    readonly property var _gr: WallpaperOverrides.resolvedGrading(stageActiveGradedLoader.slotGr)
                    property variant source: root.activeWallpaperImage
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

        Loader {
            id: stageNextGradedLoader
            readonly property string slotPath: root._activeSlot === 0 ? root._slot1LogicalPath : root._slot0LogicalPath
            readonly property var slotOv: root.useMainWallpaper ? WallpaperOverrides.resolvedFor(slotPath || root.logicalWallpaperPath) : null
            readonly property var slotGr: slotOv?.grading ?? ({})
            readonly property bool wantsGrade: root.gradeShaderBackendAllowed && root.useMainWallpaper && root.nextWallpaperReady && WallpaperOverrides.hasActiveGrading(slotOv)
            active: wantsGrade
            asynchronous: false
            sourceComponent: Component {
                ShaderEffect {
                    width: Math.max(1, root.nextWallpaperImage.implicitWidth)
                    height: Math.max(1, root.nextWallpaperImage.implicitHeight)
                    visible: true
                    layer.enabled: true
                    layer.smooth: true
                    readonly property var _gr: WallpaperOverrides.resolvedGrading(stageNextGradedLoader.slotGr)
                    property variant source: root.nextWallpaperImage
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

    Rectangle {
        id: emptyWallpaperTex
        width: 2
        height: 2
        visible: false
        color: "#0b0f16"
        layer.enabled: true
    }

    ShaderEffect {
        id: pass
        anchors.fill: parent
        fragmentShader: Qt.resolvedUrl("AbyssEditStageFrame.frag.qsb")
        layer.enabled: AbyssRenderPolicy.fadeOnlyAnimations
            && root.visible
            && root.opacity < 0.999
            && Quickshell.env("QT_QUICK_BACKEND") !== "software"
            && root.GraphicsInfo.api !== GraphicsInfo.Software
        layer.smooth: true

        readonly property vector4d viewport: Qt.vector4d(
            Math.max(1, root.width),
            Math.max(1, root.height),
            root.progress,
            root.wallpaperReady ? 1 : 0
        )

        readonly property vector4d stageRect: Qt.vector4d(
            Number(root.card?.x ?? 0),
            Number(root.card?.y ?? 0),
            Math.max(1, Number(root.card?.width ?? root.width)),
            Math.max(1, Number(root.card?.height ?? root.height))
        )

        readonly property vector4d dockRect: {
            const stageTop = Number(root.card?.y ?? 0);
            const stageBottom = stageTop + Number(root.card?.height ?? root.height);
            const bezel = Number(root.card?.bezel ?? 0);
            const dockW = Number(root.card?.dockWidth ?? 0);
            const dockH = Number(root.card?.dockHeight ?? 0);
            const dockY = Number(root.card?.dockY ?? (stageBottom + bezel)) + root.dockSlideOffsets.x;
            if (dockW <= 0 || dockH <= 0)
                return Qt.vector4d(0, 0, 0, 0);
            const bottomEdge = dockY + dockH;
            if (bottomEdge <= stageBottom)
                return Qt.vector4d(0, 0, 0, 0);
            const gap = Math.max(0, dockY - (stageBottom + bezel));
            const weld = Math.max(0, Math.min(1, 1 - gap / 28.0)) * root.progress;
            const overlap = (bezel + 32) * weld;
            const topEdge = Math.max(stageTop + 4, dockY - overlap);
            return Qt.vector4d(
                Number(root.card?.dockX ?? 0),
                topEdge,
                dockW,
                Math.max(0, bottomEdge - topEdge)
            );
        }

        readonly property vector4d topDockRect: {
            const stageTop = Number(root.card?.y ?? 0);
            const stageBottom = stageTop + Number(root.card?.height ?? root.height);
            const bezel = Number(root.card?.bezel ?? 0);
            const topW = Number(root.card?.topDockWidth ?? 0);
            const topH = Number(root.card?.topDockHeight ?? 0);
            const topP = Number(root.card?.topProgress ?? 0);
            const topY = Number(root.card?.topDockY ?? (-topH - 12)) + root.dockSlideOffsets.y;
            if (topW <= 0 || topH <= 0 || topP <= 0.001 || topY >= stageTop)
                return Qt.vector4d(0, 0, 0, 0);
            const gap = Math.max(0, (stageTop - bezel) - (topY + topH));
            const weld = Math.max(0, Math.min(1, 1 - gap / 28.0)) * Math.min(root.progress, topP);
            const overlap = (bezel + 32) * weld;
            const bottomEdge = Math.min(stageBottom - 4, topY + topH + overlap);
            return Qt.vector4d(
                Number(root.card?.topDockX ?? 0),
                topY,
                topW,
                Math.max(0, bottomEdge - topY)
            );
        }

        readonly property vector4d leftDockRect: {
            const stageLeft = Number(root.card?.x ?? 0);
            const stageRight = stageLeft + Number(root.card?.width ?? root.width);
            const bezel = Number(root.card?.bezel ?? 0);
            const leftW = Number(root.card?.leftDockWidth ?? 0);
            const leftH = Number(root.card?.leftDockHeight ?? 0);
            const leftP = Number(root.card?.leftProgress ?? 0);
            const leftX = Number(root.card?.leftDockX ?? (-leftW - 12)) + root.dockSlideOffsets.z;
            if (leftW <= 0 || leftH <= 0 || leftP <= 0.001 || leftX >= stageLeft)
                return Qt.vector4d(0, 0, 0, 0);
            const gap = Math.max(0, (stageLeft - bezel) - (leftX + leftW));
            const weld = Math.max(0, Math.min(1, 1 - gap / 28.0)) * Math.min(root.progress, leftP);
            const overlap = (bezel + 32) * weld;
            const rightEdge = Math.min(stageRight - 4, leftX + leftW + overlap);
            return Qt.vector4d(
                leftX,
                Number(root.card?.leftDockY ?? 0),
                Math.max(0, rightEdge - leftX),
                leftH
            );
        }

        readonly property vector4d rightDockRect: {
            const stageLeft = Number(root.card?.x ?? 0);
            const stageRight = stageLeft + Number(root.card?.width ?? root.width);
            const bezel = Number(root.card?.bezel ?? 0);
            const rightW = Number(root.card?.rightDockWidth ?? 0);
            const rightH = Number(root.card?.rightDockHeight ?? 0);
            const rightP = Number(root.card?.rightProgress ?? 0);
            const rightX = Number(root.card?.rightDockX ?? (root.width + 12)) + root.dockSlideOffsets.w;
            if (rightW <= 0 || rightH <= 0 || rightP <= 0.001)
                return Qt.vector4d(0, 0, 0, 0);
            const rightEdge = rightX + rightW;
            if (rightEdge <= stageRight)
                return Qt.vector4d(0, 0, 0, 0);
            const gap = Math.max(0, rightX - (stageRight + bezel));
            const weld = Math.max(0, Math.min(1, 1 - gap / 28.0)) * Math.min(root.progress, rightP);
            const overlap = (bezel + 32) * weld;
            const leftEdge = Math.max(stageLeft + 4, rightX - overlap);
            return Qt.vector4d(
                leftEdge,
                Number(root.card?.rightDockY ?? 0),
                Math.max(0, rightEdge - leftEdge),
                rightH
            );
        }

        readonly property vector4d shapeParams: Qt.vector4d(
            Number(root.card?.cornerRadius ?? 0),
            Number(root.card?.bezel ?? 0),
            Number(root.card?.dockRadius ?? AbyssStyle.perimeterRadius),
            AbyssStyle.connectionDepth * root.progress
        )

        // (highlightStrength, refractionStrength, backdropBlurTexels, dockBlurTexels)
        readonly property vector4d materialParams: Qt.vector4d(
            AbyssStyle.highlightStrength,
            AbyssStyle.refractionStrength,
            (root.backdropBlurRadius / 100.0) * 14.0,
            (AbyssStyle.contentBlurRadius / 24.0) * 9.0
        )

        // (dim 0..1, saturation -1..1, contrast -1..1, fitMode 0|1)
        readonly property vector4d backdropTone: Qt.vector4d(
            root.backdropDim,
            root.backdropSaturation,
            root.backdropContrast,
            root.fitWallpaper ? 1.0 : 0.0
        )

        // (vignetteIntensity, vignetteRadius, auroraOverlayAlpha, texWidth)
        readonly property vector4d backdropVignette: Qt.vector4d(
            root.vignetteEnabled ? root.vignetteIntensity : 0.0,
            root.vignetteRadius,
            root.useAuroraStyle ? (1.0 - root.auroraOverlayOpacity) : 0.0,
            Math.max(1, root.activeWallpaperImage.implicitWidth)
        )

        readonly property vector4d wallpaperCrop: root._cropForImage(root.activeWallpaperImage,
            root._activeSlot === 0 ? root._slot0LogicalPath : root._slot1LogicalPath)
        readonly property vector4d wallpaperNextCrop: root._cropForImage(root.nextWallpaperImage,
            root._activeSlot === 0 ? root._slot1LogicalPath : root._slot0LogicalPath)
        readonly property vector4d wallpaperTransition: Qt.vector4d(
            root._wallMix,
            root.nextWallpaperReady ? 1.0 : 0.0,
            Math.max(1, root.nextWallpaperImage.implicitWidth),
            root._transMode
        )
        readonly property vector4d transitionParams: Qt.vector4d(
            root._transOriginX,
            root._transOriginY,
            root._transAngleRad,
            root._wallMix * (Math.max(120, root._transDurationMs) / 1000.0)
        )

        readonly property var wallpaper: root.wallpaperReady
            ? ((stageActiveGradedLoader.wantsGrade && stageActiveGradedLoader.item) ? stageActiveGradedLoader.item : root.activeWallpaperImage)
            : emptyWallpaperTex
        readonly property var wallpaperNext: root.nextWallpaperReady
            ? ((stageNextGradedLoader.wantsGrade && stageNextGradedLoader.item) ? stageNextGradedLoader.item : root.nextWallpaperImage)
            : (root.wallpaperReady
                ? ((stageActiveGradedLoader.wantsGrade && stageActiveGradedLoader.item) ? stageActiveGradedLoader.item : root.activeWallpaperImage)
                : emptyWallpaperTex)
        readonly property color surface: Qt.alpha(AbyssStyle.surfaceDeep, AbyssStyle.surfaceOpacity)
        readonly property color dockSurface: Qt.alpha(AbyssStyle.surfaceDeep, AbyssStyle.contentOpacity)
        readonly property color raised: AbyssStyle.surfaceRaised
        readonly property color rim: AbyssStyle.specular
        readonly property color shadow: AbyssStyle.shadow
        readonly property color glow: AbyssStyle.glow
        readonly property color auroraBase: Appearance.colors.colLayer0Base

        onStatusChanged: {
            if (status === ShaderEffect.Error)
                console.error("[AbyssEditStageFrame]", log);
        }
    }
}
