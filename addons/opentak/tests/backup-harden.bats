#!/usr/bin/env bats
# OpenTAK Server add-on: its part of 'amrron backup' / 'amrron restore' (opentakserver::backup)
# and of 'amrron harden --undo' (opentakserver::harden_undo_note). Moved from
# tests/unit/backup.bats and tests/unit/harden.bats.
load '../../../tests/helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  load_libs
  source "$REPO_ROOT/lib/backup.sh"
  xx_paths_init
  log_init
  export XX_UI=plain USER=tester
  cat_load "$REPO_ROOT/apps.sh"
  # One core settings file, so a backup without secrets is never empty.
  printf 'XX_CALL=N0CALL\nXX_GRID=EM48\n' > "$XX_CONFIG_DIR/user.conf"
  OUT="$BATS_TEST_TMPDIR/out.tar.gz"
  # For harden: ufw installed and refusing incoming connections by default.
  export XX_HARDEN_NM_DIR="$BATS_TEST_TMPDIR/nm" XX_HARDEN_F2B_DIR="$BATS_TEST_TMPDIR/f2b"
  export XX_UFW_DEFAULTS="$BATS_TEST_TMPDIR/default-ufw"
  printf 'DEFAULT_INPUT_POLICY="DROP"\nDEFAULT_OUTPUT_POLICY="ACCEPT"\n' > "$XX_UFW_DEFAULTS"
  export DPKG_STUB_INSTALLED="ufw"
}

members() { tar -tzf "$1"; }

# ots_home: a small ~/ots as OpenTAK Server leaves it.
ots_home() {
  mkdir -p "$HOME/ots/ca/certs/opentakserver" "$HOME/ots/logs" "$HOME/ots/mediamtx/recordings/cam1"
  (umask 077; printf 'OTS_CA_PASSWORD: x\n' > "$HOME/ots/config.yml")
  printf 'CA KEY\n' > "$HOME/ots/ca/ca-do-not-share.key"
  printf 'CERT\n' > "$HOME/ots/ca/certs/opentakserver/opentakserver.pem"
  printf 'log\n' > "$HOME/ots/logs/opentakserver.log.2026-12-17"
  printf 'video\n' > "$HOME/ots/mediamtx/recordings/cam1/a.mp4"
  printf 'ELF\n' > "$HOME/ots/mediamtx/mediamtx"
  printf 'rtsp: yes\n' > "$HOME/ots/mediamtx/mediamtx.yml"
}

@test "final B-m3: ~/ots goes in only with --with-secrets (no logs, recordings or MediaMTX program); the database is named as left out" {
  ots_home
  run -0 backup_create "$OUT" 0 0
  assert_output --partial "OpenTAK Server"
  assert_output --partial "pg_dump ots"
  run -1 grep -q '^ots/' <(members "$OUT")
  local out2="$BATS_TEST_TMPDIR/s.tar.gz"
  run -0 backup_create "$out2" 1 0
  assert_output --partial "pg_dump ots"
  members "$out2" | grep -qx 'ots/config.yml'
  members "$out2" | grep -qx 'ots/ca/ca-do-not-share.key'
  members "$out2" | grep -qx 'ots/mediamtx/mediamtx.yml'
  run -1 grep -q '^ots/logs/\|^ots/mediamtx/recordings/\|^ots/mediamtx/mediamtx$' <(members "$out2")
}

@test "final B-m9: restoring a backup with secrets on a computer with OpenTAK Server says its passwords now come from the backup" {
  ots_home
  local out2="$BATS_TEST_TMPDIR/s.tar.gz"
  run -0 backup_create "$out2" 1 0
  printf '1.8.4\n' > "$XX_STATE_DIR/opentakserver.done"
  run -0 backup_restore "$out2" 1
  assert_output --partial "OpenTAK Server"
  assert_output --partial "backed-up computer"
  assert_output --partial "setup --reinstall --only opentakserver"
  [ "$(stat -c %a "$HOME/ots/config.yml")" = 600 ]
  [ "$(stat -c %a "$HOME/ots")" = 700 ]
}

# ---- final whole-branch review (slice B m2) ----

@test "final B-m2: undo warns that OpenTAK Server's ports become open to every network, with the fix" {
  harden_apply ufw
  printf '1.8.4\n' > "$XX_STATE_DIR/opentakserver.done"
  run harden_undo
  [ "$status" -eq 0 ]
  [[ "$output" == *"WARNING"*"OpenTAK Server"*"every network"* ]]
  [[ "$output" == *"$XX_PREFIX opentak plain off"* ]]
  [[ "$output" == *"$XX_PREFIX harden"* ]]
  rm -f "$XX_STATE_DIR/opentakserver.done"
  harden_apply ufw
  run harden_undo
  [[ "$output" != *"OpenTAK"* ]]
}
