#!/usr/bin/env bats
# amrron meshcore: flash MeshCore firmware (lib/meshcore.sh, cmd/meshcore.sh, dev/bump-meshcore).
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
  export XX_MC_POLL=0.05 XX_MC_UF2_TIMEOUT=1
  export ID_STUB_GROUPS="tester dialout" SYSTEMCTL_STUB_INACTIVE="ModemManager.service"
  # Two USB serial ports: the radio's CAT cable (CP2102, also /dev/radio-cat) and a LoRa board.
  : > "$T/dev/ttyUSB0"; : > "$T/dev/ttyACM0"
  ln -s "$T/dev/ttyUSB0" "$T/byid/usb-Silicon_Labs_CP2102_USB_to_UART-if00-port0"
  ln -s "$T/dev/ttyACM0" "$T/byid/usb-Espressif_USB_JTAG_serial_debug_unit-if00"
  ln -s "$T/dev/ttyUSB0" "$T/dev/radio-cat"
  LORA="$T/byid/usb-Espressif_USB_JTAG_serial_debug_unit-if00"
  RADIO="$T/byid/usb-Silicon_Labs_CP2102_USB_to_UART-if00-port0"
  write_manifest
}

mc() { "$REPO_ROOT/bin/dispatch" meshcore "$@"; }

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

logline() { grep -nF -m1 -- "$1" "$STUB_LOG" | cut -d: -f1 || true; }
runlog() { cat "$XDG_STATE_HOME"/amrron/logs/*.log; }
cache() { printf '%s/amrron/meshcore/%s\n' "$XDG_STATE_HOME" "$1"; }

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
  uf2_drive TECHOBOOT "nRF52840-TEcho-v1"
  run mc flash --board "Test Echo" --role repeater
  [ "$status" -eq 0 ]
  [ -f "$T/media/tester/TECHOBOOT/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
  grep -q '^sync' "$STUB_LOG"
  assert_output --partial "double-tap"
}

@test "RP2040: the .uf2 goes to the RPI-RP2 drive" {
  uf2_drive RPI-RP2 "RPI-RP2"
  run mc flash --board "Test Pico" --role companion-usb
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
  [ -z "$(find "$XDG_STATE_HOME/amrron/meshcore" "$XDG_CACHE_HOME/amrron/downloads" -type f -name 'Test_S3*' 2>/dev/null)" ]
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
  assert_output --partial "amrron radio"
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
  run mc flash --board "Test Echo" --role repeater
  [ "$status" -ne 0 ]
  assert_output --partial "Fix:"
  run -1 grep -q '^sync' "$STUB_LOG"
}

@test "UF2: a drive that is not an nRF52 bootloader is refused" {
  uf2_drive RPI-RP2 "RPI-RP2"
  run mc flash --board "Test Echo" --role repeater
  [ "$status" -ne 0 ]
  [ ! -f "$T/media/tester/RPI-RP2/Test_Echo_repeater-v9.9.9-abc1234.uf2" ]
}

@test "UF2: a drive that appears while waiting is used" {
  export XX_MC_UF2_TIMEOUT=5 XX_MC_POLL=0.2
  ( sleep 1; uf2_drive LATE "nRF52840-Test" ) &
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
  uf2_drive TECHOBOOT "nRF52840-TEcho-v1"
  D="$T/media/tester/TECHOBOOT"
  # The board restarts after the eraser arrives: its drive goes away, then comes back.
  ( while [ ! -f "$D/FLASH_ERASE_nrf52_softdevice_v6.uf2" ]; do sleep 0.05; done
    rm "$D/INFO_UF2.TXT"; sleep 0.5; uf2_drive TECHOBOOT "nRF52840-TEcho-v1" ) &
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
  uf2_drive CARDBOOT "nRF52840-Card"
  run mc flash --board "Test Card" --role companion-ble --erase
  [ "$status" -ne 0 ]
  assert_output --partial "flasher.meshcore.io"
  [ ! -f "$T/media/tester/CARDBOOT/Test_Card_companion_radio_ble-v9.9.9-abc1234.uf2" ]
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
  [ -z "$(find "$XDG_STATE_HOME/amrron/meshcore" -name '*room*')" ]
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

bump_fixture() {
  local c=companion-v9.9.10 r=repeater-v9.9.10 cfg
  api_put "repos_meshcore-dev_MeshCore_releases_tags_$c" "{\"tag_name\":\"$c\",\"assets\":[
    $(asset Test_S3_companion_radio_ble-v9.9.10-def5678-merged.bin $c),
    $(asset Test_S3_companion_radio_ble-v9.9.10-def5678.bin $c),
    $(asset Test_Echo_companion_radio_ble-v9.9.10-def5678.uf2 $c),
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
  cfg='{"device":[{"name":"Test Echo","type":"nrf52","erase":"FLASH_ERASE_nrf52_softdevice_v6.zip",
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
  grep -qP "^Test Wio E5\tcompanion-usb\tstm32\t.*\.hex\t" "$m"
  run -1 grep -i room "$m"
  run -1 grep -P '\.zip\t' "$m"
  run grep -c . "$m"
  [ "$output" -eq 10 ]   # 3 comment lines + 7 rows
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
