pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.bar as Shared
import qs.modules.bar.weather
import qs.modules.abyss.looks
import qs.modules.abyss.content
import qs.modules.screenCorners
import qs.modules.notificationCenter

// Mature feature controls, with popup ownership discovered from this ancestor.
Item {
    id: root
    required property string kind
    required property string outputName
    property var liquidController: null
    property string attachedEdge: "top"
    property string popupJoinedEdge: ""
    property bool vertical: false
    property bool compact: false
    property bool editing: (GlobalStates.abyssEditing
            && (GlobalStates.abyssEditorTargetOutput === "" || GlobalStates.abyssEditorTargetOutput === root.outputName))
        || (GlobalStates.desktopEditMode
            && (GlobalStates.desktopEditTargetOutput === "" || GlobalStates.desktopEditTargetOutput === root.outputName))
        || GlobalStates.widgetEditMode
    property bool edgebarBlocked: false
    // Presentation-only: false retains the hover target and user data.
    property bool showIcon: true
    signal notesEditorFocusChanged(string outputName, bool focused)
    property real contentScale: 1
    property int moduleRotation: -1
    property bool cornerWrap: false
    property string wrapCorner: "topLeft"
    property real cornerSlide: 0.5
    property real wrapThickness: 32 * Appearance.fontSizeScale
    property real wrapArcRadius: 22
    property real wrapInsetX: 0
    property real wrapInsetY: 0
    property string cavaStyle: "bars"
    property var moduleSettings: null
    property string placementId: ""
    property var onCommitDockPinnedApps: null
    property var dockMenuAnchorRoot: null
    readonly property bool dockRequestShow: root.kind === "dock" && Boolean(feature?.requestDockShow)
    property bool detached: false
    property real detachMorph: root.detached ? 1 : 0
    readonly property bool _detachedLayoutActive: root.detached || root.detachMorph > 0.005
    property var liquidBridge: null
    property var liquidBridges: []
    property bool joinedInIsland: false
    property bool joinedIslandCornerWrap: false
    property bool joinedIslandMixedReveal: false
    property rect joinedIslandRect: Qt.rect(0, 0, 0, 0)
    property rect joinedIslandHorizontalRect: Qt.rect(0, 0, 0, 0)
    property rect joinedIslandVerticalRect: Qt.rect(0, 0, 0, 0)
    readonly property bool _mixedIslandClipActive: root.detached
        && root.joinedInIsland
        && root.joinedIslandMixedReveal
        && root.islandRevealProgress < 0.999
        && root.joinedIslandRect.width > 0
        && root.joinedIslandRect.height > 0
    readonly property real _mixedIslandCoverFraction: {
        if (!root._mixedIslandClipActive)
            return 1.0
        if (root.cornerWrap) {
            if (root.width <= 0.5 || root.height <= 0.5)
                return 0
            const left = Math.max(root.x, root.joinedIslandRect.x)
            const right = Math.min(root.x + root.width, root.joinedIslandRect.x + root.joinedIslandRect.width)
            const top = Math.max(root.y, root.joinedIslandRect.y)
            const bot = Math.min(root.y + root.height, root.joinedIslandRect.y + root.joinedIslandRect.height)
            const ow = Math.max(0, right - left)
            const oh = Math.max(0, bot - top)
            return Math.max(0, Math.min(1, Math.sqrt((ow * oh) / (root.width * root.height))))
        }
        if (root.vertical) {
            if (root.height <= 0.5)
                return 0
            const top = Math.max(root.y, root.joinedIslandRect.y)
            const bot = Math.min(root.y + root.height, root.joinedIslandRect.y + root.joinedIslandRect.height)
            return Math.max(0, Math.min(1, (bot - top) / root.height))
        }
        if (root.width <= 0.5)
            return 0
        const left = Math.max(root.x, root.joinedIslandRect.x)
        const right = Math.min(root.x + root.width, root.joinedIslandRect.x + root.joinedIslandRect.width)
        return Math.max(0, Math.min(1, (right - left) / root.width))
    }
    property string detachedShape: "pill"
    property real innerSpan: 0
    property real innerCross: 0
    property real padStart: -1
    property real padEnd: -1
    property real soloPadStart: 0
    property real soloPadEnd: 0
    readonly property bool _soloPadActive: root._detachedLayoutActive && !root.joinedInIsland && !root.cornerWrap && (root.soloPadStart > 0 || root.soloPadEnd > 0)
    readonly property real _soloX: (root._soloPadActive && !root.vertical) ? -root.soloPadStart : 0
    readonly property real _soloY: (root._soloPadActive && root.vertical) ? -root.soloPadStart : 0
    readonly property real _soloW: root.width + ((root._soloPadActive && !root.vertical) ? (root.soloPadStart + root.soloPadEnd) : 0)
    readonly property real _soloH: root.height + ((root._soloPadActive && root.vertical) ? (root.soloPadStart + root.soloPadEnd) : 0)
    property real autoHideSlideX: 0
    property real autoHideSlideY: 0
    property real autoHideRevealProgress: 1
    property real islandRevealProgress: 1
    property bool islandRevealTargetOpen: true
    property bool islandCanAnimateReveal: false
    readonly property real islandLinearProgress: {
        const c = Math.max(0, Math.min(1, root.islandRevealProgress))
        if (c <= 0)
            return 0
        if (c >= 1)
            return 1
        return c < 0.5
            ? Math.pow(c * 0.25, 1.0 / 3.0)
            : 1.0 - Math.pow((1.0 - c) * 0.25, 1.0 / 3.0)
    }
    readonly property bool _fadeOnlyPowerProfile: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
        ? Boolean(AbyssRenderPolicy.fadeOnlyAnimations ?? AbyssRenderPolicy.powerSaver ?? false)
        : false
    readonly property bool _islandLiquidAllowed: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
        ? (AbyssRenderPolicy.islandLiquidMorphAllowed !== undefined
            ? Boolean(AbyssRenderPolicy.islandLiquidMorphAllowed)
            : !Boolean(AbyssRenderPolicy.powerSaver))
        : true
    property bool suppressLiquidMorph: false
    property bool _liquidSuppressedForCycle: root.suppressLiquidMorph
    readonly property bool _islandProgressInFlight: root.islandLinearProgress > 0.005
        && root.islandLinearProgress < 0.995
    onSuppressLiquidMorphChanged: {
        if (root.suppressLiquidMorph)
            root._liquidSuppressedForCycle = true
        else if (!root._islandProgressInFlight)
            root._liquidSuppressedForCycle = false
    }
    on_IslandProgressInFlightChanged: {
        if (!root._islandProgressInFlight && !root.suppressLiquidMorph)
            root._liquidSuppressedForCycle = false
    }
    readonly property bool islandLiquidEnvSupported: root.detached
        && !root.suppressLiquidMorph
        && !root._liquidSuppressedForCycle
        && !root.joinedInIsland
        && root._islandLiquidAllowed
        && Appearance.animationsEnabled
        && AbyssStyle.motionEnabled
        && Appearance.effectsEnabled
        && !Boolean(Appearance.gameModeMinimal)
        && Quickshell.env("QT_QUICK_BACKEND") !== "software"
        && GraphicsInfo.api !== GraphicsInfo.Software
        && GraphicsInfo.api !== GraphicsInfo.Null
    readonly property bool islandLiquidActive: root.islandLiquidEnvSupported
        && Boolean(islandLiquidLoader.item?.shaderReady)
        && root.width > 0 && root.height > 0
        && root.islandLinearProgress > 0.005
        && root.islandLinearProgress < 0.995
    readonly property bool _useSharedIslandLiquidBackdrop: root.liquidController !== null
        && Boolean(root.liquidController.sharedFrostedBackdropReady)
        && root.liquidController.sharedFrostedBackdropTex !== null
        && root.liquidController.sharedFrostedWallpaperUrl === detachedPillBg.wallpaperUrl
        && Math.abs(Number(root.liquidController.sharedFrostedBlurAmount ?? -1) - detachedPillBg.backdropBlurAmount) < 0.001
    property bool audioWakeProbe: false
    property bool autoHideEnabled: false
    property bool retainEditPreview: false
    readonly property bool cavaAudioSignalActive: root.kind === "cava"
        ? (root.cornerWrap
            ? Boolean(cornerWrapLoader.item?.cavaAudioSignalActive)
            : Boolean(feature?.audioSignalActive))
        : false
    readonly property bool conditionalLiveActive: root.kind === "timer"
        ? (root.cornerWrap
            ? Boolean(cornerWrapLoader.item?.conditionalLiveActive)
            : Boolean(feature?.anyActive || feature?.pinnedToBar || feature?.alwaysShow || feature?._popupActiveHold))
        : (root.kind === "shellUpdate"
            ? (root.cornerWrap
                ? Boolean(cornerWrapLoader.item?.conditionalLiveActive)
                : Boolean(feature?.liveContentAvailable || feature?.showAlwaysIdle))
            : true)
    transform: Translate {
        x: root.autoHideSlideX
        y: root.autoHideSlideY
    }
    readonly property int effectiveRotation: moduleRotation >= 0
        ? ((Math.round(moduleRotation / 90) * 90) % 360 + 360) % 360
        : (attachedEdge === "left" ? 270 : attachedEdge === "right" ? 90 : 0)
    // Physical orientation never chooses another feature implementation.
    // Keep the horizontal design/controls resident and rotate that one item.
    readonly property bool contentVertical: effectiveRotation === 90 || effectiveRotation === 270
    readonly property real contentRotation: effectiveRotation === 270 ? -90 : effectiveRotation
    readonly property var feature: content.item
    property var companionPopup: null
    function registerCompanionPopup(popup): void {
        if (!companionPopup) companionPopup = popup
    }
    function unregisterCompanionPopup(popup): void {
        if (companionPopup === popup) companionPopup = null
    }
    readonly property bool contentAvailable: {
        if (root.cornerWrap)
            return cornerWrapLoader.item ? (cornerWrapLoader.item.contentAvailable ?? true)
                : (root.editing || root.retainEditPreview || !root.autoHideEnabled || (root.kind !== "timer" && root.kind !== "shellUpdate"))
        const item = feature
        if (!item) return root.editing || root.retainEditPreview || !root.autoHideEnabled || (root.kind !== "timer" && root.kind !== "shellUpdate")
        if (root.kind === "timer" || root.kind === "shellUpdate")
            return Boolean(item.contentAvailable)
        return true
    }
    readonly property real naturalSpan: {
        const item = feature
        if (!item) return 0
        // Timer/Update are conditional indicators. Their old implicitWidth
        // animation must never reserve an empty Edge slot after they hide.
        if ((kind === "timer" || kind === "shellUpdate") && !item.contentAvailable)
            return 0
        if (kind === "activeWindow") return Math.min(item.maxContentWidth ?? 220,
                Math.max(item.verticalContent ? 28 : 60, item.contentImplicitWidth))
        if (kind === "dock") return Math.max(40, item.desiredSpan ?? item.implicitWidth ?? 40)
        return item.implicitWidth
    }
    readonly property real cornerNaturalSpan: root.cornerWrap ? Number(cornerWrapLoader.item?.naturalCornerSpan ?? 0) : 0
    readonly property bool hovered: hoverTracker.hovered
    signal interaction(real strength)
    signal request(string kind)
    signal hoverRequest(string kind)
    signal hoverState(string kind, bool hovered)
    function containsPointerPoint(px: real, py: real): bool {
        const minX = root._soloX
        const minY = root._soloY
        if (width <= 0 || height <= 0 || px < minX || py < minY || px > minX + root._soloW || py > minY + root._soloH)
            return false
        if (!root.cornerWrap)
            return true
        if (cornerWrapLoader.item)
            return cornerWrapLoader.item.containsArmPoint(px, py)
        const strip = Math.max(24, root.wrapThickness) + 3
        const mirrorX = root.wrapCorner === "topRight" || root.wrapCorner === "bottomRight"
        const mirrorY = root.wrapCorner === "bottomLeft" || root.wrapCorner === "bottomRight"
        const inHorizontalArm = mirrorY ? (py >= height - strip) : (py <= strip)
        const inVerticalArm = mirrorX ? (px >= width - strip) : (px <= strip)
        return inHorizontalArm || inVerticalArm
    }
    containmentMask: QtObject {
        function contains(point: point): bool {
            return root.containsPointerPoint(point.x, point.y)
        }
    }
    HoverHandler {
        id: hoverTracker
        onHoveredChanged: if (!root.detached) root.interaction(hovered ? .35 : -.15)
    }
    PointHandler { acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton; onActiveChanged: if (!root.detached) root.interaction(active ? 1 : -.3) }

    Item {
        id: islandClipHost
        x: root._mixedIslandClipActive
            ? Math.max(0, Math.min(root.width, root.joinedIslandRect.x - root.x))
            : 0
        y: root._mixedIslandClipActive
            ? Math.max(0, Math.min(root.height, root.joinedIslandRect.y - root.y))
            : 0
        width: root._mixedIslandClipActive
            ? Math.max(0, Math.min(root.width, root.joinedIslandRect.x + root.joinedIslandRect.width - root.x) - x)
            : root.width
        height: root._mixedIslandClipActive
            ? Math.max(0, Math.min(root.height, root.joinedIslandRect.y + root.joinedIslandRect.height - root.y) - y)
            : root.height
        clip: root._mixedIslandClipActive

        Item {
            id: islandVisualContent
            x: root._mixedIslandClipActive ? -islandClipHost.x : root._soloX
            y: root._mixedIslandClipActive ? -islandClipHost.y : root._soloY
            width: root._mixedIslandClipActive ? root.width : root._soloW
            height: root._mixedIslandClipActive ? root.height : root._soloH
            readonly property real _mixedIslandOpacity: {
                const cov = Math.max(0, Math.min(1, (root._mixedIslandCoverFraction - 0.06) / 0.86))
                const smoothCov = cov * cov * (3 - 2 * cov)
                const progGate = Math.max(0, Math.min(1, root.islandRevealProgress / 0.12))
                return smoothCov * progGate
            }
            opacity: (root.detached && !root.joinedInIsland)
                ? (root.islandLiquidActive ? 1.0 : root.islandRevealProgress)
                : ((root.detached && root.joinedInIsland)
                    ? (root.islandRevealProgress >= 0.995
                        ? 1.0
                        : (root._mixedIslandClipActive
                            ? islandVisualContent._mixedIslandOpacity
                            : Math.max(0, Math.min(1, (root.islandRevealProgress - 0.30) / 0.70))))
                    : (root._fadeOnlyPowerProfile ? Math.max(0, Math.min(1, root.autoHideRevealProgress)) : 1.0))
            scale: (root.detached && !root.joinedInIsland && !root.islandLiquidActive && !root._fadeOnlyPowerProfile && root.islandRevealProgress < 0.999)
                ? (0.86 + 0.14 * root.islandRevealProgress)
                : 1.0

        // Detached floating island surface (circle, linear pill, or curved L-bend).
        // Lives strictly outside AbyssField localSurfaces so it never melts back into the screen edge.
        AbyssDetachedIslandSurface {
            id: detachedPillBg
            anchors.fill: parent
            active: root._detachedLayoutActive && !root.joinedInIsland && root.contentAvailable
            shape: root.cornerWrap ? "cornerWrap" : root.detachedShape
            wrapCorner: root.wrapCorner
            wrapThickness: root.wrapThickness
            wrapArcRadius: root.wrapArcRadius
            hovered: root.hovered
            revealProgress: root.autoHideRevealProgress
            morphProgress: Math.max(0, Math.min(1, root.detachMorph))
            opacity: root.detachMorph >= 0.999 ? 1.0 : Math.min(1.0, root.detachMorph * 1.55)
            screenX: root.x + (root._mixedIslandClipActive ? 0 : root._soloX) + root.autoHideSlideX
            screenY: root.y + (root._mixedIslandClipActive ? 0 : root._soloY) + root.autoHideSlideY
            screenWidth: Math.max(1, root.Window.window?.width ?? root.parent?.width ?? root.QsWindow?.window?.width ?? 1920)
            screenHeight: Math.max(1, root.Window.window?.height ?? root.parent?.height ?? root.QsWindow?.window?.height ?? 1080)
            externalBackdropTex: root._useSharedIslandLiquidBackdrop ? root.liquidController.sharedFrostedBackdropTex : null
            externalBackdropReady: root._useSharedIslandLiquidBackdrop
            liquidBridge: root.liquidBridge
            liquidBridges: root.liquidBridges
        }

        Loader {
            id: content
            active: !root.cornerWrap
            visible: !root.cornerWrap
            enabled: !root.editing
            // Explicit real-valued centering avoids anchor-line rounding at
            // fractional extents, which moves a rotated hit rectangle by .5px.
            readonly property real _contentCenterX: (!root.vertical && root._detachedLayoutActive && root.padStart >= 0 && root.innerSpan > 0)
                ? (root.padStart + root.innerSpan * 0.5)
                : (root.width * 0.5)
            readonly property real _contentCenterY: (root.vertical && root._detachedLayoutActive && root.padStart >= 0 && root.innerSpan > 0)
                ? (root.padStart + root.innerSpan * 0.5)
                : (root.height * 0.5)
            x: _contentCenterX - width * 0.5 - (root._mixedIslandClipActive ? 0 : root._soloX)
            y: _contentCenterY - height * 0.5 - (root._mixedIslandClipActive ? 0 : root._soloY)
            readonly property real designWidthPx: root._detachedLayoutActive
                ? ((root.contentVertical === root.vertical)
                    ? (root.innerSpan > 0 ? root.innerSpan : root.width)
                    : (root.innerCross > 0 ? root.innerCross : root.height))
                : (root.contentVertical ? root.height : root.width)
            width: designWidthPx/Math.max(.01,root.contentScale)
            height: root.kind === "dock"
                ? Math.max(24, (root.contentVertical ? root.width : root.height) / Math.max(.01, root.contentScale))
                : (32 * Appearance.fontSizeScale)
            scale: root.contentScale
            rotation: root.contentRotation
            sourceComponent: root.kind === "resources" ? resources
                : root.kind === "clock" ? clock
                : root.kind === "media" ? media
                : root.kind === "cava" ? cava
                : root.kind === "battery" ? battery
                : root.kind === "workspaces" ? workspaces : root.kind === "distroIcon" ? distro
                : root.kind === "activeWindow" ? activeWindow : root.kind === "tray" ? tray
                : root.kind === "utilButtons" ? utilities
                : root.kind === "timer" ? timer
                : root.kind === "shellUpdate" ? update : root.kind === "weather" ? weather
                : root.kind === "notesTimers" ? notesTimers
                : root.kind === "notificationActivity" ? notificationActivity
                : root.kind === "dock" ? dock : null
        }
        Loader {
            id: cornerWrapLoader
            objectName: "abyssCornerWrapContentLoader"
            anchors.fill: parent
            active: root.cornerWrap
            visible: root.cornerWrap
            enabled: !root.editing
            sourceComponent: AbyssCornerWrapContent {
                kind: root.kind
                outputName: root.outputName
                editing: root.editing
                alwaysShow: !root.autoHideEnabled
                retainEditPreview: root.retainEditPreview
                detached: root.detachMorph > 0.5
                moduleRotation: root.moduleRotation
                wrapCorner: root.wrapCorner
                cornerSlide: root.cornerSlide
                wrapThickness: root.wrapThickness
                wrapArcRadius: root.wrapArcRadius
                contentScale: root.contentScale
                cavaStyle: root.cavaStyle
                moduleSettings: root.moduleSettings
                placementId: root.placementId
                onCommitDockPinnedApps: root.onCommitDockPinnedApps
                dockMenuAnchorRoot: root.dockMenuAnchorRoot
                audioWakeProbe: root.audioWakeProbe
                onRequest: k => root.request(k)
                onHoverRequest: k => root.hoverRequest(k)
                onHoverState: (k, h) => root.hoverState(k, h)
            }
        }
        }
    }

    Loader {
        id: islandLiquidLoader
        objectName: "abyssIslandLiquidLoader"
        x: root._soloX - 16
        y: root._soloY - 16
        width: root._soloW + 32
        height: root._soloH + 32
        z: 5
        active: root.islandLiquidEnvSupported
            && (root.islandCanAnimateReveal
                || root.islandLinearProgress < 0.999
                || !root.islandRevealTargetOpen)
        asynchronous: false
        sourceComponent: Component {
            AbyssFloatingLiquidPopup {
                anchors.fill: parent
                active: root.islandLiquidActive
                morphMode: root.cornerWrap ? 2 : 1
                contentItem: islandVisualContent
                edge: root.attachedEdge
                cardRect: Qt.rect(16, 16, Math.max(1, root._soloW), Math.max(1, root._soloH))
                contentRect: Qt.rect(16, 16, Math.max(1, root._soloW), Math.max(1, root._soloH))
                sourceRect: root.cornerWrap
                    ? Qt.rect(
                        16 + Number(cornerWrapLoader.item?.cornerPoint?.x ?? root.width * 0.5),
                        16 + Number(cornerWrapLoader.item?.cornerPoint?.y ?? root.height * 0.5),
                        1, 1)
                    : Qt.rect(0, 0, 0, 0)
                hostWidth: width
                hostHeight: height
                progress: root.islandRevealProgress
                closing: !root.islandRevealTargetOpen
                cardRadius: root.detachedShape === "circle"
                    ? Math.min(root._soloW, root._soloH) * 0.5
                    : Math.min(Math.min(root._soloW, root._soloH) * 0.5, Math.round(28 * Appearance.fontSizeScale))
                frostedAllowed: AbyssStyle.islandBlurPolicyAllowed
                wallpaperPath: detachedPillBg.wallpaperPath
                wallpaperUrl: detachedPillBg.wallpaperUrl
                preloadBackdrop: false
                externalBackdropTex: root._useSharedIslandLiquidBackdrop ? root.liquidController.sharedFrostedBackdropTex : null
                externalBackdropReady: root._useSharedIslandLiquidBackdrop
                backdropScreenX: root.x + root._soloX + root.autoHideSlideX - 16
                backdropScreenY: root.y + root._soloY + root.autoHideSlideY - 16
                backdropScreenWidth: detachedPillBg.screenWidth
                backdropScreenHeight: detachedPillBg.screenHeight
            }
        }
    }
    Component { id: resources; Shared.Resources { contentRotation: root.contentRotation; moduleSettings: root.moduleSettings } }
    Component { id: clock; Shared.ClockWidget { sharedTypography:true; showDate: Config.options?.bar?.verbose ?? true; contentRotation: root.contentRotation } }
    Component { id: media; Shared.Media { edgeHostedExpansion: true; contentRotation: root.contentRotation; moduleSettings: root.moduleSettings } }
    Component { id: cava; Shared.BarCavaEqualizerModule { vertical: false; contentRotation: root.contentRotation; visualStyle: root.cavaStyle; moduleSettings: root.moduleSettings; editPreview: root.editing || root.retainEditPreview; audioWakeProbe: root.audioWakeProbe } }
    Component { id: battery; Shared.BatteryIndicator { contentRotation: root.contentRotation } }
    // Launcher follows the same ownership model as Battery: the source control
    // owns one mature StyledPopup, and Abyss only rehosts that popup into the
    // output field. No GlobalStates generic-popup handoff is involved.
    Component {
        id: distro
        MouseArea {
            id: launcherAnchor
            hoverEnabled: true
            acceptedButtons: Qt.NoButton
            implicitWidth: distroIcon.implicitWidth
            implicitHeight: distroIcon.implicitHeight

            Shared.DistroIcon {
                id: distroIcon
                anchors.fill: parent
                contentRotation: root.contentRotation
            }

            Shared.StyledPopup {
                hoverTarget: launcherAnchor
                liquidPresentationKind: "launcher"

                AbyssLauncherControlsPopup {}
            }
        }
    }
    Component { id: activeWindow; Shared.ActiveWindow { contentRotation: root.contentRotation; moduleSettings: root.moduleSettings } }
    Component {
        id: tray
        Shared.SysTray {
            vertical: false
            contentRotation: root.contentRotation
            moduleSettings: root.moduleSettings
            showSeparator: false
            showOverflowMenu: true
            onHoverPopupRequested: kind => root.hoverRequest(kind)
            onConnectivityHoverChanged: (kind, hovered) =>
                root.hoverState(kind, hovered)
        }
    }
    Component {
        id: utilities
        Shared.UtilButtons {
            vertical: false
            contentRotation: root.contentRotation
            moduleSettings: root.moduleSettings
            compactRequested: false
            abyssMicMeterEnabled: true
            showUtilitiesLauncher: typeof root.moduleSettings?.showUtilitiesLauncher === "boolean"
                ? root.moduleSettings.showUtilitiesLauncher
                : (Config.options?.bar?.utilButtons?.showUtilitiesLauncher ?? true)
            onUtilitiesRequested: if (!root.editing) root.request("utilities")
            onUtilitiesHoverChanged: hovered => {
                if (root.editing) {
                    root.hoverState("utilities", false)
                    return
                }
                root.hoverState("utilities", hovered)
                if (hovered)
                    root.hoverRequest("utilities")
            }
        }
    }
    // ABYSS-R15: these are launchers, not new feature backends. Both mature
    // StyledPopups reuse their existing stores and are rehosted by liquid.
    // The small cross-axis extension reaches the literal physical screen edge.
    // Its compositor mask is correspondingly bounded in AbyssBar.
    component UnifiedEdgeFace: Item {
        required property var moduleRoot
        property string glyph: ""
        property string description: ""
        property Item trigger: hit
        // A live unified module always paints its circular button. Toggling
        // Show icon off in Settings unmounts this launcher and gives hover
        // ownership back to the legacy Screen Corner Edgebar.
        implicitWidth: 36*Appearance.fontSizeScale
        implicitHeight: 32*Appearance.fontSizeScale
        readonly property real iconDiameter: 30*Appearance.fontSizeScale
        MouseArea {
            id: hit
            x: (parent.width-parent.iconDiameter)/2
            y: (parent.height-parent.iconDiameter)/2
            width: parent.iconDiameter
            height: parent.iconDiameter
            enabled: moduleRoot.showIcon
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton
            Accessible.role: Accessible.Button
            Accessible.name: parent.description
            Rectangle {
                anchors.centerIn: parent
                width: 30*Appearance.fontSizeScale
                height: width
                radius: width/2
                color: hit.containsMouse ? Appearance.colors.colLayer1Hover : "transparent"
                border.width: 0
                border.color: "transparent"
                visible: hit.parent.moduleRoot.showIcon
                MaterialSymbol {
                    anchors.centerIn: parent
                    text: hit.parent.glyph
                    iconSize: 18*Appearance.fontSizeScale
                    rotation: -hit.parent.moduleRoot.contentRotation
                    color: Appearance.colors.colPrimary
                }
            }
            // The popup itself is the hover feedback. No second text tooltip.
        }
    }
    Component {
        id: notesTimers
        UnifiedEdgeFace {
            id: notesFace
            moduleRoot: root
            glyph: "sticky_note_2"
            description: "QuickNotes & Timers"
            // Live Module Icon hover and click are both confined to the
            // painted glyph; Edgebar Hover uses the original corner popup.
            // Click toggles the mature popup's own independent pin state.
            Connections {
                target: notesFace.trigger
                function onClicked() { notesPopup.popupPinned = !notesPopup.popupPinned }
            }
            QuickNotesPopup {
                id: notesPopup
                // Use the module kind for placement; legacy corner IPC
                // offsets must never override the draggable module anchor.
                liquidPresentationKind: "notesTimers"
                strictSourceHover: true
                anchorItem: notesFace.trigger
                hoverAllowed: !root.edgebarBlocked
                externallyBlocked: root.edgebarBlocked
                cornerAttachmentEdge: root.attachedEdge
                cornerAttachmentThickness: -1
                onHoverAllowedChanged: {
                    if (!hoverAllowed && presentationActive && !popupPinned && !editorFocused && !todoDialogOpen)
                        dismissPresentation()
                }
                onEditorFocusedChanged: root.notesEditorFocusChanged(root.outputName, editorFocused)
            }
            Connections {
                target: root
                function onEditingChanged(): void {
                    if (root.editing)
                        notesPopup.clearSuspendedSession()
                }
            }
        }
    }
    Component {
        id: notificationActivity
        UnifiedEdgeFace {
            id: notificationFace
            moduleRoot: root
            glyph: "notifications"
            description: "Notifications & Activities"
            Connections {
                target: notificationFace.trigger
                function onClicked() {
                    if (notificationPopup.presentationActive)
                        notificationPopup.enterKeyboardMode()
                    else
                        GlobalStates.openNotificationCenter(root.outputName)
                }
            }
            NotificationCenterPopup {
                id: notificationPopup
                liquidPresentationKind: "notificationActivity"
                strictSourceHover: true
                anchorItem: notificationFace.trigger
                outputName: root.outputName
                moduleAnchorMode: true
                hoverAllowed: !root.edgebarBlocked
                cornerAttachmentEdge: root.attachedEdge
                cornerAttachmentThickness: -1
                onHoverAllowedChanged: {
                    if (!hoverAllowed && presentationActive && !explicitForThisOutput && !keyboardInteraction)
                        dismissPresentation()
                }
            }
        }
    }
    Component { id: timer; Shared.TimerIndicator { vertical: false; contentRotation: root.contentRotation; editPreview: root.editing || root.retainEditPreview; alwaysShow: !root.autoHideEnabled } }
    Component { id: update; Shared.ShellUpdateIndicator { vertical: false; contentRotation: root.contentRotation; editPreview: root.editing || root.retainEditPreview; alwaysShow: !root.autoHideEnabled } }
    Component { id: weather; WeatherBar { vertical: false; contentRotation: root.contentRotation } }
    Component {
        id: workspaces
        Shared.Workspaces {
            vertical: false
            contentRotation: root.contentRotation
            popupVertical: root.contentVertical
            moduleSettings: root.moduleSettings
            MouseArea {
                anchors.fill: parent; acceptedButtons: Qt.RightButton
                onPressed: GlobalStates.toggleOverview(root.outputName)
            }
        }
    }
    Component {
        id: dock
        AbyssDockContent {
            vertical: false
            contentRotation: root.contentRotation
            edge: root.attachedEdge
            outputName: root.outputName
            modulePlacementId: root.placementId
            moduleSettings: root.moduleSettings
            editing: root.editing
            onCommitPinnedApps: (nextPinned, nextHidden) => {
                if (typeof root.onCommitDockPinnedApps === "function")
                    root.onCommitDockPinnedApps(root.placementId, nextPinned, nextHidden)
            }
            menuAnchorRoot: root.dockMenuAnchorRoot
        }
    }

}
