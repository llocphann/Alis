import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import QtQuick.Dialogs
import Quickshell
import Quickshell.Io
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.settings
import "../abyss/looks/AbyssLayout.js" as ModuleLayout

ContentPage {
    id: root

    // A launcher icon is a presentation MODE, not a paint-only toggle.
    // Turning it off unmounts the module and restores the legacy Edgebar.
    function unifiedLauncherIconShown(kind): bool {
        return ModuleLayout.unifiedLauncherMode(
            Config.options?.abyss?.modules, kind) === "module";
    }

    settingsPageIndex: 41
    settingsPageName: Translation.tr("Edgebars & Corners")

    SettingsTaskNavigator {
        showTabBar: false
        showIntro: false
        icon: "dock_to_right"
        title: Translation.tr("Edgebars & Corners")
        description: Translation.tr("Left & right edgebars, screen edge modules and corner triggers.")
        summary: Translation.tr("Edgebars · Corners")
    }

    SettingsCardSection {
        id: leftEdgebarCard
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        visible: true
        expanded: true
        icon: "dock_to_right"
        title: Translation.tr("Left edgebar")

        SettingsGroup {
            SettingsSwitch {
                id: quickNotesTimersIconToggle
                objectName: "abyssSettingsQuickNotesTimersIcon"
                buttonIcon: "sticky_note_2"
                text: Translation.tr("Convert to Screen Edge module")
                autoToggle: false
                checked: root.unifiedLauncherIconShown("notesTimers")
                // Supersedes legacy abyss.modules.iconVisibility.notesTimers
                // Off: remove this module hover and use Corner Edgebar.
                onToggledByUser: nextChecked => {
                    if (nextChecked !== root.unifiedLauncherIconShown("notesTimers"))
                        Config.setNestedValue("abyss.modules.notesTimersMode", nextChecked ? "module" : "edgebar");
                }
                StyledToolTip {
                    text: Translation.tr("Show Quick Notes & Timers icon on Screen Edge instead of Left Edgebar hover")
                }
            }

            SettingsDivider {}

            ContentSubsection {
                title: Translation.tr("Left Edgebar size")
                GridLayout {
                    Layout.fillWidth: true
                    columns: width >= 480 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 10
                    rowSpacing: 10

                    SettingsMetricControl {
                        icon: "width"
                        text: Translation.tr("Width")
                        from: 280
                        to: 720
                        stepSize: 10
                        currentValue: Config.options?.quickNotes?.popupWidth ?? 420
                        valueText: Math.round(liveValue) + " px"
                        onMoved: val => Config.setNestedValue("quickNotes.popupWidth", Math.round(val))
                    }
                    SettingsMetricControl {
                        icon: "height"
                        text: Translation.tr("Height")
                        from: 300
                        to: 640
                        stepSize: 10
                        currentValue: Config.options?.quickNotes?.popupHeight ?? 300
                        valueText: Math.round(liveValue) + " px"
                        onMoved: val => Config.setNestedValue("quickNotes.popupHeight", Math.round(val))
                    }
                }
                // contract: Config.setNestedValue("quickNotes.popupWidth",value) Config.setNestedValue("quickNotes.popupHeight",value)
            }

            SettingsDivider {}

            ConfigRow {
                uniform: true

                ConfigSpinBox {
                    Layout.fillWidth: true
                    icon: "timer"
                    text: Translation.tr("Hover delay (ms)")
                    enabled: !ModuleLayout.moduleOwnsCornerHover(
                        Config.options?.abyss?.modules,
                        Config.options?.panelFamily ?? "abyss",
                        "notesTimers")
                    from: 0
                    to: 1200
                    stepSize: 20
                    value: Config.options?.quickNotes?.hoverDelayMs ?? 220
                    onValueModified: value => Config.setNestedValue("quickNotes.hoverDelayMs", value)
                }

                ConfigSpinBox {
                    Layout.fillWidth: true
                    icon: "rounded_corner"
                    text: Translation.tr("Corner zone (px)")
                    enabled: !ModuleLayout.moduleOwnsCornerHover(
                        Config.options?.abyss?.modules,
                        Config.options?.panelFamily ?? "abyss",
                        "notesTimers")
                    from: 4
                    to: 48
                    stepSize: 1
                    value: Config.options?.quickNotes?.cornerSize ?? 14
                    onValueModified: value => Config.setNestedValue("quickNotes.cornerSize", value)
                }
            }
        }
    }

    SettingsCardSection {
        id: rightEdgebarCard
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        visible: true
        expanded: true
        icon: "dock_to_left"
        title: Translation.tr("Right edgebar")

        SettingsGroup {
            SettingsSwitch {
                id: notificationActivityIconToggle
                objectName: "abyssSettingsNotificationActivityIcon"
                buttonIcon: "notifications"
                text: Translation.tr("Convert to Screen Edge module")
                autoToggle: false
                checked: root.unifiedLauncherIconShown("notificationActivity")
                // Supersedes legacy abyss.modules.iconVisibility.notificationActivity
                // Off: remove this module hover and use Corner Edgebar.
                onToggledByUser: nextChecked => {
                    if (nextChecked !== root.unifiedLauncherIconShown("notificationActivity"))
                        Config.setNestedValue("abyss.modules.notificationActivityMode", nextChecked ? "module" : "edgebar");
                }
                StyledToolTip {
                    text: Translation.tr("Show Notifications & Activities icon on Screen Edge instead of Right Edgebar hover")
                }
            }

            SettingsDivider {}

            ContentSubsection {
                title: Translation.tr("Right Edgebar size")
                GridLayout {
                    Layout.fillWidth: true
                    columns: width >= 480 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 10
                    rowSpacing: 10

                    SettingsMetricControl {
                        icon: "width"
                        text: Translation.tr("Width")
                        from: 320
                        to: 760
                        stepSize: 10
                        currentValue: Config.options?.notificationCenter?.popupWidth ?? 420
                        valueText: Math.round(liveValue) + " px"
                        onMoved: val => Config.setNestedValue("notificationCenter.popupWidth", Math.round(val))
                    }
                    SettingsMetricControl {
                        icon: "height"
                        text: Translation.tr("Height")
                        from: 260
                        to: 900
                        stepSize: 10
                        currentValue: Config.options?.notificationCenter?.popupHeight ?? 560
                        valueText: Math.round(liveValue) + " px"
                        onMoved: val => Config.setNestedValue("notificationCenter.popupHeight", Math.round(val))
                    }
                }
                // contract: Config.setNestedValue("notificationCenter.popupWidth",value) Config.setNestedValue("notificationCenter.popupHeight",value)
            }

            SettingsDivider {}

            ConfigRow {
                uniform: true

                ConfigSpinBox {
                    Layout.fillWidth: true
                    icon: "timer"
                    text: Translation.tr("Hover delay (ms)")
                    enabled: !ModuleLayout.moduleOwnsCornerHover(
                        Config.options?.abyss?.modules,
                        Config.options?.panelFamily ?? "abyss",
                        "notificationActivity")
                    from: 0
                    to: 1200
                    stepSize: 20
                    value: Config.options?.notificationCenter?.hoverDelayMs ?? 220
                    onValueModified: value => Config.setNestedValue("notificationCenter.hoverDelayMs", value)
                }

                ConfigSpinBox {
                    Layout.fillWidth: true
                    icon: "rounded_corner"
                    text: Translation.tr("Corner zone (px)")
                    enabled: !ModuleLayout.moduleOwnsCornerHover(
                        Config.options?.abyss?.modules,
                        Config.options?.panelFamily ?? "abyss",
                        "notificationActivity")
                    from: 4
                    to: 48
                    stepSize: 1
                    value: Config.options?.notificationCenter?.cornerSize ?? 14
                    onValueModified: value => Config.setNestedValue("notificationCenter.cornerSize", value)
                }
            }
        }
    }

    SettingsCardSection {
        id: edgeAndCornerTriggersCard
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        visible: true
        expanded: true
        icon: "rounded_corner"
        title: Translation.tr("Edge & Corner Triggers")

        SettingsGroup {
            ContentSubsection {
                title: Translation.tr("Side edge open")
                tooltip: Translation.tr("Hover a side Screen Edge; enter the sidebar to keep it open.")

                ConfigRow {
                    uniform: true

                    SettingsSwitch {
                        buttonIcon: "dock_to_left"
                        text: Translation.tr("Hover screen edges")
                        checked: Config.options?.abyss?.sidebars?.hoverEnabled ?? true
                        onCheckedChanged: Config.setNestedValue("abyss.sidebars.hoverEnabled", checked)
                    }

                    ConfigSpinBox {
                        icon: "width"
                        text: Translation.tr("Trigger width (px)")
                        value: Config.options?.sidebar?.edgeOpen?.regionWidth ?? 2
                        from: 1
                        to: 12
                        stepSize: 1
                        enabled: Config.options?.abyss?.sidebars?.hoverEnabled ?? true
                        opacity: enabled ? 1 : 0.5
                        onValueChanged: Config.setNestedValue("sidebar.edgeOpen.regionWidth", value)
                    }
                }
            }

            SettingsDivider {}

            ContentSubsection {
                title: Translation.tr("Corner open")
                tooltip: Translation.tr("Open sidebars from screen corners.")

                ConfigRow {
                    uniform: true

                    SettingsSwitch {
                        buttonIcon: "check"
                        text: Translation.tr("Enable")
                        checked: Config.options?.sidebar?.cornerOpen?.enable ?? false
                        onCheckedChanged: Config.setNestedValue("sidebar.cornerOpen.enable", checked)
                    }

                    SettingsSwitch {
                        buttonIcon: "ads_click"
                        text: Translation.tr("Hover without click")
                        checked: Config.options?.sidebar?.cornerOpen?.clickless ?? false
                        onCheckedChanged: Config.setNestedValue("sidebar.cornerOpen.clickless", checked)
                    }
                }

                ConfigRow {
                    uniform: true

                    SettingsSwitch {
                        buttonIcon: "vertical_align_bottom"
                        text: Translation.tr("Place at bottom")
                        checked: Config.options?.sidebar?.cornerOpen?.bottom ?? false
                        onCheckedChanged: Config.setNestedValue("sidebar.cornerOpen.bottom", checked)
                        StyledToolTip {
                            text: Translation.tr("Place the corners to trigger at the bottom")
                        }
                    }

                    SettingsSwitch {
                        buttonIcon: "unfold_more_double"
                        text: Translation.tr("Value scroll")
                        checked: Config.options?.sidebar?.cornerOpen?.valueScroll ?? true
                        onCheckedChanged: Config.setNestedValue("sidebar.cornerOpen.valueScroll", checked)
                        StyledToolTip {
                            text: Translation.tr("Brightness and volume")
                        }
                    }
                }

                ConfigRow {
                    uniform: true

                    SettingsSwitch {
                        buttonIcon: "rounded_corner"
                        text: Translation.tr("Corner-end trigger")
                        enabled: !(Config.options?.sidebar?.cornerOpen?.clickless ?? false)
                        checked: Config.options?.sidebar?.cornerOpen?.clicklessCornerEnd ?? true
                        onCheckedChanged: Config.setNestedValue("sidebar.cornerOpen.clicklessCornerEnd", checked)
                    }

                    SettingsSwitch {
                        buttonIcon: "visibility"
                        text: Translation.tr("Visualize region")
                        checked: Config.options?.sidebar?.cornerOpen?.visualize ?? false
                        onCheckedChanged: Config.setNestedValue("sidebar.cornerOpen.visualize", checked)
                        StyledToolTip {
                            text: Translation.tr("Show a colored overlay indicating the corner trigger areas (debug)")
                        }
                    }
                }

                ConfigRow {
                    uniform: true

                    ConfigSpinBox {
                        icon: "arrow_range"
                        text: Translation.tr("Region width")
                        value: Config.options?.sidebar?.cornerOpen?.cornerRegionWidth ?? 250
                        from: 1
                        to: 300
                        stepSize: 1
                        onValueChanged: Config.setNestedValue("sidebar.cornerOpen.cornerRegionWidth", value)
                    }

                    ConfigSpinBox {
                        icon: "height"
                        text: Translation.tr("Region height")
                        value: Config.options?.sidebar?.cornerOpen?.cornerRegionHeight ?? 5
                        from: 1
                        to: 300
                        stepSize: 1
                        onValueChanged: Config.setNestedValue("sidebar.cornerOpen.cornerRegionHeight", value)
                    }
                }
            }
        }
    }
}
