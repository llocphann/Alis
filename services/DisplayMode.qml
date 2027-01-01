pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.services
import "DisplayModePlan.js" as DisplayPlan

Singleton {
    id: root

    readonly property string nativeDispatchPath: Quickshell.shellPath("scripts/native-dispatch")
    readonly property var connectedOutputs: DisplayPlan.normalizedNames(Object.keys(NiriService.outputs ?? {}))
    readonly property var activeOutputs: DisplayPlan.activeNames(NiriService.outputs ?? {})
    readonly property var externalOutputs: DisplayPlan.externalOutputs(connectedOutputs)
    readonly property string primaryOutput: DisplayPlan.primary(
        connectedOutputs, Config.options?.display?.primaryMonitor ?? "")
    readonly property bool _autoSwitchAudio: Config.options?.display?.hdmi?.autoSwitchAudio ?? true
    readonly property bool _autoRecoverInternal: Config.options?.display?.hdmi?.autoRecoverInternal ?? true

    property string selectedSecondary: ""
    property string mirrorSource: ""
    property string mirrorTarget: ""
    property bool mirrorAvailable: false
    property bool mirrorProbeComplete: false
    property bool applying: false
    property string statusMessage: ""
    property string lastError: ""

    property var _queue: []
    property var _previousActive: []
    property var _pendingMirror: null
    property var _pendingMirrorRestart: null
    property var _settlingMirrorSpec: null
    property int _settlingMirrorRevision: 0
    property int _settlingMirrorChecks: 0
    // Immutable identity of the launched wl-mirror process. UI dropdown
    // selections are normalized on hotplug and must not mask a disconnect.
    property var _runningMirrorPair: null
    property bool _manualMirrorStop: false
    property var _currentAction: null
    property bool _rollingBack: false
    property bool _stoppingMirror: false
    property string _operationFailure: ""
    property string _requestedMode: ""
    // Only a session explicitly switched to second-only by Alis owns fallback.
    property string _requestedExternalTarget: ""
    property string _requestedInternalFallback: ""
    property string _externalOnlyTarget: ""
    property string _internalFallback: ""
    property var _knownConnectedOutputs: []
    property bool _hotplugArmed: false
    property string _pendingHotplugExternal: ""
    property bool _mirrorRuleEnsured: false

    function _ensureMirrorWindowRule(): void {
        if (_mirrorRuleEnsured || !CompositorService.isNiri || mirrorRuleProcess.running)
            return
        _mirrorRuleEnsured = true
        mirrorRuleProcess.command = [nativeDispatchPath, "niri", "ensure-mirror-rule"]
        mirrorRuleProcess.running = true
    }

    function restartActiveMirror(): void {
        if (!mirrorProcess.running || !_runningMirrorPair || applying)
            return
        _startMirror({ source: _runningMirrorPair.source, target: _runningMirrorPair.target })
    }

    function outputLabel(name): string {
        return DisplayPlan.outputLabel(name, NiriService.outputs?.[name])
    }

    function connectorKind(name): string {
        return DisplayPlan.classifyConnector(name)
    }

    function resolveScreenCastOutput(configured): string {
        return DisplayPlan.resolveScreenCastOutput(configured, connectedOutputs, primaryOutput)
    }

    function wakeOutput(name): void {
        const target = String(name ?? "")
        if (!target || !CompositorService.isNiri || !connectedOutputs.includes(target)
                || applying || wakeProcess.running)
            return
        lastError = ""
        statusMessage = "Enabling " + target + "…"
        wakeProcess.command = [nativeDispatchPath, "niri", "apply-output", target, "dpms=on"]
        wakeProcess.running = true
    }

    function _recoverAfterExternalLoss(): void {
        if (applying || laptopRecovery.running || !_externalOnlyTarget
                || connectedOutputs.includes(_externalOnlyTarget)) return
        const target = DisplayPlan.recoveryTarget(connectedOutputs, activeOutputs,
            _externalOnlyTarget, _internalFallback)
        if (!target) {
            // An already active display means the desktop remains usable. Do
            // not keep ownership after external-only's display disappeared.
            if (activeOutputs.length || !connectedOutputs.includes(_internalFallback)) {
                _externalOnlyTarget = ""
                _internalFallback = ""
            }
            return
        }
        _externalOnlyTarget = "" // single attempt; no retry storm on failure
        _internalFallback = ""
        statusMessage = "TV disconnected; restoring laptop display…"
        laptopRecovery.command = [nativeDispatchPath, "niri", "apply-output",
            target, "dpms=on"]
        laptopRecovery.running = true
    }

    readonly property string currentMode: {
        if (mirrorProcess.running) return "mirror"
        if (!activeOutputs.length) return "none"
        if (connectedOutputs.length > 1 && activeOutputs.length === connectedOutputs.length)
            return "extend"
        if (activeOutputs.length === 1 && activeOutputs[0] === primaryOutput)
            return "primary-only"
        if (activeOutputs.length === 1)
            return "second-only"
        return "custom"
    }

    function normalizeSelections(): void {
        const names = connectedOutputs
        if (mirrorProcess.running
                && !DisplayPlan.mirrorPairConnected(names, _runningMirrorPair)) {
            stopMirror()
            statusMessage = ""
            lastError = "Display mirroring stopped because one of its outputs disconnected."
        }
        if (!names.length) {
            selectedSecondary = ""
            mirrorSource = ""
            mirrorTarget = ""
            return
        }
        const secondaryNames = names.filter(name => name !== primaryOutput)
        if (!secondaryNames.includes(selectedSecondary))
            selectedSecondary = secondaryNames[0] ?? ""
        if (!names.includes(mirrorSource))
            mirrorSource = primaryOutput || names[0]
        const mirrorTargets = names.filter(name => name !== mirrorSource)
        if (!mirrorTargets.includes(mirrorTarget))
            mirrorTarget = mirrorTargets[0] ?? ""
    }

    function setMirrorSource(name): void {
        const value = String(name ?? "")
        if (!connectedOutputs.includes(value)) return
        mirrorSource = value
        if (mirrorTarget === value || !connectedOutputs.includes(mirrorTarget))
            mirrorTarget = connectedOutputs.find(output => output !== value) ?? ""
    }

    function setMirrorTarget(name): void {
        const value = String(name ?? "")
        if (connectedOutputs.includes(value) && value !== mirrorSource)
            mirrorTarget = value
    }

    function probeMirrorHelper(): void {
        if (!mirrorProbe.running)
            mirrorProbe.running = true
    }

    function apply(mode): void {
        if (applying) return
        lastError = ""
        statusMessage = ""
        if (!CompositorService.isNiri) {
            lastError = "Display modes are currently available on Niri only."
            return
        }

        normalizeSelections()
        const plan = DisplayPlan.plan(mode, connectedOutputs, primaryOutput,
            selectedSecondary, mirrorSource, mirrorTarget)
        if (!plan.ok) {
            lastError = plan.error
            return
        }
        if (mode === "mirror" && !mirrorAvailable) {
            lastError = mirrorProbeComplete
                ? "Mirror requires wl-mirror. Install it and retry."
                : "Checking for wl-mirror…"
            probeMirrorHelper()
            return
        }

        _previousActive = activeOutputs.slice()
        _queue = plan.actions.slice()
        _pendingMirror = plan.mirror
        // A later explicit Apply takes ownership of the status; do not let a
        // still-pending earlier manual Stop overwrite the new mode's result.
        _manualMirrorStop = false
        _rollingBack = false
        _operationFailure = ""
        _requestedMode = mode
        // Preserve prior sound until a real output-mode change has succeeded.
        _requestedExternalTarget = mode === "second-only" ? plan.targets[0] : ""
        _requestedInternalFallback = DisplayPlan.internalOutput(connectedOutputs)
        if (mode === "mirror")
            _ensureMirrorWindowRule()
        applying = true
        statusMessage = "Applying display mode…"
        stopMirror()
        _runNextAction()
    }

    function _runNextAction(): void {
        if (!applying) return
        if (_queue.length === 0) {
            const restored = _rollingBack
            _rollingBack = false
            applying = false
            _currentAction = null
            NiriService.fetchOutputs()
            if (restored) {
                statusMessage = ""
                lastError = _operationFailure
                    + " The previous active-output set was restored."
                return
            }
            if (_requestedMode === "mirror" && _pendingMirror) {
                _startMirror(_pendingMirror)
            } else {
                statusMessage = "Display mode applied for this Niri session."
                const wirelessAudio = String(ProjectAudio.activeOutput ?? "").startsWith("wireless:")
                if (_requestedMode === "primary-only") {
                    if (!wirelessAudio)
                        ProjectAudio.endWired()
                } else if (_requestedMode === "second-only") {
                    if (DisplayPlan.internalOutput([_requestedExternalTarget])) {
                        if (!wirelessAudio)
                            ProjectAudio.endWired()
                    } else if (_autoSwitchAudio && !wirelessAudio) {
                        ProjectAudio.beginWired(_requestedExternalTarget)
                    }
                } else if (_requestedMode === "extend") {
                    // Only auto-route if there is one unambiguous external TV.
                    const externals = connectedOutputs.filter(name =>
                        !DisplayPlan.internalOutput([name]))
                    if (externals.length === 1 && _autoSwitchAudio && !wirelessAudio)
                        ProjectAudio.beginWired(externals[0])
                }
            }
            if (_requestedMode === "second-only") {
                _externalOnlyTarget = _requestedExternalTarget
                _internalFallback = _requestedInternalFallback
            } else {
                _externalOnlyTarget = ""
                _internalFallback = ""
            }
            _pendingMirror = null
            Qt.callLater(() => root._recoverAfterExternalLoss())
            return
        }

        _currentAction = _queue[0]
        _queue = _queue.slice(1)
        actionProcess.command = [
            nativeDispatchPath, "niri", "apply-output",
            _currentAction.output, "dpms=" + _currentAction.power
        ]
        actionProcess.running = true
    }

    function _actionFailed(detail): void {
        const action = _currentAction
        const summary = "Could not turn " + (action?.power ?? "")
            + " output " + (action?.output ?? "") + "."
        if (_rollingBack) {
            applying = false
            _queue = []
            _pendingMirror = null
            statusMessage = ""
            lastError = _operationFailure + " Rollback also failed. "
                + summary + (detail.length ? " " + detail : "")
            NiriService.fetchOutputs()
            return
        }

        _operationFailure = summary + (detail.length ? " " + detail : "")
        _rollingBack = true
        _pendingMirror = null
        const rollback = DisplayPlan.restore(
            connectedOutputs, _previousActive, primaryOutput)
        if (!rollback.ok) {
            applying = false
            _queue = []
            statusMessage = ""
            lastError = _operationFailure + " " + rollback.error
            NiriService.fetchOutputs()
            return
        }
        statusMessage = "Display change failed; restoring the previous output state…"
        _queue = rollback.actions.slice()
        _runNextAction()
    }

    // Cancel even an already scheduled callback when Stop/Apply supersedes it.
    property int _mirrorIntentRevision: 0

    function stopMirror(manual=false): void {
        _mirrorIntentRevision += 1
        _pendingMirrorRestart = null
        _settlingMirrorSpec = null
        _settlingMirrorChecks = 0
        mirrorSettleTimer.stop()
        if (!mirrorProcess.running) return
        // A manual Stop deserves a confirmation; a stop as part of a new
        // display mode or a hotplug must not override that operation's status.
        _manualMirrorStop = !!manual
        _stoppingMirror = true
        mirrorProcess.running = false
    }

    function _startMirror(spec): void {
        if (!spec) return
        if (!mirrorAvailable) {
            lastError = "Mirror requires wl-mirror."
            statusMessage = ""
            return
        }
        _settlingMirrorChecks = 0
        if (mirrorProcess.running || _stoppingMirror) {
            _pendingMirrorRestart = spec
            if (mirrorProcess.running) {
                _stoppingMirror = true
                mirrorProcess.running = false
            }
            return
        }
        _launchMirror(spec)
    }

    function _launchMirror(spec): void {
        // A delayed restart after an expected stop can race with unplugging
        // either monitor. Never spawn wl-mirror against a vanished output.
        if (!DisplayPlan.mirrorPairConnected(connectedOutputs, spec)) {
            _settlingMirrorSpec = null
            _settlingMirrorChecks = 0
            mirrorSettleTimer.stop()
            statusMessage = ""
            lastError = "Display mirroring cancelled because its outputs changed."
            return
        }
        // If either output was just turned on via DPMS, wait briefly until Niri
        // exposes both logical outputs so wl-mirror finds --fullscreen-output.
        if ((!activeOutputs.includes(spec.source) || !activeOutputs.includes(spec.target))
                && _settlingMirrorChecks < 8) {
            _settlingMirrorSpec = {source: spec.source, target: spec.target}
            _settlingMirrorRevision = _mirrorIntentRevision
            _settlingMirrorChecks++
            statusMessage = "Waiting for external display to activate…"
            NiriService.fetchOutputs()
            mirrorSettleTimer.restart()
            return
        }
        _settlingMirrorSpec = null
        _settlingMirrorChecks = 0
        mirrorSettleTimer.stop()
        _runningMirrorPair = {source: spec.source, target: spec.target}
        mirrorSource = spec.source
        mirrorTarget = spec.target
        const scaling = String(Config.options?.display?.hdmi?.mirrorScaling ?? "fit")
        const showCursor = Config.options?.display?.hdmi?.mirrorShowCursor ?? true
        mirrorProcess.command = DisplayPlan.mirrorCommandArgs(spec.source, spec.target, scaling, showCursor)
        statusMessage = "Starting display mirror…"
        mirrorProcess.running = true
    }

    function _handleHotplugChange(): void {
        const prev = _knownConnectedOutputs.slice()
        const current = connectedOutputs.slice()
        _knownConnectedOutputs = current
        if (!_hotplugArmed) {
            if (current.length > 0) _hotplugArmed = true
            return
        }
        // Safety fallback: if an external display disappeared and zero outputs
        // remain active (even after shell restart), recover internal panel.
        if (_autoRecoverInternal && !applying && !laptopRecovery.running) {
            const fallback = DisplayPlan.zeroActiveFallback(current, activeOutputs, prev)
            if (fallback) {
                statusMessage = "External display disconnected; restoring laptop display…"
                laptopRecovery.command = [nativeDispatchPath, "niri", "apply-output",
                    fallback, "dpms=on"]
                laptopRecovery.running = true
                return
            }
        }
        const added = DisplayPlan.addedExternalOutputs(prev, current)
        if (added.length > 0 && CompositorService.isNiri && !applying) {
            _pendingHotplugExternal = added[0]
            hotplugAutoTimer.restart()
        }
    }

    onConnectedOutputsChanged: Qt.callLater(() => {
        root.normalizeSelections()
        root._recoverAfterExternalLoss()
        root._handleHotplugChange()
        const audioOut = String(ProjectAudio.activeOutput ?? "")
        if (ProjectAudio.active && !audioOut.startsWith("wireless:")) {
            const lost = audioOut.startsWith("hdmi-manual:")
                ? root.externalOutputs.length === 0
                : !root.connectedOutputs.includes(audioOut)
            if (lost)
                ProjectAudio.endWired()
        }
    })
    onActiveOutputsChanged: Qt.callLater(() => {
        root._recoverAfterExternalLoss()
        if (root._settlingMirrorSpec && root.activeOutputs.includes(root._settlingMirrorSpec.source)
                && root.activeOutputs.includes(root._settlingMirrorSpec.target)
                && root._settlingMirrorRevision === root._mirrorIntentRevision && !root.applying) {
            mirrorSettleTimer.stop()
            const spec = root._settlingMirrorSpec
            root._settlingMirrorSpec = null
            root._launchMirror(spec)
        }
    })

    Component.onCompleted: {
        _knownConnectedOutputs = connectedOutputs.slice()
        if (_knownConnectedOutputs.length > 0) _hotplugArmed = true
        normalizeSelections()
        probeMirrorHelper()
    }

    Timer {
        id: mirrorSettleTimer
        interval: 300
        repeat: false
        onTriggered: {
            if (!root._settlingMirrorSpec || root.applying) return
            if (root._settlingMirrorRevision !== root._mirrorIntentRevision) return
            root._launchMirror(root._settlingMirrorSpec)
        }
    }

    Timer {
        id: hotplugAutoTimer
        interval: 350
        repeat: false
        onTriggered: {
            const ext = root._pendingHotplugExternal
            root._pendingHotplugExternal = ""
            if (!ext || !CompositorService.isNiri || root.applying
                    || !root.connectedOutputs.includes(ext))
                return
            const autoMode = String(Config.options?.display?.hdmi?.autoMode ?? "keep")
            if (autoMode === "extend" || autoMode === "primary-only"
                    || autoMode === "second-only" || autoMode === "mirror") {
                if (ext !== root.primaryOutput)
                    root.selectedSecondary = ext
                if (root.primaryOutput && ext !== root.primaryOutput) {
                    root.setMirrorSource(root.primaryOutput)
                    root.setMirrorTarget(ext)
                }
                if (autoMode === "mirror" && !root.mirrorAvailable) {
                    root.statusMessage = "External display connected (" + ext + "); install wl-mirror for auto-duplicate."
                    return
                }
                root.apply(autoMode)
            } else if (root._autoSwitchAudio && !ProjectAudio.active && !DisplayPlan.internalOutput([ext])) {
                ProjectAudio.beginWired(ext)
            }
        }
    }

    Process {
        id: wakeProcess
        stderr: StdioCollector { id: wakeError }
        onExited: exitCode => {
            NiriService.fetchOutputs()
            if (exitCode !== 0) {
                root.statusMessage = ""
                root.lastError = "Could not enable output. " + wakeError.text.trim()
            } else {
                root.statusMessage = "Output enabled."
            }
        }
    }

    Process {
        id: laptopRecovery
        stderr: StdioCollector { id: recoveryError }
        onExited: exitCode => {
            NiriService.fetchOutputs()
            if (exitCode !== 0) {
                root.statusMessage = ""
                root.lastError = "Could not restore laptop display. "
                    + recoveryError.text.trim()
            } else {
                root.statusMessage = "Laptop display recovery requested after TV disconnection."
            }
        }
    }

    Process {
        id: actionProcess
        stderr: StdioCollector { id: actionError }
        onExited: exitCode => {
            if (exitCode !== 0) {
                root._actionFailed(actionError.text.trim())
                return
            }
            root._runNextAction()
        }
    }

    Process {
        id: mirrorProbe
        command: ["/bin/sh", "-c", "command -v wl-mirror >/dev/null 2>&1"]
        onExited: exitCode => {
            root.mirrorAvailable = exitCode === 0
            root.mirrorProbeComplete = true
        }
    }

    Process {
        id: mirrorRuleProcess
    }

    Process {
        id: mirrorProcess
        stderr: StdioCollector { id: mirrorError }
        onStarted: {
            // Show the running process identity, not dropdowns changed after
            // the command was launched.
            if (root._runningMirrorPair) {
                root.statusMessage = DisplayPlan.mirrorRunningMessage(root._runningMirrorPair)
                if (!DisplayPlan.internalOutput([root._runningMirrorPair.target])
                        && root._autoSwitchAudio
                        && !String(ProjectAudio.activeOutput ?? "").startsWith("wireless:"))
                    ProjectAudio.beginWired(root._runningMirrorPair.target)
            }
        }
        onExited: exitCode => {
            const expectedStop = root._stoppingMirror
            const manualStop = root._manualMirrorStop
            root._manualMirrorStop = false
            root._stoppingMirror = false
            root._runningMirrorPair = null
            if (root._pendingMirrorRestart) {
                const restart = root._pendingMirrorRestart
                root._pendingMirrorRestart = null
                const revision = root._mirrorIntentRevision
                Qt.callLater(() => {
                    // The queued callback must not revive a superseded mirror.
                    if (DisplayPlan.mirrorRestartAllowed(revision,
                            root._mirrorIntentRevision, root.applying,
                            root.connectedOutputs, restart))
                        root._launchMirror(restart)
                })
                return
            }
            const stoppedMessage=DisplayPlan.mirrorStoppedMessage(expectedStop,manualStop)
            if (stoppedMessage.length) root.statusMessage = stoppedMessage
            if ((manualStop || !expectedStop)
                    && !String(ProjectAudio.activeOutput ?? "").startsWith("wireless:"))
                ProjectAudio.endWired()
            if (!expectedStop) {
                if (exitCode !== 0)
                    root.lastError = "wl-mirror exited with an error."
                        + (mirrorError.text.trim().length ? " " + mirrorError.text.trim() : "")
            }
        }
    }
}
