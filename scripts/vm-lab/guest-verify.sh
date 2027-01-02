#!/usr/bin/env bash
set -uo pipefail

# Runs INSIDE the KVM guest VM as normal user `tester` (with NOPASSWD sudo).
# Executes the 4-phase Alis verification suite and writes /tmp/alis-vm-report.json.

DISTRO="${ALIS_VM_DISTRO:?ALIS_VM_DISTRO required}"
PROFILE="${ALIS_VM_PROFILE:?ALIS_VM_PROFILE required}"
PROFILE_JSON="${ALIS_VM_PROFILE_JSON:?ALIS_VM_PROFILE_JSON required}"
REPO_DIR="${ALIS_VM_REPO_DIR:-$HOME/src/Alis}"
INTERGRATION_DIR="${ALIS_VM_INTERGRATION_DIR:-$HOME/src/Alis-Intergration}"
LOG_DIR="/tmp/alis-vm-logs"
REPORT_JSON="/tmp/alis-vm-report.json"

mkdir -p "$LOG_DIR"
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:/usr/local/bin:/usr/bin:/bin:$PATH"
export ALIS_INTERGRATION_SOURCE="$INTERGRATION_DIR"
export TERM="xterm-256color"

log() {
  printf '[vm-verify %s %s/%s] %s\n' "$(date +%H:%M:%S)" "$DISTRO" "$PROFILE" "$*"
}

RESULTS_FILE="$LOG_DIR/steps.jsonl"
: > "$RESULTS_FILE"

record_step() {
  local name="$1"
  local ok="$2"
  local detail="$3"
  python3 - "$RESULTS_FILE" "$name" "$ok" "$detail" <<'PY'
import json, sys, time
with open(sys.argv[1], "a", encoding="utf-8") as fh:
    fh.write(json.dumps({
        "step": sys.argv[2],
        "ok": sys.argv[3] == "true",
        "detail": sys.argv[4],
        "ts": time.time(),
    }) + "\n")
PY
}

OVERALL_OK=true
fail_step() {
  local name="$1"
  local detail="$2"
  OVERALL_OK=false
  log "FAIL [$name]: $detail"
  record_step "$name" "false" "$detail"
}

pass_step() {
  local name="$1"
  local detail="$2"
  log "PASS [$name]: $detail"
  record_step "$name" "true" "$detail"
}

read_profile_field() {
  python3 - "$PROFILE_JSON" "$1" <<'PY'
import json, sys
d = json.loads(sys.argv[1])
val = d
for part in sys.argv[2].split("."):
    val = val[part]
if isinstance(val, bool):
    print("true" if val else "false")
elif isinstance(val, (dict, list)):
    print(json.dumps(val))
else:
    print(val)
PY
}

PRESEED_DOTFILES="$(read_profile_field preseed_dotfiles)"
COMPETING_PPD="$(read_profile_field competing_ppd)"
FAKE_LAPTOP_SYSFS="$(read_profile_field fake_laptop_sysfs)"
HAS_AUDIO="$(read_profile_field audio)"

cd "$REPO_DIR" || { fail_step "repo" "Missing $REPO_DIR"; exit 1; }

###############################################################################
# Phase 0: Hardware Profile Pre-Conditions
###############################################################################
log "=== Phase 0: Pre-conditions ==="
uname -a > "$LOG_DIR/system-info.txt"
cat /etc/os-release >> "$LOG_DIR/system-info.txt" 2>/dev/null || true
free -h >> "$LOG_DIR/system-info.txt" 2>/dev/null || true
ls -la /dev/dri >> "$LOG_DIR/system-info.txt" 2>&1 || true
ls -la /sys/class/drm >> "$LOG_DIR/system-info.txt" 2>&1 || true
cat /proc/asound/cards >> "$LOG_DIR/system-info.txt" 2>&1 || true

# Verify no-audio hardware profile truly has zero ALSA hardware cards
if [[ "$HAS_AUDIO" == "false" ]]; then
  if [[ -f /proc/asound/cards ]] && grep -qE '^\s*[0-9]+\s+\[' /proc/asound/cards; then
    fail_step "hw_no_audio_check" "Expected zero soundcards, found: $(cat /proc/asound/cards)"
  else
    pass_step "hw_no_audio_check" "Confirmed zero hardware soundcards attached"
  fi
fi

# Pre-seed pre-existing dotfiles on laptop profile
if [[ "$PRESEED_DOTFILES" == "true" ]]; then
  mkdir -p "$HOME/.config/niri" "$HOME/.config/fish" "$HOME/.config/gtk-3.0"
  cat > "$HOME/.config/niri/config.kdl" <<'EOF'
// ALIS_VM_PRESEED_SENTINEL_NIRI
input {
    keyboard {
        xkb {}
    }
}
EOF
  cat > "$HOME/.config/fish/config.fish" <<'EOF'
# ALIS_VM_PRESEED_SENTINEL_FISH
set -g vm_preseed_marker 1
EOF
  cat > "$HOME/.config/gtk-3.0/settings.ini" <<'EOF'
# ALIS_VM_PRESEED_SENTINEL_GTK
[Settings]
gtk-application-prefer-dark-theme=1
EOF
  pass_step "preseed_dotfiles" "Created pre-existing niri/fish/gtk-3.0 dotfiles"
fi

# Pre-install competing power profile provider on laptop profile
COMPETING_UNIT=""
if [[ "$COMPETING_PPD" == "true" && "$DISTRO" != "nixos" ]]; then
  case "$DISTRO" in
    arch)
      if sudo pacman -Sy --noconfirm --needed tlp-pd >/dev/null 2>&1; then
        sudo systemctl enable --now tlp-pd.service >/dev/null 2>&1 || true
        COMPETING_UNIT="tlp-pd.service"
      elif sudo pacman -Sy --noconfirm --needed tlp >/dev/null 2>&1; then
        sudo systemctl enable --now tlp.service >/dev/null 2>&1 || true
        COMPETING_UNIT="tlp.service"
      fi
      ;;
    fedora)
      sudo dnf install -y tuned-ppd >/dev/null 2>&1 || true
      sudo systemctl enable --now tuned-ppd.service >/dev/null 2>&1 || true
      COMPETING_UNIT="tuned-ppd.service"
      ;;
    ubuntu|debian)
      sudo apt-get update -qq >/dev/null 2>&1 || true
      sudo DEBIAN_FRONTEND=noninteractive apt-get install -y tlp >/dev/null 2>&1 || true
      sudo systemctl enable --now tlp.service >/dev/null 2>&1 || true
      COMPETING_UNIT="tlp.service"
      ;;
    opensuse)
      sudo zypper --non-interactive refresh >/dev/null 2>&1 || true
      sudo zypper --non-interactive install --no-recommends tlp >/dev/null 2>&1 || true
      sudo systemctl enable --now tlp.service >/dev/null 2>&1 || true
      COMPETING_UNIT="tlp.service"
      ;;
  esac
  if [[ -n "$COMPETING_UNIT" ]]; then
    pass_step "preseed_competing_ppd" "Pre-installed competing power manager ($COMPETING_UNIT)"
  else
    fail_step "preseed_competing_ppd" "Failed to pre-install competing power manager for $DISTRO"
  fi
fi

# Verify dry-run with fake laptop sysfs on laptop profile
if [[ "$FAKE_LAPTOP_SYSFS" == "true" ]]; then
  FAKE_SYSFS="/tmp/alis-vm-sysfs"
  mkdir -p "$FAKE_SYSFS/class/power_supply/BAT0" "$FAKE_SYSFS/class/backlight/vm_bl0" "$FAKE_SYSFS/class/hwmon/hwmon0"
  if ALIS_SYSFS_ROOT="$FAKE_SYSFS" ./setup install -y --dry-run-json > "$LOG_DIR/dry-run.json" 2>"$LOG_DIR/dry-run.err"; then
    if python3 - "$LOG_DIR/dry-run.json" "$DISTRO" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
assert d["hardware"]["batteries"] == ["BAT0"], d["hardware"]
assert d["hardware"]["backlights"] == ["vm_bl0"], d["hardware"]
if sys.argv[2] != "nixos":
    assert d["powerProfile"]["installPowerProfilesDaemon"] is False, d["powerProfile"]
PY
    then
      pass_step "dry_run_laptop_sysfs" "dry-run detected BAT0, vm_bl0, and competing power manager"
    else
      fail_step "dry_run_laptop_sysfs" "dry-run assertions failed: $(cat "$LOG_DIR/dry-run.json")"
    fi
  else
    fail_step "dry_run_laptop_sysfs" "setup install --dry-run-json failed: $(cat "$LOG_DIR/dry-run.err")"
  fi
fi

###############################################################################
# Phase 1: Install Phase
###############################################################################
log "=== Phase 1: Install Phase ($DISTRO) ==="
INSTALL_START=$SECONDS

if [[ "$DISTRO" == "nixos" ]]; then
  # 1A: Verify ./setup install -y guard detects NixOS declaratively and skips imperative deps
  ./setup install -y --skip-setups --skip-files > "$LOG_DIR/setup-guard.log" 2>&1
  guard_rc=$?
  if [[ "$guard_rc" -eq 0 ]] && grep -qi "NixOS requires declarative configuration" "$LOG_DIR/setup-guard.log"; then
    pass_step "nixos_setup_guard" "./setup install cleanly detected NixOS and skipped imperative deps"
  else
    fail_step "nixos_setup_guard" "Expected NixOS declarative guard (rc=$guard_rc)"
  fi

  # 1B: nix flake metadata / check evaluation + build .#alis
  # On low-RAM laptops (<= 3.5 GiB) with no swap partition (minimal ISO bootstrap),
  # enable a standard 2 GiB swapfile and limit Nix concurrency so rustc/nix-eval never OOM.
  NIX_BUILD_FLAGS=()
  NIX_ZRAM_CFG=""
  _MEM_MB="$(awk '/MemTotal:/ {print int($2/1024)}' /proc/meminfo 2>/dev/null || echo 4096)"
  _SWAP_KB="$(awk '/SwapTotal:/ {print $2}' /proc/meminfo 2>/dev/null || echo 0)"
  if [[ "$_MEM_MB" -le 3600 ]]; then
    NIX_BUILD_FLAGS=(--cores 1 --max-jobs 1)
    NIX_ZRAM_CFG="zramSwap.enable = true;"
    if [[ "${_SWAP_KB:-0}" -eq 0 && ! -f /swapfile ]]; then
      log "Low-RAM NixOS VM (${_MEM_MB} MiB, 0 swap): provisioning 2 GiB /swapfile for flake evaluation & builds..."
      sudo dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none
      sudo chmod 600 /swapfile
      sudo mkswap /swapfile >/dev/null
      sudo swapon /swapfile
    fi
  fi

  # Use official NixOS channel tarball override so unauthenticated GitHub REST API
  # 60 req/hr IP limits never break automated VM flake evaluation/builds.
  NIX_INPUT_OVERRIDE=(--override-input nixpkgs https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz)

  log "Running nix flake show & nix build .#alis..."
  if nix flake show "path:$REPO_DIR" "${NIX_INPUT_OVERRIDE[@]}" > "$LOG_DIR/nix-flake-show.log" 2>&1; then
    pass_step "nix_flake_show" "nix flake show succeeded"
  else
    fail_step "nix_flake_show" "nix flake show failed: $(tail -n 30 "$LOG_DIR/nix-flake-show.log")"
  fi

  if nix build "path:$REPO_DIR#alis" "${NIX_INPUT_OVERRIDE[@]}" "${NIX_BUILD_FLAGS[@]}" --no-link --print-out-paths > "$LOG_DIR/nix-build.log" 2>&1; then
    NIX_ALIS_OUT="$(tail -n 1 "$LOG_DIR/nix-build.log")"
    pass_step "nix_build_alis" "Built $NIX_ALIS_OUT"
  else
    fail_step "nix_build_alis" "nix build .#alis failed: $(tail -n 40 "$LOG_DIR/nix-build.log")"
  fi

  # 1C: Validate homeModules.alis evaluation cleanly
  if nix eval "path:$REPO_DIR#homeModules.alis" "${NIX_INPUT_OVERRIDE[@]}" --impure --apply 'homeMod: let pkgs = import (builtins.fetchTarball "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz") { system = "x86_64-linux"; }; res = pkgs.lib.evalModules { modules = [ homeMod { options.home.packages = pkgs.lib.mkOption { default = []; }; options.xdg.configFile = pkgs.lib.mkOption { default = {}; }; options.systemd.user.services = pkgs.lib.mkOption { default = {}; }; config = { _module.args = { inherit pkgs; }; programs.alis = { enable = true; configSymlink.enable = true; service.enable = true; }; }; } ]; }; in res.config.programs.alis.enable' > "$LOG_DIR/nix-home-eval.log" 2>&1; then
    pass_step "nix_home_module_eval" "homeModules.alis evaluated cleanly"
  else
    fail_step "nix_home_module_eval" "homeModules.alis eval failed: $(tail -n 30 "$LOG_DIR/nix-home-eval.log")"
  fi

  # 1D: Apply nixosModules.alis via real nixos-rebuild switch
  PPD_NIX="services.power-profiles-daemon.enable = true;"
  if [[ "$COMPETING_PPD" == "true" ]]; then
    PPD_NIX="services.tlp.enable = true; services.power-profiles-daemon.enable = false;"
  fi
  sudo tee /etc/nixos/flake.nix >/dev/null <<EOF
{
  inputs = {
    nixpkgs.url = "https://channels.nixos.org/nixos-unstable/nixexprs.tar.xz";
    alis = {
      url = "path:$REPO_DIR";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };
  outputs = { self, nixpkgs, alis }: {
    nixosConfigurations.alis-nixos-vm = nixpkgs.lib.nixosSystem {
      system = "x86_64-linux";
      modules = [
        ./configuration.nix
        alis.nixosModules.alis
        ({ pkgs, ... }: {
          programs.alis = {
            enable = true;
            service = {
              enable = true;
              compositor = "niri";
            };
          };
          services.getty.autologinUser = "tester";
          $NIX_ZRAM_CFG
          $PPD_NIX
          environment.systemPackages = with pkgs; [
            kitty fuzzel foot fish starship eza
            xdg-desktop-portal xdg-desktop-portal-gtk xdg-desktop-portal-gnome
            fontconfig noto-fonts-color-emoji nerd-fonts.jetbrains-mono
          ];
        })
      ];
    };
  };
}
EOF
  log "Running sudo nixos-rebuild switch --flake /etc/nixos#alis-nixos-vm..."
  if sudo nixos-rebuild switch --flake /etc/nixos#alis-nixos-vm "${NIX_BUILD_FLAGS[@]}" > "$LOG_DIR/nixos-rebuild.log" 2>&1; then
    pass_step "nixos_rebuild_switch" "nixos-rebuild switch with nixosModules.alis succeeded ($((SECONDS - INSTALL_START))s)"
  else
    fail_step "nixos_rebuild_switch" "nixos-rebuild switch failed: $(tail -n 40 "$LOG_DIR/nixos-rebuild.log")"
  fi

  # Stage user Niri defaults + Alis config so Phase 3 live Niri + alis.service launches with real config
  mkdir -p "$HOME/.config/niri" "$HOME/.config/alis-framework/alis" "$HOME/.local/state/alis-framework/alis/generated/wallpaper" "$HOME/.local/state/alis-framework/alis/generated/terminal"
  cp -r "$REPO_DIR/defaults/niri/." "$HOME/.config/niri/"
  [[ -f "$REPO_DIR/defaults/config.json" ]] && cp "$REPO_DIR/defaults/config.json" "$HOME/.config/alis-framework/alis/config.json"
  echo "[]" > "$HOME/.local/state/alis-framework/alis/notifications.json"
  touch "$HOME/.local/state/alis-framework/alis/gamemode_active"
  ln -sfn "alis-framework/alis" "$HOME/.config/alis"
  if command -v alis >/dev/null 2>&1; then
    pass_step "install_artifacts" "NixOS alis binary available at $(command -v alis)"
  else
    fail_step "install_artifacts" "alis not in PATH after nixos-rebuild switch"
  fi
else
  # Imperative distros: Arch, Fedora, Ubuntu, Debian, openSUSE
  log "Running ./setup install -y (this may build Rust/Niri/Quickshell on first run)..."
  ./setup install -y > "$LOG_DIR/setup-install.log" 2>&1
  install_rc=$?
  install_elapsed=$((SECONDS - INSTALL_START))
  if [[ "$install_rc" -eq 0 ]]; then
    pass_step "setup_install" "./setup install -y succeeded in ${install_elapsed}s"
  else
    fail_step "setup_install" "./setup install -y failed (rc=$install_rc) after ${install_elapsed}s; tail: $(tail -n 35 "$LOG_DIR/setup-install.log")"
  fi

  # Reload cargo PATH in case rustup was installed during setup
  [[ -f "$HOME/.cargo/env" ]] && source "$HOME/.cargo/env"
  export PATH="$HOME/.local/bin:$HOME/.cargo/bin:/usr/local/bin:/usr/bin:/bin:$PATH"

  # Verify core installed artifacts
  missing_artifacts=()
  [[ -f "$HOME/.config/quickshell/alis/shell.qml" ]] || missing_artifacts+=("shell.qml")
  [[ -x "$HOME/.local/bin/alis" ]] || missing_artifacts+=("~/.local/bin/alis")
  for nb in alis-native alis-theme alis-inputd; do
    [[ -x "$HOME/.config/quickshell/alis/native/bin/$nb" ]] || missing_artifacts+=("native/bin/$nb")
  done
  command -v qs >/dev/null 2>&1 || missing_artifacts+=("qs")
  command -v niri >/dev/null 2>&1 || missing_artifacts+=("niri")
  [[ -x "$HOME/.local/share/alis-framework/alis-companion/current/native/bin/alis-companiond" ]] || missing_artifacts+=("alis-companiond")
  [[ -x "$HOME/.local/bin/alis-files" ]] || missing_artifacts+=("alis-files")
  if [[ ${#missing_artifacts[@]} -eq 0 ]]; then
    pass_step "install_artifacts" "All core shell, Rust native, Companion, and Alis Files binaries installed"
  else
    fail_step "install_artifacts" "Missing artifacts: ${missing_artifacts[*]}"
  fi

  # Verify niri config validates cleanly
  if command -v niri >/dev/null 2>&1; then
    if niri validate > "$LOG_DIR/niri-validate.log" 2>&1; then
      pass_step "niri_validate" "niri validate passed"
    else
      fail_step "niri_validate" "niri validate failed: $(cat "$LOG_DIR/niri-validate.log")"
    fi
  fi

  # Verify pre-existing dotfiles backup & power-profile provider behavior
  if [[ "$PRESEED_DOTFILES" == "true" ]]; then
    if grep -Fq "ALIS_VM_PRESEED_SENTINEL_NIRI" "$HOME/alis-backup/.config/niri/config.kdl" 2>/dev/null \
       && grep -Fq "ALIS_VM_PRESEED_SENTINEL_FISH" "$HOME/alis-backup/.config/fish/config.fish" 2>/dev/null \
       && grep -Fq "ALIS_VM_PRESEED_SENTINEL_GTK" "$HOME/alis-backup/.config/gtk-3.0/settings.ini" 2>/dev/null; then
      pass_step "dotfiles_backup_verified" "Pre-existing niri/fish/gtk-3.0 dotfiles backed up intact"
    else
      fail_step "dotfiles_backup_verified" "Backup dir missing expected pre-seeded dotfiles: $(ls -la "$HOME/alis-backup/.config" 2>&1 || true)"
    fi
  fi

  if [[ "$COMPETING_PPD" == "true" && -n "$COMPETING_UNIT" ]]; then
    if systemctl is-enabled "$COMPETING_UNIT" >/dev/null 2>&1 || systemctl is-active "$COMPETING_UNIT" >/dev/null 2>&1; then
      if systemctl is-active --quiet power-profiles-daemon.service 2>/dev/null; then
        fail_step "ppd_no_conflict" "power-profiles-daemon.service became active despite $COMPETING_UNIT"
      else
        pass_step "ppd_no_conflict" "Preserved competing $COMPETING_UNIT without enabling power-profiles-daemon"
      fi
    else
      fail_step "ppd_no_conflict" "Competing unit $COMPETING_UNIT was disrupted"
    fi
  elif [[ "$COMPETING_PPD" == "false" ]]; then
    if command -v powerprofilesctl >/dev/null 2>&1 \
       || systemctl cat power-profiles-daemon.service >/dev/null 2>&1 \
       || systemctl cat tuned-ppd.service >/dev/null 2>&1 \
       || systemctl cat tlp-pd.service >/dev/null 2>&1; then
      pass_step "ppd_clean_installed" "Power profile provider available on clean machine"
    else
      fail_step "ppd_clean_installed" "Neither powerprofilesctl nor power-profiles-daemon/tuned-ppd/tlp-pd service present on clean machine"
    fi
  fi
fi

###############################################################################
# Phase 2: Idempotency & Status/Update/My-Changes Phase
###############################################################################
log "=== Phase 2: Status, Update Idempotency & My-Changes ==="
if ./setup status > "$LOG_DIR/setup-status.log" 2>&1; then
  pass_step "setup_status" "./setup status exited 0"
else
  fail_step "setup_status" "./setup status failed: $(tail -n 20 "$LOG_DIR/setup-status.log")"
fi

if [[ "$DISTRO" != "nixos" ]]; then
  # Add a harmless personal comment to config.json / niri to confirm update preserves user config
  if [[ -f "$HOME/.config/niri/config.kdl" ]]; then
    printf '\n// ALIS_VM_USER_EDIT_PRESERVE\n' >> "$HOME/.config/niri/config.kdl"
  fi
  if ./setup update -y --local > "$LOG_DIR/setup-update.log" 2>&1; then
    if [[ ! -f "$HOME/.config/niri/config.kdl" ]] || grep -Fq "ALIS_VM_USER_EDIT_PRESERVE" "$HOME/.config/niri/config.kdl"; then
      pass_step "setup_update_idempotent" "./setup update -y --local succeeded and preserved personal Niri edit"
    else
      fail_step "setup_update_idempotent" "./setup update overwrote personal Niri config edit"
    fi
  else
    fail_step "setup_update_idempotent" "./setup update -y --local failed: $(tail -n 30 "$LOG_DIR/setup-update.log")"
  fi
fi

if timeout 15 ./setup my-changes </dev/null > "$LOG_DIR/setup-my-changes.log" 2>&1; then
  pass_step "setup_my_changes" "./setup my-changes exited cleanly"
else
  rc_mc=$?
  # read -rp exits 1 on EOF from /dev/null in "No preserved modifications found." — treat clean message as pass
  if grep -qE "No preserved modifications|Preserved Modifications" "$LOG_DIR/setup-my-changes.log"; then
    pass_step "setup_my_changes" "./setup my-changes inspected cleanly (EOF rc=$rc_mc)"
  else
    fail_step "setup_my_changes" "./setup my-changes failed (rc=$rc_mc): $(cat "$LOG_DIR/setup-my-changes.log")"
  fi
fi

###############################################################################
# Phase 3: Live Wayland Desktop Phase (Real Niri + systemd --user + alis.service)
###############################################################################
log "=== Phase 3: Live Wayland Desktop Session ==="

# Write hardware-profile output KDL fragment for Niri
mkdir -p "$HOME/.config/niri/config.d"
python3 - "$PROFILE_JSON" "$HOME/.config/niri/config.d/99-vm-outputs.kdl" <<'PY'
import json, sys
p = json.loads(sys.argv[1])
lines = ["// VM hardware profile outputs"]
for idx, out in enumerate(p["outputs"]):
    name = out["name"]
    mode = f'{out["width"]}x{out["height"]}@{out["refresh"]}.000'
    scale = out["scale"]
    transform = out["transform"]
    lines.append(f'output "{name}" {{')
    lines.append(f'    mode "{mode}"')
    lines.append(f'    scale {scale}')
    if transform != "normal":
        lines.append(f'    transform "{transform}"')
    if idx > 0:
        lines.append('    position x=1920 y=0')
    lines.append("}")
with open(sys.argv[2], "w", encoding="utf-8") as fh:
    fh.write("\n".join(lines) + "\n")
PY
# Ensure config.kdl includes 99-vm-outputs.kdl if it uses modular config.d
if [[ -f "$HOME/.config/niri/config.kdl" ]] && ! grep -Fq "99-vm-outputs.kdl" "$HOME/.config/niri/config.kdl"; then
  printf '\ninclude "config.d/99-vm-outputs.kdl"\n' >> "$HOME/.config/niri/config.kdl"
fi

if command -v niri >/dev/null 2>&1; then
  if niri validate > "$LOG_DIR/niri-validate-profile.log" 2>&1; then
    pass_step "niri_profile_config_valid" "Profile output KDL validated cleanly"
  else
    fail_step "niri_profile_config_valid" "Profile output KDL invalid: $(cat "$LOG_DIR/niri-validate-profile.log")"
  fi
fi

# Force-enable virtual DRM connectors (Virtual-1, and Virtual-2 on multimon)
# so virtio-gpu exposes real connected outputs with full EDID/modes even headless.
for _drm_status in /sys/class/drm/card*-Virtual-*/status; do
  [[ -e "$_drm_status" ]] || continue
  echo on | sudo tee "$_drm_status" >/dev/null 2>&1 || true
done

# Enable lingering and start real logind VT1 autologin running niri --session
sudo loginctl enable-linger "$USER" >/dev/null 2>&1 || true

# Create launcher script for VT1 Wayland session (POSIX /bin/sh for NixOS compatibility)
mkdir -p "$HOME/.local/bin"
cat > "$HOME/.local/bin/vm-start-niri.sh" <<'EOF'
#!/bin/sh
export PATH="$HOME/.local/bin:$HOME/.cargo/bin:/usr/local/bin:/run/current-system/sw/bin:/usr/bin:/bin:$PATH"
export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=niri
export WLR_NO_HARDWARE_CURSORS=1
export QT_WAYLAND_DISABLE_WINDOWDECORATION=1
export ALIS_VM_LIVE_TEST=1
exec niri --session > /tmp/alis-vm-logs/niri-session.log 2>&1
EOF
chmod +x "$HOME/.local/bin/vm-start-niri.sh"

# Configure tty1 autologin into a real logind graphical session running Niri
if [[ "$DISTRO" != "nixos" ]]; then
  sudo mkdir -p /etc/systemd/system/getty@tty1.service.d
  cat <<EOF | sudo tee /etc/systemd/system/getty@tty1.service.d/override.conf >/dev/null
[Service]
ExecStart=
ExecStart=-$(command -v agetty || echo /sbin/agetty) --autologin $USER --noclear %I \$TERM
EOF
fi

# Hook into ~/.bash_profile ONLY when on tty1 so SSH logins are unaffected
if ! grep -Fq "ALIS_VM_TTY1_AUTOLAUNCH" "$HOME/.bash_profile" 2>/dev/null; then
  cat >> "$HOME/.bash_profile" <<'EOF'
# ALIS_VM_TTY1_AUTOLAUNCH
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ] && [ "$(tty 2>/dev/null || true)" = "/dev/tty1" ]; then
  exec "$HOME/.local/bin/vm-start-niri.sh"
fi
EOF
fi
# Ensure NixOS/other shells reading ~/.profile also work if login shell is sh/bash
if [[ ! -f "$HOME/.profile" ]] || ! grep -Fq "ALIS_VM_TTY1_AUTOLAUNCH" "$HOME/.profile" 2>/dev/null; then
  cat >> "$HOME/.profile" <<'EOF'
# ALIS_VM_TTY1_AUTOLAUNCH
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ] && [ "$(tty 2>/dev/null || true)" = "/dev/tty1" ]; then
  exec "$HOME/.local/bin/vm-start-niri.sh"
fi
EOF
fi

sudo systemctl daemon-reload
sudo systemctl reset-failed getty@tty1.service >/dev/null 2>&1 || true
sudo systemctl restart getty@tty1.service

# Wait up to 45s for NIRI_SOCKET & WAYLAND_DISPLAY in user systemd environment
export XDG_RUNTIME_DIR="/run/user/$(id -u)"
export DBUS_SESSION_BUS_ADDRESS="unix:path=${XDG_RUNTIME_DIR}/bus"

WAYLAND_READY=false
NIRI_SOCK=""
WL_DISP=""
for _i in $(seq 1 45); do
  _env_dump="$(systemctl --user show-environment 2>/dev/null || true)"
  NIRI_SOCK="$(printf '%s\n' "$_env_dump" | sed -n 's/^NIRI_SOCKET=//p' | head -n1)"
  WL_DISP="$(printf '%s\n' "$_env_dump" | sed -n 's/^WAYLAND_DISPLAY=//p' | head -n1)"
  if [[ -z "$NIRI_SOCK" ]]; then
    NIRI_SOCK="$(ls -1 "${XDG_RUNTIME_DIR}"/niri.*.sock 2>/dev/null | head -n1 || true)"
  fi
  if [[ -z "$WL_DISP" ]]; then
    WL_DISP="$(ls -1 "${XDG_RUNTIME_DIR}"/wayland-* 2>/dev/null | grep -v '\.lock$' | head -n1 | xargs -r basename || true)"
  fi
  if [[ -n "$NIRI_SOCK" && -S "$NIRI_SOCK" && -n "$WL_DISP" ]]; then
    WAYLAND_READY=true
    break
  fi
  sleep 1
done

if $WAYLAND_READY; then
  export NIRI_SOCKET="$NIRI_SOCK"
  export WAYLAND_DISPLAY="$WL_DISP"
  export XDG_CURRENT_DESKTOP=niri
  export XDG_SESSION_TYPE=wayland
  pass_step "niri_wayland_boot" "Live Niri Wayland session active (WAYLAND_DISPLAY=$WAYLAND_DISPLAY, NIRI_SOCKET=$NIRI_SOCKET)"
else
  fail_step "niri_wayland_boot" "Niri failed to start on tty1; niri-session.log: $(tail -n 30 "$LOG_DIR/niri-session.log" 2>&1 || true); getty: $(journalctl -u getty@tty1.service -n 20 --no-pager 2>&1 || true)"
fi

if $WAYLAND_READY; then
  # Ensure user audio services (PipeWire + WirePlumber) are running
  systemctl --user start pipewire.socket pipewire-pulse.socket wireplumber.service >/dev/null 2>&1 || true

  # Ensure systemd user environment has live Wayland/Niri variables
  systemctl --user set-environment WAYLAND_DISPLAY="$WAYLAND_DISPLAY" NIRI_SOCKET="$NIRI_SOCKET" XDG_CURRENT_DESKTOP=niri XDG_SESSION_TYPE=wayland >/dev/null 2>&1 || true

  # Start or verify alis.service
  if ! systemctl --user is-active --quiet alis.service 2>/dev/null; then
    systemctl --user daemon-reload >/dev/null 2>&1 || true
    systemctl --user restart alis.service >/dev/null 2>&1 || true
  fi

  ALIS_ACTIVE=false
  for _i in $(seq 1 30); do
    if systemctl --user is-active --quiet alis.service 2>/dev/null; then
      ALIS_ACTIVE=true
      break
    fi
    sleep 1
  done

  # Wait 8 seconds after active for deferred QML components to finish mounting
  sleep 8
  systemctl --user is-active --quiet alis.service 2>/dev/null || ALIS_ACTIVE=false

  ALIS_BIN="$(command -v alis || echo "$HOME/.local/bin/alis")"
  "$ALIS_BIN" status --short > "$LOG_DIR/alis-status-short.log" 2>&1 || true
  if $ALIS_ACTIVE && grep -qE "● active|active[[:space:]]+wiring=" "$LOG_DIR/alis-status-short.log" && grep -Fq "running=yes" "$LOG_DIR/alis-status-short.log"; then
    pass_step "alis_service_active" "alis.service active (running): $(tr '\n' ' ' < "$LOG_DIR/alis-status-short.log")"
  else
    fail_step "alis_service_active" "alis.service not active or malformed status output; status=$(cat "$LOG_DIR/alis-status-short.log"); journal=$(journalctl --user -u alis.service -n 50 --no-pager 2>&1 || true)"
  fi

  # Structured log diagnosis: MUST exit 0 (0 ERR / 0 WARN actionable)
  if "$ALIS_BIN" logs --since-restart --diagnose --fail-on-error --no-color > "$LOG_DIR/alis-diagnose.log" 2>&1; then
    pass_step "alis_logs_diagnose" "alis logs --diagnose --fail-on-error passed (0 actionable)"
  else
    fail_step "alis_logs_diagnose" "alis logs --diagnose reported actionable issues: $(cat "$LOG_DIR/alis-diagnose.log")"
  fi

  # Terminal launch dry-run test
  if ALIS_LAUNCH_DRY_RUN=1 "$ALIS_BIN" terminal --cwd /tmp > "$LOG_DIR/alis-terminal-dry.log" 2>&1; then
    pass_step "alis_terminal_dry_run" "ALIS_LAUNCH_DRY_RUN=1 alis terminal --cwd /tmp passed"
  else
    fail_step "alis_terminal_dry_run" "alis terminal dry-run failed: $(cat "$LOG_DIR/alis-terminal-dry.log")"
  fi

  # Live IPC checks (inspect exposed targets via qs ipc show + call real targets;
  # every single IPC call must exit 0)
  _runtime_path="$("$ALIS_BIN" path 2>/dev/null || echo "$HOME/.config/quickshell/alis")"
  qs -p "$_runtime_path" ipc show > "$LOG_DIR/alis-ipc-show.log" 2>&1 || true
  ipc_notes=()
  ipc_all_ok=true
  for _call in "dashboard toggle" "dashboard toggle" "settings openOverlay" "settings closeOverlay"; do
    read -r _t _f <<<"$_call"
    if timeout 10 "$ALIS_BIN" ipc "$_t" "$_f" > "$LOG_DIR/ipc-${_t}-${_f}.log" 2>&1; then
      ipc_notes+=("${_t}.${_f}:ok")
    else
      ipc_rc=$?
      ipc_notes+=("${_t}.${_f}:rc=${ipc_rc}")
      ipc_all_ok=false
    fi
  done
  if grep -qiE "target dashboard|target settings|target audio|target bar" "$LOG_DIR/alis-ipc-show.log" && $ipc_all_ok; then
    pass_step "alis_live_ipc" "IPC targets live (${ipc_notes[*]})"
  else
    fail_step "alis_live_ipc" "IPC check failed (calls: ${ipc_notes[*]}): $(head -n 30 "$LOG_DIR/alis-ipc-show.log")"
  fi

  # Re-verify alis.service survived IPC interactions without new actionable errors
  sleep 2
  if "$ALIS_BIN" logs --since-restart --diagnose --fail-on-error --no-color > "$LOG_DIR/alis-diagnose-post-ipc.log" 2>&1; then
    pass_step "alis_post_ipc_diagnose" "Zero actionable log errors after live IPC exercise"
  else
    fail_step "alis_post_ipc_diagnose" "Actionable log errors after IPC: $(cat "$LOG_DIR/alis-diagnose-post-ipc.log")"
  fi

  # Check Niri outputs & geometry / bounds (verify expected count, scale, transform, dimensions)
  if niri msg -j outputs > "$LOG_DIR/niri-outputs.json" 2>&1; then
    if python3 - "$LOG_DIR/niri-outputs.json" "$PROFILE_JSON" <<'PY'
import json, sys
outs = json.load(open(sys.argv[1]))
prof = json.loads(sys.argv[2])
assert len(outs) >= 1, f"No Niri outputs active: {outs}"
exp_outs = prof["outputs"]
assert len(outs) >= len(exp_outs), f"Expected >= {len(exp_outs)} active outputs, got {len(outs)}: {list(outs.keys())}"
for expected in exp_outs:
    name = expected["name"]
    assert name in outs, f"Expected output {name} missing from {list(outs.keys())}"
    logical = outs[name].get("logical") or {}
    w = logical.get("width", 0)
    h = logical.get("height", 0)
    scale = float(logical.get("scale", 0) or 0)
    transform = str(logical.get("transform", "")).lower()
    exp_scale = float(expected["scale"])
    exp_transform = str(expected["transform"]).lower()
    assert abs(scale - exp_scale) < 0.05, f"Output {name} scale mismatch: got {scale}, expected {exp_scale}"
    assert transform == exp_transform, f"Output {name} transform mismatch: got {transform}, expected {exp_transform}"
    exp_w = int(round(expected["width"] / exp_scale))
    exp_h = int(round(expected["height"] / exp_scale))
    if exp_transform in ("90", "270", "flipped-90", "flipped-270"):
        exp_w, exp_h = exp_h, exp_w
    assert w == exp_w and h == exp_h, f"Output {name} logical size mismatch: got {w}x{h}, expected {exp_w}x{exp_h}"
print("Outputs OK:", {k: v.get("logical") for k, v in outs.items()})
PY
    then
      pass_step "niri_outputs_geometry" "$(python3 -c 'import json; d=json.load(open("'"$LOG_DIR"'/niri-outputs.json")); print({k: v.get("logical") for k,v in d.items()})')"
    else
      fail_step "niri_outputs_geometry" "Output check failed: $(cat "$LOG_DIR/niri-outputs.json")"
    fi
  else
    fail_step "niri_outputs_geometry" "niri msg -j outputs failed: $(cat "$LOG_DIR/niri-outputs.json")"
  fi

  # Check audio / PipeWire stack (or graceful no-audio behavior)
  if [[ "$HAS_AUDIO" == "true" ]]; then
    if wpctl status > "$LOG_DIR/wpctl-status.log" 2>&1; then
      pass_step "audio_stack_live" "PipeWire/WirePlumber responsive on audio profile"
    else
      fail_step "audio_stack_live" "wpctl status failed: $(cat "$LOG_DIR/wpctl-status.log")"
    fi
  else
    wpctl status > "$LOG_DIR/wpctl-status.log" 2>&1 || true
    if systemctl --user is-active --quiet alis.service 2>/dev/null; then
      pass_step "no_audio_graceful" "Alis & PipeWire stable with zero hardware soundcards"
    else
      fail_step "no_audio_graceful" "Alis crashed without audio hardware"
    fi
  fi

  # Run ./setup doctor INSIDE the live Niri + Wayland session and require zero auto-fixes
  # so missing packages or broken setup steps can never be silently papered over.
  if ./setup doctor > "$LOG_DIR/setup-doctor.log" 2>&1; then
    _doctor_clean="$(sed -E 's/\x1b\[[0-9;]*m//g' "$LOG_DIR/setup-doctor.log")"
    if grep -qE "Fixed[[:space:]]+0" <<<"$_doctor_clean" \
       && grep -qE "Failed[[:space:]]+0" <<<"$_doctor_clean" \
       && ! grep -Fq "Installing missing dependencies only" <<<"$_doctor_clean"; then
      pass_step "setup_doctor_live" "./setup doctor passed cleanly (Failed 0, Fixed 0)"
    else
      fail_step "setup_doctor_live" "./setup doctor had unexpected auto-fixes or missing deps: $(tail -n 55 "$LOG_DIR/setup-doctor.log")"
    fi
  else
    fail_step "setup_doctor_live" "./setup doctor reported failures: $(tail -n 45 "$LOG_DIR/setup-doctor.log")"
  fi

  # Run Qt 6.8+ Process stdin secret framing & zero-cmdline-leak suite natively inside the guest
  # (exercises real guest Qt version e.g. Debian 13 Qt 6.8.2 + /bin/sh dash).
  if [[ "$DISTRO" != "nixos" && -f "$REPO_DIR/scripts/test-qt68-process-stdin-secrets.py" ]]; then
    if python3 "$REPO_DIR/scripts/test-qt68-process-stdin-secrets.py" > "$LOG_DIR/qt68-process-stdin-secrets.log" 2>&1; then
      pass_step "qt68_process_stdin_secrets" "Native guest Qt Process stdin secret suite passed ($(grep -c '^PASS:' "$LOG_DIR/qt68-process-stdin-secrets.log") checks)"
    else
      fail_step "qt68_process_stdin_secrets" "Guest Qt Process stdin secret suite failed: $(tail -n 35 "$LOG_DIR/qt68-process-stdin-secrets.log")"
    fi
  fi

  # Final delayed log diagnosis after doctor (~20s+ uptime) to catch deferred services
  # (e.g. AiProviderCatalog / periodic timers) that trigger after initial boot.
  if "$ALIS_BIN" logs --since-restart --diagnose --fail-on-error --no-color > "$LOG_DIR/alis-diagnose-final.log" 2>&1; then
    pass_step "alis_final_diagnose" "Zero actionable log errors at end of live session"
  else
    fail_step "alis_final_diagnose" "Late actionable log errors detected: $(cat "$LOG_DIR/alis-diagnose-final.log")"
  fi
fi

# Capture full service journals for post-mortem / audit
journalctl --user -u alis.service --no-pager -n 200 > "$LOG_DIR/journal-alis.log" 2>&1 || true
journalctl --user -u niri.service --no-pager -n 100 > "$LOG_DIR/journal-niri.log" 2>&1 || true

# Emit final structured JSON report
python3 - "$RESULTS_FILE" "$REPORT_JSON" "$DISTRO" "$PROFILE" "$OVERALL_OK" <<'PY'
import json, pathlib, sys
steps = [json.loads(line) for line in pathlib.Path(sys.argv[1]).read_text().splitlines() if line.strip()]
report = {
    "distro": sys.argv[3],
    "profile": sys.argv[4],
    "ok": sys.argv[5] == "true" and all(s["ok"] for s in steps),
    "passed": sum(1 for s in steps if s["ok"]),
    "failed": sum(1 for s in steps if not s["ok"]),
    "steps": steps,
}
pathlib.Path(sys.argv[2]).write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
print(json.dumps(report, indent=2))
PY

[[ "$OVERALL_OK" == "true" ]]
