pragma ComponentBehavior: Bound
import QtQuick
import qs
import qs.modules.abyss.looks
import "looks/AbyssPresentation.js" as Presentation

// One generic popup owner per output.
//
// Different popup kinds never mutate one live body's tangent geometry. A kind
// switch retracts the current owner completely, then latches the next kind,
// Edge, tangent anchor and optional adjacent-Edge join before reveal begins.
// Kind switching stays serialized. Pyramid is only an output-level placement/
 // presentation policy when this owner coexists with mature StyledPopups.
Item {
    id: root

    required property var controller
    required property string outputName
    required property real outputWidth
    required property real outputHeight

    property bool suppressLiquidMorph: false
    property var positions: []
    property var presentationInsets: ({left:8,top:8,right:8,bottom:8})
    property var obstacles: []
    property var bodyInsetsResolver: null

    property string requestedKind: ""
    property bool requestedOpen: false
    property bool transientOpen: false
    property string requestedFallbackEdge: "top"
    property real requestedAlongCenter: 0
    property string hoverKind: ""
    property rect connectionSourceRect: Qt.rect(0,0,0,0)
    property rect connectionPillRect: Qt.rect(0,0,0,0)
    property rect _latchedSourceRect: Qt.rect(0,0,0,0)
    property rect _latchedPillRect: Qt.rect(0,0,0,0)
    readonly property rect effectiveSourceRect: (connectionSourceRect.width > 0.5 && connectionSourceRect.height > 0.5)
        ? connectionSourceRect : _latchedSourceRect
    readonly property rect effectivePillRect: (connectionPillRect.width > 0.5 && connectionPillRect.height > 0.5)
        ? connectionPillRect : _latchedPillRect
    onConnectionSourceRectChanged: {
        if (connectionSourceRect.width > 0.5 && connectionSourceRect.height > 0.5
                && (!root.resident || (root.requestedOpen && String(root.requestedKind ?? "") === root.activeKind)))
            _latchedSourceRect = connectionSourceRect
    }
    onConnectionPillRectChanged: {
        if (connectionPillRect.width > 0.5 && connectionPillRect.height > 0.5
                && (!root.resident || (root.requestedOpen && String(root.requestedKind ?? "") === root.activeKind)))
            _latchedPillRect = connectionPillRect
    }
    // Supplied only by the exact visible module which opened this popup.
    property string sourceJoinedEdge: ""
    property bool sourceDetached: false
    property bool requestedSourceDetached: false
    onSourceDetachedChanged: {
        if (root.resident && root.requestedOpen
                && String(root.requestedKind ?? "") === root.activeKind
                && root.desiredKind === root.activeKind
                && root.offsetScale > 0.98)
            root.latchedFloatingPopup = root.sourceDetached || root.requestedSourceDetached
    }
    onRequestedSourceDetachedChanged: {
        if (!root.resident || !root.requestedOpen
                || String(root.requestedKind ?? "") !== root.activeKind
                || root.desiredKind !== root.activeKind)
            return
        if (root.offsetScale > 0.98) {
            root.latchedFloatingPopup = root.requestedSourceDetached || root.sourceDetached
            return
        }
        if (root.latchedFloatingPopup !== root.requestedSourceDetached) {
            const activeAtChange = root.activeKind
            Qt.callLater(() => {
                if (root.resident && root.requestedOpen
                        && String(root.requestedKind ?? "") === activeAtChange
                        && root.desiredKind === activeAtChange
                        && root.activeKind === activeAtChange
                        && root.offsetScale <= 0.98
                        && root.latchedFloatingPopup !== root.requestedSourceDetached)
                    root.finishRetract()
            })
        }
    }
    property bool sourceModuleHovered: false
    property bool companionVisitActive: false
    property bool peerHovered: false

    property string activeKind: ""
    property var activePosition: ({})
    property string activeFallbackEdge: "top"
    property real activeAlongCenter: 0
    property bool latchedFloatingPopup: false
    readonly property bool floatingPopup: root.latchedFloatingPopup
    property bool resident: false
    property bool _evictedClosePending: false
    property real offsetScale: 1
    readonly property real revealProgress: 1 - offsetScale
    readonly property bool _fadeOnlyProfile: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
        ? Boolean(AbyssRenderPolicy.fadeOnlyAnimations ?? AbyssRenderPolicy.powerSaver ?? false)
        : false
    readonly property int _motionDuration: !AbyssStyle.motionEnabled ? 0
        : (root._fadeOnlyProfile
            ? 150
            : (root.latchedFloatingPopup
                ? Math.max(600, AbyssStyle.motionNormal)
                : AbyssStyle.motionNormal))
    readonly property string desiredKind:
        requestedOpen ? String(requestedKind ?? "") : ""

    readonly property bool open: resident
    readonly property bool presented: body.presented
    readonly property bool ready: body.ready
    readonly property Item contentItem: body.contentItem
    readonly property rect inputBounds: body.inputBounds
    readonly property real progress: body.progress
    readonly property var record: body.record
    readonly property string contentKind: activeKind
    readonly property bool bodyHovered: Boolean(body.contentItem?.item?.bodyHovered)
    readonly property bool triggerHovered: Boolean(body.triggerHovered)
    readonly property bool contentFocused: Boolean(body.contentFocused)
    readonly property var floatingLiquidBridgeInfo: body.floatingLiquidBridgeInfo

    signal closeRequested(string kind)

    function followsSourceModule(kind): bool {
        const k = String(kind ?? "")
        return k === "dockAppMenu"
            || k === "wifi" || k === "bluetooth" || k === "utilities"
            || k === "clock" || k === "calendar" || k === "resources"
            || k === "battery" || k === "media" || k === "weather"
            || k === "workspaces" || k === "tray" || k === "audio"
            || k === "launcher" || k === "timer" || k === "shellUpdate"
            || k === "notesTimers" || k === "notificationActivity"
    }

    function beginReveal(): void {
        if (!root.resident || root.activeKind.length === 0
                || root.desiredKind !== root.activeKind)
            return
        retractTimer.stop()
        retractTimer._retries = 0
        // A reopened request cancels retraction immediately, but content may
        // still be waiting for the shared deferred-loader readiness gate.
        if (!body.ready)
            return
        if (!AbyssStyle.motionEnabled) {
            root.offsetScale = 0
            return
        }
        Qt.callLater(() => {
            if (root.resident && body.ready
                    && root.desiredKind === root.activeKind)
                root.offsetScale = 0
        })
    }

    function latch(kind): void {
        if (!kind) return
        root._evictedClosePending = false
        body.resetPresentationOwner()
        root.activeFallbackEdge = root.requestedFallbackEdge
        root.activeAlongCenter = Number(root.requestedAlongCenter ?? 0)
        root.activeKind = String(kind)
        root.activePosition = root.followsSourceModule(root.activeKind)
            ? ({})
            : Object.assign({},
                Presentation.resolve(root.positions,root.activeKind,root.outputName))
        root.latchedFloatingPopup = root.requestedSourceDetached || root.sourceDetached
        if (root.connectionSourceRect.width > 0.5 && root.connectionSourceRect.height > 0.5)
            root._latchedSourceRect = root.connectionSourceRect
        if (root.connectionPillRect.width > 0.5 && root.connectionPillRect.height > 0.5)
            root._latchedPillRect = root.connectionPillRect
        root.offsetScale = 1
        root.resident = true
        root.beginReveal()
    }

    function finishRetract(): void {
        root._evictedClosePending = false
        if (!root.resident)
            return
        retractTimer.stop()
        retractTimer._retries = 0
        const previousKind = root.activeKind
        root.resident = false
        root.latchedFloatingPopup = false
        root._latchedSourceRect = Qt.rect(0,0,0,0)
        root._latchedPillRect = Qt.rect(0,0,0,0)
        root.activeKind = ""
        root.activePosition = ({})
        root.offsetScale = 1
        if (previousKind === "dockAppMenu" && root.desiredKind !== "dockAppMenu"
                && GlobalStates.abyssDockMenuModel !== undefined) {
            GlobalStates.abyssDockMenuModel = []
            GlobalStates.abyssDockMenuModuleId = ""
        }
        Qt.callLater(root.syncRequest)
    }

    function beginRetract(): void {
        if (!root.resident)
            return
        if (root._evictedClosePending || !body.placementVisible) {
            retractTimer.stop()
        retractTimer._retries = 0
            root.finishRetract()
            return
        }
        retractTimer._retries = 0
        retractTimer.interval = Math.max(1, root._motionDuration + 20)
        root.offsetScale = 1
        if (AbyssStyle.motionEnabled)
            retractTimer.restart()
        else
            root.finishRetract()
    }

    function syncRequest(): void {
        const desired=root.desiredKind
        if (!desired) {
            if (root.resident)
                root.beginRetract()
            return
        }

        if (!root.resident) {
            root.latch(desired)
            return
        }

        if (desired === root.activeKind) {
            if (root.followsSourceModule(desired)) {
                if (root.activeFallbackEdge === root.requestedFallbackEdge
                        && root.latchedFloatingPopup === root.requestedSourceDetached)
                    root.activeAlongCenter = Number(root.requestedAlongCenter ?? 0)
                else {
                    root.finishRetract()
                    return
                }
            }
            root.beginReveal()
            return
        }

        // A different kind waits behind the current visual tail. It cannot
        // inherit the old body's placement or animate from its previous anchor.
        root.beginRetract()
    }

    onDesiredKindChanged: syncRequest()
    onTransientOpenChanged: {
        if (!root.transientOpen && body.semanticOpen && !body._latchedExplicitIntent) {
            const kindAtChange = root.activeKind
            Qt.callLater(() => {
                if (root && body.semanticOpen && !root.transientOpen
                        && root.activeKind === kindAtChange)
                    body._latchedExplicitIntent = true
            })
        }
    }
    onRequestedFallbackEdgeChanged: {
        if (!resident) {
            activeFallbackEdge = requestedFallbackEdge
        } else if (root.requestedOpen
                && String(root.requestedKind ?? "") === activeKind
                && desiredKind === activeKind && activeKind.length > 0
                && followsSourceModule(activeKind)
                && activeFallbackEdge !== requestedFallbackEdge) {
            const activeAtChange = root.activeKind
            Qt.callLater(() => {
                if (root.resident && root.requestedOpen
                        && String(root.requestedKind ?? "") === activeAtChange
                        && root.desiredKind === activeAtChange
                        && root.activeKind === activeAtChange
                        && root.followsSourceModule(activeAtChange)
                        && root.activeFallbackEdge !== root.requestedFallbackEdge)
                    root.finishRetract()
            })
        }
    }
    onRequestedAlongCenterChanged: {
        if (!resident || (root.requestedOpen && activeKind.length > 0
                && String(root.requestedKind ?? "") === activeKind
                && Number(requestedAlongCenter) > 0.5
                && followsSourceModule(activeKind)
                && activeFallbackEdge === requestedFallbackEdge))
            activeAlongCenter = requestedAlongCenter
    }

    Component.onCompleted: syncRequest()

    Behavior on offsetScale {
        enabled: AbyssStyle.motionEnabled && root.resident
        NumberAnimation {
            duration: root._motionDuration
            easing.type: root._fadeOnlyProfile ? Easing.OutCubic : Easing.InOutCubic
        }
    }

    onOffsetScaleChanged: {
        if (root.resident && root.desiredKind !== root.activeKind
                && retractTimer.running && root.offsetScale >= .999) {
            retractTimer.stop()
            retractTimer._retries = 0
            root.finishRetract()
        }
    }

    Timer {
        id: retractTimer
        property int _retries: 0
        interval: Math.max(1, root._motionDuration + 20)
        repeat: false
        onTriggered: {
            if (!root.resident || root.desiredKind === root.activeKind) {
                _retries = 0
                return
            }
            if (root.offsetScale >= .999 || _retries >= 6) {
                _retries = 0
                root.finishRetract()
                return
            }
            _retries += 1
            interval = 32
            restart()
        }
    }

    AbyssBodyHost {
        id: body
        anchors.fill: parent
        identity: "popup"
        includeEdgeConnection: true
        suppressLiquidMorph: root.suppressLiquidMorph
        floatingPopup: root.latchedFloatingPopup
        floatingPopupResolver: () => root.latchedFloatingPopup
            || root.sourceDetached
            || (root.desiredKind.length > 0 && root.desiredKind === root.activeKind && root.requestedSourceDetached)
        connectionSourceRect: root.effectiveSourceRect
        connectionPillRect: root.effectivePillRect
        controller: root.controller
        outputName: root.outputName

        // Tangent ownership is reset while hidden before every kind latch, so
        // peer-induced pyramid reflow may animate without ever interpolating
        // between two different generic popup anchors.
        animatePlacementChanges: true
        animatePresentation: false
        placementCanResize: false
        placementCanShiftLaterally: root.activeKind !== "dockAppMenu"
        stableContentSize: true
        stackPolicy: "pyramid"
        placementCanStackInward: !floatingPopup
        pyramidAnchor: !floatingPopup
        readonly property bool explicitOrFocused:
            body.semanticOpen && (!root.transientOpen || body.contentFocused)
        property bool _latchedExplicitIntent: false
        onSemanticOpenChanged: _latchedExplicitIntent = semanticOpen ? explicitOrFocused : false
        onContentFocusedChanged: if (semanticOpen && contentFocused) _latchedExplicitIntent = true
        Component.onCompleted: _latchedExplicitIntent = semanticOpen ? explicitOrFocused : false
        placementIntent: _latchedExplicitIntent ? "explicit" : "hover"
        semanticOpenOverride:
            root.activeKind.length > 0
            && root.desiredKind === root.activeKind

        edge: Presentation.edge(root.activePosition,
            root.activeFallbackEdge)
        edgeInsets: root.bodyInsetsResolver
            ? root.bodyInsetsResolver(edge,along,span)
            : root.presentationInsets
        padding: AbyssStyle.popupPadding
        span: (edge === "top" || edge === "bottom"
            ? (contentItem.item?.desiredWidth ?? 390)
            : (contentItem.item?.desiredHeight ?? 300)) + padding*2
        depth: (edge === "top" || edge === "bottom"
            ? (contentItem.item?.desiredHeight ?? 300)
            : (contentItem.item?.desiredWidth ?? 390)) + padding*2
        largeSurface: depth
            > ((edge === "top" || edge === "bottom")
                ? root.outputHeight : root.outputWidth)*.42
        along: Presentation.along(root.activePosition,edge,span,
            root.outputWidth,root.outputHeight,
            root.activeAlongCenter-span/2,root.presentationInsets)
        // joinedEdge: Presentation.joinedEdge(root.activeKind,
        readonly property string configuredJoinedEdge: Presentation.joinedEdge(root.activeKind,
            root.activePosition,edge,along,span,
            root.outputWidth,root.outputHeight)
        joinedEdge: configuredJoinedEdge.length > 0 ? configuredJoinedEdge
            : edge === root.activeFallbackEdge ? root.sourceJoinedEdge : ""

        placementPriority: root.activeKind === "dockAppMenu" ? -2
            : (body._latchedExplicitIntent ? 1 : 0)
        vacancyExpandHorizontal: !floatingPopup && ["utilities", "wifi", "bluetooth", "clock", "weather", "media", "battery", "resources"].includes(root.activeKind)
        vacancyExpandVertical: !floatingPopup && ["utilities", "wifi", "bluetooth", "clock", "weather", "media", "battery"].includes(root.activeKind)
        obstacles: root.obstacles
        contentKind: root.activeKind
        property bool peerHovered: root.peerHovered
        property bool triggerHovered:
            (root.companionVisitActive && root.activeKind === "utilities") || (root.activeKind === "dockAppMenu"
                ? GlobalStates.abyssDockMenuTriggerHovered
                : ["wifi","bluetooth","utilities"].includes(root.activeKind)
                    && (root.hoverKind === root.activeKind
                        || (body.appliedJoinedEdge.length > 0 && root.sourceModuleHovered)))
        source: "content/AbyssPopupContent.qml"

        open: root.resident
        externalProgress: root.revealProgress
        onPlacementVisibleChanged: {
            // Evicted hover-only generic popups close their lease cleanly so they never
            // resurrect later; explicit/focused popups stay temporarily hidden and auto-restore.
            if (body.semanticOpen && !body.placementVisible && !(body._latchedExplicitIntent || body.contentFocused)) {
                const evictedKind = root.activeKind
                Qt.callLater(() => {
                    if (body.semanticOpen && !body.placementVisible && !(body._latchedExplicitIntent || body.contentFocused)
                            && root.activeKind === evictedKind && evictedKind.length > 0) {
                        root._evictedClosePending = true
                        root.closeRequested(evictedKind)
                    }
                })
            }
        }
        onOpenChanged: {
            if (!open && root.controller && root.controller.clearHoverSurface)
                root.controller.clearHoverSurface(identity)
        }
        onReadyChanged: if (ready) root.beginReveal()
        onCloseRequested: root.closeRequested(root.activeKind)
    }
}
