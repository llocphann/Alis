import qs
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import Qt5Compat.GraphicalEffects
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Io

Item { // Wrapper
    id: root
    property bool _destroyed: false
    readonly property string xdgConfigHome: Directories.config
    property string searchingText: ""
    property bool showResults: searchingText != ""
    // The embedded Dashboard waits for the 60 ms query debounce to finish
    // before crossfading away from its module canvas. This prevents the first
    // search frame from fading into an empty result model and then resizing a
    // second time when results arrive.
    readonly property bool resultsReady: !root.showResults
        || (!searchDebounceTimer.running
            && root.debouncedSearchText === root.searchingText)
    // Embedded Dashboard owns the crossfade. Standalone search keeps 1.0.
    property real resultsOpacity: 1
    property bool panelVisible: true
    property bool applicationDragActive: false
    property bool embeddedSurface: false
    property real availableHeight: root.QsWindow?.window?.height ?? (root.QsWindow?.window?.screen?.height ?? 1080)
    // When search has results, Overview can present this whole surface as the
    // bottom-connected Applications popup. The body geometry is exported so
    // the owning full-screen layer can align its real painted bottom, not the
    // wrapper/elevation margin, to Bar/Screen Edge.
    property bool directBottomAttachment: false
    readonly property rect connectedSurfaceRect: Qt.rect(
        searchWidgetContent.x, searchWidgetContent.y,
        searchWidgetContent.width, searchWidgetContent.height)
    readonly property color connectedSurfaceColor: searchWidgetContent.fallbackColor
    readonly property real connectedSurfaceBottomInset: Math.max(0,
        root.implicitHeight - (root.connectedSurfaceRect.y
            + root.connectedSurfaceRect.height))
    // Island is an explicit supported search-surface skin. It remains
    // independent from the retired shell-wide Global Theme families.
    readonly property bool islandStyle: (Config.options?.search?.style ?? "default") === "island"
    readonly property bool actionMode: searchingText.startsWith(root.prefixAction)
    readonly property string actionQuery: actionMode ? StringUtils.cleanPrefix(searchingText, root.prefixAction) : ""
    implicitWidth: searchWidgetContent.implicitWidth
        + (root.embeddedSurface ? 0 : Appearance.sizes.elevationMargin * 2)
    implicitHeight: searchWidgetContent.implicitHeight
        + (root.embeddedSurface ? 0 : Appearance.sizes.elevationMargin * 2)
    readonly property real collapsedHeight:
        searchBar.implicitHeight + searchBar.verticalPadding * 2

    readonly property var searchPrefixes: Config.options?.search?.prefix ?? {}
    readonly property string prefixAction: searchPrefixes.action ?? "/"
    readonly property string prefixApp: searchPrefixes.app ?? ">"
    readonly property string prefixClipboard: searchPrefixes.clipboard ?? ";"
    readonly property string prefixEmojis: searchPrefixes.emojis ?? ":"
    readonly property string prefixMath: searchPrefixes.math ?? "="
    readonly property string prefixShellCommand: searchPrefixes.shellCommand ?? "$"
    readonly property string prefixWebSearch: searchPrefixes.webSearch ?? "?"

    property string mathResult: ""
    property string debouncedSearchText: ""
    property var cachedResults: []
    readonly property real resultsAvailableHeight: Math.max(
        180,
        availableHeight
            - searchBar.implicitHeight
            - searchBar.verticalPadding * 2
            - (root.embeddedSurface ? 0 : Appearance.sizes.elevationMargin * 2)
            - (root.embeddedSurface ? 0 : 24)
    )

    // All actions are now centralized in GlobalActions service.
    property var searchActions: GlobalActions.searchActions
    property var _appLaunchCounts: ({})
    readonly property string _frecencyPath: `${Directories.stateUserPath}/launcher_frecency.json`

    FileView {
        id: frecencyFile
        path: root._frecencyPath
        watchChanges: false
        printErrors: false
        atomicWrites: true
        onLoaded: {
            try {
                const parsed = JSON.parse(String(text() ?? "{}"));
                if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
                    const merged = {};
                    const keys = Object.keys(parsed);
                    for (let i = 0; i < keys.length && i < 500; ++i) {
                        const k = String(keys[i]).trim().toLowerCase();
                        const v = Number(parsed[keys[i]]);
                        if (k.length > 0 && isFinite(v) && v > 0)
                            merged[k] = Math.min(100000, Math.floor(v));
                    }
                    const existingKeys = Object.keys(root._appLaunchCounts ?? {});
                    for (let i = 0; i < existingKeys.length; ++i) {
                        const k = existingKeys[i];
                        const cur = Number(root._appLaunchCounts[k] ?? 0);
                        if (isFinite(cur) && cur > 0)
                            merged[k] = Math.min(100000, Math.floor(Number(merged[k] ?? 0) + cur));
                    }
                    root._appLaunchCounts = merged;
                }
            } catch (_e) {}
        }
    }

    function _flushFrecency(): void {
        if (!frecencySaveTimer.running)
            return;
        frecencySaveTimer.stop();
        try {
            frecencyFile.setText(JSON.stringify(root._appLaunchCounts, null, 2) + "\n");
        } catch (_e) {}
    }

    Timer {
        id: frecencySaveTimer
        interval: 600
        repeat: false
        onTriggered: {
            try {
                frecencyFile.setText(JSON.stringify(root._appLaunchCounts, null, 2) + "\n");
            } catch (_e) {}
        }
    }

    onVisibleChanged: {
        if (!visible)
            root._flushFrecency();
    }

    Component.onDestruction: {
        root._destroyed = true
        searchDebounceTimer.stop()
        nonAppResultsTimer.stop()
        if (mathProcess.running)
            mathProcess.running = false
        root._flushFrecency()
    }

    function _recordAppLaunch(appKey): void {
        const k = String(appKey ?? "").trim().toLowerCase();
        if (!k) return;
        const next = Object.assign({}, root._appLaunchCounts);
        next[k] = Number(next[k] ?? 0) + 1;
        root._appLaunchCounts = next;
        frecencySaveTimer.restart();
    }

    function evaluateMath(rawExpr): string {
        return root._evalInstantMath(rawExpr);
    }

    // Safe zero-subprocess recursive-descent arithmetic evaluator (no eval/Function).
    // Returns formatted string for pure math expressions, or "" to fall back to native calc (units/etc).
    function _evalInstantMath(rawExpr): string {
        const s = String(rawExpr ?? "").trim();
        if (!s || s.length > 96) return "";
        if (!/^[0-9+\-*/%^().,\sA-Za-z]+$/.test(s)) return "";
        if (!/[+\-*/%^()]/.test(s) && !/^(sqrt|abs|sin|cos|tan|log|ln|floor|ceil|round)\s*\(/i.test(s))
            return "";
        let pos = 0;
        const n = s.length;
        function skipWs() { while (pos < n && /\s/.test(s[pos])) pos++; }
        function parseExpr() {
            let v = parseTerm();
            if (!isFinite(v)) return NaN;
            while (true) {
                skipWs();
                if (pos < n && (s[pos] === "+" || s[pos] === "-")) {
                    const op = s[pos++];
                    const rhs = parseTerm();
                    if (!isFinite(rhs)) return NaN;
                    v = op === "+" ? (v + rhs) : (v - rhs);
                } else break;
            }
            return v;
        }
        function parseTerm() {
            let v = parseUnary();
            if (!isFinite(v)) return NaN;
            while (true) {
                skipWs();
                if (pos < n && (s[pos] === "*" || s[pos] === "/" || s[pos] === "%")) {
                    const op = s[pos++];
                    const rhs = parseUnary();
                    if (!isFinite(rhs)) return NaN;
                    if (op === "*") v *= rhs;
                    else if (op === "/") v = rhs === 0 ? NaN : (v / rhs);
                    else v = rhs === 0 ? NaN : (v % rhs);
                } else break;
            }
            return v;
        }
        function parseUnary() {
            skipWs();
            if (pos < n && s[pos] === "+") { pos++; return parseUnary(); }
            if (pos < n && s[pos] === "-") { pos++; return -parseUnary(); }
            return parsePower();
        }
        function parsePower() {
            const base = parsePrimary();
            if (!isFinite(base)) return NaN;
            skipWs();
            if (pos < n && s[pos] === "^") {
                pos++;
                const exp = parseUnary();
                if (!isFinite(exp)) return NaN;
                return Math.pow(base, exp);
            }
            return base;
        }
        function parsePrimary() {
            skipWs();
            if (pos >= n) return NaN;
            if (s[pos] === "(") {
                pos++;
                const v = parseExpr();
                skipWs();
                if (pos >= n || s[pos] !== ")") return NaN;
                pos++;
                return v;
            }
            const numMatch = s.slice(pos).match(/^(?:\d+(?:\.\d*)?|\.\d+)/);
            if (numMatch) {
                pos += numMatch[0].length;
                return parseFloat(numMatch[0]);
            }
            const idMatch = s.slice(pos).match(/^[A-Za-z]+/);
            if (idMatch) {
                const name = idMatch[0].toLowerCase();
                pos += idMatch[0].length;
                if (name === "pi") return Math.PI;
                if (name === "e") return Math.E;
                skipWs();
                if (pos >= n || s[pos] !== "(") return NaN;
                pos++;
                const arg = parseExpr();
                skipWs();
                if (pos >= n || s[pos] !== ")") return NaN;
                pos++;
                if (!isFinite(arg)) return NaN;
                if (name === "sqrt") return Math.sqrt(arg);
                if (name === "abs") return Math.abs(arg);
                if (name === "sin") return Math.sin(arg);
                if (name === "cos") return Math.cos(arg);
                if (name === "tan") return Math.tan(arg);
                if (name === "log") return Math.log10 ? Math.log10(arg) : (Math.log(arg) / Math.LN10);
                if (name === "ln") return Math.log(arg);
                if (name === "floor") return Math.floor(arg);
                if (name === "ceil") return Math.ceil(arg);
                if (name === "round") return Math.round(arg);
                return NaN;
            }
            return NaN;
        }
        const val = parseExpr();
        skipWs();
        if (pos !== n || !isFinite(val)) return "";
        const rounded = Math.abs(val - Math.round(val)) < 1e-12 ? Math.round(val) : Number(val.toPrecision(12));
        return String(rounded);
    }

    function focusAppResultCurrentOrFirst() {
        if (!appResults.visible || appResults.count <= 0)
            return

        const targetIndex = appResults.currentIndex >= 0 ? Math.min(appResults.currentIndex, appResults.count - 1) : 0
        appResults.currentIndex = targetIndex
    }

    function stepAppResultSelection(step) {
        if (!appResults.visible || appResults.count <= 0)
            return false

        const baseIndex = appResults.currentIndex >= 0 ? appResults.currentIndex : (step > 0 ? -1 : 0)
        const targetIndex = Math.max(0, Math.min(baseIndex + step, appResults.count - 1))
        appResults.currentIndex = targetIndex
        return true
    }

    function executeAppResultCurrentOrFirst() {
        if (!appResults.visible || appResults.count <= 0)
            return

        const targetIndex = appResults.currentIndex >= 0 ? Math.min(appResults.currentIndex, appResults.count - 1) : 0
        appResults.currentIndex = targetIndex

        const item = appResults.itemAtIndex(targetIndex)
        if (item && item.clicked) {
            item.clicked()
            return
        }

        Qt.callLater(() => {
            const delayedItem = appResults.itemAtIndex(targetIndex)
            if (delayedItem && delayedItem.clicked)
                delayedItem.clicked()
        })
    }

    function focusFirstItem() {
        if (root.actionMode && actionModeView.visible) {
            actionModeView.focusFirstItem()
        } else if (appResults.visible && appResults.count > 0) {
            appResults.currentIndex = 0
            root.focusAppResultCurrentOrFirst()
        }
    }

    function focusSearchInput() {
        searchBar.forceFocus();
    }

    function disableExpandAnimation() {
        searchBar.animateWidth = false;
    }

    function cancelSearch() {
        searchBar.searchInput.text = "";
        root.searchingText = "";
        searchBar.animateWidth = true;
    }

    function setSearchingText(text) {
        searchBar.searchInput.text = text;
        searchBar.searchInput.cursorPosition = searchBar.searchInput.text.length;
        root.searchingText = text;
    }

    function updateSearchResults(): void {
        const text = root.debouncedSearchText;
        
        if (text === "") {
            // Keep the last application model while the embedded Dashboard
            // crossfades back in; clear only after the result layer is gone.
            if (!root.embeddedSurface || root.resultsOpacity <= 0.001)
                root.cachedResults = [];
            return;
        }

        // Action mode is handled entirely by ActionModeView
        if (text.startsWith(root.prefixAction)) {
            root.cachedResults = [];
            return;
        }

        // Clipboard search
        if (text.startsWith(root.prefixClipboard)) {
            const searchString = StringUtils.cleanPrefix(text, root.prefixClipboard);
            root.cachedResults = Cliphist.fuzzyQuery(searchString).map((entry, index, array) => {
                const type = `#${entry.match(/^\s*(\S+)/)?.[1] || ""}`
                return {
                    key: type,
                    cliphistRawString: entry,
                    name: StringUtils.cleanCliphistEntry(entry),
                    clickActionName: "",
                    type: type,
                    execute: () => { Cliphist.copy(entry) },
                    actions: [
                        { name: "Copy", materialIcon: "content_copy", execute: () => { Cliphist.copy(entry); } },
                        { name: "Delete", materialIcon: "delete", execute: () => { Cliphist.deleteEntry(entry); } }
                    ],
                    blurImage: false,
                    blurImageText: ""
                };
            });
            return;
        }
        
        // Emoji search
        if (text.startsWith(root.prefixEmojis)) {
            const searchString = StringUtils.cleanPrefix(text, root.prefixEmojis);
            root.cachedResults = Emojis.fuzzyQuery(searchString).map(entry => {
                const emoji = entry.match(/^\s*(\S+)/)?.[1] || ""
                return {
                    key: emoji,
                    cliphistRawString: entry,
                    bigText: emoji,
                    name: entry.replace(/^\s*\S+\s+/, ""),
                    clickActionName: "",
                    type: "Emoji",
                    execute: () => { Quickshell.clipboardText = entry.match(/^\s*(\S+)/)?.[1]; }
                };
            });
            return;
        }

        // Default search

        // Use stable keys for non-app results to prevent unnecessary re-renders
        const mathResultObject = {
            key: "__math_result__",
            name: root.mathResult,
            clickActionName: Translation.tr("Copy"),
            type: Translation.tr("Math result"),
            fontType: "monospace",
            materialSymbol: 'calculate',
            execute: () => { Quickshell.clipboardText = root.mathResult; }
        };

        const appQuery = StringUtils.cleanPrefix(text, root.prefixApp)
        const appQueryLow = appQuery.trim().toLowerCase()
        const appEntries = AppSearch.fuzzyQuery(appQuery)
        const seenAppNames = new Set()
        const appResultObjects = []
        for (let i = 0; i < appEntries.length; i++) {
            const entry = appEntries[i]
            const nameKey = (entry?.name ?? "").trim().toLowerCase()
            if (nameKey.length === 0) continue
            if (seenAppNames.has(nameKey)) continue
            seenAppNames.add(nameKey)

            const matchTier = appQueryLow.length === 0
                ? 0
                : (nameKey === appQueryLow ? 3 : (nameKey.startsWith(appQueryLow) ? 2 : (nameKey.includes(appQueryLow) ? 1 : 0)))
            appResultObjects.push({
                key: `app_${entry.name}`,
                desktopEntryId: String(entry.id ?? "").trim().replace(/\.desktop$/i, ""),
                name: entry.name,
                clickActionName: Translation.tr("Launch"),
                type: Translation.tr("App"),
                comment: entry.comment ?? "",
                icon: entry.icon,
                _matchTier: matchTier,
                _origIdx: i,
                _frecency: Number(root._appLaunchCounts[nameKey] ?? 0),
                execute: () => {
                    root._recordAppLaunch(nameKey);
                    if (typeof entry.execute === "function") entry.execute();
                },
            })
        }
        if (appResultObjects.length > 1) {
            // Boost frequently launched apps within the same match tier without letting a weak
            // comment match jump ahead of an exact or prefix app name match.
            appResultObjects.sort((a, b) => {
                if (a._matchTier !== b._matchTier)
                    return b._matchTier - a._matchTier;
                if (a._frecency !== b._frecency)
                    return b._frecency - a._frecency;
                return a._origIdx - b._origIdx;
            });
        }

        // Open Window Switcher (Niri live windows)
        const windowResultObjects = [];
        const qWin = text.trim().toLowerCase();
        if (qWin.length >= 2 && CompositorService.isNiri && Array.isArray(NiriService.windows)) {
            for (let i = 0; i < NiriService.windows.length && windowResultObjects.length < 3; ++i) {
                const w = NiriService.windows[i];
                const title = String(w?.title ?? "").trim();
                const appId = String(w?.app_id ?? "").trim();
                if (!title && !appId) continue;
                if (title.toLowerCase().includes(qWin) || appId.toLowerCase().includes(qWin)) {
                    const winId = w.id;
                    windowResultObjects.push({
                        key: `win_${winId}`,
                        name: title || appId,
                        clickActionName: Translation.tr("Focus"),
                        type: Translation.tr("Open window"),
                        comment: appId,
                        materialSymbol: "select_window",
                        execute: () => { NiriService.focusWindow(winId); }
                    });
                }
            }
        }

        // Settings Deep-Links (when SettingsSearchRegistry is populated)
        const settingsResultObjects = [];
        if (qWin.length >= 2 && typeof SettingsSearchRegistry !== "undefined" && typeof SettingsSearchRegistry.buildResults === "function") {
            const hits = SettingsSearchRegistry.buildResults(qWin) ?? [];
            for (let i = 0; i < hits.length && settingsResultObjects.length < 3; ++i) {
                const h = hits[i];
                if (!h || !h.label) continue;
                const pgIdx = Number(h.pageIndex ?? -1);
                const optId = h.optionId;
                settingsResultObjects.push({
                    key: `setting_${pgIdx}_${optId ?? h.label}`,
                    name: String(h.label),
                    clickActionName: Translation.tr("Open"),
                    type: Translation.tr("Setting"),
                    comment: String(h.section || h.pageName || ""),
                    materialSymbol: "tune",
                    execute: () => {
                        if (pgIdx >= 0 && typeof GlobalStates.openSettingsPage === "function")
                            GlobalStates.openSettingsPage(pgIdx);
                        else
                            GlobalStates.settingsOverlayOpen = true;
                        if (optId !== undefined && optId !== null && typeof SettingsSearchRegistry.focusOption === "function")
                            Qt.callLater(() => SettingsSearchRegistry.focusOption(optId));
                    }
                });
            }
        }

        const commandResultObject = {
            key: "__run_command__",
            name: StringUtils.cleanPrefix(text, root.prefixShellCommand).replace("file://", ""),
            clickActionName: Translation.tr("Run"),
            type: Translation.tr("Run command"),
            fontType: "monospace",
            materialSymbol: 'terminal',
            execute: () => {
                let cleanedCommand = text.replace("file://", "");
                cleanedCommand = StringUtils.cleanPrefix(cleanedCommand, root.prefixShellCommand);
                if (cleanedCommand.startsWith(root.prefixShellCommand)) {
                    cleanedCommand = cleanedCommand.slice(root.prefixShellCommand.length);
                }
                cleanedCommand = cleanedCommand.trim();
                if (!cleanedCommand.length) return;
                const rawTerm = String(Config.options?.apps?.terminal ?? "ghostty").trim();
                const termParts = rawTerm.split(/\s+/).filter(Boolean);
                const termArgs = termParts.length > 0 ? termParts : ["ghostty"];
                const termBase = termArgs[0].split("/").pop().toLowerCase();
                const bashCmd = ["/usr/bin/bash", "-lc", cleanedCommand];
                if (termBase === "wezterm") {
                    ShellExec.execDetachedArgs([...termArgs, "start", "--always-new-process", "--", ...bashCmd], `Run ${cleanedCommand}`);
                } else if (termBase === "gnome-terminal" || termBase === "ptyxis") {
                    ShellExec.execDetachedArgs([...termArgs, "--", ...bashCmd], `Run ${cleanedCommand}`);
                } else {
                    ShellExec.execDetachedArgs([...termArgs, "-e", ...bashCmd], `Run ${cleanedCommand}`);
                }
            }
        };

        const webSearchResultObject = {
            key: "__web_search__",
            name: StringUtils.cleanPrefix(text, root.prefixWebSearch),
            clickActionName: Translation.tr("Search"),
            type: Translation.tr("Search the web"),
            materialSymbol: 'travel_explore',
            execute: () => {
                let query = StringUtils.cleanPrefix(text, root.prefixWebSearch);
                for (let site of (Config.options?.search?.excludedSites ?? ["quora.com", "facebook.com"])) {
                    query += ` -site:${site}`;
                }
                const base = Config.options?.search?.engineBaseUrl ?? "https://www.google.com/search?q=";
                Qt.openUrlExternally(base + encodeURIComponent(query));
            }
        };
        
        const launcherActionObjects = root.searchActions.map(action => {
            const actionString = `${root.prefixAction}${action.action}`;
            if (actionString.startsWith(text) || text.startsWith(actionString)) {
                return {
                    key: `Action ${actionString}`,
                    name: text.startsWith(actionString) ? text : actionString,
                    clickActionName: Translation.tr("Run"),
                    type: Translation.tr("Action"),
                    materialSymbol: 'settings_suggest',
                    execute: () => { action.execute(text.split(" ").slice(1).join(" ")); }
                };
            }
            return null;
        }).filter(Boolean);

        let result = [];
        const startsWithNumber = /^\d/.test(text);
        const startsWithMathPrefix = text.startsWith(root.prefixMath);
        const startsWithShellCommandPrefix = text.startsWith(root.prefixShellCommand);
        const startsWithWebSearchPrefix = text.startsWith(root.prefixWebSearch);
        
        if (startsWithNumber || startsWithMathPrefix) {
            result.push(mathResultObject);
        } else if (startsWithShellCommandPrefix) {
            result.push(commandResultObject);
        } else if (startsWithWebSearchPrefix) {
            result.push(webSearchResultObject);
        }

        result = result.concat(windowResultObjects);
        result = result.concat(appResultObjects);
        result = result.concat(settingsResultObjects);
        result = result.concat(launcherActionObjects);

        if (root.searchPrefixes.showDefaultActionsWithoutPrefix ?? true) {
            if (!startsWithShellCommandPrefix) result.push(commandResultObject);
            if (!startsWithNumber && !startsWithMathPrefix) result.push(mathResultObject);
            if (AlisIntergration.nexusEnabled && text.trim().length > 0) {
                const noteTitle = text.trim();
                result.push({
                    key: `NexusNote:${noteTitle}`,
                    name: noteTitle,
                    clickActionName: Translation.tr("Create"),
                    type: Translation.tr("New Nexus Note"),
                    materialSymbol: "note_add",
                    execute: () => {
                        const folder = String(Config.options?.notes?.zettelkasten?.folder ?? "00_Capture").trim() || "00_Capture";
                        if (AlisIntergration.nexus) {
                            AlisIntergration.nexus.open();
                            if (typeof AlisIntergration.nexus.createNoteInFolder === "function")
                                AlisIntergration.nexus.createNoteInFolder(folder, noteTitle);
                        } else if (typeof AlisIntergration.createNexusNote === "function") {
                            AlisIntergration.createNexusNote(folder, noteTitle);
                        }
                    }
                });
            }
            if (!startsWithWebSearchPrefix) result.push(webSearchResultObject);
        }

        root.cachedResults = result;
    }

    // The default (non-prefixed) result set is the only one that shows a math row,
    // so only spawn qalc when the query plausibly represents math or unit conversion.
    function wantsMathResult(text): bool {
        return text !== ""
            && !text.startsWith(root.prefixAction)
            && !text.startsWith(root.prefixClipboard)
            && !text.startsWith(root.prefixEmojis)
            && StringUtils.looksLikeMathExpression(text, root.prefixMath);
    }

    Timer {
        id: searchDebounceTimer
        interval: 60
        onTriggered: {
            root.debouncedSearchText = root.searchingText;
            root.updateSearchResults();
            // Scheduled here rather than from updateSearchResults(): qalc's stdout
            // handler calls updateSearchResults(), so restarting the timer in there
            // made every qalc result spawn another qalc. qalc -t prints something
            // for any input ("firefox" -> "0 B"), so the cycle never terminated —
            // ~33 qalc spawns/second for as long as the box had text in it.
            if (root.wantsMathResult(root.debouncedSearchText))
                nonAppResultsTimer.restart();
        }
    }

    onSearchingTextChanged: {
        root.mathResult = ""
        if (root.searchingText === "") {
            nonAppResultsTimer.stop();
            mathProcess.activeExpression = "";
            if (mathProcess.running)
                mathProcess.running = false;
        }
        searchDebounceTimer.restart();
    }
    onResultsOpacityChanged: {
        if (root.embeddedSurface && !root.showResults
                && root.resultsOpacity <= 0.001
                && root.debouncedSearchText === "")
            root.cachedResults = []
    }

    Timer {
        id: nonAppResultsTimer
        interval: (Config.options?.search?.nonAppResultDelay ?? 30)
        onTriggered: {
            let expr = root.debouncedSearchText;
            if (expr.startsWith(root.prefixMath)) {
                expr = expr.slice(root.prefixMath.length);
            }
            expr = expr.trim()
            if (expr.length === 0) {
                root.mathResult = ""
                root.updateSearchResults()
                return
            }
            const instant = root._evalInstantMath(expr);
            if (instant.length > 0) {
                if (mathProcess.running)
                    mathProcess.running = false;
                root.mathResult = instant;
                root.updateSearchResults();
                return;
            }
            mathProcess.calculateExpression(expr);
        }
    }

    Process {
        id: mathProcess
        property list<string> baseCommand: [FileUtils.trimFileProtocol(`${Directories.scriptPath}/native-dispatch`), "calc"]
        property string activeExpression: ""
        function calculateExpression(expression) {
            root.mathResult = "";
            mathProcess.activeExpression = expression;
            mathProcess.running = false;
            mathProcess.command = baseCommand.concat(["--", expression]);
            mathProcess.running = true;
        }
        stdout: SplitParser {
            onRead: data => {
                if (root._destroyed || root.searchingText === "" || !mathProcess.activeExpression)
                    return;
                root.mathResult = data;
                root.updateSearchResults();
            }
        }
    }

    Keys.onPressed: event => {
        // Prevent Esc and Backspace from registering
        if (event.key === Qt.Key_Escape)
            return;

        // Handle Backspace: focus and delete character if not focused
        if (event.key === Qt.Key_Backspace) {
            if (!searchBar.searchInput.activeFocus) {
                root.focusSearchInput();
                if (event.modifiers & Qt.ControlModifier) {
                    // Delete word before cursor
                    let text = searchBar.searchInput.text;
                    let pos = searchBar.searchInput.cursorPosition;
                    if (pos > 0) {
                        // Find the start of the previous word
                        let left = text.slice(0, pos);
                        let match = left.match(/(\s*\S+)\s*$/);
                        let deleteLen = match ? match[0].length : 1;
                        searchBar.searchInput.text = text.slice(0, pos - deleteLen) + text.slice(pos);
                        searchBar.searchInput.cursorPosition = pos - deleteLen;
                    }
                } else {
                    // Delete character before cursor if any
                    if (searchBar.searchInput.cursorPosition > 0) {
                        searchBar.searchInput.text = searchBar.searchInput.text.slice(0, searchBar.searchInput.cursorPosition - 1) + searchBar.searchInput.text.slice(searchBar.searchInput.cursorPosition);
                        searchBar.searchInput.cursorPosition -= 1;
                    }
                }
                // Always move cursor to end after programmatic edit
                searchBar.searchInput.cursorPosition = searchBar.searchInput.text.length;
                event.accepted = true;
            }
            // If already focused, let TextField handle it
            return;
        }

        // Only handle visible printable characters (ignore control chars, arrows, etc.)
        if (event.text && event.text.length === 1 && event.key !== Qt.Key_Enter && event.key !== Qt.Key_Return && event.key !== Qt.Key_Delete && event.text.charCodeAt(0) >= 0x20) // ignore control chars like Backspace, Tab, etc.
        {
            if (!searchBar.searchInput.activeFocus) {
                root.focusSearchInput();
                // Insert the character at the cursor position
                searchBar.searchInput.text = searchBar.searchInput.text.slice(0, searchBar.searchInput.cursorPosition) + event.text + searchBar.searchInput.text.slice(searchBar.searchInput.cursorPosition);
                searchBar.searchInput.cursorPosition += 1;
                event.accepted = true;
            }
        }
    }

    StyledRectangularShadow {
        z: 0
        target: searchWidgetContent
        visible: !root.embeddedSurface && !root.islandStyle
        joinBottom: root.directBottomAttachment && root.showResults
    }


    RicelinSurface {
        anchors.fill: searchWidgetContent
        visible: !root.embeddedSurface && root.islandStyle
        radius: searchWidgetContent.radius
        glassEnabled: true
        screen: root.QsWindow?.window?.screen ?? null
    }

    GlassBackground { // Background
        id: searchWidgetContent
        z: 1
        anchors {
            top: parent.top
            horizontalCenter: parent.horizontalCenter
            topMargin: root.embeddedSurface ? 0 : Appearance.sizes.elevationMargin
        }
        clip: true
        implicitWidth: root.embeddedSurface ? root.width : columnLayout.implicitWidth
        implicitHeight: columnLayout.implicitHeight
        height: root.embeddedSurface && root.height > 0 ? Math.min(implicitHeight, root.height) : implicitHeight
        radius: root.embeddedSurface ? 0
            : root.islandStyle
                ? (root.showResults ? (Config.options?.appearance?.island?.radius ?? 18)
                    : searchBar.height / 2 + searchBar.verticalPadding)
                : searchBar.height / 2 + searchBar.verticalPadding
        // A result surface attached to the bottom Screen Edge owns no inward
        // rounding at that contact. Shared outward flares draw the shoulders.
        bottomLeftRadius: root.directBottomAttachment && root.showResults ? 0 : radius
        bottomRightRadius: root.directBottomAttachment && root.showResults ? 0 : radius
        fallbackColor: root.embeddedSurface || root.islandStyle
            ? "transparent"
            : Appearance.colors.colBackgroundSurfaceContainer
        wallpaperBackdropEnabled: root.panelVisible
            && !root.embeddedSurface && !root.islandStyle
        border.width: 0
        border.color: Appearance.colors.colLayer0Border
        Behavior on radius {
            enabled: Appearance.animationsEnabled
            NumberAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }
        Behavior on border.color {
            enabled: Appearance.animationsEnabled
            ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve }
        }

        Behavior on implicitHeight {
            id: searchHeightBehavior
            enabled: !root.embeddedSurface
                && GlobalStates.overviewOpen && root.showResults && Appearance.animationsEnabled
            NumberAnimation {
                duration: Appearance.animation.elementResize.duration
                easing.type: Appearance.animation.elementResize.type
                easing.bezierCurve: Appearance.animation.elementResize.bezierCurve
            }
        }

        ColumnLayout {
            id: columnLayout
            anchors {
                top: parent.top
                horizontalCenter: parent.horizontalCenter
            }
            spacing: 0
            width: root.embeddedSurface ? searchWidgetContent.width : implicitWidth
            height: searchWidgetContent.height

            // clip: true
            layer.enabled: !root.embeddedSurface && root.visible && root.panelVisible && (root.QsWindow?.window?.visible ?? true)
            layer.effect: OpacityMask {
                maskSource: Rectangle {
                    width: searchWidgetContent.width
                    height: searchWidgetContent.height
                    radius: searchWidgetContent.radius
                    topLeftRadius: searchWidgetContent.topLeftRadius
                    topRightRadius: searchWidgetContent.topRightRadius
                    bottomLeftRadius: searchWidgetContent.bottomLeftRadius
                    bottomRightRadius: searchWidgetContent.bottomRightRadius
                }
            }

            // ── Action Mode View (replaces normal results when in / mode) ──
            ActionModeView {
                id: actionModeView
                Layout.fillWidth: true
                Layout.fillHeight: visible
                Layout.preferredHeight: stableExpandedHeight
                visible: root.actionMode && (root.showResults || (root.embeddedSurface && root.resultsOpacity > 0.001))
                opacity: root.resultsOpacity
                query: root.actionQuery
                availableHeight: root.resultsAvailableHeight
                onActionExecuted: GlobalStates.overviewOpen = false
                onReturnToSearch: root.focusSearchInput()
            }

            ListView { // App results
                id: appResults
                visible: (root.showResults || (root.embeddedSurface && root.resultsOpacity > 0.001))
                    && !root.actionMode
                opacity: root.resultsOpacity
                Layout.fillWidth: true
                Layout.fillHeight: visible
                Layout.preferredHeight: Math.min(root.resultsAvailableHeight, appResults.contentHeight + topMargin + bottomMargin)
                implicitHeight: Math.min(root.resultsAvailableHeight, appResults.contentHeight + topMargin + bottomMargin)
                clip: true
                topMargin: 10
                bottomMargin: 10
                spacing: 2
                KeyNavigation.up: searchBar
                highlightMoveDuration: 100

                function focusCurrentOrFirst() {
                    root.focusAppResultCurrentOrFirst()
                }

                function stepSelection(step) {
                    return root.stepAppResultSelection(step)
                }

                function activateCurrentOrFirst() {
                    root.executeAppResultCurrentOrFirst()
                }

                onActiveFocusChanged: {
                    if (activeFocus && count > 0) {
                        if (currentIndex < 0)
                            currentIndex = 0;
                    }
                }

                Keys.onPressed: event => {
                    if (event.key === Qt.Key_Down) {
                        stepSelection(1)
                        event.accepted = true
                    } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && currentIndex >= 0) {
                        activateCurrentOrFirst()
                        event.accepted = true
                    } else if (event.key === Qt.Key_Up) {
                        if (currentIndex > 0) {
                            stepSelection(-1)
                        } else {
                            root.focusSearchInput()
                        }
                        event.accepted = true
                    }
                }

                Connections {
                    target: root
                    function onSearchingTextChanged() {
                        if (appResults.count > 0)
                            appResults.currentIndex = 0;
                    }
                }

                model: ScriptModel {
                    id: model
                    objectProp: "key"
                    values: root.cachedResults
                }

                delegate: SearchItem {
                    // The selectable item for each search result
                    required property var modelData
                    anchors.left: parent?.left
                    anchors.right: parent?.right
                    entry: modelData
                    onApplicationDragChanged: active => root.applicationDragActive = active
                    upTarget: searchBar.searchInput
                    query: StringUtils.cleanOnePrefix(root.debouncedSearchText, [
                        root.prefixAction,
                        root.prefixApp,
                        root.prefixClipboard,
                        root.prefixEmojis,
                        root.prefixMath,
                        root.prefixShellCommand,
                        root.prefixWebSearch
                    ])

                    Keys.onPressed: event => {
                        if (event.key === Qt.Key_Tab) {
                            if (model.values.length === 0)
                                return;
                            const tabbedText = entry.name;
                            root.setSearchingText(tabbedText);
                            event.accepted = true;
                            root.focusSearchInput();
                        }
                    }
                }
            }

            Rectangle {
                // Separator
                visible: (root.showResults || (root.embeddedSurface && root.resultsOpacity > 0.001))
                    && !root.actionMode
                opacity: root.resultsOpacity
                Layout.fillWidth: true
                height: 1
                color: Appearance.colors.colOutlineVariant
                Behavior on color { enabled: Appearance.animationsEnabled; ColorAnimation { duration: Appearance.animation.elementMoveFast.duration; easing.type: Appearance.animation.elementMoveFast.type; easing.bezierCurve: Appearance.animation.elementMoveFast.bezierCurve } }
            }

            SearchBar {
                id: searchBar
                property real verticalPadding: root.embeddedSurface ? 0 : 4
                embeddedSurface: root.embeddedSurface
                Layout.fillWidth: true
                Layout.leftMargin: root.embeddedSurface ? 0 : 10
                Layout.rightMargin: root.embeddedSurface ? 0 : 4
                Layout.topMargin: verticalPadding
                Layout.bottomMargin: verticalPadding
                searchingText: root.searchingText
                onSearchingTextChanged: if (searchingText !== root.searchingText) root.searchingText = searchingText
            }

        }
    }
}
