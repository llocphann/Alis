# Install dependencies for Alis on openSUSE systems (Tumbleweed)
# This script is meant to be sourced, not run directly.

# shellcheck shell=bash

#####################################################################################
# Verify we're on openSUSE
#####################################################################################
if ! command -v zypper >/dev/null 2>&1; then
  printf "${STY_RED}[$0]: zypper not found. This script is for openSUSE systems only.${STY_RST}\n"
  exit 1
fi

if is_immutable_distro 2>/dev/null; then
  printf "${STY_YELLOW}[$0]: Detected immutable openSUSE variant (${OS_SPECIFIC_ID}).${STY_RST}\n"
  printf "${STY_YELLOW}[$0]: Use transactional-update or distrobox for host package installs.${STY_RST}\n"
fi

if [[ "${OS_SPECIFIC_ID:-}" == "leap" ]]; then
  log_warning "openSUSE Leap may ship older Qt6 packages — openSUSE Tumbleweed is recommended"
fi

tui_info "Detected ${OS_PRETTY_NAME:-openSUSE}"

_zypper_base_flags=()
$ask || _zypper_base_flags=(--non-interactive)

#####################################################################################
# Power profile provider detection
#####################################################################################
opensuse_needs_power_profiles_daemon() {
  if rpm -q --whatprovides power-profiles-daemon &>/dev/null 2>&1; then
    return 1
  fi
  local _ppd_pkg
  for _ppd_pkg in power-profiles-daemon tlp-pd tuned-ppd tlp; do
    if rpm -q "$_ppd_pkg" &>/dev/null 2>&1; then
      return 1
    fi
  done
  if command -v systemctl &>/dev/null; then
    local _ppd_unit
    for _ppd_unit in power-profiles-daemon.service tlp-pd.service tuned-ppd.service tlp.service; do
      if systemctl is-active --quiet "$_ppd_unit" 2>/dev/null \
        || systemctl is-enabled --quiet "$_ppd_unit" 2>/dev/null; then
        return 1
      fi
    done
  fi
  return 0
}

#####################################################################################
# Optional: install only a specific list of missing deps
#####################################################################################
if [[ -n "${ONLY_MISSING_DEPS:-}" ]]; then
  tui_info "Installing missing dependencies only..."

  declare -A cmd_to_pkg=(
    [qs]="quickshell"
    [niri]="niri"
    [nmcli]="NetworkManager"
    [wpctl]="wireplumber"
    [jq]="jq"
    [rsync]="rsync"
    [curl]="curl"
    [git]="git"
    [python3]="python3"
    [fish]="fish"
    [flock]="util-linux"
    [wf-recorder]="wf-recorder"
    [ffmpeg]="ffmpeg"
    [tesseract]="tesseract-ocr"
    [blueman-manager]="blueman"
    [ddcutil]="ddcutil"
    [nm-connection-editor]="NetworkManager-connection-editor"
    [xdg-settings]="xdg-utils"
    [mpv]="mpv"
    [xwayland-satellite]="xwayland-satellite"
    [powerprofilesctl]="power-profiles-daemon"
  )

  _suse_miss_cmds=()
  _suse_miss_pkgs=()
  read -r -a _suse_miss_cmds <<<"$ONLY_MISSING_DEPS"
  for cmd in "${_suse_miss_cmds[@]}"; do
    _suse_pkg="${cmd_to_pkg[$cmd]:-$cmd}"
    [[ " ${_suse_miss_pkgs[*]} " == *" ${_suse_pkg} "* ]] || _suse_miss_pkgs+=("$_suse_pkg")
  done

  if [[ ${#_suse_miss_pkgs[@]} -gt 0 ]]; then
    case ${SKIP_SYSUPDATE:-false} in
      true) log_info "Skipping repository refresh" ;;
      *) v pkg_sudo zypper "${_zypper_base_flags[@]}" refresh ;;
    esac

    if ! pkg_sudo zypper "${_zypper_base_flags[@]}" install --no-recommends "${_suse_miss_pkgs[@]}" 2>/dev/null; then
      log_warning "Batch install failed, trying individually..."
      for pkg in "${_suse_miss_pkgs[@]}"; do
        pkg_sudo zypper "${_zypper_base_flags[@]}" install --no-recommends "$pkg" 2>/dev/null || \
          log_warning "Could not install $pkg"
      done
    fi
  fi

  unset ONLY_MISSING_DEPS
  return 0
fi

#####################################################################################
# Repository refresh / system update
#####################################################################################
case ${SKIP_SYSUPDATE:-false} in
  true)
    log_info "Skipping repository refresh and system update"
    ;;
  *)
    tui_info "Refreshing repositories..."
    v pkg_sudo zypper "${_zypper_base_flags[@]}" refresh
    ;;
esac

#####################################################################################
# Helper to install package groups with per-package fallback
#####################################################################################
_opensuse_install_group() {
  local description="$1"
  shift
  local pkgs=("$@")
  [[ ${#pkgs[@]} -gt 0 ]] || return 0

  log_info "Installing ${description}..."
  if pkg_sudo zypper "${_zypper_base_flags[@]}" install --no-recommends "${pkgs[@]}"; then
    return 0
  fi

  log_warning "Batch install for ${description} had unavailable/conflicting packages — installing individually..."
  local failed=()
  local pkg
  for pkg in "${pkgs[@]}"; do
    if ! pkg_sudo zypper "${_zypper_base_flags[@]}" install --no-recommends "$pkg" 2>/dev/null; then
      failed+=("$pkg")
    fi
  done
  if [[ ${#failed[@]} -gt 0 ]]; then
    log_warning "Skipped unavailable ${description}: ${failed[*]}"
  fi
}

#####################################################################################
# Package sets for openSUSE Tumbleweed
#####################################################################################
OPENSUSE_CORE_PKGS=(
  # Build tools (for Rust native helpers + optional source builds)
  gcc
  gcc-c++
  make
  cmake
  ninja
  meson
  pkgconf-pkg-config
  rust
  cargo
  clang
  llvm-devel
  dbus-1-devel
  sqlite3-devel
  glib2-devel
  gtk4-devel

  # Basic utilities
  coreutils
  curl
  wget
  ripgrep
  jq
  xdg-user-dirs
  xdg-utils
  rsync
  git
  unzip
  util-linux
  python3
  fish
  libnotify-tools
  starship
  eza

  # XDG Portals
  xdg-desktop-portal
  xdg-desktop-portal-gtk
  xdg-desktop-portal-gnome

  # Polkit (Alis ships a built-in Quickshell Polkit authentication agent)
  polkit

  # Network
  NetworkManager
  NetworkManager-connection-editor
  gnome-keyring

  # Terminal
  kitty
)

OPENSUSE_QT6_PKGS=(
  qt6-base-devel
  qt6-declarative-devel
  qt6-declarative-imports
  qt6-declarative-tools
  qt6-svg-devel
  qt6-wayland-devel
  qt6-qt5compat-devel
  qt6-qt5compat-imports
  qt6-multimedia-devel
  qt6-multimedia-imports
  qt6-imageformats
  qt6-virtualkeyboard-devel
  qt6-virtualkeyboard-imports
  qt6-positioning-devel
  qt6-positioning-imports
  qt6-sensors-devel
  qt6-sensors-imports
  qt6-shadertools-devel
  qt6-tools
  qt6-tools-qdbus

  # System libs for Quickshell / Wayland
  jemalloc-devel
  pipewire-devel
  pam-devel
  libxcb-devel
  wayland-devel
  wayland-protocols-devel
  libdrm-devel
  libgbm-devel
  libxkbcommon-devel
  Mesa-dri
  Mesa-libEGL-devel

  # Qt theming
  qt6ct
  kvantum-qt6
  plasma6-integration-plugin
  kde-cli-tools6
)

OPENSUSE_AUDIO_PKGS=(
  pipewire
  pipewire-pulseaudio
  pipewire-alsa
  pipewire-tools
  wireplumber
  pulseaudio-utils
  sound-theme-freedesktop
  plasma6-browser-integration
  pavucontrol
  mpv
  ffmpeg
)

OPENSUSE_TOOLKIT_PKGS=(
  file
  upower
  ddcutil
  geoclue2
  blueman
  fprintd
  tesseract-ocr
  tesseract-ocr-traineddata-english
)

OPENSUSE_SCREENCAPTURE_PKGS=(
  wf-recorder
  ffmpeg
)

OPENSUSE_FONT_PKGS=(
  fontconfig
  dejavu-fonts
  liberation-fonts
  google-noto-coloremoji-fonts
  jetbrains-mono-fonts
  hicolor-icon-theme
  adwaita-icon-theme
  papirus-icon-theme
  kf6-breeze-icons
)

_opensuse_install_group "core packages" "${OPENSUSE_CORE_PKGS[@]}"
_opensuse_install_group "Qt6 and Wayland packages" "${OPENSUSE_QT6_PKGS[@]}"

if ${INSTALL_AUDIO:-true}; then
  _opensuse_install_group "audio packages" "${OPENSUSE_AUDIO_PKGS[@]}"
fi

if ${INSTALL_TOOLKIT:-true}; then
  if opensuse_needs_power_profiles_daemon; then
    OPENSUSE_TOOLKIT_PKGS+=(power-profiles-daemon)
    log_info "No power profile provider or TLP detected — adding power-profiles-daemon"
  fi
  _opensuse_install_group "toolkit packages" "${OPENSUSE_TOOLKIT_PKGS[@]}"
fi

if ${INSTALL_SCREENCAPTURE:-true}; then
  _opensuse_install_group "screen capture packages" "${OPENSUSE_SCREENCAPTURE_PKGS[@]}"
fi

if ${INSTALL_FONTS:-true}; then
  _opensuse_install_group "font and icon packages" "${OPENSUSE_FONT_PKGS[@]}"
  if ! rpm -q darkly &>/dev/null; then
    log_info "Installing darkly Qt style from GitHub release..."
    _suse_darkly_url=""
    if command -v jq &>/dev/null; then
      _suse_darkly_url="$(curl -fsSL "https://api.github.com/repos/Bali10050/darkly/releases/latest" 2>/dev/null | \
        jq -r '.assets[]? | select(.name | test("openSUSE-tumbleweed\\.x86_64\\.rpm$")) | .browser_download_url' 2>/dev/null | head -1 || true)"
    fi
    if [[ -z "$_suse_darkly_url" || "$_suse_darkly_url" == "null" ]]; then
      _suse_darkly_latest="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/Bali10050/darkly/releases/latest" 2>/dev/null || true)"
      _suse_darkly_tag="${_suse_darkly_latest##*/}"
      _suse_darkly_ver="${_suse_darkly_tag#v}"
      if [[ -n "$_suse_darkly_tag" && -n "$_suse_darkly_ver" && "$_suse_darkly_tag" != "latest" ]]; then
        _suse_darkly_url="https://github.com/Bali10050/darkly/releases/download/${_suse_darkly_tag}/darkly-${_suse_darkly_ver}.openSUSE-tumbleweed.x86_64.rpm"
      fi
    fi
    if [[ -n "$_suse_darkly_url" && "$_suse_darkly_url" != "null" ]]; then
      _suse_darkly_rpm="/tmp/darkly-suse-$$.rpm"
      if curl -fsSL -o "$_suse_darkly_rpm" "$_suse_darkly_url" 2>/dev/null; then
        pkg_sudo zypper "${_zypper_base_flags[@]}" install --allow-unsigned-rpm "$_suse_darkly_rpm" 2>/dev/null || \
          log_warning "darkly RPM install failed (non-critical)"
        rm -f "$_suse_darkly_rpm"
      fi
    fi
  fi

  # Install adw-gtk3 GTK3/4 theme (not packaged in openSUSE Tumbleweed Oss)
  _suse_theme_dir="$HOME/.local/share/themes"
  if [[ ! -d "$_suse_theme_dir/adw-gtk3" ]]; then
    mkdir -p "$_suse_theme_dir"
    _suse_adw_latest="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/lassekongo83/adw-gtk3/releases/latest" 2>/dev/null || true)"
    _suse_adw_tag="${_suse_adw_latest##*/}"
    if [[ -n "$_suse_adw_tag" && "$_suse_adw_tag" != "latest" ]]; then
      _suse_adw_tmp="/tmp/adw-gtk3-suse-$$.tar.xz"
      if curl -fsSL -o "$_suse_adw_tmp" "https://github.com/lassekongo83/adw-gtk3/releases/download/${_suse_adw_tag}/adw-gtk3${_suse_adw_tag}.tar.xz" 2>/dev/null; then
        tar -xJf "$_suse_adw_tmp" -C "$_suse_theme_dir" 2>/dev/null && log_success "adw-gtk3 theme installed"
      fi
      rm -f "$_suse_adw_tmp"
    fi
  fi
fi

#####################################################################################
# Ensure Rust >= 1.95 for Alis native runtime & Niri compilation
#####################################################################################
tui_info "Checking Rust toolchain..."
[[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"
_suse_rust_ok=false
if command -v cargo &>/dev/null && command -v rustc &>/dev/null; then
  _suse_rustc_ver="$(rustc --version 2>/dev/null | awk '{print $2}')"
  if [[ -n "$_suse_rustc_ver" ]] && [[ "$(printf '%s\n1.95.0\n' "$_suse_rustc_ver" | sort -V | head -n1)" == "1.95.0" ]]; then
    _suse_rust_ok=true
    log_success "Rust ${_suse_rustc_ver} satisfies >= 1.95"
  else
    log_warning "Found rustc ${_suse_rustc_ver:-unknown}, but Alis requires Rust >= 1.95"
  fi
fi

if ! $_suse_rust_ok; then
  log_info "Installing Rust >= 1.95 via rustup..."
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
  [[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"
fi

_opensuse_build_jobs() {
  local cpus mem_mb max_by_ram
  cpus="$(nproc 2>/dev/null || echo 2)"
  mem_mb="$(awk '/MemTotal:/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 4096)"
  max_by_ram=$(( mem_mb / 1600 ))
  (( max_by_ram < 1 )) && max_by_ram=1
  if (( cpus > max_by_ram )); then
    printf '%s' "$max_by_ram"
  else
    printf '%s' "$cpus"
  fi
}
_SUSE_BUILD_JOBS="$(_opensuse_build_jobs)"
_SUSE_BUILD_BASE="${ALIS_BUILD_TMPDIR:-${XDG_CACHE_HOME:-$HOME/.cache}/alis-build}"
mkdir -p "$_SUSE_BUILD_BASE"

#####################################################################################
# Install Niri compositor (repo first, fallback to source build)
#####################################################################################
tui_info "Installing Niri compositor..."
if ! command -v niri &>/dev/null; then
  if pkg_sudo zypper "${_zypper_base_flags[@]}" install --no-recommends niri 2>/dev/null; then
    log_success "Niri installed from openSUSE repositories"
  fi
fi

if ! command -v niri &>/dev/null; then
  log_info "Niri not available via zypper — compiling from source..."
  _opensuse_install_group "Niri build dependencies" \
    libudev-devel libgbm-devel libxkbcommon-devel Mesa-libEGL-devel \
    wayland-devel libinput-devel dbus-1-devel systemd-devel \
    libseat-devel pipewire-devel pango-devel libdisplay-info-devel

  _niri_build_dir="${_SUSE_BUILD_BASE}/niri-build-$$"
  if git clone --depth 1 https://github.com/YaLTeR/niri.git "$_niri_build_dir"; then
    (
      cd "$_niri_build_dir"
      if CARGO_BUILD_JOBS="$_SUSE_BUILD_JOBS" cargo build --release; then
        pkg_sudo install -Dm755 target/release/niri /usr/local/bin/niri
        [[ -f resources/niri-session ]] && pkg_sudo install -Dm755 resources/niri-session /usr/local/bin/niri-session
        [[ -f resources/niri.desktop ]] && pkg_sudo install -Dm644 resources/niri.desktop /usr/share/wayland-sessions/niri.desktop
        [[ -f resources/niri.service ]] && pkg_sudo install -Dm644 resources/niri.service /usr/lib/systemd/user/niri.service
        [[ -f resources/niri-shutdown.target ]] && pkg_sudo install -Dm644 resources/niri-shutdown.target /usr/lib/systemd/user/niri-shutdown.target
        log_success "Niri compiled and installed"
      else
        log_error "Niri build failed"
      fi
    )
    rm -rf "$_niri_build_dir"
  fi
else
  log_success "Niri available"
fi

#####################################################################################
# Install xwayland-satellite (repo first, fallback to source build)
#####################################################################################
if ! command -v xwayland-satellite &>/dev/null; then
  if pkg_sudo zypper "${_zypper_base_flags[@]}" install --no-recommends xwayland-satellite 2>/dev/null; then
    log_success "xwayland-satellite installed from openSUSE repositories"
  else
    log_info "Building xwayland-satellite from source..."
    _opensuse_install_group "xwayland-satellite build dependencies" \
      libxcb-devel xcb-util-cursor-devel clang-devel
    _xwsat_dir="${_SUSE_BUILD_BASE}/xwayland-satellite-build-$$"
    if git clone --depth 1 https://github.com/Supreeeme/xwayland-satellite.git "$_xwsat_dir"; then
      (
        cd "$_xwsat_dir"
        if CARGO_BUILD_JOBS="$_SUSE_BUILD_JOBS" cargo build --release; then
          pkg_sudo install -Dm755 target/release/xwayland-satellite /usr/local/bin/xwayland-satellite
          log_success "xwayland-satellite compiled and installed"
        else
          log_warning "xwayland-satellite build failed"
        fi
      )
      rm -rf "$_xwsat_dir"
    fi
  fi
fi

#####################################################################################
# Install Quickshell >= 0.3.0 (repo if >= 0.3.0, else pinned v0.3.2 source build)
#####################################################################################
tui_info "Installing Quickshell..."
_opensuse_qs_ver_ok() {
  command -v qs &>/dev/null || return 1
  local _v
  _v="$(timeout 5 env QT_QPA_PLATFORM=offscreen qs --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
  [[ -n "$_v" ]] && [[ "$(printf '%s\n0.3.0\n' "$_v" | sort -V | head -n1)" == "0.3.0" ]]
}

if ! _opensuse_qs_ver_ok; then
  # Only accept zypper's quickshell package if it is >= 0.3.0 (supports pragma DefaultEnv).
  _suse_repo_qs_ver="$(zypper --non-interactive info quickshell 2>/dev/null | awk -F: '/^Version[[:space:]]*:/ {gsub(/^[[:space:]]+/, "", $2); print $2; exit}' | grep -oE '^[0-9]+\.[0-9]+\.[0-9]+' || true)"
  if [[ -n "$_suse_repo_qs_ver" ]] && [[ "$(printf '%s\n0.3.0\n' "$_suse_repo_qs_ver" | sort -V | head -n1)" == "0.3.0" ]]; then
    if pkg_sudo zypper "${_zypper_base_flags[@]}" install --no-recommends quickshell 2>/dev/null; then
      log_success "Quickshell ${_suse_repo_qs_ver} installed from openSUSE repositories"
    fi
  elif rpm -q quickshell &>/dev/null; then
    log_warning "Installed openSUSE quickshell (${_suse_repo_qs_ver:-<0.3.0}) is too old for Alis (>= 0.3.0 required); replacing with pinned source build..."
    pkg_sudo zypper "${_zypper_base_flags[@]}" remove quickshell 2>/dev/null || true
  elif [[ -n "$_suse_repo_qs_ver" ]]; then
    log_info "openSUSE repo quickshell (${_suse_repo_qs_ver}) is < 0.3.0 — compiling pinned Quickshell from source..."
  fi
fi

if ! _opensuse_qs_ver_ok; then
  log_info "Compiling pinned Quickshell from source..."
  _opensuse_install_group "Quickshell build dependencies" \
    cmake ninja pkgconf-pkg-config spirv-tools cli11-devel \
    vulkan-headers vulkan-devel \
    qt6-base-private-devel qt6-declarative-private-devel qt6-wayland-private-devel \
    qt6-shadertools-devel qt6-svg-devel jemalloc-devel pipewire-devel pam-devel \
    libdrm-devel libgbm-devel libxcb-devel wayland-devel wayland-protocols-devel \
    libpolkit-qt6-1-devel polkit-devel

  _qs_build_dir="${_SUSE_BUILD_BASE}/quickshell-build-$$"
  _qs_ref="${ALIS_QUICKSHELL_REF:-v0.3.2}"
  _qs_url="${ALIS_QUICKSHELL_URL:-https://git.outfoxxed.me/quickshell/quickshell.git}"
  if git clone --depth 1 --branch "$_qs_ref" "$_qs_url" "$_qs_build_dir"; then
    (
      cd "$_qs_build_dir"
      if [[ -d "${REPO_ROOT}/patches/quickshell" ]]; then
        for _qs_patch in "${REPO_ROOT}/patches/quickshell"/*.patch; do
          [[ -f "$_qs_patch" ]] || continue
          if patch -Np1 --dry-run -s <"$_qs_patch" >/dev/null 2>&1; then
            patch -Np1 <"$_qs_patch"
          fi
        done
      fi
      if cmake -B build -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX=/usr/local \
        -DINSTALL_QML_PREFIX=lib64/qt6/qml \
        -DCRASH_HANDLER=OFF \
        -DCRASH_REPORTER=OFF \
        -DDISTRIBUTOR="Alis Pinned Runtime (${_qs_ref})" \
        -DSERVICE_PIPEWIRE=ON \
        -DSERVICE_PAM=ON && cmake --build build -j"${_SUSE_BUILD_JOBS}"; then
        pkg_sudo cmake --install build
        log_success "Quickshell compiled and installed"
      else
        log_error "Quickshell build failed"
      fi
    )
    rm -rf "$_qs_build_dir"
  fi
else
  log_success "Quickshell available"
fi

#####################################################################################
# Bundled fonts & critical fonts
#####################################################################################
tui_info "Installing fonts..."
FONT_DIR="$HOME/.local/share/fonts"
mkdir -p "$FONT_DIR"

if [[ -d "${REPO_ROOT}/assets/fonts" ]]; then
  ALIS_BUNDLED_FONT_DIR="${FONT_DIR}/alis"
  mkdir -p "$ALIS_BUNDLED_FONT_DIR"
  while IFS= read -r -d '' _bf; do
    _rel="${_bf#"${REPO_ROOT}/assets/fonts/"}"
    install -Dm644 "$_bf" "${ALIS_BUNDLED_FONT_DIR}/${_rel}"
  done < <(find "${REPO_ROOT}/assets/fonts" -type f \( -name '*.ttf' -o -name '*.otf' \) -print0)
  fc-cache -f "$ALIS_BUNDLED_FONT_DIR" 2>/dev/null || true
  log_success "Bundled Alis fonts installed"
fi

if ${INSTALL_FONTS:-true}; then
  install-jetbrains-mono-nerd
  install-whitesur-icons
  install-bibata-cursors
fi

#####################################################################################
# Python helper check
# (User dotfiles for GTK/Kvantum/kitty/foot/fish are deployed in Stage 3 after backup)
#####################################################################################

showfun install-python-packages
v install-python-packages

tui_info "Verifying openSUSE installation:"
for cmd in qs niri xwayland-satellite; do
  if command -v "$cmd" &>/dev/null; then
    log_success "$cmd"
  else
    log_error "$cmd not found"
  fi
done
log_success "openSUSE dependencies installed"
