pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs.modules.common

Singleton {
    id: root

    readonly property int layoutVersion: 1
    readonly property var records: Config.options?.background?.widgets?.outputOverrides ?? []

    function _clone(value): var {
        try {
            return JSON.parse(JSON.stringify(value ?? null))
        } catch (error) {
            return null
        }
    }

    function _outputName(value): string {
        return String(value ?? "").trim()
    }

    function _widgetKey(value): string {
        return String(value ?? "").trim()
    }

    function _basePath(widgetKey): string {
        const key = root._widgetKey(widgetKey)
        return key ? "background.widgets." + key : ""
    }

    function outputRecord(outputName): var {
        const name = root._outputName(outputName)
        if (!name)
            return null
        const list = root.records
        for (let i = 0; i < list.length; ++i) {
            const record = list[i]
            if (root._outputName(record?.output) === name)
                return record
        }
        return null
    }

    function hasInitializedOutput(outputName): bool {
        const record = root.outputRecord(outputName)
        return record !== null
            && Number(record.layoutVersion ?? 0) >= root.layoutVersion
    }

    function outputLayoutMatches(outputName, width, height): bool {
        const record = root.outputRecord(outputName)
        return record !== null
            && Number(record.layoutVersion ?? 0) >= root.layoutVersion
            && Math.round(Number(record.width ?? 0)) === Math.round(Number(width ?? 0))
            && Math.round(Number(record.height ?? 0)) === Math.round(Number(height ?? 0))
    }

    function _clamp01(value): real {
        const n = Number(value)
        if (!Number.isFinite(n))
            return 0
        return Math.max(0, Math.min(1, n))
    }

    function _roundRatio(value): real {
        return Math.round(root._clamp01(value) * 1000000) / 1000000
    }

    function computeFreeRatios(x, y, widgetWidth, widgetHeight, safeBounds): var {
        const left = Number(safeBounds?.left ?? safeBounds?.safeLeft ?? 0)
        const top = Number(safeBounds?.top ?? safeBounds?.safeTop ?? 0)
        const safeW = Math.max(0, Number(safeBounds?.width ?? safeBounds?.safeWidth ?? 0))
        const safeH = Math.max(0, Number(safeBounds?.height ?? safeBounds?.safeHeight ?? 0))
        const w = Math.max(0, Number(widgetWidth ?? 0))
        const h = Math.max(0, Number(widgetHeight ?? 0))
        const availW = Math.max(0, safeW - w)
        const availH = Math.max(0, safeH - h)
        const px = Number(x)
        const py = Number(y)
        return {
            xRatio: availW > 0 && Number.isFinite(px) ? root._roundRatio((px - left) / availW) : 0,
            yRatio: availH > 0 && Number.isFinite(py) ? root._roundRatio((py - top) / availH) : 0
        }
    }

    // Pure read-only position resolver for free-mode widgets across resolution,
    // scale, and rotation changes. Preserves legacy x/y-only configs without
    // mutating Config on startup.
    function resolveFreeCoordinates(
        override,
        outputRecord,
        widgetWidth,
        widgetHeight,
        safeBounds,
        refSafeBounds,
        screenWidth,
        screenHeight,
        fallbackX,
        fallbackY
    ): var {
        const curLeft = Number(safeBounds?.left ?? safeBounds?.safeLeft ?? 0)
        const curTop = Number(safeBounds?.top ?? safeBounds?.safeTop ?? 0)
        const curSafeW = Math.max(0, Number(safeBounds?.width ?? safeBounds?.safeWidth ?? 0))
        const curSafeH = Math.max(0, Number(safeBounds?.height ?? safeBounds?.safeHeight ?? 0))
        const w = Math.max(0, Number(widgetWidth ?? 0))
        const h = Math.max(0, Number(widgetHeight ?? 0))
        const curAvailW = Math.max(0, curSafeW - w)
        const curAvailH = Math.max(0, curSafeH - h)

        const rawX = override && Object.prototype.hasOwnProperty.call(override, "x")
            ? Number(override.x)
            : Number(fallbackX)
        const rawY = override && Object.prototype.hasOwnProperty.call(override, "y")
            ? Number(override.y)
            : Number(fallbackY)
        const safeRawX = Number.isFinite(rawX) ? rawX : curLeft
        const safeRawY = Number.isFinite(rawY) ? rawY : curTop

        const overrideRefW = override ? Math.round(Number(override.refWidth ?? 0)) : 0
        const overrideRefH = override ? Math.round(Number(override.refHeight ?? 0)) : 0
        const recRefW = outputRecord ? Math.round(Number(outputRecord.width ?? 0)) : 0
        const recRefH = outputRecord ? Math.round(Number(outputRecord.height ?? 0)) : 0
        const refW = overrideRefW > 0 ? overrideRefW : recRefW
        const refH = overrideRefH > 0 ? overrideRefH : recRefH

        const curW = Math.round(Number(screenWidth ?? 0))
        const curH = Math.round(Number(screenHeight ?? 0))
        const dimsChanged = refW > 0 && refH > 0 && curW > 0 && curH > 0
            && (curW !== refW || curH !== refH)

        const hasXRatio = override !== null
            && override !== undefined
            && Object.prototype.hasOwnProperty.call(override, "xRatio")
            && override.xRatio !== null
            && Number.isFinite(Number(override.xRatio))
        const hasYRatio = override !== null
            && override !== undefined
            && Object.prototype.hasOwnProperty.call(override, "yRatio")
            && override.yRatio !== null
            && Number.isFinite(Number(override.yRatio))
        const hasOverrideX = override !== null
            && override !== undefined
            && Object.prototype.hasOwnProperty.call(override, "x")
            && Number.isFinite(Number(override.x))
        const hasOverrideY = override !== null
            && override !== undefined
            && Object.prototype.hasOwnProperty.call(override, "y")
            && Number.isFinite(Number(override.y))

        const refLeft = Number(refSafeBounds?.left ?? curLeft)
        const refTop = Number(refSafeBounds?.top ?? curTop)
        const refSafeW = Number(refSafeBounds?.width ?? Math.max(0, refW - 2 * refLeft))
        const refSafeH = Number(refSafeBounds?.height ?? Math.max(0, refH - 2 * refTop))
        const refAvailW = Math.max(0, refSafeW - w)
        const refAvailH = Math.max(0, refSafeH - h)

        let resolvedX = safeRawX
        if ((dimsChanged || !hasOverrideX) && hasXRatio) {
            resolvedX = Math.round(curLeft + root._clamp01(Number(override.xRatio)) * curAvailW)
        } else if (dimsChanged && refW > 0 && refAvailW > 0 && Number.isFinite(rawX)) {
            const legacyRx = root._clamp01((rawX - refLeft) / refAvailW)
            resolvedX = Math.round(curLeft + legacyRx * curAvailW)
        }

        let resolvedY = safeRawY
        if ((dimsChanged || !hasOverrideY) && hasYRatio) {
            resolvedY = Math.round(curTop + root._clamp01(Number(override.yRatio)) * curAvailH)
        } else if (dimsChanged && refH > 0 && refAvailH > 0 && Number.isFinite(rawY)) {
            const legacyRy = root._clamp01((rawY - refTop) / refAvailH)
            resolvedY = Math.round(curTop + legacyRy * curAvailH)
        }

        return {
            x: Math.max(curLeft, Math.min(curLeft + curAvailW, resolvedX)),
            y: Math.max(curTop, Math.min(curTop + curAvailH, resolvedY))
        }
    }

    function widgetOverride(outputName, widgetKey): var {
        const record = root.outputRecord(outputName)
        const key = root._widgetKey(widgetKey)
        if (!record || !key || !record.widgets || typeof record.widgets !== "object")
            return null
        const value = record.widgets[key]
        return value && typeof value === "object" ? value : null
    }

    function hasValue(outputName, widgetKey, key): bool {
        const override = root.widgetOverride(outputName, widgetKey)
        return override !== null
            && Object.prototype.hasOwnProperty.call(override, String(key ?? ""))
    }

    function baseValue(widgetKey, key, fallback): var {
        const path = root._basePath(widgetKey)
        const valueKey = String(key ?? "")
        if (!path || !valueKey)
            return fallback
        return Config.getNestedValue(path + "." + valueKey, fallback)
    }

    function value(outputName, widgetKey, key, fallback): var {
        const valueKey = String(key ?? "")
        const override = root.widgetOverride(outputName, widgetKey)
        if (override !== null
                && Object.prototype.hasOwnProperty.call(override, valueKey))
            return override[valueKey]
        return root.baseValue(widgetKey, valueKey, fallback)
    }

    function outputAllowed(outputName): bool {
        void Config.revision
        const name = root._outputName(outputName)
        if (!name)
            return false
        const rawConfigured = Config.options?.background?.widgets?.screenList ?? []
        const configured = []
        for (let i = 0; i < (rawConfigured?.length ?? 0); ++i) {
            const configuredName = String(rawConfigured[i] ?? "")
            if (configuredName.length > 0)
                configured.push(configuredName)
        }
        if (configured.length === 0)
            return true
        if (configured.includes(name))
            return true
        const screens = Quickshell.screens
        void screens.length
        const connected = []
        for (let i = 0; i < screens.length; ++i) {
            const connectedName = String(screens[i]?.name ?? "")
            if (connectedName.length > 0)
                connected.push(connectedName)
        }
        return !configured.some(saved => connected.includes(String(saved ?? "")))
    }

    function enabled(outputName, widgetKey, fallback = false): bool {
        if (!root.outputAllowed(outputName))
            return false
        return Boolean(root.value(outputName, widgetKey, "enable", fallback))
    }

    function _normalizedRecords(): var {
        const result = []
        const byOutput = ({})
        for (const rawRecord of root.records) {
            const output = root._outputName(rawRecord?.output)
            if (!output)
                continue
            let record = byOutput[output]
            if (!record) {
                record = Object.assign({}, root._clone(rawRecord) ?? {}, {
                    output: output,
                    widgets: ({})
                })
                byOutput[output] = record
                result.push(record)
            }
            const widgets = rawRecord?.widgets
            if (!widgets || typeof widgets !== "object")
                continue
            for (const widgetKey of Object.keys(widgets)) {
                const value = widgets[widgetKey]
                if (!value || typeof value !== "object")
                    continue
                record.widgets[widgetKey] = Object.assign(
                    {}, record.widgets[widgetKey] ?? {}, root._clone(value) ?? {})
            }
        }
        return result
    }

    function setValues(outputName, widgetKey, values): bool {
        const output = root._outputName(outputName)
        const widget = root._widgetKey(widgetKey)
        const keys = values && typeof values === "object"
            ? Object.keys(values) : []
        if (!output || !widget || keys.length === 0)
            return false

        const list = root._normalizedRecords()
        let record = list.find(item => item.output === output)
        if (!record) {
            record = { output: output, widgets: ({}) }
            list.push(record)
        }
        const next = Object.assign({}, record.widgets[widget] ?? {})
        let changed = false
        for (const key of keys) {
            if (values[key] !== undefined && next[key] !== values[key]) {
                next[key] = values[key]
                changed = true
            }
        }
        const hasKey = key => Object.prototype.hasOwnProperty.call(values, key)
        if (hasKey("x") && !hasKey("xRatio") && Object.prototype.hasOwnProperty.call(next, "xRatio")) {
            delete next.xRatio
            changed = true
        }
        if (hasKey("y") && !hasKey("yRatio") && Object.prototype.hasOwnProperty.call(next, "yRatio")) {
            delete next.yRatio
            changed = true
        }
        if (!Object.prototype.hasOwnProperty.call(next, "xRatio")
                && !Object.prototype.hasOwnProperty.call(next, "yRatio")) {
            if (Object.prototype.hasOwnProperty.call(next, "refWidth")) {
                delete next.refWidth
                changed = true
            }
            if (Object.prototype.hasOwnProperty.call(next, "refHeight")) {
                delete next.refHeight
                changed = true
            }
        }
        if (!changed)
            return false
        record.widgets[widget] = next
        Config.setNestedValue("background.widgets.outputOverrides", list)
        return true
    }

    function setValue(outputName, widgetKey, key, value): bool {
        const valueKey = String(key ?? "").trim()
        if (!valueKey)
            return false
        const values = ({})
        values[valueKey] = value
        return root.setValues(outputName, widgetKey, values)
    }

    function setEnabled(outputName, widgetKey, enabled): bool {
        return root.setValue(outputName, widgetKey, "enable", Boolean(enabled))
    }

    function initializeOutputLayout(outputName, width, height, widgetValues): bool {
        const output = root._outputName(outputName)
        const outputWidth = Math.max(0, Math.round(Number(width) || 0))
        const outputHeight = Math.max(0, Math.round(Number(height) || 0))
        if (!output || outputWidth <= 0 || outputHeight <= 0
                || !widgetValues || typeof widgetValues !== "object")
            return false

        const list = root._normalizedRecords()
        let record = list.find(item => item.output === output)
        if (!record) {
            record = { output: output, widgets: ({}) }
            list.push(record)
        }
        for (const widgetKey of Object.keys(widgetValues)) {
            const values = widgetValues[widgetKey]
            if (!values || typeof values !== "object")
                continue
            record.widgets[widgetKey] = Object.assign(
                {}, record.widgets[widgetKey] ?? {}, values)
        }
        record.layoutVersion = root.layoutVersion
        record.width = outputWidth
        record.height = outputHeight
        Config.setNestedValue("background.widgets.outputOverrides", list)
        return true
    }

    function clearWidget(outputName, widgetKey): bool {
        const output = root._outputName(outputName)
        const widget = root._widgetKey(widgetKey)
        if (!output || !widget)
            return false
        const list = root._normalizedRecords()
        const index = list.findIndex(item => item.output === output)
        if (index < 0 || !list[index].widgets[widget])
            return false
        delete list[index].widgets[widget]
        if (Object.keys(list[index].widgets).length === 0
                && Number(list[index].layoutVersion ?? 0) === 0)
            list.splice(index, 1)
        Config.setNestedValue("background.widgets.outputOverrides", list)
        return true
    }

    function clearValues(outputName, widgetKey, keys): bool {
        const output = root._outputName(outputName)
        const widget = root._widgetKey(widgetKey)
        if (!output || !widget || !Array.isArray(keys) || keys.length === 0)
            return false
        const list = root._normalizedRecords()
        const index = list.findIndex(item => item.output === output)
        if (index < 0 || !list[index].widgets[widget])
            return false
        const next = Object.assign({}, list[index].widgets[widget])
        let changed = false
        for (const rawKey of keys) {
            const key = String(rawKey ?? "")
            if (key && Object.prototype.hasOwnProperty.call(next, key)) {
                delete next[key]
                changed = true
            }
        }
        if (!changed)
            return false
        if (Object.keys(next).length > 0)
            list[index].widgets[widget] = next
        else
            delete list[index].widgets[widget]
        if (Object.keys(list[index].widgets).length === 0
                && Number(list[index].layoutVersion ?? 0) === 0)
            list.splice(index, 1)
        Config.setNestedValue("background.widgets.outputOverrides", list)
        return true
    }

    function setGloballyEnabled(widgetKey, enabled): bool {
        const path = root._basePath(widgetKey)
        if (!path)
            return false
        Config.setNestedValue(path + ".enable", Boolean(enabled))
        root.clearEnableOverrides(widgetKey)
        return true
    }

    function clearEnableOverrides(targetWidgetKey = ""): bool {
        const list = root._normalizedRecords()
        const target = String(targetWidgetKey ?? "")
        let changed = false
        for (let i = 0; i < list.length; ++i) {
            const widgets = list[i].widgets
            for (const widgetKey of Object.keys(widgets)) {
                if (target.length > 0 && widgetKey !== target)
                    continue
                const override = widgets[widgetKey]
                if (!Object.prototype.hasOwnProperty.call(override, "enable"))
                    continue
                delete override.enable
                changed = true
                if (Object.keys(override).length === 0)
                    delete widgets[widgetKey]
            }
        }
        if (!changed)
            return false
        const next = list.filter(record => Object.keys(record.widgets).length > 0
            || Number(record.layoutVersion ?? 0) > 0)
        Config.setNestedValue("background.widgets.outputOverrides", next)
        return true
    }

    function clearOutput(outputName): bool {
        const output = root._outputName(outputName)
        if (!output)
            return false
        const list = root._normalizedRecords()
        const next = list.filter(item => item.output !== output)
        if (next.length === list.length)
            return false
        Config.setNestedValue("background.widgets.outputOverrides", next)
        return true
    }

    // Effective enable state across outputs: on if enabled on any saved output,
    // otherwise resolved against the first connected output (or base when none saved).
    function effectiveEnabled(widgetKey, fallback = false): bool {
        const saved = root.savedOutputNames()
        if (saved.length > 0) {
            for (let i = 0; i < saved.length; ++i)
                if (root.enabled(saved[i], widgetKey, fallback))
                    return true
            return false
        }
        const screens = Quickshell.screens
        const name = String(screens[0]?.name ?? "")
        return root.enabled(name, widgetKey, fallback)
    }

    function savedOutputNames(): list<string> {
        return root._normalizedRecords().map(record => record.output)
    }

    function diagnostics(): string {
        return JSON.stringify({
            layoutVersion: root.layoutVersion,
            records: root._normalizedRecords(),
            connectedOutputs: Quickshell.screens.map(screen => String(screen?.name ?? ""))
        })
    }
}
