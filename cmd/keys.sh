# shellcheck shell=bash
# summary: Optional keyboard setting: Caps Lock as a Hyper key (off unless you turn it on)
# Sourced by bin/dispatch (amrron keys); defines cmd_main. The work is in lib/keys.sh.

_keys_usage() {
  cat <<U
Usage: ${XX_PREFIX} keys [--hyper on|off | --status]
  (no options)    explain the Hyper key and ask whether to turn it on (or off)
  --hyper on      make Caps Lock a Hyper key (installs keyd first if needed)
  --hyper off     put Caps Lock back to normal (undoes everything --hyper on did)
  --status        show whether Caps Lock is your Hyper key

$KEYS_HYPER_LINE
Off unless you turn it on. Caps Lock then no longer types capitals (use Shift).
U
}

# _keys_ensure_keyd: install the keyd app when its program is missing.
_keys_ensure_keyd() {
  [ ! -x "$(keys_keyd_bin)" ] || return 0
  ui_note "keyd (the small program that remaps Caps Lock) is not installed yet. Installing it first (built from source; a minute or two)."
  if ! run_install keyd || [ ! -x "$(keys_keyd_bin)" ]; then
    ui_fail "keyd did not install, so Caps Lock was not changed. See: $XX_PREFIX log   Fix the cause shown there, then run: $XX_PREFIX keys --hyper on"
    return 1
  fi
}

_keys_on() {
  _keys_ensure_keyd || return 1
  log_mark_latest
  keys_hyper_on
}

_keys_off() {
  log_mark_latest
  keys_hyper_off
}

_keys_ask() {
  ui_header "Keyboard: Caps Lock as a Hyper key (optional)"
  printf '%s\n' "$KEYS_HYPER_LINE" "Caps Lock then no longer types capitals (use Shift). You can undo it any time."
  if [ "$(keys_hyper_status)" = on ]; then
    printf '\nRight now: Caps Lock IS your Hyper key.\n'
    if ui_confirm "Put Caps Lock back to normal?"; then _keys_off; else ui_note "No change."; fi
  else
    printf '\nRight now: Caps Lock is normal.\n'
    if ui_confirm "Make Caps Lock a Hyper key?"; then _keys_on; else ui_note "No change."; fi
  fi
}

cmd_main() {
  case "${1:-}" in
    "") [ $# -eq 0 ] || { _keys_usage >&2; return 2; }; _keys_ask ;;
    -h|--help) _keys_usage; return 0 ;;
    --status)
      [ $# -eq 1 ] || { _keys_usage >&2; return 2; }
      if [ "$(keys_hyper_status)" = on ]; then
        echo "Caps Lock Hyper key: on   (turn off: $XX_PREFIX keys --hyper off)"
      else
        echo "Caps Lock Hyper key: off  (turn on: $XX_PREFIX keys --hyper on)"
      fi ;;
    --hyper)
      [ $# -eq 2 ] || { _keys_usage >&2; return 2; }
      case "$2" in
        on) _keys_on ;;
        off) _keys_off ;;
        *) printf 'Unknown value for --hyper: %s (use on or off)\n' "$2" >&2; _keys_usage >&2; return 2 ;;
      esac ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; _keys_usage >&2; return 2 ;;
  esac
}
