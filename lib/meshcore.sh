# shellcheck shell=bash
# MeshCore firmware: the pinned list (config/meshcore/firmware.tsv, made by dev/bump-meshcore),
# verified copies kept for offline use, and the three ways onto a board: esptool over USB
# serial (ESP32), a UF2 bootloader drive (nRF52, RP2040), and an ST-Link with st-flash (STM32).
# Sourced, never executed. Needs lib/core.sh and lib/download.sh (dl_fetch); lib/ui.sh for
# the messages (ui_spin, ui_note, ui_ok, ui_confirm); lib/radio.sh for the group check
# (radio_session_ready, radio_relogin_msg).
#
# Safety: the radio station's serial ports are never offered or opened: /dev/radio-cat,
# /dev/digirig, the ports in radio.conf, gpsd's DEVICES, every other port of the same USB
# device as one of those (found in sysfs; a dual-UART radio such as a CP2105 has two), every
# port of the same USB chip with no serial number to tell them apart, and any port another
# program such as rigctld has open. When a station port cannot be traced to its USB device,
# no port is picked by itself. After an ESP32 erase only the same port, or one that is new,
# is used, and only when its chip reads the same as before. Only USB serial ports from /dev/serial/by-id are listed;
# nothing runs with sudo; every file is checked against its pinned sha256 before an erase
# and again right before it is written to a board.
#
# List rows (tab-separated): board, role, chip family, file, download URL, sha256. The URL is
# the file's GitHub release download from meshcore-dev, or, for an nRF52 eraser that MeshCore
# publishes only on its own web flasher, https://flasher.meshcore.io/firmware/<file>.
# Roles: companion-ble, companion-usb, repeater, and erase (MeshCore's nRF52 eraser for that
# board, not offered as a role). Room server rows are never offered.
#
# Test overrides: XX_MC_MANIFEST, XX_SERIAL_BYID_DIR (/dev/serial/by-id), XX_MC_RADIO_CAT
# (/dev/radio-cat), XX_MC_DIGIRIG (/dev/digirig), XX_GPSD_DEFAULT (/etc/default/gpsd),
# XX_MC_MEDIA_DIRS (colon-separated; /media/$USER:/run/media/$USER), XX_MC_UF2_TIMEOUT
# (seconds to wait for a drive or a port, default 180), XX_MC_POLL (seconds, default 1),
# XX_SYSFS_DIR (/sys), XX_MC_DEV_DIR (/dev, for ttyUSB*/ttyACM*), XX_MC_SETTLE (seconds a
# board that does not drop off USB after an erase gets before its port is used, default 2),
# XX_MC_RETURN_WAIT (seconds the same port gets to come back after an
# ESP32 erase, default 10).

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

MC_FLASHER_URL="https://flasher.meshcore.io/firmware/"

# _mc_valid_url <role> <file> <url>: the file's own download from MeshCore (never re-hosted):
# a meshcore-dev GitHub release, or, for an eraser .uf2 only, MeshCore's web flasher.
_mc_valid_url() {
  local tail
  case "$3" in
    https://github.com/meshcore-dev/*)
      tail="${3#https://github.com/meshcore-dev/}"
      [[ "$tail" =~ ^([A-Za-z0-9][A-Za-z0-9._-]*)/releases/download/([A-Za-z0-9][A-Za-z0-9._-]*)/(.+)$ ]] || return 1
      case "${BASH_REMATCH[1]}/${BASH_REMATCH[2]}" in *..*) return 1 ;; esac
      [ "${BASH_REMATCH[3]}" = "$2" ] ;;
    "$MC_FLASHER_URL"*)
      [ "$1" = erase ] && [[ "$2" == *.uf2 ]] && [ "${3#"$MC_FLASHER_URL"}" = "$2" ] ;;
    *) return 1 ;;
  esac
}

# _mc_valid_row <board> <role> <family> <file> <url> <sha> <extra>: rc 0 when the row is sound.
_mc_valid_row() {
  [[ "$1" =~ ^[A-Za-z0-9][A-Za-z0-9\ ._()+-]*$ ]] || return 1
  [[ " $MC_ROLES erase " == *" $2 "* ]] || return 1
  [[ " $MC_FAMILIES " == *" $3 "* ]] || return 1
  [[ "$4" =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*\.(bin|uf2|hex)$ ]] || return 1
  _mc_valid_url "$2" "$4" "$5" || return 1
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
  v="$(sed -n 's/^# version: *//p' "$(mc_manifest)" | sed -n 1p)" || return 1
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

# mc_cache_path <url> <file>: where the verified copy is kept: $XX_STATE_DIR/meshcore/<version>/
# for MeshCore's own releases, <repo>-<tag>/ for the GitHub eraser, flasher/ for the web flasher's.
mc_cache_path() {
  local tail repo tag d
  case "$1" in "$MC_FLASHER_URL"*) printf '%s/meshcore/flasher/%s\n' "$XX_STATE_DIR" "$2"; return 0 ;; esac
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
      checksum) mc_fail "$file from MeshCore did not match the checksum this version of $XX_NAME expects, so it was deleted." "Try again later. If it keeps happening, run '$XX_PREFIX update' (MeshCore may have replaced the file) and report it." ;;
      disk_full) mc_fail "There is not enough free disk space to save $file." "Free some space (empty the Trash, remove old downloads), then try again." ;;
      network) mc_fail "Could not get $file: no connection to the internet." "Connect to the internet and try again. To flash without internet later, run '$XX_PREFIX meshcore download --all' while you are online." ;;
      download) mc_fail "The server would not send $file (an HTTP error, or a web page instead of the file)." "Try again later. If it keeps failing, run '$XX_PREFIX update': MeshCore may have moved the file." ;;
      *) mc_fail "Could not save $file on this computer (error $rc)." "Check free disk space and that $XX_STATE_DIR and $XX_CACHE_DIR can be written, then try again. The details are in the log ($XX_PREFIX log)." ;;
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

# _mc_usb_base <by-id name>: the name without its interface part (-if01-port0): the same for
# every port of one USB device (the by-id name carries the device's serial number).
_mc_usb_base() { printf '%s\n' "$1" | sed -E 's/-if[0-9]+(-port[0-9]+)?$//'; }

# _mc_sysfs: the sysfs root (XX_SYSFS_DIR in tests).
_mc_sysfs() { printf '%s\n' "${XX_SYSFS_DIR:-/sys}"; }

# _mc_usb_dev <device file>: the sysfs folder of the USB device a serial port belongs to
# (/sys/class/tty/<tty>/device, then up to the folder that has idVendor). rc 1 when it
# cannot be traced (not a USB port, or sysfs does not say).
_mc_usb_dev() {
  local t n d root
  root="$(readlink -f -- "$(_mc_sysfs)")" || return 1
  t="$(readlink -f -- "$1" 2>/dev/null)" || return 1
  n="${t##*/}"
  [ -n "$n" ] && [ -e "$root/class/tty/$n/device" ] || return 1
  d="$(readlink -f -- "$root/class/tty/$n/device")" || return 1
  while [ -n "$d" ] && [ "$d" != / ] && [ "$d" != "$root" ]; do
    if [ -f "$d/idVendor" ]; then printf '%s\n' "$d"; return 0; fi
    d="${d%/*}"
  done
  return 1
}

# _mc_usb_id <USB device folder>: vendor:product:serial (serial empty when the chip has none).
_mc_usb_id() {
  local v p s
  v="$(cat -- "$1/idVendor" 2>/dev/null)" || v=""
  p="$(cat -- "$1/idProduct" 2>/dev/null)" || p=""
  s="$(cat -- "$1/serial" 2>/dev/null)" || s=""
  printf '%s:%s:%s\n' "$v" "$p" "$s"
}

# _mc_station_direct: the real device files /dev/radio-cat, /dev/digirig, radio.conf's CAT
# and PTT ports, and gpsd's DEVICES point at (those that exist).
_mc_station_direct() {
  local p c v conf="${XX_CONFIG_DIR:-}/radio.conf" gps="${XX_GPSD_DEFAULT:-/etc/default/gpsd}"
  for p in "${XX_MC_RADIO_CAT:-/dev/radio-cat}" "${XX_MC_DIGIRIG:-/dev/digirig}"; do
    if [ -e "$p" ]; then readlink -f -- "$p"; fi
  done
  if [ -f "$conf" ]; then
    for c in XX_CAT_DEV XX_PTT_DEV; do
      p="$(sed -n "s/^$c=//p" "$conf" | tail -n 1)"
      p="${p#\"}"; p="${p%\"}"; p="${p#\'}"; p="${p%\'}"
      case "$p" in /*) if [ -e "$p" ]; then readlink -f -- "$p"; fi ;; esac
    done
  fi
  if [ -f "$gps" ]; then
    v="$(sed -n 's/^DEVICES=//p' "$gps" | tail -n 1)"
    v="${v#\"}"; v="${v%\"}"
    for p in $v; do
      case "$p" in /*) if [ -e "$p" ]; then readlink -f -- "$p"; fi ;; esac
    done
  fi
}

# _mc_station_usb: one line per station port: "<USB device folder><TAB>vendor:product:serial",
# or "?<TAB><device file>" when that port cannot be traced to a USB device.
_mc_station_usb() {
  local t u
  while IFS= read -r t; do
    [ -n "$t" ] || continue
    if u="$(_mc_usb_dev "$t")"; then
      printf '%s\t%s\n' "$u" "$(_mc_usb_id "$u")"
    else
      printf '?\t%s\n' "$t"
    fi
  done <<< "$(_mc_station_direct)"
}

# _mc_same_station <USB device folder> <station lines>: rc 0 when that USB device is one of
# the station's, or cannot be told apart from one: the same vendor:product where either has
# no serial number, or both have the same one (cheap clones all report 0001).
_mc_same_station() {
  local u="$1" id dev sid
  # vendor and product are 4 hex digits each; the serial (after byte 10) may hold colons.
  id="$(_mc_usb_id "$u")"
  while IFS=$'\t' read -r dev sid; do
    if [ -z "$dev" ] || [ "$dev" = "?" ]; then continue; fi
    [ "$dev" != "$u" ] || return 0
    [ "${sid:0:9}" = "${id:0:9}" ] || continue
    if [ -z "${sid:10}" ] || [ -z "${id:10}" ] || [ "${sid:10}" = "${id:10}" ]; then return 0; fi
  done <<< "$2"
  return 1
}

# _mc_station_targets: the real device files of the station's own ports, never to be touched:
# the ports above, every port of the same USB device as one of those (by sysfs, and by the
# by-id name's serial), and every port that cannot be told apart from one (see _mc_same_station).
_mc_station_targets() {
  local p t u n d direct station
  local -a bases=()
  direct="$(_mc_station_direct)"
  [ -n "$direct" ] || return 0
  printf '%s\n' "$direct"
  station="$(_mc_station_usb)"
  d="$(_mc_byid_dir)"
  [ -d "$d" ] || return 0
  for p in "$d"/*; do
    [ -e "$p" ] || continue
    if has_line "$(readlink -f -- "$p")" "$direct"; then bases+=("$(_mc_usb_base "${p##*/}")"); fi
  done
  for p in "$d"/*; do
    [ -e "$p" ] || continue
    t="$(readlink -f -- "$p")" || continue
    n="$(_mc_usb_base "${p##*/}")"
    if [ "${#bases[@]}" -gt 0 ] && has_line "$n" "$(printf '%s\n' "${bases[@]}")"; then
      printf '%s\n' "$t"
    elif u="$(_mc_usb_dev "$t")" && _mc_same_station "$u" "$station"; then
      printf '%s\n' "$t"
    fi
  done
}

# mc_ports_unsure: rc 0 when the station's ports cannot all be told apart from a board's: a
# station port, or a port that would be offered, cannot be traced to its USB device. Then no
# port is picked by itself (the user picks one, or names it with --port).
mc_ports_unsure() {
  local station p
  station="$(_mc_station_usb)"
  [ -n "$station" ] || return 1
  has_line_prefix "?"$'\t' "$station" && return 0
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    _mc_usb_dev "$p" >/dev/null || return 0
  done <<< "$(mc_serial_ports)"
  return 1
}

# _mc_port_busy <device>: rc 0 when some program has it open (rigctld, a terminal, a modem
# manager). fuser only sees this user's programs; /dev/radio-cat is excluded separately.
_mc_port_busy() {
  command -v fuser >/dev/null 2>&1 || return 1
  fuser "$1" >/dev/null 2>&1
}

# mc_serial_ports: the /dev/serial/by-id paths a board could be on: USB serial ports that are
# not the station's (radio, interface, GPS) and that no program has open.
mc_serial_ports() {
  local d p t radio
  d="$(_mc_byid_dir)"
  [ -d "$d" ] || return 0
  radio="$(_mc_station_targets)" || radio=""
  for p in "$d"/*; do
    [ -e "$p" ] || continue
    t="$(readlink -f -- "$p")" || continue
    if [ -n "$radio" ] && has_line "$t" "$radio"; then
      log_info "Not offering $p: it belongs to the radio station (radio, interface or GPS), or is the same kind of USB adapter with nothing to tell them apart."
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
  radio="$(_mc_station_targets)" || radio=""
  if [ -n "$t" ] && [ -n "$radio" ] && has_line "$t" "$radio"; then
    mc_fail "$1 belongs to your radio station (the radio's control or keying port, its interface, or the GPS), or uses the same USB chip as one of those with nothing to tell them apart. It is never used for flashing." "Plug the MeshCore board in with its own USB cable and pick its port (see: ls -l $(_mc_byid_dir)). If the board uses the same USB chip as your radio's cable, unplug the radio's cable while you flash."
    return 1
  fi
  while IFS= read -r p; do
    [ -n "$p" ] || continue
    if [ "$p" = "$1" ] || [ "$(readlink -f -- "$p")" = "$t" ]; then return 0; fi
  done < <(mc_serial_ports)
  mc_fail "$1 is not a free USB serial port (it is missing, or another program has it open)." "Plug the board in with a USB data cable, close programs that use it, and check: ls -l $(_mc_byid_dir)"
}

# mc_dialout_ok: rc 0 when this login session may open serial ports: the radio code's own
# check (radio_session_ready) and its fix text (radio_relogin_msg).
mc_dialout_ok() {
  local db
  radio_session_ready && return 0
  db=" $(id -nG "${USER:-$(id -un)}" | tr '\n' ' ') "
  if [[ "$db" == *" dialout "* ]] && [[ "$db" == *" audio "* ]]; then
    mc_fail "This login session cannot open USB serial ports yet: you were added to the radio groups, but that only takes effect at the next login." "$(radio_relogin_msg "$XX_PREFIX meshcore flash")"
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
    line="$(printf '%s\n' "$out" | sed -n 's/^Chip is \(ESP32[^ ]*\).*/\1/p' | sed -n 1p)" || line=""
    [[ "$line" =~ ^ESP32-[A-Z][0-9]$ ]] || { [ -z "$line" ] || line=ESP32; }
  fi
  if [ -z "$line" ]; then
    mc_fail "esptool did not say which chip is on $1." "Check that the board is plugged in and try again. The details are in the log ($XX_PREFIX log)."
    return 1
  fi
  line="${line,,}"
  printf '%s\n' "${line//-/}"
}

# _mc_all_ports <board port>: every serial port there is, busy or free, station or not: each
# /dev/serial/by-id name and the real device file of every by-id name, /dev/ttyUSB* and
# /dev/ttyACM*, except the board's own device file (it may come back under the same name).
_mc_all_ports() {
  local own p d dev="${XX_MC_DEV_DIR:-/dev}"
  own="$(readlink -f -- "$1" 2>/dev/null)" || own=""
  d="$(_mc_byid_dir)"
  for p in "$d"/*; do
    [ -L "$p" ] || [ -e "$p" ] || continue
    printf '%s\n' "$p"
    p="$(readlink -f -- "$p" 2>/dev/null)" || continue
    [ "$p" = "$own" ] || printf '%s\n' "$p"
  done
  for p in "$dev"/ttyUSB* "$dev"/ttyACM*; do
    [ -e "$p" ] || continue
    p="$(readlink -f -- "$p" 2>/dev/null)" || continue
    [ "$p" = "$own" ] || printf '%s\n' "$p"
  done
}

# _mc_on_usb <path> <USB device folder>: rc 0 when <path> exists and is on that USB device.
_mc_on_usb() {
  local u
  [ -e "$1" ] || return 1
  u="$(_mc_usb_dev "$1")" || return 1
  [ "$u" = "$2" ]
}

# _mc_port_after_erase <port> <_mc_all_ports from before the erase> <the board's USB device>:
# the board's port after an erase. Boards with native USB (ESP32-S3/C3) reset and can come
# back under another /dev/serial/by-id name or tty, but always on the same physical USB port,
# so a port is accepted ONLY when it is on that same USB device:
# - the same path, once the board has dropped off USB after its reset (or, for a board that
#   never drops off, after XX_MC_SETTLE seconds, default 2);
# - after XX_MC_RETURN_WAIT seconds (default 10) also a single port that was not there before
#   the erase (by name or device file, busy or free).
# Anything else, or a port that cannot be traced, is never accepted (and never opened).
_mc_port_after_erase() {
  local port="$1" before="$2" own="$3" timeout="${XX_MC_UF2_TIMEOUT:-180}" poll="${XX_MC_POLL:-1}"
  local back="${XX_MC_RETURN_WAIT:-10}" settle="${XX_MC_SETTLE:-2}" end p list n i=0 dropped=0
  local back_tries settle_tries
  back_tries="$(awk -v b="$back" -v p="$poll" 'BEGIN { t = (p > 0) ? int(b / p + 0.999) : 1; print (t < 1) ? 1 : t }')"
  settle_tries="$(awk -v b="$settle" -v p="$poll" 'BEGIN { t = (p > 0) ? int(b / p + 0.999) : 1; print (t < 0) ? 0 : t }')"
  end=$((SECONDS + timeout + ${back%.*}))
  while :; do
    if [ ! -e "$port" ]; then
      dropped=1
    elif { [ "$dropped" = 1 ] || [ "$i" -ge "$settle_tries" ]; } && _mc_on_usb "$port" "$own"; then
      printf '%s\n' "$port"
      return 0
    fi
    if [ "$i" -ge "$back_tries" ]; then
      list=""
      while IFS= read -r p; do
        [ -n "$p" ] || continue
        if has_line "$p" "$before" || has_line "$(readlink -f -- "$p")" "$before"; then continue; fi
        _mc_on_usb "$p" "$own" || continue
        list="$list$p"$'\n'
      done <<< "$(mc_serial_ports)"
      list="${list%$'\n'}"
      n=0; [ -z "$list" ] || n="$(grep -c . <<< "$list")"
      if [ "$n" -eq 1 ]; then
        ui_note "The board came back as $list after the erase; checking it is the same board." >&2
        printf '%s\n' "$list"
        return 0
      fi
      if [ "$n" -gt 1 ] || [ "$SECONDS" -ge "$end" ]; then
        mc_fail "The board was erased, but it did not come back on its own USB port ($port), and other ports cannot be told apart from it. Nothing was written." "Unplug the other USB serial devices, then run this again without --erase and pick the board's port (--port <path>; see: ls -l $(_mc_byid_dir))."
        return 1
      fi
    fi
    i=$((i + 1))
    sleep "$poll"
  done
}

# mc_flash_esp32 <port> <file> <sha256> <erase 0|1>: check the chip, then (erase, find the
# board again and check its chip again, and) write.
mc_flash_esp32() {
  local port="$1" file="$2" sha="$3" erase="$4" tool want got before own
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
    mc_verify "$file" "$sha" || return 1
    if ! own="$(_mc_usb_dev "$port")"; then
      mc_fail "The USB device of $port cannot be traced, so the board could not be found again safely after an erase. Nothing was changed." "Run this again without --erase (the new firmware replaces the old one)."
      return 1
    fi
    before="$(_mc_all_ports "$port")"
    ui_spin "Erasing the whole board (about 30 seconds)" run_logged "$tool" --chip "$want" --port "$port" erase_flash || {
      mc_fail "Erasing the board failed." "Unplug the board, plug it back in, and run this again. The details are in the log ($XX_PREFIX log)."
      return 1
    }
    port="$(_mc_port_after_erase "$port" "$before" "$own")" || return 1
    if has_line "$(readlink -f -- "$port")" "$(_mc_station_targets)"; then
      mc_fail "After the erase, $port belongs to your radio station (radio, interface or GPS), so it was not opened. Nothing was written." "Unplug the station's other USB devices, then run this again without --erase and pick the board's port (--port <path>)."
      return 1
    fi
    got="$(mc_esp_detect "$port")" || return 1
    if [ "$got" != "$want" ]; then
      mc_fail "After the erase, the board on $port reports an $(mc_chip_label "$got") chip, not the $(mc_chip_label "$want") it had before, so it may be a different board. Nothing was written." "Unplug the other boards, then run this again without --erase and pick the board's port (--port <path>)."
      return 1
    fi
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

# mc_uf2_wait [<drives to ignore>]: print the bootloader drive once exactly one NEW one (not
# in the list given, which was mounted before) is mounted. rc 1 on time-out or when several
# new ones appear (which one is the board cannot be told).
mc_uf2_wait() {
  local timeout="${XX_MC_UF2_TIMEOUT:-180}" poll="${XX_MC_POLL:-1}" old="${1:-}" list n end
  end=$((SECONDS + timeout))
  while :; do
    list="$(mc_uf2_drives)"
    if [ -n "$old" ] && [ -n "$list" ]; then
      list="$(grep -vxF -- "$old" <<< "$list")" || list=""
    fi
    n=0; [ -z "$list" ] || n="$(grep -c . <<< "$list")"
    if [ "$n" -eq 1 ]; then printf '%s\n' "$list"; return 0; fi
    if [ "$n" -gt 1 ]; then
      mc_fail "Several bootloader drives are mounted ($(printf '%s\n' "$list" | tr '\n' ' ')), so the board cannot be told apart." "Unplug the other boards (or eject their drives) and run this again, or name the drive with --drive <folder>."
      return 1
    fi
    if [ "$SECONDS" -ge "$end" ]; then
      mc_fail "No new bootloader drive showed up within $timeout seconds." "Double-tap the board's RESET button (RP2040: hold BOOTSEL while plugging it in), wait for its drive to appear in the file manager, then run this again. Use a USB data cable; some cables only charge.${old:+ A drive that was already mounted is only used when named: --drive <folder>.}"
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
  id="$(sed -n 's/^Board-ID: *//p' "$1/INFO_UF2.TXT" | sed -n 1p | tr -d '\r')" || id=""
  model="$(sed -n 's/^Model: *//p' "$1/INFO_UF2.TXT" | sed -n 1p | tr -d '\r')" || model=""
  if [ -z "$id" ]; then
    ui_note "The drive $1 does not say which board it is${model:+ (Model: $model)}; carrying on."
    return 0
  fi
  case "$2" in
    # nRF52 bootloaders name the board, not always the chip (RAK4631: WisBlock-RAK4631-Board;
    # WisMesh Tag: WisMesh-Tag), so only a sign of another kind of chip refuses.
    nrf52)
      case "${id^^}" in
        RPI-RP2*|RP2350*|ESP32*|*-ESP32*|SAMD*|*-SAMD*|STM32*) ok=0 ;;
        *) ok=1 ;;
      esac ;;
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

# mc_flash_uf2 <family> <file> <sha256> <eraser> <eraser sha256> <drive> <ask 0|1>: wait for the
# board's bootloader drive (a NEW one: a drive that was already mounted is used only after a
# yes, or when named with --drive), copy the eraser first when given (the board wipes itself
# and restarts), then the firmware.
mc_flash_uf2() {
  local fam="$1" file="$2" sha="$3" efile="${4:-}" esha="${5:-}" drive="${6:-}" ask="${7:-0}" before
  mc_verify "$file" "$sha" || return 1
  if [ -z "$drive" ]; then
    before="$(mc_uf2_drives)"
    if [ -n "$before" ] && [ "$(grep -c . <<< "$before")" -eq 1 ]; then
      if [ "$ask" = 1 ]; then
        if ui_confirm "A bootloader drive is already there: $before. Is that the MeshCore board you want to flash?"; then
          drive="$before"
        fi
      else
        ui_note "A bootloader drive was already mounted before this started ($before). It is not used by itself: to flash that one, run this again with --drive \"$before\". Waiting for a new one."
      fi
    fi
  fi
  if [ -z "$drive" ]; then
    ui_note "$(_mc_uf2_tip "$fam")"
    ui_note "Waiting for the drive (up to ${XX_MC_UF2_TIMEOUT:-180} seconds)..."
    log_info "Waiting for a new bootloader drive."
    drive="$(mc_uf2_wait "$before")" || return 1
  fi
  mc_uf2_check "$drive" "$fam" || return 1
  if [ -n "$efile" ]; then
    ui_note "Copying MeshCore's eraser: the board wipes its memory and restarts."
    mc_uf2_copy "$drive" "$efile" "$esha" || return 1
    mc_uf2_wait_gone "$drive" || return 1
    ui_note "Wait until the wipe is done (about a minute). If the bootloader drive does not come back by itself, double-tap RESET again."
    before="$(mc_uf2_drives)"
    log_info "Waiting for a new bootloader drive."
    drive="$(mc_uf2_wait "$before")" || return 1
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
    mc_verify "$file" "$sha" || return 1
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
