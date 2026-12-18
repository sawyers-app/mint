#!/usr/bin/env bats
# amrron keygen: one-time pads and random keys (Phase 1.1 item 28).
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_REPO_DIR="$REPO_ROOT" XX_UI=plain
  mkdir -p "$HOME/Documents"
  D="$REPO_ROOT/bin/dispatch"
}

@test "keygen otp: 10 pages of 10 rows x 5 groups of 5 digits, serial + page numbers, conversion table, mode 600" {
  run "$D" keygen otp
  [ "$status" -eq 0 ]
  f="$(ls "$HOME"/Documents/otp-*.txt)"
  [ "$(stat -c %a "$f")" = 600 ]
  serial="$(basename "$f" .txt)"; serial="${serial#otp-}"
  [[ "$serial" =~ ^[0-9]{5}$ ]]
  [ "$(grep -cE '^[0-9]{5}( {2}[0-9]{5}){4}$' "$f")" -eq 100 ]
  [ "$(grep -cE "^$serial +[0-9]+/10\$" "$f")" -eq 10 ]
  grep -qE "^$serial +10/10\$" "$f"
  grep -q 'Conversion Table' "$f"
  grep -q 'REQ-98' "$f"
  assert_output --partial "$f"
  assert_output --partial "once"
  assert_output --partial "secret"
}

@test "keygen otp: no two pads alike and digits look random" {
  "$D" keygen otp --out "$BATS_TEST_TMPDIR/a.txt"
  "$D" keygen otp --out "$BATS_TEST_TMPDIR/b.txt"
  run cmp -s <(grep -E '^[0-9]{5}( {2}[0-9]{5}){4}$' "$BATS_TEST_TMPDIR/a.txt") <(grep -E '^[0-9]{5}( {2}[0-9]{5}){4}$' "$BATS_TEST_TMPDIR/b.txt")
  [ "$status" -ne 0 ]
  # every digit 0-9 appears in 2500 random digits
  digits="$(grep -E '^[0-9]{5}( {2}[0-9]{5}){4}$' "$BATS_TEST_TMPDIR/a.txt" | tr -dc '0-9')"
  [ "${#digits}" -eq 2500 ]
  for d in 0 1 2 3 4 5 6 7 8 9; do [[ "$digits" == *"$d"* ]]; done
}

@test "keygen otp --pages 3 --out -: prints to the screen only" {
  run "$D" keygen otp --pages 3 --out -
  [ "$status" -eq 0 ]
  [ "$(printf '%s\n' "$output" | grep -cE '^[0-9]{5}( {2}[0-9]{5}){4}$')" -eq 30 ]
  [ -z "$(ls "$HOME/Documents")" ]
}

@test "keygen aes: 64-hex-digit (256-bit) keys, numbered, mode 600" {
  run "$D" keygen aes --count 4 --out "$BATS_TEST_TMPDIR/k.txt"
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$BATS_TEST_TMPDIR/k.txt")" = 600 ]
  [ "$(grep -cE '^AES-256 key [1-4] [0-9]{8}T[0-9]{6}Z: [0-9a-f]{64}$' "$BATS_TEST_TMPDIR/k.txt")" -eq 4 ]
  [ "$(grep -oE '[0-9a-f]{64}$' "$BATS_TEST_TMPDIR/k.txt" | sort -u | wc -l)" -eq 4 ]
}

@test "keygen arc4: 10-hex-digit keys like AmRRON's, with a weak-cipher warning" {
  run "$D" keygen arc4 --out "$BATS_TEST_TMPDIR/r.txt"
  [ "$status" -eq 0 ]
  [ "$(grep -cE '^ARC4 key ([1-9]|10): [0-9a-f]{10}$' "$BATS_TEST_TMPDIR/r.txt")" -eq 10 ]
  assert_output --partial "weak"
}

@test "keygen: never uses sudo" {
  "$D" keygen otp --out "$BATS_TEST_TMPDIR/a.txt"
  "$D" keygen aes --out "$BATS_TEST_TMPDIR/b.txt"
  "$D" keygen arc4 --out "$BATS_TEST_TMPDIR/c.txt"
  run -1 grep -q '^sudo' "$STUB_LOG"
}

@test "keygen: refuses to overwrite an existing file" {
  printf 'old\n' > "$BATS_TEST_TMPDIR/k.txt"
  run "$D" keygen aes --out "$BATS_TEST_TMPDIR/k.txt"
  [ "$status" -eq 1 ]
  assert_output --partial "already exists"
  [ "$(cat "$BATS_TEST_TMPDIR/k.txt")" = old ]
}

@test "keygen: bad counts, unknown kinds and options exit 2" {
  run -2 "$D" keygen otp --pages 0
  run -2 "$D" keygen otp --pages 101
  run -2 "$D" keygen aes --count x
  run -2 "$D" keygen bogus
  run -2 "$D" keygen otp --bogus
  run -2 "$D" keygen otp --out
}

@test "keygen: an unreadable random source fails with a fix and leaves no file" {
  XX_RANDOM_SOURCE="$BATS_TEST_TMPDIR/none" run "$D" keygen aes --out "$BATS_TEST_TMPDIR/k.txt"
  [ "$status" -eq 1 ]
  assert_output --partial "Fix"
  [ ! -e "$BATS_TEST_TMPDIR/k.txt" ]
}

@test "keygen with no kind asks which one" {
  run "$D" keygen <<< "3"
  [ "$status" -eq 0 ]
  ls "$HOME"/Documents/arc4-keys-*.txt
}

@test "keygen: no Documents folder means the home folder" {
  rmdir "$HOME/Documents"
  "$D" keygen aes
  ls "$HOME"/aes256-keys-*.txt
}

@test "cmd/keygen.sh: summary line and help" {
  [[ "$(sed -n 2p "$REPO_ROOT/cmd/keygen.sh")" == "# summary: "[A-Z]* ]]
  run "$D" keygen --help
  [ "$status" -eq 0 ]
  assert_output --partial "otp"
  assert_output --partial "aes"
  assert_output --partial "arc4"
}

@test "keygen: a random source that reads as empty fails instead of looping" {
  : > "$BATS_TEST_TMPDIR/empty"
  XX_RANDOM_SOURCE="$BATS_TEST_TMPDIR/empty" run timeout 20 "$D" keygen otp --out "$BATS_TEST_TMPDIR/p.txt"
  [ "$status" -eq 1 ]
  assert_output --partial "Fix"
  [ ! -e "$BATS_TEST_TMPDIR/p.txt" ]
}
