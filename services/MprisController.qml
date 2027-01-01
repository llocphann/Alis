pragma Singleton
pragma ComponentBehavior: Bound

import QtQml.Models
import QtQuick
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Services.Pipewire
import qs
import qs.modules.common
import qs.modules.common.functions

Singleton {
	id: root;
	
	// Raw filtered players - updated imperatively to avoid constant re-evaluation
	property list<MprisPlayer> players: []
	// Display players with duplicate filtering - USE THIS IN UI WIDGETS.
	// Kept imperative as well: metadata changes can re-evaluate duplicate
	// filtering without changing player identity, and a fresh array here makes
	// Repeater-based popups destroy/recreate delegates mid-track transition.
	property list<MprisPlayer> displayPlayers: []
	
	// Debounce timer for _rebuildPlayerList to coalesce rapid signal bursts
	Timer {
		id: _rebuildDebounce
		interval: 50
		repeat: false
		onTriggered: root._doRebuildPlayerList(false)
	}

	Timer {
		id: _emptyListGraceTimer
		interval: 1800
		repeat: false
		onTriggered: root._doRebuildPlayerList(true)
	}

	// Schedule a debounced rebuild
	function _rebuildPlayerList(): void {
		_rebuildDebounce.restart();
	}

	// Actual rebuild logic (called by debounce timer)
	function _doRebuildPlayerList(forceEmpty: bool): void {
		let newList = [];
		for (const player of Mpris.players.values) {
			if (isRealPlayer(player)) {
				newList.push(player);
			}
		}
		const allowEmpty = forceEmpty === true;
		if (!allowEmpty && newList.length === 0 && (displayPlayers?.length ?? 0) > 0) {
			_emptyListGraceTimer.restart();
			return;
		}
		if (newList.length > 0)
			_emptyListGraceTimer.stop();
		// Only reassign on real membership/order changes: a fresh array with the
		// same players cascades into displayPlayers and makes every Repeater-based
		// player UI destroy and recreate its delegates (visible flash on track
		// change, since title changes schedule rebuilds).
		if (!_samePlayerOrder(newList, players)) players = newList;

		const nextDisplayPlayers = _filterDuplicates(newList);
		if (!_samePlayerOrder(nextDisplayPlayers, displayPlayers)) displayPlayers = nextDisplayPlayers;

		// Keep trackedPlayer consistent with filtered list
		if (trackedPlayer && !players.includes(trackedPlayer)) {
			_manualPlayerSelection = false;
			trackedPlayer = players[0] ?? null;
		}
		const prevMpdPlayer = root.mpdPlayer
		const nextMpdPlayer = root._findMpdMprisPlayer()
		if (root.mpdPlayer !== nextMpdPlayer)
			root.mpdPlayer = nextMpdPlayer
		if (nextMpdPlayer) {
			root._mpdBridgeStartAttempted = false
			root._mpdBridgeRetryCount = 0
			_mpdBridgeRetry.stop()
		} else if (prevMpdPlayer !== null && !root._localMusicDaemonOwnsMpris && !root._localMusicPluginWillOwnMpris()) {
			root._recoverStandaloneMpdMpris()
		}
	}

	function _samePlayerOrder(a, b): bool {
		if ((a?.length ?? 0) !== (b?.length ?? 0)) return false;
		for (let i = 0; i < a.length; i++) {
			if (a[i] !== b[i]) return false;
		}
		return true;
	}
	
	property MprisPlayer trackedPlayer: null;
	property bool _manualPlayerSelection: false;
	property var _streamMetadataById: ({})
	property bool _mpdBridgeStartAttempted: false
	property bool _mpdBridgeExplicitRequested: false
	property int _mpdBridgeAvailable: -1 // -1 unknown, 0 unavailable, 1 installed
	property bool _mpdProcessSeen: false
	property string _mpdBridgeHost: "127.0.0.1"
	property int _mpdBridgePort: 6600
	readonly property bool _mpdBridgeCustomEndpoint: {
		const host = String(root._mpdBridgeHost ?? "").toLowerCase()
		const localHost = host === "127.0.0.1" || host === "localhost" || host === "::1"
		return !localHost || root._mpdBridgePort !== 6600
	}
	readonly property string _mpdPreferredMprisName: root._mpdBridgeCustomEndpoint
		? "org.mpris.MediaPlayer2.mpd.alis"
		: "org.mpris.MediaPlayer2.mpd"
	property MprisPlayer mpdPlayer: null

	function _findMpdMprisPlayer(): var {
		const preferred = root._mpdPreferredMprisName
		for (const player of Mpris.players.values) {
			const name = String(player?.dbusName ?? "")
			if (name === preferred)
				return player
		}
		// For the default localhost:6600 session, retain compatibility with an
		// already-running named mpd-mpris instance. A configured custom endpoint
		// must never silently bind to an unrelated MPD MPRIS player.
		if (root._mpdBridgeCustomEndpoint)
			return null
		for (const player of Mpris.players.values) {
			const name = String(player?.dbusName ?? "")
			if (name.startsWith("org.mpris.MediaPlayer2.mpd."))
				return player
		}
		return null
	}

	function _hasMpdMprisPlayer(): bool {
		return root._findMpdMprisPlayer() !== null
	}

	function _mpdCustomBridgeCommand(busName = "org.mpris.MediaPlayer2.mpd.alis"): var {
		const host = String(root._mpdBridgeHost ?? "")
		const nativeDispatch = Quickshell.shellPath("scripts/native-dispatch")
		const args = [nativeDispatch, "mpd-mpris", "--host", host]
		if (!host.startsWith("/")) {
			args.push("--port", String(root._mpdBridgePort))
		}
		const musicRoot = String(LocalMusic.configuredLibraryFolder || LocalMusic.detectedLibraryFolder || "").trim()
		if (musicRoot.length > 0) {
			args.push("--music-root", musicRoot)
		}
		if (busName) {
			args.push("--mpris-name", busName)
		}
		return args
	}

	property int _mpdBridgeGen: 0
	property double _mpdQuitSuppressUntilMs: 0

	function ensureMpdMprisBridge(host = "127.0.0.1", port = 6600): void {
		if (typeof AlisIntergration !== "undefined" && AlisIntergration
				&& (Boolean(AlisIntergration.localMusic?._quitting)
					|| (Boolean(AlisIntergration.localMusicExplicitlyReleased)
						&& !AlisIntergration.localMusic))) {
			return
		}
		root._mpdQuitSuppressUntilMs = 0
		const nextHost = String(host ?? "").trim().length > 0
			? String(host).trim() : "127.0.0.1"
		const numericPort = Number(port)
		const nextPort = Number.isFinite(numericPort) && numericPort > 0
			? Math.round(numericPort) : 6600
		const endpointChanged = nextHost !== root._mpdBridgeHost
			|| nextPort !== root._mpdBridgePort

		root._mpdBridgeExplicitRequested = true
		root._mpdBridgeHost = nextHost
		root._mpdBridgePort = nextPort
		if (root._mpdBridgeAvailable === 0) {
			root._mpdBridgeAvailable = -1
			root._mpdBridgeStartAttempted = false
		}
		if (endpointChanged) {
			root.mpdPlayer = null
			root._mpdBridgeStartAttempted = false
			if (_mpdMprisCustomProc.running)
				_mpdMprisCustomProc.running = false
		}

		const existing = root._findMpdMprisPlayer()
		if (existing) {
			root.mpdPlayer = existing
			return
		}
		// LocalMusic is an explicit request for this exact MPD session. The
		// localhost:6600 endpoint uses the distro user service; custom endpoints
		// get a Alis-named bridge instance so transport never targets another
		// MPD server by accident.
		root._maybeStartMpdMprisBridge()
	}

	function releaseMpdMprisBridge(): void {
		root._mpdBridgeGen += 1
		root._mpdQuitSuppressUntilMs = Date.now() + 2500
		root._mpdBridgeExplicitRequested = false
		root._mpdBridgeStartAttempted = false
		root._mpdBridgeRetryCount = 0
		_mpdBridgeSettle.stop()
		_mpdBridgeRetry.stop()
		_streamMetadataRefresh.stop()
		if (_mpdMprisProbeProc.running)
			_mpdMprisProbeProc.running = false
		if (_mpdMprisStartProc.running)
			_mpdMprisStartProc.running = false
		if (_mpdMprisCustomProc.running)
			_mpdMprisCustomProc.running = false
		const prevMeta = root._streamMetadataById ?? ({})
		const nextMeta = ({})
		let changed = false
		for (const key of Object.keys(prevMeta)) {
			const meta = prevMeta[key] ?? ({})
			const identity = [
				meta.appName, meta.appId, meta.binary, meta.nodeName
			].map(value => String(value ?? "").toLowerCase()).join(" ")
			if (identity.includes("music player daemon")
					|| /(^|[^a-z0-9])mpd([^a-z0-9]|$)/.test(identity)) {
				changed = true
				continue
			}
			nextMeta[key] = meta
		}
		if (changed)
			root._streamMetadataById = nextMeta
	}

	function _mpdPlaybackStreamPresent(): bool {
		if (Date.now() < root._mpdQuitSuppressUntilMs)
			return false
		for (const key of Object.keys(root._streamMetadataById ?? {})) {
			const meta = root._streamMetadataById[key] ?? {}
			const state = String(meta.state ?? "").toLowerCase()
			if (state.length > 0 && state !== "running")
				continue
			const identity = [
				meta.appName, meta.appId, meta.binary, meta.nodeName
			].map(value => String(value ?? "").toLowerCase()).join(" ")
			if (identity.includes("music player daemon")
					|| /(^|[^a-z0-9])mpd([^a-z0-9]|$)/.test(identity))
				return true
		}
		return false
	}

	readonly property bool _mpdBridgeBootstrapReady: Config.ready
		&& (typeof AlisIntergration === "undefined" || !AlisIntergration
			|| AlisIntergration.initialProbeDone !== false)
	readonly property bool _localMusicDaemonOwnsMpris: {
		if (typeof AlisIntergration === "undefined" || !AlisIntergration)
			return false
		const backend = AlisIntergration.localMusic
		return Boolean(backend && backend.embeddedMprisActive === true)
	}

	readonly property bool _localMusicConfigEnabled: Config.options?.dashboard?.music?.enable ?? true
	on_LocalMusicConfigEnabledChanged: {
		if (!root._localMusicConfigEnabled)
			root._recoverStandaloneMpdMpris()
	}

	function _localMusicPluginWillOwnMpris(): bool {
		if (typeof AlisIntergration === "undefined" || !AlisIntergration)
			return false
		if (!AlisIntergration.localMusicEnabled)
			return false
		if (!root._localMusicConfigEnabled)
			return false
		const backend = AlisIntergration.localMusic
		if (backend && backend._nativeBackendChecked === true && backend._nativeMpdEligible !== true)
			return false
		return true
	}

	function _recoverStandaloneMpdMpris(): void {
		if (!root._mpdBridgeBootstrapReady)
			return
		if (root._localMusicDaemonOwnsMpris || root._localMusicPluginWillOwnMpris())
			return
		if (root._hasMpdMprisPlayer()) {
			_mpdBridgeSettle.restart()
			return
		}
		root._mpdBridgeStartAttempted = false
		root._mpdBridgeRetryCount = 0
		if (root._mpdBridgeAvailable === 0)
			return
		if (root._mpdBridgeAvailable < 0
				|| !(root._mpdBridgeExplicitRequested || root._mpdProcessSeen || root._mpdPlaybackStreamPresent())) {
			if (!_mpdMprisProbeProc.running)
				_mpdMprisProbeProc.running = true
			return
		}
		root._maybeStartMpdMprisBridge()
	}

	on_LocalMusicDaemonOwnsMprisChanged: {
		if (!root._localMusicDaemonOwnsMpris && !root._localMusicPluginWillOwnMpris())
			root._recoverStandaloneMpdMpris()
	}

	function yieldMpdMprisToDaemon(host = "127.0.0.1", port = 6600): void {
		const nextHost = String(host ?? "").trim().length > 0
			? String(host).trim() : "127.0.0.1"
		const numericPort = Number(port)
		const nextPort = Number.isFinite(numericPort) && numericPort > 0
			? Math.round(numericPort) : 6600
		root._mpdBridgeHost = nextHost
		root._mpdBridgePort = nextPort
		root._mpdBridgeRustFallbackActive = false
		root._mpdBridgeStartAttempted = false
		_mpdBridgeRetry.stop()
		if (_mpdMprisCustomProc.running)
			_mpdMprisCustomProc.running = false
		_mpdBridgeSettle.restart()
	}

	function _maybeStartMpdMprisBridge(): void {
		if (root._hasMpdMprisPlayer()) {
			root._mpdBridgeStartAttempted = false
			_mpdBridgeRetry.stop()
			return
		}
		if (root._localMusicDaemonOwnsMpris) {
			if (_mpdMprisCustomProc.running)
				_mpdMprisCustomProc.running = false
			root._mpdBridgeStartAttempted = false
			_mpdBridgeRetry.stop()
			_mpdBridgeSettle.restart()
			return
		}
		if (!root._mpdBridgeBootstrapReady)
			return
		if (root._mpdBridgeAvailable === 0)
			return
		if (root._mpdBridgeAvailable < 0) {
			if (!_mpdMprisProbeProc.running)
				_mpdMprisProbeProc.running = true
			return
		}
		if (!(root._mpdBridgeExplicitRequested
				|| root._mpdProcessSeen || root._mpdPlaybackStreamPresent())
				|| root._mpdBridgeStartAttempted
				|| _mpdMprisStartProc.running
				|| _mpdMprisCustomProc.running)
			return

		// When the Local Music plugin is enabled and can run its native
		// persistent alis-mpdd daemon (--socket), let that single process own
		// both IPC and embedded MPRIS instead of spawning a duplicate --mpris
		// process. Fall back to the standalone bridge whenever Local Music is
		// disabled, absent, or confirmed ineligible for native alis-mpdd.
		if (root._localMusicPluginWillOwnMpris()) {
			const hasLiveStream = root._mpdPlaybackStreamPresent()
			const released = typeof AlisIntergration !== "undefined" && AlisIntergration
				&& Boolean(AlisIntergration.localMusicExplicitlyReleased)
			const alSaMpdActive = root._mpdProcessSeen && !released
			// Do not eagerly load LocalMusic.qml + alis-mpdd at boot while MPD is idle/stopped.
			// Load on explicit user demand, an active PipeWire MPD stream, or a live direct-ALSA MPD process.
			if (!AlisIntergration.localMusic && !root._mpdBridgeExplicitRequested && !hasLiveStream && !alSaMpdActive) {
				_mpdBridgeRetry.stop()
				return
			}
			if (!AlisIntergration.localMusic) {
				if (typeof AlisIntergration.demandLocalMusicForMpris === "function")
					AlisIntergration.demandLocalMusicForMpris(hasLiveStream || root._mpdBridgeExplicitRequested)
				else if (typeof AlisIntergration.demandLocalMusic === "function")
					AlisIntergration.demandLocalMusic()
			}
			if (_mpdMprisCustomProc.running)
				_mpdMprisCustomProc.running = false
			_mpdBridgeSettle.restart()
			return
		}

		root._mpdBridgeStartAttempted = true
		if (root._mpdBridgeCustomEndpoint) {
			_mpdMprisCustomProc.command = root._mpdCustomBridgeCommand()
			_mpdMprisCustomProc.running = true
		} else {
			if (_mpdMprisCustomProc.running)
				_mpdMprisCustomProc.running = false
			_mpdMprisStartProc.running = true
		}
	}

	// rmpc is an MPD client, not an MPRIS provider. Probe for the packaged bridge
	// and a local MPD process even before PipeWire exposes a stream; this also
	// covers MPD configurations that output directly through ALSA. The normal
	// Quickshell MPRIS path remains the sole Media API.
	Process {
		id: _mpdMprisProbeProc
		property int _gen: 0
		running: false
		onRunningChanged: if (running) _gen = root._mpdBridgeGen
		command: ["/usr/bin/bash", "-c",
			"([ -x \"${XDG_BIN_HOME:-$HOME/.local/bin}/alis-mpdd\" ] || command -v alis-mpdd >/dev/null 2>&1 || command -v mpd-mpris >/dev/null 2>&1) || exit 2; pgrep -x mpd >/dev/null 2>&1 || exit 1",
			"alis-mpd-mpris-probe"]
		onExited: (exitCode, _exitStatus) => {
			if (_gen !== root._mpdBridgeGen)
				return
			if (exitCode === 2) {
				root._mpdBridgeAvailable = 0
				root._mpdProcessSeen = false
				_mpdBridgeRetry.stop()
				return
			}
			root._mpdBridgeAvailable = 1
			root._mpdProcessSeen = exitCode === 0
			if (root._mpdBridgeExplicitRequested || root._mpdProcessSeen)
				root._maybeStartMpdMprisBridge()
			else
				_mpdBridgeRetry.restart()
		}
	}

	property bool _mpdBridgeRustFallbackActive: false

	// Start the distro-provided mpd-mpris user service if present; otherwise fall
	// back directly to Alis's built-in Rust MPRIS2 bridge in alis-mpdd.
	Process {
		id: _mpdMprisStartProc
		running: false
		command: ["/usr/bin/systemctl", "--user", "start", "mpd-mpris.service"]
		onExited: (exitCode, _exitStatus) => {
			if (exitCode === 0) {
				root._mpdBridgeRustFallbackActive = false
				_mpdBridgeSettle.restart()
				return
			}
			if (root._localMusicDaemonOwnsMpris || root._localMusicPluginWillOwnMpris()) {
				root._mpdBridgeStartAttempted = false
				_mpdBridgeSettle.restart()
				return
			}
			if (!_mpdMprisCustomProc.running && !root._hasMpdMprisPlayer()) {
				root._mpdBridgeRustFallbackActive = true
				_mpdMprisCustomProc.command = root._mpdCustomBridgeCommand("org.mpris.MediaPlayer2.mpd")
				_mpdMprisCustomProc.running = true
				return
			}
			_mpdBridgeRetry.restart()
		}
	}

	// A non-default MPD endpoint cannot use the distro unit unchanged because
	// that unit targets localhost:6600. mpd-mpris supports host/port/network and
	// instance-name flags, so keep one shell-owned bridge for the configured
	// endpoint and expose it as org.mpris.MediaPlayer2.mpd.alis.
	Process {
		id: _mpdMprisCustomProc
		running: false
		onStarted: _mpdBridgeSettle.restart()
		onExited: (_exitCode, _exitStatus) => {
			const wasFallback = root._mpdBridgeRustFallbackActive
			root._mpdBridgeRustFallbackActive = false
			if ((!root._mpdBridgeCustomEndpoint && !wasFallback) || !root._mpdBridgeExplicitRequested)
				return
			if (!root._hasMpdMprisPlayer()) {
				root._mpdBridgeStartAttempted = false
				_mpdBridgeRetry.restart()
			}
		}
	}

	Timer {
		id: _mpdBridgeSettle
		interval: 700
		repeat: false
		onTriggered: {
			root._rebuildPlayerList()
			_streamMetadataRefresh.restart()
			const explicitlyReleased = typeof AlisIntergration !== "undefined" && AlisIntergration
				&& Boolean(AlisIntergration.localMusicExplicitlyReleased)
			if (explicitlyReleased && !root._mpdPlaybackStreamPresent()) {
				root._mpdBridgeStartAttempted = false
				_mpdBridgeRetry.stop()
				return
			}
			if (!root._hasMpdMprisPlayer()) {
				root._mpdBridgeStartAttempted = false
				_mpdBridgeRetry.restart()
			}
		}
	}

	property int _mpdBridgeRetryCount: 0
	property string _lastStreamNodesSig: ""

	Timer {
		id: _mpdBridgeRetry
		interval: Math.min(120000, 30000 * Math.pow(2, Math.min(2, root._mpdBridgeRetryCount)))
		repeat: false
		onTriggered: {
			const explicitlyReleased = typeof AlisIntergration !== "undefined" && AlisIntergration
				&& Boolean(AlisIntergration.localMusicExplicitlyReleased)
			if (explicitlyReleased && !root._mpdPlaybackStreamPresent())
				return
			if (root._mpdBridgeRetryCount >= 4)
				return
			root._mpdBridgeRetryCount = root._mpdBridgeRetryCount + 1
			root._mpdBridgeStartAttempted = false
			if (root._mpdBridgeAvailable !== 0 && !_mpdMprisProbeProc.running)
				_mpdMprisProbeProc.running = true
		}
	}

	Timer {
		id: _streamMetadataRefresh
		interval: 1000
		repeat: false
		onTriggered: {
			if (!_streamMetadataProc.running && (Audio.outputAppNodes?.length ?? 0) > 0)
				_streamMetadataProc.running = true
		}
	}

	Process {
		id: _streamMetadataProc
		property int _gen: 0
		onRunningChanged: if (running) _gen = root._mpdBridgeGen
		command: ["pw-dump"]
		stdout: StdioCollector { id: _streamMetadataCollector }
		onExited: (exitCode, _exitStatus) => {
			if (exitCode !== 0) return
			try {
				const staleMpdSnapshot = _gen !== root._mpdBridgeGen
				const data = JSON.parse(_streamMetadataCollector.text ?? "[]")
				const next = {}
				for (const item of data) {
					if (item?.type !== "PipeWire:Interface:Node") continue
					const props = item?.info?.props ?? {}
					if (props["media.class"] !== "Stream/Output/Audio") continue
					const id = Number(item?.id ?? 0)
					if (!Number.isFinite(id) || id <= 0) continue
					const entry = {
						appName: props["application.name"] ?? "",
						appId: props["application.id"] ?? "",
						binary: props["application.process.binary"] ?? "",
						nodeName: props["node.name"] ?? "",
						mediaName: props["media.name"] ?? "",
						state: item?.info?.state ?? ""
					}
					if (staleMpdSnapshot) {
						const identity = [
							entry.appName, entry.appId, entry.binary, entry.nodeName
						].map(value => String(value ?? "").toLowerCase()).join(" ")
						if (identity.includes("music player daemon")
								|| /(^|[^a-z0-9])mpd([^a-z0-9]|$)/.test(identity))
							continue
					}
					next[id] = entry
				}
				root._streamMetadataById = next
				root._maybeStartMpdMprisBridge()
			} catch (e) {
				console.warn("[MprisController] Failed to parse PipeWire stream metadata:", e)
			}
		}
	}

	Connections {
		target: Audio
		function onOutputAppNodesChanged(): void {
			const nodes = Audio.outputAppNodes ?? []
			if (nodes.length === 0) {
				root._lastStreamNodesSig = ""
				root._streamMetadataById = ({})
				return
			}
			const sigParts = []
			let missingCached = false
			for (let i = 0; i < nodes.length; ++i) {
				const n = nodes[i]
				if (!n) continue
				const nid = Number(n.id ?? 0)
				const props = n.properties ?? {}
				sigParts.push(`${nid}:${props["application.name"] ?? ""}:${props["media.name"] ?? ""}`)
				if (nid > 0 && !root._streamMetadataById[nid])
					missingCached = true
			}
			const nextSig = sigParts.join("|")
			if (!missingCached && nextSig === root._lastStreamNodesSig)
				return
			root._lastStreamNodesSig = nextSig
			_streamMetadataRefresh.restart()
		}
	}
	
	// Reactive counter that forces re-evaluation when any player's state changes
	property int _playbackStateVersion: 0
	
	// Grace period tracking - keeps players visible during track transitions
	property var _playerGrace: ({})  // dbusName -> timestamp
	
	// Prioritize manual selection, then playing players over paused ones
	// Uses _playbackStateVersion to force activePlayer re-evaluation on state changes
	property MprisPlayer activePlayer: {
		// Touch version to create dependency
		const _ = _playbackStateVersion;
		const visiblePlayers = displayPlayers ?? [];
		// Only consider tracked if it survived display filtering
		const trackedVisible = visiblePlayers.includes(trackedPlayer) ? trackedPlayer : null;
		if (_manualPlayerSelection && trackedVisible) return trackedVisible;
		// Prefer the same deduped/art-capable player set used by popup surfaces
		for (let i = 0; i < visiblePlayers.length; i++) {
			if (visiblePlayers[i]?.isPlaying) return visiblePlayers[i];
		}
		if (trackedVisible) return trackedVisible;
		if (visiblePlayers.length > 0) return visiblePlayers[0];

		// Raw fallback only for transient gaps while filtered players rebuild
		const trackedRaw = players.includes(trackedPlayer) ? trackedPlayer : null;
		if (_manualPlayerSelection && trackedRaw) return trackedRaw;
		for (let i = 0; i < players.length; i++) {
			if (players[i]?.isPlaying) return players[i];
		}
		if (trackedRaw) return trackedRaw;
		return players[0] ?? null;
	}

	property MprisPlayer playingPlayer: {
		const _ = _playbackStateVersion;
		const visiblePlayers = displayPlayers ?? [];
		for (let i = 0; i < visiblePlayers.length; i++) {
			const vp = visiblePlayers[i];
			if (vp && vp.isPlaying) return vp;
		}
		for (let i = 0; i < players.length; i++) {
			const p = players[i];
			if (p && p.isPlaying) return p;
		}
		try {
			const rawValues = Mpris.players?.values;
			const rawPlayers = rawValues ? Array.from(rawValues) : [];
			for (let i = 0; i < rawPlayers.length; i++) {
				const rawPlayer = rawPlayers[i];
				if (rawPlayer && rawPlayer.isPlaying && root.isRealPlayer(rawPlayer))
					return rawPlayer;
			}
		} catch (_e) {}
		return null;
	}

	readonly property bool isYtMusicActive: false
	
	property bool hasPlasmaIntegration: false
	property bool hasWtype: false
	property bool _browserCapabilitiesProbed: false

	function _isBrowserCapabilityPlayer(player): bool {
		const name = String(player?.dbusName ?? "").toLowerCase()
		return name.includes("firefox")
			|| name.includes("chromium")
			|| name.includes("chrome")
			|| name.includes("brave")
			|| name.includes("vivaldi")
			|| name.includes("opera")
			|| name.includes("librewolf")
			|| name.includes("floorp")
			|| name.includes("waterfox")
			|| name.includes("plasma-browser-integration")
	}

	function _ensureBrowserCapabilities(player = null): void {
		if (root._browserCapabilitiesProbed || plasmaIntegrationCheckProc.running)
			return
		if (player) {
			if (!root._isBrowserCapabilityPlayer(player))
				return
		} else {
			let relevant = false
			for (const candidate of Mpris.players.values) {
				if (root._isBrowserCapabilityPlayer(candidate)) {
					relevant = true
					break
				}
			}
			if (!relevant)
				return
		}
		plasmaIntegrationCheckProc.running = true
	}

	Process {
		id: plasmaIntegrationCheckProc
		running: false
		command: ["/usr/bin/bash", "-c", "command -v plasma-browser-integration-host >/dev/null; plasma=$?; ([ -x \"$1\" ] || command -v wtype >/dev/null); vkbd=$?; exit $((plasma + vkbd * 10))", "alis-browser-cap-probe", Quickshell.shellPath("scripts/native-dispatch")]
		onExited: (exitCode) => {
			root._browserCapabilitiesProbed = true
			root.hasPlasmaIntegration = (exitCode % 10) === 0;
			root.hasWtype = Math.floor(exitCode / 10) === 0;
		}
	}

	on_MpdBridgeBootstrapReadyChanged: {
		if (root._mpdBridgeBootstrapReady && root._mpdBridgeAvailable < 0 && !_mpdMprisProbeProc.running && !root._hasMpdMprisPlayer())
			_mpdMprisProbeProc.running = true
		else if (root._mpdBridgeBootstrapReady && !root._hasMpdMprisPlayer())
			root._maybeStartMpdMprisBridge()
	}

	Connections {
		target: typeof AlisIntergration !== "undefined" ? AlisIntergration : null
		ignoreUnknownSignals: true
		function onLocalMusicEnabledChanged(): void {
			if (!AlisIntergration.localMusicEnabled)
				root._recoverStandaloneMpdMpris()
		}
		function onWorkerReleaseRequested(pluginId: string): void {
			if (pluginId === "local_music")
				root.releaseMpdMprisBridge()
		}
		function onLocalMusicExplicitlyReleasedChanged(): void {
			if (AlisIntergration.localMusicExplicitlyReleased)
				root.releaseMpdMprisBridge()
			else
				root._mpdQuitSuppressUntilMs = 0
		}
	}

	Component.onCompleted: {
		if ((Audio.outputAppNodes?.length ?? 0) > 0)
			_streamMetadataRefresh.start()
		if (root._mpdBridgeBootstrapReady)
			_mpdMprisProbeProc.running = true
		root._ensureBrowserCapabilities()
	}
	
	// Check if player is in grace period (recently had valid metadata)
	function _isInGracePeriod(player): bool {
		const name = player?.dbusName ?? "";
		if (!name) return false;
		const graceTime = _playerGrace[name];
		if (!graceTime) return false;
		return (Date.now() - graceTime) < 2000; // 2 second grace period
	}
	
	// Update grace period for a player with valid metadata
	function _updateGrace(player): void {
		const name = player?.dbusName ?? "";
		if (!name) return;
		if (player.trackTitle || player.isPlaying) {
			_playerGrace[name] = Date.now();
		}
	}
	
	// Cache for mpv instance check to avoid repeated iteration
	property var _mpvInstanceCache: ({ hasMpvInstance: false, hasMpvBase: false })
	
	Connections {
		target: Config
		function onConfigChanged() {
			root._updateMpvCache();
			root._rebuildPlayerList();
		}
	}
	
	onHasPlasmaIntegrationChanged: {
		root._updateMpvCache();
		root._rebuildPlayerList();
	}
	
	function _updateMpvCache(): void {
		let hasMpvInstance = false;
		let hasMpvBase = false;
		for (const p of Mpris.players.values) {
			const name = p?.dbusName ?? "";
			if (name.startsWith("org.mpris.MediaPlayer2.mpv.instance")) hasMpvInstance = true;
			if (name === "org.mpris.MediaPlayer2.mpv") hasMpvBase = true;
		}
		_mpvInstanceCache = { hasMpvInstance, hasMpvBase };
	}

	// Check if a URL belongs to a known streaming/media site (not just YouTube)
	function _isStreamingSite(url): bool {
		if (!url) return false;
		const u = url.toLowerCase();
		// Video platforms
		if (u.includes("youtube.com") || u.includes("youtu.be")) return true;
		if (u.includes("music.youtube.com")) return true;
		if (u.includes("twitch.tv")) return true;
		if (u.includes("vimeo.com")) return true;
		if (u.includes("dailymotion.com")) return true;
		if (u.includes("crunchyroll.com")) return true;
		if (u.includes("netflix.com")) return true;
		if (u.includes("disneyplus.com")) return true;
		if (u.includes("hbomax.com") || u.includes("max.com")) return true;
		if (u.includes("primevideo.com") || u.includes("amazon.com/gp/video")) return true;
		if (u.includes("hulu.com")) return true;
		if (u.includes("peacocktv.com")) return true;
		if (u.includes("bilibili.com")) return true;
		if (u.includes("niconico.jp") || u.includes("nicovideo.jp")) return true;
		// Audio/music platforms
		if (u.includes("soundcloud.com")) return true;
		if (u.includes("bandcamp.com")) return true;
		if (u.includes("deezer.com")) return true;
		if (u.includes("tidal.com")) return true;
		if (u.includes("music.apple.com")) return true;
		if (u.includes("pandora.com")) return true;
		if (u.includes("mixcloud.com")) return true;
		// Podcasts
		if (u.includes("podcasts.google.com")) return true;
		if (u.includes("open.spotify.com")) return true;
		if (u.includes("podcasts.apple.com")) return true;
		return false;
	}

	function _isYoutubeUrl(url): bool {
		const value = (url ?? "").toString().toLowerCase();
		return value.includes("youtube.com") || value.includes("youtu.be");
	}

	function _extractYoutubeVideoId(url): string {
		const value = (url ?? "").toString();
		if (!value) return "";
		let match = value.match(/[?&]v=([A-Za-z0-9_-]{11})/);
		if (match?.[1]) return match[1];
		match = value.match(/youtu\.be\/([A-Za-z0-9_-]{11})/);
		if (match?.[1]) return match[1];
		match = value.match(/youtube\.com\/(?:shorts|live|embed)\/([A-Za-z0-9_-]{11})/);
		return match?.[1] ?? "";
	}

	property var _resolvedTrackLengths: ({})
	property var _pendingLengthLookups: ({})
	property int _resolvedTrackLengthsVersion: 0
	property int _playerMetaVersion: 0
	property var _playerTrackSignatures: ({})
	property var _playerStaleLengths: ({})
	property var _playerTransitionUntilMs: ({})

	function _playerIdKey(player): string {
		if (!player) return "";
		return String(player.dbusName ?? player.identity ?? player.uniqueId ?? "");
	}

	function _playerIdentityKey(player): string {
		if (!player) return "";
		const rawUrl = String(player.metadata?.["xesam:url"] ?? "").trim();
		const title = root._normTitle(player.trackTitle);
		const artist = root._normTitle(player.trackArtist);
		return `${rawUrl}|${title}|${artist}`;
	}

	function _markPlayerTrackTransition(player): void {
		if (!player) return;
		const pid = root._playerIdKey(player);
		if (!pid) return;
		const sig = root._playerIdentityKey(player);
		const prevSig = String(root._playerTrackSignatures[pid] ?? "");
		if (prevSig === sig)
			return;
		if (prevSig.length > 0 && sig.length > 0) {
			const prevLen = StringUtils.validMediaDuration(player.length);
			if (prevLen > 0) {
				const nextStale = Object.assign({}, root._playerStaleLengths);
				nextStale[pid] = prevLen;
				root._playerStaleLengths = nextStale;
			}
			const nextUntil = Object.assign({}, root._playerTransitionUntilMs);
			nextUntil[pid] = Date.now() + 1800;
			root._playerTransitionUntilMs = nextUntil;
			_transitionExpiryTimer.restart();
		}
		const nextSigs = Object.assign({}, root._playerTrackSignatures);
		nextSigs[pid] = sig;
		root._playerTrackSignatures = nextSigs;
		root._playerMetaVersion++;
	}

	function _isPlayerTransitionLengthStale(player, candidateLen: real): bool {
		if (!player || candidateLen <= 0) return false;
		const pid = root._playerIdKey(player);
		if (!pid) return false;
		const until = Number(root._playerTransitionUntilMs[pid] ?? 0);
		if (Date.now() >= until)
			return false;
		const staleLen = Number(root._playerStaleLengths[pid] ?? 0);
		return staleLen > 0 && Math.abs(candidateLen - staleLen) <= 0.5;
	}

	function _clearPlayerTransitionState(player): void {
		if (!player) return;
		const pid = root._playerIdKey(player);
		if (!pid) return;
		if (root._playerTransitionUntilMs[pid] !== undefined) {
			const nextUntil = Object.assign({}, root._playerTransitionUntilMs);
			delete nextUntil[pid];
			root._playerTransitionUntilMs = nextUntil;
		}
		if (root._playerStaleLengths[pid] !== undefined) {
			const nextStale = Object.assign({}, root._playerStaleLengths);
			delete nextStale[pid];
			root._playerStaleLengths = nextStale;
		}
		root._playerMetaVersion++;
	}

	function _durationCacheKeysForPlayer(player): var {
		if (!player) return [];
		const keys = [];
		const rawUrl = String(player.metadata?.["xesam:url"] ?? "").trim();
		const videoId = root._extractYoutubeVideoId(rawUrl);
		if (videoId.length > 0)
			keys.push(`yt:${videoId}`);
		if (rawUrl.length > 0 && !rawUrl.endsWith(".youtube.com/") && !rawUrl.endsWith("//youtube.com/"))
			keys.push(`url:${rawUrl}`);
		const title = root._normTitle(player.trackTitle).replace(/\s+-\s+youtube$/, "");
		const artist = root._normTitle(player.trackArtist);
		if (title.length > 0)
			keys.push(`meta:${player.dbusName ?? ""}:${title}|${artist}`);
		return keys;
	}

	function _rememberLengthForKeys(keys: var, lengthSeconds: real): void {
		const valid = StringUtils.validMediaDuration(lengthSeconds);
		if (valid <= 0 || !keys || keys.length === 0)
			return;
		let changed = false;
		const next = Object.assign({}, root._resolvedTrackLengths);
		for (const key of keys) {
			if (!key) continue;
			if (Math.abs(Number(next[key] ?? 0) - valid) > 0.5) {
				next[key] = valid;
				changed = true;
			}
		}
		if (changed) {
			root._resolvedTrackLengths = next;
			root._resolvedTrackLengthsVersion++;
		}
	}

	function _rememberPlayerLength(player): void {
		if (!player || !(player.lengthSupported ?? false))
			return;
		if (player === root.mpdPlayer && LocalMusic.available && !LocalMusic.mprisMatchesCurrentTrack())
			return;
		const valid = StringUtils.validMediaDuration(player.length);
		if (valid <= 0)
			return;
		if (root._isPlayerTransitionLengthStale(player, valid))
			return;
		root._rememberLengthForKeys(root._durationCacheKeysForPlayer(player), valid);
	}

	function _lookupResolvedTrackLength(player): real {
		const _ = root._resolvedTrackLengthsVersion;
		if (!player) return 0;
		const keys = root._durationCacheKeysForPlayer(player);
		const map = root._resolvedTrackLengths ?? {};
		for (const key of keys) {
			const val = StringUtils.validMediaDuration(map[key] ?? 0);
			if (val > 0)
				return val;
		}
		return 0;
	}

	function _resolveExternalDurationForPlayer(player): void {
		if (!player) return;
		if ((player.lengthSupported ?? false) && StringUtils.validMediaDuration(player.length) > 0) {
			root._rememberPlayerLength(player);
			return;
		}
		if (root._lookupResolvedTrackLength(player) > 0)
			return;
		const keys = root._durationCacheKeysForPlayer(player);
		if (keys.length === 0)
			return;
		const primaryKey = keys[0];
		if (root._pendingLengthLookups[primaryKey])
			return;

		const rawUrl = String(player.metadata?.["xesam:url"] ?? "").trim();
		const videoId = root._extractYoutubeVideoId(rawUrl);
		if (videoId.length > 0) {
			const nextPending = Object.assign({}, root._pendingLengthLookups);
			nextPending[primaryKey] = true;
			root._pendingLengthLookups = nextPending;

			const xhr = new XMLHttpRequest();
			xhr.open("POST", "https://www.youtube.com/youtubei/v1/player?prettyPrint=false");
			xhr.setRequestHeader("Content-Type", "application/json");
			xhr.onreadystatechange = function() {
				if (xhr.readyState !== XMLHttpRequest.DONE)
					return;
				const updatedPending = Object.assign({}, root._pendingLengthLookups);
				delete updatedPending[primaryKey];
				root._pendingLengthLookups = updatedPending;
				if (xhr.status >= 200 && xhr.status < 300) {
					try {
						const resp = JSON.parse(xhr.responseText);
						const len = StringUtils.validMediaDuration(Number(resp?.videoDetails?.lengthSeconds ?? 0));
						if (len > 0) {
							const latestKeys = keys.concat(root._durationCacheKeysForPlayer(player));
							root._rememberLengthForKeys(latestKeys, len);
						}
					} catch (_e) {}
				}
			};
			xhr.send(JSON.stringify({
				videoId: videoId,
				context: {
					client: {
						clientName: "WEB",
						clientVersion: "2.20250101.00.00"
					}
				}
			}));
			return;
		}

		const rawTitle = String(player.trackTitle ?? "").trim().replace(/\s+-\s+YouTube$/i, "");
		const rawArtist = String(player.trackArtist ?? "").trim();
		if (rawTitle.length > 0 && rawArtist.length > 0) {
			const nextPending = Object.assign({}, root._pendingLengthLookups);
			nextPending[primaryKey] = true;
			root._pendingLengthLookups = nextPending;

			const xhr = new XMLHttpRequest();
			const queryUrl = `https://lrclib.net/api/search?track_name=${encodeURIComponent(rawTitle)}&artist_name=${encodeURIComponent(rawArtist)}`;
			xhr.open("GET", queryUrl);
			xhr.onreadystatechange = function() {
				if (xhr.readyState !== XMLHttpRequest.DONE)
					return;
				const updatedPending = Object.assign({}, root._pendingLengthLookups);
				delete updatedPending[primaryKey];
				root._pendingLengthLookups = updatedPending;
				if (xhr.status >= 200 && xhr.status < 300) {
					try {
						const resp = JSON.parse(xhr.responseText);
						const item = Array.isArray(resp) ? resp[0] : resp;
						const len = StringUtils.validMediaDuration(Number(item?.duration ?? 0));
						if (len > 0) {
							const latestKeys = keys.concat(root._durationCacheKeysForPlayer(player));
							root._rememberLengthForKeys(latestKeys, len);
						}
					} catch (_e) {}
				}
			};
			xhr.send();
		}
	}

	function _syncBrowserPlayerPositionAndLength(player): void {
		if (!player) return;
		if ((player.lengthSupported ?? false) && StringUtils.validMediaDuration(player.length) > 0) {
			root._rememberPlayerLength(player);
			return;
		}
		root._resolveExternalDurationForPlayer(player);
	}

	function effectiveLengthForPlayer(player): real {
		const _ = root._resolvedTrackLengthsVersion + root._playerMetaVersion;
		if (!player) {
			return 0;
		}
		if (player === root.mpdPlayer && LocalMusic.available) {
			const mpdLen = StringUtils.validMediaDuration(LocalMusic.currentDuration);
			if (mpdLen > 0)
				return mpdLen;
			if (!LocalMusic.mprisMatchesCurrentTrack())
				return 0;
		}
		if (player.lengthSupported ?? false) {
			const directLen = StringUtils.validMediaDuration(player.length);
			if (directLen > 0 && !root._isPlayerTransitionLengthStale(player, directLen))
				return directLen;
		}
		const resolved = root._lookupResolvedTrackLength(player);
		if (resolved > 0)
			return resolved;
		Qt.callLater(() => root._syncBrowserPlayerPositionAndLength(player));
		return 0;
	}

	function effectivePositionForPlayer(player, effectiveLength = -1): real {
		const _ = root._playerMetaVersion;
		const len = effectiveLength >= 0
			? StringUtils.validMediaDuration(effectiveLength)
			: root.effectiveLengthForPlayer(player);
		if (!player) {
			return 0;
		}
		const isMpd = player === root.mpdPlayer && LocalMusic.available;
		if (isMpd) {
			const mpdPos = (LocalMusic.hasCurrentTrack || LocalMusic.currentDuration > 0 || !LocalMusic.mprisMatchesCurrentTrack())
				? LocalMusic.lyricsPosition
				: (player.position ?? 0);
			return StringUtils.boundedMediaPosition(mpdPos, len);
		}
		const rawPos = Number(player.position ?? 0);
		const pid = root._playerIdKey(player);
		if (pid && Date.now() < Number(root._playerTransitionUntilMs[pid] ?? 0)) {
			const staleLen = Number(root._playerStaleLengths[pid] ?? 0);
			if (staleLen > 0 && rawPos > 5 && Math.abs(rawPos - staleLen) < 15)
				return 0;
		}
		return StringUtils.boundedMediaPosition(rawPos, len);
	}

	Timer {
		id: _transitionExpiryTimer
		interval: 1850
		repeat: false
		onTriggered: root._playerMetaVersion++
	}

	function _hasActiveYoutubeSessionMetadata(player): bool {
		if (!player?.isPlaying) return false;
		const artist = (player.trackArtist ?? "").trim();
		const artUrl = (player.trackArtUrl ?? "").trim();
		const length = (player.lengthSupported ?? false)
			? (player.length ?? 0)
			: root._lookupResolvedTrackLength(player);
		return artist.length > 0 || artUrl.length > 0 || length >= 30;
	}

	function isRealPlayer(player) {
		if (!Config.options?.media?.filterDuplicatePlayers) return true;
		const name = player?.dbusName ?? "";
		if (!name) return false;

		// Explicitly drop X/Twitter media noise early (url/title/album)
		const rawUrl = player?.metadata?.["xesam:url"] ?? "";
		const lowerUrl = rawUrl.toLowerCase();
		const lowerTitle = (player?.trackTitle ?? "").toLowerCase();
		const lowerAlbum = (player?.trackAlbum ?? "").toLowerCase();
		// YouTube hover previews inherit the browser MPRIS service, but their
		// page URL has no playable video id. Reject them before the streaming
		// branches below can accept isPlaying/length as sufficient evidence,
		// unless the browser has an actively playing MediaSession with real
		// artist/art/duration metadata (Firefox/Zen reports origin-only
		// https://www.youtube.com/ when unfocused or on another workspace).
		if (root._isBrowserPlayer(player) && root._isYoutubeUrl(rawUrl)
				&& root._extractYoutubeVideoId(rawUrl).length === 0
				&& !root._hasActiveYoutubeSessionMetadata(player)) {
			return false;
		}
		if (lowerUrl.includes("x.com") || lowerUrl.includes("twitter.com") ||
			lowerTitle.includes("x.com") || lowerTitle.includes("twitter.com") ||
			lowerAlbum.includes("x.com") || lowerAlbum.includes("twitter.com")) {
			return false;
		}
		// Additional heuristic: browser titles like "... on X: ..." or "... / X" (no url present)
		const isBrowserPlayerName = name.includes("firefox") || name.includes("chrome") || name.includes("chromium") ||
			name.includes("brave") || name.includes("vivaldi") || name.includes("opera");
		if (isBrowserPlayerName) {
			if (lowerTitle.includes(" on x:") || lowerTitle.includes(" / x")) {
				return false;
			}
		}
		
		// mpv handling
		if (name === "org.mpris.MediaPlayer2.mpv" || name.startsWith("org.mpris.MediaPlayer2.mpv.instance")) {
			// Use cached values instead of iterating
			if (name === "org.mpris.MediaPlayer2.mpv" && _mpvInstanceCache.hasMpvInstance) return false;
			// Drop ghost mpv.instance entries when base mpv exists
			if (name.startsWith("org.mpris.MediaPlayer2.mpv.instance")) {
				const hasAnyMeta = !!(player.trackTitle || player.trackArtist || (player.metadata?.["xesam:url"] ?? ""));
				if (_mpvInstanceCache.hasMpvBase && !player.isPlaying && !hasAnyMeta) return false;
			}
		}
		
		// Filter playerctld proxy
		if (name.startsWith('org.mpris.MediaPlayer2.playerctld')) return false;
		
		// Handle plasma-browser-integration (KDE Plasma)
		// Accept browsers playing real media content (YouTube, streaming sites, long-form audio/video)
		if (hasPlasmaIntegration) {
			const isBrowser = name.startsWith('org.mpris.MediaPlayer2.firefox') ||
				name.startsWith('org.mpris.MediaPlayer2.chromium') ||
				name.startsWith('org.mpris.MediaPlayer2.chrome');
			if (isBrowser) {
				const trackUrl = player.metadata?.["xesam:url"] ?? "";
				const hasProgress = (player.position ?? 0) > 0 || (player.length ?? 0) > 0;
				if (!player.isPlaying && !hasProgress) return false;
				// Accept known streaming sites
				if (_isStreamingSite(trackUrl)) return true;
				// Accept any browser media with sufficient length (> 30s = real content)
				if ((player.length ?? 0) >= 30) return true;
				// Accept if actively playing — live streams/TV (Twitch, etc.) never
				// report position/length, so isPlaying alone is the reliable signal.
				// The guard above already dropped the true noise case (not playing
				// and no progress), so this can't let hover-preview junk through.
				if (player.isPlaying) return true;
				// Otherwise filter (likely noise)
				return false;
			}
		}
		// plasma-browser-integration publishes its own name
		if (name === 'org.mpris.MediaPlayer2.plasma-browser-integration') {
			const trackUrl = player.metadata?.["xesam:url"] ?? "";
			const hasProgress = (player.position ?? 0) > 0 || (player.length ?? 0) > 0;
			if (!player.isPlaying && !hasProgress) return false;

			// KDE can leave a generic paused bridge (for example "(1) YouTube")
			// beside Chromium's real, actively playing MPRIS object. Keeping both
			// creates a duplicate media card and an extra effects tree. Drop only
			// that generic bridge while another browser player is actually playing.
			const genericTitle = root._normTitle(player.trackTitle)
				.replace(/^\(\d+\)\s*/, "")
			const genericBridge = genericTitle === "youtube"
				|| genericTitle === "chromium"
				|| genericTitle === "google chrome"
				|| genericTitle === "firefox"
			if (!player.isPlaying && genericBridge && root._hasOtherPlayingBrowserPlayer(player))
				return false;

			// During a YouTube thumbnail preview Plasma can publish the preview
			// title while retaining the current video's URL and clearing its art.
			// The native browser provider still carries the coherent title for that
			// same URL, so prefer it until Plasma finishes the metadata handoff.
			if (!(player.trackArtUrl ?? "").length
					&& root._hasConflictingBrowserPeer(player))
				return false;

			if (_isStreamingSite(trackUrl)) return true;
			if ((player.length ?? 0) >= 30) return true;
			// Live streams/TV never report position/length — isPlaying is enough
			// once the noise guard above has already run.
			if (player.isPlaying) return true;
			return false;
		}
		
		// Filter duplicate MPD instances
		if (name.endsWith('.mpd') && !name.endsWith('MediaPlayer2.mpd')) return false;
		
		// Track transition handling - keep player visible during metadata changes
		const isPlaying = player.playbackState === MprisPlaybackState.Playing;
		const hasTitle = player.trackTitle && player.trackTitle.length > 0;
		
		if (!hasTitle) {
			// Keep if playing (track loading)
			if (isPlaying) {
				_updateGrace(player);
				return true;
			}
			// Keep if in grace period (recently had valid metadata)
			if (_isInGracePeriod(player)) return true;
			// Otherwise filter out
			return false;
		}
		
		// Update grace period for valid players
		_updateGrace(player);
		
		// Enhanced GIF/short media detection
		const trackUrl = player.metadata?.["xesam:url"] ?? "";
		const mimeType = player.metadata?.["xesam:mimeType"] ?? "";
		const trackLength = (player.lengthSupported ?? false)
			? (player.length ?? 0)
			: root._lookupResolvedTrackLength(player);
		
		// Filter very short media (< 5 seconds) - likely GIFs or ads
		if (trackLength > 0 && trackLength < 5) return false;
		// Block explicit image/gif mime types even if length unknown
		const mimeLower = mimeType.toLowerCase();
		if (mimeLower.includes("image/gif") || mimeLower.includes("image/webp")) return false;
		
		// Filter known GIF/image hosting patterns
		if (trackUrl) {
			const urlLower = trackUrl.toLowerCase();
			// Explicit extensions
			if (urlLower.match(/\.(gif|gifv|webp)(\?|#|$)/)) return false;
			// Common GIF/image hosts
			if (urlLower.includes("giphy.com")) return false;
			if (urlLower.includes("x.com")) return false;
			if (urlLower.includes("tenor.com")) return false;
			if (urlLower.includes("imgur.com") && (urlLower.endsWith(".gif") || urlLower.endsWith(".gifv"))) return false;
			if (urlLower.includes("gfycat.com")) return false;
			if (urlLower.includes("redgifs.com")) return false;
			// Twitter/X embedded media (often auto-playing videos)
			if (urlLower.includes("video.twimg.com") && trackLength < 30) return false;
			if (urlLower.includes("pbs.twimg.com")) return false;
		}
		
		// Filter browser players with very short content (likely embedded videos/GIFs)
		const isBrowserPlayer = name.includes("firefox") || name.includes("chrome") || name.includes("chromium") || 
		                        name.includes("brave") || name.includes("vivaldi") || name.includes("opera");
		if (isBrowserPlayer && trackLength > 0 && trackLength < 15 && !trackUrl.includes("youtube.com") && !trackUrl.includes("youtu.be")) {
			return false;
		}
		// Ignore YouTube hover cards with zero progress (no playback yet)
		if (isBrowserPlayer && root._isYoutubeUrl(trackUrl)) {
			if (root._extractYoutubeVideoId(trackUrl).length === 0
					&& !root._hasActiveYoutubeSessionMetadata(player)) return false;
			if (!player.isPlaying) {
				const hasProgress = (player.position ?? 0) > 0 || (player.length ?? 0) > 0;
				if (!hasProgress) return false;
			}
		}
		
		return true;
	}
	
	signal trackChanged(reverse: bool);

	property bool __reverse: false;

	property var activeTrack;

	function _isYtMusicMpvRaw(player): bool {
		return false;
	}

	function _isYtMusicMpv(player): bool {
		return false;
	}
	
	function _normTitle(s): string {
		return (s ?? "").toLowerCase().replace(/[\t\r\n|•·]+/g, " ").replace(/\s+/g, " ").trim();
	}

	function _isBrowserPlayer(player): bool {
		if (!player) return false;
		const name = (player.dbusName ?? "").toLowerCase();
		const identity = (player.identity ?? "").toLowerCase();
		const entry = (player.desktopEntry ?? "").toLowerCase();
		return name.includes("plasma-browser-integration") || name.includes("firefox") ||
			name.includes("chrome") || name.includes("chromium") || name.includes("brave") ||
			name.includes("vivaldi") || name.includes("opera") || identity.includes("firefox") ||
			identity.includes("zen") || entry.includes("zen") || entry.includes("firefox");
	}

	function _hasOtherPlayingBrowserPlayer(excludedPlayer): bool {
		for (const candidate of Mpris.players.values) {
			if (candidate !== excludedPlayer && candidate?.isPlaying && root._isBrowserPlayer(candidate))
				return true;
		}
		return false;
	}

	function _hasConflictingBrowserPeer(player): bool {
		const url = (player?.metadata?.["xesam:url"] ?? "").toString();
		const title = root._normTitle(player?.trackTitle)
			.replace(/\s+-\s+youtube$/, "");
		if (!url.length || !title.length) return false;

		for (const candidate of Mpris.players.values) {
			if (candidate === player || !root._isBrowserPlayer(candidate)) continue;
			const candidateUrl = (candidate?.metadata?.["xesam:url"] ?? "").toString();
			if (candidateUrl !== url) continue;
			const candidateTitle = root._normTitle(candidate?.trackTitle)
				.replace(/\s+-\s+youtube$/, "");
			if (candidateTitle.length > 0 && !title.includes(candidateTitle)
					&& !candidateTitle.includes(title))
				return true;
		}
		return false;
	}

	function _isBrowserYoutubePlayer(player): bool {
		if (!player) return false;
		const url = (player.metadata?.["xesam:url"] ?? "").toLowerCase();
		const title = (player.trackTitle ?? "").toLowerCase();
		return root._isBrowserPlayer(player)
			&& (url.includes("youtube.com") || url.includes("youtu.be") || title.includes("youtube"));
	}

	function _matchingBrowserWindow(player) {
		if (!CompositorService.isNiri || !player)
			return null;

		const playerTitle = root._normTitle(player.trackTitle).replace(/\s+-\s+youtube$/, "");
		const wins = NiriService.windows ?? [];
		let bestWindow = null;
		let bestScore = 0;
		for (let i = 0; i < wins.length; i++) {
			const win = wins[i];
			const appId = (win.app_id ?? "").toLowerCase();
			const winTitle = root._normTitle(win.title);
			let score = 0;
			if (appId.includes("zen") || appId.includes("firefox") || appId.includes("brave") ||
				appId.includes("chrome") || appId.includes("chromium") || appId.includes("vivaldi") ||
				appId.includes("opera") || appId.includes("librewolf") || appId.includes("floorp") ||
				appId.includes("waterfox"))
				score += 2;
			if (playerTitle.length > 0 && winTitle.length > 0 && (winTitle.includes(playerTitle) || playerTitle.includes(winTitle)))
				score += 5;
			if (winTitle.includes("youtube"))
				score += 2;
			if (win.is_focused)
				score += 1;
			if (score > bestScore) {
				bestScore = score;
				bestWindow = win;
			}
		}
		return bestScore >= 5 ? bestWindow : null;
	}

	function _canUseBrowserNavigationFallback(player): bool {
		return root.hasWtype && !GlobalStates.screenLocked && CompositorService.isNiri && root._isBrowserYoutubePlayer(player) && root._matchingBrowserWindow(player) !== null;
	}

	function _navigateBrowserYoutube(player, direction: string): void {
		const win = root._matchingBrowserWindow(player);
		if (!win)
			return;

		const restoreWindow = NiriService.activeWindow;
		const restoreId = restoreWindow && restoreWindow.id !== win.id ? String(restoreWindow.id) : "";
		const key = direction === "previous" ? "p" : "n";
		Quickshell.execDetached(["/usr/bin/bash", "-c", `
			target="$1"
			restore="$2"
			key="$3"
			dispatch="$4"
			command -v niri >/dev/null 2>&1 || exit 0
			[ -x "$dispatch" ] || command -v wtype >/dev/null 2>&1 || exit 0
			niri msg action focus-window --id "$target" >/dev/null 2>&1 || exit 0
			sleep 0.08
			if [ -x "$dispatch" ]; then
				"$dispatch" input-key -M shift -k "$key" >/dev/null 2>&1 || true
			else
				wtype -M shift -k "$key" >/dev/null 2>&1 || true
			fi
			sleep 0.05
			if [ -n "$restore" ] && [ "$restore" != "$target" ]; then
				niri msg action focus-window --id "$restore" >/dev/null 2>&1 || true
			fi
		`, "_", String(win.id), restoreId, key, Quickshell.shellPath("scripts/native-dispatch")]);
	}

	function canGoPreviousForPlayer(player): bool {
		return (player?.canGoPrevious ?? false) || root._canUseBrowserNavigationFallback(player);
	}

	function canGoNextForPlayer(player): bool {
		return (player?.canGoNext ?? false) || root._canUseBrowserNavigationFallback(player);
	}

	function _showUserMediaAction(action: string): void {
		if (Config.options?.osd?.mediaEnabled ?? true)
			GlobalStates.showMediaAction(action);
	}

	function previousForPlayer(player, showFeedback = true): bool {
		let accepted = false;
		if (player?.canGoPrevious ?? false) {
			player.previous();
			accepted = true;
		} else if (root._canUseBrowserNavigationFallback(player)) {
			root._navigateBrowserYoutube(player, "previous");
			accepted = true;
		}
		if (accepted && showFeedback)
			root._showUserMediaAction("previous");
		return accepted;
	}

	function nextForPlayer(player, showFeedback = true): bool {
		let accepted = false;
		if (player?.canGoNext ?? false) {
			player.next();
			accepted = true;
		} else if (root._canUseBrowserNavigationFallback(player)) {
			root._navigateBrowserYoutube(player, "next");
			accepted = true;
		}
		if (accepted && showFeedback)
			root._showUserMediaAction("next");
		return accepted;
	}
	
	// Filter duplicate players
	function _filterDuplicates(playerList) {
		if (!playerList || playerList.length === 0) return [];
		
		let filtered = [];
		let used = new Set();
		
		const allPlayers = playerList.filter(player => player);
		for (let i = 0; i < allPlayers.length; i++) {
			if (used.has(i)) continue;
			const p1 = allPlayers[i];
			if (!p1) continue;
			let group = [i];
			
			for (let j = i + 1; j < allPlayers.length; j++) {
				if (used.has(j)) continue;
				const p2 = allPlayers[j];
				if (!p2) continue;
				
				// Title similarity check (require exact normalized match or long >= 8 char inclusion)
				const t1 = root._normTitle(p1.trackTitle);
				const t2 = root._normTitle(p2.trackTitle);
				const titleMatch = t1.length > 0 && t2.length > 0 && (
					t1 === t2
					|| (Math.min(t1.length, t2.length) >= 8 && (t1.includes(t2) || t2.includes(t1)))
				);

				// Position/length similarity (avoid collapsing two unrelated paused players at 0:00)
				const posMatch = p1.length > 0 && p2.length > 0 &&
					p1.position > 1 && p2.position > 1 &&
					Math.abs(p1.position - p2.position) <= 3 &&
					Math.abs(p1.length - p2.length) <= 3;

				// Same source URL (e.g. a browser's native MPRIS player and
				// plasma-browser-integration both registering the same Twitch/
				// live-TV tab under different titles and no shared duration).
				const url1 = p1.metadata?.["xesam:url"] ?? "";
				const url2 = p2.metadata?.["xesam:url"] ?? "";
				const urlMatch = url1.length > 0 && url1 === url2;

				if (titleMatch || posMatch || urlMatch) {
					group.push(j);
				}
			}
			
			// Choose playing player with art, then any playing player, then player with art, else first
			const hasArt = idx => root.effectiveArtUrl(allPlayers[idx]).length > 0 || (allPlayers[idx].trackArtUrl?.length ?? 0) > 0;
			let chosenIdx = group.find(idx => allPlayers[idx].isPlaying && hasArt(idx));
			if (chosenIdx === undefined) chosenIdx = group.find(idx => allPlayers[idx].isPlaying);
			if (chosenIdx === undefined) chosenIdx = group.find(idx => hasArt(idx));
			if (chosenIdx === undefined) chosenIdx = group[0];
			filtered.push(allPlayers[chosenIdx]);
			group.forEach(idx => used.add(idx));
		}

		return filtered;
	}

	Instantiator {
		model: Mpris.players;

		Connections {
			required property MprisPlayer modelData;
			target: modelData ?? null;
			ignoreUnknownSignals: true;

			Component.onCompleted: {
				root._ensureBrowserCapabilities(modelData)
				root._rememberPlayerLength(modelData)
				root._syncBrowserPlayerPositionAndLength(modelData)
				// Only track if it's a real player
				if (!root._manualPlayerSelection && isRealPlayer(modelData) && (root.trackedPlayer == null || modelData.isPlaying)) {
					root.trackedPlayer = modelData;
				}
				// Rebuild player list when new player is added
				root._updateMpvCache();
				root._rebuildPlayerList();
			}
			Component.onDestruction: {
				if (root.trackedPlayer === modelData) {
					root.trackedPlayer = null;
					root._manualPlayerSelection = false;
				}
				if (!root._manualPlayerSelection && (root.trackedPlayer == null || !root.trackedPlayer.isPlaying)) {
					for (const player of Mpris.players.values) {
						if (player.isPlaying) {
							root.trackedPlayer = player;
							break;
						}
					}
					if (root.trackedPlayer == null && Mpris.players.values.length != 0) {
						root.trackedPlayer = Mpris.players.values[0];
					}
				}
				// Rebuild player list when player is removed (deferred to avoid accessing destroyed object)
				Qt.callLater(() => {
					root._updateMpvCache();
					root._rebuildPlayerList();
				});
			}

			function onPlaybackStateChanged() {
				// Increment version to force activePlayer re-evaluation
				root._playbackStateVersion++;
				_streamMetadataRefresh.restart();
				root._syncBrowserPlayerPositionAndLength(modelData);
				// Update tracked player if this one started playing
				if (!root._manualPlayerSelection && modelData.isPlaying && root.trackedPlayer !== modelData && isRealPlayer(modelData)) {
					root.trackedPlayer = modelData;
				}
				// Rebuild on playback state change (affects filtering)
				root._rebuildPlayerList();
			}
			
			// Rebuild when track title changes (affects isRealPlayer filter)
			function onTrackTitleChanged() {
				root._markPlayerTrackTransition(modelData);
				root._syncBrowserPlayerPositionAndLength(modelData);
				root._rebuildPlayerList();
			}

			function onTrackArtUrlChanged() {
				root._rebuildPlayerList();
			}

			function onMetadataChanged() {
				root._markPlayerTrackTransition(modelData);
				root._syncBrowserPlayerPositionAndLength(modelData);
			}

			function onLengthChanged() {
				const validLen = StringUtils.validMediaDuration(modelData?.length);
				if (validLen > 0 && !root._isPlayerTransitionLengthStale(modelData, validLen))
					root._clearPlayerTransitionState(modelData);
				else
					root._playerMetaVersion++;
				root._rememberPlayerLength(modelData);
			}

			function onLengthSupportedChanged() {
				const validLen = StringUtils.validMediaDuration(modelData?.length);
				if (validLen > 0 && !root._isPlayerTransitionLengthStale(modelData, validLen))
					root._clearPlayerTransitionState(modelData);
				else
					root._playerMetaVersion++;
				root._rememberPlayerLength(modelData);
				if (!(modelData.lengthSupported ?? false))
					root._syncBrowserPlayerPositionAndLength(modelData);
			}
		}
	}

	Connections {
		target: activePlayer

		function onPostTrackChanged() {
			root.updateTrack();
		}

		function onTrackTitleChanged() {
			root.updateTrack();
			_streamMetadataRefresh.restart();
		}

		function onTrackArtistChanged() {
			root.updateTrack();
		}

		function onTrackAlbumChanged() {
			root.updateTrack();
		}

		function onTrackArtUrlChanged() {
			if ((root.activePlayer?.uniqueId ?? 0) === (root.activeTrack?.uniqueId ?? 0)
				&& root.effectiveArtUrl(root.activePlayer) !== (root.activeTrack?.artUrl ?? "")) {
				const r = root.__reverse;
				root.updateTrack();
				root.__reverse = r;
			}
		}
	}

	Connections {
		target: LocalMusic
		function onCurrentArtChanged() {
			if (root.activePlayer === root.mpdPlayer
				&& root.effectiveArtUrl(root.activePlayer) !== (root.activeTrack?.artUrl ?? "")) {
				const r = root.__reverse;
				root.updateTrack();
				root.__reverse = r;
			}
		}
	}

	onActivePlayerChanged: this.updateTrack();

	function updateTrack() {
		this.activeTrack = {
			uniqueId: this.activePlayer?.uniqueId ?? 0,
			artUrl: root.effectiveArtUrl(this.activePlayer),
			title: this.activePlayer?.trackTitle || Translation.tr("Unknown Title"),
			artist: this.activePlayer?.trackArtist || Translation.tr("Unknown Artist"),
			album: this.activePlayer?.trackAlbum || Translation.tr("Unknown Album"),
		};

		this.trackChanged(__reverse);
		this.__reverse = false;
	}

	property bool isPlaying: this.activePlayer && this.activePlayer.isPlaying;
	readonly property bool anyAudioPlaying: Boolean(this.playingPlayer?.isPlaying) || Boolean(this.isPlaying) || Boolean(Audio.hasActivePlayback);
	property bool canTogglePlaying: this.activePlayer?.canTogglePlaying ?? false;
	function togglePlaying(): void {
		if (this.canTogglePlaying) {
			this.activePlayer.togglePlaying();
		}
	}

	property bool canGoPrevious: root.canGoPreviousForPlayer(this.activePlayer);
	function previous(): bool {
		let accepted = false;
		if (root.canGoPreviousForPlayer(this.activePlayer)) {
			this.__reverse = true;
			accepted = root.previousForPlayer(this.activePlayer, false);
		}
		if (accepted)
			root._showUserMediaAction("previous");
		return accepted;
	}

	property bool canGoNext: root.canGoNextForPlayer(this.activePlayer);
	function next(): bool {
		let accepted = false;
		if (root.canGoNextForPlayer(this.activePlayer)) {
			this.__reverse = false;
			accepted = root.nextForPlayer(this.activePlayer, false);
		}
		if (accepted)
			root._showUserMediaAction("next");
		return accepted;
	}

	function _volumeKey(value): string {
		return String(value ?? "").toLowerCase().replace(/[^a-z0-9]+/g, "");
	}

	function _volumeTokens(value): var {
		return String(value ?? "").toLowerCase().split(/[^a-z0-9]+/g)
			.filter(token => token.length >= 3);
	}

	// Returns {identity, total}. `identity` is the real name/title overlap
	// between player and PipeWire stream node; `total` adds a running/idle
	// state bonus used only as a tiebreaker among identity-matched candidates.
	// The state bonus MUST NOT contribute to the match threshold on its own:
	// otherwise every running stream matches the only running MPRIS player
	// (e.g. a browser tab) and the mixer labels every app with that player's
	// desktop entry name.
	function _streamMatchScore(player: MprisPlayer, node): var {
		if (!player || !node) return {identity: 0, total: 0};
		const props = node.properties ?? {};
		const meta = root._streamMetadataById[Number(node.id ?? 0)] ?? {};
		const mediaName = String(meta.mediaName ?? props["media.name"] ?? "");
		const title = String(player.trackTitle ?? "");
		const titleKey = root._volumeKey(title);
		const mediaKey = root._volumeKey(mediaName);
		let identity = 0;
		if (titleKey.length >= 4 && mediaKey.length >= 4) {
			if (titleKey === mediaKey) identity += 120;
			else if (titleKey.includes(mediaKey) || mediaKey.includes(titleKey)) identity += 80;
		}

		const playerValues = [
			player.identity,
			player.desktopEntry,
			String(player.dbusName ?? "").replace(/^org\.mpris\.MediaPlayer2\./, "")
		];
		const nodeValues = [
			meta.appName,
			meta.appId,
			meta.binary,
			meta.nodeName,
			node.name,
			node.description,
			node.nickname,
			props["application.name"],
			props["application.id"],
			props["application.process.binary"],
			props["node.name"]
		];
		for (const pv of playerValues) {
			const pk = root._volumeKey(pv);
			if (!pk) continue;
			const pt = root._volumeTokens(pv);
			let candidateScore = 0;
			for (const nv of nodeValues) {
				const nk = root._volumeKey(nv);
				if (!nk) continue;
				if (pk === nk) candidateScore = Math.max(candidateScore, 60);
				else if (pk.length >= 4 && nk.length >= 4 && (pk.includes(nk) || nk.includes(pk)))
					candidateScore = Math.max(candidateScore, 45);
				const nt = root._volumeTokens(nv);
				let overlap = 0;
				for (const token of pt) if (nt.includes(token)) overlap++;
				if (overlap > 0) candidateScore = Math.max(candidateScore, overlap * 12);
			}
			identity += candidateScore;
		}
		const stateBonus = meta.state === "running" ? 20 : (meta.state === "idle" ? -20 : 0);
		return {identity: identity, total: identity + stateBonus};
	}

	function _streamIsBound(node): bool {
		return !!(node && node.ready !== false && node.audio);
	}

	function streamNodeForPlayer(player: MprisPlayer): var {
		if (!player) return null;
		let best = null;
		let bestTotal = 0;
		for (const node of Audio.outputAppNodes ?? []) {
			if (!root._streamIsBound(node)) continue;
			const s = root._streamMatchScore(player, node);
			if (s.identity < 12) continue;
			if (best === null || s.total > bestTotal
					|| (s.total === bestTotal && root._streamIsMoreAudible(node, best))) {
				if (s.total > bestTotal) bestTotal = s.total;
				best = node;
			}
		}
		return best;
	}

	function _streamIsMoreAudible(candidate, current): bool {
		const cBound = root._streamIsBound(candidate);
		const curBound = root._streamIsBound(current);
		if (cBound !== curBound)
			return cBound;
		const cMeta = root._streamMetadataById[Number(candidate?.id ?? 0)] ?? {};
		const curMeta = root._streamMetadataById[Number(current?.id ?? 0)] ?? {};
		const cRunning = cMeta.state === "running";
		const curRunning = curMeta.state === "running";
		if (cRunning !== curRunning)
			return cRunning;
		const candidateVolume = Number(candidate?.audio?.volume ?? 0);
		const currentVolume = Number(current?.audio?.volume ?? 0);
		if (Math.abs(candidateVolume - currentVolume) > 0.01)
			return candidateVolume > currentVolume;
		return Boolean(current?.audio?.muted) && !Boolean(candidate?.audio?.muted);
	}

	function _streamAppKey(node): string {
		const props = node?.properties ?? {};
		const meta = root._streamMetadataById[Number(node?.id ?? 0)] ?? {};
		const key = root._volumeKey(meta.binary || props["application.process.binary"]
			|| meta.appId || props["application.id"]
			|| meta.appName || props["application.name"]
			|| node?.name || "");
		return key.length > 0 ? key : String(node?.id ?? "");
	}

	function streamIsActive(node): bool {
		if (!root._streamIsBound(node)) return false;
		const meta = root._streamMetadataById[Number(node?.id ?? 0)];
		return !meta || meta.state === "running";
	}

	function _streamIsPreferredMixerRep(candidate, current): bool {
		const cBound = root._streamIsBound(candidate);
		const curBound = root._streamIsBound(current);
		if (cBound !== curBound)
			return cBound;
		const cMeta = root._streamMetadataById[Number(candidate?.id ?? 0)] ?? {};
		const curMeta = root._streamMetadataById[Number(current?.id ?? 0)] ?? {};
		const cRunning = cMeta.state === "running";
		const curRunning = curMeta.state === "running";
		if (cRunning !== curRunning)
			return cRunning;
		// Keep representative choice invariant to volume/mute edits so dragging
		// a multi-stream app slider downward or muting never swaps delegates mid-drag.
		const cId = Number(candidate?.id ?? 0);
		const curId = Number(current?.id ?? 0);
		return cId > 0 && curId > 0 && cId < curId;
	}

	function streamNodesForApp(node): var {
		if (!node) return [];
		const targetKey = root._streamAppKey(node);
		const siblings = (Audio.outputAppNodes ?? []).filter(candidate =>
			root._streamIsBound(candidate) && root._streamAppKey(candidate) === targetKey
		);
		if (siblings.length > 0) {
			if (root._streamIsBound(node) && !siblings.includes(node))
				siblings.unshift(node);
			return siblings;
		}
		return root._streamIsBound(node) ? [node] : [];
	}

	function setAppStreamVolume(node, value: real): void {
		if (!node) return;
		const clamped = Math.max(0, Math.min(1.5, Number(value)));
		if (!Number.isFinite(clamped)) return;
		const targets = root.streamNodesForApp(node);
		for (let i = 0; i < targets.length; i++) {
			const target = targets[i];
			if (target?.audio)
				target.audio.volume = clamped;
		}
	}

	function setAppStreamMuted(node, muted: bool): void {
		if (!node) return;
		const nextMuted = Boolean(muted);
		const targets = root.streamNodesForApp(node);
		for (let i = 0; i < targets.length; i++) {
			const target = targets[i];
			if (target?.audio)
				target.audio.muted = nextMuted;
		}
	}

	readonly property var mixerAppNodes: {
		const nodes = (Audio.outputAppNodes ?? []).filter(node => root._streamIsBound(node));
		const byKey = ({});
		const order = [];
		for (const node of nodes) {
			const key = root._streamAppKey(node);
			if (!byKey[key]) {
				byKey[key] = node;
				order.push(key);
			} else if (root._streamIsPreferredMixerRep(node, byKey[key])) {
				byKey[key] = node;
			}
		}
		return order.map(key => byKey[key]);
	}

	function playerForStreamNode(node): MprisPlayer {
		if (!node) return null;
		let best = null;
		let bestTotal = 0;
		for (const player of root.displayPlayers ?? []) {
			const s = root._streamMatchScore(player, node);
			if (s.identity >= 12 && (best === null || s.total > bestTotal)) {
				bestTotal = s.total;
				best = player;
			}
		}
		return best;
	}

	function _serviceNameFromUrl(value): string {
		const match = String(value ?? "").trim().match(/^[a-z][a-z0-9+.-]*:\/\/([^\/:?#]+)/i);
		if (!match?.[1]) return "";
		const labels = match[1].toLowerCase().replace(/^www\./, "").split(".").filter(Boolean);
		if (labels.length < 2) return "";
		let stem = labels[labels.length - 2];
		if (["co", "com", "net", "org"].includes(stem) && labels.length >= 3)
			stem = labels[labels.length - 3];
		return stem.split(/[-_]+/).filter(Boolean)
			.map(part => part.charAt(0).toUpperCase() + part.slice(1)).join(" ");
	}

	function _cleanDisplayName(value): string {
		return String(value ?? "").replace(/\s+/g, " ").trim()
			.replace(/\s+\((?:v?\d)[^)]*\)\s*$/i, "");
	}

	function _genericBrowserName(value): bool {
		const key = root._volumeKey(value);
		return ["chromium", "googlechrome", "chrome", "firefox", "zen", "brave", "vivaldi", "opera", "librewolf", "floorp", "waterfox"].includes(key);
	}

	property var _desktopEntryHintCache: ({})

	function _desktopEntryForHint(value): var {
		const hint = root._cleanDisplayName(value);
		if (!hint.length) return null;
		const entries = DesktopEntries.applications.values ?? [];
		const cacheKey = `${entries.length}:${hint}`;
		const cached = root._desktopEntryHintCache[cacheKey];
		if (cached !== undefined)
			return cached;
		const direct = AppSearch.lookupDesktopEntry(hint);
		if (direct) {
			root._desktopEntryHintCache[cacheKey] = direct;
			return direct;
		}
		const hintKey = root._volumeKey(hint);
		const hintTokens = root._volumeTokens(hint);
		let best = null;
		let bestScore = 0;
		for (const entry of entries) {
			if (!entry || entry.noDisplay) continue;
			const command = Array.from(entry.command ?? []);
			const values = [entry.id, entry.name, entry.genericName, entry.startupClass, command.length > 0 ? command[0] : ""];
			let score = 0;
			for (const candidate of values) {
				const candidateKey = root._volumeKey(candidate);
				if (!candidateKey) continue;
				if (candidateKey === hintKey) score = Math.max(score, 100);
				else if (hintKey.length >= 5 && candidateKey.length >= 5
						&& (hintKey.includes(candidateKey) || candidateKey.includes(hintKey)))
					score = Math.max(score, 60);
				const candidateTokens = root._volumeTokens(candidate);
				let overlap = 0;
				for (const token of hintTokens) {
					if (candidateTokens.includes(token)
							|| candidateTokens.some(other => token.length >= 4 && other.length >= 4
								&& (token.includes(other) || other.includes(token))))
						overlap++;
				}
				score = Math.max(score, overlap * 18);
			}
			if (score > bestScore) {
				bestScore = score;
				best = entry;
			}
		}
		const resolved = bestScore >= 36 ? best : null;
		root._desktopEntryHintCache[cacheKey] = resolved;
		return resolved;
	}

	function playerDisplayName(player): string {
		if (!player) return "";
		if (root._isBrowserPlayer(player)) {
			const service = root._serviceNameFromUrl(player.metadata?.["xesam:url"] ?? "");
			if (service.length > 0) return service;
		}
		const entryId = String(player.desktopEntry ?? "").trim();
		const entry = entryId.length > 0 ? root._desktopEntryForHint(entryId) : null;
		if (entry?.name) return root._cleanDisplayName(entry.name);
		const identity = root._cleanDisplayName(player.identity);
		if (identity.length > 0) {
			const identityEntry = root._desktopEntryForHint(identity);
			if (identityEntry?.name) return root._cleanDisplayName(identityEntry.name);
			return identity;
		}
		const tail = String(player.dbusName ?? "").replace(/^org\.mpris\.MediaPlayer2\./, "").split(".").pop() ?? "";
		return tail.length > 0 ? tail.charAt(0).toUpperCase() + tail.slice(1) : "";
	}

	function streamDesktopEntry(node): var {
		if (!node) return null;
		const props = node.properties ?? {};
		const binary = root._cleanDisplayName(props["application.process.binary"]);
		if (binary.length > 0 && !root._genericBrowserName(binary)) {
			const binaryEntry = root._desktopEntryForHint(binary);
			if (binaryEntry) return binaryEntry;
		}
		const player = root.playerForStreamNode(node);
		if (player) {
			const playerHints = [player.desktopEntry, player.identity];
			for (const hint of playerHints) {
				const entry = root._desktopEntryForHint(hint);
				if (entry) return entry;
			}
		}
		const ids = [props["application.id"], binary, props["application.name"]];
		for (const id of ids) {
			const entry = root._desktopEntryForHint(id);
			if (entry) return entry;
		}
		return null;
	}

	function streamDisplayName(node): string {
		if (!node) return "";
		const entry = root.streamDesktopEntry(node);
		if (entry?.name) return root._cleanDisplayName(entry.name);
		const player = root.playerForStreamNode(node);
		if (player) {
			const playerName = root.playerDisplayName(player);
			if (playerName.length > 0 && !root._genericBrowserName(playerName)) return playerName;
		}
		const props = node.properties ?? {};
		return root._cleanDisplayName(props["application.name"] || node.description || node.name || Translation.tr("Unknown"));
	}

	function streamIconName(node): string {
		const entry = root.streamDesktopEntry(node);
		if (entry?.icon) return String(entry.icon);
		const props = node?.properties ?? {};
		const hints = [props["application.icon-name"], props["application.id"], props["application.process.binary"], props["node.name"]];
		for (const hint of hints) {
			const icon = AppSearch.guessIcon(String(hint ?? ""));
			if (AppSearch.iconExists(icon)) return icon;
		}
		return "application-x-executable";
	}

	function compactStreamDisplayName(node, maxChars: int): string {
		const value = root.streamDisplayName(node);
		const limit = Math.max(8, maxChars);
		return value.length > limit ? value.slice(0, limit - 1).replace(/\s+$/, "") + "…" : value;
	}

	readonly property var activePlayerStreamNode: root.streamNodeForPlayer(root.activePlayer)
	readonly property real volume: {
		const node = root.activePlayerStreamNode;
		if (root._streamIsBound(node)) {
			const nodeVolume = node.audio.volume;
			if (nodeVolume !== undefined && nodeVolume !== null)
				return Math.max(0, Math.min(1, nodeVolume));
		}
		if (root.activePlayer && root.activePlayer.volumeSupported && root.activePlayer.canControl)
			return Math.max(0, Math.min(1, root.activePlayer.volume));
		return 0;
	}
	readonly property bool canChangeVolume: root._streamIsBound(root.activePlayerStreamNode)
		|| !!(root.activePlayer && root.activePlayer.volumeSupported && root.activePlayer.canControl);

	function getVolume(): real {
		return root.volume;
	}

	function setVolume(vol: real): void {
		const clamped = Math.max(0, Math.min(1, vol));
		const node = root.activePlayerStreamNode;
		if (root._streamIsBound(node)) {
			node.audio.volume = clamped;
			const nodeId = Number(node.id ?? 0);
			if (Number.isFinite(nodeId) && nodeId > 0)
				Quickshell.execDetached(["wpctl", "set-volume", String(nodeId), String(clamped)]);
			return;
		}
		_streamMetadataRefresh.restart();
		if (root.activePlayer && root.activePlayer.volumeSupported && root.activePlayer.canControl)
			root.activePlayer.volume = clamped;
	}

	property var _softwareLoopStates: ({})
	property var _softwareLoopLastPositions: ({})

	function _isMpdOptionTarget(player): bool {
		return !!(player && player === root.mpdPlayer && LocalMusic.available);
	}

	function _playerTrackKey(player): string {
		return String(player?.dbusName || player?.identity || player?.uniqueId || "");
	}

	function _softwareLoopSupported(player): bool {
		return !!(player && !player.loopSupported && (player.canControl || player.canSeek || player.canTogglePlaying));
	}

	function loopSupportedForPlayer(player): bool {
		if (root._isMpdOptionTarget(player)) return true;
		if (player && player.loopSupported && player.canControl) return true;
		return root._softwareLoopSupported(player);
	}
	function loopStateForPlayer(player): var {
		if (root._isMpdOptionTarget(player)) {
			if (LocalMusic.repeatMode === 1) return MprisLoopState.Track;
			if (LocalMusic.repeatMode === 2) return MprisLoopState.Playlist;
			return MprisLoopState.None;
		}
		if (player && player.loopSupported) {
			return player?.loopState ?? MprisLoopState.None;
		}
		if (root._softwareLoopSupported(player)) {
			const key = root._playerTrackKey(player);
			return root._softwareLoopStates?.[key] ?? MprisLoopState.None;
		}
		return player?.loopState ?? MprisLoopState.None;
	}
	function setLoopStateForPlayer(player, loopState: var): bool {
		if (root._isMpdOptionTarget(player)) {
			const requested = Number(loopState);
			LocalMusic.setRepeatMode(
				requested === Number(MprisLoopState.Track) ? 1
					: (requested === Number(MprisLoopState.Playlist) ? 2 : 0)
			);
			return true;
		}
		if (!root.loopSupportedForPlayer(player)) return false;
		if (player && player.loopSupported && player.canControl) {
			player.loopState = loopState;
			return true;
		}
		if (root._softwareLoopSupported(player)) {
			const key = root._playerTrackKey(player);
			if (!key) return false;
			const next = Object.assign({}, root._softwareLoopStates);
			if (Number(loopState) === Number(MprisLoopState.None))
				delete next[key];
			else
				next[key] = loopState;
			root._softwareLoopStates = next;
			return true;
		}
		return false;
	}
	function loopActiveForPlayer(player): bool {
		return Number(root.loopStateForPlayer(player)) !== Number(MprisLoopState.None);
	}
	function loopTrackForPlayer(player): bool {
		return Number(root.loopStateForPlayer(player)) === Number(MprisLoopState.Track);
	}
	function cycleLoopForPlayer(player): bool {
		const current = Number(root.loopStateForPlayer(player));
		let next = MprisLoopState.None;
		if (current === Number(MprisLoopState.None))
			next = MprisLoopState.Track;
		else if (current === Number(MprisLoopState.Track))
			next = MprisLoopState.Playlist;
		return root.setLoopStateForPlayer(player, next);
	}

	Timer {
		id: _softwareLoopWatchTimer
		interval: 450
		repeat: true
		running: Object.keys(root._softwareLoopStates ?? {}).length > 0
		onTriggered: {
			const states = root._softwareLoopStates ?? {};
			const lastPositions = Object.assign({}, root._softwareLoopLastPositions ?? {});
			for (const player of root.players) {
				const key = root._playerTrackKey(player);
				const mode = states[key];
				if (!key || mode === undefined || Number(mode) === Number(MprisLoopState.None))
					continue;
				const length = Number(root.effectiveLengthForPlayer(player) ?? 0);
				const pos = Number(player?.position ?? 0);
				const prevPos = Number(lastPositions[key] ?? 0);
				if (Number.isFinite(pos) && pos > 0)
					lastPositions[key] = pos;
				if (!Number.isFinite(length) || length <= 2)
					continue;
				const nearEnd = Number.isFinite(pos) && pos >= length - 1.25;
				const endedAtTail = !(player?.isPlaying ?? false) && prevPos >= length - 2.5;
				if (nearEnd || endedAtTail) {
					lastPositions[key] = 0;
					if (Number(mode) === Number(MprisLoopState.Playlist)
							&& !nearEnd && (player?.canGoNext ?? false)) {
						player.next();
					} else {
						if (player?.canSeek ?? true)
							player.position = 0;
						if (!(player?.isPlaying ?? false) && (player?.canPlay ?? false))
							player.play();
					}
				}
			}
			root._softwareLoopLastPositions = lastPositions;
		}
	}

	function shuffleSupportedForPlayer(player): bool {
		if (root._isMpdOptionTarget(player)) return true;
		return !!(player && player.shuffleSupported && player.canControl);
	}
	function shuffleForPlayer(player): bool {
		if (root._isMpdOptionTarget(player)) return LocalMusic.shuffleMode;
		return player?.shuffle ?? false;
	}
	function setShuffleForPlayer(player, shuffle: bool): bool {
		if (root._isMpdOptionTarget(player)) {
			if (LocalMusic.shuffleMode !== shuffle)
				LocalMusic.toggleShuffle();
			return true;
		}
		if (!root.shuffleSupportedForPlayer(player)) return false;
		player.shuffle = shuffle;
		return true;
	}
	function toggleShuffleForPlayer(player): bool {
		return root.setShuffleForPlayer(player, !root.shuffleForPlayer(player));
	}

	property bool loopSupported: root.loopSupportedForPlayer(root.activePlayer);
	property var loopState: root.loopStateForPlayer(root.activePlayer);
	property bool loopActive: root.loopActiveForPlayer(root.activePlayer);
	property bool loopTrack: root.loopTrackForPlayer(root.activePlayer);
	function setLoopState(loopState: var): void {
		root.setLoopStateForPlayer(root.activePlayer, loopState);
	}

	property bool shuffleSupported: root.shuffleSupportedForPlayer(root.activePlayer);
	property bool hasShuffle: root.shuffleForPlayer(root.activePlayer);
	function setShuffle(shuffle: bool): void {
		root.setShuffleForPlayer(root.activePlayer, shuffle);
	}

	function setActivePlayer(player: MprisPlayer): void {
		// Only allow players that survived filtering
		const filtered = (displayPlayers?.length ?? 0) > 0 ? displayPlayers : players;
		let targetPlayer = player;
		if (!targetPlayer || !filtered.includes(targetPlayer)) {
			targetPlayer = filtered[0] ?? null;
		}

		if (targetPlayer && this.activePlayer) {
			this.__reverse = filtered.indexOf(targetPlayer) < filtered.indexOf(this.activePlayer);
		} else {
			this.__reverse = false;
		}

		this.trackedPlayer = targetPlayer;
		this._manualPlayerSelection = targetPlayer !== null;
	}

	// Sanitize art URL to prevent invalid URLs from breaking image loading
	function sanitizeArtUrl(url): string {
		if (!url) return "";
		const urlStr = url.toString();
		// Filter out data URIs that are too large (can cause crashes)
		if (urlStr.startsWith("data:") && urlStr.length > 100000) return "";
		return urlStr;
	}

	// Streaming sites (Twitch, live TV, etc.) rarely publish mpris:artUrl —
	// fall back to the site's favicon, same fetch-and-cache service already
	// used for AI chat source chips (Favicon.qml).
	function faviconArtUrl(player): string {
		const trackUrl = player?.metadata?.["xesam:url"] ?? "";
		if (!trackUrl) return "";
		const domain = StringUtils.getDomain(trackUrl);
		if (!domain) return "";
		return `https://www.google.com/s2/favicons?domain=${domain}&sz=128`;
	}

	// Preferred art source for a player: real MPRIS art if present, else a
	// favicon fallback derived from the track's site URL.
	function effectiveArtUrl(player): string {
		const direct = player?.trackArtUrl ?? "";
		if (direct.length > 0) return direct;
		if (player && player === root.mpdPlayer && LocalMusic.available && LocalMusic.mprisMatchesCurrentTrack()) {
			const localArt = String(LocalMusic.currentArt ?? "").trim();
			if (localArt.length > 0) return localArt;
		}
		const videoId = root._extractYoutubeVideoId(
			player?.metadata?.["xesam:url"] ?? "");
		if (videoId.length > 0)
			return `https://i.ytimg.com/vi/${videoId}/hqdefault.jpg`;
		return root.faviconArtUrl(player);
	}

	IpcHandler {
		target: "mpris"

		function pauseAll(): void {
			for (const player of Mpris.players.values) {
				if (player.canPause) player.pause();
			}
		}

		function playPause(): void {
			const hadPlayer = Boolean(root.activePlayer)
			const wasPlaying = root.isPlaying
			root.togglePlaying();
			if (hadPlayer && (Config.options?.osd?.mediaEnabled ?? true)) {
				GlobalStates.showMediaAction(wasPlaying ? "pause" : "play");
			}
		}
		function previous(): void {
			root.previous();
		}
		function next(): void {
			root.next();
		}
	}
}
