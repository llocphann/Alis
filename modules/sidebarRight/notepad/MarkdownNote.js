// Shared Quick Notes Markdown presentation/formatting policy.
// Only Notepad.qml persists source; the preview is never written to disk.
function _isBlankLine(line) {
    return /^[ \t]*$/.test(line);
}

function _isAtxHeading(line) {
    return /^[ \t]{0,3}#{1,6}(?:[ \t]|$)/.test(line);
}

function _isThematicBreak(line) {
    return /^[ \t]{0,3}(?:(?:-[ \t]*){3,}|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,})$/.test(line);
}

function _isDashDivider(line) {
    return /^[ \t]{0,3}(?:-[ \t]*){3,}$/.test(line);
}

function _isSetextUnderline(line) {
    return /^[ \t]{0,3}(?:=+|-+)[ \t]*$/.test(line);
}

function _isTableDelimiter(line) {
    // Support multi-column piped/unpiped (`a | b` + `- | -`) and single-column piped (`| --- |`) GFM tables.
    if (/^[ \t]*\|[ \t]*:?-{1,}:?[ \t]*(?:\|[ \t]*:?-{1,}:?[ \t]*)*\|[ \t]*$/.test(line))
        return true;
    return /^[ \t]*\|?[ \t]*:?-{1,}:?[ \t]*(?:\|[ \t]*:?-{1,}:?[ \t]*)+\|?[ \t]*$/.test(line);
}

function _isTableRow(line) {
    return /^[ \t]*\|/.test(line);
}

function _isLinkDefinition(line) {
    return /^[ \t]{0,3}\[[^\]\n]+\]:[ \t]*\S/.test(line);
}

function _isAlignHtmlParagraph(line) {
    return /^[ \t]*<p align="(?:left|right|center|justify)">[\s\S]*<\/p>[ \t]*$/.test(line);
}

function _isBlockquote(line) {
    return /^[ \t]{0,3}>/.test(line);
}

function _isEmptyBlockquote(line) {
    return /^[ \t]{0,3}(?:>[ \t]*)+$/.test(line);
}

function _isUnorderedListItem(line) {
    return /^[ \t]*[-*+][ \t]+/.test(line);
}

function _isOrderedListItem(line) {
    return /^[ \t]*\d{1,9}[.)][ \t]+/.test(line);
}

function _isListItem(line) {
    return _isUnorderedListItem(line) || _isOrderedListItem(line);
}

function _startsParagraphInterruptingList(line) {
    return _isUnorderedListItem(line) || /^[ \t]*1[.)][ \t]+/.test(line);
}

function _hasHardBreak(line) {
    return /(?:  |\\)$/.test(line);
}

function _advanceBacktickState(line, openBackticks) {
    var state = openBackticks;
    for (var i = 0; i < line.length; i++) {
        if (line[i] === "\\" && state === 0) {
            i++;
            continue;
        }
        if (line[i] === "\x60") {
            var start = i;
            while (i + 1 < line.length && line[i + 1] === "\x60") i++;
            var run = i - start + 1;
            if (state === 0) state = run;
            else if (state === run) state = 0;
        }
    }
    return state;
}

function _normalizeErgonomicLine(line) {
    // Allow standalone or blockquote checkboxes (`[ ] task`, `[] task`, `[x] done`,
    // `- [] task`, `> [ ] task`) without requiring strict `- [ ] ` prefix.
    var normalized = line.replace(/^([ \t]*(?:>[ \t]*)*)(?:[-*+][ \t]+)?\[([ xX]?)\](?:[ \t]+|$)/, function(_, prefix, mark) {
        return prefix + "- [" + (mark === "x" || mark === "X" ? mark : " ") + "] ";
    });
    // Allow multi-hash headings without a space (`##Heading` -> `## Heading`),
    // while leaving single `#hashtag` untouched.
    normalized = normalized.replace(/^([ \t]{0,3})(#{2,6})([^\s#])/, "$1$2 $3");
    return normalized;
}

function _ergonomicMarkdownChunk(chunk, hasPriorPrefix) {
    var rawLines = chunk.replace(/\r\n?/g, "\n").split("\n");
    var lines = rawLines.map(_normalizeErgonomicLine);
    var out = [];
    var inTable = false;
    var inList = false;
    var openBackticks = 0;
    var hasPriorContent = Boolean(hasPriorPrefix);

    for (var i = 0; i < lines.length; i++) {
        var line = lines[i];
        var next = i + 1 < lines.length ? lines[i + 1] : null;
        var blank = _isBlankLine(line);

        if (blank) {
            inTable = false;
            inList = false;
            openBackticks = 0;
            out.push(line);
            continue;
        }

        // Qt 6 QTextMarkdownImporter merges the first <p> of an HTML block into
        // the preceding QTextBlock and merges newline-separated <p align=...>
        // blocks together. Group contiguous aligned paragraphs into one HTML
        // block and prepend a zero-width anchor <p> when prior content exists so
        // every aligned line starts its own properly aligned QTextBlock.
        if (_isAlignHtmlParagraph(line)) {
            inTable = false;
            inList = false;
            openBackticks = 0;
            var run = [line.trim()];
            while (i + 1 < lines.length && _isAlignHtmlParagraph(lines[i + 1])) {
                i++;
                run.push(lines[i].trim());
            }
            var afterAlign = i + 1 < lines.length ? lines[i + 1] : null;
            if (hasPriorContent) {
                if (out.length > 0 && !_isBlankLine(out[out.length - 1]))
                    out.push("");
                out.push("<p>\u200b</p>" + run.join(""));
            } else {
                out.push(run.join(""));
            }
            hasPriorContent = true;
            if (afterAlign !== null && !_isBlankLine(afterAlign))
                out.push("");
            continue;
        }

        var isTableStart = next !== null && _isTableDelimiter(next) && line.indexOf("|") !== -1;
        if (isTableStart) {
            inTable = true;
            inList = false;
        } else if (inTable && !_isTableRow(line) && line.indexOf("|") === -1) {
            inTable = false;
        }

        var isHeading = _isAtxHeading(line);
        var isRule = _isThematicBreak(line);
        var isQuote = _isBlockquote(line);
        var isLinkDef = _isLinkDefinition(line);

        if (isHeading || isRule || isQuote || isLinkDef) {
            inList = false;
        } else if (_isListItem(line)) {
            if (inList || i === 0 || _isBlankLine(lines[i - 1])
                    || _isAtxHeading(lines[i - 1]) || _isThematicBreak(lines[i - 1])
                    || _isBlockquote(lines[i - 1]) || _isAlignHtmlParagraph(lines[i - 1])
                    || _startsParagraphInterruptingList(line)) {
                inList = true;
            }
        }

        openBackticks = _advanceBacktickState(line, openBackticks);
        hasPriorContent = true;

        if (next === null || _isBlankLine(next)) {
            out.push(line);
            continue;
        }

        // Prevent `---` immediately under text from turning it into a Setext H2.
        if (!inTable && !isHeading && !isRule && !isQuote && !isLinkDef
                && _isDashDivider(next)) {
            out.push(line);
            out.push("");
            continue;
        }

        // Leave HTML alignment block separation to the aligned-run handler above.
        if (_isAlignHtmlParagraph(next)) {
            out.push(line);
            continue;
        }

        // Exit blockquote cleanly when the user stops typing `>`.
        if (isQuote && !_isBlockquote(next)) {
            out.push(line);
            out.push("");
            continue;
        }

        if (inTable || isHeading || isRule || isLinkDef
                || openBackticks > 0 || _hasHardBreak(line)) {
            out.push(line);
            continue;
        }

        if (isQuote) {
            if (_isBlockquote(next) && !_isEmptyBlockquote(line) && !_isEmptyBlockquote(next)) {
                out.push(line + "  ");
            } else {
                out.push(line);
            }
            continue;
        }

        var nextInterruptsBlock = _isAtxHeading(next)
            || _isThematicBreak(next)
            || _isSetextUnderline(next)
            || _isBlockquote(next)
            || _isAlignHtmlParagraph(next)
            || _isTableRow(next)
            || _isTableDelimiter(next)
            || _isLinkDefinition(next)
            || (inList ? _isListItem(next) : _startsParagraphInterruptingList(next));

        if (nextInterruptsBlock) {
            out.push(line);
        } else {
            out.push(line + "  ");
        }
    }

    return out.join("\n");
}

function safeReading(source) {
    var raw = String(source === undefined || source === null ? "" : source).slice(0, 160000);
    // Leave fenced-code payloads (including unclosed trailing fences) untouched,
    // but never load Markdown image URLs. The existing preview uses only owned
    // attachment images.
    return raw.split(/(\x60{3}[\s\S]*?(?:\x60{3}|$)|~{3}[\s\S]*?(?:~{3}|$))/g).map(function(part, index) {
        if (index % 2) return part;
        var sanitized = part.replace(/!\[([^\]\r\n]*)\](?:\((?:\\.|[^)\r\n])*\)|\[[^\]\r\n]*\])?/g,
                function(_, alt) { return "[Image: " + alt + "]"; })
            // Strict allowlist: permit only Quick Notes underline/alignment
            // tags; arbitrary HTML (notably remote <img>) stays escaped.
            .replace(/<(?!\/?u>|\/p>|p align="(?:left|right|center|justify)">)/g, "&lt;");
        return _ergonomicMarkdownChunk(sanitized, index > 0);
    }).join("");
}

// Offset indices use UTF-16 units, like QML TextArea.
function format(source, first, last, kind) {
    var raw = String(source === undefined || source === null ? "" : source);
    var a = Math.max(0, Math.min(raw.length, Number(first) || 0));
    var b = Math.max(a, Math.min(raw.length, Number(last) || 0));
    var selected = raw.slice(a, b);

    var alignment = kind.startsWith("align-") ? kind.slice(6) : "";
    if (["left", "right", "center", "justify"].includes(alignment)) {
        // Alignment acts on whole source paragraphs, even with no selection.
        var from = a === 0 ? 0 : raw.lastIndexOf("\n", a - 1) + 1;
        var lastPosition = b > a && raw[b - 1] === "\n" ? b - 1 : b;
        var breakAt = raw.indexOf("\n", lastPosition);
        var to = breakAt < 0 ? raw.length : breakAt;
        var lines = raw.slice(from, to).split("\n");
        var info = [], rendered = [], oldPos = from, newPos = from;
        lines.forEach(function(line) {
            var match = /^<p align="(?:left|center|right|justify)">([\s\S]*)<\/p>$/.exec(line);
            var content = match ? match[1] : line;
            var previousPrefix = match ? line.indexOf(">") + 1 : 0;
            var nextPrefix = alignment === "left" || !line.trim() ? ""
                : '<p align="' + alignment + '">';
            var next = !line.trim() ? line
                : alignment === "left" ? content : nextPrefix + content + "</p>";
            info.push({ oldStart:oldPos, oldEnd:oldPos + line.length,
                newStart:newPos, oldPrefix:previousPrefix,
                newPrefix:nextPrefix.length, contentLength:content.length });
            rendered.push(next);
            oldPos += line.length + 1;
            newPos += next.length + 1;
        });
        var changed = rendered.join("\n");
        if (changed === raw.slice(from, to)) return null;
        function mapCursor(position) {
            for (var i = 0; i < info.length; i++) {
                var section = info[i];
                if (position <= section.oldEnd) {
                    var contentOffset = Math.max(0, Math.min(section.contentLength,
                        position - section.oldStart - section.oldPrefix));
                    return section.newStart + section.newPrefix + contentOffset;
                }
            }
            return from + changed.length;
        }
        return {from:from, to:to, insert:changed,
            selectionStart:mapCursor(a), selectionEnd:mapCursor(b)};
    }

    if (kind === "link") {
        return {from:a, to:b, insert:"[" + selected + "](https://)",
            selectionStart:selected.length ? a + 3 + selected.length : a + 1,
            selectionEnd:selected.length ? a + 11 + selected.length : a + 1};
    }
    var marker = kind === "bold" ? "**" : kind === "italic" ? "*"
        : kind === "underline" ? "<u>" : kind === "code" ? "\x60" : "";
    if (!marker) return null;
    var closing = kind === "underline" ? "</u>" : marker;
    var n = marker.length, endLength = closing.length;
    if (a >= n && raw.slice(a-n, a) === marker
            && raw.slice(b, b+endLength) === closing) {
        return {from:a-n, to:b+endLength, insert:selected,
            selectionStart:a-n, selectionEnd:a-n+selected.length};
    }
    if (selected.length >= n+endLength && selected.startsWith(marker)
            && selected.endsWith(closing)) {
        var inner = selected.slice(n, -endLength);
        return {from:a, to:b, insert:inner,
            selectionStart:a, selectionEnd:a+inner.length};
    }
    return {from:a, to:b, insert:marker + selected + closing,
        selectionStart:a+n, selectionEnd:a+n+selected.length};
}

// The persistent image helper saves files with SHA256 basenames and owned URLs.
function attachmentUrls(source, directory) {
    var result = [], raw = String(source || "");
    var owner = String(directory || "").replace(/\/+$/, "");
    var pattern = /!\[[^\]\r\n]*\]\((file:\/\/[^)\r\n]+)\)/g, match;
    while ((match = pattern.exec(raw)) !== null) {
        var url = match[1], path;
        try { path = decodeURIComponent(url.slice(7)); }
        catch (error) { continue; }
        if (!path.startsWith(owner + "/")) continue;
        var file = path.slice(owner.length + 1);
        if (!/^[a-f0-9]{64}\.(?:png|jpg|webp|gif|bmp|tiff)$/.test(file)) continue;
        if (!result.includes(url)) result.push(url);
        if (result.length >= 32) break;
    }
    return result;
}
