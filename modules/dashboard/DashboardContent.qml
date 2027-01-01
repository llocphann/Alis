pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import qs.modules.sidebarRight.events
import "DashboardPagePolicy.js" as PagePolicy
import "DashboardCustomTabPolicy.js" as TabPolicy

Item {
    id: root

    property int screenWidth: 1920
    property int screenHeight: 1080
    property bool embeddedSurface: false
    property bool warmContent: false
    property bool presentationActive: GlobalStates.dashboardOpen || GlobalStates.overviewOpen
    property bool _firstSurfaceReady: false
    property bool _surfaceCompleted: false
    readonly property bool _rawContentReady: {
        if (root.currentPageId === "dashboard")
            return dashboardCanvas.widgetsReady
        const index = root.customTabs.findIndex(tab => tab.id === root.currentPageId)
        return index < 0 || (customPagesRepeater.count > index
            && (customPagesRepeater.itemAt(index)?.pageReady ?? false))
    }
    function _syncFirstSurfaceReady(): void {
        if (root._surfaceCompleted && root._rawContentReady && (root.presentationActive || root.warmContent))
            root._firstSurfaceReady = true
    }
    on_RawContentReadyChanged: root._syncFirstSurfaceReady()
    onWarmContentChanged: if (warmContent) root._syncFirstSurfaceReady()
    readonly property bool contentReady: _firstSurfaceReady || _rawContentReady

    // Silent staggered background tab preloading: first open loads ONLY the
    // default tab; once settled, remaining built-in tabs preload one by one
    // asynchronously with presentationActive=false (zero hidden sampling/focus
    // leases) so subsequent tab switches are instant.
    property string _bgPreloadTabId: ""
    property var _bgPreloadFailed: ({})
    property int _bgPreloadSettleMs: 1800
    property int _bgPreloadStepMs: 240
    readonly property bool _bgPreloadAllowed: Config.ready
        && root._firstSurfaceReady
        && root.presentationActive
        && !root.editMode
        && !root._pendingPageId.length
        && !root.pageSlideInFlight
        && !root._customDialogShown
        && !root._agendaDialogShown
        && (!MemoryPressureService.enabled
            || (MemoryPressureService.currentCommittedAnonMb < 650
                && MemoryPressureService.currentVramRatio < MemoryPressureService.vramRatioThreshold))
    readonly property string _bgPreloadTabStatus: {
        const id = root._bgPreloadTabId
        if (!id.length)
            return ""
        if (id === "dashboard")
            return dashboardCanvas.widgetsReady ? "ready" : "loading"
        return "error"
    }
    function _isBuiltInTabLoaded(id): bool {
        if (id === "dashboard") return root.dashboardVisited && dashboardCanvas.widgetsReady
        return true
    }
    function _nextBgPreloadTab(): string {
        const ids = root.pageIds
        for (let i = 0; i < ids.length; ++i) {
            const id = String(ids[i] ?? "")
            if (!id.length || id === root.currentPageId || id.startsWith("custom-"))
                continue
            if (root._isBuiltInTabLoaded(id) || root._bgPreloadFailed[id])
                continue
            return id
        }
        return ""
    }
    function _cancelBgPreload(resetFailed = false): void {
        _bgPreloadTimer.stop()
        if (root._bgPreloadTabId.length > 0)
            root._bgPreloadTabId = ""
        if (resetFailed)
            root._bgPreloadFailed = ({})
    }
    function _scheduleBgPreload(delayMs): void {
        if (!root._bgPreloadAllowed || root._bgPreloadTabId.length > 0)
            return
        if (root._nextBgPreloadTab().length === 0)
            return
        _bgPreloadTimer.interval = Math.max(16, Number(delayMs) || root._bgPreloadSettleMs)
        _bgPreloadTimer.restart()
    }
    function _startNextBgPreload(): void {
        if (!root._bgPreloadAllowed || root._bgPreloadTabId.length > 0)
            return
        const nextId = root._nextBgPreloadTab()
        if (!nextId.length)
            return
        root._bgPreloadTabId = nextId
        if (root._bgPreloadTabStatus === "ready" || root._bgPreloadTabStatus === "error")
            Qt.callLater(() => root._finishCurrentBgPreload())
    }
    function _finishCurrentBgPreload(): void {
        const id = root._bgPreloadTabId
        if (!id.length)
            return
        const st = root._bgPreloadTabStatus
        if (st !== "ready" && st !== "error")
            return
        if (st === "ready") {
            if (id === "dashboard") root.dashboardVisited = true
            root._touchDashboardTabTimestamp(id)
        } else if (st === "error") {
            const failed = Object.assign({}, root._bgPreloadFailed)
            failed[id] = true
            root._bgPreloadFailed = failed
        }
        root._bgPreloadTabId = ""
        if (root._bgPreloadAllowed)
            root._scheduleBgPreload(root._bgPreloadStepMs)
    }
    on_BgPreloadTabStatusChanged: {
        if (root._bgPreloadTabId.length > 0 && (root._bgPreloadTabStatus === "ready" || root._bgPreloadTabStatus === "error"))
            Qt.callLater(() => root._finishCurrentBgPreload())
    }
    on_BgPreloadAllowedChanged: {
        if (root._bgPreloadAllowed)
            root._scheduleBgPreload(root._bgPreloadSettleMs)
        else
            root._cancelBgPreload(false)
    }
    Timer {
        id: _bgPreloadTimer
        interval: root._bgPreloadSettleMs
        repeat: false
        onTriggered: root._startNextBgPreload()
    }

    readonly property var customTabs: TabPolicy.tabs(Config.options?.dashboard?.customTabs)
    readonly property var _customPageModelMemo: ({signature:"",tabs:[]})
    readonly property var customPageModel: {
        // Config can republish equal tab definitions while saving a layout.
        // Only identity/order belongs to the Repeater; current names remain
        // in customTabs for the header and dialogs. Retain live canvas drafts.
        const signature = JSON.stringify(root.customTabs.map(tab => tab.id))
        const memo = root._customPageModelMemo
        if (memo.signature !== signature) {
            memo.signature = signature
            memo.tabs = root.customTabs
        }
        return memo.tabs
    }
    property var _navigationDraftOrder: null
    readonly property var availablePageIds: TabPolicy.available(root.customTabs)
    readonly property var pageIds: PagePolicy.ordered(
        root._navigationDraftOrder ?? dashboardCanvas.effectivePageOrder,
        root.availablePageIds)
    readonly property string currentPageId: {
        if (!GlobalStates.dashboardSelectionRestored && Config.ready) {
            const configured = String(Config.options?.dashboard?.defaultTabId ?? "").trim()
            if (configured.length > 0 && pageIds.includes(configured))
                return configured
        }
        return pageIds.includes(GlobalStates.dashboardPageId)
            ? GlobalStates.dashboardPageId : pageIds[0]
    }
    readonly property int currentPage: pageIds.indexOf(currentPageId)
    readonly property var canvasController: {
        if (root.currentPageId === "dashboard") return dashboardCanvas
        const index = root.customTabs.findIndex(tab => tab.id === root.currentPageId)
        return index < 0 ? dashboardCanvas
            : (customPagesRepeater.itemAt(index)?.canvasController ?? null)
    }
    property bool editMode: (root.canvasController?.editMode ?? false)
        || root._pendingNewEditId.length > 0
    onEditModeChanged: {
        if (!editMode) {
            Qt.callLater(() => {
                if (!root.editMode)
                    root._navigationDraftOrder = null
            })
        } else if (root.currentPageId !== "dashboard"
                && !root.customTabs.some(tab => tab.id === root.currentPageId)) {
            // Music/Planner use the main canvas for Edit. Show that canvas;
            // a custom tab keeps its own selected, editable canvas instead.
            Qt.callLater(() => {
                if (root.editMode && root.currentPageId !== "dashboard"
                        && !root.customTabs.some(tab => tab.id === root.currentPageId)) {
                    root.selectPage("dashboard")
                }
            })
        }
    }
    Connections {
        target: root.canvasController
        function onEffectivePageOrderChanged(): void {
            // Reorder creates the navigation snapshot to avoid a controller /
            // selected-page binding cycle. Undo and Reset must update it too.
            if (root.editMode && root._navigationDraftOrder !== null)
                root._navigationDraftOrder = Array.from(root.canvasController.effectivePageOrder)
        }
    }
    // Deprecated compatibility property (Local Music is now a standalone Overlay/Window app).
    property var musicBackend: null
    property bool dashboardVisited: currentPageId === "dashboard"
    property string _prevPageId: currentPageId
    function _touchDashboardTabTimestamp(pageId): void {
        void pageId
    }
    function _evictIdleDashboardTabs(forceAllInactive): void {
        if (AbyssRenderPolicy.keepPanelsWarmEffective)
            return
        if (forceAllInactive && root.dashboardVisited && !(root.presentationActive && root.currentPageId === "dashboard"))
            root.dashboardVisited = false
        if (forceAllInactive)
            root._cancelBgPreload(true)
    }
    Timer {
        id: tabIdleEvictTimer
        interval: 30000
        repeat: true
        running: false
        onTriggered: root._evictIdleDashboardTabs(false)
    }
    Connections {
        target: MemoryPressureService
        function onPressureExceeded(): void { root._evictIdleDashboardTabs(true) }
    }
    property string _pendingPageId: ""
    property string _synchronousPageId: ""
    property bool _userPageNavigation: false
    // Keep only outgoing custom canvases alive until the slide finishes.
    // Crossing an unselected tab must not initialize its widgets.
    property var _slideHeldCustomIds: []
    // Persist the last tab after the slide and a short idle interval,
    // not during the frames which move the widget-heavy page strip.
    property string _pageSavePendingId: ""
    function flushPageSelection(): void {
        const id = root._pageSavePendingId
        root._pageSavePendingId = ""
        if (id.length > 0 && Config.ready && root.pageIds.includes(id)
                && Config.options?.dashboard?.lastPageId !== id)
            Config.setNestedValue("dashboard.lastPageId", id)
    }
    readonly property bool pendingPageReady: {
        if (_pendingPageId === "dashboard") return dashboardCanvas.widgetsReady
        const index = root.customTabs.findIndex(tab => tab.id === root._pendingPageId)
        return index >= 0 && customPagesRepeater.count > index
            && (customPagesRepeater.itemAt(index)?.pageReady ?? false)
    }
    // Incubate only the requested page while the current page stays usable.
    // Commit after readiness on another event turn, before the unchanged slide.
    Timer {
        interval: 0
        running: root._pendingPageId.length > 0 && root.pendingPageReady
        onTriggered: root.commitPendingPage()
    }
    property string _pendingNewEditId: ""
    // Loader completion can run inside slideProgress evaluation. Enter edit
    // on the next event turn, after that binding has finished, without holding
    // a callback to a delegate that may already have been removed.
    Timer {
        interval: 0
        running: root._pendingNewEditId.length > 0 && root.presentationActive
            && root.currentPageId === root._pendingNewEditId
            && root.canvasController !== null
        onTriggered: {
            const editor = root.canvasController
            editor?.beginEditMode()
            root._pendingNewEditId = ""
        }
    }
    property bool _sessionWasVisible: false
    property bool _customDialogShown: false
    property string _customDialogMode: ""
    property string _customDialogId: ""
    property string _customDialogName: ""
    property string _customDialogError: ""
    readonly property bool tabNamingActive: root._customDialogShown && root._customDialogMode !== "delete"
    function setCustomTabName(name): void {
        root._customDialogName = String(name ?? "")
        root._customDialogError = ""
    }
    function cancelCustomTabDialog(): void {
        root._customDialogShown = false
    }
    onCurrentPageIdChanged: {
        if (root._prevPageId !== currentPageId) {
            root._touchDashboardTabTimestamp(root._prevPageId)
            root._prevPageId = currentPageId
        }
        root._touchDashboardTabTimestamp(currentPageId)
        if (_pendingPageId.length && _pendingPageId !== currentPageId)
            _pendingPageId = ""
        if (_pendingNewEditId.length && currentPageId !== _pendingNewEditId)
            _pendingNewEditId = ""
        if (currentPageId === "dashboard") dashboardVisited = true
        root._cancelBgPreload(false)
        if (root._bgPreloadAllowed)
            root._scheduleBgPreload(root._bgPreloadSettleMs)
    }

    readonly property bool navigationAllowed: root.presentationActive && pageIds.length > 1
        && !root.editMode && !root._agendaDialogShown && !root._customDialogShown
    readonly property bool pageSlideInFlight: Math.abs(pages.pagePosition - root.currentPage) > 0.01
    property bool _skipSyncOnLegacyPageChange: false
    property var _pageWheelState: PagePolicy.idle()
    function resetPageWheel(): void {
        pageWheelIdle.stop()
        _pageWheelState = PagePolicy.idle()
    }
    function selectPage(id): void {
        if (!pageIds.includes(id)) return
        // Restoration, inactivity and edit flows keep their synchronous API.
        // Switching this flag only affects the explicitly selected Loader.
        root._synchronousPageId = id
        const previousId = root.currentPageId
        if (previousId !== id && previousId.startsWith("custom-")
                && !root._slideHeldCustomIds.includes(previousId))
            root._slideHeldCustomIds = root._slideHeldCustomIds.concat([previousId])
        root._skipSyncOnLegacyPageChange = true
        try {
            GlobalStates.dashboardPageId = id
            const legacy = PagePolicy.defaultOrder.indexOf(id)
            if (legacy >= 0 && GlobalStates.dashboardPage !== legacy)
                GlobalStates.dashboardPage = legacy
        } finally {
            root._skipSyncOnLegacyPageChange = false
        }
        root._pendingPageId = ""
    }
    function selectPageAsync(id): void {
        if (!pageIds.includes(id)) return
        root._synchronousPageId = ""
        const previousId = root.currentPageId
        if (previousId !== id && previousId.startsWith("custom-")
                && !root._slideHeldCustomIds.includes(previousId))
            root._slideHeldCustomIds = root._slideHeldCustomIds.concat([previousId])
        root._skipSyncOnLegacyPageChange = true
        try {
            GlobalStates.dashboardPageId = id
            const legacy = PagePolicy.defaultOrder.indexOf(id)
            if (legacy >= 0 && GlobalStates.dashboardPage !== legacy)
                GlobalStates.dashboardPage = legacy
        } finally {
            root._skipSyncOnLegacyPageChange = false
        }
        root._pendingPageId = ""
    }
    function requestPage(id): void {
        if (!root.navigationAllowed || !root.pageIds.includes(id)) return
        if (typeof root._cancelBgPreload === "function")
            root._cancelBgPreload(false)
        if (id === root.currentPageId) {
            root._pendingPageId = ""
            if (root._bgPreloadAllowed && typeof root._scheduleBgPreload === "function")
                root._scheduleBgPreload(root._bgPreloadSettleMs)
            return
        }
        root._synchronousPageId = ""
        root._userPageNavigation = true
        root._pendingPageId = id
    }
    function commitPendingPage(): void {
        const id = root._pendingPageId
        if (!id || !root.pendingPageReady) return
        if (!root.navigationAllowed || !root.pageIds.includes(id)) {
            root._pendingPageId = ""
            return
        }
        root.selectPage(id)
    }
    function pageLoadFailed(id): void {
        if (root._pendingPageId !== id) return
        root._pendingPageId = ""
        console.warn("[Dashboard] Requested tab could not be loaded")
    }
    function moveTab(id, target): void {
        const controller = root.canvasController
        if (!controller?.editMode) return
        if (controller.movePage(id, target, root.pageIds))
            root._navigationDraftOrder = Array.from(controller.effectivePageOrder)
    }
    function handlePageWheel(event, panContent): void {
        if (event)
            event.accepted = false
        // Horizontal-scroll tab switching inside Dashboard is disabled;
        // horizontal wheel/trackpad gestures pass through to inner widgets.
    }
    onNavigationAllowedChanged: if (!navigationAllowed) {
        resetPageWheel()
        root._pendingPageId = ""
    }
    Timer {id:pageWheelIdle;interval:180;repeat:false;onTriggered:root._pageWheelState=PagePolicy.idle()}
    Connections {
        target: GlobalStates
        function onDashboardPageChanged(): void {
            if (root._skipSyncOnLegacyPageChange) return
            const id = PagePolicy.defaultOrder[GlobalStates.dashboardPage] ?? "dashboard"
            root.selectPage(root.pageIds.includes(id) ? id : root.pageIds[0])
        }
        function onDashboardPageIdChanged(): void {
            if (!Config.ready || !GlobalStates.dashboardSelectionRestored) return
            const id = GlobalStates.dashboardPageId
            if (root.pageIds.includes(id))
                root._pageSavePendingId = id
        }
        function onDashboardEditRequestedChanged(): void {
            if (root.presentationActive)
                root._consumeEditRequest()
        }
    }
    Connections {
        target: Config
        function onReadyChanged() {
            if (!Config.ready) return
            Qt.callLater(() => {
                if (!Config.ready) return
                root.restoreLastPage()
                if (root.presentationActive) root.sessionShown()
            })
        }
    }
    function _resolvedDefaultPageId(): string {
        const configured = String(Config.options?.dashboard?.defaultTabId ?? "").trim()
        if (configured.length > 0 && root.pageIds.includes(configured))
            return configured
        return root.pageIds.includes("dashboard") ? "dashboard" : (root.pageIds[0] ?? "dashboard")
    }
    function restoreLastPage(): void {
        if (!Config.ready || GlobalStates.dashboardSelectionRestored) return
        const configured = String(Config.options?.dashboard?.defaultTabId ?? "").trim()
        const target = root._resolvedDefaultPageId()
        root._skipSyncOnLegacyPageChange = true
        try {
            GlobalStates.dashboardPageId = target
            const legacy = PagePolicy.defaultOrder.indexOf(target)
            if (legacy >= 0 && GlobalStates.dashboardPage !== legacy)
                GlobalStates.dashboardPage = legacy
        } finally {
            root._skipSyncOnLegacyPageChange = false
        }
        GlobalStates.dashboardSelectionRestored = true
        if (configured.length > 0 && !root.pageIds.includes(configured))
            Config.setNestedValue("dashboard.defaultTabId", target)
    }
    function sessionShown(): void {
        if (!Config.ready || root._sessionWasVisible) return
        const wasFirstOpenAfterBoot = !GlobalStates.dashboardSelectionRestored
        root.restoreLastPage()
        root._sessionWasVisible = true
        const configured = String(Config.options?.dashboard?.defaultTabId ?? "")
        if (configured.length && !root.pageIds.includes(configured))
            Config.setNestedValue("dashboard.defaultTabId", "dashboard")
        if (wasFirstOpenAfterBoot)
            return
        const target = TabPolicy.selectAfterInactivity(Date.now(),
            Config.options?.dashboard?.lastHiddenAtMs ?? 0,
            Config.options?.dashboard?.inactiveMinutes ?? 15,
            configured, root.pageIds, root.currentPageId)
        if (target !== root.currentPageId)
            root.selectPageAsync(target)
    }
    function sessionHidden(): void {
        if (!root._sessionWasVisible) return
        root._sessionWasVisible = false
        Config.setNestedValue("dashboard.lastHiddenAtMs", Date.now())
    }
    function _consumeEditRequest(): void {
        if (!GlobalStates.dashboardEditRequested) return
        GlobalStates.dashboardEditRequested = false
        if (root.editMode) return
        if (root.currentPageId === "dashboard" || root.currentPageId.startsWith("custom-")) {
            if (root.canvasController)
                root.canvasController.beginEditMode()
            else
                root._pendingNewEditId = root.currentPageId
            return
        }
        root.selectPage("dashboard")
        if (root.canvasController)
            root.canvasController.beginEditMode()
        else
            root._pendingNewEditId = "dashboard"
    }
    onPresentationActiveChanged: {
        root._touchDashboardTabTimestamp(root.currentPageId)
        if (root.presentationActive) {
            root.sessionShown()
            root._syncFirstSurfaceReady()
            root._consumeEditRequest()
        } else {
            // A hidden Dashboard may be unloaded before a deferred Timer fires.
            root.flushPageSelection()
            root._pendingPageId = ""
            root._pendingNewEditId = ""
            root._slideHeldCustomIds = []
            root.sessionHidden()
        }
    }
    onPageIdsChanged: {
        if (root._pendingPageId.length && !root.pageIds.includes(root._pendingPageId))
            root._pendingPageId = ""
        if (!root.pageIds.includes(GlobalStates.dashboardPageId)) {
            Qt.callLater(() => {
                if (root.pageIds.length > 0 && !root.pageIds.includes(GlobalStates.dashboardPageId))
                    GlobalStates.dashboardPageId = root.pageIds[0]
            })
        }
        if (root._bgPreloadAllowed && root._bgPreloadTabId.length === 0)
            root._scheduleBgPreload(root._bgPreloadStepMs)
    }
    Component.onCompleted: {
        if (Config.ready) root.restoreLastPage()
        if (!root.pageIds.includes(GlobalStates.dashboardPageId)) {
            const legacy = PagePolicy.defaultOrder[GlobalStates.dashboardPage]
            root.selectPageAsync(root.pageIds.includes(legacy) ? legacy : root.pageIds[0])
        }
        if (root.presentationActive) {
            root.sessionShown()
            root._consumeEditRequest()
        }
        root._surfaceCompleted = true
        root._syncFirstSurfaceReady()
    }
    Component.onDestruction: {
        if (root._sessionWasVisible) {
            root.flushPageSelection()
            root.sessionHidden()
        }
    }

    function setDefaultTab(id): void {
        if (!root.pageIds.includes(id)) return
        Config.setNestedValue("dashboard.defaultTabId", id)
    }
    function openCustomTabDialog(mode, id): void {
        // Create/rename/delete are Edit Dashboard actions. Keep the editor
        // transaction alive while its toolbar is temporarily replaced.
        if (!root.editMode) return
        root._customDialogMode = mode
        root._customDialogId = id ?? ""
        root._customDialogName = root.customTabs.find(tab => tab.id === id)?.name ?? ""
        root._customDialogError = ""
        root._customDialogShown = true
    }
    function acceptCustomTabDialog(): void {
        if (!root._customDialogShown) return
        const mode = root._customDialogMode
        const id = root._customDialogId
        const stored = root.customTabs.slice()
        if (mode === "create" || mode === "rename") {
            const invalid = TabPolicy.errorForName(stored, root._customDialogName,
                mode === "rename" ? id : "")
            if (invalid.length) {
                root._customDialogError = Translation.tr(invalid)
                return
            }
        }
        // Save the pending layout transaction before switching tabs or
        // deleting one; a conflict leaves both the editor and prompt intact.
        if (root.editMode) {
            const editor = root.canvasController
            editor?.commitEditMode()
            if (editor?.editMode) {
                root._customDialogError = editor.layoutMessage
                    || Translation.tr("Resolve the Dashboard edit conflict first")
                return
            }
        }
        if (mode === "create") {
            if (stored.length >= 20) {
                root._customDialogError = Translation.tr("Maximum 20 custom tabs")
                return
            }
            const layouts = Array.from(Config.options?.dashboard?.customTabLayouts ?? [])
            let createdId = TabPolicy.nextId(stored)
            let suffix = Number(createdId.slice(7)) || 1
            while (stored.some(tab => tab.id === createdId)
                    || layouts.some(layout => layout?.id === createdId))
                createdId = "custom-" + (++suffix)
            const next = stored.concat([{id:createdId, name:root._customDialogName.trim()}])
            const order = PagePolicy.normalized(Config.options?.dashboard?.pageOrder)
                .filter(page => page !== createdId).concat([createdId])
            Config.setNestedValues({
                "dashboard.customTabs":next,
                "dashboard.pageOrder":order,
                "dashboard.pageOrderVersion":1
            })
            root._pendingNewEditId = createdId
            GlobalStates.dashboardPageId = createdId
        } else if (mode === "rename") {
            if (!stored.some(tab => tab.id === id)) return
            Config.setNestedValue("dashboard.customTabs", stored.map(tab =>
                tab.id === id ? {id:id,name:root._customDialogName.trim()} : tab))
        } else if (mode === "delete") {
            if (!stored.some(tab => tab.id === id)) return
            const layouts = Array.from(Config.options?.dashboard?.customTabLayouts ?? [])
                .filter(layout => layout?.id !== id)
            const updates = {
                "dashboard.customTabs":stored.filter(tab => tab.id !== id),
                "dashboard.customTabLayouts":layouts,
                "dashboard.tabIcons":TabPolicy.removeTabIcon(Config.options?.dashboard?.tabIcons, id),
                "dashboard.pageOrder":PagePolicy.normalized(
                    Config.options?.dashboard?.pageOrder).filter(page => page !== id)
            }
            if (Config.options?.dashboard?.defaultTabId === id)
                updates["dashboard.defaultTabId"] = "dashboard"
            if (GlobalStates.dashboardPageId === id)
                GlobalStates.dashboardPageId = "dashboard"
            Config.setNestedValues(updates)
        }
        root._customDialogShown = false
    }

    readonly property bool showHeader: true

    property var _agendaEditEvent: null
    property var _agendaPrefillDate: null
    property bool _agendaPrefillTime: false
    property bool _agendaDialogShown: false
    property bool _agendaDialogLoaded: false

    function handleEscape(): bool {
        if (root._customDialogShown) {
            root._customDialogShown = false
            return true
        }
        // Edit Mode owns the first Escape, regardless of widget selection or
        // in-progress tab drag. This is the same discard path as Cancel.
        if (root.editMode) {
            dashboardHeader.cancelPageDrag()
            root._pendingNewEditId = ""
            root.canvasController?.cancelEditMode()
            return true
        }
        if (dashboardHeader.cancelPageDrag()) return true
        if (_agendaDialogShown) {
            _agendaDialogShown = false
            return true
        }
        if (currentPageId === "dashboard" || root.customTabs.some(tab => tab.id === currentPageId))
            return root.canvasController?.handleEscape() ?? false
        return false
    }

    function openAgendaDialog(arg) {
        const plannerDate = arg?.plannerDate;
        const isDate = arg instanceof Date || plannerDate instanceof Date;
        root._agendaEditEvent = (arg && !isDate) ? arg : null;
        root._agendaPrefillDate = isDate ? (plannerDate ?? arg) : null;
        root._agendaPrefillTime = plannerDate instanceof Date;
        root._agendaDialogLoaded = true;
        if (agendaDialogLoader.item) {
            if (root._agendaEditEvent) {
                agendaDialogLoader.item.loadEvent(root._agendaEditEvent);
            } else {
                agendaDialogLoader.item.resetForm();
                if (root._agendaPrefillDate)
                    agendaDialogLoader.item.eventDate = root._agendaPrefillDate;
                root.prefillAgendaTime();
            }
        }
        root._agendaDialogShown = true;
    }
    function prefillAgendaTime(): void {
        if (!root._agendaPrefillTime || !root._agendaPrefillDate || !agendaDialogLoader.item) return;
        agendaDialogLoader.item.eventTime = Qt.formatTime(root._agendaPrefillDate,"hh:mm");
        agendaDialogLoader.item.eventEndTime = Qt.formatTime(new Date(root._agendaPrefillDate.getTime()+3600000),"hh:mm");
    }
    function focusPrimarySurface(): void {
        root.forceActiveFocus()
    }

    function _isEditableTextInput(item): bool {
        if (!item || item.readOnly === true)
            return false
        return item.cursorPosition !== undefined && typeof item.select === "function"
    }

    Keys.onPressed: event => {
        if (root.editMode || !root.navigationAllowed || root.tabNamingActive
                || root._customDialogShown || root._agendaDialogShown) {
            event.accepted = false
            return
        }
        if (event.isAutoRepeat) {
            event.accepted = false
            return
        }
        const curIdx = root.currentPage
        const modMask = event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier | Qt.ShiftModifier)
        if (modMask === Qt.AltModifier) {
            if (event.key === Qt.Key_H && curIdx > 0) {
                root.requestPage(root.pageIds[curIdx - 1])
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_L && curIdx >= 0 && curIdx < root.pageIds.length - 1) {
                root.requestPage(root.pageIds[curIdx + 1])
                event.accepted = true
                return
            }
        }
        if ((event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) === 0
                && !root._isEditableTextInput(root.Window?.activeFocusItem)) {
            if (event.key === Qt.Key_H && curIdx > 0) {
                root.requestPage(root.pageIds[curIdx - 1])
                event.accepted = true
                return
            }
            if (event.key === Qt.Key_L && curIdx >= 0 && curIdx < root.pageIds.length - 1) {
                root.requestPage(root.pageIds[curIdx + 1])
                event.accepted = true
                return
            }
        }
        event.accepted = false
    }

    // Dashboard does not own a separate background renderer. Detached Dashboard
    // uses the same canonical Material layer-0 surface and shadow vocabulary as
    // existing ii popups/sidebars; the launcher-embedded form stays transparent
    // because OverviewDashboard already owns that same layer-0 surface.
    StyledRectangularShadow {
        target: background
        radius: background.radius
        // Detached Dashboard retains its own shadow owner, but shares the
        // physical Screen Edge elevation controls with connected surfaces.
        blur: Math.max(0, Math.min(32, Math.round(Config.options?.appearance?.screenEdge?.physicalShadow?.size ?? 15)))
        spread: 0
        offset: Qt.vector2d(0, 0)
        color: Qt.alpha(Appearance.m3colors.m3shadow, Math.max(0, Math.min(1.0, Number(Config.options?.appearance?.screenEdge?.physicalShadow?.opacity ?? 0.70))))
        visible: !root.embeddedSurface && (Config.options?.appearance?.screenEdge?.physicalShadow?.enabled ?? true) && !Appearance.gameModeMinimal
    }

    Rectangle {
        id: background
        objectName: "dashboardSurfaceBackground"
        anchors.fill: parent
        clip: true
        color: root.embeddedSurface ? "transparent" : Appearance.colors.colLayer0
        radius: root.embeddedSurface ? 0 : Appearance.rounding.large
        border.width: 0
        border.color: "transparent"

        ColumnLayout {
            id: mainColumn
            readonly property bool compact: false
            anchors.fill: parent
            anchors.margins: root.embeddedSurface ? 0 : 16
            spacing: 12

            DashboardHeader {
                id: dashboardHeader
                Layout.fillWidth: true
                visible: root.showHeader || root.pageIds.length > 1
                showActions: root.showHeader
                currentPage: root.currentPage
                // Link the indicator to the page strip's single frame-by-frame
                // motion; no separate dot timer or repaint-heavy page state.
                indicatorProgress: pages.slideProgress
                navigationPage: root.pageIds.indexOf(root._pendingPageId || root.currentPageId)
                pageCount: root.pageIds.length
                pageIds: root.pageIds
                navigationAllowed: root.navigationAllowed
                pageSlideInFlight: root.pageSlideInFlight
                reorderAllowed: root.editMode && !root._agendaDialogShown
                customTabs: root.customTabs
                tabIcons: Config.options?.dashboard?.tabIcons ?? []
                onPageMoveRequested: (id,target) => root.moveTab(id,target)
                onPageRequested: index => {
                    root.resetPageWheel()
                    const targetId = root.pageIds[index]
                    if (root.editMode) {
                        if (targetId && (targetId === "dashboard" || targetId.startsWith("custom-")) && targetId !== root.currentPageId) {
                            const prevEditor = root.canvasController
                            root._pendingNewEditId = targetId
                            prevEditor?.commitEditMode()
                            if (prevEditor?.editMode) {
                                root._pendingNewEditId = ""
                                return
                            }
                            root.selectPage(targetId)
                            if (root.canvasController && !root.canvasController.editMode) {
                                root.canvasController.beginEditMode()
                                root._pendingNewEditId = ""
                            }
                        }
                        return
                    }
                    root.requestPage(targetId)
                }
                editMode: root.editMode
                onEditModeRequested: {
                    if (root.canvasController?.editMode) {
                        root.canvasController.commitEditMode();
                    } else if (!root.canvasController && root.currentPageId.startsWith("custom-")) {
                        root._pendingNewEditId = root.currentPageId;
                    } else {
                        root.canvasController?.beginEditMode();
                    }
                }
            }

            Item {
                id: pages
                objectName: "dashboardPages"
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                // Editing must see the original workspace immediately, including
                // entry during an already running page transition.
                readonly property bool _fadeOnlyPowerProfile: (typeof AbyssRenderPolicy !== "undefined" && AbyssRenderPolicy)
                    ? Boolean(AbyssRenderPolicy.fadeOnlyAnimations ?? AbyssRenderPolicy.powerSaver ?? false)
                    : false
                readonly property real slideProgress: (root.editMode || pages._fadeOnlyPowerProfile) ? root.currentPage : pagePosition
                property real pagePosition: root.currentPage
                Behavior on pagePosition {
                    enabled: root.presentationActive && Appearance.animationsEnabled && !root.editMode && !pages._fadeOnlyPowerProfile
                    // The Weather curve overshoots: on a full-width tab this
                    // visibly reverses near the target. Use monotone easing
                    // without changing configured movement duration.
                    NumberAnimation {
                        duration: Appearance.animation.elementMove.duration
                        easing.type: Easing.BezierSpline
                        easing.bezierCurve: Appearance.animationCurves.standard
                    }
                }
                // Keep the outgoing custom canvas until the slide is over.
                // Release on a later event turn, not inside frame evaluation.
                Timer {
                    interval: 0
                    running: root._slideHeldCustomIds.length > 0
                        && (!root.presentationActive || root.editMode
                            || !Appearance.animationsEnabled
                            || Math.abs(pages.pagePosition - root.currentPage) < 0.001)
                    onTriggered: root._slideHeldCustomIds = []
                }
                // Config.setNestedValue() emits global configChanged and
                // schedules a disk write at 50ms. Neither belongs inside
                // the page animation. Coalesce rapid tab choices; persist
                // when the slide is finished and navigation is briefly idle.
                Timer {
                    interval: 200
                    running: root._pageSavePendingId.length > 0
                        && (!root.presentationActive || root.editMode
                            || !Appearance.animationsEnabled
                            || Math.abs(pages.pagePosition - root.currentPage) < 0.001)
                    onTriggered: root.flushPageSelection()
                }
                // Translate the page strip once per frame instead of updating
                // each widget-heavy page's x independently. This preserves the
                // existing horizontal viewport and all page/Loader identities.
                Item {
                    id: pageStrip
                    width: pages.width
                    height: pages.height
                    x: -pages.slideProgress * pages.width
                    DashboardCanvas {
                        id: dashboardCanvas
                        objectName: "dashboardHomeCanvas"
                        menuPresentation: false
                        width: pages.width
                        height: pages.height
                        x: root.pageIds.indexOf("dashboard") * pages.width
                        visible: Math.abs(pages.slideProgress - root.pageIds.indexOf("dashboard")) < 1
                        enabled: root.currentPageId === "dashboard"
                        loadWidgets: (root.dashboardVisited
                                || root.currentPageId === "dashboard"
                                || root._pendingPageId === "dashboard"
                                || root._bgPreloadTabId === "dashboard"
                                || dashboardCanvas.editMode)
                            && (root.presentationActive || root.warmContent || dashboardCanvas.editMode)
                        synchronousLoad: root._synchronousPageId === "dashboard"
                        presentationActive: root.presentationActive && (root.currentPageId === "dashboard"
                            || (dashboardCanvas.editMode && !root.currentPageId.startsWith("custom-"))
                            || (root.pageIds.indexOf("dashboard") >= 0
                                && Math.abs(pages.slideProgress - root.pageIds.indexOf("dashboard")) < 0.999))
                        layer.enabled: visible && !pages._fadeOnlyPowerProfile && Math.abs(pages.pagePosition - root.currentPage) > 0.001
                        opacity: pages._fadeOnlyPowerProfile ? (root.currentPageId === "dashboard" ? 1 : 0) : 1
                        Behavior on opacity {
                            enabled: pages._fadeOnlyPowerProfile && Appearance.animationsEnabled && root.presentationActive
                            NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                        }
                        warmContent: root.warmContent && root.currentPageId === "dashboard"
                        onRequestEventsDialog: event => root.openAgendaDialog(event)
                    }
                    // Custom canvases have isolated geometry but share the exact
                    // same Dashboard widget component implementations and services.
                    Repeater {
                        id: customPagesRepeater
                        model: root.customPageModel
                        delegate: Item {
                            id: customTabHost
                            required property var modelData
                            readonly property int pageIndex: root.pageIds.indexOf(modelData.id)
                            property var canvasController: customCanvasLoader.item
                            readonly property bool pageReady: customCanvasLoader.status === Loader.Ready
                            width: pages.width
                            height: pages.height
                            x: pageIndex * pages.width
                            visible: pageIndex >= 0 && Math.abs(pages.slideProgress - pageIndex) < 1
                            enabled: root.currentPageId === modelData.id
                            layer.enabled: visible && !pages._fadeOnlyPowerProfile && Math.abs(pages.pagePosition - root.currentPage) > 0.001
                            opacity: pages._fadeOnlyPowerProfile ? (root.currentPageId === modelData.id ? 1 : 0) : 1
                            Behavior on opacity {
                                enabled: pages._fadeOnlyPowerProfile && Appearance.animationsEnabled && root.presentationActive
                                NumberAnimation { duration: 150; easing.type: Easing.OutCubic }
                            }
    
                            Loader {
                                id: customCanvasLoader
                                objectName: "dashboardCustomPageLoader-" + customTabHost.modelData.id
                                asynchronous: root._synchronousPageId !== customTabHost.modelData.id
                                onStatusChanged: if (status === Loader.Error)
                                    root.pageLoadFailed(customTabHost.modelData.id)
                                anchors.fill: parent
                                // Load only the selected/requested page; never
                                // allocate heavy widgets while sliding past.
                                active: (root.presentationActive
                                        && (root.currentPageId === customTabHost.modelData.id
                                            || root._pendingPageId === customTabHost.modelData.id
                                            || root._slideHeldCustomIds.includes(customTabHost.modelData.id)))
                                    || (root.warmContent
                                        && root.currentPageId === customTabHost.modelData.id)
                                sourceComponent: DashboardCanvas {
                                    menuPresentation: false
                                    customTabId: customTabHost.modelData.id
                                    warmContent: root.warmContent
                                    presentationActive: root.presentationActive
                                        && (root.currentPageId === customTabHost.modelData.id
                                            || (customTabHost.pageIndex >= 0
                                                && Math.abs(pages.slideProgress - customTabHost.pageIndex) < 0.999))
                                    onRequestEventsDialog: event => root.openAgendaDialog(event)
                                }
                            }
                            ColumnLayout {
                                anchors.centerIn: parent
                                width: Math.min(320, parent.width - 40)
                                spacing: 12
                                visible: customCanvasLoader.item !== null
                                    && !customCanvasLoader.item.editMode
                                    && (customCanvasLoader.item.visibleIds?.length ?? 0) === 0
                                StyledText {
                                    Layout.fillWidth: true
                                    horizontalAlignment: Text.AlignHCenter
                                    text: Translation.tr("This tab is empty")
                                    font.pixelSize: Appearance.font.pixelSize.normal
                                    color: Appearance.colors.colOnLayer0
                                }
                                RippleButton {
                                    Layout.alignment: Qt.AlignHCenter
                                    implicitWidth: 120
                                    implicitHeight: 34
                                    buttonText: Translation.tr("Add widgets")
                                    onClicked: customCanvasLoader.item?.beginEditMode()
                                    contentItem: StyledText {
                                        anchors.centerIn: parent
                                        text: Translation.tr("Add widgets")
                                        color: Appearance.colors.colPrimary
                                    }
                                }
                            }
                        }
                    }
                }
                // Horizontal wheel gestures pass directly to inner widgets rather than switching Dashboard tabs.

                AlisLoadingScreen {
                    id: dashboardTabLoadingScreen
                    objectName: "dashboardTabLoadingScreen"
                    anchors.fill: parent
                    z: 90
                    readonly property string loadingTargetId: root._pendingPageId.length > 0
                        ? root._pendingPageId : root.currentPageId
                    readonly property bool tabLoading: root.presentationActive
                        && ((root._pendingPageId.length > 0 && !root.pendingPageReady)
                            || (!root._rawContentReady && (!root.embeddedSurface || root._firstSurfaceReady)))
                    loading: tabLoading
                    title: {
                        const tid = loadingTargetId
                        if (tid === "dashboard") return Translation.tr("Dashboard")
                        const custom = root.customTabs.find(t => t.id === tid)
                        return custom ? String(custom.name ?? Translation.tr("Dashboard")) : Translation.tr("Dashboard")
                    }
                    icon: {
                        const tid = loadingTargetId
                        if (tid === "dashboard") return "dashboard"
                        return "dashboard_customize"
                    }
                    skeletonKind: "dashboardTab"
                    dashboardTabId: loadingTargetId
                    smoothExit: true
                    fillSurface: true
                    backdropOpacity: 0.86
                }
            }
        }

        DashboardCustomTabDialog {
            anchors.fill: parent
            z: 220
            // Name editing lives in DashboardEditToolbar at its own position;
            // only destructive deletion uses the centered confirmation overlay.
            visible: root._customDialogShown && root._customDialogMode === "delete"
            mode: root._customDialogMode
            tabName: root._customDialogName
            errorText: root._customDialogError
            onNameEdited: name => {
                root._customDialogName = name
                root._customDialogError = ""
            }
            onAcceptRequested: name => {
                root._customDialogName = name
                root.acceptCustomTabDialog()
            }
            onDismissRequested: root._customDialogShown = false
        }

        Loader {
            id: agendaDialogLoader
            anchors.fill: parent
            z: 200
            active: root._agendaDialogLoaded
            sourceComponent: EventsDialog {objectName:"dashboardAgendaDialog"}
            onLoaded: {
                item.show = Qt.binding(() => root._agendaDialogShown);
                if (root._agendaEditEvent) {
                    item.loadEvent(root._agendaEditEvent);
                } else {
                    item.resetForm();
                    if (root._agendaPrefillDate)
                        item.eventDate = root._agendaPrefillDate;
                    root.prefillAgendaTime();
                }
                item.forceActiveFocus();
            }
            Connections {
                target: agendaDialogLoader.item
                function onDismiss() {
                    root._agendaDialogShown = false;
                }
            }
        }
    }
}
