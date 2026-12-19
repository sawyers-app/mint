#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  source "$REPO_ROOT/lib/journal.sh"
  xx_paths_init
  log_init
  export USER=tester
  SB="$BATS_TEST_TMPDIR/root dir"   # path with a space on purpose
  mkdir -p "$SB"
}

rows() { journal_list "${1:-}" | wc -l | tr -d ' '; }

@test "file_install then undo restores the original content" {
  printf 'orig' > "$SB/target.conf"
  printf 'new' > "$SB/src.conf"
  journal_file_install radio "$SB/src.conf" "$SB/target.conf" 0644
  [ "$(cat "$SB/target.conf")" = new ]
  [ "$(rows radio)" = 1 ]
  journal_undo radio
  [ "$(cat "$SB/target.conf")" = orig ]
  [ "$(rows)" = 0 ]
  run ls "$XX_STATE_DIR/backup/radio"
  assert_output ""
  grep -q 'sudo install' "$STUB_LOG"
}

@test "file_install of a new dest: undo removes it" {
  printf 'new' > "$SB/src.conf"
  journal_file_install radio "$SB/src.conf" "$SB/sub/new.conf"
  [ -f "$SB/sub/new.conf" ]
  journal_undo radio
  [ ! -e "$SB/sub/new.conf" ]
}

@test "file_install applies the mode" {
  printf 'x' > "$SB/src"
  journal_file_install radio "$SB/src" "$SB/m.conf" 0600
  [ "$(stat -c %a "$SB/m.conf")" = 600 ]
}

@test "file_install twice keeps the first backup and one row" {
  printf 'orig' > "$SB/t"
  printf 'v1' > "$SB/s1"
  printf 'v2' > "$SB/s2"
  journal_file_install radio "$SB/s1" "$SB/t"
  journal_file_install radio "$SB/s2" "$SB/t"
  [ "$(cat "$SB/t")" = v2 ]
  [ "$(rows radio)" = 1 ]
  journal_undo radio
  [ "$(cat "$SB/t")" = orig ]
}

@test "file_install with a missing source fails and journals nothing" {
  run --separate-stderr journal_file_install radio "$SB/nope" "$SB/t"
  assert_failure
  [ "$(rows)" = 0 ]
}

@test "group_add twice gives one row; undo runs gpasswd -d for the user" {
  journal_group_add radio dialout
  journal_group_add radio dialout
  [ "$(rows radio)" = 1 ]
  grep -q '^usermod -aG dialout tester$' "$STUB_LOG"
  journal_undo radio
  grep -q '^gpasswd -d tester dialout$' "$STUB_LOG"
  [ "$(rows)" = 0 ]
}

@test "group_add for an existing member journals nothing and undo never removes it" {
  export ID_STUB_GROUPS="tester dialout users"
  journal_group_add radio dialout
  [ "$(rows)" = 0 ]
  [ -s "$STUB_LOG" ]
  run ! grep -q usermod "$STUB_LOG"
  journal_undo radio
  run ! grep -q gpasswd "$STUB_LOG"
}

@test "group_add does not match a group by substring" {
  export ID_STUB_GROUPS="tester dialout2"
  journal_group_add radio dialout
  grep -q '^usermod -aG dialout tester$' "$STUB_LOG"
}

@test "apt_source installs both files, undo removes them" {
  export XX_APT_DIR="$SB/apt"
  printf 'S' > "$SB/x.sources"; printf 'K' > "$SB/x.gpg"
  journal_apt_source radio foo "$SB/x.sources" "$SB/x.gpg"
  [ "$(cat "$SB/apt/sources.list.d/foo.sources")" = S ]
  [ "$(cat "$SB/apt/keyrings/foo.gpg")" = K ]
  [ "$(rows radio)" = 2 ]
  journal_undo radio
  [ ! -e "$SB/apt/sources.list.d/foo.sources" ]
  [ ! -e "$SB/apt/keyrings/foo.gpg" ]
}

@test "apt_source restores a pre-existing sources file on undo" {
  export XX_APT_DIR="$SB/apt"
  mkdir -p "$SB/apt/sources.list.d"
  printf 'OLD' > "$SB/apt/sources.list.d/foo.sources"
  printf 'S' > "$SB/x.sources"; printf 'K' > "$SB/x.gpg"
  journal_apt_source radio foo "$SB/x.sources" "$SB/x.gpg"
  journal_undo radio
  [ "$(cat "$SB/apt/sources.list.d/foo.sources")" = OLD ]
  [ ! -e "$SB/apt/keyrings/foo.gpg" ]
}

@test "cmd runs do, journals once, undo runs the undo-cmd" {
  journal_cmd harden "echo did >> '$SB/out'" "echo undid >> '$SB/out'"
  journal_cmd harden "echo did >> '$SB/out'" "echo undid >> '$SB/out'"
  [ "$(rows harden)" = 1 ]
  journal_undo harden
  [ "$(cat "$SB/out")" = "$(printf 'did\nundid')" ]
}

@test "cmd whose do-cmd fails is not journaled" {
  run --separate-stderr journal_cmd harden "false" "echo x"
  assert_failure
  [ "$(rows)" = 0 ]
}

@test "undo of one scope leaves other scopes intact" {
  journal_group_add radio dialout
  journal_cmd harden "true" "echo u >> '$SB/h'"
  journal_undo harden
  [ "$(rows radio)" = 1 ]
  [ "$(rows harden)" = 0 ]
  [ -s "$STUB_LOG" ]
  run ! grep -q gpasswd "$STUB_LOG"
}

@test "undo replays newest first" {
  journal_cmd install "true" "echo one >> '$SB/o'"
  journal_cmd install "echo second" "echo two >> '$SB/o'"
  journal_undo install
  [ "$(cat "$SB/o")" = "$(printf 'two\none')" ]
}

@test "a failing undo step stops, keeps its row and older rows, and is re-runnable" {
  journal_group_add install dialout
  journal_cmd install "true" "echo ran >> '$SB/o'"
  journal_cmd install "echo b" "exit 3"
  run --separate-stderr journal_undo install
  assert_failure
  [ ! -e "$SB/o" ]
  [ "$(rows install)" = 3 ]
  # fix the problem: rewrite the failing undo-cmd so it works, then rerun
  sed -i 's/exit 3/true/' "$XX_STATE_DIR/journal.tsv"
  journal_undo install
  [ "$(rows)" = 0 ]
  [ "$(cat "$SB/o")" = ran ]
  grep -q '^gpasswd -d tester dialout$' "$STUB_LOG"
}

@test "partial failure keeps entries already undone removed" {
  export GPASSWD_STUB_FAIL=1
  journal_group_add install dialout
  export GETENT_STUB_LINE="dialout:x:20:tester"
  journal_cmd install "true" "echo ran >> '$SB/o'"
  run --separate-stderr journal_undo install
  assert_failure
  [ "$(cat "$SB/o")" = ran ]
  [ "$(rows install)" = 1 ]
  [ "$(journal_list install | cut -f3)" = group ]
}

@test "paths with spaces survive the TSV round trip" {
  printf 'orig' > "$SB/a b.conf"; printf 'new' > "$SB/s s"
  journal_file_install radio "$SB/s s" "$SB/a b.conf"
  [ "$(journal_list radio | awk -F'\t' '{print NF" "$4}')" = "5 $SB/a b.conf" ]
  journal_undo radio
  [ "$(cat "$SB/a b.conf")" = orig ]
}

@test "tabs and newlines in arguments are rejected loudly" {
  printf 'x' > "$SB/s"
  run --separate-stderr journal_file_install radio "$SB/s" "$SB/a"$'\t'"b"
  assert_failure
  [[ "$stderr" == *"tab"* ]]
  run --separate-stderr journal_cmd radio $'echo a\tb' "true"
  assert_failure
  run --separate-stderr journal_cmd radio $'echo a\nb' "true"
  assert_failure
  [ "$(rows)" = 0 ]
}

@test "unknown scope is rejected" {
  run --separate-stderr journal_group_add bogus dialout
  assert_failure
  run --separate-stderr journal_undo bogus
  assert_failure
}

@test "journal_list filters by scope and undo on empty journal succeeds" {
  run journal_undo radio
  assert_success
  journal_group_add radio dialout
  journal_cmd harden "true" "true"
  [ "$(rows)" = 2 ]
  [ "$(rows radio)" = 1 ]
  [ "$(journal_list radio | cut -f2)" = radio ]
}

@test "awk failure leaves journal.tsv unchanged and returns non-zero" {
  journal_cmd harden "true" "echo u"
  before="$(cat "$XX_STATE_DIR/journal.tsv")"
  mkdir "$BATS_TEST_TMPDIR/failbin"
  printf '#!/bin/sh\nexit 1\n' > "$BATS_TEST_TMPDIR/failbin/awk"
  chmod 755 "$BATS_TEST_TMPDIR/failbin/awk"
  PATH="$BATS_TEST_TMPDIR/failbin:$PATH" run --separate-stderr journal_undo harden
  assert_failure
  [ "$(cat "$XX_STATE_DIR/journal.tsv")" = "$before" ]
  run ls "$XX_STATE_DIR"
  refute_output --partial tmp
}

@test "backslash commands are journaled once and undo removes the row" {
  journal_cmd harden "echo 'a\\.b' >> '$SB/bs'" "echo 'x\\.y' >> '$SB/bs'"
  journal_cmd harden "echo 'a\\.b' >> '$SB/bs'" "echo 'x\\.y' >> '$SB/bs'"
  [ "$(rows harden)" = 1 ]
  journal_undo harden
  [ "$(rows)" = 0 ]
  [ "$(wc -l < "$SB/bs" | tr -d ' ')" = 2 ]
}

@test "group already in the group database (not yet active) is not ours" {
  export GETENT_STUB_LINE="dialout:x:20:other,tester"
  journal_group_add radio dialout
  [ "$(rows)" = 0 ]
  [ -s "$STUB_LOG" ]
  run ! grep -q usermod "$STUB_LOG"
}

@test "file_install refuses a dest owned by another scope" {
  printf 'a' > "$SB/s"
  journal_file_install radio "$SB/s" "$SB/t"
  run --separate-stderr journal_file_install harden "$SB/s" "$SB/t"
  assert_failure
  [[ "$stderr" == *"radio"* ]]
  [ "$(rows harden)" = 0 ]
  [ "$(rows radio)" = 1 ]
}

@test "undo of a group the user already left succeeds" {
  export GPASSWD_STUB_FAIL=1
  journal_group_add radio dialout
  run --separate-stderr journal_undo radio
  assert_success
  [ "$(rows)" = 0 ]
}

@test "failed install leaves no journal row" {
  printf 'orig' > "$SB/t"; printf 'n' > "$SB/s"
  mkdir "$BATS_TEST_TMPDIR/failbin"
  printf '#!/bin/sh\nexit 1\n' > "$BATS_TEST_TMPDIR/failbin/install"
  chmod 755 "$BATS_TEST_TMPDIR/failbin/install"
  PATH="$BATS_TEST_TMPDIR/failbin:$PATH" run --separate-stderr journal_file_install radio "$SB/s" "$SB/t"
  assert_failure
  [ "$(rows)" = 0 ]
  [ "$(cat "$SB/t")" = orig ]
}

@test "file_uninstall restores a pre-existing file and drops its row" {
  printf 'orig' > "$SB/t"
  printf 'new' > "$SB/s"
  journal_file_install install "$SB/s" "$SB/t" 0755
  [ "$(cat "$SB/t")" = new ]
  journal_file_uninstall install "$SB/t"
  [ "$(cat "$SB/t")" = orig ]
  [ "$(rows)" = 0 ]
}

@test "file_uninstall of a file that did not exist before removes it" {
  printf 'new' > "$SB/s"
  journal_file_install install "$SB/s" "$SB/fresh" 0755
  journal_file_uninstall install "$SB/fresh"
  [ ! -e "$SB/fresh" ]
  [ "$(rows)" = 0 ]
}

@test "file_uninstall leaves a file alone that we never installed" {
  printf 'mine' > "$SB/theirs"
  journal_file_uninstall install "$SB/theirs"
  [ "$(cat "$SB/theirs")" = mine ]
}

@test "file_uninstall keeps rows of other scopes and other files" {
  printf 'a' > "$SB/s"
  journal_file_install install "$SB/s" "$SB/one"
  journal_file_install radio "$SB/s" "$SB/two"
  journal_file_uninstall install "$SB/one"
  [ "$(rows radio)" = 1 ]
  [ -f "$SB/two" ]
}

# ---- journal_cmd_uninstall (undo one cmd row, like journal_file_uninstall for files) ----

@test "journal_cmd_uninstall runs that row's undo and drops only that row" {
  journal_cmd radio "echo a >> '$SB/log'" "echo undo-a >> '$SB/log'"
  journal_cmd radio "echo b >> '$SB/log'" "echo undo-b >> '$SB/log'"
  run journal_cmd_uninstall radio "echo a >> '$SB/log'"
  assert_success
  grep -qx 'undo-a' "$SB/log"
  run ! grep -qx 'undo-b' "$SB/log"
  [ "$(rows radio)" = 1 ]
  journal_list radio | grep -qF "echo b"
}

@test "journal_cmd_uninstall: no such row is fine (rc 0, nothing run)" {
  run journal_cmd_uninstall radio "echo never"
  assert_success
  [ "$(rows)" = 0 ]
}

@test "journal_cmd_uninstall: a failing undo keeps the row and returns 1" {
  journal_cmd radio "true" "false"
  run journal_cmd_uninstall radio "true"
  assert_failure
  [ "$(rows radio)" = 1 ]
}

@test "the gps scope is accepted and kept apart from radio" {
  journal_cmd gps "echo g >> '$SB/log'" "echo undo-g >> '$SB/log'"
  journal_cmd radio "echo r >> '$SB/log'" "echo undo-r >> '$SB/log'"
  journal_undo radio
  [ "$(rows gps)" = 1 ]
  run ! grep -qx 'undo-g' "$SB/log"
}

# ---- undo commands that read stdin must not swallow the rest of the list ----

@test "undo: an undo command that reads its stdin does not eat the remaining steps" {
  journal_cmd radio "echo a >> '$SB/log'" "cat > /dev/null; echo undo-a >> '$SB/undo'"
  journal_cmd radio "echo b >> '$SB/log'" "cat > /dev/null; echo undo-b >> '$SB/undo'"
  journal_cmd radio "echo c >> '$SB/log'" "cat > /dev/null; echo undo-c >> '$SB/undo'"
  run journal_undo radio
  [ "$status" -eq 0 ]
  [ "$(cat "$SB/undo")" = "$(printf 'undo-c\nundo-b\nundo-a')" ]
  [ "$(rows radio)" = 0 ]
}

@test "undo: undo commands get no stdin from the caller either" {
  journal_cmd radio "true" "read -r x || x=none; echo \"got:\$x\" >> '$SB/undo'"
  printf 'caller-line\n' | journal_undo radio
  [ "$(cat "$SB/undo")" = "got:none" ]
}

@test "journal_cmd_uninstall: the undo command does not read the caller's stdin" {
  journal_cmd radio "true" "cat > /dev/null; echo undone >> '$SB/undo'"
  out="$(printf 'keep-me\n' | { journal_cmd_uninstall radio "true"; cat; })"
  [ "$out" = keep-me ]
  [ "$(cat "$SB/undo")" = undone ]
}

@test "undo replays every row even when an undo command reads its standard input" {
  local m="$SB/marks"
  journal_cmd harden "true 1" "echo 1 >> '$m'"
  journal_cmd harden "true 2" "echo 2 >> '$m'"
  journal_cmd harden "true 3" "cat >/dev/null; echo 3 >> '$m'"
  journal_undo harden
  [ "$(tr '\n' ' ' < "$m")" = "3 2 1 " ]
  [ "$(rows)" = 0 ]
}

@test "journal_cmd and file_uninstall give their commands no standard input" {
  local m="$SB/seen"
  printf 'leak\n' | journal_cmd harden "cat > '$m'" "true"
  [ ! -s "$m" ]
  printf 'new' > "$SB/src.conf"
  journal_file_install radio "$SB/src.conf" "$SB/t.conf" 0644
  _journal_undo_one() { cat > "$m"; command rm -f "$SB/t.conf"; }
  printf 'leak\n' | journal_file_uninstall radio "$SB/t.conf"
  [ ! -s "$m" ]
}

@test "a member is found in a group database line over 128 KB (pipefail, no SIGPIPE)" {
  { printf 'dialout:x:20:tester'; seq -f ',member%06g' 1 15000 | tr -d '\n'; printf '\n'; } > "$BATS_TEST_TMPDIR/group"
  [ "$(wc -c < "$BATS_TEST_TMPDIR/group")" -gt 131072 ]
  export GETENT_STUB_FILE="$BATS_TEST_TMPDIR/group"
  set -o pipefail   # as every entry point runs
  journal_group_add radio dialout
  [ "$(rows)" = 0 ]
  run ! grep -q usermod "$STUB_LOG"
}

@test "a member is found in a group database line over 128 KB with no room for temp files" {
  { printf 'dialout:x:20:tester'; seq -f ',member%06g' 1 15000 | tr -d '\n'; printf '\n'; } > "$BATS_TEST_TMPDIR/group"
  export GETENT_STUB_FILE="$BATS_TEST_TMPDIR/group"
  # Files capped at 100 KB (SIGXFSZ ignored): a here-string this big cannot get its temp file.
  run -0 bash -c 'trap "" XFSZ; ulimit -f 100; set -Eeuo pipefail
    source "$1/lib/brand.sh"; source "$1/lib/core.sh"; source "$1/lib/journal.sh"
    xx_paths_init; log_init; journal_group_add radio dialout' _ "$REPO_ROOT"
  [ "$(rows)" = 0 ]
  run ! grep -q usermod "$STUB_LOG"
}
