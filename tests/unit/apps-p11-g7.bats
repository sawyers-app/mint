#!/usr/bin/env bats
# Tests for Phase 1.1 group G7: AmRRON's three PGP keys (bundled, pinned by fingerprint,
# imported into GnuPG for Kleopatra/GPA and into PGPony). The OpenTAK Server tests are in
# addons/opentak/tests.
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  load_libs
  export XX_REPO_DIR="$REPO_ROOT"
  xx_paths_init
  log_init
  export USER=tester XX_UI=plain
  # ufw counts as installed (dpkg) for the firewall checks in lib/harden.sh.
  export DPKG_STUB_INSTALLED="ufw"
  export XX_FAIL_FILE="$BATS_TEST_TMPDIR/fail-class"
  export XX_NOTES_FILE="$BATS_TEST_TMPDIR/notes"
  APPS="$REPO_ROOT/apps.sh"
  FX="$REPO_ROOT/tests/fixtures"
  cat_load "$APPS"
  # The gpg stub reports each bundled file's real fingerprint and keeps a keyring.
  export GPG_STUB_FPRS_FILE="$BATS_TEST_TMPDIR/fprs" GPG_STUB_KEYRING="$BATS_TEST_TMPDIR/keyring"
  printf '%s\n' "${_AMRRON_KEYS[@]}" > "$GPG_STUB_FPRS_FILE"
  export XX_PGPONY_BIN="$BATS_TEST_TMPDIR/opt/pgpony/bin/PGPony"
}

notes() { cat "$XX_NOTES_FILE" 2>/dev/null; }

ACTUAL=77F888F3524F00C75FF9F91A8D518D7A50612239
EASTERN=F50815552E08C167A1DE438DA42814D4794AE373
WESTERN=746B4CCADD91BC56B13CBEEC3BE272DAF3511842

# fake_pgpony: a stand-in for PGPony's own command line (`PGPony import <file>`,
# `PGPony list-keys`), with its keyring in a file. PGPONY_FAKE_FAIL=1 makes import fail.
fake_pgpony() {
  mkdir -p "$(dirname "$XX_PGPONY_BIN")"
  cat > "$XX_PGPONY_BIN" <<'EOF'
#!/bin/bash
printf 'pgpony %s\n' "$*" >> "${STUB_LOG:-/dev/null}"
ring="$(dirname "$0")/ring"
case "$1" in
  import)
    [ "${PGPONY_FAKE_FAIL:-}" != 1 ] || { echo "database is locked" >&2; exit 3; }
    awk -v b="$(basename "$2")" '$1 == b { print $2 }' "$GPG_STUB_FPRS_FILE" >> "$ring"
    echo "Import — 1 block: 1 added" ;;
  list-keys)
    [ -s "$ring" ] || { echo "(no keys)"; exit 0; }
    while read -r f; do printf '%s  Ed25519+Cv25519       [pub]  Someone\n' "$f"; done < "$ring" ;;
esac
EOF
  chmod +x "$XX_PGPONY_BIN"
}

# --- AmRRON PGP keys (Sawyer 2026-12-18: copy the three keys, load them in Kleopatra and PGPony) ---

@test "keys: the three AmRRON keys ship in config/pgp-keys, each pinned by its full fingerprint" {
  [ "${#_AMRRON_KEYS[@]}" -eq 3 ]
  [[ " ${_AMRRON_KEYS[*]} " == *" amrron-actual-ecc.asc $ACTUAL "* ]]
  [[ " ${_AMRRON_KEYS[*]} " == *" ga-sc-eastern-actual.asc $EASTERN "* ]]
  [[ " ${_AMRRON_KEYS[*]} " == *" western-actual.asc $WESTERN "* ]]
  local e
  for e in "${_AMRRON_KEYS[@]}"; do
    [ -s "$REPO_ROOT/config/pgp-keys/${e%% *}" ]
    grep -q 'BEGIN PGP PUBLIC KEY BLOCK' "$REPO_ROOT/config/pgp-keys/${e%% *}"
    run -1 grep -q 'PRIVATE KEY' "$REPO_ROOT/config/pgp-keys/${e%% *}"
    grep -q "${e##* }" "$REPO_ROOT/config/pgp-keys/README.md"
  done
  grep -q 'gitlab.com/amrron/setup-scripts' "$REPO_ROOT/config/pgp-keys/README.md"
  # Nothing is downloaded any more: the keys come from this repository.
  [ -z "$(cat_get amrron-keys url)" ]
  [ "$(cat_get amrron-keys easy)" = yes ]
}

@test "keys: install checks every file's fingerprint, imports all three into GnuPG and records them" {
  method_install amrron-keys
  [ "$(grep -c '^gpg --show-keys --with-colons' "$STUB_LOG")" -eq 3 ]
  [ "$(grep -c '^gpg --batch --import ' "$STUB_LOG")" -eq 3 ]
  grep -q "^gpg --batch --import .*config/pgp-keys/western-actual.asc$" "$STUB_LOG"
  run -1 grep -q '^gnupghome' "$STUB_LOG"
  [ "$(sort "$XX_STATE_DIR/pkgs/amrron-keys")" = "$(printf '%s\n' "$ACTUAL" "$WESTERN" "$EASTERN" | sort)" ]
  method_check amrron-keys
}

@test "keys: check fails when any one of the three keys is missing from GnuPG" {
  method_install amrron-keys
  grep -vxF "$EASTERN" "$GPG_STUB_KEYRING" > "$GPG_STUB_KEYRING.new"
  mv "$GPG_STUB_KEYRING.new" "$GPG_STUB_KEYRING"
  run method_check amrron-keys
  [ "$status" -ne 0 ]
}

@test "keys: a bundled file whose fingerprint differs is class checksum and NO key is imported" {
  printf 'western-actual.asc ABCDEFABCDEFABCDEFABCDEFABCDEFABCDEFABCD\n' > "$GPG_STUB_FPRS_FILE.new"
  grep -v '^western' "$GPG_STUB_FPRS_FILE" >> "$GPG_STUB_FPRS_FILE.new"
  mv "$GPG_STUB_FPRS_FILE.new" "$GPG_STUB_FPRS_FILE"
  run method_install amrron-keys
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
  [[ "$output" == *"$WESTERN"* ]]
  run -1 grep -q -- '--import' "$STUB_LOG"
}

@test "keys: a file holding a second key as well is refused" {
  GPG_STUB_FPR2=ABCDEFABCDEFABCDEFABCDEFABCDEFABCDEFABCD run method_install amrron-keys
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
  run -1 grep -q -- '--import' "$STUB_LOG"
}

@test "keys: a key that is not in the keyring after import fails closed (checked again after import)" {
  GPG_STUB_IMPORT_NOOP=1 run method_install amrron-keys
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
  [[ "$output" == *"after"* ]]
  [ ! -s "$XX_STATE_DIR/pkgs/amrron-keys" ]
}

@test "keys: keys you already had are not imported again and never removed by us" {
  printf '%s\n' "$ACTUAL" > "$GPG_STUB_KEYRING"
  method_install amrron-keys
  run -1 grep -q 'import .*amrron-actual-ecc.asc' "$STUB_LOG"
  run -1 grep -qx "$ACTUAL" "$XX_STATE_DIR/pkgs/amrron-keys"
  method_remove amrron-keys
  grep -q "delete-keys $EASTERN" "$STUB_LOG"
  grep -q "delete-keys $WESTERN" "$STUB_LOG"
  run -1 grep -q "delete-keys $ACTUAL" "$STUB_LOG"
  [ "$(cat "$GPG_STUB_KEYRING")" = "$ACTUAL" ]
  [ ! -e "$XX_STATE_DIR/pkgs/amrron-keys" ]
}

@test "keys: G3's old single-key record (AmRRON Actual) is still removed by us" {
  mkdir -p "$XX_STATE_DIR/pkgs"
  printf '%s\n' "$ACTUAL" > "$XX_STATE_DIR/pkgs/amrron-keys"
  printf '%s\n' "$ACTUAL" > "$GPG_STUB_KEYRING"
  method_remove amrron-keys
  grep -q "delete-keys $ACTUAL" "$STUB_LOG"
}

@test "keys: with PGPony installed the keys are imported into PGPony too and checked there" {
  fake_pgpony
  method_install amrron-keys
  [ "$(grep -c "^pgpony import $REPO_ROOT/config/pgp-keys/" "$STUB_LOG")" -eq 3 ]
  grep -q '^pgpony list-keys' "$STUB_LOG"
  method_check amrron-keys
  : > "$(dirname "$XX_PGPONY_BIN")/ring"
  run method_check amrron-keys
  [ "$status" -ne 0 ]
}

@test "keys: a key already in PGPony is not imported into it again" {
  fake_pgpony
  printf '%s\n' "$ACTUAL" > "$(dirname "$XX_PGPONY_BIN")/ring"
  method_install amrron-keys
  run -1 grep -q '^pgpony import .*amrron-actual-ecc.asc' "$STUB_LOG"
  [ "$(grep -c '^pgpony import ' "$STUB_LOG")" -eq 2 ]
}

@test "keys: PGPony refusing the import is class dependency with a close-PGPony fix" {
  fake_pgpony
  PGPONY_FAKE_FAIL=1 run method_install amrron-keys
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = dependency ]
  [[ "$output" == *"Close PGPony"* ]]
  [[ "$output" == *"amrron setup --only amrron-keys"* ]]
}

@test "keys: removing explains that PGPony keeps its copy (PGPony has no delete command)" {
  fake_pgpony
  method_install amrron-keys
  method_remove amrron-keys
  notes | grep -q 'PGPony'
}

@test "keys: Kleopatra and PGPony bring the AmRRON keys with them" {
  [[ " $(cat_get kleopatra deps) " == *" amrron-keys "* ]]
  [[ " $(cat_get pgpony deps) " == *" amrron-keys "* ]]
  [ "$(cat_resolve pgpony | head -n 1)" = amrron-keys ]
}

@test "keys: installing PGPony loads the AmRRON keys into it (pgpony::configure)" {
  fake_pgpony
  pgpony::configure
  [ "$(grep -c '^pgpony import ' "$STUB_LOG")" -eq 3 ]
}

@test "keys: PGPony's row names no 'pgpony' command (its .deb puts none on PATH)" {
  [ "$(cat_get pgpony method)" = deb ]
  [ "$(cat_get pgpony pkg)" = pgpony ]
  [ -z "$(cat_get pgpony bin)" ]
}

@test "keys M7: doctor warns within 90 days of a bundled key's expiry, and flags an expired one" {
  # Western Actual: 1813345200 (2027-06-18).
  sed -i 's/^western-actual\.asc .*/& 1813345200/' "$GPG_STUB_FPRS_FILE"
  grep -q '^western-actual.asc [0-9A-F]* 1813345200$' "$GPG_STUB_FPRS_FILE"
  XX_NOW=$((1813345200 - 200 * 86400)) run amrron-keys::doctor
  [[ "$output" == "ok"* ]]
  XX_NOW=$((1813345200 - 30 * 86400)) run amrron-keys::doctor
  [[ "$output" == "info"*"western-actual.asc"*"2027-06-18"* ]]
  XX_NOW=$((1813345200 + 86400)) run amrron-keys::doctor
  [[ "$output" == "bad"*"western-actual.asc"*"expired"* ]]
  [[ "$output" == *"$XX_PREFIX update"* ]]
}

