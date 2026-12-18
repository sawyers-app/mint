#!/usr/bin/env bats
# Phase 1.1 G5 item 9: optional "Put shortcuts on the desktop" in amrron setup.
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester
  unset XX_YES
  for l in brand core ui state journal download catalog methods identity template menu; do
    source "$REPO_ROOT/lib/$l.sh"
  done
  export XX_REPO_DIR="$REPO_ROOT"
  xx_paths_init
  log_init
  export XX_LINT_PARTIAL=yes
  cat_load "$REPO_ROOT/tests/fixtures/apps-mini.sh"
  source "$REPO_ROOT/cmd/setup.sh"
  APPS="$XDG_DATA_HOME/applications"
  SYS="$BATS_TEST_TMPDIR/usr-share-applications"
  FP="$BATS_TEST_TMPDIR/flatpak-exports"
  export XX_APPLICATIONS_DIRS="$APPS:$SYS:$FP"
  export XX_DESKTOP_DIR="$HOME/Desktop"
  mkdir -p "$APPS" "$SYS" "$FP" "$XX_DESKTOP_DIR"
  # gio stub: logs, GIO_STUB_RC forces a failure.
  LSTUB="$BATS_TEST_TMPDIR/lstub"; mkdir -p "$LSTUB"; PATH="$LSTUB:$PATH"
  printf '#!/bin/sh\nprintf "gio %%s\\n" "$*" >> "%s"\nexit "${GIO_STUB_RC:-0}"\n' "$STUB_LOG" > "$LSTUB/gio"
  chmod +x "$LSTUB/gio"
}

entry() { # entry <file> <Exec> [extra line]
  printf '[Desktop Entry]\nType=Application\nName=%s\nExec=%s\n%s\n' "${1##*/}" "$2" "${3:-}" > "$1"
}

# wsjtx (apt, bin=wsjtx) has a system entry; js8call (deb, bin=js8call) too, found by its
# Exec; gridtracker (flatpak) is found by its app id.
apps_with_entries() {
  state_set wsjtx 1.0 apt ok
  state_set js8call 2.3.1 deb ok
  state_set gridtracker 1.0 flatpak ok
  entry "$SYS/wsjtx.desktop" "wsjtx"
  entry "$SYS/js8call-x.desktop" "/usr/bin/js8call %F"
  entry "$FP/org.example.GridTracker.desktop" "/usr/bin/flatpak run org.example.GridTracker"
  entry "$SYS/hidden.desktop" "wsjtx --helper" "NoDisplay=true"
}

@test "offer: yes copies each installed app's menu entry, executable and trusted" {
  apps_with_entries
  run _setup_desktop_offer <<< "y"
  [ "$status" -eq 0 ]
  for f in wsjtx.desktop js8call-x.desktop org.example.GridTracker.desktop; do
    [ -x "$XX_DESKTOP_DIR/$f" ]
    grep -q "gio set $XX_DESKTOP_DIR/$f metadata::trusted true" "$STUB_LOG"
  done
  [ ! -e "$XX_DESKTOP_DIR/hidden.desktop" ]
  [ "$(cat "$XX_STATE_DIR/desktop-shortcuts")" = yes ]
}

@test "offer: no is remembered and says how to add them later" {
  apps_with_entries
  run _setup_desktop_offer <<< "n"
  [ "$status" -eq 0 ]
  [[ "$output" == *"setup --desktop-shortcuts"* ]]
  [ -z "$(ls -A "$XX_DESKTOP_DIR")" ]
  [ "$(cat "$XX_STATE_DIR/desktop-shortcuts")" = no ]
  : > "$STUB_LOG"
  run _setup_desktop_offer < /dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "offer: nothing to put on the desktop asks nothing" {
  state_set wsjtx 1.0 apt ok
  run _setup_desktop_offer < /dev/null
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [ ! -e "$XX_STATE_DIR/desktop-shortcuts" ]
}

@test "offer: once accepted, newly installed apps get a shortcut without asking; yours are never overwritten" {
  apps_with_entries
  printf 'yes\n' > "$XX_STATE_DIR/desktop-shortcuts"
  printf 'mine\n' > "$XX_DESKTOP_DIR/wsjtx.desktop"
  run _setup_desktop_offer < /dev/null
  [ "$status" -eq 0 ]
  [ "$(cat "$XX_DESKTOP_DIR/wsjtx.desktop")" = mine ]
  [ -f "$XX_DESKTOP_DIR/js8call-x.desktop" ]
}

@test "offer: under --yes nothing is asked and nothing added unless accepted before" {
  apps_with_entries
  XX_YES=1 run _setup_desktop_offer < /dev/null
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$XX_DESKTOP_DIR")" ]
  [ ! -e "$XX_STATE_DIR/desktop-shortcuts" ]
}

@test "offer: VARA launchers are included" {
  printf 'yes\n' > "$XX_STATE_DIR/desktop-shortcuts"
  entry "$APPS/amrron-vara-hf.desktop" "/home/x/.local/share/amrron/bin/vara-hf"
  run _setup_desktop_offer < /dev/null
  [ -f "$XX_DESKTOP_DIR/amrron-vara-hf.desktop" ]
}

@test "offer: gio failing is a note with what to do, not an error" {
  apps_with_entries
  export GIO_STUB_RC=1
  run _setup_desktop_offer <<< "y"
  [ "$status" -eq 0 ]
  [ -x "$XX_DESKTOP_DIR/wsjtx.desktop" ]
  [[ "$output" == *"Allow Launching"* ]]
}

@test "prune: a shortcut we made goes when its app's menu entry is gone; others stay" {
  apps_with_entries
  _setup_desktop_offer <<< "y"
  printf 'mine\n' > "$XX_DESKTOP_DIR/notes.desktop"
  rm "$SYS/wsjtx.desktop"
  run _setup_desktop_prune
  [ "$status" -eq 0 ]
  [ ! -e "$XX_DESKTOP_DIR/wsjtx.desktop" ]
  [ -f "$XX_DESKTOP_DIR/js8call-x.desktop" ]
  [ -f "$XX_DESKTOP_DIR/notes.desktop" ]
}

@test "setup --desktop-shortcuts: turns it on and adds them now" {
  apps_with_entries
  run cmd_main --desktop-shortcuts
  [ "$status" -eq 0 ]
  [ -f "$XX_DESKTOP_DIR/wsjtx.desktop" ]
  [ "$(cat "$XX_STATE_DIR/desktop-shortcuts")" = yes ]
}

# ---- review fixes ----

@test "review: Easy Install puts VARA on the desktop right after the VARA step" {
  apps_with_entries
  _setup_run() { _setup_desktop_offer; }
  _setup_sub() {
    [ "$1" != vara ] || entry "$APPS/amrron-vara-hf.desktop" "/home/x/.local/share/amrron/bin/vara-hf"
  }
  _setup_next() { :; }
  # desktop offer: yes; set up VARA: yes; set up radio: no
  run _setup_easy <<< $'y\ny\nn'
  [ "$status" -eq 0 ]
  [ -f "$XX_DESKTOP_DIR/wsjtx.desktop" ]
  [ -x "$XX_DESKTOP_DIR/amrron-vara-hf.desktop" ]
}

@test "review: no answer (end of input) is not saved as no; asked again next time" {
  apps_with_entries
  run _setup_desktop_offer < /dev/null
  [ "$status" -eq 0 ]
  [ ! -e "$XX_STATE_DIR/desktop-shortcuts" ]
  [ -z "$(ls -A "$XX_DESKTOP_DIR")" ]
}

@test "review: a long app list is shortened in the question" {
  run _setup_desktop_question A B C
  [ "$output" = "Put shortcuts on the desktop for A, B, C?" ]
  run _setup_desktop_question A B C D E F G
  [ "$output" = "Put shortcuts on the desktop for your 7 radio apps (A, B, C, …)?" ]
}

@test "review: prune leaves a file the user put in place of our shortcut" {
  apps_with_entries
  _setup_desktop_offer <<< "y"
  rm "$XX_DESKTOP_DIR/wsjtx.desktop"
  printf 'my own launcher\n' > "$XX_DESKTOP_DIR/wsjtx.desktop"
  rm "$SYS/wsjtx.desktop"
  run _setup_desktop_prune
  [ "$status" -eq 0 ]
  [ "$(cat "$XX_DESKTOP_DIR/wsjtx.desktop")" = "my own launcher" ]
  run -1 grep -q 'wsjtx.desktop' "$XX_STATE_DIR/desktop-shortcuts.list"
}
