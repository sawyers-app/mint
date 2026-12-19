# shellcheck shell=bash
# summary: Show or set your Maidenhead grid square, or read it from a GPS
# amrron grid: sourced by bin/dispatch.

_grid_usage() {
  cat <<U
Usage: ${XX_PREFIX} grid [<grid> | --clear | --gps | --gps-time [<port>] | --gps-time-off]
  (no options)     show your saved grid
  <grid>           save it, e.g. CN87 or CN87up
  --clear          forget the saved grid (the apps are written without one)
  --gps            read your position from gpsd (gpspipe) and offer to save it
  --gps-time       keep this computer's clock right from the GPS (for FT8/JS8 without internet);
                   <port> is its name in /dev/serial/by-id, if it is not found by itself
  --gps-time-off   stop that and put gpsd and chrony back as they were
U
}

# _grid_save <grid|"">: store it in user.conf ("" clears it), then refresh the app configs.
_grid_save() {
  id_load
  XX_GRID="$1"
  id_save || return 1
  if [ -n "$1" ]; then ui_ok "Saved your grid: $1"; else ui_ok "Cleared your grid."; id_nogrid_note; fi
  if declare -F template_render_all >/dev/null; then template_render_all || return 1; fi
}

# _grid_offer_time: after a GPS position, offer GPS time sync when a GPS shows up in
# /dev/serial/by-id (opt-in: never under XX_YES; otherwise just a tip).
_grid_offer_time() {
  gps_time_is_set && return 0
  if [ "${XX_YES:-}" = 1 ] || [ -z "$(gps_time_devices)" ]; then
    ui_note "Tip: to keep this computer's clock right from the GPS (FT8 and JS8 need it within 1 second, even without internet), run: $XX_PREFIX grid --gps-time"
    return 0
  fi
  if ui_confirm "Also use this GPS to keep the computer's clock right? FT8 and JS8 need the clock within 1 second, and without internet nothing else sets it. (Your password may be asked for.)"; then
    log_mark_latest
    gps_time_apply
  else
    ui_note "Clock left as it is. Turn GPS time on later with: $XX_PREFIX grid --gps-time"
  fi
}

cmd_main() {
  local g fix lat lon rc=0
  if [ $# -gt 1 ] && ! { [ "$1" = --gps-time ] && [ $# -eq 2 ]; }; then
    printf 'Too many arguments: %s\n' "$*" >&2
    _grid_usage >&2
    return 2
  fi
  case "${1:-}" in
    "")
      id_load
      printf 'Grid: %s\n' "${XX_GRID:-(not set)}"
      if [ -z "${XX_GRID:-}" ]; then
        ui_note "Set it with: $XX_PREFIX grid CN87 (your own grid square), or from a GPS: $XX_PREFIX grid --gps"
      fi
      ;;
    -h|--help) _grid_usage ;;
    --clear) _grid_save "" ;;
    --gps)
      fix="$(gps_fix)" || rc=$?
      if [ "$rc" -eq 1 ]; then
        ui_fail "no GPS fix — go near a window and try again: $XX_PREFIX grid --gps"
        return 1
      fi
      [ "$rc" -eq 0 ] || return 1
      read -r lat lon <<< "$fix"
      g="$(grid_from_latlon "$lat" "$lon")" || return 1
      printf 'GPS position %s, %s is grid %s\n' "$lat" "$lon" "$g"
      if [ "${XX_YES:-}" = 1 ] || ui_confirm "Save $g as your grid?"; then
        _grid_save "$g" || return 1
      else
        ui_note "Not saved. Save it later with: $XX_PREFIX grid $g"
      fi
      _grid_offer_time
      ;;
    --gps-time) log_mark_latest; gps_time_apply "${2:-}" ;;
    --gps-time-off) log_mark_latest; gps_time_off ;;
    *)
      if ! g="$(id_valid_grid "$1")"; then
        printf 'Error: "%s" is not a grid square. Use 4 or 6 characters such as CN87 or CN87up.\n' "$1" >&2
        return 2
      fi
      _grid_save "$g"
      ;;
  esac
}
