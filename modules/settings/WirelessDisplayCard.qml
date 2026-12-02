pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

ColumnLayout {
    id: root
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    spacing: 10

    property bool showDiagnostics: false
    property string copiedBanner: ""
    readonly property bool narrowLayout: width > 0 && width < 480

    readonly property var encoderOptions: [
        { displayName: Translation.tr("Auto (recommended)"), value: "auto" },
        { displayName: Translation.tr("x264 (highest TV compatibility)"), value: "x264" },
        { displayName: Translation.tr("VA-API (hardware accelerated)"), value: "vaapi" },
        { displayName: Translation.tr("OpenH264"), value: "openh264" }
    ]

    function optionIndex(options, value): int {
        const target = String(value ?? "")
        for (let i = 0; i < options.length; ++i) {
            if (String(options[i]?.value ?? "") === target)
                return i
        }
        return 0
    }

    function syncEncoderCombo(): void {
        if (typeof encoderCombo !== "undefined")
            encoderCombo.currentIndex = optionIndex(encoderOptions, Config.options?.display?.wireless?.preferredEncoder ?? "auto")
    }

    function copyCommand(cmd): void {
        const text = String(cmd ?? "").trim()
        if (!text.length) return
        Quickshell.clipboardText = text
        copiedBanner = Translation.tr("Copied fix command to clipboard.")
        copiedTimer.restart()
    }

    Timer {
        id: copiedTimer
        interval: 2800
        repeat: false
        onTriggered: root.copiedBanner = ""
    }

    Component.onCompleted: {
        Qt.callLater(syncEncoderCombo)
        if (!NetworkDisplays.diagnosticsReady && !NetworkDisplays.diagnosticsLoading)
            NetworkDisplays.diagnose()
    }

    Connections {
        target: Config
        function onRevisionChanged(): void { Qt.callLater(root.syncEncoderCombo) }
    }

    // ── Header & Actions ──
    RowLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 8

        Rectangle {
            Layout.preferredWidth: 28
            Layout.preferredHeight: 28
            radius: 14
            color: NetworkDisplays.active
                ? Appearance.colors.colPrimaryContainer
                : (NetworkDisplays.readyForCast ? Appearance.colors.colSecondaryContainer : Appearance.colors.colLayer2)

            MaterialSymbol {
                anchors.centerIn: parent
                text: NetworkDisplays.active ? "cast_connected" : "cast"
                iconSize: 16
                color: NetworkDisplays.active
                    ? Appearance.colors.colOnPrimaryContainer
                    : (NetworkDisplays.readyForCast ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colSubtext)
            }
        }

        ColumnLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 1

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: NetworkDisplays.active
                    ? Translation.tr("Casting to %1").arg(NetworkDisplays.activeName || Translation.tr("Wireless TV"))
                    : (NetworkDisplays.diagnosticsReady
                        ? (NetworkDisplays.diagnosticsSummary || Translation.tr("Miracast & Chromecast"))
                        : Translation.tr("Miracast & Chromecast"))
                font.pixelSize: Appearance.font.pixelSize.small
                font.weight: Font.Medium
                color: Appearance.colors.colOnLayer1
                elide: Text.ElideRight
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: NetworkDisplays.displays.length > 0
                    ? Translation.tr("%1 wireless receiver(s) discovered").arg(NetworkDisplays.displays.length)
                    : Translation.tr("Scan to discover nearby Miracast and Chromecast receivers")
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colSubtext
                elide: Text.ElideRight
            }
        }

        RippleButton {
            objectName: "wirelessScanButton"
            implicitWidth: Math.max(82, scanRow.implicitWidth + 18)
            implicitHeight: 30
            buttonRadius: Appearance.rounding.small
            enabled: !NetworkDisplays.scanning && !NetworkDisplays.repairing && !NetworkDisplays.busy
            colBackground: Appearance.colors.colPrimary
            colBackgroundHover: Appearance.colors.colPrimaryHover
            colRipple: Appearance.colors.colPrimaryActive
            onClicked: NetworkDisplays.scan()

            contentItem: Item {
                Row {
                    id: scanRow
                    anchors.centerIn: parent
                    spacing: 5
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: NetworkDisplays.scanning ? "hourglass_top" : "sync"
                        iconSize: 15
                        color: Appearance.colors.colOnPrimary
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: NetworkDisplays.scanning ? Translation.tr("Scanning…") : Translation.tr("Scan")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.DemiBold
                        color: Appearance.colors.colOnPrimary
                    }
                }
            }
        }
    }

    // ── Active Session Disconnect Bar (works even if reattached before scan) ──
    Rectangle {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: NetworkDisplays.active && !NetworkDisplays.displays.some(d => d.uuid === NetworkDisplays.activeUuid)
        implicitHeight: activeSessionRow.implicitHeight + 16
        radius: Appearance.rounding.small
        color: Appearance.colors.colPrimaryContainer

        RowLayout {
            id: activeSessionRow
            anchors.fill: parent
            anchors.margins: 8
            spacing: 8

            MaterialSymbol {
                text: "cast_connected"
                iconSize: 18
                color: Appearance.colors.colOnPrimaryContainer
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: Translation.tr("Active wireless session: %1").arg(NetworkDisplays.activeName || NetworkDisplays.activeUnit)
                font.pixelSize: Appearance.font.pixelSize.small
                font.weight: Font.Medium
                color: Appearance.colors.colOnPrimaryContainer
                elide: Text.ElideRight
            }

            RippleButton {
                implicitWidth: Math.max(96, activeStopRow.implicitWidth + 18)
                implicitHeight: 28
                buttonRadius: Appearance.rounding.small
                enabled: !NetworkDisplays.busy
                colBackground: Appearance.colors.colError
                colBackgroundHover: Appearance.colors.colErrorHover
                colRipple: Appearance.colors.colErrorActive
                onClicked: NetworkDisplays.disconnect()

                contentItem: Item {
                    Row {
                        id: activeStopRow
                        anchors.centerIn: parent
                        spacing: 4
                        MaterialSymbol {
                            anchors.verticalCenter: parent.verticalCenter
                            text: "stop_circle"
                            iconSize: 14
                            color: Appearance.colors.colOnError
                        }
                        StyledText {
                            anchors.verticalCenter: parent.verticalCenter
                            text: Translation.tr("Disconnect")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.Medium
                            color: Appearance.colors.colOnError
                        }
                    }
                }
            }
        }
    }

    // ── Discovered Receivers List ──
    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 6

        Repeater {
            model: NetworkDisplays.displays

            delegate: Rectangle {
                id: receiverItem
                required property var modelData
                readonly property string receiverId: String(modelData.uuid ?? "")
                readonly property bool currentSession: NetworkDisplays.activeUuid === receiverId
                    && NetworkDisplays.phase !== "idle"
                readonly property bool canConnect: !NetworkDisplays.active && !NetworkDisplays.busy
                    && !NetworkDisplays.scanning && NetworkDisplays.streamReady
                readonly property string stateText: currentSession
                    ? (NetworkDisplays.phase === "service-active"
                        ? Translation.tr("Streaming active")
                        : NetworkDisplays.phase === "disconnecting"
                            ? Translation.tr("Disconnecting…") : Translation.tr("Connecting…"))
                    : (modelData.state === "error" ? Translation.tr("Error")
                        : modelData.state === "streaming" ? Translation.tr("In use")
                        : Translation.tr("Available"))
                readonly property string metricText: {
                    if (!(Config.options?.display?.wireless?.showSignalQuality ?? true))
                        return ""
                    if (modelData.protocolId === 1) {
                        const s = Number(modelData.signalStrength ?? 0)
                        if (s >= 1 && s <= 100) {
                            const q = String(modelData.signalQuality ?? "")
                            return q.length > 0 ? (q + " · " + Math.round(s) + "%") : (Math.round(s) + "%")
                        }
                    } else if (modelData.protocolId === 3) {
                        const lat = Number(modelData.connectionLatencyMs ?? 0)
                        const q = String(modelData.connectionQuality ?? "")
                        if (lat >= 1 && lat <= 2000 && q.length > 0)
                            return q + " · " + Math.round(lat) + " ms"
                        return Translation.tr("Quality unavailable")
                    }
                    return ""
                }

                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: receiverContentRow.implicitHeight + 16
                radius: Appearance.rounding.small
                color: currentSession ? Appearance.colors.colPrimaryContainer : Appearance.colors.colLayer2

                RowLayout {
                    id: receiverContentRow
                    anchors.fill: parent
                    anchors.margins: 8
                    spacing: 10

                    Rectangle {
                        Layout.preferredWidth: 30
                        Layout.preferredHeight: 30
                        radius: 15
                        color: receiverItem.currentSession ? Appearance.colors.colPrimary : Appearance.colors.colLayer1

                        MaterialSymbol {
                            anchors.centerIn: parent
                            text: receiverItem.modelData.protocolId === 3 ? "cast" : "tv"
                            iconSize: 16
                            color: receiverItem.currentSession ? Appearance.colors.colOnPrimary : Appearance.colors.colPrimary
                        }
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 1

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: String(receiverItem.modelData.name ?? "")
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.Medium
                            color: receiverItem.currentSession ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colOnLayer2
                            elide: Text.ElideRight
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: receiverItem.metricText.length > 0
                                ? (receiverItem.modelData.protocol + " · " + receiverItem.stateText + " · " + receiverItem.metricText)
                                : (receiverItem.modelData.protocol + " · " + receiverItem.stateText)
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: receiverItem.currentSession ? Appearance.colors.colOnPrimaryContainer : Appearance.colors.colSubtext
                            opacity: receiverItem.currentSession ? 0.85 : 1.0
                            elide: Text.ElideRight
                        }
                    }

                    RippleButton {
                        implicitWidth: Math.max(88, actionBtnRow.implicitWidth + 18)
                        implicitHeight: 30
                        buttonRadius: Appearance.rounding.small
                        enabled: receiverItem.currentSession ? !NetworkDisplays.busy : receiverItem.canConnect
                        colBackground: receiverItem.currentSession ? Appearance.colors.colError : Appearance.colors.colPrimary
                        colBackgroundHover: receiverItem.currentSession ? Appearance.colors.colErrorHover : Appearance.colors.colPrimaryHover
                        colRipple: receiverItem.currentSession ? Appearance.colors.colErrorActive : Appearance.colors.colPrimaryActive
                        onClicked: {
                            if (receiverItem.currentSession) {
                                NetworkDisplays.disconnect()
                            } else {
                                NetworkDisplays.select(receiverItem.receiverId)
                                NetworkDisplays.connectToSelected()
                            }
                        }

                        contentItem: Item {
                            Row {
                                id: actionBtnRow
                                anchors.centerIn: parent
                                spacing: 5
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: receiverItem.currentSession ? "stop_circle" : "cast"
                                    iconSize: 14
                                    color: receiverItem.currentSession ? Appearance.colors.colOnError : Appearance.colors.colOnPrimary
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: receiverItem.currentSession ? Translation.tr("Disconnect") : Translation.tr("Connect")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: Font.Medium
                                    color: receiverItem.currentSession ? Appearance.colors.colOnError : Appearance.colors.colOnPrimary
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // ── Live Status / Errors / Firewall Warnings ──
    SettingsNote {
        visible: NetworkDisplays.lastError.length > 0
        warning: true
        icon: "error"
        text: NetworkDisplays.lastError
    }

    SettingsNote {
        visible: NetworkDisplays.firewallWarning.length > 0 && NetworkDisplays.lastError.length === 0
        warning: true
        icon: "security"
        text: NetworkDisplays.firewallWarning
    }

    SettingsNote {
        visible: NetworkDisplays.lastError.length === 0 && NetworkDisplays.statusMessage.length > 0
        icon: "info"
        text: NetworkDisplays.statusMessage
    }

    SettingsNote {
        visible: NetworkDisplays.lastRepairMessage.length > 0
        icon: "build_circle"
        text: NetworkDisplays.lastRepairMessage
    }

    SettingsNote {
        visible: root.copiedBanner.length > 0
        icon: "content_copy"
        text: root.copiedBanner
    }

    SettingsDivider {}

    // ── Wireless Display Preferences ──
    ConfigRow {
        uniform: true

        SettingsSwitch {
            Layout.fillWidth: true
            buttonIcon: "volume_up"
            text: Translation.tr("Auto-route wireless audio")
            autoToggle: false
            checked: Config.options?.display?.wireless?.autoAudioRouting ?? true
            onToggledByUser: nextChecked => Config.setNestedValue("display.wireless.autoAudioRouting", nextChecked)
            StyledToolTip {
                text: Translation.tr("Route PipeWire audio to the wireless TV sink when casting starts.")
            }
        }

        SettingsSwitch {
            Layout.fillWidth: true
            buttonIcon: "signal_wifi_4_bar"
            text: Translation.tr("Show signal & latency")
            autoToggle: false
            checked: Config.options?.display?.wireless?.showSignalQuality ?? true
            onToggledByUser: nextChecked => Config.setNestedValue("display.wireless.showSignalQuality", nextChecked)
        }
    }

    ConfigRow {
        uniform: true

        SettingsSwitch {
            Layout.fillWidth: true
            buttonIcon: "radar"
            text: Translation.tr("Auto-scan when opening Cast")
            autoToggle: false
            checked: Config.options?.display?.wireless?.autoScanOnOpen ?? false
            onToggledByUser: nextChecked => Config.setNestedValue("display.wireless.autoScanOnOpen", nextChecked)
            StyledToolTip {
                text: Translation.tr("Automatically search for nearby TVs when opening the Project & Cast popup tab.")
            }
        }

        ContentSubsection {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            title: Translation.tr("Video encoder")
            tooltip: Translation.tr("H.264 encoder preference used by the Alis screencast preload shim.")

            StyledComboBox {
                id: encoderCombo
                Layout.fillWidth: true
                model: root.encoderOptions
                textRole: "displayName"
                onActivated: {
                    const val = model[currentIndex]?.value ?? "auto"
                    Config.setNestedValue("display.wireless.preferredEncoder", val)
                    NetworkDisplays.repair(val)
                }
            }
        }
    }

    SettingsDivider {}

    // ── Readiness Diagnostics & Self-Heal Toolbar ──
    Flow {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 8

        RippleButton {
            objectName: "wirelessRepairButton"
            implicitWidth: Math.max(136, repairBtnRow.implicitWidth + 18)
            implicitHeight: 32
            buttonRadius: Appearance.rounding.small
            enabled: !NetworkDisplays.repairing && !NetworkDisplays.active
            colBackground: NetworkDisplays.userFixable ? Appearance.colors.colPrimary : Appearance.colors.colSecondaryContainer
            colBackgroundHover: NetworkDisplays.userFixable ? Appearance.colors.colPrimaryHover : Appearance.colors.colSecondaryContainerHover
            colRipple: NetworkDisplays.userFixable ? Appearance.colors.colPrimaryActive : Appearance.colors.colSecondaryContainerActive
            onClicked: NetworkDisplays.repair()

            contentItem: Item {
                Row {
                    id: repairBtnRow
                    anchors.centerIn: parent
                    spacing: 6
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: NetworkDisplays.repairing ? "hourglass_top" : "handyman"
                        iconSize: 15
                        color: NetworkDisplays.userFixable ? Appearance.colors.colOnPrimary : Appearance.colors.colOnSecondaryContainer
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: NetworkDisplays.repairing ? Translation.tr("Repairing…") : Translation.tr("Repair user setup")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.Medium
                        color: NetworkDisplays.userFixable ? Appearance.colors.colOnPrimary : Appearance.colors.colOnSecondaryContainer
                    }
                }
            }
            StyledToolTip {
                text: Translation.tr("Syncs Niri screencast preload shim, systemd drop-in, portal config, and resets failed stream units without root.")
            }
        }

        RippleButton {
            implicitWidth: Math.max(122, diagToggleRow.implicitWidth + 18)
            implicitHeight: 32
            buttonRadius: Appearance.rounding.small
            colBackground: Appearance.colors.colLayer2
            colBackgroundHover: Appearance.colors.colLayer2Hover
            colRipple: Appearance.colors.colLayer2Active
            onClicked: {
                root.showDiagnostics = !root.showDiagnostics
                if (root.showDiagnostics)
                    NetworkDisplays.diagnose()
            }

            contentItem: Item {
                Row {
                    id: diagToggleRow
                    anchors.centerIn: parent
                    spacing: 5
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.showDiagnostics ? "expand_less" : "health_and_safety"
                        iconSize: 15
                        color: Appearance.colors.colOnLayer2
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.showDiagnostics ? Translation.tr("Hide checks") : Translation.tr("System readiness")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnLayer2
                    }
                }
            }
        }

        RippleButton {
            visible: NetworkDisplays.systemFixCommands.length > 0
            implicitWidth: Math.max(128, copyFixRow.implicitWidth + 18)
            implicitHeight: 32
            buttonRadius: Appearance.rounding.small
            colBackground: Appearance.colors.colErrorContainer
            colBackgroundHover: Appearance.colors.colErrorContainerHover
            colRipple: Appearance.colors.colErrorContainerActive
            onClicked: root.copyCommand(NetworkDisplays.systemFixCommands.join(" && "))

            contentItem: Item {
                Row {
                    id: copyFixRow
                    anchors.centerIn: parent
                    spacing: 5
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "content_copy"
                        iconSize: 14
                        color: Appearance.colors.colOnErrorContainer
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Translation.tr("Copy system fix")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnErrorContainer
                    }
                }
            }
            StyledToolTip {
                text: NetworkDisplays.systemFixCommands.join(" && ")
            }
        }

        RippleButton {
            visible: NetworkDisplays.appInstalled
            implicitWidth: Math.max(132, openAppRow.implicitWidth + 18)
            implicitHeight: 32
            buttonRadius: Appearance.rounding.small
            colBackground: Appearance.colors.colLayer2
            colBackgroundHover: Appearance.colors.colLayer2Hover
            colRipple: Appearance.colors.colLayer2Active
            onClicked: NetworkDisplays.launchApp()

            contentItem: Item {
                Row {
                    id: openAppRow
                    anchors.centerIn: parent
                    spacing: 5
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "open_in_new"
                        iconSize: 14
                        color: Appearance.colors.colOnLayer2
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: Translation.tr("Open Network Displays")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.Medium
                        color: Appearance.colors.colOnLayer2
                    }
                }
            }
        }
    }

    // ── Expandable Diagnostics Checklist ──
    ColumnLayout {
        objectName: "wirelessDiagnosticsList"
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        visible: root.showDiagnostics || (!NetworkDisplays.readyForCast && NetworkDisplays.diagnosticsReady)
        spacing: 6

        Repeater {
            model: NetworkDisplays.diagnosticChecks

            delegate: Rectangle {
                id: checkRow
                required property var modelData
                readonly property string st: String(modelData.status ?? "ok")
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: checkRowLayout.implicitHeight + 12
                radius: Appearance.rounding.small
                color: Appearance.colors.colLayer2

                RowLayout {
                    id: checkRowLayout
                    anchors.fill: parent
                    anchors.margins: 6
                    spacing: 8

                    MaterialSymbol {
                        text: checkRow.st === "ok" ? "check_circle"
                            : (checkRow.st === "error" ? "error" : "warning")
                        fill: 1
                        iconSize: 16
                        color: checkRow.st === "ok" ? Appearance.colors.colPrimary
                            : (checkRow.st === "error" ? Appearance.colors.colError : Appearance.colors.colSecondary)
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 1

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: String(checkRow.modelData.label ?? "")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnLayer2
                            elide: Text.ElideRight
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: String(checkRow.modelData.detail ?? "")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colSubtext
                            wrapMode: Text.WordWrap
                        }
                    }

                    RippleButton {
                        visible: String(checkRow.modelData.fixCommand ?? "").length > 0
                        implicitWidth: Math.max(66, copyOneRow.implicitWidth + 14)
                        implicitHeight: 26
                        buttonRadius: Appearance.rounding.small
                        colBackground: Appearance.colors.colLayer1
                        colBackgroundHover: Appearance.colors.colLayer1Hover
                        colRipple: Appearance.colors.colLayer1Active
                        onClicked: root.copyCommand(checkRow.modelData.fixCommand)

                        contentItem: Item {
                            Row {
                                id: copyOneRow
                                anchors.centerIn: parent
                                spacing: 4
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "content_copy"
                                    iconSize: 13
                                    color: Appearance.colors.colOnLayer1
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Copy")
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    color: Appearance.colors.colOnLayer1
                                }
                            }
                        }
                        StyledToolTip {
                            text: String(checkRow.modelData.fixCommand ?? "")
                        }
                    }
                }
            }
        }
    }
}
