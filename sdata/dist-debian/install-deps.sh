# Install dependencies for Alis on Debian/Ubuntu-based systems
# This script is meant to be sourced, not run directly.

# shellcheck shell=bash

#####################################################################################
# Verify we're on Debian/Ubuntu
#####################################################################################
if ! command -v apt >/dev/null 2>&1; then
  printf "${STY_RED}[$0]: apt not found. This script is for Debian/Ubuntu-based systems only.${STY_RST}\n"
  exit 1
fi

# Non-interactive apt/dpkg wrappers prevent debconf (e.g. keyboard-configuration)
# and Ubuntu needrestart whiptail dialogs from hanging automated `-y` installs.
_deb_apt() {
  if ${ask:-true}; then
    sudo apt "$@"
  else
    sudo env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a NEEDRESTART_SUSPEND=1 \
      apt -o Dpkg::Options::="--force-confdef" -o Dpkg::Options::="--force-confold" "$@"
  fi
}

_deb_dpkg() {
  if ${ask:-true}; then
    sudo dpkg "$@"
  else
    sudo env DEBIAN_FRONTEND=noninteractive NEEDRESTART_MODE=a NEEDRESTART_SUSPEND=1 \
      dpkg --force-confdef --force-confold "$@"
  fi
}

# Detect Ubuntu vs Debian for version-specific handling
IS_UBUNTU=false
IS_DEBIAN=false
UBUNTU_VERSION=""
DEBIAN_VERSION=""

# Also detect Ubuntu derivatives (PikaOS, Pop!_OS, Linux Mint, etc.)
_DEB_OS_ROOT="${ALIS_OS_RELEASE_ROOT:-}"
_DEB_OS_ROOT="${_DEB_OS_ROOT%/}"
_DEB_OS_RELEASE="${_DEB_OS_ROOT}/etc/os-release"
_DEB_DEBIAN_VERSION="${_DEB_OS_ROOT}/etc/debian_version"

DISTRO_ID=$(grep "^ID=" "$_DEB_OS_RELEASE" 2>/dev/null | cut -d= -f2 | tr -d '"')
DISTRO_ID_LIKE=$(grep "^ID_LIKE=" "$_DEB_OS_RELEASE" 2>/dev/null | cut -d= -f2 | tr -d '"')
DISTRO_NAME=$(grep "^PRETTY_NAME=" "$_DEB_OS_RELEASE" 2>/dev/null | cut -d= -f2 | tr -d '"')

if grep -qi "ubuntu" "$_DEB_OS_RELEASE" 2>/dev/null || [[ "$DISTRO_ID_LIKE" == *"ubuntu"* ]]; then
  IS_UBUNTU=true
  # Try to get Ubuntu base version from derivative or actual Ubuntu
  UBUNTU_VERSION=$(grep "^VERSION_ID=" "$_DEB_OS_RELEASE" 2>/dev/null | cut -d= -f2 | tr -d '"')
  # Some derivatives use UBUNTU_CODENAME
  UBUNTU_CODENAME=$(grep "^UBUNTU_CODENAME=" "$_DEB_OS_RELEASE" 2>/dev/null | cut -d= -f2 | tr -d '"')
  tui_info "Detected ${DISTRO_NAME:-Ubuntu} (Ubuntu-based)"
elif [[ -f "$_DEB_DEBIAN_VERSION" ]] || [[ "$DISTRO_ID_LIKE" == *"debian"* ]]; then
  IS_DEBIAN=true
  DEBIAN_VERSION=$(cat "$_DEB_DEBIAN_VERSION" 2>/dev/null || echo "unknown")
  tui_info "Detected ${DISTRO_NAME:-Debian} (Debian-based)"
fi

# Detect architecture
ARCH=$(dpkg --print-architecture)
tui_info "Architecture: ${ARCH}"

#####################################################################################
# Optional: install only a specific list of missing deps
#####################################################################################
if [[ -n "${ONLY_MISSING_DEPS:-}" ]]; then
  tui_info "Installing missing dependencies only..."

  installflags=""
  $ask || installflags="-y"

  # Map command IDs (from doctor) to Debian/Ubuntu package names.
  declare -A cmd_to_pkg=(
    [qs]="quickshell"
    [niri]="niri"
    [nmcli]="network-manager"
    [wpctl]="wireplumber"
    [jq]="jq"
    [rsync]="rsync"
    [curl]="curl"
    [git]="git"
    [python3]="python3"
    [wlsunset]="wlsunset"
    [dunstify]="dunst"
    [fish]="fish"
    [magick]="imagemagick"
    [swaylock]="swaylock"
    [swayidle]="swayidle"
    [grim]="grim"
    [mpv]="mpv"
    [cliphist]="cliphist"
    [wl-copy]="wl-clipboard"
    [wl-paste]="wl-clipboard"
    [fuzzel]="fuzzel"
    [gum]="gum"
    [xwayland-satellite]="xwayland-satellite"
    [missioncenter]="io.missioncenter.MissionCenter"
    [powerprofilesctl]="power-profiles-daemon"
  )

  _deb_miss_cmds=()
  _deb_requested_pkgs=()
  _deb_installable_pkgs=()
  read -r -a _deb_miss_cmds <<<"$ONLY_MISSING_DEPS"

  for cmd in "${_deb_miss_cmds[@]}"; do
    _deb_pkg="${cmd_to_pkg[$cmd]:-$cmd}"
    [[ " ${_deb_requested_pkgs[*]} " == *" ${_deb_pkg} "* ]] || _deb_requested_pkgs+=("$_deb_pkg")
  done

  for pkg in "${_deb_requested_pkgs[@]}"; do
    if apt-cache show "$pkg" &>/dev/null 2>&1; then
      _deb_installable_pkgs+=("$pkg")
    else
      log_warning "Package not available in current repos: $pkg"
    fi
  done

  if [[ ${#_deb_installable_pkgs[@]} -gt 0 ]]; then
    case ${SKIP_SYSUPDATE:-false} in
      true) log_info "Skipping system update" ;;
      *) v _deb_apt update ;;
    esac

    if ! _deb_apt install $installflags "${_deb_installable_pkgs[@]}" 2>/dev/null; then
      log_warning "Batch install failed, trying individually..."
      for pkg in "${_deb_installable_pkgs[@]}"; do
        _deb_apt install $installflags "$pkg" 2>/dev/null || \
          log_warning "Could not install $pkg"
      done
    fi
  fi

  unset ONLY_MISSING_DEPS
  return 0
fi

#####################################################################################
# Version warnings
#####################################################################################
if $IS_UBUNTU; then
  case "$UBUNTU_VERSION" in
    22.04|22.10)
      log_warning "Ubuntu ${UBUNTU_VERSION} has older Qt6 packages — Ubuntu 25.10 / 26.04 LTS+ recommended"
      ;;
    24.04|24.10)
      log_warning "Ubuntu ${UBUNTU_VERSION} ships Qt 6.4 (missing QtQuick.Effects and Plasma 6 integration) — Ubuntu 25.10 / 26.04 LTS+ recommended"
      ;;
  esac
fi

if $IS_DEBIAN; then
  case "$DEBIAN_VERSION" in
    11*|10*|9*)
      log_error "Debian ${DEBIAN_VERSION} is too old — Qt6 requires Debian 12 (bookworm) or newer"
      exit 1
      ;;
  esac
fi

#####################################################################################
# System update
#####################################################################################
case ${SKIP_SYSUPDATE:-false} in
  true)
    log_info "Skipping system update"
    ;;
  *)
    tui_info "Updating system..."
    v _deb_apt update
    v _deb_apt upgrade -y
    ;;
esac

#####################################################################################
# Repository context & package availability
#####################################################################################
installflags=""
$ask || installflags="-y"

declare -a APT_COMPONENTS=()
declare -a MISSING_REPO_PKGS=()
declare -A APT_PKG_AVAILABLE_CACHE=()

read_apt_components() {
  local -a components=()
  local file line

  for file in "${_DEB_OS_ROOT}/etc/apt/sources.list" "${_DEB_OS_ROOT}/etc/apt/sources.list.d"/*.list; do
    [[ -f "$file" ]] || continue
    while IFS= read -r line; do
      line="${line%%#*}"
      [[ -z "$line" ]] && continue
      [[ "$line" =~ ^[[:space:]]*deb[[:space:]] ]] || continue

      line="${line#deb }"
      if [[ "$line" =~ ^\[[^]]+\][[:space:]]+ ]]; then
        line="${line#*] }"
      fi

      local uri distro comps
      uri=""
      distro=""
      comps=""
      read -r uri distro comps <<<"$line"
      for comp in $comps; do
        components+=("$comp")
      done
    done < "$file"
  done

  for file in "${_DEB_OS_ROOT}/etc/apt/sources.list.d"/*.sources "${_DEB_OS_ROOT}/etc/apt/sources.list.d"/*/*.sources; do
    [[ -f "$file" ]] || continue
    while IFS= read -r line; do
      line="${line%%#*}"
      [[ "$line" =~ ^[[:space:]]*Components: ]] || continue
      line="${line#*:}"
      for comp in $line; do
        components+=("$comp")
      done
    done < "$file"
  done

  if [[ ${#components[@]} -gt 0 ]]; then
    APT_COMPONENTS=($(printf "%s\n" "${components[@]}" | awk 'NF{print $1}' | sort -u))
  else
    APT_COMPONENTS=()
  fi
}

apt_component_enabled() {
  local component="$1"
  local comp
  for comp in "${APT_COMPONENTS[@]}"; do
    if [[ "$comp" == "$component" ]]; then
      return 0
    fi
  done
  return 1
}

log_repo_context() {
  if ! ${quiet:-false}; then
    if [[ ${#APT_COMPONENTS[@]} -gt 0 ]]; then
      log_info "APT components: ${APT_COMPONENTS[*]}"
    else
      log_warning "Could not determine APT components from sources lists"
    fi
  fi
}

ensure_add_apt_repository() {
  if command -v add-apt-repository &>/dev/null; then
    return 0
  fi

  log_info "Installing software-properties-common..."
  _deb_apt install $installflags software-properties-common 2>/dev/null || return 1
  return 0
}

ensure_ubuntu_component() {
  local component="$1"

  if ! $IS_UBUNTU; then
    return 0
  fi

  if apt_component_enabled "$component"; then
    return 0
  fi

  log_info "Enabling Ubuntu component '${component}'..."
  if ! ensure_add_apt_repository; then
    log_warning "add-apt-repository unavailable, skipping ${component}"
    return 1
  fi

  if ! command -v add-apt-repository &>/dev/null; then
    log_warning "add-apt-repository still missing, skipping ${component}"
    return 1
  fi

  v sudo env DEBIAN_FRONTEND=noninteractive add-apt-repository -y "$component" || {
    log_warning "Failed to enable ${component}"
    return 1
  }

  v _deb_apt update
  read_apt_components
  return 0
}

apt_pkg_available() {
  local pkg="$1"

  if [[ -n "${APT_PKG_AVAILABLE_CACHE[$pkg]+x}" ]]; then
    [[ "${APT_PKG_AVAILABLE_CACHE[$pkg]}" == "yes" ]]
    return $?
  fi

  if apt-cache show "$pkg" &>/dev/null 2>&1; then
    APT_PKG_AVAILABLE_CACHE["$pkg"]="yes"
    return 0
  fi

  APT_PKG_AVAILABLE_CACHE["$pkg"]="no"
  return 1
}

filter_available_packages() {
  local pkg_array_name="$1"
  local -n pkgs="$pkg_array_name"
  local -a available=()
  local pkg

  for pkg in "${pkgs[@]}"; do
    if apt_pkg_available "$pkg"; then
      available+=("$pkg")
    else
      MISSING_REPO_PKGS+=("$pkg")
    fi
  done

  pkgs=("${available[@]}")
}

read_apt_components
if $IS_UBUNTU; then
  ensure_ubuntu_component "universe"
fi
log_repo_context

#####################################################################################
# Install official repository packages
#####################################################################################
tui_info "Installing packages from official repositories..."

# Core system packages (clipboard, screencopy, gamma, idle, audio spectrum,
# image ops, and theming are handled natively by Alis's Rust binaries)
DEBIAN_CORE_PKGS=(
  # Basic utilities
  coreutils
  curl
  wget
  ripgrep
  jq
  fish
  python3
  xdg-user-dirs
  xdg-utils
  rsync
  git
  libnotify-bin
  unzip

  # XDG Portals & NM GUI (xdg-desktop-portal-gnome & network-manager-gnome are
  # installed separately with --no-install-recommends so Debian/Ubuntu do not
  # pull gnome-shell/gdm3/nautilus/power-profiles-daemon)
  xdg-desktop-portal
  xdg-desktop-portal-gtk

  # Network
  network-manager
  gnome-keyring

  # Native Rust runtime / Companion / Alis Files build deps
  libgtk-4-dev
  libsqlite3-dev

  # Mesa / DRM / Wayland OpenGL drivers
  libgl1-mesa-dri
  mesa-vulkan-drivers

  # Terminal
  kitty

  # Build essentials (needed for compiling Rust native helpers / niri / quickshell;
  # Rust >= 1.95 is provisioned via rustup below)
  build-essential
  cmake
  ninja-build
  pkg-config

  # Icon themes - fallbacks (always available from repos)
  hicolor-icon-theme
  adwaita-icon-theme
  papirus-icon-theme
)

# Qt6 packages - dev packages plus QML6 runtime modules required by Quickshell/Alis.
# No KDE Frameworks QML (kirigami / syntax-highlighting / kdialog) required.
DEBIAN_QT6_PKGS=(
  # Core Qt6 development (runtime libs installed as deps)
  qt6-base-dev
  qt6-declarative-dev
  qt6-declarative-dev-tools
  libqt6svg6-dev
  qt6-wayland-dev
  qt6-5compat-dev
  qt6-multimedia-dev
  qt6-image-formats-plugins

  # Runtime QML6 modules (packaged separately from qt6-declarative-dev on Debian/Ubuntu)
  qml6-module-qtcore
  qml6-module-qtquick
  qml6-module-qtquick-controls
  qml6-module-qtquick-dialogs
  qml6-module-qtquick-effects
  qml6-module-qtquick-layouts
  qml6-module-qtquick-particles
  qml6-module-qtquick-shapes
  qml6-module-qtquick-templates
  qml6-module-qtquick-vectorimage
  qml6-module-qtquick-virtualkeyboard
  qml6-module-qtquick-window
  qml6-module-qt5compat-graphicaleffects
  qml6-module-qtmultimedia
  qml6-module-qtpositioning
  qml6-module-qtsensors
  qml6-module-qt-labs-folderlistmodel
  qml6-module-qt-labs-platform
  qml6-module-qt-labs-qmlmodels

  # System libs
  libjemalloc-dev
  libpipewire-0.3-dev
  libxcb1-dev
  libwayland-dev
  libdrm-dev

  # Qt theming
  qt6ct
  plasma-integration
  kde-cli-tools
  kde-config-gtk-style
  breeze-gtk-theme
)

# Audio packages (FFT visualizer handled natively by alis-native)
DEBIAN_AUDIO_PKGS=(
  pipewire
  pipewire-pulse
  pipewire-alsa
  wireplumber
  pulseaudio-utils
  sound-theme-freedesktop
  plasma-browser-integration
  libdbusmenu-gtk3-4
  pavucontrol
  mpv
)

# Toolkit packages
DEBIAN_TOOLKIT_PKGS=(
  file
  upower
  ddcutil
  geoclue-2.0
  blueman
  fprintd
  tesseract-ocr
  tesseract-ocr-eng
  tesseract-ocr-spa
)

# Screen capture packages (screencopy & annotation editor built into Alis)
DEBIAN_SCREENCAPTURE_PKGS=(
  wf-recorder
  ffmpeg
)

# Font packages (UI/icon fonts are bundled in assets/fonts/)
DEBIAN_FONT_PKGS=(
  fontconfig
  fonts-dejavu
  fonts-liberation
  fonts-noto-color-emoji
  fonts-jetbrains-mono

  # Qt theming
  kvantum
)

# Wayland packages - only dev packages, runtime libs installed as deps
DEBIAN_WAYLAND_PKGS=(
  wayland-protocols
  libwayland-dev
  libxkbcommon-dev
)

# Fix any broken packages first
log_info "Fixing any broken packages..."
_deb_apt --fix-broken install -y 2>/dev/null || true

# Helper function to install packages with fallback
install_packages() {
  local pkg_array_name="$1"
  local description="$2"
  local -n pkgs="$pkg_array_name"

  filter_available_packages "$pkg_array_name"

  if [[ ${#pkgs[@]} -eq 0 ]]; then
    log_warning "No ${description} available in current repositories, skipping"
    return 0
  fi

  log_info "Installing ${description}..."

  # If a competing power manager (tlp/tlp-pd/tuned-ppd) is installed and
  # power-profiles-daemon is not, forbid apt from pulling power-profiles-daemon
  # via transitive Recommends and silently removing the user's power manager.
  local _ppd_guard=()
  if ! dpkg-query -W -f='${Status}\n' power-profiles-daemon 2>/dev/null | grep -Fq "install ok installed"; then
    local _comp_ppd
    for _comp_ppd in tlp tlp-pd tuned-ppd; do
      if dpkg-query -W -f='${Status}\n' "$_comp_ppd" 2>/dev/null | grep -Fq "install ok installed"; then
        _ppd_guard=("power-profiles-daemon-")
        break
      fi
    done
  fi

  # Try to install all at once first
  if _deb_apt install $installflags "${pkgs[@]}" "${_ppd_guard[@]}" 2>/dev/null; then
    return 0
  fi

  # If that fails, try one by one (skip unavailable)
  log_warning "Batch install failed, trying packages individually..."
  local failed_pkgs=()
  for pkg in "${pkgs[@]}"; do
    if ! _deb_apt install $installflags "$pkg" "${_ppd_guard[@]}" 2>/dev/null; then
      failed_pkgs+=("$pkg")
    fi
  done

  if [[ ${#failed_pkgs[@]} -gt 0 ]]; then
    log_warning "Could not install: ${failed_pkgs[*]}"
  fi
}

# Polkit (Alis ships a built-in Quickshell Polkit authentication agent;
# Debian 13 & Ubuntu 24.04+ replaced obsolete policykit-1 with polkitd)
if apt_pkg_available "polkitd"; then
  DEBIAN_CORE_PKGS+=(polkitd)
elif apt_pkg_available "policykit-1"; then
  DEBIAN_CORE_PKGS+=(policykit-1)
fi

# Install core packages
install_packages DEBIAN_CORE_PKGS "core packages"

# Install xdg-desktop-portal-gnome and network-manager-gnome without Recommends:
# on Debian 13 / Ubuntu 26.04 their Recommends chains pull gnome-shell -> gdm3
# -> power-profiles-daemon (~300-650 pkgs) and silently conflict/remove tlp.
_deb_no_rec_pkgs=()
for _nrp in xdg-desktop-portal-gnome network-manager-gnome; do
  apt_pkg_available "$_nrp" && _deb_no_rec_pkgs+=("$_nrp")
done
if [[ ${#_deb_no_rec_pkgs[@]} -gt 0 ]]; then
  _nr_ppd_guard=()
  if ! dpkg-query -W -f='${Status}\n' power-profiles-daemon 2>/dev/null | grep -Fq "install ok installed"; then
    for _comp_ppd in tlp tlp-pd tuned-ppd; do
      if dpkg-query -W -f='${Status}\n' "$_comp_ppd" 2>/dev/null | grep -Fq "install ok installed"; then
        _nr_ppd_guard=("power-profiles-daemon-")
        break
      fi
    done
  fi
  log_info "Installing ${_deb_no_rec_pkgs[*]} (--no-install-recommends)..."
  if ! _deb_apt install $installflags --no-install-recommends "${_deb_no_rec_pkgs[@]}" "${_nr_ppd_guard[@]}" 2>/dev/null; then
    for _nrp in "${_deb_no_rec_pkgs[@]}"; do
      _deb_apt install $installflags --no-install-recommends "$_nrp" "${_nr_ppd_guard[@]}" 2>/dev/null \
        || log_warning "Could not install $_nrp"
    done
  fi
fi

# Install Qt6 packages
install_packages DEBIAN_QT6_PKGS "Qt6 packages"

# Install Wayland packages
install_packages DEBIAN_WAYLAND_PKGS "Wayland packages"

# Install based on flags
if ${INSTALL_AUDIO:-true}; then
  install_packages DEBIAN_AUDIO_PKGS "audio packages"
fi

debian_needs_power_profiles_daemon() {
  local _ppd_pkg
  for _ppd_pkg in power-profiles-daemon tlp-pd tuned-ppd tlp; do
    if dpkg-query -W -f='${Status}\n' "$_ppd_pkg" 2>/dev/null | grep -Fq "install ok installed"; then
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

if ${INSTALL_TOOLKIT:-true}; then
  if debian_needs_power_profiles_daemon; then
    DEBIAN_TOOLKIT_PKGS+=(power-profiles-daemon)
    log_info "No power profile provider or TLP detected — adding power-profiles-daemon"
  fi
  install_packages DEBIAN_TOOLKIT_PKGS "toolkit packages"
fi

if ${INSTALL_SCREENCAPTURE:-true}; then
  install_packages DEBIAN_SCREENCAPTURE_PKGS "screen capture packages"
fi

if ${INSTALL_FONTS:-true}; then
  install_packages DEBIAN_FONT_PKGS "font packages"
fi

#####################################################################################
# Helper function to download and install from GitHub
#####################################################################################
install_github_binary() {
  local name="$1"
  local repo="$2"
  local asset_pattern="$3"
  local install_path="${4:-/usr/local/bin}"

  if command -v "$name" &>/dev/null; then
    log_success "$name already installed"
    return 0
  fi

  log_info "Installing $name from GitHub releases..."

  local download_url
  download_url=$(curl -s "https://api.github.com/repos/${repo}/releases/latest" | \
    jq -r ".assets[] | select(.name | test(\"${asset_pattern}\")) | .browser_download_url" | head -1)

  if [[ -z "$download_url" || "$download_url" == "null" ]]; then
    log_warning "Could not find $name binary for your architecture"
    return 1
  fi

  local temp_dir="/tmp/${name}-install-$$"
  mkdir -p "$temp_dir"

  local filename=$(basename "$download_url")
  log_info "Downloading: $filename"

  if curl -fsSL -o "$temp_dir/$filename" "$download_url"; then
    case "$filename" in
      *.tar.gz|*.tgz)
        tar -xzf "$temp_dir/$filename" -C "$temp_dir"
        local binary=$(find "$temp_dir" -type f -name "$name" 2>/dev/null | head -1)
        [[ -z "$binary" ]] && binary=$(find "$temp_dir" -type f -executable 2>/dev/null | grep -v "\.tar" | head -1)
        [[ -n "$binary" ]] && sudo cp "$binary" "$install_path/$name"
        ;;
      *.zip)
        unzip -o "$temp_dir/$filename" -d "$temp_dir" >/dev/null
        local binary=$(find "$temp_dir" -type f -name "$name" 2>/dev/null | head -1)
        [[ -n "$binary" ]] && sudo cp "$binary" "$install_path/$name"
        ;;
      *.deb)
        _deb_dpkg -i "$temp_dir/$filename" || _deb_apt install -f -y
        rm -rf "$temp_dir"
        return 0
        ;;
      *)
        # Direct binary
        sudo cp "$temp_dir/$filename" "$install_path/$name"
        ;;
    esac
    sudo chmod +x "$install_path/$name" 2>/dev/null
    log_success "$name installed"
  else
    log_warning "Failed to download $name"
    rm -rf "$temp_dir"
    return 1
  fi

  rm -rf "$temp_dir"
}

#####################################################################################
# Install packages from GitHub releases (precompiled binaries)
#####################################################################################
tui_info "Installing packages from GitHub releases..."

# Note: gum is no longer required and clipboard history is handled natively by
# alis-native clipboard (cliphist / wl-clipboard are optional legacy fallbacks).

# darkly - Qt theme (download .deb matching Ubuntu/Debian version from GitHub)
if ${INSTALL_FONTS:-true}; then
  if ! dpkg -l 2>/dev/null | grep -qE '^ii[[:space:]]+darkly([[:space:]:]|$)'; then
    log_info "Installing darkly theme from GitHub..."
    _darkly_release_json="$(curl -fsSL "https://api.github.com/repos/Bali10050/darkly/releases/latest" 2>/dev/null || true)"
    _darkly_patterns=()
    if $IS_UBUNTU && [[ -n "$UBUNTU_VERSION" ]]; then
      _darkly_patterns+=("kubuntu-${UBUNTU_VERSION}.*_${ARCH}\\.deb$" "kubuntu.*_${ARCH}\\.deb$" "ubuntu.*_${ARCH}\\.deb$" "debian.*_${ARCH}\\.deb$")
    elif $IS_DEBIAN && [[ -n "$DEBIAN_VERSION" ]]; then
      _deb_major="${DEBIAN_VERSION%%.*}"
      _darkly_patterns+=("debian${_deb_major}.*_${ARCH}\\.deb$" "debian.*_${ARCH}\\.deb$")
    else
      _darkly_patterns+=("debian.*_${ARCH}\\.deb$")
    fi

    DARKLY_DEB_URL=""
    if [[ -n "$_darkly_release_json" ]] && command -v jq &>/dev/null; then
      for _pat in "${_darkly_patterns[@]}"; do
        DARKLY_DEB_URL="$(printf '%s' "$_darkly_release_json" | \
          jq -r --arg re "$_pat" '.assets[]? | select(.name | test($re)) | .browser_download_url' 2>/dev/null | head -1 || true)"
        [[ -n "$DARKLY_DEB_URL" && "$DARKLY_DEB_URL" != "null" ]] && break
        DARKLY_DEB_URL=""
      done
    fi

    # Fallback without GitHub REST API (avoids 60 req/hr unauthenticated rate limit)
    if [[ -z "$DARKLY_DEB_URL" ]]; then
      _darkly_latest_url="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/Bali10050/darkly/releases/latest" 2>/dev/null || true)"
      _darkly_tag="${_darkly_latest_url##*/}"
      _darkly_ver="${_darkly_tag#v}"
      if [[ -n "$_darkly_tag" && -n "$_darkly_ver" && "$_darkly_tag" != "latest" ]]; then
        _darkly_direct_names=()
        if $IS_UBUNTU && [[ -n "$UBUNTU_VERSION" ]]; then
          _darkly_direct_names+=("darkly-${_darkly_ver}_kubuntu-${UBUNTU_VERSION}_${ARCH}.deb" "darkly-${_darkly_ver}_debian13_${ARCH}.deb")
        elif $IS_DEBIAN && [[ -n "$DEBIAN_VERSION" ]]; then
          _darkly_direct_names+=("darkly-${_darkly_ver}_debian${DEBIAN_VERSION%%.*}_${ARCH}.deb" "darkly-${_darkly_ver}_debian13_${ARCH}.deb")
        else
          _darkly_direct_names+=("darkly-${_darkly_ver}_debian13_${ARCH}.deb")
        fi
        for _dname in "${_darkly_direct_names[@]}"; do
          _cand="https://github.com/Bali10050/darkly/releases/download/${_darkly_tag}/${_dname}"
          if curl -fsSLI "$_cand" >/dev/null 2>&1; then
            DARKLY_DEB_URL="$_cand"
            break
          fi
        done
      fi
    fi

    if [[ -n "$DARKLY_DEB_URL" && "$DARKLY_DEB_URL" != "null" ]]; then
      TEMP_DEB="/tmp/darkly-$$.deb"
      if curl -fsSL -o "$TEMP_DEB" "$DARKLY_DEB_URL"; then
        _deb_dpkg -i "$TEMP_DEB" || _deb_apt install -f -y
        rm -f "$TEMP_DEB"
        log_success "darkly installed"
      else
        rm -f "$TEMP_DEB"
        log_warning "Failed to download darkly package from $DARKLY_DEB_URL"
      fi
    else
      log_warning "Could not locate matching darkly .deb release asset"
    fi
  fi
fi

# adw-gtk3 - GTK3/4 theme (download tarball from GitHub)
if ${INSTALL_FONTS:-true}; then
  THEME_DIR="$HOME/.local/share/themes"
  if [[ ! -d "$THEME_DIR/adw-gtk3" ]]; then
    log_info "Installing adw-gtk3 theme from GitHub..."
    mkdir -p "$THEME_DIR"

    ADW_GTK3_URL=""
    if command -v jq &>/dev/null; then
      ADW_GTK3_URL="$(curl -fsSL "https://api.github.com/repos/lassekongo83/adw-gtk3/releases/latest" 2>/dev/null | \
        jq -r '.assets[]? | select(.name | test("adw-gtk3.*\\.tar\\.xz$")) | .browser_download_url' 2>/dev/null | head -1 || true)"
    fi
    if [[ -z "$ADW_GTK3_URL" || "$ADW_GTK3_URL" == "null" ]]; then
      _adw_latest="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/lassekongo83/adw-gtk3/releases/latest" 2>/dev/null || true)"
      _adw_tag="${_adw_latest##*/}"
      if [[ -n "$_adw_tag" && "$_adw_tag" != "latest" ]]; then
        _adw_cand="https://github.com/lassekongo83/adw-gtk3/releases/download/${_adw_tag}/adw-gtk3${_adw_tag}.tar.xz"
        curl -fsSLI "$_adw_cand" >/dev/null 2>&1 && ADW_GTK3_URL="$_adw_cand"
      fi
    fi

    if [[ -n "$ADW_GTK3_URL" && "$ADW_GTK3_URL" != "null" ]]; then
      TEMP_DIR="/tmp/adw-gtk3-$$"
      mkdir -p "$TEMP_DIR"

      if curl -fsSL -o "$TEMP_DIR/adw-gtk3.tar.xz" "$ADW_GTK3_URL"; then
        tar -xJf "$TEMP_DIR/adw-gtk3.tar.xz" -C "$THEME_DIR"
        log_success "adw-gtk3 theme installed"
      fi

      rm -rf "$TEMP_DIR"
    else
      log_warning "Could not find adw-gtk3 release"
    fi
  fi
fi

# twemoji-color-font - Twitter emoji font (download .deb from GitHub)
if ${INSTALL_FONTS:-true}; then
  if ! fc-list | grep -qi "Twemoji"; then
    log_info "Installing twemoji-color-font from GitHub..."
    TWEMOJI_DEB_URL=""
    if command -v jq &>/dev/null; then
      TWEMOJI_DEB_URL="$(curl -fsSL "https://api.github.com/repos/13rac1/twemoji-color-font/releases/latest" 2>/dev/null | \
        jq -r '.assets[]? | select(.name | test("fonts-twemoji-svginot.*_all\\.deb$")) | .browser_download_url' 2>/dev/null | head -1 || true)"
    fi
    if [[ -z "$TWEMOJI_DEB_URL" || "$TWEMOJI_DEB_URL" == "null" ]]; then
      _tw_latest="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/13rac1/twemoji-color-font/releases/latest" 2>/dev/null || true)"
      _tw_tag="${_tw_latest##*/}"
      _tw_ver="${_tw_tag#v}"
      if [[ -n "$_tw_tag" && -n "$_tw_ver" && "$_tw_tag" != "latest" ]]; then
        _tw_cand="https://github.com/13rac1/twemoji-color-font/releases/download/${_tw_tag}/fonts-twemoji-svginot_${_tw_ver}_all.deb"
        curl -fsSLI "$_tw_cand" >/dev/null 2>&1 && TWEMOJI_DEB_URL="$_tw_cand"
      fi
    fi

    if [[ -n "$TWEMOJI_DEB_URL" && "$TWEMOJI_DEB_URL" != "null" ]]; then
      TEMP_DEB="/tmp/twemoji-$$.deb"
      if curl -fsSL -o "$TEMP_DEB" "$TWEMOJI_DEB_URL"; then
        _deb_dpkg -i "$TEMP_DEB" || _deb_apt install -f -y
        rm -f "$TEMP_DEB"
        log_success "twemoji-color-font installed"
      fi
    else
      log_warning "Could not find twemoji-color-font release"
    fi
  fi
fi

# Note: screenshot annotation is handled by Alis's built-in AnnotationEditor.qml
# (swappy is an optional legacy fallback and no longer compiled by default).

#####################################################################################
# Install Rust toolchain (needed for niri, quickshell, xwayland-satellite)
#####################################################################################
tui_info "Setting up Rust toolchain..."

# Ensure cargo is in PATH (may have been installed in previous run)
[[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"

_rust_ver_ok=false
if command -v cargo &>/dev/null && command -v rustc &>/dev/null; then
  _rustc_ver="$(rustc --version 2>/dev/null | awk '{print $2}')"
  if [[ -n "$_rustc_ver" ]] && [[ "$(printf '%s\n1.95.0\n' "$_rustc_ver" | sort -V | head -n1)" == "1.95.0" ]]; then
    _rust_ver_ok=true
  else
    log_warning "Found rustc ${_rustc_ver:-unknown}, but Alis requires Rust >= 1.95"
  fi
fi

if ! $_rust_ver_ok; then
  log_info "Installing Rust >= 1.95 via rustup..."
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
  source "$HOME/.cargo/env"
fi

#####################################################################################
# Install uv (Python package manager) - from official installer
#####################################################################################
tui_info "Installing uv (Python package manager)..."

# Ensure ~/.local/bin is in PATH (uv installs there)
export PATH="$HOME/.local/bin:$PATH"

if ! command -v uv &>/dev/null; then
  curl -LsSf https://astral.sh/uv/install.sh | sh 2>/dev/null || {
    if command -v cargo &>/dev/null; then
      cargo install uv
    fi
  }
  # Re-add to PATH after install
  export PATH="$HOME/.local/bin:$PATH"
fi

#####################################################################################
# Install Niri (PPA for Ubuntu 25.10+, compile for others)
#####################################################################################
tui_info "Installing Niri compositor..."

if ! command -v niri &>/dev/null; then
  # Check for Ubuntu 25.10+ which has PPA available
  if $IS_UBUNTU && [[ "${UBUNTU_VERSION%%.*}" -ge 25 ]]; then
    log_success "Ubuntu 25.10+ detected — using PPA (no compilation!)"
    if ! grep -q "avengemedia/danklinux" /etc/apt/sources.list.d/* 2>/dev/null; then
      if ensure_add_apt_repository; then
        sudo env DEBIAN_FRONTEND=noninteractive add-apt-repository -y ppa:avengemedia/danklinux || {
          log_warning "PPA failed, falling back to source compilation"
        }
        _deb_apt update
      else
        log_warning "add-apt-repository unavailable, skipping PPA"
      fi
    fi
    if _deb_apt install -y niri 2>/dev/null; then
      log_success "Niri installed from PPA!"
    fi
  fi

  # Try distro repositories (PikaOS/derivatives may ship niri)
  if ! command -v niri &>/dev/null; then
    if apt_pkg_available niri; then
      if _deb_apt install $installflags niri 2>/dev/null; then
        log_success "Niri installed from distro repositories"
      fi
    fi
  fi

  # If still not installed, compile from source
  if ! command -v niri &>/dev/null; then
    log_info "Niri not in repos — compiling from source..."

    log_info "Installing Niri build dependencies..."

    NIRI_BUILD_DEPS=(
      gcc
      clang
      libudev-dev
      libgbm-dev
      libxkbcommon-dev
      libegl1-mesa-dev
      libwayland-dev
      libinput-dev
      libdbus-1-dev
      libsystemd-dev
      libseat-dev
      libpipewire-0.3-dev
      libpango1.0-dev
    )

    # libdisplay-info-dev: available in trixie/sid and Ubuntu 24.04+, backports for bookworm
    if apt_pkg_available libdisplay-info-dev; then
      NIRI_BUILD_DEPS+=(libdisplay-info-dev)
    else
      log_warning "libdisplay-info-dev not in repos, trying backports..."
      # Try to enable backports for bookworm
      if $IS_DEBIAN && [[ "$DEBIAN_VERSION" == 12* ]]; then
        echo "deb http://deb.debian.org/debian bookworm-backports main" | sudo tee /etc/apt/sources.list.d/backports.list
        _deb_apt update
        _deb_apt install $installflags -t bookworm-backports libdisplay-info-dev 2>/dev/null || true
      fi
    fi

    _deb_apt install $installflags "${NIRI_BUILD_DEPS[@]}" 2>/dev/null || {
      log_warning "Some niri deps failed, trying individually..."
      for pkg in "${NIRI_BUILD_DEPS[@]}"; do
        _deb_apt install $installflags "$pkg" 2>/dev/null || true
      done
    }

_deb_build_jobs() {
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
_DEB_BUILD_JOBS="$(_deb_build_jobs)"
_DEB_BUILD_BASE="${ALIS_BUILD_TMPDIR:-${XDG_CACHE_HOME:-$HOME/.cache}/alis-build}"
mkdir -p "$_DEB_BUILD_BASE"

    NIRI_BUILD_DIR="${_DEB_BUILD_BASE}/niri-build-$$"

    log_info "Cloning Niri..."
    if git clone --depth 1 https://github.com/YaLTeR/niri.git "$NIRI_BUILD_DIR"; then
      log_info "Building Niri (this may take a while)..."
      cd "$NIRI_BUILD_DIR"
      if CARGO_BUILD_JOBS="$_DEB_BUILD_JOBS" cargo build --release; then
        log_info "Installing Niri..."
        sudo install -Dm755 target/release/niri /usr/local/bin/niri
        [[ -f resources/niri-session ]] && sudo install -Dm755 resources/niri-session /usr/local/bin/niri-session
        [[ -f resources/niri.desktop ]] && sudo install -Dm644 resources/niri.desktop /usr/share/wayland-sessions/niri.desktop
        [[ -f resources/niri.service ]] && sudo install -Dm644 resources/niri.service /usr/lib/systemd/user/niri.service
        [[ -f resources/niri-shutdown.target ]] && sudo install -Dm644 resources/niri-shutdown.target /usr/lib/systemd/user/niri-shutdown.target
        [[ -f resources/niri-portals.conf ]] && sudo install -Dm644 resources/niri-portals.conf /usr/share/xdg-desktop-portal/niri-portals.conf
        log_success "Niri installed!"
      else
        log_error "Niri build failed!"
      fi
      cd "${REPO_ROOT}"
      rm -rf "$NIRI_BUILD_DIR"
    else
      log_error "Failed to clone Niri repository"
    fi
  fi
else
  log_success "Niri already installed"
fi

#####################################################################################
# Install xwayland-satellite
#####################################################################################
if ! command -v xwayland-satellite &>/dev/null; then
  log_info "Installing xwayland-satellite..."

  # Try distro repositories first
  if apt_pkg_available xwayland-satellite; then
    if _deb_apt install $installflags xwayland-satellite 2>/dev/null; then
      log_success "xwayland-satellite installed from distro repositories"
    fi
  fi

  if command -v xwayland-satellite &>/dev/null; then
    true
  else

  # Install xwayland-satellite build dependencies
  _deb_apt install $installflags \
    libxcb1-dev \
    libxcb-cursor-dev \
    libxcb-composite0-dev \
    libxcb-render0-dev \
    libxcb-xfixes0-dev \
    libclang-dev 2>/dev/null || true

  # xwayland-satellite is not on crates.io, must compile from source
  _DEB_BUILD_BASE="${ALIS_BUILD_TMPDIR:-${XDG_CACHE_HOME:-$HOME/.cache}/alis-build}"
  mkdir -p "$_DEB_BUILD_BASE"
  XWSAT_BUILD_DIR="${_DEB_BUILD_BASE}/xwayland-satellite-build-$$"
  if git clone --depth 1 https://github.com/Supreeeme/xwayland-satellite.git "$XWSAT_BUILD_DIR"; then
    cd "$XWSAT_BUILD_DIR"
    if CARGO_BUILD_JOBS="${_DEB_BUILD_JOBS:-2}" cargo build --release; then
      sudo cp target/release/xwayland-satellite /usr/local/bin/
      log_success "xwayland-satellite installed"
    else
      log_warning "xwayland-satellite build failed"
    fi
    cd "${REPO_ROOT}"
    rm -rf "$XWSAT_BUILD_DIR"
  fi
  fi
fi

# Wallpaper transitions are rendered internally by Alis's Qt6 shader crossfader;
# external `awww` is optional and no longer compiled by default.


#####################################################################################
# Install Quickshell (must compile - no prebuilt binaries)
#####################################################################################
tui_info "Installing Quickshell..."

_deb_qs_ver_ok() {
  command -v qs &>/dev/null || return 1
  local _v
  _v="$(timeout 5 env QT_QPA_PLATFORM=offscreen qs --version 2>&1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
  [[ -n "$_v" ]] && [[ "$(printf '%s\n0.3.0\n' "$_v" | sort -V | head -n1)" == "0.3.0" ]]
}

if ! _deb_qs_ver_ok; then
  # Try distro repositories first only if >= 0.3.0
  if apt_pkg_available quickshell; then
    _deb_repo_qs_ver="$(apt-cache policy quickshell 2>/dev/null | awk '/Candidate:/ {print $2; exit}' | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1 || true)"
    if [[ -n "$_deb_repo_qs_ver" ]] && [[ "$(printf '%s\n0.3.0\n' "$_deb_repo_qs_ver" | sort -V | head -n1)" == "0.3.0" ]]; then
      _deb_apt install $installflags quickshell 2>/dev/null || true
    fi
  fi

  if ! _deb_qs_ver_ok; then
    log_info "Quickshell >= 0.3.0 not in repos — compiling from source..."

  log_info "Installing Quickshell build dependencies..."

  # Base dependencies (always required)
  QUICKSHELL_BASE_DEPS=(
    cmake
    ninja-build
    pkg-config
    spirv-tools
    libvulkan-dev
    glslang-tools
    # Qt6 core
    qt6-base-dev
    qt6-base-private-dev
    qt6-declarative-dev
    qt6-declarative-private-dev
    libqt6svg6-dev
    # Wayland support
    qt6-wayland-dev
    libwayland-dev
    wayland-protocols
    # Optional but recommended
    libjemalloc-dev
    libpipewire-0.3-dev
    libpam0g-dev
    libdrm-dev
    libgbm-dev
    libxcb1-dev
  )

  # qt6-wayland-private-dev: only in trixie/sid, not bookworm
  if apt_pkg_available qt6-wayland-private-dev; then
    QUICKSHELL_BASE_DEPS+=(qt6-wayland-private-dev)
  fi

  # Qt6 ShaderTools - package name varies by distro/version
  # trixie/sid: qt6-shadertools-dev
  # bookworm: libqt6shadertools6-dev (may not exist)
  # Ubuntu 24.04+: qt6-shadertools-dev
  SHADERTOOLS_INSTALLED=false
  for pkg in qt6-shadertools-dev libqt6shadertools6-dev; do
    if apt_pkg_available "$pkg"; then
      QUICKSHELL_BASE_DEPS+=("$pkg")
      SHADERTOOLS_INSTALLED=true
      break
    fi
  done

  if ! $SHADERTOOLS_INSTALLED; then
    log_warning "Qt6 ShaderTools not found — Quickshell may fail to build"
    log_warning "Consider upgrading to Debian trixie/sid or Ubuntu 24.04+"
  fi

  # cli11 and polkit-qt6 - package names vary by distro/version
  for pkg in libcli11-dev cli11-dev; do
    if apt_pkg_available "$pkg"; then
      QUICKSHELL_BASE_DEPS+=("$pkg")
      break
    fi
  done
  for pkg in libpolkit-qt6-1-dev libpolkit-agent-1-dev libpolkit-gobject-1-dev; do
    if apt_pkg_available "$pkg"; then
      QUICKSHELL_BASE_DEPS+=("$pkg")
    fi
  done

  _deb_apt install $installflags "${QUICKSHELL_BASE_DEPS[@]}" 2>/dev/null || {
    log_warning "Some quickshell deps failed, trying individually..."
    for pkg in "${QUICKSHELL_BASE_DEPS[@]}"; do
      _deb_apt install $installflags "$pkg" 2>/dev/null || true
    done
  }

  _DEB_BUILD_BASE="${ALIS_BUILD_TMPDIR:-${XDG_CACHE_HOME:-$HOME/.cache}/alis-build}"
  mkdir -p "$_DEB_BUILD_BASE"
  QUICKSHELL_BUILD_DIR="${_DEB_BUILD_BASE}/quickshell-build-$$"
  _QS_REF="${ALIS_QUICKSHELL_REF:-v0.3.2}"
  _QS_URL="${ALIS_QUICKSHELL_URL:-https://git.outfoxxed.me/quickshell/quickshell.git}"
  _QS_JOBS="${_DEB_BUILD_JOBS:-$(awk '/MemTotal:/ {j=int($2/1024/1600); print (j<1?1:j)}' /proc/meminfo 2>/dev/null || echo 2)}"

  log_info "Cloning Quickshell (${_QS_REF})..."
  if git clone --depth 1 --branch "$_QS_REF" "$_QS_URL" "$QUICKSHELL_BUILD_DIR"; then
    log_info "Building Quickshell (${_QS_REF}, -j${_QS_JOBS})..."
    cd "$QUICKSHELL_BUILD_DIR"
    if [[ -d "${REPO_ROOT}/patches/quickshell" ]]; then
      for _qs_patch in "${REPO_ROOT}/patches/quickshell"/*.patch; do
        [[ -f "$_qs_patch" ]] || continue
        if patch -Np1 --dry-run -s <"$_qs_patch" >/dev/null 2>&1; then
          patch -Np1 <"$_qs_patch"
        fi
      done
    fi
    _deb_multiarch="$(dpkg-architecture -qDEB_HOST_MULTIARCH 2>/dev/null || echo x86_64-linux-gnu)"
    if cmake -B build -G Ninja \
      -DCMAKE_BUILD_TYPE=Release \
      -DCMAKE_INSTALL_PREFIX=/usr/local \
      -DINSTALL_QML_PREFIX="lib/${_deb_multiarch}/qt6/qml" \
      -DCRASH_HANDLER=OFF \
      -DCRASH_REPORTER=OFF \
      -DDISTRIBUTOR="Alis Pinned Runtime (${_QS_REF})" \
      -DSERVICE_PIPEWIRE=ON \
      -DSERVICE_PAM=ON && cmake --build build -j"${_QS_JOBS}"; then
      sudo cmake --install build
      log_success "Quickshell installed!"
    else
      log_error "Quickshell build failed!"
    fi
    cd "${REPO_ROOT}"
    rm -rf "$QUICKSHELL_BUILD_DIR"
  else
    log_error "Failed to clone Quickshell repository"
  fi
  fi
else
  log_success "Quickshell already installed"
fi

# Audio spectrum visualization is handled natively by alis-native audio spectrum;
# external `cava` is optional and no longer compiled by default.

#####################################################################################
# Install critical fonts
#####################################################################################
tui_info "Installing critical fonts..."

FONT_DIR="$HOME/.local/share/fonts"
mkdir -p "$FONT_DIR"

# Install open-licensed fonts bundled inside the repository first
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

# JetBrains Mono Nerd Font
if ! fc-list | grep -qi "JetBrainsMono Nerd"; then
  log_info "Downloading JetBrains Mono Nerd Font..."

  NERD_FONTS_URL="https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip"
  TEMP_DIR="/tmp/nerdfonts-$$"
  mkdir -p "$TEMP_DIR"

  if curl -fsSL -o "$TEMP_DIR/JetBrainsMono.zip" "$NERD_FONTS_URL"; then
    unzip -o "$TEMP_DIR/JetBrainsMono.zip" -d "$FONT_DIR" >/dev/null 2>&1
    fc-cache -f "$FONT_DIR"
    log_success "JetBrains Mono Nerd Font installed"
  fi

  rm -rf "$TEMP_DIR"
fi

# Material Symbols fonts (CRITICAL - UI icons)
if ! fc-list | grep -qi "Material Symbols Rounded"; then
  log_info "Downloading Material Symbols Rounded font..."

  MATERIAL_URL="https://raw.githubusercontent.com/google/material-design-icons/master/variablefont/MaterialSymbolsRounded%5BFILL%2CGRAD%2Copsz%2Cwght%5D.ttf"

  if curl -fsSL -o "$FONT_DIR/MaterialSymbolsRounded.ttf" "$MATERIAL_URL"; then
    log_success "Material Symbols Rounded font installed"
  else
    log_error "CRITICAL: Could not download Material Symbols — UI icons will be broken!"
  fi
fi

if ! fc-list | grep -qi "Material Symbols Outlined"; then
  log_info "Downloading Material Symbols Outlined font..."

  MATERIAL_URL="https://raw.githubusercontent.com/google/material-design-icons/master/variablefont/MaterialSymbolsOutlined%5BFILL%2CGRAD%2Copsz%2Cwght%5D.ttf"

  if curl -fsSL -o "$FONT_DIR/MaterialSymbolsOutlined.ttf" "$MATERIAL_URL"; then
    log_success "Material Symbols Outlined font installed"
  fi
fi

# Refresh font cache
fc-cache -f "$FONT_DIR" 2>/dev/null

#####################################################################################
# Icon themes (WhiteSur, MacTahoe)
#####################################################################################
tui_info "Installing icon themes..."

ICON_DIR="$HOME/.local/share/icons"
mkdir -p "$ICON_DIR"

# WhiteSur icon theme
if [[ ! -d "$ICON_DIR/WhiteSur-dark" ]]; then
  log_info "Installing WhiteSur icon theme..."

  TEMP_DIR="/tmp/whitesur-icons-$$"
  mkdir -p "$TEMP_DIR"

  if curl -fsSL -o "$TEMP_DIR/whitesur.tar.gz" \
    "https://github.com/vinceliuice/WhiteSur-icon-theme/archive/refs/heads/master.tar.gz"; then
    tar -xzf "$TEMP_DIR/whitesur.tar.gz" -C "$TEMP_DIR"
    cd "$TEMP_DIR/WhiteSur-icon-theme-master"
    ./install.sh -d "$ICON_DIR" -t default >/dev/null 2>&1 || {
      cp -r src/WhiteSur "$ICON_DIR/WhiteSur" 2>/dev/null || true
      cp -r src/WhiteSur-dark "$ICON_DIR/WhiteSur-dark" 2>/dev/null || true
      cp -r src/WhiteSur-light "$ICON_DIR/WhiteSur-light" 2>/dev/null || true
    }
    cd - >/dev/null
    log_success "WhiteSur icon theme installed"
  fi

  rm -rf "$TEMP_DIR"
fi

# MacTahoe icon theme (dock icons)
if [[ ! -d "$ICON_DIR/MacTahoe" ]]; then
  log_info "Installing MacTahoe icon theme..."

  TEMP_DIR="/tmp/mactahoe-icons-$$"
  mkdir -p "$TEMP_DIR"

  if curl -fsSL -o "$TEMP_DIR/mactahoe.tar.gz" \
    "https://github.com/vinceliuice/MacTahoe-icon-theme/archive/refs/heads/main.tar.gz"; then
    tar -xzf "$TEMP_DIR/mactahoe.tar.gz" -C "$TEMP_DIR"
    cd "$TEMP_DIR/MacTahoe-icon-theme-main"
    ./install.sh -d "$ICON_DIR" >/dev/null 2>&1 || {
      cp -r src/MacTahoe "$ICON_DIR/MacTahoe" 2>/dev/null || true
    }
    cd - >/dev/null
    log_success "MacTahoe icon theme installed"
  fi

  rm -rf "$TEMP_DIR"
fi

#####################################################################################
# Cursor themes (Bibata, Capitaine)
#####################################################################################
tui_info "Installing cursor themes..."

CURSOR_DIR="$HOME/.local/share/icons"

# Bibata Modern Classic cursor (direct latest download URL avoids GitHub REST API rate limits)
if [[ ! -d "$CURSOR_DIR/Bibata-Modern-Classic" ]]; then
  log_info "Installing Bibata Modern Classic cursor..."

  BIBATA_URL="https://github.com/ful1e5/Bibata_Cursor/releases/latest/download/Bibata-Modern-Classic.tar.xz"
  TEMP_DIR="/tmp/bibata-$$"
  mkdir -p "$TEMP_DIR"

  if curl -fsSL -o "$TEMP_DIR/bibata.tar.xz" "$BIBATA_URL" 2>/dev/null; then
    tar -xJf "$TEMP_DIR/bibata.tar.xz" -C "$CURSOR_DIR"
    log_success "Bibata Modern Classic cursor installed"
  fi

  rm -rf "$TEMP_DIR"
fi

# Bibata Modern Ice cursor
if [[ ! -d "$CURSOR_DIR/Bibata-Modern-Ice" ]]; then
  log_info "Installing Bibata Modern Ice cursor..."

  BIBATA_URL="https://github.com/ful1e5/Bibata_Cursor/releases/latest/download/Bibata-Modern-Ice.tar.xz"
  TEMP_DIR="/tmp/bibata-ice-$$"
  mkdir -p "$TEMP_DIR"

  if curl -fsSL -o "$TEMP_DIR/bibata.tar.xz" "$BIBATA_URL" 2>/dev/null; then
    tar -xJf "$TEMP_DIR/bibata.tar.xz" -C "$CURSOR_DIR"
    log_success "Bibata Modern Ice cursor installed"
  fi

  rm -rf "$TEMP_DIR"
fi

# Capitaine cursors (download from sainnhe fork with extra variants)
if [[ ! -d "$CURSOR_DIR/capitaine-cursors-light" ]]; then
  log_info "Installing Capitaine cursors..."

  CAPITAINE_URL="https://github.com/sainnhe/capitaine-cursors/releases/latest/download/Linux.zip"
  TEMP_DIR="/tmp/capitaine-$$"
  mkdir -p "$TEMP_DIR"

  if curl -fsSL -o "$TEMP_DIR/capitaine.zip" "$CAPITAINE_URL" 2>/dev/null; then
    unzip -o "$TEMP_DIR/capitaine.zip" -d "$TEMP_DIR" >/dev/null 2>&1
    # Copy all cursor variants to icons dir
    for variant in "$TEMP_DIR"/capitaine-cursors*; do
      [[ -d "$variant" ]] && cp -r "$variant" "$CURSOR_DIR/"
    done
    # Also copy Capitaine Cursors variants (with spaces in name)
    for variant in "$TEMP_DIR"/Capitaine\ Cursors*; do
      [[ -d "$variant" ]] && cp -r "$variant" "$CURSOR_DIR/"
    done
    log_success "Capitaine cursors installed"
  else
    log_warning "Could not download Capitaine cursors release"
  fi

  rm -rf "$TEMP_DIR"
fi

#####################################################################################
# Python environment setup
#####################################################################################
showfun install-python-packages
v install-python-packages

#####################################################################################
# Post-install summary
#####################################################################################
echo ""
log_success "════════════════════════════════════════════════════════════════"
log_success "  Debian/Ubuntu dependencies installed!"
log_success "════════════════════════════════════════════════════════════════"
echo ""

if [[ ${#MISSING_REPO_PKGS[@]} -gt 0 ]]; then
  log_warning "Packages missing from current repositories:"
  printf '  - %s\n' $(printf "%s\n" "${MISSING_REPO_PKGS[@]}" | awk 'NF{print $1}' | sort -u)
  echo ""
fi
log_info "Installed from GitHub releases (no compilation):"
echo "  - darkly"
echo "  - twemoji-color-font (fallback), adw-gtk3 theme"
echo "  - Bundled open fonts + JetBrains Mono Nerd Font"
echo "  - WhiteSur, MacTahoe icon themes"
echo "  - Bibata, Capitaine cursor themes"
echo ""
log_info "Compiled from source:"
echo "  - niri, quickshell, xwayland-satellite"
echo ""

# Verify critical commands
tui_info "Verifying installation:"
for cmd in qs niri xwayland-satellite; do
  if command -v "$cmd" &>/dev/null; then
    log_success "$cmd"
  else
    log_error "$cmd not found"
  fi
done
echo ""

# Note: Alis QML targets Qt 6.6+ directly; legacy regex rewriting via
# compat-debian.sh is retired because regex substitution corrupts JS object
# literals and runs prior to file deployment.

# PATH reminder
if [[ ":$PATH:" != *":$HOME/.cargo/bin:"* ]] || [[ ":$PATH:" != *":$HOME/.local/bin:"* ]]; then
  log_info "Add to your shell config (~/.bashrc or ~/.config/fish/config.fish):"
  echo '  export PATH="$HOME/.cargo/bin:$HOME/.local/bin:$PATH"'
  echo ""
fi
