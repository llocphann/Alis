# Codebase Structure

## Directory Layout

```text
alis/
├── shell.qml                     # Root entry — loads services and selects panel family
├── ShellIiPanels.qml             # Material ii panel family
├── ShellWafflePanels.qml         # Windows 11 panel family
├── ShellAbyssPanels.qml          # Perimeter Liquid Shell family (primary)
├── GlobalStates.qml              # Runtime UI state
├── FamilyTransitionOverlay.qml   # Animated family switch
├── color-picker-worker.qml       # Disposable circular auto-themed Color Picker worker
├── settings.qml                  # Settings GUI
├── waffleSettings.qml            # Waffle-specific settings GUI
├── welcome.qml                   # First-run wizard
├── killDialog.qml                # Process kill confirmation
├── modules/
│   ├── common/                   # Shared infrastructure
│   │   ├── Appearance.qml        # ii visual tokens
│   │   ├── Config.qml            # Central JsonAdapter config
│   │   ├── perimeter/            # Connected Perimeter core substrate
│   │   └── widgets/              # Reusable widgets + qmldir
│   ├── bar/                      # Classic Bar runtime & 5-style Cava equalizer
│   ├── background/               # Wallpaper + desktop widgets/items
│   ├── cheatsheet/               # Interactive Niri Keybinds editor & Periodic Table of Elements
│   ├── dashboard/                # Dashboard, Weekly Planner, Custom Tabs, optional Local Music, Spaced Repetition & Exercises Tracker
│   ├── regionSelector/           # Region selection (in-desktop auto-hiding compact toolbar + inline capture editor, Recording, OCR)
│   ├── sidebarLeft/              # Intelligence (AI/Companion), Translator, Tools, News
│   ├── sidebarRight/             # Quick Toggles (+ sole Reorder rail), sliders, calendar, notifications
│   ├── settings/                 # Config UI pages
│   ├── dock/                     # App dock
│   ├── overview/                 # Workspace overview + app search/task view
│   ├── wallpaperSelector/        # Wallpaper selector (grid & coverflow with Vim h/j/k/l navigation)
│   ├── abyss/                    # Single perimeter field + embedded native content
│   │   ├── critical/             # Critical Abyss lock/polkit/OSD composition (ShellAbyssCriticalPanels.qml)
│   │   ├── looks/                # Style, deterministic geometry and shader
│   │   ├── bar/                  # Five-zone horizontal/vertical modules
│   │   ├── content/              # Lazy sidebars, dock, popup, clipboard, launcher, polkit, OSD
│   │   └── settings/             # Abyss Style and output selection
│   ├── waffle/                   # Windows 11 family
│   │   ├── bar/                  # Bottom taskbar
│   │   ├── startMenu/            # Start menu with search
│   │   ├── actionCenter/         # Quick settings
│   │   ├── notificationCenter/   # Notification list + calendar
│   │   └── looks/Looks.qml       # Waffle visual tokens
│   └── ...
├── native/                       # Production Rust workspace (alis-native, alis-inputd, alis-theme + crates/alis-dbus, alis-protocol, alis-wayland)
├── services/                     # Runtime singletons (+ MicLevelService, PolkitService, AlisCompanion, AlisIntergration, SpacedRepetition, deferred)
├── scripts/                      # Shell/fish/python helpers and regression validators
├── sdata/                        # Install/update lifecycle and migrations
├── defaults/                     # Shipped default configuration/templates + Widget SDK
├── translations/                 # Canonical en_US UI catalog + validators
├── distro/                       # Packaging/distribution data
└── assets/                       # Icons, wallpapers, systemd unit, desktop entry
```

The live tree intentionally has no Orbit, Mascot, Workspace Strip, `barM3`, Pill-Bar, Islands-Bar, Scenic-Bar, or Frame-Bar module directory. Those systems are retired, not optional renderers.

## Directory Purposes

**modules/:** all UI modules organized by panel family and feature area.

**modules/common/:** shared config, visual infrastructure, perimeter infrastructure, and reusable widgets. `Config.qml` owns the typed runtime schema and the custom-widget persistence workaround.

**modules/common/perimeter/:** Connected Perimeter core substrate: slot topology, perimeter tokens, connected surface geometry, Abyss SDF frame/edge helpers, reveal clip, and input masking. Existing bar popups consume this substrate through `modules/bar/StyledPopup.qml`; the retired full `iiPerimeter` runtime remains absent.

**modules/bar/:** the sole ii-family Bar implementation and shared edge-hosted widgets (`BarCavaEqualizerModule`, `PacmanWorkspaceStrip`, `AbyssMicMeterBar`, `BatteryPopup`, `StyledPopup`, `ClockWidget`, `Resources`, `Media`, `SysTray`). It supports top/bottom/left/right placement on the single canonical Hug surface. Existing bar popups use `StyledPopup.qml`, which provides connected-surface presentation (and rehosts directly into Abyss when active) without introducing a second popup framework.

**modules/dock/:** the ii-family and Abyss application Dock. Panel is the canonical supported Dock surface style; legacy persisted style values are normalized to `panel` during startup. Window identity resolution (`AppSearch.resolveWindowIdentity`) maps internal Quickshell surfaces such as `"Alis Nexus"` to dedicated icons (`assets/icons/alis-nexus.svg`).

**modules/waffle/:** Windows 11-style panel family with Start-Menu-sized Dashboard, Win11-style Settings, bottom taskbar, Start menu, action center, notification center, and visual tokens (`modules/waffle/looks/`). Waffle is a separate family rather than a Dock or Classic Bar style.

**modules/abyss/:** independent perimeter-centric liquid family. `AbyssPerimeter.qml` owns one painter per output; `AbyssSurfaceController.qml` owns 6 `StyledPopup` slots (`styledPopup0..5`), vacancy borrowing, the unified Screen Edge hover session, and the global FIFO hover-order close sequencer; `AbyssPyramidCoordinator.qml` coordinates Pyramid Popup stacking and contour transitions (including `AbyssRecordingBody.qml`); `AbyssBar.qml` / `AbyssCornerWrapContent.qml` own per-module Auto-Hide (`autoHidePushWindows`), Pacman eat-ghost workspaces, and 5-style Cava (`bars`/`line`/`wave`/`ribbon`/`dots` with zero-alloc Wave/Ribbon Canvas); `AbyssBodyHost.qml` owns lazy content and bounded input without painting; `looks/AbyssGeometry.js`, `looks/AbyssBodyPlacement.js`, and `looks/AbyssField.frag(.qsb)` own topology; `looks/AbyssStyle.qml` centralizes palette, motion and effects. Critical/specialist fallbacks share implementations rather than backend copies.

**modules/cheatsheet/:** interactive `Super+/` popup hosting the Niri Keybinds viewer/editor/recorder (replacing the retired Settings `Shortcuts` page at slot `9`) and the searchable Periodic Table of Elements with 9-category memoized IUPAC palettes.

**modules/dashboard/:** unified Dashboard surface hosting the main `Dashboard` widget grid, `Weekly Planner`, user-managed `Custom Tabs` (`Create`, `Rename`, `Delete` via `DashboardEditToolbar.qml`), and optional `Local Music`, `Spaced Repetition`, and `Exercises Tracker` tabs loaded from `Alis-Intergration`.

**modules/sidebarLeft/:** Left Sidebar hosting `Intelligence` (AI / `Alis-Companion` unified chat view + inline `Pocket` + Right Sidebar `/swarm`), `Translator` (`translator/TranslatorLanguagePicker.qml`, `translator/TranslatorHistoryView.qml`, `translator/TranslatorLanguages.js`), `Tools` (`scripts/tools-run.sh`), and `News` on the shared `edgeSurfaceColor` Abyss surface palette.

**modules/regionSelector/:** `Super+Shift+S` full-screen region selection inside the Desktop (`Screenshot` + `Rect` default active tab, `Recording`, `OCR`) with an auto-hiding compact Recording-sized toolbar, inline capture annotation editor, and compositor-isolated post-capture notification.

**modules/background/:** per-output desktop surface, wallpaper renderer, desktop items, and desktop widgets.

**modules/overview/:** normal workspace overview/app search/task-view implementation. Orbit is not part of the live overview path.

**native/:** Rust workspace (`alis-native`, `alis-inputd`, `alis-theme`, plus shared crates `crates/alis-dbus`, `crates/alis-protocol`, `crates/alis-wayland`) serving as the default production backend via `scripts/native-dispatch`. The optional MPD IPC daemon (`alis-mpdd`) lives in `Alis-Intergration/plugins/local_music/native/`.

**services/:** runtime singletons for audio, network, compositor IPC, theming, navigation, wallpaper, desktop layout, lyrics, optional `AlisCompanion` / `AlisIntergration` package discovery, and related backend behavior.

**scripts/:** CLI, theming, maintenance, helper scripts, and regression validators.

**sdata/:** install/update lifecycle and append-only migration history.

**defaults/:** curated shipped defaults, platform/application templates, and `defaults/widgets/WIDGET-SDK.md`.

**translations/:** the canonical English shell UI catalog `en_US.json` plus English-only validation tooling. The runtime does not ship or generate alternate shell UI locale catalogs.

**assets/:** static icons, images, wallpapers, systemd units, desktop entries, and related packaged data.

## Key File Locations

### Entry points
- `shell.qml` — root shell, services, IPC and family selection.
- `ShellIiPanels.qml` — ii-family loader.
- `ShellWafflePanels.qml` — Waffle-family loader.
- `ShellAbyssPanels.qml` / `modules/abyss/critical/ShellAbyssCriticalPanels.qml` — URL-loaded Abyss compositions.
- `modules/common/PanelFamilyPolicy.js` — normalization, cycling and default migration for three families.
- `settings.qml` — standalone Settings process/UI.
- `waffleSettings.qml` — Waffle settings.
- `welcome.qml` — first-run wizard.

### Configuration
- `modules/common/Config.qml` — typed `JsonAdapter` schema and persistence handling.
- `defaults/config.json` — curated default file.
- `Config.options.path.to.key` — runtime reads.
- `Config.setNestedValue("path.to.key", value)` — runtime writes.

Retired Bar keys such as `appearanceStyle`, `bar.m3`, `bar.pill`, and Bar-specific Islands state are not part of the live schema. Shared `m3*` Material color tokens, generic pill-shaped UI, and shared island skins remain valid where consumed by unrelated features. The active Ricelin island implementation is `modules/common/widgets/RicelinSurface.qml`; there is no `modules/pill` compatibility module.

### Classic Bar
- `modules/bar/` — Classic Bar runtime.
- `modules/bar/StyledPopup.qml` — existing popup abstraction with connected perimeter geometry/frame/mask integration.
- `modules/settings/BarConfig.qml` — canonical Classic Bar + Screen Edge settings page; no compatibility facade sits in front of it.
- `bar.bottom` + `bar.vertical` — placement.
- `bar.cornerStyle` — compatibility-only persisted field normalized to Hug (`0`); it is not a renderer selector.
- `bar.opacity` + `bar.borderless` — active Bar surface controls.
- `appearance.screenEdge.width` + `appearance.screenEdge.radius` + `appearance.screenEdge.physicalShadow` — physical perimeter controls surfaced by Bar settings.
- `bar.autoHide.showWhenPressingSuper` — Super-key reveal behavior.

### Dock
- `modules/dock/Dock.qml` — ii Dock runtime.
- `modules/settings/DockConfig.qml` — Dock settings; no legacy style selector.
- `dock.style` — compatibility key normalized to `panel` during startup.
- `SettingsPageRegistry.qml` — startup compatibility migration for legacy Dock styles and UI locale values.

### Connected Perimeter core
- `modules/common/perimeter/PerimeterTopology.qml` and `PerimeterTokens.qml` — canonical edge/alignment slot topology and shared perimeter tokens.
- `modules/common/perimeter/ConnectedSurfaceGeometry.qml`, `ConnectedSurfaceRevealClip.qml`, `ConnectedSurfaceBodyMask.qml`, and `ConnectedSurfaceContentHost.qml` — shared slide geometry, clipping, body input mask, and content host primitives.
- `modules/common/perimeter/ConnectedSurfaceAbyssFrame.qml`, `ConnectedSurfaceAbyssField.qml`, `ConnectedSurfaceAbyssEdgeSurface.qml`, and `AbyssField.frag(.qsb)` — Abyss SDF connected surface and edge-surface painters.
- `modules/common/perimeter/ConnectedSurfaceFrame.qml`, `ConnectedSurfaceConnector.qml`, and `ConnectedSurfaceMask.qml` — shared connected frame/connector/mask helpers for Waffle and non-cutover surfaces.

Connected popup presentation is active through `StyledPopup.qml` for existing bar popups; the retired `iiPerimeter` cutover remains absent.

### Overview and task view
- `modules/overview/Overview.qml` — workspace/window overview and navigation.
- `GlobalStates.qml` — live task-view/overview state.
- `shell.qml` — `taskview` IPC route to the normal task-view state.

### Settings
- `modules/settings/SettingsPageRegistryData.qml` — page metadata/search data.
- `modules/settings/SettingsPageRegistry.qml` — page compatibility routing, 1-click Search Action jumps (`keybinds`, `abyss-layout`), plus startup normalization of legacy `dock.style` and `language.ui` values.
- `modules/settings/DisplayProjectionCard.qml` and `modules/settings/WirelessDisplayCard.qml` — multi-monitor HDMI projection and Miracast/Chromecast wireless display controls.
- `modules/settings/NiriColorChipRow.qml`, `NiriEnvVarsEditor.qml`, `NiriLayerRulesEditor.qml`, `NiriWindowRulesEditor.qml`, and `NiriWorkspacesEditor.qml` (backed by `scripts/lib/niri_studio.py`) — visual Niri Studio KDL editors.
- `modules/common/widgets/BatteryHealthHistoryCard.qml` — shared battery capacity/health history card rendered in Right Sidebar System Monitor.
- Historical retired page indices remain hidden compatibility slots; retired `Shortcuts` index 9 opens the Cheatsheet Keybinds popup and historical TLP index 28 still redirects to System.

### Core services
- `modules/common/Appearance.qml` — ii visual tokens/style dispatch.
- `modules/waffle/looks/Looks.qml` — Waffle visual tokens.
- `services/Translation.qml` — English-only shell UI lookup using `translations/en_US.json`.
- `services/DevNavigation.qml` — semantic dev navigation/IPC.
- `services/GlobalActions.qml` — global actions.
- `services/CompositorService.qml` — Niri/Hyprland detection.

### Tests/checks
- `scripts/test-shell-surface-contracts.py` — focused Connected Popup/Dock/Waffle/en_US contract guard.
- `scripts/validate-maintainer-local.sh` — canonical maintainer local validation entry point.
- `scripts/test-local-distribution.sh` — local distribution test script.
- `scripts/lib/verify-qsb-parity.py` — cross-toolchain QSB stage, target, and reflection ABI parity checker for shader CI workflows.
- Translation validators live in `translations/tools/`.

## Naming Conventions

**Files**
- QML components: `PascalCase.qml`.
- Services: `PascalCase.qml`.
- Scripts: existing shell/python naming conventions in their owning directory.
- Config JSON: `config.json`.
- Shell UI translation catalog: `en_US.json`.

**Directories**
- Keep the established module names (`sidebarLeft/`, `sidebarRight/`, `actionCenter/`, etc.).
- Waffle-owned surfaces stay under `modules/waffle/`.
- Shared components belong under `modules/common/` only when they are genuinely family-independent.

## Where to Add New Code

**New shared QML component:** `modules/common/widgets/`.

**New module-specific component:** the owning live module directory.

**New service:** `services/` as a `PascalCase.qml` singleton, registered in `services/qmldir` when required.

**New script:** the appropriate existing `scripts/` category.

**New migration:** `sdata/migrations/` using the next sequential number. Existing migrations are append-only history.

**New config key:** update `modules/common/Config.qml`, every live consumer, and the owning Settings UI together; use `defaults/config.json` only for curated fresh-install differences.

**New shell UI text:** wrap the live literal in `Translation.tr(...)` and update the canonical `translations/en_US.json` catalog; do not create alternate shell UI locale catalogs or translation-generation flows.

**New Waffle component:** place it under `modules/waffle/` and keep its taskbar/settings contract separate from Classic Bar and Dock style compatibility.

**New Classic Bar component:** place it under `modules/bar/`; do not introduce a renderer-family selector as part of ordinary Bar changes.

## Connected Perimeter Status

The live shell supports `abyss`, `ii`, and `waffle` as panel families (`abyss` and `waffle` are the public families; `ii` migrates to `abyss` while retaining shared Material visual tokens). Existing bar popups use the shared connected geometry/render/input primitives through `StyledPopup.qml` and `ConnectedSurfaceAbyssFrame.qml`, while Sidebar, Dashboard, and Settings use `ConnectedSurfaceAbyssEdgeSurface.qml`.
