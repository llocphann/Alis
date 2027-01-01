import QtQuick
import qs.modules.common
import qs.modules.abyss.looks

Item {
    id: root

    property bool editorVisible: false
    property bool rulerEnabled: true
    property string activeEdge: "top"
    property var guides: []
    property var records: []
    property var groups: []
    property var targetIds: []
    property real edgeThickness: 16
    property real fontScale: Appearance.fontSizeScale
    property color accentColor: AbyssStyle.accent
    property color inkColor: Appearance.colors.colOnLayer1
    property color surfaceColor: Appearance.colors.colSurfaceContainerHighest

    anchors.fill: parent
    enabled: false
    z: 5
    visible: root.editorVisible && root.rulerEnabled && width >= 520 && height >= 420

    function requestPaint(): void {
        staticRulerCanvas.requestPaint()
        dynamicOverlayCanvas.requestPaint()
    }

    function _repaintStatic(): void {
        if (root.visible)
            staticRulerCanvas.requestPaint()
    }

    function _repaintDynamic(): void {
        if (root.visible)
            dynamicOverlayCanvas.requestPaint()
    }

    onVisibleChanged: { _repaintStatic(); _repaintDynamic() }
    onWidthChanged: { _repaintStatic(); _repaintDynamic() }
    onHeightChanged: { _repaintStatic(); _repaintDynamic() }
    onActiveEdgeChanged: _repaintStatic()
    onEdgeThicknessChanged: { _repaintStatic(); _repaintDynamic() }
    onFontScaleChanged: { _repaintStatic(); _repaintDynamic() }
    onAccentColorChanged: { _repaintStatic(); _repaintDynamic() }
    onInkColorChanged: _repaintStatic()
    onSurfaceColorChanged: _repaintDynamic()
    onGuidesChanged: _repaintDynamic()
    onRecordsChanged: _repaintDynamic()
    onGroupsChanged: _repaintDynamic()
    onTargetIdsChanged: _repaintDynamic()

    function rgba(c, alphaScale) {
        const a = Math.max(0, Math.min(1, c.a * alphaScale))
        return "rgba(" + Math.round(c.r * 255) + "," + Math.round(c.g * 255) + "," + Math.round(c.b * 255) + "," + a.toFixed(3) + ")"
    }

    function drawPillBadge(ctx, cx, cy, label, fillCol, textCol) {
        const clean = String(label || "").trim()
        if (!clean.length) return
        ctx.save()
        ctx.font = "600 " + Math.max(9, Math.round(10 * root.fontScale)) + "px sans-serif"
        const padX = 6
        const boxW = Math.ceil(ctx.measureText(clean).width) + padX * 2
        const boxH = Math.round(16 * root.fontScale)
        const bx = Math.max(4, Math.min(root.width - boxW - 4, cx - boxW / 2))
        const by = Math.max(4, Math.min(root.height - boxH - 4, cy - boxH / 2))
        const r = boxH / 2
        ctx.fillStyle = fillCol
        ctx.beginPath()
        ctx.moveTo(bx + r, by)
        ctx.arcTo(bx + boxW, by, bx + boxW, by + boxH, r)
        ctx.arcTo(bx + boxW, by + boxH, bx, by + boxH, r)
        ctx.arcTo(bx, by + boxH, bx, by, r)
        ctx.arcTo(bx, by, bx + boxW, by, r)
        ctx.closePath()
        ctx.fill()

        ctx.fillStyle = textCol
        ctx.textAlign = "center"
        ctx.textBaseline = "middle"
        ctx.fillText(clean, bx + boxW / 2, by + boxH / 2 + 0.5)
        ctx.restore()
    }

    function _asList(v) {
        return (v && typeof v.length === "number") ? Array.from(v) : []
    }

    function _measurePillWidth(ctx, label) {
        const clean = String(label || "").trim()
        if (!clean.length) return 0
        ctx.save()
        ctx.font = "600 " + Math.max(9, Math.round(10 * root.fontScale)) + "px sans-serif"
        const boxW = Math.ceil(ctx.measureText(clean).width) + 12
        ctx.restore()
        return boxW
    }

    function _badgeCrossPos(edge, linePos, sign, box, pillWidth) {
        const halfW = Math.max(24, Number(pillWidth || 0) * 0.5)
        if (edge === "top") {
            const outer = box ? (Number(box.y ?? 0) + Number(box.height ?? 0)) : linePos
            return Math.max(linePos + 28, outer + 14)
        }
        if (edge === "bottom") {
            const outer = box ? Number(box.y ?? root.height) : linePos
            return Math.min(linePos - 28, outer - 14)
        }
        if (edge === "left") {
            const outer = box ? (Number(box.x ?? 0) + Number(box.width ?? 0)) : linePos
            const leftEdge = Math.max(linePos + 14, outer + 10)
            return leftEdge + halfW
        }
        const outer = box ? Number(box.x ?? root.width) : linePos
        const rightEdge = Math.min(linePos - 14, outer - 10)
        return rightEdge - halfW
    }

    function activeReadoutBands() {
        const recs = root._asList(root.records)
        const grps = root._asList(root.groups)
        const targets = root._asList(root.targetIds)
        if (!targets.length)
            return []
        const targetSet = ({})
        for (let i = 0; i < targets.length; ++i)
            targetSet[targets[i]] = true
        const consumed = ({})
        const groupForMember = ({})
        const out = []
        for (let gi = 0; gi < grps.length; ++gi) {
            const grp = grps[gi]
            const members = root._asList(grp?.memberIds)
            if (members.length < 2 || !(Number(grp?.span ?? 0) > 0))
                continue
            let matched = 0
            for (let mi = 0; mi < members.length; ++mi) {
                groupForMember[members[mi]] = grp
                if (targetSet[members[mi]])
                    matched++
            }
            if (matched === members.length) {
                for (let mi = 0; mi < members.length; ++mi)
                    consumed[members[mi]] = true
                out.push({
                    kind: "group",
                    edge: String(grp.edge ?? "top"),
                    along: Number(grp.along ?? 0),
                    span: Number(grp.span ?? 0),
                    box: { x: Number(grp.x ?? 0), y: Number(grp.y ?? 0), width: Number(grp.width ?? 0), height: Number(grp.height ?? 0) },
                    memberCount: members.length
                })
            } else if (matched > 0) {
                out.push({
                    kind: "groupContext",
                    edge: String(grp.edge ?? "top"),
                    along: Number(grp.along ?? 0),
                    span: Number(grp.span ?? 0),
                    box: { x: Number(grp.x ?? 0), y: Number(grp.y ?? 0), width: Number(grp.width ?? 0), height: Number(grp.height ?? 0) },
                    memberCount: members.length
                })
            }
        }
        const standaloneByEdge = ({})
        for (let ti = 0; ti < targets.length; ++ti) {
            const tid = targets[ti]
            if (consumed[tid])
                continue
            const rec = recs.find(r => r && r.id === tid)
            if (!rec || !(rec.span > 0))
                continue
            const hostGrp = groupForMember[tid] ?? null
            if (hostGrp) {
                out.push({
                    kind: "module",
                    id: tid,
                    edge: String(rec.edge ?? "top"),
                    along: Number(rec.along ?? 0),
                    span: Number(rec.span ?? 0),
                    box: { x: Number(hostGrp.x ?? 0), y: Number(hostGrp.y ?? 0), width: Number(hostGrp.width ?? 0), height: Number(hostGrp.height ?? 0) }
                })
            } else {
                const ek = String(rec.edge ?? "top")
                if (!standaloneByEdge[ek])
                    standaloneByEdge[ek] = []
                standaloneByEdge[ek].push(rec)
            }
        }
        const sEdges = Object.keys(standaloneByEdge)
        for (let ei = 0; ei < sEdges.length; ++ei) {
            const ek = sEdges[ei]
            const list = standaloneByEdge[ek]
            if (list.length === 1) {
                const rec = list[0]
                out.push({
                    kind: "module",
                    id: rec.id,
                    edge: ek,
                    along: Number(rec.along ?? 0),
                    span: Number(rec.span ?? 0),
                    box: rec.content ?? null
                })
            } else if (list.length >= 2) {
                let minAlong = Infinity, maxEnd = -Infinity
                let x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity
                for (let li = 0; li < list.length; ++li) {
                    const r = list[li]
                    const a = Number(r.along ?? 0)
                    const s = Number(r.span ?? 0)
                    if (a < minAlong) minAlong = a
                    if (a + s > maxEnd) maxEnd = a + s
                    const c = r.content
                    if (c && c.width > 0 && c.height > 0) {
                        if (c.x < x0) x0 = c.x
                        if (c.y < y0) y0 = c.y
                        if (c.x + c.width > x1) x1 = c.x + c.width
                        if (c.y + c.height > y1) y1 = c.y + c.height
                    }
                }
                const unionBox = x1 > x0 && y1 > y0
                    ? { x: x0, y: y0, width: x1 - x0, height: y1 - y0 }
                    : null
                out.push({
                    kind: "group",
                    edge: ek,
                    along: minAlong,
                    span: Math.max(0, maxEnd - minAlong),
                    box: unionBox,
                    memberCount: list.length
                })
            }
        }
        return out
    }

    function drawArrowHead(ctx, x, y, dx, dy) {
        const s = 4
        ctx.beginPath()
        ctx.moveTo(x, y)
        ctx.lineTo(x - dx * s - dy * s * 0.65, y - dy * s + dx * s * 0.65)
        ctx.lineTo(x - dx * s + dy * s * 0.65, y - dy * s - dx * s * 0.65)
        ctx.closePath()
        ctx.fill()
    }

    // Cached static layer: 4-edge perimeter rules, ticks, and 25/50/75% landmarks.
    // Repaints only on dimension/edge/theme changes, zero cost during 60fps module drags.
    Canvas {
        id: staticRulerCanvas
        anchors.fill: parent
        visible: root.visible
        onPaint: {
            if (!root.visible || width <= 0 || height <= 0)
                return
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)

            const offset = Math.max(22, Math.round(root.edgeThickness + 10))
            const accentSolid = root.rgba(root.accentColor, 0.94)
            const accentSoft = root.rgba(root.accentColor, 0.55)
            const edges = ["top", "bottom", "left", "right"]

            for (let ei = 0; ei < edges.length; ei++) {
                const edge = edges[ei]
                const horiz = edge === "top" || edge === "bottom"
                const len = horiz ? width : height
                const active = edge === root.activeEdge
                const lineAlpha = active ? 0.55 : 0.22
                const linePos = edge === "top" ? offset
                    : edge === "bottom" ? height - offset
                    : edge === "left" ? offset
                    : width - offset
                const sign = (edge === "top" || edge === "left") ? 1 : -1

                ctx.strokeStyle = active ? root.rgba(root.accentColor, lineAlpha) : root.rgba(root.inkColor, lineAlpha)
                ctx.lineWidth = 1
                ctx.beginPath()
                if (horiz) {
                    ctx.moveTo(0, linePos)
                    ctx.lineTo(len, linePos)
                } else {
                    ctx.moveTo(linePos, 0)
                    ctx.lineTo(linePos, len)
                }
                ctx.stroke()

                // Fine 20px / major 100px ticks
                for (let p = 20; p < len; p += 20) {
                    const isMajor = (p % 100 === 0)
                    const tickLen = isMajor ? 6 : 3
                    ctx.strokeStyle = root.rgba(root.inkColor, active ? (isMajor ? 0.52 : 0.28) : (isMajor ? 0.22 : 0.12))
                    ctx.beginPath()
                    if (horiz) {
                        ctx.moveTo(p, linePos)
                        ctx.lineTo(p, linePos + sign * tickLen)
                    } else {
                        ctx.moveTo(linePos, p)
                        ctx.lineTo(linePos + sign * tickLen, p)
                    }
                    ctx.stroke()
                }

                // 25% / 50% / 75% landmark ticks
                const landmarks = [
                    { frac: 0.25, text: "25%" },
                    { frac: 0.50, text: "50%" },
                    { frac: 0.75, text: "75%" }
                ]
                for (let li = 0; li < landmarks.length; li++) {
                    const lm = landmarks[li]
                    const pos = Math.round(len * lm.frac)
                    ctx.strokeStyle = active ? accentSolid : root.rgba(root.accentColor, 0.35)
                    ctx.lineWidth = lm.frac === 0.5 ? 1.5 : 1
                    ctx.beginPath()
                    if (horiz) {
                        ctx.moveTo(pos, linePos - sign * 3)
                        ctx.lineTo(pos, linePos + sign * 8)
                    } else {
                        ctx.moveTo(linePos - sign * 3, pos)
                        ctx.lineTo(linePos + sign * 8, pos)
                    }
                    ctx.stroke()
                    if (active) {
                        ctx.save()
                        ctx.font = "600 " + Math.max(8, Math.round(9 * root.fontScale)) + "px sans-serif"
                        ctx.fillStyle = accentSoft
                        ctx.textAlign = "center"
                        ctx.textBaseline = "middle"
                        if (horiz)
                            ctx.fillText(lm.text, pos, linePos + sign * 15)
                        else
                            ctx.fillText(lm.text, linePos + sign * 18, pos)
                        ctx.restore()
                    }
                }
            }
        }
    }

    // Dynamic overlay layer: selected bands, readout pill, and snap guides.
    Canvas {
        id: dynamicOverlayCanvas
        anchors.fill: parent
        visible: root.visible
        onPaint: {
            if (!root.visible || width <= 0 || height <= 0)
                return
            const ctx = getContext("2d")
            ctx.reset()
            ctx.clearRect(0, 0, width, height)

            const offset = Math.max(22, Math.round(root.edgeThickness + 10))
            const accentSolid = root.rgba(root.accentColor, 0.94)
            const accentSoft = root.rgba(root.accentColor, 0.55)
            const pillBg = root.rgba(root.surfaceColor, 0.92)

            // 1. Highlight active/selected module & group bands on their edge ruler
            const bands = root.activeReadoutBands()
            let readoutDrawn = false
            for (let bi = 0; bi < bands.length; bi++) {
                const band = bands[bi]
                if (!band || !(band.span > 0)) continue
                const horiz = band.edge === "top" || band.edge === "bottom"
                const edgeLen = horiz ? width : height
                const linePos = band.edge === "top" ? offset
                    : band.edge === "bottom" ? height - offset
                    : band.edge === "left" ? offset
                    : width - offset
                const sign = (band.edge === "top" || band.edge === "left") ? 1 : -1

                if (band.kind === "groupContext") {
                    ctx.fillStyle = accentSoft
                    if (horiz)
                        ctx.fillRect(band.along, linePos - 1, band.span, 2)
                    else
                        ctx.fillRect(linePos - 1, band.along, 2, band.span)
                    ctx.strokeStyle = accentSoft
                    ctx.lineWidth = 1.25
                    ctx.beginPath()
                    if (horiz) {
                        ctx.moveTo(band.along, linePos - sign * 2)
                        ctx.lineTo(band.along, linePos + sign * 6)
                        ctx.moveTo(band.along + band.span, linePos - sign * 2)
                        ctx.lineTo(band.along + band.span, linePos + sign * 6)
                    } else {
                        ctx.moveTo(linePos - sign * 2, band.along)
                        ctx.lineTo(linePos + sign * 6, band.along)
                        ctx.moveTo(linePos - sign * 2, band.along + band.span)
                        ctx.lineTo(linePos + sign * 6, band.along + band.span)
                    }
                    ctx.stroke()
                    continue
                }

                ctx.fillStyle = accentSolid
                if (horiz)
                    ctx.fillRect(band.along, linePos - 1.5, band.span, 3)
                else
                    ctx.fillRect(linePos - 1.5, band.along, 3, band.span)

                if (band.kind === "group") {
                    ctx.strokeStyle = accentSolid
                    ctx.lineWidth = 1.5
                    ctx.beginPath()
                    if (horiz) {
                        ctx.moveTo(band.along, linePos - sign * 3)
                        ctx.lineTo(band.along, linePos + sign * 7)
                        ctx.moveTo(band.along + band.span, linePos - sign * 3)
                        ctx.lineTo(band.along + band.span, linePos + sign * 7)
                    } else {
                        ctx.moveTo(linePos - sign * 3, band.along)
                        ctx.lineTo(linePos + sign * 7, band.along)
                        ctx.moveTo(linePos - sign * 3, band.along + band.span)
                        ctx.lineTo(linePos + sign * 7, band.along + band.span)
                    }
                    ctx.stroke()
                }

                if (!readoutDrawn) {
                    readoutDrawn = true
                    const centerPct = Math.round(((band.along + band.span / 2) / Math.max(1, edgeLen)) * 100)
                    const readout = Math.round(band.along) + " px · " + Math.round(band.span) + " px (" + centerPct + "%)"
                    const badgeInk = root.accentColor.hslLightness > 0.62 ? "#11161d" : "#ffffff"
                    const pillW = root._measurePillWidth(ctx, readout)
                    const crossPos = root._badgeCrossPos(band.edge, linePos, sign, band.box, pillW)
                    if (horiz)
                        root.drawPillBadge(ctx, band.along + band.span / 2, crossPos, readout, accentSolid, badgeInk)
                    else
                        root.drawPillBadge(ctx, crossPos, band.along + band.span / 2, readout, accentSolid, badgeInk)
                }
            }

            // 2. Smart alignment lines & spacing measurements from guides
            const gList = root._asList(root.guides)
            for (let gi = 0; gi < gList.length; gi++) {
                const g = gList[gi]
                if (!g) continue
                if (g.kind === "spacing") {
                    const from = Number(g.from ?? 0)
                    const to = Number(g.to ?? 0)
                    if (!(to > from)) continue
                    const spanOffset = offset + 12
                    const lineCoord = g.edge === "top" ? spanOffset
                        : g.edge === "bottom" ? height - spanOffset
                        : g.edge === "left" ? spanOffset
                        : width - spanOffset

                    ctx.save()
                    ctx.strokeStyle = accentSolid
                    ctx.fillStyle = accentSolid
                    ctx.lineWidth = 1.25
                    if (g.horizontal) {
                        ctx.beginPath()
                        ctx.moveTo(from, lineCoord)
                        ctx.lineTo(to, lineCoord)
                        ctx.stroke()
                        root.drawArrowHead(ctx, from, lineCoord, -1, 0)
                        root.drawArrowHead(ctx, to, lineCoord, 1, 0)
                        root.drawPillBadge(ctx, (from + to) / 2, lineCoord - 12, g.label, pillBg, accentSolid)
                    } else {
                        ctx.beginPath()
                        ctx.moveTo(lineCoord, from)
                        ctx.lineTo(lineCoord, to)
                        ctx.stroke()
                        root.drawArrowHead(ctx, lineCoord, from, 0, -1)
                        root.drawArrowHead(ctx, lineCoord, to, 0, 1)
                        root.drawPillBadge(ctx, lineCoord + 24, (from + to) / 2, g.label, pillBg, accentSolid)
                    }
                    ctx.restore()
                } else if (g.kind === "cornerCenter" && g.corner) {
                    const fs = Math.max(0.7, Math.min(2, Number(root.fontScale) || 1))
                    const diagLen = Math.round(92 * fs)
                    const cn = String(g.corner)
                    const ax = (cn === "topRight" || cn === "bottomRight") ? width : 0
                    const ay = (cn === "bottomLeft" || cn === "bottomRight") ? height : 0
                    const dx = ax === 0 ? 1 : -1
                    const dy = ay === 0 ? 1 : -1
                    ctx.save()
                    ctx.strokeStyle = accentSolid
                    ctx.lineWidth = 1.25
                    ctx.setLineDash([4, 4])
                    ctx.beginPath()
                    ctx.moveTo(ax, ay)
                    ctx.lineTo(ax + dx * diagLen, ay + dy * diagLen)
                    ctx.stroke()
                    ctx.restore()
                    const bx = Math.max(36, Math.min(width - 36, ax + dx * (diagLen + 26)))
                    const by = Math.max(20, Math.min(height - 20, ay + dy * (diagLen + 14)))
                    root.drawPillBadge(ctx, bx, by, g.label || "Center", pillBg, accentSolid)
                } else if (g.along !== undefined) {
                    const along = Number(g.along)
                    ctx.save()
                    ctx.strokeStyle = accentSolid
                    ctx.lineWidth = 1.25
                    ctx.setLineDash([4, 4])
                    ctx.beginPath()
                    if (g.horizontal) {
                        ctx.moveTo(along, 0)
                        ctx.lineTo(along, height)
                    } else {
                        ctx.moveTo(0, along)
                        ctx.lineTo(width, along)
                    }
                    ctx.stroke()
                    ctx.restore()

                    if (g.horizontal)
                        root.drawPillBadge(ctx, along, offset + 44, g.label, pillBg, accentSolid)
                    else
                        root.drawPillBadge(ctx, offset + 54, along, g.label, pillBg, accentSolid)
                }
            }
        }
    }
}
