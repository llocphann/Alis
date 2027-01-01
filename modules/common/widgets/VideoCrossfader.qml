pragma ComponentBehavior: Bound

import qs.modules.common
import QtQuick
import QtMultimedia

/**
 * Two-slot video player that crossfades between sources.
 *
 * A single player bound straight to a path tears down its pipeline on every
 * change, so the surface goes black while the new file loads and then pops in.
 * This keeps the outgoing video playing until the incoming one has actually
 * decoded a frame, then fades between them.
 *
 * Uses explicit MediaPlayer + VideoOutput pairs rather than the Video
 * convenience type, which does not expose the status change signals this needs.
 */
Item {
    id: root

    property string source: ""
    property int fillMode: VideoOutput.PreserveAspectCrop
    property bool shouldPlay: true
    property bool enableTransitions: true
    property int transitionBaseDuration: 800
    property bool externalTransitionOwned: false
    property bool holdIncomingFrameZero: false

    signal slotFrameReady(string normalizedSource, int slotIndex, size frameSize)
    signal slotMediaError(string normalizedSource)

    readonly property int effectiveDuration: (root.enableTransitions && Appearance.animationsEnabled)
        ? Appearance.calcEffectiveDuration(root.transitionBaseDuration) : 0

    property int activeSlot: 0
    property bool _destroyed: false
    property string _loadingSource: ""

    Timer {
        id: deferredReadyEmitTimer
        interval: 0
        repeat: false
        property string targetSource: ""
        property int targetSlot: 0
        property size targetSize: Qt.size(0, 0)
        onTriggered: {
            if (!root._destroyed && root.externalTransitionOwned && targetSource)
                root.slotFrameReady(targetSource, targetSlot, targetSize)
        }
    }

    Component.onDestruction: {
        root._destroyed = true
        deferredReadyEmitTimer.stop()
        cleanupTimer.stop()
    }
    property bool _slotAHasFrame: false
    property bool _slotBHasFrame: false
    property size _slotASize: Qt.size(0, 0)
    property size _slotBSize: Qt.size(0, 0)
    // MediaPlayer construction has measurable startup/teardown cost even with
    // an empty source. Keep the lightweight visual shell resident, but only
    // create the decoder pair while a caller actually requests video.
    readonly property bool _decoderActive: root.source !== ""
    readonly property bool hasFrame: root.activeSlot === 0
        ? root._slotAHasFrame : root._slotBHasFrame
    readonly property size videoSize: root.activeSlot === 0
        ? root._slotASize : root._slotBSize

    function _normalized(path: string): string {
        const value = String(path ?? "")
        if (!value) return ""
        return value.startsWith("file://") ? value : ("file://" + value)
    }

    function _playerA(): var { return playerALoader.item }
    function _playerB(): var { return playerBLoader.item }
    function _activePlayer(): var { return root.activeSlot === 0 ? root._playerA() : root._playerB() }
    function _inactivePlayer(): var { return root.activeSlot === 0 ? root._playerB() : root._playerA() }
    function _slotPlayer(slotIndex: int): var { return slotIndex === 0 ? root._playerA() : root._playerB() }
    function _slotOutput(slotIndex: int): Item { return slotIndex === 0 ? outputALoader.item : outputBLoader.item }

    function _slotIndexForSource(path: string): int {
        const norm = root._normalized(path)
        if (!norm) return -1
        if (String(root._playerA()?.source ?? "") === norm) return 0
        if (String(root._playerB()?.source ?? "") === norm) return 1
        return -1
    }

    function outputForSource(path: string): Item {
        const idx = root._slotIndexForSource(path)
        return idx >= 0 ? root._slotOutput(idx) : null
    }

    function isSourceReady(path: string): bool {
        const idx = root._slotIndexForSource(path)
        if (idx === 0) return root._slotAHasFrame
        if (idx === 1) return root._slotBHasFrame
        return false
    }

    function videoSizeForSource(path: string): size {
        const idx = root._slotIndexForSource(path)
        if (idx === 0) return root._slotASize
        if (idx === 1) return root._slotBSize
        return Qt.size(0, 0)
    }

    function _isHeldIncomingSlot(slotIndex: int): bool {
        if (!root.externalTransitionOwned || !root.holdIncomingFrameZero)
            return false
        const player = root._slotPlayer(slotIndex)
        const src = String(player?.source ?? "")
        if (!src) return false
        if (root._loadingSource)
            return src === root._loadingSource
        const target = root._normalized(root.source)
        return target !== "" && src === target
    }

    function _slotVisibleExternally(slotIndex: int): bool {
        const player = root._slotPlayer(slotIndex)
        const src = String(player?.source ?? "")
        if (!src) return false
        const hasFrame = slotIndex === 0 ? root._slotAHasFrame : root._slotBHasFrame
        if (!hasFrame) return false
        if (slotIndex === root.activeSlot) return true
        return root._loadingSource !== "" && src === root._loadingSource
    }

    function commitExternalTransition(path: string): void {
        if (!root.externalTransitionOwned)
            return
        const norm = root._normalized(path)
        if (!norm)
            return
        const idx = root._slotIndexForSource(norm)
        if (idx < 0)
            return
        root.activeSlot = idx
        const requested = root._normalized(root.source)
        const otherIdx = idx === 0 ? 1 : 0
        const stale = root._slotPlayer(otherIdx)
        if (stale && String(stale.source) !== norm && String(stale.source) !== requested) {
            stale.source = ""
            root._loadingSource = ""
        } else if (stale && requested && String(stale.source) === requested) {
            root._loadingSource = requested
        } else {
            root._loadingSource = ""
        }
        root._syncPlayback()
    }

    onSourceChanged: root._applySource()
    Component.onCompleted: root._applySource()
    onShouldPlayChanged: root._syncPlayback()
    onHoldIncomingFrameZeroChanged: root._syncPlayback()
    onExternalTransitionOwnedChanged: {
        if (!externalTransitionOwned)
            root._syncPlayback()
    }

    // An in-flight load must be abandoned whenever the requested source changes,
    // or it will finish later and swap the surface to a wallpaper nobody asked
    // for. Applying a previewed video hit exactly that: clearing the preview
    // briefly restored the old path, which started loading, and the apply then
    // matched the active slot and returned without cancelling it.
    function _cancelPendingLoad(): void {
        if (!root._loadingSource) return
        const pending = root._inactivePlayer()
        if (pending && String(pending.source) === root._loadingSource)
            pending.source = ""
        root._loadingSource = ""
    }

    function _applySource(): void {
        const next = root._normalized(root.source)
        if (!next) {
            cleanupTimer.stop()
            root._loadingSource = ""
            root._slotAHasFrame = false
            root._slotBHasFrame = false
            root._slotASize = Qt.size(0, 0)
            root._slotBSize = Qt.size(0, 0)
            return
        }

        const active = root._activePlayer()
        const inactive = root._inactivePlayer()
        // Loader activation and onSourceChanged can be delivered in either
        // order. onLoaded retries _applySource once both decoders exist.
        if (!active || !inactive || !outputALoader.item || !outputBLoader.item)
            return

        // Already showing it: drop any pending load rather than letting it land.
        if (next === String(active.source) && String(active.source) !== "") {
            root._cancelPendingLoad()
            root._syncPlayback()
            if (root.externalTransitionOwned && root.hasFrame && !root._destroyed) {
                deferredReadyEmitTimer.targetSource = next
                deferredReadyEmitTimer.targetSlot = root.activeSlot
                deferredReadyEmitTimer.targetSize = root.videoSize
                deferredReadyEmitTimer.restart()
            }
            return
        }

        if (root.externalTransitionOwned && String(active.source) !== "" && next === String(inactive.source)) {
            root._loadingSource = next
            root._syncPlayback()
            const inactiveIdx = root.activeSlot === 0 ? 1 : 0
            const inactiveHas = inactiveIdx === 0 ? root._slotAHasFrame : root._slotBHasFrame
            if (inactiveHas && !root._destroyed) {
                deferredReadyEmitTimer.targetSource = next
                deferredReadyEmitTimer.targetSlot = inactiveIdx
                deferredReadyEmitTimer.targetSize = inactiveIdx === 0 ? root._slotASize : root._slotBSize
                deferredReadyEmitTimer.restart()
            }
            return
        }

        // No transition wanted, or nothing to fade from: use the visible slot
        // directly and never hold a second decoder.
        if (!String(active.source) || (!root.externalTransitionOwned && root.effectiveDuration <= 0)) {
            root._cancelPendingLoad()
            active.source = next
            root._syncPlayback()
            return
        }

        // Load into the hidden slot; the swap waits for a decoded frame so the
        // fade never reveals a black or half-buffered surface.
        root._cancelPendingLoad()
        root._loadingSource = next
        inactive.source = next
        root._syncPlayback()
    }

    // Called by a slot once it can actually show a frame.
    function _slotReady(slotIndex: int, slotSource: string): void {
        if (root.externalTransitionOwned)
            return
        if (!root._loadingSource || String(slotSource) !== root._loadingSource)
            return
        if (slotIndex === root.activeSlot)
            return
        root._loadingSource = ""
        root.activeSlot = slotIndex
        root._syncPlayback()
        cleanupTimer.restart()
    }

    function _handleFrame(slotIndex: int, player: var, frameSize: size): void {
        if (slotIndex === 0) {
            root._slotAHasFrame = true
            if (frameSize.width > 0 && frameSize.height > 0)
                root._slotASize = frameSize
        } else {
            root._slotBHasFrame = true
            if (frameSize.width > 0 && frameSize.height > 0)
                root._slotBSize = frameSize
        }

        const slotSrc = player ? String(player.source) : ""
        if (root.externalTransitionOwned) {
            if (player && (root._isHeldIncomingSlot(slotIndex) || !root.shouldPlay)) {
                player.pause()
                if (player.seekable && player.position !== 0)
                    player.position = 0
            }
            if (slotSrc)
                root.slotFrameReady(slotSrc, slotIndex, frameSize)
            return
        }

        root._slotReady(slotIndex, slotSrc)

        // A paused wallpaper still needs one decoded frame. Prime the pipeline,
        // then stop on that first frame instead of leaving a black surface.
        if (player && !root.shouldPlay) {
            player.pause()
            if (player.seekable && player.position !== 0)
                player.position = 0
        }
    }

    function _syncPlayback(): void {
        // The outgoing slot keeps playing through the fade. When playback is
        // suspended, a slot without a frame is briefly played only to prime it.
        const playerA = root._playerA()
        const playerB = root._playerB()
        for (const [slotIdx, player] of [[0, playerA], [1, playerB]]) {
            if (!player || !String(player.source)) continue
            const hasFrame = slotIdx === 0
                ? root._slotAHasFrame : root._slotBHasFrame
            const held = root._isHeldIncomingSlot(slotIdx)
            if (!held && (root.shouldPlay || !hasFrame)) {
                player.play()
            } else {
                player.pause()
                if (player.seekable && player.position !== 0)
                    player.position = 0
            }
        }
    }

    // Release the slot that finished fading out so it stops decoding.
    Timer {
        id: cleanupTimer
        interval: Math.max(root.effectiveDuration, 1) + 80
        onTriggered: {
            const stale = root._inactivePlayer()
            if (!stale) return
            if (root._loadingSource && String(stale.source) === root._loadingSource)
                return
            stale.source = ""
        }
    }

    Loader {
        id: outputALoader
        anchors.fill: parent
        active: root._decoderActive
        asynchronous: false
        onLoaded: root._applySource()
        sourceComponent: VideoOutput {
            id: outputA
            anchors.fill: parent
            fillMode: root.fillMode
            visible: opacity > 0
            opacity: root.externalTransitionOwned
                ? (root._slotVisibleExternally(0) ? 1 : 0)
                : (root.activeSlot === 0 ? 1 : 0)
            Behavior on opacity {
                enabled: !root.externalTransitionOwned && Appearance.animationsEnabled
                NumberAnimation {
                    duration: root.effectiveDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.standard
                }
            }
            Connections {
                target: outputA.videoSink
                enabled: !root._slotAHasFrame || root._slotASize.width <= 0
                function onVideoFrameChanged(): void {
                    const size = outputA.videoSink.videoSize
                    if (size.width > 0 && size.height > 0)
                        root._handleFrame(0, root._playerA(), size)
                }
            }
        }
    }

    Loader {
        id: outputBLoader
        anchors.fill: parent
        active: root._decoderActive
        asynchronous: false
        onLoaded: root._applySource()
        sourceComponent: VideoOutput {
            id: outputB
            anchors.fill: parent
            fillMode: root.fillMode
            visible: opacity > 0
            opacity: root.externalTransitionOwned
                ? (root._slotVisibleExternally(1) ? 1 : 0)
                : (root.activeSlot === 1 ? 1 : 0)
            Behavior on opacity {
                enabled: !root.externalTransitionOwned && Appearance.animationsEnabled
                NumberAnimation {
                    duration: root.effectiveDuration
                    easing.type: Easing.BezierSpline
                    easing.bezierCurve: Appearance.animationCurves.standard
                }
            }
            Connections {
                target: outputB.videoSink
                enabled: !root._slotBHasFrame || root._slotBSize.width <= 0
                function onVideoFrameChanged(): void {
                    const size = outputB.videoSink.videoSize
                    if (size.width > 0 && size.height > 0)
                        root._handleFrame(1, root._playerB(), size)
                }
            }
        }
    }

    // No audioOutput is assigned, so wallpapers stay silent. Loaders destroy
    // both multimedia pipelines as soon as source becomes empty; video->video
    // switches keep them resident so the existing two-slot crossfade is intact.
    Loader {
        id: playerALoader
        active: root._decoderActive
        asynchronous: false
        onLoaded: root._applySource()
        sourceComponent: MediaPlayer {
            videoOutput: outputALoader.item
            loops: MediaPlayer.Infinite
            onSourceChanged: {
                root._slotAHasFrame = false
                root._slotASize = Qt.size(0, 0)
                root._syncPlayback()
            }
            onErrorOccurred: (_error, _errorString) => {
                if (root.externalTransitionOwned && String(source))
                    root.slotMediaError(String(source))
            }
            onMediaStatusChanged: {
                if (root.externalTransitionOwned && mediaStatus === MediaPlayer.InvalidMedia && String(source))
                    root.slotMediaError(String(source))
            }
        }
    }

    Loader {
        id: playerBLoader
        active: root._decoderActive
        asynchronous: false
        onLoaded: root._applySource()
        sourceComponent: MediaPlayer {
            videoOutput: outputBLoader.item
            loops: MediaPlayer.Infinite
            onSourceChanged: {
                root._slotBHasFrame = false
                root._slotBSize = Qt.size(0, 0)
                root._syncPlayback()
            }
            onErrorOccurred: (_error, _errorString) => {
                if (root.externalTransitionOwned && String(source))
                    root.slotMediaError(String(source))
            }
            onMediaStatusChanged: {
                if (root.externalTransitionOwned && mediaStatus === MediaPlayer.InvalidMedia && String(source))
                    root.slotMediaError(String(source))
            }
        }
    }
}
