#!/usr/bin/env python3
"""Isolated Quickshell + private Niri runtime verification for the Dashboard Spaced Repetition tab."""

from __future__ import annotations

from contextlib import nullcontext
import importlib.util
import json
import os
import struct
import tempfile
import zlib
from pathlib import Path
from native_test_session import private_wayland, run_qs

ROOT = Path(__file__).resolve().parents[1]
INTERGRATION_ROOT = ROOT.parent / "Alis-Intergration"

QML = r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import Quickshell.Io
import qs
import qs.services
import qs.modules.common
import qs.modules.dashboard

Window {
    id: root
    visible: true
    width: 1240
    height: 820
    color: "#171a20"
    Component.onCompleted: Quickshell.watchFiles = false

    QtObject {
        id: fakeMusic
        property var libraryTracks: []
        property var activeQueue: []
        property var playlists: []
        property var localLyricsLines: []
        property var mprisPlayer: null
        property bool available: false
        property string error: ""
    }

    DashboardContent {
        id: dashboard
        anchors.fill: parent
        embeddedSurface: true
        presentationActive: true
        musicBackend: fakeMusic
    }

    Loader {
        id: srWorkspaceLoader
        anchors.fill: parent
        active: false
        visible: active && Boolean(AlisIntergration.spacedRepetition?.isOpen)
        source: AlisIntergration.spacedRepetitionWorkspaceSource()
        onLoaded: {
            if (item) {
                item.service = Qt.binding(() => AlisIntergration.spacedRepetition);
                item.embeddedSurface = false;
                item.transitionSettled = true;
            }
        }
    }

    TestCase {
        id: test
        when: false
        optional: true
        property int checks: 0
        function check(v, msg) {
            checks++;
            if (!v) throw new Error(msg);
        }

        function run() {
            try {
                tryCompare(Config, "ready", true, 6000);
                tryCompare(AlisIntergration, "initialProbeDone", true, 6000);
                AlisIntergration.demandSpacedRepetition();
                tryCompare(AlisIntergration, "spacedRepetitionEnabled", true, 6000);
                tryCompare(SpacedRepetition, "ready", true, 6000);
                const sr = AlisIntergration.spacedRepetition;
                check(!!sr && SpacedRepetition.available && SpacedRepetition.enabled, "SpacedRepetition proxy not bound");

                if (Quickshell.env("SR_RUNTIME_ACTION") === "empty") {
                    check(sr.totalCount === 0 && sr.cards.length === 0 && !sr.hasActiveCard,
                        "Fresh public install must start empty with zero bundled personal vocabulary cards; got totalCount=" + sr.totalCount);
                    check(sr.cards.filter(c => String(c.id || "").startsWith("sr-unit")).length === 0,
                        "Fresh public install must not seed personal sr-unit* cards");
                    check(Array.isArray(sr.learningLanguages) && sr.learningLanguages.length >= 3
                        && sr.learningLanguages.includes("en")
                        && sr.learningLanguages.includes("de")
                        && sr.learningLanguages.includes("ja"),
                        "Default learningLanguages must support >2 languages (en, de, ja); got: " + JSON.stringify(sr.learningLanguages));

                    Config.setNestedValues({
                        "dashboard.spacedRepetition.learningLanguages": ["en", "de", "ja", "fr"],
                        "dashboard.spacedRepetition.autoLookupOnline": false
                    });
                    tryVerify(() => Array.isArray(sr.learningLanguages) && sr.learningLanguages.length === 4 && sr.learningLanguages.includes("fr"), 2000);

                    const cEn = sr.addCard({ front: "lucid", back: "expressed clearly", language: "en", category: "vocabulary" });
                    const cDe = sr.addCard({ front: "nachhaltig", back: "sustainable", language: "de", category: "vocabulary" });
                    const cJa = sr.addCard({ front: "勉強する", back: "to study", language: "ja", category: "vocabulary" });
                    const cFr = sr.addCard({ front: "éphémère", back: "short-lived", language: "fr", category: "vocabulary" });
                    check(!!cEn && cEn.language === "en" && cEn.deck === "English Vocabulary", "EN card routing failed");
                    check(!!cDe && cDe.language === "de" && cDe.deck === "German Vocabulary" && cDe.gender === "", "DE card routing failed");
                    check(!!cJa && cJa.language === "ja" && cJa.deck === "Japanese Vocabulary", "JA card routing failed");
                    check(!!cFr && cFr.language === "fr" && cFr.deck === "French Vocabulary", "FR card routing failed");
                    for (const [langCode, expectedTerm] of [["en", "lucid"], ["de", "nachhaltig"], ["ja", "勉強する"], ["fr", "éphémère"]]) {
                        sr.filterLanguage = langCode;
                        check(sr.filteredLibraryCards.length === 1 && sr.filteredLibraryCards[0].term === expectedTerm,
                            "Multi-language filter failed for " + langCode);
                    }
                    sr.clearFilters();
                    console.info("SR_RUNTIME_EMPTY_MULTILANG_PASS", checks);
                    Qt.quit();
                    return;
                }

                if (Quickshell.env("SR_RUNTIME_ACTION") === "restart") {
                    check(sr.cards.some(c => c.term === "Herausforderung" && c.gender === "die" && ["B1", "B2", "C1"].includes(c.cefrLevel)),
                        "Added German vocabulary card did not survive restart");
                    check(sr.cards.some(c => c.term === "quintessential" && c.cefrLevel === "C2"),
                        "Bulk-imported C2 English card did not survive restart");
                    check(sr.cards.some(c => c.term === "勉強する" && c.language === "ja"),
                        "Japanese vocabulary card did not survive restart");
                    check(sr.cards.some(c => c.term === "éphémère" && c.language === "fr"),
                        "French vocabulary card did not survive restart");
                    check(sr.todayReviewedCount >= 1,
                        "Today reviewed count did not survive restart");
                    console.info("SR_RUNTIME_RESTART_PASS", checks);
                    Qt.quit();
                    return;
                }

                Config.setNestedValues({
                    "performance.reduceAnimations": true,
                    "dashboard.music.enable": false,
                    "dashboard.spacedRepetition.autoLookupOnline": false,
                    "dashboard.spacedRepetition.learningLanguages": ["en", "de", "ja", "fr"]
                });

                check(!dashboard.pageIds.includes("spacedRepetition")
                    && !dashboard.pageIds.includes("music")
                    && !dashboard.pageIds.includes("exercisesTracker"),
                    "Standalone workspace apps must not appear in DashboardContent.pageIds");
                GlobalStates.abyssPerimeterActive = true;
                sr.openOverlay();
                srWorkspaceLoader.active = true;
                tryVerify(() => srWorkspaceLoader.status === Loader.Ready && srWorkspaceLoader.item !== null, 4000);

                const srView = findChild(srWorkspaceLoader.item, "dashboardSpacedRepetition");
                check(!!srView && srView.visible, "SpacedRepetitionStandaloneWorkspace / DashboardSpacedRepetition view did not mount");
                check(sr.totalCount === 15, "Expected 12 synthetic external catalog cards + 3 multilingual cards, got " + sr.totalCount);
                check(sr.cards.filter(c => (c.deck || "").startsWith("Unit ")).length === 0,
                    "No card should retain 'Unit 01..04' deck; all should be synchronized to 'English Vocabulary'");
                check(sr.cards.filter(c => String(c.id || "").startsWith("sr-b01-") && c.deck === "English Vocabulary" && (c.definitionEn || "").length > 0 && (c.meaningVi || "").length > 0 && c.reps === 0 && c.interval === 0 && c.state === "new").length === 12,
                    "All 12 synthetic catalog cards must expand under 'English Vocabulary' with both English definitionEn + native meaning and fresh review state");
                check(sr.hasActiveCard, "Study queue should have an active card");

                // 0a. Verify Reverse Flashcard & Reverse Multiple Choice are removed, and Smart Mix starts in an active mode (not Flashcard)
                check(findChild(srView, "srStudyMode-reverse") === null && findChild(srView, "srStudyMode-rmc") === null,
                    "Reverse Flashcard and Reverse Multiple Choice mode buttons must be removed");
                check(!!findChild(srView, "srStudyMode-smart")
                    && !!findChild(srView, "srStudyMode-matching")
                    && !!findChild(srView, "srStudyMode-mc")
                    && !!findChild(srView, "srStudyMode-cloze")
                    && !!findChild(srView, "srStudyMode-flashcard"),
                    "Smart Mix, Matching, Multiple Choice, Cloze Reading, and Flashcard mode pills must exist");
                check(sr.smartMixEnabled === true && ["matching", "mc", "cloze"].includes(sr.studyMode),
                    "When multiple cards are due today, Smart Mix must select one of [matching, mc, cloze], keeping flashcard as last resort; got: " + sr.studyMode);

                // 0b. Verify Analytics column inner cards are darker than colSurfaceElevated, >= Analytics column luminance, and bound to Appearance.colors
                tryVerify(() => findChild(srView, "srStudyTrackerAnalyticsColumn") !== null
                    && findChild(srView, "srAnalyticsMaturityTrack") !== null, 4000);
                const analyticsCol = findChild(srView, "srStudyTrackerAnalyticsColumn");
                const consistencyCard = findChild(srView, "srConsistencyCard");
                const heatmapCard = findChild(srView, "srActivityHeatmapCard");
                const breakdownCard = findChild(srView, "srAnalyticsBreakdownCard");
                const forecastCard = findChild(srView, "srAnalyticsForecastCard");
                const reviewsTile = findChild(srView, "srAnalyticsReviewsTile");
                const maturityTrack = findChild(srView, "srAnalyticsMaturityTrack");
                check(!!analyticsCol && !!consistencyCard && !!heatmapCard && !!breakdownCard && !!forecastCard && !!reviewsTile && !!maturityTrack,
                    "Analytics column or inner cards/tiles missing");
                const lumCol = srView.relativeLuminance(analyticsCol.color);
                const lumCard = srView.relativeLuminance(consistencyCard.color);
                const lumSubBox = srView.relativeLuminance(reviewsTile.color);
                const lumOldElevated = srView.relativeLuminance(srView.colSurfaceElevated);
                check(lumCard >= lumCol && lumSubBox >= lumCard && lumCard < lumOldElevated,
                    `Analytics luminance hierarchy violated: col=${lumCol.toFixed(4)}, card=${lumCard.toFixed(4)}, subBox=${lumSubBox.toFixed(4)}, oldElevated=${lumOldElevated.toFixed(4)}`);
                // Verify Analytics luminance hierarchy also holds in Light Mode (Appearance.m3colors.darkmode === false)
                Appearance.m3colors.darkmode = false;
                wait(20);
                const lumColLight = srView.relativeLuminance(analyticsCol.color);
                const lumCardLight = srView.relativeLuminance(consistencyCard.color);
                const lumSubBoxLight = srView.relativeLuminance(reviewsTile.color);
                check(lumCardLight >= lumColLight && lumSubBoxLight >= lumCardLight,
                    `Analytics Light Mode luminance hierarchy violated: col=${lumColLight.toFixed(4)}, card=${lumCardLight.toFixed(4)}, subBox=${lumSubBoxLight.toFixed(4)}`);
                Appearance.m3colors.darkmode = true;
                wait(20);

                // 0c. Verify Matching Mode (2 columns: 5 words on left, 6 definitions on right with 1 distractor)
                sr.smartMixEnabled = false;
                sr.studyMode = "matching";
                srView.resetCardInteraction(true);
                wait(60);
                const matchingBoard = findChild(srView, "srMatchingBoard");
                const matchingLeftCol = findChild(srView, "srMatchingLeftColumn");
                const matchingCorridor = findChild(srView, "srMatchingCorridor");
                const matchingRightCol = findChild(srView, "srMatchingRightColumn");
                const matchingLinesCanvas = findChild(srView, "srMatchingLinesCanvas");
                check(!!matchingBoard && matchingBoard.visible && !!matchingLeftCol && !!matchingCorridor && !!matchingRightCol && !!matchingLinesCanvas && matchingLinesCanvas.visible,
                    "Matching board, left column, middle corridor, right column, and lines canvas must be visible in Matching mode");
                check(srView.matchingLeftWords.length === 5 && srView.matchingRightDefs.length === 6,
                    `Matching mode must render 5 left words and 6 right definitions, got ${srView.matchingLeftWords.length} and ${srView.matchingRightDefs.length}`);
                check(srView.matchingRightDefs.filter(d => d.isDistractor).length === 1,
                    "Matching mode right column must contain exactly 1 distractor definition");
                const leftRightEdgeX = matchingLeftCol.mapToItem(srView, matchingLeftCol.width, 0).x;
                const rightLeftEdgeX = matchingRightCol.mapToItem(srView, 0, 0).x;
                const matchingHorizontalGap = rightLeftEdgeX - leftRightEdgeX;
                check(matchingLeftCol.width < matchingRightCol.width,
                    `Matching mode left vocabulary column (${matchingLeftCol.width}px) must be more compact than right definition column (${matchingRightCol.width}px)`);
                check(matchingHorizontalGap >= 60,
                    `Matching mode must leave a middle corridor >= 60px for connecting lines, got ${matchingHorizontalGap}px`);

                // Verify changing filter (CEFR C1) while in Matching mode immediately rebuilds the Matching board
                sr.selectedCefrLevel = "C1";
                wait(40);
                check(srView.matchingLeftWords.length === 5 && srView.matchingLeftWords.filter(w => w.inQueue).every(w => w.cefrLevel === "C1"),
                    "Selecting CEFR C1 filter in Matching mode must rebuild the board with C1 due cards");

                // Verify selecting an empty filter (CEFR A1, 0 cards) in Matching mode clears the board and hides showStudyArenaCard
                sr.selectedCefrLevel = "A1";
                wait(40);
                check(srView.matchingLeftWords.length === 0 && srView.showStudyArenaCard === false,
                    "Selecting empty filter (A1) in Matching mode must clear matchingLeftWords and hide showStudyArenaCard so caught-up screen appears");

                // Restore all filter in Matching mode
                sr.selectedCefrLevel = "all";
                wait(40);
                check(srView.matchingLeftWords.length === 5 && srView.showStudyArenaCard === true,
                    "Restoring filter in Matching mode must rebuild the 5-word Matching board");

                // Test mismatch first on word 0, then match all 5 pairs
                const w0 = srView.matchingLeftWords[0];
                const wrongRightIdx = srView.matchingRightDefs.findIndex(d => d.targetCardId !== w0.id);
                mouseClick(findChild(srView, "srMatchingLeftWord-0"));
                mouseClick(findChild(srView, "srMatchingRightDef-" + wrongRightIdx));
                wait(40);
                check(srView.matchingLeftWords[0].mistakeCount === 1 && srView.matchingLeftWords[0].matched === false && matchingLinesCanvas.hasMismatchLine === true,
                    "Selecting a wrong definition in Matching mode must increment mistakeCount, keep word unmatched, and show mismatch line");

                // Match word 0, then test clicking top-bar srUndoButton resets the Matching board UI
                const rightIdx0 = srView.matchingRightDefs.findIndex(d => !d.isDistractor && d.targetCardId === w0.id);
                mouseClick(findChild(srView, "srMatchingLeftWord-0"));
                mouseClick(findChild(srView, "srMatchingRightDef-" + rightIdx0));
                wait(50);
                check(srView.matchingMatchedCount === 1 && sr.todayReviewedCount === 1 && matchingLinesCanvas.matchedLinesCount === 1,
                    "Matching 1 word must increment matchingMatchedCount, todayReviewedCount, and matchedLinesCount");
                mouseClick(findChild(srView, "srUndoButton"));
                wait(50);
                check(sr.todayReviewedCount === 0 && srView.matchingMatchedCount === 0 && srView.matchingLeftWords.every(w => !w.matched) && matchingLinesCanvas.matchedLinesCount === 0,
                    "Clicking srUndoButton in Matching mode must undo the review and reset the Matching board");

                for (let li = 0; li < 5; li++) {
                    const lw = srView.matchingLeftWords[li];
                    const ri = srView.matchingRightDefs.findIndex(d => !d.isDistractor && d.targetCardId === lw.id);
                    check(ri >= 0, "Could not find matching definition for left word index " + li);
                    mouseClick(findChild(srView, "srMatchingLeftWord-" + li));
                    mouseClick(findChild(srView, "srMatchingRightDef-" + ri));
                    wait(25);
                }
                tryVerify(() => matchingLinesCanvas.matchedLinesCount === 5 && matchingLinesCanvas.paintedMatchedLinesCount === 5 && matchingLinesCanvas.paintedSegments.length === 5, 1000);
                // Verify resizing the window updates paintedSegments to stay aligned with card ports
                const segBeforeResize = matchingLinesCanvas.paintedSegments[0];
                root.width = 980;
                wait(80);
                const leftBtn0After = findChild(srView, "srMatchingLeftWord-0");
                const rightBtnAfter = findChild(srView, "srMatchingRightDef-" + segBeforeResize.rightIndex);
                const expectedP1After = leftBtn0After.mapToItem(matchingLinesCanvas, leftBtn0After.width, leftBtn0After.height * 0.5);
                const expectedP2After = rightBtnAfter.mapToItem(matchingLinesCanvas, 0, rightBtnAfter.height * 0.5);
                const segAfterResize = matchingLinesCanvas.paintedSegments[0];
                check(matchingLeftCol.width < matchingRightCol.width && (matchingRightCol.mapToItem(srView, 0, 0).x - matchingLeftCol.mapToItem(srView, matchingLeftCol.width, 0).x) >= 60,
                    "Matching mode compact left column and >=60px corridor must hold after window resize");
                check(Math.abs(segAfterResize.x1 - expectedP1After.x) <= 2 && Math.abs(segAfterResize.x2 - expectedP2After.x) <= 2,
                    `Matching mode painted line endpoints must realign after resize: got (${segAfterResize.x1}, ${segAfterResize.x2}) vs expected (${expectedP1After.x}, ${expectedP2After.x})`);
                root.width = 1240;
                wait(60);
                check(srView.matchingRoundComplete === true && srView.matchingMatchedCount === 5,
                    "Matching all 5 words must mark matchingRoundComplete === true");
                check(srView.matchingRightDefs.filter(d => !d.matched && d.isDistractor).length === 1,
                    "After matching all 5 words, only the 1 distractor definition should remain unmatched");
                tryCompare(sr, "todayReviewedCount", 5, 2000);
                const matchingContBtn = findChild(srView, "srMatchingContinueButton");
                check(!!matchingContBtn && matchingContBtn.visible, "Matching continue button must appear when round completes");
                // Undo the 5 matching reviews so subsequent tests start from clean todayReviewedCount === 0
                for (let u = 0; u < 5; u++) {
                    sr.undoLastReview();
                }
                tryCompare(sr, "todayReviewedCount", 0, 2000);

                // 1. Reveal & Rate & Undo flow (in Flashcard mode)
                sr.smartMixEnabled = false;
                sr.studyMode = "flashcard";
                srView.resetCardInteraction(true);
                wait(40);
                const firstCardId = sr.currentCard.id;
                const revealBtn = findChild(srView, "srRevealButton");
                check(!!revealBtn && revealBtn.visible, "Reveal button not visible");
                mouseClick(revealBtn);
                tryCompare(sr, "cardRevealed", true, 2000);
                tryVerify(() => findChild(srView, "srStudyCardMeaningVi") !== null
                    && findChild(srView, "srCollocationPhrase-0") !== null, 3000);
                const studyMorphStrip = findChild(srView, "srStudyMorphologyStrip");
                const studyMeaningVi = findChild(srView, "srStudyCardMeaningVi");
                const studyAnswerEn = findChild(srView, "srCardAnswerText");
                const topExampleBox = findChild(srView, "srStudyTopExampleBox");
                const topExampleText = findChild(srView, "srStudyTopExampleText");
                check(!!studyMorphStrip, "Study morphology strip component missing");
                check(!!topExampleBox && topExampleBox.visible && !!topExampleText && topExampleText.text.indexOf("<b><font color=\"#38bdf8\"><u>") !== -1,
                    "Top inline example box must be visible and highlight the target word with bold + color after reveal, got: " + (topExampleText ? topExampleText.text : "null"));
                check(!!studyMeaningVi && studyMeaningVi.visible && studyMeaningVi.text.length > 0 && studyMeaningVi.text.indexOf("🇻🇳") === -1,
                    "Study view must display Vietnamese meaningVi without flag emoji when card is revealed");
                const enViRow = findChild(srView, "srEnViRow");
                const enViSep = findChild(srView, "srEnViSeparator");
                const synAntSep = findChild(srView, "srSynAntSeparator");
                const studySyn = findChild(srView, "srStudyCardSynonyms");
                const studyAnt = findChild(srView, "srStudyCardAntonyms");
                const collocationsRow = findChild(srView, "srCollocationsRow");
                const collocationChip0 = findChild(srView, "srCollocationChip-0");
                const collocationPhrase0 = findChild(srView, "srCollocationPhrase-0");
                check(!!enViRow && enViRow.visible && !!studyAnswerEn && Math.abs(studyAnswerEn.mapToItem(srView, 0, 0).y - studyMeaningVi.mapToItem(srView, 0, 0).y) < 8,
                    "EN definition and VI meaning must sit on the same row in 2 columns in Flashcard mode");
                check(!!enViSep && enViSep.visible && !!synAntSep && synAntSep.visible && !!studySyn && !!studyAnt,
                    "2-column EN|VI and SYN|ANT rows must display vertical separators and dedicated SYN/ANT columns");
                check(!!collocationsRow && collocationsRow.visible && !!collocationChip0 && !!collocationPhrase0 && collocationPhrase0.text.length > 0,
                    "USE collocations row must render structured collocation pills");

                const rateGoodBtn = findChild(srView, "srRateGood");
                check(!!rateGoodBtn && rateGoodBtn.visible, "Rate Good button not visible after reveal");
                mouseClick(rateGoodBtn);
                tryVerify(() => sr.todayReviewedCount >= 1, 2000);
                check(sr.canUndoReview, "Undo stack should be populated after rating");

                const undoBtn = findChild(srView, "srUndoButton");
                check(!!undoBtn && undoBtn.enabled, "Undo button should be enabled");
                mouseClick(undoBtn);
                tryCompare(sr, "todayReviewedCount", 0, 2000);
                check(sr.currentCard.id === firstCardId, "Undo did not restore previous active card");

                // Rate again so we persist 1 review to disk
                sr.revealCard();
                sr.submitRating("good");
                tryCompare(sr, "todayReviewedCount", 1, 2000);

                // Verify Cloze mode target check against {{c1::...}} target and prefix guard
                sr.studyMode = "cloze";
                srView.resetCardInteraction();
                wait(40);
                const clozeInput = findChild(srView, "srClozeInput");
                const checkClozeBtn = findChild(srView, "srCheckClozeButton");
                check(!!clozeInput && !!checkClozeBtn, "Cloze input or check button missing");
                check(srView.selectClozeChoice(99) === false && srView.answerRevealed === false,
                    "Out-of-bounds selectClozeChoice(99) must return false without revealing the card");
                const expectedClozeTarget = sr.extractClozeTarget(sr.currentCard);
                clozeInput.text = expectedClozeTarget.slice(0, 1);
                mouseClick(checkClozeBtn);
                check(srView.clozeCheckState === "miss", "Single-character prefix should not pass as close match");
                srView.resetCardInteraction();
                clozeInput.text = expectedClozeTarget;
                mouseClick(checkClozeBtn);
                check(srView.clozeCheckState === "exact", "Exact {{c1::...}} cloze target did not match as exact");

                // Verify Cloze Reading shortcuts 0, 1, 2, 3, 4 in Smart Mix across natural mode transitions, rapid <40ms keypresses, and focused srClozeInput
                sr.smartMixEnabled = true;
                // Simulate transitioning from MC into Cloze Reading without manual srView.resetCardInteraction()
                sr.studyMode = "mc";
                clozeInput.focus = true;
                wait(30);
                sr.studyMode = "cloze";
                wait(60);
                const clozeStartReviewed = sr.todayReviewedCount;
                check(srView.isClozeMode === true && srView.answerRevealed === false && clozeInput.focus === false && srView.multipleChoiceOptions.length === 4,
                    "Natural Smart Mix transition to Cloze mode must clear clozeInput.focus, keep answerRevealed === false, and populate 4 Cloze options");
                // Test rapid <40ms two-key sequence: '0' (cloze-reveal) immediately followed by '4' (rate easy) without wait between them
                keyClick(Qt.Key_0);
                keyClick(Qt.Key_4);
                wait(60);
                check(sr.todayReviewedCount === clozeStartReviewed + 1,
                    "Rapid back-to-back '0' (reveal) + '4' (rate easy) in Cloze mode must execute both distinct actions without dropping the second key");
                // Test focused srClozeInput + '1' (pick option 0) and '0' after reveal (rate again), plus focused empty srClozeInput + Space reveal
                sr.studyMode = "cloze";
                wait(50);
                mouseClick(clozeInput);
                wait(40);
                check(clozeInput.activeFocus === true, "Clicking srClozeInput should focus it");
                keyClick(Qt.Key_1);
                wait(50);
                check(srView.answerRevealed === true && srView.selectedChoiceIndex === 0 && clozeInput.activeFocus === false && clozeInput.readOnly === true && clozeInput.text !== "1",
                    "Pressing '1' in Cloze Reading while srClozeInput is focused must select option 0, mark clozeInput readOnly, & reveal answer without typing '1'");
                keyClick(Qt.Key_2);
                wait(50);
                check(sr.todayReviewedCount === clozeStartReviewed + 2,
                    "Pressing '2' after reveal in Cloze Reading must submit 'good' rating");
                // Test keys '2', '3', '4' before reveal and '0', '1', '3' after reveal
                sr.studyMode = "cloze";
                wait(40);
                keyClick(Qt.Key_3);
                wait(40);
                check(srView.answerRevealed === true && srView.selectedChoiceIndex === 2,
                    "Pressing '3' before reveal in Cloze Reading must select option 2 (index 2) and reveal");
                keyClick(Qt.Key_1);
                wait(40);
                check(sr.todayReviewedCount === clozeStartReviewed + 3,
                    "Pressing '1' after reveal in Cloze Reading must submit 'hard' rating");
                // Undo the 3 Cloze shortcut reviews so todayReviewedCount returns to 1
                sr.undoLastReview();
                sr.undoLastReview();
                sr.undoLastReview();
                tryCompare(sr, "todayReviewedCount", 1, 2000);
                sr.smartMixEnabled = false;
                sr.studyMode = "flashcard";
                srView.resetCardInteraction();

                // 2. Switch to Capture & Auto-Syntax sub-tab
                const captureTabBtn = findChild(srView, "srSubTabCapture");
                check(!!captureTabBtn, "Capture sub-tab button missing");
                mouseClick(captureTabBtn);
                tryCompare(srView, "activeSubTab", "capture", 2000);
                tryVerify(() => findChild(srView, "srComposerFront") !== null, 4000);

                const composerFront = findChild(srView, "srComposerFront");
                const composerScroll = findChild(srView, "srComposerScrollView");
                const autoCefrBadge = findChild(srView, "srComposerAutoCefr");
                const composerMorphStrip = findChild(srView, "srComposerMorphologyStrip");
                check(!!composerFront && !!composerScroll && !!autoCefrBadge && !!composerMorphStrip,
                    "Composer front field, scroll view, auto-CEFR badge, or morphology strip missing");
                tryVerify(() => composerScroll.width >= 400 && Math.abs(composerFront.width - composerScroll.width) <= 2, 2000);

                // Verify clicking composerFront gives activeFocus + visible cursor and accepts typing
                composerFront.text = "";
                mouseClick(composerFront);
                wait(50);
                check(composerFront.activeFocus === true && composerFront.cursorVisible === true,
                    "Composer front field must show cursor when clicked with mouseClick");
                keyClick(Qt.Key_U);
                keyClick(Qt.Key_B);
                check(composerFront.text.toLowerCase() === "ub", "Typing keys into mouse-clicked composerFront did not append text");

                composerFront.text = "ubiquitous";
                tryCompare(srView, "draftAutoCefr", "C1", 2000);
                check((srView.draftPreview?.phonetics ?? "").length > 0, "Expected auto-populated IPA phonetics in draftPreview");
                check(srView.formatPosLabel(srView.draftPreview?.pos) === "Adjective", "Expected auto-populated POS 'Adjective' in draftPreview");
                check((srView.draftPreview?.synonyms?.length ?? 0) > 0, "Expected auto-populated synonyms in draftPreview");
                check((srView.draftPreview?.antonyms?.length ?? 0) > 0, "Expected auto-populated antonyms in draftPreview");
                check((srView.draftPreview?.morphologyText ?? "").includes("ubiquit"), "Expected auto-populated morphologyText for 'ubiquitous'");
                check(composerMorphStrip.visible === true, "Composer morphology strip should be visible when morphologyText is present");
                check(srView.composerBack.length > 0, "Expected composerBack to auto-populate meaning for 'ubiquitous'");
                check(srView.composerExample.length > 0, "Expected composerExample to auto-populate example for 'ubiquitous'");

                // Verify German adjective 'nachhaltig' never gets noun article 'der'
                const nachhaltigCard = sr.cards.find(c => c.term === "nachhaltig");
                check(!!nachhaltigCard && nachhaltigCard.front === "nachhaltig" && nachhaltigCard.gender === "",
                    "German adjective 'nachhaltig' must not have noun article 'der'");

                // Verify enrichCardOnline preserves user-authored back/example while filling missing metadata
                const customAdded = sr.addCard({
                    front: "pragmatic",
                    back: "custom user definition",
                    example: "Custom user example for pragmatic.",
                    category: "vocabulary",
                    language: "en"
                });
                check(!!customAdded, "Failed to add custom card");
                sr.enrichCardOnline(customAdded.id);
                const enrichedCustom = sr.cards.find(c => c.id === customAdded.id);
                check(enrichedCustom.back === "custom user definition", "enrichCardOnline overwrote user's custom back");
                check(enrichedCustom.example === "Custom user example for pragmatic.", "enrichCardOnline overwrote user's custom example");

                // Verify Bulk Auto-Syntax Guide button & physical Escape key closing
                const guideBtn = findChild(srView, "srBulkSyntaxGuideButton");
                const guidePanel = findChild(srView, "srBulkSyntaxGuidePanel");
                const guideFooter = findChild(srView, "srBulkSyntaxGuideFooterHint");
                check(!!guideBtn && !!guidePanel && !!guideFooter, "Bulk syntax guide button, panel, or footer hint missing");
                check(srView.bulkShowSyntaxGuide === false && guidePanel.visible === false, "Bulk syntax guide should be hidden by default");
                mouseClick(guideBtn);
                tryCompare(srView, "bulkShowSyntaxGuide", true, 1000);
                check(guidePanel.visible === true && guideFooter.visible === true, "Bulk syntax guide panel and footer hint should be visible when toggled on");
                keyClick(Qt.Key_Escape);
                tryCompare(srView, "bulkShowSyntaxGuide", false, 1000);
                check(guidePanel.visible === false, "Bulk syntax guide panel should close on physical Escape key press");

                // Verify Escape handling: closes manual overrides drawer if open, otherwise returns false so Dashboard closes
                check(srView.handleEscape() === false, "handleEscape() should return false when manual override drawer is closed");
                srView.composerShowManualOverrides = true;
                check(srView.handleEscape() === true, "handleEscape() should return true and close manual override drawer when open");
                check(srView.composerShowManualOverrides === false, "Manual override drawer should be closed after handleEscape()");

                // Quick add German noun with article & example
                const quickField = findChild(srView, "srQuickAddField");
                check(!!quickField, "Quick add field missing");
                quickField.text = "die Herausforderung - challenge; demanding task // Das ist eine große Herausforderung.";
                quickField.accepted();
                tryVerify(() => sr.cards.some(
                    c => c.term === "Herausforderung"
                      && c.gender === "die"
                      && ["B1", "B2", "C1"].includes(c.cefrLevel)
                      && c.clozeText === "Das ist eine große {{c1::Herausforderung}}."
                ), 3000);

                // Bulk import
                const bulkArea = findChild(srView, "srBulkInputArea");
                const bulkImportBtn = findChild(srView, "srBulkImportButton");
                check(!!bulkArea && !!bulkImportBtn, "Bulk input controls missing");
                bulkArea.text = "quintessential - representing the most perfect example // Active recall is the quintessential study method.";
                mouseClick(bulkImportBtn);
                tryVerify(() => sr.cards.some(
                    c => c.term === "quintessential" && c.cefrLevel === "C2"
                ), 3000);
                check(bulkArea.text === "", "Bulk input TextArea did not clear after import");

                // 3. Switch to Library sub-tab and verify both service searchQuery and UI srLibrarySearch filter srView.filteredLibraryCards
                const libraryTabBtn = findChild(srView, "srSubTabLibrary");
                mouseClick(libraryTabBtn);
                tryCompare(srView, "activeSubTab", "library", 2000);
                sr.searchQuery = "allot";
                tryVerify(() => sr.filteredLibraryCards.length === 1 && srView.filteredLibraryCards.length === 1, 2000);
                tryVerify(() => findChild(srView, "srLibraryCardSummaryDefEn") !== null, 4000);
                wait(80);

                // Verify Library card shows English definition in 1-line summary by default and reveals Vietnamese meaning + full details on hover
                const firstLibSummaryEn = findChild(srView, "srLibraryCardSummaryDefEn");
                const firstLibHoverDetails = findChild(srView, "srLibraryCardHoverDetails");
                const firstLibMeaningVi = findChild(srView, "srLibraryCardMeaningVi");
                check(!!firstLibSummaryEn && !!firstLibHoverDetails && !!firstLibMeaningVi,
                    "srLibraryCardSummaryDefEn, srLibraryCardHoverDetails, or srLibraryCardMeaningVi missing in library card delegate");
                check(firstLibSummaryEn.text.indexOf("to give a particular share") !== -1,
                    "Un-hovered library card summary must display the English definition, got: " + firstLibSummaryEn.text);
                const firstLibDelegate = firstLibHoverDetails.parent.parent;
                check(firstLibDelegate.detailsVisible === false && firstLibHoverDetails.visible === false,
                    "Library card hover details must be hidden by default when not hovered");
                firstLibDelegate.forceHoverDetail = true;
                check(firstLibDelegate.detailsVisible === true && firstLibHoverDetails.visible === true && firstLibMeaningVi.visible === true,
                    "Library card hover details and native meaning must become visible when hovered");
                check(firstLibMeaningVi.text.indexOf("allocate a share") !== -1,
                    "Hovered library card must display native meaning note, got: " + firstLibMeaningVi.text);
                firstLibDelegate.forceHoverDetail = false;

                sr.clearFilters();
                const libSearchField = findChild(srView, "srLibrarySearch");
                check(!!libSearchField, "Library search field missing");
                libSearchField.text = "";
                mouseClick(libSearchField);
                wait(50);
                check(libSearchField.activeFocus === true && libSearchField.cursorVisible === true,
                    "Library search field should accept activeFocus and show cursor on mouseClick");
                keyClick(Qt.Key_Q);
                keyClick(Qt.Key_U);
                keyClick(Qt.Key_I);
                keyClick(Qt.Key_N);
                keyClick(Qt.Key_T);
                tryVerify(() => srView.filteredLibraryCards.length === 1 && sr.filteredLibraryCards.length === 1, 2000);
                libSearchField.text = "";

                // Verify switching subTab away from a focused input transfers activeFocus back to srView
                const studyTabBtn = findChild(srView, "srSubTabStudy");
                check(!!studyTabBtn, "Study sub-tab button missing");
                mouseClick(studyTabBtn);
                tryCompare(srView, "activeSubTab", "study", 2000);
                check(libSearchField.activeFocus === false, "Hidden library search field must not retain activeFocus after switching subTab");
                check(srView.activeFocus === true, "srView must reclaim activeFocus when switching to study subTab");

                // Verify Study keyboard shortcuts (Space to reveal only, disabled after reveal; 0-3 to rate; M to cycle mode; Ctrl+Z to undo)
                sr.studyMode = "flashcard";
                srView.resetCardInteraction();
                wait(60);
                check(srView.answerRevealed === false, "Expected answerRevealed === false before pressing Space");
                keyClick(Qt.Key_Space);
                wait(60);
                check(srView.answerRevealed === true, "Pressing Space in Study mode must reveal answer");
                const beforeShortcutReviewCount = sr.todayReviewedCount;
                const activeCardBeforeSpace = sr.currentCard.id;
                keyClick(Qt.Key_Space);
                wait(60);
                check(sr.todayReviewedCount === beforeShortcutReviewCount
                    && srView.answerRevealed === true
                    && sr.currentCard.id === activeCardBeforeSpace,
                    "Pressing Space again after answer is revealed must NOT submit a rating or advance to the next card");
                keyClick(Qt.Key_2);
                wait(60);
                check(sr.todayReviewedCount === beforeShortcutReviewCount + 1 && srView.answerRevealed === false,
                    "Pressing '2' (Good) when answer is revealed must submit 'good' rating and advance card");
                keyClick(Qt.Key_Z, Qt.ControlModifier);
                wait(60);
                check(sr.todayReviewedCount === beforeShortcutReviewCount,
                    "Pressing Ctrl+Z in Study mode must undo last review");
                keyClick(Qt.Key_M);
                wait(60);
                check(sr.studyMode === "matching", "Pressing 'M' in Study mode from flashcard must cycle studyMode to 'matching'");

                // Verify Multiple Choice ('mc') mode (4 options, reveal all 4 answers after selection)
                sr.studyMode = "mc";
                srView.resetCardInteraction();
                tryVerify(() => findChild(srView, "srMultipleChoiceGrid") !== null
                    && findChild(srView, "srMcOption-3") !== null, 3000);
                wait(60);
                const mcGrid = findChild(srView, "srMultipleChoiceGrid");
                const mcOpt0 = findChild(srView, "srMcOption-0");
                const mcOpt3 = findChild(srView, "srMcOption-3");
                const mcTerm0 = findChild(srView, "srMcOptionTerm-0");
                const mcDef0 = findChild(srView, "srMcOptionDef-0");
                check(!!mcGrid && mcGrid.visible && srView.multipleChoiceOptions.length === 4 && !!mcOpt0 && !!mcOpt3,
                    "Multiple Choice mode must display 4 option buttons instead of Reveal Answer button");
                check(revealBtn.visible === false, "Reveal Answer button must be hidden in Multiple Choice mode");
                check(mcTerm0.visible === false, "Before selecting an option in MC mode, option term should be hidden");
                // Pressing Space before staging any option in MC mode must not reveal
                keyClick(Qt.Key_Space);
                wait(30);
                check(srView.answerRevealed === false && srView.pendingChoiceIndex === -1,
                    "Pressing Space in MC mode when no option is staged must not reveal the answer");
                // Stage option B with '2', then stage option A with 'A', then confirm with Space
                keyClick(Qt.Key_2);
                wait(40);
                check(srView.answerRevealed === false && srView.pendingChoiceIndex === 1,
                    "Pressing '2' in MC mode before reveal must stage option B (index 1) without revealing yet");
                keyClick(Qt.Key_A);
                wait(40);
                const pendingBadge0 = findChild(srView, "srMcOptionPendingBadge-0");
                check(srView.answerRevealed === false && srView.pendingChoiceIndex === 0 && !!pendingBadge0 && pendingBadge0.visible,
                    "Pressing 'A' in MC mode before reveal must stage option A (index 0) and show Space badge");
                // Regression: pressing 'd' / 'D' repeatedly in MC mode (with Smart Mix enabled) never jumps exercise or card
                const mcCardIdBeforeD = sr.currentCard.id;
                sr.smartMixEnabled = true;
                for (const dKey of [Qt.Key_D, Qt.Key_D]) {
                    keyClick(dKey);
                    wait(40);
                    check(sr.studyMode === "mc" && sr.currentCard.id === mcCardIdBeforeD
                        && srView.answerRevealed === false && srView.pendingChoiceIndex === 3,
                        "Pressing 'd' in MC mode must stage option D without jumping exercise or card");
                }
                check(sr.interactionLocked === true,
                    "Staging option D in MC mode must set sr.interactionLocked === true");
                keyClick(Qt.Key_A);
                wait(40);
                keyClick(Qt.Key_Space);
                wait(60);
                check(srView.answerRevealed === true && srView.selectedChoiceIndex === 0,
                    "Pressing Space after staging an option in MC mode must confirm selection and reveal the answer");
                keyClick(Qt.Key_D);
                wait(40);
                check(sr.studyMode === "mc" && sr.currentCard.id === mcCardIdBeforeD && srView.answerRevealed === true,
                    "Pressing 'd' after MC reveal (before grading) must not jump to another exercise");
                sr.smartMixEnabled = false;
                check(enViRow.visible === false,
                    "Bottom EN|VI definition row must be hidden in Multiple Choice mode since options already show definitions");
                for (let idx = 0; idx < 4; idx++) {
                    const optBtn = findChild(srView, "srMcOption-" + idx);
                    const tItem = findChild(srView, "srMcOptionTerm-" + idx);
                    const dItem = findChild(srView, "srMcOptionDef-" + idx);
                    const viItem = findChild(srView, "srMcOptionMeaningVi-" + idx);
                    check(!!tItem && tItem.visible,
                        "After selecting an option in MC mode, all 4 options must show their term (failed at index " + idx + ")");
                    if (optBtn.isRight || optBtn.isChosen) {
                        check(optBtn.detailsExpanded === true && dItem.visible === true,
                            "Chosen and correct options must show their definition by default");
                    } else {
                        check(optBtn.detailsExpanded === false && dItem.visible === false,
                            "Unchosen distractor options must keep their definition hidden until hovered");
                        optBtn.forceHoverDetail = true;
                        check(optBtn.detailsExpanded === true && dItem.visible === true && (!optBtn.modelData.meaningVi || viItem.visible === true),
                            "Hovering an unchosen distractor option must slide open its EN and VI definition lines");
                        optBtn.forceHoverDetail = false;
                    }
                }

                // Verify legacy 'rmc' and 'reverse' studyMode values normalize automatically to 'matching'
                sr.studyMode = "rmc";
                wait(30);
                check(sr.studyMode === "matching",
                    "Setting legacy studyMode 'rmc' must normalize to 'matching', got: " + sr.studyMode);
                sr.studyMode = "reverse";
                wait(30);
                check(sr.studyMode === "matching",
                    "Setting legacy studyMode 'reverse' must normalize to 'matching', got: " + sr.studyMode);

                // Verify Smart Mix mode button re-enables random rotation across [matching, mc, cloze]
                mouseClick(findChild(srView, "srStudyMode-smart"));
                wait(40);
                check(sr.smartMixEnabled === true && ["matching", "mc", "cloze"].includes(sr.studyMode),
                    "Clicking Smart Mix must enable smartMixEnabled and select an active mode");

                sr.smartMixEnabled = false;
                sr.studyMode = "flashcard";
                srView.resetCardInteraction();

                // Ensure saveToFile completes
                sr.saveToFile();
                tryCompare(sr, "persistenceBusy", false, 4000);

                console.info("SR_RUNTIME_PASS", checks);
            } catch (e) {
                console.error("SR_RUNTIME_FAIL", e.message, e.stack);
            }
            Qt.quit();
        }
    }

    Timer {
        interval: 200
        running: true
        onTriggered: test.run()
    }
}
'''

ABYSS_PERIMETER_QML = r'''
pragma ComponentBehavior: Bound
import QtQuick
import QtTest
import Quickshell
import qs
import qs.services
import qs.modules.common
import qs.modules.abyss
import qs.modules.regionSelector

ShellRoot {
    id: root
    Component.onCompleted: Quickshell.watchFiles = false
    AbyssPerimeter { id: perimeter }
    OptionsToolbar { id: testRegionToolbar; visible: false }
    TestCase {
        id: tc
        parent: perimeter.outputHosts.length > 0 ? perimeter.outputHosts[0].contentItem : null
        name: "AbyssPerimeterSRTest"
        when: false
        optional: true
        property int checks: 0
        function check(v, msg) {
            checks++;
            if (!v) throw new Error(msg);
        }
        function runTest() {
            try {
                tryCompare(Config, "ready", true, 5000);
                tryCompare(AlisIntergration, "initialProbeDone", true, 5000);
                AlisIntergration.demandSpacedRepetition();
                tryCompare(AlisIntergration, "spacedRepetitionEnabled", true, 5000);
                tryCompare(SpacedRepetition, "ready", true, 5000);
                const sr = AlisIntergration.spacedRepetition;
                check(!!sr && SpacedRepetition.available && SpacedRepetition.enabled, "SpacedRepetition proxy not bound");
                GlobalStates.shellEntryReady = true;
                GlobalStates.deferredPanelsReady = true;
                tryVerify(() => perimeter.outputHosts.length > 0 && perimeter.outputHosts[0].nativeFieldReady, 6000);
                const win = perimeter.outputHosts[0];
                check(findChild(win.contentItem, "dashboardSpacedRepetitionPageLoader") === null,
                    "Spaced Repetition must not mount as a Dashboard tab loader inside AbyssPerimeter");
                sr.openOverlay();
                tryVerify(() => findChild(win.contentItem, "spacedRepetitionStandaloneWorkspace") !== null
                    && findChild(win.contentItem, "dashboardSpacedRepetition") !== null, 5000);
                const srView = findChild(win.contentItem, "dashboardSpacedRepetition");
                tryVerify(() => srView.visible && srView.presentationActive, 3000);
                wait(150);
                // Verify Study shortcuts work inside AbyssPerimeter after switching to Spaced Repetition tab
                srView.subTab = "study";
                sr.smartMixEnabled = true;
                sr.studyMode = "cloze";
                srView.resetCardInteraction();
                wait(80);
                const beforePerimeterClozeRev = sr.todayReviewedCount;
                keyClick(Qt.Key_2);
                wait(80);
                check(srView.answerRevealed === true && srView.selectedChoiceIndex === 1,
                    "Pressing '2' in Cloze Reading inside AbyssPerimeter Smart Mix must select option 1 and reveal answer");
                keyClick(Qt.Key_3);
                wait(80);
                check(sr.todayReviewedCount === beforePerimeterClozeRev + 1,
                    "Pressing '3' after reveal in Cloze Reading inside AbyssPerimeter Smart Mix must submit rating");
                sr.undoLastReview();
                sr.smartMixEnabled = false;
                sr.studyMode = "flashcard";
                srView.resetCardInteraction();
                wait(80);
                keyClick(Qt.Key_Space);
                wait(80);
                check(srView.answerRevealed === true,
                    "Space shortcut must reveal flashcard answer inside AbyssPerimeter Study tab");
                srView.resetCardInteraction();
                srView.subTab = "capture";
                let composerFront = null;
                tryVerify(() => {
                    composerFront = findChild(srView, "srComposerFront");
                    return composerFront && composerFront.visible && composerFront.width > 100;
                }, 5000);
                wait(150);

                // 1. Click & type into srComposerFront inside AbyssPerimeter without focus theft
                composerFront.text = "";
                mouseClick(composerFront);
                wait(150);
                check(composerFront.activeFocus === true && composerFront.cursorVisible === true,
                    "srComposerFront lost activeFocus or cursorVisible inside AbyssPerimeter");
                check(win.activeWindowFocusItem === composerFront,
                    "AbyssPerimeter.activeWindowFocusItem did not track srComposerFront");
                keyClick(Qt.Key_A);
                keyClick(Qt.Key_L);
                keyClick(Qt.Key_L);
                keyClick(Qt.Key_O);
                keyClick(Qt.Key_T);
                wait(80);
                check(composerFront.text.toLowerCase() === "allot",
                    "keyClick typing into srComposerFront inside AbyssPerimeter failed: " + composerFront.text);

                // 2. Toggle Bulk Syntax Guide and close with physical Escape inside AbyssPerimeter
                const guideBtn = findChild(srView, "srBulkSyntaxGuideButton");
                const guidePanel = findChild(srView, "srBulkSyntaxGuidePanel");
                mouseClick(guideBtn);
                tryCompare(srView, "bulkShowSyntaxGuide", true, 1000);
                check(guidePanel.visible === true, "srBulkSyntaxGuidePanel did not open inside AbyssPerimeter");
                keyClick(Qt.Key_Escape);
                tryCompare(srView, "bulkShowSyntaxGuide", false, 1000);
                check(sr.isOpen === true, "Escape while closing Bulk Syntax Guide must not close standalone Spaced Repetition overlay");

                // 3. Switch to Library, click & type into srLibrarySearch inside AbyssPerimeter
                srView.subTab = "library";
                let libSearchField = null;
                tryVerify(() => {
                    libSearchField = findChild(srView, "srLibrarySearch");
                    return libSearchField && libSearchField.visible && libSearchField.width > 100;
                }, 4000);
                wait(100);
                libSearchField.text = "";
                mouseClick(libSearchField);
                wait(150);
                check(libSearchField.activeFocus === true && libSearchField.cursorVisible === true,
                    "srLibrarySearch lost activeFocus or cursorVisible inside AbyssPerimeter");
                check(win.activeWindowFocusItem === libSearchField,
                    "AbyssPerimeter.activeWindowFocusItem did not track srLibrarySearch");
                keyClick(Qt.Key_A);
                keyClick(Qt.Key_L);
                keyClick(Qt.Key_L);
                keyClick(Qt.Key_O);
                keyClick(Qt.Key_T);
                tryVerify(() => srView.filteredLibraryCards.some(c => c.term === "allot" && c.deck === "English Vocabulary"), 2000);

                // 4. Verify OptionsToolbar initializes to Copy/Screenshot (0) + RectCorners/Square (0) and highlights Active Tab immediately
                check(testRegionToolbar.action === 0 && testRegionToolbar.selectionMode === 0,
                    `Expected OptionsToolbar to initialize to action=0 (Screenshot) and selectionMode=0 (Square), got action=${testRegionToolbar.action}, selectionMode=${testRegionToolbar.selectionMode}`);
                const actionTabBar = findChild(testRegionToolbar, "regionActionTabBar");
                const modeTabBar = findChild(testRegionToolbar, "regionModeTabBar");
                const actionIndicator = findChild(actionTabBar, "activeIndicator");
                const modeIndicator = findChild(modeTabBar, "activeIndicator");
                check(!!actionIndicator && actionIndicator.width > 0 && !!modeIndicator && modeIndicator.width > 0,
                    `Expected OptionsToolbar activeIndicator width > 0 on initial open, got action=${actionIndicator?.width}, mode=${modeIndicator?.width}`);
                check(actionIndicator.targetItem?.toggled === true && modeIndicator.targetItem?.toggled === true,
                    "Expected OptionsToolbar active tab buttons to have toggled === true for colPrimaryContainer background");

                // 4b. Verify Edit Dashboard Layout header buttons removed in favor of external dock and input cursor/typing inside AbyssPerimeter
                sr.close();
                GlobalStates.dashboardOpen = true;
                GlobalStates.dashboardPageId = "dashboard";
                tryVerify(() => findChild(win.contentItem, "dashboardEditLayoutButton") !== null, 4000);
                const editBtn = findChild(win.contentItem, "dashboardEditLayoutButton");
                check(findChild(win.contentItem, "dashboardCreateCustomTab") === null
                    && findChild(win.contentItem, "dashboardDeleteCustomTab") === null
                    && findChild(win.contentItem, "dashboardSetDefaultTab") === null
                    && findChild(win.contentItem, "dashboardRenameCustomTab") === null
                    && findChild(win.contentItem, "dashboardCustomTabActions") === null,
                    "Inline Add/Rename/Delete/SetDefault header buttons must be removed in favor of external dock");
                check(!!editBtn,
                    "Missing Edit Dashboard Layout header button inside AbyssPerimeter");
                editBtn.clicked();
                tryVerify(() => (findChild(win.contentItem, "dashboardTabReorderHandle")?.visible ?? false)
                    && findChild(win.contentItem, "dashboardToolbarActionCreateTab") !== null
                    && findChild(win.contentItem, "dashboardLeftPagePill_dashboard") !== null
                    && findChild(win.contentItem, "dashboardToolbarTabName") !== null, 3000);
                const toolbarCreateBtn = findChild(win.contentItem, "dashboardToolbarActionCreateTab");
                const dashboardPagePill = findChild(win.contentItem, "dashboardLeftPagePill_dashboard");
                const leftIconPicker = findChild(win.contentItem, "dashboardLeftTabIconPicker");
                const tabNameInput = findChild(win.contentItem, "dashboardToolbarTabName");
                check(!!dashboardPagePill && !!leftIconPicker,
                    "Missing split Left Tabs dock page pill or Tab Icon picker controls");
                tryVerify(() => {
                    if (!toolbarCreateBtn.visible || !toolbarCreateBtn.enabled || !dashboardPagePill.visible)
                        return false;
                    if (dashboardPagePill.width <= 40 || dashboardPagePill.height <= 16)
                        return false;
                    const pt = dashboardPagePill.mapToItem(win.contentItem, dashboardPagePill.width * 0.5, dashboardPagePill.height * 0.5);
                    return pt.x > 0 && pt.y > 0;
                }, 3000);
                wait(260);
                const dashboardHeaderIcon = findChild(win.contentItem, "dashboardPageIcon0");
                check(!!dashboardHeaderIcon, "Missing dashboardPageIcon0 in DashboardHeader");
                const origDashboardIcon = dashboardHeaderIcon.text;
                mouseClick(dashboardPagePill);
                tryVerify(() => leftIconPicker.visible, 2500);
                const headphonesPreset = findChild(leftIconPicker, "dashboardToolbarTabIconPreset_headphones");
                const iconInput = findChild(leftIconPicker, "dashboardToolbarTabIconInput");
                check(!!headphonesPreset && !!iconInput,
                    "Missing Tab Icon picker presets/input in Left Tabs dock");
                headphonesPreset.clicked();
                tryVerify(() => dashboardHeaderIcon.text === "headphones"
                    && iconInput.text === "headphones", 2000);
                const resetIconBtn = findChild(leftIconPicker, "dashboardToolbarTabIconReset");
                tryVerify(() => !!resetIconBtn && resetIconBtn.visible, 2000);
                resetIconBtn.clicked();
                tryVerify(() => dashboardHeaderIcon.text === origDashboardIcon
                    && iconInput.text === "", 2000);
                mouseClick(dashboardPagePill);
                tryVerify(() => !leftIconPicker.visible, 2000);
                wait(100);
                toolbarCreateBtn.clicked();
                tryVerify(() => tabNameInput.visible && tabNameInput.width > 80, 2000);
                wait(150);
                check(tabNameInput.activeFocus === true && tabNameInput.cursorVisible === true,
                    "dashboardCustomTabNameInput must retain activeFocus and cursorVisible inside AbyssPerimeter");
                keyClick(Qt.Key_W);
                keyClick(Qt.Key_O);
                keyClick(Qt.Key_R);
                keyClick(Qt.Key_K);
                wait(60);
                check(tabNameInput.text.toLowerCase() === "work",
                    "Typing into dashboardCustomTabNameInput inside AbyssPerimeter did not update text: " + tabNameInput.text);
                keyClick(Qt.Key_Escape);
                wait(60);
                keyClick(Qt.Key_Escape);
                wait(60);

                // 5. Verify WallpaperLauncherContent inside AbyssPerimeter receives focus and navigates with Vim h/j/k/l keys
                GlobalStates.dashboardOpen = false;
                GlobalStates.wallpaperLauncherOpen = true;
                tryVerify(() => findChild(win.contentItem, "wallpaperLauncherContent") !== null, 4000);
                const wallContent = findChild(win.contentItem, "wallpaperLauncherContent");
                const wallCarousel = findChild(wallContent, "wallpaperCarousel");
                const wallSearch = findChild(wallContent, "wallpaperSearch");
                wallCarousel.entries = [
                    { path: "/tmp/wall1.png", name: "wall1.png", relativePath: "wall1.png", folder: "" },
                    { path: "/tmp/wall2.png", name: "wall2.png", relativePath: "wall2.png", folder: "" },
                    { path: "/tmp/wall3.png", name: "wall3.png", relativePath: "wall3.png", folder: "" }
                ];
                wait(250);
                check(wallContent.activeFocus === true && (!wallSearch || wallSearch.activeFocus === false),
                    "WallpaperLauncherContent should have activeFocus on open (with search unfocused so h/j/k/l navigate)");
                const initialIdx = wallContent.currentIndex;
                keyClick(Qt.Key_L);
                wait(60);
                check(wallContent.currentIndex === initialIdx + 1,
                    `Pressing 'l' in Change Wallpaper should increment currentIndex from ${initialIdx} to ${initialIdx + 1}, got ${wallContent.currentIndex}`);
                keyClick(Qt.Key_H);
                wait(60);
                check(wallContent.currentIndex === initialIdx,
                    `Pressing 'h' in Change Wallpaper should decrement currentIndex back to ${initialIdx}, got ${wallContent.currentIndex}`);
                keyClick(Qt.Key_J);
                wait(60);
                check(wallContent.currentIndex === initialIdx + 1,
                    `Pressing 'j' in Change Wallpaper should increment currentIndex to ${initialIdx + 1}, got ${wallContent.currentIndex}`);
                keyClick(Qt.Key_K);
                wait(60);
                check(wallContent.currentIndex === initialIdx,
                    `Pressing 'k' in Change Wallpaper should decrement currentIndex back to ${initialIdx}, got ${wallContent.currentIndex}`);

                console.info("SR_ABYSS_PERIMETER_PASS", checks);
            } catch (e) {
                console.error("SR_RUNTIME_FAIL", e.message, e.stack);
            }
            Qt.quit();
        }
    }
    Timer { interval: 100; running: true; onTriggered: tc.runTest() }
}
'''


OFFSCREEN_CONTEXT_MENU_STUB = """import QtQuick
Loader {
    id: root
    active: false
    property var model: []
    property Item anchorItem: parent
    property real padding: 4
    property bool noSmoothClosing: false
    property bool closeOnFocusLost: true
    property bool keyboardGrab: true
    property bool closeOnHoverLost: true
    property bool closeOnHoverLostAfterEntered: false
    property int closeOnHoverLostDelay: 500
    property bool anchorHovered: false
    property bool closeOnOutsideClick: false
    property var anchorRect: null
    property var popupAdjustment: null
    property bool scaleContent: false
    property bool cursorSlide: false
    property var cursorAnchorWindow: null
    property real cursorAnchorX: 0
    property real cursorAnchorY: 0
    property real visualMargin: 8
    property bool popupAbove: true
    property int popupSide: 0
    property real ambientShadowWidth: 1
    property color panelFallbackColor: "transparent"
    property real panelRadius: 8
    property real panelBorderWidth: 0
    property color panelBorderColor: "transparent"
    signal focusCleared()
    function grabFocus() {}
    function close() { root.active = false }
    function requestOpen() { root.active = true }
    function requestOpenAt(x, y, newModel) { if (newModel !== undefined) root.model = newModel; root.active = true }
}
"""


def _install_offscreen_modules_overlay(folder: Path, host_root: Path) -> None:
    mod_link = folder / "modules"
    if mod_link.is_symlink():
        mod_link.unlink()
    mod_link.mkdir(parents=True, exist_ok=True)
    for child in (host_root / "modules").iterdir():
        if child.name == "common":
            common_dir = mod_link / "common"
            common_dir.mkdir(parents=True, exist_ok=True)
            for cchild in child.iterdir():
                if cchild.name == "widgets":
                    w_dir = common_dir / "widgets"
                    w_dir.mkdir(parents=True, exist_ok=True)
                    for wchild in cchild.iterdir():
                        if wchild.name == "ContextMenu.qml":
                            (w_dir / "ContextMenu.qml").write_text(OFFSCREEN_CONTEXT_MENU_STUB, encoding="utf-8")
                        else:
                            (w_dir / wchild.name).symlink_to(wchild)
                else:
                    (common_dir / cchild.name).symlink_to(cchild)
        else:
            (mod_link / child.name).symlink_to(child)


def main() -> None:
    if not INTERGRATION_ROOT.is_dir():
        print("SKIP: Spaced Repetition runtime test requires companion Alis-Intergration repo")
        raise SystemExit(0)
    with tempfile.TemporaryDirectory(prefix="alis-sr-runtime-") as tmp:
        folder = Path(tmp)
        for name in (
            "modules",
            "services",
            "GlobalStates.qml",
            "qmldir",
            "assets",
            "scripts",
            "defaults",
            "translations",
        ):
            (folder / name).symlink_to(ROOT / name)
        (folder / "shell.qml").write_text(QML, encoding="utf-8")

        def build_offscreen_env() -> dict[str, str]:
            e = dict(os.environ, QT_QPA_PLATFORM="offscreen", QT_QUICK_BACKEND=os.environ.get("QT_QUICK_BACKEND", "software"))
            for k in ("WAYLAND_DISPLAY", "DISPLAY", "NIRI_SOCKET", "HYPRLAND_INSTANCE_SIGNATURE"):
                e.pop(k, None)
            for kind in ("config", "state", "cache", "data"):
                d = folder / kind
                d.mkdir(parents=True, exist_ok=True)
                e[f"XDG_{kind.upper()}_HOME"] = str(d)
            return e

        use_offscreen = os.environ.get("QT_QPA_PLATFORM") == "offscreen"
        native_wayland = False
        ctx = nullcontext(build_offscreen_env()) if use_offscreen else private_wayland(folder, capture_focus=True)
        try:
            env = ctx.__enter__()
            if not use_offscreen and env is not None:
                native_wayland = True
        except RuntimeError:
            ctx = nullcontext(build_offscreen_env())
            env = ctx.__enter__()
            native_wayland = False

        try:
            if env is None:
                print("SKIP: Spaced Repetition runtime test requires a private Niri backend")
                raise SystemExit(0)
            if not native_wayland:
                _install_offscreen_modules_overlay(folder, ROOT)

            spec = importlib.util.spec_from_file_location("alis_intergration_manager", ROOT / "scripts/alis-intergration-manager.py")
            manager_mod = importlib.util.module_from_spec(spec)
            spec.loader.exec_module(manager_mod)
            data_home = Path(env.get("XDG_DATA_HOME", folder / "data"))
            integ_home = data_home / "alis-framework" / "alis-intergration"
            manager_mod.operate("install-base", integ_home, ROOT)
            manager_mod.operate("install-plugin", integ_home, ROOT, plugin_id="spaced_repetition", source_dir=INTERGRATION_ROOT)

            vault_dir = folder / "vault"
            vault_dir.mkdir(parents=True, exist_ok=True)
            for cfg_rel in (
                "config/alis-framework/alis/config.json",
                "config/alis/config.json",
                "config/illogical-impulse/config.json",
            ):
                cfg_file = folder / cfg_rel
                cfg_file.parent.mkdir(parents=True, exist_ok=True)
                sample = json.loads((ROOT / "defaults/config.json").read_text(encoding="utf-8"))
                sample["panelFamily"] = "abyss"
                sample["abyss"]["companion"]["enabled"] = False
                sample.setdefault("weather", {})["enable"] = False
                sample.setdefault("bar", {}).setdefault("weather", {})["enable"] = False
                sample.setdefault("todo", {}).setdefault("nexus", {})["vaultPath"] = str(vault_dir)
                sample["integrations"]["alisIntergration"]["spaced_repetition"] = True
                cfg_file.write_text(json.dumps(sample), encoding="utf-8")

            failures = (
                "SR_RUNTIME_FAIL",
                "ReferenceError:",
                "TypeError:",
                "Binding loop",
                "Unable to assign",
                "Cannot assign to non-existent property",
            )
            def has_failure(log_text: str) -> bool:
                for line in log_text.splitlines():
                    if "@services/Audio.qml" in line:
                        continue
                    if any(phrase in line for phrase in failures):
                        return True
                return False

            # Stage 0: Verify clean public empty-default (0 bundled personal cards) + >2 learning languages
            empty_res = run_qs(folder, dict(env, SR_RUNTIME_ACTION="empty"), timeout=30)
            if (
                empty_res.returncode
                or "SR_RUNTIME_EMPTY_MULTILANG_PASS" not in empty_res.stdout
                or has_failure(empty_res.stdout)
            ):
                print(empty_res.stdout)
                raise SystemExit(1)

            # Stage 1: Seed a synthetic temporary external catalog fixture + compact v6 store inside tmp
            # (exercises external catalog loading, Matching, MC, Cloze, Flashcard, Analytics, Capture, Library, and Restart)
            synthetic_catalog_path = folder / "synthetic-catalog.js"
            synthetic_cards_by_id = {
                "sr-b01-u01-01": ["allot", 1, "C1", 0, "/əˈlɒt/", "to give a particular share of time, money, or tasks to someone", "allocate a share", "We should allot twenty minutes to each workshop topic.", "allot", ["allot time to", "allot resources"], ["allocate", "assign"], ["withhold"]],
                "sr-b01-u01-02": ["ubiquitous", 2, "C1", 0, "/juːˈbɪk.wɪ.təs/", "seeming to be present or found everywhere at once", "found everywhere", "Pocket notebooks became ubiquitous among field researchers.", "ubiquitous", ["ubiquitous presence", "become ubiquitous"], ["omnipresent", "pervasive"], ["rare", "scarce"]],
                "sr-b01-u01-03": ["ephemeral", 2, "C1", 0, "/ɪˈfem.ər.əl/", "lasting for only a very short period of time", "short-lived", "Morning mist over the harbor is ephemeral after sunrise.", "ephemeral", ["ephemeral beauty", "ephemeral trend"], ["fleeting", "transient"], ["permanent", "enduring"]],
                "sr-b01-u01-04": ["alleviate", 1, "C1", 0, "/əˈliː.vi.eɪt/", "to make discomfort, strain, or a difficulty less severe", "ease or reduce", "Better acoustics help alleviate listener fatigue in large rooms.", "alleviate", ["alleviate strain", "alleviate pressure"], ["ease", "mitigate"], ["aggravate", "worsen"]],
                "sr-b01-u01-05": ["meticulous", 2, "C1", 0, "/məˈtɪk.jə.ləs/", "showing very careful attention to every small detail", "careful with details", "The archivist kept meticulous notes on every restoration step.", "meticulous", ["meticulous planning", "meticulous care"], ["thorough", "precise"], ["careless", "sloppy"]],
                "sr-b01-u01-06": ["candor", 0, "C1", 0, "/ˈkæn.dər/", "the quality of speaking openly, honestly, and directly", "open honesty", "Everyone valued her candor during the design retrospective.", "candor", ["speak with candor", "refreshing candor"], ["frankness", "honesty"], ["evasion"]],
                "sr-b01-u01-07": ["astute", 2, "C1", 0, "/əˈstjuːt/", "able to understand situations quickly and judge them accurately", "sharp and perceptive", "An astute editor spotted the subtle continuity gap right away.", "astute", ["astute observer", "astute judgment"], ["shrewd", "perceptive"], ["naive"]],
                "sr-b01-u01-08": ["resilient", 2, "B2", 0, "/rɪˈzɪl.jənt/", "able to recover quickly after setbacks or tough conditions", "quick to recover", "Coastal dunes remain resilient when native grasses hold the sand.", "resilient", ["resilient system", "remain resilient"], ["adaptable", "tough"], ["fragile"]],
                "sr-b01-u01-09": ["coherent", 2, "B2", 0, "/kəʊˈhɪə.rənt/", "clear, logical, and well organized as a single whole", "clear and logical", "The handbook presents a coherent roadmap for new contributors.", "coherent", ["coherent argument", "coherent plan"], ["logical", "structured"], ["incoherent"]],
                "sr-b01-u01-10": ["versatile", 2, "B2", 0, "/ˈvɜː.sə.taɪl/", "able to adapt smoothly to many different uses or tasks", "adaptable to many uses", "Cast iron cookware is versatile on both campfires and induction tops.", "versatile", ["versatile tool", "versatile material"], ["adaptable", "flexible"], ["rigid"]],
                "sr-b01-u01-11": ["tangible", 2, "B2", 0, "/ˈtæn.dʒə.bəl/", "clear, concrete, and definite enough to be observed or measured", "concrete and measurable", "Caching the index produced tangible startup speed gains.", "tangible", ["tangible results", "tangible benefit"], ["concrete", "palpable"], ["abstract"]],
                "sr-b01-u01-12": ["catalyst", 0, "B2", 0, "/ˈkæt.əl.ɪst/", "a person, idea, or event that sparks rapid meaningful change", "spark for change", "The open dataset acted as a catalyst for independent benchmarks.", "catalyst", ["act as a catalyst", "catalyst for change"], ["spark", "impetus"], ["deterrent"]],
            }
            synthetic_catalog_path.write_text(
                'var POS_NAMES = ["noun", "verb", "adjective", "adverb"];\n'
                'var LEVEL_SOURCES = ["Synthetic CEFR Fixture"];\n'
                f'var CARDS_BY_ID = {json.dumps(synthetic_cards_by_id, indent=2)};\n',
                encoding="utf-8",
            )
            sr_db_path = vault_dir / ".nexus" / "db" / "spaced-repetition.json"
            sr_db_path.parent.mkdir(parents=True, exist_ok=True)
            now_ms = 1762603200000
            sr_db_path.write_text(
                json.dumps({
                    "schemaVersion": 6,
                    "lexiconRevision": 3,
                    "compactBuiltinCatalog": True,
                    "builtinCatalogMode": "all",
                    "deletedBuiltins": [],
                    "defaultCreatedAt": now_ms,
                    "overridesById": {},
                    "progressById": {},
                    "customCards": [
                        {
                            "id": "sr-custom-de-1",
                            "category": "vocabulary",
                            "deck": "German Vocabulary",
                            "language": "de",
                            "term": "nachhaltig",
                            "headword": "nachhaltig",
                            "front": "nachhaltig",
                            "pos": "adjective",
                            "level": "B2",
                            "cefrLevel": "B2",
                            "definitionEn": "lasting and environmentally sustainable",
                            "meaning": "lasting and environmentally sustainable",
                            "back": "lasting and environmentally sustainable",
                            "example": "Wir planen eine nachhaltig gestaltete Lösung.",
                            "state": "new",
                            "interval": 0,
                            "ease": 250,
                            "reps": 0,
                            "dueAt": now_ms,
                            "createdAt": now_ms,
                        },
                        {
                            "id": "sr-custom-ja-1",
                            "category": "vocabulary",
                            "deck": "Japanese Vocabulary",
                            "language": "ja",
                            "term": "勉強する",
                            "headword": "勉強する",
                            "front": "勉強する",
                            "pos": "verb",
                            "definitionEn": "to study or learn a subject",
                            "meaning": "to study or learn a subject",
                            "back": "to study or learn a subject",
                            "example": "毎日新しい言葉を勉強する。",
                            "state": "new",
                            "interval": 0,
                            "ease": 250,
                            "reps": 0,
                            "dueAt": now_ms,
                            "createdAt": now_ms,
                        },
                        {
                            "id": "sr-custom-fr-1",
                            "category": "vocabulary",
                            "deck": "French Vocabulary",
                            "language": "fr",
                            "term": "éphémère",
                            "headword": "éphémère",
                            "front": "éphémère",
                            "pos": "adjective",
                            "definitionEn": "short-lived or momentary",
                            "meaning": "short-lived or momentary",
                            "back": "short-lived or momentary",
                            "example": "La brume matinale est éphémère.",
                            "state": "new",
                            "interval": 0,
                            "ease": 250,
                            "reps": 0,
                            "dueAt": now_ms,
                            "createdAt": now_ms,
                        },
                    ],
                    "historyByDay": {},
                    "nextId": 100,
                }),
                encoding="utf-8",
            )

            catalog_env = dict(env, ALIS_SR_CATALOG_PATH=str(synthetic_catalog_path))
            result = run_qs(folder, catalog_env, timeout=35)
            if (
                result.returncode
                or "SR_RUNTIME_PASS" not in result.stdout
                or has_failure(result.stdout)
            ):
                print(result.stdout)
                raise SystemExit(1)

            restarted = run_qs(folder, dict(catalog_env, SR_RUNTIME_ACTION="restart"), timeout=25)
            if (
                restarted.returncode
                or "SR_RUNTIME_RESTART_PASS" not in restarted.stdout
                or has_failure(restarted.stdout)
            ):
                print(restarted.stdout)
                raise SystemExit(1)

            abyss_stdout = ""
            if native_wayland:
                # Real images are a prerequisite for ThumbnailImage's fallback path.
                # Keep them private: shared/missing /tmp/wall*.png caused unrelated
                # image errors and binding loops to fail the input regression gate.
                abyss_qml = ABYSS_PERIMETER_QML
                def png_chunk(kind, data):
                    return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))
                for index, rgb in enumerate(((24, 80, 128), (80, 48, 120), (40, 100, 64)), 1):
                    image_path = folder / ("wall%d.png" % index)
                    image_path.write_bytes(b"\x89PNG\r\n\x1a\n"
                        + png_chunk(b"IHDR", struct.pack(">IIBBBBB", 32, 24, 8, 2, 0, 0, 0))
                        + png_chunk(b"IDAT", zlib.compress((b"\x00" + bytes(rgb) * 32) * 24))
                        + png_chunk(b"IEND", b""))
                    abyss_qml = abyss_qml.replace("/tmp/wall%d.png" % index, str(image_path))
                (folder / "shell.qml").write_text(abyss_qml, encoding="utf-8")
                abyss_res = run_qs(folder, dict(catalog_env, QSG_RHI_BACKEND="opengl"), timeout=30)
                if (
                    abyss_res.returncode
                    or "SR_ABYSS_PERIMETER_PASS" not in abyss_res.stdout
                    or has_failure(abyss_res.stdout)
                ):
                    print(abyss_res.stdout)
                    raise SystemExit(1)
                abyss_stdout = abyss_res.stdout
            else:
                print("SKIP: SR_ABYSS_PERIMETER_STAGE requires native Wayland + OpenGL (offscreen mode ran SR_RUNTIME_EMPTY_MULTILANG_PASS + SR_RUNTIME_PASS + SR_RUNTIME_RESTART_PASS)")

            for line in (empty_res.stdout + result.stdout + restarted.stdout + abyss_stdout).splitlines():
                if any(tag in line for tag in ("SR_RUNTIME_EMPTY_MULTILANG_PASS", "SR_RUNTIME_PASS", "SR_RUNTIME_RESTART_PASS", "SR_ABYSS_PERIMETER_PASS")):
                    print(line)
        finally:
            ctx.__exit__(None, None, None)


if __name__ == "__main__":
    main()

