import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets

ContentPage {
    id: root

    settingsPageIndex: 29
    settingsPageName: Translation.tr("Overview")

    SettingsTaskNavigator {
        visible: !root.embedded
        showTabBar: false
        showIntro: false
        icon: "overview_key"
        title: Translation.tr("Overview")
        description: Translation.tr("Workspace hover triggers, grid geometry, and preview appearance.")
        summary: Translation.tr("Trigger & Grid · Appearance")
    }

    SettingsCardSection {
        id: overviewTriggerGridCard
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        visible: true
        expanded: true
        icon: "overview_key"
        title: Translation.tr("Overview Trigger & Grid")

        SettingsGroup {
            // contract: Translation.tr("Grid layout")
            ContentSubsection {
                title: Translation.tr("Grid layout")

                ConfigRow {
                    uniform: true

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        icon: "splitscreen_bottom"
                        text: Translation.tr("Rows")
                        value: Config.options?.overview?.rows ?? 1
                        from: 1
                        to: 6
                        stepSize: 1
                        onValueChanged: Config.setNestedValue("overview.rows", value)
                    }

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        icon: "splitscreen_right"
                        text: Translation.tr("Columns")
                        value: Config.options?.overview?.columns ?? 5
                        from: 1
                        to: 8
                        stepSize: 1
                        onValueChanged: Config.setNestedValue("overview.columns", value)
                    }
                }

                ConfigRow {
                    uniform: true

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        icon: "loupe"
                        text: Translation.tr("% scale")
                        value: Math.round((Config.options?.overview?.scale ?? 0.17) * 100)
                        from: 5
                        to: 50
                        stepSize: 1
                        onValueChanged: Config.setNestedValue("overview.scale", value / 100)
                    }

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        icon: "grid_3x3"
                        text: Translation.tr("Gap (px)")
                        value: Config.options?.overview?.workspaceSpacing ?? 5
                        from: 0
                        to: 32
                        stepSize: 1
                        onValueChanged: Config.setNestedValue("overview.workspaceSpacing", value)
                    }
                }

                SettingsDivider {}

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 460 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 14
                    rowSpacing: 8

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "ads_click"
                        text: Translation.tr("Keep open on click")
                        checked: Config.options?.overview?.keepOverviewOpenOnWindowClick ?? true
                        onCheckedChanged: Config.setNestedValue("overview.keepOverviewOpenOnWindowClick", checked)
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "highlight_mouse_cursor"
                        text: Translation.tr("Hover popup")
                        // contract: Translation.tr("Workspace hover popup")
                        autoToggle: false
                        checked: Config.options?.overview?.workspaceHover?.enable ?? true
                        onToggledByUser: nextChecked => Config.setNestedValue("overview.workspaceHover.enable", nextChecked)
                    }
                }
            }
        }
    }

    SettingsCardSection {
        id: overviewAppearanceCard
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        visible: true
        expanded: true
        icon: "preview"
        title: Translation.tr("Overview Appearance")

        SettingsGroup {
            ContentSubsection {
                title: Translation.tr("Content & appearance")

                ConfigRow {
                    uniform: true

                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "preview"
                        text: Translation.tr("Window previews")
                        checked: Config.options?.overview?.showPreviews !== false
                        onCheckedChanged: Config.setNestedValue("overview.showPreviews", checked)
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "looks_one"
                        text: Translation.tr("Workspace numbers")
                        checked: Config.options?.overview?.showWorkspaceNumbers ?? false
                        onCheckedChanged: Config.setNestedValue("overview.showWorkspaceNumbers", checked)
                    }
                }

                ConfigRow {
                    uniform: true

                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "center_focus_strong"
                        text: Translation.tr("Center app icons")
                        checked: Config.options?.overview?.centerIcons ?? true
                        onCheckedChanged: Config.setNestedValue("overview.centerIcons", checked)
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        buttonIcon: "blur_on"
                        text: Translation.tr("Blur wallpaper")
                        checked: Config.options?.overview?.backgroundBlurEnable !== false
                        onCheckedChanged: Config.setNestedValue("overview.backgroundBlurEnable", checked)
                    }
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    buttonIcon: "animation"
                    text: Translation.tr("Focus animations")
                    checked: Config.options?.overview?.focusAnimationEnable ?? true
                    onCheckedChanged: Config.setNestedValue("overview.focusAnimationEnable", checked)
                }

                SettingsDivider {}

                ConfigRow {
                    uniform: true

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        icon: "opacity"
                        text: Translation.tr("Dim (%)")
                        // contract: Translation.tr("Workspace dim (%)")
                        value: Config.options?.overview?.backgroundDim ?? 35
                        from: 0
                        to: 80
                        stepSize: 5
                        onValueChanged: Config.setNestedValue("overview.backgroundDim", value)
                    }

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        icon: "padding"
                        text: Translation.tr("Tile gap (px)")
                        // contract: Translation.tr("Window margin (px)")
                        value: Config.options?.overview?.windowTileMargin ?? 6
                        from: 0
                        to: 24
                        stepSize: 1
                        onValueChanged: Config.setNestedValue("overview.windowTileMargin", value)
                    }
                }

                ConfigRow {
                    uniform: true

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        icon: "mouse"
                        text: Translation.tr("Scroll steps")
                        value: Config.options?.overview?.scrollWorkspaceSteps ?? 2
                        from: 1
                        to: 10
                        stepSize: 1
                        onValueChanged: Config.setNestedValue("overview.scrollWorkspaceSteps", value)
                    }

                    ConfigSpinBox {
                        Layout.fillWidth: true
                        icon: "motion_photos_on"
                        text: Translation.tr("Focus (ms)")
                        // contract: Translation.tr("Focus motion (ms)")
                        value: Config.options?.overview?.focusAnimationDurationMs ?? 180
                        from: 60
                        to: 400
                        stepSize: 20
                        onValueChanged: Config.setNestedValue("overview.focusAnimationDurationMs", value)
                    }
                }
            }
        }
    }
}
