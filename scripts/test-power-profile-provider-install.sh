#!/usr/bin/env bash
set -euo pipefail

repo_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

fail() {
  printf 'not ok - %s\n' "$1" >&2
  exit 1
}

extract_fn() {
  local file="$1"
  local fn_name="$2"
  python3 - "$file" "$fn_name" <<'PY'
from pathlib import Path
import re
import sys

lines = Path(sys.argv[1]).read_text(encoding="utf-8").splitlines(keepends=True)
fn = re.escape(sys.argv[2])
start_re = re.compile(rf"^(?:function\s+)?{fn}\(\)\s*\{{?\s*$")

capturing = False
captured = []
for line in lines:
    if not capturing:
        if start_re.match(line.rstrip("\r\n")):
            capturing = True
            captured.append(line)
    else:
        captured.append(line)
        if line.rstrip("\r\n") == "}":
            break

if not capturing or not captured or captured[-1].rstrip("\r\n") != "}":
    raise SystemExit(f"Could not extract function {sys.argv[2]} from {sys.argv[1]}")

sys.stdout.write("".join(captured))
PY
}

tmp_dir="$(mktemp -d)"
trap 'rm -rf -- "$tmp_dir"' EXIT

arch_fn_file="$tmp_dir/arch_fn.sh"
debian_fn_file="$tmp_dir/debian_fn.sh"
fedora_fn_file="$tmp_dir/fedora_fn.sh"
opensuse_fn_file="$tmp_dir/opensuse_fn.sh"
setup_fn_file="$tmp_dir/setup_fn.sh"

extract_fn "sdata/dist-arch/install-deps.sh" "arch_needs_power_profiles_daemon" >"$arch_fn_file"
extract_fn "sdata/dist-debian/install-deps.sh" "debian_needs_power_profiles_daemon" >"$debian_fn_file"
extract_fn "sdata/dist-fedora/install-deps.sh" "fedora_needs_power_profiles_daemon" >"$fedora_fn_file"
extract_fn "sdata/dist-opensuse/install-deps.sh" "opensuse_needs_power_profiles_daemon" >"$opensuse_fn_file"
extract_fn "sdata/subcmd-install/2.setups.sh" "enable_power_profiles_daemon_if_appropriate" >"$setup_fn_file"

run_arch_case() {
  local label="$1"
  local expected_rc="$2"
  local provides_hit="$3"
  local installed_pkgs="$4"

  local rc=0
  (
    set +e
    # shellcheck source=/dev/null
    source "$arch_fn_file"
    pacman() {
      case "${1:-}" in
        -T)
          [[ "$provides_hit" == "1" ]] && return 0 || return 1
          ;;
        -Q)
          local target="${2:-}"
          [[ " $installed_pkgs " == *" $target "* ]] && return 0 || return 1
          ;;
        *)
          return 1
          ;;
      esac
    }
    arch_needs_power_profiles_daemon
  ) || rc=$?

  [[ "$rc" -eq "$expected_rc" ]] \
    || fail "arch case '$label' expected rc=$expected_rc, got rc=$rc"
}

run_arch_case "clean system" 0 0 ""
run_arch_case "power-profiles-daemon installed" 1 1 "power-profiles-daemon"
run_arch_case "tlp-pd installed (provides power-profiles-daemon)" 1 1 "tlp-pd"
run_arch_case "tuned-ppd installed (provides power-profiles-daemon)" 1 1 "tuned-ppd"
run_arch_case "standalone tlp installed" 1 0 "tlp"
printf '%s\n' 'ok 1 - arch_needs_power_profiles_daemon handles clean, provides, and standalone tlp cases'

run_debian_case() {
  local label="$1"
  local expected_rc="$2"
  local installed_pkgs="$3"
  local active_units="$4"
  local enabled_units="$5"

  local rc=0
  (
    set +e
    # shellcheck source=/dev/null
    source "$debian_fn_file"
    dpkg-query() {
      local target="${*: -1}"
      if [[ " $installed_pkgs " == *" $target "* ]]; then
        printf 'install ok installed\n'
        return 0
      fi
      return 1
    }
    systemctl() {
      case "${1:-}" in
        is-active)
          local u="${*: -1}"
          [[ " $active_units " == *" $u "* ]] && return 0 || return 1
          ;;
        is-enabled)
          local u="${*: -1}"
          [[ " $enabled_units " == *" $u "* ]] && return 0 || return 1
          ;;
        *)
          return 1
          ;;
      esac
    }
    debian_needs_power_profiles_daemon
  ) || rc=$?

  [[ "$rc" -eq "$expected_rc" ]] \
    || fail "debian case '$label' expected rc=$expected_rc, got rc=$rc"
}

run_debian_case "clean system" 0 "" "" ""
run_debian_case "power-profiles-daemon installed" 1 "power-profiles-daemon" "" ""
run_debian_case "tlp-pd installed" 1 "tlp-pd" "" ""
run_debian_case "tuned-ppd installed" 1 "tuned-ppd" "" ""
run_debian_case "standalone tlp installed" 1 "tlp" "" ""
run_debian_case "active tlp unit" 1 "" "tlp.service" ""
printf '%s\n' 'ok 2 - debian_needs_power_profiles_daemon handles clean, provider packages, and standalone tlp cases'

run_fedora_case() {
  local label="$1"
  local expected_rc="$2"
  local whatprovides_hit="$3"
  local installed_pkgs="$4"
  local active_units="$5"
  local enabled_units="$6"

  local rc=0
  (
    set +e
    # shellcheck source=/dev/null
    source "$fedora_fn_file"
    rpm() {
      if [[ "${1:-}" == "-q" && "${2:-}" == "--whatprovides" ]]; then
        [[ "$whatprovides_hit" == "1" ]] && return 0 || return 1
      fi
      if [[ "${1:-}" == "-q" ]]; then
        local target="${2:-}"
        [[ " $installed_pkgs " == *" $target "* ]] && return 0 || return 1
      fi
      return 1
    }
    systemctl() {
      case "${1:-}" in
        is-active)
          local u="${*: -1}"
          [[ " $active_units " == *" $u "* ]] && return 0 || return 1
          ;;
        is-enabled)
          local u="${*: -1}"
          [[ " $enabled_units " == *" $u "* ]] && return 0 || return 1
          ;;
        *)
          return 1
          ;;
      esac
    }
    fedora_needs_power_profiles_daemon
  ) || rc=$?

  [[ "$rc" -eq "$expected_rc" ]] \
    || fail "fedora case '$label' expected rc=$expected_rc, got rc=$rc"
}

run_fedora_case "clean system" 0 0 "" "" ""
run_fedora_case "tuned-ppd via --whatprovides" 1 1 "tuned-ppd" "" ""
run_fedora_case "tlp-pd installed" 1 0 "tlp-pd" "" ""
run_fedora_case "standalone tlp installed" 1 0 "tlp" "" ""
run_fedora_case "enabled tuned-ppd unit" 1 0 "" "" "tuned-ppd.service"
printf '%s\n' 'ok 3 - fedora_needs_power_profiles_daemon handles clean, --whatprovides, and standalone tlp cases'

run_opensuse_case() {
  local label="$1"
  local expected_rc="$2"
  local whatprovides_hit="$3"
  local installed_pkgs="$4"
  local active_units="$5"
  local enabled_units="$6"

  local rc=0
  (
    set +e
    # shellcheck source=/dev/null
    source "$opensuse_fn_file"
    rpm() {
      if [[ "${1:-}" == "-q" && "${2:-}" == "--whatprovides" ]]; then
        [[ "$whatprovides_hit" == "1" ]] && return 0 || return 1
      fi
      if [[ "${1:-}" == "-q" ]]; then
        local target="${2:-}"
        [[ " $installed_pkgs " == *" $target "* ]] && return 0 || return 1
      fi
      return 1
    }
    systemctl() {
      case "${1:-}" in
        is-active)
          local u="${*: -1}"
          [[ " $active_units " == *" $u "* ]] && return 0 || return 1
          ;;
        is-enabled)
          local u="${*: -1}"
          [[ " $enabled_units " == *" $u "* ]] && return 0 || return 1
          ;;
        *)
          return 1
          ;;
      esac
    }
    opensuse_needs_power_profiles_daemon
  ) || rc=$?

  [[ "$rc" -eq "$expected_rc" ]] \
    || fail "opensuse case '$label' expected rc=$expected_rc, got rc=$rc"
}

run_opensuse_case "clean system" 0 0 "" "" ""
run_opensuse_case "tuned-ppd via --whatprovides" 1 1 "tuned-ppd" "" ""
run_opensuse_case "tlp-pd installed" 1 0 "tlp-pd" "" ""
run_opensuse_case "standalone tlp installed" 1 0 "tlp" "" ""
run_opensuse_case "active tlp unit" 1 0 "" "tlp.service" ""
printf '%s\n' 'ok 4 - opensuse_needs_power_profiles_daemon handles clean, --whatprovides, and standalone tlp cases'

run_setup_case() {
  local label="$1"
  local unit_exists="$2"
  local ppd_state="$3"
  local active_units="$4"
  local enabled_units="$5"
  local fail_enable="$6"
  local expected_calls="$7"

  local calls_file="$tmp_dir/calls_${label//[^a-zA-Z0-9_]/_}"
  : >"$calls_file"

  local rc=0
  (
    set -e
    # shellcheck source=/dev/null
    source "$setup_fn_file"
    log_info() { :; }
    log_success() { :; }
    log_warning() { printf 'warn:%s\n' "$*" >>"$calls_file"; }
    v() {
      printf 'unexpected_v:%s\n' "$*" >>"$calls_file"
      return 99
    }
    pkg_sudo() { "$@"; }
    systemctl() {
      case "${1:-}" in
        cat)
          [[ "$unit_exists" == "1" ]] && return 0 || return 1
          ;;
        is-enabled)
          if [[ "${2:-}" == "power-profiles-daemon.service" ]]; then
            printf '%s\n' "$ppd_state"
            [[ "$ppd_state" == "enabled" || "$ppd_state" == "static" || "$ppd_state" == "indirect" ]] && return 0 || return 1
          fi
          local u="${*: -1}"
          [[ " $enabled_units " == *" $u "* ]] && return 0 || return 1
          ;;
        is-active)
          local u="${*: -1}"
          [[ " $active_units " == *" $u "* ]] && return 0 || return 1
          ;;
        enable)
          printf 'enable:%s\n' "$*" >>"$calls_file"
          [[ "$fail_enable" == "1" ]] && return 1 || return 0
          ;;
        start)
          printf 'start:%s\n' "$*" >>"$calls_file"
          return 0
          ;;
        *)
          return 1
          ;;
      esac
    }
    enable_power_profiles_daemon_if_appropriate
  ) || rc=$?

  [[ "$rc" -eq 0 ]] || fail "setup case '$label' exited non-zero: rc=$rc"
  local actual_calls
  actual_calls="$(tr '\n' ';' <"$calls_file" | sed 's/;$//')"
  [[ "$actual_calls" == "$expected_calls" ]] \
    || fail "setup case '$label' expected calls '$expected_calls', got '$actual_calls'"
}

run_setup_case "disabled clean unit" 1 "disabled" "" "" 0 "enable:enable --now power-profiles-daemon.service"
run_setup_case "static unit starts directly" 1 "static" "" "" 0 "start:start power-profiles-daemon.service"
run_setup_case "disabled enable failure falls back to start" 1 "disabled" "" "" 1 "enable:enable --now power-profiles-daemon.service;start:start power-profiles-daemon.service"
run_setup_case "masked unit untouched" 1 "masked" "" "" 0 ""
run_setup_case "masked-runtime unit untouched" 1 "masked-runtime" "" "" 0 ""
run_setup_case "tlp-pd active skips ppd" 1 "disabled" "tlp-pd.service" "" 0 ""
run_setup_case "tlp enabled skips ppd" 1 "disabled" "" "tlp.service" 0 ""
run_setup_case "tuned-ppd enabled skips ppd" 1 "disabled" "" "tuned-ppd.service" 0 ""
run_setup_case "missing unit no-op" 0 "" "" "" 0 ""

if grep -Fq 'v pkg_sudo' "$setup_fn_file"; then
  fail 'enable_power_profiles_daemon_if_appropriate must not call v pkg_sudo (fatal x() aborts fallback)'
fi
printf '%s\n' 'ok 5 - enable_power_profiles_daemon_if_appropriate safely handles enable, static/fallback, masked, and competing managers'

python3 - <<'PY'
from pathlib import Path
import re

arch_inst = Path("sdata/dist-arch/install-deps.sh").read_text(encoding="utf-8")
deb_inst = Path("sdata/dist-debian/install-deps.sh").read_text(encoding="utf-8")
fed_inst = Path("sdata/dist-fedora/install-deps.sh").read_text(encoding="utf-8")
suse_inst = Path("sdata/dist-opensuse/install-deps.sh").read_text(encoding="utf-8")
router = Path("sdata/subcmd-install/1.deps-router.sh").read_text(encoding="utf-8")
gen_inst = Path("sdata/dist-generic/install-deps.sh").read_text(encoding="utf-8")
deps_map = Path("sdata/lib/deps-map.sh").read_text(encoding="utf-8")
setups = Path("sdata/subcmd-install/2.setups.sh").read_text(encoding="utf-8")

assert 'if ${INSTALL_TOOLKIT:-true} && arch_needs_power_profiles_daemon; then' in arch_inst
assert 'OFFICIAL_PACKAGES+=(power-profiles-daemon)' in arch_inst
assert '[powerprofilesctl]="power-profiles-daemon"' in arch_inst

assert 'if debian_needs_power_profiles_daemon; then' in deb_inst
assert 'DEBIAN_TOOLKIT_PKGS+=(power-profiles-daemon)' in deb_inst
assert '[powerprofilesctl]="power-profiles-daemon"' in deb_inst

assert 'if fedora_needs_power_profiles_daemon; then' in fed_inst
assert 'FEDORA_TOOLKIT_PKGS+=(power-profiles-daemon)' in fed_inst
assert '[powerprofilesctl]="power-profiles-daemon"' in fed_inst

assert 'if opensuse_needs_power_profiles_daemon; then' in suse_inst
assert 'OPENSUSE_TOOLKIT_PKGS+=(power-profiles-daemon)' in suse_inst
assert '[powerprofilesctl]="power-profiles-daemon"' in suse_inst
assert 'source ./sdata/dist-opensuse/install-deps.sh' in router

assert 'power-profiles-daemon' in gen_inst
assert 'DEPS_MISC_POWER_PROFILES="arch:power-profiles-daemon' in deps_map
assert '  enable_power_profiles_daemon_if_appropriate' in setups

alis_deps = Path("sdata/dist-arch/alis-deps/PKGBUILD").read_text(encoding="utf-8")
assert re.search(r"^\s+power-profiles-daemon\s*$", alis_deps, re.M)

alis_toolkit = Path("sdata/dist-arch/alis-toolkit/PKGBUILD").read_text(encoding="utf-8")
tk_deps = re.search(r"^depends=\(\n(.*?)\n\)", alis_toolkit, re.S | re.M)
assert tk_deps and not re.search(r"^\s+power-profiles-daemon\s*$", tk_deps.group(1), re.M)
assert "power-profiles-daemon:" in alis_toolkit

meta_pkg = Path("distro/arch/alis-meta/PKGBUILD").read_text(encoding="utf-8")
meta_src = Path("distro/arch/alis-meta/.SRCINFO").read_text(encoding="utf-8")
assert re.search(r"^\s+power-profiles-daemon\s*$", meta_pkg, re.M)
assert "\tdepends = power-profiles-daemon\n" in meta_src

for variant in ("alis-shell", "alis-shell-git"):
    pkg = Path(f"distro/arch/{variant}/PKGBUILD").read_text(encoding="utf-8")
    src = Path(f"distro/arch/{variant}/.SRCINFO").read_text(encoding="utf-8")
    assert "'power-profiles-daemon: power profile switching" in pkg
    assert "\toptdepends = power-profiles-daemon: power profile switching" in src
PY
printf '%s\n' 'ok 6 - installer wiring, PKGBUILDs, and .SRCINFO stay coherent'
printf '%s\n' '1..6'
