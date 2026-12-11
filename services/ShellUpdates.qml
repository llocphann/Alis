pragma Singleton

import qs
import qs.modules.common
import qs.modules.common.functions
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications

/*
 * Alis shell update checker service.
 * Periodically checks the git repo for new commits and exposes
 * update state to UI widgets. Separate from system Updates service.
 *
 * NOTE: The config directory (~/.config/quickshell/ii) is NOT a git repo.
 * Users clone the repo elsewhere, run ./setup install, which copies files.
 * The actual repo location is stored in version.json during installation.
 */
Singleton {
    IpcHandler {
        target: "shellUpdate"
        function toggle(): void { root.overlayOpen ? root.closeOverlay() : root.openOverlay() }
        function open(): void { root.openOverlay() }
        function close(): void { root.closeOverlay() }
        function check(): void { root.check() }
        function performUpdate(): void { root.performUpdate() }
        function dismiss(): void { root.dismiss() }
        function undismiss(): void { root.undismiss() }
        function diagnose(): string { return root.getDiagnostics() }
    }
    id: root

    // Public state
    property bool hasUpdate: false
    property int commitsBehind: 0
    property string latestMessage: ""
    property string localCommit: ""
    property string remoteCommit: ""
    property string currentBranch: "main"  // Current git branch
    property string _remoteBranch: "main"  // Resolved remote branch (may differ from currentBranch if not pushed)
    readonly property bool isNonMainBranch: currentBranch.length > 0 && currentBranch !== "main" && currentBranch !== "master"
    property bool isChecking: false
    property bool isUpdating: false
    property string lastError: ""
    property bool available: false  // git is available and repo exists

    // Update progress tracking (populated from status file markers)
    property int updateStep: 0           // Current step (1-based, 0 = not started / unknown)
    property int updateTotalSteps: 0     // Total steps reported by setup
    property string updateStepMessage: "" // Human-readable step label
    property string _lastWatchdogStatus: "" // Staleness detection for watchdog

    function clearUpdateProgressUi(): void {
        updateProgressPoller.running = false
        updateWatchdog.stop()
        root.isUpdating = false
        root.updateStep = 0
        root.updateTotalSteps = 0
        root.updateStepMessage = ""
        root._lastWatchdogStatus = ""
    }

    // Notification tracking (prevent spam)
    property bool initialAvailabilityChecked: false
    property bool initialUpdateCheckDone: false
    property bool unavailableNotificationShown: false
    property int consecutiveFetchErrors: 0
    property bool fetchErrorNotificationShown: false

    // Overlay state
    property bool overlayOpen: false
    property bool isFetchingDetails: false
    property string commitLog: ""         // Full git log HEAD..origin/branch
    property string remoteChangelog: ""   // CHANGELOG.md from remote branch
    property string remoteVersion: ""     // VERSION from remote branch
    property string localVersion: ""      // Current local VERSION
    property var localModifications: []   // Files user modified vs manifest

    // Current system info (always available after first check)
    property string installedCommit: ""   // Commit hash from manifest
    property string installedDate: ""     // Install/update date from manifest
    property string recentLocalLog: ""    // Recent local commit history
    property int _openOverlayDelayMs: 0

    // Derived
    readonly property bool enabled: Config.options?.shellUpdates?.enabled ?? true
    readonly property int checkIntervalMs: (Config.options?.shellUpdates?.checkIntervalMinutes ?? 360) * 60 * 1000
    readonly property int startupFreshnessMs: Math.min(root.checkIntervalMs, 30 * 60 * 1000)
    readonly property string lastCheckCachePath: `${Directories.stateUserPath}/shell-update-last-check`
    property real _lastRemoteCheckAt: 0
    readonly property string dismissedCommit: Config.options?.shellUpdates?.dismissedCommit ?? ""
    readonly property string lastNotifiedCommit: Config.options?.shellUpdates?.lastNotifiedCommit ?? ""
    readonly property bool showUpdate: hasUpdate && !isDismissed && !isUpdating
    readonly property bool isDismissed: dismissedCommit.length > 0 && remoteCommit === dismissedCommit

    // Repo path - try to get from version.json, fallback to config dir
    readonly property string configDir: FileUtils.trimFileProtocol(Quickshell.shellPath("."))
    property string repoPath: configDir  // Will be updated after reading version.json
    property string pendingRepoPath: ""
    property bool repoPathLoaded: false
    readonly property string manifestPath: configDir + "/.alis-manifest"
    property string installMode: "unknown"
    property string updateStrategy: "unknown"
    property string installSource: "unknown"
    readonly property bool managedExternally: updateStrategy === "package-manager"
    readonly property bool selfUpdateSupported: updateStrategy === "repo-setup"
    readonly property string unavailableTitle: managedExternally
        ? "Updates Managed Externally"
        : "Updates Unavailable"
    readonly property string unavailableMessage: managedExternally
        ? "This Alis installation is managed outside the runtime copy. Use your package manager or installation workflow to update it."
        : "Repository not found. The update system cannot locate the Alis git repository."
    readonly property string unavailableHint: managedExternally
        ? "Update diagnostics are still available, but in-shell self-update is disabled for this installation mode."
        : "Run './setup doctor' in your terminal to diagnose the issue, or use the diagnose command below."

    // Handler: notify when availability changes to false (after initial check)
    onAvailableChanged: {
        if (initialAvailabilityChecked && !available && !unavailableNotificationShown && !managedExternally) {
            unavailableNotificationShown = true
            Notifications.sendInternal({
                summary: root.unavailableTitle,
                body: root.unavailableHint,
                urgency: "normal",
                timeout: 10000,
                appName: "Alis Shell"
            })
            print("[ShellUpdates] Notification sent: Updates unavailable")
        }
        // Reset notification flag when available becomes true again
        if (available) {
            unavailableNotificationShown = false
        }
    }

    // Handler: notify when a new update is detected
    onHasUpdateChanged: {
        if (!hasUpdate || !available || !initialUpdateCheckDone || isDismissed) return
        if (remoteCommit.length === 0 || remoteCommit === lastNotifiedCommit) return

        const version = root.remoteVersion.length > 0 ? (" v" + root.remoteVersion) : ""
        const commits = root.commitsBehind > 0 ? (root.commitsBehind + " commits behind") : "New version available"
        Notifications.sendInternal({
            summary: "Alis Update Available" + version,
            body: commits + ". Click the update indicator in the bar or open Settings → Services.",
            urgency: "normal",
            timeout: 15000,
            appName: "Alis Shell"
        })
        Config.setNestedValue("shellUpdates.lastNotifiedCommit", remoteCommit)
        print("[ShellUpdates] Notification sent: Update available" + version)
    }

    function _loadLastRemoteCheckAt(): void {
        if (!lastCheckFile.loaded) {
            try { lastCheckFile.reload() } catch (_e) {}
        }
        let cached = 0
        try {
            cached = Number(String(lastCheckFile.text() ?? "").trim())
        } catch (error) {
            cached = 0
        }
        root._lastRemoteCheckAt = Number.isFinite(cached) && cached > 0 ? cached : 0
    }

    function _startupRemoteCheckFresh(): bool {
        root._loadLastRemoteCheckAt()
        return root._lastRemoteCheckAt > 0
            && Date.now() - root._lastRemoteCheckAt < root.startupFreshnessMs
    }

    function _startLocalComparison(): void {
        if (!enabled || isChecking || isUpdating || managedExternally || !available) return
        root.isChecking = true
        root.lastError = ""
        currentBranchProc.running = true
    }

    function check(): void {
        if (!enabled || isChecking || isUpdating || managedExternally) return
        root.isChecking = true
        root.lastError = ""
        fetchProc.running = true
    }

    function _failCheckStart(stage: string): void {
        const message = "Update check failed to start (" + stage + ")."
        root.lastError = message
        root.isChecking = false
        console.warn("[ShellUpdates] " + message)
    }

    function _finishCountFallback(): void {
        root.hasUpdate = root.localCommit !== root.remoteCommit && root.remoteCommit.length > 0
        root.commitsBehind = root.hasUpdate ? 1 : 0
        root.isChecking = false
        root.initialUpdateCheckDone = true
    }

    function _finishCheck(): void {
        root.isChecking = false
        root.initialUpdateCheckDone = true
    }

    // Fetch detailed info for the overlay (commit log, changelog, local mods)
    function fetchDetails(): void {
        if (isFetchingDetails || managedExternally) return
        root.isFetchingDetails = true
        root.commitLog = ""
        root.remoteChangelog = ""
        root.remoteVersion = ""
        root.localVersion = ""
        root.localModifications = []
        commitLogProc.running = true
    }

    function openOverlay(): void {
        const panels = Config.options?.enabledPanels ?? []
        if (!panels.includes("iiShellUpdate")) {
            Config.setNestedValue("enabledPanels", [...panels, "iiShellUpdate"])
        }
        const panelWasOpen = GlobalStates.controlPanelOpen
        const settingsWasOpen = GlobalStates.settingsOverlayOpen ?? false
        GlobalStates.controlPanelOpen = false
        GlobalStates.settingsOverlayOpen = false
        // Always use a minimum delay to ensure other overlays fully close
        // and release keyboard focus before we open
        root._openOverlayDelayMs = (panelWasOpen || settingsWasOpen) ? 600 : 150
        openOverlayTimer.restart()
    }

    Timer {
        id: openOverlayTimer
        interval: root._openOverlayDelayMs
        repeat: false
        onTriggered: {
            root.overlayOpen = true
            root.fetchDetails()
        }
    }

    function closeOverlay(): void {
        root.overlayOpen = false
    }

    function performUpdate(): void {
        if (isUpdating || !hasUpdate || !available || managedExternally) return
        root.isUpdating = true
        root.lastError = ""
        root.updateStep = 0
        root.updateTotalSteps = 0
        root.updateStepMessage = ""
        root._lastWatchdogStatus = ""
        root.overlayOpen = false
        Config.setNestedValue("shellUpdates.dismissedCommit", "")

        const logPath = Directories.updateLogPath
        const statusPath = Directories.updateStatusPath
        const repoDir = root.repoPath
        const useTerminal = Config.options?.shellUpdates?.openTerminalOnUpdate ?? true

        // Bash one-liner: writes the initial 'updating' marker, runs setup, captures
        // exit code. Terminal mode pipes through tee so both the user and the log
        // file see everything; detached mode redirects to the log file only.
        // Terminal always stays open with a summary so people can read what happened.
        const safeLogPath = StringUtils.shellSingleQuoteEscape(logPath)
        const safeStatusPath = StringUtils.shellSingleQuoteEscape(statusPath)
        const safeRepoDir = StringUtils.shellSingleQuoteEscape(repoDir)
        const teeCmd = useTerminal
            ? "./setup -y update 2>&1 | tee '" + safeLogPath + "'; rc=${PIPESTATUS[0]}"
            : "./setup -y -q update > '" + safeLogPath + "' 2>&1; rc=$?"
        const termTail =
            "echo; " +
            "if [ $rc -eq 0 ]; then " +
                "echo 'All good — Alis updated successfully. The shell will restart on its own.'; " +
                "echo 'You can close this window whenever you want.'; " +
            "else " +
                "echo \"failed:$rc\" > '" + safeStatusPath + "'; " +
                "echo \"Something went wrong (exit $rc). Check the output above for details.\"; " +
                "echo 'You can close this window whenever you want.'; " +
            "fi; " +
            "read -r _"
        const detachedTail =
            "if [ $rc -ne 0 ]; then echo \"failed:$rc\" > '" + safeStatusPath + "'; fi"
        const tail = useTerminal ? termTail : detachedTail
        const bashCmd = "echo 'updating' > '" + safeStatusPath + "'; " +
            "cd '" + safeRepoDir + "' && " + teeCmd + "; " + tail

        if (useTerminal) {
            // First token of the configured terminal command (e.g. "kitty -1" -> "kitty").
            // Most supported terminals (foot, kitty, ghostty, alacritty, wezterm, konsole)
            // accept '-e' for "execute this command". WezTerm accepts it via its compat layer.
            const termSlot = (AppLauncher && typeof AppLauncher.commandFor === "function")
                ? AppLauncher.commandFor("terminal") : ""
            const termBin = (termSlot.length > 0 ? termSlot : "kitty").trim().split(/\s+/)[0]
            ShellExec.execDetachedArgs(
                [termBin, "-e", "/usr/bin/bash", "-c", bashCmd],
                "Update Alis", repoDir)
            print("[ShellUpdates] Update launched in terminal (" + termBin + ") from: " + repoDir)
        } else {
            // Detached background — same path as before the terminal toggle existed.
            Quickshell.execDetached(["/usr/bin/bash", "-c", bashCmd])
            print("[ShellUpdates] Update launched (detached) from: " + repoDir)
        }
        print("[ShellUpdates] Log: " + logPath + " | Status: " + statusPath)
        // Start watchdog — if shell hasn't restarted after timeout, check status file
        updateWatchdog.restart()
        // Start progress poller — reads status file every 2s for live progress
        updateProgressPoller.restart()
    }

    function dismiss(): void {
        if (remoteCommit.length > 0) {
            Config.setNestedValue("shellUpdates.dismissedCommit", remoteCommit)
        }
        root.overlayOpen = false
    }

    function undismiss(): void {
        Config.setNestedValue("shellUpdates.dismissedCommit", "")
    }

    function getDiagnostics(): string {
        const diag = {
            available: root.available,
            repoPath: root.repoPath,
            repoPathLoaded: root.repoPathLoaded,
            configDir: root.configDir,
            versionJsonPath: Directories.shellConfig + "/version.json",
            installMode: root.installMode,
            updateStrategy: root.updateStrategy,
            installSource: root.installSource,
            selfUpdateSupported: root.selfUpdateSupported,
            gitAvailable: root.available,
            lastError: root.lastError,
            consecutiveFetchErrors: root.consecutiveFetchErrors,
            hasUpdate: root.hasUpdate,
            commitsBehind: root.commitsBehind,
            localCommit: root.localCommit,
            remoteCommit: root.remoteCommit,
            currentBranch: root.currentBranch,
            localVersion: root.localVersion,
            remoteVersion: root.remoteVersion,
            overlayOpen: root.overlayOpen,
            isFetchingDetails: root.isFetchingDetails,
            lastRemoteCheckAt: root._lastRemoteCheckAt,
            startupFreshnessMs: root.startupFreshnessMs
        }
        return JSON.stringify(diag, null, 2)
    }

    FileView {
        id: lastCheckFile
        path: root.lastCheckCachePath
        watchChanges: false
        blockLoading: false
        printErrors: false
        onLoaded: {
            const cached = Number(String(lastCheckFile.text() ?? "").trim())
            if (Number.isFinite(cached) && cached > 0)
                root._lastRemoteCheckAt = cached
        }
    }

    // Initial check after startup delay
    Timer {
        id: startupDelay
        interval: 5000  // 5s after shell starts (quick first check)
        repeat: false
        running: root.enabled && Config.ready
        onTriggered: {
            print("[ShellUpdates] Loading repo path from version.json...")
            root._loadRepoPathFromVersion()
        }
    }

    // ─────────────────────────────────────────────────────────────────────────
    // Resume update display after shell restart
    // ─────────────────────────────────────────────────────────────────────────
    // `setup update` triggers `systemctl --user restart alis.service` as its
    // last step, killing the shell mid-flow. The new shell instance must
    // detect the prior state from the status file and either clean up
    // (if the final step was reached) or resume polling so the bar indicator
    // and overlay don't go silent while the update keeps running underneath.
    property bool _resumeCheckPending: false
    FileView {
        id: updateResumeFile
        path: Directories.updateStatusPath
        watchChanges: false
        blockLoading: false
        printErrors: false
        onLoaded: {
            if (!root._resumeCheckPending)
                return
            root._resumeCheckPending = false
            const status = String(updateResumeFile.text() ?? "").trim()
            if (status.length > 0)
                updateResumeReader.running = true
        }
        onLoadFailed: root._resumeCheckPending = false
    }

    Timer {
        id: resumeUpdateCheck
        interval: 1000  // 1s — get the indicator back up fast
        repeat: false
        running: true
        onTriggered: {
            if (updateResumeFile.loaded) {
                const status = String(updateResumeFile.text() ?? "").trim()
                if (status.length > 0)
                    updateResumeReader.running = true
                return
            }
            root._resumeCheckPending = true
            try {
                updateResumeFile.reload()
            } catch (error) {
                root._resumeCheckPending = false
            }
        }
    }

    Process {
        id: updateResumeReader
        running: false
        command: ["/usr/bin/bash", "-c", `
            status_file="$1"
            if [ ! -f "$status_file" ]; then exit 1; fi

            now=$(/usr/bin/date +%s)
            if read -r uptime _ < /proc/uptime; then
                uptime_s=$(/usr/bin/printf '%s\n' "$uptime" | /usr/bin/cut -d. -f1)
            else
                uptime_s=0
            fi
            boot_epoch=$((now - uptime_s))
            mtime=$(/usr/bin/stat -c %Y "$status_file" 2>/dev/null || echo 0)

            if [ "$mtime" -lt "$boot_epoch" ]; then
                echo "stale"
            else
                /usr/bin/cat "$status_file"
            fi
        `, "_", Directories.updateStatusPath]
        stdout: StdioCollector {
            onStreamFinished: {
                const status = (text ?? "").trim()
                if (status.length === 0) return

                if (status === "stale") {
                    print("[ShellUpdates] Clearing stale update-status from previous boot")
                    clearStatusFileProc.running = true
                    return
                }

                if (status === "success") {
                    // Previous update finished cleanly — clear stale marker
                    clearStatusFileProc.running = true
                    return
                }

                if (status.startsWith("failed")) {
                    const code = status.split(":")[1] || "unknown"
                    root.lastError = "Last update failed (exit " + code + "). Check " + Directories.updateLogPath + " for details."
                    print("[ShellUpdates] Detected failed update from previous shell: exit " + code)
                    clearStatusFileProc.running = true
                    return
                }

                if (status.startsWith("progress:")) {
                    const parts = status.split(":")
                    const step = parts.length > 1 ? (parseInt(parts[1]) || 0) : 0
                    const total = parts.length > 2 ? (parseInt(parts[2]) || 0) : 0
                    const msg = parts.length > 3 ? parts.slice(3).join(":") : ""

                    // Final step reached — the restart we just survived was
                    // the last action. Mark complete and clear.
                    if (total > 0 && step >= total) {
                        print("[ShellUpdates] Resume detected final step (" + step + "/" + total + "), assuming complete: " + msg)
                        clearStatusFileProc.running = true
                        return
                    }

                    // Mid-flight update — restore visible state and keep polling
                    root.updateStep = step
                    root.updateTotalSteps = total
                    root.updateStepMessage = msg
                    root._lastWatchdogStatus = status
                    root.isUpdating = true
                    updateProgressPoller.restart()
                    updateWatchdog.restart()
                    print("[ShellUpdates] Resuming in-flight update display: " + status)
                    return
                }

                if (status === "updating") {
                    // Initial marker, no granular progress yet
                    root.isUpdating = true
                    updateProgressPoller.restart()
                    updateWatchdog.restart()
                    print("[ShellUpdates] Resuming update display (no granular progress yet)")
                    return
                }

                print("[ShellUpdates] Unknown status file content on resume: '" + status + "'")
            }
        }
    }

    Process {
        id: clearStatusFileProc
        running: false
        command: ["rm", "-f", Directories.updateStatusPath]
    }

    // Load repo path from version.json without spawning cat.
    property bool _versionLoadPending: false
    FileView {
        id: versionFile
        path: Directories.shellConfig + "/version.json"
        watchChanges: false
        blockLoading: false
        printErrors: false
        onLoaded: {
            if (!root._versionLoadPending)
                return
            root._versionLoadPending = false
            root._parseRepoPathFromVersion(String(versionFile.text() ?? ""))
        }
        onLoadFailed: {
            if (!root._versionLoadPending)
                return
            root._versionLoadPending = false
            root._parseRepoPathFromVersion("")
        }
    }

    function _loadRepoPathFromVersion(): void {
        if (versionFile.loaded) {
            root._parseRepoPathFromVersion(String(versionFile.text() ?? ""))
            return
        }
        root._versionLoadPending = true
        try {
            versionFile.reload()
        } catch (error) {
            root._versionLoadPending = false
            root._parseRepoPathFromVersion("")
        }
    }

    function _parseRepoPathFromVersion(raw: string): void {

        try {
            const json = JSON.parse(raw || "{}")
                    const storedCommit = String(json.commit ?? "").trim()
                    const storedDate = String(json.installedAt ?? json.installed_at ?? "").trim()
                    if (storedCommit.length > 0 && root.installedCommit.length === 0) {
                        root.installedCommit = storedCommit
                    }
                    if (storedDate.length > 0 && root.installedDate.length === 0) {
                        root.installedDate = storedDate
                    }
                    const storedInstallMode = json.installMode ?? json.install_mode ?? ""
                    const storedUpdateStrategy = json.updateStrategy ?? json.update_strategy ?? ""
                    const storedSource = json.installSource ?? json.install_source ?? json.source ?? ""
                    if (storedInstallMode.length > 0) {
                        root.installMode = storedInstallMode
                    }
                    if (storedUpdateStrategy.length > 0) {
                        root.updateStrategy = storedUpdateStrategy
                    }
                    if (storedSource.length > 0) {
                        root.installSource = storedSource
                    }
                    const storedRepoPath = json.repoPath ?? json.repo_path ?? ""
                    if (storedRepoPath.length > 0 && root.installMode === "unknown") {
                        root.installMode = "repo-copy"
                    }
                    if (storedRepoPath.length > 0 && root.updateStrategy === "unknown") {
                        root.updateStrategy = "repo-setup"
                    }
                    if (root.managedExternally) {
                        root.repoPathLoaded = true
                        root.initialAvailabilityChecked = true
                        root.initialUpdateCheckDone = true
                        root.available = false
                        print("[ShellUpdates] Update strategy is managed externally: " + root.updateStrategy)
                        return
                    }
                    if (storedRepoPath.length > 0) {
                        root.pendingRepoPath = storedRepoPath
                        preferConfigRepoProc.running = true
                        return
                    }
                } catch (e) {
                    print("[ShellUpdates] Failed to parse version.json: " + e)
                }
        // No repo_path in version.json, try to find it
        print("[ShellUpdates] No repo_path in version.json, searching for repository...")
        searchRepoProc.running = true
    }

    Process {
        id: preferConfigRepoProc
        running: false
        property bool _exited: false
        property int _exitCode: -1
        property string _stdoutText: ""
        property bool _stdoutDone: false
        property bool _finalized: false
        command: [
            "/usr/bin/bash", "-c",
            "p='" + root.configDir + "'; [[ -d \"$p/.git\" && -f \"$p/setup\" && -f \"$p/shell.qml\" ]] && echo OK || echo ''"
        ]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            preferConfigRepoFlushTimer.stop()
            const ok = (_exitCode === 0 && _stdoutText.trim() === "OK")
            if (ok) {
                root.repoPath = root.configDir
                root.installMode = "repo-link"
                root.updateStrategy = "repo-setup"
                root.repoPathLoaded = true
                print("[ShellUpdates] Using active config checkout as repo path: " + root.repoPath)
                persistRepoPathProc.running = true
                availabilityProc.running = true
            } else if (root.pendingRepoPath.length > 0) {
                root.repoPath = root.pendingRepoPath
                root.pendingRepoPath = ""
                print("[ShellUpdates] Using repo path from version.json: " + root.repoPath)
                root.repoPathLoaded = true
                validateRepoPathProc.running = true
            } else {
                searchRepoProc.running = true
            }
        }
        onRunningChanged: {
            if (running) {
                _exited = false
                _exitCode = -1
                _stdoutText = ""
                _stdoutDone = false
                _finalized = false
                preferConfigRepoFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                preferConfigRepoProc._stdoutText = (text ?? "")
                preferConfigRepoProc._stdoutDone = true
                if (preferConfigRepoProc._exited)
                    preferConfigRepoProc._finalize()
            }
        }
        onExited: (exitCode, exitStatus) => {
            preferConfigRepoProc._exited = true
            preferConfigRepoProc._exitCode = exitCode
            if (preferConfigRepoProc._stdoutDone)
                preferConfigRepoProc._finalize()
            else
                preferConfigRepoFlushTimer.restart()
        }
    }

    Timer {
        id: preferConfigRepoFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (preferConfigRepoProc._exited && !preferConfigRepoProc._finalized)
                preferConfigRepoProc._finalize()
        }
    }

    Process {
        id: validateRepoPathProc
        running: false
        property bool _exited: false
        property int _exitCode: -1
        property string _stdoutText: ""
        property bool _stdoutDone: false
        property bool _finalized: false
        command: [
            "/usr/bin/bash", "-c",
            "p='" + root.repoPath + "'; [[ -d \"$p/.git\" && -f \"$p/setup\" && -f \"$p/shell.qml\" ]] && echo OK || echo ''"
        ]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            validateRepoPathFlushTimer.stop()
            const ok = (_exitCode === 0 && _stdoutText.trim() === "OK")
            if (ok) {
                availabilityProc.running = true
            } else {
                print("[ShellUpdates] repo_path from version.json is invalid, searching for repository...")
                searchRepoProc.running = true
            }
        }
        onRunningChanged: {
            if (running) {
                _exited = false
                _exitCode = -1
                _stdoutText = ""
                _stdoutDone = false
                _finalized = false
                validateRepoPathFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                validateRepoPathProc._stdoutText = (text ?? "")
                validateRepoPathProc._stdoutDone = true
                if (validateRepoPathProc._exited)
                    validateRepoPathProc._finalize()
            }
        }
        onExited: (exitCode, exitStatus) => {
            validateRepoPathProc._exited = true
            validateRepoPathProc._exitCode = exitCode
            if (validateRepoPathProc._stdoutDone)
                validateRepoPathProc._finalize()
            else
                validateRepoPathFlushTimer.restart()
        }
    }

    Timer {
        id: validateRepoPathFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (validateRepoPathProc._exited && !validateRepoPathProc._finalized)
                validateRepoPathProc._finalize()
        }
    }

    // Search for repository — check config dir (dev), then use `find` on common parent dirs
    Process {
        id: searchRepoProc
        running: false
        property bool _exited: false
        property string _stdoutText: ""
        property bool _stdoutDone: false
        property bool _finalized: false
        command: [
            "/usr/bin/bash", "-c",
            // First check if config dir itself is a git repo (dev setup)
            "if [[ -d \"" + root.configDir + "/.git\" ]]; then echo \"" + root.configDir + "\"; exit 0; fi; " +
            // Search for a git repo containing setup + shell.qml (our repo signature)
            // Check common locations first, then broader search
            "for dir in ~/illogical-impulse ~/alis ~/Alis " +
            "~/.local/src/illogical-impulse ~/.local/src/alis " +
            "~/Projects/illogical-impulse ~/Projects/alis " +
            "~/Downloads/illogical-impulse ~/Downloads/alis " +
            "~/src/illogical-impulse ~/src/alis; do " +
            "if [[ -d \"$dir/.git\" && -f \"$dir/setup\" && -f \"$dir/shell.qml\" ]]; then echo \"$dir\"; exit 0; fi; done; " +
            // Last resort: find in home (max depth 3, timeout 2s)
            "timeout 2 find \"$HOME\" -maxdepth 3 -name setup \\( -path '*/alis/setup' -o -path '*/illogical-impulse/setup' -o -path '*/ii/setup' \\) 2>/dev/null | while read -r f; do [[ -f \"$(dirname \"$f\")/shell.qml\" ]] && dirname \"$f\" && break; done; "
        ]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            searchRepoFlushTimer.stop()
            const foundPath = _stdoutText.trim()
            if (foundPath.length > 0) {
                root.repoPath = foundPath
                if (root.installMode === "unknown") {
                    root.installMode = foundPath === root.configDir ? "repo-link" : "repo-copy"
                }
                if (root.updateStrategy === "unknown") {
                    root.updateStrategy = "repo-setup"
                }
                print("[ShellUpdates] Found repository at: " + root.repoPath)
                // Persist found path to version.json to avoid repeated searches
                persistRepoPathProc.running = true
            } else {
                print("[ShellUpdates] Repository not found, using config dir: " + root.configDir)
                print("[ShellUpdates] Update feature will not be available")
            }
            root.repoPathLoaded = true
            // Now check git availability
            availabilityProc.running = true
        }
        onRunningChanged: {
            if (running) {
                _exited = false
                _stdoutText = ""
                _stdoutDone = false
                _finalized = false
                searchRepoFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                searchRepoProc._stdoutText = (text ?? "")
                searchRepoProc._stdoutDone = true
                if (searchRepoProc._exited)
                    searchRepoProc._finalize()
            }
        }
        onExited: (exitCode, exitStatus) => {
            searchRepoProc._exited = true
            if (searchRepoProc._stdoutDone)
                searchRepoProc._finalize()
            else
                searchRepoFlushTimer.restart()
        }
    }

    Timer {
        id: searchRepoFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (searchRepoProc._exited && !searchRepoProc._finalized)
                searchRepoProc._finalize()
        }
    }

    // Persist found repo path to version.json
    Process {
        id: persistRepoPathProc
        running: false
        command: [
            "/usr/bin/python3", "-c",
            "import json,os,sys,tempfile\npath,repo,imode,ustrat=sys.argv[1:5]\ntry:\n with open(path,'r',encoding='utf-8') as f: data=json.load(f)\nexcept Exception: data={}\ndata['repo_path']=repo\ndata['repoPath']=repo\ndata['install_mode']=imode\ndata['installMode']=imode\ndata['update_strategy']=ustrat\ndata['updateStrategy']=ustrat\ndirname=os.path.dirname(path) or '.'\nos.makedirs(dirname,exist_ok=True)\nfd,tmp=tempfile.mkstemp(dir=dirname)\nwith os.fdopen(fd,'w',encoding='utf-8') as f: json.dump(data,f,ensure_ascii=False,indent=2)\nos.replace(tmp,path)\nprint('Updated')",
            Directories.shellConfig + "/version.json",
            root.repoPath,
            root.installMode,
            root.updateStrategy
        ]
        stdout: StdioCollector {
            onStreamFinished: {
                const result = (text ?? "").trim()
                if (result === "Updated") {
                    print("[ShellUpdates] Persisted repo_path to version.json: " + root.repoPath)
                }
            }
        }
    }

    // Periodic check
    Timer {
        id: periodicCheck
        interval: root.checkIntervalMs
        repeat: true
        running: root.enabled && root.available && Config.ready
        onTriggered: root.check()
    }

    // Also check when config becomes ready (session restore)
    Connections {
        target: Config
        function onReadyChanged() {
            if (Config.ready && root.enabled) {
                startupDelay.restart()
            }
        }
    }

    // Lightweight git command prefix — disables LFS filter and auto-gc to prevent
    // CPU spikes from global git-lfs config on repos with zero LFS objects.
    readonly property var _gitCmd: [
        "nice", "-n", "19",
        "git",
        "-c", "filter.lfs.process=",
        "-c", "filter.lfs.required=false",
        "-c", "filter.lfs.smudge=",
        "-c", "filter.lfs.clean=",
        "-c", "gc.auto=0",
        "-C", root.repoPath
    ]

    // Step 1: Check if git is available
    Process {
        id: availabilityProc
        running: false
        command: [...root._gitCmd, "rev-parse", "--git-dir"]
        onExited: (exitCode, exitStatus) => {
            if (root.managedExternally) {
                root.available = false
                root.initialAvailabilityChecked = true
                root.initialUpdateCheckDone = true
                return
            }
            root.available = (exitCode === 0)
            root.initialAvailabilityChecked = true
            print("[ShellUpdates] Git available: " + root.available)
            if (root.available) {
                // Load system info (manifest + local log) before checking for updates
                root._loadManifestInfo()
            }
        }
    }

    // Step 1b: Parse manifest for installed commit and date without a shell helper.
    property bool _manifestLoadPending: false
    FileView {
        id: manifestFile
        path: root.manifestPath
        watchChanges: false
        blockLoading: false
        printErrors: false
        onLoaded: {
            if (!root._manifestLoadPending)
                return
            root._manifestLoadPending = false
            root._parseManifestInfo(String(manifestFile.text() ?? ""))
        }
        onLoadFailed: {
            if (!root._manifestLoadPending)
                return
            root._manifestLoadPending = false
            root._parseManifestInfo("")
        }
    }

    function _loadManifestInfo(): void {
        if (manifestFile.loaded) {
            root._parseManifestInfo(String(manifestFile.text() ?? ""))
            return
        }
        root._manifestLoadPending = true
        try {
            manifestFile.reload()
        } catch (error) {
            root._manifestLoadPending = false
            root._parseManifestInfo("")
        }
    }

    function _parseManifestInfo(raw: string): void {
        const lines = String(raw ?? "").trim().split("\n").slice(0, 3)
        for (const line of lines) {
            const normalized = line.startsWith("# ") ? line.substring(2) : line
            if (normalized.startsWith("generated: ")) {
                root.installedDate = normalized.substring(11).trim()
            } else if (normalized.startsWith("commit: ")) {
                root.installedCommit = normalized.substring(8).trim()
            }
        }
        if (root.installedCommit.length === 0 || root.installedDate.length === 0) {
            try {
                const vJson = JSON.parse(String(versionFile.text() ?? "") || "{}")
                if (root.installedCommit.length === 0 && vJson.commit)
                    root.installedCommit = String(vJson.commit).trim()
                const fallbackDate = vJson.installedAt ?? vJson.installed_at ?? ""
                if (root.installedDate.length === 0 && fallbackDate)
                    root.installedDate = String(fallbackDate).trim()
            } catch (e) {}
        }
        print("[ShellUpdates] Manifest: commit=" + root.installedCommit + " date=" + root.installedDate)
        recentLocalLogProc.running = true
    }

    // Step 1c: Get recent local commit history (last 15 commits)
    Process {
        id: recentLocalLogProc
        running: false
        property bool _exited: false
        property bool _stdoutDone: false
        property bool _finalized: false
        command: [
            ...root._gitCmd, "log",
            "--pretty=format:%h|%s|%cr|%an",
            "-15"
        ]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            recentLocalLogFlushTimer.stop()
            root._loadLocalVersion()
        }
        onRunningChanged: {
            if (running) {
                _exited = false
                _stdoutDone = false
                _finalized = false
                recentLocalLogFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.recentLocalLog = (text ?? "").trim()
                recentLocalLogProc._stdoutDone = true
                if (recentLocalLogProc._exited)
                    recentLocalLogProc._finalize()
            }
        }
        onExited: (exitCode, exitStatus) => {
            recentLocalLogProc._exited = true
            if (recentLocalLogProc._stdoutDone)
                recentLocalLogProc._finalize()
            else
                recentLocalLogFlushTimer.restart()
        }
    }

    Timer {
        id: recentLocalLogFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (recentLocalLogProc._exited && !recentLocalLogProc._finalized)
                recentLocalLogProc._finalize()
        }
    }

    function _loadLocalVersion(): void {
        root.localVersion = ""
        if (root._startupRemoteCheckFresh()) {
            print("[ShellUpdates] Reusing fresh remote refs on startup; skipping network fetch")
            root._startLocalComparison()
            return
        }
        root.check()
    }

    // Step 2: Fetch from remote
    Process {
        id: fetchProc
        property bool startObserved: false
        running: false
        command: [...root._gitCmd, "fetch", "origin", "--quiet", "--no-tags"]
        onRunningChanged: {
            if (fetchProc.running) {
                fetchProc.startObserved = false
                return
            }
            if (fetchProc.startObserved)
                return

            root._failCheckStart("fetch")
        }
        onStarted: fetchProc.startObserved = true
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0) {
                root.isChecking = false
                root.consecutiveFetchErrors++
                print("[ShellUpdates] Fetch failed (attempt " + root.consecutiveFetchErrors + ")")

                // Notify after 3 consecutive failures (persistent problem)
                if (root.consecutiveFetchErrors >= 3 && !root.fetchErrorNotificationShown) {
                    root.fetchErrorNotificationShown = true
                    const title = "Alis Update Check Failed"
                    const body = "Cannot reach remote repository. Check your internet connection or run './setup doctor'."
                    Notifications.sendInternal({
                        summary: title,
                        body: body,
                        urgency: "low",
                        timeout: 8000,
                        appName: "Alis Shell"
                    })
                    print("[ShellUpdates] Notification sent: Persistent fetch errors")
                }
                return
            }
            // Success - reset error counters and persist remote freshness so a
            // quick shell restart can rebuild update state from the fetched refs
            // without immediately hitting the network again.
            root.consecutiveFetchErrors = 0
            root.fetchErrorNotificationShown = false
            const now = Date.now()
            root._lastRemoteCheckAt = now
            lastCheckFile.setText(String(Math.floor(now)))
            currentBranchProc.running = true
        }
    }

    // Step 3: Get current branch
    Process {
        id: currentBranchProc
        property bool startObserved: false
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false
        running: false
        command: [...root._gitCmd, "rev-parse", "--abbrev-ref", "HEAD"]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            currentBranchFlushTimer.stop()
            if (_exitCode !== 0) {
                root.isChecking = false
                return
            }
            localCommitProc.running = true
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.currentBranch = (text ?? "").trim()
                print("[ShellUpdates] Current branch: " + root.currentBranch)
                currentBranchProc._stdoutDone = true
                if (currentBranchProc._exited)
                    currentBranchProc._finalize()
            }
        }
        onRunningChanged: {
            if (currentBranchProc.running) {
                currentBranchProc.startObserved = false
                currentBranchProc._exited = false
                currentBranchProc._exitCode = -1
                currentBranchProc._stdoutDone = false
                currentBranchProc._finalized = false
                currentBranchFlushTimer.stop()
                return
            }
            if (currentBranchProc.startObserved)
                return

            root._failCheckStart("branch lookup")
        }
        onStarted: currentBranchProc.startObserved = true
        onExited: (exitCode, exitStatus) => {
            currentBranchProc._exited = true
            currentBranchProc._exitCode = exitCode
            if (currentBranchProc._stdoutDone)
                currentBranchProc._finalize()
            else
                currentBranchFlushTimer.restart()
        }
    }

    Timer {
        id: currentBranchFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (currentBranchProc._exited && !currentBranchProc._finalized)
                currentBranchProc._finalize()
        }
    }

    // Step 4: Get local commit
    Process {
        id: localCommitProc
        property bool startObserved: false
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false
        running: false
        command: [...root._gitCmd, "rev-parse", "--short", "HEAD"]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            localCommitFlushTimer.stop()
            if (_exitCode !== 0) {
                root.isChecking = false
                return
            }
            remoteCommitProc.running = true
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.localCommit = (text ?? "").trim()
                localCommitProc._stdoutDone = true
                if (localCommitProc._exited)
                    localCommitProc._finalize()
            }
        }
        onRunningChanged: {
            if (localCommitProc.running) {
                localCommitProc.startObserved = false
                localCommitProc._exited = false
                localCommitProc._exitCode = -1
                localCommitProc._stdoutDone = false
                localCommitProc._finalized = false
                localCommitFlushTimer.stop()
                return
            }
            if (localCommitProc.startObserved)
                return

            root._failCheckStart("local commit lookup")
        }
        onStarted: localCommitProc.startObserved = true
        onExited: (exitCode, exitStatus) => {
            localCommitProc._exited = true
            localCommitProc._exitCode = exitCode
            if (localCommitProc._stdoutDone)
                localCommitProc._finalize()
            else
                localCommitFlushTimer.restart()
        }
    }

    Timer {
        id: localCommitFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (localCommitProc._exited && !localCommitProc._finalized)
                localCommitProc._finalize()
        }
    }

    // Step 5: Get remote commit
    Process {
        id: remoteCommitProc
        property bool startObserved: false
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false
        running: false
        command: [...root._gitCmd, "rev-parse", "--short", "origin/" + root.currentBranch]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            remoteCommitFlushTimer.stop()
            if (_exitCode !== 0) {
                // Try origin/main as fallback (in case branch doesn't exist remotely)
                remoteCommitFallbackProc.running = true
                return
            }
            root._remoteBranch = root.currentBranch
            countCommitsProc.running = true
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.remoteCommit = (text ?? "").trim()
                remoteCommitProc._stdoutDone = true
                if (remoteCommitProc._exited)
                    remoteCommitProc._finalize()
            }
        }
        onRunningChanged: {
            if (remoteCommitProc.running) {
                remoteCommitProc.startObserved = false
                remoteCommitProc._exited = false
                remoteCommitProc._exitCode = -1
                remoteCommitProc._stdoutDone = false
                remoteCommitProc._finalized = false
                remoteCommitFlushTimer.stop()
                return
            }
            if (remoteCommitProc.startObserved)
                return

            console.warn("[ShellUpdates] Remote branch lookup failed to start; trying origin/main")
            remoteCommitFallbackProc.running = true
        }
        onStarted: remoteCommitProc.startObserved = true
        onExited: (exitCode, exitStatus) => {
            remoteCommitProc._exited = true
            remoteCommitProc._exitCode = exitCode
            if (remoteCommitProc._stdoutDone)
                remoteCommitProc._finalize()
            else
                remoteCommitFlushTimer.restart()
        }
    }

    Timer {
        id: remoteCommitFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (remoteCommitProc._exited && !remoteCommitProc._finalized)
                remoteCommitProc._finalize()
        }
    }

    // Step 5b: Fallback to origin/main
    Process {
        id: remoteCommitFallbackProc
        property bool startObserved: false
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false
        running: false
        command: [...root._gitCmd, "rev-parse", "--short", "origin/main"]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            remoteCommitFallbackFlushTimer.stop()
            if (_exitCode !== 0) {
                // Try origin/master as last resort
                remoteCommitFallback2Proc.running = true
                return
            }
            root._remoteBranch = "main"
            countCommitsProc.running = true
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.remoteCommit = (text ?? "").trim()
                remoteCommitFallbackProc._stdoutDone = true
                if (remoteCommitFallbackProc._exited)
                    remoteCommitFallbackProc._finalize()
            }
        }
        onRunningChanged: {
            if (remoteCommitFallbackProc.running) {
                remoteCommitFallbackProc.startObserved = false
                remoteCommitFallbackProc._exited = false
                remoteCommitFallbackProc._exitCode = -1
                remoteCommitFallbackProc._stdoutDone = false
                remoteCommitFallbackProc._finalized = false
                remoteCommitFallbackFlushTimer.stop()
                return
            }
            if (remoteCommitFallbackProc.startObserved)
                return

            console.warn("[ShellUpdates] origin/main lookup failed to start; trying origin/master")
            remoteCommitFallback2Proc.running = true
        }
        onStarted: remoteCommitFallbackProc.startObserved = true
        onExited: (exitCode, exitStatus) => {
            remoteCommitFallbackProc._exited = true
            remoteCommitFallbackProc._exitCode = exitCode
            if (remoteCommitFallbackProc._stdoutDone)
                remoteCommitFallbackProc._finalize()
            else
                remoteCommitFallbackFlushTimer.restart()
        }
    }

    Timer {
        id: remoteCommitFallbackFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (remoteCommitFallbackProc._exited && !remoteCommitFallbackProc._finalized)
                remoteCommitFallbackProc._finalize()
        }
    }

    // Step 5c: Fallback to origin/master
    Process {
        id: remoteCommitFallback2Proc
        property bool startObserved: false
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false
        running: false
        command: [...root._gitCmd, "rev-parse", "--short", "origin/master"]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            remoteCommitFallback2FlushTimer.stop()
            if (_exitCode !== 0) {
                root.isChecking = false
                return
            }
            root._remoteBranch = "master"
            countCommitsProc.running = true
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.remoteCommit = (text ?? "").trim()
                remoteCommitFallback2Proc._stdoutDone = true
                if (remoteCommitFallback2Proc._exited)
                    remoteCommitFallback2Proc._finalize()
            }
        }
        onRunningChanged: {
            if (remoteCommitFallback2Proc.running) {
                remoteCommitFallback2Proc.startObserved = false
                remoteCommitFallback2Proc._exited = false
                remoteCommitFallback2Proc._exitCode = -1
                remoteCommitFallback2Proc._stdoutDone = false
                remoteCommitFallback2Proc._finalized = false
                remoteCommitFallback2FlushTimer.stop()
                return
            }
            if (remoteCommitFallback2Proc.startObserved)
                return

            root._failCheckStart("remote commit lookup")
        }
        onStarted: remoteCommitFallback2Proc.startObserved = true
        onExited: (exitCode, exitStatus) => {
            remoteCommitFallback2Proc._exited = true
            remoteCommitFallback2Proc._exitCode = exitCode
            if (remoteCommitFallback2Proc._stdoutDone)
                remoteCommitFallback2Proc._finalize()
            else
                remoteCommitFallback2FlushTimer.restart()
        }
    }

    Timer {
        id: remoteCommitFallback2FlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (remoteCommitFallback2Proc._exited && !remoteCommitFallback2Proc._finalized)
                remoteCommitFallback2Proc._finalize()
        }
    }

    // Step 6: Count commits behind
    Process {
        id: countCommitsProc
        property bool startObserved: false
        property bool _exited: false
        property int _exitCode: -1
        property bool _stdoutDone: false
        property bool _finalized: false
        running: false
        command: [...root._gitCmd, "rev-list", "--count", "HEAD..origin/" + root._remoteBranch]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            countCommitsFlushTimer.stop()
            if (_exitCode !== 0) {
                // Fallback: compare commits directly
                root._finishCountFallback()
                return
            }
            root.hasUpdate = root.commitsBehind > 0
            print("[ShellUpdates] Commits behind: " + root.commitsBehind + ", hasUpdate: " + root.hasUpdate)
            if (root.hasUpdate) {
                latestMessageProc.running = true
            } else {
                root._finishCheck()
                print("[ShellUpdates] Up to date (" + root.localCommit + ")")
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                const count = parseInt((text ?? "0").trim())
                root.commitsBehind = isNaN(count) ? 0 : count
                countCommitsProc._stdoutDone = true
                if (countCommitsProc._exited)
                    countCommitsProc._finalize()
            }
        }
        onRunningChanged: {
            if (countCommitsProc.running) {
                countCommitsProc.startObserved = false
                countCommitsProc._exited = false
                countCommitsProc._exitCode = -1
                countCommitsProc._stdoutDone = false
                countCommitsProc._finalized = false
                countCommitsFlushTimer.stop()
                return
            }
            if (countCommitsProc.startObserved)
                return

            console.warn("[ShellUpdates] Commit-count lookup failed to start; comparing commit IDs directly")
            root._finishCountFallback()
        }
        onStarted: countCommitsProc.startObserved = true
        onExited: (exitCode, exitStatus) => {
            countCommitsProc._exited = true
            countCommitsProc._exitCode = exitCode
            if (countCommitsProc._stdoutDone)
                countCommitsProc._finalize()
            else
                countCommitsFlushTimer.restart()
        }
    }

    Timer {
        id: countCommitsFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (countCommitsProc._exited && !countCommitsProc._finalized)
                countCommitsProc._finalize()
        }
    }

    // Step 7: Get latest commit message from remote
    Process {
        id: latestMessageProc
        property bool startObserved: false
        property bool _exited: false
        property bool _stdoutDone: false
        property bool _finalized: false
        running: false
        command: [...root._gitCmd, "log", "--oneline", "-1", "origin/" + root._remoteBranch]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            latestMessageFlushTimer.stop()
            root._finishCheck()
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.latestMessage = (text ?? "").trim()
                latestMessageProc._stdoutDone = true
                if (latestMessageProc._exited)
                    latestMessageProc._finalize()
            }
        }
        onRunningChanged: {
            if (latestMessageProc.running) {
                latestMessageProc.startObserved = false
                latestMessageProc._exited = false
                latestMessageProc._stdoutDone = false
                latestMessageProc._finalized = false
                latestMessageFlushTimer.stop()
                return
            }
            if (latestMessageProc.startObserved)
                return

            root.latestMessage = ""
            console.warn("[ShellUpdates] Latest-message lookup failed to start; keeping update state without message")
            root._finishCheck()
        }
        onStarted: latestMessageProc.startObserved = true
        onExited: (exitCode, exitStatus) => {
            latestMessageProc._exited = true
            if (latestMessageProc._stdoutDone)
                latestMessageProc._finalize()
            else
                latestMessageFlushTimer.restart()
        }
    }

    Timer {
        id: latestMessageFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (latestMessageProc._exited && !latestMessageProc._finalized)
                latestMessageProc._finalize()
        }
    }

    // =========================================================================
    // Detail fetching (on-demand when overlay opens)
    // =========================================================================

    // Detail Step 1: Get commit log between local and remote
    Process {
        id: commitLogProc
        property bool _exited: false
        property bool _stdoutDone: false
        property bool _finalized: false
        running: false
        command: [
            ...root._gitCmd, "log",
            "--pretty=format:%h|%s|%cr|%an",
            "HEAD..origin/" + root._remoteBranch
        ]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            commitLogFlushTimer.stop()
            remoteChangelogProc.running = true
        }
        onRunningChanged: {
            if (running) {
                _exited = false
                _stdoutDone = false
                _finalized = false
                commitLogFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.commitLog = (text ?? "").trim()
                commitLogProc._stdoutDone = true
                if (commitLogProc._exited)
                    commitLogProc._finalize()
            }
        }
        onExited: (exitCode, exitStatus) => {
            commitLogProc._exited = true
            if (commitLogProc._stdoutDone)
                commitLogProc._finalize()
            else
                commitLogFlushTimer.restart()
        }
    }

    Timer {
        id: commitLogFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (commitLogProc._exited && !commitLogProc._finalized)
                commitLogProc._finalize()
        }
    }

    // Detail Step 2: Get remote CHANGELOG.md (first 200 lines)
    Process {
        id: remoteChangelogProc
        property bool _exited: false
        property bool _stdoutDone: false
        property bool _finalized: false
        running: false
        command: [
            "/usr/bin/bash", "-c",
            "git -C '" + root.repoPath + "' show 'origin/" + root._remoteBranch + ":CHANGELOG.md' 2>/dev/null | head -200"
        ]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            remoteChangelogFlushTimer.stop()
            localModsProc.running = true
        }
        onRunningChanged: {
            if (running) {
                _exited = false
                _stdoutDone = false
                _finalized = false
                remoteChangelogFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                root.remoteChangelog = (text ?? "").trim()
                remoteChangelogProc._stdoutDone = true
                if (remoteChangelogProc._exited)
                    remoteChangelogProc._finalize()
            }
        }
        onExited: (exitCode, exitStatus) => {
            remoteChangelogProc._exited = true
            if (remoteChangelogProc._stdoutDone)
                remoteChangelogProc._finalize()
            else
                remoteChangelogFlushTimer.restart()
        }
    }

    Timer {
        id: remoteChangelogFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (remoteChangelogProc._exited && !remoteChangelogProc._finalized)
                remoteChangelogProc._finalize()
        }
    }

    // Detail Step 5: Detect local modifications via manifest checksums
    Process {
        id: localModsProc
        property bool _exited: false
        property bool _stdoutDone: false
        property bool _finalized: false
        running: false
        command: [
            "/usr/bin/bash", "-c",
            "manifest='" + root.manifestPath + "'; " +
            "target='" + root.configDir + "'; " +
            "repo='" + root.repoPath + "'; " +
            "[[ -f \"$manifest\" ]] || exit 0; " +
            "while IFS=: read -r path checksum; do " +
            "  [[ \"$path\" =~ ^# ]] && continue; " +
            "  [[ -z \"$path\" ]] && continue; " +
            "  [[ -f \"$target/$path\" ]] || continue; " +
            "  if [[ -n \"$checksum\" ]]; then " +
            "    current=$(sha256sum \"$target/$path\" 2>/dev/null | cut -d' ' -f1); " +
            "    [[ \"$current\" != \"$checksum\" ]] && echo \"$path\"; " +
            "  elif [[ -d \"$repo/.git\" ]]; then " +
            "    repo_hash=$(git -C \"$repo\" show HEAD:\"$path\" 2>/dev/null | sha256sum | cut -d' ' -f1); " +
            "    local_hash=$(sha256sum \"$target/$path\" 2>/dev/null | cut -d' ' -f1); " +
            "    [[ -n \"$repo_hash\" && \"$repo_hash\" != \"$local_hash\" ]] && echo \"$path\"; " +
            "  fi; " +
            "done < \"$manifest\""
        ]
        function _finalize(): void {
            if (_finalized)
                return
            _finalized = true
            localModsFlushTimer.stop()
            root.isFetchingDetails = false
            print("[ShellUpdates] Detail fetch complete")
        }
        onRunningChanged: {
            if (running) {
                _exited = false
                _stdoutDone = false
                _finalized = false
                localModsFlushTimer.stop()
            }
        }
        stdout: StdioCollector {
            onStreamFinished: {
                const raw = (text ?? "").trim()
                if (raw.length > 0) {
                    root.localModifications = raw.split("\n").filter(l => l.length > 0)
                } else {
                    root.localModifications = []
                }
                print("[ShellUpdates] Local modifications: " + root.localModifications.length + " file(s)")
                localModsProc._stdoutDone = true
                if (localModsProc._exited)
                    localModsProc._finalize()
            }
        }
        onExited: (exitCode, exitStatus) => {
            localModsProc._exited = true
            if (localModsProc._stdoutDone)
                localModsProc._finalize()
            else
                localModsFlushTimer.restart()
        }
    }

    Timer {
        id: localModsFlushTimer
        interval: 120
        repeat: false
        onTriggered: {
            if (localModsProc._exited && !localModsProc._finalized)
                localModsProc._finalize()
        }
    }

    // Note: Update runs via Quickshell.execDetached() in performUpdate()
    // so it survives the shell restart that ./setup update triggers.

    // Progress poller: reads the status file every 2s while updating to parse
    // structured progress markers written by setup's _report_progress().
    Timer {
        id: updateProgressPoller
        interval: 2000
        repeat: true
        running: false
        onTriggered: {
            if (!root.isUpdating) {
                updateProgressPoller.running = false
                return
            }
            updateProgressReader.running = true
        }
    }

    Process {
        id: updateProgressReader
        running: false
        command: ["cat", Directories.updateStatusPath]
        stdout: StdioCollector {
            onStreamFinished: {
                const status = (text ?? "").trim()
                if (status.startsWith("progress:")) {
                    // Format: progress:STEP:TOTAL:MESSAGE
                    const parts = status.split(":")
                    if (parts.length >= 4) {
                        root.updateStep = parseInt(parts[1]) || 0
                        root.updateTotalSteps = parseInt(parts[2]) || 0
                        root.updateStepMessage = parts.slice(3).join(":")
                    }
                } else if (status === "updating") {
                    // Legacy/initial marker — no granular progress yet
                    root.updateStep = 0
                    root.updateStepMessage = ""
                } else if (status.startsWith("failed")) {
                    // Update failed — stop polling, let watchdog handle error display
                    updateProgressPoller.running = false
                }
            }
        }
    }

    // Watchdog: if the shell is still alive after 120s, the update likely failed.
    // On success, ./setup update restarts the shell — this timer never fires.
    Timer {
        id: updateWatchdog
        interval: 120000
        repeat: false
        onTriggered: {
            if (!root.isUpdating) return
            print("[ShellUpdates] Watchdog: shell still alive after update launch — reading status file")
            updateStatusReader.running = true
        }
    }

    // Read the status file to determine if the update failed
    Process {
        id: updateStatusReader
        running: false
        command: ["cat", Directories.updateStatusPath]
        stdout: StdioCollector {
            onStreamFinished: {
                const status = (text ?? "").trim()
                print("[ShellUpdates] Update status file: " + status)
                if (status.startsWith("failed")) {
                    // Update process exited with error
                    const parts = status.split(":")
                    const code = parts.length > 1 ? parts[1] : "unknown"
                    root.clearUpdateProgressUi()
                    root.lastError = "Update failed (exit " + code + "). Check " + Directories.updateLogPath + " for details."
                    clearStatusFileProc.running = true
                    print("[ShellUpdates] Update FAILED with exit code " + code)
                } else if (status.startsWith("progress:")) {
                    if (status === root._lastWatchdogStatus) {
                        // Same progress marker seen twice — update is stuck
                        root.clearUpdateProgressUi()
                        root.lastError = "Update stuck at: " + status.split(":").slice(3).join(":") + ". Check " + Directories.updateLogPath + " for details."
                        clearStatusFileProc.running = true
                        print("[ShellUpdates] Update stuck — same progress seen twice: " + status)
                    } else {
                        // Different progress marker — still moving, extend watchdog
                        root._lastWatchdogStatus = status
                        print("[ShellUpdates] Watchdog: update still progressing, extending timeout")
                        updateWatchdog.restart()
                    }
                } else if (status === "updating") {
                    // Still running after 120s — likely stuck
                    root.clearUpdateProgressUi()
                    root.lastError = "Update appears stuck. Check " + Directories.updateLogPath + " for details."
                    clearStatusFileProc.running = true
                    print("[ShellUpdates] Update appears stuck (still 'updating' after watchdog)")
                } else if (status === "success") {
                    // Update completed successfully but shell wasn't restarted
                    root.clearUpdateProgressUi()
                    clearStatusFileProc.running = true
                    print("[ShellUpdates] Update completed successfully (no restart)")
                } else {
                    // Empty or unexpected — assume failed
                    root.clearUpdateProgressUi()
                    root.lastError = "Update outcome unknown. Check " + Directories.updateLogPath + " for details."
                    clearStatusFileProc.running = true
                    print("[ShellUpdates] Update status unclear: '" + status + "'")
                }
            }
        }
        onExited: (exitCode, exitStatus) => {
            if (exitCode !== 0 && root.isUpdating) {
                // Status file doesn't exist — update process may not have started
                root.clearUpdateProgressUi()
                root.lastError = "Update may not have started. Check " + Directories.updateLogPath + " for details."
                print("[ShellUpdates] Status file not found (cat exited " + exitCode + ")")
            }
        }
    }
}
