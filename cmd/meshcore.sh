# shellcheck shell=bash
# summary: Put MeshCore firmware on a LoRa board (Companion or Repeater), online or offline
#
# amrron meshcore: flash MeshCore (https://meshcore.io) onto any board MeshCore publishes
# firmware for, as a Companion (Bluetooth or USB) or a Repeater. Room servers are not offered.
# Sourced by bin/dispatch. The firmware list is config/meshcore/firmware.tsv (pinned by sha256,
# downloaded only from MeshCore's GitHub releases); the work is in lib/meshcore.sh.

# shellcheck source=lib/meshcore.sh
source "$XX_REPO_DIR/lib/meshcore.sh"

_meshcore_usage() {
  cat <<U
Usage: ${XX_PREFIX} meshcore [flash] [options]     put MeshCore on a board (asks step by step)
       ${XX_PREFIX} meshcore download --all          save every firmware file for offline use
       ${XX_PREFIX} meshcore download --board <name> --role <role>
       ${XX_PREFIX} meshcore list                    the boards and what each can be

MeshCore is off-grid text messaging over LoRa radios that relay for each other.
Roles (pick one per board):
  companion-ble   Companion, Bluetooth: your phone's MeshCore app connects to it
                  (PIN 123456, or the one on its screen)
  companion-usb   Companion, USB: a computer or phone talks to it over a USB cable
  repeater        Repeater: sits up high and relays messages for everyone; no app connects to it

Options for flash:
  --board <name>  the board, as '${XX_PREFIX} meshcore list' shows it (case and _ do not matter)
  --role <role>   companion-ble, companion-usb or repeater
  --port <path>   ESP32 boards: the USB serial port, e.g. /dev/serial/by-id/usb-Espressif...
  --drive <dir>   nRF52/RP2040 boards: the bootloader drive, if it is not found by itself
  --erase         wipe the board completely first (recommended when it ran Meshtastic or
                  other firmware before; settings and contacts are lost)
With --board and --role nothing is asked: --erase is only done when you give it.

How each kind of board is flashed:
  ESP32 (Heltec V3/V4, T-Beam, T-Deck, Xiao S3/C3, Station G2...): over its USB port with
    esptool. Most switch into flashing mode by themselves. If it cannot connect: hold BOOT,
    press and let go of RESET, let go of BOOT, and run it again.
  nRF52 (RAK4631, T-Echo, T1000-E, Heltec T114, ProMicro...): double-tap the RESET button;
    a drive appears and the firmware is copied onto it. Do that when the command says so:
    a drive that was already there is only used if you say yes (or name it with --drive).
  RP2040 (Pico W, Pico 2 W, RAK11310, Xiao RP2040...): hold BOOTSEL while plugging it in;
    the RPI-RP2 drive appears and the firmware is copied onto it.
  STM32 (Wio-E5, RAK3172, Nucleo-WL55...): through an ST-Link programmer (wired to SWDIO,
    SWCLK, GND and 3.3V; a Nucleo has one built in) with st-flash.

Use a USB data cable (some cables only charge). Your radio's control (CAT) port is never used.
Every file is checked against its pinned checksum before it is written.
Offline: 'download --all' saves everything (a few hundred MB) under
  ${XX_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/$XX_NAME}/meshcore/<version>/; flashing uses those copies first.
U
}

MC_ASK=1

# _mc_pick_board: type part of the name, then pick. Prints the board; rc 1 cancelled.
_mc_pick_board() {
  local list q b choice
  local -a boards=() hits=()
  list="$(mc_boards)" || return 1
  mapfile -t boards <<< "$list"
  if _ui_use_gum; then
    _ui_gum_run choice filter --header "Which board do you have? Type part of its name to search (Esc cancels)." \
      --placeholder "for example Heltec V3, RAK 4631 or T-Echo" < <(printf '%s\n' "${boards[@]}") || return 1
    printf '%s\n' "$choice"
    return 0
  fi
  while :; do
    q="$(ui_input "Type part of your board's name, for example Heltec, RAK or T-Echo (Enter alone lists them all)")" || return 1
    hits=()
    for b in "${boards[@]}"; do
      if [[ "$(_mc_norm "$b")" == *"$(_mc_norm "$q")"* ]]; then hits+=("$b"); fi
    done
    case "${#hits[@]}" in
      0) printf 'No board matches "%s". Try a shorter part of the name. (%s meshcore list shows them all.)\n' "$q" "$XX_PREFIX" >&2 ;;
      1) ui_note "Board: ${hits[0]}" >&2; printf '%s\n' "${hits[0]}"; return 0 ;;
      *) ui_choose "Which one is your board?" "${hits[@]}"; return ;;
    esac
  done
}

# _mc_pick_role <board>: prints the role; rc 1 cancelled.
_mc_pick_role() {
  local r pick
  local -a roles=() labels=()
  mapfile -t roles < <(mc_roles "$1")
  if [ "${#roles[@]}" -eq 1 ]; then
    ui_note "$1 has one kind of MeshCore firmware: $(mc_role_label "${roles[0]}")" >&2
    printf '%s\n' "${roles[0]}"
    return 0
  fi
  for r in "${roles[@]}"; do labels+=("$(mc_role_label "$r")"); done
  pick="$(ui_choose "What should this board be?" "${labels[@]}")" || return 1
  for r in "${roles[@]}"; do
    [ "$(mc_role_label "$r")" != "$pick" ] || { printf '%s\n' "$r"; return 0; }
  done
  return 1
}

# _mc_pick_port: the board's USB serial port; prints it. A port is picked by itself only when
# it is the one free port and every station port could be traced to its USB device.
_mc_pick_port() {
  local unsure=0
  local -a ports=()
  mapfile -t ports < <(mc_serial_ports)
  if [ "${#ports[@]}" -gt 0 ] && mc_ports_unsure; then unsure=1; fi
  if [ "${#ports[@]}" -eq 0 ]; then
    mc_fail "No USB serial port for a board was found (your radio's port is never used)." "Plug the board in with a USB data cable, wait 5 seconds, check with: ls -l $(_mc_byid_dir)   then run this again. If the board uses the same USB chip as your radio's cable, unplug the radio's cable while you flash."
    return 1
  fi
  if [ "${#ports[@]}" -eq 1 ] && [ "$unsure" = 0 ]; then
    ui_note "Using the board on ${ports[0]}" >&2
    printf '%s\n' "${ports[0]}"
    return 0
  fi
  if [ "$MC_ASK" = 0 ]; then
    if [ "$unsure" = 1 ]; then
      mc_fail "Your radio's port could not be traced to its USB device, so no port is picked by itself (free ports: ${ports[*]})." "Say which port is the MeshCore board with --port <path> (see: ls -l $(_mc_byid_dir))."
    else
      mc_fail "More than one USB serial port could be the board: ${ports[*]}" "Say which with --port <path>, or unplug the others."
    fi
    return 1
  fi
  [ "$unsure" = 0 ] || ui_note "Your radio's port could not be traced to its USB device, so please say which port is the MeshCore board." >&2
  ui_choose "Which USB port is the MeshCore board? (If unsure, unplug it, run this again and see which one is gone.)" "${ports[@]}"
}

# _mc_next_steps <role> <port>
_mc_next_steps() {
  case "$1" in
    companion-ble) ui_note "Next: open the MeshCore app on your phone and connect to the board over Bluetooth. The PIN is 123456 unless the board's screen shows another." ;;
    companion-usb) ui_note "Next: connect a MeshCore client (app, web client or meshcore-cli) to the board over USB." ;;
    repeater) ui_note "Next: set the repeater up over USB: the Console at https://flasher.meshcore.io, or a serial terminal at 115200 baud (e.g. picocom -b 115200 ${2:-<port>}). First set your region's frequency (set freq ...), a name and an admin password. Commands: https://docs.meshcore.io/cli_commands" ;;
  esac
}

_mc_list() {
  local rows ver b roles fam
  rows="$(mc_rows)" || return 1
  ver="$(mc_version)" || ver="?"
  printf 'MeshCore %s firmware. companion-ble = phone app over Bluetooth, companion-usb = over USB, repeater = relays for everyone.\n\n' "$ver"
  printf '%-44s %-7s %s\n' "Board" "Chip" "Roles"
  while IFS= read -r b; do
    [ -n "$b" ] || continue
    fam="$(XX_MC_B="$b" awk -F'\t' '$1 == ENVIRON["XX_MC_B"] { print $3; exit }' <<< "$rows")"
    roles="$(XX_MC_B="$b" awk -F'\t' '$1 == ENVIRON["XX_MC_B"] && $2 != "erase" { printf "%s%s", s, $2; s = ", " }' <<< "$rows")"
    printf '%-44s %-7s %s\n' "$b" "$(mc_family_label "$fam")" "$roles"
  done < <(mc_boards)
}

# _mc_fetch_row <row>: download/verify one row; prints the saved path.
_mc_fetch_row() {
  local file url sha
  IFS=$'\t' read -r _ _ _ file url sha <<< "$1"
  mc_fetch "$file" "$url" "$sha"
}

_mc_download() {
  local all="$1" board="$2" role="$3" rows r n=0 bad=0 erow
  if [ "$all" = 1 ]; then
    rows="$(mc_rows)" || return 1
  else
    if [ -z "$board" ] || [ -z "$role" ]; then
      printf 'Say what to save: %s meshcore download --all   or   --board <name> --role <role>\n' "$XX_PREFIX" >&2
      return 2
    fi
    if [[ " $MC_ROLES " != *" $role "* ]] || ! rows="$(mc_row "$board" "$role")"; then
      printf '%s has no "%s" firmware. It has: %s\n' "$board" "$role" "$(mc_roles "$board" | tr '\n' ' ')" >&2
      return 2
    fi
    erow="$(mc_row "$board" erase)" || erow=""
    [ -z "$erow" ] || rows+=$'\n'"$erow"
  fi
  # Boards share erasers: each file once.
  rows="$(awk -F'\t' 'NF && !seen[$5]++' <<< "$rows")"
  log_mark_latest
  ui_note "Saving MeshCore firmware for offline use (each file is checked against its pinned checksum)."
  while IFS= read -r r; do
    [ -n "$r" ] || continue
    if _mc_fetch_row "$r" >/dev/null; then n=$((n + 1)); else bad=$((bad + 1)); fi
  done <<< "$rows"
  if [ "$bad" -gt 0 ]; then
    ui_fail "$bad file(s) could not be saved; $n were. Run the same command again to retry."
    return 1
  fi
  ui_ok "Saved $n file(s) under $XX_STATE_DIR/meshcore/. Flashing now works without internet."
}

# _mc_ensure_tools <family>: ESP32 boards need esptool and STM32 boards st-flash (both come
# with the hidden "meshcore-tools" app). When one is missing, install it (after a yes when
# a person is answering). rc 1 = not installed.
_mc_ensure_tools() {
  local have=1
  case "$1" in
    esp32) command -v esptool >/dev/null 2>&1 || command -v esptool.py >/dev/null 2>&1 || have=0 ;;
    stm32) command -v st-flash >/dev/null 2>&1 || have=0 ;;
  esac
  [ "$have" = 0 ] || return 0
  ui_note "The MeshCore flashing tools are not installed yet."
  if [ "$MC_ASK" = 1 ] && ! ui_confirm "Install them now?" --default-yes; then
    mc_fail "The flashing tools are needed to flash this board, so nothing was changed." "Run: $XX_PREFIX setup --only meshcore-tools"
    return 1
  fi
  if ! run_install meshcore-tools; then
    mc_fail "The MeshCore flashing tools did not install (see above)." "Run: $XX_PREFIX setup --only meshcore-tools"
    return 1
  fi
}

# _mc_flash <board> <role> <port> <drive> <erase 0|1|ask>
_mc_flash() {
  local board="$1" role="$2" port="$3" drive="$4" erase="$5" row fam file url sha
  local erow="" efile="" eurl="" esha="" path epath="" can_erase=1 target
  local -a roles=()
  if [ -n "$board" ]; then
    if ! board="$(mc_board_name "$1")"; then
      mc_rows >/dev/null || return 1
      printf 'There is no MeshCore firmware for a board called "%s". See the names with: %s meshcore list\n' "$1" "$XX_PREFIX" >&2
      return 2
    fi
  else
    board="$(_mc_pick_board)" || { ui_skip "Nothing was changed."; return 0; }
  fi
  mapfile -t roles < <(mc_roles "$board")
  if [ -n "$role" ]; then
    if [[ " $MC_ROLES " != *" $role "* ]]; then
      printf 'Unknown role "%s". Roles: %s\n' "$role" "${MC_ROLES// /, }" >&2
      return 2
    fi
    if [[ " ${roles[*]} " != *" $role "* ]]; then
      printf '%s has no %s firmware. It has: %s\n' "$board" "$role" "${roles[*]}" >&2
      return 2
    fi
  else
    role="$(_mc_pick_role "$board")" || { ui_skip "Nothing was changed."; return 0; }
  fi
  row="$(mc_row "$board" "$role")" || return 1
  IFS=$'\t' read -r _ _ fam file url sha <<< "$row"
  erow="$(mc_row "$board" erase)" || erow=""
  case "$fam" in
    rp2040) can_erase=0 ;;
    nrf52) [ -n "$erow" ] || can_erase=0 ;;
  esac
  if [ "$erase" = ask ]; then
    erase=0
    if [ "$can_erase" = 1 ] && ui_confirm "Wipe the board completely first? Say yes if it ran Meshtastic or other firmware before (its settings and contacts are lost)."; then
      erase=1
    fi
  fi
  if [ "$erase" = 1 ] && [ "$can_erase" = 0 ]; then
    if [ "$fam" = nrf52 ]; then
      mc_fail "MeshCore lists no eraser for $board. Nothing was changed." "Use the 'Erase Flash' button at https://flasher.meshcore.io in Chrome or Edge if it offers one for this board, then run this again without --erase."
    else
      mc_fail "MeshCore publishes no eraser for $(mc_family_label "$fam") boards. Nothing was changed." "Run this again without --erase (the new firmware replaces the old one)."
    fi
    return 1
  fi
  if [ "$fam" = esp32 ]; then
    mc_dialout_ok || return 1
    mc_modemmanager_note
    if [ -n "$port" ]; then
      mc_port_check "$port" || return 1
    else
      port="$(_mc_pick_port)" || return 1
    fi
  elif [ -n "$port" ]; then
    printf '%s\n' "--port is only for ESP32 boards; $board is $(mc_family_label "$fam") (use --drive for its bootloader drive)." >&2
    return 2
  fi
  if [ -n "$drive" ] && { [ "$fam" = esp32 ] || [ "$fam" = stm32 ]; }; then
    printf '%s\n' "--drive is only for nRF52 and RP2040 boards; $board is $(mc_family_label "$fam")." >&2
    return 2
  fi
  [ -z "$drive" ] || [ -d "$drive" ] || { mc_fail "The drive folder $drive does not exist." "$(_mc_uf2_tip "$fam")"; return 1; }
  _mc_ensure_tools "$fam" || return 1
  log_mark_latest
  path="$(mc_fetch "$file" "$url" "$sha")" || return 1
  if [ "$erase" = 1 ] && [ "$fam" = nrf52 ]; then
    IFS=$'\t' read -r _ _ _ efile eurl esha <<< "$erow"
    epath="$(mc_fetch "$efile" "$eurl" "$esha")" || return 1
  fi
  case "$fam" in
    esp32) target="on $port" ;;
    stm32) target="through an ST-Link" ;;
    *) target="through its bootloader drive" ;;
  esac
  if [ "$MC_ASK" = 1 ]; then
    [ "$fam" != stm32 ] || mc_stm32_tip
    if ! ui_confirm "Flash $board as $(mc_role_label "$role") $target$([ "$erase" = 1 ] && printf ', wiping it first')?" --default-yes; then
      ui_skip "Nothing was changed."
      return 0
    fi
  elif [ "$fam" = stm32 ]; then
    mc_stm32_tip
  fi
  case "$fam" in
    esp32) mc_flash_esp32 "$port" "$path" "$sha" "$erase" || return 1 ;;
    nrf52|rp2040) mc_flash_uf2 "$fam" "$path" "$sha" "$epath" "$esha" "$drive" "$MC_ASK" || return 1 ;;
    stm32) mc_flash_stm32 "$path" "$sha" "$erase" || return 1 ;;
  esac
  ui_ok "MeshCore $(mc_version) is on the $board as $(mc_role_label "$role")."
  _mc_next_steps "$role" "$port"
}

cmd_main() {
  local sub=flash board="" role="" port="" drive="" erase=ask all=0
  case "${1:-}" in
    -h|--help) _meshcore_usage; return 0 ;;
    flash|download|list) sub="$1"; shift ;;
    ""|-*) ;;
    *) printf 'Unknown command: %s meshcore %s\n' "$XX_PREFIX" "$1" >&2; _meshcore_usage >&2; return 2 ;;
  esac
  while [ $# -gt 0 ]; do
    case "$1" in
      -h|--help) _meshcore_usage; return 0 ;;
      --board|--role|--port|--drive)
        if [ $# -lt 2 ] || [ -z "$2" ]; then
          printf '%s needs a value. See: %s meshcore --help\n' "$1" "$XX_PREFIX" >&2
          return 2
        fi
        case "$1" in
          --board) board="$2" ;;
          --role) role="$2" ;;
          --port) port="$2" ;;
          --drive) drive="$2" ;;
        esac
        shift ;;
      --erase) erase=1 ;;
      --all) all=1 ;;
      *) printf 'Unknown option: %s\n' "$1" >&2; _meshcore_usage >&2; return 2 ;;
    esac
    shift
  done
  if [ "$(id -u)" = 0 ]; then
    log_error "Run this as your normal user, not root or with sudo: flashing needs no sudo."
    return 1
  fi
  mc_rows >/dev/null || return 1
  case "$sub" in
    list) _mc_list ;;
    download)
      if [ -n "$board" ]; then
        board="$(mc_board_name "$board")" || { printf 'There is no MeshCore firmware for a board called "%s". See: %s meshcore list\n' "$board" "$XX_PREFIX" >&2; return 2; }
      fi
      _mc_download "$all" "$board" "$role" ;;
    flash)
      [ "$all" = 0 ] || { printf '%s\n' "--all only goes with download." >&2; return 2; }
      if [ -n "$board" ] && [ -n "$role" ]; then MC_ASK=0; [ "$erase" = 1 ] || erase=0; fi
      _mc_flash "$board" "$role" "$port" "$drive" "$erase" ;;
  esac
}
