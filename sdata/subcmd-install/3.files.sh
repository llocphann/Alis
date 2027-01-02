# Config file installation for Alis
# This script is meant to be sourced.

# shellcheck shell=bash

_FILES_STAGE_START=$SECONDS

# Cap Cargo parallelism on low-RAM hosts (<= 4 GiB) unless user explicitly set it
if [[ -z "${CARGO_BUILD_JOBS:-}" && -r /proc/meminfo ]]; then
  _alis_mem_mb="$(awk '/MemTotal:/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 0)"
  if [[ "$_alis_mem_mb" -gt 0 && "$_alis_mem_mb" -le 3500 ]]; then
    export CARGO_BUILD_JOBS=1
  elif [[ "$_alis_mem_mb" -gt 0 && "$_alis_mem_mb" -le 4200 ]]; then
    export CARGO_BUILD_JOBS=2
  fi
fi

if ! ${quiet:-false}; then
  printf "${STY_CYAN}[$0]: 3. Copying config files${STY_RST}\n"
fi

#####################################################################################
# Ensure directories exist
#####################################################################################
for dir in "$XDG_BIN_HOME" "$XDG_CACHE_HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME"; do
  if ! test -e "$dir"; then
    v mkdir -p "$dir"
  fi
done

ALIS_LAUNCHER_PATH="${XDG_BIN_HOME}/alis"
ALIS_APPLICATIONS_DIR="${XDG_DATA_HOME}/applications"
ALIS_ICON_DIR="${XDG_DATA_HOME}/icons/hicolor/scalable/apps"

# Create alis-framework state/config/cache directories (plus compat symlinks)
_alis_state="${XDG_STATE_HOME}/alis-framework/alis"
_alis_gen="${_alis_state}/generated"
v mkdir -p "${_alis_gen}/wallpaper" "${_alis_gen}/terminal"
v mkdir -p "${XDG_STATE_HOME}/alis-framework/alis-companion"
v mkdir -p "${XDG_STATE_HOME}/alis-framework/alis-intergration/nexus" "${XDG_STATE_HOME}/alis-framework/alis-intergration/planner" "${XDG_STATE_HOME}/alis-framework/alis-intergration/local_music"
v mkdir -p "${XDG_CONFIG_HOME}/alis-framework/alis" "${XDG_CONFIG_HOME}/alis-framework/alis-intergration"
v mkdir -p "${XDG_CACHE_HOME}/alis-framework/alis" "${XDG_CACHE_HOME}/quickshell"
if [[ ! -e "${XDG_CONFIG_HOME}/alis" && ! -L "${XDG_CONFIG_HOME}/alis" ]]; then
  ln -sfn "alis-framework/alis" "${XDG_CONFIG_HOME}/alis" 2>/dev/null || true
fi
if [[ ! -e "${XDG_STATE_HOME}/quickshell/user/generated" && ! -L "${XDG_STATE_HOME}/quickshell/user/generated" ]]; then
  v mkdir -p "${XDG_STATE_HOME}/quickshell/user"
  ln -sfn "../../alis-framework/alis/generated" "${XDG_STATE_HOME}/quickshell/user/generated" 2>/dev/null || true
fi

# Create initial state files that services expect
# These files prevent FileView warnings on fresh install
touch "${_alis_state}/gamemode_active" 2>/dev/null || true

# Notifications persistence setup
OLD_NOTIF_PATH="${XDG_CACHE_HOME}/quickshell/notifications/notifications.json"
LEGACY_QUICKSHELL_NOTIF="${XDG_STATE_HOME}/quickshell/user/notifications.json"
NEW_NOTIF_PATH="${_alis_state}/notifications.json"

# Migrate from old cache or quickshell location if exists
if [[ -f "$LEGACY_QUICKSHELL_NOTIF" && ! -f "$NEW_NOTIF_PATH" ]]; then
  cp -n "$LEGACY_QUICKSHELL_NOTIF" "$NEW_NOTIF_PATH" 2>/dev/null || true
elif [[ -f "$OLD_NOTIF_PATH" && ! -f "$NEW_NOTIF_PATH" ]]; then
  tui_info "Migrating notifications to persistent storage..."
  mv "$OLD_NOTIF_PATH" "$NEW_NOTIF_PATH"
  rmdir "${XDG_CACHE_HOME}/quickshell/notifications" 2>/dev/null || true
  log_success "Notifications migrated to state directory"
fi

# Create empty notifications file if it doesn't exist (fresh install)
if [[ ! -f "$NEW_NOTIF_PATH" ]]; then
  echo "[]" > "$NEW_NOTIF_PATH"
fi

#####################################################################################
# Determine first run
#####################################################################################
case "${INSTALL_FIRSTRUN}" in
  true) sleep 0 ;;
  *)
    if test -f "${FIRSTRUN_FILE}"; then
      INSTALL_FIRSTRUN=false
    else
      INSTALL_FIRSTRUN=true
    fi
    ;;
esac

#####################################################################################
# Backup existing configs
#####################################################################################
function auto_backup_configs(){
  local backup=false
  case $ask in
    false) [[ ! -d "$BACKUP_DIR" ]] && backup=true ;;
    *)
      if tui_confirm "Backup existing configs to ${BACKUP_DIR}?" "yes"; then
        backup=true
      fi
      ;;
  esac
  if $backup; then
    backup_clashing_targets dots/.config $XDG_CONFIG_HOME "${BACKUP_DIR}/.config"
    [[ -d "${BACKUP_DIR}" ]] && log_success "Backup saved to ${BACKUP_DIR}"
  fi
}

if [[ ! "${SKIP_BACKUP}" == true ]]; then auto_backup_configs; fi

#####################################################################################
# Install Quickshell config (ii)
#####################################################################################
case "${SKIP_QUICKSHELL}" in
  true) sleep 0;;
  *)
    # Apply the same one-owner preflight as setup before writing the runtime.
    # A stopped, disabled rollback unit is expected after a verified cutover.
    local _legacy_owner='in''ir.service'
    if declare -F brand_legacy_owner_present >/dev/null; then
      if brand_legacy_owner_present; then
        log_error "Previous shell service still owns or can autostart the session. Complete the explicit Alis cutover first."
        return 2
      fi
    elif [[ -e "${XDG_CONFIG_HOME}/systemd/user/$_legacy_owner" ||
            -L "${XDG_CONFIG_HOME}/systemd/user/$_legacy_owner" ]] ||
            { command -v systemctl >/dev/null &&
              systemctl --user cat "$_legacy_owner" >/dev/null 2>&1; }; then
      # The sourced stage also appears in isolated recovery tooling. Without
      # setup's predicate, retained ownership cannot be established safely.
      log_error "Previous shell service still installed; refusing a parallel Alis owner."
      return 2
    fi
    tui_info "Installing Quickshell alis config..."

    # The ii QML code is in the root of this repo, not in dots/
    # We copy it to ~/.config/quickshell/alis/
    II_SOURCE="${REPO_ROOT}"
    II_TARGET="${XDG_CONFIG_HOME}/quickshell/alis"

    # A successful update must never replace the installed maintenance
    # entrypoint with a malformed setup, leaving the next "alis update"
    # unable to parse its argument dispatcher.
    if [[ ! -f "${II_SOURCE}/setup" ]] || ! bash -n "${II_SOURCE}/setup"; then
      tui_error "Refusing to install an invalid setup entrypoint from ${II_SOURCE}"
      return 1
    fi

    v mkdir -p "$II_TARGET"

    # Create backup before update (if this is an update)
    if [[ "${IS_UPDATE}" == "true" ]]; then
      log_info "Creating backup before update..."
      create_update_backup "$II_TARGET" >/dev/null
    fi

    # Generate manifest BEFORE syncing (to know what should exist)
    log_info "Generating file manifest..."
    generate_manifest "$II_SOURCE" "${II_TARGET}/.alis-manifest.new"

    # Copy all .qml files from root (auto-detect, no manual list needed)
    for qml_file in "${II_SOURCE}"/*.qml; do
      if [[ -f "$qml_file" ]]; then
        install_file "$qml_file" "${II_TARGET}/$(basename "$qml_file")"
      fi
    done

    runtime_root_manifest="${II_SOURCE}/sdata/runtime-root-files.txt"
    if [[ -f "$runtime_root_manifest" ]]; then
      while IFS= read -r runtime_file; do
        [[ -n "$runtime_file" ]] || continue
        if [[ -f "${II_SOURCE}/${runtime_file}" ]]; then
          if [[ "$runtime_file" == "setup" ]]; then
            if ! bash "${II_SOURCE}/sdata/lib/safe-setup-sync.sh"                     "${II_SOURCE}/setup" "${II_TARGET}/setup"; then
              tui_error "Setup synchronization failed; refusing the invalid entrypoint"
              return 1
            fi
          else
            install_file "${II_SOURCE}/${runtime_file}" "${II_TARGET}/${runtime_file}"
          fi
        fi
      done < "$runtime_root_manifest"
    fi

    # Copy runtime payload directories
    runtime_dirs_manifest="${II_SOURCE}/sdata/runtime-payload-dirs.txt"
    if [[ -f "$runtime_dirs_manifest" ]]; then
      while IFS= read -r dir; do
        [[ -n "$dir" ]] || continue
        if [[ -d "${II_SOURCE}/${dir}" ]]; then
          install_dir__sync "${II_SOURCE}/${dir}" "${II_TARGET}/${dir}"
        fi
      done < "$runtime_dirs_manifest"
    fi

    native_dest="${II_TARGET}/native/bin"
    if [[ "$(realpath -m "${REPO_ROOT}")" == "$(realpath -m "${II_TARGET}")" ]]; then native_dest="${REPO_ROOT}/native/target/release"; fi
    tui_info "Building qualified Rust runtime..."
    if ! bash "${REPO_ROOT}/native/scripts/install-runtime.sh" --dest "$native_dest"; then
      tui_error "Native runtime build failed; refusing manifest finalization and launcher refresh"
      return 1
    fi

    # Finalize manifest
    mv "${II_TARGET}/.alis-manifest.new" "${II_TARGET}/.alis-manifest"

    # Cleanup orphan files after every managed runtime refresh. A recovery-style
    # install can target an existing/partial runtime just like update can.
    log_info "Cleaning up orphan files..."
    cleanup_orphans "$II_TARGET" "${II_TARGET}/.alis-manifest"

    # Fix script permissions
    log_info "Setting script permissions..."
    [[ -f "$II_TARGET/scripts/alis" ]] && chmod +x "$II_TARGET/scripts/alis"
    find "$II_TARGET/scripts" \( -name "*.sh" -o -name "*.fish" -o -name "*.py" \) -exec chmod +x {} \; 2>/dev/null || true
    [[ -f "${II_TARGET}/setup" ]] && chmod +x "${II_TARGET}/setup"

    if [[ -f "${REPO_ROOT}/scripts/alis" ]]; then
      if [[ -L "$ALIS_LAUNCHER_PATH" ||
            ( -e "$ALIS_LAUNCHER_PATH" && ! -f "$ALIS_LAUNCHER_PATH" ) ]] ||
          { [[ -f "$ALIS_LAUNCHER_PATH" ]] &&
            ! grep -Fq '# Canonical CLI and runtime name is Alis.' "$ALIS_LAUNCHER_PATH" &&
            ! grep -Fq '# Alis is the public command while the proven Alis runtime owns the session.' "$ALIS_LAUNCHER_PATH"; }; then
        log_error "Refusing to overwrite user-owned Alis CLI: $ALIS_LAUNCHER_PATH"
        return 1
      fi
      install_file "${REPO_ROOT}/scripts/alis" "$ALIS_LAUNCHER_PATH"
      chmod +x "$ALIS_LAUNCHER_PATH"
      ensure_launcher_path_in_shells "$XDG_BIN_HOME"
      log_success "Canonical Alis launcher installed"
    else
      log_error "Missing canonical Alis runtime launcher"
      return 1
    fi
    local _service_refresh_status=1
    local _service_dir="${XDG_CONFIG_HOME}/systemd/user"
    local _service_asset="${REPO_ROOT}/assets/systemd/alis.service"
    local _service_target="${_service_dir}/alis.service"

    if [[ -f "$_service_asset" ]]; then
      mkdir -p "$_service_dir"

      if [[ -f "$_service_target" ]]; then
        # Existing install: sync from repo template
        if sync_user_alis_service_from_repo_if_present; then
          _service_refresh_status=0
          log_success "User alis.service refreshed"
        fi
      else
        # Fresh install: create service from template, rewriting ExecStart path
        local _tmp_svc="${XDG_CACHE_HOME:-$HOME/.cache}/alis.service.$$"
        local _launcher_escaped="${ALIS_LAUNCHER_PATH//&/\\&}"
        sed -e "s|^ExecStart=.*|ExecStart=${_launcher_escaped} run --session|" \
            -e "s|^ExecStopPost=-.*|ExecStopPost=-${_launcher_escaped} cleanup-orphans|" \
            "$_service_asset" > "$_tmp_svc"
        cp -f "$_tmp_svc" "$_service_target"
        rm -f "$_tmp_svc"
        systemctl --user daemon-reload >/dev/null 2>&1 || true
        _service_refresh_status=0
        log_success "User alis.service installed"
      fi
    fi

    if [[ -f "$_service_target" ]]; then
      # Wire to compositor-specific wants so alis only starts under the correct
      # compositor — NOT under KDE/GNOME/etc.  Never fall back to
      # graphical-session.target: that target is active in ANY desktop session.
      local _comp_target=""
      if systemctl --user cat niri.service &>/dev/null; then
        _comp_target="niri.service"
      elif systemctl --user cat 'wayland-wm@Hyprland.service' &>/dev/null; then
        _comp_target="wayland-wm@Hyprland.service"
      fi

      if [[ -n "$_comp_target" ]]; then
        local _wants_dir="${XDG_CONFIG_HOME}/systemd/user/${_comp_target}.wants"
        mkdir -p "$_wants_dir"
        ln -sf "${XDG_CONFIG_HOME}/systemd/user/alis.service" "$_wants_dir/alis.service"
        systemctl --user daemon-reload >/dev/null 2>&1 || true
        log_success "User alis.service enabled (wired to ${_comp_target})"
      else
        log_warning "No supported compositor detected (niri or Hyprland)"
        log_warning "alis.service not enabled — run 'alis service enable' from your compositor session"
      fi
    fi

    if [[ -f "${REPO_ROOT}/assets/icons/desktop-symbolic.svg" ]]; then
      _alis_icon="${ALIS_ICON_DIR}/alis.svg"
      if [[ -e "$_alis_icon" || -L "$_alis_icon" ]] &&
          { [[ ! -f "$_alis_icon" || -L "$_alis_icon" ]] ||
            ! cmp -s "${REPO_ROOT}/assets/icons/desktop-symbolic.svg" "$_alis_icon"; }; then
        log_warning "Preserving existing user-owned Alis icon: $_alis_icon"
      else
        install_file "${REPO_ROOT}/assets/icons/desktop-symbolic.svg" "$_alis_icon"
      fi
    fi

    # One managed public entry per role; never overwrite foreign entries.
    local _alis_entry _alis_src _alis_command
    for _alis_command in "alis.desktop:service restart" "alis-settings.desktop:settings"; do
      _alis_entry="${_alis_command%%:*}"
      _alis_src="${REPO_ROOT}/assets/applications/${_alis_entry}"
      _alis_command="${_alis_command#*:}"
      [[ -f "$_alis_src" ]] || continue
      local _target="${ALIS_APPLICATIONS_DIR}/${_alis_entry}"
      if [[ -e "$_target" || -L "$_target" ]] &&
          { [[ ! -f "$_target" || -L "$_target" ]] ||
            ! grep -Fxq 'X-Alis-Managed=true' "$_target"; }; then
        log_warning "Preserving foreign Alis desktop entry: $_target"
        continue
      fi
      local _tmp="${XDG_CACHE_HOME}/${_alis_entry}.$$"
      sed "s|^Exec=.*|Exec=${ALIS_LAUNCHER_PATH//&/\\&} ${_alis_command}|" "$_alis_src" > "$_tmp"
      install_file "$_tmp" "$_target"
      rm -f "$_tmp"
    done

    if [[ -d "${REPO_ROOT}/assets/fonts" ]]; then
      local _alis_font_dir="${XDG_DATA_HOME}/fonts/alis"
      mkdir -p "$_alis_font_dir"
      while IFS= read -r -d '' _font_file; do
        local _rel="${_font_file#"${REPO_ROOT}/assets/fonts/"}"
        install -Dm644 "$_font_file" "${_alis_font_dir}/${_rel}"
      done < <(find "${REPO_ROOT}/assets/fonts" -type f \( -name '*.ttf' -o -name '*.otf' \) -print0)
      if command -v fc-cache >/dev/null 2>&1; then
        fc-cache -f "$_alis_font_dir" 2>/dev/null || true
      fi
      log_success "Bundled Alis fonts installed to ${_alis_font_dir}"
    fi

    log_success "Quickshell alis config installed"

    # AUDIO-I01: a native EasyEffects XDG autostart must inherit the owner-
    # verified quantum guard even when it launches before Alis. Prepare a
    # systemd drop-in for native EasyEffects if installed, without creating
    # an autostart entry or starting any audio process.
    # Fresh installs and ordinary updates share this guarded step.
    if [[ "${ALIS_AUDIO_I01_AUTOSTART_GUARD:-1}" != "0" ]]; then
      _alis_ee_guard="${II_TARGET}/scripts/audio/easyeffects-autostart-guard.sh"
      _alis_ee_unit_dropin="${XDG_CONFIG_HOME}/systemd/user/app-com.github.wwmm.easyeffects@autostart.service.d/90-alis-audio-i01-quantum.conf"
      if [[ -f "$_alis_ee_guard" ]]; then
        if bash "$_alis_ee_guard" prepare; then
          if [[ -f "$_alis_ee_unit_dropin" && ! -L "$_alis_ee_unit_dropin" ]]; then
            if command -v systemctl >/dev/null 2>&1; then
              systemctl --user daemon-reload >/dev/null 2>&1 ||
                log_warning "EasyEffects autostart guard prepared; reload user systemd after login."
            fi
          fi
        else
          log_warning "AUDIO-I01 autostart guard preparation did not complete; preserving existing user configuration."
        fi
      else
        log_warning "AUDIO-I01 autostart guard helper missing from installed runtime."
      fi
    fi

    # Install Python packages now that requirements.txt is in place
    showfun install-python-packages
    v install-python-packages

    # Verify installation (only on updates, not fresh install)
    if [[ "${IS_UPDATE}" == "true" && "${SKIP_VERIFICATION}" != "true" ]]; then
      log_info "Verifying installation..."
      if ! verify_qs_loads 8; then
        log_error "Verification failed!"
        echo ""
        log_warning "Update may have issues — run './setup doctor' or './setup restore' to rollback"
        echo ""
      else
        log_success "Verification passed"
      fi
    fi
    # Prune orphaned QML/JS cache entries and warm .qmlc bytecode out-of-process
    # after install/update so cold-open panel transitions stay instant without
    # holding precompiled QQmlComponent trees in live shell RAM.
    if [[ "${ALIS_SKIP_QMLCACHE_PRECOMPILE:-0}" != "1" ]] && command -v python3 >/dev/null 2>&1; then
      if [[ -f "${II_TARGET}/scripts/lib/prune-qmlcache.py" ]]; then
        python3 "${II_TARGET}/scripts/lib/prune-qmlcache.py" --quiet >/dev/null 2>&1 || true
      fi
      if [[ -f "${II_TARGET}/scripts/lib/precompile-qmlcache.py" ]] && command -v qs >/dev/null 2>&1; then
        python3 "${II_TARGET}/scripts/lib/precompile-qmlcache.py" --shell-root "${II_TARGET}" --quiet >/dev/null 2>&1 || true
      fi
    fi
    ;;
esac

#####################################################################################
# Install config files from dots/
#####################################################################################
tui_info "Installing config files..."

# Niri config
case "${SKIP_NIRI}" in
  true) sleep 0;;
  *)
    NIRI_CONFIG="${XDG_CONFIG_HOME}/niri/config.kdl"

    # On updates, preserve the user's config and only patch launcher/theme bits.
    # On first run, always install Alis defaults (backup_clashing_targets already
    # saved the pre-existing config to the backup dir).
    if [[ "${INSTALL_FIRSTRUN}" == true ]]; then
      if [[ -d "defaults/niri" ]]; then
        install_dir__sync "defaults/niri" "${XDG_CONFIG_HOME}/niri"
        log_success "Niri config installed (defaults)"
      elif [[ -d "dots/.config/niri" ]]; then
        install_dir__sync "dots/.config/niri" "${XDG_CONFIG_HOME}/niri"
        log_success "Niri config installed (dots)"
      fi
    elif [[ -f "$NIRI_CONFIG" ]]; then
      log_success "Preserving existing Niri config"
    elif [[ -d "defaults/niri" ]]; then
      install_dir__sync "defaults/niri" "${XDG_CONFIG_HOME}/niri"
      log_success "Niri config installed (defaults)"
    elif [[ -d "dots/.config/niri" ]]; then
      install_dir__sync "dots/.config/niri" "${XDG_CONFIG_HOME}/niri"
      log_success "Niri config installed (dots)"
    fi

    # Patch config.kdl: detect polkit agent
    NIRI_CFG="${XDG_CONFIG_HOME}/niri/config.kdl"
    NIRI_ENV_CFG="${XDG_CONFIG_HOME}/niri/config.d/40-environment.kdl"
    NIRI_STARTUP_CFG="${XDG_CONFIG_HOME}/niri/config.d/50-startup.kdl"
    NIRI_BINDS_CFG="${XDG_CONFIG_HOME}/niri/config.d/70-binds.kdl"
    NIRI_ENV_TARGET="${NIRI_CFG}"
    NIRI_STARTUP_TARGET="${NIRI_CFG}"
    NIRI_BINDS_TARGET="${NIRI_CFG}"

    [[ -f "$NIRI_ENV_CFG" ]] && NIRI_ENV_TARGET="$NIRI_ENV_CFG"
    [[ -f "$NIRI_STARTUP_CFG" ]] && NIRI_STARTUP_TARGET="$NIRI_STARTUP_CFG"
    [[ -f "$NIRI_BINDS_CFG" ]] && NIRI_BINDS_TARGET="$NIRI_BINDS_CFG"

    if [[ -f "$NIRI_CFG" ]]; then
      # Alis includes a built-in Quickshell Polkit agent. Only patch an
      # uncommented legacy external agent line if a user config already has one.
      if grep -qE '^[[:space:]]*spawn-at-startup "/usr/lib/mate-polkit/polkit-mate-authentication-agent-1"' "$NIRI_STARTUP_TARGET" 2>/dev/null; then
        POLKIT_AGENT="$(get-polkit-agent)"
        if [[ -n "$POLKIT_AGENT" ]]; then
          sed -i "s|spawn-at-startup \"/usr/lib/mate-polkit/polkit-mate-authentication-agent-1\"|spawn-at-startup \"${POLKIT_AGENT}\"|" "$NIRI_STARTUP_TARGET"
          log_success "Polkit agent: $(basename "$(dirname "$POLKIT_AGENT")")/$(basename "$POLKIT_AGENT")"
        else
          log_info "Polkit agent: built-in Quickshell agent"
        fi
      else
        log_success "Polkit agent: built-in Quickshell agent"
      fi

      # Patch config.kdl: detect QT platform theme
      # plasma-integration provides the "kde" QPA platform theme plugin which reads
      # colors from kdeglobals. Without it, Qt apps can't use KDE color schemes.
      # We check for plasma-integration (not plasma-desktop) because it can be
      # installed standalone for KDE theming without the full Plasma desktop.
      if pacman -Q plasma-integration &>/dev/null 2>&1 || \
         dpkg -l plasma-integration 2>/dev/null | grep -q '^ii' || \
         rpm -q plasma-integration &>/dev/null 2>&1; then
        : # plasma-integration installed — keep "kde" platform theme (reads kdeglobals)
        log_success "Qt theme: kde (plasma-integration detected)"
      else
        # No plasma-integration: fall back to qt6ct
        # NOTE: This is suboptimal — Darkly style won't read kdeglobals colors properly.
        # The user should install plasma-integration for correct Material You Qt theming.
        sed -i 's/QT_QPA_PLATFORMTHEME "kde"/QT_QPA_PLATFORMTHEME "qt6ct"/' "$NIRI_ENV_TARGET"
        log_warning "Qt theme: qt6ct (plasma-integration not found — install it for proper Qt theming)"
      fi

      _launcher_path_escaped="${ALIS_LAUNCHER_PATH//&/\\&}"
      sed -i \
        -e 's|spawn "bash" "-lc" "exec \"\$(alis path)/scripts/launch-terminal.sh\""|spawn "'"${_launcher_path_escaped}"'" "terminal"|' \
        -e 's|spawn "bash" "-lc" "exec \"\$(alis path)/scripts/close-window.sh\""|spawn "'"${_launcher_path_escaped}"'" "close-window"|' \
        "$NIRI_BINDS_TARGET"
      sed -i \
        -e 's|spawn "alis" "|spawn "'"${_launcher_path_escaped}"'" "|g' \
        "$NIRI_BINDS_TARGET"
    fi
    ;;
esac

# Fresh installs need the same override repair as upgrades. Otherwise
# 75-alis-launcher-binds.kdl is loaded after 70 and still calls blocked alis.
if [[ -f "${XDG_CONFIG_HOME}/niri/config.kdl" ]]; then
  if ! bash "${REPO_ROOT}/scripts/repair-niri-alis-keybinds.sh"; then
    log_error "Niri hotkey launcher repair failed; original files are backed up"
    return 1
  fi
fi

# Theming templates — defaults/ is the primary source (kept in sync with dots/)
if [[ -d "defaults/matugen" ]]; then
  install_dir__sync "defaults/matugen" "${XDG_CONFIG_HOME}/matugen"
  log_success "Theming templates installed (defaults)"
elif [[ -d "dots/.config/matugen" ]]; then
  install_dir__sync "dots/.config/matugen" "${XDG_CONFIG_HOME}/matugen"
  log_success "Theming templates installed (dots)"
fi

# ii-pixel-sddm theme (login screen matching ii lockscreen aesthetic)
# This MUST run AFTER theming templates are deployed above, because the distributed
# config includes the SDDM sync post_hook template.
if command -v sddm &>/dev/null; then
  if [[ "${INSTALL_FIRSTRUN}" == true ]]; then
    if [[ "${ask}" == "true" ]]; then
      tui_info "Recommended: install ii-pixel-sddm login theme (matches Alis lockscreen)."
      if tui_confirm "Install ii-pixel-sddm now?" "yes"; then
        extras_install_sddm_theme "yes"
      else
        log_info "Skipping ii-pixel-sddm setup"
      fi
    else
      # Non-interactive: auto-install SDDM theme
      extras_install_sddm_theme "yes"
    fi
  fi
fi

# Fuzzel (launcher)
if [[ -d "dots/.config/fuzzel" ]]; then
  install_dir__sync "dots/.config/fuzzel" "${XDG_CONFIG_HOME}/fuzzel"
  log_success "Fuzzel config installed"
fi

# Starship (prompt)
if [[ -f "defaults/starship/starship.toml" ]]; then
  install_file__auto_backup "defaults/starship/starship.toml" "${XDG_CONFIG_HOME}/starship.toml"
  log_success "Starship config installed"
fi

# Fish shell config (starship init, terminal sequences, aliases)
if [[ -d "dots/.config/fish" ]]; then
  # Install config.fish and auto-Niri.fish (first run: overwrite, update: preserve)
  for fish_file in config.fish auto-Niri.fish; do
    if [[ -f "dots/.config/fish/${fish_file}" ]]; then
      install_file__auto_backup "dots/.config/fish/${fish_file}" "${XDG_CONFIG_HOME}/fish/${fish_file}"
    fi
  done
  log_success "Fish shell config installed"

  # Set Fish as default shell if requested
  if [[ "${ALIS_SET_DEFAULT_SHELL:-}" == "true" ]]; then
    if command -v chsh &>/dev/null; then
      local fish_path
      fish_path=$(command -v fish 2>/dev/null)
      if [[ -n "$fish_path" ]] && [[ -x "$fish_path" ]]; then
        if chsh -s "$fish_path" 2>/dev/null; then
          log_success "Default shell set to Fish ($fish_path)"
        else
          log_warning "Could not set default shell (may require password)"
        fi
      else
        log_warning "Fish shell not found in PATH"
      fi
    else
      log_warning "chsh not available - cannot set default shell"
    fi
  fi
fi

# Foot terminal config
if [[ -f "dots/.config/foot/foot.ini" ]]; then
  install_file__auto_backup "dots/.config/foot/foot.ini" "${XDG_CONFIG_HOME}/foot/foot.ini"
  log_success "Foot terminal config installed"
fi

# Kitty terminal config
if [[ -f "dots/.config/kitty/kitty.conf" ]]; then
  install_file__auto_backup "dots/.config/kitty/kitty.conf" "${XDG_CONFIG_HOME}/kitty/kitty.conf"
  log_success "Kitty terminal config installed"
fi

# Alacritty: patch legacy fields that cause parse errors on Alacritty ≥0.14
# CachyOS and other distros ship default configs with deprecated top-level fields
# like live_config_reload that were moved under [general] in 0.14+.
_alacritty_conf="${XDG_CONFIG_HOME}/alacritty/alacritty.toml"
if [[ -f "$_alacritty_conf" ]]; then
  if grep -qE '^live_config_reload\s*=' "$_alacritty_conf" 2>/dev/null; then
    sed -i '/^live_config_reload\s*=/d' "$_alacritty_conf"
    log_success "Alacritty: removed deprecated live_config_reload (moved to [general] in 0.14+)"
  fi
fi

# Konsole config (if installed)
if command -v konsole &>/dev/null; then
  if [[ -f "dots/.config/konsolerc" ]]; then
    install_file__auto_backup "dots/.config/konsolerc" "${XDG_CONFIG_HOME}/konsolerc"
  fi
  if [[ -f "dots/.local/share/konsole/Profile 1.profile" ]]; then
    mkdir -p "${XDG_DATA_HOME}/konsole"
    install_file "dots/.local/share/konsole/Profile 1.profile" "${XDG_DATA_HOME}/konsole/Profile 1.profile"
  fi
  log_success "Konsole config installed"
fi

# Electron app Wayland flags (Chrome, VS Code)
for flagfile in chrome-flags.conf code-flags.conf; do
  if [[ -f "dots/.config/${flagfile}" ]]; then
    install_file__auto_backup "dots/.config/${flagfile}" "${XDG_CONFIG_HOME}/${flagfile}"
  fi
done

# Darkly Qt style config
if [[ -f "dots/.config/darklyrc" ]]; then
  install_file "dots/.config/darklyrc" "${XDG_CONFIG_HOME}/darklyrc"
fi

# MPV config
if [[ -f "dots/.config/mpv/mpv.conf" ]]; then
  install_file__auto_backup "dots/.config/mpv/mpv.conf" "${XDG_CONFIG_HOME}/mpv/mpv.conf"
fi

# GTK settings
for gtkver in gtk-3.0 gtk-4.0; do
  if [[ -d "dots/.config/${gtkver}" ]]; then
    install_dir "dots/.config/${gtkver}" "${XDG_CONFIG_HOME}/${gtkver}"
  fi
done

# KDE settings (for Qt apps like Dolphin, Kate, etc.)
# These are controlled by Alis for theming - always overwrite
if [[ -f "defaults/kde/kdeglobals" ]]; then
  install_file "defaults/kde/kdeglobals" "${XDG_CONFIG_HOME}/kdeglobals"
elif [[ -f "dots/.config/kdeglobals" ]]; then
  install_file "dots/.config/kdeglobals" "${XDG_CONFIG_HOME}/kdeglobals"
fi

# Dolphin config — only if dolphin is installed (nautilus is now the default file manager)
if command -v dolphin &>/dev/null; then
  if [[ -f "defaults/kde/dolphinrc" ]]; then
    install_file "defaults/kde/dolphinrc" "${XDG_CONFIG_HOME}/dolphinrc"
  elif [[ -f "dots/.config/dolphinrc" ]]; then
    install_file "dots/.config/dolphinrc" "${XDG_CONFIG_HOME}/dolphinrc"
  fi

  # KDE service menu (enables "Open terminal here" in Dolphin right-click)
  if [[ -f "defaults/kde/kservicemenurc" ]]; then
    install_file "defaults/kde/kservicemenurc" "${XDG_CONFIG_HOME}/kservicemenurc"
  elif [[ -f "dots/.config/kservicemenurc" ]]; then
    install_file "dots/.config/kservicemenurc" "${XDG_CONFIG_HOME}/kservicemenurc"
  fi

  # Dolphin panel layout state
  # Dolphin stores panel visibility in dolphinstaterc which overrides dolphinrc.
  # Policy:
  # - Fresh install: apply our clean layout so users don't get all panels enabled.
  # - Update: preserve user's custom layout by default.
  # - User can force reset via --reset-dolphin-layout.
  DOLPHIN_STATE_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/dolphinstaterc"
  if [[ "${INSTALL_FIRSTRUN}" == true || "${RESET_DOLPHIN_LAYOUT}" == true ]]; then
    if [[ -f "defaults/kde/dolphinstaterc" ]]; then
      mkdir -p "${XDG_STATE_HOME:-$HOME/.local/state}"
      install_file "defaults/kde/dolphinstaterc" "${DOLPHIN_STATE_FILE}"
      log_success "Dolphin panel layout state reset"
    elif [[ -f "${DOLPHIN_STATE_FILE}" ]]; then
      rm -f "${DOLPHIN_STATE_FILE}"
      log_success "Dolphin panel layout state cleaned"
    fi
  fi
fi

# Clean up obsolete .new files from previous installs
# These files are no longer created - kdeglobals and dolphinrc are always overwritten
for obsolete_new in "${XDG_CONFIG_HOME}/kdeglobals.new" \
                    "${XDG_CONFIG_HOME}/dolphinrc.new"; do
  if [[ -f "$obsolete_new" ]]; then
    rm -f "$obsolete_new"
    log_success "Cleaned obsolete ${obsolete_new##*/}"
  fi
done

# Kvantum (Qt theming)
if [[ -d "dots/.config/Kvantum" ]]; then
  install_dir "dots/.config/Kvantum" "${XDG_CONFIG_HOME}/Kvantum"
fi

# Copy Colloid theme to user Kvantum folder if installed
if [[ -d "/usr/share/Kvantum/Colloid" ]]; then
  tui_info "Setting up Kvantum Colloid theme..."
  mkdir -p "${XDG_CONFIG_HOME}/Kvantum/Colloid"
  cp -r /usr/share/Kvantum/Colloid/* "${XDG_CONFIG_HOME}/Kvantum/Colloid/"
  log_success "Kvantum Colloid theme configured"
fi

# Setup MaterialAdw folder for dynamic theming
mkdir -p "${XDG_CONFIG_HOME}/Kvantum/MaterialAdw"
if [[ -f "${XDG_CONFIG_HOME}/Kvantum/Colloid/ColloidDark.kvconfig" ]]; then
  cp "${XDG_CONFIG_HOME}/Kvantum/Colloid/ColloidDark.kvconfig" "${XDG_CONFIG_HOME}/Kvantum/MaterialAdw/MaterialAdw.kvconfig"
fi

# Vesktop themes (Discord theming with Material You colors)
if [[ -d "dots/.config/vesktop/themes" ]]; then
  mkdir -p "${XDG_CONFIG_HOME}/vesktop/themes"
  mkdir -p "${XDG_CONFIG_HOME}/Vesktop/themes"

  # Migrate: Remove old theme files from previous versions
  OLD_VESKTOP_THEMES=(
    "midnight-ii.theme.css"
    "dms-midnight.theme.css"
    "system24-ii.theme.css"
    "system24-palette.css"
    "ii-palette.css"
    "ii-system24.theme.css"
  )
  for old_theme in "${OLD_VESKTOP_THEMES[@]}"; do
    if [[ -f "${XDG_CONFIG_HOME}/vesktop/themes/${old_theme}" ]]; then
      rm -f "${XDG_CONFIG_HOME}/vesktop/themes/${old_theme}"
      log_success "Removed old Vesktop theme: ${old_theme}"
    fi
    if [[ -f "${XDG_CONFIG_HOME}/Vesktop/themes/${old_theme}" ]]; then
      rm -f "${XDG_CONFIG_HOME}/Vesktop/themes/${old_theme}"
      log_success "Removed old Vesktop theme: ${old_theme} (Vesktop/)"
    fi
  done

  install_dir "dots/.config/vesktop/themes" "${XDG_CONFIG_HOME}/vesktop/themes"
  install_dir "dots/.config/vesktop/themes" "${XDG_CONFIG_HOME}/Vesktop/themes"
  log_success "Vesktop Material You theme installed"

  # Best-effort verification (helps diagnose "update didn't apply" reports)
  VESKTOP_THEME_A="${XDG_CONFIG_HOME}/vesktop/themes/system24.theme.css"
  VESKTOP_THEME_B="${XDG_CONFIG_HOME}/Vesktop/themes/system24.theme.css"
  if [[ ! -f "$VESKTOP_THEME_A" && ! -f "$VESKTOP_THEME_B" ]]; then
    log_warning "Vesktop theme file was not found after install"
    log_warning "Expected: $VESKTOP_THEME_A"
    log_warning "      or: $VESKTOP_THEME_B"
    log_warning "Set SYSTEM24_PALETTE_CSS to your Vesktop themes path if it differs"
  fi
fi

# Fontconfig
if [[ -d "dots/.config/fontconfig" ]]; then
  install_dir__sync "dots/.config/fontconfig" "${XDG_CONFIG_HOME}/fontconfig"
fi

# Config (use defaults for distribution)
if [[ -f "defaults/config.json" ]]; then
  v mkdir -p "${DOTS_CORE_CONFDIR}"
  install_file__auto_backup "defaults/config.json" "${DOTS_CORE_CONFDIR}/config.json"
fi

# DISABLED: WebApp plugins — requires quickshell-webengine rebuild, re-enable when ready
# if [[ -d "defaults/plugins" ]]; then
#   PLUGINS_DIR="${XDG_CONFIG_HOME}/illogical-impulse/plugins"
#   v mkdir -p "$PLUGINS_DIR"
#   for plugin_dir in defaults/plugins/*/; do
#     plugin_name=$(basename "$plugin_dir")
#     dest="${PLUGINS_DIR}/${plugin_name}"
#     if [[ ! -d "$dest" ]]; then
#       log_info "Installing default plugin: $plugin_name"
#       v cp -r "$plugin_dir" "$dest"
#     else
#       # Update userscripts only (don't overwrite user's manifest/icon)
#       if [[ -d "${plugin_dir}scripts" ]]; then
#         v mkdir -p "${dest}/scripts"
#         v cp -r "${plugin_dir}scripts/"* "${dest}/scripts/" 2>/dev/null || true
#       fi
#     fi
#   done
# fi

#####################################################################################
# Apply required migrations automatically
#####################################################################################
if [[ "${SKIP_MIGRATIONS}" != "true" ]]; then
  run_migrations_auto
fi

#####################################################################################
# Mark first run complete
#####################################################################################
function gen_firstrun(){
  x mkdir -p "$(dirname ${FIRSTRUN_FILE})"
  x touch "${FIRSTRUN_FILE}"
  x mkdir -p "$(dirname ${INSTALLED_LISTFILE})"
  realpath -se "${FIRSTRUN_FILE}" >> "${INSTALLED_LISTFILE}"
}

v gen_firstrun
v dedup_and_sort_listfile "${INSTALLED_LISTFILE}" "${INSTALLED_LISTFILE}"

#####################################################################################
# Environment variables are configured in Niri
#####################################################################################
tui_info "Configuring environment variables..."

# Primary: environment {} block in Niri config.kdl (already installed)
# Secondary: shell profile files for terminals outside Niri session (SSH, TTY, etc.)

# Verify Niri config has the variable
if grep -q "ALIS_VENV" "${XDG_CONFIG_HOME}/niri/config.kdl" 2>/dev/null || \
   grep -q "ILLOGICAL_IMPULSE_VIRTUAL_ENV" "${XDG_CONFIG_HOME}/niri/config.kdl" 2>/dev/null; then
    log_success "Environment variable configured in Niri config"
else
    log_warning "ALIS_VENV not found in Niri config"
fi

# Write shell profile env vars (for SSH, TTY, non-Niri terminals)
VENV_PATH="${XDG_STATE_HOME:-$HOME/.local/state}/alis-framework/alis/.venv"
[[ ! -d "$VENV_PATH" && -d "${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/.venv" ]] && VENV_PATH="${XDG_STATE_HOME:-$HOME/.local/state}/quickshell/.venv"

# Bash: source from .bashrc
BASH_ENV_MARKER="# Alis environment"
if [[ -f "$HOME/.bashrc" ]]; then
    # Clean up old markers
    sed -i '/Alis-env.sh/d' "$HOME/.bashrc"
    # Remove any existing Alis block
    sed -i "/${BASH_ENV_MARKER}/,/# end Alis/d" "$HOME/.bashrc"
fi
cat >> "$HOME/.bashrc" << BEOF

${BASH_ENV_MARKER}
export ALIS_VENV="${VENV_PATH}"
export ILLOGICAL_IMPULSE_VIRTUAL_ENV="\$ALIS_VENV"
# Only emit terminal sequences and prompt hooks in interactive shells so
# non-interactive SSH/rsync/scp/sftp sessions keep a clean stdout protocol.
case \$- in
  *i*)
    if [ -t 1 ]; then
      if [ -f ~/.local/state/alis-framework/alis/generated/terminal/sequences.txt ]; then
        cat ~/.local/state/alis-framework/alis/generated/terminal/sequences.txt
      elif [ -f ~/.local/state/quickshell/user/generated/terminal/sequences.txt ]; then
        cat ~/.local/state/quickshell/user/generated/terminal/sequences.txt
      fi
    fi
    if command -v starship >/dev/null 2>&1; then
      eval "\$(starship init bash)"
    fi
    ;;
esac
# end Alis
BEOF
log_success "Bash environment configured"

# Fish: conf.d snippet
FISH_CONF_DIR="${XDG_CONFIG_HOME}/fish/conf.d"
mkdir -p "$FISH_CONF_DIR"
cat > "${FISH_CONF_DIR}/alis-env.fish" << FEOF
# Alis environment — auto-generated by setup install
set -gx ALIS_VENV "${VENV_PATH}"
set -gx ILLOGICAL_IMPULSE_VIRTUAL_ENV "\$ALIS_VENV"
FEOF
log_success "Fish environment configured"

# Zsh: source from .zshrc (if zsh is installed)
if [[ -f "$HOME/.zshrc" ]]; then
    sed -i '/Alis-env.sh/d' "$HOME/.zshrc"
    sed -i "/${BASH_ENV_MARKER}/,/# end Alis/d" "$HOME/.zshrc"
    cat >> "$HOME/.zshrc" << ZEOF

${BASH_ENV_MARKER}
export ALIS_VENV="${VENV_PATH}"
export ILLOGICAL_IMPULSE_VIRTUAL_ENV="\$ALIS_VENV"
# Only emit terminal sequences and prompt hooks in interactive shells so
# non-interactive SSH/rsync/scp/sftp sessions keep a clean stdout protocol.
if [[ -o interactive ]]; then
  if [ -t 1 ]; then
    if [ -f ~/.local/state/alis-framework/alis/generated/terminal/sequences.txt ]; then
      cat ~/.local/state/alis-framework/alis/generated/terminal/sequences.txt
    elif [ -f ~/.local/state/quickshell/user/generated/terminal/sequences.txt ]; then
      cat ~/.local/state/quickshell/user/generated/terminal/sequences.txt
    fi
  fi
  if command -v starship >/dev/null 2>&1; then
    eval "\$(starship init zsh)"
  fi
fi
# end Alis
ZEOF
    log_success "Zsh environment configured"
fi

# Fix Qt Icons (Apply GTK icon theme to KDE/Qt globals)
# This ensures Qt apps use the same icons as GTK apps
GTK_SETTINGS="${XDG_CONFIG_HOME}/gtk-3.0/settings.ini"
KDE_GLOBALS="${XDG_CONFIG_HOME}/kdeglobals"

if [[ -f "$GTK_SETTINGS" ]]; then
    ICON_THEME=$(grep "gtk-icon-theme-name" "$GTK_SETTINGS" | cut -d= -f2 | xargs)
    if [[ -n "$ICON_THEME" ]]; then
        if ! ${quiet:-false}; then
          tui_info "Applying icon theme '$ICON_THEME' to Qt/KDE..."
        fi

        # Ensure [Icons] section exists
        if ! grep -q "\[Icons\]" "$KDE_GLOBALS" 2>/dev/null; then
            mkdir -p "$(dirname "$KDE_GLOBALS")"
            echo -e "\n[Icons]" >> "$KDE_GLOBALS"
        fi

        # Update or add Theme key
        if grep -q "Theme=" "$KDE_GLOBALS"; then
            sed -i "s/^Theme=.*/Theme=$ICON_THEME/" "$KDE_GLOBALS"
        else
            # Insert after [Icons]
            sed -i "/\[Icons\]/a Theme=$ICON_THEME" "$KDE_GLOBALS"
        fi
        log_success "Qt icon theme configured"
    fi
fi

#####################################################################################
# Set default MIME associations (only if not already set)
#####################################################################################
tui_info "Configuring default applications..."

# Function to set MIME default only if not already configured or set to something broken
# Note: xdg-mime may fail without a graphical session, so we handle errors gracefully
set_mime_default_if_missing() {
    local mime_type="$1"
    local desktop_file="$2"

    # Check if the desktop file exists
    if [[ ! -f "/usr/share/applications/${desktop_file}" ]] && [[ ! -f "${XDG_DATA_HOME}/applications/${desktop_file}" ]]; then
        return 1  # Desktop file not available
    fi

    # xdg-mime requires a graphical session, skip if not available
    if ! command -v xdg-mime &>/dev/null; then
        return 1
    fi

    # Get current default (may fail without D-Bus session)
    local current_default
    current_default=$(xdg-mime query default "$mime_type" 2>/dev/null) || return 1

    # If no default set, or default is a non-editor for text files, set our default
    if [[ -z "$current_default" ]]; then
        xdg-mime default "$desktop_file" "$mime_type" 2>/dev/null || return 1
        return 0
    fi

    # For text files, check if current default is actually a text editor
    # (avoid cases where okular or other non-editors are set)
    if [[ "$mime_type" == text/* ]]; then
        case "$current_default" in
            *kate*|*gedit*|*code*|*vim*|*nvim*|*emacs*|*nano*|*sublime*|*atom*|*notepad*|*helix*|*zed*)
                # Already set to a proper editor, don't change
                return 1
                ;;
            *)
                # Not a known editor, set our default
                xdg-mime default "$desktop_file" "$mime_type" 2>/dev/null || return 1
                return 0
                ;;
        esac
    fi

    return 1  # Already has a valid default
}

# Detect available text editor (in order of preference)
TEXT_EDITOR=""
for editor in org.gnome.TextEditor.desktop org.gnome.gedit.desktop org.kde.kate.desktop code.desktop vim.desktop; do
    if [[ -f "/usr/share/applications/${editor}" ]] || [[ -f "${XDG_DATA_HOME:-$HOME/.local/share}/applications/${editor}" ]]; then
        TEXT_EDITOR="$editor"
        break
    fi
done

# Set text editor defaults if we found one
if [[ -n "$TEXT_EDITOR" ]]; then
    set_mime_default_if_missing "text/plain" "$TEXT_EDITOR" && log_success "Set default text editor: $TEXT_EDITOR" || true
    # Also set for common config file types
    for mime in text/x-shellscript application/x-shellscript text/x-python text/x-script.python; do
        set_mime_default_if_missing "$mime" "$TEXT_EDITOR" 2>/dev/null || true
    done
fi

# Detect and set file manager (prefer Alis Files built-in native manager)
FILE_MANAGER=""
for fm in org.alis.Files.desktop org.gnome.Nautilus.desktop thunar.desktop pcmanfm.desktop org.kde.dolphin.desktop; do
    if [[ -f "${XDG_DATA_HOME:-$HOME/.local/share}/applications/${fm}" ]] || [[ -f "/usr/share/applications/${fm}" ]]; then
        FILE_MANAGER="$fm"
        break
    fi
done

if [[ -n "$FILE_MANAGER" ]]; then
    set_mime_default_if_missing "inode/directory" "$FILE_MANAGER" && log_success "Set default file manager: $FILE_MANAGER" || true
fi

# Detect and set image viewer
IMAGE_VIEWER=""
for viewer in org.gnome.Loupe.desktop org.gnome.eog.desktop org.kde.gwenview.desktop feh.desktop; do
    if [[ -f "/usr/share/applications/${viewer}" ]] || [[ -f "${XDG_DATA_HOME:-$HOME/.local/share}/applications/${viewer}" ]]; then
        IMAGE_VIEWER="$viewer"
        break
    fi
done

if [[ -n "$IMAGE_VIEWER" ]]; then
    for mime in image/png image/jpeg image/gif image/webp image/bmp; do
        set_mime_default_if_missing "$mime" "$IMAGE_VIEWER" 2>/dev/null || true
    done
    log_success "Set default image viewer: $IMAGE_VIEWER"
fi

# Detect and set PDF viewer
PDF_VIEWER=""
for viewer in org.gnome.Evince.desktop org.kde.okular.desktop zathura.desktop; do
    if [[ -f "/usr/share/applications/${viewer}" ]] || [[ -f "${XDG_DATA_HOME:-$HOME/.local/share}/applications/${viewer}" ]]; then
        PDF_VIEWER="$viewer"
        break
    fi
done

if [[ -n "$PDF_VIEWER" ]]; then
    set_mime_default_if_missing "application/pdf" "$PDF_VIEWER" && log_success "Set default PDF viewer: $PDF_VIEWER" || true
fi

# Detect and set web browser
WEB_BROWSER=""
for browser in firefox.desktop chromium.desktop google-chrome.desktop brave-browser.desktop; do
    if [[ -f "/usr/share/applications/${browser}" ]] || [[ -f "${XDG_DATA_HOME:-$HOME/.local/share}/applications/${browser}" ]]; then
        WEB_BROWSER="$browser"
        break
    fi
done

if [[ -n "$WEB_BROWSER" ]]; then
    for mime in x-scheme-handler/http x-scheme-handler/https text/html; do
        set_mime_default_if_missing "$mime" "$WEB_BROWSER" 2>/dev/null || true
    done
    log_success "Set default web browser: $WEB_BROWSER"
fi

tui_info "Copying wallpapers..."

#####################################################################################
# Copy bundled wallpapers to user's Pictures/Wallpapers (always, don't overwrite)
#####################################################################################
# Ensure II_TARGET is defined (in case SKIP_QUICKSHELL was set)
II_TARGET="${II_TARGET:-${XDG_CONFIG_HOME}/quickshell/alis}"
# Validate xdg-user-dir output: must be absolute and not equal to $HOME itself
_xdg_pictures="$(xdg-user-dir PICTURES 2>/dev/null || true)"
if [[ -z "$_xdg_pictures" || "$_xdg_pictures" != /* || "$_xdg_pictures" == "$HOME" ]]; then
  _xdg_pictures="$HOME/Pictures"
fi
USER_WALLPAPERS_DIR="${_xdg_pictures}/Wallpapers"
if [[ -d "${II_TARGET}/assets/wallpapers" ]]; then
  mkdir -p "${USER_WALLPAPERS_DIR}"
  COPIED_COUNT=0
  for wallpaper in "${II_TARGET}/assets/wallpapers"/*; do
    if [[ -f "$wallpaper" ]]; then
      dest="${USER_WALLPAPERS_DIR}/$(basename "$wallpaper")"
      if [[ ! -f "$dest" ]] || [[ ! -s "$dest" ]]; then
        cp -f "$wallpaper" "$dest"
        COPIED_COUNT=$((COPIED_COUNT + 1))
      fi
    fi
  done
  if [[ $COPIED_COUNT -gt 0 ]]; then
    log_success "Copied $COPIED_COUNT new wallpapers to ${USER_WALLPAPERS_DIR}"
  fi
fi

# Optional extra wallpapers (fresh install interactive only)
ALIS_WALLS_DEFAULT_OVERRIDE=""
if [[ "${INSTALL_FIRSTRUN}" == true && "${ask}" == "true" ]]; then
  if tui_confirm "Download and install Alis-Walls wallpapers?" "no"; then
    EXTRAS_ALIS_WALLS_FIRST_IMAGE=""
    extras_install_alis_walls
    ALIS_WALLS_FIRST="${EXTRAS_ALIS_WALLS_FIRST_IMAGE}"
    if [[ -n "$ALIS_WALLS_FIRST" ]] && tui_confirm "Replace Alis default wallpaper selection with an Alis-Walls wallpaper?" "yes"; then
      ALIS_WALLS_DEFAULT_OVERRIDE="$ALIS_WALLS_FIRST"
      log_success "Default wallpaper source switched to Alis-Walls"
    fi
  fi
fi

# Optional monochrome icon theme (YAMIS by dirn-typo).
# Preinstalled on fresh installs, but non-intrusive: only places the theme files
# in user-scope. Does NOT change the user's icon theme — they switch via Settings.
if [[ "${INSTALL_FIRSTRUN}" == true ]]; then
  if [[ "${ask}" == "true" ]]; then
    if tui_confirm "Install YAMIS monochrome icon theme? (~23 MiB, GPL-3, optional)" "yes"; then
      extras_install_yamis_icons
    else
      log_info "Skipping YAMIS icons (can install later via './setup extras')"
    fi
  else
    extras_install_yamis_icons
  fi
fi

#####################################################################################
# Set default wallpaper and generate initial theme (first run only)
#####################################################################################
# Pick the first available wallpaper (don't hardcode a filename that may not exist)
DEFAULT_WALLPAPER=""
if [[ -n "$ALIS_WALLS_DEFAULT_OVERRIDE" && -f "$ALIS_WALLS_DEFAULT_OVERRIDE" && -s "$ALIS_WALLS_DEFAULT_OVERRIDE" ]]; then
  DEFAULT_WALLPAPER="$ALIS_WALLS_DEFAULT_OVERRIDE"
fi
for candidate in \
  "${USER_WALLPAPERS_DIR}/G5uBmitWkAAyk8s.jpg" \
  "${USER_WALLPAPERS_DIR}/Angel1.png" \
  "${USER_WALLPAPERS_DIR}/qs-niri.jpg"
do
  [[ -n "$DEFAULT_WALLPAPER" ]] && break
  if [[ -f "$candidate" && -s "$candidate" ]]; then
    DEFAULT_WALLPAPER="$candidate"
    break
  fi
done
# Fallback: pick any wallpaper in the directory
if [[ -z "$DEFAULT_WALLPAPER" ]]; then
  for f in "${USER_WALLPAPERS_DIR}"/*.{jpg,jpeg,png,webp}; do
    if [[ -f "$f" && -s "$f" ]]; then
      DEFAULT_WALLPAPER="$f"
      break
    fi
  done
fi
if [[ "${INSTALL_FIRSTRUN}" == true && -n "${DEFAULT_WALLPAPER}" && -f "${DEFAULT_WALLPAPER}" ]]; then
  tui_info "Setting default wallpaper..."

  # Ensure output directories exist for color generation
  _init_gen_dir="${XDG_STATE_HOME}/alis-framework/alis/generated"
  mkdir -p "${_init_gen_dir}" "${_init_gen_dir}/wallpaper"
  if [[ ! -e "${XDG_STATE_HOME}/quickshell/user/generated" && ! -L "${XDG_STATE_HOME}/quickshell/user/generated" ]]; then
    mkdir -p "${XDG_STATE_HOME}/quickshell/user"
    ln -sfn "../../alis-framework/alis/generated" "${XDG_STATE_HOME}/quickshell/user/generated" 2>/dev/null || true
  fi
  mkdir -p "${XDG_CONFIG_HOME}/gtk-3.0"
  mkdir -p "${XDG_CONFIG_HOME}/gtk-4.0"
  mkdir -p "${XDG_CONFIG_HOME}/fuzzel"

  # Update config.json with default wallpaper path
  shell_config_json="${DOTS_CORE_CONFDIR}/config.json"
  if [[ -f "$shell_config_json" ]]; then
    if command -v jq >/dev/null 2>&1; then
      jq --arg path "${DEFAULT_WALLPAPER}" '.background.wallpaperPath = $path' \
        "$shell_config_json" > "${shell_config_json}.tmp" \
        && mv "${shell_config_json}.tmp" "$shell_config_json"
      log_success "Default wallpaper configured"
    fi
  fi

  # Generate initial theme colors using unified Python pipeline
  export ALIS_VENV="${XDG_STATE_HOME}/alis-framework/alis/.venv"
  [[ ! -d "$ALIS_VENV" && -d "${XDG_STATE_HOME}/quickshell/.venv" ]] && ALIS_VENV="${XDG_STATE_HOME}/quickshell/.venv"
  export ILLOGICAL_IMPULSE_VIRTUAL_ENV="${ALIS_VENV}"
  _init_python_cmd="${ALIS_VENV}/bin/python3"
  _init_gen_material="${II_TARGET}/scripts/colors/generate_colors_material.py"
  _init_template_dir="${XDG_CONFIG_HOME}/matugen"
  _init_scss_file="${_init_gen_dir}/material_colors.scss"
  _init_json_file="${_init_gen_dir}/colors.json"
  _init_palette_file="${_init_gen_dir}/palette.json"
  _init_terminal_file="${_init_gen_dir}/terminal.json"
  _init_meta_file="${_init_gen_dir}/theme-meta.json"
  _init_app_palette_file="${_init_gen_dir}/app-palette.json"
  _init_native_dispatch="${II_TARGET}/scripts/native-dispatch"

  _init_py=""
  [[ -x "$_init_python_cmd" ]] && _init_py="$_init_python_cmd" || { command -v python3 &>/dev/null && _init_py="python3"; }

  _init_color_cmd=()
  if [[ -x "$_init_native_dispatch" ]]; then
    _init_color_cmd=("$_init_native_dispatch" theme)
  elif [[ -n "$_init_py" && -f "$_init_gen_material" ]]; then
    _init_color_cmd=("$_init_py" "$_init_gen_material")
  fi

  if [[ ${#_init_color_cmd[@]} -gt 0 ]]; then
    tui_info "Generating theme colors from wallpaper..."
    _init_scss_tmp="${_init_scss_file}.tmp.$$"
    if "${_init_color_cmd[@]}" \
        --path "${DEFAULT_WALLPAPER}" --mode dark \
        --termscheme "${II_TARGET}/scripts/colors/terminal/scheme-base.json" --blend_bg_fg \
        --json-output "$_init_json_file" \
        --palette-output "$_init_palette_file" \
        --app-palette-output "$_init_app_palette_file" \
        --terminal-output "$_init_terminal_file" \
        --meta-output "$_init_meta_file" \
        --render-templates "$_init_template_dir" \
        > "$_init_scss_tmp" 2>/dev/null && [[ -s "$_init_json_file" ]]; then
      mv -f "$_init_scss_tmp" "$_init_scss_file"
      log_success "Theme colors generated"

      # Run applycolor.sh which handles GTK, KDE, Darkly, and terminal theming
      if [[ -s "$_init_scss_file" && -f "${II_TARGET}/scripts/colors/applycolor.sh" ]]; then
        bash "${II_TARGET}/scripts/colors/applycolor.sh" 2>/dev/null || true
        log_success "GTK/KDE/terminal theme colors applied"
      elif [[ -f "${II_TARGET}/scripts/colors/apply-gtk-theme.sh" ]]; then
        bash "${II_TARGET}/scripts/colors/apply-gtk-theme.sh" 2>/dev/null || true
        log_success "Qt Darkly theme colors generated (fallback)"
      fi
    else
      rm -f "$_init_scss_tmp"
      log_warning "Color generation failed. Theme may not work correctly."
    fi
  else
    log_warning "Theme color generator not available. GTK/Qt theming will not be applied."
  fi
fi

#####################################################################################
# Migrate: Generate Darkly.colors for existing users (Qt file dialogs fix)
#####################################################################################
DARKLY_COLORS_FILE="${XDG_DATA_HOME:-$HOME/.local/share}/color-schemes/Darkly.colors"
if [[ ! -f "${DARKLY_COLORS_FILE}" ]]; then
  tui_info "Generating Darkly color scheme for Qt apps..."

  # Ensure directory exists
  mkdir -p "$(dirname "${DARKLY_COLORS_FILE}")"

  # Try to regenerate from existing material colors
  MATERIAL_COLORS="${XDG_STATE_HOME}/alis-framework/alis/generated/material_colors.scss"
  [[ -f "${MATERIAL_COLORS}" ]] || MATERIAL_COLORS="${XDG_STATE_HOME}/quickshell/user/generated/material_colors.scss"
  if [[ -f "${MATERIAL_COLORS}" && -f "${II_TARGET}/scripts/colors/apply-gtk-theme.sh" ]]; then
    # Run the apply script which will generate Darkly.colors
    bash "${II_TARGET}/scripts/colors/apply-gtk-theme.sh" 2>/dev/null || true
    if [[ -f "${DARKLY_COLORS_FILE}" ]]; then
      log_success "Darkly color scheme generated for Qt apps"
    fi
  fi
fi

#####################################################################################
# Reset first run marker
#####################################################################################
QUICKSHELL_FIRST_RUN_FILE="${XDG_STATE_HOME}/alis-framework/alis/first_run.txt"
if [[ "${INSTALL_FIRSTRUN}" == true ]]; then
  if [[ -f "${QUICKSHELL_FIRST_RUN_FILE}" ]]; then
    x rm -f "${QUICKSHELL_FIRST_RUN_FILE}"
  fi
  if [[ -f "${XDG_STATE_HOME}/quickshell/user/first_run.txt" ]]; then
    x rm -f "${XDG_STATE_HOME}/quickshell/user/first_run.txt"
  fi
fi

#####################################################################################
# Create version.json for ShellUpdates service
#####################################################################################
if [[ -n "${II_TARGET}" && -d "${II_TARGET}" ]]; then
  REPO_COMMIT=""
  if command -v git &>/dev/null && [[ -d "${REPO_ROOT}/.git" ]]; then
    REPO_COMMIT=$(git -C "${REPO_ROOT}" rev-parse --short HEAD 2>/dev/null || echo "")
  fi
  write_version_info_json "${II_TARGET}/version.json" "rolling" "${REPO_COMMIT:-unknown}" "setup-install"
  log_success "Version tracking configured"
fi

#####################################################################################
# Final status checks
#####################################################################################
WARNINGS=()

if ! command -v niri >/dev/null; then
  WARNINGS+=("Niri compositor not found in PATH")
fi

if [[ ! -f "${XDG_CONFIG_HOME}/niri/config.kdl" ]]; then
  WARNINGS+=("Niri config not found at ~/.config/niri/config.kdl")
fi

if ! command -v qs >/dev/null; then
  WARNINGS+=("Quickshell (qs) not found in PATH")
fi

#####################################################################################
# File verification
#####################################################################################
if ! ${quiet:-false}; then
  _FILES_ELAPSED=$(( SECONDS - _FILES_STAGE_START ))
  echo ""
  tui_section_start "File verification"
  echo -e "  ${STY_FAINT}Stage completed in ${_FILES_ELAPSED}s${STY_RST}"
  echo ""

  # Critical QML files
  _VERIFY_ERRORS=0
  for _crit_file in "shell.qml" "GlobalStates.qml" "modules/common/Config.qml" \
                    "modules/common/Appearance.qml" "services/NiriService.qml"; do
    if [[ -f "${II_TARGET:-${XDG_CONFIG_HOME}/quickshell/alis}/${_crit_file}" ]]; then
      tui_verify_ok "${_crit_file}"
    else
      tui_verify_fail "${_crit_file}" "MISSING"
      ((_VERIFY_ERRORS++))
    fi
  done

  # Config files
  echo ""
  for _cfg_path \
    in "${XDG_CONFIG_HOME}/niri/config.kdl:Niri config" \
       "${DOTS_CORE_CONFDIR}/config.json:Alis config" \
       "${XDG_CONFIG_HOME}/matugen:Theming templates" \
       "${XDG_CONFIG_HOME}/fuzzel:Fuzzel config" \
       "${XDG_STATE_HOME}/alis-framework/alis/generated/colors.json:Theme colors"; do
    _cfg_file="${_cfg_path%%:*}"
    _cfg_label="${_cfg_path##*:}"
    if [[ -e "$_cfg_file" ]]; then
      tui_verify_ok "$_cfg_label"
    else
      tui_verify_skip "$_cfg_label" "not found (may be ok)"
    fi
  done

  echo ""
  if [[ $_VERIFY_ERRORS -gt 0 ]]; then
    tui_warn "$_VERIFY_ERRORS critical file(s) missing — run './setup doctor' to diagnose"
  else
    tui_success "All critical QML files verified"
  fi
  tui_section_end
fi

#####################################################################################
# Final Summary
#####################################################################################

# In quiet mode, just print a simple status line
if ${quiet:-false}; then
  if [[ "${IS_UPDATE}" == "true" ]]; then
    echo "Alis: update complete"
  else
    echo "Alis: install complete"
  fi
else
  echo ""
  echo ""

  if [[ "${IS_UPDATE}" == "true" ]]; then
    # Update-specific output
    printf "${STY_GREEN}${STY_BOLD}"
    cat << 'EOF'
╔══════════════════════════════════════════════════════════════╗
║                                                              ║
║                    ✓ Update Complete                         ║
║                                                              ║
╚══════════════════════════════════════════════════════════════╝
EOF
    printf "${STY_RST}"
    echo ""

    echo -e "${STY_BLUE}${STY_BOLD}┌─ What was updated${STY_RST}"
    echo -e "${STY_BLUE}│${STY_RST}"
    echo -e "${STY_BLUE}│${STY_RST}  ${STY_GREEN}✓${STY_RST} Quickshell alis synced to ~/.config/quickshell/alis/"
    echo -e "${STY_BLUE}│${STY_RST}  ${STY_GREEN}✓${STY_RST} Missing keybinds added to Niri config (if any)"
    echo -e "${STY_BLUE}│${STY_RST}  ${STY_GREEN}✓${STY_RST} Config migrations applied"
    echo -e "${STY_BLUE}│${STY_RST}"
    echo -e "${STY_BLUE}└──────────────────────────────${STY_RST}"
    echo ""
  else
    # Install output
    printf "${STY_GREEN}${STY_BOLD}"
    cat << 'EOF'
╔══════════════════════════════════════════════════════════════╗
║                                                              ║
║                  ✓ Installation Complete                     ║
║                                                              ║
╚══════════════════════════════════════════════════════════════╝
EOF
    printf "${STY_RST}"
    echo ""

    echo -e "${STY_BLUE}${STY_BOLD}┌─ What was installed${STY_RST}"
    echo -e "${STY_BLUE}│${STY_RST}"
    echo -e "${STY_BLUE}│${STY_RST}  ${STY_GREEN}✓${STY_RST} Quickshell alis copied to ~/.config/quickshell/alis/"
    echo -e "${STY_BLUE}│${STY_RST}  ${STY_GREEN}✓${STY_RST} Niri config wired to the alis launcher"
    echo -e "${STY_BLUE}│${STY_RST}  ${STY_GREEN}✓${STY_RST} GTK/Qt theming (Material You + Kvantum + Darkly)"
    echo -e "${STY_BLUE}│${STY_RST}  ${STY_GREEN}✓${STY_RST} Environment variables for ${DETECTED_SHELL:-your shell}"
    echo -e "${STY_BLUE}│${STY_RST}  ${STY_GREEN}✓${STY_RST} Default wallpaper and color scheme"
    echo -e "${STY_BLUE}│${STY_RST}  ${STY_GREEN}✓${STY_RST} User launcher, desktop entry, and icon"
    echo -e "${STY_BLUE}│${STY_RST}"
    echo -e "${STY_BLUE}└──────────────────────────────${STY_RST}"
    echo ""
  fi
fi

# Skip the rest of the summary in quiet mode
if ! ${quiet:-false}; then

  # Show warnings if any
  if [[ ${#WARNINGS[@]} -gt 0 ]]; then
    echo -e "${STY_YELLOW}${STY_BOLD}┌─ Warnings${STY_RST}"
    echo -e "${STY_YELLOW}│${STY_RST}"
    for warn in "${WARNINGS[@]}"; do
      echo -e "${STY_YELLOW}│${STY_RST}  ${STY_RED}⚠${STY_RST} ${warn}"
    done
    echo -e "${STY_YELLOW}│${STY_RST}"
    echo -e "${STY_YELLOW}└──────────────────────────────${STY_RST}"
    echo ""
  fi

  # REBOOT WARNING (first install only)
  if [[ "${IS_UPDATE}" != "true" ]]; then
    echo ""
    echo -e "${STY_CYAN}${STY_BOLD}┌─ Session Note${STY_RST}"
    echo -e "${STY_CYAN}│${STY_RST}"
    echo -e "${STY_CYAN}│${STY_RST}  ${STY_YELLOW}Log out or reboot${STY_RST} if new groups, env vars, or user services"
    echo -e "${STY_CYAN}│${STY_RST}  do not apply immediately in your current session."
    echo ""
  else
    echo -e "${STY_CYAN}${STY_BOLD}┌─ Session Note${STY_RST}"
    echo -e "${STY_CYAN}│${STY_RST}"
    echo -e "${STY_CYAN}│${STY_RST}  Reload Niri or restart the session if the updated launcher bindings"
    echo -e "${STY_CYAN}│${STY_RST}  are not visible immediately."
  fi
  echo -e "${STY_CYAN}└──────────────────────────────${STY_RST}"
  echo ""

  # Key shortcuts (only show on install, not update)
  if [[ "${IS_UPDATE}" != "true" ]]; then
    echo -e "${STY_PURPLE}${STY_BOLD}┌─ Key Shortcuts${STY_RST}"
    echo -e "${STY_PURPLE}│${STY_RST}"
    echo -e "${STY_PURPLE}│${STY_RST}  ${STY_INVERT} Super+Space ${STY_RST}     Search / Overview"
    echo -e "${STY_PURPLE}│${STY_RST}  ${STY_INVERT} Super+Tab ${STY_RST}       Niri Overview"
    echo -e "${STY_PURPLE}│${STY_RST}  ${STY_INVERT} Alt+Tab ${STY_RST}         Window switcher"
    echo -e "${STY_PURPLE}│${STY_RST}  ${STY_INVERT} Super+V ${STY_RST}         Clipboard history"
    echo -e "${STY_PURPLE}│${STY_RST}  ${STY_INVERT} Super+Alt+T ${STY_RST}     Edit Desktop & Wallpaper"
    echo -e "${STY_PURPLE}│${STY_RST}  ${STY_INVERT} Super+/ ${STY_RST}         Show all shortcuts"
    echo -e "${STY_PURPLE}│${STY_RST}"
    echo -e "${STY_PURPLE}└──────────────────────────────${STY_RST}"
    echo ""
  fi

  echo -e "${STY_FAINT}Backups saved to: ${BACKUP_DIR}${STY_RST}"
  echo -e "${STY_FAINT}Logs: alis logs${STY_RST}"
  echo ""

  if [[ "${IS_UPDATE}" == "true" ]]; then
    echo -e "${STY_GREEN}Done. Hot reload should kick in any second now.${STY_RST}"
  else
    echo -e "${STY_GREEN}Install complete. Alis is ready through the alis launcher.${STY_RST}"
  fi
  echo ""

fi  # end quiet check
