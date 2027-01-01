# Alis Architecture

> A personal desktop shell built on [Quickshell](https://quickshell.org/) and Rust for the [Niri](https://github.com/YaLTeR/niri) Wayland compositor, centered on the Abyss Overlay perimeter.

**Stack**: QML (Quickshell), GLSL (single-SDF perimeter, Island Module liquid popup & Niri liquid window shaders), Rust (`native/`), Bash, Python

Maintained as an unversioned rolling desktop configuration on `main`.

---

## Entry Point & Startup Lifecycle

`shell.qml` → `ShellRoot` (Quickshell root, not `Item`/`Window`).

Startup flow:
1. Environment pragmas configure Qt scale, WebEngine, and Wayland rendering behavior.
2. Core singleton services force-instantiate (`Config`, `Appearance`, `GlobalStates`, `CompositorService`, `NiriService`, `Audio`, `Battery`, `Wallpapers`, `AppSearch`, `ColorPickerService`, etc.) while heavy optional/media/hardware backends (`CavaService`, `EqualizerService`, and `ThinkFanService` gated on `AlisIntergration.thinkfanEnabled`) defer until Tier 3 (`deferredPanelsReady`) or demand.
3. `Config.ready` gates family panel loading (`ShellAbyssPanels.qml`, with `ShellIiPanels.qml` retained only for shared Material substrate references).
4. Theme and icon services (`MaterialThemeLoader`, `IconThemeService`) hydrate via `Qt.callLater`.
5. Optional external packages (`AlisCompanion` and `AlisIntergration`) probe Host API 1 manifests only when explicitly enabled.

---

## Panel Family

**Abyss** (`panelFamily === "abyss"`) is the sole active panel family. Historical `ii` and retired `waffle` config values automatically migrate to `abyss` on load (`modules/common/PanelFamilyPolicy.js`), preserving enabled modules, shared configuration, and legacy weather location settings (`waffles.widgetsPanel.weatherHideLocation` → `bar.weather.hideLocation`):

| | **Abyss (Active)** | **Material Substrate (`Appearance.*`)** |
|---|---|---|
| Active when | `panelFamily === "abyss"` (sole normalized family) | Shared token layer consumed by Abyss and shared modules |
| Visual tokens | Palette-derived `AbyssStyle.*` + `Appearance.*` | `Appearance.*` |
| Presentation | One continuous SDF liquid Screen Edge perimeter | Stepped solid tonal Material surfaces (`ColorUtils.tonalStep`) |
| Bar / Edge | Five embedded module zones on any Screen Edge + corner Edgebars + Island Modules | Shared bar widgets (`modules/bar/`) |
| Launcher / Dashboard | Edge-attached launcher/Overview & 4-column Smart-Fit Dashboard (Agenda retired; `planner` plugin owns Weekly/Yearly schedules) | Shared Overview + Dashboard |
| Sidebars | Centered edge-welded Feature (`sidebarLeft`) & System (`sidebarRight` with default-tab selector) | Shared sidebar content |
| Settings | Screen-Edge-welded Overlay Mode & floating Window Mode (`iRiS` plates, Built-in/Optional Integrations sub-tabs) | Shared `SettingsPageRegistry` (About at slot 40; retired legacy slots redirect cleanly) |
| Lockscreen | Borderless spatial Abyss Lockscreen (`modules/lock/`) with centered password bar & decoupled media + redesigned `SessionScreen` | Shared PAM `LockContext` + stepped tonal surfaces |

Family URL loaders isolate inactive visual trees while services and config remain shared.

`Appearance.globalStyle` is runtime-clamped to `material`. Persisted legacy style values are migration input only and must not reactivate alternate shell-wide renderers. The retired Bar renderer families (`Islands`, `Scenic`, `Frame`, `M3`, and `Pill`) and retired modules (`Orbit`, `Mascot`, `Workspace Strip`) are absent from the live module graph.

Each panel uses `PanelLoader` (`LazyLoader` wrapper), activating only when `Config.ready`, its identifier is present in `enabledPanels`, and its `extraCondition` holds.

---

## Abyss Overlay Perimeter & Pyramid Popup Architecture

`modules/abyss/` is the centerpiece presentation engine:

- **Single-SDF Painter (`AbyssPerimeter.qml` + `modules/abyss/looks/AbyssField.frag(.qsb)`)**: One output-local analytic SDF paints the inverted Screen Edge frame, embedded bar modules, corner Edgebars, popups, sidebars, Dashboard, Settings, Nexus overlay, and elevation shadows in one continuous union without per-box backdrop duplication.
- **Controller & Allocator (`AbyssSurfaceController.qml`, `modules/abyss/looks/AbyssBodyPlacement.js`, `modules/abyss/looks/AbyssVacancyBorrowing.js`)**:
  - Hosts up to 6 simultaneous mature `StyledPopup` slots (`styledPopup0..5`) plus generic popups (`AbyssGenericPopupPresenter`), sidebars (`leftPanel`, `rightPanel`), `dock`, `notification`, `osd`, `recording`, `dashboard`, `settings`, `nexus`, `files`, `spacedRepetition`, `localMusic`, `exercisesTracker`, and `dialog`.
  - Resolves non-overlapping placements around physical anchors, stacking inward or adapting sizes via activation-order-aware Vacancy Borrowing (e.g., Edgebar + Sidebar coexistence, Overview + dual Sidebars).
- **Pyramid Popup Coordinator (`AbyssPyramidCoordinator.qml`, `modules/abyss/looks/AbyssPyramidMotion.js`, `AbyssBodyHost.qml`)**:
  - Within a same-edge tangent neighborhood, Pyramid participants (`StyledPopup` slots, `AbyssGenericPopupPresenter`, `notification`, `osd`, and `AbyssRecordingBody`) order by resting area so larger surfaces anchor the Screen Edge base while smaller surfaces stack cleanly inward as the apex, emerging from and retracting into the lower peer's contour.
  - Closing snapshots preserve retract geometry while surviving peers reflow concurrently toward live allocator targets.
- **Unified Edge Hover Session & Global FIFO Close Sequencer (`AbyssSurfaceController.qml`, `AbyssPerimeter.qml`, `AbyssSidebarReveal.qml`, `StyledPopup.qml`, `AbyssPopupContent.qml`, `AbyssRecordingBody.qml`)**:
  - Coordinates a shared Screen Edge hover session (`screenEdgeHoverSessionActive`) alongside first-hover activation ordering across all coexisting hover-driven surfaces (Edgebars, Sidebars, auto-hidden modules, StyledPopups, Generic Popups, Dock, Recording).
  - When pointer hover/focus leaves multiple coexisting surfaces together, they retract in strict **FIFO hover order** (whichever surface was hovered first slides closed first, followed by subsequent surfaces after a clean stagger). Re-hovering cancels pending close immediately; pinned/shortcut-opened surfaces never block transient closes.
- **Island Modules, Per-Module Auto-Hide & GPU Abyss Liquid Popup Animations (`AbyssBar.qml`, `AbyssEdgeEditor.qml`, `AbyssLayout.js`, `AbyssBodyHost.qml`, `modules/abyss/looks/AbyssFloatingLiquid.frag(.qsb)`, `AbyssFloatingLiquidPopup.qml`)**:
  - Individual Screen Edge modules (linear, corner-wrapped, or detached **Island Modules** — floating pills and corner bends) can toggle per-module `autoHide` and optional `autoHidePushWindows` directly in **Edit Desktop** (indicated by an `auto_awesome_motion` gallery tile badge). Auto-hidden modules slide out cleanly when idle, glide back on sparse per-module edge hover strips, float over windows by default or reserve `exclusiveZone` on reveal when `autoHidePushWindows` is enabled, and sync immediately with `Alis-Companion`.
  - Popups anchored to **Island Modules** animate via `AbyssFloatingLiquidPopup.qml` + `AbyssFloatingLiquid.frag(.qsb)`, rendering a GPU liquid droplet emergence and re-absorption shader across all four screen edges with zero idle GPU burn (`ShaderEffectSource` capture and shader remain disabled whenever settled at `0.0`/`1.0`, in `performance` quality, in Game Mode, or under software rendering).
  - Paired right-sidebar sub-popups (`dialogBody` paired with `rightPanel`, covering Night Light, Hotspot, Volume, Wi-Fi, Bluetooth, and Events) match Right Sidebar geometry/alignment without header close (`X`) buttons, dismiss cleanly on `Escape` (`dialogBodyEscapeShortcut`), animate via symmetric `InOutCubic` slide motion (`symmetricSlideMotion`), coexist cleanly in 3-panel Edgebar + Right Sidebar + Sub-Popup layouts preserving open-order rules, auto-close in FIFO hover order (`dialogHoverHideTimer`), and let `Alis Files` portal sessions yield Companion cleanly without closing unrelated heavy overlays.
- **Abyss Liquid & Fade Window Open/Close Animations (`defaults/niri/config.d/60-animations.kdl`, `defaults/niri/shaders/{abyss-liquid,fade}-{open,close}.glsl`, `services/NiriService.qml`, `AbyssPerimeter.qml`, `modules/settings/NiriConfig.qml`)**:
  - Niri `window-open` and `window-close` custom GLES2 shaders animate windows emerging from and draining back into the bottom screen edge as auto-themed liquid droplets matching the active Screen Edge surface (`abyss_theme_surface()`) and accent (`abyss_theme_accent()`) colors, synchronized automatically by `NiriService.qml` (`syncLiquidThemeColors()` and `syncOpenScreenWidth()` for `abyss_open_screen_width()`), alongside lightweight 1-texture `fade-{open,close}.glsl` (`160ms`/`140ms` `ease-out-quad`) shaders for Power Saver mode.
  - Selectable across `Standard`, `Fade`, and `Abyss Liquid` in Settings → Display & Windows (`Display & Input` → `Windows & Tiling`, displaying a read-only `Custom` indicator when user-authored KDL shaders are present), with byte-for-byte KDL serialization parity between `scripts/niri-config.py` and `native/alis-native/src/niri.rs`, automatic Power Saver auto-switch to `Fade` + restore to `Persistent.states.niri.savedWindowTransition` on Balanced/Performance (leaving `Custom` and manual `Fade` untouched), and paired with synchronized bottom Screen Edge wave splashes in `AbyssPerimeter.qml` (`liquid.impulse("bottom", ...)` scaled by `NiriService.animationSlowdown`).
- **Unified `Edit Desktop` Mode (`DesktopEditStage`, `AbyssCustomizationDock`, `AbyssEdgeEditor`)**:
  - Combines wallpaper, widget, and Screen Edge layout customization under desktop right-click **Edit Desktop** (with **Change Wallpaper** quick card at the top and **Settings** above **Reload shell** in the desktop context menu). Scales and horizontally centers the miniature desktop (`restX`) surrounded by a top Wallpaper dock, left merged Widgets+Settings vertical dock (smartly dodging Screen Edges), bottom Modules dock, and right Layout dock — each with expand/minimize controls animating via **pure inward edge-slide motion into the desktop**, built-in layout presets (supporting rename, confirmation-gated delete, and Edit Desktop `Esc` unsaved-changes discard confirmation), OSD-dodging edge labels, suppressed Quick Actions popups, and Skeleton Shimmer dock loading.
- **3-Tier Power-Profile Adaptive Animations, Static Layout-Accurate Skeleton Shimmer & Memory-Pressure Type-Cache Eviction (`PowerRenderQuality.js`, `AbyssRenderPolicy.qml`, `Battery.qml`, `AlisLoadingScreen.qml`, `SkeletonLayoutState.qml`, `AbyssBodyHost.qml`, `AbyssSurfaceController.qml`, `AbyssWaveController.qml`, `AbyssPerimeter.qml`)**:
  - `PowerRenderQuality.js` + `AbyssRenderPolicy.qml` resolve three canonical animation tiers driven automatically by AC vs Battery power state (**AC = `Performance`**, **Battery = `Power Saver`**, plus `Balanced`; manual `Low power shell`/`Reduce shell animation` toggles stay retired from Settings):
    - **Power Saver (`power-saver`)**: pure **Fade** (`<= 150–160ms` `OutCubic`) across all shell overlays, Screen Edge modules, Island modules/popups, Dashboard tabs, Edit Stage docks (enter & exit), fullscreen transitions (keeping cached `AbyssField` FBO without shrinking module bumps or double-painting fullscreen OSD/Polkit), Lockscreen/SessionScreen, wallpaper transitions (`WallpaperCrossfader` & `AbyssEditStageFrame`), Companion occlusion/panels (`AquaTalkCloud`, `AquaPocketPane`), fallback plugin hosts (`*Host.qml`), and Niri windows (`fade-{open,close}.glsl`); fading bodies publish `fadeSurface: true` (excluding `editorPreview`) so `AbyssSurfaceController` omits them from `AbyssField` SDF geometry and keeps `surfacesSettled === true`, while **all attached Screen Edge surfaces and inward-stacked Pyramid Screen Edge Popups stay seamlessly connected** to the Screen Edges and to one another (`Geometry.connectedFadeSurface` + `AbyssParticipant.fadeBaseRect`: flush joined edges across every tier, `0px` translucent / `1px` opaque inter-tier seam snapping, peer-aware corner radii, and `fadeBackdropLayer` ordering, keeping floating Island Popups detached), disables `contentCanvas.layer.enabled` FBO allocation and Dashboard drop shadows, keeps a positive frame-0 loading-screen gate (`_coldOpenProgressGate = 0.05` / `0.20`), and defers heavy plugin sub-views (`SrAnalyticsColumn`, `Body3DMetricsPanel`, `MusicHomeGridView`, `AlisFilesInspectorPane`, `Nexus` graph/command-palette loaders) behind `transitionSettled` async `Loader`s + `.qmlc` precompilation.
    - **Balanced (`balanced`)**: balances pure **Fade** (`fadeSurface: true`, flush attached-edge corners, zero SDF/FBO stutter, `_coldOpenProgressGate = 0.05` / `0.20`) on large overlays (`Dashboard`, `Nexus`, `Settings`, standalone plugins; excluding Screen Edge `includeEdgeConnection` / `pyramid` popups), **Slide** on Screen Edge modules, Sidebars, Dock, Screen Edge popups, and Edit Stage, and **Abyss Liquid Morph** on Island Modules/Popups and Niri windows, with configured wallpaper transitions active and idle waves off.
    - **Performance (`performance`)**: preserves all existing animations unchanged (full Slide + SDF liquid connections on large overlays and Screen Edge surfaces, Island Liquid Morph shader, Niri Abyss Liquid windows, reactive idle waves, and configured wallpaper shader transitions).
  - **Static Layout-Accurate Adaptive Skeleton Shimmer (`AlisLoadingScreen.qml`, `SkeletonLayoutState.qml`)**: Replaces spinners and generic placeholder cards with static non-pulsing skeletons revealing content via cross-fade + gentle upward slide across Smart-Fit Dashboard widget geometry, Nexus views/splits/Companion pane, Edit Desktop docks, Exercises Tracker, Local Music, Alis Files, Cheatsheet, and **22 dedicated per-page Settings skeletons** (`setPageAbyssSurface`..`setPageTools`) wired via `settings.qml` & `SettingsPageHost.qml`.
  - Feeds interaction impulses into perimeter wave crests while evicting idle heavy overlay trees after 4 minutes by default (`idleUnloadMs: 240000`) or 6–8 minutes when `Keep panels warm in RAM` is enabled (`warmIdleUnloadMs: 360000` for `aux`/`settings`/`controls`, `480000` for `dashboard`/`nexus`/`files`).
  - `AbyssPerimeter.qml` gates background type-cache precompilation on `_heavyWarmupWithinBudget`, precompiles dynamic plugin sub-views (`AlisFilesInspectorPane`, `SrAnalyticsColumn`, `MusicHomeGridView`, `Body3DMetricsPanel`), destroys `QQmlComponent` wrappers immediately after Qt's `QQmlTypeLoader` writes `.qmlc` bytecode, and sets `_typeCacheEvicted = true` when `MemoryPressureService.pressureExceeded()` triggers.

---

## Core Subsystems & Services

### Screen Edge & Bar Modules (`modules/bar/`, `modules/abyss/bar/`)
- **Workspace Strip (`PacmanWorkspaceStrip.qml` + `Workspaces.qml`)**: Animated Pac-Man (including chase/flee eat-ghost & power-pellet transitions on workspace switches and corner-wrapped strips) & classic workspace indicators synchronized with Niri workspace state and active window focus.
- **Cava Equalizer (`BarCavaEqualizerModule.qml` + `AbyssCornerWrapContent.qml` + `services/deferred/CavaService.qml`)**: Single shared Cava subprocess across all visualizers with **5 per-module styles** (`bars`, `line`, `wave`, `ribbon`, `dots`); renders continuous zero-allocation `Float32Array` Wave & Ribbon Canvas polygons (with static 90° corner spine/baseline caching and cached `CanvasGradient`), folds stereo Left/Right frames symmetrically around the center/corner apex, honors `bar.cava.mirror`, normalizes against `CavaService`'s adaptive `normalizationCeiling`, settles cleanly on silence, and gates animations on `root.visible`.
- **Battery Hardware Telemetry (`services/Battery.qml` + `modules/bar/BatteryPopup.qml` + `BatteryHealthHistoryCard.qml`)**: Reads kernel sysfs `/sys/class/power_supply/<BAT>/uevent` and `charge_control_*_threshold` alongside UPower fallbacks to report accurate live wattage, voltage, remaining/full/design Wh capacity, health/wear percentage, cycle count, cell chemistry, physics-backed ETA fallbacks, charge-limit status, and long-term battery health history charts.
- **Vertical Screen Edge Bar Layout Symmetry (`modules/bar/Resource.qml`, `Resources.qml`, `BatteryIndicator.qml`, `modules/bar/weather/WeatherBar.qml`, `BarStatusIndicators.qml`, `HyprlandXkbIndicator.qml`)**: Left and right vertical Screen Edge bars keep mirrored spacing and centered icons/labels (`Resource.qml` tabular-numeral `tnum` rotated value boxes, `Resources.qml` `rtlLayout` left/right metric gap symmetry, stacked vertical status-icon + glyph + percentage layout in `BatteryIndicator.qml`, centered vertical `WeatherBar.qml` stacks, and `_rotatedAxes` dimension-swapped `HyprlandXkbIndicator.qml` / `BarStatusIndicators.qml` centering).
- **Connected Bar Popups (`modules/bar/StyledPopup.qml`)**: Rehosted directly into Abyss's SDF field when Abyss is active, or rendered via `ConnectedSurfaceAbyssFrame` + `ConnectedSurfaceRevealClip` + `ConnectedSurfaceBodyMask` in classic `ii` mode.
- **Niri Studio & Display Projection (`modules/settings/NiriConfig.qml`, `modules/settings/DisplayProjectionCard.qml`)**: Visual Niri compositor configuration (`Display & Input` page), `Standard` / `Abyss Liquid` window transition selector (with read-only `Custom` indicator), monitor arrangement/projection presets, and live output scale/mode controls inside Settings, with lazy `Loader`-gated `Windows & Tiling` (`_windowsSectionLoaded`) and `Input` (`_inputSectionLoaded`) sub-tabs to keep cold Settings opens fast.
- **Memory Pressure, Lazy FBOs & Cache Discipline (`services/MemoryPressureService.qml`, `services/Translation.qml`, `modules/sessionScreen/SessionScreen.qml`, `modules/wallpaperSelector/WallpaperSkewView.qml`)**: Monitors `/proc/self/maps` JSGCHeap growth, `/proc/self/smaps_rollup` (`Pss_Anon` / `RSS`), and DRM VRAM ratio (with `_qsVramMissBackoffTicks` backoff on `/proc/self/fdinfo` scan misses); coordinates idle GC, budget-gated heavy panel warmup, and on-demand pressure eviction (`Reclaim Now` in Settings → Search & Services). `Translation.qml` keeps only non-identity overrides from `translations/en_US.json`; `SessionScreen.qml` keeps its fullscreen `FastBlur` wallpaper FBO and standalone `sessionLoader` unloaded while closed; and `WallpaperSkewView.qml` persists favourites and color caches via debounced atomic `FileView` (`atomicWrites: true`) writes with directory-creation retry instead of shell forks.

### Process-Isolated Merged Circular Color Picker (`color-picker-worker.qml`, `services/ColorPicker*.qml`)
- Runs one disposable Quickshell worker process per pick (`ColorPickerService.qml`) so Wayland screencopy teardown never touches the long-lived shell process.
- Renders a **circular auto-themed magnifier loupe** (`ColorPickerOverlay.qml`) backed by single-readback region sampling (`ColorPickerSampler.qml`) with a **merged right-half details drawer** (`topBezelArc.flatMix`, `loupeCluster.deckSlideProgress`) that opens via smooth slide animation with straightened text lines aligned to the circle text, **HEX code integrated directly inside the top active color swatch** with contrasting ink, and a **persistent Recent colors strip** retaining past picks across sessions.
- **Controls & Shortcuts**:
  - `Left-Click` / `Enter` / `Space`: pick & copy active color (`native-dispatch clipboard` + `clipboard-store` sync).
  - `Right-Click` (or `L`): lock current pixel and slide open the merged details drawer; `Right-Click` again unlocks and collapses it.
  - `Esc`: when locked, exits Lock mode and closes the drawer; press `Esc` again when unlocked to close the Color Picker.
  - `Scroll Wheel` / `+` / `-`: adjust magnification (`5×`–`19×`).
  - `Tab` / `F`: cycle output format (`HEX` / `RGB` / `HSL` / `OKLCH` / `HSV`).
  - `A`: cycle sample averaging (`1px` / `3×3` / `5×5`); `G`: toggle pixel grid overlay.
  - `1`–`5`: pick one of the 5 live harmony swatches; `6`–`0`: recall up to 5 recent colors.
  - `Arrow Keys` (`Shift + Arrow` for `10px`): pixel-accurate reticle stepping.

### Dashboard, Overview, Capture, Lockscreen, Calendar/Weather & Anti-Flashbang (`modules/dashboard/`, `modules/overview/`, `modules/regionSelector/`)
- **Dashboard (`modules/dashboard/`)**: 4-column Smart-Fit freeform widget grid (default-tab-first synchronous load; retired `Agenda` module replaced cleanly by unified `To-Do ≡ planner Events`) and user-managed **Custom Tabs**. Optional `Alis-Intergration` built-in and optional workspace apps (**Planner**, **Nexus**, **Local Music**, **Spaced Repetition**, **Exercises Tracker**, **Alis Files**, **Tailscale**, **TLP**, **ThinkFan**) run independently with System Tray support and zero header `Close & Free RAM` buttons.
- **Workspace Overview & Search Launcher (`modules/overview/`)**: All workspace previews appear simultaneously and keep Overview open on empty workspace clicks (`keepOverviewOpenOnWindowClick`), while `SearchWidget.qml` tracks app frecency, arithmetic, and Nexus quick notes.
- **Region Selection (`modules/regionSelector/`)**: Full-screen `Super+Shift+S` capture (`Screenshot` + `Rect` default, `Recording` with `10 MB` & `20 MB` Upload compression presets, `OCR`) with auto-hiding compact toolbar and inline capture annotation editor.
- **Clipboard, Calendar Year Progress & Weather (`modules/clipboard/`, `modules/bar/`, `modules/sidebarRight/weather/`)**: Clipboard text cards use the same stepped surface background as images with hover/focus sliding Pin & Delete controls (`ClipboardPanel.qml`); Calendar popup renders compact event cards, even dividers, and inline-`%` `CalendarYearProgress.qml` directly on the Calendar background (zero circle ring, year label, `Q4`, days-left, hover tooltip, or separate card background); Detailed & Orbital Weather (`WeatherDetailWidget.qml`) avoid generic progress-line bars alongside modern non-plain-text Left Sidebar **News** (`NewsView.qml`); Pre-emptive Anti-Flashbang (`services/Brightness.qml`, `antiFlashbangPolicy.js`) drops bright screen spikes instantly before flash impacts eyes and pauses flash on enable/capture.
- **Lockscreen, Session, Settings IA & Retired Surfaces (`modules/lock/`, `modules/sessionScreen/`, `modules/settings/`)**: Lockscreen renders a completely borderless wallpaper with centered password bar, zero bars inside wallpaper, and decoupled `LockMediaWidget.qml`; redesigned `SessionScreen.qml` keeps its fullscreen FBO unloaded while closed; Settings exposes **`scheme-gradient`** (`Gradient`), Integrations **Built-in Plugins** | **Optional Plugins** with sole `<- Integrations` back button (`IntegrationsConfig.qml`), Right Sidebar default tab (`sidebar.right.defaultTab` in `SidebarsConfig.qml`), and keeps retired `Toggle Quick Settings`, `Toggle Tiling Overlay`, `Agenda`, Material scalloped shapes, `Panel Style`, `Popups & OSD`, and manual `Low power shell`/`Reduce shell animation` controls removed.
- **Left & Right Sidebars (`modules/sidebarLeft/`, `modules/sidebarRight/`)**: Left Sidebar hosts `Intelligence` (AI / `Alis-Companion`), `Translator` (with optional neural Listen/TTS playback via `en-US-AvaMultilingualNeural`), `Tools`, and `News`; Right Sidebar hosts Quick Settings (**Quick Toggles** grid with its sole in-place **Reorder** rail), audio/brightness sliders, calendar, and notifications.
- **Interactive Cheatsheet & Keybinds (`modules/cheatsheet/`)**: Hosts the interactive **Niri Keybinds** viewer/editor/recorder (replacing the retired Settings `Shortcuts` page at slot `9`, reachable via `Super+/` or 1-click Settings Search action jump) alongside a searchable, 9-category palette-memoized **Periodic Table of Elements**.
- **Lock Surfaces, Unified Nexus Storage & Core Security/QOL Hardening (`modules/lock/LockContext.qml`, `LockSurface.qml`, `modules/common/functions/MarkdownUtils.js`, `modules/sidebarLeft/aiChat/AiMessage.qml`, `services/Events.qml`, `services/Notepad.qml`, `services/Todo.qml`, `services/ScreenTime.qml`)**: Consolidate grouped container `DropShadow` FBOs (`<= 6` per lock screen), abort stale or timed-out PAM sessions cleanly in `LockContext`, and re-arm `LockSurface` focus retries on every lock cycle. `MarkdownUtils.js` + `NotificationUtils.qml` provide XSS-escaped Markdown rendering, interactive checkbox toggling, and structured event notification bodies; `Events.qml` and `Notepad.qml` consolidate storage inside `<nexusVault>/.nexus/db/` with one-time legacy migration while `Events.qml` preserves in-memory events on unreadable file errors (`ready = false` + `errorMessage`), `Todo.qml` runs on the Nexus backend, and `ScreenTime.qml` aggregates 7-day daily series for Edgebar Activity; `AiMessage.qml` preserves multi-block edits, syntax highlighting, `Ctrl+S` save, and delegate `segmentContent` bindings; `services/ai/AiHttpErrorHelper.js` extracts actionable provider/LM Studio HTTP errors; `CustomThemeEditor` sanitizes leading-dot/dash theme names, `AbyssCustomizationDock` enforces WCAG `>= 5.0` badge contrast, `BluetoothDialog` guards null/undefined device names; and Qt6 `list<T>` consumers (`TimerService`, `WorldClock`, `TrayService`, `SidebarLayoutEditor`, `ShellLayoutController`, `GlobalStates`, `NiriConfig`) normalize QML list objects via `Array.from()`.

### Production Rust Native Backend (`native/`)
The `native/` Rust workspace provides the default production backend via `scripts/native-dispatch` (replacing external single-purpose Wayland/desktop CLI tools with unified native binaries):
- **`alis-native`**: Wayland screencopy (`screencopy`), Wayland clipboard & SQLite clipboard history (`clipboard`, `clipboard-store`), backlight control (`backlight`), gamma/night-light (`gamma`), idle tracking (`idle`), audio spectrum & microphone meter (`audio-spectrum`, `mic-meter`), overflow-safe calculator & radix formatter (`calc`, using `i128::unsigned_abs()`), translation (`translate`), nested-block-safe Niri KDL & liquid shader config management (`niri.rs`, parity with `scripts/niri-config.py`), image/thumbnail/region accelerators (`thumbgen`, `image`, `find-regions`, `cover-colors`), plugin scanning, and system telemetry (`telemetry`).
- **`alis-theme`**: Wallpaper dominant color & K-means color-tag extraction, Material palette generation, and UTF-8-safe native editor/terminal/Cava/GTK/Qt theme syncing (`editors.rs`, `template.rs`, `colortags.rs`).
- **`alis-inputd`**: Input/hotkey, virtual typing/paste (`input-type`, `input-key`, `input-paste`), and lock-key helper daemon.
- **Shared Crates (`native/crates/`)**: `alis-dbus`, `alis-protocol`, and `alis-wayland`.
- **Optional Plugin Daemons**: `alis-mpdd` (persistent MPD IPC daemon + built-in MPRIS bridge) is owned and compiled separately by the optional `local_music` plugin in `Alis-Intergration`.

---

## Directory Structure

```text
shell.qml                     # Root entry — loads services, selects panel family
ShellAbyssPanels.qml          # Abyss Perimeter Liquid Shell family (sole active family)
ShellIiPanels.qml             # Shared Material substrate loader
GlobalStates.qml              # Runtime UI & cross-surface coordination state
FamilyTransitionOverlay.qml   # Transition overlay
color-picker-worker.qml       # Disposable process-isolated circular Color Picker worker
settings.qml                  # Standalone Settings window
welcome.qml                   # First-run wizard
killDialog.qml                # Process kill confirmation

modules/
├── common/                   # Shared infrastructure
│   ├── Appearance.qml        # Material-clamped visual tokens
│   ├── Config.qml            # Central JsonAdapter config schema
│   ├── functions/            # ColorUtils (tonalStep, WCAG), MarkdownUtils, NotificationUtils, PopupFocus, FileUtils, StringUtils
│   ├── perimeter/            # Connected Perimeter core substrate
│   └── widgets/              # Reusable widgets + qmldir
├── abyss/                    # Single-SDF perimeter, Pyramid v2, Island Modules, FIFO close, Edit Stage
│   ├── critical/             # Critical Abyss lock/polkit/OSD composition (ShellAbyssCriticalPanels.qml)
│   ├── looks/                # AbyssStyle, AbyssGeometry, AbyssBodyPlacement, AbyssField.frag(.qsb), AbyssFloatingLiquid.frag(.qsb), AbyssFloatingLiquidPopup
│   ├── bar/                  # Five embedded Screen Edge module zones
│   ├── content/              # Demand-loaded native overlay bodies
│   └── settings/             # URL-loaded Abyss Style & output configuration
├── bar/                      # Shared bar widgets (BarCavaEqualizerModule, BatteryIndicator/Popup, Resources, WeatherBar, StyledPopup, Clock, Tray)
├── background/               # Per-output desktop surface, wallpaper renderer, desktop items/widgets
├── cheatsheet/               # Interactive Niri Keybinds editor/recorder & Periodic Table of Elements
├── dashboard/                # Smart-Fit Dashboard widget grid, Custom Tabs (Planner moved to Alis-Intergration; Agenda retired)
├── mediaControls/            # BarMediaPopup, EqualizerPanel (10-band EQ DSP canvas)
├── regionSelector/           # Screenshot, Recording, OCR & inline capture editor
├── recordingOsd/             # Embedded Recording controls (hosted by AbyssRecordingBody)
├── sessionScreen/            # Lazy-loaded Session/Power overlay (unloads FastBlur FBO while closed)
├── sidebarLeft/              # Intelligence (AI/Companion), Translator, Tools, News
├── sidebarRight/             # Quick Settings, Calendar, Notifications
├── settings/                 # Compact iRiS-guided Settings pages + SettingsPageRegistry (About at slot 40)
├── dock/                     # Shared Dock components (DockApps, DockButton; legacy ii Dock compatibility) & AppSearch identity resolution
├── overview/                 # Workspace overview + app/action/math search
└── wallpaperSelector/        # Wallpaper picker (Grid & Coverflow with Vim h/j/k/l, auto-baked favorites & atomic FileView caches)

native/                       # Production Rust workspace (alis-native, alis-inputd, alis-theme)
services/                     # Runtime singletons (+ SkeletonLayoutState, ColorPicker{Overlay,Sampler,Service}, antiFlashbangPolicy.js, ai/AiHttpErrorHelper.js, AlisCompanion, AlisIntergration, deferred/)
scripts/                      # CLI (`alis`), theming (incl. LM Studio CDP module), setup recipes, silent regression validators
sdata/                        # Install/update lifecycle and append-only migrations
defaults/                     # Shipped defaults, Niri configs & liquid window shaders (`defaults/niri/shaders/`), Widget SDK
translations/                 # Canonical en_US shell UI catalog + validators
patches/                      # Local Quickshell stability patches
assets/                       # Custom SVG icons (including alis-nexus.svg), pacman pill SVG, wallpapers, systemd unit
```

---

## Config System & Tonal Surface Hierarchy

| Aspect | Details |
|--------|---------|
| Schema | `modules/common/Config.qml` — `JsonAdapter` |
| Defaults | `defaults/config.json` |
| User file | `~/.config/alis-framework/alis/config.json` (compatibility symlink `~/.config/alis -> alis-framework/alis`, with automatic migration from legacy `~/.config/illogical-impulse/config.json`) |
| Read / Write | `Config.options.path.to.key` / `Config.setNestedValue("path.to.key", value)` |
| Ready gate | `Config.ready` (hot reload `watchChanges: true`, 50 ms debounce) |

When adding a live config key, update together: `modules/common/Config.qml`, all consumers, owning Settings UI, and `defaults/config.json` (only if fresh-install default differs). Unknown/stale JSON keys must never recreate retired surfaces. `Config.qml` enforces type-safe string/boolean/number coercion in `setNestedValue`, normalizes legacy alias keys consistently across `options`, `_jsonMirror`, `getNestedValue`, and `hasPersistedKey`, and intentionally keeps `customWidgetData` persistence outside `JsonAdapter` to avoid VME teardown crashes.

### Tonal Surface Layering
All Material/Abyss UI surfaces follow a strict stepped solid tonal hierarchy anchored on `Appearance.colors.colLayer0Base` / `colLayer1Base` (matching Home Dashboard `DashCard`):
- Primary container takes the auto-themed base surface (`colLayer0Base` / `colLayer1Base`).
- Nested cards, metric tiles, and controls step gently via `ColorUtils.tonalStep(base, dir * 0.020..0.044, satBoost)` (~2.0%–2.2% HSL lightness per tier; lightening while headroom exists and gently deepening when `hslLightness > 0.86`).
- Zero per-box decorative `Gradient` fills and zero flat neutral-gray washes; active toggle pills guarantee explicit `colBackgroundToggled` + WCAG `>= 5.0` contrast, centered icon+text alignment, and `Text.CurveRendering` for `MaterialSymbol`.
- **Auto-themed text inputs**: Every QML `TextField`, `TextInput`, `TextArea`, and `TextEdit` binds `selectionColor`, `selectedTextColor`, and (when applicable) `placeholderTextColor` to paired Alis auto-theming tokens (`colPrimaryContainer`/`colOnPrimaryContainer` or `colSecondaryContainer`/`colOnSecondaryContainer` and `colSubtext` / `settledColors.*`, enforced by `scripts/test-ui-button-centering-and-tonal-contract.py`), mirrored in native GTK4 plugins via `theme.rs` selection selectors (`@define-color theme_selected_{bg,fg}_color`, `entry`/`searchentry`/`spinbutton`/`textview`/`label` `> selection` & `:focus-within`, and `caret-color`).

---

## Key Singletons

| Singleton | Domain |
|-----------|--------|
| `Config` | Shell-wide typed config persistence |
| `Appearance` | Material-clamped visual tokens & motion timings |
| `Translation` | English-only shell UI lookup with non-identity override map over `translations/en_US.json` |
| `GlobalStates` | Cross-panel visibility, output routing & focus leases |
| `DevNavigation` | Development-only semantic navigation (`alis dev ...`) |
| `NiriService` / `CompositorService` | Niri IPC, workspaces, windows & compositor detection |
| `Audio` / `MprisController` | PipeWire mixer, active playback tracking & MPRIS duration/seek sync |
| `Battery` | Kernel sysfs `uevent` + UPower hardware telemetry & charge limits |
| `ColorPickerService` | Disposable circular color picker worker orchestration & clipboard sync |
| `AppSearch` / `IconThemeService` | Fuzzy app search, window identity remapping (including `alis-nexus`), icon lookup |
| `Wallpapers` / `MaterialThemeLoader` | Wallpaper transitions, previews & auto-theme generation |
| `Weather` / `Network` / `DateTime` | Polling services with coarse tick discipline |
| `TimerService` | Exact-tick Pomodoro, Countdown & Stopwatch using millisecond deadlines, phase-aligned `secondBoundaryTimer`, `SystemClock` catch-up, Qt6 `list<T>` stopwatch laps & midnight rollover via `DateTime.todayDate` |
| `DesktopItems` / `DesktopWidgetLayout` | Per-output desktop items and grid layout persistence |
| `LyricsService` | Synchronized media lyrics |
| `MemoryPressureService` | JSGCHeap / `Pss_Anon` / VRAM pressure monitoring, idle GC & pressure eviction |
| `AlisCompanion` | Optional [Alis-Companion](https://github.com/llocphann/Alis-Companion) Host API 1 loader |
| `AlisIntergration` | Optional [Alis-Intergration](https://github.com/llocphann/Alis-Intergration) Host API 1 loader (`tlp`, `thinkfan`, `nexus`, `spaced_repetition`, `exercises_tracker`, `alis_files`, `local_music`, `planner`, `tailscale`) |
| `SpacedRepetition` | Optional proxy delegating to `Alis-Intergration`'s `spaced_repetition` plugin |

---

## Classic Bar, Dock & Settings Compatibility

- **Classic Bar (`modules/bar/`)**: Sole `ii`-family Bar runtime supporting top/bottom/left/right placement and one structural Hug surface (`bar.cornerStyle` and `bar.showBackground` normalize at startup). `modules/settings/BarConfig.qml` colocates Bar and Screen Edge controls.
- **Dock (`modules/abyss/content/AbyssDockContent.qml`, `modules/dock/`)**: Runs as configurable Abyss Dock module instances with per-instance settings and pinned applications managed in Edit Desktop (retaining legacy `modules/dock/Dock.qml` `ii` compatibility, with `SettingsPageRegistry.qml` normalizing legacy persisted `dock.style` values to `panel`). `AppSearch.resolveWindowIdentity(toplevel)` remaps Quickshell-hosted `"Alis Nexus"` floating windows to `"alis-nexus"` so the Dock displays `assets/icons/alis-nexus.svg`.
- **Settings IA & Compatibility (`SettingsPageRegistry.qml`, `SettingsPageRegistryData.qml`)**: Places **About** (`modules/settings/AboutConfig.qml`) at slot **40** under **System & Power** (`[1, 7, 40]`, using dynamic `pages.length` arrangement), preserves hidden compatibility slots for retired page indices (e.g., retired `Shortcuts` index **9** opens the interactive Cheatsheet Keybinds popup, and historical TLP index **28** redirects to **System**), normalizes `language.ui` to canonical `en_US`, and exposes 1-click Search Action jumps (`keybinds`, `abyss-layout`) across Overlay, Focus, and standalone Settings hosts.

---

## IPC System

Handlers register with `IpcHandler { target: "name" }` and are invoked via:

```text
alis <target> <function> [args]
```

The always-instantiated `dev` target exposes `list()`, `open(destination)`, `close()`, and `current()`. All IPC functions declare explicit return types. `taskview` remains a live route mapped to Overview/task-view.

---

## Theming Pipeline

```text
wallpaper image → alis-theme (Rust) / generate_colors_material.py → colors.json → MaterialThemeLoader → Appearance tokens → UI + external apps
```

`scripts/colors/applycolor.sh`, modular targets under `scripts/colors/modules/`, and `alis-theme` synchronize GTK, Qt, terminals, Zed, VS Code, Cava, Spotify, Discord/Vesktop, and **LM Studio** alongside shell surfaces. LM Studio auto-theming (`scripts/colors/modules/85-lm-studio.sh`, target manifest `scripts/colors/targets/lm-studio.json`) generates Material You RGB-triplet CSS, maintains a desktop launcher wrapper (`scripts/colors/lm-studio-launch.sh`) for loopback CDP (`127.0.0.1:9224`), and hot-reloads CSS into running LM Studio windows via `scripts/colors/lm-studio-css-inject.py` (stdlib RFC 6455 WebSocket CDP). Separately, `services/NiriService.qml` (`syncLiquidThemeColors()` / `syncOpenScreenWidth()` via `native-dispatch niri set animations ...`, backed by `native/alis-native/src/niri.rs` and `scripts/niri-config.py`) synchronizes Niri's `Abyss Liquid` window transition shaders (`abyss_theme_surface()`, `abyss_theme_accent()`, and `abyss_open_screen_width()`) with the active shell palette. Names such as `m3primary` / `m3surface` are Material color-token identifiers, not a retired Bar renderer.

---

## Distribution, Migrations & Daily Development

```bash
git clone https://github.com/llocphann/Alis.git
cd Alis
./setup install
```

- **Repo-sync install**: `./setup install` syncs into `~/.config/quickshell/alis/`.
- **Package-managed install**: `make install` installs into `/usr/local/share/quickshell/alis/` by default (`PREFIX=/usr` installs into `/usr/share/quickshell/alis/`).
- **Migrations (`sdata/migrations/`)**: Append-only and idempotent; never rename, reorder, or delete existing migrations. `sdata/migrations/065-alis-framework-state-unification.sh` + `scripts/lib/migrate-state-framework.py` and `sdata/migrations/066-alis-framework-xdg-unification.sh` + `scripts/lib/migrate-xdg-framework.py` consolidate Alis-Framework config, data, cache, and runtime state under `$XDG_{CONFIG,DATA,CACHE,STATE}_HOME/alis-framework/{alis,alis-companion,alis-intergration}/` (resolved centrally via `scripts/lib/config-path.sh` and `scripts/lib/state-paths.sh`). Compatibility symlinks are maintained only at `~/.config/alis -> alis-framework/alis`, `~/.config/alis-companion -> alis-framework/alis-companion`, `~/.local/share/alis -> alis-framework/alis` (preserving open AppImage inodes), and `~/.local/state/quickshell/user/generated -> ../../alis-framework/alis/generated`, while keeping `~/.local/share/alis-{companion,intergration}` symlink-free for installer security. Stage 2 also relocates `~/.local/state/alis-framework/alis/.venv/`, `$XDG_STATE_HOME/alis-framework/alis-intergration/nexus/history/`, and Cargo target directories into `$XDG_CACHE_HOME/alis-framework/`, isolates OAuth `clientSecret` and clipboard pins into `0o600` files outside `config.json`, leaves system-mandated `~/.config/quickshell/alis/`, `~/.config/systemd/user/alis.service`, `~/.cache/quickshell/`, `~/.local/share/{applications,dbus-1,xdg-desktop-portal}`, and `~/.local/bin/` untouched, and preserves the user Obsidian/Nexus Vault (`.nexus/db/`) untouched.
- **Service management & log diagnostics**: Alis runs supervised under `alis.service` (`systemd --user`). Use `alis restart`, `alis logs` (including `--since-restart --diagnose`, `--fail-on-error`, `--hide-noise`), `alis status`, `alis doctor`, and `alis settings` — never run raw `qs kill -c alis` / `qs -c alis`. `scripts/lib/alis-logs.py` enforces bounded timeouts on `systemctl` / `journalctl` / `qs log` calls and provides structured triage hints (including `ShaderEffect` uniform-block / `.qsb` mismatch diagnostics). After restarting the service or syncing live files, verify `alis logs --since-restart --diagnose --fail-on-error` reports `0 ACTIONABLE` issues.
- **Silent verification & script hygiene**: Automated tests and stutter checks run via `bash scripts/validate-maintainer-local.sh` and offscreen/isolated harnesses (`env -u WAYLAND_DISPLAY -u DISPLAY QT_QPA_PLATFORM=offscreen ...`) without stealing desktop focus, while periodically pruning dead-target or superseded test scripts under `scripts/`.

---

## Connected Perimeter Status

Material connected presentation retains its existing ownership boundary:

- **Connected popup presentation is active by default** for bar popups through `StyledPopup.qml`. `ConnectedSurfaceGeometry` and `ConnectedSurfaceRevealClip` retain the slide-only lifecycle, while `ConnectedSurfaceAbyssFrame` renders the exact Abyss SDF union in the Overlay window using Top-layer Bar/Screen Edge owner records without repainting those owners. `ConnectedSurfaceBodyMask` keeps compositor input on the revealed rounded body only. Legacy `ConnectedSurfaceFrame` / `ConnectedSurfaceMask` remain available for non-cutover shared surfaces; they are no longer the `StyledPopup` renderer.
- **Retired `iiPerimeter` composition remains absent.** Abyss is an independent family with its own output-local renderer, not a reactivation of that cutover. Material ScreenEdges keeps the same locked `FrameWindow` ownership, rounded workspace opening, Bar-owned inset rules, and reservation windows; its healthy paint backend is the texture-free `ScreenEdgeField` analytic SDF, with the former Shape/MultiEffect renderer retained only as a lazy shader-error fallback.

---

## Surface Ownership & Copy Contracts

The sections below document invariant shell ownership, copy brevity, and equalizer boundaries verified by automated repository checks.

### Settings Copy & Surface Ownership

- **Settings copy stays terse.** Section descriptions, helper lines, and control subtitles use only a few words or one short clause. Do not add paragraph-length explanation blocks inside Settings views.
- **Settings base surface has one owner.** Root window chrome and navigation rail ownership stay centralized so embedded and standalone Settings panes remain consistent.

### 2.1 Locked ownership contract — single Caelestia-style inverted frame

- In normal shell operation, Abyss renders the inverted corner/edge frame around the desktop while Normal Bar mode owns only the Bar body and active dock pills without duplicating peripheral backdrop layers.
- `scripts/test-shell-surface-contracts.py` is the regression gate guarding surface ownership, exclusive layer interactions, and edge anchoring.

## Equalizer implementation status

### Implemented

- `EqualizerService.qml` provides the Phase 1 backend/service contract and is disabled by default.

### Stabilizing

- Dashboard EQ preset visualization and per-preset EasyEffects synchronization hardening.

### Planned

- Live spectrum DSP feedback loops, custom curve persistence upgrades, and extended Sink profile routing remain planned/deferred rather than current release prerequisites.
