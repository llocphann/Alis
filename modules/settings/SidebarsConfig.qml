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

ContentPage {
    id: root

    function _log(...args): void {
        if (Quickshell.env("QS_DEBUG") === "1") console.log(...args);
    }

    settingsPageIndex: embedded ? 2 : 23
    settingsPageName: Translation.tr("Sidebars")

    property bool isIiActive: true
    property string activeSection: "left_right"

    SettingsTaskNavigator {
        showTabBar: false
        showIntro: false
        icon: "side_navigation"
        title: Translation.tr("Sidebars")
        description: Translation.tr("Left and right sidebar layout, widgets, default tab, and sliders.")
        summary: Translation.tr("Left & Right Sidebars")
        currentValue: root.activeSection
        onSelected: value => root.activeSection = value
        options: [
            { displayName: Translation.tr("Left & Right Sidebars"), icon: "side_navigation", value: "left_right" }
        ]
    }

    component SidebarSize: ContentSubsection {
        id: sizing
        required property string role
        readonly property var state: ShellLayoutController.currentState(role, "")
        readonly property string currentSizeMode: (sizing.state?.sizeMode ?? "full") === "custom" ? "custom" : "fit"

        ConfigSelectionArray {
            objectName: "sidebarHeightMode_" + sizing.role
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            fillWidthSegments: true
            currentValue: sizing.currentSizeMode
            options: [
                { displayName: Translation.tr("Auto"), icon: "fit_screen", value: "fit" },
                { displayName: Translation.tr("Custom"), icon: "tune", value: "custom" }
            ]
            onSelected: newValue => {
                ShellLayoutController.setProperty(sizing.role, "sizeMode", newValue, "")
                if (newValue === "custom" && sizing.role === "featureSidebar")
                    Config.setNestedValue("sidebar.collapseWidgetsTab", false)
            }
        }

        GridLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            columns: width >= 480 * Appearance.fontSizeScale ? 2 : 1
            uniformCellWidths: columns > 1
            columnSpacing: 10
            rowSpacing: 10

            SettingsMetricControl {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.minimumWidth: 0
                icon: "width"
                text: Translation.tr("Width")
                from: 320
                to: 900
                stepSize: 10
                currentValue: sizing.state.width
                valueText: Math.round(liveValue) + " px"
                onMoved: val => ShellLayoutController.setProperty(sizing.role, "thickness", Math.round(val), "")
            }
            SettingsMetricControl {
                Layout.fillWidth: true
                Layout.preferredWidth: 1
                Layout.minimumWidth: 0
                opacity: sizing.currentSizeMode === "custom" ? 1.0 : 0.72
                icon: "height"
                text: Translation.tr("Height")
                from: 320
                to: 2160
                stepSize: 10
                currentValue: sizing.state.customHeight
                valueText: Math.round(liveValue) + " px"
                onMoved: val => {
                    if (sizing.state.sizeMode !== "custom") {
                        ShellLayoutController.setProperty(sizing.role, "sizeMode", "custom", "");
                        if (sizing.role === "featureSidebar")
                            Config.setNestedValue("sidebar.collapseWidgetsTab", false);
                    }
                    ShellLayoutController.setProperty(sizing.role, "height", Math.round(val), "");
                }
                StyledToolTip {
                    extraVisibleCondition: sizing.currentSizeMode !== "custom"
                    text: Translation.tr("Drag to switch to custom height")
                }
            }
        }
    }

    SettingsCardSection {
        id: leftSidebarCard
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        visible: root.isIiActive
        expanded: true
        icon: "first_page"
        title: Translation.tr("Left sidebar")

        SettingsGroup {
            SidebarSize { role: "featureSidebar"; title: "Left Sidebar size" }

            SettingsDivider {}

            ContentSubsection {
                title: Translation.tr("Left Sidebar")
                tooltip: Translation.tr("Choose which tabs appear in the left sidebar")

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 860 ? 3 : (width >= 420 ? 2 : 1)
                    uniformCellWidths: columns > 1
                    columnSpacing: 22
                    rowSpacing: 6

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "translate"
                        text: Translation.tr("Translator")
                        checked: Config.options.sidebar?.translator?.enable ?? false
                        onCheckedChanged: Config.setNestedValue("sidebar.translator.enable", checked)
                        StyledToolTip {
                            text: Translation.tr("Translate text between languages")
                        }
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "newspaper"
                        text: Translation.tr("News")
                        checked: Config.options.sidebar?.news?.enable ?? true
                        onCheckedChanged: Config.setNestedValue("sidebar.news.enable", checked)
                        StyledToolTip {
                            text: Translation.tr("Local and topic headlines from Google News")
                        }
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "build"
                        text: Translation.tr("Tools")
                        checked: Config.options.sidebar?.tools?.enable ?? false
                        onCheckedChanged: Config.setNestedValue("sidebar.tools.enable", checked)
                        StyledToolTip {
                            text: Translation.tr("Niri debug options and quick actions")
                        }
                    }
                }
            }
        }
    }

    SettingsCardSection {
        id: rightSidebarCard
        Layout.fillWidth: true
        Layout.alignment: Qt.AlignTop
        visible: root.isIiActive
        expanded: true
        icon: "last_page"
        title: Translation.tr("Right sidebar")

        SettingsGroup {
            SidebarSize { role: "systemSidebar"; title: "Right Sidebar size" }

            SettingsDivider {}

            ContentSubsection {
                id: rightSidebarWidgets
                title: Translation.tr("Widgets")
                tooltip: Translation.tr("Toggle which widgets appear in the right sidebar")

                readonly property var defaults: ["calculator", "sysmon"]

                function isEnabled(widgetId) {
                    return (Config.options?.sidebar?.right?.enabledWidgets ?? defaults).includes(widgetId)
                }

                function setWidget(widgetId, active) {
                    _log(`[RightSidebar] setWidget(${widgetId}, ${active})`)
                    let current = [...(Config.options?.sidebar?.right?.enabledWidgets ?? defaults)]
                    _log(`[RightSidebar] Current widgets:`, JSON.stringify(current))

                    const index = current.indexOf(widgetId)
                    // includes() uses SameValueZero while indexOf() uses strict
                    // equality. Preserve the old malformed NaN behavior without
                    // repeating a full membership scan for normal widget ids.
                    const included = index !== -1
                        || (widgetId !== widgetId && current.includes(widgetId))

                    if (active && !included) {
                        current.push(widgetId)
                        Config.setNestedValue("sidebar.right.enabledWidgets", current)
                    } else if (!active && included) {
                        current.splice(index, 1)
                        Config.setNestedValue("sidebar.right.enabledWidgets", current)
                        if (String(Config.options?.sidebar?.right?.defaultTab ?? "").trim() === widgetId)
                            Config.setNestedValue("sidebar.right.defaultTab", "")
                    }
                }

                ConfigRow {
                    uniform: true
                    SettingsSwitch {
                        buttonIcon: "calculate"
                        text: Translation.tr("Calculator")
                        Component.onCompleted: checked = rightSidebarWidgets.isEnabled("calculator")
                        onClicked: {
                            rightSidebarWidgets.setWidget("calculator", checked)
                        }
                    }

                    SettingsSwitch {
                        buttonIcon: "monitor_heart"
                        text: Translation.tr("System Monitor")
                        Component.onCompleted: checked = rightSidebarWidgets.isEnabled("sysmon")
                        onClicked: {
                            rightSidebarWidgets.setWidget("sysmon", checked)
                        }
                    }
                }
            }

            SettingsDivider {}

            ContentSubsection {
                id: rightSidebarDefaultTab
                title: Translation.tr("Default tab")
                tooltip: Translation.tr("Tab shown when opening the right sidebar")

                readonly property var enabledWidgets: Config.options?.sidebar?.right?.enabledWidgets ?? rightSidebarWidgets.defaults
                readonly property var tabOptions: {
                    const opts = [
                        { displayName: Translation.tr("Remember last"), icon: "history", value: "" },
                        { displayName: Translation.tr("Controls"), icon: "tune", value: "controls" },
                    ]
                    if (enabledWidgets.includes("calculator"))
                        opts.push({ displayName: Translation.tr("Calculator"), icon: "calculate", value: "calculator" })
                    if (enabledWidgets.includes("sysmon"))
                        opts.push({ displayName: Translation.tr("System Monitor"), icon: "monitor_heart", value: "sysmon" })
                    return opts
                }
                readonly property string currentDefaultTab: {
                    const raw = String(Config.options?.sidebar?.right?.defaultTab ?? "").trim()
                    return tabOptions.some(item => item.value === raw) ? raw : ""
                }

                ConfigSelectionArray {
                    objectName: "rightSidebarDefaultTabSelector"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    fillWidthSegments: true
                    currentValue: rightSidebarDefaultTab.currentDefaultTab
                    options: rightSidebarDefaultTab.tabOptions
                    onSelected: value => Config.setNestedValue("sidebar.right.defaultTab", String(value ?? ""))
                }
            }

            SettingsDivider {}

            ContentSubsection {
                title: Translation.tr("Sliders")
                tooltip: Translation.tr("Choose which sliders appear in the right sidebar")

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 860 ? 3 : (width >= 420 ? 2 : 1)
                    uniformCellWidths: columns > 1
                    columnSpacing: 22
                    rowSpacing: 6

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "brightness_6"
                        text: Translation.tr("Brightness")
                        checked: Config.options.sidebar.quickSliders.showBrightness
                        onCheckedChanged: {
                            if (checked && !(Config.options?.sidebar?.quickSliders?.enable ?? true))
                                Config.setNestedValue("sidebar.quickSliders.enable", true);
                            Config.setNestedValue("sidebar.quickSliders.showBrightness", checked);
                        }
                        StyledToolTip {
                            text: Translation.tr("Show brightness slider")
                        }
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "volume_up"
                        text: Translation.tr("Volume")
                        checked: Config.options.sidebar.quickSliders.showVolume
                        onCheckedChanged: {
                            if (checked && !(Config.options?.sidebar?.quickSliders?.enable ?? true))
                                Config.setNestedValue("sidebar.quickSliders.enable", true);
                            Config.setNestedValue("sidebar.quickSliders.showVolume", checked);
                        }
                        StyledToolTip {
                            text: Translation.tr("Show volume slider")
                        }
                    }

                    SettingsSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "mic"
                        text: Translation.tr("Microphone")
                        checked: Config.options.sidebar.quickSliders.showMic
                        onCheckedChanged: {
                            if (checked && !(Config.options?.sidebar?.quickSliders?.enable ?? true))
                                Config.setNestedValue("sidebar.quickSliders.enable", true);
                            Config.setNestedValue("sidebar.quickSliders.showMic", checked);
                        }
                        StyledToolTip {
                            text: Translation.tr("Show microphone input level slider")
                        }
                    }
                }
            }
        }
    }
}
