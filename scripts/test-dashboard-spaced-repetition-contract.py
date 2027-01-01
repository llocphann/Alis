#!/usr/bin/env python3
"""Contract & unit test suite for the Dashboard Spaced Repetition tab, SM-2+ engine,
automated zero-markup syntax parser, and English/German CEFR (A1-C2) lexicon."""

from __future__ import annotations

import json
import os
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
INTERGRATION_ROOT = Path(os.environ.get("ALIS_INTERGRATION_ROOT", str(ROOT.parent / "Alis-Intergration"))).resolve()
PLUGIN_SR = INTERGRATION_ROOT / "plugins" / "spaced_repetition"


def run_node_engine_tests() -> None:
    node_script = r"""
const fs = require("fs");
const vm = require("vm");
const assert = require("assert");

assert.strictEqual(
    fs.existsSync("plugins/spaced_repetition/services/SpacedRepetitionEssential4000.js"),
    false,
    "Personal Essential 4000 vocabulary catalog must not be bundled in the public repo"
);

const promptsCode = fs.readFileSync("plugins/spaced_repetition/services/SpacedRepetitionPrompts.js", "utf8")
    .replace(/^\.pragma\s+library\s*$/m, "");
const lexiconCode = fs.readFileSync("plugins/spaced_repetition/services/SpacedRepetitionLexicon.js", "utf8")
    .replace(/^\.pragma\s+library\s*$/m, "");
const engineCode = fs.readFileSync("plugins/spaced_repetition/services/SpacedRepetitionEngine.js", "utf8")
    .replace(/^\.pragma\s+library\s*$/m, "")
    .replace(/^\.import\s+"SpacedRepetitionPrompts\.js"\s+as\s+Prompts\s*$/m, "")
    .replace(/^\.import\s+"SpacedRepetitionLexicon\.js"\s+as\s+Lexicon\s*$/m, "");

function buildSyntheticCatalog() {
    const cardsById = {
        "sr-b01-u01-10": ["hide", 1, "A2", 0, "/haɪd/", "to move out of sight so others cannot see you", "", "The children will hide behind the oak tree.", "hide", ["hide from"], ["conceal"], ["reveal"]],
        "sr-b01-u01-11": ["allot", 1, "C1", 0, "/əˈlɒt/", "to give a particular share of time, money, or resources to someone or something", "", "The team will allot two hours to testing.", "allot", ["allot time"], ["allocate"], ["withhold"]]
    };
    const posNames = ["noun", "verb", "adjective", "adverb"];
    const levelSources = ["Cambridge EVP"];
    const byWord = {};
    for (const [cid, row] of Object.entries(cardsById)) {
        const entry = {
            id: cid,
            word: row[0],
            pos: posNames[row[1]],
            level: row[2],
            levelSource: levelSources[row[3]],
            phonetic: row[4],
            definitionEn: row[5],
            meaningVi: row[6],
            example: row[7],
            clozeTarget: row[8],
            clozeText: row[7].replace(row[8], `{{c1::${row[8]}::${posNames[row[1]]}}}`),
            collocations: row[9],
            synonyms: row[10],
            antonyms: row[11]
        };
        byWord[row[0].toLowerCase()] = entry;
    }
    return {
        LEXICON_REVISION: 3,
        CARDS_BY_ID: cardsById,
        lookupByCardId(cid) {
            const row = cardsById[cid];
            if (!row) return null;
            return byWord[row[0].toLowerCase()];
        },
        lookupByWord(word) {
            return byWord[String(word || "").trim().toLowerCase()] || null;
        }
    };
}

const promptsSandbox = { console, Math, Date, JSON, Array, Object, String, Number, Boolean, RegExp };
vm.createContext(promptsSandbox);
vm.runInContext(promptsCode, promptsSandbox, { filename: "SpacedRepetitionPrompts.js" });

const sandbox = { console, Math, Date, JSON, Array, Object, String, Number, Boolean, RegExp, Prompts: promptsSandbox };
vm.createContext(sandbox);
vm.runInContext(lexiconCode, sandbox, { filename: "SpacedRepetitionLexicon.js" });
sandbox.Lexicon = sandbox;
vm.runInContext(engineCode, sandbox, { filename: "SpacedRepetitionEngine.js" });

// 1. Test Multi-Language Detection, Heuristic CEFR A1-C2 & German Article/Suffix Inference
assert.strictEqual(sandbox.analyzeTerm("book", "en").cefrLevel, "A1");
assert.strictEqual(sandbox.analyzeTerm("book", "en").language, "en");
const heuristicC1 = sandbox.analyzeTerm("unquestionably", "en");
assert.ok(["B2", "C1", "C2"].includes(heuristicC1.cefrLevel), `Expected B2-C2 for 'unquestionably', got ${heuristicC1.cefrLevel}`);
assert.strictEqual(sandbox.analyzeTerm("", "en").cefrLevel, "");

// Multi-language (>2) detection & normalization
const defaultLangOpts = sandbox.normalizeOptions({});
assert.deepStrictEqual(Array.from(defaultLangOpts.learningLanguages), ["en", "de", "ja"]);
assert.strictEqual(defaultLangOpts.nativeLanguage, "");
const customLangOpts = sandbox.normalizeOptions({ learningLanguages: ["en", "de", "ja", "ko", "fr", "sv"], defaultLanguage: "es", nativeLanguage: "en" });
assert.deepStrictEqual(Array.from(customLangOpts.learningLanguages), ["es", "en", "de", "ja", "ko", "fr", "sv"]);
assert.strictEqual(sandbox.detectLanguage("勉強する", ""), "ja");
assert.strictEqual(sandbox.detectLanguage("한국어", ""), "ko");
assert.strictEqual(sandbox.detectLanguage("bonjour", "fr"), "fr");
assert.strictEqual(sandbox.languageMeta("ja").deckName, "Japanese Vocabulary");
assert.strictEqual(sandbox.languageMeta("sv").deckName, "SV Vocabulary");

// 2. Test German Article/Gender + Suffix Inference
const deSamples = [
    { term: "der Bahnhof", gender: "der", headword: "Bahnhof" },
    { term: "die Sehenswürdigkeit", gender: "die", headword: "Sehenswürdigkeit" },
    { term: "die Herausforderung", gender: "die", headword: "Herausforderung" },
    { term: "die Erkenntnis", gender: "die", headword: "Erkenntnis" },
    { term: "beeinträchtigen", gender: "", headword: "beeinträchtigen" },
    { term: "unabdingbar", gender: "", headword: "unabdingbar" }
];
for (const exp of deSamples) {
    const info = sandbox.analyzeTerm(exp.term, exp.gender ? "" : "de");
    assert.strictEqual(info.language, "de", `Expected 'de' for ${exp.term}`);
    assert.strictEqual(info.gender, exp.gender, `Expected gender '${exp.gender}' for ${exp.term}, got '${info.gender}'`);
    assert.strictEqual(info.headword, exp.headword, `Expected headword '${exp.headword}' for ${exp.term}`);
    assert.ok(["A1", "A2", "B1", "B2", "C1", "C2"].includes(info.cefrLevel), `Expected valid CEFR level for ${exp.term}, got ${info.cefrLevel}`);
}

// German suffix gender inference for uncurated nouns
assert.strictEqual(sandbox.inferGermanArticle("Freundschaft"), "die");
assert.strictEqual(sandbox.inferGermanArticle("Mädchen"), "das");
assert.strictEqual(sandbox.inferGermanArticle("Eigentum"), "das");
assert.strictEqual(sandbox.inferGermanArticle("Kapitalismus"), "der");

// 3. Test Auto-Cloze Generation (zero manual markup needed, including German umlaut boundaries & separable verbs)
const autoClozeEn = sandbox.autoGenerateCloze("ephemeral", "Fashion is by nature ephemeral.");
assert.strictEqual(autoClozeEn, "Fashion is by nature {{c1::ephemeral}}.");
const autoClozeDe = sandbox.autoGenerateCloze("die Herausforderung", "Der Klimawandel ist eine globale Herausforderung.");
assert.strictEqual(autoClozeDe, "Der Klimawandel ist eine globale {{c1::Herausforderung}}.");
const autoClozeUmlautStart = sandbox.autoGenerateCloze("der Überblick", "Das Dashboard gibt einen klaren Überblick über alle Karten.", "der");
assert.strictEqual(autoClozeUmlautStart, "Das Dashboard gibt einen klaren {{c1::Überblick}} über alle Karten.");
const autoClozeEszettEnd = sandbox.autoGenerateCloze("groß", "Der Erfolg war groß.", "");
assert.strictEqual(autoClozeEszettEnd, "Der Erfolg war {{c1::groß}}.");
const autoClozeSeparable1 = sandbox.autoGenerateCloze("sich auseinandersetzen mit", "Er setzt sich intensiv mit dem Thema auseinander.", "sich");
assert.strictEqual(autoClozeSeparable1, "Er {{c1::setzt}} sich intensiv mit dem Thema {{c2::auseinander}}.");
const autoClozeSeparable2 = sandbox.autoGenerateCloze("widerspiegeln", "Die Statistiken spiegeln deinen täglichen Lernfortschritt genau wider.", "");
assert.strictEqual(autoClozeSeparable2, "Die Statistiken {{c1::spiegeln}} deinen täglichen Lernfortschritt genau {{c2::wider}}.");
assert.strictEqual(JSON.stringify(sandbox.extractAllClozeTargets(autoClozeSeparable1)), JSON.stringify(["setzt", "auseinander"]));

// Reflexive German verb with governed preposition preserves 'sich'
const reflexiveInfo = sandbox.analyzeTerm("sich auseinandersetzen mit", "de");
assert.strictEqual(reflexiveInfo.displayTerm, "sich auseinandersetzen mit");
const reflexiveCard = sandbox.normalizeCard({
    front: "sich auseinandersetzen mit",
    back: "to grapple with",
    example: "Er setzt sich intensiv mit dem Thema auseinander.",
    language: "de"
});
assert.strictEqual(reflexiveCard.front, "sich auseinandersetzen mit");
assert.strictEqual(reflexiveCard.clozeText, "Er {{c1::setzt}} sich intensiv mit dem Thema {{c2::auseinander}}.");

// mergeOnlineLookup must not overwrite verified CEFR level with offline heuristic fallback
const verifiedBase = Object.assign({}, sandbox.analyzeTerm("der Zusammenhang", "de"), {
    cefrLevel: "B1",
    level: "B1",
    levelConfidence: "verified",
    cefrSource: "DWDS"
});
const mergedWithFallback = sandbox.mergeOnlineLookup(verifiedBase, {
    ok: false,
    cefrLevel: "B2",
    cefrSource: "DWDS / Goethe Heuristic",
    levelConfidence: "heuristic"
});
assert.strictEqual(mergedWithFallback.cefrLevel, "B1", "Heuristic fallback must not overwrite verified B1 level");
assert.strictEqual(mergedWithFallback.levelConfidence, "verified");

// autoLookupLevel: false must suppress automatic CEFR assignment unless user explicitly sets cefrLevel
const suppressedLevelCard = sandbox.normalizeCard({
    front: "ubiquitous",
    back: "present everywhere"
}, Date.UTC(2026, 10, 2, 12, 0, 0), { autoLookupLevel: false, autoCloze: true });
assert.strictEqual(suppressedLevelCard.cefrLevel, "");

// 4. Test Zero-Markup Natural Input & Legacy Nexus SR Parser
const batchInput = [
    "# Sample comment line ignored",
    "ubiquitous - present, appearing, or found everywhere // Smartphones have become ubiquitous.",
    "die Herausforderung - challenge; demanding task // Das ist eine große Herausforderung.",
    "What is active recall? :: Actively retrieving information from memory strengthens retention.",
    "Term A ::: Definition A",
    "The mitochondrion is the ==powerhouse== of the cell.",
    "Legacy scheduled card :: Preserved schedule <!--SR:!2026-11-20,15,270-->",
    "Multi-line question",
    "?",
    "Multi-line answer line 1",
    "Multi-line answer line 2"
].join("\n");

const parsed = sandbox.parseQuickInput(batchInput, "Academic", "en", "vocabulary");
// Note: ::: produces 2 bidirectional cards, plus 6 other cards (indices 0..7) = 8 cards total
assert.strictEqual(parsed.length, 8, `Expected 8 parsed cards, got ${parsed.length}`);
assert.ok(["B2", "C1", "C2"].includes(parsed[0].cefrLevel));
assert.strictEqual(parsed[0].clozeText, "Smartphones have become {{c1::ubiquitous}}.");
assert.strictEqual(parsed[1].language, "de");
assert.strictEqual(parsed[1].gender, "die");
assert.strictEqual(parsed[2].category, "knowledge");
assert.strictEqual(parsed[3].front, "Term A");
assert.strictEqual(parsed[4].front, "Definition A");
assert.strictEqual(parsed[5].category, "cloze");
assert.strictEqual(parsed[5].clozeText, "The mitochondrion is the {{c1::powerhouse}} of the cell.");
assert.strictEqual(parsed[6].dueDate, "2026-11-20");
assert.strictEqual(parsed[6].interval, 15);
assert.strictEqual(parsed[6].ease, 270);
assert.ok(!parsed[6].back.includes("<!--SR:"), "Nexus HTML comment must be stripped from visible back");
assert.strictEqual(parsed[7].front, "Multi-line question");

const multiline = sandbox.parseQuickInput("Explain spaced repetition\n?\nReviewing at expanding intervals.", "Default", "en", "knowledge");
assert.strictEqual(multiline.length, 1);
assert.strictEqual(multiline[0].front, "Explain spaced repetition");
assert.strictEqual(multiline[0].back, "Reviewing at expanding intervals.");

// 5. Test SM-2+ Scheduling, Boost Multiplier, Lapse Retention & Leech Detection
const nowMs = Date.UTC(2026, 10, 2, 12, 0, 0);
let card = sandbox.normalizeCard({
    id: "test-1",
    front: "resilient",
    back: "able to recover quickly",
    example: "Children are remarkably resilient."
}, nowMs);

const baseOpts = sandbox.normalizeOptions({
    boostMultiplier: 1.0,
    lapseMultiplier: 0.5,
    leechThreshold: 3,
    loadBalance: false
});
const boostedOpts = sandbox.normalizeOptions({
    boostMultiplier: 1.5,
    lapseMultiplier: 0.5,
    leechThreshold: 3,
    loadBalance: false
});

const initialPreview = sandbox.previewIntervals(card, nowMs, baseOpts);
assert.strictEqual(initialPreview.again, "<10m");
assert.strictEqual(initialPreview.hard, "1d");
assert.strictEqual(initialPreview.good, "2d");
assert.strictEqual(initialPreview.easy, "3d");

const step1Hard = sandbox.scheduleReview(card, "hard", baseOpts, {}, nowMs);
const step1Good = sandbox.scheduleReview(card, "good", baseOpts, {}, nowMs);
const step1Easy = sandbox.scheduleReview(card, "easy", baseOpts, {}, nowMs);
assert.strictEqual(step1Hard.interval, 1);
assert.strictEqual(step1Good.reps, 1);
assert.strictEqual(step1Good.interval, 2);
assert.strictEqual(step1Easy.interval, 3);

const step2Hard = sandbox.scheduleReview(step1Good, "hard", baseOpts, {}, nowMs);
const step2Good = sandbox.scheduleReview(step1Good, "good", baseOpts, {}, nowMs);
const step2Easy = sandbox.scheduleReview(step1Good, "easy", baseOpts, {}, nowMs);
assert.ok(step2Hard.interval < step2Good.interval && step2Good.interval < step2Easy.interval,
    `Expected strictly increasing intervals Hard < Good < Easy on step 2, got ${step2Hard.interval} / ${step2Good.interval} / ${step2Easy.interval}`);
const step2Boosted = sandbox.scheduleReview(step1Good, "good", boostedOpts, {}, nowMs);
assert.ok(step2Boosted.interval > step2Good.interval, "Boost multiplier 1.5x must increase scheduled interval");

// Mature card lapse retention: 10-minute relearning step (0.01d) preserving 50% lapseReturnInterval (10d)
const matureCard = Object.assign({}, step2Good, { interval: 20, reps: 5, lapses: 2, state: "mature", ease: 250 });
const lapsedCard = sandbox.scheduleReview(matureCard, "again", baseOpts, {}, nowMs);
assert.strictEqual(lapsedCard.interval, 0.01, `Expected 10-minute relearning step (0.01d), got ${lapsedCard.interval}`);
assert.strictEqual(lapsedCard.lapseReturnInterval, 10, `Expected 50% lapseReturnInterval (10d), got ${lapsedCard.lapseReturnInterval}`);
assert.strictEqual(lapsedCard.state, "relearning");
assert.strictEqual(lapsedCard.lapses, 3);
assert.strictEqual(lapsedCard.isLeech, true, "Card reaching leechThreshold (3) must be flagged as leech");

// Subsequent 'good' review graduates relearning back to the retained 10d interval, not 1d/2d
const recoveredCard = sandbox.scheduleReview(lapsedCard, "good", baseOpts, {}, nowMs);
assert.strictEqual(recoveredCard.interval, 10, `Expected recovered interval 10d from lapseReturnInterval, got ${recoveredCard.interval}`);

// 6. Test Study Queue Builder & Boost Modes (ahead / hard / cram)
const futureDate = sandbox.addDaysKey(sandbox.todayKey(nowMs), 2, nowMs);
const futureCard = Object.assign({}, step2Good, { id: "future-1", dueDate: futureDate, state: "young" });
const normalQueue = sandbox.buildStudyQueue([futureCard], {
    options: baseOpts,
    boostMode: ""
}, nowMs);
assert.strictEqual(normalQueue.length, 0, "Future card should not appear in normal due queue");

const aheadQueue = sandbox.buildStudyQueue([futureCard], {
    options: baseOpts,
    boostMode: "ahead",
    aheadDays: 3
}, nowMs);
assert.strictEqual(aheadQueue.length, 1, "Future card within +3d must appear in Boost Ahead queue");

const hardQueue = sandbox.buildStudyQueue([lapsedCard, futureCard], {
    options: baseOpts,
    boostMode: "hard"
}, nowMs);
assert.strictEqual(hardQueue.length, 1, "Boost Hard queue must select leech/low-ease/lapsed cards");
assert.strictEqual(hardQueue[0].id, lapsedCard.id);

// 7. Test Clean Empty Fresh Start, Idempotent Storage Migration & Legacy Data Preservation
const freshEmpty = sandbox.migrateStorage(null, nowMs);
assert.strictEqual(freshEmpty.schemaVersion, 6);
assert.strictEqual(freshEmpty.cards.length, 0, "Fresh public-release storage must start empty with zero personal vocabulary data");

// Build synthetic multilingual test deck for downstream scheduling, matching, smart-mix & queue tests
const syntheticFixtureDefs = [
    { id: "f-01", language: "en", deck: "English Vocabulary", term: "resilient", pos: "adjective", level: "B2", definitionEn: "able to recover quickly after difficulty", example: "Ecosystems can be remarkably resilient after a storm." },
    { id: "f-02", language: "en", deck: "English Vocabulary", term: "ephemeral", pos: "adjective", level: "C1", definitionEn: "lasting for only a very short time", example: "Morning dew is ephemeral under summer sun." },
    { id: "f-03", language: "en", deck: "English Vocabulary", term: "pragmatic", pos: "adjective", level: "B2", definitionEn: "dealing with problems in a sensible and realistic way", example: "They adopted a pragmatic plan for the migration." },
    { id: "f-04", language: "en", deck: "English Vocabulary", term: "catalyst", pos: "noun", level: "C1", definitionEn: "a person or event that causes important change quickly", example: "The discovery acted as a catalyst for new research." },
    { id: "f-05", language: "en", deck: "English Vocabulary", term: "coherent", pos: "adjective", level: "B2", definitionEn: "logical, clear, and well organized as a whole", example: "She presented a coherent summary of the findings." },
    { id: "f-06", language: "en", deck: "English Vocabulary", term: "alleviate", pos: "verb", level: "C1", definitionEn: "to make pain or a problem less severe", example: "Better insulation helps alleviate winter heat loss." },
    { id: "f-07", language: "de", deck: "German Vocabulary", term: "die Herausforderung", pos: "noun", level: "B1", definitionEn: "a demanding task that tests ability", example: "Das Projekt ist eine große Herausforderung." },
    { id: "f-08", language: "ja", deck: "Japanese Vocabulary", term: "勉強", pos: "noun", level: "A1", definitionEn: "the act of studying or learning a subject", example: "毎日日本語を勉強しています。" },
    { id: "f-09", language: "en", deck: "English Vocabulary", term: "meticulous", pos: "adjective", level: "C1", definitionEn: "showing great attention to every small detail", example: "The archivist kept meticulous field records." },
    { id: "f-10", language: "en", deck: "English Vocabulary", term: "versatile", pos: "adjective", level: "B2", definitionEn: "able to adapt to many different functions or tasks", example: "Cast iron is a versatile material in the kitchen." },
    { id: "f-11", language: "en", deck: "English Vocabulary", term: "lucid", pos: "adjective", level: "C1", definitionEn: "expressed clearly and easy to understand", example: "The handbook gave a lucid explanation of memory." },
    { id: "f-12", language: "en", deck: "English Vocabulary", term: "tangible", pos: "adjective", level: "B2", definitionEn: "clear and definite enough to be seen or measured", example: "The team delivered tangible speed improvements." },
    { id: "f-13", language: "en", deck: "English Vocabulary", term: "candor", pos: "noun", level: "C1", definitionEn: "the quality of being open, direct, and honest", example: "Everyone appreciated her candor during the review." },
    { id: "f-14", language: "en", deck: "English Vocabulary", term: "astute", pos: "adjective", level: "C1", definitionEn: "having the ability to judge situations accurately", example: "An astute observer noticed the subtle trend early." },
    { id: "f-15", language: "en", deck: "English Vocabulary", term: "candid", pos: "adjective", level: "B2", definitionEn: "truthful and straightforward in speech", example: "She offered candid feedback on the draft." },
    { id: "f-16", language: "en", deck: "English Vocabulary", term: "diligent", pos: "adjective", level: "B2", definitionEn: "showing steady and careful effort in work", example: "Diligent study builds long-term recall." }
];
const freshMigrated = {
    cards: syntheticFixtureDefs.map((raw, idx) => sandbox.normalizeCard(raw, idx + 1, nowMs, baseOpts, sandbox.analyzeTerm))
};

const legacyV1 = {
    cards: [
        {
            id: "legacy-card-42",
            front: "die Erkenntnis",
            back: "insight, realization",
            example: "Das ist eine wichtige Erkenntnis.",
            interval: 14,
            ease: 260,
            reps: 4,
            dueDate: "2026-11-01"
        }
    ]
};
const migratedOnce = sandbox.migrateStorage(legacyV1, nowMs);
const migratedTwice = sandbox.migrateStorage(migratedOnce, nowMs);
assert.strictEqual(migratedOnce.cards.length, 1);
assert.strictEqual(migratedOnce.cards[0].id, "legacy-card-42");
assert.strictEqual(migratedOnce.cards[0].gender, "die");
assert.strictEqual(migratedOnce.cards[0].interval, 14);
assert.strictEqual(migratedOnce.cards[0].dueDate, "2026-11-01");
assert.ok(migratedOnce.cards[0].morphologyText.includes("er-"), "Legacy German card should backfill heuristic morphologyText");
assert.strictEqual(JSON.stringify(migratedOnce), JSON.stringify(migratedTwice), "Migration must be idempotent");

// 8. Regression: German adjectives (e.g. nachhaltig, wichtig, freundlich) must never get article 'der'
const nachhaltigInfo = sandbox.analyzeTerm("nachhaltig", "de");
assert.strictEqual(nachhaltigInfo.article, "");
assert.strictEqual(nachhaltigInfo.displayTerm, "nachhaltig");
assert.strictEqual(sandbox.inferGermanArticle("nachhaltig"), "");
assert.strictEqual(sandbox.inferGermanArticle("wichtig"), "");
assert.strictEqual(sandbox.inferGermanArticle("freundlich"), "");

// Pre-patch stored card with bogus 'der nachhaltig' must be repaired on migration
const prePatchBogus = sandbox.migrateStorage({
    schemaVersion: 2,
    nextId: 10,
    cards: [{
        id: "sr-seed-de-b2",
        category: "vocabulary",
        language: "de",
        term: "nachhaltig",
        front: "der nachhaltig",
        article: "der",
        gender: "der",
        pos: "adj",
        meaning: "sustainable; lasting",
        synonyms: [],
        antonyms: []
    }]
}, nowMs);
assert.strictEqual(prePatchBogus.cards[0].article, "");
assert.strictEqual(prePatchBogus.cards[0].gender, "");
assert.strictEqual(prePatchBogus.cards[0].front, "nachhaltig");

// 9. Test Heuristic Morphology Breakdown (EN + DE)
const heuristicEn = sandbox.analyzeTerm("unbelievable", "en");
assert.ok(heuristicEn.morphologyText.includes("un- (not, reverse)") && heuristicEn.morphologyText.includes("-able (able to be)"),
    `Expected heuristic morphology for unbelievable, got: ${heuristicEn.morphologyText}`);

const heuristicDe = sandbox.analyzeTerm("Freundlichkeit", "de");
assert.ok(heuristicDe.morphologyText.includes("freund") && heuristicDe.morphologyText.includes("-lichkeit"),
    `Expected heuristic morphology for Freundlichkeit, got: ${heuristicDe.morphologyText}`);

// 10. Test Nexus Unit Markdown Bulk Parser (supports both English Meaning:/Translation: and legacy Nghĩa:, ignores exercises & reading)
const sampleUnitMdEn = [
    "---",
    "Date: 2026-09-12",
    'Unit: "[[Unit_03]]"',
    "---",
    "",
    "# Vocabulary List: [[Unit_03]]",
    "",
    "The **____** (noun — study of microbes) laboratory conducts research on microscopic organisms.",
    "??",
    "**microbiology** (C1) (/ˌmaɪ.kroʊ.baɪˈɑː.lə.dʒi/)",
    "- **Meaning:** the scientific study of microorganisms",
    "- **Translation:** study of microbes",
    "- **Collocations:**",
    "  - *clinical microbiology* - medical study of microbes",
    "  - *study microbiology* - learn microbiology",
    "<!--SR:!2026-10-08,16,290-->",
    "",
    "#### **Exercise 1**",
    "1. Question one?",
    "* a. option a",
    "* b. option b",
    "**Reading Comprehension**",
    "**The Mystery of Terahertz Waves**"
].join("\n");
const parsedUnitCards = sandbox.parseQuickInput(sampleUnitMdEn, { category: "vocabulary", language: "en" }, sandbox.analyzeTerm);
assert.strictEqual(parsedUnitCards.length, 1, `Expected exactly 1 vocabulary card from Unit markdown (ignoring Exercise & Reading), got ${parsedUnitCards.length}`);
assert.strictEqual(parsedUnitCards[0].term, "microbiology");
assert.strictEqual(parsedUnitCards[0].deck, "English Vocabulary");
assert.strictEqual(parsedUnitCards[0].cefrLevel, "C1");
assert.strictEqual(parsedUnitCards[0].pos, "noun");
assert.strictEqual(parsedUnitCards[0].phonetics, "/ˌmaɪ.kroʊ.baɪˈɑː.lə.dʒi/");
assert.strictEqual(parsedUnitCards[0].definitionEn, "the scientific study of microorganisms");
assert.strictEqual(parsedUnitCards[0].back, "the scientific study of microorganisms");
assert.strictEqual(parsedUnitCards[0].state, "review");
assert.ok(parsedUnitCards[0].reps >= 1, `Expected preserved SM-2+ reps >= 1, got ${parsedUnitCards[0].reps}`);
assert.strictEqual(parsedUnitCards[0].interval, 16);
assert.strictEqual(parsedUnitCards[0].ease, 290);
assert.strictEqual(parsedUnitCards[0].dueDate, "2026-10-08");
assert.strictEqual(parsedUnitCards[0].collocations.length, 2);
assert.ok(parsedUnitCards[0].clozeText.includes("{{c1::microbiology::noun — study of microbes}}"));

// Legacy vault note using Nghĩa: remains backward-compatible on read
const sampleLegacyUnitMd = [
    "The **____** (noun — vi sinh) lab works daily.",
    "?",
    "**microbiology** (C1) (/ˌmaɪ.kroʊ.baɪˈɑː.lə.dʒi/)",
    "- **Meaning (EN):** the scientific study of microorganisms",
    "- **Nghĩa:** nghiên cứu vi sinh vật",
    "<!--SR:!2026-10-08,16,290-->"
].join("\n");
const parsedLegacyCards = sandbox.parseQuickInput(sampleLegacyUnitMd, { category: "vocabulary", language: "en" }, sandbox.analyzeTerm);
assert.strictEqual(parsedLegacyCards.length, 1);
assert.ok(parsedLegacyCards[0].meaningVi.includes("vi sinh"));

// 11. Test Legacy Mode Normalization (Reverse Flashcard & Reverse Multiple Choice -> Matching)
for (const legacy of ["reverse", "reverse_flashcard", "reverseFlashcard", "rmc", "reverse_mcq", "reverseMultipleChoice", "matching"]) {
    assert.strictEqual(sandbox.normalizeStudyMode(legacy), "matching", `Expected '${legacy}' to normalize to 'matching'`);
}
assert.strictEqual(sandbox.normalizeStudyMode("mcq"), "mc");
assert.strictEqual(sandbox.normalizeStudyMode("cloze"), "cloze");
assert.strictEqual(sandbox.normalizeStudyMode("flashcard"), "flashcard");

const migratedLegacyMode = sandbox.migrateStorage({
    schemaVersion: 4,
    reviewMode: "reverse_mcq",
    studyMode: "reverse_flashcard",
    cards: freshMigrated.cards.slice(0, 6)
}, nowMs);
assert.strictEqual(migratedLegacyMode.retainedStorageFields.reviewMode, "matching");
assert.strictEqual(migratedLegacyMode.retainedStorageFields.studyMode, "matching");
assert.strictEqual(sandbox.normalizeOptions({ studyDirection: "reverse_mcq" }).studyDirection, "matching");
assert.strictEqual(sandbox.normalizeOptions({ studyDirection: "reverse_flashcard" }).studyDirection, "matching");

// 12. Test Smart Mode Rotation (Combines Matching, Multiple Choice, Cloze Reading; Flashcard as Last Resort)
const sixDueCards = freshMigrated.cards.slice(0, 6);
let smartState = { bag: [], lastMode: "" };
const seenActiveModes = new Set();
for (let i = 0; i < 12; i++) {
    const res = sandbox.selectNextStudyMode(sixDueCards, freshMigrated.cards, smartState);
    smartState = res.state;
    assert.ok(["matching", "mc", "cloze"].includes(res.mode), `Expected one of matching/mc/cloze when multiple cards are due, got ${res.mode}`);
    assert.notStrictEqual(res.mode, "flashcard", "Flashcard must not be chosen when active modes are available");
    seenActiveModes.add(res.mode);
}
assert.strictEqual(seenActiveModes.size, 3, "Smart Mix must combine all 3 active modes (matching, mc, cloze) over a multi-card session");

// Fallback to Flashcard as last resort when only 1 card exists in the entire deck without cloze/example
const singleBareCard = [{
    id: "bare-1",
    term: "isolated",
    front: "isolated",
    meaning: "alone",
    back: "alone",
    definitionEn: "alone",
    example: "",
    clozeText: ""
}];
const fallbackPick = sandbox.selectNextStudyMode(singleBareCard, singleBareCard, { bag: [], lastMode: "" });
assert.strictEqual(fallbackPick.mode, "flashcard", "Flashcard must be selected as last resort when neither matching, mc, nor cloze can be constructed");

// 13. Test Matching Round Builder (5 Left Words + 6 Right Definitions with 1 Distractor + Padding when <5 Due)
const roundFull = sandbox.buildMatchingRound(sixDueCards, freshMigrated.cards);
assert.strictEqual(roundFull.leftWords.length, 5, "Matching round must have 5 vocabulary words on the left");
assert.strictEqual(roundFull.rightDefinitions.length, 6, "Matching round must have 6 definitions on the right");
assert.strictEqual(roundFull.leftWords.filter(w => w.inQueue).length, 5, "All 5 left words should come from due queue when >= 5 cards are due");
assert.strictEqual(roundFull.rightDefinitions.filter(d => d.isDistractor).length, 1, "Right column must contain exactly 1 distractor definition");
for (const w of roundFull.leftWords) {
    assert.ok(roundFull.rightDefinitions.some(d => !d.isDistractor && d.pairId === w.id), `Missing matching definition for left word ${w.term}`);
}

const twoDueCards = freshMigrated.cards.slice(0, 2);
const roundPadded = sandbox.buildMatchingRound(twoDueCards, freshMigrated.cards);
assert.strictEqual(roundPadded.leftWords.length, 5, "Matching round must pad to 5 left words from the deck when only 2 cards are due");
assert.strictEqual(roundPadded.leftWords.filter(w => w.inQueue).length, 2, "Exactly 2 left words should be marked inQueue");
assert.strictEqual(roundPadded.leftWords.filter(w => !w.inQueue).length, 3, "Remaining 3 left words should be padded from the deck");
assert.strictEqual(roundPadded.rightDefinitions.length, 6, "Padded matching round must still have 6 definitions on the right");
assert.strictEqual(roundPadded.rightDefinitions.filter(d => d.isDistractor).length, 1, "Padded matching round must have 1 distractor definition");

const roundEmpty = sandbox.buildMatchingRound([], freshMigrated.cards);
assert.strictEqual(roundEmpty.leftWords.length, 0, "Empty studyQueue must return empty leftWords so caught-up screen appears");
assert.strictEqual(roundEmpty.rightDefinitions.length, 0, "Empty studyQueue must return empty rightDefinitions");

// 14. Regression: Cards reviewed yesterday with Hard (1d), Normal/Good (2d), or Easy (3d) must respect scheduled intervals
const day0EveningMs = new Date(2026, 10, 7, 22, 0, 0).getTime(); // 2026-11-07 22:00 local
const day1MorningMs = new Date(2026, 10, 8, 8, 30, 0).getTime(); // 2026-11-08 08:30 local (next morning)
const day1EveningMs = new Date(2026, 10, 8, 22, 30, 0).getTime(); // 2026-11-08 22:30 local (next evening)
const day2MorningMs = new Date(2026, 10, 9, 9, 0, 0).getTime();  // 2026-11-09 09:00 local (+2 days)
const day3MorningMs = new Date(2026, 10, 10, 9, 0, 0).getTime(); // 2026-11-10 09:00 local (+3 days)

const baseCardA = Object.assign({}, freshMigrated.cards[0], { id: "rev-hard", dueAt: day0EveningMs, dueDate: "2026-11-07" });
const baseCardB = Object.assign({}, freshMigrated.cards[1], { id: "rev-normal", dueAt: day0EveningMs, dueDate: "2026-11-07" });
const baseCardC = Object.assign({}, freshMigrated.cards[2], { id: "rev-easy", dueAt: day0EveningMs, dueDate: "2026-11-07" });

const ratedHard = sandbox.scheduleReview(baseCardA, "hard", day0EveningMs, baseOpts, {}).card;
const ratedNormal = sandbox.scheduleReview(baseCardB, "normal", day0EveningMs, baseOpts, {}).card;
const ratedEasy = sandbox.scheduleReview(baseCardC, "easy", day0EveningMs, baseOpts, {}).card;
const ratedZero = sandbox.scheduleReview(baseCardA, 0, day0EveningMs, baseOpts, {}).card;

assert.strictEqual(ratedHard.interval, 1);
assert.strictEqual(ratedHard.dueDate, "2026-11-08");
assert.strictEqual(ratedNormal.interval, 2);
assert.strictEqual(ratedNormal.dueDate, "2026-11-09");
assert.strictEqual(ratedEasy.interval, 3);
assert.strictEqual(ratedEasy.dueDate, "2026-11-10");
assert.strictEqual(ratedZero.state, "learning", "Numeric rating 0 must be treated as Again, not Good");
assert.strictEqual(ratedZero.reps, 0);

// Same day after review: none of Hard/Normal/Easy may reappear
const sameDayQueue = sandbox.buildStudyQueue([ratedHard, ratedNormal, ratedEasy], { options: baseOpts }, day0EveningMs + 60000);
assert.strictEqual(sameDayQueue.length, 0, "Cards rated Hard/Normal/Easy must not reappear on the same day");

// Next day (2026-11-08) morning & evening: ONLY Hard (1d) is due; Normal (2d) and Easy (3d) must NOT reappear next day
for (const checkMs of [day1MorningMs, day1EveningMs]) {
    const nextDayQueue = sandbox.buildStudyQueue([ratedHard, ratedNormal, ratedEasy], { options: baseOpts }, checkMs);
    assert.strictEqual(JSON.stringify(nextDayQueue.map(c => c.id)), JSON.stringify(["rev-hard"]),
        `On 2026-11-08, only Hard (1d) card should be due; Normal (2d) and Easy (3d) must not reappear next day`);
    const nextDayAnalytics = sandbox.computeAnalytics([ratedHard, ratedNormal, ratedEasy], {}, checkMs, baseOpts);
    assert.strictEqual(nextDayAnalytics.dueToday, 1, "computeAnalytics.dueToday on next morning must match civil dueDate");
}

// Day +2 (2026-11-09): Normal (2d) becomes due
const day2Queue = sandbox.buildStudyQueue([ratedNormal, ratedEasy], { options: baseOpts }, day2MorningMs);
assert.strictEqual(JSON.stringify(day2Queue.map(c => c.id)), JSON.stringify(["rev-normal"]));

// Day +3 (2026-11-10): Easy (3d) becomes due
const day3Queue = sandbox.buildStudyQueue([ratedEasy], { options: baseOpts }, day3MorningMs);
assert.strictEqual(JSON.stringify(day3Queue.map(c => c.id)), JSON.stringify(["rev-easy"]));

// Sub-day learning card (<10m) rated Again must go to the end of the queue behind other due/new cards
const learningAgain = Object.assign({}, ratedZero, { level: "A1", cefrLevel: "A1" });
const newC1Card = Object.assign({}, freshMigrated.cards[5], { id: "new-c1", level: "C1", cefrLevel: "C1", state: "new", reps: 0 });
const orderedWithLearning = sandbox.buildStudyQueue([learningAgain, newC1Card], { options: baseOpts }, day0EveningMs + 1000);
assert.strictEqual(JSON.stringify(orderedWithLearning.map(c => c.id)), JSON.stringify(["new-c1", learningAgain.id]),
    "In-session <10m learning card with dueAt > now must wait behind other due/new cards instead of jumping to index 0");

// Smart Mix must NOT select 5-word Matching mode when < 5 cards remain in studyQueue and MC/Cloze are available
const threeRemainingQueue = freshMigrated.cards.slice(0, 3);
let tailState = { bag: ["matching", "mc", "cloze"], lastMode: "" };
for (let i = 0; i < 8; i++) {
    const pick = sandbox.selectNextStudyMode(threeRemainingQueue, freshMigrated.cards, tailState);
    tailState = pick.state;
    assert.ok(["mc", "cloze"].includes(pick.mode),
        `When < 5 cards remain in studyQueue, Smart Mix must use mc/cloze instead of 5-word matching, got ${pick.mode}`);
}

// When Matching is explicitly built with < 5 due cards, padding must prefer unreviewed cards over yesterday's reviewed cards
const deckWithReviewedAndNew = [
    ratedNormal,
    ratedEasy,
    ...freshMigrated.cards.slice(10, 16)
];
const paddedRound = sandbox.buildMatchingRound(freshMigrated.cards.slice(10, 12), deckWithReviewedAndNew);
assert.strictEqual(paddedRound.leftWords.length, 5);
assert.ok(!paddedRound.leftWords.some(w => w.id === "rev-normal" || w.id === "rev-easy"),
    "Padded Matching left column must prefer unreviewed cards over cards reviewed yesterday");

// Schema migration must preserve user-reviewed sr-unit* cards (lastReviewedAt > 0)
const v3ReviewedUnit = sandbox.migrateStorage({
    schemaVersion: 3,
    nextId: 210,
    cards: [{
        id: "sr-unit01-1-allot",
        deck: "English Vocabulary",
        category: "vocabulary",
        language: "en",
        term: "allot",
        front: "allot",
        meaning: "to give a particular share of time, money, or resources to someone or something",
        back: "to give a particular share of time, money, or resources to someone or something",
        state: "young",
        reps: 2,
        interval: 5,
        ease: 265,
        dueAt: day2MorningMs,
        dueDate: "2026-11-09",
        lastReviewedAt: day0EveningMs
    }]
}, day1MorningMs);
const migratedReviewedAllot = v3ReviewedUnit.cards.find(c => c.id === "sr-unit01-1-allot");
assert.strictEqual(migratedReviewedAllot.reps, 2, "User-reviewed unit card (lastReviewedAt > 0) must keep its reps across migration");
assert.strictEqual(migratedReviewedAllot.interval, 5, "User-reviewed unit card must keep its interval across migration");
assert.strictEqual(migratedReviewedAllot.dueDate, "2026-11-09", "User-reviewed unit card must keep its scheduled dueDate across migration");

// 15. Regression: buildStudyQueue must sort before slicing to dailyNewLimit/dailyReviewLimit so cohort order is stable as cards are reviewed
const quotaPool = [
    Object.assign({}, freshMigrated.cards[0], { id: "new-c2-1", level: "C2", cefrLevel: "C2", state: "new", reps: 0, dueAt: 1000 }),
    Object.assign({}, freshMigrated.cards[1], { id: "new-c1-2", level: "C1", cefrLevel: "C1", state: "new", reps: 0, dueAt: 2000 }),
    Object.assign({}, freshMigrated.cards[2], { id: "new-b1-3", level: "B1", cefrLevel: "B1", state: "new", reps: 0, dueAt: 3000 }),
    Object.assign({}, freshMigrated.cards[3], { id: "new-a2-4", level: "A2", cefrLevel: "A2", state: "new", reps: 0, dueAt: 4000 })
];
const quotaOpts = Object.assign({}, baseOpts, { dailyNewLimit: 2, prioritizeOrder: "level_asc" });
const initialQuotaQueue = sandbox.buildStudyQueue(quotaPool, { statsToday: { newStudied: 0, reviewsDone: 0 }, options: quotaOpts }, day1MorningMs);
assert.strictEqual(JSON.stringify(initialQuotaQueue.map(c => c.id)), JSON.stringify(["new-a2-4", "new-b1-3"]),
    "buildStudyQueue must sort all new cards by CEFR level before slicing to dailyNewLimit");
const afterFirstReviewedPool = [
    quotaPool[0],
    quotaPool[1],
    quotaPool[2],
    sandbox.scheduleReview(quotaPool[3], "good", day1MorningMs, quotaOpts, {}).card
];
const nextQuotaQueue = sandbox.buildStudyQueue(afterFirstReviewedPool, { statsToday: { newStudied: 1, reviewsDone: 0 }, options: quotaOpts }, day1MorningMs + 5000);
assert.strictEqual(JSON.stringify(nextQuotaQueue.map(c => c.id)), JSON.stringify(["new-b1-3"]),
    "After reviewing 1 of 2 daily new cards, the remaining card in today's cohort must stay 'new-b1-3'");

// 16. Regression: Card rated Again (<10m) at 23:55 local time must keep its 10-minute dueAt across normalizeCard and remain in today's session queue at 23:56
const lateNightMs = new Date(2026, 10, 7, 23, 55, 0).getTime(); // 2026-11-07 23:55 local
const lateAgainCard = sandbox.scheduleReview(baseCardA, "again", lateNightMs, baseOpts, {}).card;
assert.strictEqual(lateAgainCard.dueDate, "2026-11-07", "Sub-day <10m learning card rated at 23:55 must keep today's civil dueDate");
assert.strictEqual(lateAgainCard.dueAt, lateNightMs + 10 * 60000, "Sub-day <10m learning card must be due in 10 minutes (00:05 next day)");
const normalizedLateAgain = sandbox.normalizeCard(lateAgainCard, 1, lateNightMs + 60000, baseOpts, null);
assert.strictEqual(normalizedLateAgain.dueAt, lateNightMs + 10 * 60000, "normalizeCard must not overwrite sub-day <10m dueAt when dueAt crosses midnight");
const lateQueueBeforeMidnight = sandbox.buildStudyQueue([normalizedLateAgain], { options: baseOpts }, lateNightMs + 60000);
assert.strictEqual(lateQueueBeforeMidnight.length, 1, "Sub-day learning card rated at 23:55 must remain in session queue at 23:56");

// 17. Synthetic optional external catalog leak audit + stale-v5 lexiconRevision upgrade
const synthCat = buildSyntheticCatalog();
sandbox.setEssential4000(synthCat);
for (const cid of Object.keys(synthCat.CARDS_BY_ID)) {
    const entry = synthCat.lookupByCardId(cid);
    assert.ok(entry && entry.word && entry.definitionEn, `Incomplete entry ${cid}`);
    const cardProbe = { id: cid, term: entry.word, front: entry.word, headword: entry.word, clozeText: entry.clozeText };
    const preAnswerDef = sandbox.Prompts.maskAnswer(entry.definitionEn, cardProbe, false);
    assert.strictEqual(sandbox.Prompts.containsAnswerForm(preAnswerDef, cardProbe), false,
        `Answer leaked in pre-answer masked definitionEn on ${cid} (${entry.word}): ${preAnswerDef}`);
    const clozeFront = sandbox.Prompts.maskAnswer(sandbox.renderClozeFront(entry.clozeText, entry.word), cardProbe, false);
    assert.ok(clozeFront.includes("["), `Missing cloze blank on ${cid} (${entry.word}): ${clozeFront}`);
    assert.strictEqual(sandbox.Prompts.containsAnswerForm(clozeFront, cardProbe), false,
        `Answer leaked in rendered clozeFront on ${cid} (${entry.word}): ${clozeFront}`);
}

// Stale schemaVersion=5 user file (lexiconRevision missing) upgrades definitions/cloze while preserving SRS state
const staleV5Payload = {
    schemaVersion: 5,
    nextId: 4000,
    historyByDay: { "2026-11-16": { reviewed: 9, passed: 8, newStudied: 4, reviewsDone: 5 } },
    cards: [{
        id: "sr-b01-u01-10",
        category: "vocabulary",
        deck: "English Vocabulary",
        language: "en",
        term: "hide",
        pos: "verb",
        level: "A2",
        meaning: "To hide is to try not to let others see you.",
        definitionEn: "To hide is to try not to let others see you.",
        clozeText: "The other children will {{c1::hide::verb}} while you count to a hundred.",
        state: "young",
        reps: 4,
        lapses: 1,
        interval: 9,
        ease: 255,
        dueAt: day2MorningMs,
        dueDate: "2026-11-09",
        lastReviewedAt: day0EveningMs,
        notes: "keep my note"
    }]
};
const repairedStaleV5 = sandbox.migrateStorage(staleV5Payload, day1MorningMs, baseOpts, sandbox.analyzeTerm);
assert.ok(Number(sandbox.CURRENT_LEXICON_REVISION) >= 2, `Expected CURRENT_LEXICON_REVISION >= 2, got ${sandbox.CURRENT_LEXICON_REVISION}`);
assert.strictEqual(repairedStaleV5.retainedStorageFields.lexiconRevision, sandbox.CURRENT_LEXICON_REVISION);
assert.strictEqual(sandbox.Prompts.containsAnswerForm(repairedStaleV5.cards[0].definitionEn, { term: "hide" }), false,
    `Stale v5 hide definition must be repaired, got: ${repairedStaleV5.cards[0].definitionEn}`);
assert.strictEqual(repairedStaleV5.cards[0].reps, 4);
assert.strictEqual(repairedStaleV5.cards[0].lapses, 1);
assert.strictEqual(repairedStaleV5.cards[0].interval, 9);
assert.strictEqual(repairedStaleV5.cards[0].ease, 255);
assert.strictEqual(repairedStaleV5.cards[0].dueDate, "2026-11-09");
assert.strictEqual(repairedStaleV5.cards[0].lastReviewedAt, day0EveningMs);
assert.strictEqual(repairedStaleV5.cards[0].notes, "keep my note");
sandbox.setEssential4000(null);

console.log("SR_ENGINE_UNIT_PASS");
"""
    res = subprocess.run(["node", "-e", node_script], cwd=INTERGRATION_ROOT, capture_output=True, text=True, check=False)
    if res.returncode != 0 or "SR_ENGINE_UNIT_PASS" not in res.stdout:
        print(res.stdout, file=sys.stderr)
        print(res.stderr, file=sys.stderr)
        raise AssertionError("Node SpacedRepetitionEngine unit tests failed")


def run_cli_lookup_tests() -> None:
    cli = PLUGIN_SR / "scripts" / "integrations" / "lookup_word_level.py"
    assert cli.exists(), "lookup_word_level.py missing"

    # Single-word offline lookup (English heuristic morphology)
    res_en = subprocess.run(
        [sys.executable, str(cli), "--word", "unbelievable", "--lang", "en", "--offline"],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=True,
    )
    payload_en = json.loads(res_en.stdout)
    assert payload_en["language"] == "en"
    assert payload_en["cefrLevel"] in ("B1", "B2", "C1", "C2")
    assert "un-" in payload_en.get("morphologyText", "") and "-able" in payload_en.get("morphologyText", "")
    assert len(payload_en.get("morphology", [])) >= 2

    # German noun with article
    res_de = subprocess.run(
        [sys.executable, str(cli), "--word", "die Freundlichkeit", "--lang", "de", "--offline"],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=True,
    )
    payload_de = json.loads(res_de.stdout)
    assert payload_de["language"] == "de"
    assert payload_de["gender"] == "die"
    assert payload_de["headword"] == "Freundlichkeit"
    assert payload_de["cefrLevel"] in ("A1", "A2", "B1", "B2", "C1", "C2")
    assert "-lichkeit" in payload_de.get("morphologyText", "")

    # Multi-language offline lookup (>2 languages: Japanese + French)
    res_ja = subprocess.run(
        [sys.executable, str(cli), "--word", "勉強", "--lang", "ja", "--offline"],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=True,
    )
    payload_ja = json.loads(res_ja.stdout)
    assert payload_ja["language"] == "ja"
    assert payload_ja["word"] == "勉強"

    # Batch mode
    batch_items = json.dumps([
        {"word": "sustainable", "lang": "en"},
        {"word": "die Herausforderung", "lang": "de"},
        {"word": "bonjour", "lang": "fr"},
    ])
    res_batch = subprocess.run(
        [sys.executable, str(cli), "--batch", batch_items, "--offline"],
        cwd=ROOT,
        capture_output=True,
        text=True,
        check=True,
    )
    batch_out = json.loads(res_batch.stdout)
    assert len(batch_out["results"]) == 3
    assert batch_out["results"][1]["gender"] == "die"
    assert batch_out["results"][2]["language"] == "fr"
    assert len(batch_out["results"][0].get("morphology", [])) >= 2

    # Unit-test Oxford HTML, German Wiktionary & Etymology parser helpers directly
    sys.path.insert(0, str(cli.parent))
    import lookup_word_level as lwl  # type: ignore
    ox_parsed = lwl.parse_oxford_english_html(
        '<span class="pos">adjective</span><span class="phon">/təˈneɪʃəs/</span>'
        '<span class="def">determined</span><span class="x">a tenacious grip</span>'
    )
    assert ox_parsed["pos"] == "adjective"
    assert ox_parsed["phonetic"] == "/təˈneɪʃəs/"
    assert ox_parsed["meaning"] == "determined"
    assert ox_parsed["example"] == "a tenacious grip"

    wiki_parsed = lwl.parse_german_wiktionary_wikitext(
        "{{Wortart|Substantiv|Deutsch}}, {{f}}\n"
        "{{Lautschrift|ˈt͡suːfɛɐ̯ˌlɛsɪçkaɪ̯t}}\n"
        "{{Herkunft}}\n:[1] Ableitung von [[zuverlässig]] mit dem Suffix [[-keit]]\n"
        "{{Bedeutungen}}\n:[1] das [[Zuverlässigsein]]<ref>Quellenangabe</ref>\n"
        "{{Beispiele}}\n:[1] „Zuverlässigkeit zählt.“<ref name=\"x\"/>\n"
        "{{Gegenwörter}}\n:[1] [[Wankelmut]]; ''[[technisch]]er Bereich:'' [[Versagen]]\n"
    )
    assert wiki_parsed["article"] == "die"
    assert "<ref" not in wiki_parsed["meaning"]
    assert "<ref" not in wiki_parsed["example"]
    assert wiki_parsed["antonyms"] == ["Wankelmut", "Versagen"]
    assert len(wiki_parsed.get("morphology", [])) >= 1

    etym_affix = lwl.parse_wiktionary_etymology("From {{affix|en|un-|t1=not|believe|-able|t3=capable of}}.", "unbelievable", "en")
    assert len(etym_affix["morphology"]) == 3
    assert lwl.format_morphology(etym_affix) == "un- (not) + believe + -able (capable of)"

    dwds_wb = lwl.parse_dwds_wortbildung(
        '<div class="dwdswb-ft-block"><span>Wortbildung</span>'
        '<dd><a>nach-</a> + <a>halten</a> + <a>-ig</a></dd></div>'
    )
    assert len(dwds_wb.get("morphology", [])) == 3
    assert "nach- (after, following)" in dwds_wb.get("morphologyText", "")
    assert "DWDS Wortbildung:" in dwds_wb.get("etymology", "")
    assert bool(payload_de.get("etymology"))


def verify_qml_and_config_contracts() -> None:
    services_qmldir = (ROOT / "services" / "qmldir").read_text(encoding="utf-8")
    dash_qmldir = (ROOT / "modules" / "dashboard" / "qmldir").read_text(encoding="utf-8")
    settings_qmldir = (ROOT / "modules" / "settings" / "qmldir").read_text(encoding="utf-8")
    config_qml = (ROOT / "modules" / "common" / "Config.qml").read_text(encoding="utf-8")
    defaults_json = json.loads((ROOT / "defaults" / "config.json").read_text(encoding="utf-8"))
    dash_content = (ROOT / "modules" / "dashboard" / "DashboardContent.qml").read_text(encoding="utf-8")
    dash_header = (ROOT / "modules" / "dashboard" / "DashboardHeader.qml").read_text(encoding="utf-8")
    sr_dash_dir = PLUGIN_SR / "modules" / "dashboard"
    sr_qml = "\n".join(
        p.read_text(encoding="utf-8")
        for p in sorted(sr_dash_dir.rglob("*.qml"))
    )
    sr_settings = (PLUGIN_SR / "modules" / "settings" / "DashboardSpacedRepetitionSettings.qml").read_text(encoding="utf-8")
    assert not (ROOT / "modules" / "settings" / "DashboardConfig.qml").exists()

    # Core Alis must not keep un-pluginized SR UI/JS/script fallback copies.
    assert not (ROOT / "modules" / "dashboard" / "DashboardSpacedRepetition.qml").exists()
    assert not (ROOT / "modules" / "settings" / "DashboardSpacedRepetitionSettings.qml").exists()
    assert not (ROOT / "services" / "SpacedRepetitionEngine.js").exists()
    assert not (ROOT / "scripts" / "spaced-repetition").exists()
    assert "singleton SpacedRepetition 1.0 SpacedRepetition.qml" in services_qmldir
    assert "DashboardSpacedRepetition 1.0 DashboardSpacedRepetition.qml" not in dash_qmldir
    assert "DashboardSpacedRepetitionSettings 1.0 DashboardSpacedRepetitionSettings.qml" not in settings_qmldir

    assert "property JsonObject spacedRepetition: JsonObject {" in config_qml
    assert "spacedRepetition" not in defaults_json["dashboard"]["pageOrder"]
    assert defaults_json["dashboard"]["spacedRepetition"]["enable"] is True
    assert defaults_json["dashboard"]["spacedRepetition"]["boostMultiplier"] == 100
    assert defaults_json["dashboard"]["spacedRepetition"]["lapseMultiplier"] == 50
    assert len(defaults_json["dashboard"]["spacedRepetition"]["learningLanguages"]) > 2
    assert defaults_json["dashboard"]["spacedRepetition"]["nativeLanguage"] == ""
    assert "id: spacedRepetitionPage" not in dash_content
    assert 'objectName: "dashboardSpacedRepetitionPageLoader"' not in dash_content
    ws_overlay = (ROOT / "modules" / "abyss" / "content" / "AbyssWorkspaceOverlayContent.qml").read_text(encoding="utf-8")
    assert 'root.kind === "spacedRepetition"' in ws_overlay
    assert "AlisIntergration.spacedRepetitionWorkspaceSource()" in ws_overlay

    for token in (
        'objectName: "dashboardSpacedRepetition"',
        'objectName: "srSubTabStudy"',
        'objectName: "srSubTabCapture"',
        'objectName: "srSubTabLibrary"',
        'objectName: "srBoostToggleButton"',
        'objectName: "srRevealButton"',
        'objectName: "srMatchingBoard"',
        'objectName: "srMatchingLeftColumn"',
        'objectName: "srMatchingCorridor"',
        'objectName: "srMatchingRightColumn"',
        'objectName: "srMatchingLinesCanvas"',
        'objectName: "srMatchingContinueButton"',
        'objectName: "srClozeWordBank"',
        'objectName: "srStudyMode-smart"',
        'objectName: "srStudyMode-" + modelData.id',
        '{ id: "matching",',
        '{ id: "mc",',
        '{ id: "cloze",',
        '{ id: "flashcard",',
        'objectName: "srStudyTrackerAnalyticsColumn"',
        'objectName: "srConsistencyCard"',
        'objectName: "srActivityHeatmapCard"',
        'objectName: "srAnalyticsBreakdownCard"',
        'objectName: "srAnalyticsForecastCard"',
        'readonly property color colAnalyticsColumnBg:',
        'readonly property color colAnalyticsCardBg:',
        'readonly property color colAnalyticsSubBoxBg:',
        '"srRateAgain"',
        '"srRateHard"',
        '"srRateGood"',
        '"srRateEasy"',
        'objectName: "srComposerFront"',
        'objectName: "srLookupOnlineButton"',
        'objectName: "srBulkInputArea"',
        'objectName: "srBulkImportButton"',
        'objectName: "srBulkSyntaxGuideButton"',
        'objectName: "srBulkSyntaxGuidePanel"',
        'objectName: "srBulkSyntaxGuideFooterHint"',
        'Press Esc or click Guide again to return to the editor.',
        'morphology: Array.from(root.draftPreview?.morphology ?? []),',
        'objectName: "srLibraryCardSummaryDefEn"',
        'objectName: "srLibraryCardHoverDetails"',
        'objectName: "srLibraryCardMeaningVi"',
        'objectName: "srStudyCardMeaningVi"',
        'objectName: "srStudyMorphologyStrip"',
        'objectName: "srComposerMorphologyStrip"',
        'SrMorphologyStripBase',
        'cursorVisible: activeFocus',
        'selectByMouse: true',
        'id: answerScrollView',
        'id: composerScrollView',
        'width: composerScrollView.width',
    ):
        assert token in sr_qml, f"Missing token {token} in DashboardSpacedRepetition.qml"

    for removed_token in (
        'objectName: "srStudyMode-reverse"',
        'objectName: "srStudyMode-rmc"',
        'Translation.tr("Reverse MC")',
        'VOCABULARY · TỪ VỰNG',
        'DEFINITIONS · ĐỊNH NGHĨA',
    ):
        assert removed_token not in sr_qml, f"Removed mode/legacy token {removed_token} must not remain in DashboardSpacedRepetition.qml"

    for token in (
        "dashboard.spacedRepetition.overlayMode",
        "dashboard.spacedRepetition.keepInTray",
        "dashboard.spacedRepetition.learningLanguages",
        "dashboard.spacedRepetition.nativeLanguage",
        "dashboard.spacedRepetition.dailyNewLimit",
        "dashboard.spacedRepetition.dailyReviewLimit",
        "dashboard.spacedRepetition.boostMultiplier",
        "dashboard.spacedRepetition.lapseMultiplier",
        "dashboard.spacedRepetition.leechThreshold",
        "dashboard.spacedRepetition.loadBalance",
        "dashboard.spacedRepetition.autoLookupLevel",
        "dashboard.spacedRepetition.autoLookupOnline",
        "dashboard.spacedRepetition.autoCloze",
    ):
        assert token in sr_settings, f"Missing config binding {token} in DashboardSpacedRepetitionSettings.qml"

    assert "DashboardSpacedRepetitionSettings {" not in (ROOT / "modules" / "dashboard" / "DashboardEditToolbar.qml").read_text(encoding="utf-8")
    assert not (ROOT / "modules" / "settings" / "DockConfig.qml").exists()
    registry_data = (ROOT / "modules" / "settings" / "SettingsPageRegistryData.qml").read_text(encoding="utf-8")
    integration_plugins = json.loads((ROOT / "defaults" / "integration-plugins.json").read_text(encoding="utf-8"))
    alis_intergration_qml = (ROOT / "services" / "AlisIntergration.qml").read_text(encoding="utf-8")
    assert 'value:"spacedRepetition"' not in registry_data
    assert 'section: Translation.tr("Spaced Repetition")' in registry_data
    assert "spaced_repetition" in integration_plugins["integrations"]
    assert any(p.get("id") == "spaced_repetition" for p in integration_plugins["plugins"])
    assert "readonly property bool spacedRepetitionEnabled:" in alis_intergration_qml
    assert "function spacedRepetitionWorkspaceSource(): string" in alis_intergration_qml
    assert 'objectName: "srOpenSettingsButton"' in sr_qml
    assert 'SrDetailTagBase' in sr_qml
    for emoji in ("🇻🇳", "🔗", "🌱"):
        assert emoji not in sr_qml, f"Emoji {emoji} must not appear in DashboardSpacedRepetition.qml"

    perimeter = (ROOT / "modules" / "abyss" / "AbyssPerimeter.qml").read_text(encoding="utf-8")
    settings_overlay = (ROOT / "modules" / "settings" / "SettingsOverlay.qml").read_text(encoding="utf-8")
    assert "id: perimeterInteractiveEscapeShortcut" in perimeter
    assert "onActivated: perimeterEscapeFallback.triggerEscape()" in perimeter
    assert "readonly property Item activeWindowFocusItem: window.contentItem?.Window.activeFocusItem" in perimeter
    assert "onActiveFocusChanged: if (!activeFocus) Qt.callLater(window.ensureEscapeFocus)" not in perimeter
    assert "if (root.overlaySearchText.length > 0)" in settings_overlay
    assert "GlobalStates.overviewOpen = false;" in dash_header
    assert "root.forceActiveFocus()" in sr_qml
    assert "readonly property bool studyShortcutsActive:" in sr_qml
    assert "readonly property bool studyDigitShortcutsActive:" in sr_qml
    assert "readonly property bool clozeNumericTypingActive:" in sr_qml
    assert "property string _lastShortcutAction: \"\"" in sr_qml
    assert "readonly property color matchedStrokeColor: ColorUtils.mix(Appearance.colors.colPrimary, \"#10b981\", 0.45)" in sr_qml
    assert "readonly property color mismatchStrokeColor: Appearance.colors.colError" in sr_qml
    assert "readOnly: root.answerRevealed" in sr_qml
    assert "function selectClozeChoice(index: int): bool" in sr_qml
    assert "function triggerStudyShortcut(action, allowFromClozeInput = false): bool" in sr_qml
    assert 'sequences: ["Space"]' in sr_qml
    assert "function focusPrimarySurface(): void" in sr_qml
    assert "function focusPrimarySurface(): void" in dash_content


def main() -> None:
    if not PLUGIN_SR.is_dir():
        print(f"SKIP: Alis-Intergration spaced_repetition plugin unavailable at {PLUGIN_SR}")
        return
    run_node_engine_tests()
    run_cli_lookup_tests()
    verify_qml_and_config_contracts()
    print("DASHBOARD_SPACED_REPETITION_CONTRACT_PASS: engine, CEFR A1-C2 lexicon, auto-syntax, and QML/Settings contracts verified")


if __name__ == "__main__":
    main()


