pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import QtQuick.Window
import Qt5Compat.GraphicalEffects as GE
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.settingsRegistry
import qs.modules.abyss.looks
import "../../dashboard/DashboardLayout.js" as DashboardLayout
import "../../dashboard/DashboardPagePolicy.js" as PagePolicy
import "../../dashboard/DashboardCustomTabPolicy.js" as TabPolicy

// Per-surface 1:1 tonal Skeleton Shimmer loading surface shared by Abyss hosts,
// Settings pages, Dashboard, Utilities, and Alis-Intergration plugins.
// - Balanced / Performance: smooth render-thread XAnimator diagonal shimmer.
// - Power Saver (or reduced motion): completely static skeleton (0 GPU/CPU churn).
// - Zero CurveRenderer shape overhead and zero hidden-branch Repeaters so
//   Frame-0 instantiates in a few milliseconds without GUI-thread freezes.
Item {
    id: root
    objectName: "alisLoadingScreen"
    clip: true

    property bool loading: true
    property string title: ""
    property string subtitle: Translation.tr("Loading")
    property string icon: "waves"
    property color accentColor: Appearance.colors.colPrimary
    property bool fillSurface: true
    property real backdropOpacity: 0.90
    property real surfaceRadius: 0
    property string skeletonKind: ""
    property string dashboardTabId: ""
    property int settingsPageIndex: -1
    property string settingsSection: ""
    property bool smoothExit: false
    property bool subtleScaleExit: true
    property bool deferAnimation: false

    readonly property bool _powerSaverStatic: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
        ? Boolean(AbyssRenderPolicy.powerSaver || AbyssRenderPolicy.fadeOnlyAnimations)
        : Boolean(Appearance.lowPowerMode)

    readonly property bool activeAnimation: root.loading
        && root.visible
        && root.opacity > 0.001
        && (root.Window.window?.visible ?? true)
        && Appearance.animationsEnabled
        && !root._powerSaverStatic
        && !root.deferAnimation

    readonly property bool _useMaskedShimmer: root.activeAnimation
        && Quickshell.env("QT_QUICK_BACKEND") !== "software"
        && root.GraphicsInfo.api !== GraphicsInfo.Software
        && root.GraphicsInfo.api !== GraphicsInfo.Unknown

    readonly property bool _allowSmoothExit: root.smoothExit && Appearance.animationsEnabled
    property real _exitOpacity: root.loading ? 1 : 0
    Behavior on _exitOpacity {
        enabled: root._allowSmoothExit
        NumberAnimation {
            duration: root._powerSaverStatic ? 140 : 160
            easing.type: Easing.OutCubic
        }
    }

    visible: root._allowSmoothExit
        ? (root.loading || root._exitOpacity > 0.001)
        : root.loading
    enabled: root.loading

    readonly property color colBase: Appearance.colors.colLayer0Base
    readonly property color colLayer1: Appearance.colors.colLayer1Base
    readonly property bool isLight: root.colLayer1.hslLightness > 0.55
    readonly property real tonalDir: root.isLight ? -1.0 : 1.0
    readonly property bool _translucentSurface: !root.fillSurface && (
        Appearance._transparencyEnabled
        || Appearance.auroraEverywhere
        || Appearance.angelEverywhere
        || Appearance.regaliaEverywhere
        || Appearance.colors.colLayer0.a < 0.99
    )
    readonly property real _translucentCardAlpha: root._translucentSurface
        ? Math.max(0.56, Math.min(0.86, Appearance.colors.colLayer0.a + 0.14))
        : 1.0
    readonly property color _colCardSolid: Math.abs(root.colLayer1.hslLightness - root.colBase.hslLightness) < 0.02
        ? ColorUtils.tonalStep(root.colLayer1, root.tonalDir * (root.isLight ? 0.024 : 0.020), 1.03)
        : root.colLayer1
    readonly property color colCardFill: root._translucentSurface
        ? ColorUtils.applyAlpha(root._colCardSolid, root._translucentCardAlpha)
        : root._colCardSolid
    readonly property color colBone: ColorUtils.tonalStep(
        root._colCardSolid, root.tonalDir * (root.isLight ? 0.056 : 0.052), 1.05)
    readonly property color colBoneMuted: ColorUtils.tonalStep(
        root._colCardSolid, root.tonalDir * (root.isLight ? 0.028 : 0.026), 1.03)
    readonly property color colBoneStrong: ColorUtils.tonalStep(
        root._colCardSolid, root.tonalDir * (root.isLight ? 0.084 : 0.076), 1.06)
    readonly property color colBoneAccent: ColorUtils.mix(
        root.accentColor, root.colCardFill, root.isLight ? 0.24 : 0.28)
    readonly property color colDivider: Qt.alpha(Appearance.colors.colOutlineVariant, root.isLight ? 0.24 : 0.16)
    // Match Settings skeleton's borderless solid tonal hierarchy so OpacityMask
    // sweeps at full uniform luminance across Edit Desktop docks as well.
    readonly property color colDockCard: root.colCardFill
    readonly property color colDockStrip: root.colBoneMuted
    readonly property color colDockOutline: "transparent"
    readonly property color colShimmer: root.isLight
        ? Qt.alpha("#ffffff", 0.48)
        : Qt.alpha(ColorUtils.tonalStep(root.colCardFill, 0.24, 1.06), 0.24)

    // Embedded hosts (AbyssBodyHost) already supply outer popup padding.
    readonly property real edgePad: root.fillSurface ? 12 : 0
    readonly property real gridGap: 8
    readonly property real cardRadius: Appearance.rounding?.normal ?? 12

    readonly property string resolvedKind: {
        const raw = String(root.skeletonKind ?? "").trim()
        const aliasMap = ({
            dashboardBody: "dashboard",
            dashboard: "dashboard",
            dashboardTab: "dashboardTab",
            settings: "settings",
            settingsPage: "settingsPage",
            files: "files",
            filesBody: "files",
            nexus: "nexus",
            nexusBody: "nexus",
            spacedRepetition: "spacedRepetition",
            spacedRepetitionBody: "spacedRepetition",
            exercisesTracker: "exercisesTracker",
            exercisesTrackerBody: "exercisesTracker",
            localMusic: "localMusic",
            localMusicBody: "localMusic",
            planner: "planner",
            plannerBody: "planner",
            plannerYearly: "plannerYearly",
            wallpaper: "wallpaper",
            wallpaperBody: "wallpaper",
            aux: "overview",
            overview: "overview",
            taskview: "taskview",
            clipboard: "clipboard",
            clipboardBody: "clipboard",
            cheatsheet: "cheatsheet",
            elements: "elements",
            session: "session",
            update: "update",
            utility: "cheatsheet",
            leftPanel: "sidebar",
            rightPanel: "sidebar",
            sidebar: "sidebar",
            editStageLeft: "editStageLeft",
            editStageLeftAbyss: "editStageLeftAbyss",
            editStageLeftDashboard: "editStageLeftDashboard",
            editStageRight: "editStageRight",
            editStageRightDashboard: "editStageRightDashboard",
            editStageRightWidget: "editStageRightWidget",
            editStageBottom: "editStageBottom",
            editStageBottomWidget: "editStageBottomWidget",
            editStageBottomDashboard: "editStageBottomDashboard",
            editStageTop: "editStageTop",
            list: "list"
        })
        if (raw.length > 0 && aliasMap[raw] !== undefined)
            return aliasMap[raw]

        const ic = String(root.icon ?? "").trim()
        const tt = String(root.title ?? "").trim().toLowerCase()
        if (tt.includes("task view") || tt === "taskview") return "taskview"
        if (ic === "dashboard") return "dashboard"
        if (ic === "dashboard_customize") return "dashboardTab"
        if (ic === "folder_open" || ic === "folder" || tt.includes("files")) return "files"
        if (ic === "hub" || tt.includes("nexus")) return "nexus"
        if (ic === "school" || tt.includes("spaced")) return "spacedRepetition"
        if (ic === "fitness_center" || tt.includes("exercise")) return "exercisesTracker"
        if (ic === "library_music" || ic === "music_note" || tt.includes("music")) return "localMusic"
        if (ic === "calendar_month" || tt.includes("planner")) return "planner"
        if (ic === "wallpaper" || tt.includes("wallpaper")) return "wallpaper"
        if (ic === "space_dashboard" || tt.includes("overview")) return "overview"
        if (ic === "content_paste" || tt.includes("clipboard")) return "clipboard"
        if (ic === "tune" || tt.includes("setting")) return "settings"
        if (ic === "power_settings_new" || tt.includes("session")) return "session"
        if (ic === "system_update" || tt.includes("update")) return "update"
        if (ic === "experiment" || tt.includes("element")) return "elements"
        if (ic === "keyboard" || tt.includes("keybind") || tt.includes("utilit")) return "cheatsheet"
        if (ic === "view_sidebar" || tt.includes("sidebar")) return "sidebar"
        return "list"
    }

    readonly property Component _skeletonComponent: {
        switch (root.resolvedKind) {
        case "dashboard": return dashboardSkeleton
        case "dashboardTab": return dashboardTabSkeleton
        case "overview": return overviewSkeleton
        case "taskview": return taskviewSkeleton
        case "settings": return settingsSkeleton
        case "settingsPage": return settingsPageSkeleton
        case "files": return filesSkeleton
        case "nexus": return nexusSkeleton
        case "spacedRepetition": return spacedRepetitionSkeleton
        case "exercisesTracker": return exercisesTrackerSkeleton
        case "localMusic": return localMusicSkeleton
        case "planner": return plannerSkeleton
        case "plannerYearly": return plannerYearlySkeleton
        case "wallpaper": return wallpaperSkeleton
        case "clipboard": return clipboardSkeleton
        case "cheatsheet": return cheatsheetSkeleton
        case "elements": return elementsSkeleton
        case "session": return sessionSkeleton
        case "update": return updateSkeleton
        case "sidebar": return sidebarSkeleton
        case "editStageTop": return editStageTopSkeleton
        case "editStageLeft": return editStageLeftSkeleton
        case "editStageLeftAbyss": return editStageLeftAbyssSkeleton
        case "editStageLeftDashboard": return editStageLeftDashboardSkeleton
        case "editStageRight": return editStageRightSkeleton
        case "editStageRightDashboard": return editStageRightDashboardSkeleton
        case "editStageRightWidget": return editStageRightWidgetSkeleton
        case "editStageBottom": return editStageBottomSkeleton
        case "editStageBottomWidget": return editStageBottomWidgetSkeleton
        case "editStageBottomDashboard": return editStageBottomDashboardSkeleton
        default: return listSkeleton
        }
    }

    // Borderless tonal card matching DashCard and plugin workspace surfaces.
    component SkelCard: Rectangle {
        color: root.colCardFill
        radius: root.cardRadius
        clip: true
    }

    component SkelBone: Rectangle {
        color: root.colBone
        radius: Math.min(Math.max(implicitHeight, height) * 0.5, 8)
    }

    component SkelMuted: Rectangle {
        color: root.colBoneMuted
        radius: Math.min(Math.max(implicitHeight, height) * 0.5, 8)
    }

    component SkelAccent: Rectangle {
        color: root.colBoneAccent
        radius: Math.min(Math.max(implicitHeight, height) * 0.5, 8)
    }

    // Matches StandaloneWorkspace chromeBar (38px or responsive 44/38px header bar).
    component PluginChromeBar: Rectangle {
        id: pcb
        property real pillWidth: 64
        property real pill2Width: 0
        property bool responsiveHeight: false
        Layout.fillWidth: true
        Layout.preferredHeight: (pcb.responsiveHeight && root.width >= 960) ? 44 : 38
        radius: Appearance.rounding?.normal ?? 10
        color: root.colCardFill
        RowLayout {
            anchors.fill: parent
            anchors.leftMargin: pcb.responsiveHeight ? 12 : 10
            anchors.rightMargin: pcb.responsiveHeight ? 10 : 8
            spacing: pcb.responsiveHeight ? 10 : 8
            SkelAccent { implicitWidth: (pcb.responsiveHeight && root.width >= 960) ? 22 : 20; implicitHeight: implicitWidth; radius: 6 }
            SkelBone { implicitWidth: 118; implicitHeight: (pcb.responsiveHeight && root.width >= 960) ? 14 : 13; color: root.colBoneStrong }
            SkelMuted { visible: pcb.pillWidth > 0; implicitWidth: pcb.pillWidth; implicitHeight: (pcb.responsiveHeight && root.width >= 960) ? 24 : 20; radius: implicitHeight * 0.5 }
            SkelMuted { visible: pcb.pill2Width > 0; implicitWidth: pcb.pill2Width; implicitHeight: 20; radius: 10 }
            Item { Layout.fillWidth: true }
            SkelMuted { implicitWidth: 82; implicitHeight: (pcb.responsiveHeight && root.width >= 960) ? 32 : 26; radius: implicitHeight * 0.5 }
        }
    }

    // 1:1 silhouette matching YearlyPlannerBoard (summary pill + controls, 1..31 header, 12 horizontal month rows).
    component PlannerYearlyBoardSkeleton: ColumnLayout {
        id: pyBoard
        objectName: "skelPlannerYearBoard"
        property bool activeModel: true
        spacing: 6

        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: Math.round(26 * Appearance.fontSizeScale) + 6
            spacing: 6

            SkelCard {
                implicitWidth: 168
                implicitHeight: Math.round(26 * Appearance.fontSizeScale)
                radius: implicitHeight * 0.5
                SkelBone { anchors.centerIn: parent; width: 136; height: 9 }
            }
            SkelAccent { implicitWidth: 56; implicitHeight: 24; radius: 12 }
            SkelMuted { implicitWidth: 58; implicitHeight: 24; radius: 12 }
            SkelMuted { implicitWidth: 26; implicitHeight: 24; radius: 12 }
            Item { Layout.fillWidth: true }
            SkelMuted { implicitWidth: 24; implicitHeight: 24; radius: 12 }
            SkelAccent { implicitWidth: 66; implicitHeight: 26; radius: 13 }
        }

        SkelCard {
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumHeight: 0

            ColumnLayout {
                anchors.fill: parent
                spacing: 0

                // Pinned 1..31 day header
                Item {
                    Layout.fillWidth: true
                    Layout.preferredHeight: Math.round(24 * Appearance.fontSizeScale)

                    Item {
                        width: 58
                        height: parent.height
                        SkelBone { anchors.centerIn: parent; width: 32; height: 9; color: root.colBoneAccent }
                    }
                    Rectangle {
                        x: 58
                        anchors { top: parent.top; bottom: parent.bottom }
                        width: 1
                        color: root.colDivider
                    }
                    RowLayout {
                        anchors { left: parent.left; leftMargin: 66; right: parent.right; rightMargin: 8; verticalCenter: parent.verticalCenter }
                        spacing: 6
                        Repeater {
                            model: pyBoard.activeModel ? 12 : 0
                            delegate: Item {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 8
                                SkelMuted { anchors.centerIn: parent; width: Math.min(16, parent.width * 0.72); height: 6; radius: 3 }
                            }
                        }
                    }
                    Rectangle {
                        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                        height: 1
                        color: root.colDivider
                    }
                }

                // 12 horizontal month rows
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumHeight: 0
                    spacing: 0

                    Repeater {
                        model: pyBoard.activeModel ? 12 : 0
                        delegate: Item {
                            id: pyMonthDel
                            required property int index
                            objectName: "skelPlannerYearMonthRow_" + index
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumHeight: 0

                            Rectangle {
                                width: 58
                                anchors { top: parent.top; bottom: parent.bottom }
                                color: pyMonthDel.index === 11 ? Qt.alpha(root.accentColor, root.isLight ? 0.08 : 0.12) : "transparent"
                                SkelBone {
                                    anchors.centerIn: parent
                                    width: 26
                                    height: 8
                                    color: pyMonthDel.index === 11 ? root.colBoneAccent : root.colBone
                                }
                            }
                            Rectangle {
                                x: 58
                                anchors { top: parent.top; bottom: parent.bottom }
                                width: 1
                                color: root.colDivider
                            }
                            Item {
                                anchors { left: parent.left; leftMargin: 62; right: parent.right; rightMargin: 8; top: parent.top; bottom: parent.bottom }
                                readonly property real barH: Math.min(14, Math.max(8, height * 0.38))
                                Rectangle {
                                    x: parent.width * (0.04 + ((pyMonthDel.index * 17) % 42) * 0.01)
                                    y: Math.max(3, (parent.height - parent.barH) * 0.36)
                                    width: Math.max(28, parent.width * (0.16 + (pyMonthDel.index % 4) * 0.06))
                                    height: parent.barH
                                    radius: 5
                                    color: pyMonthDel.index % 3 === 1 ? root.colBoneAccent : root.colBoneMuted
                                }
                                Rectangle {
                                    visible: pyMonthDel.index % 2 === 0
                                    x: parent.width * (0.56 + ((pyMonthDel.index * 7) % 18) * 0.01)
                                    y: Math.max(3, (parent.height - parent.barH) * 0.62)
                                    width: Math.max(24, parent.width * (0.14 + (pyMonthDel.index % 3) * 0.04))
                                    height: parent.barH
                                    radius: 5
                                    color: pyMonthDel.index % 4 === 0 ? root.colBoneStrong : root.colBoneMuted
                                }
                            }
                            Rectangle {
                                visible: pyMonthDel.index < 11
                                anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
                                height: 1
                                color: root.colDivider
                            }
                        }
                    }
                }
            }
        }
    }

    // Compact row-stripe heatmap/grid silhouette (5 rows instead of 80-96 Rectangles).
    component CompactMatrixBlock: ColumnLayout {
        id: cmb
        property int rows: 5
        property int cols: 7
        property bool accentSome: true
        spacing: 3
        Repeater {
            model: cmb.rows
            delegate: RowLayout {
                id: cmRow
                required property int index
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 3
                Repeater {
                    model: cmb.cols
                    delegate: Rectangle {
                        id: cmCell
                        required property int index
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 2
                        color: (cmb.accentSome && ((cmRow.index * 7 + cmCell.index) % 9 === 2))
                            ? root.colBoneAccent : root.colBoneMuted
                    }
                }
            }
        }
    }

    component SettingsRowsCard: SkelCard {
        id: rowsCard
        property int rowCount: 5
        Layout.fillWidth: true
        Layout.fillHeight: true
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 14
            spacing: 10
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                SkelBone { implicitWidth: 18; implicitHeight: 18; radius: 6 }
                SkelBone { implicitWidth: 156; implicitHeight: 13; color: root.colBoneStrong }
                Item { Layout.fillWidth: true }
            }
            // Segmented 3-mode bar matching Settings quality/mode selectors
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 30
                spacing: 6
                SkelAccent { Layout.fillWidth: true; implicitHeight: 28; radius: 14 }
                SkelMuted { Layout.fillWidth: true; implicitHeight: 28; radius: 14 }
                SkelMuted { Layout.fillWidth: true; implicitHeight: 28; radius: 14 }
            }
            // 2-column control grid matching Settings sliders & toggles
            GridLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                columns: root.width >= 760 ? 2 : 1
                columnSpacing: 10
                rowSpacing: 10
                Repeater {
                    model: rowsCard.rowCount * (root.width >= 760 ? 2 : 1)
                    delegate: Rectangle {
                        id: srowDel
                        required property int index
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: 46
                        Layout.maximumHeight: 68
                        radius: 10
                        color: root.colBoneMuted
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 6
                            RowLayout {
                                Layout.fillWidth: true
                                SkelBone { implicitWidth: 96 + (srowDel.index % 3) * 20; implicitHeight: 10; color: root.colBoneStrong }
                                Item { Layout.fillWidth: true }
                                SkelAccent { implicitWidth: 36; implicitHeight: 16; radius: 8 }
                            }
                            SkelBone { Layout.fillWidth: true; implicitHeight: 10; radius: 5 }
                        }
                    }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // ─── Dashboard Dynamic Layout Helpers (Shared 1:1 with DashboardCanvas via DashboardLayout.js) ───
    readonly property var _dashOrderedPages: {
        const customTabs = TabPolicy.tabs(Config.options?.dashboard?.customTabs)
        const avail = TabPolicy.available(customTabs)
        return PagePolicy.ordered(Config.options?.dashboard?.pageOrder, avail)
    }

    readonly property string _dashActivePageId: {
        const pages = root._dashOrderedPages
        const cur = String(GlobalStates.dashboardPageId ?? "").trim()
        if (GlobalStates.dashboardSelectionRestored && pages.indexOf(cur) !== -1)
            return cur
        const defTab = String(Config.options?.dashboard?.defaultTabId ?? "").trim()
        if (defTab.length > 0 && pages.indexOf(defTab) !== -1)
            return defTab
        if (cur.length > 0 && pages.indexOf(cur) !== -1)
            return cur
        const lastTab = String(Config.options?.dashboard?.lastPageId ?? "").trim()
        if (lastTab.length > 0 && pages.indexOf(lastTab) !== -1)
            return lastTab
        return pages[0] ?? "dashboard"
    }

    readonly property int _dashActivePageIndex: Math.max(0, root._dashOrderedPages.indexOf(root._dashActivePageId))

    function _dashContentComfortSize(id): var {
        switch (id) {
        case "welcome": return { width: 190, height: 142 }
        case "media": return { width: 220, height: 185 }
        case "calendar": return { width: 215, height: 155 }
        case "weather": return { width: 170, height: 135 }
        case "todo": return { width: 200, height: 130 }
        case "notifications": return { width: 190, height: 110 }
        case "notes": return { width: 185, height: 120 }
        case "system": return { width: 190, height: 135 }
        default: return { width: 150, height: 75 }
        }
    }

    // Matches DashboardHeader.qml exact height (38px wide / 32px narrow)
    // and flat borderless icon strip with centered 32x30 active pill + 3 right action circles.
    component DashTopBar: Item {
        visible: true
        Layout.fillWidth: true
        Layout.preferredHeight: root.width < 620 ? 32 : 38
        readonly property bool narrow: root.width < 620

        Row {
            anchors.left: parent.left
            anchors.verticalCenter: parent.verticalCenter
            spacing: 8
            SkelMuted { anchors.verticalCenter: parent.verticalCenter; width: 20; height: 20; radius: 10 }
            SkelMuted { anchors.verticalCenter: parent.verticalCenter; width: 88; height: 11; radius: 5 }
        }

        Row {
            anchors.centerIn: parent
            visible: root._dashOrderedPages.length > 1
            spacing: 4
            Repeater {
                model: Math.max(1, Math.min(7, root._dashOrderedPages.length))
                delegate: Rectangle {
                    id: dtPill
                    required property int index
                    width: 32
                    height: 30
                    radius: 15
                    color: dtPill.index === root._dashActivePageIndex ? root.colBoneAccent : "transparent"
                    SkelBone {
                        anchors.centerIn: parent
                        width: 16
                        height: 16
                        radius: 4
                        color: dtPill.index === root._dashActivePageIndex ? root.colBoneStrong : root.colBoneMuted
                    }
                }
            }
        }

        Row {
            anchors.right: parent.right
            anchors.verticalCenter: parent.verticalCenter
            spacing: parent.narrow ? 3 : 8
            Repeater {
                model: 3
                delegate: SkelMuted {
                    width: root.width < 620 ? 30 : 38
                    height: width
                    radius: width * 0.5
                }
            }
        }
    }

    // Per-widget lightweight 1:1 shape skeletons matching every Dash*.qml card (exact shapes, corners, padding & positions).
    Component {
        id: dwWelcome
        Item {
            id: wWel
            anchors.fill: parent
            readonly property bool hasSubtitle: String(Config.options?.dashboard?.subtitle ?? "").trim().length > 0
            ColumnLayout {
                anchors.centerIn: parent
                width: Math.max(1, wWel.width - 24)
                spacing: 10
                SkelBone {
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: 72
                    implicitHeight: 72
                    radius: 36
                    color: root.colBone
                }
                SkelBone {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.fillWidth: true
                    Layout.maximumWidth: Math.min(200, Math.max(108, wWel.width * 0.62))
                    implicitHeight: 18
                    radius: 7
                    color: root.colBoneStrong
                }
                SkelMuted {
                    visible: wWel.hasSubtitle
                    Layout.alignment: Qt.AlignHCenter
                    Layout.fillWidth: true
                    Layout.maximumWidth: Math.min(180, Math.max(88, wWel.width * 0.52))
                    implicitHeight: 10
                    radius: 5
                }
            }
        }
    }
    Component {
        id: dwClock
        Item {
            id: wClk
            anchors.fill: parent
            ColumnLayout {
                anchors.centerIn: parent
                width: Math.max(1, wClk.width - 24)
                spacing: 6
                SkelAccent {
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: Math.min(144, Math.max(84, wClk.width * 0.46))
                    implicitHeight: Math.round(32 * Appearance.fontSizeScale)
                    radius: 8
                }
                SkelMuted {
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: Math.min(148, Math.max(88, wClk.width * 0.50))
                    implicitHeight: 11
                    radius: 5
                }
            }
        }
    }
    Component {
        id: dwWeather
        Item {
            id: wOrb
            anchors.fill: parent
            anchors.margins: 12
            readonly property bool compactLayout: wOrb.width < 290 || wOrb.height < 215
            readonly property real nodeW: Math.min(Math.max(1, wOrb.width - 16), Math.max(44, Math.min(68, 52 * Appearance.fontSizeScale, wOrb.width * 0.165)))
            readonly property real nodeH: Math.min(Math.max(1, wOrb.height - 16), Math.max(52, Math.min(72, 58 * Appearance.fontSizeScale, wOrb.height * 0.255)))
            readonly property real rx: Math.max(0, (wOrb.width - wOrb.nodeW - 16) / 2)
            readonly property real ry: Math.max(0, (wOrb.height - wOrb.nodeH - 16) / 2)

            Canvas {
                id: wOrbDial
                anchors.fill: parent
                visible: wOrb.rx > 16 && wOrb.ry > 16
                antialiasing: true
                renderStrategy: Canvas.Cooperative
                readonly property color _cTrack: root.colDivider
                readonly property color _cAccent: root.colBoneAccent
                onAvailableChanged: if (available) requestPaint()
                onWidthChanged: if (available) requestPaint()
                onHeightChanged: if (available) requestPaint()
                on_CTrackChanged: if (available) requestPaint()
                on_CAccentChanged: if (available) requestPaint()
                onPaint: {
                    const ctx = getContext("2d")
                    if (!ctx) return
                    ctx.reset()
                    ctx.clearRect(0, 0, width, height)
                    const cx = width * 0.5
                    const cy = height * 0.5
                    const rX = wOrb.rx
                    const rY = wOrb.ry
                    if (rX <= 12 || rY <= 12) return

                    const traceArc = (a0, a1, radX, radY, steps) => {
                        for (let i = 0; i <= steps; ++i) {
                            const a = a0 + (a1 - a0) * (i / steps)
                            const px = cx + Math.cos(a) * radX
                            const py = cy + Math.sin(a) * radY
                            if (i === 0) ctx.moveTo(px, py)
                            else ctx.lineTo(px, py)
                        }
                    }

                    ctx.strokeStyle = Qt.alpha(wOrbDial._cTrack, 0.72)
                    ctx.lineWidth = 1.4
                    ctx.beginPath()
                    traceArc(0, Math.PI * 2, rX, rY, 72)
                    ctx.closePath()
                    ctx.stroke()

                    ctx.strokeStyle = Qt.alpha(wOrbDial._cAccent, 0.72)
                    ctx.lineWidth = 2.0
                    ctx.lineCap = "round"
                    ctx.beginPath()
                    traceArc(-Math.PI * 0.5, Math.PI * 0.5, rX, rY, 36)
                    ctx.stroke()

                    const innerRx = Math.max(12, rX - wOrb.nodeW * 0.44 - 3)
                    const innerRy = Math.max(12, rY - wOrb.nodeH * 0.44 - 3)
                    if (innerRx > 36 && innerRy > 32) {
                        for (let h = 0; h < 24; ++h) {
                            const a = (h - 6) * Math.PI / 12 - Math.PI / 2
                            const isMajor = (h % 6 === 0)
                            const len = isMajor ? 4.5 : 2.2
                            const cA = Math.cos(a)
                            const sA = Math.sin(a)
                            ctx.strokeStyle = isMajor ? wOrbDial._cAccent : Qt.alpha(wOrbDial._cTrack, 0.55)
                            ctx.lineWidth = isMajor ? 1.5 : 1.0
                            ctx.beginPath()
                            ctx.moveTo(cx + cA * innerRx, cy + sA * innerRy)
                            ctx.lineTo(cx + cA * Math.max(4, innerRx - len), cy + sA * Math.max(4, innerRy - len))
                            ctx.stroke()
                        }
                    }
                }
            }

            // Center hero matching AbyssOrbitalWeather centerHero
            ColumnLayout {
                anchors.centerIn: parent
                width: Math.max(88, Math.min(168, wOrb.rx * 1.28))
                spacing: (wOrb.compactLayout || wOrb.ry < 86) ? 3 : 4

                Rectangle {
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: Math.min(parent.width, 76)
                    implicitHeight: 18
                    radius: 9
                    color: root.colBoneMuted
                    border.width: 1
                    border.color: root.colDivider
                    Row {
                        anchors.centerIn: parent
                        spacing: 5
                        SkelAccent { anchors.verticalCenter: parent.verticalCenter; width: 5; height: 5; radius: 2.5 }
                        SkelBone { anchors.verticalCenter: parent.verticalCenter; width: 46; height: 7; radius: 3.5 }
                    }
                }

                Row {
                    Layout.alignment: Qt.AlignHCenter
                    spacing: wOrb.compactLayout ? 4 : 6
                    SkelAccent {
                        anchors.verticalCenter: parent.verticalCenter
                        width: (wOrb.compactLayout || wOrb.ry < 86) ? 20 : 26
                        height: width
                        radius: width * 0.5
                    }
                    SkelBone {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(68, Math.max(40, wOrb.rx * 0.62))
                        height: (wOrb.compactLayout || wOrb.ry < 86) ? 20 : 26
                        radius: 7
                        color: root.colBoneStrong
                    }
                }

                SkelMuted {
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: 54
                    implicitHeight: 9
                    radius: 4.5
                }

                SkelMuted {
                    visible: !wOrb.compactLayout && wOrb.ry >= 86
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: 38
                    implicitHeight: 8
                    radius: 4
                }
            }

            // 8 rounded-capsule hourly satellite nodes at exact 3h horology angles (06:00 at 12 o'clock)
            Repeater {
                model: (wOrb.rx > 24 && wOrb.ry > 24) ? 8 : 0
                delegate: Rectangle {
                    id: wSat
                    required property int index
                    readonly property real rad: wSat.index * Math.PI * 0.25 - Math.PI * 0.5
                    width: wOrb.nodeW
                    height: wOrb.nodeH
                    radius: Math.min(width, height) * 0.44
                    x: Math.round(wOrb.width * 0.5 + Math.cos(rad) * wOrb.rx - width * 0.5)
                    y: Math.round(wOrb.height * 0.5 + Math.sin(rad) * wOrb.ry - height * 0.5)
                    color: root.colBoneMuted
                    border.width: wSat.index === 4 ? 1.4 : 1
                    border.color: wSat.index === 4 ? root.colBoneAccent : root.colDivider

                    Column {
                        anchors.centerIn: parent
                        spacing: 4
                        SkelBone { anchors.horizontalCenter: parent.horizontalCenter; width: Math.min(24, parent.parent.width - 14); height: 6; radius: 3 }
                        SkelAccent { anchors.horizontalCenter: parent.horizontalCenter; width: 14; height: 14; radius: 7 }
                        SkelBone { anchors.horizontalCenter: parent.horizontalCenter; width: Math.min(22, parent.parent.width - 16); height: 8; radius: 4; color: root.colBoneStrong }
                    }
                }
            }
        }
    }
    Component {
        id: dwCalendar
        Item {
            id: wCal
            anchors.fill: parent
            anchors.margins: 12
            readonly property real spacingPx: 6
            readonly property real cellFromW: Math.max(18, (wCal.width - 6 * wCal.spacingPx) / 7)
            readonly property real cellFromH: Math.max(18, (wCal.height - (30 + 10 + 20 + 6 * 3)) / 6)
            readonly property real cellSz: Math.max(18, Math.min(42, cellFromW, cellFromH))
            readonly property real gridW: 7 * wCal.cellSz + 6 * wCal.spacingPx

            ColumnLayout {
                anchors.verticalCenter: parent.verticalCenter
                anchors.horizontalCenter: parent.horizontalCenter
                width: Math.min(wCal.width, wCal.gridW)
                spacing: 10

                // Header matching NexusMonthCalendar calendarHeader (30px)
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    spacing: 5
                    SkelBone { implicitWidth: 38; implicitHeight: 16; radius: 5; color: root.colBoneStrong }
                    SkelAccent { implicitWidth: 48; implicitHeight: 16; radius: 5 }
                    Item { Layout.fillWidth: true }
                    SkelMuted { implicitWidth: 20; implicitHeight: 20; radius: 6 }
                    SkelMuted { implicitWidth: 44; implicitHeight: 14; radius: 5 }
                    SkelMuted { implicitWidth: 20; implicitHeight: 20; radius: 6 }
                }

                // 7 weekday headers + 6x7 clean day cells matching NexusMonthCalendar
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 3

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 20
                        spacing: wCal.spacingPx
                        Repeater {
                            model: 7
                            delegate: Item {
                                Layout.preferredWidth: wCal.cellSz
                                Layout.preferredHeight: 20
                                SkelMuted { anchors.centerIn: parent; width: Math.min(24, wCal.cellSz * 0.72); height: 7; radius: 3.5 }
                            }
                        }
                    }

                    Repeater {
                        model: 6
                        delegate: RowLayout {
                            id: calWkRow
                            required property int index
                            Layout.fillWidth: true
                            Layout.preferredHeight: wCal.cellSz
                            spacing: wCal.spacingPx
                            Repeater {
                                model: 7
                                delegate: Item {
                                    id: calDaySlot
                                    required property int index
                                    readonly property int flatIdx: calWkRow.index * 7 + calDaySlot.index
                                    readonly property bool isToday: calDaySlot.flatIdx === 26
                                    readonly property bool isOtherMonth: calDaySlot.flatIdx === 0 || calDaySlot.flatIdx >= 32
                                    Layout.preferredWidth: wCal.cellSz
                                    Layout.preferredHeight: wCal.cellSz

                                    SkelBone {
                                        anchors.centerIn: parent
                                        anchors.verticalCenterOffset: -2
                                        width: Math.min(16, wCal.cellSz * 0.48)
                                        height: 9
                                        radius: 4.5
                                        color: calDaySlot.isToday ? root.colBoneAccent : root.colBone
                                        opacity: calDaySlot.isOtherMonth ? 0.35 : 1.0
                                    }

                                    Row {
                                        anchors.horizontalCenter: parent.horizontalCenter
                                        anchors.bottom: parent.bottom
                                        anchors.bottomMargin: 2
                                        spacing: 2
                                        visible: !calDaySlot.isOtherMonth && (calDaySlot.flatIdx % 2 === 1 || calDaySlot.isToday)
                                        Repeater {
                                            model: calDaySlot.isToday ? 3 : ((calDaySlot.flatIdx % 5 === 1) ? 2 : 1)
                                            delegate: Rectangle {
                                                width: 3
                                                height: 3
                                                radius: 1.5
                                                color: calDaySlot.isToday ? root.colBoneAccent : root.colBoneMuted
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }
    Component {
        id: dwGithub
        ColumnLayout {
            id: wGh
            anchors.fill: parent
            anchors.margins: 12
            spacing: 4
            readonly property bool roomy: wGh.height >= 150

            // Identity row (visible when height >= 150, matching DashGithub.qml)
            RowLayout {
                visible: wGh.roomy
                Layout.fillWidth: true
                spacing: 6
                Rectangle {
                    implicitWidth: 24
                    implicitHeight: 24
                    radius: 12
                    color: root.colBoneAccent
                    border.width: 1
                    border.color: root.colDivider
                }
                SkelBone { implicitWidth: 52; implicitHeight: 11; radius: 5; color: root.colBoneStrong }
                Item { Layout.fillWidth: true }
                Rectangle {
                    implicitWidth: 34
                    implicitHeight: 22
                    radius: 11
                    color: root.colBoneMuted
                    border.width: 1
                    border.color: root.colDivider
                }
            }

            // Hero total + subtitle
            ColumnLayout {
                Layout.fillWidth: true
                spacing: 4
                SkelAccent {
                    Layout.alignment: Qt.AlignHCenter
                    implicitWidth: 68
                    implicitHeight: wGh.roomy ? 22 : 18
                    radius: 6
                }
                SkelMuted {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.fillWidth: true
                    Layout.maximumWidth: 186
                    implicitHeight: 8
                    radius: 4
                }
            }

            // Rounded contribution heatmap surface matching DashGithub heatmapSurface
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 48
                Layout.topMargin: wGh.roomy ? 2 : 1
                radius: Math.max(Appearance.rounding?.small ?? 8, 8)
                color: root.colBoneMuted
                border.width: 1
                border.color: root.colDivider

                Canvas {
                    id: ghSkelHeatmap
                    anchors.fill: parent
                    anchors.margins: wGh.roomy ? 6 : 4
                    renderStrategy: Canvas.Cooperative
                    readonly property color _cEmpty: root.colCardFill
                    readonly property color _cAcc: root.colBoneAccent
                    onAvailableChanged: if (available) requestPaint()
                    onWidthChanged: if (available) requestPaint()
                    onHeightChanged: if (available) requestPaint()
                    on_CEmptyChanged: if (available) requestPaint()
                    on_CAccChanged: if (available) requestPaint()
                    onPaint: {
                        const ctx = getContext("2d")
                        if (!ctx || width <= 4 || height <= 4) return
                        ctx.clearRect(0, 0, width, height)
                        const cols = 26
                        const rows = 7
                        const pitch = Math.max(2.5, Math.min(wGh.roomy ? 14 : 11, width / cols, height / rows))
                        const gap = Math.max(0.75, Math.min(1.5, pitch * 0.18))
                        const cell = Math.max(1.5, pitch - gap)
                        const gridW = cols * pitch - gap
                        const gridH = rows * pitch - gap
                        const xOff = Math.max(0, (width - gridW) / 2)
                        const yOff = Math.max(0, (height - gridH) / 2)
                        const r = Math.max(1, Math.min(2.5, cell * 0.28))

                        for (let c = 0; c < cols; ++c) {
                            for (let rw = 0; rw < rows; ++rw) {
                                const h = (c * 13 + rw * 7 + (c % 5) * 3) % 11
                                const active = c >= 7 && c <= 23 && h < 4
                                ctx.fillStyle = active
                                    ? Qt.alpha(ghSkelHeatmap._cAcc, h === 0 ? 0.95 : (h === 1 ? 0.65 : 0.42))
                                    : Qt.alpha(ghSkelHeatmap._cEmpty, 0.72)
                                ctx.beginPath()
                                ctx.roundedRect(xOff + c * pitch, yOff + rw * pitch, cell, cell, r, r)
                                ctx.fill()
                            }
                        }
                    }
                }
            }
        }
    }
    Component {
        id: dwTodo
        ColumnLayout {
            id: wTodo
            anchors.fill: parent
            anchors.margins: 12
            readonly property bool narrowLayout: wTodo.width > 0 && wTodo.width < Math.round(285 * Appearance.fontSizeScale)
            readonly property bool veryShallow: wTodo.height > 0 && wTodo.height < 210
            readonly property int badgeSz: wTodo.veryShallow ? 32 : (wTodo.narrowLayout ? 34 : 44)
            readonly property int tabH: wTodo.veryShallow ? 28 : (wTodo.narrowLayout ? 30 : 32)
            readonly property int actionSz: wTodo.veryShallow ? 30 : 32
            spacing: wTodo.veryShallow ? 4 : (wTodo.narrowLayout ? 5 : 8)

            // Header with clean Abyss rounded-square badge (zero Material cookie/scalloped shapes)
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 2
                Layout.rightMargin: 2
                spacing: wTodo.narrowLayout ? 6 : 10
                Rectangle {
                    Layout.preferredWidth: wTodo.badgeSz
                    Layout.preferredHeight: wTodo.badgeSz
                    radius: Math.round(wTodo.badgeSz * 0.28)
                    color: root.colBone
                    SkelAccent {
                        anchors.centerIn: parent
                        width: Math.round(wTodo.badgeSz * 0.46)
                        height: width
                        radius: Math.round(width * 0.3)
                    }
                }
                ColumnLayout {
                    Layout.fillWidth: true
                    spacing: 4
                    SkelBone { implicitWidth: 66; implicitHeight: 15; radius: 5; color: root.colBoneStrong }
                    RowLayout {
                        visible: !wTodo.veryShallow
                        Layout.fillWidth: true
                        spacing: 6
                        SkelMuted { implicitWidth: Math.min(110, Math.max(64, wTodo.width * 0.36)); implicitHeight: 16; radius: 8 }
                        SkelMuted { implicitWidth: 42; implicitHeight: 10; radius: 5 }
                        Item { Layout.fillWidth: true }
                    }
                }
            }

            // Segmented Unfinished / Done pill bar matching DashTodo tabShell
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                Layout.fillWidth: true
                Layout.maximumWidth: 320
                Layout.minimumHeight: wTodo.tabH
                Layout.preferredHeight: wTodo.tabH
                Layout.maximumHeight: wTodo.tabH
                Layout.fillHeight: false
                spacing: 4
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: height * 0.5
                    color: root.colBoneAccent
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 6
                        spacing: 6
                        SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 72; implicitHeight: 9; color: root.colBoneStrong }
                        Item { Layout.fillWidth: true }
                        SkelBone { implicitWidth: 18; implicitHeight: 18; radius: 9; color: root.colBoneStrong }
                    }
                }
                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: height * 0.5
                    color: root.colBoneMuted
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 6
                        spacing: 6
                        SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 44; implicitHeight: 9 }
                        Item { Layout.fillWidth: true }
                        SkelBone { implicitWidth: 18; implicitHeight: 18; radius: 9 }
                    }
                }
            }

            // Task list rows matching unified Events/To-Do checklist cards
            ColumnLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 6
                Repeater {
                    model: wTodo.veryShallow ? 1 : (wTodo.height >= 360 ? 3 : 2)
                    delegate: Rectangle {
                        id: todoRowSkel
                        required property int index
                        Layout.fillWidth: true
                        Layout.preferredHeight: 46
                        radius: Appearance.rounding?.small ?? 10
                        color: root.colBoneMuted
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 8
                            spacing: 8
                            Rectangle {
                                implicitWidth: 20
                                implicitHeight: 20
                                radius: 6
                                color: "transparent"
                                border.width: 2
                                border.color: root.colBone
                            }
                            SkelAccent {
                                visible: todoRowSkel.index === 0 && wTodo.width >= 240
                                implicitWidth: 52
                                implicitHeight: 20
                                radius: 10
                            }
                            SkelBone {
                                Layout.fillWidth: true
                                Layout.maximumWidth: 118 + (todoRowSkel.index % 2) * 26
                                implicitHeight: 10
                                color: root.colBoneStrong
                            }
                            Item { Layout.fillWidth: true }
                            SkelMuted { implicitWidth: 18; implicitHeight: 18; radius: 9 }
                        }
                    }
                }
                Item { Layout.fillHeight: true }
            }

            // Bottom-right circular action buttons (edit source + add task) matching DashTodo
            RowLayout {
                Layout.fillWidth: true
                Layout.leftMargin: 2
                Layout.rightMargin: 2
                spacing: wTodo.narrowLayout ? 5 : 7
                Item { Layout.fillWidth: true }
                SkelMuted { implicitWidth: wTodo.actionSz; implicitHeight: wTodo.actionSz; radius: wTodo.actionSz * 0.5 }
                SkelAccent { implicitWidth: wTodo.actionSz; implicitHeight: wTodo.actionSz; radius: wTodo.actionSz * 0.5 }
            }
        }
    }
    Component {
        id: dwSystem
        ColumnLayout {
            id: wSys
            anchors.fill: parent
            anchors.margins: 12
            spacing: 8

            // DashCard title row ("System")
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                SkelAccent { implicitWidth: 18; implicitHeight: 18; radius: 5 }
                SkelBone { implicitWidth: 62; implicitHeight: 13; radius: 5; color: root.colBoneStrong }
                Item { Layout.fillWidth: true }
            }

            // 3 MetricTiles (CPU / RAM / GPU) with exact 82px height + sparklines
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 82
                spacing: 7
                Repeater {
                    model: 3
                    delegate: Rectangle {
                        id: sysTile
                        required property int index
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.small ?? 10
                        color: root.colBoneMuted
                        border.width: 1
                        border.color: root.colDivider
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 9
                            spacing: 4
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 4
                                SkelAccent { implicitWidth: 12; implicitHeight: 12; radius: 3 }
                                SkelBone { implicitWidth: 24; implicitHeight: 8; radius: 4 }
                                Item { Layout.fillWidth: true }
                                SkelAccent { implicitWidth: 24; implicitHeight: 10; radius: 4 }
                            }
                            Item {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Rectangle {
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.bottom: parent.bottom
                                    height: 1
                                    color: root.colDivider
                                }
                                Canvas {
                                    anchors.fill: parent
                                    renderStrategy: Canvas.Cooperative
                                    readonly property color _cLine: root.colBoneAccent
                                    readonly property int _seed: sysTile.index
                                    onAvailableChanged: if (available) requestPaint()
                                    onWidthChanged: if (available) requestPaint()
                                    onHeightChanged: if (available) requestPaint()
                                    on_CLineChanged: if (available) requestPaint()
                                    onPaint: {
                                        const ctx = getContext("2d")
                                        if (!ctx || width <= 4 || height <= 4) return
                                        ctx.clearRect(0, 0, width, height)
                                        const pts = _seed === 0
                                            ? [0.78, 0.76, 0.72, 0.75, 0.70, 0.74, 0.68, 0.72]
                                            : (_seed === 1
                                                ? [0.46, 0.45, 0.46, 0.45, 0.46, 0.45, 0.46, 0.45]
                                                : [0.34, 0.40, 0.36, 0.42, 0.30, 0.38, 0.32, 0.35])
                                        ctx.beginPath()
                                        for (let i = 0; i < pts.length; ++i) {
                                            const x = (i / (pts.length - 1)) * width
                                            const y = pts[i] * height
                                            if (i === 0) ctx.moveTo(x, y)
                                            else ctx.lineTo(x, y)
                                        }
                                        ctx.strokeStyle = Qt.alpha(_cLine, 0.85)
                                        ctx.lineWidth = 1.4
                                        ctx.stroke()
                                        ctx.lineTo(width, height)
                                        ctx.lineTo(0, height)
                                        ctx.closePath()
                                        ctx.fillStyle = Qt.alpha(_cLine, 0.16)
                                        ctx.fill()
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // 3 StatusChips (CPU temp / GPU temp / Disk %) matching 34px height
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 34
                spacing: 7
                Repeater {
                    model: 3
                    delegate: Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Appearance.rounding?.small ?? 10
                        color: root.colBoneMuted
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 7
                            anchors.rightMargin: 7
                            spacing: 4
                            SkelAccent { implicitWidth: 11; implicitHeight: 11; radius: 5.5 }
                            SkelBone { implicitWidth: 24; implicitHeight: 8; radius: 4 }
                            Item { Layout.fillWidth: true }
                            SkelAccent { implicitWidth: 22; implicitHeight: 9; radius: 4 }
                        }
                    }
                }
            }

            Item { Layout.fillHeight: true }

            // Fan control bar matching 48px height + RPM + level badge + switch pill
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: 48
                radius: Appearance.rounding?.small ?? 10
                color: root.colBoneMuted
                border.width: 1
                border.color: root.colDivider
                RowLayout {
                    anchors.fill: parent
                    anchors.leftMargin: 8
                    anchors.rightMargin: 8
                    spacing: 7
                    SkelAccent { implicitWidth: 18; implicitHeight: 18; radius: 9 }
                    Column {
                        Layout.fillWidth: true
                        spacing: 4
                        SkelBone { width: Math.min(parent.width, 64); height: 9; radius: 4.5; color: root.colBoneStrong }
                        SkelMuted { width: Math.min(parent.width, 84); height: 7; radius: 3.5 }
                    }
                    SkelBone { implicitWidth: 44; implicitHeight: 9; radius: 4.5 }
                    Rectangle {
                        implicitWidth: 24
                        implicitHeight: 24
                        radius: 12
                        color: root.colCardFill
                        SkelBone { anchors.centerIn: parent; width: 12; height: 8; radius: 4 }
                    }
                    Rectangle {
                        implicitWidth: 38
                        implicitHeight: 20
                        radius: 10
                        color: root.colBoneAccent
                        Rectangle {
                            anchors.right: parent.right
                            anchors.rightMargin: 3
                            anchors.verticalCenter: parent.verticalCenter
                            width: 14
                            height: 14
                            radius: 7
                            color: root.colBoneStrong
                        }
                    }
                }
            }
        }
    }
    Component {
        id: dwNotes
        ColumnLayout {
            id: wNotes
            anchors.fill: parent
            anchors.margins: 12
            spacing: 4

            // Header matching QuickNotesView (icon + title + circular Zettelkasten capture button)
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                SkelAccent { implicitWidth: 18; implicitHeight: 18; radius: 5 }
                SkelBone { implicitWidth: 82; implicitHeight: 13; radius: 5; color: root.colBoneStrong }
                Item { Layout.fillWidth: true }
                Rectangle {
                    implicitWidth: 30
                    implicitHeight: 30
                    radius: 15
                    color: root.colBoneMuted
                    SkelAccent { anchors.centerIn: parent; width: 14; height: 14; radius: 4 }
                }
            }

            // Centered Note tab pills matching NotepadWidget tabFlick (24px)
            RowLayout {
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredHeight: 24
                spacing: 4
                SkelAccent { implicitWidth: 50; implicitHeight: 22; radius: 11 }
                SkelMuted { implicitWidth: 48; implicitHeight: 22; radius: 11 }
            }

            // Editor box + right 28px compactActionRail (+/- icons) matching NotepadWidget
            RowLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                spacing: 5

                Rectangle {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: Appearance.rounding?.normal ?? 12
                    color: Qt.alpha(root.colBase, 0.72)
                    border.width: 1
                    border.color: root.colDivider
                    Column {
                        anchors.top: parent.top
                        anchors.left: parent.left
                        anchors.right: parent.right
                        anchors.margins: 12
                        spacing: 8
                        SkelBone { width: Math.min(parent.width, 132); height: 10; radius: 5 }
                        SkelMuted { width: Math.min(parent.width, 176); height: 9; radius: 4.5 }
                        SkelMuted { width: Math.min(parent.width, 108); height: 9; radius: 4.5 }
                    }
                }

                Column {
                    Layout.preferredWidth: 26
                    Layout.alignment: Qt.AlignTop
                    spacing: 4
                    SkelMuted { anchors.horizontalCenter: parent.horizontalCenter; width: 24; height: 24; radius: 12 }
                    SkelMuted { anchors.horizontalCenter: parent.horizontalCenter; width: 24; height: 24; radius: 12 }
                }
            }
        }
    }
    Component {
        id: dwNotifications
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 8

            // DashCard title row ("Notifications")
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                SkelAccent { implicitWidth: 18; implicitHeight: 18; radius: 5 }
                SkelBone { implicitWidth: 92; implicitHeight: 13; radius: 5; color: root.colBoneStrong }
                Item { Layout.fillWidth: true }
            }

            // Notification item cards matching NotificationGroup/NotificationItem
            Repeater {
                model: 2
                delegate: Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 58
                    radius: Appearance.rounding?.small ?? 10
                    color: root.colBoneMuted
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 10
                        SkelBone { implicitWidth: 28; implicitHeight: 28; radius: 14 }
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 5
                            RowLayout {
                                Layout.fillWidth: true
                                SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 118; implicitHeight: 10; color: root.colBoneStrong }
                                Item { Layout.fillWidth: true }
                                SkelMuted { implicitWidth: 24; implicitHeight: 8 }
                                SkelMuted { implicitWidth: 14; implicitHeight: 14; radius: 7 }
                            }
                            SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 168; implicitHeight: 8 }
                        }
                    }
                }
            }

            Item { Layout.fillHeight: true }

            // Bottom 3-button ButtonGroup matching NotificationList statusRow (baseHeight: 36)
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 36
                spacing: 4
                SkelAccent { implicitWidth: 64; implicitHeight: 36; radius: 18 }
                Rectangle {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 36
                    radius: 18
                    color: root.colBoneMuted
                    SkelBone { anchors.centerIn: parent; width: Math.min(parent.width - 20, 88); height: 10; radius: 5 }
                }
                SkelMuted { implicitWidth: 64; implicitHeight: 36; radius: 18 }
            }
        }
    }
    Component {
        id: dwMedia
        ColumnLayout {
            id: wMed
            anchors.fill: parent
            anchors.margins: 12
            spacing: 6
            readonly property real playerH: Math.min(Math.max(108, wMed.height * 0.44), Math.round(Appearance.sizes?.mediaControlsHeight ?? 150))
            readonly property real artSz: Math.max(64, Math.min(92, wMed.playerH - 30))

            // Top PlayerControl card matching DashMedia + PlayerControl
            Rectangle {
                Layout.fillWidth: true
                Layout.preferredHeight: wMed.playerH
                radius: Appearance.rounding?.normal ?? 14
                color: root.colBoneMuted
                clip: true

                RowLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 10

                    SkelBone {
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: wMed.artSz
                        implicitHeight: wMed.artSz
                        radius: Appearance.rounding?.small ?? 10
                    }

                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        spacing: 5

                        SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 156; implicitHeight: 12; radius: 5; color: root.colBoneStrong }
                        SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 96; implicitHeight: 9; radius: 4.5 }
                        Item { Layout.fillHeight: true }

                        // Seek track + handle dot
                        Item {
                            Layout.fillWidth: true
                            implicitHeight: 12
                            Rectangle {
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.verticalCenter: parent.verticalCenter
                                height: 4
                                radius: 2
                                color: root.colCardFill
                                Rectangle {
                                    width: parent.width * 0.22
                                    height: parent.height
                                    radius: 2
                                    color: root.colBoneAccent
                                }
                            }
                            Rectangle {
                                x: Math.max(0, parent.width * 0.22 - 5)
                                anchors.verticalCenter: parent.verticalCenter
                                width: 10
                                height: 10
                                radius: 5
                                color: root.colBoneStrong
                            }
                        }

                        // Time + 5 transport icons + time
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 4
                            SkelMuted { implicitWidth: 20; implicitHeight: 7; radius: 3.5 }
                            Item { Layout.fillWidth: true; Layout.minimumWidth: 2 }
                            SkelMuted { implicitWidth: 10; implicitHeight: 10; radius: 5 }
                            SkelBone { implicitWidth: 12; implicitHeight: 12; radius: 6 }
                            SkelAccent { implicitWidth: 18; implicitHeight: 18; radius: 9 }
                            SkelBone { implicitWidth: 12; implicitHeight: 12; radius: 6 }
                            SkelMuted { implicitWidth: 10; implicitHeight: 10; radius: 5 }
                            Item { Layout.fillWidth: true; Layout.minimumWidth: 2 }
                            SkelMuted { implicitWidth: 20; implicitHeight: 7; radius: 3.5 }
                        }
                    }
                }
            }

            // Divider matching EqualizerPanel
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 1
                color: root.colDivider
            }

            // 10-band EQ graph frame matching EqualizerPanel graphFrame
            Rectangle {
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 82
                radius: Appearance.rounding?.small ?? 10
                color: Qt.alpha(root.colBase, 0.52)
                border.width: 1
                border.color: root.colDivider
                clip: true

                // Top-right "Live" badge pill
                Rectangle {
                    anchors.top: parent.top
                    anchors.right: parent.right
                    anchors.margins: 6
                    width: 42
                    height: 18
                    radius: 9
                    color: root.colCardFill
                    border.width: 1
                    border.color: root.colDivider
                    Row {
                        anchors.centerIn: parent
                        spacing: 4
                        SkelAccent { anchors.verticalCenter: parent.verticalCenter; width: 5; height: 5; radius: 2.5 }
                        SkelBone { anchors.verticalCenter: parent.verticalCenter; width: 20; height: 7; radius: 3.5 }
                    }
                }

                // Left dB axis labels (+12 .. -12)
                ColumnLayout {
                    anchors.left: parent.left
                    anchors.top: parent.top
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: 6
                    anchors.topMargin: 10
                    anchors.bottomMargin: 20
                    width: 26
                    Repeater {
                        model: 5
                        delegate: SkelMuted { Layout.alignment: Qt.AlignRight; implicitWidth: 18; implicitHeight: 6; radius: 3 }
                    }
                }

                // 10-band EQ grid, smooth curve, and 10 circular band dots
                Canvas {
                    id: eqSkelCanvas
                    anchors.fill: parent
                    anchors.leftMargin: 38
                    anchors.rightMargin: 6
                    anchors.topMargin: 8
                    anchors.bottomMargin: 18
                    antialiasing: true
                    renderStrategy: Canvas.Cooperative
                    readonly property color _cGrid: root.colDivider
                    readonly property color _cCurve: root.colBoneAccent
                    readonly property color _cDot: root.colBoneStrong
                    onAvailableChanged: if (available) requestPaint()
                    onWidthChanged: if (available) requestPaint()
                    onHeightChanged: if (available) requestPaint()
                    on_CGridChanged: if (available) requestPaint()
                    on_CCurveChanged: if (available) requestPaint()
                    onPaint: {
                        const ctx = getContext("2d")
                        if (!ctx || width <= 8 || height <= 8) return
                        ctx.clearRect(0, 0, width, height)

                        ctx.strokeStyle = Qt.alpha(eqSkelCanvas._cGrid, 0.55)
                        ctx.lineWidth = 1
                        for (let g = 0; g < 5; ++g) {
                            const gy = 8 + (height - 16) * (g / 4)
                            ctx.beginPath(); ctx.moveTo(0, gy); ctx.lineTo(width, gy); ctx.stroke()
                        }
                        for (let b = 0; b < 10; ++b) {
                            const bx = (b + 0.5) * width / 10
                            ctx.beginPath(); ctx.moveTo(bx, 0); ctx.lineTo(bx, height); ctx.stroke()
                        }

                        const normY = [0.56, 0.52, 0.48, 0.44, 0.40, 0.36, 0.32, 0.28, 0.24, 0.22]
                        const pts = []
                        for (let i = 0; i < 10; ++i)
                            pts.push({ x: (i + 0.5) * width / 10, y: 8 + normY[i] * (height - 16) })

                        ctx.strokeStyle = Qt.alpha(eqSkelCanvas._cCurve, 0.92)
                        ctx.lineWidth = 2.0
                        ctx.lineCap = "round"
                        ctx.lineJoin = "round"
                        ctx.beginPath()
                        for (let i = 0; i < pts.length; ++i) {
                            if (i === 0) ctx.moveTo(pts[i].x, pts[i].y)
                            else ctx.lineTo(pts[i].x, pts[i].y)
                        }
                        ctx.stroke()

                        for (let i = 0; i < pts.length; ++i) {
                            ctx.fillStyle = root.colCardFill
                            ctx.beginPath(); ctx.arc(pts[i].x, pts[i].y, 4.2, 0, Math.PI * 2); ctx.fill()
                            ctx.strokeStyle = eqSkelCanvas._cDot
                            ctx.lineWidth = 1.4
                            ctx.stroke()
                        }
                    }
                }

                // Bottom 10 frequency ticks (31 .. 16k)
                Row {
                    anchors.left: parent.left
                    anchors.right: parent.right
                    anchors.bottom: parent.bottom
                    anchors.leftMargin: 38
                    anchors.rightMargin: 6
                    height: 16
                    Repeater {
                        model: 10
                        delegate: Item {
                            width: parent.width / 10
                            height: parent.height
                            SkelMuted { anchors.centerIn: parent; width: Math.min(16, parent.width - 4); height: 6; radius: 3 }
                        }
                    }
                }
            }

            // 8 Equalizer preset pills (Flat, Bass, Treble, Vocal, Pop, Rock, Jazz, Classic)
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 20
                spacing: 3
                Repeater {
                    model: 8
                    delegate: Rectangle {
                        id: deqTab
                        required property int index
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 10
                        color: deqTab.index === 2 ? root.colBoneAccent : "transparent"
                        SkelBone {
                            anchors.centerIn: parent
                            width: Math.min(parent.width - 6, 26)
                            height: 7
                            radius: 3.5
                            color: deqTab.index === 2 ? root.colBoneStrong : root.colBoneMuted
                        }
                    }
                }
            }
        }
    }
    Component {
        id: dwFallback
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 12
            spacing: 6
            SkelBone { implicitWidth: 82; implicitHeight: 11; color: root.colBoneStrong }
            Repeater { model: 3; delegate: SkelMuted { Layout.fillWidth: true; implicitHeight: 18; radius: 7 } }
            Item { Layout.fillHeight: true }
        }
    }

    component DashWidgetSkeletonCard: SkelCard {
        id: wcard
        property string widgetId: ""
        radius: Appearance.rounding?.small ?? 12

        Item {
            id: wcardViewport
            anchors.fill: parent
            clip: true
            Loader {
                id: wcardLoader
                readonly property var comfort: root._dashContentComfortSize(wcard.widgetId)
                width: Math.max(wcardViewport.width, comfort.width)
                height: Math.max(wcardViewport.height, comfort.height)
                readonly property real fittingScale: Math.max(0.001, Math.min(1,
                    wcardViewport.width / Math.max(1, width),
                    wcardViewport.height / Math.max(1, height)))
                transformOrigin: Item.TopLeft
                scale: fittingScale
                x: (wcardViewport.width - width * fittingScale) / 2
                y: (wcardViewport.height - height * fittingScale) / 2
                asynchronous: false
                sourceComponent: {
                    switch (wcard.widgetId) {
                    case "clock": return dwClock
                    case "welcome": return dwWelcome
                    case "calendar": return dwCalendar
                    case "todo": return dwTodo
                    case "weather": return dwWeather
                    case "github": return dwGithub
                    case "notifications": return dwNotifications
                    case "system": return dwSystem
                    case "media": return dwMedia
                    case "notes": return dwNotes
                    default: return dwFallback
                    }
                }
            }
        }
    }

    component DashDynamicCanvas: Item {
        id: dynCanvas
        objectName: "skelDashDynamicCanvas"
        property string tabId: "dashboard"

        readonly property var projectedWidgets: {
            void Config.revision
            const w = dynCanvas.width
            const h = dynCanvas.height
            if (w <= 4 || h <= 4)
                return []

            const isCustom = dynCanvas.tabId.length > 0 && dynCanvas.tabId !== "dashboard"
            let rawStored = []
            let refW = 0
            let refH = 0
            if (!isCustom) {
                rawStored = Config.options?.dashboard?.canvas?.widgets ?? []
                refW = Number(Config.options?.dashboard?.canvas?.workspaceWidth ?? 0)
                refH = Number(Config.options?.dashboard?.canvas?.workspaceHeight ?? 0)
            } else {
                const layouts = Array.from(Config.options?.dashboard?.customTabLayouts ?? [])
                const found = layouts.find(item => String(item?.id ?? "") === dynCanvas.tabId)
                rawStored = found?.widgets ?? []
                refW = Number(found?.workspaceWidth ?? 0)
                refH = Number(found?.workspaceHeight ?? 0)
            }

            const gridSz = Math.max(8, Number(Config.options?.dashboard?.canvas?.gridSize ?? 24))
            const proj = DashboardLayout.resolveCanvasLayout(rawStored, w, h, gridSz, {
                isCustomTab: isCustom,
                referenceWidth: refW,
                referenceHeight: refH
            })
            const result = []
            const rects = proj?.rects ?? ({})
            const ids = DashboardLayout.DEFAULT_WIDGET_IDS
            for (let i = 0; i < ids.length; ++i) {
                const id = ids[i]
                const r = rects[id]
                if (r) {
                    result.push({
                        id: id,
                        x: Number(r.x),
                        y: Number(r.y),
                        w: Math.max(1, Number(r.width)),
                        h: Math.max(1, Number(r.height))
                    })
                }
            }
            return result
        }

        Repeater {
            model: dynCanvas.projectedWidgets
            delegate: DashWidgetSkeletonCard {
                id: dynCard
                required property var modelData
                objectName: "skelDashWidget_" + String(dynCard.modelData?.id ?? "")
                widgetId: String(dynCard.modelData?.id ?? "")
                x: Number(dynCard.modelData?.x ?? 0)
                y: Number(dynCard.modelData?.y ?? 0)
                width: Number(dynCard.modelData?.w ?? 40)
                height: Number(dynCard.modelData?.h ?? 40)
            }
        }
    }

    Component {
        id: dashCanvasBodyComponent
        DashDynamicCanvas { tabId: root._dashActivePageId }
    }

    // ─── Visual Container + Render-Thread Shimmer ───
    Item {
        id: visualLayer
        anchors.fill: parent
        opacity: root._allowSmoothExit ? root._exitOpacity : 1
        scale: (root._allowSmoothExit && root.subtleScaleExit && !root._powerSaverStatic && !root.loading) ? 0.992 : 1.0
        Behavior on scale {
            enabled: root._allowSmoothExit && root.subtleScaleExit && !root._powerSaverStatic
            NumberAnimation { duration: 160; easing.type: Easing.OutCubic }
        }

        Rectangle {
            id: backdrop
            anchors.fill: parent
            visible: root.fillSurface
            radius: root.surfaceRadius
            color: Qt.alpha(root.colBase, root.backdropOpacity)
        }

        Loader {
            id: skeletonLoader
            anchors.fill: parent
            active: root.visible
            asynchronous: false
            sourceComponent: root._skeletonComponent
            layer.enabled: root._useMaskedShimmer
        }

        Item {
            id: shimmerHost
            anchors.fill: parent
            visible: root.activeAnimation

            Item {
                id: shimmerLayer
                anchors.fill: parent
                clip: true
                visible: !root._useMaskedShimmer && root.fillSurface
                property real _lastAnimWidth: 0
                onWidthChanged: {
                    if (shimmerAnim.running && Math.abs(width - _lastAnimWidth) >= 24) {
                        _lastAnimWidth = width
                        shimmerAnim.restart()
                    }
                }

                Rectangle {
                    id: shimmerBand
                    width: Math.max(120, Math.round(shimmerLayer.width * 0.28))
                    height: Math.max(shimmerLayer.height * 1.65, 220)
                    readonly property real _tiltReach: Math.ceil(Math.sin(14 * Math.PI / 180) * height * 0.5)
                    anchors.verticalCenter: parent.verticalCenter
                    rotation: 14
                    antialiasing: false
                    gradient: Gradient {
                        orientation: Gradient.Horizontal
                        GradientStop { position: 0.0; color: "transparent" }
                        GradientStop { position: 0.34; color: Qt.alpha(root.colShimmer, 0.38) }
                        GradientStop { position: 0.50; color: root.colShimmer }
                        GradientStop { position: 0.66; color: Qt.alpha(root.colShimmer, 0.38) }
                        GradientStop { position: 1.0; color: "transparent" }
                    }

                    XAnimator {
                        id: shimmerAnim
                        target: shimmerBand
                        from: -shimmerBand.width - shimmerBand._tiltReach - 24
                        to: shimmerLayer.width + shimmerBand._tiltReach + 24
                        duration: 1400
                        loops: Animation.Infinite
                        easing.type: Easing.InOutSine
                        running: root.activeAnimation
                        onStarted: shimmerLayer._lastAnimWidth = shimmerLayer.width
                    }
                }
            }

            GE.OpacityMask {
                anchors.fill: parent
                visible: root._useMaskedShimmer
                source: shimmerLayer
                maskSource: skeletonLoader
            }
        }
    }

    // ─── Per-Surface 1:1 Skeleton Archetypes ───

    Component {
        id: dashboardSkeleton
        Item {
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.fillSurface ? 16 : 0
                spacing: 12
                DashTopBar {}
                Loader {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    Layout.minimumHeight: 0
                    asynchronous: false
                    sourceComponent: {
                        const pid = root._dashActivePageId
                        if (pid === "music") return localMusicSkeleton
                        if (pid === "weeklyPlanner") return plannerSkeleton
                        if (pid === "spacedRepetition") return spacedRepetitionSkeleton
                        if (pid === "exercisesTracker") return exercisesTrackerSkeleton
                        return dashCanvasBodyComponent
                    }
                }
            }
        }
    }

    Component {
        id: dashboardTabSkeleton
        Item {
            DashDynamicCanvas {
                anchors.fill: parent
                tabId: root.dashboardTabId.length > 0 ? root.dashboardTabId : root._dashActivePageId
            }
        }
    }

    Component {
        id: overviewSkeleton
        Item {
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.fillSurface ? 12 : 0
                spacing: 12
                DashTopBar {}
                Loader {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    Layout.minimumHeight: 0
                    asynchronous: false
                    sourceComponent: {
                        const pid = root._dashActivePageId
                        if (pid === "music") return localMusicSkeleton
                        if (pid === "weeklyPlanner") return plannerSkeleton
                        if (pid === "spacedRepetition") return spacedRepetitionSkeleton
                        if (pid === "exercisesTracker") return exercisesTrackerSkeleton
                        return dashCanvasBodyComponent
                    }
                }
                // Matches SearchBar.qml: circular search badge + rounded search field pill + right Lens icon
                RowLayout {
                    visible: root._dashActivePageId === "dashboard"
                    Layout.fillWidth: true
                    Layout.minimumHeight: Math.max(36, Math.round(Appearance.sizes?.baseBarHeight ?? 40))
                    Layout.preferredHeight: Math.max(36, Math.round(Appearance.sizes?.baseBarHeight ?? 40))
                    Layout.maximumHeight: Math.max(36, Math.round(Appearance.sizes?.baseBarHeight ?? 40))
                    spacing: 6
                    Rectangle {
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 34
                        implicitHeight: 34
                        radius: 17
                        color: root.colBoneAccent
                    }
                    SkelCard {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: Math.round(height * 0.5)
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 196; implicitHeight: 11 }
                            Item { Layout.fillWidth: true }
                        }
                    }
                    SkelMuted {
                        Layout.alignment: Qt.AlignVCenter
                        implicitWidth: 26
                        implicitHeight: 26
                        radius: 8
                    }
                }
            }
        }
    }

    Component {
        id: taskviewSkeleton
        Item {
            id: tvRoot
            readonly property var tv: SkeletonLayoutState.taskViewState
            readonly property int cardCount: root.width >= 900 ? tvRoot.tv.count : Math.min(2, tvRoot.tv.count)
            readonly property real ar: Math.max(0.42, Math.min(3.6, Number(tvRoot.tv.aspectRatio ?? 1.6) || 1.6))
            readonly property real gap: 18
            readonly property real availW: Math.max(120, root.width - 48)
            readonly property real availH: Math.max(100, root.height - 32)
            readonly property real maxByWidth: (availW - Math.max(0, cardCount - 1) * gap) / Math.max(1, cardCount)
            readonly property real maxByHeight: availH * ar
            readonly property real cardW: Math.max(Math.min(96, maxByHeight), Math.min(maxByWidth, maxByHeight))
            readonly property real cardH: Math.max(48, Math.min(availH, cardW / ar))
            Row {
                anchors.centerIn: parent
                spacing: tvRoot.gap
                Repeater {
                    model: tvRoot.cardCount
                    delegate: SkelCard {
                        id: tvCard
                        required property int index
                        objectName: "skelTaskViewCard_" + tvCard.index
                        width: tvRoot.cardW
                        height: tvRoot.cardH
                        radius: 14
                        border.width: tvCard.index === tvRoot.tv.activeIndex ? 2 : 0
                        border.color: root.colBoneAccent
                        SkelMuted { anchors.fill: parent; anchors.margins: 8; radius: 10 }
                        SkelBone {
                            anchors.centerIn: parent
                            width: 24
                            height: 24
                            radius: 8
                            color: tvCard.index === tvRoot.tv.activeIndex ? root.colBoneAccent : root.colBone
                        }
                    }
                }
            }
        }
    }

    // ─── Adaptive 1:1 Settings Skeleton Resolver & Per-Page Archetypes ───
    readonly property var _settingsSnapshot: {
        if (root.resolvedKind !== "settings" && root.resolvedKind !== "settingsPage") {
            return {
                pageIndex: 2,
                categoryIndex: 0,
                categoryCount: 8,
                section: "surface",
                subTabs: [],
                activeSubTabIndex: 0,
                bodyKey: "abyssSurface"
            }
        }
        // Touch SettingsPageRegistry before reading SkeletonLayoutState.settingsPersistedState
        // so SettingsPageRegistry.Component.onCompleted legacy iiPage migration runs before
        // this binding subscribes to Persistent.states.settings.iiPage (preventing a binding loop).
        const cats = SettingsPageRegistry.defaultCategories ?? []
        const allPages = SettingsPageRegistry.pages ?? []
        const persisted = SkeletonLayoutState.settingsPersistedState
        const deepPage = Number(GlobalStates.settingsOverlayRequestedPage ?? -1)
        const deepSec = String(GlobalStates.settingsOverlayRequestedSection ?? "").trim()
        const curOverlayPage = Number(GlobalStates.settingsOverlayCurrentPage ?? -1)
        const rawIdx = root.settingsPageIndex >= 0
            ? root.settingsPageIndex
            : (deepPage >= 0
                ? deepPage
                : (curOverlayPage >= 0 ? curOverlayPage : Number(persisted?.pageIndex ?? 2)))
        const safeIdx = SettingsPageRegistry.safePageIndex(Number.isFinite(rawIdx) ? rawIdx : 2)
        let catIdx = 0
        let catPages = []
        for (let i = 0; i < cats.length; ++i) {
            const pagesArr = (cats[i]?.pages ?? []).filter(idx => allPages[idx] && SettingsPageRegistry.isPageApplicable(idx))
            if (pagesArr.indexOf(safeIdx) !== -1) {
                catIdx = i
                catPages = pagesArr
                break
            }
        }
        if (catPages.length === 0 && cats.length > 0) {
            catIdx = 0
            catPages = (cats[0]?.pages ?? []).filter(idx => allPages[idx] && SettingsPageRegistry.isPageApplicable(idx))
        }
        const curPageMeta = allPages[safeIdx] ?? ({})
        const secMap = (persisted && persisted.pageSections && typeof persisted.pageSections === "object") ? persisted.pageSections : ({})
        const savedSecEntry = secMap[String(safeIdx)]
        const savedSec = (savedSecEntry && typeof savedSecEntry === "object" && typeof savedSecEntry.section === "string") ? savedSecEntry.section : ""
        let sec = String(root.settingsSection ?? "").trim()
        if (sec.length === 0 && root.settingsPageIndex < 0 && deepPage >= 0 && deepSec.length > 0)
            sec = deepSec
        if (sec.length === 0)
            sec = savedSec
        if (sec.length === 0 && Array.isArray(curPageMeta.subTabs) && curPageMeta.subTabs.length > 0)
            sec = String(curPageMeta.subTabs[0]?.value ?? "")

        // Exact mirror of ContentPage._subTabItems
        const tabs = []
        if (catPages.length > 0) {
            for (let s = 0; s < catPages.length; ++s) {
                const pIdx = catPages[s]
                const sp = SettingsPageRegistry.pages[pIdx]
                if (!sp) continue
                const isCurPage = (pIdx === safeIdx)
                const rawSub = Array.isArray(sp.subTabs) ? sp.subTabs : []
                if (rawSub.length > 0) {
                    let matchedSub = false
                    for (let c = 0; c < rawSub.length; ++c) {
                        if (String(rawSub[c]?.value ?? "") === sec) {
                            matchedSub = true
                            break
                        }
                    }
                    for (let st = 0; st < rawSub.length; ++st) {
                        const subObj = rawSub[st]
                        if (!subObj) continue
                        const stVal = String(subObj.value ?? "")
                        const lbl = String(subObj.name ?? "")
                        tabs.push({
                            label: lbl,
                            pageIndex: pIdx,
                            value: stVal,
                            active: isCurPage && (sec === stVal || ((!matchedSub || sec.length === 0) && st === 0)),
                            approxWidth: Math.max(66, Math.min(182, Math.round((lbl.length * 6.8 + 44) * Appearance.fontSizeScale)))
                        })
                    }
                } else {
                    const lbl = String(sp.name ?? "")
                    tabs.push({
                        label: lbl,
                        pageIndex: pIdx,
                        value: String(sp.key ?? ""),
                        active: isCurPage,
                        approxWidth: Math.max(66, Math.min(182, Math.round((lbl.length * 6.8 + 44) * Appearance.fontSizeScale)))
                    })
                }
            }
        }
        const resolvedTabs = tabs.length > 1 ? tabs : []
        let activeTabIdx = 0
        for (let t = 0; t < resolvedTabs.length; ++t) {
            if (resolvedTabs[t].active) {
                activeTabIdx = t
                break
            }
        }

        let bodyKey = "generic"
        if (safeIdx === 2) bodyKey = "abyssSurface"
        else if (safeIdx === 33) bodyKey = "abyssPopups"
        else if (safeIdx === 37) bodyKey = "companion"
        else if (safeIdx === 24) bodyKey = "ai"
        else if (safeIdx === 4) bodyKey = (sec === "advanced") ? "customTheme" : "themesStyle"
        else if (safeIdx === 3) bodyKey = "wallpaper"
        else if (safeIdx === 25) bodyKey = "effects"
        else if (safeIdx === 41) bodyKey = "edgebars"
        else if (safeIdx === 23) bodyKey = "sidebars"
        else if (safeIdx === 29) bodyKey = "overview"
        else if (safeIdx === 12) bodyKey = (sec === "windows") ? "niriWindows" : ((sec === "input") ? "niriInput" : "niriDisplays")
        else if (safeIdx === 1) bodyKey = "system"
        else if (safeIdx === 7) bodyKey = "services"
        else if (safeIdx === 40) bodyKey = "about"
        else if (safeIdx === 38) bodyKey = "integrations"
        else if (safeIdx === 39) bodyKey = (sec === "autostart") ? "appsAutostart" : ((sec === "portable") ? "appsPortable" : "appsDefault")
        else if (safeIdx === 6) bodyKey = (sec === "snipping") ? "toolsSnipping" : "tools"

        return {
            pageIndex: safeIdx,
            categoryIndex: catIdx,
            categoryCount: Math.max(1, cats.length),
            section: sec,
            subTabs: resolvedTabs,
            activeSubTabIndex: activeTabIdx,
            bodyKey: bodyKey
        }
    }

    component SetCardHeader: RowLayout {
        id: sch
        property real titleWidth: 148
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.minimumHeight: 26
        Layout.preferredHeight: 26
        Layout.maximumHeight: 26
        spacing: 9
        Rectangle {
            implicitWidth: 26
            implicitHeight: 26
            radius: 13
            color: root.colBoneMuted
            SkelAccent { anchors.centerIn: parent; width: 12; height: 12; radius: 4 }
        }
        SkelBone { implicitWidth: sch.titleWidth; implicitHeight: 13; radius: 5; color: root.colBoneStrong }
        Item { Layout.fillWidth: true }
    }

    component SetSliderTile: Rectangle {
        id: sst
        property real labelWidth: 94
        property bool accentBadge: false
        property bool showBadge: true
        property real fillFrac: 0.72
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.minimumHeight: 62
        Layout.preferredHeight: 62
        Layout.maximumHeight: 62
        radius: 11
        color: root.colBoneMuted
        ColumnLayout {
            anchors.fill: parent
            anchors.leftMargin: 12
            anchors.rightMargin: 12
            anchors.topMargin: 9
            anchors.bottomMargin: 9
            spacing: 7
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                SkelBone { implicitWidth: sst.labelWidth; implicitHeight: 10; radius: 4.5; color: root.colBoneStrong }
                Item { Layout.fillWidth: true }
                Rectangle {
                    visible: sst.showBadge
                    implicitWidth: 58
                    implicitHeight: 20
                    radius: 10
                    color: sst.accentBadge ? root.colBoneAccent : root.colCardFill
                }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                SkelBone { implicitWidth: 14; implicitHeight: 14; radius: 7; color: root.colBone }
                Rectangle {
                    Layout.fillWidth: true
                    implicitHeight: 18
                    radius: 6
                    color: root.colCardFill
                    Rectangle {
                        anchors.left: parent.left
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        width: Math.max(16, Math.round(parent.width * sst.fillFrac))
                        radius: 6
                        color: root.colBone
                    }
                }
                SkelBone { implicitWidth: 14; implicitHeight: 14; radius: 7; color: root.colBone }
            }
        }
    }

    component SetSwitchRow: RowLayout {
        id: ssw
        property real labelWidth: 108
        property bool active: false
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.minimumHeight: 28
        Layout.preferredHeight: 28
        Layout.maximumHeight: 28
        spacing: 8
        SkelBone { implicitWidth: 16; implicitHeight: 16; radius: 5 }
        SkelBone { implicitWidth: ssw.labelWidth; implicitHeight: 10; radius: 4.5; color: root.colBoneStrong }
        Item { Layout.fillWidth: true }
        Rectangle {
            implicitWidth: 38
            implicitHeight: 20
            radius: 10
            color: ssw.active ? root.colBoneAccent : root.colBoneMuted
            border.width: 1
            border.color: root.colDivider
            Rectangle {
                anchors.verticalCenter: parent.verticalCenter
                x: ssw.active ? parent.width - width - 3 : 3
                width: 14
                height: 14
                radius: 7
                color: ssw.active ? root.colBoneStrong : root.colBone
            }
        }
    }

    component SetSegBar: RowLayout {
        id: ssb
        objectName: "skelSetSegBar"
        property int count: 3
        property int activeIndex: 0
        Layout.fillWidth: true
        Layout.fillHeight: false
        Layout.minimumHeight: 28
        Layout.preferredHeight: 28
        Layout.maximumHeight: 28
        spacing: 6
        Repeater {
            model: ssb.count
            delegate: Rectangle {
                id: ssbItem
                required property int index
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: 14
                color: ssbItem.index === ssb.activeIndex ? root.colBoneAccent : root.colBoneMuted
                SkelBone {
                    anchors.centerIn: parent
                    width: Math.min(parent.width - 18, 66)
                    height: 9
                    radius: 4.5
                    color: ssbItem.index === ssb.activeIndex ? root.colBoneStrong : root.colBone
                }
            }
        }
    }

    // Page 2 / surface: Abyss & Bar -> Surface & Waves (exact Perimeter & Liquid Frame)
    Component {
        id: setPageAbyssSurface
        ColumnLayout {
            id: spAS
            objectName: "skelSettingsBody_abyssSurface"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 12
                    SetCardHeader { titleWidth: 168 }
                    ColumnLayout {
                        Layout.fillWidth: true
                        spacing: 5
                        SkelBone { implicitWidth: 136; implicitHeight: 11; color: root.colBoneStrong }
                        SkelMuted { implicitWidth: 196; implicitHeight: 8 }
                        SetSegBar { count: 3; activeIndex: 0; Layout.topMargin: 2 }
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spAS.width >= 540 ? 2 : 1
                        columnSpacing: 16
                        rowSpacing: 8
                        SetSwitchRow { labelWidth: 88; active: false }
                        SetSwitchRow { labelWidth: 116; active: false }
                    }
                    SkelMuted { implicitWidth: 96; implicitHeight: 10; Layout.topMargin: 2 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spAS.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 96; accentBadge: false; fillFrac: 1.0 }
                        SetSliderTile { labelWidth: 136; accentBadge: true; fillFrac: 1.0 }
                        SetSliderTile { labelWidth: 84; accentBadge: true; fillFrac: 0.08 }
                        SetSliderTile { labelWidth: 74; accentBadge: true; fillFrac: 0.08 }
                    }
                    SetSliderTile { labelWidth: 72; accentBadge: true; fillFrac: 0.08 }
                    SkelMuted { implicitWidth: 124; implicitHeight: 10; Layout.topMargin: 2 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spAS.width >= 680 ? 3 : (spAS.width >= 440 ? 2 : 1)
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 68; showBadge: false; fillFrac: 0.45 }
                        SetSliderTile { labelWidth: 92; showBadge: false; fillFrac: 0.34 }
                        SetSliderTile { labelWidth: 94; showBadge: false; fillFrac: 0.50 }
                        SetSliderTile { labelWidth: 72; showBadge: false; fillFrac: 0.08 }
                        SetSliderTile { labelWidth: 84; showBadge: false; fillFrac: 0.08 }
                        SetSliderTile { labelWidth: 64; showBadge: false; fillFrac: 0.50 }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
        }
    }

    // Page 2 / bar: Abyss & Bar -> Workspaces & Bar
    Component {
        id: setPageAbyssBar
        ColumnLayout {
            id: spAB
            objectName: "skelSettingsBody_abyssBar"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 224
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 142 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spAB.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 10
                        Repeater { model: 4; delegate: SetSwitchRow { required property int index; labelWidth: 108; active: index % 2 === 0 } }
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spAB.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 96; showBadge: false; fillFrac: 0.55 }
                        SetSliderTile { labelWidth: 112; showBadge: false; fillFrac: 0.40 }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 200
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 122 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spAB.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 10
                        Repeater { model: 6; delegate: SetSwitchRow { required property int index; labelWidth: 112 + (index % 3) * 18; active: index < 3 } }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 168
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 148 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spAB.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 92; showBadge: false; fillFrac: 0.45 }
                        SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.62 }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 33: Notifications & Popups
    Component {
        id: setPageAbyssPopups
        ColumnLayout {
            id: spAP
            objectName: "skelSettingsBody_abyssPopups"
            spacing: SettingsMaterialPreset.pageSpacing
            GridLayout {
                Layout.fillWidth: true
                Layout.fillHeight: true
                columns: spAP.width >= 740 ? 2 : 1
                columnSpacing: 12
                rowSpacing: 12
                SkelCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: SettingsMaterialPreset.cardRadius
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 10
                        SetCardHeader { titleWidth: 156 }
                        SetSegBar { count: 4; activeIndex: 1 }
                        Repeater { model: 5; delegate: SetSwitchRow { required property int index; labelWidth: 116 + (index % 2) * 24; active: index < 3 } }
                        SetSliderTile { labelWidth: 98; showBadge: false; fillFrac: 0.48 }
                        Item { Layout.fillHeight: true }
                    }
                }
                SkelCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: SettingsMaterialPreset.cardRadius
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 10
                        SetCardHeader { titleWidth: 148 }
                        Repeater { model: 4; delegate: SetSwitchRow { required property int index; labelWidth: 112 + (index % 3) * 18; active: index % 2 === 0 } }
                        SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.62 }
                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }

    // Page 37: Companion
    Component {
        id: setPageCompanion
        ColumnLayout {
            id: spComp
            objectName: "skelSettingsBody_companion"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 228
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 12
                    RowLayout {
                        Layout.fillWidth: true
                        SetCardHeader { titleWidth: 132 }
                        Rectangle { implicitWidth: 40; implicitHeight: 22; radius: 11; color: root.colBoneAccent }
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        columns: spComp.width >= 640 ? 6 : 3
                        columnSpacing: 8
                        rowSpacing: 8
                        Repeater {
                            model: 6
                            delegate: Rectangle {
                                id: compCastDel
                                required property int index
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.minimumHeight: 74
                                radius: 12
                                color: compCastDel.index === 0 ? root.colBoneAccent : root.colBoneMuted
                                Column {
                                    anchors.centerIn: parent
                                    spacing: 6
                                    SkelBone { anchors.horizontalCenter: parent.horizontalCenter; width: 32; height: 32; radius: 16; color: compCastDel.index === 0 ? root.colBoneStrong : root.colBone }
                                    SkelBone { anchors.horizontalCenter: parent.horizontalCenter; width: 44; height: 9 }
                                }
                            }
                        }
                    }
                    SetSegBar { count: 4; activeIndex: 1 }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 144 }
                    SetSegBar { count: 3; activeIndex: 1 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spComp.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 108; showBadge: false; fillFrac: 0.56 }
                        SetSliderTile { labelWidth: 118; showBadge: false; fillFrac: 0.64 }
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spComp.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 4; delegate: SetSwitchRow { required property int index; labelWidth: 114; active: index < 2 } }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
        }
    }

    // Page 24: AI
    Component {
        id: setPageAi
        ColumnLayout {
            id: spAi
            objectName: "skelSettingsBody_ai"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 196
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 126 }
                    SetSegBar { count: 4; activeIndex: 0 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spAi.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 8
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 10 }
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 10 }
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 10 }
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 10 }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 244
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 152 }
                    SetSegBar { count: 3; activeIndex: 1 }
                    Repeater { model: 4; delegate: SetSwitchRow { required property int index; labelWidth: 128 + (index % 2) * 26; active: index < 2 } }
                    Item { Layout.fillHeight: true }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 184
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 138 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spAi.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.50 }
                        SetSliderTile { labelWidth: 96; showBadge: false; fillFrac: 0.36 }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 4 / colors: Appearance -> Themes & Style (exact Color Themes 3-col preset grid)
    Component {
        id: setPageThemesStyle
        ColumnLayout {
            id: spTS
            objectName: "skelSettingsBody_themesStyle"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 11

                    SetCardHeader { titleWidth: 118 }

                    // Preset filter row (left title+desc, right 3-pill All|Dark|Light)
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        ColumnLayout {
                            spacing: 4
                            SkelBone { implicitWidth: 88; implicitHeight: 11; color: root.colBoneStrong }
                            SkelMuted { implicitWidth: 192; implicitHeight: 8 }
                        }
                        Item { Layout.fillWidth: true }
                        Rectangle {
                            objectName: "skelThemesFilterPill"
                            implicitWidth: 166
                            implicitHeight: 30
                            radius: 10
                            color: root.colBoneMuted
                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 3
                                spacing: 3
                                SkelMuted { Layout.fillWidth: true; Layout.fillHeight: true; radius: 7; color: "transparent" }
                                SkelAccent { Layout.fillWidth: true; Layout.fillHeight: true; radius: 7 }
                                SkelMuted { Layout.fillWidth: true; Layout.fillHeight: true; radius: 7; color: "transparent" }
                            }
                        }
                    }

                    // Search bar + right Soften button
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 34
                            radius: 10
                            color: root.colBoneMuted
                            Row {
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.left: parent.left
                                anchors.leftMargin: 10
                                spacing: 8
                                SkelBone { anchors.verticalCenter: parent.verticalCenter; width: 14; height: 14; radius: 7 }
                                SkelBone { anchors.verticalCenter: parent.verticalCenter; width: 64; height: 9; opacity: 0.65 }
                            }
                        }
                        SkelAccent { implicitWidth: 78; implicitHeight: 34; radius: 10 }
                    }

                    // 7 tag filter pills (All active + Pastel, Vibrant, Minimal, Retro, Nature, Neon)
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 28
                        spacing: 6
                        SkelAccent { Layout.fillWidth: true; implicitHeight: 28; radius: 10 }
                        Repeater {
                            model: spTS.width >= 660 ? 6 : 4
                            delegate: Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 28
                                radius: 10
                                color: "transparent"
                                SkelMuted { anchors.centerIn: parent; width: Math.min(parent.width - 8, 56); height: 9; radius: 4.5 }
                            }
                        }
                    }

                    // Wallpaper Colors header + 8 horizontal swatches
                    RowLayout {
                        Layout.fillWidth: true
                        SkelMuted { implicitWidth: 96; implicitHeight: 9 }
                        Item { Layout.fillWidth: true }
                        SkelMuted { implicitWidth: 62; implicitHeight: 8 }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        Layout.minimumHeight: 28
                        Layout.preferredHeight: 28
                        Layout.maximumHeight: 28
                        spacing: 6
                        Repeater {
                            model: 8
                            delegate: Rectangle {
                                required property int index
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                radius: 7
                                color: index >= 6 ? root.colBone : root.colBoneMuted
                                border.width: 1
                                border.color: root.colDivider
                            }
                        }
                    }

                    // Style > Presets header + 3-column grid of theme preset cards
                    SkelMuted { implicitWidth: 88; implicitHeight: 9; Layout.topMargin: 2 }
                    GridLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        columns: spTS.width >= 620 ? 3 : 2
                        columnSpacing: 10
                        rowSpacing: 8
                        Repeater {
                            model: (spTS.width >= 620 ? 3 : 2) * 8
                            delegate: Rectangle {
                                id: presetDel
                                required property int index
                                Layout.fillWidth: true
                                Layout.preferredHeight: 40
                                radius: 10
                                color: root.colBoneMuted
                                border.width: presetDel.index === 0 ? 1.5 : 0
                                border.color: root.colBoneAccent
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 10
                                    anchors.rightMargin: 10
                                    spacing: 8
                                    Rectangle {
                                        implicitWidth: 36
                                        implicitHeight: 18
                                        radius: 9
                                        color: root.colCardFill
                                        Row {
                                            anchors.centerIn: parent
                                            spacing: 3
                                            SkelAccent { width: 6; height: 6; radius: 3 }
                                            SkelBone { width: 6; height: 6; radius: 3 }
                                            SkelBone { width: 6; height: 6; radius: 3; color: root.colBoneStrong }
                                        }
                                    }
                                    SkelBone {
                                        Layout.fillWidth: true
                                        Layout.maximumWidth: 92 + (presetDel.index % 3) * 22
                                        implicitHeight: 10
                                        color: presetDel.index === 0 ? root.colBoneStrong : root.colBone
                                    }
                                    Item { Layout.fillWidth: true }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Page 4 / advanced: Appearance -> Custom Theme Editor
    Component {
        id: setPageCustomTheme
        ColumnLayout {
            id: spCT
            objectName: "skelSettingsBody_customTheme"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 12
                    RowLayout {
                        Layout.fillWidth: true
                        SetCardHeader { titleWidth: 158 }
                        SkelAccent { implicitWidth: 74; implicitHeight: 28; radius: 14 }
                        SkelMuted { implicitWidth: 74; implicitHeight: 28; radius: 14 }
                    }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 84
                        radius: 12
                        color: root.colBoneMuted
                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 10
                            Repeater {
                                model: 6
                                delegate: SkelBone { required property int index; Layout.fillWidth: true; Layout.fillHeight: true; radius: 8; color: index === 0 ? root.colBoneAccent : root.colBone }
                            }
                        }
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        columns: spCT.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        Repeater {
                            model: 8
                            delegate: Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 48
                                radius: 10
                                color: root.colBoneMuted
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    spacing: 10
                                    SkelAccent { implicitWidth: 26; implicitHeight: 26; radius: 8 }
                                    SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 112; implicitHeight: 10; color: root.colBoneStrong }
                                    Item { Layout.fillWidth: true }
                                    SkelMuted { implicitWidth: 64; implicitHeight: 22; radius: 6; color: root.colCardFill }
                                }
                            }
                        }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
        }
    }

    // Page 3: Appearance -> Wallpaper (2-column Studio Wallpaper Preview + Source & Shuffle)
    Component {
        id: setPageWallpaper
        ColumnLayout {
            id: spWP
            objectName: "skelSettingsBody_wallpaper"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 274
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 12
                    SetCardHeader { titleWidth: 146 }
                    GridLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        columns: spWP.width >= 680 ? 2 : 1
                        columnSpacing: 16
                        rowSpacing: 12
                        Rectangle {
                            objectName: "skelWallpaperStudioPreview"
                            Layout.fillWidth: true
                            Layout.preferredWidth: 400
                            Layout.minimumWidth: 0
                            Layout.fillHeight: true
                            Layout.minimumHeight: 156
                            radius: 12
                            color: root.colBoneMuted
                            SkelAccent { anchors.centerIn: parent; width: 42; height: 42; radius: 21 }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.preferredWidth: 400
                            Layout.minimumWidth: 0
                            Layout.fillHeight: true
                            spacing: 10
                            SetSegBar { count: 3; activeIndex: 0 }
                            SetSliderTile { labelWidth: 78; showBadge: false; fillFrac: 0.25 }
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: false
                                Layout.minimumHeight: 32
                                Layout.preferredHeight: 32
                                Layout.maximumHeight: 32
                                spacing: 8
                                SkelAccent { Layout.fillWidth: true; implicitHeight: 32; radius: 16 }
                                SkelMuted { Layout.fillWidth: true; implicitHeight: 32; radius: 16 }
                            }
                            Item { Layout.fillHeight: true }
                        }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 224
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 178 }
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        Layout.preferredHeight: 34
                        Layout.maximumHeight: 34
                        spacing: 8
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 10 }
                        SkelAccent { implicitWidth: 88; implicitHeight: 34; radius: 10 }
                    }
                    SetSegBar { count: 3; activeIndex: 0 }
                    GridLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        columns: spWP.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 4; delegate: SetSwitchRow { required property int index; labelWidth: 120; active: index % 2 === 0 } }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 156
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 162 }
                    SetSegBar { count: 4; activeIndex: 1 }
                    SetSliderTile { labelWidth: 110; showBadge: false; fillFrac: 0.55 }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 25: Appearance -> Effects & Visuals
    Component {
        id: setPageEffects
        ColumnLayout {
            id: spEF
            objectName: "skelSettingsBody_effects"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 144
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 112 }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 12
                        ColumnLayout {
                            spacing: 4
                            SkelBone { implicitWidth: 132; implicitHeight: 11; color: root.colBoneStrong }
                            SkelMuted { implicitWidth: 212; implicitHeight: 8 }
                        }
                        Item { Layout.fillWidth: true }
                        SkelMuted { objectName: "skelEffectsBlurCombo"; implicitWidth: 176; implicitHeight: 34; radius: 10 }
                    }
                    SetSwitchRow { labelWidth: 144; active: false }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 178
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 144 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spEF.width >= 660 ? 2 : 1
                        uniformCellWidths: columns === 2
                        columnSpacing: 16
                        rowSpacing: 8
                        Repeater {
                            model: 5
                            delegate: RowLayout {
                                Layout.fillWidth: true
                                spacing: 10
                                SkelBone { implicitWidth: 16; implicitHeight: 16; radius: 5 }
                                SkelBone { implicitWidth: 104; implicitHeight: 10 }
                                Item { Layout.fillWidth: true }
                                SkelMuted { implicitWidth: 126; implicitHeight: 28; radius: 8 }
                            }
                        }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 148
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 158 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spEF.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 96; showBadge: false; fillFrac: 0.42 }
                        SetSliderTile { labelWidth: 96; showBadge: false; fillFrac: 0.30 }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 148
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 142 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spEF.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 108; showBadge: false; fillFrac: 0.56 }
                        SetSliderTile { labelWidth: 88; showBadge: false; fillFrac: 0.38 }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 41: Panels & Dock -> Edgebars & Corners
    Component {
        id: setPageEdgebars
        ColumnLayout {
            id: spEB
            objectName: "skelSettingsBody_edgebars"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 238
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 112 }
                    SetSwitchRow { labelWidth: 186; active: true }
                    SetSwitchRow { labelWidth: 210; active: true }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spEB.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 74; showBadge: false; fillFrac: 0.42 }
                        SetSliderTile { labelWidth: 74; showBadge: false; fillFrac: 0.56 }
                        SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.36 }
                        SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.48 }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 238
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 118 }
                    SetSwitchRow { labelWidth: 186; active: true }
                    SetSwitchRow { labelWidth: 210; active: true }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spEB.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 74; showBadge: false; fillFrac: 0.42 }
                        SetSliderTile { labelWidth: 74; showBadge: false; fillFrac: 0.56 }
                        SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.36 }
                        SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.48 }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 224
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 148 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spEB.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 6; delegate: SetSwitchRow { required property int index; labelWidth: 116 + (index % 2) * 26; active: index < 3 } }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 23: Panels & Dock -> Sidebars
    Component {
        id: setPageSidebars
        ColumnLayout {
            id: spSB
            objectName: "skelSettingsBody_sidebars"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 226
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 116 }
                    SetSegBar { count: 3; activeIndex: 0 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spSB.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 88; showBadge: false; fillFrac: 0.48 }
                        SetSliderTile { labelWidth: 96; showBadge: false; fillFrac: 0.68 }
                    }
                    SetSwitchRow { labelWidth: 136; active: true }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 232
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 122 }
                    SetSegBar { count: 3; activeIndex: 1 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spSB.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 6; delegate: SetSwitchRow { required property int index; labelWidth: 112 + (index % 2) * 24; active: index < 4 } }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 29: Panels & Dock -> Overview
    Component {
        id: setPageOverview
        ColumnLayout {
            id: spOV
            objectName: "skelSettingsBody_overview"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 210
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 124 }
                    SetSegBar { count: 2; activeIndex: 0 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spOV.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        SetSwitchRow { labelWidth: 134; active: true }
                        SetSwitchRow { labelWidth: 118; active: false }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 164
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 132 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spOV.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 96; showBadge: false; fillFrac: 0.50 }
                        SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.62 }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 12 / displays: Display & Windows -> Displays & Monitors
    Component {
        id: setPageNiriDisplays
        ColumnLayout {
            id: spND
            objectName: "skelSettingsBody_niriDisplays"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 286
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 178 }
                    Rectangle {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: 150
                        radius: 12
                        color: root.colBoneMuted
                        Rectangle {
                            anchors.centerIn: parent
                            width: Math.min(240, parent.width * 0.36)
                            height: Math.min(132, parent.height * 0.72)
                            radius: 10
                            color: root.colCardFill
                            border.width: 2
                            border.color: root.colBoneAccent
                            Column {
                                anchors.centerIn: parent
                                spacing: 5
                                SkelBone { anchors.horizontalCenter: parent.horizontalCenter; width: 64; height: 11; color: root.colBoneStrong }
                                SkelMuted { anchors.horizontalCenter: parent.horizontalCenter; width: 92; height: 8 }
                            }
                        }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 10
                        SkelBone { implicitWidth: 108; implicitHeight: 10 }
                        Item { Layout.fillWidth: true }
                        SkelMuted { implicitWidth: 196; implicitHeight: 30; radius: 9 }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 104 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spND.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 36; radius: 10 }
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 36; radius: 10 }
                    }
                    SetSegBar { count: 5; activeIndex: 2 }
                    SetSliderTile { labelWidth: 74; showBadge: false; fillFrac: 0.45 }
                    Item { Layout.fillHeight: true }
                }
            }
        }
    }

    // Page 12 / windows: Display & Windows -> Windows & Tiling
    Component {
        id: setPageNiriWindows
        ColumnLayout {
            id: spNW
            objectName: "skelSettingsBody_niriWindows"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 244
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 164 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spNW.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 88; showBadge: false; fillFrac: 0.36 }
                        SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.48 }
                        SetSliderTile { labelWidth: 96; showBadge: false; fillFrac: 0.30 }
                        SetSliderTile { labelWidth: 112; showBadge: false; fillFrac: 0.52 }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 196
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 196 }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        Repeater { model: 6; delegate: SkelMuted { required property int index; implicitWidth: 32; implicitHeight: 24; radius: 8; color: index === 0 ? root.colBoneAccent : root.colBoneMuted } }
                        Item { Layout.fillWidth: true }
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spNW.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 4; delegate: SetSwitchRow { required property int index; labelWidth: 122; active: index < 2 } }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 176
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 148 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spNW.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 4; delegate: SetSwitchRow { required property int index; labelWidth: 118; active: index % 2 === 0 } }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 12 / input: Display & Windows -> Input
    Component {
        id: setPageNiriInput
        ColumnLayout {
            id: spNI
            objectName: "skelSettingsBody_niriInput"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 210
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 86 }
                    SetSegBar { count: 3; activeIndex: 0 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spNI.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 108; showBadge: false; fillFrac: 0.52 }
                        SetSliderTile { labelWidth: 96; showBadge: false; fillFrac: 0.62 }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 238
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 112 }
                    SetSegBar { count: 3; activeIndex: 1 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spNI.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 6; delegate: SetSwitchRow { required property int index; labelWidth: 124; active: index < 3 } }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 160
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 104 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spNI.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 96; showBadge: false; fillFrac: 0.45 }
                        SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.58 }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 1: System & Power -> System
    Component {
        id: setPageSystem
        ColumnLayout {
            id: spSys
            objectName: "skelSettingsBody_system"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 218
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 196 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spSys.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 36; radius: 10 }
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 36; radius: 10 }
                    }
                    SetSliderTile { labelWidth: 112; showBadge: false; fillFrac: 0.64 }
                    SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.42 }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 238
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 136 }
                    SetSegBar { count: 3; activeIndex: 1 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spSys.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 6; delegate: SetSwitchRow { required property int index; labelWidth: 122 + (index % 2) * 20; active: index < 3 } }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 164
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 128 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spSys.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 4; delegate: SetSwitchRow { required property int index; labelWidth: 118; active: index % 2 === 0 } }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 7: System & Power -> Search & Services
    Component {
        id: setPageServices
        ColumnLayout {
            id: spSrv
            objectName: "skelSettingsBody_services"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 224
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 142 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spSrv.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 104; showBadge: false; fillFrac: 0.40 }
                        SetSliderTile { labelWidth: 116; showBadge: false; fillFrac: 0.55 }
                    }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spSrv.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        SetSwitchRow { labelWidth: 132; active: true }
                        SetSwitchRow { labelWidth: 118; active: false }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 172
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 148 }
                    SetSegBar { count: 2; activeIndex: 0 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spSrv.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 36; radius: 10 }
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 36; radius: 10 }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 168
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 144 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spSrv.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 4; delegate: SetSwitchRow { required property int index; labelWidth: 118; active: index < 2 } }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 40: System & Power -> About (1:1 Hero + System & Session 1-col list + Quick Links 4-row list)
    Component {
        id: setPageAbout
        ColumnLayout {
            id: spAb
            objectName: "skelSettingsBody_about"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 132
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 12
                    SetCardHeader { titleWidth: 132 }
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        spacing: 16
                        Rectangle {
                            implicitWidth: 56
                            implicitHeight: 56
                            radius: 12
                            color: root.colBoneAccent
                            SkelBone { anchors.centerIn: parent; width: 28; height: 28; radius: 14; color: root.colBoneStrong }
                        }
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 6
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                SkelBone { implicitWidth: 42; implicitHeight: 15; color: root.colBoneStrong }
                                SkelAccent { implicitWidth: 96; implicitHeight: 20; radius: 10 }
                                Item { Layout.fillWidth: true }
                            }
                            SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 310; implicitHeight: 9 }
                        }
                        SkelMuted { implicitWidth: 126; implicitHeight: 34; radius: 17 }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 284
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 136 }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        spacing: 8
                        Repeater {
                            model: 7
                            delegate: ColumnLayout {
                                id: abInfoDel
                                required property int index
                                Layout.fillWidth: true
                                Layout.fillHeight: false
                                spacing: 8
                                Rectangle {
                                    visible: abInfoDel.index > 0
                                    Layout.fillWidth: true
                                    implicitHeight: 1
                                    color: root.colDivider
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 18
                                    spacing: 12
                                    SkelMuted { implicitWidth: 74 + (abInfoDel.index % 3) * 14; implicitHeight: 9 }
                                    Item { Layout.fillWidth: true }
                                    SkelBone { implicitWidth: 96 + (abInfoDel.index % 4) * 34; implicitHeight: 9; color: root.colBoneStrong }
                                }
                            }
                        }
                    }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.fillHeight: true
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 98 }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        spacing: 8
                        Repeater {
                            model: 4
                            delegate: ColumnLayout {
                                id: abLinkDel
                                required property int index
                                Layout.fillWidth: true
                                Layout.fillHeight: false
                                spacing: 8
                                Rectangle {
                                    visible: abLinkDel.index > 0
                                    Layout.fillWidth: true
                                    implicitHeight: 1
                                    color: root.colDivider
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 36
                                    spacing: 12
                                    SkelBone { implicitWidth: 20; implicitHeight: 20; radius: 6 }
                                    ColumnLayout {
                                        spacing: 4
                                        SkelBone { implicitWidth: 118 + (abLinkDel.index % 3) * 24; implicitHeight: 10; color: root.colBoneStrong }
                                        SkelMuted { implicitWidth: Math.min(280, Math.max(120, spAb.width * 0.42)); implicitHeight: 8 }
                                    }
                                    Item { Layout.fillWidth: true }
                                    SkelMuted { objectName: "skelAboutQuickLinkChevron_" + abLinkDel.index; implicitWidth: 16; implicitHeight: 16; radius: 8 }
                                }
                            }
                        }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
        }
    }

    // Page 38: Integrations -> Built-in / Optional Plugins (1:1 single card with status bar + plugin rows)
    Component {
        id: setPageIntegrations
        ColumnLayout {
            id: spInt
            objectName: "skelSettingsBody_integrations"
            readonly property bool isOptional: (root._settingsSnapshot?.section ?? "builtin") === "optional"
            readonly property int rowCount: spInt.isOptional ? 3 : 6
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 114 + spInt.rowCount * 63
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 12
                    SetCardHeader { titleWidth: spInt.isOptional ? 128 : 118 }
                    // Package status & action toolbar row (Alis-Intergration 1.0.0 · 6/6 installed | Check updates | Refresh)
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        Layout.preferredHeight: 36
                        spacing: 10
                        SkelAccent { implicitWidth: 18; implicitHeight: 18; radius: 9 }
                        ColumnLayout {
                            spacing: 4
                            SkelBone { implicitWidth: 182; implicitHeight: 11; color: root.colBoneStrong }
                            SkelMuted { implicitWidth: 124; implicitHeight: 8 }
                        }
                        Item { Layout.fillWidth: true }
                        SkelMuted { objectName: "skelIntCheckUpdatesBtn"; implicitWidth: 112; implicitHeight: 32; radius: 16 }
                        SkelMuted { implicitWidth: 86; implicitHeight: 32; radius: 16 }
                    }
                    // Compact plugin rows inside the single card
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: false
                        spacing: 8
                        Repeater {
                            model: spInt.rowCount
                            delegate: ColumnLayout {
                                id: intRowDel
                                required property int index
                                Layout.fillWidth: true
                                Layout.fillHeight: false
                                spacing: 8
                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 1
                                    color: root.colDivider
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 46
                                    spacing: 12
                                    Rectangle {
                                        implicitWidth: 34
                                        implicitHeight: 34
                                        radius: 10
                                        color: root.colBoneMuted
                                        SkelBone { anchors.centerIn: parent; width: 16; height: 16; radius: 5 }
                                    }
                                    ColumnLayout {
                                        spacing: 5
                                        SkelBone { implicitWidth: 108 + (intRowDel.index % 3) * 24; implicitHeight: 11; color: root.colBoneStrong }
                                        SkelMuted { implicitWidth: Math.min(276, Math.max(110, spInt.width * 0.36)); implicitHeight: 8 }
                                    }
                                    Item { Layout.fillWidth: true }
                                    SkelMuted { implicitWidth: 64; implicitHeight: 22; radius: 11 }
                                    Rectangle {
                                        objectName: "skelIntRowSwitch_" + intRowDel.index
                                        implicitWidth: 38
                                        implicitHeight: 20
                                        radius: 10
                                        color: (!spInt.isOptional || intRowDel.index === 0) ? root.colBoneAccent : root.colBoneMuted
                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            x: (!spInt.isOptional || intRowDel.index === 0) ? parent.width - width - 3 : 3
                                            width: 14
                                            height: 14
                                            radius: 7
                                            color: (!spInt.isOptional || intRowDel.index === 0) ? root.colBoneStrong : root.colBone
                                        }
                                    }
                                    SkelMuted { implicitWidth: 16; implicitHeight: 16; radius: 8 }
                                }
                            }
                        }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 39 / primary & utilities: Applications -> Default Apps / Utilities
    Component {
        id: setPageAppsDefault
        ColumnLayout {
            id: spApp
            objectName: "skelSettingsBody_appsDefault"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: spApp.width >= 600 ? 320 : 540
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 12
                    SetCardHeader { titleWidth: 158 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spApp.width >= 600 ? 2 : 1
                        uniformCellWidths: columns === 2
                        columnSpacing: 12
                        rowSpacing: 10
                        Repeater {
                            model: 8
                            delegate: Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 54
                                radius: 11
                                color: root.colBoneMuted
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 10
                                    spacing: 10
                                    SkelBone { implicitWidth: 26; implicitHeight: 26; radius: 8 }
                                    ColumnLayout {
                                        spacing: 4
                                        SkelBone { implicitWidth: 84; implicitHeight: 10; color: root.colBoneStrong }
                                        SkelMuted { implicitWidth: 112; implicitHeight: 8 }
                                    }
                                    Item { Layout.fillWidth: true }
                                    SkelMuted { implicitWidth: 96; implicitHeight: 28; radius: 8; color: root.colCardFill }
                                }
                            }
                        }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 39 / portable: Applications -> Portable Apps
    Component {
        id: setPageAppsPortable
        ColumnLayout {
            objectName: "skelSettingsBody_appsPortable"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 196
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    RowLayout {
                        Layout.fillWidth: true
                        SetCardHeader { titleWidth: 172 }
                        SkelAccent { implicitWidth: 94; implicitHeight: 28; radius: 14 }
                    }
                    Repeater {
                        model: 2
                        delegate: Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 46
                            radius: 10
                            color: root.colBoneMuted
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10
                                SkelBone { implicitWidth: 22; implicitHeight: 22; radius: 6 }
                                SkelBone { implicitWidth: 136; implicitHeight: 10; color: root.colBoneStrong }
                                Item { Layout.fillWidth: true }
                                SkelMuted { implicitWidth: 72; implicitHeight: 24; radius: 12; color: root.colCardFill }
                            }
                        }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 39 / autostart: Applications -> Autostart
    Component {
        id: setPageAppsAutostart
        ColumnLayout {
            objectName: "skelSettingsBody_appsAutostart"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 432
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    RowLayout {
                        Layout.fillWidth: true
                        SetCardHeader { titleWidth: 118 }
                        SkelAccent { implicitWidth: 96; implicitHeight: 30; radius: 15 }
                    }
                    Repeater {
                        model: 6
                        delegate: Rectangle {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 50
                            radius: 10
                            color: root.colBoneMuted
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 12
                                anchors.rightMargin: 12
                                spacing: 10
                                SkelBone { implicitWidth: 24; implicitHeight: 24; radius: 7 }
                                ColumnLayout {
                                    spacing: 4
                                    SkelBone { implicitWidth: 132; implicitHeight: 10; color: root.colBoneStrong }
                                    SkelMuted { implicitWidth: 210; implicitHeight: 8 }
                                }
                                Item { Layout.fillWidth: true }
                                Rectangle { implicitWidth: 36; implicitHeight: 20; radius: 10; color: root.colBoneAccent }
                                SkelMuted { implicitWidth: 24; implicitHeight: 24; radius: 12; color: root.colCardFill }
                            }
                        }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 6: Tools -> Screen Recording
    Component {
        id: setPageTools
        ColumnLayout {
            id: spTl
            objectName: "skelSettingsBody_tools"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 332
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 138 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spTl.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 4; delegate: SetSwitchRow { required property int index; labelWidth: 128; active: index !== 1 } }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 10 }
                        SkelAccent { implicitWidth: 84; implicitHeight: 34; radius: 10 }
                    }
                    SetSegBar { count: 5; activeIndex: 1 }
                    SetSegBar { count: 4; activeIndex: 1 }
                }
            }
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 192
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 196 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spTl.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 2; delegate: SetSwitchRow { required property int index; labelWidth: 138; active: index === 1 } }
                    }
                    SkelMuted { Layout.fillWidth: true; implicitHeight: 36; radius: 10 }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Page 6: Tools -> Screen Snipping
    Component {
        id: setPageToolsSnipping
        ColumnLayout {
            id: spTs
            objectName: "skelSettingsBody_toolsSnipping"
            spacing: SettingsMaterialPreset.pageSpacing
            SkelCard {
                Layout.fillWidth: true
                Layout.preferredHeight: 380
                radius: SettingsMaterialPreset.cardRadius
                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 16
                    spacing: 10
                    SetCardHeader { titleWidth: 186 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spTs.width >= 580 ? 2 : 1
                        columnSpacing: 14
                        rowSpacing: 8
                        Repeater { model: 2; delegate: SetSwitchRow { required property int index; labelWidth: 132; active: true } }
                    }
                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 10 }
                        SkelAccent { implicitWidth: 84; implicitHeight: 34; radius: 10 }
                    }
                    SetSegBar { count: 2; activeIndex: 0 }
                    GridLayout {
                        Layout.fillWidth: true
                        columns: spTs.width >= 580 ? 2 : 1
                        columnSpacing: 10
                        rowSpacing: 10
                        SetSliderTile { labelWidth: 108; showBadge: false; fillFrac: 0.32 }
                        SetSliderTile { labelWidth: 102; showBadge: false; fillFrac: 0.44 }
                    }
                    SkelMuted { Layout.fillWidth: true; implicitHeight: 36; radius: 10 }
                    Item { Layout.fillHeight: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    // Shared 1:1 Settings Page Content Column matching ContentPage.qml exact margins,
    // centered subTabTrack capsule, and per-page/sub-tab skeleton body.
    component SettingsPageSkeletonBody: Item {
        id: spBody
        property var snap: root._settingsSnapshot
        readonly property real maxContentW: Math.round(1080 * Appearance.fontSizeScale)
        readonly property real hMargin: {
            const w = spBody.width
            if (w > spBody.maxContentW + 36) return Math.round((w - spBody.maxContentW) / 2)
            if (w > 760) return 18
            if (w > 540) return 14
            return 10
        }
        readonly property int trackH: Math.round(38 * Appearance.fontSizeScale)
        readonly property int pillH: Math.round(30 * Appearance.fontSizeScale)

        ColumnLayout {
            anchors.fill: parent
            anchors.topMargin: 10
            anchors.bottomMargin: 12
            anchors.leftMargin: spBody.hMargin
            anchors.rightMargin: spBody.hMargin
            spacing: SettingsMaterialPreset.pageSpacing

            // Centered sub-tab capsule track matching ContentPage.qml settingsSectionTabTrack
            Item {
                objectName: "skelSettingsSubTabBar"
                visible: (spBody.snap?.subTabs?.length ?? 0) > 1
                Layout.fillWidth: true
                Layout.preferredHeight: visible ? spBody.trackH : 0

                Rectangle {
                    anchors.centerIn: parent
                    width: Math.min(parent.width, subTabSkelRow.implicitWidth + 8)
                    height: spBody.trackH
                    radius: Math.round(height / 2)
                    color: root.colCardFill
                    clip: true

                    Row {
                        id: subTabSkelRow
                        anchors.centerIn: parent
                        spacing: 4
                        Repeater {
                            model: spBody.snap?.subTabs ?? []
                            delegate: Rectangle {
                                id: stSkelDel
                                required property var modelData
                                required property int index
                                objectName: "skelSettingsSubTab_" + stSkelDel.index
                                width: Math.min(182, Number(stSkelDel.modelData?.approxWidth ?? 110))
                                height: spBody.pillH
                                radius: Math.round(height / 2)
                                color: stSkelDel.modelData?.active ? root.colBoneAccent : "transparent"
                                Row {
                                    anchors.centerIn: parent
                                    spacing: 6
                                    SkelBone {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 14
                                        height: 14
                                        radius: 4
                                        color: stSkelDel.modelData?.active ? root.colBoneStrong : root.colBone
                                    }
                                    SkelBone {
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: Math.max(36, stSkelDel.width - 44)
                                        height: 9
                                        radius: 4.5
                                        color: stSkelDel.modelData?.active ? root.colBoneStrong : root.colBoneMuted
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Per-page/per-sub-tab 1:1 skeleton body
            Loader {
                id: settingsBodyLoader
                objectName: "skelSettingsPageBodyLoader"
                Layout.fillWidth: true
                Layout.fillHeight: true
                asynchronous: false
                sourceComponent: {
                    const k = String(spBody.snap?.bodyKey ?? "abyssSurface")
                    switch (k) {
                    case "abyssSurface": return setPageAbyssSurface
                    case "abyssBar": return setPageAbyssBar
                    case "abyssPopups": return setPageAbyssPopups
                    case "companion": return setPageCompanion
                    case "ai": return setPageAi
                    case "themesStyle": return setPageThemesStyle
                    case "customTheme": return setPageCustomTheme
                    case "wallpaper": return setPageWallpaper
                    case "effects": return setPageEffects
                    case "edgebars": return setPageEdgebars
                    case "sidebars": return setPageSidebars
                    case "overview": return setPageOverview
                    case "niriDisplays": return setPageNiriDisplays
                    case "niriWindows": return setPageNiriWindows
                    case "niriInput": return setPageNiriInput
                    case "system": return setPageSystem
                    case "services": return setPageServices
                    case "about": return setPageAbout
                    case "integrations": return setPageIntegrations
                    case "appsDefault": return setPageAppsDefault
                    case "appsPortable": return setPageAppsPortable
                    case "appsAutostart": return setPageAppsAutostart
                    case "tools": return setPageTools
                    case "toolsSnipping": return setPageToolsSnipping
                    default: return setPageAbyssSurface
                    }
                }
            }
        }
    }

    Component {
        id: settingsSkeleton
        Item {
            id: setRoot
            readonly property var snap: root._settingsSnapshot
            readonly property bool compactNav: SettingsMaterialPreset.useCompactNav(root.width, false)
            readonly property int navW: compactNav ? SettingsMaterialPreset.compactNavWidth : SettingsMaterialPreset.navSidebarWidth
            readonly property real rightPaneW: Math.max(240, root.width - 36 - navW)
            readonly property real headerMargin: {
                const maxW = Math.round(1080 * Appearance.fontSizeScale)
                const hm = rightPaneW > maxW + 36 ? Math.round((rightPaneW - maxW) / 2)
                    : (rightPaneW > 760 ? 18 : (rightPaneW > 540 ? 14 : 10))
                return Math.max(16, hm)
            }

            RowLayout {
                anchors.fill: parent
                anchors.margins: 12
                spacing: 12

                // Left Nav Rail matching SettingsOverlay / settings.qml exact geometry
                SkelCard {
                    objectName: "skelSettingsNavRail"
                    Layout.fillWidth: false
                    Layout.minimumWidth: setRoot.navW
                    Layout.preferredWidth: setRoot.navW
                    Layout.maximumWidth: setRoot.navW
                    Layout.fillHeight: true
                    radius: SettingsMaterialPreset.cardRadius

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.topMargin: 12
                        anchors.bottomMargin: 10
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 8

                        // Identity header row (46 * scale)
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.leftMargin: setRoot.compactNav ? 0 : 10
                            Layout.rightMargin: setRoot.compactNav ? 0 : 10
                            Layout.preferredHeight: Math.max(46, Math.round(46 * Appearance.fontSizeScale))
                            spacing: 10
                            SkelBone {
                                Layout.alignment: setRoot.compactNav ? Qt.AlignHCenter : Qt.AlignVCenter
                                Layout.fillWidth: setRoot.compactNav
                                implicitWidth: 34
                                implicitHeight: 34
                                radius: 17
                            }
                            Column {
                                visible: !setRoot.compactNav
                                Layout.fillWidth: true
                                spacing: 4
                                SkelBone { width: 72; height: 13; color: root.colBoneStrong }
                                SkelMuted { width: 58; height: 9 }
                            }
                        }

                        // Integrated Search Pill (expanded only)
                        Rectangle {
                            visible: !setRoot.compactNav
                            Layout.fillWidth: true
                            Layout.leftMargin: 4
                            Layout.rightMargin: 4
                            Layout.preferredHeight: Math.round(34 * Appearance.fontSizeScale)
                            radius: SettingsMaterialPreset.searchRadius
                            color: root.colBoneMuted
                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 10
                                anchors.rightMargin: 8
                                spacing: 6
                                SkelBone { implicitWidth: 14; implicitHeight: 14; radius: 7 }
                                SkelMuted { implicitWidth: 64; implicitHeight: 9; color: root.colBone }
                                Item { Layout.fillWidth: true }
                                Rectangle { implicitWidth: 24; implicitHeight: 18; radius: 5; color: root.colCardFill }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.leftMargin: 4
                            Layout.rightMargin: 4
                            implicitHeight: 1
                            color: root.colDivider
                        }

                        // Category list with exact active highlight & left 3px indicator bar
                        ColumnLayout {
                            Layout.fillWidth: true
                            spacing: 4
                            Repeater {
                                model: setRoot.snap.categoryCount
                                delegate: Rectangle {
                                    id: navDel
                                    required property int index
                                    objectName: "skelSettingsNavItem_" + navDel.index
                                    readonly property bool isActive: navDel.index === setRoot.snap.categoryIndex
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.round(38 * Appearance.fontSizeScale)
                                    radius: SettingsMaterialPreset.navItemRadius
                                    color: navDel.isActive ? root.colBoneAccent : "transparent"

                                    Rectangle {
                                        visible: navDel.isActive
                                        anchors.left: parent.left
                                        anchors.leftMargin: 3
                                        anchors.verticalCenter: parent.verticalCenter
                                        width: 3
                                        height: 18
                                        radius: 1.5
                                        color: root.colBoneStrong
                                    }

                                    SkelBone {
                                        visible: setRoot.compactNav
                                        anchors.centerIn: parent
                                        width: 18
                                        height: 18
                                        radius: 5
                                        color: navDel.isActive ? root.colBoneStrong : root.colBone
                                    }

                                    Row {
                                        visible: !setRoot.compactNav
                                        anchors.verticalCenter: parent.verticalCenter
                                        anchors.left: parent.left
                                        anchors.leftMargin: 12
                                        spacing: 10
                                        SkelBone {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 16
                                            height: 16
                                            radius: 5
                                            color: navDel.isActive ? root.colBoneStrong : root.colBone
                                        }
                                        SkelBone {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: Math.min(126, 74 + (navDel.index % 3) * 20)
                                            height: 10
                                            color: navDel.isActive ? root.colBoneStrong : root.colBoneMuted
                                        }
                                    }
                                }
                            }
                        }

                        Item { Layout.fillHeight: true }

                        Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: root.colDivider }

                        // Bottom Window/Overlay mode toggle pill
                        SkelMuted {
                            Layout.fillWidth: true
                            implicitHeight: Math.round(34 * Appearance.fontSizeScale)
                            radius: 10
                        }
                    }
                }

                // Right Workspace Column
                ColumnLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    spacing: 0

                    // Sticky Workspace Header (54 * scale) matching overlayPageHeader
                    Item {
                        Layout.fillWidth: true
                        Layout.preferredHeight: Math.round(54 * Appearance.fontSizeScale)

                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: setRoot.headerMargin
                            anchors.rightMargin: setRoot.headerMargin
                            anchors.topMargin: 4
                            anchors.bottomMargin: 6
                            spacing: 11

                            Rectangle {
                                Layout.alignment: Qt.AlignVCenter
                                implicitWidth: 34
                                implicitHeight: 34
                                radius: 10
                                color: root.colBoneAccent
                                SkelBone { anchors.centerIn: parent; width: 16; height: 16; radius: 5; color: root.colBoneStrong }
                            }
                            Column {
                                Layout.fillWidth: true
                                Layout.alignment: Qt.AlignVCenter
                                spacing: 4
                                SkelBone { width: 126; height: 14; color: root.colBoneStrong }
                                SkelMuted { width: 224; height: 9 }
                            }
                        }

                        Rectangle {
                            anchors.left: parent.left
                            anchors.right: parent.right
                            anchors.bottom: parent.bottom
                            anchors.leftMargin: 16
                            anchors.rightMargin: 16
                            height: 1
                            color: root.colDivider
                        }
                    }

                    // Page body (pixel-identical to settingsPageSkeleton!)
                    SettingsPageSkeletonBody {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        snap: setRoot.snap
                    }
                }
            }
        }
    }

    Component {
        id: settingsPageSkeleton
        SettingsPageSkeletonBody {
            snap: root._settingsSnapshot
        }
    }

    // ─── Alis Files Skeleton (1:1 Flush Edge-to-Edge with Exact Widths) ───
    component FilesPaneBody: ColumnLayout {
        id: fpPane
        property var fs: SkeletonLayoutState.filesState
        property bool isSecondary: false
        spacing: 0

        // Multi-tab strip at very top of center pane (when >= 2 tabs)
        Item {
            visible: fpPane.fs.tabCount > 1
            Layout.fillWidth: true
            Layout.preferredHeight: 34
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 10
                anchors.rightMargin: 10
                spacing: 6
                Repeater {
                    model: visible ? Math.min(6, Math.max(1, fpPane.fs.tabCount)) : 0
                    delegate: Rectangle {
                        id: ftabDel
                        required property int index
                        readonly property bool isActive: ftabDel.index === Math.min(Math.max(0, fpPane.fs.activeTab), Math.min(6, fpPane.fs.tabCount) - 1)
                        implicitWidth: 112
                        implicitHeight: 24
                        radius: 8
                        color: ftabDel.isActive ? root.colBoneAccent : root.colBoneMuted
                    }
                }
                Item { Layout.fillWidth: true }
                SkelMuted { implicitWidth: 20; implicitHeight: 20; radius: 6 }
            }
            Rectangle { anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom; height: 1; color: root.colDivider }
        }

        // Toolbar row (nav buttons + breadcrumb bar + mode/action icons)
        RowLayout {
            Layout.fillWidth: true
            Layout.preferredHeight: 40
            Layout.leftMargin: 10
            Layout.rightMargin: 10
            spacing: 8
            Repeater { model: 3; delegate: SkelMuted { implicitWidth: 22; implicitHeight: 22; radius: 11 } }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 28
                radius: 8
                color: root.colBoneMuted
                Row {
                    anchors.verticalCenter: parent.verticalCenter
                    anchors.left: parent.left
                    anchors.margins: 10
                    spacing: 8
                    SkelBone { width: 46; height: 9 }
                    SkelMuted { visible: !fpPane.isSecondary; width: 82; height: 9; color: root.colBone }
                    SkelMuted { width: 72; height: 9; color: root.colBone }
                }
            }
            Repeater { model: fpPane.isSecondary ? 2 : 5; delegate: SkelMuted { implicitWidth: 22; implicitHeight: 22; radius: 7 } }
            SkelAccent { implicitWidth: 24; implicitHeight: 24; radius: 12 }
        }

        // View 1: List mode (ONLY populates Repeater when list mode visible!)
        ColumnLayout {
            objectName: "skelFilesListView"
            visible: fpPane.fs.viewMode === "list"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.leftMargin: 12
            Layout.rightMargin: 12
            Layout.topMargin: 4
            spacing: 6

            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 18
                spacing: 12
                SkelMuted { implicitWidth: 44; implicitHeight: 8 }
                Item { Layout.fillWidth: true }
                SkelMuted { visible: !fpPane.isSecondary && root.width >= 640; implicitWidth: 68; implicitHeight: 8 }
                SkelMuted { visible: !fpPane.isSecondary && root.width >= 760; implicitWidth: 44; implicitHeight: 8 }
                SkelMuted { visible: root.width >= 840; implicitWidth: 52; implicitHeight: 8 }
            }

            Repeater {
                model: visible ? Math.max(8, Math.min(22, Math.floor((root.height - 104) / 32))) : 0
                delegate: RowLayout {
                    id: fileDel
                    required property int index
                    objectName: "skelFilesListRow_" + fileDel.index
                    Layout.fillWidth: true
                    Layout.preferredHeight: 26
                    spacing: 10
                    SkelBone { implicitWidth: 16; implicitHeight: 16; radius: 4; color: fileDel.index === 0 ? root.colBoneAccent : root.colBone }
                    SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 146 + (fileDel.index % 3) * 32; implicitHeight: 10 }
                    SkelAccent { visible: fpPane.fs.gitBadges && (fileDel.index % 3 === 1); implicitWidth: 10; implicitHeight: 10; radius: 5 }
                    Item { Layout.fillWidth: true }
                    SkelMuted { visible: !fpPane.isSecondary && root.width >= 640; implicitWidth: 84; implicitHeight: 9 }
                    SkelMuted { visible: !fpPane.isSecondary && root.width >= 760; implicitWidth: 44; implicitHeight: 9 }
                    SkelMuted { visible: root.width >= 840; implicitWidth: 64; implicitHeight: 9 }
                }
            }
            Item { Layout.fillHeight: true }
        }

        // View 2: Grid mode (ONLY populates Repeater when grid mode visible!)
        ColumnLayout {
            visible: fpPane.fs.viewMode === "grid"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: 12
            spacing: 8

            GridLayout {
                id: fpGrid
                Layout.fillWidth: true
                readonly property int cols: Math.max(2, Math.min(6, Math.round((fpPane.isSecondary ? 380 : 680) / Math.max(68, fpPane.fs.gridIconSize * 1.15))))
                readonly property int rows: Math.max(3, Math.min(6, Math.floor(Math.max(360, root.height - 104) / 116)))
                columns: fpGrid.cols
                columnSpacing: 10
                rowSpacing: 10
                Repeater {
                    model: visible ? (fpGrid.cols * fpGrid.rows) : 0
                    delegate: SkelCard {
                        id: fgDel
                        required property int index
                        Layout.fillWidth: true
                        Layout.preferredHeight: 106
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 8
                            spacing: 6
                            SkelMuted {
                                Layout.alignment: Qt.AlignHCenter
                                implicitWidth: Math.min(54, Math.max(32, fpPane.fs.gridIconSize * 0.56))
                                implicitHeight: implicitWidth
                                radius: 10
                                color: fgDel.index === 0 ? root.colBoneAccent : root.colBoneMuted
                            }
                            SkelBone { Layout.alignment: Qt.AlignHCenter; implicitWidth: 64; implicitHeight: 9 }
                        }
                    }
                }
            }
            Item { Layout.fillHeight: true }
        }

        // View 3: Gallery mode (ONLY populates Repeater when gallery mode visible!)
        ColumnLayout {
            visible: fpPane.fs.viewMode === "gallery"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.margins: 12
            spacing: 8
            SkelCard {
                Layout.fillWidth: true
                Layout.fillHeight: true
                SkelAccent { anchors.centerIn: parent; width: 78; height: 64; radius: 12 }
            }
            RowLayout {
                Layout.fillWidth: true
                Layout.preferredHeight: 68
                spacing: 8
                Repeater {
                    model: visible ? (fpPane.isSecondary ? 4 : 6) : 0
                    delegate: SkelCard {
                        id: fgalDel
                        required property int index
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        border.width: fgalDel.index === 0 ? 2 : 0
                        border.color: root.colBoneAccent
                        SkelMuted { anchors.fill: parent; anchors.margins: 6; radius: 6 }
                    }
                }
            }
        }

        // Bottom Status Bar with subtle top hairline
        Item {
            Layout.fillWidth: true
            Layout.preferredHeight: 26
            Rectangle { anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top; height: 1; color: root.colDivider }
            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 12
                anchors.rightMargin: 12
                spacing: 8
                SkelMuted { implicitWidth: 46; implicitHeight: 9 }
                Item { Layout.fillWidth: true }
                SkelMuted { visible: fpPane.fs.vimEnabled; implicitWidth: 32; implicitHeight: 14; radius: 7 }
                SkelMuted { implicitWidth: 56; implicitHeight: 9 }
                SkelAccent { implicitWidth: 64; implicitHeight: 4; radius: 2 }
            }
        }
    }

    Component {
        id: filesSkeleton
        Item {
            id: filesRoot
            readonly property var fs: SkeletonLayoutState.filesState
            RowLayout {
                anchors.fill: parent
                anchors.margins: root.edgePad
                spacing: 0

                // Left Places / Bookmarks / Drives Sidebar (exact fs.railWidth)
                ColumnLayout {
                    objectName: "skelFilesRail"
                    visible: filesRoot.fs.railOpen && root.width >= 600
                    Layout.fillWidth: false
                    readonly property real railPrefW: Math.min(280, Math.max(156, Math.round(filesRoot.fs.railWidth)))
                    Layout.minimumWidth: railPrefW
                    Layout.preferredWidth: railPrefW
                    Layout.maximumWidth: railPrefW
                    Layout.fillHeight: true
                    Layout.margins: 10
                    spacing: 9

                    SkelMuted { implicitWidth: 42; implicitHeight: 9 }
                    Repeater {
                        model: visible ? 7 : 0
                        delegate: RowLayout {
                            id: fpDel
                            required property int index
                            Layout.fillWidth: true
                            spacing: 8
                            SkelBone { implicitWidth: 14; implicitHeight: 14; radius: 4; color: fpDel.index === 0 ? root.colBoneAccent : root.colBone }
                            SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 88 + (fpDel.index % 3) * 18; implicitHeight: 10; color: fpDel.index === 0 ? root.colBoneStrong : root.colBoneMuted }
                            Item { Layout.fillWidth: true }
                        }
                    }
                    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: root.colDivider }
                    SkelMuted { visible: filesRoot.fs.bookmarkCount > 0; implicitWidth: 62; implicitHeight: 9 }
                    Repeater {
                        model: (visible && filesRoot.fs.bookmarkCount > 0) ? Math.min(5, filesRoot.fs.bookmarkCount) : 0
                        delegate: RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            SkelBone { implicitWidth: 14; implicitHeight: 14; radius: 4 }
                            SkelMuted { implicitWidth: 104; implicitHeight: 10 }
                        }
                    }
                    Rectangle { visible: filesRoot.fs.bookmarkCount > 0; Layout.fillWidth: true; implicitHeight: 1; color: root.colDivider }
                    SkelMuted { implicitWidth: 40; implicitHeight: 9 }
                    Repeater {
                        model: visible ? 4 : 0
                        delegate: ColumnLayout {
                            id: drvDel
                            required property int index
                            Layout.fillWidth: true
                            spacing: 4
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                SkelBone { implicitWidth: 14; implicitHeight: 14; radius: 4 }
                                SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 96; implicitHeight: 9 }
                            }
                            SkelAccent { visible: drvDel.index < 2; Layout.fillWidth: true; implicitHeight: 3; radius: 2 }
                        }
                    }
                    Item { Layout.fillHeight: true }
                }

                Rectangle { visible: filesRoot.fs.railOpen && root.width >= 600; Layout.fillHeight: true; implicitWidth: 1; color: root.colDivider }

                // Primary File Browser Pane
                FilesPaneBody {
                    fs: filesRoot.fs
                    isSecondary: false
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: filesRoot.fs.splitOpen ? Math.max(180, Math.round(filesRoot.fs.splitRatio * 1000)) : 600
                }

                Rectangle { visible: filesRoot.fs.splitOpen && root.width >= 680; Layout.fillHeight: true; implicitWidth: 1; color: root.colDivider }

                // Secondary Split Pane (ONLY mounted via Loader when splitOpen so hidden split creates 0 items!)
                Item {
                    objectName: "skelFilesSplitSecondary"
                    visible: filesRoot.fs.splitOpen && root.width >= 680
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: Math.max(180, Math.round((1.0 - filesRoot.fs.splitRatio) * 1000))
                    Loader {
                        anchors.fill: parent
                        active: parent.visible
                        asynchronous: false
                        sourceComponent: FilesPaneBody { fs: filesRoot.fs; isSecondary: true }
                    }
                }

                Rectangle { visible: filesRoot.fs.inspectorOpen && root.width >= 880; Layout.fillHeight: true; implicitWidth: 1; color: root.colDivider }

                // Right Inspector Pane (exact fs.inspectorWidth)
                ColumnLayout {
                    objectName: "skelFilesInspector"
                    visible: filesRoot.fs.inspectorOpen && root.width >= 880
                    Layout.fillWidth: false
                    readonly property real inspPrefW: Math.min(360, Math.max(210, Math.round(filesRoot.fs.inspectorWidth)))
                    Layout.minimumWidth: inspPrefW
                    Layout.preferredWidth: inspPrefW
                    Layout.maximumWidth: inspPrefW
                    Layout.fillHeight: true
                    Layout.margins: 12
                    spacing: 10

                    SkelCard {
                        Layout.fillWidth: true
                        readonly property real previewH: Math.round(Math.max(120, Math.min(320, Math.max(280, root.height - 40) * filesRoot.fs.inspectorPreviewRatio)))
                        Layout.preferredHeight: previewH
                        Layout.maximumHeight: previewH + 6
                        SkelAccent { anchors.centerIn: parent; width: 68; height: 54; radius: 10 }
                    }

                    SkelBone { implicitWidth: 82; implicitHeight: 14; color: root.colBoneStrong }
                    SkelMuted { implicitWidth: 108; implicitHeight: 10 }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 8
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 30; radius: 15 }
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 30; radius: 15 }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        spacing: 4
                        SkelAccent { implicitWidth: 52; implicitHeight: 22; radius: 11 }
                        Repeater { model: visible ? 4 : 0; delegate: SkelMuted { Layout.fillWidth: true; implicitHeight: 22; radius: 11 } }
                    }

                    Repeater {
                        model: visible ? 6 : 0
                        delegate: RowLayout {
                            Layout.fillWidth: true
                            spacing: 10
                            SkelMuted { implicitWidth: 48; implicitHeight: 9 }
                            SkelBone { Layout.fillWidth: true; implicitHeight: 9 }
                        }
                    }
                    Item { Layout.fillHeight: true }
                }
            }
        }
    }

    // ─── Nexus Skeleton (Single-Branch Card Loader + Exact Sidebar Widths + No Bogus Top Bar) ───
    Component {
        id: nxCardFiles
        ColumnLayout {
            anchors.fill: parent
            spacing: 6
            SkelMuted { Layout.fillWidth: true; implicitHeight: 26; radius: 8 }
            Repeater {
                model: 7
                delegate: RowLayout {
                    id: nfDel
                    required property int index
                    Layout.fillWidth: true
                    spacing: 6
                    SkelBone { implicitWidth: 12; implicitHeight: 12; radius: 3 }
                    SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 106 + (nfDel.index % 3) * 18; implicitHeight: 9 }
                    Item { Layout.fillWidth: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }
    Component {
        id: nxCardTags
        ColumnLayout {
            anchors.fill: parent
            spacing: 6
            SkelMuted { Layout.fillWidth: true; implicitHeight: 26; radius: 8 }
            Repeater {
                model: 8
                delegate: RowLayout {
                    id: ntDel
                    required property int index
                    Layout.fillWidth: true
                    spacing: 6
                    SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 88 + (ntDel.index % 3) * 18; implicitHeight: 9 }
                    Item { Layout.fillWidth: true }
                    SkelMuted { implicitWidth: 20; implicitHeight: 8 }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }
    Component {
        id: nxCardGraph
        Item {
            id: nMiniG
            anchors.fill: parent
            Repeater {
                model: 7
                delegate: SkelBone {
                    id: nmDel
                    required property int index
                    readonly property real a: nmDel.index * 0.9
                    width: nmDel.index === 0 ? 18 : 10
                    height: width
                    radius: width * 0.5
                    x: nMiniG.width * 0.5 + Math.cos(nmDel.a) * 38 - width * 0.5
                    y: nMiniG.height * 0.5 + Math.sin(nmDel.a) * 38 - height * 0.5
                    color: nmDel.index === 0 ? root.colBoneAccent : root.colBone
                }
            }
        }
    }
    Component {
        id: nxCardCalendar
        ColumnLayout {
            anchors.fill: parent
            spacing: 6
            RowLayout {
                Layout.fillWidth: true
                SkelBone { implicitWidth: 68; implicitHeight: 12; color: root.colBoneStrong }
                Item { Layout.fillWidth: true }
                SkelMuted { implicitWidth: 52; implicitHeight: 10 }
            }
            CompactMatrixBlock { Layout.fillWidth: true; Layout.fillHeight: true; rows: 5; cols: 7 }
        }
    }
    Component {
        id: nxCardSchedule
        ColumnLayout {
            anchors.fill: parent
            spacing: 8
            RowLayout {
                Layout.fillWidth: true
                SkelMuted { implicitWidth: 54; implicitHeight: 10 }
                Item { Layout.fillWidth: true }
                SkelMuted { implicitWidth: 68; implicitHeight: 10 }
            }
            RowLayout {
                Layout.fillWidth: true
                spacing: 4
                Repeater {
                    model: 7
                    delegate: Rectangle {
                        id: nsDay
                        required property int index
                        Layout.fillWidth: true
                        implicitHeight: 20
                        radius: 6
                        color: nsDay.index === 1 ? root.colBoneAccent : root.colBoneMuted
                    }
                }
            }
            Item { Layout.fillHeight: true }
            SkelMuted { Layout.fillWidth: true; implicitHeight: 52; radius: 8 }
            Item { Layout.fillHeight: true }
        }
    }
    Component {
        id: nxCardCompanion
        ColumnLayout {
            anchors.fill: parent
            spacing: 8
            RowLayout {
                Layout.fillWidth: true
                spacing: 6
                SkelAccent { implicitWidth: 56; implicitHeight: 22; radius: 11 }
                SkelMuted { Layout.fillWidth: true; implicitHeight: 22; radius: 11 }
                SkelMuted { Layout.fillWidth: true; implicitHeight: 22; radius: 11 }
            }
            Item { Layout.fillHeight: true }
            Rectangle {
                Layout.fillWidth: true
                implicitHeight: 56
                radius: 10
                color: root.colBoneMuted
            }
        }
    }

    component NexusSidebarColumn: ColumnLayout {
        id: nxCol
        property var cards: []
        property real sidebarWidth: 268
        property real expansionScale: 1.0
        property real minBase: 160
        readonly property real colPrefW: Math.round(nxCol.minBase + Math.max(0, nxCol.sidebarWidth - nxCol.minBase) * nxCol.expansionScale)
        Layout.fillWidth: false
        Layout.minimumWidth: colPrefW
        Layout.preferredWidth: colPrefW
        Layout.maximumWidth: colPrefW
        Layout.fillHeight: true
        spacing: 8

        Repeater {
            model: nxCol.cards
            delegate: SkelCard {
                id: nxCardDel
                required property var modelData
                required property int index
                readonly property string cid: String(nxCardDel.modelData?.id ?? ("card_" + nxCardDel.index))
                readonly property string actTab: String(nxCardDel.modelData?.activeTab ?? nxCardDel.cid)
                readonly property int tabCnt: (nxCardDel.modelData?.tabs && typeof nxCardDel.modelData.tabs.length === "number") ? nxCardDel.modelData.tabs.length : 1
                readonly property real wt: Math.max(0.1, Number(nxCardDel.modelData?.weight ?? 0.34))
                objectName: "skelNexusCard_" + nxCardDel.cid
                Layout.fillWidth: true
                Layout.fillHeight: true
                Layout.minimumHeight: 82
                Layout.preferredHeight: Math.round(nxCardDel.wt * 1000)

                ColumnLayout {
                    anchors.fill: parent
                    anchors.margins: 10
                    spacing: 6
                    RowLayout {
                        visible: nxCardDel.tabCnt > 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: 20
                        spacing: 4
                        Repeater {
                            model: Math.min(4, Math.max(1, nxCardDel.tabCnt))
                            delegate: Rectangle {
                                id: nxTabPill
                                required property int index
                                readonly property var tabsArr: nxCardDel.modelData?.tabs ?? []
                                readonly property bool isAct: (tabsArr[nxTabPill.index] === nxCardDel.actTab) || (nxTabPill.index === 0 && tabsArr.indexOf(nxCardDel.actTab) === -1)
                                implicitWidth: nxCardDel.tabCnt === 1 ? 66 : 44
                                implicitHeight: 18
                                radius: 6
                                color: nxTabPill.isAct ? root.colBoneAccent : root.colBoneMuted
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }
                    Loader {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        asynchronous: false
                        sourceComponent: {
                            const k = nxCardDel.actTab.length > 0 ? nxCardDel.actTab : nxCardDel.cid
                            if (k === "explorer" || k === "files") return nxCardFiles
                            if (k === "tags") return nxCardTags
                            if (k === "localGraph" || k === "vaultGraph") return nxCardGraph
                            if (k === "calendar") return nxCardCalendar
                            if (k === "schedule" || k === "context" || k === "flashcards") return nxCardSchedule
                            if (k === "companion") return nxCardCompanion
                            return nxCardFiles
                        }
                    }
                }
            }
        }
    }

    component NexusDocPaneCard: SkelCard {
        Layout.fillWidth: true
        Layout.fillHeight: true
        Layout.minimumWidth: 0
        Layout.preferredWidth: 420
        ColumnLayout {
            anchors.fill: parent
            anchors.margins: 16
            spacing: 10
            RowLayout {
                Layout.fillWidth: true
                spacing: 8
                SkelAccent { implicitWidth: 16; implicitHeight: 16; radius: 4 }
                SkelBone { implicitWidth: 190; implicitHeight: 15; color: root.colBoneStrong }
                Item { Layout.fillWidth: true }
                SkelMuted { implicitWidth: 58; implicitHeight: 18; radius: 9 }
            }
            Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: root.colDivider }
            Repeater {
                model: visible ? 10 : 0
                delegate: RowLayout {
                    id: docLineDel
                    required property int index
                    Layout.fillWidth: true
                    SkelBone {
                        Layout.fillWidth: true
                        Layout.maximumWidth: (docLineDel.index === 0 || docLineDel.index === 5) ? 210 : (260 + (docLineDel.index % 4) * 76)
                        implicitHeight: (docLineDel.index === 0 || docLineDel.index === 5) ? 13 : 9
                        color: (docLineDel.index === 0 || docLineDel.index === 5) ? root.colBoneStrong : root.colBoneMuted
                    }
                    Item { Layout.fillWidth: true }
                }
            }
            Item { Layout.fillHeight: true }
        }
    }

    Component {
        id: nexusSkeleton
        Item {
            id: nxRoot
            readonly property var nx: SkeletonLayoutState.nexusState
            readonly property bool leftVis: nxRoot.nx.leftSidebarOpen && nxRoot.nx.sidebarLayout.left.length > 0 && root.width >= 680
            readonly property bool right1Vis: nxRoot.nx.rightSidebarOpen && nxRoot.nx.sidebarLayout.right1.length > 0 && root.width >= 820
            readonly property bool right2Vis: nxRoot.nx.rightWorkspace2Open && nxRoot.nx.sidebarLayout.right2.length > 0 && root.width >= 960
            // Exact sidebarExpansionScale matching NexusWorkspace.qml lines 39-51
            readonly property real sbScale: {
                const lw = Math.max(160, Math.min(540, nxRoot.nx.leftSidebarWidth))
                const rw = Math.max(180, Math.min(540, nxRoot.nx.rightSidebarWidth))
                const r2 = Math.max(200, Math.min(560, nxRoot.nx.rightWorkspace2Width))
                const minSum = (leftVis ? 160 : 0) + (right1Vis ? 180 : 0) + (right2Vis ? 200 : 0)
                const expSum = (leftVis ? lw - 160 : 0) + (right1Vis ? rw - 180 : 0) + (right2Vis ? r2 - 200 : 0)
                const avail = Math.max(minSum, root.width - (right2Vis ? 360 : 388))
                return expSum > 0 ? Math.max(0, Math.min(1, (avail - minSum) / expSum)) : 1
            }

            RowLayout {
                anchors.fill: parent
                anchors.margins: root.edgePad
                spacing: 8

                // Dynamic Left Sidebar (matches NexusWorkspace default hover-hidden ribbon)
                NexusSidebarColumn {
                    objectName: "skelNexusCol_left"
                    visible: nxRoot.leftVis
                    cards: nxRoot.nx.sidebarLayout.left
                    sidebarWidth: nxRoot.nx.leftSidebarWidth
                    expansionScale: nxRoot.sbScale
                    minBase: 160
                }

                // Dynamic Center Workspace
                ColumnLayout {
                    objectName: "skelNexusCenter"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    Layout.minimumWidth: 0
                    Layout.preferredWidth: 720
                    spacing: 10

                    RowLayout {
                        visible: nxRoot.nx.openTabsCount > 0 && nxRoot.nx.activeView !== "homepage"
                        Layout.fillWidth: true
                        Layout.preferredHeight: 26
                        spacing: 6
                        Repeater {
                            model: visible ? Math.min(6, nxRoot.nx.openTabsCount) : 0
                            delegate: Rectangle {
                                id: ntabDel
                                required property int index
                                Layout.fillWidth: true
                                Layout.maximumWidth: 140
                                implicitHeight: 24
                                radius: 7
                                color: ntabDel.index === 0 ? root.colBoneAccent : root.colBoneMuted
                            }
                        }
                        Item { Layout.fillWidth: true }
                    }

                    // View A: Homepage Bento Workspace
                    ColumnLayout {
                        objectName: "skelNexusCenter_homepage"
                        visible: nxRoot.nx.activeView === "homepage"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 10

                        // Hero Card (constellation + fastfetch metadata + 42-week activity + shortcut pills)
                        SkelCard {
                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.max(196, Math.min(280, Math.round(nxRoot.nx.homepageHeroHeight)))
                            ColumnLayout {
                                anchors.fill: parent
                                anchors.margins: 16
                                spacing: 12
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    spacing: 18
                                    Rectangle {
                                        Layout.alignment: Qt.AlignVCenter
                                        implicitWidth: 112
                                        implicitHeight: 112
                                        radius: 56
                                        color: root.colBoneMuted
                                        SkelAccent { anchors.centerIn: parent; width: 32; height: 32; radius: 16 }
                                    }
                                    ColumnLayout {
                                        Layout.fillWidth: false
                                        Layout.preferredWidth: 176
                                        Layout.alignment: Qt.AlignVCenter
                                        spacing: 6
                                        Repeater { model: visible ? 7 : 0; delegate: SkelMuted { Layout.fillWidth: true; implicitHeight: 8 } }
                                        Row {
                                            spacing: 4
                                            Repeater { model: visible ? 6 : 0; delegate: SkelAccent { width: 12; height: 8; radius: 3 } }
                                        }
                                    }
                                    ColumnLayout {
                                        visible: root.width >= 1060
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        Layout.maximumHeight: 106
                                        Layout.alignment: Qt.AlignVCenter
                                        spacing: 6
                                        RowLayout {
                                            Layout.fillWidth: true
                                            SkelMuted { implicitWidth: 52; implicitHeight: 9 }
                                            Item { Layout.fillWidth: true }
                                            SkelMuted { implicitWidth: 110; implicitHeight: 9 }
                                        }
                                        CompactMatrixBlock { Layout.fillWidth: true; Layout.fillHeight: true; rows: 6; cols: 14 }
                                    }
                                }
                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    SkelAccent { implicitWidth: 66; implicitHeight: 22; radius: 7 }
                                    Repeater { model: visible ? 6 : 0; delegate: SkelMuted { implicitWidth: 64; implicitHeight: 22; radius: 7 } }
                                    Item { Layout.fillWidth: true }
                                }
                            }
                        }

                        // Middle Bento Row: Daily Schedule (~45%) | Daily Pulse + Globe + Workout (~55%)
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.preferredHeight: Math.max(220, Math.round(nxRoot.nx.homepageScheduleHeight))
                            spacing: 10

                            SkelCard {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 45
                                Layout.fillHeight: true
                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 12
                                    spacing: 8
                                    RowLayout {
                                        Layout.fillWidth: true
                                        SkelBone { implicitWidth: 96; implicitHeight: 12; color: root.colBoneStrong }
                                        Item { Layout.fillWidth: true }
                                        SkelMuted { implicitWidth: 88; implicitHeight: 22; radius: 7 }
                                    }
                                    SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 8 }
                                    SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 8 }
                                    Item { Layout.fillHeight: true }
                                    RowLayout {
                                        Layout.fillWidth: true
                                        SkelMuted { Layout.fillWidth: true; implicitHeight: 28; radius: 8 }
                                        SkelAccent { implicitWidth: 66; implicitHeight: 28; radius: 8 }
                                    }
                                }
                            }

                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                Layout.preferredWidth: 55
                                Layout.fillHeight: true
                                spacing: 10

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    Layout.preferredHeight: 50
                                    spacing: 10
                                    SkelCard {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        Layout.preferredWidth: 54
                                        Layout.fillHeight: true
                                        ColumnLayout {
                                            anchors.fill: parent
                                            anchors.margins: 12
                                            spacing: 8
                                            RowLayout {
                                                Layout.fillWidth: true
                                                SkelBone { implicitWidth: 64; implicitHeight: 11; color: root.colBoneStrong }
                                                Item { Layout.fillWidth: true }
                                                SkelAccent { implicitWidth: 38; implicitHeight: 18; radius: 9 }
                                                SkelMuted { implicitWidth: 38; implicitHeight: 18; radius: 9 }
                                            }
                                            Item { Layout.fillHeight: true }
                                            SkelBone { Layout.alignment: Qt.AlignHCenter; implicitWidth: 28; implicitHeight: 28; radius: 14 }
                                            SkelMuted { Layout.alignment: Qt.AlignHCenter; implicitWidth: 74; implicitHeight: 10 }
                                            Item { Layout.fillHeight: true }
                                        }
                                    }
                                    SkelCard {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        Layout.preferredWidth: 46
                                        Layout.fillHeight: true
                                        Rectangle {
                                            anchors.centerIn: parent
                                            width: Math.max(56, Math.min(parent.width, parent.height) - 24)
                                            height: width
                                            radius: width * 0.5
                                            color: root.colBoneMuted
                                        }
                                    }
                                }

                                SkelCard {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    Layout.preferredHeight: 50
                                    Layout.minimumHeight: 136
                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 12
                                        spacing: 8
                                        RowLayout {
                                            Layout.fillWidth: true
                                            SkelBone { implicitWidth: 118; implicitHeight: 12; color: root.colBoneStrong }
                                            Item { Layout.fillWidth: true }
                                            SkelAccent { implicitWidth: 36; implicitHeight: 20; radius: 7 }
                                            SkelMuted { implicitWidth: 62; implicitHeight: 20; radius: 7 }
                                        }
                                        Repeater {
                                            model: 3
                                            delegate: RowLayout {
                                                Layout.fillWidth: true
                                                spacing: 12
                                                SkelMuted { Layout.fillWidth: true; implicitHeight: 12; radius: 5 }
                                                SkelMuted { Layout.fillWidth: true; implicitHeight: 12; radius: 5 }
                                            }
                                        }
                                        Item { Layout.fillHeight: true }
                                        RowLayout {
                                            Layout.fillWidth: true
                                            spacing: 10
                                            SkelMuted { implicitWidth: 88; implicitHeight: 10 }
                                            Item { Layout.fillWidth: true }
                                            SkelMuted { implicitWidth: 72; implicitHeight: 10 }
                                        }
                                    }
                                }
                            }
                        }

                        // Vault Collections & Trackers Header + 3x3 Grid
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 18
                            SkelBone { implicitWidth: 162; implicitHeight: 12; color: root.colBoneStrong }
                            Item { Layout.fillWidth: true }
                            SkelMuted { implicitWidth: 52; implicitHeight: 10 }
                        }

                        GridLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 188
                            Layout.maximumHeight: 204
                            columns: root.width >= 980 ? 3 : 2
                            columnSpacing: 10
                            rowSpacing: 10
                            Repeater {
                                model: visible ? (root.width >= 980 ? 9 : 4) : 0
                                delegate: SkelCard {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 10
                                        spacing: 10
                                        SkelBone { implicitWidth: 28; implicitHeight: 28; radius: 8 }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            spacing: 4
                                            SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 104; implicitHeight: 10 }
                                            SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 128; implicitHeight: 8 }
                                        }
                                        SkelAccent { implicitWidth: 20; implicitHeight: 10 }
                                    }
                                }
                            }
                        }
                    }

                    // View B: Document / Note Editor (+ Optional Split Editor)
                    RowLayout {
                        objectName: "skelNexusCenter_document"
                        visible: nxRoot.nx.activeView === "document"
                        layoutDirection: nxRoot.nx.splitPaneSide === "left" ? Qt.RightToLeft : Qt.LeftToRight
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 10
                        NexusDocPaneCard { objectName: "skelNexusDocPrimary" }
                        NexusDocPaneCard {
                            objectName: "skelNexusSplitDocPane"
                            visible: nxRoot.nx.splitPaneOpen && root.width >= 760
                        }
                    }

                    // View C: Full Vault Graph Workspace
                    SkelCard {
                        objectName: "skelNexusCenter_graph"
                        visible: nxRoot.nx.activeView === "graph"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Item {
                            id: nxFullGraph
                            anchors.fill: parent
                            Row {
                                anchors.top: parent.top
                                anchors.horizontalCenter: parent.horizontalCenter
                                anchors.topMargin: 12
                                spacing: 8
                                SkelAccent { width: 84; height: 22; radius: 11 }
                                Repeater { model: visible ? 3 : 0; delegate: SkelMuted { width: 72; height: 22; radius: 11 } }
                            }
                            Repeater {
                                model: visible ? 10 : 0
                                delegate: SkelBone {
                                    id: nfgDel
                                    required property int index
                                    readonly property real ang: nfgDel.index * 0.62
                                    readonly property real dist: (nfgDel.index === 0) ? 0 : (64 + (nfgDel.index % 3) * 44)
                                    width: nfgDel.index === 0 ? 28 : 16
                                    height: width
                                    radius: width * 0.5
                                    x: nxFullGraph.width * 0.5 + Math.cos(nfgDel.ang) * nfgDel.dist - width * 0.5
                                    y: nxFullGraph.height * 0.5 + Math.sin(nfgDel.ang) * nfgDel.dist - height * 0.5
                                    color: nfgDel.index < 3 ? root.colBoneAccent : root.colBone
                                }
                            }
                        }
                    }

                    // View D: Collection / Database Workspace
                    ColumnLayout {
                        objectName: "skelNexusCenter_collection"
                        visible: nxRoot.nx.activeView !== "homepage" && nxRoot.nx.activeView !== "document" && nxRoot.nx.activeView !== "graph"
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        spacing: 10
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 34
                            spacing: 8
                            SkelBone { implicitWidth: 140; implicitHeight: 14; color: root.colBoneStrong }
                            Item { Layout.fillWidth: true }
                            SkelMuted { implicitWidth: 120; implicitHeight: 24; radius: 12 }
                            SkelAccent { implicitWidth: 68; implicitHeight: 24; radius: 12 }
                        }
                        GridLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            columns: root.width >= 980 ? 3 : 2
                            columnSpacing: 10
                            rowSpacing: 10
                            Repeater {
                                model: visible ? 6 : 0
                                delegate: SkelCard {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 10
                                        spacing: 8
                                        SkelMuted { Layout.fillWidth: true; Layout.fillHeight: true; radius: 8 }
                                        SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 112; implicitHeight: 10 }
                                    }
                                }
                            }
                        }
                    }
                }

                // Dynamic Right Sidebar 1
                NexusSidebarColumn {
                    objectName: "skelNexusCol_right1"
                    visible: nxRoot.right1Vis
                    cards: nxRoot.nx.sidebarLayout.right1
                    sidebarWidth: nxRoot.nx.rightSidebarWidth
                    expansionScale: nxRoot.sbScale
                    minBase: 180
                }

                // Dynamic Right Workspace 2
                NexusSidebarColumn {
                    objectName: "skelNexusCol_right2"
                    visible: nxRoot.right2Vis
                    cards: nxRoot.nx.sidebarLayout.right2
                    sidebarWidth: nxRoot.nx.rightWorkspace2Width
                    expansionScale: nxRoot.sbScale
                    minBase: 200
                }
            }
        }
    }

    // ─── Spaced Repetition Skeleton (1:1 Adaptive Study / Capture / Library + Chrome Header) ───
    Component {
        id: spacedRepetitionSkeleton
        Item {
            id: srRoot
            readonly property var sr: SkeletonLayoutState.spacedRepetitionState
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.edgePad
                spacing: 6

                PluginChromeBar { pillWidth: srRoot.sr.dueCount > 0 ? 56 : 0; responsiveHeight: true }

                // Row 1: Study / Capture / Library + Streak pills
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    spacing: 6
                    Rectangle { implicitWidth: 84; implicitHeight: 26; radius: 13; color: srRoot.sr.subTab === "study" ? root.colBoneAccent : root.colBoneMuted }
                    Rectangle { implicitWidth: 74; implicitHeight: 26; radius: 13; color: srRoot.sr.subTab === "capture" ? root.colBoneAccent : root.colBoneMuted }
                    Rectangle { implicitWidth: 96; implicitHeight: 26; radius: 13; color: srRoot.sr.subTab === "library" ? root.colBoneAccent : root.colBoneMuted }
                    Item { Layout.fillWidth: true }
                    Repeater { model: 4; delegate: SkelMuted { implicitWidth: 28; implicitHeight: 22; radius: 11 } }
                }

                // Row 2: Mode/Lang/CEFR filters
                RowLayout {
                    visible: srRoot.sr.subTab !== "capture"
                    Layout.fillWidth: true
                    Layout.preferredHeight: 26
                    spacing: 6
                    Repeater { model: 4; delegate: SkelMuted { implicitWidth: 24; implicitHeight: 24; radius: 12 } }
                    SkelMuted { implicitWidth: 32; implicitHeight: 22; radius: 11 }
                    SkelMuted { implicitWidth: 32; implicitHeight: 22; radius: 11 }
                    SkelAccent { implicitWidth: 32; implicitHeight: 22; radius: 11 }
                    Repeater { model: 6; delegate: SkelMuted { implicitWidth: 32; implicitHeight: 22; radius: 11 } }
                    Item { Layout.fillWidth: true }
                }

                // View A: Study 3-Column Borderless Split (~62% Study / ~17% CEFR / ~21% Analytics)
                RowLayout {
                    objectName: "skelSrStudyView"
                    visible: srRoot.sr.subTab === "study"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 8

                    // Main Study Stage (~62%)
                    SkelCard {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: 620
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 12
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                SkelAccent { implicitWidth: 74; implicitHeight: 22; radius: 11 }
                                Repeater { model: 3; delegate: SkelMuted { implicitWidth: 26; implicitHeight: 22; radius: 11 } }
                                SkelMuted { implicitWidth: 88; implicitHeight: 16; radius: 8 }
                                Item { Layout.fillWidth: true }
                                SkelMuted { implicitWidth: 146; implicitHeight: 10 }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                SkelAccent { implicitWidth: 28; implicitHeight: 16; radius: 8 }
                                SkelMuted { implicitWidth: 116; implicitHeight: 14; radius: 7 }
                                Item { Layout.fillWidth: true }
                                Repeater { model: 3; delegate: SkelMuted { implicitWidth: 24; implicitHeight: 24; radius: 12 } }
                            }
                            SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 480; implicitHeight: 20; color: root.colBoneStrong }
                            SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 340; implicitHeight: 11 }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 8
                                SkelMuted { Layout.fillWidth: true; implicitHeight: 36; radius: 18 }
                                SkelMuted { implicitWidth: 72; implicitHeight: 36; radius: 18 }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Repeater { model: 5; delegate: SkelMuted { implicitWidth: 64; implicitHeight: 22; radius: 11 } }
                                Item { Layout.fillWidth: true }
                            }
                            Item { Layout.fillHeight: true }
                            SkelAccent { Layout.alignment: Qt.AlignHCenter; implicitWidth: 176; implicitHeight: 36; radius: 18 }
                            Item { Layout.fillHeight: true }
                        }
                    }

                    // Middle Column: CEFR Mastery + pinned Quick Capture (~17%)
                    SkelCard {
                        visible: root.width >= 820
                        Layout.fillWidth: false
                        Layout.minimumWidth: 168
                        Layout.preferredWidth: Math.round(Math.min(220, Math.max(172, root.width * 0.165)))
                        Layout.maximumWidth: Layout.preferredWidth
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 10
                            SkelBone { implicitWidth: 92; implicitHeight: 13; color: root.colBoneStrong }
                            Repeater {
                                model: visible ? 6 : 0
                                delegate: ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    RowLayout {
                                        Layout.fillWidth: true
                                        SkelBone { implicitWidth: 24; implicitHeight: 14; radius: 5 }
                                        SkelMuted { implicitWidth: 76; implicitHeight: 8 }
                                    }
                                    SkelMuted { Layout.fillWidth: true; implicitHeight: 4; radius: 2 }
                                }
                            }
                            Item { Layout.fillHeight: true }
                            SkelBone { implicitWidth: 84; implicitHeight: 11 }
                            SkelMuted { Layout.fillWidth: true; implicitHeight: 30; radius: 10 }
                        }
                    }

                    // Right Analytics Column (~21%)
                    SkelCard {
                        visible: root.width >= 960
                        Layout.fillWidth: false
                        Layout.minimumWidth: 224
                        Layout.preferredWidth: Math.round(Math.min(276, Math.max(224, root.width * 0.205)))
                        Layout.maximumWidth: Layout.preferredWidth
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 10
                            RowLayout {
                                Layout.fillWidth: true
                                SkelBone { implicitWidth: 74; implicitHeight: 13; color: root.colBoneStrong }
                                Item { Layout.fillWidth: true }
                                SkelMuted { implicitWidth: 52; implicitHeight: 16; radius: 8 }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 4
                                Repeater { model: visible ? 7 : 0; delegate: SkelMuted { Layout.fillWidth: true; implicitHeight: 22; radius: 5 } }
                            }
                            CompactMatrixBlock { Layout.fillWidth: true; Layout.fillHeight: true; Layout.maximumHeight: 110; rows: 5; cols: 10 }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 10
                                Rectangle {
                                    implicitWidth: 64
                                    implicitHeight: 64
                                    radius: 32
                                    color: "transparent"
                                    border.width: 7
                                    border.color: root.colBoneAccent
                                }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    Repeater { model: visible ? 4 : 0; delegate: SkelMuted { Layout.fillWidth: true; implicitHeight: 9 } }
                                }
                            }
                            Item { Layout.fillHeight: true }
                            SkelMuted { Layout.fillWidth: true; implicitHeight: 28; radius: 8 }
                        }
                    }
                }

                // View B: Smart Capture Composer (Left Form + Right Bulk Import)
                RowLayout {
                    objectName: "skelSrCaptureView"
                    visible: srRoot.sr.subTab === "capture"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10
                    SkelCard {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 580
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 10
                            SkelBone { implicitWidth: 142; implicitHeight: 14; color: root.colBoneStrong }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                SkelAccent { implicitWidth: 88; implicitHeight: 26; radius: 13 }
                                SkelMuted { implicitWidth: 88; implicitHeight: 26; radius: 13 }
                                SkelMuted { implicitWidth: 74; implicitHeight: 26; radius: 13 }
                                Item { Layout.fillWidth: true }
                            }
                            Repeater { model: visible ? 4 : 0; delegate: SkelMuted { Layout.fillWidth: true; implicitHeight: 38; radius: 10 } }
                            Item { Layout.fillHeight: true }
                            RowLayout {
                                Layout.fillWidth: true
                                Item { Layout.fillWidth: true }
                                SkelAccent { implicitWidth: 112; implicitHeight: 34; radius: 17 }
                            }
                        }
                    }
                    SkelCard {
                        visible: root.width >= 820
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.preferredWidth: 420
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 10
                            SkelBone { implicitWidth: 124; implicitHeight: 14; color: root.colBoneStrong }
                            SkelMuted { Layout.fillWidth: true; Layout.fillHeight: true; radius: 12 }
                            SkelAccent { Layout.alignment: Qt.AlignRight; implicitWidth: 104; implicitHeight: 34; radius: 17 }
                        }
                    }
                }

                // View C: Card Library List
                SkelCard {
                    objectName: "skelSrLibraryView"
                    visible: srRoot.sr.subTab === "library"
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 8
                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 10 }
                            SkelMuted { implicitWidth: 96; implicitHeight: 34; radius: 10 }
                        }
                        Repeater {
                            model: visible ? 8 : 0
                            delegate: Rectangle {
                                id: srLibDel
                                required property int index
                                Layout.fillWidth: true
                                Layout.preferredHeight: 46
                                radius: 10
                                color: root.colBoneMuted
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 12
                                    anchors.rightMargin: 12
                                    spacing: 10
                                    SkelAccent { implicitWidth: 28; implicitHeight: 18; radius: 9 }
                                    SkelBone { implicitWidth: 124 + (srLibDel.index % 3) * 24; implicitHeight: 11; color: root.colBoneStrong }
                                    SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 240; implicitHeight: 9 }
                                    Item { Layout.fillWidth: true }
                                    SkelMuted { implicitWidth: 52; implicitHeight: 18; radius: 9 }
                                }
                            }
                        }
                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }

    // ─── Exercises Tracker Skeleton (1:1 Chrome Header + 2 Control Rows + 50/50 Split) ───
    Component {
        id: exercisesTrackerSkeleton
        Item {
            id: exRoot
            readonly property var exState: SkeletonLayoutState.exercisesState
            readonly property bool showBody: exRoot.exState.showBodyMetrics
            readonly property int todayWeekday: (new Date().getDay() + 6) % 7
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.edgePad
                spacing: 6

                PluginChromeBar { pillWidth: 0; responsiveHeight: true }

                // Row 1: Date Nav + 7 Weekday Pills + Rest Timer + Actions
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    spacing: 6
                    SkelMuted { implicitWidth: 118; implicitHeight: 26; radius: 13 }
                    Repeater {
                        model: root.width >= 680 ? 7 : 4
                        delegate: Rectangle {
                            id: dayDel
                            required property int index
                            implicitWidth: 38
                            implicitHeight: 26
                            radius: 13
                            color: dayDel.index === exRoot.todayWeekday ? root.colBoneAccent : root.colCardFill
                        }
                    }
                    Item { Layout.fillWidth: true }
                    SkelMuted { implicitWidth: 114; implicitHeight: 26; radius: 13 }
                    Repeater { model: 2; delegate: SkelMuted { implicitWidth: 74; implicitHeight: 26; radius: 13 } }
                }

                // Row 2: Template Pills + Save/Manage + Right Summary
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 26
                    spacing: 6
                    Repeater {
                        model: Math.min(root.width >= 820 ? 10 : 5, Math.max(1, exRoot.exState.templateCount))
                        delegate: Rectangle {
                            id: tmplDel
                            required property int index
                            implicitWidth: 64
                            implicitHeight: 24
                            radius: 12
                            color: tmplDel.index === 0 ? root.colBoneAccent : root.colBoneMuted
                        }
                    }
                    SkelMuted { implicitWidth: 88; implicitHeight: 24; radius: 12 }
                    SkelMuted { implicitWidth: 64; implicitHeight: 24; radius: 12 }
                    Item { Layout.fillWidth: true }
                    SkelMuted { visible: root.width >= 960; implicitWidth: 132; implicitHeight: 10 }
                }

                // 2-Column Split matching DashboardExercisesTracker (columns: root.width >= 880 ? 2 : 1)
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10

                    SkelCard {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: 500
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 14
                            spacing: 10
                            SkelBone { implicitWidth: 152; implicitHeight: 14; color: root.colBoneStrong }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                SkelMuted { Layout.fillWidth: true; implicitHeight: 32; radius: 10 }
                                Repeater { model: 3; delegate: SkelMuted { implicitWidth: 38; implicitHeight: 32; radius: 8 } }
                                SkelAccent { implicitWidth: 58; implicitHeight: 32; radius: 16 }
                            }
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Repeater { model: 8; delegate: SkelMuted { implicitWidth: 46; implicitHeight: 18; radius: 9 } }
                                Item { Layout.fillWidth: true }
                            }
                            Repeater {
                                model: 5
                                delegate: Rectangle {
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 62
                                    radius: 12
                                    color: root.colBoneMuted
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 10
                                        spacing: 10
                                        SkelBone { implicitWidth: 18; implicitHeight: 18; radius: 9 }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            spacing: 5
                                            SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 188; implicitHeight: 11; color: root.colBoneStrong }
                                            SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 144; implicitHeight: 8; opacity: 0.7 }
                                        }
                                        Item { Layout.fillWidth: true }
                                        SkelBone { implicitWidth: 62; implicitHeight: 22; radius: 11 }
                                    }
                                }
                            }
                            Item { Layout.fillHeight: true }
                            SkelMuted { Layout.fillWidth: true; implicitHeight: 28; radius: 10 }
                        }
                    }

                    SkelCard {
                        objectName: "skelExercisesBodyMetrics"
                        visible: exRoot.showBody && root.width >= 880
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: 500
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 14
                            spacing: 10
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                SkelBone { implicitWidth: 96; implicitHeight: 13; color: root.colBoneStrong }
                                Item { Layout.fillWidth: true }
                                Rectangle { implicitWidth: 64; implicitHeight: 24; radius: 12; color: exRoot.exState.galleryMode === "body3d" ? root.colBoneAccent : root.colBoneMuted }
                                Rectangle { implicitWidth: 64; implicitHeight: 24; radius: 12; color: (exRoot.exState.galleryMode === "compare" || exRoot.exState.galleryMode === "beforeafter") ? root.colBoneAccent : root.colBoneMuted }
                                Rectangle { implicitWidth: 64; implicitHeight: 24; radius: 12; color: exRoot.exState.galleryMode === "progress" ? root.colBoneAccent : root.colBoneMuted }
                            }
                            // Mode A: 3D Body Mannequin
                            SkelMuted {
                                objectName: "skelExercisesGallery_body3d"
                                visible: exRoot.exState.galleryMode !== "progress" && exRoot.exState.galleryMode !== "compare" && exRoot.exState.galleryMode !== "beforeafter"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.minimumHeight: 240
                                radius: 14
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: Math.min(96, Math.max(46, parent.width * 0.22))
                                    height: Math.min(290, Math.max(130, parent.height * 0.78))
                                    radius: width * 0.42
                                    color: root.colBone
                                }
                                Column {
                                    anchors.left: parent.left
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.leftMargin: 16
                                    spacing: 22
                                    Repeater { model: parent.parent.visible ? 4 : 0; delegate: SkelBone { width: 76; height: 20; radius: 8 } }
                                }
                                Column {
                                    anchors.right: parent.right
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.rightMargin: 16
                                    spacing: 26
                                    Repeater { model: parent.parent.visible ? 3 : 0; delegate: SkelBone { width: 70; height: 20; radius: 8 } }
                                }
                            }
                            // Mode B: Progress Charts
                            ColumnLayout {
                                objectName: "skelExercisesGallery_progress"
                                visible: exRoot.exState.galleryMode === "progress"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 10
                                SkelMuted { Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumHeight: 150; radius: 12 }
                                SkelMuted { Layout.fillWidth: true; Layout.fillHeight: true; Layout.minimumHeight: 120; radius: 12 }
                            }
                            // Mode C: Before / After Compare
                            RowLayout {
                                objectName: "skelExercisesGallery_compare"
                                visible: exRoot.exState.galleryMode === "compare" || exRoot.exState.galleryMode === "beforeafter"
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 10
                                SkelMuted { Layout.fillWidth: true; Layout.fillHeight: true; radius: 12 }
                                SkelMuted { Layout.fillWidth: true; Layout.fillHeight: true; radius: 12 }
                            }
                            SkelBone { implicitWidth: 148; implicitHeight: 11 }
                            GridLayout {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 114
                                columns: 3
                                columnSpacing: 8
                                rowSpacing: 8
                                Repeater {
                                    model: visible ? 6 : 0
                                    delegate: Rectangle { Layout.fillWidth: true; Layout.fillHeight: true; radius: 8; color: root.colBoneMuted }
                                }
                            }
                            SkelMuted { Layout.fillWidth: true; implicitHeight: 38; radius: 10 }
                        }
                    }
                }
            }
        }
    }

    // ─── Local Music Skeleton (1:1 Chrome Header + Full-Width Search Row + 6-Col Albums) ───
    Component {
        id: localMusicSkeleton
        Item {
            id: lmRoot
            readonly property var ms: SkeletonLayoutState.musicState
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.edgePad
                spacing: 6

                PluginChromeBar { pillWidth: 112 }

                // Full-width Nav + Search bar directly under Chrome Header (matches actual Local Music!)
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    spacing: 8
                    Repeater { model: 4; delegate: SkelMuted { implicitWidth: 22; implicitHeight: 22; radius: 11 } }
                    SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 320; implicitHeight: 28; radius: 14 }
                    Item { Layout.fillWidth: true }
                }

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 10

                    // Left Navigation + Library + Genres + Pinned rail
                    SkelCard {
                        objectName: "skelMusicLeftRail"
                        visible: !lmRoot.ms.sidebarCollapsed && root.width >= 660
                        Layout.fillWidth: false
                        Layout.minimumWidth: 196
                        Layout.preferredWidth: 210
                        Layout.maximumWidth: 214
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8
                            SkelAccent { Layout.fillWidth: true; implicitHeight: 26; radius: 8 }
                            SkelMuted { Layout.fillWidth: true; implicitHeight: 24; radius: 8 }
                            GridLayout {
                                Layout.fillWidth: true
                                columns: 2
                                columnSpacing: 6
                                rowSpacing: 6
                                Repeater { model: visible ? 4 : 0; delegate: SkelMuted { Layout.fillWidth: true; implicitHeight: 20; radius: 7 } }
                            }
                            Repeater {
                                model: visible ? 9 : 0
                                delegate: RowLayout {
                                    Layout.fillWidth: true
                                    SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 104; implicitHeight: 9 }
                                    Item { Layout.fillWidth: true }
                                    SkelMuted { implicitWidth: 18; implicitHeight: 8 }
                                }
                            }
                            Item { Layout.fillHeight: true }
                            Repeater { model: visible ? 2 : 0; delegate: SkelMuted { Layout.fillWidth: true; implicitHeight: 28; radius: 8 } }
                        }
                    }

                    // Center Main Content
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        Layout.preferredWidth: 640
                        spacing: 10

                        readonly property bool isTrackListMode: {
                            const vm = String(lmRoot.ms.viewMode ?? "home")
                            return vm === "tracks" || vm === "songs" || vm === "playlist" || vm === "playlists"
                                || vm === "genre" || vm === "folder" || vm === "queue" || vm === "search"
                        }

                        // Home / Albums / Artists
                        ColumnLayout {
                            objectName: "skelMusicGridView"
                            visible: !parent.isTrackListMode
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 10

                            SkelCard {
                                visible: lmRoot.ms.viewMode === "home"
                                Layout.fillWidth: true
                                Layout.preferredHeight: 76
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 12
                                    spacing: 12
                                    SkelBone { implicitWidth: 52; implicitHeight: 52; radius: 8 }
                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        spacing: 6
                                        SkelBone { implicitWidth: 188; implicitHeight: 13; color: root.colBoneStrong }
                                        Row {
                                            spacing: 8
                                            SkelAccent { width: 72; height: 24; radius: 12 }
                                            SkelMuted { width: 92; height: 24; radius: 12 }
                                        }
                                    }
                                }
                            }

                            RowLayout {
                                Layout.fillWidth: true
                                SkelBone { implicitWidth: 96; implicitHeight: 12; color: root.colBoneStrong }
                                Item { Layout.fillWidth: true }
                                SkelMuted { visible: lmRoot.ms.viewMode === "home"; implicitWidth: 52; implicitHeight: 10 }
                            }

                            GridLayout {
                                id: musicGrid
                                Layout.fillWidth: true
                                Layout.fillHeight: lmRoot.ms.viewMode !== "home"
                                Layout.preferredHeight: Math.min(340, Math.max(210, root.height * 0.39))
                                readonly property int cols: root.width >= 1120 ? 6 : (root.width >= 820 ? 4 : 3)
                                columns: musicGrid.cols
                                columnSpacing: 10
                                rowSpacing: 10
                                Repeater {
                                    model: visible ? (musicGrid.cols * (lmRoot.ms.viewMode === "home" ? 2 : 3)) : 0
                                    delegate: ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        spacing: 5
                                        SkelMuted {
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            radius: lmRoot.ms.viewMode === "artists" ? 48 : 8
                                        }
                                        SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 92; implicitHeight: 9 }
                                        SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 64; implicitHeight: 8 }
                                    }
                                }
                            }

                            RowLayout {
                                visible: lmRoot.ms.viewMode === "home"
                                Layout.fillWidth: true
                                Layout.topMargin: 6
                                SkelBone { implicitWidth: 60; implicitHeight: 12; color: root.colBoneStrong }
                                Item { Layout.fillWidth: true }
                                SkelMuted { implicitWidth: 52; implicitHeight: 10 }
                            }
                            RowLayout {
                                visible: lmRoot.ms.viewMode === "home"
                                Layout.fillWidth: true
                                Layout.preferredHeight: 86
                                spacing: 12
                                Repeater {
                                    model: visible ? (root.width >= 1120 ? 7 : 5) : 0
                                    delegate: Column {
                                        Layout.fillWidth: true
                                        spacing: 5
                                        SkelMuted { anchors.horizontalCenter: parent.horizontalCenter; width: 62; height: 62; radius: 31 }
                                        SkelBone { anchors.horizontalCenter: parent.horizontalCenter; width: 54; height: 8 }
                                    }
                                }
                            }
                            Item { visible: lmRoot.ms.viewMode === "home"; Layout.fillHeight: true }
                        }

                        // Tracks / Playlists / Genre / Folder / Queue / Search table mode
                        ColumnLayout {
                            objectName: "skelMusicTrackListView"
                            visible: parent.isTrackListMode
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 6
                            SkelBone { implicitWidth: 110; implicitHeight: 13; color: root.colBoneStrong }
                            Repeater {
                                model: visible ? Math.max(10, Math.min(20, Math.floor(Math.max(380, root.height - 168) / 38))) : 0
                                delegate: RowLayout {
                                    id: mtrkDel
                                    required property int index
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: 32
                                    spacing: 10
                                    SkelMuted { implicitWidth: 28; implicitHeight: 28; radius: 6 }
                                    SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 150 + (mtrkDel.index % 3) * 28; implicitHeight: 10; color: mtrkDel.index === 0 ? root.colBoneAccent : root.colBone }
                                    Item { Layout.fillWidth: true }
                                    SkelMuted { implicitWidth: 84; implicitHeight: 9 }
                                    SkelMuted { implicitWidth: 36; implicitHeight: 9 }
                                }
                            }
                            Item { Layout.fillHeight: true }
                        }
                    }

                    // Right Queue / Lyrics rail
                    SkelCard {
                        objectName: "skelMusicRightDrawer"
                        visible: lmRoot.ms.rightDrawerOpen && root.width >= 960
                        Layout.fillWidth: false
                        Layout.minimumWidth: 224
                        Layout.preferredWidth: 244
                        Layout.maximumWidth: 248
                        Layout.fillHeight: true
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 10
                            spacing: 8
                            RowLayout {
                                Layout.fillWidth: true
                                spacing: 6
                                Rectangle { Layout.fillWidth: true; implicitHeight: 24; radius: 12; color: lmRoot.ms.rightDrawerTab !== "lyrics" ? root.colBoneAccent : root.colBoneMuted }
                                Rectangle { Layout.fillWidth: true; implicitHeight: 24; radius: 12; color: lmRoot.ms.rightDrawerTab === "lyrics" ? root.colBoneAccent : root.colBoneMuted }
                            }
                            SkelMuted { Layout.fillWidth: true; implicitHeight: 46; radius: 8 }
                            Repeater {
                                model: visible ? 11 : 0
                                delegate: RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    SkelBone { visible: lmRoot.ms.rightDrawerTab !== "lyrics"; implicitWidth: 20; implicitHeight: 20; radius: 5 }
                                    SkelMuted { Layout.fillWidth: true; implicitHeight: 9 }
                                }
                            }
                            Item { Layout.fillHeight: true }
                        }
                    }
                }

                // Bottom Transport Bar
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 52
                    Layout.leftMargin: 6
                    Layout.rightMargin: 6
                    spacing: 12
                    SkelBone { implicitWidth: 40; implicitHeight: 40; radius: 8 }
                    Column {
                        spacing: 5
                        SkelBone { width: 112; height: 11 }
                        SkelMuted { width: 68; height: 8 }
                    }
                    Item { Layout.fillWidth: true }
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.maximumWidth: 360
                        spacing: 6
                        Row {
                            Layout.alignment: Qt.AlignHCenter
                            spacing: 10
                            SkelMuted { width: 22; height: 22; radius: 11 }
                            SkelMuted { width: 22; height: 22; radius: 11 }
                            SkelAccent { width: 30; height: 30; radius: 15 }
                            SkelMuted { width: 22; height: 22; radius: 11 }
                            SkelMuted { width: 22; height: 22; radius: 11 }
                        }
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 4; radius: 2 }
                    }
                    Item { Layout.fillWidth: true }
                    SkelAccent { visible: root.width >= 720; implicitWidth: 96; implicitHeight: 5; radius: 2.5 }
                }
            }
        }
    }

    // ─── Planner Skeleton (1:1 Chrome Header + Unified Flush 7-Day Hairline Grid) ───
    Component {
        id: plannerSkeleton
        Item {
            id: plRoot
            readonly property string mode: SkeletonLayoutState.plannerViewMode
            readonly property int todayCol: (new Date().getDay() + 6) % 7
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.edgePad
                spacing: 6

                PluginChromeBar { pillWidth: 54; pill2Width: 54 }

                // Sub-toolbar: < Today > | Date Range | [Week|Year] + 3 icons
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 30
                    spacing: 8
                    SkelMuted { implicitWidth: 82; implicitHeight: 24; radius: 12 }
                    Item { Layout.fillWidth: true }
                    SkelBone { implicitWidth: 152; implicitHeight: 14; color: root.colBoneAccent }
                    Item { Layout.fillWidth: true }
                    Rectangle { implicitWidth: 50; implicitHeight: 24; radius: 12; color: plRoot.mode !== "year" ? root.colBoneAccent : root.colBoneMuted }
                    Rectangle { implicitWidth: 46; implicitHeight: 24; radius: 12; color: plRoot.mode === "year" ? root.colBoneAccent : root.colBoneMuted }
                    Repeater { model: 3; delegate: SkelMuted { implicitWidth: 22; implicitHeight: 22; radius: 7 } }
                }

                Item {
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    // Mode A: Unified Flush 7-Column Weekly Grid
                    RowLayout {
                        objectName: "skelPlannerWeekView"
                        anchors.fill: parent
                        visible: plRoot.mode !== "year"
                        spacing: 0

                        // Left Time Ruler aligned cleanly below Day Header (34px) + All-Day (36px)
                        ColumnLayout {
                            visible: root.width >= 640
                            Layout.fillWidth: false
                            Layout.minimumWidth: 48
                            Layout.preferredWidth: 48
                            Layout.maximumWidth: 48
                            Layout.fillHeight: true
                            spacing: 0
                            Item {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 34
                            }
                            Item {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 36
                                SkelBone { anchors.centerIn: parent; width: 32; height: 7; radius: 3.5; opacity: 0.55 }
                            }
                            Repeater {
                                model: visible ? 15 : 0
                                delegate: Item {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    SkelBone { anchors.centerIn: parent; width: 30; height: 7; radius: 3.5; opacity: 0.65 }
                                }
                            }
                        }

                        // Unified container with flush columns separated by 1px hairlines
                        SkelCard {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            Layout.minimumWidth: 0
                            readonly property int cols: root.width >= 760 ? 7 : 4

                            RowLayout {
                                anchors.fill: parent
                                spacing: 0
                                Repeater {
                                    model: parent.parent.visible ? parent.parent.cols : 0
                                    delegate: Item {
                                        id: pcolDel
                                        required property int index
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true

                                        // Subtle today column tint
                                        Rectangle {
                                            anchors.fill: parent
                                            visible: pcolDel.index === plRoot.todayCol
                                            color: Qt.alpha(root.accentColor, root.isLight ? 0.04 : 0.05)
                                        }

                                        // Vertical hairline divider between columns
                                        Rectangle {
                                            visible: pcolDel.index > 0
                                            anchors.left: parent.left
                                            anchors.top: parent.top
                                            anchors.bottom: parent.bottom
                                            width: 1
                                            color: root.colDivider
                                        }

                                        ColumnLayout {
                                            anchors.fill: parent
                                            spacing: 0

                                            // Flush Day Header Banner
                                            Rectangle {
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 34
                                                color: pcolDel.index === plRoot.todayCol ? root.colBoneAccent : "transparent"
                                                SkelBone {
                                                    anchors.centerIn: parent
                                                    width: 68
                                                    height: 10
                                                    color: pcolDel.index === plRoot.todayCol ? root.colBoneStrong : root.colBone
                                                }
                                            }

                                            // All-Day Strip + Bottom Hairline
                                            Item {
                                                Layout.fillWidth: true
                                                Layout.preferredHeight: 36
                                                SkelMuted {
                                                    anchors.left: parent.left
                                                    anchors.top: parent.top
                                                    anchors.margins: 6
                                                    width: 38
                                                    height: 8
                                                }
                                                Rectangle {
                                                    anchors.left: parent.left
                                                    anchors.right: parent.right
                                                    anchors.bottom: parent.bottom
                                                    height: 1
                                                    color: root.colDivider
                                                }
                                            }

                                            // Hourly Schedule Body
                                            Item {
                                                id: colSlots
                                                Layout.fillWidth: true
                                                Layout.fillHeight: true
                                                Rectangle {
                                                    visible: pcolDel.index < 5
                                                    x: 4; y: 6
                                                    width: parent.width - 8
                                                    height: pcolDel.index === 0 ? 52 : 28
                                                    radius: 7
                                                    color: root.colBoneMuted
                                                }
                                                Rectangle {
                                                    visible: pcolDel.index % 2 === 1
                                                    x: 4; y: colSlots.height * 0.58
                                                    width: parent.width - 8
                                                    height: 48
                                                    radius: 7
                                                    color: root.colBoneMuted
                                                }
                                                Rectangle {
                                                    visible: pcolDel.index >= 2 && pcolDel.index < 6
                                                    x: 4; y: colSlots.height * (0.44 + (pcolDel.index % 3) * 0.14)
                                                    width: parent.width - 8
                                                    height: 54
                                                    radius: 7
                                                    color: pcolDel.index === plRoot.todayCol ? root.colBoneAccent : root.colBoneMuted
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // Mode B: Horizontal 12-Month Yearly Board (ZERO items created when in Week mode!)
                    Item {
                        id: skelYearHost
                        objectName: "skelPlannerYearGrid"
                        anchors.fill: parent
                        visible: plRoot.mode === "year"
                        PlannerYearlyBoardSkeleton {
                            anchors.fill: parent
                            activeModel: skelYearHost.visible
                        }
                    }
                }
            }
        }
    }

    // Body-only Yearly Planner Skeleton shown inside PlannerWorkspace while switching Week -> Year.
    Component {
        id: plannerYearlySkeleton
        Item {
            PlannerYearlyBoardSkeleton {
                anchors.fill: parent
                activeModel: root.visible
            }
        }
    }

    // ─── Wallpaper Skeleton (Zero Hidden Style Delegates) ───
    Component {
        id: wallpaperSkeleton
        Item {
            id: wpRoot
            readonly property string wstyle: SkeletonLayoutState.wallpaperStyle
            readonly property bool collapsedTopBar: root.height > 0 && root.height < 92
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.fillSurface ? 10 : (wpRoot.collapsedTopBar ? 6 : 4)
                spacing: wpRoot.collapsedTopBar ? 0 : 8

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    Layout.alignment: wpRoot.collapsedTopBar ? Qt.AlignVCenter : Qt.AlignTop
                    spacing: 6
                    SkelMuted { implicitWidth: 28; implicitHeight: 28; radius: 14 }
                    SkelAccent { implicitWidth: 74; implicitHeight: 26; radius: 13 }
                    SkelMuted { implicitWidth: 82; implicitHeight: 26; radius: 13 }
                    SkelMuted { visible: root.width >= 580; implicitWidth: 96; implicitHeight: 26; radius: 13 }
                    SkelMuted { visible: root.width >= 720; implicitWidth: 68; implicitHeight: 26; radius: 13 }
                    Item { Layout.fillWidth: true }
                    SkelMuted { visible: !wpRoot.collapsedTopBar && root.width >= 520; Layout.preferredWidth: Math.min(220, Math.max(120, root.width * 0.19)); implicitHeight: 28; radius: 14 }
                    Repeater { model: 3; delegate: SkelMuted { visible: root.width >= 680; implicitWidth: 24; implicitHeight: 24; radius: 12 } }
                    SkelMuted { visible: !GlobalStates.desktopEditMode; implicitWidth: 56; implicitHeight: 26; radius: 13 }
                    SkelAccent { visible: !GlobalStates.desktopEditMode; implicitWidth: 56; implicitHeight: 26; radius: 13 }
                }

                Item {
                    visible: !wpRoot.collapsedTopBar
                    Layout.fillWidth: true
                    Layout.fillHeight: true

                    Item {
                        objectName: "skelWallpaperCaelestia"
                        anchors.fill: parent
                        visible: wpRoot.wstyle !== "grid" && wpRoot.wstyle !== "coverflow"

                        RowLayout {
                            id: wpStripRow
                            anchors.fill: parent
                            visible: parent.visible && root.height < 260
                            spacing: 8
                            readonly property int stripCount: Math.max(3, Math.min(7, Math.floor(Math.max(320, root.width) / 152)))
                            Repeater {
                                model: visible ? wpStripRow.stripCount : 0
                                delegate: SkelCard {
                                    id: wpStripCard
                                    required property int index
                                    readonly property bool isMid: wpStripCard.index === Math.floor(wpStripRow.stripCount / 2)
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    border.width: wpStripCard.isMid ? 2 : 0
                                    border.color: root.colBoneAccent
                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 6
                                        spacing: 5
                                        Item {
                                            Layout.fillWidth: true
                                            Layout.fillHeight: true
                                            SkelMuted { anchors.fill: parent; radius: 7 }
                                            SkelAccent {
                                                visible: wpStripCard.isMid
                                                anchors.top: parent.top
                                                anchors.right: parent.right
                                                anchors.margins: 5
                                                width: 14
                                                height: 14
                                                radius: 7
                                            }
                                        }
                                        SkelBone { Layout.alignment: Qt.AlignHCenter; Layout.fillWidth: true; Layout.maximumWidth: 88; implicitHeight: 8 }
                                    }
                                }
                            }
                        }

                        GridLayout {
                            id: wallGrid
                            anchors.fill: parent
                            visible: parent.visible && root.height >= 260
                            readonly property int cols: root.width >= 960 ? 5 : (root.width >= 640 ? 3 : 2)
                            columns: wallGrid.cols
                            columnSpacing: 8
                            rowSpacing: 8
                            Repeater {
                                model: visible ? (wallGrid.cols * 2) : 0
                                delegate: SkelCard {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    ColumnLayout {
                                        anchors.fill: parent
                                        anchors.margins: 8
                                        spacing: 6
                                        SkelMuted { Layout.fillWidth: true; Layout.fillHeight: true; radius: 8 }
                                        SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 100; implicitHeight: 9 }
                                    }
                                }
                            }
                        }
                    }

                    GridLayout {
                        id: wallFullGrid
                        objectName: "skelWallpaperGrid"
                        anchors.fill: parent
                        visible: wpRoot.wstyle === "grid"
                        readonly property int cols: root.width >= 960 ? 5 : (root.width >= 640 ? 3 : 2)
                        columns: wallFullGrid.cols
                        columnSpacing: 8
                        rowSpacing: 8
                        Repeater {
                            model: visible ? (wallFullGrid.cols * (root.height >= 260 ? 3 : 1)) : 0
                            delegate: SkelCard {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 8
                                    spacing: 6
                                    SkelMuted { Layout.fillWidth: true; Layout.fillHeight: true; radius: 8 }
                                    SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 100; implicitHeight: 9 }
                                }
                            }
                        }
                    }

                    RowLayout {
                        objectName: "skelWallpaperCoverflow"
                        anchors.fill: parent
                        visible: wpRoot.wstyle === "coverflow"
                        spacing: 10
                        Repeater {
                            model: visible ? (root.width >= 900 ? 5 : 3) : 0
                            delegate: SkelCard {
                                id: wcfDel
                                required property int index
                                readonly property int midIdx: (root.width >= 900 ? 5 : 3) >> 1
                                readonly property bool isCenter: wcfDel.index === wcfDel.midIdx
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.topMargin: wcfDel.isCenter ? 0 : (root.height >= 260 ? 28 : 12)
                                Layout.bottomMargin: wcfDel.isCenter ? 0 : (root.height >= 260 ? 28 : 12)
                                Layout.preferredWidth: wcfDel.isCenter ? 340 : 180
                                border.width: wcfDel.isCenter ? 2 : 0
                                border.color: root.colBoneAccent
                                SkelMuted { anchors.fill: parent; anchors.margins: 8; radius: 10 }
                            }
                        }
                    }
                }
            }
        }
    }

    // ─── Clipboard Skeleton (Borderless Flat Rows Matching Actual Clipboard) ───
    Component {
        id: clipboardSkeleton
        Item {
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.fillSurface ? 12 : 4
                spacing: 8

                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 28
                    SkelBone { implicitWidth: 82; implicitHeight: 14; color: root.colBoneStrong }
                    Item { Layout.fillWidth: true }
                    SkelMuted { implicitWidth: 24; implicitHeight: 24; radius: 12 }
                    SkelMuted { implicitWidth: 24; implicitHeight: 24; radius: 12 }
                }

                SkelMuted { Layout.fillWidth: true; implicitHeight: 30; radius: 8 }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 6
                    SkelAccent { Layout.fillWidth: true; implicitHeight: 28; radius: 14 }
                    Repeater { model: 3; delegate: SkelMuted { Layout.fillWidth: true; implicitHeight: 28; radius: 14 } }
                }

                Repeater {
                    model: 6
                    delegate: Rectangle {
                        id: clipDel
                        required property int index
                        Layout.fillWidth: true
                        Layout.preferredHeight: clipDel.index === 5 ? 64 : 36
                        radius: 10
                        color: clipDel.index === 0 ? root.colBoneAccent : "transparent"
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 10
                            SkelMuted { visible: clipDel.index === 5; implicitWidth: 68; implicitHeight: 48; radius: 6 }
                            SkelBone { visible: clipDel.index < 5; implicitWidth: 15; implicitHeight: 15; radius: 4 }
                            SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 240; implicitHeight: 10; color: clipDel.index === 0 ? root.colBoneStrong : root.colBone }
                            Item { Layout.fillWidth: true }
                            SkelMuted { implicitWidth: 14; implicitHeight: 14; radius: 7 }
                            SkelMuted { implicitWidth: 14; implicitHeight: 14; radius: 7 }
                        }
                    }
                }
                Item { Layout.fillHeight: true }
            }
        }
    }

    // ─── Cheatsheet Keybinds & Elements Skeletons (Exact 150px Nav Rail + 2-Col Table) ───
    Component {
        id: cheatsheetSkeleton
        Item {
            RowLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8

                ColumnLayout {
                    visible: root.width >= 560
                    Layout.fillWidth: false
                    Layout.minimumWidth: root.width > 900 ? 150 : 60
                    Layout.preferredWidth: Layout.minimumWidth
                    Layout.maximumWidth: Layout.minimumWidth
                    Layout.fillHeight: true
                    spacing: 10
                    SkelMuted { implicitWidth: 32; implicitHeight: 32; radius: 16 }
                    SkelAccent { Layout.fillWidth: true; implicitHeight: 34; radius: 12 }
                    SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 12 }
                    Item { Layout.fillHeight: true }
                }

                SkelCard {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.fillHeight: true
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            SkelBone { implicitWidth: 18; implicitHeight: 18; radius: 5 }
                            SkelBone { implicitWidth: 88; implicitHeight: 15; color: root.colBoneStrong }
                            SkelMuted { implicitWidth: 32; implicitHeight: 18; radius: 9 }
                            Item { Layout.fillWidth: true }
                            SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 230; implicitHeight: 32; radius: 16 }
                            SkelAccent { implicitWidth: 108; implicitHeight: 32; radius: 16 }
                        }

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 6
                            SkelAccent { implicitWidth: 62; implicitHeight: 26; radius: 13 }
                            Repeater { model: root.width >= 720 ? 5 : 2; delegate: SkelMuted { implicitWidth: 104; implicitHeight: 26; radius: 13 } }
                            Item { Layout.fillWidth: true }
                        }

                        Repeater {
                            model: root.height >= 700 ? 3 : 2
                            delegate: Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 212
                                radius: 12
                                color: root.colBoneMuted
                                border.width: 1
                                border.color: root.colDivider
                                ColumnLayout {
                                    anchors.fill: parent
                                    anchors.margins: 12
                                    spacing: 8
                                    RowLayout {
                                        Layout.fillWidth: true
                                        spacing: 8
                                        SkelBone { implicitWidth: 16; implicitHeight: 16; radius: 5 }
                                        SkelBone { implicitWidth: 136; implicitHeight: 12; color: root.colBoneStrong }
                                        Item { Layout.fillWidth: true }
                                        SkelMuted { implicitWidth: 22; implicitHeight: 16; radius: 8 }
                                    }
                                    Rectangle { Layout.fillWidth: true; implicitHeight: 1; color: root.colDivider }
                                    Repeater {
                                        model: 6
                                        delegate: RowLayout {
                                            id: kbDel
                                            required property int index
                                            Layout.fillWidth: true
                                            spacing: 16
                                            Item {
                                                Layout.preferredWidth: 176
                                                implicitHeight: 22
                                                Row {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    spacing: 5
                                                    SkelBone { width: 22; height: 18; radius: 5 }
                                                    SkelMuted { width: 32 + (kbDel.index % 3) * 16; height: 18; radius: 5; color: root.colBone }
                                                }
                                            }
                                            SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 176 + (kbDel.index % 3) * 32; implicitHeight: 10; opacity: 0.72 }
                                            Item { Layout.fillWidth: true }
                                        }
                                    }
                                }
                            }
                        }
                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }

    Component {
        id: elementsSkeleton
        Item {
            RowLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8

                ColumnLayout {
                    visible: root.width >= 560
                    Layout.fillWidth: false
                    Layout.minimumWidth: root.width > 900 ? 150 : 60
                    Layout.preferredWidth: Layout.minimumWidth
                    Layout.maximumWidth: Layout.minimumWidth
                    Layout.fillHeight: true
                    spacing: 10
                    SkelMuted { implicitWidth: 32; implicitHeight: 32; radius: 16 }
                    SkelMuted { Layout.fillWidth: true; implicitHeight: 34; radius: 12 }
                    SkelAccent { Layout.fillWidth: true; implicitHeight: 34; radius: 12 }
                    Item { Layout.fillHeight: true }
                }

                SkelCard {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.fillHeight: true
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 14
                        spacing: 10

                        RowLayout {
                            Layout.fillWidth: true
                            spacing: 8
                            SkelBone { implicitWidth: 18; implicitHeight: 18; radius: 5 }
                            SkelBone { implicitWidth: 124; implicitHeight: 14; color: root.colBoneStrong }
                            SkelMuted { implicitWidth: 36; implicitHeight: 18; radius: 9 }
                            Item { Layout.fillWidth: true }
                            SkelMuted { implicitWidth: 196; implicitHeight: 30; radius: 15 }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            implicitHeight: 64
                            radius: 10
                            color: root.colBoneMuted
                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 10
                                spacing: 12
                                SkelAccent { implicitWidth: 44; implicitHeight: 44; radius: 8 }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 6
                                    SkelBone { implicitWidth: 112; implicitHeight: 13; color: root.colBoneStrong }
                                    SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 260; implicitHeight: 10 }
                                }
                            }
                        }

                        // True 18-column Periodic Table silhouette (7 periods + Lanthanide/Actinide rows)
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            spacing: 4
                            // Period 1: col 1 + spacer(16) + col 18
                            RowLayout {
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                spacing: 4
                                SkelAccent { Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true; radius: 4 }
                                Item { Layout.fillWidth: true; Layout.preferredWidth: 16; Layout.fillHeight: true }
                                SkelMuted { Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true; radius: 4 }
                            }
                            // Periods 2 & 3: cols 1-2 + spacer(10) + cols 13-18
                            Repeater {
                                model: 2
                                delegate: RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    spacing: 4
                                    Repeater { model: 2; delegate: SkelMuted { Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true; radius: 4 } }
                                    Item { Layout.fillWidth: true; Layout.preferredWidth: 10; Layout.fillHeight: true }
                                    Repeater { model: 6; delegate: SkelMuted { Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true; radius: 4 } }
                                }
                            }
                            // Periods 4-7: compact 3-block segmented 18-col bars (s:2 | d:10 | p:6) for crisp silhouette & fast Frame-0
                            Repeater {
                                model: 4
                                delegate: RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    spacing: 4
                                    Repeater { model: 2; delegate: SkelMuted { Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true; radius: 4 } }
                                    SkelMuted { Layout.fillWidth: true; Layout.preferredWidth: 10; Layout.fillHeight: true; radius: 4 }
                                    Repeater { model: 6; delegate: SkelMuted { Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true; radius: 4 } }
                                }
                            }
                            // Lanthanide & Actinide rows (offset 2 cols on left, 15 cols wide, 1 col on right)
                            Item { Layout.fillWidth: true; implicitHeight: 6 }
                            Repeater {
                                model: 2
                                delegate: RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    spacing: 4
                                    Item { Layout.fillWidth: true; Layout.preferredWidth: 2; Layout.fillHeight: true }
                                    SkelMuted { Layout.fillWidth: true; Layout.preferredWidth: 15; Layout.fillHeight: true; radius: 4 }
                                    Item { Layout.fillWidth: true; Layout.preferredWidth: 1; Layout.fillHeight: true }
                                }
                            }
                        }

                        // Bottom category legend chips (2 centered rows matching Periodic Table filter pills)
                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.topMargin: 2
                            spacing: 6
                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 6
                                SkelAccent { implicitWidth: 42; implicitHeight: 20; radius: 10 }
                                Repeater { model: root.width >= 760 ? 6 : 3; delegate: SkelMuted { implicitWidth: 78; implicitHeight: 20; radius: 10 } }
                            }
                            RowLayout {
                                Layout.alignment: Qt.AlignHCenter
                                spacing: 6
                                Repeater { model: root.width >= 760 ? 4 : 2; delegate: SkelMuted { implicitWidth: 86; implicitHeight: 20; radius: 10 } }
                            }
                        }
                    }
                }
            }
        }
    }

    // ─── Redesigned Session Deck Skeleton (1:1 Match to Abyss Orbital Session Deck) ───
    Component {
        id: sessionSkeleton
        Item {
            readonly property color colSelectedTile: ColorUtils.mix(root.accentColor, root.colCardFill, root.isLight ? 0.14 : 0.18)
            readonly property color colSelectedHalo: ColorUtils.mix(root.accentColor, root.colCardFill, root.isLight ? 0.14 : 0.18)
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.fillSurface ? 16 : 4
                spacing: 12

                // Top Identity & Live Telemetry Ribbon
                SkelCard {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 68
                    radius: 18
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 14
                        anchors.rightMargin: 16
                        spacing: 12
                        SkelBone { Layout.fillWidth: false; Layout.preferredWidth: 44; Layout.preferredHeight: 44; radius: 22 }
                        Column {
                            Layout.fillWidth: false
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 5
                            SkelBone { width: 96; height: 13; color: root.colBoneStrong }
                            Row {
                                spacing: 6
                                SkelMuted { width: 58; height: 20; radius: 10 }
                                SkelMuted { visible: Battery.available; width: 48; height: 20; radius: 10 }
                            }
                        }
                        Item { Layout.fillWidth: true }
                        ColumnLayout {
                            Layout.fillWidth: false
                            Layout.alignment: Qt.AlignVCenter | Qt.AlignRight
                            spacing: 4
                            SkelBone { Layout.alignment: Qt.AlignRight; implicitWidth: 62; implicitHeight: 20; color: root.colBoneStrong }
                            SkelMuted { Layout.alignment: Qt.AlignRight; implicitWidth: 76; implicitHeight: 10 }
                        }
                    }
                }

                // Asymmetric Split Console
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    spacing: 12

                    // Left Orbital Focal Stage
                    SkelCard {
                        Layout.fillHeight: true
                        Layout.preferredWidth: Math.round(Math.max(196, Math.min(232, root.width * 0.35)))
                        Layout.minimumWidth: 184
                        radius: 18
                        ColumnLayout {
                            anchors.fill: parent
                            anchors.margins: 16
                            spacing: 12
                            Item { Layout.fillHeight: true }
                            Rectangle {
                                Layout.alignment: Qt.AlignHCenter
                                implicitWidth: 128
                                implicitHeight: 128
                                radius: 64
                                color: "transparent"
                                border.width: 1.5
                                border.color: root.colBoneAccent
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 96
                                    height: 96
                                    radius: 48
                                    color: colSelectedHalo
                                }
                                Rectangle {
                                    anchors.centerIn: parent
                                    width: 68
                                    height: 68
                                    radius: 34
                                    color: root.colBoneAccent
                                }
                            }
                            SkelBone { Layout.alignment: Qt.AlignHCenter; implicitWidth: 74; implicitHeight: 15; color: root.colBoneStrong }
                            SkelMuted { Layout.alignment: Qt.AlignHCenter; implicitWidth: 98; implicitHeight: 10 }
                            Item { Layout.fillHeight: true }
                            Rectangle {
                                Layout.fillWidth: true
                                implicitHeight: 34
                                radius: 17
                                color: colSelectedHalo
                            }
                        }
                    }

                    // Right Command Matrix: 2x2 Bento + Bottom Power Dock
                    ColumnLayout {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumWidth: 0
                        spacing: 10

                        GridLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: true
                            columns: 2
                            columnSpacing: 10
                            rowSpacing: 10
                            Repeater {
                                model: 4
                                delegate: SkelCard {
                                    id: sessTile
                                    required property int index
                                    Layout.fillWidth: true
                                    Layout.fillHeight: true
                                    radius: 16
                                    color: sessTile.index === 0 ? colSelectedTile : root.colCardFill
                                    border.width: sessTile.index === 0 ? 1.5 : 0
                                    border.color: root.colBoneAccent
                                    SkelBone { anchors.left: parent.left; anchors.top: parent.top; anchors.margins: 12; width: 36; height: 36; radius: 11; color: sessTile.index === 0 ? root.colBoneAccent : root.colBone }
                                    SkelMuted { anchors.right: parent.right; anchors.top: parent.top; anchors.margins: 12; width: 22; height: 22; radius: 7 }
                                    Column {
                                        anchors.left: parent.left
                                        anchors.bottom: parent.bottom
                                        anchors.margins: 12
                                        spacing: 4
                                        SkelBone { width: 72; height: 12; color: sessTile.index === 0 ? root.colBoneStrong : root.colBone }
                                        SkelMuted { width: 96; height: 8 }
                                    }
                                }
                            }
                        }

                        SkelCard {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 96
                            radius: 18
                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 8
                                spacing: 8
                                Repeater {
                                    model: Session.showHibernateAction ? 4 : 3
                                    delegate: Rectangle {
                                        Layout.fillWidth: true
                                        Layout.fillHeight: true
                                        radius: 13
                                        color: root.colBoneMuted
                                        Column {
                                            anchors.centerIn: parent
                                            spacing: 5
                                            SkelBone { anchors.horizontalCenter: parent.horizontalCenter; width: 28; height: 28; radius: 9 }
                                            SkelMuted { anchors.horizontalCenter: parent.horizontalCenter; width: 44; height: 8 }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Conditional Safety Warnings Strip (matches 660x492 when active)
                SkelCard {
                    visible: root.height >= 476
                    Layout.fillWidth: true
                    Layout.preferredHeight: 32
                    radius: 12
                    color: root.colBoneMuted
                }
            }
        }
    }

    // ─── Shell Update Skeleton ───
    Component {
        id: updateSkeleton
        Item {
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.fillSurface ? 14 : 6
                spacing: 10

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    SkelBone { implicitWidth: 38; implicitHeight: 38; radius: 19 }
                    Column {
                        spacing: 4
                        SkelBone { width: 96; height: 15; color: root.colBoneStrong }
                        SkelAccent { width: 42; height: 10; radius: 5 }
                    }
                    SkelMuted { implicitWidth: 26; implicitHeight: 26; radius: 13 }
                    Item { Layout.fillWidth: true }
                }

                SkelCard {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 168
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8
                        SkelBone { implicitWidth: 118; implicitHeight: 12; color: root.colBoneStrong }
                        Repeater {
                            model: 5
                            delegate: RowLayout {
                                Layout.fillWidth: true
                                spacing: 18
                                SkelMuted { implicitWidth: 92; implicitHeight: 10 }
                                SkelBone { implicitWidth: 72; implicitHeight: 16; radius: 8 }
                                Item { Layout.fillWidth: true }
                            }
                        }
                    }
                }

                SkelCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 8
                        SkelBone { implicitWidth: 126; implicitHeight: 12; color: root.colBoneStrong }
                        Repeater {
                            model: 10
                            delegate: RowLayout {
                                Layout.fillWidth: true
                                spacing: 10
                                SkelMuted { implicitWidth: 52; implicitHeight: 16; radius: 8 }
                                SkelBone { Layout.fillWidth: true; implicitHeight: 10 }
                                SkelMuted { implicitWidth: 44; implicitHeight: 9 }
                            }
                        }
                        Item { Layout.fillHeight: true }
                    }
                }

                RowLayout {
                    Layout.fillWidth: true
                    spacing: 10
                    SkelMuted { implicitWidth: 140; implicitHeight: 10 }
                    Item { Layout.fillWidth: true }
                    SkelMuted { implicitWidth: 68; implicitHeight: 34; radius: 17 }
                }
            }
        }
    }

    // ─── Edit Desktop Mode Dock Skeletons (Top / Left / Right / Bottom) ───
    // Borderless solid tonal hierarchy identical to Settings Skeleton Shimmer
    // (`SkelCard` / `colDockCard` -> `SkelMuted` / `colDockStrip` -> `SkelBone`
    // -> `colBoneStrong` -> `SkelAccent`) with exact 1:1 control anatomy.
    Component {
        id: editStageTopSkeleton
        Item {
            id: esTop
            objectName: "skelEditStageTop"
            readonly property bool collapsed: (GlobalStates.desktopEditMode && !GlobalStates.stageTopDockVisualExpanded)
                || (root.height > 0 && root.height < 92)
            readonly property bool showActions: !GlobalStates.desktopEditMode || !GlobalStates.stageBottomDockVisualExpanded
            readonly property real availW: root.width - (esTop.showActions ? 140 : 0)
            readonly property bool compactHdr: root.width > 0 && esTop.availW < 740
            readonly property bool ultraCompactHdr: root.width > 0 && esTop.availW < 560
            readonly property bool minimalHdr: root.width > 0 && esTop.availW < 370
            readonly property real cardW: Math.round(168 * Appearance.fontSizeScale)

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                anchors.topMargin: 7
                anchors.bottomMargin: 7
                spacing: esTop.collapsed ? 0 : 6

                // Tier 1: AbyssCustomizationDock topBarHeight: 40
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 40
                    Layout.maximumHeight: 40
                    spacing: root.width < 780 ? 4 : 6

                    SkelCard {
                        visible: !esTop.minimalHdr
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                    }
                    SkelCard {
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                    }

                    // 4-tab segmented capsule (Static | Animated | Color & Theme | Effects)
                    SkelCard {
                        implicitHeight: 32
                        implicitWidth: esTopTabRow.implicitWidth + 6
                        radius: 16
                        Row {
                            id: esTopTabRow
                            anchors.centerIn: parent
                            spacing: 2
                            SkelAccent {
                                width: esTop.ultraCompactHdr ? 30 : 74; height: 26; radius: 13
                                Row {
                                    anchors.centerIn: parent
                                    spacing: 5
                                    SkelBone { width: 11; height: 11; radius: 4; color: root.colBoneStrong }
                                    SkelBone { visible: !esTop.ultraCompactHdr; anchors.verticalCenter: parent.verticalCenter; width: 34; height: 8; color: root.colBoneStrong }
                                }
                            }
                            Item {
                                width: esTop.ultraCompactHdr ? 30 : 84; height: 26
                                Row {
                                    anchors.centerIn: parent
                                    spacing: 5
                                    SkelBone { width: 11; height: 11; radius: 4; color: root.colBoneMuted }
                                    SkelBone { visible: !esTop.ultraCompactHdr; anchors.verticalCenter: parent.verticalCenter; width: 46; height: 8 }
                                }
                            }
                            Item {
                                width: esTop.ultraCompactHdr ? 30 : (esTop.compactHdr ? 64 : 104); height: 26
                                Row {
                                    anchors.centerIn: parent
                                    spacing: 5
                                    SkelBone { width: 11; height: 11; radius: 4; color: root.colBoneMuted }
                                    SkelBone { visible: !esTop.ultraCompactHdr; anchors.verticalCenter: parent.verticalCenter; width: esTop.compactHdr ? 34 : 62; height: 8 }
                                }
                            }
                            Item {
                                width: esTop.ultraCompactHdr ? 30 : 72; height: 26
                                Row {
                                    anchors.centerIn: parent
                                    spacing: 5
                                    SkelBone { width: 11; height: 11; radius: 4; color: root.colBoneMuted }
                                    SkelBone { visible: !esTop.ultraCompactHdr; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 8 }
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Rounded search pill matching Settings search anatomy
                    SkelCard {
                        visible: !esTop.collapsed && !esTop.compactHdr
                        Layout.fillWidth: true
                        Layout.preferredWidth: 168
                        Layout.minimumWidth: 84
                        Layout.maximumWidth: 184
                        implicitHeight: 30
                        radius: 15
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 6
                            SkelBone { implicitWidth: 12; implicitHeight: 12; radius: 6 }
                            SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 96; implicitHeight: 8; color: root.colBone }
                            Item { Layout.fillWidth: true }
                        }
                    }

                    // Trailing QuickActionPills (Favourites, Random, Folder, Refresh)
                    SkelCard {
                        visible: !esTop.minimalHdr
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                    }
                    SkelCard {
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                    }
                    SkelCard {
                        visible: !esTop.ultraCompactHdr
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                    }
                    SkelCard {
                        visible: !esTop.compactHdr
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                    }

                    // Cancel / Done (hidden in unified mode when bottom dock is expanded)
                    SkelCard {
                        visible: esTop.showActions
                        implicitWidth: 64; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 34; height: 9 }
                    }
                    SkelAccent {
                        visible: esTop.showActions
                        implicitWidth: 62; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 30; height: 9; color: root.colBoneStrong }
                    }
                }

                Rectangle {
                    visible: !esTop.collapsed
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: root.colDivider
                }

                // Tier 2: Horizontal ListView carousel matching AbyssWallpaperContent cards
                Item {
                    id: esTopCarouselArea
                    visible: !esTop.collapsed
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    Row {
                        anchors.top: parent.top
                        anchors.bottom: parent.bottom
                        spacing: 10
                        Repeater {
                            model: esTopCarouselArea.visible
                                ? Math.max(3, Math.ceil(Math.max(320, esTopCarouselArea.width) / (esTop.cardW + 10)) + 1)
                                : 0
                            delegate: Item {
                                id: estDel
                                required property int index
                                width: esTop.cardW
                                height: Math.max(48, esTopCarouselArea.height - 2)

                                SkelCard {
                                    id: estCard
                                    anchors.top: parent.top
                                    anchors.topMargin: 2
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: parent.width - 4
                                    height: Math.max(32, parent.height - 22)
                                    radius: 13
                                    color: root.colDockCard

                                    // Soft horizon / preview silhouette inside wallpaper card
                                    SkelBone {
                                        anchors.left: parent.left
                                        anchors.top: parent.top
                                        anchors.margins: 10
                                        width: 18; height: 18; radius: 9
                                        color: root.colBoneMuted
                                    }
                                    SkelMuted {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.margins: 8
                                        height: Math.max(18, Math.round(parent.height * 0.32))
                                        radius: 7
                                        color: root.colBoneMuted
                                    }
                                    SkelAccent {
                                        visible: estDel.index === 0
                                        anchors.top: parent.top
                                        anchors.right: parent.right
                                        anchors.margins: 6
                                        width: 20; height: 20; radius: 10
                                        SkelBone { anchors.centerIn: parent; width: 8; height: 8; radius: 4; color: root.colBoneStrong }
                                    }
                                }

                                SkelBone {
                                    anchors.top: estCard.bottom
                                    anchors.topMargin: 5
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: Math.round(parent.width * (0.44 + (estDel.index % 3) * 0.08))
                                    height: 9
                                    radius: 4.5
                                    color: estDel.index === 0 ? root.colBoneStrong : root.colBone
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: editStageLeftSkeleton
        Item {
            id: esLeft
            objectName: "skelEditStageLeft"
            readonly property bool minimized: (GlobalStates.desktopEditMode && !GlobalStates.stageLeftDockVisualExpanded)
                || (root.width > 0 && root.width <= 72)

            // Minimized vertical rail (44px) matching widgetLeftMinimizedRail
            Column {
                visible: esLeft.minimized
                anchors.centerIn: parent
                spacing: 8
                SkelCard {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 30; height: 30; radius: 15
                    SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                }
                SkelAccent { anchors.horizontalCenter: parent.horizontalCenter; width: 18; height: 18; radius: 6 }
                SkelAccent { anchors.horizontalCenter: parent.horizontalCenter; width: 24; height: 18; radius: 9 }
            }

            // Expanded merged Left Dock matching DesktopWidgetEditToolbar verticalLeftDockSurface
            ColumnLayout {
                visible: !esLeft.minimized
                anchors.fill: parent
                anchors.margins: 8
                spacing: 7

                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 30
                    Layout.maximumHeight: 30
                    spacing: 5
                    SkelAccent {
                        implicitWidth: 20; implicitHeight: 20; radius: 6
                        SkelBone { anchors.centerIn: parent; width: 10; height: 10; radius: 3; color: root.colBoneStrong }
                    }
                    SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 68; implicitHeight: 12; radius: 5; color: root.colBoneStrong }
                    Item { Layout.fillWidth: true }
                    SkelAccent {
                        implicitWidth: 22; implicitHeight: 26; radius: 11
                        SkelBone { anchors.centerIn: parent; width: 10; height: 10; radius: 3; color: root.colBoneStrong }
                    }
                    SkelCard {
                        implicitWidth: 32; implicitHeight: 26; radius: 13
                        SkelBone { anchors.centerIn: parent; width: 16; height: 8; radius: 4 }
                    }
                    SkelCard {
                        implicitWidth: 26; implicitHeight: 26; radius: 13
                        SkelBone { anchors.centerIn: parent; width: 10; height: 10; radius: 5 }
                    }
                }

                // 4-tab segmented pill strip (All | Active | Settings | Options)
                SkelCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 30
                    radius: 15
                    RowLayout {
                        anchors.fill: parent
                        anchors.margins: 3
                        spacing: 2
                        SkelAccent {
                            Layout.fillWidth: true; Layout.fillHeight: true; radius: 12
                            SkelBone { anchors.centerIn: parent; width: Math.min(20, parent.width - 10); height: 8; color: root.colBoneStrong }
                        }
                        Item {
                            Layout.fillWidth: true; Layout.fillHeight: true
                            SkelBone { anchors.centerIn: parent; width: Math.min(28, parent.width - 8); height: 8 }
                        }
                        Item {
                            Layout.fillWidth: true; Layout.fillHeight: true
                            SkelBone { anchors.centerIn: parent; width: Math.min(34, parent.width - 8); height: 8 }
                        }
                        Item {
                            Layout.fillWidth: true; Layout.fillHeight: true
                            SkelBone { anchors.centerIn: parent; width: Math.min(32, parent.width - 8); height: 8 }
                        }
                    }
                }

                // Search pill matching Settings search bar
                SkelCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 30
                    radius: 15
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 10
                        anchors.rightMargin: 10
                        spacing: 6
                        SkelBone { implicitWidth: 12; implicitHeight: 12; radius: 6 }
                        SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 96; implicitHeight: 8; color: root.colBone }
                        Item { Layout.fillWidth: true }
                    }
                }

                // 2-column widget card gallery matching leftBuiltinGrid + AbyssCustomizationTile
                Item {
                    id: eslGalleryArea
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    Grid {
                        id: eslGrid
                        width: eslGalleryArea.width
                        columns: 2
                        spacing: 8
                        readonly property real cellW: Math.max(96, Math.floor((width - spacing) / 2))
                        readonly property real previewH: 60
                        readonly property real tileH: previewH + 5 + Math.ceil(Appearance.font.pixelSize.smaller * 1.35)

                        Repeater {
                            model: eslGalleryArea.visible
                                ? Math.max(8, Math.ceil(Math.max(240, eslGalleryArea.height) / Math.max(48, eslGrid.tileH + eslGrid.spacing)) * 2)
                                : 0
                            delegate: Item {
                                id: eslTile
                                required property int index
                                width: eslGrid.cellW
                                height: eslGrid.tileH

                                SkelCard {
                                    id: eslCard
                                    anchors.top: parent.top
                                    width: parent.width
                                    height: eslGrid.previewH
                                    radius: Math.min(14, Appearance.rounding.normal)

                                    // Mini widget preview silhouette matching real widget cards
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 28
                                        anchors.topMargin: 10
                                        anchors.bottomMargin: 10
                                        spacing: 8

                                        SkelBone {
                                            visible: eslTile.index % 2 === 0
                                            implicitWidth: 26; implicitHeight: 26
                                            radius: eslTile.index === 0 ? 13 : 7
                                            color: root.colBoneMuted
                                        }
                                        ColumnLayout {
                                            Layout.fillWidth: true
                                            spacing: 5
                                            SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 52; implicitHeight: 8; color: root.colBoneStrong }
                                            SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 64; implicitHeight: 6; color: root.colBone }
                                            SkelAccent { visible: eslTile.index % 3 === 1; Layout.fillWidth: true; Layout.maximumWidth: 42; implicitHeight: 5 }
                                        }
                                    }

                                    // Top-right circular add badge matching real widget cards
                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.right: parent.right
                                        anchors.margins: 6
                                        width: 19; height: 19; radius: 9.5
                                        color: root.colBoneAccent
                                        SkelBone {
                                            anchors.centerIn: parent
                                            width: 8; height: 8; radius: 4
                                            color: root.colBoneStrong
                                        }
                                    }
                                }

                                SkelBone {
                                    anchors.top: eslCard.bottom
                                    anchors.topMargin: 6
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: Math.min(parent.width - 12, 54 + (eslTile.index % 3) * 16)
                                    height: 9
                                    radius: 4.5
                                    color: root.colBoneStrong
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: editStageRightSkeleton
        Item {
            id: esRight
            objectName: "skelEditStageRight"
            readonly property bool minimized: (GlobalStates.desktopEditMode && !GlobalStates.stageRightDockVisualExpanded)
                || (root.width > 0 && root.width <= 72)

            // Minimized vertical rail (44px) matching abyssRightMinimizedRail
            Column {
                visible: esRight.minimized
                anchors.centerIn: parent
                spacing: 8
                SkelCard {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 30; height: 30; radius: 15
                    SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                }
                SkelAccent { anchors.horizontalCenter: parent.horizontalCenter; width: 18; height: 18; radius: 6 }
                SkelAccent { anchors.horizontalCenter: parent.horizontalCenter; width: 28; height: 18; radius: 9 }
            }

            // Expanded Right Dock matching AbyssEdgeEditor rightEdgeDockSurface 1:1
            ColumnLayout {
                visible: !esRight.minimized
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8 * Appearance.fontSizeScale

                // Header tab strip (Edge | Module | Popups) + collapse chevron
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: Math.round(30 * Appearance.fontSizeScale)
                    Layout.maximumHeight: Math.round(30 * Appearance.fontSizeScale)
                    spacing: 5

                    SkelCard {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        radius: 15
                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 2
                            spacing: 2
                            SkelAccent {
                                Layout.fillWidth: true; Layout.fillHeight: true; radius: 13
                                Row {
                                    anchors.centerIn: parent
                                    spacing: 4
                                    SkelBone { width: 10; height: 10; radius: 3; color: root.colBoneStrong }
                                    SkelBone { anchors.verticalCenter: parent.verticalCenter; width: 24; height: 8; color: root.colBoneStrong }
                                }
                            }
                            Item {
                                Layout.fillWidth: true; Layout.fillHeight: true
                                SkelBone { anchors.centerIn: parent; width: Math.min(34, parent.width - 10); height: 8 }
                            }
                            Item {
                                Layout.fillWidth: true; Layout.fillHeight: true
                                SkelBone { anchors.centerIn: parent; width: Math.min(36, parent.width - 10); height: 8 }
                            }
                        }
                    }

                    SkelCard {
                        implicitWidth: 28; implicitHeight: 28; radius: 14
                        SkelBone { anchors.centerIn: parent; width: 10; height: 10; radius: 5 }
                    }
                }

                Item {
                    id: esrCardsHost
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    Column {
                        width: esrCardsHost.width
                        spacing: 8 * Appearance.fontSizeScale

                        // Card 1: Edge selector (Top | Bottom | Left | Right) + Thickness slider + 2 Toggle buttons
                        SkelCard {
                            width: parent.width
                            implicitHeight: esrC1.implicitHeight + 16
                            height: implicitHeight
                            radius: 12

                            ColumnLayout {
                                id: esrC1
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 8
                                spacing: 7 * Appearance.fontSizeScale

                                Rectangle {
                                    Layout.fillWidth: true
                                    implicitHeight: 24 * Appearance.fontSizeScale
                                    radius: 12
                                    color: root.colBoneMuted
                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.margins: 2
                                        spacing: 2
                                        SkelAccent {
                                            Layout.fillWidth: true; Layout.fillHeight: true; radius: 10
                                            SkelBone { anchors.centerIn: parent; width: Math.min(20, parent.width - 6); height: 7; color: root.colBoneStrong }
                                        }
                                        Item { Layout.fillWidth: true; Layout.fillHeight: true; SkelBone { anchors.centerIn: parent; width: Math.min(26, parent.width - 6); height: 7 } }
                                        Item { Layout.fillWidth: true; Layout.fillHeight: true; SkelBone { anchors.centerIn: parent; width: Math.min(18, parent.width - 6); height: 7 } }
                                        Item { Layout.fillWidth: true; Layout.fillHeight: true; SkelBone { anchors.centerIn: parent; width: Math.min(22, parent.width - 6); height: 7 } }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: false
                                    spacing: 5
                                    Rectangle {
                                        implicitWidth: 26 * Appearance.fontSizeScale; implicitHeight: 26 * Appearance.fontSizeScale; radius: 8
                                        color: root.colBoneMuted
                                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 3 }
                                    }
                                    Rectangle {
                                        implicitWidth: 26 * Appearance.fontSizeScale; implicitHeight: 26 * Appearance.fontSizeScale; radius: 8
                                        color: root.colBoneMuted
                                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 3 }
                                    }
                                    Item {
                                        Layout.fillWidth: true
                                        implicitHeight: 16
                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width; height: 4; radius: 2
                                            color: root.colBoneMuted
                                            Rectangle { width: parent.width * 0.42; height: parent.height; radius: 2; color: root.colBoneAccent }
                                        }
                                        Rectangle {
                                            x: Math.max(0, parent.width * 0.42 - 5)
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 10; height: 10; radius: 5
                                            color: root.colBoneStrong
                                        }
                                    }
                                    SkelBone { implicitWidth: 26; implicitHeight: 8 }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: false
                                    spacing: 6
                                    SkelAccent {
                                        implicitWidth: 26 * Appearance.fontSizeScale; implicitHeight: 26 * Appearance.fontSizeScale; radius: 8
                                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 3; color: root.colBoneStrong }
                                    }
                                    SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 68; implicitHeight: 8 }
                                    Rectangle {
                                        implicitWidth: 26 * Appearance.fontSizeScale; implicitHeight: 26 * Appearance.fontSizeScale; radius: 8
                                        color: root.colBoneMuted
                                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 3 }
                                    }
                                    SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 58; implicitHeight: 8 }
                                }
                            }
                        }

                        // Card 2: Gap / Span / Scale sliders matching edgeCard2Col
                        SkelCard {
                            width: parent.width
                            implicitHeight: esrC2.implicitHeight + 16
                            height: implicitHeight
                            radius: 12

                            ColumnLayout {
                                id: esrC2
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 8
                                spacing: 5 * Appearance.fontSizeScale

                                Repeater {
                                    model: 3
                                    delegate: RowLayout {
                                        id: esrSliderRow
                                        required property int index
                                        Layout.fillWidth: true
                                        Layout.fillHeight: false
                                        Layout.preferredHeight: 24 * Appearance.fontSizeScale
                                        spacing: 5
                                        SkelBone { implicitWidth: 12; implicitHeight: 12; radius: 3; color: root.colBoneMuted }
                                        SkelBone { implicitWidth: 32; implicitHeight: 8 }
                                        Item {
                                            Layout.fillWidth: true
                                            implicitHeight: 16
                                            readonly property real frac: esrSliderRow.index === 0 ? 0.28 : (esrSliderRow.index === 1 ? 0.36 : 0.34)
                                            Rectangle {
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: parent.width; height: 4; radius: 2
                                                color: root.colBoneMuted
                                                Rectangle { width: parent.width * parent.parent.frac; height: parent.height; radius: 2; color: root.colBoneAccent }
                                            }
                                            Rectangle {
                                                x: Math.max(0, parent.width * parent.frac - 5)
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: 10; height: 10; radius: 5
                                                color: root.colBoneStrong
                                            }
                                        }
                                        SkelBone { implicitWidth: 28; implicitHeight: 8 }
                                    }
                                }
                            }
                        }

                        // Card 3: Module Radius + Edge-coupled badge + Auto radius toggle + Radius slider
                        SkelCard {
                            width: parent.width
                            implicitHeight: esrC3.implicitHeight + 16
                            height: implicitHeight
                            radius: 12

                            ColumnLayout {
                                id: esrC3
                                anchors.left: parent.left
                                anchors.right: parent.right
                                anchors.top: parent.top
                                anchors.margins: 8
                                spacing: 7 * Appearance.fontSizeScale

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: false
                                    spacing: 6
                                    SkelBone { implicitWidth: 82; implicitHeight: 10; color: root.colBoneStrong }
                                    Item { Layout.fillWidth: true }
                                    Rectangle {
                                        implicitWidth: 66; implicitHeight: 18; radius: 9
                                        color: root.colBoneMuted
                                        SkelBone { anchors.centerIn: parent; width: 46; height: 7 }
                                    }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: false
                                    spacing: 6
                                    Rectangle {
                                        implicitWidth: 26 * Appearance.fontSizeScale; implicitHeight: 26 * Appearance.fontSizeScale; radius: 8
                                        color: root.colBoneMuted
                                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 3 }
                                    }
                                    SkelBone { implicitWidth: 62; implicitHeight: 8 }
                                    Item { Layout.fillWidth: true }
                                }

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: false
                                    Layout.preferredHeight: 24 * Appearance.fontSizeScale
                                    spacing: 5
                                    SkelBone { implicitWidth: 36; implicitHeight: 8 }
                                    Item {
                                        Layout.fillWidth: true
                                        implicitHeight: 16
                                        Rectangle {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: parent.width; height: 4; radius: 2
                                            color: root.colBoneMuted
                                            Rectangle { width: parent.width * 0.45; height: parent.height; radius: 2; color: root.colBoneAccent }
                                        }
                                        Rectangle {
                                            x: Math.max(0, parent.width * 0.45 - 5)
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 10; height: 10; radius: 5
                                            color: root.colBoneStrong
                                        }
                                    }
                                    SkelBone { implicitWidth: 26; implicitHeight: 8 }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: editStageBottomSkeleton
        Item {
            id: esBottom
            objectName: "skelEditStageBottom"
            readonly property bool collapsed: (GlobalStates.desktopEditMode && !GlobalStates.stageBottomDockVisualExpanded)
                || (root.height > 0 && root.height <= 88)
            readonly property real headerAvailW: root.width - 132
            readonly property real tileW: Math.round(118 * Appearance.fontSizeScale)
            readonly property real previewH: Math.round(58 * Appearance.fontSizeScale)

            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                anchors.topMargin: 7
                anchors.bottomMargin: 7
                spacing: esBottom.collapsed ? 0 : 6 * Appearance.fontSizeScale

                // Tier 1 Header row matching AbyssEdgeEditor horizontalDock topBarHeight: 40
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 40 * Appearance.fontSizeScale
                    Layout.maximumHeight: 40 * Appearance.fontSizeScale
                    spacing: root.width < 780 ? 4 : 6

                    // Undo + Collapse + Reset
                    SkelCard {
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                    }
                    SkelCard {
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                    }
                    SkelCard {
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                    }

                    // 2-tab segmented capsule (Modules | Presets) matching splitSideDocks
                    SkelCard {
                        implicitHeight: 32
                        implicitWidth: esbTabRow.implicitWidth + 6
                        radius: 16
                        Row {
                            id: esbTabRow
                            anchors.centerIn: parent
                            spacing: 2
                            SkelAccent {
                                width: esBottom.headerAvailW < 420 ? 32 : 84; height: 26; radius: 13
                                Row {
                                    anchors.centerIn: parent
                                    spacing: 5
                                    SkelBone { width: 11; height: 11; radius: 4; color: root.colBoneStrong }
                                    SkelBone { visible: esBottom.headerAvailW >= 420; anchors.verticalCenter: parent.verticalCenter; width: 42; height: 8; color: root.colBoneStrong }
                                }
                            }
                            Item {
                                width: esBottom.headerAvailW < 420 ? 32 : 78; height: 26
                                Row {
                                    anchors.centerIn: parent
                                    spacing: 5
                                    SkelBone { width: 11; height: 11; radius: 4; color: root.colBoneMuted }
                                    SkelBone { visible: esBottom.headerAvailW >= 420; anchors.verticalCenter: parent.verticalCenter; width: 38; height: 8 }
                                }
                            }
                        }
                    }

                    Item { Layout.fillWidth: true }

                    // Search pill matching Settings search bar
                    SkelCard {
                        visible: !esBottom.collapsed && esBottom.headerAvailW >= 540
                        Layout.fillWidth: true
                        Layout.preferredWidth: 168
                        Layout.minimumWidth: 84
                        Layout.maximumWidth: 184
                        implicitHeight: 30
                        radius: 15
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 6
                            SkelBone { implicitWidth: 12; implicitHeight: 12; radius: 6 }
                            SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 92; implicitHeight: 8; color: root.colBone }
                            Item { Layout.fillWidth: true }
                        }
                    }

                    // 3 trailing DockTogglePills (Snap, Ruler, OutputOnly)
                    SkelAccent {
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 3; color: root.colBoneStrong }
                    }
                    SkelAccent {
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 3; color: root.colBoneStrong }
                    }
                    SkelCard {
                        implicitWidth: 30; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 3 }
                    }

                    // Cancel + Done
                    SkelCard {
                        implicitWidth: 64; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 34; height: 9 }
                    }
                    SkelAccent {
                        implicitWidth: 62; implicitHeight: 30; radius: 15
                        SkelBone { anchors.centerIn: parent; width: 30; height: 9; color: root.colBoneStrong }
                    }
                }

                Rectangle {
                    visible: !esBottom.collapsed
                    Layout.fillWidth: true
                    implicitHeight: 1
                    color: root.colDivider
                }

                // Tier 2A Horizontal fixed-width AbyssCustomizationTile row matching moduleGalleryRow
                Item {
                    id: esbGalleryArea
                    visible: !esBottom.collapsed
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true

                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8 * Appearance.fontSizeScale
                        Repeater {
                            model: esbGalleryArea.visible
                                ? Math.max(3, Math.ceil(Math.max(360, esbGalleryArea.width) / (esBottom.tileW + 8)) + 1)
                                : 0
                            delegate: Item {
                                id: esbTile
                                required property int index
                                width: esBottom.tileW
                                height: Math.min(esbGalleryArea.height, esBottom.previewH + 5 + 16 + 1 + 14)

                                SkelCard {
                                    id: esbCard
                                    anchors.top: parent.top
                                    width: parent.width
                                    height: Math.min(esBottom.previewH, Math.max(44, parent.height - 32))
                                    radius: Math.min(14, Appearance.rounding.normal)
                                    color: root.colDockCard

                                    // Top-left edge tag pill ("TOP")
                                    SkelAccent {
                                        anchors.top: parent.top
                                        anchors.left: parent.left
                                        anchors.margins: 6
                                        width: 24; height: 12; radius: 6
                                    }

                                    // Top-right status checkmark / add circle
                                    Rectangle {
                                        anchors.top: parent.top
                                        anchors.right: parent.right
                                        anchors.margins: 6
                                        width: 18; height: 18; radius: 9
                                        color: esbTile.index < 6 ? root.colBoneMuted : root.colBoneAccent
                                        SkelBone {
                                            anchors.centerIn: parent
                                            width: 8; height: 8; radius: 4
                                            color: esbTile.index < 6 ? root.colBone : root.colBoneStrong
                                        }
                                    }

                                    // Center-bottom mini module silhouette
                                    Row {
                                        anchors.left: parent.left
                                        anchors.right: parent.right
                                        anchors.bottom: parent.bottom
                                        anchors.leftMargin: 10
                                        anchors.rightMargin: 10
                                        anchors.bottomMargin: 10
                                        spacing: 5
                                        SkelBone {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 12; height: 12; radius: 4
                                            color: esbTile.index % 3 === 1 ? root.colBoneAccent : root.colBone
                                        }
                                        SkelBone {
                                            anchors.verticalCenter: parent.verticalCenter
                                            width: 34 + (esbTile.index % 3) * 14
                                            height: 7; radius: 3.5
                                            color: root.colBoneStrong
                                        }
                                    }
                                }

                                SkelBone {
                                    anchors.top: esbCard.bottom
                                    anchors.topMargin: 5
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: Math.min(parent.width - 12, 58 + (esbTile.index % 3) * 14)
                                    height: 9
                                    radius: 4.5
                                    color: root.colBoneStrong
                                }
                                SkelMuted {
                                    anchors.top: esbCard.bottom
                                    anchors.topMargin: 18
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: Math.min(parent.width - 28, 28 + (esbTile.index % 2) * 16)
                                    height: 7
                                    radius: 3.5
                                    color: root.colBone
                                }
                            }
                        }
                    }
                }

                // Tier 2B Contextual Module Inspector Strip (38px) matching dockModuleInspector 1:1
                SkelCard {
                    visible: !esBottom.collapsed && root.height >= 146
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 38 * Appearance.fontSizeScale
                    radius: 11
                    RowLayout {
                        anchors.fill: parent
                        anchors.leftMargin: 8
                        anchors.rightMargin: 8
                        spacing: 6
                        Rectangle {
                            implicitWidth: 96; implicitHeight: 24; radius: 12; color: root.colBoneMuted
                            SkelBone { anchors.centerIn: parent; width: 58; height: 8 }
                        }
                        Rectangle {
                            implicitWidth: 24; implicitHeight: 24; radius: 12; color: root.colBoneMuted
                            SkelBone { anchors.centerIn: parent; width: 10; height: 10; radius: 5 }
                        }
                        Row {
                            spacing: 4
                            Repeater {
                                model: 4
                                delegate: SkelBone { width: 14; height: 14; radius: 4; color: root.colBoneMuted }
                            }
                        }
                        Rectangle {
                            visible: root.width >= 560
                            implicitWidth: 68; implicitHeight: 24; radius: 12; color: root.colBoneMuted
                            SkelBone { anchors.centerIn: parent; width: 40; height: 8 }
                        }
                        Row {
                            visible: root.width >= 680
                            spacing: 4
                            Repeater {
                                model: 4
                                delegate: Rectangle {
                                    width: 22; height: 22; radius: 6; color: root.colBoneMuted
                                    SkelBone { anchors.centerIn: parent; width: 10; height: 10; radius: 3 }
                                }
                            }
                        }
                        Item {
                            visible: root.width >= 760
                            implicitWidth: 74; implicitHeight: 16
                            Rectangle {
                                anchors.verticalCenter: parent.verticalCenter
                                width: parent.width; height: 4; radius: 2; color: root.colBoneMuted
                                Rectangle { width: parent.width * 0.42; height: parent.height; radius: 2; color: root.colBoneAccent }
                            }
                            Rectangle {
                                x: Math.max(0, parent.width * 0.42 - 5)
                                anchors.verticalCenter: parent.verticalCenter
                                width: 10; height: 10; radius: 5; color: root.colBoneStrong
                            }
                        }
                        Item { Layout.fillWidth: true }
                        Row {
                            spacing: 5
                            Repeater {
                                model: 3
                                delegate: Rectangle {
                                    width: 22; height: 22; radius: 6; color: root.colBoneMuted
                                    SkelBone { anchors.centerIn: parent; width: 10; height: 10; radius: 3 }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: editStageLeftAbyssSkeleton
        Item {
            id: esLeftAbyss
            objectName: "skelEditStageLeftAbyss"
            readonly property bool minimized: (GlobalStates.desktopEditMode && !GlobalStates.stageLeftDockVisualExpanded)
                || (root.width > 0 && root.width <= 72)
            Column {
                visible: esLeftAbyss.minimized
                anchors.centerIn: parent
                spacing: 8
                SkelCard {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 30; height: 30; radius: 15
                    SkelBone { anchors.centerIn: parent; width: 12; height: 12; radius: 6 }
                }
                SkelAccent { anchors.horizontalCenter: parent.horizontalCenter; width: 18; height: 18; radius: 6 }
            }
            ColumnLayout {
                visible: !esLeftAbyss.minimized
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 30
                    Layout.maximumHeight: 30
                    spacing: 6
                    SkelAccent { implicitWidth: 18; implicitHeight: 18; radius: 5 }
                    SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 108; implicitHeight: 12; color: root.colBoneStrong }
                    Item { Layout.fillWidth: true }
                    SkelCard {
                        implicitWidth: 28; implicitHeight: 28; radius: 14
                        SkelBone { anchors.centerIn: parent; width: 10; height: 10; radius: 5 }
                    }
                }
                Repeater {
                    model: 6
                    delegate: SkelCard {
                        id: eslaRow
                        required property int index
                        Layout.fillWidth: true
                        Layout.preferredHeight: 44
                        radius: 11
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8
                            SkelBone { implicitWidth: 16; implicitHeight: 16; radius: 5; color: eslaRow.index === 0 ? root.colBoneAccent : root.colBone }
                            SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 102 + (eslaRow.index % 2) * 20; implicitHeight: 10 }
                            Item { Layout.fillWidth: true }
                            SkelMuted { implicitWidth: 34; implicitHeight: 18; radius: 9 }
                        }
                    }
                }
                Item { Layout.fillHeight: true }
            }
        }
    }

    Component {
        id: editStageLeftDashboardSkeleton
        Item {
            id: esLeftDash
            objectName: "skelEditStageLeftDashboard"
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 30
                    Layout.maximumHeight: 30
                    spacing: 6
                    SkelAccent { implicitWidth: 18; implicitHeight: 18; radius: 5 }
                    SkelBone { implicitWidth: 64; implicitHeight: 12; color: root.colBoneStrong }
                    Item { Layout.fillWidth: true }
                    SkelAccent { implicitWidth: 26; implicitHeight: 26; radius: 13 }
                }
                Repeater {
                    model: Math.max(2, Math.min(6, root._dashOrderedPages.length))
                    delegate: SkelCard {
                        id: esldTab
                        required property int index
                        Layout.fillWidth: true
                        Layout.preferredHeight: 42
                        radius: 11
                        color: esldTab.index === root._dashActivePageIndex ? root.colBoneAccent : root.colDockCard
                        RowLayout {
                            anchors.fill: parent
                            anchors.leftMargin: 10
                            anchors.rightMargin: 10
                            spacing: 8
                            SkelBone { implicitWidth: 16; implicitHeight: 16; radius: 5; color: esldTab.index === root._dashActivePageIndex ? root.colBoneStrong : root.colBone }
                            SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 92; implicitHeight: 10; color: esldTab.index === root._dashActivePageIndex ? root.colBoneStrong : root.colBone }
                            Item { Layout.fillWidth: true }
                        }
                    }
                }
                Item { Layout.fillHeight: true }
            }
        }
    }

    Component {
        id: editStageRightDashboardSkeleton
        Item {
            id: esRightDash
            objectName: "skelEditStageRightDashboard"
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 30
                    Layout.maximumHeight: 30
                    spacing: 6
                    SkelAccent { implicitWidth: 18; implicitHeight: 18; radius: 5 }
                    SkelBone { implicitWidth: 96; implicitHeight: 12; color: root.colBoneStrong }
                    Item { Layout.fillWidth: true }
                }
                SkelCard {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 96
                    radius: 12
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 8
                        SkelBone { implicitWidth: 84; implicitHeight: 10; color: root.colBoneStrong }
                        RowLayout {
                            Layout.fillWidth: true
                            Layout.fillHeight: false
                            spacing: 6
                            SkelAccent { Layout.fillWidth: true; implicitHeight: 28; radius: 14 }
                            SkelMuted { Layout.fillWidth: true; implicitHeight: 28; radius: 14 }
                        }
                        SkelMuted { Layout.fillWidth: true; implicitHeight: 24; radius: 8 }
                    }
                }
                SkelCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 12
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 10
                        Repeater {
                            model: 3
                            delegate: ColumnLayout {
                                Layout.fillWidth: true
                                spacing: 5
                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.fillHeight: false
                                    SkelBone { implicitWidth: 74; implicitHeight: 9 }
                                    Item { Layout.fillWidth: true }
                                    SkelMuted { implicitWidth: 34; implicitHeight: 14; radius: 7 }
                                }
                                SkelMuted { Layout.fillWidth: true; implicitHeight: 6; radius: 3 }
                            }
                        }
                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }

    Component {
        id: editStageRightWidgetSkeleton
        Item {
            id: esRightWid
            objectName: "skelEditStageRightWidget"
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: 8
                spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 30
                    Layout.maximumHeight: 30
                    spacing: 6
                    SkelAccent { implicitWidth: 18; implicitHeight: 18; radius: 5 }
                    SkelBone { implicitWidth: 108; implicitHeight: 12; color: root.colBoneStrong }
                    Item { Layout.fillWidth: true }
                    SkelCard {
                        implicitWidth: 28; implicitHeight: 28; radius: 14
                        SkelBone { anchors.centerIn: parent; width: 10; height: 10; radius: 5 }
                    }
                }
                SkelCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 12
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 10
                        spacing: 10
                        Repeater {
                            model: 4
                            delegate: SetSwitchRow { required property int index; labelWidth: 96 + (index % 2) * 18; active: index < 2 }
                        }
                        Repeater {
                            model: 2
                            delegate: SetSliderTile { labelWidth: 86; showBadge: false; fillFrac: 0.50 }
                        }
                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }

    Component {
        id: editStageBottomWidgetSkeleton
        Item {
            id: esBotWid
            objectName: "skelEditStageBottomWidget"
            readonly property bool collapsed: root.height > 0 && root.height <= 88
            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                anchors.topMargin: 7
                anchors.bottomMargin: 7
                spacing: esBotWid.collapsed ? 0 : 6
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 34
                    Layout.maximumHeight: 34
                    spacing: 6
                    SkelAccent {
                        implicitWidth: 74; implicitHeight: 28; radius: 14
                        SkelBone { anchors.centerIn: parent; width: 38; height: 8; color: root.colBoneStrong }
                    }
                    SkelCard {
                        implicitWidth: 78; implicitHeight: 28; radius: 14
                        SkelBone { anchors.centerIn: parent; width: 42; height: 8 }
                    }
                    SkelCard {
                        visible: root.width >= 620
                        implicitWidth: 74; implicitHeight: 28; radius: 14
                        SkelBone { anchors.centerIn: parent; width: 38; height: 8 }
                    }
                    Item { Layout.fillWidth: true }
                    SkelCard {
                        visible: !esBotWid.collapsed && root.width >= 520
                        implicitWidth: 168; implicitHeight: 28; radius: 14
                        RowLayout {
                            anchors.fill: parent; anchors.leftMargin: 10; anchors.rightMargin: 10; spacing: 6
                            SkelBone { implicitWidth: 12; implicitHeight: 12; radius: 6 }
                            SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 90; implicitHeight: 8; color: root.colBone }
                            Item { Layout.fillWidth: true }
                        }
                    }
                    SkelAccent {
                        implicitWidth: 62; implicitHeight: 28; radius: 14
                        SkelBone { anchors.centerIn: parent; width: 30; height: 8; color: root.colBoneStrong }
                    }
                }
                Item {
                    id: esbwRowHost
                    visible: !esBotWid.collapsed
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8
                        Repeater {
                            model: esbwRowHost.visible ? Math.max(3, Math.ceil(Math.max(360, esbwRowHost.width) / 136) + 1) : 0
                            delegate: Item {
                                width: 128
                                height: Math.min(esbwRowHost.height, 84)
                                SkelCard {
                                    id: esbwCard
                                    anchors.top: parent.top
                                    width: parent.width
                                    height: Math.min(60, Math.max(40, parent.height - 20))
                                    radius: 12
                                    SkelMuted { anchors.fill: parent; anchors.margins: 8; radius: 7 }
                                }
                                SkelBone {
                                    anchors.top: esbwCard.bottom
                                    anchors.topMargin: 5
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 72; height: 9
                                    color: root.colBoneStrong
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: editStageBottomDashboardSkeleton
        Item {
            id: esBotDash
            objectName: "skelEditStageBottomDashboard"
            readonly property bool collapsed: root.height > 0 && root.height <= 88
            ColumnLayout {
                anchors.fill: parent
                anchors.leftMargin: 14
                anchors.rightMargin: 14
                anchors.topMargin: 7
                anchors.bottomMargin: 7
                spacing: esBotDash.collapsed ? 0 : 6
                RowLayout {
                    Layout.fillWidth: true
                    Layout.fillHeight: false
                    Layout.preferredHeight: 34
                    Layout.maximumHeight: 34
                    spacing: 6
                    SkelAccent {
                        implicitWidth: 84; implicitHeight: 28; radius: 14
                        SkelBone { anchors.centerIn: parent; width: 44; height: 8; color: root.colBoneStrong }
                    }
                    SkelCard {
                        implicitWidth: 82; implicitHeight: 28; radius: 14
                        SkelBone { anchors.centerIn: parent; width: 42; height: 8 }
                    }
                    Item { Layout.fillWidth: true }
                    SkelCard {
                        implicitWidth: 72; implicitHeight: 28; radius: 14
                        SkelBone { anchors.centerIn: parent; width: 38; height: 8 }
                    }
                    SkelAccent {
                        implicitWidth: 62; implicitHeight: 28; radius: 14
                        SkelBone { anchors.centerIn: parent; width: 30; height: 8; color: root.colBoneStrong }
                    }
                }
                Item {
                    id: esbdRowHost
                    visible: !esBotDash.collapsed
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    clip: true
                    Row {
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 8
                        Repeater {
                            model: esbdRowHost.visible ? Math.max(3, Math.ceil(Math.max(360, esbdRowHost.width) / 136) + 1) : 0
                            delegate: Item {
                                width: 128
                                height: Math.min(esbdRowHost.height, 84)
                                SkelCard {
                                    id: esbdCard
                                    anchors.top: parent.top
                                    width: parent.width
                                    height: Math.min(60, Math.max(40, parent.height - 20))
                                    radius: 12
                                    SkelMuted { anchors.fill: parent; anchors.margins: 8; radius: 7 }
                                }
                                SkelBone {
                                    anchors.top: esbdCard.bottom
                                    anchors.topMargin: 5
                                    anchors.horizontalCenter: parent.horizontalCenter
                                    width: 72; height: 9
                                    color: root.colBoneStrong
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    Component {
        id: sidebarSkeleton
        Item {
            objectName: "skelSidebar"
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.fillSurface ? 12 : 4
                spacing: 10
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 34
                    spacing: 6
                    SkelAccent { Layout.fillWidth: true; implicitHeight: 30; radius: 15 }
                    SkelMuted { Layout.fillWidth: true; implicitHeight: 30; radius: 15 }
                    SkelMuted { Layout.fillWidth: true; implicitHeight: 30; radius: 15 }
                }
                GridLayout {
                    Layout.fillWidth: true
                    columns: 2
                    columnSpacing: 8
                    rowSpacing: 8
                    Repeater {
                        model: 4
                        delegate: SkelCard {
                            Layout.fillWidth: true
                            Layout.preferredHeight: 46
                            radius: 12
                            RowLayout {
                                anchors.fill: parent
                                anchors.margins: 10
                                spacing: 8
                                SkelBone { implicitWidth: 20; implicitHeight: 20; radius: 10 }
                                SkelMuted { Layout.fillWidth: true; implicitHeight: 10 }
                            }
                        }
                    }
                }
                SkelCard {
                    Layout.fillWidth: true
                    Layout.fillHeight: true
                    radius: 14
                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 12
                        spacing: 10
                        Repeater {
                            model: 5
                            delegate: RowLayout {
                                Layout.fillWidth: true
                                spacing: 10
                                SkelBone { implicitWidth: 24; implicitHeight: 24; radius: 12 }
                                ColumnLayout {
                                    Layout.fillWidth: true
                                    spacing: 4
                                    SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 160; implicitHeight: 10 }
                                    SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 120; implicitHeight: 8 }
                                }
                            }
                        }
                        Item { Layout.fillHeight: true }
                    }
                }
            }
        }
    }

    Component {
        id: listSkeleton
        Item {
            ColumnLayout {
                anchors.fill: parent
                anchors.margins: root.fillSurface ? 12 : 4
                spacing: 8
                RowLayout {
                    Layout.fillWidth: true
                    Layout.preferredHeight: 34
                    spacing: 8
                    Item { Layout.fillWidth: true }
                    SkelAccent { implicitWidth: 92; implicitHeight: 28; radius: 14 }
                    SkelMuted { implicitWidth: 92; implicitHeight: 28; radius: 14 }
                    Item { Layout.fillWidth: true }
                }
                Repeater {
                    model: 5
                    delegate: SkelCard {
                        id: listDel
                        required property int index
                        Layout.fillWidth: true
                        Layout.preferredHeight: 56
                        RowLayout {
                            anchors.fill: parent
                            anchors.margins: 12
                            spacing: 12
                            SkelBone { implicitWidth: 26; implicitHeight: 26; radius: 13 }
                            ColumnLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 6
                                SkelBone { Layout.fillWidth: true; Layout.maximumWidth: 160 + (listDel.index % 3) * 28; implicitHeight: 11 }
                                SkelMuted { Layout.fillWidth: true; Layout.maximumWidth: 124; implicitHeight: 9 }
                            }
                        }
                    }
                }
                Item { Layout.fillHeight: true }
            }
        }
    }
}
