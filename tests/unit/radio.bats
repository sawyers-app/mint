#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

DIGIRIG_ID="usb-Silicon_Labs_CP2102N_USB_to_UART_Bridge_Controller_a1b2c3d4e5f6-if00-port0"
FT891_CAT="usb-Silicon_Labs_CP2105_Dual_USB_to_UART_Bridge_Controller_01A2B3C4-if00-port0"
FT891_STD="usb-Silicon_Labs_CP2105_Dual_USB_to_UART_Bridge_Controller_01A2B3C4-if01-port0"
IC7300_CAT="usb-Silicon_Labs_CP2102_USB_to_UART_Bridge_Controller_IC-7300_02038316-if00-port0"

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester XX_REPO_DIR="$REPO_ROOT"
  for l in brand core ui state journal identity template radio; do source "$REPO_ROOT/lib/$l.sh"; done
  xx_paths_init
  log_init
  export XX_SERIAL_BYID_DIR="$BATS_TEST_TMPDIR/by-id"
  export XX_UDEV_DIR="$BATS_TEST_TMPDIR/udev"
  export XX_MODPROBE_DIR="$BATS_TEST_TMPDIR/modprobe"
  export UDEVADM_STUB_DIR="$BATS_TEST_TMPDIR/udevprops"
  mkdir -p "$XX_SERIAL_BYID_DIR" "$UDEVADM_STUB_DIR"
  CONF="$XX_CONFIG_DIR/radio.conf"
}

# fake_serial <by-id name> <vid> <pid> <serial> <ifnum>
fake_serial() {
  ln -s ../../ttyUSB9 "$XX_SERIAL_BYID_DIR/$1"
  printf 'ID_VENDOR_ID=%s\nID_MODEL_ID=%s\nID_SERIAL_SHORT=%s\nID_USB_INTERFACE_NUM=%s\n' "$2" "$3" "$4" "$5" \
    > "$UDEVADM_STUB_DIR/$1"
}
fake_digirig() { fake_serial "$DIGIRIG_ID" 10c4 ea60 a1b2c3d4e5f6 00; }
fake_ft891() {
  fake_serial "$FT891_CAT" 10c4 ea70 01A2B3C4 00
  fake_serial "$FT891_STD" 10c4 ea70 01A2B3C4 01
}
cards_digirig() {
  export ARECORD_STUB_LIST=$'card 0: PCH [HDA Intel PCH], device 0: ALC269VC Analog [ALC269VC Analog]\ncard 1: Device [USB PnP Sound Device], device 0: USB Audio [USB Audio]'
}
fake_ft891_digirig() { fake_digirig; fake_ft891; cards_digirig; }
conf() { _kv_get "$CONF" "$1"; }
groups_journaled() { journal_list radio | awk -F'\t' '$3 == "group"' | wc -l | tr -d ' '; }

# ---- profiles ----

@test "every radio profile loads and has the required keys" {
  local p k n=0
  for p in ft-891 ic-7300 ic-705 ic-9700 anytone baofeng other; do
    [ -f "$REPO_ROOT/radios/$p.conf" ]
    for k in NAME RIG_MODEL BAUD CAT NOTE; do
      radio_profile_get "$p" "$k" >/dev/null || { echo "$p lacks $k"; return 1; }
    done
    [[ "$(radio_profile_get "$p" RIG_MODEL)" =~ ^[1-9][0-9]*$ ]]
    case "$(radio_profile_get "$p" CAT)" in yes|no) ;; *) echo "$p CAT"; return 1 ;; esac
    case " 4800 9600 19200 38400 57600 115200 " in *" $(radio_profile_get "$p" BAUD) "*) ;; *) echo "$p BAUD"; return 1 ;; esac
    n=$((n + 1))
  done
  [ "$n" -eq 7 ]
  run radio_list_profiles
  assert_success
  assert_line --partial "ft-891"
  refute_line --partial "iface-"
}

@test "every interface profile loads and has the required keys" {
  local i k
  for i in digirig signalink builtin none; do
    [ -f "$REPO_ROOT/radios/iface-$i.conf" ]
    for k in NAME PTT_METHOD USB_MATCH AUDIO_MATCH NOTE; do
      radio_iface_get "$i" "$k" >/dev/null || { echo "$i lacks $k"; return 1; }
    done
    case "$(radio_iface_get "$i" PTT_METHOD)" in cat|rts|vox) ;; *) echo "$i PTT"; return 1 ;; esac
  done
}

@test "Hamlib model numbers match Hamlib 4.7.2 riglist.h" {
  [ "$(radio_profile_get ft-891 RIG_MODEL)" = 1036 ]
  [ "$(radio_profile_get ic-7300 RIG_MODEL)" = 3073 ]
  [ "$(radio_profile_get ic-9700 RIG_MODEL)" = 3081 ]
  [ "$(radio_profile_get ic-705 RIG_MODEL)" = 3085 ]
  [ "$(radio_profile_get baofeng RIG_MODEL)" = 1 ]
  [ "$(radio_profile_get anytone RIG_MODEL)" = 1 ]
  [ "$(radio_profile_get ft-891 RIG_NAME)" = "Yaesu FT-891" ]
  [ "$(radio_profile_get ic-7300 FLRIG_RIG)" = "IC-7300" ]
  grep -q 'riglist.h' "$REPO_ROOT/radios/ft-891.conf"
}

@test "an unknown radio or interface is refused with the list of choices" {
  run --separate-stderr radio_apply ft-8910 digirig
  assert_failure
  [[ "$stderr" == *"ft-891"* ]]
  run --separate-stderr radio_apply ft-891 digirag
  assert_failure
  [[ "$stderr" == *"signalink"* ]]
  [ ! -e "$CONF" ]
}

# ---- detection ----

@test "radio_detect_devices lists USB serial ids and sound cards" {
  fake_ft891_digirig
  run radio_detect_devices
  assert_success
  assert_output --partial "10c4:ea60"
  assert_output --partial "$DIGIRIG_ID"
  assert_output --partial "10c4:ea70"
  assert_output --partial "USB PnP Sound Device"
}

# ---- radio_apply ----

@test "Digirig absent: apply fails naming the Digirig and writes nothing" {
  fake_ft891
  cards_digirig
  run --separate-stderr radio_apply ft-891 digirig
  assert_failure
  [[ "$stderr" == *Digirig* ]]
  [[ "$stderr" == *"/dev/serial/by-id"* ]]
  [ ! -e "$CONF" ]
  [ ! -e "$XX_UDEV_DIR" ]
  [ "$(journal_list | wc -l | tr -d ' ')" = 0 ]
  run ! grep -q usermod "$STUB_LOG"
}

@test "Digirig sound card missing: apply fails and writes nothing" {
  fake_digirig
  fake_ft891
  run --separate-stderr radio_apply ft-891 digirig
  assert_failure
  [[ "$stderr" == *Digirig* ]]
  [[ "$stderr" == *"sound card"* ]]
  [ ! -e "$CONF" ]
}

@test "FT-891's own USB cable missing: apply fails naming the radio" {
  fake_digirig
  cards_digirig
  run --separate-stderr radio_apply ft-891 digirig
  assert_failure
  [[ "$stderr" == *FT-891* ]]
  [[ "$stderr" == *USB* ]]
  [ ! -e "$CONF" ]
}

@test "an Icom's CP2102 is not mistaken for a Digirig" {
  fake_serial "$IC7300_CAT" 10c4 ea60 IC-7300_02038316 00
  cards_digirig
  run --separate-stderr radio_apply baofeng digirig
  assert_failure
  [[ "$stderr" == *Digirig* ]]
}

@test "devices present: installs udev rules, journals 3 groups, writes radio.conf" {
  fake_ft891_digirig
  run radio_apply ft-891 digirig
  assert_success
  assert_output --partial "Log out"
  local dr="$XX_UDEV_DIR/60-amrron-digirig.rules" rr="$XX_UDEV_DIR/60-amrron-radio.rules"
  [ -f "$dr" ] && [ -f "$rr" ]
  grep -q 'ENV{ID_SERIAL_SHORT}=="a1b2c3d4e5f6"' "$dr"
  grep -q 'SYMLINK+="digirig"' "$dr"
  grep -q 'ENV{ID_MODEL_ID}=="ea70"' "$rr"
  grep -q 'ENV{ID_USB_INTERFACE_NUM}=="00"' "$rr"
  grep -q 'SYMLINK+="radio-cat"' "$rr"
  [ "$(groups_journaled)" = 3 ]
  grep -q '^usermod -aG dialout tester$' "$STUB_LOG"
  grep -q '^usermod -aG audio tester$' "$STUB_LOG"
  grep -q '^usermod -aG plugdev tester$' "$STUB_LOG"
  grep -q '^sudo udevadm control --reload$' "$STUB_LOG"
  grep -q '^sudo udevadm trigger' "$STUB_LOG"
  [ "$(stat -c %a "$CONF")" = 600 ]
  [ "$(conf XX_RADIO)" = ft-891 ]
  [ "$(conf XX_IFACE)" = digirig ]
  [ "$(conf XX_RIG_MODEL)" = 1036 ]
  [ "$(conf XX_RIG_NAME)" = "Yaesu FT-891" ]
  [ "$(conf XX_FLRIG_RIG)" = FT-891 ]
  [ "$(conf XX_RIG_BAUD)" = 9600 ]
  [ "$(conf XX_CAT_DEV)" = /dev/radio-cat ]
  [ "$(conf XX_PTT_METHOD)" = cat ]
  [ "$(conf XX_PTT_DEV)" = none ]
  [ "$(conf XX_AUDIO_IN)" = "plughw:CARD=Device,DEV=0" ]
  [ "$(conf XX_AUDIO_OUT)" = "plughw:CARD=Device,DEV=0" ]
}

@test "applying again adds no groups and does not ask to log out" {
  fake_ft891_digirig
  radio_apply ft-891 digirig
  run radio_apply ft-891 digirig
  assert_success
  refute_output --partial "Log out"
  [ "$(groups_journaled)" = 3 ]
  [ "$(journal_list radio | awk -F'\t' '$3 == "file"' | wc -l | tr -d ' ')" = 2 ]
}

@test "already in every group: no group rows and no log-out message" {
  export ID_STUB_GROUPS="tester dialout audio plugdev"
  fake_ft891_digirig
  run radio_apply ft-891 digirig
  assert_success
  refute_output --partial "Log out"
  [ "$(groups_journaled)" = 0 ]
}

@test "Baofeng with a Digirig: RTS keying on /dev/digirig, no CAT, no radio rule" {
  fake_digirig
  cards_digirig
  run radio_apply baofeng digirig
  assert_success
  [ "$(conf XX_RIG_MODEL)" = 1 ]
  [ "$(conf XX_RIG_NAME)" = None ]
  [ "$(conf XX_PTT_METHOD)" = rts ]
  [ "$(conf XX_PTT_DEV)" = /dev/digirig ]
  [ "$(conf XX_CAT_DEV)" = none ]
  [ -f "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
  [ ! -e "$XX_UDEV_DIR/60-amrron-radio.rules" ]
}

@test "IC-7300 over its own USB: CAT keying, Icom sound card" {
  fake_serial "$IC7300_CAT" 10c4 ea60 IC-7300_02038316 00
  export ARECORD_STUB_LIST=$'card 0: PCH [HDA Intel PCH], device 0: ALC [ALC]\ncard 2: CODEC [USB Audio CODEC], device 0: USB Audio [USB Audio]'
  run radio_apply ic-7300 builtin
  assert_success
  [ "$(conf XX_RIG_MODEL)" = 3073 ]
  [ "$(conf XX_PTT_METHOD)" = cat ]
  [ "$(conf XX_AUDIO_IN)" = "plughw:CARD=CODEC,DEV=0" ]
  [ ! -e "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
  grep -q 'ENV{ID_SERIAL_SHORT}=="IC-7300_02038316"' "$XX_UDEV_DIR/60-amrron-radio.rules"
  grep -q 'SYMLINK+="radio-cat"' "$XX_UDEV_DIR/60-amrron-radio.rules"
}

@test "switching from Digirig to SignaLink removes the Digirig rule" {
  fake_ft891_digirig
  radio_apply ft-891 digirig
  export ARECORD_STUB_LIST=$'card 1: CODEC [USB Audio CODEC], device 0: USB Audio [USB Audio]'
  run radio_apply ft-891 signalink
  assert_success
  [ ! -e "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
  [ -f "$XX_UDEV_DIR/60-amrron-radio.rules" ]
  [ "$(conf XX_IFACE)" = signalink ]
  [ "$(conf XX_PTT_METHOD)" = cat ]
}

@test "two matching sound cards: asks which one (plain UI reads the number)" {
  fake_ft891_digirig
  export ARECORD_STUB_LIST=$'card 1: Device [USB PnP Sound Device], device 0: USB Audio [USB Audio]\ncard 2: Device_1 [USB PnP Sound Device], device 0: USB Audio [USB Audio]'
  run radio_apply ft-891 digirig <<< "2"
  assert_success
  assert_output --partial "sound card"
  [ "$(conf XX_AUDIO_IN)" = "plughw:CARD=Device_1,DEV=0" ]
}

@test "cancelling the sound-card choice changes nothing" {
  fake_ft891_digirig
  export ARECORD_STUB_LIST=$'card 1: Device [USB PnP Sound Device], device 0: USB Audio [USB Audio]\ncard 2: Device_1 [USB PnP Sound Device], device 0: USB Audio [USB Audio]'
  run radio_apply ft-891 digirig <<< "q"
  assert_failure
  [ ! -e "$CONF" ]
  [ "$(journal_list | wc -l | tr -d ' ')" = 0 ]
}

@test "apply re-renders app configs from the new radio.conf" {
  fake_ft891_digirig
  export XX_CALL=KD7ABC XX_GRID=CN87up XX_NAME_OP="Pat Smith"
  id_save
  unset XX_CALL XX_GRID XX_NAME_OP
  state_set wsjtx 2.7.0 apt ok
  radio_apply ft-891 digirig
  grep -qx 'Rig=Yaesu FT-891' "$HOME/.config/WSJT-X.ini"
  grep -qx 'CATSerialRate=9600' "$HOME/.config/WSJT-X.ini"
  grep -qx 'PTTMethod=PTT_method_CAT' "$HOME/.config/WSJT-X.ini"
}

# ---- amrron radio command ----

@test "radio --profile/--iface works non-interactively; --undo restores rules and groups" {
  fake_ft891_digirig
  printf 'mine' > "$BATS_TEST_TMPDIR/orig.rules"
  mkdir -p "$XX_UDEV_DIR"
  cp "$BATS_TEST_TMPDIR/orig.rules" "$XX_UDEV_DIR/60-amrron-radio.rules"
  run "$REPO_ROOT/bin/dispatch" radio --profile ft-891 --iface digirig
  assert_success
  [ -f "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
  run "$REPO_ROOT/bin/dispatch" radio --undo
  assert_success
  [ ! -e "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
  [ "$(cat "$XX_UDEV_DIR/60-amrron-radio.rules")" = mine ]
  grep -q '^gpasswd -d tester dialout$' "$STUB_LOG"
  grep -q '^gpasswd -d tester audio$' "$STUB_LOG"
  grep -q '^gpasswd -d tester plugdev$' "$STUB_LOG"
  [ "$(journal_list radio | wc -l | tr -d ' ')" = 0 ]
}

@test "radio shows the Baofeng note (no CAT) and the AnyTone note (qdmr)" {
  fake_digirig
  cards_digirig
  run "$REPO_ROOT/bin/dispatch" radio --profile baofeng --iface digirig
  assert_success
  assert_output --partial "no computer control (CAT)"
  run "$REPO_ROOT/bin/dispatch" radio --profile anytone --iface digirig
  assert_success
  assert_output --partial "qdmr"
}

@test "interactive radio: pick radio and interface by number, notes shown, test declined" {
  fake_digirig
  cards_digirig
  local n
  n="$(radio_list_profiles | awk '$1 == "baofeng" { print NR }')"
  run "$REPO_ROOT/bin/dispatch" radio <<< "$n
1
y
n
n"
  assert_success
  assert_output --partial "no computer control (CAT)"
  [ "$(conf XX_RADIO)" = baofeng ]
  [ "$(conf XX_IFACE)" = digirig ]
  [ ! -e "$XX_MODPROBE_DIR" ]
}

@test "interactive radio: cancelling the first question changes nothing" {
  run "$REPO_ROOT/bin/dispatch" radio <<< "q"
  assert_failure
  assert_output --partial "Nothing was changed"
  [ ! -e "$CONF" ]
}

@test "radio --detect lists devices" {
  fake_digirig
  run "$REPO_ROOT/bin/dispatch" radio --detect
  assert_success
  assert_output --partial "10c4:ea60"
}

# ---- SDR ----

@test "SDR: rules for RTL-SDR, HackRF and Airspy plus plugdev; blacklist only for RTL-SDR" {
  run radio_sdr_apply
  assert_success
  local r="$XX_UDEV_DIR/60-amrron-sdr.rules"
  grep -q '"0bda".*"2838"' "$r"
  grep -q '"1d50".*"6089"' "$r"
  grep -q '"1d50".*"60a1"' "$r"
  [ ! -e "$XX_MODPROBE_DIR/amrron-rtlsdr-blacklist.conf" ]
  [ "$(groups_journaled)" = 1 ]
  run radio_sdr_apply rtlsdr
  assert_success
  local b="$XX_MODPROBE_DIR/amrron-rtlsdr-blacklist.conf"
  grep -qx 'blacklist dvb_usb_rtl28xxu' "$b"
  grep -qx 'blacklist rtl2832' "$b"
  grep -qx 'blacklist rtl2830' "$b"
  assert_output --partial "Unplug"
  journal_undo radio
  [ ! -e "$b" ] && [ ! -e "$r" ]
}

@test "radio --rtlsdr installs the blacklist" {
  run "$REPO_ROOT/bin/dispatch" radio --rtlsdr
  assert_success
  [ -f "$XX_MODPROBE_DIR/amrron-rtlsdr-blacklist.conf" ]
}

# ---- amrron test ----

# write_conf <ptt> [cat]: a radio.conf pointing at fake device files.
write_conf() {
  : > "$BATS_TEST_TMPDIR/cat"
  : > "$BATS_TEST_TMPDIR/digirig"
  local cat_dev=none ptt_dev=none model=1
  if [ "${2:-}" = cat ]; then cat_dev="$BATS_TEST_TMPDIR/cat"; model=1036; fi
  if [ "$1" = rts ]; then ptt_dev="$BATS_TEST_TMPDIR/digirig"; fi
  _kv_write "$CONF" XX_RADIO=ft-891 XX_IFACE=digirig "XX_RIG_MODEL=$model" "XX_RIG_BAUD=9600" \
    "XX_CAT_DEV=$cat_dev" "XX_PTT_METHOD=$1" "XX_PTT_DEV=$ptt_dev" XX_RIG_HANDSHAKE=None \
    "XX_AUDIO_IN=plughw:CARD=Device,DEV=0" "XX_AUDIO_OUT=plughw:CARD=Device,DEV=0"
  cards_digirig
}

# raw_level <hex-byte-pair> <count>: a raw S16_LE file of one repeated sample.
raw_level() {
  local f="$BATS_TEST_TMPDIR/rec.raw" i
  : > "$f"
  for ((i = 0; i < $2; i++)); do printf "$1" >> "$f"; done
  export ARECORD_STUB_RAW="$f"
}

@test "test: reads the frequency over CAT; declining PTT never keys" {
  write_conf cat cat
  raw_level '\x00\x10' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "n"
  assert_success
  assert_output --partial "14.074"
  grep -q "^rigctl -m 1036 -r $BATS_TEST_TMPDIR/cat -s 9600 -C serial_handshake=None f$" "$STUB_LOG"
  run ! grep -q 'T 1' "$STUB_LOG"
  grep -q '^arecord -D plughw:CARD=Device,DEV=0 -d 3' "$STUB_LOG"
}

@test "test: confirmed CAT PTT warns it transmits, keys and always unkeys" {
  write_conf cat cat
  raw_level '\x00\x10' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "y"
  assert_success
  assert_output --partial "TRANSMIT"
  grep -q '^rigctl< T 1$' "$STUB_LOG"
  grep -q '^rigctl< T 0$' "$STUB_LOG"
  grep -q "^rigctl -m 1036 -r $BATS_TEST_TMPDIR/cat -s 9600 -C serial_handshake=None T 0$" "$STUB_LOG"
}

@test "test: RTS keying goes through rigctl -P RTS on the Digirig port" {
  write_conf rts
  raw_level '\x00\x10' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "y"
  assert_success
  grep -q "^rigctl -m 1 -P RTS -p $BATS_TEST_TMPDIR/digirig$" "$STUB_LOG"
  grep -q '^rigctl< T 1$' "$STUB_LOG"
}

@test "test: VOX plays a 1500 Hz tone" {
  write_conf vox
  raw_level '\x00\x10' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "y"
  assert_success
  grep -q '^speaker-test -D plughw:CARD=Device,DEV=0 -t sine -f 1500' "$STUB_LOG"
}

@test "test: missing CAT device is reported with a fix" {
  write_conf cat cat
  rm "$BATS_TEST_TMPDIR/cat"
  run "$REPO_ROOT/bin/dispatch" test <<< "n"
  assert_failure
  assert_output --partial "$XX_PREFIX radio"
  run ! grep -q '^rigctl' "$STUB_LOG"
}

@test "test: audio level is judged too low, OK or too hot" {
  write_conf vox
  raw_level '\x00\x00' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "n"
  assert_output --partial "too low"
  raw_level '\x00\x10' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "n"
  assert_output --partial "level OK"
  raw_level '\x00\x7d' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "n"
  assert_output --partial "too hot"
}

@test "test: no radio.conf points at amrron radio" {
  run "$REPO_ROOT/bin/dispatch" test
  assert_failure
  assert_output --partial "$XX_PREFIX radio"
}
