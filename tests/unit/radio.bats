#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

DIGIRIG_ID="usb-Silicon_Labs_CP2102N_USB_to_UART_Bridge_Controller_a1b2c3d4e5f6-if00-port0"
DIGIRIG2_ID="usb-Silicon_Labs_CP2102N_USB_to_UART_Bridge_Controller_ffff0000eeee-if00-port0"
FT891_CAT="usb-Silicon_Labs_CP2105_Dual_USB_to_UART_Bridge_Controller_01A2B3C4-if00-port0"
FT891_STD="usb-Silicon_Labs_CP2105_Dual_USB_to_UART_Bridge_Controller_01A2B3C4-if01-port0"
IC7300_CAT="usb-Silicon_Labs_CP2102_USB_to_UART_Bridge_Controller_IC-7300_02038316-if00-port0"
CM108_SRC="alsa_input.usb-C-Media_Electronics_Inc._USB_PnP_Sound_Device-00.mono-fallback"
CM108_SINK="alsa_output.usb-C-Media_Electronics_Inc._USB_PnP_Sound_Device-00.analog-stereo"

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester XX_REPO_DIR="$REPO_ROOT"
  load_libs
  xx_paths_init
  log_init
  export XX_SERIAL_BYID_DIR="$BATS_TEST_TMPDIR/by-id"
  export XX_UDEV_DIR="$BATS_TEST_TMPDIR/udev"
  export XX_MODPROBE_DIR="$BATS_TEST_TMPDIR/modprobe"
  export XX_SOUND_SYSFS="$BATS_TEST_TMPDIR/sound"
  export UDEVADM_STUB_DIR="$BATS_TEST_TMPDIR/udevprops"
  # The systemctl stub reports units active unless listed here: `amrron test` takes the
  # direct serial path unless a test says rigctld is running.
  export SYSTEMCTL_STUB_INACTIVE=amrron-rigctld.service
  # This login session already has the radio groups (tests that need a fresh login unset it).
  export ID_STUB_SESSION_GROUPS="tester users dialout audio plugdev"
  mkdir -p "$XX_SERIAL_BYID_DIR" "$UDEVADM_STUB_DIR"
  CONF="$XX_CONFIG_DIR/radio.conf"
}

# fake_serial <by-id name> <vid> <pid> <serial> <ifnum> [ID_PATH]
fake_serial() {
  ln -s /dev/null "$XX_SERIAL_BYID_DIR/$1"   # a character device, like a real tty
  {
    printf 'ID_VENDOR_ID=%s\nID_MODEL_ID=%s\nID_USB_INTERFACE_NUM=%s\n' "$2" "$3" "$5"
    [ -z "$4" ] || printf 'ID_SERIAL_SHORT=%s\n' "$4"
    [ -z "${6:-}" ] || printf 'ID_PATH=%s\n' "$6"
  } > "$UDEVADM_STUB_DIR/$1"
}
# fake_card_path <card-num> <ID_PATH>: what udev says about /sys/class/sound/card<N>.
fake_card_path() {
  printf 'ID_VENDOR_ID=0d8c\nID_MODEL_ID=0012\nID_PATH=%s\n' "$2" > "$UDEVADM_STUB_DIR/card$1"
}
fake_digirig() { fake_serial "$DIGIRIG_ID" 10c4 ea60 a1b2c3d4e5f6 00; }
fake_ft891() {
  fake_serial "$FT891_CAT" 10c4 ea70 01A2B3C4 00
  fake_serial "$FT891_STD" 10c4 ea70 01A2B3C4 01
}
cards_none() { export ARECORD_STUB_LIST=$'card 0: PCH [HDA Intel PCH], device 0: ALC269VC Analog [ALC269VC Analog]'; }
cards_digirig() {
  export ARECORD_STUB_LIST=$'card 0: PCH [HDA Intel PCH], device 0: ALC269VC Analog [ALC269VC Analog]\ncard 1: Device [USB PnP Sound Device], device 0: USB Audio [USB Audio]'
}
pulse_card1() {
  export PACTL_STUB_SOURCES=$'Source #40\n\tState: SUSPENDED\n\tName: alsa_output.usb-C-Media_Electronics_Inc._USB_PnP_Sound_Device-00.analog-stereo.monitor\n\tProperties:\n\t\talsa.card = "1"\nSource #41\n\tName: alsa_input.pci-0000_00_1f.3.analog-stereo\n\tProperties:\n\t\talsa.card = "0"\nSource #42\n\tName: '"$CM108_SRC"$'\n\tDescription: USB PnP Sound Device Mono\n\tProperties:\n\t\talsa.card = "1"'
  export PACTL_STUB_SINKS=$'Sink #50\n\tName: alsa_output.pci-0000_00_1f.3.analog-stereo\n\tProperties:\n\t\talsa.card = "0"\nSink #51\n\tName: '"$CM108_SINK"$'\n\tProperties:\n\t\talsa.card = "1"'
}
fake_ft891_digirig() { fake_digirig; fake_ft891; cards_digirig; }
conf() { _kv_get "$CONF" "$1"; }
groups_journaled() { journal_list radio | awk -F'\t' '$3 == "group"' | wc -l | tr -d ' '; }

# ---- profiles ----

@test "every radio profile loads and has the required keys" {
  local p k f n=0 listed
  listed=" $(radio_list_profiles | cut -f1 | tr '\n' ' ') "
  for f in "$REPO_ROOT"/radios/*.conf; do
    p="${f##*/}"; p="${p%.conf}"
    case "$p" in iface-*) continue ;; esac
    [[ "$listed" == *" $p "* ]] || { echo "$p is not in radio_list_profiles"; return 1; }
    for k in NAME RIG_MODEL BAUD CAT NOTE HANDSHAKE; do
      radio_profile_get "$p" "$k" >/dev/null || { echo "$p lacks $k"; return 1; }
    done
    [[ "$(radio_profile_get "$p" RIG_MODEL)" =~ ^[1-9][0-9]*$ ]]
    case "$(radio_profile_get "$p" CAT)" in yes|no) ;; *) echo "$p CAT"; return 1 ;; esac
    case " 4800 9600 19200 38400 57600 115200 " in *" $(radio_profile_get "$p" BAUD) "*) ;; *) echo "$p BAUD"; return 1 ;; esac
    case "$(radio_profile_get "$p" CAT_VIA)" in ''|usb|iface) ;; *) echo "$p CAT_VIA"; return 1 ;; esac
    if [ "$(radio_profile_get "$p" CAT)" = yes ] && [ "$(radio_profile_get "$p" CAT_VIA)" != iface ]; then
      radio_profile_get "$p" CAT_USB >/dev/null || { echo "$p lacks CAT_USB"; return 1; }
    fi
    n=$((n + 1))
  done
  [ "$n" -eq 23 ]
  [ "$(radio_list_profiles | wc -l | tr -d ' ')" -eq 23 ]
  [ "$(radio_list_profiles | tail -n 1 | cut -f1)" = other ]
  run radio_list_profiles
  assert_success
  assert_line --partial "ft-891"
  refute_line --partial "iface-"
}

@test "every interface profile loads and has the required keys" {
  local i k
  for i in digirig dr-891 signalink builtin none; do
    [ -f "$REPO_ROOT/radios/iface-$i.conf" ]
    for k in NAME PTT_METHOD USB_MATCH AUDIO_MATCH NOTE CAT_USE; do
      radio_iface_get "$i" "$k" >/dev/null || { echo "$i lacks $k"; return 1; }
    done
    case "$(radio_iface_get "$i" PTT_METHOD)" in cat|rts|vox) ;; *) echo "$i PTT"; return 1 ;; esac
    case "$(radio_iface_get "$i" CAT_USE)" in required|optional|none) ;; *) echo "$i CAT_USE"; return 1 ;; esac
  done
  [ "$(radio_iface_get signalink PTT_METHOD)" = vox ]
  [ "$(radio_iface_get signalink CAT_USE)" = optional ]
}

@test "Hamlib model numbers match Hamlib 4.7.2 riglist.h" {
  [ "$(radio_profile_get ft-891 RIG_MODEL)" = 1036 ]
  [ "$(radio_profile_get ic-7300 RIG_MODEL)" = 3073 ]
  [ "$(radio_profile_get ic-9700 RIG_MODEL)" = 3081 ]
  [ "$(radio_profile_get ic-705 RIG_MODEL)" = 3085 ]
  [ "$(radio_profile_get baofeng RIG_MODEL)" = 1 ]
  [ "$(radio_profile_get anytone RIG_MODEL)" = 1 ]
  [ "$(radio_profile_get ft-891 RIG_NAME)" = "Yaesu FT-891" ]
  [ "$(radio_profile_get ft-891 HANDSHAKE)" = None ]
  [ "$(radio_profile_get ic-7300 FLRIG_RIG)" = "IC-7300" ]
  grep -q 'riglist.h' "$REPO_ROOT/radios/ft-891.conf"
}

@test "Phase 1.1 radios: Hamlib 4.7.2 model number, Hamlib's top serial rate, flrig name, CAT path" {
  # model = include/hamlib/riglist.h RIG_MAKE_MODEL(backend, n); baud = the rig caps'
  # serial_rate_max (rigs/yaesu, rigs/icom, rigs/kenwood/k3.c); flrig = src/rigs/*/<rig>.cxx name_.
  local p model baud flrig via iface
  while read -r p model baud flrig via; do
    [ "$(radio_profile_get "$p" RIG_MODEL)" = "$model" ] || { echo "$p model"; return 1; }
    [ "$(radio_profile_get "$p" BAUD)" = "$baud" ] || { echo "$p baud"; return 1; }
    [ "$(radio_profile_get "$p" FLRIG_RIG)" = "$flrig" ] || { echo "$p flrig"; return 1; }
    [ "$(radio_profile_get "$p" CAT)" = yes ] || { echo "$p CAT"; return 1; }
    [ "$(radio_profile_get "$p" HANDSHAKE)" = None ] || { echo "$p handshake"; return 1; }
    [ "$(radio_profile_get "$p" CAT_VIA || echo usb)" = "$via" ] || { echo "$p CAT_VIA"; return 1; }
    [ "$(radio_profile_get "$p" TESTED)" = no ] || { echo "$p TESTED"; return 1; }
    for iface in $(radio_profile_get "$p" IFACES); do
      [ -f "$REPO_ROOT/radios/iface-$iface.conf" ] || { echo "$p iface $iface"; return 1; }
    done
    grep -q 'riglist.h' "$REPO_ROOT/radios/$p.conf" || { echo "$p source comment"; return 1; }
  done <<'T'
ft-817 1020 38400 FT-817 iface
ft-818 1041 38400 FT-818ND iface
ft-857 1022 38400 FT-857D iface
ft-897 1023 38400 FT-897D iface
ft-991a 1035 38400 FT-991A usb
ft-710 1049 115200 FT-710 usb
ftdx-10 1042 38400 FTDX10 usb
ftdx-3000 1037 38400 FTDX3000 usb
ic-7100 3070 19200 IC-7100 usb
ic-7200 3061 19200 IC-7200 usb
ic-718 3013 19200 IC-718 iface
ic-706mkiig 3011 19200 IC-706MKIIG iface
kx2 2044 38400 KX2 usb
kx3 2045 38400 KX3 usb
ic-7410 3067 19200 IC-7410 usb
ft-990 1016 4800 FT-990 iface
T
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

@test "radio_detect_devices lists USB serial ids and sound cards, and untested profiles" {
  fake_ft891_digirig
  run radio_detect_devices
  assert_success
  assert_output --partial "10c4:ea60"
  assert_output --partial "$DIGIRIG_ID"
  assert_output --partial "10c4:ea70"
  assert_output --partial "USB PnP Sound Device"
  assert_output --partial "ic-705"
  assert_output --partial "tested on hardware: no"
  refute_output --partial "ft-891 (Yaesu FT-891): tested on hardware: no"
}

# ---- radio_apply: refusals ----

@test "Digirig absent (no serial port, no sound card): apply fails naming the Digirig and writes nothing" {
  fake_ft891
  cards_none
  run --separate-stderr radio_apply ft-891 digirig
  assert_failure
  [[ "$stderr" == *Digirig* ]]
  [[ "$stderr" == *"arecord -l"* ]]
  [ ! -e "$CONF" ]
  [ ! -e "$XX_UDEV_DIR" ]
  [ "$(journal_list | wc -l | tr -d ' ')" = 0 ]
  run ! grep -q usermod "$STUB_LOG"
}

@test "Baofeng with a Digirig whose serial port is missing: refused, nothing written" {
  cards_digirig
  run --separate-stderr radio_apply baofeng digirig
  assert_failure
  [[ "$stderr" == *Digirig* ]]
  [[ "$stderr" == *"/dev/serial/by-id"* ]]
  [ ! -e "$CONF" ]
}

@test "Baofeng with a Digirig whose sound card is missing: refused, nothing written" {
  fake_digirig
  cards_none
  run --separate-stderr radio_apply baofeng digirig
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

# ---- radio_apply: success ----

@test "FT-891 + Digirig: CAT on the radio's USB, Digirig serial not needed, 3 groups, radio.conf" {
  fake_ft891_digirig
  pulse_card1
  run radio_apply ft-891 digirig
  assert_success
  assert_output --partial "Log out"
  local rr="$XX_UDEV_DIR/60-amrron-radio.rules"
  [ -f "$rr" ]
  [ ! -e "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
  grep -q 'ENV{ID_MODEL_ID}=="ea70"' "$rr"
  grep -q 'ENV{ID_SERIAL_SHORT}=="01A2B3C4"' "$rr"
  grep -q 'ENV{ID_USB_INTERFACE_NUM}=="00"' "$rr"
  grep -q 'SYMLINK+="radio-cat"' "$rr"
  [ "$(groups_journaled)" = 3 ]
  grep -q '^usermod -aG dialout tester$' "$STUB_LOG"
  grep -q '^usermod -aG audio tester$' "$STUB_LOG"
  grep -q '^usermod -aG plugdev tester$' "$STUB_LOG"
  grep -q '^sudo udevadm control --reload$' "$STUB_LOG"
  grep -q '^sudo udevadm trigger --subsystem-match=tty --subsystem-match=usb$' "$STUB_LOG"
  [ "$(stat -c %a "$CONF")" = 600 ]
  [ "$(conf XX_RADIO)" = ft-891 ]
  [ "$(conf XX_IFACE)" = digirig ]
  [ "$(conf XX_RIG_MODEL)" = 1036 ]
  [ "$(conf XX_RIG_NAME)" = "Yaesu FT-891" ]
  [ "$(conf XX_FLRIG_RIG)" = FT-891 ]
  [ "$(conf XX_RIG_BAUD)" = 9600 ]
  [ "$(conf XX_RIG_HANDSHAKE)" = None ]
  [ "$(conf XX_CAT_DEV)" = /dev/radio-cat ]
  [ "$(conf XX_PTT_METHOD)" = cat ]
  [ "$(conf XX_PTT_DEV)" = none ]
  [ "$(conf XX_AUDIO_ALSA_IN)" = "plughw:CARD=Device,DEV=0" ]
  [ "$(conf XX_AUDIO_ALSA_OUT)" = "plughw:CARD=Device,DEV=0" ]
  [ "$(conf XX_AUDIO_IN)" = "plughw:CARD=Device,DEV=0" ]
  [ "$(conf XX_AUDIO_OUT)" = "plughw:CARD=Device,DEV=0" ]
  [ "$(conf XX_AUDIO_PULSE_IN)" = "$CM108_SRC" ]
  [ "$(conf XX_AUDIO_PULSE_OUT)" = "$CM108_SINK" ]
  [ "$(conf XX_AUDIO_PA_IN)" = "USB PnP Sound Device: USB Audio (hw:1,0)" ]
  [ "$(conf XX_AUDIO_PA_OUT)" = "USB PnP Sound Device: USB Audio (hw:1,0)" ]
}

@test "FT-891 + Digirig works with only the Digirig's sound card (DR-891 style hub, no CP2102 seen)" {
  fake_ft891
  cards_digirig
  run radio_apply ft-891 digirig
  assert_success
  [ "$(conf XX_PTT_METHOD)" = cat ]
  [ ! -e "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
}

@test "FT-891 + DR-891: radio's USB for CAT through the DR-891, its 'USB Audio Device' sound card" {
  fake_ft891
  export ARECORD_STUB_LIST=$'card 0: PCH [HDA Intel PCH], device 0: ALC [ALC]\ncard 2: Device [USB Audio Device], device 0: USB Audio [USB Audio]'
  run radio_apply ft-891 dr-891
  assert_success
  [ "$(conf XX_IFACE)" = dr-891 ]
  [ "$(conf XX_PTT_METHOD)" = cat ]
  [ "$(conf XX_CAT_DEV)" = /dev/radio-cat ]
  [ "$(conf XX_AUDIO_ALSA_IN)" = "plughw:CARD=Device,DEV=0" ]
  [ -f "$XX_UDEV_DIR/60-amrron-radio.rules" ]
  [ ! -e "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
}

@test "no matching PipeWire/Pulse node: pulse names left empty with a note" {
  fake_ft891_digirig
  run radio_apply ft-891 digirig
  assert_success
  assert_output --partial "Settings > Audio"
  [ "$(conf XX_AUDIO_PULSE_IN)" = "" ]
}

@test "applying again adds no groups and does not ask to log out" {
  fake_ft891_digirig
  radio_apply ft-891 digirig
  run radio_apply ft-891 digirig
  assert_success
  refute_output --partial "Log out"
  [ "$(groups_journaled)" = 3 ]
  [ "$(journal_list radio | awk -F'\t' '$3 == "file"' | wc -l | tr -d ' ')" = 1 ]
}

@test "already in every group: no group rows and no log-out message" {
  export ID_STUB_GROUPS="tester dialout audio plugdev"
  fake_ft891_digirig
  run radio_apply ft-891 digirig
  assert_success
  refute_output --partial "Log out"
  [ "$(groups_journaled)" = 0 ]
}

@test "Baofeng with a Digirig: RTS keying on /dev/digirig, rule matches its serial, no radio rule" {
  fake_digirig
  cards_digirig
  run radio_apply baofeng digirig
  assert_success
  [ "$(conf XX_RIG_MODEL)" = 1 ]
  [ "$(conf XX_RIG_NAME)" = None ]
  [ "$(conf XX_PTT_METHOD)" = rts ]
  [ "$(conf XX_PTT_DEV)" = /dev/digirig ]
  [ "$(conf XX_CAT_DEV)" = none ]
  grep -q 'ENV{ID_SERIAL_SHORT}=="a1b2c3d4e5f6"' "$XX_UDEV_DIR/60-amrron-digirig.rules"
  grep -q 'SYMLINK+="digirig"' "$XX_UDEV_DIR/60-amrron-digirig.rules"
  [ ! -e "$XX_UDEV_DIR/60-amrron-radio.rules" ]
}

@test "FT-817 + Digirig: CAT through the Digirig's serial port, keyed by its RTS on that same port" {
  fake_digirig
  cards_digirig
  run radio_apply ft-817 digirig
  assert_success
  [ "$(conf XX_RIG_MODEL)" = 1020 ]
  [ "$(conf XX_RIG_NAME)" = "Yaesu FT-817" ]
  [ "$(conf XX_RIG_BAUD)" = 38400 ]
  [ "$(conf XX_CAT_DEV)" = /dev/radio-cat ]
  # Linux raises RTS when a port opens; with PTT by RTS Hamlib drops it at once, so the
  # Digirig does not key while rigctld holds the port.
  [ "$(conf XX_PTT_METHOD)" = rts ]
  [ "$(conf XX_PTT_DEV)" = /dev/radio-cat ]
  grep -q 'ENV{ID_SERIAL_SHORT}=="a1b2c3d4e5f6"' "$XX_UDEV_DIR/60-amrron-radio.rules"
  grep -q 'SYMLINK+="radio-cat"' "$XX_UDEV_DIR/60-amrron-radio.rules"
  [ ! -e "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
}

@test "IC-718 + Digirig (no CI-V keying): CI-V and RTS keying on the Digirig's port; rigctld shares it" {
  fake_digirig
  cards_digirig
  run radio_apply ic-718 digirig
  assert_success
  [ "$(conf XX_RIG_MODEL)" = 3013 ]
  [ "$(conf XX_PTT_METHOD)" = rts ]
  [ "$(conf XX_PTT_DEV)" = /dev/radio-cat ]
  [ "$(conf XX_CAT_DEV)" = /dev/radio-cat ]
}

@test "FT-817 + Digirig without its serial port: refused, nothing written" {
  cards_digirig
  run --separate-stderr radio_apply ft-817 digirig
  assert_failure
  [[ "$stderr" == *Digirig* ]]
  [ ! -e "$CONF" ]
}

@test "FT-857 + SignaLink: no serial CAT path, so VOX and no CAT, with a note" {
  export ARECORD_STUB_LIST=$'card 1: CODEC [USB Audio CODEC], device 0: USB Audio [USB Audio]'
  run radio_apply ft-857 signalink
  assert_success
  assert_output --partial "frequency"
  [ "$(conf XX_PTT_METHOD)" = vox ]
  [ "$(conf XX_CAT_DEV)" = none ]
  [ "$(conf XX_RIG_MODEL)" = 1 ]
}

@test "FT-991A over its own USB (CP2105 Enhanced port): CAT keying, built-in sound card" {
  fake_serial "usb-Silicon_Labs_CP2105_Dual_USB_to_UART_Bridge_Controller_00A50791-if00-port0" 10c4 ea70 00A50791 00
  fake_serial "usb-Silicon_Labs_CP2105_Dual_USB_to_UART_Bridge_Controller_00A50791-if01-port0" 10c4 ea70 00A50791 01
  export ARECORD_STUB_LIST=$'card 2: CODEC [USB Audio CODEC], device 0: USB Audio [USB Audio]'
  run radio_apply ft-991a builtin
  assert_success
  [ "$(conf XX_RIG_MODEL)" = 1035 ]
  [ "$(conf XX_PTT_METHOD)" = cat ]
  [ "$(conf XX_FLRIG_RIG)" = FT-991A ]
  grep -q 'ENV{ID_USB_INTERFACE_NUM}=="00"' "$XX_UDEV_DIR/60-amrron-radio.rules"
}

# ---- "Other": any radio Hamlib knows ----

@test "radio_rig_list: Hamlib's radios as id<TAB>make model, Hamlib's own pseudo-rigs left out" {
  run radio_rig_list
  assert_success
  assert_line $'1020\tYaesu FT-817'
  assert_line $'2031\tKenwood TS-590S'
  assert_line $'3073\tIcom IC-7300'
  refute_line --partial "Dummy"
  refute_line --partial "NET rigctl"
}

@test "radio_rig_list: no rigctl means install Hamlib" {
  export RIGCTL_STUB_RC=127
  run --separate-stderr radio_rig_list
  assert_failure
  [[ "$stderr" == *"setup --only hamlib"* ]]
}

@test "radio_rig_caps: name, top serial rate and CAT keying from rigctl -u" {
  radio_rig_caps 1020
  [ "$_RIG_NAME" = "Yaesu FT-817" ]
  [ "$_RIG_BAUD" = 38400 ]
  [ "$_RIG_PTT" = cat ]
  radio_rig_caps 3013
  [ "$_RIG_BAUD" = 19200 ]
  [ "$_RIG_PTT" = none ]
  run --separate-stderr radio_rig_caps 2031
  assert_failure
  [[ "$stderr" == *"serial"* ]]
  run --separate-stderr radio_rig_caps 99999
  assert_failure
}

@test "radio_pick_rig (plain): search, then pick by number; no match asks again" {
  run --separate-stderr radio_pick_rig <<< "zzz-no-such
ft-81
2"
  assert_success
  [ "$output" = 1041 ]
  [[ "$stderr" == *"No radio matches"* ]]
}

@test "radio_pick_rig (gum): a searchable list" {
  export XX_UI=gum GUM_STUB_OUT="IC-718"
  run radio_pick_rig
  assert_success
  [ "$output" = 3013 ]
  grep -q '^gum filter' "$STUB_LOG"
}

@test "Other radio with CAT on a separate USB cable plus a Digirig: model from Hamlib, keyed over CAT" {
  fake_digirig
  cards_digirig
  fake_serial "usb-FTDI_FT232R_USB_UART_A50285BI-if00-port0" 0403 6001 A50285BI 00
  radio_set_other 1020 "usb-FTDI_FT232R_USB_UART_A50285BI-if00-port0"
  run radio_apply other digirig
  assert_success
  [ "$(conf XX_RADIO)" = other ]
  [ "$(conf XX_RIG_MODEL)" = 1020 ]
  [ "$(conf XX_RIG_NAME)" = "Yaesu FT-817" ]
  [ "$(conf XX_RIG_BAUD)" = 38400 ]
  [ "$(conf XX_CAT_DEV)" = /dev/radio-cat ]
  [ "$(conf XX_PTT_METHOD)" = cat ]
  [ "$(conf XX_FLRIG_RIG)" = NONE ]
  grep -q 'ENV{ID_SERIAL_SHORT}=="A50285BI"' "$XX_UDEV_DIR/60-amrron-radio.rules"
}

@test "Other radio that Hamlib cannot key, CAT on its own cable: the Digirig's RTS keys it" {
  fake_digirig
  cards_digirig
  fake_serial "usb-FTDI_FT232R_USB_UART_A50285BI-if00-port0" 0403 6001 A50285BI 00
  radio_set_other 3013 "usb-FTDI_FT232R_USB_UART_A50285BI-if00-port0"
  run radio_apply other digirig
  assert_success
  [ "$(conf XX_PTT_METHOD)" = rts ]
  [ "$(conf XX_PTT_DEV)" = /dev/digirig ]
  [ -f "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
}

@test "Other radio whose CAT port is the Digirig's own: RTS keying on that port" {
  fake_digirig
  cards_digirig
  radio_set_other 1020 "$DIGIRIG_ID"
  run radio_apply other digirig
  assert_success
  [ "$(conf XX_PTT_METHOD)" = rts ]
  [ "$(conf XX_PTT_DEV)" = /dev/radio-cat ]
  [ ! -e "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
}

@test "Other radio on an Icom's own CP2102 port plus a Digirig: not mistaken for the Digirig's port" {
  fake_digirig
  cards_digirig
  local icom="usb-Silicon_Labs_CP2102_USB_to_UART_Bridge_Controller_IC-7610_12001234-if00-port0"
  fake_serial "$icom" 10c4 ea60 IC-7610_12001234 00
  radio_set_other 1020 "$icom"
  run radio_apply other digirig
  assert_success
  [ "$(conf XX_PTT_METHOD)" = cat ]
  [ "$(conf XX_PTT_DEV)" != /dev/radio-cat ]
}

@test "Other radio: '.' or '..' as the CAT port is refused before anything changes" {
  fake_digirig
  run --separate-stderr radio_set_other 1020 ..
  assert_failure
  run --separate-stderr radio_set_other 1020 .
  assert_failure
  [ ! -e "$XX_UDEV_DIR" ]
}

@test "Other radio: a CAT port that is not plugged in is refused" {
  cards_digirig
  fake_digirig
  run --separate-stderr radio_set_other 1020 "usb-gone-if00-port0"
  assert_failure
  [[ "$stderr" == *"/dev/serial/by-id"* ]]
}

@test "Other radio without a Hamlib pick: unchanged dummy rig, no CAT" {
  fake_digirig
  cards_digirig
  run radio_apply other digirig
  assert_success
  [ "$(conf XX_RIG_MODEL)" = 1 ]
  [ "$(conf XX_CAT_DEV)" = none ]
  [ "$(conf XX_PTT_METHOD)" = rts ]
}

@test "radio --profile other --rig-model --cat-port sets an unlisted radio without menus" {
  fake_digirig
  cards_digirig
  run "$REPO_ROOT/bin/dispatch" radio --profile other --iface digirig --rig-model 1020 --cat-port "$DIGIRIG_ID"
  assert_success
  [ "$(conf XX_RIG_MODEL)" = 1020 ]
  [ "$(conf XX_CAT_DEV)" = /dev/radio-cat ]
  run "$REPO_ROOT/bin/dispatch" radio --profile ft-891 --iface digirig --rig-model 1020
  [ "$status" -eq 2 ]
  assert_output --partial "other"
}

@test "interactive radio: Other -> search Hamlib's list, pick the CAT port, set up" {
  fake_digirig
  cards_digirig
  local n
  n="$(radio_list_profiles | awk '$1 == "other" { print NR }')"
  run "$REPO_ROOT/bin/dispatch" radio <<< "$n
y
ic-718
1
1
1
y
n
n"
  assert_success
  [ "$(conf XX_RADIO)" = other ]
  [ "$(conf XX_RIG_MODEL)" = 3013 ]
  [ "$(conf XX_RIG_NAME)" = "Icom IC-718" ]
  [ "$(conf XX_PTT_METHOD)" = rts ]
  [ "$(conf XX_PTT_DEV)" = /dev/radio-cat ]
}

@test "interactive radio: Other without CAT keeps the old no-CAT setup" {
  fake_digirig
  cards_digirig
  local n
  n="$(radio_list_profiles | awk '$1 == "other" { print NR }')"
  run "$REPO_ROOT/bin/dispatch" radio <<< "$n
n
1
y
n
n"
  assert_success
  [ "$(conf XX_RIG_MODEL)" = 1 ]
  [ "$(conf XX_PTT_METHOD)" = rts ]
}

@test "two Digirig-like serial ports: the one on the sound card's USB hub is picked" {
  fake_serial "$DIGIRIG_ID" 10c4 ea60 a1b2c3d4e5f6 00 "pci-0000:00:14.0-usb-0:3.2:1.0"
  fake_serial "$DIGIRIG2_ID" 10c4 ea60 ffff0000eeee 00 "pci-0000:00:14.0-usb-0:2.2:1.0"
  fake_card_path 1 "pci-0000:00:14.0-usb-0:2.1:1.0"
  cards_digirig
  run radio_apply baofeng digirig < /dev/null
  assert_success
  grep -q 'ENV{ID_SERIAL_SHORT}=="ffff0000eeee"' "$XX_UDEV_DIR/60-amrron-digirig.rules"
}

@test "two Digirig-like serial ports and no hub match: asks which one" {
  fake_serial "$DIGIRIG_ID" 10c4 ea60 a1b2c3d4e5f6 00
  fake_serial "$DIGIRIG2_ID" 10c4 ea60 ffff0000eeee 00
  cards_digirig
  run radio_apply baofeng digirig <<< "2"
  assert_success
  assert_output --partial "serial port"
  grep -q 'ENV{ID_SERIAL_SHORT}=="ffff0000eeee"' "$XX_UDEV_DIR/60-amrron-digirig.rules"
}

@test "a Digirig without a serial number: the rule falls back and the user is told" {
  fake_serial "$DIGIRIG_ID" 10c4 ea60 "" 00
  cards_digirig
  run --separate-stderr radio_apply baofeng digirig
  assert_success
  [[ "$output" == *"no serial number"* ]]
  run ! grep -q 'ID_SERIAL_SHORT' "$XX_UDEV_DIR/60-amrron-digirig.rules"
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
}

@test "SignaLink: always VOX; uses the radio's USB for CAT when plugged in; switching removes the Digirig rule" {
  fake_digirig
  cards_digirig
  radio_apply baofeng digirig
  [ -f "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
  fake_ft891
  export ARECORD_STUB_LIST=$'card 1: CODEC [USB Audio CODEC], device 0: USB Audio [USB Audio]'
  run radio_apply ft-891 signalink
  assert_success
  [ ! -e "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
  [ -f "$XX_UDEV_DIR/60-amrron-radio.rules" ]
  [ "$(conf XX_IFACE)" = signalink ]
  [ "$(conf XX_PTT_METHOD)" = vox ]
  [ "$(conf XX_CAT_DEV)" = /dev/radio-cat ]
  [ "$(conf XX_RIG_MODEL)" = 1036 ]
}

@test "SignaLink without the radio's USB cable: set up anyway, no CAT, VOX" {
  export ARECORD_STUB_LIST=$'card 1: CODEC [USB Audio CODEC], device 0: USB Audio [USB Audio]'
  run radio_apply ft-891 signalink
  assert_success
  assert_output --partial "frequency"
  [ "$(conf XX_PTT_METHOD)" = vox ]
  [ "$(conf XX_CAT_DEV)" = none ]
  [ "$(conf XX_RIG_MODEL)" = 1 ]
  [ ! -e "$XX_UDEV_DIR/60-amrron-radio.rules" ]
}

@test "two matching sound cards: asks which one (plain UI reads the number)" {
  fake_ft891_digirig
  export ARECORD_STUB_LIST=$'card 1: Device [USB PnP Sound Device], device 0: USB Audio [USB Audio]\ncard 2: Device_1 [USB PnP Sound Device], device 0: USB Audio [USB Audio]'
  run radio_apply ft-891 digirig <<< "2"
  assert_success
  assert_output --partial "sound card"
  [ "$(conf XX_AUDIO_IN)" = "plughw:CARD=Device_1,DEV=0" ]
  [ "$(conf XX_AUDIO_PA_IN)" = "USB PnP Sound Device: USB Audio (hw:2,0)" ]
}

@test "cancelling the sound-card choice changes nothing" {
  fake_ft891_digirig
  export ARECORD_STUB_LIST=$'card 1: Device [USB PnP Sound Device], device 0: USB Audio [USB Audio]\ncard 2: Device_1 [USB PnP Sound Device], device 0: USB Audio [USB Audio]'
  run radio_apply ft-891 digirig <<< "q"
  assert_failure
  [ ! -e "$CONF" ]
  [ "$(journal_list | wc -l | tr -d ' ')" = 0 ]
}

@test "apply re-renders app configs from the new radio.conf (CAT through rigctld)" {
  fake_ft891_digirig
  pulse_card1
  export XX_CALL=KD7ABC XX_GRID=CN87up XX_NAME_OP="Pat Smith"
  id_save
  unset XX_CALL XX_GRID XX_NAME_OP
  state_set wsjtx 2.7.0 apt ok
  state_set direwolf 1.7 apt ok
  radio_apply ft-891 digirig
  grep -qx 'Rig=Hamlib NET rigctl' "$HOME/.config/WSJT-X.ini"
  grep -qx 'CATNetworkPort=127.0.0.1:4532' "$HOME/.config/WSJT-X.ini"
  grep -qx 'PTTMethod=PTT_method_CAT' "$HOME/.config/WSJT-X.ini"
  grep -qx "SoundInName=$CM108_SRC" "$HOME/.config/WSJT-X.ini"
  grep -qx 'ADEVICE plughw:CARD=Device,DEV=0 plughw:CARD=Device,DEV=0' "$HOME/.config/direwolf/direwolf.conf"
}

# ---- amrron radio command ----

@test "radio --profile/--iface works non-interactively; --undo restores rules and groups" {
  fake_ft891_digirig
  mkdir -p "$XX_UDEV_DIR"
  printf 'mine' > "$XX_UDEV_DIR/60-amrron-radio.rules"
  run "$REPO_ROOT/bin/dispatch" radio --profile ft-891 --iface digirig
  assert_success
  grep -q 'radio-cat' "$XX_UDEV_DIR/60-amrron-radio.rules"
  run "$REPO_ROOT/bin/dispatch" radio --undo
  assert_success
  assert_output --partial "old device names"
  assert_output --partial "$XX_PREFIX radio"
  [ "$(cat "$XX_UDEV_DIR/60-amrron-radio.rules")" = mine ]
  grep -q '^gpasswd -d tester dialout$' "$STUB_LOG"
  grep -q '^gpasswd -d tester audio$' "$STUB_LOG"
  grep -q '^gpasswd -d tester plugdev$' "$STUB_LOG"
  [ "$(journal_list radio | wc -l | tr -d ' ')" = 0 ]
}

@test "radio after --undo puts SDR++'s receiver rules back when SDR++ is installed" {
  fake_ft891_digirig
  state_set sdrpp nightly deb ok
  radio_sdr_apply
  [ -f "$XX_UDEV_DIR/60-amrron-sdr.rules" ]
  run "$REPO_ROOT/bin/dispatch" radio --undo
  assert_success
  assert_output --partial "SDR++"
  [ ! -e "$XX_UDEV_DIR/60-amrron-sdr.rules" ]
  run "$REPO_ROOT/bin/dispatch" radio --profile ft-891 --iface digirig
  assert_success
  cmp "$REPO_ROOT/config/udev/60-amrron-sdr.rules" "$XX_UDEV_DIR/60-amrron-sdr.rules"
  run "$REPO_ROOT/bin/dispatch" radio --undo
  [ ! -e "$XX_UDEV_DIR/60-amrron-sdr.rules" ]
}
@test "radio does not add SDR rules when SDR++ is not installed" {
  fake_ft891_digirig
  run "$REPO_ROOT/bin/dispatch" radio --profile ft-891 --iface digirig
  assert_success
  [ ! -e "$XX_UDEV_DIR/60-amrron-sdr.rules" ]
}

@test "radio --profile/--iface: groups not active in this session -> log out first, then test" {
  fake_ft891_digirig
  export ID_STUB_SESSION_GROUPS="tester users"
  run "$REPO_ROOT/bin/dispatch" radio --profile ft-891 --iface digirig
  assert_success
  assert_output --partial "Log out and back in (so your account gets the radio permissions), then run \`$XX_PREFIX test\`"
  refute_output --partial "Check the radio with"
}

@test "--undo removes the Digirig rule too" {
  fake_digirig
  cards_digirig
  "$REPO_ROOT/bin/dispatch" radio --profile baofeng --iface digirig
  [ -f "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
  "$REPO_ROOT/bin/dispatch" radio --undo
  [ ! -e "$XX_UDEV_DIR/60-amrron-digirig.rules" ]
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

@test "radio shows 'tested on hardware: no' for a best-guess profile" {
  export ARECORD_STUB_LIST=$'card 1: CODEC [USB Audio CODEC], device 0: USB Audio [USB Audio]'
  run "$REPO_ROOT/bin/dispatch" radio --profile ic-705 --iface signalink
  assert_success
  assert_output --partial "tested on hardware: no"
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
  assert_output --partial "quick radio check"
  [ "$(conf XX_RADIO)" = baofeng ]
  [ "$(conf XX_IFACE)" = digirig ]
  [ ! -e "$XX_MODPROBE_DIR" ]
}

@test "interactive radio: groups not active in this session yet -> no test offer, log out first" {
  fake_digirig
  cards_digirig
  export ID_STUB_SESSION_GROUPS="tester users"
  local n
  n="$(radio_list_profiles | awk '$1 == "baofeng" { print NR }')"
  run "$REPO_ROOT/bin/dispatch" radio <<< "$n
1
y
n"
  assert_success
  assert_output --partial "Log out and back in (so your account gets the radio permissions), then run \`$XX_PREFIX test\`"
  refute_output --partial "quick radio check"
  run ! grep -q '^rigctl' "$STUB_LOG"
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
  assert_output --partial "tested on hardware: no"
}

# ---- SDR ----

@test "SDR: rules for RTL-SDR, HackRF, Airspy and Airspy HF+ plus plugdev; blacklist only for RTL-SDR" {
  run radio_sdr_apply
  assert_success
  local r="$XX_UDEV_DIR/60-amrron-sdr.rules"
  grep -q '"0bda".*"2832"' "$r"
  grep -q '"0bda".*"2838"' "$r"
  grep -q '"1d50".*"6089"' "$r"
  grep -q '"1d50".*"60a1"' "$r"
  grep -q '"03eb".*"800c"' "$r"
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
    "XX_AUDIO_IN=plughw:CARD=Device,DEV=0" "XX_AUDIO_OUT=plughw:CARD=Device,DEV=0" \
    "XX_AUDIO_ALSA_IN=plughw:CARD=Device,DEV=0" "XX_AUDIO_ALSA_OUT=plughw:CARD=Device,DEV=0"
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
  grep -qxF "rigctl -m 1036 -r $BATS_TEST_TMPDIR/cat -s 9600 -C serial_handshake=None f" "$STUB_LOG"
  run ! grep -q 'T 1' "$STUB_LOG"
  grep -q '^arecord -D plughw:CARD=Device,DEV=0 -d 3' "$STUB_LOG"
}

@test "test: confirmed CAT PTT warns, keys and unkeys in one rigctl run, then unkeys again" {
  write_conf cat cat
  raw_level '\x00\x10' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "y"
  assert_success
  assert_output --partial "TRANSMIT"
  grep -qxF "rigctl -m 1036 -r $BATS_TEST_TMPDIR/cat -s 9600 -C serial_handshake=None T 1 \\pause 1 T 0" "$STUB_LOG"
  grep -qxF "rigctl -m 1036 -r $BATS_TEST_TMPDIR/cat -s 9600 -C serial_handshake=None T 0" "$STUB_LOG"
}

@test "test: RTS keying goes through rigctl -P RTS on the Digirig port, and the trap unkeys" {
  write_conf rts
  raw_level '\x00\x10' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "y"
  assert_success
  grep -qxF "rigctl -m 1 -P RTS -p $BATS_TEST_TMPDIR/digirig T 1 \\pause 1 T 0" "$STUB_LOG"
  grep -qxF "rigctl -m 1 -P RTS -p $BATS_TEST_TMPDIR/digirig T 0" "$STUB_LOG"
}

@test "test: CAT and RTS keying on the same Digirig port: the CAT read holds RTS low (-P RTS on that port)" {
  : > "$BATS_TEST_TMPDIR/cat"
  _kv_write "$CONF" XX_RADIO=ft-817 XX_IFACE=digirig XX_RIG_MODEL=1020 XX_RIG_BAUD=38400 \
    "XX_CAT_DEV=$BATS_TEST_TMPDIR/cat" XX_PTT_METHOD=rts "XX_PTT_DEV=$BATS_TEST_TMPDIR/cat" XX_RIG_HANDSHAKE=None \
    "XX_AUDIO_IN=plughw:CARD=Device,DEV=0" "XX_AUDIO_OUT=plughw:CARD=Device,DEV=0"
  cards_digirig
  raw_level '\x00\x10' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "n"
  grep -qxF "rigctl -m 1020 -r $BATS_TEST_TMPDIR/cat -s 38400 -C serial_handshake=None -P RTS -p $BATS_TEST_TMPDIR/cat f" "$STUB_LOG"
}

@test "test: a failed key run is reported and the trap still unkeys" {
  write_conf rts
  raw_level '\x00\x10' 200
  export RIGCTL_STUB_KEY_RC=1
  run "$REPO_ROOT/bin/dispatch" test <<< "y"
  assert_failure
  assert_output --partial "Keying the radio failed"
  grep -qxF "rigctl -m 1 -P RTS -p $BATS_TEST_TMPDIR/digirig T 0" "$STUB_LOG"
}

@test "test: with amrron-rigctld running, everything goes through it on 127.0.0.1:4532" {
  write_conf cat cat
  rm "$BATS_TEST_TMPDIR/cat"
  raw_level '\x00\x10' 200
  unset SYSTEMCTL_STUB_INACTIVE
  run "$REPO_ROOT/bin/dispatch" test <<< "y"
  assert_success
  grep -qxF "rigctl -m 2 -r 127.0.0.1:4532 f" "$STUB_LOG"
  grep -qxF "rigctl -m 2 -r 127.0.0.1:4532 T 1 \\pause 1 T 0" "$STUB_LOG"
  run ! grep -q -- "-r $BATS_TEST_TMPDIR/cat" "$STUB_LOG"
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

@test "test: audio level is judged too low (< -70), OK, or too hot (> -15) with the WSJT-X hint" {
  write_conf vox
  raw_level '\x00\x00' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "n"
  assert_output --partial "too low"
  raw_level '\x20\x00' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "n"
  assert_output --partial "level OK (-60 dBFS"
  raw_level '\x00\x10' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "n"
  assert_output --partial "level OK"
  assert_output --partial "30 dB"
  raw_level '\x00\x40' 200
  run "$REPO_ROOT/bin/dispatch" test <<< "n"
  assert_output --partial "too hot"
}

@test "test: a busy sound card points at stopping the running mode" {
  write_conf vox
  export ARECORD_STUB_RC=1
  run "$REPO_ROOT/bin/dispatch" test <<< "n"
  assert_failure
  assert_output --partial "$XX_PREFIX mode off"
}

@test "test: radio groups not active in this session -> log out first, the radio is not touched" {
  write_conf cat cat
  raw_level '\x00\x10' 200
  export ID_STUB_SESSION_GROUPS="tester users dialout"
  run "$REPO_ROOT/bin/dispatch" test <<< "y"
  assert_failure
  assert_output --partial "Log out and back in (so your account gets the radio permissions), then run \`$XX_PREFIX test\`"
  refute_output --partial "baud"
  run ! grep -q '^rigctl' "$STUB_LOG"
  run ! grep -q '^arecord' "$STUB_LOG"
}

@test "test: no radio.conf points at the radio command" {
  run "$REPO_ROOT/bin/dispatch" test
  assert_failure
  assert_output --partial "$XX_PREFIX radio"
}

# ---- fix round 2: latest.log, libraries loaded by dispatch ----
@test "radio: a changing run points latest.log at its log; --list does not" {
  run "$REPO_ROOT/bin/dispatch" radio --list
  assert_success
  [ ! -e "$XX_LOG_DIR/latest.log" ]
  run "$REPO_ROOT/bin/dispatch" radio --undo
  assert_success
  [ -L "$XX_LOG_DIR/latest.log" ]
  [ -f "$(readlink "$XX_LOG_DIR/latest.log")" ]
}

@test "dispatch loads template, radio, modes and harden for every command" {
  local r="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$r/bin" "$r/cmd"
  for e in "$REPO_ROOT"/*; do
    case "${e##*/}" in bin|cmd) ;; *) ln -s "$e" "$r/${e##*/}" ;; esac
  done
  cp "$REPO_ROOT/bin/dispatch" "$r/bin/"
  printf '%s\n' 'cmd_main() { declare -F template_render_all radio_apply mode_start harden_apply >/dev/null && echo loaded; }' > "$r/cmd/probe.sh"
  run env XX_REPO_DIR="$r" "$r/bin/dispatch" probe
  assert_success
  assert_output --partial loaded
}

@test "radio_conf_get: the key's value from radio.conf, as written; rc 1 when key or file is missing" {
  run -1 radio_conf_get XX_CAT_DEV
  printf 'XX_CAT_DEV=/dev/radio-cat\nXX_PTT_DEV="/dev/x"\nXX_CAT_DEV=/dev/y\n' > "$XX_CONFIG_DIR/radio.conf"
  run -0 radio_conf_get XX_CAT_DEV
  assert_output "/dev/y"
  run -0 radio_conf_get XX_PTT_DEV
  assert_output '"/dev/x"'
  run -1 radio_conf_get XX_RIG_MODEL
}
