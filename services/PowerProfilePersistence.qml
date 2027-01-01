pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.services

Singleton {
    id: root

    property bool _initialized: false
    property bool _tlpProbeDone: false
    property bool _tlpPdManaged: false
    property string _pendingProfile: ""
    property real _lastTlpProbeAt: 0
    readonly property int _tlpProbeFreshnessMs: 5 * 60 * 1000
    readonly property int _tlpSafetyProbeIntervalMs: 30 * 60 * 1000

    function _profileToString(profile): string {
        switch (profile) {
            case PowerProfileBridge.powerSaver: return "power-saver"
            case PowerProfileBridge.balanced: return "balanced"
            case PowerProfileBridge.performance: return "performance"
        }
        return ""
    }

    function _stringToProfile(value: string): int {
        switch (String(value ?? "").trim()) {
            case "power-saver": return PowerProfileBridge.powerSaver
            case "balanced": return PowerProfileBridge.balanced
            case "performance": return PowerProfileBridge.performance
        }
        return -1
    }

    function _applyPreferredProfile(): void {
        if (!Config.ready || root._initialized || !root._tlpProbeDone || !PowerProfileBridge.backendReady)
            return

        root._initialized = true

        // tlp-pd owns automatic profile selection (AC=performance, BAT=power-saver);
        // never overwrite it with persisted state.
        if (root._tlpPdManaged)
            return

        const restore = Config.options?.powerProfiles?.restoreOnStart ?? true
        const preferred = Config.options?.powerProfiles?.preferredProfile ?? ""

        if (!restore)
            return

        const desired = root._stringToProfile(preferred)
        if (desired < 0)
            return

        if (!PowerProfileBridge.hasPerformanceProfile && desired === PowerProfileBridge.performance)
            return

        if (PowerProfileBridge.profile !== desired) {
            PowerProfileBridge.setProfile(desired)
        }
    }

    function _probeTlpPd(): void {
        if (!tlpPdProbe.running) {
            root._tlpProbeDone = false
            tlpPdProbe.running = true
        }
    }

    Connections {
        target: Config
        function onReadyChanged(): void {
            if (Config.ready)
                root._probeTlpPd()
        }
    }

    // Also probe when this singleton loads after Config is already ready.
    Component.onCompleted: {
        if (Config.ready)
            root._probeTlpPd()
    }

    Process {
        id: tlpPdProbe
        property bool timedOut: false
        property bool startObserved: false
        command: [
            "/usr/bin/sh",
            "-c",
            "/usr/bin/systemctl is-active --quiet tlp-pd.service || " +
            "/usr/bin/systemctl is-enabled --quiet tlp-pd.service"
        ]

        onRunningChanged: {
            if (tlpPdProbe.running) {
                tlpPdProbe.startObserved = false
                return
            }
            if (tlpPdProbe.startObserved)
                return

            tlpPdTimeout.stop()
            root._tlpProbeDone = false
            console.warn("[PowerProfilePersistence] Failed to start tlp-pd ownership probe")
        }

        onStarted: {
            tlpPdProbe.startObserved = true
            tlpPdProbe.timedOut = false
            tlpPdTimeout.restart()
        }

        onExited: (exitCode, exitStatus) => {
            tlpPdTimeout.stop()
            if (tlpPdProbe.timedOut) {
                root._tlpProbeDone = false
                console.warn("[PowerProfilePersistence] Timed out probing tlp-pd ownership")
                return
            }

            root._tlpPdManaged = exitCode === 0
            root._tlpProbeDone = true
            root._lastTlpProbeAt = Date.now()

            if (root._tlpPdManaged) {
                root._pendingProfile = ""
            } else if (root._initialized && root._pendingProfile.length > 0) {
                const pending = root._pendingProfile
                root._pendingProfile = ""
                Config.setNestedValue("powerProfiles.preferredProfile", pending)
            }

            if (Config.ready)
                Qt.callLater(() => root._applyPreferredProfile())
        }
    }

    Timer {
        id: tlpPdTimeout
        interval: 5000
        repeat: false
        onTriggered: {
            if (!tlpPdProbe.running)
                return
            tlpPdProbe.timedOut = true
            tlpPdProbe.running = false
        }
    }

    // Rare safety net for package/migration/service changes that happen without
    // a power-profile event. Relevant profile changes below re-probe immediately
    // once the cached ownership result is older than the former 5-minute cadence.
    Timer {
        interval: root._tlpSafetyProbeIntervalMs
        repeat: true
        running: Config.ready
        onTriggered: root._probeTlpPd()
    }

    Connections {
        target: PowerProfileBridge
        function onBackendReadyChanged(): void {
            if (PowerProfileBridge.backendReady && Config.ready && root._tlpProbeDone)
                Qt.callLater(() => root._applyPreferredProfile())
        }
        function onProfileChanged(): void {
            if (!PowerProfileBridge.backendReady)
                return
            const s = root._profileToString(PowerProfileBridge.profile)
            if (s.length === 0)
                return

            if (Config.ready && PowerProfileBridge.profile !== PowerProfileBridge.powerSaver) {
                const perf = Config.options?.performance
                const clearUpdates = {}
                if (perf?.lowPower === true)
                    clearUpdates["performance.lowPower"] = false
                if (perf?.reduceAnimations === true)
                    clearUpdates["performance.reduceAnimations"] = false
                if (Object.keys(clearUpdates).length > 0)
                    Config.setNestedValues(clearUpdates)
            }

            // Ownership is unknown while tlp-pd is being probed. Preserve only
            // post-startup changes so the initial automatic profile still cannot
            // overwrite the user's persisted preference.
            if (!root._tlpProbeDone) {
                if (root._initialized)
                    root._pendingProfile = s
                return
            }

            const ownershipStale = root._lastTlpProbeAt <= 0
                || Date.now() - root._lastTlpProbeAt >= root._tlpProbeFreshnessMs
            if (root._initialized && ownershipStale) {
                root._pendingProfile = s
                root._probeTlpPd()
                return
            }

            if (root._tlpPdManaged) {
                root._pendingProfile = ""
                return
            }

            root._pendingProfile = ""
            Config.setNestedValue("powerProfiles.preferredProfile", s)
        }
    }
}
