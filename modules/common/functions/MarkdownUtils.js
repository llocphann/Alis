.pragma library

function escapeHtml(raw) {
    return String(raw ?? "")
        .replace(/&/g, "&amp;")
        .replace(/</g, "&lt;")
        .replace(/>/g, "&gt;")
        .replace(/"/g, "&quot;")
        .replace(/'/g, "&#39;");
}

function _formatInlineMarks(text) {
    var s = String(text ?? "");
    // Bold + italic
    s = s.replace(/\*\*\*([^*]+)\*\*\*/g, "<b><i>$1</i></b>");
    // Bold
    s = s.replace(/\*\*([^*\n]+)\*\*/g, "<b>$1</b>");
    s = s.replace(/__([^_\n]+)__/g, "<b>$1</b>");
    // Strikethrough
    s = s.replace(/~~([^~\n]+)~~/g, "<s>$1</s>");
    // Italic
    s = s.replace(/(^|[\s(])\*([^*\n]+)\*(?=[\s.,;:!?)]|$)/g, "$1<i>$2</i>");
    s = s.replace(/(^|[\s(])_([^_\n]+)_(?=[\s.,;:!?)]|$)/g, "$1<i>$2</i>");
    return s;
}

function _formatInline(escapedText, opts) {
    var accent = (opts && opts.accentColor) ? String(opts.accentColor) : "#6aa6f8";
    var muted = (opts && opts.mutedColor) ? String(opts.mutedColor) : "#9aa4b2";
    var codeBg = (opts && opts.codeBgColor) ? String(opts.codeBgColor) : "rgba(128,128,128,0.18)";
    var s = String(escapedText ?? "");
    // Inline code first (protect spans)
    var codeSlots = [];
    s = s.replace(/`([^`\n]+)`/g, function(_, code) {
        var idx = codeSlots.length;
        codeSlots.push("<code style='background-color:" + codeBg + ";padding:1px 4px;font-family:monospace;'>" + code + "</code>");
        return "\u0001CODE" + idx + "\u0002";
    });
    // Markdown links [label](url): format label inline marks while protecting url in slots so __, _, or # in URLs aren't mangled
    var linkSlots = [];
    s = s.replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, function(_, label, url) {
        var idx = linkSlots.length;
        linkSlots.push("<a href='" + url + "' style='color:" + accent + ";text-decoration:none;'>" + _formatInlineMarks(label) + "</a>");
        return "\u0001LINK" + idx + "\u0002";
    });
    s = _formatInlineMarks(s);
    // Inline #tags (avoid HTML entities like &#39;)
    s = s.replace(/(^|\s)(#[a-zA-Z][a-zA-Z0-9_\-\/]*)/g, function(_, lead, tag) {
        return lead + "<span style='color:" + accent + ";font-weight:600;'>" + tag + "</span>";
    });
    // Restore links first (in case link labels contain inline code placeholders), using function replacer to avoid $&/$$ expansion
    for (var j = 0; j < linkSlots.length; j++) {
        (function(val) {
            s = s.replace("\u0001LINK" + j + "\u0002", function() { return val; });
        })(linkSlots[j]);
    }
    // Restore inline code with function replacer so $$ / $& / $' inside code stay verbatim
    for (var i = 0; i < codeSlots.length; i++) {
        (function(val) {
            s = s.replace("\u0001CODE" + i + "\u0002", function() { return val; });
        })(codeSlots[i]);
    }
    return s;
}

function isMetadataFooterLine(line) {
    var trimmed = String(line ?? "").trim();
    return /^#(?:workout|exercise|gym)\s*[·•\-]\s*\d{4}-\d{2}-\d{2}\s*$/i.test(trimmed);
}

function renderMarkdownHtml(raw, opts) {
    var normalized = String(raw ?? "").replace(/\r\n/g, "\n");
    if (!normalized.trim())
        return "";
    var o = opts || {};
    var accent = o.accentColor ? String(o.accentColor) : "#6aa6f8";
    var muted = o.mutedColor ? String(o.mutedColor) : "#9aa4b2";
    var codeBg = o.codeBgColor ? String(o.codeBgColor) : "rgba(128,128,128,0.18)";
    var interactiveCheckboxes = o.interactiveCheckboxes === true;
    var hideMetaFooter = o.hideMetaFooter === true;
    // Keep exact original line indices so checkbox:<lineIdx> ALWAYS matches toggleCheckboxLine(raw, lineIdx)
    var lines = normalized.split("\n");
    var firstNonBlank = 0;
    while (firstNonBlank < lines.length && !lines[firstNonBlank].trim())
        firstNonBlank++;
    var lastNonBlank = lines.length - 1;
    while (lastNonBlank >= firstNonBlank && !lines[lastNonBlank].trim())
        lastNonBlank--;

    var htmlLines = [];
    var inCodeFence = false;
    var codeBuf = [];

    function flushCodeFence() {
        if (codeBuf.length > 0) {
            htmlLines.push("<div style='background-color:" + codeBg
                + ";padding:5px 7px;margin-top:3px;margin-bottom:3px;font-family:monospace;font-size:92%;'>"
                + codeBuf.join("<br/>") + "</div>");
            codeBuf = [];
        }
    }

    for (var i = firstNonBlank; i <= lastNonBlank; i++) {
        var rawLine = lines[i];
        var trimmed = rawLine.trim();

        // Fenced code blocks ```
        if (/^```/.test(trimmed)) {
            if (inCodeFence) {
                flushCodeFence();
                inCodeFence = false;
            } else {
                inCodeFence = true;
            }
            continue;
        }
        if (inCodeFence) {
            codeBuf.push(escapeHtml(rawLine).replace(/ /g, "&nbsp;"));
            continue;
        }

        if (!trimmed) {
            if (htmlLines.length > 0 && htmlLines[htmlLines.length - 1] !== "<div style='height:4px;'></div>")
                htmlLines.push("<div style='height:4px;'></div>");
            continue;
        }
        if (hideMetaFooter && isMetadataFooterLine(trimmed))
            continue;

        // Compact Markdown table rows (| a | b |)
        if (/^\|.+\|$/.test(trimmed)) {
            if (/^\|[\s:|-]+\|$/.test(trimmed))
                continue;
            var cells = trimmed.slice(1, -1).split("|").map(function(c) {
                return _formatInline(escapeHtml(c.trim()), o);
            });
            var isHeaderRow = (i + 1 <= lastNonBlank) && /^\|[\s:|-]+\|$/.test(lines[i + 1].trim());
            var rowText = cells.join("&nbsp;&nbsp;<span style='color:" + muted + ";'>·</span>&nbsp;&nbsp;");
            htmlLines.push("<div style='margin-top:1px;margin-bottom:1px;"
                + (isHeaderRow ? "font-weight:600;'><b>" + rowText + "</b>" : "'>" + rowText) + "</div>");
            continue;
        }

        // Horizontal rule
        if (/^(?:---+|\*\*\*+|___+)$/.test(trimmed)) {
            htmlLines.push("<hr style='border:0;height:1px;background-color:" + muted + ";'/>");
            continue;
        }
        // Headings
        var hm = trimmed.match(/^(#{1,6})\s+(.+)$/);
        if (hm) {
            var lvl = hm[1].length;
            var hSize = lvl === 1 ? "115%" : (lvl === 2 ? "107%" : "100%");
            htmlLines.push("<div style='font-size:" + hSize + ";font-weight:700;margin-top:3px;margin-bottom:2px;'>"
                + _formatInline(escapeHtml(hm[2]), o) + "</div>");
            continue;
        }
        // Blockquote
        var qm = trimmed.match(/^>\s?(.*)$/);
        if (qm) {
            htmlLines.push("<div style='color:" + muted + ";margin-left:8px;'>│ "
                + _formatInline(escapeHtml(qm[1]), o) + "</div>");
            continue;
        }

        // Track leading indentation for nested lists & checklists
        var leadMatch = rawLine.match(/^([ \t]*)/);
        var leadSpaces = leadMatch ? leadMatch[1].replace(/\t/g, "  ").length : 0;
        var indentPx = Math.min(3, Math.floor(leadSpaces / 2)) * 12;
        var indentStyle = indentPx > 0 ? ("margin-left:" + indentPx + "px;") : "";

        // Task list checkbox: - [x] or - [ ]
        var cm = trimmed.match(/^(?:[-*+]\s+)?\[([ xX])\]\s*(.+)$/);
        if (cm) {
            var checked = cm[1].toLowerCase() === "x";
            var glyph = checked ? "☑" : "☐";
            var glyphColor = checked ? accent : muted;
            var bodyHtml = _formatInline(escapeHtml(cm[2]), o);
            if (checked)
                bodyHtml = "<span style='color:" + muted + ";text-decoration:line-through;'>" + bodyHtml + "</span>";
            var boxHtml = interactiveCheckboxes
                ? ("<a href='checkbox:" + i + "' style='color:" + glyphColor + ";text-decoration:none;font-weight:700;'>" + glyph + "</a>")
                : ("<span style='color:" + glyphColor + ";font-weight:700;'>" + glyph + "</span>");
            htmlLines.push("<div style='margin-top:2px;margin-bottom:2px;" + indentStyle + "'>" + boxHtml + "&nbsp;&nbsp;" + bodyHtml + "</div>");
            continue;
        }
        // Unordered bullet
        var bm = trimmed.match(/^[-*+]\s+(.+)$/);
        if (bm) {
            htmlLines.push("<div style='margin-top:1px;margin-bottom:1px;" + indentStyle + "'><span style='color:" + accent + ";'>•</span>&nbsp;&nbsp;"
                + _formatInline(escapeHtml(bm[1]), o) + "</div>");
            continue;
        }
        // Ordered list
        var om = trimmed.match(/^(\d+)[.)]\s+(.+)$/);
        if (om) {
            htmlLines.push("<div style='margin-top:1px;margin-bottom:1px;" + indentStyle + "'><span style='color:" + accent + ";font-weight:600;'>"
                + om[1] + ".</span>&nbsp;" + _formatInline(escapeHtml(om[2]), o) + "</div>");
            continue;
        }
        // Metadata footer line styled subtly when shown
        if (isMetadataFooterLine(trimmed)) {
            htmlLines.push("<div style='margin-top:4px;font-size:90%;color:" + muted + ";'>"
                + _formatInline(escapeHtml(trimmed), o) + "</div>");
            continue;
        }
        // Regular paragraph line
        htmlLines.push("<div style='margin-top:1px;margin-bottom:1px;'>" + _formatInline(escapeHtml(trimmed), o) + "</div>");
    }
    if (inCodeFence)
        flushCodeFence();
    return htmlLines.join("");
}

function toggleCheckboxLine(raw, lineIndex) {
    var lines = String(raw ?? "").replace(/\r\n/g, "\n").split("\n");
    var idx = Math.trunc(Number(lineIndex));
    if (!Number.isInteger(idx) || idx < 0 || idx >= lines.length)
        return String(raw ?? "");
    var line = lines[idx];
    if (/^(\s*(?:[-*+]\s+)?)\[ \](.*)$/.test(line)) {
        lines[idx] = line.replace(/^(\s*(?:[-*+]\s+)?)\[ \](.*)$/, "$1[x]$2");
    } else if (/^(\s*(?:[-*+]\s+)?)\[[xX]\](.*)$/.test(line)) {
        lines[idx] = line.replace(/^(\s*(?:[-*+]\s+)?)\[[xX]\](.*)$/, "$1[ ]$2");
    }
    return lines.join("\n");
}

function stripMarkdownToPlain(raw, opts) {
    var text = String(raw ?? "").replace(/\r\n/g, "\n").trim();
    if (!text)
        return "";
    var o = opts || {};
    var maxLines = Number(o.maxLines || 0);
    var joiner = (o.joiner !== undefined) ? String(o.joiner) : " · ";
    var lines = text.split("\n");
    var clean = [];
    var inFence = false;
    for (var i = 0; i < lines.length; i++) {
        var line = lines[i].trim();
        if (/^```/.test(line)) {
            inFence = !inFence;
            continue;
        }
        if (!line || isMetadataFooterLine(line))
            continue;
        if (/^(?:---+|\*\*\*+|___+)$/.test(line) || /^\|[\s:|-]+\|$/.test(line))
            continue;
        if (inFence) {
            clean.push(line.replace(/\s+/g, " "));
            continue;
        }
        if (/^\|.+\|$/.test(line)) {
            var tCells = line.slice(1, -1).split("|").map(function(c) { return _stripInlinePlain(c); }).filter(Boolean);
            if (tCells.length > 0)
                clean.push(tCells.join(" · "));
            continue;
        }
        line = line.replace(/^#{1,6}\s+/, "");
        line = line.replace(/^>\s?/, "");
        var cm = line.match(/^(?:[-*+]\s+)?\[([ xX])\]\s*(.+)$/);
        if (cm) {
            line = (cm[1].toLowerCase() === "x" ? "✓ " : "○ ") + cm[2];
        } else {
            line = line.replace(/^[-*+]\s+/, "• ");
        }
        line = _stripInlinePlain(line);
        if (line)
            clean.push(line);
    }
    if (maxLines > 0 && clean.length > maxLines) {
        var remaining = clean.length - maxLines;
        clean = clean.slice(0, maxLines);
        clean.push("+" + remaining + " more");
    }
    return clean.join(joiner);
}

function hasMarkdownSyntax(raw) {
    var text = String(raw ?? "");
    if (!text)
        return false;
    return /(?:^|\n)\s*(?:(?:[-*+]\s+)?\[[ xX]\]\s+\S|#{1,6}\s+|[-*+]\s+\S|>\s+\S|\d+[.)]\s+\S|```|\|.+\||\s*(?:---+|\*\*\*+|___+)\s*$)/.test(text)
        || /\*\*[^*\n]+\*\*/.test(text)
        || /__[^_\n]+__/.test(text)
        || /~~[^~\n]+~~/.test(text)
        || /(^|[\s(])\*[^*\s][^*\n]*\*(?=[\s.,;:!?)]|$)/.test(text)
        || /(^|[\s(])_[^_\s][^_\n]*_(?=[\s.,;:!?)]|$)/.test(text)
        || /`[^`\n]+`/.test(text)
        || /\[[^\]]+\]\(https?:\/\/[^\s)]+\)/.test(text)
        || /#(?:workout|exercise|gym)\s*[·•\-]\s*\d{4}-\d{2}-\d{2}/i.test(text);
}

function formatNotificationMarkdown(raw, opts) {
    var text = String(raw ?? "").replace(/\r\n/g, "\n").trim();
    if (!text)
        return "";
    var o = opts || {};
    var maxLines = Number(o.maxLines || 0);
    var boldFirstLine = o.boldFirstLine === true;
    var styledMarkers = o.styledMarkers === true;
    var accent = o.accentColor ? String(o.accentColor) : "#6aa6f8";
    var muted = o.mutedColor ? String(o.mutedColor) : "#9aa4b2";
    var codeBg = o.codeBgColor ? String(o.codeBgColor) : "rgba(128,128,128,0.18)";
    var normTitle = String(o.eventTitle ?? "").replace(/^\[Workout\]\s*/i, "").trim();
    var lines = text.split("\n");
    var rendered = [];
    var inFence = false;
    for (var i = 0; i < lines.length; i++) {
        var trimmed = lines[i].trim();
        if (/^```/.test(trimmed)) {
            inFence = !inFence;
            continue;
        }
        if (!trimmed || isMetadataFooterLine(trimmed))
            continue;
        if (/^(?:---+|\*\*\*+|___+)$/.test(trimmed) || /^\|[\s:|-]+\|$/.test(trimmed))
            continue;
        if (inFence) {
            rendered.push("<code style='background-color:" + codeBg + ";padding:1px 4px;font-family:monospace;'>"
                + escapeHtml(trimmed) + "</code>");
            continue;
        }
        if (/^\|.+\|$/.test(trimmed)) {
            var cells = trimmed.slice(1, -1).split("|").map(function(c) {
                return _formatInline(escapeHtml(c.trim()), o);
            }).filter(Boolean);
            if (cells.length > 0)
                rendered.push(cells.join(" · "));
            continue;
        }
        var hm = trimmed.match(/^#{1,6}\s+(.+)$/);
        if (hm) {
            var headingText = hm[1].trim();
            if (normTitle.length > 0 && rendered.length === 0) {
                var strippedHead = headingText.replace(/^\[Workout\]\s*/i, "").trim();
                if (strippedHead.toLowerCase() === normTitle.toLowerCase()) {
                    continue;
                } else if (strippedHead.toLowerCase().startsWith(normTitle.toLowerCase())) {
                    var tail = strippedHead.slice(normTitle.length);
                    if (/^\s*[:·•\-–—|]+\s*/.test(tail)) {
                        var rem = tail.replace(/^\s*[:·•\-–—|]+\s*/, "").trim();
                        if (!rem)
                            continue;
                        headingText = rem;
                    }
                }
            }
            rendered.push("<b>" + _formatInline(escapeHtml(headingText), o) + "</b>");
            continue;
        }
        var cm = trimmed.match(/^(?:[-*+]\s+)?\[([ xX])\]\s*(.+)$/);
        if (cm) {
            var checked = cm[1].toLowerCase() === "x";
            var content = _formatInline(escapeHtml(cm[2]), o);
            if (styledMarkers) {
                var boxGlyph = checked ? "☑" : "☐";
                var boxCol = checked ? accent : muted;
                rendered.push("<span style='color:" + boxCol + ";font-weight:700;'>" + boxGlyph + "</span>&nbsp;"
                    + (checked ? ("<span style='color:" + muted + ";text-decoration:line-through;'>" + content + "</span>") : content));
            } else {
                rendered.push(checked ? ("✓ <s>" + content + "</s>") : ("○ " + content));
            }
            continue;
        }
        var bm = trimmed.match(/^[-*+]\s+(.+)$/);
        if (bm) {
            var bullet = styledMarkers ? ("<span style='color:" + accent + ";'>•</span>&nbsp;") : "• ";
            rendered.push(bullet + _formatInline(escapeHtml(bm[1]), o));
            continue;
        }
        var om = trimmed.match(/^(\d+)[.)]\s+(.+)$/);
        if (om) {
            var numPrefix = styledMarkers
                ? ("<span style='color:" + accent + ";font-weight:600;'>" + om[1] + ".</span>&nbsp;")
                : (om[1] + ". ");
            rendered.push(numPrefix + _formatInline(escapeHtml(om[2]), o));
            continue;
        }
        var qm = trimmed.match(/^>\s?(.+)$/);
        if (qm) {
            rendered.push("<i>" + _formatInline(escapeHtml(qm[1]), o) + "</i>");
            continue;
        }
        if (boldFirstLine && rendered.length === 0) {
            rendered.push("<b>" + _formatInline(escapeHtml(trimmed), o) + "</b>");
        } else if (/^\+\d+\s+more$/i.test(trimmed)) {
            rendered.push("<i>" + escapeHtml(trimmed) + "</i>");
        } else if (trimmed.startsWith("✓ ")) {
            rendered.push("✓ <s>" + _formatInline(escapeHtml(trimmed.slice(2)), o) + "</s>");
        } else {
            rendered.push(_formatInline(escapeHtml(trimmed), o));
        }
    }
    if (maxLines > 0 && rendered.length > maxLines) {
        var extra = rendered.length - maxLines;
        rendered = rendered.slice(0, maxLines);
        rendered.push(styledMarkers
            ? ("<span style='color:" + muted + ";'><i>+" + extra + " more</i></span>")
            : ("<i>+" + extra + " more</i>"));
    }
    return rendered.join("<br/>");
}

function _stripInlinePlain(line) {
    return String(line ?? "")
        .replace(/\[([^\]]+)\]\((https?:\/\/[^\s)]+)\)/g, "$1")
        .replace(/\*\*\*([^*]+)\*\*\*/g, "$1")
        .replace(/\*\*([^*]+)\*\*/g, "$1")
        .replace(/__([^_]+)__/g, "$1")
        .replace(/~~([^~]+)~~/g, "$1")
        .replace(/`([^`]+)`/g, "$1")
        .replace(/(^|[\s(])\*([^*\n]+)\*(?=[\s.,;:!?)]|$)/g, "$1$2")
        .replace(/(^|[\s(])_([^_\n]+)_(?=[\s.,;:!?)]|$)/g, "$1$2")
        .replace(/\s+/g, " ")
        .trim();
}

function formatEventNotificationBody(headerLine, description, maxBodyLines, eventTitle) {
    var header = String(headerLine ?? "").trim();
    var rawDesc = String(description ?? "").replace(/\r\n/g, "\n").trim();
    if (!rawDesc)
        return header;
    var cap = Math.max(1, Number(maxBodyLines || 4));
    var lines = rawDesc.split("\n");
    var bodyLines = [];
    var inFence = false;
    for (var i = 0; i < lines.length; i++) {
        var trimmed = lines[i].trim();
        if (/^```/.test(trimmed)) {
            inFence = !inFence;
            continue;
        }
        if (!trimmed || isMetadataFooterLine(trimmed))
            continue;
        if (/^(?:---+|\*\*\*+|___+)$/.test(trimmed) || /^\|[\s:|-]+\|$/.test(trimmed))
            continue;
        if (inFence) {
            bodyLines.push(trimmed);
            continue;
        }
        var cm = trimmed.match(/^(?:[-*+]\s+)?\[([ xX])\]\s*(.+)$/);
        if (cm) {
            bodyLines.push((cm[1].toLowerCase() === "x" ? "✓ " : "○ ") + _stripInlinePlain(cm[2]));
            continue;
        }
        var bm = trimmed.match(/^[-*+]\s+(.+)$/);
        if (bm) {
            bodyLines.push("• " + _stripInlinePlain(bm[1]));
            continue;
        }
        var hm = trimmed.match(/^#{1,4}\s+(.+)$/);
        if (hm) {
            bodyLines.push(_stripInlinePlain(hm[1]));
            continue;
        }
        var qm = trimmed.match(/^>\s?(.+)$/);
        if (qm) {
            bodyLines.push(_stripInlinePlain(qm[1]));
            continue;
        }
        if (/^\|.+\|$/.test(trimmed)) {
            var cells = trimmed.slice(1, -1).split("|").map(function(c) { return _stripInlinePlain(c); }).filter(Boolean);
            if (cells.length > 0)
                bodyLines.push(cells.join(" · "));
            continue;
        }
        var cleaned = _stripInlinePlain(trimmed);
        if (cleaned)
            bodyLines.push(cleaned);
    }
    var normTitle = String(eventTitle ?? "").replace(/^\[Workout\]\s*/i, "").trim();
    if (normTitle.length > 0 && bodyLines.length > 0) {
        var firstStripped = bodyLines[0].replace(/^\[Workout\]\s*/i, "").trim();
        var lowFirst = firstStripped.toLowerCase();
        var lowTitle = normTitle.toLowerCase();
        if (lowFirst === lowTitle) {
            bodyLines.shift();
        } else if (lowFirst.startsWith(lowTitle)) {
            var afterTitle = firstStripped.slice(normTitle.length);
            if (/^\s*[:·•\-–—|]+\s*/.test(afterTitle)) {
                var rest = afterTitle.replace(/^\s*[:·•\-–—|]+\s*/, "").trim();
                if (!rest) {
                    bodyLines.shift();
                } else if (header.length > 0 && rest.length <= 28) {
                    header = header + " · " + rest;
                    bodyLines.shift();
                } else {
                    bodyLines[0] = rest;
                }
            }
        }
    }
    if (bodyLines.length === 0)
        return header;
    var extra = 0;
    if (bodyLines.length > cap) {
        extra = bodyLines.length - cap;
        bodyLines = bodyLines.slice(0, cap);
    }
    if (extra > 0)
        bodyLines.push("+" + extra + " more");
    return header.length > 0 ? (header + "\n" + bodyLines.join("\n")) : bodyLines.join("\n");
}

function formatPlainNotificationHtml(raw, opts) {
    var text = String(raw ?? "").replace(/\r\n/g, "\n").trim();
    if (!text)
        return "";
    var o = opts || {};
    var maxLines = Number(o.maxLines || 0);
    var boldFirstLine = o.boldFirstLine === true;
    var lines = text.split("\n");
    var out = [];
    for (var i = 0; i < lines.length; i++) {
        var trimmed = lines[i].trim();
        if (!trimmed)
            continue;
        var esc = escapeHtml(trimmed);
        if (boldFirstLine && out.length === 0) {
            out.push("<b>" + esc + "</b>");
        } else if (/^\+\d+\s+more$/i.test(trimmed)) {
            out.push("<i>" + esc + "</i>");
        } else if (trimmed.startsWith("✓ ")) {
            out.push("✓ <s>" + escapeHtml(trimmed.slice(2)) + "</s>");
        } else {
            out.push(esc);
        }
    }
    if (maxLines > 0 && out.length > maxLines) {
        var extra = out.length - maxLines;
        out = out.slice(0, maxLines);
        out.push("<i>+" + extra + " more</i>");
    }
    return out.join("<br/>");
}
