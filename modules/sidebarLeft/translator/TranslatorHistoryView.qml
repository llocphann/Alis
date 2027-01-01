pragma ComponentBehavior: Bound

import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import Quickshell
import "TranslatorLanguages.js" as LangCatalog

Item {
    id: root

    property var entries: []
    property bool abyssMode: false
    property bool undoAvailable: false
    property string filterText: ""
    property bool pinnedOnly: false
    property bool clearConfirmActive: false
    property int _clockTick: 0

    signal entrySelected(var entry)
    signal entryDeleteRequested(string entryId)
    signal entryPinToggled(string entryId)
    signal clearAllRequested()
    signal undoClearRequested()
    signal closeRequested()

    readonly property color colTonalBase: ColorUtils.applyAlpha(
        Qt.color(Appearance.colors.colLayer1Base).valid
            ? Appearance.colors.colLayer1Base
            : Appearance.colors.colLayer0Base,
        1.0
    )
    readonly property real tonalDir: Qt.color(root.colTonalBase).hslLightness > 0.86 ? -1 : 1
    readonly property color colCard: root.abyssMode
        ? Qt.alpha(AbyssStyle.textColor, 0.045)
        : ColorUtils.tonalStep(root.colTonalBase, root.tonalDir * 0.036, 1.05)
    readonly property color colCardHover: root.abyssMode
        ? Qt.alpha(AbyssStyle.accent, 0.14)
        : Appearance.colors.colLayer1Hover
    readonly property color colTextPrimary: root.abyssMode ? AbyssStyle.textColor : Appearance.colors.colOnLayer1
    readonly property color colTextMuted: root.abyssMode ? AbyssStyle.textColorMuted : Appearance.colors.colSubtext

    readonly property bool hasAnyPinned: (root.entries ?? []).some(it => Boolean(it?.pinned))

    readonly property var filteredEntries: {
        const list = Array.isArray(root.entries) ? root.entries.slice() : [];
        const q = LangCatalog.normalizeSearch(root.filterText);
        const filtered = list.filter(it => {
            if (!it) return false;
            if (root.pinnedOnly && !it.pinned) return false;
            if (!q) return true;
            const srcName = LangCatalog.normalizeSearch(LangCatalog.labelFor(it.detectedFrom || it.from));
            const dstName = LangCatalog.normalizeSearch(LangCatalog.labelFor(it.to));
            const hay = LangCatalog.normalizeSearch(`${it.source ?? ""} ${it.target ?? ""} ${it.from ?? ""} ${it.to ?? ""}`);
            return hay.indexOf(q) >= 0 || srcName.indexOf(q) >= 0 || dstName.indexOf(q) >= 0;
        });
        filtered.sort((a, b) => {
            const ap = a?.pinned ? 1 : 0;
            const bp = b?.pinned ? 1 : 0;
            if (ap !== bp) return bp - ap;
            return Number(b?.timestampMs ?? 0) - Number(a?.timestampMs ?? 0);
        });
        return filtered;
    }

    function activate(): void {
        root.filterText = "";
        filterInput.text = "";
        root.pinnedOnly = false;
        root.clearConfirmActive = false;
        clearConfirmTimer.stop();
        root._clockTick++;
        Qt.callLater(() => {
            if (typeof root !== "undefined" && root && typeof filterInput !== "undefined" && filterInput && root.entries.length > 0)
                filterInput.forceActiveFocus();
        });
    }

    function handleEscape(): bool {
        if (root.clearConfirmActive) {
            root.clearConfirmActive = false;
            clearConfirmTimer.stop();
            return true;
        }
        if (root.filterText.trim().length > 0) {
            root.filterText = "";
            filterInput.text = "";
            return true;
        }
        root.closeRequested();
        return true;
    }

    function formatRelativeTime(tsMs: real): string {
        void root._clockTick;
        const ts = Number(tsMs ?? 0);
        if (!Number.isFinite(ts) || ts <= 0)
            return "";
        const diffSec = Math.max(0, Math.floor((Date.now() - ts) / 1000));
        if (diffSec < 60)
            return Translation.tr("Just now");
        const mins = Math.floor(diffSec / 60);
        if (mins < 60)
            return Translation.tr("%1m ago").arg(mins);
        const hrs = Math.floor(mins / 60);
        if (hrs < 24)
            return Translation.tr("%1h ago").arg(hrs);
        const days = Math.floor(hrs / 24);
        return Translation.tr("%1d ago").arg(days);
    }

    Timer {
        id: clearConfirmTimer
        interval: 3000
        repeat: false
        onTriggered: root.clearConfirmActive = false
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // Header bar: Back + Title + Count + Clear all (2-step confirm)
        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 8

            GroupButton {
                id: backButton
                objectName: "translatorHistoryBackButton"
                baseWidth: 32
                baseHeight: 32
                buttonRadius: Appearance.rounding.small
                colBackground: root.colCard
                colBackgroundHover: root.colCardHover
                Accessible.name: Translation.tr("Back to translator")
                contentItem: Item {
                    implicitWidth: 18
                    implicitHeight: 18
                    MaterialSymbol {
                        anchors.centerIn: parent
                        horizontalAlignment: Text.AlignHCenter
                        iconSize: Appearance.font.pixelSize.normal
                        text: "arrow_back"
                        color: root.colTextPrimary
                    }
                }
                StyledToolTip { text: Translation.tr("Back") }
                onClicked: root.closeRequested()
            }

            StyledText {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                text: Translation.tr("Recent History")
                elide: Text.ElideRight
                maximumLineCount: 1
                font.pixelSize: Appearance.font.pixelSize.normal
                font.weight: Font.DemiBold
                color: root.colTextPrimary
            }

            Rectangle {
                visible: root.entries.length > 0
                implicitWidth: histCountTxt.implicitWidth + 12
                implicitHeight: 22
                radius: 11
                color: root.colCard

                StyledText {
                    id: histCountTxt
                    anchors.centerIn: parent
                    text: String(root.entries.length)
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.Medium
                    color: root.colTextMuted
                }
            }

            RippleButton {
                id: clearAllButton
                objectName: "translatorHistoryClearButton"
                visible: root.entries.length > 0
                horizontalPadding: 10
                verticalPadding: 5
                buttonRadius: Appearance.rounding.small
                implicitWidth: clearRow.implicitWidth + horizontalPadding * 2
                implicitHeight: 32
                colBackground: root.clearConfirmActive
                    ? Appearance.colors.colErrorContainer
                    : root.colCard
                colBackgroundHover: root.clearConfirmActive
                    ? Appearance.colors.colErrorContainer
                    : root.colCardHover
                Accessible.name: root.clearConfirmActive
                    ? Translation.tr("Confirm clear history")
                    : Translation.tr("Clear all history")

                contentItem: Item {
                    anchors.centerIn: parent
                    implicitWidth: clearRow.implicitWidth
                    implicitHeight: clearRow.implicitHeight

                    RowLayout {
                        id: clearRow
                        anchors.centerIn: parent
                        spacing: 5

                        MaterialSymbol {
                            iconSize: Appearance.font.pixelSize.normal
                            text: root.clearConfirmActive ? "delete_forever" : "delete_sweep"
                            color: root.clearConfirmActive
                                ? ColorUtils.ensureReadable(
                                    Appearance.colors.colOnErrorContainer,
                                    Appearance.colors.colErrorContainer,
                                    5.0
                                )
                                : root.colTextPrimary
                        }

                        StyledText {
                            text: root.clearConfirmActive
                                ? Translation.tr("Confirm clear")
                                : Translation.tr("Clear all")
                            horizontalAlignment: Text.AlignHCenter
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.Medium
                            color: root.clearConfirmActive
                                ? ColorUtils.ensureReadable(
                                    Appearance.colors.colOnErrorContainer,
                                    Appearance.colors.colErrorContainer,
                                    5.0
                                )
                                : root.colTextPrimary
                        }
                    }
                }

                onClicked: {
                    if (!root.clearConfirmActive) {
                        root.clearConfirmActive = true;
                        clearConfirmTimer.restart();
                        return;
                    }
                    clearConfirmTimer.stop();
                    root.clearConfirmActive = false;
                    root.clearAllRequested();
                }
            }
        }

        // Undo Banner right after Clear All
        Rectangle {
            objectName: "translatorHistoryUndoBanner"
            visible: root.undoAvailable
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            implicitHeight: 38
            radius: 10
            color: Appearance.colors.colPrimaryContainer

            RowLayout {
                anchors {
                    fill: parent
                    leftMargin: 12
                    rightMargin: 8
                }
                spacing: 8

                MaterialSymbol {
                    iconSize: Appearance.font.pixelSize.normal
                    text: "info"
                    color: ColorUtils.ensureReadable(
                        Appearance.colors.colOnPrimaryContainer,
                        Appearance.colors.colPrimaryContainer,
                        5.0
                    )
                }

                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: Translation.tr("History cleared")
                    elide: Text.ElideRight
                    font.pixelSize: Appearance.font.pixelSize.smaller
                    font.weight: Font.Medium
                    color: ColorUtils.ensureReadable(
                        Appearance.colors.colOnPrimaryContainer,
                        Appearance.colors.colPrimaryContainer,
                        5.0
                    )
                }

                RippleButton {
                    objectName: "translatorHistoryUndoButton"
                    horizontalPadding: 10
                    verticalPadding: 4
                    buttonRadius: 8
                    implicitWidth: undoBtnLbl.implicitWidth + horizontalPadding * 2
                    implicitHeight: 26
                    colBackground: Appearance.colors.colPrimary
                    colBackgroundHover: Appearance.colors.colPrimaryHover
                    onClicked: root.undoClearRequested()

                    contentItem: StyledText {
                        id: undoBtnLbl
                        anchors.centerIn: parent
                        horizontalAlignment: Text.AlignHCenter
                        text: Translation.tr("Undo")
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        font.weight: Font.DemiBold
                        color: ColorUtils.ensureReadable(
                            Appearance.colors.colOnPrimary,
                            Appearance.colors.colPrimary,
                            5.0
                        )
                    }
                }
            }
        }

        // Search & Pinned filter row
        RowLayout {
            visible: root.entries.length > 0
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 6

            Rectangle {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                implicitHeight: 36
                radius: 10
                color: root.colCard
                border.width: (root.abyssMode || filterInput.activeFocus) ? 1 : 0
                border.color: filterInput.activeFocus
                    ? (root.abyssMode ? Qt.alpha(AbyssStyle.accent, 0.55) : Qt.alpha(Appearance.colors.colPrimary, 0.55))
                    : Qt.alpha(AbyssStyle.textColor, 0.08)

                RowLayout {
                    anchors {
                        fill: parent
                        leftMargin: 10
                        rightMargin: 6
                    }
                    spacing: 6

                    MaterialSymbol {
                        iconSize: Appearance.font.pixelSize.normal
                        text: "search"
                        color: root.colTextMuted
                    }

                    TextInput {
                        id: filterInput
                        objectName: "translatorHistoryFilterInput"
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        Layout.alignment: Qt.AlignVCenter
                        clip: true
                        selectByMouse: true
                        renderType: Text.QtRendering
                        font {
                            family: Appearance.font.family.main
                            pixelSize: Appearance.font.pixelSize.small
                            variableAxes: Appearance.font.variableAxes.main
                        }
                        color: root.colTextPrimary
                        selectionColor: Appearance.colors.colSecondaryContainer
                        selectedTextColor: Appearance.colors.colOnSecondaryContainer
                        onTextChanged: root.filterText = text
                        Keys.onEscapePressed: event => {
                            if (root.handleEscape())
                                event.accepted = true;
                        }

                        StyledText {
                            anchors {
                                left: parent.left
                                right: parent.right
                                verticalCenter: parent.verticalCenter
                            }
                            visible: filterInput.text.length === 0
                            text: Translation.tr("Search history...")
                            elide: Text.ElideRight
                            font: filterInput.font
                            color: root.colTextMuted
                        }
                    }

                    GroupButton {
                        visible: filterInput.text.length > 0
                        baseWidth: 24
                        baseHeight: 24
                        buttonRadius: 12
                        colBackground: "transparent"
                        colBackgroundHover: root.colCardHover
                        onClicked: {
                            filterInput.text = "";
                            filterInput.forceActiveFocus();
                        }
                        contentItem: Item {
                            implicitWidth: 14
                            implicitHeight: 14
                            MaterialSymbol {
                                anchors.centerIn: parent
                                iconSize: Appearance.font.pixelSize.smaller
                                text: "close"
                                color: root.colTextMuted
                            }
                        }
                    }
                }
            }

            RippleButton {
                visible: root.hasAnyPinned || root.pinnedOnly
                horizontalPadding: 10
                verticalPadding: 6
                buttonRadius: 10
                implicitWidth: pinFilterRow.implicitWidth + horizontalPadding * 2
                implicitHeight: 36
                colBackground: root.pinnedOnly ? Appearance.colors.colPrimaryContainer : root.colCard
                colBackgroundHover: root.pinnedOnly ? Appearance.colors.colPrimaryContainerHover : root.colCardHover
                Accessible.name: Translation.tr("Filter pinned translations")
                onClicked: root.pinnedOnly = !root.pinnedOnly

                contentItem: Item {
                    anchors.centerIn: parent
                    implicitWidth: pinFilterRow.implicitWidth
                    implicitHeight: pinFilterRow.implicitHeight

                    RowLayout {
                        id: pinFilterRow
                        anchors.centerIn: parent
                        spacing: 4

                        MaterialSymbol {
                            iconSize: Appearance.font.pixelSize.small
                            text: "keep"
                            fill: root.pinnedOnly ? 1 : 0
                            color: root.pinnedOnly
                                ? ColorUtils.ensureReadable(
                                    Appearance.colors.colOnPrimaryContainer,
                                    Appearance.colors.colPrimaryContainer,
                                    5.0
                                )
                                : root.colTextPrimary
                        }

                        StyledText {
                            text: Translation.tr("Pinned")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.Medium
                            color: root.pinnedOnly
                                ? ColorUtils.ensureReadable(
                                    Appearance.colors.colOnPrimaryContainer,
                                    Appearance.colors.colPrimaryContainer,
                                    5.0
                                )
                                : root.colTextPrimary
                        }
                    }
                }
            }
        }

        // Scrollable History Cards
        ListView {
            id: historyList
            objectName: "translatorHistoryListView"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            clip: true
            spacing: 6
            boundsBehavior: Flickable.StopAtBounds
            model: root.filteredEntries
            ScrollBar.vertical: StyledScrollBar {}

            delegate: Rectangle {
                id: card
                objectName: "translatorHistoryEntry"
                required property var modelData

                property bool copiedJustNow: false
                readonly property string effectiveFrom: String(modelData.detectedFrom || modelData.from || "auto")
                readonly property string pairLabel: `${LangCatalog.labelFor(effectiveFrom)} → ${LangCatalog.labelFor(modelData.to)}`

                width: historyList.width
                implicitHeight: cardCol.implicitHeight + 18
                radius: 12
                color: cardMouse.containsMouse ? root.colCardHover : root.colCard
                border.width: (root.abyssMode || modelData.pinned) ? 1 : 0
                border.color: modelData.pinned
                    ? (root.abyssMode ? Qt.alpha(AbyssStyle.accent, 0.35) : Qt.alpha(Appearance.colors.colPrimary, 0.35))
                    : Qt.alpha(AbyssStyle.textColor, 0.08)

                Timer {
                    id: copiedResetTimer
                    interval: 1400
                    repeat: false
                    onTriggered: card.copiedJustNow = false
                }

                MouseArea {
                    id: cardMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: root.entrySelected(card.modelData)
                }

                ColumnLayout {
                    id: cardCol
                    anchors {
                        fill: parent
                        leftMargin: 12
                        rightMargin: 10
                        topMargin: 9
                        bottomMargin: 9
                    }
                    spacing: 5

                    // Header row: full language pair + timestamp + Pin / Copy / Delete
                    RowLayout {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        spacing: 6

                        StyledText {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            text: card.pairLabel
                            elide: Text.ElideRight
                            maximumLineCount: 1
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            font.weight: Font.DemiBold
                            color: root.abyssMode ? AbyssStyle.accent : Appearance.colors.colPrimary
                        }

                        StyledText {
                            visible: text.length > 0
                            text: root.formatRelativeTime(card.modelData.timestampMs)
                            font.pixelSize: Appearance.font.pixelSize.smallest
                            color: root.colTextMuted
                        }

                        GroupButton {
                            objectName: "translatorHistoryPinButton"
                            baseWidth: 26
                            baseHeight: 26
                            buttonRadius: 8
                            toggled: Boolean(card.modelData.pinned)
                            colBackground: "transparent"
                            colBackgroundHover: root.colCardHover
                            colBackgroundToggled: Appearance.colors.colPrimaryContainer
                            colBackgroundToggledHover: Appearance.colors.colPrimaryContainerHover
                            Accessible.name: card.modelData.pinned ? Translation.tr("Unpin") : Translation.tr("Pin")
                            contentItem: Item {
                                implicitWidth: 15
                                implicitHeight: 15
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    iconSize: Appearance.font.pixelSize.small
                                    text: "keep"
                                    fill: card.modelData.pinned ? 1 : 0
                                    color: card.modelData.pinned
                                        ? ColorUtils.ensureReadable(
                                            Appearance.colors.colOnPrimaryContainer,
                                            Appearance.colors.colPrimaryContainer,
                                            5.0
                                        )
                                        : root.colTextMuted
                                }
                            }
                            StyledToolTip {
                                text: card.modelData.pinned ? Translation.tr("Unpin") : Translation.tr("Pin")
                            }
                            onClicked: root.entryPinToggled(String(card.modelData.id ?? ""))
                        }

                        GroupButton {
                            objectName: "translatorHistoryCopyButton"
                            baseWidth: 26
                            baseHeight: 26
                            buttonRadius: 8
                            colBackground: "transparent"
                            colBackgroundHover: root.colCardHover
                            Accessible.name: Translation.tr("Copy translation")
                            contentItem: Item {
                                implicitWidth: 15
                                implicitHeight: 15
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    iconSize: Appearance.font.pixelSize.small
                                    text: card.copiedJustNow ? "check" : "content_copy"
                                    color: card.copiedJustNow
                                        ? (root.abyssMode ? AbyssStyle.accent : Appearance.colors.colPrimary)
                                        : root.colTextMuted
                                }
                            }
                            StyledToolTip { text: Translation.tr("Copy translation") }
                            onClicked: {
                                Quickshell.clipboardText = String(card.modelData.target ?? "");
                                card.copiedJustNow = true;
                                copiedResetTimer.restart();
                            }
                        }

                        GroupButton {
                            objectName: "translatorHistoryDeleteButton"
                            baseWidth: 26
                            baseHeight: 26
                            buttonRadius: 8
                            colBackground: "transparent"
                            colBackgroundHover: root.colCardHover
                            Accessible.name: Translation.tr("Delete entry")
                            contentItem: Item {
                                implicitWidth: 15
                                implicitHeight: 15
                                MaterialSymbol {
                                    anchors.centerIn: parent
                                    iconSize: Appearance.font.pixelSize.small
                                    text: "close"
                                    color: root.colTextMuted
                                }
                            }
                            StyledToolTip { text: Translation.tr("Remove") }
                            onClicked: root.entryDeleteRequested(String(card.modelData.id ?? ""))
                        }
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: String(card.modelData.source ?? "")
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        font.pixelSize: Appearance.font.pixelSize.smaller
                        color: root.colTextMuted
                    }

                    StyledText {
                        Layout.fillWidth: true
                        Layout.minimumWidth: 0
                        text: String(card.modelData.target ?? "")
                        wrapMode: Text.Wrap
                        maximumLineCount: 2
                        elide: Text.ElideRight
                        font.pixelSize: Appearance.font.pixelSize.small
                        font.weight: Font.Medium
                        color: root.colTextPrimary
                    }
                }
            }

            // Empty History / No Matches State
            Item {
                visible: root.filteredEntries.length === 0
                anchors.centerIn: parent
                width: Math.max(180, parent.width - 24)
                height: histEmptyCol.implicitHeight

                ColumnLayout {
                    id: histEmptyCol
                    anchors.centerIn: parent
                    width: parent.width
                    spacing: 8

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignHCenter
                        iconSize: 30
                        text: "history"
                        color: root.colTextMuted
                    }

                    StyledText {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: root.entries.length === 0
                            ? Translation.tr("No recent translations")
                            : Translation.tr("No matching history entries")
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: root.colTextMuted
                    }

                    RippleButton {
                        visible: root.entries.length > 0 && (root.filterText.trim().length > 0 || root.pinnedOnly)
                        Layout.alignment: Qt.AlignHCenter
                        horizontalPadding: 14
                        verticalPadding: 6
                        buttonRadius: 9
                        colBackground: root.colCard
                        colBackgroundHover: root.colCardHover
                        onClicked: {
                            filterInput.text = "";
                            root.pinnedOnly = false;
                        }
                        contentItem: StyledText {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            text: Translation.tr("Clear filters")
                            font.pixelSize: Appearance.font.pixelSize.smaller
                            font.weight: Font.Medium
                            color: root.colTextPrimary
                        }
                    }
                }
            }
        }
    }
}
