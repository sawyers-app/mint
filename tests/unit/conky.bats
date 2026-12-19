#!/usr/bin/env bats
# Tests for Task 17: Conky status panel (apps.sh conky::configure, amrron-status.sh).
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester
  for l in brand core ui state journal download catalog methods identity template; do
    source "$REPO_ROOT/lib/$l.sh"
  done
  export XX_REPO_DIR="$REPO_ROOT"
  xx_paths_init
  log_init
  cat_load "$REPO_ROOT/apps.sh"
  ST="$REPO_ROOT/config/conky/amrron-status.sh"
  CONF="$XDG_CONFIG_HOME/conky/$XX_NAME.conf"
  SECT="$XX_CONFIG_DIR/conky-sections"
  unset DISPLAY
  export XX_DEV_DIR="$BATS_TEST_TMPDIR/dev"
  mkdir -p "$XX_DEV_DIR"
}

@test "catalog: conky is a core easy apt app (conky-all)" {
  [ "$(cat_get conky pkg)" = conky-all ]
  [ "$(cat_get conky method)" = apt ]
  [ "$(cat_get conky core)" = yes ]
  [ "$(cat_get conky easy)" = yes ]
}

@test "configure: renders the conf with the callsign line and the mode line" {
  run conky::configure
  [ "$status" -eq 0 ]
  [ -f "$CONF" ]
  grep -q 'amrron-status.sh. call' "$CONF"
  grep -q 'amrron-status.sh. mode' "$CONF"
  grep -q 'own_window_type = .desktop.' "$CONF"
  grep -q 'undecorated,below,sticky,skip_taskbar,skip_pager' "$CONF"
  grep -q 'own_window_argb_value' "$CONF"
  grep -q "alignment = 'top_right'" "$CONF"
  run -1 grep -q '{{' "$CONF"
}

@test "configure: autostart entry with a 10 second delay" {
  run conky::configure
  [ "$status" -eq 0 ]
  F="$HOME/.config/autostart/$XX_NAME-conky.desktop"
  [ -f "$F" ]
  grep -qx 'X-GNOME-Autostart-Delay=10' "$F"
  grep -q '^Exec=conky ' "$F"
  grep -q -- "$XX_NAME.conf" "$F"
}

@test "configure: starts conky when a display is present, not otherwise" {
  run conky::configure
  [ "$status" -eq 0 ]
  run -1 grep -q '^conky' "$STUB_LOG"
  DISPLAY=:0 run conky::configure
  [ "$status" -eq 0 ]
  grep -q '^conky -d -c .*'"$XX_NAME"'.conf' "$STUB_LOG"
}

@test "sections: seeded on first configure, never overwritten" {
  run conky::configure
  [ -f "$SECT" ]
  grep -q 'call' "$SECT"
  printf 'My own|grid\n' > "$SECT"
  run conky::configure
  [ "$(cat "$SECT")" = "My own|grid" ]
}

@test "sections: edits reorder, remove and rename lines in the panel" {
  conky::configure
  printf '# mine\nMode|mode\nCallsign|call\nBogus|nope\n' > "$SECT"
  run conky::configure
  [ "$status" -eq 0 ]
  run -1 grep -q 'status.sh. grid' "$CONF"
  run -1 grep -q 'status.sh. radio' "$CONF"
  run -1 grep -q 'status.sh. nope' "$CONF"
  m="$(grep -n 'status.sh. mode' "$CONF" | cut -d: -f1)"
  c="$(grep -n 'status.sh. call' "$CONF" | cut -d: -f1)"
  [ "$m" -lt "$c" ]
}

@test "sections: default file offers UTC and local clocks" {
  conky::configure
  grep -q 'tztime UTC' "$CONF"
  grep -q '${time ' "$CONF"
}

@test "status: radio says not connected with no devices" {
  run "$ST" radio
  [ "$status" -eq 0 ]
  [ "$output" = "not connected" ]
}

@test "status: radio says connected when /dev/digirig or radio-cat exists" {
  touch "$XX_DEV_DIR/digirig"
  run "$ST" radio
  [ "$output" = connected ]
  rm "$XX_DEV_DIR/digirig"; touch "$XX_DEV_DIR/radio-cat"
  run "$ST" radio
  [ "$output" = connected ]
}

@test "status: battery prints AC with no battery and XX_ON_BATTERY unset" {
  unset XX_ON_BATTERY
  export XX_POWER_SUPPLY_DIR="$BATS_TEST_TMPDIR/ps"; mkdir -p "$XX_POWER_SUPPLY_DIR"
  run "$ST" battery
  [ "$status" -eq 0 ]
  [ "$output" = AC ]
}

@test "status: battery shows percent when discharging" {
  export XX_POWER_SUPPLY_DIR="$BATS_TEST_TMPDIR/ps"; mkdir -p "$XX_POWER_SUPPLY_DIR/BAT0"
  printf 'Battery\n' > "$XX_POWER_SUPPLY_DIR/BAT0/type"
  printf 'Discharging\n' > "$XX_POWER_SUPPLY_DIR/BAT0/status"
  printf '57\n' > "$XX_POWER_SUPPLY_DIR/BAT0/capacity"
  run "$ST" battery
  [ "$output" = "Battery 57%" ]
}

@test "status: call, grid, mode read the config and state files (parsed, not sourced)" {
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87up\nEVIL=$(touch %s/pwned)\n' "$BATS_TEST_TMPDIR" > "$XX_CONFIG_DIR/user.conf"
  run "$ST" call; [ "$output" = KD7ABC ]
  run "$ST" grid; [ "$output" = CN87up ]
  run "$ST" mode; [ "$output" = idle ]
  printf 'js8\n' > "$XX_STATE_DIR/mode"
  run "$ST" mode; [ "$output" = js8 ]
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
}

@test "status: unset callsign gives a hint, unknown field exits 2" {
  run "$ST" call
  [ "$status" -eq 0 ]
  [[ "$output" == *"amrron user"* ]]
  run "$ST" nope
  [ "$status" -eq 2 ]
}

@test "status: rig reads radio.conf and ip never blocks" {
  printf 'XX_RIG_NAME=FT-891\n' > "$XX_CONFIG_DIR/radio.conf"
  run "$ST" rig; [ "$output" = FT-891 ]
  s=$SECONDS
  run "$ST" ip
  [ "$status" -eq 0 ]
  [ -n "$output" ]
  [ $((SECONDS - s)) -lt 2 ]
}

@test "fix: status output is read as plain text (execi), never execpi" {
  printf 'XX_CALL=${exec touch x}\n' > "$XX_CONFIG_DIR/user.conf"
  conky::configure
  grep -q 'execi 5 ' "$CONF"
  run -1 grep -q 'execpi' "$CONF"
}

@test "fix: accent is the project accent FF8C00 and title comes from the brand" {
  conky::configure
  grep -q "color1 = 'FF8C00'" "$CONF"
  run -1 grep -qi 'F2A900' "$CONF"
  grep -q "AmRRON Station" "$CONF"
}

@test "fix: a label with ] is skipped" {
  conky::configure
  printf 'Bad]]|call\nOk|mode\n' > "$SECT"
  conky::configure
  run -1 grep -q 'status.sh. call' "$CONF"
  grep -q 'status.sh. mode' "$CONF"
}

@test "fix: paths with spaces are quoted in conky and autostart; odd paths refused" {
  export XDG_CONFIG_HOME="$BATS_TEST_TMPDIR/my conf"
  mkdir -p "$XDG_CONFIG_HOME"
  CONF="$XDG_CONFIG_HOME/conky/$XX_NAME.conf"
  export XX_REPO_DIR="$BATS_TEST_TMPDIR/my repo"
  mkdir -p "$XX_REPO_DIR/config"; cp -r "$REPO_ROOT/config/conky" "$XX_REPO_DIR/config/conky"
  cp -r "$REPO_ROOT/config/templates" "$XX_REPO_DIR/config/templates"
  xx_paths_init
  run conky::configure
  [ "$status" -eq 0 ]
  grep -q "execi 5 '$XX_REPO_DIR/config/conky/amrron-status.sh' call" "$CONF"
  grep -q "^Exec=conky -c \"$CONF\"" "$XDG_CONFIG_HOME/autostart/$XX_NAME-conky.desktop"
  export XX_REPO_DIR="$BATS_TEST_TMPDIR/bad}dir"
  mkdir -p "$XX_REPO_DIR/config"; cp -r "$REPO_ROOT/config/conky" "$XX_REPO_DIR/config/conky"
  cp -r "$REPO_ROOT/config/templates" "$XX_REPO_DIR/config/templates"
  run conky::configure
  [ "$status" -ne 0 ]
}

@test "notice: the panel shows an Update row only while update-available holds a release" {
  run -0 conky::configure
  grep -q "if_existing $XX_STATE_DIR/update-available" "$CONF"
  grep -q 'amrron-status.sh. update' "$CONF"
  run -0 env XX_STATE_DIR="$XX_STATE_DIR" XX_CONFIG_DIR="$XX_CONFIG_DIR" "$ST" update
  [ -z "$output" ]
  printf 'v0.2.0\n' > "$XX_STATE_DIR/update-available"
  run -0 env XX_STATE_DIR="$XX_STATE_DIR" XX_CONFIG_DIR="$XX_CONFIG_DIR" "$ST" update
  [ "$output" = "v0.2.0: amrron update" ]
  printf '${exec rm -rf ~}\n' > "$XX_STATE_DIR/update-available"
  run -0 env XX_STATE_DIR="$XX_STATE_DIR" XX_CONFIG_DIR="$XX_CONFIG_DIR" "$ST" update
  [ -z "$output" ]
}

@test "nocall: status shows NOCALL as no callsign and a blank grid as not set" {
  printf 'XX_CALL=NOCALL\nXX_GRID=\n' > "$XX_CONFIG_DIR/user.conf"
  run "$ST" call; [ "$output" = "NOCALL (listen only)" ]
  run "$ST" grid; [[ "$output" == *"no grid: run amrron grid"* ]]
}
