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
  unset FUSER_STUB_ONLY FUSER_STUB_PID DPKG_STUB_AUDIT DPKG_STUB_FIXABLE SUDO_STUB_RC ID_STUB_UID UNAME_STUB_M XX_YES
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
  assert_output --partial "your password is needed"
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
  ! grep -q 'dpkg --configure' "$STUB_LOG"
}

@test "preflight_run: still broken after the fix is a blocking failure with the log path" {
  export DPKG_STUB_AUDIT="half configured"
  run preflight_run <<< "y"
  assert_failure
  assert_output --partial "$XX_LOG_FILE"
}

@test "preflight_run: XX_YES=1 never auto-runs dpkg --configure" {
  export DPKG_STUB_AUDIT="half configured" DPKG_STUB_FIXABLE=1 XX_YES=1
  run preflight_run
  assert_failure
  ! grep -q 'dpkg --configure' "$STUB_LOG"
  assert_output --partial "sudo dpkg --configure -a"
}
