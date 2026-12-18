#!/usr/bin/env bats
# Phase 1.2 L1: opt-in Caps Lock -> Hyper (keyd) and Cinnamon keyboard shortcuts.
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester
  unset XX_YES
  for l in brand core ui state journal download catalog methods runner keys; do
    source "$REPO_ROOT/lib/$l.sh"
  done
  export XX_REPO_DIR="$REPO_ROOT"
  xx_paths_init
  log_init
  export XX_KEYD_DIR="$BATS_TEST_TMPDIR/etc-keyd"
  export XX_SYSTEMD_SYSTEM_DIR="$BATS_TEST_TMPDIR/etc-systemd-system"
  export XX_STOW_TARGET="$BATS_TEST_TMPDIR/usr-local"
  mkdir -p "$XX_STOW_TARGET/bin"
  printf '#!/bin/sh\nprintf "keyd %%s\\n" "$*" >> "%s"\nexit "${KEYD_STUB_RC:-0}"\n' "$STUB_LOG" > "$XX_STOW_TARGET/bin/keyd"
  chmod +x "$XX_STOW_TARGET/bin/keyd"
  export DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
  HELPER="$REPO_ROOT/config/keys/amrron-cinnamon-shortcut.sh"
  CUSTOM=org.cinnamon.desktop.keybindings.custom-keybinding:/org/cinnamon/desktop/keybindings/custom-keybindings
}

# ---- the Cinnamon shortcut helper ------------------------------------------------------

@test "helper: add makes the first free customN slot (the names Cinnamon's settings expect)" {
  bash "$HELPER" add "Open Vicinae" "<Alt>space" "/home/u/.local/bin/vicinae toggle"
  [ "$(gsettings get org.cinnamon.desktop.keybindings custom-list)" = "['__dummy__', 'custom0']" ]
  [ "$(gsettings get "$CUSTOM/custom0/" name)" = "'Open Vicinae'" ]
  [ "$(gsettings get "$CUSTOM/custom0/" command)" = "'/home/u/.local/bin/vicinae toggle'" ]
  [ "$(gsettings get "$CUSTOM/custom0/" binding)" = "['<Alt>space']" ]
}

@test "helper: a gap in the numbers is reused; the same name twice updates its slot" {
  gsettings set org.cinnamon.desktop.keybindings custom-list "['custom0', 'custom2']"
  bash "$HELPER" add "Open Vicinae" "<Alt>space" "vicinae toggle"
  [ "$(gsettings get org.cinnamon.desktop.keybindings custom-list)" = "['custom0', 'custom2', 'custom1']" ]
  bash "$HELPER" add "Open Vicinae" "<Super>space" "vicinae toggle"
  [ "$(gsettings get org.cinnamon.desktop.keybindings custom-list)" = "['custom0', 'custom2', 'custom1', '__dummy__']" ]
  [ "$(gsettings get "$CUSTOM/custom1/" binding)" = "['<Super>space']" ]
}

@test "helper: quotes and backslashes in a command are stored safely" {
  bash "$HELPER" add "Odd" "<Alt>F9" "it's \\ odd"
  [ "$(gsettings get "$CUSTOM/custom0/" command)" = "'it\\'s \\\\ odd'" ]
}

@test "helper: del removes only that shortcut and resets its slot" {
  gsettings set org.cinnamon.desktop.keybindings custom-list "['custom0']"
  gsettings set "$CUSTOM/custom0/" name "'Mine'"
  bash "$HELPER" add "Open Vicinae" "<Alt>space" "vicinae toggle"
  bash "$HELPER" del "Open Vicinae"
  [ "$(gsettings get org.cinnamon.desktop.keybindings custom-list)" = "['custom0']" ]
  [ "$(gsettings get "$CUSTOM/custom0/" name)" = "'Mine'" ]
  [ "$(gsettings get "$CUSTOM/custom1/" name)" = "''" ]
  grep -q "gsettings reset $CUSTOM/custom1/ binding" "$STUB_LOG"
  # Gone already: nothing to do, still success.
  bash "$HELPER" del "Open Vicinae"
}

@test "helper: wm-free takes Alt+Space off the window menu; wm-restore puts it back once" {
  gsettings set org.cinnamon.desktop.keybindings.wm activate-window-menu "['<Alt>space', '<Alt>F3']"
  bash "$HELPER" wm-free "<Alt>space"
  [ "$(gsettings get org.cinnamon.desktop.keybindings.wm activate-window-menu)" = "['<Alt>F3']" ]
  bash "$HELPER" wm-restore "<Alt>space"
  bash "$HELPER" wm-restore "<Alt>space"
  [ "$(gsettings get org.cinnamon.desktop.keybindings.wm activate-window-menu)" = "['<Alt>F3', '<Alt>space']" ]
  bash "$HELPER" wm-free "<Alt>space"
  bash "$HELPER" wm-free "<Alt>space"
  [ "$(gsettings get org.cinnamon.desktop.keybindings.wm activate-window-menu)" = "['<Alt>F3']" ]
}

@test "helper: conflicts lists other uses of the keys (not the window menu, not our own name)" {
  run bash "$HELPER" conflicts "<Alt>space" "Open Vicinae"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  gsettings set org.cinnamon.desktop.keybindings.media-keys terminal "['<Alt>Space']"
  gsettings set org.cinnamon.desktop.keybindings custom-list "['custom0', 'custom1']"
  gsettings set "$CUSTOM/custom0/" name "'Launcher'"
  gsettings set "$CUSTOM/custom0/" binding "['<Alt>space']"
  gsettings set "$CUSTOM/custom1/" name "'Open Vicinae'"
  gsettings set "$CUSTOM/custom1/" binding "['<Alt>space']"
  run bash "$HELPER" conflicts "<Alt>space" "Open Vicinae"
  [ "$status" -eq 0 ]
  [[ "$output" == *"media-keys terminal"* ]]
  [[ "$output" == *"custom shortcut 'Launcher'"* ]]
  [[ "$output" != *"Open Vicinae"* ]]
}

@test "helper: available is false off Cinnamon" {
  bash "$HELPER" available
  GSETTINGS_STUB_NO_CINNAMON=1 run bash "$HELPER" available
  [ "$status" -ne 0 ]
}

# ---- keys_shortcut_set / keys_shortcut_unset (journaled) ---------------------------------

@test "shortcut: Alt+Space is taken off the window menu with a warning, then bound; both journaled" {
  run keys_shortcut_set "Open Vicinae" "<Alt>space" "vicinae toggle"
  [ "$status" -eq 0 ]
  [[ "$output" == *"window menu"* ]]
  [[ "$output" == *"right-click"* ]]
  [ "$(gsettings get org.cinnamon.desktop.keybindings.wm activate-window-menu)" = "@as []" ]
  [ "$(gsettings get "$CUSTOM/custom0/" binding)" = "['<Alt>space']" ]
  [ "$(journal_list install | grep -c 'amrron-cinnamon-shortcut.sh')" -eq 2 ]
}

@test "shortcut: unset gives the keys back to the window menu and removes the shortcut" {
  keys_shortcut_set "Open Vicinae" "<Alt>space" "vicinae toggle"
  keys_shortcut_unset "Open Vicinae" "<Alt>space" "vicinae toggle"
  [ "$(gsettings get org.cinnamon.desktop.keybindings.wm activate-window-menu)" = "['<Alt>space']" ]
  [ "$(gsettings get org.cinnamon.desktop.keybindings custom-list)" = "['__dummy__']" ]
  [ -z "$(journal_list install)" ]
}

@test "shortcut: window menu already elsewhere: nothing to free, no warning" {
  gsettings set org.cinnamon.desktop.keybindings.wm activate-window-menu "['<Alt>F3']"
  run keys_shortcut_set "Open Vicinae" "<Alt>space" "vicinae toggle"
  [ "$status" -eq 0 ]
  [[ "$output" != *"window menu"* ]]
  [ "$(journal_list install | grep -c 'wm-free')" -eq 0 ]
}

@test "shortcut: keys already used elsewhere are left alone, with what to do" {
  gsettings set org.cinnamon.desktop.keybindings.media-keys terminal "['<Alt>space']"
  run keys_shortcut_set "Open Vicinae" "<Alt>space" "vicinae toggle"
  [ "$status" -eq 0 ]
  [[ "$output" == *"already used"* ]]
  [[ "$output" == *"Keyboard"* ]]
  [ "$(gsettings get org.cinnamon.desktop.keybindings.wm activate-window-menu)" = "['<Alt>space']" ]
  [ -z "$(journal_list install)" ]
}

@test "shortcut: not Cinnamon, or no desktop session: a note on doing it by hand, no change" {
  GSETTINGS_STUB_NO_CINNAMON=1 run keys_shortcut_set "Open Vicinae" "<Alt>space" "vicinae toggle"
  [ "$status" -eq 0 ]
  [[ "$output" == *"vicinae toggle"* ]]
  unset DBUS_SESSION_BUS_ADDRESS
  run keys_shortcut_set "Open Vicinae" "<Alt>space" "vicinae toggle"
  [ "$status" -eq 0 ]
  [[ "$output" == *"from your desktop"* ]]
  [ -z "$(journal_list install)" ]
}

# ---- Caps Lock -> Hyper (keyd) ---------------------------------------------------------

@test "hyper on: keyd config and service written through the journal, service started" {
  run keys_hyper_on
  [ "$status" -eq 0 ]
  grep -qx 'capslock = layer(hyper)' "$XX_KEYD_DIR/default.conf"
  grep -qx '\[hyper:C-A-M-S\]' "$XX_KEYD_DIR/default.conf"
  grep -qx '\*' "$XX_KEYD_DIR/default.conf"
  grep -qx "ExecStart=$XX_STOW_TARGET/bin/keyd" "$XX_SYSTEMD_SYSTEM_DIR/keyd.service"
  grep -q '^systemctl enable keyd$' "$STUB_LOG"
  [ "$(keys_hyper_status)" = on ]
  [[ "$output" == *"Backspace+Escape+Enter"* ]]
}

@test "hyper off: undoes exactly that (service off, files gone); Caps Lock is normal again" {
  keys_hyper_on
  : > "$STUB_LOG"
  run keys_hyper_off
  [ "$status" -eq 0 ]
  grep -q '^systemctl disable keyd$' "$STUB_LOG"
  [ ! -e "$XX_KEYD_DIR/default.conf" ]
  [ ! -e "$XX_SYSTEMD_SYSTEM_DIR/keyd.service" ]
  [ "$(keys_hyper_status)" = off ]
  [ -z "$(journal_list hyper)" ]
}

@test "hyper: on twice and off twice are harmless" {
  keys_hyper_on
  n="$(journal_list hyper | wc -l)"
  run keys_hyper_on
  [ "$status" -eq 0 ]
  [[ "$output" == *"already"* ]]
  [ "$(journal_list hyper | wc -l)" -eq "$n" ]
  keys_hyper_off
  run keys_hyper_off
  [ "$status" -eq 0 ]
  [[ "$output" == *"already"* ]]
}

@test "hyper on: your own keyd settings are never replaced" {
  mkdir -p "$XX_KEYD_DIR"; echo '[ids]' > "$XX_KEYD_DIR/laptop.conf"
  run keys_hyper_on
  [ "$status" -eq 1 ]
  [[ "$output" == *"laptop.conf"* ]]
  [[ "$output" == *"capslock = layer(hyper)"* ]]
  [ ! -e "$XX_KEYD_DIR/default.conf" ]
  [ -z "$(journal_list hyper)" ]
}

@test "hyper on: keyd already switched on by someone else is left alone" {
  export SYSTEMCTL_STUB_ENABLED=keyd
  run keys_hyper_on
  [ "$status" -eq 1 ]
  [[ "$output" == *"already"* ]]
  [ -z "$(journal_list hyper)" ]
}

@test "hyper on: keyd not installed is reported with the command that installs it" {
  rm "$XX_STOW_TARGET/bin/keyd"
  run keys_hyper_on
  [ "$status" -eq 1 ]
  [[ "$output" == *"amrron setup --only keyd"* ]]
}

@test "hyper: off by default; nothing about keyd changes unless you turn it on" {
  [ "$(keys_hyper_status)" = off ]
  [ ! -e "$XX_KEYD_DIR/default.conf" ]
}

# ---- amrron keys -----------------------------------------------------------------------

_load_cmd() { source "$REPO_ROOT/cmd/keys.sh"; }

@test "amrron keys --help explains Hyper in one line, through the dispatcher" {
  run "$REPO_ROOT/bin/dispatch" keys --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"--hyper on"* ]]
  [[ "$output" == *"Hyper"* ]]
  run "$REPO_ROOT/bin/dispatch" keys --hyper maybe
  [ "$status" -eq 2 ]
}

@test "amrron keys --hyper on installs keyd first when it is missing" {
  _load_cmd
  rm "$XX_STOW_TARGET/bin/keyd"
  run_install() {
    echo "run_install $*" >> "$STUB_LOG"
    printf '#!/bin/sh\n' > "$XX_STOW_TARGET/bin/keyd"; chmod +x "$XX_STOW_TARGET/bin/keyd"
  }
  cat_load "$REPO_ROOT/apps.sh"
  run cmd_main --hyper on
  [ "$status" -eq 0 ]
  grep -q '^run_install keyd$' "$STUB_LOG"
  [ "$(keys_hyper_status)" = on ]
}

@test "amrron keys --hyper on: keyd that will not install stops with a fix" {
  _load_cmd
  rm "$XX_STOW_TARGET/bin/keyd"
  run_install() { return 3; }
  cat_load "$REPO_ROOT/apps.sh"
  run cmd_main --hyper on
  [ "$status" -eq 1 ]
  [[ "$output" == *"amrron log"* ]]
  [ "$(keys_hyper_status)" = off ]
}

@test "amrron keys --status and --hyper off" {
  _load_cmd
  run cmd_main --status
  [ "$status" -eq 0 ]
  [[ "$output" == *"off"* ]]
  keys_hyper_on
  run cmd_main --status
  [[ "$output" == *"on"* ]]
  run cmd_main --hyper off
  [ "$status" -eq 0 ]
  [ "$(keys_hyper_status)" = off ]
}

@test "amrron keys with no options: explains, asks, and does nothing on no" {
  _load_cmd
  run cmd_main <<< "n"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Hyper"* ]]
  [ "$(keys_hyper_status)" = off ]
  run cmd_main <<< "y"
  [ "$status" -eq 0 ]
  [ "$(keys_hyper_status)" = on ]
}

# ---- the keyd app (catalog) -------------------------------------------------------------

@test "keyd: catalog row is optional, pinned, built from source with only bin/ linked" {
  cat_load "$REPO_ROOT/apps.sh"
  [ "$(cat_get keyd easy)" = no ]
  [ "$(cat_get keyd method)" = source ]
  [ "$(cat_get keyd ver)" = 2.6.0 ]
  [ "$(cat_get keyd sha256)" = 697089681915b89d9e98caf93d870dbd4abce768af8a647d54650a6a90744e26 ]
  [ "$(cat_get keyd url)" = https://github.com/rvaiya/keyd/archive/refs/tags/v2.6.0.tar.gz ]
  [ "$(cat_get keyd stow_only)" = bin ]
  [[ "$(cat_get keyd note)" == *"amrron keys"* ]]
}

@test "keyd: installing it switches nothing on (Caps Lock unchanged until you opt in)" {
  cat_load "$REPO_ROOT/apps.sh"
  m_source_install() { echo "m_source_install $*" >> "$STUB_LOG"; }
  keyd::install
  grep -q '^m_source_install keyd$' "$STUB_LOG"
  run -1 grep -q '^systemctl enable' "$STUB_LOG"
  [ ! -e "$XX_KEYD_DIR/default.conf" ]
  grep -q 'groupadd --system keyd' "$STUB_LOG"
}

@test "keyd: removing it turns Hyper off first" {
  cat_load "$REPO_ROOT/apps.sh"
  keys_hyper_on
  m_source_remove() { echo "m_source_remove $*" >> "$STUB_LOG"; }
  keyd::remove
  [ "$(keys_hyper_status)" = off ]
  grep -q '^m_source_remove keyd$' "$STUB_LOG"
}

# ---- review fixes (Phase 1.2 L1 fix round 1) ---------------------------------------------

_line() { grep -n -- "$1" "$STUB_LOG" | head -n 1 | cut -d: -f1; }

@test "I3 helper: a change that does not stick (no session bus) is an error, not a silent success" {
  GSETTINGS_STUB_NO_COMMIT=1 run bash "$HELPER" add "Vicinae (amrron)" "<Alt>space" "vicinae toggle"
  [ "$status" -ne 0 ]
  [[ "$output" == *"did not stick"* ]]
  bash "$HELPER" add "Vicinae (amrron)" "<Alt>space" "vicinae toggle"
  GSETTINGS_STUB_NO_COMMIT=1 run bash "$HELPER" del "Vicinae (amrron)"
  [ "$status" -ne 0 ]
  GSETTINGS_STUB_NO_COMMIT=1 run bash "$HELPER" wm-free "<Alt>space"
  [ "$status" -ne 0 ]
}

@test "I3 unset: no session bus keeps the journal rows and says to run the removal from the desktop" {
  keys_shortcut_set "Vicinae (amrron)" "<Alt>space" "vicinae toggle"
  unset DBUS_SESSION_BUS_ADDRESS
  run keys_shortcut_unset "Vicinae (amrron)" "<Alt>space" "vicinae toggle" vicinae
  [ "$status" -eq 0 ]
  [[ "$output" == *"from your desktop"* ]]
  [[ "$output" == *"amrron setup --remove vicinae"* ]]
  [ "$(journal_list install | grep -c 'amrron-cinnamon-shortcut.sh')" -eq 2 ]
}

@test "I3 unset: a gsettings change that does not stick keeps the rows to retry" {
  keys_shortcut_set "Vicinae (amrron)" "<Alt>space" "vicinae toggle"
  GSETTINGS_STUB_NO_COMMIT=1 run keys_shortcut_unset "Vicinae (amrron)" "<Alt>space" "vicinae toggle"
  [ "$status" -ne 0 ]
  [ "$(journal_list install | grep -c 'amrron-cinnamon-shortcut.sh')" -eq 2 ]
}

@test "I2 helper: find-command reports a shortcut that already runs a command, whatever its name" {
  gsettings set org.cinnamon.desktop.keybindings custom-list "['custom0']"
  gsettings set "$CUSTOM/custom0/" name "'Vicinae'"
  gsettings set "$CUSTOM/custom0/" command "'/usr/local/bin/vicinae toggle'"
  gsettings set "$CUSTOM/custom0/" binding "['<Super>space']"
  run bash "$HELPER" find-command "vicinae toggle"
  [ "$status" -eq 0 ]
  [ "$output" = "Vicinae	<Super>space" ]
  run bash "$HELPER" find-command "vicinae toggle" "Vicinae"
  [ -z "$output" ]
}

@test "I2 set: your own shortcut that already opens the launcher is left alone (no journal row)" {
  gsettings set org.cinnamon.desktop.keybindings custom-list "['custom0']"
  gsettings set "$CUSTOM/custom0/" name "'Vicinae'"
  gsettings set "$CUSTOM/custom0/" command "'vicinae toggle'"
  gsettings set "$CUSTOM/custom0/" binding "['<Super>space']"
  run keys_shortcut_set "Vicinae (amrron)" "<Alt>space" "/home/u/.local/bin/vicinae toggle" "" "vicinae toggle"
  [ "$status" -eq 0 ]
  [[ "$output" == *"already open"* ]]
  [[ "$output" == *"Super+Space"* ]]
  [ -z "$(journal_list install)" ]
  [ "$(gsettings get org.cinnamon.desktop.keybindings custom-list)" = "['custom0']" ]
  [ "$(gsettings get org.cinnamon.desktop.keybindings.wm activate-window-menu)" = "['<Alt>space']" ]
}

@test "I2 set: a slot with our name but no journal row is someone else's: it counts as a conflict" {
  gsettings set org.cinnamon.desktop.keybindings custom-list "['custom0']"
  gsettings set "$CUSTOM/custom0/" name "'Vicinae (amrron)'"
  gsettings set "$CUSTOM/custom0/" command "'something else'"
  gsettings set "$CUSTOM/custom0/" binding "['<Alt>space']"
  run keys_shortcut_set "Vicinae (amrron)" "<Alt>space" "vicinae toggle"
  [[ "$output" == *"already used"* ]]
  [ -z "$(journal_list install)" ]
}

@test "set: our shortcut deleted by hand is added again on reinstall" {
  keys_shortcut_set "Vicinae (amrron)" "<Alt>space" "vicinae toggle"
  bash "$HELPER" del "Vicinae (amrron)"
  keys_shortcut_set "Vicinae (amrron)" "<Alt>space" "vicinae toggle"
  bash "$HELPER" has "Vicinae (amrron)"
  [ "$(journal_list install | grep -c ' add ')" -eq 1 ]
}

@test "M5 helper: conflicts also sees Cinnamon's own top-level keys and the menu applet hotkey" {
  gsettings set org.cinnamon.desktop.keybindings looking-glass-keybinding "['<Alt>space']"
  run bash "$HELPER" conflicts "<Alt>space"
  [[ "$output" == *"looking-glass-keybinding"* ]]
  [[ "$output" != *"custom-list"* ]]
  gsettings reset org.cinnamon.desktop.keybindings looking-glass-keybinding
  mkdir -p "$XDG_CONFIG_HOME/cinnamon/spices/menu@cinnamon.org"
  printf '{\n "overlay-key": {\n  "type": "keybinding",\n  "value": "Super_L::<Alt>space"\n }\n}\n' \
    > "$XDG_CONFIG_HOME/cinnamon/spices/menu@cinnamon.org/0.json"
  run bash "$HELPER" conflicts "<Alt>space"
  [[ "$output" == *"menu applet"* ]]
}

@test "M1 hyper: enable and start are separate undo steps; off stops, disables, then removes files" {
  keys_hyper_on
  grep -q '^systemctl enable keyd$' "$STUB_LOG"
  grep -q '^systemctl start keyd$' "$STUB_LOG"
  [ "$(_line '^systemctl enable keyd$')" -lt "$(_line '^systemctl start keyd$')" ]
  : > "$STUB_LOG"
  keys_hyper_off
  stop="$(_line '^systemctl stop keyd$')"; dis="$(_line '^systemctl disable keyd$')"
  unit="$(_line "^sudo rm -f $XX_SYSTEMD_SYSTEM_DIR/keyd.service$")"; conf="$(_line "^sudo rm -f $XX_KEYD_DIR/default.conf$")"
  rel="$(grep -n '^systemctl daemon-reload$' "$STUB_LOG" | tail -n 1 | cut -d: -f1)"
  [ "$stop" -lt "$dis" ] && [ "$dis" -lt "$unit" ] && [ "$unit" -lt "$conf" ] && [ "$conf" -lt "$rel" ]
}

@test "M2 hyper: keyd checks the settings before it starts; a rejected file is undone at once" {
  KEYD_STUB_RC=1 run keys_hyper_on
  [ "$status" -eq 1 ]
  [[ "$output" == *"keyd did not accept"* ]]
  grep -q "^keyd check $XX_KEYD_DIR/default.conf$" "$STUB_LOG"
  run -1 grep -q '^systemctl enable' "$STUB_LOG"
  [ ! -e "$XX_KEYD_DIR/default.conf" ]
  [ -z "$(journal_list hyper)" ]
}

@test "M3 doctor: Hyper on with keyd running is fine; keyd not running is a problem with a fix" {
  source "$REPO_ROOT/cmd/doctor.sh"
  keys_hyper_on
  run _doctor_keys
  [[ "$output" == *"Caps Lock Hyper key"* ]]
  [[ "$output" != *"✗"* ]]
  _DOCTOR_BAD=0
  SYSTEMCTL_STUB_INACTIVE=keyd run _doctor_keys
  [[ "$output" == *"keyd is not running"* ]]
  [[ "$output" == *"sudo systemctl restart keyd"* ]]
  [[ "$output" == *"amrron keys --hyper off"* ]]
}

@test "M3 doctor: Vicinae's Alt+Space shortcut gone while recorded is a problem with a fix" {
  source "$REPO_ROOT/cmd/doctor.sh"
  keys_shortcut_set "Vicinae (amrron)" "<Alt>space" "vicinae toggle"
  run _doctor_keys
  [[ "$output" != *"✗"* ]]
  bash "$HELPER" del "Vicinae (amrron)"
  run _doctor_keys
  [[ "$output" == *"Alt+Space"* ]]
  [[ "$output" == *"amrron setup --reinstall --only vicinae"* ]]
}

@test "M3 doctor: nothing about keys is shown when neither was set up" {
  source "$REPO_ROOT/cmd/doctor.sh"
  run _doctor_keys
  [ -z "$output" ]
}

@test "M6: config/ (the shortcut helper, the Conky scripts) is in the default lint scope" {
  grep -qE '^  for p in .* config .*; do$' "$REPO_ROOT/dev/lint"
}
