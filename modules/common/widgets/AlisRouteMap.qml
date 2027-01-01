pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes
import Quickshell
import qs.services
import qs.modules.common
import qs.modules.common.functions

// Native QML Map Tile Grid + GLSL Auto-Theme Shader + GPU Vector Route/Markers.
// Zero QtWebEngine, zero pycairo. Two-tier interaction:
//   Tier 1 (interactive = false): scroll-safe static preview inside cards/sidebars.
//   Tier 2 (interactive = true): smooth pan/zoom, mode chips, alt routes, Google Maps launch.
Item {
    id: root
    objectName: "alisRouteMap"

    property string location: ""
    property string eventStartIso: ""
    property bool compact: false
    property bool interactive: false
    property bool showModeControls: !compact || interactive
    property bool showExpandButton: true
    property string travelMode: String(Config.options?.calendar?.map?.travelMode ?? "motorbike")
    property int selectedRouteIndex: 0
    property var externalRouteData: null
    property var _fetchedRouteData: null
    property bool loading: false
    property string _activeCacheKey: ""

    signal expandToggled(bool expanded)
    signal routeLoaded(var data)

    readonly property var routeData: root.externalRouteData ?? root._fetchedRouteData
    readonly property var routesList: Array.isArray(root.routeData?.routes) ? root.routeData.routes : []
    readonly property var activeRoute: {
        const list = root.routesList
        if (!list.length) return null
        const idx = Math.max(0, Math.min(list.length - 1, root.selectedRouteIndex))
        return list[idx]
    }
    readonly property bool hasOrigin: Boolean(root.routeData?.origin && Number.isFinite(Number(root.routeData.origin.lat)))
    readonly property bool hasDest: Boolean(root.routeData?.dest && Number.isFinite(Number(root.routeData.dest.lat)))
    readonly property string directionsUrl: String(root.routeData?.directionsUrl || (root.location.trim().length > 0
        ? ("https://www.google.com/maps/search/?api=1&query=" + encodeURIComponent(root.location.trim()))
        : ""))

    // Viewport Web Mercator state
    property real centerLat: 10.7769
    property real centerLon: 106.7009
    property int zoom: 14
    property bool _userPanned: false

    // Theme tokens
    readonly property color colSurfaceBase: Qt.color(Appearance.colors.colLayer1Base).valid
        ? Appearance.colors.colLayer1Base : Appearance.colors.colLayer0Base
    readonly property bool isDarkTheme: ColorUtils.relativeLuminance(root.colSurfaceBase) < 0.35
    readonly property real tonalDir: root.isDarkTheme ? 1 : -1
    readonly property color colTileLand: ColorUtils.tonalStep(root.colSurfaceBase, root.tonalDir * 0.015, 1.03)
    readonly property color colTileRoad: ColorUtils.tonalStep(root.colSurfaceBase, root.tonalDir * 0.105, 1.08)
    readonly property color colTileWater: ColorUtils.mix(
        Appearance.colors.colPrimary,
        ColorUtils.tonalStep(root.colSurfaceBase, root.isDarkTheme ? -0.055 : -0.075, 1.10),
        root.isDarkTheme ? 0.14 : 0.18
    )
    readonly property color colTileInk: Appearance.colors.colOnLayer1
    readonly property string tileStyle: root.isDarkTheme ? "dark" : "light"
    readonly property bool _shaderAllowed: (Config.options?.calendar?.map?.tileStyle ?? "auto") !== "original"
        && Quickshell.env("QT_QUICK_BACKEND") !== "software"
        && GraphicsInfo.api !== GraphicsInfo.Software

    // Reactive config signature so Settings edits refresh routes automatically
    readonly property string _mapSettingsSig: [
        String(Config.options?.calendar?.map?.originAddress ?? ""),
        String(Config.options?.calendar?.map?.originLat ?? 0),
        String(Config.options?.calendar?.map?.originLon ?? 0),
        String(Config.options?.calendar?.map?.provider ?? "osrm"),
        String(Config.options?.calendar?.map?.googleApiKey ?? "")
    ].join("|")
    on_MapSettingsSigChanged: {
        if (root.visible && root.externalRouteData === null && root.location.trim().length > 0)
            root.refreshRoute(false)
    }

    function openExternalUrl(url: string): void {
        const clean = String(url || "").trim()
        if (/^https?:\/\//i.test(clean))
            Qt.openUrlExternally(clean)
    }

    readonly property color colHudBg: ColorUtils.applyAlpha(
        ColorUtils.tonalStep(root.colSurfaceBase, root.tonalDir * 0.03, 1.04),
        0.92
    )
    readonly property color colPrimaryFg: ColorUtils.ensureReadable(
        Appearance.colors.colOnPrimary, Appearance.colors.colPrimary, 5.0
    )

    implicitHeight: root.compact ? 148 : (root.interactive ? 280 : 186)
    clip: true

    // ─── Web Mercator Math ────────────────────────────────────────────────
    function _clampLat(lat): real {
        return Math.max(-85.0511, Math.min(85.0511, Number(lat) || 0))
    }

    function latLonToWorldPx(lat, lon, z): var {
        const scale = 256.0 * Math.pow(2, z)
        const x = ((Number(lon) || 0) + 180.0) / 360.0 * scale
        const rad = root._clampLat(lat) * Math.PI / 180.0
        const y = (1.0 - Math.log(Math.tan(rad) + 1.0 / Math.cos(rad)) / Math.PI) / 2.0 * scale
        return { x: x, y: y }
    }

    function worldPxToLatLon(wx, wy, z): var {
        const scale = 256.0 * Math.pow(2, z)
        const lon = wx / scale * 360.0 - 180.0
        const n = Math.PI - 2.0 * Math.PI * wy / scale
        const lat = 180.0 / Math.PI * Math.atan(0.5 * (Math.exp(n) - Math.exp(-n)))
        return { lat: root._clampLat(lat), lon: Math.max(-180, Math.min(180, lon)) }
    }

    readonly property var _centerWorldPx: root.latLonToWorldPx(root.centerLat, root.centerLon, root.zoom)
    property int _readyTileCount: 0

    function _recountReadyTiles(): void {
        let ready = 0
        const total = tileRepeater.count
        for (let i = 0; i < total; ++i) {
            const it = tileRepeater.itemAt(i)
            if (it && it.status === Image.Ready)
                ready++
        }
        root._readyTileCount = ready
    }

    function latLonToScreen(lat, lon): point {
        const c = root._centerWorldPx
        const p = root.latLonToWorldPx(lat, lon, root.zoom)
        return Qt.point(mapStage.width * 0.5 + (p.x - c.x), mapStage.height * 0.5 + (p.y - c.y))
    }

    function projectPolyline(pts): var {
        if (!Array.isArray(pts) || pts.length < 2) return []
        const c = root._centerWorldPx
        const halfW = mapStage.width * 0.5
        const halfH = mapStage.height * 0.5
        const scale = 256.0 * Math.pow(2, root.zoom)
        const inv360 = scale / 360.0
        const degToRad = Math.PI / 180.0
        const halfScale = scale * 0.5
        const out = new Array(pts.length)
        for (let i = 0; i < pts.length; ++i) {
            const pt = pts[i]
            const lat = Math.max(-85.0511, Math.min(85.0511, Number(pt[0]) || 0))
            const lon = Number(pt[1]) || 0
            const rad = lat * degToRad
            const wx = (lon + 180.0) * inv360
            const wy = (1.0 - Math.log(Math.tan(rad) + 1.0 / Math.cos(rad)) / Math.PI) * halfScale
            out[i] = Qt.point(halfW + (wx - c.x), halfH + (wy - c.y))
        }
        return out
    }

    function fitRouteBounds(explicitData): void {
        root._userPanned = false
        const rd = explicitData !== undefined ? explicitData : (root.externalRouteData ?? root._fetchedRouteData)
        if (!rd || !rd.dest || !Number.isFinite(Number(rd.dest.lat)) || !Number.isFinite(Number(rd.dest.lon)))
            return
        const pts = []
        if (rd.origin && Number.isFinite(Number(rd.origin.lat)) && Number.isFinite(Number(rd.origin.lon)))
            pts.push([Number(rd.origin.lat), Number(rd.origin.lon)])
        pts.push([Number(rd.dest.lat), Number(rd.dest.lon)])
        const rList = Array.isArray(rd.routes) ? rd.routes : []
        for (let r = 0; r < rList.length; ++r) {
            const rp = rList[r]?.points
            if (Array.isArray(rp)) {
                for (let i = 0; i < rp.length; ++i)
                    pts.push(rp[i])
            }
        }
        const stageW = mapStage.width > 10 ? mapStage.width : Math.max(240, root.width)
        const stageH = mapStage.height > 10 ? mapStage.height : Math.max(140, root.implicitHeight)
        const topInset = (topHudRow.visible ? Math.max(32, topHudRow.height + 12) : 12) + 22
        const bottomInset = (bottomHudFlow.visible ? Math.max(34, bottomHudFlow.height + 12) : 14) + 12
        const availW = Math.max(80, stageW - 48)
        const availH = Math.max(44, stageH - topInset - bottomInset)
        const verticalShiftPx = (bottomInset - topInset) * 0.5

        if (pts.length <= 1) {
            const chosenZ = 15
            const p = root.latLonToWorldPx(Number(rd.dest.lat), Number(rd.dest.lon), chosenZ)
            const shifted = root.worldPxToLatLon(p.x, p.y + verticalShiftPx, chosenZ)
            root.zoom = chosenZ
            root.centerLat = shifted.lat
            root.centerLon = shifted.lon
            return
        }
        let minLat = 90, maxLat = -90, minLon = 180, maxLon = -180
        for (let i = 0; i < pts.length; ++i) {
            const la = Number(pts[i][0]), lo = Number(pts[i][1])
            if (!Number.isFinite(la) || !Number.isFinite(lo)) continue
            if (la < minLat) minLat = la
            if (la > maxLat) maxLat = la
            if (lo < minLon) minLon = lo
            if (lo > maxLon) maxLon = lo
        }
        let chosenZoom = 3
        for (let z = 16; z >= 3; --z) {
            const tl = root.latLonToWorldPx(maxLat, minLon, z)
            const br = root.latLonToWorldPx(minLat, maxLon, z)
            if (Math.abs(br.x - tl.x) <= availW && Math.abs(br.y - tl.y) <= availH) {
                chosenZoom = z
                break
            }
        }
        const tlFinal = root.latLonToWorldPx(maxLat, minLon, chosenZoom)
        const brFinal = root.latLonToWorldPx(minLat, maxLon, chosenZoom)
        const midX = (tlFinal.x + brFinal.x) * 0.5
        const midY = (tlFinal.y + brFinal.y) * 0.5 + verticalShiftPx
        const shiftedCenter = root.worldPxToLatLon(midX, midY, chosenZoom)
        root.zoom = chosenZoom
        root.centerLat = shiftedCenter.lat
        root.centerLon = shiftedCenter.lon
    }

    function zoomBy(delta: int): void {
        root.zoom = Math.max(3, Math.min(18, root.zoom + delta))
    }

    function panByPixels(dx: real, dy: real): void {
        const c = root.latLonToWorldPx(root.centerLat, root.centerLon, root.zoom)
        const next = root.worldPxToLatLon(c.x - dx, c.y - dy, root.zoom)
        root.centerLat = next.lat
        root.centerLon = next.lon
        root._userPanned = true
    }

    function formatDuration(sec): string {
        const s = Math.max(0, Math.round(Number(sec) || 0))
        if (s <= 0) return ""
        const mins = Math.max(1, Math.round(s / 60))
        if (mins < 60) return mins + " " + Translation.tr("min")
        const h = Math.floor(mins / 60)
        const m = mins % 60
        return m > 0 ? (h + "h " + m + "m") : (h + "h")
    }

    function formatDistance(meters): string {
        const m = Math.max(0, Number(meters) || 0)
        if (m <= 0) return ""
        if (m < 1000) return Math.round(m) + " m"
        return (m / 1000).toFixed(m >= 10000 ? 0 : 1) + " km"
    }

    function computeActiveLeaveBy(): string {
        if (!root.eventStartIso.length) return ""
        const route = root.activeRoute
        if (!route) return String(root.routeData?.leaveBy || "")
        const dur = Number(route.durationSec || 0)
        if (dur <= 0) return String(root.routeData?.leaveBy || "")
        const start = new Date(root.eventStartIso)
        if (!Number.isFinite(start.getTime())) return String(root.routeData?.leaveBy || "")
        const bufMin = Math.max(0, Number(Config.options?.calendar?.map?.leaveBufferMinutes ?? 10))
        const leave = new Date(start.getTime() - (dur + bufMin * 60) * 1000)
        return Qt.formatTime(leave, "HH:mm")
    }

    function refreshRoute(force = false): void {
        if (root.externalRouteData !== null) {
            root.loading = false
            root.selectedRouteIndex = 0
            root.fitRouteBounds()
            return
        }
        const clean = String(root.location || "").trim()
        if (!clean.length || !root.visible) {
            root._fetchedRouteData = null
            root.loading = false
            return
        }
        root.loading = true
        root._activeCacheKey = MapRouteService.requestRoute(clean, root.travelMode, root.eventStartIso, force)
    }

    onLocationChanged: root.refreshRoute(false)
    onTravelModeChanged: root.refreshRoute(false)
    onEventStartIsoChanged: root.refreshRoute(false)
    onVisibleChanged: if (root.visible && !root.routeData && root.location.trim().length > 0) root.refreshRoute(false)
    onExternalRouteDataChanged: {
        root.selectedRouteIndex = 0
        root.fitRouteBounds(root.externalRouteData)
        Qt.callLater(() => { if (typeof root !== "undefined" && root && root.hasDest) root.fitRouteBounds() })
    }
    Component.onCompleted: {
        if (root.externalRouteData !== null) {
            root.fitRouteBounds(root.externalRouteData)
            Qt.callLater(() => { if (typeof root !== "undefined" && root && root.hasDest) root.fitRouteBounds() })
        } else if (root.visible && root.location.trim().length > 0) {
            root.refreshRoute(false)
        }
        root._syncTileModel()
    }

    Connections {
        target: MapRouteService
        function onRouteUpdated(cacheKey, result): void {
            if (root.externalRouteData !== null) return
            if (cacheKey !== root._activeCacheKey) return
            root.loading = false
            root._fetchedRouteData = result
            root.selectedRouteIndex = 0
            root.fitRouteBounds(result)
            Qt.callLater(() => { if (typeof root !== "undefined" && root && root.hasDest) root.fitRouteBounds() })
            root.routeLoaded(result)
        }
        function onCacheCleared(): void {
            if (root.externalRouteData !== null) return
            root._fetchedRouteData = null
            if (root.visible && root.location.trim().length > 0)
                root.refreshRoute(true)
        }
    }

    // Persistent tile model so panning/zooming translates existing Image delegates
    // in place without destroying/recreating them on every mouse move pixel.
    ListModel {
        id: tileModel
    }

    // Compute visible tile descriptors for current viewport
    readonly property var visibleTiles: {
        void MapRouteService.tileRevision
        if (!root.hasDest || mapStage.width < 10 || mapStage.height < 10)
            return []
        const z = root.zoom
        const maxIdx = Math.pow(2, z) - 1
        const c = root.latLonToWorldPx(root.centerLat, root.centerLon, z)
        const left = c.x - mapStage.width * 0.5
        const top = c.y - mapStage.height * 0.5
        const right = c.x + mapStage.width * 0.5
        const bottom = c.y + mapStage.height * 0.5
        const minTx = Math.max(0, Math.floor(left / 256))
        const maxTx = Math.min(maxIdx, Math.floor(right / 256))
        const minTy = Math.max(0, Math.floor(top / 256))
        const maxTy = Math.min(maxIdx, Math.floor(bottom / 256))
        const list = []
        for (let ty = minTy; ty <= maxTy; ++ty) {
            for (let tx = minTx; tx <= maxTx; ++tx) {
                const key = z + "/" + tx + "/" + ty
                list.push({
                    key: key,
                    x: Math.round(tx * 256 - left),
                    y: Math.round(ty * 256 - top),
                    uri: MapRouteService.getTileUri(root.tileStyle, key)
                })
                if (list.length >= 36) break
            }
            if (list.length >= 36) break
        }
        return list
    }

    function _syncTileModel(): void {
        const tiles = root.visibleTiles
        const wanted = ({})
        for (let i = 0; i < tiles.length; ++i)
            wanted[tiles[i].key] = tiles[i]

        // Remove tiles no longer in viewport
        for (let i = tileModel.count - 1; i >= 0; --i) {
            const existingKey = tileModel.get(i).tileKey
            if (!wanted[existingKey])
                tileModel.remove(i)
        }

        // Index remaining entries for O(1) in-place updates
        const existingIdx = ({})
        for (let i = 0; i < tileModel.count; ++i)
            existingIdx[tileModel.get(i).tileKey] = i

        for (let i = 0; i < tiles.length; ++i) {
            const t = tiles[i]
            const idx = existingIdx[t.key]
            if (idx !== undefined) {
                const cur = tileModel.get(idx)
                if (cur.txPx !== t.x) tileModel.setProperty(idx, "txPx", t.x)
                if (cur.tyPx !== t.y) tileModel.setProperty(idx, "tyPx", t.y)
                if (cur.uri !== t.uri) tileModel.setProperty(idx, "uri", t.uri)
            } else {
                tileModel.append({ tileKey: t.key, txPx: t.x, tyPx: t.y, uri: t.uri })
            }
        }
    }

    Timer {
        id: tileFetchDebounce
        interval: 60
        repeat: false
        onTriggered: {
            if (!root.visible || !root.hasDest) return
            const missing = []
            const tiles = root.visibleTiles
            for (let i = 0; i < tiles.length; ++i) {
                if (!tiles[i].uri)
                    missing.push(tiles[i].key)
            }
            if (missing.length > 0)
                MapRouteService.ensureTiles(missing, root.tileStyle)
        }
    }

    onVisibleTilesChanged: {
        root._syncTileModel()
        if (root.visible && root.hasDest)
            tileFetchDebounce.restart()
    }

    Timer {
        id: resizeFitDebounce
        interval: 80
        repeat: false
        onTriggered: {
            if (!root._userPanned && root.hasDest && mapStage.width >= 80 && mapStage.height >= 60)
                root.fitRouteBounds()
        }
    }

    // Re-fit when container resizes unless user manually panned
    onWidthChanged: if (!root._userPanned && root.hasDest) resizeFitDebounce.restart()
    onHeightChanged: if (!root._userPanned && root.hasDest) resizeFitDebounce.restart()

    // ─── Visual Frame ─────────────────────────────────────────────────────
    Rectangle {
        id: mapStage
        anchors.fill: parent
        radius: Appearance.rounding.small
        color: root.colTileLand
        border.width: 1
        border.color: ColorUtils.applyAlpha(Appearance.colors.colOutlineVariant, 0.36)
        clip: true

        // Subtle themed fallback coordinate grid (visible only while tiles load or offline)
        Canvas {
            id: fallbackGrid
            anchors.fill: parent
            visible: root.hasDest && (tileRepeater.count === 0 || root._readyTileCount < tileRepeater.count)
            onPaint: {
                const ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)
                ctx.strokeStyle = Qt.alpha(root.colTileRoad, 0.55)
                ctx.lineWidth = 1
                const step = 32
                for (let x = step; x < width; x += step) {
                    ctx.beginPath(); ctx.moveTo(x, 0); ctx.lineTo(x, height); ctx.stroke()
                }
                for (let y = step; y < height; y += step) {
                    ctx.beginPath(); ctx.moveTo(0, y); ctx.lineTo(width, y); ctx.stroke()
                }
            }
            onWidthChanged: requestPaint()
            onHeightChanged: requestPaint()
        }

        // Layer 1: Cached HiDPI Raster Tile Grid + single-pass GLSL Auto-Theme Shader
        Item {
            id: tileGridLayer
            anchors.fill: parent
            visible: root.hasDest
            layer.enabled: root._shaderAllowed
            layer.effect: ShaderEffect {
                property color colLand: root.colTileLand
                property color colRoad: root.colTileRoad
                property color colWater: root.colTileWater
                property color colInk: root.colTileInk
                property color colAccent: Appearance.colors.colPrimary
                property real darkMode: root.isDarkTheme ? 1.0 : 0.0
                property real tintStrength: 0.92
                fragmentShader: Qt.resolvedUrl("AlisMapTileTheme.frag.qsb")
            }

            Repeater {
                id: tileRepeater
                model: tileModel
                onCountChanged: root._recountReadyTiles()
                delegate: Image {
                    required property string tileKey
                    required property real txPx
                    required property real tyPx
                    required property string uri
                    x: txPx
                    y: tyPx
                    width: 256
                    height: 256
                    asynchronous: true
                    cache: true
                    smooth: true
                    fillMode: Image.Stretch
                    source: uri
                    opacity: status === Image.Ready ? 1 : 0
                    onStatusChanged: root._recountReadyTiles()
                    Behavior on opacity {
                        enabled: Appearance.animationsEnabled
                        NumberAnimation { duration: 140 }
                    }
                }
            }
        }

        // Layer 2: GPU-accelerated QtQuick.Shapes Vector Polylines (Alt routes + Primary route)
        Shape {
            id: routeShapeLayer
            anchors.fill: parent
            visible: root.routesList.length > 0
            antialiasing: true

            // Alternative routes (subtle dimmed strokes)
            Repeater {
                model: root.routesList
                delegate: Shape {
                    id: altRouteItem
                    required property var modelData
                    required property int index
                    anchors.fill: parent
                    visible: index !== root.selectedRouteIndex
                    antialiasing: true

                    readonly property var projectedPath: {
                        void root._centerWorldPx
                        void mapStage.width; void mapStage.height
                        return root.projectPolyline(altRouteItem.modelData?.points)
                    }

                    ShapePath {
                        fillColor: "transparent"
                        strokeColor: ColorUtils.applyAlpha(Appearance.colors.colOnLayer1, 0.34)
                        strokeWidth: root.compact ? 3 : 3.5
                        capStyle: ShapePath.RoundCap
                        joinStyle: ShapePath.RoundJoin
                        strokeStyle: ShapePath.DashLine
                        dashPattern: [4, 4]
                        PathPolyline { path: altRouteItem.projectedPath }
                    }
                }
            }

            // Primary selected route: dark/light halo + crisp theme colPrimary stroke
            readonly property var primaryPath: {
                void root._centerWorldPx
                void mapStage.width; void mapStage.height
                return root.projectPolyline(root.activeRoute?.points)
            }

            ShapePath {
                fillColor: "transparent"
                strokeColor: ColorUtils.applyAlpha(root.colSurfaceBase, 0.85)
                strokeWidth: root.compact ? 6.5 : 7.5
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathPolyline { path: routeShapeLayer.primaryPath }
            }

            ShapePath {
                fillColor: "transparent"
                strokeColor: Appearance.colors.colPrimary
                strokeWidth: root.compact ? 3.5 : 4.2
                capStyle: ShapePath.RoundCap
                joinStyle: ShapePath.RoundJoin
                PathPolyline { path: routeShapeLayer.primaryPath }
            }
        }

        // Layer 3: Origin & Destination QML Markers
        Item {
            id: originPin
            objectName: "alisRouteMapOriginPin"
            visible: root.hasOrigin
            readonly property point pt: root.hasOrigin
                ? root.latLonToScreen(root.routeData.origin.lat, root.routeData.origin.lon)
                : Qt.point(-100, -100)
            x: pt.x - width * 0.5
            y: pt.y - height * 0.5
            width: 14
            height: 14
            z: 5

            Rectangle {
                anchors.fill: parent
                radius: 7
                color: Appearance.colors.colOnPrimary
                border.width: 3
                border.color: Appearance.colors.colPrimary
            }
        }

        Item {
            id: destPin
            objectName: "alisRouteMapDestPin"
            visible: root.hasDest
            readonly property point pt: root.hasDest
                ? root.latLonToScreen(root.routeData.dest.lat, root.routeData.dest.lon)
                : Qt.point(-100, -100)
            x: pt.x - width * 0.5
            y: pt.y - height
            width: 24
            height: 24
            z: 6

            Rectangle {
                anchors.centerIn: parent
                width: 22
                height: 22
                radius: 11
                color: Appearance.colors.colPrimary
                border.width: 2
                border.color: root.colSurfaceBase

                MaterialSymbol {
                    anchors.centerIn: parent
                    text: "location_on"
                    iconSize: 14
                    fill: 1
                    color: root.colPrimaryFg
                }
            }
        }

        // Tier 2 Interactive Pan & Wheel Zoom (disabled in Tier 1 so parent scroll never hijacks!)
        MouseArea {
            id: panArea
            objectName: "alisRouteMapPanArea"
            anchors.fill: parent
            z: 4
            enabled: root.interactive && root.hasDest
            acceptedButtons: Qt.LeftButton
            preventStealing: true
            cursorShape: pressed ? Qt.ClosedHandCursor : Qt.OpenHandCursor
            property real lastX: 0
            property real lastY: 0
            onPressed: mouse => { lastX = mouse.x; lastY = mouse.y }
            onPositionChanged: mouse => {
                if (!pressed) return
                const dx = mouse.x - lastX
                const dy = mouse.y - lastY
                lastX = mouse.x
                lastY = mouse.y
                root.panByPixels(dx, dy)
            }
            onWheel: wheel => {
                const dy = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.pixelDelta.y
                if (dy !== 0) {
                    root.zoomBy(dy > 0 ? 1 : -1)
                    wheel.accepted = true
                }
            }
        }

        // Tier 1 Click-to-Expand (strictly scroll-safe: no onWheel handler!)
        MouseArea {
            id: previewTapArea
            objectName: "alisRouteMapPreviewTap"
            anchors.fill: parent
            z: 3
            enabled: !root.interactive && root.showExpandButton && root.hasDest
            cursorShape: Qt.PointingHandCursor
            onClicked: {
                root.interactive = true
                root.expandToggled(true)
            }
        }

        // Top HUD: Mode chips (left) + Expand/Zoom/External Maps (right)
        RowLayout {
            id: topHudRow
            anchors { top: parent.top; left: parent.left; right: parent.right; margins: 6 }
            spacing: mapStage.width < 260 ? 2 : 4
            z: 10
            visible: root.hasDest

            // Travel mode switcher
            Rectangle {
                visible: root.showModeControls && root.hasOrigin && (!root.interactive || mapStage.width >= 244)
                implicitHeight: 26
                implicitWidth: modeRow.implicitWidth + 6
                radius: 13
                color: root.colHudBg
                border.width: 1
                border.color: ColorUtils.applyAlpha(Appearance.colors.colOutlineVariant, 0.32)

                Row {
                    id: modeRow
                    anchors.centerIn: parent
                    spacing: 2

                    Repeater {
                        model: [
                            { id: "motorbike", icon: "two_wheeler", tip: Translation.tr("Motorbike") },
                            { id: "car", icon: "directions_car", tip: Translation.tr("Car") },
                            { id: "walk", icon: "directions_walk", tip: Translation.tr("Walk") }
                        ]
                        delegate: RippleButton {
                            id: modeChip
                            required property var modelData
                            objectName: "alisRouteMapMode_" + modelData.id
                            implicitWidth: 24
                            implicitHeight: 22
                            buttonRadius: 11
                            toggled: root.travelMode === modelData.id
                            colBackground: "transparent"
                            colBackgroundHover: Appearance.colors.colLayer2Hover
                            colBackgroundToggled: Appearance.colors.colPrimaryContainer
                            colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                            onClicked: root.travelMode = modelData.id
                            contentItem: MaterialSymbol {
                                anchors.centerIn: parent
                                text: modeChip.modelData.icon
                                iconSize: 13
                                color: modeChip.toggled
                                    ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.0)
                                    : Appearance.colors.colOnLayer1
                            }
                            StyledToolTip { text: modeChip.modelData.tip }
                        }
                    }
                }
            }

            Item { Layout.fillWidth: true }

            // Interactive zoom controls
            Rectangle {
                visible: root.interactive
                implicitHeight: 26
                implicitWidth: zoomRow.implicitWidth + 6
                radius: 13
                color: root.colHudBg
                border.width: 1
                border.color: ColorUtils.applyAlpha(Appearance.colors.colOutlineVariant, 0.32)

                Row {
                    id: zoomRow
                    anchors.centerIn: parent
                    spacing: 2

                    RippleButton {
                        objectName: "alisRouteMapZoomIn"
                        implicitWidth: 22; implicitHeight: 22; buttonRadius: 11
                        colBackground: "transparent"; colBackgroundHover: Appearance.colors.colLayer2Hover
                        onClicked: root.zoomBy(1)
                        contentItem: MaterialSymbol { anchors.centerIn: parent; text: "add"; iconSize: 14; color: Appearance.colors.colOnLayer1 }
                        StyledToolTip { text: Translation.tr("Zoom in") }
                    }
                    RippleButton {
                        objectName: "alisRouteMapZoomOut"
                        implicitWidth: 22; implicitHeight: 22; buttonRadius: 11
                        colBackground: "transparent"; colBackgroundHover: Appearance.colors.colLayer2Hover
                        onClicked: root.zoomBy(-1)
                        contentItem: MaterialSymbol { anchors.centerIn: parent; text: "remove"; iconSize: 14; color: Appearance.colors.colOnLayer1 }
                        StyledToolTip { text: Translation.tr("Zoom out") }
                    }
                    RippleButton {
                        objectName: "alisRouteMapFit"
                        implicitWidth: 22; implicitHeight: 22; buttonRadius: 11
                        colBackground: "transparent"; colBackgroundHover: Appearance.colors.colLayer2Hover
                        onClicked: root.fitRouteBounds()
                        contentItem: MaterialSymbol { anchors.centerIn: parent; text: "center_focus_strong"; iconSize: 13; color: Appearance.colors.colOnLayer1 }
                        StyledToolTip { text: Translation.tr("Fit route") }
                    }
                }
            }

            // Expand / Collapse interactive mode
            RippleButton {
                visible: root.showExpandButton
                objectName: "alisRouteMapExpandButton"
                implicitWidth: 26
                implicitHeight: 26
                buttonRadius: 13
                colBackground: root.colHudBg
                colBackgroundHover: Appearance.colors.colLayer2Hover
                onClicked: {
                    root.interactive = !root.interactive
                    root.expandToggled(root.interactive)
                }
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: root.interactive ? "close_fullscreen" : "open_in_full"
                    iconSize: 13
                    color: Appearance.colors.colOnLayer1
                }
                StyledToolTip {
                    text: root.interactive
                        ? Translation.tr("Lock map preview")
                        : Translation.tr("Interactive pan & zoom")
                }
            }

            // Open in Google Maps
            RippleButton {
                visible: root.directionsUrl.length > 0
                objectName: "alisRouteMapOpenExternal"
                implicitWidth: 26
                implicitHeight: 26
                buttonRadius: 13
                colBackground: root.colHudBg
                colBackgroundHover: Appearance.colors.colLayer2Hover
                onClicked: root.openExternalUrl(root.directionsUrl)
                contentItem: MaterialSymbol {
                    anchors.centerIn: parent
                    text: "open_in_new"
                    iconSize: 13
                    color: Appearance.colors.colPrimary
                }
                StyledToolTip { text: Translation.tr("Open in Google Maps") }
            }
        }

        // Bottom HUD: ETA + Distance + Leave-By + Alternative Route pills
        Flow {
            id: bottomHudFlow
            anchors { left: parent.left; right: parent.right; bottom: parent.bottom; margins: 6 }
            spacing: 4
            z: 10
            visible: root.hasDest
            onHeightChanged: if (!root._userPanned && root.hasDest) resizeFitDebounce.restart()

            // Primary ETA / Distance pill
            Rectangle {
                visible: root.activeRoute !== null
                implicitHeight: 24
                implicitWidth: Math.min(parent.width, etaRow.implicitWidth + 14)
                radius: 12
                clip: true
                color: root.colHudBg
                border.width: 1
                border.color: ColorUtils.applyAlpha(Appearance.colors.colOutlineVariant, 0.34)

                Row {
                    id: etaRow
                    anchors.centerIn: parent
                    spacing: 5
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.travelMode === "walk" ? "directions_walk"
                            : (root.travelMode === "car" ? "directions_car" : "two_wheeler")
                        iconSize: 13
                        color: Appearance.colors.colPrimary
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, Math.max(24, mapStage.width - 48))
                        elide: Text.ElideRight
                        text: {
                            const dur = root.formatDuration(root.activeRoute?.durationSec)
                            const dist = root.formatDistance(root.activeRoute?.distanceMeters)
                            return dist.length > 0 ? (dur + " · " + dist) : dur
                        }
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: Font.DemiBold
                        color: Appearance.colors.colOnLayer1
                    }
                }
            }

            // Leave-by pill
            Rectangle {
                id: leaveByPill
                objectName: "alisRouteMapLeaveByPill"
                readonly property string leaveStr: root.computeActiveLeaveBy()
                visible: leaveStr.length > 0
                implicitHeight: 24
                implicitWidth: Math.min(parent.width, leaveRow.implicitWidth + 14)
                radius: 12
                clip: true
                color: Appearance.colors.colPrimary

                Row {
                    id: leaveRow
                    anchors.centerIn: parent
                    spacing: 4
                    MaterialSymbol {
                        anchors.verticalCenter: parent.verticalCenter
                        text: "departure_board"
                        iconSize: 12
                        color: root.colPrimaryFg
                    }
                    StyledText {
                        anchors.verticalCenter: parent.verticalCenter
                        width: Math.min(implicitWidth, Math.max(24, mapStage.width - 48))
                        elide: Text.ElideRight
                        text: Translation.tr("Leave by %1").arg(leaveByPill.leaveStr)
                        font.pixelSize: Appearance.font.pixelSize.smallest
                        font.weight: Font.DemiBold
                        color: root.colPrimaryFg
                    }
                }
            }

            // Alternative routes switcher pills (when > 1 route)
            Repeater {
                model: root.routesList.length > 1 ? root.routesList : []
                delegate: RippleButton {
                    id: altPill
                    required property var modelData
                    required property int index
                    objectName: "alisRouteMapAlt_" + index
                    visible: !root.compact || root.interactive
                    implicitHeight: 24
                    implicitWidth: altLabel.implicitWidth + 14
                    buttonRadius: 12
                    toggled: root.selectedRouteIndex === index
                    colBackground: root.colHudBg
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    colBackgroundToggled: Appearance.colors.colSecondaryContainer
                    colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover
                    onClicked: root.selectedRouteIndex = index
                    contentItem: StyledText {
                        id: altLabel
                        anchors.centerIn: parent
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        text: (altPill.index === 0 ? Translation.tr("Best") : ("Alt " + altPill.index))
                            + " · " + root.formatDuration(altPill.modelData?.durationSec)
                        font.pixelSize: Math.max(10, Appearance.font.pixelSize.smallest - 1)
                        font.weight: altPill.toggled ? Font.DemiBold : Font.Medium
                        color: altPill.toggled
                            ? ColorUtils.ensureReadable(Appearance.colors.colOnSecondaryContainer, Appearance.colors.colSecondaryContainer, 5.0)
                            : Appearance.colors.colOnLayer1
                    }
                }
            }
        }

        // Loading / Error state overlay
        Item {
            anchors.fill: parent
            visible: root.loading || (!root.hasDest && root.location.trim().length > 0)
            z: 12

            ColumnLayout {
                anchors.centerIn: parent
                width: parent.width - 24
                spacing: 6

                MaterialSymbol {
                    Layout.alignment: Qt.AlignHCenter
                    text: root.loading ? "travel_explore" : "location_off"
                    iconSize: 22
                    color: root.loading ? Appearance.colors.colPrimary : Appearance.colors.colSubtext
                }

                StyledText {
                    Layout.fillWidth: true
                    horizontalAlignment: Text.AlignHCenter
                    wrapMode: Text.WordWrap
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    color: Appearance.colors.colSubtext
                    text: root.loading
                        ? Translation.tr("Finding route & map tiles…")
                        : (root.routeData?.error || Translation.tr("Location not found on map"))
                }

                RippleButton {
                    visible: !root.loading && root.directionsUrl.length > 0
                    Layout.alignment: Qt.AlignHCenter
                    implicitHeight: 26
                    implicitWidth: fallbackMapsRow.implicitWidth + 16
                    buttonRadius: 13
                    colBackground: Appearance.colors.colLayer2
                    colBackgroundHover: Appearance.colors.colLayer2Hover
                    onClicked: root.openExternalUrl(root.directionsUrl)
                    contentItem: Item {
                        Row {
                            id: fallbackMapsRow
                            anchors.centerIn: parent
                            spacing: 4
                            MaterialSymbol { anchors.verticalCenter: parent.verticalCenter; text: "open_in_new"; iconSize: 13; color: Appearance.colors.colPrimary }
                            StyledText { anchors.verticalCenter: parent.verticalCenter; text: Translation.tr("Search on Google Maps"); font.pixelSize: Appearance.font.pixelSize.smallest; color: Appearance.colors.colOnLayer2 }
                        }
                    }
                }
            }
        }
    }
}
