import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.modules.settings
import qs.modules.common
import qs.modules.common.widgets

ContentPage {
    id: modulesPage
    settingsPageIndex: 10
    settingsPageName: "Shell & Interface"

    readonly property bool isAbyss: Config.options?.panelFamily === "abyss"
    readonly property bool isWaffle: Config.options?.panelFamily === "waffle"
    readonly property bool overlayModeEnabled: modulesPage.isWaffle
        ? !(Config.options?.waffles?.settings?.windowMode ?? false)
        : (Config.options?.settingsUi?.overlayMode ?? true)

    function isPanelEnabled(panelId: string): bool {
        return (Config.options?.enabledPanels ?? []).includes(panelId)
    }

    function setPanelEnabled(panelId: string, enabled: bool) {
        let panels = [...(Config.options?.enabledPanels ?? [])]
        const idx = panels.indexOf(panelId)

        if (enabled && idx === -1) {
            panels.push(panelId)
        } else if (!enabled && idx !== -1) {
            panels.splice(idx, 1)
        }

        Config.setNestedValue("enabledPanels", panels)
    }

    property string activeSection: "panels"

    function _normalizeSection(section) {
        const value = String(section || "").trim()
        if (value === "modules")
            return modulesPage.isAbyss ? "panels" : "modules"
        if (value === "interface" || value === "panels")
            return value
        return "panels"
    }

    function reconcileActiveSection(): void {
        const normalized = _normalizeSection(modulesPage.activeSection)
        if (modulesPage.activeSection !== normalized)
            modulesPage.activeSection = normalized
    }

    function activateSettingsSearchSection(section): void {
        modulesPage.activeSection = _normalizeSection(section)
    }

    onActiveSectionChanged: reconcileActiveSection()
    onIsAbyssChanged: reconcileActiveSection()
    Component.onCompleted: reconcileActiveSection()

    SettingsTaskNavigator {
        showTabBar: false
        showIntro: false
        icon: "extension"
        title: "Shell & Interface"
        description: Translation.tr("Manage modules, terminals and interface behavior.")
        summary: Translation.tr("Panel Style & Settings UI · Alt-Tab Switcher · Modules")
        currentValue: modulesPage.activeSection
        onSelected: value => modulesPage.activeSection = value
        options: [
            { displayName: Translation.tr("Panel Style & Settings UI"), icon: "extension", value: "panels" },
            { displayName: Translation.tr("Alt-Tab Window Switcher"), icon: "keyboard_tab", value: "interface" },
            { displayName: Translation.tr("Shell Modules"), icon: "dashboard", value: "modules" }
        ].filter(option => option.value !== "modules" || !modulesPage.isAbyss)
    }

    SettingsCardSection {
        id: panelStyleCard
        _preventBentoReparent: true
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        settingsTaskSection: "panels"
        visible: true
        expanded: true
        icon: "style"
        title: Translation.tr("Panel Style")

        SettingsGroup {
            id: panelStyleGroup

            // Architecture heading, selector & highlights
            ColumnLayout {
                id: panelStyleControlsCol
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignVCenter
                spacing: 10

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 3

                    StyledText {
                        Layout.fillWidth: true
                        text: Translation.tr("Active shell architecture")
                        color: Appearance.colors.colOnLayer1
                        font.pixelSize: Appearance.font.pixelSize.normal
                        font.weight: Font.DemiBold
                        wrapMode: Text.WordWrap
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: modulesPage.isWaffle
                            ? Translation.tr("Windows 11-inspired taskbar, Start Menu and Action Center.")
                            : Translation.tr("Connected Abyss perimeter frame, top bar and liquid dock.")
                        color: Appearance.colors.colSubtext
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        wrapMode: Text.WordWrap
                    }
                }

                ConfigSelectionArray {
                    id: panelStyleSelector
                    Layout.fillWidth: true
                    fillWidthSegments: true
                    currentValue: Config.options?.panelFamily ?? "abyss"
                    onSelected: newValue => Quickshell.execDetached([Quickshell.shellPath("scripts/alis"), "panelFamily", "set", newValue])
                    options: [
                        {
                            displayName: "Abyss",
                            icon: "water",
                            value: "abyss"
                        },
                        {
                            displayName: "Waffle",
                            icon: "window",
                            value: "waffle"
                        }
                    ]
                }

                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    spacing: 5

                    Repeater {
                        model: modulesPage.isWaffle
                            ? [
                                { icon: "dock_to_bottom", text: Translation.tr("Centered taskbar with Start Menu and system tray") },
                                { icon: "dashboard_customize", text: Translation.tr("Action Center quick toggles and notification drawer") },
                                { icon: "view_carousel", text: Translation.tr("Task View workspace switcher and widget board") }
                            ]
                            : [
                                { icon: "waves", text: Translation.tr("Seamless perimeter frame with live edgebar waves") },
                                { icon: "dock_to_bottom", text: Translation.tr("Integrated liquid dock, sidebars and top status bar") },
                                { icon: "layers", text: Translation.tr("Embedded live-preview Settings inside the shell") }
                            ]

                        delegate: RowLayout {
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 8

                            MaterialSymbol {
                                Layout.alignment: Qt.AlignVCenter
                                text: modelData.icon
                                iconSize: 15
                                color: Appearance.colors.colPrimary
                            }

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: modelData.text
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                                elide: Text.ElideRight
                                maximumLineCount: 1
                            }
                        }
                    }
                }
            }
        }
    }

    SettingsCardSection {
        id: settingsUiCard
        _preventBentoReparent: true
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        settingsTaskSection: "panels"
        visible: true
        expanded: true
        icon: "web_asset"
        title: Translation.tr("Settings UI")

        SettingsGroup {
            id: settingsUiGroup
            StyledText {
                visible: !modulesPage.isAbyss
                Layout.fillWidth: true
                text: Translation.tr("Overlay opens Settings above the shell for live previews.")
                color: Appearance.colors.colOnSurfaceVariant
                font.pixelSize: Appearance.font.pixelSize.small
                wrapMode: Text.WordWrap
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: (!modulesPage.isAbyss && width >= Math.round(520 * Appearance.fontSizeScale)) ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 14
                rowSpacing: 6

                SettingsSwitch {
                    visible: !modulesPage.isAbyss
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "layers"
                    text: Translation.tr("Overlay mode (live preview)")
                    checked: modulesPage.overlayModeEnabled
                    autoToggle: false
                    onToggledByUser: nextChecked => {
                        if (modulesPage.isWaffle) {
                            Config.setNestedValues({
                                "waffles.settings.windowMode": !nextChecked,
                                "settingsUi.overlayMode": nextChecked
                            })
                        } else {
                            Config.setNestedValue("settingsUi.overlayMode", nextChecked)
                        }
                    }
                    StyledToolTip {
                        text: Translation.tr("Overlay replaces the separate Settings window. Restart required.")
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "notifications"
                    text: Translation.tr("Shell reload toasts")
                    checked: Config.options?.reloadToasts?.enable ?? true
                    autoToggle: false
                    onToggledByUser: nextChecked => Config.setNestedValue("reloadToasts.enable", nextChecked)
                }
            }

            SettingsDivider {
                visible: !modulesPage.isAbyss
            }

            ContentSubsection {
                visible: !modulesPage.isAbyss
                title: Translation.tr("Overlay layout")
                enabled: modulesPage.overlayModeEnabled

                ConfigSelectionArray {
                    fillWidthSegments: true
                    currentValue: Config.options?.settingsUi?.overlayStyle ?? "rail"
                    options: [
                        { displayName: Translation.tr("Nav rail"), icon: "view_sidebar", value: "rail" },
                        { displayName: Translation.tr("Focus"), icon: "grid_view", value: "focus" }
                    ]
                    onSelected: value => Config.setNestedValue("settingsUi.overlayStyle", value)
                }

                StyledText {
                    Layout.fillWidth: true
                    text: (Config.options?.settingsUi?.overlayStyle ?? "rail") === "focus"
                        ? Translation.tr("One page at a time: a grid of every settings page, then the page you pick, full width. Escape steps back.")
                        : Translation.tr("A persistent flat tab rail beside the page you are editing.")
                    color: Appearance.colors.colSubtext
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    wrapMode: Text.WordWrap
                }
            }

            SettingsDivider {
                visible: !modulesPage.isAbyss
            }

            ContentSubsection {
                visible: !modulesPage.isAbyss
                title: Translation.tr("Overlay appearance")
                enabled: modulesPage.overlayModeEnabled

                ConfigRow {
                    uniform: true

                    ConfigSpinBox {
                        icon: "blur_on"
                        text: Translation.tr("Backdrop blur (%)")
                        from: 0
                        to: 100
                        stepSize: 10
                        value: Config.options?.settingsUi?.overlayAppearance?.backdropBlur ?? 0
                        onValueModified: value => Config.setNestedValue("settingsUi.overlayAppearance.backdropBlur", value)
                        StyledToolTip {
                            text: Translation.tr("Blur wallpaper behind Settings; 0 disables the effect.")
                        }
                    }

                    ConfigSpinBox {
                        icon: "water"
                        text: Translation.tr("Background dim (%)")
                        from: 0
                        to: 80
                        stepSize: 5
                        value: Config.options?.settingsUi?.overlayAppearance?.scrimDim ?? 35
                        onValueModified: value => Config.setNestedValue("settingsUi.overlayAppearance.scrimDim", value)
                        StyledToolTip {
                            text: Translation.tr("How dark the backdrop behind the Settings panel should be (0 = transparent, 80 = very dark)")
                        }
                    }
                }
            }

            Rectangle {
                visible: !modulesPage.isAbyss
                Layout.fillWidth: true
                Layout.preferredHeight: modeHintRow.implicitHeight + 16
                radius: Appearance.rounding.small
                color: Appearance.colors.colSurfaceContainerLow
                border.width: 1
                border.color: Appearance.colors.colLayer0Border

                RowLayout {
                    id: modeHintRow
                    anchors {
                        fill: parent
                        margins: 8
                    }
                    spacing: 8

                    MaterialSymbol {
                        text: modulesPage.overlayModeEnabled ? "layers" : "open_in_new"
                        iconSize: Appearance.font.pixelSize.huge
                        color: Appearance.colors.colPrimary
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 2

                        StyledText {
                            text: modulesPage.overlayModeEnabled
                                ? Translation.tr("Overlay mode")
                                : Translation.tr("Window mode")
                            font {
                                pixelSize: Appearance.font.pixelSize.small
                                weight: Font.Medium
                            }
                            color: Appearance.colors.colOnSurface
                        }
                        StyledText {
                            Layout.fillWidth: true
                            text: modulesPage.overlayModeEnabled
                                ? Translation.tr("Settings will open as a floating panel over the shell. Press Esc or click outside to close.")
                                : Translation.tr("Settings will open as a separate application window (current behavior).")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: Appearance.colors.colSubtext
                            wrapMode: Text.WordWrap
                        }
                    }
                }
            }
        }
    }

    InterfaceConfig {
        id: embeddedInterfaceSection
        objectName: "modulesInterfaceSection"
        embedded: true
        showAllIiSections: !modulesPage.isAbyss
        settingsPageIndex: modulesPage.settingsPageIndex
        activeSection: "tools"
        visible: true
        Layout.fillWidth: true
        Layout.topMargin: SettingsMaterialPreset.pageSpacing
    }

    // ==================== WAFFLE ====================
    SettingsCardSection {
        _preventBentoReparent: true
        settingsTaskSection: "modules"
        visible: modulesPage.isWaffle
        expanded: true
        icon: "window"
        title: Translation.tr("Waffle Core")

        SettingsGroup {
            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("Primary Windows 11-style panels and desktop overlays")
                color: Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smaller
                wrapMode: Text.WordWrap
            }

            GridLayout {
                id: waffleCoreGrid
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 410 ? 2 : 1
                uniformCellWidths: columns === 2
                columnSpacing: 10
                rowSpacing: 6

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "toolbar"
                    text: Translation.tr("Taskbar")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wBar")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wBar", nextChecked)
                    StyledToolTip { text: Translation.tr("Windows 11 style taskbar with app icons and system tray") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "wallpaper"
                    text: Translation.tr("Background")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wBackground")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wBackground", nextChecked)
                    StyledToolTip { text: Translation.tr("Desktop wallpaper") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "grid_view"
                    text: Translation.tr("Start Menu")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wStartMenu")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wStartMenu", nextChecked)
                    StyledToolTip { text: Translation.tr("Windows 11 style start menu with search and pinned apps (Super+Space)") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "toggle_on"
                    text: Translation.tr("Action Center")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wActionCenter")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wActionCenter", nextChecked)
                    StyledToolTip { text: Translation.tr("Quick settings panel with toggles and sliders") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "notifications"
                    text: Translation.tr("Notification Center")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wNotificationCenter")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wNotificationCenter", nextChecked)
                    StyledToolTip { text: Translation.tr("Notification panel with calendar") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "notifications_active"
                    text: Translation.tr("Notification Popups")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wNotificationPopup")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wNotificationPopup", nextChecked)
                    StyledToolTip { text: Translation.tr("Toast notifications that appear on screen (Windows 11 style)") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "volume_up"
                    text: Translation.tr("OSD")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wOnScreenDisplay")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wOnScreenDisplay", nextChecked)
                    StyledToolTip { text: Translation.tr("On-screen display for volume and brightness") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "widgets"
                    text: Translation.tr("Widgets Panel")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wWidgets")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wWidgets", nextChecked)
                    StyledToolTip { text: Translation.tr("Windows 11 style widgets sidebar") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "view_carousel"
                    text: Translation.tr("Task View")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wTaskView")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wTaskView", nextChecked)
                    StyledToolTip { text: Translation.tr("Workspace and open-window overview") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "layers"
                    text: Translation.tr("Waffle Backdrop")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wBackdrop")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wBackdrop", nextChecked)
                    StyledToolTip { text: Translation.tr("Backdrop layer behind Waffle overview") }
                }

                SettingsSwitch {
                    Layout.columnSpan: waffleCoreGrid.columns
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "rounded_corner"
                    text: Translation.tr("Screen Corners")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("iiScreenCorners")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("iiScreenCorners", nextChecked)
                    StyledToolTip { text: Translation.tr("Hot-corner triggers along screen edges") }
                }
            }
        }
    }

    SettingsCardSection {
        _preventBentoReparent: true
        settingsTaskSection: "modules"
        visible: modulesPage.isWaffle
        expanded: true
        icon: "share"
        title: Translation.tr("Shared Modules")

        SettingsGroup {
            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("Supporting modules used alongside Waffle")
                color: Appearance.colors.colSubtext
                font.pixelSize: Appearance.font.pixelSize.smaller
                wrapMode: Text.WordWrap
            }

            GridLayout {
                id: waffleSharedGrid
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 410 ? 2 : 1
                uniformCellWidths: columns === 2
                columnSpacing: 10
                rowSpacing: 6

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "search"
                    text: Translation.tr("Overview")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("iiOverview")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("iiOverview", nextChecked)
                    StyledToolTip { text: Translation.tr("Workspace grid (used by Start Menu)") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "lock"
                    text: Translation.tr("Lock Screen")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wLock")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wLock", nextChecked)
                    StyledToolTip { text: Translation.tr("Custom lock screen with clock and password input") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "power_settings_new"
                    text: Translation.tr("Session Screen")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wSessionScreen")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wSessionScreen", nextChecked)
                    StyledToolTip { text: Translation.tr("Power menu: lock, logout, suspend, reboot, shutdown") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "admin_panel_settings"
                    text: Translation.tr("Polkit Agent")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("wPolkit")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("wPolkit", nextChecked)
                    StyledToolTip { text: Translation.tr("Password prompt for administrative actions") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "screenshot_region"
                    text: Translation.tr("Region Selector")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("iiRegionSelector")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("iiRegionSelector", nextChecked)
                    StyledToolTip { text: Translation.tr("Screen capture, OCR text extraction, color picker") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "image"
                    text: Translation.tr("Wallpaper Selector")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("iiWallpaperSelector")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("iiWallpaperSelector", nextChecked)
                    StyledToolTip { text: Translation.tr("File picker for changing wallpaper") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "keyboard"
                    text: Translation.tr("Cheatsheet")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("iiCheatsheet")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("iiCheatsheet", nextChecked)
                    StyledToolTip { text: Translation.tr("Keyboard shortcuts reference overlay") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "keyboard_alt"
                    text: Translation.tr("On-Screen Keyboard")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("iiOnScreenKeyboard")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("iiOnScreenKeyboard", nextChecked)
                    StyledToolTip { text: Translation.tr("Virtual keyboard for touch input") }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.preferredWidth: 1
                    Layout.minimumWidth: 0
                    buttonIcon: "content_paste"
                    text: Translation.tr("Clipboard History")
                    autoToggle: false
                    checked: modulesPage.isPanelEnabled("iiClipboard")
                    onToggledByUser: nextChecked => modulesPage.setPanelEnabled("iiClipboard", nextChecked)
                    StyledToolTip { text: Translation.tr("Clipboard manager with history") }
                }
            }
        }
    }
}
