<div align="center">

<h1>Alis <img src="assets/alis-pacman-pill.svg" alt="Alis Pacman workspace pill" height="28" align="absmiddle" /></h1>

[![Last Commit](https://img.shields.io/github/last-commit/llocphann/Alis?style=for-the-badge&label=LAST%20COMMIT&labelColor=1e202b&color=8ad7eb&logo=git&logoColor=cad3f5)](https://github.com/llocphann/Alis/commits)
[![Stars](https://img.shields.io/github/stars/llocphann/Alis?style=for-the-badge&label=STARS&labelColor=1e202b&color=86dbd7&logo=starship&logoColor=cad3f5)](https://github.com/llocphann/Alis/stargazers)
[![Repo Size](https://img.shields.io/github/languages/code-size/llocphann/Alis?style=for-the-badge&label=SIZE&labelColor=1e202b&color=86dbce&logo=files&logoColor=cad3f5)](https://github.com/llocphann/Alis)
[![License](https://img.shields.io/github/license/llocphann/Alis?style=for-the-badge&label=LICENSE&labelColor=1e202b&color=86dbc0&logo=gnu&logoColor=cad3f5)](LICENSE)

<p>
  <a href="#supported-systems"><img src="https://img.shields.io/badge/-Rolling-1e202b?style=flat-square&logo=archlinux&logoColor=1793D1" alt="Arch Linux (Rolling)" title="Arch Linux — Primary · Rolling" /></a>
  <a href="#supported-systems"><img src="https://img.shields.io/badge/-42%2B-1e202b?style=flat-square&logo=fedora&logoColor=51A2DA" alt="Fedora 42+" title="Fedora 42+ (verified on 44)" /></a>
  <a href="#supported-systems"><img src="https://img.shields.io/badge/-25.10%2B-1e202b?style=flat-square&logo=ubuntu&logoColor=E95420" alt="Ubuntu 25.10+" title="Ubuntu 25.10+ / 26.04 LTS+" /></a>
  <a href="#supported-systems"><img src="https://img.shields.io/badge/-13%2B-1e202b?style=flat-square&logo=debian&logoColor=D70A53" alt="Debian 13+" title="Debian 13+ (Qt 6.8+)" /></a>
  <a href="#supported-systems"><img src="https://img.shields.io/badge/-Tumbleweed-1e202b?style=flat-square&logo=opensuse&logoColor=73BA25" alt="openSUSE Tumbleweed" title="openSUSE Tumbleweed (Rolling)" /></a>
  <a href="#supported-systems"><img src="https://img.shields.io/badge/-unstable-1e202b?style=flat-square&logo=nixos&logoColor=5277C3" alt="NixOS unstable" title="NixOS (unstable · flake.nix)" /></a>
</p>

[Video Showcase](#video-showcase) · [Resource Usage](#resource-usage) · [Ecosystem](#ecosystem-repositories) · [Quick Start](#quick-start) · [Documentation](#documentation) · [Star History](#star-history) · [Thanks](#thanks)

</div>

---

## Video Showcase

https://github.com/user-attachments/assets/4d0277bd-1fbe-414d-8459-8e748fd0ba93

---

## Resource Usage

| State | CPU | GPU | RAM (PSS) |
| :--- | :---: | :---: | :---: |
| **Idle** *(Power Saver)* | `< 0.2%` | `< 0.5%` | `~600 MiB` |
| **Peak** *(Performance, shaders + plugins)* | `~4.2%` *(9% peak)* | `~29%` *(38% peak)* | `~1.0 GiB` |

<sub>`qs` + Rust daemons on Ryzen 5 PRO 7540U / Radeon 740M (`1920×1200@60 Hz`, Niri Wayland).</sub>

---

## Ecosystem Repositories

| Repository | Branch | Scope |
| :--- | :--- | :--- |
| **[Alis](https://github.com/llocphann/Alis)** | `main` | Core Abyss shell, Dashboard, Capture & Rust daemons |
| **[Alis-Companion](https://github.com/llocphann/Alis-Companion)** | `main` | *(Optional)* Aqua/Octo 3D companions, Desktop Agent, Pocket Shelf & MCP/Skills |
| **[Alis-Intergration](https://github.com/llocphann/Alis-Intergration)** | `main` | *(Optional)* Planner, Local Music, Alis Files, Obsidian Nexus, Study/Fitness & Hardware plugins |

---

## Quick Start

### Supported Systems

| System | Release / Version | Install | Notes |
| :---: | :--- | :--- | :--- |
| <img src="https://cdn.simpleicons.org/archlinux/1793D1" alt="Arch Linux" title="Arch Linux" height="20" /> | Rolling *(Primary)* | `./setup install` | Primary target; `pacman` + AUR packages |
| <img src="https://cdn.simpleicons.org/fedora/51A2DA" alt="Fedora" title="Fedora" height="20" /> | `42+` *(verified on `44`)* | `./setup install` | Automated `dnf` + COPR (`quickshell`, `niri`) |
| <img src="https://cdn.simpleicons.org/ubuntu/E95420" alt="Ubuntu" title="Ubuntu" height="20" /> | `25.10+` / `26.04 LTS+` | `./setup install` | Automated `apt` + PPA (`24.04` ships Qt 6.4 — unsupported) |
| <img src="https://cdn.simpleicons.org/debian/D70A53" alt="Debian" title="Debian" height="20" /> | `13+` *(Qt 6.8+)* | `./setup install` | Automated `apt` + source builds (`12` lacks Qt 6.8) |
| <img src="https://cdn.simpleicons.org/opensuse/73BA25" alt="openSUSE" title="openSUSE" height="20" /> | Rolling *(Tumbleweed)* | `./setup install` | Automated `zypper` (fixed/immutable editions need manual setup) |
| <img src="https://cdn.simpleicons.org/nixos/5277C3" alt="NixOS" title="NixOS" height="20" /> | `unstable` | `flake.nix` | Declarative system & Home Manager module |

<sub>Requires **Qt 6.8+** and Wayland (`niri`). Existing power managers (`tlp`, `tlp-pd`, `tuned-ppd`) are detected and preserved automatically.</sub>

### Prerequisites

- **Compositor:** `niri` (Wayland session)
- **Runtime:** Pinned Quickshell (`v0.3.2` via `alis-deps`) & Qt `6.8+`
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
| `Super + Space` | Dashboard & app launcher |
| `Super + Tab` | Niri Overview / Workspace switcher |
| `Ctrl + Alt + T` | Wallpaper & theme picker |
| `Super + Shift + S` | Screenshot region (or `Ctrl + Shift + S` for Snip menu) |
| `Super + E` | File manager |
| `Super + P` / `Super + Shift + P` | Weekly/Yearly Planner (Overlay / Window) |
| `Super + ,` | Settings |
| `Super + /` | Keyboard & cheatsheet popup |

---

## Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md) — Panel families, Abyss perimeter & liquid shaders, singletons, auto-theming pipeline, IPC targets, and surface contracts
- [STRUCTURE.md](STRUCTURE.md) — Codebase directory layout, key file locations, and conventions
- [CONTRIBUTING.md](CONTRIBUTING.md) — Branch model (`main`), Git hooks, development workflow, and checks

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

## Thanks

Alis is built on open-source tools and draws inspiration from projects across the Linux desktop community:

- **[Quickshell](https://quickshell.org/)** & **[Niri](https://github.com/YaLTeR/niri)** — Wayland shell toolkit and scrollable-tiling compositor
- **[iNiR / iRiS](https://github.com/snowarch/iNiR)** & **[illogical-impulse](https://github.com/end-4/dots-hyprland)** — early Quickshell / Niri shell architecture, Material You foundation, and guided Settings layout
- **[Caelestia](https://github.com/caelestia-dots/shell)** — single-SDF inverted Screen Edge frame and connected edge popouts
- **[Dux Shell](https://github.com/duxlabs-dev/dux-shell)** — spatial panel hierarchy and balanced card rhythm
- **[Serpantinum](https://github.com/ilyamiro/serpantinum)** — stepped tonal surface elevation and compact restraint
- **[Sonora](https://github.com/sonorahq/sonora)** — Local Music library, album grid, and lyrics + EQ layout

---

## License

Licensed under **GPL-3.0**. See [LICENSE](LICENSE).
