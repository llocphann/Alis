#!/usr/bin/env bash
set -euo pipefail

# Layer 3A: Fast Hardware & Distro Mock Profile Matrix for Alis setup
# Runs in an isolated sandbox using ALIS_OS_RELEASE_ROOT, ALIS_SYSFS_ROOT,
# fake HOME/XDG dirs, and controlled PATH shims. Zero host mutations.

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

TMP_ROOT="$(mktemp -d)"
trap 'rm -rf -- "$TMP_ROOT"' EXIT

# Build one shared sanitized system bin directory (symlinking standard utilities
# while excluding host distro/hardware tools so mock profiles are 100% isolated).
SANDBOX_SYSBIN="$TMP_ROOT/_sysbin"
mkdir -p "$SANDBOX_SYSBIN"
python3 - "$SANDBOX_SYSBIN" <<'PY'
import os, pathlib, sys
dst = pathlib.Path(sys.argv[1])
exclude = {
    "pacman", "yay", "paru", "dnf", "rpm", "rpm-ostree",
    "apt", "apt-get", "dpkg", "dpkg-query", "zypper",
    "systemctl", "wpctl", "thinkfan", "bluetoothctl", "sddm",
    "niri", "qs", "quickshell", "easyeffects",
}
for src_dir in ("/usr/bin", "/bin"):
    p = pathlib.Path(src_dir)
    if not p.is_dir():
        continue
    for item in p.iterdir():
        if item.name in exclude:
            continue
        target = dst / item.name
        if not target.exists() and not target.is_symlink():
            try:
                target.symlink_to(item)
            except OSError:
                pass
PY

PASS_COUNT=0
FAIL_COUNT=0

pass() {
  PASS_COUNT=$((PASS_COUNT + 1))
  printf 'ok %d - %s\n' "$PASS_COUNT" "$1"
}

fail() {
  FAIL_COUNT=$((FAIL_COUNT + 1))
  printf 'not ok - %s\n' "$1" >&2
  exit 1
}

# Create an isolated profile workspace with controlled OS root, sysfs, HOME, and PATH shims.
make_profile_env() {
  local name="$1"
  local dir="$TMP_ROOT/$name"
  mkdir -p \
    "$dir/os/etc/apt/sources.list.d" \
    "$dir/os/run/systemd/system" \
    "$dir/sys/class/power_supply" \
    "$dir/sys/class/backlight" \
    "$dir/sys/class/hwmon" \
    "$dir/home/.config" \
    "$dir/home/.local/bin" \
    "$dir/home/.local/share" \
    "$dir/home/.local/state" \
    "$dir/home/.cache" \
    "$dir/bin"

  # Profile shim directory overrides the sanitized system bin directory.
  printf '%s' "$dir"
}

write_shim() {
  local dir="$1"
  local name="$2"
  cat > "$dir/bin/$name"
  chmod +x "$dir/bin/$name"
}

run_dry_run_json() {
  local dir="$1"
  shift
  local out_file="$dir/out.json"
  local err_file="$dir/err.log"
  local rc=0

  env -u WAYLAND_DISPLAY -u DISPLAY -u NIRI_SOCKET -u HYPRLAND_INSTANCE_SIGNATURE \
    HOME="$dir/home" \
    XDG_CONFIG_HOME="$dir/home/.config" \
    XDG_DATA_HOME="$dir/home/.local/share" \
    XDG_STATE_HOME="$dir/home/.local/state" \
    XDG_CACHE_HOME="$dir/home/.cache" \
    XDG_BIN_HOME="$dir/home/.local/bin" \
    BACKUP_DIR="$dir/home/alis-backup" \
    ALIS_OS_RELEASE_ROOT="$dir/os" \
    ALIS_SYSFS_ROOT="$dir/sys" \
    PATH="$dir/bin:$SANDBOX_SYSBIN" \
    bash "$repo_root/setup" "$@" >"$out_file" 2>"$err_file" || rc=$?

  printf '%d' "$rc"
}

assert_json() {
  local json_file="$1"
  local expr="$2"
  local msg="$3"
  local err_file="${json_file%out.json}err.log"
  python3 - "$json_file" "$err_file" "$expr" "$msg" <<'PY'
import json, pathlib, sys
raw = pathlib.Path(sys.argv[1]).read_text(encoding="utf-8", errors="replace")
err = pathlib.Path(sys.argv[2]).read_text(encoding="utf-8", errors="replace") if pathlib.Path(sys.argv[2]).exists() else ""
try:
    data = json.loads(raw)
except Exception as exc:
    raise SystemExit(f"Invalid JSON ({sys.argv[4]}): {exc}\n--- STDOUT ---\n{raw}\n--- STDERR ---\n{err}")
expr = sys.argv[3]
msg = sys.argv[4]
if not eval(expr, {"__builtins__": {"any": any, "all": all, "len": len, "set": set, "str": str}}, {"d": data}):
    raise SystemExit(f"Assertion failed ({msg}): {expr}\nPayload:\n{json.dumps(data, indent=2)}")
PY
}

###############################################################################
# 1. arch-clean-desktop
###############################################################################
d="$(make_profile_env arch-clean-desktop)"
: > "$d/os/etc/arch-release"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="Arch Linux"
ID=arch
PRETTY_NAME="Arch Linux"
EOF
mkdir -p "$d/sys/class/hwmon/hwmon0" "$d/sys/class/hwmon/hwmon1"
write_shim "$d" pacman <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
write_shim "$d" systemctl <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  cat) [[ "${2:-}" == "power-profiles-daemon.service" ]] && exit 0 || exit 1 ;;
  is-enabled) echo "disabled"; exit 1 ;;
  is-active) exit 1 ;;
  *) exit 1 ;;
esac
EOF
write_shim "$d" wpctl <<'EOF'
#!/usr/bin/env bash
cat <<'OUT'
Audio
 ├─ Sinks:
 │  *   42. Built-in Audio Analog Stereo [vol: 0.70]
OUT
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "arch-clean-desktop expected rc=0, got $rc"
assert_json "$d/out.json" 'd["distro"]["group"] == "arch" and d["distro"]["packageManager"] == "pacman"' "arch-clean distro"
assert_json "$d/out.json" 'd["deps"]["router"] == "sdata/dist-arch/install-deps.sh"' "arch-clean router"
assert_json "$d/out.json" 'd["powerProfile"]["installPowerProfilesDaemon"] is True and d["powerProfile"]["enablePowerProfilesDaemonService"] is True' "arch-clean ppd"
assert_json "$d/out.json" '"power-profiles-daemon.service" in d["setups"]["plannedUnits"] and "alis.service" in d["setups"]["plannedUnits"]' "arch-clean units"
assert_json "$d/out.json" 'd["hardware"]["batteries"] == [] and d["hardware"]["hwmonCount"] == 2 and d["hardware"]["audioSinkAvailable"] is True' "arch-clean hw"
[[ ! -e "$d/home/.config/quickshell/alis" && ! -e "$d/home/alis-backup" ]] || fail "arch-clean-desktop dry-run mutated filesystem"
pass "arch-clean-desktop: pacman, ppd planned, zero mutations"

###############################################################################
# 2. arch-laptop-tlp-pd
###############################################################################
d="$(make_profile_env arch-laptop-tlp-pd)"
: > "$d/os/etc/arch-release"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="Arch Linux"
ID=arch
PRETTY_NAME="Arch Linux"
EOF
mkdir -p "$d/sys/class/power_supply/BAT0" "$d/sys/class/backlight/amdgpu_bl0" "$d/sys/class/hwmon/hwmon0"
write_shim "$d" thinkfan <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
write_shim "$d" pacman <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -T) [[ "${2:-}" == "power-profiles-daemon" ]] && exit 0 || exit 1 ;;
  -Q) [[ "${2:-}" == "tlp-pd" ]] && exit 0 || exit 1 ;;
  *) exit 1 ;;
esac
EOF
write_shim "$d" systemctl <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  is-active|is-enabled) [[ "${*: -1}" == "tlp-pd.service" ]] && exit 0 || exit 1 ;;
  list-unit-files) [[ "${2:-}" == "thinkfan.service" ]] && exit 0 || exit 1 ;;
  *) exit 1 ;;
esac
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "arch-laptop-tlp-pd expected rc=0, got $rc"
assert_json "$d/out.json" 'd["powerProfile"]["installPowerProfilesDaemon"] is False and d["powerProfile"]["enablePowerProfilesDaemonService"] is False' "arch-tlp-pd skips ppd"
assert_json "$d/out.json" 'd["powerProfile"]["competingProvider"] == "tlp-pd"' "arch-tlp-pd competing provider"
assert_json "$d/out.json" 'd["hardware"]["batteries"] == ["BAT0"] and d["hardware"]["backlights"] == ["amdgpu_bl0"] and d["hardware"]["thinkfanDetected"] is True' "arch-tlp-pd hw"
assert_json "$d/out.json" '"power-profiles-daemon.service" not in d["setups"]["plannedUnits"]' "arch-tlp-pd no ppd unit"
pass "arch-laptop-tlp-pd: BAT0 + thinkfan + tlp-pd preserved without ppd overwrite"

###############################################################################
# 3. fedora-workstation (tuned-ppd)
###############################################################################
d="$(make_profile_env fedora-workstation)"
echo "Fedora release 44 (Adams)" > "$d/os/etc/fedora-release"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="Fedora Linux"
VERSION_ID=44
ID=fedora
PRETTY_NAME="Fedora Linux 44 (Workstation Edition)"
EOF
mkdir -p "$d/sys/class/power_supply/BAT0" "$d/sys/class/backlight/intel_backlight"
write_shim "$d" rpm <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "-q" && "${2:-}" == "--whatprovides" && "${3:-}" == "power-profiles-daemon" ]]; then
  echo "tuned-ppd-2.25.0-1.fc44.noarch"
  exit 0
fi
if [[ "${1:-}" == "-q" && "${2:-}" == "tuned-ppd" ]]; then
  exit 0
fi
exit 1
EOF
write_shim "$d" systemctl <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  is-active|is-enabled) [[ "${*: -1}" == "tuned-ppd.service" ]] && exit 0 || exit 1 ;;
  *) exit 1 ;;
esac
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "fedora-workstation expected rc=0, got $rc"
assert_json "$d/out.json" 'd["distro"]["group"] == "fedora" and d["distro"]["packageManager"] == "dnf" and d["distro"]["immutable"] is False' "fedora distro"
assert_json "$d/out.json" 'd["deps"]["router"] == "sdata/dist-fedora/install-deps.sh"' "fedora router"
assert_json "$d/out.json" '"copr:errornointernet/quickshell" in d["deps"]["repos"] and "copr:yalter/niri" in d["deps"]["repos"]' "fedora copr"
assert_json "$d/out.json" 'd["powerProfile"]["installPowerProfilesDaemon"] is False and d["powerProfile"]["enablePowerProfilesDaemonService"] is False' "fedora tuned-ppd"
pass "fedora-workstation: COPR repos planned, tuned-ppd preserved"

###############################################################################
# 4. fedora-silverblue (immutable)
###############################################################################
d="$(make_profile_env fedora-silverblue)"
echo "Fedora release 44 (Adams)" > "$d/os/etc/fedora-release"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="Fedora Linux"
VERSION_ID=44
ID=fedora
VARIANT_ID=silverblue
PRETTY_NAME="Fedora Linux 44 (Silverblue)"
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "fedora-silverblue expected rc=0, got $rc"
assert_json "$d/out.json" 'd["distro"]["immutable"] is True and d["distro"]["packageManager"] == "rpm-ostree"' "silverblue immutable"
assert_json "$d/out.json" 'd["deps"]["router"] == "sdata/dist-generic/install-deps.sh" and d["deps"]["action"] == "immutable-guidance"' "silverblue guidance"
pass "fedora-silverblue: immutable rpm-ostree routed to atomic/toolbox guidance"

###############################################################################
# 5. ubuntu-2604-clean (commented universe must still trigger universe activation)
###############################################################################
d="$(make_profile_env ubuntu-2604-clean)"
echo "forky/sid" > "$d/os/etc/debian_version"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="Ubuntu"
VERSION_ID="26.04"
ID=ubuntu
ID_LIKE=debian
PRETTY_NAME="Ubuntu 26.04 LTS"
EOF
cat > "$d/os/etc/apt/sources.list" <<'EOF'
deb http://archive.ubuntu.com/ubuntu resolute main restricted
# deb http://archive.ubuntu.com/ubuntu resolute universe
EOF
write_shim "$d" dpkg-query <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
write_shim "$d" systemctl <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "ubuntu-2604-clean expected rc=0, got $rc"
assert_json "$d/out.json" 'd["distro"]["group"] == "ubuntu" and d["distro"]["packageManager"] == "apt"' "ubuntu distro"
assert_json "$d/out.json" 'd["deps"]["router"] == "sdata/dist-debian/install-deps.sh"' "ubuntu router"
assert_json "$d/out.json" 'd["deps"]["ubuntuUniverse"] == "needs-enable" and "apt-component:universe" in d["deps"]["repos"]' "ubuntu universe ignores comment"
assert_json "$d/out.json" 'd["powerProfile"]["installPowerProfilesDaemon"] is True' "ubuntu ppd"
assert_json "$d/out.json" 'd["warnings"] == [] and d["errors"] == []' "ubuntu 26.04 clean warnings"
pass "ubuntu-2604-clean: apt + commented-universe detection + power-profiles-daemon"

###############################################################################
# 5b. ubuntu-2404-qt64-warn
###############################################################################
d="$(make_profile_env ubuntu-2404-qt64-warn)"
echo "trixie/sid" > "$d/os/etc/debian_version"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="Ubuntu"
VERSION_ID="24.04"
ID=ubuntu
ID_LIKE=debian
PRETTY_NAME="Ubuntu 24.04.2 LTS"
EOF
cat > "$d/os/etc/apt/sources.list" <<'EOF'
deb http://archive.ubuntu.com/ubuntu noble main restricted universe
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "ubuntu-2404-qt64-warn expected rc=0, got $rc"
assert_json "$d/out.json" 'any("Qt 6.4" in w for w in d["warnings"])' "ubuntu 24.04 Qt 6.4 warning"
assert_json "$d/out.json" 'd["deps"]["ubuntuUniverse"] == "enabled"' "ubuntu 24.04 universe enabled"
pass "ubuntu-2404-qt64-warn: emits Qt 6.4 warning cleanly"

###############################################################################
# 6. ubuntu-2204-warn
###############################################################################
d="$(make_profile_env ubuntu-2204-warn)"
echo "bookworm/sid" > "$d/os/etc/debian_version"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="Ubuntu"
VERSION_ID="22.04"
ID=ubuntu
ID_LIKE=debian
PRETTY_NAME="Ubuntu 22.04.5 LTS"
EOF
cat > "$d/os/etc/apt/sources.list" <<'EOF'
deb http://archive.ubuntu.com/ubuntu jammy main universe
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "ubuntu-2204-warn expected rc=0, got $rc"
assert_json "$d/out.json" 'any("older Qt6" in w for w in d["warnings"])' "ubuntu 22.04 warning"
assert_json "$d/out.json" 'd["deps"]["ubuntuUniverse"] == "enabled"' "ubuntu universe already enabled"
pass "ubuntu-2204-warn: emits older Qt6 warning cleanly"

###############################################################################
# 7. debian-13-trixie (laptop + tlp)
###############################################################################
d="$(make_profile_env debian-13-trixie)"
echo "13.0" > "$d/os/etc/debian_version"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="Debian GNU/Linux"
VERSION_ID="13"
ID=debian
PRETTY_NAME="Debian GNU/Linux 13 (trixie)"
EOF
mkdir -p "$d/sys/class/power_supply/BAT0"
write_shim "$d" dpkg-query <<'EOF'
#!/usr/bin/env bash
if [[ "${*: -1}" == "tlp" ]]; then
  echo "install ok installed"
  exit 0
fi
exit 1
EOF
write_shim "$d" systemctl <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  is-enabled|is-active) [[ "${*: -1}" == "tlp.service" ]] && exit 0 || exit 1 ;;
  *) exit 1 ;;
esac
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "debian-13-trixie expected rc=0, got $rc"
assert_json "$d/out.json" 'd["distro"]["group"] == "debian" and d["deps"]["router"] == "sdata/dist-debian/install-deps.sh"' "debian 13 router"
assert_json "$d/out.json" 'd["powerProfile"]["installPowerProfilesDaemon"] is False and d["powerProfile"]["competingProvider"] == "tlp"' "debian 13 keeps tlp"
assert_json "$d/out.json" 'd["errors"] == [] and d["hardware"]["batteries"] == ["BAT0"]' "debian 13 clean"
pass "debian-13-trixie: laptop BAT0 + tlp preserved without overwrite"

###############################################################################
# 8. debian-11-reject
###############################################################################
d="$(make_profile_env debian-11-reject)"
echo "11.11" > "$d/os/etc/debian_version"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="Debian GNU/Linux"
VERSION_ID="11"
ID=debian
PRETTY_NAME="Debian GNU/Linux 11 (bullseye)"
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 1 ]] || fail "debian-11-reject expected rc=1, got $rc"
assert_json "$d/out.json" 'any("too old" in e and "Qt6" in e for e in d["errors"])' "debian 11 error"
pass "debian-11-reject: rejects Debian 11 early with clear Qt6 requirement error"

###############################################################################
# 9. opensuse-tumbleweed
###############################################################################
d="$(make_profile_env opensuse-tumbleweed)"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="openSUSE Tumbleweed"
ID="opensuse-tumbleweed"
ID_LIKE="opensuse suse"
VERSION_ID="20260401"
PRETTY_NAME="openSUSE Tumbleweed"
EOF
write_shim "$d" rpm <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
write_shim "$d" systemctl <<'EOF'
#!/usr/bin/env bash
exit 1
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "opensuse-tumbleweed expected rc=0, got $rc"
assert_json "$d/out.json" 'd["distro"]["group"] == "opensuse" and d["distro"]["specific"] == "tumbleweed" and d["distro"]["packageManager"] == "zypper"' "opensuse distro"
assert_json "$d/out.json" 'd["deps"]["router"] == "sdata/dist-opensuse/install-deps.sh" and d["deps"]["action"] == "install"' "opensuse router"
assert_json "$d/out.json" 'd["powerProfile"]["installPowerProfilesDaemon"] is True and d["powerProfile"]["enablePowerProfilesDaemonService"] is True' "opensuse ppd"
pass "opensuse-tumbleweed: routed to sdata/dist-opensuse/install-deps.sh (zypper)"

###############################################################################
# 10. opensuse-microos (immutable)
###############################################################################
d="$(make_profile_env opensuse-microos)"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="openSUSE MicroOS"
ID="opensuse-microos"
ID_LIKE="opensuse suse"
PRETTY_NAME="openSUSE MicroOS"
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "opensuse-microos expected rc=0, got $rc"
assert_json "$d/out.json" 'd["distro"]["immutable"] is True and d["distro"]["packageManager"] == "transactional-update"' "microos immutable"
assert_json "$d/out.json" 'd["deps"]["router"] == "sdata/dist-generic/install-deps.sh" and d["deps"]["action"] == "immutable-guidance"' "microos guidance"
pass "opensuse-microos: immutable transactional-update routed to guidance"

###############################################################################
# 11. nixos-declarative
###############################################################################
d="$(make_profile_env nixos-declarative)"
: > "$d/os/etc/NIXOS"
cat > "$d/os/etc/os-release" <<'EOF'
NAME=NixOS
ID=nixos
VERSION_ID="25.05"
PRETTY_NAME="NixOS 25.05 (Warbler)"
EOF
rc="$(run_dry_run_json "$d" install -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "nixos-declarative expected rc=0, got $rc"
assert_json "$d/out.json" 'd["distro"]["group"] == "nixos" and d["distro"]["packageManager"] == "nix"' "nixos distro"
assert_json "$d/out.json" 'd["deps"]["router"] == "declarative-skip" and d["deps"]["action"] == "skip-declarative"' "nixos declarative skip"
assert_json "$d/out.json" 'any("flake.nix" in w for w in d["warnings"])' "nixos flake hint"
pass "nixos-declarative: skips imperative deps and directs user to flake.nix"

###############################################################################
# 12. existing-dotfiles-backup (--firstrun + sandboxed real backup check)
###############################################################################
d="$(make_profile_env existing-dotfiles-backup)"
: > "$d/os/etc/arch-release"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="Arch Linux"
ID=arch
PRETTY_NAME="Arch Linux"
EOF
mkdir -p "$d/home/.config/niri" "$d/home/.config/fish" "$d/home/.config/gtk-3.0"
printf '%s\n' '// user custom niri config' > "$d/home/.config/niri/config.kdl"
printf '%s\n' '# user custom fish' > "$d/home/.config/fish/config.fish"
printf '%s\n' '[Settings]' > "$d/home/.config/gtk-3.0/settings.ini"

rc="$(run_dry_run_json "$d" install -y --firstrun --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "existing-dotfiles-backup expected rc=0, got $rc"
assert_json "$d/out.json" 'd["files"]["firstrun"] is True and d["files"]["backupWillRun"] is True' "backup planned"
assert_json "$d/out.json" '{"niri", "fish", "gtk-3.0"}.issubset(set(d["files"]["clashingConfigs"]))' "clashes detected"
# Verify dry-run did not touch backup dir or configs
[[ ! -d "$d/home/alis-backup" ]] || fail "dry-run must not create backup dir"

# Now exercise the real backup_clashing_targets helper in the sandbox
(
  export HOME="$d/home"
  export XDG_CONFIG_HOME="$d/home/.config"
  export XDG_DATA_HOME="$d/home/.local/share"
  export XDG_STATE_HOME="$d/home/.local/state"
  export XDG_CACHE_HOME="$d/home/.cache"
  export XDG_BIN_HOME="$d/home/.local/bin"
  export BACKUP_DIR="$d/home/alis-backup"
  ask=false
  quiet=true
  source ./sdata/lib/environment-variables.sh
  source ./sdata/lib/functions.sh
  backup_clashing_targets dots/.config "$XDG_CONFIG_HOME" "${BACKUP_DIR}/.config" >/dev/null
)
grep -Fq '// user custom niri config' "$d/home/alis-backup/.config/niri/config.kdl" || fail "niri backup missing"
grep -Fq '# user custom fish' "$d/home/alis-backup/.config/fish/config.fish" || fail "fish backup missing"
grep -Fq '[Settings]' "$d/home/alis-backup/.config/gtk-3.0/settings.ini" || fail "gtk-3.0 backup missing"
pass "existing-dotfiles-backup: firstrun clash detection and sandboxed backup preserve user configs"

###############################################################################
# 13. headless-no-audio-sandbox
###############################################################################
d="$(make_profile_env headless-no-audio-sandbox)"
echo "trixie/sid" > "$d/os/etc/debian_version"
cat > "$d/os/etc/os-release" <<'EOF'
NAME="Ubuntu"
VERSION_ID="24.04"
ID=ubuntu
ID_LIKE=debian
PRETTY_NAME="Ubuntu 24.04.2 LTS"
EOF
write_shim "$d" wpctl <<'EOF'
#!/usr/bin/env bash
cat <<'OUT'
Audio
 ├─ Devices:
 ├─ Sinks:
 ├─ Sources:
 │      41. Virtual Microphone
Video
 ├─ Devices:
 │      42. Integrated Camera
OUT
EOF
rc="$(run_dry_run_json "$d" install -y --skip-deps --skip-setups --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "headless-no-audio-sandbox expected rc=0, got $rc"
assert_json "$d/out.json" 'd["hardware"]["audioSinkAvailable"] is False' "no audio sink detected"
assert_json "$d/out.json" 'd["deps"]["skipped"] is True and d["setups"]["skipped"] is True and d["files"]["skipped"] is False' "skip flags respected"
# Verify EasyEffects autostart guard handles headless sandbox cleanly without audio devices
env -u WAYLAND_DISPLAY -u DISPLAY \
  HOME="$d/home" \
  XDG_CONFIG_HOME="$d/home/.config" \
  XDG_DATA_HOME="$d/home/.local/share" \
  XDG_STATE_HOME="$d/home/.local/state" \
  XDG_CACHE_HOME="$d/home/.cache" \
  bash "$repo_root/scripts/audio/easyeffects-autostart-guard.sh" prepare >/dev/null
pass "headless-no-audio-sandbox: --skip-deps --skip-setups and audio guard handle no-sink host cleanly"

###############################################################################
# 14. update --dry-run-json zero-mutation check
###############################################################################
d="$(make_profile_env update-dry-run)"
rc="$(run_dry_run_json "$d" update -y --dry-run-json)"
[[ "$rc" -eq 0 ]] || fail "update-dry-run expected rc=0, got $rc"
assert_json "$d/out.json" 'd["command"] == "update" and d["dryRun"] is True' "update dry-run json"
[[ ! -e "$d/home/.local/state/alis-framework/alis/update-status" ]] || fail "update --dry-run must not write update-status"
pass "update-dry-run: emits structured JSON plan with zero filesystem mutation"

printf '1..%d\n' "$PASS_COUNT"
