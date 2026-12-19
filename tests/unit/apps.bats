#!/usr/bin/env bats
# Tests for the real catalog, apps.sh (part A: radio apps; part B: comms, security, utilities, desktop).
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  load_libs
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

@test "cat_lint passes strictly on the whole catalog (every platform has an easy app)" {
  unset XX_LINT_PARTIAL
  run cat_lint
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
    # In apps.sh or an add-on's catalog.sh.
    prev="$(cat "$APPS" "$REPO_ROOT"/addons/*/catalog.sh 2>/dev/null | grep -B1 "^app $id " | head -n 1)"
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

@test "every platform has at least one easy app (sdr, messaging, email and fileshare included)" {
  local p id found
  for p in $CAT_VALID_PLATFORMS; do
    [ "$p" != none ] || continue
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
    run -1 cat_has_fn "$id" install
    run -1 cat_has_fn "$id" configure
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

@test "chirp is the Flathub CHIRP-next (ruling R-1.1b replaced the apt package)" {
  [ "$(cat_get chirp method)" = flatpak ]
  [[ "$(cat_get chirp note)" == *dialout* ]]
}

@test "known-container-gaps.txt (and each add-on's) lists each app once, as '<id> | <reason>'" {
  local -a f=("$REPO_ROOT/tests/integration/known-container-gaps.txt")
  local ids line g
  for g in "$REPO_ROOT"/addons/*/tests/known-container-gaps.txt; do [ ! -f "$g" ] || f+=("$g"); done
  ids="$(cat "${f[@]}" | grep -v '^#' | grep -v '^[[:space:]]*$' | cut -d'|' -f1 | tr -d ' ')"
  [ -z "$(printf '%s\n' "$ids" | sort | uniq -d)" ]
  while IFS= read -r line; do
    [[ "$line" =~ ^[a-z0-9-]+\ \|\ .+ ]] || { echo "bad line: $line"; false; }
  done < <(cat "${f[@]}" | grep -v '^#' | grep -v '^[[:space:]]*$')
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

# --- part B: comms, security, utilities, desktop (Task 12) ---------------------------

PART_B_IDS="signal session simplex adamant thunderbird protonmail tuta nmail blackmail localsend keepassxc veracrypt kleopatra gpa gtkhash pgpony pfte wireshark etcher lynis opensnitch fail2ban ufw libreoffice audio adb uad-ng vicinae conky wine gum jq"

@test "every app from the Task 12 table is in the catalog" {
  local id missing=""
  for id in $PART_B_IDS; do
    cat_get "$id" name >/dev/null 2>&1 || missing="$missing $id"
  done
  [ -z "$missing" ] || { echo "missing:$missing"; false; }
}

@test "apps whose settings or commands need jq depend on it (stock Linux Mint 22 has no jq)" {
  # pat: its config.json is merged with jq, and 'amrron pat' edits it with jq.
  # gps: 'amrron grid --gps' reads gpsd's JSON with jq.
  local id
  for id in pat gps; do
    [[ " $(cat_get "$id" deps) " == *" jq "* ]] || { echo "$id does not depend on jq"; false; }
  done
  [ "$(cat_get jq method)" = apt ]
}

@test "core apps are exactly conky and gum" {
  [ "$(cat_ids_where core yes | tr '\n' ' ')" = "conky gum " ]
}

@test "the never-re-host programs have no download address in the catalog" {
  local id
  for id in vara winlink-express varac vb6; do
    if cat_get "$id" name >/dev/null 2>&1; then
      [ -z "$(cat_get "$id" url)" ] || { echo "$id has a url"; false; }
    fi
  done
}

@test "the original MeshChat is not in the catalog (only MeshChatX)" {
  run cat_get meshchat name
  [ "$status" -ne 0 ]
  cat_get meshchatx name >/dev/null
}

@test "Signal and Lynis are apt repositories with a pinned 40-character key fingerprint" {
  [ "$(cat_get signal method)" = apt-repo ]
  [ "$(cat_get signal key_fpr)" = DBA36B5181D0C816F630E889D980A17457F6FB06 ]
  [ "$(cat_get signal key_url)" = https://updates.signal.org/desktop/apt/keys.asc ]
  [ "$(cat_get lynis method)" = apt-repo ]
  [ "$(cat_get lynis key_fpr)" = 84FAA9983B24AEF24D6C87F1FEBB7D1812576482 ]
  [ "$(cat_get lynis key_url)" = https://packages.cisofy.com/keys/cisofy-software-public.key ]
  local id
  for id in $(cat_ids_where method apt-repo); do
    [[ "$(cat_get "$id" key_fpr)" =~ ^[0-9A-F]{40}$ ]] || { echo "$id key_fpr"; false; }
    [[ "$(cat_get "$id" key_url)" == https://* ]] || { echo "$id key_url"; false; }
  done
}

@test "KeePassXC and Kleopatra come from Flathub" {
  [ "$(cat_get keepassxc method)" = flatpak ]
  [ "$(cat_get keepassxc pkg)" = org.keepassxc.KeePassXC ]
  [ "$(cat_get kleopatra method)" = flatpak ]
  [ "$(cat_get kleopatra pkg)" = org.kde.kleopatra ]
}

@test "table values: versions, methods and easy flags" {
  [ "$(cat_get simplex ver)" = 7.1.7 ]
  [[ "$(cat_get simplex url)" == */simplex-desktop-ubuntu-24_04-x86_64.deb ]]
  [ "$(cat_get adamant ver)" = 4.12.1 ]
  [ "$(cat_get nmail ver)" = 5.18.25 ]
  [ "$(cat_get nmail method)" = tarball ]
  [ "$(cat_get localsend ver)" = 1.19.1 ]
  [ "$(cat_get localsend platform)" = fileshare ]
  [ "$(cat_get veracrypt ver)" = 1.26.31 ]
  [[ "$(cat_get veracrypt url)" == */veracrypt-1.26.31-Ubuntu-24.04-amd64.deb ]]
  [ "$(cat_get pgpony ver)" = 3.1.1 ]
  [ "$(cat_get etcher ver)" = 2.1.12 ]
  [ "$(cat_get opensnitch ver)" = 1.8.0 ]
  [ "$(cat_get uad-ng ver)" = 1.3.1 ]
  [ "$(cat_get vicinae ver)" = 0.31.2 ]
  [ "$(cat_get gum ver)" = 2.0.2 ]
  [ "$(cat_get gum core)" = yes ]
  [ "$(cat_get conky core)" = yes ]
  [ "$(cat_get thunderbird method)" = apt ]
  [ "$(cat_get audio pkg)" = "pavucontrol pulseaudio-utils" ]
  [ "$(cat_get adb pkg)" = "adb android-sdk-platform-tools-common" ]
  [ "$(cat_get conky pkg)" = conky-all ]
  [ "$(cat_get blackmail method)" = bookmark ]
  [ "$(cat_get blackmail url)" = https://black.com ]
  [ "$(cat_get pfte method)" = deb ]
  [[ "$(cat_get pfte url)" == https://paranoiaworks.com/download/* ]]
  local id
  for id in signal session simplex adamant thunderbird protonmail tuta nmail blackmail localsend keepassxc veracrypt kleopatra gpa gtkhash pgpony pfte wireshark etcher libreoffice audio adb uad-ng vicinae conky gum jq; do
    [ "$(cat_get "$id" easy)" = yes ] || { echo "$id should be easy=yes"; false; }
  done
}

@test "ufw, lynis, fail2ban and opensnitch are not in Easy Install (only Hardening turns them on)" {
  [ "$(cat_get ufw easy)" = no ]
  [ "$(cat_get lynis easy)" = no ]
  [ "$(cat_get fail2ban easy)" = no ]
  [ "$(cat_get opensnitch easy)" = no ]
  [[ "$(cat_get fail2ban note)" == *"switches it off"* ]]
  [[ "$(cat_get fail2ban note)" == *"amrron harden"* ]]
  [[ "$(cat_get opensnitch note)" == *"switches it off"* ]]
  [[ "$(cat_get opensnitch note)" == *"amrron harden"* ]]
}

@test "wine is optional, 32-bit, and ships a pinned winetricks" {
  [ "$(cat_get wine easy)" = no ]
  [ "$(cat_get wine i386)" = yes ]
  [[ " $(cat_get wine pkg) " == *" wine "* ]]
  [[ " $(cat_get wine pkg) " == *" winetricks "* ]]
  [[ "$(cat_get wine url)" == https://* ]]
  [[ "$(cat_get wine sha256)" =~ ^[0-9a-f]{64}$ ]]
}

@test "jq is in the catalog as an easy apt app (template merging needs it)" {
  [ "$(cat_get jq method)" = apt ]
  [ "$(cat_get jq pkg)" = jq ]
  [ "$(cat_get jq easy)" = yes ]
}

@test "vicinae notes its X11 limits instead of hiding them" {
  [[ "$(cat_get vicinae note)" == *X11* ]]
}

@test "the Task 12 apps with their own install step also define a check and a remove" {
  local id
  for id in protonmail wine; do
    cat_has_fn "$id" install
    cat_has_fn "$id" check
    cat_has_fn "$id" remove
  done
}

@test "wireshark has no check or remove of its own: the generic apt method checks and removes it" {
  run -1 cat_has_fn wireshark check
  run -1 cat_has_fn wireshark remove
  DPKG_STUB_INSTALLED="" run method_check wireshark
  [ "$status" -ne 0 ]
  DPKG_STUB_INSTALLED="" method_install wireshark
  DPKG_STUB_INSTALLED="wireshark" method_check wireshark
  DPKG_STUB_INSTALLED="wireshark" method_remove wireshark
  grep -qx 'sudo LC_ALL=C apt-get remove -y wireshark' "$STUB_LOG"
}

# --- behaviour of the Task 12 overrides (stubs + fixtures) ---------------------------

@test "wireshark preseeds the setuid question, installs, and journals the group" {
  method_install wireshark
  grep -q '^debconf-line wireshark-common wireshark-common/install-setuid boolean true$' "$STUB_LOG"
  grep -q 'apt-get install -y wireshark' "$STUB_LOG"
  grep -q 'usermod -aG wireshark tester' "$STUB_LOG"
  journal_list install | grep -q $'\tgroup\twireshark\ttester'
  journal_list install | grep -q 'install-setuid boolean false'
  local a b
  a="$(grep -n 'debconf-line' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  b="$(grep -n 'apt-get install -y wireshark' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  [ "$a" -lt "$b" ]
}

@test "wireshark: a failed package install is class dependency and adds no group" {
  APT_STUB_RC=100 APT_STUB_RC_FOR=install run method_install wireshark
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = dependency ]
  run -1 grep -q 'usermod' "$STUB_LOG"
}

@test "protonmail installs the stable deb after checking the vendor's SHA-512" {
  method_install protonmail
  grep -q 'curl .*version.json' "$STUB_LOG"
  grep -q 'apt-get install -y ./protonmail-1.16.1.deb' "$STUB_LOG"
  DPKG_STUB_INSTALLED="proton-mail" method_check protonmail
  run method_check protonmail
  [ "$status" -ne 0 ]
}

@test "C2: protonmail records proton-mail only when it was new, and remove follows the record" {
  DPKG_STUB_INSTALLED="proton-mail" method_install protonmail
  DPKG_STUB_INSTALLED="proton-mail" method_remove protonmail
  run -1 grep -q 'apt-get remove' "$STUB_LOG"
  DPKG_STUB_INSTALLED="" method_install protonmail
  [ "$(cat "$XX_STATE_DIR/pkgs/protonmail")" = proton-mail ]
  DPKG_STUB_INSTALLED="proton-mail" method_remove protonmail
  grep -qx 'sudo LC_ALL=C apt-get remove -y proton-mail' "$STUB_LOG"
}

@test "protonmail with a wrong SHA-512 is class checksum and installs nothing" {
  _PROTON_MANIFEST_URL="https://example.test/version-badsum.json"
  run method_install protonmail
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
  run -1 grep -q 'apt-get install -y ./' "$STUB_LOG"
}

@test "protonmail: a manifest with no stable deb is class download" {
  _PROTON_MANIFEST_URL="https://example.test/version-nodeb.json"
  run method_install protonmail
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = download ]
  run -1 grep -q 'apt-get install -y ./' "$STUB_LOG"
}

# veracrypt: pinned deb, plus a detached signature checked against the pinned key

veracrypt_fixture() {
  CAT_DATA["veracrypt|url"]="https://example.test/veracrypt-1.26.31-Ubuntu-24.04-amd64.deb"
  patch_fixture veracrypt veracrypt-1.26.31-Ubuntu-24.04-amd64.deb
  _VERACRYPT_SIG_URL="https://example.test/veracrypt-1.26.31-Ubuntu-24.04-amd64.deb.sig"
  _VERACRYPT_SIG_SHA="$(sha256sum "$FX/veracrypt-1.26.31-Ubuntu-24.04-amd64.deb.sig" | cut -d' ' -f1)"
  _VERACRYPT_KEY_URL="https://example.test/VeraCrypt_PGP_public_key.asc"
  export GPG_STUB_FPR="$_VERACRYPT_FPR"
}

@test "veracrypt installs only after the signature verifies against the pinned key" {
  veracrypt_fixture
  method_install veracrypt
  grep -q 'gpg --batch --status-fd 1 --verify' "$STUB_LOG"
  grep -q 'apt-get install -y ./veracrypt-1.26.31-Ubuntu-24.04-amd64.deb' "$STUB_LOG"
  local a b
  a="$(grep -n -- '--verify' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  b="$(grep -n 'apt-get install -y ./veracrypt' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  [ "$a" -lt "$b" ]
}

@test "veracrypt: a bad signature is class checksum and nothing is installed" {
  veracrypt_fixture
  GPG_STUB_VERIFY_RC=1 run method_install veracrypt
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
  run -1 grep -q 'apt-get install -y ./veracrypt' "$STUB_LOG"
}

@test "veracrypt: a key with the wrong fingerprint is class checksum and nothing is verified or installed" {
  veracrypt_fixture
  GPG_STUB_FPR=ABCDEFABCDEFABCDEFABCDEFABCDEFABCDEFABCD run method_install veracrypt
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
  run -1 grep -q -- '--verify' "$STUB_LOG"
  run -1 grep -q 'apt-get install -y ./veracrypt' "$STUB_LOG"
}

@test "veracrypt: a signature made by some other key is class checksum" {
  veracrypt_fixture
  GPG_STUB_SIGNER=ABCDEFABCDEFABCDEFABCDEFABCDEFABCDEFABCD run method_install veracrypt
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
  run -1 grep -q 'apt-get install -y ./veracrypt' "$STUB_LOG"
}

# opensnitch: two debs, daemon off until Hardening

opensnitch_fixture() {
  CAT_DATA["opensnitch|url"]="https://example.test/opensnitch_1.8.0-1_amd64.deb"
  patch_fixture opensnitch opensnitch_1.8.0-1_amd64.deb
  _OPENSNITCH_UI_URL="https://example.test/python3-opensnitch-ui_1.8.0-1_all.deb"
  _OPENSNITCH_UI_SHA="$(sha256sum "$FX/python3-opensnitch-ui_1.8.0-1_all.deb" | cut -d' ' -f1)"
}

@test "opensnitch installs both debs in one apt call and turns the daemon off (systemd running)" {
  opensnitch_fixture
  mkdir -p "$BATS_TEST_TMPDIR/sysd"
  export XX_SYSTEMD_DIR="$BATS_TEST_TMPDIR/sysd"
  method_install opensnitch
  grep -q 'apt-get install -y ./opensnitch_1.8.0-1_amd64.deb ./python3-opensnitch-ui_1.8.0-1_all.deb' "$STUB_LOG"
  grep -q 'systemctl disable --now opensnitch' "$STUB_LOG"
}

@test "C2: opensnitch records the packages it added" {
  opensnitch_fixture
  export XX_SYSTEMD_DIR="$BATS_TEST_TMPDIR/no-systemd"
  DPKG_STUB_INSTALLED="python3-opensnitch-ui" method_install opensnitch
  [ "$(cat "$XX_STATE_DIR/pkgs/opensnitch")" = opensnitch ]
}

@test "opensnitch without a running systemd disables the unit offline (--root=/)" {
  opensnitch_fixture
  export XX_SYSTEMD_DIR="$BATS_TEST_TMPDIR/no-systemd"
  method_install opensnitch
  grep -q 'systemctl --root=/ disable opensnitch.service' "$STUB_LOG"
  run -1 grep -q 'systemctl disable --now' "$STUB_LOG"
}

@test "opensnitch: a UI deb with the wrong checksum is class checksum and apt never installs" {
  opensnitch_fixture
  _OPENSNITCH_UI_SHA="$(printf '0%.0s' {1..64})"
  run method_install opensnitch
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
  run -1 grep -q 'apt-get install -y ./opensnitch' "$STUB_LOG"
}

@test "opensnitch counts as installed only when both packages are" {
  DPKG_STUB_INSTALLED="opensnitch python3-opensnitch-ui" method_check opensnitch
  DPKG_STUB_INSTALLED="opensnitch" run method_check opensnitch
  [ "$status" -ne 0 ]
}

# wine: apt packages, 32-bit support, upstream winetricks pinned by checksum

wine_fixture() {
  CAT_DATA["wine|url"]="https://example.test/winetricks"
  patch_fixture wine winetricks
}

@test "wine enables i386 (journaled), installs the packages, and installs the pinned winetricks" {
  wine_fixture
  method_install wine
  grep -q 'dpkg --add-architecture i386' "$STUB_LOG"
  grep -q 'apt-get install -y wine' "$STUB_LOG"
  [ -x "$XX_STOW_TARGET/bin/winetricks" ]
  journal_list install | grep -q "$XX_STOW_TARGET/bin/winetricks"
  journal_list install | grep -q 'dpkg --add-architecture i386'
}

@test "wine: a winetricks with the wrong checksum is class checksum and is not installed" {
  wine_fixture
  CAT_DATA["wine|sha256"]="$(printf '0%.0s' {1..64})"
  run method_install wine
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
  [ ! -e "$XX_STOW_TARGET/bin/winetricks" ]
}

@test "wine counts as installed with its packages and the pinned winetricks; remove restores a pre-existing winetricks" {
  wine_fixture
  mkdir -p "$XX_STOW_TARGET/bin"
  printf 'mine' > "$XX_STOW_TARGET/bin/winetricks"
  method_install wine
  [ "$(cat "$XX_STOW_TARGET/bin/winetricks")" != mine ]
  DPKG_STUB_INSTALLED="$(cat_get wine pkg)" method_check wine
  method_remove wine
  [ "$(cat "$XX_STOW_TARGET/bin/winetricks")" = mine ]
  DPKG_STUB_INSTALLED="$(cat_get wine pkg)" run method_check wine
  [ "$status" -ne 0 ]
}

# uad-ng: tarball, plus a short `uad-ng` command

@test "uad-ng installs from its tarball and adds a short uad-ng command; remove cleans both" {
  CAT_DATA["uad-ng|url"]="https://example.test/uad-ng-noselfupdate-linux.tar.gz"
  patch_fixture uad-ng uad-ng-noselfupdate-linux.tar.gz
  method_install uad-ng
  [ -x "$HOME/.local/bin/uad-ng-noselfupdate-linux" ]
  [ -L "$HOME/.local/bin/uad-ng" ]
  method_check uad-ng
  method_remove uad-ng
  [ ! -e "$HOME/.local/bin/uad-ng" ]
  [ ! -e "$HOME/.local/bin/uad-ng-noselfupdate-linux" ]
}

@test "uad-ng needs adb installed first" {
  [[ " $(cat_resolve uad-ng | tr '\n' ' ')" == *" adb uad-ng "* ]]
}

# generic methods for other Task 12 apps work with fixtures

@test "an AppImage app from part B (adamant) installs into ~/Applications" {
  CAT_DATA["adamant|url"]="https://example.test/Demo-1.0.AppImage"
  patch_fixture adamant Demo-1.0.AppImage
  method_install adamant
  [ -x "$HOME/Applications/$(cat_get adamant name | tr -d ' /').AppImage" ]
}

@test "blackmail (bookmark) is saved to the bookmarks file" {
  method_install blackmail
  method_check blackmail
  grep -q 'HREF="https://black.com"' "$XX_CONFIG_DIR/bookmarks.html"
}

# --- fix round 1 ---------------------------------------------------------------------

@test "fail2ban installs the package and then switches the service off (systemd running)" {
  mkdir -p "$BATS_TEST_TMPDIR/sysd"
  export XX_SYSTEMD_DIR="$BATS_TEST_TMPDIR/sysd"
  method_install fail2ban
  grep -q 'apt-get install -y fail2ban' "$STUB_LOG"
  grep -q 'systemctl disable --now fail2ban' "$STUB_LOG"
  local a b
  a="$(grep -n 'apt-get install -y fail2ban' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  b="$(grep -n 'systemctl disable --now fail2ban' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  [ "$a" -lt "$b" ]
}

@test "fail2ban without a running systemd is switched off offline (--root=/)" {
  export XX_SYSTEMD_DIR="$BATS_TEST_TMPDIR/no-systemd"
  method_install fail2ban
  grep -q 'systemctl --root=/ disable fail2ban.service' "$STUB_LOG"
}

@test "fail2ban: a service that cannot be switched off is class dependency" {
  mkdir -p "$BATS_TEST_TMPDIR/sysd"
  export XX_SYSTEMD_DIR="$BATS_TEST_TMPDIR/sysd"
  SYSTEMCTL_STUB_FAIL_ON=disable run method_install fail2ban
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = dependency ]
}

@test "opensnitch removes its tray-icon autostart link through the journal, and undo puts it back" {
  opensnitch_fixture
  export XX_SYSTEMD_DIR="$BATS_TEST_TMPDIR/no-systemd"
  export XX_AUTOSTART_DIR="$BATS_TEST_TMPDIR/autostart" XX_OPENSNITCH_UI_DESKTOP="$BATS_TEST_TMPDIR/opensnitch_ui.desktop"
  mkdir -p "$XX_AUTOSTART_DIR"
  : > "$XX_OPENSNITCH_UI_DESKTOP"
  ln -s "$XX_OPENSNITCH_UI_DESKTOP" "$XX_AUTOSTART_DIR/opensnitch_ui.desktop"
  method_install opensnitch
  [ ! -e "$XX_AUTOSTART_DIR/opensnitch_ui.desktop" ]
  journal_list install | grep -q 'opensnitch_ui.desktop'
  run journal_undo install
  [ "$status" -eq 0 ]
  [ -L "$XX_AUTOSTART_DIR/opensnitch_ui.desktop" ]
}

@test "the VeraCrypt signature address follows the catalog version" {
  veracrypt_fixture
  unset _VERACRYPT_SIG_URL
  CAT_DATA["veracrypt|ver"]="9.9.9"
  run method_install veracrypt
  [ "$status" -ne 0 ]
  grep -q 'VeraCrypt_9.9.9/veracrypt-9.9.9-Ubuntu-24.04-amd64.deb.sig' "$STUB_LOG"
}

@test "the OpenSnitch window deb address follows the catalog version" {
  opensnitch_fixture
  unset _OPENSNITCH_UI_URL
  CAT_DATA["opensnitch|ver"]="9.9.9"
  run method_install opensnitch
  [ "$status" -ne 0 ]
  grep -q 'v9.9.9/python3-opensnitch-ui_9.9.9-1_all.deb' "$STUB_LOG"
}

@test "protonmail refuses a manifest older than the version we tested" {
  _PROTON_MANIFEST_URL="https://example.test/version-old.json"
  run method_install protonmail
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = checksum ]
  run -1 grep -q 'apt-get install -y ./' "$STUB_LOG"
}

@test "protonmail accepts a newer stable version than the floor" {
  _PROTON_MIN_VER=1.2.0
  method_install protonmail
  grep -q 'apt-get install -y ./protonmail-1.16.1.deb' "$STUB_LOG"
}

# --- final review fixes (part B) -------------------------------------------------

@test "C2: audio does not list pipewire (Linux Mint's own sound system)" {
  [[ " $(cat_get audio pkg) " != *" pipewire "* ]]
}

@test "I2a: PFTE is checked through dpkg (package pfte), so it is back in Easy Install (R-1.1c)" {
  [ "$(cat_get pfte method)" = deb ]
  [ "$(cat_get pfte pkg)" = pfte ]
  [ "$(cat_get pfte easy)" = yes ]
}

@test "I1: no stale 'Configuration is added in a later task' comments" {
  run -1 grep -n 'Configuration is added in a later task' "$APPS"
}
