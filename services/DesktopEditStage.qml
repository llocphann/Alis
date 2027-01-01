pragma Singleton
pragma ComponentBehavior: Bound

import QtQuick
import Quickshell
import qs
import qs.modules.common

// Coordinates the zoomed-out Desktop Edit Stage across Background.qml and
// AbyssPerimeter.qml whenever an Abyss customization mode (Widgets, Abyss
// Layout, Dashboard/Overview Layout, or Settings Layout) is active on an
// output. With no active stage on an output, cardFor() returns identity
// geometry (s = 1, x = 0, y = 0, p = 0) with zero overhead.
Singleton {
    id: root

    // outputName -> { mode, progress, dockWidth, dockHeight }
    property var stages: ({})
    property var _layoutMorphFrom: ({})
    property real _layoutMorphT: 1.0
    property var stageFadeOpacities: ({})

    function setStageFadeOpacity(output: string, alpha: real): void {
        if (!output)
            return;
        const clamped = Math.max(0, Math.min(1, Number(alpha)));
        const cur = root.stageFadeOpacities[output];
        if (cur !== undefined && Math.abs(cur - clamped) < 0.0005)
            return;
        const next = Object.assign({}, root.stageFadeOpacities);
        if (clamped >= 0.9995)
            delete next[output];
        else
            next[output] = clamped;
        root.stageFadeOpacities = next;
    }

    function fadeOpacityFor(output: string): real {
        if (!output)
            return 1.0;
        const v = root.stageFadeOpacities[output];
        return v === undefined ? 1.0 : v;
    }

    NumberAnimation {
        id: layoutMorphAnim
        target: root
        property: "_layoutMorphT"
        from: 0.0
        to: 1.0
        duration: Appearance.calcEffectiveDuration(380)
        easing.type: Easing.OutCubic
        onFinished: {
            root._layoutMorphFrom = ({})
        }
    }

    function _evalMorphSnapshot(snap, w: real, h: real, depth: int): var {
        if (!snap)
            return null;
        if (snap.blended && depth < 4) {
            const a = root._evalMorphSnapshot(snap.a, w, h, depth + 1);
            const b = root._evalMorphSnapshot(snap.b, w, h, depth + 1);
            if (a && b) {
                const bt = Math.max(0, Math.min(1, Number(snap.t) || 0));
                return {
                    s: a.s + (b.s - a.s) * bt,
                    x: a.x + (b.x - a.x) * bt,
                    y: a.y + (b.y - a.y) * bt,
                    dockWidth: a.dockWidth + (b.dockWidth - a.dockWidth) * bt,
                    dockHeight: a.dockHeight + (b.dockHeight - a.dockHeight) * bt,
                    topDockWidth: a.topDockWidth + (b.topDockWidth - a.topDockWidth) * bt,
                    topDockHeight: a.topDockHeight + (b.topDockHeight - a.topDockHeight) * bt,
                    leftDockWidth: a.leftDockWidth + (b.leftDockWidth - a.leftDockWidth) * bt,
                    leftDockHeight: a.leftDockHeight + (b.leftDockHeight - a.leftDockHeight) * bt,
                    rightDockWidth: a.rightDockWidth + (b.rightDockWidth - a.rightDockWidth) * bt,
                    rightDockHeight: a.rightDockHeight + (b.rightDockHeight - a.rightDockHeight) * bt
                };
            }
        }
        const src = snap.blended ? snap.b : snap;
        return root.cardForGeometry(
            w, h, src.mode, src.progress,
            src.dockWidth, src.dockHeight,
            src.leftDockWidth ?? 0, src.leftDockHeight ?? 0,
            src.rightDockWidth ?? 0, src.rightDockHeight ?? 0,
            src.leftProgress ?? -1, src.rightProgress ?? -1,
            src.topDockWidth ?? 0, src.topDockHeight ?? 0,
            src.topProgress ?? -1
        );
    }

    // Outputs where AbyssPerimeter owns the external welded customization dock.
    property var hosts: ({})
    property var hostMetrics: ({})

    readonly property bool stageEnabled: (Config.options?.abyss?.editStage?.enable ?? true) === true
    readonly property real configuredScale: {
        const raw = Number(Config.options?.abyss?.editStage?.scale ?? 0.83);
        const safe = Number.isFinite(raw) ? raw : 0.83;
        return Math.max(0.70, Math.min(0.92, safe));
    }
    readonly property bool parkEmptyWorkspace: (Config.options?.abyss?.editStage?.parkEmptyWorkspace ?? true) === true
    readonly property bool wallpaperStageEnabled: root.stageEnabled
        && ((Config.options?.abyss?.editStage?.wallpaperPreview ?? true) === true)

    readonly property real topMargin: 16
    readonly property real bottomMargin: 16
    readonly property real sideMargin: 16
    readonly property real edgeClearanceMargin: 16
    readonly property real maxRestScale: root.configuredScale
    readonly property real configuredDockRadius: Math.max(12, Math.min(64, Number(Config.options?.abyss?.perimeter?.radius ?? 34)))

    onStageEnabledChanged: {
        if (!root.stageEnabled)
            root.unpark();
    }
    onParkEmptyWorkspaceChanged: {
        if (!root.parkEmptyWorkspace)
            root.unpark();
    }

    function setHost(output: string, active: bool, width = 0, height = 0): void {
        if (!output)
            return;
        if (Boolean(root.hosts[output]) !== active) {
            const next = Object.assign({}, root.hosts);
            if (active)
                next[output] = true;
            else
                delete next[output];
            root.hosts = next;
        }
        const w = Math.round(Math.max(0, Number(width) || 0));
        const h = Math.round(Math.max(0, Number(height) || 0));
        const nextMetrics = Object.assign({}, root.hostMetrics);
        if (!active || w <= 0 || h <= 0) {
            if (Object.prototype.hasOwnProperty.call(nextMetrics, output)) {
                delete nextMetrics[output];
                root.hostMetrics = nextMetrics;
            }
            return;
        }
        const cur = nextMetrics[output];
        if (!cur || cur.width !== w || cur.height !== h) {
            nextMetrics[output] = { width: w, height: h };
            root.hostMetrics = nextMetrics;
        }
    }

    function hostIsCompactOrPortrait(output: string): bool {
        const m = output ? root.hostMetrics[output] : null;
        if (!m || !(m.width > 0) || !(m.height > 0))
            return false;
        const w = Number(m.width);
        const h = Number(m.height);
        return (h > w) || (w <= 1366) || (h <= 800);
    }

    function hosted(output: string): bool {
        return root.stageEnabled && Boolean(output && root.hosts[output]);
    }

    function setStage(
        output: string,
        mode: string,
        progress: real,
        dockWidth: real,
        dockHeight: real,
        leftDockWidth = 0,
        leftDockHeight = 0,
        rightDockWidth = 0,
        rightDockHeight = 0,
        leftProgress = -1,
        rightProgress = -1,
        topDockWidth = 0,
        topDockHeight = 0,
        topProgress = -1,
        animateLayout = false
    ): void {
        if (!output)
            return;
        const clampedP = Math.max(0, Math.min(1, Number(progress) || 0));
        const cleanW = Math.round(Math.max(0, Number(dockWidth) || 0));
        const cleanH = Math.round(Math.max(0, Number(dockHeight) || 0));
        const cleanLW = Math.round(Math.max(0, Number(leftDockWidth) || 0));
        const cleanLH = Math.round(Math.max(0, Number(leftDockHeight) || 0));
        const cleanRW = Math.round(Math.max(0, Number(rightDockWidth) || 0));
        const cleanRH = Math.round(Math.max(0, Number(rightDockHeight) || 0));
        const cleanTW = Math.round(Math.max(0, Number(topDockWidth) || 0));
        const cleanTH = Math.round(Math.max(0, Number(topDockHeight) || 0));
        const clampedLP = Number(leftProgress) >= 0
            ? Math.max(0, Math.min(1, Number(leftProgress) || 0))
            : clampedP;
        const clampedRP = Number(rightProgress) >= 0
            ? Math.max(0, Math.min(1, Number(rightProgress) || 0))
            : clampedP;
        const clampedTP = Number(topProgress) >= 0
            ? Math.max(0, Math.min(1, Number(topProgress) || 0))
            : clampedP;
        const now = root.stages[output];
        if (clampedP <= 0.0001) {
            if (root._layoutMorphFrom[output]) {
                const nextFrom = Object.assign({}, root._layoutMorphFrom);
                delete nextFrom[output];
                root._layoutMorphFrom = nextFrom;
                if (Object.keys(nextFrom).length === 0) {
                    layoutMorphAnim.stop();
                    root._layoutMorphT = 1.0;
                }
            }
            if (!now)
                return;
            root.setStageFadeOpacity(output, 1.0);
            const next = Object.assign({}, root.stages);
            delete next[output];
            root.stages = next;
            return;
        }
        if (now
                && now.mode === mode
                && Math.abs(now.progress - clampedP) < 0.0001
                && now.dockWidth === cleanW
                && now.dockHeight === cleanH
                && now.leftDockWidth === cleanLW
                && now.leftDockHeight === cleanLH
                && now.rightDockWidth === cleanRW
                && now.rightDockHeight === cleanRH
                && (now.topDockWidth ?? 0) === cleanTW
                && (now.topDockHeight ?? 0) === cleanTH
                && Math.abs((now.leftProgress ?? clampedP) - clampedLP) < 0.0001
                && Math.abs((now.rightProgress ?? clampedP) - clampedRP) < 0.0001
                && Math.abs((now.topProgress ?? clampedP) - clampedTP) < 0.0001) {
            return;
        }
        const cleanMode = String(mode ?? "");
        const maxDockDelta = now ? Math.max(
            Math.abs((now.dockWidth ?? 0) - cleanW),
            Math.abs((now.dockHeight ?? 0) - cleanH),
            Math.abs((now.leftDockWidth ?? 0) - cleanLW),
            Math.abs((now.leftDockHeight ?? 0) - cleanLH),
            Math.abs((now.rightDockWidth ?? 0) - cleanRW),
            Math.abs((now.rightDockHeight ?? 0) - cleanRH),
            Math.abs((now.topDockWidth ?? 0) - cleanTW),
            Math.abs((now.topDockHeight ?? 0) - cleanTH)
        ) : 0;
        const shouldMorph = Boolean(animateLayout)
            && Appearance.animationsEnabled
            && Boolean(now)
            && now.mode === cleanMode
            && now.progress >= 0.99
            && clampedP >= 0.99
            && maxDockDelta >= 24;
        const next = Object.assign({}, root.stages);
        next[output] = {
            mode: cleanMode,
            progress: clampedP,
            dockWidth: cleanW,
            dockHeight: cleanH,
            leftDockWidth: cleanLW,
            leftDockHeight: cleanLH,
            rightDockWidth: cleanRW,
            rightDockHeight: cleanRH,
            leftProgress: clampedLP,
            rightProgress: clampedRP,
            topDockWidth: cleanTW,
            topDockHeight: cleanTH,
            topProgress: clampedTP
        };
        if (shouldMorph) {
            const nextFrom = Object.assign({}, root._layoutMorphFrom);
            const existingFrom = nextFrom[output];
            if (!existingFrom) {
                nextFrom[output] = now;
            } else if (root._layoutMorphT >= 0.05 && root._layoutMorphT < 0.999) {
                nextFrom[output] = { blended: true, a: existingFrom, b: now, t: root._layoutMorphT };
            }
            root._layoutMorphFrom = nextFrom;
            layoutMorphAnim.stop();
            root._layoutMorphT = 0.0;
            root.stages = next;
            layoutMorphAnim.restart();
            return;
        }
        if (root._layoutMorphFrom[output] && (!now || now.mode !== cleanMode || clampedP < 0.99)) {
            const nextFrom = Object.assign({}, root._layoutMorphFrom);
            delete nextFrom[output];
            root._layoutMorphFrom = nextFrom;
            if (Object.keys(nextFrom).length === 0) {
                layoutMorphAnim.stop();
                root._layoutMorphT = 1.0;
            }
        }
        root.stages = next;
    }

    function clearStage(output: string): void {
        if (output)
            root.setStageFadeOpacity(output, 1.0);
        if (output && root._layoutMorphFrom[output]) {
            const nextFrom = Object.assign({}, root._layoutMorphFrom);
            delete nextFrom[output];
            root._layoutMorphFrom = nextFrom;
            if (Object.keys(nextFrom).length === 0) {
                layoutMorphAnim.stop();
                root._layoutMorphT = 1.0;
            }
        }
        if (!output || !root.stages[output])
            return;
        const next = Object.assign({}, root.stages);
        delete next[output];
        root.stages = next;
    }

    // Bounded small map cache avoids recomputing static layout/fit math on every animation frame
    // (including dual-endpoint interpolation when widgets right inspector slides in/out).
    readonly property var _restGeomCache: ({ entries: {}, keys: [] })

    function _computeRestGeometry(
        width: real,
        height: real,
        dockWidth: real,
        dockHeight: real,
        leftDockWidth: real,
        leftDockHeight: real,
        rightDockWidth: real,
        rightDockHeight: real,
        topDockWidth = 0,
        topDockHeight = 0,
        mode = ""
    ): var {
        const cleanMode = String(mode ?? "");
        const key = `${width}|${height}|${dockWidth}|${dockHeight}|${leftDockWidth}|${leftDockHeight}|${rightDockWidth}|${rightDockHeight}|${topDockWidth}|${topDockHeight}|${cleanMode}|${root.maxRestScale}|${root.topMargin}|${root.bottomMargin}|${root.sideMargin}|${root.edgeClearanceMargin}`;
        const cache = root._restGeomCache;
        if (cache.entries[key])
            return cache.entries[key];

        const restBezel = 5;
        const hasBottom = (Number(dockHeight) || 0) > 0 && (Number(dockWidth) || 0) > 0;
        let dockH = hasBottom
            ? Math.round(Math.max(40, Math.min(height * 0.42, Number(dockHeight))))
            : 0;

        const hasTop = (Number(topDockHeight) || 0) > 0 && (Number(topDockWidth) || 0) > 0;
        let topH = hasTop
            ? Math.round(Math.max(40, Math.min(height * 0.36, Number(topDockHeight))))
            : 0;

        const hasLeft = (Number(leftDockWidth) || 0) > 0 && (Number(leftDockHeight) || 0) > 0;
        let leftW = hasLeft
            ? Math.round(Math.max(40, Math.min(width * 0.28, Number(leftDockWidth))))
            : 0;

        const hasRight = (Number(rightDockWidth) || 0) > 0 && (Number(rightDockHeight) || 0) > 0;
        let rightW = hasRight
            ? Math.round(Math.max(40, Math.min(width * 0.28, Number(rightDockWidth))))
            : 0;

        const topExpanded = hasTop && topH > 80;
        const bottomExpanded = hasBottom && dockH > 80;
        const leftExpanded = hasLeft && leftW > 80;
        const rightExpanded = hasRight && rightW > 80;
        const allFourExpanded = topExpanded && bottomExpanded && leftExpanded && rightExpanded;
        const asymmetricExpand = cleanMode === "desktop" && !allFourExpanded;

        const minStageScale = 0.48;
        const minEdgeGap = root.edgeClearanceMargin;
        const minCardW = Math.ceil(width * minStageScale);
        const minCardH = Math.ceil(height * minStageScale);

        // Keep vertical and side docks strictly inside the viewport even on
        // compact 1280x720 / 1366x768 or portrait screens with all 4 docks open.
        const rawTopNeed = hasTop ? (topH + restBezel + minEdgeGap) : root.topMargin;
        const rawBottomNeed = hasBottom ? (dockH + restBezel + minEdgeGap) : root.bottomMargin;
        const effVertGap = (rawTopNeed + rawBottomNeed + minCardH > height)
            ? Math.min(minEdgeGap, 6)
            : minEdgeGap;
        const vertFixed = (hasTop ? (restBezel + effVertGap) : root.topMargin)
            + (hasBottom ? (restBezel + effVertGap) : root.bottomMargin);
        const maxVertDockBudget = Math.max(hasTop && hasBottom ? 88 : 44, height - minCardH - vertFixed);
        if (topH + dockH > maxVertDockBudget && (hasTop || hasBottom)) {
            if (hasTop && hasBottom) {
                const ratio = maxVertDockBudget / Math.max(1, topH + dockH);
                topH = Math.max(44, Math.floor(topH * ratio));
                dockH = Math.max(44, Math.min(dockH, maxVertDockBudget - topH));
                if (topH + dockH > maxVertDockBudget)
                    topH = Math.max(44, maxVertDockBudget - dockH);
            } else if (hasTop) {
                topH = Math.max(44, Math.min(topH, maxVertDockBudget));
            } else if (hasBottom) {
                dockH = Math.max(44, Math.min(dockH, maxVertDockBudget));
            }
        }

        const topNeed = hasTop ? (topH + restBezel + effVertGap) : root.topMargin;
        const bottomNeed = hasBottom ? (dockH + restBezel + effVertGap) : root.bottomMargin;
        const vertMaxScale = (height - topNeed - bottomNeed) / height;

        let sideMaxScale = 1.0;
        let fit = 1.0;
        let sRest = 1.0;
        let restW = width;
        let restH = height;
        let restX = 0;
        let restY = 0;

        if (asymmetricExpand) {
            const rawHorizFixed = (hasLeft ? (restBezel + minEdgeGap) : root.sideMargin)
                + (hasRight ? (restBezel + minEdgeGap) : root.sideMargin);
            const effSideGap = (hasLeft || hasRight) && (leftW + rightW + rawHorizFixed + minCardW > width)
                ? Math.min(minEdgeGap, 6)
                : minEdgeGap;
            const effHorizFixed = (hasLeft ? (restBezel + effSideGap) : root.sideMargin)
                + (hasRight ? (restBezel + effSideGap) : root.sideMargin);
            const maxHorizDockBudget = Math.max(hasLeft && hasRight ? 80 : 40, width - minCardW - effHorizFixed);
            if (leftW + rightW > maxHorizDockBudget && (hasLeft || hasRight)) {
                if (hasLeft && hasRight) {
                    const ratio = maxHorizDockBudget / Math.max(1, leftW + rightW);
                    leftW = Math.max(40, Math.floor(leftW * ratio));
                    rightW = Math.max(40, Math.min(rightW, maxHorizDockBudget - leftW));
                    if (leftW + rightW > maxHorizDockBudget)
                        leftW = Math.max(40, maxHorizDockBudget - rightW);
                } else if (hasLeft) {
                    leftW = Math.max(40, Math.min(leftW, maxHorizDockBudget));
                } else if (hasRight) {
                    rightW = Math.max(40, Math.min(rightW, maxHorizDockBudget));
                }
            }
            const leftNeed = hasLeft ? (leftW + restBezel + effSideGap) : root.sideMargin;
            const rightNeed = hasRight ? (rightW + restBezel + effSideGap) : root.sideMargin;
            sideMaxScale = (width - leftNeed - rightNeed) / width;
            const effectiveMaxScale = Math.max(root.maxRestScale, 0.92);
            fit = Math.max(minStageScale, Math.min(effectiveMaxScale, sideMaxScale, vertMaxScale));
            const maxRestWBudget = Math.max(minCardW, Math.floor(width - leftNeed - rightNeed));
            const maxRestHBudget = Math.max(minCardH, Math.floor(height - topNeed - bottomNeed));
            restW = Math.max(minCardW, Math.min(maxRestWBudget, Math.round(width * fit)));
            while (restW > minCardW && Math.round(height * (restW / width)) > maxRestHBudget)
                restW--;
            sRest = restW / width;
            restH = Math.max(minCardH, Math.round(height * sRest));
            const availHorizSpace = Math.max(0, width - leftNeed - rightNeed - restW);
            restX = Math.round(leftNeed + availHorizSpace * 0.5);
            const availVertSpace = Math.max(0, height - topNeed - bottomNeed - restH);
            restY = Math.round(topNeed + availVertSpace * 0.5);
        } else {
            const rawSideSpan = Math.max(leftW, rightW);
            const effSideGap = (hasLeft || hasRight) && (2 * (rawSideSpan + restBezel + minEdgeGap) + minCardW > width)
                ? Math.min(minEdgeGap, 6)
                : minEdgeGap;
            const maxSideDockW = Math.max(40, Math.floor((width - minCardW) / 2) - restBezel - effSideGap);
            if (hasLeft && leftW > maxSideDockW)
                leftW = maxSideDockW;
            if (hasRight && rightW > maxSideDockW)
                rightW = maxSideDockW;

            const maxSideNeed = Math.max(
                root.sideMargin,
                hasLeft ? (leftW + restBezel + effSideGap) : 0,
                hasRight ? (rightW + restBezel + effSideGap) : 0
            );
            sideMaxScale = (width - 2 * maxSideNeed) / width;
            fit = Math.max(minStageScale, Math.min(root.maxRestScale, sideMaxScale, vertMaxScale));
            const maxRestWBudget = Math.max(minCardW, Math.floor(width - 2 * maxSideNeed));
            const maxRestHBudget = Math.max(minCardH, Math.floor(height - topNeed - bottomNeed));
            restW = Math.max(minCardW, Math.min(maxRestWBudget, Math.round(width * fit)));
            while (restW > minCardW && Math.round(height * (restW / width)) > maxRestHBudget)
                restW--;
            sRest = restW / width;
            restH = Math.max(minCardH, Math.round(height * sRest));
            restX = Math.round((width - restW) / 2);
            const availVertSpace = Math.max(0, height - topNeed - bottomNeed - restH);
            const centeredY = Math.round((height - restH) / 2);
            restY = (allFourExpanded && centeredY >= topNeed && (centeredY + restH) <= (height - bottomNeed))
                ? centeredY
                : Math.round(topNeed + availVertSpace * 0.5);
        }

        const maxDockW = Math.max(Math.min(restW, 160), Math.min(width - 2 * root.sideMargin, Math.round(restW * 0.80)));
        const requestedDockW = Number(dockWidth) > 0 ? Number(dockWidth) : maxDockW;
        const dockW = hasBottom
            ? Math.round(Math.min(maxDockW, Math.max(Math.min(maxDockW, 120), requestedDockW)))
            : 0;
        const dockRestX = Math.round(restX + (restW - dockW) / 2);
        const dockRestY = Math.round(restY + restH + restBezel);
        const dockClosedY = height + 12;

        const maxTopDockW = Math.max(Math.min(restW, 160), Math.min(width - 2 * root.sideMargin, Math.round(restW * 0.80)));
        const requestedTopW = Number(topDockWidth) > 0 ? Number(topDockWidth) : maxTopDockW;
        const topW = hasTop
            ? Math.round(Math.min(maxTopDockW, Math.max(Math.min(maxTopDockW, 120), requestedTopW)))
            : 0;
        const topRestX = Math.round(restX + (restW - topW) / 2);
        const topRestY = Math.round(restY - restBezel - topH);
        const topClosedY = -topH - 12;

        const sideTopFloor = hasTop ? Math.max(root.topMargin, topRestY + topH + 2) : root.topMargin;
        const sideBottomCeil = hasBottom ? Math.min(height - root.topMargin, dockRestY - 2) : (height - root.topMargin);
        const sideVertAvail = Math.max(44, sideBottomCeil - sideTopFloor);
        const maxSideDockH = Math.max(Math.min(sideVertAvail, 44), Math.min(sideVertAvail, Math.round(restH * 0.80)));
        const minSideDockH = Math.min(maxSideDockH, 44);
        const leftH = hasLeft
            ? Math.round(Math.max(minSideDockH, Math.min(maxSideDockH, Number(leftDockHeight))))
            : 0;
        const leftRestX = Math.round(restX - restBezel - leftW);
        const leftClosedX = -leftW - 12;
        const leftDockY = hasLeft
            ? Math.round(Math.max(sideTopFloor, Math.min(sideBottomCeil - leftH, restY + (restH - leftH) / 2)))
            : Math.round(height / 2);

        const rightH = hasRight
            ? Math.round(Math.max(minSideDockH, Math.min(maxSideDockH, Number(rightDockHeight))))
            : 0;
        const rightRestX = Math.round(restX + restW + restBezel);
        const rightClosedX = width + 12;
        const rightDockY = hasRight
            ? Math.round(Math.max(sideTopFloor, Math.min(sideBottomCeil - rightH, restY + (restH - rightH) / 2)))
            : Math.round(height / 2);

        const computed = {
            restBezel, hasBottom, dockW, dockH, dockRestX, dockRestY, dockClosedY,
            hasTop, topW, topH, topRestX, topRestY, topClosedY,
            hasLeft, leftW, leftH, leftRestX, leftClosedX, leftDockY,
            hasRight, rightW, rightH, rightRestX, rightClosedX, rightDockY,
            sRest, restX, restY
        };
        cache.entries[key] = computed;
        cache.keys.push(key);
        if (cache.keys.length > 16) {
            const oldest = cache.keys.shift();
            delete cache.entries[oldest];
        }
        return computed;
    }

    function cardForGeometry(
        w: real,
        h: real,
        mode: string,
        rawProgress: real,
        dockWidth: real,
        dockHeight: real,
        leftDockWidth = 0,
        leftDockHeight = 0,
        rightDockWidth = 0,
        rightDockHeight = 0,
        leftProgress = -1,
        rightProgress = -1,
        topDockWidth = 0,
        topDockHeight = 0,
        topProgress = -1
    ): var {
        const width = Math.max(0, Number(w) || 0);
        const height = Math.max(0, Number(h) || 0);
        const fallbackDockW = Math.min(Math.max(240, Math.round(width * 0.80)), 960);
        const p = Math.max(0, Math.min(1, Number(rawProgress) || 0));
        if (width <= 0 || height <= 0 || !(p > 0.0001)) {
            return {
                active: false,
                mode: "",
                p: 0,
                s: 1,
                rest: 1,
                x: 0,
                y: 0,
                width: width,
                height: height,
                right: width,
                bottom: height,
                cornerRadius: 0,
                bezel: 0,
                dockRadius: root.configuredDockRadius,
                dockX: Math.round((width - fallbackDockW) / 2),
                dockY: height + 12,
                dockWidth: fallbackDockW,
                dockHeight: 0,
                dockBottom: height + 12,
                topDockX: Math.round((width - fallbackDockW) / 2),
                topDockY: -12,
                topDockWidth: 0,
                topDockHeight: 0,
                topProgress: 0,
                leftDockX: -12,
                leftDockY: Math.round(height / 2),
                leftDockWidth: 0,
                leftDockHeight: 0,
                leftProgress: 0,
                rightDockX: width + 12,
                rightDockY: Math.round(height / 2),
                rightDockWidth: 0,
                rightDockHeight: 0,
                rightProgress: 0
            };
        }

        const g = root._computeRestGeometry(width, height, dockWidth, dockHeight, leftDockWidth, leftDockHeight, rightDockWidth, rightDockHeight, topDockWidth, topDockHeight, mode);
        const lp = Number(leftProgress) >= 0 ? Math.max(0, Math.min(1, Number(leftProgress) || 0)) : p;
        const rp = Number(rightProgress) >= 0 ? Math.max(0, Math.min(1, Number(rightProgress) || 0)) : p;
        const tp = Number(topProgress) >= 0 ? Math.max(0, Math.min(1, Number(topProgress) || 0)) : p;
        const bezel = g.restBezel * p;
        const cornerRadius = 14 * p;

        let effSRest = g.sRest;
        let effRestX = g.restX;
        let effRestY = g.restY;
        let effDockW = g.dockW;
        let effDockRestX = g.dockRestX;
        let effDockRestY = g.dockRestY;
        if (String(mode ?? "") === "widgets" && g.hasRight && rp < 0.9999) {
            const gBase = root._computeRestGeometry(width, height, dockWidth, dockHeight, 0, 0, 0, 0, topDockWidth, topDockHeight, mode);
            effSRest = gBase.sRest + (g.sRest - gBase.sRest) * rp;
            effRestX = gBase.restX + (g.restX - gBase.restX) * rp;
            effRestY = gBase.restY + (g.restY - gBase.restY) * rp;
            effDockW = Math.round(gBase.dockW + (g.dockW - gBase.dockW) * rp);
            effDockRestX = Math.round(gBase.dockRestX + (g.dockRestX - gBase.dockRestX) * rp);
            effDockRestY = Math.round(gBase.dockRestY + (g.dockRestY - gBase.dockRestY) * rp);
        }

        const s = 1 + (effSRest - 1) * p;
        const x = effRestX * p;
        const y = effRestY * p;
        const stageW = width * s;
        const stageH = height * s;
        const right = x + stageW;
        const bottom = y + stageH;

        const dockY = g.hasBottom ? Math.round(g.dockClosedY + (effDockRestY - g.dockClosedY) * p) : g.dockClosedY;
        const topDockY = g.hasTop && tp > 0.0001
            ? Math.round(g.topClosedY + (g.topRestY - g.topClosedY) * tp)
            : g.topClosedY;
        const leftDockX = g.hasLeft && lp > 0.0001
            ? Math.round(g.leftClosedX + (g.leftRestX - g.leftClosedX) * lp)
            : g.leftClosedX;
        const rightDockX = g.hasRight && rp > 0.0001
            ? Math.round(g.rightClosedX + (g.rightRestX - g.rightClosedX) * rp)
            : g.rightClosedX;

        return {
            active: true,
            mode: String(mode ?? ""),
            p: p,
            s: s,
            rest: effSRest,
            x: x,
            y: y,
            width: stageW,
            height: stageH,
            right: right,
            bottom: bottom,
            cornerRadius: cornerRadius,
            bezel: bezel,
            dockRadius: root.configuredDockRadius,
            dockX: effDockRestX,
            dockY: dockY,
            dockWidth: effDockW,
            dockHeight: g.dockH,
            dockBottom: dockY + g.dockH,
            topDockX: g.topRestX,
            topDockY: topDockY,
            topDockWidth: g.topW,
            topDockHeight: g.topH,
            topProgress: tp,
            leftDockX: leftDockX,
            leftDockY: g.leftDockY,
            leftDockWidth: g.leftW,
            leftDockHeight: g.leftH,
            leftProgress: lp,
            rightDockX: rightDockX,
            rightDockY: g.rightDockY,
            rightDockWidth: g.rightW,
            rightDockHeight: g.rightH,
            rightProgress: rp
        };
    }

    function cardFor(output: string, w: real, h: real): var {
        const stage = output ? root.stages[output] : null;
        if (!stage)
            return root.cardForGeometry(w, h, "", 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0);
        const target = root.cardForGeometry(
            w,
            h,
            stage.mode,
            stage.progress,
            stage.dockWidth,
            stage.dockHeight,
            stage.leftDockWidth ?? 0,
            stage.leftDockHeight ?? 0,
            stage.rightDockWidth ?? 0,
            stage.rightDockHeight ?? 0,
            stage.leftProgress ?? -1,
            stage.rightProgress ?? -1,
            stage.topDockWidth ?? 0,
            stage.topDockHeight ?? 0,
            stage.topProgress ?? -1
        );
        if (stage.progress >= 0.99 && root._layoutMorphT < 0.9999 && root._layoutMorphFrom[output]) {
            const fromCard = root._evalMorphSnapshot(root._layoutMorphFrom[output], w, h, 0);
            if (fromCard) {
                const t = Math.max(0, Math.min(1, root._layoutMorphT));
                const s = fromCard.s + (target.s - fromCard.s) * t;
                const x = fromCard.x + (target.x - fromCard.x) * t;
                const y = fromCard.y + (target.y - fromCard.y) * t;
                const stageW = w * s;
                const stageH = h * s;
                const right = x + stageW;
                const bottom = y + stageH;
                const dockW = (target.dockWidth > 0 && fromCard.dockWidth > 0 && Math.abs(target.dockHeight - fromCard.dockHeight) <= 12)
                    ? Math.round(fromCard.dockWidth + (target.dockWidth - fromCard.dockWidth) * t)
                    : target.dockWidth;
                const topW = (target.topDockWidth > 0 && fromCard.topDockWidth > 0 && Math.abs(target.topDockHeight - fromCard.topDockHeight) <= 12)
                    ? Math.round(fromCard.topDockWidth + (target.topDockWidth - fromCard.topDockWidth) * t)
                    : target.topDockWidth;
                const leftH = (target.leftDockHeight > 0 && fromCard.leftDockHeight > 0 && Math.abs(target.leftDockWidth - fromCard.leftDockWidth) <= 12)
                    ? Math.round(fromCard.leftDockHeight + (target.leftDockHeight - fromCard.leftDockHeight) * t)
                    : target.leftDockHeight;
                const rightH = (target.rightDockHeight > 0 && fromCard.rightDockHeight > 0 && Math.abs(target.rightDockWidth - fromCard.rightDockWidth) <= 12)
                    ? Math.round(fromCard.rightDockHeight + (target.rightDockHeight - fromCard.rightDockHeight) * t)
                    : target.rightDockHeight;
                const minEdgeX = Math.min(target.dockX, target.topDockX, target.leftDockX, root.topMargin);
                const safeMinX = Math.max(0, Math.min(root.topMargin, minEdgeX));
                const minEdgeY = Math.min(target.topDockY, root.topMargin);
                const safeMinY = Math.max(0, minEdgeY);
                const dockX = target.dockHeight > 0
                    ? Math.round(Math.max(safeMinX, Math.min(Math.max(target.dockX, w - safeMinX - dockW), x + (stageW - dockW) / 2)))
                    : Math.round(x + (stageW - dockW) / 2);
                const dockY = target.dockHeight > 0
                    ? Math.round(Math.max(0, Math.min(Math.max(target.dockY, h - root.topMargin - target.dockHeight), bottom + target.bezel)))
                    : target.dockY;
                const topDockX = target.topDockHeight > 0
                    ? Math.round(Math.max(safeMinX, Math.min(Math.max(target.topDockX, w - safeMinX - topW), x + (stageW - topW) / 2)))
                    : Math.round(x + (stageW - topW) / 2);
                const topDockY = target.topDockHeight > 0
                    ? Math.round(Math.max(safeMinY, Math.min(h - safeMinY - target.topDockHeight, y - target.bezel - target.topDockHeight)))
                    : target.topDockY;
                const leftDockX = target.leftDockWidth > 0
                    ? Math.round(Math.max(safeMinX, Math.min(w - safeMinX - target.leftDockWidth, x - target.bezel - target.leftDockWidth)))
                    : target.leftDockX;
                const leftDockY = target.leftDockHeight > 0
                    ? Math.round(Math.max(root.topMargin, Math.min(h - root.topMargin - leftH, y + (stageH - leftH) / 2)))
                    : target.leftDockY;
                const rightDockX = target.rightDockWidth > 0
                    ? Math.round(Math.max(0, Math.min(Math.max(target.rightDockX, w - root.topMargin - target.rightDockWidth), right + target.bezel)))
                    : target.rightDockX;
                const rightDockY = target.rightDockHeight > 0
                    ? Math.round(Math.max(root.topMargin, Math.min(h - root.topMargin - rightH, y + (stageH - rightH) / 2)))
                    : target.rightDockY;
                return Object.assign({}, target, {
                    s: s,
                    x: x,
                    y: y,
                    width: stageW,
                    height: stageH,
                    right: right,
                    bottom: bottom,
                    dockX: dockX,
                    dockY: dockY,
                    dockWidth: dockW,
                    dockBottom: dockY + target.dockHeight,
                    topDockX: topDockX,
                    topDockY: topDockY,
                    topDockWidth: topW,
                    leftDockX: leftDockX,
                    leftDockY: leftDockY,
                    leftDockHeight: leftH,
                    rightDockX: rightDockX,
                    rightDockY: rightDockY,
                    rightDockHeight: rightH
                });
            }
        }
        return target;
    }

    // ── Temporary Niri empty-workspace parking while arranging desktop/edges ──
    property int parkedFrom: -1
    property int parkedOn: -1
    property string parkedOutput: ""

    Connections {
        target: NiriService
        enabled: CompositorService.isNiri && root.parkedOn >= 0
        function onAllWorkspacesChanged(): void {
            if (root.parkedOn < 0 || root.parkedOutput.length === 0)
                return;
            const active = (NiriService.allWorkspaces ?? []).find(ws => ws?.is_active && ws?.output === root.parkedOutput);
            if (active && active.id !== root.parkedFrom && active.id !== root.parkedOn) {
                root.parkedFrom = -1;
                root.parkedOn = -1;
                root.parkedOutput = "";
            }
        }
    }

    function park(output: string): void {
        if (!root.stageEnabled || !root.parkEmptyWorkspace || !output || !CompositorService.isNiri || root.parkedFrom >= 0)
            return;
        const spaces = (NiriService.allWorkspaces ?? []).filter(ws => ws?.output === output);
        const active = spaces.find(ws => ws?.is_active);
        if (!active)
            return;
        const windows = Array.isArray(NiriService.windows) ? NiriService.windows : [];
        const hasApps = (active.active_window_id !== null && active.active_window_id !== undefined)
            || windows.some(win => win?.workspace_id === active.id);
        if (!hasApps)
            return;
        const dynamicCount = Boolean(Config.options?.bar?.workspaces?.dynamicCount ?? false);
        const shown = Math.max(1, Number(Config.options?.bar?.workspaces?.shown ?? 5));
        const activeIdx = Number(active.idx ?? 0);
        const empty = spaces
            .filter(ws => ws.id !== active.id
                && (ws.active_window_id === null || ws.active_window_id === undefined)
                && !windows.some(win => win?.workspace_id === ws.id))
            .sort((a, b) => {
                const aIdx = Number(a.idx ?? 0);
                const bIdx = Number(b.idx ?? 0);
                const aInStrip = (dynamicCount || aIdx <= shown) ? 0 : 1;
                const bInStrip = (dynamicCount || bIdx <= shown) ? 0 : 1;
                if (aInStrip !== bInStrip)
                    return aInStrip - bInStrip;
                const aNamed = a.name ? 0 : 1;
                const bNamed = b.name ? 0 : 1;
                if (aNamed !== bNamed)
                    return aNamed - bNamed;
                const aDist = Math.abs(aIdx - activeIdx);
                const bDist = Math.abs(bIdx - activeIdx);
                if (aDist !== bDist)
                    return aDist - bDist;
                if ((aIdx > activeIdx) !== (bIdx > activeIdx))
                    return aIdx > activeIdx ? -1 : 1;
                return aIdx - bIdx;
            })[0];
        if (!empty || empty.id === undefined)
            return;
        root.parkedFrom = active.id;
        root.parkedOn = empty.id;
        root.parkedOutput = output;
        NiriService.switchToWorkspaceById(empty.id);
    }

    function unpark(): void {
        const from = root.parkedFrom;
        const on = root.parkedOn;
        const output = root.parkedOutput;
        root.parkedFrom = -1;
        root.parkedOn = -1;
        root.parkedOutput = "";
        if (from < 0 || !CompositorService.isNiri)
            return;
        const active = (NiriService.allWorkspaces ?? []).find(ws => ws?.is_active && ws?.output === output);
        if (active && active.id === on)
            NiriService.switchToWorkspaceById(from);
    }
}
