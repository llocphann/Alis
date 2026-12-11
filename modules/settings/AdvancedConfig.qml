import QtQuick
import QtQuick.Layouts
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

ContentPage {
    id: root
    settingsPageIndex: 8
    settingsPageName: Translation.tr("Advanced")

    property bool cavaControlsReady: false
    property string activeSection: "color"
    property real extraBottomHeight: 0
    readonly property real naturalGridHeight: advancedTwoColumnGrid.columns === 2
        ? Math.max(appColorGenCard.naturalCardImplicitHeight, cavaSpectrumCard.naturalCardImplicitHeight)
        : (appColorGenCard.naturalCardImplicitHeight + advancedTwoColumnGrid.rowSpacing + cavaSpectrumCard.naturalCardImplicitHeight)
    readonly property string _legacyGpuMonitorHint: Translation.tr("On hybrid laptops, GPU polling can wake the dGPU; disabling pins Qt to iGPU after restart.")
    Component.onCompleted: Qt.callLater(() => root.cavaControlsReady = true)

    SettingsTaskNavigator {
        visible: !root.embedded
        showTabBar: false
        icon: "construction"
        title: Translation.tr("Advanced")
        description: Translation.tr("Color-generation controls and runtime diagnostics.")
        summary: Translation.tr("Color generation · Cava & spectrum")
        currentValue: root.activeSection
        onSelected: value => root.activeSection = value
        options: [
            { displayName: Translation.tr("Color"), icon: "colors", value: "color" }
        ]
    }

    function setCavaValue(path, value, regenerateStandalone): void {
        if (!root.cavaControlsReady)
            return
        Config.setNestedValue(path, value)
        if (regenerateStandalone)
            colorRegenTimer.restart()
    }

    function resetCavaDefaults(): void {
        if (!root.cavaControlsReady)
            return
        Config.setNestedValues({
            "appearance.cava.colorSource": "theme",
            "appearance.cava.gradientCount": 8,
            "appearance.cava.sensitivity": 100,
            "appearance.cava.bars": 0,
            "appearance.cava.framerate": 30,
            "appearance.cava.stereo": true,
            "appearance.cava.waveOpacity": 30,
            "bar.cava.width": 120,
            "bar.cava.barSpacing": 2,
        })
        colorRegenTimer.restart()
    }

    function setAppThemingValue(path, nextChecked): void {
        Config.setNestedValue(path, nextChecked)
        colorRegenTimer.restart()
    }

    function setVsCodeEditorEnabled(editorKey, nextChecked): void {
        const wt = Config.options?.appearance?.wallpaperTheming
        const masterOn = wt?.enableVSCode ?? true
        const codeOn = editorKey === "code" ? nextChecked : (masterOn && (wt?.vscodeEditors?.code ?? true))
        const codiumOn = editorKey === "codium" ? nextChecked : (masterOn && (wt?.vscodeEditors?.codium ?? true))
        const antigravityOn = editorKey === "antigravity" ? nextChecked : (masterOn && (wt?.vscodeEditors?.antigravity ?? true))
        Config.setNestedValues({
            "appearance.wallpaperTheming.vscodeEditors.code": codeOn,
            "appearance.wallpaperTheming.vscodeEditors.codium": codiumOn,
            "appearance.wallpaperTheming.vscodeEditors.antigravity": antigravityOn,
            "appearance.wallpaperTheming.enableVSCode": codeOn || codiumOn || antigravityOn
        })
        colorRegenTimer.restart()
    }

    Timer {
        id: colorRegenTimer
        interval: 350  // Reduced for faster terminal and app color previews
        onTriggered: ThemeService.regenerateAutoTheme("live-config")
    }

    GridLayout {
        id: advancedTwoColumnGrid
        objectName: "advancedTwoColumnGrid"
        Layout.fillWidth: true
        columns: 1
        uniformCellWidths: true
        columnSpacing: 14
        rowSpacing: SettingsMaterialPreset.pageSpacing

        SettingsCardSection {
            id: appColorGenCard
            _preventBentoReparent: true
            Layout.preferredWidth: 1
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            settingsTaskSection: "color"
            visible: true
            expanded: true
            icon: "colors"
            title: Translation.tr("App Color Generation")

            SettingsGroup {
                GridLayout {
                    id: appColorSwitchGrid
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 460 ? 2 : 1
                    uniformCellWidths: columns === 2
                    columnSpacing: 16
                    rowSpacing: 6

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        buttonIcon: "hardware"
                        text: Translation.tr("Shell & utilities")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableAppsAndShell ?? true
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enableAppsAndShell", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Generate colors for GTK apps, fuzzel, and other utilities from wallpaper")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        buttonIcon: "tv_options_input_settings"
                        text: Translation.tr("Qt apps")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableQtApps ?? true
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enableQtApps", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Generate colors for Qt/KDE apps (requires Shell & utilities)")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        buttonIcon: "chat"
                        text: Translation.tr("Vesktop/Discord")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableVesktop ?? true
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enableVesktop", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Generate Discord theme from wallpaper colors (requires Vesktop with system24 theme)")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        buttonIcon: "music_note"
                        text: Translation.tr("Spotify (Spicetify)")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableSpicetify ?? false
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enableSpicetify", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Generate and apply a Spicetify theme from wallpaper colors")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "sports_esports"
                        text: Translation.tr("Steam (Millennium)")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableSteam ?? false
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enableSteam", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Apply Material You colors to Steam via Millennium Material-Theme")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "music_note"
                        text: Translation.tr("Pear Desktop (YouTube Music)")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enablePearDesktop ?? true
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enablePearDesktop", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Apply Material You colors to YouTube Music Desktop App")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "code"
                        text: Translation.tr("Zed editor")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableZed ?? true
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enableZed", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Generate Zed editor theme from wallpaper colors")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "code"
                        text: Translation.tr("VSCode")
                        autoToggle: false
                        checked: (Config.options?.appearance?.wallpaperTheming?.enableVSCode ?? true)
                            && (Config.options?.appearance?.wallpaperTheming?.vscodeEditors?.code ?? true)
                        onToggledByUser: nextChecked => root.setVsCodeEditorEnabled("code", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Generate and auto-apply Material You theme for VSCode")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "code"
                        text: Translation.tr("VSCodium")
                        autoToggle: false
                        checked: (Config.options?.appearance?.wallpaperTheming?.enableVSCode ?? true)
                            && (Config.options?.appearance?.wallpaperTheming?.vscodeEditors?.codium ?? true)
                        onToggledByUser: nextChecked => root.setVsCodeEditorEnabled("codium", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Generate and auto-apply Material You theme for VSCodium")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "code"
                        text: Translation.tr("Antigravity")
                        autoToggle: false
                        checked: (Config.options?.appearance?.wallpaperTheming?.enableVSCode ?? true)
                            && (Config.options?.appearance?.wallpaperTheming?.vscodeEditors?.antigravity ?? true)
                        onToggledByUser: nextChecked => root.setVsCodeEditorEnabled("antigravity", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Generate and auto-apply Material theme for Antigravity editor")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "code"
                        text: Translation.tr("OpenAI Codex")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableCodex ?? true
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enableCodex", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Generate and auto-apply theme for OpenAI Codex CLI")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "code"
                        text: Translation.tr("Claude (CLI & Desktop)")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableClaude ?? true
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enableClaude", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Generate and auto-apply theme for Claude Code CLI and Claude Desktop")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "neurology"
                        text: Translation.tr("LM Studio")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableLmStudio ?? true
                        onToggledByUser: nextChecked => {
                            root.setAppThemingValue("appearance.wallpaperTheming.enableLmStudio", nextChecked)
                            if (!nextChecked)
                                Quickshell.execDetached(["/usr/bin/bash", Directories.scriptsPath + "/colors/modules/85-lm-studio.sh", "--disable"])
                        }
                        StyledToolTip {
                            text: Translation.tr("Apply Material You colors to LM Studio desktop app")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "language"
                        text: Translation.tr("Web browsers")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableChrome ?? true
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enableChrome", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Auto-apply wallpaper Material You colors to Zen Browser, Brave, Vivaldi, Chrome, Chromium, Edge, and Firefox (live Zen/Firefox extension available at http://127.0.0.1:43821)")
                        }
                    }
                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "code"
                        text: Translation.tr("OpenCode")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableOpenCode ?? false
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enableOpenCode", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Apply wallpaper-derived theme to OpenCode AI editor")
                        }
                    }
                    SettingsSwitch {
                        Layout.columnSpan: appColorSwitchGrid.columns
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        buttonIcon: "code"
                        text: Translation.tr("Neovim / LazyVim")
                        autoToggle: false
                        checked: Config.options?.appearance?.wallpaperTheming?.enableNeovim ?? false
                        onToggledByUser: nextChecked => root.setAppThemingValue("appearance.wallpaperTheming.enableNeovim", nextChecked)
                        StyledToolTip {
                            text: Translation.tr("Generate Neovim/LazyVim theme at ~/.config/nvim/lua/plugins/neovim.lua.")
                        }
                    }
                }

                ContentSubsection {
                    visible: Config.options?.appearance?.wallpaperTheming?.enableSpicetify ?? false
                    title: Translation.tr("Spotify theme")
                    tooltip: Translation.tr("Choose the Spicetify layout while keeping Alis wallpaper colors")

                    ConfigSelectionArray {
                        fillWidthSegments: true
                        currentValue: Config.options?.appearance?.wallpaperTheming?.spicetifyTheme ?? "Alis"
                        onSelected: newValue => {
                            if (!root.cavaControlsReady)
                                return
                            if (newValue === (Config.options?.appearance?.wallpaperTheming?.spicetifyTheme ?? "Alis"))
                                return
                            Config.setNestedValue("appearance.wallpaperTheming.spicetifyTheme", newValue)
                            colorRegenTimer.restart()
                        }
                        options: [
                            { displayName: Translation.tr("Sleek"), value: "Alis" },
                            { displayName: Translation.tr("Text (TUI)"), value: "AlisTUI" }
                        ]
                    }
                }
            }
        }

        SettingsCardSection {
            id: cavaSpectrumCard
            _preventBentoReparent: true
            Layout.preferredWidth: 1
            Layout.fillWidth: true
            Layout.alignment: Qt.AlignTop
            settingsTaskSection: "color"
            visible: true
            expanded: true
            icon: "equalizer"
            title: Translation.tr("Cava & Spectrum Options")

            SettingsGroup {
                RowLayout {
                    id: cavaActionRow
                    Layout.fillWidth: true
                    spacing: 8

                    SettingsSwitch {
                        id: cavaSwitch
                        Layout.fillWidth: true
                        buttonIcon: "equalizer"
                        text: Translation.tr("Theme standalone Cava")
                        checked: Config.options?.appearance?.wallpaperTheming?.enableCava ?? false
                        onCheckedChanged: root.setCavaValue(
                            "appearance.wallpaperTheming.enableCava", checked, true)
                        StyledToolTip {
                            text: Translation.tr("Manage ~/.config/cava/config; internal visualizers stay independent.")
                        }
                    }

                    RippleButton {
                        id: resetCavaButton
                        Layout.preferredHeight: 30
                        implicitWidth: resetCavaRow.implicitWidth + 20
                        buttonRadius: Appearance.rounding.small
                        colBackground: Appearance.colors.colLayer2
                        colBackgroundHover: Appearance.colors.colLayer2Hover
                        onClicked: root.resetCavaDefaults()
                        contentItem: Item {
                            Row {
                                id: resetCavaRow
                                anchors.centerIn: parent
                                spacing: 5
                                MaterialSymbol {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: "restart_alt"
                                    iconSize: 15
                                    color: Appearance.colors.colOnLayer1
                                }
                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: Translation.tr("Reset to defaults")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: Appearance.colors.colOnLayer1
                                }
                            }
                        }
                    }
                }

                ConfigSelectionArray {
                    fillWidthSegments: true
                    currentValue: Config.options?.appearance?.cava?.colorSource ?? "theme"
                    onSelected: newValue => root.setCavaValue(
                        "appearance.cava.colorSource", newValue, true)
                    options: [
                        { displayName: Translation.tr("Theme palette"), value: "theme" },
                        { displayName: Translation.tr("Vibrant (saturated)"), value: "vibrant" },
                        { displayName: Translation.tr("Album cover"), value: "cover" },
                    ]
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 5

                    Repeater {
                        model: CavaTheme.visualizerColors

                        Rectangle {
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.preferredHeight: 8
                            radius: height / 2
                            color: modelData
                        }
                    }
                }

                SettingsNote {
                    icon: (Config.options?.appearance?.cava?.colorSource ?? "theme") === "cover"
                        ? "album" : "palette"
                    text: {
                        const source = Config.options?.appearance?.cava?.colorSource ?? "theme"
                        if (source === "vibrant")
                            return Translation.tr("Internal visualizers use a higher-saturation palette with wider hue separation. Standalone cava is regenerated too.")
                        if (source === "cover")
                            return CavaTheme.coverPaletteAvailable
                                ? Translation.tr("Using colors extracted live from the active album artwork.")
                                : Translation.tr("Waiting for active album artwork; the theme palette is used as a safe fallback.")
                        return Translation.tr("Internal visualizers use the current primary, secondary and tertiary theme colors.")
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    columns: width >= 540 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns === 2
                    columnSpacing: 14
                    rowSpacing: 8

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        icon: "gradient"
                        text: Translation.tr("Gradient colors")
                        value: Config.options?.appearance?.cava?.gradientCount ?? 8
                        from: 1
                        to: 8
                        onValueChanged: root.setCavaValue(
                            "appearance.cava.gradientCount", value, true)
                        StyledToolTip {
                            text: Translation.tr("Use one color for a solid spectrum, or up to eight gradient stops")
                        }
                    }

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        icon: "hearing"
                        text: Translation.tr("Sensitivity")
                        value: Config.options?.appearance?.cava?.sensitivity ?? 100
                        from: 1
                        to: 500
                        stepSize: 10
                        onValueChanged: root.setCavaValue(
                            "appearance.cava.sensitivity", value, true)
                        StyledToolTip {
                            text: Translation.tr("Audio sensitivity (higher = more reactive)")
                        }
                    }

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        icon: "bar_chart"
                        text: Translation.tr("Bars")
                        value: Config.options?.appearance?.cava?.bars ?? 0
                        from: 0
                        to: 200
                        stepSize: 8
                        onValueChanged: root.setCavaValue(
                            "appearance.cava.bars", value, true)
                        StyledToolTip {
                            text: Translation.tr("Number of frequency data points (0 = auto)")
                        }
                    }

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        icon: "speed"
                        text: Translation.tr("Framerate")
                        value: Config.options?.appearance?.cava?.framerate ?? 30
                        from: 30
                        to: 165
                        stepSize: 5
                        onValueChanged: root.setCavaValue(
                            "appearance.cava.framerate", value, true)
                        StyledToolTip {
                            text: Translation.tr("Target refresh rate for the visualizer")
                        }
                    }

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        icon: "opacity"
                        text: Translation.tr("Wave opacity")
                        value: Config.options?.appearance?.cava?.waveOpacity ?? 30
                        from: 5
                        to: 100
                        stepSize: 5
                        onValueChanged: root.setCavaValue(
                            "appearance.cava.waveOpacity", value, false)
                        StyledToolTip {
                            text: Translation.tr("Shared wave fill opacity; bar spectrum has its own setting.")
                        }
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        buttonIcon: "headphones"
                        text: Translation.tr("Stereo")
                        checked: Config.options?.appearance?.cava?.stereo ?? true
                        onCheckedChanged: root.setCavaValue(
                            "appearance.cava.stereo", checked, true)
                        StyledToolTip {
                            text: Translation.tr("Split visualizer into left/right channels")
                        }
                    }

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        icon: "width_normal"
                        text: Translation.tr("Equalizer width")
                        value: Config.options?.bar?.cava?.width ?? 120
                        from: 48
                        to: 480
                        stepSize: 8
                        onValueChanged: root.setCavaValue(
                            "bar.cava.width", value, false)
                        StyledToolTip {
                            text: Translation.tr("Width of the Cava Equalizer module on the Bar / Screen Edge (px)")
                        }
                    }

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        icon: "space_bar"
                        text: Translation.tr("Bar spacing")
                        value: Config.options?.bar?.cava?.barSpacing ?? 2
                        from: 1
                        to: 6
                        stepSize: 1
                        onValueChanged: root.setCavaValue(
                            "bar.cava.barSpacing", value, false)
                        StyledToolTip {
                            text: Translation.tr("Gap between equalizer bars inside the module (px)")
                        }
                    }
                }
            }
        }
    }
}
