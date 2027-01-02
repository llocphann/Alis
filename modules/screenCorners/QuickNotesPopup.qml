pragma ComponentBehavior: Bound

import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Window
import qs.modules.bar as Bar
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.sidebarRight.notepad
import qs.modules.sidebarRight.pomodoro
import qs.modules.dashboard
import qs.services

// Bottom-left hover surface for notes, tasks and timers.
//
// Hover reveals two groups: notes/tasks and the three timer modes. The popup
// pre-arms OnDemand keyboard focus for the note and task editors, while timer
// controls remain pointer interactive without taking keyboard focus on hover.
Bar.StyledPopup {
    id: root

    required property Item anchorItem
    property bool editorFocused: false
    // Keep keyboard ownership after the first Escape until the second closes.
    property bool escapeArmed: false
    property bool entryBridgeHeld: false
    // Popup ownership is local to this output. Do not reuse timer.pinnedToBar:
    // that persistent state controls the independent Bar timer indicator.
    property bool popupPinned: false
    // Set by Abyss hosts while a blocking heavy overlay or modal (Dashboard,
    // Settings, Nexus, Polkit, RegionSelector, etc.) covers this output.
    // Actively-editing or pinned sessions suspend cleanly (flushing drafts and
    // releasing exclusive keyboard focus) and auto-restore once unblocked;
    // hover-only sessions close cleanly without resurrecting.
    property bool externallyBlocked: false
    property bool _suspendedByBlock: false
    property bool _restoreEditorOnUnblock: false
    property bool _restorePinnedOnUnblock: false
    property bool _restoreTodoDialogOnUnblock: false
    property var _suspendedTodoDraft: null
    property bool _restoringTodoDialog: false
    property bool _suspendingForBlock: false
    property bool _refocusEditorWhenReady: false
    property var _pendingBlockCapture: null
    property int _pendingBlockCaptureGen: 0
    property int selectedMainTab: 0
    property int selectedNotesTab: 0
    property int selectedTimerTab: Persistent.states?.timer?.tab ?? 0
    // Notes/To-do and Timers sub-tabs share the same auto-hide child tray pattern.
    // Their animated height participates in ColumnLayout so it takes space from
    // the active view instead of covering content.
    property bool notesTrayOpen: false
    property bool timersTrayOpen: false
    // One animated progress drives both reserved layout height and opacity.
    // This avoids the 4px end-of-close snap from separate height/gap states and
    // also makes hover reversals continue smoothly from the current frame.
    property real notesTrayReveal:
        root.selectedMainTab === 0 && root.notesTrayOpen ? 1.0 : 0.0
    property real timersTrayReveal:
        root.selectedMainTab === 1 && root.timersTrayOpen ? 1.0 : 0.0

    Behavior on notesTrayReveal {
        enabled: Appearance.animationsEnabled
        NumberAnimation {
            duration: Appearance.animation.elementResize.duration
            easing.type: Appearance.animation.elementResize.type
            easing.bezierCurve:
                Appearance.animation.elementResize.bezierCurve
        }
    }

    Behavior on timersTrayReveal {
        enabled: Appearance.animationsEnabled
        NumberAnimation {
            duration: Appearance.animation.elementResize.duration
            easing.type: Appearance.animation.elementResize.type
            easing.bezierCurve:
                Appearance.animation.elementResize.bezierCurve
        }
    }

    // Driven imperatively via todoViewLoader signals to break the binding cycle
    // (_rawVisibleRequest -> alternativeVisibleCondition -> todoDialogOpen ->
    // todoViewLoader.item -> todoViewLoader.active -> presentationActive -> _rawVisibleRequest).
    property bool todoDialogOpen: false
    function _syncTodoDialogOpen(): void {
        if (!root || !root._live)
            return
        const open = Boolean(todoViewLoader.item?.showAddDialog ?? false)
        if (root.todoDialogOpen !== open)
            root.todoDialogOpen = open
    }
    property string cornerAttachmentEdge: "bottom"
    property string cornerTangentEdge: ""
    property real cornerAttachmentThickness: Math.max(1, Math.min(32,
        Math.round(Config.options?.appearance?.screenEdge?.width ?? 10)))
    readonly property real requestedPopupWidth: Math.max(280, Math.min(720,
        Config.options?.quickNotes?.popupWidth ?? 420))
    // All Notes/To-do/Timers faces share one configured popup envelope.
    // Switching modes must never resize the corner surface underneath the user.
    readonly property real requestedPopupHeight: Math.max(300,
        Math.min(640, Config.options?.quickNotes?.popupHeight ?? 300))

    // The corner's hover permission is revoked as soon as Settings chooses
    // Module Icon, before the old ScreenCorners Loader finishes detaching.
    // Module-hosted instances keep the default true and use their icon.
    property bool hoverAllowed: true
    hoverTarget: root.anchorItem
    barAutoHideHoldEnabled: false
    tangentEdgeOverride: root.cornerTangentEdge
    attachmentEdgeOverride: root.cornerAttachmentEdge
    attachmentThicknessOverride: root.cornerAttachmentThickness
    hoverActivates: root.hoverAllowed
    alternativeVisibleCondition: root.editorFocused || root.todoDialogOpen
        || root.entryBridgeHeld || root.popupPinned || root.escapeArmed
        || root._restoringTodoDialog
    fifoAutoClosable: root.hoverAllowed && !root.editorFocused && !root.todoDialogOpen
        && !root.popupPinned && !root.escapeArmed && !root._restoringTodoDialog
    // Pre-arm click-to-focus before the first editor click. OnDemand does not
    // steal focus merely because the hover popup is visible.
    keyboardFocusOnDemand: true
    keyboardFocus: root.editorFocused || root.todoDialogOpen || root.escapeArmed
    exclusiveKeyboardFocus: true
    // Keep the fullscreen catcher below this Overlay surface so it cannot cover
    // the TextArea or replace its I-beam cursor after editor focus is acquired.
    outsideClickBackdropBelowPopup: true
    closeOnOutsideClick: root.editorFocused || root.todoDialogOpen || root.escapeArmed
    popupBackgroundMargin: 0

    function enterEditorMode(): void {
        if (!root.presentationActive || !Notepad.ready || !notesViewLoader.item)
            return
        // editorActivated is emitted only after TextArea actually gains
        // activeFocus through the pre-armed OnDemand layer-shell surface.
        // From this point Exclusive focus simply preserves ownership while the
        // user types; it is no longer responsible for making the first click work.
        root.escapeArmed = false
        root.editorFocused = true
    }

    function leaveEditorMode(preserveNotesTray = false): void {
        entryBridgeTimer.stop()
        root.entryBridgeHeld = false
        if (!preserveNotesTray) {
            notesTrayHideTimer.stop()
            timersTrayHideTimer.stop()
            root.notesTrayOpen = false
            root.timersTrayOpen = false
        }
        root._refocusEditorWhenReady = false
        if (notesViewLoader.item) {
            notesViewLoader.item.flushPendingSave()
            notesViewLoader.item.releaseEditorFocus()
        }
        root.editorFocused = false
    }

    function clearSuspendedSession(): void {
        root._suspendedByBlock = false
        root._restoreEditorOnUnblock = false
        root._restorePinnedOnUnblock = false
        root._restoreTodoDialogOnUnblock = false
        root._suspendedTodoDraft = null
        root._restoringTodoDialog = false
        root._refocusEditorWhenReady = false
        root._pendingBlockCapture = null
        root._pendingBlockCaptureGen += 1
    }

    function _capturePendingTodoBeforeBlock(draft): void {
        if (!root || !root._live || root._suspendingForBlock)
            return
        if (root.externallyBlocked) {
            root._suspendedByBlock = true
            root._restoreTodoDialogOnUnblock = true
            root._suspendedTodoDraft = draft
            return
        }
        const prev = root._pendingBlockCapture ?? ({})
        root._pendingBlockCapture = {
            editor: Boolean(prev.editor),
            pinned: Boolean(prev.pinned),
            todo: true,
            todoDraft: draft
        }
        const captureGen = ++root._pendingBlockCaptureGen
        Qt.callLater(() => {
            if (root && root._live && captureGen === root._pendingBlockCaptureGen
                    && !root.externallyBlocked)
                root._pendingBlockCapture = null
        })
    }

    function suspendForBlock(): void {
        const captureEditor = root._restoreEditorOnUnblock
            || root.editorFocused
            || Boolean(root._pendingBlockCapture?.editor)
        const capturePinned = root._restorePinnedOnUnblock
            || root.popupPinned
            || Boolean(root._pendingBlockCapture?.pinned)
        const captureTodo = root._restoreTodoDialogOnUnblock
            || root.todoDialogOpen
            || root._restoringTodoDialog
            || Boolean(root._pendingBlockCapture?.todo)
        const captureTodoDraft = root.todoDialogOpen && todoViewLoader.item
                && typeof todoViewLoader.item.captureAddDialogDraft === "function"
            ? todoViewLoader.item.captureAddDialogDraft()
            : (root._pendingBlockCapture?.todoDraft ?? root._suspendedTodoDraft)
        root._pendingBlockCapture = null
        root._pendingBlockCaptureGen += 1
        if (captureEditor || capturePinned || captureTodo) {
            root._suspendedByBlock = true
            root._restoreEditorOnUnblock = captureEditor
            root._restorePinnedOnUnblock = capturePinned
            root._restoreTodoDialogOnUnblock = captureTodo
            root._suspendedTodoDraft = captureTodo ? captureTodoDraft : null
            if (root.presentationActive || root.editorFocused
                    || root.popupPinned || root.todoDialogOpen
                    || root._restoringTodoDialog || root._lingerVisible) {
                root._suspendingForBlock = true
                root.popupPinned = false
                root._restoringTodoDialog = false
                root.leaveEditorMode()
                if (todoViewLoader.item)
                    todoViewLoader.item.showAddDialog = false
                root.dismissPresentation()
                root._suspendingForBlock = false
            }
            return
        }
        root.clearSuspendedSession()
        if (root.presentationActive || root._lingerVisible)
            root.dismissPresentation()
    }

    function _applyPendingEditorFocus(): void {
        if (!root || !root._live || !root._refocusEditorWhenReady
                || root._placementEvicted || root.externallyBlocked
                || !root.presentationActive || !root.editorFocused
                || root.selectedMainTab !== 0 || root.selectedNotesTab !== 0
                || !Notepad.ready || !notesViewLoader.item)
            return
        // Wait until AbyssSurfaceController._rehostPopup attaches contentRoot
        // into the live presentation window before transferring activeFocus.
        if (root._liquidController && (!contentRoot.parent || !contentRoot.Window.window))
            return
        root._refocusEditorWhenReady = false
        notesViewLoader.item.focusEditor()
    }

    function _applyPendingTodoRestore(): void {
        if (!root || !root._live || !root._restoringTodoDialog
                || root._placementEvicted || root.externallyBlocked
                || !root.presentationActive
                || root.selectedMainTab !== 0 || root.selectedNotesTab !== 1
                || !todoViewLoader.item)
            return
        if (root._liquidController && (!contentRoot.parent || !contentRoot.Window.window))
            return
        const draft = root._suspendedTodoDraft
        root._suspendedTodoDraft = null
        if (typeof todoViewLoader.item.restoreAddDialogDraft === "function")
            todoViewLoader.item.restoreAddDialogDraft(draft)
        else
            todoViewLoader.item.showAddDialog = true
        root._restoringTodoDialog = false
    }

    function _restoreSuspendedSession(): void {
        const restoreEditor = root._restoreEditorOnUnblock
        const restorePinned = root._restorePinnedOnUnblock
        const restoreTodo = root._restoreTodoDialogOnUnblock
        const todoDraft = root._suspendedTodoDraft
        root._suspendedByBlock = false
        root._restoreEditorOnUnblock = false
        root._restorePinnedOnUnblock = false
        root._restoreTodoDialogOnUnblock = false
        root._pendingBlockCapture = null
        root._pendingBlockCaptureGen += 1
        if (!restoreEditor && !restorePinned && !restoreTodo) {
            root._suspendedTodoDraft = null
            return
        }
        root._liquidDismissed = false
        if (restorePinned)
            root.popupPinned = true
        if (restoreEditor) {
            root._suspendedTodoDraft = null
            root.selectedMainTab = 0
            root.selectedNotesTab = 0
            root.escapeArmed = false
            root._refocusEditorWhenReady = true
            root.editorFocused = true
            Qt.callLater(root._applyPendingEditorFocus)
        } else if (restoreTodo) {
            root._suspendedTodoDraft = todoDraft
            root.selectedMainTab = 0
            root.selectedNotesTab = 1
            root.escapeArmed = false
            root._restoringTodoDialog = true
            Qt.callLater(root._applyPendingTodoRestore)
        } else {
            root._suspendedTodoDraft = null
        }
    }

    on_PlacementEvictedChanged: {
        if (root._placementEvicted) {
            if (root.editorFocused) {
                if (notesViewLoader.item)
                    notesViewLoader.item.flushPendingSave()
                root._refocusEditorWhenReady = true
            }
            return
        }
        if (!root.presentationActive || root.externallyBlocked)
            return
        if (root.editorFocused) {
            root._refocusEditorWhenReady = true
            Qt.callLater(root._applyPendingEditorFocus)
        } else if (root.todoDialogOpen && todoViewLoader.item
                && typeof todoViewLoader.item.focusAddDialogInput === "function") {
            Qt.callLater(todoViewLoader.item.focusAddDialogInput)
        }
    }

    property QtObject _notepadReadyFocusConnections: Connections {
        target: Notepad
        function onReadyChanged(): void {
            if (Notepad.ready && root._refocusEditorWhenReady)
                Qt.callLater(root._applyPendingEditorFocus)
        }
    }

    property QtObject _windowActiveFocusConnections: Connections {
        target: contentRoot.Window.window
        ignoreUnknownSignals: true
        function onActiveChanged(): void {
            if (!contentRoot.Window.window?.active
                    || !root.presentationActive
                    || root._placementEvicted || root.externallyBlocked)
                return
            if (root.editorFocused && notesViewLoader.item
                    && !notesViewLoader.item.editorActiveFocus) {
                root._refocusEditorWhenReady = false
                notesViewLoader.item.focusEditor()
            } else if (root.todoDialogOpen && todoViewLoader.item
                    && typeof todoViewLoader.item.focusAddDialogInput === "function") {
                todoViewLoader.item.focusAddDialogInput()
            }
        }
    }

    onExternallyBlockedChanged: {
        if (root.externallyBlocked) {
            root.suspendForBlock()
            return
        }
        if (!root._suspendedByBlock)
            return
        Qt.callLater(() => {
            if (!root || !root._live || root.externallyBlocked || !root._suspendedByBlock)
                return
            if (!root.hoverAllowed || !root._anchorReady
                    || (root._liquidController && !root._liquidController.presented)) {
                root.clearSuspendedSession()
                return
            }
            root._restoreSuspendedSession()
        })
    }

    function holdNotesTray(): void {
        notesTrayHideTimer.stop()
        if (root.selectedMainTab === 0)
            root.notesTrayOpen = true
    }

    function releaseNotesTray(): void {
        // A small grace period prevents the tray from blinking while the
        // pointer crosses child controls or the 4px visual gap.
        if (root.notesTrayOpen)
            notesTrayHideTimer.restart()
    }

    function holdTimersTray(): void {
        timersTrayHideTimer.stop()
        if (root.selectedMainTab === 1)
            root.timersTrayOpen = true
    }

    function releaseTimersTray(): void {
        if (root.timersTrayOpen)
            timersTrayHideTimer.restart()
    }

    function selectTimerTab(index): void {
        const clamped = Math.max(0, Math.min(2, index))
        root.selectedTimerTab = clamped
        if (Persistent?.states?.timer)
            Persistent.states.timer.tab = clamped
        if (timerViewLoader.item && timerViewLoader.item.currentTab !== clamped)
            timerViewLoader.item.currentTab = clamped
        if (root.selectedMainTab === 1) {
            if (tabDockHover.hovered)
                root.holdTimersTray()
            else if (root.timersTrayOpen)
                root.releaseTimersTray()
        }
    }

    onRequestClose: {
        if (!root._suspendingForBlock)
            root.clearSuspendedSession()
        // An outside click releases keyboard editing, not the user's pin.
        // Allocator/owner loss uses dismissPresentation() and revokes both.
        if (root._liquidDismissed)
            root.popupPinned = false
        root.escapeArmed = false
        root.leaveEditorMode()
        if (todoViewLoader.item)
            todoViewLoader.item.showAddDialog = false
    }
    onSelectedMainTabChanged: {
        root.escapeArmed = false
        const keepNotesTray = root.selectedMainTab === 0 && tabDockHover.hovered
        const keepTimersTray = root.selectedMainTab === 1 && tabDockHover.hovered
        root.leaveEditorMode(keepNotesTray || keepTimersTray)
        if (root.selectedMainTab !== 0) {
            notesTrayHideTimer.stop()
            root.notesTrayOpen = false
        } else if (tabDockHover.hovered) {
            root.holdNotesTray()
        }
        if (root.selectedMainTab !== 1) {
            timersTrayHideTimer.stop()
            root.timersTrayOpen = false
        } else {
            if (Persistent?.states?.timer && Persistent.states.timer.tab !== undefined)
                root.selectedTimerTab = Persistent.states.timer.tab
            if (tabDockHover.hovered)
                root.holdTimersTray()
        }
    }
    onSelectedNotesTabChanged: {
        root.escapeArmed = false
        root.leaveEditorMode(true)
        if (root.selectedMainTab === 0) {
            if (tabDockHover.hovered)
                root.holdNotesTray()
            else if (root.notesTrayOpen)
                root.releaseNotesTray()
        }
    }
    onSelectedTimerTabChanged: {
        if (timerViewLoader.item && timerViewLoader.item.currentTab !== root.selectedTimerTab)
            timerViewLoader.item.currentTab = root.selectedTimerTab
    }
    onPopupHoveredChanged: {
        if (root.popupHovered && root.entryBridgeHeld) {
            entryBridgeTimer.stop()
            root.entryBridgeHeld = false
        }
    }

    onPresentationActiveChanged: {
        if (presentationActive) {
            Qt.callLater(() => {
                if (root && root._live && root.presentationActive
                        && !root.editorFocused && !root.todoDialogOpen
                        && !root._restoringTodoDialog) {
                    root.entryBridgeHeld = true
                    entryBridgeTimer.restart()
                }
            })
            return
        }

        const hadEditor = root.editorFocused
        const hadPinned = root.popupPinned
        const hadTodo = root.todoDialogOpen || root._restoringTodoDialog
        const hadTodoDraft = root.todoDialogOpen && todoViewLoader.item
                && typeof todoViewLoader.item.captureAddDialogDraft === "function"
            ? todoViewLoader.item.captureAddDialogDraft()
            : root._suspendedTodoDraft
        if (!root._suspendingForBlock && (hadEditor || hadPinned || hadTodo)) {
            if (root.externallyBlocked) {
                root._suspendedByBlock = true
                root._restoreEditorOnUnblock = root._restoreEditorOnUnblock || hadEditor
                root._restorePinnedOnUnblock = root._restorePinnedOnUnblock || hadPinned
                root._restoreTodoDialogOnUnblock = root._restoreTodoDialogOnUnblock || hadTodo
                if (hadTodo)
                    root._suspendedTodoDraft = hadTodoDraft
            } else {
                const prev = root._pendingBlockCapture ?? ({})
                root._pendingBlockCapture = {
                    editor: Boolean(prev.editor) || hadEditor,
                    pinned: Boolean(prev.pinned) || hadPinned,
                    todo: Boolean(prev.todo) || hadTodo,
                    todoDraft: hadTodo ? hadTodoDraft : (prev.todoDraft ?? null)
                }
                const captureGen = ++root._pendingBlockCaptureGen
                Qt.callLater(() => {
                    if (root && root._live && captureGen === root._pendingBlockCaptureGen
                            && !root.externallyBlocked)
                        root._pendingBlockCapture = null
                })
            }
        }
        entryBridgeTimer.stop()
        notesTrayHideTimer.stop()
        timersTrayHideTimer.stop()
        root.notesTrayOpen = false
        root.timersTrayOpen = false
        root.entryBridgeHeld = false
        root.escapeArmed = false
        root._refocusEditorWhenReady = false
        root._restoringTodoDialog = false
        if (notesViewLoader.item) {
            notesViewLoader.item.flushPendingSave()
            notesViewLoader.item.releaseEditorFocus()
        }
        root.editorFocused = false
        root.todoDialogOpen = false
    }

    Component.onDestruction: {
        if (notesViewLoader.item)
            notesViewLoader.item.flushPendingSave()
    }

    // Give the pointer enough time to cross a bottom/left Bar owner before the
    // shared popup hover hand-off takes over. This is only an entry bridge; once
    // the body is reached, StyledPopup's normal full-body hover contract owns it.
    property QtObject _entryBridgeTimer: Timer {
        id: entryBridgeTimer
        interval: Math.max(260, Math.min(700,
            Math.round(root.cornerAttachmentThickness * 6)))
        repeat: false
        onTriggered: root.entryBridgeHeld = false
    }

    property QtObject _notesTrayHideTimer: Timer {
        id: notesTrayHideTimer
        interval: 220
        repeat: false
        onTriggered: root.notesTrayOpen = false
    }

    property QtObject _timersTrayHideTimer: Timer {
        id: timersTrayHideTimer
        interval: 220
        repeat: false
        onTriggered: root.timersTrayOpen = false
    }

    Item {
        id: contentRoot

        // AbyssPerimeter.ensureEscapeFocus() invokes focusPrimarySurface() on
        // the presented embedded item. Route active editing/To-do sessions
        // straight to their text inputs so ensureEscapeFocus() never steals
        // focus onto contentRoot and triggers editorDeactivated().
        function focusPrimarySurface(): void {
            if (root.editorFocused && notesViewLoader.item) {
                root._refocusEditorWhenReady = false
                notesViewLoader.item.focusEditor()
                return
            }
            if (root.todoDialogOpen && todoViewLoader.item
                    && typeof todoViewLoader.item.focusAddDialogInput === "function") {
                todoViewLoader.item.focusAddDialogInput()
                return
            }
            contentRoot.forceActiveFocus()
        }

        onParentChanged: {
            if (parent && root._refocusEditorWhenReady)
                Qt.callLater(root._applyPendingEditorFocus)
            if (parent && root._restoringTodoDialog)
                Qt.callLater(root._applyPendingTodoRestore)
        }
        Window.onWindowChanged: {
            if (Window.window && root._refocusEditorWhenReady)
                Qt.callLater(root._applyPendingEditorFocus)
            if (Window.window && root._restoringTodoDialog)
                Qt.callLater(root._applyPendingTodoRestore)
        }

        // Keep the release shortcut inside the reparented popup content so
        // Qt.WindowShortcut resolves against the actual layer-shell window.
        Shortcut {
            sequences: [StandardKey.Cancel]
            context: Qt.WindowShortcut
            enabled: root.presentationActive
                && !Boolean(root._liquidController?.activeDialog)
                && (!root._liquidController
                    || root.editorFocused
                    || root.escapeArmed
                    || ((root._liquidController.popupFocusOwner === null
                            || root._liquidController.popupFocusOwner === root)
                        && !root._liquidController.activePopups.some(p => p && p !== root && Boolean(p.keyboardFocus))))
            onActivated: {
                if (root.editorFocused) {
                    root.escapeArmed = true
                    root.leaveEditorMode()
                } else {
                    root.escapeArmed = false
                    root.retractPresentation()
                }
            }
        }

        // Settings describe the visible popup body, not just its inner
        // content. Subtract StyledPopup's canonical padding so the configured
        // width/height remain literal before output clamping.
        implicitWidth: Math.max(1,
            root.requestedPopupWidth - root._contentPadding * 2)
        implicitHeight: Math.max(1,
            root.requestedPopupHeight - root._contentPadding * 2)
        width: parent ? parent.width : implicitWidth
        height: parent ? parent.height : implicitHeight

        function _isEditableTextInput(item): bool {
            if (!item || item.readOnly === true)
                return false
            return item.cursorPosition !== undefined && typeof item.select === "function"
        }

        Keys.onPressed: event => {
            if (!root.presentationActive || root.editorFocused || root.todoDialogOpen
                    || Boolean(root._liquidController?.activeDialog)) {
                event.accepted = false
                return
            }
            const modMask = event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)
            if (modMask === Qt.AltModifier) {
                if (event.key === Qt.Key_H) {
                    root.selectedMainTab = 0
                    event.accepted = true
                    return
                }
                if (event.key === Qt.Key_L) {
                    root.selectedMainTab = 1
                    event.accepted = true
                    return
                }
            }
            if (modMask === 0 && !contentRoot._isEditableTextInput(contentRoot.Window?.activeFocusItem)) {
                if (event.key === Qt.Key_H) {
                    root.selectedMainTab = 0
                    event.accepted = true
                    return
                }
                if (event.key === Qt.Key_L) {
                    root.selectedMainTab = 1
                    event.accepted = true
                    return
                }
                if (event.key === Qt.Key_J || event.key === Qt.Key_K) {
                    const target = root.selectedMainTab === 0
                        ? (root.selectedNotesTab === 0 ? notesViewLoader.item : todoViewLoader.item)
                        : timerViewLoader.item
                    if (target && target.contentY !== undefined && target.contentHeight !== undefined && target.height !== undefined) {
                        const maxY = Math.max(0, Number(target.contentHeight) - Number(target.height))
                        target.contentY = Math.max(0, Math.min(maxY, Number(target.contentY) + (event.key === Qt.Key_J ? 120 : -120)))
                        event.accepted = true
                        return
                    }
                }
            }
            event.accepted = false
        }

        ColumnLayout {
            anchors.fill: parent
            spacing: contentRoot.height >= 420 ? 8 : 6

            Item {
                id: tabDock
                Layout.fillWidth: true
                // Expanding the dock changes the layout allocation itself, so
                // Quick Notes/To-do & Timers sub-tab trays take space from
                // the body rather than covering content.
                implicitHeight: mainTabs.height
                    + 32 * root.notesTrayReveal
                    + 32 * root.timersTrayReveal
                z: 20
                clip: false

                // One continuous hover owner covers the large tab, the visual
                // gap and the revealed tray. This avoids the old hand-off
                // flicker between two independent HoverHandlers.
                HoverHandler {
                    id: tabDockHover
                    acceptedDevices:
                        PointerDevice.Mouse | PointerDevice.TouchPad
                    onHoveredChanged: {
                        if (hovered) {
                            if (root.selectedMainTab === 0)
                                root.holdNotesTray()
                            else
                                root.holdTimersTray()
                        } else {
                            root.releaseNotesTray()
                            root.releaseTimersTray()
                        }
                    }
                }

                PillTabBar {
                    id: mainTabs
                    objectName: "quickNotesMainTabs"
                    readonly property real _pinGap: popupPinButton.width + 8
                    readonly property real _asymmetricAvail:
                        Math.max(0, contentRoot.width - _pinGap)
                    readonly property real _preferredWidth: Math.min(
                        360, Math.max(212, Math.round(contentRoot.width * 0.68)))
                    anchors.top: parent.top
                    width: Math.min(_preferredWidth, _asymmetricAvail)
                    x: Math.max(0, Math.min(
                        Math.round((contentRoot.width - width) / 2),
                        Math.floor(contentRoot.width - _pinGap - width)))
                    pillHeight: 30
                    currentIndex: root.selectedMainTab
                    tabs: [
                        { icon: "note_stack", label: Translation.tr("Notes & To-do") },
                        { icon: "timer", label: Translation.tr("Timers") }
                    ]
                    onTabSelected: index => root.selectedMainTab = index
                }

                IconToolbarButton {
                    id: popupPinButton
                    objectName: "quickNotesPopupPin"
                    width: 32
                    height: 32
                    anchors.right: parent.right
                    anchors.verticalCenter: mainTabs.verticalCenter
                    text: "push_pin"
                    toggled: root.popupPinned
                    onClicked: root.popupPinned = !root.popupPinned

                    StyledToolTip {
                        text: root.popupPinned
                            ? Translation.tr("Unpin Quick Notes popup")
                            : Translation.tr("Pin Quick Notes popup")
                    }
                }

                Item {
                    id: notesTraySlot
                    objectName: "quickNotesTraySlot"
                    anchors.top: mainTabs.bottom
                    anchors.horizontalCenter: mainTabs.horizontalCenter
                    width: Math.min(mainTabs.width, Math.max(
                        Math.min(140, mainTabs.width),
                        Math.round(mainTabs.width * 0.90)))
                    // 32px = 4px visual separation + 28px pill. The entire
                    // extent collapses continuously so the editor receives
                    // space back without a final discrete jump.
                    height: 32 * root.notesTrayReveal
                    clip: true

                    PillTabBar {
                        id: notesTray
                        anchors {
                            left: parent.left
                            right: parent.right
                            bottom: parent.bottom
                        }
                        pillHeight: 28
                        currentIndex: root.selectedNotesTab
                        opacity: root.notesTrayReveal
                        tabs: [
                            { icon: "edit_note", label: Translation.tr("Quick Notes") },
                            { icon: "checklist", label: Translation.tr("To-do") }
                        ]
                        onTabSelected: index => root.selectedNotesTab = index

                    }
                }

                Item {
                    id: timersTraySlot
                    objectName: "quickTimersTraySlot"
                    readonly property real _availableWidth: Math.max(0, contentRoot.width)
                    readonly property real _targetWidth: Math.max(
                        312, Math.min(440, Math.round(contentRoot.width * 0.78)))
                    anchors.top: mainTabs.bottom
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: Math.min(_availableWidth, Math.max(
                        Math.min(210, _availableWidth), _targetWidth))
                    height: 32 * root.timersTrayReveal
                    clip: true

                    PillTabBar {
                        id: timersTray
                        objectName: "timerModeTabBar"
                        anchors {
                            left: parent.left
                            right: parent.right
                            bottom: parent.bottom
                        }
                        pillHeight: 28
                        currentIndex: root.selectedTimerTab
                        opacity: root.timersTrayReveal
                        tabs: [
                            { icon: "search_activity", label: Translation.tr("Pomodoro") },
                            { icon: "hourglass_empty", label: Translation.tr("Timer") },
                            { icon: "timer", label: Translation.tr("Stopwatch") }
                        ]
                        onTabSelected: index => root.selectTimerTab(index)

                        WheelHandler {
                            acceptedDevices:
                                PointerDevice.Mouse | PointerDevice.TouchPad
                            onWheel: event => {
                                const step = event.angleDelta.y < 0 ? 1 : -1
                                root.selectTimerTab(Math.max(0, Math.min(2, root.selectedTimerTab + step)))
                            }
                        }
                    }
                }
            }

            Item {
                Layout.fillWidth: true
                Layout.fillHeight: true

                Loader {
                    id: notesViewLoader
                    anchors.fill: parent
                    active: root.presentationActive && root.selectedMainTab === 0
                        && root.selectedNotesTab === 0
                    onLoaded: Qt.callLater(root._applyPendingEditorFocus)
                    sourceComponent: QuickNotesView {
                        margin: 0
                        surfaceLocalTabSelection: true
                        showHeader: false
                        showZettelkastenActions: false
                        verticalDotNavigation: true
                        autoMarkdownReading: true
                        externalEscapeHandling: true
                        preserveEditingWhileSuspended: root._placementEvicted || root._suspendingForBlock
                        onEditorActivated: root.enterEditorMode()
                        onEditorDeactivated: root.editorFocused = false
                    }
                }

                Loader {
                    id: todoViewLoader
                    anchors.fill: parent
                    active: root.presentationActive && root.selectedMainTab === 0
                        && root.selectedNotesTab === 1
                    onItemChanged: Qt.callLater(root._syncTodoDialogOpen)
                    onLoaded: Qt.callLater(root._applyPendingTodoRestore)
                    sourceComponent: DashTodo {
                        color: "transparent"
                        onShowAddDialogChanged: root._syncTodoDialogOpen()
                        Component.onDestruction: {
                            if (!root || !root._live || root._suspendingForBlock || !showAddDialog)
                                return
                            if (!root.presentationActive)
                                root._capturePendingTodoBeforeBlock(captureAddDialogDraft())
                        }
                    }
                }

                Loader {
                    id: timerViewLoader
                    anchors.fill: parent
                    // Do not construct Pomodoro/Countdown/Stopwatch on a Notes hover.
                    // Timer state is service-owned, so the UI can stay cold until selected.
                    active: root.presentationActive
                        && root.selectedMainTab === 1
                    visible: root.selectedMainTab === 1
                    onLoaded: {
                        if (timerViewLoader.item)
                            timerViewLoader.item.currentTab = root.selectedTimerTab
                    }
                    sourceComponent: PomodoroWidget {
                        objectName: "quickNotesPomodoroWidget"
                        compactMode: true
                        showPinButton: false
                        showTabBar: false
                        onCurrentTabChanged: {
                            if (root.selectedTimerTab !== currentTab)
                                root.selectedTimerTab = currentTab
                        }
                    }
                }
            }
        }
    }
}
