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

- **Abyss Perimeter** — Single-SDF Screen Edge frame with layout presets (`Main`, `Caelestia`), per-module auto-hide, 5-style Cava, Pac-Man workspaces, Hourglass Timers, and 3-Edge Edit Stage.
- **Modes & Families** — Overlay and Window modes for Settings/integrations, plus runtime-switchable **Waffle** panel family.
- **Dashboard & Planners** — Default-tab-first fast Dashboard, multi-slot Weekly/Yearly Planners with hover-scroll time pills & duplicate merge prompts, compact notifications, `/` Command Palette, inline screenshot editor, and interactive Keybinds cheatsheet.
- **Material Tonal Surfaces** — Stepped HSL surface layers (`ColorUtils.tonalStep`) and crisp curve-rendered Material Symbols.
- **Rust Backends & Power Discipline** — Native daemons (`alis-native`, `alis-inputd`, `alis-theme`), pinned Quickshell `v0.3.2`, power-profile animations, and idle RAM eviction.
- **Optional Ecosystem** — Default-off [Alis-Companion](https://github.com/llocphann/Alis-Companion) and [Alis-Intergration](https://github.com/llocphann/Alis-Intergration) add-on repos.

---

## Visual Showcase

| Abyss · Main Preset | Abyss · Caelestia Preset |
| :---: | :---: |
| ![Abyss Main Preset](assets/screenshots/abyss-overlay-desktop.png) | ![Abyss Caelestia Preset](assets/screenshots/abyss-preset-caelestia.png) |

| Dashboard · Smart Fit | 3-Edge Edit Stage |
| :---: | :---: |
| ![Dashboard Smart Fit](assets/screenshots/abyss-overlay-dashboard.png) | ![Abyss Edit Stage](assets/screenshots/abyss-edit-stage.png) |

| Weekly Planner · Multi-Slot & Merge | Yearly Planner · Calendar & Milestones |
| :---: | :---: |
| ![Weekly Planner](assets/screenshots/abyss-weekly-planner.png) | ![Yearly Planner](assets/screenshots/abyss-yearly-planner.png) |

| Settings · Overlay Mode | Settings · Window Mode |
| :---: | :---: |
| ![Settings Overlay Mode](assets/screenshots/abyss-overlay-settings.png) | ![Settings Window Mode](assets/screenshots/window-settings.png) |

| Local Music | Waffle Panel Family |
| :---: | :---: |
| ![Local Music](assets/screenshots/abyss-overlay-music.png) | ![Waffle Panel Family](assets/screenshots/waffle-panel-style.png) |

---

## Ecosystem Repositories

| Repository | Branch | Scope (Optional / Default-Off) |
| :--- | :--- | :--- |
| **[Alis](https://github.com/llocphann/Alis)** | `stable` / `dev` | Core desktop shell (`Abyss`, `Waffle`, `ii`), Dashboard, Planners, Capture & Rust daemons |
| **[Alis-Companion](https://github.com/llocphann/Alis-Companion)** | `main` | 6-cast 3D liquid companions, 6-tier Wardrobe, local-first AI agent, Voice, Nexus RAG & standalone `/swarm` |
| **[Alis-Intergration](https://github.com/llocphann/Alis-Intergration)** | `main` | Local Music (`alis-mpdd`), Alis Files, Obsidian Nexus workspace, Spaced Repetition, Exercises Tracker, TLP & ThinkFan |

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

```bash
systemctl --user status alis.service
alis restart
alis logs --since-restart --diagnose
```

### Default Keybindings

| Shortcut | Action |
| :--- | :--- |
| `Super + Space` | App & command launcher |
| `Super + Tab` | Niri Overview / Workspace switcher |
| `Ctrl + Alt + T` | Wallpaper & theme picker |
| `Super + Shift + S` | Screenshot region (or `Ctrl + Shift + S` for Snip menu) |
| `Super + E` | File manager |
| `Super + ,` | Settings |
| `Super + /` | Keyboard & cheatsheet popup |

---

## Inspirations & Documentation

| Project | Area | Inspired Elements |
| :--- | :--- | :--- |
| **Caelestia** | Screen Edge Frame | Single-SDF inverted perimeter and connected edge popouts |
| **Dux** | Spatial Layout | Panel hierarchy and balanced card rhythm |
| **Serpantinum** | Surface System | Stepped tonal elevation and compact visual restraint |
| **Sonora** | Local Music | Library sidebar, album grid, and stacked lyrics + EQ |
| **iRiS** | Settings UI | Guided home layout and single-column control plates |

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
