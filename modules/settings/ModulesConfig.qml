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

    readonly property bool isAbyss: true
    readonly property bool overlayModeEnabled: Config.options?.settingsUi?.overlayMode ?? true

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
        summary: Translation.tr("Settings UI · Alt-Tab Switcher")
        currentValue: modulesPage.activeSection
        onSelected: value => modulesPage.activeSection = value
        options: [
            { displayName: Translation.tr("Settings UI"), icon: "web_asset", value: "panels" },
            { displayName: Translation.tr("Alt-Tab Window Switcher"), icon: "keyboard_tab", value: "interface" },
            { displayName: Translation.tr("Shell Modules"), icon: "dashboard", value: "modules" }
        ].filter(option => option.value !== "modules" || !modulesPage.isAbyss)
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
                        Config.setNestedValue("settingsUi.overlayMode", nextChecked)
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
        showAllIiSections: false
        settingsPageIndex: modulesPage.settingsPageIndex
        activeSection: "tools"
        visible: true
        Layout.fillWidth: true
        Layout.topMargin: SettingsMaterialPreset.pageSpacing
    }
}
