#!/usr/bin/env bats
# GPS time sync (lib/radio.sh gps_time_*, amrron grid --gps-time) and doctor's clock check.
load '../helpers'
bats_require_minimum_version 1.5.0

UBLOX="usb-u-blox_AG_-_www.u-blox.com_u-blox_7_-_GPS_GNSS_Receiver-if00"
UBLOX2="usb-u-blox_AG_-_www.u-blox.com_u-blox_GNSS_receiver-if00"
DIGIRIG_ID="usb-Silicon_Labs_CP2102N_USB_to_UART_Bridge_Controller_a1b2c3d4e5f6-if00-port0"

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester XX_REPO_DIR="$REPO_ROOT"
  local l
  for l in brand core ui state journal download catalog methods preflight runner upgrade identity template radio modes harden; do
    source "$REPO_ROOT/lib/$l.sh"
  done
  xx_paths_init
  log_init
  export XX_SERIAL_BYID_DIR="$BATS_TEST_TMPDIR/by-id"
  export XX_UDEV_DIR="$BATS_TEST_TMPDIR/udev"
  export XX_CHRONY_CONF="$BATS_TEST_TMPDIR/etc/chrony/chrony.conf"
  export XX_CHRONY_CONFD="$BATS_TEST_TMPDIR/etc/chrony/conf.d"
  export XX_GPSD_DEFAULT="$BATS_TEST_TMPDIR/etc/default/gpsd"
  mkdir -p "$XX_SERIAL_BYID_DIR" "${XX_CHRONY_CONF%/*}" "${XX_GPSD_DEFAULT%/*}"
  # Linux Mint 22's chrony.conf reads drop-ins from conf.d.
  printf 'pool ntp.ubuntu.com iburst maxsources 4\nconfdir %s\nmakestep 1 3\n' "$XX_CHRONY_CONFD" > "$XX_CHRONY_CONF"
  # gpsd's packaged defaults.
  printf 'START_DAEMON="true"\nUSBAUTO="true"\nDEVICES=""\nGPSD_OPTIONS=""\n' > "$XX_GPSD_DEFAULT"
  D="$REPO_ROOT/bin/dispatch"
}

gps() { ln -s ../../ttyACM0 "$XX_SERIAL_BYID_DIR/${1:-$UBLOX}"; }
drop_in() { printf '%s/amrron-gps.conf\n' "$XX_CHRONY_CONFD"; }

# ---- detection ----

@test "gps_time_devices: u-blox and other GPS/GNSS receivers are found, a Digirig is not" {
  gps
  ln -s ../../ttyUSB0 "$XX_SERIAL_BYID_DIR/$DIGIRIG_ID"
  run gps_time_devices
  assert_success
  assert_output "$UBLOX"
}

@test "gps_time_devices: nothing plugged in prints nothing" {
  run gps_time_devices
  assert_success
  assert_output ""
}

# ---- apply ----

@test "gps_time_apply: chrony reads gpsd's clock, gpsd keeps only this GPS (by-id), both journaled" {
  gps
  run gps_time_apply
  assert_success
  assert_output --partial "few minutes"
  grep -qx 'refclock SHM 0 offset 0.0 delay 0.2 refid NMEA' "$(drop_in)"
  grep -qx "DEVICES=\"/dev/serial/by-id/$UBLOX\"" "$XX_GPSD_DEFAULT"
  grep -qx 'USBAUTO="false"' "$XX_GPSD_DEFAULT"
  grep -qx 'GPSD_OPTIONS="-n"' "$XX_GPSD_DEFAULT"
  grep -qx 'START_DAEMON="true"' "$XX_GPSD_DEFAULT"
  journal_list gps | awk -F'\t' '$3 == "file"' | grep -qF "$(drop_in)"
  journal_list gps | awk -F'\t' '$3 == "file"' | grep -qF "$XX_GPSD_DEFAULT"
  [ "$(journal_list radio | wc -l | tr -d ' ')" = 0 ]
  grep -q '^sudo systemctl enable gpsd.service$' "$STUB_LOG"
  grep -q '^sudo systemctl restart gpsd.service$' "$STUB_LOG"
  grep -q '^sudo systemctl restart chrony.service$' "$STUB_LOG"
  gps_time_is_set
}

@test "gps_time_off: puts gpsd's file back, removes the drop-in, disables only what we enabled" {
  gps
  gps_time_apply
  run gps_time_off
  assert_success
  [ ! -e "$(drop_in)" ]
  grep -qx 'USBAUTO="true"' "$XX_GPSD_DEFAULT"
  grep -q '^sudo systemctl disable --now gpsd.service' "$STUB_LOG"
  [ "$(journal_list gps | wc -l | tr -d ' ')" = 0 ]
  run gps_time_is_set
  assert_failure
}

@test "gpsd already enabled: not journaled, so undo leaves it enabled" {
  gps
  export SYSTEMCTL_STUB_ENABLED=gpsd.service
  gps_time_apply
  run ! grep -q 'systemctl enable gpsd' "$STUB_LOG"
  gps_time_off
  run ! grep -q 'systemctl disable' "$STUB_LOG"
}

@test "gps_time_off when it was never set up: says so, changes nothing" {
  run gps_time_off
  assert_success
  assert_output --partial "not set up"
  run ! grep -q '^sudo' "$STUB_LOG"
}

@test "applying again with another GPS updates the files, no duplicate journal rows" {
  gps
  gps_time_apply
  rm "$XX_SERIAL_BYID_DIR/$UBLOX"
  gps "$UBLOX2"
  run gps_time_apply
  assert_success
  grep -qx "DEVICES=\"/dev/serial/by-id/$UBLOX2\"" "$XX_GPSD_DEFAULT"
  [ "$(journal_list gps | awk -F'\t' '$3 == "file"' | wc -l | tr -d ' ')" = 2 ]
}

@test "two GPS receivers: asks which one" {
  gps
  gps "$UBLOX2"
  run gps_time_apply <<< "2"
  assert_success
  grep -qx "DEVICES=\"/dev/serial/by-id/$UBLOX2\"" "$XX_GPSD_DEFAULT"
}

@test "no GPS plugged in: refused with a fix, nothing changed" {
  run --separate-stderr gps_time_apply
  assert_failure
  [[ "$stderr" == *"/dev/serial/by-id"* ]]
  [ ! -e "$(drop_in)" ]
  [ "$(journal_list | wc -l | tr -d ' ')" = 0 ]
}

@test "gpsd or chrony not installed: points at setup --only gps" {
  gps
  # Hide the gpsd stub: every other stub, in a PATH without the stubs dir.
  local s d="$BATS_TEST_TMPDIR/nogpsd"
  mkdir -p "$d"
  for s in "$REPO_ROOT"/tests/stubs/*; do
    [ "${s##*/}" = gpsd ] || ln -s "$s" "$d/"
  done
  PATH="$d:$(printf '%s' "$PATH" | tr ':' '\n' | grep -vx "$REPO_ROOT/tests/stubs" | paste -sd:)"
  run --separate-stderr gps_time_apply
  assert_failure
  [[ "$stderr" == *"setup --only gps"* ]]
  [ ! -e "$(drop_in)" ]
}

@test "chrony.conf without a conf.d include: refused with a fix, nothing changed" {
  gps
  printf 'pool ntp.ubuntu.com iburst\n' > "$XX_CHRONY_CONF"
  run --separate-stderr gps_time_apply
  assert_failure
  [[ "$stderr" == *"confdir"* ]]
  [ ! -e "$(drop_in)" ]
}

@test "radio --undo leaves GPS time sync alone (its own journal scope; grid --gps-time-off owns it)" {
  gps
  gps_time_apply
  run "$D" radio --undo
  assert_success
  [ -f "$(drop_in)" ]
  gps_time_is_set
}

@test "GPS time undo still finishes when gpsd/chrony are gone (systemctl fails)" {
  gps
  gps_time_apply
  export SYSTEMCTL_STUB_FAIL_ON=gpsd.service
  run gps_time_off
  assert_success
  [ ! -e "$(drop_in)" ]
  [ "$(journal_list gps | wc -l | tr -d ' ')" = 0 ]
}

@test "grid --gps-time <name>: a GPS whose name says nothing about GPS can be given by name" {
  local p="usb-Prolific_Technology_Inc._USB-Serial_Controller-if00-port0"
  ln -s ../../ttyUSB3 "$XX_SERIAL_BYID_DIR/$p"
  run "$D" grid --gps-time "$p"
  assert_success
  grep -qx "DEVICES=\"/dev/serial/by-id/$p\"" "$XX_GPSD_DEFAULT"
}

@test "grid --gps-time with no GPS-named port: offers the other ports, never the radio's" {
  local p="usb-Prolific_Technology_Inc._USB-Serial_Controller-if00-port0" t="$BATS_TEST_TMPDIR"
  : > "$t/ttyUSB0"; : > "$t/ttyUSB1"
  ln -s "$t/ttyUSB0" "$XX_SERIAL_BYID_DIR/$DIGIRIG_ID"
  ln -s "$t/ttyUSB1" "$XX_SERIAL_BYID_DIR/$p"
  ln -s "$t/ttyUSB0" "$t/radio-cat"
  printf 'XX_CAT_DEV=%s\nXX_PTT_DEV=%s\n' "$t/radio-cat" "$t/radio-cat" > "$XX_CONFIG_DIR/radio.conf"
  run "$D" grid --gps-time <<< "1"
  assert_success
  refute_output --partial "$DIGIRIG_ID"
  grep -qx "DEVICES=\"/dev/serial/by-id/$p\"" "$XX_GPSD_DEFAULT"
}

# ---- the gps app turns gpsd's USB auto-grab off (station rule), undone with the app ----

@test "installing the gps app sets USBAUTO=false (journaled); removing it puts it back" {
  printf 'START_DAEMON="true"\nUSBAUTO="true"\nDEVICES=""\nGPSD_OPTIONS=""\n' > "$XX_GPSD_DEFAULT"
  cat_load
  export XX_FAIL_FILE="$BATS_TEST_TMPDIR/fail"
  run method_install gps
  assert_success
  grep -qx 'USBAUTO="false"' "$XX_GPSD_DEFAULT"
  grep -qx 'DEVICES=""' "$XX_GPSD_DEFAULT"
  journal_list install | grep -q 'USBAUTO'
  export DPKG_STUB_INSTALLED="gpsd gpsd-clients gpsd-tools chrony"
  state_set gps 1 apt ok
  run method_remove gps
  assert_success
  grep -qx 'USBAUTO="true"' "$XX_GPSD_DEFAULT"
  [ "$(journal_list install | grep -c USBAUTO)" = 0 ]
}

@test "GPS time off keeps USBAUTO=false when the gps app set it" {
  cat_load
  export XX_FAIL_FILE="$BATS_TEST_TMPDIR/fail"
  method_install gps
  gps
  gps_time_apply
  gps_time_off
  grep -qx 'USBAUTO="false"' "$XX_GPSD_DEFAULT"
}

# ---- amrron grid ----

@test "grid --gps-time sets it up; --gps-time-off takes it back" {
  gps
  run "$D" grid --gps-time
  assert_success
  [ -f "$(drop_in)" ]
  run "$D" grid --gps-time-off
  assert_success
  [ ! -e "$(drop_in)" ]
}

@test "grid --gps: after the position, offers GPS time; yes sets it up" {
  gps
  export GPSPIPE_STUB_OUT='{"class":"TPV","mode":3,"lat":47.6588,"lon":-117.4260}'
  run "$D" grid --gps <<< "y
y"
  assert_success
  assert_output --partial "clock"
  [ -f "$(drop_in)" ]
}

@test "grid --gps: declining GPS time changes nothing and says how to do it later" {
  gps
  export GPSPIPE_STUB_OUT='{"class":"TPV","mode":3,"lat":47.6588,"lon":-117.4260}'
  run "$D" grid --gps <<< "y
n"
  assert_success
  assert_output --partial "grid --gps-time"
  [ ! -e "$(drop_in)" ]
}

@test "grid --gps with XX_YES=1 never turns GPS time on by itself (opt-in)" {
  gps
  export XX_YES=1 GPSPIPE_STUB_OUT='{"class":"TPV","mode":3,"lat":47.6588,"lon":-117.4260}'
  run "$D" grid --gps
  assert_success
  assert_output --partial "grid --gps-time"
  [ ! -e "$(drop_in)" ]
}

@test "grid --gps: GPS time already on is not offered again" {
  gps
  gps_time_apply
  export GPSPIPE_STUB_OUT='{"class":"TPV","mode":3,"lat":47.6588,"lon":-117.4260}'
  run "$D" grid --gps <<< "y"
  assert_success
  refute_output --partial "clock right"
}

# ---- amrron radio offers it when a GPS is plugged in ----

@test "interactive radio: a GPS is plugged in -> offers GPS time" {
  local n
  ln -s ../../ttyUSB0 "$XX_SERIAL_BYID_DIR/$DIGIRIG_ID"
  mkdir -p "$BATS_TEST_TMPDIR/udevprops"
  export UDEVADM_STUB_DIR="$BATS_TEST_TMPDIR/udevprops"
  printf 'ID_VENDOR_ID=10c4\nID_MODEL_ID=ea60\nID_USB_INTERFACE_NUM=00\nID_SERIAL_SHORT=a1b2c3d4e5f6\n' > "$UDEVADM_STUB_DIR/$DIGIRIG_ID"
  export ARECORD_STUB_LIST=$'card 1: Device [USB PnP Sound Device], device 0: USB Audio [USB Audio]'
  export ID_STUB_SESSION_GROUPS="tester users dialout audio plugdev"
  gps
  n="$(radio_list_profiles | awk '$1 == "baofeng" { print NR }')"
  run "$D" radio <<< "$n
1
y
n
y
n"
  assert_success
  [ -f "$(drop_in)" ]
}

# ---- doctor: clock check (offline-safe: chronyc and timedatectl only ask the local daemon) ----

load_doctor() { unset -f cmd_main; source "$REPO_ROOT/cmd/doctor.sh"; _DOCTOR_BAD=0; }

@test "doctor clock: on time via GPS is OK and names the GPS" {
  load_doctor
  export CHRONYC_STUB_REF="4E4D4541 (NMEA)" CHRONYC_STUB_OFFSET=0.012000000
  run _doctor_time
  assert_success
  assert_output --partial "✓"
  assert_output --partial "GPS"
  grep -q '^chronyc -n tracking$' "$STUB_LOG"
}

@test "doctor clock: on time via the internet is OK" {
  load_doctor
  run _doctor_time
  assert_success
  assert_output --partial "✓"
  assert_output --partial "internet"
}

@test "doctor clock: more than half a second off is a warning with a fix, not a failure" {
  load_doctor
  export CHRONYC_STUB_OFFSET=2.500000000 CHRONYC_STUB_DIR=slow
  _doctor_time > "$BATS_TEST_TMPDIR/out"
  grep -q 'Warning' "$BATS_TEST_TMPDIR/out"
  grep -q '2.5' "$BATS_TEST_TMPDIR/out"
  grep -q 'Fix:' "$BATS_TEST_TMPDIR/out"
  [ "$_DOCTOR_BAD" = 0 ]
}

@test "doctor clock: no time source (offline, no GPS) warns and points at GPS time" {
  load_doctor
  export CHRONYC_STUB_REF="00000000 ()" CHRONYC_STUB_LEAP="Not synchronised"
  _doctor_time > "$BATS_TEST_TMPDIR/out"
  grep -q 'Warning' "$BATS_TEST_TMPDIR/out"
  grep -q 'grid --gps-time' "$BATS_TEST_TMPDIR/out"
  [ "$_DOCTOR_BAD" = 0 ]
}

@test "doctor clock: GPS time on but no fix yet says to wait for a fix, not to set it up" {
  load_doctor
  gps
  gps_time_apply >/dev/null
  export CHRONYC_STUB_REF="00000000 ()" CHRONYC_STUB_LEAP="Not synchronised"
  _doctor_time > "$BATS_TEST_TMPDIR/out"
  grep -q 'no fix' "$BATS_TEST_TMPDIR/out"
  grep -q 'chronyc sources' "$BATS_TEST_TMPDIR/out"
  run ! grep -q 'grid --gps-time$' "$BATS_TEST_TMPDIR/out"
}

@test "interactive radio: a failing GPS time offer does not fail the finished radio setup" {
  local n
  ln -s ../../ttyUSB0 "$XX_SERIAL_BYID_DIR/$DIGIRIG_ID"
  mkdir -p "$BATS_TEST_TMPDIR/udevprops"
  export UDEVADM_STUB_DIR="$BATS_TEST_TMPDIR/udevprops"
  printf 'ID_VENDOR_ID=10c4\nID_MODEL_ID=ea60\nID_USB_INTERFACE_NUM=00\nID_SERIAL_SHORT=a1b2c3d4e5f6\n' > "$UDEVADM_STUB_DIR/$DIGIRIG_ID"
  export ARECORD_STUB_LIST=$'card 1: Device [USB PnP Sound Device], device 0: USB Audio [USB Audio]'
  export ID_STUB_SESSION_GROUPS="tester users dialout audio plugdev"
  printf 'pool ntp.ubuntu.com iburst\n' > "$XX_CHRONY_CONF"
  gps
  n="$(radio_list_profiles | awk '$1 == "baofeng" { print NR }')"
  run "$D" radio <<< "$n
1
y
n
y
n"
  assert_success
  assert_output --partial "GPS time was not turned on"
  assert_output --partial "quick radio check"
}

@test "doctor clock: chrony installed but not answering is information" {
  load_doctor
  export CHRONYC_STUB_RC=1
  run _doctor_time
  assert_success
  assert_output --partial "chrony"
  refute_output --partial "✗"
}

@test "doctor clock: without chrony, systemd's time sync is asked instead" {
  load_doctor
  local s d="$BATS_TEST_TMPDIR/nochrony"
  mkdir -p "$d"
  for s in "$REPO_ROOT"/tests/stubs/*; do
    [ "${s##*/}" = chronyc ] || ln -s "$s" "$d/"
  done
  PATH="$d:$(printf '%s' "$PATH" | tr ':' '\n' | grep -vx "$REPO_ROOT/tests/stubs" | paste -sd:)"
  run _doctor_time
  assert_success
  assert_output --partial "✓"
  export TIMEDATECTL_STUB_SYNC=no
  run _doctor_time
  assert_success
  assert_output --partial "Warning"
}

@test "doctor clock: a GPS plugged in but not used for time gets a tip" {
  load_doctor
  gps
  run _doctor_time
  assert_success
  assert_output --partial "grid --gps-time"
  gps_time_apply >/dev/null
  run _doctor_time
  refute_output --partial "grid --gps-time"
}

@test "doctor runs the clock check" {
  grep -q '_doctor_time' "$REPO_ROOT/cmd/doctor.sh"
  load_doctor
  declare -f _doctor_system | grep -q '_doctor_time'
}
