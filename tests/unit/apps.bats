#!/usr/bin/env bats
# Tests for the real catalog, apps.sh (radio apps, part A).
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  source "$REPO_ROOT/lib/ui.sh"
  source "$REPO_ROOT/lib/state.sh"
  source "$REPO_ROOT/lib/journal.sh"
  source "$REPO_ROOT/lib/download.sh"
  source "$REPO_ROOT/lib/catalog.sh"
  source "$REPO_ROOT/lib/methods.sh"
  xx_paths_init
  log_init
  export USER=tester XX_UI=plain
  export XX_OPT_DIR="$BATS_TEST_TMPDIR/opt"
  export XX_STOW_TARGET="$BATS_TEST_TMPDIR/usr-local"
  export XX_FAIL_FILE="$BATS_TEST_TMPDIR/fail-class"
  APPS="$REPO_ROOT/apps.sh"
  FX="$REPO_ROOT/tests/fixtures"
  cat_load "$APPS"
}

# ids from the task brief (part A), including the ones with overrides
PART_A_IDS="hamlib fldigi flrig flmsg flamp flwrap amrron-forms flmsgviewer js8call js8call-improved commstat commstatone wsjtx pat ardopcf findardop arim garim varim qttermtcp mercury modem73 data2g ragtime direwolf yaac sdrpp chirp qdmr voacapl pythonprop reticulum nomadnet meshchatx gps"

@test "cat_lint passes on apps.sh (partial: Task 12 adds the other platforms)" {
  XX_LINT_PARTIAL=yes run cat_lint
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "every app from the Task 11 table is in the catalog" {
  local id missing=""
  for id in $PART_A_IDS; do
    cat_get "$id" name >/dev/null 2>&1 || missing="$missing $id"
  done
  [ -z "$missing" ]
}

@test "every app has a '# source:' comment on the line right above its app call" {
  local id prev bad=""
  for id in $(cat_ids); do
    prev="$(grep -B1 "^app $id " "$APPS" | head -n 1)"
    case "$prev" in
      "# source: http"*) ;;
      *) bad="$bad $id" ;;
    esac
  done
  [ -z "$bad" ] || { echo "no source comment: $bad"; false; }
}

@test "every deb, appimage, tarball and source app has a source comment (explicit)" {
  local m id prev
  for m in deb appimage tarball source; do
    for id in $(cat_ids_where method "$m"); do
      prev="$(grep -B1 "^app $id " "$APPS" | head -n 1)"
      [[ "$prev" == "# source: "* ]] || { echo "$id ($m) has no source comment"; false; }
    done
  done
}

@test "every platform except sdr, messaging, email and fileshare already has an easy app" {
  local p ids id found
  for p in $CAT_VALID_PLATFORMS; do
    case "$p" in none|sdr|messaging|email|fileshare) continue ;; esac
    found=""
    for id in $(cat_ids_where platform "$p"); do
      [ "$(cat_get "$id" easy)" = yes ] && found="$id"
    done
    [ -n "$found" ] || { echo "platform $p has no easy app"; false; }
  done
}

@test "sdr already has SDR++ as an easy app" {
  [ "$(cat_get sdrpp platform)" = sdr ]
  [ "$(cat_get sdrpp easy)" = yes ]
}

@test "cat_resolve fldigi lists hamlib before fldigi" {
  run cat_resolve fldigi
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = hamlib ]
  [ "${lines[1]}" = fldigi ]
}

@test "flrig and mercury also build on top of hamlib" {
  run cat_resolve flrig
  [ "${lines[0]}" = hamlib ]
  run cat_resolve mercury
  [ "${lines[0]}" = hamlib ]
}

@test "every category has a plain-English description" {
  local c
  for c in $CAT_VALID_CATS; do
    run cat_desc "$c"
    [ "$status" -eq 0 ]
    [ -n "$output" ]
  done
}

@test "every pinned download has a real 64-character sha256 (only SDR++ floats)" {
  local id s
  for id in $(cat_ids); do
    s="$(cat_get "$id" sha256)"
    [ -n "$s" ] || continue
    if [ "$s" = float ]; then
      [ "$id" = sdrpp ] || { echo "$id floats"; false; }
    else
      [[ "$s" =~ ^[0-9a-f]{64}$ ]] || { echo "$id sha256 malformed"; false; }
    fi
  done
}

@test "every source app has a build string that honours PREFIX and DESTDIR" {
  local id b
  for id in $(cat_ids_where method source); do
    b="$(cat_get "$id" build)"
    [[ "$b" == *'$DESTDIR'* ]] || { echo "$id build never uses DESTDIR"; false; }
    [[ "$b" == *'$PREFIX'* || "$b" == *'prefix=$PREFIX'* ]] || { echo "$id build never uses PREFIX"; false; }
  done
}

@test "fldigi, flrig and mercury build against our Hamlib in /usr/local" {
  local id
  for id in fldigi flrig mercury; do
    [[ "$(cat_get "$id" build)" == *PKG_CONFIG_PATH=/usr/local/lib/pkgconfig* ]]
  done
}

@test "every deb app names its package (ruling R2)" {
  local id
  for id in $(cat_ids_where method deb); do
    [ -n "$(cat_get "$id" pkg)" ] || { echo "$id has no pkg"; false; }
  done
}

@test "apps with their own install step also define a check" {
  local id
  for id in amrron-forms flmsgviewer commstat commstatone ardopcf findardop qttermtcp ragtime yaac; do
    cat_has_fn "$id" install
    cat_has_fn "$id" check
  done
}

@test "fldigi, js8call, wsjtx, pat and direwolf override only the check" {
  local id
  for id in fldigi js8call wsjtx pat direwolf; do
    cat_has_fn "$id" check
    ! cat_has_fn "$id" install
    ! cat_has_fn "$id" configure
  done
}

@test "special cases from the brief: varim note, qttermtcp i386, js8call-improved conflict note" {
  [ "$(cat_get varim note)" = "needs VARA (xx-vara)" ]
  [ -z "$(cat_get varim deps)" ]
  [ "$(cat_get qttermtcp i386)" = yes ]
  [ "$(cat_get qttermtcp easy)" = no ]
  [ "$(cat_get js8call-improved easy)" = no ]
  [[ "$(cat_get js8call-improved note)" == *"OR JS8Call"* ]]
  [ "$(cat_get sdrpp allow_float)" = yes ]
  [ "$(cat_get data2g platform)" = hf-data ]
  [ "$(cat_get ragtime platform)" = hf-data ]
}

@test "no download is piped into a shell and no || true is used in apps.sh" {
  run grep -nE 'curl[^|]*\|[[:space:]]*(ba)?sh|wget[^|]*\|[[:space:]]*(ba)?sh|\|\|[[:space:]]*true' "$APPS"
  [ "$status" -ne 0 ]
}

@test "every URL in the catalog is https" {
  local id u
  for id in $(cat_ids); do
    u="$(cat_get "$id" url)"
    [ -z "$u" ] || [[ "$u" == https://* ]] || { echo "$id url is not https"; false; }
  done
}

# --- behaviour of the overrides, with fixtures instead of the network ---------

# patch_fixture <id> <fixture file>: point an app's pinned sha256 at a fixture.
patch_fixture() {
  CAT_DATA["$1|sha256"]="$(sha256sum "$FX/$2" | cut -d' ' -f1)"
}

@test "amrron-forms installs the forms into ~/.nbems/CUSTOM and check/remove work" {
  CAT_DATA["amrron-forms|url"]="https://example.test/forms-fixture.zip"
  patch_fixture amrron-forms forms-fixture.zip
  run method_check amrron-forms
  [ "$status" -ne 0 ]
  method_install amrron-forms
  [ -f "$HOME/.nbems/CUSTOM/amrron_statrep_V5.1.html" ]
  method_check amrron-forms
  method_remove amrron-forms
  [ ! -e "$HOME/.nbems/CUSTOM/amrron_statrep_V5.1.html" ]
}

@test "amrron-forms with a wrong checksum fails with class checksum and installs nothing" {
  CAT_DATA["amrron-forms|url"]="https://example.test/forms-fixture.zip"
  CAT_DATA["amrron-forms|sha256"]="$(printf '0%.0s' {1..64})"
  run method_install amrron-forms
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
  [ ! -d "$HOME/.nbems/CUSTOM" ]
}

@test "ardopcf installs one program file into bin/ and journals it" {
  CAT_DATA["ardopcf|url"]="https://example.test/ardopcf-fixture"
  patch_fixture ardopcf ardopcf-fixture
  method_install ardopcf
  [ -x "$XX_STOW_TARGET/bin/ardopcf" ]
  method_check ardopcf
  journal_list install | grep -q "$XX_STOW_TARGET/bin/ardopcf"
}

@test "meshchatx backs up an existing ~/.reticulum-meshchat before installing" {
  mkdir -p "$HOME/.reticulum-meshchat"
  echo data > "$HOME/.reticulum-meshchat/db"
  m_deb_install() { echo "deb-install-ran $1" > "$BATS_TEST_TMPDIR/deb-ran"; }
  meshchatx::install
  local bak
  bak="$(ls -d "$HOME"/.reticulum-meshchat.backup-* | head -n 1)"
  [ "$(cat "$bak/db")" = data ]
  [ "$(cat "$BATS_TEST_TMPDIR/deb-ran")" = "deb-install-ran meshchatx" ]
}

@test "meshchatx installs without a backup when there is no old data" {
  m_deb_install() { :; }
  meshchatx::install
  run ls -d "$HOME"/.reticulum-meshchat.backup-*
  [ "$status" -ne 0 ]
}

@test "voacapl::configure runs makeitshfbc once and never overwrites ~/itshfbc" {
  makeitshfbc() { mkdir -p "$HOME/itshfbc"; echo ran >> "$BATS_TEST_TMPDIR/mk"; }
  export -f makeitshfbc
  run_logged() { "$@"; }
  voacapl::configure
  voacapl::configure
  [ "$(wc -l < "$BATS_TEST_TMPDIR/mk" | tr -d ' ')" = 1 ]
}

@test "a launcher written for a Python app runs the venv python inside the app folder" {
  _apps_write_launcher demo "$BATS_TEST_TMPDIR/app dir" /bin/echo hello world
  local l="$HOME/.local/bin/demo"
  [ -x "$l" ]
  mkdir -p "$BATS_TEST_TMPDIR/app dir"
  run "$l" extra
  [ "$status" -eq 0 ]
  [ "$output" = "hello world extra" ]
}
