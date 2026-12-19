#!/usr/bin/env bats
# App-menu icons: the catalog `icon` field, the PNGs in assets/icons, and the icon
# every menu entry we write points at.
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
  FX="$REPO_ROOT/tests/fixtures"
  ASSETS="$REPO_ROOT/assets/icons"
  HI="$HOME/.local/share/icons/hicolor"
  APPS_DIR="$HOME/.local/share/applications"
  cat_load "$REPO_ROOT/apps.sh"
}

# Stock theme icons checked to exist (not only as -symbolic) in Linux Mint 22's Mint-Y
# icon theme (mint-y-icons 1.9.1), which every Mint-Y colour variant inherits.
STOCK_ICONS="applications-other network-wireless audio-input-microphone mail-send-receive internet-mail
  applications-internet phone empathy audio-card network-workgroup preferences-system user-available
  mail-unread security-high applications-utilities accessories-text-editor gnome-globe mark-location"

# Ids whose menu entry is written by desktop_app_entry and takes its icon from the catalog.
CATALOG_ICON_IDS="ardopcf commstat commstatone mercury ragtime yaac qttermtcp uad-ng data2g freedv adamant tuta js8call-improved"

# _icon_ok <value>: a stock name above, or a square PNG of a hicolor size in assets/icons.
_icon_ok() {
  case "$1" in
    *.png) [ -f "$ASSETS/$1" ] && _m_png_side "$ASSETS/$1" >/dev/null ;;
    *) case " $(echo $STOCK_ICONS) " in *" $1 "*) return 0 ;; *) return 1 ;; esac ;;
  esac
}

patch_fixture() { CAT_DATA["$1|sha256"]="$(sha256sum "$FX/$2" | cut -d' ' -f1)"; }

# demo_repo <icon file>: a checkout holding just assets/icons/<file> (copied from ours).
demo_repo() {
  export XX_REPO_DIR="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$XX_REPO_DIR/assets/icons"
  [ -z "${1:-}" ] || cp "$ASSETS/$1" "$XX_REPO_DIR/assets/icons/$1"
}

@test "every catalog icon is a stock Mint-Y name or a square hicolor-size PNG in assets/icons" {
  local id v bad=""
  for id in $(cat_ids); do
    v="$(cat_get "$id" icon)"
    [ -z "$v" ] || _icon_ok "$v" || bad="$bad $id=$v"
  done
  [ -z "$bad" ] || { echo "bad icons:$bad"; false; }
}

@test "every app whose menu entry we write names an icon in the catalog" {
  local id missing=""
  for id in $CATALOG_ICON_IDS; do
    [ -n "$(cat_get "$id" icon)" ] || missing="$missing $id"
  done
  [ -z "$missing" ] || { echo "no icon:$missing"; false; }
}

@test "every literal Icon= and menu-folder icon in the code is a stock Mint-Y name" {
  local n bad=""
  for n in $(grep -rhoE 'Icon=[A-Za-z0-9._-]+' "$REPO_ROOT/apps.sh" "$REPO_ROOT/lib" "$REPO_ROOT/cmd" | sed 's/^Icon=//'); do
    _icon_ok "$n" || bad="$bad $n"
  done
  for n in "${_MENU_ICON[@]}" "$_M_ICON_FALLBACK"; do
    _icon_ok "$n" || bad="$bad $n"
  done
  [ -z "$bad" ] || { echo "not stock:$bad"; false; }
}

@test "every PNG in assets/icons is listed with its sha256 in assets/icons/SOURCE.md" {
  local f sum bad=""
  for f in "$ASSETS"/*; do
    [ "${f##*/}" != SOURCE.md ] || continue
    sum="$(sha256sum "$f" | cut -d' ' -f1)"
    grep -qF "| \`${f##*/}\` | \`$sum\` |" "$ASSETS/SOURCE.md" || bad="$bad ${f##*/}"
  done
  [ -z "$bad" ] || { echo "not in SOURCE.md:$bad"; false; }
}

@test "a PNG icon is installed into the user's hicolor theme at its size and the entry names it" {
  demo_repo ragtime.png
  desktop_app_entry ragtime "Ragtime" "Chat" /bin/true
  [ -f "$HI/256x256/apps/amrron-ragtime.png" ]
  cmp "$ASSETS/ragtime.png" "$HI/256x256/apps/amrron-ragtime.png"
  grep -qx 'Icon=amrron-ragtime' "$APPS_DIR/ragtime.desktop"
  journal_list install | grep -q 'amrron-ragtime'
}

@test "a 64-pixel icon goes into 64x64" {
  demo_repo mercury-64.png
  desktop_app_entry mercury "Mercury Modem" "Modem" /bin/true
  [ -f "$HI/64x64/apps/amrron-mercury.png" ]
  grep -qx 'Icon=amrron-mercury' "$APPS_DIR/mercury.desktop"
}

@test "a stock icon name is used as is and nothing is installed" {
  demo_repo
  desktop_app_entry data2g "Data2G" "Modem" /bin/true
  grep -qx 'Icon=network-wireless' "$APPS_DIR/data2g.desktop"
  [ ! -d "$HI" ]
}

@test "an icon missing from the checkout does not fail the entry: generic icon and a warning" {
  demo_repo
  run desktop_app_entry ragtime "Ragtime" "Chat" /bin/true
  assert_success
  grep -qx 'Icon=applications-other' "$APPS_DIR/ragtime.desktop"
  assert_output --partial "The menu icon ragtime.png for ragtime is missing"
}

@test "an icon that is not a square PNG falls back to the generic icon" {
  demo_repo
  cp "$ASSETS/yaaclogo.png" "$XX_REPO_DIR/assets/icons/ragtime.png"
  run desktop_app_entry ragtime "Ragtime" "Chat" /bin/true
  assert_success
  grep -qx 'Icon=applications-other' "$APPS_DIR/ragtime.desktop"
  [ ! -d "$HI" ]
}

@test "an icon that cannot be copied does not fail the entry" {
  demo_repo ragtime.png
  mkdir -p "$HOME/.local/share"
  printf 'x' > "$HOME/.local/share/icons"
  run desktop_app_entry ragtime "Ragtime" "Chat" /bin/true
  assert_success
  grep -qx 'Icon=applications-other' "$APPS_DIR/ragtime.desktop"
}

@test "an explicit icon file still wins over the catalog" {
  demo_repo ragtime.png
  desktop_app_entry ragtime "Ragtime" "Chat" /bin/true /some/icon.png
  grep -qx 'Icon=/some/icon.png' "$APPS_DIR/ragtime.desktop"
  [ ! -d "$HI" ]
}

@test "app_icon_remove deletes the icon and its journal row" {
  demo_repo ragtime.png
  desktop_app_entry ragtime "Ragtime" "Chat" /bin/true
  app_icon_remove ragtime
  [ ! -e "$HI/256x256/apps/amrron-ragtime.png" ]
  [ -z "$(journal_list install)" ]
}

@test "the journal undo removes an installed icon" {
  demo_repo ragtime.png
  desktop_app_entry ragtime "Ragtime" "Chat" /bin/true
  journal_undo install
  [ ! -e "$HI/256x256/apps/amrron-ragtime.png" ]
}

@test "an existing icon cache is refreshed after install and remove" {
  demo_repo ragtime.png
  mkdir -p "$HI"
  : > "$HI/icon-theme.cache"
  desktop_app_entry ragtime "Ragtime" "Chat" /bin/true
  grep -q "gtk-update-icon-cache .*$HI" "$STUB_LOG"
  : > "$STUB_LOG"
  app_icon_remove ragtime
  grep -q "gtk-update-icon-cache .*$HI" "$STUB_LOG"
}

@test "ragtime install and remove: AmRRON's icon in the menu entry, gone after remove" {
  export XX_REPO_DIR="$REPO_ROOT"
  CAT_DATA["ragtime|url"]="https://example.test/ragtime-fixture.zip"
  patch_fixture ragtime ragtime-fixture.zip
  method_install ragtime
  grep -qx 'Icon=amrron-ragtime' "$APPS_DIR/ragtime.desktop"
  [ -f "$HI/256x256/apps/amrron-ragtime.png" ]
  method_remove ragtime
  [ ! -e "$APPS_DIR/ragtime.desktop" ]
  [ ! -e "$HI/256x256/apps/amrron-ragtime.png" ]
}

@test "qttermtcp gets a menu entry with AmRRON's icon; remove takes both away" {
  export XX_REPO_DIR="$REPO_ROOT"
  CAT_DATA["qttermtcp|url"]="https://example.test/qttermtcp-fixture"
  patch_fixture qttermtcp qttermtcp-fixture
  method_install qttermtcp
  grep -qx "Exec=\"$(_apps_bin_path QtTermTCP)\"" "$APPS_DIR/qttermtcp.desktop"
  grep -qx 'Icon=amrron-qttermtcp' "$APPS_DIR/qttermtcp.desktop"
  [ -f "$HI/256x256/apps/amrron-qttermtcp.png" ]
  method_remove qttermtcp
  [ ! -e "$APPS_DIR/qttermtcp.desktop" ]
  [ ! -e "$HI/256x256/apps/amrron-qttermtcp.png" ]
}

@test "a generic AppImage entry gets its stock icon" {
  CAT_DATA["data2g|url"]="https://example.test/Demo-1.0.AppImage"
  patch_fixture data2g Demo-1.0.AppImage
  method_install data2g
  grep -qx 'Icon=network-wireless' "$APPS_DIR/data2g.desktop"
}

@test "FLMsg Viewer's entry uses the icon its own pinned source ships" {
  local dir
  dir="$(_apps_data_dir)/apps/flmsgviewer"
  _apps_git_pin() { mkdir -p "$3/flmsgviewer3_8_Share"; : > "$3/flmsgviewer3_8_Share/flmsgviewer.py"; : > "$3/flmsgviewer3_8_Share/app_icon.png"; }
  _apps_venv() { mkdir -p "$(_apps_data_dir)/venvs/flmsgviewer/bin"; }
  flmsgviewer::install
  grep -qx "Icon=$dir/app_icon.png" "$APPS_DIR/flmsgviewer.desktop"
  [ -f "$dir/app_icon.png" ]
}

@test "removing an app whose entry has a stock icon leaves other icons alone" {
  demo_repo ragtime.png
  desktop_app_entry ragtime "Ragtime" "Chat" /bin/true
  app_icon_remove data2g
  [ -f "$HI/256x256/apps/amrron-ragtime.png" ]
}

@test "the ARDOP screen entry uses AmRRON's TNC icon; remove deletes it" {
  export XX_REPO_DIR="$REPO_ROOT"
  CAT_DATA["ardopcf|url"]="https://example.test/ardopcf-fixture"
  patch_fixture ardopcf ardopcf-fixture
  method_install ardopcf
  grep -qx 'Icon=amrron-ardopcf' "$APPS_DIR/ardopcf.desktop"
  cmp "$ASSETS/tnc_icon-128.png" "$HI/128x128/apps/amrron-ardopcf.png"
  method_remove ardopcf
  [ ! -e "$HI/128x128/apps/amrron-ardopcf.png" ]
}

@test "with XDG_DATA_HOME elsewhere, the menu entry and its icon both go there" {
  demo_repo ragtime.png
  export XDG_DATA_HOME="$BATS_TEST_TMPDIR/data"
  desktop_app_entry ragtime "Ragtime" "Chat" /bin/true
  grep -qx 'Icon=amrron-ragtime' "$XDG_DATA_HOME/applications/ragtime.desktop"
  [ -f "$XDG_DATA_HOME/icons/hicolor/256x256/apps/amrron-ragtime.png" ]
  [ ! -e "$APPS_DIR/ragtime.desktop" ]
  app_icon_remove ragtime
  [ ! -e "$XDG_DATA_HOME/icons/hicolor/256x256/apps/amrron-ragtime.png" ]
}

# old_entry <id>: a menu entry as an earlier version wrote it (no Icon= line).
old_entry() {
  mkdir -p "$APPS_DIR"
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec=/bin/true\nTerminal=false\n' "$1" > "$APPS_DIR/$1.desktop"
}

@test "apps_menu_refresh: entries from an earlier version get their icon; QtTermTCP gets its entry" {
  export XX_REPO_DIR="$REPO_ROOT"
  state_set ragtime 0.6.0-beta config ok
  state_set ardopcf 1.0.4.1.3 config ok
  state_set qttermtcp 20260218 config ok
  old_entry ragtime
  old_entry ardopcf
  printf 'Icon=mail-send-receive\n' >> "$APPS_DIR/ardopcf.desktop"
  old_entry yaac
  mkdir -p "$(_apps_tgt)/bin"
  printf '#!/bin/sh\n' > "$(_apps_bin_path QtTermTCP)"
  chmod +x "$(_apps_bin_path QtTermTCP)"
  run -0 apps_menu_refresh
  grep -qx 'Icon=amrron-ragtime' "$APPS_DIR/ragtime.desktop"
  grep -qx 'Name=ragtime' "$APPS_DIR/ragtime.desktop"
  [ "$(grep -c '^Icon=' "$APPS_DIR/ardopcf.desktop")" = 1 ]
  grep -qx 'Icon=amrron-ardopcf' "$APPS_DIR/ardopcf.desktop"
  [ -f "$HI/256x256/apps/amrron-ragtime.png" ]
  grep -qx 'Icon=amrron-qttermtcp' "$APPS_DIR/qttermtcp.desktop"
  # yaac is not installed (no state row): its entry is left alone.
  ! grep -q '^Icon=' "$APPS_DIR/yaac.desktop"
  # A second run changes nothing.
  local before
  before="$(cat "$APPS_DIR/ragtime.desktop")"
  run -0 apps_menu_refresh
  [ "$(cat "$APPS_DIR/ragtime.desktop")" = "$before" ]
}

@test "amrron update --apps gives an earlier version's menu entries their icons" {
  export XX_REPO_DIR="$REPO_ROOT" XX_CATALOG="$REPO_ROOT/apps.sh"
  state_set ragtime 0.6.0-beta config ok
  old_entry ragtime
  run "$REPO_ROOT/bin/dispatch" update --apps
  grep -qx 'Icon=amrron-ragtime' "$APPS_DIR/ragtime.desktop"
  [ -f "$HI/256x256/apps/amrron-ragtime.png" ]
}

# --- re-review A, B, C: the refresh edits only what is ours -------------------

@test "refresh leaves a user's own Icon= alone (file untouched)" {
  export XX_REPO_DIR="$REPO_ROOT"
  state_set ragtime 0.6.0-beta config ok
  old_entry ragtime
  : > "$BATS_TEST_TMPDIR/mine.png"
  printf 'Icon=%s\n' "$BATS_TEST_TMPDIR/mine.png" >> "$APPS_DIR/ragtime.desktop"
  touch -d '2020-01-01' "$APPS_DIR/ragtime.desktop"
  before="$(stat -c '%i %Y' "$APPS_DIR/ragtime.desktop")"
  run -0 apps_menu_refresh
  [ "$(stat -c '%i %Y' "$APPS_DIR/ragtime.desktop")" = "$before" ]
  grep -qx "Icon=$BATS_TEST_TMPDIR/mine.png" "$APPS_DIR/ragtime.desktop"
}

@test "refresh replaces an Icon= path that no longer exists, and a generic icon we wrote" {
  export XX_REPO_DIR="$REPO_ROOT"
  state_set ragtime 0.6.0-beta config ok
  state_set yaac 20261115 config ok
  old_entry ragtime
  printf 'Icon=/no/such/icon.png\n' >> "$APPS_DIR/ragtime.desktop"
  old_entry yaac
  printf 'Icon=applications-other\n' >> "$APPS_DIR/yaac.desktop"
  run -0 apps_menu_refresh
  grep -qx 'Icon=amrron-ragtime' "$APPS_DIR/ragtime.desktop"
  grep -qx 'Icon=amrron-yaac' "$APPS_DIR/yaac.desktop"
}

@test "refresh edits only the [Desktop Entry] group: inserts after its header, other groups untouched" {
  export XX_REPO_DIR="$REPO_ROOT"
  state_set ragtime 0.6.0-beta config ok
  mkdir -p "$APPS_DIR"
  printf '[Desktop Entry]\nType=Application\nName=Ragtime\nExec=/bin/true\n\n[Desktop Action new]\nName=New\nIcon=document-new\nExec=/bin/true --new\n' > "$APPS_DIR/ragtime.desktop"
  chmod 600 "$APPS_DIR/ragtime.desktop"
  run -0 apps_menu_refresh
  [ "$(cat "$APPS_DIR/ragtime.desktop")" = "$(printf '[Desktop Entry]\nIcon=amrron-ragtime\nType=Application\nName=Ragtime\nExec=/bin/true\n\n[Desktop Action new]\nName=New\nIcon=document-new\nExec=/bin/true --new')" ]
  [ "$(stat -c %a "$APPS_DIR/ragtime.desktop")" = 600 ]
}

@test "refresh replaces our old Icon= in place, keeping line order" {
  export XX_REPO_DIR="$REPO_ROOT"
  state_set ardopcf 1.0.4.1.3 config ok
  mkdir -p "$APPS_DIR"
  printf '[Desktop Entry]\nName=ARDOP screen\nIcon=mail-send-receive\nTerminal=true\n' > "$APPS_DIR/ardopcf.desktop"
  run -0 apps_menu_refresh
  [ "$(cat "$APPS_DIR/ardopcf.desktop")" = "$(printf '[Desktop Entry]\nName=ARDOP screen\nIcon=amrron-ardopcf\nTerminal=true')" ]
}

@test "refresh skips a symlinked menu entry and leaves the link and its target alone" {
  export XX_REPO_DIR="$REPO_ROOT"
  state_set ragtime 0.6.0-beta config ok
  mkdir -p "$APPS_DIR"
  printf '[Desktop Entry]\nName=Ragtime\n' > "$BATS_TEST_TMPDIR/target.desktop"
  ln -s "$BATS_TEST_TMPDIR/target.desktop" "$APPS_DIR/ragtime.desktop"
  run -0 apps_menu_refresh
  [ -L "$APPS_DIR/ragtime.desktop" ]
  [ "$(cat "$BATS_TEST_TMPDIR/target.desktop")" = "$(printf '[Desktop Entry]\nName=Ragtime')" ]
}

@test "refresh: when the icon cannot be copied, an existing Icon= is kept" {
  export XX_REPO_DIR="$REPO_ROOT"
  state_set ardopcf 1.0.4.1.3 config ok
  mkdir -p "$APPS_DIR"
  printf '[Desktop Entry]\nName=ARDOP screen\nIcon=mail-send-receive\n' > "$APPS_DIR/ardopcf.desktop"
  printf 'x' > "$HOME/.local/share/icons"
  run -0 apps_menu_refresh
  grep -qx 'Icon=mail-send-receive' "$APPS_DIR/ardopcf.desktop"
}

@test "reinstall: when the icon cannot be copied, the entry keeps the icon it had" {
  demo_repo ragtime.png
  mkdir -p "$APPS_DIR"
  printf '[Desktop Entry]\nName=Ragtime\nIcon=amrron-ragtime\n' > "$APPS_DIR/ragtime.desktop"
  printf 'x' > "$HOME/.local/share/icons"
  run -0 desktop_app_entry ragtime "Ragtime" "Chat" /bin/true
  grep -qx 'Icon=amrron-ragtime' "$APPS_DIR/ragtime.desktop"
}

@test "an icon already installed byte for byte is not copied again and the cache is not rebuilt" {
  demo_repo ragtime.png
  mkdir -p "$HI"
  : > "$HI/icon-theme.cache"
  app_icon_install ragtime
  touch -d '2020-01-01' "$HI/256x256/apps/amrron-ragtime.png"
  : > "$STUB_LOG"
  app_icon_install ragtime
  [ "$_M_ICON" = amrron-ragtime ]
  [ "$(stat -c %Y "$HI/256x256/apps/amrron-ragtime.png")" = "$(date -d '2020-01-01' +%s)" ]
  ! grep -q gtk-update-icon-cache "$STUB_LOG"
}

@test "refresh does not rewrite an entry whose Icon= is already right" {
  export XX_REPO_DIR="$REPO_ROOT"
  state_set ragtime 0.6.0-beta config ok
  old_entry ragtime
  run -0 apps_menu_refresh
  touch -d '2020-01-01' "$APPS_DIR/ragtime.desktop"
  before="$(stat -c '%i %Y' "$APPS_DIR/ragtime.desktop")"
  run -0 apps_menu_refresh
  [ "$(stat -c '%i %Y' "$APPS_DIR/ragtime.desktop")" = "$before" ]
}
