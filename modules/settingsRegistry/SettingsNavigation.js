// One persisted arrangement; no renderer injects a second forced heading.
var SCHEMA_VERSION = 22;

function arrange(raw, defaults, pageCount, retired) {
    var saved = null;
    try { saved = typeof raw === "string" && raw ? JSON.parse(raw) : (raw && typeof raw === "object" ? raw : null); } catch (e) {}
    var hasSavedGroups = Array.isArray(saved) ? saved.length > 0 : (Array.isArray(saved?.groups) && saved.groups.length > 0);
    var savedVersion = Array.isArray(saved) ? 1 : Number(saved?.version || 0);
    var needsV14Migration = !saved || Array.isArray(saved) || savedVersion < 14;
    var needsV15Migration = !saved || Array.isArray(saved) || savedVersion < 15;
    var needsV16Migration = !saved || Array.isArray(saved) || savedVersion < 16;
    var needsV17Migration = !saved || Array.isArray(saved) || savedVersion < 17;
    var needsV18Migration = !saved || Array.isArray(saved) || savedVersion < 18;
    var needsV19Migration = !saved || Array.isArray(saved) || savedVersion < 19;
    var needsV20Migration = !saved || Array.isArray(saved) || savedVersion < 20;
    var needsV21Migration = !saved || Array.isArray(saved) || savedVersion < 21;
    var needsV22Migration = !saved || Array.isArray(saved) || savedVersion < SCHEMA_VERSION;

    var groups = Array.isArray(saved) ? saved : saved?.groups;
    if (!Array.isArray(groups) || !groups.length) groups = defaults;

    var baseRetired = Array.isArray(retired) ? retired.slice() : [];
    if (needsV14Migration) {
        [14, 15].forEach(function(rIdx) {
            if (baseRetired.indexOf(rIdx) < 0) baseRetired.push(rIdx);
        });
    }
    if (needsV15Migration) {
        if (baseRetired.indexOf(9) < 0) baseRetired.push(9);
    }
    if (needsV17Migration) {
        if (baseRetired.indexOf(11) < 0) baseRetired.push(11);
    }
    if (needsV18Migration) {
        if (baseRetired.indexOf(10) < 0) baseRetired.push(10);
    }
    if (needsV19Migration) {
        if (baseRetired.indexOf(16) < 0) baseRetired.push(16);
    }
    if (needsV21Migration) {
        if (baseRetired.indexOf(22) < 0) baseRetired.push(22);
    }

    var hidden = Array.from(new Set(Array.from(saved?.hidden || []).filter(
        i => Number.isInteger(i) && i >= 0 && i < pageCount && baseRetired.indexOf(i) < 0)));
    if (needsV18Migration && hasSavedGroups) {
        hidden = hidden.filter(function(i) { return i !== 29; });
    }
    if (needsV19Migration && hasSavedGroups) {
        hidden = hidden.filter(function(i) { return i !== 41; });
    }
    var seen = new Set(baseRetired.concat(hidden)), out = [];
    groups.forEach(function(group) {
        if (!group || typeof group.label !== "string") return;
        var label = group.label.trim();
        var lowLabel = label.toLowerCase();
        if (needsV21Migration && hasSavedGroups && lowLabel === "panels & dock") label = "Panels";
        if (needsV22Migration && hasSavedGroups) {
            if (lowLabel === "abyss" || lowLabel === "abyss & bar" || lowLabel === "bar & shell")
                label = "Edges";
            else if (lowLabel === "display & windows")
                label = "Display & Input";
            else if (lowLabel === "tools" || lowLabel === "tools & shortcuts")
                label = "Capture";
        }
        if (!label) return;
        var target = out.find(g => g.label.toLowerCase() === label.toLowerCase());
        if (!target) { target = { label: label, pages: [] }; out.push(target); }
        Array.from(group.pages || []).forEach(function(index) {
            if (!Number.isInteger(index) || index < 0 || index >= pageCount || seen.has(index)) return;
            target.pages.push(index); seen.add(index);
        });
    });
    if (needsV16Migration && hasSavedGroups && pageCount > 40 && !seen.has(40)) {
        var sysTarget = out.find(function(g) { return g.label.toLowerCase() === "system & power"; })
            || out.find(function(g) { return g.pages.indexOf(1) >= 0 || g.pages.indexOf(7) >= 0; });
        if (sysTarget) {
            sysTarget.pages.push(40);
            seen.add(40);
        }
    }
    for (var index = 0; index < pageCount; index++) {
        if (seen.has(index)) continue;
        var home = (defaults || []).find(g => Array.isArray(g.pages) && g.pages.indexOf(index) >= 0);
        var label = home?.label || "More", target = out.find(g => g.label.toLowerCase() === label.toLowerCase());
        if (!target) { target = { label: label, pages: [] }; out.push(target); }
        target.pages.push(index); seen.add(index);
    }

    if (needsV14Migration && hasSavedGroups) {
        var displayGroup = out.find(function(g) {
            var low = g.label.toLowerCase();
            return low === "display & input" || low === "display & windows";
        });
        if (displayGroup) {
            if (displayGroup.pages.indexOf(33) >= 0) {
                displayGroup.pages = displayGroup.pages.filter(function(p) { return p !== 33; });
                if (hidden.indexOf(33) < 0 && baseRetired.indexOf(33) < 0) {
                    var abyssGroup = out.find(function(g) {
                        var low = g.label.toLowerCase();
                        return low === "edges" || low === "abyss" || low === "abyss & bar" || low === "bar & shell";
                    }) || out.find(function(g) {
                        return g.pages.indexOf(2) >= 0 || g.pages.indexOf(37) >= 0;
                    });
                    if (!abyssGroup) {
                        var defAbyss = (defaults || []).find(function(g) { return Array.isArray(g.pages) && g.pages.indexOf(33) >= 0; });
                        abyssGroup = { label: defAbyss?.label || "Edges", pages: [] };
                        out.unshift(abyssGroup);
                    }
                    if (abyssGroup.pages.indexOf(33) < 0) {
                        var idx34 = abyssGroup.pages.indexOf(34);
                        var idx37 = abyssGroup.pages.indexOf(37);
                        var idx2 = abyssGroup.pages.indexOf(2);
                        if (idx34 >= 0) abyssGroup.pages.splice(idx34 + 1, 0, 33);
                        else if (idx37 >= 0) abyssGroup.pages.splice(idx37, 0, 33);
                        else if (idx2 >= 0) abyssGroup.pages.splice(idx2 + 1, 0, 33);
                        else abyssGroup.pages.push(33);
                    }
                }
            }

            if (displayGroup.pages.indexOf(10) >= 0) {
                displayGroup.pages = displayGroup.pages.filter(function(p) { return p !== 10; });
                var panelsGroup = out.find(function(g) {
                    return g.label.toLowerCase() === "panels & dock";
                }) || out.find(function(g) {
                    return g.pages.indexOf(22) >= 0 || g.pages.indexOf(23) >= 0;
                });
                if (!panelsGroup) {
                    var defPanels = (defaults || []).find(function(g) { return Array.isArray(g.pages) && g.pages.indexOf(10) >= 0; });
                    panelsGroup = { label: defPanels?.label || "Panels & Dock", pages: [] };
                    out.push(panelsGroup);
                }
                if (hidden.indexOf(10) < 0 && baseRetired.indexOf(10) < 0 && panelsGroup.pages.indexOf(10) < 0) {
                    panelsGroup.pages.push(10);
                }
            }
        }
    }

    if (needsV15Migration && hasSavedGroups) {
        var existingTools = out.find(function(g) {
            var low = g.label.toLowerCase();
            return low === "capture" || low === "tools";
        });
        for (var gi = out.length - 1; gi >= 0; gi--) {
            var grp = out[gi];
            if (!grp || grp.label.toLowerCase() !== "tools & shortcuts")
                continue;
            if (existingTools && existingTools !== grp) {
                grp.pages.forEach(function(p) {
                    if (existingTools.pages.indexOf(p) < 0) existingTools.pages.push(p);
                });
                out.splice(gi, 1);
            } else {
                grp.label = "Capture";
                existingTools = grp;
            }
        }
    }

    var appsGroup = out.find(function(g) { return g.pages.indexOf(39) >= 0 && g.pages.indexOf(24) >= 0; });
    var compGroup = out.find(function(g) { return g.pages.indexOf(37) >= 0; });
    if (appsGroup && compGroup && appsGroup !== compGroup) {
        appsGroup.pages = appsGroup.pages.filter(function(p) { return p !== 24; });
        if (appsGroup.label === "Apps & AI") appsGroup.label = "Applications";
        if (compGroup.pages.indexOf(24) < 0) {
            var cIdx = compGroup.pages.indexOf(37);
            compGroup.pages.splice(cIdx + 1, 0, 24);
        }
    }
    if (needsV18Migration && hasSavedGroups) {
        var panelsGroupV18 = out.find(function(g) { return g.label.toLowerCase() === "panels & dock"; })
            || out.find(function(g) { return g.pages.indexOf(22) >= 0 || g.pages.indexOf(23) >= 0; });
        if (panelsGroupV18) {
            [23, 29].forEach(function(pid) {
                if (hidden.indexOf(pid) >= 0 || baseRetired.indexOf(pid) >= 0 || pid >= pageCount) return;
                out.forEach(function(g) {
                    if (g !== panelsGroupV18)
                        g.pages = g.pages.filter(function(p) { return p !== pid; });
                });
            });
            panelsGroupV18.pages = [23, 29].filter(function(pid) {
                return pid < pageCount && hidden.indexOf(pid) < 0 && baseRetired.indexOf(pid) < 0;
            }).concat(panelsGroupV18.pages.filter(function(p) {
                return p !== 22 && p !== 16 && p !== 23 && p !== 29 && p !== 10;
            }));
        }
    }
    if (needsV19Migration && hasSavedGroups) {
        var panelsGroupV19 = out.find(function(g) { return g.label.toLowerCase() === "panels & dock"; })
            || out.find(function(g) { return g.pages.indexOf(22) >= 0 || g.pages.indexOf(23) >= 0; });
        if (panelsGroupV19) {
            [23, 41, 29].forEach(function(pid) {
                if (hidden.indexOf(pid) >= 0 || baseRetired.indexOf(pid) >= 0 || pid >= pageCount) return;
                out.forEach(function(g) {
                    if (g !== panelsGroupV19)
                        g.pages = g.pages.filter(function(p) { return p !== pid; });
                });
            });
            panelsGroupV19.pages = [23, 41, 29].filter(function(pid) {
                return pid < pageCount && hidden.indexOf(pid) < 0 && baseRetired.indexOf(pid) < 0;
            }).concat(panelsGroupV19.pages.filter(function(p) {
                return p !== 22 && p !== 16 && p !== 23 && p !== 41 && p !== 29 && p !== 10;
            }));
        }
    }
    if (needsV21Migration && hasSavedGroups) {
        var panelsGroupV21 = out.find(function(g) {
                var low = g.label.toLowerCase();
                return low === "panels & dock" || low === "panels";
            })
            || out.find(function(g) { return g.pages.indexOf(22) >= 0 || g.pages.indexOf(23) >= 0; });
        if (panelsGroupV21) {
            if (panelsGroupV21.label === "Panels & Dock")
                panelsGroupV21.label = "Panels";
            [23, 41, 29].forEach(function(pid) {
                if (hidden.indexOf(pid) >= 0 || baseRetired.indexOf(pid) >= 0 || pid >= pageCount) return;
                out.forEach(function(g) {
                    if (g !== panelsGroupV21)
                        g.pages = g.pages.filter(function(p) { return p !== pid; });
                });
            });
            panelsGroupV21.pages = [23, 41, 29].filter(function(pid) {
                return pid < pageCount && hidden.indexOf(pid) < 0 && baseRetired.indexOf(pid) < 0;
            }).concat(panelsGroupV21.pages.filter(function(p) {
                return p !== 22 && p !== 16 && p !== 23 && p !== 41 && p !== 29 && p !== 10;
            }));
        }
        out.forEach(function(g) {
            g.pages = g.pages.filter(function(p) { return p !== 22; });
        });
    }
    if (needsV20Migration && hasSavedGroups) {
        var companionPagesV20 = [37, 24].filter(function(pid) {
            return pid < pageCount && hidden.indexOf(pid) < 0 && baseRetired.indexOf(pid) < 0;
        });
        var companionGroupV20 = out.find(function(g) { return g.label.toLowerCase() === "companion & ai"; });
        if (companionPagesV20.length > 0 || companionGroupV20) {
            out.forEach(function(g) {
                if (g !== companionGroupV20)
                    g.pages = g.pages.filter(function(p) { return p !== 37 && p !== 24; });
            });
            if (!companionGroupV20) {
                companionGroupV20 = { label: "Companion & AI", pages: companionPagesV20.slice() };
                var abyssIdxV20 = out.findIndex(function(g) {
                    var low = g.label.toLowerCase();
                    return low === "edges" || low === "abyss & bar";
                });
                if (abyssIdxV20 < 0)
                    abyssIdxV20 = out.findIndex(function(g) { return g.label.toLowerCase() === "abyss"; });
                if (abyssIdxV20 >= 0)
                    out.splice(abyssIdxV20 + 1, 0, companionGroupV20);
                else
                    out.unshift(companionGroupV20);
            } else {
                companionGroupV20.pages = companionPagesV20.concat(companionGroupV20.pages.filter(function(p) {
                    return p !== 37 && p !== 24;
                }));
            }
        }
    }
    var names = {};
    if (saved && saved.names && typeof saved.names === "object" && !Array.isArray(saved.names)) {
        Object.keys(saved.names).forEach(function(k) {
            var idx = Number(k), val = typeof saved.names[k] === "string" ? saved.names[k].trim() : "";
            if (Number.isInteger(idx) && idx >= 0 && idx < pageCount && val) names[String(idx)] = val;
        });
    }
    return { version: SCHEMA_VERSION, groups: out, hidden: hidden, names: names };
}
