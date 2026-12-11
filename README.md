<div align="center">

# Alis

**A Wayland desktop shell built on Quickshell, Niri, and Rust — centered on the single-SDF Abyss Overlay perimeter.**

*Developed on a ThinkPad T14 Gen 4 (Arch Linux / Niri).*

[![Last Commit](https://img.shields.io/github/last-commit/llocphann/Alis?style=for-the-badge&label=LAST%20COMMIT&labelColor=1e202b&color=8ad7eb&logo=git&logoColor=cad3f5)](https://github.com/llocphann/Alis/commits)
[![Stars](https://img.shields.io/github/stars/llocphann/Alis?style=for-the-badge&label=STARS&labelColor=1e202b&color=86dbd7&logo=starship&logoColor=cad3f5)](https://github.com/llocphann/Alis/stargazers)
[![Repo Size](https://img.shields.io/github/repo-size/llocphann/Alis?style=for-the-badge&label=SIZE&labelColor=1e202b&color=86dbce&logo=files&logoColor=cad3f5)](https://github.com/llocphann/Alis)
[![License](https://img.shields.io/github/license/llocphann/Alis?style=for-the-badge&label=LICENSE&labelColor=1e202b&color=86dbc0&logo=gnu&logoColor=cad3f5)](LICENSE)

[Visual Showcase](#visual-showcase) · [Ecosystem](#ecosystem-repositories) · [Quick Start](#quick-start) · [Documentation](#documentation) · [Star History](#star-history)

</div>

---

## Visual Showcase

<table>
  <tr>
    <td width="50%"><img src="assets/screenshots/abyss-overlay-desktop.png" alt="Abyss Main Preset" /></td>
    <td width="50%"><img src="assets/screenshots/abyss-preset-caelestia.png" alt="Abyss Caelestia Preset" /></td>
  </tr>
  <tr>
    <td width="50%"><img src="assets/screenshots/abyss-overlay-dashboard.png" alt="Dashboard Smart Fit" /></td>
    <td width="50%"><img src="assets/screenshots/abyss-edit-stage.png" alt="Abyss Edit Stage" /></td>
  </tr>
  <tr>
    <td width="50%"><img src="assets/screenshots/abyss-weekly-planner.png" alt="Weekly Planner" /></td>
    <td width="50%"><img src="assets/screenshots/abyss-yearly-planner.png" alt="Yearly Planner" /></td>
  </tr>
  <tr>
    <td width="50%"><img src="assets/screenshots/abyss-overlay-settings.png" alt="Settings Overlay Mode" /></td>
    <td width="50%"><img src="assets/screenshots/window-settings.png" alt="Settings Window Mode" /></td>
  </tr>
  <tr>
    <td width="50%"><img src="assets/screenshots/abyss-overlay-music.png" alt="Local Music" /></td>
    <td width="50%"><img src="assets/screenshots/waffle-panel-style.png" alt="Waffle Panel Family" /></td>
  </tr>
</table>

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

## Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md) — Panel families, Abyss perimeter & liquid shaders, singletons, auto-theming pipeline, IPC targets, and surface contracts
- [STRUCTURE.md](STRUCTURE.md) — Codebase directory layout, key file locations, and conventions
- [CONTRIBUTING.md](CONTRIBUTING.md) — Branch model (`dev` / `stable`), Git hooks, development workflow, and checks
- [CHANGELOG.md](CHANGELOG.md) — Rolling change history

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
