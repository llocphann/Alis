# System setup for Alis
# This script is meant to be sourced.

# shellcheck shell=bash

ALIS_SYSFS_ROOT="${ALIS_SYSFS_ROOT:-/sys}"

function alis_detect_hardware_sysfs() {
  local sysfs_root="${ALIS_SYSFS_ROOT:-/sys}"
  sysfs_root="${sysfs_root%/}"
  ALIS_HW_HAS_BATTERY=false
  ALIS_HW_BATTERIES=()
  ALIS_HW_BACKLIGHTS=()
  ALIS_HW_HWMON_COUNT=0

  local entry
  shopt -s nullglob
  for entry in "${sysfs_root}/class/power_supply"/BAT*; do
    [[ -e "$entry" ]] || continue
    ALIS_HW_HAS_BATTERY=true
    ALIS_HW_BATTERIES+=("$(basename "$entry")")
  done
  for entry in "${sysfs_root}/class/backlight"/*; do
    [[ -e "$entry" ]] || continue
    ALIS_HW_BACKLIGHTS+=("$(basename "$entry")")
  done
  for entry in "${sysfs_root}/class/hwmon"/hwmon*; do
    [[ -e "$entry" ]] || continue
    ((ALIS_HW_HWMON_COUNT++)) || true
  done
  shopt -u nullglob
}

tui_title "System Setup"

#####################################################################################
# User groups
#####################################################################################
function setup_user_groups(){
  tui_info "Setting up user groups..."

  # Ensure required hardware groups exist before adding user
  local grp
  for grp in video i2c input; do
    if [[ -z $(getent group "$grp" 2>/dev/null || true) ]]; then
      x pkg_sudo groupadd "$grp"
    fi
  done

  # Add user to required groups
  x pkg_sudo usermod -aG video,i2c,input "$(whoami)"

  log_success "User added to video, i2c, input groups"
  log_warning "Group changes require logout/login to take effect"
}

#####################################################################################
# Systemd services
#####################################################################################
function enable_power_profiles_daemon_if_appropriate(){
  if ! command -v systemctl &>/dev/null; then
    return 0
  fi
  if ! systemctl cat power-profiles-daemon.service &>/dev/null 2>&1; then
    return 0
  fi

  local _ppd_state _other_ppd
  _ppd_state="$(systemctl is-enabled power-profiles-daemon.service 2>/dev/null || true)"
  if [[ "$_ppd_state" == "masked" || "$_ppd_state" == "masked-runtime" ]]; then
    log_info "power-profiles-daemon.service is masked — leaving untouched"
    return 0
  fi

  for _other_ppd in tlp-pd.service tuned-ppd.service tlp.service; do
    if systemctl is-active --quiet "$_other_ppd" 2>/dev/null \
      || systemctl is-enabled --quiet "$_other_ppd" 2>/dev/null; then
      log_info "Competing power manager detected ($_other_ppd) — skipping power-profiles-daemon.service"
      return 0
    fi
  done

  if [[ "$_ppd_state" == "static" || "$_ppd_state" == "indirect" ]]; then
    if pkg_sudo systemctl start power-profiles-daemon.service 2>/dev/null; then
      log_success "power-profiles-daemon.service started"
    else
      log_warning "Could not start power-profiles-daemon.service"
    fi
    return 0
  fi

  if pkg_sudo systemctl enable --now power-profiles-daemon.service 2>/dev/null; then
    log_success "power-profiles-daemon.service enabled"
  elif pkg_sudo systemctl start power-profiles-daemon.service 2>/dev/null; then
    log_success "power-profiles-daemon.service started"
  else
    log_warning "Could not enable/start power-profiles-daemon.service"
  fi
}

function setup_systemd_services(){
  tui_info "Setting up systemd services..."

  local _systemd_run_dir="${ALIS_OS_RELEASE_ROOT:+${ALIS_OS_RELEASE_ROOT%/}}/run/systemd/system"
  # Check if systemd is available
  if ! command -v systemctl &>/dev/null || [[ ! -d "$_systemd_run_dir" ]]; then
    log_warning "systemd not available, skipping service setup"
    log_info "If using a non-systemd init (runit, openrc, etc.), configure services manually"
    return 0
  fi

  # i2c-dev module for ddcutil
  v pkg_sudo sh -c 'printf "%s\n" i2c-dev > /etc/modules-load.d/i2c-dev.conf'

  # ydotool service - create user service symlink if needed
  # Check multiple possible locations (varies by distro)
  # Some distros (EndeavourOS) ship ydotool as a user unit directly
  local ydotool_service_found=false

  # Check if user unit already exists (e.g., EndeavourOS packages it as user unit)
  if [[ -f /usr/lib/systemd/user/ydotool.service ]]; then
    ydotool_service_found=true
  else
    # Look for system unit to symlink as user unit
    local ydotool_system_service=""
    for path in /usr/lib/systemd/system/ydotool.service /lib/systemd/system/ydotool.service; do
      if [[ -f "$path" ]]; then
        ydotool_system_service="$path"
        break
      fi
    done

    if [[ -n "$ydotool_system_service" ]]; then
      x pkg_sudo mkdir -p /usr/lib/systemd/user
      x pkg_sudo ln -sf "$ydotool_system_service" /usr/lib/systemd/user/ydotool.service
      ydotool_service_found=true
    fi
  fi

  if ! $ydotool_service_found && command -v ydotool &>/dev/null; then
    log_warning "ydotool installed but no systemd service found"
  fi

  # Enable ydotool only if service exists
  if $ydotool_service_found && [[ -n "${DBUS_SESSION_BUS_ADDRESS}" ]]; then
    v systemctl --user daemon-reload
    v systemctl --user enable ydotool --now 2>/dev/null || log_warning "Could not enable ydotool service"
  elif $ydotool_service_found; then
    log_info "ydotool service found. Enable after login: systemctl --user enable ydotool --now"
  fi

  # Audio stack sockets & session manager (PipeWire + WirePlumber)
  if [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" ]]; then
    if systemctl --user is-enabled pulseaudio.service &>/dev/null 2>&1 || systemctl --user is-active pulseaudio.service &>/dev/null 2>&1; then
      log_warning "Conflicting legacy pulseaudio.service detected; Alis requires pipewire + pipewire-pulse + wireplumber"
    fi
    local _pw_unit
    for _pw_unit in pipewire.socket pipewire-pulse.socket wireplumber.service; do
      if systemctl --user cat "$_pw_unit" &>/dev/null 2>&1; then
        v systemctl --user enable --now "$_pw_unit" 2>/dev/null || log_warning "Could not enable user unit $_pw_unit"
      fi
    done
  else
    log_info "No user D-Bus session detected; ensure user audio units are enabled after login: systemctl --user enable --now pipewire.socket pipewire-pulse.socket wireplumber.service"
  fi

  # Bluetooth (optional)
  if command -v bluetoothctl &>/dev/null; then
    v pkg_sudo systemctl enable bluetooth --now
  fi

  # Power profile daemon (when no competing provider such as tlp/tlp-pd/tuned-ppd is active)
  enable_power_profiles_daemon_if_appropriate

  # SDDM display manager (enable if installed but not yet active)
  # This runs unconditionally of the theme install — theme is cosmetic, service is functional.
  if command -v sddm &>/dev/null; then
    if ! systemctl is-enabled sddm.service &>/dev/null 2>&1; then
      # Remove conflicting display-manager.service symlink if it points elsewhere
      if [[ -L /etc/systemd/system/display-manager.service ]]; then
        local current_dm
        current_dm=$(readlink -f /etc/systemd/system/display-manager.service 2>/dev/null | xargs basename 2>/dev/null || echo "unknown")
        if [[ "$current_dm" != "sddm.service" ]]; then
          log_info "Removing conflicting display-manager.service -> ${current_dm}"
          elevate rm -f /etc/systemd/system/display-manager.service 2>/dev/null || true
        fi
      fi

      # Disable known conflicting display managers
      for dm in gdm lightdm lxdm greetd plasmalogin; do
        if systemctl is-enabled "${dm}.service" &>/dev/null 2>&1; then
          log_info "Disabling conflicting display manager: ${dm}"
          elevate systemctl disable "${dm}.service" 2>/dev/null || true
        fi
      done

      elevate systemctl enable sddm.service 2>/dev/null && log_success "SDDM service enabled"
    fi
  fi

  log_success "Services configured"
}

#####################################################################################
# ThinkFan privileged bridge
#####################################################################################
function setup_thinkfan_helper(){
  log_info "Thinkfan is optional and its helper is installed separately by AlisIntergration."
}

#####################################################################################
# Super-tap daemon (tap Super key to toggle overview)
#####################################################################################
function setup_super_daemon(){
  tui_info "Setting up Super-tap overview trigger..."

  local daemon_src="${REPO_ROOT}/scripts/daemon/alis_super_overview_daemon.py"
  local service_src="${REPO_ROOT}/scripts/systemd/alis-super-overview.service"
  local daemon_dst="${HOME}/.local/bin/alis_super_overview_daemon.py"
  local service_dst="${XDG_CONFIG_HOME}/systemd/user/alis-super-overview.service"

  # On Niri >= 26.12 (native compositor version, or offline install with 26.12+),
  # `Super { release { ... } }` in Niri binds replaces the evdev Python daemon.
  local niri_is_v2612=0
  if command -v niri >/dev/null 2>&1; then
    local _niri_ver_out=""
    if [[ -n "${NIRI_SOCKET:-}" ]]; then
      _niri_ver_out="$(niri msg version 2>/dev/null || true)"
    fi
    if [[ "$_niri_ver_out" =~ Compositor\ version:\ ([0-9]+)\.([0-9]+) ]]; then
      local _maj="${BASH_REMATCH[1]}"
      local _min="${BASH_REMATCH[2]}"
      if (( 10#$_maj > 26 || (10#$_maj == 26 && 10#$_min >= 12) )); then
        niri_is_v2612=1
      fi
    elif [[ -z "${NIRI_SOCKET:-}" ]]; then
      _niri_ver_out="$(niri --version 2>/dev/null || true)"
      if [[ "$_niri_ver_out" =~ ([0-9]+)\.([0-9]+) ]]; then
        local _maj="${BASH_REMATCH[1]}"
        local _min="${BASH_REMATCH[2]}"
        if (( 10#$_maj > 26 || (10#$_maj == 26 && 10#$_min >= 12) )); then
          niri_is_v2612=1
        fi
      fi
    fi
  fi

  if [[ $niri_is_v2612 -eq 1 ]]; then
    if [[ -n "${DBUS_SESSION_BUS_ADDRESS:-}" && -f "${service_dst}" ]]; then
      systemctl --user disable --now alis-super-overview.service 2>/dev/null || true
      systemctl --user daemon-reload 2>/dev/null || true
    fi
    log_success "Niri >= 26.12 detected: skipping evdev Super-tap daemon (use native Super { release { ... } } in Niri binds)"
    return 0
  fi

  if [[ ! -f "$daemon_src" ]]; then
    log_warning "Super-tap daemon not found in repo, skipping"
    return 0
  fi

  # Install daemon script
  x mkdir -p "$(dirname "$daemon_dst")"
  x cp "$daemon_src" "$daemon_dst"
  x chmod +x "$daemon_dst"

  # Install systemd service
  x mkdir -p "$(dirname "$service_dst")"
  x cp "$service_src" "$service_dst"

  # Enable service if in graphical session
  if [[ -n "${DBUS_SESSION_BUS_ADDRESS}" ]]; then
    v systemctl --user daemon-reload
    v systemctl --user enable alis-super-overview.service --now
  else
    log_warning "Not in graphical session. Enable later with:"
    echo "  systemctl --user enable alis-super-overview.service --now"
  fi

  log_success "Super-tap daemon installed"
}

function disable_super_daemon_if_present(){
  tui_info "Cleaning up legacy Super-tap daemon..."

  local daemon_dst="${HOME}/.local/bin/ii_super_overview_daemon.py"
  local config_dir="${XDG_CONFIG_HOME:-${HOME}/.config}"
  local systemd_user_dir="${config_dir}/systemd/user"
  local service_dst="${systemd_user_dir}/ii-super-overview.service"

  # Best-effort stop/disable user service if we appear to be in a graphical session
  if [[ -n "${DBUS_SESSION_BUS_ADDRESS}" && -f "${service_dst}" ]]; then
    systemctl --user disable --now ii-super-overview.service 2>/dev/null || true
    systemctl --user daemon-reload 2>/dev/null || true
  elif [[ -f "${service_dst}" ]]; then
    log_warning "Legacy Super-tap daemon service file detected but user systemd may not be reachable. Disable it later with:"
    echo "  systemctl --user disable --now ii-super-overview.service"
  fi

  # Remove service definition and helper script if they exist
  if [[ -f "${service_dst}" ]]; then
    rm -f "${service_dst}"
  fi

  if [[ -f "${daemon_dst}" ]]; then
    rm -f "${daemon_dst}"
  fi

  log_success "Legacy Super-tap daemon disabled/removed (if it was installed)"
}

#####################################################################################
# GTK/KDE settings
#####################################################################################
function setup_desktop_settings(){
  tui_info "Applying desktop settings..."

  local preferred_icon_theme="WhiteSur-dark"
  local icon_theme="$preferred_icon_theme"
  if [[ ! -d "$HOME/.local/share/icons/$preferred_icon_theme" ]] && [[ ! -d "/usr/share/icons/$preferred_icon_theme" ]]; then
    icon_theme="Adwaita"
  fi

  # gsettings for GNOME/GTK apps (Nautilus, etc.)
  # Keep default icon theme aligned with Alis defaults/config and installer payload.
  # If preferred theme is not installed, fall back to Adwaita.
  # If user later changes icon theme in Settings, IconThemeService persists and syncs it.
  if command -v gsettings &>/dev/null; then
    try gsettings set org.gnome.desktop.interface color-scheme 'prefer-dark'
    try gsettings set org.gnome.desktop.interface gtk-theme 'adw-gtk3-dark'
    try gsettings set org.gnome.desktop.interface icon-theme "$icon_theme"
    try gsettings set org.gnome.desktop.interface cursor-theme 'capitaine-cursors-light'
    try gsettings set org.gnome.desktop.interface cursor-size 24
    try gsettings set org.gnome.desktop.interface font-name 'Rubik 11'
  fi

  # KDE/Qt settings (Dolphin, etc.)
  if command -v kwriteconfig6 &>/dev/null; then
    # Use Darkly widget style for KDE apps
    try kwriteconfig6 --file kdeglobals --group KDE --key widgetStyle Darkly
    # Set color scheme — Darkly matches the generated Darkly.colors
    try kwriteconfig6 --file kdeglobals --group General --key ColorScheme Darkly
    # Icons — must match gsettings above
    try kwriteconfig6 --file kdeglobals --group Icons --key Theme "$icon_theme"
  fi

  # Configure Kvantum theme via config file (avoid GUI)
  # kvantummanager --set can open a GUI window, so we write the config directly
  # Use MaterialAdw — this is the dynamic theme updated by apply-gtk-theme.sh
  mkdir -p "${XDG_CONFIG_HOME}/Kvantum"
  echo -e "[General]\ntheme=MaterialAdw" > "${XDG_CONFIG_HOME}/Kvantum/kvantum.kvconfig"

  # Alis Files is the default built-in file manager (compiled and configured via setup/integrations)
  mkdir -p "${XDG_CONFIG_HOME}/alis"

  # Materialize the cursor everywhere XWayland apps look. niri already exports
  # XCURSOR_* to the clients it spawns, but X11/Electron apps (Spotify, etc.)
  # that request the core X cursor resolve it through ~/.icons/default, which
  # otherwise inherits Adwaita and shows a different pointer. sync-cursor reads
  # the theme from the niri KDL and writes the default-theme inheritance file.
  if command -v python3 &>/dev/null && [[ -f "${REPO_ROOT}/scripts/niri-config.py" ]]; then
    python3 "${REPO_ROOT}/scripts/niri-config.py" sync-cursor >/dev/null 2>&1 || true
    log_success "Cursor theme synced for XWayland apps"
  fi

  # xdg-desktop-portal config for Niri (required for dark mode in GTK4/libadwaita apps)
  mkdir -p "${XDG_CONFIG_HOME}/xdg-desktop-portal"
  local portal_conf="${XDG_CONFIG_HOME}/xdg-desktop-portal/niri-portals.conf"
  local alis_portal_entry="${XDG_DATA_HOME:-$HOME/.local/share}/xdg-desktop-portal/portals/alis.portal"
  if [[ -f "${portal_conf}" ]] && grep -qE '^\s*org\.freedesktop\.impl\.portal\.FileChooser\s*=\s*alis\b' "${portal_conf}"; then
    log_info "Preserving existing Alis Files FileChooser portal configuration in ${portal_conf}"
  elif [[ -f "dots/.config/xdg-desktop-portal/niri-portals.conf" ]]; then
    cp "dots/.config/xdg-desktop-portal/niri-portals.conf" "${portal_conf}"
  else
    cat > "${portal_conf}" << 'PORTAL_EOF'
[preferred]
default = gnome;gtk
org.freedesktop.impl.portal.ScreenCast = gnome
org.freedesktop.impl.portal.Screenshot = gnome
org.freedesktop.impl.portal.Access = gtk
org.freedesktop.impl.portal.FileChooser = gtk
org.freedesktop.impl.portal.Notification = gtk
PORTAL_EOF
  fi
  for target_portal_conf in "${portal_conf}" "${XDG_CONFIG_HOME}/xdg-desktop-portal/portals.conf"; do
    if [[ -f "${alis_portal_entry}" && -f "${target_portal_conf}" && ! -L "${target_portal_conf}" ]] \
        && ! grep -qE '^\s*org\.freedesktop\.impl\.portal\.FileChooser\s*=\s*alis\b' "${target_portal_conf}"; then
      if grep -qE '^\s*org\.freedesktop\.impl\.portal\.FileChooser\s*=' "${target_portal_conf}"; then
        sed -i -E 's|^\s*org\.freedesktop\.impl\.portal\.FileChooser\s*=.*$|org.freedesktop.impl.portal.FileChooser = alis;gtk|' "${target_portal_conf}"
      else
        if ! grep -qE '^\s*\[preferred\]\s*$' "${target_portal_conf}"; then
          printf '\n[preferred]\n' >> "${target_portal_conf}"
        fi
        printf 'org.freedesktop.impl.portal.FileChooser = alis;gtk\n' >> "${target_portal_conf}"
      fi
    fi
  done
  log_success "xdg-desktop-portal configured for Niri"

  log_success "Desktop settings applied"
}

#####################################################################################
# Run setups
#####################################################################################
showfun setup_user_groups
v setup_user_groups

showfun setup_systemd_services
v setup_systemd_services

showfun setup_thinkfan_helper
v setup_thinkfan_helper

showfun setup_desktop_settings
v setup_desktop_settings

# Super-tap daemon (legacy - optional)
# Disabled by default in favor of Mod+Space ii overview.
# To install anyway, set II_ENABLE_SUPER_DAEMON=1 in the environment.
if [[ "${II_ENABLE_SUPER_DAEMON:-0}" == "1" ]]; then
  showfun setup_super_daemon
  v setup_super_daemon
else
  v disable_super_daemon_if_present
fi

# NOTE: SDDM service enablement happens above in setup_systemd_services().
# NOTE: SDDM theme setup is in 3.files.sh AFTER the theming templates are deployed.
# NOTE: install-python-packages is called in 3.files.sh after requirements.txt
# is deployed to the target. No need to call it here.
