// Built-in sample presets and user preset helpers for Edit Abyss Layout.
// Captures and restores Modules, Screen Edge styling, Popups/IPC positions, and Companion anchor.

var EDGES = ["top", "right", "bottom", "left"];

// Shipped presets are locked as read-only / non-overwritable / non-deletable.
var LOCK_BUILT_IN_PRESETS = true;

var BUILT_IN_PRESETS = [
    {
        "id": "builtin-main",
        "name": "Alis",
        "description": "Saved layout preset",
        "icon": "space_dashboard",
        "createdAt": "2027-01-01T05:51:00.000Z",
        "modules": {
            "placements": [
                {
                    "id": "dock",
                    "kind": "dock",
                    "edge": "bottom",
                    "position": 0.5,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "autoHide": true,
                    "autoHidePushWindows": false
                },
                {
                    "id": "distroIcon",
                    "kind": "distroIcon",
                    "edge": "top",
                    "position": 0.006598958333333333,
                    "enabled": true,
                    "alignment": "start",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "groupId": "grp-1"
                },
                {
                    "id": "resources",
                    "kind": "resources",
                    "edge": "top",
                    "position": 0.04885689405888538,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 0.9872738486842105,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "groupId": "grp-1"
                },
                {
                    "id": "activeWindow",
                    "kind": "activeWindow",
                    "edge": "top",
                    "position": 0.10259550198495826,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "groupId": "grp-1"
                },
                {
                    "id": "timer",
                    "kind": "timer",
                    "edge": "top",
                    "position": 0.3267418178233438,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1.3466902955271567,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "groupId": "grp-8"
                },
                {
                    "id": "utilButtons",
                    "kind": "utilButtons",
                    "edge": "top",
                    "position": 0.38223673271556263,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "groupId": "grp-8"
                },
                {
                    "id": "media",
                    "kind": "media",
                    "edge": "top",
                    "position": 0.45079154344111466,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "groupId": "grp-8"
                },
                {
                    "id": "workspaces",
                    "kind": "workspaces",
                    "edge": "top",
                    "position": 0.5056223958333333,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "groupId": "grp-8"
                },
                {
                    "id": "clock",
                    "kind": "clock",
                    "edge": "top",
                    "position": 0.5770548107255521,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "groupId": "grp-8"
                },
                {
                    "id": "battery",
                    "kind": "battery",
                    "edge": "top",
                    "position": 0.9857421875,
                    "enabled": true,
                    "alignment": "end",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "groupId": "grp-3"
                },
                {
                    "id": "weather",
                    "kind": "weather",
                    "edge": "top",
                    "position": 0.6364898297844374,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "groupId": "grp-8"
                },
                {
                    "id": "shellUpdate",
                    "kind": "shellUpdate",
                    "edge": "top",
                    "position": 0.6611279738433228,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "groupId": "grp-8"
                },
                {
                    "id": "tray",
                    "kind": "tray",
                    "edge": "top",
                    "position": 0.939765501774448,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 0,
                    "groupId": "grp-3"
                },
                {
                    "id": "notesTimers",
                    "kind": "notesTimers",
                    "edge": "left",
                    "position": 0.9415516212136323,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 270
                },
                {
                    "id": "notificationActivity",
                    "kind": "notificationActivity",
                    "edge": "right",
                    "position": 0.9415414695057834,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 90
                },
                {
                    "id": "cava-1795252663986",
                    "kind": "cava",
                    "edge": "bottom",
                    "position": 0.05,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 180,
                    "cornerWrap": true,
                    "cornerWrapGroupSize": 0.6,
                    "autoHide": true,
                    "autoHidePushWindows": true,
                    "settings": {
                        "width": 48
                    }
                },
                {
                    "id": "cava-1795252687292",
                    "kind": "cava",
                    "edge": "bottom",
                    "position": 0.95,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 180,
                    "cornerWrap": true,
                    "cornerWrapGroupSize": 0.6,
                    "cavaStyle": "wave",
                    "autoHide": true,
                    "autoHidePushWindows": true,
                    "settings": {
                        "width": 48
                    }
                }
            ],
            "gap": 9.650236593059937,
            "size": 1,
            "edgeSizes": {
                "top": 0.8499999999999999,
                "right": 1,
                "bottom": 1,
                "left": 0.9990976259689923
            },
            "edgeThicknesses": {
                "top": 10,
                "right": 10,
                "bottom": -1,
                "left": 10
            },
            "edgeWidthAffectsModules": {
                "top": false,
                "right": false,
                "bottom": false,
                "left": false
            },
            "edgeJoinModules": {
                "top": false,
                "right": false,
                "bottom": false,
                "left": true
            },
            "edgeModuleRadii": {
                "top": -1,
                "right": -1,
                "bottom": -1,
                "left": -1
            },
            "edgeRoundZeroCorners": {
                "top": true,
                "right": false,
                "bottom": false,
                "left": false
            },
            "singleModuleExpansion": {
                "top": "edge",
                "right": "edge",
                "bottom": "edge",
                "left": "edge"
            }
        },
        "positions": [
            {
                "kind": "wifi",
                "outputName": "",
                "edge": "top",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "notificationCenter",
                "outputName": "",
                "edge": "right",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "notifications",
                "outputName": "",
                "edge": "top",
                "alignment": "center",
                "position": 0.5097005208333333
            },
            {
                "kind": "quickNotes",
                "outputName": "",
                "edge": "left",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "keyboardLayout",
                "outputName": "",
                "edge": "top",
                "alignment": "center",
                "position": 0.5046456473214286
            },
            {
                "kind": "mediaOsd",
                "outputName": "",
                "edge": "bottom",
                "alignment": "center",
                "position": 0.5050380608974359
            },
            {
                "kind": "keyboard",
                "outputName": "",
                "edge": "bottom",
                "alignment": "custom",
                "position": 0.5010552428909952
            }
        ],
        "companion": {
            "edge": "bottom",
            "along": 0.137
        }
    },
    {
        "id": "builtin-caelestia",
        "name": "Caelestia",
        "description": "Saved layout preset",
        "icon": "auto_awesome",
        "createdAt": "2026-12-30T10:10:54.965Z",
        "modules": {
            "placements": [
                {
                    "id": "dock",
                    "kind": "dock",
                    "edge": "bottom",
                    "position": 0.5,
                    "enabled": true,
                    "alignment": "center",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "autoHide": true,
                    "autoHidePushWindows": false
                },
                {
                    "id": "distroIcon",
                    "kind": "distroIcon",
                    "edge": "left",
                    "position": 0.010292708333333334,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 270,
                    "groupId": "grp-3"
                },
                {
                    "id": "resources",
                    "kind": "resources",
                    "edge": "left",
                    "position": 0.08214739583333334,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 0.9872738486842105,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 90,
                    "groupId": "grp-3"
                },
                {
                    "id": "activeWindow",
                    "kind": "activeWindow",
                    "edge": "left",
                    "position": 0.1565947916666667,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 90,
                    "groupId": "grp-3"
                },
                {
                    "id": "utilButtons",
                    "kind": "utilButtons",
                    "edge": "left",
                    "position": 0.5979765625,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 90,
                    "groupId": "grp-2"
                },
                {
                    "id": "media",
                    "kind": "media",
                    "edge": "left",
                    "position": 0.6714687500000001,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 270,
                    "groupId": "grp-2"
                },
                {
                    "id": "workspaces",
                    "kind": "workspaces",
                    "edge": "left",
                    "position": 0.49685156249999995,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 270,
                    "groupId": "grp-2"
                },
                {
                    "id": "clock",
                    "kind": "clock",
                    "edge": "left",
                    "position": 0.41380729166666663,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 90,
                    "groupId": "grp-2"
                },
                {
                    "id": "weather",
                    "kind": "weather",
                    "edge": "left",
                    "position": 0.3536197916666666,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 90,
                    "groupId": "grp-2"
                },
                {
                    "id": "shellUpdate",
                    "kind": "shellUpdate",
                    "edge": "left",
                    "position": 0.8299640625000001,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 270,
                    "groupId": "grp-1"
                },
                {
                    "id": "tray",
                    "kind": "tray",
                    "edge": "left",
                    "position": 0.9047526041666667,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 270,
                    "groupId": "grp-1"
                },
                {
                    "id": "timer",
                    "kind": "timer",
                    "edge": "left",
                    "position": 0.1918786458333334,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1.3466902955271567,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 90,
                    "groupId": "grp-3"
                },
                {
                    "id": "battery",
                    "kind": "battery",
                    "edge": "left",
                    "position": 0.9809739583333333,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 270,
                    "groupId": "grp-1"
                },
                {
                    "id": "notesTimers",
                    "kind": "notesTimers",
                    "edge": "top",
                    "position": 0.9641980580986445,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 0
                },
                {
                    "id": "notificationActivity",
                    "kind": "notificationActivity",
                    "edge": "bottom",
                    "position": 1,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 0
                },
                {
                    "id": "cava-1795252663986",
                    "kind": "cava",
                    "edge": "top",
                    "position": 0.95,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 180,
                    "cornerWrap": true,
                    "cornerWrapGroupSize": 0.85,
                    "cavaStyle": "wave",
                    "autoHide": true,
                    "settings": {
                        "width": 48
                    }
                },
                {
                    "id": "cava-1795252687292",
                    "kind": "cava",
                    "edge": "bottom",
                    "position": 0.95,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 180,
                    "cornerWrap": true,
                    "cornerWrapGroupSize": 0.85,
                    "autoHide": true,
                    "settings": {
                        "width": 48
                    }
                }
            ],
            "gap": 10,
            "size": 1,
            "edgeSizes": {
                "top": 1,
                "right": 1,
                "bottom": 1,
                "left": 1
            },
            "edgeThicknesses": {
                "top": 10,
                "right": 10,
                "bottom": -1,
                "left": 16
            },
            "edgeWidthAffectsModules": {
                "top": true,
                "right": false,
                "bottom": false,
                "left": true
            },
            "edgeJoinModules": {
                "top": true,
                "right": false,
                "bottom": false,
                "left": false
            },
            "edgeModuleRadii": {
                "top": -1,
                "right": -1,
                "bottom": -1,
                "left": -1
            },
            "edgeRoundZeroCorners": {
                "top": false,
                "right": false,
                "bottom": false,
                "left": false
            },
            "singleModuleExpansion": {
                "top": "edge",
                "right": "edge",
                "bottom": "edge",
                "left": "edge"
            }
        },
        "positions": [
            {
                "kind": "wifi",
                "outputName": "",
                "edge": "top",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "notificationCenter",
                "outputName": "",
                "edge": "right",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "notifications",
                "outputName": "",
                "edge": "top",
                "alignment": "center",
                "position": 0.5097005208333333
            },
            {
                "kind": "quickNotes",
                "outputName": "",
                "edge": "left",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "keyboardLayout",
                "outputName": "",
                "edge": "top",
                "alignment": "center",
                "position": 0.5046456473214286
            },
            {
                "kind": "mediaOsd",
                "outputName": "",
                "edge": "bottom",
                "alignment": "center",
                "position": 0.5050380608974359
            },
            {
                "kind": "keyboard",
                "outputName": "",
                "edge": "bottom",
                "alignment": "custom",
                "position": 0.5010552428909952
            }
        ],
        "companion": {
            "edge": "bottom",
            "along": 0.17
        }
    },
    {
        "id": "builtin-end4",
        "name": "End-4",
        "description": "Saved layout preset",
        "icon": "view_quilt",
        "createdAt": "2026-12-30T10:57:34.093Z",
        "modules": {
            "placements": [
                {
                    "id": "dock",
                    "kind": "dock",
                    "edge": "bottom",
                    "position": 0.5,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": true,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "autoHide": true,
                    "autoHidePushWindows": false
                },
                {
                    "id": "distroIcon",
                    "kind": "distroIcon",
                    "edge": "top",
                    "position": 0.008343387075475472,
                    "enabled": true,
                    "alignment": "start",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "resources",
                    "kind": "resources",
                    "edge": "top",
                    "position": 0.0414325243898867,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 0.9872738486842105,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "activeWindow",
                    "kind": "activeWindow",
                    "edge": "top",
                    "position": 0.08315681986583304,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "utilButtons",
                    "kind": "utilButtons",
                    "edge": "top",
                    "position": 0.38161433688222923,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "media",
                    "kind": "media",
                    "edge": "top",
                    "position": 0.44736641323278126,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "workspaces",
                    "kind": "workspaces",
                    "edge": "top",
                    "position": 0.5,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "clock",
                    "kind": "clock",
                    "edge": "top",
                    "position": 0.5486610312576873,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "weather",
                    "kind": "weather",
                    "edge": "top",
                    "position": 0.6075764709176251,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "battery",
                    "kind": "battery",
                    "edge": "top",
                    "position": 0.9915593380023413,
                    "enabled": true,
                    "alignment": "end",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "tray",
                    "kind": "tray",
                    "edge": "top",
                    "position": 0.9740652798325401,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "timer",
                    "kind": "timer",
                    "edge": "top",
                    "position": 0.6657295363433228,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1.3466902955271567,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "shellUpdate",
                    "kind": "shellUpdate",
                    "edge": "top",
                    "position": 0.9248658072539613,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false
                },
                {
                    "id": "notesTimers",
                    "kind": "notesTimers",
                    "edge": "left",
                    "position": 0.9415516212136323,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 270
                },
                {
                    "id": "notificationActivity",
                    "kind": "notificationActivity",
                    "edge": "right",
                    "position": 0.9415414695057834,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 90
                },
                {
                    "id": "cava-1795252663986",
                    "kind": "cava",
                    "edge": "bottom",
                    "position": 0.05,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 180,
                    "cornerWrap": true,
                    "cornerWrapGroupSize": 0.6,
                    "autoHide": true,
                    "autoHidePushWindows": true,
                    "settings": {
                        "width": 48
                    }
                },
                {
                    "id": "cava-1795252687292",
                    "kind": "cava",
                    "edge": "bottom",
                    "position": 0.95,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 180,
                    "cornerWrap": true,
                    "cornerWrapGroupSize": 0.6,
                    "cavaStyle": "wave",
                    "autoHide": true,
                    "autoHidePushWindows": true,
                    "settings": {
                        "width": 48
                    }
                }
            ],
            "gap": 9.650236593059937,
            "size": 1,
            "edgeSizes": {
                "top": 1.3,
                "right": 1,
                "bottom": 0.6,
                "left": 0.9990976259689923
            },
            "edgeThicknesses": {
                "top": 10,
                "right": 10,
                "bottom": -1,
                "left": 10
            },
            "edgeWidthAffectsModules": {
                "top": true,
                "right": false,
                "bottom": false,
                "left": false
            },
            "edgeJoinModules": {
                "top": true,
                "right": false,
                "bottom": false,
                "left": true
            },
            "edgeModuleRadii": {
                "top": -1,
                "right": -1,
                "bottom": -1,
                "left": -1
            },
            "edgeRoundZeroCorners": {
                "top": true,
                "right": false,
                "bottom": false,
                "left": false
            },
            "singleModuleExpansion": {
                "top": "edge",
                "right": "edge",
                "bottom": "edge",
                "left": "edge"
            }
        },
        "positions": [
            {
                "kind": "wifi",
                "outputName": "",
                "edge": "top",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "notificationCenter",
                "outputName": "",
                "edge": "right",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "notifications",
                "outputName": "",
                "edge": "top",
                "alignment": "center",
                "position": 0.5097005208333333
            },
            {
                "kind": "quickNotes",
                "outputName": "",
                "edge": "left",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "keyboardLayout",
                "outputName": "",
                "edge": "top",
                "alignment": "center",
                "position": 0.5046456473214286
            },
            {
                "kind": "mediaOsd",
                "outputName": "",
                "edge": "bottom",
                "alignment": "center",
                "position": 0.5050380608974359
            },
            {
                "kind": "keyboard",
                "outputName": "",
                "edge": "bottom",
                "alignment": "custom",
                "position": 0.5010552428909952
            }
        ],
        "companion": {
            "edge": "bottom",
            "along": 0.137
        }
    },
    {
        "id": "builtin-island",
        "name": "Island",
        "description": "Saved layout preset",
        "icon": "widgets",
        "createdAt": "2026-12-30T05:33:37.026Z",
        "modules": {
            "placements": [
                {
                    "id": "cava-1795252663986",
                    "kind": "cava",
                    "edge": "top",
                    "position": 0.05,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 0.85,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 180,
                    "cornerWrap": true,
                    "detached": true,
                    "autoHide": true,
                    "autoHidePushWindows": true,
                    "settings": {
                        "width": 48,
                        "gradientCount": 8
                    }
                },
                {
                    "id": "distroIcon",
                    "kind": "distroIcon",
                    "edge": "top",
                    "position": 0.0515625,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 0.85,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 0,
                    "detached": true,
                    "groupId": "grp-4"
                },
                {
                    "id": "resources",
                    "kind": "resources",
                    "edge": "top",
                    "position": 0.09375,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 0.85,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 0,
                    "detached": true,
                    "groupId": "grp-4"
                },
                {
                    "id": "shellUpdate",
                    "kind": "shellUpdate",
                    "edge": "top",
                    "position": 0.33229166666666665,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "detached": true,
                    "groupId": "grp-5",
                    "autoHide": true
                },
                {
                    "id": "utilButtons",
                    "kind": "utilButtons",
                    "edge": "top",
                    "position": 0.3828125,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "detached": true,
                    "groupId": "grp-5",
                    "autoHide": true
                },
                {
                    "id": "media",
                    "kind": "media",
                    "edge": "top",
                    "position": 0.44895833333333335,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "detached": true,
                    "groupId": "grp-5",
                    "autoHide": true
                },
                {
                    "id": "workspaces",
                    "kind": "workspaces",
                    "edge": "top",
                    "position": 0.5013020833333334,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "detached": true,
                    "groupId": "grp-5",
                    "autoHide": false,
                    "autoHidePushWindows": false
                },
                {
                    "id": "clock",
                    "kind": "clock",
                    "edge": "top",
                    "position": 0.5736979166666667,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "detached": true,
                    "groupId": "grp-5",
                    "autoHide": true
                },
                {
                    "id": "weather",
                    "kind": "weather",
                    "edge": "top",
                    "position": 0.6341145833333334,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "detached": true,
                    "groupId": "grp-5",
                    "autoHide": true
                },
                {
                    "id": "timer",
                    "kind": "timer",
                    "edge": "top",
                    "position": 0.6640625,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1.3466902955271567,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "detached": true,
                    "groupId": "grp-5",
                    "autoHide": true
                },
                {
                    "id": "tray",
                    "kind": "tray",
                    "edge": "top",
                    "position": 0.871875,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 0,
                    "detached": true,
                    "groupId": "grp-2"
                },
                {
                    "id": "battery",
                    "kind": "battery",
                    "edge": "top",
                    "position": 0.9291666666666667,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 0,
                    "detached": true,
                    "groupId": "grp-2"
                },
                {
                    "id": "notesTimers",
                    "kind": "notesTimers",
                    "edge": "bottom",
                    "position": 0,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 0
                },
                {
                    "id": "notificationActivity",
                    "kind": "notificationActivity",
                    "edge": "right",
                    "position": 0.9854166666666667,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": true,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 90
                },
                {
                    "id": "activeWindow",
                    "kind": "activeWindow",
                    "edge": "top",
                    "position": 0.14765625,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 0.85,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 0,
                    "detached": true,
                    "groupId": "grp-4"
                },
                {
                    "id": "cava-1795252687292",
                    "kind": "cava",
                    "edge": "top",
                    "position": 0.95,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 180,
                    "cornerWrap": true,
                    "detached": true,
                    "cavaStyle": "wave",
                    "autoHide": true,
                    "autoHidePushWindows": true,
                    "settings": {
                        "width": 48
                    }
                },
                {
                    "id": "dock",
                    "kind": "dock",
                    "edge": "bottom",
                    "position": 0.5,
                    "enabled": true,
                    "alignment": "free",
                    "customSize": false,
                    "size": 1,
                    "depth": 1,
                    "influence": 1,
                    "compact": false,
                    "joinCorner": false,
                    "showIcon": true,
                    "locked": false,
                    "rotation": 0,
                    "detached": true,
                    "autoHide": true,
                    "autoHidePushWindows": false,
                    "settings": {
                        "height": 60,
                        "iconSize": 35,
                        "showDashboardButton": false,
                        "showRunningApps": true,
                        "monochromeIcons": false,
                        "separatePinnedFromRunning": false,
                        "notificationBadge": false,
                        "smartIndicator": true,
                        "showAllWindowDots": true,
                        "maxIndicatorDots": 1,
                        "showOnDesktop": true
                    }
                }
            ],
            "gap": 5,
            "size": 1,
            "edgeSizes": {
                "top": 0.85,
                "right": 1,
                "bottom": 1,
                "left": 1
            },
            "edgeThicknesses": {
                "top": 0,
                "right": 0,
                "bottom": 0,
                "left": 0
            },
            "edgeWidthAffectsModules": {
                "top": false,
                "right": false,
                "bottom": false,
                "left": false
            },
            "edgeJoinModules": {
                "top": false,
                "right": false,
                "bottom": false,
                "left": true
            },
            "edgeModuleRadii": {
                "top": -1,
                "right": -1,
                "bottom": -1,
                "left": -1
            },
            "edgeRoundZeroCorners": {
                "top": true,
                "right": false,
                "bottom": false,
                "left": false
            },
            "singleModuleExpansion": {
                "top": "edge",
                "right": "edge",
                "bottom": "edge",
                "left": "edge"
            }
        },
        "positions": [
            {
                "kind": "wifi",
                "outputName": "",
                "edge": "top",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "notificationCenter",
                "outputName": "",
                "edge": "right",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "notifications",
                "outputName": "",
                "edge": "top",
                "alignment": "center",
                "position": 0.5097005208333333
            },
            {
                "kind": "quickNotes",
                "outputName": "",
                "edge": "left",
                "alignment": "custom",
                "position": 1,
                "joinCorner": true
            },
            {
                "kind": "keyboardLayout",
                "outputName": "",
                "edge": "top",
                "alignment": "center",
                "position": 0.5046456473214286
            },
            {
                "kind": "mediaOsd",
                "outputName": "",
                "edge": "bottom",
                "alignment": "center",
                "position": 0.5050380608974359
            },
            {
                "kind": "keyboard",
                "outputName": "",
                "edge": "bottom",
                "alignment": "custom",
                "position": 0.5010552428909952
            }
        ],
        "companion": {
            "edge": "bottom",
            "along": 0.137
        }
    }
];

var LEGACY_SHIPPED_PRESET_IDS = {
    "user-mwu8fwa2-se9j": "main",
    "user-mwuuslp1-zfs7": "caelestia",
    "user-mx5llsky-w4x2": "end-4",
    "user-mxpt9udl-3k7v": "island",
    "user-my8l47bj-hr2t": "alis"
};

function isBuiltInId(id) {
    var key = String(id || "").trim();
    if (!key) return false;
    for (var i = 0; i < BUILT_IN_PRESETS.length; ++i) {
        if (BUILT_IN_PRESETS[i].id === key) return true;
    }
    return false;
}

function isBuiltInName(name) {
    var key = String(name || "").trim().toLowerCase();
    if (!key) return false;
    for (var i = 0; i < BUILT_IN_PRESETS.length; ++i) {
        if (String(BUILT_IN_PRESETS[i].name || "").trim().toLowerCase() === key) return true;
    }
    return false;
}

function isBuiltInLocked(id) {
    return LOCK_BUILT_IN_PRESETS === true && isBuiltInId(id);
}

function isBuiltInNameLocked(name) {
    return LOCK_BUILT_IN_PRESETS === true && isBuiltInName(name);
}

function builtInIdByName(name) {
    var key = String(name || "").trim().toLowerCase();
    if (!key) return "";
    for (var i = 0; i < BUILT_IN_PRESETS.length; ++i) {
        if (String(BUILT_IN_PRESETS[i].name || "").trim().toLowerCase() === key)
            return BUILT_IN_PRESETS[i].id;
    }
    return "";
}

function builtInTemplateById(id) {
    var key = String(id || "").trim();
    if (!key) return null;
    for (var i = 0; i < BUILT_IN_PRESETS.length; ++i) {
        if (BUILT_IN_PRESETS[i].id === key) return BUILT_IN_PRESETS[i];
    }
    return null;
}

function _toArray(value) {
    if (!value) return [];
    if (Array.isArray(value)) return value;
    if (typeof value === "object" && typeof value.length === "number" && value.length >= 0) {
        var arr = [];
        for (var i = 0; i < value.length; ++i) arr.push(value[i]);
        return arr;
    }
    return [];
}

function _clone(value) {
    try {
        return JSON.parse(JSON.stringify(value));
    } catch (_e) {
        return value;
    }
}

function _bounded(value, fallback, low, high) {
    var n = Number(value);
    return Number.isFinite(n) ? Math.max(low, Math.min(high, n)) : fallback;
}

function _edgeMap(source, fallback, coerce) {
    var out = {};
    for (var i = 0; i < EDGES.length; ++i) {
        var edge = EDGES[i];
        var raw = source && typeof source === "object" ? source[edge] : undefined;
        out[edge] = coerce ? coerce(raw, fallback) : (raw !== undefined ? raw : fallback);
    }
    return out;
}

function _normalizeEdgeSizes(map) {
    return _edgeMap(map, 1, function(v, fb) { return _bounded(v, fb, 0.6, 1.8); });
}

function _normalizeEdgeThicknesses(map) {
    return _edgeMap(map, -1, function(v, fb) {
        var n = Number(v);
        if (!Number.isFinite(n) || n < 0) return fb;
        return Math.max(0, Math.min(40, Math.round(n)));
    });
}

function _normalizeEdgeBools(map, fallback) {
    return _edgeMap(map, fallback, function(v, fb) {
        return typeof v === "boolean" ? v : fb;
    });
}

function _normalizeEdgeRadii(map) {
    return _edgeMap(map, -1, function(v, fb) {
        var n = Number(v);
        if (!Number.isFinite(n) || n < 0) return fb;
        return Math.max(0, Math.min(64, Math.round(n)));
    });
}

function _normalizeExpansion(map) {
    return _edgeMap(map, "edge", function(v) {
        return v === "local" ? "local" : "edge";
    });
}

function _normalizePositions(list) {
    var items = _toArray(list);
    if (!items.length) return [];
    var out = [];
    for (var i = 0; i < items.length; ++i) {
        var item = items[i];
        if (!item || typeof item !== "object" || Array.isArray(item)) continue;
        var kind = String(item.kind || "").trim();
        if (!kind) continue;
        var entry = { kind: kind, outputName: String(item.outputName || "") };
        if (EDGES.indexOf(item.edge) >= 0) entry.edge = item.edge;
        if (["source", "start", "center", "end", "custom"].indexOf(item.alignment) >= 0)
            entry.alignment = item.alignment;
        if (Number.isFinite(Number(item.position)))
            entry.position = _bounded(item.position, 0.5, 0, 1);
        if (item.joinCorner === true) entry.joinCorner = true;
        out.push(entry);
    }
    return out;
}

function _normalizeCompanion(raw) {
    var edge = raw && EDGES.indexOf(raw.edge) >= 0 ? raw.edge : "bottom";
    var along = _bounded(raw && raw.along, 0.72, 0.08, 0.92);
    return { edge: edge, along: Math.round(along * 1000) / 1000 };
}

function _defaultModulesSnapshot() {
    return {
        placements: [],
        gap: 8,
        size: 1,
        edgeSizes: { top: 1, right: 1, bottom: 1, left: 1 },
        edgeThicknesses: { top: -1, right: -1, bottom: -1, left: -1 },
        edgeWidthAffectsModules: { top: true, right: true, bottom: true, left: true },
        edgeJoinModules: { top: false, right: false, bottom: false, left: false },
        edgeModuleRadii: { top: -1, right: -1, bottom: -1, left: -1 },
        edgeRoundZeroCorners: { top: false, right: false, bottom: false, left: false },
        singleModuleExpansion: { top: "edge", right: "edge", bottom: "edge", left: "edge" }
    };
}

var UTIL_BUTTON_ORDER = [
    "screenSnip", "screenRecord", "colorPicker", "keyboard",
    "keyboardLayout", "mic", "screenCast", "darkMode", "performance", "utilities"
];

var UTIL_BUTTON_BOOL_KEYS = [
    "showScreenSnip", "showScreenRecord", "showColorPicker", "showKeyboardToggle",
    "showKeyboardLayoutSwitch", "showMicToggle", "showScreenCast",
    "showDarkModeToggle", "showPerformanceProfileToggle", "showUtilitiesLauncher"
];

var DEFAULT_MODULE_SETTINGS = {
    activeWindow: { width: 220 },
    media: { width: 180 },
    cava: { width: 120, barSpacing: 2 },
    workspaces: {
        scrollBehavior: "workspace",
        style: "default",
        alwaysShowNumbers: false,
        showAppIcons: true,
        monochromeIcons: true,
        dynamicCount: true
    },
    tray: { monochromeIcons: true, filterPassive: true },
    resources: {
        showMemoryIndicator: true,
        showCpuIndicator: true,
        showGpuIndicator: true
    },
    utilButtons: {
        order: UTIL_BUTTON_ORDER.slice(),
        showScreenSnip: true,
        showScreenRecord: true,
        showColorPicker: false,
        showKeyboardToggle: true,
        showKeyboardLayoutSwitch: false,
        showMicToggle: false,
        showScreenCast: false,
        showDarkModeToggle: true,
        showPerformanceProfileToggle: false,
        showUtilitiesLauncher: true
    },
    dock: {
        height: 60,
        iconSize: 35,
        showDashboardButton: true,
        showRunningApps: true,
        monochromeIcons: true,
        separatePinnedFromRunning: true,
        notificationBadge: true,
        smartIndicator: true,
        showAllWindowDots: true,
        maxIndicatorDots: 5,
        showOnDesktop: true,
        pinnedApps: [],
        hiddenPinnedApps: []
    }
};

function _boolOr(value, fallback) {
    return typeof value === "boolean" ? value : fallback;
}

function normalizeModuleSettings(raw) {
    if (!raw || typeof raw !== "object" || Array.isArray(raw))
        return null;
    var rawAw = raw.activeWindow && typeof raw.activeWindow === "object" ? raw.activeWindow : {};
    var rawMedia = raw.media && typeof raw.media === "object" ? raw.media : {};
    var rawCava = raw.cava && typeof raw.cava === "object" ? raw.cava : {};
    var rawWs = raw.workspaces && typeof raw.workspaces === "object" ? raw.workspaces : {};
    var rawTray = raw.tray && typeof raw.tray === "object" ? raw.tray : {};
    var rawRes = raw.resources && typeof raw.resources === "object" ? raw.resources : {};
    var rawUtil = raw.utilButtons && typeof raw.utilButtons === "object" ? raw.utilButtons : {};

    var rawOrder = _toArray(rawUtil.order);
    var seenUtil = {};
    var order = [];
    for (var i = 0; i < rawOrder.length; ++i) {
        var uid = String(rawOrder[i] || "");
        if (UTIL_BUTTON_ORDER.indexOf(uid) >= 0 && !seenUtil[uid]) {
            seenUtil[uid] = true;
            order.push(uid);
        }
    }
    for (var j = 0; j < UTIL_BUTTON_ORDER.length; ++j) {
        var defId = UTIL_BUTTON_ORDER[j];
        if (!seenUtil[defId]) {
            seenUtil[defId] = true;
            order.push(defId);
        }
    }

    var utilOut = { order: order };
    for (var k = 0; k < UTIL_BUTTON_BOOL_KEYS.length; ++k) {
        var bKey = UTIL_BUTTON_BOOL_KEYS[k];
        utilOut[bKey] = _boolOr(rawUtil[bKey], DEFAULT_MODULE_SETTINGS.utilButtons[bKey]);
    }

    return {
        activeWindow: {
            width: Math.round(_bounded(rawAw.width, DEFAULT_MODULE_SETTINGS.activeWindow.width, 120, 420))
        },
        media: {
            width: Math.round(_bounded(rawMedia.width, DEFAULT_MODULE_SETTINGS.media.width, 120, 320))
        },
        cava: {
            width: Math.round(_bounded(rawCava.width, DEFAULT_MODULE_SETTINGS.cava.width, 48, 480)),
            barSpacing: Math.round(_bounded(rawCava.barSpacing, DEFAULT_MODULE_SETTINGS.cava.barSpacing, 1, 6))
        },
        workspaces: {
            scrollBehavior: rawWs.scrollBehavior === "column" ? "column" : "workspace",
            style: rawWs.style === "pacman" ? "pacman" : "default",
            alwaysShowNumbers: _boolOr(rawWs.alwaysShowNumbers, DEFAULT_MODULE_SETTINGS.workspaces.alwaysShowNumbers),
            showAppIcons: _boolOr(rawWs.showAppIcons, DEFAULT_MODULE_SETTINGS.workspaces.showAppIcons),
            monochromeIcons: _boolOr(rawWs.monochromeIcons, DEFAULT_MODULE_SETTINGS.workspaces.monochromeIcons),
            dynamicCount: _boolOr(rawWs.dynamicCount, DEFAULT_MODULE_SETTINGS.workspaces.dynamicCount)
        },
        tray: {
            monochromeIcons: _boolOr(rawTray.monochromeIcons, DEFAULT_MODULE_SETTINGS.tray.monochromeIcons),
            filterPassive: _boolOr(rawTray.filterPassive, DEFAULT_MODULE_SETTINGS.tray.filterPassive)
        },
        resources: {
            showMemoryIndicator: _boolOr(rawRes.showMemoryIndicator, DEFAULT_MODULE_SETTINGS.resources.showMemoryIndicator),
            showCpuIndicator: _boolOr(rawRes.showCpuIndicator, DEFAULT_MODULE_SETTINGS.resources.showCpuIndicator),
            showGpuIndicator: _boolOr(rawRes.showGpuIndicator, DEFAULT_MODULE_SETTINGS.resources.showGpuIndicator)
        },
        utilButtons: utilOut
    };
}

function captureModuleSettings(configOptions) {
    var bar = (configOptions && configOptions.bar) || {};
    return normalizeModuleSettings({
        activeWindow: bar.activeWindow,
        media: bar.media,
        cava: bar.cava,
        workspaces: bar.workspaces,
        tray: bar.tray,
        resources: bar.resources,
        utilButtons: bar.utilButtons
    });
}

function cloneModuleSettings(ms) {
    return normalizeModuleSettings(ms) || normalizeModuleSettings(DEFAULT_MODULE_SETTINGS);
}

function defaultModuleSection(kind) {
    if (!kind || typeof kind !== "string")
        return null;
    if (!Object.prototype.hasOwnProperty.call(DEFAULT_MODULE_SETTINGS, kind))
        return null;
    return _clone(DEFAULT_MODULE_SETTINGS[kind]);
}

function moduleSettingsConfigWrites(raw) {
    var ms = normalizeModuleSettings(raw);
    if (!ms)
        return {};
    var writes = {
        "bar.activeWindow.width": ms.activeWindow.width,
        "bar.media.width": ms.media.width,
        "bar.cava.width": ms.cava.width,
        "bar.cava.barSpacing": ms.cava.barSpacing,
        "bar.workspaces.scrollBehavior": ms.workspaces.scrollBehavior,
        "bar.workspaces.style": ms.workspaces.style,
        "bar.workspaces.alwaysShowNumbers": ms.workspaces.alwaysShowNumbers,
        "bar.workspaces.showAppIcons": ms.workspaces.showAppIcons,
        "bar.workspaces.monochromeIcons": ms.workspaces.monochromeIcons,
        "bar.workspaces.dynamicCount": ms.workspaces.dynamicCount,
        "bar.tray.monochromeIcons": ms.tray.monochromeIcons,
        "bar.tray.filterPassive": ms.tray.filterPassive,
        "bar.resources.showMemoryIndicator": ms.resources.showMemoryIndicator,
        "bar.resources.showCpuIndicator": ms.resources.showCpuIndicator,
        "bar.resources.showGpuIndicator": ms.resources.showGpuIndicator,
        "bar.utilButtons.order": ms.utilButtons.order.slice()
    };
    for (var k = 0; k < UTIL_BUTTON_BOOL_KEYS.length; ++k) {
        var bKey = UTIL_BUTTON_BOOL_KEYS[k];
        writes["bar.utilButtons." + bKey] = ms.utilButtons[bKey];
    }
    return writes;
}

var BUILTIN_DESKTOP_WIDGET_KEYS = [
    "clock", "weather", "mediaControls", "visualizer", "systemMonitor",
    "battery", "notes", "calendarUpcoming", "uptime", "newsTicker",
    "japaneseTypography", "worldClock", "userCard", "github",
    "customImage", "imageConverter"
];

function _defaultPaletteSpec() {
    return {
        primary: "primary",
        secondary: "secondary",
        tertiary: "tertiary",
        signal: "signal",
        surface: "surface"
    };
}

function _defaultWidgetEntry(key) {
    var base = {
        enable: false,
        locked: false,
        behindSubject: false,
        placementStrategy: "free",
        widgetScale: 100,
        widgetOpacity: 100,
        dim: 0,
        colorMode: "auto",
        palette: _defaultPaletteSpec()
    };
    var cardSurface = {
        showBackground: true,
        useBlur: false,
        showBorder: true,
        backgroundOpacity: 0.76,
        borderWidth: 1,
        borderOpacity: 0.2,
        cornerRadius: -1
    };
    var bareSurface = {
        showBackground: false,
        useBlur: false,
        showBorder: false,
        backgroundOpacity: 0,
        borderWidth: 0,
        borderOpacity: 0.14,
        cornerRadius: -1
    };
    switch (key) {
    case "clock":
        return Object.assign(base, bareSurface, { x: 100, y: 100, dim: 70, style: "digital", timeScale: 100 });
    case "weather":
        return Object.assign(base, cardSurface, { x: 100, y: 200, style: "pill", shape: "pill", size: 200 });
    case "mediaControls":
        return Object.assign(base, { x: 240, y: 240, playerPreset: "full", visualizerType: "wave", visualizerPosition: "bottom" });
    case "visualizer":
        return Object.assign(base, cardSurface, { x: 100, y: 100, vizType: "bars", waveMode: "fill", waveOpacity: -1, contentWidth: 304, contentHeight: 104 });
    case "systemMonitor":
        return Object.assign(base, cardSurface, { x: 50, y: 400, displayMode: "bars", contentWidth: 320, contentHeight: 120 });
    case "battery":
        return Object.assign(base, cardSurface, { x: 50, y: 50, displayMode: "ring" });
    case "notes":
        return Object.assign(base, cardSurface, { x: 80, y: 80, backgroundOpacity: 0.74, borderOpacity: 0.16, contentWidth: 240, contentHeight: 160 });
    case "calendarUpcoming":
        return Object.assign(base, cardSurface, { x: 80, y: 80, backgroundOpacity: 0.74, borderOpacity: 0.16, contentWidth: 280, contentHeight: 220 });
    case "uptime":
        return Object.assign(base, cardSurface, { x: 80, y: 80, contentWidth: 250, contentHeight: 96 });
    case "newsTicker":
        return Object.assign(base, cardSurface, { x: 100, y: 260, contentWidth: 320, contentHeight: 92 });
    case "japaneseTypography":
        return Object.assign(base, bareSurface, { x: 56, y: 120, dim: 10, contentWidth: 330, contentHeight: 600 });
    case "worldClock":
        return Object.assign(base, cardSurface, { x: 100, y: 160, contentWidth: 340 });
    case "userCard":
        return Object.assign(base, cardSurface, { x: 80, y: 420, contentWidth: 320, contentHeight: 160 });
    case "github":
        return Object.assign(base, cardSurface, { x: 120, y: 340, backgroundOpacity: 0.78, borderOpacity: 0.18, contentWidth: 360, contentHeight: 196 });
    case "customImage":
        return { enable: false, locked: false, behindSubject: false, placementStrategy: "free", x: 120, y: 320, widgetScale: 100, widgetOpacity: 100, dim: 0, shape: "Square", size: 220 };
    case "imageConverter":
        return Object.assign(base, cardSurface, { x: 120, y: 120 });
    default:
        return base;
    }
}

function _deepMergeDefaults(defaults, override) {
    var out = _clonePlain(defaults) || {};
    if (!override || typeof override !== "object" || Array.isArray(override))
        return out;
    var keys = Object.keys(override);
    for (var i = 0; i < keys.length; ++i) {
        var k = keys[i];
        var v = override[k];
        if (v !== null && typeof v === "object" && !Array.isArray(v)
                && out[k] !== null && typeof out[k] === "object" && !Array.isArray(out[k])) {
            out[k] = _deepMergeDefaults(out[k], v);
        } else {
            out[k] = _clonePlain(v);
        }
    }
    return out;
}

var GLOBAL_DESKTOP_WIDGET_PREF_KEYS = {
    powerSaving: true,
    editGrid: true,
    surfaceSchemaVersion: true,
    custom: true
};

function _clonePlain(val) {
    if (val === null || val === undefined)
        return val;
    var t = typeof val;
    if (t === "boolean" || t === "number" || t === "string")
        return val;
    if (t !== "object")
        return undefined;
    if (Array.isArray(val) || (typeof val.length === "number" && val.objectName === undefined)) {
        var arr = [];
        for (var i = 0; i < val.length; ++i) {
            var item = _clonePlain(val[i]);
            if (item !== undefined)
                arr.push(item);
        }
        return arr;
    }
    var out = {};
    var keys = Object.keys(val);
    for (var ki = 0; ki < keys.length; ++ki) {
        var k = keys[ki];
        if (k === "objectName" || (k.length > 7 && k.slice(-7) === "Changed"))
            continue;
        var prop = val[k];
        if (typeof prop === "function")
            continue;
        var cloned = _clonePlain(prop);
        if (cloned !== undefined)
            out[k] = cloned;
    }
    return out;
}

function normalizeDesktopWidgets(raw) {
    if (!raw || typeof raw !== "object" || Array.isArray(raw))
        return null;
    var rawWidgets = (raw.widgets && typeof raw.widgets === "object" && !Array.isArray(raw.widgets))
        ? _clonePlain(raw.widgets)
        : null;
    if (!rawWidgets)
        return null;
    var cleanedWidgets = {};
    var wKeys = Object.keys(rawWidgets);
    for (var i = 0; i < wKeys.length; ++i) {
        var wk = wKeys[i];
        if (GLOBAL_DESKTOP_WIDGET_PREF_KEYS[wk])
            continue;
        cleanedWidgets[wk] = rawWidgets[wk];
    }
    if (!Array.isArray(cleanedWidgets.outputOverrides))
        cleanedWidgets.outputOverrides = [];
    if (!Array.isArray(cleanedWidgets.layerOrder))
        cleanedWidgets.layerOrder = [];
    if (!Array.isArray(cleanedWidgets.screenList))
        cleanedWidgets.screenList = [];

    var rawCustom = (raw.custom && typeof raw.custom === "object" && !Array.isArray(raw.custom))
        ? _clonePlain(raw.custom)
        : {};
    return {
        widgets: cleanedWidgets,
        custom: rawCustom
    };
}

function captureDesktopWidgets(configOptions, customWidgetData) {
    var rawWidgets = configOptions && configOptions.background && configOptions.background.widgets
        ? configOptions.background.widgets
        : {};
    return normalizeDesktopWidgets({
        widgets: rawWidgets,
        custom: customWidgetData && typeof customWidgetData === "object" ? customWidgetData : {}
    });
}

function emptyDesktopWidgetsBaseline(currentCustomData) {
    var widgets = {
        style: "panel",
        dynamicOpacity: 0,
        adaptColorsToWallpaperPosition: false,
        outputOverrides: [],
        layerOrder: [],
        screenList: []
    };
    for (var i = 0; i < BUILTIN_DESKTOP_WIDGET_KEYS.length; ++i) {
        var bk = BUILTIN_DESKTOP_WIDGET_KEYS[i];
        widgets[bk] = _defaultWidgetEntry(bk);
    }
    var custom = {};
    var curCustom = (currentCustomData && typeof currentCustomData === "object")
        ? _clonePlain(currentCustomData)
        : {};
    var cKeys = Object.keys(curCustom);
    for (var ci = 0; ci < cKeys.length; ++ci) {
        var cid = cKeys[ci];
        if (curCustom[cid] && typeof curCustom[cid] === "object") {
            var copy = _clonePlain(curCustom[cid]);
            copy.enable = false;
            copy.locked = false;
            copy.behindSubject = false;
            copy.placementStrategy = "free";
            custom[cid] = copy;
        }
    }
    return normalizeDesktopWidgets({ widgets: widgets, custom: custom });
}

function desktopWidgetsConfigWrites(rawSnapshot, currentCustomData) {
    var snap = normalizeDesktopWidgets(rawSnapshot);
    if (!snap)
        return {};
    var mergedWidgets = _clonePlain(snap.widgets) || {};
    if (mergedWidgets.style === undefined)
        mergedWidgets.style = "panel";
    if (mergedWidgets.dynamicOpacity === undefined)
        mergedWidgets.dynamicOpacity = 0;
    if (mergedWidgets.adaptColorsToWallpaperPosition === undefined)
        mergedWidgets.adaptColorsToWallpaperPosition = false;
    for (var i = 0; i < BUILTIN_DESKTOP_WIDGET_KEYS.length; ++i) {
        var bk = BUILTIN_DESKTOP_WIDGET_KEYS[i];
        var defaults = _defaultWidgetEntry(bk);
        if (!mergedWidgets[bk] || typeof mergedWidgets[bk] !== "object") {
            mergedWidgets[bk] = defaults;
        } else {
            mergedWidgets[bk] = _deepMergeDefaults(defaults, mergedWidgets[bk]);
        }
    }
    var mergedCustom = _clonePlain(snap.custom) || {};
    var curCustom = (currentCustomData && typeof currentCustomData === "object")
        ? _clonePlain(currentCustomData)
        : {};
    var curKeys = Object.keys(curCustom);
    for (var ci = 0; ci < curKeys.length; ++ci) {
        var cid = curKeys[ci];
        if (!Object.prototype.hasOwnProperty.call(mergedCustom, cid)) {
            if (curCustom[cid] && typeof curCustom[cid] === "object") {
                var offCopy = _clonePlain(curCustom[cid]);
                offCopy.enable = false;
                mergedCustom[cid] = offCopy;
            }
        }
    }
    return {
        "background.widgets": mergedWidgets,
        "background.widgets.custom": mergedCustom
    };
}

function _layoutSignatureForMatch(placements, companionEdge, placementHelper) {
    var list = (placementHelper && typeof placementHelper.normalize === "function")
        ? placementHelper.normalize(_toArray(placements), "top")
        : _toArray(placements);
    var enabled = [];
    for (var i = 0; i < list.length; ++i) {
        var p = list[i];
        if (!p || p.enabled === false)
            continue;
        enabled.push([
            String(p.kind || ""),
            String(p.edge || ""),
            p.detached === true ? 1 : 0,
            p.cornerWrap === true ? 1 : 0,
            Math.round((Number(p.position) || 0) * 100)
        ].join(":"));
    }
    enabled.sort();
    return String(companionEdge || "bottom") + "|" + enabled.join(",");
}

function matchPresetId(draftPlacements, companionEdge, presets, placementHelper) {
    var list = _toArray(presets);
    if (list.length === 0)
        return "";
    var targetSig = _layoutSignatureForMatch(draftPlacements, companionEdge, placementHelper);
    // Prefer user presets over built-ins if both happen to match identically
    var builtInMatch = "";
    for (var i = 0; i < list.length; ++i) {
        var preset = list[i];
        if (!preset || typeof preset !== "object" || !preset.id)
            continue;
        var sig = _layoutSignatureForMatch(
            preset.modules ? preset.modules.placements : [],
            preset.companion ? preset.companion.edge : "bottom",
            placementHelper
        );
        if (sig === targetSig) {
            if (!preset.builtIn)
                return String(preset.id);
            if (!builtInMatch)
                builtInMatch = String(preset.id);
        }
    }
    return builtInMatch;
}

function countEnabledDesktopWidgets(rawSnapshot) {
    var snap = normalizeDesktopWidgets(rawSnapshot);
    if (!snap)
        return 0;
    var count = 0;
    var enabledMap = {};
    for (var i = 0; i < BUILTIN_DESKTOP_WIDGET_KEYS.length; ++i) {
        var bk = BUILTIN_DESKTOP_WIDGET_KEYS[i];
        var entry = snap.widgets[bk];
        if (entry && typeof entry === "object" && entry.enable === true) {
            enabledMap[bk] = true;
            count++;
        }
    }
    var customKeys = Object.keys(snap.custom || {});
    for (var ci = 0; ci < customKeys.length; ++ci) {
        var cid = customKeys[ci];
        var cEntry = snap.custom[cid];
        if (cEntry && typeof cEntry === "object" && cEntry.enable === true) {
            enabledMap["custom." + cid] = true;
            count++;
        }
    }
    var overrides = Array.isArray(snap.widgets.outputOverrides) ? snap.widgets.outputOverrides : [];
    for (var oi = 0; oi < overrides.length; ++oi) {
        var ov = overrides[oi];
        if (!ov || typeof ov !== "object" || !ov.widgets || typeof ov.widgets !== "object")
            continue;
        var ovKeys = Object.keys(ov.widgets);
        for (var oki = 0; oki < ovKeys.length; ++oki) {
            var wk = ovKeys[oki];
            var ovEntry = ov.widgets[wk];
            if (ovEntry && typeof ovEntry === "object" && ovEntry.enable === true && !enabledMap[wk]) {
                enabledMap[wk] = true;
                count++;
            }
        }
    }
    return count;
}

function normalizePresetDesktopWidgetsMap(rawList) {
    var items = _toArray(rawList);
    var seen = {};
    var out = [];
    for (var i = 0; i < items.length; ++i) {
        var item = items[i];
        if (!item || typeof item !== "object" || Array.isArray(item))
            continue;
        var id = String(item.id || "").trim();
        if (!id || seen[id])
            continue;
        var dw = normalizeDesktopWidgets(item.desktopWidgets);
        if (!dw)
            continue;
        seen[id] = true;
        out.push({ id: id, desktopWidgets: dw });
    }
    return out.slice(-64);
}

function getPresetDesktopWidgets(rawList, presetId) {
    var id = String(presetId || "").trim();
    if (!id)
        return null;
    var items = normalizePresetDesktopWidgetsMap(rawList);
    for (var i = 0; i < items.length; ++i) {
        if (items[i].id === id)
            return items[i].desktopWidgets;
    }
    return null;
}

function upsertPresetDesktopWidgets(rawList, presetId, snapshot) {
    var id = String(presetId || "").trim();
    var items = normalizePresetDesktopWidgetsMap(rawList);
    if (!id)
        return items;
    var dw = normalizeDesktopWidgets(snapshot);
    if (!dw)
        return items;
    var idx = items.findIndex(function(entry) { return entry.id === id; });
    if (idx >= 0)
        items[idx] = { id: id, desktopWidgets: dw };
    else
        items.push({ id: id, desktopWidgets: dw });
    return items.slice(-64);
}

function removePresetDesktopWidgets(rawList, presetId) {
    var id = String(presetId || "").trim();
    var items = normalizePresetDesktopWidgetsMap(rawList);
    if (!id)
        return items;
    return items.filter(function(entry) { return entry.id !== id; });
}

function normalizePreset(raw, placementHelper, isBuiltIn) {
    if (!raw || typeof raw !== "object" || Array.isArray(raw))
        return null;
    var id = String(raw.id || "").trim();
    var name = String(raw.name || "").trim();
    if (!id || !name) return null;
    var rawModules = raw.modules && typeof raw.modules === "object" ? raw.modules : {};
    var rawPlacements = _toArray(rawModules.placements);
    var placements = (placementHelper && typeof placementHelper.normalize === "function")
        ? placementHelper.normalize(rawPlacements, "top")
        : _clone(rawPlacements);
    var out = {
        id: id,
        name: name.slice(0, 48),
        description: String(raw.description || "").trim().slice(0, 120),
        icon: String(raw.icon || "bookmark"),
        builtIn: isBuiltIn === true,
        locked: isBuiltIn === true && LOCK_BUILT_IN_PRESETS === true,
        createdAt: String(raw.createdAt || ""),
        modules: {
            placements: placements,
            gap: _bounded(rawModules.gap, 8, 0, 32),
            size: _bounded(rawModules.size, 1, 0.6, 1.8),
            edgeSizes: _normalizeEdgeSizes(rawModules.edgeSizes),
            edgeThicknesses: _normalizeEdgeThicknesses(rawModules.edgeThicknesses),
            edgeWidthAffectsModules: _normalizeEdgeBools(rawModules.edgeWidthAffectsModules, true),
            edgeJoinModules: _normalizeEdgeBools(rawModules.edgeJoinModules, false),
            edgeModuleRadii: _normalizeEdgeRadii(rawModules.edgeModuleRadii),
            edgeRoundZeroCorners: _normalizeEdgeBools(rawModules.edgeRoundZeroCorners, false),
            singleModuleExpansion: _normalizeExpansion(rawModules.singleModuleExpansion)
        },
        positions: _normalizePositions(raw.positions),
        companion: _normalizeCompanion(raw.companion)
    };
    var modSettings = normalizeModuleSettings(raw.moduleSettings);
    if (modSettings !== null)
        out.moduleSettings = modSettings;
    var desktopWidgets = normalizeDesktopWidgets(raw.desktopWidgets);
    if (desktopWidgets !== null)
        out.desktopWidgets = desktopWidgets;
    return out;
}

function builtInPresets(placementHelper) {
    var out = [];
    for (var i = 0; i < BUILT_IN_PRESETS.length; ++i) {
        var norm = normalizePreset(_clone(BUILT_IN_PRESETS[i]), placementHelper, true);
        if (norm) out.push(norm);
    }
    return out;
}

function _extractPersistedPresets(rawList, placementHelper) {
    var items = _toArray(rawList);
    var seenCustom = {};
    var customUsers = [];
    var overrides = {};
    var deletedBuiltIns = {};
    for (var i = 0; i < items.length; ++i) {
        var raw = items[i];
        if (!raw || typeof raw !== "object" || Array.isArray(raw))
            continue;
        var rawId = String(raw.id || "").trim();
        if (!rawId)
            continue;
        if (isBuiltInId(rawId)) {
            if (LOCK_BUILT_IN_PRESETS === true)
                continue;
            if (raw.deleted === true) {
                deletedBuiltIns[rawId] = true;
                delete overrides[rawId];
                continue;
            }
            var tpl = builtInTemplateById(rawId);
            var ov = normalizePreset(raw, placementHelper, true);
            if (!ov)
                continue;
            if (tpl && (!raw.icon || String(raw.icon) === "bookmark") && tpl.icon)
                ov.icon = String(tpl.icon);
            delete deletedBuiltIns[rawId];
            overrides[rawId] = ov;
            continue;
        }
        var norm = normalizePreset(raw, placementHelper, false);
        if (!norm || seenCustom[norm.id])
            continue;
        var legacyName = LEGACY_SHIPPED_PRESET_IDS[norm.id];
        if (legacyName && norm.name.toLowerCase() === legacyName)
            continue;
        seenCustom[norm.id] = true;
        customUsers.push(norm);
    }
    return {
        customUsers: customUsers.slice(0, 32),
        overrides: overrides,
        deletedBuiltIns: deletedBuiltIns
    };
}

function _serializePersistedPresets(state) {
    var out = state.customUsers.slice(-32);
    if (LOCK_BUILT_IN_PRESETS === true)
        return out;
    var ovKeys = Object.keys(state.overrides);
    for (var i = 0; i < ovKeys.length; ++i) {
        if (!state.deletedBuiltIns[ovKeys[i]])
            out.push(state.overrides[ovKeys[i]]);
    }
    var delKeys = Object.keys(state.deletedBuiltIns);
    for (var j = 0; j < delKeys.length; ++j) {
        if (state.deletedBuiltIns[delKeys[j]])
            out.push({ id: delKeys[j], deleted: true });
    }
    return out;
}

function normalizeUserPresets(rawList, placementHelper) {
    return _extractPersistedPresets(rawList, placementHelper).customUsers;
}

function normalizePresetOrder(rawOrder) {
    var items = _toArray(rawOrder);
    var seen = {};
    var out = [];
    for (var i = 0; i < items.length; ++i) {
        var id = String(items[i] || "").trim();
        if (!id || seen[id])
            continue;
        seen[id] = true;
        out.push(id);
    }
    return out;
}

function _applyPresetOrder(presets, rawOrder) {
    var order = normalizePresetOrder(rawOrder);
    if (order.length === 0 || presets.length <= 1)
        return presets;
    var byId = {};
    for (var i = 0; i < presets.length; ++i) {
        var p = presets[i];
        if (p && p.id)
            byId[p.id] = p;
    }
    var used = {};
    var ordered = [];
    for (var j = 0; j < order.length; ++j) {
        var oid = order[j];
        if (byId[oid] && !used[oid]) {
            used[oid] = true;
            ordered.push(byId[oid]);
        }
    }
    for (var k = 0; k < presets.length; ++k) {
        var pk = presets[k];
        if (pk && pk.id && !used[pk.id]) {
            used[pk.id] = true;
            ordered.push(pk);
        }
    }
    return ordered;
}

function reorderPresetIds(presetsOrIds, presetId, targetIndex) {
    var targetId = String(presetId || "").trim();
    var raw = _toArray(presetsOrIds);
    var ids = [];
    var seen = {};
    for (var i = 0; i < raw.length; ++i) {
        var entry = raw[i];
        var eid = (entry && typeof entry === "object")
            ? String(entry.id || "").trim()
            : String(entry || "").trim();
        if (!eid || seen[eid])
            continue;
        seen[eid] = true;
        ids.push(eid);
    }
    var fromIdx = ids.indexOf(targetId);
    if (fromIdx < 0)
        return ids;
    var parsedTarget = Number(targetIndex);
    var destIdx = Number.isFinite(parsedTarget)
        ? Math.max(0, Math.min(ids.length - 1, Math.round(parsedTarget)))
        : fromIdx;
    if (destIdx === fromIdx)
        return ids;
    ids.splice(fromIdx, 1);
    ids.splice(destIdx, 0, targetId);
    return ids;
}

function removeFromPresetOrder(rawOrder, presetId) {
    var targetId = String(presetId || "").trim();
    var order = normalizePresetOrder(rawOrder);
    if (!targetId)
        return order;
    return order.filter(function(id) { return id !== targetId; });
}

function appendToPresetOrder(rawOrder, presetId, existingPresets) {
    var targetId = String(presetId || "").trim();
    var order = normalizePresetOrder(rawOrder);
    if (order.length === 0 || !targetId)
        return order;
    var merged = [];
    var seen = {};
    for (var i = 0; i < order.length; ++i) {
        var oid = order[i];
        if (!seen[oid]) {
            seen[oid] = true;
            merged.push(oid);
        }
    }
    var list = _toArray(existingPresets);
    for (var j = 0; j < list.length; ++j) {
        var item = list[j];
        var eid = (item && typeof item === "object")
            ? String(item.id || "").trim()
            : String(item || "").trim();
        if (eid && !seen[eid]) {
            seen[eid] = true;
            merged.push(eid);
        }
    }
    if (!seen[targetId])
        merged.push(targetId);
    return merged;
}

function allPresets(rawUserList, placementHelper, rawPresetOrder) {
    var state = _extractPersistedPresets(rawUserList, placementHelper);
    var builtIns = builtInPresets(placementHelper);
    var out = [];
    for (var i = 0; i < builtIns.length; ++i) {
        var bp = builtIns[i];
        if (LOCK_BUILT_IN_PRESETS !== true) {
            if (state.deletedBuiltIns[bp.id])
                continue;
            if (state.overrides[bp.id]) {
                out.push(state.overrides[bp.id]);
                continue;
            }
        }
        out.push(bp);
    }
    var combined = out.concat(state.customUsers);
    return _applyPresetOrder(combined, rawPresetOrder);
}

function nextDefaultName(rawUserList, prefix, placementHelper) {
    var presets = allPresets(rawUserList, placementHelper);
    var base = String(prefix || "Preset").trim() || "Preset";
    var taken = {};
    for (var i = 0; i < presets.length; ++i)
        taken[presets[i].name.toLowerCase()] = true;
    var n = 1;
    while (taken[(base + " " + n).toLowerCase()]) n++;
    return base + " " + n;
}

function capturePreset(name, draftState, placementHelper, existingId) {
    var cleanName = String(name || "").trim().slice(0, 48);
    if (!cleanName) cleanName = "Custom Layout";
    var id = existingId
        ? String(existingId)
        : ("user-" + Date.now().toString(36) + "-" + Math.random().toString(36).slice(2, 6));
    var state = draftState || {};
    var isBuiltIn = isBuiltInId(id);
    var tpl = isBuiltIn ? builtInTemplateById(id) : null;
    var resolvedIcon = String(state.icon || "").trim()
        || (tpl && tpl.icon ? String(tpl.icon) : "")
        || "bookmark";
    var payload = {
        id: id,
        name: cleanName,
        description: "Saved layout preset",
        icon: resolvedIcon,
        builtIn: isBuiltIn,
        createdAt: new Date().toISOString(),
        modules: {
            placements: _clone(_toArray(state.draft)),
            gap: state.gap,
            size: state.moduleScale,
            edgeSizes: state.edgeSizes,
            edgeThicknesses: state.edgeThicknesses,
            edgeWidthAffectsModules: state.edgeWidthAffectsModules,
            edgeJoinModules: state.edgeJoinModules,
            edgeModuleRadii: state.edgeModuleRadii,
            edgeRoundZeroCorners: state.edgeRoundZeroCorners,
            singleModuleExpansion: state.singleModuleExpansion
        },
        positions: _clone(_toArray(state.draftPositions)),
        companion: {
            edge: state.companionDraftEdge,
            along: state.companionDraftAlong
        }
    };
    if (state.moduleSettings && typeof state.moduleSettings === "object" && !Array.isArray(state.moduleSettings))
        payload.moduleSettings = _clone(state.moduleSettings);
    var dw = normalizeDesktopWidgets(state.desktopWidgets);
    if (dw !== null)
        payload.desktopWidgets = dw;
    return normalizePreset(payload, placementHelper, isBuiltIn);
}

function upsertUserPreset(rawUserList, preset, placementHelper) {
    var state = _extractPersistedPresets(rawUserList, placementHelper);
    if (!preset || typeof preset !== "object" || Array.isArray(preset))
        return _serializePersistedPresets(state);
    var rawId = String(preset.id || "").trim();
    if (LOCK_BUILT_IN_PRESETS === true) {
        var normLocked = normalizePreset(preset, placementHelper, false);
        if (!normLocked || isBuiltInId(normLocked.id)) return state.customUsers;
        var lowerLocked = normLocked.name.toLowerCase();
        var idxLocked = state.customUsers.findIndex(function(p) {
            return p.id === normLocked.id || p.name.toLowerCase() === lowerLocked;
        });
        if (idxLocked < 0 && isBuiltInName(normLocked.name)) {
            normLocked.name = nextDefaultName(state.customUsers, normLocked.name, placementHelper);
            if (!normLocked.id || isBuiltInId(normLocked.id))
                normLocked.id = "user-" + Date.now().toString(36) + "-" + Math.random().toString(36).slice(2, 6);
        }
        if (idxLocked >= 0) {
            normLocked.id = state.customUsers[idxLocked].id;
            state.customUsers[idxLocked] = normLocked;
        } else {
            state.customUsers.push(normLocked);
        }
        return state.customUsers.slice(-32);
    }
    var matchedBuiltInId = isBuiltInId(rawId) ? rawId : "";
    var rawNameLower = String(preset.name || "").trim().toLowerCase();
    var customIdx = state.customUsers.findIndex(function(p) {
        return (rawId && p.id === rawId) || (rawNameLower && p.name.toLowerCase() === rawNameLower);
    });
    if (!matchedBuiltInId && customIdx < 0 && rawNameLower) {
        var ovKeys = Object.keys(state.overrides);
        for (var oi = 0; oi < ovKeys.length; ++oi) {
            var ovId = ovKeys[oi];
            if (!state.deletedBuiltIns[ovId] && state.overrides[ovId]
                    && String(state.overrides[ovId].name || "").trim().toLowerCase() === rawNameLower) {
                matchedBuiltInId = ovId;
                break;
            }
        }
    }
    if (!matchedBuiltInId && customIdx < 0 && rawNameLower) {
        var candBuiltIn = builtInIdByName(rawNameLower);
        if (candBuiltIn && (!state.overrides[candBuiltIn] || state.overrides[candBuiltIn].name.toLowerCase() === rawNameLower))
            matchedBuiltInId = candBuiltIn;
    }
    if (matchedBuiltInId) {
        var tpl = builtInTemplateById(matchedBuiltInId);
        var normOv = normalizePreset(preset, placementHelper, true);
        if (!normOv) return _serializePersistedPresets(state);
        normOv.id = matchedBuiltInId;
        if (tpl && (!preset.icon || String(preset.icon) === "bookmark") && tpl.icon)
            normOv.icon = String(tpl.icon);
        delete state.deletedBuiltIns[matchedBuiltInId];
        state.overrides[matchedBuiltInId] = normOv;
        return _serializePersistedPresets(state);
    }
    var norm = normalizePreset(preset, placementHelper, false);
    if (!norm) return _serializePersistedPresets(state);
    if (customIdx >= 0) {
        norm.id = state.customUsers[customIdx].id;
        state.customUsers[customIdx] = norm;
    } else {
        state.customUsers.push(norm);
    }
    return _serializePersistedPresets(state);
}

function removeUserPreset(rawUserList, id, placementHelper) {
    var state = _extractPersistedPresets(rawUserList, placementHelper);
    var targetId = String(id || "").trim();
    if (!targetId)
        return _serializePersistedPresets(state);
    if (isBuiltInId(targetId)) {
        if (LOCK_BUILT_IN_PRESETS === true)
            return state.customUsers;
        delete state.overrides[targetId];
        state.deletedBuiltIns[targetId] = true;
        return _serializePersistedPresets(state);
    }
    state.customUsers = state.customUsers.filter(function(p) {
        return p.id !== targetId;
    });
    return _serializePersistedPresets(state);
}

function updateStoredPresetDesktopWidgets(rawUserList, presetId, desktopWidgetsSnapshot, placementHelper) {
    var targetId = String(presetId || "").trim();
    if (!targetId || isBuiltInLocked(targetId))
        return null;
    var dw = normalizeDesktopWidgets(desktopWidgetsSnapshot);
    if (!dw)
        return null;
    var state = _extractPersistedPresets(rawUserList, placementHelper);
    if (isBuiltInId(targetId)) {
        if (!state.overrides[targetId])
            return null;
        state.overrides[targetId] = Object.assign({}, state.overrides[targetId], { desktopWidgets: dw });
        return _serializePersistedPresets(state);
    }
    var idx = state.customUsers.findIndex(function(p) { return p.id === targetId; });
    if (idx < 0)
        return null;
    state.customUsers[idx] = Object.assign({}, state.customUsers[idx], { desktopWidgets: dw });
    return _serializePersistedPresets(state);
}

function renameUserPreset(rawUserList, id, newName, placementHelper) {
    var targetId = String(id || "").trim();
    var cleanName = String(newName || "").trim().slice(0, 48);
    if (!targetId || !cleanName)
        return { ok: false, reason: "empty", presets: null, name: "" };
    if (isBuiltInLocked(targetId))
        return { ok: false, reason: "locked", presets: null, name: "" };
    var currentAll = allPresets(rawUserList, placementHelper);
    var target = null;
    var cleanLower = cleanName.toLowerCase();
    for (var i = 0; i < currentAll.length; ++i) {
        var entry = currentAll[i];
        if (!entry) continue;
        if (entry.id === targetId) {
            target = entry;
        } else if (String(entry.name || "").trim().toLowerCase() === cleanLower) {
            return { ok: false, reason: "duplicate", presets: null, name: "" };
        }
    }
    if (!target)
        return { ok: false, reason: "missing", presets: null, name: "" };
    var state = _extractPersistedPresets(rawUserList, placementHelper);
    if (isBuiltInId(targetId)) {
        if (state.deletedBuiltIns[targetId])
            return { ok: false, reason: "missing", presets: null, name: "" };
        var base = state.overrides[targetId];
        if (!base) {
            var builtIns = builtInPresets(placementHelper);
            for (var bi = 0; bi < builtIns.length; ++bi) {
                if (builtIns[bi].id === targetId) {
                    base = builtIns[bi];
                    break;
                }
            }
        }
        if (!base)
            return { ok: false, reason: "missing", presets: null, name: "" };
        state.overrides[targetId] = Object.assign({}, base, { name: cleanName });
        return { ok: true, reason: "", presets: _serializePersistedPresets(state), name: cleanName };
    }
    var idx = state.customUsers.findIndex(function(p) { return p.id === targetId; });
    if (idx < 0)
        return { ok: false, reason: "missing", presets: null, name: "" };
    state.customUsers[idx] = Object.assign({}, state.customUsers[idx], { name: cleanName });
    return { ok: true, reason: "", presets: _serializePersistedPresets(state), name: cleanName };
}
