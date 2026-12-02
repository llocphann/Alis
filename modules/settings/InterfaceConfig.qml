import QtQuick
import QtQuick.Layouts
import QtQuick.Controls
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss.settings

ContentPage {
    id: root

    function _log(...args): void {
        if (Quickshell.env("QS_DEBUG") === "1") console.log(...args);
    }

    settingsPageIndex: 5
    settingsPageName: Translation.tr("Panels")

    property bool isIiActive: Config.options?.panelFamily !== "waffle"
    readonly property bool isAbyss: (Config.options?.panelFamily ?? "abyss") === "abyss"
    property bool showAllIiSections: false
    property real notificationsCardMinHeight: 0
    readonly property real notificationsCardImplicitHeight: notificationsCard.naturalCardImplicitHeight
    property string activeSection: "tools"
    readonly property string _legacyTimezoneCopy: Translation.tr("No timezones yet; add or reorder regional suggestions.")

    SettingsTaskNavigator {
        visible: !root.embedded
        showTabBar: true
        showIntro: false
        icon: "bottom_app_bar"
        title: Translation.tr("Panels")
        description: Translation.tr("Panels, notifications and window switcher.")
        summary: Translation.tr("Notifications · Alt-Tab switcher")
        currentValue: root.activeSection
        onSelected: value => root.activeSection = value
        options: [
            { displayName: Translation.tr("Alt-Tab Window Switcher"), icon: "keyboard_tab", value: "tools" },
            { displayName: Translation.tr("Notifications & Center"), icon: "notifications", value: "notifications" }
        ]
    }

    SettingsCardSection {
        id: notificationsCard
        settingsTaskSection: "notifications"
        Layout.fillWidth: true
        visible: root.activeSection === "notifications" || ((!root.embedded || root.showAllIiSections) && !root.isAbyss)
        expanded: true
        icon: "notifications"
        title: Translation.tr("Notifications")

            SettingsGroup {
                ContentSubsectionLabel {
                    text: Translation.tr("Transient notifications")
                }

                SettingsPresetRow {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    icon: "av_timer"
                    text: Translation.tr("Timeout (ms)")
                    from: 1000
                    to: 30000
                    stepSize: 500
                    value: Config.options?.notifications?.timeoutNormal ?? 7000
                    displayValue: (liveValue / 1000).toFixed(1) + " s"
                    presets: [
                        { label: "3s", value: 3000 },
                        { label: "5s", value: 5000 },
                        { label: "8s", value: 8000 },
                        { label: "15s", value: 15000 }
                    ]
                    onMoved: value => Config.setNestedValue("notifications.timeoutNormal", Math.round(value))
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 500 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 12
                    rowSpacing: 10

                    SettingsMetricControl {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        icon: "hourglass_bottom"
                        text: Translation.tr("Low timeout (ms)")
                        from: 1000
                        to: 30000
                        stepSize: 500
                        unit: " ms"
                        currentValue: Config.options?.notifications?.timeoutLow ?? 5000
                        onMoved: value => Config.setNestedValue("notifications.timeoutLow", Math.round(value))
                    }

                    SettingsMetricControl {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        icon: "schedule"
                        text: Translation.tr("Max popup lifetime (ms)")
                        from: 5000
                        to: 120000
                        stepSize: 1000
                        unit: " ms"
                        currentValue: Config.options?.notifications?.maxPopupLifetime ?? 30000
                        onMoved: value => Config.setNestedValue("notifications.maxPopupLifetime", Math.round(value))
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 660 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 12
                    rowSpacing: 8

                    ConfigSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "do_not_disturb_on"
                        text: Translation.tr("Do Not Disturb")
                        checked: Config.options?.notifications?.silent ?? false
                        onCheckedChanged: Config.setNestedValue("notifications.silent", checked)
                        StyledToolTip {
                            text: Translation.tr("Silence incoming popup toasts while keeping alerts in history")
                        }
                    }

                    ConfigSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "timer"
                        text: Translation.tr("Ignore app timeout")
                        checked: Config.options?.notifications?.ignoreAppTimeout ?? false
                        onCheckedChanged: Config.setNestedValue("notifications.ignoreAppTimeout", checked)
                        StyledToolTip {
                            text: Translation.tr("Always use your timeout settings instead of app-defined ones")
                        }
                    }

                    ConfigSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "bedtime"
                        text: Translation.tr("Quiet hours")
                        checked: Config.options?.notifications?.quietHours?.enable ?? false
                        onCheckedChanged: Config.setNestedValue("notifications.quietHours.enable", checked)
                        StyledToolTip {
                            text: Translation.tr("Silence daily popups; notifications remain in history.")
                        }
                    }

                    ConfigSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "notifications_off"
                        text: Translation.tr("Hide wallpaper upscale notification")
                        checked: Config.options?.background?.hideUpscaleNotification ?? false
                        onCheckedChanged: Config.setNestedValue("background.hideUpscaleNotification", checked)
                        StyledToolTip {
                            text: Translation.tr("Don't show notification when wallpaper resolution is lower than screen")
                        }
                    }
                }

                Rectangle {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: Config.options?.notifications?.quietHours?.enable ?? false
                    implicitHeight: quietHoursFlow.implicitHeight + 16
                    radius: 10
                    color: SettingsMaterialPreset.controlSurface
                    border.width: 1
                    border.color: SettingsMaterialPreset.controlBorderColor

                    Flow {
                        id: quietHoursFlow
                        anchors {
                            left: parent.left
                            right: parent.right
                            verticalCenter: parent.verticalCenter
                            leftMargin: 12
                            rightMargin: 12
                        }
                        spacing: 10

                        StyledText {
                            height: 36
                            verticalAlignment: Text.AlignVCenter
                            text: Translation.tr("From")
                            color: SettingsMaterialPreset.textColor
                        }
                        MaterialTextField {
                            width: 92
                            text: Config.options?.notifications?.quietHours?.start ?? "22:00"
                            onEditingFinished: {
                                if (/^([01]?\d|2[0-3]):[0-5]\d$/.test(text))
                                    Config.setNestedValue("notifications.quietHours.start", text);
                                else
                                    text = Config.options?.notifications?.quietHours?.start ?? "22:00";
                            }
                        }
                        StyledText {
                            height: 36
                            verticalAlignment: Text.AlignVCenter
                            text: Translation.tr("to")
                            color: SettingsMaterialPreset.textColor
                        }
                        MaterialTextField {
                            width: 92
                            text: Config.options?.notifications?.quietHours?.end ?? "08:00"
                            onEditingFinished: {
                                if (/^([01]?\d|2[0-3]):[0-5]\d$/.test(text))
                                    Config.setNestedValue("notifications.quietHours.end", text);
                                else
                                    text = Config.options?.notifications?.quietHours?.end ?? "08:00";
                            }
                        }
                    }
                }

                SettingsMetricControl {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: Config.options?.panelFamily !== "abyss"
                    icon: "vertical_align_top"
                    text: Translation.tr("Margin (px)")
                    from: 0
                    to: 100
                    stepSize: 1
                    unit: " px"
                    currentValue: Config.options?.notifications?.edgeMargin ?? 4
                    onMoved: value => Config.setNestedValue("notifications.edgeMargin", Math.round(value))
                    StyledToolTip {
                        text: Translation.tr("Spacing between notifications and the screen edge/anchor")
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Anchor")
                    visible: Config.options?.panelFamily !== "abyss"

                    ConfigSelectionArray {
                        fillWidthSegments: true
                        currentValue: Config.options?.notifications?.position ?? "topRight"
                        onSelected: newValue => Config.setNestedValue("notifications.position", newValue)
                        options: [
                            { displayName: Translation.tr("Top Right"), icon: "north_east", value: "topRight" },
                            { displayName: Translation.tr("Top Left"), icon: "north_west", value: "topLeft" },
                            { displayName: Translation.tr("Bottom Right"), icon: "south_east", value: "bottomRight" },
                            { displayName: Translation.tr("Bottom Left"), icon: "south_west", value: "bottomLeft" }
                        ]
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Notification position")
                    visible: !root.embedded && Config.options?.panelFamily === "abyss"
                    AbyssPositionSettings {
                        kind: "notifications"
                        allowedKinds: ["notifications"]
                    }
                }

                SettingsDivider {}

                ContentSubsectionLabel {
                    text: Translation.tr("Notification center")
                }

                NoticeBox {
                    Layout.fillWidth: true
                    visible: Config.options?.panelFamily !== "abyss"
                    materialIcon: "south_east"
                    text: Translation.tr("Hover bottom-right for history; assigned compositor hot corners take priority.")
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: Config.options?.panelFamily !== "abyss"
                    columns: width >= 480 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 12
                    rowSpacing: 8

                    ConfigSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "notifications"
                        text: Translation.tr("Enable notification center")
                        checked: Config.options?.notificationCenter?.enable ?? true
                        onCheckedChanged: Config.setNestedValue("notificationCenter.enable", checked)
                    }

                    ConfigSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "south_east"
                        text: Translation.tr("Open on bottom-right hover")
                        checked: Config.options?.notificationCenter?.hoverEnable ?? true
                        enabled: Config.options?.notificationCenter?.enable ?? true
                        opacity: enabled ? 1 : 0.5
                        onCheckedChanged: Config.setNestedValue("notificationCenter.hoverEnable", checked)
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 480 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    visible: Config.options?.panelFamily !== "abyss"
                    columnSpacing: 12
                    rowSpacing: 10

                    SettingsMetricControl {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        icon: "hourglass"
                        text: Translation.tr("Hover delay (ms)")
                        from: 0
                        to: 1200
                        stepSize: 20
                        unit: " ms"
                        currentValue: Config.options?.notificationCenter?.hoverDelayMs ?? 220
                        enabled: (Config.options?.notificationCenter?.enable ?? true)
                            && (Config.options?.notificationCenter?.hoverEnable ?? true)
                        onMoved: value => Config.setNestedValue("notificationCenter.hoverDelayMs", value)
                    }

                    SettingsMetricControl {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        icon: "select"
                        text: Translation.tr("Corner hit size (px)")
                        from: 4
                        to: 48
                        stepSize: 1
                        unit: " px"
                        currentValue: Config.options?.notificationCenter?.cornerSize ?? 14
                        enabled: (Config.options?.notificationCenter?.enable ?? true)
                            && (Config.options?.notificationCenter?.hoverEnable ?? true)
                        onMoved: value => Config.setNestedValue("notificationCenter.cornerSize", value)
                    }
                }

                SettingsMetricControl {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    visible: Config.options?.panelFamily !== "abyss"
                    icon: "timer"
                    text: Translation.tr("Close grace (ms)")
                    from: 0
                    to: 1200
                    stepSize: 20
                    unit: " ms"
                    currentValue: Config.options?.notificationCenter?.closeGraceMs ?? 280
                    enabled: root.isAbyss
                        || ((Config.options?.notificationCenter?.enable ?? true)
                            && (Config.options?.notificationCenter?.hoverEnable ?? true))
                    onMoved: value => Config.setNestedValue("notificationCenter.closeGraceMs", value)
                    StyledToolTip {
                        text: Translation.tr("Keeps the center open briefly while the pointer moves between the corner and popup.")
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 480 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    visible: Config.options?.panelFamily !== "abyss"
                    columnSpacing: 12
                    rowSpacing: 10

                    SettingsMetricControl {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        icon: "width"
                        text: Translation.tr("Popup width (px)")
                        from: 320
                        to: 760
                        stepSize: 20
                        unit: " px"
                        currentValue: Config.options?.notificationCenter?.popupWidth ?? 420
                        enabled: Config.options?.notificationCenter?.enable ?? true
                        onMoved: value => Config.setNestedValue("notificationCenter.popupWidth", value)
                    }

                    SettingsMetricControl {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        icon: "height"
                        text: Translation.tr("Popup height (px)")
                        from: 260
                        to: 900
                        stepSize: 20
                        unit: " px"
                        currentValue: Config.options?.notificationCenter?.popupHeight ?? 560
                        enabled: Config.options?.notificationCenter?.enable ?? true
                        onMoved: value => Config.setNestedValue("notificationCenter.popupHeight", value)
                    }
                }

                GridLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    columns: width >= 660 * Appearance.fontSizeScale ? 2 : 1
                    uniformCellWidths: columns > 1
                    columnSpacing: 12
                    rowSpacing: 8

                    ConfigSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "done_all"
                        text: Translation.tr("Mark read when opened")
                        autoToggle: false
                        checked: Config.options?.notificationCenter?.markReadOnOpen ?? true
                        enabled: root.isAbyss || (Config.options?.notificationCenter?.enable ?? true)
                        onToggledByUser: checked => Config.setNestedValue("notificationCenter.markReadOnOpen", checked)
                        StyledToolTip {
                            text: Translation.tr("Mark history read and retract matching toasts (shared read flag).")
                        }
                    }

                    ConfigSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        visible: Config.options?.panelFamily !== "abyss"
                        buttonIcon: "fullscreen"
                        text: Translation.tr("Allow over fullscreen apps")
                        autoToggle: false
                        checked: Config.options?.notificationCenter?.allowInFullscreen ?? false
                        enabled: Config.options?.notificationCenter?.enable ?? true
                        onToggledByUser: checked => Config.setNestedValue("notificationCenter.allowInFullscreen", checked)
                    }

                    ConfigSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "priority_high"
                        text: Translation.tr("Keep critical alerts open")
                        checked: (Config.options?.notifications?.timeoutCritical ?? 0) === 0
                        onCheckedChanged: Config.setNestedValue("notifications.timeoutCritical", checked ? 0 : 15000)
                        StyledToolTip {
                            text: Translation.tr("Require manual dismissal for critical urgency notifications")
                        }
                    }

                    ConfigSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "volume_up"
                        text: Translation.tr("Notification chime")
                        checked: Config.options?.sounds?.notifications ?? true
                        onCheckedChanged: Config.setNestedValue("sounds.notifications", checked)
                    }

                    ConfigSwitch {
                        Layout.fillWidth: true
                        Layout.preferredWidth: 1
                        Layout.minimumWidth: 0
                        buttonIcon: "sync"
                        text: Translation.tr("Auto-sync badge with popup list")
                        checked: !(Config.options?.notifications?.useLegacyCounter ?? true)
                        onCheckedChanged: Config.setNestedValue("notifications.useLegacyCounter", !checked)
                        StyledToolTip {
                            text: Translation.tr("Sync badges with live popup count, including externally cleared alerts; off uses manual count.")
                        }
                    }
                }

                ContentSubsection {
                    visible: Config.options?.panelFamily !== "abyss"
                    title: Translation.tr("On-screen display (OSD)")

                    GridLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        columns: width >= 480 * Appearance.fontSizeScale ? 2 : 1
                        uniformCellWidths: columns > 1
                        columnSpacing: 12
                        rowSpacing: 10

                        ConfigSwitch {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Layout.minimumWidth: 0
                            buttonIcon: "music_note"
                            text: Translation.tr("Media OSD")
                            checked: Config.options?.osd?.mediaEnabled ?? true
                            onCheckedChanged: Config.setNestedValue("osd.mediaEnabled", checked)
                        }

                        SettingsMetricControl {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 1
                            Layout.minimumWidth: 0
                            icon: "av_timer"
                            text: Translation.tr("Timeout (ms)")
                            from: 500
                            to: 5000
                            stepSize: 100
                            unit: " ms"
                            currentValue: Config.options?.osd?.timeout ?? 1500
                            onMoved: value => Config.setNestedValue("osd.timeout", Math.round(value))
                        }
                    }
                }

                RippleButtonWithIcon {
                    Layout.fillWidth: true
                    visible: Config.options?.panelFamily !== "abyss"
                    materialIcon: "preview"
                    mainText: GlobalStates.notificationCenterExplicitOpen
                        ? Translation.tr("Close notification center")
                        : Translation.tr("Preview notification center")
                    enabled: GlobalStates.notificationCenterAvailable
                    onClicked: GlobalStates.toggleNotificationCenter("")
                    StyledToolTip {
                        text: GlobalStates.notificationCenterAvailable
                            ? Translation.tr("Open the center on its resolved output without moving the pointer to the corner.")
                            : Translation.tr("Enable the Material Screen Corners panel to preview this surface.")
                    }
                }
            }
        }

    SettingsCardSection {
        settingsTaskSection: "tools"
        Layout.fillWidth: true
        visible: root.isIiActive && root.activeSection === "tools"
        expanded: true
        icon: "keyboard_tab"
        title: Translation.tr("Alt-Tab Behavior & Animation")

            SettingsGroup {
                StyledText {
                    visible: root.isAbyss
                    Layout.fillWidth: true
                    text: Translation.tr("Abyss cycles windows directly without a visual overlay.")
                    color: Appearance.colors.colSubtext
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    wrapMode: Text.WordWrap
                }

                SettingsSwitch {
                    visible: !root.isAbyss
                    enabled: (Config.options?.altSwitcher?.preset ?? "default") !== "skew"
                    buttonIcon: "visibility_off"
                    text: Translation.tr("No visual UI (cycle windows only)")
                    checked: (Config.options?.altSwitcher?.preset ?? "default") === "skew"
                        ? false
                        : (Config.options?.altSwitcher?.noVisualUi ?? false)
                    onCheckedChanged: Config.setNestedValue("altSwitcher.noVisualUi", checked)
                }

                SettingsSwitch {
                    buttonIcon: "history"
                    text: Translation.tr("Most recently used first")
                    checked: Config.options?.altSwitcher?.useMostRecentFirst ?? true
                    onCheckedChanged: Config.setNestedValue("altSwitcher.useMostRecentFirst", checked)
                }

                SettingsSwitch {
                    visible: !root.isAbyss
                    buttonIcon: "overview_key"
                    text: Translation.tr("Show Niri overview while switching")
                    checked: Config.options?.altSwitcher?.showOverviewWhileSwitching ?? false
                    onCheckedChanged: Config.setNestedValue("altSwitcher.showOverviewWhileSwitching", checked)
                }

                SettingsSwitch {
                    visible: !root.isAbyss
                    buttonIcon: "movie"
                    text: Translation.tr("Enable slide animation")
                    checked: Config.options?.altSwitcher?.enableAnimation ?? true
                    onCheckedChanged: Config.setNestedValue("altSwitcher.enableAnimation", checked)
                }

                ConfigRow {
                    visible: !root.isAbyss
                    uniform: true

                    ConfigSpinBox {
                        icon: "speed"
                        text: Translation.tr("Animation duration (ms)")
                        value: Config.options?.altSwitcher?.animationDurationMs ?? 200
                        from: 0
                        to: 1000
                        stepSize: 25
                        onValueChanged: Config.setNestedValue("altSwitcher.animationDurationMs", value)
                    }

                    ConfigSpinBox {
                        icon: "hourglass_top"
                        text: Translation.tr("Auto-hide delay (ms)")
                        value: Config.options?.altSwitcher?.autoHideDelayMs ?? 500
                        from: 50
                        to: 2000
                        stepSize: 50
                        onValueChanged: Config.setNestedValue("altSwitcher.autoHideDelayMs", value)
                    }
                }
            }
        }

    SettingsCardSection {
        settingsTaskSection: "tools"
        Layout.fillWidth: true
        visible: root.isIiActive && !root.isAbyss && root.activeSection === "tools"
        expanded: true
        icon: "styler"
        title: Translation.tr("Alt-Tab Appearance & Layout")

            SettingsGroup {
                ConfigSelectionArray {
                    fillWidthSegments: true
                    options: [
                        { displayName: Translation.tr("Default (sidebar)"), icon: "side_navigation", value: "default" },
                        { displayName: Translation.tr("List (centered)"), icon: "list", value: "list" },
                        { displayName: Translation.tr("Skew previews"), icon: "view_in_ar", value: "skew" }
                    ]
                    currentValue: Config.options?.altSwitcher?.preset ?? "default"
                    onSelected: (newValue) => {
                        Config.setNestedValue("altSwitcher.preset", newValue);
                        Config.setNestedValue("altSwitcher.noVisualUi", false);
                    }
                }

                SettingsSwitch {
                    buttonIcon: "colors"
                    text: Translation.tr("Tint app icons")
                    checked: Config.options?.altSwitcher?.monochromeIcons ?? false
                    onCheckedChanged: Config.setNestedValue("altSwitcher.monochromeIcons", checked)
                }

                ConfigRow {
                    uniform: true

                    ConfigSpinBox {
                        icon: "opacity"
                        text: Translation.tr("Background opacity (%)")
                        value: Math.round((Config.options?.altSwitcher?.backgroundOpacity ?? 0.9) * 100)
                        from: 10
                        to: 100
                        stepSize: 5
                        onValueChanged: Config.setNestedValue("altSwitcher.backgroundOpacity", value / 100)
                    }

                    ConfigSpinBox {
                        icon: "blur_on"
                        text: Translation.tr("Blur amount (%)")
                        value: Math.round((Config.options?.altSwitcher?.blurAmount ?? 0.4) * 100)
                        from: 0
                        to: 100
                        stepSize: 5
                        onValueChanged: Config.setNestedValue("altSwitcher.blurAmount", value / 100)
                    }
                }

                ContentSubsection {
                    title: Translation.tr("Layout & alignment")

                    SettingsSwitch {
                        enabled: (Config.options?.altSwitcher?.preset ?? "default") !== "list"
                            && (Config.options?.altSwitcher?.preset ?? "default") !== "skew"
                        buttonIcon: "view_compact"
                        text: Translation.tr("Compact horizontal style (icons only)")
                        checked: Config.options?.altSwitcher?.compactStyle ?? false
                        onCheckedChanged: Config.setNestedValue("altSwitcher.compactStyle", checked)
                    }

                    ConfigSelectionArray {
                        fillWidthSegments: true
                        enabled: !(Config.options?.altSwitcher?.compactStyle ?? false)
                            && (Config.options?.altSwitcher?.preset ?? "default") !== "list"
                            && (Config.options?.altSwitcher?.preset ?? "default") !== "skew"
                        currentValue: Config.options?.altSwitcher?.panelAlignment ?? "right"
                        onSelected: newValue => Config.setNestedValue("altSwitcher.panelAlignment", newValue)
                        options: [
                            { displayName: Translation.tr("Align to right edge"), icon: "align_horizontal_right", value: "right" },
                            { displayName: Translation.tr("Center on screen"), icon: "align_horizontal_center", value: "center" }
                        ]
                    }
                }
            }
        }
}
