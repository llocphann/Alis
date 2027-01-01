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
    readonly property bool _participantActive: Boolean(participant && (participant.open || (participant.progress ?? 0) > 0.001))
    readonly property bool _participantEvicted: Boolean(participant && participant._idleEvicted && !participant.open)
    readonly property bool _warmupRequested: Boolean(participant?.backgroundPreload)
    readonly property bool _hostOwnsLoadingSurface: Boolean(participant?.showLoadingSurface)
    readonly property bool contentReady: root._tearingDown ? false : (_hostOwnsLoadingSurface
        ? (workspaceLoader.status === Loader.Ready || (!_participantActive && !_warmupRequested))
        : (!_warmupRequested || _participantActive || workspaceLoader.status === Loader.Ready))
    readonly property string _targetSource: AlisIntergration.nexusEnabled ? AlisIntergration.nexusWorkspaceSource() : ""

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
        if (!root.participant)
            return
        if (root._participantEvicted || !AlisIntergration.nexusEnabled || root._targetSource.length === 0) {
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
            workspaceLoader.setSource(root._targetSource, {
                embeddedSurface: true,
                transitionSettled: settledNow
            })
        }
    }

    Component.onCompleted: root._syncWorkspaceSource()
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
            else if (typeof workspaceLoader.item.restoreWorkspaceFocus === "function")
                workspaceLoader.item.restoreWorkspaceFocus()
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
            item.nexus = Qt.binding(() => AlisIntergration.nexus)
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
        objectName: "nexusWorkspaceLoadingScreen"
        anchors.fill: parent
        z: 30
        loading: root._participantActive && !root._hostOwnsLoadingSurface && workspaceLoader.status !== Loader.Ready
        title: Translation.tr("Nexus")
        icon: "hub"
        skeletonKind: "nexus"
        smoothExit: true
        fillSurface: false
    }
}
