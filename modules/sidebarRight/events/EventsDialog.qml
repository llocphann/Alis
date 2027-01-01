pragma ComponentBehavior: Bound
import qs
import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "EventDateSelection.js" as DateSelection
import "../../../services/EventRepeatPolicy.js" as RepeatPolicy
import "../../common/functions/MarkdownUtils.js" as MarkdownUtils
import Quickshell

WindowDialog {
    id: root
    property var screen: root.QsWindow.window?.screen
    readonly property bool _liquidDialogMode: (root.liquidHosted || root.liquidRetaining)
        && !root.plannerPresentation && !root.embeddedPresentation
    readonly property real _liquidViewportHeight: Number(root.liquidOwner?.outputHeight || root.screen?.height || 1080)
    backgroundHeight: root._liquidDialogMode
        ? Math.max(420, Math.min(560, Math.round(root._liquidViewportHeight * 0.68)))
        : 600
    property bool hideEmbeddedScrollBar: false
    property bool hideHeaderTitle: false
    // The roomy Dashboard Weekly Planner uses the same embedded dialog
    // lifecycle as Calendar, but owns an intentionally expanded form layout.
    property bool plannerPresentation: false
    // Only the Dashboard Weekly Planner uses paged editing.
    // Other owners retain their original one-page modal/compact form.
    property int plannerPage: 0
    function changePlannerPage(nextPage): void {
        if (!root.plannerPresentation) return
        const next=Math.max(0,Math.min(1,Math.trunc(nextPage)))
        if (root.plannerPage===next) return
        root.plannerPage=next
        editorFlickable.contentY=0
    }
    property date plannerViewMonth: new Date()
    property int plannerCalendarRevision: 0
    readonly property var plannerCalendarCells: {
        if (!root.plannerPresentation) return []
        root.plannerCalendarRevision
        const year=root.plannerViewMonth.getFullYear()
        const month=root.plannerViewMonth.getMonth()
        const first=new Date(year,month,1)
        const offset=(first.getDay()+6)%7
        const start=new Date(year,month,1-offset)
        const cells=[]
        for (let i=0;i<42;i++) {
            const date=new Date(start)
            date.setDate(start.getDate()+i)
            const local=Events.getAllEventOccurrencesForDate(date)
            const external=CalendarSync.getEventsForDate(date) || []
            cells.push({date:date,day:date.getDate(),
                currentMonth:date.getMonth()===month && date.getFullYear()===year,
                today:date.toDateString()===DateTime.todayDate.toDateString(),
                eventCount:local.length+external.length,
                eventColors:local.map(()=>Appearance.colors.colPrimary)
                    .concat(external.map(e=>e.sourceColor || Appearance.colors.colPrimary))})
        }
        return cells
    }
    property var plannerSelectedDateKeys: []
    property string plannerSelectionAnchor: ""
    property bool _plannerPickingDate: false
    readonly property int plannerSelectedCount: plannerSelectedDateKeys.length
    property var plannerScheduleSlots: []
    property bool _syncingSlots: false
    readonly property int plannerSlotCount: plannerScheduleSlots.length
    // Enable a repeat interval if the picked days fit ONE calendar cycle:
    // daily = one day, weekly = one Monday–Sunday week, monthly = one month,
    // yearly = one calendar year. Disabled choices never clear selected days.
    readonly property bool plannerRepeatConflict: plannerPresentation
        && plannerSelectedCount > 1
    function _normDateKeys(keys) {
        return DateSelection.normalized(Array.isArray(keys) ? keys : [])
    }
    function _syncSlotsWithDateKeys(keys): void {
        if (!root.plannerPresentation) return
        const cleanKeys = root._normDateKeys(keys)
        if (!cleanKeys.length) {
            root.plannerScheduleSlots = []
            return
        }
        const existing = Array.isArray(root.plannerScheduleSlots) ? root.plannerScheduleSlots : []
        const kept = []
        const covered = new Set()
        for (let i = 0; i < existing.length; i++) {
            const slot = existing[i]
            if (slot && cleanKeys.includes(slot.dateKey)) {
                kept.push(Object.assign({}, slot))
                covered.add(slot.dateKey)
            }
        }
        const st = DateSelection.normalizeTime(root.eventTime, "12:00")
        const et = DateSelection.normalizeTime(root.eventEndTime, "13:00")
        for (let j = 0; j < cleanKeys.length; j++) {
            const dk = cleanKeys[j]
            if (!covered.has(dk)) {
                kept.push({ dateKey: dk, startTime: st, endTime: et, customTime: false })
            }
        }
        kept.sort((a, b) => a.dateKey.localeCompare(b.dateKey)
            || a.startTime.localeCompare(b.startTime)
            || a.endTime.localeCompare(b.endTime))
        root.plannerScheduleSlots = kept
    }
    function _pushSlotDateKeys(nextSlots, preserveOrder): void {
        const clean = preserveOrder
            ? nextSlots.slice()
            : nextSlots.slice().sort((a, b) => a.dateKey.localeCompare(b.dateKey)
                || a.startTime.localeCompare(b.startTime)
                || a.endTime.localeCompare(b.endTime))
        const keys = DateSelection.normalized(clean.map(s => s.dateKey))
        root._plannerPickingDate = true
        root._syncingSlots = true
        root.plannerScheduleSlots = clean
        root.plannerSelectedDateKeys = keys
        if (keys.length > 0 && !keys.includes(DateSelection.key(root.eventDate))) {
            const firstDt = DateSelection.localDate(keys[0])
            if (firstDt) root.eventDate = firstDt
        }
        if (clean.length > 0) {
            root.eventTime = clean[0].startTime
            root.eventEndTime = clean[0].endTime
        }
        root._syncingSlots = false
        root._plannerPickingDate = false
    }
    function _shiftClock(hhmm, deltaMinutes): string {
        const clean = DateSelection.normalizeTime(hhmm, "12:00")
        const parts = clean.split(":").map(Number)
        const total = ((parts[0] * 60 + parts[1] + deltaMinutes) % 1440 + 1440) % 1440
        return String(Math.floor(total / 60)).padStart(2, "0") + ":" + String(total % 60).padStart(2, "0")
    }
    function _adjustClockPart(hhmm, isHour, deltaSteps): string {
        const clean = DateSelection.normalizeTime(hhmm, "12:00")
        const parts = clean.split(":").map(Number)
        let h = parts[0] || 0
        let m = parts[1] || 0
        if (isHour)
            h = ((h + deltaSteps) % 24 + 24) % 24
        else
            m = ((m + deltaSteps * 5) % 60 + 60) % 60
        return String(h).padStart(2, "0") + ":" + String(m).padStart(2, "0")
    }
    function addPlannerScheduleSlot(): bool {
        if (!root.plannerPresentation) return false
        const current = Array.isArray(root.plannerScheduleSlots) ? root.plannerScheduleSlots.slice() : []
        if (current.length >= 512) {
            root.editorWarning = Translation.tr("Select at most 512 schedules.")
            return false
        }
        if (!current.length) {
            const fallbackKey = DateSelection.key(root.eventDate) || DateSelection.key(new Date())
            const st = DateSelection.normalizeTime(root.eventTime, "12:00")
            const et = DateSelection.normalizeTime(root.eventEndTime, "13:00")
            current.push({ dateKey: fallbackKey, startTime: st, endTime: et, customTime: false })
        }
        const anchorSlot = current[current.length - 1]
        let candidateKey = anchorSlot.dateKey
        const baseDt = DateSelection.localDate(anchorSlot.dateKey) || new Date(root.eventDate)
        const nextDayDt = new Date(baseDt.getFullYear(), baseDt.getMonth(), baseDt.getDate() + 1, 12, 0, 0, 0)
        const nextDayKey = DateSelection.key(nextDayDt)
        let candidateStart = DateSelection.normalizeTime(anchorSlot.startTime, "12:00")
        let candidateEnd = DateSelection.normalizeTime(anchorSlot.endTime, "13:00")

        const candidateKeysNext = DateSelection.normalized(current.map(s => s.dateKey).concat([nextDayKey]))
        if (RepeatPolicy.allowed(candidateKeysNext, root.recurrence)) {
            candidateKey = nextDayKey
        } else {
            // If adding another calendar day conflicts with active recurrence (e.g. Daily),
            // add another distinct time slot on the current day instead.
            for (let step = 1; step <= 24; step++) {
                const shiftedStart = root._shiftClock(candidateStart, step * 60)
                const shiftedEnd = root._shiftClock(candidateEnd, step * 60)
                const clash = current.some(s => s.dateKey === candidateKey && s.startTime === shiftedStart && s.endTime === shiftedEnd)
                if (!clash) {
                    candidateStart = shiftedStart
                    candidateEnd = shiftedEnd
                    break
                }
            }
        }
        const nextSlots = current.concat([{
            dateKey: candidateKey,
            startTime: candidateStart,
            endTime: candidateEnd,
            customTime: true
        }])
        const checkRanges = DateSelection.slotRanges(nextSlots, root.allDay)
        if (!checkRanges || !RepeatPolicy.templateAllowed(checkRanges, root.recurrence)) {
            root.editorWarning = Translation.tr("Schedule conflicts with the selected Repeat interval or duplicates another slot.")
            return false
        }
        root.editorWarning = ""
        root._pushSlotDateKeys(nextSlots)
        return true
    }
    function updatePlannerSlot(slotIndex, patch): bool {
        if (!root.plannerPresentation) return false
        const current = Array.isArray(root.plannerScheduleSlots) ? root.plannerScheduleSlots.slice() : []
        if (slotIndex < 0 || slotIndex >= current.length) return false
        const prev = current[slotIndex]
        const next = {
            dateKey: patch?.dateKey !== undefined ? String(patch.dateKey) : prev.dateKey,
            startTime: patch?.startTime !== undefined ? DateSelection.normalizeTime(patch.startTime, "") : prev.startTime,
            endTime: patch?.endTime !== undefined ? DateSelection.normalizeTime(patch.endTime, "") : prev.endTime,
            customTime: patch?.customTime !== undefined ? patch.customTime === true : prev.customTime
        }
        if (!DateSelection.localDate(next.dateKey) || (!root.allDay && (!next.startTime || !next.endTime))) {
            root.editorWarning = Translation.tr("Enter valid HH:mm start and end times.")
            return false
        }
        current[slotIndex] = next
        const checkRanges = DateSelection.slotRanges(current, root.allDay)
        if (!checkRanges || !RepeatPolicy.templateAllowed(checkRanges, root.recurrence)) {
            root.editorWarning = Translation.tr("This schedule duplicates an existing slot or conflicts with Repeat.")
            return false
        }
        root.editorWarning = ""
        root._pushSlotDateKeys(current, true)
        return true
    }
    function stepPlannerSlotDate(slotIndex, deltaDays): bool {
        const current = Array.isArray(root.plannerScheduleSlots) ? root.plannerScheduleSlots : []
        if (slotIndex < 0 || slotIndex >= current.length) return false
        const base = DateSelection.localDate(current[slotIndex].dateKey)
        if (!base) return false
        const moved = new Date(base.getFullYear(), base.getMonth(), base.getDate() + deltaDays, 12, 0, 0, 0)
        return root.updatePlannerSlot(slotIndex, { dateKey: DateSelection.key(moved) })
    }
    function removePlannerSlot(slotIndex): void {
        const current = Array.isArray(root.plannerScheduleSlots) ? root.plannerScheduleSlots.slice() : []
        if (current.length <= 1 || slotIndex < 0 || slotIndex >= current.length) return
        current.splice(slotIndex, 1)
        root.editorWarning = ""
        root._pushSlotDateKeys(current)
    }
    function canSelectRepeat(value): bool {
        return !root.plannerPresentation
            || RepeatPolicy.allowed(root.plannerSelectedDateKeys,value)
    }
    function setRepeatOption(value): void {
        if (!root.canSelectRepeat(value)) return
        root.recurrence = value
    }
    function resetPlannerDateSelection(): void {
        const selected=DateSelection.key(root.eventDate)
        root.plannerSelectedDateKeys=selected ? [selected] : []
        root.plannerSelectionAnchor=selected
        if (root.plannerPresentation) {
            const st = DateSelection.normalizeTime(root.eventTime, "12:00")
            const et = DateSelection.normalizeTime(root.eventEndTime, "13:00")
            root.plannerScheduleSlots = selected
                ? [{ dateKey: selected, startTime: st, endTime: et, customTime: false }]
                : []
        } else {
            root.plannerScheduleSlots = []
        }
    }
    function choosePlannerDay(date,modifiers): void {
        if (!(date instanceof Date) || isNaN(date.getTime())) return
        // In Planner, editing an Event ID edits its complete date group.
        const multi=root.plannerPresentation
        const ctrl=multi && !!(modifiers & Qt.ControlModifier)
        const shift=multi && !!(modifiers & Qt.ShiftModifier)
        const chosen=DateSelection.choose(root.plannerSelectedDateKeys,
            root.plannerSelectionAnchor,DateSelection.key(root.eventDate),
            date,ctrl,shift)
        if (!chosen) {
            root.editorWarning=Translation.tr("Select at most 512 days.")
            return
        }
        // Keep an already chosen cadence when adding dates within the same
        // cycle. Reject only the conflicting gesture, without altering draft.
        if (multi && !RepeatPolicy.allowed(chosen.keys,root.recurrence)) {
            root.editorWarning=Translation.tr("These dates conflict with the selected Repeat interval.")
            return
        }
        root._plannerPickingDate=true
        root.plannerSelectedDateKeys=chosen.keys
        root.plannerSelectionAnchor=chosen.anchor
        if (multi) {
            if (!ctrl && !shift) {
                const dk = chosen.keys[0]
                const st = DateSelection.normalizeTime(root.eventTime, "12:00")
                const et = DateSelection.normalizeTime(root.eventEndTime, "13:00")
                root.plannerScheduleSlots = dk ? [{ dateKey: dk, startTime: st, endTime: et, customTime: false }] : []
            } else {
                root._syncSlotsWithDateKeys(chosen.keys)
            }
        }
        root.eventDate=DateSelection.localDate(chosen.primary)
        root._plannerPickingDate=false
        root.editorWarning=""
    }
    onEventDateChanged: {
        if (plannerPresentation && !isNaN(eventDate.getTime()))
            plannerViewMonth=new Date(eventDate.getFullYear(),eventDate.getMonth(),1)
        if (!root._plannerPickingDate) root.resetPlannerDateSelection()
    }
    onPlannerPresentationChanged: {
        if (root.plannerPresentation && (!Array.isArray(root.plannerScheduleSlots) || !root.plannerScheduleSlots.length))
            root.resetPlannerDateSelection()
    }
    Component.onCompleted: {
        if (root.plannerPresentation && (!Array.isArray(root.plannerScheduleSlots) || !root.plannerScheduleSlots.length))
            root.resetPlannerDateSelection()
    }
    onRecurrenceChanged: {
        // Programmatic assignments must follow exactly the UI eligibility
        // rules. Preserve the complete multi-date selection if invalid.
        if (!root.canSelectRepeat(root.recurrence))
            root.recurrence="none"
        if (root.recurrence === "none") {
            root.repeatHasDeadline = false
            root.repeatUntilIso = ""
            root.repeatDeadlineCalendarOpen = false
        }
    }
    Connections {
        target: Events
        function onEventAdded(event) {root.plannerCalendarRevision++}
        function onEventUpdated(event) {root.plannerCalendarRevision++}
        function onEventRemoved(id) {root.plannerCalendarRevision++}
    }
    Connections {
        target: CalendarSync
        function onEventsUpdated() {root.plannerCalendarRevision++}
    }
    readonly property bool compactEditor: embeddedPresentation && !plannerPresentation
    contentSpacing: root.plannerPresentation ? 12
        : (root.compactEditor ? 4 : 16)
    embeddedBackgroundColor: root._liquidDialogMode
        ? "transparent"
        : Appearance.angelEverywhere
            ? Appearance.angel.colGlassPopup
            : Appearance.alisEverywhere ? Appearance.alis.colLayer1
            : Appearance.auroraEverywhere ? Appearance.aurora.colDialogSurface
            : Appearance.colors.colSurfaceContainerHigh

    component EventSectionHeader: WindowDialogSectionHeader {
        color: Appearance.colors.colOnSurfaceVariant
        font.pixelSize: root.embeddedPresentation
            ? Appearance.font.pixelSize.small
            : Appearance.font.pixelSize.large
        font.weight: Font.Medium
    }

    component PlannerOptionCardHeader: RowLayout {
        id: optHdr
        property string iconName: "tune"
        property string titleText: ""
        property string badgeText: ""
        property bool badgeActive: false
        property bool badgeAlert: false
        readonly property color badgeBg: optHdr.badgeAlert
            ? Appearance.colors.colErrorContainer
            : (optHdr.badgeActive
                ? Appearance.colors.colPrimaryContainer
                : Appearance.colors.colLayer1)
        readonly property color badgeFg: optHdr.badgeAlert
            ? ColorUtils.ensureReadable(Appearance.colors.colOnErrorContainer, Appearance.colors.colErrorContainer, 4.5)
            : (optHdr.badgeActive
                ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 4.5)
                : Appearance.colors.colSubtext)

        width: parent ? parent.width : 0
        spacing: 8

        Rectangle {
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: 26
            implicitHeight: 26
            radius: 8
            color: optHdr.badgeAlert
                ? Qt.alpha(Appearance.colors.colError, 0.16)
                : Qt.alpha(Appearance.colors.colPrimary, 0.14)

            MaterialSymbol {
                anchors.centerIn: parent
                text: optHdr.iconName
                iconSize: 15
                color: optHdr.badgeAlert ? Appearance.colors.colError : Appearance.colors.colPrimary
            }
        }

        StyledText {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.alignment: Qt.AlignVCenter
            text: optHdr.titleText
            font.pixelSize: Appearance.font.pixelSize.small
            font.weight: Font.DemiBold
            color: Appearance.colors.colOnSurface
            elide: Text.ElideRight
        }

        Rectangle {
            visible: optHdr.badgeText.length > 0
            Layout.alignment: Qt.AlignVCenter
            implicitWidth: Math.min(132, badgeLabel.implicitWidth + 14)
            implicitHeight: 22
            radius: 11
            color: optHdr.badgeBg

            StyledText {
                id: badgeLabel
                anchors.centerIn: parent
                width: Math.min(implicitWidth, parent.width - 10)
                horizontalAlignment: Text.AlignHCenter
                elide: Text.ElideRight
                text: optHdr.badgeText
                font.pixelSize: Math.max(10, Appearance.font.pixelSize.smallest)
                font.weight: (optHdr.badgeActive || optHdr.badgeAlert) ? Font.DemiBold : Font.Medium
                color: optHdr.badgeFg
            }
        }
    }

    component EventTextField: MaterialTextField {
        enabled: root.show || root.liquidRetaining
        // Material's floating-label padding leaves too little room in the
        // compact editor. Keep a single line and size it for the actual font.
        implicitHeight: Math.max(root.compactEditor ? 40 : 52,
            Math.ceil(contentHeight + topPadding + bottomPadding))
        wrapMode: root.compactEditor ? TextInput.NoWrap : TextInput.Wrap
        Binding on topPadding {
            when: root.embeddedPresentation
            value: 8
            restoreMode: Binding.RestoreBindingOrValue
        }
    }

    // Popup-only icon control. Standalone/full EventsDialog keeps its existing
    // labelled controls; this is rendered only by embeddedPresentation.
    component CompactEventOptionButton: Button {
        id: compactButton
        property string symbol: ""
        property string tooltipText: ""
        property bool selectedState: false

        implicitWidth: root.compactEditor ? 30 : 36
        implicitHeight: root.compactEditor ? 30 : 36
        padding: 0
        hoverEnabled: true
        focusPolicy: Qt.StrongFocus
        opacity: compactButton.enabled ? 1 : 0.35
        Accessible.name: tooltipText

        background: Rectangle {
            radius: Appearance.rounding.small
            color: compactButton.selectedState
                ? Appearance.colors.colPrimaryContainer
                : compactButton.hovered || compactButton.activeFocus
                    ? Appearance.colors.colLayer2Hover
                    : Appearance.colors.colLayer2
            border.width: compactButton.activeFocus ? 1 : 0
            border.color: Appearance.colors.colPrimary

            Behavior on color {
                ColorAnimation {
                    duration: Appearance.animation.elementMoveFast.duration
                    easing.type: Appearance.animation.elementMoveFast.type
                    easing.bezierCurve:
                        Appearance.animation.elementMoveFast.bezierCurve
                }
            }
        }

        contentItem: Item {
            MaterialSymbol {
                anchors.centerIn: parent
                text: compactButton.symbol
                iconSize: root.compactEditor ? 15 : 18
                color: compactButton.selectedState
                    ? Appearance.colors.colOnPrimaryContainer
                    : Appearance.colors.colOnSurfaceVariant
            }
        }

        StyledToolTip {
            visible: compactButton.hovered
                && compactButton.tooltipText.length > 0
            text: compactButton.tooltipText
            delay: 350
            position: "top"
        }
    }

    component PlannerSlotTimePill: Rectangle {
        id: pill
        property string timeValue: "12:00"
        property string inputObjectName: ""
        property bool isEndField: false
        property int slotIndex: 0
        readonly property string normalizedValue: DateSelection.normalizeTime(pill.timeValue, pill.isEndField ? "13:00" : "12:00")
        readonly property string hourText: pill.normalizedValue.split(":")[0] || "12"
        readonly property string minuteText: pill.normalizedValue.split(":")[1] || "00"
        readonly property bool hovered: wheelArea.containsMouse
        readonly property bool hoverIsHour: wheelArea.containsMouse && wheelArea.mouseX < pill.width / 2
        readonly property bool hoverIsMinute: wheelArea.containsMouse && wheelArea.mouseX >= pill.width / 2

        visible: !root.allDay
        Layout.preferredWidth: 42
        Layout.preferredHeight: 22
        radius: 5
        color: timeInput.activeFocus
            ? Appearance.colors.colLayer2
            : (wheelArea.containsMouse ? Appearance.colors.colLayer2Hover : Appearance.colors.colLayer2)
        border.width: timeInput.activeFocus ? 1.5 : 1
        border.color: timeInput.activeFocus
            ? Appearance.colors.colPrimary
            : (wheelArea.containsMouse
                ? Qt.alpha(Appearance.colors.colPrimary, 0.45)
                : Qt.alpha(Appearance.colors.colOutline, 0.20))

        onTimeValueChanged: {
            if (!timeInput.activeFocus)
                timeInput.text = String(pill.timeValue || pill.normalizedValue)
        }

        function stepPart(isHour, deltaSteps): void {
            const cur = pill.normalizedValue
            for (let attempt = 1; attempt <= 4; attempt++) {
                const candidate = root._adjustClockPart(cur, isHour, deltaSteps * attempt)
                const patch = pill.isEndField
                    ? { endTime: candidate, customTime: true }
                    : { startTime: candidate, customTime: true }
                if (root.updatePlannerSlot(pill.slotIndex, patch)) {
                    timeInput.text = candidate
                    return
                }
            }
        }

        Row {
            anchors.centerIn: parent
            visible: !timeInput.activeFocus
            spacing: 0

            StyledText {
                text: pill.hourText
                color: pill.hoverIsHour ? Appearance.colors.colPrimary : Appearance.colors.colOnSurface
                font.family: Appearance.font.family.numbers
                font.variableAxes: Appearance.font.variableAxes.numbers
                font.pixelSize: 10
                font.weight: Font.Medium
            }
            StyledText {
                text: ":"
                color: Appearance.colors.colOnSurfaceVariant
                font.family: Appearance.font.family.numbers
                font.variableAxes: Appearance.font.variableAxes.numbers
                font.pixelSize: 10
                font.weight: Font.Medium
            }
            StyledText {
                text: pill.minuteText
                color: pill.hoverIsMinute ? Appearance.colors.colPrimary : Appearance.colors.colOnSurface
                font.family: Appearance.font.family.numbers
                font.variableAxes: Appearance.font.variableAxes.numbers
                font.pixelSize: 10
                font.weight: Font.Medium
            }
        }

        TextInput {
            id: timeInput
            objectName: pill.inputObjectName
            anchors.fill: parent
            opacity: timeInput.activeFocus ? 1 : 0
            horizontalAlignment: TextInput.AlignHCenter
            verticalAlignment: TextInput.AlignVCenter
            selectByMouse: true
            font.family: Appearance.font.family.numbers
            font.pixelSize: 10
            font.weight: Font.Medium
            color: Appearance.colors.colOnSurface
            selectionColor: Appearance.colors.colPrimaryContainer
            selectedTextColor: Appearance.colors.colOnPrimaryContainer
            text: String(pill.timeValue || pill.normalizedValue)
            function commitTyped(): void {
                const patch = pill.isEndField
                    ? { endTime: timeInput.text, customTime: true }
                    : { startTime: timeInput.text, customTime: true }
                if (!root.updatePlannerSlot(pill.slotIndex, patch))
                    timeInput.text = String(pill.timeValue || pill.normalizedValue)
            }
            onAccepted: commitTyped()
            onEditingFinished: commitTyped()
            Keys.onUpPressed: pill.stepPart(false, 3)
            Keys.onDownPressed: pill.stepPart(false, -3)
        }

        MouseArea {
            id: wheelArea
            z: 2
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.RightButton
            cursorShape: timeInput.activeFocus ? Qt.IBeamCursor : Qt.PointingHandCursor

            onClicked: mouse => {
                pill.stepPart(mouse.x < pill.width / 2, -1)
            }

            onWheel: wheel => {
                const dy = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.pixelDelta.y
                if (dy === 0) return
                const isHour = wheel.x < pill.width / 2
                pill.stepPart(isHour, dy > 0 ? 1 : -1)
                wheel.accepted = true
            }
        }

        StyledToolTip {
            visible: wheelArea.containsMouse && !timeInput.activeFocus
            text: Translation.tr("Scroll to adjust (Left=hours, Right=minutes) · Click to type")
            delay: 450
            position: "top"
        }
    }

    property var editingEvent: null
    property int editingOccurrenceIndex: 0
    property bool isEditing: editingEvent !== null
    signal eventSaved(var savedEvent)

    // Form state
    property string eventTitle: ""
    property string eventLocation: ""
    property string eventDescription: ""
    property bool descriptionEditMode: true
    property date eventDate: new Date()
    // eventTime remains the start-time compatibility property.
    property string eventTime: "12:00"
    property string eventEndTime: "13:00"
    property bool allDay: false
    property string eventCategory: "general"
    property string eventPriority: "normal"
    property int reminderMinutes: 15
    property string recurrence: "none"
    property bool repeatHasDeadline: false
    property string repeatUntilIso: ""
    property bool repeatDeadlineCalendarOpen: false
    readonly property string minRepeatDeadlineIso: {
        if (root.plannerPresentation && Array.isArray(root.plannerScheduleSlots) && root.plannerScheduleSlots.length > 0) {
            let earliest = ""
            for (let i = 0; i < root.plannerScheduleSlots.length; i++) {
                const dk = String(root.plannerScheduleSlots[i]?.dateKey || "").trim()
                if (/^\d{4}-\d{2}-\d{2}$/.test(dk) && (!earliest || dk < earliest))
                    earliest = dk
            }
            if (earliest.length > 0) return earliest
        }
        if (root.plannerPresentation && Array.isArray(root.plannerSelectedDateKeys) && root.plannerSelectedDateKeys.length > 0) {
            const sortedKeys = root._normDateKeys(root.plannerSelectedDateKeys)
            if (sortedKeys.length > 0) return sortedKeys[0]
        }
        return DateSelection.key(root.eventDate) || DateSelection.key(new Date())
    }
    function _normalizeRepeatUntilIso(raw): string {
        const clean = String(raw || "").trim()
        if (!clean.length) return ""
        if (/^\d{4}-\d{2}-\d{2}$/.test(clean))
            return DateSelection.localDate(clean) ? clean : ""
        const dt = new Date(clean)
        return Number.isFinite(dt.getTime()) ? DateSelection.key(dt) : ""
    }
    function _defaultRepeatDeadlineIso(): string {
        let anchorDk = ""
        if (root.plannerPresentation && Array.isArray(root.plannerScheduleSlots) && root.plannerScheduleSlots.length > 0) {
            for (let i = 0; i < root.plannerScheduleSlots.length; i++) {
                const dk = String(root.plannerScheduleSlots[i]?.dateKey || "").trim()
                if (/^\d{4}-\d{2}-\d{2}$/.test(dk) && dk > anchorDk)
                    anchorDk = dk
            }
        }
        if (!anchorDk.length && root.plannerPresentation && Array.isArray(root.plannerSelectedDateKeys) && root.plannerSelectedDateKeys.length > 0) {
            const sortedKeys = root._normDateKeys(root.plannerSelectedDateKeys)
            if (sortedKeys.length > 0) anchorDk = sortedKeys[sortedKeys.length - 1]
        }
        const baseDt = DateSelection.localDate(anchorDk)
            || (root.eventDate instanceof Date && !isNaN(root.eventDate.getTime())
                ? new Date(root.eventDate.getFullYear(), root.eventDate.getMonth(), root.eventDate.getDate(), 12, 0, 0, 0)
                : new Date())
        let y = baseDt.getFullYear(), m = baseDt.getMonth(), d = baseDt.getDate()
        if (root.recurrence === "daily") {
            const t = new Date(y, m, d + 7, 12, 0, 0, 0)
            y = t.getFullYear(); m = t.getMonth(); d = t.getDate()
        } else if (root.recurrence === "weekly") {
            const t = new Date(y, m, d + 28, 12, 0, 0, 0)
            y = t.getFullYear(); m = t.getMonth(); d = t.getDate()
        } else if (root.recurrence === "monthly") {
            const first = new Date(y, m + 3, 1, 12, 0, 0, 0)
            const lastDay = new Date(first.getFullYear(), first.getMonth() + 1, 0, 12, 0, 0, 0).getDate()
            const t = new Date(first.getFullYear(), first.getMonth(), Math.min(d, lastDay), 12, 0, 0, 0)
            y = t.getFullYear(); m = t.getMonth(); d = t.getDate()
        } else if (root.recurrence === "yearly") {
            const targetY = y + 1
            const lastDay = new Date(targetY, m + 1, 0, 12, 0, 0, 0).getDate()
            const t = new Date(targetY, m, Math.min(d, lastDay), 12, 0, 0, 0)
            y = t.getFullYear(); m = t.getMonth(); d = t.getDate()
        }
        const iso = String(y).padStart(4, "0") + "-" + String(m + 1).padStart(2, "0") + "-" + String(d).padStart(2, "0")
        const minIso = root.minRepeatDeadlineIso
        return (minIso.length > 0 && iso < minIso) ? minIso : iso
    }
    function setRepeatDeadlineMode(hasDeadline: bool): void {
        const nextFlag = hasDeadline === true && root.recurrence !== "none"
        root.repeatHasDeadline = nextFlag
        if (nextFlag) {
            const cur = root._normalizeRepeatUntilIso(root.repeatUntilIso)
            const minIso = root.minRepeatDeadlineIso
            if (!cur.length || (minIso.length > 0 && cur < minIso))
                root.repeatUntilIso = root._defaultRepeatDeadlineIso()
            else
                root.repeatUntilIso = cur
        } else {
            root.repeatDeadlineCalendarOpen = false
        }
        root.editorWarning = ""
    }
    function setRepeatUntilDate(dateOrIso): bool {
        let iso = ""
        if (dateOrIso instanceof Date) {
            iso = DateSelection.key(dateOrIso)
        } else {
            const raw = String(dateOrIso || "").trim()
            if (/^\d{4}-\d{2}-\d{2}$/.test(raw) && DateSelection.localDate(raw))
                iso = raw
        }
        if (!iso.length) {
            root.editorWarning = Translation.tr("Use YYYY-MM-DD format for repeat deadline.")
            return false
        }
        const minIso = root.minRepeatDeadlineIso
        if (minIso.length > 0 && iso < minIso) {
            root.editorWarning = Translation.tr("Repeat deadline must be on or after %1.").arg(minIso)
            return false
        }
        root.repeatHasDeadline = true
        root.repeatUntilIso = iso
        root.editorWarning = ""
        return true
    }
    function stepRepeatDeadline(deltaDays: int): bool {
        const step = Number.isFinite(Number(deltaDays)) ? Math.trunc(Number(deltaDays)) : 0
        if (step === 0) return false
        const cur = DateSelection.localDate(root.repeatUntilIso) || DateSelection.localDate(root.minRepeatDeadlineIso) || new Date()
        const moved = new Date(cur.getFullYear(), cur.getMonth(), cur.getDate() + step, 12, 0, 0, 0)
        const movedIso = DateSelection.key(moved)
        const minIso = root.minRepeatDeadlineIso
        if (minIso.length > 0 && movedIso < minIso) {
            if (root.repeatUntilIso === minIso) return false
            return root.setRepeatUntilDate(minIso)
        }
        return root.setRepeatUntilDate(movedIso)
    }
    property string compactOptionGroup: ""
    // Duplicate-title merge suggestion state (new events only)
    property string duplicateResolution: "ask" // "ask" | "merge" | "separate"
    property int duplicateTargetId: -1
    property bool duplicatePromptHighlighted: false
    readonly property string _normalizedTitleKey: String(eventTitle || "").trim().replace(/\s+/g, " ").toLocaleLowerCase()
    readonly property var duplicateTitleMatches: {
        const _rev = root.plannerCalendarRevision
        if (root.isEditing || !root._normalizedTitleKey.length) return []
        if (typeof Events?.findDuplicateTitleEvents !== "function") return []
        return Events.findDuplicateTitleEvents(root.eventTitle) || []
    }
    readonly property var selectedDuplicateTarget: {
        const matches = root.duplicateTitleMatches
        if (!matches.length) return null
        return matches.find(m => m.id === root.duplicateTargetId) || matches[0]
    }
    on_NormalizedTitleKeyChanged: {
        root.duplicateResolution = "ask"
        root.duplicatePromptHighlighted = false
        root.duplicateTargetId = -1
    }
    onDuplicateTitleMatchesChanged: {
        const matches = root.duplicateTitleMatches
        if (!matches.length) {
            root.duplicateTargetId = -1
            root.duplicatePromptHighlighted = false
        } else if (!matches.some(m => m.id === root.duplicateTargetId)) {
            root.duplicateTargetId = matches[0].id
        }
    }
    function _syncTopClockToSlots(): void {
        if (root._syncingSlots || !root.plannerPresentation) return
        const current = Array.isArray(root.plannerScheduleSlots) ? root.plannerScheduleSlots : []
        if (!current.length) return
        const st = DateSelection.normalizeTime(root.eventTime, "12:00")
        const et = DateSelection.normalizeTime(root.eventEndTime, "13:00")
        let changed = false
        const updated = current.map((slot, idx) => {
            if (!slot.customTime || current.length === 1) {
                if (slot.startTime !== st || slot.endTime !== et) {
                    changed = true
                    return { dateKey: slot.dateKey, startTime: st, endTime: et, customTime: idx === 0 && current.length === 1 ? false : slot.customTime }
                }
            }
            return slot
        })
        if (changed) root.plannerScheduleSlots = updated
    }
    onEventTimeChanged: root._syncTopClockToSlots()
    onEventEndTimeChanged: root._syncTopClockToSlots()
    // Keep a serialized baseline for the embedded Events draft while its
    // view stays loaded behind the Todo and Quick Notes columns.
    property string editorWarning: ""
    property string _cleanFormSnapshot: ""
    function formSnapshot(): string {
        const snap = [eventTitle,eventDescription,Number(eventDate),
            eventTime,eventEndTime,allDay,eventCategory,eventPriority,
            reminderMinutes,recurrence,
            root.plannerPresentation
                ? root.plannerSelectedDateKeys : []]
        if (root.plannerPresentation && Array.isArray(root.plannerScheduleSlots) && root.plannerScheduleSlots.length > 0)
            snap.push(root.plannerScheduleSlots.map(s => [s.dateKey, s.startTime, s.endTime]))
        else
            snap.push([])
        snap.push(eventLocation)
        snap.push(root.recurrence !== "none" && root.repeatHasDeadline ? root.repeatUntilIso : "")
        return JSON.stringify(snap)
    }
    function captureFormBaseline(): void {
        _cleanFormSnapshot=formSnapshot()
        editorWarning=""
    }
    function hasUnsavedChanges(): bool {
        return _cleanFormSnapshot.length>0 && formSnapshot()!==_cleanFormSnapshot
    }
    function commitWithDuplicateChoice(choice: string): void {
        root.duplicateResolution = choice
        root.duplicatePromptHighlighted = false
        root.editorWarning = ""
        if (root.saveEvent()) {
            root.resetForm()
            root.dismiss()
        } else if (!root.duplicatePromptHighlighted && !root.editorWarning.length) {
            root.editorWarning = Translation.tr("The event could not be saved. Check that it still exists.")
        }
    }

    function compactOptionsFor(group) {
        if (group === "repeat") {
            return [
                { displayName: Translation.tr("Event"), icon: "event", value: "none" },
                { displayName: Translation.tr("Daily"), icon: "today", value: "daily" },
                { displayName: Translation.tr("Weekly"), icon: "date_range", value: "weekly" },
                { displayName: Translation.tr("Monthly"), icon: "calendar_month", value: "monthly" },
                { displayName: Translation.tr("Yearly"), icon: "event_repeat", value: "yearly" }
            ]
        }
        if (group === "category") {
            return [
                { displayName: Translation.tr("General"), icon: "event", value: "general" },
                { displayName: Translation.tr("Birthday"), icon: "cake", value: "birthday" },
                { displayName: Translation.tr("Meeting"), icon: "groups", value: "meeting" },
                { displayName: Translation.tr("Deadline"), icon: "flag", value: "deadline" },
                { displayName: Translation.tr("Reminder"), icon: "notifications", value: "reminder" }
            ]
        }
        if (group === "priority") {
            return [
                { displayName: Translation.tr("Low"), icon: "arrow_downward", value: "low" },
                { displayName: Translation.tr("Normal"), icon: "remove", value: "normal" },
                { displayName: Translation.tr("High"), icon: "priority_high", value: "high" }
            ]
        }
        return [
            { displayName: Translation.tr("None"), icon: "notifications_off", value: 0 },
            { displayName: Translation.tr("5 min"), icon: "alarm", value: 5 },
            { displayName: Translation.tr("15 min"), icon: "alarm", value: 15 },
            { displayName: Translation.tr("1 hour"), icon: "alarm", value: 60 },
            { displayName: Translation.tr("1 day"), icon: "alarm", value: 1440 }
        ]
    }

    function compactGroupTitle(group): string {
        if (group === "repeat") return Translation.tr("Repeat")
        if (group === "category") return Translation.tr("Category")
        if (group === "priority") return Translation.tr("Priority")
        if (group === "location") return Translation.tr("Location")
        return Translation.tr("Reminder")
    }

    function compactGroupValue(group) {
        if (group === "repeat") return root.recurrence
        if (group === "category") return root.eventCategory
        if (group === "priority") return root.eventPriority
        return root.reminderMinutes
    }

    function compactSelectedOption(group) {
        const current = root.compactGroupValue(group)
        const options = root.compactOptionsFor(group)
        for (let i = 0; i < options.length; ++i) {
            if (options[i].value == current)
                return options[i]
        }
        return options[0]
    }

    function compactGroupIcon(group): string {
        if (group === "location") return "location_on"
        return root.compactSelectedOption(group)?.icon ?? "tune"
    }

    function compactGroupTooltip(group): string {
        if (group === "location") {
            const loc = String(root.eventLocation || "").trim()
            return loc.length > 0
                ? (Translation.tr("Location") + " · " + loc)
                : Translation.tr("Add location")
        }
        const selected = root.compactSelectedOption(group)
        return root.compactGroupTitle(group) + " · "
            + (selected?.displayName ?? "")
    }

    function setCompactOption(group, value): void {
        if (group === "repeat") root.setRepeatOption(value)
        else if (group === "category") root.eventCategory = value
        else if (group === "priority") root.eventPriority = value
        else root.reminderMinutes = value
        root.compactOptionGroup = ""
    }

    function focusEditor(): void {
        Qt.callLater(() => {
            if (root.show && root.visible && root.enabled)
                titleField.forceActiveFocus()
        })
    }

    function resetForm(): void {
        root.editingEvent = null
        root.editingOccurrenceIndex = 0
        root.plannerPage = 0
        root.duplicateResolution = "ask"
        root.duplicateTargetId = -1
        root.duplicatePromptHighlighted = false
        root.eventTitle = ""
        root.eventLocation = ""
        root.eventDescription = ""
        root.descriptionEditMode = true
        root.eventDate = new Date()
        root.eventTime = "12:00"
        const defaultDur = Math.max(15, Math.min(240, Number(Config.options?.calendar?.defaultDurationMinutes ?? 60)))
        root.eventEndTime = root._shiftClock(root.eventTime, defaultDur)
        root.allDay = false
        root.eventCategory = "general"
        root.eventPriority = "normal"
        root.reminderMinutes = Number(Config.options?.calendar?.defaultReminderMinutes ?? 15)
        root.recurrence = "none"
        root.repeatHasDeadline = false
        root.repeatUntilIso = ""
        root.repeatDeadlineCalendarOpen = false
        root.compactOptionGroup = ""
        root.resetPlannerDateSelection()
        root.captureFormBaseline()
    }

    function loadEvent(event: var): void {
        // Resolve the canonical stored Event ID. A clicked Planner tile can
        // refer to one occurrence or a projected virtual recurrence, but the
        // editor must restore the complete original multi-date selection.
        const canonical=Events.list.find(item=>item.id===event?.id)
            || event?._canonicalEvent || event
        if (!canonical) return
        root.editingEvent=canonical
        root.plannerPage=0
        root.duplicateResolution = "ask"
        root.duplicateTargetId = -1
        root.duplicatePromptHighlighted = false
        root.editingOccurrenceIndex=event?._editOccurrenceIndex
            ?? Number(canonical.repeatCycleStart || 0)
        const slots=DateSelection.editorSlots(canonical,root.editingOccurrenceIndex)
        const selectedKeys=[...new Set(slots.map(slot=>
            DateSelection.key(new Date(slot.startDate || slot.dateTime))
        ).filter(value=>value.length>0))].sort()
        const slotItems = (typeof DateSelection.slotsFromEvent === "function")
            ? DateSelection.slotsFromEvent(canonical, root.editingOccurrenceIndex)
            : []
        const selectedSlot=slots[0] || canonical
        const startDt=new Date(selectedSlot.startDate || selectedSlot.dateTime)
        const safeStart=isNaN(startDt.getTime()) ? new Date() : startDt
        const endDt=selectedSlot.endDate
            ? new Date(selectedSlot.endDate)
            : new Date(safeStart.getTime()+3600000)
        const safeEnd=isNaN(endDt.getTime())
            ? new Date(safeStart.getTime()+3600000) : endDt
        root._plannerPickingDate=true
        root._syncingSlots=true
        root.eventTitle=canonical.title || ""
        root.eventLocation=String(canonical.location || canonical.place || "").trim()
        root.eventDescription=canonical.description || ""
        root.descriptionEditMode = String(canonical.description || "").trim().length === 0
        root.eventDate=safeStart
        root.plannerSelectedDateKeys=selectedKeys.length
            ? selectedKeys : [DateSelection.key(safeStart)]
        root.plannerSelectionAnchor=DateSelection.key(safeStart)
        root.eventTime=safeStart.getHours().toString().padStart(2,'0')
            +":"+safeStart.getMinutes().toString().padStart(2,'0')
        root.eventEndTime=safeEnd.getHours().toString().padStart(2,'0')
            +":"+safeEnd.getMinutes().toString().padStart(2,'0')
        root.plannerScheduleSlots = root.plannerPresentation
            ? (slotItems.length ? slotItems : [{
                dateKey: DateSelection.key(safeStart),
                startTime: root.eventTime,
                endTime: root.eventEndTime,
                customTime: false
            }])
            : []
        root.allDay=canonical.allDay===true
        root.eventCategory=canonical.category || "general"
        root.eventPriority=canonical.priority || "normal"
        root.reminderMinutes=canonical.reminderMinutes ?? 15
        root.recurrence=canonical.recurrence || "none"
        const loadedUntil = root._normalizeRepeatUntilIso(
            canonical.repeatUntil || canonical.repeatEndDate || canonical.until || "")
        root.repeatHasDeadline = root.recurrence !== "none" && loadedUntil.length > 0
        root.repeatUntilIso = root.repeatHasDeadline ? loadedUntil : ""
        root.repeatDeadlineCalendarOpen = false
        root.compactOptionGroup=""
        root._syncingSlots=false
        root._plannerPickingDate=false
        root.captureFormBaseline()
    }

    // A drag/resize commits to Events while the inline editor can still hold
    // a text draft. Rebase only untouched date/time fields on the newly saved
    // occurrence, preserving unsaved edits and the original dirty-form check.
    function syncMovedOccurrence(id, oldStart, newStart, newEnd): void {
        if (!root.plannerPresentation || !root.isEditing
                || root.editingEvent?.id!==id) return
        const updated=Events.list.find(item=>item.id===id)
        if (!updated) return
        let baseline
        try { baseline=JSON.parse(root._cleanFormSnapshot) }
        catch (error) { return }
        const change=DateSelection.rebaseDraggedEvent({
            date:root.eventDate,keys:root.plannerSelectedDateKeys,
            anchor:root.plannerSelectionAnchor,time:root.eventTime,
            endTime:root.eventEndTime
        },baseline,oldStart,newStart,newEnd,updated)
        if (!change) return
        root._plannerPickingDate=true
        root._syncingSlots=true
        root.plannerSelectedDateKeys=change.keys
        root.plannerSelectionAnchor=change.anchor
        root.eventDate=change.date
        root.eventTime=change.time
        root.eventEndTime=change.endTime
        const nextSlots = (change.dateFollowed && typeof DateSelection.slotsFromEvent === "function")
            ? DateSelection.slotsFromEvent(updated, change.occurrenceIndex)
            : null
        if (nextSlots && nextSlots.length)
            root.plannerScheduleSlots = nextSlots
        root._syncingSlots=false
        root._plannerPickingDate=false
        root.editingEvent=updated
        root.editingOccurrenceIndex=change.occurrenceIndex
        if (change.baseline.length > 11 && nextSlots && nextSlots.length)
            change.baseline[11] = nextSlots.map(s => [s.dateKey, s.startTime, s.endTime])
        root._cleanFormSnapshot=JSON.stringify(change.baseline)
        if (!change.dateFollowed)
            root.editorWarning=Translation.tr(
                "Event time changed. Review your unsaved date selection before saving.")
    }

    function plannerScheduleUnchanged(): bool {
        let before
        try { before=JSON.parse(root._cleanFormSnapshot) }
        catch (error) { return false }
        const current=JSON.parse(root.formSnapshot())
        return [2,3,4,5,9,10,11].every(index=>
            JSON.stringify(current[index])===JSON.stringify(before[index]))
    }

    function saveEvent(): bool {
        if (!Events.ready || root.eventTitle.trim() === "") return false

        const startParts = root.eventTime.split(":")
        const endParts = root.eventEndTime.split(":")
        const startDateTime = new Date(root.eventDate)
        const endDateTime = new Date(root.eventDate)

        if (root.allDay) {
            startDateTime.setHours(0, 0, 0, 0)
            endDateTime.setHours(0, 0, 0, 0)
            endDateTime.setDate(endDateTime.getDate() + 1)
        } else {
            startDateTime.setHours(
                parseInt(startParts[0]) || 0,
                parseInt(startParts[1]) || 0, 0, 0)
            endDateTime.setHours(
                parseInt(endParts[0]) || 0,
                parseInt(endParts[1]) || 0, 0, 0)
            // Treat an end time at/before the start as crossing midnight.
            if (endDateTime.getTime() <= startDateTime.getTime())
                endDateTime.setDate(endDateTime.getDate() + 1)
        }

        const startIso = startDateTime.toISOString()
        const endIso = endDateTime.toISOString()
        const selectedDays=root.plannerPresentation
            ? root.plannerSelectedDateKeys : []
        const keepSchedule=root.isEditing && root.plannerPresentation
            && root.plannerScheduleUnchanged()
        if (!keepSchedule && root.plannerPresentation && selectedDays.length>0
                && !RepeatPolicy.allowed(selectedDays,root.recurrence)) return false
        const scheduleSlots = root.plannerPresentation && Array.isArray(root.plannerScheduleSlots)
            ? root.plannerScheduleSlots : []
        const useSlotRanges = scheduleSlots.length > 0 && typeof DateSelection.slotRanges === "function"
        let batches = null
        if (useSlotRanges) {
            const resolvedSlots = DateSelection.slotRanges(scheduleSlots, root.allDay)
            if (!resolvedSlots) return false
            if (!keepSchedule && typeof RepeatPolicy.templateAllowed === "function"
                    && !RepeatPolicy.templateAllowed(resolvedSlots, root.recurrence))
                return false
            if (resolvedSlots.length > 1)
                batches = resolvedSlots
        } else {
            batches=selectedDays.length>1
                ? DateSelection.ranges(selectedDays,root.eventTime,root.eventEndTime,root.allDay)
                : null
            if (selectedDays.length>1 && !batches) return false
        }

        const hasRepeatDeadline = root.recurrence !== "none" && root.repeatHasDeadline === true
        let resolvedRepeatUntil = ""
        if (hasRepeatDeadline) {
            const rawU = String(root.repeatUntilIso || "").trim()
            const mU = /^(\d{4})-(\d{2})-(\d{2})$/.exec(rawU)
            const uDt = mU ? new Date(Number(mU[1]), Number(mU[2]) - 1, Number(mU[3]), 12, 0, 0, 0) : null
            const validU = !!(uDt && uDt.getFullYear() === Number(mU[1])
                && uDt.getMonth() === Number(mU[2]) - 1
                && uDt.getDate() === Number(mU[3]))
            if (!validU) {
                if (typeof Translation !== "undefined")
                    root.editorWarning = Translation.tr("Use YYYY-MM-DD format for repeat deadline.")
                return false
            }
            const anchorRangeStart = (batches && batches.length > 0) ? new Date(batches[0].startDate) : startDateTime
            const minDk = String(anchorRangeStart.getFullYear()).padStart(4, "0") + "-"
                + String(anchorRangeStart.getMonth() + 1).padStart(2, "0") + "-"
                + String(anchorRangeStart.getDate()).padStart(2, "0")
            if (rawU < minDk) {
                if (typeof Translation !== "undefined")
                    root.editorWarning = Translation.tr("Repeat deadline must be on or after %1.").arg(minDk)
                return false
            }
            resolvedRepeatUntil = rawU
        }

        const cleanLocation = String(root.eventLocation || "").trim()
        if (root.isEditing && root.plannerPresentation) {
            // The calendar represents the entire Event ID, not the specific
            // tile used to open it. One atomic edit retains that ID.
            let chosen = batches
            if (!chosen && useSlotRanges && scheduleSlots.length === 1)
                chosen = DateSelection.slotRanges(scheduleSlots, root.allDay)
            if (!chosen)
                chosen = [{startDate:startIso,endDate:endIso}]
            const ok = Events.updateEventGroup(root.editingEvent.id,{
                title:root.eventTitle.trim(),
                description:root.eventDescription,
                location:cleanLocation,
                place:cleanLocation,
                category:root.eventCategory,
                priority:root.eventPriority,
                reminderMinutes:root.reminderMinutes,
                recurrence:root.recurrence,
                repeatUntil:resolvedRepeatUntil,
                allDay:root.allDay
            },chosen,keepSchedule)
            if (ok) {
                const updated = Events.list.find(e => e.id === root.editingEvent.id) || root.editingEvent
                if (typeof root.eventSaved === "function") root.eventSaved(updated)
            }
            return ok
        }

        if (root.isEditing && Array.isArray(root.editingEvent.occurrences)) {
            // One write preserves the other days and the canonical Todo link.
            // Recurrence edits need a separate series policy; never mix them.
            if (root.recurrence !== "none") return false
            const ok = Events.rescheduleOccurrence(root.editingEvent.id,
                root.editingOccurrenceIndex,startIso,endIso,{
                    title:root.eventTitle.trim(),
                    description:root.eventDescription.trim(),
                    location:cleanLocation,
                    place:cleanLocation,
                    allDay:root.allDay,
                    category:root.eventCategory,
                    priority:root.eventPriority,
                    reminderMinutes:root.reminderMinutes
                })
            if (ok) {
                const updated = Events.list.find(e => e.id === root.editingEvent.id) || root.editingEvent
                if (typeof root.eventSaved === "function") root.eventSaved(updated)
            }
            return ok
        }
        if (root.isEditing) {
            const ok = Events.updateEvent(root.editingEvent.id, {
                title: root.eventTitle.trim(),
                description: root.eventDescription.trim(),
                location: cleanLocation,
                place: cleanLocation,
                dateTime: startIso,
                startDate: startIso,
                endDate: endIso,
                allDay: root.allDay,
                category: root.eventCategory,
                priority: root.eventPriority,
                reminderMinutes: root.reminderMinutes,
                recurrence: root.recurrence,
                repeatUntil: resolvedRepeatUntil,
                notified: false,
                reminderNotified: false
            })
            if (ok) {
                const updated = Events.list.find(e => e.id === root.editingEvent.id) || root.editingEvent
                if (typeof root.eventSaved === "function") root.eventSaved(updated)
            }
            return ok
        }

        const dupMatches = (typeof Events.findDuplicateTitleEvents === "function")
            ? Events.findDuplicateTitleEvents(root.eventTitle)
            : []
        if (dupMatches && dupMatches.length > 0) {
            const resolution = root.duplicateResolution || "ask"
            if (resolution === "ask") {
                root.duplicatePromptHighlighted = true
                if (root.plannerPresentation) root.plannerPage = 0
                root.editorWarning = Translation.tr("\"%1\" already exists on Planner. Choose Merge to add this schedule, or Create separate.").arg(root.eventTitle.trim())
                return false
            }
            if (resolution === "merge" && typeof Events.mergeEventOccurrences === "function") {
                const chosenTarget = dupMatches.find(m => m.id === root.duplicateTargetId) || dupMatches[0]
                const mergeRanges = (batches || (useSlotRanges ? DateSelection.slotRanges(scheduleSlots, root.allDay) : null)
                    || [{ startDate: startIso, endDate: endIso }]).map(r => Object.assign({}, r, { allDay: root.allDay === true }))
                const merged = Events.mergeEventOccurrences(chosenTarget.id, mergeRanges, {
                    description: root.eventDescription.trim(),
                    location: cleanLocation,
                    place: cleanLocation
                })
                if (merged?.event && typeof root.eventSaved === "function") root.eventSaved(merged.event)
                return merged !== null
            }
            if (resolution === "separate") {
                const createdSep = Events.addEvent(
                    root.eventTitle.trim(),
                    root.eventDescription.trim(),
                    startIso,
                    root.eventCategory,
                    root.eventPriority,
                    root.reminderMinutes,
                    root.recurrence,
                    endIso,
                    root.allDay,
                    batches,
                    undefined,
                    { forceSeparate: true, location: cleanLocation, place: cleanLocation, repeatUntil: resolvedRepeatUntil }
                )
                if (createdSep && typeof root.eventSaved === "function") root.eventSaved(createdSep)
                return createdSep !== null
            }
        }

        const singleOverride = (useSlotRanges && scheduleSlots.length === 1 && !batches)
            ? DateSelection.slotRanges(scheduleSlots, root.allDay)?.[0] : null
        const created = Events.addEvent(
            root.eventTitle.trim(),
            root.eventDescription.trim(),
            singleOverride ? singleOverride.startDate : startIso,
            root.eventCategory,
            root.eventPriority,
            root.reminderMinutes,
            root.recurrence,
            singleOverride ? singleOverride.endDate : endIso,
            root.allDay,
            batches,
            undefined,
            { location: cleanLocation, place: cleanLocation, repeatUntil: resolvedRepeatUntil }
        )
        if (created && typeof root.eventSaved === "function") root.eventSaved(created)
        return created !== null
    }

    WindowDialogTitle {
        visible: !root.hideHeaderTitle
        Layout.leftMargin: root.plannerPresentation ? 12 : (root.compactEditor ? 6 : 0)
        Layout.topMargin: root.plannerPresentation ? 10 : 0
        Layout.rightMargin: root.plannerPresentation ? 12 : (root.compactEditor ? 6 : 0)
        text: root.isEditing
            ? Translation.tr("Edit Event")
            : (root.embeddedPresentation
                ? Translation.tr("Add Event")
                : Translation.tr("New Event"))
        font.pixelSize: root.compactEditor
            ? Appearance.font.pixelSize.normal
            : Appearance.font.pixelSize.large
        font.weight: root.embeddedPresentation ? Font.DemiBold : Font.Medium
    }

    WindowDialogSeparator {
        visible: !root.compactEditor && !root.hideHeaderTitle
        Layout.leftMargin: root._liquidDialogMode ? 0 : -Appearance.rounding.large
        Layout.rightMargin: root._liquidDialogMode ? 0 : -Appearance.rounding.large
    }

    StyledText {
        visible:root.embeddedPresentation && root.editorWarning.length>0
        Layout.fillWidth:true;Layout.leftMargin:6;Layout.rightMargin:6
        text:root.editorWarning
        color:Appearance.colors.colError
        wrapMode:Text.WordWrap
        font.pixelSize:Appearance.font.pixelSize.small
    }

    // Scrollable content
    Flickable {
        id: editorFlickable
        Layout.fillWidth: true
        Layout.fillHeight: true

        readonly property real embeddedGap: root.plannerPresentation ? 12 : Math.max(4,
            (height - basicInfoColumn.implicitHeight
                - scheduleColumn.implicitHeight
                - compactOptionDeck.height) / 2)

        contentHeight: root.plannerPresentation
            ? Math.max(height, formColumn.implicitHeight)
            : root.compactEditor ? Math.max(height, formColumn.implicitHeight)
                : formColumn.implicitHeight + 18
        Layout.leftMargin: root.plannerPresentation ? 10 : (root.compactEditor ? 6 : 0)
        Layout.rightMargin: root.plannerPresentation ? 10 : (root.compactEditor ? 6 : 0)
        clip: true
        boundsBehavior: Flickable.StopAtBounds

        ScrollBar.vertical: ScrollBar {
            // Hiding the indicator does not disable wheel, touch or keyboard scroll.
            policy: root.hideEmbeddedScrollBar || root.plannerPresentation
                ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded
        }

        Column {
            id: formColumn
            width: parent.width
            spacing: 0

            // In Planner mode the two existing sections move horizontally
            // under a shared clipping viewport. Other owners keep both
            // sections stacked without duplicating form state or controls.
            Item {
                id: plannerPageHost
                width: parent.width
                clip: root.plannerPresentation
                height: root.plannerPresentation
                    ? Math.max(editorFlickable.height,root.plannerPage===0
                        ? plannerBasics.implicitHeight : plannerOptions.implicitHeight)
                    : plannerBasics.implicitHeight+plannerOptions.implicitHeight
                Behavior on height {
                    enabled: root.plannerPresentation && Appearance.animationsEnabled
                    NumberAnimation {duration:200;easing.type:Easing.OutCubic}
                }

                Column {
                    id: plannerBasics
                    width: plannerPageHost.width
                    // Distribute spare height among the existing sections
                    // rather than leaving an empty area below the Calendar.
                    readonly property real visibleItemHeight: {
                        let total=0
                        for(const child of plannerBasics.children)
                            if(child.visible && child.height>0) total+=child.height
                        return total
                    }
                    readonly property int visibleItemCount: {
                        let count=0
                        for(const child of plannerBasics.children)
                            if(child.visible && child.height>0) count++
                        return count
                    }
                    spacing: root.plannerPresentation
                        ? Math.max(8,Math.min(26,
                            (editorFlickable.height-visibleItemHeight)
                                / Math.max(1,visibleItemCount-1)))
                        : root.embeddedPresentation ? editorFlickable.embeddedGap : 8
                    x: root.plannerPresentation && root.plannerPage===1
                        ? -plannerPageHost.width : 0
                    y: 0
                    Behavior on x {
                        enabled: root.plannerPresentation && Appearance.animationsEnabled
                        NumberAnimation {duration:230;easing.type:Easing.InOutCubic}
                    }

            // ─── Basic Info Section ───────────────────────────────────
            EventSectionHeader {
                visible: !root.compactEditor
                text: Translation.tr("Basic Info")
            }

            WindowDialogSeparator {
                visible: !root.compactEditor
                Layout.topMargin: -22
            }

            Column {
                id: basicInfoColumn
                width: parent.width
                spacing: root.compactEditor ? 4 : 10
                topPadding: root.compactEditor ? 2 : 8

                EventTextField {
                    id: titleField
                    width: parent.width - (root.compactEditor ? 8 : 16)
                    anchors.horizontalCenter: parent.horizontalCenter
                    placeholderText: root.embeddedPresentation
                        ? Translation.tr("Title") + " *"
                        : Translation.tr("Event title") + " *"
                    placeholderTextColor: Appearance.colors.colOnSurface
                    color: Appearance.colors.colOnSurface
                    renderType: Text.QtRendering
                    font.weight: Font.Medium
                    font.hintingPreference: Font.PreferFullHinting
                    text: root.eventTitle
                    onTextChanged: root.eventTitle = text
                }

                readonly property bool compactMarkdownPreviewActive: root.compactEditor
                    && !root.descriptionEditMode
                    && MarkdownUtils.hasMarkdownSyntax(root.eventDescription)

                Rectangle {
                    id: compactMarkdownCard
                    objectName: "compactMarkdownNotesCard"
                    visible: basicInfoColumn.compactMarkdownPreviewActive
                    width: parent.width - 8
                    anchors.horizontalCenter: parent.horizontalCenter
                    height: visible ? (compactMdCol.implicitHeight + 10) : 0
                    radius: Appearance.rounding.small
                    color: ColorUtils.tonalStep(
                        Appearance.colors.colLayer1Base,
                        Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -0.022 : 0.022)
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutline, 0.22)

                    ColumnLayout {
                        id: compactMdCol
                        anchors { left: parent.left; right: parent.right; top: parent.top; margins: 5 }
                        spacing: 4

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 4

                            MaterialSymbol {
                                text: "article"
                                iconSize: 13
                                color: Appearance.colors.colPrimary
                            }
                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: Translation.tr("Notes")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.Medium
                                color: Appearance.colors.colSubtext
                                elide: Text.ElideRight
                            }
                            RippleButton {
                                objectName: "compactNotesEditToggle"
                                implicitHeight: 20
                                implicitWidth: compactEditRow.implicitWidth + 10
                                buttonRadius: 10
                                colBackground: Appearance.colors.colSecondaryContainer
                                colBackgroundHover: Appearance.colors.colSecondaryContainerHover
                                onClicked: root.descriptionEditMode = true
                                contentItem: Item {
                                    Row {
                                        id: compactEditRow
                                        anchors.centerIn: parent
                                        spacing: 3
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "edit"
                                            iconSize: 12
                                            color: Appearance.colors.colOnSecondaryContainer
                                        }
                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: Translation.tr("Edit")
                                            font.pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                                            font.weight: Font.Medium
                                            color: Appearance.colors.colOnSecondaryContainer
                                        }
                                    }
                                }
                            }
                        }

                        Flickable {
                            id: compactMdFlick
                            Layout.fillWidth: true
                            Layout.preferredHeight: Math.max(28, Math.min(110, compactMdText.implicitHeight + 2))
                            clip: true
                            contentWidth: width
                            contentHeight: compactMdText.implicitHeight
                            boundsBehavior: Flickable.StopAtBounds

                            StyledText {
                                id: compactMdText
                                objectName: "compactNotesMarkdownPreview"
                                width: compactMdFlick.width
                                textFormat: Text.RichText
                                wrapMode: Text.WordWrap
                                lineHeight: 1.26
                                font.pixelSize: Appearance.font.pixelSize.smaller
                                color: Appearance.colors.colOnSurface
                                text: basicInfoColumn.compactMarkdownPreviewActive
                                    ? MarkdownUtils.renderMarkdownHtml(root.eventDescription, {
                                        accentColor: String(Appearance.colors.colPrimary),
                                        mutedColor: String(Appearance.colors.colSubtext),
                                        codeBgColor: String(ColorUtils.transparentize(Appearance.colors.colOnSurface, 0.88)),
                                        interactiveCheckboxes: true,
                                        hideMetaFooter: true
                                    })
                                    : ""
                                onLinkActivated: link => {
                                    const s = String(link || "")
                                    if (s.startsWith("checkbox:")) {
                                        const idx = parseInt(s.slice(9), 10)
                                        if (Number.isInteger(idx)) {
                                            root.eventDescription = MarkdownUtils.toggleCheckboxLine(root.eventDescription, idx)
                                            if (root.editingEvent && Number(root.editingEvent.id) > 0) {
                                                Events.updateEvent(Number(root.editingEvent.id), {
                                                    description: root.eventDescription
                                                })
                                                root.captureFormBaseline()
                                            }
                                        }
                                        return
                                    }
                                    if (/^https?:\/\//i.test(s))
                                        Qt.openUrlExternally(s)
                                }
                            }
                        }
                    }
                }

                EventTextField {
                    visible: root.compactEditor && !basicInfoColumn.compactMarkdownPreviewActive
                    width: parent.width - 8
                    anchors.horizontalCenter: parent.horizontalCenter
                    placeholderText: Translation.tr("Note (opt)")
                    text: root.eventDescription
                    onTextChanged: root.eventDescription = text
                }

                // Rich Markdown Note viewer & multiline editor for Planner / full dialog
                Loader {
                    id: plannerNotesLoader
                    active: !root.compactEditor
                    visible: active
                    asynchronous: false
                    width: parent.width - (root.plannerPresentation ? 0 : 16)
                    anchors.horizontalCenter: parent.horizontalCenter
                    height: active ? implicitHeight : 0
                    sourceComponent: Component {
                        Rectangle {
                            id: plannerNotesCard
                            objectName: "plannerMarkdownNotesCard"
                            width: plannerNotesLoader.width
                            readonly property bool showingPreview: !root.descriptionEditMode
                                && String(root.eventDescription || "").trim().length > 0
                            readonly property color _cardBase: Appearance.colors.colLayer1Base
                            readonly property real _tDir: _cardBase.hslLightness > 0.86 ? -1.0 : 1.0
                            readonly property color _cardBg: ColorUtils.tonalStep(_cardBase, _tDir * 0.022)
                            readonly property color _pillBg: ColorUtils.tonalStep(_cardBase, _tDir * 0.044)
                            implicitHeight: plannerNotesCol.implicitHeight + 14
                            radius: Appearance.rounding.small
                            color: _cardBg
                            border.width: (!showingPreview && plannerNotesEditArea.activeFocus) ? 1.5 : 1
                            border.color: (!showingPreview && plannerNotesEditArea.activeFocus)
                                ? Appearance.colors.colPrimary
                                : Qt.alpha(Appearance.colors.colOutline, 0.22)

                            ColumnLayout {
                                id: plannerNotesCol
                                anchors {
                                    left: parent.left
                                    right: parent.right
                                    top: parent.top
                                    margins: 7
                                }
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    Layout.minimumWidth: 0
                                    spacing: 6

                                    MaterialSymbol {
                                        text: plannerNotesCard.showingPreview ? "article" : "edit_note"
                                        iconSize: 15
                                        color: Appearance.colors.colPrimary
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        text: Translation.tr("Notes")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.Medium
                                        color: Appearance.colors.colSubtext
                                        elide: Text.ElideRight
                                    }

                                    RippleButton {
                                        objectName: "plannerNotesModeToggle"
                                        visible: String(root.eventDescription || "").trim().length > 0
                                        implicitHeight: 22
                                        implicitWidth: notesToggleRow.implicitWidth + 14
                                        buttonRadius: 11
                                        toggled: plannerNotesCard.showingPreview
                                        colBackground: plannerNotesCard._pillBg
                                        colBackgroundHover: Appearance.colors.colLayer2Hover
                                        colBackgroundToggled: Appearance.colors.colSecondaryContainer
                                        colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover
                                        onClicked: {
                                            root.descriptionEditMode = !root.descriptionEditMode
                                            if (root.descriptionEditMode)
                                                Qt.callLater(() => plannerNotesEditArea.forceActiveFocus())
                                        }
                                        contentItem: Item {
                                            Row {
                                                id: notesToggleRow
                                                anchors.centerIn: parent
                                                spacing: 4
                                                MaterialSymbol {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: plannerNotesCard.showingPreview ? "edit" : "visibility"
                                                    iconSize: 13
                                                    color: plannerNotesCard.showingPreview
                                                        ? Appearance.colors.colOnSecondaryContainer
                                                        : Appearance.colors.colOnSurface
                                                }
                                                StyledText {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: plannerNotesCard.showingPreview
                                                        ? Translation.tr("Edit")
                                                        : Translation.tr("Preview")
                                                    font.pixelSize: Math.max(10, Appearance.font.pixelSize.smallest)
                                                    font.weight: Font.Medium
                                                    color: plannerNotesCard.showingPreview
                                                        ? Appearance.colors.colOnSecondaryContainer
                                                        : Appearance.colors.colOnSurface
                                                }
                                            }
                                        }
                                    }
                                }

                                // Rendered Markdown Preview (interactive checkboxes!)
                                Flickable {
                                    id: markdownPreviewFlick
                                    visible: plannerNotesCard.showingPreview
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.max(36, Math.min(180, markdownPreviewText.implicitHeight + 4))
                                    clip: true
                                    contentWidth: width
                                    contentHeight: markdownPreviewText.implicitHeight
                                    boundsBehavior: Flickable.StopAtBounds

                                    StyledText {
                                        id: markdownPreviewText
                                        objectName: "plannerNotesMarkdownPreview"
                                        width: markdownPreviewFlick.width
                                        textFormat: Text.RichText
                                        wrapMode: Text.WordWrap
                                        lineHeight: 1.32
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        color: Appearance.colors.colOnSurface
                                        text: MarkdownUtils.renderMarkdownHtml(root.eventDescription, {
                                            accentColor: String(Appearance.colors.colPrimary),
                                            mutedColor: String(Appearance.colors.colSubtext),
                                            codeBgColor: String(ColorUtils.transparentize(Appearance.colors.colOnSurface, 0.88)),
                                            interactiveCheckboxes: true,
                                            hideMetaFooter: true
                                        })
                                        onLinkActivated: link => {
                                            const s = String(link || "")
                                            if (s.startsWith("checkbox:")) {
                                                const idx = parseInt(s.slice(9), 10)
                                                if (Number.isInteger(idx)) {
                                                    root.eventDescription = MarkdownUtils.toggleCheckboxLine(root.eventDescription, idx)
                                                    if (root.editingEvent && Number(root.editingEvent.id) > 0) {
                                                        Events.updateEvent(Number(root.editingEvent.id), {
                                                            description: root.eventDescription
                                                        })
                                                        root.captureFormBaseline()
                                                    }
                                                }
                                                return
                                            }
                                            if (/^https?:\/\//i.test(s))
                                                Qt.openUrlExternally(s)
                                        }

                                        TapHandler {
                                            acceptedButtons: Qt.LeftButton
                                            gesturePolicy: TapHandler.ReleaseWithinBounds
                                            onDoubleTapped: {
                                                if (String(markdownPreviewText.hoveredLink || "").length > 0)
                                                    return
                                                root.descriptionEditMode = true
                                                Qt.callLater(() => plannerNotesEditArea.forceActiveFocus())
                                            }
                                        }
                                    }
                                }

                                // Multiline Markdown TextArea editor
                                Flickable {
                                    id: markdownEditFlick
                                    visible: !plannerNotesCard.showingPreview
                                    Layout.fillWidth: true
                                    Layout.preferredHeight: Math.max(58, Math.min(170, plannerNotesEditArea.contentHeight + 16))
                                    clip: true
                                    contentWidth: width
                                    contentHeight: Math.max(height, plannerNotesEditArea.implicitHeight)
                                    boundsBehavior: Flickable.StopAtBounds

                                    TextArea {
                                        id: plannerNotesEditArea
                                        objectName: "plannerNotesMarkdownInput"
                                        width: markdownEditFlick.width
                                        height: Math.max(markdownEditFlick.height, implicitHeight)
                                        enabled: root.show || root.liquidRetaining
                                        wrapMode: TextArea.Wrap
                                        selectByMouse: true
                                        padding: 4
                                        font.pixelSize: Appearance.font.pixelSize.small
                                        font.family: Appearance.font.family.main
                                        color: Appearance.colors.colOnSurface
                                        placeholderText: Translation.tr("Notes (optional)")
                                        placeholderTextColor: Appearance.colors.colSubtext
                                        selectionColor: Appearance.colors.colPrimaryContainer
                                        selectedTextColor: Appearance.colors.colOnPrimaryContainer
                                        background: null
                                        text: root.eventDescription
                                        onTextChanged: {
                                            if (root.eventDescription !== text)
                                                root.eventDescription = text
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }

            // Duplicate-title merge suggestion banner (only when creating a new event)
            Rectangle {
                id: duplicateMergeBanner
                objectName: "plannerDuplicateMergeBanner"
                visible: !root.isEditing && root.duplicateTitleMatches.length > 0
                width: parent.width - (root.compactEditor ? 8 : (root.plannerPresentation ? 0 : 16))
                anchors.horizontalCenter: parent.horizontalCenter
                implicitHeight: dupBannerCol.implicitHeight + 14
                radius: Appearance.rounding.small
                color: ColorUtils.mix(Appearance.colors.colLayer2, Appearance.colors.colPrimaryContainer, root.duplicatePromptHighlighted ? 0.28 : 0.12)
                border.width: root.duplicatePromptHighlighted ? 1.5 : 1
                border.color: root.duplicatePromptHighlighted
                    ? Appearance.colors.colPrimary
                    : Qt.alpha(Appearance.colors.colOutline, 0.22)

                ColumnLayout {
                    id: dupBannerCol
                    anchors {
                        left: parent.left
                        right: parent.right
                        top: parent.top
                        margins: 7
                    }
                    spacing: 5

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 6

                        MaterialSymbol {
                            text: "call_merge"
                            iconSize: 16
                            color: Appearance.colors.colPrimary
                        }

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: {
                                const target = root.selectedDuplicateTarget
                                const cnt = Array.isArray(target?.occurrences) && target.occurrences.length > 0
                                    ? target.occurrences.length : 1
                                const firstStart = new Date(target?.startDate || target?.dateTime || "")
                                const whenStr = Number.isFinite(firstStart.getTime())
                                    ? (target?.allDay === true
                                        ? Qt.formatDate(firstStart, "d MMM")
                                        : Qt.formatDateTime(firstStart, "ddd HH:mm"))
                                    : ""
                                return Translation.tr("\"%1\" already exists (%2)").arg(String(target?.title || root.eventTitle.trim())).arg(cnt + (whenStr ? " · " + whenStr : ""))
                            }
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: Appearance.colors.colOnSurface
                            wrapMode: Text.WordWrap
                        }
                    }

                    Flow {
                        visible: root.duplicateTitleMatches.length > 1
                        Layout.fillWidth: true
                        spacing: 4

                        Repeater {
                            model: root.duplicateTitleMatches.slice(0, 4)
                            delegate: RippleButton {
                                id: dupTargetChip
                                required property var modelData
                                readonly property bool picked: modelData.id === root.duplicateTargetId
                                implicitHeight: 22
                                implicitWidth: Math.min(180, targetChipTxt.implicitWidth + 12)
                                buttonRadius: 11
                                toggled: dupTargetChip.picked
                                colBackground: Appearance.colors.colLayer1
                                colBackgroundHover: Appearance.colors.colLayer2Hover
                                colBackgroundToggled: Appearance.colors.colSecondaryContainer
                                colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover ?? Appearance.colors.colSecondaryContainer
                                onClicked: root.duplicateTargetId = modelData.id
                                contentItem: Item {
                                    StyledText {
                                        id: targetChipTxt
                                        anchors.centerIn: parent
                                        width: Math.min(implicitWidth, 168)
                                        elide: Text.ElideRight
                                        horizontalAlignment: Text.AlignHCenter
                                        text: {
                                            const dt = new Date(dupTargetChip.modelData.startDate || dupTargetChip.modelData.dateTime || "")
                                            const cnt = Array.isArray(dupTargetChip.modelData.occurrences) && dupTargetChip.modelData.occurrences.length > 0 ? dupTargetChip.modelData.occurrences.length : 1
                                            return (Number.isFinite(dt.getTime()) ? Qt.formatDate(dt, "d MMM") : "#" + dupTargetChip.modelData.id) + " (" + cnt + ")"
                                        }
                                        font.pixelSize: 10
                                        font.weight: dupTargetChip.picked ? Font.DemiBold : Font.Normal
                                        color: dupTargetChip.picked ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                                    }
                                }
                            }
                        }
                    }

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 6

                        RippleButton {
                            id: dupMergeBtn
                            objectName: "plannerDuplicateMergeButton"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            implicitHeight: 26
                            buttonRadius: Appearance.rounding.small
                            toggled: root.duplicateResolution === "merge"
                            colBackground: Appearance.colors.colLayer1
                            colBackgroundHover: Appearance.colors.colLayer2Hover
                            colBackgroundToggled: Appearance.colors.colPrimaryContainer
                            colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover ?? Appearance.colors.colPrimaryContainer
                            onClicked: {
                                if (root.duplicatePromptHighlighted)
                                    root.commitWithDuplicateChoice("merge")
                                else
                                    root.duplicateResolution = (root.duplicateResolution === "merge") ? "ask" : "merge"
                            }
                            contentItem: Item {
                                Row {
                                    anchors.centerIn: parent
                                    spacing: 4
                                    MaterialSymbol {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "call_merge"
                                        iconSize: 13
                                        color: dupMergeBtn.toggled ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.5) : Appearance.colors.colPrimary
                                    }
                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: root.duplicatePromptHighlighted ? Translation.tr("Merge now") : Translation.tr("Merge schedule")
                                        font.pixelSize: 10
                                        font.weight: Font.DemiBold
                                        color: dupMergeBtn.toggled ? ColorUtils.ensureReadable(Appearance.colors.colOnPrimaryContainer, Appearance.colors.colPrimaryContainer, 5.5) : Appearance.colors.colOnSurface
                                    }
                                }
                            }
                            StyledToolTip { text: Translation.tr("Add these days/times to the existing event instead of creating a duplicate") }
                        }

                        RippleButton {
                            id: dupSepBtn
                            objectName: "plannerDuplicateSeparateButton"
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            implicitHeight: 26
                            buttonRadius: Appearance.rounding.small
                            toggled: root.duplicateResolution === "separate"
                            colBackground: Appearance.colors.colLayer1
                            colBackgroundHover: Appearance.colors.colLayer2Hover
                            colBackgroundToggled: Appearance.colors.colSecondaryContainer
                            colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover ?? Appearance.colors.colSecondaryContainer
                            onClicked: {
                                if (root.duplicatePromptHighlighted)
                                    root.commitWithDuplicateChoice("separate")
                                else
                                    root.duplicateResolution = (root.duplicateResolution === "separate") ? "ask" : "separate"
                            }
                            contentItem: Item {
                                Row {
                                    anchors.centerIn: parent
                                    spacing: 4
                                    MaterialSymbol {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "content_copy"
                                        iconSize: 12
                                        color: dupSepBtn.toggled ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                                    }
                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: root.duplicatePromptHighlighted ? Translation.tr("Separate") : Translation.tr("Create separate")
                                        font.pixelSize: 10
                                        font.weight: dupSepBtn.toggled ? Font.DemiBold : Font.Medium
                                        color: dupSepBtn.toggled ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurface
                                    }
                                }
                            }
                            StyledToolTip { text: Translation.tr("Create a separate event with the same name") }
                        }
                    }
                }
            }

            // ─── Date & Time Section ──────────────────────────────────
            EventSectionHeader {
                visible: !root.compactEditor
                text: Translation.tr("Date & Time")
                topPadding: root.embeddedPresentation ? 0 : 16
            }

            WindowDialogSeparator {
                visible: !root.compactEditor
                Layout.topMargin: -22
            }

            Column {
                id: scheduleColumn
                width: parent.width
                spacing: root.compactEditor ? 3 : 10
                topPadding: root.compactEditor ? 3 : 4

                // Embedded Calendar already owns the date grid above this sheet.
                // Modal owners keep the self-contained picker.
                DatePicker {
                    visible: !root.embeddedPresentation
                    width: parent.width
                    compact: false
                    selectedDate: root.eventDate
                    onDateSelected: (date) => { root.eventDate = date }
                }

                // Exact shared visual component from Calendar Popup.
                NexusMonthCalendar {
                    id: plannerMonthCalendar
                    visible: root.plannerPresentation
                    // Direct width avoids a responsive implicitWidth cycle.
                    width: root.plannerPresentation ? parent.width
                        : Math.min(parent.width, Math.max(250, implicitWidth))
                    anchors.horizontalCenter: parent.horizontalCenter
                    responsive: root.plannerPresentation
                    responsiveMinCellSize: 30
                    responsiveMaxCellSize: 42
                    viewingDate: root.plannerViewMonth
                    today: DateTime.todayDate
                    calendarCells: root.plannerCalendarCells
                    selectedDate: root.eventDate
                    multiSelectedDates: root.plannerSelectedDateKeys
                    interactiveDays: true
                    showEventDots: true
                    countedEventDots: true
                    maxEventDots: Math.max(0,Math.min(3,
                        Number(Config.options?.calendar?.maxEventDots ?? 3)))
                    onPreviousMonthRequested: {
                        root.plannerViewMonth=new Date(root.plannerViewMonth.getFullYear(),
                            root.plannerViewMonth.getMonth()-1,1)
                    }
                    onNextMonthRequested: {
                        root.plannerViewMonth=new Date(root.plannerViewMonth.getFullYear(),
                            root.plannerViewMonth.getMonth()+1,1)
                    }
                    onTodayRequested: root.choosePlannerDay(new Date(DateTime.clock.date),0)
                    onDayActivated: (date,modifiers)=>root.choosePlannerDay(date,modifiers)
                }

                StyledText {
                    objectName:"plannerSelectedDaysSummary"
                    visible:root.plannerPresentation && (root.plannerSelectedCount>1 || root.plannerSlotCount>1)
                    width:parent.width
                    horizontalAlignment:Text.AlignHCenter
                    text:root.plannerSlotCount > root.plannerSelectedCount
                        ? Translation.tr("%1 schedules · %2 days").arg(root.plannerSlotCount).arg(root.plannerSelectedCount)
                        : (root.plannerSelectedCount + " " + Translation.tr("selected days"))
                    color:Appearance.colors.colPrimary
                    font.pixelSize:Appearance.font.pixelSize.smallest
                    font.weight:Font.DemiBold
                    elide:Text.ElideRight
                }

                RowLayout {
                    visible: root.compactEditor
                    width: parent.width - 8
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 4

                    MaterialSymbol {
                        text: "calendar_month"
                        iconSize: 16
                        color: Appearance.colors.colPrimary
                    }

                    StyledText {
                        Layout.fillWidth: true
                        text: Qt.formatDate(root.eventDate, "ddd, dd MMM yyyy")
                        color: Appearance.colors.colOnSurface
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.Medium
                        elide: Text.ElideRight
                    }

                    CompactEventOptionButton {
                        Layout.preferredWidth: 30
                        Layout.preferredHeight: 30
                        symbol: root.allDay
                            ? "event_available" : "event_busy"
                        selectedState: root.allDay
                        tooltipText: Translation.tr("All day") + " · "
                            + (root.allDay
                                ? Translation.tr("On")
                                : Translation.tr("Off"))
                        onClicked: root.allDay = !root.allDay
                    }
                }

                // Schedule & Time card: sole Weekly Planner schedule/time editor with All Day toggle and multi-slot support
                Rectangle {
                    id: scheduleSlotsCard
                    objectName: "plannerScheduleSlotsCard"
                    visible: root.plannerPresentation
                    width: parent.width
                    implicitHeight: scheduleSlotsCol.implicitHeight + 12
                    radius: Appearance.rounding.small
                    color: Appearance.colors.colLayer2
                    border.width: 1
                    border.color: Qt.alpha(Appearance.colors.colOutline, 0.16)

                    ColumnLayout {
                        id: scheduleSlotsCol
                        anchors {
                            left: parent.left
                            right: parent.right
                            top: parent.top
                            margins: 6
                        }
                        spacing: 5

                        RowLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            spacing: 4

                            MaterialSymbol {
                                visible: scheduleSlotsCol.width >= 225
                                text: "date_range"
                                iconSize: 14
                                color: Appearance.colors.colPrimary
                            }

                            StyledText {
                                objectName: "plannerScheduleCardTitle"
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                elide: Text.ElideRight
                                text: root.plannerScheduleSlots.length > 1
                                    ? Translation.tr("Schedules (%1)").arg(root.plannerScheduleSlots.length)
                                    : Translation.tr("Schedule")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.DemiBold
                                color: Appearance.colors.colOnSurface
                            }

                            RippleButton {
                                id: plannerAllDayBtn
                                objectName: "plannerAllDayButton"
                                implicitHeight: 22
                                implicitWidth: allDayBtnRow.implicitWidth + 8
                                Layout.preferredWidth: implicitWidth
                                Layout.minimumWidth: implicitWidth
                                Layout.preferredHeight: 22
                                buttonRadius: 6
                                toggled: root.allDay
                                colBackground: Appearance.colors.colLayer1
                                colBackgroundHover: Appearance.colors.colLayer2Hover
                                colBackgroundToggled: Appearance.colors.colSecondaryContainer
                                colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover ?? Appearance.colors.colSecondaryContainer
                                onClicked: root.allDay = !root.allDay
                                contentItem: Item {
                                    Row {
                                        id: allDayBtnRow
                                        anchors.centerIn: parent
                                        spacing: 3
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: root.allDay ? "event_available" : "event_busy"
                                            iconSize: 12
                                            color: root.allDay ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                                        }
                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: Translation.tr("All day")
                                            font.pixelSize: 10
                                            font.weight: root.allDay ? Font.DemiBold : Font.Medium
                                            color: root.allDay ? Appearance.colors.colOnSecondaryContainer : Appearance.colors.colOnSurfaceVariant
                                        }
                                    }
                                }
                                StyledToolTip {
                                    text: Translation.tr("All day") + " · " + (root.allDay ? Translation.tr("On") : Translation.tr("Off"))
                                }
                            }

                            RippleButton {
                                objectName: "plannerAddAnotherSlotButton"
                                implicitHeight: 22
                                implicitWidth: addSlotRow.implicitWidth + 8
                                Layout.preferredWidth: implicitWidth
                                Layout.minimumWidth: implicitWidth
                                Layout.preferredHeight: 22
                                buttonRadius: 6
                                colBackground: Appearance.colors.colLayer1
                                colBackgroundHover: Appearance.colors.colLayer2Hover
                                onClicked: root.addPlannerScheduleSlot()
                                contentItem: Item {
                                    Row {
                                        id: addSlotRow
                                        anchors.centerIn: parent
                                        spacing: 2
                                        MaterialSymbol {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: "add"
                                            iconSize: 12
                                            color: Appearance.colors.colPrimary
                                        }
                                        StyledText {
                                            anchors.verticalCenter: parent.verticalCenter
                                            text: scheduleSlotsCol.width >= 225 ? Translation.tr("Add slot") : Translation.tr("Add")
                                            font.pixelSize: 10
                                            font.weight: Font.Medium
                                            color: Appearance.colors.colOnSurface
                                        }
                                    }
                                }
                                StyledToolTip { text: Translation.tr("Add another day or time slot") }
                            }
                        }

                        Repeater {
                            model: root.plannerScheduleSlots.length
                            delegate: Rectangle {
                                id: slotRowBox
                                required property int index
                                readonly property var slotData: (index >= 0 && index < root.plannerScheduleSlots.length)
                                    ? root.plannerScheduleSlots[index]
                                    : ({ dateKey: "", startTime: "12:00", endTime: "13:00", customTime: false })
                                objectName: "plannerScheduleSlotRow_" + index
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                implicitHeight: 28
                                radius: 6
                                color: Appearance.colors.colLayer1

                                RowLayout {
                                    anchors.fill: parent
                                    anchors.leftMargin: 3
                                    anchors.rightMargin: 3
                                    spacing: 2

                                    RippleButton {
                                        implicitWidth: 16
                                        implicitHeight: 22
                                        Layout.preferredWidth: 16
                                        Layout.minimumWidth: 16
                                        buttonRadius: 4
                                        colBackground: "transparent"
                                        colBackgroundHover: Appearance.colors.colLayer2Hover
                                        onClicked: root.stepPlannerSlotDate(slotRowBox.index, -1)
                                        contentItem: Item {
                                            MaterialSymbol { anchors.centerIn: parent; text: "chevron_left"; iconSize: 13; color: Appearance.colors.colOnSurfaceVariant }
                                        }
                                    }

                                    StyledText {
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 36
                                        horizontalAlignment: Text.AlignHCenter
                                        elide: Text.ElideRight
                                        text: {
                                            const dt = DateSelection.localDate(slotRowBox.slotData.dateKey)
                                            return dt ? Qt.formatDate(dt, "ddd d/M") : String(slotRowBox.slotData.dateKey || "")
                                        }
                                        font.pixelSize: 10
                                        font.weight: Font.Medium
                                        color: Appearance.colors.colOnSurface
                                        MouseArea {
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            acceptedButtons: Qt.NoButton
                                            StyledToolTip { text: String(slotRowBox.slotData.dateKey || "") }
                                        }
                                    }

                                    RippleButton {
                                        implicitWidth: 16
                                        implicitHeight: 22
                                        Layout.preferredWidth: 16
                                        Layout.minimumWidth: 16
                                        buttonRadius: 4
                                        colBackground: "transparent"
                                        colBackgroundHover: Appearance.colors.colLayer2Hover
                                        onClicked: root.stepPlannerSlotDate(slotRowBox.index, 1)
                                        contentItem: Item {
                                            MaterialSymbol { anchors.centerIn: parent; text: "chevron_right"; iconSize: 13; color: Appearance.colors.colOnSurfaceVariant }
                                        }
                                    }

                                    Rectangle {
                                        objectName: "plannerSlotAllDayBadge_" + slotRowBox.index
                                        visible: root.allDay
                                        Layout.preferredWidth: slotAllDayTxt.implicitWidth + 12
                                        Layout.preferredHeight: 20
                                        radius: 5
                                        color: Appearance.colors.colLayer2

                                        StyledText {
                                            id: slotAllDayTxt
                                            anchors.centerIn: parent
                                            horizontalAlignment: Text.AlignHCenter
                                            text: Translation.tr("All day")
                                            font.pixelSize: 10
                                            font.weight: Font.Medium
                                            color: Appearance.colors.colOnSurfaceVariant
                                        }
                                    }

                                    PlannerSlotTimePill {
                                        objectName: "plannerSlotStartPill_" + slotRowBox.index
                                        inputObjectName: "plannerSlotStart_" + slotRowBox.index
                                        slotIndex: slotRowBox.index
                                        isEndField: false
                                        timeValue: String(slotRowBox.slotData.startTime || "12:00")
                                    }

                                    StyledText {
                                        visible: !root.allDay
                                        text: "–"
                                        font.pixelSize: 10
                                        color: Appearance.colors.colSubtext
                                    }

                                    PlannerSlotTimePill {
                                        objectName: "plannerSlotEndPill_" + slotRowBox.index
                                        inputObjectName: "plannerSlotEnd_" + slotRowBox.index
                                        slotIndex: slotRowBox.index
                                        isEndField: true
                                        timeValue: String(slotRowBox.slotData.endTime || "13:00")
                                    }

                                    RippleButton {
                                        objectName: "plannerSlotRemove_" + slotRowBox.index
                                        visible: root.plannerScheduleSlots.length > 1
                                        implicitWidth: 18
                                        implicitHeight: 22
                                        Layout.preferredWidth: 18
                                        Layout.minimumWidth: 18
                                        buttonRadius: 4
                                        colBackground: "transparent"
                                        colBackgroundHover: Appearance.colors.colLayer2Hover
                                        onClicked: root.removePlannerSlot(slotRowBox.index)
                                        contentItem: Item {
                                            MaterialSymbol { anchors.centerIn: parent; text: "close"; iconSize: 12; color: Appearance.colors.colOnSurfaceVariant }
                                        }
                                        StyledToolTip { text: Translation.tr("Remove this schedule") }
                                    }
                                }
                            }
                        }
                    }
                }

                RowLayout {
                    visible: !root.embeddedPresentation
                    width: parent.width - 8
                    anchors.horizontalCenter: parent.horizontalCenter
                    spacing: 8
                    MaterialSymbol {
                        text:"event_available"
                        iconSize:16
                        color:Appearance.colors.colOnSurfaceVariant
                    }
                    StyledText {
                        Layout.fillWidth:true
                        text:Translation.tr("All day")
                        color:Appearance.colors.colOnSurface
                        font.pixelSize:Appearance.font.pixelSize.small
                    }
                    StyledSwitch {
                        scale:.58
                        checked:root.allDay
                        onToggled:root.allDay=checked
                    }
                }
                RowLayout {
                    visible: !root.embeddedPresentation || root.compactEditor
                    width: parent.width-(root.compactEditor ? 8 : 0)
                    anchors.horizontalCenter:parent.horizontalCenter
                    spacing:root.compactEditor ? 6 : 8
                    ConfigTimeInput {
                        Layout.fillWidth:true
                        visible:!root.allDay
                        compact:root.compactEditor
                        icon:"schedule"
                        text:Translation.tr("Start")
                        value:root.eventTime
                        onTimeChanged:newTime=>root.eventTime=newTime
                    }
                    ConfigTimeInput {
                        Layout.fillWidth:true
                        visible:!root.allDay
                        compact:root.compactEditor
                        icon:"schedule"
                        text:Translation.tr("End")
                        value:root.eventEndTime
                        onTimeChanged:newTime=>root.eventEndTime=newTime
                    }
                }
            }

            Loader {
                id: locationFieldLoader
                active: !root.compactEditor
                visible: active
                asynchronous: false
                width: parent.width - 16
                anchors.horizontalCenter: parent.horizontalCenter
                height: active ? implicitHeight : 0
                sourceComponent: Component {
                    EventTextField {
                        id: locationField
                        objectName: "eventLocationInput"
                        width: locationFieldLoader.width
                        placeholderText: Translation.tr("Location or address (shows map & route)")
                        placeholderTextColor: Appearance.colors.colSubtext
                        color: Appearance.colors.colOnSurface
                        renderType: Text.QtRendering
                        text: root.eventLocation
                        onTextChanged: if (root.eventLocation !== text) root.eventLocation = text
                    }
                }
            }

            // Embedded Add Event uses one compact icon deck instead of
            // four labelled option sections. Fixed-size buttons keep spacing
            // predictable and avoid crowding the time controls above.
            Item {
                id: compactOptionDeck
                visible: root.compactEditor
                width: parent.width
                height: 32

                RowLayout {
                    visible: root.compactOptionGroup === ""
                    anchors.centerIn: parent
                    spacing: 8

                    Repeater {
                        model: [
                            { key: "repeat" },
                            { key: "category" },
                            { key: "priority" },
                            { key: "reminder" },
                            { key: "location" }
                        ]

                        delegate: CompactEventOptionButton {
                            required property var modelData
                            objectName: "compactEventOption_" + modelData.key
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 30
                            symbol: root.compactGroupIcon(modelData.key)
                            selectedState: modelData.key === "location" && root.eventLocation.trim().length > 0
                            tooltipText: root.compactGroupTooltip(modelData.key)
                            onClicked: root.compactOptionGroup = modelData.key
                        }
                    }
                }

                RowLayout {
                    visible: root.compactOptionGroup !== "" && root.compactOptionGroup !== "location"
                    anchors.centerIn: parent
                    spacing: 6

                    CompactEventOptionButton {
                        Layout.preferredWidth: 30
                        Layout.preferredHeight: 30
                        symbol: "arrow_back"
                        tooltipText: Translation.tr("Back")
                        onClicked: root.compactOptionGroup = ""
                    }

                    Repeater {
                        model: root.compactOptionGroup === "location"
                            ? [] : root.compactOptionsFor(root.compactOptionGroup)

                        delegate: CompactEventOptionButton {
                            required property var modelData
                            Layout.preferredWidth: 30
                            Layout.preferredHeight: 30
                            symbol: modelData.icon
                            selectedState: modelData.value
                                == root.compactGroupValue(
                                    root.compactOptionGroup)
                            tooltipText:
                                root.compactGroupTitle(
                                    root.compactOptionGroup)
                                + " · " + modelData.displayName
                            onClicked: root.setCompactOption(
                                root.compactOptionGroup,
                                modelData.value)
                        }
                    }
                }

                Loader {
                    id: compactLocationLoader
                    active: root.compactEditor && root.compactOptionGroup === "location"
                    visible: active
                    asynchronous: false
                    anchors { left: parent.left; right: parent.right; leftMargin: 4; rightMargin: 4; verticalCenter: parent.verticalCenter }
                    height: 30
                    sourceComponent: Component {
                        RowLayout {
                            spacing: 6
                            CompactEventOptionButton {
                                Layout.preferredWidth: 30
                                Layout.preferredHeight: 30
                                symbol: "arrow_back"
                                tooltipText: Translation.tr("Back")
                                onClicked: root.compactOptionGroup = ""
                            }
                            Rectangle {
                                Layout.fillWidth: true
                                Layout.preferredHeight: 30
                                radius: Appearance.rounding.small
                                color: Appearance.colors.colLayer2
                                border.width: compactLocInput.activeFocus ? 1.5 : 1
                                border.color: compactLocInput.activeFocus
                                    ? Appearance.colors.colPrimary
                                    : Qt.alpha(Appearance.colors.colOutline, 0.25)

                                TextInput {
                                    id: compactLocInput
                                    objectName: "compactEventLocationInput"
                                    anchors { fill: parent; leftMargin: 8; rightMargin: 8 }
                                    verticalAlignment: TextInput.AlignVCenter
                                    clip: true
                                    color: Appearance.colors.colOnSurface
                                    selectionColor: Appearance.colors.colPrimaryContainer
                                    selectedTextColor: Appearance.colors.colOnPrimaryContainer
                                    font.pixelSize: Appearance.font.pixelSize.small
                                    selectByMouse: true
                                    text: root.eventLocation
                                    onTextChanged: if (root.eventLocation !== text) root.eventLocation = text
                                    onAccepted: root.compactOptionGroup = ""
                                    Keys.onEscapePressed: event => {
                                        root.compactOptionGroup = ""
                                        event.accepted = true
                                    }
                                    Component.onCompleted: Qt.callLater(() => {
                                        if (compactLocationLoader.active && compactLocInput)
                                            compactLocInput.forceActiveFocus()
                                    })
                                    StyledText {
                                        anchors { left: parent.left; right: parent.right; verticalCenter: parent.verticalCenter }
                                        visible: compactLocInput.text.length === 0
                                        text: Translation.tr("Location or address…")
                                        color: Appearance.colors.colSubtext
                                        font.pixelSize: Appearance.font.pixelSize.smaller
                                        elide: Text.ElideRight
                                    }
                                }
                            }
                        }
                    }
                }
            }

                } // plannerBasics

                Column {
                    id: plannerOptions
                    width: plannerPageHost.width
                    spacing: root.plannerPresentation ? 9
                        : (root.embeddedPresentation ? editorFlickable.embeddedGap : 8)
                    readonly property color plannerCardBg: ColorUtils.tonalStep(
                        Appearance.colors.colLayer1Base,
                        Appearance.colors.colLayer1Base.hslLightness > 0.86 ? -0.022 : 0.022
                    )
                    readonly property color plannerCardBorder: Qt.alpha(Appearance.colors.colOutlineVariant, 0.28)
                    readonly property color plannerDividerColor: Qt.alpha(Appearance.colors.colOutlineVariant, 0.18)
                    y: root.plannerPresentation ? 0 : plannerBasics.implicitHeight
                    x: root.plannerPresentation && root.plannerPage===0
                        ? plannerPageHost.width : 0
                    Behavior on x {
                        enabled: root.plannerPresentation && Appearance.animationsEnabled
                        NumberAnimation {duration:230;easing.type:Easing.InOutCubic}
                    }

            // Each option module hugs its own content cleanly with a tonal
            // header, live value pill, and choice-appropriate layout.
            Item {
                id: repeatCard
                width: parent.width
                height: root.plannerPresentation
                    ? (repeatContent.implicitHeight + 22)
                    : repeatContent.implicitHeight

                Rectangle {
                    anchors.fill: parent
                    visible: root.plannerPresentation
                    radius: Appearance.rounding.normal
                    color: plannerOptions.plannerCardBg
                    border.width: 1
                    border.color: plannerOptions.plannerCardBorder
                }

                Column {
                    id: repeatContent
                    width: parent.width - (root.plannerPresentation ? 24 : 0)
                    anchors.centerIn: parent
                    spacing: root.plannerPresentation ? 8 : 8

                    PlannerOptionCardHeader {
                        visible: root.plannerPresentation
                        iconName: "repeat"
                        titleText: Translation.tr("Repeat")
                        badgeActive: root.recurrence !== "none"
                        badgeText: {
                            const names = ({
                                "none": Translation.tr("One-time"),
                                "daily": Translation.tr("Daily"),
                                "weekly": Translation.tr("Weekly"),
                                "monthly": Translation.tr("Monthly"),
                                "yearly": Translation.tr("Yearly")
                            })
                            const base = names[root.recurrence] ?? Translation.tr("One-time")
                            if (root.recurrence === "none")
                                return base
                            if (root.repeatHasDeadline && root.repeatUntilIso.length === 10) {
                                const dt = DateSelection.localDate(root.repeatUntilIso)
                                return base + " · " + (dt ? Qt.formatDate(dt, "d MMM") : root.repeatUntilIso)
                            }
                            return base + " · " + Translation.tr("No deadline")
                        }
                    }

                    Rectangle {
                        visible: root.plannerPresentation
                        width: parent.width
                        height: 1
                        color: plannerOptions.plannerDividerColor
                    }

                    EventSectionHeader {
                        visible: !root.compactEditor && !root.plannerPresentation
                        text: Translation.tr("Repeat")
                        topPadding: root.embeddedPresentation ? 6 : 16
                    }
                    WindowDialogSeparator {
                        visible: !root.compactEditor && !root.plannerPresentation
                        Layout.topMargin: -22
                    }
                    ConfigSelectionArray {
                        objectName:"plannerRepeatChoices"
                        visible: !root.compactEditor
                        anchors {
                            left: parent.left
                            right: parent.right
                            leftMargin: root.plannerPresentation ? 0 : 8
                            rightMargin: root.plannerPresentation ? 0 : 8
                        }
                        enableSettingsSearch: false
                        activeLabelOnly: false
                        heroFirstTwoByTwo: root.plannerPresentation
                        useAbyssPillShape: !root.plannerPresentation
                        customUnselectedBackground: root.plannerPresentation ? Appearance.colors.colLayer1 : "transparent"
                        customOptionRadius: root.plannerPresentation ? Appearance.rounding.small : -1
                        customVerticalPadding: root.plannerPresentation ? 7 : -1
                        optionIconSize: root.plannerPresentation ? 15 : -1
                        spacing: root.plannerPresentation ? 6 : 2
                        options: [
                            // Valid modes depend on the calendar cycle occupied
                            // by the selected days, not merely the day count.
                            { displayName: Translation.tr("Event"), icon: "event", value: "none" },
                            { displayName: Translation.tr("Daily"), icon: "today", value: "daily",
                                enabled: root.canSelectRepeat("daily") },
                            { displayName: Translation.tr("Weekly"), icon: "date_range", value: "weekly",
                                enabled: root.canSelectRepeat("weekly") },
                            { displayName: Translation.tr("Monthly"), icon: "calendar_month", value: "monthly",
                                enabled: root.canSelectRepeat("monthly") },
                            { displayName: Translation.tr("Yearly"), icon: "event_repeat", value: "yearly",
                                enabled: root.canSelectRepeat("yearly") }
                        ]
                        currentValue: root.recurrence
                        onSelected: (newValue) => root.setRepeatOption(newValue)
                    }

                    Loader {
                        id: repeatEndLoader
                        objectName: "plannerRepeatEndSection"
                        active: !root.compactEditor && root.recurrence !== "none"
                        visible: active
                        asynchronous: false
                        width: parent.width - (root.plannerPresentation ? 0 : 16)
                        anchors.horizontalCenter: parent.horizontalCenter
                        height: (active && item) ? item.implicitHeight : 0
                        sourceComponent: Component {
                            Column {
                                id: repeatEndCol
                                width: repeatEndLoader.width
                                spacing: 6

                                Rectangle {
                                    visible: root.plannerPresentation
                                    width: parent.width
                                    height: 1
                                    color: plannerOptions.plannerDividerColor
                                }

                                RowLayout {
                                    width: parent.width
                                    spacing: 6

                                    RippleButton {
                                        id: noDeadlineBtn
                                        objectName: "plannerRepeatNoDeadlineButton"
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        implicitHeight: root.plannerPresentation ? 31 : 28
                                        buttonRadius: Appearance.rounding.small
                                        toggled: !root.repeatHasDeadline
                                        colBackground: root.plannerPresentation
                                            ? Appearance.colors.colLayer1
                                            : Appearance.colors.colLayer2
                                        colBackgroundHover: Appearance.colors.colLayer2Hover
                                        colBackgroundToggled: Appearance.colors.colPrimaryContainer
                                        colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover ?? Appearance.colors.colPrimaryContainer
                                        onClicked: root.setRepeatDeadlineMode(false)
                                        contentItem: Item {
                                            readonly property color activeFg: ColorUtils.ensureReadable(
                                                Appearance.colors.colOnPrimaryContainer,
                                                Appearance.colors.colPrimaryContainer,
                                                5.0
                                            )
                                            Row {
                                                anchors.centerIn: parent
                                                spacing: 4
                                                MaterialSymbol {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: "all_inclusive"
                                                    iconSize: 13
                                                    color: noDeadlineBtn.toggled ? parent.parent.activeFg : Appearance.colors.colOnSurfaceVariant
                                                }
                                                StyledText {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: Translation.tr("No deadline")
                                                    font.pixelSize: 11
                                                    font.weight: noDeadlineBtn.toggled ? Font.DemiBold : Font.Medium
                                                    color: noDeadlineBtn.toggled ? parent.parent.activeFg : Appearance.colors.colOnSurface
                                                    elide: Text.ElideRight
                                                    width: Math.min(implicitWidth, Math.max(24, noDeadlineBtn.width - 28))
                                                }
                                            }
                                        }
                                        StyledToolTip { text: Translation.tr("Repeat indefinitely with no stop date") }
                                    }

                                    RippleButton {
                                        id: setDeadlineBtn
                                        objectName: "plannerRepeatSetDeadlineButton"
                                        Layout.fillWidth: true
                                        Layout.minimumWidth: 0
                                        implicitHeight: root.plannerPresentation ? 31 : 28
                                        buttonRadius: Appearance.rounding.small
                                        toggled: root.repeatHasDeadline
                                        colBackground: root.plannerPresentation
                                            ? Appearance.colors.colLayer1
                                            : Appearance.colors.colLayer2
                                        colBackgroundHover: Appearance.colors.colLayer2Hover
                                        colBackgroundToggled: Appearance.colors.colPrimaryContainer
                                        colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover ?? Appearance.colors.colPrimaryContainer
                                        onClicked: root.setRepeatDeadlineMode(true)
                                        contentItem: Item {
                                            readonly property color activeFg: ColorUtils.ensureReadable(
                                                Appearance.colors.colOnPrimaryContainer,
                                                Appearance.colors.colPrimaryContainer,
                                                5.0
                                            )
                                            Row {
                                                anchors.centerIn: parent
                                                spacing: 4
                                                MaterialSymbol {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: "event_busy"
                                                    iconSize: 13
                                                    color: setDeadlineBtn.toggled ? parent.parent.activeFg : Appearance.colors.colOnSurfaceVariant
                                                }
                                                StyledText {
                                                    anchors.verticalCenter: parent.verticalCenter
                                                    text: Translation.tr("Set deadline")
                                                    font.pixelSize: 11
                                                    font.weight: setDeadlineBtn.toggled ? Font.DemiBold : Font.Medium
                                                    color: setDeadlineBtn.toggled ? parent.parent.activeFg : Appearance.colors.colOnSurface
                                                    elide: Text.ElideRight
                                                    width: Math.min(implicitWidth, Math.max(24, setDeadlineBtn.width - 28))
                                                }
                                            }
                                        }
                                        StyledToolTip { text: Translation.tr("Stop repeating after a chosen date") }
                                    }
                                }

                                Rectangle {
                                    id: deadlineDateRow
                                    objectName: "plannerRepeatDeadlineRow"
                                    visible: root.repeatHasDeadline
                                    width: parent.width
                                    implicitHeight: 32
                                    radius: Appearance.rounding.small
                                    color: root.plannerPresentation
                                        ? Appearance.colors.colLayer1
                                        : Appearance.colors.colLayer2
                                    border.width: repeatDeadlineInput.activeFocus ? 1.5 : 1
                                    border.color: repeatDeadlineInput.activeFocus
                                        ? Appearance.colors.colPrimary
                                        : Qt.alpha(Appearance.colors.colOutline, 0.20)

                                    RowLayout {
                                        anchors { fill: parent; leftMargin: 4; rightMargin: 4 }
                                        spacing: 3

                                        RippleButton {
                                            objectName: "plannerRepeatDeadlinePrevButton"
                                            implicitWidth: 22
                                            implicitHeight: 24
                                            Layout.preferredWidth: 22
                                            Layout.minimumWidth: 22
                                            enabled: root.repeatUntilIso.length === 0 || !root.minRepeatDeadlineIso.length || root.repeatUntilIso > root.minRepeatDeadlineIso
                                            opacity: enabled ? 1.0 : 0.38
                                            buttonRadius: 5
                                            colBackground: "transparent"
                                            colBackgroundHover: Appearance.colors.colLayer2Hover
                                            onClicked: root.stepRepeatDeadline(-1)
                                            contentItem: Item {
                                                MaterialSymbol { anchors.centerIn: parent; text: "chevron_left"; iconSize: 14; color: Appearance.colors.colOnSurfaceVariant }
                                            }
                                            StyledToolTip { text: Translation.tr("Previous day") }
                                        }

                                        TextInput {
                                            id: repeatDeadlineInput
                                            objectName: "plannerRepeatDeadlineInput"
                                            Layout.fillWidth: true
                                            Layout.minimumWidth: 78
                                            Layout.fillHeight: true
                                            enabled: root.show || root.liquidRetaining
                                            horizontalAlignment: TextInput.AlignHCenter
                                            verticalAlignment: TextInput.AlignVCenter
                                            selectByMouse: true
                                            font.family: Appearance.font.family.numbers
                                            font.variableAxes: Appearance.font.variableAxes.numbers
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                            color: Appearance.colors.colOnSurface
                                            selectionColor: Appearance.colors.colPrimaryContainer
                                            selectedTextColor: Appearance.colors.colOnPrimaryContainer
                                            text: root.repeatUntilIso
                                            function commitDeadlineText(): void {
                                                if (!root.setRepeatUntilDate(repeatDeadlineInput.text))
                                                    repeatDeadlineInput.text = root.repeatUntilIso
                                            }
                                            onAccepted: commitDeadlineText()
                                            onEditingFinished: commitDeadlineText()
                                            Keys.onUpPressed: root.stepRepeatDeadline(1)
                                            Keys.onDownPressed: root.stepRepeatDeadline(-1)
                                            Connections {
                                                target: root
                                                function onRepeatUntilIsoChanged(): void {
                                                    if (!repeatDeadlineInput.activeFocus && repeatDeadlineInput.text !== root.repeatUntilIso)
                                                        repeatDeadlineInput.text = root.repeatUntilIso
                                                }
                                            }
                                            MouseArea {
                                                anchors.fill: parent
                                                hoverEnabled: true
                                                acceptedButtons: Qt.NoButton
                                                onWheel: wheel => {
                                                    const dy = wheel.angleDelta.y !== 0 ? wheel.angleDelta.y : wheel.pixelDelta.y
                                                    if (dy === 0) return
                                                    root.stepRepeatDeadline(dy > 0 ? 1 : -1)
                                                    wheel.accepted = true
                                                }
                                                StyledToolTip {
                                                    text: {
                                                        const dt = DateSelection.localDate(root.repeatUntilIso)
                                                        return dt ? Qt.formatDate(dt, "ddd, d MMM yyyy") : root.repeatUntilIso
                                                    }
                                                }
                                            }
                                        }

                                        RippleButton {
                                            objectName: "plannerRepeatDeadlineNextButton"
                                            implicitWidth: 22
                                            implicitHeight: 24
                                            Layout.preferredWidth: 22
                                            Layout.minimumWidth: 22
                                            buttonRadius: 5
                                            colBackground: "transparent"
                                            colBackgroundHover: Appearance.colors.colLayer2Hover
                                            onClicked: root.stepRepeatDeadline(1)
                                            contentItem: Item {
                                                MaterialSymbol { anchors.centerIn: parent; text: "chevron_right"; iconSize: 14; color: Appearance.colors.colOnSurfaceVariant }
                                            }
                                            StyledToolTip { text: Translation.tr("Next day") }
                                        }

                                        RippleButton {
                                            id: deadlineCalToggleBtn
                                            objectName: "plannerRepeatDeadlineCalendarToggle"
                                            implicitWidth: 24
                                            implicitHeight: 24
                                            Layout.preferredWidth: 24
                                            Layout.minimumWidth: 24
                                            buttonRadius: 5
                                            toggled: root.repeatDeadlineCalendarOpen
                                            colBackground: "transparent"
                                            colBackgroundHover: Appearance.colors.colLayer2Hover
                                            colBackgroundToggled: Appearance.colors.colSecondaryContainer
                                            colBackgroundToggledHover: Appearance.colors.colSecondaryContainerHover ?? Appearance.colors.colSecondaryContainer
                                            onClicked: root.repeatDeadlineCalendarOpen = !root.repeatDeadlineCalendarOpen
                                            contentItem: Item {
                                                readonly property color calActiveFg: ColorUtils.ensureReadable(
                                                    Appearance.colors.colOnSecondaryContainer,
                                                    Appearance.colors.colSecondaryContainer,
                                                    5.0
                                                )
                                                MaterialSymbol {
                                                    anchors.centerIn: parent
                                                    text: "calendar_month"
                                                    iconSize: 14
                                                    color: deadlineCalToggleBtn.toggled ? parent.calActiveFg : Appearance.colors.colPrimary
                                                }
                                            }
                                            StyledToolTip { text: Translation.tr("Pick deadline date") }
                                        }
                                    }
                                }

                                Loader {
                                    id: deadlineCalLoader
                                    objectName: "plannerRepeatDeadlineCalendarLoader"
                                    active: root.repeatHasDeadline && root.repeatDeadlineCalendarOpen
                                    visible: active
                                    asynchronous: false
                                    width: parent.width
                                    height: (active && item) ? item.implicitHeight : 0
                                    sourceComponent: Component {
                                        Rectangle {
                                            width: deadlineCalLoader.width
                                            implicitHeight: repeatDeadlinePicker.implicitHeight + 8
                                            radius: Appearance.rounding.small
                                            color: root.plannerPresentation
                                                ? Appearance.colors.colLayer1
                                                : Appearance.colors.colLayer2

                                            DatePicker {
                                                id: repeatDeadlinePicker
                                                objectName: "plannerRepeatDeadlineCalendar"
                                                compact: true
                                                anchors.horizontalCenter: parent.horizontalCenter
                                                anchors.verticalCenter: parent.verticalCenter
                                                width: Math.min(parent.width - 8, implicitWidth)
                                                selectedDate: DateSelection.localDate(root.repeatUntilIso)
                                                    || DateSelection.localDate(root.minRepeatDeadlineIso)
                                                    || new Date()
                                                Component.onCompleted: {
                                                    const d = selectedDate
                                                    const now = new Date()
                                                    monthShift = (d.getFullYear() - now.getFullYear()) * 12 + (d.getMonth() - now.getMonth())
                                                }
                                                onDateSelected: date => {
                                                    if (root.setRepeatUntilDate(date))
                                                        root.repeatDeadlineCalendarOpen = false
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }

                }
            }

            // Category: hero default ("General") + balanced 2x2 specific types.
            Item {
                id: categoryCard
                width: parent.width
                height: root.plannerPresentation
                    ? (categoryContent.implicitHeight + 22)
                    : categoryContent.implicitHeight

                Rectangle {
                    anchors.fill: parent
                    visible: root.plannerPresentation
                    radius: Appearance.rounding.normal
                    color: plannerOptions.plannerCardBg
                    border.width: 1
                    border.color: plannerOptions.plannerCardBorder
                }

                Column {
                    id: categoryContent
                    width: parent.width - (root.plannerPresentation ? 24 : 0)
                    anchors.centerIn: parent
                    spacing: root.plannerPresentation ? 8 : 8

                    PlannerOptionCardHeader {
                        visible: root.plannerPresentation
                        iconName: "sell"
                        titleText: Translation.tr("Category")
                        badgeActive: root.eventCategory !== "general"
                        badgeText: {
                            const names = ({
                                "general": Translation.tr("General"),
                                "birthday": Translation.tr("Birthday"),
                                "meeting": Translation.tr("Meeting"),
                                "deadline": Translation.tr("Deadline"),
                                "reminder": Translation.tr("Reminder")
                            })
                            return names[root.eventCategory] ?? Translation.tr("General")
                        }
                    }

                    Rectangle {
                        visible: root.plannerPresentation
                        width: parent.width
                        height: 1
                        color: plannerOptions.plannerDividerColor
                    }

                    EventSectionHeader {
                        visible: !root.compactEditor && !root.plannerPresentation
                        text: Translation.tr("Category")
                        topPadding: root.embeddedPresentation ? 6 : 16
                    }
                    WindowDialogSeparator {
                        visible: !root.compactEditor && !root.plannerPresentation
                        Layout.topMargin: -22
                    }
                    ConfigSelectionArray {
                        visible: !root.compactEditor
                        anchors {
                            left: parent.left
                            right: parent.right
                            leftMargin: root.plannerPresentation ? 0 : 8
                            rightMargin: root.plannerPresentation ? 0 : 8
                        }
                        enableSettingsSearch: false
                        activeLabelOnly: false
                        heroFirstTwoByTwo: root.plannerPresentation
                        useAbyssPillShape: !root.plannerPresentation
                        customUnselectedBackground: root.plannerPresentation ? Appearance.colors.colLayer1 : "transparent"
                        customOptionRadius: root.plannerPresentation ? Appearance.rounding.small : -1
                        customVerticalPadding: root.plannerPresentation ? 7 : -1
                        optionIconSize: root.plannerPresentation ? 15 : -1
                        spacing: root.plannerPresentation ? 6 : 2
                        options: [
                            { displayName: Translation.tr("General"), icon: "event", value: "general" },
                            { displayName: Translation.tr("Birthday"), icon: "cake", value: "birthday" },
                            { displayName: Translation.tr("Meeting"), icon: "groups", value: "meeting" },
                            { displayName: Translation.tr("Deadline"), icon: "flag", value: "deadline" },
                            { displayName: Translation.tr("Reminder"), icon: "notifications", value: "reminder" }
                        ]
                        currentValue: root.eventCategory
                        onSelected: (newValue) => { root.eventCategory = newValue }
                    }
                }
            }

            // Priority: connected 3-way horizontal segmented control.
            Item {
                id: priorityCard
                width: parent.width
                height: root.plannerPresentation
                    ? (priorityContent.implicitHeight + 22)
                    : priorityContent.implicitHeight

                Rectangle {
                    anchors.fill: parent
                    visible: root.plannerPresentation
                    radius: Appearance.rounding.normal
                    color: plannerOptions.plannerCardBg
                    border.width: 1
                    border.color: plannerOptions.plannerCardBorder
                }

                Column {
                    id: priorityContent
                    width: parent.width - (root.plannerPresentation ? 24 : 0)
                    anchors.centerIn: parent
                    spacing: root.plannerPresentation ? 8 : 8

                    PlannerOptionCardHeader {
                        visible: root.plannerPresentation
                        iconName: "flag"
                        titleText: Translation.tr("Priority")
                        badgeActive: root.eventPriority !== "normal"
                        badgeAlert: root.eventPriority === "high"
                        badgeText: {
                            const names = ({
                                "low": Translation.tr("Low"),
                                "normal": Translation.tr("Normal"),
                                "high": Translation.tr("High")
                            })
                            return names[root.eventPriority] ?? Translation.tr("Normal")
                        }
                    }

                    Rectangle {
                        visible: root.plannerPresentation
                        width: parent.width
                        height: 1
                        color: plannerOptions.plannerDividerColor
                    }

                    EventSectionHeader {
                        visible: !root.compactEditor && !root.plannerPresentation
                        text: Translation.tr("Priority")
                        topPadding: root.embeddedPresentation ? 6 : 16
                    }
                    WindowDialogSeparator {
                        visible: !root.compactEditor && !root.plannerPresentation
                        Layout.topMargin: -22
                    }
                    ConfigSelectionArray {
                        visible: !root.compactEditor
                        anchors {
                            left: parent.left
                            right: parent.right
                            leftMargin: root.plannerPresentation ? 0 : 8
                            rightMargin: root.plannerPresentation ? 0 : 8
                        }
                        enableSettingsSearch: false
                        activeLabelOnly: false
                        fillWidthSegments: root.plannerPresentation
                        useAbyssPillShape: !root.plannerPresentation
                        customUnselectedBackground: root.plannerPresentation ? Appearance.colors.colLayer1 : "transparent"
                        customVerticalPadding: root.plannerPresentation ? 7 : -1
                        optionIconSize: root.plannerPresentation ? 15 : -1
                        spacing: root.plannerPresentation ? 4 : 2
                        options: [
                            { displayName: Translation.tr("Low"), icon: "arrow_downward", value: "low" },
                            { displayName: Translation.tr("Normal"), icon: "remove", value: "normal" },
                            { displayName: Translation.tr("High"), icon: "priority_high", value: "high" }
                        ]
                        currentValue: root.eventPriority
                        onSelected: (newValue) => { root.eventPriority = newValue }
                    }
                }
            }

            // Reminder: hero "None" + 2x2 balanced lead-time tiles.
            Item {
                id: reminderCard
                width: parent.width
                height: root.plannerPresentation
                    ? (reminderContent.implicitHeight + 22)
                    : reminderContent.implicitHeight

                Rectangle {
                    anchors.fill: parent
                    visible: root.plannerPresentation
                    radius: Appearance.rounding.normal
                    color: plannerOptions.plannerCardBg
                    border.width: 1
                    border.color: plannerOptions.plannerCardBorder
                }

                Column {
                    id: reminderContent
                    width: parent.width - (root.plannerPresentation ? 24 : 0)
                    anchors.centerIn: parent
                    spacing: root.plannerPresentation ? 8 : 8

                    PlannerOptionCardHeader {
                        visible: root.plannerPresentation
                        iconName: "notifications"
                        titleText: Translation.tr("Reminder")
                        badgeActive: root.reminderMinutes > 0
                        badgeText: {
                            switch (Number(root.reminderMinutes)) {
                            case 5: return Translation.tr("5 min before")
                            case 15: return Translation.tr("15 min before")
                            case 60: return Translation.tr("1 hour before")
                            case 1440: return Translation.tr("1 day before")
                            default: return Translation.tr("Off")
                            }
                        }
                    }

                    Rectangle {
                        visible: root.plannerPresentation
                        width: parent.width
                        height: 1
                        color: plannerOptions.plannerDividerColor
                    }

                    EventSectionHeader {
                        visible: !root.compactEditor && !root.plannerPresentation
                        text: Translation.tr("Reminder")
                        topPadding: root.embeddedPresentation ? 6 : 16
                    }
                    WindowDialogSeparator {
                        visible: !root.compactEditor && !root.plannerPresentation
                        Layout.topMargin: -22
                    }
                    ConfigSelectionArray {
                        visible: !root.compactEditor
                        anchors {
                            left: parent.left
                            right: parent.right
                            leftMargin: root.plannerPresentation ? 0 : 8
                            rightMargin: root.plannerPresentation ? 0 : 8
                        }
                        enableSettingsSearch: false
                        activeLabelOnly: false
                        heroFirstTwoByTwo: root.plannerPresentation
                        useAbyssPillShape: !root.plannerPresentation
                        customUnselectedBackground: root.plannerPresentation ? Appearance.colors.colLayer1 : "transparent"
                        customOptionRadius: root.plannerPresentation ? Appearance.rounding.small : -1
                        customVerticalPadding: root.plannerPresentation ? 7 : -1
                        optionIconSize: root.plannerPresentation ? 15 : -1
                        spacing: root.plannerPresentation ? 6 : 2
                        options: [
                            { displayName: Translation.tr("None"), icon: "notifications_off", value: 0 },
                            { displayName: Translation.tr("5 min"), icon: "alarm", value: 5 },
                            { displayName: Translation.tr("15 min"), icon: "alarm", value: 15 },
                            { displayName: Translation.tr("1 hour"), icon: "alarm", value: 60 },
                            { displayName: Translation.tr("1 day"), icon: "alarm", value: 1440 }
                        ]
                        currentValue: root.reminderMinutes
                        onSelected: (newValue) => { root.reminderMinutes = newValue }
                    }
                }
            }

            // Bottom breathing room for scrollable Planner options & standalone dialog.
            Item {
                visible: !root.compactEditor
                width: 1
                height: root.plannerPresentation ? 8 : 16
            }
                } // plannerOptions
            } // plannerPageHost
        }
    }

    WindowDialogSeparator {
        visible: !root.compactEditor
        Layout.leftMargin: root._liquidDialogMode ? 0 : -Appearance.rounding.large
        Layout.rightMargin: root._liquidDialogMode ? 0 : -Appearance.rounding.large
    }

    WindowDialogButtonRow {
        // WindowDialogButtonRow defaults to -8 px horizontal margins, which
        // clips the corner buttons inside the narrow embedded Planner pane and
        // inside Abyss dialogBody's content clip. Keep the Calendar Popup and
        // standalone modal geometry unchanged.
        spacing: root.compactEditor ? 6 : 8
        Layout.fillWidth: true
        Layout.leftMargin: root.plannerPresentation ? 12 : (root.compactEditor ? 6 : (root._liquidDialogMode ? 0 : -8))
        Layout.rightMargin: root.plannerPresentation ? 12 : (root.compactEditor ? 6 : (root._liquidDialogMode ? 0 : -8))
        Layout.topMargin: root.plannerPresentation ? 6 : 0
        Layout.bottomMargin: root.plannerPresentation ? 12 : (root.compactEditor ? 2 : 0)

        DialogButton {
            visible: root.isEditing && !root.embeddedPresentation
            enabled: Events.ready
            padding: 14
            implicitHeight: 36
            buttonText: root.editingEvent?.occurrences?.length > 1
                ? Translation.tr("Delete this date") : Translation.tr("Delete")
            onClicked: {
                const isRec = (root.editingEvent?.recurrence || "none") !== "none"
                const ok = (isRec && typeof Events.deleteRecurringFrom === "function")
                    ? Events.deleteRecurringFrom(root.editingEvent.id, root.eventDate, root.editingOccurrenceIndex)
                    : Events.removeOccurrence(root.editingEvent.id, root.editingOccurrenceIndex)
                if (ok) {
                    root.resetForm()
                    root.dismiss()
                }
            }
        }

        CompactEventOptionButton {
            visible: root.embeddedPresentation && root.isEditing
            Layout.preferredWidth: root.compactEditor ? 30 : 36
            Layout.preferredHeight: root.compactEditor ? 30 : 36
            enabled: Events.ready
            symbol: "delete"
            tooltipText: root.editingEvent?.occurrences?.length > 1
                ? Translation.tr("Delete this date") : Translation.tr("Delete")
            onClicked: {
                const isRec = (root.editingEvent?.recurrence || "none") !== "none"
                const ok = (isRec && typeof Events.deleteRecurringFrom === "function")
                    ? Events.deleteRecurringFrom(root.editingEvent.id, root.eventDate, root.editingOccurrenceIndex)
                    : Events.removeOccurrence(root.editingEvent.id, root.editingOccurrenceIndex)
                if (ok) {
                    root.resetForm()
                    root.dismiss()
                }
            }
        }

        // Exactly one square navigation action is shown: forward on page
        // one, backward on page two. It does not save or discard the draft.
        CompactEventOptionButton {
            objectName: "plannerEventPageNavigation"
            visible: root.plannerPresentation
            Layout.preferredWidth: 36
            Layout.preferredHeight: 36
            symbol: root.plannerPage===0 ? "arrow_forward" : "arrow_back"
            tooltipText: root.plannerPage===0
                ? Translation.tr("Next: Event options")
                : Translation.tr("Back: Event details")
            onClicked: root.changePlannerPage(root.plannerPage===0 ? 1 : 0)
        }

        Item { Layout.fillWidth: true }

        DialogButton {
            visible: !root.embeddedPresentation
            padding: 14
            implicitHeight: 36
            buttonText: Translation.tr("Cancel")
            onClicked: {
                root.resetForm()
                root.dismiss()
            }
        }

        CompactEventOptionButton {
            visible: root.embeddedPresentation
            Layout.preferredWidth: root.compactEditor ? 30 : 36
            Layout.preferredHeight: root.compactEditor ? 30 : 36
            symbol: "close"
            tooltipText: Translation.tr("Cancel")
            onClicked: {
                root.resetForm()
                root.dismiss()
            }
        }

        DialogButton {
            visible: !root.embeddedPresentation
            padding: 14
            implicitHeight: 36
            buttonText: root.isEditing
                ? Translation.tr("Save")
                : Translation.tr("Add Event")
            enabled: Events.ready && root.eventTitle.trim() !== ""
            onClicked: {
                root.forceActiveFocus()
                if (root.saveEvent()) {
                    root.resetForm()
                    root.dismiss()
                } else if (!root.duplicatePromptHighlighted) {
                    root.editorWarning=Translation.tr("The event could not be saved. Check that it still exists.")
                }
            }
        }

        CompactEventOptionButton {
            visible: root.embeddedPresentation
            Layout.preferredWidth: root.compactEditor ? 30 : 36
            Layout.preferredHeight: root.compactEditor ? 30 : 36
            symbol: root.isEditing ? "check" : "event_available"
            selectedState: true
            tooltipText: root.isEditing
                ? Translation.tr("Save")
                : Translation.tr("Add Event")
            enabled: Events.ready && root.eventTitle.trim() !== ""
            onClicked: {
                root.forceActiveFocus()
                if (root.saveEvent()) {
                    root.resetForm()
                    root.dismiss()
                } else if (!root.duplicatePromptHighlighted) {
                    root.editorWarning=Translation.tr("The event could not be saved. Check that it still exists.")
                }
            }
        }
    }
}
