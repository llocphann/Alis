pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import "looks/AbyssGeometry.js" as Geometry

// Recording participates in the existing allocator, field and input mask.
// Its small hidden recovery target retains auto-hide without an idle window.
AbyssBodyHost {
    id: root
    property bool available: true
    property bool enabledPanel: true
    property bool targetOutput: true
    property var recordingStatus: RecorderStatus
    property var audioService: Audio
    property var stopAction: null
    property real alongCenter: -1
    property bool dragging: false
    property point dragOrigin: Qt.point(0,0)
    property string dragStartEdge: "top"
    property real dragGrabOffset: 0
    property bool dragSwitchedEdge: false
    property bool _suppressPlacementAnimation: false
    property var nativeInsets: ({left: 0, top: 0, right: 0, bottom: 0})
    property var detachedOverlapRect: null
    property var _latchedDetachedOverlapRect: null
    readonly property var effectiveDetachedOverlapRect: root.detachedOverlapRect
        ?? ((!root.open && root.visualResident) ? root._latchedDetachedOverlapRect : null)
    onDetachedOverlapRectChanged: {
        if (root.detachedOverlapRect !== null)
            root._latchedDetachedOverlapRect = root.detachedOverlapRect
        else if (root.open || !root.visualResident)
            root._latchedDetachedOverlapRect = null
    }
    onVisualResidentChanged: {
        if (!root.visualResident && !root.open && root.detachedOverlapRect === null)
            root._latchedDetachedOverlapRect = null
    }
    readonly property real _contentWidth: contentItem.item?.desiredWidth ?? 0
    readonly property real _contentHeight: contentItem.item?.desiredHeight ?? 0
    readonly property bool _contentExpanded: root.recorder?.controlsExpanded ?? true
    readonly property real _alignedSpan: _contentWidth > 0 && _contentHeight > 0
        ? (_contentExpanded ? Math.max(_contentWidth, _contentHeight) : Math.min(_contentWidth, _contentHeight))
        : 200
    readonly property real _alignedDepth: _contentWidth > 0 && _contentHeight > 0
        ? Math.min(_contentWidth, _contentHeight)
        : 30
    readonly property real _placedAlong: Geometry.clampedPanelAlong(width, height,
        nativeInsets, edge, along, span, padding)
    readonly property var recorder: contentItem.item?.recorder ?? null
    readonly property bool recording: root.recordingStatus.isRecording && root.targetOutput && root.enabledPanel
    readonly property bool recoverable: root.available && root.recording && !GlobalStates.screenLocked
        && (root.recorder?.autoHide ?? false) && !(root.recorder?.revealed ?? true)
    identity: "recording"
    // Recording participates in the shared output-level Pyramid Popup stack
    // when attached to a Screen Edge, and floats cleanly clear of overlapping
    // detached Island Modules (matching Volume/Brightness OSD behavior).
    floatingPopup: root.effectiveDetachedOverlapRect !== null
    connectionSourceRect: root.effectiveDetachedOverlapRect
        ? Qt.rect(
            root.effectiveDetachedOverlapRect.anchorX ?? root.effectiveDetachedOverlapRect.x,
            root.effectiveDetachedOverlapRect.anchorY ?? root.effectiveDetachedOverlapRect.y,
            root.effectiveDetachedOverlapRect.anchorWidth ?? root.effectiveDetachedOverlapRect.width,
            root.effectiveDetachedOverlapRect.anchorHeight ?? root.effectiveDetachedOverlapRect.height)
        : Qt.rect(0, 0, 0, 0)
    connectionPillRect: root.effectiveDetachedOverlapRect
        ? Qt.rect(root.effectiveDetachedOverlapRect.x, root.effectiveDetachedOverlapRect.y, root.effectiveDetachedOverlapRect.width, root.effectiveDetachedOverlapRect.height)
        : Qt.rect(0, 0, 0, 0)
    placementPriority: 1
    pyramidAnchor: !root.floatingPopup
    placementCanStackInward: !root.floatingPopup
    stackPolicy: "pyramid"
    externalProgress: root.floatingPopup ? -1 : 1
    edge: "top"
    padding: 10
    placementCanResize: false
    placementCanShiftLaterally: false
    stableContentSize: true
    // Preserve the already-rendered Recording UI during its retract and let
    // the one-shot warm expiry release it after notification reveal settles.
    // It remains non-interactive immediately after recording ends.
    warmContent: true
    residentContent: root.recording
    includeEdgeConnection: true
    useFloatingSourceBridge: false
    animatePlacementChanges: !root.dragging && !root._suppressPlacementAnimation
    open: root.available && root.recording && !GlobalStates.screenLocked
        && (root.recorder?.revealed ?? false)
    span: _alignedSpan + padding * 2
    depth: _alignedDepth + padding * 2
    along: (alongCenter < 0 ? (Geometry.horizontal(edge) ? width : height)/2 : alongCenter)-span/2
    source: "content/AbyssRecordingContent.qml"
    Timer {
        id: edgeSwitchSettleTimer
        interval: 32
        repeat: false
        onTriggered: root._suppressPlacementAnimation = false
    }
    function _snapPlacementChange(): void {
        root._suppressPlacementAnimation = true
        edgeSwitchSettleTimer.restart()
    }
    onEdgeChanged: {
        root._latchedDetachedOverlapRect = null
        root._snapPlacementChange()
    }
    function _localDragPoint(scenePos): point {
        const mapped = root.mapFromItem(null, scenePos.x, scenePos.y)
        return Qt.point(
            Math.max(0, Math.min(root.width, mapped.x)),
            Math.max(0, Math.min(root.height, mapped.y))
        )
    }
    function _resolveDragEdge(cx, cy, currentEdge, hysteresis): string {
        const distances = {
            top: cy,
            right: root.width - cx,
            bottom: root.height - cy,
            left: cx
        }
        const order = ["top", "right", "bottom", "left"]
        let bestEdge = order[0]
        let bestDist = distances[bestEdge]
        for (let i = 1; i < order.length; ++i) {
            const candidate = order[i]
            if (distances[candidate] < bestDist) {
                bestDist = distances[candidate]
                bestEdge = candidate
            }
        }
        if (currentEdge && distances[currentEdge] !== undefined
                && bestEdge !== currentEdge
                && (bestDist + hysteresis) >= distances[currentEdge]) {
            return currentEdge
        }
        return bestEdge
    }
    function _applyDragPoint(scenePos, hysteresis): void {
        const p = root._localDragPoint(scenePos)
        const nextEdge = root._resolveDragEdge(p.x, p.y, root.edge, hysteresis)
        if (nextEdge !== root.edge) {
            root.dragSwitchedEdge = true
            root.edge = nextEdge
        }
        const horizontal = Geometry.horizontal(root.edge)
        const offset = root.dragSwitchedEdge ? 0 : root.dragGrabOffset
        const rawCenter = (horizontal ? p.x : p.y) + offset
        const extent = horizontal ? root.width : root.height
        const clampedAlong = Geometry.clampedPanelAlong(
            root.width, root.height, root.nativeInsets, root.edge,
            rawCenter - root.span / 2, root.span, root.padding)
        root.alongCenter = Math.max(0, Math.min(extent, clampedAlong + root.span / 2))
    }
    function beginDrag(scenePos): void {
        const p = root._localDragPoint(scenePos)
        const rect = root.record?.content ?? root.targetRecord.content
        const centerX = rect.x + rect.width / 2
        const centerY = rect.y + rect.height / 2
        const horizontal = Geometry.horizontal(root.edge)
        const rawOffset = horizontal ? (centerX - p.x) : (centerY - p.y)
        const maxOffset = Math.max(0, root.span / 2)
        root.dragOrigin = Qt.point(centerX, centerY)
        root.dragStartEdge = root.edge
        root.dragGrabOffset = Math.max(-maxOffset, Math.min(maxOffset, rawOffset))
        root.dragSwitchedEdge = false
        root.dragging = true
    }
    function moveDrag(scenePos): void {
        if (!root.dragging) return
        root._applyDragPoint(scenePos, 24)
    }
    function finishDrag(scenePos): void {
        if (!root.dragging) return
        root._applyDragPoint(scenePos, 24)
        root._snapPlacementChange()
        root.dragging = false
    }
    Connections {
        target: root.recordingStatus
        function onIsRecordingChanged(): void {
            if (root.recordingStatus.isRecording) {
                edgeSwitchSettleTimer.stop()
                root._suppressPlacementAnimation = false
                root.edge = "top"
                root.alongCenter = -1
            } else {
                edgeSwitchSettleTimer.stop()
                root.dragging = false
                root._suppressPlacementAnimation = false
                root.dragSwitchedEdge = false
                root.dragGrabOffset = 0
            }
        }
    }
    HoverHandler {
        id: bodyHover
        parent: root.hoverParent
        enabled: root.open
        onHoveredChanged: {
            if (!root.controller) return
            // RecordingOsd uses a 2s keep-visible timer before auto-hiding; keep
            // autoClosable false here so unrelated fast-closing popups never stall
            // on Recording while Recording still participates cleanly in Pyramid stacking.
            if (hovered) root.controller.noteHoverSurfaceActive(root.identity, false)
            else if (!wakeHover.hovered) root.controller.noteHoverSurfaceLeave(root.identity, false)
        }
    }
    onOpenChanged: {
        if (!open && root.controller)
            root.controller.clearHoverSurface(root.identity)
    }
    Binding {
        target: root.recorder
        property: "connectionHovered"
        value: bodyHover.hovered || wakeHover.hovered || root.dragging
        when: root.recorder !== null
    }
    Item {
        id: wakeTarget
        visible: root.recoverable
        readonly property real center: Geometry.horizontal(root.edge)
            ? root.targetRecord.content.x+root.targetRecord.content.width/2
            : root.targetRecord.content.y+root.targetRecord.content.height/2
        x: Geometry.horizontal(root.edge) ? center-18 : root.edge==="left" ? 0 : root.width-12
        y: Geometry.horizontal(root.edge) ? (root.edge==="top" ? 0 : root.height-12) : center-18
        width: Geometry.horizontal(root.edge) ? 36 : 12
        height: Geometry.horizontal(root.edge) ? 12 : 36
        readonly property Region inputRegion: Region {
            x: Math.floor(wakeTarget.x); y: Math.floor(wakeTarget.y)
            width: root.recoverable ? Math.ceil(wakeTarget.x+wakeTarget.width)-x : 0
            height: root.recoverable ? Math.ceil(wakeTarget.y+wakeTarget.height)-y : 0
        }
        HoverHandler { id: wakeHover; enabled: root.recoverable }
        AbyssParticipant {
            identity: "recordingWake"
            controller: root.controller
            inputBounds: root.recoverable ? Qt.rect(wakeTarget.x,wakeTarget.y,wakeTarget.width,wakeTarget.height) : Qt.rect(0,0,0,0)
            nativeInputRegion: root.recoverable ? wakeTarget.inputRegion : null
        }
    }
}
