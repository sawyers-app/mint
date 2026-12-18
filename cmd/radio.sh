# shellcheck shell=bash
# summary: Set up your radio and interface (USB names, groups, app settings)
# Sourced by bin/dispatch, which has already loaded core, ui, state, journal, identity,
# template and radio.

_radio_usage() {
  cat <<U
Usage: $XX_PREFIX radio [options]
  (no options)                      pick your radio and interface from a menu
  --profile <radio> --iface <id>    set up without menus, e.g. --profile ft-891 --iface digirig
  --rig-model <n> --cat-port <name> with --profile other: any radio Hamlib knows ('rigctl -l'),
                                    on that /dev/serial/by-id port
  --rtlsdr                          also set up an RTL-SDR USB stick (can be used alone)
  --detect                          list the USB serial devices and sound cards found
  --list                            list the radios and interfaces you can choose
  --undo                            take back every system change the radio setup made
U
}

# _radio_pick <prompt> <lines of "id<TAB>name">: print the chosen id; rc 1 on cancel.
_radio_pick() {
  local prompt="$1" id name choice
  local -a ids=() names=()
  while IFS=$'\t' read -r id name; do
    [ -n "$id" ] || continue
    ids+=("$id"); names+=("$name")
  done <<< "$2"
  choice="$(ui_choose "$prompt" "${names[@]}")" || return 1
  for id in "${!names[@]}"; do
    if [ "${names[id]}" = "$choice" ]; then printf '%s\n' "${ids[id]}"; return 0; fi
  done
  return 1
}

_radio_cancelled() {
  printf 'Nothing was changed. Run %s radio again when you are ready.\n' "$XX_PREFIX" >&2
  return 1
}

_radio_interactive() {
  local r i model="" port
  ui_header "Radio setup"
  r="$(_radio_pick "Which radio do you have?" "$(radio_list_profiles)")" || { _radio_cancelled; return 1; }
  if [ "$r" = other ] \
    && ui_confirm "Can the computer control this radio (CAT: reading and setting the frequency)? Answer y to find it in Hamlib's list of supported radios."; then
    model="$(radio_pick_rig)" || { _radio_cancelled; return 1; }
  fi
  i="$(_radio_pick "How is it connected to this computer?" "$(radio_list_ifaces "$r")")" || { _radio_cancelled; return 1; }
  if [ -n "$model" ] && [ "$(radio_iface_get "$i" CAT_USE)" != none ]; then
    port="$(radio_pick_cat_port)" || { _radio_cancelled; return 1; }
    radio_set_other "$model" "$port" || return 1
  fi
  radio_notes "$r" "$i"
  ui_confirm "Set up the $(radio_profile_get "$r" NAME) with the $(radio_iface_get "$i" NAME) now? (Your password may be asked for, to change system settings.)" \
    || { _radio_cancelled; return 1; }
  log_mark_latest
  radio_apply "$r" "$i" || return 1
  if ui_confirm "Do you also have an RTL-SDR USB stick (a small receive-only SDR dongle)?"; then
    radio_sdr_apply rtlsdr || return 1
  fi
  if [ -n "$(gps_time_devices)" ] && ! gps_time_is_set \
    && ui_confirm "A GPS is plugged in. Use it to keep this computer's clock right? FT8 and JS8 need the clock within 1 second, and without internet nothing else sets it."; then
    # The radio is already set up: a GPS problem must not undo that or skip the radio check.
    gps_time_apply || ui_note "The radio is set up; GPS time was not turned on (see above). Try again later with: $XX_PREFIX grid --gps-time"
  fi
  if ! radio_session_ready; then
    ui_note "$(radio_relogin_msg "$XX_PREFIX test")"
  elif ui_confirm "Run a quick radio check now ($XX_PREFIX test)?"; then
    "$XX_REPO_DIR/bin/dispatch" test || return 1
  else
    ui_note "You can check the radio any time with: $XX_PREFIX test"
  fi
}

cmd_main() {
  local profile="" iface="" rtlsdr=0 action="" model="" port=""
  while [ $# -gt 0 ]; do
    case "$1" in
      --profile|--iface|--rig-model|--cat-port)
        [ $# -ge 2 ] || { printf '%s needs a value.\n' "$1" >&2; _radio_usage >&2; return 2; }
        case "$1" in
          --profile) profile="$2" ;;
          --iface) iface="$2" ;;
          --rig-model) model="$2" ;;
          *) port="$2" ;;
        esac
        shift ;;
      --rtlsdr) rtlsdr=1 ;;
      --undo|--detect|--list) action="${1#--}" ;;
      -h|--help) _radio_usage; return 0 ;;
      *) printf 'Unknown option: %s\n' "$1" >&2; _radio_usage >&2; return 2 ;;
    esac
    shift
  done
  case "$action" in
    undo)
      log_mark_latest
      journal_undo radio || return 1
      ui_ok "The radio setup's system changes were taken back (udev rules, including SDR++'s receiver rules, RTL-SDR setting, groups)."
      ui_note "Your choices in radio.conf were kept, so the apps' settings still point at the old device names (/dev/radio-cat, /dev/digirig), which no longer exist. Run '$XX_PREFIX radio' to set the radio up again (that also puts SDR++'s receiver rules back). Log out and back in for group changes to take effect."
      return 0 ;;
    detect) radio_detect_devices; return 0 ;;
    list)
      printf 'Radios (--profile):\n'
      radio_list_profiles | sed 's/^/  /'
      printf 'Interfaces (--iface):\n'
      local f id
      for f in "$XX_REPO_DIR"/radios/iface-*.conf; do
        id="${f##*/iface-}"; id="${id%.conf}"
        printf '  %s\t%s\n' "$id" "$(radio_iface_get "$id" NAME)"
      done
      return 0 ;;
  esac
  if [ -n "$model" ] || [ -n "$port" ]; then
    if [ "$profile" != other ] || [ -z "$model" ] || [ -z "$port" ]; then
      printf 'Use --rig-model and --cat-port together, with --profile other (e.g. --profile other --iface digirig --rig-model 1020 --cat-port <name from ls /dev/serial/by-id>).\n' >&2
      return 2
    fi
  fi
  if [ -n "$profile" ] || [ -n "$iface" ]; then
    if [ -z "$profile" ] || [ -z "$iface" ]; then printf 'Give both --profile and --iface (see: %s radio --list).\n' "$XX_PREFIX" >&2; return 2; fi
    if [ -n "$model" ]; then radio_set_other "$model" "$port" || return 1; fi
    radio_notes "$profile" "$iface"
    log_mark_latest
    radio_apply "$profile" "$iface" || return 1
    if [ "$rtlsdr" = 1 ]; then radio_sdr_apply rtlsdr || return 1; fi
    if radio_session_ready; then
      ui_note "Check the radio with: $XX_PREFIX test"
    else
      ui_note "$(radio_relogin_msg "$XX_PREFIX test")"
    fi
    return 0
  fi
  if [ "$rtlsdr" = 1 ]; then
    log_mark_latest
    radio_sdr_apply rtlsdr
    return
  fi
  _radio_interactive
}
