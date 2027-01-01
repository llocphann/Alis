pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.modules.common.functions

/**
 * Per-wallpaper non-destructive transform and live color grading overrides.
 * Stored in Directories.stateUserPath + "/wallpaper-overrides.json" using
 * atomic FileView writes with 250ms debounce and a 500-entry LRU cap.
 */
Singleton {
    id: root

    readonly property string filePath: Directories.stateUserPath + "/wallpaper-overrides.json"
    readonly property int maxEntries: 500
    property bool ready: false
    property int revision: 0

    property var _order: []
    property var _entries: ({})
    property string _lastSavedPayload: ""

    readonly property bool enabled: Config.options?.background?.perWallpaperOverrides?.enable ?? true

    function canonicalPath(path: string): string {
        let p = String(path ?? "").trim()
        const hadFileScheme = p.startsWith("file://")
        p = FileUtils.trimFileProtocol(p).trim()
        if (hadFileScheme) {
            const qIdx = p.indexOf("?")
            if (qIdx >= 0)
                p = p.slice(0, qIdx)
            const hIdx = p.indexOf("#")
            if (hIdx >= 0)
                p = p.slice(0, hIdx)
            if (p.includes("%")) {
                try {
                    p = decodeURIComponent(p)
                } catch (_e) {}
            }
        }
        if (p.length > 1)
            p = p.replace(/\/+$/, "")
        return p
    }

    function clampNumber(val, lo, hi, fallback): real {
        return root._clamp(val, lo, hi, fallback)
    }

    function resolvedGrading(ov): var {
        const gr = (ov && typeof ov === "object") ? (ov.grading ?? ov) : ({})
        return {
            brightness: root._clamp(gr?.brightness, -0.5, 0.5, 0.0),
            contrast: root._clamp(gr?.contrast, 0.5, 1.8, 1.0),
            saturation: root._clamp(gr?.saturation, 0.0, 2.0, 1.0),
            hue: root._clamp(gr?.hue, -180.0, 180.0, 0.0),
            tintStrength: root._clamp(gr?.tintStrength, 0.0, 1.0, 0.0),
            vignette: root._clamp(gr?.vignette, 0.0, 1.0, 0.0)
        }
    }

    function hasActiveGrading(ov): bool {
        if (!ov || typeof ov !== "object")
            return false
        const gr = ov.grading ?? ov
        if (!gr || typeof gr !== "object")
            return false
        const resolved = root.resolvedGrading(gr)
        return Math.abs(resolved.brightness) > 0.001
            || Math.abs(resolved.contrast - 1.0) > 0.001
            || Math.abs(resolved.saturation - 1.0) > 0.001
            || Math.abs(resolved.hue) > 0.05
            || resolved.tintStrength > 0.001
            || resolved.vignette > 0.001
    }

    function cropRectFor(imageW, imageH, viewW, viewH, ov, forceFit): vector4d {
        const iw = Math.max(1, Number(imageW) || 1)
        const ih = Math.max(1, Number(imageH) || 1)
        const vw = Math.max(1, Number(viewW) || 1)
        const vh = Math.max(1, Number(viewH) || 1)
        const imageAspect = iw / ih
        const viewAspect = vw / vh
        const fillMode = forceFit ? "fit" : String(ov?.fillMode ?? "fill")
        const flipH = Boolean(ov?.flipH ?? false)
        const flipV = Boolean(ov?.flipV ?? false)
        let u0 = 0.0
        let v0 = 0.0
        let uW = 1.0
        let vW = 1.0
        if (fillMode === "fit") {
            uW = Math.max(1.0, viewAspect / Math.max(0.001, imageAspect))
            vW = Math.max(1.0, imageAspect / Math.max(0.001, viewAspect))
            u0 = (1.0 - uW) * 0.5
            v0 = (1.0 - vW) * 0.5
        } else {
            const panZoom = (fillMode === "fill") ? root._clamp(ov?.pan?.zoom, 1.0, 3.0, 1.0) : 1.0
            const panX = (fillMode === "fill") ? root._clamp(ov?.pan?.x, -1.0, 1.0, 0.0) : 0.0
            const panY = (fillMode === "fill") ? root._clamp(ov?.pan?.y, -1.0, 1.0, 0.0) : 0.0
            const baseScale = Math.max(vw / iw, vh / ih)
            const scaledW = iw * baseScale * panZoom
            const scaledH = ih * baseScale * panZoom
            uW = vw / Math.max(1.0, scaledW)
            vW = vh / Math.max(1.0, scaledH)
            u0 = (1.0 - uW) * 0.5 * (1.0 - panX)
            v0 = (1.0 - vW) * 0.5 * (1.0 - panY)
        }
        const cropX = flipH ? (1.0 - u0) : u0
        const cropW = flipH ? -uW : uW
        const cropY = flipV ? (1.0 - v0) : v0
        const cropH = flipV ? -vW : vW
        return Qt.vector4d(cropX, cropY, cropW, cropH)
    }

    function hasOverride(path: string): bool {
        void root.revision
        const key = root.canonicalPath(path)
        return key.length > 0 && root._entries[key] !== undefined && root._entries[key] !== null
    }

    function getOverride(path: string): var {
        void root.revision
        const key = root.canonicalPath(path)
        if (!key || !root._entries[key])
            return null
        return root._entries[key]
    }

    function _clone(val) {
        try {
            return JSON.parse(JSON.stringify(val))
        } catch (_e) {
            return {}
        }
    }

    function _clamp(val, lo, hi, fallback): real {
        const n = Number(val)
        if (!Number.isFinite(n))
            return fallback
        return Math.max(lo, Math.min(hi, n))
    }

    function _validFillMode(val, fallback): string {
        const s = String(val ?? "")
        return ["fill", "fit", "center", "tile"].indexOf(s) >= 0 ? s : fallback
    }

    function globalDefaults(): var {
        void Config.revision
        const bg = Config.options?.background ?? ({})
        const pan = bg.pan ?? ({})
        const tr = bg.transform ?? ({})
        const gr = bg.grading ?? ({})
        return {
            fillMode: root._validFillMode(bg.fillMode, "fill"),
            pan: {
                x: root._clamp(pan.x, -1.0, 1.0, 0.0),
                y: root._clamp(pan.y, -1.0, 1.0, 0.0),
                zoom: root._clamp(pan.zoom, 1.0, 3.0, 1.0)
            },
            flipH: Boolean(tr.flipH ?? false),
            flipV: Boolean(tr.flipV ?? false),
            grading: {
                brightness: root._clamp(gr.brightness, -0.5, 0.5, 0.0),
                contrast: root._clamp(gr.contrast, 0.5, 1.8, 1.0),
                saturation: root._clamp(gr.saturation, 0.0, 2.0, 1.0),
                hue: root._clamp(gr.hue, -180.0, 180.0, 0.0),
                tintStrength: root._clamp(gr.tintStrength, 0.0, 1.0, 0.0),
                vignette: root._clamp(gr.vignette, 0.0, 1.0, 0.0)
            }
        }
    }

    function resolvedFor(path: string): var {
        void root.revision
        const base = root.globalDefaults()
        if (!root.enabled)
            return base
        const ov = root.getOverride(path)
        if (!ov || typeof ov !== "object")
            return base
        if (typeof ov.fillMode === "string" && ov.fillMode.length > 0)
            base.fillMode = root._validFillMode(ov.fillMode, base.fillMode)
        if (ov.pan && typeof ov.pan === "object") {
            if (ov.pan.x !== undefined) base.pan.x = root._clamp(ov.pan.x, -1.0, 1.0, base.pan.x)
            if (ov.pan.y !== undefined) base.pan.y = root._clamp(ov.pan.y, -1.0, 1.0, base.pan.y)
            if (ov.pan.zoom !== undefined) base.pan.zoom = root._clamp(ov.pan.zoom, 1.0, 3.0, base.pan.zoom)
        }
        if (typeof ov.flipH === "boolean") base.flipH = ov.flipH
        if (typeof ov.flipV === "boolean") base.flipV = ov.flipV
        if (ov.grading && typeof ov.grading === "object") {
            if (ov.grading.brightness !== undefined) base.grading.brightness = root._clamp(ov.grading.brightness, -0.5, 0.5, base.grading.brightness)
            if (ov.grading.contrast !== undefined) base.grading.contrast = root._clamp(ov.grading.contrast, 0.5, 1.8, base.grading.contrast)
            if (ov.grading.saturation !== undefined) base.grading.saturation = root._clamp(ov.grading.saturation, 0.0, 2.0, base.grading.saturation)
            if (ov.grading.hue !== undefined) base.grading.hue = root._clamp(ov.grading.hue, -180.0, 180.0, base.grading.hue)
            if (ov.grading.tintStrength !== undefined) base.grading.tintStrength = root._clamp(ov.grading.tintStrength, 0.0, 1.0, base.grading.tintStrength)
            if (ov.grading.vignette !== undefined) base.grading.vignette = root._clamp(ov.grading.vignette, 0.0, 1.0, base.grading.vignette)
        }
        return base
    }

    function _touchKey(key: string): void {
        const nextOrder = root._order.filter(k => k !== key)
        nextOrder.push(key)
        while (nextOrder.length > root.maxEntries) {
            const oldest = nextOrder.shift()
            delete root._entries[oldest]
        }
        root._order = nextOrder
    }

    function setField(path: string, keyPath: string, value: var): void {
        const key = root.canonicalPath(path)
        if (!key || !keyPath)
            return
        const entries = root._clone(root._entries)
        const entry = (entries[key] && typeof entries[key] === "object") ? entries[key] : {}
        const parts = String(keyPath).split(".")
        let cursor = entry
        for (let i = 0; i < parts.length - 1; ++i) {
            if (!cursor[parts[i]] || typeof cursor[parts[i]] !== "object")
                cursor[parts[i]] = {}
            cursor = cursor[parts[i]]
        }
        cursor[parts[parts.length - 1]] = value
        entry.updatedAt = Date.now()
        entries[key] = entry
        root._entries = entries
        root._touchKey(key)
        root.revision++
        saveDebounce.restart()
    }

    function setOverride(path: string, patch: var): void {
        const key = root.canonicalPath(path)
        if (!key || !patch || typeof patch !== "object")
            return
        const entries = root._clone(root._entries)
        const prev = (entries[key] && typeof entries[key] === "object") ? entries[key] : {}
        const merged = Object.assign({}, prev, patch)
        if (patch.pan && typeof patch.pan === "object")
            merged.pan = Object.assign({}, prev.pan ?? {}, patch.pan)
        if (patch.grading && typeof patch.grading === "object")
            merged.grading = Object.assign({}, prev.grading ?? {}, patch.grading)
        merged.updatedAt = Date.now()
        entries[key] = merged
        root._entries = entries
        root._touchKey(key)
        root.revision++
        saveDebounce.restart()
    }

    function clearOverride(path: string): void {
        const key = root.canonicalPath(path)
        if (!key || !root._entries[key])
            return
        const entries = root._clone(root._entries)
        delete entries[key]
        root._entries = entries
        root._order = root._order.filter(k => k !== key)
        root.revision++
        saveDebounce.restart()
    }

    function clearAll(): void {
        root._entries = ({})
        root._order = []
        root.revision++
        saveDebounce.restart()
    }

    function flushSave(): void {
        saveDebounce.stop()
        const payload = root._serialize()
        root._lastSavedPayload = payload
        overridesFile.setText(payload)
    }

    function _serialize(): string {
        return JSON.stringify({
            version: 1,
            order: root._order,
            entries: root._entries
        }, null, 2)
    }

    Component.onDestruction: {
        if (saveDebounce.running)
            root.flushSave()
    }

    Timer {
        id: saveDebounce
        interval: 250
        repeat: false
        onTriggered: root.flushSave()
    }

    FileView {
        id: overridesFile
        path: root.filePath
        atomicWrites: true
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            if (saveDebounce.running) {
                root.ready = true
                return
            }
            const raw = String(overridesFile.text() ?? "").trim()
            if (!raw || raw === root._lastSavedPayload) {
                root.ready = true
                return
            }
            try {
                const parsed = JSON.parse(raw)
                if (parsed && typeof parsed === "object" && parsed.entries && typeof parsed.entries === "object") {
                    const rawOrder = Array.isArray(parsed.order) ? parsed.order : []
                    const seen = ({})
                    const mergedOrder = []
                    for (let i = 0; i < rawOrder.length; ++i) {
                        const k = String(rawOrder[i] ?? "")
                        if (k && !seen[k] && parsed.entries[k]) {
                            seen[k] = true
                            mergedOrder.push(k)
                        }
                    }
                    const entryKeys = Object.keys(parsed.entries)
                    for (let i = 0; i < entryKeys.length; ++i) {
                        const k = String(entryKeys[i] ?? "")
                        if (k && !seen[k] && parsed.entries[k]) {
                            seen[k] = true
                            mergedOrder.push(k)
                        }
                    }
                    const cappedOrder = mergedOrder.slice(-root.maxEntries)
                    const trimmedEntries = {}
                    for (let i = 0; i < cappedOrder.length; ++i) {
                        const k = cappedOrder[i]
                        trimmedEntries[k] = parsed.entries[k]
                    }
                    root._order = cappedOrder
                    root._entries = trimmedEntries
                    root._lastSavedPayload = raw
                    root.revision++
                }
            } catch (e) {
                console.warn("[WallpaperOverrides] Failed to parse overrides:", e)
            }
            root.ready = true
        }
        onLoadFailed: root.ready = true
    }
}
