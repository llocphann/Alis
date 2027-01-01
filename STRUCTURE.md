# Codebase Structure

## Directory Layout

```text
alis/
├── shell.qml                     # Root entry — loads services and Abyss panel hosts
├── ShellIiPanels.qml             # Shared Material substrate loader
├── ShellAbyssPanels.qml          # Perimeter Liquid Shell family (sole active family)
├── GlobalStates.qml              # Runtime UI state
├── FamilyTransitionOverlay.qml   # Transition overlay
├── color-picker-worker.qml       # Disposable circular auto-themed Color Picker worker
├── settings.qml                  # Settings GUI
├── welcome.qml                   # First-run wizard
├── killDialog.qml                # Process kill confirmation
├── modules/
│   ├── common/                   # Shared infrastructure
│   │   ├── Appearance.qml        # ii visual tokens
│   │   ├── Config.qml            # Central JsonAdapter config (type-safe coercion & alias normalization)
│   │   ├── functions/            # ColorUtils, MarkdownUtils.js, NotificationUtils, PopupFocus, ShellExec
│   │   ├── perimeter/            # Connected Perimeter core substrate
│   │   └── widgets/              # Reusable widgets + qmldir
│   ├── bar/                      # Classic Bar runtime, vertical bar symmetry & 5-style Cava equalizer
│   ├── background/               # Wallpaper + desktop widgets/items
│   ├── cheatsheet/               # Interactive Niri Keybinds editor & Periodic Table of Elements
│   ├── dashboard/                # Smart-Fit Dashboard widget grid, Custom Tabs (Planner moved to Alis-Intergration; Agenda retired)
│   ├── lock/                     # Borderless LockSurface, LockMediaWidget & LockContext (PAM lifecycle + focus retry hardening)
│   ├── regionSelector/           # Region selection (in-desktop auto-hiding compact toolbar + inline capture editor, Recording, OCR)
│   ├── sessionScreen/            # Lazy-loaded Session/Power overlay (unloads FastBlur FBO while closed)
│   ├── sidebarLeft/              # Intelligence (AI/Companion), Translator, Tools, News
│   ├── sidebarRight/             # Quick Toggles (+ sole Reorder rail), sliders, calendar, notifications
│   ├── settings/                 # Config UI pages (About at slot 40, lazy Loader tabs in NiriConfig)
│   ├── dock/                     # App dock
│   ├── overview/                 # Workspace overview + app search/task view
│   ├── wallpaperSelector/        # Wallpaper selector (grid & coverflow with Vim h/j/k/l navigation & atomic FileView caches)
│   ├── abyss/                    # Single perimeter field + embedded native content
│   │   ├── critical/             # Critical Abyss lock/polkit/OSD composition (ShellAbyssCriticalPanels.qml)
│   │   ├── looks/                # Style, deterministic geometry, AbyssField.frag(.qsb), AbyssFloatingLiquid.frag(.qsb) & AbyssFloatingLiquidPopup
│   │   ├── bar/                  # Five-zone horizontal/vertical modules & Island Modules
│   │   ├── content/              # Lazy sidebars, dock, popup, clipboard, launcher, polkit, OSD
│   │   └── settings/             # Abyss Style and output selection
│   └── ...
├── native/                       # Production Rust workspace (alis-native, alis-inputd, alis-theme + crates/alis-dbus, alis-protocol, alis-wayland)
├── services/                     # Runtime singletons (+ SkeletonLayoutState, ColorPicker{Overlay,Sampler,Service}, antiFlashbangPolicy.js, ai/AiHttpErrorHelper.js, AlisCompanion, AlisIntergration, deferred)
├── scripts/                      # Shell/fish/python helpers (incl. LM Studio theming, alis-logs.py) and regression validators
├── sdata/                        # Install/update lifecycle and migrations
├── defaults/                     # Shipped defaults, Niri configs & liquid window shaders (defaults/niri/shaders/), Widget SDK
├── translations/                 # Canonical en_US UI catalog + validators
├── distro/                       # Packaging/distribution data
└── assets/                       # Icons, wallpapers, systemd unit, desktop entry
```

The live tree intentionally has no Orbit, Mascot, `Agenda`, `Toggle Quick Settings`, `Toggle Tiling Overlay`, Material scalloped shapes, `barM3`, Pill-Bar, Islands-Bar, Scenic-Bar, or Frame-Bar module directory. Those systems are retired, not optional renderers.

## Directory Purposes

**modules/:** all UI modules organized by panel family and feature area.

**modules/common/:** shared config, visual infrastructure, perimeter infrastructure, functions (`ColorUtils.qml`, `MarkdownUtils.js`, `NotificationUtils.qml`, `PopupFocus.js`, `ShellExec.qml`), and reusable widgets. `Config.qml` owns the typed runtime schema, type-safe coercion/legacy alias normalization, and custom-widget persistence workaround.

**modules/common/perimeter/:** Connected Perimeter core substrate: slot topology, perimeter tokens, connected surface geometry, Abyss SDF frame/edge helpers, reveal clip, and input masking. Existing bar popups consume this substrate through `modules/bar/StyledPopup.qml`; the retired full `iiPerimeter` runtime remains absent.

**modules/bar/:** the sole ii-family Bar implementation and shared edge-hosted widgets (`BarCavaEqualizerModule`, `PacmanWorkspaceStrip` eating dots across empty workspaces, `AbyssMicMeterBar`, `BatteryIndicator`, `BatteryPopup`, `StyledPopup`, `ClockWidget`, `CalendarYearProgress`, `Resource`, `Resources`, `weather/WeatherBar`, `BarStatusIndicators`, `HyprlandXkbIndicator`, `Media`, `SysTray`). It supports top/bottom/left/right placement on the single canonical Hug surface with mirrored left/right vertical Screen Edge layout symmetry (`rtlLayout` gaps, stacked vertical battery indicator, centered weather/status indicators). Existing bar popups use `StyledPopup.qml`, which provides connected-surface presentation (and rehosts directly into Abyss when active) without introducing a second popup framework.

**modules/dock/:** the Abyss application Dock. Panel is the canonical supported Dock surface style; legacy persisted style values are normalized to `panel` during startup. Window identity resolution (`AppSearch.resolveWindowIdentity`) maps internal Quickshell surfaces such as `"Alis Nexus"` to dedicated icons (`assets/icons/alis-nexus.svg`).

**modules/abyss/:** independent perimeter-centric liquid family. `AbyssPerimeter.qml` owns one painter per output, gates background `.qmlc` type-cache precompilation on memory pressure (releasing `QQmlComponent` wrappers once ready), enforces tightened 6–8 min `warmIdleUnloadMs` idle eviction on heavy overlays, fires bottom Screen Edge wave splashes synced to Niri's `Abyss Liquid` window transitions, and coordinates paired right-sidebar sub-popups (`dialogBody` 3-panel Edgebar + Sidebar + Sub-Popup coexistence, `dialogBodyEscapeShortcut`, and FIFO hover close); `AbyssSurfaceController.qml` owns 6 `StyledPopup` slots (`styledPopup0..5`), vacancy borrowing, the unified Screen Edge hover session, and the global FIFO hover-order close sequencer; `AbyssPyramidCoordinator.qml` coordinates Pyramid Popup stacking and contour transitions (including `AbyssRecordingBody.qml`); `AbyssBar.qml` / `AbyssCornerWrapContent.qml` / `AbyssEdgeEditor.qml` own **Island Modules** (detached floating pills & corner bends), per-module Auto-Hide (`autoHidePushWindows`), Pacman eat-ghost workspaces, and 5-style Cava (`bars`/`line`/`wave`/`ribbon`/`dots` with zero-alloc Wave/Ribbon Canvas); `AbyssBodyHost.qml` owns lazy content, bounded input, `symmetricSlideMotion`, and the zero-idle-burn GPU liquid droplet popup loader for Island Modules; `looks/AbyssGeometry.js`, `looks/AbyssBodyPlacement.js`, `looks/AbyssField.frag(.qsb)`, `looks/AbyssFloatingLiquid.frag(.qsb)`, and `looks/AbyssFloatingLiquidPopup.qml` own topology and shaders; `looks/AbyssStyle.qml` centralizes palette, motion and effects. Critical/specialist fallbacks share implementations rather than backend copies.

**modules/cheatsheet/:** interactive `Super+/` popup hosting the Niri Keybinds viewer/editor/recorder (replacing the retired Settings `Shortcuts` page at slot `9`) and the searchable Periodic Table of Elements with 9-category memoized IUPAC palettes.

**modules/dashboard/:** unified Dashboard surface hosting the main Smart-Fit `Dashboard` widget grid and user-managed `Custom Tabs` (`Create`, `Rename`, `Delete` via `DashboardEditToolbar.qml`). Weekly & Yearly Planners live in `Alis-Intergration`'s built-in **`planner`** plugin (`To-Do ≡ Events`; `Agenda` is permanently retired). Optional `Alis-Intergration` workspace apps (**Planner**, **Nexus**, **Local Music**, **Spaced Repetition**, and **Exercises Tracker**) open independently in Overlay or floating Window mode with System Tray support.

**modules/lock/ & modules/sessionScreen/:** lock screen (`LockContext.qml` with clean PAM abort/timeout recovery and `LockSurface.qml` with per-activation focus retry) and lazy-loaded `SessionScreen.qml` (keeps its standalone loader and fullscreen `FastBlur` wallpaper FBO unloaded while closed).

**modules/sidebarLeft/:** Left Sidebar hosting `Intelligence` (AI / `Alis-Companion` unified chat view with multi-block `AiMessage.qml` editing + inline `Pocket`), `Translator` (`translator/TranslatorLanguagePicker.qml`, `translator/TranslatorHistoryView.qml`, `translator/TranslatorLanguages.js`), `Tools` (`scripts/tools-run.sh`), and `News` on the shared `edgeSurfaceColor` Abyss surface palette.

**modules/regionSelector/:** `Super+Shift+S` full-screen region selection inside the Desktop (`Screenshot` + `Rect` default active tab, `Recording`, `OCR`) with an auto-hiding compact Recording-sized toolbar, inline capture annotation editor, and compositor-isolated post-capture notification.

**modules/background/:** per-output desktop surface, wallpaper renderer, desktop items, and desktop widgets.

**modules/wallpaperSelector/:** Grid and Coverflow wallpaper picker (`WallpaperSelectorContent.qml`, `WallpaperSkewView.qml`) with Vim `h`/`j`/`k`/`l` navigation, auto-baked Favourites outlines, and debounced atomic `FileView` favourites/color caches.

**modules/overview/:** normal workspace overview/app search/task-view implementation. Orbit is not part of the live overview path.

**native/:** Rust workspace (`alis-native` including overflow-safe `calc.rs` radix formatting and nested-block/shader `niri.rs`, `alis-inputd`, `alis-theme` with UTF-8-safe `editors.rs`/`template.rs`, plus shared crates `crates/alis-dbus`, `crates/alis-protocol`, `crates/alis-wayland`) serving as the default production backend via `scripts/native-dispatch`. The optional MPD IPC daemon (`alis-mpdd`) lives in `Alis-Intergration/plugins/local_music/native/`.

**services/:** runtime singletons for audio, network, compositor IPC (`NiriService.qml` including `Abyss Liquid` window shader auto-theming & screen-width sync), theming, navigation, wallpaper, desktop layout, lyrics, exact-tick timers (`TimerService.qml` with stopwatch lap persistence & midnight rollover), Nexus-consolidated agenda/notes/tasks (`Events.qml`, `Notepad.qml` with one-time legacy migration into `<nexusVault>/.nexus/db/`, `Todo.qml`), 7-day activity aggregation (`ScreenTime.qml`), non-identity English overrides (`Translation.qml`), structured AI HTTP error formatting (`ai/AiHttpErrorHelper.js`), optional `AlisCompanion` / `AlisIntergration` package discovery, and related backend behavior.

**scripts/:** CLI (`alis`), centralized runtime state paths & Stage 1 unification migrator (`lib/state-paths.sh`, `lib/migrate-state-framework.py`), structured log diagnostics (`lib/alis-logs.py` with `ShaderEffect` uniform-mismatch triage hints and bounded timeouts), theming modules (including LM Studio CDP theming: `colors/modules/85-lm-studio.sh`, `colors/lm-studio-launch.sh`, `colors/lm-studio-css-inject.py`, `colors/targets/lm-studio.json`), maintenance, helper scripts, and silent regression validators.

**sdata/:** install/update lifecycle and append-only migration history (including `migrations/065-alis-framework-state-unification.sh` and `migrations/066-alis-framework-xdg-unification.sh` + `scripts/lib/migrate-xdg-framework.py` consolidating config, data, cache, `.venv`, and runtime state under `$XDG_{CONFIG,DATA,CACHE,STATE}_HOME/alis-framework/{alis,alis-companion,alis-intergration}/`, with compatibility symlinks `~/.config/alis`, `~/.config/alis-companion`, `~/.local/share/alis`, and `~/.local/state/quickshell/user/generated`).

**defaults/:** curated shipped defaults, Niri configs and Abyss Liquid / Power-Saver Fade window open/close shaders (`defaults/niri/config.d/60-animations.kdl`, `defaults/niri/shaders/{abyss-liquid,fade}-{open,close}.glsl`), platform/application templates, and `defaults/widgets/WIDGET-SDK.md`.

**translations/:** the canonical English shell UI catalog `en_US.json` plus English-only validation tooling. The runtime does not ship or generate alternate shell UI locale catalogs.

**assets/:** static icons, images, wallpapers, systemd units, desktop entries, and related packaged data.

## Key File Locations

### Entry points
- `shell.qml` — root shell, services, IPC and Abyss host loader.
- `ShellIiPanels.qml` — shared Material substrate loader.
- `ShellAbyssPanels.qml` / `modules/abyss/critical/ShellAbyssCriticalPanels.qml` — URL-loaded Abyss compositions.
- `modules/common/PanelFamilyPolicy.js` — Abyss normalization, settings routing and legacy family migration.
- `settings.qml` — standalone Settings process/UI.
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
- `modules/abyss/content/AbyssDockContent.qml` + `modules/dock/DockApps.qml` — Abyss Dock module runtime with per-instance settings and pinned apps.
- `modules/abyss/AbyssEdgeEditor.qml` — Edit Desktop Dock module settings (without Position or Pinned Apps) and Media duplicate-player filter.
- `modules/dock/Dock.qml` — ii Dock runtime (legacy non-Abyss compatibility).
- `dock.style` — compatibility key normalized to `panel` during startup.
- `SettingsPageRegistry.qml` — startup compatibility migration for legacy Dock styles and UI locale values.

### Connected Perimeter core
- `modules/common/perimeter/PerimeterTopology.qml` and `PerimeterTokens.qml` — canonical edge/alignment slot topology and shared perimeter tokens.
- `modules/common/perimeter/ConnectedSurfaceGeometry.qml`, `ConnectedSurfaceRevealClip.qml`, `ConnectedSurfaceBodyMask.qml`, and `ConnectedSurfaceContentHost.qml` — shared slide geometry, clipping, body input mask, and content host primitives.
- `modules/common/perimeter/ConnectedSurfaceAbyssFrame.qml`, `ConnectedSurfaceAbyssField.qml`, `ConnectedSurfaceAbyssEdgeSurface.qml`, and `AbyssField.frag(.qsb)` — Abyss SDF connected surface and edge-surface painters.
- `modules/common/perimeter/ConnectedSurfaceFrame.qml`, `ConnectedSurfaceConnector.qml`, and `ConnectedSurfaceMask.qml` — shared connected frame/connector/mask helpers for non-cutover surfaces.

Connected popup presentation is active through `StyledPopup.qml` for existing bar popups; the retired `iiPerimeter` cutover remains absent.

### Overview and task view
- `modules/overview/Overview.qml` — workspace/window overview and navigation.
- `GlobalStates.qml` — live task-view/overview state.
- `shell.qml` — `taskview` IPC route to the normal task-view state.

### Settings
- `modules/settings/SettingsPageRegistryData.qml` — page metadata, search index, dynamic `pages.length` arrangement, and **About** (`AboutConfig.qml`) at slot **40** under **System & Power**.
- `modules/settings/SettingsPageRegistry.qml` — page compatibility routing, 1-click Search Action jumps (`keybinds`, `abyss-layout`), plus startup normalization of legacy `dock.style` and `language.ui` values.
- `modules/settings/NiriConfig.qml` — lazy `Loader`-backed Niri Studio (`Windows & Tiling` / `Input` sub-tabs) with `Standard` / `Abyss Liquid` window transition selector (plus read-only `Custom` indicator) and display controls.
- `modules/settings/DisplayProjectionCard.qml` and `modules/settings/WirelessDisplayCard.qml` — multi-monitor HDMI projection and Miracast/Chromecast wireless display controls.
- `modules/settings/NiriColorChipRow.qml`, `NiriEnvVarsEditor.qml`, `NiriLayerRulesEditor.qml`, `NiriWindowRulesEditor.qml`, and `NiriWorkspacesEditor.qml` (backed by `scripts/lib/niri_studio.py`) — visual Niri Studio KDL editors.
- `modules/common/widgets/BatteryHealthHistoryCard.qml` — shared battery capacity/health history card rendered in Right Sidebar System Monitor.
- Historical retired page indices remain hidden compatibility slots; retired `Shortcuts` index 9 opens the Cheatsheet Keybinds popup and historical TLP index 28 still redirects to System.

### Core services
- `modules/common/Appearance.qml` — Material visual tokens/style dispatch.
- `services/Translation.qml` — English-only shell UI lookup keeping only non-identity overrides from `translations/en_US.json`.
- `services/TimerService.qml` — exact-tick Pomodoro/Countdown/Stopwatch with Qt6 `list<T>` lap persistence and reactive midnight rollover.
- `services/Events.qml` / `services/Notepad.qml` / `services/Todo.qml` — Nexus-consolidated agenda, quick notes, and tasks (`<nexusVault>/.nexus/db/` with one-time legacy migration; `Events.qml` preserves in-memory records on unreadable file errors with `ready = false` + `errorMessage`).
- `services/NiriService.qml` — Niri IPC, workspace/window state, and `Abyss Liquid` window shader theme/width synchronization (`syncLiquidThemeColors()`, `syncOpenScreenWidth()`).
- `services/DevNavigation.qml` — semantic dev navigation/IPC.
- `services/GlobalActions.qml` — global actions.
- `services/CompositorService.qml` — Niri/Hyprland detection.

### Tests/checks
- `scripts/test-shell-surface-contracts.py` — focused Connected Popup/Dock/Abyss/en_US contract guard.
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
- Keep the established module names (`sidebarLeft/`, `sidebarRight/`, `abyss/`, etc.).
- Shared components belong under `modules/common/` only when they are genuinely module-independent.

## Where to Add New Code

**New shared QML component:** `modules/common/widgets/` (including `AlisLoadingScreen.qml` static layout-accurate Skeleton Shimmer).

**New module-specific component:** the owning live module directory.

**New service:** `services/` as a `PascalCase.qml` singleton, registered in `services/qmldir` when required.

**New script:** the appropriate existing `scripts/` category.

**New migration:** `sdata/migrations/` using the next sequential number. Existing migrations are append-only history.

**New config key:** update `modules/common/Config.qml`, every live consumer, and the owning Settings UI together; use `defaults/config.json` only for curated fresh-install differences.

**New shell UI text:** wrap the live literal in `Translation.tr(...)` and update the canonical `translations/en_US.json` catalog; do not create alternate shell UI locale catalogs or translation-generation flows.

**New Bar component:** place it under `modules/bar/` or `modules/abyss/bar/`; do not introduce a renderer-family selector as part of ordinary Bar changes.

## Connected Perimeter Status

The live shell uses `abyss` as its sole panel family (historical `ii` and retired `waffle` values migrate to `abyss` while retaining shared Material visual tokens). Existing bar popups use the shared connected geometry/render/input primitives through `StyledPopup.qml` and `ConnectedSurfaceAbyssFrame.qml`, while Sidebar, Dashboard, and Settings use `ConnectedSurfaceAbyssEdgeSurface.qml`.
