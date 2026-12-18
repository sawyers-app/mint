# shellcheck shell=bash
# summary: show or set your Maidenhead grid square, or read it from a GPS
# amrron grid: sourced by bin/dispatch.

_grid_usage() {
  cat <<U
Usage: ${XX_PREFIX} grid [<grid> | --gps]
  (no options)   show your saved grid
  <grid>         save it, e.g. CN87 or CN87up
  --gps          read your position from gpsd (gpspipe) and offer to save it
U
}

# _grid_save <grid>: store it in user.conf, then refresh the app configs.
_grid_save() {
  id_load
  XX_GRID="$1"
  id_save || return 1
  ui_ok "Saved your grid: $1"
  if declare -F template_render_all >/dev/null; then template_render_all; fi
}

cmd_main() {
  local g fix lat lon rc=0
  # shellcheck source=/dev/null
  declare -F grid_from_latlon >/dev/null || source "$XX_REPO_DIR/lib/modes.sh"
  # shellcheck source=/dev/null
  declare -F template_render_all >/dev/null || source "$XX_REPO_DIR/lib/template.sh"
  if [ $# -gt 1 ]; then
    printf 'Too many arguments: %s\n' "$*" >&2
    _grid_usage >&2
    return 2
  fi
  case "${1:-}" in
    "")
      id_load
      printf 'Grid: %s\n' "${XX_GRID:-(not set)}"
      ;;
    -h|--help) _grid_usage ;;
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
        _grid_save "$g"
      else
        ui_note "Not saved. Save it later with: $XX_PREFIX grid $g"
      fi
      ;;
    *)
      if ! g="$(id_valid_grid "$1")"; then
        printf 'Error: "%s" is not a grid square. Use 4 or 6 characters such as CN87 or CN87up.\n' "$1" >&2
        return 2
      fi
      _grid_save "$g"
      ;;
  esac
}
