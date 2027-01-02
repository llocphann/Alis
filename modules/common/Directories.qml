pragma Singleton
pragma ComponentBehavior: Bound

import qs.modules.common.functions
import qs.services
import QtCore
import QtQuick
import Quickshell
import Quickshell.Io

Singleton {
    id: root

    // XDG Dirs, with "file://"
    readonly property string home: StandardPaths.standardLocations(StandardPaths.HomeLocation)[0]
    readonly property string config: StandardPaths.standardLocations(StandardPaths.ConfigLocation)[0]
    readonly property string state: StandardPaths.standardLocations(StandardPaths.StateLocation)[0]
    readonly property string cache: StandardPaths.standardLocations(StandardPaths.CacheLocation)[0]
    readonly property string genericCache: StandardPaths.standardLocations(StandardPaths.GenericCacheLocation)[0]
    readonly property string documents: StandardPaths.standardLocations(StandardPaths.DocumentsLocation)[0]
    readonly property string downloads: StandardPaths.standardLocations(StandardPaths.DownloadLocation)[0]
    readonly property string pictures: StandardPaths.standardLocations(StandardPaths.PicturesLocation)[0]
    readonly property string music: StandardPaths.standardLocations(StandardPaths.MusicLocation)[0]
    readonly property string videos: StandardPaths.standardLocations(StandardPaths.MoviesLocation)[0]
    readonly property string homePath: FileUtils.trimFileProtocol(home)
    readonly property string configPath: FileUtils.trimFileProtocol(config)
    readonly property string statePath: FileUtils.trimFileProtocol(state)
    readonly property string cachePath: FileUtils.trimFileProtocol(cache)
    readonly property string genericCachePath: FileUtils.trimFileProtocol(genericCache)
    readonly property string documentsPath: FileUtils.trimFileProtocol(documents)
    readonly property string downloadsPath: FileUtils.trimFileProtocol(downloads)
    readonly property string picturesPath: FileUtils.trimFileProtocol(pictures)
    readonly property string musicPath: FileUtils.trimFileProtocol(music)
    readonly property string videosPath: FileUtils.trimFileProtocol(videos)

    // Unified Alis-Framework XDG roots ($XDG_{CONFIG,DATA,CACHE,STATE}_HOME/alis-framework)
    readonly property string xdgConfigRoot: {
        const raw = FileUtils.trimFileProtocol(String(Quickshell.env("XDG_CONFIG_HOME") ?? "")).trim()
        if (raw.length > 0)
            return raw.replace(/\/+$/, "")
        return `${root.homePath}/.config`
    }
    readonly property string frameworkConfigRoot: `${root.xdgConfigRoot}/alis-framework`
    readonly property string alisConfigDir: `${root.frameworkConfigRoot}/alis`
    readonly property string companionConfigDir: `${root.frameworkConfigRoot}/alis-companion`
    readonly property string integrationConfigDir: `${root.frameworkConfigRoot}/alis-intergration`
    readonly property string alisFilesConfigPath: `${root.integrationConfigDir}/alis-files.json`
    readonly property string legacyShellConfig: `${root.xdgConfigRoot}/alis`

    readonly property string xdgDataRoot: {
        const raw = FileUtils.trimFileProtocol(String(Quickshell.env("XDG_DATA_HOME") ?? "")).trim()
        if (raw.length > 0)
            return raw.replace(/\/+$/, "")
        return `${root.homePath}/.local/share`
    }
    readonly property string frameworkDataRoot: `${root.xdgDataRoot}/alis-framework`
    readonly property string alisDataDir: `${root.frameworkDataRoot}/alis`
    readonly property string companionDataDir: `${root.frameworkDataRoot}/alis-companion`
    readonly property string integrationDataDir: `${root.frameworkDataRoot}/alis-intergration`

    readonly property string xdgCacheRoot: {
        const raw = FileUtils.trimFileProtocol(String(Quickshell.env("XDG_CACHE_HOME") ?? "")).trim()
        if (raw.length > 0)
            return raw.replace(/\/+$/, "")
        return `${root.homePath}/.cache`
    }
    readonly property string frameworkCacheRoot: `${root.xdgCacheRoot}/alis-framework`
    readonly property string alisCacheDir: `${root.frameworkCacheRoot}/alis`
    readonly property string companionCacheDir: `${root.frameworkCacheRoot}/alis-companion`
    readonly property string integrationCacheDir: `${root.frameworkCacheRoot}/alis-intergration`
    readonly property string nexusCacheDir: `${root.integrationCacheDir}/nexus`

    readonly property string xdgStateRoot: {
        const raw = FileUtils.trimFileProtocol(String(Quickshell.env("XDG_STATE_HOME") ?? "")).trim()
        if (raw.length > 0)
            return raw.replace(/\/+$/, "")
        return `${root.homePath}/.local/state`
    }
    readonly property string frameworkStateRoot: `${root.xdgStateRoot}/alis-framework`
    readonly property string alisStateDir: `${root.frameworkStateRoot}/alis`
    readonly property string companionStateDir: `${root.frameworkStateRoot}/alis-companion`
    readonly property string integrationStateDir: `${root.frameworkStateRoot}/alis-intergration`
    readonly property string nexusStateDir: `${root.integrationStateDir}/nexus`
    readonly property string plannerStateDir: `${root.integrationStateDir}/planner`
    readonly property string localMusicStateDir: `${root.integrationStateDir}/local_music`
    readonly property string clipboardStateDir: `${root.alisStateDir}/clipboard`
    readonly property string alisVenvPath: {
        const envVenv = String(Quickshell.env("ALIS_VENV") || Quickshell.env("ILLOGICAL_IMPULSE_VIRTUAL_ENV") || "").trim()
        if (envVenv.length > 0)
            return FileUtils.trimFileProtocol(envVenv).replace(/\/+$/, "")
        return `${root.alisStateDir}/.venv`
    }
    readonly property string legacyStateUserPath: `${root.statePath}/user`

    // Other dirs used by the shell, without "file://"
    property string assetsPath: Quickshell.shellPath("assets")
    property string scriptPath: Quickshell.shellPath("scripts")
    property string scriptsPath: FileUtils.trimFileProtocol(scriptPath)
    property string stateUserPath: root.alisStateDir
    property string wallpapersPath: Config.options?.wallpapers?.directory || `${Directories.picturesPath}/Wallpapers`
    property string screenshotsPath: Config.options?.regionSelector?.savePath || `${Directories.picturesPath}/Screenshots`
    function expandHome(rawPath: string): string {
        const trimmed = FileUtils.trimFileProtocol(String(rawPath ?? "")).trim()
        if (!trimmed.length)
            return ""
        let expanded = trimmed
        if (expanded === "~")
            expanded = root.homePath
        else if (expanded.startsWith("~/"))
            expanded = root.homePath + expanded.slice(1)
        return expanded.replace(/\/+$/, "")
    }

    // Unified Nexus Vault & Primary Plugin Database (<nexusVault>/.nexus/db)
    readonly property string defaultNexusVaultPath: `${Directories.nexusStateDir}/vault`
    readonly property string nexusVaultPath: {
        void Config.ready
        void Config.revision
        const canonical = root.expandHome(Config.options?.todo?.nexus?.vaultPath ?? "")
        if (canonical.length > 0)
            return canonical
        const legacyZk = root.expandHome(Config.options?.notes?.zettelkasten?.vaultPath ?? "")
        if (legacyZk.length > 0)
            return legacyZk
        const legacyObs = root.expandHome(Config.options?.todo?.obsidian?.vaultPath ?? "")
        if (legacyObs.length > 0)
            return legacyObs
        const cfgDir = root.expandHome(
            String(Config.options?.integrations?.nexus?.configPath ?? "").trim().replace(/\/+\.(obsidian|nexus)\/?$/, "")
        )
        if (cfgDir.length > 0)
            return cfgDir
        return root.defaultNexusVaultPath
    }
    readonly property string nexusDbPath: `${Directories.nexusVaultPath}/.nexus/db`
    readonly property string nexusEventsPath: `${Directories.nexusDbPath}/planner-events.json`
    readonly property string nexusSpacedRepetitionPath: `${Directories.nexusDbPath}/spaced-repetition.json`
    readonly property string nexusExercisesTrackerPath: `${Directories.nexusDbPath}/exercises-tracker.json`
    readonly property string nexusExercisesPhotosPath: `${Directories.nexusDbPath}/exercises-photos`
    readonly property string nexusQuickNotesPath: `${Directories.nexusDbPath}/quick-notes.json`
    readonly property string nexusQuickNotesAttachmentsPath: `${Directories.nexusDbPath}/quick-notes-attachments`
    readonly property string nexusTodoPath: `${Directories.nexusDbPath}/todo.json`

    // Legacy read-only migration paths (no longer written to; data lives in Nexus DB or alis-framework)
    property string persistentStatesPath: `${Directories.alisStateDir}/states.json`
    property string legacyPersistentStatesPath: `${Directories.statePath}/states.json`
    property string eventsPath: `${Directories.legacyStateUserPath}/events.json`
    property string screenTimePath: `${Directories.alisStateDir}/screentime`
    property string generatedMaterialScssPath: `${Directories.alisStateDir}/generated/material_colors.scss`
    property string favicons: `${Directories.cachePath}/media/favicons`
    // User avatar paths — only expose files verified to exist on disk so QML
    // Image loaders never emit "Cannot open: file://..." warnings on fresh users.
    property string userAvatarPathAccountsService: FileUtils.trimFileProtocol(`/var/lib/AccountsService/icons/${SystemInfo.username}`)
    property string userAvatarPathRicersAndWeirdSystems: `${Directories.homePath}/.face`
    property string userAvatarPathRicersAndWeirdSystems2: `${Directories.homePath}/.face.icon`
    readonly property var _userAvatarCandidates: [
        userAvatarPathAccountsService,
        userAvatarPathRicersAndWeirdSystems,
        userAvatarPathRicersAndWeirdSystems2
    ]
    property var _existingAvatarPaths: []
    property bool _avatarProbeQueued: false
    readonly property var userAvatarPaths: _existingAvatarPaths
    readonly property string userAvatarSourcePrimary: avatarSourceAt(0)

    onUserAvatarPathAccountsServiceChanged: refreshUserAvatar()

    function refreshUserAvatar(): void {
        const candidates = root._userAvatarCandidates.filter(p => String(p ?? "").trim().length > 0)
        if (candidates.length === 0) {
            root._existingAvatarPaths = []
            return
        }
        if (avatarProbeProc.running) {
            root._avatarProbeQueued = true
            return
        }
        root._avatarProbeQueued = false
        avatarProbeProc.command = [
            "sh", "-c",
            "for p in \"$@\"; do [ -f \"$p\" ] && [ -r \"$p\" ] && [ -s \"$p\" ] && printf '%s\\n' \"$p\"; done",
            "_"
        ].concat(candidates)
        avatarProbeProc.running = true
    }

    Process {
        id: avatarProbeProc
        stdout: StdioCollector {
            onStreamFinished: {
                const lines = String(text ?? "")
                    .split(/\r?\n/)
                    .map(line => line.trim())
                    .filter(line => line.length > 0)
                root._existingAvatarPaths = lines
            }
        }
        onExited: {
            if (root._avatarProbeQueued) {
                root._avatarProbeQueued = false
                Qt.callLater(root.refreshUserAvatar)
            }
        }
    }
    readonly property string _privateRuntimeDir: {
        const platform = String(Quickshell.env("QT_QPA_PLATFORM") ?? "").split(":")[0]
        const inSilentTest = platform === "offscreen" || platform === "minimal" || Quickshell.env("ALIS_SILENT_TEST_MODE") === "1"
        const xdgRun = FileUtils.trimFileProtocol(String(Quickshell.env("XDG_RUNTIME_DIR") ?? "").trim())
        if (!inSilentTest && xdgRun.length > 0)
            return `${xdgRun}/alis`
        return `${Directories.cachePath}/alis-runtime`
    }
    property string coverArt: `${Directories.cachePath}/media/coverart`
    property string tempImages: `${_privateRuntimeDir}/media/images`
    property string latexOutput: `${Directories.cachePath}/media/latex`
    property string shellConfig: root.alisConfigDir
    property string shellConfigName: "config.json"
    property string shellConfigPath: `${Directories.shellConfig}/${Directories.shellConfigName}`
    property string updateLogPath: `${Directories.alisStateDir}/update.log`
    property string updateStatusPath: `${Directories.alisStateDir}/update-status`
    property string firstRunFilePath: `${Directories.alisStateDir}/first_run.txt`
    property string legacyFirstRunFilePath: `${Directories.legacyStateUserPath}/first_run.txt`
    property string todoPath: `${Directories.legacyStateUserPath}/todo.json`
    property string todoTxtPath: `${Directories.legacyStateUserPath}/todo.txt`
    property string notepadPath: `${Directories.legacyStateUserPath}/notepad.txt`
    property string notesPath: `${Directories.legacyStateUserPath}/notes.txt`
    property string spacedRepetitionPath: `${Directories.legacyStateUserPath}/spaced-repetition.json`
    property string conflictCachePath: `${Directories.cachePath}/conflict-killer`
    property string notificationsPath: `${Directories.alisStateDir}/notifications.json`
    property string batteryHistoryPath: `${Directories.alisStateDir}/battery-health-history.json`
    property string calendarSyncCachePath: `${Directories.plannerStateDir}/calendar-sync-cache.json`
    property string generatedMaterialThemePath: `${Directories.alisStateDir}/generated/colors.json`
    property string generatedPalettePath: `${Directories.alisStateDir}/generated/palette.json`
    property string generatedAppPalettePath: `${Directories.alisStateDir}/generated/app-palette.json`
    property string generatedTerminalPalettePath: `${Directories.alisStateDir}/generated/terminal.json`
    property string generatedThemeMetaPath: `${Directories.alisStateDir}/generated/theme-meta.json`
    property string generatedChromiumThemePath: `${Directories.alisStateDir}/generated/chromium.theme`
    property string generatedWallpaperCategoryPath: `${Directories.alisStateDir}/generated/wallpaper/category.txt`
    property string cliphistDecode: FileUtils.trimFileProtocol(`${_privateRuntimeDir}/media/cliphist`)
    property string screenshotTemp: `${_privateRuntimeDir}/media/screenshot`
    property string wallpaperSwitchScriptPath: `${Directories.scriptsPath}/colors/switchwall.sh`
    property string defaultAiPrompts: Quickshell.shellPath("defaults/ai/prompts")
    property string userAiPrompts: FileUtils.trimFileProtocol(`${Directories.shellConfig}/ai/prompts`)
    property string userActions: FileUtils.trimFileProtocol(`${Directories.shellConfig}/actions`)
    property string aiChats: `${Directories.stateUserPath}/ai/chats`
    property string aiTranslationScriptPath: `${Directories.scriptsPath}/ai/gemini-translate.sh`
    property string recordScriptPath: `${Directories.scriptsPath}/videos/record.sh`

    function shortHomePath(path: string): string {
        const cleaned = FileUtils.trimFileProtocol(path)
        if (cleaned === root.homePath)
            return "~"
        if (cleaned.startsWith(root.homePath + "/"))
            return "~" + cleaned.slice(root.homePath.length)
        return cleaned
    }

    function avatarSourceAt(index: int): string {
        if (index < 0 || index >= userAvatarPaths.length)
            return ""

        const path = String(userAvatarPaths[index] ?? "").trim()
        return path.length > 0 ? `file://${path}` : ""
    }

    function nextAvatarSource(currentSource: string): string {
        const normalized = String(currentSource ?? "").replace(/^file:\/\//, "")

        for (let i = 0; i < userAvatarPaths.length; ++i) {
            if (String(userAvatarPaths[i] ?? "") === normalized)
                return avatarSourceAt(i + 1)
        }

        return userAvatarSourcePrimary
    }
    // Cleanup/bootstrap on init. Keep this ordered: the previous
    // implementation launched 14 detached rm/mkdir processes independently,
    // so cleanup and recreation of the same directory could race each other.
    Component.onCompleted: {
        refreshUserAvatar()
        Quickshell.execDetached([
            "/usr/bin/bash", "-c",
            "rm -rf -- \"$1\" \"$2\" \"$3\"; " +
            "mkdir -p -- \"$4\" \"$5\" \"$6\" \"$7\" \"$8\" \"$9\" \"${10}\" \"${11}\" \"${12}\" \"${13}\" \"${14}\" \"${15}\" \"${16}\" \"${17}\" \"${18}\" \"${19}\" \"${20}\" \"${21}\" \"${23}\" \"${24}\" \"${26}\" && " +
            "chmod 700 -- \"${13}\" \"${14}\" \"${15}\" \"${16}\" \"${18}\" \"${19}\" \"${26}\" 2>/dev/null || true; " +
            "if [ ! -e \"${22}/generated\" ] && [ ! -L \"${22}/generated\" ]; then mkdir -p -- \"${22}\" && ln -sfn \"../../alis-framework/alis/generated\" \"${22}/generated\" 2>/dev/null || true; fi; " +
            "if [ ! -e \"${25}/alis\" ] && [ ! -L \"${25}/alis\" ]; then mkdir -p -- \"${25}\" && ln -sfn \"alis-framework/alis\" \"${25}/alis\" 2>/dev/null || true; fi",
            "_",
            latexOutput,
            cliphistDecode,
            tempImages,
            shellConfig,
            alisStateDir,
            `${alisStateDir}/generated`,
            companionStateDir,
            nexusStateDir,
            localMusicStateDir,
            favicons,
            coverArt,
            latexOutput,
            _privateRuntimeDir,
            tempImages,
            cliphistDecode,
            screenshotTemp,
            aiChats,
            clipboardStateDir,
            plannerStateDir,
            screenTimePath,
            userActions,
            legacyStateUserPath,
            integrationConfigDir,
            alisCacheDir,
            xdgConfigRoot,
            nexusCacheDir
        ])
    }
}
