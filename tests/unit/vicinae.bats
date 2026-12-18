#!/usr/bin/env bats
# Phase 1.2 L1: Vicinae installed the way vicinae.com's installer does it (pinned),
# opened with Alt+Space, started at login, with an optional settings template.
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester
  for l in brand core ui state journal download catalog methods keys; do
    source "$REPO_ROOT/lib/$l.sh"
  done
  unset XX_REPO_DIR DISPLAY WAYLAND_DISPLAY
  xx_paths_init
  log_init
  export XX_REPO_DIR="$REPO_ROOT"
  export XX_FAIL_FILE="$BATS_TEST_TMPDIR/fail-class"
  export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
  export XX_VICINAE_TEMPLATE_DIR="$BATS_TEST_TMPDIR/vicinae-templates"
  mkdir -p "$XX_VICINAE_TEMPLATE_DIR"
  cat_load "$REPO_ROOT/apps.sh"
  FX="$REPO_ROOT/tests/fixtures"
  CAT_DATA["vicinae|url"]="https://example.test/Vicinae-fixture.AppImage"
  CAT_DATA["vicinae|sha256"]="$(sha256sum "$FX/Vicinae-fixture.AppImage" | cut -d' ' -f1)"
  LIB="$HOME/.local/lib/vicinae"
  APPS="$XDG_DATA_HOME/applications"
  CUSTOM=org.cinnamon.desktop.keybindings.custom-keybinding:/org/cinnamon/desktop/keybindings/custom-keybindings
  LSTUB="$BATS_TEST_TMPDIR/lstub"; mkdir -p "$LSTUB"; PATH="$LSTUB:$PATH"
  printf '#!/bin/sh\nprintf "setsid %%s\\n" "$*" >> "%s"\n' "$STUB_LOG" > "$LSTUB/setsid"
  printf '#!/bin/sh\nprintf "update-desktop-database %%s\\n" "$*" >> "%s"\n' "$STUB_LOG" > "$LSTUB/update-desktop-database"
  chmod +x "$LSTUB"/*
}

@test "catalog: Vicinae is pinned, opens with Alt+Space, and says what does not work on X11" {
  cat_load "$REPO_ROOT/apps.sh"
  [ "$(cat_get vicinae ver)" = 0.31.2 ]
  [ "$(cat_get vicinae sha256)" = 187de8fa655a67d989ed9076df41a99306cb644ebcbdfdd90f0eefd6d0232b51 ]
  [ "$(cat_get vicinae easy)" = yes ]
  [ "$(cat_get vicinae url)" = https://github.com/vicinaehq/vicinae/releases/download/v0.31.2/Vicinae-x86_64.AppImage ]
  [[ "$(cat_get vicinae note)" == *Alt+Space* ]]
  [[ "$(cat_get vicinae note)" == *X11* ]]
  cat_has_fn vicinae install && cat_has_fn vicinae check && cat_has_fn vicinae remove && cat_has_fn vicinae configure
}

@test "install: unpacked into ~/.local/lib/vicinae with a vicinae command, like vicinae.com's installer" {
  run method_check vicinae
  [ "$status" -ne 0 ]
  method_install vicinae
  [ -x "$LIB/usr/bin/vicinae" ]
  [ "$(readlink "$HOME/.local/bin/vicinae")" = "$LIB/usr/bin/vicinae" ]
  method_check vicinae
  # Folders the AppImage ships without group/other access are opened up (their #2039).
  [ "$(stat -c %a "$LIB/usr/share/vicinae")" = 755 ]
  # Nothing left behind in the cache but the pinned download.
  [ -z "$(find "$XX_CACHE_DIR" -maxdepth 1 -name 'vicinae.*')" ]
}

@test "install: menu entries, URL handler, icon and themes; Exec points at the real program" {
  method_install vicinae
  grep -qx "Exec=$HOME/.local/bin/vicinae server --replace" "$APPS/vicinae.desktop"
  grep -qx "Exec=$HOME/.local/bin/vicinae toggle" "$APPS/vicinae.desktop"
  grep -qx "Exec=$HOME/.local/bin/vicinae %u" "$APPS/vicinae-url-handler.desktop"
  grep -q '^MimeType=x-scheme-handler/vicinae;' "$APPS/vicinae-url-handler.desktop"
  grep -q "^update-desktop-database $APPS$" "$STUB_LOG"
  [ -f "$XDG_DATA_HOME/icons/hicolor/512x512/apps/vicinae.png" ]
  [ -f "$XDG_DATA_HOME/vicinae/themes/fixture-dark.toml" ]
}

@test "install: starts at login (Cinnamon does not start the systemd user service), not as root" {
  method_install vicinae
  f="$XDG_CONFIG_HOME/autostart/amrron-vicinae.desktop"
  grep -qx "Exec=$HOME/.local/bin/vicinae server --replace" "$f"
  grep -qx 'NoDisplay=true' "$f"
  run -1 grep -q 'setcap\|modprobe\|sudo' "$STUB_LOG"
  [ ! -e "$XDG_DATA_HOME/systemd/user/vicinae.service" ]
}

@test "install: in a desktop session the launcher is started now; otherwise at next login" {
  method_install vicinae
  run -1 grep -q '^setsid' "$STUB_LOG"
  export DISPLAY=:0
  method_install vicinae
  grep -q "^setsid -f $HOME/.local/bin/vicinae server --replace$" "$STUB_LOG"
}

@test "install: a path with spaces is quoted in the menu entries" {
  export HOME="$BATS_TEST_TMPDIR/my home"
  mkdir -p "$HOME"
  APPS="$XDG_DATA_HOME/applications"
  method_install vicinae
  grep -qx "Exec=\"$HOME/.local/bin/vicinae\" toggle" "$APPS/vicinae.desktop"
}

@test "install: the AppImage an older amrron put in ~/Applications is replaced" {
  mkdir -p "$HOME/Applications" "$APPS"
  echo old > "$HOME/Applications/Vicinae.AppImage"
  printf '[Desktop Entry]\nExec="%s"\n' "$HOME/Applications/Vicinae.AppImage" > "$APPS/vicinae.desktop"
  method_install vicinae
  [ ! -e "$HOME/Applications/Vicinae.AppImage" ]
  run -1 grep -q 'Applications/Vicinae.AppImage' "$APPS/vicinae.desktop"
}

@test "install: reinstalling replaces the old program folder" {
  method_install vicinae
  echo stale > "$LIB/stale-file"
  method_install vicinae
  [ ! -e "$LIB/stale-file" ]
  method_check vicinae
}

@test "install: an unpacking failure is a clear error" {
  printf '#!/bin/sh\nexit 1\n' > "$BATS_TEST_TMPDIR/bad.AppImage"
  _m_fetch() { _M_FILE="$BATS_TEST_TMPDIR/bad.AppImage"; }
  run method_install vicinae
  [ "$status" -ne 0 ]
  [[ "$(cat "$XX_FAIL_FILE")" =~ ^(build|unknown|download)$ ]]
  [ ! -e "$LIB" ]
}

@test "remove: program, command, menu entries, icon, our themes and login entry go; your themes stay" {
  method_install vicinae
  echo mine > "$XDG_DATA_HOME/vicinae/themes/my-own.toml"
  method_remove vicinae
  [ ! -e "$LIB" ]
  [ ! -e "$HOME/.local/bin/vicinae" ]
  [ ! -e "$APPS/vicinae.desktop" ]
  [ ! -e "$APPS/vicinae-url-handler.desktop" ]
  [ ! -e "$XDG_DATA_HOME/icons/hicolor/512x512/apps/vicinae.png" ]
  [ ! -e "$XDG_DATA_HOME/vicinae/themes/fixture-dark.toml" ]
  [ -f "$XDG_DATA_HOME/vicinae/themes/my-own.toml" ]
  [ ! -e "$XDG_CONFIG_HOME/autostart/amrron-vicinae.desktop" ]
  run method_check vicinae
  [ "$status" -ne 0 ]
}

@test "configure: Alt+Space opens Vicinae (Cinnamon shortcut), and remove takes it back" {
  method_install vicinae
  run vicinae::configure
  [ "$status" -eq 0 ]
  [ "$(gsettings get "$CUSTOM/custom0/" command)" = "'$HOME/.local/bin/vicinae toggle'" ]
  [ "$(gsettings get "$CUSTOM/custom0/" binding)" = "['<Alt>space']" ]
  [[ "$output" == *"window menu"* ]]
  method_remove vicinae
  [ "$(gsettings get org.cinnamon.desktop.keybindings custom-list)" = "['__dummy__']" ]
  [ "$(gsettings get org.cinnamon.desktop.keybindings.wm activate-window-menu)" = "['<Alt>space']" ]
}

@test "template: none written yet (config/vicinae has no files): nothing changes, and the log says so" {
  method_install vicinae
  vicinae::configure
  [ ! -e "$XDG_CONFIG_HOME/vicinae/settings.json" ]
  grep -q 'No Vicinae template' "$XX_LOG_FILE"
}

@test "template: its files are imported into a new settings.json" {
  printf '{ "theme": { "name": "fixture-dark" } }\n' > "$XX_VICINAE_TEMPLATE_DIR/station.jsonc"
  printf '{ "keybinds": {} }\n' > "$XX_VICINAE_TEMPLATE_DIR/keys.json"
  method_install vicinae
  vicinae::configure
  cfg="$XDG_CONFIG_HOME/vicinae"
  [ "$(cat "$cfg/amrron-station.jsonc")" = '{ "theme": { "name": "fixture-dark" } }' ]
  [ -f "$cfg/amrron-keys.json" ]
  grep -q '"imports": \["amrron-keys.json", "amrron-station.jsonc"\]' "$cfg/settings.json"
}

@test "template: your own settings.json is never edited; you are told the line to add" {
  printf '{}\n' > "$XX_VICINAE_TEMPLATE_DIR/station.json"
  mkdir -p "$XDG_CONFIG_HOME/vicinae"
  echo '{ "mine": 1 }' > "$XDG_CONFIG_HOME/vicinae/settings.json"
  method_install vicinae
  run vicinae::configure
  [ "$status" -eq 0 ]
  [ "$(cat "$XDG_CONFIG_HOME/vicinae/settings.json")" = '{ "mine": 1 }' ]
  [[ "$output" == *'"imports": ["amrron-station.json"]'* ]]
  # Already imported: nothing to say.
  echo '{ "imports": ["amrron-station.json"] }' > "$XDG_CONFIG_HOME/vicinae/settings.json"
  run vicinae::configure
  [[ "$output" != *'"imports"'* ]]
}

@test "I2: your own Vicinae shortcut (made by hand before) is left alone, and stays after removal" {
  gsettings set org.cinnamon.desktop.keybindings custom-list "['custom0']"
  gsettings set "$CUSTOM/custom0/" name "'Vicinae'"
  gsettings set "$CUSTOM/custom0/" command "'vicinae toggle'"
  gsettings set "$CUSTOM/custom0/" binding "['<Super>space']"
  method_install vicinae
  run vicinae::configure
  [ "$status" -eq 0 ]
  [[ "$output" == *"already open Vicinae"* ]]
  [ "$(gsettings get org.cinnamon.desktop.keybindings custom-list)" = "['custom0']" ]
  [ "$(gsettings get "$CUSTOM/custom0/" binding)" = "['<Super>space']" ]
  method_remove vicinae
  [ "$(gsettings get org.cinnamon.desktop.keybindings custom-list)" = "['custom0']" ]
  [ "$(gsettings get "$CUSTOM/custom0/" name)" = "'Vicinae'" ]
}

@test "I2/I3: our shortcut is named 'Vicinae (amrron)'; removing without a desktop session keeps it on record" {
  method_install vicinae
  vicinae::configure
  [ "$(gsettings get "$CUSTOM/custom0/" name)" = "'Vicinae (amrron)'" ]
  unset DBUS_SESSION_BUS_ADDRESS
  run method_remove vicinae
  [ "$status" -eq 0 ]
  [[ "$output" == *"from your desktop"* ]]
  [ ! -e "$LIB" ]
  [ "$(journal_list install | grep -c 'amrron-cinnamon-shortcut.sh')" -eq 2 ]
}
