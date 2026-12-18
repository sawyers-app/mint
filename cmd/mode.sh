# shellcheck shell=bash
# summary: switch the radio mode (Winlink, JS8Call, FT8, APRS...) and start what it needs
# amrron mode: sourced by bin/dispatch.

_mode_usage() {
  cat <<U
Usage: ${XX_PREFIX} mode [<name> | status | off]
  <name>   switch to that mode (stops the previous one first)
  status   show the active mode and its services (default)
  off      stop the active mode (also: stop)
Modes: ${MODE_ORDER[*]}
U
}

cmd_main() {
  # shellcheck source=/dev/null
  declare -F mode_start >/dev/null || source "$XX_REPO_DIR/lib/modes.sh"
  # shellcheck source=/dev/null
  declare -F template_render >/dev/null || source "$XX_REPO_DIR/lib/template.sh"
  if [ $# -gt 1 ]; then
    printf 'Too many arguments: %s\n' "$*" >&2
    _mode_usage >&2
    return 2
  fi
  case "${1:-status}" in
    status) mode_status ;;
    off|stop) log_mark_latest; mode_off ;;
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
