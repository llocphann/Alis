pragma ComponentBehavior: Bound
pragma Singleton

import QtQuick
import Quickshell
import qs.modules.common

// Host proxy only. Planner ships inside the built-in Alis-Intergration planner
// plugin and stays lazy until demanded by the user.
Singleton {
    id: root

    readonly property var implementation: AlisIntergration.planner
        ?? AlisIntergration.session?.planner
        ?? null
    readonly property bool available: root.implementation !== null
    readonly property bool enabled: AlisIntergration.plannerEnabled
    readonly property bool isOpen: root.implementation?.isOpen ?? false
    readonly property bool overlayMode: root.implementation?.overlayMode ?? (Config.options?.dashboard?.planner?.overlayMode ?? true)
    readonly property bool runningInBackground: root.implementation?.runningInBackground ?? false
    readonly property string activeViewMode: root.implementation?.activeViewMode ?? (Config.options?.dashboard?.planner?.defaultViewMode ?? "week")
    readonly property int todayEventCount: root.implementation?.todayEventCount ?? 0

    function open(): void {
        AlisIntergration._dispatchPlannerIpc("open")
    }
    function toggle(): void {
        AlisIntergration._dispatchPlannerIpc("toggle")
    }
    function openOverlay(): void {
        AlisIntergration._dispatchPlannerIpc("openOverlay")
    }
    function openWindow(): void {
        AlisIntergration._dispatchPlannerIpc("openWindow")
    }
    function openWeek(): void {
        AlisIntergration._dispatchPlannerIpc("openWeek")
    }
    function openYear(): void {
        AlisIntergration._dispatchPlannerIpc("openYear")
    }
    function openForDate(isoDate: string): void {
        AlisIntergration.openPlannerForDate(isoDate)
    }
    function close(): void {
        AlisIntergration._dispatchPlannerIpc("close")
    }
    function quit(): void {
        AlisIntergration._dispatchPlannerIpc("quit")
    }
}
