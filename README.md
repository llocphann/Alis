<div align="center">

# Alis

**A Wayland desktop shell built on Quickshell, Niri, and Rust — centered on the single-SDF Abyss Overlay perimeter.**

*Developed on a ThinkPad T14 Gen 4 (Arch Linux / Niri).*

[![Last Commit](https://img.shields.io/github/last-commit/llocphann/Alis?style=for-the-badge&label=LAST%20COMMIT&labelColor=1e202b&color=8ad7eb&logo=git&logoColor=cad3f5)](https://github.com/llocphann/Alis/commits)
[![Stars](https://img.shields.io/github/stars/llocphann/Alis?style=for-the-badge&label=STARS&labelColor=1e202b&color=86dbd7&logo=starship&logoColor=cad3f5)](https://github.com/llocphann/Alis/stargazers)
[![Repo Size](https://img.shields.io/github/repo-size/llocphann/Alis?style=for-the-badge&label=SIZE&labelColor=1e202b&color=86dbce&logo=files&logoColor=cad3f5)](https://github.com/llocphann/Alis)
[![License](https://img.shields.io/github/license/llocphann/Alis?style=for-the-badge&label=LICENSE&labelColor=1e202b&color=86dbc0&logo=gnu&logoColor=cad3f5)](LICENSE)

[Highlights](#highlights) · [Visual Showcase](#visual-showcase) · [Ecosystem](#ecosystem-repositories) · [Quick Start](#quick-start) · [Inspirations & Documentation](#inspirations--documentation) · [Star History](#star-history)

</div>

---

## Highlights

| Area | Capabilities |
| :--- | :--- |
| **Abyss Overlay Perimeter (`modules/abyss/`)** | Single-SDF inverted Screen Edge frame where Top Bar groups, per-module **Auto-Hide** (with optional window push), 5-style **Cava** visualizers (`Bars`, `Line`, `Wave`, `Ribbon`, `Dots` with smooth sliding reveal), directional animated **Pac-Man** workspaces, **Hourglass Timers** (`Turned`, `Matrix`, `Square`) with quick presets/input, corner-snapped Edgebars (`notesTimers`, `notificationActivity`), zero-flash popouts, sidebars, and the 3-Edge **Desktop Edit Stage** weld into one continuous surface. |
| **Overlay, Window & Waffle Modes** | Switch seamlessly between Screen-Edge-welded **Overlay Mode** and standalone floating **Window Mode** across Dashboard and Settings, or use the alternative **Waffle** (Windows 11-inspired) and **ii** panel families. |
| **Material Tonal Surface System** | Uses unified Material palette tokens (`Appearance.globalStyle` set to `material`) and stepped HSL tonal elevation (`ColorUtils.tonalStep`) across cards, docks, menus, and popups. |
| **Dashboard, Planners & Launcher** | Features a content-aware 2D **Smart Fit** Dashboard layout engine, **Weekly & Yearly Planners**, custom tabs, compact expandable notifications, an inline **Take Screenshot** annotation toolbar, a `/` **Command Palette** launcher with persistent category tabs, **iRiS**-guided compact Settings, and an interactive Niri Keybinds & Periodic Table cheatsheet (`Super + /`). |
| **Rust Native Services (`native/`)** | Custom Rust daemons and tools (`alis-native`, `alis-inputd`, `alis-theme`) handle wallpaper palette extraction, GTK/Qt/terminal/editor/browser theme syncing, Wayland capture/clipboard, and telemetry. |
| **Runtime & Power Discipline** | Targets pinned Quickshell **`v0.3.2`** (`alis-deps`) with local stability patches (`patches/`), adapts idle animations to `power-saver` vs. balanced/performance profiles, evicts heavy idle overlay trees (with an opt-in `Keep panels warm in RAM` toggle), uses VAAPI / bounded threads for recording compression, and supervises runtime logs via [scripts/alis](scripts/alis). |
| **Modular Optional Ecosystem** | Keeps AI companions and workspace/hardware plugins optional and disabled by default in sibling repositories ([Alis-Companion](https://github.com/llocphann/Alis-Companion) and [Alis-Intergration](https://github.com/llocphann/Alis-Intergration)). |

---

## Visual Showcase

### Abyss Overlay Mode Centerpiece

Abyss is Alis's signature Screen Edge architecture: Top Bar clusters, corner-snapped Bottom Edgebars, Quick Settings, Dashboard, Local Music, and Settings all weld directly into a single continuous liquid SDF perimeter rather than floating as disconnected boxes.

| Abyss Overlay · Desktop, Corner Edgebars & Right Sidebar | Abyss · 3-Edge Desktop Edit Stage |
| :---: | :---: |
| ![Abyss Overlay Desktop](assets/screenshots/abyss-overlay-desktop.png) | ![Abyss Desktop Edit Stage](assets/screenshots/abyss-edit-stage.png) |
| Continuous Abyss perimeter with grouped Top Bar modules, Bottom-Left & Bottom-Right corner-snapped Edgebars, and Right Quick Settings welded flush to the screen edge. | Centered miniature desktop framed by external Screen-Edge-welded `Popups & Panels`, `Modules`, and `Screen Edge` customization docks. |

---

### Overlay Mode vs. Window Mode

Alis pairs **Overlay Mode** (surface welded directly into the Abyss Screen Edge frame) with standalone **Window Mode** so you can switch between edge-integrated overlays and independent floating windows at any time.

| Dashboard · Abyss Overlay Mode *(Highlighted)* | Dashboard · Standalone Window Mode |
| :---: | :---: |
| ![Abyss Overlay Dashboard](assets/screenshots/abyss-overlay-dashboard.png) | ![Window Mode Dashboard](assets/screenshots/window-dashboard.png) |
| 4-column Dashboard welded seamlessly into the bottom Abyss Screen Edge with live Media artwork + EQ, GitHub heatmap, System sensors, Calendar, Weather wheel, Notes & To Do. | Same balanced 4-column Dashboard presented as a standalone floating window frame for clear visual comparison against Overlay Mode. |

| Settings · Abyss Overlay Mode *(Highlighted)* | Settings · Standalone Window Mode |
| :---: | :---: |
| ![Abyss Overlay Settings](assets/screenshots/abyss-overlay-settings.png) | ![Window Mode Settings](assets/screenshots/window-settings.png) |
| Screen Edge Overlay Settings (`Abyss & Bar · Surface & Waves`) fused directly with the bottom perimeter and single-column control plates. | Standalone floating Window Mode Settings (`System & Power`), contrasting Overlay perimeter integration. |

---

### Local Music & Alternate Waffle Panel Style

| Sonora-Inspired Local Music · Abyss Overlay | Waffle Panel Family · Centered Taskbar & Start Menu |
| :---: | :---: |
| ![Abyss Overlay Local Music](assets/screenshots/abyss-overlay-music.png) | ![Waffle Panel Style](assets/screenshots/waffle-panel-style.png) |
| Embedded Library sidebar, album cover grid, active playback transport, and synced Lyrics paired with the 10-band Equalizer inside the Abyss Overlay. | Runtime switch to the Windows 11-inspired Waffle taskbar and Start Menu over an unblurred dark abstract wave wallpaper. |

---

## Ecosystem Repositories

| Repository | Branch | Scope (Optional / Default-Off) |
| :--- | :--- | :--- |
| **[Alis](https://github.com/llocphann/Alis)** | `stable` / `dev` | Core desktop shell (`Abyss`, `Waffle`, `ii`), Dashboard, Planners, Capture & Rust daemons |
| **[Alis-Companion](https://github.com/llocphann/Alis-Companion)** | `main` | 6-cast 3D liquid companions (Aqua, Octo, Finn, Moby, Raya, Chomp), 6-tier Wardrobe perks, local-first AI agent, Voice, Nexus RAG & standalone `/swarm` |
| **[Alis-Intergration](https://github.com/llocphann/Alis-Intergration)** | `main` | Local Music (`local_music` + `alis-mpdd`), Alis Files, Obsidian Nexus Vault workspace, CEFR Spaced Repetition, Exercises Tracker, TLP & ThinkFan |

---

## Quick Start

> Developed on a **ThinkPad T14 Gen 4 (Arch Linux / Niri)**.

### Prerequisites

- **Compositor:** `niri` (Wayland session)
- **Runtime:** Pinned Quickshell (`v0.3.2` via `alis-deps`)
- **Toolchain:** `rust` / `cargo`, `python3`, `fish`, `git`

### Install & Service Commands

```bash
git clone https://github.com/llocphann/Alis.git
cd Alis
./setup install
```

Manage the supervised user service and live logs:

```bash
systemctl --user status alis.service
alis restart
alis logs --since-restart --diagnose
```

### Default Keybindings

| Shortcut | Action |
| :--- | :--- |
| `Super + Space` | App & command launcher |
| `Super + W` | Wallpaper & theme picker |
| `Super + G` | Overview / Workspace switcher |
| `Super + Shift + S` | Screenshot, Recording & OCR region tool |
| `Super + E` | File manager |
| `Super + ,` | Settings |
| `Super + /` | Keyboard & cheatsheet popup |

---

## Inspirations & Documentation

Alis draws design and architecture inspiration from several open desktop projects and concepts:

- **Design & UX Inspirations:** **Caelestia** (single-SDF inverted Screen Edge frame and connected edge popouts), **Dux** (spatial panel hierarchy and clean card rhythm), **Serpantinum** (tonal layered surfaces and compact visual restraint), **Sonora** (Local Music library and queue/lyrics composition), and **iRiS** (guided Settings home and single-column plates).

Repository guides:
- [ARCHITECTURE.md](ARCHITECTURE.md) — Panel families, singletons, theming pipeline, IPC targets, and surface contracts
- [STRUCTURE.md](STRUCTURE.md) — Codebase directory guide and conventions
- [CONTRIBUTING.md](CONTRIBUTING.md) — Branch model (`dev` / `stable`), Git hooks, development workflow, and checks
- [CHANGELOG.md](CHANGELOG.md) — Change history

---

## Star History

<a href="https://www.star-history.com/#llocphann/Alis&Date">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="https://api.star-history.com/svg?repos=llocphann/Alis&type=Date&theme=dark" />
    <source media="(prefers-color-scheme: light)" srcset="https://api.star-history.com/svg?repos=llocphann/Alis&type=Date" />
    <img alt="Star History Chart" src="https://api.star-history.com/svg?repos=llocphann/Alis&type=Date" />
  </picture>
</a>

---

## License

Licensed under **GPL-3.0**. See [LICENSE](LICENSE).
