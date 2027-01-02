pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import Quickshell.Io
import qs.modules.common
import qs.services.deferred

/**
 * Live provider/model discovery with a last-known-good cache.
 *
 * This singleton never owns conversations or model selection. It only exposes
 * normalized catalog records and provider health to Ai and Settings.
 */
Singleton {
    id: root

    readonly property var providers: AiProviderPresets.presets
    property var providerStates: ({})
    property var models: []
    property bool initialized: false
    property bool refreshing: false
    property int lastRefreshEpoch: 0
    readonly property int cacheVersion: 4

    readonly property int availableModelCount: models.length
    readonly property int freeModelCount: models.filter(model => model.free === true).length
    readonly property int localModelCount: models.filter(model => model.local === true).length
    readonly property int healthyProviderCount: Object.values(providerStates)
        .filter(state => state?.status === "ready").length
    readonly property int browseableProviderCount: Object.values(providerStates)
        .filter(state => state?.status === "catalog-ready").length

    property var _catalogByProvider: ({})
    property var _queue: []
    property var _activeProvider: null
    property string _stdout: ""
    property bool _pendingRefresh: false
    property bool _cacheHydrated: false

    signal catalogUpdated()

    function providerById(providerId: string): var {
        return root.providers.find(provider => provider.id === providerId) ?? null
    }

    function stateFor(providerId: string): var {
        return root.providerStates[providerId] ?? ({
            providerId,
            status: "idle",
            modelCount: 0,
            error: "",
            fetchedAt: 0,
            hasKey: root._hasProviderKey(root.providerById(providerId)),
            catalogReady: false,
            stale: false,
        })
    }

    function modelsFor(providerId: string): var {
        return root.models.filter(model => model.providerId === providerId)
    }

    function _hasProviderKey(provider) {
        if (!provider || !provider.requiresKey) return true
        const keys = KeyringStorage.keyringData?.apiKeys ?? {}
        return (keys[provider.keyId]?.length ?? 0) > 0
    }

    function ensureInitialized(): void {
        if (root.initialized) return
        root.initialized = true
        if (cacheFile.loaded) root._loadCache()
        if (!KeyringStorage.loaded) {
            root._pendingRefresh = true
            KeyringStorage.fetchKeyringData()
            return
        }
        root.refreshAll()
    }

    function refreshAll(): void {
        if (root.refreshing) {
            root._pendingRefresh = true
            return
        }
        root._queue = root.providers.filter(provider => provider.catalogKind !== "static")
        root.refreshing = root._queue.length > 0
        root._startNext()
    }

    function refreshProvider(providerId: string): void {
        const provider = root.providerById(providerId)
        if (!provider || provider.catalogKind === "static") return
        if (root.refreshing) {
            const alreadyQueued = root._queue.some(item => item.id === providerId)
                || root._activeProvider?.id === providerId
            if (!alreadyQueued) root._queue = [...root._queue, provider]
            return
        }
        root._queue = [provider]
        root.refreshing = true
        root._startNext()
    }

    function refreshLocalProviders(): void {
        if (!root.initialized) {
            root.ensureInitialized()
            return
        }
        const locals = root.providers.filter(provider => provider.local === true && provider.catalogKind !== "static")
        if (locals.length === 0) return
        if (root.refreshing) {
            for (const p of locals) {
                const alreadyQueued = root._queue.some(item => item.id === p.id)
                    || root._activeProvider?.id === p.id
                if (!alreadyQueued) root._queue = [p, ...root._queue]
            }
            return
        }
        root._queue = locals
        root.refreshing = true
        root._startNext()
    }

    function _setProviderState(providerId: string, patch) {
        const current = root.providerStates[providerId] ?? ({ providerId })
        const next = Object.assign({}, current, patch)
        root.providerStates = Object.assign({}, root.providerStates, { [providerId]: next })
    }

    function _startNext(): void {
        if (catalogProcess.running) return
        if (root._queue.length === 0) {
            root.refreshing = false
            root.lastRefreshEpoch = Math.floor(Date.now() / 1000)
            root._publishModels()
            root._saveCache()
            root.catalogUpdated()
            if (root._pendingRefresh) {
                root._pendingRefresh = false
                Qt.callLater(root.refreshAll)
            }
            return
        }

        const provider = root._queue[0]
        root._queue = root._queue.slice(1)
        root._activeProvider = provider
        root._stdout = ""
        root._setProviderState(provider.id, {
            status: "loading",
            error: "",
            hasKey: root._hasProviderKey(provider),
        })

        const key = provider.requiresKey
            ? (KeyringStorage.keyringData?.apiKeys?.[provider.keyId] ?? "")
            : ""
        catalogProcess._pendingKey = String(key ?? "").replace(/[\r\n]/g, "")
        catalogProcess.stdinEnabled = true

        const chatEndpoint = provider.catalogChatEndpoint ?? provider.endpoint
        const apiFormat = provider.catalogApiFormat ?? provider.api_format ?? "openai"
        const command = [
            "/usr/bin/python3",
            `${Directories.scriptsPath}/ai/discover-provider-models.py`,
            "--provider-id", provider.id,
            "--kind", provider.catalogKind ?? "openai-compatible",
            "--models-url", provider.modelsEndpoint ?? "",
            "--chat-endpoint", chatEndpoint ?? "",
            "--api-format", apiFormat,
            "--key-id", provider.keyId ?? "",
            "--api-key-stdin",
        ]
        if (provider.requiresKey) command.push("--requires-key")
        if (provider.publicCatalog) command.push("--public-catalog")
        command.push("--auth-scheme", provider.catalogAuthScheme ?? provider.authScheme ?? "strategy")
        if (provider.local) command.push("--local")
        catalogProcess.command = command
        catalogProcess.running = true
    }

    function _handleResult(text: string): void {
        const provider = root._activeProvider
        if (!provider) return
        try {
            const result = JSON.parse(text.trim())
            const previous = root._catalogByProvider[provider.id] ?? []
            if (result.ok) {
                root._catalogByProvider = Object.assign({}, root._catalogByProvider, {
                    [provider.id]: result.models ?? [],
                })
                const hasKey = root._hasProviderKey(provider)
                const catalogOnly = !!provider.requiresKey && !!provider.publicCatalog && !hasKey
                root._setProviderState(provider.id, {
                    status: catalogOnly ? "catalog-ready" : "ready",
                    modelCount: (result.models ?? []).length,
                    error: "",
                    fetchedAt: result.fetchedAt ?? Math.floor(Date.now() / 1000),
                    stale: false,
                    hasKey,
                    catalogReady: true,
                })
            } else {
                const clearStaleLocal = provider.local === true
                if (clearStaleLocal) {
                    root._catalogByProvider = Object.assign({}, root._catalogByProvider, {
                        [provider.id]: [],
                    })
                }
                const retainedCount = clearStaleLocal ? 0 : previous.length
                root._setProviderState(provider.id, {
                    status: result.error === "missing-key" ? "needs-key" : "unavailable",
                    modelCount: retainedCount,
                    error: result.error ?? "discovery-failed",
                    fetchedAt: root.stateFor(provider.id).fetchedAt ?? 0,
                    stale: retainedCount > 0,
                    hasKey: root._hasProviderKey(provider),
                    catalogReady: retainedCount > 0,
                })
            }
        } catch (error) {
            const clearStaleLocal = provider.local === true
            if (clearStaleLocal) {
                root._catalogByProvider = Object.assign({}, root._catalogByProvider, {
                    [provider.id]: [],
                })
            }
            const retainedCount = clearStaleLocal ? 0 : (root._catalogByProvider[provider.id] ?? []).length
            root._setProviderState(provider.id, {
                status: "unavailable",
                modelCount: retainedCount,
                error: `invalid-discovery-output: ${error}`,
                stale: retainedCount > 0,
                hasKey: root._hasProviderKey(provider),
                catalogReady: retainedCount > 0,
            })
        }
    }

    function _publishModels(): void {
        let merged = []
        for (const providerId of Object.keys(root._catalogByProvider)) {
            merged = merged.concat(root._catalogByProvider[providerId] ?? [])
        }
        merged.sort((a, b) => {
            if (!!a.local !== !!b.local) return a.local ? -1 : 1
            if (!!a.free !== !!b.free) return a.free ? -1 : 1
            return String(a.displayName ?? a.remoteId).localeCompare(String(b.displayName ?? b.remoteId))
        })
        root.models = merged
    }

    function _saveCache(): void {
        cacheFile.setText(JSON.stringify({
            version: root.cacheVersion,
            savedAt: root.lastRefreshEpoch,
            providers: root.providerStates,
            catalogByProvider: root._catalogByProvider,
        }))
    }

    function _loadCache(): void {
        if (root._cacheHydrated || !cacheFile.loaded) return
        root._cacheHydrated = true
        const text = cacheFile.text()
        if (!text || text.trim().length === 0) return
        try {
            const data = JSON.parse(text)
            if ((data.version ?? 0) !== root.cacheVersion) return
            // Merge cached records only for providers not already touched by an
            // in-flight or completed live refresh (async FileView load can finish
            // after refreshAll() starts).
            const cachedCatalog = data.catalogByProvider ?? ({})
            const nextCatalog = Object.assign({}, root._catalogByProvider)
            for (const providerId of Object.keys(cachedCatalog)) {
                if (!Object.prototype.hasOwnProperty.call(nextCatalog, providerId))
                    nextCatalog[providerId] = cachedCatalog[providerId]
            }
            const cachedProviders = data.providers ?? ({})
            const nextStates = Object.assign({}, root.providerStates)
            for (const providerId of Object.keys(cachedProviders)) {
                if (!Object.prototype.hasOwnProperty.call(nextStates, providerId))
                    nextStates[providerId] = cachedProviders[providerId]
            }
            root._catalogByProvider = nextCatalog
            root.providerStates = nextStates
            if (root.lastRefreshEpoch === 0)
                root.lastRefreshEpoch = data.savedAt ?? 0
            root._publishModels()
            root.catalogUpdated()
        } catch (error) {
            // A damaged cache is disposable; live discovery will rebuild it.
        }
    }

    Connections {
        target: KeyringStorage
        function onLoadedChanged(): void {
            if (!KeyringStorage.loaded || !root.initialized) return
            if (root._pendingRefresh) root._pendingRefresh = false
            root.refreshAll()
        }
        function onKeyringDataChanged(): void {
            if (!KeyringStorage.loaded || !root.initialized) return
            root.refreshAll()
        }
    }

    Process {
        id: catalogProcess
        property string _pendingKey: ""
        stdinEnabled: true
        running: false
        stdout: StdioCollector {
            onStreamFinished: root._stdout = text
        }
        onStarted: {
            const secret = catalogProcess._pendingKey
            catalogProcess._pendingKey = ""
            catalogProcess.write(`${secret}\n`)
            catalogProcess.stdinEnabled = false
        }
        onExited: (exitCode, exitStatus) => {
            root._handleResult(root._stdout)
            root._activeProvider = null
            Qt.callLater(root._startNext)
        }
    }

    FileView {
        id: cacheFile
        path: root.initialized ? Qt.resolvedUrl(`${Directories.stateUserPath}/ai/model-catalog.json`) : ""
        blockLoading: false
        printErrors: false
        watchChanges: false
        onLoadedChanged: root._loadCache()
    }
}
