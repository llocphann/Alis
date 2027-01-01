pragma ComponentBehavior: Bound
import qs
import qs.services
import qs.modules.common
import qs.modules.common.functions
import qs.modules.common.widgets
import qs.modules.abyss.looks
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "../../dashboard/WeeklyPlannerPolicy.js" as Planner
import "EventsWindow.js" as UpcomingWindow

Item {
    id: root

    // Kept for API compatibility with older owners. Events creation/editing
    // now stays inside this widget instead of asking the owner for a dialog.
    signal openEventsDialog(var editEvent)

    property bool inlineEditorMode: false
    property var inlineEditorTarget: null
    property bool _inlineEditorActivated: false
    property date _fallbackInlineEditorDate: new Date()
    readonly property var inlineEditorDate:
        inlineEditorLoader.item ? inlineEditorLoader.item.eventDate : root._fallbackInlineEditorDate
    property int fabSize: 48
    property int fabMargins: 14
    // Shared EventsWidget keeps its historical bottom-right FAB by default.
    // Compact owners such as the Bar Calendar popup can opt into bottom-left
    // placement without changing Sidebar/other Events surfaces.
    property bool fabLeftAligned: false
    property bool showAddButton: true
    // Only ClockCalendarContent opts into a local-civil 3-day horizon.
    // Sidebar/other Events consumers retain the original upcoming view.
    property bool compactCalendarWindow: false

    // Style tokens
    readonly property color colPrimary: Appearance.angelEverywhere ? Appearance.angel.colPrimary
        : Appearance.alisEverywhere ? Appearance.alis.colPrimary : Appearance.colors.colPrimary
    readonly property color colText: Appearance.angelEverywhere ? Appearance.angel.colText
        : Appearance.alisEverywhere ? Appearance.alis.colText : Appearance.colors.colOnLayer1
    readonly property color colSubtext: Appearance.angelEverywhere ? Appearance.angel.colTextSecondary
        : Appearance.alisEverywhere ? Appearance.alis.colTextSecondary : Appearance.colors.colSubtext
    readonly property color colBadgeBg: Appearance.angelEverywhere ? ColorUtils.transparentize(Appearance.angel.colPrimary, 0.70)
        : Appearance.alisEverywhere ? Appearance.alis.colSecondaryContainer
        : Appearance.colors.colSecondaryContainer
    readonly property color colBadgeText: Appearance.angelEverywhere ? Appearance.angel.colOnPrimary
        : Appearance.alisEverywhere ? Appearance.alis.colOnSecondaryContainer
        : Appearance.colors.colOnSecondaryContainer
    readonly property color colEmptyBg: Appearance.angelEverywhere ? ColorUtils.transparentize(Appearance.angel.colPrimary, 0.85)
        : Appearance.alisEverywhere ? Appearance.alis.colLayer1
        : Appearance.auroraEverywhere ? (Appearance.aurora?.colSubSurface ?? Appearance.colors.colSecondaryContainer)
        : Appearance.colors.colSecondaryContainer

    // Stepped Abyss tonal palette for compactCalendarWindow (harmonizes with CalendarYearProgress & WeatherPopupContent)
    readonly property bool _abyss: Config.options?.panelFamily === "abyss"
    readonly property color _baseLayer: Qt.color(Appearance.colors.colLayer1Base).valid
        ? Appearance.colors.colLayer1Base
        : Appearance.colors.colLayer0Base
    readonly property bool _isDark: Qt.color(_baseLayer).hslLightness < 0.52
    readonly property real _tonalDir: Qt.color(_baseLayer).hslLightness > 0.86 ? -1 : 1
    readonly property color colCompactCard: _abyss
        ? ColorUtils.applyAlpha(
            ColorUtils.mix(
                ColorUtils.tonalStep(_baseLayer, _tonalDir * 0.024, 1.05),
                AbyssStyle.accent,
                0.92
            ),
            Math.max(0.88, AbyssStyle.cardOpacity)
        )
        : Appearance.colors.colSurfaceContainerHigh
    readonly property color colCompactChip: ColorUtils.tonalStep(
        ColorUtils.applyAlpha(colCompactCard, 1.0),
        _tonalDir * 0.036,
        1.06
    )
    readonly property color colCompactInk: _abyss
        ? ColorUtils.ensureReadable(AbyssStyle.textColor, colCompactCard, 5.5)
        : root.colText
    readonly property color colCompactMuted: _abyss
        ? ColorUtils.readableSubtext(colCompactInk, colCompactCard, 0.72)
        : root.colSubtext
    readonly property color colCompactAccent: ColorUtils.adaptAccent(
        _abyss ? AbyssStyle.accent : root.colPrimary,
        colCompactCard,
        4.5
    )

    // Trigger to force recomputation when events change
    property int _eventsTrigger: 0
    Connections {
        target: Events
        function onEventAdded(event) { root._eventsTrigger++ }
        function onEventRemoved(id) { root._eventsTrigger++ }
        function onEventUpdated(event) { root._eventsTrigger++ }
    }
    property int _externalTrigger: 0
    Connections {
        target: CalendarSync
        function onEventsUpdated() { root._externalTrigger++ }
    }

    readonly property string _todayKey: Qt.formatDate(DateTime.todayDate, "yyyy-MM-dd")

    // Merged events: local + external, sorted by date
    readonly property var mergedEvents: {
        const _t = root._eventsTrigger
        const _t2 = root._externalTrigger
        const _d = root._todayKey
        return _buildMergedEvents()
    }

    function _buildMergedEvents(): var {
        const now = new Date()
        if (root.compactCalendarWindow)
            return UpcomingWindow.threeDayEvents(Events.list, CalendarSync.events,
                DateTime.minuteDate, Planner.project)
        const all = []
        const localEvents = Events.getUpcomingEvents(30)
        for (const e of localEvents) {
            all.push(Object.assign({}, e, {
                _source: "local"
            }))
        }

        // Get external events for the next 30 days, skip past ones
        const startDay = new Date(now)
        startDay.setHours(0, 0, 0, 0)
        const dates = []
        for (let i = 0; i < 30; i++) {
            const d = new Date(startDay)
            d.setDate(d.getDate() + i)
            dates.push(d)
        }
        const externalBuckets = CalendarSync._getEventBucketsForDates(dates)
        for (let i = 0; i < externalBuckets.length; i++) {
            const dayEvents = externalBuckets[i] || []
            for (const e of dayEvents) {
                const evtTime = new Date(e.startDate || e.dateTime)
                if (evtTime < now && !(e.allDay && evtTime >= startDay)) continue
                all.push(Object.assign({}, e, {
                    _source: "external",
                    dateTime: e.startDate || e.dateTime,
                    category: "general",
                    priority: "normal"
                }))
            }
        }

        all.sort((a, b) => {
            const da = new Date(a.dateTime || a.startDate)
            const db = new Date(b.dateTime || b.startDate)
            return da - db
        })
        return all
    }

    readonly property int upcomingCount: {
        const _t = root._eventsTrigger
        const _t2 = root._externalTrigger
        return root.mergedEvents.length
    }

    readonly property var threeDayHorizon: {
        const base = DateTime.todayDate
        const list = root.mergedEvents
        const items = []
        for (let offset = 0; offset < 3; ++offset) {
            const d = new Date(base.getFullYear(), base.getMonth(), base.getDate() + offset, 12, 0, 0, 0)
            let count = 0
            let firstIdx = -1
            for (let i = 0; i < list.length; ++i) {
                if (Number(list[i]?._dayOffset) === offset) {
                    if (firstIdx < 0) firstIdx = i
                    count++
                }
            }
            items.push({
                offset: offset,
                date: d,
                dayNum: String(d.getDate()),
                label: offset === 0 ? Translation.tr("Today")
                    : offset === 1 ? Translation.tr("Tomorrow")
                    : Translation.tr("Day after"),
                count: count,
                firstIndex: firstIdx
            })
        }
        return items
    }

    function scrollToDayOffset(offset): void {
        const entry = root.threeDayHorizon[offset]
        if (!entry) return
        if (entry.firstIndex < 0) {
            root.openInlineEditor(entry.date)
            return
        }
        const targetItem = eventsRepeater.itemAt(entry.firstIndex)
        if (!targetItem || !eventsFlickable) return
        const maxY = Math.max(0, eventsFlickable.contentHeight - eventsFlickable.height)
        eventsFlickable.contentY = Math.max(0, Math.min(maxY, targetItem.y))
    }

    function _ensureInlineEditor(): var {
        if (!root._inlineEditorActivated)
            root._inlineEditorActivated = true
        return inlineEditorLoader.item
    }

    function openInlineEditor(editEvent): void {
        root.inlineEditorTarget = editEvent
        const editor = root._ensureInlineEditor()
        if (!editor)
            return
        if (editEvent instanceof Date) {
            editor.resetForm()
            editor.eventDate = new Date(editEvent)
        } else if (editEvent) {
            editor.loadEvent(editEvent)
        } else {
            editor.resetForm()
        }
        root.inlineEditorMode = true
        editor.focusEditor()
    }

    function closeInlineEditor(): void {
        root.inlineEditorMode = false
        root.inlineEditorTarget = null
    }

    function setInlineEditorDate(date): void {
        const parsed = new Date(date)
        if (!isNaN(parsed.getTime())) {
            root._fallbackInlineEditorDate = parsed
            const editor = root._ensureInlineEditor()
            if (editor)
                editor.eventDate = parsed
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        visible: !root.inlineEditorMode

        // Header with upcoming count (+ 3-day horizon pulse & quick-add in compact Calendar Popup)
        RowLayout {
            id: eventsHeaderRow
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            Layout.leftMargin: root.compactCalendarWindow ? 8 : 12
            Layout.rightMargin: root.compactCalendarWindow ? 8 : 12
            Layout.topMargin: root.compactCalendarWindow ? 8 : 12
            Layout.bottomMargin: root.compactCalendarWindow ? 6 : 12
            spacing: root.compactCalendarWindow ? 6 : 8

            MaterialSymbol {
                visible: !root.compactCalendarWindow
                text: "event_upcoming"
                iconSize: 20
                fill: 1
                color: root.colPrimary
            }

            Rectangle {
                visible: root.compactCalendarWindow
                Layout.alignment: Qt.AlignVCenter
                Layout.preferredWidth: 3
                Layout.preferredHeight: 13
                radius: 1.5
                color: root.colCompactAccent
            }

            StyledText {
                id: eventsTitleText
                Layout.fillWidth: !root.compactCalendarWindow
                Layout.minimumWidth: 0
                Layout.alignment: Qt.AlignVCenter
                text: Translation.tr("Events")
                font.pixelSize: Appearance.font.pixelSize.small
                font.weight: root.compactCalendarWindow ? Font.DemiBold : Font.Medium
                color: root.compactCalendarWindow ? root.colCompactInk : root.colText
                elide: Text.ElideRight
            }

            Rectangle {
                id: countBadge
                visible: root.upcomingCount > 0
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: Math.max(root.compactCalendarWindow ? 18 : 20, countText.implicitWidth + (root.compactCalendarWindow ? 8 : 10))
                implicitHeight: Math.max(root.compactCalendarWindow ? 18 : 20, countText.implicitHeight + 4)
                radius: height / 2
                color: root.compactCalendarWindow
                    ? ColorUtils.applyAlpha(root.colCompactAccent, root._isDark ? 0.18 : 0.14)
                    : root.colBadgeBg

                StyledText {
                    id: countText
                    anchors.centerIn: parent
                    text: root.upcomingCount
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.Bold
                    font.family: Appearance.font.family.numbers
                    font.features: ({ "tnum": 1 })
                    color: root.compactCalendarWindow ? root.colCompactAccent : root.colBadgeText
                }
            }

            Item {
                visible: root.compactCalendarWindow
                Layout.fillWidth: true
                Layout.minimumWidth: 2
            }

            // Creative 3-day civil horizon cadence strip (Calendar Popup only; yields cleanly before squeezing header controls)
            Rectangle {
                id: horizonStrip
                objectName: "calendarEventsHorizonStrip"
                readonly property real _requiredHeaderWidth: 3 + 6
                    + eventsTitleText.implicitWidth
                    + (root.upcomingCount > 0 ? (countBadge.implicitWidth + 6) : 0)
                    + (horizonRow.implicitWidth + 6)
                    + (compactQuickAddBtn.visible ? (compactQuickAddBtn.implicitWidth + 6) : 0)
                    + 14
                visible: root.compactCalendarWindow && eventsHeaderRow.width >= _requiredHeaderWidth
                Layout.alignment: Qt.AlignVCenter
                implicitWidth: horizonRow.implicitWidth + 6
                implicitHeight: Math.max(22, horizonRow.implicitHeight + 4)
                radius: implicitHeight / 2
                color: root.colCompactCard

                Row {
                    id: horizonRow
                    anchors.centerIn: parent
                    spacing: 2

                    Repeater {
                        model: root.threeDayHorizon

                        delegate: Rectangle {
                            id: dayChip
                            objectName: "calendarEventsHorizonDay"
                            required property var modelData
                            readonly property bool hasEvents: modelData.count > 0
                            readonly property bool isTodayChip: modelData.offset === 0
                            implicitWidth: Math.max(24, dayChipContent.implicitWidth + 10)
                            implicitHeight: Math.max(18, dayChipContent.implicitHeight + 4)
                            radius: implicitHeight / 2
                            color: dayChipMouse.containsMouse
                                ? root.colCompactChip
                                : (hasEvents
                                    ? ColorUtils.applyAlpha(root.colCompactAccent, isTodayChip ? (root._isDark ? 0.22 : 0.18) : (root._isDark ? 0.12 : 0.10))
                                    : "transparent")

                            Row {
                                id: dayChipContent
                                anchors.centerIn: parent
                                spacing: 3

                                StyledText {
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: dayChip.modelData.dayNum
                                    color: dayChip.hasEvents || dayChip.isTodayChip
                                        ? (dayChip.hasEvents ? root.colCompactAccent : root.colCompactInk)
                                        : root.colCompactMuted
                                    font {
                                        pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                                        weight: dayChip.hasEvents || dayChip.isTodayChip ? Font.DemiBold : Font.Medium
                                        family: Appearance.font.family.numbers
                                        features: ({ "tnum": 1 })
                                    }
                                }

                                Row {
                                    visible: dayChip.hasEvents
                                    anchors.verticalCenter: parent.verticalCenter
                                    spacing: 1.5

                                    Repeater {
                                        model: Math.min(3, dayChip.modelData.count)
                                        delegate: Rectangle {
                                            width: 3
                                            height: 3
                                            radius: 1.5
                                            color: root.colCompactAccent
                                        }
                                    }
                                }
                            }

                            MouseArea {
                                id: dayChipMouse
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: root.scrollToDayOffset(dayChip.modelData.offset)
                            }

                            StyledToolTip {
                                useParentHover: false
                                externalHoverState: dayChipMouse.containsMouse
                                externalPressedState: dayChipMouse.pressed
                                text: dayChip.hasEvents
                                    ? (dayChip.modelData.label + " · " + dayChip.modelData.count + " "
                                        + (dayChip.modelData.count === 1 ? Translation.tr("event") : Translation.tr("events")))
                                    : (dayChip.modelData.label + " · " + Translation.tr("Clear"))
                            }
                        }
                    }
                }
            }

            // Compact circular quick-add trigger (Calendar Popup replaces intrusive FAB)
            RippleButton {
                id: compactQuickAddBtn
                objectName: "calendarEventsQuickAddBtn"
                visible: root.compactCalendarWindow && !root.showAddButton
                Layout.alignment: Qt.AlignVCenter
                Layout.fillWidth: false
                implicitWidth: Math.max(22, Math.round(22 * Math.min(1.25, Appearance.fontSizeScale)))
                implicitHeight: implicitWidth
                buttonRadius: implicitWidth / 2
                colBackground: root.colCompactCard
                colBackgroundHover: root.colCompactChip
                onClicked: root.openInlineEditor(DateTime.todayDate)
                Accessible.name: Translation.tr("Add event")

                contentItem: Item {
                    MaterialSymbol {
                        anchors.centerIn: parent
                        text: "add"
                        iconSize: 14
                        color: root.colCompactAccent
                    }
                }

                StyledToolTip {
                    text: Translation.tr("Add event")
                }
            }
        }

        // Events list (with smooth edge fade in compact Calendar Popup)
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

        Flickable {
            id: eventsFlickable
            anchors.fill: parent
            contentHeight: eventsColumn.implicitHeight + (root.compactCalendarWindow ? 6 : 0)
            clip: true

            ScrollBar.vertical: ScrollBar {
                // Calendar's narrow Events pane has no visible scroll chrome;
                // the Flickable keeps wheel/touchpad/touch/keyboard scrolling.
                policy: root.compactCalendarWindow
                    ? ScrollBar.AlwaysOff : ScrollBar.AsNeeded
            }

            ColumnLayout {
                id: eventsColumn
                width: parent.width
                spacing: root.compactCalendarWindow ? 4 : 8

                // Merged events
                Repeater {
                    id: eventsRepeater
                    model: root.mergedEvents

                    delegate: ColumnLayout {
                        required property int index
                        required property var modelData
                        Layout.fillWidth: true
                        spacing: root.compactCalendarWindow ? 3 : 4

                        // Sculpted temporal day chapter rail (Calendar Popup only)
                        RowLayout {
                            visible: root.compactCalendarWindow && modelData._showDayHeader
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.leftMargin: 8
                            Layout.rightMargin: 8
                            Layout.topMargin: index === 0 ? 2 : 6
                            Layout.bottomMargin: 1
                            spacing: 6

                            // Temporal beacon dot (glowing core for Today, crisp ring for upcoming)
                            Item {
                                Layout.alignment: Qt.AlignVCenter
                                Layout.preferredWidth: 8
                                Layout.preferredHeight: 8

                                Rectangle {
                                    visible: modelData._dayOffset === 0
                                    anchors.centerIn: parent
                                    width: 8
                                    height: 8
                                    radius: 4
                                    color: ColorUtils.applyAlpha(root.colCompactAccent, 0.24)
                                }

                                Rectangle {
                                    anchors.centerIn: parent
                                    width: modelData._dayOffset === 0 ? 4.5 : 5
                                    height: modelData._dayOffset === 0 ? 4.5 : 5
                                    radius: width / 2
                                    color: modelData._dayOffset === 0 ? root.colCompactAccent : "transparent"
                                    border.width: modelData._dayOffset === 0 ? 0 : 1.2
                                    border.color: ColorUtils.applyAlpha(root.colCompactMuted, 0.75)
                                }
                            }

                            StyledText {
                                Layout.alignment: Qt.AlignVCenter
                                text: modelData._dayOffset === 0 ? Translation.tr("Today")
                                    : modelData._dayOffset === 1 ? Translation.tr("Tomorrow")
                                    : Translation.tr("Day after")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.DemiBold
                                font.letterSpacing: 0.4
                                color: modelData._dayOffset === 0 ? root.colCompactAccent : root.colCompactMuted
                            }

                            StyledText {
                                visible: modelData._groupDate !== undefined
                                Layout.alignment: Qt.AlignVCenter
                                text: modelData._groupDate
                                    ? Qt.locale().toString(
                                        modelData._groupDate instanceof Date
                                            ? modelData._groupDate
                                            : new Date(modelData._groupDate),
                                        "MMM d")
                                    : ""
                                font {
                                    pixelSize: Math.max(9, Appearance.font.pixelSize.smallest - 1)
                                    weight: Font.Medium
                                    family: Appearance.font.family.numbers
                                    features: ({ "tnum": 1 })
                                }
                                color: root.colCompactMuted
                                opacity: 0.78
                            }

                            Rectangle {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 8
                                Layout.alignment: Qt.AlignVCenter
                                height: 1
                                color: ColorUtils.applyAlpha(root.colCompactInk, 0.10)
                            }
                        }

                        EventCard {
                            Layout.fillWidth: true
                            Layout.leftMargin: root.compactCalendarWindow ? 6 : 8
                            Layout.rightMargin: root.compactCalendarWindow ? 6 : 8
                            Layout.topMargin: root.compactCalendarWindow ? 1 : 4
                            Layout.bottomMargin: root.compactCalendarWindow ? 1 : 4
                            compactPresentation: root.compactCalendarWindow
                            event: modelData
                            isExternal: (modelData?._source ?? "local") === "external"
                            onRemoveClicked: {
                                if (!isExternal) {
                                    const source = modelData._canonicalEvent ?? modelData
                                    const isRec = (source?.recurrence || "none") !== "none"
                                    if (isRec && typeof Events.deleteRecurringFrom === "function") {
                                        Events.deleteRecurringFrom(modelData.id,
                                            modelData.startDate || modelData.dateTime,
                                            source._editOccurrenceIndex ?? 0)
                                    } else {
                                        Events.removeOccurrence(modelData.id,
                                            source._editOccurrenceIndex ?? 0)
                                    }
                                }
                            }
                            onEditClicked: evt => {
                                if (!isExternal) root.openInlineEditor(
                                    modelData._canonicalEvent ?? evt)
                            }
                        }
                    }
                }

                // Empty state
                Item {
                    id: emptyState
                    Layout.fillWidth: true
                    Layout.preferredHeight: root.compactCalendarWindow
                        ? Math.max(150, eventsFlickable.height - 6)
                        : 200
                    visible: root.mergedEvents.length === 0

                    // Modern compact horizon empty state for Calendar Popup
                    ColumnLayout {
                        visible: root.compactCalendarWindow
                        anchors.centerIn: parent
                        spacing: 8
                        width: Math.max(120, parent.width - 24)

                        Canvas {
                            id: calmHorizonCanvas
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredWidth: 68
                            Layout.preferredHeight: 34
                            renderTarget: Canvas.Image
                            antialiasing: true

                            function repaint(): void {
                                if (visible && available && width > 0 && height > 0)
                                    requestPaint()
                            }
                            onVisibleChanged: repaint()
                            onAvailableChanged: repaint()
                            onWidthChanged: repaint()
                            onHeightChanged: repaint()

                            Connections {
                                target: root
                                function onColCompactAccentChanged(): void { calmHorizonCanvas.repaint() }
                                function onColCompactInkChanged(): void { calmHorizonCanvas.repaint() }
                                function onColCompactCardChanged(): void { calmHorizonCanvas.repaint() }
                                function on_IsDarkChanged(): void { calmHorizonCanvas.repaint() }
                            }

                            onPaint: {
                                const ctx = getContext("2d")
                                if (!ctx || width <= 8 || height <= 8) return
                                ctx.clearRect(0, 0, width, height)

                                const cx = width * 0.5
                                // Soft accent horizon arc
                                ctx.strokeStyle = ColorUtils.applyAlpha(root.colCompactAccent, 0.24).toString()
                                ctx.lineWidth = 1.4
                                ctx.lineCap = "round"
                                ctx.beginPath()
                                ctx.arc(cx, 25, 19, Math.PI * 1.12, Math.PI * 1.88, false)
                                ctx.stroke()

                                // Three calm stepped day capsules
                                const caps = [
                                    { x: cx - 24, w: 14, a: 0.72 },
                                    { x: cx - 7,  w: 14, a: 0.36 },
                                    { x: cx + 10, w: 14, a: 0.20 }
                                ]
                                for (let i = 0; i < caps.length; ++i) {
                                    const c = caps[i]
                                    const cy = 24
                                    const ch = 5
                                    const cr = 2.5
                                    ctx.fillStyle = ColorUtils.applyAlpha(
                                        i === 0 ? root.colCompactAccent : root.colCompactInk,
                                        c.a
                                    ).toString()
                                    ctx.beginPath()
                                    ctx.moveTo(c.x + cr, cy)
                                    ctx.lineTo(c.x + c.w - cr, cy)
                                    ctx.arcTo(c.x + c.w, cy, c.x + c.w, cy + cr, cr)
                                    ctx.arcTo(c.x + c.w, cy + ch, c.x + c.w - cr, cy + ch, cr)
                                    ctx.lineTo(c.x + cr, cy + ch)
                                    ctx.arcTo(c.x, cy + ch, c.x, cy + cr, cr)
                                    ctx.arcTo(c.x, cy, c.x + cr, cy, cr)
                                    ctx.closePath()
                                    ctx.fill()
                                }

                                // Crisp centered celestial check sparkle above horizon
                                ctx.fillStyle = ColorUtils.applyAlpha(root.colCompactAccent, 0.16).toString()
                                ctx.beginPath()
                                ctx.arc(cx, 11.5, 8.5, 0, Math.PI * 2)
                                ctx.fill()

                                ctx.strokeStyle = root.colCompactAccent.toString()
                                ctx.lineWidth = 1.7
                                ctx.lineCap = "round"
                                ctx.lineJoin = "round"
                                ctx.beginPath()
                                ctx.moveTo(cx - 3.6, 11.7)
                                ctx.lineTo(cx - 1.0, 14.3)
                                ctx.lineTo(cx + 4.0, 9.0)
                                ctx.stroke()
                            }
                        }

                        StyledText {
                            objectName: "calendarEventsEmptyTitle"
                            Layout.alignment: Qt.AlignHCenter
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            text: Translation.tr("Clear next 3 days")
                            font.pixelSize: Appearance.font.pixelSize.small
                            font.weight: Font.DemiBold
                            color: root.colCompactInk
                            elide: Text.ElideRight
                        }

                        RippleButton {
                            objectName: "calendarEventsEmptyAddBtn"
                            Layout.alignment: Qt.AlignHCenter
                            implicitHeight: Math.max(26, emptyAddRow.implicitHeight + 10)
                            implicitWidth: emptyAddRow.implicitWidth + 18
                            buttonRadius: implicitHeight / 2
                            colBackground: root.colCompactCard
                            colBackgroundHover: root.colCompactChip
                            onClicked: root.openInlineEditor(DateTime.todayDate)

                            contentItem: Item {
                                Row {
                                    id: emptyAddRow
                                    anchors.centerIn: parent
                                    spacing: 4

                                    MaterialSymbol {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: "add"
                                        iconSize: 13
                                        color: root.colCompactAccent
                                    }

                                    StyledText {
                                        anchors.verticalCenter: parent.verticalCenter
                                        text: Translation.tr("Add event")
                                        font.pixelSize: Appearance.font.pixelSize.smallest
                                        font.weight: Font.DemiBold
                                        color: root.colCompactInk
                                    }
                                }
                            }
                        }
                    }

                    // Legacy non-compact empty state for Sidebar owners
                    ColumnLayout {
                        visible: !root.compactCalendarWindow
                        anchors.centerIn: parent
                        spacing: 12
                        width: parent.width - 32

                        Item {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.preferredWidth: 48
                            Layout.preferredHeight: 48

                            MaterialSymbol {
                                // Bgless empty state: just the colored, breathing glyph — no grey blob.
                                anchors.centerIn: parent
                                text: "event_available"
                                iconSize: 32
                                fill: 0
                                color: root.colPrimary

                                SequentialAnimation on opacity {
                                    running: emptyState.visible && !root.compactCalendarWindow && GlobalStates.sidebarRightOpen && Appearance.animationsEnabled
                                    loops: Animation.Infinite
                                    NumberAnimation { to: 0.5; duration: 2000; easing.type: Easing.InOutSine }
                                    NumberAnimation { to: 1.0; duration: 2000; easing.type: Easing.InOutSine }
                                }
                            }
                        }

                        StyledText {
                            Layout.alignment: Qt.AlignHCenter
                            text: Translation.tr("No upcoming events")
                            font.pixelSize: Appearance.font.pixelSize.normal
                            font.weight: Font.Medium
                            color: root.colText
                        }

                        StyledText {
                            Layout.alignment: Qt.AlignHCenter
                            Layout.fillWidth: true
                            horizontalAlignment: Text.AlignHCenter
                            text: root.showAddButton
                                ? Translation.tr("Tap + to add your first event")
                                : Translation.tr("Select a day in the Calendar to add an event")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            color: root.colSubtext
                            wrapMode: Text.WordWrap
                        }
                    }
                }
            }
        }

        ScrollEdgeFade {
            visible: root.compactCalendarWindow && (!root._abyss || AbyssStyle.surfaceOpacity >= 0.45)
            target: eventsFlickable
            fadeSize: 18
            color: ColorUtils.applyAlpha(
                root._abyss ? AbyssStyle.surfaceDeep : Appearance.colors.colLayer0,
                root._abyss ? Math.min(0.94, AbyssStyle.surfaceOpacity) : 0.92
            )
        }
        }
    }

    // The editor occupies exactly the same item as the Events list. Switching
    // modes never changes the parent/tab geometry. Lazy-loaded on first edit so
    // cold-opening the Calendar popup never compiles/instantiates EventsDialog.
    Loader {
        id: inlineEditorLoader
        anchors.fill: parent
        active: root._inlineEditorActivated || root.inlineEditorMode
        visible: root.inlineEditorMode
        sourceComponent: EventsDialog {
            id: inlineEditor
            anchors.fill: parent
            show: root.inlineEditorMode
            embeddedPresentation: true
            hideEmbeddedScrollBar: root.compactCalendarWindow
            embeddedBackgroundColor: "transparent"
            backgroundHeight: -1
            visible: root.inlineEditorMode
            onDismiss: root.closeInlineEditor()
        }
    }

    // FAB to add event
    StyledRectangularShadow {
        target: fabButton
        visible: root.showAddButton && !root.inlineEditorMode
        radius: fabButton.buttonRadius
        blur: 0.6 * Appearance.sizes.elevationMargin
    }

    FloatingActionButton {
        id: fabButton
        visible: root.showAddButton && !root.inlineEditorMode
        anchors.left: root.fabLeftAligned ? parent.left : undefined
        anchors.right: root.fabLeftAligned ? undefined : parent.right
        anchors.bottom: parent.bottom
        anchors.leftMargin: root.fabLeftAligned ? root.fabMargins : 0
        anchors.rightMargin: root.fabLeftAligned ? 0 : root.fabMargins
        anchors.bottomMargin: root.fabMargins
        iconText: "add"
        buttonText: Translation.tr("Add event")
        baseSize: root.fabSize
        onClicked: root.openInlineEditor(null)
    }
}
