#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain XX_REPO_DIR="$REPO_ROOT"
  for l in brand core ui state journal identity modes; do source "$REPO_ROOT/lib/$l.sh"; done
  xx_paths_init
  log_init
  export XX_UNIT_DIR="$HOME/.config/systemd/user"
  export XX_RIGCTLD_BIN="$BATS_TEST_TMPDIR/rigctld"
  printf '#!/bin/sh\n' > "$XX_RIGCTLD_BIN"; chmod +x "$XX_RIGCTLD_BIN"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nprintf "js8call\\n" >> "%s"\n' "$STUB_LOG" > "$BATS_TEST_TMPDIR/bin/js8call"
  chmod +x "$BATS_TEST_TMPDIR/bin/js8call"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  D="$REPO_ROOT/bin/dispatch"
}

radio_conf() {  # radio_conf <ptt> <cat_dev>
  printf 'XX_RIG_MODEL=1049\nXX_RIG_BAUD=38400\nXX_CAT_DEV=%s\nXX_PTT_METHOD=%s\nXX_PTT_DEV=none\nXX_AUDIO_IN=plughw:1,0\nXX_AUDIO_OUT=plughw:1,0\n' \
    "${2:-/dev/radio-cat}" "${1:-cat}" > "$XX_CONFIG_DIR/radio.conf"
}

line_no() { grep -n -- "$1" "$STUB_LOG" | head -1 | cut -d: -f1; }

@test "grid_from_latlon: Spokane is DN17gp" {
  run grid_from_latlon 47.6588 -117.4260
  [ "$status" -eq 0 ]; [ "$output" = DN17gp ]
}
@test "grid_from_latlon: 0 0 is JJ00aa" {
  run grid_from_latlon 0 0
  [ "$output" = JJ00aa ]
}
@test "grid_from_latlon: poles and date line stay inside the grid" {
  run grid_from_latlon 90 180
  [ "$output" = RR99xx ]
  run grid_from_latlon -90 -180
  [ "$output" = AA00aa ]
}
@test "grid_from_latlon: non-numbers and out-of-range are rejected" {
  run grid_from_latlon abc 1
  [ "$status" -ne 0 ]
  run grid_from_latlon 91 0
  [ "$status" -ne 0 ]
}

@test "mode: unknown mode exits 2 and lists the valid ones" {
  run "$D" mode bogus
  [ "$status" -eq 2 ]
  [[ "$output" == *winlink-ardop* ]]; [[ "$output" == *packet* ]]
}
@test "mode: no radio.conf says run radio first, exit 1" {
  run "$D" mode js8
  [ "$status" -eq 1 ]
  [[ "$output" == *"run: $XX_PREFIX radio first"* ]]
  [ ! -s "$STUB_LOG" ]
}
@test "mode: switching stops the old mode's units before starting the new" {
  radio_conf cat
  printf 'winlink-ardop\n' > "$XX_STATE_DIR/mode"
  run "$D" mode js8
  [ "$status" -eq 0 ]
  a="$(line_no 'systemctl --user stop amrron-ardop.service amrron-pat.service')"
  b="$(line_no 'systemctl --user start amrron-rigctld.service')"
  [ -n "$a" ]; [ -n "$b" ]; [ "$a" -lt "$b" ]
  [ "$(cat "$XX_STATE_DIR/mode")" = js8 ]
}
@test "mode: rigctld unit uses the private Hamlib with model, device and baud" {
  radio_conf cat
  run "$D" mode js8
  [ "$status" -eq 0 ]
  grep -Fq "ExecStart=$XX_RIGCTLD_BIN -m 1049 -r /dev/radio-cat -s 38400" "$XX_UNIT_DIR/amrron-rigctld.service"
}
@test "mode: stopped units' files are removed, shared ones kept" {
  radio_conf cat
  "$D" mode winlink-ardop
  [ -f "$XX_UNIT_DIR/amrron-ardop.service" ]
  "$D" mode js8
  [ ! -f "$XX_UNIT_DIR/amrron-ardop.service" ]
  [ -f "$XX_UNIT_DIR/amrron-rigctld.service" ]
}
@test "mode: no rigctld without CAT" {
  radio_conf vox none
  run "$D" mode js8
  [ "$status" -eq 0 ]
  run grep -q 'amrron-rigctld' "$STUB_LOG"
  [ "$status" -ne 0 ]
  [ ! -f "$XX_UNIT_DIR/amrron-rigctld.service" ]
}
@test "mode: ardop unit has audio devices and no CAT port" {
  radio_conf cat
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  grep -Fq 'ardopcf 8515 plughw:1,0 plughw:1,0' "$XX_UNIT_DIR/amrron-ardop.service"
  run grep -q -- ' -c ' "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
  grep -q 'pat http' "$XX_UNIT_DIR/amrron-pat.service"
}
@test "mode: direwolf is started with -c on its rendered config" {
  radio_conf vox none
  mkdir -p "$XDG_CONFIG_HOME/direwolf"; : > "$XDG_CONFIG_HOME/direwolf/direwolf.conf"
  run "$D" mode packet
  [ "$status" -eq 0 ]
  grep -Fq 'direwolf -c %h/.config/direwolf/direwolf.conf' "$XX_UNIT_DIR/amrron-direwolf.service"
}
@test "mode: direwolf without a config explains how to make one" {
  radio_conf vox none
  run "$D" mode packet
  [ "$status" -eq 1 ]
  [[ "$output" == *"Dire Wolf"* ]]
  run grep -q 'start' "$STUB_LOG"
  [ "$status" -ne 0 ]
}
@test "mode: VARA without its launcher says run vara first" {
  radio_conf cat
  run "$D" mode winlink-vara
  [ "$status" -eq 1 ]
  [[ "$output" == *"run: $XX_PREFIX vara first"* ]]
}
@test "mode: VARA with a prefix starts rigctld, vara-hf and pat" {
  radio_conf cat
  mkdir -p "$XX_DATA_DIR/bin"; printf '#!/bin/sh\n' > "$XX_DATA_DIR/bin/$XX_PREFIX-vara-hf"; chmod +x "$XX_DATA_DIR/bin/$XX_PREFIX-vara-hf"
  export DISPLAY=:0
  run "$D" mode winlink-vara
  [ "$status" -eq 0 ]
  grep -Fq 'systemctl --user start amrron-rigctld.service amrron-vara-hf.service amrron-pat.service' "$STUB_LOG"
  grep -Fq "ExecStart=$XX_DATA_DIR/bin/$XX_PREFIX-vara-hf" "$XX_UNIT_DIR/amrron-vara-hf.service"
  grep -Fq 'systemctl --user import-environment DISPLAY' "$STUB_LOG"
}
@test "mode: launches the GUI app, and kills a conflicting one after YES" {
  radio_conf cat
  export XX_YES=1 PGREP_STUB_RUNNING="wsjtx"
  run "$D" mode js8
  [ "$status" -eq 0 ]
  grep -Fq 'pkill -x wsjtx' "$STUB_LOG"
  for _ in 1 2 3 4 5 6 7 8 9 10; do grep -qx js8call "$STUB_LOG" && break; sleep 0.3; done
  grep -qx js8call "$STUB_LOG"
}
@test "mode: declining the kill changes nothing" {
  radio_conf cat
  export PGREP_STUB_RUNNING="wsjtx"
  run "$D" mode js8 < /dev/null
  [ "$status" -eq 1 ]
  run grep -q 'pkill' "$STUB_LOG"
  [ "$status" -ne 0 ]
  [ ! -e "$XX_STATE_DIR/mode" ]
}
@test "mode off: stops and removes what was started" {
  radio_conf cat
  "$D" mode winlink-ardop
  : > "$STUB_LOG"
  run "$D" mode off
  [ "$status" -eq 0 ]
  grep -Fq 'systemctl --user stop amrron-rigctld.service amrron-ardop.service amrron-pat.service' "$STUB_LOG"
  [ ! -e "$XX_STATE_DIR/mode" ]
  [ -z "$(ls "$XX_UNIT_DIR")" ]
}
@test "mode off works without radio.conf and says so when nothing is active" {
  run "$D" mode off
  [ "$status" -eq 0 ]
  [[ "$output" == *"No mode is active"* ]]
}
@test "mode status: shows the active mode and its units" {
  radio_conf cat
  "$D" mode winlink-ardop
  run "$D" mode status
  [ "$status" -eq 0 ]
  [[ "$output" == *winlink-ardop* ]]; [[ "$output" == *amrron-pat.service* ]]
}

@test "grid: shows the saved grid" {
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87up\nXX_NAME_OP=Pat\n' > "$XX_CONFIG_DIR/user.conf"
  run "$D" grid
  [ "$status" -eq 0 ]; [[ "$output" == *CN87up* ]]
}
@test "grid: sets a valid grid and keeps callsign" {
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87up\nXX_NAME_OP=Pat\n' > "$XX_CONFIG_DIR/user.conf"
  run "$D" grid dn17gp
  [ "$status" -eq 0 ]
  grep -qx 'XX_GRID=DN17gp' "$XX_CONFIG_DIR/user.conf"
  grep -qx 'XX_CALL=KD7ABC' "$XX_CONFIG_DIR/user.conf"
}
@test "grid: an invalid grid is refused, exit 2" {
  run "$D" grid ZZ99
  [ "$status" -eq 2 ]
  [ ! -e "$XX_CONFIG_DIR/user.conf" ]
}
@test "grid --gps: a TPV fix is converted and saved" {
  export XX_YES=1 GPSPIPE_STUB_OUT='{"class":"VERSION"}
{"class":"TPV","mode":3,"lat":47.6588,"lon":-117.4260}'
  run "$D" grid --gps
  [ "$status" -eq 0 ]
  grep -qx 'XX_GRID=DN17gp' "$XX_CONFIG_DIR/user.conf"
  grep -Fq 'gpspipe -w -n 10' "$STUB_LOG"
}
@test "grid --gps: no TPV times out with the window message" {
  export XX_GPS_TIMEOUT=1 GPSPIPE_STUB_OUT='{"class":"VERSION"}'
  run "$D" grid --gps
  [ "$status" -eq 1 ]
  [[ "$output" == *"no GPS fix — go near a window"* ]]
}
