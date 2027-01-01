pragma Singleton

import QtQuick
import Quickshell
import Quickshell.Io
import qs
import qs.modules.common
import qs.services

// Reactive read-only layout snapshot provider for AlisLoadingScreen so skeleton
// archetypes mirror each user's live/persisted modules, splits, sidebars, and tabs
// even on Frame 0 before heavy plugin components finish mounting.
Singleton {
    id: root

    // Deterministic overrides used by silent test suites.
    property var _testNexusOverride: null
    property var _testFilesOverride: null
    property var _testPlannerOverride: null
    property var _testExercisesOverride: null
    property var _testMusicOverride: null
    property var _testTaskViewOverride: null
    property var _testSpacedRepetitionOverride: null
    property var _testSettingsOverride: null

    property var _nexusDiskState: ({})
    property var _filesDiskState: ({})
    property var _exercisesDiskPrefs: ({})
    property int _exercisesDiskTemplateCount: 8

    function _parseJsonObject(raw: string): var {
        const txt = String(raw ?? "").trim()
        if (txt.length === 0)
            return ({})
        try {
            const parsed = JSON.parse(txt)
            return (parsed && typeof parsed === "object" && !Array.isArray(parsed)) ? parsed : ({})
        } catch (_e) {
            return ({})
        }
    }

    function _defaultNexusSidebarLayout(): var {
        return {
            left: [
                { id: "explorer", tabs: ["files", "tags", "recent", "search"], activeTab: "files", weight: 0.62 },
                { id: "localGraph", tabs: ["localGraph"], activeTab: "localGraph", weight: 0.38 }
            ],
            right1: [
                { id: "calendar", tabs: ["calendar"], activeTab: "calendar", weight: 0.34 },
                { id: "vaultGraph", tabs: ["vaultGraph"], activeTab: "vaultGraph", weight: 0.32 },
                { id: "context", tabs: ["schedule", "outline", "flashcards"], activeTab: "schedule", weight: 0.34 }
            ],
            right2: [
                { id: "companion", tabs: ["companion"], activeTab: "companion", weight: 1.0 }
            ]
        }
    }

    function _normalizeSidebarColumn(rawArr, fallbackArr): var {
        const src = (rawArr !== null && rawArr !== undefined && typeof rawArr === "object" && typeof rawArr.length === "number")
            ? rawArr
            : fallbackArr
        const out = []
        const n = src ? src.length : 0
        for (let i = 0; i < n; ++i) {
            const c = src[i]
            if (!c || typeof c !== "object")
                continue
            const tabs = []
            const rawTabs = c.tabs
            if (rawTabs !== null && rawTabs !== undefined && typeof rawTabs === "object" && typeof rawTabs.length === "number") {
                for (let t = 0; t < rawTabs.length; ++t) {
                    const tid = String(rawTabs[t] ?? "").trim()
                    if (tid.length > 0 && tabs.indexOf(tid) === -1)
                        tabs.push(tid)
                }
            }
            const cid = String(c.id ?? ("card_" + i)).trim()
            if (tabs.length === 0 && cid.length > 0)
                tabs.push(cid)
            const act = String(c.activeTab ?? "").trim()
            const resolvedActive = (act.length > 0 && tabs.indexOf(act) !== -1) ? act : (tabs[0] ?? cid)
            const wNum = Number(c.weight)
            out.push({
                id: cid,
                tabs: tabs,
                activeTab: resolvedActive,
                weight: (Number.isFinite(wNum) && wNum > 0) ? Math.max(0.08, Math.min(4.0, wNum)) : 0.34
            })
        }
        return out
    }

    function _clamp(val: real, lo: real, hi: real, fallback: real): real {
        const n = Number(val)
        return Number.isFinite(n) ? Math.max(lo, Math.min(hi, n)) : fallback
    }

    FileView {
        id: nexusWorkspaceFileView
        path: Directories.nexusStateDir.length > 0 ? `file://${Directories.nexusStateDir}/nexus_workspace.json` : ""
        printErrors: false
        watchChanges: true
        onLoaded: root._nexusDiskState = root._parseJsonObject(nexusWorkspaceFileView.text())
        onLoadFailed: root._nexusDiskState = ({})
        onFileChanged: reload()
    }

    FileView {
        id: alisFilesConfigFileView
        path: Directories.alisFilesConfigPath.length > 0 ? `file://${Directories.alisFilesConfigPath}` : ""
        printErrors: false
        watchChanges: true
        onLoaded: root._filesDiskState = root._parseJsonObject(alisFilesConfigFileView.text())
        onLoadFailed: root._filesDiskState = ({})
        onFileChanged: reload()
    }

    FileView {
        id: exercisesStateFileView
        path: Directories.nexusExercisesTrackerPath.length > 0 ? `file://${Directories.nexusExercisesTrackerPath}` : ""
        printErrors: false
        watchChanges: true
        onLoaded: {
            const parsed = root._parseJsonObject(exercisesStateFileView.text())
            root._exercisesDiskPrefs = (parsed.preferences && typeof parsed.preferences === "object") ? parsed.preferences : ({})
            const defaultVisibleSet = ({ upper_1: true, lower_1: true, core_a: true, upper_2: true, lower_2: true, core_b: true, rest: true })
            const rawHidden = Array.isArray(parsed.hiddenBuiltInTemplates) ? parsed.hiddenBuiltInTemplates : []
            let hiddenCnt = 0
            for (let hi = 0; hi < rawHidden.length; ++hi) {
                if (defaultVisibleSet[String(rawHidden[hi] ?? "").trim()])
                    hiddenCnt++
            }
            const customCnt = Array.isArray(parsed.customTemplates) ? parsed.customTemplates.length : 0
            root._exercisesDiskTemplateCount = Math.max(1, Math.min(12, Math.max(1, 8 - hiddenCnt) + customCnt))
        }
        onLoadFailed: {
            root._exercisesDiskPrefs = ({})
            root._exercisesDiskTemplateCount = 8
        }
        onFileChanged: reload()
    }

    readonly property var nexusState: {
        const ov = root._testNexusOverride
        if (ov && typeof ov === "object") {
            const defLay = root._defaultNexusSidebarLayout()
            const lay = (ov.sidebarLayout && typeof ov.sidebarLayout === "object") ? ov.sidebarLayout : defLay
            return {
                leftSidebarOpen: ov.leftSidebarOpen !== false,
                rightSidebarOpen: ov.rightSidebarOpen !== false,
                rightWorkspace2Open: Boolean(ov.rightWorkspace2Open ?? false),
                leftSidebarWidth: root._clamp(ov.leftSidebarWidth, 160, 540, 233),
                rightSidebarWidth: root._clamp(ov.rightSidebarWidth, 180, 540, 261),
                rightWorkspace2Width: root._clamp(ov.rightWorkspace2Width, 200, 560, 304),
                homepageHeroHeight: root._clamp(ov.homepageHeroHeight, 140, 480, 263),
                homepageScheduleHeight: root._clamp(ov.homepageScheduleHeight, 140, 620, 440),
                activeView: String(ov.activeView ?? "homepage"),
                splitPaneOpen: Boolean(ov.splitPaneOpen ?? false),
                splitPaneSide: String(ov.splitPaneSide ?? "right"),
                openTabsCount: Math.max(0, Number(ov.openTabsCount ?? 0)),
                sidebarLayout: {
                    left: root._normalizeSidebarColumn(lay.left, []),
                    right1: root._normalizeSidebarColumn(lay.right1, []),
                    right2: root._normalizeSidebarColumn(lay.right2, [])
                }
            }
        }

        const nx = AlisIntergration.nexus
        if (nx) {
            void nx.sidebarLayoutRevision
            const defLay = root._defaultNexusSidebarLayout()
            const lay = (nx.sidebarLayout && typeof nx.sidebarLayout === "object") ? nx.sidebarLayout : defLay
            return {
                leftSidebarOpen: Boolean(nx.leftSidebarOpen ?? true),
                rightSidebarOpen: Boolean(nx.rightSidebarOpen ?? true),
                rightWorkspace2Open: Boolean(nx.rightWorkspace2Open ?? false),
                leftSidebarWidth: root._clamp(nx.leftSidebarWidth, 160, 540, 268),
                rightSidebarWidth: root._clamp(nx.rightSidebarWidth, 180, 540, 288),
                rightWorkspace2Width: root._clamp(nx.rightWorkspace2Width, 200, 560, 320),
                homepageHeroHeight: root._clamp(nx.homepageHeroHeight, 140, 480, 270),
                homepageScheduleHeight: root._clamp(nx.homepageScheduleHeight, 140, 620, 216),
                activeView: String(nx.activeView ?? "homepage"),
                splitPaneOpen: Boolean(nx.splitPaneOpen ?? false),
                splitPaneSide: String(nx.splitPaneSide ?? "right"),
                openTabsCount: (nx.openTabs && typeof nx.openTabs.length === "number") ? nx.openTabs.length : 0,
                sidebarLayout: {
                    left: root._normalizeSidebarColumn(lay.left, []),
                    right1: root._normalizeSidebarColumn(lay.right1, []),
                    right2: root._normalizeSidebarColumn(lay.right2, [])
                }
            }
        }

        const disk = root._nexusDiskState ?? ({})
        const layRoot = (disk.layout && typeof disk.layout === "object") ? disk.layout : ({})
        const extras = (disk.workspaceExtras && typeof disk.workspaceExtras === "object") ? disk.workspaceExtras : ({})
        const sess = (disk.session && typeof disk.session === "object") ? disk.session : ({})
        const defLay = root._defaultNexusSidebarLayout()
        const sb = (layRoot.sidebarLayout && typeof layRoot.sidebarLayout === "object") ? layRoot.sidebarLayout : defLay
        const openTabs = extras.openTabs
        const rawDiskView = String(sess.activeView ?? extras.activeView ?? "homepage").trim()
        const resolvedDiskView = (rawDiskView === "document" || rawDiskView === "canvas" || rawDiskView === "graph" || rawDiskView === "collection" || rawDiskView === "database")
            ? rawDiskView
            : "homepage"
        return {
            leftSidebarOpen: layRoot.leftSidebarOpen !== false,
            rightSidebarOpen: layRoot.rightSidebarOpen !== false,
            rightWorkspace2Open: Boolean(layRoot.rightWorkspace2Open ?? false),
            leftSidebarWidth: root._clamp(layRoot.leftSidebarWidth, 160, 540, 268),
            rightSidebarWidth: root._clamp(layRoot.rightSidebarWidth, 180, 540, 288),
            rightWorkspace2Width: root._clamp(layRoot.rightWorkspace2Width, 200, 560, 320),
            homepageHeroHeight: root._clamp(layRoot.homepageHeroHeight, 140, 480, 270),
            homepageScheduleHeight: root._clamp(layRoot.homepageScheduleHeight, 140, 620, 216),
            activeView: resolvedDiskView,
            splitPaneOpen: false,
            splitPaneSide: String(layRoot.splitPaneSide ?? "right"),
            openTabsCount: (openTabs && typeof openTabs.length === "number") ? openTabs.length : 0,
            sidebarLayout: {
                left: root._normalizeSidebarColumn(sb.left, defLay.left),
                right1: root._normalizeSidebarColumn(sb.right1, defLay.right1),
                right2: root._normalizeSidebarColumn(sb.right2, defLay.right2)
            }
        }
    }

    readonly property var filesState: {
        const ov = root._testFilesOverride
        if (ov && typeof ov === "object") {
            const vm = String(ov.viewMode ?? "list")
            return {
                railOpen: ov.railOpen !== false,
                railWidth: root._clamp(ov.railWidth, 156, 320, 217),
                inspectorOpen: ov.inspectorOpen !== false,
                inspectorWidth: root._clamp(ov.inspectorWidth, 210, 420, 279),
                inspectorPreviewRatio: root._clamp(ov.inspectorPreviewRatio, 0.18, 0.65, 0.392),
                viewMode: (vm === "grid" || vm === "gallery") ? vm : "list",
                splitOpen: Boolean(ov.splitOpen ?? false),
                splitRatio: root._clamp(ov.splitRatio, 0.25, 0.75, 0.5),
                tabCount: Math.max(1, Number(ov.tabCount ?? 1)),
                activeTab: Math.max(0, Number(ov.activeTab ?? 0)),
                bookmarkCount: Math.max(0, Number(ov.bookmarkCount ?? 1)),
                gridIconSize: root._clamp(ov.gridIconSize, 56, 160, 84),
                gitBadges: ov.gitBadges !== false,
                vimEnabled: ov.vimEnabled !== false
            }
        }

        const af = AlisIntergration.alisFiles
        if (af) {
            const vmLive = String(af.viewMode ?? "grid")
            const liveTabs = (af.tabs && typeof af.tabs.length === "number") ? af.tabs.length : 1
            const liveBm = (af.bookmarks && typeof af.bookmarks.length === "number") ? af.bookmarks.length : 1
            return {
                railOpen: af.railOpen !== false,
                railWidth: root._clamp(af.railWidth, 156, 320, 228),
                inspectorOpen: Boolean(af.inspectorOpen ?? false),
                inspectorWidth: root._clamp(af.inspectorWidth, 210, 420, 296),
                inspectorPreviewRatio: root._clamp(af.inspectorPreviewRatio, 0.18, 0.65, 0.38),
                viewMode: (vmLive === "list" || vmLive === "gallery") ? vmLive : "grid",
                splitOpen: Boolean(af.splitOpen ?? false),
                splitRatio: root._clamp(af.splitRatio, 0.25, 0.75, 0.5),
                tabCount: Math.max(1, liveTabs),
                activeTab: Math.max(0, Number(af.activeTab ?? 0)),
                bookmarkCount: Math.max(0, liveBm),
                gridIconSize: root._clamp(af.gridIconSize, 56, 160, 72),
                gitBadges: af.gitBadgesEnabled !== false,
                vimEnabled: Boolean(af.vimKeybindings ?? true)
            }
        }

        const disk = root._filesDiskState ?? ({})
        const sess = (disk.session && typeof disk.session === "object") ? disk.session : ({})
        const vmRaw = String(disk.view_mode ?? "grid")
        const tabEntries = Array.isArray(sess.tab_entries) && sess.tab_entries.length > 0 ? sess.tab_entries : null
        const tabsArr = tabEntries ?? sess.tabs
        const tabCountResolved = (tabsArr && typeof tabsArr.length === "number") ? Math.max(1, tabsArr.length) : 1
        const actTabResolved = Math.max(0, Math.min(Number(sess.active_tab ?? 0), tabCountResolved - 1))
        const entrySplit = tabEntries ? Boolean(tabEntries[actTabResolved]?.split_path) : false
        const bmArr = disk.bookmarks
        const milliPreview = Number(disk.inspector_preview_ratio_milli)
        const milliSplit = Number(sess.split_ratio_milli)
        return {
            railOpen: disk.rail_open !== false,
            railWidth: root._clamp(disk.rail_width, 156, 320, 228),
            inspectorOpen: disk.inspector_open_default === true,
            inspectorWidth: root._clamp(disk.inspector_width, 210, 420, 296),
            inspectorPreviewRatio: Number.isFinite(milliPreview) ? root._clamp(milliPreview / 1000.0, 0.18, 0.65, 0.38) : 0.38,
            viewMode: (vmRaw === "list" || vmRaw === "gallery") ? vmRaw : "grid",
            splitOpen: tabEntries ? entrySplit : Boolean(sess.split_open ?? disk.split_view_default ?? false),
            splitRatio: Number.isFinite(milliSplit) ? root._clamp(milliSplit / 1000.0, 0.25, 0.75, 0.5) : 0.5,
            tabCount: tabCountResolved,
            activeTab: actTabResolved,
            bookmarkCount: (bmArr && typeof bmArr.length === "number") ? bmArr.length : 1,
            gridIconSize: root._clamp(disk.grid_icon_size, 56, 160, 72),
            gitBadges: disk.git_badges !== false,
            vimEnabled: Boolean(disk.vim_keybindings ?? false)
        }
    }

    readonly property string plannerViewMode: {
        if (root._testPlannerOverride !== null && root._testPlannerOverride !== undefined)
            return String(root._testPlannerOverride) === "year" ? "year" : "week"
        const pl = AlisIntergration.planner
        if (pl) {
            const req = pl.hasPendingNavigation ? String(pl.requestedViewMode ?? "") : ""
            if (req === "year" || req === "week")
                return req
            const act = String(pl.activeViewMode ?? pl.viewMode ?? "")
            if (act === "year" || act === "week")
                return act
        }
        const saved = GlobalStates.dashboardPlannerBrowser
        if (saved && typeof saved === "object" && String(saved.viewMode ?? "") === "year")
            return "year"
        return "week"
    }

    readonly property var exercisesState: {
        function normGallery(raw) {
            const gm = String(raw ?? "body3d").trim()
            if (gm === "compare" || gm === "beforeafter") return "compare"
            if (gm === "progress" || gm === "detail") return gm
            return "body3d"
        }
        const ov = root._testExercisesOverride
        if (ov !== null && ov !== undefined) {
            if (typeof ov === "object") {
                return {
                    showBodyMetrics: ov.showBodyMetrics !== false,
                    galleryMode: normGallery(ov.galleryMode),
                    templateCount: Math.max(1, Math.min(12, Math.round(Number(ov.templateCount ?? 8) || 8)))
                }
            }
            return {
                showBodyMetrics: Boolean(ov),
                galleryMode: "body3d",
                templateCount: 8
            }
        }
        const ex = AlisIntergration.exercisesTracker
        if (ex) {
            const prefs = ex.preferences ?? ({})
            const opts = ex.routineOptions
            const tplCnt = (opts && typeof opts.length === "number" && opts.length > 0)
                ? Math.max(1, Math.min(12, opts.length))
                : root._exercisesDiskTemplateCount
            return {
                showBodyMetrics: prefs.showBodyMetrics !== false,
                galleryMode: normGallery(prefs.defaultGalleryMode),
                templateCount: tplCnt
            }
        }
        const dprefs = root._exercisesDiskPrefs ?? ({})
        return {
            showBodyMetrics: dprefs.showBodyMetrics !== false,
            galleryMode: normGallery(dprefs.defaultGalleryMode),
            templateCount: root._exercisesDiskTemplateCount
        }
    }

    readonly property bool exercisesShowBodyMetrics: root.exercisesState.showBodyMetrics

    readonly property var spacedRepetitionState: {
        const ov = root._testSpacedRepetitionOverride
        if (ov && typeof ov === "object") {
            const st = String(ov.subTab ?? "study")
            return {
                subTab: (st === "capture" || st === "library") ? st : "study",
                studyMode: String(ov.studyMode ?? "matching"),
                dueCount: Math.max(0, Math.round(Number(ov.dueCount ?? 0) || 0))
            }
        }
        const saved = GlobalStates.dashboardSpacedRepetitionBrowser
        const sr = AlisIntergration.spacedRepetition
        const rawTab = String(saved?.subTab ?? "study")
        return {
            subTab: (rawTab === "capture" || rawTab === "library") ? rawTab : "study",
            studyMode: String(saved?.studyMode ?? sr?.studyMode ?? "matching"),
            dueCount: Math.max(0, Math.round(Number(sr?.dueCount ?? 0) || 0))
        }
    }

    readonly property var musicState: {
        const ov = root._testMusicOverride
        if (ov && typeof ov === "object") {
            return {
                sidebarCollapsed: Boolean(ov.sidebarCollapsed ?? false),
                rightDrawerOpen: ov.rightDrawerOpen !== false,
                rightDrawerTab: String(ov.rightDrawerTab ?? "queue"),
                viewMode: String(ov.viewMode ?? "home")
            }
        }
        const saved = GlobalStates.dashboardMusicBrowser
        const hasSaved = saved && typeof saved === "object" && Object.keys(saved).length > 0
        const lm = AlisIntergration.localMusic
        if (hasSaved) {
            const vm = String(saved.viewMode ?? saved.mode ?? "home")
            const rt = String(saved.rightTab ?? "queue")
            return {
                sidebarCollapsed: Boolean(saved.sidebarCollapsed ?? lm?.sidebarCollapsed ?? false),
                rightDrawerOpen: saved.drawerOpen !== false,
                rightDrawerTab: rt === "eq" ? "lyrics" : rt,
                viewMode: vm.length > 0 ? vm : "home"
            }
        }
        if (lm) {
            return {
                sidebarCollapsed: Boolean(lm.sidebarCollapsed ?? false),
                rightDrawerOpen: lm.rightDrawerOpen !== false,
                rightDrawerTab: String(lm.rightDrawerTab ?? "queue"),
                viewMode: String(lm.viewMode ?? "home")
            }
        }
        return {
            sidebarCollapsed: false,
            rightDrawerOpen: true,
            rightDrawerTab: "queue",
            viewMode: "home"
        }
    }

    readonly property var settingsPersistedState: {
        const ov = root._testSettingsOverride
        if (ov && typeof ov === "object") {
            return {
                pageIndex: Number.isFinite(Number(ov.pageIndex)) ? Math.round(Number(ov.pageIndex)) : 2,
                section: String(ov.section ?? ""),
                pageSections: (ov.pageSections && typeof ov.pageSections === "object") ? ov.pageSections : ({})
            }
        }
        const rawPage = Number(Persistent.states?.settings?.iiPage ?? 2)
        const secMap = root._parseJsonObject(String(Persistent.states?.settings?.pageSections ?? "{}"))
        const pageIdx = Number.isFinite(rawPage) ? Math.round(rawPage) : 2
        const entry = secMap[String(pageIdx)]
        return {
            pageIndex: pageIdx,
            section: (entry && typeof entry === "object" && typeof entry.section === "string") ? entry.section : "",
            pageSections: secMap
        }
    }

    readonly property var taskViewState: {
        const ov = root._testTaskViewOverride
        if (ov && typeof ov === "object") {
            const c = Math.max(1, Math.min(5, Math.round(Number(ov.count ?? 3))))
            const ai = Math.max(0, Math.min(c - 1, Math.round(Number(ov.activeIndex ?? 0))))
            const ar = Math.max(0.42, Math.min(3.6, Number(ov.aspectRatio ?? 1.6) || 1.6))
            return { count: c, activeIndex: ai, aspectRatio: ar }
        }
        // OverviewNiriWidget in taskViewMode always lays out a single 1x3 row
        // (overviewRows=1, overviewColumns=3, scale=0.27, spacing=18) paged by
        // activeSlot % 3 on the focused output.
        const wss = NiriService.allWorkspaces
        let curOut = String(NiriService.currentOutput ?? "")
        let activeIdx = 0
        if (wss && typeof wss.length === "number" && wss.length > 0) {
            if (!curOut) {
                for (let i = 0; i < wss.length; ++i) {
                    if (wss[i]?.is_active === true && wss[i]?.output) {
                        curOut = String(wss[i].output)
                        break
                    }
                }
                if (!curOut && wss[0]?.output)
                    curOut = String(wss[0].output)
            }
            const outWs = []
            for (let i = 0; i < wss.length; ++i) {
                const ws = wss[i]
                if (!curOut || String(ws?.output ?? "") === curOut)
                    outWs.push(ws)
            }
            outWs.sort((a, b) => Number(a?.idx ?? 0) - Number(b?.idx ?? 0))
            for (let i = 0; i < outWs.length; ++i) {
                if (outWs[i]?.is_active === true) {
                    activeIdx = i % 3
                    break
                }
            }
        }
        let ar = 1.6
        const outs = NiriService.outputs
        const outObj = (outs && curOut && outs[curOut]) ? outs[curOut] : null
        const logical = outObj?.logical
        if (logical && Number(logical.width) > 0 && Number(logical.height) > 0) {
            ar = Math.max(0.42, Math.min(3.6, Number(logical.width) / Number(logical.height)))
        }
        return { count: 3, activeIndex: activeIdx, aspectRatio: ar }
    }

    readonly property string wallpaperStyle: {
        const st = String(Config.options?.wallpaperSelector?.style ?? "caelestia").trim()
        return (st === "grid" || st === "coverflow") ? st : "caelestia"
    }
}
