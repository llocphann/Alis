pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common.functions
import qs.services

/**
 * Keybinds for Niri compositor with Alis shell.
 * Dynamically parses user's ~/.config/niri/config.kdl
 * Falls back to defaults if parsing fails.
 *
 * Read/write support: setBind() and removeBind() write back
 * to the keybinds KDL file via niri-config.py.
 */
Singleton {
    id: root

    // ── Legacy cheatsheet model (parse_niri_keybinds.py) ──────────────────
    property var keybinds: ({
        children: defaultKeybinds
    })

    property bool loaded: false
    property string configPath: ""
    property string errorMessage: ""

    // ── Enriched editor model (niri-config.py get-binds) ──────────────────
    property var allBinds: []
    property var enrichedCategories: []

    // ── Signals for UI feedback ───────────────────────────────────────────
    signal bindSaved(string keyCombo)
    signal bindRemoved(string keyCombo)
    signal bindError(string message)

    // ── Script paths ──────────────────────────────────────────────────────
    readonly property string parserScript: FileUtils.trimFileProtocol(Qt.resolvedUrl("../../scripts/parse_niri_keybinds.py"))
    readonly property string niriConfigScript: FileUtils.trimFileProtocol(Qt.resolvedUrl("../../scripts/niri-config.py"))
    readonly property string nativeDispatchPath: FileUtils.trimFileProtocol(Qt.resolvedUrl("../../scripts/native-dispatch"))

    // Internal: pending key combos tracked for signal emission
    property string _pendingSetCombo: ""
    property string _pendingRemoveCombo: ""
    property bool _reloadQueued: false

    // ── Public API ────────────────────────────────────────────────────────

    function _legacyKeybind(bind): var {
        const parts = String(bind?.key_combo ?? "").split("+").filter(part => part.length > 0)
        if (parts.length === 0)
            return null

        let key = parts[parts.length - 1]
        const mods = parts.slice(0, -1).map(part => part === "Mod" ? "Super" : part)
        if (key.startsWith("XF86Audio")) {
            key = key.replace("XF86Audio", "")
                .replace("RaiseVolume", "Vol+")
                .replace("LowerVolume", "Vol-")
        } else if (key.startsWith("XF86MonBrightness")) {
            key = key.replace("XF86MonBrightness", "Brightness")
                .replace("Up", "+")
                .replace("Down", "-")
        } else if (key.startsWith("XF86")) {
            key = key.replace("XF86", "")
        }

        return {
            mods: mods,
            key: key,
            comment: String(bind?.description ?? bind?.action ?? "")
        }
    }

    function _applyLegacyFromEnriched(result): bool {
        const binds = Array.isArray(result?.binds) ? result.binds : []
        const categories = Array.isArray(result?.categories) ? result.categories : []
        const children = []

        for (const category of categories) {
            const indices = Array.isArray(category?.binds) ? category.binds : []
            const keybinds = []
            for (const rawIndex of indices) {
                const index = Number(rawIndex)
                if (!Number.isInteger(index) || index < 0 || index >= binds.length)
                    continue
                const bind = binds[index]
                if (bind?.commented === true)
                    continue
                const legacy = root._legacyKeybind(bind)
                if (legacy)
                    keybinds.push(legacy)
            }
            if (keybinds.length > 0) {
                children.push({
                    name: String(category?.name ?? "Other"),
                    children: [{ keybinds: keybinds }]
                })
            }
        }

        if (children.length === 0)
            return false

        root.keybinds = { children: children }
        root.configPath = String(result?.config_file ?? "")
        root.loaded = true
        return true
    }

    function _runLegacyFallback(): void {
        if (!keybindParser.running)
            keybindParser.running = true
    }

    function reload(): void {
        if (enrichedBindsLoader.running) {
            root._reloadQueued = true
            return
        }
        enrichedBindsLoader.running = true
    }

    function setBind(keyCombo: string, action: string, options: string, oldKeyCombo = ""): void {
        if (setBindProcess.running) {
            console.warn("[NiriKeybinds] setBind: process already running, ignoring")
            return
        }
        root._pendingSetCombo = keyCombo
        const args = [root.nativeDispatchPath, "niri", "set-bind", keyCombo, action]
        if (options && options.length > 0)
            args.push("--options", options)
        if (oldKeyCombo && oldKeyCombo.length > 0 && oldKeyCombo !== keyCombo)
            args.push("--replace", oldKeyCombo)
        setBindProcess.command = args
        setBindProcess.running = true
    }

    function removeBind(keyCombo: string): void {
        if (removeBindProcess.running) {
            console.warn("[NiriKeybinds] removeBind: process already running, ignoring")
            return
        }
        root._pendingRemoveCombo = keyCombo
        removeBindProcess.command = [root.nativeDispatchPath, "niri", "remove-bind", keyCombo]
        removeBindProcess.running = true
    }

    // ── Legacy keybind parser (cheatsheet) ───────────────────────────────
    Process {
        id: keybindParser
        command: ["/usr/bin/python3", root.parserScript]

        stdout: StdioCollector {
            id: keybindCollector
        }

        onExited: (exitCode, exitStatus) => {
            const output = keybindCollector.text?.trim() ?? ""
            if (exitCode === 0 && output.length > 0) {
                try {
                    const result = JSON.parse(output)
                    if (!result) {
                        console.warn("[NiriKeybinds] Empty result, using defaults")
                        return
                    }
                    if (result.error) {
                        console.warn("[NiriKeybinds] Parser error:", result.error)
                        root.errorMessage = result.error
                    } else if (result.children && result.children.length > 0) {
                        root.keybinds = result
                        root.configPath = result.configPath ?? ""
                        root.loaded = true
                        console.info("[NiriKeybinds] Loaded", result.children.length, "categories from", root.configPath)
                    } else {
                        console.warn("[NiriKeybinds] No keybinds found, using defaults")
                    }
                } catch (e) {
                    console.warn("[NiriKeybinds] JSON parse error, using defaults:", e)
                    root.errorMessage = "Failed to parse keybinds"
                }
            } else if (exitCode !== 0) {
                console.warn("[NiriKeybinds] Parser failed (exit", exitCode + "), using defaults")
                root.errorMessage = "Parser script failed"
            } else {
                console.info("[NiriKeybinds] No output from parser, using defaults")
            }
        }
    }

    // ── Enriched binds loader (niri-config.py get-binds) ─────────────────
    Process {
        id: enrichedBindsLoader
        command: [root.nativeDispatchPath, "niri", "get-binds"]
        running: false

        stdout: StdioCollector {
            id: enrichedCollector
        }

        onExited: (exitCode, exitStatus) => {
            const output = enrichedCollector.text?.trim() ?? ""
            if (exitCode === 0 && output.length > 0) {
                try {
                    const result = JSON.parse(output)
                    if (!result) {
                        console.warn("[NiriKeybinds] get-binds: empty result")
                        return
                    }
                    if (result.error) {
                        console.warn("[NiriKeybinds] get-binds error:", result.error)
                    } else {
                        root.allBinds = result.binds ?? []
                        root.enrichedCategories = result.categories ?? []
                        if (!root._applyLegacyFromEnriched(result))
                            root._runLegacyFallback()
                        console.info("[NiriKeybinds] get-binds loaded", root.allBinds.length, "binds")
                    }
                } catch (e) {
                    console.warn("[NiriKeybinds] get-binds JSON parse error:", e)
                    root._runLegacyFallback()
                }
            } else if (exitCode !== 0) {
                console.warn("[NiriKeybinds] get-binds failed (exit", exitCode + "), falling back to legacy parser")
                root._runLegacyFallback()
            }
            if (root._reloadQueued) {
                root._reloadQueued = false
                Qt.callLater(() => {
                    if (!enrichedBindsLoader.running)
                        enrichedBindsLoader.running = true
                })
            }
        }
    }

    // ── setBind process ───────────────────────────────────────────────────
    Process {
        id: setBindProcess
        running: false

        stdout: StdioCollector {
            id: setBindCollector
        }

        onExited: (exitCode, exitStatus) => {
            const output = setBindCollector.text?.trim() ?? ""
            const combo = root._pendingSetCombo
            root._pendingSetCombo = ""
            if (exitCode === 0) {
                try {
                    const result = output.length > 0 ? JSON.parse(output) : {}
                    if (result.success !== false) {
                        console.info("[NiriKeybinds] setBind succeeded:", combo)
                        root.reload()
                        root.bindSaved(combo)
                    } else {
                        const msg = result.error ?? "set-bind returned failure"
                        console.warn("[NiriKeybinds] setBind failed:", msg)
                        root.errorMessage = msg
                        root.bindError(msg)
                    }
                } catch (e) {
                    // Exit 0 but non-JSON output — treat as success
                    console.info("[NiriKeybinds] setBind succeeded (no JSON):", combo)
                    root.reload()
                    root.bindSaved(combo)
                }
            } else {
                const msg = output.length > 0 ? output : ("set-bind exited " + exitCode)
                console.warn("[NiriKeybinds] setBind failed:", msg)
                root.errorMessage = msg
                root.bindError(msg)
            }
        }
    }

    // ── removeBind process ────────────────────────────────────────────────
    Process {
        id: removeBindProcess
        running: false

        stdout: StdioCollector {
            id: removeBindCollector
        }

        onExited: (exitCode, exitStatus) => {
            const output = removeBindCollector.text?.trim() ?? ""
            const combo = root._pendingRemoveCombo
            root._pendingRemoveCombo = ""
            if (exitCode === 0) {
                try {
                    const result = output.length > 0 ? JSON.parse(output) : {}
                    if (result.success !== false) {
                        console.info("[NiriKeybinds] removeBind succeeded:", combo)
                        root.reload()
                        root.bindRemoved(combo)
                    } else {
                        const msg = result.error ?? "remove-bind returned failure"
                        console.warn("[NiriKeybinds] removeBind failed:", msg)
                        root.errorMessage = msg
                        root.bindError(msg)
                    }
                } catch (e) {
                    // Exit 0 but non-JSON output — treat as success
                    console.info("[NiriKeybinds] removeBind succeeded (no JSON):", combo)
                    root.reload()
                    root.bindRemoved(combo)
                }
            } else {
                const msg = output.length > 0 ? output : ("remove-bind exited " + exitCode)
                console.warn("[NiriKeybinds] removeBind failed:", msg)
                root.errorMessage = msg
                root.bindError(msg)
            }
        }
    }

    // ── File watchers ─────────────────────────────────────────────────────
    FileView {
        id: configWatcher
        path: Quickshell.env("HOME") + "/.config/niri/config.kdl"
        watchChanges: true
        printErrors: false

        onFileChanged: {
            reloadDebounce.restart()
        }
    }

    FileView {
        id: bindsWatcher
        path: Quickshell.env("HOME") + "/.config/niri/config.d/70-binds.kdl"
        watchChanges: true
        printErrors: false

        onFileChanged: reloadDebounce.restart()
    }

    FileView {
        id: userExtraWatcher
        path: Quickshell.env("HOME") + "/.config/niri/config.d/90-user-extra.kdl"
        watchChanges: true
        printErrors: false

        onFileChanged: reloadDebounce.restart()
    }

    Timer {
        id: reloadDebounce
        interval: 300
        repeat: false
        onTriggered: {
            console.info("[NiriKeybinds] Config changed, reloading...")
            root.reload()
        }
    }

    Component.onCompleted: {
        reload()
    }

    // ── Default keybinds (fallback for cheatsheet) ────────────────────────
    readonly property var defaultKeybinds: [
        {
            name: "System",
            children: [{ keybinds: [
                { mods: ["Super"], key: "Tab", comment: "Niri Overview" },
                { mods: ["Super", "Ctrl", "Shift"], key: "E", comment: "Quit Niri" },
                { mods: ["Super"], key: "Escape", comment: "Toggle shortcuts inhibit" },
                { mods: ["Super", "Alt"], key: "O", comment: "Power off monitors" }
            ]}]
        },
        {
            name: "Alis Shell",
            children: [{ keybinds: [
                { mods: ["Super"], key: "Space", comment: "Alis Overview" },
                { mods: ["Super"], key: "V", comment: "Clipboard" },
                { mods: ["Super"], key: "Comma", comment: "Settings" },
                { mods: ["Super", "Alt"], key: "Comma", comment: "Companion Chatbox" },
                { mods: ["Super", "Alt"], key: "Space", comment: "Companion Voice" },
                { mods: ["Super", "Shift"], key: "Escape", comment: "Companion Panic Stop" },
                { mods: ["Super"], key: "Slash", comment: "Cheatsheet" },
                { mods: ["Super", "Alt"], key: "L", comment: "Lock Screen" },
                { mods: ["Ctrl", "Alt"], key: "T", comment: "Wallpaper Selector" },
                { mods: ["Super", "Alt"], key: "W", comment: "Cycle panel style" },
                { mods: ["Super", "Shift"], key: "Q", comment: "Session dialog" }
            ]}]
        },
        {
            name: "Window Switcher",
            children: [{ keybinds: [
                { mods: ["Alt"], key: "Tab", comment: "Next window" },
                { mods: ["Alt", "Shift"], key: "Tab", comment: "Previous window" }
            ]}]
        },
        {
            name: "Region Tools",
            children: [{ keybinds: [
                { mods: ["Super", "Shift"], key: "S", comment: "Screenshot region" },
                { mods: ["Ctrl", "Shift"], key: "S", comment: "Snip menu" },
                { mods: ["Super", "Shift"], key: "R", comment: "Record region (with audio)" },
                { mods: ["Super", "Shift"], key: "X", comment: "OCR region" },
                { mods: ["Super", "Shift"], key: "A", comment: "Reverse image search" },
                { mods: ["Super", "Shift"], key: "C", comment: "Color picker" }
            ]}]
        },
        {
            name: "Applications",
            children: [{ keybinds: [
                { mods: ["Super"], key: "T", comment: "Terminal" },
                { mods: ["Super", "Shift"], key: "T", comment: "Terminal (new window)" },
                { mods: ["Super"], key: "Return", comment: "Terminal" },
                { mods: ["Super", "Shift"], key: "Return", comment: "Terminal (new window)" },
                { mods: ["Super"], key: "E", comment: "File manager" },
                { mods: ["Super", "Shift"], key: "E", comment: "File manager (new window)" },
                { mods: ["Super"], key: "W", comment: "Browser" },
                { mods: ["Super", "Shift"], key: "W", comment: "Browser (new window)" },
                { mods: ["Super"], key: "O", comment: "Nexus" },
                { mods: ["Super", "Shift"], key: "O", comment: "Nexus (window)" },
                { mods: ["Super"], key: "M", comment: "Local Music" },
                { mods: ["Super", "Shift"], key: "M", comment: "Local Music (window)" },
                { mods: ["Super"], key: "G", comment: "Exercises Tracker" },
                { mods: ["Super", "Shift"], key: "G", comment: "Exercises Tracker (window)" },
                { mods: ["Super"], key: "U", comment: "Spaced Repetition" },
                { mods: ["Super", "Shift"], key: "U", comment: "Spaced Repetition (window)" },
                { mods: ["Super"], key: "P", comment: "Planner" },
                { mods: ["Super", "Shift"], key: "P", comment: "Planner (window)" }
            ]}]
        },
        {
            name: "Window Management",
            children: [{ keybinds: [
                { mods: ["Super"], key: "Q", comment: "Close window" },
                { mods: ["Super"], key: "D", comment: "Maximize column" },
                { mods: ["Super"], key: "F", comment: "Fullscreen" },
                { mods: ["Super"], key: "A", comment: "Toggle floating" },
                { mods: ["Super", "Shift"], key: "V", comment: "Switch float/tile focus" },
                { mods: ["Super"], key: "[", comment: "Consume/expel left" },
                { mods: ["Super"], key: "]", comment: "Consume/expel right" }
            ]}]
        },
        {
            name: "Layout",
            children: [{ keybinds: [
                { mods: ["Super"], key: "R", comment: "Cycle column width" },
                { mods: ["Super", "Ctrl"], key: "R", comment: "Reset window height" },
                { mods: ["Super"], key: "C", comment: "Center column" }
            ]}]
        },
        {
            name: "Resize",
            children: [{ keybinds: [
                { mods: ["Super"], key: "-", comment: "Shrink column 10%" },
                { mods: ["Super"], key: "=", comment: "Grow column 10%" },
                { mods: ["Super", "Shift"], key: "-", comment: "Shrink window 10%" },
                { mods: ["Super", "Shift"], key: "=", comment: "Grow window 10%" }
            ]}]
        },
        {
            name: "Focus",
            children: [{ keybinds: [
                { mods: ["Super"], key: "←/→/↑/↓", comment: "Focus direction" },
                { mods: ["Super"], key: "H/J/K/L", comment: "Focus (vim)" },
                { mods: ["Super"], key: "Home", comment: "Focus first column" },
                { mods: ["Super"], key: "End", comment: "Focus last column" }
            ]}]
        },
        {
            name: "Move Windows",
            children: [{ keybinds: [
                { mods: ["Super", "Shift"], key: "←/→/↑/↓", comment: "Move direction" },
                { mods: ["Super", "Shift"], key: "H/J/K/L", comment: "Move (vim)" },
                { mods: ["Super", "Ctrl"], key: "Home", comment: "Move to first" },
                { mods: ["Super", "Ctrl"], key: "End", comment: "Move to last" }
            ]}]
        },
        {
            name: "Monitors",
            children: [{ keybinds: [
                { mods: ["Super", "Ctrl"], key: "←/→/↑/↓", comment: "Focus monitor" },
                { mods: ["Super", "Ctrl", "Shift"], key: "←/→/↑/↓", comment: "Move to monitor" }
            ]}]
        },
        {
            name: "Workspaces",
            children: [{ keybinds: [
                { mods: ["Super"], key: "1-9", comment: "Focus workspace" },
                { mods: ["Super", "Ctrl"], key: "1-9", comment: "Move to workspace" },
                { mods: ["Super"], key: "PgUp/PgDn", comment: "Workspace up/down" }
            ]}]
        },
        {
            name: "Screenshots",
            children: [{ keybinds: [
                { mods: [], key: "Print", comment: "Screenshot (select)" },
                { mods: ["Ctrl"], key: "Print", comment: "Screenshot screen" },
                { mods: ["Alt"], key: "Print", comment: "Screenshot window" }
            ]}]
        },
        {
            name: "Media",
            children: [{ keybinds: [
                { mods: [], key: "Vol+", comment: "Volume up" },
                { mods: [], key: "Vol-", comment: "Volume down" },
                { mods: [], key: "Mute", comment: "Mute audio" },
                { mods: ["Ctrl", "Super"], key: "Space", comment: "Play/Pause" },
                { mods: ["Super", "Alt"], key: "N", comment: "Next track" },
                { mods: ["Super", "Alt"], key: "P", comment: "Previous track" }
            ]}]
        }
    ]
}
