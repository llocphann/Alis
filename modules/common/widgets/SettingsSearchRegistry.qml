pragma Singleton
pragma ComponentBehavior: Bound
import QtQuick
import Quickshell
import qs.modules.common

Singleton {
    id: root

    // Lista de entradas de opciones de Settings
    // Cada entrada: { id, control, pageIndex, pageName, section, label, description, keywords }
    property var entries: []
    property var _entryStore: []
    property var _entryById: ({})
    property var _removedEntryIds: ({})
    property bool _entriesFlushScheduled: false
    property int _nextId: 0
    
    // Lista de CollapsibleSection registradas para manejo de expand/collapse
    property var collapsibleSections: []
    
    function registerCollapsibleSection(section) {
        if (!section) return;
        var newList = collapsibleSections.slice();
        newList.push(section);
        collapsibleSections = newList;
    }
    
    function unregisterCollapsibleSection(section) {
        if (!section) return;
        var newList = [];
        for (var i = 0; i < collapsibleSections.length; i++) {
            if (collapsibleSections[i] !== section) {
                newList.push(collapsibleSections[i]);
            }
        }
        collapsibleSections = newList;
    }
    
    // Verifica si control es descendiente de section
    function _isDescendantOf(control, section) {
        var p = control;
        while (p) {
            if (p === section) return true;
            p = p.parent;
        }
        return false;
    }
    
    // Colapsa todas las secciones excepto la que contiene el control
    // Retorna la sección que fue expandida (o null)
    function expandSectionForControl(control) {
        if (!control) return null;
        
        var targetSection = null;
        
        // Primero encontrar qué sección contiene el control
        for (var i = 0; i < collapsibleSections.length; i++) {
            var section = collapsibleSections[i];
            if (section && _isDescendantOf(control, section)) {
                targetSection = section;
                break;
            }
        }
        
        if (targetSection) {
            if (targetSection._topPage && typeof targetSection._topPage.selectCardSection === "function") {
                targetSection._topPage.selectCardSection(targetSection);
            }
            if (typeof targetSection.ensureControlOnActiveSectionSubTab === "function") {
                targetSection.ensureControlOnActiveSectionSubTab(control);
            }
            targetSection.expanded = true;
        }

        var p = control;
        while (p) {
            if (typeof p.ensureControlOnActiveSubTab === "function") {
                p.ensureControlOnActiveSubTab(control);
            }
            p = p.parent;
        }
        
        return targetSection;
    }

    function activateTaskSectionForControl(control) {
        var taskSection = "";
        var owner = null;
        var p = control;
        while (p) {
            if (!taskSection && p.hasOwnProperty("settingsTaskSection") && p.settingsTaskSection)
                taskSection = String(p.settingsTaskSection);
            if (!owner && p.hasOwnProperty("activeSection") && p.embedded !== true)
                owner = p;
            p = p.parent;
        }
        if (taskSection && owner) {
            if (typeof owner.activateSettingsSearchSection === "function"
                    && owner.settingsPageIndex === 2
                    && Config.options?.panelFamily === "abyss") {
                owner.activateSettingsSearchSection(taskSection);
            } else {
                owner.activeSection = taskSection;
            }
        }
    }

    // Genera keywords automáticos a partir del texto
    function _generateKeywords(label: string, section: string, description: string): list<string> {
        var text = (label + " " + section + " " + description).toLowerCase();
        var words = text.split(/[\s\-_:,\.]+/).filter(w => w.length > 2);
        var unique = [];
        for (var i = 0; i < words.length; i++) {
            if (unique.indexOf(words[i]) === -1)
                unique.push(words[i]);
        }
        return unique;
    }

    function _scheduleEntriesFlush(): void {
        if (_entriesFlushScheduled)
            return;
        _entriesFlushScheduled = true;
        Qt.callLater(() => root._flushEntries());
    }

    function _flushEntries(): void {
        _entriesFlushScheduled = false;

        var activeEntries = [];
        var activeById = {};
        for (var i = 0; i < _entryStore.length; i++) {
            var entry = _entryStore[i];
            if (!entry || _removedEntryIds[entry.id] || !entry.control)
                continue;
            activeEntries.push(entry);
            activeById[entry.id] = entry;
        }

        _entryStore = activeEntries;
        _entryById = activeById;
        _removedEntryIds = {};
        entries = activeEntries.slice();
    }

    function _ensurePreparedSearch(entry) {
        if (!entry)
            return null;
        if (!entry._preparedSearch) {
            var kws = entry.keywords || [];
            entry._preparedSearch = {
                label: (entry.label || "").toLowerCase(),
                desc: (entry.description || "").toLowerCase(),
                page: (entry.pageName || "").toLowerCase(),
                sect: (entry.section || "").toLowerCase(),
                kw: kws.join(" ").toLowerCase()
            };
        }
        return entry._preparedSearch;
    }

    function registerOption(meta) {
        if (!meta || !meta.control)
            return -1;

        var pageIndex = meta.pageIndex !== undefined ? meta.pageIndex : -1;
        var pageName = meta.pageName || "";
        var section = meta.section || "";
        var label = meta.label || "";
        var description = meta.description || "";
        var providedKeywords = meta.keywords || null;

        var id = _nextId++;
        var entry = {
            id: id,
            control: meta.control,
            pageIndex: pageIndex,
            pageName: pageName,
            section: section,
            label: label,
            description: description,
            _rawKeywords: providedKeywords,
            _keywords: null,
            _preparedSearch: null
        };
        Object.defineProperty(entry, "keywords", {
            enumerable: true,
            configurable: true,
            get: function() {
                if (!this._keywords) {
                    var autoKeywords = root._generateKeywords(this.label, this.section, this.description);
                    this._keywords = (this._rawKeywords ? this._rawKeywords.slice() : []).concat(autoKeywords);
                }
                return this._keywords;
            }
        });

        _entryStore.push(entry);
        _entryById[id] = entry;
        _scheduleEntriesFlush();
        return id;
    }

    function unregisterControl(control) {
        if (!control)
            return;

        var optionId = control.hasOwnProperty("settingsSearchOptionId")
            ? control.settingsSearchOptionId : -1;
        var indexedEntry = optionId >= 0 ? _entryById[optionId] : null;
        if (indexedEntry && indexedEntry.control === control) {
            _removedEntryIds[indexedEntry.id] = true;
            delete _entryById[optionId];
            _scheduleEntriesFlush();
            return;
        }

        for (var i = 0; i < _entryStore.length; ++i) {
            var entry = _entryStore[i];
            if (entry && !_removedEntryIds[entry.id] && entry.control === control) {
                _removedEntryIds[entry.id] = true;
                delete _entryById[entry.id];
            }
        }
        _scheduleEntriesFlush();
    }

    function clear() {
        _entryStore = [];
        _entryById = {};
        _removedEntryIds = {};
        entries = [];
        _nextId = 0;
    }

    // Simple highlight using indexOf (no regex backreferences)
    function highlightTerms(text: string, terms: list<string>): string {
        if (!text || !terms || terms.length === 0)
            return text;
        
        var result = text;
        for (var i = 0; i < terms.length; i++) {
            var term = terms[i];
            if (term.length < 2) continue;
            
            var lowerResult = result.toLowerCase();
            var lowerTerm = term.toLowerCase();
            var idx = lowerResult.indexOf(lowerTerm);
            if (idx >= 0) {
                var before = result.substring(0, idx);
                var match = result.substring(idx, idx + term.length);
                var after = result.substring(idx + term.length);
                result = before + '<b><u>' + match + '</u></b>' + after;
            }
        }
        return result;
    }

    function fuzzyTokenMatch(term: string, text: string): bool {
        var q = String(term || "").toLowerCase();
        if (q.length < 4 || !text)
            return false;
        var words = String(text).toLowerCase().split(/[^a-z0-9]+/);
        for (var i = 0; i < words.length; ++i) {
            var w = words[i];
            if (w.length < 4 || Math.abs(w.length - q.length) > 1)
                continue;
            if (w.charAt(0) !== q.charAt(0))
                continue;
            if (w === q)
                return true;
            if (w.length === q.length) {
                var diff = -1;
                for (var p = 1; p < q.length; ++p) {
                    if (q.charAt(p) !== w.charAt(p)) {
                        diff = p;
                        break;
                    }
                }
                if (diff < 0)
                    return true;
                // 1 substitution or 1 adjacent transposition
                if (q.substring(diff + 1) === w.substring(diff + 1))
                    return true;
                if (diff + 1 < q.length
                        && q.charAt(diff) === w.charAt(diff + 1)
                        && q.charAt(diff + 1) === w.charAt(diff)
                        && q.substring(diff + 2) === w.substring(diff + 2)) {
                    return true;
                }
            } else {
                var shorter = q.length < w.length ? q : w;
                var longer = q.length < w.length ? w : q;
                var idx = 1;
                while (idx < shorter.length && shorter.charAt(idx) === longer.charAt(idx))
                    idx++;
                if (shorter.substring(idx) === longer.substring(idx + 1))
                    return true;
            }
        }
        return false;
    }

    function buildResults(query) {
        var q = String(query || "").toLowerCase().trim();
        if (!q.length)
            return [];

        var terms = q.split(/\s+/).filter(t => t.length > 0);
        var out = [];

        for (var i = 0; i < _entryStore.length; ++i) {
            var e = _entryStore[i];
            if (!e || _removedEntryIds[e.id] || !e.control)
                continue;
            var prep = root._ensurePreparedSearch(e);
            var label = prep.label;
            var desc = prep.desc;
            var page = prep.page;
            var sect = prep.sect;
            var kw = prep.kw;

            var score = 0;
            var matchCount = 0;
            var matchedTerms = [];

            for (var j = 0; j < terms.length; ++j) {
                var term = terms[j];
                var labelIdx = label.indexOf(term);
                var descIdx = desc.indexOf(term);
                var pageIdx = page.indexOf(term);
                var sectIdx = sect.indexOf(term);
                var kwIdx = kw.indexOf(term);

                if (labelIdx === -1 && descIdx === -1 && pageIdx === -1 && sectIdx === -1 && kwIdx === -1) {
                    if (root.fuzzyTokenMatch(term, label)) {
                        matchCount++;
                        score += 240;
                    } else if (root.fuzzyTokenMatch(term, sect + " " + kw)) {
                        matchCount++;
                        score += 120;
                    }
                    continue;
                }

                matchCount++;
                matchedTerms.push(term);

                if (labelIdx === 0) score += 1000;
                else if (labelIdx > 0) score += 500 - Math.min(labelIdx, 100);

                if (descIdx === 0) score += 300;
                else if (descIdx > 0) score += 150 - Math.min(descIdx, 50);

                if (sectIdx === 0) score += 200;
                else if (sectIdx > 0) score += 100 - Math.min(sectIdx, 50);

                if (pageIdx === 0) score += 100;
                else if (pageIdx > 0) score += 50 - Math.min(pageIdx, 25);

                if (kwIdx >= 0) score += 400;
            }

            if (matchCount < terms.length)
                continue;

            var sectionGroup = "";
            if (e.pageName && e.section) {
                sectionGroup = e.pageName + " · " + e.section;
            } else if (e.section) {
                sectionGroup = e.section;
            } else if (e.pageName) {
                sectionGroup = e.pageName;
            }

            out.push({
                optionId: e.id,
                pageIndex: e.pageIndex,
                pageName: e.pageName,
                section: sectionGroup,
                label: e.label,
                labelHighlighted: highlightTerms(e.label, matchedTerms),
                description: e.description,
                descriptionHighlighted: highlightTerms(e.description, matchedTerms),
                score: score,
                matchCount: matchCount,
                matchedTerms: matchedTerms,
                allExact: matchedTerms.length === terms.length
            });
        }

        out.sort(function(a, b) {
            if (a.score !== b.score)
                return b.score - a.score;
            var pa = (a.pageIndex !== undefined && a.pageIndex >= 0) ? a.pageIndex : 9999;
            var pb = (b.pageIndex !== undefined && b.pageIndex >= 0) ? b.pageIndex : 9999;
            return pa - pb;
        });
        
        return out.slice(0, 50);
    }

    function focusOption(optionId) {
        var e = _entryById[optionId];
        var c = e ? e.control : null;
        if (!c)
            return;

        if (typeof c.focusFromSettingsSearch === "function") {
            c.focusFromSettingsSearch();
        } else if (typeof c.forceActiveFocus === "function") {
            c.forceActiveFocus();
        }
    }
    
    function findSectionControl(pageIndex, title) {
        const wanted = String(title || "").toLowerCase().split(/[·›]/).pop().trim();
        if (!wanted) return null;
        var content = null;
        for (const e of _entryStore) {
            if (!e || _removedEntryIds[e.id] || !e.control || e.pageIndex !== pageIndex)
                continue;
            const label = String(e.label || "").toLowerCase().trim();
            // A module toggle named Dock is not the Dock section. Prefer the
            // registered section itself before matching any of its controls.
            if (label === wanted && collapsibleSections.indexOf(e.control) >= 0)
                return e.control;
            const section = String(e.section || "").toLowerCase().split(/[·›]/).pop().trim();
            if (!content && section === wanted) content = e.control;
        }
        return content;
    }

    function getControlById(optionId) {
        var e = _entryById[optionId];
        return e ? e.control : null;
    }
}
