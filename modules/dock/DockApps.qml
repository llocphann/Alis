import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.services
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import Quickshell.Widgets
import Quickshell.Wayland

Item {
    id: root
    property bool _sortingConsumerAcquired: false
    property bool residentDelegates: false
    readonly property bool activeModel: root.residentDelegates || root.enabled

    property bool vertical: false
    property string dockPosition: "bottom"
    property string outputName: ""
    property var parentWindow: null
    property string modulePlacementId: ""
    property var moduleSettings: null
    property var onCommitPinnedApps: null
    property real contentRotation: 0
    readonly property bool rtl: !root.vertical && root.contentRotation < 0
    readonly property bool isModuleInstance: root.modulePlacementId.length > 0
        || (root.moduleSettings !== null && root.moduleSettings !== undefined && typeof root.moduleSettings === "object")
    readonly property real effectiveDockHeight: {
        const raw = (root.isModuleInstance && root.moduleSettings?.height !== undefined)
            ? root.moduleSettings.height
            : (Config.options?.dock?.height ?? 60)
        const n = Number(raw)
        return Number.isFinite(n) ? Math.max(40, Math.min(100, n)) : 60
    }
    readonly property real effectiveIconSize: {
        const raw = (root.isModuleInstance && root.moduleSettings?.iconSize !== undefined)
            ? root.moduleSettings.iconSize
            : (Config.options?.dock?.iconSize ?? 35)
        const n = Number(raw)
        return Number.isFinite(n) ? Math.max(20, Math.min(60, n)) : 35
    }
    readonly property real effectiveSlotSize: Math.max(Math.round(root.effectiveIconSize + 14), Math.round(root.effectiveDockHeight - 10))
    readonly property bool effectiveShowDashboardButton: (root.isModuleInstance && root.moduleSettings?.showDashboardButton !== undefined)
        ? Boolean(root.moduleSettings.showDashboardButton)
        : (Config.options?.dock?.showDashboardButton ?? true)
    readonly property bool effectiveShowRunningApps: (root.isModuleInstance && root.moduleSettings?.showRunningApps !== undefined)
        ? Boolean(root.moduleSettings.showRunningApps)
        : true
    readonly property bool effectiveMonochromeIcons: (root.isModuleInstance && root.moduleSettings?.monochromeIcons !== undefined)
        ? Boolean(root.moduleSettings.monochromeIcons)
        : (Config.options?.dock?.monochromeIcons ?? true)
    readonly property bool effectiveSeparatePinnedFromRunning: (root.isModuleInstance && root.moduleSettings?.separatePinnedFromRunning !== undefined)
        ? Boolean(root.moduleSettings.separatePinnedFromRunning)
        : (Config.options?.dock?.separatePinnedFromRunning ?? true)
    readonly property bool effectiveNotificationBadge: (root.isModuleInstance && root.moduleSettings?.notificationBadge !== undefined)
        ? Boolean(root.moduleSettings.notificationBadge)
        : (Config.options?.dock?.notificationBadge ?? true)
    readonly property bool effectiveSmartIndicator: (root.isModuleInstance && root.moduleSettings?.smartIndicator !== undefined)
        ? Boolean(root.moduleSettings.smartIndicator)
        : (Config.options?.dock?.smartIndicator ?? true)
    readonly property bool effectiveShowAllWindowDots: (root.isModuleInstance && root.moduleSettings?.showAllWindowDots !== undefined)
        ? Boolean(root.moduleSettings.showAllWindowDots)
        : (Config.options?.dock?.showAllWindowDots ?? true)
    readonly property int effectiveMaxIndicatorDots: {
        const raw = (root.isModuleInstance && root.moduleSettings?.maxIndicatorDots !== undefined)
            ? root.moduleSettings.maxIndicatorDots
            : (Config.options?.dock?.maxIndicatorDots ?? 5)
        const n = Number(raw)
        return Number.isFinite(n) ? Math.max(1, Math.min(10, Math.round(n))) : 5
    }
    function _listOrNull(v) {
        if (v === null || v === undefined || typeof v === "string")
            return null
        if (Array.isArray(v) || (typeof v === "object" && typeof v.length === "number" && v.length >= 0 && v.objectName === undefined))
            return Array.from(v)
        return null
    }
    readonly property var effectivePinnedApps: (root.isModuleInstance && root._listOrNull(root.moduleSettings?.pinnedApps))
        || (Config.options?.dock?.pinnedApps ?? [])
    readonly property var effectiveHiddenPinnedApps: (root.isModuleInstance && root._listOrNull(root.moduleSettings?.hiddenPinnedApps))
        || (Config.options?.dock?.hiddenPinnedApps ?? [])
    onModuleSettingsChanged: {
        if (!root.isModuleInstance)
            return
        if (root._committingReorder)
            root._pendingRebuildAfterDrag = true
        else
            root.rebuildDockItems()
    }
    function setPinnedApps(nextPinned, nextHidden): void {
        const cleanPinned = Array.from(nextPinned ?? [], id => String(id ?? "").trim()).filter(id => id.length > 0)
        const cleanHidden = nextHidden !== undefined
            ? Array.from(nextHidden ?? [], id => String(id ?? "").trim()).filter(id => id.length > 0)
            : undefined
        if (root.isModuleInstance && typeof root.onCommitPinnedApps === "function") {
            root.onCommitPinnedApps(cleanPinned, cleanHidden)
            return
        }
        if (cleanHidden !== undefined) {
            Config.setNestedValues({
                "dock.pinnedApps": cleanPinned,
                "dock.hiddenPinnedApps": cleanHidden
            })
        } else {
            Config.setNestedValue("dock.pinnedApps", cleanPinned)
        }
    }
    readonly property string surfaceDialect: Appearance.surfaceDialectFor("")
    readonly property bool zzzStyle: surfaceDialect === "zzz"
    readonly property bool alisStyle: surfaceDialect === "alis"

    property Item lastHoveredButton
    property bool buttonHovered: false
    property bool buttonPressed: false
    property bool suppressHoverPopup: false
    property bool contextMenuOpen: false
    property string draggedUniqueId: ""
    property string draggedSection: ""
    property bool draggedIsPinned: false
    property bool dragCanPin: false
    property bool dragWillPin: false
    property int draggedSeparatorIndex: -1
    property int draggedFirstUnpinnedIndex: -1
    property int draggedSourceIndex: -1
    property int draggedTargetIndex: -1
    property real dragStartAxis: 0
    property real dragMinAxis: 0
    property real dragMaxAxis: 0
    property real dragPointerAxis: 0
    property real dragGrabOffset: root.effectiveSlotSize * 0.5
    property bool _pendingPinnedOrderCommit: false
    property bool _committingReorder: false
    property bool _pendingRebuildAfterDrag: false
    readonly property bool reorderingActive: draggedUniqueId.length > 0
    property bool requestDockShow: contextMenuOpen || reorderingActive || buttonPressed || buttonHovered
    property var abyssMenuPresenter: null
    property var abyssMenuHoverPresenter: null
    property var abyssMenuClosePresenter: null

    signal closeAllContextMenus(var exceptOwner)

    readonly property real axisExtent: {
        const values = root.dockItems ?? []
        const slot = root.effectiveSlotSize
        let extent = 0
        for (const item of values)
            extent += item?.appId === "SEPARATOR" ? 8 : slot
        if (values.length > 1)
            extent += (values.length - 1) * 2
        return extent
    }
    Layout.fillHeight: !vertical
    Layout.fillWidth: vertical
    implicitWidth: vertical ? root.effectiveSlotSize : axisExtent
    implicitHeight: vertical ? axisExtent : root.effectiveSlotSize

    function openAbyssContextMenu(model, button): bool {
        if (!root.abyssMenuPresenter || !button)
            return false
        const point = button.mapToItem(root, button.width / 2, button.height / 2)
        const ownerId = String(button.appToplevel?.uniqueId
            ?? button.appToplevel?.originalAppId
            ?? button.appToplevel?.appId ?? "")
        root.abyssMenuPresenter(model, point.x, point.y, ownerId, button.hoverContextOpen === true)
        return true
    }
    function setAbyssContextMenuHover(button, hovered): void {
        if (!root.abyssMenuHoverPresenter || !button)
            return
        const ownerId = String(button.appToplevel?.uniqueId
            ?? button.appToplevel?.originalAppId
            ?? button.appToplevel?.appId ?? "")
        root.abyssMenuHoverPresenter(ownerId, hovered)
    }

    function itemAxisStart(index): real {
        const values = root.dockItems ?? []
        const slot = root.effectiveSlotSize
        let pos = 0
        for (let i = 0; i < index && i < values.length; i++)
            pos += (values[i]?.appId === "SEPARATOR" ? 8 : slot) + 2
        return pos
    }

    function _isCompatibleDragItem(item): bool {
        return Boolean(item)
            && item.appId !== "SEPARATOR"
            && String(item.section ?? "") === root.draggedSection
            && Boolean(item.pinned) === root.draggedIsPinned
    }

    function _desktopStemFor(appId): string {
        return String(AppSearch.lookupDesktopEntry(appId)?.id ?? "").trim().toLowerCase()
    }

    function _pinnedEntryMatches(configId, targetId, targetDesktopStem): bool {
        const cfgLower = String(configId ?? "").trim().toLowerCase()
        const tgtLower = String(targetId ?? "").trim().toLowerCase()
        if (!cfgLower || !tgtLower)
            return false
        if (cfgLower === tgtLower)
            return true
        if (targetDesktopStem && targetDesktopStem.length > 0) {
            const cfgDesktopStem = root._desktopStemFor(configId)
            if (cfgDesktopStem.length > 0 && cfgDesktopStem === targetDesktopStem)
                return true
        }
        return false
    }

    function _commitPinnedDropFromUnpinned(beforeValues, movedItem, toIdx, sepIdx): bool {
        const movedPinId = String(movedItem?.originalAppId ?? movedItem?.appId ?? "").trim()
        if (!movedPinId)
            return false

        const rawPinned = root.effectivePinnedApps ?? []
        const currentPinned = Array.from(rawPinned, id => String(id ?? "").trim()).filter(id => id.length > 0)
        const movedDesktopStem = root._desktopStemFor(movedPinId)
        const basePinned = currentPinned.filter(id =>
            !root._pinnedEntryMatches(id, movedPinId, movedDesktopStem))

        function findInBase(item) {
            if (!item || item.appId === "SEPARATOR" || !item.pinned)
                return -1
            const orig = String(item.originalAppId ?? item.appId ?? "").trim()
            const stem = root._desktopStemFor(orig)
            return basePinned.findIndex(id => root._pinnedEntryMatches(id, orig, stem))
        }

        let insertAt = -1
        if (sepIdx >= 0 && toIdx === sepIdx) {
            for (let i = sepIdx - 1; i >= 0; i--) {
                const pos = findInBase(beforeValues[i])
                if (pos >= 0) {
                    insertAt = pos + 1
                    break
                }
            }
        } else {
            const upperBound = (sepIdx >= 0 && toIdx < sepIdx) ? sepIdx : beforeValues.length
            for (let i = toIdx; i < upperBound; i++) {
                const pos = findInBase(beforeValues[i])
                if (pos >= 0) {
                    insertAt = pos
                    break
                }
            }
            if (insertAt < 0) {
                for (let i = Math.min(toIdx - 1, beforeValues.length - 1); i >= 0; i--) {
                    const pos = findInBase(beforeValues[i])
                    if (pos >= 0) {
                        insertAt = pos + 1
                        break
                    }
                }
            }
        }
        if (insertAt < 0 || insertAt > basePinned.length)
            insertAt = basePinned.length

        const nextPinned = basePinned.slice()
        nextPinned.splice(insertAt, 0, movedPinId)

        const rawHidden = root.effectiveHiddenPinnedApps ?? []
        const currentHidden = Array.from(rawHidden, id => String(id ?? "").trim()).filter(id => id.length > 0)
        const nextHidden = currentHidden.filter(id =>
            !root._pinnedEntryMatches(id, movedPinId, movedDesktopStem))

        if (nextHidden.length !== currentHidden.length) {
            root.setPinnedApps(nextPinned, nextHidden)
        } else {
            root.setPinnedApps(nextPinned, undefined)
        }
        return true
    }

    function _commitPinnedOrderFromDockItems(): void {
        const rawPinned = root.effectivePinnedApps ?? []
        const currentPinned = Array.from(rawPinned, id => String(id ?? "").trim()).filter(id => id.length > 0)
        if (currentPinned.length <= 1)
            return

        const matchedIndices = []
        const matchedIndexSet = new Set()
        for (const item of (root.dockItems ?? [])) {
            if (!root._isCompatibleDragItem(item))
                continue
            const orig = String(item.originalAppId ?? item.appId ?? "").trim()
            if (!orig)
                continue
            const stem = root._desktopStemFor(orig)
            const idx = currentPinned.findIndex((id, pos) =>
                !matchedIndexSet.has(pos) && root._pinnedEntryMatches(id, orig, stem))
            if (idx < 0)
                continue
            matchedIndexSet.add(idx)
            matchedIndices.push(idx)
        }

        if (matchedIndices.length <= 1)
            return

        const reorderedSectionIds = matchedIndices.map(idx => currentPinned[idx])
        let cursor = 0
        const nextPinned = currentPinned.map((id, pos) => {
            if (matchedIndexSet.has(pos) && cursor < reorderedSectionIds.length)
                return reorderedSectionIds[cursor++]
            return id
        })

        if (JSON.stringify(nextPinned) !== JSON.stringify(currentPinned))
            root.setPinnedApps(nextPinned, undefined)
    }

    function _syncRunningOrderFromDockItems(): void {
        const nextOrder = []
        const seen = new Set()
        for (const item of (root.dockItems ?? [])) {
            if (!item || item.appId === "SEPARATOR" || item.pinned)
                continue
            const lower = String(item.appId ?? "").toLowerCase()
            if (lower && !seen.has(lower)) {
                seen.add(lower)
                nextOrder.push(lower)
            }
        }
        for (const existing of (root._runningAppOrder ?? [])) {
            if (!seen.has(existing)) {
                seen.add(existing)
                nextOrder.push(existing)
            }
        }
        root._runningAppOrder = nextOrder
    }

    function beginAppDrag(button, pointerAxis, grabOffset): void {
        if (!button || !button.appToplevel || button.isSeparator)
            return
        const values = root.dockItems ?? []
        const fromIdx = values.findIndex(item => item?.uniqueId === button.appToplevel.uniqueId)
        if (fromIdx < 0)
            return
        rebuildTimer.stop()
        commitReorderResetTimer.stop()
        root.suppressHoverPopup = true
        root.draggedUniqueId = String(button.appToplevel.uniqueId ?? "")
        root.draggedSection = String(button.appToplevel.section ?? "")
        root.draggedIsPinned = Boolean(button.appToplevel.pinned)
        let sepIdx = -1
        let firstUnpinnedIdx = -1
        let hasPinnedItem = false
        for (let i = 0; i < values.length; i++) {
            const it = values[i]
            if (!it)
                continue
            if (it.appId === "SEPARATOR") {
                sepIdx = i
                continue
            }
            if (Boolean(it.pinned))
                hasPinnedItem = true
            else if (firstUnpinnedIdx < 0)
                firstUnpinnedIdx = i
        }
        root.draggedSeparatorIndex = sepIdx
        root.draggedFirstUnpinnedIndex = firstUnpinnedIdx
        root.dragCanPin = !root.draggedIsPinned && hasPinnedItem && firstUnpinnedIdx > 0
        root.dragWillPin = false
        root.draggedSourceIndex = fromIdx
        root.draggedTargetIndex = fromIdx
        root.dragStartAxis = root.itemAxisStart(fromIdx)
        let minAxis = root.dragStartAxis
        let maxAxis = root.dragStartAxis
        for (let i = 0; i < values.length; i++) {
            const it = values[i]
            if (!it || it.appId === "SEPARATOR")
                continue
            if (!root.dragCanPin && !root._isCompatibleDragItem(it))
                continue
            const slotStart = root.itemAxisStart(i)
            if (slotStart < minAxis)
                minAxis = slotStart
            if (slotStart > maxAxis)
                maxAxis = slotStart
        }
        root.dragMinAxis = minAxis
        root.dragMaxAxis = maxAxis
        root.dragGrabOffset = Number.isFinite(grabOffset) ? grabOffset : (root.effectiveSlotSize * 0.5)
        root.dragPointerAxis = pointerAxis
        root._pendingPinnedOrderCommit = false
        root._pendingRebuildAfterDrag = false
        root.closeAllContextMenus(null)
        if (root.abyssMenuClosePresenter)
            root.abyssMenuClosePresenter()
    }

    function updateAppDrag(pointerAxis): void {
        if (!root.reorderingActive)
            return
        root.dragPointerAxis = pointerAxis
        const values = root.dockItems ?? []
        const fromIdx = root.draggedSourceIndex
        if (fromIdx < 0 || fromIdx >= values.length)
            return

        const slot = root.effectiveSlotSize
        const half = slot * 0.5
        const clampedStart = Math.max(root.dragMinAxis,
            Math.min(root.dragMaxAxis, pointerAxis - root.dragGrabOffset))
        const draggedCenter = clampedStart + half
        let bestIdx = fromIdx
        let bestDist = Infinity

        if (!root.dragCanPin) {
            root.dragWillPin = false
            for (let i = 0; i < values.length; i++) {
                if (!root._isCompatibleDragItem(values[i]))
                    continue
                const slotCenter = root.itemAxisStart(i) + half
                const dist = Math.abs(draggedCenter - slotCenter)
                if (dist < bestDist) {
                    bestDist = dist
                    bestIdx = i
                }
            }
            root.draggedTargetIndex = bestIdx
            return
        }

        const sepIdx = root.draggedSeparatorIndex
        const firstUnpinned = root.draggedFirstUnpinnedIndex
        if (sepIdx >= 0 && firstUnpinned === sepIdx + 1) {
            const sepCenter = root.itemAxisStart(sepIdx) + 4
            const exitThreshold = Math.min(sepCenter + half + 3, root.dragMaxAxis + half - 2)
            let inPinnedZone = root.dragWillPin
            if (!inPinnedZone && draggedCenter < sepCenter)
                inPinnedZone = true
            else if (inPinnedZone && draggedCenter > exitThreshold)
                inPinnedZone = false

            root.dragWillPin = inPinnedZone
            if (inPinnedZone) {
                for (let i = 0; i <= sepIdx; i++) {
                    const slotCenter = root.itemAxisStart(i) + half
                    const dist = Math.abs(draggedCenter - slotCenter)
                    if (dist < bestDist) {
                        bestDist = dist
                        bestIdx = i
                    }
                }
            } else {
                for (let i = firstUnpinned; i < values.length; i++) {
                    if (!values[i] || values[i].appId === "SEPARATOR")
                        continue
                    const slotCenter = root.itemAxisStart(i) + half
                    const dist = Math.abs(draggedCenter - slotCenter)
                    if (dist < bestDist) {
                        bestDist = dist
                        bestIdx = i
                    }
                }
            }
            root.draggedTargetIndex = bestIdx
            return
        }

        if (sepIdx >= 0) {
            const sepCenter = root.itemAxisStart(sepIdx) + 4
            const exitLeftPinned = Math.min(sepCenter + half + 3, root.dragMaxAxis + half - 2)
            const wasInLeftPinned = root.draggedTargetIndex >= 0 && root.draggedTargetIndex <= sepIdx
            let inLeftPinned = wasInLeftPinned
            if (!inLeftPinned && draggedCenter < sepCenter)
                inLeftPinned = true
            else if (inLeftPinned && draggedCenter > exitLeftPinned)
                inLeftPinned = false

            if (inLeftPinned) {
                for (let i = 0; i <= sepIdx; i++) {
                    const slotCenter = root.itemAxisStart(i) + half
                    const dist = Math.abs(draggedCenter - slotCenter)
                    if (dist < bestDist) {
                        bestDist = dist
                        bestIdx = i
                    }
                }
            } else {
                for (let i = sepIdx + 1; i < values.length; i++) {
                    if (!values[i] || values[i].appId === "SEPARATOR")
                        continue
                    const slotCenter = root.itemAxisStart(i) + half
                    const dist = Math.abs(draggedCenter - slotCenter)
                    if (dist < bestDist) {
                        bestDist = dist
                        bestIdx = i
                    }
                }
            }
        } else {
            for (let i = 0; i < values.length; i++) {
                if (!values[i] || values[i].appId === "SEPARATOR")
                    continue
                const slotCenter = root.itemAxisStart(i) + half
                const dist = Math.abs(draggedCenter - slotCenter)
                if (dist < bestDist) {
                    bestDist = dist
                    bestIdx = i
                }
            }
        }
        root.draggedTargetIndex = bestIdx
        root.dragWillPin = bestIdx >= 0 && bestIdx < firstUnpinned
    }

    function visualOffsetForIndex(index, pointerAxis, targetIndex): real {
        if (!root.reorderingActive || root.draggedSourceIndex < 0 || targetIndex < 0)
            return 0
        const fromIdx = root.draggedSourceIndex
        if (index === fromIdx) {
            const desiredStart = Math.max(root.dragMinAxis,
                Math.min(root.dragMaxAxis, pointerAxis - root.dragGrabOffset))
            return desiredStart - root.dragStartAxis
        }
        const values = root.dockItems ?? []
        if (index < 0 || index >= values.length)
            return 0
        if (!root.dragCanPin && !root._isCompatibleDragItem(values[index]))
            return 0
        const step = root.effectiveSlotSize + 2
        if (fromIdx < targetIndex && index > fromIdx && index <= targetIndex)
            return -step
        if (fromIdx > targetIndex && index >= targetIndex && index < fromIdx)
            return step
        return 0
    }

    function endAppDrag(cancelled = false): void {
        if (!root.reorderingActive)
            return
        const values = root.dockItems ?? []
        const fromIdx = root.draggedSourceIndex
        const toIdx = root.draggedTargetIndex
        const wasPinned = root.draggedIsPinned
        const willPin = !cancelled && root.dragCanPin && root.dragWillPin
        const sepIdx = root.draggedSeparatorIndex
        const moved = !cancelled && fromIdx >= 0 && toIdx >= 0 && fromIdx !== toIdx
            && fromIdx < values.length && toIdx < values.length

        root.suppressHoverPopup = true
        root._committingReorder = true
        commitReorderResetTimer.restart()

        root.draggedUniqueId = ""
        root.draggedSourceIndex = -1
        root.draggedTargetIndex = -1
        root.dragCanPin = false
        root.dragWillPin = false
        root.draggedSeparatorIndex = -1
        root.draggedFirstUnpinnedIndex = -1

        if (willPin && moved) {
            const movedItem = values[fromIdx]
            const pinnedCommitted = root._commitPinnedDropFromUnpinned(values, movedItem, toIdx, sepIdx)
            if (pinnedCommitted && !root.separatePinnedFromRunning) {
                const nextItems = values.slice()
                const [extracted] = nextItems.splice(fromIdx, 1)
                const pinnedCopy = Object.assign({}, extracted, {
                    pinned: true,
                    section: "pinned"
                })
                nextItems.splice(toIdx, 0, pinnedCopy)
                while (nextItems.length > 0 && nextItems[nextItems.length - 1]?.appId === "SEPARATOR")
                    nextItems.pop()
                for (let i = 0; i < nextItems.length; i++)
                    nextItems[i].order = i
                root.dockItems = nextItems
                listView.forceLayout()
            } else {
                root._pendingRebuildAfterDrag = false
                root._doRebuildDockItems()
                listView.forceLayout()
            }
        } else if (moved) {
            const nextItems = values.slice()
            const [movedItem] = nextItems.splice(fromIdx, 1)
            nextItems.splice(toIdx, 0, movedItem)
            for (let i = 0; i < nextItems.length; i++)
                nextItems[i].order = i
            root.dockItems = nextItems
            listView.forceLayout()
            if (wasPinned)
                root._commitPinnedOrderFromDockItems()
            else
                root._syncRunningOrderFromDockItems()
        }

        root.draggedSection = ""
        root.draggedIsPinned = false
        root._pendingPinnedOrderCommit = false
        if (!moved) {
            root._pendingRebuildAfterDrag = false
            root.rebuildDockItems()
        }
    }

    property var dockItems: []
    property var toplevelsByUniqueId: ({})
    property var _runningAppOrder: []

    readonly property bool separatePinnedFromRunning: root.effectiveSeparatePinnedFromRunning
    onSeparatePinnedFromRunningChanged: {
        root.rebuildDockItems()
    }

    property var _cachedIgnoredRegexes: []
    property var _lastIgnoredRegexStrings: []

    function _getIgnoredRegexes(): list<var> {
        const ignoredRegexStrings = Config.options?.dock?.ignoredAppRegexes ?? [];
        if (JSON.stringify(ignoredRegexStrings) !== JSON.stringify(_lastIgnoredRegexStrings)) {
            const systemIgnored = ["^$", "^portal$", "^x-run-dialog$", "^kdialog$", "^org.freedesktop.impl.portal.*"];
            const allIgnored = ignoredRegexStrings.concat(systemIgnored);
            _cachedIgnoredRegexes = allIgnored.map(pattern => new RegExp(pattern, "i"));
            _lastIgnoredRegexStrings = ignoredRegexStrings.slice();
        }
        return _cachedIgnoredRegexes;
    }

    Timer {
        id: commitReorderResetTimer
        interval: 180
        repeat: false
        onTriggered: {
            root._committingReorder = false
            root.suppressHoverPopup = false
            if (root._pendingRebuildAfterDrag) {
                root._pendingRebuildAfterDrag = false
                root.rebuildDockItems()
            }
        }
    }

    Timer {
        id: rebuildTimer
        interval: 80
        repeat: false
        onTriggered: {
            if (root.activeModel && !root.reorderingActive)
                root._doRebuildDockItems()
        }
    }

    function rebuildDockItems() {
        if (!root.activeModel)
            return
        if (root.reorderingActive) {
            root._pendingRebuildAfterDrag = true
            return
        }
        rebuildTimer.restart()
    }

    function _toplevelLiveKey(toplevel) {
        if (!toplevel) return ""
        if (toplevel._sourceKey !== undefined && toplevel._sourceKey !== null)
            return String(toplevel._sourceKey)
        return `${toplevel.appId || ""}::${toplevel.title || ""}`
    }

    function _dockItemsEqual(oldItems, newItems): bool {
        if (oldItems.length !== newItems.length) return false
        for (let i = 0; i < oldItems.length; i++) {
            const o = oldItems[i], n = newItems[i]
            if (o.uniqueId !== n.uniqueId || o.pinned !== n.pinned || o.section !== n.section) return false
            const oTL = o.toplevels, nTL = n.toplevels
            if (oTL.length !== nTL.length) return false
            for (let j = 0; j < oTL.length; j++) {
                if (root._toplevelLiveKey(oTL[j]) !== root._toplevelLiveKey(nTL[j])) return false
                if (!!oTL[j].activated !== !!nTL[j].activated) return false
            }
        }
        return true
    }

    function _doRebuildDockItems() {
        const pinnedApps = root.effectivePinnedApps ?? [];
        const pinnedIds = new Set(pinnedApps.map(id => String(id ?? "").toLowerCase()));
        const hiddenPinnedIds = new Set((root.effectiveHiddenPinnedApps ?? [])
            .map(id => String(id ?? "").toLowerCase()));
        const visiblePinnedApps = pinnedApps.filter(appId =>
            !hiddenPinnedIds.has(String(appId ?? "").toLowerCase()));
        const showRunningApps = root.effectiveShowRunningApps;
        const ignoredRegexes = _getIgnoredRegexes();
        const separatePinnedFromRunning = root.separatePinnedFromRunning;

        const tmToplevels = ToplevelManager.toplevels.values;
        const sorted = CompositorService.sortedToplevels;
        const sortedHasItems = sorted && sorted.length > 0;
        const niriAuthoritative = CompositorService.isNiri;
        const allToplevels = niriAuthoritative
            ? (sorted ?? [])
            : (sortedHasItems ? sorted : tmToplevels);

        const liveToplevelCounts = new Map();
        const crossCheck = sortedHasItems && !niriAuthoritative;
        if (crossCheck) {
            for (const tl of tmToplevels) {
                const key = root._toplevelLiveKey(tl);
                liveToplevelCounts.set(key, (liveToplevelCounts.get(key) ?? 0) + 1);
            }
        }

        const runningAppsMap = new Map();
        for (const toplevel of allToplevels) {
            if (!toplevel.appId) continue;
            if (toplevel.appId === "" || toplevel.appId === "null") continue;
            if (crossCheck) {
                const key = root._toplevelLiveKey(toplevel);
                const count = liveToplevelCounts.get(key) ?? 0;
                if (count <= 0) continue;
                liveToplevelCounts.set(key, count - 1);
            }
            const effectiveId = AppSearch.resolveWindowIdentity(toplevel);
            const lowerAppId = effectiveId.toLowerCase();

            if (pinnedIds.has(lowerAppId) && hiddenPinnedIds.has(lowerAppId))
                continue;

            if (ignoredRegexes.some(re => re.test(effectiveId))) {
                continue;
            }

            if (!runningAppsMap.has(lowerAppId)) {
                runningAppsMap.set(lowerAppId, {
                    appId: effectiveId,
                    toplevels: [],
                    pinned: false
                });
            }
            runningAppsMap.get(lowerAppId).toplevels.push(toplevel);
        }

        const currentRunning = new Set(runningAppsMap.keys());
        const runningOrder = root._runningAppOrder.filter(appId => currentRunning.has(appId));
        const runningOrderSet = new Set(runningOrder);
        for (const [lowerAppId] of runningAppsMap) {
            if (!runningOrderSet.has(lowerAppId)) {
                runningOrderSet.add(lowerAppId);
                runningOrder.push(lowerAppId);
            }
        }
        root._runningAppOrder = runningOrder;
        const runningOrderIndex = new Map();
        for (let i = 0; i < runningOrder.length; ++i) {
            const appId = runningOrder[i];
            if (!runningOrderIndex.has(appId))
                runningOrderIndex.set(appId, i);
        }

        const values = [];
        let order = 0;

        function findMatchingRunningKey(pinnedAppId) {
            const directKey = String(pinnedAppId ?? "").toLowerCase();
            if (runningAppsMap.has(directKey))
                return directKey;
            const pinnedDesktopId = String(AppSearch.lookupDesktopEntry(pinnedAppId)?.id ?? "").trim().toLowerCase();
            if (pinnedDesktopId.length === 0)
                return "";
            for (const [runKey, runEntry] of runningAppsMap) {
                const runDesktopId = String(AppSearch.lookupDesktopEntry(runEntry.appId)?.id ?? "").trim().toLowerCase();
                if (runDesktopId.length > 0 && runDesktopId === pinnedDesktopId)
                    return runKey;
            }
            return "";
        }

        if (!separatePinnedFromRunning) {
            for (const appId of visiblePinnedApps) {
                const lowerAppId = appId.toLowerCase();
                const matchedRunKey = findMatchingRunningKey(appId);
                const runningEntry = matchedRunKey.length > 0 ? runningAppsMap.get(matchedRunKey) : null;
                if (!runningEntry && !AppSearch.lookupDesktopEntry(appId))
                    continue;
                values.push({
                    uniqueId: "app-" + lowerAppId,
                    appId: lowerAppId,
                    toplevels: runningEntry?.toplevels ?? [],
                    pinned: true,
                    originalAppId: appId,
                    section: "pinned",
                    order: order++
                });
                if (matchedRunKey.length > 0)
                    runningAppsMap.delete(matchedRunKey);
            }

            if (showRunningApps) {
                if (values.length > 0 && runningAppsMap.size > 0) {
                    values.push({
                        uniqueId: "separator",
                        appId: "SEPARATOR",
                        toplevels: [],
                        pinned: false,
                        originalAppId: "SEPARATOR",
                        section: "separator",
                        order: order++
                    });
                }

                const running = Array.from(runningAppsMap.entries())
                    .sort((a, b) => runningOrderIndex.get(a[0])
                        - runningOrderIndex.get(b[0]));
                for (const [lowerAppId, entry] of running) {
                    values.push({
                        uniqueId: "app-" + lowerAppId,
                        appId: lowerAppId,
                        toplevels: entry.toplevels,
                        pinned: false,
                        originalAppId: entry.appId,
                        section: "open",
                        order: order++
                    });
                }
            }
        } else {
            const runningPinnedOrder = new Map()
            const runningPinnedOriginalId = new Map()
            for (let i = 0; i < visiblePinnedApps.length; i++) {
                const appId = visiblePinnedApps[i];
                const lowerAppId = appId.toLowerCase();
                const matchedRunKey = findMatchingRunningKey(appId);
                if (matchedRunKey.length > 0) {
                    if (!runningPinnedOrder.has(matchedRunKey)) {
                        runningPinnedOrder.set(matchedRunKey, i);
                        runningPinnedOriginalId.set(matchedRunKey, appId);
                    }
                    continue;
                }
                if (!AppSearch.lookupDesktopEntry(appId))
                    continue;
                values.push({
                    uniqueId: "app-" + lowerAppId,
                    appId: lowerAppId,
                    toplevels: [],
                    pinned: true,
                    originalAppId: appId,
                    section: "pinned",
                    order: order++
                });
            }

            const sortedRunningApps = [];
            for (const [lowerAppId, entry] of runningAppsMap) {
                const isPinnedRunning = pinnedIds.has(lowerAppId) || runningPinnedOrder.has(lowerAppId);
                if (!showRunningApps && !isPinnedRunning)
                    continue;
                sortedRunningApps.push({
                    lowerAppId: lowerAppId,
                    entry: entry
                });
            }

            const hasPinnedOnly = values.length > 0;
            const hasRunning = sortedRunningApps.length > 0;

            if (hasPinnedOnly && hasRunning) {
                values.push({
                    uniqueId: "separator",
                    appId: "SEPARATOR",
                    toplevels: [],
                    pinned: false,
                    originalAppId: "SEPARATOR",
                    section: "separator",
                    order: order++
                });
            }
            const pinnedOrder = new Map()
            for (let i = 0; i < visiblePinnedApps.length; i++)
                pinnedOrder.set(visiblePinnedApps[i].toLowerCase(), i)
            for (const [runKey, idx] of runningPinnedOrder) {
                if (!pinnedOrder.has(runKey))
                    pinnedOrder.set(runKey, idx)
            }

            sortedRunningApps.sort((a, b) => {
                const aPinned = pinnedOrder.has(a.lowerAppId)
                const bPinned = pinnedOrder.has(b.lowerAppId)
                if (aPinned && bPinned)
                    return pinnedOrder.get(a.lowerAppId) - pinnedOrder.get(b.lowerAppId)
                if (aPinned !== bPinned)
                    return aPinned ? -1 : 1
                return runningOrderIndex.get(a.lowerAppId)
                    - runningOrderIndex.get(b.lowerAppId)
            });

            for (const {lowerAppId, entry} of sortedRunningApps) {
                const isPinnedRunning = pinnedIds.has(lowerAppId) || runningPinnedOrder.has(lowerAppId);
                values.push({
                    uniqueId: "app-" + lowerAppId,
                    appId: lowerAppId,
                    toplevels: entry.toplevels,
                    pinned: isPinnedRunning,
                    originalAppId: runningPinnedOriginalId.get(lowerAppId) ?? entry.appId,
                    section: "running",
                    order: order++
                });
            }
        }

        const tlMap = {}
        for (const v of values) tlMap[v.uniqueId] = v.toplevels
        root.toplevelsByUniqueId = tlMap

        if (!_dockItemsEqual(dockItems, values)) {
            dockItems = values
        }
    }

    Connections {
        target: ToplevelManager.toplevels
        enabled: root.activeModel
        function onValuesChanged() {
            root.rebuildDockItems()
        }
    }

    Connections {
        target: CompositorService
        enabled: root.activeModel
        function onSortedToplevelsChanged() {
            root.rebuildDockItems()
        }
    }

    Connections {
        target: Config.options?.dock
        enabled: root.activeModel
        function onPinnedAppsChanged() {
            if (!root.isModuleInstance && !root._committingReorder)
                root.rebuildDockItems()
        }
        function onHiddenPinnedAppsChanged() {
            if (!root.isModuleInstance && !root._committingReorder)
                root.rebuildDockItems()
        }
        function onIgnoredAppRegexesChanged() {
            root.rebuildDockItems()
        }
    }
    Connections {
        target: AppSearch
        enabled: root.activeModel
        function onListChanged() {
            root.rebuildDockItems()
        }
    }
    Connections {
        target: Config.options?.windows
        enabled: root.activeModel
        function onAppIdentityRulesChanged() {
            root.rebuildDockItems()
        }
    }

    function syncSortingDemand(): void {
        if (root.activeModel && !_sortingConsumerAcquired) {
            CompositorService.acquireSortingConsumer()
            _sortingConsumerAcquired = true
            rebuildDockItems()
        } else if (!root.activeModel && _sortingConsumerAcquired) {
            rebuildTimer.stop()
            CompositorService.releaseSortingConsumer()
            _sortingConsumerAcquired = false
        }
    }

    property bool _destroyed: false

    function refreshAxisLayout(): void {
        root.closeAllContextMenus(null)
        root.rebuildDockItems()
        Qt.callLater(() => {
            if (typeof root === "undefined" || !root || root._destroyed || typeof listView === "undefined" || !listView)
                return
            listView.forceLayout()
            listView.positionViewAtBeginning()
            Qt.callLater(() => {
                if (typeof root !== "undefined" && root && !root._destroyed && typeof listView !== "undefined" && listView)
                    listView.forceLayout()
            })
        })
    }

    onVerticalChanged: root.refreshAxisLayout()
    onDockPositionChanged: root.refreshAxisLayout()
    onActiveModelChanged: {
        syncSortingDemand()
        if (activeModel) root.refreshAxisLayout()
    }
    Component.onCompleted: syncSortingDemand()
    Component.onDestruction: {
        root._destroyed = true
        if (typeof rebuildTimer !== "undefined") rebuildTimer.stop()
        if (typeof commitReorderResetTimer !== "undefined") commitReorderResetTimer.stop()
        if (_sortingConsumerAcquired)
            CompositorService.releaseSortingConsumer()
    }

    StyledListView {
        id: listView
        anchors.fill: parent
        spacing: 2
        orientation: root.vertical ? ListView.Vertical : ListView.Horizontal
        layoutDirection: root.rtl ? Qt.RightToLeft : Qt.LeftToRight
        implicitWidth: root.implicitWidth
        implicitHeight: root.implicitHeight
        // Dock item counts are small. Keep every delegate resident so an
        // orientation switch cannot strand a virtualized horizontal viewport
        // while the same ListView becomes vertical (or vice versa).
        cacheBuffer: Math.max(256, root.axisExtent + 100)
        interactive: false
        clip: false

        Behavior on implicitWidth {
            enabled: Appearance.animationsEnabled
            animation: NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve }
        }
        Behavior on implicitHeight {
            enabled: Appearance.animationsEnabled
            animation: NumberAnimation { duration: Appearance.animation.elementResize.duration; easing.type: Appearance.animation.elementResize.type; easing.bezierCurve: Appearance.animation.elementResize.bezierCurve }
        }

        readonly property bool _animOk: Appearance.animationsEnabled && !root._committingReorder

        add: Transition {
            enabled: listView._animOk
            NumberAnimation { properties: "opacity,scale"; from: 0; to: 1; duration: Appearance.animation.elementMoveEnter.duration; easing.type: Easing.BezierSpline; easing.bezierCurve: Appearance.animationCurves.emphasizedDecel }
        }
        remove: Transition {
            enabled: listView._animOk
            NumberAnimation { properties: "opacity,scale"; to: 0; duration: Appearance.animation.elementMoveExit.duration; easing.type: Appearance.animation.elementMoveExit.type; easing.bezierCurve: Appearance.animation.elementMoveExit.bezierCurve }
        }
        displaced: Transition {
            enabled: listView._animOk
            NumberAnimation { properties: "x,y"; duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
        }
        addDisplaced: Transition {
            enabled: listView._animOk
            NumberAnimation { properties: "x,y"; duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
        }
        removeDisplaced: Transition {
            enabled: listView._animOk
            NumberAnimation { properties: "x,y"; duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
        }
        move: Transition {
            enabled: listView._animOk
            NumberAnimation { properties: "x,y"; duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
        }
        moveDisplaced: Transition {
            enabled: listView._animOk
            NumberAnimation { properties: "x,y"; duration: Appearance.animation.elementMoveFast.duration; easing.type: Easing.OutCubic }
        }

        model: ScriptModel {
            objectProp: "uniqueId"
            values: root.activeModel ? root.dockItems : []
        }

        delegate: DockAppButton {
            id: dockDelegate
            required property var modelData
            required property int index
            appToplevel: modelData
            appListRoot: root
            vertical: root.vertical

            anchors.verticalCenter: !root.vertical ? parent?.verticalCenter : undefined
            anchors.horizontalCenter: root.vertical ? parent?.horizontalCenter : undefined

            topInset: 0
            bottomInset: 0
            leftInset: 0
            rightInset: 0

        }
    }

}
