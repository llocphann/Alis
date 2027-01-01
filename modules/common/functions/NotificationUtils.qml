pragma Singleton
import Quickshell
import "MarkdownUtils.js" as MarkdownUtils

Singleton {
    id: root
    /**
     * @param { string } summary 
     * @returns { string }
     */
    function findSuitableMaterialSymbol(summary = "") {
        const defaultType = 'chat';
        if (summary.length === 0) return defaultType;

        const keywordsToTypes = {
            'reboot': 'restart_alt',
            'record': 'screen_record',
            'battery': 'power',
            'power': 'power',
            'screenshot': 'screenshot_monitor',
            'welcome': 'waving_hand',
            'time': 'scheduleb',
            'installed': 'download',
            'configuration reloaded': 'reset_wrench',
            'unable': 'question_mark',
            "couldn't": 'question_mark',
            'config': 'reset_wrench',
            'update': 'update',
            'ai response': 'neurology',
            'control': 'settings',
            'upsca': 'compare',
            'compress': 'compress',
            'upload': 'cloud_upload',
            'music': 'queue_music',
            'install': 'deployed_code_update',
            'input': 'keyboard_alt',
            'preedit': 'keyboard_alt',
            'startswith:file': 'folder_copy', // Declarative startsWith check
        };

        const lowerSummary = summary.toLowerCase();

        for (const [keyword, type] of Object.entries(keywordsToTypes)) {
            if (keyword.startsWith('startswith:')) {
                const startsWithKeyword = keyword.replace('startswith:', '');
                if (lowerSummary.startsWith(startsWithKeyword)) {
                    return type;
                }
            } else if (lowerSummary.includes(keyword)) {
                return type;
            }
        }

        return defaultType;
    }

    /**
     * @param { number | string | Date } timestamp 
     * @returns { string }
     */
    function getFriendlyNotifTimeString(timestamp) {
        if (!timestamp) return '';
        const messageTime = new Date(timestamp);
        const now = new Date();
        const diffMs = now.getTime() - messageTime.getTime();

        // Less than 1 minute
        if (diffMs < 60000)
            return 'Now';

        // Same day - show relative time
        if (messageTime.toDateString() === now.toDateString()) {
            const diffMinutes = Math.floor(diffMs / 60000);
            const diffHours = Math.floor(diffMs / 3600000);

            if (diffHours > 0) {
                return `${diffHours}h`;
            } else {
                return `${diffMinutes}m`;
            }
        }

        // Yesterday
        if (messageTime.toDateString() === new Date(now.getTime() - 86400000).toDateString())
            return 'Yesterday';

        // Older dates
        return Qt.formatDateTime(messageTime, "MMMM dd");
    }

    function _containsRawHtml(text) {
        const stripped = String(text ?? "")
            .replace(/```[\s\S]*?```/g, "")
            .replace(/`[^`\n]+`/g, "")
        return /<(?:a|b|i|u|br|p|div|span|img|ul|ol|li|code|pre|strong|em|s)\b/i.test(stripped)
    }

    function processNotificationBody(body, appName) {
        let processedBody = String(body ?? "")
        
        // Clean Chromium-based browsers notifications - remove first line
        if (appName) {
            const lowerApp = String(appName).toLowerCase()
            const chromiumBrowsers = [
                "brave", "chrome", "chromium", "vivaldi", "opera", "microsoft edge"
            ]

            if (chromiumBrowsers.some(name => lowerApp.includes(name))) {
                const lines = processedBody.split('\n\n')

                if (lines.length > 1 && lines[0].startsWith('<a')) {
                    processedBody = lines.slice(1).join('\n\n')
                }
            }
        }

        const hasHtml = root._containsRawHtml(processedBody)
        if (!hasHtml) {
            const isAlisEvent = String(appName ?? "").toLowerCase().includes("alis events")
            const boldFirst = isAlisEvent && processedBody.indexOf("\n") !== -1
            if (MarkdownUtils.hasMarkdownSyntax(processedBody)) {
                processedBody = MarkdownUtils.formatNotificationMarkdown(processedBody, {
                    maxLines: 6,
                    boldFirstLine: boldFirst
                })
            } else {
                processedBody = MarkdownUtils.formatPlainNotificationHtml(processedBody, {
                    maxLines: 6,
                    boldFirstLine: boldFirst
                })
            }
        } else {
            processedBody = processedBody.replace(/<img/gi, '\n\n<img')
        }
        
        return processedBody
    }

    function compactNotificationPreview(body, summary = "", appName = "") {
        const rawInput = String(body ?? "")
        const hasHtml = root._containsRawHtml(rawInput)
        const isMarkdownPlain = !hasHtml && MarkdownUtils.hasMarkdownSyntax(rawInput)
        let raw = isMarkdownPlain
            ? MarkdownUtils.stripMarkdownToPlain(rawInput, { maxLines: 3, joiner: " · " })
            : String(processNotificationBody(rawInput, String(appName ?? "")) ?? "")
        if (!raw)
            return ""
        if (!isMarkdownPlain) {
            raw = raw
                .replace(/<\/(?:p|div|li)>/gi, " · ")
                .replace(/(?:<br\s*\/?>|\r?\n)+/gi, " · ")
                .replace(/<[^>]*>/g, " ")
                .replace(/&nbsp;/gi, " ")
                .replace(/&amp;/gi, "&")
                .replace(/&lt;/gi, "<")
                .replace(/&gt;/gi, ">")
                .replace(/&quot;/gi, "\"")
                .replace(/&#39;|&#x27;|&apos;/gi, "'")
        }
        raw = raw
            .replace(/\s+/g, " ")
            .replace(/(?:\s*·\s*){2,}/g, " · ")
            .replace(/^\s*(?:·\s*)+|(?:\s*·)+\s*$/g, "")
            .trim()
        if (!raw)
            return ""
        // Condense long URLs into their host
        raw = raw.replace(/https?:\/\/([^\/\s]+)(?:\/[^\s]{10,})/gi, "$1")
        // Condense raw filesystem paths (/home/user/.../file.png -> file.png)
        raw = raw.replace(/(^|[\s(\["'])(?:file:\/\/)?(?:~\/(?:[^\s<>'"\/]+\/)*|\/(?:[^\s<>'"\/]+\/)+)([^\s<>'"\/]+)\/?/g, "$1$2")
        const cleanSummary = String(summary ?? "").trim()
        if (cleanSummary.length > 0) {
            const lowerRaw = raw.toLowerCase()
            const lowerSum = cleanSummary.toLowerCase()
            if (lowerRaw === lowerSum)
                return ""
            if (lowerRaw.startsWith(lowerSum)) {
                const afterSum = raw.slice(cleanSummary.length)
                if (/^\s*[:–—\-·•|]+\s*/.test(afterSum)) {
                    const rest = afterSum.replace(/^\s*[:–—\-·•|]+\s*/, "").trim()
                    if (rest.length > 0)
                        raw = rest
                }
            }
        }
        return raw.trim()
    }
}
