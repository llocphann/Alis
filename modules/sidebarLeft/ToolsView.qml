pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Services.UPower
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import qs.services
import qs.services.deferred
import "root:"

Item {
    id: root

    // Local state for niri debug toggles
    property bool _debugTint: false
    property bool _showDamage: false
    property bool _opaqueRegions: false
    property bool _clipboardClearedRecently: false
    property var _pendingDetachedArgs: []

    readonly property bool abyssMode: Config.options?.panelFamily === "abyss"
    readonly property real edgeOpacity: AbyssStyle.contentOpacity
    readonly property real edgeHighlight: AbyssStyle.highlightStrength
    readonly property real edgeLift: AbyssStyle.blurRadius > 0 ? 0.024 : 0
    readonly property color cloudColor: Qt.rgba(
        Math.min(1, AbyssStyle.surfaceDeep.r + edgeLift),
        Math.min(1, AbyssStyle.surfaceDeep.g + edgeLift),
        Math.min(1, AbyssStyle.surfaceDeep.b + edgeLift),
        edgeOpacity
    )
    readonly property color cloudBorderColor: edgeHighlight > 0.01
        ? Qt.alpha(AbyssStyle.specular, Math.max(0.08, 0.55 * edgeHighlight))
        : Qt.alpha(AbyssStyle.textColor, 0.06)

    function edgeSurfaceColor(depthWeight): color {
        const k = Math.max(0, Math.min(1, depthWeight * 0.38 * root.edgeHighlight));
        return Qt.rgba(
            root.cloudColor.r + (AbyssStyle.surfaceRaised.r - root.cloudColor.r) * k,
            root.cloudColor.g + (AbyssStyle.surfaceRaised.g - root.cloudColor.g) * k,
            root.cloudColor.b + (AbyssStyle.surfaceRaised.b - root.cloudColor.b) * k,
            root.edgeOpacity
        );
    }

    readonly property color colText: root.abyssMode ? AbyssStyle.textColor
        : Appearance.angelEverywhere ? Appearance.angel.colText
        : Appearance.alisEverywhere ? Appearance.alis.colText : Appearance.colors.colOnLayer1
    readonly property color colTextSecondary: root.abyssMode ? AbyssStyle.textColorMuted
        : Appearance.alisEverywhere ? Appearance.alis.colTextSecondary : Appearance.colors.colSubtext
    readonly property color colBg: root.abyssMode ? Qt.alpha(AbyssStyle.textColor, 0.045)
        : Appearance.angelEverywhere ? Appearance.angel.colGlassCard
        : Appearance.alisEverywhere ? Appearance.alis.colLayer1
        : Appearance.auroraEverywhere ? "transparent"
        : Appearance.colors.colLayer1
    readonly property color colBgHover: root.abyssMode ? Qt.alpha(AbyssStyle.textColor, 0.10)
        : Appearance.angelEverywhere ? Appearance.angel.colGlassCardHover
        : Appearance.alisEverywhere ? Appearance.alis.colLayer1Hover
        : Appearance.auroraEverywhere ? Appearance.aurora.colSubSurface
        : Appearance.colors.colLayer1Hover
    readonly property real radius: root.abyssMode ? 11
        : Appearance.angelEverywhere ? Appearance.angel.roundingSmall
        : Appearance.alisEverywhere ? Appearance.alis.roundingSmall : Appearance.rounding.verysmall

    function runAfterSidebarClose(args, delayMs = 200): void {
        root._pendingDetachedArgs = Array.from(args ?? []);
        GlobalStates.sidebarLeftOpen = false;
        deferredActionTimer.interval = Math.max(40, delayMs);
        deferredActionTimer.restart();
    }

    function launchSystemTool(actionName: string, description: string): void {
        GlobalStates.sidebarLeftOpen = false;
        ShellExec.execDetachedArgs([
            "/usr/bin/bash",
            Quickshell.shellPath("scripts/tools-run.sh"),
            actionName,
            String(Config.options?.apps?.terminal ?? ""),
            String(Config.options?.apps?.update ?? "")
        ], description);
    }

    Timer {
        id: deferredActionTimer
        interval: 200
        repeat: false
        onTriggered: {
            const argv = root._pendingDetachedArgs;
            root._pendingDetachedArgs = [];
            if (Array.isArray(argv) && argv.length > 0)
                Quickshell.execDetached(argv);
        }
    }

    Timer {
        id: clipboardClearedTimer
        interval: 1600
        repeat: false
        onTriggered: root._clipboardClearedRecently = false
    }

    Rectangle {
        id: toolsCloudBackground
        visible: root.abyssMode
        anchors.fill: parent
        anchors.margins: 0
        radius: Appearance.rounding.normal
        color: root.cloudColor
        border.width: 1
        border.color: root.cloudBorderColor
        gradient: Gradient {
            orientation: Gradient.Vertical
            GradientStop { position: 0.0; color: root.edgeSurfaceColor(1.0) }
            GradientStop { position: 1.0; color: root.edgeSurfaceColor(0.25) }
        }
    }

    Flickable {
        id: flickable
        anchors.fill: parent
        anchors.margins: root.abyssMode ? 10 : 8
        contentHeight: mainColumn.implicitHeight
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: StyledScrollBar {}

        ColumnLayout {
            id: mainColumn
            width: flickable.width
            spacing: 12

            // === Power Profiles ===
            CollapsibleSection {
                title: Translation.tr("Power Profile")
                icon: "bolt"
                expanded: true
                enableSettingsSearch: false

                RowLayout {
                    Layout.fillWidth: true
                    Layout.margins: 4
                    spacing: 4

                    PowerProfileButton {
                        profile: PowerProfile.PowerSaver
                        profileIcon: "energy_savings_leaf"
                        label: Translation.tr("Saver")
                    }
                    PowerProfileButton {
                        profile: PowerProfile.Balanced
                        profileIcon: "balance"
                        label: Translation.tr("Balanced")
                    }
                    PowerProfileButton {
                        profile: PowerProfile.Performance
                        profileIcon: "local_fire_department"
                        label: Translation.tr("Performance")
                        enabled: PowerProfiles.hasPerformanceProfile
                    }
                }
            }

            // === Quick Toggles ===
            CollapsibleSection {
                title: Translation.tr("Quick Toggles")
                icon: "toggle_on"
                expanded: true
                enableSettingsSearch: false

                ConfigSwitch {
                    objectName: "toolsDarkModeToggle"
                    buttonIcon: "dark_mode"
                    text: Translation.tr("Dark mode")
                    autoToggle: false
                    checked: Appearance.m3colors?.darkmode ?? false
                    onToggledByUser: checked => MaterialThemeLoader.setDarkMode(checked)
                }
                ConfigSwitch {
                    objectName: "toolsNightLightToggle"
                    buttonIcon: "nightlight"
                    text: Translation.tr("Night light")
                    autoToggle: false
                    checked: Hyprsunset.active ?? false
                    onToggledByUser: checked => Hyprsunset.toggle(checked)
                }
                ConfigSwitch {
                    objectName: "toolsIdleInhibitorToggle"
                    buttonIcon: "coffee"
                    text: Translation.tr("Idle inhibitor")
                    autoToggle: false
                    checked: Idle.inhibit ?? false
                    onToggledByUser: checked => Idle.toggleInhibit(checked)
                }
                ConfigSwitch {
                    objectName: "toolsDndToggle"
                    buttonIcon: "do_not_disturb_on"
                    text: Translation.tr("Do not disturb")
                    autoToggle: false
                    checked: Notifications.silent ?? false
                    onToggledByUser: _checked => Notifications.toggleSilent()
                }
                ConfigSwitch {
                    objectName: "toolsGameModeToggle"
                    buttonIcon: "sports_esports"
                    text: Translation.tr("Game mode")
                    autoToggle: false
                    checked: GameMode.active
                    onToggledByUser: _checked => GameMode.toggle()
                }
            }

            // === Capture ===
            CollapsibleSection {
                title: Translation.tr("Capture")
                icon: "screenshot"
                expanded: true
                enableSettingsSearch: false

                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    rowSpacing: 4
                    columnSpacing: 4

                    ActionTile {
                        visible: CompositorService.isNiri
                        tileIcon: "screenshot"
                        label: Translation.tr("Screenshot")
                        onClicked: root.runAfterSidebarClose(["niri", "msg", "action", "screenshot"], 220)
                    }
                    ActionTile {
                        tileIcon: "screenshot_region"
                        label: Translation.tr("Region")
                        onClicked: root.runAfterSidebarClose([Quickshell.shellPath("scripts/alis"), "region", "screenshot"], 160)
                    }
                    ActionTile {
                        tileIcon: "videocam"
                        label: Translation.tr("Record")
                        onClicked: root.runAfterSidebarClose([Quickshell.shellPath("scripts/alis"), "region", "record"], 160)
                    }
                    ActionTile {
                        tileIcon: "text_fields"
                        label: Translation.tr("OCR")
                        onClicked: root.runAfterSidebarClose([Quickshell.shellPath("scripts/alis"), "region", "ocr"], 160)
                    }
                    ActionTile {
                        visible: CompositorService.isNiri
                        tileIcon: "colorize"
                        label: Translation.tr("Color")
                        onClicked: {
                            GlobalStates.sidebarLeftOpen = false
                            ColorPickerService.start()
                        }
                    }
                    ActionTile {
                        visible: CompositorService.isNiri
                        tileIcon: "screenshot_monitor"
                        label: Translation.tr("Window")
                        onClicked: root.runAfterSidebarClose(["niri", "msg", "action", "screenshot-window"], 220)
                    }
                }
            }

            // === Quick Launch ===
            CollapsibleSection {
                title: Translation.tr("Quick Launch")
                icon: "rocket_launch"
                expanded: false
                enableSettingsSearch: false

                GridLayout {
                    Layout.fillWidth: true
                    columns: 3
                    rowSpacing: 4
                    columnSpacing: 4

                    ActionTile {
                        tileIcon: "terminal"
                        label: Translation.tr("Terminal")
                        onClicked: {
                            GlobalStates.sidebarLeftOpen = false
                            AppLauncher.launch("terminal")
                        }
                    }
                    ActionTile {
                        tileIcon: "folder"
                        label: Translation.tr("Files")
                        onClicked: {
                            GlobalStates.sidebarLeftOpen = false
                            AppLauncher.launch("fileManager")
                        }
                    }
                    ActionTile {
                        tileIcon: "settings"
                        label: Translation.tr("Settings")
                        onClicked: {
                            GlobalStates.sidebarLeftOpen = false
                            if (Config.options?.settingsUi?.overlayMode ?? true)
                                GlobalStates.settingsOverlayOpen = true
                            else
                                ShellExec.execDetachedArgs([Quickshell.shellPath("scripts/alis"), "settings"], "Open Alis settings")
                        }
                    }
                    ActionTile {
                        tileIcon: "tune"
                        label: Translation.tr("Audio")
                        onClicked: {
                            GlobalStates.sidebarLeftOpen = false
                            AppLauncher.launch("volumeMixer")
                        }
                    }
                    ActionTile {
                        tileIcon: "language"
                        label: Translation.tr("Browser")
                        onClicked: {
                            GlobalStates.sidebarLeftOpen = false
                            AppLauncher.launch("browser")
                        }
                    }
                    ActionTile {
                        tileIcon: "code"
                        label: Translation.tr("Editor")
                        onClicked: {
                            GlobalStates.sidebarLeftOpen = false
                            AppLauncher.launch("editor")
                        }
                    }
                }
            }

            // === Clipboard ===
            CollapsibleSection {
                title: Translation.tr("Clipboard")
                icon: "content_paste"
                expanded: false
                enableSettingsSearch: false

                ActionButton {
                    btnIcon: "assignment"
                    label: Translation.tr("Open clipboard manager")
                    onClicked: {
                        GlobalStates.sidebarLeftOpen = false
                        GlobalStates.clipboardOpen = true
                    }
                }
                ActionButton {
                    btnIcon: root._clipboardClearedRecently ? "check" : "delete_sweep"
                    label: root._clipboardClearedRecently
                        ? Translation.tr("Clipboard cleared")
                        : Translation.tr("Clear clipboard history")
                    onClicked: {
                        Cliphist.wipe()
                        root._clipboardClearedRecently = true
                        clipboardClearedTimer.restart()
                    }
                }
            }

            // === Niri Debug ===
            CollapsibleSection {
                visible: CompositorService.isNiri
                title: Translation.tr("Niri Debug")
                icon: "bug_report"
                expanded: false
                enableSettingsSearch: false

                ConfigSwitch {
                    objectName: "toolsNiriDebugTintToggle"
                    buttonIcon: "palette"
                    text: Translation.tr("Debug tint")
                    autoToggle: false
                    checked: root._debugTint
                    onToggledByUser: nextChecked => {
                        root._debugTint = nextChecked
                        Quickshell.execDetached(["niri", "msg", "action", "toggle-debug-tint"])
                    }
                }
                ConfigSwitch {
                    objectName: "toolsNiriShowDamageToggle"
                    buttonIcon: "broken_image"
                    text: Translation.tr("Show damage")
                    autoToggle: false
                    checked: root._showDamage
                    onToggledByUser: nextChecked => {
                        root._showDamage = nextChecked
                        Quickshell.execDetached(["niri", "msg", "action", "debug-toggle-damage"])
                    }
                }
                ConfigSwitch {
                    objectName: "toolsNiriOpaqueRegionsToggle"
                    buttonIcon: "select_all"
                    text: Translation.tr("Opaque regions")
                    autoToggle: false
                    checked: root._opaqueRegions
                    onToggledByUser: nextChecked => {
                        root._opaqueRegions = nextChecked
                        Quickshell.execDetached(["niri", "msg", "action", "debug-toggle-opaque-regions"])
                    }
                }
                ActionButton {
                    btnIcon: "refresh"
                    label: Translation.tr("Reload Niri config")
                    onClicked: Quickshell.execDetached(["niri", "msg", "action", "load-config-file"])
                }
            }

            // === Shell ===
            CollapsibleSection {
                title: Translation.tr("Shell")
                icon: "deployed_code"
                expanded: false
                enableSettingsSearch: false

                ActionButton {
                    btnIcon: "restart_alt"
                    label: Translation.tr("Restart shell")
                    onClicked: Quickshell.execDetached(["/usr/bin/bash", Quickshell.shellPath("scripts/restart-shell.sh")])
                }
                ActionButton {
                    btnIcon: "lock"
                    label: Translation.tr("Lock screen")
                    onClicked: {
                        GlobalStates.sidebarLeftOpen = false
                        Session.lock()
                    }
                }
                ActionButton {
                    btnIcon: "logout"
                    label: Translation.tr("Session menu")
                    onClicked: {
                        GlobalStates.sidebarLeftOpen = false
                        GlobalStates.sessionOpen = true
                    }
                }
            }

            // === System ===
            CollapsibleSection {
                title: Translation.tr("System")
                icon: "computer"
                expanded: true
                enableSettingsSearch: false

                ActionButton {
                    objectName: "toolsCheckUpdatesButton"
                    btnIcon: "system_update"
                    label: Translation.tr("Check for updates")
                    onClicked: root.launchSystemTool("check-updates", Translation.tr("Check for updates"))
                }
                ActionButton {
                    objectName: "toolsCleanPackagesButton"
                    btnIcon: "cleaning_services"
                    label: Translation.tr("Clean package cache")
                    onClicked: root.launchSystemTool("clean-packages", Translation.tr("Clean package cache"))
                }
                ActionButton {
                    objectName: "toolsSystemInfoButton"
                    btnIcon: "info"
                    label: Translation.tr("System info")
                    onClicked: root.launchSystemTool("system-info", Translation.tr("Show system info"))
                }
            }

            Item { Layout.preferredHeight: 8 }
        }
    }

    // ═══════════════════════════════════════════
    // INLINE COMPONENTS
    // ═══════════════════════════════════════════

    component PowerProfileButton: RippleButton {
        required property int profile
        required property string profileIcon
        required property string label

        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: 56
        buttonRadius: root.radius

        readonly property bool isActive: PowerProfiles.profile === profile

        colBackground: isActive
            ? (root.abyssMode ? Qt.alpha(AbyssStyle.accent, 0.22) : Appearance.colors.colPrimary)
            : root.colBg
        colBackgroundHover: isActive
            ? (root.abyssMode ? Qt.alpha(AbyssStyle.accent, 0.30) : Appearance.colors.colPrimaryHover)
            : root.colBgHover

        onClicked: PowerProfiles.profile = profile

        contentItem: Item {
            anchors.fill: parent

            ColumnLayout {
                anchors.centerIn: parent
                width: Math.max(0, parent.width - 8)
                spacing: 2

                MaterialSymbol {
                    Layout.alignment: Qt.AlignHCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: profileIcon
                    iconSize: 20
                    fill: isActive ? 1 : 0
                    animateFill: true
                    color: isActive
                        ? (root.abyssMode
                            ? AbyssStyle.accent
                            : ColorUtils.ensureReadable(
                                Appearance.colors.colOnPrimary,
                                Appearance.colors.colPrimary,
                                5.0
                            ))
                        : root.colText
                }
                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignHCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: label
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: isActive ? Font.DemiBold : Font.Normal
                    elide: Text.ElideRight
                    color: isActive
                        ? (root.abyssMode
                            ? AbyssStyle.textColor
                            : ColorUtils.ensureReadable(
                                Appearance.colors.colOnPrimary,
                                Appearance.colors.colPrimary,
                                5.0
                            ))
                        : root.colTextSecondary
                }
            }
        }

        StyledToolTip {
            text: label + (isActive ? " (" + Translation.tr("Active") + ")" : "")
        }
    }

    component ActionTile: RippleButton {
        property string tileIcon: ""
        property string label: ""

        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: 56
        buttonRadius: root.radius

        colBackground: root.colBg
        colBackgroundHover: root.colBgHover

        contentItem: Item {
            anchors.fill: parent

            ColumnLayout {
                anchors.centerIn: parent
                width: Math.max(0, parent.width - 8)
                spacing: 2

                MaterialSymbol {
                    Layout.alignment: Qt.AlignHCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: tileIcon
                    iconSize: 20
                    color: root.colText
                }
                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignHCenter
                    horizontalAlignment: Text.AlignHCenter
                    text: label
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    color: root.colTextSecondary
                    elide: Text.ElideRight
                }
            }
        }
    }

    component ActionButton: RippleButton {
        property string btnIcon: ""
        property string label: ""

        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: 40
        buttonRadius: root.radius

        colBackground: root.abyssMode ? Qt.alpha(AbyssStyle.textColor, 0.035) : "transparent"
        colBackgroundHover: root.colBgHover

        contentItem: RowLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            spacing: 10

            MaterialSymbol {
                text: btnIcon
                iconSize: Appearance.font.pixelSize.normal
                color: root.colText
            }
            StyledText {
                text: label
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                elide: Text.ElideRight
                color: root.colText
            }
            MaterialSymbol {
                text: "chevron_right"
                iconSize: Appearance.font.pixelSize.small
                color: root.colTextSecondary
            }
        }
    }
}
