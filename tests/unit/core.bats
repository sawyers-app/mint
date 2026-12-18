#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  unset XX_REPO_DIR
}

fake_os() {
  export XX_OS_RELEASE="$BATS_TEST_TMPDIR/os-release"
  printf 'NAME="X"\nVERSION_CODENAME=%s\n' "$1" > "$XX_OS_RELEASE"
}

@test "xx_paths_init derives and creates dirs from XDG" {
  xx_paths_init
  [ "$XX_CONFIG_DIR" = "$XDG_CONFIG_HOME/radio-setup" ]
  [ "$XX_STATE_DIR" = "$XDG_STATE_HOME/radio-setup" ]
  [ "$XX_CACHE_DIR" = "$XDG_CACHE_HOME/radio-setup" ]
  [ "$XX_LOG_DIR" = "$XX_STATE_DIR/logs" ]
  [ "$XX_REPO_DIR" = "$XDG_DATA_HOME/radio-setup/src" ]
  [ "$XX_DATA_DIR" = "$XDG_DATA_HOME/radio-setup" ]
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
  [ "$XX_CONFIG_DIR" = "$HOME/.config/radio-setup" ]
  [ "$XX_STATE_DIR" = "$HOME/.local/state/radio-setup" ]
  [ "$XX_REPO_DIR" = "$HOME/.local/share/radio-setup/src" ]
  [ "$XX_DATA_DIR" = "$HOME/.local/share/radio-setup" ]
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
