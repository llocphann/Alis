import QtQuick
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss

Item {
    id: root
    property var participant: (parent && parent.hostParticipant !== undefined) ? parent.hostParticipant : null
    property string outputName: ""
    property string kind: ""
    property bool _everActivated: false
    property bool _live: true
    property bool _tearingDown: false
    property bool _workspaceActive: true
    property string _loadedTargetSource: ""
    Component.onDestruction: {
        root._live = false
        workspaceDrainTimer.stop()
        if (workspaceLoader.status !== Loader.Null || workspaceLoader.item || workspaceLoader.source.toString().length > 0) {
            if (workspaceLoader.item && typeof workspaceLoader.item.prepareForTeardown === "function")
                workspaceLoader.item.prepareForTeardown()
            root._workspaceActive = false
            if (workspaceLoader.source.toString().length > 0)
                workspaceLoader.source = ""
        }
    }

    readonly property bool _pluginEnabled: {
        if (root.kind === "spacedRepetition") return Boolean(AlisIntergration.spacedRepetitionEnabled)
        if (root.kind === "localMusic") return Boolean(AlisIntergration.localMusicEnabled)
        if (root.kind === "exercisesTracker") return Boolean(AlisIntergration.exercisesTrackerEnabled)
        if (root.kind === "planner") return Boolean(AlisIntergration.plannerEnabled)
        return false
    }
    readonly property var _service: {
        if (root.kind === "spacedRepetition") return AlisIntergration.spacedRepetition ?? null
        if (root.kind === "localMusic") return AlisIntergration.localMusic ?? null
        if (root.kind === "exercisesTracker") return AlisIntergration.exercisesTracker ?? null
        if (root.kind === "planner") return AlisIntergration.planner ?? null
        return null
    }
    readonly property string _targetSource: {
        if (!root._pluginEnabled) return ""
        if (root.kind === "spacedRepetition") return AlisIntergration.spacedRepetitionWorkspaceSource()
        if (root.kind === "localMusic") return AlisIntergration.localMusicWorkspaceSource()
        if (root.kind === "exercisesTracker") return AlisIntergration.exercisesTrackerWorkspaceSource()
        if (root.kind === "planner") return AlisIntergration.plannerWorkspaceSource()
        return ""
    }
    readonly property string _loadingTitle: {
        if (root.kind === "spacedRepetition") return Translation.tr("Spaced Repetition")
        if (root.kind === "localMusic") return Translation.tr("Local Music")
        if (root.kind === "exercisesTracker") return Translation.tr("Exercises Tracker")
        if (root.kind === "planner") return Translation.tr("Planner")
        return ""
    }
    readonly property string _loadingIcon: {
        if (root.kind === "spacedRepetition") return "school"
        if (root.kind === "localMusic") return "library_music"
        if (root.kind === "exercisesTracker") return "fitness_center"
        if (root.kind === "planner") return "calendar_month"
        return "apps"
    }

    readonly property bool _participantActive: Boolean(participant && (participant.open || (participant.progress ?? 0) > 0.001))
    readonly property bool _participantEvicted: Boolean(participant && participant._idleEvicted && !participant.open)
    readonly property bool _warmupRequested: Boolean(participant?.backgroundPreload)
    readonly property bool _hostOwnsLoadingSurface: Boolean(participant?.showLoadingSurface)
    // Hold the host loading skeleton seamlessly until BOTH the standalone workspace
    // QML AND its async plugin service have booted (preventing a dark blank frame
    // between skeleton fade-out and service activation on cold first open).
    // Gate _serviceReady strictly on participant.open (never during close slide when
    // progress > 0.001 and service.isOpen has already flipped false).
    readonly property bool _participantOpen: Boolean(participant?.open)
    readonly property bool _serviceReady: root._service !== null && Boolean(root._service.isOpen)
    readonly property bool _workspaceContentReady: workspaceLoader.status === Loader.Ready
        && (workspaceLoader.item?.contentReady !== false)
    readonly property bool contentReady: root._tearingDown ? false : (_hostOwnsLoadingSurface
        ? ((root._workspaceContentReady && (!root._participantOpen || root._serviceReady))
            || (!_participantActive && !_warmupRequested))
        : (!_warmupRequested || _participantActive || root._workspaceContentReady))

    Timer {
        id: workspaceDrainTimer
        interval: 24
        repeat: false
        onTriggered: {
            if (root._tearingDown) {
                root._everActivated = false
                root._loadedTargetSource = ""
                root._workspaceActive = false
                if (workspaceLoader.source.toString().length > 0)
                    workspaceLoader.source = ""
            }
        }
    }

    function prepareForTeardown(): int {
        root._tearingDown = true
        if (workspaceDrainTimer.running)
            return 56
        if (workspaceLoader.status === Loader.Null && !workspaceLoader.item && workspaceLoader.source.toString().length === 0) {
            root._everActivated = false
            root._loadedTargetSource = ""
            root._workspaceActive = false
            return 24
        }
        if (workspaceLoader.item && typeof workspaceLoader.item.prepareForTeardown === "function") {
            workspaceLoader.item.prepareForTeardown()
            workspaceDrainTimer.restart()
            return 56
        }
        workspaceDrainTimer.stop()
        root._everActivated = false
        root._loadedTargetSource = ""
        root._workspaceActive = false
        if (workspaceLoader.source.toString().length > 0)
            workspaceLoader.source = ""
        return 32
    }

    function cancelTeardown(): void {
        workspaceDrainTimer.stop()
        root._tearingDown = false
        root._workspaceActive = true
        if (workspaceLoader.item) {
            if (typeof workspaceLoader.item.cancelTeardown === "function")
                workspaceLoader.item.cancelTeardown()
            else if (workspaceLoader.item._tearingDown !== undefined)
                workspaceLoader.item._tearingDown = false
        }
        root._syncWorkspaceSource()
    }

    function _syncWorkspaceSource(): void {
        if (!root.participant || root.kind.length === 0)
            return
        if (root._participantEvicted || !root._pluginEnabled || root._targetSource.length === 0) {
            if (!root._tearingDown && (root._everActivated || workspaceLoader.status !== Loader.Null || workspaceLoader.source.toString().length > 0))
                root.prepareForTeardown()
            return
        }
        if (root._tearingDown) {
            if (Boolean(root.participant?._contentTeardownPending))
                return
            root.cancelTeardown()
            return
        }
        if ((root._participantActive || root._warmupRequested) && root._targetSource.length > 0)
            root._everActivated = true
        if (!root._everActivated)
            return
        if (!root._workspaceActive)
            root._workspaceActive = true
        if (root._loadedTargetSource !== root._targetSource || workspaceLoader.status === Loader.Null) {
            root._loadedTargetSource = root._targetSource
            const settledNow = Boolean(root.participant ? (root.participant.open && Math.abs((root.participant.progress ?? 1) - 1) < 0.02) : true)
            const srcUrl = root._targetSource.startsWith("/") ? ("file://" + root._targetSource) : root._targetSource
            workspaceLoader.setSource(srcUrl, {
                service: root._service,
                embeddedSurface: true,
                transitionSettled: settledNow
            })
        }
    }

    Component.onCompleted: root._syncWorkspaceSource()
    onKindChanged: root._syncWorkspaceSource()
    onParticipantChanged: root._syncWorkspaceSource()
    on_ParticipantActiveChanged: root._syncWorkspaceSource()
    on_ParticipantEvictedChanged: root._syncWorkspaceSource()
    on_WarmupRequestedChanged: root._syncWorkspaceSource()
    on_TargetSourceChanged: root._syncWorkspaceSource()

    function handleEscape(): bool {
        if (workspaceLoader.item && typeof workspaceLoader.item.handleEscape === "function")
            return Boolean(workspaceLoader.item.handleEscape())
        return false
    }

    function focusPrimarySurface(): void {
        if (workspaceLoader.item) {
            if (typeof workspaceLoader.item.focusPrimarySurface === "function")
                workspaceLoader.item.focusPrimarySurface()
            else
                workspaceLoader.item.forceActiveFocus()
        }
    }

    function forwardKeyEvent(event): bool {
        if (workspaceLoader.item && typeof workspaceLoader.item.forwardKeyEvent === "function")
            return Boolean(workspaceLoader.item.forwardKeyEvent(event))
        return false
    }

    Connections {
        target: root.participant && typeof root.participant === "object" && root.participant.objectName !== undefined ? root.participant : null
        ignoreUnknownSignals: true
        function onOpenChanged() {
            if (root.participant?.open) {
                root.focusPrimarySurface()
                Qt.callLater(() => {
                    if (typeof root !== "undefined" && root && root._live && root.participant?.open)
                        root.focusPrimarySurface()
                })
            }
        }
    }

    Loader {
        id: workspaceLoader
        anchors.fill: parent
        active: root._workspaceActive
        visible: root._participantActive && !root._tearingDown
        asynchronous: (Quickshell.env("QT_QUICK_BACKEND") !== "software") && status !== Loader.Ready
        onLoaded: {
            if (!item)
                return
            if (!root._live || root._tearingDown || root._participantEvicted) {
                if (typeof item.prepareForTeardown === "function")
                    item.prepareForTeardown()
                return
            }
            item.service = Qt.binding(() => root._service)
            item.visible = Qt.binding(() => Boolean(root.participant ? (root.participant.open || (root.participant.progress ?? 0) > 0.001) : true))
            if (item.embeddedSurface !== undefined)
                item.embeddedSurface = true
            if (item.bottomDocked !== undefined)
                item.bottomDocked = Qt.binding(() => (root.participant?.edge ?? "bottom") === "bottom")
            if (item.transitionSettled !== undefined)
                item.transitionSettled = Qt.binding(() => Boolean(root.participant ? (root.participant.open && Math.abs((root.participant.progress ?? 1) - 1) < 0.02) : true))
            if (root.participant?.open) {
                root.focusPrimarySurface()
                Qt.callLater(() => {
                    if (typeof root !== "undefined" && root && root._live && root.participant?.open)
                        root.focusPrimarySurface()
                })
            }
        }
    }

    AlisLoadingScreen {
        anchors.fill: parent
        z: 30
        loading: root._participantOpen && !root._hostOwnsLoadingSurface && (!root._workspaceContentReady || !root._serviceReady)
        title: root._loadingTitle
        icon: root._loadingIcon
        skeletonKind: root.kind
        smoothExit: true
        fillSurface: false
    }
}
