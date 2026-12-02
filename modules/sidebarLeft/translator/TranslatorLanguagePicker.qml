pragma ComponentBehavior: Bound

import qs.services
import qs.modules.common
import qs.modules.common.widgets
import qs.modules.common.functions
import qs.modules.abyss.looks
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "TranslatorLanguages.js" as LangCatalog

Item {
    id: root

    property bool isTarget: false
    property var languages: []
    property string currentCode: "auto"
    property string oppositeCode: "en"
    property var recentCodes: []
    property bool abyssMode: false
    property string searchQuery: ""
    property int highlightedIndex: 0

    signal languageSelected(string code)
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

    readonly property var filteredEntries: LangCatalog.filterLanguages(
        root.languages,
        root.searchQuery,
        !root.isTarget
    )

    readonly property var quickEntries: {
        const list = [];
        const seen = {};
        if (!root.isTarget) {
            seen["auto"] = true;
            list.push(LangCatalog.entryFor("auto"));
        }
        const sources = [].concat(
            root.recentCodes ?? [],
            LangCatalog.DEFAULT_QUICK_CODES
        );
        for (let i = 0; i < sources.length && list.length < 8; ++i) {
            const norm = LangCatalog.normalizeCode(sources[i]);
            if (!norm) continue;
            const key = norm.toLowerCase();
            if (key === "auto" || seen[key]) continue;
            seen[key] = true;
            list.push(LangCatalog.entryFor(norm));
        }
        return list;
    }

    function activate(): void {
        root.searchQuery = "";
        searchInput.text = "";
        root.highlightedIndex = 0;
        Qt.callLater(() => {
            if (typeof root !== "undefined" && root && typeof searchInput !== "undefined" && searchInput)
                searchInput.forceActiveFocus();
        });
    }

    function pickLanguage(code: string): void {
        root.searchQuery = "";
        searchInput.text = "";
        root.languageSelected(code);
    }

    function handleEscape(): bool {
        if (root.searchQuery.trim().length > 0) {
            root.searchQuery = "";
            searchInput.text = "";
            root.highlightedIndex = 0;
            return true;
        }
        root.closeRequested();
        return true;
    }

    onFilteredEntriesChanged: {
        if (root.highlightedIndex >= root.filteredEntries.length)
            root.highlightedIndex = Math.max(0, root.filteredEntries.length - 1);
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 8

        // Header bar: Back + Title + current full name badge
        RowLayout {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 8

            GroupButton {
                id: backButton
                objectName: "translatorLanguageBackButton"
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

            ColumnLayout {
                Layout.fillWidth: true
                Layout.minimumWidth: 0
                spacing: 0

                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: root.isTarget
                        ? Translation.tr("Translate to")
                        : Translation.tr("Translate from")
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    font.pixelSize: Appearance.font.pixelSize.normal
                    font.weight: Font.DemiBold
                    color: root.colTextPrimary
                }

                StyledText {
                    Layout.fillWidth: true
                    Layout.minimumWidth: 0
                    text: Translation.tr("Current: %1").arg(LangCatalog.labelFor(root.currentCode))
                    elide: Text.ElideRight
                    maximumLineCount: 1
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    color: root.colTextMuted
                }
            }

            Rectangle {
                visible: root.filteredEntries.length > 0
                implicitWidth: countTxt.implicitWidth + 14
                implicitHeight: 22
                radius: 11
                color: root.colCard

                StyledText {
                    id: countTxt
                    anchors.centerIn: parent
                    text: String(root.filteredEntries.length)
                    font.pixelSize: Appearance.font.pixelSize.smallest
                    font.weight: Font.Medium
                    color: root.colTextMuted
                }
            }
        }

        // Live Search Bar
        Rectangle {
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            implicitHeight: 38
            radius: 10
            color: root.colCard
            border.width: (root.abyssMode || searchInput.activeFocus) ? 1 : 0
            border.color: searchInput.activeFocus
                ? (root.abyssMode ? Qt.alpha(AbyssStyle.accent, 0.55) : Qt.alpha(Appearance.colors.colPrimary, 0.55))
                : Qt.alpha(AbyssStyle.textColor, 0.08)

            RowLayout {
                anchors {
                    fill: parent
                    leftMargin: 10
                    rightMargin: 6
                }
                spacing: 8

                MaterialSymbol {
                    iconSize: Appearance.font.pixelSize.normal
                    text: "search"
                    color: root.colTextMuted
                }

                TextInput {
                    id: searchInput
                    objectName: "translatorLanguageSearchInput"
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
                    onTextChanged: {
                        root.searchQuery = text;
                        root.highlightedIndex = 0;
                    }
                    Keys.onDownPressed: event => {
                        if (root.filteredEntries.length > 0) {
                            root.highlightedIndex = Math.min(root.filteredEntries.length - 1, root.highlightedIndex + 1);
                            langList.positionViewAtIndex(root.highlightedIndex, ListView.Contain);
                        }
                        event.accepted = true;
                    }
                    Keys.onUpPressed: event => {
                        if (root.filteredEntries.length > 0) {
                            root.highlightedIndex = Math.max(0, root.highlightedIndex - 1);
                            langList.positionViewAtIndex(root.highlightedIndex, ListView.Contain);
                        }
                        event.accepted = true;
                    }
                    Keys.onReturnPressed: event => {
                        const hit = root.filteredEntries[root.highlightedIndex] ?? root.filteredEntries[0];
                        if (hit?.code)
                            root.pickLanguage(hit.code);
                        event.accepted = true;
                    }
                    Keys.onEnterPressed: event => {
                        const hit = root.filteredEntries[root.highlightedIndex] ?? root.filteredEntries[0];
                        if (hit?.code)
                            root.pickLanguage(hit.code);
                        event.accepted = true;
                    }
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
                        visible: searchInput.text.length === 0
                        text: Translation.tr("Search language, native name, or code...")
                        elide: Text.ElideRight
                        font: searchInput.font
                        color: root.colTextMuted
                    }
                }

                GroupButton {
                    visible: searchInput.text.length > 0
                    baseWidth: 26
                    baseHeight: 26
                    buttonRadius: 13
                    colBackground: "transparent"
                    colBackgroundHover: root.colCardHover
                    Accessible.name: Translation.tr("Clear search")
                    contentItem: Item {
                        implicitWidth: 16
                        implicitHeight: 16
                        MaterialSymbol {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            iconSize: Appearance.font.pixelSize.small
                            text: "close"
                            color: root.colTextMuted
                        }
                    }
                    onClicked: {
                        searchInput.text = "";
                        searchInput.forceActiveFocus();
                    }
                }
            }
        }

        // Quick Picks / Recent Chips (hidden while searching)
        ColumnLayout {
            visible: root.searchQuery.trim().length === 0 && root.quickEntries.length > 0
            Layout.fillWidth: true
            Layout.minimumWidth: 0
            spacing: 5

            StyledText {
                Layout.fillWidth: true
                text: Translation.tr("Quick picks")
                font.pixelSize: Appearance.font.pixelSize.smallest
                font.weight: Font.DemiBold
                color: root.colTextMuted
            }

            Flow {
                id: quickFlow
                Layout.fillWidth: true
                spacing: 6

                Repeater {
                    model: root.quickEntries
                    delegate: RippleButton {
                        id: quickChip
                        required property var modelData
                        readonly property bool isSelected: String(modelData.code).toLowerCase() === String(root.currentCode).toLowerCase()
                        horizontalPadding: 10
                        verticalPadding: 5
                        buttonRadius: 9
                        implicitWidth: Math.min(quickFlow.width, chipRow.implicitWidth + horizontalPadding * 2)
                        implicitHeight: Math.max(28, chipRow.implicitHeight + verticalPadding * 2)
                        colBackground: isSelected ? Appearance.colors.colPrimary : root.colCard
                        colBackgroundHover: isSelected ? Appearance.colors.colPrimaryHover : root.colCardHover
                        Accessible.name: modelData.name

                        contentItem: Item {
                            anchors.centerIn: parent
                            implicitWidth: chipRow.implicitWidth
                            implicitHeight: chipRow.implicitHeight

                            RowLayout {
                                id: chipRow
                                anchors.centerIn: parent
                                spacing: 4

                                MaterialSymbol {
                                    visible: modelData.code === "auto"
                                    iconSize: Appearance.font.pixelSize.smaller
                                    text: "auto_awesome"
                                    color: quickChip.isSelected
                                        ? ColorUtils.ensureReadable(
                                            Appearance.colors.colOnPrimary,
                                            Appearance.colors.colPrimary,
                                            5.0
                                        )
                                        : (root.abyssMode ? AbyssStyle.accent : Appearance.colors.colPrimary)
                                }

                                StyledText {
                                    Layout.maximumWidth: Math.max(80, quickFlow.width - 40)
                                    text: modelData.name
                                    elide: Text.ElideRight
                                    maximumLineCount: 1
                                    horizontalAlignment: Text.AlignHCenter
                                    font.pixelSize: Appearance.font.pixelSize.smaller
                                    font.weight: quickChip.isSelected ? Font.DemiBold : Font.Medium
                                    color: quickChip.isSelected
                                        ? ColorUtils.ensureReadable(
                                            Appearance.colors.colOnPrimary,
                                            Appearance.colors.colPrimary,
                                            5.0
                                        )
                                        : root.colTextPrimary
                                }
                            }
                        }

                        onClicked: root.pickLanguage(modelData.code)
                    }
                }
            }
        }

        // Scrollable Full-Name Language List
        ListView {
            id: langList
            objectName: "translatorLanguageListView"
            Layout.fillWidth: true
            Layout.fillHeight: true
            Layout.minimumWidth: 0
            clip: true
            spacing: 4
            boundsBehavior: Flickable.StopAtBounds
            model: root.filteredEntries
            ScrollBar.vertical: StyledScrollBar {}

            delegate: RippleButton {
                id: langRow
                required property var modelData
                required property int index

                readonly property bool isCurrent: String(modelData.code).toLowerCase() === String(root.currentCode).toLowerCase()
                readonly property bool isOpposite: modelData.code !== "auto"
                    && String(modelData.code).toLowerCase() === String(root.oppositeCode).toLowerCase()
                readonly property bool isHighlighted: index === root.highlightedIndex && root.searchQuery.trim().length > 0
                readonly property bool showNativeSub: modelData.nativeName
                    && modelData.nativeName.toLowerCase() !== modelData.name.toLowerCase()

                width: langList.width
                implicitHeight: 46
                horizontalPadding: 10
                verticalPadding: 6
                buttonRadius: 10
                Accessible.name: modelData.name
                colBackground: isCurrent
                    ? Appearance.colors.colPrimaryContainer
                    : (isHighlighted ? root.colCardHover : root.colCard)
                colBackgroundHover: isCurrent
                    ? Appearance.colors.colPrimaryContainerHover
                    : root.colCardHover

                contentItem: Item {
                    anchors.fill: parent

                    RowLayout {
                        anchors {
                            fill: parent
                            leftMargin: 10
                            rightMargin: 10
                        }
                        spacing: 8

                        ColumnLayout {
                            Layout.fillWidth: true
                            Layout.minimumWidth: 0
                            Layout.alignment: Qt.AlignVCenter
                            spacing: 1

                            StyledText {
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: modelData.name
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                font.pixelSize: Appearance.font.pixelSize.small
                                font.weight: langRow.isCurrent ? Font.DemiBold : Font.Medium
                                color: langRow.isCurrent
                                    ? ColorUtils.ensureReadable(
                                        Appearance.colors.colOnPrimaryContainer,
                                        Appearance.colors.colPrimaryContainer,
                                        5.0
                                    )
                                    : root.colTextPrimary
                            }

                            StyledText {
                                visible: langRow.showNativeSub
                                Layout.fillWidth: true
                                Layout.minimumWidth: 0
                                text: modelData.nativeName
                                elide: Text.ElideRight
                                maximumLineCount: 1
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                color: langRow.isCurrent
                                    ? ColorUtils.ensureReadable(
                                        Appearance.colors.colOnPrimaryContainer,
                                        Appearance.colors.colPrimaryContainer,
                                        5.0
                                    )
                                    : root.colTextMuted
                            }
                        }

                        Rectangle {
                            visible: langRow.isOpposite
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: swapHintTxt.implicitWidth + 12
                            implicitHeight: 20
                            radius: 10
                            color: root.abyssMode
                                ? Qt.alpha(AbyssStyle.accent, 0.16)
                                : Appearance.colors.colSecondaryContainer

                            StyledText {
                                id: swapHintTxt
                                anchors.centerIn: parent
                                text: Translation.tr("Swap")
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.Medium
                                color: root.abyssMode
                                    ? AbyssStyle.accent
                                    : ColorUtils.ensureReadable(
                                        Appearance.colors.colOnSecondaryContainer,
                                        Appearance.colors.colSecondaryContainer,
                                        5.0
                                    )
                            }
                        }

                        Rectangle {
                            Layout.alignment: Qt.AlignVCenter
                            implicitWidth: codeTxt.implicitWidth + 10
                            implicitHeight: 20
                            radius: 6
                            color: langRow.isCurrent
                                ? Qt.alpha(Appearance.colors.colPrimary, 0.22)
                                : (root.abyssMode ? Qt.alpha(AbyssStyle.textColor, 0.08) : Appearance.colors.colLayer2)

                            StyledText {
                                id: codeTxt
                                anchors.centerIn: parent
                                text: LangCatalog.shortBadgeFor(modelData.code)
                                font.pixelSize: Appearance.font.pixelSize.smallest
                                font.weight: Font.DemiBold
                                color: langRow.isCurrent
                                    ? ColorUtils.ensureReadable(
                                        Appearance.colors.colOnPrimaryContainer,
                                        Appearance.colors.colPrimaryContainer,
                                        5.0
                                    )
                                    : root.colTextMuted
                            }
                        }

                        MaterialSymbol {
                            visible: langRow.isCurrent
                            Layout.alignment: Qt.AlignVCenter
                            iconSize: Appearance.font.pixelSize.normal
                            text: "check"
                            color: ColorUtils.ensureReadable(
                                Appearance.colors.colOnPrimaryContainer,
                                Appearance.colors.colPrimaryContainer,
                                5.0
                            )
                        }
                    }
                }

                onClicked: root.pickLanguage(modelData.code)
            }

            // Empty Search Result State
            Item {
                visible: root.filteredEntries.length === 0
                anchors.centerIn: parent
                width: Math.max(180, parent.width - 24)
                height: emptyCol.implicitHeight

                ColumnLayout {
                    id: emptyCol
                    anchors.centerIn: parent
                    width: parent.width
                    spacing: 8

                    MaterialSymbol {
                        Layout.alignment: Qt.AlignHCenter
                        iconSize: 28
                        text: "translate"
                        color: root.colTextMuted
                    }

                    StyledText {
                        Layout.fillWidth: true
                        horizontalAlignment: Text.AlignHCenter
                        wrapMode: Text.WordWrap
                        text: Translation.tr("No languages match \"%1\"").arg(root.searchQuery.trim())
                        font.pixelSize: Appearance.font.pixelSize.small
                        color: root.colTextMuted
                    }

                    RippleButton {
                        Layout.alignment: Qt.AlignHCenter
                        horizontalPadding: 14
                        verticalPadding: 6
                        buttonRadius: 9
                        colBackground: root.colCard
                        colBackgroundHover: root.colCardHover
                        onClicked: {
                            searchInput.text = "";
                            searchInput.forceActiveFocus();
                        }
                        contentItem: StyledText {
                            anchors.centerIn: parent
                            horizontalAlignment: Text.AlignHCenter
                            text: Translation.tr("Clear search")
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
