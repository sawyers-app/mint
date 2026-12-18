#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  source "$REPO_ROOT/lib/state.sh"
  xx_paths_init
  log_init
}

@test "state_set twice for the same id leaves one row" {
  state_set foo 1.0 apt ok
  state_set foo 2.0 apt ok
  [ "$(grep -c '^foo	' "$XX_STATE_DIR/state.tsv")" = 1 ]
  [ "$(state_get foo ver)" = 2.0 ]
}

@test "state_set keeps other ids and writes five columns" {
  state_set foo 1.0 apt ok
  state_set bar float flatpak skipped
  [ "$(wc -l < "$XX_STATE_DIR/state.tsv")" -eq 2 ]
  [ "$(awk -F'\t' '$1=="foo"{print NF}' "$XX_STATE_DIR/state.tsv")" = 5 ]
  [ "$(state_get foo method)" = apt ]
  [ "$(state_get bar status)" = skipped ]
  [[ "$(state_get foo epoch)" =~ ^[0-9]+$ ]]
}

@test "state_set leaves no temp file behind" {
  state_set foo 1.0 apt ok
  run ls "$XX_STATE_DIR"
  refute_output --partial tmp
}

@test "state_set rejects bad status, empty and tab fields" {
  run --separate-stderr state_set foo 1.0 apt bogus
  assert_failure
  run --separate-stderr state_set foo 1.0 apt failed:nonsense
  assert_failure
  run --separate-stderr state_set foo "" apt ok
  assert_failure
  run --separate-stderr state_set foo $'1\t0' apt ok
  assert_failure
  [ ! -f "$XX_STATE_DIR/state.tsv" ]
}

@test "state_set accepts failed:<class>" {
  state_set foo 1.0 deb failed:checksum
  [ "$(state_get foo status)" = failed:checksum ]
}

@test "state_get on a missing id or file fails" {
  run state_get nope ver
  assert_failure
  state_set foo 1.0 apt ok
  run state_get nope ver
  assert_failure
  run --separate-stderr state_get foo bogus
  assert_failure
}

@test "state_is_current is true only for matching ver with status ok" {
  state_set foo 1.0 deb ok
  run state_is_current foo 1.0
  assert_success
  run state_is_current foo 2.0
  assert_failure
  state_set foo 1.0 deb failed:build
  run state_is_current foo 1.0
  assert_failure
  state_set foo 1.0 deb skipped
  run state_is_current foo 1.0
  assert_failure
  run state_is_current missing 1.0
  assert_failure
}

@test "state_is_current: wanted ver float is current when status ok" {
  state_set foo 3.2 apt-repo ok
  run state_is_current foo float
  assert_success
  state_set foo 3.2 apt-repo failed:network
  run state_is_current foo float
  assert_failure
}

@test "state_is_current: recorded float does not satisfy a pinned ver" {
  state_set foo float flatpak ok
  run state_is_current foo 1.0
  assert_failure
}

@test "state_set with a failing awk keeps the file and returns non-zero" {
  state_set foo 1.0 apt ok
  before="$(cat "$XX_STATE_DIR/state.tsv")"
  mkdir "$BATS_TEST_TMPDIR/failbin"
  printf '#!/bin/sh\nexit 1\n' > "$BATS_TEST_TMPDIR/failbin/awk"
  chmod 755 "$BATS_TEST_TMPDIR/failbin/awk"
  PATH="$BATS_TEST_TMPDIR/failbin:$PATH" run --separate-stderr state_set bar 2.0 apt ok
  assert_failure
  [ "$(cat "$XX_STATE_DIR/state.tsv")" = "$before" ]
}

@test "state_del removes only that id's row; a missing row or file is fine" {
  run state_del foo
  [ "$status" -eq 0 ]
  state_set foo 1.0 apt ok
  state_set bar 2.0 apt ok
  state_del foo
  run state_get foo status
  [ "$status" -eq 1 ]
  [ "$(state_get bar ver)" = 2.0 ]
  state_del nope
  [ "$(wc -l < "$XX_STATE_DIR/state.tsv")" -eq 1 ]
}
