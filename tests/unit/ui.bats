#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  load_libs
  export XX_UI=plain
}

@test "plain ui_choose prints the numbered choice" {
  run --separate-stderr ui_choose "Pick" a b c <<< "2"
  assert_success
  assert_output "b"
}

@test "plain ui_choose draws the menu on stderr, not stdout" {
  run --separate-stderr ui_choose "Pick" a b c <<< "1"
  assert_output "a"
  [[ "$stderr" == *"Pick"* ]]
  [[ "$stderr" == *"2) b"* ]]
}

@test "plain ui_choose returns 1 on q" {
  run ui_choose "Pick" a b c <<< "q"
  assert_failure 1
}

@test "plain ui_choose returns 1 on EOF" {
  run ui_choose "Pick" a b c < /dev/null
  assert_failure 1
}

@test "plain ui_choose re-asks after an invalid number" {
  run --separate-stderr ui_choose "Pick" a b c <<< $'9\nx\n3'
  assert_success
  assert_output "c"
  [[ "$stderr" == *"Please enter a number"* ]]
}

@test "plain ui_multi honours preselection on blank input" {
  run --separate-stderr ui_multi "Pick" "a,c" a b c <<< ""
  assert_success
  assert_output $'a\nc'
}

@test "plain ui_multi takes numbers" {
  run --separate-stderr ui_multi "Pick" "" a b c <<< "2 3"
  assert_success
  assert_output $'b\nc'
}

@test "plain ui_multi returns 1 on q" {
  run ui_multi "Pick" "a" a b <<< "q"
  assert_failure 1
}

@test "plain ui_confirm y returns 0, n returns 1" {
  run ui_confirm "Sure?" <<< "y"
  assert_success
  run ui_confirm "Sure?" <<< "n"
  assert_failure 1
}

@test "plain ui_confirm --default-yes: Enter and y return 0, n returns 1, end of input cancels" {
  run --separate-stderr ui_confirm "Sure?" --default-yes <<< ""
  assert_success
  [[ "$stderr" == *"Sure? [Y/n]"* ]]
  run ui_confirm "Sure?" --default-yes <<< "y"
  assert_success
  run ui_confirm "Sure?" --default-yes <<< "n"
  assert_failure 1
  run ui_confirm "Sure?" --default-yes < /dev/null
  assert_failure 1
}

@test "gum backend: ui_confirm without --default-yes defaults to No (--default=false)" {
  XX_UI=gum run ui_confirm "Sure?"
  assert_success
  grep -qx 'gum confirm --default=false Sure?' "$STUB_LOG"
}

@test "gum backend: ui_confirm --default-yes passes --default=true to gum confirm" {
  XX_UI=gum run ui_confirm "Sure?" --default-yes
  assert_success
  grep -qx 'gum confirm --default=true Sure?' "$STUB_LOG"
}

@test "plain ui_input returns typed text, default on blank" {
  run --separate-stderr ui_input "Call" <<< "W1AW"
  assert_output "W1AW"
  run --separate-stderr ui_input "Call" "N0CALL" <<< ""
  assert_output "N0CALL"
}

@test "plain ui_input --password does not echo the typed value" {
  run --separate-stderr ui_input "Token" "" --password <<< "s3cretvalue"
  assert_success
  assert_output "s3cretvalue"
  [[ "$stderr" != *"s3cretvalue"* ]]
}

@test "ui_spin returns the command's exit code and shows its failure" {
  run --separate-stderr ui_spin "Working" bash -c 'echo boom >&2; exit 7'
  assert_failure 7
  [[ "$stderr" == *"boom"* ]]
  [[ "$stderr" == *"Working"* ]]
  run ui_spin "Working" true
  assert_success
}

@test "ui_spin can run a shell function in the plain backend" {
  f() { echo ran; return 3; }
  run ui_spin "Fn" f
  assert_failure 3
  [[ "$output" == *"ran"* ]]
}

@test "status glyphs" {
  run ui_ok "done";   assert_output --partial "✓ done"
  run ui_skip "skip"; assert_output --partial "↷ skip"
  run --separate-stderr ui_fail "bad"; [[ "$stderr" == *"✗ bad"* ]]; [ -z "$output" ]
  run ui_note "fyi";  assert_output --partial "• fyi"
}

@test "ui_header shows brand name and version" {
  run ui_header "Setup"
  assert_output --partial "Setup"
  assert_output --partial "$XX_NAME"
  assert_output --partial "$XX_VERSION"
}

@test "ui_table plain prints aligned columns" {
  printf 'a\tbbb\ncc\td\n' > "$BATS_TEST_TMPDIR/t.tsv"
  run ui_table "$BATS_TEST_TMPDIR/t.tsv"
  assert_success
  assert_output --partial "bbb"
  [[ "$output" != *$'\t'* ]]
}

@test "gum backend: ui_choose passes header and options" {
  export XX_UI=gum GUM_STUB_OUT=b
  run ui_choose "Pick" a b c
  assert_success
  assert_output "b"
  grep -q 'gum choose .*--header Pick' "$STUB_LOG"
}

@test "gum backend: ui_multi uses --no-limit and --selected" {
  export XX_UI=gum GUM_STUB_OUT=$'a\nc'
  run ui_multi "Pick" "a,c" a b c
  assert_success
  assert_output $'a\nc'
  grep -q 'gum choose --no-limit .*--selected a,c' "$STUB_LOG"
}

@test "gum backend: Esc (130) makes ui_choose return 1 under set -e" {
  export XX_UI=gum GUM_STUB_ESC=1
  run bash -Eeuo pipefail -c '
    source "$REPO_ROOT/lib/ui.sh"
    r=0; ui_choose "Pick" a b || r=$?
    echo "survived rc=$r"'
  assert_success
  assert_output "survived rc=1"
}

@test "gum backend: Esc on ui_confirm and ui_input returns 1" {
  export XX_UI=gum GUM_STUB_ESC=1
  run ui_confirm "Sure?"
  assert_failure 1
  run ui_input "Name"
  assert_failure 1
}

@test "gum backend: ui_input --password passes --password" {
  export XX_UI=gum GUM_STUB_OUT=pw
  run ui_input "Token" "" --password
  assert_output "pw"
  grep -q 'gum input .*--password' "$STUB_LOG"
}

@test "gum backend: ui_spin returns the command's exit code" {
  export XX_UI=gum
  run ui_spin "Working" bash -c 'exit 5'
  assert_failure 5
  # same live display as plain (gum has no progress bar): gum spin is not used
  run -1 grep -q 'gum spin' "$STUB_LOG"
}

@test "non-TTY stdin forces plain even when gum exists and XX_UI is unset" {
  unset XX_UI
  run --separate-stderr ui_choose "Pick" a b c <<< "3"
  assert_output "c"
  run -1 grep -q 'gum choose' "$STUB_LOG"
}

@test "colour: accent ANSI emitted on every glyph when forced" {
  export XX_FORCE_COLOR=1
  run ui_ok "done"
  assert_output $'\033[38;2;255;140;0m✓\033[0m done'
  run --separate-stderr ui_fail "bad"
  [[ "$stderr" == $'\033[38;2;255;140;0m✗\033[0m bad' ]]
}

@test "colour: none when not a TTY and not forced" {
  unset XX_FORCE_COLOR
  run ui_ok "done"
  assert_output "✓ done"
  [[ "$output" != *$'\033'* ]]
}

@test "colour: NO_COLOR wins over force" {
  export XX_FORCE_COLOR=1 NO_COLOR=1
  run ui_note "x"
  assert_output "• x"
}

@test "invalid XX_ACCENT falls back to amber instead of aborting" {
  run bash -Eeuo pipefail -c '
    export XX_ACCENT=nonsense XX_FORCE_COLOR=1
    source "$REPO_ROOT/lib/ui.sh"
    ui_ok hi; echo "$XX_ACCENT"'
  assert_success
  assert_output $'\033[38;2;255;140;0m✓\033[0m hi\n#FF8C00'
}

@test "gum backend: unexpected gum exit (2) is an error, not a cancel" {
  export XX_UI=gum
  GUM_STUB_FAIL=2 run --separate-stderr ui_choose "Pick" a b
  assert_failure 2
  [[ "$stderr" == *"gum choose failed (exit 2)"* ]]
  GUM_STUB_RC=2 run --separate-stderr ui_confirm "Sure?"
  assert_failure 2
  [[ "$stderr" == *"gum confirm failed (exit 2)"* ]]
  GUM_STUB_RC=1 run ui_confirm "Sure?"
  assert_failure 1
}

@test "gum backend: ui_spin runs a shell function and returns its exit code" {
  export XX_UI=gum
  f() { return 7; }
  run --separate-stderr ui_spin "Fn" f
  assert_failure 7
  [[ "$stderr" == *"✗ Fn (exit 7)"* ]]
  run -1 grep -q 'gum spin' "$STUB_LOG"
  g() { echo hello; }
  run ui_spin "Fn" g
  assert_success
  [[ "$output" == *hello* ]]
}

@test "I3: ui_note also saves the note for the summary when XX_NOTES_FILE is set" {
  unset XX_NOTES_FILE
  run ui_note "not saved"
  assert_output --partial "• not saved"
  [ ! -e "$BATS_TEST_TMPDIR/notes" ]
  export XX_NOTES_FILE="$BATS_TEST_TMPDIR/notes"
  run ui_note "Log out and back in once."
  assert_output --partial "• Log out and back in once."
  [ "$(cat "$XX_NOTES_FILE")" = "Log out and back in once." ]
}

@test "ui_confirm --yes-ok: yes without asking under XX_YES=1, else asks as usual" {
  XX_YES=1 run -0 --separate-stderr ui_confirm "Sure?" --yes-ok < /dev/null
  [ -z "$stderr" ]
  run -1 ui_confirm "Sure?" --yes-ok <<< "n"
  XX_YES=1 run -1 ui_confirm "Sure?" <<< "n"
}

@test "ui_confirm --cancel-2: end of input, Esc and a gum failure return 2 (no gum error); no is still 1" {
  run -2 --separate-stderr ui_confirm "Sure?" --default-yes --cancel-2 < /dev/null
  run -0 ui_confirm "Sure?" --default-yes --cancel-2 <<< ""
  run -1 ui_confirm "Sure?" --default-yes --cancel-2 <<< "n"
  GUM_STUB_ESC=1 XX_UI=gum run -2 ui_confirm "Sure?" --default-yes --cancel-2
  GUM_STUB_RC=1 XX_UI=gum run -1 ui_confirm "Sure?" --default-yes --cancel-2
  GUM_STUB_RC=2 XX_UI=gum run -2 --separate-stderr ui_confirm "Sure?" --default-yes --cancel-2
  [ -z "$stderr" ]
  grep -q -- '--default=true' "$STUB_LOG"
}
