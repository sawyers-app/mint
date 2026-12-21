#!/usr/bin/env bats
# rngr meshcore: flash MeshCore firmware (lib/meshcore.sh, cmd/meshcore.sh, dev/bump-meshcore).
# No real device is touched: esptool, st-flash and sync are stubs, serial ports are plain files
# in a temp folder, the "UF2 drive" is a temp folder, and downloads come from a fake web
# (tests/fixtures/fake-web-curl) that answers from $FAKE_WEB.
load '../helpers'
bats_require_minimum_version 1.5.0

GH=https://github.com/meshcore-dev

setup() {
  setup_sandbox
  export XX_UI=plain XX_REPO_DIR="$REPO_ROOT"
  source "$REPO_ROOT/lib/brand.sh"
  T="$BATS_TEST_TMPDIR"
  mkdir -p "$T/bin" "$T/web" "$T/dev" "$T/byid" "$T/media/tester" "$T/fw"
  ln -s "$REPO_ROOT/tests/fixtures/fake-web-curl" "$T/bin/curl"
  export PATH="$T/bin:$PATH" FAKE_WEB="$T/web" FAKE_WEB_STDIN="$T/stdin.txt"
  export XX_MC_MANIFEST="$T/firmware.tsv" XX_SERIAL_BYID_DIR="$T/byid"
  export XX_MC_RADIO_CAT="$T/dev/radio-cat" XX_MC_MEDIA_DIRS="$T/media/tester"
  export XX_MC_POLL=0.05 XX_MC_UF2_TIMEOUT=5 XX_MC_DIGIRIG="$T/dev/digirig" XX_GPSD_DEFAULT="$T/gpsd"
  export ID_STUB_GROUPS="tester dialout audio" SYSTEMCTL_STUB_INACTIVE="ModemManager.service"
  export XX_SYSFS_DIR="$T/sys" XX_MC_RETURN_WAIT=0.3 XX_MC_SETTLE=0.2 XX_MC_DEV_DIR="$T/dev"
  # Two USB serial ports: the radio's CAT cable (CP2102, also /dev/radio-cat) and a LoRa board.
  : > "$T/dev/ttyUSB0"; : > "$T/dev/ttyACM0"
  sys_tty ttyUSB0 1-1 10c4 ea60 0001
  sys_tty ttyACM0 1-2 303a 1001 F4:12:FA:00:00:01
  ln -s "$T/dev/ttyUSB0" "$T/byid/usb-Silicon_Labs_CP2102_USB_to_UART-if00-port0"
  ln -s "$T/dev/ttyACM0" "$T/byid/usb-Espressif_USB_JTAG_serial_debug_unit-if00"
  ln -s "$T/dev/ttyUSB0" "$T/dev/radio-cat"
  LORA="$T/byid/usb-Espressif_USB_JTAG_serial_debug_unit-if00"
  RADIO="$T/byid/usb-Silicon_Labs_CP2102_USB_to_UART-if00-port0"
  write_manifest
}

mc() { "$REPO_ROOT/bin/dispatch" meshcore "$@"; }

# sys_tty <tty> <usb device> <vid> <pid> [serial] [interface]: a fake sysfs entry, as Linux has it:
# /sys/class/tty/<tty>/device links into the USB device's interface folder; the USB device
# folder holds idVendor, idProduct and (when the chip has one) serial.
sys_tty() {
  local d="$T/sys/bus/usb/devices/$2" i="$2:${6:-1.0}"
  mkdir -p "$d/$i/$1" "$T/sys/class/tty/$1"
  printf '%s\n' "$3" > "$d/idVendor"
  printf '%s\n' "$4" > "$d/idProduct"
  if [ -n "${5:-}" ]; then printf '%s\n' "$5" > "$d/serial"; fi
  ln -sfn "$d/$i/$1" "$T/sys/class/tty/$1/device"
}

# web_put <url> <file>: the fake web serves <file> at <url>.
web_put() {
  local key="${1#https://}"
  key="${key//[\/?&=:]/_}"
  cp "$2" "$FAKE_WEB/$key"
}

# esp_image <file> <chip id> [classic]: a fake merged ESP32 image. The ESP image header
# (magic 0xE9, chip id at byte 12) sits at 0x0, or at 0x1000 for the classic ESP32.
esp_image() {
  local f="$1" id="$2"
  if [ "${3:-}" = classic ]; then
    head -c 4096 /dev/zero | tr '\0' '\377' > "$f"
  else
    : > "$f"
  fi
  printf '\xe9\x03\x02\x3f\x00\x00\x00\x00\xee\x00\x00\x00'"$(printf '\\x%02x' "$id")"'\x00\x00\x00' >> "$f"
  printf 'firmware for %s\n' "${f##*/}" >> "$f"
}

sha() { sha256sum "$1" | cut -d' ' -f1; }

# row <board> <role> <family> <file> <tag> [repo]: publish the file and print its manifest row.
row() {
  local repo="${6:-MeshCore}" url
  url="$GH/$repo/releases/download/$5/$4"
  [ -f "$T/fw/$4" ] || printf 'firmware %s\n' "$4" > "$T/fw/$4"
  web_put "$url" "$T/fw/$4"
  printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$1" "$2" "$3" "$4" "$url" "$(sha "$T/fw/$4")"
}

# flasher_row <board> <file>: an nRF52 eraser row served by MeshCore's own web flasher.
flasher_row() {
  local url="https://flasher.meshcore.io/firmware/$2"
  printf 'eraser %s\n' "$2" > "$T/fw/$2"
  web_put "$url" "$T/fw/$2"
  printf '%s\terase\tnrf52\t%s\t%s\t%s\n' "$1" "$2" "$url" "$(sha "$T/fw/$2")"
}

write_manifest() {
  esp_image "$T/fw/Test_S3_companion_radio_ble-v9.9.9-abc1234-merged.bin" 9
  esp_image "$T/fw/Test_S3_companion_radio_usb-v9.9.9-abc1234-merged.bin" 9
  esp_image "$T/fw/Test_S3_repeater-v9.9.9-abc1234-merged.bin" 9
  esp_image "$T/fw/Test_C3_companion_radio_usb-v9.9.9-abc1234-merged.bin" 5
  esp_image "$T/fw/Test_V2_repeater-v9.9.9-abc1234-merged.bin" 0 classic
  {
    printf '# MeshCore firmware (test)\n# version: 9.9.9\n'
    row "Test S3" companion-ble esp32 Test_S3_companion_radio_ble-v9.9.9-abc1234-merged.bin companion-v9.9.9
    row "Test S3" companion-usb esp32 Test_S3_companion_radio_usb-v9.9.9-abc1234-merged.bin companion-v9.9.9
    row "Test S3" repeater esp32 Test_S3_repeater-v9.9.9-abc1234-merged.bin repeater-v9.9.9
    row "Test S3" room-server esp32 Test_S3_room_server-v9.9.9-abc1234-merged.bin room-server-v9.9.9
    row "Test C3" companion-usb esp32 Test_C3_companion_radio_usb-v9.9.9-abc1234-merged.bin companion-v9.9.9
    row "Test V2" repeater esp32 Test_V2_repeater-v9.9.9-abc1234-merged.bin repeater-v9.9.9
    row "Test Echo" companion-ble nrf52 Test_Echo_companion_radio_ble-v9.9.9-abc1234.uf2 companion-v9.9.9
    row "Test Echo" repeater nrf52 Test_Echo_repeater-v9.9.9-abc1234.uf2 repeater-v9.9.9
    row "Test Echo" erase nrf52 FLASH_ERASE_nrf52_softdevice_v6.uf2 v1.1 nRF52-Flash-Format
    row "Test QSPI" companion-ble nrf52 Test_QSPI_companion_radio_ble-v9.9.9-abc1234.uf2 companion-v9.9.9
    flasher_row "Test QSPI" Test_QSPIFlash_Format-v1.2.uf2
    row "Test Card" companion-ble nrf52 Test_Card_companion_radio_ble-v9.9.9-abc1234.uf2 companion-v9.9.9
    row "Test Pico" companion-usb rp2040 Test_Pico_companion_radio_usb-v9.9.9-abc1234.uf2 companion-v9.9.9
    row "Test Wio E5" companion-usb stm32 Test_Wio_E5_companion_radio_usb-v9.9.9-abc1234.hex companion-v9.9.9
    row "Test Wio E5" repeater stm32 Test_Wio_E5_repeater-v9.9.9-abc1234.hex repeater-v9.9.9
  } > "$XX_MC_MANIFEST"
}

# uf2_drive <name> <board-id>: a mounted bootloader drive.
uf2_drive() {
  mkdir -p "$T/media/tester/$1"
  printf 'UF2 Bootloader 0.9.2\nModel: Test board\nBoard-ID: %s\n' "$2" > "$T/media/tester/$1/INFO_UF2.TXT"
}

# wait_log <n>: wait (at most 20 s) until the command has started waiting for a new bootloader
# drive <n> times; the user double-taps RESET only then. Bounded, so a failing run never hangs.
wait_log() {
  local i c
  for i in $(seq 400); do
    # Only the timestamped logs: latest.log is a link to the same file.
    c="$(cat "$XDG_STATE_HOME"/rngr/logs/[0-9]*.log 2>/dev/null | grep -c 'Waiting for a new bootloader drive')" || c=0
    [ "$c" -ge "$1" ] && return 0
    sleep 0.05
  done
  echo "wait_log: timed out waiting for the bootloader prompt #$1" >&2
  return 1
}

# wait_file <path>: wait (at most 20 s) for a file; fails if it never appears.
wait_file() {
  local i
  for i in $(seq 400); do [ -f "$1" ] && return 0; sleep 0.05; done
  echo "wait_file: timed out waiting for $1" >&2
  return 1
}

# uf2_later <name> <board-id>: the drive appears once the command waits for it (as when the
# user double-taps RESET). Tests that use it must `wait`.
uf2_later() { ( wait_log 1; uf2_drive "$1" "$2" ) & }

# rak_drive <name>: a RAK4631 bootloader drive (its Board-ID does not say nRF52).
rak_drive() {
  mkdir -p "$T/media/tester/$1"
  printf 'UF2 Bootloader 0.4.3 lib/nrfx (v2.0.0) lib/tinyusb (0.10.1-41-gdf0cda2d) lib/uf2 (remotes/origin/configupdate-9-gadbb8c7)\nModel: WisBlock RAK4631 Board\nBoard-ID: WisBlock-RAK4631-Board\nSoftDevice: S140 version 6.1.1\nDate: Dec  1 2021\n' > "$T/media/tester/$1/INFO_UF2.TXT"
}

logline() { grep -nF -m1 -- "$1" "$STUB_LOG" | cut -d: -f1 || true; }
runlog() { cat "$XDG_STATE_HOME"/rngr/logs/[0-9]*.log; }
cache() { printf '%s/rngr/meshcore/%s\n' "$XDG_STATE_HOME" "$1"; }

# --- manifest ---------------------------------------------------------------------------

@test "manifest: rows are read, the room server row is left out" {
  run mc list
  [ "$status" -eq 0 ]
  assert_output --partial "Test S3"
  assert_output --partial "companion-ble"
  assert_output --partial "Test Wio E5"
  refute_output --partial "room"
  refute_output --partial "erase  "
}

@test "manifest: a row that is not a GitHub release download is refused" {
  printf 'Bad\tcompanion-usb\tesp32\tBad-merged.bin\thttps://example.org/Bad-merged.bin\t%064d\n' 0 >> "$XX_MC_MANIFEST"
  run mc list
  [ "$status" -ne 0 ]
  assert_output --partial "firmware list"
}

@test "manifest: the shipped list parses, has every family and no room server" {
  unset XX_MC_MANIFEST
  run mc list
  [ "$status" -eq 0 ]
  refute_output --partial "room"
  run grep -c . "$REPO_ROOT/config/meshcore/firmware.tsv"
  [ "$output" -gt 300 ]
  for f in esp32 nrf52 rp2040 stm32; do
    grep -qP "\t$f\t" "$REPO_ROOT/config/meshcore/firmware.tsv"
  done
  run -1 grep -i 'room' "$REPO_ROOT/config/meshcore/firmware.tsv"
}

# --- board and role ---------------------------------------------------------------------

@test "roles: only the roles the board has are offered; erase is never a role" {
  source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/meshcore.sh"
  run mc_roles "Test C3"
  [ "$output" = companion-usb ]
  run mc_roles "Test Echo"
  [ "${lines[*]}" = "companion-ble repeater" ]
}

@test "roles: asking for a role the board does not have says which it has" {
  run mc flash --board "Test C3" --role repeater
  [ "$status" -eq 2 ]
  assert_output --partial "companion-usb"
  run -1 grep -q '^esptool' "$STUB_LOG"
}

@test "board names match without case or underscores; an unknown board is refused" {
  export ESPTOOL_STUB_CHIP=ESP32-C3
  run mc flash --board test_c3 --role companion-usb --port "$LORA"
  [ "$status" -eq 0 ]
  run mc flash --board "No Such Board" --role repeater
  [ "$status" -eq 2 ]
  assert_output --partial "meshcore list"
}

@test "an unknown role name is refused" {
  run mc flash --board "Test S3" --role room-server
  [ "$status" -eq 2 ]
  assert_output --partial "companion-ble"
}

# --- the right file per family ----------------------------------------------------------

@test "ESP32: the merged image is written at 0x0 with the board's chip, after a read-only chip check" {
  run mc flash --board "Test S3" --role companion-ble --port "$LORA"
  [ "$status" -eq 0 ]
  a="$(logline 'chip_id')"
  b="$(logline 'write_flash 0x0')"
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
  grep -q -- "--port $LORA" "$STUB_LOG"
  grep -q -- "--chip esp32s3 .*write_flash 0x0 .*Test_S3_companion_radio_ble-v9.9.9-abc1234-merged.bin" "$STUB_LOG"
  run -1 grep -q 'erase_flash' "$STUB_LOG"
  run -1 grep -q '^sudo' "$STUB_LOG"
}

@test "ESP32 classic: the chip is read from the image header at 0x1000" {
  export ESPTOOL_STUB_CHIP=ESP32
  run mc flash --board "Test V2" --role repeater --port "$LORA"
  [ "$status" -eq 0 ]
  grep -q -- "--chip esp32 .*write_flash 0x0" "$STUB_LOG"
}

@test "nRF52: the .uf2 is copied to the bootloader drive, then synced" {
  uf2_later TECHOBOOT "nRF52840-TEcho-v1"
  run mc flash --board "Test Echo" --role repeater
  wait
  [ "$status" -eq 0 ]
  [ -f "$T/media/tester/TECHOBOOT/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
  grep -q '^sync' "$STUB_LOG"
  assert_output --partial "double-tap"
}

@test "RP2040: the .uf2 goes to the RPI-RP2 drive" {
  uf2_later RPI-RP2 "RPI-RP2"
  run mc flash --board "Test Pico" --role companion-usb
  wait
  [ "$status" -eq 0 ]
  [ -f "$T/media/tester/RPI-RP2/Test_Pico_companion_radio_usb-v9.9.9-abc1234.uf2" ]
  assert_output --partial "BOOTSEL"
}

@test "STM32: st-flash writes the .hex (Intel HEX) through an ST-Link, without sudo" {
  run mc flash --board "Test Wio E5" --role repeater
  [ "$status" -eq 0 ]
  assert_output --partial "ST-Link"
  grep -q -- "^st-flash .*--format ihex write .*Test_Wio_E5_repeater-v9.9.9-abc1234.hex" "$STUB_LOG"
  run -1 grep -q '^sudo' "$STUB_LOG"
}

# --- checksums --------------------------------------------------------------------------

@test "checksum: a download that does not match the pin is refused and deleted" {
  printf 'tampered\n' > "$T/evil.bin"
  web_put "$GH/MeshCore/releases/download/companion-v9.9.9/Test_S3_companion_radio_ble-v9.9.9-abc1234-merged.bin" "$T/evil.bin"
  run mc flash --board "Test S3" --role companion-ble --port "$LORA"
  [ "$status" -ne 0 ]
  run -1 grep -q 'write_flash' "$STUB_LOG"
  [ -z "$(find "$XDG_STATE_HOME/rngr/meshcore" "$XDG_CACHE_HOME/rngr/downloads" -type f -name 'Test_S3*' 2>/dev/null)" ]
}

@test "checksum: a saved copy that was changed is deleted and never written" {
  run mc download --board "Test S3" --role companion-ble
  [ "$status" -eq 0 ]
  f="$(cache 9.9.9)/Test_S3_companion_radio_ble-v9.9.9-abc1234-merged.bin"
  [ -f "$f" ]
  printf 'x' >> "$f"
  rm -f "$FAKE_WEB"/*   # offline: it cannot be fetched again
  run mc flash --board "Test S3" --role companion-ble --port "$LORA"
  [ "$status" -ne 0 ]
  [ ! -f "$f" ]
  run -1 grep -q 'write_flash' "$STUB_LOG"
}

# --- ports ------------------------------------------------------------------------------

@test "ports: the radio's CAT port is never offered, even by its by-id name" {
  source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/meshcore.sh"
  run mc_serial_ports
  [ "$output" = "$LORA" ]
  run mc flash --board "Test S3" --role companion-ble --port "$RADIO"
  [ "$status" -ne 0 ]
  assert_output --partial "radio"
  run mc flash --board "Test S3" --role companion-ble --port "$T/dev/radio-cat"
  [ "$status" -ne 0 ]
  run -1 grep -q '^esptool' "$STUB_LOG"
}

@test "ports: with one free board port and no --port, that port is used" {
  run mc flash --board "Test S3" --role companion-usb
  [ "$status" -eq 0 ]
  grep -q -- "--port $LORA" "$STUB_LOG"
}

@test "ports: a port another program has open (e.g. rigctld) is not offered" {
  source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/meshcore.sh"
  export FUSER_STUB_PID=4242 FUSER_STUB_ONLY="$T/dev/ttyACM0"
  run mc_serial_ports
  [ -z "$output" ]
}

@test "ports: not in the dialout group -> refused with the fix" {
  export ID_STUB_GROUPS="tester users"
  run mc flash --board "Test S3" --role companion-ble --port "$LORA"
  [ "$status" -ne 0 ]
  assert_output --partial "dialout"
  assert_output --partial "rngr radio"
  run -1 grep -q '^esptool' "$STUB_LOG"
}

@test "ports: ModemManager running gives a warning" {
  export SYSTEMCTL_STUB_INACTIVE=""
  run mc flash --board "Test S3" --role companion-ble --port "$LORA"
  [ "$status" -eq 0 ]
  assert_output --partial "ModemManager"
}

# --- chip check -------------------------------------------------------------------------

@test "ESP32: a chip that does not match the firmware is refused before writing" {
  export ESPTOOL_STUB_CHIP=ESP32-S3
  run mc flash --board "Test C3" --role companion-usb --port "$LORA"
  [ "$status" -ne 0 ]
  assert_output --partial "ESP32-C3"
  grep -q 'chip_id' "$STUB_LOG"
  run -1 grep -q 'write_flash' "$STUB_LOG"
}

# --- UF2 drive --------------------------------------------------------------------------

@test "UF2: no drive shows up in time -> a clear failure, nothing copied" {
  export XX_MC_UF2_TIMEOUT=1
  run mc flash --board "Test Echo" --role repeater
  [ "$status" -ne 0 ]
  assert_output --partial "Fix:"
  run -1 grep -q '^sync' "$STUB_LOG"
}

@test "UF2: a drive that is not an nRF52 bootloader is refused" {
  uf2_later RPI-RP2 "RPI-RP2"
  run mc flash --board "Test Echo" --role repeater
  wait
  [ "$status" -ne 0 ]
  [ ! -f "$T/media/tester/RPI-RP2/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
}

@test "UF2: a drive that appears while waiting is used" {
  export XX_MC_POLL=0.2
  uf2_later LATE "nRF52840-Test"
  run mc flash --board "Test Echo" --role repeater
  wait
  [ "$status" -eq 0 ]
  [ -f "$T/media/tester/LATE/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
}

@test "UF2: --drive names the bootloader drive" {
  mkdir -p "$T/elsewhere/BOOT"
  printf 'Board-ID: nRF52840-x\n' > "$T/elsewhere/BOOT/INFO_UF2.TXT"
  run mc flash --board "Test Echo" --role repeater --drive "$T/elsewhere/BOOT"
  [ "$status" -eq 0 ]
  [ -f "$T/elsewhere/BOOT/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
}

# --- erase ------------------------------------------------------------------------------

@test "erase: ESP32 erase_flash runs before write_flash" {
  run mc flash --board "Test S3" --role repeater --port "$LORA" --erase
  [ "$status" -eq 0 ]
  a="$(logline 'erase_flash')"; b="$(logline 'write_flash')"
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
}

@test "erase: nRF52 copies MeshCore's eraser first, then the firmware" {
  export XX_MC_UF2_TIMEOUT=10
  D="$T/media/tester/TECHOBOOT"
  # The drive appears once the command waits; the board restarts after the eraser arrives:
  # its drive goes away, then comes back.
  ( wait_log 1; uf2_drive TECHOBOOT "nRF52840-TEcho-v1"
    wait_file "$D/FLASH_ERASE_nrf52_softdevice_v6.uf2"
    rm -f "$D/INFO_UF2.TXT"; wait_log 2; uf2_drive TECHOBOOT "nRF52840-TEcho-v1" ) &
  run mc flash --board "Test Echo" --role companion-ble --erase < /dev/null
  wait
  [ "$status" -eq 0 ]
  [ -f "$T/media/tester/TECHOBOOT/FLASH_ERASE_nrf52_softdevice_v6.uf2" ]
  [ -f "$T/media/tester/TECHOBOOT/Test_Echo_companion_radio_ble-v9.9.9-abc1234.uf2" ]
  a="$(runlog | grep -n 'FLASH_ERASE_nrf52_softdevice_v6.uf2' | grep -m1 'CMD' | cut -d: -f1)"
  b="$(runlog | grep -n 'Test_Echo_companion_radio_ble' | grep -m1 'CMD' | cut -d: -f1)"
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
}

@test "erase: an nRF52 board with no published eraser says so and writes nothing" {
  run mc flash --board "Test Card" --role companion-ble --erase
  [ "$status" -ne 0 ]
  assert_output --partial "flasher.meshcore.io"
  [ -z "$(find "$T/media" -name '*.uf2')" ]
}

@test "erase: STM32 st-flash erase runs before the write" {
  run mc flash --board "Test Wio E5" --role repeater --erase
  [ "$status" -eq 0 ]
  a="$(logline 'st-flash erase')"; b="$(logline 'write')"
  [ -n "$a" ]
  b="$(grep -n 'st-flash .*write' "$STUB_LOG" | head -n1 | cut -d: -f1)"
  [ "$a" -lt "$b" ]
}

# --- interactive and non-interactive ----------------------------------------------------

@test "non-interactive: --board/--role/--port flash with no questions (stdin closed)" {
  run mc flash --board "Test S3" --role companion-usb --port "$LORA" < /dev/null
  [ "$status" -eq 0 ]
  refute_output --partial "[y/N]"
  refute_output --partial "[Y/n]"
}

@test "non-interactive: several free ports and no --port -> asks for --port" {
  : > "$T/dev/ttyACM1"
  ln -s "$T/dev/ttyACM1" "$T/byid/usb-Heltec_other-if00"
  run mc flash --board "Test S3" --role companion-usb < /dev/null
  [ "$status" -ne 0 ]
  assert_output --partial "--port"
  run -1 grep -q 'write_flash' "$STUB_LOG"
}

@test "interactive: search a board, pick role and confirm; erase defaults to No" {
  export ESPTOOL_STUB_CHIP=ESP32-C3
  run mc flash < <(printf 'C3\n\ny\n')
  [ "$status" -eq 0 ]
  assert_output --partial "[y/N]"
  grep -q -- "--chip esp32c3 .*write_flash 0x0 .*Test_C3_companion_radio_usb" "$STUB_LOG"
  run -1 grep -q 'erase_flash' "$STUB_LOG"
}

@test "interactive: saying no at the last question changes nothing" {
  export ESPTOOL_STUB_CHIP=ESP32-C3
  run mc flash < <(printf 'C3\n\nn\n')
  [ "$status" -eq 0 ]
  run -1 grep -q 'write_flash' "$STUB_LOG"
}

# --- download ---------------------------------------------------------------------------

@test "download --all: everything is saved, then flashing works offline" {
  run mc download --all
  [ "$status" -eq 0 ]
  [ -f "$(cache 9.9.9)/Test_Wio_E5_repeater-v9.9.9-abc1234.hex" ]
  [ -f "$(cache nRF52-Flash-Format-v1.1)/FLASH_ERASE_nrf52_softdevice_v6.uf2" ]
  [ -z "$(find "$XDG_STATE_HOME/rngr/meshcore" -name '*room*')" ]
  rm -f "$FAKE_WEB"/*
  run mc flash --board "Test S3" --role repeater --port "$LORA"
  [ "$status" -eq 0 ]
  grep -q 'write_flash 0x0 .*Test_S3_repeater' "$STUB_LOG"
}

@test "download: one board and role only" {
  run mc download --board "Test Pico" --role companion-usb
  [ "$status" -eq 0 ]
  [ -f "$(cache 9.9.9)/Test_Pico_companion_radio_usb-v9.9.9-abc1234.uf2" ]
  [ ! -f "$(cache 9.9.9)/Test_S3_repeater-v9.9.9-abc1234-merged.bin" ]
}

@test "help: beginner text with the bootloader tips" {
  run mc --help
  [ "$status" -eq 0 ]
  assert_output --partial "Companion"
  assert_output --partial "Repeater"
  assert_output --partial "double-tap"
  assert_output --partial "BOOTSEL"
  assert_output --partial "--erase"
}

# --- doctor row -------------------------------------------------------------------------

@test "doctor row: saved firmware matches the list, or says how to refresh" {
  source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/meshcore.sh"
  xx_paths_init
  run mc_doctor_row
  assert_output --partial "download --all"
  mkdir -p "$(cache 9.9.9)"
  run mc_doctor_row
  [[ "$output" == ok* ]]
  mkdir -p "$(cache 9.9.8)"
  run mc_doctor_row
  assert_output --partial "9.9.8"
}

# --- dev/bump-meshcore ------------------------------------------------------------------

# asset <name>: one GitHub release asset as JSON, with a digest made from the name.
asset() {
  local d
  d="$(printf '%s' "$1" | sha256sum | cut -d' ' -f1)"
  printf '{"name":"%s","browser_download_url":"%s/%s/releases/download/%s/%s","digest":"sha256:%s"}' \
    "$1" "$GH" "${3:-MeshCore}" "$2" "$1" "$d"
}

api_put() { printf '%s' "$2" > "$FAKE_WEB/api.github.com_$1"; }

# uf2_file <file> [family bytes]: one 512-byte UF2 block (magic "UF2\n"); the family ID defaults
# to the nRF52840's 0xADA52840 (little-endian \x40\x28\xa5\xad).
uf2_file() {
  { printf 'UF2\n\x57\x51\x5d\x9e\x00\x20\x00\x00\x00\x00\x00\x00\x00\x01\x00\x00'
    printf '\x00\x00\x00\x00\x01\x00\x00\x00'"${2:-\x40\x28\xa5\xad}"
    head -c 476 /dev/zero
    printf '\x30\x6f\xb1\x0a'; } > "$1"
}

bump_fixture() {
  local c=companion-v9.9.10 r=repeater-v9.9.10 cfg
  api_put "repos_meshcore-dev_MeshCore_releases_tags_$c" "{\"tag_name\":\"$c\",\"assets\":[
    $(asset Test_S3_companion_radio_ble-v9.9.10-def5678-merged.bin $c),
    $(asset Test_S3_companion_radio_ble-v9.9.10-def5678.bin $c),
    $(asset Test_Echo_companion_radio_ble-v9.9.10-def5678.uf2 $c),
    $(asset Test_QSPI_companion_radio_ble-v9.9.10-def5678.uf2 $c),
    $(asset Test_Echo_companion_radio_ble-v9.9.10-def5678.zip $c),
    $(asset Test_Pico_companion_radio_usb-v9.9.10-def5678.uf2 $c),
    $(asset Test_Pico_companion_radio_usb-v9.9.10-def5678.bin $c),
    $(asset Test_Wio_E5_companion_radio_usb-v9.9.10-def5678.hex $c),
    $(asset Test_Wio_E5_companion_radio_usb-v9.9.10-def5678.bin $c),
    $(asset Test_S3_room_server-v9.9.10-def5678-merged.bin $c)]}"
  api_put "repos_meshcore-dev_MeshCore_releases_tags_$r" "{\"tag_name\":\"$r\",\"assets\":[
    $(asset Test_S3_Repeater-v9.9.10-def5678-merged.bin $r),
    $(asset Test_Echo_repeater-v9.9.10-def5678.uf2 $r),
    $(asset Test_Echo_repeater-v9.9.10-def5678.zip $r)]}"
  api_put "repos_meshcore-dev_nRF52-Flash-Format_releases_latest" "{\"tag_name\":\"v1.1\",\"assets\":[
    $(asset FLASH_ERASE_nrf52_softdevice_v6.uf2 v1.1 nRF52-Flash-Format),
    $(asset FLASH_ERASE_nrf52_softdevice_v6.zip v1.1 nRF52-Flash-Format)]}"
  uf2_file "$T/qspi.uf2"
  web_put https://flasher.meshcore.io/firmware/Test_QSPIFlash_Format-v1.2.uf2 "$T/qspi.uf2"
  cfg='{"staticPath":"/firmware","device":[{"name":"Test QSPI","type":"nrf52","erase":"Test_QSPIFlash_Format-v1.2.zip",
    "firmware":[{"role":"companionBle","github":{"files":{"download":"Test_QSPI_companion_radio_ble.*?\\.uf2"}}}]},
    {"name":"Test Echo","type":"nrf52","erase":"FLASH_ERASE_nrf52_softdevice_v6.zip",
    "firmware":[{"role":"companionBle","github":{"files":{"flash":"Test_Echo_companion_radio_ble.*?\\.zip","download":"Test_Echo_companion_radio_ble.*?\\.uf2"}}},
                {"role":"repeater","github":{"files":{"flash":"Test_Echo_[rR]epeater.*?\\.zip","download":"Test_Echo_[rR]epeater.*?\\.uf2"}}}]}]}'
  api_put "repos_meshcore-dev_flasher.meshcore.io_contents_config.json" \
    "{\"encoding\":\"base64\",\"content\":\"$(printf '%s' "$cfg" | base64 -w0)\"}"
}

@test "bump-meshcore: builds the list from the releases, skips room servers, prints the diff" {
  bump_fixture
  cp "$XX_MC_MANIFEST" "$T/before.tsv"
  run "$REPO_ROOT/dev/bump-meshcore" 9.9.10
  [ "$status" -eq 0 ]
  assert_output --partial "+Test S3	companion-ble	esp32	Test_S3_companion_radio_ble-v9.9.10-def5678-merged.bin"
  assert_output --partial "-Test S3	companion-ble	esp32	Test_S3_companion_radio_ble-v9.9.9-abc1234-merged.bin"
  m="$XX_MC_MANIFEST"
  grep -q '^# version: 9.9.10$' "$m"
  grep -qP "^Test S3\trepeater\tesp32\tTest_S3_Repeater-v9.9.10-def5678-merged.bin\t$GH/MeshCore/releases/download/repeater-v9.9.10/Test_S3_Repeater-v9.9.10-def5678-merged.bin\t$(printf '%s' Test_S3_Repeater-v9.9.10-def5678-merged.bin | sha256sum | cut -d' ' -f1)$" "$m"
  grep -qP "^Test Echo\tcompanion-ble\tnrf52\tTest_Echo_companion_radio_ble-v9.9.10-def5678.uf2\t" "$m"
  grep -qP "^Test Echo\terase\tnrf52\tFLASH_ERASE_nrf52_softdevice_v6.uf2\t$GH/nRF52-Flash-Format/releases/download/v1.1/" "$m"
  grep -qP "^Test Pico\tcompanion-usb\trp2040\t.*\.uf2\t" "$m"
  grep -qP "^Test QSPI\terase\tnrf52\tTest_QSPIFlash_Format-v1.2.uf2\thttps://flasher.meshcore.io/firmware/Test_QSPIFlash_Format-v1.2.uf2\t$(sha "$T/qspi.uf2")$" "$m"
  grep -qP "^Test Wio E5\tcompanion-usb\tstm32\t.*\.hex\t" "$m"
  run -1 grep -i room "$m"
  run -1 grep -P '\.zip\t' "$m"
  run grep -c . "$m"
  [ "$output" -eq 12 ]   # 3 comment lines + 9 rows
  # The result is a valid list for the command.
  run mc list
  [ "$status" -eq 0 ]
  assert_output --partial "Test Wio E5"
  run diff -u "$T/before.tsv" "$m"
  [ "$status" -eq 1 ]
}

@test "bump-meshcore: an asset without a digest stops the bump, list unchanged" {
  bump_fixture
  api_put "repos_meshcore-dev_MeshCore_releases_tags_repeater-v9.9.10" \
    "{\"tag_name\":\"repeater-v9.9.10\",\"assets\":[{\"name\":\"Test_S3_repeater-v9.9.10-def5678-merged.bin\",\"browser_download_url\":\"$GH/MeshCore/releases/download/repeater-v9.9.10/Test_S3_repeater-v9.9.10-def5678-merged.bin\"}]}"
  cp "$XX_MC_MANIFEST" "$T/before.tsv"
  run "$REPO_ROOT/dev/bump-meshcore" 9.9.10
  [ "$status" -ne 0 ]
  assert_output --partial "digest"
  cmp "$T/before.tsv" "$XX_MC_MANIFEST"
}

# --- catalog row ------------------------------------------------------------------------

@test "catalog: meshcore-tools is an apt row (esptool, stlink-tools) with a doctor row" {
  run bash -c '
    source lib/brand.sh; source lib/core.sh; source lib/catalog.sh
    xx_paths_init; cat_load
    printf "%s|%s|%s|%s\n" "$(cat_get meshcore-tools method)" "$(cat_get meshcore-tools pkg)" "$(cat_get meshcore-tools cat)" "$(cat_get meshcore-tools platform)"
    cat_has_fn meshcore-tools doctor && meshcore-tools::doctor'
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "apt|esptool stlink-tools|mesh|mesh" ]
  [[ "${lines[1]}" == info*"meshcore download --all"* ]]
}

@test "download: a role the board does not have is refused with the roles it has" {
  run mc download --board "Test C3" --role repeater
  [ "$status" -eq 2 ]
  assert_output --partial "companion-usb"
}

@test "a damaged list stops an interactive flash with an error (not a quiet skip)" {
  printf 'Bad\tcompanion-usb\tesp32\tBad-merged.bin\thttps://example.org/Bad-merged.bin\t%064d\n' 0 >> "$XX_MC_MANIFEST"
  run mc flash < <(printf 'C3\n\ny\n')
  [ "$status" -eq 1 ]
  assert_output --partial "damaged"
}

# --- review fixes (C-1, I-1..I-3, M-1..M-12) --------------------------------------------

@test "C-1 nRF52: a RAK4631 bootloader (Board-ID WisBlock-RAK4631-Board) is accepted" {
  ( wait_log 1; rak_drive RAK4631 ) &
  run mc flash --board "Test Echo" --role repeater
  wait
  [ "$status" -eq 0 ]
  [ -f "$T/media/tester/RAK4631/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
}

@test "C-1 nRF52: a WisMesh Tag bootloader (Board-ID WisMesh-Tag) is accepted" {
  uf2_later WISMESH "WisMesh-Tag"
  run mc flash --board "Test Echo" --role repeater
  wait
  [ "$status" -eq 0 ]
  [ -f "$T/media/tester/WISMESH/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
}

@test "C-1 nRF52: a bootloader that says another family (ESP32-S3) is refused" {
  uf2_later S3BOOT "ESP32-S3-DevKitC-1"
  run mc flash --board "Test Echo" --role repeater
  wait
  [ "$status" -ne 0 ]
  [ -z "$(find "$T/media" -name '*.uf2')" ]
}

@test "I-1 UF2: a drive that was already mounted is not used without --drive (non-interactive)" {
  uf2_drive OLDBOOT "nRF52840-Other"
  export XX_MC_UF2_TIMEOUT=1
  run mc flash --board "Test Echo" --role repeater
  [ "$status" -ne 0 ]
  assert_output --partial "--drive"
  [ ! -f "$T/media/tester/OLDBOOT/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
}

@test "I-1 UF2: an already-mounted drive is used only after a yes (interactive)" {
  uf2_drive OLDBOOT "nRF52840-Other"
  # search "Echo", role 2 (repeater), erase: No, confirm: yes, use the drive already there: yes
  run mc flash < <(printf 'Echo\n2\n\ny\ny\n')
  [ "$status" -eq 0 ]
  assert_output --partial "already"
  [ -f "$T/media/tester/OLDBOOT/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
}

@test "I-1 UF2: a new drive is used even when another one was already mounted" {
  uf2_drive OLDBOOT "nRF52840-Other"
  uf2_later NEWBOOT "nRF52840-New"
  run mc flash --board "Test Echo" --role repeater
  wait
  [ "$status" -eq 0 ]
  [ -f "$T/media/tester/NEWBOOT/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
  [ ! -f "$T/media/tester/OLDBOOT/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
}

@test "I-2 ports: both ports of a CP2105 dual-UART radio (and their ttys) are kept out" {
  source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/meshcore.sh"
  rm -f "$T/byid"/usb-Silicon_Labs_CP2102*
  : > "$T/dev/ttyUSB1"
  ln -s "$T/dev/ttyUSB0" "$T/byid/usb-Silicon_Labs_CP2105_Dual_USB_to_UART_Bridge_Controller_00A1B2C3-if00-port0"
  ln -s "$T/dev/ttyUSB1" "$T/byid/usb-Silicon_Labs_CP2105_Dual_USB_to_UART_Bridge_Controller_00A1B2C3-if01-port0"
  run mc_serial_ports
  [ "$output" = "$LORA" ]
  run mc flash --board "Test S3" --role companion-ble --port "$T/byid/usb-Silicon_Labs_CP2105_Dual_USB_to_UART_Bridge_Controller_00A1B2C3-if01-port0"
  [ "$status" -ne 0 ]
  assert_output --partial "radio"
  run mc flash --board "Test S3" --role companion-ble --port "$T/dev/ttyUSB1"
  [ "$status" -ne 0 ]
  assert_output --partial "radio"
  run -1 grep -q '^esptool' "$STUB_LOG"
}

@test "I-2 ports: /dev/digirig is kept out even when radio.conf does not name it" {
  source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/meshcore.sh"
  rm -f "$T/dev/radio-cat"
  : > "$T/dev/ttyUSB2"
  ln -s "$T/dev/ttyUSB2" "$T/byid/usb-Silicon_Labs_CP2102N_Digirig-if00-port0"
  ln -s "$T/dev/ttyUSB2" "$T/dev/digirig"
  run mc_serial_ports
  refute_output --partial "Digirig"
}

@test "M-11 ports: radio.conf's CAT and PTT devices are kept out; the radio's real tty is refused" {
  source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/identity.sh"; source "$REPO_ROOT/lib/radio.sh"
  source "$REPO_ROOT/lib/meshcore.sh"
  xx_paths_init
  rm -f "$T/dev/radio-cat"
  : > "$T/dev/ttyUSB3"
  ln -s "$T/dev/ttyUSB3" "$T/byid/usb-FTDI_FT232R_PTT-if00-port0"
  printf 'XX_CAT_DEV="%s"\nXX_PTT_DEV=%s\n' "$T/dev/ttyUSB0" "$T/dev/ttyUSB3" > "$XX_CONFIG_DIR/radio.conf"
  run mc_serial_ports
  [ "$output" = "$LORA" ]
  run mc flash --board "Test S3" --role companion-ble --port "$T/dev/ttyUSB0"
  [ "$status" -ne 0 ]
  assert_output --partial "radio"
  run -1 grep -q '^esptool' "$STUB_LOG"
}

@test "M-1 ports: the GPS that gpsd uses (/etc/default/gpsd DEVICES) is kept out" {
  source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/meshcore.sh"
  : > "$T/dev/ttyACM5"
  ln -s "$T/dev/ttyACM5" "$T/byid/usb-u-blox_AG_GNSS_receiver-if00"
  printf 'START_DAEMON="true"\nDEVICES="%s"\n' "$T/byid/usb-u-blox_AG_GNSS_receiver-if00" > "$T/gpsd"
  run mc_serial_ports
  [ "$output" = "$LORA" ]
}

@test "I-3 erase: an eraser from flasher.meshcore.io is pinned, saved under meshcore/flasher and used" {
  export XX_MC_UF2_TIMEOUT=10
  D="$T/media/tester/QSPIBOOT"
  ( wait_log 1; uf2_drive QSPIBOOT "nRF52840-QSPI"
    wait_file "$D/Test_QSPIFlash_Format-v1.2.uf2"
    rm -f "$D/INFO_UF2.TXT"; wait_log 2; uf2_drive QSPIBOOT "nRF52840-QSPI" ) &
  run mc flash --board "Test QSPI" --role companion-ble --erase
  wait
  [ "$status" -eq 0 ]
  [ -f "$D/Test_QSPIFlash_Format-v1.2.uf2" ]
  [ -f "$D/Test_QSPI_companion_radio_ble-v9.9.9-abc1234.uf2" ]
  [ -f "$(cache flasher)/Test_QSPIFlash_Format-v1.2.uf2" ]
}

@test "I-3 manifest: flasher.meshcore.io is allowed only for eraser rows, only under /firmware/" {
  cp "$XX_MC_MANIFEST" "$T/good.tsv"
  printf 'Bad\tcompanion-usb\tnrf52\tBad.uf2\thttps://flasher.meshcore.io/firmware/Bad.uf2\t%064d\n' 0 >> "$XX_MC_MANIFEST"
  run mc list
  [ "$status" -ne 0 ]
  cp "$T/good.tsv" "$XX_MC_MANIFEST"
  printf 'Bad\terase\tnrf52\tBad.uf2\thttps://flasher.meshcore.io/other/Bad.uf2\t%064d\n' 0 >> "$XX_MC_MANIFEST"
  run mc list
  [ "$status" -ne 0 ]
}

@test "M-2 manifest: a release tag of .. is refused" {
  printf 'Bad\tcompanion-usb\tesp32\tBad-merged.bin\t%s/MeshCore/releases/download/../Bad-merged.bin\t%064d\n' "$GH" 0 >> "$XX_MC_MANIFEST"
  run mc list
  [ "$status" -ne 0 ]
  assert_output --partial "damaged"
}

@test "M-3 erase: a firmware file that fails its check is caught before the board is wiped" {
  source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/ui.sh"
  source "$REPO_ROOT/lib/download.sh"; source "$REPO_ROOT/lib/meshcore.sh"
  xx_paths_init; log_init
  cp "$T/fw/Test_S3_repeater-v9.9.9-abc1234-merged.bin" "$T/s3.bin"
  run mc_flash_esp32 "$LORA" "$T/s3.bin" "$(printf '%064d' 0)" 1
  [ "$status" -ne 0 ]
  run -1 grep -q 'erase_flash' "$STUB_LOG"
  cp "$T/fw/Test_Wio_E5_repeater-v9.9.9-abc1234.hex" "$T/e5.hex"
  run mc_flash_stm32 "$T/e5.hex" "$(printf '%064d' 0)" 1
  [ "$status" -ne 0 ]
  run -1 grep -q 'st-flash' "$STUB_LOG"
}

@test "M-4 download: a full disk says so (not 'connect to the internet')" {
  source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/download.sh"
  source "$REPO_ROOT/lib/meshcore.sh"
  xx_paths_init
  dl_fetch() { return 13; }
  run mc_fetch x.bin "$GH/MeshCore/releases/download/companion-v9.9.9/x.bin" "$(printf '%064d' 0)"
  [ "$status" -ne 0 ]
  assert_output --partial "disk"
  refute_output --partial "internet"
  dl_fetch() { return 3; }
  run mc_fetch x.bin "$GH/MeshCore/releases/download/companion-v9.9.9/x.bin" "$(printf '%064d' 0)"
  refute_output --partial "internet"
}

@test "M-6/M-7 help: the PIN caveat, and a real folder path (no literal \$HOME)" {
  run mc --help
  assert_output --partial "or the one on its screen"
  refute_output --partial '$HOME'
  assert_output --partial "$XDG_STATE_HOME/rngr/meshcore/"
}

@test "M-9 download --all: the count is of distinct files (shared erasers counted once)" {
  row "Test Card" erase nrf52 FLASH_ERASE_nrf52_softdevice_v6.uf2 v1.1 nRF52-Flash-Format >> "$XX_MC_MANIFEST"
  run mc download --all
  [ "$status" -eq 0 ]
  n="$(find "$XDG_STATE_HOME/rngr/meshcore" -type f | wc -l)"
  assert_output --partial "Saved $n file(s)"
}

@test "M-10 remove: removing the tools says where the saved firmware is" {
  mkdir -p "$(cache 9.9.9)"
  run bash -c '
    source lib/brand.sh; source lib/core.sh; source lib/ui.sh; source lib/catalog.sh
    xx_paths_init; cat_load
    m_apt_remove() { echo "apt remove $1"; }
    meshcore-tools::remove'
  [ "$status" -eq 0 ]
  assert_output --partial "apt remove meshcore-tools"
  assert_output --partial "rngr/meshcore"
}

@test "M-12 ESP32: when the port's name changes after the erase, the new one is used" {
  NEW="$T/byid/usb-Espressif_Systems_Heltec_App-if00"
  export ESPTOOL_STUB_MOVE="$LORA $NEW"
  run mc flash --board "Test S3" --role repeater --port "$LORA" --erase
  [ "$status" -eq 0 ]
  grep -q -- "--port $NEW write_flash 0x0" "$STUB_LOG"
}

@test "M-5 dialout: joined but not yet logged in again -> the radio code's relogin fix" {
  export ID_STUB_SESSION_GROUPS="tester users" ID_STUB_GROUPS="tester dialout audio"
  run mc flash --board "Test S3" --role companion-ble --port "$LORA"
  [ "$status" -ne 0 ]
  assert_output --partial "Log out and back in"
  assert_output --partial "rngr meshcore flash"
  run -1 grep -q '^esptool' "$STUB_LOG"
}

# --- re-review round 2 (NEW-1, NEW-2, N-3) ------------------------------------------------

@test "NEW-1 ports: every port of the radio's USB device is kept out, even with unrelated by-id names" {
  source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/meshcore.sh"
  # A dual-UART radio interface whose second port has a by-id name that does not share a base.
  : > "$T/dev/ttyUSB1"
  sys_tty ttyUSB1 1-1 10c4 ea60 0001 1.1
  ln -s "$T/dev/ttyUSB1" "$T/byid/usb-Generic_Second_Port-if00-port0"
  run mc_serial_ports
  [ "$output" = "$LORA" ]
  run mc flash --board "Test S3" --role companion-ble --port "$T/byid/usb-Generic_Second_Port-if00-port0"
  [ "$status" -ne 0 ]
  assert_output --partial "radio"
  run -1 grep -q '^esptool' "$STUB_LOG"
}

@test "NEW-1 ports: a no-serial CH340 radio and a Heltec with the same vendor:product -> the radio is never offered or picked" {
  source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/meshcore.sh"
  rm -f "$T/byid"/* "$T/dev/radio-cat"
  : > "$T/dev/ttyUSB1"; : > "$T/dev/ttyUSB2"
  sys_tty ttyUSB1 1-3 1a86 7523            # the radio's CH340 cable (no serial number)
  sys_tty ttyUSB2 1-4 1a86 7523            # a Heltec board with the same CH340 chip
  # udev gave /dev/radio-cat to the wrong one; the shared by-id name points at the radio.
  ln -s "$T/dev/ttyUSB2" "$T/dev/radio-cat"
  ln -s "$T/dev/ttyUSB1" "$T/byid/usb-1a86_USB_Serial-if00-port0"
  run mc_serial_ports
  [ -z "$output" ]
  run mc flash --board "Test S3" --role companion-usb < /dev/null
  [ "$status" -ne 0 ]
  run mc flash --board "Test S3" --role companion-usb --port "$T/byid/usb-1a86_USB_Serial-if00-port0"
  [ "$status" -ne 0 ]
  assert_output --partial "radio"
  run -1 grep -q '^esptool' "$STUB_LOG"
}

@test "NEW-1 ports: a station port that cannot be traced to its USB device -> no port is picked by itself (non-interactive)" {
  rm -rf "$T/sys/class/tty/ttyUSB0"
  run mc flash --board "Test S3" --role companion-usb < /dev/null
  [ "$status" -ne 0 ]
  assert_output --partial "--port"
  run -1 grep -q '^esptool' "$STUB_LOG"
  # Naming the port is still allowed.
  run mc flash --board "Test S3" --role companion-usb --port "$LORA" < /dev/null
  [ "$status" -eq 0 ]
  grep -q -- "--port $LORA write_flash" "$STUB_LOG"
}

@test "NEW-1 ports: a station port that cannot be traced -> the one free port is asked about (interactive)" {
  export ESPTOOL_STUB_CHIP=ESP32-C3
  rm -rf "$T/sys/class/tty/ttyUSB0"
  run mc flash < <(printf 'C3\n\n1\ny\n')
  [ "$status" -eq 0 ]
  assert_output --partial "Which USB port is the MeshCore board?"
  grep -q -- "--port $LORA write_flash" "$STUB_LOG"
}

@test "NEW-2 ESP32: after the erase, a second board that was already plugged in is never written" {
  : > "$T/dev/ttyACM1"
  sys_tty ttyACM1 1-5 303a 1001 F4:12:FA:00:00:02
  ln -s "$T/dev/ttyACM1" "$T/byid/usb-Espressif_Second_Board-if00"
  export ESPTOOL_STUB_MOVE="$LORA $T/gone"
  run mc flash --board "Test S3" --role repeater --port "$LORA" --erase
  [ "$status" -ne 0 ]
  assert_output --partial "cannot be told apart"
  run -1 grep -q 'write_flash' "$STUB_LOG"
}

@test "NEW-2 ESP32: a different chip after the erase -> stop, nothing written" {
  export ESPTOOL_STUB_CHIP_AFTER=ESP32-C3
  run mc flash --board "Test S3" --role repeater --port "$LORA" --erase
  [ "$status" -ne 0 ]
  assert_output --partial "ESP32-C3"
  assert_output --partial "Nothing was written"
  grep -q 'erase_flash' "$STUB_LOG"
  run -1 grep -q 'write_flash' "$STUB_LOG"
}

@test "NEW-2 ESP32: the chip is read again after the erase, before the write" {
  run mc flash --board "Test S3" --role repeater --port "$LORA" --erase
  [ "$status" -eq 0 ]
  run grep -c 'chip_id' "$STUB_LOG"
  [ "$output" -eq 2 ]
  a="$(grep -n 'erase_flash' "$STUB_LOG" | cut -d: -f1)"
  b="$(grep -n 'chip_id' "$STUB_LOG" | sed -n 2p | cut -d: -f1)"
  c="$(grep -n 'write_flash' "$STUB_LOG" | cut -d: -f1)"
  [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ]
}

@test "N-3 bump-meshcore: a web-flasher eraser that is a UF2 for another chip (RP2040) stops the bump, list unchanged" {
  bump_fixture
  uf2_file "$T/qspi.uf2" '\x56\xff\x8b\xe4'    # an RP2040 UF2 (family 0xE48BFF56)
  web_put https://flasher.meshcore.io/firmware/Test_QSPIFlash_Format-v1.2.uf2 "$T/qspi.uf2"
  cp "$XX_MC_MANIFEST" "$T/before.tsv"
  run "$REPO_ROOT/dev/bump-meshcore" 9.9.10
  [ "$status" -ne 0 ]
  assert_output --partial "UF2"
  cmp "$T/before.tsv" "$XX_MC_MANIFEST"
}

@test "NEW-2 ESP32: a port that was busy before the erase and free after it is never written" {
  : > "$T/dev/ttyACM1"
  sys_tty ttyACM1 1-5 303a 1001 F4:12:FA:00:00:02
  ln -s "$T/dev/ttyACM1" "$T/byid/usb-Espressif_Busy_Board-if00"
  # Another program holds the second board until the erase has run, then lets go.
  export FUSER_STUB_PID=4242 FUSER_STUB_ONLY="$T/dev/ttyACM1" FUSER_STUB_FREE_AFTER="$STUB_LOG.erased"
  export ESPTOOL_STUB_MOVE="$LORA $T/gone"
  run mc flash --board "Test S3" --role repeater --port "$LORA" --erase
  [ "$status" -ne 0 ]
  assert_output --partial "cannot be told apart"
  run -1 grep -q 'write_flash' "$STUB_LOG"
}

# --- re-review 2 (NEW-3, N-4) -------------------------------------------------------------

# after_erase_esptool: the esptool calls made after erase_flash (none may touch another device).
after_erase_esptool() { sed -n '/erase_flash/,$p' "$STUB_LOG" | grep '^esptool' | grep -v erase_flash || true; }

@test "NEW-3 ESP32: --port is a raw tty and gpsd's GPS takes that tty during the erase -> it is never probed" {
  export XX_MC_UF2_TIMEOUT=1
  : > "$T/dev/ttyACM1"
  sys_tty ttyACM1 1-3 1546 01a8            # a u-blox GPS that gpsd uses
  ln -s "$T/dev/ttyACM1" "$T/byid/usb-u-blox_AG_GNSS_receiver-if00"
  printf 'DEVICES="%s"\n' "$T/byid/usb-u-blox_AG_GNSS_receiver-if00" > "$T/gpsd"
  # During the erase the board drops off and the GPS comes back as ttyACM0.
  cat > "$T/on-erase" <<EOS
rm -f "$LORA" "$T/dev/ttyACM1"
rm -rf "$T/sys/class/tty/ttyACM1"
ln -sfn "$T/dev/ttyACM0" "$T/byid/usb-u-blox_AG_GNSS_receiver-if00"
ln -sfn "$T/sys/bus/usb/devices/1-3/1-3:1.0/ttyACM1" "$T/sys/class/tty/ttyACM0/device"
EOS
  export ESPTOOL_STUB_ON_ERASE="$T/on-erase"
  run mc flash --board "Test S3" --role repeater --port "$T/dev/ttyACM0" --erase
  [ "$status" -ne 0 ]
  assert_output --partial "Nothing was written"
  grep -q 'erase_flash' "$STUB_LOG"
  [ -z "$(after_erase_esptool)" ]
}

@test "NEW-3 ESP32: an unrelated device plugged in during the erase -> it is never probed" {
  export XX_MC_UF2_TIMEOUT=1
  cat > "$T/on-erase" <<EOS
rm -f "$LORA"
: > "$T/dev/ttyUSB5"
ln -s "$T/dev/ttyUSB5" "$T/byid/usb-1a86_USB_Serial-if00-port0"
EOS
  sys_tty ttyUSB5 1-6 1a86 7523
  export ESPTOOL_STUB_ON_ERASE="$T/on-erase"
  run mc flash --board "Test S3" --role repeater --port "$LORA" --erase
  [ "$status" -ne 0 ]
  assert_output --partial "Nothing was written"
  [ -z "$(after_erase_esptool)" ]
}

@test "N-4 ports: a serial number with colons (MAC style) is split right: same vid:pid as a no-serial station device -> kept out" {
  source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/meshcore.sh"
  # The radio's cable reports the board's vendor:product and no serial number.
  printf '303a\n' > "$T/sys/bus/usb/devices/1-1/idVendor"
  printf '1001\n' > "$T/sys/bus/usb/devices/1-1/idProduct"
  rm -f "$T/sys/bus/usb/devices/1-1/serial"
  run mc_serial_ports
  [ -z "$output" ]
}

# --- re-review 3 (T-1, O-1) ---------------------------------------------------------------

@test "T-1 ESP32: --erase when the board's USB device cannot be traced -> refused before the erase" {
  rm -rf "$T/sys/class/tty/ttyACM0"
  run mc flash --board "Test S3" --role repeater --port "$LORA" --erase
  [ "$status" -ne 0 ]
  assert_output --partial "Nothing was changed"
  run -1 grep -q 'erase_flash' "$STUB_LOG"
  run -1 grep -q 'write_flash' "$STUB_LOG"
}

@test "T-1 ESP32: a native-USB board that comes back on another tty of the same USB device is flashed" {
  sys_tty ttyACM2 1-2 303a 1001 F4:12:FA:00:00:01
  # The board resets and comes back as ttyACM2 (same USB device 1-2, same by-id name).
  cat > "$T/on-erase" <<EOS
rm -f "$LORA" "$T/dev/ttyACM0"
: > "$T/dev/ttyACM2"
ln -s "$T/dev/ttyACM2" "$LORA"
EOS
  export ESPTOOL_STUB_ON_ERASE="$T/on-erase"
  run mc flash --board "Test S3" --role repeater --port "$LORA" --erase
  [ "$status" -eq 0 ]
  grep -q -- "--port $LORA write_flash 0x0" "$STUB_LOG"
}

@test "O-1 ESP32: the same port is not used until the board has dropped off after the erase" {
  export XX_MC_SETTLE=5
  # After the erase the board stays for a moment, drops off, then comes back on the same port.
  cat > "$T/on-erase" <<EOS
( sleep 0.4; rm -f "$LORA"; echo dropped >> "$STUB_LOG"; sleep 0.4; ln -s "$T/dev/ttyACM0" "$LORA"; echo back >> "$STUB_LOG" ) > /dev/null 2>&1 &
EOS
  export ESPTOOL_STUB_ON_ERASE="$T/on-erase"
  run mc flash --board "Test S3" --role repeater --port "$LORA" --erase
  [ "$status" -eq 0 ]
  # The chip is read again only after the board came back, well before the 5 s settle time.
  b="$(grep -n '^back$' "$STUB_LOG" | cut -d: -f1)"
  c="$(grep -n 'chip_id' "$STUB_LOG" | sed -n 2p | cut -d: -f1)"
  [ -n "$b" ] && [ -n "$c" ] && [ "$b" -lt "$c" ]
}
