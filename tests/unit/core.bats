#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  load_libs
  unset XX_REPO_DIR
}

fake_os() {
  export XX_OS_RELEASE="$BATS_TEST_TMPDIR/os-release"
  printf 'NAME="X"\nVERSION_CODENAME=%s\n' "$1" > "$XX_OS_RELEASE"
}

@test "xx_paths_init derives and creates dirs from XDG" {
  xx_paths_init
  [ "$XX_CONFIG_DIR" = "$XDG_CONFIG_HOME/amrron" ]
  [ "$XX_STATE_DIR" = "$XDG_STATE_HOME/amrron" ]
  [ "$XX_CACHE_DIR" = "$XDG_CACHE_HOME/amrron" ]
  [ "$XX_LOG_DIR" = "$XX_STATE_DIR/logs" ]
  [ "$XX_REPO_DIR" = "$XDG_DATA_HOME/amrron/src" ]
  [ "$XX_DATA_DIR" = "$XDG_DATA_HOME/amrron" ]
  [ -d "$XX_CONFIG_DIR" ] && [ -d "$XX_LOG_DIR" ] && [ -d "$XX_CACHE_DIR" ]
}

@test "xx_paths_init keeps a preset XX_REPO_DIR" {
  export XX_REPO_DIR="$BATS_TEST_TMPDIR/checkout"
  xx_paths_init
  [ "$XX_REPO_DIR" = "$BATS_TEST_TMPDIR/checkout" ]
}

@test "xx_paths_init falls back to ~/.config etc. without XDG" {
  unset XDG_CONFIG_HOME XDG_STATE_HOME XDG_CACHE_HOME XDG_DATA_HOME
  xx_paths_init
  [ "$XX_CONFIG_DIR" = "$HOME/.config/amrron" ]
  [ "$XX_STATE_DIR" = "$HOME/.local/state/amrron" ]
  [ "$XX_REPO_DIR" = "$HOME/.local/share/amrron/src" ]
  [ "$XX_DATA_DIR" = "$HOME/.local/share/amrron" ]
}

@test "os_is_supported accepts every Mint 22 codename" {
  for c in wilma xia zara zena; do
    fake_os "$c"
    [ "$(os_codename)" = "$c" ]
    os_is_supported
  done
}

@test "os_is_supported rejects jammy" {
  fake_os jammy
  run os_is_supported
  assert_failure
}

@test "noble needs XX_ALLOW_UBUNTU=1" {
  fake_os noble
  run os_is_supported
  assert_failure
  XX_ALLOW_UBUNTU=1 os_is_supported
}

@test "os_is_supported fails when os-release is missing" {
  export XX_OS_RELEASE="$BATS_TEST_TMPDIR/nope"
  run os_is_supported
  assert_failure
}

@test "log_init creates the log but leaves latest.log alone; log_mark_latest repoints it" {
  xx_paths_init
  log_init
  [ -f "$XX_LOG_FILE" ]
  [ "$(dirname "$XX_LOG_FILE")" = "$XX_LOG_DIR" ]
  [ ! -e "$XX_LOG_DIR/latest.log" ]
  log_mark_latest
  [ "$(readlink "$XX_LOG_DIR/latest.log")" = "$XX_LOG_FILE" ]
}

@test "log_warn goes to log and stderr; log_info only to log" {
  xx_paths_init; log_init
  run --separate-stderr log_warn "careful"
  [[ "$stderr" == *careful* ]]
  run --separate-stderr log_info "quiet"
  [ -z "$stderr" ]
  grep -q careful "$XX_LOG_FILE"
  grep -q quiet "$XX_LOG_FILE"
}

@test "run_logged returns the exit code and logs the command line" {
  xx_paths_init; log_init
  run run_logged false
  assert_failure 1
  grep -q 'false' "$XX_LOG_FILE"
}

@test "run_logged appends stdout and stderr to the log under set -e" {
  xx_paths_init; log_init
  (
    set -Eeuo pipefail
    run_logged bash -c 'echo out-line; echo err-line >&2'
  )
  grep -q out-line "$XX_LOG_FILE"
  grep -q err-line "$XX_LOG_FILE"
}

@test "run_logged fails loudly when no log is open" {
  unset XX_LOG_FILE
  run --separate-stderr run_logged true
  assert_failure
  [[ "$stderr" == *log_init* ]]
}

@test "die prints message to stderr and exits with the code" {
  xx_paths_init; log_init
  run --separate-stderr die "boom" 7
  assert_failure 7
  [[ "$stderr" == *boom* ]]
}

@test "die defaults to exit 1" {
  run die "boom"
  assert_failure 1
}

@test "require_cmd passes for present and dies for missing" {
  require_cmd bash
  run require_cmd definitely-not-a-command-xyz
  assert_failure
  [[ "$output" == *definitely-not-a-command-xyz* ]]
}

@test "arch_is_amd64 matches dpkg/uname arch" {
  if [ "$(uname -m)" = x86_64 ]; then arch_is_amd64; else run arch_is_amd64; assert_failure; fi
}

@test "minor6: log_init prunes empty logs older than a day and keeps the rest" {
  xx_paths_init
  : > "$XX_LOG_DIR/20200101-000000.log"
  touch -d '2 days ago' "$XX_LOG_DIR/20200101-000000.log"
  printf 'kept\n' > "$XX_LOG_DIR/20200101-000001.log"
  touch -d '2 days ago' "$XX_LOG_DIR/20200101-000001.log"
  : > "$XX_LOG_DIR/20200101-000002.log"
  log_init
  [ ! -e "$XX_LOG_DIR/20200101-000000.log" ]
  [ -e "$XX_LOG_DIR/20200101-000001.log" ]
  [ -e "$XX_LOG_DIR/20200101-000002.log" ]
  [ -e "$XX_LOG_FILE" ]
}

@test "pkg_installed: true only for a package dpkg lists as ii" {
  export DPKG_STUB_INSTALLED="ufw"
  pkg_installed ufw
  run pkg_installed openssh-server
  [ "$status" -eq 1 ]
}

@test "pkg_installed: ii with an error flag (iiR, reinstall required) still counts as installed" {
  printf '#!/bin/sh\nprintf "iiR "\n' > "$BATS_TEST_TMPDIR/dpkg-query"; chmod +x "$BATS_TEST_TMPDIR/dpkg-query"
  PATH="$BATS_TEST_TMPDIR:$PATH" pkg_installed openssh-server
}

@test "user_unit_dir: XX_UNIT_DIR, else XDG_CONFIG_HOME/systemd/user" {
  run -0 user_unit_dir
  assert_output "$XDG_CONFIG_HOME/systemd/user"
  XX_UNIT_DIR=/x/units run -0 user_unit_dir
  assert_output "/x/units"
}

@test "user_session_ok: needs XDG_RUNTIME_DIR and a user manager (degraded counts), says nothing" {
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR"
  run -0 user_session_ok
  assert_output ""
  SYSTEMCTL_STUB_SYSRUN_RC=1 run -1 user_session_ok
  assert_output ""
  printf '#!/bin/sh\necho degraded; exit 1\n' > "$BATS_TEST_TMPDIR/systemctl"; chmod +x "$BATS_TEST_TMPDIR/systemctl"
  PATH="$BATS_TEST_TMPDIR:$PATH" run -0 user_session_ok
  unset XDG_RUNTIME_DIR
  run -1 user_session_ok
}

@test "write_atomic: replaces the file with the command's output; umask mode, or --mode" {
  d="$BATS_TEST_TMPDIR/w"; mkdir "$d"; f="$d/out.conf"
  printf 'old\n' > "$f"
  umask 022
  write_atomic "$f" printf 'new\n'
  [ "$(cat "$f")" = new ]
  [ "$(stat -c %a "$f")" = 644 ]
  write_atomic --mode 600 "$f" printf 'secret\n'
  [ "$(cat "$f")" = secret ]
  [ "$(stat -c %a "$f")" = 600 ]
  [ "$(ls "$d")" = out.conf ]
}

@test "write_atomic: nothing changes and no temp file is left when a step fails (rc 1/2/3)" {
  d="$BATS_TEST_TMPDIR/w"; mkdir "$d"; f="$d/out.conf"
  printf 'old\n' > "$f"
  run -2 write_atomic "$f" false
  [ "$(cat "$f")" = old ]
  [ "$(ls "$d")" = out.conf ]
  run -1 write_atomic "$d/missing/x" printf 'new\n'
  mkdir "$d/adir"
  run -3 write_atomic "$d/adir" printf 'new\n'
  [ -d "$d/adir" ]
  [ "$(ls "$d")" = "$(printf 'adir\nout.conf')" ]
}

@test "has_line matches whole lines only; has_line_prefix matches line starts" {
  t=$'com.a\ncom.b.c\n\nzz'
  has_line com.a "$t"
  has_line com.b.c "$t"
  has_line zz "$t"
  has_line '' "$t"            # the empty line, like grep -qxF ''
  run ! has_line com.b "$t"   # a prefix is not the line
  run ! has_line b.c "$t"
  run ! has_line 'com.a*' "$t" # no glob in the line
  has_line_prefix com.b "$t"
  has_line_prefix z "$t"
  run ! has_line_prefix b.c "$t"
  run ! has_line_prefix '*' "$t"
  run ! has_line x ''
}
