#!/usr/bin/env python3
"""Silent private-Wayland runtime & visual verification for Right-sidebar popups:
- Night Light (Eye protection), Hotspot, Audio Output, Audio Input, Wi-Fi, Bluetooth, Events
- Exact Right-sidebar matched dimensions & alignment (outer width/height/y <= 1.5px)
- Zero Close (X) button in sub-popup headers + rock-solid Esc dismissal (including from focused TextFields)
- Sub-Popup (dialogBody) ALWAYS sits immediately beside Right Sidebar (never Screen Edge) and slides out from /
  back into Right Sidebar's inner edge via AbyssPyramidCoordinator (zero frame-0 race, zero overlap)
- Coexistence with Edgebar on the right edge (3-panel Edgebar + Right Sidebar + Sub-Popup) preserving the
  existing open-order rule (`newer = outer`, `older = inward`):
  * Order A (Edgebar 1st -> Right Sidebar 2nd -> Sub-Popup): Right Sidebar (tier 0) -> Sub-Popup (tier 1) ->
    Edgebar (tier 2, smoothly yields leftward on open and glides back on close with zero overlap)
  * Order B (Right Sidebar 1st -> Edgebar 2nd -> Sub-Popup): Edgebar (tier 0) -> Right Sidebar (tier 1) ->
    Sub-Popup (tier 2, immediately beside Right Sidebar)
  * Mid-close reversal preserves activationOrder (no spontaneous Edgebar/Sidebar position swap!)
  * Hovering/focusing Sub-Popup keeps Edgebar hovered & open (screenEdgeHoverSessionActive,
    rightSidebarDirectInteracting, pairedSidebarHovered, dialogInputMask)
  * Graceful narrow-display (1366px) depth shrinking instead of eviction in BOTH open orders
  * Live AbyssPerimeter integration check for BOTH open orders with Esc isolation & FIFO hover-close
"""
from __future__ import annotations

import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / "scripts"))
import native_test_session  # noqa: E402

SNAPSHOT_DIR = os.environ.get("ALIS_DIALOG_SNAPSHOT_DIR", "")

MODIFIED_QML = (
    "modules/abyss/AbyssBodyHost.qml",
    "modules/abyss/AbyssPyramidCoordinator.qml",
    "modules/abyss/AbyssSurfaceController.qml",
    "modules/abyss/AbyssPerimeter.qml",
    "modules/common/widgets/WindowDialog.qml",
    "modules/screenCorners/QuickNotesPopup.qml",
    "modules/notificationCenter/NotificationCenterPopup.qml",
    "modules/sidebarRight/CompactSidebarRightContent.qml",
    "modules/sidebarRight/SidebarRightContent.qml",
    "modules/sidebarRight/nightLight/NightLightDialog.qml",
    "modules/sidebarRight/hotspot/HotspotDialog.qml",
    "modules/sidebarRight/volumeMixer/VolumeDialog.qml",
    "modules/sidebarRight/volumeMixer/VolumeDialogContent.qml",
    "modules/sidebarRight/volumeMixer/VolumeMixerEntry.qml",
    "modules/sidebarRight/wifiNetworks/WifiDialog.qml",
    "modules/sidebarRight/wifiNetworks/WifiNetworkItem.qml",
    "modules/sidebarRight/bluetoothDevices/BluetoothDialog.qml",
    "modules/sidebarRight/bluetoothDevices/BluetoothDeviceItem.qml",
    "modules/sidebarRight/events/EventsDialog.qml",
)

REDESIGNED_DIALOG_QML = (
    "modules/sidebarRight/nightLight/NightLightDialog.qml",
    "modules/sidebarRight/hotspot/HotspotDialog.qml",
    "modules/sidebarRight/volumeMixer/VolumeDialog.qml",
    "modules/sidebarRight/volumeMixer/VolumeDialogContent.qml",
    "modules/sidebarRight/volumeMixer/VolumeMixerEntry.qml",
    "modules/sidebarRight/wifiNetworks/WifiDialog.qml",
    "modules/sidebarRight/wifiNetworks/WifiNetworkItem.qml",
    "modules/sidebarRight/bluetoothDevices/BluetoothDialog.qml",
    "modules/sidebarRight/bluetoothDevices/BluetoothDeviceItem.qml",
)


def verify_static() -> None:
    qmlformat = "/usr/lib/qt6/bin/qmlformat"
    if Path(qmlformat).is_file():
        for rel in MODIFIED_QML:
            subprocess.run([qmlformat, str(ROOT / rel)], stdout=subprocess.DEVNULL, check=True)

    hex_re = re.compile(r"#[0-9a-fA-F]{3,8}\b")
    for rel in REDESIGNED_DIALOG_QML:
        src = (ROOT / rel).read_text(encoding="utf-8")
        assert not hex_re.search(src), f"Hardcoded hex in {rel}: {hex_re.findall(src)}"

    host_src = (ROOT / "modules/abyss/AbyssBodyHost.qml").read_text(encoding="utf-8")
    assert 'property real placementPriority: identity === "dialog" ? 4' in host_src, (
        "AbyssBodyHost must keep dialog default priority 4"
    )
    assert "property real placementOrderOverride: -1" in host_src, (
        "AbyssBodyHost must expose placementOrderOverride"
    )
    assert "const effectiveOrder = root.placementOrderOverride >= 0" in host_src, (
        "AbyssBodyHost._buildPlacementRequest must honor placementOrderOverride"
    )
    assert "if (semanticOpen) markOpened(true)" not in host_src, (
        "AbyssBodyHost.onSemanticOpenChanged must not force-bump activationOrder during mid-close reversal"
    )
    semantic_idx = host_src.index("onSemanticOpenChanged: if (initialized) {")
    semantic_block = host_src[semantic_idx:host_src.index("\n    }", semantic_idx)]
    assert "markOpened(false)" in semantic_block, (
        "AbyssBodyHost.onSemanticOpenChanged must call markOpened(false)"
    )
    assert "onEmbeddedItemChanged: if (initialized) markOpened(false)" in host_src, (
        "AbyssBodyHost.onEmbeddedItemChanged must call markOpened(false)"
    )
    assert "onContentKindChanged: if (initialized) markOpened(false)" in host_src, (
        "AbyssBodyHost.onContentKindChanged must call markOpened(false)"
    )
    assert "root.pyramidCoordinator.entryOrigin(" in host_src, (
        "AbyssBodyHost must resolve entryOrigin safely without a frame-0 screen-edge flash"
    )

    perim = (ROOT / "modules/abyss/AbyssPerimeter.qml").read_text(encoding="utf-8")
    start = perim.index("id: dialogBody\n")
    end = perim.index("\n            }", start)
    dialog_block = perim[start:end]
    for token in (
        "stableContentSize: true",
        "monotonicNotificationReveal: true",
        "symmetricSlideMotion: true",
        "embeddedItem: liquid.presentedDialog",
        "liquid.activeDialog?.liquidVacancyRole",
        "readonly property bool _pairedWithRightPanel:",
        "(rightPanel.open || rightPanel.visualResident) && dialogBody.edge === rightPanel.edge",
        "z: _pairedWithRightPanel ? defaultStackZ : 20",
        "placementPriority: _pairedWithRightPanel ? rightPanel.placementPriority : 4",
        "placementPriorityResolver: () => dialogBody._pairedWithRightPanel",
        "? window.liveSidebarPlacementPriority(rightPanel) : 4",
        'placementIntent: _pairedWithRightPanel ? rightPanel.placementIntent : "hover"',
        "placementOrderOverride: _pairedWithRightPanel && rightPanel.activationOrder > 0",
        "? (rightPanel.activationOrder - 0.5) : -1",
        "placementCanShiftLaterally: !_pairedWithRightPanel",
        "minimumDepth: _pairedWithRightPanel ? Math.min(depth, 340) : depth",
        'joinedEdge: _pairedWithRightPanel ? rightPanel.joinedEdge : ""',
        "vacancyRole: _pairedWithRightPanel",
        "vacancyExpandHorizontal: _pairedWithRightPanel",
        "vacancyExpandVertical: _pairedWithRightPanel",
        "onPresentedChanged: Qt.callLater(window.ensureEscapeFocus)",
        "edge: window.positionEdge(identity, rightPanel.edge)",
        "id: dialogBodyHover",
        "parent: dialogBody.hoverParent",
        "enabled: dialogBody.presented",
    ):
        assert token in dialog_block, f"dialogBody missing {token}"

    assert "sameEdgeAsPairedSidebar ? (basePriority + 0.5) : basePriority" not in perim, (
        "styledPopupHost.placementPriorityResolver must NOT apply +0.5 override over paired Sidebar"
    )
    assert 'import "../common/functions/PopupFocus.js" as PopupFocus' in perim, (
        "AbyssPerimeter must import PopupFocus.js for dialogEditorFocusHeld"
    )
    assert "readonly property bool dialogEditorFocusHeld: dialogBody.presented" in perim, (
        "AbyssPerimeter must expose dialogEditorFocusHeld"
    )
    assert "PopupFocus.editableDescendant(window.activeWindowFocusItem, dialogBody.contentParent)" in perim, (
        "dialogEditorFocusHeld must guard editable descendants inside dialogBody.contentParent"
    )
    assert "readonly property bool dialogDirectInteracting: dialogBody.presented" in perim, (
        "AbyssPerimeter must expose dialogDirectInteracting"
    )
    assert "(dialogBodyHover.hovered || window.dialogEditorFocusHeld)" in perim, (
        "dialogDirectInteracting must track dialogBodyHover.hovered and window.dialogEditorFocusHeld (not generic dialogBody.contentFocused)"
    )
    assert "readonly property bool dialogHoverAutoClosable: dialogBody._pairedWithRightPanel" in perim, (
        "AbyssPerimeter must expose dialogHoverAutoClosable for paired hover-loss dismissal"
    )
    assert "&& !window.overlayPopupActive" in perim, (
        "dialogHoverAutoClosable must pause hover-loss close while an overlay popup is active"
    )
    assert "readonly property bool dialogBlocksSidebarClose: dialogBody.open" in perim, (
        "AbyssPerimeter must expose dialogBlocksSidebarClose to unblock hover cascade close"
    )
    assert "id: dialogHoverHideTimer" in perim and 'liquid.requestHoverSurfaceClose("dialog"' in perim, (
        "AbyssPerimeter must route paired dialogBody hover-loss dismissal through liquid.requestHoverSurfaceClose"
    )
    assert "window.dialogBlocksSidebarClose" in perim and "|| dialogBody.open || GlobalStates.settingsNativeDialogOpen" not in perim, (
        "SidebarReveal.closeBlocked must unblock when dialogBody is hover-auto-closable"
    )
    assert "|| (dialogBody._pairedWithRightPanel && window.dialogDirectInteracting)" in perim, (
        "rightSidebarDirectInteracting must include paired dialogDirectInteracting"
    )
    assert "|| window.dialogDirectInteracting" in perim, (
        "screenEdgeDirectHoverActive must include dialogDirectInteracting"
    )
    assert "|| leftPanel.open || rightPanel.open || dialogBody.open" in perim, (
        "hasHoverableEdgeSurfaceOpen must include dialogBody.open"
    )

    esc_start = perim.index("function triggerEscape(event = null): void {")
    esc_end = perim.index("if (dashboardBody.presented", esc_start)
    esc_early = perim[esc_start:esc_end]
    assert "if (dialogBody.presented && liquid.activeDialog)" in esc_early, (
        "triggerEscape must dismiss dialogBody before dashboard/sidebar handlers"
    )
    assert "liquid.activeDialog.dismiss()" in esc_early, (
        "triggerEscape must invoke liquid.activeDialog.dismiss()"
    )
    assert "id: dialogBodyEscapeShortcut" in perim and "&& !liquid.popupExclusiveFocus" in perim, (
        "AbyssPerimeter must keep Escape active for dialogBody even under liquid.popupExclusiveFocus while preserving !liquid.popupExclusiveFocus on perimeterInteractiveEscapeShortcut"
    )

    for rel in (
        "modules/sidebarRight/nightLight/NightLightDialog.qml",
        "modules/sidebarRight/hotspot/HotspotDialog.qml",
        "modules/sidebarRight/volumeMixer/VolumeDialog.qml",
        "modules/sidebarRight/wifiNetworks/WifiDialog.qml",
        "modules/sidebarRight/bluetoothDevices/BluetoothDialog.qml",
    ):
        src = (ROOT / rel).read_text(encoding="utf-8")
        assert 'text: "close"' not in src, f"{rel} must not contain a Close (X) icon button"
        assert 'Translation.tr("Close")' not in src, f"{rel} must not contain a Close button label/tooltip"

    hotspot = (ROOT / "modules/sidebarRight/hotspot/HotspotDialog.qml").read_text(encoding="utf-8")
    assert "StyledFlickable {" in hotspot and "Layout.fillHeight: true" in hotspot, (
        "HotspotDialog must wrap its card in a fillHeight StyledFlickable to avoid vertical split gaps"
    )

    vol = (ROOT / "modules/sidebarRight/volumeMixer/VolumeDialog.qml").read_text(encoding="utf-8")
    assert 'text: "tune"' in vol, "VolumeDialog must keep the Volume mixer details (tune) button"

    assert "(liquid.activeDialog && !dialogBody._pairedWithRightPanel) ? dialogInputMask" in perim, (
        "Paired Right-sidebar sub-popups must stay on nativeInputMask so Bar, Edgebar anchors, Dock, Reveals, and overlayPopupBounds remain hit-testable"
    )
    mask_start = perim.index("readonly property Region dialogInputMask: Region {")
    mask_end = perim.index("readonly property Region utilityInputMask:", mask_start)
    mask_block = perim[mask_start:mask_end]
    assert (
        "dialogBody.inputBounds" in mask_block
        and "window.overlayPopupBounds" in mask_block
    ), "dialogInputMask must cover standalone dialogBody.inputBounds and overlayPopupBounds"
    native_mask_start = perim.index("readonly property Region nativeInputMask: Region {")
    native_mask_end = perim.index("function yieldCompanion(): void {", native_mask_start)
    assert "dialogBody.inputBounds" in perim[native_mask_start:native_mask_end], (
        "nativeInputMask must include dialogBody.inputBounds for paired Right-sidebar sub-popups"
    )
    qn_src = (ROOT / "modules/screenCorners/QuickNotesPopup.qml").read_text(encoding="utf-8")
    assert "enabled: root.presentationActive && !Boolean(root._liquidController?.activeDialog)" in qn_src, (
        "QuickNotesPopup Escape shortcut must yield while an Abyss activeDialog is open to avoid Qt shortcut ambiguity"
    )
    nc_src = (ROOT / "modules/notificationCenter/NotificationCenterPopup.qml").read_text(encoding="utf-8")
    assert "&& !Boolean(root._liquidController?.activeDialog)" in nc_src, (
        "NotificationCenterPopup Escape shortcut must yield while an Abyss activeDialog is open to avoid Qt shortcut ambiguity"
    )

    ctrl = (ROOT / "modules/abyss/AbyssSurfaceController.qml").read_text(encoding="utf-8")
    for token in ("property var closingDialog: null", "readonly property var presentedDialog:", "function finishClosingDialog()"):
        assert token in ctrl, f"AbyssSurfaceController missing {token}"

    wd = (ROOT / "modules/common/widgets/WindowDialog.qml").read_text(encoding="utf-8")
    assert "readonly property bool liquidRetaining: liquidOwner?.closingDialog === root" in wd
    assert "embeddedPresentation || liquidHosted || liquidRetaining" in wd

    compact = (ROOT / "modules/sidebarRight/CompactSidebarRightContent.qml").read_text(encoding="utf-8")
    assert "property bool _keepAlive: false" in compact
    assert "onLiquidRetainingChanged" in compact
    for sig in (
        "onOpenAudioOutputDialog() { root.showAudioOutputDialog = !root.showAudioOutputDialog }",
        "onOpenAudioInputDialog()  { root.showAudioInputDialog  = !root.showAudioInputDialog }",
        "onOpenBluetoothDialog()   { root.showBluetoothDialog   = !root.showBluetoothDialog }",
        "onOpenNightLightDialog()  { root.showNightLightDialog  = !root.showNightLightDialog }",
        "onOpenHotspotDialog()     { root.showHotspotDialog     = !root.showHotspotDialog }",
        "onOpenWifiDialog()        { root.showWifiDialog        = !root.showWifiDialog }",
    ):
        assert sig in compact, f"CompactSidebarRightContent missing toggle handler: {sig}"

    classic = (ROOT / "modules/sidebarRight/SidebarRightContent.qml").read_text(encoding="utf-8")
    for prop in (
        "showAudioOutputDialog",
        "showAudioInputDialog",
        "showBluetoothDialog",
        "showNightLightDialog",
        "showHotspotDialog",
        "showWifiDialog",
    ):
        assert f"root.{prop} = !root.{prop}" in classic, f"SidebarRightContent missing toggle for {prop}"

    bt = (ROOT / "modules/sidebarRight/bluetoothDevices/BluetoothDialog.qml").read_text(encoding="utf-8")
    assert "header: Item {" not in bt, "BluetoothDialog must not use header binding deviceList.height"
    assert "visible: deviceList.count === 0" in bt, "BluetoothDialog missing overlay empty state"
    assert 'liquidVacancyRole: "connectivityDialog"' in bt

    bt_item = (ROOT / "modules/sidebarRight/bluetoothDevices/BluetoothDeviceItem.qml").read_text(encoding="utf-8")
    assert "Behavior on implicitHeight" not in bt_item, (
        "BluetoothDeviceItem must not nest Behavior on implicitHeight inside DialogListItem"
    )
    assert "Behavior on Layout.topMargin" not in bt_item, (
        "BluetoothDeviceItem must not nest Behavior on Layout.topMargin inside DialogListItem"
    )
    assert "Revealer {" not in bt_item, (
        "BluetoothDeviceItem must not nest Revealer (inner Behavior on implicitHeight) inside DialogListItem"
    )
    assert "property string buttonText" not in bt_item, (
        "BluetoothDeviceItem ActionButton must not shadow RippleButton.buttonText"
    )

    wifi = (ROOT / "modules/sidebarRight/wifiNetworks/WifiDialog.qml").read_text(encoding="utf-8")
    assert "backgroundHeight: 440" not in wifi, "WifiDialog must not hardcode backgroundHeight: 440"
    assert 'liquidVacancyRole: "connectivityDialog"' in wifi

    events = (ROOT / "modules/sidebarRight/events/EventsDialog.qml").read_text(encoding="utf-8")
    assert "enabled: root.show || root.liquidRetaining" in events, "EventsDialog EventTextField must stay enabled during liquidRetaining"
    assert "_liquidDialogMode" in events, "EventsDialog missing liquid-hosted presentation guard"


TEST_QML = r'''pragma ComponentBehavior: Bound
import QtQuick
import QtQuick.Layouts
import QtTest
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.services.network
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss
import qs.modules.abyss.looks
import qs.modules.sidebarRight
import qs.modules.sidebarRight.events
import qs.modules.sidebarRight.wifiNetworks
import qs.modules.sidebarRight.bluetoothDevices
import "modules/abyss/looks/AbyssGeometry.js" as Geometry

ShellRoot {
    id: root
    property int checks: 0
    property real minDialogRightGap: 9999
    property real minRightEdgebarGap: 9999
    property real minEdgebarDialogGap: 9999
    property real restingRightDepth: 0
    property real restingRightHeight: 0
    property real restingRightY: 0
    property bool perimeterShortcutEnabled: true
    property bool edgebarOpen: false
    property real edgebarProgress: edgebarOpen ? 1 : 0
    property string rightPanelIntent: "hover"
    readonly property string snapshotDir: Quickshell.env("ALIS_DIALOG_SNAPSHOT_DIR")

    Behavior on edgebarProgress {
        enabled: AbyssStyle.motionEnabled
        NumberAnimation { duration: AbyssStyle.motionNormal; easing.type: Easing.InOutCubic }
    }

    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.deferredPanelsReady = true
    }

    AbyssSurfaceController {
        id: liquid
        outputName: "test-out"
        outputWidth: scene.width
        outputHeight: scene.height
        edgeInsets: ({ left: 10, top: 56, right: 10, bottom: 10 })
        presented: true
        dialogHost: dialogBody
    }

    FloatingWindow {
        id: win
        visible: true
        implicitWidth: 1920
        implicitHeight: 1080
        color: "#0b0e11"

        Shortcut {
            id: testPerimeterEscapeShortcut
            sequences: ["Escape"]
            context: Qt.WindowShortcut
            autoRepeat: false
            enabled: root.perimeterShortcutEnabled && (dialogBody.presented || rightPanel.presented)
            onActivated: testEscapeFallback.triggerEscape()
            onActivatedAmbiguously: testEscapeFallback.triggerEscape()
        }

        Item {
            id: testEscapeFallback
            function triggerEscape() {
                if (dialogBody.presented && liquid.activeDialog) {
                    liquid.activeDialog.dismiss()
                    return
                }
                if (rightPanel.presented && sidebar.handleEscape())
                    return
                GlobalStates.sidebarRightOpen = false
            }
        }

        Item {
            id: scene
            width: 1920
            height: 1080

            // Continuous Abyss backing surfaces ordered by z (clamped to screen bounds like AbyssField)
            Rectangle {
                visible: dialogBody.progress > 0.001 && dialogBody.record.surface.width > 0
                x: dialogBody.record.surface.x
                y: Math.max(10, dialogBody.record.surface.y)
                width: Math.max(0, Math.min(dialogBody.record.surface.width, scene.width - dialogBody.record.surface.x - 10))
                height: Math.min(scene.height - Math.max(10, dialogBody.record.surface.y) - 10, dialogBody.record.surface.height)
                radius: 22
                color: Appearance.colors.colLayer0Base
                z: dialogBody.z - 0.01
            }

            Rectangle {
                visible: rightPanel.progress > 0.001 && rightPanel.record.content.width > 0
                x: rightPanel.record.surface.x
                y: Math.max(10, rightPanel.record.surface.y)
                width: Math.max(0, Math.min(rightPanel.record.surface.width, scene.width - rightPanel.record.surface.x - 10))
                height: Math.min(scene.height - Math.max(10, rightPanel.record.surface.y) - 10, rightPanel.record.surface.height)
                radius: 22
                color: Appearance.colors.colLayer0Base
                z: rightPanel.z - 0.01
            }

            Rectangle {
                visible: edgebarHost.progress > 0.001 && edgebarHost.record.content.width > 0
                x: edgebarHost.record.surface.x
                y: Math.max(10, edgebarHost.record.surface.y)
                width: Math.max(0, Math.min(edgebarHost.record.surface.width, scene.width - edgebarHost.record.surface.x - 10))
                height: Math.min(scene.height - Math.max(10, edgebarHost.record.surface.y) - 10, edgebarHost.record.surface.height)
                radius: 22
                color: Appearance.colors.colLayer0Base
                z: edgebarHost.z - 0.01
            }

            // Production-faithful right-edge Edgebar (Notification Center, bottom-right 420x560)
            // Same priority as paired rightPanel so open-order rule (`newer = outer`, `older = inward`) holds!
            AbyssBodyHost {
                id: edgebarHost
                stableContentSize: true
                includeEdgeConnection: true
                singleExternalReveal: true
                identity: "styledPopup0"
                controller: liquid
                anchors.fill: parent
                edge: "right"
                joinedEdge: "bottom"
                outputName: "test-out"
                vacancyRole: "notificationCenter"
                stackPolicy: "pyramid"
                placementCanShiftLaterally: false
                placementIntent: "hover"
                placementPriority: rightPanel.placementPriority
                placementPriorityResolver: () => rightPanel.placementPriority
                open: root.edgebarOpen || root.edgebarProgress > 0.001
                semanticOpenOverride: root.edgebarOpen
                externalProgress: root.edgebarProgress
                embeddedItem: edgebarContent
                edgeInsets: liquid.edgeInsets
                padding: 14
                span: 560 + padding * 2
                depth: 420 + padding * 2
                minimumSpan: Math.min(span, 240)
                minimumDepth: Math.min(depth, 180)
                along: scene.height - liquid.edgeInsets.bottom - span

                Rectangle {
                    id: edgebarContent
                    parent: edgebarHost.contentParent
                    anchors.fill: parent
                    radius: 18
                    color: Appearance.colors.colLayer1Base
                    border.width: 1
                    border.color: Appearance.colors.colLayer1Hover

                    ColumnLayout {
                        anchors.fill: parent
                        anchors.margins: 16
                        spacing: 12

                        RowLayout {
                            Layout.fillWidth: true
                            MaterialSymbol {
                                text: "notifications"
                                iconSize: 20
                                color: Appearance.colors.colPrimary
                            }
                            StyledText {
                                text: "Notifications"
                                font.pixelSize: Appearance.font.pixelSize.normal
                                font.weight: Font.DemiBold
                                color: Appearance.colors.colOnLayer1
                                Layout.fillWidth: true
                            }
                            StyledText {
                                text: "Edgebar"
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colSubtext
                            }
                        }

                        Repeater {
                            model: ["Build completed", "Calendar reminder", "Bluetooth connected"]
                            delegate: Rectangle {
                                required property string modelData
                                Layout.fillWidth: true
                                implicitHeight: 62
                                radius: 14
                                color: Appearance.colors.colLayer2
                                RowLayout {
                                    anchors.fill: parent
                                    anchors.margins: 12
                                    spacing: 10
                                    MaterialSymbol {
                                        text: "notifications_active"
                                        iconSize: 18
                                        color: Appearance.colors.colPrimary
                                    }
                                    StyledText {
                                        text: parent.parent.modelData
                                        color: Appearance.colors.colOnLayer2
                                        Layout.fillWidth: true
                                    }
                                }
                            }
                        }
                        Item { Layout.fillHeight: true }
                    }
                }
            }

            // Real production-faithful rightPanel AbyssBodyHost sharing the same AbyssSurfaceController
            AbyssBodyHost {
                id: rightPanel
                stableContentSize: true
                monotonicNotificationReveal: true
                includeEdgeConnection: true
                identity: "rightPanel"
                controller: liquid
                anchors.fill: parent
                edge: "right"
                outputName: "test-out"
                vacancyRole: "systemSidebar"
                cooperativePeer: true
                placementCanShiftLaterally: false
                placementCanShiftPerpendicular: true
                placementIntent: root.rightPanelIntent
                placementPriority: 2
                placementPriorityResolver: () => 2
                minimumSpan: 420
                minimumDepth: 360
                open: GlobalStates.sidebarRightOpen
                embeddedItem: sidebarContainer
                edgeInsets: liquid.edgeInsets
                span: 700
                depth: 460
                along: (scene.height - span) / 2

                Item {
                    id: sidebarContainer
                    parent: rightPanel.contentParent
                    anchors.fill: parent

                    CompactSidebarRightContent {
                        id: sidebar
                        anchors.fill: parent
                        sidebarWidth: parent.width
                        sidebarPadding: 8
                        screenWidth: scene.width
                        screenHeight: scene.height
                        externalConnectedSurface: true
                        panelVisible: rightPanel.visualResident
                    }
                }
            }

            // Production-faithful dialogBody host (mirrors AbyssPerimeter.qml)
            AbyssBodyHost {
                id: dialogBody
                stableContentSize: true
                monotonicNotificationReveal: true
                symmetricSlideMotion: true
                padding: 14
                readonly property bool _pairedWithRightPanel:
                    (rightPanel.open || rightPanel.visualResident) && dialogBody.edge === rightPanel.edge
                z: _pairedWithRightPanel ? defaultStackZ : 20
                placementPriority: _pairedWithRightPanel ? rightPanel.placementPriority : 4
                placementPriorityResolver: () => dialogBody._pairedWithRightPanel
                    ? rightPanel.placementPriority : 4
                placementIntent: _pairedWithRightPanel ? rightPanel.placementIntent : "hover"
                placementOrderOverride: _pairedWithRightPanel && rightPanel.activationOrder > 0
                    ? (rightPanel.activationOrder - 0.5) : -1
                placementCanShiftLaterally: !_pairedWithRightPanel
                identity: "dialog"
                controller: liquid
                anchors.fill: parent
                edge: "right"
                joinedEdge: _pairedWithRightPanel ? rightPanel.joinedEdge : ""
                outputName: "test-out"
                vacancyRole: _pairedWithRightPanel
                    ? ""
                    : ((liquid.activeDialog?.liquidVacancyExpandable ?? true)
                        ? String(liquid.activeDialog?.liquidVacancyRole ?? "")
                        : "")
                vacancyExpandHorizontal: _pairedWithRightPanel
                    ? Geometry.horizontal(edge)
                    : (vacancyRole.length > 0 && !floatingPopup)
                vacancyExpandVertical: _pairedWithRightPanel
                    ? !Geometry.horizontal(edge)
                    : (vacancyRole.length > 0 && !floatingPopup)
                open: liquid.activeDialog !== null
                embeddedItem: liquid.presentedDialog
                readonly property real _dialogWidth: Math.min(
                    Math.max(280, scene.width - 20 - 72),
                    Math.round(liquid.presentedDialog?.liquidWidth ?? 370))
                readonly property real _dialogHeight: Math.min(
                    Math.max(220, scene.height - 66 - 72),
                    Math.round(liquid.presentedDialog?.liquidHeight ?? 440))
                readonly property real _rightPanelSpan: Number(rightPanel.requestedRecord?.span ?? 0) > 0
                    ? Number(rightPanel.requestedRecord.span) : Number(rightPanel.span)
                readonly property real _rightPanelDepth: Number(rightPanel.requestedRecord?.targetDepth ?? 0) > 0
                    ? Number(rightPanel.requestedRecord.targetDepth) : Number(rightPanel.depth)
                readonly property real _rightPanelAlong: Number(rightPanel.requestedRecord?.span ?? 0) > 0
                    ? Number(rightPanel.requestedRecord.along) : Number(rightPanel.along)
                readonly property real _matchedSpan: Math.min(
                    Math.max(220, (Geometry.horizontal(edge)
                        ? (scene.width - 20)
                        : (scene.height - 66)) - padding * 2),
                    _rightPanelSpan)
                readonly property real _matchedDepth: Math.min(
                    Math.max(220, (Geometry.horizontal(edge)
                        ? (scene.height - 66)
                        : (scene.width - 20)) * 0.42),
                    _rightPanelDepth)
                span: _pairedWithRightPanel
                    ? _matchedSpan
                    : ((Geometry.horizontal(edge) ? _dialogWidth : _dialogHeight) + padding * 2)
                depth: _pairedWithRightPanel
                    ? _matchedDepth
                    : ((Geometry.horizontal(edge) ? _dialogHeight : _dialogWidth) + padding * 2)
                minimumDepth: _pairedWithRightPanel ? Math.min(depth, 340) : depth
                along: _pairedWithRightPanel
                    ? _rightPanelAlong
                    : ((scene.height - span) / 2)
                edgeInsets: _pairedWithRightPanel ? rightPanel.edgeInsets : liquid.edgeInsets
                onCloseRequested: if (liquid.activeDialog) liquid.activeDialog.dismiss()

                property int openFlipCount: 0
                property int embeddedNullCount: 0
                property int readyFalseCount: 0
                onOpenChanged: openFlipCount++
                onEmbeddedItemChanged: if (embeddedItem === null) embeddedNullCount++
                onReadyChanged: if (!ready) readyFalseCount++
            }

            // Standalone EventsDialog probe (no liquidOwner) to verify standalone/planner contracts stay untouched
            EventsDialog {
                id: standaloneEventsProbe
                visible: false
                show: false
            }

            // Mock Wi-Fi APs & Bluetooth devices for populated/expanded dynamic-height tests
            Component {
                id: mockWifiComp
                WifiAccessPoint {}
            }
            Component {
                id: mockBtComp
                QtObject {
                    property string name: "Device"
                    property bool connected: false
                    property bool paired: false
                    property bool trusted: false
                    property bool batteryAvailable: false
                    property real battery: 0.75
                    property string icon: "audio-headphones"
                    signal disconnect()
                    signal connect()
                    signal forget()
                }
            }

            // Narrow (248px) embedded-popup item harness (mirrors AbyssNetworkPopup 260px - margins)
            WifiAccessPoint {
                id: mockWifiPw
                lastIpcObject: ({
                    ssid: "MyLongCorporateWiFi_5GHz_Enterprise",
                    bssid: "AA:BB:CC:DD:EE:01",
                    strength: 85,
                    frequency: 5180,
                    rate: "866 Mbit/s",
                    active: false,
                    security: "WPA2"
                })
                askingPassword: true
            }
            Column {
                id: narrowHarness
                x: 20
                y: 80
                width: 248
                spacing: 8

                WifiNetworkItem {
                    id: narrowWifiPw
                    width: 248
                    wifiNetwork: mockWifiPw
                }

                BluetoothDeviceItem {
                    id: narrowBtExpanded
                    width: 248
                    expanded: true
                    pendingAction: "disconnect"
                    actionPending: true
                    device: QtObject {
                        property string name: "Sony WH-1000XM5 Headphones"
                        property bool connected: true
                        property bool paired: true
                        property bool trusted: true
                        property bool batteryAvailable: true
                        property real battery: 0.82
                        property string icon: "audio-headphones"
                        signal disconnect()
                        signal connect()
                        signal forget()
                    }
                }
            }
        }
    }

    TestCase {
        id: test
        when: false
        optional: true

        function check(cond, msg) {
            root.checks++
            if (!cond) throw Error(msg)
        }

        function findContentFrame() {
            for (const kid of dialogBody.children) {
                if (kid && kid.clip === true && kid.children.length > 0)
                    return kid
            }
            return null
        }

        // edgebarMode:
        //   "none"   -> Right Sidebar (tier 0) | Sub-Popup (tier 1)
        //   "orderA" -> Edgebar 1st, Right Sidebar 2nd: Right Sidebar (tier 0) | Sub-Popup (tier 1) | Edgebar (tier 2)
        //   "orderB" -> Right Sidebar 1st, Edgebar 2nd: Edgebar (tier 0) | Right Sidebar (tier 1) | Sub-Popup (tier 2)
        function assertPairedOrderingAndZeroOverlap(label, edgebarMode) {
            const mode = edgebarMode === true ? "orderB" : (edgebarMode === false ? "none" : String(edgebarMode || "none"))
            if (mode === "orderB" && edgebarHost.visualResident) {
                check(edgebarHost.visualPlacementInward <= 0.5,
                    label + " [orderB]: Edgebar (newer) MUST stay anchored at inward=0, got " + edgebarHost.visualPlacementInward.toFixed(1))
                if (rightPanel.visualResident && rightPanel.record.content.width > 0 && edgebarHost.record.content.width > 0) {
                    const rightContentEnd = rightPanel.record.content.x + rightPanel.record.content.width
                    const ebContentLeft = edgebarHost.record.content.x
                    const ebGap = ebContentLeft - rightContentEnd
                    root.minRightEdgebarGap = Math.min(root.minRightEdgebarGap, ebGap)
                    check(ebGap >= -1.5,
                        label + " [orderB]: rightPanel overlapped Edgebar! rightPanel.content.right=" + rightContentEnd.toFixed(1)
                        + " > edgebar.content.x=" + ebContentLeft.toFixed(1) + " (gap=" + ebGap.toFixed(1) + "px)")
                    check(rightPanel.visualPlacementInward > 350,
                        label + " [orderB]: rightPanel (older) must stay inward beside Edgebar, got " + rightPanel.visualPlacementInward.toFixed(1))
                }
            } else if (mode === "orderA") {
                if (rightPanel.visualResident && rightPanel.open) {
                    check(rightPanel.visualPlacementInward <= 0.5,
                        label + " [orderA]: Right Sidebar (newer) MUST stay anchored at inward=0, got "
                        + rightPanel.visualPlacementInward.toFixed(1))
                }
                if (edgebarHost.visualResident) {
                    check(edgebarHost.visualPlacementInward > 350,
                        label + " [orderA]: Edgebar (older) MUST stay inward (never swap to inward=0!), got "
                        + edgebarHost.visualPlacementInward.toFixed(1))
                    if (dialogBody.visualResident && dialogBody.record.content.width > 0 && edgebarHost.record.content.width > 0) {
                        const ebContentRight = edgebarHost.record.content.x + edgebarHost.record.content.width
                        const dlgContentLeft = dialogBody.record.content.x
                        const gapEd = dlgContentLeft - ebContentRight
                        root.minEdgebarDialogGap = Math.min(root.minEdgebarDialogGap, gapEd)
                        check(gapEd >= -1.5,
                            label + " [orderA]: yielding Edgebar overlapped dialogBody! eb.right=" + ebContentRight.toFixed(1)
                            + " > dlg.x=" + dlgContentLeft.toFixed(1) + " (gap=" + gapEd.toFixed(1)
                            + "px, dProg=" + dialogBody.progress.toFixed(3)
                            + ", ebInw=" + edgebarHost.visualPlacementInward.toFixed(1) + ")")
                    } else if (rightPanel.visualResident && rightPanel.record.content.width > 0 && edgebarHost.record.content.width > 0) {
                        const ebContentRight = edgebarHost.record.content.x + edgebarHost.record.content.width
                        const rpContentLeft = rightPanel.record.content.x
                        const gapEr = rpContentLeft - ebContentRight
                        root.minRightEdgebarGap = Math.min(root.minRightEdgebarGap, gapEr)
                        check(gapEr >= -1.5,
                            label + " [orderA]: Edgebar overlapped rightPanel! eb.right=" + ebContentRight.toFixed(1)
                            + " > rp.x=" + rpContentLeft.toFixed(1) + " (gap=" + gapEr.toFixed(1) + "px)")
                    }
                }
            } else if (mode === "none" && rightPanel.visualResident && rightPanel.open) {
                check(rightPanel.visualPlacementInward <= 0.5,
                    label + ": without Edgebar, rightPanel MUST stay anchored at inward=0, got "
                    + rightPanel.visualPlacementInward.toFixed(1))
            }

            if (!rightPanel.visualResident || !dialogBody.visualResident)
                return
            const dRec = dialogBody.record
            const rRec = rightPanel.record
            if (!dRec || !rRec || rRec.content.width <= 0)
                return

            check(dialogBody.z < rightPanel.z,
                label + ": dialogBody must paint behind rightPanel (dialogZ=" + dialogBody.z + " vs rightZ=" + rightPanel.z + ")")
            check(dialogBody.visualPlacementInward > rightPanel.visualPlacementInward + 300,
                label + ": dialogBody must stay strictly inward of rightPanel (dInward="
                + dialogBody.visualPlacementInward.toFixed(1) + " rInward=" + rightPanel.visualPlacementInward.toFixed(1) + ")")

            // Even at progress == 0 / first frame, dialogBody's surface.x must never flash at Screen Edge!
            if (dRec.surface.width > 0) {
                check(dRec.surface.x <= rRec.surface.x + 1.5,
                    label + ": dialogBody surface flashed right of rightPanel's inner edge! dSurf.x="
                    + dRec.surface.x.toFixed(1) + " > rSurf.x=" + rRec.surface.x.toFixed(1)
                    + " (p=" + dialogBody.progress.toFixed(3) + ")")
            }
            if (dRec.content.width > 0) {
                const dialogContentRight = dRec.content.x + dRec.content.width
                const rightPanelContentLeft = rRec.content.x
                const gap = rightPanelContentLeft - dialogContentRight
                root.minDialogRightGap = Math.min(root.minDialogRightGap, gap)
                check(gap >= -1.5,
                    label + ": dialogBody overlapped rightPanel! dialog.content.right=" + dialogContentRight.toFixed(1)
                    + " > rightPanel.content.x=" + rightPanelContentLeft.toFixed(1)
                    + " (gap=" + gap.toFixed(1) + "px, dProg=" + dialogBody.progress.toFixed(3) + ")")
            }
        }

        function verifyNoHorizontalOverflow(dialog, label) {
            const maxX = dialog.width + 1.5
            const stack = [dialog]
            let inspected = 0
            while (stack.length > 0) {
                const item = stack.pop()
                if (!item || !item.visible || item.opacity <= 0)
                    continue
                if (item !== dialog && item.width > 0 && item.height > 0) {
                    const topLeft = item.mapToItem(dialog, 0, 0)
                    const rightEdge = topLeft.x + item.width
                    if (topLeft.x < -2.0 || rightEdge > maxX) {
                        throw Error(label + ": child overflows horizontally (" + item + ") x="
                            + topLeft.x.toFixed(1) + " right=" + rightEdge.toFixed(1)
                            + " dialogW=" + dialog.width.toFixed(1))
                    }
                    inspected++
                }
                if (item.clip)
                    continue
                const kids = item.children || []
                for (let i = 0; i < kids.length; ++i)
                    stack.push(kids[i])
            }
            check(inspected > 3, label + ": expected visible laid-out children, got " + inspected)
        }

        function findFirstListView(item) {
            const stack = [item]
            while (stack.length > 0) {
                const cur = stack.pop()
                if (!cur) continue
                if (cur.contentHeight !== undefined && cur.count !== undefined && cur.model !== undefined)
                    return cur
                const kids = cur.children || []
                for (let i = 0; i < kids.length; ++i)
                    stack.push(kids[i])
            }
            return null
        }

        function findAllTextInputs(item) {
            const out = []
            const stack = [item]
            while (stack.length > 0) {
                const cur = stack.pop()
                if (!cur) continue
                if (cur.placeholderText !== undefined && cur.text !== undefined && cur.cursorPosition !== undefined)
                    out.push(cur)
                const kids = cur.children || []
                for (let i = 0; i < kids.length; ++i)
                    stack.push(kids[i])
            }
            return out
        }

        function findByObjectName(item, name) {
            const stack = [item]
            while (stack.length > 0) {
                const cur = stack.pop()
                if (!cur) continue
                if (cur.objectName === name)
                    return cur
                const kids = cur.children || []
                for (let i = 0; i < kids.length; ++i)
                    stack.push(kids[i])
            }
            return null
        }

        function assertNoCloseButtonInHeader(dialog, headerObjectName, label) {
            const header = findByObjectName(dialog, headerObjectName)
            check(header !== null, label + ": header " + headerObjectName + " missing")
            const stack = [header]
            while (stack.length > 0) {
                const cur = stack.pop()
                if (!cur) continue
                if (cur.text === "close")
                    throw Error(label + ": unexpected Close (X) icon found in header " + headerObjectName)
                if (cur.Accessible && cur.Accessible.name === "Close")
                    throw Error(label + ": unexpected Close button found in header " + headerObjectName)
                const kids = cur.children || []
                for (let i = 0; i < kids.length; ++i)
                    stack.push(kids[i])
            }
        }

        function assertMatchesRightPanelSurface(label) {
            const dSurf = dialogBody.record.surface
            const rSurf = rightPanel.record.surface
            const expectedContentW = rightPanel.visualPlacementDepth - dialogBody.padding * 2
            const weldedEdge = dialogBody.appliedJoinedEdge.length > 0 || rightPanel.appliedJoinedEdge.length > 0
            const expectedContentH = (weldedEdge ? dialogBody.rawPresentationRecord.surface.height : rightPanel.record.surface.height) - dialogBody.padding * 2
            check(dialogBody._pairedWithRightPanel === true, label + ": _pairedWithRightPanel must be true")
            check(dialogBody.vacancyRole === "", label + ": vacancyRole must be suppressed when paired with rightPanel")
            check(Math.abs(dSurf.height - rSurf.height) <= 1.5,
                label + ": surface height mismatch dialog=" + dSurf.height.toFixed(1) + " rightPanel=" + rSurf.height.toFixed(1))
            check(Math.abs(dSurf.y - rSurf.y) <= 1.5,
                label + ": surface y mismatch dialog=" + dSurf.y.toFixed(1) + " rightPanel=" + rSurf.y.toFixed(1))
            check(Math.abs(dialogBody.visualPlacementDepth - rightPanel.visualPlacementDepth) <= 1.5,
                label + ": outer depth/width mismatch dialog=" + dialogBody.visualPlacementDepth.toFixed(1)
                + " rightPanel=" + rightPanel.visualPlacementDepth.toFixed(1))
            check(Math.abs(dialogBody.visualPlacementDepth - root.restingRightDepth) <= 1.5,
                label + ": depth drifted from restingRightDepth=" + root.restingRightDepth.toFixed(1)
                + " got " + dialogBody.visualPlacementDepth.toFixed(1))
            check(Math.abs(dialogBody.record.content.width - expectedContentW) <= 1.5,
                label + ": content width mismatch " + dialogBody.record.content.width.toFixed(1) + " vs " + expectedContentW.toFixed(1))
            check(Math.abs(dialogBody.record.content.height - expectedContentH) <= 1.5,
                label + ": content height mismatch " + dialogBody.record.content.height.toFixed(1) + " vs " + expectedContentH.toFixed(1))
        }

        function grabSnapshot(name) {
            if (!root.snapshotDir || root.snapshotDir.length === 0)
                return
            let saved = false
            const ok = scene.grabToImage(result => {
                result.saveToFile(root.snapshotDir + "/" + name + ".png")
                saved = true
            })
            check(ok, "grabToImage failed for " + name)
            tryVerify(() => saved, 3000)
        }

        function openAndVerifySlide(propName, label, headerObjectName, expectEdgebar = false, extraMidCheck = null) {
            const frame = findContentFrame()
            check(frame !== null, label + ": contentFrame missing")
            const baseRightInward = rightPanel.visualPlacementInward

            sidebar[propName] = true
            tryVerify(() => liquid.activeDialog !== null && dialogBody.open, 2000)
            const dlg = liquid.activeDialog

            // Frame-0 race check BEFORE waiting: pyramidPresentationActive and origin anchored to rightPanel's inner edge!
            check(dialogBody.pyramidPresentationActive === true,
                label + ": frame-0 pyramidPresentationActive must already be true")
            const origin0 = dialogBody._effectivePyramidOrigin
            check(origin0 !== null && Math.abs(origin0.surface.x - rightPanel.record.surface.x) <= 2.5,
                label + ": frame-0 pyramid origin must anchor at rightPanel.surface.x ("
                + rightPanel.record.surface.x.toFixed(1) + "), got "
                + (origin0 ? origin0.surface.x.toFixed(1) : "null"))
            assertPairedOrderingAndZeroOverlap(label + "-open-frame0", expectEdgebar)

            // Sample mid-open slide at 12ms cadence: slides cleanly OUT FROM rightPanel's inner edge
            let sawMidOpen = false
            let prevP = -1
            let prevSurfX = dialogBody.record.surface.x
            for (let i = 0; i < 45; ++i) {
                assertPairedOrderingAndZeroOverlap(label + "-open-frame" + i, expectEdgebar)
                check(Math.abs(rightPanel.visualPlacementInward - baseRightInward) <= 1.5,
                    label + ": opening dialogBody MUST NOT shift rightPanel (base="
                    + baseRightInward.toFixed(1) + " now=" + rightPanel.visualPlacementInward.toFixed(1) + ")")
                const p = dialogBody.progress
                const sx = dialogBody.record.surface.x
                if (p > 0.02 && p < 0.98) {
                    sawMidOpen = true
                    check(frame.opacity === 1, label + ": open slide must not fade (opacity=" + frame.opacity + ")")
                    check(dlg.visible, label + ": dialog must be visible while sliding open")
                    check(sx <= prevSurfX + 1.5,
                        label + ": open slide surface.x must travel leftward from rightPanel (" + prevSurfX.toFixed(1) + " -> " + sx.toFixed(1) + ")")
                    if (typeof extraMidCheck === "function")
                        extraMidCheck(dlg, p)
                }
                if (prevP >= 0)
                    check(p >= prevP - 0.002, label + ": open slide must be monotonic (" + prevP + " -> " + p + ")")
                prevP = p
                prevSurfX = sx
                if (p >= 0.999)
                    break
                wait(12)
            }
            tryVerify(() => dialogBody.progress >= 0.999 && dialogBody.acceptsInput, 2000)
            assertPairedOrderingAndZeroOverlap(label + "-open-settled", expectEdgebar)
            check(sawMidOpen, label + ": open animation snapped without intermediate slide frames")
            assertMatchesRightPanelSurface(label)
            if (headerObjectName && headerObjectName.length > 0)
                assertNoCloseButtonInHeader(dlg, headerObjectName, label)
            verifyNoHorizontalOverflow(dlg, label)
            return dlg
        }

        function openAndVerifySlideNoMatch(propName, label) {
            sidebar[propName] = true
            tryVerify(() => liquid.activeDialog !== null && dialogBody.open, 2000)
            const dlg = liquid.activeDialog
            tryVerify(() => dialogBody.progress >= 0.999 && dialogBody.acceptsInput, 2000)
            verifyNoHorizontalOverflow(dlg, label)
            return dlg
        }

        function closeAndVerifySlide(propName, label, extraMidCheck = null, expectEdgebar = false) {
            const frame = findContentFrame()
            const closingRef = liquid.activeDialog
            check(closingRef !== null, label + ": no active dialog to close")
            const baseRightInward = rightPanel.visualPlacementInward

            sidebar[propName] = false
            check(liquid.activeDialog === null, label + ": activeDialog must clear immediately on close")
            check(!dialogBody.open && !dialogBody.acceptsInput, label + ": input must revoke immediately on close")
            check(liquid.closingDialog === closingRef, label + ": closingDialog must retain item during slide-out")
            check(closingRef.liquidRetaining === true && closingRef.visible === true,
                label + ": closing dialog must stay visible behind sliding clip")
            check(dialogBody.pyramidClosing === true,
                label + ": closing inward dialogBody must engage pyramidClosing into rightPanel's inner edge")

            let sawMidClose = false
            let prevP = dialogBody.progress
            let prevSurfX = dialogBody.record.surface.x
            for (let i = 0; i < 45; ++i) {
                wait(12)
                assertPairedOrderingAndZeroOverlap(label + "-close-frame" + i, expectEdgebar)
                check(Math.abs(rightPanel.visualPlacementInward - baseRightInward) <= 1.5,
                    label + ": closing dialogBody MUST NOT shift rightPanel (base="
                    + baseRightInward.toFixed(1) + " now=" + rightPanel.visualPlacementInward.toFixed(1) + ")")
                const p = dialogBody.progress
                const sx = dialogBody.record.surface.x
                if (p > 0.02 && p < 0.98) {
                    sawMidClose = true
                    check(frame.opacity === 1, label + ": close slide must not fade (opacity=" + frame.opacity + ")")
                    check(frame.enabled === true && closingRef.enabled === true,
                        label + ": close slide must not flash controls disabled/dimmed")
                    check(liquid.closingDialog === closingRef && closingRef.visible,
                        label + ": content disappeared mid-close slide at p=" + p)
                    check(sx >= prevSurfX - 1.5,
                        label + ": close slide surface.x must travel rightward back into rightPanel (" + prevSurfX.toFixed(1) + " -> " + sx.toFixed(1) + ")")
                    if (typeof extraMidCheck === "function")
                        extraMidCheck(closingRef, p)
                }
                check(p <= prevP + 0.002, label + ": close slide must be monotonic (" + prevP + " -> " + p + ")")
                prevP = p
                prevSurfX = sx
                if (p <= 0.001)
                    break
            }
            tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null && liquid.presentedDialog === null, 2500)
            check(Math.abs(rightPanel.visualPlacementInward - baseRightInward) <= 1.5,
                label + ": rightPanel inward drifted after dialog close")
            check(sawMidClose, label + ": close animation snapped without intermediate slide frames")
        }

        function sampleHandoffFrames(label, steps, expectEdgebar = false) {
            for (let i = 0; i < steps; ++i) {
                assertPairedOrderingAndZeroOverlap(label + "-frame" + i, expectEdgebar)
                wait(12)
            }
            tryVerify(() => dialogBody.progress >= 0.999, 2000)
            assertPairedOrderingAndZeroOverlap(label + "-settled", expectEdgebar)
        }

        function waitForDialogListItemHeightSettled(item, label) {
            const deadline = Date.now() + Math.max(1500, Appearance.animation.elementMove.duration + 800)
            let stableFrames = 0
            let prevH = -1
            while (Date.now() < deadline) {
                const expectedH = item.contentItem.implicitHeight + item.verticalPadding * 2
                const h = item.height
                const ih = item.implicitHeight
                if (expectedH > 0
                        && Math.abs(h - expectedH) <= 0.5
                        && Math.abs(ih - expectedH) <= 0.5
                        && Math.abs(h - prevH) <= 0.25) {
                    stableFrames++
                    if (stableFrames >= 5)
                        return h
                } else {
                    stableFrames = 0
                }
                prevH = h
                wait(25)
            }
            const finalExpected = item.contentItem.implicitHeight + item.verticalPadding * 2
            throw Error(label + ": DialogListItem height failed to settle (height="
                + item.height.toFixed(1) + ", implicitHeight=" + item.implicitHeight.toFixed(1)
                + ", expected=" + finalExpected.toFixed(1) + ")")
        }

        function assertBluetoothItemExpandedUnclipped(btItem, label) {
            const expectedH = btItem.contentItem.implicitHeight + btItem.verticalPadding * 2
            check(Math.abs(btItem.height - expectedH) <= 1.0,
                label + ": expanded BluetoothDeviceItem height mismatch (height=" + btItem.height.toFixed(1)
                + " vs expected=" + expectedH.toFixed(1) + ")")
            const actionsContainer = findByObjectName(btItem, "bluetoothDeviceActionsContainer")
            const actionsRow = findByObjectName(btItem, "bluetoothDeviceActionsRow")
            const connectBtn = findByObjectName(btItem, "bluetoothDeviceConnectButton")
            const forgetBtn = findByObjectName(btItem, "bluetoothDeviceForgetButton")
            check(actionsContainer !== null && actionsContainer.visible,
                label + ": bluetoothDeviceActionsContainer missing or hidden")
            check(actionsRow !== null && actionsRow.visible,
                label + ": bluetoothDeviceActionsRow missing or hidden")
            check(connectBtn !== null && connectBtn.visible,
                label + ": Disconnect/Connect button missing or hidden")
            const minContainerH = actionsRow.implicitHeight + Number(actionsContainer.topGap ?? 0)
            check(actionsContainer.height >= minContainerH - 0.5,
                label + ": actionsContainer clipped actionsRow! containerH="
                + actionsContainer.height.toFixed(1) + " < minContainerH="
                + minContainerH.toFixed(1))

            const targets = [
                { name: "actionsRow", item: actionsRow },
                { name: "connectBtn(" + connectBtn.buttonText + ")", item: connectBtn }
            ]
            if (btItem.isPaired) {
                check(forgetBtn !== null && forgetBtn.visible,
                    label + ": Forget button missing or hidden on paired device")
                targets.push({ name: "forgetBtn(" + forgetBtn.buttonText + ")", item: forgetBtn })
            }

            const maxAllowedBottom = btItem.height - btItem.verticalPadding + 1.0
            for (const t of targets) {
                const topLeft = t.item.mapToItem(btItem, 0, 0)
                const bottomRight = t.item.mapToItem(btItem, t.item.width, t.item.height)
                check(t.item.height >= 28 && t.item.width > 20,
                    label + ": " + t.name + " collapsed size " + t.item.width.toFixed(1) + "x" + t.item.height.toFixed(1))
                check(topLeft.y >= btItem.verticalPadding - 1.0,
                    label + ": " + t.name + " clipped at top (y=" + topLeft.y.toFixed(1)
                    + " < pad=" + btItem.verticalPadding + ")")
                check(bottomRight.y <= maxAllowedBottom && bottomRight.y <= btItem.height - 0.5,
                    label + ": " + t.name + " clipped at bottom! bottom=" + bottomRight.y.toFixed(1)
                    + " > maxAllowed=" + maxAllowedBottom.toFixed(1)
                    + " (itemH=" + btItem.height.toFixed(1) + ")")
                check(topLeft.x >= -1.0 && bottomRight.x <= btItem.width + 1.0,
                    label + ": " + t.name + " clipped horizontally (x=" + topLeft.x.toFixed(1)
                    + " right=" + bottomRight.x.toFixed(1) + " itemW=" + btItem.width.toFixed(1) + ")")
            }
        }

        function run() {
            let err = null
            const createdMocks = []
            try {
                tryCompare(Config, "ready", true, 5000)
                Config.setNestedValues({
                    "panelFamily": "abyss",
                    "performance.reduceAnimations": false,
                    "abyss.motion.intensity": 0.6,
                    "light.night.automatic": false,
                    "light.antiFlashbang.enable": false
                })
                GlobalStates.sidebarRightOpen = true
                tryVerify(() => rightPanel.progress >= 0.999 && rightPanel.ready && rightPanel.visualPlacementInward <= 0.5, 3000)
                wait(80)
                root.restingRightDepth = rightPanel.visualPlacementDepth
                root.restingRightHeight = rightPanel.record.surface.height
                root.restingRightY = rightPanel.record.surface.y

                // ══════════════════════════════════════════════════════════════════
                // PART 1: WITHOUT EDGEBAR (2-panel: Right Sidebar + Sub-Popup)
                // Right Sidebar stays anchored at inward=0; Sub-Popup sits beside it
                // and slides out from / back into Right Sidebar's inner edge.
                // ══════════════════════════════════════════════════════════════════

                // 1. Night Light (default compact, then Automatic + Anti-flashbang expanded)
                const nightDlg = openAndVerifySlide("showNightLightDialog", "NightLight-default", "nightLightDialogHeader", false)
                wait(80)
                grabSnapshot("01_night_light_compact")

                Config.setNestedValues({
                    "light.night.automatic": true,
                    "light.antiFlashbang.enable": true
                })
                sampleHandoffFrames("NightLight-expand", 20, false)
                assertMatchesRightPanelSurface("NightLight-expanded")
                verifyNoHorizontalOverflow(nightDlg, "NightLight-expanded")
                grabSnapshot("02_night_light_expanded")
                closeAndVerifySlide("showNightLightDialog", "NightLight", null, false)

                // 2. Hotspot + Mid-flight reopen reversal + Direct handoff
                const hotspotDlg = openAndVerifySlide("showHotspotDialog", "Hotspot", "hotspotDialogHeader", false)
                wait(80)
                const hotspotHeader = findByObjectName(hotspotDlg, "hotspotDialogHeader")
                const hotspotInputs = findAllTextInputs(hotspotDlg)
                check(hotspotInputs.length >= 2, "HotspotDialog must expose SSID and Password TextFields")
                const headerBottomY = hotspotHeader.mapToItem(hotspotDlg, 0, hotspotHeader.height).y
                const inputYs = hotspotInputs.map(f => f.mapToItem(hotspotDlg, 0, 0).y)
                const firstInputTopY = Math.min(...inputYs)
                check(firstInputTopY - headerBottomY < 80,
                    "Hotspot card split away from header! headerBottom=" + headerBottomY.toFixed(1)
                    + " firstInputTop=" + firstInputTopY.toFixed(1) + " all=" + JSON.stringify(inputYs))
                grabSnapshot("03_hotspot")
                check(hotspotDlg.showPassword === false, "Hotspot password must start hidden")
                hotspotDlg.showPassword = true
                check(hotspotDlg.showPassword === true, "Hotspot password visibility toggle works")

                // Mid-flight close -> reopen reversal with continuous overlap sampling
                sidebar.showHotspotDialog = false
                for (let i = 0; i < 12; ++i) {
                    wait(12)
                    assertPairedOrderingAndZeroOverlap("Hotspot-preReversal-" + i, false)
                    if (dialogBody.progress < 0.80)
                        break
                }
                check(liquid.closingDialog === hotspotDlg && dialogBody.progress > 0.05 && dialogBody.progress < 0.95,
                    "Hotspot must be mid-slide before reversal (p=" + dialogBody.progress + ")")
                sidebar.showHotspotDialog = true
                check(liquid.activeDialog === hotspotDlg && liquid.closingDialog === null,
                    "Mid-flight reopen must reclaim same dialog without destroy/recreate")
                sampleHandoffFrames("Hotspot-reopenReversal", 26, false)
                assertMatchesRightPanelSurface("Hotspot-afterReversal")

                // Direct handoff: Hotspot -> NightLight (zero dimension jump, zero overlap)
                sidebar.showNightLightDialog = true
                tryVerify(() => liquid.activeDialog !== null && liquid.activeDialog !== hotspotDlg, 2000)
                sampleHandoffFrames("Handoff-HotspotToNightLight", 24, false)
                assertMatchesRightPanelSurface("NightLight-afterHandoff")
                let grabbedMidSlide = false
                closeAndVerifySlide("showNightLightDialog", "NightLight-afterHandoff", (_dlg, p) => {
                    if (!grabbedMidSlide && p > 0.25 && p < 0.75) {
                        grabbedMidSlide = true
                        grabSnapshot("13_mid_slide_sync")
                    }
                }, false)

                // 3. Audio Output -> Direct atomic handoff to Audio Input
                const outDlg = openAndVerifySlide("showAudioOutputDialog", "AudioOutput", "volumeDialogHeader", false)
                check(outDlg.isSink === true, "AudioOutput must have isSink=true")
                wait(80)
                grabSnapshot("04_audio_output")

                dialogBody.openFlipCount = 0
                dialogBody.embeddedNullCount = 0
                dialogBody.readyFalseCount = 0
                sidebar.showAudioInputDialog = true
                tryVerify(() => liquid.activeDialog !== null && liquid.activeDialog !== outDlg, 2000)
                const inDlg = liquid.activeDialog
                check(inDlg.isSink === false, "AudioInput must have isSink=false")
                check(sidebar.showAudioOutputDialog === false, "Direct handoff must dismiss previous dialog flag")
                check(liquid.closingDialog === null, "Direct handoff must not leave stale closingDialog")
                check(dialogBody.openFlipCount === 0, "Direct handoff must not flip dialogBody.open, got " + dialogBody.openFlipCount)
                check(dialogBody.embeddedNullCount === 0, "Direct handoff must not blip embeddedItem=null, got " + dialogBody.embeddedNullCount)
                check(dialogBody.readyFalseCount === 0, "Direct handoff must not drop ready=false, got " + dialogBody.readyFalseCount)
                sampleHandoffFrames("Handoff-OutputToInput", 24, false)
                assertMatchesRightPanelSurface("AudioInput")
                assertNoCloseButtonInHeader(inDlg, "volumeDialogHeader", "AudioInput")
                verifyNoHorizontalOverflow(inDlg, "AudioInput")
                grabSnapshot("05_audio_input")

                // Mid-flight close -> open DIFFERENT dialog (AudioInput -> Hotspot)
                sidebar.showAudioInputDialog = false
                for (let i = 0; i < 12; ++i) {
                    wait(12)
                    assertPairedOrderingAndZeroOverlap("AudioInput-preSwitch-" + i, false)
                    if (dialogBody.progress < 0.80)
                        break
                }
                check(liquid.closingDialog === inDlg && dialogBody.progress > 0.05 && dialogBody.progress < 0.95,
                    "AudioInput must be mid-close before switching to Hotspot (p=" + dialogBody.progress + ")")
                dialogBody.embeddedNullCount = 0
                dialogBody.readyFalseCount = 0
                sidebar.showHotspotDialog = true
                tryVerify(() => liquid.activeDialog !== null && liquid.activeDialog.showPassword !== undefined, 2000)
                check(dialogBody.embeddedNullCount === 0, "Mid-close switch must not blip embeddedItem=null")
                check(dialogBody.readyFalseCount === 0, "Mid-close switch must not drop ready=false")
                check(liquid.closingDialog === null, "Mid-close switch must clear prior closingDialog")
                sampleHandoffFrames("Switch-AudioInputToHotspot", 26, false)
                assertMatchesRightPanelSurface("Hotspot-afterSwitch")
                closeAndVerifySlide("showHotspotDialog", "Hotspot-afterSwitch", null, false)

                // 4. Wi-Fi (empty, 1 item, 5 items, password expanded + Esc, 15 items scrollable)
                const wifiDlg = openAndVerifySlide("showWifiDialog", "Wifi-empty", "wifiDialogHeader", false)
                check(wifiDlg.liquidVacancyRole === "connectivityDialog", "Wifi must preserve connectivityDialog vacancy role")
                wait(80)
                grabSnapshot("06_wifi_empty")

                const mockAps = []
                const ssids = ["Alis_5G_Office", "Home_Fiber_6E", "Studio_Guest", "CoffeeShop_Free", "Lab_Mesh_01",
                               "Neighbor_5G", "IoT_Bridge", "MeetingRoom_A", "Printer_Direct", "Backyard_Ext",
                               "Studio_5G_Pro", "Workshop_AP", "Lab_5G_East", "Lounge_WiFi", "Guest_Fast"]
                for (let i = 0; i < ssids.length; ++i) {
                    const ap = mockWifiComp.createObject(root, {
                        lastIpcObject: ({
                            ssid: ssids[i],
                            bssid: "AA:BB:CC:DD:EE:0" + i,
                            strength: 95 - i * 5,
                            frequency: i % 2 === 0 ? 5180 : 2437,
                            rate: "866 Mbit/s",
                            active: i === 0,
                            security: i === 3 ? "" : "WPA2"
                        })
                    })
                    createdMocks.push(ap)
                    mockAps.push(ap)
                }

                wifiDlg.networksSource = mockAps.slice(0, 1)
                sampleHandoffFrames("Wifi-1item", 16, false)
                assertMatchesRightPanelSurface("Wifi-1item")

                wifiDlg.networksSource = mockAps.slice(0, 5)
                sampleHandoffFrames("Wifi-5items", 16, false)
                assertMatchesRightPanelSurface("Wifi-5items")
                verifyNoHorizontalOverflow(wifiDlg, "Wifi-5items")
                grabSnapshot("07_wifi_populated")

                mockAps[1].askingPassword = true
                sampleHandoffFrames("Wifi-password", 16, false)
                assertMatchesRightPanelSurface("Wifi-password")
                verifyNoHorizontalOverflow(wifiDlg, "Wifi-password")
                grabSnapshot("08_wifi_password")

                const wifiPwFields = findAllTextInputs(wifiDlg).filter(f => f.visible)
                check(wifiPwFields.length >= 1, "Wifi password prompt must expose visible MaterialTextField")
                wifiPwFields[0].forceActiveFocus()
                tryVerify(() => wifiPwFields[0].activeFocus === true, 1500)
                keyClick(Qt.Key_Escape)
                tryVerify(() => liquid.activeDialog === null && sidebar.showWifiDialog === false, 2000)
                check(GlobalStates.sidebarRightOpen === true && rightPanel.open === true,
                    "Esc from focused Wi-Fi password field must close ONLY WifiDialog and keep rightPanel open")
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)
                mockAps[1].askingPassword = false

                const wifiDlgLong = openAndVerifySlide("showWifiDialog", "Wifi-15items", "wifiDialogHeader", false)
                wifiDlgLong.networksSource = mockAps
                sampleHandoffFrames("Wifi-15items", 16, false)
                const wifiList = findFirstListView(wifiDlgLong)
                assertMatchesRightPanelSurface("Wifi-15items")
                check(wifiList !== null && wifiList.contentHeight > wifiList.height,
                    "Wifi 15-item list must scroll cleanly (contentH=" + wifiList?.contentHeight + ", viewH=" + wifiList?.height + ")")
                verifyNoHorizontalOverflow(wifiDlgLong, "Wifi-15items")
                closeAndVerifySlide("showWifiDialog", "Wifi", null, false)

                // 5. Bluetooth
                const btDlg = openAndVerifySlide("showBluetoothDialog", "Bluetooth-live", "bluetoothDialogHeader", false)
                check(btDlg.liquidVacancyRole === "connectivityDialog", "Bluetooth must preserve connectivityDialog vacancy role")

                btDlg.devicesSource = []
                sampleHandoffFrames("Bluetooth-empty", 16, false)
                assertMatchesRightPanelSurface("Bluetooth-empty")
                verifyNoHorizontalOverflow(btDlg, "Bluetooth-empty")
                grabSnapshot("09_bluetooth_empty")

                const mockBts = []
                const btDefs = [
                    { name: "M71 3.0", connected: false, paired: true, batteryAvailable: false, icon: "input-keyboard" },
                    { name: "Sony WH-1000XM5", connected: true, paired: true, batteryAvailable: true, battery: 0.84, icon: "audio-headphones" },
                    { name: "MX Master 3S", connected: true, paired: true, batteryAvailable: true, battery: 0.62, icon: "input-mouse" },
                    { name: "AirPods Pro", connected: false, paired: true, batteryAvailable: false, icon: "audio-headphones" },
                    { name: "Xbox Controller", connected: false, paired: false, batteryAvailable: false, icon: "input-gaming" },
                    { name: "Keychron Q1 Pro", connected: false, paired: true, batteryAvailable: false, icon: "input-keyboard" },
                    { name: "JBL Flip 6", connected: false, paired: false, batteryAvailable: false, icon: "audio-speakers" },
                    { name: "Pixel Buds", connected: false, paired: false, batteryAvailable: false, icon: "audio-headphones" },
                    { name: "Trackpad Magic", connected: false, paired: false, batteryAvailable: false, icon: "input-mouse" },
                    { name: "Desk Lamp BLE", connected: false, paired: false, batteryAvailable: false, icon: "bluetooth" },
                    { name: "Studio Monitor", connected: false, paired: false, batteryAvailable: false, icon: "audio-speakers" },
                    { name: "GamePad Pro", connected: false, paired: false, batteryAvailable: false, icon: "input-gaming" },
                    { name: "Keychron K8", connected: false, paired: true, batteryAvailable: false, icon: "input-keyboard" },
                    { name: "Bose QC Ultra", connected: false, paired: false, batteryAvailable: false, icon: "audio-headphones" },
                    { name: "Logi Lift", connected: false, paired: false, batteryAvailable: false, icon: "input-mouse" }
                ]
                for (let i = 0; i < btDefs.length; ++i) {
                    const dev = mockBtComp.createObject(root, btDefs[i])
                    createdMocks.push(dev)
                    mockBts.push(dev)
                }

                btDlg.devicesSource = mockBts.slice(0, 1)
                sampleHandoffFrames("Bluetooth-single", 16, false)
                assertMatchesRightPanelSurface("Bluetooth-single")
                verifyNoHorizontalOverflow(btDlg, "Bluetooth-single")
                grabSnapshot("10_bluetooth_single")

                btDlg.devicesSource = mockBts.slice(0, 5)
                sampleHandoffFrames("Bluetooth-5items", 16, false)
                const btList = findFirstListView(btDlg)
                check(btList !== null && btList.itemAtIndex(0) !== null, "Bluetooth first delegate must exist")
                const btFirst = btList.itemAtIndex(0)
                check(btFirst.device && btFirst.device.name === "MX Master 3S",
                    "Bluetooth first delegate must be MX Master 3S, got " + btFirst.device?.name)
                const btFirstCollapsedH = waitForDialogListItemHeightSettled(btFirst, "Bluetooth-first-collapsed")
                const btFirstActionsCont = findByObjectName(btFirst, "bluetoothDeviceActionsContainer")
                const btFirstActionsRow = findByObjectName(btFirst, "bluetoothDeviceActionsRow")
                const btFirstConnectBtn = findByObjectName(btFirst, "bluetoothDeviceConnectButton")
                const btFirstForgetBtn = findByObjectName(btFirst, "bluetoothDeviceForgetButton")
                check(btFirstActionsCont !== null && !btFirstActionsCont.visible,
                    "Collapsed BluetoothDeviceItem must keep actionsContainer hidden")

                // Real pointer click on header expands the device card cleanly
                mouseClick(btFirst, 40, 18)
                tryVerify(() => btFirst.expanded === true, 1500)
                sampleHandoffFrames("Bluetooth-5items-expanded", 16, false)
                const btFirstExpandedH = waitForDialogListItemHeightSettled(btFirst, "Bluetooth-first-expanded")
                check(btFirstExpandedH > btFirstCollapsedH + 25,
                    "Bluetooth expanded height must grow beyond collapsed height ("
                    + btFirstExpandedH.toFixed(1) + " vs " + btFirstCollapsedH.toFixed(1) + ")")
                assertBluetoothItemExpandedUnclipped(btFirst, "Bluetooth-5items-expanded")
                assertMatchesRightPanelSurface("Bluetooth-5items-expanded")
                verifyNoHorizontalOverflow(btDlg, "Bluetooth-5items-expanded")
                grabSnapshot("11_bluetooth_populated")

                // Real pointer clicks on Disconnect & Forget must invoke device actions without collapsing card
                let btDisconnectCount = 0
                let btForgetCount = 0
                const onBtDisc = () => { btDisconnectCount++ }
                const onBtForg = () => { btForgetCount++ }
                btFirst.device.disconnect.connect(onBtDisc)
                btFirst.device.forget.connect(onBtForg)
                const btDiscPt = btFirstConnectBtn.mapToItem(btFirst, btFirstConnectBtn.width / 2, btFirstConnectBtn.height / 2)
                mouseClick(btFirst, btDiscPt.x, btDiscPt.y)
                wait(30)
                check(btDisconnectCount === 1 && btFirst.expanded === true && btFirst.pendingAction === "disconnect",
                    "Clicking Disconnect must emit device.disconnect() and keep item expanded")
                btFirst.finishAction()
                const btForgPt = btFirstForgetBtn.mapToItem(btFirst, btFirstForgetBtn.width / 2, btFirstForgetBtn.height / 2)
                mouseClick(btFirst, btForgPt.x, btForgPt.y)
                wait(30)
                check(btForgetCount === 1 && btFirst.expanded === true && btFirst.pendingAction === "forget",
                    "Clicking Forget must emit device.forget() and keep item expanded")
                btFirst.finishAction()
                btFirst.device.disconnect.disconnect(onBtDisc)
                btFirst.device.forget.disconnect(onBtForg)

                // Smooth collapse wipe: actions stay visible at exact Y without jumping while shrinking, then hide
                const btFirstRowYExpanded = btFirstActionsRow.mapToItem(btFirst, 0, 0).y
                mouseClick(btFirst, 40, 18)
                tryVerify(() => btFirst.expanded === false, 1500)
                wait(60)
                check(btFirst.height > btFirstCollapsedH + 5,
                    "Bluetooth collapse must animate smoothly instead of snapping (h=" + btFirst.height.toFixed(1) + ")")
                check(btFirstActionsCont.visible === true && btFirstActionsCont.enabled === false,
                    "Bluetooth collapse must keep actions visible (disabled) during wipe instead of popping out")
                const btFirstRowYMidCollapse = btFirstActionsRow.mapToItem(btFirst, 0, 0).y
                check(Math.abs(btFirstRowYMidCollapse - btFirstRowYExpanded) <= 0.5,
                    "Bluetooth actionsRow jumped vertically during collapse (" + btFirstRowYExpanded.toFixed(1)
                    + " -> " + btFirstRowYMidCollapse.toFixed(1) + ")")
                const btFirstRecollapsedH = waitForDialogListItemHeightSettled(btFirst, "Bluetooth-first-recollapsed")
                check(Math.abs(btFirstRecollapsedH - btFirstCollapsedH) <= 1.5,
                    "Bluetooth recollapsed height mismatch (" + btFirstRecollapsedH.toFixed(1)
                    + " vs " + btFirstCollapsedH.toFixed(1) + ")")
                check(btFirstActionsCont.visible === false && btFirst._closingActions === false,
                    "Bluetooth actionsContainer must hide cleanly once collapse finishes")

                // Rapid mid-animation toggle reversals settle cleanly without clipping or stuck height
                btFirst.expanded = true
                wait(80)
                btFirst.expanded = false
                wait(80)
                btFirst.expanded = true
                const btFirstRevExpH = waitForDialogListItemHeightSettled(btFirst, "Bluetooth-rapid-rev-expand")
                check(Math.abs(btFirstRevExpH - btFirstExpandedH) <= 1.5,
                    "Rapid toggle expand height drift (" + btFirstRevExpH.toFixed(1) + " vs " + btFirstExpandedH.toFixed(1) + ")")
                assertBluetoothItemExpandedUnclipped(btFirst, "Bluetooth-rapid-rev-expand")
                btFirst.expanded = false
                wait(70)
                btFirst.expanded = true
                wait(60)
                btFirst.expanded = false
                const btFirstRevColH = waitForDialogListItemHeightSettled(btFirst, "Bluetooth-rapid-rev-collapse")
                check(Math.abs(btFirstRevColH - btFirstCollapsedH) <= 1.5 && !btFirstActionsCont.visible,
                    "Rapid toggle collapse failed to settle cleanly")

                // Reduced-motion mode (performance.reduceAnimations = true) snaps expand/collapse cleanly
                Config.setNestedValue("performance.reduceAnimations", true)
                wait(60)
                btFirst.expanded = true
                wait(40)
                const btFirstReducedExpH = waitForDialogListItemHeightSettled(btFirst, "Bluetooth-reduced-expand")
                check(Math.abs(btFirstReducedExpH - btFirstExpandedH) <= 1.5,
                    "Reduced-motion expand height mismatch (" + btFirstReducedExpH.toFixed(1) + " vs " + btFirstExpandedH.toFixed(1) + ")")
                assertBluetoothItemExpandedUnclipped(btFirst, "Bluetooth-reduced-expand")
                btFirst.expanded = false
                wait(40)
                const btFirstReducedColH = waitForDialogListItemHeightSettled(btFirst, "Bluetooth-reduced-collapse")
                check(Math.abs(btFirstReducedColH - btFirstCollapsedH) <= 1.5 && !btFirstActionsCont.visible,
                    "Reduced-motion collapse failed to settle cleanly")
                Config.setNestedValue("performance.reduceAnimations", false)
                wait(60)

                const btUnpaired = btList.itemAtIndex(4)
                check(btUnpaired !== null && btUnpaired.isPaired === false,
                    "Bluetooth 5th delegate must be unpaired Xbox Controller")
                btUnpaired.expanded = true
                waitForDialogListItemHeightSettled(btUnpaired, "Bluetooth-unpaired-expanded")
                assertBluetoothItemExpandedUnclipped(btUnpaired, "Bluetooth-unpaired-expanded")
                // Dynamic pairing/connecting & forgetting while expanded must settle unclipped
                const unpairedDevObj = btUnpaired.device
                unpairedDevObj.paired = true
                unpairedDevObj.connected = true
                unpairedDevObj.batteryAvailable = true
                waitForDialogListItemHeightSettled(btUnpaired, "Bluetooth-unpaired-became-paired")
                assertBluetoothItemExpandedUnclipped(btUnpaired, "Bluetooth-unpaired-became-paired")
                unpairedDevObj.connected = false
                unpairedDevObj.paired = false
                unpairedDevObj.batteryAvailable = false
                waitForDialogListItemHeightSettled(btUnpaired, "Bluetooth-unpaired-forgot")
                assertBluetoothItemExpandedUnclipped(btUnpaired, "Bluetooth-unpaired-forgot")
                btUnpaired.expanded = false
                waitForDialogListItemHeightSettled(btUnpaired, "Bluetooth-unpaired-recollapsed")

                btDlg.devicesSource = mockBts
                sampleHandoffFrames("Bluetooth-15items", 16, false)
                assertMatchesRightPanelSurface("Bluetooth-15items")
                check(btList.contentHeight > btList.height,
                    "Bluetooth 15-item list must scroll cleanly (contentH=" + btList.contentHeight + ", viewH=" + btList.height + ")")
                verifyNoHorizontalOverflow(btDlg, "Bluetooth-15items")
                closeAndVerifySlide("showBluetoothDialog", "Bluetooth", null, false)

                // 6. EventsDialog
                check(standaloneEventsProbe.backgroundHeight === 600,
                    "Standalone modal EventsDialog must retain backgroundHeight=600, got " + standaloneEventsProbe.backgroundHeight)
                const eventsDlg = openAndVerifySlide("showEventsDialog", "Events", "", false)
                check(eventsDlg._liquidDialogMode === true, "EventsDialog must detect liquid-hosted mode")
                wait(80)
                grabSnapshot("12_events_dialog")
                closeAndVerifySlide("showEventsDialog", "Events", (closingEvents, p) => {
                    const fields = findAllTextInputs(closingEvents)
                    check(fields.length >= 2, "EventsDialog must expose title/description EventTextFields")
                    for (const f of fields) {
                        check(f.enabled === true,
                            "EventsDialog EventTextField dimmed/disabled mid-close slide at p=" + p.toFixed(3))
                    }
                }, false)

                // 7. Rock-solid Esc dismissal (Shortcut + direct Keys.onPressed)
                root.perimeterShortcutEnabled = true
                openAndVerifySlide("showNightLightDialog", "NightLight-escShortcut", "nightLightDialogHeader", false)
                keyClick(Qt.Key_Escape)
                tryVerify(() => liquid.activeDialog === null && sidebar.showNightLightDialog === false, 2000)
                check(GlobalStates.sidebarRightOpen === true && rightPanel.open === true,
                    "Esc on newly opened NightLight must close ONLY popup and keep rightPanel open")
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)

                const hsEsc1 = openAndVerifySlide("showHotspotDialog", "Hotspot-escSsidShortcut", "hotspotDialogHeader", false)
                const hsFields1 = findAllTextInputs(hsEsc1)
                hsFields1[0].forceActiveFocus()
                tryVerify(() => hsFields1[0].activeFocus === true, 1500)
                keyClick(Qt.Key_Escape)
                tryVerify(() => liquid.activeDialog === null && sidebar.showHotspotDialog === false, 2000)
                check(GlobalStates.sidebarRightOpen === true && rightPanel.open === true,
                    "Esc from focused Hotspot SSID field (Shortcut) must keep rightPanel open")
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)

                root.perimeterShortcutEnabled = false
                const hsEsc2 = openAndVerifySlide("showHotspotDialog", "Hotspot-escPwDirect", "hotspotDialogHeader", false)
                const hsFields2 = findAllTextInputs(hsEsc2)
                hsFields2[1].forceActiveFocus()
                tryVerify(() => hsFields2[1].activeFocus === true, 1500)
                keyClick(Qt.Key_Escape)
                tryVerify(() => liquid.activeDialog === null && sidebar.showHotspotDialog === false, 2000)
                check(GlobalStates.sidebarRightOpen === true && rightPanel.open === true,
                    "Esc from focused Hotspot Password field (direct Keys.onPressed) must keep rightPanel open")
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)

                const evEsc = openAndVerifySlide("showEventsDialog", "Events-escTitleDirect", "", false)
                const evFields = findAllTextInputs(evEsc)
                evFields[0].forceActiveFocus()
                tryVerify(() => evFields[0].activeFocus === true, 1500)
                keyClick(Qt.Key_Escape)
                tryVerify(() => liquid.activeDialog === null && sidebar.showEventsDialog === false, 2000)
                check(GlobalStates.sidebarRightOpen === true && rightPanel.open === true,
                    "Esc from focused Events Title field must close ONLY EventsDialog and keep rightPanel open")
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)

                root.perimeterShortcutEnabled = true
                openAndVerifySlide("showAudioOutputDialog", "AudioOutput-escFromSidebarFocus", "volumeDialogHeader", false)
                sidebar.forceActiveFocus()
                wait(30)
                keyClick(Qt.Key_Escape)
                tryVerify(() => liquid.activeDialog === null && sidebar.showAudioOutputDialog === false, 2000)
                check(GlobalStates.sidebarRightOpen === true && rightPanel.open === true,
                    "Esc while focus is in rightPanel must close ONLY active dialog and keep rightPanel open")
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)

                // ══════════════════════════════════════════════════════════════════
                // PART 2: WITH EDGEBAR ON RIGHT EDGE (BOTH OPEN ORDERS!)
                // Preserves existing open-order rule: newer = outer, older = inward
                // Sub-Popup ALWAYS sits immediately beside Right Sidebar!
                // ══════════════════════════════════════════════════════════════════

                // ── ORDER A: Edgebar 1st (order 1) -> Right Sidebar 2nd (order 2) -> Sub-Popup (order 1.5) ──
                // Stack (Right Edge -> Left): Right Sidebar (tier 0) -> Sub-Popup (tier 1) -> Edgebar (tier 2)
                GlobalStates.sidebarRightOpen = false
                tryVerify(() => !rightPanel.visualResident, 2500)
                root.rightPanelIntent = "hover"

                root.edgebarOpen = true
                tryVerify(() => edgebarHost.progress >= 0.999 && edgebarHost.visualPlacementInward <= 0.5, 2500)
                const orderA_ebOrder = edgebarHost.activationOrder
                check(orderA_ebOrder > 0 && edgebarHost.visualPlacementInward <= 0.5,
                    "Order A: Edgebar opened 1st must anchor at inward=0")

                GlobalStates.sidebarRightOpen = true
                tryVerify(() => rightPanel.progress >= 0.999 && rightPanel.visualPlacementInward <= 0.5
                    && edgebarHost.visualPlacementInward > 400, 3000)
                wait(80)
                const orderA_rpOrder = rightPanel.activationOrder
                check(orderA_rpOrder > orderA_ebOrder,
                    "Order A: Right Sidebar opened 2nd must have higher activationOrder (" + orderA_rpOrder + " vs " + orderA_ebOrder + ")")
                check(rightPanel.visualPlacementInward <= 0.5,
                    "Order A: Right Sidebar (newer) MUST stay outer at inward=0, got " + rightPanel.visualPlacementInward)
                check(edgebarHost.visualPlacementInward > 400,
                    "Order A: Edgebar (older) MUST stack inward beside Right Sidebar, got " + edgebarHost.visualPlacementInward)

                // Mid-close reversal on Edgebar MUST preserve activationOrder (NO spontaneous swap outward!)
                root.edgebarOpen = false
                for (let i = 0; i < 14; ++i) {
                    wait(12)
                    if (edgebarHost.progress < 0.78 && edgebarHost.progress > 0.15)
                        break
                }
                check(edgebarHost.visualResident && edgebarHost.progress > 0.05 && edgebarHost.progress < 0.95,
                    "Order A: Edgebar must be mid-close before reversal (p=" + edgebarHost.progress + ")")
                root.edgebarOpen = true
                tryVerify(() => edgebarHost.progress >= 0.999, 2500)
                wait(60)
                check(edgebarHost.activationOrder === orderA_ebOrder,
                    "Order A: Mid-close reversal MUST preserve Edgebar activationOrder=" + orderA_ebOrder
                    + ", got " + edgebarHost.activationOrder)
                check(rightPanel.visualPlacementInward <= 0.5 && edgebarHost.visualPlacementInward > 400,
                    "Order A: Mid-close reversal MUST NOT spontaneously swap Edgebar outward! ebInw="
                    + edgebarHost.visualPlacementInward + " rpInw=" + rightPanel.visualPlacementInward)

                // Open Sub-Popups in Order A: Right Sidebar (tier 0) -> Sub-Popup (tier 1) -> Edgebar (tier 2, yields smoothly!)
                let grabbedOrderAMidOpen = false
                openAndVerifySlide("showNightLightDialog", "OrderA-NightLight", "nightLightDialogHeader", "orderA", (_dlg, p) => {
                    if (!grabbedOrderAMidOpen && p > 0.30 && p < 0.70) {
                        grabbedOrderAMidOpen = true
                        grabSnapshot("15_orderA_edgebar1st_mid_slide")
                    }
                })
                check(dialogBody.placementOrderOverride === rightPanel.activationOrder - 0.5,
                    "Order A: dialogBody.placementOrderOverride must be rightPanel.activationOrder - 0.5")
                check(rightPanel.z > dialogBody.z && dialogBody.z > edgebarHost.z,
                    "Order A Z order must be RightSidebar > SubPopup > Edgebar ("
                    + rightPanel.z.toFixed(3) + " > " + dialogBody.z.toFixed(3) + " > " + edgebarHost.z.toFixed(3) + ")")
                check(edgebarHost.visualPlacementInward > dialogBody.visualPlacementInward + 350,
                    "Order A: Edgebar must yield leftward to tier 2 beside dialogBody (ebInw="
                    + edgebarHost.visualPlacementInward.toFixed(1) + " dlgInw=" + dialogBody.visualPlacementInward.toFixed(1) + ")")
                wait(80)
                grabSnapshot("14_orderA_edgebar1st_night_light")
                let grabbedOrderAMidClose = false
                closeAndVerifySlide("showNightLightDialog", "OrderA-NightLight", (_dlg, p) => {
                    if (!grabbedOrderAMidClose && p > 0.30 && p < 0.70) {
                        grabbedOrderAMidClose = true
                        grabSnapshot("18_orderA_edgebar1st_mid_close")
                    }
                }, "orderA")
                // After Sub-Popup closes, Edgebar glides back to tier 1 beside Right Sidebar!
                tryVerify(() => Math.abs(edgebarHost.visualPlacementInward - 450) < 35, 2500)
                check(rightPanel.visualPlacementInward <= 0.5,
                    "Order A: Right Sidebar stays at inward=0 after dialog close")

                // Order A Hotspot + mid-close reversal of dialogBody while Edgebar shifts tier 2 -> tier 1 -> tier 2 (zero overlap!)
                const hsA = openAndVerifySlide("showHotspotDialog", "OrderA-Hotspot", "hotspotDialogHeader", "orderA")
                wait(80)
                grabSnapshot("16_orderA_edgebar1st_hotspot")
                sidebar.showHotspotDialog = false
                for (let i = 0; i < 12; ++i) {
                    wait(12)
                    assertPairedOrderingAndZeroOverlap("OrderA-Hotspot-preRev-" + i, "orderA")
                    if (dialogBody.progress < 0.75)
                        break
                }
                sidebar.showHotspotDialog = true
                sampleHandoffFrames("OrderA-Hotspot-rev", 26, "orderA")
                const hsAInputs = findAllTextInputs(hsA)
                hsAInputs[0].forceActiveFocus()
                tryVerify(() => hsAInputs[0].activeFocus === true, 1500)
                keyClick(Qt.Key_Escape)
                tryVerify(() => liquid.activeDialog === null && sidebar.showHotspotDialog === false, 2000)
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)
                tryVerify(() => Math.abs(edgebarHost.visualPlacementInward - 450) < 35, 2500)
                check(GlobalStates.sidebarRightOpen === true && rightPanel.open === true && root.edgebarOpen === true,
                    "Order A Esc from Hotspot SSID must keep Right Sidebar AND Edgebar open")
                check(rightPanel.visualPlacementInward <= 0.5 && edgebarHost.visualPlacementInward > 400,
                    "Order A Esc must keep Right Sidebar at tier 0 and Edgebar at tier 1")

                const wifiA = openAndVerifySlide("showWifiDialog", "OrderA-Wifi", "wifiDialogHeader", "orderA")
                wifiA.networksSource = mockAps.slice(0, 5)
                mockAps[1].askingPassword = true
                sampleHandoffFrames("OrderA-Wifi-pw", 16, "orderA")
                grabSnapshot("17_orderA_edgebar1st_wifi")
                const wifiAPw = findAllTextInputs(wifiA).filter(f => f.visible)
                wifiAPw[0].forceActiveFocus()
                tryVerify(() => wifiAPw[0].activeFocus === true, 1500)
                keyClick(Qt.Key_Escape)
                tryVerify(() => liquid.activeDialog === null && sidebar.showWifiDialog === false, 2000)
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)
                mockAps[1].askingPassword = false

                // Narrow 1366x768 display in Order A (Right Sidebar + Sub-Popup + Edgebar all visible, zero overlap!)
                scene.width = 1366
                scene.height = 768
                wait(120)
                sidebar.showNightLightDialog = true
                tryVerify(() => liquid.activeDialog !== null && dialogBody.open && dialogBody.progress >= 0.999, 2500)
                wait(120)
                check(rightPanel.placementVisible === true && dialogBody.placementVisible === true && edgebarHost.placementVisible === true,
                    "1366px Order A: all 3 panels must remain visible without eviction")
                check(rightPanel.visualPlacementInward <= 0.5, "1366px Order A: Right Sidebar stays at inward=0")
                check(edgebarHost.record.content.x >= liquid.edgeInsets.left - 1.5,
                    "1366px Order A: Edgebar content must stay inside left safe bound, x=" + edgebarHost.record.content.x)
                assertPairedOrderingAndZeroOverlap("1366px-OrderA", "orderA")
                sidebar.showNightLightDialog = false
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)
                scene.width = 1920
                scene.height = 1080
                wait(100)

                // ── ORDER B: Right Sidebar 1st (order 1) -> Edgebar 2nd (order 2) -> Sub-Popup (order 0.5) ──
                // Stack (Right Edge -> Left): Edgebar (tier 0) -> Right Sidebar (tier 1) -> Sub-Popup (tier 2)
                root.edgebarOpen = false
                tryVerify(() => !edgebarHost.visualResident, 2500)
                tryVerify(() => rightPanel.visualPlacementInward <= 0.5, 2500)
                wait(60)
                const orderB_rpOrder = rightPanel.activationOrder

                root.edgebarOpen = true
                tryVerify(() => edgebarHost.progress >= 0.999 && edgebarHost.visualPlacementInward <= 0.5
                    && rightPanel.visualPlacementInward > 400, 3000)
                wait(80)
                const orderB_ebOrder = edgebarHost.activationOrder
                check(orderB_ebOrder > orderB_rpOrder,
                    "Order B: Edgebar opened 2nd must have higher activationOrder (" + orderB_ebOrder + " vs " + orderB_rpOrder + ")")
                check(edgebarHost.visualPlacementInward <= 0.5,
                    "Order B: Edgebar (newer) MUST anchor at inward=0, got " + edgebarHost.visualPlacementInward)
                check(rightPanel.visualPlacementInward > 400,
                    "Order B: Right Sidebar (older) MUST stack inward at tier 1, got " + rightPanel.visualPlacementInward)

                // Mid-close reversal on Right Sidebar MUST preserve activationOrder (NO spontaneous swap outward!)
                GlobalStates.sidebarRightOpen = false
                for (let i = 0; i < 14; ++i) {
                    wait(12)
                    if (rightPanel.progress < 0.78 && rightPanel.progress > 0.15)
                        break
                }
                check(rightPanel.visualResident && rightPanel.progress > 0.05 && rightPanel.progress < 0.95,
                    "Order B: Right Sidebar must be mid-close before reversal (p=" + rightPanel.progress + ")")
                GlobalStates.sidebarRightOpen = true
                tryVerify(() => rightPanel.progress >= 0.999, 2500)
                wait(60)
                check(rightPanel.activationOrder === orderB_rpOrder,
                    "Order B: Mid-close reversal MUST preserve Right Sidebar activationOrder=" + orderB_rpOrder
                    + ", got " + rightPanel.activationOrder)
                check(edgebarHost.visualPlacementInward <= 0.5 && rightPanel.visualPlacementInward > 400,
                    "Order B: Mid-close reversal MUST NOT spontaneously swap Right Sidebar outward! ebInw="
                    + edgebarHost.visualPlacementInward + " rpInw=" + rightPanel.visualPlacementInward)

                // Clicking / focusing Right Sidebar must NEVER swap Edgebar inward
                sidebar.forceActiveFocus()
                wait(80)
                check(edgebarHost.visualPlacementInward <= 0.5 && rightPanel.visualPlacementInward > 400,
                    "Order B: Focusing Right Sidebar MUST NOT swap Edgebar inward!")

                let grabbedOrderBMid = false
                openAndVerifySlide("showNightLightDialog", "OrderB-NightLight", "nightLightDialogHeader", "orderB", (_dlg, p) => {
                    if (!grabbedOrderBMid && p > 0.30 && p < 0.70) {
                        grabbedOrderBMid = true
                        grabSnapshot("20_orderB_sidebar1st_mid_slide")
                    }
                })
                check(edgebarHost.z > rightPanel.z && rightPanel.z > dialogBody.z,
                    "Order B Z order must be Edgebar > RightSidebar > SubPopup")
                wait(80)
                grabSnapshot("19_orderB_sidebar1st_night_light")
                closeAndVerifySlide("showNightLightDialog", "OrderB-NightLight", null, "orderB")

                const hsB = openAndVerifySlide("showHotspotDialog", "OrderB-Hotspot", "hotspotDialogHeader", "orderB")
                wait(80)
                grabSnapshot("21_orderB_sidebar1st_hotspot")
                const hsBInputs = findAllTextInputs(hsB)
                hsBInputs[0].forceActiveFocus()
                tryVerify(() => hsBInputs[0].activeFocus === true, 1500)
                keyClick(Qt.Key_Escape)
                tryVerify(() => liquid.activeDialog === null && sidebar.showHotspotDialog === false, 2000)
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)
                check(GlobalStates.sidebarRightOpen === true && rightPanel.open === true && root.edgebarOpen === true,
                    "Order B Esc from Hotspot SSID must keep Right Sidebar AND Edgebar open")
                check(edgebarHost.visualPlacementInward <= 0.5 && rightPanel.visualPlacementInward > 400,
                    "Order B Esc must keep Edgebar at inward=0 and Right Sidebar at tier 1")

                const btB = openAndVerifySlide("showBluetoothDialog", "OrderB-Bluetooth", "bluetoothDialogHeader", "orderB")
                btB.devicesSource = mockBts.slice(0, 5)
                sampleHandoffFrames("OrderB-Bluetooth-5", 16, "orderB")
                grabSnapshot("22_orderB_sidebar1st_bluetooth")
                closeAndVerifySlide("showBluetoothDialog", "OrderB-Bluetooth", null, "orderB")

                // Narrow 1366x768 display in Order B: graceful shrink instead of eviction!
                scene.width = 1366
                scene.height = 768
                wait(120)
                sidebar.showNightLightDialog = true
                tryVerify(() => liquid.activeDialog !== null && dialogBody.open && dialogBody.progress >= 0.999, 2500)
                check(dialogBody.placementVisible === true,
                    "1366px Order B: dialogBody must shrink gracefully instead of being evicted")
                check(dialogBody.visualPlacementDepth >= 340 - 1.5 && dialogBody.visualPlacementDepth <= 460 + 1.5,
                    "1366px Order B: dialogBody depth must stay within [340..460], got " + dialogBody.visualPlacementDepth)
                check(dialogBody.record.content.x >= liquid.edgeInsets.left - 1.5,
                    "1366px Order B: dialogBody content must stay inside left safe bound, x=" + dialogBody.record.content.x)
                check(edgebarHost.visualPlacementInward <= 0.5,
                    "1366px Order B: Edgebar must stay at inward=0")
                assertPairedOrderingAndZeroOverlap("1366px-OrderB", "orderB")
                sidebar.showNightLightDialog = false
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)
                scene.width = 1920
                scene.height = 1080

                // Different intent check: explicit Right Sidebar + hover Edgebar -> Sub-Popup STILL sits beside Right Sidebar!
                root.rightPanelIntent = "explicit"
                tryVerify(() => rightPanel.visualPlacementInward <= 0.5 && edgebarHost.visualPlacementInward > 400, 2500)
                openAndVerifySlide("showAudioOutputDialog", "MixedIntent-AudioOutput", "volumeDialogHeader", "orderA")
                check(dialogBody.placementIntent === "explicit", "dialogBody must inherit explicit placementIntent from rightPanel")
                closeAndVerifySlide("showAudioOutputDialog", "MixedIntent-AudioOutput", null, "orderA")
                root.rightPanelIntent = "hover"

                root.edgebarOpen = false
                tryVerify(() => !edgebarHost.visualResident && rightPanel.visualPlacementInward <= 0.5, 2500)
                wait(80)
                root.restingRightDepth = rightPanel.visualPlacementDepth
                root.restingRightHeight = rightPanel.record.surface.height
                root.restingRightY = rightPanel.record.surface.y

                // Standalone fallback when rightPanel is not on the same edge
                rightPanel.edge = "left"
                tryVerify(() => dialogBody._pairedWithRightPanel === false, 1500)
                check(dialogBody.placementPriority === 4,
                    "Standalone dialogBody must revert to placementPriority=4, got " + dialogBody.placementPriority)
                check(dialogBody.z === 20, "Standalone dialogBody must revert to z=20, got " + dialogBody.z)
                const standaloneWifi = openAndVerifySlideNoMatch("showWifiDialog", "Wifi-standaloneFallback")
                check(dialogBody.vacancyRole === "connectivityDialog",
                    "Standalone/opposite-edge WifiDialog must retain connectivityDialog vacancyRole")
                check(Math.abs(dialogBody.depth - (standaloneWifi.liquidWidth + dialogBody.padding * 2)) <= 1.5,
                    "Standalone fallback depth mismatch: got " + dialogBody.depth + " expected " + (standaloneWifi.liquidWidth + dialogBody.padding * 2))
                sidebar.showWifiDialog = false
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)
                rightPanel.edge = "right"
                tryVerify(() => rightPanel.visualPlacementInward <= 0.5, 2500)
                wait(60)
                root.restingRightDepth = rightPanel.visualPlacementDepth

                // Closing Right-sidebar closes active sub-popup cleanly
                openAndVerifySlide("showHotspotDialog", "Hotspot-sidebarClose", "hotspotDialogHeader", false)
                GlobalStates.sidebarRightOpen = false
                check(sidebar.showHotspotDialog === false, "Closing right sidebar must close active dialog")
                tryVerify(() => !dialogBody.visualResident && liquid.closingDialog === null, 2500)
                tryVerify(() => !rightPanel.visualResident, 2500)

                // 8. Larger font scale (1.25x) boundary & narrow item checks
                GlobalStates.sidebarRightOpen = true
                tryVerify(() => rightPanel.progress >= 0.999, 2500)
                Config.setNestedValue("appearance.typography.sizeScale", 1.25)
                wait(120)
                root.restingRightDepth = rightPanel.visualPlacementDepth
                root.restingRightHeight = rightPanel.record.surface.height
                root.restingRightY = rightPanel.record.surface.y
                openAndVerifySlide("showNightLightDialog", "NightLight-1.25x", "nightLightDialogHeader", false)
                closeAndVerifySlide("showNightLightDialog", "NightLight-1.25x", null, false)
                openAndVerifySlide("showHotspotDialog", "Hotspot-1.25x", "hotspotDialogHeader", false)
                closeAndVerifySlide("showHotspotDialog", "Hotspot-1.25x", null, false)
                openAndVerifySlide("showAudioOutputDialog", "AudioOutput-1.25x", "volumeDialogHeader", false)
                closeAndVerifySlide("showAudioOutputDialog", "AudioOutput-1.25x", null, false)
                openAndVerifySlide("showWifiDialog", "Wifi-1.25x", "wifiDialogHeader", false)
                closeAndVerifySlide("showWifiDialog", "Wifi-1.25x", null, false)
                openAndVerifySlide("showBluetoothDialog", "Bluetooth-1.25x", "bluetoothDialogHeader", false)
                closeAndVerifySlide("showBluetoothDialog", "Bluetooth-1.25x", null, false)
                openAndVerifySlide("showEventsDialog", "Events-1.25x", "", false)
                closeAndVerifySlide("showEventsDialog", "Events-1.25x", null, false)

                const verifyAllChildrenFit = (container, label) => {
                    const maxX = container.width + 1.5
                    const stack = [container]
                    while (stack.length > 0) {
                        const item = stack.pop()
                        if (!item || !item.visible || item.opacity <= 0) continue
                        if (item !== container && item.width > 0 && item.height > 0) {
                            const p0 = item.mapToItem(container, 0, 0)
                            const p1 = item.mapToItem(container, item.width, item.height)
                            const minX = Math.min(p0.x, p1.x)
                            const maxItemX = Math.max(p0.x, p1.x)
                            check(minX >= -2.0 && maxItemX <= maxX,
                                label + ": child clipped/overflowed (" + item + ") x="
                                + minX.toFixed(1) + " right=" + maxItemX.toFixed(1)
                                + " containerW=" + container.width.toFixed(1))
                        }
                        const kids = item.children || []
                        for (let i = 0; i < kids.length; ++i) stack.push(kids[i])
                    }
                }
                verifyAllChildrenFit(narrowBtExpanded, "narrowBtExpanded-1.25x")
                waitForDialogListItemHeightSettled(narrowBtExpanded, "narrowBtExpanded-1.25x-height")
                assertBluetoothItemExpandedUnclipped(narrowBtExpanded, "narrowBtExpanded-1.25x")
                // Dynamic pairing/forgetting at 1.25x + null-device click safety & delegate reuse
                const origNarrowDev = narrowBtExpanded.device
                origNarrowDev.connected = false
                origNarrowDev.paired = false
                waitForDialogListItemHeightSettled(narrowBtExpanded, "narrowBt-1.25x-unpaired")
                assertBluetoothItemExpandedUnclipped(narrowBtExpanded, "narrowBt-1.25x-unpaired")
                origNarrowDev.paired = true
                origNarrowDev.connected = true
                waitForDialogListItemHeightSettled(narrowBtExpanded, "narrowBt-1.25x-repaired")
                assertBluetoothItemExpandedUnclipped(narrowBtExpanded, "narrowBt-1.25x-repaired")
                narrowBtExpanded.device = null
                check(narrowBtExpanded.expanded === false && narrowBtExpanded._closingActions === false,
                    "Reassigning BluetoothDeviceItem.device must reset expanded state")
                narrowBtExpanded.expanded = true
                const narrowConnBtn = findByObjectName(narrowBtExpanded, "bluetoothDeviceConnectButton")
                narrowConnBtn.clicked()
                check(narrowBtExpanded.actionPending === false && narrowBtExpanded.pendingAction === "",
                    "Clicking action button with null device must safely no-op without locking actionPending")
                narrowBtExpanded.device = origNarrowDev
                verifyAllChildrenFit(narrowWifiPw, "narrowWifiPw-1.25x")

                narrowWifiPw.clicked()
                wait(40)
                check(mockWifiPw.askingPassword === true,
                    "Clicking WifiNetworkItem while askingPassword=true must keep prompt open")

                console.info("SIDEBAR_RIGHT_DIALOGS_PASS", root.checks,
                    "minDialogRightGap=" + root.minDialogRightGap.toFixed(1),
                    "minRightEdgebarGap=" + root.minRightEdgebarGap.toFixed(1),
                    "minEdgebarDialogGap=" + root.minEdgebarDialogGap.toFixed(1))
            } catch (e) {
                err = String(e)
                console.error("SIDEBAR_RIGHT_DIALOGS_FAIL", err)
            }
            for (const m of createdMocks) {
                if (m && typeof m.destroy === "function")
                    m.destroy()
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 150
        running: true
        onTriggered: test.run()
    }
}
'''


LIVE_PERIMETER_QML = r'''pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.services.network
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.abyss
import qs.modules.sidebarRight.wifiNetworks

ShellRoot {
    id: root
    property int checks: 0

    Component.onCompleted: {
        Quickshell.watchFiles = false
        GlobalStates.shellEntryReady = true
        GlobalStates.deferredPanelsReady = true
    }

    AbyssPerimeter {
        id: perimeter
    }

    Item {
        id: mockDialogHome
        width: 400
        height: 500
        property var liquidController: null

        WindowDialog {
            id: mockSubPopup
            anchors.fill: parent
            backgroundWidth: 380
            backgroundHeight: 460
            onDismiss: show = false
            WindowDialogTitle { text: "Live Sub-Popup" }
            StyledText { text: "Hover retention & priority test" }
            MaterialTextField {
                id: mockSubPopupInput
                width: 260
                enableSettingsSearch: false
                placeholderText: "Test editable focus guard"
                text: "AlisHotspot"
            }
            DialogButton {
                id: mockSubPopupButton
                buttonText: "Focus Button"
                focusPolicy: Qt.StrongFocus
            }
        }

        WindowDialog {
            id: mockWifiPwDialog
            anchors.fill: parent
            backgroundWidth: 370
            backgroundHeight: 420
            onDismiss: show = false
            property WifiAccessPoint mockAp: WifiAccessPoint {
                lastIpcObject: ({
                    ssid: "AlisWPA",
                    bssid: "00:11:22:33:44:55",
                    strength: 88,
                    frequency: 5180,
                    rate: "866 Mbit/s",
                    active: false,
                    security: "WPA2"
                })
                askingPassword: true
            }
            Column {
                width: parent.width
                spacing: 8
                WifiNetworkItem {
                    width: parent.width
                    wifiNetwork: mockWifiPwDialog.mockAp
                }
            }
        }
    }

    TestCase {
        id: test
        when: false
        optional: true

        function check(cond, msg) {
            root.checks++
            if (!cond) throw Error(msg)
        }

        function findChildByIdOrIdentity(win, identity) {
            const q = [win.contentItem]
            while (q.length > 0) {
                const cur = q.shift()
                if (!cur) continue
                if (cur.identity === identity && cur.placementPriorityResolver !== undefined)
                    return cur
                const kids = cur.children || []
                for (let i = 0; i < kids.length; ++i) q.push(kids[i])
            }
            return null
        }

        function findCorners(win) {
            const q = [win.contentItem]
            while (q.length > 0) {
                const cur = q.shift()
                if (!cur) continue
                if (cur.centerAnchor !== undefined && cur.centerPopup !== undefined && cur.notesPopup !== undefined)
                    return cur
                const kids = cur.children || []
                for (let i = 0; i < kids.length; ++i) q.push(kids[i])
            }
            return null
        }

        function findEscapeFallback(win) {
            const q = [win.contentItem]
            while (q.length > 0) {
                const cur = q.shift()
                if (!cur) continue
                if (cur.objectName === "perimeterEscapeFallback")
                    return cur
                const kids = cur.children || []
                for (let i = 0; i < kids.length; ++i) q.push(kids[i])
            }
            return null
        }

        function waitUntil(condFn, timeoutMs, msg) {
            const deadline = Date.now() + timeoutMs
            while (Date.now() < deadline) {
                if (condFn())
                    return
                wait(20)
            }
            throw Error("TIMEOUT (" + timeoutMs + "ms): " + msg)
        }

        function run() {
            try {
                waitUntil(() => Config.ready, 5000, "Config.ready")
                waitUntil(() => (perimeter.outputHosts ?? []).length > 0
                    && perimeter.outputHosts[0].width > 0
                    && perimeter.outputHosts[0].nativeFieldReady, 4000, "perimeter outputHost nativeFieldReady")

                const win = perimeter.outputHosts[0]
                const outName = String(win.outputName)
                test.parent = win.contentItem
                Config.setNestedValues({
                    "panelFamily": "abyss",
                    "performance.reduceAnimations": false,
                    "abyss.modules.notificationActivityMode": "edgebar",
                    "abyss.modules.notesTimersMode": "edgebar",
                    "notificationCenter.popupWidth": 420,
                    "notificationCenter.popupHeight": 560,
                    "notificationCenter.closeGraceMs": 120,
                    "quickNotes.popupWidth": 450,
                    "quickNotes.popupHeight": 430,
                    "abyss.modules.outputLayouts": [{
                        "outputName": outName,
                        "placements": [
                            { "id": "notesTimers", "kind": "notesTimers", "edge": "left", "position": 0.95, "enabled": true },
                            { "id": "notificationActivity", "kind": "notificationActivity", "edge": "right", "position": 0.95, "enabled": true }
                        ]
                    }]
                })
                wait(100)

                const rightPanel = findChildByIdOrIdentity(win, "rightPanel")
                const dialogBody = findChildByIdOrIdentity(win, "dialog")
                const corners = findCorners(win)
                const escFallback = findEscapeFallback(win)
                check(rightPanel !== null && dialogBody !== null && corners !== null && escFallback !== null,
                    "Live AbyssPerimeter must expose rightPanel, dialogBody, corners, and escapeFallback")

                const liquid = rightPanel.controller
                check(liquid !== null, "rightPanel must have live AbyssSurfaceController")
                mockDialogHome.liquidController = liquid

                // ══════════════════════════════════════════════════════════════════
                // LIVE ORDER A: Edgebar 1st -> Right Sidebar 2nd -> Sub-Popup
                // Stack: Right Sidebar (tier 0) -> Sub-Popup (tier 1) -> Edgebar (tier 2)
                // ══════════════════════════════════════════════════════════════════
                check(corners.centerEdgebarMode === true && corners.centerAvailable === true,
                    "Live Notification Center Edgebar must be enabled and available")
                corners.centerAnchor.dwellReady = true
                corners.centerAnchor.containsMouse = true
                waitUntil(() => corners.centerPopup.presentationActive && corners.centerPopup.revealProgress >= 0.999,
                    3000, "OrderA centerPopup presentationActive + revealProgress=1")

                const findEdgebarHost = () => {
                    for (let i = 0; i < liquid.popupCapacity; ++i) {
                        const h = liquid.popupHosts[String(i)]
                        if (h && h.hostedPopup === corners.centerPopup)
                            return h
                    }
                    return null
                }
                const ebHostA = findEdgebarHost()
                check(ebHostA !== null && ebHostA.open === true, "Order A: Edgebar must be hosted in styledPopupHost")
                check(ebHostA.isEdgebarRole === true && ebHostA.sameEdgeAsPairedSidebar === true,
                    "Order A: Edgebar must detect isEdgebarRole && sameEdgeAsPairedSidebar on right edge")
                check(ebHostA.placementPriorityResolver() === 2,
                    "Order A: Same-edge Edgebar placementPriorityResolver must match Sidebar (2, NO +0.5!), got " + ebHostA.placementPriorityResolver())
                check((ebHostA.placement?.inward ?? -1) <= 0.5,
                    "Order A: Edgebar opened 1st must anchor at inward=0, got " + ebHostA.placement?.inward)
                const ebOrderA = ebHostA.activationOrder

                // Open Right Sidebar 2nd (hover-transient) while Edgebar is open -> Right Sidebar takes tier 0, Edgebar moves inward to tier 1!
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999, 3000, "OrderA rightPanel open + progress=1")
                wait(80)
                check(rightPanel.activationOrder > ebOrderA,
                    "Order A: Right Sidebar opened 2nd must have higher activationOrder")
                check((rightPanel.placement?.inward ?? -1) <= 0.5,
                    "Order A: Right Sidebar (newer) MUST stay outer at inward=0, got " + rightPanel.placement?.inward)
                check((ebHostA.placement?.inward ?? 0) > 350,
                    "Order A: Edgebar (older) MUST stack inward beside Right Sidebar, got " + ebHostA.placement?.inward)

                // Open Sub-Popup (`dialogBody`) -> takes tier 1 immediately beside Right Sidebar; Edgebar yields to tier 2!
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "OrderA dialogBody open + progress=1")
                wait(80)

                check(dialogBody._pairedWithRightPanel === true, "Order A: Live dialogBody._pairedWithRightPanel must be true")
                check(dialogBody.placementPriorityResolver() === 2,
                    "Order A: Live dialogBody.placementPriorityResolver must match rightPanel (2), got " + dialogBody.placementPriorityResolver())
                check(dialogBody.placementOrderOverride === rightPanel.activationOrder - 0.5,
                    "Order A: dialogBody.placementOrderOverride must be rightPanel.activationOrder - 0.5")
                check((rightPanel.placement?.inward ?? -1) <= 0.5,
                    "Order A: Right Sidebar MUST stay at inward=0 with Sub-Popup open, got " + rightPanel.placement?.inward)
                check((dialogBody.placement?.inward ?? 0) > 350,
                    "Order A: dialogBody must sit at tier 1 immediately beside Right Sidebar, got " + dialogBody.placement?.inward)
                check((ebHostA.placement?.inward ?? 0) > (dialogBody.placement?.inward ?? 0) + 350,
                    "Order A: Edgebar must sit at tier 2 inward of dialogBody, got " + ebHostA.placement?.inward)
                check(rightPanel.z > dialogBody.z && dialogBody.z > ebHostA.z,
                    "Order A: z ordering must satisfy RightSidebar > dialogBody > Edgebar")
                check(win.mask === win.nativeInputMask,
                    "Order A: paired activeDialog must stay on nativeInputMask (covering dialogBody, rightPanel, Edgebar, Bar, Corners, Reveals, Dock, and overlayPopupBounds)")

                // Hover retention in Order A: hovering Sub-Popup keeps Edgebar open & hovered!
                // WindowDialog calls forceActiveFocus() on open, so dialogEditorFocusHeld MUST remain false!
                corners.centerAnchor.containsMouse = false
                corners.centerAnchor.dwellReady = false
                wait(30)
                check(win.dialogEditorFocusHeld === false,
                    "Order A: default WindowDialog focus MUST NOT trigger dialogEditorFocusHeld")
                const dlgCxA = Math.round(dialogBody.record.content.x + dialogBody.record.content.width * 0.5)
                const dlgCyA = Math.round(dialogBody.record.content.y + dialogBody.record.content.height * 0.5)
                mouseMove(win.contentItem, dlgCxA, dlgCyA)
                wait(750)
                check(dialogBody.directHovered === true,
                    "Order A: dialogBodyHover must report hovered=true over Sub-Popup body")
                check(win.dialogDirectInteracting === true && win.rightSidebarDirectInteracting === true
                    && win.screenEdgeDirectHoverActive === true && win.screenEdgeHoverSessionActive === true,
                    "Order A: hovering Sub-Popup must keep shared hover session active")
                check(win._dialogSawHoverSession === true && win.dialogHoverAutoClosable === true,
                    "Order A: hovering Sub-Popup must latch _dialogSawHoverSession and allow hover auto-close")
                check(ebHostA.pairedSidebarHovered === true,
                    "Order A: Edgebar pairedSidebarHovered must stay true while hovering Sub-Popup")
                check(ebHostA.open === true && corners.centerPopup.presentationActive === true && corners.centerPopup.revealProgress >= 0.99,
                    "Order A: Edgebar MUST NOT slide closed while hovering Sub-Popup!")
                check(rightPanel.open === true && (rightPanel.placement?.inward ?? -1) <= 0.5,
                    "Order A: Right Sidebar must stay open at tier 0 while hovering Sub-Popup")

                // Re-hovering Sub-Popup during the 240ms close grace cancels hover-loss close cleanly with ZERO order swap!
                mouseMove(win.contentItem, 100, 100)
                waitUntil(() => !win.screenEdgeHoverSessionActive, 1500, "OrderA hover session ended before re-hover")
                wait(70)
                check(dialogBody.open === true && rightPanel.open === true && ebHostA.open === true,
                    "Order A: all 3 surfaces must stay open during initial close grace before re-hover")
                mouseMove(win.contentItem, dlgCxA, dlgCyA)
                wait(450)
                check(dialogBody.open === true && rightPanel.open === true && ebHostA.open === true,
                    "Order A: re-hovering Sub-Popup during grace must cancel close for all 3 surfaces")
                check(ebHostA.activationOrder === ebOrderA,
                    "Order A: re-hovering during grace must preserve Edgebar activationOrder")
                check((rightPanel.placement?.inward ?? -1) <= 0.5
                    && (dialogBody.placement?.inward ?? 0) > 350
                    && (ebHostA.placement?.inward ?? 0) > (dialogBody.placement?.inward ?? 0) + 350,
                    "Order A: re-hovering during grace must preserve tier 0/1/2 order without swap")

                // Edgebar itself receives direct hover while Sub-Popup is open & NEVER swaps outward!
                const ebCxA = Math.round(ebHostA.record.content.x + ebHostA.record.content.width * 0.5)
                const ebCyA = Math.round(ebHostA.record.content.y + ebHostA.record.content.height * 0.5)
                mouseMove(win.contentItem, ebCxA, ebCyA)
                wait(80)
                check(ebHostA.directHovered === true,
                    "Order A: Edgebar must remain directly hoverable while Sub-Popup is open (dialogInputMask)")
                check((ebHostA.placement?.inward ?? 0) > (dialogBody.placement?.inward ?? 0) + 350,
                    "Order A: hovering Edgebar MUST NOT swap it outward!")
                mouseMove(win.contentItem, dlgCxA, dlgCyA)
                wait(80)

                // Esc closes ONLY Sub-Popup; Right Sidebar stays tier 0 and Edgebar glides back to tier 1!
                escFallback.triggerEscape()
                waitUntil(() => liquid.activeDialog === null && !dialogBody.open && mockSubPopup.show === false,
                    2000, "OrderA Esc closes dialogBody")
                check(rightPanel.open === true && ebHostA.open === true && corners.centerPopup.presentationActive === true,
                    "Order A: Esc must close ONLY Sub-Popup, leaving Right Sidebar AND Edgebar open")
                waitUntil(() => !dialogBody.visualResident, 2500, "OrderA dialogBody finished closing slide")
                waitUntil(() => (ebHostA.placement?.inward ?? 9999) < 600 && (ebHostA.placement?.inward ?? 0) > 350,
                    2000, "OrderA Edgebar returns to tier 1 after dialog close")
                check((rightPanel.placement?.inward ?? -1) <= 0.5, "Order A: Right Sidebar remains tier 0 after dialog close")

                // Live mid-close reversal on Edgebar: let Edgebar begin retracting then re-hover Right Sidebar -> MUST preserve order (NO swap!)
                mouseMove(win.contentItem, 100, 100)
                waitUntil(() => !corners.centerPopup.liquidSemanticVisible && corners.centerPopup.revealProgress < 0.85 && corners.centerPopup.revealProgress > 0.10,
                    2500, "OrderA Edgebar mid-close before reversal")
                const rpCxA = Math.round(rightPanel.record.content.x + rightPanel.record.content.width * 0.5)
                const rpCyA = Math.round(rightPanel.record.content.y + rightPanel.record.content.height * 0.5)
                mouseMove(win.contentItem, rpCxA, rpCyA)
                waitUntil(() => corners.centerPopup.liquidSemanticVisible && corners.centerPopup.revealProgress >= 0.999,
                    2500, "OrderA Edgebar reversed back open")
                wait(80)
                check(ebHostA.activationOrder === ebOrderA,
                    "Order A Live: Mid-close reversal MUST preserve Edgebar activationOrder=" + ebOrderA
                    + ", got " + ebHostA.activationOrder)
                check((rightPanel.placement?.inward ?? -1) <= 0.5 && (ebHostA.placement?.inward ?? 0) > 350,
                    "Order A Live: Mid-close reversal MUST NOT swap Edgebar outward! rpInw="
                    + rightPanel.placement?.inward + " ebInw=" + ebHostA.placement?.inward)

                // Order A full 3-panel hover-loss FIFO cascade: reopen Sub-Popup, hover it, leave to empty desktop ->
                // Edgebar (tier 2) closes 1st -> Sub-Popup (tier 1) closes 2nd -> Right Sidebar (tier 0) closes 3rd!
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "OrderA cascade dialogBody reopened")
                waitUntil(() => (ebHostA.placement?.inward ?? 0) > (dialogBody.placement?.inward ?? 0) + 350,
                    2500, "OrderA cascade Edgebar at tier 2")
                mouseMove(win.contentItem, dlgCxA, dlgCyA)
                wait(120)
                check(win._dialogSawHoverSession === true && win.dialogHoverAutoClosable === true,
                    "Order A cascade: dialogBody ready for hover-loss cascade")
                mouseMove(win.contentItem, 100, 100)
                const orderACloseEvents = []
                let orderAEbClosed = false
                let orderADlgClosed = false
                let orderARpClosed = false
                const deadlineA = Date.now() + 5000
                while (Date.now() < deadlineA) {
                    if (!orderAEbClosed && !corners.centerPopup.liquidSemanticVisible) {
                        orderAEbClosed = true
                        orderACloseEvents.push("edgebar")
                        check(dialogBody.open === true && rightPanel.open === true,
                            "Order A cascade: Edgebar (tier 2) must close BEFORE Sub-Popup & Right Sidebar")
                    }
                    if (!orderADlgClosed && !dialogBody.open) {
                        orderADlgClosed = true
                        orderACloseEvents.push("dialog")
                        check(orderAEbClosed && corners.centerPopup.revealProgress <= 0.05,
                            "Order A cascade: Sub-Popup (tier 1) must wait until Edgebar retracted, ebProg="
                            + corners.centerPopup.revealProgress.toFixed(3))
                        check(rightPanel.open === true,
                            "Order A cascade: Right Sidebar (tier 0) must still be open when Sub-Popup starts closing")
                    }
                    if (!orderARpClosed && !rightPanel.open) {
                        orderARpClosed = true
                        orderACloseEvents.push("rightPanel")
                        check(orderADlgClosed && dialogBody.progress <= 0.05,
                            "Order A cascade: Right Sidebar (tier 0) must wait until Sub-Popup retracted, dlgProg="
                            + dialogBody.progress.toFixed(3))
                    }
                    // Verify zero overlap between active/retracting peers on every sampled frame
                    if (dialogBody.visualResident && rightPanel.visualResident
                            && dialogBody.record.content.width > 0 && rightPanel.record.content.width > 0) {
                        const gapDr = rightPanel.record.content.x - (dialogBody.record.content.x + dialogBody.record.content.width)
                        check(gapDr >= -1.5, "Order A cascade: dialogBody overlapped rightPanel! gap=" + gapDr.toFixed(1))
                    }
                    if (ebHostA.visualResident && dialogBody.visualResident
                            && ebHostA.record.content.width > 0 && dialogBody.record.content.width > 0) {
                        const gapEd = dialogBody.record.content.x - (ebHostA.record.content.x + ebHostA.record.content.width)
                        check(gapEd >= -1.5, "Order A cascade: Edgebar overlapped dialogBody! gap=" + gapEd.toFixed(1))
                    }
                    if (!ebHostA.visualResident && !dialogBody.visualResident && !rightPanel.visualResident)
                        break
                    wait(16)
                }
                check(orderACloseEvents.join(",") === "edgebar,dialog,rightPanel",
                    "Order A cascade close order must be edgebar,dialog,rightPanel; got " + orderACloseEvents.join(","))
                check(!ebHostA.visualResident && !dialogBody.visualResident && !rightPanel.visualResident
                    && liquid.activeDialog === null && !GlobalStates.sidebarRightOpen,
                    "Order A cascade: all 3 hover surfaces must finish closed automatically (ensureEscapeFocus must not stall cascade)")

                // ══════════════════════════════════════════════════════════════════
                // LIVE HOVER-LOSS TESTS: 2-PANEL, RE-HOVER GRACE, TEXT EDIT GUARD,
                // EXPLICIT SIDEBAR + HOVER SUB-POPUP, PURE IPC OPEN (NO HOVER)
                // ══════════════════════════════════════════════════════════════════

                // 1) 2-panel Hover Right Sidebar + Sub-Popup: re-hover Right Sidebar during grace, then full cascade close
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999, 3000, "2-panel rightPanel opened")
                const rpCx2 = Math.round(rightPanel.record.content.x + rightPanel.record.content.width * 0.5)
                const rpCy2 = Math.round(rightPanel.record.content.y + rightPanel.record.content.height * 0.5)
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "2-panel rightPanel hovered")
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "2-panel dialogBody opened")
                const dlgCx2 = Math.round(dialogBody.record.content.x + dialogBody.record.content.width * 0.5)
                const dlgCy2 = Math.round(dialogBody.record.content.y + dialogBody.record.content.height * 0.5)
                mouseMove(win.contentItem, dlgCx2, dlgCy2)
                wait(400)
                check(dialogBody.open === true && rightPanel.open === true && win._dialogSawHoverSession === true,
                    "2-panel: hovering Sub-Popup keeps both Sub-Popup and Right Sidebar open")
                // Leave and re-hover Right Sidebar during 240ms grace -> cancels close cleanly!
                mouseMove(win.contentItem, 100, 100)
                waitUntil(() => !win.screenEdgeHoverSessionActive, 1500, "2-panel hover session dropped")
                wait(80)
                check(dialogBody.open === true && rightPanel.open === true,
                    "2-panel: both stay open during 240ms grace")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                wait(450)
                check(dialogBody.open === true && rightPanel.open === true,
                    "2-panel: re-hovering Right Sidebar during grace must cancel Sub-Popup & Right Sidebar close")
                // Now leave to desktop -> Sub-Popup slides closed 1st, then Right Sidebar slides closed 2nd!
                mouseMove(win.contentItem, 100, 100)
                let twoDlgClosed = false
                let twoRpClosed = false
                const deadline2 = Date.now() + 4000
                while (Date.now() < deadline2) {
                    if (!twoDlgClosed && !dialogBody.open) {
                        twoDlgClosed = true
                        check(rightPanel.open === true,
                            "2-panel cascade: Right Sidebar must stay open when Sub-Popup starts closing")
                    }
                    if (!twoRpClosed && !rightPanel.open) {
                        twoRpClosed = true
                        check(twoDlgClosed && dialogBody.progress <= 0.05,
                            "2-panel cascade: Right Sidebar must wait until Sub-Popup retracted, dlgProg="
                            + dialogBody.progress.toFixed(3))
                    }
                    if (dialogBody.visualResident && rightPanel.visualResident
                            && dialogBody.record.content.width > 0 && rightPanel.record.content.width > 0) {
                        const gap2 = rightPanel.record.content.x - (dialogBody.record.content.x + dialogBody.record.content.width)
                        check(gap2 >= -1.5, "2-panel cascade: dialogBody overlapped rightPanel! gap=" + gap2.toFixed(1))
                    }
                    if (!dialogBody.visualResident && !rightPanel.visualResident)
                        break
                    wait(16)
                }
                check(twoDlgClosed && twoRpClosed && !dialogBody.visualResident && !rightPanel.visualResident,
                    "2-panel cascade: Sub-Popup then Right Sidebar must both slide closed cleanly")

                // 2) Active text editing (`dialogEditorFocusHeld === true`) prevents hover-loss close until blur OR Esc!
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999, 3000, "EditGuard rightPanel opened")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "EditGuard rightPanel hovered")
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "EditGuard dialogBody opened")
                mockSubPopupInput.forceActiveFocus()
                waitUntil(() => mockSubPopupInput.activeFocus === true && win.dialogEditorFocusHeld === true,
                    1500, "EditGuard MaterialTextField focused & dialogEditorFocusHeld=true")
                check(win.dialogHoverAutoClosable === false && win.dialogBlocksSidebarClose === true,
                    "EditGuard: focused editable input must disable dialogHoverAutoClosable and block sidebar close")
                mouseMove(win.contentItem, 100, 100)
                wait(850)
                check(dialogBody.open === true && dialogBody.progress >= 0.99 && rightPanel.open === true
                    && win.dialogEditorFocusHeld === true && win.screenEdgeHoverSessionActive === true,
                    "EditGuard: moving pointer onto desktop while typing MUST keep Sub-Popup AND Right Sidebar open!")
                // Esc immediately dismisses Sub-Popup even while editing text!
                escFallback.triggerEscape()
                waitUntil(() => !dialogBody.open && liquid.activeDialog === null && !win.dialogEditorFocusHeld,
                    2000, "EditGuard Esc dismisses Sub-Popup while editing")
                waitUntil(() => !dialogBody.visualResident && !rightPanel.visualResident,
                    3000, "EditGuard after Esc on desktop, hover Right Sidebar also slides closed")

                // Sub-case 2b: Blurring the editable input while pointer is already on desktop resumes hover-loss close!
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999, 3000, "EditBlur rightPanel opened")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "EditBlur rightPanel hovered")
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "EditBlur dialogBody opened")
                mockSubPopupInput.forceActiveFocus()
                waitUntil(() => win.dialogEditorFocusHeld === true, 1500, "EditBlur editor focused")
                mouseMove(win.contentItem, 100, 100)
                wait(650)
                check(dialogBody.open === true && rightPanel.open === true,
                    "EditBlur: still open while editor focused with pointer on desktop")
                escFallback.forceActiveFocus()
                waitUntil(() => win.dialogEditorFocusHeld === false && win.dialogHoverAutoClosable === true,
                    1500, "EditBlur editor blurred")
                waitUntil(() => !dialogBody.open && !dialogBody.visualResident,
                    3000, "EditBlur: Sub-Popup closes on hover loss after blur")
                waitUntil(() => !rightPanel.open && !rightPanel.visualResident,
                    3000, "EditBlur: hover Right Sidebar closes cleanly after Sub-Popup retracts")

                // 3) Explicit Right Sidebar (hotkey) + Sub-Popup -> hover leaves -> ONLY Sub-Popup slides closed, explicit Right Sidebar stays open!
                GlobalStates.openSidebarRight(outName, false)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999 && !GlobalStates.sidebarRightTransient,
                    3000, "Explicit rightPanel opened")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "Explicit rightPanel hovered")
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "Explicit dialogBody opened")
                mouseMove(win.contentItem, dlgCx2, dlgCy2)
                wait(250)
                check(win._dialogSawHoverSession === true && win.dialogHoverAutoClosable === true,
                    "Explicit: Sub-Popup inside hover session is hover-auto-closable")
                mouseMove(win.contentItem, 100, 100)
                waitUntil(() => !dialogBody.open && !dialogBody.visualResident && liquid.activeDialog === null,
                    3000, "Explicit: Sub-Popup slides closed on hover loss")
                wait(600)
                check(rightPanel.open === true && rightPanel.progress >= 0.999 && GlobalStates.sidebarRightOpen === true,
                    "Explicit: explicit Right Sidebar MUST remain open after Sub-Popup slides closed on hover loss!")

                // 4) Pure keyboard/IPC open without hover (`_dialogSawHoverSession === false`) stays open until Esc!
                waitUntil(() => !win.screenEdgeHoverSessionActive && !win.dialogDirectInteracting,
                    1500, "PureIPC: pointer on desktop with no hover session")
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "PureIPC: dialogBody opened without hover")
                check(win._dialogSawHoverSession === false && win.dialogDirectInteracting === false
                    && win.screenEdgeHoverSessionActive === false,
                    "PureIPC: _dialogSawHoverSession MUST remain false when opened without hover")
                wait(850)
                check(dialogBody.open === true && dialogBody.progress >= 0.999 && liquid.activeDialog === mockSubPopup,
                    "PureIPC: Sub-Popup opened without hover MUST NOT auto-close before Esc!")
                escFallback.triggerEscape()
                waitUntil(() => !dialogBody.open && !dialogBody.visualResident && liquid.activeDialog === null,
                    2500, "PureIPC: Esc dismisses pure-IPC Sub-Popup cleanly")
                check(rightPanel.open === true, "PureIPC: explicit Right Sidebar stays open after Esc")

                // 5) Clicked non-editable button focus inside Sub-Popup MUST NOT block hover-loss close!
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "ButtonFocus: rightPanel hovered")
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "ButtonFocus: dialogBody opened")
                mockSubPopupButton.forceActiveFocus()
                wait(40)
                check(mockSubPopupButton.activeFocus === true && win.dialogEditorFocusHeld === false,
                    "ButtonFocus: focused DialogButton MUST NOT trigger dialogEditorFocusHeld")
                mouseMove(win.contentItem, 100, 100)
                waitUntil(() => !dialogBody.open && !dialogBody.visualResident && liquid.activeDialog === null,
                    3000, "ButtonFocus: Sub-Popup still slides closed on hover loss when button holds focus")
                check(rightPanel.open === true, "ButtonFocus: explicit Right Sidebar stays open")

                // 6) Active context menu pauses hover-loss close until dismissed, then resumes cleanly!
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "CtxMenu: rightPanel hovered")
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "CtxMenu: dialogBody opened")
                GlobalStates.activeContextMenuCount = 1
                wait(30)
                check(win.dialogHoverAutoClosable === false && win.dialogBlocksSidebarClose === true,
                    "CtxMenu: activeContextMenuCount>0 must pause dialog hover auto-close")
                mouseMove(win.contentItem, 100, 100)
                wait(750)
                check(dialogBody.open === true && dialogBody.progress >= 0.99,
                    "CtxMenu: Sub-Popup must NOT close while context menu is open")
                GlobalStates.activeContextMenuCount = 0
                waitUntil(() => !dialogBody.open && !dialogBody.visualResident && liquid.activeDialog === null,
                    3000, "CtxMenu: Sub-Popup resumes hover-loss close once context menu closes")
                check(rightPanel.open === true, "CtxMenu: explicit Right Sidebar stays open")

                // 7) Mixed intent: Explicit Right Sidebar (tier 0) + Sub-Popup (tier 1) + Hover Edgebar (tier 2)
                // Pointer leaves -> Hover Edgebar closes 1st -> Sub-Popup closes 2nd -> Explicit Right Sidebar STAYS OPEN at tier 0!
                corners.centerAnchor.dwellReady = true
                corners.centerAnchor.containsMouse = true
                waitUntil(() => corners.centerPopup.presentationActive && corners.centerPopup.revealProgress >= 0.999,
                    3000, "MixedIntent: Edgebar opened")
                const ebHostMixed = findEdgebarHost()
                check(ebHostMixed !== null && (rightPanel.placement?.inward ?? -1) <= 0.5 && (ebHostMixed.placement?.inward ?? 0) > 350,
                    "MixedIntent: explicit Right Sidebar stays tier 0, hover Edgebar stacks inward at tier 1")
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "MixedIntent: Sub-Popup opened at tier 1")
                waitUntil(() => (ebHostMixed.placement?.inward ?? 0) > (dialogBody.placement?.inward ?? 0) + 350,
                    2500, "MixedIntent: hover Edgebar yields to tier 2 behind Sub-Popup")
                corners.centerAnchor.containsMouse = false
                corners.centerAnchor.dwellReady = false
                const dlgCxM = Math.round(dialogBody.record.content.x + dialogBody.record.content.width * 0.5)
                const dlgCyM = Math.round(dialogBody.record.content.y + dialogBody.record.content.height * 0.5)
                mouseMove(win.contentItem, dlgCxM, dlgCyM)
                wait(150)
                mouseMove(win.contentItem, 100, 100)
                let mixedEbClosed = false
                let mixedDlgClosed = false
                const deadlineM = Date.now() + 4500
                while (Date.now() < deadlineM) {
                    if (!mixedEbClosed && !corners.centerPopup.liquidSemanticVisible) {
                        mixedEbClosed = true
                        check(dialogBody.open === true && rightPanel.open === true,
                            "MixedIntent: hover Edgebar (tier 2) must close BEFORE Sub-Popup (tier 1)")
                    }
                    if (!mixedDlgClosed && !dialogBody.open) {
                        mixedDlgClosed = true
                        check(mixedEbClosed && corners.centerPopup.revealProgress <= 0.05,
                            "MixedIntent: Sub-Popup (tier 1) must wait until hover Edgebar retracted, ebProg="
                            + corners.centerPopup.revealProgress.toFixed(3))
                    }
                    if (!dialogBody.visualResident && !ebHostMixed.visualResident)
                        break
                    wait(16)
                }
                check(mixedEbClosed && mixedDlgClosed && !dialogBody.visualResident && !ebHostMixed.visualResident,
                    "MixedIntent: both hover Edgebar and Sub-Popup must slide closed cleanly")
                wait(450)
                check(rightPanel.open === true && rightPanel.progress >= 0.999 && (rightPanel.placement?.inward ?? -1) <= 0.5,
                    "MixedIntent: explicit Right Sidebar MUST remain open at tier 0 after Edgebar + Sub-Popup close!")

                GlobalStates.closeSidebarRight()
                waitUntil(() => !rightPanel.visualResident, 2500, "Explicit rightPanel closed")

                // 8) Standalone / unpaired WindowDialog (rightPanel closed) uses isolated dialogInputMask and MUST NOT auto-close on hover loss!
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "Standalone: unpaired dialogBody opened")
                check(dialogBody._pairedWithRightPanel === false && win.dialogHoverAutoClosable === false,
                    "Standalone: unpaired dialogBody must NOT be hover auto-closable")
                check(win.mask === win.dialogInputMask,
                    "Standalone: unpaired modal WindowDialog must activate isolated dialogInputMask")
                const dlgCxS = Math.round(dialogBody.record.content.x + dialogBody.record.content.width * 0.5)
                const dlgCyS = Math.round(dialogBody.record.content.y + dialogBody.record.content.height * 0.5)
                mouseMove(win.contentItem, dlgCxS, dlgCyS)
                wait(120)
                mouseMove(win.contentItem, 100, 100)
                wait(850)
                check(dialogBody.open === true && dialogBody.progress >= 0.999 && liquid.activeDialog === mockSubPopup,
                    "Standalone: unpaired WindowDialog MUST NOT close on hover loss!")
                keyClick(Qt.Key_Escape)
                waitUntil(() => !dialogBody.open && !dialogBody.visualResident && liquid.activeDialog === null,
                    2500, "Standalone: physical Key_Escape closes unpaired dialogBody cleanly")

                // Helper to locate editable text fields inside real production dialogs
                const findEditableDescendant = (rootObj) => {
                    const stack = [rootObj]
                    while (stack.length > 0) {
                        const node = stack.pop()
                        if (!node) continue
                        if (node.visible && node.enabled && node.readOnly === false && node.cursorPosition !== undefined)
                            return node
                        const kids = node.children || []
                        for (let i = 0; i < kids.length; ++i) stack.push(kids[i])
                    }
                    return null
                }

                // 9) Real production right-sidebar sub-popups (HotspotDialog, EventsDialog, WifiNetworkItem, NightLightDialog)
                //    with REAL physical Qt.Key_Escape (including alongside QuickNotes & explicit NotificationCenter Edgebars)!
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999 && rightPanel.contentItem.item !== null,
                    3000, "RealSidebar: hover rightPanel opened with live AbyssRightContent")
                const realSidebar = rightPanel.contentItem.item.children[0]
                check(realSidebar && realSidebar.showHotspotDialog !== undefined && realSidebar.showNightLightDialog !== undefined
                    && realSidebar.showEventsDialog !== undefined,
                    "RealSidebar: live CompactSidebarRightContent must be loaded in rightPanel")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "RealSidebar: rightPanel hovered")
                realSidebar.showHotspotDialog = true
                waitUntil(() => liquid.activeDialog !== null && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "RealSidebar: real HotspotDialog opened in dialogBody")
                const hotspotInput = findEditableDescendant(liquid.activeDialog)
                check(hotspotInput !== null, "RealSidebar: found real HotspotDialog MaterialTextField")
                check(win.dialogEditorFocusHeld === false,
                    "RealSidebar: newly opened HotspotDialog must not prematurely hold dialogEditorFocusHeld")
                hotspotInput.forceActiveFocus()
                waitUntil(() => win.dialogEditorFocusHeld === true, 1500,
                    "RealSidebar: focusing real Hotspot SSID sets dialogEditorFocusHeld=true")
                mouseMove(win.contentItem, 100, 100)
                wait(750)
                check(dialogBody.open === true && rightPanel.open === true,
                    "RealSidebar: real HotspotDialog stays open on desktop hover loss while editing SSID")
                keyClick(Qt.Key_Escape)
                waitUntil(() => !dialogBody.open && realSidebar.showHotspotDialog === false,
                    2000, "RealSidebar: physical Key_Escape dismisses real HotspotDialog while editing SSID")
                check(rightPanel.open === true,
                    "RealSidebar: single physical Key_Escape must NOT double-dismiss Right Sidebar")
                waitUntil(() => !dialogBody.visualResident && !rightPanel.visualResident,
                    3500, "RealSidebar: hover Right Sidebar closes cleanly after HotspotDialog physical Esc on desktop")

                // 9b) Real EventsDialog EventTextField editing guard + physical Key_Escape
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999, 3000, "RealEvents: hover rightPanel opened")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "RealEvents: rightPanel hovered")
                realSidebar.showEventsDialog = true
                waitUntil(() => liquid.activeDialog !== null && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "RealEvents: real EventsDialog opened")
                check(win.dialogEditorFocusHeld === false,
                    "RealEvents: newly opened EventsDialog must not prematurely hold dialogEditorFocusHeld")
                const eventInput = findEditableDescendant(liquid.activeDialog)
                check(eventInput !== null, "RealEvents: found real EventsDialog EventTextField")
                eventInput.forceActiveFocus()
                waitUntil(() => win.dialogEditorFocusHeld === true, 1500,
                    "RealEvents: focusing real EventTextField sets dialogEditorFocusHeld=true")
                mouseMove(win.contentItem, 100, 100)
                wait(750)
                check(dialogBody.open === true && rightPanel.open === true,
                    "RealEvents: EventsDialog stays open on desktop hover loss while editing title")
                keyClick(Qt.Key_Escape)
                waitUntil(() => !dialogBody.open && realSidebar.showEventsDialog === false,
                    2000, "RealEvents: physical Key_Escape dismisses EventsDialog while editing")
                waitUntil(() => !dialogBody.visualResident && !rightPanel.visualResident,
                    3500, "RealEvents: hover Right Sidebar closes cleanly after EventsDialog physical Esc on desktop")

                // 9c) Real WifiNetworkItem inline password MaterialTextField editing guard + askingPassword=false release
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999, 3000, "RealWifiPw: hover rightPanel opened")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "RealWifiPw: rightPanel hovered")
                mockWifiPwDialog.mockAp.askingPassword = true
                mockWifiPwDialog.show = true
                waitUntil(() => liquid.activeDialog === mockWifiPwDialog && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "RealWifiPw: WifiNetworkItem password dialog opened")
                const wifiPwInput = findEditableDescendant(mockWifiPwDialog)
                check(wifiPwInput !== null, "RealWifiPw: found real WifiNetworkItem password MaterialTextField")
                wifiPwInput.forceActiveFocus()
                waitUntil(() => win.dialogEditorFocusHeld === true, 1500, "RealWifiPw: password field focused")
                mouseMove(win.contentItem, 100, 100)
                wait(750)
                check(dialogBody.open === true && rightPanel.open === true,
                    "RealWifiPw: WifiNetworkItem password field blocks hover-loss close")
                mockWifiPwDialog.mockAp.askingPassword = false
                waitUntil(() => win.dialogEditorFocusHeld === false && win.dialogHoverAutoClosable === true,
                    1500, "RealWifiPw: askingPassword=false releases dialogEditorFocusHeld")
                waitUntil(() => !dialogBody.visualResident && !rightPanel.visualResident,
                    3500, "RealWifiPw: closing password prompt on desktop lets Sub-Popup + Right Sidebar slide closed")

                // 9d) Physical Key_Escape with QuickNotes Edgebar AND explicit NotificationCenter Edgebar open (zero shortcut ambiguity!)
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999, 3000, "EscAmbig: hover rightPanel opened")
                corners.notesAnchor.dwellReady = true
                corners.notesAnchor.containsMouse = true
                waitUntil(() => corners.notesPopup.presentationActive && corners.notesPopup.revealProgress >= 0.999,
                    3000, "EscAmbig: QuickNotes Edgebar opened")
                GlobalStates.openNotificationCenter(outName, false)
                waitUntil(() => corners.centerPopup.presentationActive && corners.centerPopup.revealProgress >= 0.999,
                    3000, "EscAmbig: explicit NotificationCenter Edgebar opened")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "EscAmbig: rightPanel hovered")
                realSidebar.showHotspotDialog = true
                waitUntil(() => liquid.activeDialog !== null && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "EscAmbig: HotspotDialog opened alongside QuickNotes + explicit NotificationCenter")
                const hotspotAmbigInput = findEditableDescendant(liquid.activeDialog)
                hotspotAmbigInput.forceActiveFocus()
                waitUntil(() => win.dialogEditorFocusHeld === true, 1500, "EscAmbig: Hotspot SSID focused")
                keyClick(Qt.Key_Escape)
                waitUntil(() => !dialogBody.open && liquid.activeDialog === null && realSidebar.showHotspotDialog === false,
                    2000, "EscAmbig: single physical Key_Escape must dismiss HotspotDialog with ZERO ambiguity even when QuickNotes + explicit NotificationCenter are open!")
                check(rightPanel.open === true && corners.notesPopup.presentationActive === true
                    && corners.centerPopup.presentationActive === true,
                    "EscAmbig: first physical Esc must close ONLY HotspotDialog, preserving Right Sidebar, QuickNotes, and NotificationCenter")
                GlobalStates.closeNotificationCenter()
                corners.notesAnchor.containsMouse = false
                corners.notesAnchor.dwellReady = false
                mouseMove(win.contentItem, 100, 100)
                waitUntil(() => !dialogBody.visualResident && !rightPanel.visualResident
                    && !corners.notesPopup.presentationActive && !corners.centerPopup.presentationActive,
                    5000, "EscAmbig: all surfaces cleaned up")

                // 9e) Active overlayPopupActive (e.g. StyledComboBox) pauses hover-loss close and resumes on unregister
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999, 3000, "OverlayPause: hover rightPanel opened")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "OverlayPause: rightPanel hovered")
                realSidebar.showNightLightDialog = true
                waitUntil(() => liquid.activeDialog !== null && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "OverlayPause: NightLightDialog opened")
                const fakeOverlay = Qt.createQmlObject('import QtQuick; Item { visible: true; width: 120; height: 120 }', win.contentItem)
                win.registerOverlayPopup(fakeOverlay, fakeOverlay)
                wait(30)
                check(win.overlayPopupActive === true && win.dialogHoverAutoClosable === false && win.dialogBlocksSidebarClose === true,
                    "OverlayPause: active overlayPopup must pause dialogHoverAutoClosable and block sidebar close")
                mouseMove(win.contentItem, 100, 100)
                wait(750)
                check(dialogBody.open === true && rightPanel.open === true,
                    "OverlayPause: Sub-Popup and Right Sidebar must stay open while overlay popup is active")
                win.unregisterOverlayPopup(fakeOverlay)
                fakeOverlay.destroy()
                waitUntil(() => !dialogBody.visualResident && !rightPanel.visualResident,
                    4000, "OverlayPause: Sub-Popup and Right Sidebar resume hover-loss cascade after overlay popup closes")

                // 9f) Rapid A -> B sub-popup switching (while open AND mid-close) + concurrent Left & Right hover sidebars!
                const leftPanel = findChildByIdOrIdentity(win, "leftPanel")
                check(leftPanel !== null, "MultiSidebar: leftPanel found")
                GlobalStates.openSidebarLeft(outName, true)
                waitUntil(() => leftPanel.open && leftPanel.progress >= 0.999, 3000, "MultiSidebar: leftPanel opened")
                const lpCx9 = Math.round(leftPanel.record.content.x + leftPanel.record.content.width * 0.5)
                const lpCy9 = Math.round(leftPanel.record.content.y + leftPanel.record.content.height * 0.5)
                mouseMove(win.contentItem, lpCx9, lpCy9)
                wait(100)
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999, 3000, "MultiSidebar: rightPanel opened")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                wait(100)
                realSidebar.showNightLightDialog = true
                waitUntil(() => liquid.activeDialog !== null && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "RapidSwitch: NightLightDialog opened")
                realSidebar.showHotspotDialog = true
                waitUntil(() => realSidebar.showHotspotDialog === true && realSidebar.showNightLightDialog === false
                    && liquid.activeDialog !== null && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "RapidSwitch: switched NightLight -> Hotspot while hovering Right Sidebar")
                check(win._dialogSawHoverSession === true && win.dialogHoverAutoClosable === true,
                    "RapidSwitch: switched Hotspot must remain hover-auto-closable")
                mouseMove(win.contentItem, Math.round(win.width * 0.5), 100)
                waitUntil(() => !dialogBody.open && dialogBody.progress > 0.10 && dialogBody.progress < 0.95,
                    3000, "RapidSwitch: Hotspot mid-close")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                realSidebar.showNightLightDialog = true
                waitUntil(() => liquid.activeDialog !== null && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "RapidSwitch: NightLightDialog opened during Hotspot closing slide")
                check(liquid.closingDialog === null && win._dialogSawHoverSession === true && win.dialogHoverAutoClosable === true,
                    "RapidSwitch: mid-close switch clears closingDialog and stays hover-auto-closable")
                mouseMove(win.contentItem, Math.round(win.width * 0.5), 100)
                waitUntil(() => !leftPanel.visualResident && !dialogBody.visualResident && !rightPanel.visualResident,
                    5000, "MultiSidebar: Left Sidebar + Sub-Popup + Right Sidebar all cascade close cleanly on hover loss")

                // 9g) Non-right edge (System Sidebar swapped to left edge) keeps dialogBody paired & hover-auto-closable!
                Config.setNestedValues({
                    "sidebar.shellLayout.feature.slot": "right",
                    "sidebar.shellLayout.system.slot": "left"
                })
                wait(150)
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999 && rightPanel.edge === "left",
                    3000, "SwappedEdge: systemSidebar opened on left edge")
                const rpCxSwap = Math.round(rightPanel.record.content.x + rightPanel.record.content.width * 0.5)
                const rpCySwap = Math.round(rightPanel.record.content.y + rightPanel.record.content.height * 0.5)
                mouseMove(win.contentItem, rpCxSwap, rpCySwap)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "SwappedEdge: hovered left-mounted systemSidebar")
                realSidebar.showNightLightDialog = true
                waitUntil(() => liquid.activeDialog !== null && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "SwappedEdge: NightLightDialog opened beside left-mounted systemSidebar")
                check(dialogBody.edge === "left" && dialogBody._pairedWithRightPanel === true && win.dialogHoverAutoClosable === true,
                    "SwappedEdge: dialogBody must follow rightPanel.edge='left', pair cleanly, and hover-auto-close")
                mouseMove(win.contentItem, Math.round(win.width * 0.5), 100)
                waitUntil(() => !dialogBody.visualResident && !rightPanel.visualResident,
                    4000, "SwappedEdge: Sub-Popup + left-mounted systemSidebar cascade close cleanly on hover loss")
                Config.setNestedValues({
                    "sidebar.shellLayout.feature.slot": "left",
                    "sidebar.shellLayout.system.slot": "right"
                })
                wait(150)

                // Real NightLightDialog hover-loss cascade close on default right edge
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999 && rightPanel.edge === "right",
                    3000, "RealNightLight: hover rightPanel opened")
                mouseMove(win.contentItem, rpCx2, rpCy2)
                waitUntil(() => win.screenEdgeHoverSessionActive, 1500, "RealNightLight: rightPanel hovered")
                realSidebar.showNightLightDialog = true
                waitUntil(() => liquid.activeDialog !== null && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "RealNightLight: real NightLightDialog opened")
                const dlgCxNL = Math.round(dialogBody.record.content.x + dialogBody.record.content.width * 0.5)
                const dlgCyNL = Math.round(dialogBody.record.content.y + dialogBody.record.content.height * 0.5)
                mouseMove(win.contentItem, dlgCxNL, dlgCyNL)
                wait(250)
                check(dialogBody.open === true && rightPanel.open === true && win.dialogEditorFocusHeld === false,
                    "RealNightLight: hovering real NightLightDialog keeps both open")
                mouseMove(win.contentItem, 100, 100)
                waitUntil(() => !dialogBody.open && !dialogBody.visualResident && realSidebar.showNightLightDialog === false,
                    3000, "RealNightLight: real NightLightDialog slides closed on hover loss")
                waitUntil(() => !rightPanel.open && !rightPanel.visualResident,
                    3000, "RealNightLight: hover Right Sidebar slides closed after real NightLightDialog")

                // ══════════════════════════════════════════════════════════════════
                // LIVE ORDER B: Right Sidebar 1st -> Edgebar 2nd -> Sub-Popup
                // Stack: Edgebar (tier 0) -> Right Sidebar (tier 1) -> Sub-Popup (tier 2)
                // ══════════════════════════════════════════════════════════════════
                GlobalStates.openSidebarRight(outName, true)
                waitUntil(() => rightPanel.open && rightPanel.progress >= 0.999 && (rightPanel.placement?.inward ?? -1) <= 0.5,
                    3000, "OrderB rightPanel opened 1st at inward=0")
                const rpOrderB = rightPanel.activationOrder

                corners.centerAnchor.dwellReady = true
                corners.centerAnchor.containsMouse = true
                waitUntil(() => corners.centerPopup.presentationActive && corners.centerPopup.revealProgress >= 0.999,
                    3000, "OrderB centerPopup opened 2nd")
                const ebHostB = findEdgebarHost()
                check(ebHostB !== null && ebHostB.open === true, "Order B: Edgebar hosted in styledPopupHost")
                wait(80)
                check(ebHostB.activationOrder > rpOrderB,
                    "Order B: Edgebar opened 2nd must have higher activationOrder (" + ebHostB.activationOrder + " vs " + rpOrderB + ")")
                check((ebHostB.placement?.inward ?? -1) <= 0.5,
                    "Order B: Edgebar (newer) MUST anchor at inward=0, got " + ebHostB.placement?.inward)
                check((rightPanel.placement?.inward ?? 0) > 350,
                    "Order B: Right Sidebar (older) MUST stack inward at tier 1, got " + rightPanel.placement?.inward)

                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "OrderB dialogBody open + progress=1")
                wait(80)
                check((ebHostB.placement?.inward ?? -1) <= 0.5,
                    "Order B: Edgebar stays at inward=0 with Sub-Popup open, got " + ebHostB.placement?.inward)
                check((rightPanel.placement?.inward ?? 0) > 350,
                    "Order B: Right Sidebar stays at tier 1 with Sub-Popup open, got " + rightPanel.placement?.inward)
                check((dialogBody.placement?.inward ?? 0) > (rightPanel.placement?.inward ?? 0) + 350,
                    "Order B: dialogBody sits at tier 2 immediately beside Right Sidebar, got " + dialogBody.placement?.inward)
                check(ebHostB.z > rightPanel.z && rightPanel.z > dialogBody.z,
                    "Order B: z ordering must satisfy Edgebar > RightSidebar > dialogBody")

                // Hover retention in Order B: hovering Sub-Popup keeps Edgebar hovered & open!
                corners.centerAnchor.containsMouse = false
                corners.centerAnchor.dwellReady = false
                escFallback.forceActiveFocus()
                wait(30)
                const dlgCxB = Math.round(dialogBody.record.content.x + dialogBody.record.content.width * 0.5)
                const dlgCyB = Math.round(dialogBody.record.content.y + dialogBody.record.content.height * 0.5)
                mouseMove(win.contentItem, dlgCxB, dlgCyB)
                wait(750)
                check(dialogBody.directHovered === true && win.dialogDirectInteracting === true
                    && win.rightSidebarDirectInteracting === true && win.screenEdgeHoverSessionActive === true
                    && ebHostB.pairedSidebarHovered === true,
                    "Order B: hovering Sub-Popup must keep Edgebar hover session active")
                check(ebHostB.open === true && corners.centerPopup.presentationActive === true && corners.centerPopup.revealProgress >= 0.99,
                    "Order B: Edgebar MUST NOT slide closed while hovering Sub-Popup!")
                check(rightPanel.open === true, "Order B: Right Sidebar must stay open while hovering Sub-Popup")

                // Esc closes ONLY Sub-Popup, leaving Edgebar at tier 0 and Right Sidebar at tier 1!
                const rpCxB = Math.round(rightPanel.record.content.x + rightPanel.record.content.width * 0.5)
                const rpCyB = Math.round(rightPanel.record.content.y + rightPanel.record.content.height * 0.5)
                escFallback.triggerEscape()
                waitUntil(() => liquid.activeDialog === null && !dialogBody.open && mockSubPopup.show === false,
                    2000, "OrderB Esc closes dialogBody")
                check(rightPanel.open === true && ebHostB.open === true && corners.centerPopup.presentationActive === true,
                    "Order B: Esc must close ONLY Sub-Popup, leaving Right Sidebar AND Edgebar open")
                mouseMove(win.contentItem, rpCxB, rpCyB)
                waitUntil(() => !dialogBody.visualResident, 2500, "OrderB dialogBody finished closing slide")
                check((ebHostB.placement?.inward ?? -1) <= 0.5 && (rightPanel.placement?.inward ?? 0) > 350,
                    "Order B: after Esc, Edgebar stays tier 0 and Right Sidebar stays tier 1")

                // Order B full 3-panel hover-loss FIFO cascade: reopen Sub-Popup, hover it, leave to desktop ->
                // Sub-Popup (tier 2) closes 1st -> Right Sidebar (tier 1) closes 2nd -> Edgebar (tier 0) closes 3rd!
                mockSubPopup.show = true
                waitUntil(() => liquid.activeDialog === mockSubPopup && dialogBody.open && dialogBody.progress >= 0.999,
                    3000, "OrderB cascade dialogBody reopened")
                mouseMove(win.contentItem, dlgCxB, dlgCyB)
                wait(120)
                check(win._dialogSawHoverSession === true && win.dialogHoverAutoClosable === true,
                    "Order B cascade: dialogBody ready for hover-loss cascade")
                mouseMove(win.contentItem, 100, 100)
                const orderBCloseEvents = []
                let orderBDlgClosed = false
                let orderBRpClosed = false
                let orderBEbClosed = false
                const deadlineB = Date.now() + 5000
                while (Date.now() < deadlineB) {
                    if (!orderBDlgClosed && !dialogBody.open) {
                        orderBDlgClosed = true
                        orderBCloseEvents.push("dialog")
                        check(rightPanel.open === true && ebHostB.open === true,
                            "Order B cascade: Sub-Popup (tier 2) must close BEFORE Right Sidebar & Edgebar")
                    }
                    if (!orderBRpClosed && !rightPanel.open) {
                        orderBRpClosed = true
                        orderBCloseEvents.push("rightPanel")
                        check(orderBDlgClosed && dialogBody.progress <= 0.05,
                            "Order B cascade: Right Sidebar (tier 1) must wait until Sub-Popup retracted, dlgProg="
                            + dialogBody.progress.toFixed(3))
                        check(ebHostB.open === true,
                            "Order B cascade: Edgebar (tier 0) must still be open when Right Sidebar starts closing")
                    }
                    if (!orderBEbClosed && !corners.centerPopup.liquidSemanticVisible) {
                        orderBEbClosed = true
                        orderBCloseEvents.push("edgebar")
                        check(orderBRpClosed && rightPanel.progress <= 0.05,
                            "Order B cascade: Edgebar (tier 0) must wait until Right Sidebar retracted, rpProg="
                            + rightPanel.progress.toFixed(3))
                    }
                    if (dialogBody.visualResident && rightPanel.visualResident
                            && dialogBody.record.content.width > 0 && rightPanel.record.content.width > 0) {
                        const gapDrB = rightPanel.record.content.x - (dialogBody.record.content.x + dialogBody.record.content.width)
                        check(gapDrB >= -1.5, "Order B cascade: dialogBody overlapped rightPanel! gap=" + gapDrB.toFixed(1))
                    }
                    if (rightPanel.visualResident && ebHostB.visualResident
                            && rightPanel.record.content.width > 0 && ebHostB.record.content.width > 0) {
                        const gapReB = ebHostB.record.content.x - (rightPanel.record.content.x + rightPanel.record.content.width)
                        check(gapReB >= -1.5, "Order B cascade: rightPanel overlapped Edgebar! gap=" + gapReB.toFixed(1))
                    }
                    if (!ebHostB.visualResident && !dialogBody.visualResident && !rightPanel.visualResident)
                        break
                    wait(16)
                }
                check(orderBCloseEvents.join(",") === "dialog,rightPanel,edgebar",
                    "Order B cascade close order must be dialog,rightPanel,edgebar; got " + orderBCloseEvents.join(","))
                check(!ebHostB.visualResident && !dialogBody.visualResident && !rightPanel.visualResident
                    && liquid.activeDialog === null && !GlobalStates.sidebarRightOpen,
                    "Order B cascade: all 3 hover surfaces must finish closed automatically")

                console.info("LIVE_PERIMETER_EDGEBAR_DIALOG_PASS", root.checks)
            } catch (e) {
                console.error("LIVE_PERIMETER_EDGEBAR_DIALOG_FAIL", String(e))
            }
            Qt.quit()
        }
    }

    Timer {
        interval: 150
        running: true
        onTriggered: test.run()
    }
}
'''


def _run_qml_suite(qml_text: str, pass_marker: str, fail_marker: str, timeout: int, with_snapshots: bool) -> str:
    with tempfile.TemporaryDirectory(prefix="alis-sidebar-dialogs-") as td:
        folder = Path(td)
        for entry in ("modules", "services", "GlobalStates.qml", "qmldir", "scripts", "assets", "defaults", "translations"):
            src = ROOT / entry
            if src.exists():
                (folder / entry).symlink_to(src)
        (folder / "shell.qml").write_text(qml_text, encoding="utf-8")

        with native_test_session.private_wayland(folder, isolate_xdg=True) as env:
            if not env:
                print("SKIP: Private Wayland session unavailable")
                return "SKIP"
            cfg = folder / "config" / "alis"
            cfg.mkdir(parents=True, exist_ok=True)
            defaults = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
            defaults["sounds"]["notifications"] = False
            defaults["panelFamily"] = "abyss"
            defaults["abyss"]["companion"]["enabled"] = False
            (cfg / "config.json").write_text(json.dumps(defaults), encoding="utf-8")
            if with_snapshots and SNAPSHOT_DIR:
                Path(SNAPSHOT_DIR).mkdir(parents=True, exist_ok=True)
                env["ALIS_DIALOG_SNAPSHOT_DIR"] = SNAPSHOT_DIR
            res = native_test_session.run_qs(folder, env, timeout=timeout)

        out = res.stdout or ""
        if res.returncode != 0 or pass_marker not in out or fail_marker in out:
            raise AssertionError(f"{pass_marker} runtime test failed (rc={res.returncode}):\n{out}")

        for bad in ("TypeError:", "ReferenceError:", "Binding loop", "Unable to assign", "is not a type", "Detected recursive rearrange"):
            if bad in out:
                raise AssertionError(f"QML runtime error ({bad}) detected:\n{out}")

        return [line for line in out.splitlines() if pass_marker in line][-1].strip()


def main() -> int:
    verify_static()
    if not shutil.which("qs"):
        print("SKIP: qs binary unavailable")
        return 0

    pass1 = _run_qml_suite(TEST_QML, "SIDEBAR_RIGHT_DIALOGS_PASS", "SIDEBAR_RIGHT_DIALOGS_FAIL", timeout=90, with_snapshots=True)
    if pass1 == "SKIP":
        return 0
    print(f"PASS: {pass1}")

    pass2 = _run_qml_suite(LIVE_PERIMETER_QML, "LIVE_PERIMETER_EDGEBAR_DIALOG_PASS", "LIVE_PERIMETER_EDGEBAR_DIALOG_FAIL", timeout=120, with_snapshots=False)
    if pass2 != "SKIP":
        print(f"PASS: {pass2}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
