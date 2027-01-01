pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Shapes
import Quickshell
import Quickshell.Wayland
import qs.services
import qs.modules.common
import qs.modules.common.functions

Item {
    id: root
    objectName: "pacmanWorkspaceStrip"
    clip: root.effectMode !== "idle"

    property int workspaceCount: 1
    property int activeSlot: 0
    property var workspaceOccupied: []
    property real slotSize: 26
    property real activeMargin: 2
    property bool vertical: false
    property real contentRotation: 0
    property color indicatorColor: Appearance.colors.colPrimary
    property color inactiveColor: Appearance.colors.colOnLayer1Inactive
    property bool showNumbers: false
    property int idleTimeoutSeconds: 12
    property bool idleStateOverride: false
    property int idleScheduleOverrideMs: 0

    readonly property int clampedActiveSlot: Math.max(0, Math.min(Math.max(1, root.workspaceCount) - 1, root.activeSlot))
    readonly property real pacSize: Math.max(root.slotSize < 14 ? Math.max(4, Math.floor(root.slotSize * 0.8)) : 12, Math.round((root.slotSize - root.activeMargin * 2) / 2) * 2)
    readonly property real pacHalf: root.pacSize * 0.5
    readonly property real ghostWidth: Math.max(Math.min(10, root.slotSize), Math.round(root.pacSize * 0.84))
    readonly property real ghostHeight: Math.max(Math.min(11, root.slotSize), Math.round(root.pacSize * 0.94))
    readonly property real pelletSize: Math.max(4, Math.round(root.slotSize * 0.22))
    readonly property real axisSpan: root.slotSize * Math.max(1, root.workspaceCount)

    readonly property bool animationActive: root.visible
        && (root.QsWindow.window?.visible ?? root.Window.window?.visible ?? true)
        && Appearance.animationsEnabled
        && !GameMode.active
        && !Appearance.lowPowerMode

    property bool _readyForMotion: false
    property int _prevSlot: -1
    property int travelDir: 1
    property bool workspaceTransitChomp: false
    property int _transitId: 0
    property int _transitFromSlot: -1
    property int _transitToSlot: -1
    property real _transitStartPos: -1
    property bool _transitActive: false
    property bool _transitDestWasGhost: false
    property bool _transitDestWasPellet: false
    property int _resetEatSeq: 0
    property real _pacGulpScale: 1.0
    property int _eatenGhostCount: 0
    property int _eatenPelletCount: 0
    property string effectMode: "idle" // "idle" | "chase" | "flee"
    property int effectGhostSlot: -1
    property bool effectLungeActive: false
    property real _ghostPhase: 0
    property real _chaseProgress: 0
    property bool _chaseAnimRunning: false
    property string _lastEffectKind: ""
    property bool _fallbackIdle: false
    property int _idleChaseCount: 0
    readonly property int _maxConsecutiveIdleChases: 3

    property bool stripHovered: false
    property bool _chompBurstActive: true
    readonly property bool _anyHovered: root.stripHovered || stripHoverHandler.hovered
    readonly property bool fastChomp: root.workspaceTransitChomp || root.effectMode !== "idle"
    readonly property bool motionActive: root.animationActive
        && (root._chompBurstActive || root.fastChomp || root._anyHovered)

    readonly property bool _waylandIdleSupported: Quickshell.env("QT_QPA_PLATFORM") !== "offscreen"
        && String(Quickshell.env("WAYLAND_DISPLAY") ?? "").length > 0
    readonly property bool _waylandIdleMonitorLive: Boolean(idleMonitorLoader.item && idleMonitorLoader.item.enabled)
    readonly property bool isMachineIdle: root.idleStateOverride
        || (root._waylandIdleMonitorLive ? Boolean(idleMonitorLoader.item.isIdle) : root._fallbackIdle)

    function _syncBurstTimer(): void {
        if (root.animationActive && root._chompBurstActive && !root.fastChomp && !root._anyHovered) {
            if (!chompIdleSettleTimer.running)
                chompIdleSettleTimer.restart()
        } else {
            chompIdleSettleTimer.stop()
        }
    }

    function _syncFallbackIdleTimer(): void {
        const shouldRun = root.animationActive && !root._waylandIdleMonitorLive
            && !root.idleStateOverride && !root._fallbackIdle
            && !root._anyHovered && !root.workspaceTransitChomp && !root.showNumbers
        if (shouldRun) {
            if (!fallbackIdleTimer.running)
                fallbackIdleTimer.restart()
        } else {
            fallbackIdleTimer.stop()
        }
    }

    function _syncIdleScheduleTimer(initialBurst: bool, forceRestart: bool): void {
        const pausedForDeepIdle = root.idleScheduleOverrideMs === 0
            && root._idleChaseCount >= root._maxConsecutiveIdleChases
        const shouldRun = root.animationActive && root.hasOccupiedSubWorkspaces
            && root.isMachineIdle && root.effectMode === "idle" && !root.showNumbers
            && !pausedForDeepIdle
        if (!shouldRun) {
            microEffectScheduleTimer.stop()
            return
        }
        if (forceRestart || !microEffectScheduleTimer.running) {
            microEffectScheduleTimer.interval = root._nextIdleInterval(initialBurst)
            microEffectScheduleTimer.restart()
        }
    }

    function _triggerChompBurst(): void {
        root._chompBurstActive = true
        if (root.animationActive && !root.fastChomp && !root._anyHovered)
            chompIdleSettleTimer.restart()
        else
            chompIdleSettleTimer.stop()
    }

    function _noteUserActivity(): void {
        root._idleChaseCount = 0
        root._fallbackIdle = false
        fallbackIdleTimer.stop()
        root._syncFallbackIdleTimer()
        root._syncIdleScheduleTimer(true, false)
    }

    function _clamp01(v: real): real {
        return Math.max(0, Math.min(1, v))
    }

    function _smooth(u: real): real {
        const t = root._clamp01(u)
        return t * t * (3 - 2 * t)
    }

    function _seg(p: real, a: real, b: real): real {
        if (b <= a)
            return p >= b ? 1 : 0
        return root._smooth((p - a) / (b - a))
    }

    function _lerp(a: real, b: real, t: real): real {
        return a + (b - a) * t
    }

    function _nextIdleInterval(initialBurst: bool): int {
        if (root.idleScheduleOverrideMs > 0)
            return root.idleScheduleOverrideMs
        if (initialBurst || root._idleChaseCount === 0)
            return 2000 + Math.floor(Math.random() * 2000)
        if (root._idleChaseCount === 1)
            return 11000 + Math.floor(Math.random() * 9000)
        return 30000 + Math.floor(Math.random() * 15000)
    }

    HoverHandler {
        id: stripHoverHandler
        acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
    }

    Loader {
        id: idleMonitorLoader
        active: root.animationActive && root._waylandIdleSupported
        sourceComponent: Component {
            IdleMonitor {
                enabled: true
                timeout: Math.max(1, root.idleTimeoutSeconds)
                respectInhibitors: false
            }
        }
    }

    Timer {
        id: fallbackIdleTimer
        interval: Math.max(1000, root.idleTimeoutSeconds * 1000)
        repeat: false
        onTriggered: root._fallbackIdle = true
    }

    readonly property bool hasOccupiedSubWorkspaces: {
        const occ = root.workspaceOccupied || []
        for (let i = 0; i < root.workspaceCount; ++i) {
            if (i !== root.clampedActiveSlot && Boolean(occ[i]))
                return true
        }
        return false
    }

    readonly property int powerPelletSlot: {
        if (root.effectMode !== "chase")
            return -1
        const occ = root.workspaceOccupied || []
        const dir = root._chaseDir
        let bestSlot = -1
        let bestDist = 999999
        let bestAhead = false
        for (let i = 0; i < root.workspaceCount; ++i) {
            if (i === root.clampedActiveSlot || Boolean(occ[i]))
                continue
            const d = Math.abs(i - root.clampedActiveSlot)
            const ahead = (i - root.clampedActiveSlot) * dir > 0
            if (d < bestDist || (d === bestDist && ahead && !bestAhead)) {
                bestDist = d
                bestSlot = i
                bestAhead = ahead
            }
        }
        return bestSlot
    }

    // Corridor geometry & collision-free cyclic off-edge tunnel pursuit shared by Pacman & Ghosts
    readonly property real _pacMin: root.pacHalf + 1
    readonly property real _pacMax: Math.max(root._pacMin, root.axisSpan - root.pacHalf - 1)
    readonly property real _pacHome: root.slotCenterAxis(root.clampedActiveSlot)
    readonly property int _towardGhost: (root.effectGhostSlot > root.clampedActiveSlot) ? 1 : -1
    readonly property int _chaseDir: root.effectMode === "flee" ? -root._towardGhost : root._towardGhost
    readonly property real _tunnelPad: Math.max(root.pacHalf, root.ghostWidth * 0.5, root.ghostHeight * 0.5) + 2
    readonly property real _trackSpan: root.axisSpan + root._tunnelPad * 2

    function _wrapTrack(pos: real): real {
        const span = Math.max(1, root._trackSpan)
        const offset = pos + root._tunnelPad
        return (((offset % span) + span) % span) - root._tunnelPad
    }

    function _minCyclicActorGap(slotIdx: int): real {
        const span = Math.max(1, root._trackSpan)
        const pacHome = root._pacHome
        const occ = root.workspaceOccupied || []
        let minGap = span
        for (let i = 0; i < root.workspaceCount; ++i) {
            if (i === root.clampedActiveSlot)
                continue
            if (!Boolean(occ[i]) && i !== root.effectGhostSlot && i !== slotIdx)
                continue
            const gHome = root.slotCenterAxis(i)
            const fwd = (((gHome - pacHome) % span) + span) % span
            const back = span - fwd
            const gap = Math.min(fwd, back)
            if (gap < minGap)
                minGap = gap
        }
        return minGap
    }

    function _pacChaseLap(): real {
        const p = root._chaseProgress
        if (root.effectMode === "chase")
            return root._seg(p, 0.04, 0.90)
        if (root.effectMode === "flee")
            return root._seg(p, 0.06, 0.92)
        return 0
    }

    function _ghostChaseLap(slotIdx: int): real {
        const p = root._chaseProgress
        const pacLap = root._pacChaseLap()
        if (root.effectMode !== "flee" && root.effectMode !== "chase")
            return 0
        const span = Math.max(1, root._trackSpan)
        const minGap = root._minCyclicActorGap(slotIdx)
        const minCenterSep = root.pacHalf + Math.max(root.ghostWidth, root.ghostHeight) * 0.5 + 1
        const maxDeltaPx = Math.max(0, Math.min(minGap * 0.34, minGap - minCenterSep))
        const maxDeltaFrac = maxDeltaPx / span
        if (root.effectMode === "flee") {
            const leadScale = Math.min(1.0, maxDeltaFrac / 0.105)
            const ghostEarly = root._seg(p, 0.00, 0.86)
            return pacLap + leadScale * (ghostEarly - pacLap)
        }
        const closeScale = Math.min(1.0, maxDeltaFrac / 0.09)
        const ghostBase = root._seg(p, 0.08, 0.96)
        return pacLap - closeScale * Math.max(0.0, pacLap - ghostBase)
    }

    readonly property int effectiveFacingDir: {
        if ((root.effectMode === "chase" || root.effectMode === "flee")
                && root.effectGhostSlot >= 0 && root.effectGhostSlot !== root.clampedActiveSlot)
            return root._chaseDir
        return root.travelDir
    }

    readonly property real facingAngle: root.vertical
        ? (root.effectiveFacingDir >= 0 ? 90 : -90)
        : (root.effectiveFacingDir >= 0 ? 0 : 180)

    function computePacCenterAlong(): real {
        const home = root._pacHome
        if (!root.effectLungeActive || root.effectMode === "idle"
                || root.effectGhostSlot < 0 || root.effectGhostSlot === root.clampedActiveSlot)
            return Math.max(root._pacMin, Math.min(root._pacMax, home))
        const lap = root._pacChaseLap()
        return root._wrapTrack(home + root._chaseDir * lap * root._trackSpan)
    }

    function isCounterChaseGhost(slotIdx: int): bool {
        if (root.effectMode !== "chase" || root.effectGhostSlot < 0 || slotIdx === root.clampedActiveSlot)
            return false
        return (slotIdx - root.clampedActiveSlot) * root._chaseDir < 0
    }

    function _counterGhostLap(): real {
        return root._seg(root._chaseProgress, 0.00, 0.78)
    }

    function computeGhostCenterAlong(slotIdx: int, rank: int, minBound: real, maxBound: real): real {
        const home = root.slotCenterAxis(slotIdx)
        if (!root.effectLungeActive || root.effectMode === "idle"
                || root.effectGhostSlot < 0 || root.effectGhostSlot === root.clampedActiveSlot)
            return Math.max(minBound, Math.min(maxBound, home))
        if (root.isCounterChaseGhost(slotIdx)) {
            const oppLap = root._counterGhostLap()
            return root._wrapTrack(home - root._chaseDir * oppLap * root._trackSpan)
        }
        const lap = root._ghostChaseLap(slotIdx)
        return root._wrapTrack(home + root._chaseDir * lap * root._trackSpan)
    }

    function nearestOccupiedSlot(): int {
        const occ = root.workspaceOccupied || []
        let bestSlot = -1
        let bestDist = 999999
        for (let i = 0; i < root.workspaceCount; ++i) {
            if (i === root.clampedActiveSlot || !Boolean(occ[i]))
                continue
            const d = Math.abs(i - root.clampedActiveSlot)
            if (d < bestDist) {
                bestDist = d
                bestSlot = i
            }
        }
        return bestSlot
    }

    function pickEffectGhostSlot(preferredDir: int): int {
        const occ = root.workspaceOccupied || []
        let leftSlot = -1
        let leftDist = 999999
        let rightSlot = -1
        let rightDist = 999999
        for (let i = 0; i < root.workspaceCount; ++i) {
            if (i === root.clampedActiveSlot || !Boolean(occ[i]))
                continue
            const d = Math.abs(i - root.clampedActiveSlot)
            if (i < root.clampedActiveSlot && d < leftDist) {
                leftDist = d
                leftSlot = i
            } else if (i > root.clampedActiveSlot && d < rightDist) {
                rightDist = d
                rightSlot = i
            }
        }
        if (leftSlot >= 0 && rightSlot >= 0) {
            if (preferredDir < 0) return leftSlot
            if (preferredDir > 0) return rightSlot
            return Math.random() < 0.5 ? leftSlot : rightSlot
        }
        return leftSlot >= 0 ? leftSlot : rightSlot
    }

    function markInitialized(): void {
        if (!_readyForMotion)
            initMotionTimer.restart()
    }

    function triggerMicroEffect(kind: string): bool {
        return root.triggerMicroEffectInDir(kind, 0)
    }

    function triggerMicroEffectInDir(kind: string, preferredDir: int): bool {
        if (!root.animationActive || root.showNumbers || !root.hasOccupiedSubWorkspaces)
            return false
        if (kind !== "chase" && kind !== "flee")
            return false
        const target = root.pickEffectGhostSlot(preferredDir)
        if (target < 0)
            return false
        chaseProgressAnim.stop()
        transitChompTimer.stop()
        root.workspaceTransitChomp = false
        root._transitActive = false
        root._resetEatSeq += 1
        root._chaseProgress = 0
        root.effectGhostSlot = target
        root._lastEffectKind = kind
        root.effectMode = kind
        root.effectLungeActive = true
        root._chaseAnimRunning = true
        chaseProgressAnim.restart()
        return true
    }

    function _triggerPacGulp(): void {
        if (!root.animationActive || root.showNumbers)
            return
        pacGulpAnim.restart()
    }

    function cancelMicroEffect(): void {
        chaseProgressAnim.stop()
        transitChompTimer.stop()
        pacGulpAnim.stop()
        root._chaseProgress = 0
        root._pacGulpScale = 1.0
        root.workspaceTransitChomp = false
        root._transitActive = false
        root._transitFromSlot = -1
        root._transitToSlot = -1
        root._transitStartPos = -1
        root._transitDestWasGhost = false
        root._transitDestWasPellet = false
        root.effectLungeActive = false
        root.effectMode = "idle"
        root.effectGhostSlot = -1
        root._chaseAnimRunning = false
        root._resetEatSeq += 1
        root._noteUserActivity()
    }

    function slotCenterAxis(slotIdx: int): real {
        return (slotIdx + 0.5) * root.slotSize
    }

    function ghostPaletteColor(occupiedRank: int): color {
        const idx = Math.max(0, occupiedRank) % 4
        if (idx === 0) return Appearance.colors.colSecondary
        if (idx === 1) return Appearance.colors.colTertiary
        if (idx === 2) return ColorUtils.mix(Appearance.colors.colPrimary, Appearance.colors.colTertiary, 0.5)
        return ColorUtils.mix(Appearance.colors.colError, Appearance.colors.colSecondary, 0.45)
    }

    function occupiedRankForSlot(slotIdx: int): int {
        const occ = root.workspaceOccupied || []
        let rank = 0
        for (let i = 0; i < slotIdx && i < occ.length; ++i) {
            if (i !== root.clampedActiveSlot && Boolean(occ[i]))
                rank++
        }
        return rank
    }

    onClampedActiveSlotChanged: {
        const nextSlot = root.clampedActiveSlot
        const prev = root._prevSlot
        root._prevSlot = nextSlot
        if (!root._readyForMotion || prev < 0)
            return
        if (prev !== nextSlot) {
            const destWasOccupied = Boolean((root.workspaceOccupied || [])[nextSlot])
            const liveStartPos = pacmanBody.liveCenterAlong
            const physFrom = (root._transitActive && root.slotSize > 0)
                ? Math.max(0, Math.min(Math.max(1, root.workspaceCount) - 1, Math.round(liveStartPos / root.slotSize - 0.5)))
                : prev
            root.travelDir = nextSlot > prev ? 1 : -1
            root.cancelMicroEffect()
            if (root.animationActive && !root.showNumbers && physFrom !== nextSlot) {
                root._transitFromSlot = physFrom
                root._transitToSlot = nextSlot
                root._transitStartPos = liveStartPos
                root._transitDestWasGhost = destWasOccupied
                root._transitDestWasPellet = !destWasOccupied
                root._transitId += 1
                root._transitActive = true
                root.workspaceTransitChomp = true
                transitChompTimer.restart()
                root._triggerChompBurst()
            }
        }
    }

    on_AnyHoveredChanged: {
        if (root._anyHovered) {
            root._noteUserActivity()
            if (root.animationActive)
                root._triggerChompBurst()
        } else {
            root._syncBurstTimer()
            root._syncFallbackIdleTimer()
            root._syncIdleScheduleTimer(true, false)
        }
    }

    onFastChompChanged: {
        root._syncBurstTimer()
        Qt.callLater(() => {
            if (chompAnim.running)
                chompAnim.restart()
            if (ghostPhaseAnim.running)
                ghostPhaseAnim.restart()
        })
    }

    onWorkspaceTransitChompChanged: root._syncFallbackIdleTimer()

    onShowNumbersChanged: {
        if (root.showNumbers)
            root.cancelMicroEffect()
        root._syncFallbackIdleTimer()
        root._syncIdleScheduleTimer(false, false)
    }

    onAnimationActiveChanged: {
        if (!root.animationActive)
            root.cancelMicroEffect()
        root._syncBurstTimer()
        root._syncFallbackIdleTimer()
        root._syncIdleScheduleTimer(false, false)
    }

    onHasOccupiedSubWorkspacesChanged: {
        if (!root.hasOccupiedSubWorkspaces && root.effectMode !== "idle")
            root.cancelMicroEffect()
        root._syncIdleScheduleTimer(false, false)
    }

    onWorkspaceOccupiedChanged: {
        if (root.effectMode !== "idle") {
            const occ = root.workspaceOccupied || []
            if (root.effectGhostSlot < 0 || root.effectGhostSlot >= root.workspaceCount
                    || root.effectGhostSlot === root.clampedActiveSlot
                    || !Boolean(occ[root.effectGhostSlot])) {
                root.cancelMicroEffect()
            }
        }
        if (root._readyForMotion && root.animationActive && root.hasOccupiedSubWorkspaces)
            root._triggerChompBurst()
        root._syncIdleScheduleTimer(false, false)
    }

    onWorkspaceCountChanged: {
        root.cancelMicroEffect()
        root._resetEatSeq += 1
        if (root._readyForMotion && root.animationActive)
            root._triggerChompBurst()
    }

    on_WaylandIdleMonitorLiveChanged: root._syncFallbackIdleTimer()

    onIdleStateOverrideChanged: {
        root._syncFallbackIdleTimer()
        root._syncIdleScheduleTimer(true, true)
    }

    onIdleScheduleOverrideMsChanged: {
        if (root.isMachineIdle && root.effectMode === "idle")
            root._syncIdleScheduleTimer(true, true)
    }

    onIsMachineIdleChanged: {
        if (!root.isMachineIdle)
            root._idleChaseCount = 0
        root._syncFallbackIdleTimer()
        root._syncIdleScheduleTimer(true, true)
    }

    onEffectModeChanged: {
        if (root.effectMode === "idle")
            root._syncIdleScheduleTimer(false, true)
        else
            microEffectScheduleTimer.stop()
        root._syncBurstTimer()
    }

    Timer {
        id: chompIdleSettleTimer
        interval: 3000
        repeat: false
        onTriggered: root._chompBurstActive = false
    }

    Timer {
        id: initMotionTimer
        interval: 0
        repeat: false
        onTriggered: {
            root._prevSlot = root.clampedActiveSlot
            root._readyForMotion = true
        }
    }

    Component.onCompleted: {
        root._prevSlot = root.clampedActiveSlot
        initMotionTimer.restart()
        root._triggerChompBurst()
        root._syncFallbackIdleTimer()
        root._syncIdleScheduleTimer(true, true)
    }

    Timer {
        id: transitChompTimer
        interval: Math.max(420, Appearance.animation.elementMoveFast.duration + 180)
        repeat: false
        onTriggered: {
            root.workspaceTransitChomp = false
            root._transitActive = false
        }
    }

    SequentialAnimation {
        id: pacGulpAnim
        NumberAnimation {
            target: root
            property: "_pacGulpScale"
            from: 1.0
            to: 1.16
            duration: 65
            easing.type: Easing.OutQuad
        }
        NumberAnimation {
            target: root
            property: "_pacGulpScale"
            from: 1.16
            to: 1.0
            duration: 115
            easing.type: Easing.OutCubic
        }
    }

    Timer {
        id: microEffectScheduleTimer
        interval: root._nextIdleInterval(true)
        repeat: false
        onTriggered: {
            if (!root.animationActive || !root.hasOccupiedSubWorkspaces || !root.isMachineIdle || root.showNumbers)
                return
            let nextKind
            if (root._lastEffectKind === "chase")
                nextKind = Math.random() < 0.75 ? "flee" : "chase"
            else if (root._lastEffectKind === "flee")
                nextKind = Math.random() < 0.75 ? "chase" : "flee"
            else
                nextKind = Math.random() < 0.5 ? "chase" : "flee"
            if (root.triggerMicroEffect(nextKind) && root.idleScheduleOverrideMs === 0)
                root._idleChaseCount += 1
        }
    }

    NumberAnimation {
        id: chaseProgressAnim
        target: root
        property: "_chaseProgress"
        from: 0
        to: 1
        duration: 3400
        easing.type: Easing.Linear
        onStarted: root._chaseAnimRunning = true
        onFinished: {
            root._chaseProgress = 0
            root.effectLungeActive = false
            root.effectMode = "idle"
            root.effectGhostSlot = -1
            root._chaseAnimRunning = false
            root._resetEatSeq += 1
        }
    }

    SequentialAnimation {
        id: chompAnim
        running: root.motionActive
        loops: Animation.Infinite
        onRunningChanged: {
            if (!running)
                pacmanBody.mouthAngle = 22
        }
        NumberAnimation {
            target: pacmanBody
            property: "mouthAngle"
            from: 6
            to: 36
            duration: root.fastChomp ? 85 : 210
            easing.type: Easing.InOutSine
        }
        NumberAnimation {
            target: pacmanBody
            property: "mouthAngle"
            from: 36
            to: 6
            duration: root.fastChomp ? 85 : 210
            easing.type: Easing.InOutSine
        }
    }

    NumberAnimation {
        id: ghostPhaseAnim
        target: root
        property: "_ghostPhase"
        from: 0
        to: 1
        duration: root.fastChomp ? 280 : 620
        loops: Animation.Infinite
        running: root.motionActive && root.hasOccupiedSubWorkspaces
        onRunningChanged: {
            if (!running)
                root._ghostPhase = 0
        }
    }

    Repeater {
        id: slotRepeater
        model: Math.max(0, root.workspaceCount)
        delegate: Item {
            id: slotDelegate
            required property int index
            readonly property bool isActive: index === root.clampedActiveSlot
            readonly property bool isOccupied: Boolean((root.workspaceOccupied || [])[index])
            readonly property bool isGhost: !isActive && isOccupied
            readonly property bool isPellet: !isActive && !isOccupied
            readonly property real baseCenterAlong: root.slotCenterAxis(index)
            readonly property real centerCross: (root.vertical ? root.width : root.height) * 0.5
            x: root.vertical ? (centerCross - width * 0.5) : (baseCenterAlong - width * 0.5)
            y: root.vertical ? (baseCenterAlong - height * 0.5) : (centerCross - height * 0.5)
            width: root.slotSize
            height: root.slotSize

            readonly property bool inTransitPath: {
                if (!root._transitActive || root._transitFromSlot < 0 || root._transitToSlot < 0)
                    return false
                const dir = root._transitToSlot > root._transitFromSlot ? 1 : -1
                return dir > 0
                    ? (index > root._transitFromSlot && index <= root._transitToSlot)
                    : (index < root._transitFromSlot && index >= root._transitToSlot)
            }
            readonly property bool isTransitGhostTarget: inTransitPath
                && ((index === root._transitToSlot) ? root._transitDestWasGhost : slotDelegate.isGhost)
            readonly property bool isTransitPelletTarget: slotDelegate.isDestPelletTransit

            property int _eatenTransitId: -1
            property int _eatenPelletTransitId: -1
            property bool _eatenDestination: false
            property bool idleChaseEaten: false
            property real _eatCenterAlong: -1
            property bool ghostEatenActive: false
            property bool ghostBodyEaten: false
            property real eatBurstProgress: 0
            property real eatenEyesProgress: 0
            readonly property bool _isCounterChase: slotDelegate.isGhost
                && root.effectLungeActive && root.isCounterChaseGhost(slotDelegate.index)
            readonly property real _counterOppLap: _isCounterChase ? root._counterGhostLap() : 0
            readonly property bool _counterPacCollision: {
                if (!slotDelegate._isCounterChase)
                    return false
                if (root._chaseProgress <= 0.02 || root._chaseProgress >= 0.76)
                    return false
                const pacPos = pacmanBody.centerAlong
                const gPos = ghostActor.clampedAlongCenter
                if (pacPos < -root.pacHalf * 0.35 || pacPos > root.axisSpan + root.pacHalf * 0.35)
                    return false
                const span = Math.max(1, root._trackSpan)
                const rawDiff = Math.abs(pacPos - gPos)
                const cycDist = Math.min(rawDiff, span - rawDiff)
                return cycDist <= root.pacHalf + Math.max(root.ghostWidth, root.ghostHeight) * 0.55
            }
            readonly property bool wasEatenThisTransit: _eatenTransitId === root._transitId && root._transitId > 0
            readonly property bool wasPelletEatenThisTransit: _eatenPelletTransitId === root._transitId && root._transitId > 0
            readonly property bool isDestPelletTransit: slotDelegate.index === root._transitToSlot
                && root._transitActive
                && root._transitDestWasPellet
                && slotDelegate._inPhysicalSweep
            readonly property bool isDestWaitingPellet: slotDelegate.isDestPelletTransit
                && !slotDelegate.wasPelletEatenThisTransit
            readonly property bool _transitPelletEaten: root.effectMode === "idle"
                && root._transitActive && slotDelegate.wasPelletEatenThisTransit
            readonly property bool _chasePelletEaten: {
                if (!root.effectLungeActive || root.effectMode === "idle"
                        || root.effectGhostSlot < 0 || root.effectGhostSlot === root.clampedActiveSlot)
                    return false
                if (!slotDelegate.isPellet)
                    return false
                if (root._chaseProgress >= 0.93)
                    return false
                const lap = root._pacChaseLap()
                if (lap <= 0.0001)
                    return false
                const span = Math.max(1, root._trackSpan)
                const dir = root._chaseDir
                const rawDelta = (slotDelegate.baseCenterAlong - root._pacHome) * dir
                const distAhead = ((rawDelta % span) + span) % span
                if (distAhead <= 0.001)
                    return false
                const traveled = lap * span
                const eatMargin = root.pacHalf * 0.35
                return traveled >= distAhead - eatMargin
            }
            on_ChasePelletEatenChanged: {
                if (slotDelegate._chasePelletEaten) {
                    root._eatenPelletCount += 1
                    if (root.effectMode === "chase" || root.effectMode === "flee")
                        root._triggerPacGulp()
                }
            }
            readonly property bool isTransitThreatened: slotDelegate.isTransitGhostTarget
                && !slotDelegate.wasEatenThisTransit
                && !slotDelegate.ghostEatenActive
                && slotDelegate._inPhysicalSweep
            readonly property bool _inPhysicalSweep: {
                if (!root._transitActive || !slotDelegate.inTransitPath)
                    return false
                if (root._transitStartPos < 0)
                    return true
                const dir = root._transitToSlot > root._transitFromSlot ? 1 : -1
                const slotPos = slotDelegate.baseCenterAlong
                const reachMargin = root.slotSize * 0.42
                return dir > 0
                    ? (root._transitStartPos <= slotPos + reachMargin)
                    : (root._transitStartPos >= slotPos - reachMargin)
            }
            readonly property bool _pacReachedSlot: {
                if (!root._transitActive || !slotDelegate.inTransitPath || !slotDelegate._inPhysicalSweep)
                    return false
                const dir = root._transitToSlot > root._transitFromSlot ? 1 : -1
                const pacPos = pacmanBody.liveCenterAlong
                const slotPos = slotDelegate.baseCenterAlong
                const reachMargin = root.slotSize * 0.42
                return dir > 0 ? (pacPos >= slotPos - reachMargin) : (pacPos <= slotPos + reachMargin)
            }

            function _maybeTriggerEat(): void {
                if (!root.animationActive || root.showNumbers || !root._transitActive)
                    return
                if (!slotDelegate._pacReachedSlot)
                    return
                if (slotDelegate.isTransitGhostTarget && !slotDelegate.wasEatenThisTransit)
                    slotDelegate.triggerGhostEaten()
                if (slotDelegate.isTransitPelletTarget && !slotDelegate.wasPelletEatenThisTransit)
                    slotDelegate.triggerPelletEaten()
            }

            function triggerPelletEaten(): void {
                if (!root.animationActive || root.showNumbers)
                    return
                slotDelegate._eatenPelletTransitId = root._transitId
                root._eatenPelletCount += 1
            }

            function resetGhostEat(): void {
                ghostEatAnim.stop()
                idleChaseEatAnim.stop()
                slotDelegate._eatenPelletTransitId = -1
                slotDelegate.idleChaseEaten = false
                slotDelegate._eatCenterAlong = -1
                slotDelegate.ghostEatenActive = false
                slotDelegate.ghostBodyEaten = false
                slotDelegate.eatBurstProgress = 0
                slotDelegate.eatenEyesProgress = 0
                slotDelegate._eatenDestination = false
            }

            function triggerGhostEaten(): void {
                if (!root.animationActive || root.showNumbers)
                    return
                slotDelegate._eatenTransitId = root._transitId
                slotDelegate._eatenDestination = (slotDelegate.index === root._transitToSlot)
                slotDelegate._eatCenterAlong = slotDelegate.baseCenterAlong
                slotDelegate.ghostEatenActive = true
                slotDelegate.ghostBodyEaten = true
                slotDelegate.eatBurstProgress = 0
                slotDelegate.eatenEyesProgress = 0
                root._eatenGhostCount += 1
                root._triggerPacGulp()
                ghostEatAnim.restart()
            }

            function triggerIdleChaseEaten(posAlong: real): void {
                if (!root.animationActive || root.showNumbers || slotDelegate.idleChaseEaten)
                    return
                slotDelegate.idleChaseEaten = true
                slotDelegate._eatenDestination = false
                slotDelegate._eatCenterAlong = Math.max(
                    root.slotSize * 0.35,
                    Math.min(root.axisSpan - root.slotSize * 0.35, posAlong)
                )
                slotDelegate.ghostEatenActive = true
                slotDelegate.ghostBodyEaten = true
                slotDelegate.eatBurstProgress = 0
                slotDelegate.eatenEyesProgress = 0
                root._eatenGhostCount += 1
                root._triggerPacGulp()
                idleChaseEatAnim.restart()
            }

            on_CounterPacCollisionChanged: {
                if (slotDelegate._counterPacCollision && !slotDelegate.idleChaseEaten)
                    slotDelegate.triggerIdleChaseEaten((pacmanBody.centerAlong + ghostActor.clampedAlongCenter) * 0.5)
            }

            readonly property bool _counterRespawnReady: slotDelegate.idleChaseEaten
                && slotDelegate._counterOppLap >= 0.985
                && root._chaseProgress >= 0.93
            on_CounterRespawnReadyChanged: {
                if (slotDelegate._counterRespawnReady && slotDelegate.ghostBodyEaten)
                    slotDelegate.ghostBodyEaten = false
            }

            on_PacReachedSlotChanged: {
                if (slotDelegate._pacReachedSlot)
                    slotDelegate._maybeTriggerEat()
            }

            Connections {
                target: root
                function on_TransitIdChanged(): void {
                    Qt.callLater(slotDelegate._maybeTriggerEat)
                }
                function on_ResetEatSeqChanged(): void {
                    slotDelegate.resetGhostEat()
                }
                function onAnimationActiveChanged(): void {
                    if (!root.animationActive)
                        slotDelegate.resetGhostEat()
                }
                function onShowNumbersChanged(): void {
                    if (root.showNumbers)
                        slotDelegate.resetGhostEat()
                }
            }

            SequentialAnimation {
                id: ghostEatAnim
                ParallelAnimation {
                    NumberAnimation {
                        target: slotDelegate
                        property: "eatBurstProgress"
                        from: 0
                        to: 1
                        duration: 200
                        easing.type: Easing.OutCubic
                    }
                    NumberAnimation {
                        target: slotDelegate
                        property: "eatenEyesProgress"
                        from: 0
                        to: 0.5
                        duration: 200
                        easing.type: Easing.OutQuad
                    }
                }
                NumberAnimation {
                    target: slotDelegate
                    property: "eatenEyesProgress"
                    from: 0.5
                    to: 1.0
                    duration: 240
                    easing.type: Easing.InOutSine
                }
                ScriptAction {
                    script: slotDelegate.ghostBodyEaten = false
                }
                PauseAnimation {
                    duration: 180
                }
                onFinished: {
                    slotDelegate.ghostEatenActive = false
                    slotDelegate.eatBurstProgress = 0
                    slotDelegate.eatenEyesProgress = 0
                    slotDelegate._eatenDestination = false
                }
            }

            SequentialAnimation {
                id: idleChaseEatAnim
                ParallelAnimation {
                    NumberAnimation {
                        target: slotDelegate
                        property: "eatBurstProgress"
                        from: 0
                        to: 1
                        duration: 240
                        easing.type: Easing.OutCubic
                    }
                    NumberAnimation {
                        target: slotDelegate
                        property: "eatenEyesProgress"
                        from: 0
                        to: 1
                        duration: 480
                        easing.type: Easing.InOutSine
                    }
                }
                onFinished: {
                    slotDelegate.ghostEatenActive = false
                    slotDelegate.eatBurstProgress = 0
                    slotDelegate.eatenEyesProgress = 0
                }
            }

            Rectangle {
                id: pelletDot
                objectName: "pacmanPellet_" + slotDelegate.index
                anchors.centerIn: parent
                visible: slotDelegate.isPellet
                    || slotDelegate.isDestWaitingPellet
                    || (slotDelegate.isDestPelletTransit && opacity > 0.01)
                width: root.pelletSize
                height: root.pelletSize
                radius: width * 0.5
                readonly property bool isPowerPellet: (root.effectMode === "chase" || root.effectMode === "flee")
                    && slotDelegate.isPellet
                    && root._chaseProgress < 0.93
                    && !slotDelegate._chasePelletEaten
                readonly property bool pelletEaten: slotDelegate._chasePelletEaten
                    || (slotDelegate.isDestPelletTransit && slotDelegate._transitPelletEaten)
                scale: pelletEaten ? 0.0 : (isPowerPellet ? 1.55 : 1.0)
                opacity: pelletEaten ? 0.0 : 1.0
                color: isPowerPellet ? Appearance.colors.colTertiary : Qt.alpha(root.inactiveColor, 0.72)

                Behavior on scale {
                    enabled: root.animationActive
                    NumberAnimation {
                        duration: pelletDot.pelletEaten
                            ? 65
                            : (pelletDot.isPowerPellet ? Appearance.animation.elementMoveFast.duration : 180)
                        easing.type: pelletDot.pelletEaten
                            ? Easing.InQuad
                            : (pelletDot.isPowerPellet ? Easing.OutCubic : Easing.OutBack)
                    }
                }
                Behavior on opacity {
                    enabled: root.animationActive
                    NumberAnimation {
                        duration: pelletDot.pelletEaten ? 65 : 160
                        easing.type: Easing.OutCubic
                    }
                }
                Behavior on color {
                    enabled: root.animationActive
                    ColorAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }
            }

            Item {
                id: ghostActor
                objectName: "pacmanGhost_" + slotDelegate.index
                readonly property bool isDestThreatGhost: slotDelegate.index === root._transitToSlot
                    && slotDelegate.isTransitThreatened
                visible: slotDelegate.isGhost || ghostActor.isDestThreatGhost
                width: root.ghostWidth
                height: root.ghostHeight
                rotation: -root.contentRotation

                readonly property bool isFrightened: root.effectMode === "chase"
                readonly property bool isTransitFrightened: slotDelegate.isTransitThreatened && !slotDelegate.ghostBodyEaten
                readonly property bool showFrightenedVisual: isFrightened || isTransitFrightened
                readonly property bool isWarningFlash: isFrightened && root._chaseProgress >= 0.78
                    && (Math.floor(root._chaseProgress * 24) % 2 === 0)
                readonly property int occupiedRank: root.occupiedRankForSlot(slotDelegate.index)
                readonly property color ghostColor: root.ghostPaletteColor(occupiedRank)
                readonly property color effectiveGhostColor: showFrightenedVisual
                    ? (isWarningFlash ? Appearance.colors.colSecondaryContainer : Appearance.colors.colPrimaryContainer)
                    : ghostColor
                readonly property color scleraColor: slotDelegate.ghostBodyEaten
                    ? ColorUtils.ensureReadable(Appearance.colors.colOnLayer0, Appearance.colors.colLayer0Base, 4.5)
                    : (showFrightenedVisual
                        ? ColorUtils.ensureReadable(
                            isWarningFlash ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnPrimaryContainer,
                            effectiveGhostColor,
                            4.5
                        )
                        : ColorUtils.ensureReadable(Appearance.colors.colOnPrimary, effectiveGhostColor, 4.5))
                readonly property color pupilColor: ColorUtils.contrastRatio(Appearance.colors.colLayer0Base, scleraColor) >= 3.0
                    ? Appearance.colors.colLayer0Base
                    : ColorUtils.ensureReadable(Appearance.colors.colOnLayer0, scleraColor, 4.5)

                readonly property bool ghostMotionActive: (slotDelegate.isGhost || ghostActor.isDestThreatGhost) && root.motionActive
                readonly property real _phaseRad: ((root._ghostPhase + slotDelegate.index * 0.29) % 1.0) * Math.PI * 2.0
                readonly property real skirtWave: ghostMotionActive ? Math.sin(_phaseRad) : 0
                readonly property real skirtWaveCos: ghostMotionActive ? Math.cos(_phaseRad) : 0
                readonly property real bobAmplitude: root.effectMode !== "idle" ? 1.8 : (root.workspaceTransitChomp ? 1.5 : 1.15)
                readonly property real bobCross: ghostMotionActive ? (Math.sin(_phaseRad) * bobAmplitude) : 0
                readonly property real bodySwayDeg: ghostMotionActive
                    ? (Math.cos(_phaseRad) * (root.effectMode !== "idle" ? 5.5 : 2.8))
                    : 0
                readonly property real bodySquashX: ghostMotionActive ? (1.0 + 0.035 * skirtWaveCos) : 1.0
                readonly property real bodySquashY: ghostMotionActive ? (1.0 - 0.035 * skirtWaveCos) : 1.0

                readonly property real _alongExtent: (Math.abs(Math.round(root.contentRotation)) % 180 === 90)
                    ? root.ghostHeight : root.ghostWidth
                readonly property real _minBound: _alongExtent * 0.5 + 1
                readonly property real _maxBound: Math.max(_minBound, root.axisSpan - _alongExtent * 0.5 - 1)
                readonly property real clampedAlongCenter: slotDelegate.isGhost
                    ? root.computeGhostCenterAlong(
                        slotDelegate.index,
                        occupiedRank,
                        _minBound,
                        _maxBound
                    )
                    : slotDelegate.baseCenterAlong
                readonly property real clampedAlongOffset: clampedAlongCenter - slotDelegate.baseCenterAlong

                x: (slotDelegate.width - width) * 0.5 + (root.vertical ? bobCross : clampedAlongOffset)
                y: (slotDelegate.height - height) * 0.5 + (root.vertical ? clampedAlongOffset : bobCross)

                Behavior on x {
                    enabled: root.animationActive && root._readyForMotion && !root._chaseAnimRunning && root.effectMode === "idle" && !root.vertical
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }
                Behavior on y {
                    enabled: root.animationActive && root._readyForMotion && !root._chaseAnimRunning && root.effectMode === "idle" && root.vertical
                    NumberAnimation {
                        duration: Appearance.animation.elementMoveFast.duration
                        easing.type: Appearance.animation.elementMoveFast.type
                        easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                    }
                }

                readonly property real _axisRelDir: {
                    if (root.effectMode === "flee")
                        return root._chaseDir
                    if (root.effectMode === "chase") {
                        if (root.isCounterChaseGhost(slotDelegate.index))
                            return slotDelegate.ghostBodyEaten ? -root._chaseDir : root._chaseDir
                        return -root._chaseDir
                    }
                    return root.clampedActiveSlot > slotDelegate.index ? 1 : (root.clampedActiveSlot < slotDelegate.index ? -1 : 0)
                }
                readonly property real _dirLocalX: root.vertical ? 0 : _axisRelDir
                readonly property real _dirLocalY: root.vertical ? _axisRelDir : 0
                readonly property real _rotRad: root.contentRotation * Math.PI / 180.0
                readonly property real _lookSign: (isFrightened && !slotDelegate.ghostBodyEaten) ? -1 : 1
                readonly property real _eyeW: Math.max(3.5, root.ghostWidth * 0.27)
                readonly property real _pupilSize: Math.max(1.8, _eyeW * 0.46)
                readonly property real _maxPupilShift: Math.max(0.3, Math.min(1.2, (_eyeW - _pupilSize) * 0.48))
                readonly property real pupilOffsetX: _lookSign * _maxPupilShift * (_dirLocalX * Math.cos(_rotRad) - _dirLocalY * Math.sin(_rotRad))
                readonly property real pupilOffsetY: _lookSign * _maxPupilShift * (_dirLocalX * Math.sin(_rotRad) + _dirLocalY * Math.cos(_rotRad))

                Item {
                    id: ghostVisual
                    objectName: "pacmanGhostVisual_" + slotDelegate.index
                    anchors.fill: parent
                    property color bodyFillColor: ghostActor.effectiveGhostColor
                    Behavior on bodyFillColor {
                        enabled: root.animationActive && !ghostActor.isWarningFlash
                        ColorAnimation {
                            duration: Appearance.animation.elementMoveFast.duration
                            easing.type: Appearance.animation.elementMoveFast.type
                            easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
                        }
                    }
                    rotation: ghostActor.bodySwayDeg
                    transform: Scale {
                        origin.x: ghostVisual.width * 0.5
                        origin.y: ghostVisual.height * 0.5
                        xScale: ghostActor.bodySquashX
                        yScale: ghostActor.bodySquashY
                    }

                    // Prebuilt static PathQuad ghost silhouettes tessellated once
                    // per size (zero per-frame CurveRenderer CPU re-tessellation,
                    // exact scalloped silhouette, zero overlap double-blending).
                    // Collapses cleanly when eaten by Pacman, leaving iconic floating eyes.
                    Item {
                        id: ghostBodyLayer
                        objectName: "pacmanGhostBody_" + slotDelegate.index
                        anchors.fill: parent
                        opacity: slotDelegate.ghostBodyEaten ? 0 : 1
                        scale: slotDelegate.ghostBodyEaten ? 0.15 : 1.0
                        Behavior on opacity {
                            enabled: root.animationActive
                            NumberAnimation {
                                duration: slotDelegate.ghostBodyEaten ? 70 : 170
                                easing.type: Easing.OutCubic
                            }
                        }
                        Behavior on scale {
                            enabled: root.animationActive
                            NumberAnimation {
                                duration: slotDelegate.ghostBodyEaten ? 70 : 180
                                easing.type: slotDelegate.ghostBodyEaten ? Easing.InBack : Easing.OutBack
                            }
                        }

                        Shape {
                            id: ghostBodyShape
                            anchors.fill: parent
                            visible: !ghostActor.ghostMotionActive
                            preferredRendererType: Shape.CurveRenderer
                            ShapePath {
                                strokeWidth: 0
                                strokeColor: "transparent"
                                fillColor: ghostVisual.bodyFillColor
                                PathMove { x: 0; y: ghostBodyShape.height * 0.46 }
                                PathArc {
                                    x: ghostBodyShape.width
                                    y: ghostBodyShape.height * 0.46
                                    radiusX: ghostBodyShape.width * 0.5
                                    radiusY: ghostBodyShape.height * 0.46
                                    useLargeArc: false
                                    direction: PathArc.Clockwise
                                }
                                PathLine { x: ghostBodyShape.width; y: ghostBodyShape.height * 0.85 }
                                PathQuad {
                                    x: ghostBodyShape.width * (2 / 3)
                                    y: ghostBodyShape.height * 0.85
                                    controlX: ghostBodyShape.width * (5 / 6)
                                    controlY: ghostBodyShape.height * 1.07
                                }
                                PathQuad {
                                    x: ghostBodyShape.width * (1 / 3)
                                    y: ghostBodyShape.height * 0.85
                                    controlX: ghostBodyShape.width * 0.5
                                    controlY: ghostBodyShape.height * 1.07
                                }
                                PathQuad {
                                    x: 0
                                    y: ghostBodyShape.height * 0.85
                                    controlX: ghostBodyShape.width * (1 / 6)
                                    controlY: ghostBodyShape.height * 1.07
                                }
                                PathLine { x: 0; y: ghostBodyShape.height * 0.46 }
                            }
                        }

                        Shape {
                            id: ghostBodyWavePos
                            anchors.fill: parent
                            visible: ghostActor.ghostMotionActive
                            opacity: ghostActor.skirtWave >= 0 ? 1 : 0
                            preferredRendererType: Shape.CurveRenderer
                            ShapePath {
                                strokeWidth: 0
                                strokeColor: "transparent"
                                fillColor: ghostVisual.bodyFillColor
                                PathMove { x: 0; y: ghostBodyWavePos.height * 0.46 }
                                PathArc {
                                    x: ghostBodyWavePos.width
                                    y: ghostBodyWavePos.height * 0.46
                                    radiusX: ghostBodyWavePos.width * 0.5
                                    radiusY: ghostBodyWavePos.height * 0.46
                                    useLargeArc: false
                                    direction: PathArc.Clockwise
                                }
                                PathLine { x: ghostBodyWavePos.width; y: ghostBodyWavePos.height * 0.815 }
                                PathQuad {
                                    x: ghostBodyWavePos.width * (2 / 3)
                                    y: ghostBodyWavePos.height * 0.889
                                    controlX: ghostBodyWavePos.width * (5 / 6)
                                    controlY: ghostBodyWavePos.height * 1.132
                                }
                                PathQuad {
                                    x: ghostBodyWavePos.width * (1 / 3)
                                    y: ghostBodyWavePos.height * 0.811
                                    controlX: ghostBodyWavePos.width * 0.5
                                    controlY: ghostBodyWavePos.height * 1.008
                                }
                                PathQuad {
                                    x: 0
                                    y: ghostBodyWavePos.height * 0.885
                                    controlX: ghostBodyWavePos.width * (1 / 6)
                                    controlY: ghostBodyWavePos.height * 1.132
                                }
                                PathLine { x: 0; y: ghostBodyWavePos.height * 0.46 }
                            }
                        }

                        Shape {
                            id: ghostBodyWaveNeg
                            anchors.fill: parent
                            visible: ghostActor.ghostMotionActive
                            opacity: ghostActor.skirtWave < 0 ? 1 : 0
                            preferredRendererType: Shape.CurveRenderer
                            ShapePath {
                                strokeWidth: 0
                                strokeColor: "transparent"
                                fillColor: ghostVisual.bodyFillColor
                                PathMove { x: 0; y: ghostBodyWaveNeg.height * 0.46 }
                                PathArc {
                                    x: ghostBodyWaveNeg.width
                                    y: ghostBodyWaveNeg.height * 0.46
                                    radiusX: ghostBodyWaveNeg.width * 0.5
                                    radiusY: ghostBodyWaveNeg.height * 0.46
                                    useLargeArc: false
                                    direction: PathArc.Clockwise
                                }
                                PathLine { x: ghostBodyWaveNeg.width; y: ghostBodyWaveNeg.height * 0.885 }
                                PathQuad {
                                    x: ghostBodyWaveNeg.width * (2 / 3)
                                    y: ghostBodyWaveNeg.height * 0.811
                                    controlX: ghostBodyWaveNeg.width * (5 / 6)
                                    controlY: ghostBodyWaveNeg.height * 1.008
                                }
                                PathQuad {
                                    x: ghostBodyWaveNeg.width * (1 / 3)
                                    y: ghostBodyWaveNeg.height * 0.889
                                    controlX: ghostBodyWaveNeg.width * 0.5
                                    controlY: ghostBodyWaveNeg.height * 1.132
                                }
                                PathQuad {
                                    x: 0
                                    y: ghostBodyWaveNeg.height * 0.815
                                    controlX: ghostBodyWaveNeg.width * (1 / 6)
                                    controlY: ghostBodyWaveNeg.height * 1.008
                                }
                                PathLine { x: 0; y: ghostBodyWaveNeg.height * 0.46 }
                            }
                        }
                    }

                    Item {
                        id: normalEyes
                        visible: !ghostActor.showFrightenedVisual || slotDelegate.ghostBodyEaten
                        width: ghostActor.width
                        height: ghostActor.height
                        readonly property real eyeW: Math.max(3.5, ghostActor.width * 0.27)
                        readonly property real eyeH: Math.max(4, ghostActor.height * 0.26)
                        readonly property real pupilSize: Math.max(1.8, eyeW * 0.46)
                        readonly property real eyeY: ghostActor.height * 0.25
                        readonly property real eatenDartX: slotDelegate.ghostBodyEaten
                            ? Math.sin(slotDelegate.eatenEyesProgress * Math.PI * 6) * 2.1 : 0
                        readonly property real eatenBobY: slotDelegate.ghostBodyEaten
                            ? -Math.sin(slotDelegate.eatenEyesProgress * Math.PI) * 1.4 : 0

                        Rectangle {
                            x: ghostActor.width * 0.19 + normalEyes.eatenDartX
                            y: normalEyes.eyeY + normalEyes.eatenBobY
                            width: normalEyes.eyeW
                            height: normalEyes.eyeH
                            radius: width * 0.5
                            color: ghostActor.scleraColor
                            Rectangle {
                                objectName: "pacmanGhostPupilL_" + slotDelegate.index
                                width: normalEyes.pupilSize
                                height: normalEyes.pupilSize
                                radius: width * 0.5
                                color: ghostActor.pupilColor
                                x: (parent.width - width) * 0.5 + ghostActor.pupilOffsetX
                                y: (parent.height - height) * 0.5 + ghostActor.pupilOffsetY
                                Behavior on x {
                                    enabled: root.animationActive && !root._chaseAnimRunning
                                    NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                                }
                                Behavior on y {
                                    enabled: root.animationActive && !root._chaseAnimRunning
                                    NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                                }
                            }
                        }

                        Rectangle {
                            x: ghostActor.width * 0.54 + normalEyes.eatenDartX
                            y: normalEyes.eyeY + normalEyes.eatenBobY
                            width: normalEyes.eyeW
                            height: normalEyes.eyeH
                            radius: width * 0.5
                            color: ghostActor.scleraColor
                            Rectangle {
                                objectName: "pacmanGhostPupilR_" + slotDelegate.index
                                width: normalEyes.pupilSize
                                height: normalEyes.pupilSize
                                radius: width * 0.5
                                color: ghostActor.pupilColor
                                x: (parent.width - width) * 0.5 + ghostActor.pupilOffsetX
                                y: (parent.height - height) * 0.5 + ghostActor.pupilOffsetY
                                Behavior on x {
                                    enabled: root.animationActive && !root._chaseAnimRunning
                                    NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                                }
                                Behavior on y {
                                    enabled: root.animationActive && !root._chaseAnimRunning
                                    NumberAnimation { duration: 90; easing.type: Easing.OutCubic }
                                }
                            }
                        }
                    }

                    Item {
                        id: frightenedEyes
                        visible: ghostActor.showFrightenedVisual && !slotDelegate.ghostBodyEaten
                        width: ghostActor.width
                        height: ghostActor.height
                        readonly property real dotSize: Math.max(2, ghostActor.width * 0.14)

                        Rectangle {
                            x: ghostActor.width * 0.26
                            y: ghostActor.height * 0.30
                            width: frightenedEyes.dotSize
                            height: frightenedEyes.dotSize
                            radius: width * 0.5
                            color: ghostActor.scleraColor
                        }

                        Rectangle {
                            x: ghostActor.width * 0.60
                            y: ghostActor.height * 0.30
                            width: frightenedEyes.dotSize
                            height: frightenedEyes.dotSize
                            radius: width * 0.5
                            color: ghostActor.scleraColor
                        }
                    }

                    Shape {
                        id: frightenedMouth
                        objectName: "pacmanGhostMouth_" + slotDelegate.index
                        visible: ghostActor.showFrightenedVisual && !slotDelegate.ghostBodyEaten
                        anchors.horizontalCenter: parent.horizontalCenter
                        readonly property real chatter: ghostActor.skirtWave * height * 0.16
                        y: Math.round(ghostActor.height * 0.56) + chatter * 0.35
                        width: Math.max(6, Math.round(ghostActor.width * 0.68))
                        height: Math.max(3, Math.round(ghostActor.height * 0.18))
                        preferredRendererType: Shape.CurveRenderer
                        transform: Scale {
                            origin.x: frightenedMouth.width * 0.5
                            origin.y: frightenedMouth.height * 0.5
                            yScale: 1.0 + ghostActor.skirtWave * 0.32
                        }
                        ShapePath {
                            strokeWidth: Math.max(1.1, ghostActor.width * 0.08)
                            strokeColor: ghostActor.scleraColor
                            fillColor: "transparent"
                            capStyle: ShapePath.RoundCap
                            joinStyle: ShapePath.RoundJoin
                            PathMove { x: 0; y: frightenedMouth.height * 0.62 }
                            PathLine { x: frightenedMouth.width * 0.25; y: frightenedMouth.height * 0.18 }
                            PathLine { x: frightenedMouth.width * 0.50; y: frightenedMouth.height * 0.82 }
                            PathLine { x: frightenedMouth.width * 0.75; y: frightenedMouth.height * 0.18 }
                            PathLine { x: frightenedMouth.width; y: frightenedMouth.height * 0.62 }
                        }
                    }
                }
            }
        }
    }

    Item {
        id: pacmanBody
        objectName: "pacmanActor"
        z: 3
        width: root.pacSize
        height: root.pacSize
        property real mouthAngle: 22
        readonly property real facingAngle: root.facingAngle
        readonly property real baseCenterAlong: root.slotCenterAxis(root.clampedActiveSlot)
        readonly property real centerAlong: root.effectMode === "idle"
            ? Math.max(root._pacMin, Math.min(root._pacMax, root.computePacCenterAlong()))
            : root.computePacCenterAlong()
        readonly property real centerCross: (root.vertical ? root.width : root.height) * 0.5
        readonly property real liveCenterAlong: (root.vertical ? pacmanBody.y : pacmanBody.x)
            + (root.vertical ? pacmanBody.height : pacmanBody.width) * 0.5
        x: (root.vertical ? centerCross : centerAlong) - width * 0.5
        y: (root.vertical ? centerAlong : centerCross) - height * 0.5
        rotation: facingAngle
        scale: root._pacGulpScale

        Behavior on x {
            enabled: root.animationActive && root._readyForMotion && !root._chaseAnimRunning && root.effectMode === "idle" && !root.vertical
            NumberAnimation {
                duration: Appearance.animation.elementMoveFast.duration
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }
        Behavior on y {
            enabled: root.animationActive && root._readyForMotion && !root._chaseAnimRunning && root.effectMode === "idle" && root.vertical
            NumberAnimation {
                duration: Appearance.animation.elementMoveFast.duration
                easing.type: Appearance.animation.elementMoveFast.type
                easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve
            }
        }

        // Subtle power-up halo when chasing with no empty pellet slot (e.g. Cycle columns mode)
        Rectangle {
            id: powerHalo
            objectName: "pacmanPowerHalo"
            anchors.centerIn: parent
            visible: root.effectMode === "chase" && root.powerPelletSlot < 0
            width: Math.min(root.slotSize, pacmanBody.width + 3)
            height: Math.min(root.slotSize, pacmanBody.height + 3)
            radius: width * 0.5
            color: "transparent"
            border.width: 1.5
            border.color: Appearance.colors.colTertiary
            opacity: visible ? (0.55 + 0.35 * Math.sin(root._ghostPhase * Math.PI * 2)) : 0
            scale: visible ? (0.94 + 0.06 * Math.sin(root._ghostPhase * Math.PI * 2)) : 0.85
        }

        Item {
            id: topJawClip
            x: 0
            y: 0
            width: pacmanBody.width
            height: root.pacHalf
            clip: true
            transform: Rotation {
                origin.x: root.pacHalf
                origin.y: root.pacHalf
                angle: -pacmanBody.mouthAngle
            }
            Rectangle {
                id: topJaw
                objectName: "pacmanTopJaw"
                x: 0
                y: 0
                width: pacmanBody.width
                height: pacmanBody.height
                radius: root.pacHalf
                color: root.indicatorColor
            }
        }

        Item {
            id: bottomJawClip
            x: 0
            y: root.pacHalf
            width: pacmanBody.width
            height: root.pacHalf
            clip: true
            transform: Rotation {
                origin.x: root.pacHalf
                origin.y: 0
                angle: pacmanBody.mouthAngle
            }
            Rectangle {
                id: bottomJaw
                objectName: "pacmanBottomJaw"
                x: 0
                y: -root.pacHalf
                width: pacmanBody.width
                height: pacmanBody.height
                radius: root.pacHalf
                color: root.indicatorColor
            }
        }
    }

    // Top-layer arcade eat FX overlay (z: 5 > pacmanBody z: 3) so burst ring,
    // radial sparkles, and retreating destination ghost eyes always render cleanly
    // above Pacman instead of getting hidden behind Pacman's solid disc.
    Repeater {
        id: eatFxOverlayRepeater
        model: Math.max(0, root.workspaceCount)
        delegate: Item {
            id: eatFxLayer
            required property int index
            objectName: "pacmanEatFx_" + eatFxLayer.index
            z: 5
            readonly property int _slotCount: slotRepeater.count
            readonly property var slotItem: (index >= 0 && index < _slotCount) ? slotRepeater.itemAt(index) : null
            readonly property real baseCenterAlong: root.slotCenterAxis(index)
            readonly property real fxCenterAlong: (slotItem && slotItem._eatCenterAlong >= 0)
                ? slotItem._eatCenterAlong : baseCenterAlong
            readonly property real centerCross: (root.vertical ? root.width : root.height) * 0.5
            readonly property real burstProgress: Number(slotItem?.eatBurstProgress ?? 0)
            readonly property real eyesProgress: Number(slotItem?.eatenEyesProgress ?? 0)
            x: root.vertical ? (centerCross - width * 0.5) : (fxCenterAlong - width * 0.5)
            y: root.vertical ? (fxCenterAlong - height * 0.5) : (centerCross - height * 0.5)
            width: root.slotSize
            height: root.slotSize
            visible: Boolean(slotItem?.ghostEatenActive)

            Rectangle {
                id: eatBurstRing
                anchors.centerIn: parent
                width: root.pacSize * 0.45 + (root.slotSize * 1.12 - root.pacSize * 0.45) * eatFxLayer.burstProgress
                height: width
                radius: width * 0.5
                color: "transparent"
                border.width: Math.max(1, 2.2 * (1 - eatFxLayer.burstProgress))
                border.color: Appearance.colors.colTertiary
                opacity: eatFxLayer.burstProgress > 0 && eatFxLayer.burstProgress < 1
                    ? (1 - eatFxLayer.burstProgress) * 0.94 : 0
            }

            Repeater {
                model: 4
                delegate: Rectangle {
                    required property int index
                    readonly property real angleRad: (index * 90 + 45) * Math.PI / 180
                    readonly property real dist: root.slotSize * (0.14 + 0.40 * eatFxLayer.burstProgress)
                    readonly property real dotSize: Math.max(2.5, root.slotSize * 0.14)
                    width: dotSize
                    height: dotSize
                    radius: dotSize * 0.5
                    x: eatFxLayer.width * 0.5 + Math.cos(angleRad) * dist - width * 0.5
                    y: eatFxLayer.height * 0.5 + Math.sin(angleRad) * dist - height * 0.5
                    scale: Math.max(0.25, 1.0 - eatFxLayer.burstProgress * 0.65)
                    opacity: eatFxLayer.burstProgress > 0 && eatFxLayer.burstProgress < 1
                        ? (1 - eatFxLayer.burstProgress) : 0
                    color: (index % 2 === 0) ? Appearance.colors.colTertiary : Appearance.colors.colPrimary
                }
            }

            Item {
                id: destRetreatingEyes
                objectName: "pacmanDestEatenEyes_" + eatFxLayer.index
                visible: Boolean(eatFxLayer.slotItem?._eatenDestination) && Boolean(eatFxLayer.slotItem?.ghostBodyEaten)
                width: root.ghostWidth
                height: root.ghostHeight
                rotation: -root.contentRotation
                readonly property color eyeScleraColor: ColorUtils.ensureReadable(Appearance.colors.colOnLayer0, Appearance.colors.colLayer0Base, 4.5)
                readonly property color eyePupilColor: ColorUtils.contrastRatio(Appearance.colors.colLayer0Base, eyeScleraColor) >= 3.0
                    ? Appearance.colors.colLayer0Base
                    : ColorUtils.ensureReadable(Appearance.colors.colOnLayer0, eyeScleraColor, 4.5)
                readonly property real eyeW: Math.max(3.5, width * 0.27)
                readonly property real eyeH: Math.max(4, height * 0.26)
                readonly property real pupilSize: Math.max(1.8, eyeW * 0.46)
                readonly property real drift: eatFxLayer.eyesProgress * root.slotSize * 0.42
                readonly property real dart: Math.sin(eatFxLayer.eyesProgress * Math.PI * 5) * 1.1
                x: (eatFxLayer.width - width) * 0.5 + (root.vertical ? dart : root.travelDir * drift)
                y: (eatFxLayer.height - height) * 0.5 + (root.vertical ? root.travelDir * drift : -drift * 0.58 + dart * 0.5)
                opacity: eatFxLayer.eyesProgress < 0.55
                    ? 1.0
                    : Math.max(0, 1.0 - (eatFxLayer.eyesProgress - 0.55) / 0.45)

                Rectangle {
                    x: destRetreatingEyes.width * 0.19
                    y: destRetreatingEyes.height * 0.25
                    width: destRetreatingEyes.eyeW
                    height: destRetreatingEyes.eyeH
                    radius: width * 0.5
                    color: destRetreatingEyes.eyeScleraColor
                    Rectangle {
                        width: destRetreatingEyes.pupilSize
                        height: destRetreatingEyes.pupilSize
                        radius: width * 0.5
                        color: destRetreatingEyes.eyePupilColor
                        anchors.centerIn: parent
                    }
                }

                Rectangle {
                    x: destRetreatingEyes.width * 0.54
                    y: destRetreatingEyes.height * 0.25
                    width: destRetreatingEyes.eyeW
                    height: destRetreatingEyes.eyeH
                    radius: width * 0.5
                    color: destRetreatingEyes.eyeScleraColor
                    Rectangle {
                        width: destRetreatingEyes.pupilSize
                        height: destRetreatingEyes.pupilSize
                        radius: width * 0.5
                        color: destRetreatingEyes.eyePupilColor
                        anchors.centerIn: parent
                    }
                }
            }
        }
    }
}
