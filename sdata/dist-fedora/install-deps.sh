# Install dependencies for Alis on Fedora-based systems
# This script is meant to be sourced, not run directly.

# shellcheck shell=bash

#####################################################################################
# Verify we're on Fedora
#####################################################################################
if ! command -v dnf >/dev/null 2>&1; then
  printf "${STY_RED}[$0]: dnf not found. This script is for Fedora-based systems only.${STY_RST}\n"
  exit 1
fi

# Check for immutable variants
if is_immutable_distro 2>/dev/null; then
  printf "${STY_YELLOW}[$0]: Detected immutable Fedora variant (${OS_SPECIFIC_ID}).${STY_RST}\n"
  printf "${STY_YELLOW}[$0]: You may need to use rpm-ostree or toolbox for some packages.${STY_RST}\n"
  printf "${STY_YELLOW}[$0]: Consider using Flatpak for applications where available.${STY_RST}\n"
  echo ""
fi

# Detect Fedora version
FEDORA_VERSION=$(rpm -E %fedora)
tui_info "Detected Fedora ${FEDORA_VERSION}"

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
    [wlsunset]="wlsunset"
    [dunstify]="dunst"
    [fish]="fish"
    [magick]="ImageMagick"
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

  _fed_installflags=""
  $ask || _fed_installflags="-y --skip-unavailable"

  _fed_miss_cmds=()
  _fed_miss_pkgs=()
  read -r -a _fed_miss_cmds <<<"$ONLY_MISSING_DEPS"
  for cmd in "${_fed_miss_cmds[@]}"; do
    _fed_pkg="${cmd_to_pkg[$cmd]:-$cmd}"
    [[ " ${_fed_miss_pkgs[*]} " == *" ${_fed_pkg} "* ]] || _fed_miss_pkgs+=("$_fed_pkg")
  done

  if [[ ${#_fed_miss_pkgs[@]} -gt 0 ]]; then
    case ${SKIP_SYSUPDATE:-false} in
      true) log_info "Skipping system update" ;;
      *) v sudo dnf upgrade -y --refresh ;;
    esac

    # quickshell and niri come from COPR on Fedora; ensure repos are enabled
    if [[ " ${_fed_miss_pkgs[*]} " == *" quickshell " ]]; then
      dnf copr list --enabled 2>/dev/null | grep -q "errornointernet/quickshell" || \
        v sudo dnf copr enable -y errornointernet/quickshell
    fi
    if [[ " ${_fed_miss_pkgs[*]} " == *" niri " ]]; then
      dnf copr list --enabled 2>/dev/null | grep -q "yalter/niri" || \
        v sudo dnf copr enable -y yalter/niri
    fi

    v sudo dnf install $_fed_installflags "${_fed_miss_pkgs[@]}"
  fi

  unset ONLY_MISSING_DEPS
  return 0
fi

#####################################################################################
# System update (optional)
#####################################################################################
case ${SKIP_SYSUPDATE:-false} in
  true)
    log_info "Skipping system update"
    ;;
  *)
    tui_info "Updating system..."
    v sudo dnf upgrade -y --refresh
    ;;
esac

#####################################################################################
# Enable required COPR repositories
#####################################################################################
tui_info "Enabling COPR repositories..."

# Quickshell (CRITICAL) - PRECOMPILED from errornointernet COPR (no compilation needed!)
if ! dnf copr list --enabled 2>/dev/null | grep -q "errornointernet/quickshell"; then
  log_info "Enabling Quickshell COPR (precompiled)..."
  v sudo dnf copr enable -y errornointernet/quickshell || {
    log_error "Failed to enable Quickshell COPR — install manually:"
    log_warning "https://copr.fedorainfracloud.org/coprs/errornointernet/quickshell/"
  }
fi

# Niri compositor
if ! dnf copr list --enabled 2>/dev/null | grep -q "yalter/niri"; then
  log_info "Enabling Niri COPR..."
  v sudo dnf copr enable -y yalter/niri
fi

#####################################################################################
# Enable RPM Fusion (for ffmpeg, etc.)
#####################################################################################
tui_info "Enabling RPM Fusion repositories..."

if ! rpm -q rpmfusion-free-release &>/dev/null; then
  v sudo dnf install -y \
    "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-${FEDORA_VERSION}.noarch.rpm"
fi

if ! rpm -q rpmfusion-nonfree-release &>/dev/null; then
  v sudo dnf install -y \
    "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-${FEDORA_VERSION}.noarch.rpm"
fi

#####################################################################################
# Install official repository packages
#####################################################################################
tui_info "Installing packages from repositories..."

# Core system packages (including Quickshell and Niri from COPR)
FEDORA_CORE_PKGS=(
  # Quickshell (from COPR - no compilation needed!)
  quickshell

  # Niri compositor (from COPR)
  niri

  # Build tools (needed for Python packages like dbus-python, pycairo, pygobject)
  gcc
  gcc-c++
  make
  meson
  ninja-build
  cmake
  pkg-config
  python3-devel
  rust
  cargo
  dbus-devel
  sqlite-devel
  cairo-devel
  cairo-gobject-devel
  gobject-introspection-devel
  gtk3-devel
  glib2-devel

  # Basic utilities (clipboard, screencopy, gamma, idle, audio spectrum,
  # image ops, and theming are handled natively by Alis's Rust binaries)
  coreutils
  curl
  wget
  ripgrep
  jq
  fish
  xdg-user-dirs
  xdg-utils
  rsync
  git
  unzip
  libnotify

  # XDG Portals
  xdg-desktop-portal
  xdg-desktop-portal-gtk
  xdg-desktop-portal-gnome

  # Polkit (Alis ships a built-in Quickshell Polkit authentication agent)
  polkit

  # Network
  NetworkManager
  nm-connection-editor
  gnome-keyring

  # File manager runtime/build dep (Alis Files built locally via GTK4-rs)
  gtk4-devel

  # Terminal - kitty is default, configurable in Settings
  kitty

  # X11 compatibility
  xwayland-satellite
)

# Qt6 packages (no KDE Frameworks QML / kirigami / syntax-highlighting needed)
FEDORA_QT6_PKGS=(
  qt6-qtbase
  qt6-qtdeclarative
  qt6-qtdeclarative-devel
  qt6-qtsvg
  qt6-qtwayland
  qt6-qt5compat
  qt6-qtmultimedia
  qt6-qtimageformats
  qt6-qtvirtualkeyboard
  qt6-qtpositioning
  qt6-qtsensors
  qt6-qttools

  # System libs
  jemalloc
  libxcb
  libdrm
  mesa-dri-drivers

  # Qt theming
  qt6ct
  plasma-integration
  kde-cli-tools
  kde-gtk-config
  breeze-gtk
)

# Audio packages (spectrum FFT handled natively by alis-native)
FEDORA_AUDIO_PKGS=(
  pipewire
  pipewire-pulseaudio
  pipewire-alsa
  pipewire-utils
  pulseaudio-utils
  sound-theme-freedesktop
  wireplumber
  plasma-browser-integration
  libdbusmenu-gtk3
  pavucontrol
  mpv
)

# Toolkit packages
FEDORA_TOOLKIT_PKGS=(
  file
  upower
  ddcutil
  geoclue2
  blueman
  fprintd
  tesseract
  tesseract-langpack-eng
  tesseract-langpack-spa
)

# Screen capture packages (screencopy & annotation editor built into Alis)
# Note: ffmpeg from rpmfusion conflicts with ffmpeg-free, use --allowerasing
FEDORA_SCREENCAPTURE_PKGS=(
  wf-recorder
)

# Font packages (UI/icon fonts are bundled in assets/fonts/)
FEDORA_FONT_PKGS=(
  fontconfig
  dejavu-fonts-all
  liberation-fonts
  google-noto-emoji-fonts
  jetbrains-mono-fonts-all
  glib2

  # Qt theming
  kvantum

  # Icon themes - fallbacks (always available from repos)
  hicolor-icon-theme
  adwaita-icon-theme
  papirus-icon-theme
)

installflags=""
$ask || installflags="-y --skip-unavailable"

# Install core packages
log_info "Installing core packages (Quickshell + Niri)..."
v sudo dnf install $installflags "${FEDORA_CORE_PKGS[@]}"

# Install Qt6 packages
log_info "Installing Qt6 packages..."
v sudo dnf install $installflags "${FEDORA_QT6_PKGS[@]}"

# Install based on flags
if ${INSTALL_AUDIO:-true}; then
  log_info "Installing audio packages..."
  v sudo dnf install $installflags "${FEDORA_AUDIO_PKGS[@]}"
fi

fedora_needs_power_profiles_daemon() {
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

if ${INSTALL_TOOLKIT:-true}; then
  if fedora_needs_power_profiles_daemon; then
    FEDORA_TOOLKIT_PKGS+=(power-profiles-daemon)
    log_info "No power profile provider or TLP detected — adding power-profiles-daemon"
  fi
  log_info "Installing toolkit packages..."
  v sudo dnf install $installflags "${FEDORA_TOOLKIT_PKGS[@]}"
fi

if ${INSTALL_SCREENCAPTURE:-true}; then
  log_info "Installing screen capture packages..."
  v sudo dnf install $installflags "${FEDORA_SCREENCAPTURE_PKGS[@]}"
  if ! command -v ffmpeg &>/dev/null; then
    log_info "Installing ffmpeg (allowing replacement of ffmpeg-free)..."
    sudo dnf install -y --allowerasing ffmpeg 2>/dev/null || \
      sudo dnf install -y ffmpeg-free 2>/dev/null || \
      log_warning "Could not install ffmpeg"
  fi
fi

if ${INSTALL_FONTS:-true}; then
  log_info "Installing font packages..."
  v sudo dnf install $installflags "${FEDORA_FONT_PKGS[@]}"
fi

#####################################################################################
# Install packages from GitHub releases (precompiled binaries)
#####################################################################################
tui_info "Installing packages from GitHub releases..."

ARCH=$(uname -m)
case "$ARCH" in
  x86_64) ARCH_SUFFIX="amd64" ;;
  aarch64) ARCH_SUFFIX="arm64" ;;
  *) ARCH_SUFFIX="$ARCH" ;;
esac

# Helper function to download and install from GitHub
install_github_binary() {
  local name="$1"
  local repo="$2"
  local asset_pattern="$3"
  local install_path="${4:-/usr/local/bin}"

  if command -v "$name" &>/dev/null; then
    log_success "$name already installed"
    return 0
  fi

  log_info "Installing $name from GitHub..."

  local download_url
  download_url=$(curl -s "https://api.github.com/repos/${repo}/releases/latest" | \
    jq -r ".assets[] | select(.name | test(\"${asset_pattern}\")) | .browser_download_url" | head -1)

  if [[ -z "$download_url" || "$download_url" == "null" ]]; then
    log_warning "Could not find $name binary, skipping"
    return 1
  fi

  local temp_dir="/tmp/${name}-install-$$"
  mkdir -p "$temp_dir"

  local filename=$(basename "$download_url")
  if curl -fsSL -o "$temp_dir/$filename" "$download_url"; then
    case "$filename" in
      *.tar.gz|*.tgz)
        tar -xzf "$temp_dir/$filename" -C "$temp_dir"
        local binary=$(find "$temp_dir" -type f -name "$name" -o -type f -executable | grep -v "\.tar" | head -1)
        [[ -n "$binary" ]] && sudo cp "$binary" "$install_path/$name"
        ;;
      *.zip)
        unzip -o "$temp_dir/$filename" -d "$temp_dir" >/dev/null
        local binary=$(find "$temp_dir" -type f -name "$name" | head -1)
        [[ -n "$binary" ]] && sudo cp "$binary" "$install_path/$name"
        ;;
      *.rpm)
        sudo dnf install -y "$temp_dir/$filename"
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
  fi

  rm -rf "$temp_dir"
}

# Wallpaper transitions are handled natively by Alis's built-in GPU shader;
# external `awww` is optional and no longer installed by default.

# darkly - Qt theme (COPR deltacopy/darkly first, fallback to GitHub release RPM)
if ${INSTALL_FONTS:-true}; then
  if ! rpm -q darkly &>/dev/null; then
    log_info "Installing darkly Qt style..."
    if sudo dnf copr enable -y deltacopy/darkly 2>/dev/null && sudo dnf install -y darkly 2>/dev/null; then
      log_success "darkly installed from COPR (deltacopy/darkly)"
    else
      _fed_darkly_json="$(curl -fsSL "https://api.github.com/repos/Bali10050/darkly/releases/latest" 2>/dev/null || true)"
      DARKLY_RPM_URL=""
      if [[ -n "$_fed_darkly_json" ]] && command -v jq &>/dev/null; then
        DARKLY_RPM_URL="$(printf '%s' "$_fed_darkly_json" | \
          jq -r ".assets[]? | select(.name | test(\"fc${FEDORA_VERSION}.*x86_64\\\\.rpm$\")) | .browser_download_url" 2>/dev/null | head -1 || true)"

        if [[ -z "$DARKLY_RPM_URL" || "$DARKLY_RPM_URL" == "null" ]]; then
          DARKLY_RPM_URL="$(printf '%s' "$_fed_darkly_json" | \
            jq -r '.assets[]? | select(.name | test("^darkly-[0-9].*\\.x86_64\\.rpm$") and (contains("openSUSE") | not)) | .browser_download_url' 2>/dev/null | head -1 || true)"
        fi
      fi

      if [[ -z "$DARKLY_RPM_URL" || "$DARKLY_RPM_URL" == "null" ]]; then
        _fed_darkly_latest="$(curl -fsSLI -o /dev/null -w '%{url_effective}' "https://github.com/Bali10050/darkly/releases/latest" 2>/dev/null || true)"
        _fed_darkly_tag="${_fed_darkly_latest##*/}"
        _fed_darkly_ver="${_fed_darkly_tag#v}"
        if [[ -n "$_fed_darkly_tag" && -n "$_fed_darkly_ver" && "$_fed_darkly_tag" != "latest" ]]; then
          _cand="https://github.com/Bali10050/darkly/releases/download/${_fed_darkly_tag}/darkly-${_fed_darkly_ver}.fc${FEDORA_VERSION}.x86_64.rpm"
          curl -fsSLI "$_cand" >/dev/null 2>&1 && DARKLY_RPM_URL="$_cand"
        fi
      fi

      if [[ -n "$DARKLY_RPM_URL" && "$DARKLY_RPM_URL" != "null" ]]; then
        sudo dnf install -y "$DARKLY_RPM_URL" || log_warning "darkly RPM install failed"
      else
        log_warning "darkly RPM not found for Fedora ${FEDORA_VERSION}"
      fi
    fi
  fi
fi

# Core runtime uses Alis's compiled Rust helpers — no uv / Python .venv required.

#####################################################################################
# Install critical fonts
#####################################################################################
tui_info "Installing critical fonts..."

FONT_DIR="$HOME/.local/share/fonts"
mkdir -p "$FONT_DIR"

# Material Symbols Rounded (icons) - this is the font Alis actually uses
if ! fc-list | grep -qi "Material Symbols Rounded"; then
  log_info "Downloading Material Symbols Rounded font..."

  # Direct download from raw.githubusercontent
  MATERIAL_URL="https://raw.githubusercontent.com/google/material-design-icons/master/variablefont/MaterialSymbolsRounded%5BFILL%2CGRAD%2Copsz%2Cwght%5D.ttf"

  if curl -fsSL -o "$FONT_DIR/MaterialSymbolsRounded.ttf" "$MATERIAL_URL"; then
    fc-cache -fv "$FONT_DIR" 2>/dev/null
    log_success "Material Symbols Rounded font installed"
  else
    log_warning "Could not download Material Symbols Rounded"
    log_warning "Download from: https://fonts.google.com/icons"
  fi
fi

# Also install Outlined variant (used by nts)
if ! fc-list | grep -qi "Material Symbols Outlined"; then
  log_info "Downloading Material Symbols Outlined font..."

  MATERIAL_URL="https://raw.githubusercontent.com/google/material-design-icons/master/variablefont/MaterialSymbolsOutlined%5BFILL%2CGRAD%2Copsz%2Cwght%5D.ttf"

  if curl -fsSL -o "$FONT_DIR/MaterialSymbolsOutlined.ttf" "$MATERIAL_URL"; then
    fc-cache -fv "$FONT_DIR" 2>/dev/null
    log_success "Material Symbols Outlined font installed"
  else
    log_warning "Could not download Material Symbols Outlined"
  fi
fi

# JetBrains Mono Nerd Font (if not installed via dnf)
if ! fc-list | grep -qi "JetBrainsMono Nerd"; then
  log_info "Downloading JetBrains Mono Nerd Font..."

  NERD_FONTS_URL="https://github.com/ryanoasis/nerd-fonts/releases/latest/download/JetBrainsMono.zip"
  TEMP_DIR="/tmp/nerdfonts-$$"
  mkdir -p "$TEMP_DIR"

  if curl -fsSL -o "$TEMP_DIR/JetBrainsMono.zip" "$NERD_FONTS_URL"; then
    unzip -o "$TEMP_DIR/JetBrainsMono.zip" -d "$FONT_DIR" >/dev/null 2>&1
    fc-cache -f "$FONT_DIR"
    log_success "JetBrains Mono Nerd Font installed"
  else
    log_warning "Could not download JetBrains Mono Nerd Font"
  fi

  rm -rf "$TEMP_DIR"
fi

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
      # Fallback: manual copy of canonical theme dirs
      cp -r src/WhiteSur "$ICON_DIR/WhiteSur" 2>/dev/null || true
      cp -r src/WhiteSur-dark "$ICON_DIR/WhiteSur-dark" 2>/dev/null || true
      cp -r src/WhiteSur-light "$ICON_DIR/WhiteSur-light" 2>/dev/null || true
    }
    cd - >/dev/null
    log_success "WhiteSur icon theme installed"
  else
    log_warning "Could not download WhiteSur icon theme"
  fi

  rm -rf "$TEMP_DIR"
fi

# MacTahoe icon theme (for dock)
if [[ ! -d "$ICON_DIR/MacTahoe" ]]; then
  log_info "Installing MacTahoe icon theme..."

  TEMP_DIR="/tmp/mactahoe-icons-$$"
  mkdir -p "$TEMP_DIR"

  if curl -fsSL -o "$TEMP_DIR/mactahoe.tar.gz" \
    "https://github.com/vinceliuice/MacTahoe-icon-theme/archive/refs/heads/master.tar.gz"; then
    tar -xzf "$TEMP_DIR/mactahoe.tar.gz" -C "$TEMP_DIR"
    cd "$TEMP_DIR/MacTahoe-icon-theme-master" 2>/dev/null || cd "$TEMP_DIR/MacTahoe-icon-theme-main"
    ./install.sh -d "$ICON_DIR" >/dev/null 2>&1
    cd - >/dev/null
    log_success "MacTahoe icon theme installed"
  else
    log_warning "Could not download MacTahoe icon theme"
  fi

  rm -rf "$TEMP_DIR"
fi

#####################################################################################
# Cursor themes
#####################################################################################
tui_info "Installing cursor themes..."

# Bibata Modern cursors (popular, well-maintained)
if [[ ! -d "$ICON_DIR/Bibata-Modern-Classic" ]]; then
  log_info "Installing Bibata cursor theme..."

  TEMP_DIR="/tmp/bibata-cursors-$$"
  mkdir -p "$TEMP_DIR"

  # Download Bibata Modern Classic (dark)
  if curl -fsSL -o "$TEMP_DIR/bibata-classic.tar.xz" \
    "https://github.com/ful1e5/Bibata_Cursor/releases/latest/download/Bibata-Modern-Classic.tar.xz"; then
    tar -xf "$TEMP_DIR/bibata-classic.tar.xz" -C "$ICON_DIR"
    log_success "Bibata Modern Classic cursor installed"
  fi

  # Download Bibata Modern Ice (light)
  if curl -fsSL -o "$TEMP_DIR/bibata-ice.tar.xz" \
    "https://github.com/ful1e5/Bibata_Cursor/releases/latest/download/Bibata-Modern-Ice.tar.xz"; then
    tar -xf "$TEMP_DIR/bibata-ice.tar.xz" -C "$ICON_DIR"
    log_success "Bibata Modern Ice cursor installed"
  fi

  rm -rf "$TEMP_DIR"
fi

#####################################################################################
# Optional fonts (nice to have)
#####################################################################################
tui_info "Installing optional fonts..."

# Space Grotesk
if ! fc-list | grep -qi "Space Grotesk"; then
  log_info "Downloading Space Grotesk font..."
  curl -fsSL -o "$FONT_DIR/SpaceGrotesk.ttf" \
    "https://github.com/floriankarsten/space-grotesk/raw/master/fonts/ttf/SpaceGrotesk%5Bwght%5D.ttf" 2>/dev/null && \
    log_success "Space Grotesk installed"
fi

# Rubik
if ! fc-list | grep -qi "Rubik"; then
  log_info "Downloading Rubik font..."
  curl -fsSL -o "$FONT_DIR/Rubik.ttf" \
    "https://github.com/googlefonts/rubik/raw/main/fonts/variable/Rubik%5Bwght%5D.ttf" 2>/dev/null && \
    log_success "Rubik installed"
fi

# Geist (used by default in Alis)
if ! fc-list | grep -qi "Geist"; then
  log_info "Downloading Geist font..."
  TEMP_DIR="/tmp/geist-font-$$"
  mkdir -p "$TEMP_DIR"
  if curl -fsSL -o "$TEMP_DIR/geist.zip" \
    "https://github.com/vercel/geist-font/releases/latest/download/Geist.zip" 2>/dev/null; then
    unzip -o "$TEMP_DIR/geist.zip" -d "$TEMP_DIR" >/dev/null 2>&1
    find "$TEMP_DIR" -name "*.ttf" -exec cp {} "$FONT_DIR/" \;
    log_success "Geist font installed"
  fi
  rm -rf "$TEMP_DIR"
fi

# Refresh font cache
fc-cache -f "$FONT_DIR" 2>/dev/null

#####################################################################################
# Install CLI tools (starship, eza)
#####################################################################################
tui_info "Installing CLI tools..."

# Starship prompt
if ! command -v starship &>/dev/null; then
  log_info "Installing Starship prompt..."
  mkdir -p ~/.local/bin
  curl -sS https://starship.rs/install.sh | sh -s -- -y -b ~/.local/bin 2>/dev/null || \
    log_warning "Could not install Starship"
fi

# Eza (modern ls replacement)
if ! command -v eza &>/dev/null; then
  log_info "Installing Eza..."
  mkdir -p ~/.local/bin
  if curl -fsSL -o /tmp/eza.tar.gz \
    'https://github.com/eza-community/eza/releases/latest/download/eza_x86_64-unknown-linux-musl.tar.gz'; then
    tar -xzf /tmp/eza.tar.gz -C ~/.local/bin
    chmod +x ~/.local/bin/eza
    log_success "Eza installed"
  fi
  rm -f /tmp/eza.tar.gz
fi

#####################################################################################
# Install adw-gtk3 theme
#####################################################################################
tui_info "Installing GTK themes..."

if ! rpm -q adw-gtk3-theme &>/dev/null; then
  v sudo dnf install -y adw-gtk3-theme
fi

#####################################################################################
# Install polkit-e (for authentication dialogs)
#####################################################################################
tui_info "Installing polkit agent..."

if ! rpm -q polkit-kde &>/dev/null; then
  v sudo dnf install -y polkit-kde
fi

# Note: User dotfiles (GTK, Kvantum, kitty, foot, fish) are deployed by
# Stage 3 (sdata/subcmd-install/3.files.sh) AFTER auto_backup_configs saves any
# pre-existing user configs to $BACKUP_DIR. Do not overwrite ~/.config here.

#####################################################################################
# Python environment setup
#####################################################################################
# Ensure Rust >= 1.95 is available for alis-native compilation
[[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"
_fedora_rust_ok=false
if command -v cargo &>/dev/null && command -v rustc &>/dev/null; then
  _fedora_rustc_ver="$(rustc --version 2>/dev/null | awk '{print $2}')"
  if [[ -n "$_fedora_rustc_ver" ]] && [[ "$(printf '%s\n1.95.0\n' "$_fedora_rustc_ver" | sort -V | head -n1)" == "1.95.0" ]]; then
    _fedora_rust_ok=true
  fi
fi
if ! $_fedora_rust_ok; then
  log_info "Installing latest stable Rust (>= 1.95) via rustup..."
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y --default-toolchain stable
  [[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"
fi

showfun install-python-packages
v install-python-packages

#####################################################################################
# Post-install summary
#####################################################################################
echo ""
log_success "════════════════════════════════════════════════════════════════"
log_success "  Fedora dependencies installed!"
log_success "════════════════════════════════════════════════════════════════"
echo ""
log_info "Installed from COPR (no compilation):"
echo "  - quickshell (errornointernet/quickshell)"
echo "  - niri (yalter/niri)"
echo ""
log_info "Installed from repos:"
echo "  - xwayland-satellite"
echo ""
log_info "Installed from GitHub releases:"
echo "  - darkly, starship, eza"
echo ""
log_info "Themes configured:"
echo "  - GTK: adw-gtk3-dark"
echo "  - Icons: WhiteSur-dark, MacTahoe"
echo "  - Cursor: Bibata-Modern-Classic"
echo "  - Qt/Kvantum: MaterialAdw + Darkly"
echo ""

# Verify critical commands
tui_info "Verifying installation:"
for cmd in qs niri xwayland-satellite starship eza; do
  if command -v "$cmd" &>/dev/null || command -v ~/.local/bin/$cmd &>/dev/null; then
    log_success "$cmd"
  else
    log_error "$cmd not found"
  fi
done
echo ""

log_info "Polkit authentication is handled by Alis's built-in Quickshell Polkit agent by default."
POLKIT_AGENT=$(get-polkit-agent 2>/dev/null || true)
if [[ -n "$POLKIT_AGENT" ]]; then
  log_info "Optional external polkit agent detected: $POLKIT_AGENT"
fi
echo ""
