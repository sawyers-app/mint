#!/usr/bin/env bash
# Status fields for the on-desktop Conky panel.
# Usage: amrron-status.sh <call|grid|mode|rig|radio|ip|battery>
# Fast and offline: only reads small local files, never needs sudo or a network.
# Config files are parsed line by line, never sourced.
# Test overrides: XX_CONFIG_DIR, XX_STATE_DIR, XX_DEV_DIR (default /dev),
# XX_ON_BATTERY (1/0), XX_POWER_SUPPLY_DIR (default /sys/class/power_supply).
set -Eeuo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# kv <file> <key>: print the last KEY=VALUE value, return 1 if missing.
kv() {
  local line val="" found=1
  [ -f "$1" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    if [ "${line%%=*}" = "$2" ] && [[ "$line" == *=* ]]; then val="${line#*=}"; found=0; fi
  done < "$1"
  [ "$found" -eq 0 ] || return 1
  printf '%s\n' "$val"
}

if [ -z "${XX_CONFIG_DIR:-}" ] || [ -z "${XX_STATE_DIR:-}" ]; then
  name=""
  # lib/brand.sh is the one place the name lives; read it as text.
  if [ -f "$here/../../lib/brand.sh" ]; then
    while IFS= read -r line; do
      case "$line" in 'export XX_NAME="'*'"') name="${line#export XX_NAME=\"}"; name="${name%\"}" ;; esac
    done < "$here/../../lib/brand.sh"
  fi
  name="${name:-radio-setup}"
  XX_CONFIG_DIR="${XX_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/$name}"
  XX_STATE_DIR="${XX_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/$name}"
fi

field="${1:-}"
case "$field" in
  call)
    kv "$XX_CONFIG_DIR/user.conf" XX_CALL || printf 'no callsign: run amrron user\n' ;;
  grid)
    kv "$XX_CONFIG_DIR/user.conf" XX_GRID || printf 'no grid: run amrron user\n' ;;
  mode)
    m=""
    if [ -f "$XX_STATE_DIR/mode" ]; then IFS= read -r m < "$XX_STATE_DIR/mode" || [ -n "$m" ]; fi
    printf '%s\n' "${m:-idle}" ;;
  rig)
    kv "$XX_CONFIG_DIR/radio.conf" XX_RIG_NAME || printf 'not set: run amrron radio\n' ;;
  radio)
    dev="${XX_DEV_DIR:-/dev}"
    if [ -e "$dev/radio-cat" ] || [ -e "$dev/digirig" ]; then printf 'connected\n'; else printf 'not connected\n'; fi ;;
  ip)
    ips=""
    if ips="$(hostname -I 2>/dev/null)" && [ -n "${ips// /}" ]; then
      set -- $ips   # first address only; word splitting is the point
      printf '%s\n' "$1"
    else
      printf 'offline\n'
    fi ;;
  battery)
    onbat=0 cap=""
    if [ -n "${XX_ON_BATTERY:-}" ]; then
      [ "$XX_ON_BATTERY" != 1 ] || onbat=1
    else
      for d in "${XX_POWER_SUPPLY_DIR:-/sys/class/power_supply}"/*/; do
        [ -r "${d}type" ] && [ -r "${d}status" ] || continue
        read -r t < "${d}type" || continue
        [ "$t" = Battery ] || continue
        if [ -r "${d}scope" ] && read -r s < "${d}scope" && [ "$s" = Device ]; then continue; fi
        read -r st < "${d}status" || continue
        if [ -r "${d}capacity" ]; then read -r cap < "${d}capacity" || cap=""; fi
        if [ "$st" = Discharging ]; then onbat=1; break; fi
      done
    fi
    if [ "$onbat" = 1 ]; then printf 'Battery %s%%\n' "${cap:-?}"; else printf 'AC\n'; fi ;;
  *)
    printf 'Usage: amrron-status.sh call|grid|mode|rig|radio|ip|battery\n' >&2
    exit 2 ;;
esac
