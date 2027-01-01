pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import qs
import qs.modules.bar as Bar
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.notificationCenter
import qs.services

Bar.StyledPopup {
    id: root

    required property Item anchorItem
    required property string outputName
    property bool hoverAllowed: true
    // The popup may coexist with Quick Notes while its editor owns the output
    // keyboard. Only search/focus acquisition is deferred; pointer content
    // remains visible and interactive.
    property bool keyboardAllowed: true
    property bool entryBridgeHeld: false
    property bool exitGraceHeld: false
    property bool keyboardInteraction: false
    property bool hoverSessionArmed: true
    property int selectedTab: 0
    property int _screenTimeRevision: 0
    property int activityRangeDays: 1 // 1 (24h Today) | 7 (7 Days)
    property int activityHoveredSlot: -1
    property int activityPinnedSlot: -1
    readonly property int activityActiveSlot: root.activityHoveredSlot >= 0
        ? root.activityHoveredSlot
        : root.activityPinnedSlot
    // Legacy corner popup uses a tiny 0,0-local anchor. A proper Abyss module
    // has real output-relative geometry and must not snap to the far corner.
    property bool moduleAnchorMode: false
    property string cornerAttachmentEdge: "bottom"
    property string cornerTangentEdge: "end"
    property real cornerAttachmentThickness: Math.max(1, Math.min(32,
        Math.round(Config.options?.appearance?.screenEdge?.width ?? 10)))

    readonly property bool explicitForThisOutput:
        GlobalStates.notificationCenterExplicitOpen
        && GlobalStates.notificationCenterPresentationOutput === root.outputName
    readonly property real requestedPopupWidth: Math.max(320, Math.min(760,
        Config.options?.notificationCenter?.popupWidth ?? 420))
    readonly property real requestedPopupHeight: Math.max(260, Math.min(900,
        Config.options?.notificationCenter?.popupHeight ?? 560))
    readonly property var todayUsage: {
        if (!root.presentationActive || root.selectedTab !== 1)
            return ({ totalSeconds: 0, hourly: [] })
        const revision = root._screenTimeRevision
        return ScreenTime.getToday()
    }
    readonly property var activeRangeUsage: {
        if (!root.presentationActive || root.selectedTab !== 1)
            return ({ totalSeconds: 0, hourly: [] })
        const revision = root._screenTimeRevision
        return root.activityRangeDays > 1
            ? (ScreenTime.getCachedDays(root.activityRangeDays) || ScreenTime.getToday())
            : ScreenTime.getToday()
    }
    readonly property var todayApps: {
        if (!root.presentationActive || root.selectedTab !== 1)
            return []
        const revision = root._screenTimeRevision
        return ScreenTime.getAppList(root.activityRangeDays)
    }
    readonly property var activityGraphPoints: {
        if (!root.presentationActive || root.selectedTab !== 1)
            return []
        const revision = root._screenTimeRevision
        if (root.activityRangeDays > 1) {
            return ScreenTime.getDailySeries(root.activityRangeDays)
        }
        const hourly = Array.isArray(root.todayUsage?.hourly) && root.todayUsage.hourly.length === 24
            ? root.todayUsage.hourly
            : new Array(24).fill(0)
        const nowHour = new Date().getHours()
        const out = []
        for (let h = 0; h < 24; ++h) {
            const hh = String(h).padStart(2, "0")
            out.push({
                hour: h,
                label: hh + ":00",
                shortLabel: (h % 6 === 0 || h === 23) ? hh : "",
                seconds: Math.max(0, Number(hourly[h] || 0)),
                isCurrent: h === nowHour
            })
        }
        return out
    }
    readonly property int activityPeakHour: {
        const pts = root.activityGraphPoints
        if (root.activityRangeDays > 1 || pts.length !== 24)
            return -1
        let bestH = -1
        let bestSec = 0
        for (let i = 0; i < pts.length; ++i) {
            if (pts[i].seconds > bestSec) {
                bestSec = pts[i].seconds
                bestH = i
            }
        }
        return bestH
    }
    readonly property string activityGraphInspectionText: {
        const pts = root.activityGraphPoints
        const idx = root.activityActiveSlot
        if (idx >= 0 && idx < pts.length) {
            const pt = pts[idx]
            const dur = ScreenTime.formatDuration(Math.round(pt.seconds || 0))
            if (root.activityRangeDays > 1) {
                return pt.label + " · " + dur
            }
            const topApps = ScreenTime.getHourBreakdown(idx, 1)
            const topName = (topApps && topApps.length > 0) ? (" · " + String(topApps[0].name || "")) : ""
            return pt.label + " · " + dur + topName
        }
        if (root.activityRangeDays > 1) {
            const total = Number(root.activeRangeUsage?.totalSeconds ?? 0)
            return Translation.tr("Avg %1/day").arg(ScreenTime.formatDuration(Math.round(total / Math.max(1, root.activityRangeDays))))
        }
        if (root.activityPeakHour >= 0) {
            const hh = String(root.activityPeakHour).padStart(2, "0") + ":00"
            const peakSec = Math.round(Number(pts[root.activityPeakHour]?.seconds ?? 0))
            return peakSec > 0
                ? Translation.tr("Peak %1 · %2").arg(hh).arg(ScreenTime.formatDuration(peakSec))
                : Translation.tr("Peak %1").arg(hh)
        }
        return Translation.tr("Hourly timeline")
    }
    // Keep rows readable in the shared footprint across custom short and tall
    // Edgebar heights.
    readonly property real _effectiveContentHeight: {
        const requestedInner = Math.max(0, root.requestedPopupHeight - root._contentPadding * 2)
        return contentRoot.height > 0
            ? contentRoot.height
            : requestedInner
    }
    readonly property bool _activityNarrow: contentRoot.width > 0 && contentRoot.width < 345
    readonly property bool _activityWide: contentRoot.width >= 500
    readonly property bool _activityShort: root._effectiveContentHeight < 330
    readonly property bool _activityTall: root._effectiveContentHeight >= 520
    readonly property int _statCardHeight: Math.max(
        root._activityTall ? 56 : 52,
        Math.round(48 * Appearance.fontSizeScale))
    readonly property int _graphCardHeight: root._effectiveContentHeight < 165
        ? 0
        : (root._activityShort
            ? 68
            : (root._activityTall ? Math.min(184, Math.round(root._effectiveContentHeight * 0.27)) : 126))
    readonly property int _appRowHeight: Math.max(
        root._activityTall ? 36 : 34,
        Math.round(30 * Appearance.fontSizeScale))
    readonly property int _appRowSpacing: root._activityTall ? 6 : 5
    readonly property int _activityChromeHeight:
        30 + (root._activityTall ? 8 : 6) + root._statCardHeight + 6 + 18 + 6
    readonly property int visibleAppLimit: Math.max(0, Math.min(16,
        Math.floor((root._effectiveContentHeight - root._activityChromeHeight)
            / (root._appRowHeight + root._appRowSpacing))))
    readonly property var visibleApps: root.todayApps.slice(0, root.visibleAppLimit)
    readonly property int hiddenAppCount:
        Math.max(0, root.todayApps.length - root.visibleApps.length)
    readonly property real _appNameWidth: Math.max(58, Math.min(200,
        Math.round(contentRoot.width * 0.28)))
    readonly property real _appDurationWidth: Math.max(
        Math.round(50 * Appearance.fontSizeScale),
        Math.min(88, Math.round(contentRoot.width * 0.14 * Math.max(1, Appearance.fontSizeScale))))
    readonly property real _tonalDir: Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -1.0 : 1.0
    readonly property color _activitySubLayer: ColorUtils.tonalStep(
        Appearance.colors.colLayer1Base, root._tonalDir * 0.022)
    readonly property color _activityTrackLayer: ColorUtils.tonalStep(
        Appearance.colors.colLayer1Base, root._tonalDir * 0.044)
    readonly property real totalDisplayedSeconds: {
        let total = 0
        const apps = root.todayApps
        for (let i = 0; i < apps.length; ++i)
            total += Number(apps[i]?.seconds ?? 0)
        return Math.max(1, total)
    }
    readonly property real maxAppSeconds: {
        let maximum = 1
        const apps = root.todayApps
        for (let i = 0; i < apps.length; ++i)
            maximum = Math.max(maximum, Number(apps[i]?.seconds ?? 0))
        return maximum
    }
    // MouseArea.containsMouse can clear while StyledPopup's real source
    // HoverHandler still reports hovered (owner native trace: #68–71 and
    // #80–82). Both are legitimate views of the same corner anchor.
    // Keep the notification's lifetime lease aligned with the already-active
    // source hover rather than expiring its bridge grace beneath the pointer.
    readonly property bool _anchorHovered: Boolean(root.anchorItem
        && ((root.anchorItem.containsMouse ?? false)
            || (root._anchorHover?.hovered ?? false)))
    readonly property bool hoverLeaseRequested:
        root.hoverAllowed
        && !root.explicitForThisOutput
        && root.presentationActive
        && (root._anchorHovered
            || root.popupHovered
            || root.entryBridgeHeld
            || (contentLoader.item?.dragActive ?? false))

    hoverTarget: root.anchorItem
    barAutoHideHoldEnabled: false
    // ScreenCorners owns this anchor in a corner layer surface (moduleAnchorMode=false)
    // and passes cornerTangentEdge from the nearest corner of the placement.
    tangentEdgeOverride: root.moduleAnchorMode ? "" : root.cornerTangentEdge
    attachmentEdgeOverride: root.cornerAttachmentEdge
    attachmentThicknessOverride: root.cornerAttachmentThickness
    hoverActivates: root.hoverAllowed && root.hoverSessionArmed
    alternativeVisibleCondition: root.explicitForThisOutput
        || root.entryBridgeHeld
        || root.exitGraceHeld
        || root.keyboardInteraction
        || (contentLoader.item?.dragActive ?? false)
    fifoAutoClosable: root.hoverAllowed && !root.explicitForThisOutput
        && !root.keyboardInteraction && !(contentLoader.item?.dragActive ?? false)
    keyboardFocus: root.keyboardAllowed && (root.explicitForThisOutput || root.keyboardInteraction)
    closeOnOutsideClick: root.explicitForThisOutput || root.keyboardInteraction
    popupBackgroundMargin: 0
    property bool _destroyed: false
    property bool _switchingTabByKeyboard: false

    function selectTabByKeyboard(index: int): void {
        const clamped = Math.max(0, Math.min(1, Number(index) || 0))
        if (root.selectedTab === clamped)
            return
        root._switchingTabByKeyboard = true
        root.selectedTab = clamped
        root._switchingTabByKeyboard = false
    }

    function enterKeyboardMode(): void {
        if (!root.presentationActive || !root.keyboardAllowed)
            return
        if (!GlobalStates.openNotificationCenter(root.outputName))
            return
        root.keyboardInteraction = true
        Qt.callLater(() => {
            if (typeof root === "undefined" || !root || root._destroyed)
                return
            if (contentLoader.item)
                contentLoader.item.focusSearch()
        })
    }

    function _refreshActivityRange(): void {
        if (root.presentationActive && root.selectedTab === 1 && root.activityRangeDays > 1)
            ScreenTime.requestDays(root.activityRangeDays)
    }

    onSelectedTabChanged: {
        if (root.selectedTab === 1 && root.keyboardInteraction && !root._switchingTabByKeyboard)
            root.keyboardInteraction = false
        if (root.selectedTab !== 1) {
            root.activityHoveredSlot = -1
            root.activityPinnedSlot = -1
        } else {
            root._refreshActivityRange()
            root._screenTimeRevision++
        }
    }
    onKeyboardAllowedChanged: {
        if (root.keyboardAllowed || !root.keyboardInteraction)
            return
        root.keyboardInteraction = false
        if (contentLoader.item)
            contentLoader.item.clearSearchFocus()
    }

    // StyledPopup's default property accepts only QQuickItem. Keep the
    // non-visual ScreenTime observer on an explicit QObject property so type
    // construction never tries to route Connections into popup content.
    property QtObject _screenTimeConnections: Connections {
        target: ScreenTime
        enabled: root.presentationActive && root.selectedTab === 1

        function onDataChanged(): void {
            root._screenTimeRevision++
        }

        function onReadyChanged(): void {
            root._screenTimeRevision++
        }

        function onEnabledChanged(): void {
            root._screenTimeRevision++
        }

        function onRangeLoaded(days, data): void {
            if (days === root.activityRangeDays)
                root._screenTimeRevision++
        }
    }

    onActivityRangeDaysChanged: {
        root.activityHoveredSlot = -1
        root.activityPinnedSlot = -1
        root._refreshActivityRange()
        root._screenTimeRevision++
    }

    function isCurrentApp(app): bool {
        const current = String(ScreenTime.currentAppId ?? "").toLowerCase()
        const original = String(app?.originalId ?? "").toLowerCase()
        const id = String(app?.id ?? "").toLowerCase()
        return current.length > 0
            && (current === original || current === id)
    }

    function dismissAndDisarm(): void {
        entryBridgeTimer.stop()
        exitGraceTimer.stop()
        root.entryBridgeHeld = false
        root.exitGraceHeld = false
        root.keyboardInteraction = false
        // Disarm only while the pointer is still on the anchor; external
        // eviction/dismissal while the pointer is elsewhere must never strand
        // hoverSessionArmed at false.
        root.hoverSessionArmed = !root._anchorHovered
        if (contentLoader.item)
            contentLoader.item.clearSearchFocus()
        GlobalStates.setNotificationCenterHoverOutput(root.outputName, false)
        GlobalStates.closeNotificationCenter()
    }

    function rearmHoverIfIdle(): void {
        if (!root.presentationActive && !root._anchorHovered)
            root.hoverSessionArmed = true
    }

    onRequestClose: root.dismissAndDisarm()

    on_AnchorHoveredChanged: {
        if (!root._anchorHovered && !root.presentationActive)
            root.hoverSessionArmed = true
    }

    onPopupHoveredChanged: {
        if (root.popupHovered && root.entryBridgeHeld) {
            entryBridgeTimer.stop()
            root.entryBridgeHeld = false
        }
    }

    onHoverAllowedChanged: {
        if (!hoverAllowed && !explicitForThisOutput) {
            entryBridgeTimer.stop()
            exitGraceTimer.stop()
            entryBridgeHeld = false
            exitGraceHeld = false
        }
        if (hoverAllowed && !root.presentationActive && !root._anchorHovered)
            root.hoverSessionArmed = true
    }

    onHoverLeaseRequestedChanged: {
        if (root.hoverLeaseRequested) {
            exitGraceTimer.stop()
            root.exitGraceHeld = false
            GlobalStates.setNotificationCenterHoverOutput(root.outputName, true)
            return
        }

        if (root.hoverAllowed && root.presentationActive && !root.explicitForThisOutput) {
            root.exitGraceHeld = true
            exitGraceTimer.restart()
            return
        }

        GlobalStates.setNotificationCenterHoverOutput(root.outputName, false)
    }

    onPresentationActiveChanged: {
        if (presentationActive) {
            root._refreshActivityRange()
            Qt.callLater(() => {
                if (typeof root === "undefined" || !root || root._destroyed)
                    return
                if (root.presentationActive && !root.explicitForThisOutput) {
                    root.entryBridgeHeld = true
                    entryBridgeTimer.restart()
                }
            })
            return
        }

        root.activityHoveredSlot = -1
        root.activityPinnedSlot = -1
        entryBridgeTimer.stop()
        exitGraceTimer.stop()
        root.entryBridgeHeld = false
        root.exitGraceHeld = false
        root.keyboardInteraction = false
        if (contentLoader.item)
            contentLoader.item.clearSearchFocus()
        GlobalStates.setNotificationCenterHoverOutput(root.outputName, false)
        if (!root._anchorHovered)
            root.hoverSessionArmed = true
    }

    Component.onDestruction: {
        root._destroyed = true
        entryBridgeTimer.stop()
        exitGraceTimer.stop()
        GlobalStates.setNotificationCenterHoverOutput(root.outputName, false)
    }

    property QtObject _entryBridgeTimer: Timer {
        id: entryBridgeTimer
        // Use the public transfer-grace setting for both directions. A separate
        // hard-coded entry delay made Settings only partially authoritative.
        interval: Math.max(0,
            Config.options?.notificationCenter?.closeGraceMs ?? 280)
        repeat: false
        onTriggered: root.entryBridgeHeld = false
    }

    property QtObject _exitGraceTimer: Timer {
        id: exitGraceTimer
        interval: Math.max(0,
            Config.options?.notificationCenter?.closeGraceMs ?? 280)
        repeat: false
        onTriggered: {
            if (root.hoverLeaseRequested)
                return
            root.exitGraceHeld = false
            GlobalStates.setNotificationCenterHoverOutput(root.outputName, false)
        }
    }

    Item {
        id: contentRoot

        function _isEditableTextInput(item): bool {
            if (!item || item.readOnly === true)
                return false
            return item.cursorPosition !== undefined && typeof item.select === "function"
        }

        function _scrollActiveTab(deltaY: real): void {
            if (root.selectedTab === 1) {
                if (activityAppsFlickable.visible) {
                    const maxY = Math.max(0, activityAppsFlickable.contentHeight - activityAppsFlickable.height)
                    activityAppsFlickable.contentY = Math.max(0, Math.min(maxY, activityAppsFlickable.contentY + deltaY))
                }
            } else {
                const lv = contentLoader.item
                if (lv && typeof lv.scrollBy === "function")
                    lv.scrollBy(deltaY)
            }
        }

        Keys.onPressed: event => {
            if (!root.presentationActive || !root.keyboardAllowed || Boolean(root._liquidController?.activeDialog)) {
                event.accepted = false
                return
            }
            const modMask = event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)
            if (modMask === Qt.AltModifier) {
                if (event.key === Qt.Key_H) {
                    root.selectTabByKeyboard(0)
                    event.accepted = true
                    return
                }
                if (event.key === Qt.Key_L) {
                    root.selectTabByKeyboard(1)
                    event.accepted = true
                    return
                }
            }
            if (modMask === 0 && !contentRoot._isEditableTextInput(contentRoot.Window?.activeFocusItem)) {
                if (event.key === Qt.Key_H) {
                    root.selectTabByKeyboard(0)
                    event.accepted = true
                    return
                }
                if (event.key === Qt.Key_L) {
                    root.selectTabByKeyboard(1)
                    event.accepted = true
                    return
                }
                if (event.key === Qt.Key_J) {
                    contentRoot._scrollActiveTab(140)
                    event.accepted = true
                    return
                }
                if (event.key === Qt.Key_K) {
                    contentRoot._scrollActiveTab(-140)
                    event.accepted = true
                    return
                }
            }
            event.accepted = false
        }

        Shortcut {
            sequences: [StandardKey.Cancel]
            context: Qt.WindowShortcut
            enabled: root.presentationActive
                && (root.explicitForThisOutput || root.keyboardInteraction)
                && !Boolean(root._liquidController?.activeDialog)
            onActivated: root.dismissAndDisarm()
        }

        Shortcut {
            sequence: "Ctrl+1"
            context: Qt.WindowShortcut
            enabled: root.presentationActive
                && root.keyboardAllowed
                && (root.explicitForThisOutput || root.keyboardInteraction)
            onActivated: root.selectTabByKeyboard(0)
        }

        Shortcut {
            sequence: "Ctrl+2"
            context: Qt.WindowShortcut
            enabled: root.presentationActive
                && root.keyboardAllowed
                && (root.explicitForThisOutput || root.keyboardInteraction)
            onActivated: root.selectTabByKeyboard(1)
        }

        Shortcut {
            sequence: "Alt+D"
            context: Qt.WindowShortcut
            enabled: root.presentationActive
                && root.keyboardAllowed
                && (root.explicitForThisOutput || root.keyboardInteraction)
            onActivated: Notifications.toggleSilent()
        }

        implicitWidth: Math.max(1,
            root.requestedPopupWidth - root._contentPadding * 2)
        implicitHeight: Math.max(1,
            root.requestedPopupHeight - root._contentPadding * 2)
        width: parent ? parent.width : implicitWidth
        height: parent ? parent.height : implicitHeight

        ColumnLayout {
            anchors.fill: parent
            spacing: root._activityTall ? 8 : 6

            PillTabBar {
                id: notificationTabs
                objectName: "notificationCenterMainTabs"
                Layout.fillWidth: false
                Layout.alignment: Qt.AlignHCenter
                Layout.preferredWidth: Math.min(360,
                    Math.min(Math.max(180, contentRoot.width - 8),
                        Math.max(284, Math.round(contentRoot.width * 0.76))))
                currentIndex: root.selectedTab
                pillHeight: 30
                tabs: [
                    {
                        icon: "notifications",
                        label: Translation.tr("Notifications"),
                        count: Notifications.list.length
                    },
                    {
                        icon: "monitoring",
                        label: Translation.tr("Activity")
                    }
                ]
                onTabSelected: index => root.selectedTab = index
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Loader {
                    id: contentLoader
                    anchors.fill: parent
                    active: root.presentationActive && root.selectedTab === 0
                    sourceComponent: NotificationCenterContent {
                        popupPresentation: true
                        onSearchFocusRequested: root.enterKeyboardMode()
                        onExternalNavigationRequested: root.dismissAndDisarm()
                    }
                }

                ColumnLayout {
                    id: activityPane
                    objectName: "notificationCenterActivityPane"
                    anchors.fill: parent
                    visible: root.selectedTab === 1
                    spacing: root._activityShort ? 5 : 8

                    // 1. Modern Hero KPI Summary Row (Today/Range Active + Uptime + Active App/Apps)
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: root._statCardHeight
                        Layout.maximumHeight: root._statCardHeight
                        spacing: root._activityNarrow ? 6 : 8

                        Repeater {
                            model: {
                                const items = [
                                    {
                                        icon: "schedule",
                                        label: root.activityRangeDays > 1
                                            ? Translation.tr("7-day total")
                                            : Translation.tr("Active today"),
                                        value: ScreenTime.formatDuration(
                                            Number(root.activeRangeUsage?.totalSeconds ?? 0)),
                                        accent: true
                                    },
                                    {
                                        icon: "avg_pace",
                                        label: Translation.tr("Uptime"),
                                        value: DateTime.uptime || "--",
                                        accent: false
                                    }
                                ]
                                if (root._activityWide) {
                                    items.push({
                                        icon: "apps",
                                        label: Translation.tr("Tracked apps"),
                                        value: String(root.todayApps.length),
                                        accent: false
                                    })
                                }
                                return items
                            }

                            delegate: Rectangle {
                                required property var modelData
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.minimumWidth: 0
                                radius: 13
                                color: Appearance.colors.colLayer1Base

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: root._activityNarrow ? 8 : (root._activityWide ? 12 : 10)
                                    anchors.rightMargin: root._activityNarrow ? 8 : (root._activityWide ? 12 : 10)
                                    spacing: root._activityNarrow ? 6 : 9

                                    Rectangle {
                                        Layout.preferredWidth: root._activityShort ? 26 : (root._activityNarrow ? 28 : 32)
                                        Layout.preferredHeight: Layout.preferredWidth
                                        Layout.alignment: Qt.AlignVCenter
                                        radius: width / 2
                                        color: modelData.accent
                                            ? Appearance.colors.colSecondaryContainer
                                            : root._activitySubLayer

                                        MaterialSymbol {
                                            anchors.centerIn: parent
                                            text: modelData.icon
                                            iconSize: root._activityShort ? 14 : 16
                                            color: modelData.accent
                                                ? Appearance.colors.colPrimary
                                                : Appearance.colors.colOnLayer1
                                        }
                                    }

                                    ColumnLayout {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        Layout.alignment: Qt.AlignVCenter
                                        spacing: 0

                                        StyledText {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            text: modelData.label
                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                            color: Appearance.colors.colSubtext
                                            elide: Text.ElideRight
                                            maximumLineCount: 1
                                        }

                                        StyledText {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 0
                                            text: modelData.value
                                            font.pixelSize: root._activityShort
                                                ? Appearance.font.pixelSize.smaller
                                                : (root._activityWide
                                                    ? Appearance.font.pixelSize.normal
                                                    : Appearance.font.pixelSize.small)
                                            font.weight: Font.DemiBold
                                            font.family: Appearance.font.family.numbers
                                            color: Appearance.colors.colOnLayer1
                                            elide: Text.ElideRight
                                            maximumLineCount: 1
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 2. Interactive Activity Graph Card (24h hourly curve / 7-day bar-spline)
                    Rectangle {
                        id: activityGraphCard
                        objectName: "notificationCenterActivityGraphCard"
                        visible: root._graphCardHeight > 0
                        Layout.fillWidth: true
                        Layout.preferredHeight: root._graphCardHeight
                        Layout.maximumHeight: root._graphCardHeight
                        radius: 14
                        color: Appearance.colors.colLayer1Base
                        clip: true

                        ColumnLayout {
                            anchors.fill: parent
                            anchors.leftMargin: root._activityNarrow ? 9 : 12
                            anchors.rightMargin: root._activityNarrow ? 9 : 12
                            anchors.topMargin: root._activityShort ? 6 : 9
                            anchors.bottomMargin: root._activityShort ? 5 : 8
                            spacing: root._activityShort ? 3 : 6

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 5

                                    Rectangle {
                                        Layout.preferredWidth: 7
                                        Layout.preferredHeight: 7
                                        radius: 3.5
                                        color: Appearance.colors.colPrimary
                                        opacity: ScreenTime.enabled ? 0.95 : 0.4
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: root.activityGraphInspectionText
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: root.activityActiveSlot >= 0 ? Font.DemiBold : Font.Medium
                                        font.family: Appearance.font.family.numbers
                                        color: root.activityActiveSlot >= 0
                                            ? Appearance.colors.colOnLayer1
                                            : Appearance.colors.colSubtext
                                        elide: Text.ElideRight
                                        maximumLineCount: 1
                                    }
                                }

                                // Compact 24h / 7d segmented pill
                                Rectangle {
                                    id: rangeTogglePill
                                    objectName: "activityGraphRangeToggle"
                                    Layout.preferredHeight: root._activityShort ? 20 : 22
                                    Layout.preferredWidth: rangeToggleRow.implicitWidth + 4
                                    radius: height / 2
                                    color: root._activitySubLayer

                                    Row {
                                        id: rangeToggleRow
                                        anchors.centerIn: parent
                                        spacing: 2

                                        Repeater {
                                            model: [
                                                { days: 1, label: "24h" },
                                                { days: 7, label: "7d" }
                                            ]

                                            delegate: RippleButton {
                                                required property var modelData
                                                readonly property bool selected: root.activityRangeDays === modelData.days
                                                objectName: "activityRangeBtn_" + modelData.days + "d"
                                                toggled: selected
                                                implicitWidth: Math.max(30, rangeLbl.implicitWidth + 12)
                                                implicitHeight: rangeTogglePill.height - 4
                                                buttonRadius: implicitHeight / 2
                                                colBackground: "transparent"
                                                colBackgroundHover: root._activityTrackLayer
                                                colBackgroundToggled: Appearance.colors.colPrimaryContainer
                                                colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                                                onClicked: root.activityRangeDays = modelData.days

                                                contentItem: StyledText {
                                                    id: rangeLbl
                                                    anchors.centerIn: parent
                                                    horizontalAlignment: Text.AlignHCenter
                                                    verticalAlignment: Text.AlignVCenter
                                                    text: modelData.label
                                                    font.pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                                                    font.weight: selected ? Font.DemiBold : Font.Medium
                                                    font.family: Appearance.font.family.numbers
                                                    color: selected
                                                        ? Appearance.colors.colOnPrimaryContainer
                                                        : Appearance.colors.colSubtext
                                                }
                                            }
                                        }
                                    }
                                }
                            }

                            Item {
                                id: graphViewport
                                Layout.fillWidth: true
                                Layout.fillHeight: true
                                Layout.minimumHeight: 20

                                Canvas {
                                    id: activityGraphCanvas
                                    objectName: "activityUsageGraphCanvas"
                                    anchors.fill: parent
                                    renderTarget: Canvas.Image

                                    readonly property var pts: root.activityGraphPoints
                                    readonly property int activeSlot: root.activityActiveSlot
                                    readonly property color colAccent: Appearance.colors.colPrimary
                                    readonly property color colTrack: root._activityTrackLayer
                                    readonly property color colMuted: Appearance.colors.colSubtext
                                    readonly property color colInk: Appearance.colors.colOnLayer1

                                    function schedulePaint(): void {
                                        if (root.presentationActive && root.selectedTab === 1 && width > 8 && height > 8)
                                            requestPaint()
                                    }

                                    onPtsChanged: schedulePaint()
                                    onActiveSlotChanged: schedulePaint()
                                    onColAccentChanged: schedulePaint()
                                    onColTrackChanged: schedulePaint()
                                    onColMutedChanged: schedulePaint()
                                    onWidthChanged: schedulePaint()
                                    onHeightChanged: schedulePaint()
                                    onVisibleChanged: if (visible) schedulePaint()

                                    onPaint: {
                                        const ctx = getContext("2d")
                                        ctx.clearRect(0, 0, width, height)
                                        const data = activityGraphCanvas.pts
                                        if (!Array.isArray(data) || data.length === 0 || width < 16 || height < 16)
                                            return

                                        const n = data.length
                                        let maxVal = 0
                                        for (let i = 0; i < n; ++i)
                                            maxVal = Math.max(maxVal, Number(data[i]?.seconds ?? 0))

                                        const showLabels = height >= 54
                                        const showYMaxLabel = maxVal > 0 && height >= 46
                                        const padL = 4
                                        const padR = 4
                                        const padT = showYMaxLabel ? 16 : 6
                                        const padB = showLabels ? 15 : 4
                                        const plotW = Math.max(10, width - padL - padR)
                                        const plotH = Math.max(10, height - padT - padB)
                                        const scaleMax = Math.max(60, maxVal * 1.06)

                                        // Subtle horizontal guide lines (50% and baseline) + Y peak label
                                        ctx.save()
                                        ctx.strokeStyle = Qt.rgba(colMuted.r, colMuted.g, colMuted.b, 0.14)
                                        ctx.lineWidth = 1
                                        ctx.setLineDash([3, 3])
                                        const midY = Math.round(padT + plotH * 0.5) + 0.5
                                        ctx.beginPath()
                                        ctx.moveTo(padL, midY)
                                        ctx.lineTo(padL + plotW, midY)
                                        ctx.stroke()
                                        ctx.setLineDash([])
                                        ctx.strokeStyle = Qt.rgba(colMuted.r, colMuted.g, colMuted.b, 0.20)
                                        const baseY = Math.round(padT + plotH) + 0.5
                                        ctx.beginPath()
                                        ctx.moveTo(padL, baseY)
                                        ctx.lineTo(padL + plotW, baseY)
                                        ctx.stroke()
                                        if (showYMaxLabel) {
                                            ctx.font = "500 9px sans-serif"
                                            ctx.fillStyle = Qt.rgba(colMuted.r, colMuted.g, colMuted.b, 0.68)
                                            ctx.textAlign = "right"
                                            ctx.textBaseline = "top"
                                            ctx.fillText(ScreenTime.formatDuration(Math.round(maxVal)), padL + plotW, 0)
                                        }
                                        ctx.restore()

                                        const stepX = plotW / n
                                        const coords = []
                                        for (let i = 0; i < n; ++i) {
                                            const sec = Math.max(0, Number(data[i]?.seconds ?? 0))
                                            const ratio = maxVal > 0 ? Math.min(1, sec / scaleMax) : 0
                                            const cx = padL + (i + 0.5) * stepX
                                            const cy = padT + plotH - ratio * plotH
                                            coords.push({ x: cx, y: cy, sec: sec, ratio: ratio, raw: data[i] })
                                        }

                                        // 1. Soft vertical rounded bars
                                        const barW = Math.max(2.5, Math.min(n > 10 ? 10 : 28, stepX * (n > 10 ? 0.52 : 0.44)))
                                        for (let i = 0; i < n; ++i) {
                                            const c = coords[i]
                                            const isFocus = i === activityGraphCanvas.activeSlot
                                            const isCur = Boolean(c.raw?.isCurrent || c.raw?.isToday)
                                            const bh = c.sec > 0 ? Math.max(3, (padT + plotH) - c.y) : 2
                                            const bx = c.x - barW * 0.5
                                            const by = (padT + plotH) - bh
                                            const br = Math.min(barW * 0.5, bh * 0.5, 4)

                                            ctx.beginPath()
                                            ctx.roundedRect(bx, by, barW, bh, br, br)
                                            if (c.sec <= 0) {
                                                ctx.fillStyle = isFocus
                                                    ? Qt.rgba(colAccent.r, colAccent.g, colAccent.b, 0.25)
                                                    : Qt.rgba(colMuted.r, colMuted.g, colMuted.b, 0.12)
                                            } else if (isFocus) {
                                                ctx.fillStyle = Qt.rgba(colAccent.r, colAccent.g, colAccent.b, 0.92)
                                            } else if (isCur) {
                                                ctx.fillStyle = Qt.rgba(colAccent.r, colAccent.g, colAccent.b, 0.62)
                                            } else {
                                                ctx.fillStyle = Qt.rgba(colAccent.r, colAccent.g, colAccent.b, 0.30)
                                            }
                                            ctx.fill()
                                        }

                                        // 2. Monotone cubic Hermite spline (passes cleanly through every point without overshoot)
                                        if (maxVal > 0 && n >= 2) {
                                            const slopes = []
                                            const dxs = []
                                            for (let i = 0; i < n - 1; ++i) {
                                                const dx = Math.max(1e-3, coords[i + 1].x - coords[i].x)
                                                dxs.push(dx)
                                                slopes.push((coords[i + 1].y - coords[i].y) / dx)
                                            }
                                            const tangents = new Array(n).fill(0)
                                            tangents[0] = slopes[0]
                                            tangents[n - 1] = slopes[n - 2]
                                            for (let i = 1; i < n - 1; ++i) {
                                                if (slopes[i - 1] * slopes[i] <= 0) {
                                                    tangents[i] = 0
                                                } else {
                                                    tangents[i] = (slopes[i - 1] + slopes[i]) * 0.5
                                                }
                                            }
                                            for (let i = 0; i < n - 1; ++i) {
                                                if (Math.abs(slopes[i]) < 1e-6) {
                                                    tangents[i] = 0
                                                    tangents[i + 1] = 0
                                                } else {
                                                    const a = tangents[i] / slopes[i]
                                                    const b = tangents[i + 1] / slopes[i]
                                                    const h = Math.hypot(a, b)
                                                    if (h > 3) {
                                                        const t = 3 / h
                                                        tangents[i] = t * a * slopes[i]
                                                        tangents[i + 1] = t * b * slopes[i]
                                                    }
                                                }
                                            }

                                            function traceSpline(ctx2d) {
                                                ctx2d.moveTo(coords[0].x, coords[0].y)
                                                for (let i = 0; i < n - 1; ++i) {
                                                    const p0 = coords[i]
                                                    const p1 = coords[i + 1]
                                                    const dx3 = dxs[i] / 3
                                                    const cp1y = Math.max(padT, Math.min(padT + plotH, p0.y + tangents[i] * dx3))
                                                    const cp2y = Math.max(padT, Math.min(padT + plotH, p1.y - tangents[i + 1] * dx3))
                                                    ctx2d.bezierCurveTo(p0.x + dx3, cp1y, p1.x - dx3, cp2y, p1.x, p1.y)
                                                }
                                            }

                                            ctx.save()
                                            ctx.beginPath()
                                            ctx.moveTo(coords[0].x, padT + plotH)
                                            ctx.lineTo(coords[0].x, coords[0].y)
                                            for (let i = 0; i < n - 1; ++i) {
                                                const p0 = coords[i]
                                                const p1 = coords[i + 1]
                                                const dx3 = dxs[i] / 3
                                                const cp1y = Math.max(padT, Math.min(padT + plotH, p0.y + tangents[i] * dx3))
                                                const cp2y = Math.max(padT, Math.min(padT + plotH, p1.y - tangents[i + 1] * dx3))
                                                ctx.bezierCurveTo(p0.x + dx3, cp1y, p1.x - dx3, cp2y, p1.x, p1.y)
                                            }
                                            ctx.lineTo(coords[n - 1].x, padT + plotH)
                                            ctx.closePath()
                                            const grad = ctx.createLinearGradient(0, padT, 0, padT + plotH)
                                            grad.addColorStop(0.0, Qt.rgba(colAccent.r, colAccent.g, colAccent.b, 0.26))
                                            grad.addColorStop(1.0, Qt.rgba(colAccent.r, colAccent.g, colAccent.b, 0.01))
                                            ctx.fillStyle = grad
                                            ctx.fill()

                                            ctx.beginPath()
                                            traceSpline(ctx)
                                            ctx.strokeStyle = Qt.rgba(colAccent.r, colAccent.g, colAccent.b, 0.90)
                                            ctx.lineWidth = 1.8
                                            ctx.lineCap = "round"
                                            ctx.lineJoin = "round"
                                            ctx.stroke()
                                            ctx.restore()
                                        }

                                        // 3. Highlight vertical guide + dot on hovered/pinned or current active slot
                                        const focusIdx = activityGraphCanvas.activeSlot >= 0
                                            ? activityGraphCanvas.activeSlot
                                            : coords.findIndex(c => Boolean(c.raw?.isCurrent || c.raw?.isToday) && c.sec > 0)
                                        if (focusIdx >= 0 && focusIdx < n) {
                                            const fc = coords[focusIdx]
                                            ctx.save()
                                            ctx.strokeStyle = Qt.rgba(colAccent.r, colAccent.g, colAccent.b, 0.26)
                                            ctx.lineWidth = 1
                                            const gx = Math.round(fc.x) + 0.5
                                            ctx.beginPath()
                                            ctx.moveTo(gx, padT)
                                            ctx.lineTo(gx, baseY)
                                            ctx.stroke()
                                            ctx.beginPath()
                                            ctx.arc(fc.x, fc.y, 4.6, 0, Math.PI * 2)
                                            ctx.fillStyle = Qt.rgba(colAccent.r, colAccent.g, colAccent.b, 0.24)
                                            ctx.fill()
                                            ctx.beginPath()
                                            ctx.arc(fc.x, fc.y, 2.6, 0, Math.PI * 2)
                                            ctx.fillStyle = Qt.rgba(colAccent.r, colAccent.g, colAccent.b, 1.0)
                                            ctx.fill()
                                            ctx.restore()
                                        }

                                        // 4. Crisp axis labels
                                        if (showLabels) {
                                            ctx.save()
                                            ctx.font = "500 9px sans-serif"
                                            ctx.fillStyle = Qt.rgba(colMuted.r, colMuted.g, colMuted.b, 0.85)
                                            ctx.textAlign = "center"
                                            ctx.textBaseline = "bottom"
                                            for (let i = 0; i < n; ++i) {
                                                const lbl = root.activityRangeDays > 1
                                                    ? String(data[i]?.label ?? "")
                                                    : String(data[i]?.shortLabel ?? "")
                                                if (!lbl) continue
                                                const lx = Math.max(10, Math.min(width - 10, coords[i].x))
                                                ctx.fillText(lbl, lx, height - 1)
                                            }
                                            ctx.restore()
                                        }
                                    }
                                }

                                MouseArea {
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    acceptedButtons: Qt.LeftButton
                                    cursorShape: Qt.PointingHandCursor
                                    onPositionChanged: mouse => {
                                        const n = root.activityGraphPoints.length
                                        if (n <= 0 || width <= 8) return
                                        const idx = Math.max(0, Math.min(n - 1, Math.floor(((mouse.x - 4) / Math.max(1, width - 8)) * n)))
                                        if (root.activityHoveredSlot !== idx)
                                            root.activityHoveredSlot = idx
                                    }
                                    onClicked: mouse => {
                                        const n = root.activityGraphPoints.length
                                        if (n <= 0 || width <= 8) return
                                        const idx = Math.max(0, Math.min(n - 1, Math.floor(((mouse.x - 4) / Math.max(1, width - 8)) * n)))
                                        if (root.activityPinnedSlot === idx) {
                                            root.activityPinnedSlot = -1
                                            root.activityHoveredSlot = -1
                                        } else {
                                            root.activityPinnedSlot = idx
                                        }
                                    }
                                    onExited: root.activityHoveredSlot = -1
                                }
                            }
                        }
                    }

                    // 3. App Usage Header + Scrollable Ranked List
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 18
                        Layout.maximumHeight: 18
                        spacing: 6

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: root.activityRangeDays > 1
                                ? Translation.tr("Top apps · 7 days")
                                : Translation.tr("Top apps · Today")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.Medium
                            color: Appearance.colors.colSubtext
                            elide: Text.ElideRight
                        }

                        StyledText {
                            visible: root.todayApps.length > 0
                            text: String(root.todayApps.length) + " " + Translation.tr("apps")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.family: Appearance.font.family.numbers
                            color: Appearance.colors.colSubtext
                        }
                    }

                    Flickable {
                        id: activityAppsFlickable
                        visible: root.todayApps.length > 0
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: 0
                        clip: true
                        contentWidth: width
                        contentHeight: activityAppsColumn.implicitHeight
                        boundsBehavior: Flickable.StopAtBounds

                        ColumnLayout {
                            id: activityAppsColumn
                            width: activityAppsFlickable.width
                            spacing: root._appRowSpacing

                            Repeater {
                                model: root.todayApps

                                delegate: Rectangle {
                                    id: usageRow
                                    required property var modelData
                                    required property int index

                                    Layout.fillWidth: true
                                    Layout.preferredHeight: root._appRowHeight
                                    Layout.maximumHeight: root._appRowHeight
                                    radius: 12
                                    clip: true

                                    readonly property bool active: root.isCurrentApp(modelData)
                                    readonly property real usageFraction: Math.max(0, Math.min(1,
                                        Number(modelData?.seconds ?? 0) / root.maxAppSeconds))
                                    readonly property int sharePct: Math.max(1, Math.round(
                                        (Number(modelData?.seconds ?? 0) / root.totalDisplayedSeconds) * 100))

                                    color: active
                                        ? Appearance.colors.colSecondaryContainer
                                        : Appearance.colors.colLayer1Base

                                    RowLayout {
                                        anchors.fill: parent
                                        anchors.leftMargin: root._activityNarrow ? 8 : 10
                                        anchors.rightMargin: root._activityNarrow ? 8 : 10
                                        spacing: root._activityNarrow ? 6 : 8

                                        SmartAppIcon {
                                            Layout.preferredWidth: 20
                                            Layout.preferredHeight: 20
                                            iconSize: 20
                                            icon: AppSearch.guessIcon(
                                                String(usageRow.modelData?.name ?? "").toLowerCase()
                                                || String(usageRow.modelData?.originalId
                                                    ?? usageRow.modelData?.id
                                                    ?? ""))
                                        }

                                        StyledText {
                                            Layout.preferredWidth: root._appNameWidth
                                            Layout.minimumWidth: 48
                                            Layout.maximumWidth: root._appNameWidth
                                            Layout.alignment: Qt.AlignVCenter
                                            text: usageRow.modelData?.name || usageRow.modelData?.id || ""
                                            font.pixelSize: root._activityWide
                                                ? Appearance.font.pixelSize.smaller
                                                : Appearance.font.pixelSize.smallest
                                            font.weight: usageRow.active ? Font.DemiBold : Font.Medium
                                            color: usageRow.active
                                                ? Appearance.colors.colOnSecondaryContainer
                                                : Appearance.colors.colOnLayer1
                                            elide: Text.ElideRight
                                            maximumLineCount: 1
                                        }

                                        Item {
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 20
                                            Layout.preferredHeight: root._activityWide ? 6 : 5
                                            Layout.alignment: Qt.AlignVCenter

                                            Rectangle {
                                                anchors.fill: parent
                                                radius: height / 2
                                                color: usageRow.active
                                                    ? ColorUtils.transparentize(
                                                        Appearance.colors.colOnSecondaryContainer, 0.80)
                                                    : root._activityTrackLayer

                                                Rectangle {
                                                    anchors {
                                                        left: parent.left
                                                        top: parent.top
                                                        bottom: parent.bottom
                                                    }
                                                    width: Math.max(height, parent.width * usageRow.usageFraction)
                                                    radius: height / 2
                                                    color: Appearance.colors.colPrimary
                                                    opacity: usageRow.active ? 0.95 : 0.72
                                                }
                                            }
                                        }

                                        StyledText {
                                            visible: !root._activityNarrow
                                            Layout.alignment: Qt.AlignVCenter
                                            text: usageRow.sharePct + "%"
                                            font.pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                                            font.family: Appearance.font.family.numbers
                                            color: usageRow.active
                                                ? Appearance.colors.colOnSecondaryContainer
                                                : Appearance.colors.colSubtext
                                            opacity: 0.78
                                        }

                                        StyledText {
                                            Layout.preferredWidth: root._appDurationWidth
                                            Layout.alignment: Qt.AlignVCenter
                                            text: ScreenTime.formatDuration(Number(usageRow.modelData?.seconds ?? 0))
                                            horizontalAlignment: Text.AlignRight
                                            font.pixelSize: Appearance.font.pixelSize.smallest
                                            font.weight: Font.DemiBold
                                            font.family: Appearance.font.family.numbers
                                            color: usageRow.active
                                                ? Appearance.colors.colOnSecondaryContainer
                                                : Appearance.colors.colOnLayer1
                                        }
                                    }
                                }
                            }
                        }
                    }

                    Item {
                        visible: root.todayApps.length === 0
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        Layout.minimumHeight: 0

                        Row {
                            id: activityEmptyState
                            objectName: "notificationCenterActivityEmpty"
                            anchors.centerIn: parent
                            spacing: 8

                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "monitoring"
                                iconSize: 18
                                color: Appearance.colors.colSubtext
                            }

                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                width: Math.min(implicitWidth, Math.max(80, activityEmptyState.parent.width - 48))
                                text: ScreenTime.enabled
                                    ? Translation.tr("No activity recorded yet")
                                    : Translation.tr("Activity tracking is starting…")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: Appearance.colors.colSubtext
                                wrapMode: Text.WordWrap
                            }
                        }
                    }
                }
            }
        }
    }
}
