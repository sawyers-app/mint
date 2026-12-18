# shellcheck shell=bash
# summary: Switch the radio mode (Winlink, JS8Call, FT8, Tri-Mode, APRS...) and start what it needs
# amrron mode: sourced by bin/dispatch.

_mode_usage() {
  cat <<U
Usage: ${XX_PREFIX} mode [<name> | status | off | gui]
  <name>   switch to that mode (stops the previous one first)
  status   show the active mode and its services (default)
  off      stop the active mode (also: stop)
  gui      open ARDOP's own screen in your web browser (while an ARDOP mode runs)
Modes: ${MODE_ORDER[*]}
  trimode  Tri-Mode: ARDOP (for ARIM/gARIM), fldigi and JS8Call at the same time
U
}

cmd_main() {
  if [ $# -gt 1 ]; then
    printf 'Too many arguments: %s\n' "$*" >&2
    _mode_usage >&2
    return 2
  fi
  case "${1:-status}" in
    status) mode_status ;;
    off|stop) log_mark_latest; mode_off ;;
    gui) mode_gui ;;
    -h|--help) _mode_usage ;;
    *)
      if ! mode_valid "$1"; then
        printf "Unknown mode: %s\n" "$1" >&2
        _mode_usage >&2
        return 2
      fi
      log_mark_latest
      mode_start "$1"
      ;;
  esac
}
