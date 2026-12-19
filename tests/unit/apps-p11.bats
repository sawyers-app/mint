#!/usr/bin/env bats
# Tests for Phase 1.1 group G3 (AmRRON parity, catalog): CHIRP Flatpak, PFTE deb, Reticulum
# AmRRONNet config + rnsd unit, AmRRON PGP key, findvara/getvaralist + nightly refresh,
# packet and small utility rows, Mercury window + config, CommStat One clean database,
# FreeDV, AmRRON reference bookmarks and the JS8Call note.
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  for l in brand core ui state journal download catalog methods identity template; do
    source "$REPO_ROOT/lib/$l.sh"
  done
  export XX_REPO_DIR="$REPO_ROOT"
  xx_paths_init
  log_init
  export USER=tester XX_UI=plain
  export XX_OPT_DIR="$BATS_TEST_TMPDIR/opt"
  export XX_STOW_TARGET="$BATS_TEST_TMPDIR/usr-local"
  export XX_FAIL_FILE="$BATS_TEST_TMPDIR/fail-class"
  export XX_NOTES_FILE="$BATS_TEST_TMPDIR/notes"
  export XX_UNIT_DIR="$BATS_TEST_TMPDIR/units"
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  APPS="$REPO_ROOT/apps.sh"
  FX="$REPO_ROOT/tests/fixtures"
  cat_load "$APPS"
}

patch_fixture() {
  CAT_DATA["$1|sha256"]="$(sha256sum "$FX/$2" | cut -d' ' -f1)"
}

notes() { cat "$XX_NOTES_FILE" 2>/dev/null; }

# --- catalog rows -----------------------------------------------------------------

@test "R-1.1b: CHIRP is one Flathub app (com.chirpmyradio.chirp) in Easy Install; chirp-next is gone" {
  [ "$(cat_get chirp method)" = flatpak ]
  [ "$(cat_get chirp pkg)" = com.chirpmyradio.chirp ]
  [ "$(cat_get chirp easy)" = yes ]
  [[ "$(grep -B1 '^app chirp ' "$APPS" | head -n 1)" == "# source: https://flathub.org/apps/com.chirpmyradio.chirp" ]]
  run cat_get chirp-next name
  [ "$status" -ne 0 ]
}

@test "R-1.1b: CHIRP over an apt chirp we installed earlier leaves it, says how to remove it, and forgets it" {
  mkdir -p "$XX_STATE_DIR/pkgs"
  printf 'chirp\n' > "$XX_STATE_DIR/pkgs/chirp"
  DPKG_STUB_INSTALLED=chirp method_install chirp
  grep -q 'flatpak install --user -y --noninteractive flathub com.chirpmyradio.chirp' "$STUB_LOG"
  run -1 grep -q 'apt-get remove' "$STUB_LOG"
  notes | grep -q 'sudo apt remove chirp'
  [ "$(cat "$XX_STATE_DIR/pkgs/chirp")" = com.chirpmyradio.chirp ]
}

@test "R-1.1b: CHIRP on a clean computer gives no apt note" {
  method_install chirp
  [[ "$(notes)" != *"apt remove chirp"* ]]
  [ "$(cat "$XX_STATE_DIR/pkgs/chirp")" = com.chirpmyradio.chirp ]
}

@test "R-1.1c: PFTE is a pinned deb from paranoiaworks.com, checked through dpkg, in Easy Install" {
  [ "$(cat_get pfte method)" = deb ]
  [ "$(cat_get pfte ver)" = 17.3.43 ]
  [ "$(cat_get pfte pkg)" = pfte ]
  [ "$(cat_get pfte url)" = https://paranoiaworks.com/download/pfte_17.3.43-1_amd64.deb ]
  [ "$(cat_get pfte sha256)" = f6f95e8e9e97c28fffed1254226aa5dd91b745e91e2e4b05ba9c41190624ef47 ]
  [ "$(cat_get pfte easy)" = yes ]
  DPKG_STUB_INSTALLED=pfte method_check pfte
  run method_check pfte
  [ "$status" -ne 0 ]
}

@test "29: the JS8Call row asks users to join groups.io" {
  [[ "$(cat_get js8call note)" == *"https://groups.io/g/js8call"* ]]
  [ "$(cat_get js8call ver)" = 2.3.1 ]
}

@test "14: packet terminals and the AX.25 stack are optional apt rows in the packet group" {
  local id
  for id in ax25 minicom gtkterm putty; do
    [ "$(cat_get "$id" method)" = apt ] || { echo "$id method"; false; }
    [ "$(cat_get "$id" cat)" = packet ] || { echo "$id cat"; false; }
    [ "$(cat_get "$id" easy)" = no ] || { echo "$id easy"; false; }
  done
  [ "$(cat_get ax25 pkg)" = "ax25-tools ax25-apps" ]
}

@test "23: small utilities are optional apt rows" {
  local id
  for id in screen vim filezilla speedtest onboard; do
    [ "$(cat_get "$id" method)" = apt ] || { echo "$id method"; false; }
    [ "$(cat_get "$id" cat)" = utilities ] || { echo "$id cat"; false; }
    [ "$(cat_get "$id" easy)" = no ] || { echo "$id easy"; false; }
  done
  [ "$(cat_get speedtest pkg)" = speedtest-cli ]
}

@test "20: FreeDV is the upstream AppImage, pinned, optional, and installs like any AppImage" {
  [ "$(cat_get freedv method)" = appimage ]
  [ "$(cat_get freedv ver)" = 2.4.1 ]
  [ "$(cat_get freedv url)" = https://github.com/drowe67/freedv-gui/releases/download/v2.4.1/FreeDV-2.4.1-x86_64.AppImage ]
  [ "$(cat_get freedv sha256)" = 469a9ffeefb700996676f815255837ae25a0134b3409280f16b23bc7ef3d7356 ]
  [ "$(cat_get freedv easy)" = no ]
  CAT_DATA["freedv|url"]="https://example.test/Demo-1.0.AppImage"
  patch_fixture freedv Demo-1.0.AppImage
  method_install freedv
  [ -x "$HOME/Applications/FreeDV.AppImage" ]
}

@test "R-1.1f: Bitmessage is not in the catalog (no release in years)" {
  local id
  for id in bitmessage pybitmessage; do
    run cat_get "$id" name
    [ "$status" -ne 0 ]
  done
}

# AmRRON PGP keys (item 10): see tests/unit/apps-p11-g7.bats (three bundled keys).

# --- AmRRON reference bookmarks (item 21) ---------------------------------------------

@test "21: every reference bookmark is https and none is a PDF copy" {
  local f="$REPO_ROOT/config/bookmarks-amrron.txt" line n=0
  while IFS= read -r line; do
    case "$line" in ''|'#'*) continue ;; esac
    [[ "$line" == *'|https://'* ]] || { echo "bad: $line"; false; }
    [[ "$line" != *.pdf ]] || { echo "pdf: $line"; false; }
    n=$((n + 1))
  done < "$f"
  [ "$n" -ge 6 ]
  grep -q 'https://amrron.com/amrron-forms/' "$f"
  grep -q 'grid' "$f"
}

@test "21: amrron-library adds every bookmark once, checks them, and removes only them" {
  CAT_DATA["blackmail|url"]="https://black.com"
  method_install blackmail
  method_install amrron-library
  method_install amrron-library
  local bm="$XX_CONFIG_DIR/bookmarks.html"
  [ "$(grep -c 'HREF="https://amrron.com/amrron-forms/"' "$bm")" = 1 ]
  grep -q 'HREF="https://www.arrl.org/grid-squares"' "$bm"
  method_check amrron-library
  method_remove amrron-library
  run -1 grep -q 'amrron.com' "$bm"
  grep -q 'HREF="https://black.com"' "$bm"
  run method_check amrron-library
  [ "$status" -ne 0 ]
}

# --- findvara / getvaralist (item 12) and the nightly refresh (item 27) ------------------

findardop_fixture() {
  CAT_DATA["findardop|url"]="https://example.test/findardop-fixture"
  patch_fixture findardop findardop-fixture
  _GETARDOPLIST_URL="https://example.test/getardoplist-fixture"
  _GETARDOPLIST_SHA="$(sha256sum "$FX/getardoplist-fixture" | cut -d' ' -f1)"
}

@test "12: findardop also installs findvara and getvaralist, made with ardop -> vara" {
  findardop_fixture
  method_install findardop
  local b="$XX_STOW_TARGET/bin"
  [ -x "$b/findvara" ] && [ -x "$b/getvaralist" ]
  [ "$(cat "$b/findvara")" = "$(sed 's/ardop/vara/g' "$FX/findardop-fixture")" ]
  [ "$(cat "$b/getvaralist")" = "$(sed 's/ardop/vara/g' "$FX/getardoplist-fixture")" ]
  grep -q 'echo findvara fixture' "$b/findvara"
  method_check findardop
  rm "$b/getvaralist"
  run method_check findardop
  [ "$status" -ne 0 ]
}

@test "12: findardop remove puts back all four scripts as they were" {
  findardop_fixture
  mkdir -p "$XX_STOW_TARGET/bin"
  printf 'mine3' > "$XX_STOW_TARGET/bin/findvara"
  method_install findardop
  method_remove findardop
  [ "$(cat "$XX_STOW_TARGET/bin/findvara")" = mine3 ]
  [ ! -e "$XX_STOW_TARGET/bin/getvaralist" ]
  [ ! -e "$XX_STOW_TARGET/bin/findardop" ]
  [ "$(journal_list install | wc -l | tr -d ' ')" = 0 ]
}

@test "27: findardop setup adds a nightly user timer that refreshes both gateway lists" {
  findardop::configure
  local svc="$XX_UNIT_DIR/amrron-gatewaylist.service" tmr="$XX_UNIT_DIR/amrron-gatewaylist.timer"
  [ -f "$svc" ] && [ -f "$tmr" ]
  grep -qx "ExecStart=$XX_STOW_TARGET/bin/getardoplist" "$svc"
  grep -qx "ExecStart=$XX_STOW_TARGET/bin/getvaralist" "$svc"
  grep -qx 'Type=oneshot' "$svc"
  grep -q '^OnCalendar=' "$tmr"
  grep -qx 'Persistent=true' "$tmr"
  grep -qx 'WantedBy=timers.target' "$tmr"
  grep -q 'systemctl --user daemon-reload' "$STUB_LOG"
  grep -q 'systemctl --user enable --now amrron-gatewaylist.timer' "$STUB_LOG"
}

@test "27: without a desktop session the timer files are written and the note says how to start it" {
  unset XDG_RUNTIME_DIR
  findardop::configure
  [ -f "$XX_UNIT_DIR/amrron-gatewaylist.timer" ]
  run -1 grep -q 'enable --now' "$STUB_LOG"
  notes | grep -q 'systemctl --user enable --now amrron-gatewaylist.timer'
}

@test "27: findardop remove stops and deletes the timer" {
  findardop_fixture
  method_install findardop
  findardop::configure
  method_remove findardop
  grep -q 'systemctl --user disable --now amrron-gatewaylist.timer' "$STUB_LOG"
  [ ! -e "$XX_UNIT_DIR/amrron-gatewaylist.timer" ]
  [ ! -e "$XX_UNIT_DIR/amrron-gatewaylist.service" ]
}

# --- Reticulum: AmRRONNet config and rnsd (item 5) --------------------------------------

rns_cfg() { printf '%s/.reticulum/config\n' "$HOME"; }

# sha256 of AmRRONNet's real network name and passphrase (from AmRRON's own script). Only
# the hashes live here: the values themselves must never be in this repository (R-1.1d).
_AMRRONNET_SECRET_SHAS="1fa3c9f51040469efa705aa6f6ab248ba4a3451e48a02651efae9a57276f9c9d 00eda6eb5f8046d36d388629f978545ffd171ab9962c8e15495106145eefe474"

@test "R-1.1d: no word anywhere in the code, config or tests is AmRRONNet's network name or passphrase" {
  local t h hit=""
  while IFS= read -r t; do
    h="$(printf '%s' "$t" | sha256sum | cut -d' ' -f1)"
    case " $_AMRRONNET_SECRET_SHAS " in *" $h "*) hit="$hit x" ;; esac
  done < <(cat "$APPS" "$REPO_ROOT"/bin/* "$REPO_ROOT"/install.sh \
             $(find "$REPO_ROOT/config" "$REPO_ROOT/cmd" "$REPO_ROOT/lib" "$REPO_ROOT/dev" "$REPO_ROOT/docs" \
                    "$REPO_ROOT/tests" -path "$REPO_ROOT/tests/lib" -prune -o -type f -print) \
           | grep -aoE '[A-Za-z0-9_-]+' | awk 'length == 8 || length == 18' | sort -u)
  [ -z "$hit" ] || { echo "a secret value is in the repository"; false; }
}

@test "R-1.1d: the code writes network_name and passphrase only from the stored secrets" {
  run grep -rnE '(network_name|passphrase) = [^%]' "$APPS" "$REPO_ROOT/config" "$REPO_ROOT/cmd" "$REPO_ROOT/lib"
  [ "$status" -ne 0 ]
  grep -q 'network_name = %s' "$APPS"
  grep -q 'passphrase = %s' "$APPS"
  grep -q 'secret_get amrronnet_name' "$APPS"
  grep -q 'secret_get amrronnet_pass' "$APPS"
}

@test "5: a new config gets the local AutoInterface and the ratspeak hubs switched off, but no AmRRONNet without its secrets" {
  reticulum::configure
  local c
  c="$(rns_cfg)"
  [ -f "$c" ]
  [ "$(stat -c %a "$c")" = 600 ]
  grep -q '^\[reticulum\]' "$c"
  grep -q 'share_instance = Yes' "$c"
  grep -q '\[\[Default Interface\]\]' "$c"
  grep -q 'type = AutoInterface' "$c"
  grep -q '\[\[Ruby\]\]' "$c"
  grep -q 'target_host = 1.ratspeak.org' "$c"
  grep -q '\[\[Emerald\]\]' "$c"
  [ "$(grep -c 'interface_enabled = false' "$c")" = 2 ]
  run -1 grep -q 'AmRRONNet' "$c"
  notes | grep -q "amrron user --set-amrronnet"
}

@test "5: with the AmRRONNet secrets stored, the hub block uses them" {
  printf 'amrronnet_name=TestNet\namrronnet_pass=s3cret pass\n' > "$XX_CONFIG_DIR/secrets.conf"
  reticulum::configure
  local c
  c="$(rns_cfg)"
  grep -q '\[\[AmRRONNet\]\]' "$c"
  grep -q 'target_host = 31.220.30.74' "$c"
  grep -q 'target_port = 4242' "$c"
  grep -q 'network_name = TestNet' "$c"
  grep -q 'passphrase = s3cret pass' "$c"
  run -1 grep -q 's3cret' "$XX_LOG_FILE"
}

@test "5: an existing config keeps everything and only gets the missing blocks" {
  local c
  c="$(rns_cfg)"
  mkdir -p "$(dirname "$c")"
  printf '[reticulum]\n  enable_transport = Yes\n\n[interfaces]\n  [[My LoRa]]\n    type = RNodeInterface\n  [[Ruby]]\n    type = TCPClientInterface\n    interface_enabled = true\n    target_host = 1.ratspeak.org\n    target_port = 4141\n' > "$c"
  reticulum::configure
  grep -q 'enable_transport = Yes' "$c"
  grep -q '\[\[My LoRa\]\]' "$c"
  [ "$(grep -c '\[\[Ruby\]\]' "$c")" = 1 ]
  grep -q '\[\[Emerald\]\]' "$c"
  run -1 grep -q 'Default Interface' "$c"
  [ "$(grep -c 'interface_enabled = true' "$c")" = 1 ]
}

@test "5: rnsd gets a user unit that is enabled and started" {
  reticulum::configure
  local u="$XX_UNIT_DIR/amrron-rnsd.service"
  [ -f "$u" ]
  grep -qx "ExecStart=$HOME/.local/bin/rnsd --service" "$u"
  grep -qx 'WantedBy=default.target' "$u"
  grep -qx 'Restart=on-failure' "$u"
  grep -q 'systemctl --user enable --now amrron-rnsd.service' "$STUB_LOG"
}

@test "5: an rnsd service set up by AmRRON's own script is left alone" {
  mkdir -p "$XX_UNIT_DIR"
  printf '[Service]\nExecStart=/x/rnsd\n' > "$XX_UNIT_DIR/rnsd.service"
  reticulum::configure
  [ ! -e "$XX_UNIT_DIR/amrron-rnsd.service" ]
  notes | grep -q 'rnsd.service'
}

@test "5: removing Reticulum stops our rnsd unit and keeps your config" {
  reticulum::configure
  method_remove reticulum
  grep -q 'pipx uninstall rns' "$STUB_LOG"
  grep -q 'systemctl --user disable --now amrron-rnsd.service' "$STUB_LOG"
  [ ! -e "$XX_UNIT_DIR/amrron-rnsd.service" ]
  [ -f "$(rns_cfg)" ]
}

@test "R-1.1d: 'amrron user --set-amrronnet' stores both secrets (hidden) and rewrites the AmRRONNet block" {
  reticulum::configure
  printf 'Net One\nfirst-pass\n' | "$REPO_ROOT/bin/dispatch" user --set-amrronnet
  [ "$(secret_get amrronnet_name)" = "Net One" ]
  [ "$(secret_get amrronnet_pass)" = first-pass ]
  grep -q 'network_name = Net One' "$(rns_cfg)"
  printf 'Net Two\nsecond-pass\n' | "$REPO_ROOT/bin/dispatch" user --set-amrronnet
  [ "$(grep -c '\[\[AmRRONNet\]\]' "$(rns_cfg)")" = 1 ]
  grep -q 'passphrase = second-pass' "$(rns_cfg)"
  run -1 grep -q 'first-pass' "$(rns_cfg)"
  grep -q '\[\[Emerald\]\]' "$(rns_cfg)"
}

@test "R-1.1d: pressing Enter skips without saving anything" {
  run bash -c "printf '\n' | '$REPO_ROOT/bin/dispatch' user --set-amrronnet"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Skipped"* ]]
  run secret_get amrronnet_name
  [ "$status" -ne 0 ]
}

@test "R-1.1d: a passphrase with a character Reticulum's config cannot hold is refused with a fix" {
  run bash -c "printf 'Net\nbad#pass\n' | '$REPO_ROOT/bin/dispatch' user --set-amrronnet"
  [ "$status" -ne 0 ]
  [[ "$output" == *"#"* ]]
  run secret_get amrronnet_pass
  [ "$status" -ne 0 ]
}

# --- Mercury window and config (item 18) ---------------------------------------------

@test "18: Mercury also builds its Fyne window and installs mercury-ui" {
  local b
  b="$(cat_get mercury build)"
  [[ "$b" == *'make fyne-ui'* ]]
  [[ "$b" == *'GOTOOLCHAIN=go1.26.9'* ]]
  [[ "$b" == *'install -D -m 755 mercury-ui $DESTDIR$PREFIX/bin/mercury-ui'* ]]
  [[ " $(cat_get mercury build_deps) " == *" golang-go "* ]]
  [[ " $(cat_get mercury build_deps) " == *" xorg-dev "* ]]
}

@test "18: Mercury's window link step is told where private Hamlib's library is" {
b="$(cat_get mercury build)"
# mercury_link_linux.go hard-codes -lhamlib with no -L, so without this the link fails
# with "cannot find -lhamlib" (Hamlib lives in /opt/hamlib-<ver>, not on the default path).
# Mercury's Makefile turns $LDFLAGS into the window's link flags (EXTRA_LDFLAGS), so the -L
# and the run-time rpath must both be in the LDFLAGS exported before make.
[[ "$b" == *'LDFLAGS="-L/opt/hamlib-4.7.2/lib -Wl,-rpath,/opt/hamlib-4.7.2/lib"'* ]]
}

@test "18: mercury setup creates mercury.ini from the example once and adds a menu entry" {
  local ex="$XX_OPT_DIR/mercury-1.9.28/share/doc/mercury/mercury.ini.example" ini="$XDG_CONFIG_HOME/mercury/mercury.ini"
  mkdir -p "$(dirname "$ex")" "$XX_STOW_TARGET/bin"
  echo 'example=1' > "$ex"
  printf '#!/bin/sh\n' > "$XX_STOW_TARGET/bin/mercury-ui"; chmod +x "$XX_STOW_TARGET/bin/mercury-ui"
  mercury::configure
  [ "$(cat "$ini")" = example=1 ]
  echo 'mine=1' > "$ini"
  mercury::configure
  [ "$(cat "$ini")" = mine=1 ]
  grep -q '^Exec=.*mercury-ui' "$HOME/.local/share/applications/mercury.desktop"
  method_remove mercury
  [ ! -e "$HOME/.local/share/applications/mercury.desktop" ]
  [ -f "$ini" ]
}

@test "18: mercury setup without the example file says where to get it, and does not fail" {
  run mercury::configure
  [ "$status" -eq 0 ]
  notes | grep -q 'mercury.ini'
}

# --- CommStat One clean database (item 19) -------------------------------------------

commstatone_stubs() {
  _apps_git_pin() { mkdir -p "$3"; echo code > "$3/commstat.py"; echo shipped > "$3/traffic.db3"; }
  _apps_venv() { mkdir -p "$(_apps_data_dir)/venvs/$1/bin"; : > "$(_apps_data_dir)/venvs/$1/bin/python"; chmod +x "$(_apps_data_dir)/venvs/$1/bin/python"; }
  _apps_pip_locked() { :; }
}

@test "19: a first CommStat One install empties the author's old traffic and keeps one welcome line" {
  commstatone_stubs
  method_install commstatone
  grep -q '^sqlite3 .*commstatone/traffic.db3' "$STUB_LOG"
  grep -q 'DELETE FROM StatRep_Data;' "$STUB_LOG"
  grep -q 'DELETE FROM heard_Data;' "$STUB_LOG"
  grep -q 'DELETE FROM Settings_Data;' "$STUB_LOG"
  grep -q "INSERT INTO marquees_Data (idnum,callsign,groupname,date,color,message) VALUES ('0000','AMRRON','AMRRON'," "$STUB_LOG"
}

@test "19: reinstalling CommStat One never touches your database" {
  commstatone_stubs
  mkdir -p "$(_apps_data_dir)/apps/commstatone"
  echo mine > "$(_apps_data_dir)/apps/commstatone/traffic.db3"
  method_install commstatone
  run -1 grep -q '^sqlite3 ' "$STUB_LOG"
  [ "$(cat "$(_apps_data_dir)/apps/commstatone/traffic.db3")" = mine ]
}

@test "19: a failed clean-up is class unknown with a fix" {
  commstatone_stubs
  SQLITE3_STUB_RC=1 run method_install commstatone
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = unknown ]
  grep -q 'traffic.db3' "$XX_FAIL_FILE.msg"
}

# --- controller additions -----------------------------------------------------------

@test "flrig is 2.0.13a (2.0.12, then 2.0.13 were replaced upstream), pinned from w1hkj.org" {
  [ "$(cat_get flrig ver)" = 2.0.13a ]
  [ "$(cat_get flrig url)" = https://www.w1hkj.org/files/flrig/flrig-2.0.13a.tar.gz ]
  [ "$(cat_get flrig sha256)" = bdebf4d7e92308efb4344c8a378bce5b50e08f1afd2c7e3aef936ccf82574ac9 ]
}

@test "ardopcf brings socat and libasound2-plugins (the rigctld keying bridge needs them)" {
  CAT_DATA["ardopcf|url"]="https://example.test/ardopcf-fixture"
  patch_fixture ardopcf ardopcf-fixture
  method_install ardopcf
  grep -q 'apt-get install -y .*socat' "$STUB_LOG"
  grep -q 'apt-get install -y .*libasound2-plugins' "$STUB_LOG"
}

@test "getvaralist lands in the same bin folder as getardoplist (on PATH: /usr/local/bin)" {
  [ "$(_apps_bin_path getvaralist)" = "$XX_STOW_TARGET/bin/getvaralist" ]
  unset XX_STOW_TARGET
  [ "$(_apps_bin_path getvaralist)" = /usr/local/bin/getvaralist ]
}

# --- review fixes (I1, M1, M2, M3) ----------------------------------------------------

@test "I1: when Mercury's window fails to build, the build still succeeds with the modem and says so" {
  local d="$BATS_TEST_TMPDIR/msrc" fb="$BATS_TEST_TMPDIR/fakebin" b
  mkdir -p "$d" "$fb"
  cat > "$fb/make" <<'MK'
#!/bin/bash
case " $* " in
  *" fyne-ui "*) echo "go: no toolchain" >&2; exit 1 ;;
  *" install "*) mkdir -p "$DESTDIR$PREFIX/bin" && : > "$DESTDIR$PREFIX/bin/mercury" ;;
esac
exit 0
MK
  chmod +x "$fb/make"
  b="$(cat_get mercury build)"
  cd "$d"
  PATH="$fb:$PATH" PREFIX=/opt/m DESTDIR="$d/stage" run bash -c "$b"
  [ "$status" -eq 0 ]
  [ -e "$d/stage/opt/m/bin/mercury" ]
  [ ! -e "$d/stage/opt/m/bin/mercury-ui" ]
  [[ "$output" == *"window could not be built"* ]]
}

@test "I1: a failing modem build (not the window) still fails the install" {
  local d="$BATS_TEST_TMPDIR/msrc" fb="$BATS_TEST_TMPDIR/fakebin" b
  mkdir -p "$d" "$fb"
  printf '#!/bin/bash\ncase " $* " in *" -j"*) echo "compile error" >&2; exit 2 ;; esac\nexit 0\n' > "$fb/make"
  chmod +x "$fb/make"
  b="$(cat_get mercury build)"
  cd "$d"
  PATH="$fb:$PATH" PREFIX=/opt/m DESTDIR="$d/stage" run bash -c "$b"
  [ "$status" -ne 0 ]
}

@test "I1: without mercury-ui there is no menu entry, and a note says how to run the modem" {
  mercury::configure
  [ ! -e "$HOME/.local/share/applications/mercury.desktop" ]
  notes | grep -q "window"
  notes | grep -q "mercury"
}

@test "M1: setting AmRRONNet again keeps the comments of the block after it" {
  reticulum::configure
  printf 'Net One\nfirst-pass\n' | "$REPO_ROOT/bin/dispatch" user --set-amrronnet
  sed -i 's/^  \[\[Ruby\]\]$/  # my own note about Ruby\n  [[Ruby]]/' "$(rns_cfg)"
  local before
  before="$(grep -c '^  #' "$(rns_cfg)")"
  printf 'Net Two\nsecond-pass\n' | "$REPO_ROOT/bin/dispatch" user --set-amrronnet
  [ "$(grep -c '^  #' "$(rns_cfg)")" = "$before" ]
  grep -q 'my own note about Ruby' "$(rns_cfg)"
  [ "$(grep -c 'change interface_enabled below' "$(rns_cfg)")" = 2 ]
}

@test "M2: removing CHIRP after an upgrade explains the old apt package instead of 'already on your system'" {
  mkdir -p "$XX_STATE_DIR/pkgs"
  printf 'chirp\n' > "$XX_STATE_DIR/pkgs/chirp"
  DPKG_STUB_INSTALLED=chirp method_remove chirp
  notes | grep -q 'sudo apt remove chirp'
  run -1 grep -q 'already on your system' "$XX_NOTES_FILE"
  run -1 grep -q 'apt-get remove' "$STUB_LOG"
  [ ! -e "$XX_STATE_DIR/pkgs/chirp" ]
}

@test "M2: removing a CHIRP Flatpak we installed uninstalls it" {
  mkdir -p "$XX_STATE_DIR/pkgs"
  printf 'com.chirpmyradio.chirp\n' > "$XX_STATE_DIR/pkgs/chirp"
  method_remove chirp
  grep -q 'flatpak uninstall --user -y --noninteractive com.chirpmyradio.chirp' "$STUB_LOG"
}

@test "M3: the rnsd unit uses the rnsd pipx put on PATH (e.g. PIPX_BIN_DIR)" {
  local fb="$BATS_TEST_TMPDIR/pipxbin"
  mkdir -p "$fb"
  printf '#!/bin/sh\n' > "$fb/rnsd"; chmod +x "$fb/rnsd"
  PATH="$fb:$PATH" reticulum::configure
  grep -qx "ExecStart=$fb/rnsd --service" "$XX_UNIT_DIR/amrron-rnsd.service"
}

@test "M3: with no rnsd found, the unit points at ~/.local/bin/rnsd and a note says so" {
  reticulum::configure
  grep -qx "ExecStart=$HOME/.local/bin/rnsd --service" "$XX_UNIT_DIR/amrron-rnsd.service"
  notes | grep -q 'rnsd was not found'
}

# --- final whole-branch review, slice C ----------------------------------------------

@test "final C-I1: Mercury's note and setup say PTT goes through rigctld (hamlib model 2 at 127.0.0.1:4532), never /dev/radio-cat" {
  local n; n="$(cat_get mercury note)"
  [[ "$n" == *"method = hamlib"* ]]
  [[ "$n" == *"hamlib_model = 2"* ]]
  [[ "$n" == *"device = 127.0.0.1:4532"* ]]
  [[ "$n" == *"Never point Mercury at /dev/radio-cat"* ]]
  local ex="$XX_OPT_DIR/mercury-1.9.28/share/doc/mercury/mercury.ini.example"
  mkdir -p "$(dirname "$ex")"; echo 'example=1' > "$ex"
  mercury::configure
  notes | grep -q 'method = hamlib, hamlib_model = 2 and device = 127.0.0.1:4532'
  notes | grep -q 'never /dev/radio-cat'
}

@test "final C-M1: Mercury's Go build fails on a missing go.sum entry (-mod=readonly, checksum database on); CONTRIBUTING lists the exception" {
  local b; b="$(cat_get mercury build)"
  [[ "$b" == *'GOFLAGS="-modcacherw -mod=readonly"'* ]]
  [[ "$b" == *'GOSUMDB=sum.golang.org'* ]]
  [[ "$b" == *'GONOSUMDB= GONOSUMCHECK= GOPRIVATE= GOINSECURE='* ]]
  grep -q 'Mercury' "$REPO_ROOT/CONTRIBUTING.md"
  grep -q 'go.sum' "$REPO_ROOT/CONTRIBUTING.md"
}

@test "final C-M2: ardopcf adds an 'ARDOP screen' menu entry that runs 'amrron mode gui' in a terminal; remove takes it away" {
  CAT_DATA["ardopcf|url"]="https://example.test/ardopcf-fixture"
  patch_fixture ardopcf ardopcf-fixture
  method_install ardopcf
  local f="$HOME/.local/share/applications/ardopcf.desktop"
  grep -qx 'Name=ARDOP screen' "$f"
  grep -qx 'Terminal=true' "$f"
  grep -q "^Exec=bash -c .*$HOME/.local/bin/$XX_PREFIX mode gui" "$f"
  grep -qx 'Categories=HamRadio;Network;' "$f"
  source "$REPO_ROOT/lib/menu.sh"
  [ "$(menu_section ardopcf)" = winlink ]
  XX_APPLICATIONS_DIRS="$HOME/.local/share/applications" menu_index
  [ "$(menu_app_entry ardopcf)" = "$f" ]
  method_remove ardopcf
  [ ! -e "$f" ]
}

@test "final C-M3: the Digirig note says radios whose control cable goes through the Digirig are keyed by RTS" {
  grep -q "radios whose control cable goes through the Digirig (and radios Hamlib cannot key over CAT) are keyed by the Digirig's RTS line" "$REPO_ROOT/radios/iface-digirig.conf"
}

@test "final C-M7: CONTRIBUTING says only VOX keying with no CAT cable has no rigctld" {
  grep -q 'With VOX keying and no CAT cable there is no rigctld at all.' "$REPO_ROOT/CONTRIBUTING.md"
  run -1 grep -q 'VOX radios (SignaLink) have no rigctld at all' "$REPO_ROOT/CONTRIBUTING.md"
}
