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
  unset XX_REPO_DIR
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
  [ "$(cat_get varim note)" = "needs VARA (amrron vara)" ]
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

# --- fix round 1 -----------------------------------------------------------------

@test "Hamlib is private: only bin/ is linked into /usr/local, the library stays in /opt" {
  [ "$(cat_get hamlib stow_only)" = bin ]
  local v b id
  v="$(cat_get hamlib ver)"
  for id in fldigi flrig mercury; do
    b="$(cat_get "$id" build)"
    [[ "$b" == *"PKG_CONFIG_PATH=/opt/hamlib-$v/lib/pkgconfig"* ]] || { echo "$id: PKG_CONFIG_PATH"; false; }
    [[ "$b" == *"-Wl,-rpath,/opt/hamlib-$v/lib"* ]] || { echo "$id: rpath"; false; }
    [[ "$b" != *"/usr/local/lib/pkgconfig"* ]] || { echo "$id still uses /usr/local pkgconfig"; false; }
  done
}

@test "chirp stays apt and its note points to the official CHIRP-next page" {
  [ "$(cat_get chirp method)" = apt ]
  [[ "$(cat_get chirp note)" == *"February 2024"* ]]
  [[ "$(cat_get chirp note)" == *"chirpmyradio.com/projects/chirp/wiki/ChirpOnLinux"* ]]
}

@test "known-container-gaps.txt lists each app once, as '<id> | <reason>'" {
  local f="$REPO_ROOT/tests/integration/known-container-gaps.txt" ids line
  ids="$(grep -v '^#' "$f" | grep -v '^[[:space:]]*$' | cut -d'|' -f1 | tr -d ' ')"
  [ -z "$(printf '%s\n' "$ids" | sort | uniq -d)" ]
  while IFS= read -r line; do
    [[ "$line" =~ ^[a-z0-9-]+\ \|\ .+ ]] || { echo "bad line: $line"; false; }
  done < <(grep -v '^#' "$f" | grep -v '^[[:space:]]*$')
  for id in $ids; do cat_get "$id" name >/dev/null; done
}

@test "CommStat and CommStat One use hash-locked requirement files" {
  local n f
  for n in commstat commstatone; do
    f="$REPO_ROOT/requirements/$n.txt"
    [ -s "$f" ]
    # every pinned line carries at least one hash
    run awk '/^[A-Za-z0-9_.-]+==/ { if ($0 !~ /--hash=sha256:/ && $0 !~ /\\$/) bad++ } END { exit bad > 0 }' "$f"
    [ "$status" -eq 0 ]
    [ "$(grep -c -- '--hash=sha256:' "$f")" -ge 10 ]
  done
  grep -q '^pyenchant==' "$REPO_ROOT/requirements/commstat.txt"
  grep -q '^numpy==2\.3' "$REPO_ROOT/requirements/commstatone.txt"
}

@test "the Python overrides install only from the lock files, with hashes required" {
  grep -q -- '--require-hashes' "$APPS"
  grep -q -- '--only-binary=:all:' "$APPS"
  grep -q -- '--no-deps -r "\$lock"' "$APPS"
  # the only pip call in the catalog is the locked one
  [ "$(grep -c '"\$venv/bin/python" -m pip install' "$APPS")" = 1 ]
  run grep -nE "_apps_pip (commstat|commstatone)" "$APPS"
  [ "$status" -ne 0 ]
}

@test "app data and venvs live beside the checkout, not inside it" {
  [ "$(_apps_data_dir)" = "$XX_DATA_DIR" ]
  [[ "$XX_REPO_DIR" == "$XX_DATA_DIR/src" ]]
}

# remove hooks go through the journal (they must restore a user's own file)

@test "ardopcf remove puts back the user's own binary" {
  mkdir -p "$XX_STOW_TARGET/bin"
  printf 'users-own' > "$XX_STOW_TARGET/bin/ardopcf"
  CAT_DATA["ardopcf|url"]="https://example.test/ardopcf-fixture"
  patch_fixture ardopcf ardopcf-fixture
  method_install ardopcf
  [ "$(cat "$XX_STOW_TARGET/bin/ardopcf")" != users-own ]
  method_remove ardopcf
  [ "$(cat "$XX_STOW_TARGET/bin/ardopcf")" = users-own ]
  [ "$(journal_list install | wc -l | tr -d ' ')" = 0 ]
}

@test "ardopcf remove deletes the file when it was not there before" {
  CAT_DATA["ardopcf|url"]="https://example.test/ardopcf-fixture"
  patch_fixture ardopcf ardopcf-fixture
  method_install ardopcf
  method_remove ardopcf
  [ ! -e "$XX_STOW_TARGET/bin/ardopcf" ]
}

@test "findardop remove restores both pre-existing scripts" {
  mkdir -p "$XX_STOW_TARGET/bin"
  printf 'mine1' > "$XX_STOW_TARGET/bin/findardop"
  printf 'mine2' > "$XX_STOW_TARGET/bin/getardoplist"
  CAT_DATA["findardop|url"]="https://example.test/findardop-fixture"
  patch_fixture findardop findardop-fixture
  _GETARDOPLIST_URL="https://example.test/getardoplist-fixture"
  _GETARDOPLIST_SHA="$(sha256sum "$FX/getardoplist-fixture" | cut -d' ' -f1)"
  method_install findardop
  method_check findardop
  method_remove findardop
  [ "$(cat "$XX_STOW_TARGET/bin/findardop")" = mine1 ]
  [ "$(cat "$XX_STOW_TARGET/bin/getardoplist")" = mine2 ]
  [ "$(journal_list install | wc -l | tr -d ' ')" = 0 ]
}

@test "qttermtcp remove restores a pre-existing QtTermTCP" {
  mkdir -p "$XX_STOW_TARGET/bin"
  printf 'mine' > "$XX_STOW_TARGET/bin/QtTermTCP"
  CAT_DATA["qttermtcp|url"]="https://example.test/qttermtcp-fixture"
  patch_fixture qttermtcp qttermtcp-fixture
  method_install qttermtcp
  method_remove qttermtcp
  [ "$(cat "$XX_STOW_TARGET/bin/QtTermTCP")" = mine ]
}

# _apps_git_pin

@test "git pin: the exact commit is fetched and .git is removed" {
  local repo="$BATS_TEST_TMPDIR/repo" c
  git init -q "$repo"
  echo one > "$repo/f"
  git -C "$repo" add f
  git -C "$repo" -c user.email=t@t -c user.name=t commit -q -m one
  c="$(git -C "$repo" rev-parse HEAD)"
  _apps_git_pin "file://$repo" "$c" "$BATS_TEST_TMPDIR/out"
  [ "$(cat "$BATS_TEST_TMPDIR/out/f")" = one ]
  [ ! -e "$BATS_TEST_TMPDIR/out/.git" ]
}

@test "git pin: a commit id that does not match exactly is class checksum" {
  local repo="$BATS_TEST_TMPDIR/repo" c
  git init -q "$repo"
  echo one > "$repo/f"
  git -C "$repo" add f
  git -C "$repo" -c user.email=t@t -c user.name=t commit -q -m one
  c="$(git -C "$repo" rev-parse HEAD)"
  run _apps_git_pin "file://$repo" "$(printf '%s' "$c" | tr a-f A-F)" "$BATS_TEST_TMPDIR/out"
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
}

@test "git pin: a commit the server does not have is class network" {
  local repo="$BATS_TEST_TMPDIR/repo"
  git init -q "$repo"
  echo one > "$repo/f"
  git -C "$repo" add f
  git -C "$repo" -c user.email=t@t -c user.name=t commit -q -m one
  run _apps_git_pin "file://$repo" 0123456789abcdef0123456789abcdef01234567 "$BATS_TEST_TMPDIR/out"
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = network ]
}

# ragtime

@test "ragtime installs the AppImage found inside the zip" {
  CAT_DATA["ragtime|url"]="https://example.test/ragtime-fixture.zip"
  patch_fixture ragtime ragtime-fixture.zip
  method_install ragtime
  [ -x "$HOME/Applications/Ragtime.AppImage" ]
  method_check ragtime
}

@test "ragtime: a zip without an AppImage fails with class dependency" {
  CAT_DATA["ragtime|url"]="https://example.test/ragtime-noimage.zip"
  patch_fixture ragtime ragtime-noimage.zip
  run method_install ragtime
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = dependency ]
  [ ! -e "$HOME/Applications/Ragtime.AppImage" ]
}

# launchers and upgrades

@test "launcher quoting is POSIX-safe for single quotes and spaces" {
  _apps_write_launcher demo "$BATS_TEST_TMPDIR/it's a dir" /bin/echo "a b" "it's"
  mkdir -p "$BATS_TEST_TMPDIR/it's a dir"
  run "$HOME/.local/bin/demo"
  [ "$status" -eq 0 ]
  [ "$output" = "a b it's" ]
  run grep -c 'printf\|%q' "$HOME/.local/bin/demo"
  [ "$output" = 0 ]
}

@test "upgrading a copied app overwrites code but keeps the database and settings" {
  local src="$BATS_TEST_TMPDIR/src" dst="$BATS_TEST_TMPDIR/dst"
  mkdir -p "$src" "$dst"
  echo newcode > "$src/app.py"; echo freshdb > "$src/traffic.db3"; echo freshcfg > "$src/config.ini"
  echo oldcode > "$dst/app.py"; echo userdb > "$dst/traffic.db3"; echo usercfg > "$dst/config.ini"
  _apps_copy_keep "$src" "$dst" traffic.db3 config.ini
  [ "$(cat "$dst/app.py")" = newcode ]
  [ "$(cat "$dst/traffic.db3")" = userdb ]
  [ "$(cat "$dst/config.ini")" = usercfg ]
}

@test "a first install of a copied app still gets the shipped database and settings" {
  local src="$BATS_TEST_TMPDIR/src" dst="$BATS_TEST_TMPDIR/dst"
  mkdir -p "$src"
  echo freshdb > "$src/traffic.db3"; echo code > "$src/app.py"
  _apps_copy_keep "$src" "$dst" traffic.db3 config.ini
  [ "$(cat "$dst/traffic.db3")" = freshdb ]
  [ "$(cat "$dst/app.py")" = code ]
}
