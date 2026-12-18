#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  source "$REPO_ROOT/lib/ui.sh"
  source "$REPO_ROOT/lib/preflight.sh"
  xx_paths_init
  log_init
  export XX_UI=plain
  # Baseline: everything passes.
  printf 'VERSION_CODENAME=wilma\n' > "$BATS_TEST_TMPDIR/os-release"
  export XX_OS_RELEASE="$BATS_TEST_TMPDIR/os-release"
  mkdir -p "$BATS_TEST_TMPDIR/updates"
  export XX_DPKG_UPDATES_DIR="$BATS_TEST_TMPDIR/updates"
  export XX_DF_GB=100 XX_ON_BATTERY=0 CURL_STUB_RC=0
  export XDG_SESSION_TYPE=x11
  unset DPKG_STUB_AUDIT_RC FUSER_STUB_RC XX_POWER_SUPPLY_DIR FUSER_STUB_ONLY FUSER_STUB_PID DPKG_STUB_AUDIT DPKG_STUB_FIXABLE SUDO_STUB_RC ID_STUB_UID UNAME_STUB_M XX_YES
}

@test "os: supported codename passes" {
  run pf_os
  assert_success
}

@test "os: unsupported distro fails with a fix" {
  printf 'VERSION_CODENAME=jammy\n' > "$XX_OS_RELEASE"
  run pf_os
  assert_failure 1
  pf_os || true
  [[ "$PF_MSG" == *"Linux Mint 22"* ]]
  [ -n "$PF_FIX" ]
}

@test "arch: amd64 passes, arm64 fails" {
  run pf_arch
  assert_success
  export UNAME_STUB_M=aarch64
  run pf_arch
  assert_failure 1
}

@test "not_root: normal user passes, root fails" {
  run pf_not_root
  assert_success
  export ID_STUB_UID=0
  run pf_not_root
  assert_failure 1
}

@test "sudo: explains the reason first, then runs sudo -v" {
  run pf_sudo
  assert_success
  assert_line --index 0 --partial "your password is needed"
  assert_line --index 1 "[sudo -v ran]"
  grep -q '^sudo -v' "$STUB_LOG"
}

@test "sudo: failure is blocking" {
  export SUDO_STUB_RC=1
  run pf_sudo
  assert_failure 1
}

@test "internet: reachable passes, unreachable fails" {
  run pf_internet
  assert_success
  grep -q 'curl .*-sI.*https://github.com' "$STUB_LOG"
  grep -q -- '--max-time 10' "$STUB_LOG"
  export CURL_STUB_RC=6
  run pf_internet
  assert_failure 1
}

@test "disk: 30 GB passes, 20 GB warns, 10 GB fails" {
  XX_DF_GB=30 run pf_disk
  assert_success
  XX_DF_GB=20 run pf_disk
  assert_failure 2
  XX_DF_GB=10 run pf_disk
  assert_failure 1
}

@test "disk: boundaries 15 and 25 GB" {
  XX_DF_GB=15 run pf_disk
  assert_failure 2
  XX_DF_GB=25 run pf_disk
  assert_success
  XX_DF_GB=14 run pf_disk
  assert_failure 1
}

@test "dpkg_state: clean passes" {
  run pf_dpkg_state
  assert_success
}

@test "dpkg_state: audit output fails and names the fix" {
  export DPKG_STUB_AUDIT="The following packages are only half configured: foo"
  pf_dpkg_state && status=0 || status=$?
  [ "$status" -eq 1 ]
  [[ "$PF_FIX" == *"dpkg --configure -a"* ]]
}

@test "dpkg_state: leftover updates dir fails" {
  : > "$XX_DPKG_UPDATES_DIR/0001"
  pf_dpkg_state && status=0 || status=$?
  [ "$status" -eq 1 ]
}

@test "apt_lock: free passes" {
  run pf_apt_lock
  assert_success
}

@test "apt_lock: held lock-frontend fails and names the process" {
  export FUSER_STUB_PID=4242 PS_STUB_COMM=unattended-upgr
  pf_apt_lock && status=0 || status=$?
  [ "$status" -eq 1 ]
  [[ "$PF_MSG" == *unattended-upgr* ]]
  [[ "$PF_FIX" == *"Update Manager"* ]]
  grep -q 'fuser .*lock-frontend' "$STUB_LOG"
}

@test "apt_lock: also checks /var/lib/dpkg/lock and never offers to delete" {
  export FUSER_STUB_PID=4242 FUSER_STUB_ONLY=/var/lib/dpkg/lock
  pf_apt_lock && status=0 || status=$?
  [ "$status" -eq 1 ]
  grep -q 'fuser /var/lib/dpkg/lock$' "$STUB_LOG"
  [[ "$PF_FIX" != *"rm "* ]]
}

@test "apt_lock: fuser not installed (exit 127) is blocking with a psmisc hint" {
  export FUSER_STUB_RC=127
  pf_apt_lock && status=0 || status=$?
  [ "$status" -eq 1 ]
  [[ "$PF_FIX" == *"apt install psmisc"* ]]
}

@test "apt_lock: fuser error (exit 2) is blocking, not a false pass" {
  export FUSER_STUB_RC=2
  pf_apt_lock && status=0 || status=$?
  [ "$status" -eq 1 ]
  [[ "$PF_MSG" == *"Could not check"* ]]
  grep -q 'fuser .* exited 2' "$XX_LOG_FILE"
}

@test "apt_lock: runs fuser through sudo, and pads in PIDs are trimmed" {
  export FUSER_STUB_PID=4242 PS_STUB_COMM=apt
  pf_apt_lock && status=0 || status=$?
  [ "$status" -eq 1 ]
  [[ "$PF_MSG" == *"apt, process 4242"* ]]
  grep -q '^sudo fuser /var/lib/dpkg/lock-frontend' "$STUB_LOG"
}

@test "dpkg_state: dpkg --audit itself failing is blocking with its error, no repair" {
  export DPKG_STUB_AUDIT_RC=3
  pf_dpkg_state && status=0 || status=$?
  [ "$status" -eq 1 ]
  [ "$PF_REPAIRABLE" = 0 ]
  [[ "$PF_MSG" == *"audit exploded"* ]]
}

@test "internet: error message depends on the curl exit code" {
  CURL_STUB_RC=28 pf_internet || true
  [[ "$PF_MSG" == *"10 seconds"* ]]
  CURL_STUB_RC=6 pf_internet || true
  [[ "$PF_MSG" == *"look up github.com"* ]]
  [[ "$PF_MSG" != *"10 seconds"* ]]
  CURL_STUB_RC=60 pf_internet || true
  [[ "$PF_FIX" == *"captive portal"* ]]
  CURL_STUB_RC=99 pf_internet || true
  [[ "$PF_MSG" == *"curl error 99"* ]]
}

@test "battery: real sysfs parsing, discharging battery" {
  ps="$BATS_TEST_TMPDIR/ps"; mkdir -p "$ps/BAT0" "$ps/AC"
  printf 'Battery\n' > "$ps/BAT0/type"; printf 'Discharging\n' > "$ps/BAT0/status"
  printf 'Mains\n' > "$ps/AC/type"; printf 'Discharging\n' > "$ps/AC/status"
  XX_ON_BATTERY="" XX_POWER_SUPPLY_DIR="$ps" run pf_battery
  assert_failure 2
}

@test "battery: real sysfs parsing, AC only or charging is fine" {
  ps="$BATS_TEST_TMPDIR/ps"; mkdir -p "$ps/BAT0" "$ps/AC"
  printf 'Battery\n' > "$ps/BAT0/type"; printf 'Charging\n' > "$ps/BAT0/status"
  printf 'Mains\n' > "$ps/AC/type"; printf 'Online\n' > "$ps/AC/status"
  XX_ON_BATTERY="" XX_POWER_SUPPLY_DIR="$ps" run pf_battery
  assert_success
  rm -rf "$ps/BAT0"
  XX_ON_BATTERY="" XX_POWER_SUPPLY_DIR="$ps" run pf_battery
  assert_success
}

@test "battery: real sysfs parsing, peripheral-only battery (scope Device) is ignored" {
  ps="$BATS_TEST_TMPDIR/ps"; mkdir -p "$ps/hidpp"
  printf 'Battery\n' > "$ps/hidpp/type"; printf 'Discharging\n' > "$ps/hidpp/status"
  printf 'Device\n' > "$ps/hidpp/scope"
  XX_ON_BATTERY="" XX_POWER_SUPPLY_DIR="$ps" run pf_battery
  assert_success
}

@test "battery: on battery warns, plugged in passes" {
  XX_ON_BATTERY=1 run pf_battery
  assert_failure 2
  XX_ON_BATTERY=0 run pf_battery
  assert_success
}

@test "wayland: wayland warns, x11 passes" {
  XDG_SESSION_TYPE=wayland run pf_wayland
  assert_failure 2
  XDG_SESSION_TYPE=x11 run pf_wayland
  assert_success
}

@test "preflight_run: all good returns 0 with a ready verdict" {
  run --separate-stderr preflight_run
  assert_success
  assert_output --partial "✓"
  assert_output --partial "Ready to install"
}

@test "preflight_run: blocking failure returns non-zero and prints the fix" {
  XX_DF_GB=5 run preflight_run
  assert_failure
  assert_output --partial "free"
  assert_output --partial "Fix:"
}

@test "preflight_run: warnings alone still return 0" {
  XX_DF_GB=20 XX_ON_BATTERY=1 XDG_SESSION_TYPE=wayland run preflight_run
  assert_success
  assert_output --partial "•"
}

@test "preflight_run: unsupported OS blocks, --force downgrades to a warning" {
  printf 'VERSION_CODENAME=jammy\n' > "$XX_OS_RELEASE"
  run preflight_run
  assert_failure
  run preflight_run --force
  assert_success
  assert_output --partial "--force"
}

@test "preflight_run: --force does not excuse arch" {
  export UNAME_STUB_M=aarch64
  run preflight_run --force
  assert_failure
}

@test "preflight_run: interrupted dpkg, user confirms, fix runs and re-check passes" {
  export DPKG_STUB_AUDIT="half configured" DPKG_STUB_FIXABLE=1
  run preflight_run <<< "y"
  assert_success
  grep -q 'dpkg --configure -a' "$STUB_LOG"
  assert_output --partial "dpkg --configure -a"
}

@test "preflight_run: interrupted dpkg, user declines, no fix runs" {
  export DPKG_STUB_AUDIT="half configured" DPKG_STUB_FIXABLE=1
  run preflight_run <<< "n"
  assert_failure
  run grep -c 'dpkg --configure' "$STUB_LOG"
  assert_output 0
}

@test "preflight_run: still broken after the fix is a blocking failure with the log path" {
  export DPKG_STUB_AUDIT="half configured"
  run preflight_run <<< "y"
  assert_failure
  assert_output --partial "$XX_LOG_FILE"
}

@test "preflight_run: the dpkg repair runs with LC_ALL=C" {
  export DPKG_STUB_AUDIT="half configured" DPKG_STUB_FIXABLE=1
  run preflight_run <<< "y"
  grep -qx 'sudo LC_ALL=C dpkg --configure -a' "$STUB_LOG"
}

@test "preflight_run: XX_YES=1 never auto-runs dpkg --configure" {
  export DPKG_STUB_AUDIT="half configured" DPKG_STUB_FIXABLE=1 XX_YES=1
  run preflight_run
  assert_failure
  assert_output --partial "sudo dpkg --configure -a"
  run grep -c 'dpkg --configure' "$STUB_LOG"
  assert_output 0
}

@test "preflight_run: unknown argument is rejected" {
  run preflight_run --forse
  assert_failure 2
  assert_output --partial "Unknown option"
}

@test "preflight_run: held apt lock blocks and no dpkg repair is offered" {
  export FUSER_STUB_PID=4242 DPKG_STUB_AUDIT="half configured" DPKG_STUB_FIXABLE=1
  run preflight_run <<< "y"
  assert_failure
  run grep -c 'dpkg --configure' "$STUB_LOG"
  assert_output 0
}

@test "preflight_run: dpkg --audit error blocks and no repair is offered" {
  export DPKG_STUB_AUDIT_RC=3
  run preflight_run <<< "y"
  assert_failure
  run grep -c 'dpkg --configure' "$STUB_LOG"
  assert_output 0
}

@test "minor1: preflight_run --remove skips the internet and disk checks" {
  CURL_STUB_RC=6 XX_DF_GB=3 run preflight_run --remove
  assert_success
  run grep -q '^curl' "$STUB_LOG"
  assert_failure
}

@test "minor1: preflight_run takes --force and --remove together; other options are refused" {
  printf 'VERSION_CODENAME=jammy\n' > "$XX_OS_RELEASE"
  CURL_STUB_RC=6 run preflight_run --force --remove
  assert_success
  run preflight_run --bogus
  assert_failure 2
  assert_output --partial "Unknown option"
}
