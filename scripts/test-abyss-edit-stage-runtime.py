#!/usr/bin/env python3
"""Native Quickshell runtime verification for the Abyss Desktop Edit Stage:
1. Entering Widgets, Abyss Layout, Dashboard Layout, or Settings Layout Edit Mode
   shrinks the Desktop Stage into a centered proportional card (`s <= 0.83`).
2. Abyss Screen Edges (`AbyssField` + `AbyssBar` + `AbyssEdgeEditor` + panels)
   scale and translate together with the shrunk Desktop Stage.
3. The 2-tier Customization Control Dock mounts OUTSIDE and IMMEDIATELY BELOW
   the shrunk Desktop Stage at 1:1 UI scale, welded via `AbyssEditStageFrame`.
4. Exiting Edit Mode restores full 1:1 desktop geometry cleanly.
"""

from pathlib import Path
import os
import shutil
import subprocess
import tempfile
import sys as _silent_sys
if os.environ.get("ALIS_SILENT_TEST_MODE") != "1":
    raise SystemExit(subprocess.call([_silent_sys.executable, str(Path(__file__).resolve().parent / "native_test_session.py"), "--", _silent_sys.executable, __file__, *_silent_sys.argv[1:]]))

REPO = Path(__file__).resolve().parents[1]
if not shutil.which("qs") or not os.environ.get("WAYLAND_DISPLAY"):
    print("SKIP: native Abyss edit stage runtime (Quickshell/Wayland unavailable)")
    raise SystemExit(0)

QML = r'''
import QtQuick
import QtQuick.Window
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss
import qs.modules.abyss.bar
import qs.modules.abyss.looks
import qs.modules.background.widgets

ShellRoot {
    id: root
    property int step: 0
    property bool failed: false
    property real widgetsBottomW: 0
    property real widgetsBottomH: 0
    property real widgetsRightW: 0
    property real widgetsRightH: 0
    property bool _popupsTabReady: false

    function check(ok, msg): bool {
        if (ok)
            return true;
        console.error("STAGE_EDIT_FAIL:", msg);
        root.failed = true;
        Qt.quit();
        return false;
    }

    function findByObjectName(item, targetName) {
        if (!item)
            return null;
        if (item.objectName === targetName)
            return item;
        const kids = item.children ?? [];
        for (let i = 0; i < kids.length; ++i) {
            const found = findByObjectName(kids[i], targetName);
            if (found)
                return found;
        }
        return null;
    }

    QtObject {
        id: widgetWindowContext
        readonly property string screenName: Quickshell.screens[0]?.name ?? "STAGE_TEST"
    }

    QtObject {
        id: mockManager
        property bool shown: false
        property Item externalDockParent: null
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 1600
        implicitHeight: 900
        color: "#060d10"

        readonly property string outputName: Quickshell.screens[0]?.name ?? "STAGE_TEST"
        readonly property bool presented: true
        readonly property var nativeInsets: ({ left: 16, top: 48, right: 16, bottom: 16 })
        function bodyInsets(edge, along, span) { return nativeInsets; }

        readonly property bool desktopEditStageActive: GlobalStates.desktopEditMode
            && GlobalStates.desktopEditTargetOutput === outputName
        readonly property bool editorOpen: GlobalStates.abyssEditing
            && GlobalStates.abyssEditorTargetOutput === outputName
        readonly property bool dashboardStageEditing: dashboardBody.open
            && ((dashboardBody.contentItem.item?.editMode ?? false)
                || (dashboardBody.contentItem.item?.tabNamingActive ?? false))
        readonly property bool settingsStageEditing: settingsBody.open
            && (settingsBody.contentItem.item?.editMode ?? false)
        readonly property bool widgetStageEditing: GlobalStates.widgetEditMode
        readonly property bool wallpaperStageEditing: GlobalStates.wallpaperLauncherOpen
            && DesktopEditStage.wallpaperStageEnabled

        readonly property string editStageMode: !DesktopEditStage.stageEnabled ? ""
            : desktopEditStageActive ? "desktop"
            : editorOpen ? "abyss"
            : settingsStageEditing ? "settings"
            : dashboardStageEditing ? "dashboard"
            : widgetStageEditing ? "widgets"
            : wallpaperStageEditing ? "wallpaper"
            : ""
        property string retainedEditStageMode: ""
        readonly property string displayEditStageMode: editStageMode.length > 0
            ? editStageMode : retainedEditStageMode
        readonly property var externalWidgetEditor: GlobalStates.desktopWidgetEditors[outputName] ?? null

        readonly property real stageDockW: (displayEditStageMode === "desktop" || displayEditStageMode === "abyss") ? editor.desiredDockWidth
            : displayEditStageMode === "widgets" ? (externalWidgetEditor?.desiredDockWidth ?? 960)
            : displayEditStageMode === "dashboard" ? (dashboardBody.contentItem.item?.editDockWidth ?? 940)
            : displayEditStageMode === "settings" ? (settingsBody.contentItem.item?.editDockWidth ?? 960)
            : displayEditStageMode === "wallpaper" ? 0
            : 960
        readonly property real stageDockH: (displayEditStageMode === "desktop" || displayEditStageMode === "abyss") ? editor.desiredDockHeight
            : displayEditStageMode === "widgets" ? (externalWidgetEditor?.desiredDockHeight ?? 168)
            : displayEditStageMode === "dashboard" ? (dashboardBody.contentItem.item?.editDockHeight ?? 168)
            : displayEditStageMode === "settings" ? (settingsBody.contentItem.item?.editDockHeight ?? 168)
            : displayEditStageMode === "wallpaper" ? 0
            : 168
        readonly property real stageTopW: (displayEditStageMode === "desktop" && DesktopEditStage.wallpaperStageEnabled) || displayEditStageMode === "wallpaper"
            ? (stageWallpaperLoader.item?.desiredDockWidth ?? (GlobalStates.stageTopDockExpanded ? 980 : 420))
            : 0
        readonly property real stageTopH: (displayEditStageMode === "desktop" && DesktopEditStage.wallpaperStageEnabled) || displayEditStageMode === "wallpaper"
            ? (stageWallpaperLoader.item?.desiredDockHeight ?? (GlobalStates.stageTopDockExpanded ? 182 : 58))
            : 0

        readonly property real rawStageLeftW: displayEditStageMode === "desktop"
            ? (externalWidgetEditor?.desiredLeftDockWidth ?? (GlobalStates.stageLeftDockExpanded ? 296 : 44))
            : displayEditStageMode === "abyss" ? editor.desiredLeftDockWidth
            : displayEditStageMode === "dashboard" ? (dashboardBody.contentItem.item?.editLeftDockWidth ?? 0)
            : 0
        readonly property real rawStageLeftH: displayEditStageMode === "desktop"
            ? (externalWidgetEditor?.desiredLeftDockHeight ?? (GlobalStates.stageLeftDockExpanded ? 560 : 116))
            : displayEditStageMode === "abyss" ? editor.desiredLeftDockHeight
            : displayEditStageMode === "dashboard" ? (dashboardBody.contentItem.item?.editLeftDockHeight ?? 0)
            : 0
        readonly property real rawStageRightW: (displayEditStageMode === "desktop" || displayEditStageMode === "abyss") ? editor.desiredRightDockWidth
            : displayEditStageMode === "widgets" ? (externalWidgetEditor?.desiredRightDockWidth ?? 248)
            : displayEditStageMode === "dashboard" ? (dashboardBody.contentItem.item?.editRightDockWidth ?? 0)
            : 0
        readonly property real rawStageRightH: (displayEditStageMode === "desktop" || displayEditStageMode === "abyss") ? editor.desiredRightDockHeight
            : displayEditStageMode === "widgets" ? (externalWidgetEditor?.desiredRightDockHeight ?? 460)
            : displayEditStageMode === "dashboard" ? (dashboardBody.contentItem.item?.editRightDockHeight ?? 0)
            : 0

        readonly property string selectedDesktopWidgetKeyOnOutput: {
            const raw = String(GlobalStates.selectedDesktopWidget ?? "").trim();
            if (raw.length === 0)
                return "";
            const sep = raw.indexOf("::");
            if (sep < 0)
                return raw;
            const targetOut = raw.slice(0, sep);
            if (targetOut.length > 0 && targetOut !== outputName)
                return "";
            return raw.slice(sep + 2);
        }
        readonly property bool widgetManagerRightOpen: editStageMode === "widgets"
            && selectedDesktopWidgetKeyOnOutput.length > 0

        function syncStage(): void {
            if (editStageMode.length > 0) {
                retainedEditStageMode = editStageMode;
                const hasTop = (editStageMode === "desktop" && DesktopEditStage.wallpaperStageEnabled)
                    || editStageMode === "wallpaper";
                const hasBottom = editStageMode !== "wallpaper";
                const hasLeft = editStageMode === "desktop"
                    || (editStageMode === "dashboard" && rawStageLeftW > 36);
                const hasRight = editStageMode === "desktop"
                    || editStageMode === "abyss"
                    || widgetManagerRightOpen
                    || (editStageMode === "dashboard" && rawStageRightW > 36);
                DesktopEditStage.setStage(
                    outputName,
                    editStageMode,
                    1.0,
                    hasBottom ? stageDockW : 0,
                    hasBottom ? stageDockH : 0,
                    hasLeft ? rawStageLeftW : 0,
                    hasLeft ? rawStageLeftH : 0,
                    hasRight ? rawStageRightW : 0,
                    hasRight ? rawStageRightH : 0,
                    hasLeft ? 1.0 : 0.0,
                    hasRight ? 1.0 : 0.0,
                    hasTop ? stageTopW : 0,
                    hasTop ? stageTopH : 0,
                    hasTop ? 1.0 : 0.0
                );
            } else {
                DesktopEditStage.clearStage(outputName);
                retainedEditStageMode = "";
            }
        }

        onWidgetManagerRightOpenChanged: if (editStageMode.length > 0) syncStage()

        Connections {
            target: win.externalWidgetEditor
            function onManagerShownChanged() { win.syncStage(); }
        }

        onEditStageModeChanged: syncStage()
        onStageDockWChanged: if (editStageMode.length > 0) syncStage()
        onStageDockHChanged: if (editStageMode.length > 0) syncStage()
        onStageTopWChanged: if (editStageMode.length > 0) syncStage()
        onStageTopHChanged: if (editStageMode.length > 0) syncStage()
        onRawStageLeftWChanged: if (editStageMode.length > 0) syncStage()
        onRawStageLeftHChanged: if (editStageMode.length > 0) syncStage()
        onRawStageRightWChanged: if (editStageMode.length > 0) syncStage()
        onRawStageRightHChanged: if (editStageMode.length > 0) syncStage()
        Component.onCompleted: DesktopEditStage.setHost(outputName, true)

        readonly property var editCard: DesktopEditStage.cardFor(outputName, width, height)
        readonly property bool editStageVisible: editCard.p > 0.001

        readonly property Item stageAbyssDockHost: DesktopEditStage.stageEnabled ? stageAbyssDockContainer : null
        readonly property Item stageDashboardDockHost: DesktopEditStage.stageEnabled ? stageDashboardDockContainer : null
        readonly property Item stageLeftDashboardDockHost: DesktopEditStage.stageEnabled ? stageLeftDashboardDockContainer : null
        readonly property Item stageRightDashboardDockHost: DesktopEditStage.stageEnabled ? stageRightDashboardDockContainer : null
        readonly property Item stageSettingsDockHost: DesktopEditStage.stageEnabled ? stageSettingsDockContainer : null

        Item {
            id: backgroundDesktopStage
            objectName: "backgroundDesktopStage"
            width: win.width
            height: win.height
            transform: [
                Scale { xScale: win.editCard.s; yScale: win.editCard.s },
                Translate { x: win.editCard.x; y: win.editCard.y }
            ]

            Item {
                id: safeBounds
                anchors.fill: parent
                readonly property real safeLeft: 16
                readonly property real safeTop: 48
                readonly property real safeRight: width - 16
                readonly property real safeBottom: height - 16
                readonly property real safeWidth: safeRight - safeLeft
                readonly property real safeHeight: safeBottom - safeTop
            }

            DesktopWidgetEditToolbar {
                id: widgetToolbar
                windowContext: widgetWindowContext
                safeBounds: safeBounds
                manager: mockManager
                fallbackParent: safeBounds
            }
        }

        AbyssSurfaceController {
            id: liquid
            outputName: win.outputName
            outputWidth: win.width
            outputHeight: win.height
            presented: true
            presentationItem: field
            edgeInsets: win.nativeInsets
        }

        Item {
            id: abyssDesktopStage
            objectName: "abyssDesktopStage"
            width: win.width
            height: win.height
            transform: [
                Scale { xScale: win.editCard.s; yScale: win.editCard.s },
                Translate { x: win.editCard.x; y: win.editCard.y }
            ]

            AbyssEdgeEditor {
                id: editor
                anchors.fill: parent
                visible: win.editorOpen
                outputName: win.outputName
                moduleLayer: bar
                controller: liquid
                edgeInsets: win.nativeInsets
                stageCardScale: win.editCard.s
                stageCardX: win.editCard.x
                stageCardY: win.editCard.y
                externalDockParent: DesktopEditStage.stageEnabled ? stageAbyssDockContainer : null
                externalLeftDockParent: DesktopEditStage.stageEnabled ? stageLeftAbyssDockContainer : null
                externalRightDockParent: DesktopEditStage.stageEnabled ? stageRightAbyssDockContainer : null
            }

            AbyssBar {
                id: bar
                anchors.fill: parent
                outputName: win.outputName
                edge: "top"
                liquidController: liquid
                basePaintInsets: win.nativeInsets
                editing: editor.visible || win.widgetStageEditing
                draftPlacements: editor.visible ? editor.draft : null
                draftOptions: editor.visible ? editor.draftOptions : null
            }

            AbyssBodyHost {
                id: widgetEditorBody
                identity: "widgetEditor"
                controller: liquid
                anchors.fill: parent
                outputName: win.outputName
                embeddedItem: GlobalStates.desktopWidgetEditors[win.outputName] ?? null
                open: embeddedItem !== null && GlobalStates.widgetEditMode && !DesktopEditStage.hosted(win.outputName)
            }

            AbyssBodyHost {
                id: auxBody
                stableContentSize: true
                warmContent: true
                retainAfterFirstOpen: true
                identity: "aux"
                controller: liquid
                anchors.fill: parent
                edge: "bottom"
                outputName: win.outputName
                open: false
                largeSurface: true
                edgeInsets: win.nativeInsets
                span: win.width * 0.72 + 40
                along: (win.width - span) / 2
                depth: win.height * 0.72 + 40
                source: "content/AbyssOverviewContent.qml"
            }

            AbyssBodyHost {
                id: dashboardBody
                stableContentSize: true
                identity: "dashboard"
                controller: liquid
                anchors.fill: parent
                edge: "bottom"
                outputName: win.outputName
                open: GlobalStates.dashboardOpen
                largeSurface: true
                edgeInsets: win.nativeInsets
                span: win.width * 0.72 + 40
                along: (win.width - span) / 2
                depth: win.height * 0.72 + 40
                source: "content/AbyssDashboardContent.qml"
            }

            AbyssBodyHost {
                id: settingsBody
                stableContentSize: true
                identity: "settings"
                controller: liquid
                anchors.fill: parent
                edge: "bottom"
                outputName: win.outputName
                open: GlobalStates.settingsOverlayOpen
                largeSurface: true
                edgeInsets: win.nativeInsets
                span: Math.min(1400, win.width * 0.88)
                along: (win.width - span) / 2
                depth: Math.min(820, win.height * 0.88)
                source: "content/AbyssSettingsContent.qml"
            }

            AbyssBodyHost {
                id: wallpaperBody
                stableContentSize: true
                identity: "wallpaper"
                controller: liquid
                anchors.fill: parent
                edge: "bottom"
                outputName: win.outputName
                open: GlobalStates.wallpaperLauncherOpen && !DesktopEditStage.wallpaperStageEnabled
                edgeInsets: win.nativeInsets
                span: Math.min(1080, win.width * 0.92)
                along: (win.width - span) / 2
                depth: 180
                minimumSpan: 420
                minimumDepth: 120
                source: "content/AbyssWallpaperContent.qml"
            }

            AbyssField {
                id: field
                z: -1
                anchors.fill: parent
                outputName: win.outputName
                edgeInsets: win.nativeInsets
                records: liquid.records
            }
        }

        AbyssEditStageFrame {
            id: editStageFrame
            objectName: "abyssEditStageFrame"
            z: 500
            anchors.fill: parent
            card: win.editCard
        }

        Item {
            id: stageTopEditDock
            objectName: "abyssStageTopEditDock"
            z: 505
            visible: win.editStageVisible && win.editCard.topDockWidth > 0 && win.editCard.topDockHeight > 0 && win.editCard.topProgress > 0.001
            x: win.editCard.topDockX
            y: win.editCard.topDockY
            width: win.editCard.topDockWidth
            height: win.editCard.topDockHeight
            clip: true

            Item {
                id: stageWallpaperDockContainer
                anchors.fill: parent
                visible: (win.displayEditStageMode === "desktop" || win.displayEditStageMode === "wallpaper") && stageTopEditDock.visible
                Loader {
                    id: stageWallpaperLoader
                    anchors.fill: parent
                    active: DesktopEditStage.wallpaperStageEnabled
                        && (win.wallpaperStageEditing || ((win.displayEditStageMode === "wallpaper" || win.displayEditStageMode === "desktop") && win.editStageVisible))
                    source: "modules/abyss/content/AbyssWallpaperContent.qml"
                    onLoaded: {
                        if (item) {
                            item.embedded = true;
                            item.dockEdge = "top";
                            item.outputName = Qt.binding(() => win.outputName);
                        }
                    }
                }
            }
        }

        Item {
            id: stageLeftEditDock
            objectName: "abyssStageLeftEditDock"
            z: 505
            visible: win.editStageVisible && win.editCard.leftDockWidth > 0 && win.editCard.leftProgress > 0.001
            x: win.editCard.leftDockX
            y: win.editCard.leftDockY
            width: win.editCard.leftDockWidth
            height: win.editCard.leftDockHeight
            clip: true
            Item {
                id: stageLeftAbyssDockContainer
                anchors.fill: parent
                visible: win.displayEditStageMode === "abyss" && stageLeftEditDock.visible
            }
            Item {
                id: stageLeftWidgetDockContainer
                anchors.fill: parent
                visible: win.displayEditStageMode === "desktop" && stageLeftEditDock.visible
                QtObject {
                    id: stageLeftWidgetDockAdapter
                    readonly property real padding: 4
                    readonly property Item contentParent: stageLeftWidgetDockContainer
                    readonly property bool visualResident: stageLeftWidgetDockContainer.visible
                    readonly property var editorWorkArea: ({
                        left: 0,
                        top: 0,
                        right: Math.max(1, stageLeftWidgetDockContainer.width),
                        bottom: Math.max(1, stageLeftWidgetDockContainer.height)
                    })
                    readonly property var targetRecord: ({
                        content: Qt.rect(0, 0, Math.max(1, stageLeftWidgetDockContainer.width), Math.max(1, stageLeftWidgetDockContainer.height))
                    })
                }
                Binding {
                    target: win.externalWidgetEditor
                    property: "abyssLeftHost"
                    value: stageLeftWidgetDockAdapter
                    when: win.externalWidgetEditor !== null && DesktopEditStage.hosted(win.outputName) && win.displayEditStageMode === "desktop"
                    restoreMode: Binding.RestoreBindingOrValue
                }
            }
            Item {
                id: stageLeftDashboardDockContainer
                anchors.fill: parent
                visible: win.displayEditStageMode === "dashboard" && stageLeftEditDock.visible
            }
        }

        Item {
            id: stageRightEditDock
            objectName: "abyssStageRightEditDock"
            z: 505
            visible: win.editStageVisible && win.editCard.rightDockWidth > 0 && win.editCard.rightProgress > 0.001
            x: win.editCard.rightDockX
            y: win.editCard.rightDockY
            width: win.editCard.rightDockWidth
            height: win.editCard.rightDockHeight
            clip: true
            Item {
                id: stageRightAbyssDockContainer
                anchors.fill: parent
                visible: (win.displayEditStageMode === "abyss" || win.displayEditStageMode === "desktop") && stageRightEditDock.visible
            }
            Item {
                id: stageRightDashboardDockContainer
                anchors.fill: parent
                visible: win.displayEditStageMode === "dashboard" && stageRightEditDock.visible
            }
            Item {
                id: stageRightWidgetManagerContainer
                anchors.fill: parent
                visible: win.displayEditStageMode === "widgets" && stageRightEditDock.visible
                Binding {
                    target: win.externalWidgetEditor
                    property: "abyssRightHost"
                    value: stageRightWidgetManagerContainer
                    when: win.externalWidgetEditor !== null && DesktopEditStage.hosted(win.outputName) && win.displayEditStageMode === "widgets"
                    restoreMode: Binding.RestoreBindingOrValue
                }
            }
        }

        Item {
            id: stageEditDock
            objectName: "abyssStageEditDock"
            z: 505
            visible: win.editStageVisible && win.editCard.dockWidth > 0 && win.editCard.dockHeight > 0
            x: win.editCard.dockX
            y: win.editCard.dockY
            width: win.editCard.dockWidth
            height: win.editCard.dockHeight
            clip: true

            Item {
                id: stageAbyssDockContainer
                anchors.fill: parent
                visible: (win.displayEditStageMode === "abyss" || win.displayEditStageMode === "desktop") && stageEditDock.visible
            }
            Item {
                id: stageWidgetDockContainer
                anchors.fill: parent
                visible: win.displayEditStageMode === "widgets" && stageEditDock.visible
                QtObject {
                    id: stageWidgetDockAdapter
                    readonly property real padding: 4
                    readonly property Item contentParent: stageWidgetDockContainer
                    readonly property bool visualResident: stageWidgetDockContainer.visible
                    readonly property var editorWorkArea: ({
                        left: 0,
                        top: 0,
                        right: Math.max(1, stageWidgetDockContainer.width),
                        bottom: Math.max(1, stageWidgetDockContainer.height)
                    })
                    readonly property var targetRecord: ({
                        content: Qt.rect(0, 0, Math.max(1, stageWidgetDockContainer.width), Math.max(1, stageWidgetDockContainer.height))
                    })
                }
                Binding {
                    target: win.externalWidgetEditor
                    property: "abyssHost"
                    value: stageWidgetDockAdapter
                    when: win.externalWidgetEditor !== null && DesktopEditStage.hosted(win.outputName) && win.displayEditStageMode === "widgets"
                    restoreMode: Binding.RestoreBindingOrValue
                }
            }
            Item {
                id: stageDashboardDockContainer
                anchors.fill: parent
                visible: win.displayEditStageMode === "dashboard" && stageEditDock.visible
            }
            Item {
                id: stageSettingsDockContainer
                anchors.fill: parent
                visible: win.displayEditStageMode === "settings" && stageEditDock.visible
            }
        }
    }

    function assertStageAndOuterDock(modeLabel, dockItem): bool {
        const card = win.editCard;
        if (!root.check(card.active && card.p === 1, modeLabel + ": editCard active"))
            return false;
        if (!root.check(card.s >= 0.45 && card.s <= 0.84, modeLabel + ": desktop shrunk proportionally (s=" + card.s + ")"))
            return false;
        if (!root.check(card.x >= 24 && card.y >= 12, modeLabel + ": shrunk desktop centered with surround margins"))
            return false;

        // Verify Abyss Screen Edges (`field` + `bar`) transform with the shrunk desktop:
        const fieldTL = field.mapToItem(null, 0, 0);
        const fieldBR = field.mapToItem(null, field.width, field.height);
        if (!root.check(Math.abs(fieldTL.x - card.x) <= 1.5 && Math.abs(fieldTL.y - card.y) <= 1.5,
                modeLabel + ": AbyssField top-left matches shrunk desktop card"))
            return false;
        if (!root.check(Math.abs((fieldBR.x - fieldTL.x) - card.width) <= 2.0
                && Math.abs((fieldBR.y - fieldTL.y) - card.height) <= 2.0,
                modeLabel + ": AbyssField size matches shrunk desktop card"))
            return false;

        const bgTL = backgroundDesktopStage.mapToItem(null, 0, 0);
        if (!root.check(Math.abs(bgTL.x - card.x) <= 1.5 && Math.abs(bgTL.y - card.y) <= 1.5,
                modeLabel + ": Background desktop stage matches Abyss desktop stage"))
            return false;

        if (!root.check(editStageFrame.visible && editStageFrame.progress === 1,
                modeLabel + ": AbyssEditStageFrame visible"))
            return false;

        if (!root.check(Boolean(dockItem) && dockItem.visible && stageEditDock.visible,
                modeLabel + ": outer customization dock visible"))
            return false;

        const dockGlobal = dockItem.mapToItem(null, 0, 0);
        const dockBottom = dockGlobal.y + dockItem.height;
        if (!root.check(dockGlobal.y >= card.bottom - 0.5,
                modeLabel + ": dock sits OUTSIDE & BELOW shrunk desktop (dockY=" + dockGlobal.y + ", stageBottom=" + card.bottom + ")"))
            return false;
        if (!root.check((dockGlobal.y - card.bottom) <= card.bezel + 1.5,
                modeLabel + ": dock is welded seamlessly to shrunk desktop bezel (gap=" + (dockGlobal.y - card.bottom) + ")"))
            return false;
        if (!root.check(dockBottom <= win.height - 4,
                modeLabel + ": dock fits inside output height (dockBottom=" + dockBottom + ", winH=" + win.height + ")"))
            return false;
        if (!root.check(dockItem.width >= 500,
                modeLabel + ": dock renders at readable 1:1 unscaled width (" + dockItem.width + ")"))
            return false;
        if (!root.check(stageEditDock.width <= Math.round(card.width * 0.80) + 1,
                modeLabel + ": bottom dock width capped at <= 80% of shrunk Desktop (dockW=" + stageEditDock.width + ", max80=" + Math.round(card.width * 0.80) + ")"))
            return false;
        if (stageTopEditDock.visible && !root.check(stageTopEditDock.width <= Math.round(card.width * 0.80) + 1,
                modeLabel + ": top dock width capped at <= 80% of shrunk Desktop (topW=" + stageTopEditDock.width + ", max80=" + Math.round(card.width * 0.80) + ")"))
            return false;
        if (stageLeftEditDock.visible && !root.check(stageLeftEditDock.height <= Math.round(card.height * 0.80) + 1,
                modeLabel + ": left dock height capped at <= 80% of shrunk Desktop (leftH=" + stageLeftEditDock.height + ", max80=" + Math.round(card.height * 0.80) + ")"))
            return false;
        if (stageRightEditDock.visible && !root.check(stageRightEditDock.height <= Math.round(card.height * 0.80) + 1,
                modeLabel + ": right dock height capped at <= 80% of shrunk Desktop (rightH=" + stageRightEditDock.height + ", max80=" + Math.round(card.height * 0.80) + ")"))
            return false;

        return true;
    }

    Timer {
        id: watchdog
        interval: 18000
        running: Config.ready
        onTriggered: {
            console.error("STAGE_EDIT_FAIL: timed out at step=" + root.step
                + " dashOpen=" + dashboardBody.open + " dashProg=" + dashboardBody.progress
                + " dashItem=" + Boolean(dashboardBody.contentItem.item)
                + " setOpen=" + settingsBody.open + " setProg=" + settingsBody.progress
                + " setItem=" + Boolean(settingsBody.contentItem.item));
            Qt.quit();
        }
    }

    Timer {
        interval: 160
        repeat: true
        running: Config.ready
        onTriggered: {
            if (root.step === 0) {
                GlobalStates.deferredPanelsReady = true;
                Config.setNestedValue("panelFamily", "abyss");
                Config.setNestedValue("performance.reduceAnimations", true);
                if (!root.check(editStageFrame.transitionsEnabled === false,
                        "AbyssEditStageFrame outer backdrop disables wallpaper transitions"))
                    return;
                // Pure-slide invariance check across p = 0.05..1.00 for ALL 4 docks (top, bottom, left, right)
                const c05 = DesktopEditStage.cardForGeometry(1920, 1080, "desktop", 0.05, 920, 150, 296, 520, 284, 420, 0.05, 0.05, 980, 180, 0.05);
                const c50 = DesktopEditStage.cardForGeometry(1920, 1080, "desktop", 0.50, 920, 150, 296, 520, 284, 420, 0.50, 0.50, 980, 180, 0.50);
                const c10 = DesktopEditStage.cardForGeometry(1920, 1080, "desktop", 1.00, 920, 150, 296, 520, 284, 420, 1.00, 1.00, 980, 180, 1.00);
                if (!root.check(
                        c05.dockWidth === c10.dockWidth && c05.dockHeight === c10.dockHeight
                        && c50.dockWidth === c10.dockWidth && c50.dockHeight === c10.dockHeight
                        && c05.topDockWidth === c10.topDockWidth && c05.topDockHeight === c10.topDockHeight
                        && c50.topDockWidth === c10.topDockWidth && c50.topDockHeight === c10.topDockHeight
                        && c05.leftDockWidth === c10.leftDockWidth && c05.leftDockHeight === c10.leftDockHeight
                        && c05.rightDockWidth === c10.rightDockWidth && c05.rightDockHeight === c10.rightDockHeight
                        && c05.dockY > c50.dockY && c50.dockY > c10.dockY
                        && c05.topDockY < c50.topDockY && c50.topDockY < c10.topDockY
                        && c05.leftDockX < c50.leftDockX && c50.leftDockX < c10.leftDockX
                        && c05.rightDockX > c50.rightDockX && c50.rightDockX > c10.rightDockX,
                        "All top/bottom/left/right edit docks maintain 100% constant size and execute pure off-screen edge slides"))
                    return;
                const ssCard = DesktopEditStage.cardForGeometry(1920, 1080, "screenshot", 1.0, 520, 58, 0, 0, 0, 0, 0, 0);
                if (!root.check(ssCard.active && ssCard.dockY >= ssCard.bottom && ssCard.dockWidth === 520 && ssCard.dockHeight === 58,
                        "Take Screenshot external dock mounts outside & below shrunk Desktop Stage"))
                    return;
                const w1536 = DesktopEditStage.cardForGeometry(1536, 960, "desktop", 1.0, 920, 148, 296, 691, 284, 691, 1.0, 1.0, 980, 180, 1.0);
                if (!root.check(w1536.active
                        && w1536.dockWidth <= Math.round(w1536.width * 0.80) + 1
                        && w1536.topDockWidth <= Math.round(w1536.width * 0.80) + 1
                        && w1536.leftDockHeight <= Math.round(w1536.height * 0.80) + 1
                        && w1536.rightDockHeight <= Math.round(w1536.height * 0.80) + 1,
                        "1536x960 Unified Edit Desktop caps all 4 docks at <= 80% of shrunk Desktop"))
                    return;
                // Dynamic asymmetric expansion verification in Unified Edit Desktop ("desktop" mode):
                // - Centered when all 4 docks are open
                // - Expands & shifts into freed space whenever 1/2/3/4 docks are minimized
                const cAll = DesktopEditStage.cardForGeometry(1920, 1080, "desktop", 1.0, 960, 209, 296, 560, 276, 394, 1.0, 1.0, 1120, 182, 1.0);
                const cNoTop = DesktopEditStage.cardForGeometry(1920, 1080, "desktop", 1.0, 960, 209, 296, 560, 276, 394, 1.0, 1.0, 420, 58, 1.0);
                const c2 = DesktopEditStage.cardForGeometry(1920, 1080, "desktop", 1.0, 960, 209, 44, 116, 276, 394, 1.0, 1.0, 420, 58, 1.0);
                const cLeftOnly = DesktopEditStage.cardForGeometry(1920, 1080, "desktop", 1.0, 420, 58, 296, 560, 44, 116, 1.0, 1.0, 420, 58, 1.0);
                const cRightOnly = DesktopEditStage.cardForGeometry(1920, 1080, "desktop", 1.0, 420, 58, 44, 116, 276, 394, 1.0, 1.0, 420, 58, 1.0);
                const cNone = DesktopEditStage.cardForGeometry(1920, 1080, "desktop", 1.0, 420, 58, 44, 116, 44, 116, 1.0, 1.0, 420, 58, 1.0);
                if (!root.check(Math.abs(cAll.x - Math.round((1920 - cAll.width) / 2)) <= 1,
                        "4 open docks keep Desktop horizontally centered (x=" + cAll.x + ", w=" + cAll.width + ")"))
                    return;
                if (!root.check(cNoTop.s > cAll.s + 0.05 && cNoTop.y < cAll.y,
                        "3 open docks (Top collapsed) expand Desktop upward (cNoTop.s=" + cNoTop.s + " vs cAll.s=" + cAll.s + ")"))
                    return;
                if (!root.check(c2.s > cNoTop.s
                        && c2.x < Math.round((1920 - c2.width) / 2) - 40
                        && (c2.rightDockX + c2.rightDockWidth) <= 1920 - DesktopEditStage.edgeClearanceMargin + 1,
                        "2 open docks (Top+Left collapsed) expand & shift Desktop left while right dock stays inside viewport"))
                    return;
                if (!root.check(cLeftOnly.s > 0.78
                        && cLeftOnly.x > Math.round((1920 - cLeftOnly.width) / 2) + 80
                        && cLeftOnly.leftDockX >= DesktopEditStage.edgeClearanceMargin - 1
                        && (cLeftOnly.rightDockX + cLeftOnly.rightDockWidth) <= 1920 - DesktopEditStage.edgeClearanceMargin + 1
                        && cLeftOnly.topDockY >= DesktopEditStage.edgeClearanceMargin - 1
                        && (cLeftOnly.dockY + cLeftOnly.dockHeight) <= 1080 - DesktopEditStage.edgeClearanceMargin + 1,
                        "1 open dock (Left only) expands Desktop >0.78 & shifts right while all 4 docks stay within margins"))
                    return;
                if (!root.check(cRightOnly.s > 0.79
                        && cRightOnly.x < Math.round((1920 - cRightOnly.width) / 2) - 80,
                        "1 open dock (Right only) expands Desktop >0.79 & shifts left"))
                    return;
                if (!root.check(cNone.s > 0.84
                        && cNone.leftDockX >= DesktopEditStage.edgeClearanceMargin - 1
                        && (cNone.rightDockX + cNone.rightDockWidth) <= 1920 - DesktopEditStage.edgeClearanceMargin + 1
                        && cNone.topDockY >= DesktopEditStage.edgeClearanceMargin - 1
                        && (cNone.dockY + cNone.dockHeight) <= 1080 - DesktopEditStage.edgeClearanceMargin + 1,
                        "0 open docks expand Desktop >0.84 while keeping all 4 collapsed handles inside margins"))
                    return;
                if (!root.check(!win.editCard.active && win.editCard.s === 1 && win.editCard.x === 0 && win.editCard.y === 0,
                        "idle desktop starts at full 1:1 scale"))
                    return;
                // Enter unified Edit Desktop via startDesktopEditing (also reachable via startAbyssEditing / setWidgetEditMode)
                GlobalStates.startDesktopEditing(win.outputName, "all");
            } else if (root.step === 1) {
                if (!stageWallpaperLoader.item)
                    return;
                const abyssToolbar = root.findByObjectName(stageAbyssDockContainer, "abyssEdgeEditorToolbar");
                const rightEdgeDock = root.findByObjectName(stageRightAbyssDockContainer, "abyssRightEdgeDock");
                const leftWidgetsDock = root.findByObjectName(stageLeftWidgetDockContainer, "desktopWidgetVerticalLeftDock");
                const leftSettingsHost = root.findByObjectName(stageLeftWidgetDockContainer, "widgetLeftInlineSettingsHost");
                const editorBody = root.findByObjectName(editor, "abyssEdgeEditorBody");
                const dockInspector = root.findByObjectName(stageAbyssDockContainer, "abyssDockModuleInspector");
                if (!root.check(win.editStageMode === "desktop" && GlobalStates.desktopEditMode,
                        "unified Edit Desktop enters 'desktop' stage mode"))
                    return;
                if (!root.check(!widgetEditorBody.open && !wallpaperBody.open && Boolean(editorBody) && !editorBody.open,
                        "all legacy in-field editor bodies stay closed when unified Edit Desktop stage is hosted"))
                    return;
                if (!root.assertStageAndOuterDock("desktop", abyssToolbar))
                    return;
                // Verify TOP Change Wallpaper dock
                if (!root.check(stageTopEditDock.visible && stageWallpaperLoader.item.dockEdge === "top"
                        && (stageTopEditDock.y + stageTopEditDock.height) <= win.editCard.y + 0.5
                        && (win.editCard.y - (stageTopEditDock.y + stageTopEditDock.height)) <= win.editCard.bezel + 1.5
                        && stageTopEditDock.y >= DesktopEditStage.edgeClearanceMargin - 1,
                        "Change Wallpaper dock mounts on TOP outside & welded to shrunk Desktop"))
                    return;
                // Verify LEFT merged Edit Widgets + Widget Settings dock
                if (!root.check(stageLeftEditDock.visible && Boolean(leftWidgetsDock) && leftWidgetsDock.visible
                        && widgetToolbar.verticalLeftMode === true
                        && (stageLeftEditDock.x + stageLeftEditDock.width) <= win.editCard.x + 1
                        && stageLeftEditDock.x >= DesktopEditStage.edgeClearanceMargin - 1
                        && mockManager.externalDockParent === leftSettingsHost,
                        "Edit Widgets + Widget Settings merged into vertical LEFT dock"))
                    return;
                // Selecting a widget opens inline Widget Settings inside the SAME Left dock and auto-focuses Left dock
                GlobalStates.selectDesktopWidget(win.outputName + "::clock");
                if (!root.check(widgetToolbar.leftSection === "settings"
                        && Boolean(leftSettingsHost) && leftSettingsHost.visible
                        && mockManager.externalDockParent === leftSettingsHost
                        && GlobalStates.desktopEditFocusedDock === "left"
                        && GlobalStates.stageLeftDockExpanded === true
                        && GlobalStates.stageTopDockExpanded === false
                        && GlobalStates.stageRightDockExpanded === false
                        && GlobalStates.stageBottomDockExpanded === false,
                        "selecting a widget switches merged LEFT dock directly to inline Widget Settings & collapses unrelated docks"))
                    return;
                GlobalStates.clearDesktopWidgetSelection();
                if (!root.check(GlobalStates.restoreDesktopEditDocks() === true
                        && GlobalStates.desktopEditFocusedDock === ""
                        && GlobalStates.stageTopDockExpanded === true
                        && GlobalStates.stageLeftDockExpanded === true
                        && GlobalStates.stageRightDockExpanded === true
                        && GlobalStates.stageBottomDockExpanded === true,
                        "restoreDesktopEditDocks expands all 4 docks back after Left dock focus"))
                    return;
                // Verify RIGHT Screen Edge + Popups dock
                if (!root.check(Boolean(rightEdgeDock) && rightEdgeDock.visible && stageRightEditDock.visible
                        && stageRightEditDock.x >= win.editCard.right - 1
                        && (win.width - (stageRightEditDock.x + stageRightEditDock.width)) >= DesktopEditStage.edgeClearanceMargin - 1
                        && (win.height - (stageEditDock.y + stageEditDock.height)) >= DesktopEditStage.edgeClearanceMargin - 1,
                        "Screen Edge + Popups dock mounts on RIGHT with clean clearances"))
                    return;
                if (!root.check(Boolean(dockInspector) && dockInspector.twoRowLayout === false && dockInspector.height <= 46,
                        "Bottom module inspector stays strictly single-row without wrapping (h=" + (dockInspector ? dockInspector.height : -1) + ")"))
                    return;
                // Verify Popups dropdowns inside Right Dock
                if (!root._popupsTabReady) {
                    editor.rightDockTab = "popups";
                    root._popupsTabReady = true;
                    return;
                }
                const ipcOutputCombo = root.findByObjectName(rightEdgeDock, "abyssEditorIpcOutput");
                const ipcKindCombo = root.findByObjectName(rightEdgeDock, "abyssEditorIpcKind");
                const ipcEdgeCombo = root.findByObjectName(rightEdgeDock, "abyssIpcEdgeDropdown");
                const ipcAlignCombo = root.findByObjectName(rightEdgeDock, "abyssIpcAlignmentDropdown");
                if (!root.check(Boolean(ipcOutputCombo) && Boolean(ipcKindCombo) && Boolean(ipcEdgeCombo) && Boolean(ipcAlignCombo)
                        && ipcOutputCombo.width > 140 && ipcKindCombo.width > 180
                        && ipcEdgeCombo.width > 180 && ipcAlignCombo.width > 180,
                        "Popups & Panels dropdowns inside Right Dock render full-width"))
                    return;
                for (const combo of [ipcOutputCombo, ipcKindCombo, ipcEdgeCombo, ipcAlignCombo]) {
                    combo.popup.open();
                    if (!root.check(combo.popup.visible && combo.popup.width >= 150,
                            "Popups & Panels dropdown menu opens cleanly (" + combo.objectName + ")"))
                        return;
                    combo.popup.close();
                }
                editor.rightDockTab = "edge";
                // Verify expand/minimize buttons exist on ALL 4 docks and shrink/expand smoothly
                if (!root.check(Boolean(root.findByObjectName(stageTopEditDock, "wallpaperDockCollapseButton"))
                        && Boolean(root.findByObjectName(stageLeftEditDock, "widgetLeftDockCollapseButton"))
                        && Boolean(root.findByObjectName(stageRightEditDock, "abyssRightDockCollapseButton"))
                        && Boolean(root.findByObjectName(stageEditDock, "abyssLayoutCollapseButton")),
                        "all 4 desktop edit docks expose expand/minimize buttons"))
                    return;
                const sAllExpanded = win.editCard.s;
                const topFullH = stageTopEditDock.height;
                const leftFullW = stageLeftEditDock.width;
                const rightFullW = stageRightEditDock.width;
                const bottomFullH = stageEditDock.height;
                GlobalStates.toggleStageDock("top");
                GlobalStates.toggleStageDock("left");
                GlobalStates.toggleStageDock("right");
                GlobalStates.toggleStageDock("bottom");
                if (!root.check(stageTopEditDock.height < topFullH - 60 && stageTopEditDock.height <= 68
                        && stageLeftEditDock.width <= 52 && stageLeftEditDock.width < leftFullW - 150
                        && stageRightEditDock.width <= 52 && stageRightEditDock.width < rightFullW - 150
                        && stageEditDock.height < bottomFullH - 60 && stageEditDock.height <= 68
                        && win.editCard.s > sAllExpanded + 0.08,
                        "minimizing all 4 docks collapses them into sleek bars/rails and zooms Desktop Stage larger (s "
                            + sAllExpanded.toFixed(2) + " -> " + win.editCard.s.toFixed(2) + ")"))
                    return;
                GlobalStates.toggleStageDock("top");
                GlobalStates.toggleStageDock("left");
                GlobalStates.toggleStageDock("right");
                GlobalStates.toggleStageDock("bottom");
                if (!root.check(stageTopEditDock.height >= topFullH - 4
                        && stageLeftEditDock.width >= leftFullW - 4
                        && stageRightEditDock.width >= rightFullW - 4
                        && stageEditDock.height >= bottomFullH - 4,
                        "re-expanding all 4 docks restores full control bar dimensions"))
                    return;
                // Verify dynamic feedback banner expansion on bottom dock
                const preFeedbackDockH = stageEditDock.height;
                editor.feedback = "Unlock this module before moving it";
                if (!root.check(editor.desiredDockHeight > preFeedbackDockH + 16
                        && stageEditDock.height >= Math.round(editor.desiredDockHeight) - 1,
                        "Bottom dock dynamically expands to fit feedback banner without clipping"))
                    return;
                editor.feedback = "";
                // Verify AbyssEditStageFrame clamps dock rects during inward slide and zeroes once inside stageRect
                let framePass = null;
                for (const ch of (editStageFrame.children ?? [])) {
                    if (ch && ch.dockRect !== undefined && ch.topDockRect !== undefined) {
                        framePass = ch;
                        break;
                    }
                }
                if (!root.check(framePass !== null, "AbyssEditStageFrame shader pass exposes dockRect uniforms"))
                    return;
                if (!root.check(framePass.dockRect.z > 0 && framePass.topDockRect.z > 0
                        && framePass.leftDockRect.z > 0 && framePass.rightDockRect.z > 0,
                        "AbyssEditStageFrame renders all 4 docks at rest (offsets=0)"))
                    return;
                const sTop = win.editCard.y;
                const sBottom = sTop + win.editCard.height;
                const sLeft = win.editCard.x;
                const sRight = sLeft + win.editCard.width;
                editStageFrame.dockSlideOffsets = Qt.vector4d(-40, 40, 40, -40);
                if (!root.check(framePass.dockRect.y >= sTop + 3
                        && framePass.topDockRect.y + framePass.topDockRect.w <= sBottom - 3
                        && framePass.leftDockRect.x + framePass.leftDockRect.z <= sRight - 3
                        && framePass.rightDockRect.x >= sLeft + 3,
                        "AbyssEditStageFrame clamps mid-slide inward dock rects so they never poke out opposite bezel"))
                    return;
                editStageFrame.dockSlideOffsets = Qt.vector4d(
                    -(win.editCard.dockHeight + win.editCard.bezel + 12),
                    win.editCard.topDockHeight + win.editCard.bezel + 12,
                    win.editCard.leftDockWidth + win.editCard.bezel + 12,
                    -(win.editCard.rightDockWidth + win.editCard.bezel + 12)
                );
                if (!root.check(framePass.dockRect.z === 0 && framePass.topDockRect.z === 0
                        && framePass.leftDockRect.z === 0 && framePass.rightDockRect.z === 0,
                        "AbyssEditStageFrame zeroes all 4 dock rects once fully slid inside stageRect"))
                    return;
                editStageFrame.dockSlideOffsets = Qt.vector4d(0, 0, 0, 0);
                GlobalStates.cancelDesktopEditing();
            } else if (root.step === 2) {
                if (!root.check(!win.editCard.active && win.editCard.s === 1
                        && !stageEditDock.visible && !stageTopEditDock.visible
                        && !stageLeftEditDock.visible && !stageRightEditDock.visible,
                        "exiting unified Edit Desktop restores full 1:1 desktop"))
                    return;
                // Verify wallpaper-entry focus expands Top Wallpaper dock and minimizes Left/Right/Bottom
                GlobalStates.startDesktopEditing(win.outputName, "wallpaper");
            } else if (root.step === 3) {
                if (!root.check(win.editStageMode === "desktop"
                        && GlobalStates.stageTopDockExpanded === true
                        && GlobalStates.stageLeftDockExpanded === false
                        && GlobalStates.stageRightDockExpanded === false
                        && GlobalStates.stageBottomDockExpanded === false
                        && stageTopEditDock.height >= 150
                        && stageLeftEditDock.width <= 52
                        && stageRightEditDock.width <= 52
                        && stageEditDock.height <= 68
                        && Boolean(root.findByObjectName(stageTopEditDock, "wallpaperDoneButton"))
                        && root.findByObjectName(stageTopEditDock, "wallpaperDoneButton").visible,
                        "Change Wallpaper entry opens Top dock expanded with Done/Cancel while minimizing other docks"))
                    return;
                GlobalStates.commitDesktopEditing(false);
            } else if (root.step === 4) {
                if (!root.check(!win.editCard.active && win.editCard.s === 1,
                        "committing unified Edit Desktop restores 1:1 desktop"))
                    return;
                GlobalStates.dashboardOpen = true;
            } else if (root.step === 5) {
                if (!dashboardBody.contentItem.item || !(dashboardBody.progress > 0.99))
                    return;
                const canvasCtrl = root.findByObjectName(stageDashboardDockContainer, "abyssDashboardEditPopup")?.canvasController ?? null;
                if (!canvasCtrl)
                    return;
                canvasCtrl.beginEditMode();
            } else if (root.step === 6) {
                const dashPopup = root.findByObjectName(stageDashboardDockContainer, "abyssDashboardEditPopup");
                const leftTabsDock = root.findByObjectName(stageLeftDashboardDockContainer, "abyssLeftDashboardTabsDock");
                const rightLayoutDock = root.findByObjectName(stageRightDashboardDockContainer, "abyssRightDashboardLayoutDock");
                if (!root.check(dashboardBody.contentItem.item.bottomControlReserve === 0,
                        "stage-hosted Dashboard uses 0 bottomControlReserve"))
                    return;
                if (!root.assertStageAndOuterDock("dashboard", dashPopup))
                    return;
                if (!root.check(stageEditDock.width >= 320 && stageEditDock.height >= 48
                        && stageEditDock.y >= win.editCard.bottom
                        && stageEditDock.width <= Math.round(win.editCard.width * 0.80) + 1
                        && Math.abs(win.editCard.x - Math.round((win.width - win.editCard.width) / 2)) <= 1,
                        "Edit Dashboard bottom dock sizes flexibly within 80% desktop cap & keeps Desktop centered"))
                    return;
                if (!root.check(Boolean(leftTabsDock) && leftTabsDock.visible && stageLeftEditDock.visible
                        && leftTabsDock.color.a === 0 && leftTabsDock.border.width === 0
                        && stageLeftEditDock.width >= 200
                        && stageLeftEditDock.height <= Math.round(win.editCard.height * 0.80) + 1
                        && (stageLeftEditDock.x + stageLeftEditDock.width) <= win.editCard.x + 1,
                        "Edit Dashboard Tabs dock mounts framelessly in Abyss Panel Style on LEFT outside shrunk Desktop Stage"))
                    return;
                if (!root.check(Boolean(rightLayoutDock) && rightLayoutDock.visible && stageRightEditDock.visible
                        && rightLayoutDock.color.a === 0 && rightLayoutDock.border.width === 0
                        && stageRightEditDock.width >= 200
                        && stageRightEditDock.height <= Math.round(win.editCard.height * 0.80) + 1
                        && stageRightEditDock.x >= win.editCard.right - 1,
                        "Edit Dashboard Layout & Grid dock mounts framelessly in Abyss Panel Style on RIGHT outside shrunk Desktop Stage"))
                    return;
                const visibleBottomPopups = Array.from(stageDashboardDockContainer.children ?? [])
                    .filter(ch => ch && ch.objectName === "abyssDashboardEditPopup" && ch.visible);
                if (!root.check(visibleBottomPopups.length === 1,
                        "warmed auxBody must not double-mount into stageDashboardDockContainer (visible=" + visibleBottomPopups.length + ")"))
                    return;
                if (!root.check(Boolean(root.findByObjectName(stageEditDock, "dashboardDockCollapseButton"))
                        && Boolean(root.findByObjectName(stageLeftEditDock, "dashboardLeftDockCollapseButton"))
                        && Boolean(root.findByObjectName(stageRightEditDock, "dashboardRightDockCollapseButton")),
                        "Dashboard edit stage exposes expand/minimize buttons on bottom, left, and right docks"))
                    return;
                dashPopup.canvasController.cancelEditMode();
                GlobalStates.dashboardOpen = false;
            } else if (root.step === 7) {
                if (!root.check(!win.editCard.active && win.editCard.s === 1,
                        "exiting Dashboard edit mode restores 1:1 desktop"))
                    return;
                GlobalStates.settingsOverlayOpen = true;
            } else if (root.step === 8) {
                if (!settingsBody.contentItem.item || !(settingsBody.progress > 0.99))
                    return;
                SettingsLayoutManager.beginEditMode();
            } else if (root.step === 9) {
                // Settings Edit Layout was intentionally removed; verify the inert facade never triggers Edit Stage.
                if (!root.check(!SettingsLayoutManager.editMode && !win.editCard.active && win.editCard.s === 1,
                        "SettingsLayoutManager.beginEditMode remains inert and leaves Settings at 1:1 scale"))
                    return;
                GlobalStates.settingsOverlayOpen = false;
            } else if (root.step === 10) {
                if (!root.check(!win.editCard.active && win.editCard.s === 1 && !editStageFrame.visible && !stageEditDock.visible,
                        "closing Settings keeps 1:1 desktop"))
                    return;
                GlobalStates.wallpaperLauncherOpen = true;
            } else if (root.step === 11) {
                if (!stageWallpaperLoader.item)
                    return;
                if (!root.check(!wallpaperBody.open, "in-field wallpaperBody stays closed when stage-hosted"))
                    return;
                if (!root.check(win.editCard.active && win.editCard.p === 1
                        && stageTopEditDock.visible && !stageEditDock.visible
                        && (stageTopEditDock.y + stageTopEditDock.height) <= win.editCard.y + 0.5
                        && stageTopEditDock.width <= Math.round(win.editCard.width * 0.80) + 1,
                        "standalone wallpaper stage mounts on TOP outside shrunk Desktop"))
                    return;
                Config.setNestedValue("abyss.editStage.scale", 0.74);
            } else if (root.step === 12) {
                if (!root.check(win.editCard.s > 0.70 && win.editCard.s <= 0.75,
                        "abyss.editStage.scale dynamically resizes shrunk desktop (s=" + win.editCard.s + ")"))
                    return;
                Config.setNestedValue("abyss.editStage.wallpaperPreview", false);
            } else if (root.step === 13) {
                if (!root.check(!win.editCard.active && win.editCard.s === 1 && !stageTopEditDock.visible && wallpaperBody.open,
                        "disabling wallpaperPreview falls back to bottom-edge wallpaperBody at 1:1 desktop scale"))
                    return;
                Config.setNestedValue("abyss.editStage.wallpaperPreview", true);
                Config.setNestedValue("abyss.editStage.scale", 0.83);
                GlobalStates.wallpaperLauncherOpen = false;
                Config.setNestedValue("abyss.editStage.enable", false);
            } else if (root.step === 14) {
                GlobalStates.startAbyssEditing(win.outputName);
            } else if (root.step === 15) {
                const editorBody = root.findByObjectName(editor, "abyssEdgeEditorBody");
                if (!root.check(!win.editCard.active && win.editCard.s === 1 && !stageEditDock.visible
                        && Boolean(editorBody) && editorBody.open,
                        "disabling abyss.editStage.enable falls back to bottom-edge AbyssEdgeEditor at 1:1 desktop scale"))
                    return;
                GlobalStates.abyssEditing = false;
                console.info("STAGE_EDIT_PASS");
                Qt.quit();
                return;
            }
            root.step++;
        }
    }
}
'''

with tempfile.TemporaryDirectory(prefix="alis-stage-edit-") as folder:
    root = Path(folder)
    for name in (
        "modules",
        "services",
        "GlobalStates.qml",
        "settings.qml",
        "qmldir",
        "assets",
        "scripts",
        "defaults",
        "translations",
    ):
        (root / name).symlink_to(REPO / name)
    config = root / "config/illogical-impulse"
    config.mkdir(parents=True)
    shutil.copy(REPO / "defaults/config.json", config / "config.json")
    (root / "shell.qml").write_text(QML, encoding="utf-8")

    env = dict(
        os.environ,
        QT_QPA_PLATFORM="wayland",
        XDG_CONFIG_HOME=str(root / "config"),
        XDG_STATE_HOME=str(root / "state"),
        XDG_CACHE_HOME=str(root / "cache"),
    )
    for key in ("QS_CONFIG_PATH", "QS_CONFIG_NAME", "QS_MANIFEST"):
        env.pop(key, None)

    result = subprocess.run(
        ["dbus-run-session", "--", "timeout", "25s", "qs", "-p", str(root), "--no-color"],
        env=env,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.STDOUT,
    )
    bad_tokens = (
        "STAGE_EDIT_FAIL",
        "[AbyssEditStageFrame]",
        "ReferenceError:",
        "TypeError:",
        "Unable to assign",
        "is not a type",
    )
    unexpected_loop = any(
        "Binding loop" in line and not ("AbyssBarModule.qml" in line and 'property "width"' in line)
        for line in result.stdout.splitlines()
    )
    if result.returncode or "STAGE_EDIT_PASS" not in result.stdout or unexpected_loop or any(tok in result.stdout for tok in bad_tokens):
        print(result.stdout)
        raise SystemExit(1)

perimeter_src = (REPO / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
for expected_frag in (
    "function _inwardSlideOffset(edge: string): real",
    "return -(dh + bezel + 4)",
    "return th + bezel + 4",
    "return lw + bezel + 4",
    "return -(rw + bezel + 4)",
    'objectName: "abyssStageTopEditDockSlideContent"',
    'objectName: "abyssStageLeftEditDockSlideContent"',
    'objectName: "abyssStageRightEditDockSlideContent"',
    'objectName: "abyssStageEditDockSlideContent"',
):
    if expected_frag not in perimeter_src:
        raise AssertionError(f"AbyssPerimeter.qml missing inward dock slide invariant: {expected_frag}")
for dock_id in ("stageTopEditDock", "stageLeftEditDock", "stageRightEditDock", "stageEditDock"):
    idx = perimeter_src.find(f"id: {dock_id}")
    if idx < 0 or "clip: true" not in perimeter_src[idx:idx + 900]:
        raise AssertionError(f"{dock_id} must set clip: true so inward dock content clips cleanly behind stage bezel")

print("PASS: Abyss Desktop Edit Stage shrinks desktop + Screen Edges and welds outer customization dock below across all 4 edit modes")
