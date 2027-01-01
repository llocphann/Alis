pragma ComponentBehavior: Bound

import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import qs.modules.sidebarRight.events
import qs.services
import QtQuick
import QtQuick.Layouts

Item {
    id: root

    signal eventEditorRequested(var event)
    signal eventDateSelected(var date)

    property int monthShift: 0
    property bool eventDateSelectionEnabled: false
    property var selectedEventDate: null
    readonly property date today: DateTime.todayDate
    readonly property var locale: Qt.locale()
    readonly property date viewingDate: new Date(
        root.today.getFullYear(),
        root.today.getMonth() + root.monthShift,
        1
    )
    readonly property bool eventEditorActive: eventsPane.inlineEditorMode
    readonly property int maxEventDots: Math.max(0, Math.min(3,
        Number(Config.options?.calendar?.maxEventDots ?? 3)))
    readonly property int firstDayOfWeek: {
        const cfg = Number(Config.options?.calendar?.firstDayOfWeek ?? -1)
        if (cfg === 0 || cfg === 1) return cfg
        return (root.locale?.firstDayOfWeek ?? Qt.locale().firstDayOfWeek) % 7
    }
    property int _localEventRevision: 0
    property int _externalEventRevision: 0

    Connections {
        target: Events
        function onEventAdded(event) { root._localEventRevision++ }
        function onEventUpdated(event) { root._localEventRevision++ }
        function onEventRemoved(id) { root._localEventRevision++ }
        function onReadyChanged() { root._localEventRevision++ }
    }
    Connections {
        target: CalendarSync
        function onEventsUpdated() { root._externalEventRevision++ }
    }

    function closeEventEditor(): void {
        if (eventsPane.inlineEditorMode)
            eventsPane.closeInlineEditor()
    }

    readonly property var calendarCells: {
        // Invalidate when the shared local/external stores notify changes.
        root._localEventRevision
        root._externalEventRevision
        const year = root.viewingDate.getFullYear()
        const month = root.viewingDate.getMonth()
        const first = new Date(year, month, 1)
        const fdowOffset = (first.getDay() - root.firstDayOfWeek + 7) % 7
        const start = new Date(year, month, 1 - fdowOffset)
        const cells = []

        for (let i = 0; i < 42; ++i) {
            const d = new Date(start)
            d.setDate(start.getDate() + i)
            // Include fired/historic Agenda slots in month indicators.
            const local = Events.getAllEventOccurrencesForDate(d)
            const external = CalendarSync.getEventsForDate(d) || []
            // One color per EVENT, not per distinct event source.
            const colors = local.map(() => Appearance.colors.colPrimary)
                .concat(external.map(evt => evt.sourceColor
                    || Appearance.colors.colPrimary))
            cells.push({
                date: d,
                day: d.getDate(),
                currentMonth: d.getMonth() === month && d.getFullYear() === year,
                today: root.sameDay(d, root.today),
                eventCount: local.length + external.length,
                eventColors: colors,
            })
        }
        return cells
    }

    property bool verticalLayout: false
    readonly property bool _abyss: Config.options?.panelFamily === "abyss"
    readonly property color _baseLayer: Qt.color(Appearance.colors.colLayer1Base).valid
        ? Appearance.colors.colLayer1Base
        : Appearance.colors.colLayer0Base
    readonly property bool _isDark: Qt.color(_baseLayer).hslLightness < 0.52
    readonly property color _separatorAccent: ColorUtils.adaptAccent(
        _abyss ? AbyssStyle.accent : Appearance.colors.colPrimary,
        _baseLayer,
        4.5
    )
    readonly property color _separatorInk: _abyss
        ? ColorUtils.ensureReadable(AbyssStyle.textColor, _baseLayer, 5.5)
        : Appearance.colors.colOnSurface
    // Match EventCard's 6px inner side margin on the month pane so the visual
    // gutter on both sides of calendarPaneDivider is symmetric (18px | 1px | 18px).
    readonly property real paneWidth:
        Math.max(292, monthView.implicitWidth)
    readonly property real monthPaneWidth: monthView.implicitWidth + 12
    readonly property real verticalEventsHeight: 236
    implicitWidth: root.verticalLayout ? root.paneWidth : (root.paneWidth + 25 + root.monthPaneWidth)
    implicitHeight: root.verticalLayout
        ? (monthColumn.implicitHeight + 22 + root.verticalEventsHeight)
        : monthColumn.implicitHeight

    function sameDay(a, b): bool {
        return a.getFullYear() === b.getFullYear()
            && a.getMonth() === b.getMonth()
            && a.getDate() === b.getDate()
    }

    Item {
        id: calendarLayoutHost
        anchors.fill: parent
        readonly property real horizontalEventsWidth:
            Math.max(root.paneWidth, width - root.monthPaneWidth - 25)

        EventsWidget {
            id: eventsPane
            x: 0
            y: root.verticalLayout ? (monthViewHost.height + 16) : 0
            width: root.verticalLayout ? parent.width : calendarLayoutHost.horizontalEventsWidth
            height: root.verticalLayout
                ? Math.max(160, parent.height - y)
                : parent.height
            // Calendar popup-specific FAB treatment: smaller and tucked into
            // the popup's bottom-left corner. Other EventsWidget owners keep
            // the shared bottom-right default.
            fabSize: 36
            fabMargins: 10
            fabLeftAligned: true
            compactCalendarWindow: true
            showAddButton: false
        }

        PopupPaneSeparator {
            id: calendarPaneDivider
            objectName: "calendarPaneDivider"
            horizontal: root.verticalLayout
            variant: "calendar"
            accentColor: root._separatorAccent
            inkColor: root._separatorInk
            darkMode: root._isDark
            x: root.verticalLayout ? 18 : (eventsPane.width + 12)
            y: root.verticalLayout
                ? (monthViewHost.height + 10)
                : Math.round((parent.height - height) / 2)
            width: root.verticalLayout
                ? (parent.width > 24 ? Math.max(Math.min(120, parent.width - 24), parent.width - 36) : 0)
                : 1
            height: root.verticalLayout
                ? 1
                : (parent.height > 24 ? Math.max(Math.min(120, parent.height - 16), parent.height - 48) : 0)
        }

        Item {
            id: monthViewHost
            x: root.verticalLayout ? 0 : (eventsPane.width + 25)
            y: 0
            width: root.verticalLayout
                ? parent.width
                : Math.max(root.monthPaneWidth, parent.width - x)
            height: root.verticalLayout
                ? (monthColumn.implicitHeight + 6)
                : parent.height

            ColumnLayout {
                id: monthColumn
                anchors.horizontalCenter: parent.horizontalCenter
                anchors.verticalCenter: parent.verticalCenter
                spacing: 6

                NexusMonthCalendar {
                    id: monthView
                    objectName: "calendarMonthView"
                    Layout.alignment: Qt.AlignHCenter
                    viewingDate: root.viewingDate
                    today: root.today
                    locale: root.locale
                    firstDayOfWeek: root.firstDayOfWeek
                    calendarCells: root.calendarCells
                    showEventDots: root.maxEventDots > 0
                    countedEventDots: true
                    maxEventDots: root.maxEventDots
                    selectedDate: eventsPane.inlineEditorMode
                        ? eventsPane.inlineEditorDate
                        : root.selectedEventDate
                    interactiveDays: true
                    onPreviousMonthRequested: root.monthShift--
                    onNextMonthRequested: root.monthShift++
                    onTodayRequested: root.monthShift = 0
                    onDayActivated: date => {
                        if (eventsPane.inlineEditorMode)
                            eventsPane.setInlineEditorDate(date)
                        else {
                            eventsPane.openInlineEditor(date)
                            root.eventDateSelected(date)
                        }
                    }
                }

                CalendarYearProgress {
                    id: yearProgress
                    Layout.alignment: Qt.AlignHCenter
                    Layout.preferredWidth: monthView.implicitWidth
                    today: root.today
                    now: DateTime.minuteDate
                    viewingDate: root.viewingDate
                    locale: root.locale
                    onMonthSelected: monthIndex => {
                        root.monthShift = monthIndex - root.today.getMonth()
                    }
                }
            }
        }
    }
}
