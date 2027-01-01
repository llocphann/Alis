pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Layouts
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions

ColumnLayout {
    id: root
    Layout.fillWidth: true
    Layout.minimumWidth: 0
    spacing: 10

    property var rules: []
    property var workspaces: []
    property var outputNames: []
    property var runningWindows: []
    property bool busy: false

    signal saveRuleRequested(var payload)
    signal toggleRuleRequested(string fileRel, int ruleIndex)
    signal deleteRuleRequested(string fileRel, int ruleIndex)
    signal refreshRunningWindowsRequested()

    property string searchQuery: ""
    property bool editorOpen: false
    property bool pickerOpen: false
    property bool editingExisting: false
    property bool _pendingSave: false
    property bool _submitAttempted: false
    property string saveError: ""
    property string pendingDeleteKey: ""
    property string editFile: ""
    property int editIndex: -1
    property bool editEnabled: true
    property int _editPrimaryMatchIdx: 0
    property var preservedExtraMatches: []
    property var preservedMatch0ExtraKeys: ({})
    property var preservedExtraExcludes: []
    property var preservedExclude0ExtraKeys: ({})
    property var preservedExtraLines: []

    readonly property string _editingRuleDisplayLabel: {
        const appId = root.draftMatchAppId.trim()
        if (appId.length > 0)
            return appId
        const title = root.draftMatchTitle.trim()
        if (title.length > 0)
            return title
        const comment = root.draftComment.trim()
        if (comment.length > 0)
            return comment
        return ""
    }

    function _toJsList(raw): var {
        if (!raw || typeof raw === "string")
            return []
        if (Array.isArray(raw))
            return raw.slice()
        if (typeof raw.length === "number" && raw.length >= 0) {
            const out = []
            for (let i = 0; i < raw.length; ++i)
                out.push(raw[i])
            return out
        }
        return []
    }

    function _cloneClause(raw): var {
        const out = {}
        if (!raw || typeof raw !== "object")
            return out
        const keys = Object.keys(raw)
        for (let i = 0; i < keys.length; ++i) {
            const k = keys[i]
            if (raw[k] !== undefined && raw[k] !== null)
                out[k] = raw[k]
        }
        return out
    }

    function _formatClause(c): string {
        if (!c || typeof c !== "object")
            return ""
        const segs = []
        if (c["app-id"]) segs.push(`app=${c["app-id"]}`)
        if (c["title"]) segs.push(`title=${c["title"]}`)
        if (c["is-floating"]) segs.push(c["is-floating"] === "true" ? "floating" : "tiled")
        if (c["is-active"]) segs.push(c["is-active"] === "true" ? "active" : "inactive")
        if (c["at-startup"]) segs.push("startup")
        const keys = Object.keys(c)
        for (let i = 0; i < keys.length; ++i) {
            const k = keys[i]
            if (k !== "app-id" && k !== "title" && k !== "is-floating" && k !== "is-active" && k !== "at-startup")
                segs.push(`${k}=${c[k]}`)
        }
        return segs.join(" ")
    }

    readonly property string preservedSummaryText: {
        const parts = []
        const em = root._toJsList(root.preservedExtraMatches)
        if (em.length > 0) {
            const labels = em.map(c => root._formatClause(c)).filter(s => s.length > 0)
            parts.push(labels.length > 0
                ? Translation.tr("Extra match: %1").arg(labels.join(" · "))
                : Translation.tr("%1 extra match clause(s)").arg(em.length))
        }
        const ee = root._toJsList(root.preservedExtraExcludes)
        if (ee.length > 0) {
            const labels = ee.map(c => root._formatClause(c)).filter(s => s.length > 0)
            parts.push(labels.length > 0
                ? Translation.tr("Extra exclude: %1").arg(labels.join(" · "))
                : Translation.tr("%1 extra exclude clause(s)").arg(ee.length))
        }
        const el = root._toJsList(root.preservedExtraLines)
        if (el.length > 0)
            parts.push(Translation.tr("%1 custom KDL directive(s)").arg(el.length))
        return parts.length > 0 ? Translation.tr("Preserving %1.").arg(parts.join(" · ")) : ""
    }

    // Draft fields — match & exclude
    property string draftComment: ""
    property string draftMatchAppId: ""
    property string draftMatchTitle: ""
    property string draftMatchFloating: ""
    property string draftMatchActive: ""
    property string draftMatchAtStartup: ""
    property string draftExcludeAppId: ""
    property string draftExcludeTitle: ""

    // Draft fields — placement & behavior
    property string draftWorkspace: ""
    property string draftOutput: ""
    property string draftOpenFloating: "unset"
    property string draftOpenMaximized: "unset"
    property string draftOpenMaximizedToEdges: "unset"
    property string draftOpenFullscreen: "unset"
    property string draftOpenFocused: "unset"
    property string draftBlockOut: ""
    property string draftBlockOutKind: ""
    property string draftVrr: "unset"
    property string draftClipToGeometry: "unset"
    property string draftDrawBorderBg: "unset"

    // Draft fields — geometry & chrome
    property string draftCornerRadius: ""
    property string draftOpacity: ""
    property string draftColWidthMode: "unset"
    property string draftColWidthValue: ""
    property string draftWinHeightMode: "unset"
    property string draftWinHeightValue: ""
    property bool draftFloatPosEnabled: false
    property int draftFloatPosX: 0
    property int draftFloatPosY: 0
    property string draftFloatPosRelative: "top-left"
    property bool draftFocusRingOff: false
    property bool draftBorderOff: false
    property bool draftShadowOff: false

    readonly property var triStateOptions: [
        { displayName: Translation.tr("Default"), value: "unset" },
        { displayName: Translation.tr("Yes"), value: "true" },
        { displayName: Translation.tr("No"), value: "false" }
    ]
    readonly property var vrrRuleOptions: (NiriService.niriV2612Compositor || root.draftVrr === "fullscreen-only")
        ? root.triStateOptions.concat([{ displayName: Translation.tr("Fullscreen only"), value: "fullscreen-only" }])
        : root.triStateOptions
    readonly property var matchFloatingOptions: [
        { displayName: Translation.tr("Any layout"), value: "" },
        { displayName: Translation.tr("Floating only"), value: "true" },
        { displayName: Translation.tr("Tiled only"), value: "false" }
    ]
    readonly property var matchActiveOptions: [
        { displayName: Translation.tr("Any focus"), value: "" },
        { displayName: Translation.tr("Focused only"), value: "true" },
        { displayName: Translation.tr("Unfocused only"), value: "false" }
    ]
    readonly property var matchStartupOptions: [
        { displayName: Translation.tr("Any time"), value: "" },
        { displayName: Translation.tr("At startup only"), value: "true" },
        { displayName: Translation.tr("After startup"), value: "false" }
    ]
    readonly property var blockOutOptions: [
        { displayName: Translation.tr("Visible in capture"), value: "" },
        { displayName: Translation.tr("Hide in screencast"), value: "screencast" },
        { displayName: Translation.tr("Hide in screen capture"), value: "screen-capture" }
    ]
    readonly property var blockOutKindOptions: [
        { displayName: Translation.tr("Solid black (default)"), value: "" },
        { displayName: Translation.tr("Hide transparently"), value: "hide" }
    ]
    readonly property var sizeModeOptions: [
        { displayName: Translation.tr("Default"), value: "unset" },
        { displayName: Translation.tr("Auto (window decides)"), value: "auto" },
        { displayName: Translation.tr("Proportion (0.1–1.0)"), value: "proportion" },
        { displayName: Translation.tr("Fixed (px)"), value: "fixed" }
    ]
    readonly property var relativeToOptions: [
        { displayName: Translation.tr("Top-left"), value: "top-left" },
        { displayName: Translation.tr("Top-right"), value: "top-right" },
        { displayName: Translation.tr("Bottom-left"), value: "bottom-left" },
        { displayName: Translation.tr("Bottom-right"), value: "bottom-right" },
        { displayName: Translation.tr("Top"), value: "top" },
        { displayName: Translation.tr("Bottom"), value: "bottom" },
        { displayName: Translation.tr("Left"), value: "left" },
        { displayName: Translation.tr("Right"), value: "right" }
    ]
    readonly property var workspaceComboOptions: {
        const opts = [{ displayName: Translation.tr("Default workspace"), value: "" }]
        const list = root.workspaces ?? []
        const seen = {}
        for (let i = 0; i < list.length; ++i) {
            const name = String(list[i]?.name ?? "").trim()
            if (name.length > 0 && !seen[name]) {
                seen[name] = true
                opts.push({ displayName: name, value: name })
            }
        }
        const cur = root.draftWorkspace.trim()
        if (cur.length > 0 && !seen[cur])
            opts.push({ displayName: cur, value: cur })
        return opts
    }
    readonly property var outputComboOptions: {
        const opts = [{ displayName: Translation.tr("Default monitor"), value: "" }]
        const list = root.outputNames ?? []
        const seen = {}
        for (let i = 0; i < list.length; ++i) {
            const name = String(list[i] ?? "").trim()
            if (name.length > 0 && !seen[name]) {
                seen[name] = true
                opts.push({ displayName: name, value: name })
            }
        }
        const cur = root.draftOutput.trim()
        if (cur.length > 0 && !seen[cur])
            opts.push({ displayName: cur, value: cur })
        return opts
    }

    readonly property var filteredRules: {
        const all = root.rules ?? []
        const q = root.searchQuery.trim().toLowerCase()
        if (q.length === 0)
            return all
        return all.filter(r => {
            const hay = [
                String(r.comment ?? ""),
                String(r.file ?? ""),
                root.ruleTitle(r),
                root.ruleMatchSubtitle(r),
                root.ruleBehaviorSummary(r)
            ].join(" ").toLowerCase()
            return hay.indexOf(q) >= 0
        })
    }

    property bool _syncingForm: false

    onRulesChanged: {
        root.pendingDeleteKey = ""
        if (root._pendingSave) {
            root._pendingSave = false
            root._submitAttempted = false
            root.saveError = ""
            root.editorOpen = false
            root.pickerOpen = false
        }
    }

    function notifySaveSucceeded(): void {
        root._pendingSave = false
        root._submitAttempted = false
        root.saveError = ""
        root.editorOpen = false
        root.pickerOpen = false
    }

    function notifySaveFailed(message: string): void {
        root._pendingSave = false
        root.saveError = String(message || Translation.tr("Failed to save window rule."))
        root.editorOpen = true
    }

    function isValidOpacity(raw: string): bool {
        const s = String(raw ?? "").trim()
        if (s.length === 0) return true
        const n = Number(s)
        return !isNaN(n) && isFinite(n) && n >= 0.0 && n <= 1.0
    }

    function isValidRadius(raw: string): bool {
        const s = String(raw ?? "").trim()
        if (s.length === 0) return true
        const n = Number(s)
        return !isNaN(n) && isFinite(n) && n >= 0.0
    }

    function sizeValueError(mode: string, raw: string, label: string): string {
        if (mode !== "proportion" && mode !== "fixed")
            return ""
        const s = String(raw ?? "").trim()
        if (s.length === 0)
            return Translation.tr("%1 requires a positive value.").arg(label)
        const n = Number(s)
        if (isNaN(n) || !isFinite(n) || n <= 0)
            return Translation.tr("%1 must be a positive number.").arg(label)
        if (mode === "proportion" && n > 1.0)
            return Translation.tr("%1 proportion must be between 0.05 and 1.0.").arg(label)
        if (mode === "fixed" && Math.round(n) <= 0)
            return Translation.tr("%1 fixed size must be at least 1 px.").arg(label)
        return ""
    }

    function hasAnyMatchCondition(): bool {
        return root.draftMatchAppId.trim().length > 0
            || root.draftMatchTitle.trim().length > 0
            || root.draftMatchFloating.length > 0
            || root.draftMatchActive.length > 0
            || root.draftMatchAtStartup.length > 0
            || Object.keys(root.preservedMatch0ExtraKeys ?? {}).length > 0
            || (root.preservedExtraMatches?.length ?? 0) > 0
    }

    readonly property string draftValidationError: {
        const widthErr = root.sizeValueError(root.draftColWidthMode, root.draftColWidthValue, Translation.tr("Column width"))
        if (widthErr.length > 0)
            return widthErr
        const heightErr = root.sizeValueError(root.draftWinHeightMode, root.draftWinHeightValue, Translation.tr("Window height"))
        if (heightErr.length > 0)
            return heightErr
        if (!root.isValidOpacity(root.draftOpacity))
            return Translation.tr("Opacity must be a number between 0.0 and 1.0.")
        if (!root.isValidRadius(root.draftCornerRadius))
            return Translation.tr("Corner radius must be a non-negative number.")
        if (root._submitAttempted && !root.hasAnyMatchCondition())
            return Translation.tr("Add at least one match condition (App ID, Title, or window state).")
        return ""
    }

    function ensureEditorVisible(): void {
        if (!ruleEditorCard || !ruleEditorCard.visible)
            return
        let p = root.parent
        let flick = null
        while (p) {
            if (p.hasOwnProperty("contentY") && p.hasOwnProperty("contentHeight") && p.contentItem && p.interactive) {
                flick = p
                break
            }
            p = p.parent
        }
        if (!flick || flick.height <= 0 || flick.contentHeight <= flick.height)
            return
        const pos = ruleEditorCard.mapToItem(flick.contentItem, 0, 0)
        const formTop = pos.y
        const formHeight = Math.max(ruleEditorCard.height, ruleEditorCard.implicitHeight)
        const formBottom = formTop + formHeight
        const viewTop = flick.contentY
        const viewBottom = flick.contentY + flick.height
        if (formTop >= viewTop + 8 && formBottom <= viewBottom - 8)
            return
        const maxY = Math.max(0, flick.contentHeight - flick.height)
        let targetY = viewTop
        if (formTop < viewTop + 8 || formHeight > flick.height - 24)
            targetY = formTop - 16
        else if (formBottom > viewBottom - 8)
            targetY = formBottom - flick.height + 16
        targetY = Math.max(0, Math.min(targetY, maxY))
        if (flick.hasOwnProperty("scrollTargetY"))
            flick.scrollTargetY = targetY
        flick.contentY = targetY
    }

    Timer {
        id: scrollToEditorTimer
        interval: 50
        repeat: false
        onTriggered: root.ensureEditorVisible()
    }

    function syncFormFields(): void {
        root._syncingForm = true
        if (typeof wrCommentField !== "undefined" && wrCommentField.text !== root.draftComment)
            wrCommentField.text = root.draftComment
        if (typeof wrMatchAppIdField !== "undefined" && wrMatchAppIdField.text !== root.draftMatchAppId)
            wrMatchAppIdField.text = root.draftMatchAppId
        if (typeof wrMatchTitleField !== "undefined" && wrMatchTitleField.text !== root.draftMatchTitle)
            wrMatchTitleField.text = root.draftMatchTitle
        if (typeof wrExcludeAppIdField !== "undefined" && wrExcludeAppIdField.text !== root.draftExcludeAppId)
            wrExcludeAppIdField.text = root.draftExcludeAppId
        if (typeof wrExcludeTitleField !== "undefined" && wrExcludeTitleField.text !== root.draftExcludeTitle)
            wrExcludeTitleField.text = root.draftExcludeTitle
        if (typeof wrColWidthField !== "undefined" && wrColWidthField.text !== root.draftColWidthValue)
            wrColWidthField.text = root.draftColWidthValue
        if (typeof wrWinHeightField !== "undefined" && wrWinHeightField.text !== root.draftWinHeightValue)
            wrWinHeightField.text = root.draftWinHeightValue
        if (typeof wrCornerRadiusField !== "undefined" && wrCornerRadiusField.text !== root.draftCornerRadius)
            wrCornerRadiusField.text = root.draftCornerRadius
        if (typeof wrOpacityField !== "undefined" && wrOpacityField.text !== root.draftOpacity)
            wrOpacityField.text = root.draftOpacity
        if (typeof wrFloatPosXSpin !== "undefined" && wrFloatPosXSpin.value !== root.draftFloatPosX)
            wrFloatPosXSpin.value = root.draftFloatPosX
        if (typeof wrFloatPosYSpin !== "undefined" && wrFloatPosYSpin.value !== root.draftFloatPosY)
            wrFloatPosYSpin.value = root.draftFloatPosY
        root._syncingForm = false
    }

    onDraftCommentChanged: if (typeof wrCommentField !== "undefined" && !wrCommentField.activeFocus && wrCommentField.text !== root.draftComment) wrCommentField.text = root.draftComment
    onDraftMatchAppIdChanged: if (typeof wrMatchAppIdField !== "undefined" && !wrMatchAppIdField.activeFocus && wrMatchAppIdField.text !== root.draftMatchAppId) wrMatchAppIdField.text = root.draftMatchAppId
    onDraftMatchTitleChanged: if (typeof wrMatchTitleField !== "undefined" && !wrMatchTitleField.activeFocus && wrMatchTitleField.text !== root.draftMatchTitle) wrMatchTitleField.text = root.draftMatchTitle
    onDraftExcludeAppIdChanged: if (typeof wrExcludeAppIdField !== "undefined" && !wrExcludeAppIdField.activeFocus && wrExcludeAppIdField.text !== root.draftExcludeAppId) wrExcludeAppIdField.text = root.draftExcludeAppId
    onDraftExcludeTitleChanged: if (typeof wrExcludeTitleField !== "undefined" && !wrExcludeTitleField.activeFocus && wrExcludeTitleField.text !== root.draftExcludeTitle) wrExcludeTitleField.text = root.draftExcludeTitle
    onDraftColWidthValueChanged: if (typeof wrColWidthField !== "undefined" && !wrColWidthField.activeFocus && wrColWidthField.text !== root.draftColWidthValue) wrColWidthField.text = root.draftColWidthValue
    onDraftWinHeightValueChanged: if (typeof wrWinHeightField !== "undefined" && !wrWinHeightField.activeFocus && wrWinHeightField.text !== root.draftWinHeightValue) wrWinHeightField.text = root.draftWinHeightValue
    onDraftCornerRadiusChanged: if (typeof wrCornerRadiusField !== "undefined" && !wrCornerRadiusField.activeFocus && wrCornerRadiusField.text !== root.draftCornerRadius) wrCornerRadiusField.text = root.draftCornerRadius
    onDraftOpacityChanged: if (typeof wrOpacityField !== "undefined" && !wrOpacityField.activeFocus && wrOpacityField.text !== root.draftOpacity) wrOpacityField.text = root.draftOpacity

    function escapeRegexExact(raw: string): string {
        const escaped = String(raw ?? "").replace(/[.*+?^${}()|[\]\\]/g, "\\$&")
        return escaped.length > 0 ? `^${escaped}$` : ""
    }

    function choiceIndex(options, value): int {
        for (let i = 0; i < options.length; ++i) {
            if (String(options[i].value) === String(value))
                return i
        }
        return 0
    }

    function openNew(): void {
        root.pendingDeleteKey = ""
        root._pendingSave = false
        root._submitAttempted = false
        root.saveError = ""
        root.editingExisting = false
        root.editFile = ""
        root.editIndex = -1
        root.editEnabled = true
        root._editPrimaryMatchIdx = 0
        root.preservedExtraMatches = []
        root.preservedMatch0ExtraKeys = ({})
        root.preservedExtraExcludes = []
        root.preservedExclude0ExtraKeys = ({})
        root.preservedExtraLines = []

        root.draftComment = ""
        root.draftMatchAppId = ""
        root.draftMatchTitle = ""
        root.draftMatchFloating = ""
        root.draftMatchActive = ""
        root.draftMatchAtStartup = ""
        root.draftExcludeAppId = ""
        root.draftExcludeTitle = ""

        root.draftWorkspace = ""
        root.draftOutput = ""
        root.draftOpenFloating = "unset"
        root.draftOpenMaximized = "unset"
        root.draftOpenMaximizedToEdges = "unset"
        root.draftOpenFullscreen = "unset"
        root.draftOpenFocused = "unset"
        root.draftBlockOut = ""
        root.draftBlockOutKind = ""
        root.draftVrr = "unset"
        root.draftClipToGeometry = "unset"
        root.draftDrawBorderBg = "unset"

        root.draftCornerRadius = ""
        root.draftOpacity = ""
        root.draftColWidthMode = "unset"
        root.draftColWidthValue = ""
        root.draftWinHeightMode = "unset"
        root.draftWinHeightValue = ""
        root.draftFloatPosEnabled = false
        root.draftFloatPosX = 0
        root.draftFloatPosY = 0
        root.draftFloatPosRelative = "top-left"
        root.draftFocusRingOff = false
        root.draftBorderOff = false
        root.draftShadowOff = false

        root.syncFormFields()
        root.pickerOpen = false
        root.editorOpen = true
        scrollToEditorTimer.restart()
    }

    function openEdit(rule): void {
        root.pendingDeleteKey = ""
        root._pendingSave = false
        root._submitAttempted = false
        root.saveError = ""
        root.editingExisting = true
        root.editFile = String(rule.file ?? "")
        root.editIndex = Number(rule.index ?? -1)
        root.editEnabled = Boolean(rule.enabled ?? true)

        const matches = root._toJsList(rule.matches).map(c => root._cloneClause(c))
        let primaryMatchIdx = 0
        if (matches.length > 1 && !matches[0]["app-id"]) {
            for (let i = 1; i < matches.length; ++i) {
                if (matches[i]["app-id"]) {
                    primaryMatchIdx = i
                    break
                }
            }
        }
        root._editPrimaryMatchIdx = primaryMatchIdx
        const m0 = matches.length > 0 ? matches[primaryMatchIdx] : ({})
        const extraMatches = []
        for (let i = 0; i < matches.length; ++i) {
            if (i !== primaryMatchIdx)
                extraMatches.push(matches[i])
        }
        root.preservedExtraMatches = extraMatches
        const m0Extra = {}
        for (const k in m0) {
            if (k !== "app-id" && k !== "title" && k !== "is-floating" && k !== "is-active" && k !== "at-startup")
                m0Extra[k] = m0[k]
        }
        root.preservedMatch0ExtraKeys = m0Extra

        const excludes = root._toJsList(rule.excludes).map(c => root._cloneClause(c))
        const e0 = excludes.length > 0 ? excludes[0] : ({})
        root.preservedExtraExcludes = excludes.length > 1 ? excludes.slice(1) : []
        const e0Extra = {}
        for (const k in e0) {
            if (k !== "app-id" && k !== "title")
                e0Extra[k] = e0[k]
        }
        root.preservedExclude0ExtraKeys = e0Extra
        root.preservedExtraLines = root._toJsList(rule.extra_lines).map(line => String(line))

        root.draftComment = String(rule.comment ?? "")
        root.draftMatchAppId = String(m0["app-id"] ?? "")
        root.draftMatchTitle = String(m0["title"] ?? "")
        root.draftMatchFloating = String(m0["is-floating"] ?? "")
        root.draftMatchActive = String(m0["is-active"] ?? "")
        root.draftMatchAtStartup = String(m0["at-startup"] ?? "")
        root.draftExcludeAppId = String(e0["app-id"] ?? "")
        root.draftExcludeTitle = String(e0["title"] ?? "")

        const p = rule.props ?? ({})
        root.draftWorkspace = String(p.open_on_workspace ?? "")
        root.draftOutput = String(p.open_on_output ?? "")
        root.draftOpenFloating = String(p.open_floating ?? "unset")
        root.draftOpenMaximized = String(p.open_maximized ?? "unset")
        root.draftOpenMaximizedToEdges = String(p.open_maximized_to_edges ?? "unset")
        root.draftOpenFullscreen = String(p.open_fullscreen ?? "unset")
        root.draftOpenFocused = String(p.open_focused ?? "unset")
        root.draftBlockOut = String(p.block_out_from ?? "")
        root.draftBlockOutKind = String(p.block_out_from_kind ?? "")
        root.draftVrr = String(p.variable_refresh_rate ?? "unset")
        root.draftClipToGeometry = String(p.clip_to_geometry ?? "unset")
        root.draftDrawBorderBg = String(p.draw_border_with_background ?? "unset")

        root.draftCornerRadius = String(p.geometry_corner_radius ?? "")
        root.draftOpacity = String(p.opacity ?? "")
        root.draftColWidthMode = String(p.default_column_width_mode ?? "unset")
        root.draftColWidthValue = (root.draftColWidthMode === "proportion" || root.draftColWidthMode === "fixed")
            ? String(p.default_column_width_value ?? "")
            : ""
        root.draftWinHeightMode = String(p.default_window_height_mode ?? "unset")
        root.draftWinHeightValue = (root.draftWinHeightMode === "proportion" || root.draftWinHeightMode === "fixed")
            ? String(p.default_window_height_value ?? "")
            : ""
        root.draftFloatPosEnabled = Boolean(p.floating_pos_enabled ?? false)
        root.draftFloatPosX = Number(p.floating_pos_x ?? 0)
        root.draftFloatPosY = Number(p.floating_pos_y ?? 0)
        root.draftFloatPosRelative = String(p.floating_pos_relative_to ?? "top-left")
        root.draftFocusRingOff = Boolean(p.focus_ring_off ?? false)
        root.draftBorderOff = Boolean(p.border_off ?? false)
        root.draftShadowOff = Boolean(p.shadow_off ?? false)

        root.syncFormFields()
        root.pickerOpen = false
        root.editorOpen = true
        scrollToEditorTimer.restart()
    }

    function hasValidDraftMatch(): bool {
        return root.hasAnyMatchCondition()
            && root.isValidOpacity(root.draftOpacity)
            && root.isValidRadius(root.draftCornerRadius)
            && root.sizeValueError(root.draftColWidthMode, root.draftColWidthValue, Translation.tr("Column width")) === ""
            && root.sizeValueError(root.draftWinHeightMode, root.draftWinHeightValue, Translation.tr("Window height")) === ""
    }

    function submitRule(): void {
        root._submitAttempted = true
        if (!root.hasValidDraftMatch())
            return

        const m0 = Object.assign({}, root.preservedMatch0ExtraKeys ?? {})
        if (root.draftMatchAppId.trim().length > 0)
            m0["app-id"] = root.draftMatchAppId.trim()
        if (root.draftMatchTitle.trim().length > 0)
            m0["title"] = root.draftMatchTitle.trim()
        if (root.draftMatchFloating.length > 0)
            m0["is-floating"] = root.draftMatchFloating
        if (root.draftMatchActive.length > 0)
            m0["is-active"] = root.draftMatchActive
        if (root.draftMatchAtStartup.length > 0)
            m0["at-startup"] = root.draftMatchAtStartup

        const matches = []
        const extraMatches = root._toJsList(root.preservedExtraMatches)
        const insertAt = Math.max(0, Math.min(root._editPrimaryMatchIdx, extraMatches.length))
        for (let i = 0; i < extraMatches.length; ++i) {
            if (i === insertAt && Object.keys(m0).length > 0)
                matches.push(m0)
            matches.push(extraMatches[i])
        }
        if (insertAt >= extraMatches.length && Object.keys(m0).length > 0)
            matches.push(m0)

        const e0 = Object.assign({}, root.preservedExclude0ExtraKeys ?? {})
        if (root.draftExcludeAppId.trim().length > 0)
            e0["app-id"] = root.draftExcludeAppId.trim()
        if (root.draftExcludeTitle.trim().length > 0)
            e0["title"] = root.draftExcludeTitle.trim()

        const excludes = []
        if (Object.keys(e0).length > 0)
            excludes.push(e0)
        const extraExcludes = root._toJsList(root.preservedExtraExcludes)
        for (let i = 0; i < extraExcludes.length; ++i)
            excludes.push(extraExcludes[i])

        const colTrimmed = root.draftColWidthValue.trim()
        const winTrimmed = root.draftWinHeightValue.trim()
        const colVal = colTrimmed.length > 0 ? Number(colTrimmed) : NaN
        const winVal = winTrimmed.length > 0 ? Number(winTrimmed) : NaN
        const props = {
            open_on_workspace: root.draftWorkspace.trim(),
            open_on_output: root.draftOutput.trim(),
            open_floating: root.draftOpenFloating,
            open_maximized: root.draftOpenMaximized,
            open_maximized_to_edges: root.draftOpenMaximizedToEdges,
            open_fullscreen: root.draftOpenFullscreen,
            open_focused: root.draftOpenFocused,
            block_out_from: root.draftBlockOut,
            block_out_from_kind: root.draftBlockOut.length > 0 ? root.draftBlockOutKind : "",
            variable_refresh_rate: root.draftVrr,
            clip_to_geometry: root.draftClipToGeometry,
            draw_border_with_background: root.draftDrawBorderBg,
            geometry_corner_radius: root.draftCornerRadius.trim(),
            opacity: root.draftOpacity.trim(),
            default_column_width_mode: root.draftColWidthMode,
            default_column_width_value: isNaN(colVal) ? (root.draftColWidthMode === "fixed" ? 900 : 0.5) : colVal,
            default_window_height_mode: root.draftWinHeightMode,
            default_window_height_value: isNaN(winVal) ? (root.draftWinHeightMode === "fixed" ? 600 : 0.5) : winVal,
            floating_pos_enabled: root.draftFloatPosEnabled,
            floating_pos_x: root.draftFloatPosX,
            floating_pos_y: root.draftFloatPosY,
            floating_pos_relative_to: root.draftFloatPosRelative,
            focus_ring_off: root.draftFocusRingOff,
            border_off: root.draftBorderOff,
            shadow_off: root.draftShadowOff
        }

        const payload = {
            enabled: root.editEnabled,
            comment: root.draftComment.trim(),
            matches: matches,
            excludes: excludes,
            props: props,
            extra_lines: root.preservedExtraLines ?? []
        }
        if (root.editingExisting) {
            payload.file = root.editFile
            payload.index = root.editIndex
        }
        root._pendingSave = true
        root.saveError = ""
        root.saveRuleRequested(payload)
    }

    function ruleTitle(rule): string {
        const comment = String(rule?.comment ?? "").trim()
        if (comment.length > 0)
            return comment
        const matches = root._toJsList(rule?.matches)
        for (let i = 0; i < matches.length; ++i) {
            if (matches[i] && matches[i]["app-id"])
                return String(matches[i]["app-id"])
        }
        for (let i = 0; i < matches.length; ++i) {
            if (matches[i] && matches[i]["title"])
                return String(matches[i]["title"])
        }
        const m0 = matches.length > 0 ? matches[0] : null
        if (m0) {
            if (m0["is-floating"] === "true")
                return Translation.tr("Floating windows")
            if (m0["is-active"] === "false")
                return Translation.tr("Unfocused windows")
        }
        return Translation.tr("Window rule")
    }

    function ruleMatchSubtitle(rule): string {
        const parts = []
        const matches = root._toJsList(rule?.matches)
        for (let i = 0; i < matches.length; ++i) {
            const formatted = root._formatClause(matches[i])
            if (formatted.length > 0)
                parts.push(formatted)
        }
        const excludes = root._toJsList(rule?.excludes)
        for (let i = 0; i < excludes.length; ++i) {
            const formatted = root._formatClause(excludes[i])
            if (formatted.length > 0)
                parts.push("!" + formatted)
        }
        return parts.join(" · ")
    }

    function ruleBehaviorSummary(rule): string {
        const p = rule?.props ?? {}
        const parts = []
        if (String(p.open_on_workspace ?? "").length > 0)
            parts.push(Translation.tr("Workspace %1").arg(p.open_on_workspace))
        if (String(p.open_on_output ?? "").length > 0)
            parts.push(Translation.tr("Monitor %1").arg(p.open_on_output))
        if (p.open_floating === "true") parts.push(Translation.tr("Floating"))
        else if (p.open_floating === "false") parts.push(Translation.tr("Tiled"))
        if (p.open_maximized === "true") parts.push(Translation.tr("Maximized"))
        else if (p.open_maximized === "false") parts.push(Translation.tr("Unmaximized"))
        if (p.open_maximized_to_edges === "true") parts.push(Translation.tr("Max to edges"))
        else if (p.open_maximized_to_edges === "false") parts.push(Translation.tr("No edge max"))
        if (p.open_fullscreen === "true") parts.push(Translation.tr("Fullscreen"))
        else if (p.open_fullscreen === "false") parts.push(Translation.tr("No fullscreen"))
        if (p.open_focused === "true") parts.push(Translation.tr("Focused"))
        else if (p.open_focused === "false") parts.push(Translation.tr("No focus"))
        if (String(p.block_out_from ?? "").length > 0) {
            const kindLabel = String(p.block_out_from_kind ?? "")
            parts.push(kindLabel.length > 0
                ? Translation.tr("Block: %1 (%2)").arg(p.block_out_from).arg(kindLabel)
                : Translation.tr("Block: %1").arg(p.block_out_from))
        }
        if (p.variable_refresh_rate === "true") parts.push(Translation.tr("VRR"))
        else if (p.variable_refresh_rate === "false") parts.push(Translation.tr("No VRR"))
        else if (p.variable_refresh_rate === "fullscreen-only") parts.push(Translation.tr("VRR (fullscreen)"))
        if (String(p.opacity ?? "").length > 0)
            parts.push(Translation.tr("Opacity %1").arg(p.opacity))
        if (String(p.geometry_corner_radius ?? "").length > 0)
            parts.push(Translation.tr("Radius %1 px").arg(p.geometry_corner_radius))
        if (p.default_column_width_mode === "proportion")
            parts.push(Translation.tr("Width %1%").arg(Math.round(Number(p.default_column_width_value ?? 0.5) * 100)))
        else if (p.default_column_width_mode === "fixed")
            parts.push(Translation.tr("Width %1 px").arg(p.default_column_width_value))
        else if (p.default_column_width_mode === "auto")
            parts.push(Translation.tr("Auto width"))
        if (p.default_window_height_mode === "proportion")
            parts.push(Translation.tr("Height %1%").arg(Math.round(Number(p.default_window_height_value ?? 0.5) * 100)))
        else if (p.default_window_height_mode === "fixed")
            parts.push(Translation.tr("Height %1 px").arg(p.default_window_height_value))
        else if (p.default_window_height_mode === "auto")
            parts.push(Translation.tr("Auto height"))
        if (p.clip_to_geometry === "true")
            parts.push(Translation.tr("Clip geometry"))
        else if (p.clip_to_geometry === "false")
            parts.push(Translation.tr("No clip"))
        if (p.floating_pos_enabled)
            parts.push(Translation.tr("Pos %1,%2").arg(p.floating_pos_x).arg(p.floating_pos_y))
        if (p.border_off) parts.push(Translation.tr("No border"))
        if (p.focus_ring_off) parts.push(Translation.tr("No ring"))
        if (p.shadow_off) parts.push(Translation.tr("No shadow"))
        const extraCount = rule?.extra_lines?.length ?? 0
        if (extraCount > 0)
            parts.push(Translation.tr("+%1 custom").arg(extraCount))
        return parts.length > 0 ? parts.join(" · ") : Translation.tr("Custom window rule")
    }

    // Header: Search + New rule
    RowLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 8

        MaterialTextField {
            id: wrFilterField
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            placeholderText: Translation.tr("Filter window rules...")
            onTextEdited: root.searchQuery = text
        }

        RippleButton {
            implicitHeight: 34
            implicitWidth: newRuleBtnRow.implicitWidth + 20
            buttonRadius: 8
            colBackground: root.editorOpen ? SettingsMaterialPreset.controlSurface : Appearance.colors.colPrimary
            colBackgroundHover: root.editorOpen ? SettingsMaterialPreset.controlSurfaceHover : Appearance.colors.colPrimaryHover
            onClicked: {
                if (root.editorOpen) {
                    root._pendingSave = false
                    root._submitAttempted = false
                    root.saveError = ""
                    root.editorOpen = false
                    root.pickerOpen = false
                } else {
                    root.openNew()
                }
            }
            contentItem: Item {
                Row {
                    id: newRuleBtnRow
                    anchors.centerIn: parent
                    spacing: 6
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.editorOpen ? "close" : "add"
                        iconSize: 16
                        color: root.editorOpen ? SettingsMaterialPreset.textColor : Appearance.colors.colOnPrimary
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.editorOpen ? Translation.tr("Close") : Translation.tr("Add rule")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.DemiBold
                        color: root.editorOpen ? SettingsMaterialPreset.textColor : Appearance.colors.colOnPrimary
                    }
                }
            }
        }
    }

    // Inline Add / Edit Form
    Rectangle {
        id: ruleEditorCard
        visible: root.editorOpen
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        implicitHeight: ruleFormCol.implicitHeight + 24
        radius: 10
        color: SettingsMaterialPreset.controlSurface
        border.width: 0

        ColumnLayout {
            id: ruleFormCol
            anchors {
                left: parent.left
                right: parent.right
                top: parent.top
                margins: 12
            }
            spacing: 10

            // Form header + Running window picker trigger
            RowLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 8

                StyledText {
                    objectName: "wrEditorHeaderTitle"
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.editingExisting
                        ? (root._editingRuleDisplayLabel.length > 0
                            ? Translation.tr("Edit rule: %1 (%2)").arg(root._editingRuleDisplayLabel).arg(root.editFile.split("/").pop())
                            : Translation.tr("Edit window rule (%1)").arg(root.editFile.split("/").pop()))
                        : Translation.tr("New app window rule")
                    font.pixelSize: Appearance.font.pixelSize.small
                    font.weight: Font.DemiBold
                    color: SettingsMaterialPreset.textColor
                    elide: Text.ElideRight
                }

                RippleButton {
                    id: pickWindowBtn
                    implicitHeight: 30
                    implicitWidth: pickBtnRow.implicitWidth + 16
                    buttonRadius: 7
                    toggled: root.pickerOpen
                    colBackground: Appearance.colors.colLayer2
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    colBackgroundToggled: SettingsMaterialPreset.pillSelectedColor
                    colBackgroundToggledHover: SettingsMaterialPreset.pillSelectedHoverColor
                    onClicked: {
                        root.pickerOpen = !root.pickerOpen
                        if (root.pickerOpen)
                            root.refreshRunningWindowsRequested()
                    }
                    contentItem: Item {
                        Row {
                            id: pickBtnRow
                            anchors.centerIn: parent
                            spacing: 5
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "ads_click"
                                iconSize: 15
                                color: pickWindowBtn.toggled ? SettingsMaterialPreset.pillSelectedTextColor : SettingsMaterialPreset.textColor
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: Translation.tr("Pick open window")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.Medium
                                color: pickWindowBtn.toggled ? SettingsMaterialPreset.pillSelectedTextColor : SettingsMaterialPreset.textColor
                            }
                        }
                    }
                }
            }

            // Running windows inline picker
            Rectangle {
                visible: root.pickerOpen
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: pickerCol.implicitHeight + 16
                radius: 8
                color: SettingsMaterialPreset.cardColor
                border.width: 0

                ColumnLayout {
                    id: pickerCol
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        margins: 8
                    }
                    spacing: 6

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: (root.runningWindows?.length ?? 0) > 0
                            ? Translation.tr("Click a running window to fill App ID (or App ID + Title):")
                            : Translation.tr("No running Niri windows detected.")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: SettingsMaterialPreset.secondaryTextColor
                        wrapMode: Text.WordWrap
                    }

                    Repeater {
                        model: root.runningWindows ?? []
                        delegate: RowLayout {
                            id: winPickRow
                            required property var modelData
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 6

                            RippleButton {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                implicitHeight: 30
                                buttonRadius: 6
                                colBackground: SettingsMaterialPreset.controlSurface
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                onClicked: {
                                    const appId = String(winPickRow.modelData.app_id ?? "")
                                    if (appId.length > 0) {
                                        root.draftMatchAppId = root.escapeRegexExact(appId)
                                        wrMatchAppIdField.text = root.draftMatchAppId
                                        root.saveError = ""
                                    }
                                    root.pickerOpen = false
                                }
                                contentItem: StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    anchors.left: parent.left
                                    anchors.right: parent.right
                                    anchors.leftMargin: 8
                                    anchors.rightMargin: 8
                                    text: `${winPickRow.modelData.app_id || "?"} — ${winPickRow.modelData.title || ""}`
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: SettingsMaterialPreset.textColor
                                    elide: Text.ElideRight
                                }
                            }

                            RippleButton {
                                visible: String(winPickRow.modelData.title ?? "").length > 0
                                implicitHeight: 30
                                implicitWidth: addTitleTxt.implicitWidth + 14
                                buttonRadius: 6
                                colBackground: Appearance.colors.colLayer2
                                colBackgroundHover: Appearance.colors.colLayer2Hover
                                onClicked: {
                                    const appId = String(winPickRow.modelData.app_id ?? "")
                                    const title = String(winPickRow.modelData.title ?? "")
                                    if (appId.length > 0) {
                                        root.draftMatchAppId = root.escapeRegexExact(appId)
                                        wrMatchAppIdField.text = root.draftMatchAppId
                                        root.saveError = ""
                                    }
                                    if (title.length > 0) {
                                        root.draftMatchTitle = root.escapeRegexExact(title)
                                        wrMatchTitleField.text = root.draftMatchTitle
                                        root.saveError = ""
                                    }
                                    root.pickerOpen = false
                                }
                                contentItem: StyledText {
                                    id: addTitleTxt
                                    text: Translation.tr("+ Title")
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    color: SettingsMaterialPreset.textColor
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                }
                            }
                        }
                    }
                }
            }

            // Label & Matching
            MaterialTextField {
                id: wrCommentField
                objectName: "wrCommentField"
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                placeholderText: Translation.tr("Optional note")
                onTextEdited: {
                    root.draftComment = text
                    if (root.saveError.length > 0) root.saveError = ""
                }
                onTextChanged: if (!root._syncingForm && root.draftComment !== text) {
                    root.draftComment = text
                    if (root.saveError.length > 0) root.saveError = ""
                }
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 460 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 8
                rowSpacing: 8

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Match App ID")

                    MaterialTextField {
                        id: wrMatchAppIdField
                        objectName: "wrMatchAppIdField"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        placeholderText: Translation.tr("Match App ID regex")
                        onTextEdited: {
                            root.draftMatchAppId = text
                            if (root.saveError.length > 0) root.saveError = ""
                        }
                        onTextChanged: if (!root._syncingForm && root.draftMatchAppId !== text) {
                            root.draftMatchAppId = text
                            if (root.saveError.length > 0) root.saveError = ""
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Match Title")

                    MaterialTextField {
                        id: wrMatchTitleField
                        objectName: "wrMatchTitleField"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        placeholderText: Translation.tr("Match Title regex")
                        onTextEdited: {
                            root.draftMatchTitle = text
                            if (root.saveError.length > 0) root.saveError = ""
                        }
                        onTextChanged: if (!root._syncingForm && root.draftMatchTitle !== text) {
                            root.draftMatchTitle = text
                            if (root.saveError.length > 0) root.saveError = ""
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Exclude App ID")

                    MaterialTextField {
                        id: wrExcludeAppIdField
                        objectName: "wrExcludeAppIdField"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        placeholderText: Translation.tr("Exclude App ID regex")
                        onTextEdited: {
                            root.draftExcludeAppId = text
                            if (root.saveError.length > 0) root.saveError = ""
                        }
                        onTextChanged: if (!root._syncingForm && root.draftExcludeAppId !== text) {
                            root.draftExcludeAppId = text
                            if (root.saveError.length > 0) root.saveError = ""
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Exclude Title")

                    MaterialTextField {
                        id: wrExcludeTitleField
                        objectName: "wrExcludeTitleField"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        placeholderText: Translation.tr("Exclude Title regex")
                        onTextEdited: {
                            root.draftExcludeTitle = text
                            if (root.saveError.length > 0) root.saveError = ""
                        }
                        onTextChanged: if (!root._syncingForm && root.draftExcludeTitle !== text) {
                            root.draftExcludeTitle = text
                            if (root.saveError.length > 0) root.saveError = ""
                        }
                    }
                }
            }

            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 540 * Appearance.fontSizeScale ? 3 : 1
                columnSpacing: 8
                rowSpacing: 8

                StyledComboBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    model: root.matchFloatingOptions
                    textRole: "displayName"
                    currentIndex: root.choiceIndex(model, root.draftMatchFloating)
                    onActivated: index => {
                        if (index >= 0 && index < model.length)
                            root.draftMatchFloating = model[index].value
                    }
                }

                StyledComboBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    model: root.matchActiveOptions
                    textRole: "displayName"
                    currentIndex: root.choiceIndex(model, root.draftMatchActive)
                    onActivated: index => {
                        if (index >= 0 && index < model.length)
                            root.draftMatchActive = model[index].value
                    }
                }

                StyledComboBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    model: root.matchStartupOptions
                    textRole: "displayName"
                    currentIndex: root.choiceIndex(model, root.draftMatchAtStartup)
                    onActivated: index => {
                        if (index >= 0 && index < model.length)
                            root.draftMatchAtStartup = model[index].value
                    }
                }
            }

            // Preserved multi-clause indicator
            StyledText {
                objectName: "wrPreservedClausesLabel"
                visible: root.preservedSummaryText.length > 0
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: root.preservedSummaryText
                font.pixelSize: Appearance.font.pixelSize.smaller
                color: Appearance.colors.colPrimary
                wrapMode: Text.WordWrap
            }

            SettingsDivider {}

            // Placement & Window Behavior
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 460 * Appearance.fontSizeScale ? 2 : 1
                columnSpacing: 8
                rowSpacing: 8

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Open on workspace")

                    StyledComboBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.workspaceComboOptions
                        textRole: "displayName"
                        currentIndex: root.choiceIndex(model, root.draftWorkspace)
                        onActivated: index => {
                            if (index >= 0 && index < model.length)
                                root.draftWorkspace = model[index].value
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Open on monitor")

                    StyledComboBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.outputComboOptions
                        textRole: "displayName"
                        currentIndex: root.choiceIndex(model, root.draftOutput)
                        onActivated: index => {
                            if (index >= 0 && index < model.length)
                                root.draftOutput = model[index].value
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Open floating")

                    StyledComboBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.triStateOptions
                        textRole: "displayName"
                        currentIndex: root.choiceIndex(model, root.draftOpenFloating)
                        onActivated: index => {
                            if (index >= 0 && index < model.length)
                                root.draftOpenFloating = model[index].value
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Open maximized")

                    StyledComboBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.triStateOptions
                        textRole: "displayName"
                        currentIndex: root.choiceIndex(model, root.draftOpenMaximized)
                        onActivated: index => {
                            if (index >= 0 && index < model.length)
                                root.draftOpenMaximized = model[index].value
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Open fullscreen")

                    StyledComboBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.triStateOptions
                        textRole: "displayName"
                        currentIndex: root.choiceIndex(model, root.draftOpenFullscreen)
                        onActivated: index => {
                            if (index >= 0 && index < model.length)
                                root.draftOpenFullscreen = model[index].value
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Open focused")

                    StyledComboBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.triStateOptions
                        textRole: "displayName"
                        currentIndex: root.choiceIndex(model, root.draftOpenFocused)
                        onActivated: index => {
                            if (index >= 0 && index < model.length)
                                root.draftOpenFocused = model[index].value
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Capture privacy")

                    StyledComboBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.blockOutOptions
                        textRole: "displayName"
                        currentIndex: root.choiceIndex(model, root.draftBlockOut)
                        onActivated: index => {
                            if (index >= 0 && index < model.length)
                                root.draftBlockOut = model[index].value
                        }
                    }

                    StyledComboBox {
                        visible: root.draftBlockOut.length > 0
                            && (NiriService.niriV2612Compositor || root.draftBlockOutKind.length > 0)
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.blockOutKindOptions
                        textRole: "displayName"
                        currentIndex: root.choiceIndex(model, root.draftBlockOutKind)
                        onActivated: index => {
                            if (index >= 0 && index < model.length)
                                root.draftBlockOutKind = model[index].value
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Variable refresh rate")

                    StyledComboBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.vrrRuleOptions
                        textRole: "displayName"
                        currentIndex: root.choiceIndex(model, root.draftVrr)
                        onActivated: index => {
                            if (index >= 0 && index < model.length)
                                root.draftVrr = model[index].value
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Open maximized to edges")

                    StyledComboBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.triStateOptions
                        textRole: "displayName"
                        currentIndex: root.choiceIndex(model, root.draftOpenMaximizedToEdges)
                        onActivated: index => {
                            if (index >= 0 && index < model.length)
                                root.draftOpenMaximizedToEdges = model[index].value
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Clip rounded geometry")

                    StyledComboBox {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        model: root.triStateOptions
                        textRole: "displayName"
                        currentIndex: root.choiceIndex(model, root.draftClipToGeometry)
                        onActivated: index => {
                            if (index >= 0 && index < model.length)
                                root.draftClipToGeometry = model[index].value
                        }
                    }
                }
            }

            SettingsDivider {}

            // Size & Styling
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 460 * Appearance.fontSizeScale ? 2 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 8
                rowSpacing: 8

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Column width override")

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 6

                        StyledComboBox {
                            id: wrColWidthModeCombo
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            model: root.sizeModeOptions
                            textRole: "displayName"
                            currentIndex: root.choiceIndex(model, root.draftColWidthMode)
                            onActivated: index => {
                                if (index < 0 || index >= model.length)
                                    return
                                const prevMode = root.draftColWidthMode
                                const nextMode = model[index].value
                                root.draftColWidthMode = nextMode
                                root.saveError = ""
                                const trimmed = root.draftColWidthValue.trim()
                                const cur = trimmed.length > 0 ? Number(trimmed) : NaN
                                if (nextMode === "proportion") {
                                    if (trimmed.length === 0 || prevMode === "fixed" || isNaN(cur) || !isFinite(cur) || cur <= 0 || cur > 1.0) {
                                        root.draftColWidthValue = "0.5"
                                        if (wrColWidthField.text !== root.draftColWidthValue)
                                            wrColWidthField.text = root.draftColWidthValue
                                    }
                                } else if (nextMode === "fixed") {
                                    if (trimmed.length === 0 || prevMode === "proportion" || isNaN(cur) || !isFinite(cur) || cur < 1) {
                                        root.draftColWidthValue = "900"
                                        if (wrColWidthField.text !== root.draftColWidthValue)
                                            wrColWidthField.text = root.draftColWidthValue
                                    }
                                }
                            }
                        }

                        MaterialTextField {
                            id: wrColWidthField
                            visible: root.draftColWidthMode === "proportion" || root.draftColWidthMode === "fixed"
                            Layout.preferredWidth: 96
                            placeholderText: root.draftColWidthMode === "fixed" ? "900" : "0.5"
                            onTextEdited: {
                                root.saveError = ""
                                root.draftColWidthValue = text
                            }
                            onTextChanged: {
                                if (!root._syncingForm && root.draftColWidthValue !== text) {
                                    root.saveError = ""
                                    root.draftColWidthValue = text
                                }
                            }
                        }
                    }
                }

                ContentSubsection {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    title: Translation.tr("Window height override")

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 6

                        StyledComboBox {
                            id: wrWinHeightModeCombo
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            model: root.sizeModeOptions
                            textRole: "displayName"
                            currentIndex: root.choiceIndex(model, root.draftWinHeightMode)
                            onActivated: index => {
                                if (index < 0 || index >= model.length)
                                    return
                                const prevMode = root.draftWinHeightMode
                                const nextMode = model[index].value
                                root.draftWinHeightMode = nextMode
                                root.saveError = ""
                                const trimmed = root.draftWinHeightValue.trim()
                                const cur = trimmed.length > 0 ? Number(trimmed) : NaN
                                if (nextMode === "proportion") {
                                    if (trimmed.length === 0 || prevMode === "fixed" || isNaN(cur) || !isFinite(cur) || cur <= 0 || cur > 1.0) {
                                        root.draftWinHeightValue = "0.5"
                                        if (wrWinHeightField.text !== root.draftWinHeightValue)
                                            wrWinHeightField.text = root.draftWinHeightValue
                                    }
                                } else if (nextMode === "fixed") {
                                    if (trimmed.length === 0 || prevMode === "proportion" || isNaN(cur) || !isFinite(cur) || cur < 1) {
                                        root.draftWinHeightValue = "600"
                                        if (wrWinHeightField.text !== root.draftWinHeightValue)
                                            wrWinHeightField.text = root.draftWinHeightValue
                                    }
                                }
                            }
                        }

                        MaterialTextField {
                            id: wrWinHeightField
                            visible: root.draftWinHeightMode === "proportion" || root.draftWinHeightMode === "fixed"
                            Layout.preferredWidth: 96
                            placeholderText: root.draftWinHeightMode === "fixed" ? "600" : "0.5"
                            onTextEdited: {
                                root.saveError = ""
                                root.draftWinHeightValue = text
                            }
                            onTextChanged: {
                                if (!root._syncingForm && root.draftWinHeightValue !== text) {
                                    root.saveError = ""
                                    root.draftWinHeightValue = text
                                }
                            }
                        }
                    }
                }

                MaterialTextField {
                    id: wrCornerRadiusField
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    placeholderText: Translation.tr("Corner radius (px)")
                    onTextEdited: {
                        root.saveError = ""
                        root.draftCornerRadius = text
                    }
                    onTextChanged: {
                        if (!root._syncingForm && root.draftCornerRadius !== text) {
                            root.saveError = ""
                            root.draftCornerRadius = text
                        }
                    }
                }

                MaterialTextField {
                    id: wrOpacityField
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    placeholderText: Translation.tr("Opacity (0.0–1.0)")
                    onTextEdited: {
                        root.saveError = ""
                        root.draftOpacity = text
                    }
                    onTextChanged: {
                        if (!root._syncingForm && root.draftOpacity !== text) {
                            root.saveError = ""
                            root.draftOpacity = text
                        }
                    }
                }
            }

            // Floating position & chrome overrides
            GridLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 540 * Appearance.fontSizeScale ? 3 : 1
                uniformCellWidths: columns > 1
                columnSpacing: 8
                rowSpacing: 4

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    buttonIcon: "border_clear"
                    text: Translation.tr("Disable border")
                    autoToggle: false
                    checked: root.draftBorderOff
                    onToggledByUser: nextChecked => root.draftBorderOff = nextChecked
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    buttonIcon: "radio_button_unchecked"
                    text: Translation.tr("Disable focus ring")
                    autoToggle: false
                    checked: root.draftFocusRingOff
                    onToggledByUser: nextChecked => root.draftFocusRingOff = nextChecked
                }

                SettingsSwitch {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    buttonIcon: "shadow"
                    text: Translation.tr("Disable shadow")
                    autoToggle: false
                    checked: root.draftShadowOff
                    onToggledByUser: nextChecked => root.draftShadowOff = nextChecked
                }
            }

            SettingsSwitch {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                buttonIcon: "open_with"
                text: Translation.tr("Custom floating position")
                autoToggle: false
                checked: root.draftFloatPosEnabled
                onToggledByUser: nextChecked => root.draftFloatPosEnabled = nextChecked
            }

            GridLayout {
                visible: root.draftFloatPosEnabled
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                columns: width >= 500 * Appearance.fontSizeScale ? 3 : 1
                columnSpacing: 8
                rowSpacing: 8

                ConfigSpinBox {
                    id: wrFloatPosXSpin
                    Layout.fillWidth: true
                    text: "X"
                    value: root.draftFloatPosX
                    from: -2000
                    to: 4000
                    stepSize: 8
                    onValueModified: value => {
                        if (!root._syncingForm)
                            root.draftFloatPosX = value
                    }
                }

                ConfigSpinBox {
                    id: wrFloatPosYSpin
                    Layout.fillWidth: true
                    text: "Y"
                    value: root.draftFloatPosY
                    from: -2000
                    to: 4000
                    stepSize: 8
                    onValueModified: value => {
                        if (!root._syncingForm)
                            root.draftFloatPosY = value
                    }
                }

                StyledComboBox {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    model: root.relativeToOptions
                    textRole: "displayName"
                    currentIndex: root.choiceIndex(model, root.draftFloatPosRelative)
                    onActivated: index => {
                        if (index >= 0 && index < model.length)
                            root.draftFloatPosRelative = model[index].value
                    }
                }
            }

            RowLayout {
                visible: root.saveError.length > 0 || root.draftValidationError.length > 0
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 6

                MaterialSymbol {
                    text: "error"
                    iconSize: Appearance.font.pixelSize.normal
                    color: Appearance.colors.colError
                }

                StyledText {
                    id: wrValidationErrorText
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.saveError.length > 0 ? root.saveError : root.draftValidationError
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    color: Appearance.colors.colError
                    wrapMode: Text.WordWrap
                }
            }

            RowLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 8

                Item { Layout.fillWidth: true }

                RippleButton {
                    implicitHeight: 34
                    implicitWidth: cancelRuleTxt.implicitWidth + 24
                    buttonRadius: 8
                    colBackground: Appearance.colors.colLayer2
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    onClicked: {
                        root._pendingSave = false
                        root._submitAttempted = false
                        root.saveError = ""
                        root.editorOpen = false
                        root.pickerOpen = false
                    }
                    contentItem: StyledText {
                        id: cancelRuleTxt
                        text: Translation.tr("Cancel")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: SettingsMaterialPreset.textColor
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                    }
                }

                RippleButton {
                    id: saveRuleBtn
                    objectName: "wrSaveRuleButton"
                    implicitHeight: 34
                    implicitWidth: saveRuleBtnRow.implicitWidth + 24
                    buttonRadius: 8
                    enabled: !root.busy && !root._pendingSave && root.hasValidDraftMatch()
                    opacity: enabled ? 1.0 : 0.55
                    colBackground: Appearance.colors.colPrimary
                    colBackgroundHover: Appearance.colors.colPrimaryHover
                    onClicked: root.submitRule()
                    contentItem: Item {
                        Row {
                            id: saveRuleBtnRow
                            anchors.centerIn: parent
                            spacing: 6
                            MaterialSymbol {
                                anchors.verticalCenter: parent.verticalCenter
                                text: "check"
                                iconSize: 16
                                color: saveRuleBtn.enabled ? Appearance.colors.colOnPrimary : SettingsMaterialPreset.textColor
                            }
                            StyledText {
                                anchors.verticalCenter: parent.verticalCenter
                                text: root.editingExisting ? Translation.tr("Save changes") : Translation.tr("Save rule")
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.weight: Font.DemiBold
                                color: saveRuleBtn.enabled ? Appearance.colors.colOnPrimary : SettingsMaterialPreset.textColor
                            }
                        }
                    }
                }
            }
        }
    }

    // Existing Rules List
    ColumnLayout {
        Layout.fillWidth: true
        Layout.minimumWidth: 0
        spacing: 6

        Repeater {
            model: root.filteredRules

            delegate: Rectangle {
                id: ruleCard
                required property var modelData
                required property int index
                readonly property bool isEnabled: Boolean(modelData.enabled ?? true)
                readonly property string ruleFile: String(modelData.file ?? "")
                readonly property int ruleIndex: Number(modelData.index ?? -1)
                readonly property string rowKey: ruleFile + ":" + ruleIndex + ":" + index
                readonly property bool confirmDelete: root.pendingDeleteKey === rowKey

                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: ruleCardCol.implicitHeight + 16
                radius: 10
                color: confirmDelete
                    ? ColorUtils.transparentize(Appearance.colors.colError, 0.88)
                    : ((root.editingExisting && root.editorOpen && root.editFile === ruleFile && root.editIndex === ruleIndex)
                        ? SettingsMaterialPreset.accentTint
                        : SettingsMaterialPreset.controlSurface)
                opacity: (isEnabled || confirmDelete) ? 1.0 : 0.62
                border.width: 0

                ColumnLayout {
                    id: ruleCardCol
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        topMargin: 8
                        leftMargin: 10
                        rightMargin: 8
                    }
                    spacing: 8

                    RowLayout {
                        id: ruleCardRow
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 8

                        MaterialSymbol {
                            Layout.alignment: Qt.AlignVCenter
                            text: ruleCard.isEnabled ? "rule" : "block"
                            iconSize: 18
                            color: ruleCard.isEnabled ? Appearance.colors.colPrimary : SettingsMaterialPreset.secondaryTextColor
                        }

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 2

                            RowLayout {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                spacing: 6

                                StyledText {
                                    objectName: "wrRuleTitleText"
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: root.ruleTitle(ruleCard.modelData)
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    font.weight: Font.DemiBold
                                    color: SettingsMaterialPreset.textColor
                                    elide: Text.ElideRight
                                }

                                StyledText {
                                    text: String(ruleCard.modelData.file ?? "").split("/").pop()
                                    font.pixelSize: Math.max(10, Appearance.font.pixelSize.smaller - 1)
                                    font.family: Appearance.font.family.monospace
                                    color: SettingsMaterialPreset.secondaryTextColor
                                }
                            }

                            StyledText {
                                objectName: "wrRuleSubtitleText"
                                visible: text.length > 0
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: root.ruleMatchSubtitle(ruleCard.modelData)
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                font.family: Appearance.font.family.monospace
                                color: SettingsMaterialPreset.secondaryTextColor
                                elide: Text.ElideRight
                            }

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: root.ruleBehaviorSummary(ruleCard.modelData)
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colPrimary
                                elide: Text.ElideRight
                            }
                        }

                        RowLayout {
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 4

                            RippleButton {
                                implicitWidth: 28
                                implicitHeight: 28
                                buttonRadius: 7
                                enabled: !root.busy
                                colBackground: "transparent"
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                onClicked: root.toggleRuleRequested(ruleCard.ruleFile, ruleCard.ruleIndex)
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: ruleCard.isEnabled ? "visibility" : "visibility_off"
                                    iconSize: 16
                                    color: ruleCard.isEnabled ? Appearance.colors.colPrimary : SettingsMaterialPreset.secondaryTextColor
                                }
                                StyledToolTip {
                                    text: ruleCard.isEnabled ? Translation.tr("Disable rule") : Translation.tr("Enable rule")
                                }
                            }

                            RippleButton {
                                objectName: "wrRuleEditButton"
                                implicitWidth: 28
                                implicitHeight: 28
                                buttonRadius: 7
                                enabled: !root.busy
                                colBackground: "transparent"
                                colBackgroundHover: SettingsMaterialPreset.controlSurfaceHover
                                onClicked: root.openEdit(ruleCard.modelData)
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: "edit"
                                    iconSize: 16
                                    color: SettingsMaterialPreset.textColor
                                }
                                StyledToolTip {
                                    text: Translation.tr("Edit rule")
                                }
                            }

                            RippleButton {
                                implicitWidth: 28
                                implicitHeight: 28
                                buttonRadius: 7
                                enabled: !root.busy
                                colBackground: ruleCard.confirmDelete ? ColorUtils.transparentize(Appearance.colors.colError, 0.85) : "transparent"
                                colBackgroundHover: ColorUtils.transparentize(Appearance.colors.colError, 0.85)
                                onClicked: root.pendingDeleteKey = ruleCard.confirmDelete ? "" : ruleCard.rowKey
                                contentItem: MaterialSymbol {
                                    horizontalAlignment: Text.AlignHCenter
                                    verticalAlignment: Text.AlignVCenter
                                    text: "delete"
                                    iconSize: 16
                                    color: Appearance.colors.colError
                                }
                                StyledToolTip {
                                    text: Translation.tr("Delete rule")
                                }
                            }
                        }
                    }

                    Loader {
                        id: confirmDeleteLoader
                        active: ruleCard.confirmDelete
                        visible: active
                        Layout.fillWidth: true

                        sourceComponent: Component {
                            RowLayout {
                                spacing: 8

                                MaterialSymbol {
                                    text: "warning"
                                    iconSize: Appearance.font.pixelSize.normal
                                    color: Appearance.colors.colError
                                }

                                StyledText {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    text: Translation.tr("Remove window rule \"%1\"?").arg(root.ruleTitle(ruleCard.modelData))
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    color: Appearance.colors.colOnLayer1
                                    wrapMode: Text.WordWrap
                                }

                                DialogButton {
                                    implicitHeight: 30
                                    buttonText: Translation.tr("Remove")
                                    colEnabled: Appearance.colors.colError
                                    enabled: !root.busy
                                    onClicked: {
                                        const f = ruleCard.ruleFile
                                        const idx = ruleCard.ruleIndex
                                        root.pendingDeleteKey = ""
                                        if (root.editingExisting && root.editFile === f && root.editIndex === idx) {
                                            root._pendingSave = false
                                            root._submitAttempted = false
                                            root.saveError = ""
                                            root.editorOpen = false
                                            root.pickerOpen = false
                                        }
                                        root.deleteRuleRequested(f, idx)
                                    }
                                }

                                DialogButton {
                                    implicitHeight: 30
                                    buttonText: Translation.tr("Cancel")
                                    onClicked: root.pendingDeleteKey = ""
                                }
                            }
                        }
                    }
                }
            }
        }

        StyledText {
            visible: root.filteredRules.length === 0
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            text: root.searchQuery.trim().length > 0
                ? Translation.tr("No window rules match your filter.")
                : Translation.tr("No per-app window rules configured yet.")
            font.pixelSize: Appearance.font.pixelSize.smaller
            color: SettingsMaterialPreset.secondaryTextColor
            wrapMode: Text.WordWrap
        }
    }
}
