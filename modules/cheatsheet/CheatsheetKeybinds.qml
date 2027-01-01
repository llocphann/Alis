pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import qs.services
import qs.services.deferred
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

StyledFlickable {
    id: root
    objectName: "cheatsheetKeybinds"

    // ── Data sources ────────────────────────────────────────────────────────
    readonly property var keybinds: CompositorService.isHyprland ? HyprlandKeybinds.keybinds : NiriKeybinds.keybinds
    readonly property var categories: keybinds?.children ?? []
    readonly property bool hasEnrichedData: !CompositorService.isHyprland && (NiriKeybinds.enrichedCategories?.length ?? 0) > 0
    property bool canEdit: CompositorService.isNiri

    property string searchText: ""
    property string selectedCategory: "all" // "all" | <category name> | "disabled"
    property bool addKeybindExpanded: false
    property string _pendingAddActionText: ""
    property bool _pendingAddFocus: false
    property string expandedRowKey: ""
    property string expandedRowMode: "" // "" | "editing" | "confirmDelete"

    // Recorder tracking (exposed to Cheatsheet.qml so Ctrl+Tab / Escape coordinate cleanly)
    property var _activeRecorder: null
    readonly property bool capturingKey: _activeRecorder !== null

    function cancelRecording(): void {
        if (root._activeRecorder && typeof root._activeRecorder.stopRecording === "function")
            root._activeRecorder.stopRecording()
        root._activeRecorder = null
    }

    // ── Status feedback banner ──────────────────────────────────────────────
    property string _statusMsg: ""
    property string _statusType: "" // "saved" | "removed" | "error"
    property bool _statusVisible: false
    property string _pendingFormSource: "" // "" | "add" | "edit"

    // ── Stepped solid tonal surface hierarchy anchored on colLayer1Base ─────
    readonly property bool isDarkSurface: Qt.color(Appearance.colors.colLayer1Base).hslLightness < 0.52
    readonly property real tonalDir: Qt.color(Appearance.colors.colLayer1Base).hslLightness > 0.86 ? -1 : 1
    readonly property color colCardBase: Appearance.colors.colLayer1Base
    readonly property color colSurfaceL1: ColorUtils.tonalStep(colCardBase, tonalDir * 0.022, 1.06)
    readonly property color colSurfaceL2: ColorUtils.tonalStep(colCardBase, tonalDir * 0.044, 1.08)
    readonly property color colSurfaceL2Hover: ColorUtils.tonalStep(colCardBase, tonalDir * 0.068, 1.10)
    readonly property color colRowHover: ColorUtils.tonalStep(colCardBase, tonalDir * 0.032, 1.06)
    readonly property color colBorderSubtle: Qt.alpha(Appearance.colors.colOutlineVariant, isDarkSurface ? 0.24 : 0.30)
    readonly property color colPillSelected: Appearance.colors.colPrimaryContainer
    readonly property color colPillSelectedHover: Appearance.colors.colPrimaryContainerHover
    readonly property color colPillSelectedInk: ColorUtils.ensureReadable(
        Appearance.colors.colOnPrimaryContainer,
        ColorUtils.compositeOver(colPillSelected, colCardBase),
        5.0
    )

    readonly property bool narrowMode: width > 0 && width < 640

    property var keyBlacklist: ["Super_L"]
    property var keySubstitutions: ({
        "Mod": "󰖳", "Super": "󰖳",
        "mouse_up": "Scroll ↓", "mouse_down": "Scroll ↑",
        "mouse:272": "LMB", "mouse:273": "RMB", "mouse:275": "MouseBack",
        "Slash": "/", "Backslash": "\\", "Hash": "#", "Return": "↵", "Escape": "Esc",
        "Comma": ",", "Period": ".", "Semicolon": ";", "Apostrophe": "'",
        "Minus": "-", "Equal": "=", "Grave": "`",
        "BracketLeft": "[", "BracketRight": "]",
        "Left": "←", "Right": "→", "Up": "↑", "Down": "↓",
        "Page_Up": "PgUp", "Page_Down": "PgDn", "Home": "Home", "End": "End",
        "BackSpace": "⌫", "Delete": "Del", "Space": "Space",
        "XF86AudioRaiseVolume": "Vol+", "XF86AudioLowerVolume": "Vol-",
        "XF86AudioMute": "Mute", "XF86AudioMicMute": "MicMute",
        "XF86AudioPlay": "Play", "XF86AudioPause": "Pause",
        "XF86AudioNext": "Next", "XF86AudioPrev": "Prev",
        "XF86MonBrightnessUp": "Bright+", "XF86MonBrightnessDown": "Bright-",
        "XF86Favorites": "Favorites"
    })

    readonly property var quickSystemActions: [
        { label: Translation.tr("App Launcher (Spotlight)"), icon: "apps", action: 'spawn "qs" "-c" "alis" "ipc" "call" "search" "toggle"' },
        { label: Translation.tr("Alis Nexus"), icon: "hub", action: 'spawn "alis" "nexus" "toggle"' },
        { label: Translation.tr("Alis Nexus (Window)"), icon: "open_in_new", action: 'spawn "alis" "nexus" "openWindow"' },
        { label: Translation.tr("Alis Local Music"), icon: "library_music", action: 'spawn "alis" "local-music" "toggle"' },
        { label: Translation.tr("Alis Local Music (Window)"), icon: "open_in_new", action: 'spawn "alis" "local-music" "openWindow"' },
        { label: Translation.tr("Alis Exercises Tracker"), icon: "fitness_center", action: 'spawn "alis" "exercises-tracker" "toggle"' },
        { label: Translation.tr("Alis Exercises Tracker (Window)"), icon: "open_in_new", action: 'spawn "alis" "exercises-tracker" "openWindow"' },
        { label: Translation.tr("Alis Spaced Repetition"), icon: "school", action: 'spawn "alis" "spaced-repetition" "toggle"' },
        { label: Translation.tr("Alis Spaced Repetition (Window)"), icon: "open_in_new", action: 'spawn "alis" "spaced-repetition" "openWindow"' },
        { label: Translation.tr("Alis Planner"), icon: "calendar_month", action: 'spawn "alis" "planner" "toggle"' },
        { label: Translation.tr("Alis Planner (Window)"), icon: "open_in_new", action: 'spawn "alis" "planner" "openWindow"' },
        { label: Translation.tr("Open Settings"), icon: "settings", action: 'spawn "qs" "-c" "alis" "ipc" "call" "settings" "open"' },
        { label: Translation.tr("Region Screenshot"), icon: "screenshot_region", action: 'spawn "qs" "-c" "alis" "ipc" "call" "region" "screenshot"' },
        { label: Translation.tr("Full Screen Screenshot"), icon: "photo_camera", action: "screenshot-screen" },
        { label: Translation.tr("Region OCR"), icon: "document_scanner", action: 'spawn "qs" "-c" "alis" "ipc" "call" "region" "ocr"' },
        { label: Translation.tr("Clipboard History"), icon: "content_paste", action: 'spawn "qs" "-c" "alis" "ipc" "call" "clipboard" "toggle"' },
        { label: Translation.tr("Toggle Overview"), icon: "grid_view", action: "toggle-overview" },
        { label: Translation.tr("Close Focused Window"), icon: "close", action: "close-window" },
        { label: Translation.tr("Maximize Column"), icon: "fullscreen", action: "maximize-column" },
        { label: Translation.tr("Fullscreen Window"), icon: "aspect_ratio", action: "fullscreen-window" },
        { label: Translation.tr("Toggle Floating"), icon: "picture_in_picture_alt", action: "toggle-window-floating" },
        { label: Translation.tr("Lock Screen"), icon: "lock", action: 'spawn "qs" "-c" "alis" "ipc" "call" "lock" "activate"' }
    ]

    // ── Key combo & Niri mapping helpers ────────────────────────────────────
    function detectPickerModeForAction(rawAction: string): string {
        const trimmed = String(rawAction ?? "").trim()
        if (!trimmed)
            return "app"
        if (AppLauncher.resolveShortcutAppInfo(trimmed) !== null)
            return "app"
        for (let i = 0; i < root.quickSystemActions.length; i++) {
            if (root.quickSystemActions[i].action === trimmed)
                return "quick"
        }
        return "manual"
    }

    function parseComboParts(combo: string): var {
        const raw = String(combo ?? "").trim()
        if (!raw)
            return { mods: [], key: "" }
        const parts = raw.split("+").map(p => p.trim()).filter(p => p.length > 0)
        if (parts.length === 0)
            return { mods: [], key: "" }
        const knownMods = { "Mod": true, "Super": true, "Ctrl": true, "Control": true, "Shift": true, "Alt": true, "ISO_Level3_Shift": true }
        if (parts.length === 1) {
            return knownMods[parts[0]]
                ? { mods: [parts[0]], key: "" }
                : { mods: [], key: parts[0] }
        }
        const last = parts[parts.length - 1]
        if (knownMods[last])
            return { mods: parts, key: "" }
        return {
            mods: parts.slice(0, parts.length - 1),
            key: last
        }
    }

    function normalizeModToken(mod: string): string {
        const low = String(mod ?? "").trim().toLowerCase()
        if (low === "mod" || low === "super" || low === "meta") return "Mod"
        if (low === "ctrl" || low === "control") return "Ctrl"
        if (low === "shift") return "Shift"
        if (low === "alt") return "Alt"
        return String(mod ?? "").trim()
    }

    function composeCombo(modsList, keyName: string): string {
        const canonicalOrder = ["Mod", "Ctrl", "Shift", "Alt"]
        const seen = {}
        const normalized = []
        for (let i = 0; i < (modsList?.length ?? 0); i++) {
            const m = root.normalizeModToken(modsList[i])
            if (m && !seen[m]) {
                seen[m] = true
                normalized.push(m)
            }
        }
        const ordered = []
        for (let i = 0; i < canonicalOrder.length; i++) {
            if (seen[canonicalOrder[i]])
                ordered.push(canonicalOrder[i])
        }
        for (let i = 0; i < normalized.length; i++) {
            if (canonicalOrder.indexOf(normalized[i]) < 0)
                ordered.push(normalized[i])
        }
        const cleanKey = String(keyName ?? "").trim()
        if (cleanKey.length > 0)
            ordered.push(cleanKey)
        return ordered.join("+")
    }

    function qtKeyToNiriName(key: int, text: string): string {
        // Ignore standalone modifier keys
        if (key === Qt.Key_Control || key === Qt.Key_Shift || key === Qt.Key_Alt
                || key === Qt.Key_Meta || key === Qt.Key_Super_L || key === Qt.Key_Super_R
                || key === Qt.Key_AltGr || key === Qt.Key_CapsLock
                || key === Qt.Key_NumLock || key === Qt.Key_ScrollLock
                || key === Qt.Key_Hyper_L || key === Qt.Key_Hyper_R)
            return ""

        if (key >= Qt.Key_A && key <= Qt.Key_Z)
            return String.fromCharCode(65 + (key - Qt.Key_A))
        if (key >= Qt.Key_0 && key <= Qt.Key_9)
            return String.fromCharCode(48 + (key - Qt.Key_0))
        if (key >= Qt.Key_F1 && key <= Qt.Key_F24)
            return "F" + String(1 + (key - Qt.Key_F1))

        switch (key) {
            case Qt.Key_Exclam: return "1"
            case Qt.Key_At: return "2"
            case Qt.Key_NumberSign: return "3"
            case Qt.Key_Dollar: return "4"
            case Qt.Key_Percent: return "5"
            case Qt.Key_AsciiCircum: return "6"
            case Qt.Key_Ampersand: return "7"
            case Qt.Key_Asterisk: return "8"
            case Qt.Key_ParenLeft: return "9"
            case Qt.Key_ParenRight: return "0"
            case Qt.Key_Return:
            case Qt.Key_Enter: return "Return"
            case Qt.Key_Tab:
            case Qt.Key_Backtab: return "Tab"
            case Qt.Key_Space: return "Space"
            case Qt.Key_Backspace: return "BackSpace"
            case Qt.Key_Delete: return "Delete"
            case Qt.Key_Insert: return "Insert"
            case Qt.Key_Home: return "Home"
            case Qt.Key_End: return "End"
            case Qt.Key_PageUp: return "Page_Up"
            case Qt.Key_PageDown: return "Page_Down"
            case Qt.Key_Left: return "Left"
            case Qt.Key_Right: return "Right"
            case Qt.Key_Up: return "Up"
            case Qt.Key_Down: return "Down"
            case Qt.Key_Print: return "Print"
            case Qt.Key_Pause: return "Pause"
            case Qt.Key_Menu: return "Menu"
            case Qt.Key_Slash:
            case Qt.Key_Question: return "Slash"
            case Qt.Key_Backslash:
            case Qt.Key_Bar: return "Backslash"
            case Qt.Key_Comma:
            case Qt.Key_Less: return "Comma"
            case Qt.Key_Period:
            case Qt.Key_Greater: return "Period"
            case Qt.Key_Minus:
            case Qt.Key_Underscore: return "Minus"
            case Qt.Key_Equal:
            case Qt.Key_Plus: return "Equal"
            case Qt.Key_BracketLeft:
            case Qt.Key_BraceLeft: return "BracketLeft"
            case Qt.Key_BracketRight:
            case Qt.Key_BraceRight: return "BracketRight"
            case Qt.Key_Semicolon:
            case Qt.Key_Colon: return "Semicolon"
            case Qt.Key_Apostrophe:
            case Qt.Key_QuoteDbl: return "Apostrophe"
            case Qt.Key_QuoteLeft:
            case Qt.Key_AsciiTilde: return "Grave"
            case Qt.Key_VolumeUp: return "XF86AudioRaiseVolume"
            case Qt.Key_VolumeDown: return "XF86AudioLowerVolume"
            case Qt.Key_VolumeMute: return "XF86AudioMute"
            case Qt.Key_MediaPlay:
            case Qt.Key_MediaTogglePlayPause: return "XF86AudioPlay"
            case Qt.Key_MediaNext: return "XF86AudioNext"
            case Qt.Key_MediaPrevious: return "XF86AudioPrev"
            case Qt.Key_MonBrightnessUp: return "XF86MonBrightnessUp"
            case Qt.Key_MonBrightnessDown: return "XF86MonBrightnessDown"
            default: break
        }
        const t = String(text ?? "").trim()
        if (t.length === 1 && /^[a-zA-Z0-9]$/.test(t))
            return t.toUpperCase()
        return ""
    }

    function canonicalComboKey(combo: string): string {
        const parsed = root.parseComboParts(combo)
        if (!parsed.key)
            return ""
        return root.composeCombo(parsed.mods, parsed.key).toLowerCase()
    }

    function findConflict(combo: string, ignoreCombo = ""): var {
        const targetKey = root.canonicalComboKey(combo)
        if (!targetKey)
            return null
        const ignoreKey = root.canonicalComboKey(ignoreCombo)
        if (ignoreKey && targetKey === ignoreKey)
            return null
        const binds = NiriKeybinds.allBinds ?? []
        for (let i = 0; i < binds.length; i++) {
            const b = binds[i]
            if (!b || b.commented)
                continue
            if (root.canonicalComboKey(b.key_combo ?? "") === targetKey) {
                return {
                    combo: String(b.key_combo ?? combo),
                    description: String(b.description ?? b.action ?? combo)
                }
            }
        }
        return null
    }

    function jumpToConflict(combo: string): void {
        root.cancelRecording()
        root.addKeybindExpanded = false
        root.expandedRowKey = ""
        root.expandedRowMode = ""
        root.selectedCategory = "all"
        root.searchText = combo
        searchField.text = combo
        root.contentY = 0
    }

    function getCategoryIcon(name: string): string {
        const icons = {
            "System": "settings_power",
            "System & Session": "settings_power",
            "ii Shell": "auto_awesome",
            "Alis Shell": "auto_awesome",
            "Window Switcher": "swap_horiz",
            "Screenshots": "screenshot_region",
            "Applications": "apps",
            "Window Management": "web_asset",
            "Focus": "center_focus_strong",
            "Move Windows": "open_with",
            "Workspaces": "grid_view",
            "Workspace Navigation": "swap_vert",
            "Workspaces & Monitors": "grid_view",
            "Media": "volume_up",
            "Media & Brightness": "volume_up",
            "Brightness": "light_mode",
            "Layout": "dashboard_customize",
            "Layout & Resize": "dashboard_customize",
            "Resize": "photo_size_select_large",
            "Monitors": "monitor",
            "Region Tools": "screenshot_region",
            "Disabled": "do_not_disturb_on",
            "Other": "more_horiz"
        }
        return icons[name] ?? "keyboard"
    }

    // ── Layered Escape & Focus API ──────────────────────────────────────────
    function handleEscape(): bool {
        if (root.capturingKey) {
            root.cancelRecording()
            return true
        }
        if (root.expandedRowKey.length > 0) {
            root.expandedRowKey = ""
            root.expandedRowMode = ""
            return true
        }
        if (root.addKeybindExpanded) {
            root.addKeybindExpanded = false
            return true
        }
        if (root.searchText.length > 0 || root.selectedCategory !== "all") {
            root.searchText = ""
            searchField.text = ""
            root.selectedCategory = "all"
            return true
        }
        return false
    }

    function focusPrimarySurface(): void {
        if (root.addKeybindExpanded) {
            if (addDrawerLoader.item)
                addDrawerLoader.item.comboInput.focusInput()
            else
                root._pendingAddFocus = true
        } else {
            root.forceActiveFocus()
        }
    }

    // ── Pending shortcut handoff from DefaultApps / Autostart ───────────────
    function _consumePendingShortcut(): void {
        const pendingAct = String(AppLauncher.pendingShortcutAction ?? "").trim()
        if (!pendingAct)
            return
        root.expandedRowKey = ""
        root.expandedRowMode = ""
        root.addKeybindExpanded = true
        if (addDrawerLoader.item) {
            addDrawerLoader.item.actionBuilder.actionText = pendingAct
            addDrawerLoader.item.actionBuilder.pickerMode = "app"
        } else {
            root._pendingAddActionText = pendingAct
        }
        const label = String(AppLauncher.pendingShortcutLabel ?? "").trim()
        root._statusMsg = label
            ? (Translation.tr("Selected application for shortcut: ") + label + " — " + Translation.tr("enter a key combination below."))
            : Translation.tr("Action pre-filled — enter a key combination below.")
        root._statusType = "saved"
        root._statusVisible = true
        statusHideTimer.stop()
        AppLauncher.clearPendingShortcut()
        root.contentY = 0
        Qt.callLater(() => {
            if (addDrawerLoader.item)
                addDrawerLoader.item.comboInput.focusInput()
            else
                root._pendingAddFocus = true
        })
    }

    Component.onCompleted: {
        if (!AppLauncher.discoveryLoaded && !AppLauncher.discoveryLoading)
            AppLauncher.refreshDiscovery()
        root._consumePendingShortcut()
    }

    Connections {
        target: AppLauncher
        function onPendingShortcutActionChanged(): void {
            root._consumePendingShortcut()
        }
        function on_ShortcutRequestNonceChanged(): void {
            root._consumePendingShortcut()
        }
    }

    Connections {
        target: NiriKeybinds
        function onBindSaved(keyCombo): void {
            if (root._pendingFormSource === "add") {
                if (addDrawerLoader.item) {
                    addDrawerLoader.item.comboInput.comboText = ""
                    addDrawerLoader.item.actionBuilder.actionText = ""
                    addDrawerLoader.item.actionBuilder.optionsText = ""
                    addDrawerLoader.item.actionBuilder.pickerMode = "app"
                }
                root._pendingAddActionText = ""
                root._pendingAddFocus = false
                root.addKeybindExpanded = false
            } else if (root._pendingFormSource === "edit") {
                root.expandedRowKey = ""
                root.expandedRowMode = ""
            }
            root._pendingFormSource = ""
            root._statusMsg = Translation.tr("Saved: ") + keyCombo
            root._statusType = "saved"
            root._statusVisible = true
            statusHideTimer.restart()
        }
        function onBindRemoved(keyCombo): void {
            root._pendingFormSource = ""
            root._statusMsg = Translation.tr("Disabled: ") + keyCombo
            root._statusType = "removed"
            root._statusVisible = true
            statusHideTimer.restart()
        }
        function onBindError(message): void {
            root._pendingFormSource = ""
            root._statusMsg = message
            root._statusType = "error"
            root._statusVisible = true
            statusHideTimer.stop()
        }
    }

    Timer {
        id: statusHideTimer
        interval: 3200
        repeat: false
        onTriggered: root._statusVisible = false
    }

    // ── Balanced categories (unfiltered & filtered) ─────────────────────────
    readonly property var _unfilteredEnrichedGroups: {
        const rawCats = root.hasEnrichedData ? (NiriKeybinds.enrichedCategories ?? []) : []
        const allBinds = NiriKeybinds.allBinds ?? []
        if (rawCats.length === 0)
            return []

        const byName = {}
        const order = []
        function ensureBucket(name) {
            if (!byName[name]) {
                byName[name] = []
                order.push(name)
            }
            return byName[name]
        }

        for (let i = 0; i < rawCats.length; i++) {
            const cat = rawCats[i]
            const name = String(cat?.name ?? "Other")
            const indices = Array.isArray(cat?.binds) ? cat.binds.slice() : []
            if (name === "Window Switcher" || name === "System") {
                ensureBucket("System & Session").push(...indices)
            } else if (name === "Layout" || name === "Resize") {
                ensureBucket("Layout & Resize").push(...indices)
            } else if (name === "Media" || name === "Brightness" || name === "Other") {
                ensureBucket("Media & Brightness").push(...indices)
            } else if (name === "Screenshots" || name === "Region Tools") {
                ensureBucket("Screenshots").push(...indices)
            } else if (name === "Workspaces" && indices.length > 14) {
                const numbered = []
                const nav = []
                for (let k = 0; k < indices.length; k++) {
                    const idx = indices[k]
                    const combo = String(allBinds[idx]?.key_combo ?? "")
                    if (/(?:^|\+)[1-9]$/.test(combo))
                        numbered.push(idx)
                    else
                        nav.push(idx)
                }
                if (numbered.length > 0 && nav.length > 0) {
                    ensureBucket("Workspaces").push(...numbered)
                    ensureBucket("Workspace Navigation").push(...nav)
                } else {
                    ensureBucket(name).push(...indices)
                }
            } else {
                ensureBucket(name).push(...indices)
            }
        }

        const shellName = byName["Alis Shell"] ? "Alis Shell" : (byName["ii Shell"] ? "ii Shell" : "")
        if (shellName && byName["System & Session"] && byName[shellName].length >= 10 && byName["System & Session"].length < 7) {
            const shellKept = []
            const sysBucket = byName["System & Session"]
            for (let i = 0; i < byName[shellName].length; i++) {
                const idx = byName[shellName][i]
                const b = allBinds[idx] ?? {}
                const combo = String(b.key_combo ?? "")
                const desc = String(b.description ?? b.action ?? "").toLowerCase()
                if ((desc.includes("lock") || desc.includes("session") || desc.includes("power") || combo === "Mod+Alt+L" || combo === "Mod+Shift+Q")
                        && sysBucket.length < 8) {
                    sysBucket.push(idx)
                } else {
                    shellKept.push(idx)
                }
            }
            byName[shellName] = shellKept
        }

        return order
            .map(name => ({ name: name, binds: byName[name] }))
            .filter(g => g.binds.length > 0)
    }

    readonly property var _unfilteredLegacyGroups: {
        const rawCats = root.categories ?? []
        if (rawCats.length === 0)
            return []

        const byName = {}
        const order = []
        function ensureBucket(name) {
            if (!byName[name]) {
                byName[name] = []
                order.push(name)
            }
            return byName[name]
        }

        for (let i = 0; i < rawCats.length; i++) {
            const cat = rawCats[i]
            const name = String(cat?.name ?? "Other")
            const items = cat?.children?.[0]?.keybinds ?? []
            if (name === "Window Switcher" || name === "System") {
                ensureBucket("System & Session").push(...items)
            } else if (name === "Layout" || name === "Resize") {
                ensureBucket("Layout & Resize").push(...items)
            } else if (name === "Media" || name === "Brightness" || name === "Other") {
                ensureBucket("Media & Brightness").push(...items)
            } else if (name === "Screenshots" || name === "Region Tools") {
                ensureBucket("Screenshots").push(...items)
            } else if (name === "Monitors" || name === "Workspaces") {
                ensureBucket("Workspaces & Monitors").push(...items)
            } else {
                ensureBucket(name).push(...items)
            }
        }

        return order
            .map(name => ({ name: name, keybinds: byName[name] }))
            .filter(g => g.keybinds.length > 0)
    }

    readonly property var disabledBindIndices: {
        if (!root.hasEnrichedData)
            return []
        const allBinds = NiriKeybinds.allBinds ?? []
        const out = []
        for (let i = 0; i < allBinds.length; i++) {
            if (allBinds[i]?.commented === true)
                out.push(i)
        }
        return out
    }

    readonly property var categoryFilterTabs: {
        const tabs = []
        let total = 0
        if (root.hasEnrichedData) {
            const groups = root._unfilteredEnrichedGroups
            for (let i = 0; i < groups.length; i++)
                total += groups[i].binds.length
            tabs.push({ key: "all", label: Translation.tr("All"), icon: "grid_view", count: total })
            for (let i = 0; i < groups.length; i++) {
                tabs.push({
                    key: groups[i].name,
                    label: groups[i].name,
                    icon: root.getCategoryIcon(groups[i].name),
                    count: groups[i].binds.length
                })
            }
            if (root.disabledBindIndices.length > 0) {
                tabs.push({
                    key: "disabled",
                    label: Translation.tr("Disabled"),
                    icon: "do_not_disturb_on",
                    count: root.disabledBindIndices.length
                })
            }
        } else {
            const groups = root._unfilteredLegacyGroups
            for (let i = 0; i < groups.length; i++)
                total += groups[i].keybinds.length
            tabs.push({ key: "all", label: Translation.tr("All"), icon: "grid_view", count: total })
            for (let i = 0; i < groups.length; i++) {
                tabs.push({
                    key: groups[i].name,
                    label: groups[i].name,
                    icon: root.getCategoryIcon(groups[i].name),
                    count: groups[i].keybinds.length
                })
            }
        }
        return tabs
    }

    onCategoryFilterTabsChanged: {
        if (root.selectedCategory !== "all"
                && !root.categoryFilterTabs.some(t => t.key === root.selectedCategory)) {
            root.selectedCategory = "all"
        }
    }

    readonly property var visibleEnrichedCategories: {
        if (!root.hasEnrichedData)
            return []
        const allBinds = NiriKeybinds.allBinds ?? []
        const q = root.searchText.trim().toLowerCase()

        function matchesBind(catName, idx) {
            if (q.length === 0)
                return true
            const b = allBinds[idx] ?? {}
            return catName.toLowerCase().includes(q)
                || String(b.key_combo ?? "").toLowerCase().includes(q)
                || String(b.description ?? "").toLowerCase().includes(q)
                || String(b.action ?? "").toLowerCase().includes(q)
        }

        if (root.selectedCategory === "disabled") {
            const matched = root.disabledBindIndices.filter(idx => matchesBind("Disabled", idx))
            return matched.length > 0 ? [{ name: Translation.tr("Disabled"), binds: matched }] : []
        }

        return root._unfilteredEnrichedGroups
            .filter(g => root.selectedCategory === "all" || g.name === root.selectedCategory)
            .map(g => ({
                name: g.name,
                binds: g.binds.filter(idx => matchesBind(g.name, idx))
            }))
            .filter(g => g.binds.length > 0)
    }

    readonly property var visibleLegacyCategories: {
        if (root.hasEnrichedData)
            return []
        const q = root.searchText.trim().toLowerCase()
        return root._unfilteredLegacyGroups
            .filter(g => root.selectedCategory === "all" || g.name === root.selectedCategory)
            .map(g => ({
                name: g.name,
                keybinds: q.length === 0
                    ? g.keybinds
                    : g.keybinds.filter(kb => {
                        const combo = [...(kb?.mods ?? []), String(kb?.key ?? "")].join("+").toLowerCase()
                        return g.name.toLowerCase().includes(q)
                            || combo.includes(q)
                            || String(kb?.comment ?? "").toLowerCase().includes(q)
                    })
            }))
            .filter(g => g.keybinds.length > 0)
    }

    readonly property int visibleKeybindCount: {
        let total = 0
        if (root.hasEnrichedData) {
            for (let i = 0; i < visibleEnrichedCategories.length; i++)
                total += visibleEnrichedCategories[i].binds.length
        } else {
            for (let i = 0; i < visibleLegacyCategories.length; i++)
                total += visibleLegacyCategories[i].keybinds.length
        }
        return total
    }

    readonly property bool hasResults: visibleKeybindCount > 0

    // Progressive category hydration keeps cold Cheatsheet incubation fast
    // by rendering the visible top categories first (filling the viewport)
    // and appending off-screen categories one by one via integer Repeater count
    // (avoiding JS slice() array swaps that destroy & rebuild existing rows).
    property int _hydratedCategoryLimit: (Quickshell.env("QT_QUICK_BACKEND") === "software") ? 9999 : 2
    readonly property bool _needsCategoryHydration: root.searchText.trim().length === 0
        && root.selectedCategory === "all"
        && root._hydratedCategoryLimit < (root.hasEnrichedData ? root.visibleEnrichedCategories.length : root.visibleLegacyCategories.length)
    Timer {
        id: categoryHydrateTimer
        interval: 32
        repeat: true
        running: root.visible && root._needsCategoryHydration
        onTriggered: root._hydratedCategoryLimit += 1
    }
    readonly property int renderedEnrichedCategoryCount: !root.hasEnrichedData ? 0
        : ((root.searchText.trim().length > 0 || root.selectedCategory !== "all")
            ? root.visibleEnrichedCategories.length
            : Math.min(root.visibleEnrichedCategories.length, root._hydratedCategoryLimit))
    readonly property int renderedLegacyCategoryCount: root.hasEnrichedData ? 0
        : ((root.searchText.trim().length > 0 || root.selectedCategory !== "all")
            ? root.visibleLegacyCategories.length
            : Math.min(root.visibleLegacyCategories.length, root._hydratedCategoryLimit))
    readonly property var renderedEnrichedCategories: !root.hasEnrichedData ? []
        : ((root.renderedEnrichedCategoryCount >= root.visibleEnrichedCategories.length)
            ? root.visibleEnrichedCategories
            : root.visibleEnrichedCategories.slice(0, root.renderedEnrichedCategoryCount))
    readonly property var renderedLegacyCategories: root.hasEnrichedData ? []
        : ((root.renderedLegacyCategoryCount >= root.visibleLegacyCategories.length)
            ? root.visibleLegacyCategories
            : root.visibleLegacyCategories.slice(0, root.renderedLegacyCategoryCount))

    clip: true
    contentWidth: width
    contentHeight: contentColumn.implicitHeight + 28

    Shortcut {
        sequences: [StandardKey.Find]
        enabled: root.visible && !root.capturingKey
        onActivated: searchField.forceActiveFocus()
    }

    ColumnLayout {
        id: contentColumn
        width: Math.max(0, root.width - 28)
        anchors {
            top: parent.top
            left: parent.left
            margins: 14
        }
        spacing: 10

        // ── Header + Search + Add Keybind Toolbar ───────────────────────────
        Flow {
            id: headerFlow
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 8

            // Title + count cluster
            RowLayout {
                id: titleCluster
                spacing: 8
                height: 36

                MaterialSymbol {
                    Layout.alignment: Qt.AlignVCenter
                    text: "keyboard"
                    iconSize: Appearance.font.pixelSize.huge
                    color: Appearance.colors.colPrimary
                }

                StyledText {
                    Layout.alignment: Qt.AlignVCenter
                    text: Translation.tr("Keybinds")
                    font.pixelSize: Appearance.font.pixelSize.large
                    font.weight: Font.DemiBold
                    color: Appearance.colors.colOnLayer1
                }

                Rectangle {
                    Layout.alignment: Qt.AlignVCenter
                    implicitHeight: 22
                    implicitWidth: totalCountText.implicitWidth + 14
                    radius: Appearance.rounding.full
                    color: root.colSurfaceL2
                    border.width: 1
                    border.color: root.colBorderSubtle

                    StyledText {
                        id: totalCountText
                        anchors.centerIn: parent
                        text: String(root.visibleKeybindCount)
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.family: Appearance.font.family.monospace
                        color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, root.colSurfaceL2, 5.0)
                    }
                }
            }

            // Right-side search + add controls (fills remaining row or wraps cleanly at 520px)
            RowLayout {
                id: controlsRow
                readonly property real inlineAvailWidth: headerFlow.width - Math.ceil(titleCluster.implicitWidth) - headerFlow.spacing - 2
                width: inlineAvailWidth >= 340
                    ? inlineAvailWidth
                    : headerFlow.width
                height: 36
                spacing: 8

                Item {
                    Layout.fillWidth: true
                    visible: controlsRow.inlineAvailWidth >= 420
                }

                ToolbarTextField {
                    id: searchField
                    objectName: "keybindsSearchInput"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.maximumWidth: controlsRow.inlineAvailWidth >= 420 ? 280 : 9999
                    implicitHeight: 34
                    colBackground: root.colSurfaceL1
                    text: root.searchText
                    placeholderText: Translation.tr("Search keybinds (Ctrl+F)…")
                    onTextChanged: root.searchText = text
                    Keys.onEscapePressed: event => {
                        if (text.length > 0) {
                            text = ""
                            event.accepted = true
                        }
                    }
                }

                RippleButton {
                    visible: root.searchText.length > 0
                    implicitWidth: 30
                    implicitHeight: 30
                    buttonRadius: Appearance.rounding.full
                    colBackground: root.colSurfaceL2
                    colBackgroundHover: root.colSurfaceL2Hover
                    onClicked: {
                        searchField.text = ""
                        root.searchText = ""
                    }
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: "close"
                        iconSize: 16
                        color: ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, root.colSurfaceL2, 5.0)
                    }
                    StyledToolTip {
                        text: Translation.tr("Clear search")
                    }
                }

                RippleButton {
                    id: addToggleBtn
                    objectName: "addKeybindCompactToggle"
                    visible: root.canEdit
                    implicitHeight: 34
                    implicitWidth: addToggleRow.implicitWidth + 20
                    buttonRadius: Appearance.rounding.small
                    toggled: root.addKeybindExpanded
                    colBackground: root.colPillSelected
                    colBackgroundHover: root.colPillSelectedHover
                    colBackgroundToggled: root.colSurfaceL2
                    colBackgroundToggledHover: root.colSurfaceL2Hover
                    readonly property color resolvedBg: ColorUtils.compositeOver(
                        addToggleBtn.buttonColor,
                        root.colCardBase
                    )
                    readonly property color btnInk: root.addKeybindExpanded
                        ? ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, resolvedBg, 5.0)
                        : ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, resolvedBg, 5.0)

                    onClicked: {
                        const next = !root.addKeybindExpanded
                        if (!next && root.capturingKey)
                            root.cancelRecording()
                        root.addKeybindExpanded = next
                        if (next)
                            Qt.callLater(() => {
                                if (addDrawerLoader.item)
                                    addDrawerLoader.item.comboInput.focusInput()
                                else
                                    root._pendingAddFocus = true
                            })
                    }

                    contentItem: Item {
                        implicitWidth: addToggleRow.implicitWidth
                        implicitHeight: addToggleRow.implicitHeight
                        RowLayout {
                            id: addToggleRow
                            anchors.centerIn: parent
                            spacing: 5

                            MaterialSymbol {
                                Layout.alignment: Qt.AlignVCenter
                                text: root.addKeybindExpanded ? "expand_less" : "add"
                                iconSize: 17
                                color: addToggleBtn.btnInk
                            }

                            StyledText {
                                Layout.alignment: Qt.AlignVCenter
                                text: root.addKeybindExpanded
                                    ? Translation.tr("Close")
                                    : Translation.tr("Add keybind")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.DemiBold
                                color: addToggleBtn.btnInk
                            }
                        }
                    }
                }
            }
        }

        // ── Status Feedback Banner ──────────────────────────────────────────
        Rectangle {
            id: statusBanner
            visible: root._statusVisible
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            implicitHeight: statusBarRow.implicitHeight + 14
            radius: Appearance.rounding.small
            color: root._statusType === "error"
                ? ColorUtils.transparentize(Appearance.colors.colError, 0.84)
                : root._statusType === "removed"
                ? root.colSurfaceL2
                : ColorUtils.transparentize(Appearance.colors.colPrimary, 0.86)
            border.width: 1
            border.color: root._statusType === "error"
                ? ColorUtils.transparentize(Appearance.colors.colError, 0.45)
                : root._statusType === "removed"
                ? root.colBorderSubtle
                : ColorUtils.transparentize(Appearance.colors.colPrimary, 0.48)

            readonly property color bannerCompBg: ColorUtils.compositeOver(statusBanner.color, root.colCardBase)

            RowLayout {
                id: statusBarRow
                anchors {
                    left: parent.left
                    right: parent.right
                    verticalCenter: parent.verticalCenter
                    leftMargin: 12
                    rightMargin: 8
                }
                spacing: 8

                MaterialSymbol {
                    text: root._statusType === "error" ? "error"
                        : root._statusType === "removed" ? "do_not_disturb_on"
                        : "check_circle"
                    iconSize: Appearance.font.pixelSize.normal
                    color: root._statusType === "error"
                        ? ColorUtils.ensureReadable(Appearance.colors.colError, statusBanner.bannerCompBg, 5.0)
                        : root._statusType === "removed"
                        ? ColorUtils.ensureReadable(Appearance.colors.colSubtext, statusBanner.bannerCompBg, 5.0)
                        : ColorUtils.ensureReadable(Appearance.colors.colPrimary, statusBanner.bannerCompBg, 5.0)
                }

                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root._statusMsg
                    font.pixelSize: Appearance.font.pixelSize.small
                    color: root._statusType === "error"
                        ? ColorUtils.ensureReadable(Appearance.colors.colError, statusBanner.bannerCompBg, 5.0)
                        : ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, statusBanner.bannerCompBg, 5.0)
                    wrapMode: Text.WordWrap
                }

                RippleButton {
                    implicitWidth: 26
                    implicitHeight: 26
                    buttonRadius: Appearance.rounding.full
                    colBackground: "transparent"
                    colBackgroundHover: root.colSurfaceL2Hover
                    onClicked: root._statusVisible = false
                    contentItem: MaterialSymbol {
                        anchors.centerIn: parent
                        text: "close"
                        iconSize: 15
                        color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, statusBanner.bannerCompBg, 5.0)
                    }
                }
            }
        }

        // ── Add Keybind Drawer ──────────────────────────────────────────────
        Item {
            id: addKeybindDrawer
            objectName: "addKeybindFormDrawer"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            clip: true
            enabled: root.addKeybindExpanded
            visible: height > 0.5 || root.addKeybindExpanded
            implicitHeight: Layout.preferredHeight
            Layout.preferredHeight: root.addKeybindExpanded ? ((addDrawerLoader.item?.implicitHeight ?? 0) + 2) : 0

            Behavior on Layout.preferredHeight {
                enabled: Appearance.animationsEnabled
                NumberAnimation {
                    duration: 210
                    easing.type: Easing.OutCubic
                }
            }

            Loader {
                id: addDrawerLoader
                anchors {
                    left: parent.left
                    right: parent.right
                    top: parent.top
                }
                active: root.addKeybindExpanded || addKeybindDrawer.height > 0.5
                source: active ? Qt.resolvedUrl("CheatsheetKeybindForm.qml") : ""
                onLoaded: {
                    if (!item)
                        return
                    item.host = root
                    item.mode = "add"
                    if (root._pendingAddActionText.length > 0) {
                        item.actionBuilder.actionText = root._pendingAddActionText
                        item.actionBuilder.pickerMode = "app"
                        root._pendingAddActionText = ""
                    }
                    if (root._pendingAddFocus) {
                        root._pendingAddFocus = false
                        Qt.callLater(() => {
                            if (addDrawerLoader.item)
                                addDrawerLoader.item.comboInput.focusInput()
                        })
                    }
                }
            }
        }

        // ── Horizontal Category Filter Pill Bar ─────────────────────────────
        Flickable {
            id: categoryPillScroller
            objectName: "keybindCategoryFilterBar"
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            readonly property bool hasOverflow: contentWidth > width + 0.5
            Layout.preferredHeight: categoryPillRow.implicitHeight + (hasOverflow ? 8 : 2)
            contentWidth: categoryPillRow.implicitWidth
            contentHeight: categoryPillRow.implicitHeight
            flickableDirection: Flickable.HorizontalFlick
            boundsBehavior: Flickable.StopAtBounds
            clip: true

            WheelHandler {
                enabled: categoryPillScroller.hasOverflow
                acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                onWheel: event => {
                    const delta = event.angleDelta.x !== 0 ? event.angleDelta.x : event.angleDelta.y
                    if (delta === 0) {
                        event.accepted = false
                        return
                    }
                    const maxX = Math.max(0, categoryPillScroller.contentWidth - categoryPillScroller.width)
                    const nextX = Math.max(0, Math.min(maxX, categoryPillScroller.contentX - delta * 0.6))
                    if (Math.abs(nextX - categoryPillScroller.contentX) > 0.5) {
                        categoryPillScroller.contentX = nextX
                        event.accepted = true
                    } else {
                        event.accepted = false
                    }
                }
            }

            ScrollBar.horizontal: StyledScrollBar {
                policy: categoryPillScroller.hasOverflow ? ScrollBar.AsNeeded : ScrollBar.AlwaysOff
            }

            Row {
                id: categoryPillRow
                spacing: 6

                Repeater {
                    model: root.categoryFilterTabs

                    delegate: RippleButton {
                        id: catPill
                        required property var modelData
                        objectName: "keybindCategoryPill_" + modelData.key

                        readonly property bool isActive: root.selectedCategory === modelData.key
                        toggled: isActive
                        implicitHeight: 30
                        implicitWidth: catPillInner.implicitWidth + 20
                        buttonRadius: Appearance.rounding.full

                        colBackground: root.colSurfaceL1
                        colBackgroundHover: root.colSurfaceL2Hover
                        colBackgroundToggled: root.colPillSelected
                        colBackgroundToggledHover: root.colPillSelectedHover

                        readonly property color resolvedBg: ColorUtils.compositeOver(catPill.buttonColor, root.colCardBase)
                        readonly property color ink: isActive
                            ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, resolvedBg, 5.0)
                            : ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, resolvedBg, 5.0)
                        readonly property color countInk: isActive
                            ? ink
                            : ColorUtils.ensureReadable(Appearance.colors.colSubtext, resolvedBg, 5.0)

                        onClicked: {
                            root.selectedCategory = (isActive && modelData.key !== "all") ? "all" : modelData.key
                        }

                        Rectangle {
                            anchors.fill: parent
                            radius: catPill.buttonEffectiveRadius
                            color: "transparent"
                            border.width: 1
                            border.color: catPill.isActive
                                ? Qt.alpha(Appearance.colors.colPrimary, 0.45)
                                : root.colBorderSubtle
                        }

                        contentItem: Item {
                            implicitWidth: catPillInner.implicitWidth
                            implicitHeight: catPillInner.implicitHeight
                            RowLayout {
                                id: catPillInner
                                anchors.centerIn: parent
                                spacing: 5

                                MaterialSymbol {
                                    Layout.alignment: Qt.AlignVCenter
                                    text: catPill.modelData.icon
                                    iconSize: 14
                                    color: catPill.ink
                                }

                                StyledText {
                                    Layout.alignment: Qt.AlignVCenter
                                    text: catPill.modelData.label
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: catPill.isActive ? Font.DemiBold : Font.Medium
                                    color: catPill.ink
                                }

                                StyledText {
                                    Layout.alignment: Qt.AlignVCenter
                                    text: String(catPill.modelData.count)
                                    font.pixelSize: Appearance.font.pixelSize.smallest
                                    font.family: Appearance.font.family.monospace
                                    color: catPill.countInk
                                }
                            }
                        }
                    }
                }
            }
        }

        // ── No Results Card ─────────────────────────────────────────────────
        Rectangle {
            visible: !root.hasResults
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.preferredHeight: 200
            radius: Appearance.rounding.normal
            color: root.colSurfaceL1
            border.width: 1
            border.color: root.colBorderSubtle

            CheatsheetNoResults {
                anchors.centerIn: parent
                onClearSearchRequested: {
                    searchField.text = ""
                    root.searchText = ""
                    root.selectedCategory = "all"
                }
            }
        }

        // ── Enriched Niri Keybind Category Cards ────────────────────────────
        ColumnLayout {
            visible: root.hasEnrichedData && root.hasResults
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 10

            Repeater {
                model: root.renderedEnrichedCategoryCount

                delegate: Rectangle {
                    id: enrichedCatCard
                    required property int index
                    readonly property var catData: root.visibleEnrichedCategories[enrichedCatCard.index] ?? null
                    readonly property string catName: catData?.name ?? ""
                    readonly property var bindIndices: catData?.binds ?? []

                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: enrichedCatCol.implicitHeight + 10
                    radius: Appearance.rounding.normal
                    color: root.colSurfaceL1
                    border.width: 1
                    border.color: root.colBorderSubtle

                    ColumnLayout {
                        id: enrichedCatCol
                        anchors {
                            top: parent.top
                            left: parent.left
                            right: parent.right
                            margins: 5
                        }
                        spacing: 0

                        // Category header
                        Item {
                            Layout.fillWidth: true
                            implicitHeight: 36

                            RowLayout {
                                anchors {
                                    fill: parent
                                    leftMargin: 10
                                    rightMargin: 10
                                }
                                spacing: 8

                                MaterialSymbol {
                                    text: root.getCategoryIcon(enrichedCatCard.catName)
                                    iconSize: 18
                                    color: Appearance.colors.colPrimary
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: enrichedCatCard.catName
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: ColorUtils.ensureReadable(Appearance.colors.colPrimary, root.colSurfaceL1, 4.5)
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    implicitWidth: catCountLbl.implicitWidth + 12
                                    implicitHeight: 20
                                    radius: Appearance.rounding.full
                                    color: root.colSurfaceL2

                                    StyledText {
                                        id: catCountLbl
                                        anchors.centerIn: parent
                                        text: String(enrichedCatCard.bindIndices.length)
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.family: Appearance.font.family.monospace
                                        color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, root.colSurfaceL2, 5.0)
                                    }
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.leftMargin: 10
                            Layout.rightMargin: 10
                            implicitHeight: 1
                            color: root.colBorderSubtle
                        }

                        Repeater {
                            id: enrichedRowRepeater
                            model: enrichedCatCard.bindIndices

                            delegate: KeybindRow {
                                required property int modelData
                                required property int index
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0

                                readonly property var bindData: NiriKeybinds.allBinds[modelData] ?? {}
                                readonly property var _parsed: root.parseComboParts(bindData.key_combo ?? "")

                                rowKey: `${enrichedCatCard?.catName ?? ""}:${modelData}:${bindData.key_combo ?? ""}`
                                mods: _parsed.mods
                                keyName: _parsed.key
                                action: bindData.description ?? bindData.action ?? ""
                                showDivider: index < (enrichedRowRepeater?.count ?? 0) - 1
                                keyCombo: bindData.key_combo ?? ""
                                actionRaw: bindData.action ?? ""
                                optionsStr: bindData.options ?? ""
                                isCommented: bindData.commented ?? false
                                canEdit: root.canEdit
                            }
                        }
                    }
                }
            }
        }

        // ── Legacy Read-Only Fallback (Hyprland / Fallback Parser) ──────────
        ColumnLayout {
            visible: !root.hasEnrichedData && root.hasResults
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 10

            Repeater {
                model: root.renderedLegacyCategoryCount

                delegate: Rectangle {
                    id: legacyCatCard
                    required property int index
                    readonly property var catData: root.visibleLegacyCategories[legacyCatCard.index] ?? null
                    readonly property string catName: catData?.name ?? ""
                    readonly property var catBinds: catData?.keybinds ?? []

                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    implicitHeight: legacyCatCol.implicitHeight + 10
                    radius: Appearance.rounding.normal
                    color: root.colSurfaceL1
                    border.width: 1
                    border.color: root.colBorderSubtle

                    ColumnLayout {
                        id: legacyCatCol
                        anchors {
                            top: parent.top
                            left: parent.left
                            right: parent.right
                            margins: 5
                        }
                        spacing: 0

                        Item {
                            Layout.fillWidth: true
                            implicitHeight: 36

                            RowLayout {
                                anchors {
                                    fill: parent
                                    leftMargin: 10
                                    rightMargin: 10
                                }
                                spacing: 8

                                MaterialSymbol {
                                    text: root.getCategoryIcon(legacyCatCard.catName)
                                    iconSize: 18
                                    color: Appearance.colors.colPrimary
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: legacyCatCard.catName
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: ColorUtils.ensureReadable(Appearance.colors.colPrimary, root.colSurfaceL1, 4.5)
                                    elide: Text.ElideRight
                                }

                                Rectangle {
                                    implicitWidth: legacyCountLbl.implicitWidth + 12
                                    implicitHeight: 20
                                    radius: Appearance.rounding.full
                                    color: root.colSurfaceL2

                                    StyledText {
                                        id: legacyCountLbl
                                        anchors.centerIn: parent
                                        text: String(legacyCatCard.catBinds.length)
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.family: Appearance.font.family.monospace
                                        color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, root.colSurfaceL2, 5.0)
                                    }
                                }
                            }
                        }

                        Rectangle {
                            Layout.fillWidth: true
                            Layout.leftMargin: 10
                            Layout.rightMargin: 10
                            implicitHeight: 1
                            color: root.colBorderSubtle
                        }

                        Repeater {
                            id: legacyRowRepeater
                            model: legacyCatCard.catBinds

                            delegate: KeybindRow {
                                required property var modelData
                                required property int index
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0

                                rowKey: `legacy:${legacyCatCard?.catName ?? ""}:${index}`
                                mods: modelData.mods ?? []
                                keyName: modelData.key ?? ""
                                action: modelData.comment ?? ""
                                showDivider: index < (legacyRowRepeater?.count ?? 0) - 1
                                keyCombo: ""
                                actionRaw: ""
                                optionsStr: ""
                                isCommented: false
                                canEdit: false
                            }
                        }
                    }
                }
            }
        }
    }

    // ════════════════════════════════════════════════════════════════════════
    // Lightweight Display Components (Add/Edit Forms Loaded Lazily via Loader)
    // ════════════════════════════════════════════════════════════════════════

    // ── ShortcutAppIcon (only instantiated when a row resolves to an app) ───
    component ShortcutAppIcon: Rectangle {
        id: sAppIcon
        property string iconName: ""
        property string fallbackSymbol: "apps"
        property real boxSize: 22

        implicitWidth: boxSize
        implicitHeight: boxSize
        radius: Appearance.rounding.small
        color: Appearance.colors.colSecondaryContainer

        readonly property string resolvedPath: {
            const raw = String(sAppIcon.iconName ?? "").trim()
            if (!raw)
                return ""
            if (raw.startsWith("file://"))
                return raw
            if (raw.startsWith("/"))
                return "file://" + raw
            return Quickshell.iconPath(raw, true)
        }

        Image {
            id: sIconImg
            anchors.centerIn: parent
            width: Math.max(14, sAppIcon.boxSize - 6)
            height: width
            sourceSize: Qt.size(64, 64)
            fillMode: Image.PreserveAspectFit
            smooth: true
            mipmap: true
            asynchronous: true
            cache: true
            source: sAppIcon.resolvedPath
            visible: status === Image.Ready && source.toString() !== ""
        }

        MaterialSymbol {
            anchors.centerIn: parent
            visible: !sIconImg.visible
            text: sAppIcon.fallbackSymbol
            iconSize: Math.max(13, sAppIcon.boxSize - 8)
            color: ColorUtils.ensureReadable(
                Appearance.colors.colOnSecondaryContainer,
                ColorUtils.compositeOver(Appearance.colors.colSecondaryContainer, root.colSurfaceL1),
                5.0
            )
        }
    }

    // Shared hover/commented row action buttons (lazy-loaded per row so 95%+
    // unhovered rows allocate zero RippleButtons/StyledToolTips on cold open).
    Component {
        id: rowActionsComp
        Row {
            id: actRow
            property var row: null
            spacing: 4

            RippleButton {
                id: reenableBtn
                objectName: "reenableBindBtn"
                visible: Boolean(actRow.row?.isCommented)
                implicitHeight: 26
                implicitWidth: reenableRow.implicitWidth + 14
                buttonRadius: Appearance.rounding.full
                colBackground: root.colPillSelected
                colBackgroundHover: root.colPillSelectedHover
                onClicked: {
                    if (actRow.row)
                        NiriKeybinds.setBind(actRow.row.keyCombo, actRow.row.actionRaw, actRow.row.optionsStr)
                }
                contentItem: Item {
                    implicitWidth: reenableRow.implicitWidth
                    implicitHeight: reenableRow.implicitHeight
                    RowLayout {
                        id: reenableRow
                        anchors.centerIn: parent
                        spacing: 4
                        MaterialSymbol {
                            Layout.alignment: Qt.AlignVCenter
                            text: "restart_alt"
                            iconSize: 14
                            color: root.colPillSelectedInk
                        }
                        StyledText {
                            Layout.alignment: Qt.AlignVCenter
                            text: Translation.tr("Enable")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: root.colPillSelectedInk
                        }
                    }
                }
                StyledToolTip {
                    text: Translation.tr("Re-enable keybind")
                }
            }

            RippleButton {
                objectName: "editBindBtn"
                implicitWidth: 26
                implicitHeight: 26
                buttonRadius: Appearance.rounding.small
                colBackground: "transparent"
                colBackgroundHover: root.colSurfaceL2Hover
                onClicked: {
                    if (!actRow.row)
                        return
                    root.cancelRecording()
                    root.expandedRowKey = actRow.row.rowKey
                    root.expandedRowMode = "editing"
                }
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "edit"
                    iconSize: 15
                    color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, root.colRowHover, 4.5)
                }
                StyledToolTip {
                    text: Translation.tr("Edit keybind")
                }
            }

            RippleButton {
                objectName: "disableBindBtn"
                visible: !Boolean(actRow.row?.isCommented)
                implicitWidth: 26
                implicitHeight: 26
                buttonRadius: Appearance.rounding.small
                colBackground: "transparent"
                colBackgroundHover: ColorUtils.transparentize(Appearance.colors.colError, 0.85)
                onClicked: {
                    if (!actRow.row)
                        return
                    root.cancelRecording()
                    root.expandedRowKey = actRow.row.rowKey
                    root.expandedRowMode = "confirmDelete"
                }
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "delete"
                    iconSize: 15
                    color: ColorUtils.ensureReadable(Appearance.colors.colError, root.colRowHover, 4.5)
                }
                StyledToolTip {
                    text: Translation.tr("Disable keybind")
                }
            }
        }
    }

    // Shared inline confirm-disable strip (instantiated only while confirming).
    Component {
        id: confirmDeleteStripComp
        RowLayout {
            id: confirmStrip
            property var row: null
            spacing: 8
            Layout.bottomMargin: 4

            MaterialSymbol {
                text: "warning"
                iconSize: Appearance.font.pixelSize.normal
                color: ColorUtils.ensureReadable(Appearance.colors.colError, root.colSurfaceL2, 5.0)
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: Translation.tr("Disable keybind ") + String(confirmStrip.row?.keyCombo ?? "") + "?"
                font.pixelSize: Appearance.font.pixelSize.small
                color: ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, root.colSurfaceL2, 5.0)
                wrapMode: Text.WordWrap
            }

            RippleButton {
                id: confirmDisableBtn
                objectName: "confirmDisableBindBtn"
                implicitHeight: 30
                implicitWidth: confirmDisableLbl.implicitWidth + 20
                buttonRadius: Appearance.rounding.full
                colBackground: ColorUtils.transparentize(Appearance.colors.colError, 0.80)
                colBackgroundHover: ColorUtils.transparentize(Appearance.colors.colError, 0.68)
                onClicked: {
                    if (confirmStrip.row)
                        NiriKeybinds.removeBind(confirmStrip.row.keyCombo)
                    root.expandedRowKey = ""
                    root.expandedRowMode = ""
                }
                contentItem: StyledText {
                    id: confirmDisableLbl
                    text: Translation.tr("Disable")
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.DemiBold
                    color: ColorUtils.ensureReadable(
                        Appearance.colors.colError,
                        ColorUtils.compositeOver(confirmDisableBtn.buttonColor, root.colSurfaceL2),
                        5.0
                    )
                }
            }

            RippleButton {
                id: cancelDisableBtn
                implicitHeight: 30
                implicitWidth: cancelDisableLbl.implicitWidth + 20
                buttonRadius: Appearance.rounding.full
                colBackground: root.colSurfaceL1
                colBackgroundHover: root.colSurfaceL2Hover
                onClicked: {
                    root.expandedRowKey = ""
                    root.expandedRowMode = ""
                }
                contentItem: StyledText {
                    id: cancelDisableLbl
                    text: Translation.tr("Cancel")
                    horizontalAlignment: Text.AlignHCenter
                    verticalAlignment: Text.AlignVCenter
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.Medium
                    color: ColorUtils.ensureReadable(
                        Appearance.colors.colOnLayer1,
                        ColorUtils.compositeOver(cancelDisableBtn.buttonColor, root.colSurfaceL2),
                        5.0
                    )
                }
            }
        }
    }

    // ── KeybindRow (Lightweight Display + Lazy Hover Actions & Inline Edit) ──
    component KeybindRow: Item {
        id: kbRow

        property string rowKey: ""
        property var mods: []
        property string keyName: ""
        property string action: ""
        property bool showDivider: true
        property bool isCommented: false

        property string keyCombo: ""
        property string actionRaw: ""
        property string optionsStr: ""
        property bool canEdit: false

        readonly property string editState: (root.expandedRowKey === kbRow.rowKey) ? root.expandedRowMode : "display"
        readonly property bool isExpanded: editState !== "display"
        readonly property var resolvedAppInfo: kbRow.actionRaw
            ? AppLauncher.resolveShortcutAppInfo(kbRow.actionRaw)
            : null

        implicitWidth: kbMainColumn.implicitWidth
        implicitHeight: kbMainColumn.implicitHeight
        clip: true

        Rectangle {
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                bottom: parent.bottom
                bottomMargin: kbRow.showDivider ? 1 : 0
            }
            color: (kbRowHover.hovered && kbRow.editState === "display")
                ? root.colRowHover
                : (kbRow.isExpanded ? root.colSurfaceL2 : "transparent")
            radius: Appearance.rounding.small
        }

        HoverHandler {
            id: kbRowHover
        }

        ColumnLayout {
            id: kbMainColumn
            anchors.left: parent.left
            anchors.right: parent.right
            spacing: 0

            RowLayout {
                id: kbDisplayRow
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.leftMargin: 10
                Layout.rightMargin: 8
                Layout.preferredHeight: 40
                spacing: 10

                // Keycaps column
                RowLayout {
                    Layout.preferredWidth: root.narrowMode ? 148 : 210
                    Layout.minimumWidth: root.narrowMode ? 116 : 140
                    Layout.maximumWidth: root.narrowMode ? 164 : 230
                    Layout.alignment: Qt.AlignVCenter
                    clip: true
                    spacing: 4
                    opacity: kbRow.isCommented ? 0.45 : 1.0

                    Repeater {
                        model: kbRow.mods
                        delegate: RowLayout {
                            required property int index
                            required property var modelData
                            spacing: 4
                            Layout.alignment: Qt.AlignVCenter
                            StyledText {
                                visible: parent.index > 0
                                Layout.alignment: Qt.AlignVCenter
                                text: "+"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }
                            KeyboardKey {
                                Layout.alignment: Qt.AlignVCenter
                                key: root.keySubstitutions[parent.modelData] ?? parent.modelData
                            }
                        }
                    }

                    StyledText {
                        visible: kbRow.mods.length > 0 && kbRow.keyName.length > 0 && !root.keyBlacklist.includes(kbRow.keyName)
                        Layout.alignment: Qt.AlignVCenter
                        text: "+"
                        color: Appearance.colors.colSubtext
                        font.pixelSize: Appearance.font.pixelSize.smaller
                    }

                    KeyboardKey {
                        visible: kbRow.keyName.length > 0 && !root.keyBlacklist.includes(kbRow.keyName)
                        Layout.alignment: Qt.AlignVCenter
                        key: root.keySubstitutions[kbRow.keyName] ?? kbRow.keyName
                    }

                    Item { Layout.fillWidth: true }
                }

                // App icon + Action description + disabled tag
                RowLayout {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    Layout.alignment: Qt.AlignVCenter
                    spacing: 6

                    Loader {
                        active: kbRow.resolvedAppInfo !== null
                        visible: active
                        Layout.alignment: Qt.AlignVCenter
                        sourceComponent: ShortcutAppIcon {
                            boxSize: 20
                            iconName: kbRow.resolvedAppInfo?.iconName ?? ""
                            fallbackSymbol: kbRow.resolvedAppInfo?.fallbackSymbol ?? "apps"
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: {
                            const info = kbRow.resolvedAppInfo
                            return info
                                ? (info.displayLabel || info.name || kbRow.action)
                                : kbRow.action
                        }
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: kbRow.isCommented
                            ? ColorUtils.ensureReadable(Appearance.colors.colSubtext, root.colSurfaceL1, 4.5)
                            : ColorUtils.ensureReadable(Appearance.colors.colOnLayer1, root.colSurfaceL1, 5.0)
                        elide: Text.ElideRight
                        maximumLineCount: 1
                    }

                    Rectangle {
                        visible: kbRow.isCommented && !(root.narrowMode && kbRow.canEdit)
                        implicitHeight: 20
                        implicitWidth: disabledTagText.implicitWidth + 10
                        radius: Appearance.rounding.full
                        color: root.colSurfaceL2
                        border.width: 1
                        border.color: root.colBorderSubtle

                        StyledText {
                            id: disabledTagText
                            anchors.centerIn: parent
                            text: Translation.tr("Disabled")
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: ColorUtils.ensureReadable(Appearance.colors.colSubtext, root.colSurfaceL2, 5.0)
                        }
                    }
                }

                // Action buttons lazy-loaded strictly on hover or commented rows
                Loader {
                    id: rowActionsLoader
                    Layout.alignment: Qt.AlignVCenter
                    active: kbRow.canEdit && kbRow.editState === "display" && (kbRowHover.hovered || kbRow.isCommented)
                    visible: active
                    sourceComponent: rowActionsComp
                    onLoaded: if (item) item.row = kbRow
                }
            }

            // Inline edit form (external QML, compiled only when editing)
            Loader {
                id: editFormLoader
                active: kbRow.editState === "editing"
                visible: active
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.leftMargin: 10
                Layout.rightMargin: 10
                Layout.topMargin: active ? 4 : 0
                Layout.bottomMargin: active ? 12 : 0
                source: active ? Qt.resolvedUrl("CheatsheetKeybindForm.qml") : ""
                onLoaded: {
                    if (!item)
                        return
                    item.host = root
                    item.mode = "edit"
                    item.originalCombo = kbRow.keyCombo
                    item.initialActionRaw = kbRow.actionRaw
                    item.initialOptionsStr = kbRow.optionsStr
                    item.comboInput.comboText = kbRow.keyCombo
                    item.actionBuilder.actionText = kbRow.actionRaw
                    item.actionBuilder.optionsText = kbRow.optionsStr
                    item.actionBuilder.pickerMode = root.detectPickerModeForAction(kbRow.actionRaw)
                }
            }

            // Inline confirm disable strip (shared Component)
            Loader {
                id: confirmDeleteLoader
                active: kbRow.editState === "confirmDelete"
                visible: active
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                Layout.leftMargin: 10
                Layout.rightMargin: 10
                Layout.topMargin: active ? 4 : 0
                Layout.bottomMargin: active ? 12 : 0
                sourceComponent: confirmDeleteStripComp
                onLoaded: if (item) item.row = kbRow
            }
        }

        Rectangle {
            visible: kbRow.showDivider
            anchors {
                bottom: parent.bottom
                left: parent.left
                right: parent.right
                leftMargin: 10
                rightMargin: 10
            }
            height: 1
            color: root.colBorderSubtle
        }
    }
}
