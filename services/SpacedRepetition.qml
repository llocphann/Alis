pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick
import Quickshell
import qs.modules.common

// Host proxy only. Spaced Repetition ships exclusively inside the optional
// Alis-Intergration spaced_repetition plugin and remains inert until installed
// and enabled by the user.
Singleton {
    id: root

    readonly property var implementation: AlisIntergration.spacedRepetition
        ?? AlisIntergration.session?.spacedRepetition
        ?? null
    readonly property bool available: root.implementation !== null
    readonly property bool enabled: AlisIntergration.spacedRepetitionEnabled
    readonly property bool ready: root.implementation?.ready ?? false
    readonly property var cards: root.implementation?.cards ?? []
    readonly property var historyByDay: root.implementation?.historyByDay ?? ({})
    readonly property var analytics: root.implementation?.analytics ?? ({})
    readonly property var statsSummary: root.analytics
    readonly property int dueCount: root.implementation?.dueCount ?? 0
    readonly property int newCount: root.implementation?.newCount ?? 0
    readonly property int newDueCount: root.newCount
    readonly property int totalCount: root.implementation?.totalCount ?? 0
    readonly property int totalCards: root.totalCount
    readonly property int todayReviewedCount: root.implementation?.todayReviewedCount ?? 0
    readonly property int streakDays: root.implementation?.streakDays ?? 0
    readonly property int retentionRate: root.implementation?.retentionRate ?? 100
    readonly property string filterDeck: root.implementation?.filterDeck ?? "all"

    function ensureLoaded(): void {
        if (root.implementation && typeof root.implementation.ensureLoaded === "function")
            root.implementation.ensureLoaded()
    }
}
