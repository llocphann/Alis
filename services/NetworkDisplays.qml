pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.services

// GNOME Network Displays 0.98+ native D-Bus integration. The helper owns no
// displays, networks or system configuration; it only calls the upstream API.
Singleton {
    id: root

    readonly property string bridge: Quickshell.shellPath("scripts/CAST-F01-network-displays.py")
    property var displays: []
    property string selectedUuid: ""
    property string activeUuid: ""
    property string activeUnit: ""
    property string activeName: ""
    property string phase: "idle"
    property string statusMessage: ""
    property string lastError: ""
    property string firewallWarning: ""
    property string _lastErrorDetail: ""
    property bool scanning: false
    property bool backendAvailable: false
    property bool streamReady: false
    property bool appInstalled: false
    property bool daemonInstalled: false
    property bool readyForCast: false
    property bool userFixable: false
    property bool diagnosticsReady: false
    property bool diagnosticsLoading: false
    property bool repairing: false
    property string diagnosticsSummary: ""
    property string lastRepairMessage: ""
    property var diagnostics: ({})
    property var diagnosticChecks: []
    property var systemFixCommands: []
    property bool _disconnectPending: false
    property bool _pendingRepair: false
    property string _pendingRepairEncoder: ""
    property int _inactiveReads: 0
    property int _connectChecks: 0
    property int _scanAttempt: 0

    readonly property bool active: activeUnit.length > 0
    readonly property bool busy: connectProcess.running || stopProcess.running || repairing
    readonly property bool streamServiceRunning: phase === "service-active"

    function _preferredEncoder(override): string {
        const raw = String(override !== undefined && override !== null && String(override).length > 0
            ? override
            : (Config.options?.display?.wireless?.preferredEncoder ?? "auto")).trim().toLowerCase()
        if (raw === "x264" || raw === "vaapi" || raw === "openh264")
            return raw
        return "auto"
    }

    function _parse(output): var {
        try {
            const value = JSON.parse(String(output ?? ""))
            return value && typeof value === "object" ? value : null
        } catch (e) {
            return null
        }
    }

    function _reattachActiveStream(unit, uuid): void {
        const u = String(unit ?? "")
        if (!u || root.phase === "disconnecting")
            return
        const id = String(uuid ?? "")
        const match = root.displays.find(d => d.uuid === id)
        if (root.activeUnit.length > 0) {
            if (root.activeUnit === u && match && (!root.activeName || root.activeName === "Wireless TV"))
                root.activeName = String(match.name ?? "")
            return
        }
        root.activeUnit = u
        root.activeUuid = id
        root.activeName = match ? String(match.name ?? "") : "Wireless TV"
        root.phase = "service-active"
        root.statusMessage = "Stream service running. Verify picture and sound on TV."
        root._poll()
        pollTimer.start()
    }

    function select(uuid): void {
        const target = displays.find(d => d.uuid === uuid)
        if (target) selectedUuid = target.uuid
    }

    function diagnose(): void {
        if (diagnoseProcess.running || repairProcess.running) return
        diagnosticsLoading = true
        diagnoseProcess.command = ["python3", bridge, "diagnose", "--encoder", _preferredEncoder()]
        diagnoseProcess.running = true
    }

    function repair(encoderOverride): void {
        const enc = _preferredEncoder(encoderOverride)
        if (repairProcess.running) {
            _pendingRepair = true
            _pendingRepairEncoder = enc
            return
        }
        if (connectProcess.running || stopProcess.running) return
        _pendingRepair = false
        _pendingRepairEncoder = ""
        repairing = true
        lastRepairMessage = ""
        lastError = ""
        repairProcess.command = ["python3", bridge, "repair", "--encoder", enc]
        repairProcess.running = true
    }

    function launchApp(): void {
        ShellExec.execDetachedArgs(
            ["python3", bridge, "launch-app", "--encoder", _preferredEncoder()],
            "Launch Network Displays"
        )
    }

    function scan(): void {
        if (scanning || scanProcess.running || busy) return
        scanning = true
        _scanAttempt = 0
        lastError = ""
        lastRepairMessage = ""
        _lastErrorDetail = ""
        if (!activeUnit)
            statusMessage = "Discovering nearby TVs…"
        _scanOnce()
    }

    function _scanOnce(): void {
        if (!scanning || scanProcess.running) return
        _scanAttempt++
        const cmd = ["python3", bridge, "scan"]
        cmd.push("--encoder", _preferredEncoder())
        scanProcess.command = cmd
        scanProcess.running = true
    }

    function connectToSelected(): void {
        const target = displays.find(d => d.uuid === selectedUuid)
        if (!target || !streamReady || scanning || active || busy) return
        lastError = ""
        lastRepairMessage = ""
        _lastErrorDetail = ""
        _disconnectPending = false
        _inactiveReads = 0
        _connectChecks = 0
        activeUuid = target.uuid
        activeName = target.name
        phase = "connecting"
        statusMessage = "Starting " + target.name + "… Approve the system screen-share picker."
        const cmd = ["python3", bridge, "start", target.uuid]
        cmd.push("--encoder", _preferredEncoder())
        connectProcess.command = cmd
        connectProcess.running = true
    }

    function disconnect(): void {
        _disconnectPending = true
        pollTimer.stop()
        if (connectProcess.running) {
            phase = "disconnecting"
            statusMessage = "Finishing connection request before disconnect…"
            return
        }
        if (!activeUnit) {
            _reset("TV connection cancelled.")
            return
        }
        if (stopProcess.running) return
        phase = "disconnecting"
        statusMessage = "Disconnecting " + activeName + "…"
        stopProcess.command = ["python3", bridge, "stop", activeUnit]
        stopProcess.running = true
    }

    function _reset(message): void {
        pollTimer.stop()
        if (ProjectAudio.activeOutput === "wireless:" + activeUuid)
            ProjectAudio.endWired()
        activeUnit = ""
        activeUuid = ""
        activeName = ""
        phase = "idle"
        _inactiveReads = 0
        _connectChecks = 0
        _disconnectPending = false
        if (message) statusMessage = message
    }

    function _streamFailureMessage(): string {
        if (root._lastErrorDetail.length > 0)
            return root._lastErrorDetail;
        if (root.firewallWarning.length > 0)
            return root.firewallWarning;
        if (root.activeName.toLowerCase().indexOf("samsung") !== -1)
            return "Samsung TV closed stream. Turn off Autorun Multi View Mirroring on TV (or open Source → Connection Guide → PC) for fullscreen PC cast.";
        return "TV stream failed. Check receiver, codecs and screencast portal.";
    }

    function _applyDiagnosticsPayload(data): void {
        if (!data || !data.ok) return
        root.diagnostics = data
        root.diagnosticsReady = true
        root.readyForCast = data.ready === true
        root.userFixable = data.userFixable === true
        root.diagnosticsSummary = String(data.summary ?? "")
        root.diagnosticChecks = Array.isArray(data.checks) ? data.checks : []
        root.systemFixCommands = Array.isArray(data.systemFixCommands) ? data.systemFixCommands : []
        root.backendAvailable = data.backend === true
        root.daemonInstalled = data.daemonInstalled === true
        root.appInstalled = data.appInstalled === true
        root.streamReady = data.streamReady === true
        if (data.firewallWarning !== undefined)
            root.firewallWarning = String(data.firewallWarning ?? "")
        if (data.activeUnit)
            root._reattachActiveStream(data.activeUnit, data.activeUuid)
    }

    function _poll(): void {
        if (!activeUnit || phase === "disconnecting" || statusProcess.running) return
        statusProcess.command = ["python3", bridge, "status", activeUnit]
        statusProcess.running = true
    }

    Process {
        id: diagnoseProcess
        stdout: StdioCollector { id: diagnoseOutput }
        onExited: exitCode => {
            root.diagnosticsLoading = false
            const data = exitCode === 0 ? root._parse(diagnoseOutput.text) : null
            if (data && data.ok)
                root._applyDiagnosticsPayload(data)
        }
    }

    Process {
        id: repairProcess
        stdout: StdioCollector { id: repairOutput }
        onExited: exitCode => {
            root.repairing = false
            const data = exitCode === 0 ? root._parse(repairOutput.text) : null
            if (!data || !data.ok) {
                root.lastError = data?.message || "Wireless display repair failed."
            } else {
                root._applyDiagnosticsPayload(data)
                root.lastRepairMessage = String(data.message ?? "Wireless display setup updated.")
            }
            if (root._pendingRepair) {
                const nextEnc = root._pendingRepairEncoder
                root._pendingRepair = false
                root._pendingRepairEncoder = ""
                Qt.callLater(() => root.repair(nextEnc))
            }
        }
    }

    Process {
        id: scanProcess
        stdout: StdioCollector { id: scanOutput }
        onExited: exitCode => {
            const data = exitCode === 0 ? root._parse(scanOutput.text) : null
            root.firewallWarning = String(data?.firewallWarning ?? "")
            if (!data || !data.ok) {
                root.scanning = false
                scanRetry.stop()
                root.backendAvailable = !!data?.backend
                root.streamReady = false
                root.displays = []
                root.lastError = data?.message || "TV discovery failed."
                return
            }
            root.backendAvailable = true
            root.streamReady = data.streamReady === true
            root.displays = Array.isArray(data.displays) ? data.displays : []
            if (!root.displays.some(d => d.uuid === root.selectedUuid))
                root.selectedUuid = root.displays.length ? root.displays[0].uuid : ""
            if (data.activeUnit)
                root._reattachActiveStream(data.activeUnit, data.activeUuid)

            // The daemon can acquire D-Bus before NM/mDNS providers finish
            // their first discovery. Retry for a bounded window, then stop.
            if (root.displays.length === 0 && root._scanAttempt < 5) {
                if (!root.activeUnit)
                    root.statusMessage = "Discovering nearby TVs… (" + root._scanAttempt + "/5)"
                scanRetry.restart()
                return
            }
            root.scanning = false
            if (!root.activeUnit)
                root.statusMessage = !root.streamReady
                    ? (data.message || "Native TV stream helper is missing. Use Open app.")
                    : root.displays.length
                        ? root.displays.length + " wireless receiver(s) found."
                        : "No TV found. Check the TV cast mode, Wi-Fi, and mDNS."
            root.lastError = ""
        }
    }

    Timer {
        id: scanRetry
        interval: 2000
        repeat: false
        onTriggered: root._scanOnce()
    }

    Process {
        id: connectProcess
        stdout: StdioCollector { id: connectOutput }
        onExited: exitCode => {
            const data = exitCode === 0 ? root._parse(connectOutput.text) : null
            if (!data?.ok || !data.unit) {
                root.lastError = data?.message || "Unable to start TV stream."
                root._reset("")
                return
            }
            root.activeUnit = String(data.unit)
            root.phase = "connecting"
            root.statusMessage = "Choose the screen or window in the system sharing dialog."
            if (root._disconnectPending) {
                Qt.callLater(() => root.disconnect())
                return
            }
            if (Config.options?.display?.wireless?.autoAudioRouting ?? true)
                ProjectAudio.beginWireless(root.activeUuid)
            root._poll()
            pollTimer.start()
        }
    }

    Process {
        id: cleanupProcess
    }

    Process {
        id: statusProcess
        stdout: StdioCollector { id: statusOutput }
        onExited: exitCode => {
            if (root.phase === "disconnecting" || !root.activeUnit) return
            const data = exitCode === 0 ? root._parse(statusOutput.text) : null
            if (data?.firewallWarning !== undefined)
                root.firewallWarning = String(data.firewallWarning ?? "")
            if (data?.errorDetail)
                root._lastErrorDetail = String(data.errorDetail)
            root._connectChecks++
            if (data?.sinkState === "error") {
                const failedUnit = root.activeUnit
                root.lastError = root._streamFailureMessage()
                root._reset("")
                if (failedUnit && !cleanupProcess.running) {
                    cleanupProcess.command = ["python3", bridge, "stop", failedUnit]
                    cleanupProcess.running = true
                }
                return
            }
            if (data?.ok && data.state === "active") {
                root._inactiveReads = 0
                if (data.sinkState === "disconnected") {
                    root.phase = "connecting"
                    root.statusMessage = "Choose the screen or window in the system sharing dialog."
                    return
                }
                if (data.sinkState === "firewall" || data.sinkState === "p2p") {
                    root.phase = "connecting"
                    root.statusMessage = "Connecting Wi-Fi Direct to " + root.activeName + "…"
                    return
                }
                if (data.sinkState === "socket" || data.sinkState === "buffering") {
                    root.phase = "connecting"
                    root.statusMessage = "Negotiating video stream with " + root.activeName + "…"
                    return
                }
                root.phase = "service-active"
                root.statusMessage = "Stream service running. Verify picture and sound on TV."
                return
            }
            if (data?.state === "activating") {
                root._inactiveReads = 0
                root.statusMessage = "Waiting for TV and screen-share permission…"
                return
            }
            if (data?.state === "failed" || data?.result === "exit-code") {
                root.lastError = root._streamFailureMessage()
                root._reset("")
                return
            }
            if (root.phase === "service-active" && data?.state === "inactive") {
                root.lastError = root._streamFailureMessage()
                root._reset("")
                return
            }
            // If this invocation's journal already recorded a concrete exit
            // cause (e.g. user cancelled the ScreenCast picker), report it now.
            if (data?.state === "inactive" && data?.errorCode && root._lastErrorDetail.length > 0) {
                root.lastError = root._lastErrorDetail
                root._reset("")
                return
            }
            // A user-systemd transient service may briefly report inactive
            // before registration; bounded grace instead of a false Connected.
            root._inactiveReads++
            if (root._inactiveReads <= 4) return
            root.lastError = root._lastErrorDetail.length > 0
                ? root._lastErrorDetail
                : root.activeName.toLowerCase().indexOf("samsung") !== -1
                    ? root._streamFailureMessage()
                    : "TV stream is inactive; retry Connect or use Open app."
            root._reset("")
        }
    }

    Process {
        id: stopProcess
        stdout: StdioCollector { id: stopOutput }
        onExited: exitCode => {
            const data = exitCode === 0 ? root._parse(stopOutput.text) : null
            if (!data?.ok) {
                // Keep the real unit identity for an explicit retry; never
                // claim disconnected while the upstream backend may be alive.
                root.lastError = data?.message || "TV disconnect not confirmed. Retry Disconnect."
                root.statusMessage = ""
                root.phase = "error"
                root._disconnectPending = false
                return
            }
            root._reset("TV disconnected.")
        }
    }

    Timer {
        id: pollTimer
        interval: 2000
        repeat: true
        running: false
        onTriggered: root._poll()
    }
}
