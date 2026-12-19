#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain XX_REPO_DIR="$REPO_ROOT"
  for l in brand core ui state journal identity modes; do source "$REPO_ROOT/lib/$l.sh"; done
  xx_paths_init
  log_init
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"; mkdir -p "$XDG_RUNTIME_DIR"
  CAT="$BATS_TEST_TMPDIR/radio-cat"; PTT="$BATS_TEST_TMPDIR/radio-ptt"; : > "$CAT"; : > "$PTT"
  unset DISPLAY XAUTHORITY
  export XX_UNIT_DIR="$HOME/.config/systemd/user"
  export XX_RIGCTLD_BIN="$BATS_TEST_TMPDIR/rigctld"
  printf '#!/bin/sh\n' > "$XX_RIGCTLD_BIN"; chmod +x "$XX_RIGCTLD_BIN"
  cp "$XX_RIGCTLD_BIN" "$BATS_TEST_TMPDIR/rigctl"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nprintf "js8call\\n" >> "%s"\n' "$STUB_LOG" > "$BATS_TEST_TMPDIR/bin/js8call"
  chmod +x "$BATS_TEST_TMPDIR/bin/js8call"
  # socat (the ARDOP keying bridge) and xdg-open (opens the ARDOP web screen) only log.
  for b in socat xdg-open; do
    printf '#!/bin/sh\nprintf "%s %%s\\n" "$*" >> "%s"\n' "$b" "$STUB_LOG" > "$BATS_TEST_TMPDIR/bin/$b"
    chmod +x "$BATS_TEST_TMPDIR/bin/$b"
  done
  # The ALSA PulseAudio plugin Tri-Mode shares the sound card through.
  export XX_ALSA_CONF_D="$BATS_TEST_TMPDIR/alsa.conf.d"
  mkdir -p "$XX_ALSA_CONF_D"; : > "$XX_ALSA_CONF_D/50-pulseaudio.conf"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  D="$REPO_ROOT/bin/dispatch"
  # This login session already has the radio groups (tests that need a fresh login unset it).
  export ID_STUB_SESSION_GROUPS="tester users dialout audio plugdev"
  # No settle delay after starting the services.
  export XX_MODE_SETTLE=0 XX_MODE_KILL_WAIT=0
}

radio_conf() {  # radio_conf <ptt> [cat_dev] [ptt_dev]
  printf 'XX_RIG_MODEL=1049\nXX_RIG_BAUD=38400\nXX_CAT_DEV=%s\nXX_PTT_METHOD=%s\nXX_PTT_DEV=%s\nXX_AUDIO_IN=plughw:1,0\nXX_AUDIO_OUT=plughw:1,0\n' \
    "${2:-$CAT}" "${1:-cat}" "${3:-none}" > "$XX_CONFIG_DIR/radio.conf"
}

no_changes() {  # nothing was stopped, started or reloaded
  run grep -E 'systemctl --user (stop|start|try-restart|daemon-reload)' "$STUB_LOG"
  [ "$status" -ne 0 ]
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
  "$D" mode winlink-ardop
  : > "$STUB_LOG"
  run "$D" mode js8
  [ "$status" -eq 0 ]
  a="$(line_no 'systemctl --user stop amrron-ardop-cat.service amrron-ardop.service amrron-pat.service')"
  b="$(line_no 'systemctl --user start amrron-rigctld.service')"
  [ -n "$a" ]; [ -n "$b" ]; [ "$a" -lt "$b" ]
  [ "$(cat "$XX_STATE_DIR/mode")" = js8 ]
}
@test "mode: rigctld unit uses the private Hamlib with model, device and baud" {
  radio_conf cat
  run "$D" mode js8
  [ "$status" -eq 0 ]
  grep -Fq "ExecStart=$XX_RIGCTLD_BIN -m 1049 -r $CAT -s 38400 -C serial_handshake=None -P RIG -T 127.0.0.1 -t 4532" "$XX_UNIT_DIR/amrron-rigctld.service"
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
@test "mode: ardop unit has audio devices and keys through the rigctld bridge (never the radio's port); no web screen by default" {
  radio_conf cat
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  grep -Fq "amrron-ardop-run -c %t/amrron-ardop-cat:38400 -k 5420310A -u 5420300A -l $XX_LOG_DIR 8515 plughw:1,0 plughw:1,0" "$XX_UNIT_DIR/amrron-ardop.service"
  run grep -q -- ' -G ' "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
  run grep -Fq -- "$CAT" "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
  grep -q 'pat http' "$XX_UNIT_DIR/amrron-pat.service"
}
@test "mode: direwolf is started with -c on its rendered config" {
  radio_conf vox none
  mkdir -p "$XDG_CONFIG_HOME/direwolf"; : > "$XDG_CONFIG_HOME/direwolf/direwolf.conf"
  run "$D" mode packet
  [ "$status" -eq 0 ]
  grep -Fq "direwolf -c $XDG_CONFIG_HOME/direwolf/direwolf.conf" "$XX_UNIT_DIR/amrron-direwolf.service"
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
  run "$D" mode winlink-vara
  [ "$status" -eq 0 ]
  grep -Fq 'systemctl --user start amrron-rigctld.service amrron-vara-hf.service amrron-pat.service' "$STUB_LOG"
  grep -Fq "ExecStart=$XX_DATA_DIR/bin/$XX_PREFIX-vara-hf" "$XX_UNIT_DIR/amrron-vara-hf.service"
  run grep -q 'import-environment' "$STUB_LOG"
  [ "$status" -ne 0 ]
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
  grep -Fq 'systemctl --user stop amrron-rigctld.service amrron-ardop-cat.service amrron-ardop.service amrron-pat.service' "$STUB_LOG"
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

# ---- fix round 1 ----

@test "units: every rendered unit has the start limit and a 5s restart delay" {
  radio_conf cat
  mkdir -p "$XDG_CONFIG_HOME/direwolf" "$XX_DATA_DIR/bin"; : > "$XDG_CONFIG_HOME/direwolf/direwolf.conf"
  for v in hf fm; do printf '#!/bin/sh\n' > "$XX_DATA_DIR/bin/$XX_PREFIX-vara-$v"; chmod +x "$XX_DATA_DIR/bin/$XX_PREFIX-vara-$v"; done
  "$D" mode winlink-ardop; "$D" mode off
  for u in rigctld ardop-cat ardop pat direwolf vara-hf vara-fm; do
    f="$REPO_ROOT/config/templates/systemd/amrron-$u.service.tmpl"
    grep -qx 'StartLimitIntervalSec=60' "$f"
    grep -qx 'StartLimitBurst=3' "$f"
    grep -qx 'RestartSec=5' "$f"
  done
  "$D" mode winlink-ardop
  grep -qx 'StartLimitBurst=3' "$XX_UNIT_DIR/amrron-pat.service"
}
@test "mode: a CAT mode refuses to start when the radio's device is missing" {
  radio_conf cat "$BATS_TEST_TMPDIR/no-such-radio"
  run "$D" mode js8
  [ "$status" -eq 1 ]
  [[ "$output" == *"Plug in and power on the radio, then run: $XX_PREFIX mode js8"* ]]
  [ ! -e "$XX_UNIT_DIR/amrron-rigctld.service" ]
}
@test "mode: radio groups not active in this session -> log out first, nothing changes" {
  radio_conf cat
  export ID_STUB_SESSION_GROUPS="tester users"
  run "$D" mode winlink-ardop
  [ "$status" -eq 1 ]
  [[ "$output" == *"Log out and back in (so your account gets the radio permissions), then run \`$XX_PREFIX mode winlink-ardop\`"* ]]
  no_changes
  [ ! -e "$XX_STATE_DIR/mode" ]
}
@test "mode: a mode with no radio services does not need the radio groups" {
  radio_conf vox none
  export ID_STUB_SESSION_GROUPS="tester users"
  run "$D" mode js8
  [ "$status" -eq 0 ]
}
@test "mode: every started service is checked; one that does not stay up shows its log, mode not recorded" {
  radio_conf cat
  export SYSTEMCTL_STUB_INACTIVE=amrron-pat.service JOURNALCTL_STUB_OUT="pat: invalid addr format"
  run "$D" mode winlink-ardop
  [ "$status" -eq 1 ]
  grep -qx 'systemctl --user is-active amrron-rigctld.service' "$STUB_LOG"
  grep -qx 'systemctl --user is-active amrron-ardop.service' "$STUB_LOG"
  grep -qx 'journalctl --user -u amrron-pat.service -n 5 --no-pager' "$STUB_LOG"
  run grep -q 'journalctl --user -u amrron-rigctld.service' "$STUB_LOG"
  [ "$status" -ne 0 ]
  run "$D" mode winlink-ardop
  [[ "$output" == *"amrron-pat.service"* ]]
  [[ "$output" == *"invalid addr format"* ]]
  [[ "$output" == *"Fix"*"$XX_PREFIX mode winlink-ardop"* ]]
  [[ "$output" != *"Mode: winlink-ardop"* ]]
  [ ! -e "$XX_STATE_DIR/mode" ]
}
@test "mode: ardop modes warn when the firewall is off, not when it is on; other modes never" {
  radio_conf cat
  export XX_UFW_CONF="$BATS_TEST_TMPDIR/ufw.conf"
  printf 'ENABLED=no\nLOGLEVEL=low\n' > "$XX_UFW_CONF"
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  [[ "$output" == *"ardopcf accepts connections from your local network; turn on the firewall with \`$XX_PREFIX harden\`."* ]]
  printf 'ENABLED=yes\n' > "$XX_UFW_CONF"
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  [[ "$output" != *"ardopcf accepts"* ]]
  SYSTEMCTL_STUB_INACTIVE=ufw run "$D" mode winlink-ardop
  [[ "$output" == *"ardopcf accepts"* ]]
  printf 'ENABLED=no\n' > "$XX_UFW_CONF"
  run "$D" mode js8
  [ "$status" -eq 0 ]
  [[ "$output" != *"ardopcf accepts"* ]]
}
@test "mode: a model or baud with a space is refused before anything changes" {
  radio_conf cat
  "$D" mode winlink-ardop
  : > "$STUB_LOG"
  sed -i 's/^XX_RIG_MODEL=.*/XX_RIG_MODEL=10 49/' "$XX_CONFIG_DIR/radio.conf"
  run "$D" mode js8
  [ "$status" -ne 0 ]
  no_changes
  radio_conf cat
  sed -i 's/^XX_RIG_BAUD=.*/XX_RIG_BAUD=38400 -x/' "$XX_CONFIG_DIR/radio.conf"
  run "$D" mode js8
  [ "$status" -ne 0 ]
  no_changes
}
@test "mode: an unsafe audio device name is refused before anything changes" {
  radio_conf cat
  sed -i 's/^XX_AUDIO_IN=.*/XX_AUDIO_IN=plug hw;x/' "$XX_CONFIG_DIR/radio.conf"
  run "$D" mode winlink-ardop
  [ "$status" -ne 0 ]
  no_changes
  [ ! -e "$XX_UNIT_DIR/amrron-ardop.service" ]
}
@test "mode: rts keying runs rigctld with -P RTS -p and ardopcf gets no -p" {
  radio_conf rts none "$PTT"
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  grep -Fq "ExecStart=$XX_RIGCTLD_BIN -m 1049 -s 38400 -C serial_handshake=None -P RTS -p $PTT -T 127.0.0.1 -t 4532" "$XX_UNIT_DIR/amrron-rigctld.service"
  run grep -q -- ' -p ' "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
}
@test "mode: a missing rts PTT device is refused" {
  radio_conf rts none "$BATS_TEST_TMPDIR/no-ptt"
  run "$D" mode winlink-ardop
  [ "$status" -eq 1 ]
  [[ "$output" == *"Plug in and power on the radio"* ]]
}
@test "mode: pat and ardop follow rigctld (Requires + PartOf: restarted with it) only when rigctld is used" {
  radio_conf cat
  "$D" mode winlink-ardop
  for u in pat ardop; do
    grep -qx 'Requires=amrron-rigctld.service' "$XX_UNIT_DIR/amrron-$u.service"
    grep -qx 'PartOf=amrron-rigctld.service' "$XX_UNIT_DIR/amrron-$u.service"
  done
  "$D" mode off
  radio_conf vox none
  "$D" mode winlink-ardop
  run grep -Eq 'Requires|PartOf|BindsTo' "$XX_UNIT_DIR/amrron-pat.service"
  [ "$status" -ne 0 ]
}
@test "units: no unit uses BindsTo (a crashed rigctld would leave the services after it stopped for good)" {
  run bash -c 'cat "$1"/config/templates/systemd/*.tmpl | grep -v "^{{!" | grep BindsTo' _ "$REPO_ROOT"
  [ "$status" -ne 0 ]
}
@test "mode: VARA units get DISPLAY and XAUTHORITY as Environment=, no global import" {
  radio_conf cat
  mkdir -p "$XX_DATA_DIR/bin"; printf '#!/bin/sh\n' > "$XX_DATA_DIR/bin/$XX_PREFIX-vara-hf"; chmod +x "$XX_DATA_DIR/bin/$XX_PREFIX-vara-hf"
  export DISPLAY=:1 XAUTHORITY="$HOME/.Xauthority"
  run "$D" mode winlink-vara
  [ "$status" -eq 0 ]
  grep -qx 'Environment=DISPLAY=:1' "$XX_UNIT_DIR/amrron-vara-hf.service"
  grep -qx "Environment=XAUTHORITY=$HOME/.Xauthority" "$XX_UNIT_DIR/amrron-vara-hf.service"
  run grep -q 'import-environment' "$STUB_LOG"
  [ "$status" -ne 0 ]
  run "$D" mode status
  [[ "$output" == *"set PTT to none/VOX"* ]]
}
@test "mode: no user session (no XDG_RUNTIME_DIR) is refused with a plain fix" {
  radio_conf cat
  unset XDG_RUNTIME_DIR
  run "$D" mode js8
  [ "$status" -eq 1 ]
  [[ "$output" == *"Run this from your desktop session as your normal user"* ]]
}
@test "mode: a user manager that is offline is refused" {
  radio_conf cat
  export SYSTEMCTL_STUB_SYSRUN_RC=1
  run "$D" mode js8
  [ "$status" -eq 1 ]
  [[ "$output" == *"Run this from your desktop session as your normal user"* ]]
}
@test "mode: same mode twice does not stop or restart anything" {
  radio_conf cat
  "$D" mode winlink-ardop
  : > "$STUB_LOG"
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  run grep -E 'systemctl --user (stop|try-restart)' "$STUB_LOG"
  [ "$status" -ne 0 ]
}
@test "mode: a kept unit whose file changed is try-restarted" {
  radio_conf cat
  "$D" mode winlink-ardop
  : > "$STUB_LOG"
  sed -i 's/^XX_RIG_BAUD=.*/XX_RIG_BAUD=19200/' "$XX_CONFIG_DIR/radio.conf"
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  grep -Fq 'systemctl --user try-restart amrron-rigctld.service' "$STUB_LOG"
}
@test "mode: old units come from the files present, even if the mode file is gone" {
  radio_conf cat
  "$D" mode winlink-ardop
  rm "$XX_STATE_DIR/mode"
  : > "$STUB_LOG"
  run "$D" mode js8
  [ "$status" -eq 0 ]
  grep -Fq 'systemctl --user stop amrron-ardop-cat.service amrron-ardop.service amrron-pat.service' "$STUB_LOG"
}
@test "mode: a failed start after stopping the old units leaves mode off, not a lie" {
  radio_conf cat
  "$D" mode winlink-ardop
  export SYSTEMCTL_STUB_FAIL_ON=start
  run "$D" mode js8
  [ "$status" -eq 1 ]
  [ ! -e "$XX_STATE_DIR/mode" ]
}
@test "gps_fix: noisy non-JSON lines before the TPV are skipped" {
  export XX_YES=1 GPSPIPE_STUB_OUT='gpsd: garbage {
{"class":"TPV","mode":1}
{"class":"TPV","mode":3,"lat":0,"lon":0}'
  run "$D" grid --gps
  [ "$status" -eq 0 ]
  grep -qx 'XX_GRID=JJ00aa' "$XX_CONFIG_DIR/user.conf"
}

@test "mode: rigctld takes the handshake from radio.conf, and refuses a bad one" {
  radio_conf cat
  printf 'XX_RIG_HANDSHAKE=Hardware\n' >> "$XX_CONFIG_DIR/radio.conf"
  run "$D" mode js8
  [ "$status" -eq 0 ]
  grep -Fq -- '-s 38400 -C serial_handshake=Hardware -P RIG' "$XX_UNIT_DIR/amrron-rigctld.service"
  "$D" mode off
  printf 'XX_RIG_HANDSHAKE=Bogus\n' >> "$XX_CONFIG_DIR/radio.conf"
  run "$D" mode js8
  [ "$status" -ne 0 ]
}
@test "mode: fldigi mode runs rigctld and launches only fldigi, never flrig" {
  radio_conf cat
  printf '#!/bin/sh\nprintf "%%s\\n" "$(basename "$0")" >> "%s"\n' "$STUB_LOG" > "$BATS_TEST_TMPDIR/bin/fldigi"
  cp "$BATS_TEST_TMPDIR/bin/fldigi" "$BATS_TEST_TMPDIR/bin/flrig"; chmod +x "$BATS_TEST_TMPDIR/bin/fldigi" "$BATS_TEST_TMPDIR/bin/flrig"
  run "$D" mode fldigi
  [ "$status" -eq 0 ]
  grep -Fq 'systemctl --user start amrron-rigctld.service' "$STUB_LOG"
  for _ in 1 2 3 4 5 6 7 8 9 10; do grep -qx fldigi "$STUB_LOG" && break; sleep 0.3; done
  grep -qx fldigi "$STUB_LOG"
  run grep -qx flrig "$STUB_LOG"
  [ "$status" -ne 0 ]
}

# ---- fix round 2: Dire Wolf keys through rigctld; latest.log ----
yaac_stub() { printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/yaac"; chmod +x "$BATS_TEST_TMPDIR/bin/yaac"; }
@test "mode aprs with cat keying starts rigctld before direwolf, which is bound to it" {
  yaac_stub
  radio_conf cat
  mkdir -p "$XDG_CONFIG_HOME/direwolf"; : > "$XDG_CONFIG_HOME/direwolf/direwolf.conf"
  run "$D" mode aprs
  [ "$status" -eq 0 ]
  grep -Fq -- "-P RIG -T 127.0.0.1 -t 4532" "$XX_UNIT_DIR/amrron-rigctld.service"
  grep -qx 'Requires=amrron-rigctld.service' "$XX_UNIT_DIR/amrron-direwolf.service"
  grep -qx 'PartOf=amrron-rigctld.service' "$XX_UNIT_DIR/amrron-direwolf.service"
  grep -qx 'After=amrron-rigctld.service' "$XX_UNIT_DIR/amrron-direwolf.service"
  grep -q 'systemctl --user start amrron-rigctld.service amrron-direwolf.service' "$STUB_LOG"
}
@test "mode packet with rts keying starts rigctld -P RTS and binds direwolf to it" {
  radio_conf rts none "$PTT"
  mkdir -p "$XDG_CONFIG_HOME/direwolf"; : > "$XDG_CONFIG_HOME/direwolf/direwolf.conf"
  run "$D" mode packet
  [ "$status" -eq 0 ]
  grep -Fq -- "-P RTS -p $PTT" "$XX_UNIT_DIR/amrron-rigctld.service"
  grep -qx 'PartOf=amrron-rigctld.service' "$XX_UNIT_DIR/amrron-direwolf.service"
}
@test "mode aprs with vox keying runs no rigctld, even with a CAT port, and direwolf is not bound" {
  yaac_stub
  radio_conf vox
  mkdir -p "$XDG_CONFIG_HOME/direwolf"; : > "$XDG_CONFIG_HOME/direwolf/direwolf.conf"
  run "$D" mode aprs
  [ "$status" -eq 0 ]
  [ ! -f "$XX_UNIT_DIR/amrron-rigctld.service" ]
  run grep -Eq 'Requires|PartOf' "$XX_UNIT_DIR/amrron-direwolf.service"
  [ "$status" -ne 0 ]
  run grep -q 'amrron-rigctld.service' "$STUB_LOG"
  [ "$status" -ne 0 ]
}
@test "mode: switching and off point latest.log at the run's log; status does not" {
  radio_conf cat
  run "$D" mode status
  [ ! -e "$XX_LOG_DIR/latest.log" ]
  run "$D" mode js8
  [ "$status" -eq 0 ]
  [ -L "$XX_LOG_DIR/latest.log" ]
  rm "$XX_LOG_DIR/latest.log"
  run "$D" mode off
  [ "$status" -eq 0 ]
  [ -L "$XX_LOG_DIR/latest.log" ]
}

@test "mode_units_for: an unknown mode name yields no units and does not trip set -u" {
  run bash -uc 'for l in brand core ui state journal identity modes; do source "$1/lib/$l.sh"; done; mode_units_for nonesuch; echo rc=$?' _ "$REPO_ROOT"
  [ "$status" -eq 0 ]
  [[ "$output" == *rc=0 ]]
}

# ---- Phase 1.1 G1: ARDOP keying, Tri-Mode, ARDOP web screen, packet guide ----

@test "ardop keying: cat radio runs the socat bridge to rigctld; ardopcf starts after it and is restarted with it" {
  radio_conf cat
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  f="$XX_UNIT_DIR/amrron-ardop-cat.service"
  grep -Fqx "ExecStart=/usr/bin/env socat 'PTY,link=%t/amrron-ardop-cat,raw,echo=0!!OPEN:/dev/null' TCP:127.0.0.1:4532,retry=30,interval=1" "$f"
  grep -qx 'Requires=amrron-rigctld.service' "$f"
  grep -qx 'PartOf=amrron-rigctld.service' "$f"
  grep -q '^ExecStartPost=.*%t/amrron-ardop-cat' "$f"
  grep -qx 'Requires=amrron-ardop-cat.service' "$XX_UNIT_DIR/amrron-ardop.service"
  grep -qx 'PartOf=amrron-ardop-cat.service' "$XX_UNIT_DIR/amrron-ardop.service"
  grep -Fq 'systemctl --user start amrron-rigctld.service amrron-ardop-cat.service amrron-ardop.service amrron-pat.service' "$STUB_LOG"
}
@test "ardop keying: rts radio also keys ardopcf through rigctld (T 1 / T 0), never opening the PTT port itself" {
  radio_conf rts none "$PTT"
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  [ -f "$XX_UNIT_DIR/amrron-ardop-cat.service" ]
  grep -Fq -- "-c %t/amrron-ardop-cat:38400 -k 5420310A -u 5420300A" "$XX_UNIT_DIR/amrron-ardop.service"
  run grep -Fq -- "$PTT" "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
}
@test "ardop keying: vox has no bridge and ardopcf gets no -c" {
  radio_conf vox
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  [ ! -f "$XX_UNIT_DIR/amrron-ardop-cat.service" ]
  run grep -q -- ' -c ' "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
  run grep -q 'amrron-ardop-cat' "$STUB_LOG"
  [ "$status" -ne 0 ]
}
@test "ardop keying: socat missing is refused with the install command, nothing changes" {
  radio_conf cat
  XX_SOCAT_BIN=socat-missing run "$D" mode winlink-ardop
  [ "$status" -eq 1 ]
  [[ "$output" == *"sudo apt install socat"* ]]
  no_changes
}
@test "ardop: an audio device name longer than ardopcf can hold (79) is refused" {
  radio_conf cat
  long="plughw:CARD=$(printf 'x%.0s' $(seq 1 80))"
  sed -i "s/^XX_AUDIO_IN=.*/XX_AUDIO_IN=$long/" "$XX_CONFIG_DIR/radio.conf"
  run "$D" mode winlink-ardop
  [ "$status" -ne 0 ]
  [[ "$output" == *"too long"* ]]
  no_changes
}

fw_on() {  # ufw installed, on, incoming denied by default (ufw's answers and its files agree)
  export DPKG_STUB_INSTALLED="ufw" UFW_STUB_STATUS=active
  export XX_UFW_CONF="$BATS_TEST_TMPDIR/ufw.conf" XX_UFW_DEFAULTS="$BATS_TEST_TMPDIR/default-ufw" XX_UFW_RULES_DIR="$BATS_TEST_TMPDIR/ufw"
  printf 'ENABLED=yes\n' > "$XX_UFW_CONF"
  printf 'DEFAULT_INPUT_POLICY="DROP"\n' > "$XX_UFW_DEFAULTS"
  mkdir -p "$XX_UFW_RULES_DIR"; printf '*filter\n' > "$XX_UFW_RULES_DIR/user.rules"; printf '*filter\n' > "$XX_UFW_RULES_DIR/user6.rules"
}
ardopcf_stub() {
  printf '#!/bin/sh\nprintf "ardopcf %%s\\n" "$*" >> "%s"\n' "$STUB_LOG" > "$BATS_TEST_TMPDIR/bin/ardopcf"
  chmod +x "$BATS_TEST_TMPDIR/bin/ardopcf"
}

@test "ardop web screen: off by default; status says how to turn it on" {
  radio_conf cat
  "$D" mode winlink-ardop
  run "$D" mode status
  [[ "$output" == *"ARDOP screen: off"*"$XX_PREFIX mode gui"* ]]
  run grep -q xdg-open "$STUB_LOG"
  [ "$status" -ne 0 ]
}
@test "ardop web screen: refused while the firewall is off; nothing changes" {
  radio_conf cat
  "$D" mode winlink-ardop
  : > "$STUB_LOG"
  export DPKG_STUB_INSTALLED="ufw" UFW_STUB_STATUS=inactive
  run "$D" mode gui
  [ "$status" -eq 1 ]
  [[ "$output" == *"Fix:"*"$XX_PREFIX harden"* ]]
  [ ! -e "$XX_STATE_DIR/ardop-gui" ]
  run grep -q -- ' -G ' "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
  no_changes
  run grep -q xdg-open "$STUB_LOG"
  [ "$status" -ne 0 ]
}
@test "ardop web screen: refused without ufw installed" {
  radio_conf cat
  export DPKG_STUB_INSTALLED="" UFW_STUB_STATUS=active
  run "$D" mode gui
  [ "$status" -eq 1 ]
  [ ! -e "$XX_STATE_DIR/ardop-gui" ]
}
@test "ardop web screen: refused when incoming is allowed by default, or a rule opens its ports" {
  radio_conf cat
  fw_on
  for rules in '8514/tcp                   ALLOW IN    Anywhere' \
               '8515                       ALLOW IN    192.168.0.0/16' \
               '8500:8600/tcp              ALLOW IN    Anywhere' \
               'Anywhere                   ALLOW IN    192.168.1.0/24' \
               '8510,8514/tcp              LIMIT IN    Anywhere' \
               '192.168.1.5                ALLOW IN    Anywhere' \
               '192.168.1.5 8514/tcp       ALLOW IN    Anywhere' \
               '10.0.0.0/8                 ALLOW IN    Anywhere' \
               '8514:8516/tcp (Custom)     ALLOW IN    Anywhere' \
               'SomeApp                    ALLOW IN    Anywhere'; do
    UFW_STUB_RULES="$rules" run "$D" mode gui
    [ "$status" -eq 1 ]
    [ ! -e "$XX_STATE_DIR/ardop-gui" ]
  done
  UFW_STUB_DEFAULTS='allow (incoming), allow (outgoing), disabled (routed)' run "$D" mode gui
  [ "$status" -eq 1 ]
  [ ! -e "$XX_STATE_DIR/ardop-gui" ]
}
@test "ardop web screen: unrelated rules (LocalSend, a udp rule on the port) do not block it" {
  radio_conf cat
  fw_on
  export UFW_STUB_RULES='53317/tcp                  ALLOW IN    Anywhere\n8514/udp                   ALLOW IN    Anywhere\n8514/tcp                   DENY IN     Anywhere'
  run "$D" mode gui
  [ "$status" -eq 0 ]
  [ -e "$XX_STATE_DIR/ardop-gui" ]
}
@test "ardop web screen: with the firewall closed, mode gui turns it on, restarts ARDOP with -G and opens it" {
  radio_conf cat
  "$D" mode winlink-ardop
  : > "$STUB_LOG"
  fw_on
  run "$D" mode gui
  [ "$status" -eq 0 ]
  [ -e "$XX_STATE_DIR/ardop-gui" ]
  grep -Fq -- "amrron-ardop-run -G 8514 -c " "$XX_UNIT_DIR/amrron-ardop.service"
  grep -Fq 'systemctl --user try-restart amrron-ardop.service' "$STUB_LOG"
  grep -qx 'xdg-open http://localhost:8514' "$STUB_LOG"
  run "$D" mode status
  [[ "$output" == *"ARDOP screen: http://localhost:8514"* ]]
}
@test "ardop web screen: turned on with no ARDOP mode running says how to start one" {
  radio_conf cat
  fw_on
  "$D" mode js8
  run "$D" mode gui
  [ "$status" -eq 0 ]
  [[ "$output" == *"$XX_PREFIX mode winlink-ardop"* ]]
  [[ "$output" == *"$XX_PREFIX mode trimode"* ]]
  run grep -q xdg-open "$STUB_LOG"
  [ "$status" -ne 0 ]
}
@test "ardop web screen: if the firewall is off at the next start it stays off (fails closed), with the fix" {
  radio_conf cat
  fw_on
  "$D" mode gui
  export UFW_STUB_STATUS=inactive
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  run grep -q -- ' -G ' "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
  run "$D" mode winlink-ardop
  [[ "$output" == *"screen"*"Fix:"*"$XX_PREFIX harden"* ]]
}
@test "ardop web screen: mode gui off turns it off again" {
  radio_conf cat
  fw_on
  "$D" mode winlink-ardop
  "$D" mode gui
  run "$D" mode gui off
  [ "$status" -eq 0 ]
  [ ! -e "$XX_STATE_DIR/ardop-gui" ]
  run grep -q -- ' -G ' "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
}
@test "ardop web screen: follows a changed ARDOP port, never on a port ardopcf refuses" {
  radio_conf cat
  fw_on
  "$D" mode gui
  printf 'ARDOP_PORT=8600\n' > "$XX_CONFIG_DIR/ardop.env"
  "$D" mode winlink-ardop
  grep -Fq -- "amrron-ardop-run -G 8599 -c " "$XX_UNIT_DIR/amrron-ardop.service"
  grep -Fq -- " -l $XX_LOG_DIR 8600 " "$XX_UNIT_DIR/amrron-ardop.service"
  printf 'ARDOP_PORT=8516\n' > "$XX_CONFIG_DIR/ardop.env"
  "$D" mode winlink-ardop
  run grep -Fq -- "-G 8515 " "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
  grep -Fq -- "amrron-ardop-run -G 8514 -c " "$XX_UNIT_DIR/amrron-ardop.service"
  grep -Fq -- " -l $XX_LOG_DIR 8516 " "$XX_UNIT_DIR/amrron-ardop.service"
}

fldigi_stub() {
  printf '#!/bin/sh\nprintf "%%s PULSE_SOURCE=%%s PULSE_SINK=%%s\\n" "$(basename "$0")" "$PULSE_SOURCE" "$PULSE_SINK" >> "%s"\n' "$STUB_LOG" > "$BATS_TEST_TMPDIR/bin/fldigi"
  chmod +x "$BATS_TEST_TMPDIR/bin/fldigi"
}
wait_log() { for _ in 1 2 3 4 5 6 7 8 9 10; do grep -q "$1" "$STUB_LOG" && return 0; sleep 0.3; done; grep -q "$1" "$STUB_LOG"; }
tri_conf() {  # tri_conf <ptt> [cat_dev] [ptt_dev]: radio.conf with the desktop sound names
  radio_conf "$@"
  printf 'XX_AUDIO_PULSE_IN=%s\nXX_AUDIO_PULSE_OUT=%s\n' "$CM108_SRC" "$CM108_SINK" >> "$XX_CONFIG_DIR/radio.conf"
}
# The names `amrron radio` finds for a CM108 (Digirig, SignaLink class) and an IC-7300/IC-705 codec.
CM108_SRC="alsa_input.usb-C-Media_Electronics_Inc._USB_PnP_Sound_Device-00.mono-fallback"
CM108_SINK="alsa_output.usb-C-Media_Electronics_Inc._USB_PnP_Sound_Device-00.analog-stereo"
TI_SRC="alsa_input.usb-Burr-Brown_from_TI_USB_Audio_CODEC-00.analog-stereo-input"
TI_SINK="alsa_output.usb-Burr-Brown_from_TI_USB_Audio_CODEC-00.analog-stereo"
fldigi_conf() {  # fldigi set to PortAudio on the radio card, as our template renders it
  mkdir -p "$HOME/.fldigi"
  printf '<FLDIGI_DEFS>\n<MYCALL>KD7ABC</MYCALL>\n<AUDIOIO>1</AUDIOIO>\n<PORTINDEVICE>USB Audio CODEC: - (hw:1,0)</PORTINDEVICE>\n</FLDIGI_DEFS>\n' > "$HOME/.fldigi/fldigi_def.xml"
}

@test "trimode: is a listed mode" {
  run "$D" mode --help
  [[ "$output" == *trimode* ]]
}
@test "trimode: rigctld, the keying bridge and ardopcf run; fldigi and JS8Call both start, on the radio card" {
  fldigi_stub
  tri_conf cat
  run "$D" mode trimode
  [ "$status" -eq 0 ]
  grep -Fq 'systemctl --user start amrron-rigctld.service amrron-ardop-cat.service amrron-ardop.service' "$STUB_LOG"
  run grep -q 'amrron-pat.service' "$STUB_LOG"
  [ "$status" -ne 0 ]
  wait_log '^fldigi '
  wait_log '^js8call'
  grep -qx "fldigi PULSE_SOURCE=$CM108_SRC PULSE_SINK=$CM108_SINK" "$STUB_LOG"
  [ "$(cat "$XX_STATE_DIR/mode")" = trimode ]
}
@test "trimode: ardopcf shares the sound card through PulseAudio/PipeWire with the radio's device names" {
  fldigi_stub
  tri_conf cat
  run "$D" mode trimode
  [ "$status" -eq 0 ]
  f="$XX_UNIT_DIR/amrron-ardop.service"
  grep -Fq -- "8515 pulse pulse" "$f"
  grep -qx "Environment=PULSE_SOURCE=$CM108_SRC" "$f"
  grep -qx "Environment=PULSE_SINK=$CM108_SINK" "$f"
  # Every ardopcf argument fits its 80-byte buffers.
  for a in $(sed -n 's/^ExecStart=//p' "$f"); do [ "${#a}" -le 79 ]; done
}
@test "trimode: an IC-7300/IC-705 codec's long names work too (no 79-character refusal)" {
  fldigi_stub
  radio_conf cat
  printf 'XX_AUDIO_PULSE_IN=%s\nXX_AUDIO_PULSE_OUT=%s\n' "$TI_SRC" "$TI_SINK" >> "$XX_CONFIG_DIR/radio.conf"
  run "$D" mode trimode
  [ "$status" -eq 0 ]
  grep -qx "Environment=PULSE_SINK=$TI_SINK" "$XX_UNIT_DIR/amrron-ardop.service"
}
@test "trimode: other ARDOP modes get no PULSE_ environment (they use the ALSA device directly)" {
  radio_conf cat
  "$D" mode winlink-ardop
  run grep -q 'PULSE_' "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
}
@test "trimode: without the radio's desktop sound names it is refused (no manual routing), nothing changes" {
  fldigi_stub
  radio_conf cat
  run "$D" mode trimode
  [ "$status" -eq 1 ]
  [[ "$output" == *"Fix:"*"$XX_PREFIX radio"* ]]
  no_changes
}
@test "trimode: without the ALSA PulseAudio plugin it is refused with the install command" {
  fldigi_stub
  tri_conf cat
  rm "$XX_ALSA_CONF_D/50-pulseaudio.conf"
  run "$D" mode trimode
  [ "$status" -eq 1 ]
  [[ "$output" == *"sudo apt install libasound2-plugins"* ]]
  no_changes
}
@test "trimode: the start note says to transmit with one program at a time" {
  fldigi_stub
  tri_conf cat
  run "$D" mode trimode
  [ "$status" -eq 0 ]
  [[ "$output" == *"one program at a time"* ]]
  run "$D" mode status
  [[ "$output" == *"one program at a time"* ]]
}
@test "trimode: switching from js8 keeps JS8Call running (it is part of Tri-Mode)" {
  fldigi_stub
  tri_conf cat
  export XX_YES=1 PGREP_STUB_RUNNING="js8call"
  run "$D" mode trimode
  [ "$status" -eq 0 ]
  run grep -q 'pkill -x js8call' "$STUB_LOG"
  [ "$status" -ne 0 ]
}
@test "trimode: fldigi is switched to the shared desktop sound (PulseAudio), keeping its other settings" {
  fldigi_stub
  tri_conf cat
  fldigi_conf
  run "$D" mode trimode
  [ "$status" -eq 0 ]
  f="$HOME/.fldigi/fldigi_def.xml"
  grep -qx '<AUDIOIO>2</AUDIOIO>' "$f"
  grep -qx '<MYCALL>KD7ABC</MYCALL>' "$f"
  grep -qx '<PORTINDEVICE>USB Audio CODEC: - (hw:1,0)</PORTINDEVICE>' "$f"
}
@test "trimode: a running fldigi on the direct sound card is closed (after yes) so it can come back shared" {
  fldigi_stub
  tri_conf cat
  fldigi_conf
  export XX_YES=1 PGREP_STUB_RUNNING="fldigi"
  run "$D" mode trimode
  [ "$status" -eq 0 ]
  grep -Fq 'pkill -x fldigi' "$STUB_LOG"
  grep -qx '<AUDIOIO>2</AUDIOIO>' "$HOME/.fldigi/fldigi_def.xml"
}
@test "trimode: leaving it puts fldigi back on its direct sound card (other modes keep direct sound)" {
  fldigi_stub
  tri_conf cat
  fldigi_conf
  "$D" mode trimode
  run "$D" mode fldigi
  [ "$status" -eq 0 ]
  grep -qx '<AUDIOIO>1</AUDIOIO>' "$HOME/.fldigi/fldigi_def.xml"
  "$D" mode trimode
  run "$D" mode off < /dev/null
  [ "$status" -eq 0 ]
  grep -qx '<AUDIOIO>1</AUDIOIO>' "$HOME/.fldigi/fldigi_def.xml"
}
@test "trimode: leaving it while fldigi still runs leaves its sound alone and says when it is put back" {
  fldigi_stub
  tri_conf cat
  fldigi_conf
  "$D" mode trimode
  export PGREP_STUB_RUNNING="fldigi"
  run "$D" mode js8 < /dev/null
  grep -qx '<AUDIOIO>2</AUDIOIO>' "$HOME/.fldigi/fldigi_def.xml"
}
@test "trimode: switching to js8 closes fldigi (after yes) and stops the ARDOP units" {
  fldigi_stub
  tri_conf cat
  "$D" mode trimode
  : > "$STUB_LOG"
  export XX_YES=1 PGREP_STUB_RUNNING="fldigi"
  run "$D" mode js8
  [ "$status" -eq 0 ]
  grep -Fq 'pkill -x fldigi' "$STUB_LOG"
  grep -Fq 'systemctl --user stop amrron-ardop-cat.service amrron-ardop.service' "$STUB_LOG"
}

@test "packet: Dire Wolf makes a KISS serial port, and the start note explains kissattach and axcall" {
  radio_conf vox none
  mkdir -p "$XDG_CONFIG_HOME/direwolf"; : > "$XDG_CONFIG_HOME/direwolf/direwolf.conf"
  run "$D" mode packet
  [ "$status" -eq 0 ]
  grep -Fq "direwolf -c $XDG_CONFIG_HOME/direwolf/direwolf.conf -t 0 -p" "$XX_UNIT_DIR/amrron-direwolf.service"
  [[ "$output" == *kissattach*"/tmp/kisstnc"* ]]
  [[ "$output" == *axcall* ]]
  [[ "$output" == *"8001"* ]]
}

# ---- G1 review fixes ----

@test "un-key: ardopcf and the bridge send T 0 through rigctld after any stop or crash (ExecStopPost)" {
  radio_conf cat
  "$D" mode winlink-ardop
  line="ExecStopPost=-/usr/bin/timeout 5 $BATS_TEST_TMPDIR/rigctl -m 2 -r 127.0.0.1:4532 T 0"
  grep -Fqx "$line" "$XX_UNIT_DIR/amrron-ardop.service"
  grep -Fqx "$line" "$XX_UNIT_DIR/amrron-ardop-cat.service"
  "$D" mode off
  radio_conf vox
  "$D" mode winlink-ardop
  run grep -q 'ExecStopPost' "$XX_UNIT_DIR/amrron-ardop.service"
  [ "$status" -ne 0 ]
}
@test "bridge: restarted even after a clean exit (rigctld closed the connection)" {
  radio_conf cat
  "$D" mode winlink-ardop
  grep -qx 'Restart=always' "$XX_UNIT_DIR/amrron-ardop-cat.service"
}
@test "ardop web screen: the unit runs ardopcf through a gate that rechecks the firewall at every start" {
  radio_conf cat
  fw_on
  ardopcf_stub
  "$D" mode gui
  "$D" mode winlink-ardop
  f="$XX_UNIT_DIR/amrron-ardop.service"
  run="$XX_DATA_DIR/bin/amrron-ardop-run"
  grep -q "^ExecStart=/bin/sh $run -G 8514 -c .* -l " "$f"
  # Firewall as checked: -G is passed on.
  : > "$STUB_LOG"; sh "$run" -G 8514 -l /tmp 8515 a b
  grep -qx 'ardopcf -G 8514 -l /tmp 8515 a b' "$STUB_LOG"
  # A rule changed since amrron checked (user.rules has a new change time): -G is dropped.
  touch -d '2001-01-01' "$XX_UFW_RULES_DIR/user.rules"
  : > "$STUB_LOG"; sh "$run" -G 8514 -l /tmp 8515 a b 2>/dev/null
  grep -qx 'ardopcf -l /tmp 8515 a b' "$STUB_LOG"
}
@test "ardop web screen gate: firewall switched off, default allow, or ufw service stopped: no -G" {
  radio_conf cat
  fw_on
  ardopcf_stub
  "$D" mode gui
  "$D" mode winlink-ardop
  run="$XX_DATA_DIR/bin/amrron-ardop-run"
  : > "$STUB_LOG"; SYSTEMCTL_STUB_INACTIVE=ufw.service sh "$run" -G 8514 8515 a b 2>/dev/null
  grep -qx 'ardopcf 8515 a b' "$STUB_LOG"
  : > "$STUB_LOG"
  printf 'DEFAULT_INPUT_POLICY="ACCEPT"\n' > "$XX_UFW_DEFAULTS"
  run sh "$run" -G 8514 8515 a b
  grep -qx 'ardopcf 8515 a b' "$STUB_LOG"
  [[ "$output" == *"mode gui"* ]]
  : > "$STUB_LOG"
  printf 'DEFAULT_INPUT_POLICY="DROP"\n' > "$XX_UFW_DEFAULTS"; printf 'ENABLED=no\n' > "$XX_UFW_CONF"
  sh "$run" -G 8514 8515 a b 2>/dev/null
  grep -qx 'ardopcf 8515 a b' "$STUB_LOG"
}
@test "ardop web screen: mode status warns (with the fix) when the firewall no longer allows it" {
  radio_conf cat
  fw_on
  "$D" mode gui
  "$D" mode winlink-ardop
  export UFW_STUB_STATUS=inactive
  run "$D" mode status
  [[ "$output" == *"ARDOP screen"*"Fix:"*"$XX_PREFIX harden"* ]]
  run bash -c 'for l in brand core ui state journal identity template radio modes harden; do source "$1/lib/$l.sh"; done; xx_paths_init; log_init; mode_gui_check' _ "$REPO_ROOT"
  [ "$status" -eq 1 ]
  [[ "$output" == *"Fix:"* ]]
}
@test "doctor: ARDOP's web screen left on after the firewall changed is a problem with a fix, checked without sudo" {
  radio_conf cat
  fw_on
  ardopcf_stub
  "$D" mode gui
  "$D" mode winlink-ardop
  grep -q -- ' -G ' "$XX_UNIT_DIR/amrron-ardop.service"
  : > "$STUB_LOG"
  run "$D" doctor
  [[ "$output" != *"ARDOP's screen is on"* ]]
  run grep -q '^sudo ' "$STUB_LOG"
  [ "$status" -ne 0 ]
  printf 'ENABLED=no\n' > "$XX_UFW_CONF"
  run "$D" doctor
  [ "$status" -ne 0 ]
  [[ "$output" == *"ARDOP's screen is on"*"Fix:"*"$XX_PREFIX mode gui off"* ]]
  printf 'ENABLED=yes\n' > "$XX_UFW_CONF"
  touch -d '2001-01-01' "$XX_UFW_RULES_DIR/user.rules"
  run "$D" doctor
  [ "$status" -ne 0 ]
  [[ "$output" == *"ARDOP's screen is on"* ]]
  run grep -q '^sudo ' "$STUB_LOG"
  [ "$status" -ne 0 ]
}
@test "mode_gui_check: quiet and rc 0 when the screen is off or allowed" {
  radio_conf cat
  "$D" mode winlink-ardop
  run bash -c 'for l in brand core ui state journal identity template radio modes harden; do source "$1/lib/$l.sh"; done; xx_paths_init; log_init; mode_gui_check' _ "$REPO_ROOT"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}
@test "mode_fldigi_reapply: after the templates are rendered again during Tri-Mode, fldigi stays on the shared sound" {
  radio_conf cat
  fldigi_conf
  run bash -c 'for l in brand core ui state journal identity template radio modes harden; do source "$1/lib/$l.sh"; done; xx_paths_init; log_init; mode_fldigi_reapply' _ "$REPO_ROOT"
  [ "$status" -eq 0 ]
  grep -q '<AUDIOIO>1</AUDIOIO>' "$HOME/.fldigi/fldigi_def.xml"
  mkdir -p "$XX_STATE_DIR"; : > "$XX_STATE_DIR/fldigi-shared-audio"
  run bash -c 'for l in brand core ui state journal identity template radio modes harden; do source "$1/lib/$l.sh"; done; xx_paths_init; log_init; mode_fldigi_reapply' _ "$REPO_ROOT"
  [ "$status" -eq 0 ]
  grep -q '<AUDIOIO>2</AUDIOIO>' "$HOME/.fldigi/fldigi_def.xml"
}

# ---- G1 round 3: the web-screen gate must see -G wherever it is in the real arguments ----

# gate_args: the exact arguments the rendered ardop unit passes to amrron-ardop-run.
gate_args() { sed -n "s|^ExecStart=/bin/sh $XX_DATA_DIR/bin/amrron-ardop-run ||p" "$XX_UNIT_DIR/amrron-ardop.service"; }
# gate_run: run the start script with those args (word-split as systemd does; none has spaces).
gate_run() {
  : > "$STUB_LOG"
  # shellcheck disable=SC2046
  sh "$XX_DATA_DIR/bin/amrron-ardop-run" $(gate_args) 2>"$BATS_TEST_TMPDIR/gate.err"
}
gate_check() {  # gate_check <mode>: screen on, firewall fine -> -G first; rule file changed -> no -G at all
  ardopcf_stub
  fw_on
  "$D" mode gui
  "$D" mode "$1"
  [ -n "$(gate_args)" ]
  [[ " $(gate_args) " == *" -G 8514 "* ]]
  gate_run
  grep -q '^ardopcf -G 8514 ' "$STUB_LOG"
  [ "$(grep -oE -- '(^| )-G' "$STUB_LOG" | wc -l)" -eq 1 ]   # a word: bats' temp dir name may hold "-G"
  touch -d '2001-01-01' "$XX_UFW_RULES_DIR/user.rules"
  gate_run
  grep -q '^ardopcf ' "$STUB_LOG"
  run grep -qE -- '(^| )-G' "$STUB_LOG"
  [ "$status" -ne 0 ]
  grep -q 'mode gui' "$BATS_TEST_TMPDIR/gate.err"
}
@test "web screen gate, real unit args: VOX radio" {
  radio_conf vox
  gate_check winlink-ardop
}
@test "web screen gate, real unit args: CAT-keyed radio (-c/-k/-u in the args)" {
  radio_conf cat
  gate_check winlink-ardop
  grep -q -- '-c %t/amrron-ardop-cat:38400 -k 5420310A -u 5420300A' "$STUB_LOG"
}
@test "web screen gate, real unit args: RTS-keyed radio" {
  radio_conf rts none "$PTT"
  gate_check winlink-ardop
}
@test "web screen gate, real unit args: Tri-Mode with a CAT radio" {
  fldigi_stub
  tri_conf cat
  gate_check trimode
  grep -q 'pulse pulse$' "$STUB_LOG"
}
@test "web screen gate: every form ardopcf accepts is taken out when the firewall changed" {
  radio_conf vox
  ardopcf_stub
  fw_on
  "$D" mode winlink-ardop
  run_script="$XX_DATA_DIR/bin/amrron-ardop-run"
  touch -d '2001-01-01' "$XX_UFW_RULES_DIR/user.rules"
  for g in '-G 8514' '-G8514' '--webgui 8514' '--webgui=8514' '--web 8514' '--we=8514'; do
    : > "$STUB_LOG"
    # shellcheck disable=SC2086
    sh "$run_script" -l /tmp $g 8515 a b 2>/dev/null
    grep -qx 'ardopcf -l /tmp 8515 a b' "$STUB_LOG"
  done
  # An option it cannot read (a web screen could hide in a cluster): it does not start.
  : > "$STUB_LOG"
  run sh "$run_script" -mG8514 8515 a b
  [ "$status" -eq 2 ]
  [ ! -s "$STUB_LOG" ]
  # After "--" nothing is an option for ardopcf: passed on as it is.
  : > "$STUB_LOG"
  sh "$run_script" 8515 -- -G 2>/dev/null
  grep -qx 'ardopcf 8515 -- -G' "$STUB_LOG"
}
@test "un-key: a missing rigctl is reported (mode start and the unit's start script), not silent" {
  rm -f "$BATS_TEST_TMPDIR/rigctl"
  radio_conf cat
  ardopcf_stub
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  [[ "$output" == *"rigctl"*"un-keyed"* ]]
  gate_run
  grep -q 'rigctl.*un-keyed' "$BATS_TEST_TMPDIR/gate.err"
  printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/rigctl"; chmod +x "$BATS_TEST_TMPDIR/rigctl"
  gate_run
  run grep -q 'un-keyed' "$BATS_TEST_TMPDIR/gate.err"
  [ "$status" -ne 0 ]
}

# ---- final whole-branch review, slice C ----

@test "final C-M5: the Tri-Mode note names the ARDOP port from ardop.env" {
  run _mode_notes trimode _mode_print_note
  [[ "$output" == *"localhost:8515"* ]]
  printf 'ARDOP_PORT=8600\n' > "$XX_CONFIG_DIR/ardop.env"
  run _mode_notes trimode _mode_print_note
  [[ "$output" == *"localhost:8600"* ]]
  [[ "$output" != *"8515"* ]]
}

@test "final C-M4: the Tri-Mode note says an ARDOP restart un-keys the radio and can cut another program's transmission" {
  run _mode_notes trimode _mode_print_note
  [[ "$output" == *"T 0"* ]]
  [[ "$output" == *"cut"* ]]
}

# ---- no callsign yet (NOCALL): listen only ----
nocall_user() { printf 'XX_CALL=NOCALL\nXX_GRID=\nXX_NAME_OP=Pat\n' > "$XX_CONFIG_DIR/user.conf"; }
NOCALL_NOTE="No callsign set: the radio apps are set up to listen only. Don't transmit until you have a license and have run: amrron user --edit"

@test "nocall: a listening mode still starts, with the listen-only note" {
  nocall_user
  radio_conf cat
  run "$D" mode js8
  [ "$status" -eq 0 ]
  [[ "$output" == *"$NOCALL_NOTE"* ]]
  grep -Fq 'systemctl --user start amrron-rigctld.service' "$STUB_LOG"
}
@test "nocall: with a callsign there is no listen-only note" {
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\n' > "$XX_CONFIG_DIR/user.conf"
  radio_conf cat
  run "$D" mode js8
  [ "$status" -eq 0 ]
  [[ "$output" != *"No callsign set"* ]]
}
@test "nocall: Winlink starts when Pat only connects on request, with a warning" {
  nocall_user
  radio_conf cat
  mkdir -p "$XDG_CONFIG_HOME/pat"
  printf '{"mycall":"NOCALL","listen":[]}\n' > "$XDG_CONFIG_HOME/pat/config.json"
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  [[ "$output" == *"$NOCALL_NOTE"* ]]
  [[ "$output" == *"Connect"* ]]
}
@test "nocall: Winlink is refused when Pat would answer other stations by itself" {
  nocall_user
  radio_conf cat
  mkdir -p "$XDG_CONFIG_HOME/pat"
  printf '{"mycall":"NOCALL","listen":["ardop"]}\n' > "$XDG_CONFIG_HOME/pat/config.json"
  run "$D" mode winlink-ardop
  [ "$status" -eq 1 ]
  [[ "$output" == *"No callsign set"* ]]
  [[ "$output" == *"listen"* ]]
  [[ "$output" == *"amrron user --edit"* ]]
  no_changes
}
@test "nocall: APRS starts listen-only and says to keep YAAC from transmitting" {
  yaac_stub
  nocall_user
  radio_conf vox
  mkdir -p "$XDG_CONFIG_HOME/direwolf"; : > "$XDG_CONFIG_HOME/direwolf/direwolf.conf"
  run "$D" mode aprs
  [ "$status" -eq 0 ]
  [[ "$output" == *"$NOCALL_NOTE"* ]]
  [[ "$output" == *"YAAC"* ]]
}
@test "nocall: grid with none saved says how to set it" {
  nocall_user
  run "$D" grid
  [ "$status" -eq 0 ]
  [[ "$output" == *"Grid: (not set)"* ]]
  [[ "$output" == *"amrron grid CN87"* ]]
}

@test "nocall M5: Pat listening only on telnet (internet) is fine; a radio listener or a schedule is refused" {
  nocall_user
  radio_conf cat
  mkdir -p "$XDG_CONFIG_HOME/pat"
  printf '{"mycall":"NOCALL","listen":["telnet"]}\n' > "$XDG_CONFIG_HOME/pat/config.json"
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  "$D" mode off >/dev/null 2>&1
  : > "$STUB_LOG"
  printf '{"mycall":"NOCALL","listen":["telnet","ax25"]}\n' > "$XDG_CONFIG_HOME/pat/config.json"
  run "$D" mode winlink-vara
  [ "$status" -eq 1 ]; no_changes
  printf '{"mycall":"NOCALL","listen":[],"schedule":{"@every 1h":"connect ardop:///W1AW"}}\n' > "$XDG_CONFIG_HOME/pat/config.json"
  run "$D" mode winlink-ardop
  [ "$status" -eq 1 ]
  [[ "$output" == *"schedule"* ]]
  no_changes
}

@test "nocall I1: an ARDOP mode with no grid saved shows the made-up-grid note" {
  printf 'XX_CALL=KD7ABC\nXX_GRID=\n' > "$XX_CONFIG_DIR/user.conf"
  radio_conf cat
  run "$D" mode winlink-ardop
  [ "$status" -eq 0 ]
  [[ "$output" == *"No grid square set"* ]]
}
@test "nocall: grid --clear clears the saved grid" {
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87up\nXX_NAME_OP=Pat\n' > "$XX_CONFIG_DIR/user.conf"
  run "$D" grid --clear
  [ "$status" -eq 0 ]
  grep -qx 'XX_GRID=' "$XX_CONFIG_DIR/user.conf"
  grep -qx 'XX_CALL=KD7ABC' "$XX_CONFIG_DIR/user.conf"
}
