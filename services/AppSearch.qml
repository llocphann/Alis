pragma Singleton

import QtQuick
import qs.modules.common
import qs.modules.common.functions
import Quickshell

/**
 * - Eases fuzzy searching for applications by name
 * - Guesses icon name for window class name
 */
Singleton {
    id: root
    property bool sloppySearch: Config.options?.search?.sloppy ?? false
    property real scoreThreshold: 0.2
    property var substitutions: ({
        // IDEs & Editors
        "code-url-handler": "visual-studio-code",
        "Code": "visual-studio-code",
        "code": "visual-studio-code",
        "code-oss": "visual-studio-code",
        "vscodium": "vscodium",
        "zed": "dev.zed.Zed",
        "Zed": "dev.zed.Zed",
        
        // Browsers
        "firefox-esr": "firefox",
        "firefox-developer-edition": "firefox-developer-edition",
        "firefoxdeveloperedition": "firefox-developer-edition",
        "chromium-browser": "chromium",
        "google-chrome-stable": "google-chrome",
        "brave-browser": "brave",
        "Microsoft-edge": "microsoft-edge",
        "microsoft-edge-stable": "microsoft-edge",
        
        // Terminals
        "footclient": "foot",
        "foot-server": "foot",
        "kitty": "kitty",
        "Alacritty": "Alacritty",
        "alacritty": "Alacritty",
        "org.wezfurlong.wezterm": "org.wezfurlong.wezterm",
        "wezterm-gui": "org.wezfurlong.wezterm",
        
        // Media
        "spotify": "spotify",
        "Spotify": "spotify",
        "spotify-launcher": "spotify",
        "vlc": "vlc",
        "mpv": "mpv",
        "io.mpv.Mpv": "mpv",
        
        // Communication
        "discord": "discord",
        "Discord": "discord",
        "WebCord": "webcord",
        "telegram-desktop": "telegram",
        "TelegramDesktop": "telegram",
        "org.telegram.desktop": "telegram",
        "Slack": "slack",
        "slack": "slack",
        "teams-for-linux": "teams",
        "zoom": "Zoom",
        
        // File managers
        "org.alis.Files": "org.alis.Files",
        "alis-files": "org.alis.Files",
        "org.gnome.Nautilus": "org.gnome.Nautilus",
        "nautilus": "org.gnome.Nautilus",
        "dolphin": "system-file-manager",
        "org.kde.dolphin": "system-file-manager",
        "thunar": "org.xfce.thunar",
        "Thunar": "org.xfce.thunar",
        "pcmanfm": "system-file-manager",
        "nemo": "nemo",
        
        // System
        "gnome-tweaks": "org.gnome.tweaks",
        "pavucontrol-qt": "pavucontrol",
        "pavucontrol": "multimedia-volume-control",
        "gnome-control-center": "org.gnome.Settings",
        "systemsettings": "systemsettings",
        
        // Office
        "wps": "wps-office2019-kprometheus",
        "wpsoffice": "wps-office2019-kprometheus",
        "libreoffice-writer": "libreoffice-writer",
        "libreoffice-calc": "libreoffice-calc",
        "libreoffice-impress": "libreoffice-impress",
        "libreoffice-startcenter": "libreoffice-startcenter",
        
        // Gaming
        "steam": "steam",
        "Steam": "steam",
        "lutris": "lutris",
        "heroic": "com.heroicgameslauncher.hgl",
        
        // Development
        "jetbrains-idea": "intellij-idea",
        "jetbrains-idea-ce": "idea",
        "jetbrains-pycharm": "pycharm",
        "jetbrains-webstorm": "webstorm",
        "jetbrains-clion": "clion",
        "jetbrains-goland": "goland",
        "jetbrains-rider": "rider",
        "jetbrains-datagrip": "datagrip",
        
        // Electron apps - common patterns
        "nexus": "nexus",
        "Nexus": "nexus",
        "notion-app": "notion-app",
        "Notion": "notion-app",
        "figma-linux": "figma",
        "Figma": "figma",
        "postman": "postman",
        "Postman": "postman",
        "insomnia": "insomnia",
        "bitwarden": "bitwarden",
        "1password": "1password",
        
        // Others
        "org.gnome.Terminal": "utilities-terminal",
        "gnome-terminal": "utilities-terminal",
        "xdg-desktop-portal-gtk": "preferences-desktop",
        "org.freedesktop.impl.portal.desktop.gtk": "preferences-desktop",
        "polkit-gnome-authentication-agent-1": "dialog-password",
        
        // Quickshell (NoDisplay desktop entry, excluded from DesktopEntries.applications)
        "quickshell": "org.quickshell",

        // YouTube Music (pear launcher)
        "com.github.th_ch.youtube_music": "youtube-music",
        "youtube-music": "youtube-music",
    })
    property var regexSubstitutions: [
        // Steam games
        { "regex": /^steam_app_(\d+)$/, "replace": "steam_icon_$1" },
        { "regex": /^steam_proton/, "replace": "steam" },
        
        // Games
        { "regex": /Minecraft.*/, "replace": "minecraft" },
        { "regex": /^net\.lutris\..*/, "replace": "lutris" },
        
        // JetBrains IDEs
        { "regex": /^jetbrains-(.+)$/, "replace": "$1" },
        
        // Electron apps with random suffixes
        { "regex": /^(discord|slack|teams|zoom).*$/i, "replace": "$1" },
        
        // LibreOffice variants
        { "regex": /^soffice\..*/, "replace": "libreoffice-startcenter" },
        { "regex": /^libreoffice-.*writer.*/, "replace": "libreoffice-writer" },
        { "regex": /^libreoffice-.*calc.*/, "replace": "libreoffice-calc" },
        
        // Flatpak reverse domain
        { "regex": /^org\.mozilla\.firefox$/, "replace": "firefox" },
        { "regex": /^com\.google\.Chrome$/, "replace": "google-chrome" },
        { "regex": /^com\.microsoft\.Edge$/, "replace": "microsoft-edge" },
        { "regex": /^io\.github\.AquariusPower\..+/, "replace": "application-x-executable" },
        
        // Security dialogs
        { "regex": /.*polkit.*/, "replace": "system-lock-screen" },
        { "regex": /gcr.prompter/, "replace": "system-lock-screen" },
        { "regex": /.*authentication.*agent.*/i, "replace": "dialog-password" },
        
        // Portal/XDG dialogs
        { "regex": /xdg-desktop-portal.*/, "replace": "preferences-desktop" },
        { "regex": /org\.freedesktop\.impl\.portal.*/, "replace": "preferences-desktop" },
        
        // Wine/Proton apps
        { "regex": /^wine-.*/, "replace": "wine" },
        { "regex": /^proton-.*/, "replace": "steam" }
    ]

    // Cached - rebuilt with debounce to avoid UI freeze on DesktopEntries updates
    property var _cachedList: []
    property var _cachedNameLowers: []
    property var _cachedPreppedNames: []
    property var _cachedPreppedIcons: []
    property int _cacheRevision: 0
    property int _preppedNamesRevision: -1
    property int _preppedIconsRevision: -1
    // Plain JS memo fields have no QML NOTIFY signal. Lazy construction from a
    // property binding must not synchronously invalidate that same binding.
    property var _lazyPrepared: ({
        namesRevision: -1,
        iconsRevision: -1,
        decoratedRevision: -1,
        iconGuessesRevision: -1,
        queryMemoRevision: -1,
        activeQueryMask: 0,
        names: [],
        icons: [],
        candidateScratch: [],
        decoratedByEntry: new Map(),
        queryMemo: new Map(),
        iconGuesses: ({}),
        identityRules: [],
        identityRulesKey: null
    })
    // Reverse-lookup maps for matching running windows to desktop entries
    // Key: lowercased startupClass/exec-basename/desktop-id-stem → DesktopEntry
    property var _startupClassMap: ({})
    property var _execBasenameMap: ({})
    property var _desktopIdStemMap: ({})

    readonly property var list: _cachedList
    readonly property var preppedNames: _cachedPreppedNames
    readonly property var preppedIcons: _cachedPreppedIcons

    QtObject {
        id: internal
        property var rebuildTimer: Timer {
            interval: 500
            onTriggered: root._rebuildCache()
        }
    }

    Connections {
        target: DesktopEntries.applications
        function onValuesChanged() {
            if (root._cachedList.length === 0)
                root._rebuildCache()
            else
                internal.rebuildTimer.restart()
        }
    }

    Component.onCompleted: _rebuildCache()

    function _rebuildCache(): void {
        const entries = Array.from(DesktopEntries.applications.values)
            .sort((a, b) => a.name.localeCompare(b.name))
        _cachedList = entries
        _cachedNameLowers = entries.map(entry => (entry.name ?? "").toLowerCase())
        _cachedPreppedNames = []
        _cachedPreppedIcons = []
        _cacheRevision++
        _preppedNamesRevision = -1
        _preppedIconsRevision = -1

        // Build reverse-lookup maps for matching toplevel appIds to desktop entries.
        // This is how we find icons for AppImages, Electron apps, and other apps whose
        // window appId doesn't match their desktop entry id.
        const scMap = {};
        const ebMap = {};
        const idMap = {};
        for (const entry of entries) {
            // Map by StartupWMClass (case-insensitive)
            const sc = (entry.startupClass ?? "").trim();
            if (sc.length > 0) {
                scMap[sc.toLowerCase()] = entry;
            }

            // Map by executable basename from the parsed command
            const cmd = entry.command;
            if (cmd && cmd.length > 0) {
                const execPath = cmd[0] ?? "";
                const basename = execPath.split("/").pop().toLowerCase();
                if (basename.length > 0 && !["bash", "sh", "env", "python", "python3", "java", "electron", "node"].includes(basename)) {
                    ebMap[basename] = entry;
                    // Also try without common extensions (.appimage, .AppImage, etc.)
                    const noExt = basename.replace(/\.(appimage|app|bin|exe)$/i, "");
                    if (noExt !== basename && noExt.length > 0) {
                        ebMap[noExt] = entry;
                    }
                }
            }

            // Map by desktop entry id stem (without .desktop suffix, and last segment of reverse-domain)
            const id = (entry.id ?? "").trim();
            if (id.length > 0) {
                const stem = id.replace(/\.desktop$/, "").toLowerCase();
                idMap[stem] = entry;
                // Also index the last segment of reverse-domain IDs
                // e.g., "it.mijorus.gearlever" → "gearlever"
                const parts = stem.split(".");
                if (parts.length > 1) {
                    const lastPart = parts[parts.length - 1];
                    if (lastPart.length > 2 && !idMap[lastPart]) {
                        idMap[lastPart] = entry;
                    }
                }
            }
        }
        _startupClassMap = scMap;
        _execBasenameMap = ebMap;
        _desktopIdStemMap = idMap;
    }

    function _asciiCharMask(str: string): int {
        let mask = 0
        for (let i = 0; i < str.length; ++i) {
            const c = str.charCodeAt(i) | 32
            if (c >= 97 && c <= 122)
                mask |= (1 << (c - 97))
        }
        return mask
    }

    function _ensurePreppedNames(): var {
        const qMask = root._lazyPrepared.activeQueryMask
        root._lazyPrepared.activeQueryMask = 0

        let prepared = root._lazyPrepared.names
        if (root._lazyPrepared.namesRevision !== root._cacheRevision) {
            const entries = root._cachedList
            prepared = new Array(entries.length)
            for (let i = 0; i < entries.length; ++i) {
                const lower = root._cachedNameLowers[i] ?? ""
                prepared[i] = {
                    name: Fuzzy.prepare(`${entries[i].name} `),
                    nameLower: lower,
                    charMask: root._asciiCharMask(lower),
                    entry: entries[i]
                }
            }
            const revision = root._cacheRevision
            root._lazyPrepared.names = prepared
            root._lazyPrepared.namesRevision = revision
            Qt.callLater(() => {
                if (root._cacheRevision !== revision) return
                root._cachedPreppedNames = prepared
                root._preppedNamesRevision = revision
            })
        }

        if (qMask === 0)
            return prepared

        const scratch = root._lazyPrepared.candidateScratch
        let writeIdx = 0
        for (let i = 0; i < prepared.length; ++i) {
            const item = prepared[i]
            if ((item.charMask & qMask) === qMask)
                scratch[writeIdx++] = item
        }
        scratch.length = writeIdx
        return scratch
    }

    function _ensurePreppedIcons(): var {
        if (root._lazyPrepared.iconsRevision === root._cacheRevision)
            return root._lazyPrepared.icons

        const entries = root._cachedList
        const prepared = new Array(entries.length)
        for (let i = 0; i < entries.length; ++i) {
            prepared[i] = {
                name: Fuzzy.prepare(`${entries[i].icon} `),
                entry: entries[i]
            }
        }
        const revision = root._cacheRevision
        root._lazyPrepared.icons = prepared
        root._lazyPrepared.iconsRevision = revision
        Qt.callLater(() => {
            if (root._cacheRevision !== revision) return
            root._cachedPreppedIcons = prepared
            root._preppedIconsRevision = revision
        })
        return prepared
    }

    function _insertTopScored(top, candidate, limit): void {
        let low = 0
        let high = top.length
        while (low < high) {
            const mid = (low + high) >> 1
            if (candidate.score > top[mid].score)
                high = mid
            else
                low = mid + 1
        }
        top.splice(low, 0, candidate)
        if (top.length > limit)
            top.pop()
    }

    function _memoizeQueryResult(memoKey: string, list): var {
        const memo = root._lazyPrepared.queryMemo
        if (memo.size >= 24)
            memo.clear()
        memo.set(memoKey, list)
        return list.slice()
    }

    function fuzzyQuery(search: string, limit): var {
        if (_cachedList.length === 0) return []
        if (!search || search.trim() === "") return []

        if (root._lazyPrepared.queryMemoRevision !== root._cacheRevision) {
            root._lazyPrepared.queryMemo.clear()
            root._lazyPrepared.queryMemoRevision = root._cacheRevision
        }
        const normLimit = (limit > 0) ? Number(limit) : 0
        const memoKey = `${root.sloppySearch ? 1 : 0}|${root.scoreThreshold}|${normLimit}|${search}`
        const hit = root._lazyPrepared.queryMemo.get(memoKey)
        if (hit !== undefined)
            return hit.slice()

        const searchLower = search.toLowerCase().trim()

        if (root.sloppySearch) {
            // Levenshtein-based scoring. When a caller only needs a small
            // prefix of the ranking, keep that prefix sorted incrementally
            // instead of allocating and sorting the full result set.
            if (limit > 0) {
                const top = []
                for (let index = 0; index < _cachedList.length; ++index) {
                    const obj = _cachedList[index]
                    const nameLower = _cachedNameLowers[index] ?? ""
                    let score = Levendist.computeScore(nameLower, searchLower)

                    if (nameLower.startsWith(searchLower))
                        score += 0.3
                    else if (nameLower.includes(" " + searchLower) || nameLower.includes("-" + searchLower))
                        score += 0.15
                    else if (nameLower.includes(searchLower))
                        score += 0.1

                    score = Math.min(1.0, score)
                    if (score > root.scoreThreshold)
                        root._insertTopScored(top, { entry: obj, score: score }, limit)
                }
                return root._memoizeQueryResult(memoKey, top.map(item => root._decorateEntry(item.entry)))
            }

            const entries = _cachedList
            const count = entries.length
            const scores = new Array(count)
            for (let index = 0; index < count; ++index) {
                const nameLower = _cachedNameLowers[index] ?? ""
                let score = Levendist.computeScore(nameLower, searchLower)

                if (nameLower.startsWith(searchLower))
                    score += 0.3
                else if (nameLower.includes(" " + searchLower) || nameLower.includes("-" + searchLower))
                    score += 0.15
                else if (nameLower.includes(searchLower))
                    score += 0.1

                scores[index] = Math.min(1.0, score)
            }

            // Keep threshold reads in the same second phase as the original
            // map(...).filter(...), while avoiding score-record objects for
            // entries that will be discarded.
            const results = []
            for (let index = 0; index < count; ++index) {
                const score = scores[index]
                if (score > root.scoreThreshold)
                    results.push({ entry: entries[index], score: score })
            }
            results.sort((a, b) => b.score - a.score)

            return root._memoizeQueryResult(memoKey, results.map(item => root._decorateEntry(item.entry)))
        }

        // Fast 26-bit ASCII character bitmask pre-filter before Fuzzy.go:
        // any entry missing an ASCII letter in `search` cannot match fuzzysort.
        root._lazyPrepared.activeQueryMask = root._asciiCharMask(searchLower)

        // Hybrid approach: combine fuzzysort with smart scoring
        const fuzzyResults = Fuzzy.go(search, root._ensurePreppedNames(), {
            key: "name",
            threshold: -10000 // Get all results, we'll filter ourselves
        })

        // Apply Alis' custom boosts after fuzzysort. Keep only the
        // requested top-K when a bounded caller (launcher/icon lookup) asks for
        // it; unlimited callers preserve the original full-sort behavior.
        if (limit > 0) {
            const top = []
            for (let i = 0; i < fuzzyResults.length; ++i) {
                const r = fuzzyResults[i]
                const entry = r.obj.entry
                const nameLower = r.obj.nameLower ?? ""
                let score = r.score

                if (nameLower.startsWith(searchLower))
                    score += 50000
                else if (nameLower.includes(" " + searchLower) || nameLower.includes("-" + searchLower))
                    score += 20000
                else if (nameLower.includes(searchLower))
                    score += 10000

                root._insertTopScored(top, { entry: entry, score: score }, limit)
            }
            return root._memoizeQueryResult(memoKey, top.map(item => root._decorateEntry(item.entry)))
        }

        const scoredResults = fuzzyResults.map(r => {
            const entry = r.obj.entry
            const nameLower = r.obj.nameLower ?? ""
            let score = r.score

            if (nameLower.startsWith(searchLower))
                score += 50000
            else if (nameLower.includes(" " + searchLower) || nameLower.includes("-" + searchLower))
                score += 20000
            else if (nameLower.includes(searchLower))
                score += 10000

            return { entry, score }
        }).sort((a, b) => b.score - a.score)

        return root._memoizeQueryResult(memoKey, scoredResults.map(item => root._decorateEntry(item.entry)))
    }

    function _buildDecoratedEntry(entry): var {
        return {
            id: entry.id ?? "",
            name: entry.name ?? "",
            icon: entry.icon ?? "",
            comment: entry.comment ?? "",
            genericName: entry.genericName ?? "",
            runInTerminal: entry.runInTerminal ?? false,
            command: Array.from(entry.command ?? []),
            originalEntry: entry,
            execute: () => {
                root.launchEntry(entry)
            }
        }
    }

    function _decorateEntry(entry): var {
        if (!entry) return null
        if (_lazyPrepared.decoratedRevision !== root._cacheRevision) {
            _lazyPrepared.decoratedByEntry = new Map()
            _lazyPrepared.decoratedRevision = root._cacheRevision
        }
        let cached = _lazyPrepared.decoratedByEntry.get(entry)
        if (!cached) {
            cached = _buildDecoratedEntry(entry)
            _lazyPrepared.decoratedByEntry.set(entry, cached)
        }
        return cached
    }

    function launchEntry(entry): bool {
        if (!entry) return false

        const rawEntry = entry.originalEntry ?? entry
        if ((entry.isBuiltInShellApp === true || rawEntry?.isBuiltInShellApp === true)
                && typeof entry.execute === "function") {
            entry.execute()
            return true
        }
        const desktopId = String(entry.id ?? rawEntry?.id ?? "").trim()
        const displayName = String(entry.name ?? rawEntry?.name ?? desktopId).trim()
        const workingDirectory = String(entry.workingDirectory ?? rawEntry?.workingDirectory ?? "").trim()

        // Prefer the parsed desktop command so every shell surface shares the
        // same launch environment, transient-scope lifetime and Path= handling.
        const command = Array.from(entry.command ?? rawEntry?.command ?? []).map(arg => String(arg ?? "")).filter(arg => arg.length > 0)
        if (command.length > 0) {
            if (entry.runInTerminal ?? rawEntry?.runInTerminal ?? false) {
                const terminal = String(Config.options?.apps?.terminal ?? "kitty").trim() || "kitty"
                const quotedCommand = command.map(arg => `'${StringUtils.shellSingleQuoteEscape(arg)}'`).join(" ")
                if (terminal === "wezterm") {
                    ShellExec.execCmd(`${terminal} start --always-new-process -- ${quotedCommand}`, workingDirectory)
                } else {
                    ShellExec.execCmd(`${terminal} -e ${quotedCommand}`, workingDirectory)
                }
                return true
            }

            const executable = command[0].split("/").pop().toLowerCase()
            const isVentoyGui = executable === "ventoygui" || executable.startsWith("ventoygui.")
            const hasVentoyFrontend = command.slice(1).some(arg => /^--(gtk[234]|qt[456])$/.test(arg.toLowerCase()))
            const graphicalCommand = isVentoyGui && !hasVentoyFrontend
                ? [command[0], "--qt5", ...command.slice(1)]
                : command
            const launchCommand = (executable === "gparted" || isVentoyGui)
                ? [Quickshell.shellPath("scripts/launch-privileged-gui.sh"), ...graphicalCommand]
                : graphicalCommand
            ShellExec.execDetachedArgs(launchCommand,
                displayName.length > 0 ? `Launch ${displayName}` : "",
                workingDirectory)
            return true
        }

        // Real desktop entries stay on ShellExec even when they have no usable
        // command. This avoids falling back to DesktopEntry.execute(), which
        // would inherit Quickshell's frozen/shell-private environment again.
        if (desktopId.length > 0) {
            return ShellExec.launchDesktopEntry(desktopId,
                displayName.length > 0 ? `Launch ${displayName}` : "")
        }

        // Non-desktop search providers can still expose their own callback.
        if (typeof entry.execute === "function") {
            entry.execute()
            return true
        }

        return false
    }

    function launchDesktopAction(entry, action): bool {
        if (!entry || !action) return false

        const command = Array.from(action.command ?? []).map(arg => String(arg ?? "")).filter(arg => arg.length > 0)
        if (command.length > 0) {
            const actionName = String(action.name ?? entry.name ?? "").trim()
            const workingDirectory = String(entry.workingDirectory ?? "").trim()
            ShellExec.execDetachedArgs(command,
                actionName.length > 0 ? `Launch ${actionName}` : "",
                workingDirectory)
            return true
        }

        return false
    }

    function iconExists(iconName) {
        if (!iconName || iconName.length == 0) return false;
        return (Quickshell.iconPath(iconName, true).length > 0) 
            && !iconName.includes("image-missing");
    }

    function getReverseDomainNameAppName(str) {
        return str.split('.').slice(-1)[0]
    }

    function getKebabNormalizedAppName(str) {
        return str.toLowerCase().replace(/\s+/g, "-");
    }

    function getUndescoreToKebabAppName(str) {
        return str.toLowerCase().replace(/_/g, "-");
    }

    // Enhanced desktop entry lookup: tries heuristicLookup first, then aggressive
    // normalization for Electron/AppImage apps whose window appId doesn't match
    // their .desktop file (e.g., "@trezor/suite-desktop" → "trezor-suite.desktop").
    function lookupDesktopEntry(appId) {
        void root._cacheRevision;
        if (!appId || appId.length === 0) return null;

        const trimmedLower = String(appId).trim().toLowerCase();
        const builtInSpecs = {
            "alis-nexus": {
                aliases: ["alis-nexus", "alis nexus"],
                id: "alis-nexus",
                name: "Alis Nexus",
                genericName: "Knowledge Workspace",
                comment: "Alis Nexus Vault Workspace",
                icon: Quickshell.shellPath("assets/icons/alis-nexus.svg"),
                launch: function() {
                    if (typeof AlisIntergration !== "undefined") {
                        if (AlisIntergration.nexus && typeof AlisIntergration.nexus.open === "function")
                            AlisIntergration.nexus.open();
                        else if (typeof AlisIntergration._dispatchNexusIpc === "function")
                            AlisIntergration._dispatchNexusIpc("open");
                    }
                }
            },
            "alis-spaced-repetition": {
                aliases: ["alis-spaced-repetition", "alis spaced repetition", "spaced-repetition", "spaced repetition"],
                id: "alis-spaced-repetition",
                name: "Alis Spaced Repetition",
                genericName: "Flashcard Study",
                comment: "Vocabulary flashcards, SM-2+ scheduling and CEFR study",
                icon: Quickshell.shellPath("assets/icons/alis-spaced-repetition.svg"),
                launch: function() {
                    if (typeof AlisIntergration !== "undefined" && typeof AlisIntergration._dispatchSpacedRepetitionIpc === "function")
                        AlisIntergration._dispatchSpacedRepetitionIpc("open");
                }
            },
            "alis-local-music": {
                aliases: ["alis-local-music", "alis local music", "local-music", "local music"],
                id: "alis-local-music",
                name: "Alis Local Music",
                genericName: "Local Audio Player",
                comment: "Local MPD audio player, synced lyrics and queue browser",
                icon: Quickshell.shellPath("assets/icons/alis-local-music.svg"),
                launch: function() {
                    if (typeof AlisIntergration !== "undefined" && typeof AlisIntergration._dispatchLocalMusicIpc === "function")
                        AlisIntergration._dispatchLocalMusicIpc("open");
                }
            },
            "alis-exercises-tracker": {
                aliases: ["alis-exercises-tracker", "alis exercises tracker", "exercises-tracker", "exercises tracker"],
                id: "alis-exercises-tracker",
                name: "Alis Exercises Tracker",
                genericName: "Workout & Body Tracker",
                comment: "Workouts, 3D exercise demos and body progress tracking",
                icon: Quickshell.shellPath("assets/icons/alis-exercises-tracker.svg"),
                launch: function() {
                    if (typeof AlisIntergration !== "undefined" && typeof AlisIntergration._dispatchExercisesTrackerIpc === "function")
                        AlisIntergration._dispatchExercisesTrackerIpc("open");
                }
            },
            "alis-planner": {
                aliases: ["alis-planner", "alis planner", "planner", "weekly planner", "yearly planner"],
                id: "alis-planner",
                name: "Alis Planner",
                genericName: "Weekly & Yearly Planner",
                comment: "Weekly/Yearly schedule, Google Calendar sync and smart route map",
                icon: Quickshell.shellPath("assets/icons/alis-planner.svg"),
                launch: function() {
                    if (typeof AlisIntergration !== "undefined" && typeof AlisIntergration._dispatchPlannerIpc === "function")
                        AlisIntergration._dispatchPlannerIpc("open");
                }
            }
        };
        for (const specKey of Object.keys(builtInSpecs)) {
            const spec = builtInSpecs[specKey];
            if (!spec.aliases.includes(trimmedLower))
                continue;
            const exact = _desktopIdStemMap[spec.id]
                ?? _startupClassMap[spec.id]
                ?? _execBasenameMap[spec.id];
            if (exact)
                return exact;
            return {
                id: spec.id,
                name: spec.name,
                genericName: spec.genericName,
                comment: spec.comment,
                icon: spec.icon,
                noDisplay: false,
                isBuiltInShellApp: true,
                execute: spec.launch
            };
        }

        // 1. Quickshell's built-in heuristic (handles simple cases)
        const entry = DesktopEntries.heuristicLookup(appId);
        if (entry) {
            return entry;
        }

        // 2. Direct map lookups (case-insensitive, kebab-normalized)
        const lowered = appId.toLowerCase();
        const kebab = lowered.replace(/\s+/g, "-");
        const direct = _startupClassMap[lowered]
            ?? _execBasenameMap[lowered]
            ?? _desktopIdStemMap[lowered]
            ?? _execBasenameMap[kebab]
            ?? _desktopIdStemMap[kebab];
        if (direct) {
            return direct;
        }

        // 3. Aggressive normalization for scoped/prefixed appIds
        //    "@trezor/suite-desktop" → strip @ → split on / → join with - → strip -desktop suffix
        //    "com.example.app-desktop" → reverse-domain last segment → "app-desktop" → "app"
        const stripped = lowered.replace(/^@/, "");
        const segments = stripped.split("/").filter(s => s.length > 0);

        // Try joining all segments with hyphen: "trezor-suite-desktop"
        if (segments.length > 1) {
            const joined = segments.join("-");
            const joinedNoSuffix = joined.replace(/-(desktop|app|electron|bin)$/, "");
            const candidates = [joined, joinedNoSuffix];
            // Also try reversed segment order: "suite-desktop-trezor" → "suite-trezor"
            if (segments.length === 2) {
                const reversed = segments[1] + "-" + segments[0];
                const reversedNoSuffix = reversed.replace(/-(desktop|app|electron|bin)$/, "");
                candidates.push(reversed, reversedNoSuffix);
            }
            for (const c of candidates) {
                const found = _execBasenameMap[c] ?? _desktopIdStemMap[c] ?? _startupClassMap[c];
                if (found) {
                    return found;
                }
            }
            // Try each segment individually
            for (const seg of segments) {
                const segClean = seg.replace(/-(desktop|app|electron|bin)$/, "");
                const found = _execBasenameMap[seg] ?? _desktopIdStemMap[seg]
                    ?? _execBasenameMap[segClean] ?? _desktopIdStemMap[segClean]
                    ?? _startupClassMap[seg] ?? _startupClassMap[segClean];
                if (found) {
                    return found;
                }
            }
        }

        // 4. Strip common suffixes on the full appId and retry
        const noSuffix = kebab.replace(/-(desktop|app|electron|bin)$/, "");
        if (noSuffix !== kebab) {
            const found = _execBasenameMap[noSuffix] ?? _desktopIdStemMap[noSuffix] ?? _startupClassMap[noSuffix];
            if (found) {
                return found;
            }
        }

        // 5. Token overlap scoring as last resort — extract meaningful tokens from the appId
        //    and score against all desktop entries' names, ids, and exec basenames
        const tokens = stripped.replace(/[^a-z0-9]+/g, " ").trim().split(/\s+/).filter(t => t.length > 2);
        if (tokens.length > 0) {
            let bestEntry = null;
            let bestScore = 0;
            for (const [key, mapEntry] of Object.entries(_desktopIdStemMap)) {
                const keyTokens = key.replace(/[^a-z0-9]+/g, " ").trim().split(/\s+/);
                let overlap = 0;
                for (const t of tokens) {
                    if (keyTokens.some(kt => kt === t)) overlap++;
                }
                const score = overlap / Math.max(tokens.length, keyTokens.length);
                if (score > bestScore && score >= 0.5) {
                    bestScore = score;
                    bestEntry = mapEntry;
                }
            }
            // Also check startupClassMap tokens
            for (const [key, mapEntry] of Object.entries(_startupClassMap)) {
                const keyTokens = key.replace(/[^a-z0-9]+/g, " ").trim().split(/\s+/);
                let overlap = 0;
                for (const t of tokens) {
                    if (keyTokens.some(kt => kt === t)) overlap++;
                }
                const score = overlap / Math.max(tokens.length, keyTokens.length);
                if (score > bestScore && score >= 0.5) {
                    bestScore = score;
                    bestEntry = mapEntry;
                }
            }
            if (bestEntry) {
                return bestEntry;
            }
        }

        return null;
    }

    // Optional per-window identity rules (Config.options.windows.appIdentityRules).
    // Apps whose windows all report the same app_id (e.g. browser PWA windows)
    // can be grouped and displayed under a different desktop entry. Each rule:
    //   { appIdRegex, titleRegex, desktopId }
    // Both regexes are optional but at least one is required; the first
    // matching rule wins; malformed rules are silently ignored. Empty rules
    // leave every window's identity untouched. The configured desktopId is
    // intentionally not resolved during parsing: desktop entries can load
    // after the first window event.
    function _parseIdentityRules(): var {
        const rules = Config.options?.windows?.appIdentityRules ?? []
        const key = JSON.stringify(rules)
        if (root._lazyPrepared.identityRulesKey === key)
            return root._lazyPrepared.identityRules
        const parsed = []
        for (const rule of rules) {
            if (!rule || typeof rule !== "object") continue
            const desktopId = String(rule.desktopId ?? "").trim()
            if (desktopId.length === 0) continue
            const wantsAppIdRe = rule.appIdRegex !== undefined && rule.appIdRegex !== null
                && String(rule.appIdRegex).length > 0
            const wantsTitleRe = rule.titleRegex !== undefined && rule.titleRegex !== null
                && String(rule.titleRegex).length > 0
            if (!wantsAppIdRe && !wantsTitleRe) continue
            let appIdRe = null
            let titleRe = null
            let valid = true
            if (wantsAppIdRe) {
                try { appIdRe = new RegExp(String(rule.appIdRegex), "i") } catch (e) { valid = false }
            }
            if (wantsTitleRe) {
                try { titleRe = new RegExp(String(rule.titleRegex), "i") } catch (e) { valid = false }
            }
            if (!valid) continue
            parsed.push({ appIdRe: appIdRe, titleRe: titleRe, desktopId: desktopId })
        }
        root._lazyPrepared.identityRules = parsed
        root._lazyPrepared.identityRulesKey = key
        return parsed
    }

    // Resolve the display identity of a running window. Accepts foreign-toplevel
    // handles (appId) and Niri window objects (app_id) alike. Returns the
    // window's reported app_id unless a configured rule (or built-in Alis shell
    // surface rule, such as Alis Nexus) remaps it.
    function resolveWindowIdentity(toplevel): string {
        const appId = String(toplevel?.appId ?? toplevel?.app_id ?? toplevel?.class ?? "")
        const title = String(toplevel?.title ?? "").trim()
        if (appId.length === 0 && title.length === 0) return appId
        const rules = root._parseIdentityRules()
        for (const rule of rules) {
            if (rule.appIdRe && !rule.appIdRe.test(appId)) continue
            if (rule.titleRe && !rule.titleRe.test(title)) continue
            return rule.desktopId
        }
        const lowerId = appId.toLowerCase()
        const isShellHostId = lowerId === ""
            || lowerId === "quickshell"
            || lowerId === "qs"
            || lowerId === "alis"
            || lowerId.includes("quickshell")
        if (isShellHostId && /\balis\s+nexus\b/i.test(title)) {
            return "alis-nexus"
        }
        if (isShellHostId && /\balis\s+spaced\s+repetition\b/i.test(title)) {
            return "alis-spaced-repetition"
        }
        if (isShellHostId && /\balis\s+local\s+music\b/i.test(title)) {
            return "alis-local-music"
        }
        if (isShellHostId && /\balis\s+exercises?\s+tracker\b/i.test(title)) {
            return "alis-exercises-tracker"
        }
        if (isShellHostId && /\balis\s+planner\b/i.test(title)) {
            return "alis-planner"
        }
        return appId
    }

    function guessIcon(str) {
        void root._cacheRevision;
        if (!str || str.length == 0) return "image-missing";
        if (str.startsWith("file://")) return str.substring(7);
        if (str.startsWith("/")) return str;

        if (_lazyPrepared.iconGuessesRevision !== root._cacheRevision) {
            _lazyPrepared.iconGuesses = ({});
            _lazyPrepared.iconGuessesRevision = root._cacheRevision;
        }
        const cache = _lazyPrepared.iconGuesses;
        if (Object.prototype.hasOwnProperty.call(cache, str))
            return cache[str];

        const resolved = _guessIconUncached(str);
        cache[str] = resolved;
        return resolved;
    }

    function _guessIconUncached(str) {
        const lowerInput = String(str ?? "").trim().toLowerCase();
        if (lowerInput === "alis-nexus" || lowerInput === "alis nexus") {
            return Quickshell.shellPath("assets/icons/alis-nexus.svg");
        }
        if (lowerInput === "alis-spaced-repetition" || lowerInput === "alis spaced repetition") {
            return Quickshell.shellPath("assets/icons/alis-spaced-repetition.svg");
        }
        if (lowerInput === "alis-local-music" || lowerInput === "alis local music") {
            return Quickshell.shellPath("assets/icons/alis-local-music.svg");
        }
        if (lowerInput === "alis-exercises-tracker" || lowerInput === "alis exercises tracker") {
            return Quickshell.shellPath("assets/icons/alis-exercises-tracker.svg");
        }
        if (lowerInput === "alis-planner" || lowerInput === "alis planner") {
            return Quickshell.shellPath("assets/icons/alis-planner.svg");
        }

        // Quickshell's desktop entry lookup
        const entry = DesktopEntries.heuristicLookup(str);
        if (entry) return entry.icon;

        // Prefer the desktop entry's declared icon before any manual aliasing.
        // This keeps app-specific branding (Cursor, Windsurf, Vesktop, etc.)
        // when the window appId can still be matched back to a real desktop file.
        const mapMatch = lookupDesktopEntry(str);
        if (mapMatch?.icon) return mapMatch.icon;

        // Normal substitutions
        if (substitutions[str]) {
            return substitutions[str];
        }
        if (substitutions[str.toLowerCase()]) {
            return substitutions[str.toLowerCase()];
        }

        // Regex substitutions
        for (let i = 0; i < regexSubstitutions.length; i++) {
            const substitution = regexSubstitutions[i];
            const replacedName = str.replace(
                substitution.regex,
                substitution.replace,
            );
            if (replacedName != str) {
                return replacedName;
            }
        }

        // Icon exists -> return as is
        if (iconExists(str)) return str;

        // Simple guesses
        const lowercased = str.toLowerCase();
        if (iconExists(lowercased)) return lowercased;

        const reverseDomainNameAppName = getReverseDomainNameAppName(str);
        if (iconExists(reverseDomainNameAppName)) return reverseDomainNameAppName;

        const lowercasedDomainNameAppName = reverseDomainNameAppName.toLowerCase();
        if (iconExists(lowercasedDomainNameAppName)) return lowercasedDomainNameAppName;

        const kebabNormalizedGuess = getKebabNormalizedAppName(str);
        if (iconExists(kebabNormalizedGuess)) return kebabNormalizedGuess;

        const undescoreToKebabGuess = getUndescoreToKebabAppName(str);
        if (iconExists(undescoreToKebabGuess)) return undescoreToKebabGuess;

        // Reverse-domain icon guess: NoDisplay desktop entries (e.g., org.quickshell)
        // are excluded from DesktopEntries.applications, so lookupDesktopEntry can't
        // find them. But their icons exist in the theme under the full reverse-domain name.
        const reverseDomainPrefixes = ["org.", "com.", "io.", "dev."];
        for (let i = 0; i < reverseDomainPrefixes.length; i++) {
            const candidate = reverseDomainPrefixes[i] + lowercased;
            if (iconExists(candidate)) return candidate;
        }

        // Search in desktop entries only after cheaper direct/icon-theme
        // heuristics fail. Building this fuzzy index at shell startup is wasted
        // work for the common case.
        const preparedIcons = root._ensurePreppedIcons()
        if (preparedIcons.length > 0) {
            const iconSearchResults = Fuzzy.go(str, preparedIcons, {
                all: true,
                key: "name",
                limit: 1
            });
            if (iconSearchResults.length > 0) {
                const guess = iconSearchResults[0].obj.entry.icon
                if (iconExists(guess)) {
                    return guess;
                }
            }
        }

        const nameSearchResults = root.fuzzyQuery(str, 1);
        if (nameSearchResults.length > 0) {
            const guess = nameSearchResults[0].icon
            if (iconExists(guess)) {
                return guess;
            }
        }


        // Give up
        return str;
    }

    // Returns a ready-to-use icon source (handles both icon names and absolute paths)
    function getIconSource(str, fallback): string {
        fallback = fallback ?? "image-missing"
        if (str && (str.startsWith("/") || str.startsWith("file://"))) {
            return resolveIcon(str, fallback);
        }
        const icon = guessIcon(str);
        // Absolute path - return as file:// URL
        if (icon.startsWith("/") || icon.startsWith("file://")) {
            return resolveIcon(icon, fallback);
        }
        // Icon name - resolve via theme
        return Quickshell.iconPath(icon, fallback);
    }

    // Resolves an icon name/path directly (for when you already have the icon from a DesktopEntry)
    // Now handles broken absolute paths from Electron apps
    function resolveIcon(iconNameOrPath, fallback): string {
        fallback = fallback ?? "image-missing"
        if (!iconNameOrPath) return Quickshell.iconPath(fallback, "");
        
        // Preserve absolute icon paths; only repair the duplicated Electron
        // resources segment that some apps expose.
        if (iconNameOrPath.startsWith("/") || iconNameOrPath.startsWith("file://")) {
            const path = iconNameOrPath.startsWith("file://") ? iconNameOrPath.substring(7) : iconNameOrPath;

            if (path.includes("/resources/app/resources/")) {
                return "file://" + path.replace("/resources/app/resources/", "/resources/");
            }

            return iconNameOrPath.startsWith("file://") ? iconNameOrPath : "file://" + path;
        }
        
        // Icon name - resolve via theme
        return Quickshell.iconPath(iconNameOrPath, fallback);
    }
}
