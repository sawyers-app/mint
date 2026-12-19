#!/usr/bin/env bats
# Phase 1.2 L1: the "AmRRON" folder in the Cinnamon app menu (lib/menu.sh).
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester
  for l in brand core ui state journal download catalog methods menu; do
    source "$REPO_ROOT/lib/$l.sh"
  done
  export XX_REPO_DIR="$REPO_ROOT"
  xx_paths_init
  log_init
  export XX_LINT_PARTIAL=yes
  cat_load "$REPO_ROOT/tests/fixtures/apps-mini.sh"
  APPS="$XDG_DATA_HOME/applications"
  SYS="$BATS_TEST_TMPDIR/usr-share-applications"
  FP="$BATS_TEST_TMPDIR/flatpak-exports"
  export XX_APPLICATIONS_DIRS="$APPS:$SYS:$FP"
  mkdir -p "$APPS" "$SYS" "$FP"
  MENU="$XDG_CONFIG_HOME/menus/applications-merged/amrron.menu"
  DIRS="$XDG_DATA_HOME/desktop-directories"
}

entry() { # entry <file> <Exec> [extra line]
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec=%s\n%s\n' "${1##*/}" "$2" "${3:-}" > "$1"
}

installed_with_entries() {
  state_set wsjtx 1.0 apt ok
  state_set js8call 2.3.1 deb ok
  state_set gridtracker 1.0 flatpak ok
  state_set hamclock 1.0 apt ok
  entry "$SYS/wsjtx.desktop" "wsjtx"
  entry "$SYS/js8call-x.desktop" "/usr/bin/js8call %F"
  entry "$FP/org.example.GridTracker.desktop" "/usr/bin/flatpak run org.example.GridTracker"
  entry "$SYS/hamclock.desktop" "hamclock"
}

# _block <section-name>: the <Menu> block of that submenu, one line.
_block() { tr -d '\n' < "$MENU" | grep -o "<Menu>[[:space:]]*<Name>$1</Name>.*" | sed 's#</Menu>.*##'; }

@test "section: from the app's category, or its own menu field" {
  [ "$(menu_section wsjtx)" = digital ]
  [ "$(menu_section vara)" = winlink ]
  [ "$(menu_section hamclock)" = utilities ]
  CAT_DATA["hamclock|menu"]=maps
  [ "$(menu_section hamclock)" = maps ]
  CAT_DATA["hamclock|cat"]=desktop
  unset 'CAT_DATA[hamclock|menu]'
  [ "$(menu_section hamclock)" = utilities ]
}

@test "refresh: each section is its own top-level menu category (AmRRON · <section>), listing each installed app's own entry" {
  installed_with_entries
  CAT_DATA["hamclock|menu"]=maps
  menu_refresh
  [ -f "$MENU" ]
  grep -q '<!DOCTYPE Menu PUBLIC "-//freedesktop//DTD Menu 1.0//EN"' "$MENU"
  # Sections sit directly under Applications: no wrapping AmRRON folder (Cinnamon's menu
  # would flatten that into one category).
  run -1 grep -q '<Name>AmRRON</Name>' "$MENU"
  run -1 grep -q 'amrron.directory' "$MENU"
  [[ "$(tr -d '\n ' < "$MENU")" == *"<Name>Applications</Name><Menu><Name>AmRRONDigitalModes</Name>"* ]]
  b="$(_block 'AmRRON Digital Modes')"
  [[ "$b" == *"<Directory>amrron-digital.directory</Directory>"* ]]
  [[ "$b" == *"<Filename>wsjtx.desktop</Filename>"* ]]
  [[ "$b" == *"<Filename>js8call-x.desktop</Filename>"* ]]
  [[ "$b" == *"<Filename>org.example.GridTracker.desktop</Filename>"* ]]
  b="$(_block 'AmRRON Maps and GPS')"
  [[ "$b" == *"<Filename>hamclock.desktop</Filename>"* ]]
  # Only sections with apps get a category.
  run -1 grep -q 'AmRRON Winlink' "$MENU"
  [ ! -e "$DIRS/amrron.directory" ]
  grep -q '^Type=Directory$' "$DIRS/amrron-digital.directory"
  grep -q '^Name=AmRRON · Digital Modes$' "$DIRS/amrron-digital.directory"
  grep -q '^Name=AmRRON · Maps and GPS$' "$DIRS/amrron-maps.directory"
  [ ! -e "$DIRS/amrron-winlink.directory" ]
}

@test "refresh: the parent folder an earlier version wrote (amrron.directory) is removed" {
  installed_with_entries
  mkdir -p "$DIRS"
  printf '[Desktop Entry]\nType=Directory\nName=AmRRON\n' > "$DIRS/amrron.directory"
  menu_refresh
  [ ! -e "$DIRS/amrron.directory" ]
}

@test "refresh: every menu entry an apt/deb app's packages ship is listed (gps: xgps and xgpsspeed)" {
  export DPKG_STUB_LIST_DIR="$BATS_TEST_TMPDIR/lists"
  mkdir -p "$DPKG_STUB_LIST_DIR"
  state_set hamclock 1.0 apt ok
  CAT_DATA["hamclock|pkg"]="hamclock hamclock-tools"
  CAT_DATA["hamclock|menu"]=maps
  printf '/usr/bin/hamclock\n/usr/share/applications/xhc.desktop\n/usr/share/applications/xhc-hidden.desktop\n' > "$DPKG_STUB_LIST_DIR/hamclock.list"
  printf '/usr/share/applications/xhc-speed.desktop\n/usr/share/doc/x.desktop\n' > "$DPKG_STUB_LIST_DIR/hamclock-tools.list"
  entry "$SYS/xhc.desktop" "xhamclock"
  entry "$SYS/xhc-speed.desktop" "xhcspeed"
  entry "$SYS/xhc-hidden.desktop" "xhc --helper" "NoDisplay=true"
  menu_refresh
  b="$(_block 'AmRRON Maps and GPS')"
  [[ "$b" == *"<Filename>xhc.desktop</Filename>"* ]]
  [[ "$b" == *"<Filename>xhc-speed.desktop</Filename>"* ]]
  [[ "$b" != *"xhc-hidden"* ]]
  [[ "$b" != *"x.desktop<"* ]]
}

@test "refresh: a source build's own menu entries (in /opt/<id>-<ver>) are all listed (fldigi and flarq)" {
  export XX_OPT_DIR="$BATS_TEST_TMPDIR/opt"
  state_set hamclock 1.0 source ok
  CAT_DATA["hamclock|method"]=source
  CAT_DATA["hamclock|ver"]=1.0
  mkdir -p "$XX_OPT_DIR/hamclock-1.0/share/applications"
  entry "$XX_OPT_DIR/hamclock-1.0/share/applications/hc-a.desktop" "hc-a"
  entry "$XX_OPT_DIR/hamclock-1.0/share/applications/hc-b.desktop" "hc-b"
  cp "$XX_OPT_DIR/hamclock-1.0/share/applications/"*.desktop "$SYS/"
  menu_refresh
  b="$(_block 'AmRRON Utilities')"
  [[ "$b" == *"<Filename>hc-a.desktop</Filename>"* ]]
  [[ "$b" == *"<Filename>hc-b.desktop</Filename>"* ]]
}

@test "refresh: a downloaded .deb whose install script adds its entry with xdg-desktop-menu (<pkg>-*.desktop) is listed (PFTE)" {
  # jpackage .debs (PFTE) ship the entry under /opt and copy it in from postinst, so
  # dpkg's file list has none; the copy is named <vendor>-<name>.desktop, vendor = pkg.
  export DPKG_STUB_LIST_DIR="$BATS_TEST_TMPDIR/lists"
  mkdir -p "$DPKG_STUB_LIST_DIR"
  state_set hamclock 1.0 deb ok
  CAT_DATA["hamclock|method"]=deb
  CAT_DATA["hamclock|pkg"]=hamclock
  unset 'CAT_DATA[hamclock|bin]'
  printf '/opt/hamclock/lib/hamclock-Ham_Clock.desktop\n' > "$DPKG_STUB_LIST_DIR/hamclock.list"
  entry "$SYS/hamclock-Ham_Clock.desktop" '"/opt/hamclock/bin/Ham Clock"'
  entry "$SYS/hamclockother.desktop" "hamclockother"
  menu_refresh
  b="$(_block 'AmRRON Utilities')"
  [[ "$b" == *"<Filename>hamclock-Ham_Clock.desktop</Filename>"* ]]
  [[ "$b" != *"hamclockother"* ]]
  menu_index
  [ "$(menu_app_entry hamclock)" = "$SYS/hamclock-Ham_Clock.desktop" ]
}

@test "refresh: apps' own menu entries are never copied or changed (package updates keep working)" {
  installed_with_entries
  before="$(cat "$SYS/wsjtx.desktop")"
  menu_refresh
  [ "$(cat "$SYS/wsjtx.desktop")" = "$before" ]
  [ -z "$(ls -A "$APPS")" ]
}

@test "refresh: apps without a menu entry, hidden entries and failed installs are left out" {
  state_set wsjtx 1.0 apt ok
  state_set js8call 2.3.1 deb failed:network
  entry "$SYS/wsjtx.desktop" "wsjtx" "NoDisplay=true"
  entry "$SYS/js8call.desktop" "js8call"
  menu_refresh
  [ ! -e "$MENU" ]
}

@test "refresh: VARA launchers go in Winlink" {
  entry "$APPS/amrron-vara-hf.desktop" "wine vara.exe"
  menu_refresh
  b="$(_block 'AmRRON Winlink')"
  [[ "$b" == *"<Filename>amrron-vara-hf.desktop</Filename>"* ]]
}

@test "refresh: a removed app drops out; with nothing left the folder and its files are removed" {
  installed_with_entries
  menu_refresh
  state_del wsjtx
  menu_refresh
  run -1 grep -q 'wsjtx.desktop' "$MENU"
  grep -q 'js8call-x.desktop' "$MENU"
  for id in js8call gridtracker hamclock; do state_del "$id"; done
  menu_refresh
  [ ! -e "$MENU" ]
  [ -z "$(ls -A "$DIRS" 2>/dev/null)" ]
}

@test "refresh: a menu folder file someone else put in desktop-directories is never removed" {
  installed_with_entries
  menu_refresh
  mkdir -p "$DIRS"; echo mine > "$DIRS/other.directory"
  for id in wsjtx js8call gridtracker hamclock; do state_del "$id"; done
  menu_refresh
  [ "$(cat "$DIRS/other.directory")" = mine ]
}

@test "refresh: file names are XML-escaped" {
  state_set wsjtx 1.0 apt ok
  entry "$SYS/w&<x>.desktop" "wsjtx"
  menu_refresh
  grep -q '<Filename>w&amp;&lt;x&gt;.desktop</Filename>' "$MENU"
}

@test "refresh: Cinnamon's menu-merge link is created when missing, never replaced" {
  installed_with_entries
  menu_refresh
  [ -L "$XDG_CONFIG_HOME/menus/cinnamon-applications-merged" ]
  [ "$(readlink "$XDG_CONFIG_HOME/menus/cinnamon-applications-merged")" = "$XDG_CONFIG_HOME/menus/applications-merged" ]
  rm "$XDG_CONFIG_HOME/menus/cinnamon-applications-merged"
  mkdir "$XDG_CONFIG_HOME/menus/cinnamon-applications-merged"
  menu_refresh
  [ -d "$XDG_CONFIG_HOME/menus/cinnamon-applications-merged" ]
  [ ! -L "$XDG_CONFIG_HOME/menus/cinnamon-applications-merged" ]
}

@test "refresh: a write problem is a warning with a fix, never a failed install" {
  installed_with_entries
  mkdir -p "$XDG_CONFIG_HOME/menus"
  : > "$XDG_CONFIG_HOME/menus/applications-merged"   # a file where the folder should be
  run menu_refresh
  [ "$status" -eq 0 ]
  [[ "$output" == *"AmRRON menu categories"* ]]
  [[ "$output" == *"amrron setup"* ]]
}

@test "the real catalog: every app's section is a known one; rig control and GPS have their own" {
  cat_load "$REPO_ROOT/apps.sh"
  local id s
  for id in $(cat_ids); do
    s="$(menu_section "$id")"
    [[ " $CAT_VALID_MENUS " == *" $s "* ]] || { echo "$id -> $s"; false; }
  done
  [ "$(menu_section flrig)" = rig ]
  [ "$(menu_section gps)" = maps ]
  [ "$(menu_section vicinae)" = utilities ]
}

# --- wiring into amrron setup ----------------------------------------------------------

_load_setup() {
  source "$REPO_ROOT/lib/preflight.sh"
  source "$REPO_ROOT/lib/runner.sh"   # setup --remove holds sudo (run_sudo_hold), as bin/dispatch loads it
  source "$REPO_ROOT/lib/identity.sh"
  source "$REPO_ROOT/lib/template.sh"
  source "$REPO_ROOT/lib/updatecheck.sh"
  source "$REPO_ROOT/cmd/setup.sh"
  export XX_DESKTOP_DIR="$HOME/Desktop"
  echo no > "$XX_STATE_DIR/desktop-shortcuts"
  run_install() { local id; for id in "$@"; do state_set "$id" 1.0 apt ok; done; }
  template_render_all() { :; }
  _setup_core_pending() { :; }
}

@test "setup: an install run refreshes the AmRRON menu categories" {
  _load_setup
  entry "$SYS/wsjtx.desktop" "wsjtx"
  _setup_run wsjtx
  grep -q '<Filename>wsjtx.desktop</Filename>' "$MENU"
}

@test "setup: a run with nothing to install still brings the menu folder up to date" {
  _load_setup
  state_set wsjtx 1.0 apt ok
  entry "$SYS/wsjtx.desktop" "wsjtx"
  _setup_run
  grep -q '<Filename>wsjtx.desktop</Filename>' "$MENU"
}

@test "setup --remove: the removed app leaves the menu folder" {
  _load_setup
  installed_with_entries
  menu_refresh
  _setup_remove_job() { rm -f "$FP/org.example.GridTracker.desktop"; }
  export XX_YES=1
  _setup_remove gridtracker
  run -1 grep -q 'GridTracker' "$MENU"
  grep -q 'wsjtx.desktop' "$MENU"
}
