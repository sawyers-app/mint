# shellcheck shell=bash
# MeshCore firmware: the pinned list (config/meshcore/firmware.tsv, made by dev/bump-meshcore),
# verified copies kept for offline use, and the three ways onto a board: esptool over USB
# serial (ESP32), a UF2 bootloader drive (nRF52, RP2040), and an ST-Link with st-flash (STM32).
# Sourced, never executed. Needs lib/core.sh and lib/download.sh (dl_fetch); lib/ui.sh for
# the messages (ui_spin, ui_note, ui_ok).
#
# Safety: the radio's CAT port is never offered or opened (/dev/radio-cat, its real device,
# the ports in radio.conf, and any port another program such as rigctld has open); only USB
# serial ports from /dev/serial/by-id are listed; nothing runs with sudo; every file is
# checked against its pinned sha256 again right before it is written to a board.
#
# List rows (tab-separated): board, role, chip family, file, GitHub release URL, sha256.
# Roles: companion-ble, companion-usb, repeater, and erase (MeshCore's nRF52 eraser for that
# board, not offered as a role). Room server rows are never offered.
#
# Test overrides: XX_MC_MANIFEST, XX_SERIAL_BYID_DIR (/dev/serial/by-id), XX_MC_RADIO_CAT
# (/dev/radio-cat), XX_MC_MEDIA_DIRS (colon-separated; /media/$USER:/run/media/$USER),
# XX_MC_UF2_TIMEOUT (seconds to wait for a drive, default 180), XX_MC_POLL (seconds, default 1).

MC_ROLES="companion-ble companion-usb repeater"
MC_FAMILIES="esp32 nrf52 rp2040 stm32"

mc_manifest() { printf '%s\n' "${XX_MC_MANIFEST:-$XX_REPO_DIR/config/meshcore/firmware.tsv}"; }

# mc_fail <problem> <fix>: print the problem and a "Fix:" line on stderr; return 1.
mc_fail() {
  log_error "$1"
  printf 'Fix: %s\n' "$2" >&2
  _log_write INFO "Fix: $2"
  return 1
}

# _mc_valid_row <board> <role> <family> <file> <url> <sha> <extra>: rc 0 when the row is sound.
# The URL must be the file's own GitHub release download from meshcore-dev (never re-hosted).
_mc_valid_row() {
  local tail
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9\ ._()+-]*$ ]] || return 1
  [[ " $MC_ROLES erase " == *" $2 "* ]] || return 1
  [[ " $MC_FAMILIES " == *" $3 "* ]] || return 1
  [[ "$4" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*\.(bin|uf2|hex)$ ]] || return 1
  case "$5" in https://github.com/meshcore-dev/*) ;; *) return 1 ;; esac
  tail="${5#https://github.com/meshcore-dev/}"
  [[ "$tail" =~ ^[A-Za-z0-9._-]+/releases/download/[A-Za-z0-9._-]+/(.+)$ ]] || return 1
  [ "${BASH_REMATCH[1]}" = "$4" ] || return 1
  [[ "$6" =~ ^[0-9a-f]{64}$ ]] || return 1
  [ -z "$7" ]
}

# mc_rows: every row of the list, checked. Room server rows are left out. A damaged row
# stops everything (rc 1): a list that was edited by hand is not trusted.
mc_rows() {
  local f b r fam file url sha extra n=0
  f="$(mc_manifest)"
  if [ ! -r "$f" ]; then
    mc_fail "The MeshCore firmware list ($f) is missing." "Run '$XX_PREFIX update' to restore it."
    return 1
  fi
  while IFS=$'\t' read -r b r fam file url sha extra || [ -n "$b" ]; do
    n=$((n + 1))
    case "$b" in ''|'#'*) continue ;; esac
    case "${r,,} ${file,,}" in *room*) continue ;; esac
    if ! _mc_valid_row "$b" "$r" "$fam" "$file" "$url" "$sha" "$extra"; then
      mc_fail "Line $n of the MeshCore firmware list ($f) is damaged, so it is not trusted." "Run '$XX_PREFIX update' to restore the list (it is made by dev/bump-meshcore, never edited by hand)."
      return 1
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$b" "$r" "$fam" "$file" "$url" "$sha"
  done < "$f"
}

# mc_version: the MeshCore version the list is for ("# version: 1.19.0").
mc_version() {
  local v
  v="$(sed -n 's/^# version: *//p' "$(mc_manifest)" | head -n 1)" || return 1
  [ -n "$v" ] || return 1
  printf '%s\n' "$v"
}

# mc_boards: the boards, in list order, once each.
mc_boards() {
  local rows
  rows="$(mc_rows)" || return 1
  awk -F'\t' '$2 != "erase" && !seen[$1]++ { print $1 }' <<< "$rows"
}

# _mc_norm <name>: lower case, underscores as spaces, single spaces (for matching names).
_mc_norm() {
  local s="${1,,}"
  s="${s//_/ }"
  printf '%s\n' "$s" | tr -s ' ' | sed 's/^ //; s/ $//'
}

# mc_board_name <typed name>: the board's name as the list has it; rc 1 if there is none.
mc_board_name() {
  local want b list
  want="$(_mc_norm "$1")"
  list="$(mc_boards)" || return 1
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    if [ "$(_mc_norm "$b")" = "$want" ]; then printf '%s\n' "$b"; return 0; fi
  done <<< "$list"
  return 1
}

# mc_roles <board>: the roles there is firmware for, in list order (erase is not a role).
mc_roles() {
  local rows
  rows="$(mc_rows)" || return 1
  XX_MC_B="$1" awk -F'\t' '$1 == ENVIRON["XX_MC_B"] && $2 != "erase" { print $2 }' <<< "$rows"
}

# mc_row <board> <role>: that row; rc 1 when the list has none.
mc_row() {
  local rows out
  rows="$(mc_rows)" || return 1
  out="$(XX_MC_B="$1" XX_MC_R="$2" awk -F'\t' '$1 == ENVIRON["XX_MC_B"] && $2 == ENVIRON["XX_MC_R"] { print; exit }' <<< "$rows")"
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
}

# mc_family_label <family>: how a person would say it.
mc_family_label() {
  case "$1" in
    esp32) printf 'ESP32\n' ;;
    nrf52) printf 'nRF52\n' ;;
    rp2040) printf 'RP2040\n' ;;
    stm32) printf 'STM32\n' ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# mc_role_label <role>
mc_role_label() {
  case "$1" in
    companion-ble) printf 'Companion, Bluetooth (pairs with the MeshCore phone app)\n' ;;
    companion-usb) printf 'Companion, USB (a computer or phone talks to it over a USB cable)\n' ;;
    repeater) printf 'Repeater (relays messages for everyone nearby; no app connects to it)\n' ;;
    *) printf '%s\n' "$1" ;;
  esac
}

# ---- saved copies (offline use) ----

# mc_cache_path <url> <file>: where the verified copy is kept:
# $XX_STATE_DIR/meshcore/<version>/ for MeshCore's own releases, <repo>-<tag>/ for the eraser.
mc_cache_path() {
  local tail repo tag d
  tail="${1#https://github.com/meshcore-dev/}"
  repo="${tail%%/*}"
  tag="${tail#*/releases/download/}"; tag="${tag%%/*}"
  if [ "$repo" = MeshCore ]; then d="${tag##*-v}"; else d="$repo-$tag"; fi
  printf '%s/meshcore/%s/%s\n' "$XX_STATE_DIR" "$d" "$2"
}

_mc_sha_ok() {
  local got
  got="$(dl_sha256 "$1")" || return 1
  [ "$got" = "$2" ]
}

# mc_fetch <file> <url> <sha256>: print the path of a verified copy, downloading it if needed.
# A saved copy that no longer matches is deleted first.
mc_fetch() {
  local file="$1" url="$2" sha="$3" dest path rc=0 cls
  dest="$(mc_cache_path "$url" "$file")"
  if [ -f "$dest" ]; then
    if _mc_sha_ok "$dest" "$sha"; then
      log_info "Using the saved copy of $file (checksum matches)."
      printf '%s\n' "$dest"
      return 0
    fi
    rm -f -- "$dest"
    log_warn "The saved copy of $file had changed (its checksum no longer matches), so it was deleted. Getting a fresh copy."
  fi
  path="$(dl_fetch "$url" "$sha" "$file")" || rc=$?
  if [ "$rc" -ne 0 ]; then
    cls="$(dl_class_for_rc "$rc")" || cls=""
    case "$cls" in
      checksum) mc_fail "$file from GitHub did not match the checksum this version of $XX_NAME expects, so it was deleted." "Try again later. If it keeps happening, run '$XX_PREFIX update' (MeshCore may have replaced the file) and report it." ;;
      *) mc_fail "Could not get $file." "Connect to the internet and try again. To flash without internet later, run '$XX_PREFIX meshcore download --all' while you are online." ;;
    esac
    return 1
  fi
  if ! { mkdir -p "${dest%/*}" && mv -f -- "$path" "$dest"; }; then
    rm -f -- "$path"
    mc_fail "Could not save $file into ${dest%/*}." "Check free disk space and the folder's permissions, then try again."
    return 1
  fi
  printf '%s\n' "$dest"
}

# mc_verify <file> <sha256>: checked again right before writing. A mismatch deletes the file.
mc_verify() {
  _mc_sha_ok "$1" "$2" && return 0
  rm -f -- "$1"
  mc_fail "${1##*/} does not match its pinned checksum, so it was deleted and nothing was written to the board." "Run the same command again to download a fresh copy."
}

# ---- serial ports ----

_mc_byid_dir() { printf '%s\n' "${XX_SERIAL_BYID_DIR:-/dev/serial/by-id}"; }

# _mc_radio_targets: the real device files of the radio's ports, never to be touched.
_mc_radio_targets() {
  local p c conf="${XX_CONFIG_DIR:-}/radio.conf"
  p="${XX_MC_RADIO_CAT:-/dev/radio-cat}"
  if [ -e "$p" ]; then readlink -f -- "$p"; fi
  [ -f "$conf" ] || return 0
  for c in XX_CAT_DEV XX_PTT_DEV; do
    p="$(sed -n "s/^$c=//p" "$conf" | tail -n 1)"
    p="${p#\"}"; p="${p%\"}"; p="${p#\'}"; p="${p%\'}"
    case "$p" in /*) if [ -e "$p" ]; then readlink -f -- "$p"; fi ;; esac
  done
}

# _mc_port_busy <device>: rc 0 when some program has it open (rigctld, a terminal, a modem
# manager). fuser only sees this user's programs; /dev/radio-cat is excluded separately.
_mc_port_busy() {
  command -v fuser >/dev/null 2>&1 || return 1
  fuser "$1" >/dev/null 2>&1
}

# mc_serial_ports: the /dev/serial/by-id paths a board could be on: USB serial ports that are
# not the radio's and that no program has open.
mc_serial_ports() {
  local d p t radio
  d="$(_mc_byid_dir)"
  [ -d "$d" ] || return 0
  radio="$(_mc_radio_targets)" || radio=""
  for p in "$d"/*; do
    [ -e "$p" ] || continue
    t="$(readlink -f -- "$p")" || continue
    if [ -n "$radio" ] && grep -qxF -- "$t" <<< "$radio"; then
      log_info "Not offering $p: it is the radio's port."
      continue
    fi
    if _mc_port_busy "$t"; then
      log_info "Not offering $p: another program has it open."
      continue
    fi
    printf '%s\n' "$p"
  done
}

# mc_port_check <path>: rc 0 when <path> is one of mc_serial_ports (by name or real device).
mc_port_check() {
  local t p radio
  t="$(readlink -f -- "$1" 2>/dev/null)" || t=""
  radio="$(_mc_radio_targets)" || radio=""
  if [ -n "$t" ] && [ -n "$radio" ] && grep -qxF -- "$t" <<< "$radio"; then
    mc_fail "$1 is your radio's control (CAT) port. It is never used for flashing." "Plug the MeshCore board in with its own USB cable and pick its port (see: ls -l $(_mc_byid_dir))."
    return 1
  fi
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ "$p" = "$1" ] || [ "$(readlink -f -- "$p")" = "$t" ]; then return 0; fi
  done < <(mc_serial_ports)
  mc_fail "$1 is not a free USB serial port (it is missing, or another program has it open)." "Plug the board in with a USB data cable, close programs that use it, and check: ls -l $(_mc_byid_dir)"
}

# mc_dialout_ok: rc 0 when this login session may open serial ports (the dialout group).
mc_dialout_ok() {
  local have user
  have="$(id -nG)" || { log_warn "Could not list this session's groups (id -nG failed); trying anyway."; return 0; }
  [[ " $have " == *" dialout "* ]] && return 0
  user="${USER:-$(id -un)}"
  if id -nG "$user" | tr ' ' '\n' | grep -qx dialout; then
    mc_fail "This login session cannot open USB serial ports yet: you were added to the 'dialout' group, but that only takes effect at the next login." "Log out and back in (so your account gets the radio permissions), then run \`$XX_PREFIX meshcore flash\` again."
    return 1
  fi
  mc_fail "Your account is not in the 'dialout' group, so it cannot open USB serial ports." "Run '$XX_PREFIX radio' (it adds you to the groups the radio apps need), log out and back in, then try again."
}

# mc_modemmanager_note: ModemManager can grab a newly plugged-in serial port for a few seconds.
mc_modemmanager_note() {
  command -v systemctl >/dev/null 2>&1 || return 0
  systemctl is-active --quiet ModemManager.service >/dev/null 2>&1 || return 0
  log_warn "ModemManager is running. It can open a newly plugged-in board for a few seconds and make flashing fail. If that happens, unplug the board, wait 10 seconds, plug it back in and try again (or stop it until the next restart: sudo systemctl stop ModemManager)."
}

# ---- ESP32 (esptool) ----

mc_esptool() {
  if command -v esptool >/dev/null 2>&1; then printf 'esptool\n'; return 0; fi
  if command -v esptool.py >/dev/null 2>&1; then printf 'esptool.py\n'; return 0; fi
  mc_fail "esptool (the ESP32 flashing tool) is not installed." "Run: $XX_PREFIX setup --only meshcore-tools"
}

# mc_esp_image_chip <file>: esptool's name for the chip a full (merged) image is built for,
# read from the ESP image header (magic 0xE9; chip id at byte 12): at 0x0, or at 0x1000 on
# the original ESP32, whose bootloader starts there.
mc_esp_image_chip() {
  local off id
  local -a b=()
  for off in 0 4096; do
    read -ra b <<< "$(od -An -tu1 -v -j "$off" -N 14 -- "$1" 2>/dev/null | tr '\n' ' ')"
    if [ "${#b[@]}" -ne 14 ] || [ "${b[0]}" != 233 ]; then continue; fi
    id=$((b[12] + 256 * b[13]))
    case "$id" in
      0) printf 'esp32\n' ;;
      2) printf 'esp32s2\n' ;;
      5) printf 'esp32c3\n' ;;
      9) printf 'esp32s3\n' ;;
      12) printf 'esp32c2\n' ;;
      13) printf 'esp32c6\n' ;;
      16) printf 'esp32h2\n' ;;
      *) return 1 ;;
    esac
    return 0
  done
  return 1
}

# mc_chip_label <esp32s3>: ESP32-S3
mc_chip_label() {
  local c="${1^^}"
  if [ "${#c}" -gt 5 ]; then printf '%s-%s\n' "${c:0:5}" "${c:5}"; else printf '%s\n' "$c"; fi
}

# mc_esp_detect <port>: the chip on <port> (esptool chip_id, which only reads), as esp32s3 etc.
mc_esp_detect() {
  local tool out rc=0 line
  tool="$(mc_esptool)" || return 1
  out="$("$tool" --port "$1" --after no_reset chip_id 2>&1)" || rc=$?
  _log_write CMD "$tool --port $1 --after no_reset chip_id"
  _log_write INFO "$out"
  if [ "$rc" -ne 0 ]; then
    mc_fail "Could not talk to the board on $1 (esptool exit $rc)." "Use a USB data cable (some cables only charge). If it still fails: hold the board's BOOT button, press and let go of RESET, let go of BOOT, and run this again."
    return 1
  fi
  line="$(printf '%s\n' "$out" | sed -n 's/^Detecting chip type\.\.\. *//p' | grep -E '^ESP32' | tail -n 1)" || line=""
  if [ -z "$line" ]; then
    line="$(printf '%s\n' "$out" | sed -n 's/^Chip is \(ESP32[^ ]*\).*/\1/p' | head -n 1)" || line=""
    [[ "$line" =~ ^ESP32-[A-Z][0-9]$ ]] || { [ -z "$line" ] || line=ESP32; }
  fi
  if [ -z "$line" ]; then
    mc_fail "esptool did not say which chip is on $1." "Check that the board is plugged in and try again. The details are in the log ($XX_PREFIX log)."
    return 1
  fi
  line="${line,,}"
  printf '%s\n' "${line//-/}"
}

# mc_flash_esp32 <port> <file> <sha256> <erase 0|1>: check the chip, then (erase and) write.
mc_flash_esp32() {
  local port="$1" file="$2" sha="$3" erase="$4" tool want got
  tool="$(mc_esptool)" || return 1
  if ! want="$(mc_esp_image_chip "$file")"; then
    mc_fail "${file##*/} is not a full ESP32 image, so it was not written." "Run '$XX_PREFIX update'; if it repeats, report it."
    return 1
  fi
  ui_note "Checking which chip is on $port (this only reads from the board)."
  got="$(mc_esp_detect "$port")" || return 1
  if [ "$got" != "$want" ]; then
    mc_fail "The board on $port has an $(mc_chip_label "$got") chip, but this firmware is for $(mc_chip_label "$want"). Nothing was written." "Pick the board that matches yours ('$XX_PREFIX meshcore list'), or check that the right board is plugged in."
    return 1
  fi
  if [ "$erase" = 1 ]; then
    ui_spin "Erasing the whole board (about 30 seconds)" run_logged "$tool" --chip "$want" --port "$port" erase_flash || {
      mc_fail "Erasing the board failed." "Unplug the board, plug it back in, and run this again. The details are in the log ($XX_PREFIX log)."
      return 1
    }
  fi
  mc_verify "$file" "$sha" || return 1
  ui_spin "Writing MeshCore to the board (about a minute; do not unplug it)" \
    run_logged "$tool" --chip "$want" --port "$port" write_flash 0x0 "$file" || {
    mc_fail "Writing the firmware failed." "Unplug the board, plug it back in, and run this again. If it keeps failing: hold BOOT, press and let go of RESET, let go of BOOT, then run it again. The details are in the log ($XX_PREFIX log)."
    return 1
  }
}

# ---- UF2 bootloader drive (nRF52, RP2040) ----

_mc_media_dirs() {
  local u="${USER:-$(id -un)}"
  printf '%s\n' "${XX_MC_MEDIA_DIRS:-/media/$u:/run/media/$u}" | tr ':' '\n'
}

# mc_uf2_drives: mounted drives that are a UF2 bootloader (they have INFO_UF2.TXT).
mc_uf2_drives() {
  local d m
  while IFS= read -r d; do
    if [ -z "$d" ] || [ ! -d "$d" ]; then continue; fi
    for m in "$d"/*; do
      [ -f "$m/INFO_UF2.TXT" ] && printf '%s\n' "$m"
    done
  done < <(_mc_media_dirs)
  return 0
}

# _mc_uf2_tip <family>: how to put that kind of board into its bootloader.
_mc_uf2_tip() {
  case "$1" in
    nrf52) printf '%s\n' "Put the board in bootloader mode: double-tap its RESET button (two quick presses). A drive appears, named after the board (for example RAK4631, T1000-E or TECHOBOOT)." ;;
    rp2040) printf '%s\n' "Put the board in bootloader mode: hold its BOOTSEL button while you plug it in (or hold BOOTSEL and press RESET). A drive called RPI-RP2 (RP2350 on a Pico 2) appears." ;;
  esac
}

# mc_uf2_wait: print the bootloader drive once exactly one is mounted. rc 1 on time-out or
# when several are mounted (which one is the board cannot be told).
mc_uf2_wait() {
  local timeout="${XX_MC_UF2_TIMEOUT:-180}" poll="${XX_MC_POLL:-1}" list n end
  end=$((SECONDS + timeout))
  while :; do
    list="$(mc_uf2_drives)"
    n=0; [ -z "$list" ] || n="$(grep -c . <<< "$list")"
    if [ "$n" -eq 1 ]; then printf '%s\n' "$list"; return 0; fi
    if [ "$n" -gt 1 ]; then
      mc_fail "Several bootloader drives are mounted ($(printf '%s\n' "$list" | tr '\n' ' ')), so the board cannot be told apart." "Unplug the other boards (or eject their drives) and run this again, or name the drive with --drive <folder>."
      return 1
    fi
    if [ "$SECONDS" -ge "$end" ]; then
      mc_fail "No bootloader drive showed up within $timeout seconds." "Double-tap the board's RESET button (RP2040: hold BOOTSEL while plugging it in), wait for its drive to appear in the file manager, then run this again. Use a USB data cable; some cables only charge."
      return 1
    fi
    sleep "$poll"
  done
}

# mc_uf2_wait_gone <drive>: rc 0 once the drive is gone (the board restarted).
mc_uf2_wait_gone() {
  local timeout="${XX_MC_UF2_TIMEOUT:-180}" poll="${XX_MC_POLL:-1}" end
  end=$((SECONDS + timeout))
  while [ -f "$1/INFO_UF2.TXT" ]; do
    if [ "$SECONDS" -ge "$end" ]; then
      mc_fail "The board did not restart after the eraser was copied (its drive $1 is still there)." "Press RESET once, wait a minute, then run this again."
      return 1
    fi
    sleep "$poll"
  done
}

# mc_uf2_check <drive> <family>: the drive is a bootloader for that kind of chip. A drive that
# does not say (no Board-ID line) is trusted, with a note.
mc_uf2_check() {
  local id model ok=0
  [ -f "$1/INFO_UF2.TXT" ] || { mc_fail "$1 is not a UF2 bootloader drive (it has no INFO_UF2.TXT)." "$(_mc_uf2_tip "$2")"; return 1; }
  id="$(sed -n 's/^Board-ID: *//p' "$1/INFO_UF2.TXT" | head -n 1 | tr -d '\r')" || id=""
  model="$(sed -n 's/^Model: *//p' "$1/INFO_UF2.TXT" | head -n 1 | tr -d '\r')" || model=""
  if [ -z "$id" ]; then
    ui_note "The drive $1 does not say which board it is${model:+ (Model: $model)}; carrying on."
    return 0
  fi
  case "$2" in
    nrf52) [[ "${id,,}" == *nrf52* ]] && ok=1 ;;
    rp2040) case "${id^^}" in RPI-RP2*|RP2350*) ok=1 ;; esac ;;
  esac
  if [ "$ok" = 0 ]; then
    mc_fail "The drive $1 is the bootloader of a different kind of board (Board-ID: $id), not $(mc_family_label "$2"). Nothing was copied." "Check that you picked the right board ('$XX_PREFIX meshcore list'), and unplug other boards."
    return 1
  fi
  ui_note "Found the bootloader drive $1 (Board-ID: $id${model:+, Model: $model})."
}

# mc_uf2_copy <drive> <file> <sha256>: check the file again, copy it onto the drive, flush.
mc_uf2_copy() {
  mc_verify "$2" "$3" || return 1
  if ! run_logged cp -- "$2" "$1/"; then
    mc_fail "Copying ${2##*/} to $1 failed." "Put the board back in bootloader mode and run this again."
    return 1
  fi
  run_logged sync || log_warn "sync failed; wait 10 seconds before unplugging the board."
}

# mc_flash_uf2 <family> <file> <sha256> [<eraser> <eraser sha256>] [drive]: copy the eraser
# first when given (the board wipes itself and restarts), then the firmware.
mc_flash_uf2() {
  local fam="$1" file="$2" sha="$3" efile="${4:-}" esha="${5:-}" drive="${6:-}"
  if [ -z "$drive" ]; then
    ui_note "$(_mc_uf2_tip "$fam")"
    ui_note "Waiting for the drive (up to ${XX_MC_UF2_TIMEOUT:-180} seconds)..."
    drive="$(mc_uf2_wait)" || return 1
  fi
  mc_uf2_check "$drive" "$fam" || return 1
  if [ -n "$efile" ]; then
    ui_note "Copying MeshCore's eraser: the board wipes its memory and restarts."
    mc_uf2_copy "$drive" "$efile" "$esha" || return 1
    mc_uf2_wait_gone "$drive" || return 1
    ui_note "Wait until the wipe is done (about a minute). If the bootloader drive does not come back by itself, double-tap RESET again."
    drive="$(mc_uf2_wait)" || return 1
    mc_uf2_check "$drive" "$fam" || return 1
  fi
  ui_note "Copying the firmware. The board restarts by itself when it is done and the drive disappears: that is normal."
  mc_uf2_copy "$drive" "$file" "$sha"
}

# ---- STM32 (ST-Link + st-flash) ----

mc_stm32_tip() {
  printf '%s\n' \
    "STM32 boards (for example Wio-E5, RAK3172) are flashed through an ST-Link programmer, not the USB port." \
    "  Connect the ST-Link's SWDIO, SWCLK, GND and 3.3V pins to the same pins on the board," \
    "  then plug the ST-Link into this computer. A Nucleo board has an ST-Link built in: just plug in its USB."
}

# mc_flash_stm32 <file> <sha256> <erase 0|1>
mc_flash_stm32() {
  local file="$1" sha="$2" erase="$3"
  command -v st-flash >/dev/null 2>&1 || { mc_fail "st-flash (the ST-Link tool) is not installed." "Run: $XX_PREFIX setup --only meshcore-tools"; return 1; }
  if [ "$erase" = 1 ]; then
    ui_spin "Erasing the board through the ST-Link" run_logged st-flash erase || {
      mc_fail "The ST-Link could not erase the board." "Check the four wires (SWDIO, SWCLK, GND, 3.3V) and that the ST-Link is plugged in, then try again."
      return 1
    }
  fi
  mc_verify "$file" "$sha" || return 1
  ui_spin "Writing MeshCore through the ST-Link" run_logged st-flash --reset --format ihex write "$file" || {
    mc_fail "The ST-Link could not write the firmware." "Check the four wires (SWDIO, SWCLK, GND, 3.3V) and that the ST-Link is plugged in, then try again. The details are in the log ($XX_PREFIX log)."
    return 1
  }
}

# ---- amrron doctor ----

# mc_doctor_row: one "ok|info|bad<TAB>message<TAB>fix" row: the tools are there, and the
# firmware saved for offline use is the version the list is for.
mc_doctor_row() {
  local ver dir d old="" have=0 t missing=""
  for t in esptool st-flash; do
    command -v "$t" >/dev/null 2>&1 || missing+="$t "
  done
  if [ -n "$missing" ]; then
    printf "bad\tThe MeshCore flashing tools are incomplete (missing: %s).\t%s setup --only meshcore-tools\n" "${missing% }" "$XX_PREFIX"
    return 0
  fi
  ver="$(mc_version)" || { printf "bad\tThe MeshCore firmware list is missing or damaged.\t%s update\n" "$XX_PREFIX"; return 0; }
  dir="$XX_STATE_DIR/meshcore"
  for d in "$dir"/*/; do
    [ -d "$d" ] || continue
    d="${d%/}"; d="${d##*/}"
    [[ "$d" =~ ^[0-9][0-9.]*$ ]] || continue
    if [ "$d" = "$ver" ]; then have=1; else old+="$d "; fi
  done
  if [ -n "$old" ]; then
    printf "info\tMeshCore firmware saved for offline use is for an older version (%s); the list is now %s. Run '%s meshcore download --all' for the new files, then delete the old folder(s) in %s.\t\n" "${old% }" "$ver" "$XX_PREFIX" "$dir"
  elif [ "$have" = 1 ]; then
    printf "ok\tMeshCore flashing tools are ready; saved firmware is %s, matching the list\t\n" "$ver"
  else
    printf "info\tMeshCore flashing tools are ready (firmware %s). To flash without internet, save it first: %s meshcore download --all\t\n" "$ver" "$XX_PREFIX"
  fi
}
