import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets

ContentPage {
    id: root
    settingsPageIndex: 7
    settingsPageName: Translation.tr("Services")
    property string activeSection: "system"
    property bool _live: true
    readonly property bool _isStandaloneProcess: Quickshell.env("ALIS_STANDALONE_WINDOW") === "1"
    property int _remotePssAnonMb: 0
    property int _remoteRssMb: 0
    property double _lastRemoteStatsMs: 0
    property bool _remoteStatsProbing: false
    readonly property bool _awaitingInitialRemoteStats: root._isStandaloneProcess
        && root._remoteRssMb === 0
        && root._remoteStatsProbing
    readonly property int _displayedPssAnonMb: root._awaitingInitialRemoteStats
        ? 0
        : ((root._isStandaloneProcess && root._remoteRssMb > 0)
            ? root._remotePssAnonMb
            : MemoryPressureService.currentPssAnonMb)
    readonly property int _displayedRssMb: root._awaitingInitialRemoteStats
        ? 0
        : ((root._isStandaloneProcess && root._remoteRssMb > 0)
            ? root._remoteRssMb
            : MemoryPressureService.currentRssMb)

    Component.onDestruction: {
        root._live = false
        if (standaloneUpdateSyncTimer.running)
            standaloneUpdateSyncTimer.stop()
        if (standaloneMemoryRefreshTimer.running)
            standaloneMemoryRefreshTimer.stop()
        if (remoteMemoryStatsTimeout.running)
            remoteMemoryStatsTimeout.stop()
        if (remoteMemoryStatsProc.running)
            remoteMemoryStatsProc.running = false
    }

    function _applyRemoteMemoryStats(rawText: string): void {
        if (!root._live)
            return
        const trimmed = String(rawText ?? "").trim()
        if (trimmed.length === 0)
            return
        let jsonLine = trimmed
        if (!jsonLine.startsWith("{")) {
            const lines = trimmed.split("\n")
            jsonLine = ""
            for (let i = lines.length - 1; i >= 0; --i) {
                const candidate = lines[i].trim()
                if (candidate.startsWith("{") && candidate.endsWith("}")) {
                    jsonLine = candidate
                    break
                }
            }
            if (jsonLine.length === 0)
                return
        }
        try {
            const parsed = JSON.parse(jsonLine)
            const rss = Math.round(Number(parsed?.rssMb))
            const anon = Math.round(Number(parsed?.pssAnonMb))
            if (Number.isFinite(rss) && rss > 0) {
                root._remoteRssMb = rss
                root._remotePssAnonMb = Number.isFinite(anon) && anon >= 0 ? anon : 0
                root._lastRemoteStatsMs = Date.now()
            }
        } catch (_) {}
    }

    function _refreshRemoteMemoryStats(): void {
        if (!root._live || !root._isStandaloneProcess || !(Config.options?.performance?.memoryMonitoring ?? true))
            return
        if (remoteMemoryStatsProc.running)
            return
        root._remoteStatsProbing = true
        remoteMemoryStatsProc.running = true
    }

    Process {
        id: remoteMemoryStatsProc
        running: false
        command: [Quickshell.shellPath("scripts/alis"), "memory", "stats"]
        stdout: StdioCollector {
            id: remoteMemoryStatsCollector
            onStreamFinished: root._applyRemoteMemoryStats(remoteMemoryStatsCollector.text)
        }
        stderr: StdioCollector {}
        onRunningChanged: {
            if (remoteMemoryStatsProc.running) {
                root._remoteStatsProbing = true
                remoteMemoryStatsTimeout.restart()
                return
            }
            remoteMemoryStatsTimeout.stop()
            Qt.callLater(() => {
                if (!root._live || remoteMemoryStatsProc.running)
                    return
                root._remoteStatsProbing = false
                if (root._remoteRssMb === 0 && MemoryPressureService.enabled && MemoryPressureService.currentRssMb === 0)
                    MemoryPressureService.refreshStats()
            })
        }
    }

    Timer {
        id: remoteMemoryStatsTimeout
        interval: 4000
        repeat: false
        onTriggered: {
            if (remoteMemoryStatsProc.running)
                remoteMemoryStatsProc.running = false
        }
    }

    Timer {
        id: standaloneMemoryRefreshTimer
        interval: 2500
        repeat: false
        onTriggered: root._refreshRemoteMemoryStats()
    }

    function _formatIdleDuration(seconds: int): string {
        if (seconds <= 0)
            return Translation.tr("disabled")
        return Math.floor(seconds / 60) + "m " + (seconds % 60) + "s"
    }

    function _dispatchShellUpdate(action: string, localAction): void {
        if (root._isStandaloneProcess) {
            Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "shellUpdate", action])
            if (action === "check")
                standaloneUpdateSyncTimer.restart()
        } else if (typeof localAction === "function") {
            localAction()
        }
    }

    Timer {
        id: standaloneUpdateSyncTimer
        interval: 1500
        repeat: false
        onTriggered: {
            if (!ShellUpdates.isChecking && !ShellUpdates.isUpdating && !ShellUpdates.managedExternally && ShellUpdates.available)
                ShellUpdates._startLocalComparison()
        }
    }

    function activateSettingsSearchSection(section: string): bool {
        const parts = String(section ?? "").toLowerCase().split(/[·›]/)
        const label = parts[parts.length - 1].trim()
        if (label.includes("todo") || label.includes("to-do") || label.includes("nexus")
                || label.includes("zettelkasten") || label.includes("quick note")) {
            SettingsPageRegistry.navigateToKey("integrations",section)
            return true
        }
        if (label.includes("update")) {
            root.activeSection = "updates"
            return true
        }
        if (label.includes("system") || label.includes("idle") || label.includes("sleep")
                || label.includes("gpu") || label.includes("resource")
                || label.includes("weather") || label.includes("search") || label.includes("launcher")) {
            root.activeSection = "system"
            return true
        }
        return false
    }

    SettingsTaskNavigator {
        showTabBar: false
        showIntro: false
        icon: "settings"
        title: Translation.tr("Services")
        description: Translation.tr("Idle, weather, search and update services.")
        summary: Translation.tr("Idle & Weather · System & Shell Updates")
        currentValue: root.activeSection
        onSelected: value => root.activeSection = value
        options: [
            { displayName: Translation.tr("Idle, Weather & Search"), icon: "cloud", value: "system" },
            { displayName: Translation.tr("System & Shell Updates"), icon: "system_update_alt", value: "updates" }
        ]
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "system"
        visible: true
        expanded: true
        icon: "bedtime"
        title: Translation.tr("Idle, Sleep & GPU")

        SettingsGroup {
            GridLayout {
                id: idleTimeoutsGrid
                Layout.fillWidth: true
                columns: width >= 680 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 16
                rowSpacing: 8

                ConfigSpinBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "monitor"
                    text: Translation.tr("Screen off") + ` (${root._formatIdleDuration(value)})`
                    value: Config.options?.idle?.screenOffTimeout ?? 300
                    from: 0
                    to: 3600
                    stepSize: 30
                    onValueModified: newValue => Config.setNestedValue("idle.screenOffTimeout", newValue)
                    StyledToolTip {
                        text: Translation.tr("Turn off display after this many seconds of inactivity (0 = never)")
                    }
                }

                ConfigSpinBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "lock"
                    text: Translation.tr("Lock screen") + ` (${root._formatIdleDuration(value)})`
                    value: Config.options?.idle?.lockTimeout ?? 600
                    from: 0
                    to: 7200
                    stepSize: 30
                    onValueModified: newValue => Config.setNestedValue("idle.lockTimeout", newValue)
                    StyledToolTip {
                        text: Translation.tr("Lock screen after this many seconds of inactivity (0 = never)")
                    }
                }

                ConfigSpinBox {
                    Layout.columnSpan: idleTimeoutsGrid.columns
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "dark_mode"
                    text: Translation.tr("Suspend") + ` (${root._formatIdleDuration(value)})`
                    value: Config.options?.idle?.suspendTimeout ?? 0
                    from: 0
                    to: 7200
                    stepSize: 60
                    onValueModified: newValue => Config.setNestedValue("idle.suspendTimeout", newValue)
                    StyledToolTip {
                        text: Translation.tr("Suspend system after this many seconds of inactivity (0 = never)")
                    }
                }
            }

            ConfigRow {
                uniform: true
                SettingsSwitch {
                    buttonIcon: "lock_clock"
                    text: Translation.tr("Lock before sleep")
                    autoToggle: false
                    checked: Config.options?.idle?.lockBeforeSleep ?? true
                    onToggledByUser: nextChecked => Config.setNestedValue("idle.lockBeforeSleep", nextChecked)
                }

                SettingsSwitch {
                    buttonIcon: "coffee"
                    text: Translation.tr("Keep awake (caffeine)")
                    autoToggle: false
                    checked: Persistent.states?.idle?.inhibit ?? Idle.inhibit
                    onToggledByUser: nextChecked => {
                        if (root._isStandaloneProcess) {
                            if (Persistent.states?.idle)
                                Persistent.states.idle.inhibit = nextChecked
                        } else {
                            Idle.toggleInhibit(nextChecked)
                        }
                    }
                }
            }

            SettingsSwitch {
                buttonIcon: "battery_saver"
                text: Translation.tr("Separate timeouts on battery")
                autoToggle: false
                checked: Config.options?.idle?.onBattery?.enable ?? false
                onToggledByUser: nextChecked => Config.setNestedValue("idle.onBattery.enable", nextChecked)
            }

            GridLayout {
                id: batteryTimeoutsGrid
                Layout.fillWidth: true
                visible: Config.options?.idle?.onBattery?.enable ?? false
                columns: width >= 680 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 16
                rowSpacing: 8

                ConfigSpinBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "lock_clock"
                    text: Translation.tr("Battery: screen off") + ` (${root._formatIdleDuration(value)})`
                    value: Config.options?.idle?.onBattery?.screenOffTimeout ?? 120
                    from: 0
                    to: 3600
                    stepSize: 30
                    onValueModified: newValue => Config.setNestedValue("idle.onBattery.screenOffTimeout", newValue)
                }

                ConfigSpinBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "lock"
                    text: Translation.tr("Battery: lock") + ` (${root._formatIdleDuration(value)})`
                    value: Config.options?.idle?.onBattery?.lockTimeout ?? 300
                    from: 0
                    to: 7200
                    stepSize: 30
                    onValueModified: newValue => Config.setNestedValue("idle.onBattery.lockTimeout", newValue)
                }

                ConfigSpinBox {
                    Layout.columnSpan: batteryTimeoutsGrid.columns
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "dark_mode"
                    text: Translation.tr("Battery: suspend") + ` (${root._formatIdleDuration(value)})`
                    value: Config.options?.idle?.onBattery?.suspendTimeout ?? 600
                    from: 0
                    to: 7200
                    stepSize: 60
                    onValueModified: newValue => Config.setNestedValue("idle.onBattery.suspendTimeout", newValue)
                }
            }

            SettingsDivider {}

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    buttonIcon: "developer_board"
                    text: Translation.tr("GPU usage monitoring")
                    autoToggle: false
                    checked: Config.options?.resources?.monitorGpu ?? true
                    onToggledByUser: nextChecked => {
                        Config.setNestedValue("resources.monitorGpu", nextChecked)
                    }
                    StyledToolTip {
                        text: Translation.tr("On hybrid laptops, GPU polling can wake the dGPU; disabling pins Qt to iGPU after restart.")
                    }
                }

                SettingsSwitch {
                    buttonIcon: "memory"
                    text: Translation.tr("Memory monitoring")
                    autoToggle: false
                    checked: Config.options?.performance?.memoryMonitoring ?? true
                    onToggledByUser: nextChecked => Config.setNestedValue("performance.memoryMonitoring", nextChecked)
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    buttonIcon: "energy_savings_leaf"
                    text: Translation.tr("Low-power shell mode")
                    autoToggle: false
                    checked: Config.options?.performance?.lowPower ?? false
                    onToggledByUser: nextChecked => Config.setNestedValue("performance.lowPower", nextChecked)
                }

                SettingsSwitch {
                    enabled: Config.options?.performance?.memoryMonitoring ?? true
                    buttonIcon: "notification_important"
                    text: Translation.tr("Memory warning alerts")
                    autoToggle: false
                    checked: Config.options?.performance?.memoryWarningNotification ?? false
                    onToggledByUser: nextChecked => Config.setNestedValue("performance.memoryWarningNotification", nextChecked)
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    buttonIcon: "motion_photos_off"
                    text: Translation.tr("Reduce shell animations")
                    autoToggle: false
                    checked: Config.options?.performance?.reduceAnimations ?? false
                    onToggledByUser: nextChecked => Config.setNestedValue("performance.reduceAnimations", nextChecked)
                }

                SettingsSwitch {
                    buttonIcon: "blur_on"
                    text: Translation.tr("Compositor surface blur")
                    autoToggle: false
                    checked: Config.options?.performance?.compositorBlur ?? true
                    onToggledByUser: nextChecked => Config.setNestedValue("performance.compositorBlur", nextChecked)
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    Layout.minimumWidth: 0
                    buttonIcon: "memory"
                    text: Translation.tr("Keep panels warm in RAM")
                    autoToggle: false
                    checked: Config.options?.performance?.keepPanelsWarm ?? false
                    onToggledByUser: nextChecked => Config.setNestedValue("performance.keepPanelsWarm", nextChecked)
                    StyledToolTip {
                        text: Translation.tr("Keep closed panels and Dashboard tabs loaded permanently for instant reopen. Turn off to auto-unload after 4 minutes idle.")
                    }
                }
            }

            Rectangle {
                id: memoryReadoutCard
                objectName: "performanceMemoryReadout"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                visible: Config.options?.performance?.memoryMonitoring ?? true
                implicitHeight: memoryReadoutGrid.implicitHeight + 16
                radius: Appearance.rounding.small
                color: SettingsMaterialPreset.controlSurface
                border.width: 1
                border.color: SettingsMaterialPreset.controlBorderColor
                clip: true
                Component.onCompleted: {
                    if (root._isStandaloneProcess) {
                        root._refreshRemoteMemoryStats()
                    } else if (MemoryPressureService.enabled && MemoryPressureService.currentRssMb === 0) {
                        MemoryPressureService.refreshStats()
                    }
                }
                onVisibleChanged: {
                    if (!visible || !root._isStandaloneProcess)
                        return
                    if (root._remoteRssMb === 0 || (Date.now() - root._lastRemoteStatsMs) >= 500)
                        root._refreshRemoteMemoryStats()
                }

                GridLayout {
                    id: memoryReadoutGrid
                    anchors {
                        fill: parent
                        leftMargin: 12
                        rightMargin: 10
                        topMargin: 8
                        bottomMargin: 8
                    }
                    columns: memoryReadoutCard.width >= 415 * Appearance.fontSizeScale ? 2 : 1
                    columnSpacing: 10
                    rowSpacing: 8

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 8

                        MaterialSymbol {
                            Layout.alignment: Qt.AlignVCenter
                            text: "memory"
                            iconSize: 18
                            color: Appearance.colors.colSubtext
                        }

                        StyledText {
                            objectName: "performanceMemoryReadoutText"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            wrapMode: Text.WordWrap
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colOnLayer1
                            text: root._displayedRssMb > 0
                                ? `${Translation.tr("Shell memory")}: ${root._displayedPssAnonMb} MB ${Translation.tr("anon")} · ${root._displayedRssMb} MB RSS`
                                : Translation.tr("Shell memory: sampling...")
                        }
                    }

                    RippleButton {
                        id: reclaimMemoryBtn
                        objectName: "performanceReclaimMemoryButton"
                        Layout.fillWidth: memoryReadoutGrid.columns === 1
                        Layout.minimumWidth: memoryReadoutGrid.columns === 1 ? 0 : implicitWidth
                        Layout.alignment: memoryReadoutGrid.columns === 1 ? Qt.AlignLeft : Qt.AlignVCenter
                        implicitHeight: 30
                        implicitWidth: Math.max(106, reclaimMemoryInner.implicitWidth + 20)
                        buttonRadius: Appearance.rounding.small
                        colBackground: Appearance.colors.colLayer2
                        colBackgroundHover: Appearance.colors.colLayer2Hover
                        colRipple: Appearance.colors.colLayer2Active
                        onClicked: {
                            MemoryPressureService.reclaimNow()
                            if (root._isStandaloneProcess) {
                                Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "memory", "reclaim"])
                                standaloneMemoryRefreshTimer.restart()
                            }
                        }

                        contentItem: Item {
                            anchors.fill: parent
                            Row {
                                id: reclaimMemoryInner
                                anchors.centerIn: parent
                                spacing: 6
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "cleaning_services"
                                    iconSize: 15
                                    color: Appearance.colors.colOnLayer2
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Reclaim Now")
                                    horizontalAlignment: Text.AlignHCenter
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: Appearance.colors.colOnLayer2
                                }
                            }
                        }

                        StyledToolTip {
                            text: Translation.tr("Evict idle shell caches and run garbage collection")
                        }
                    }
                }
            }

            ConfigSpinBox {
                icon: "speed"
                text: Translation.tr("Resource poll") + ` (${(value / 1000).toFixed(1)}s)`
                value: Config.options?.resources?.updateInterval ?? 3000
                from: 1000
                to: 10000
                stepSize: 500
                onValueModified: newValue => Config.setNestedValue("resources.updateInterval", newValue)
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "updates"
        visible: true
        expanded: true
        icon: "system_update_alt"
        title: Translation.tr("Updates")

        SettingsGroup {
            GridLayout {
                id: updatesThresholdGrid
                Layout.fillWidth: true
                columns: width >= 780 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 16
                rowSpacing: 8

                ConfigSpinBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "av_timer"
                    text: Translation.tr("Check interval") + ` (${value}m)`
                    value: Config.options?.updates?.checkInterval ?? 120
                    from: 15
                    to: 1440
                    stepSize: 15
                    onValueModified: newValue => Config.setNestedValue("updates.checkInterval", newValue)
                    StyledToolTip {
                        text: Translation.tr("How often to check for system updates (in minutes)")
                    }
                }

                ConfigSpinBox {
                    id: adviseThresholdSpin
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "notifications"
                    text: Translation.tr("Show icon threshold") + ` (${value} ${Translation.tr("packages")})`
                    value: Config.options?.updates?.adviseUpdateThreshold ?? 75
                    from: 1
                    to: 500
                    stepSize: 5
                    onValueModified: newValue => {
                        const currentStrong = Config.options?.updates?.stronglyAdviseUpdateThreshold ?? 200
                        if (currentStrong < newValue) {
                            Config.setNestedValues({
                                "updates.adviseUpdateThreshold": newValue,
                                "updates.stronglyAdviseUpdateThreshold": newValue
                            })
                            stronglyAdviseThresholdSpin.value = Qt.binding(() => Config.options?.updates?.stronglyAdviseUpdateThreshold ?? 200)
                        } else {
                            Config.setNestedValue("updates.adviseUpdateThreshold", newValue)
                        }
                        adviseThresholdSpin.value = Qt.binding(() => Config.options?.updates?.adviseUpdateThreshold ?? 75)
                    }
                    StyledToolTip {
                        text: Translation.tr("Show update icon in bar when available updates exceed this number")
                    }
                }

                ConfigSpinBox {
                    id: stronglyAdviseThresholdSpin
                    Layout.columnSpan: updatesThresholdGrid.columns
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "warning"
                    text: Translation.tr("Warning threshold") + ` (${value} ${Translation.tr("packages")})`
                    value: Config.options?.updates?.stronglyAdviseUpdateThreshold ?? 200
                    from: Math.max(1, Config.options?.updates?.adviseUpdateThreshold ?? 75)
                    to: 1000
                    stepSize: 10
                    onValueModified: newValue => {
                        const currentAdvise = Config.options?.updates?.adviseUpdateThreshold ?? 75
                        Config.setNestedValue("updates.stronglyAdviseUpdateThreshold", Math.max(currentAdvise, newValue))
                        stronglyAdviseThresholdSpin.value = Qt.binding(() => Config.options?.updates?.stronglyAdviseUpdateThreshold ?? 200)
                    }
                    StyledToolTip {
                        text: Translation.tr("Show warning color when available updates exceed this number")
                    }
                }
            }

            SettingsDivider {}

            ContentSubsection {
                title: Translation.tr("Update command")

                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 6

                    MaterialTextField {
                        id: updateCommandField
                        objectName: "systemUpdateCommandField"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.maximumHeight: 44
                        wrapMode: TextEdit.NoWrap
                        settingsSearchLabel: Translation.tr("Update command")
                        placeholderText: Translation.tr("Auto-detect yay, paru or pacman -Syu")
                        text: Config.options?.apps?.update ?? ""
                        onEditingFinished: {
                            Config.setNestedValue("apps.update", text.trim())
                            text = Qt.binding(() => Config.options?.apps?.update ?? "")
                        }
                        StyledToolTip {
                            text: Translation.tr("Command run for system updates; leave blank to use yay, paru or pacman")
                        }
                    }

                    RippleButton {
                        objectName: "systemUpdateCommandResetBtn"
                        visible: updateCommandField.text.trim().length > 0
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 34
                        implicitHeight: 34
                        buttonRadius: Appearance.rounding.full
                        colBackground: SettingsMaterialPreset.controlSurface
                        colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                        onClicked: {
                            Config.setNestedValue("apps.update", "")
                            updateCommandField.text = Qt.binding(() => Config.options?.apps?.update ?? "")
                        }
                        contentItem: MaterialSymbol {
                            anchors.centerIn: parent
                            text: "restart_alt"
                            iconSize: 17
                            color: SettingsMaterialPreset.textColor
                        }
                        StyledToolTip {
                            text: Translation.tr("Reset to auto-detect")
                        }
                    }
                }
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "updates"
        visible: true
        expanded: true
        icon: "deployed_code_update"
        title: Translation.tr("Alis Shell Updates")

        SettingsGroup {
            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("Check for shell updates and notify on the bar.")
                color: Appearance.colors.colOnSurfaceVariant
                font.pixelSize: Appearance.font.pixelSize.small
                wrapMode: Text.WordWrap
            }

            GridLayout {
                Layout.fillWidth: true
                columns: width >= 680 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 16
                rowSpacing: 8

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    buttonIcon: "toggle_on"
                    text: Translation.tr("Enable shell update checker")
                    autoToggle: false
                    checked: Config.options?.shellUpdates?.enabled ?? true
                    onToggledByUser: nextChecked => Config.setNestedValue("shellUpdates.enabled", nextChecked)
                }

                ConfigSpinBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "schedule"
                    text: Translation.tr("Check interval") + ` (${value}m)`
                    value: Config.options?.shellUpdates?.checkIntervalMinutes ?? 360
                    from: 30
                    to: 1440
                    stepSize: 30
                    onValueModified: newValue => Config.setNestedValue("shellUpdates.checkIntervalMinutes", newValue)
                    enabled: Config.options?.shellUpdates?.enabled ?? true
                    StyledToolTip {
                        text: Translation.tr("How often to check for Alis updates (in minutes). Default: 360 (6 hours)")
                    }
                }
            }

            SettingsSwitch {
                buttonIcon: "terminal"
                text: Translation.tr("Open terminal during update")
                autoToggle: false
                checked: Config.options?.shellUpdates?.openTerminalOnUpdate ?? true
                enabled: Config.options?.shellUpdates?.enabled ?? true
                onToggledByUser: nextChecked => Config.setNestedValue("shellUpdates.openTerminalOnUpdate", nextChecked)
                StyledToolTip {
                    text: Translation.tr("Run setup in a terminal for full output; off updates silently with bar status.")
                }
            }

            // Status card with visual states
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: statusCardCol.implicitHeight + 24
                radius: Appearance.rounding.normal
                visible: Config.options?.shellUpdates?.enabled ?? true

                color: {
                    if (ShellUpdates.hasUpdate) return ColorUtils.transparentize(Appearance.colors.colPrimary, 0.92)
                    if (ShellUpdates.lastError.length > 0) return ColorUtils.transparentize(Appearance.colors.colError, 0.92)
                    return Appearance.colors.colSurfaceContainerLow
                }
                border.width: 1
                border.color: {
                    if (ShellUpdates.hasUpdate) return ColorUtils.transparentize(Appearance.colors.colPrimary, 0.7)
                    if (ShellUpdates.lastError.length > 0) return ColorUtils.transparentize(Appearance.colors.colError, 0.7)
                    return Appearance.colors.colLayer0Border
                }

                Behavior on color { animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
                Behavior on border.color { animation: ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }

                ColumnLayout {
                    id: statusCardCol
                    anchors {
                        fill: parent
                        margins: 12
                    }
                    spacing: 10

                    // Status header with icon
                    RowLayout {
                        spacing: 10
                        Layout.fillWidth: true

                        Rectangle {
                            width: 40
                            height: 40
                            radius: Appearance.rounding.small
                            color: {
                                if (ShellUpdates.hasUpdate) return ColorUtils.transparentize(Appearance.colors.colPrimary, 0.8)
                                if (ShellUpdates.isChecking || ShellUpdates.isUpdating) return ColorUtils.transparentize(Appearance.colors.colSubtext, 0.85)
                                if (ShellUpdates.lastError.length > 0) return ColorUtils.transparentize(Appearance.colors.colError, 0.8)
                                return ColorUtils.transparentize(Appearance.colors.colTertiary, 0.85)
                            }

                            MaterialSymbol {
                                anchors.centerIn: parent
                                text: {
                                    if (ShellUpdates.isUpdating) return "hourglass_top"
                                    if (ShellUpdates.isChecking) return "sync"
                                    if (ShellUpdates.hasUpdate) return "upgrade"
                                    if (ShellUpdates.lastError.length > 0) return "error"
                                    if (ShellUpdates.available) return "check_circle"
                                    return "cloud_off"
                                }
                                iconSize: Appearance.font.pixelSize.huge
                                color: {
                                    if (ShellUpdates.hasUpdate) return Appearance.colors.colPrimary
                                    if (ShellUpdates.lastError.length > 0) return Appearance.colors.colError
                                    if (ShellUpdates.available) return Appearance.colors.colTertiary
                                    return Appearance.colors.colSubtext
                                }
                            }
                        }

                        ColumnLayout {
                            spacing: 2
                            Layout.fillWidth: true

                            StyledText {
                                text: {
                                    if (ShellUpdates.isUpdating) {
                                        if (ShellUpdates.updateStepMessage.length > 0) {
                                            return Translation.tr(ShellUpdates.updateStepMessage) + (ShellUpdates.updateStep > 0 ? " (" + ShellUpdates.updateStep + "/" + ShellUpdates.updateTotalSteps + ")" : "")
                                        }
                                        return Translation.tr("Updating…")
                                    }
                                    if (ShellUpdates.isChecking) return Translation.tr("Checking for updates…")
                                    if (ShellUpdates.hasUpdate) return Translation.tr("Update available")
                                    if (ShellUpdates.managedExternally) return "Managed externally"
                                    if (ShellUpdates.lastError.length > 0) return Translation.tr("Error")
                                    if (ShellUpdates.available) return Translation.tr("Up to date")
                                    return Translation.tr("Not available")
                                }
                                font {
                                    pixelSize: Appearance.font.pixelSize.normal
                                    weight: Font.DemiBold
                                }
                                color: {
                                    if (ShellUpdates.hasUpdate) return Appearance.colors.colPrimary
                                    if (ShellUpdates.lastError.length > 0) return Appearance.colors.colError
                                    return Appearance.colors.colOnSurface
                                }
                            }

                            StyledText {
                                visible: ShellUpdates.hasUpdate
                                text: Translation.tr("%1 commit(s) behind on %2").arg(ShellUpdates.commitsBehind).arg(ShellUpdates.currentBranch || "main")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }

                            StyledText {
                                visible: !ShellUpdates.hasUpdate && !ShellUpdates.isChecking && !ShellUpdates.isUpdating && ShellUpdates.lastError.length === 0 && ShellUpdates.available
                                text: ShellUpdates.currentBranch.length > 0
                                    ? Translation.tr("Branch: %1").arg(ShellUpdates.currentBranch)
                                    : ""
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: ShellUpdates.isNonMainBranch
                                    ? Appearance.colors.colTertiary
                                    : Appearance.colors.colSubtext
                            }

                            StyledText {
                                visible: ShellUpdates.isNonMainBranch && !ShellUpdates.isChecking && !ShellUpdates.isUpdating
                                text: Translation.tr("Non-release branch — updates track %1").arg(ShellUpdates.currentBranch)
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: Appearance.colors.colTertiary
                                wrapMode: Text.WordWrap
                            }

                            StyledText {
                                visible: ShellUpdates.managedExternally
                                text: ShellUpdates.unavailableHint
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                                wrapMode: Text.WordWrap
                            }
                        }
                    }

                    // Version comparison row
                    RowLayout {
                        visible: ShellUpdates.localCommit.length > 0
                        spacing: 8
                        Layout.fillWidth: true

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: localCommitCol.implicitHeight + 12
                            radius: Appearance.rounding.small
                            color: Appearance.colors.colLayer2
                            border.width: 1
                            border.color: Appearance.colors.colLayer0Border

                            ColumnLayout {
                                id: localCommitCol
                                anchors {
                                    fill: parent
                                    margins: 6
                                }
                                spacing: 2

                                StyledText {
                                    text: Translation.tr("Current")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: Appearance.colors.colSubtext
                                }
                                StyledText {
                                    text: ShellUpdates.localCommit || "—"
                                    font {
                                        pixelSize: Appearance.font.pixelSize.smaller
                                        family: Appearance.font.family.monospace
                                        weight: Font.Medium
                                    }
                                    color: Appearance.colors.colOnSurface
                                }
                            }
                        }

                        MaterialSymbol {
                            visible: ShellUpdates.hasUpdate && ShellUpdates.remoteCommit.length > 0
                            text: "arrow_forward"
                            iconSize: Appearance.font.pixelSize.normal
                            color: Appearance.colors.colPrimary
                        }

                        Rectangle {
                            visible: ShellUpdates.hasUpdate && ShellUpdates.remoteCommit.length > 0
                            Layout.fillWidth: true
                            implicitHeight: remoteCommitCol.implicitHeight + 12
                            radius: Appearance.rounding.small
                            color: ColorUtils.transparentize(Appearance.colors.colPrimary, 0.88)
                            border.width: 1
                            border.color: ColorUtils.transparentize(Appearance.colors.colPrimary, 0.7)

                            ColumnLayout {
                                id: remoteCommitCol
                                anchors {
                                    fill: parent
                                    margins: 6
                                }
                                spacing: 2

                                StyledText {
                                    text: Translation.tr("Available")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: Appearance.colors.colPrimary
                                    opacity: 0.8
                                }
                                StyledText {
                                    text: ShellUpdates.remoteCommit || "—"
                                    font {
                                        pixelSize: Appearance.font.pixelSize.smaller
                                        family: Appearance.font.family.monospace
                                        weight: Font.DemiBold
                                    }
                                    color: Appearance.colors.colPrimary
                                }
                            }
                        }
                    }

                    // Latest commit message
                    RowLayout {
                        visible: ShellUpdates.latestMessage.length > 0 && ShellUpdates.hasUpdate
                        spacing: 6
                        Layout.fillWidth: true

                        MaterialSymbol {
                            text: "notes"
                            iconSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colSubtext
                            Layout.alignment: Qt.AlignTop
                        }
                        StyledText {
                            Layout.fillWidth: true
                            text: ShellUpdates.latestMessage
                            font {
                                pixelSize: Appearance.font.pixelSize.smallest
                                family: Appearance.font.family.monospace
                            }
                            color: Appearance.colors.colSubtext
                            wrapMode: Text.WrapAtWordBoundaryOrAnywhere
                            maximumLineCount: 3
                            elide: Text.ElideRight
                        }
                    }

                    // Error display
                    RowLayout {
                        visible: ShellUpdates.lastError.length > 0
                        spacing: 6
                        Layout.fillWidth: true

                        MaterialSymbol {
                            text: "warning"
                            iconSize: Appearance.font.pixelSize.smaller
                            color: Appearance.colors.colError
                            Layout.alignment: Qt.AlignTop
                        }
                        StyledText {
                            Layout.fillWidth: true
                            text: ShellUpdates.lastError
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colError
                            wrapMode: Text.WordWrap
                        }
                    }
                }
            }

            // Action buttons
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                visible: Config.options?.shellUpdates?.enabled ?? true

                RippleButton {
                    id: checkUpdatesBtn
                    Layout.fillWidth: true
                    implicitHeight: 36
                    buttonRadius: 10
                    colBackground: SettingsMaterialPreset.controlSurface
                    colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                    colRipple: SettingsMaterialPreset.controlSurfaceActive
                    enabled: !ShellUpdates.isChecking && !ShellUpdates.isUpdating && !ShellUpdates.managedExternally
                    opacity: enabled ? 1.0 : 0.5
                    onClicked: root._dispatchShellUpdate("check", () => ShellUpdates.check())

                    Rectangle {
                        anchors.fill: parent
                        radius: checkUpdatesBtn.buttonEffectiveRadius
                        color: "transparent"
                        border.width: 1
                        border.color: SettingsMaterialPreset.controlBorderColor
                        z: 1
                    }

                    contentItem: Item {
                        Row {
                            anchors.centerIn: parent
                            spacing: 6
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "refresh"
                                iconSize: Appearance.font.pixelSize.normal
                                color: SettingsMaterialPreset.textColor
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: ShellUpdates.isChecking ? Translation.tr("Checking…") : Translation.tr("Check Now")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Medium
                                color: SettingsMaterialPreset.textColor
                            }
                        }
                    }
                }

                RippleButton {
                    id: openUpdateDetailsBtn
                    Layout.fillWidth: true
                    implicitHeight: 36
                    buttonRadius: 10
                    colBackground: SettingsMaterialPreset.controlSurface
                    colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                    colRipple: SettingsMaterialPreset.controlSurfaceActive
                    onClicked: root._dispatchShellUpdate("open", () => ShellUpdates.openOverlay())

                    Rectangle {
                        anchors.fill: parent
                        radius: openUpdateDetailsBtn.buttonEffectiveRadius
                        color: "transparent"
                        border.width: 1
                        border.color: SettingsMaterialPreset.controlBorderColor
                        z: 1
                    }

                    contentItem: Item {
                        Row {
                            anchors.centerIn: parent
                            spacing: 6
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "open_in_new"
                                iconSize: Appearance.font.pixelSize.normal
                                color: SettingsMaterialPreset.textColor
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Translation.tr("Open Details")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Medium
                                color: SettingsMaterialPreset.textColor
                            }
                        }
                    }
                }

                RippleButton {
                    Layout.fillWidth: true
                    implicitHeight: 36
                    visible: ShellUpdates.hasUpdate && ShellUpdates.selfUpdateSupported
                    buttonRadius: Appearance.rounding.small
                    colBackground: Appearance.colors.colPrimary
                    colBackgroundHover: Appearance.colors.colPrimaryHover
                    colRipple: Appearance.colors.colPrimaryActive
                    enabled: !ShellUpdates.isUpdating
                    opacity: enabled ? 1.0 : 0.5
                    onClicked: root._dispatchShellUpdate("performUpdate", () => ShellUpdates.performUpdate())

                    contentItem: Item {
                        Row {
                            anchors.centerIn: parent
                            spacing: 6
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: ShellUpdates.isUpdating ? "hourglass_top" : "upgrade"
                                iconSize: Appearance.font.pixelSize.normal
                                color: Appearance.colors.colOnPrimary
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: ShellUpdates.isUpdating
                                    ? (ShellUpdates.updateStepMessage.length > 0
                                        ? Translation.tr(ShellUpdates.updateStepMessage) + "…"
                                        : Translation.tr("Updating…"))
                                    : Translation.tr("Update Now")
                                font {
                                    pixelSize: Appearance.font.pixelSize.smaller
                                    weight: Font.DemiBold
                                }
                                color: Appearance.colors.colOnPrimary
                            }
                        }
                    }
                }

                RippleButton {
                    implicitWidth: 36
                    implicitHeight: 36
                    visible: ShellUpdates.hasUpdate && !ShellUpdates.isDismissed
                    buttonRadius: Appearance.rounding.small
                    colBackground: Appearance.colors.colSurfaceContainerLow
                    colBackgroundHover: Appearance.colors.colLayer1Hover
                    colRipple: Appearance.colors.colLayer1Active
                    onClicked: root._dispatchShellUpdate("dismiss", () => ShellUpdates.dismiss())

                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: "notifications_off"
                        iconSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colSubtext
                    }

                    StyledToolTip {
                        text: Translation.tr("Dismiss update (hide bar indicator)")
                    }
                }

                RippleButton {
                    implicitWidth: 36
                    implicitHeight: 36
                    visible: ShellUpdates.isDismissed
                    buttonRadius: Appearance.rounding.small
                    colBackground: Appearance.colors.colSurfaceContainerLow
                    colBackgroundHover: Appearance.colors.colLayer1Hover
                    colRipple: Appearance.colors.colLayer1Active
                    onClicked: root._dispatchShellUpdate("undismiss", () => ShellUpdates.undismiss())

                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: "notifications_active"
                        iconSize: Appearance.font.pixelSize.normal
                        color: Appearance.colors.colPrimary
                    }

                    StyledToolTip {
                        text: Translation.tr("Show bar indicator again")
                    }
                }
            }
        }
    }

    SettingsCardSection {
        Layout.alignment: Qt.AlignTop
        Layout.fillWidth: true
        settingsTaskSection: "system"
        visible: true
        expanded: true
        icon: "cloud"
        title: Translation.tr("Weather & Search")

        SettingsGroup {
            ConfigRow {
                uniform: true

                SettingsSwitch {
                    buttonIcon: "toggle_on"
                    text: Translation.tr("Enable weather")
                    autoToggle: false
                    checked: Config.options?.bar?.weather?.enable ?? false
                    onToggledByUser: nextChecked => Config.setNestedValue("bar.weather.enable", nextChecked)
                }

                SettingsSwitch {
                    buttonIcon: "visibility_off"
                    text: Translation.tr("Hide location")
                    autoToggle: false
                    checked: Config.options?.waffles?.widgetsPanel?.weatherHideLocation ?? false
                    onToggledByUser: nextChecked => Config.setNestedValue("waffles.widgetsPanel.weatherHideLocation", nextChecked)
                    enabled: Config.options?.bar?.weather?.enable ?? false
                }
            }

            GridLayout {
                Layout.fillWidth: true
                columns: width >= 680 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 16
                rowSpacing: 8
                enabled: Config.options?.bar?.weather?.enable ?? false

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 4

                    StyledText {
                        text: Translation.tr("City (leave empty to auto-detect)")
                        color: Appearance.colors.colOnSurfaceVariant
                        font.pixelSize: Appearance.font.pixelSize.small
                    }

                    MaterialTextField {
                        id: weatherCityInput
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.maximumHeight: 44
                        wrapMode: TextEdit.NoWrap
                        placeholderText: Translation.tr("e.g. Buenos Aires, London, Tokyo")
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: Appearance.colors.colOnSurface
                        placeholderTextColor: Appearance.colors.colSubtext
                        text: Config.options?.bar?.weather?.city ?? ""
                        background: Rectangle {
                            color: Appearance.colors.colLayer1
                            radius: Appearance.rounding.small
                            border.width: weatherCityInput.activeFocus ? 2 : 1
                            border.color: weatherCityInput.activeFocus ? Appearance.colors.colPrimary : Appearance.colors.colLayer0Border
                        }
                        onEditingFinished: {
                            Config.setNestedValue("bar.weather.city", text)
                            text = Qt.binding(() => Config.options?.bar?.weather?.city ?? "")
                        }
                    }
                }

                ConfigSpinBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignBottom
                    icon: "update"
                    text: Translation.tr("Weather update interval (min)")
                    value: Config.options?.bar?.weather?.fetchInterval ?? 10
                    from: 5
                    to: 60
                    stepSize: 5
                    onValueModified: newValue => Config.setNestedValue("bar.weather.fetchInterval", newValue)
                }
            }

            ConfigRow {
                uniform: true

                SettingsSwitch {
                    buttonIcon: "my_location"
                    text: Translation.tr("Use GPS location")
                    autoToggle: false
                    checked: Config.options?.bar?.weather?.enableGPS ?? false
                    onToggledByUser: nextChecked => Config.setNestedValue("bar.weather.enableGPS", nextChecked)
                    enabled: Config.options?.bar?.weather?.enable ?? false
                }

                SettingsSwitch {
                    buttonIcon: "thermometer"
                    text: Translation.tr("Use Fahrenheit (°F)")
                    autoToggle: false
                    checked: Config.options?.bar?.weather?.useUSCS ?? false
                    onToggledByUser: nextChecked => Config.setNestedValue("bar.weather.useUSCS", nextChecked)
                    enabled: Config.options?.bar?.weather?.enable ?? false
                }
            }

            SettingsDivider {}

            ContentSubsection {
                title: Translation.tr("Search surface & Web engine")

                GridLayout {
                    Layout.fillWidth: true
                    columns: width >= 680 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 16
                    rowSpacing: 8

                    ConfigSelectionArray {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        fillWidthSegments: true
                        currentValue: Config.options?.search?.style ?? "default"
                        onSelected: newValue => {
                            Config.setNestedValue("search.style", newValue);
                        }
                        options: [
                            { displayName: Translation.tr("Default"), icon: "search", value: "default" },
                            { displayName: Translation.tr("Island"), icon: "blur_on", value: "island" }
                        ]
                    }

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        icon: "mic"
                        text: Translation.tr("Voice search clip (s)")
                        value: Config.options?.voiceSearch?.duration ?? 5
                        from: 2
                        to: 30
                        stepSize: 1
                        onValueModified: newValue => Config.setNestedValue("voiceSearch.duration", newValue)
                    }
                }

                MaterialTextField {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.maximumHeight: 44
                    wrapMode: TextEdit.NoWrap
                    placeholderText: Translation.tr("Web search base URL")
                    text: Config.options?.search?.engineBaseUrl ?? "https://www.google.com/search?q="
                    onEditingFinished: {
                        Config.setNestedValue("search.engineBaseUrl", text)
                        text = Qt.binding(() => Config.options?.search?.engineBaseUrl ?? "https://www.google.com/search?q=")
                    }
                }

                ConfigRow {
                    uniform: true

                    SettingsSwitch {
                        buttonIcon: "spellcheck"
                        text: Translation.tr("Fuzzy app search")
                        autoToggle: false
                        checked: Config.options?.search?.sloppy ?? false
                        onToggledByUser: nextChecked => Config.setNestedValue("search.sloppy", nextChecked)
                    }

                    SettingsSwitch {
                        buttonIcon: "bolt"
                        text: Translation.tr("Default quick actions")
                        autoToggle: false
                        checked: Config.options?.search?.prefix?.showDefaultActionsWithoutPrefix ?? true
                        onToggledByUser: nextChecked => Config.setNestedValue("search.prefix.showDefaultActionsWithoutPrefix", nextChecked)
                    }
                }

                ConfigRow {
                    uniform: true

                    SettingsSwitch {
                        buttonIcon: "settings_power"
                        text: Translation.tr("System quick actions")
                        autoToggle: false
                        checked: Config.options?.search?.globalActions?.enableSystem ?? true
                        onToggledByUser: nextChecked => Config.setNestedValue("search.globalActions.enableSystem", nextChecked)
                    }

                    SettingsSwitch {
                        buttonIcon: "tune"
                        text: Translation.tr("Settings quick actions")
                        autoToggle: false
                        checked: Config.options?.search?.globalActions?.enableSettings ?? true
                        onToggledByUser: nextChecked => Config.setNestedValue("search.globalActions.enableSettings", nextChecked)
                    }
                }

                ConfigRow {
                    uniform: true

                    SettingsSwitch {
                        buttonIcon: "build"
                        text: Translation.tr("Capture & tool actions")
                        autoToggle: false
                        checked: Config.options?.search?.globalActions?.enableTools ?? true
                        onToggledByUser: nextChecked => Config.setNestedValue("search.globalActions.enableTools", nextChecked)
                    }

                    SettingsSwitch {
                        buttonIcon: "music_note"
                        text: Translation.tr("Media quick actions")
                        autoToggle: false
                        checked: Config.options?.search?.globalActions?.enableMedia ?? true
                        onToggledByUser: nextChecked => Config.setNestedValue("search.globalActions.enableMedia", nextChecked)
                    }
                }

                ConfigRow {
                    uniform: true

                    SettingsSwitch {
                        buttonIcon: "package_2"
                        text: Translation.tr("Package actions in Search")
                        autoToggle: false
                        checked: Config.options?.search?.globalActions?.enablePackages ?? true
                        onToggledByUser: nextChecked => Config.setNestedValue("search.globalActions.enablePackages", nextChecked)
                    }

                    SettingsSwitch {
                        buttonIcon: "deployed_code"
                        text: Translation.tr("Setup actions in Search")
                        autoToggle: false
                        checked: Config.options?.search?.globalActions?.enableSetup ?? true
                        onToggledByUser: nextChecked => Config.setNestedValue("search.globalActions.enableSetup", nextChecked)
                    }
                }

                SettingsSwitch {
                    buttonIcon: "extension"
                    text: Translation.tr("Custom actions in Search")
                    autoToggle: false
                    checked: Config.options?.search?.globalActions?.enableCustom ?? true
                    onToggledByUser: nextChecked => Config.setNestedValue("search.globalActions.enableCustom", nextChecked)
                }

                ConfigSpinBox {
                    icon: "timer"
                    text: Translation.tr("Launcher result delay (ms)")
                    value: Config.options?.search?.nonAppResultDelay ?? 30
                    from: 0
                    to: 250
                    stepSize: 10
                    onValueModified: newValue => Config.setNestedValue("search.nonAppResultDelay", newValue)
                }
            }
        }
    }
}
