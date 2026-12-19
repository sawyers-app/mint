#!/usr/bin/env bash
# Status fields for the on-desktop Conky panel.
# Usage: amrron-status.sh <call|grid|mode|rig|radio|ip|battery|amcon|nextnet|netwhen|temp|wifi|update>
# Fast and offline: only reads small local files, never needs sudo or a network.
# (The AmCON level is fetched by amrron-amcon-fetch.sh from a systemd --user timer;
# this only reads its cache file.)
# Config files are parsed line by line, never sourced. Conky shows our output as
# plain text (execi, never execpi), and text from outside (net names, Wi-Fi names)
# is stripped of control characters and shortened as well.
# Test overrides: XX_CONFIG_DIR, XX_STATE_DIR, XX_DEV_DIR (default /dev),
# XX_ON_BATTERY (1/0), XX_POWER_SUPPLY_DIR (default /sys/class/power_supply),
# XX_NOW (epoch seconds), XX_HWMON_DIR (/sys/class/hwmon), XX_THERMAL_DIR
# (/sys/class/thermal), XX_PROC_NET_WIRELESS (/proc/net/wireless).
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
  name="${name:-amrron}"
  XX_CONFIG_DIR="${XX_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/$name}"
  XX_STATE_DIR="${XX_STATE_DIR:-${XDG_STATE_HOME:-$HOME/.local/state}/$name}"
fi

# plain <max> <text>: printable characters only, at most <max> of them.
plain() {
  local t
  t="$(printf '%s' "$2" | LC_ALL=C tr -d '\000-\037\177')"
  printf '%s\n' "${t:0:$1}"
}

# ago <seconds>: 12m / 5h / 3d.
ago() {
  if [ "$1" -lt 3600 ]; then printf '%dm' $(($1 / 60))
  elif [ "$1" -lt 86400 ]; then printf '%dh' $(($1 / 3600))
  else printf '%dd' $(($1 / 86400)); fi
}

# ---- next net ----
# Adapted from AmRRON's amrron-nextnet (AmRRON-Setup-Script.sh v1.12,
# https://gitlab.com/amrron/setup-scripts, GPL-3.0, by the AmRRON team), with thanks.
# Same nets.conf format. Changes: months are counted from the 1st (theirs used
# "date -d '1 month'", which skips a month from the 29th-31st), in the net's own time
# zone, and four of them are scanned (a 5th-weekday net can be three months away);
# times, zones and weekdays are checked; and it prints one Conky row per call.
#   nets.conf line: name|weekday|which weeks (1,3 or 2,4 or *)|HH:MM|UTC, local or a zone

dow_num() {
  case "${1,,}" in
    mon|monday) echo 1 ;; tue|tuesday) echo 2 ;; wed|wednesday) echo 3 ;;
    thu|thursday) echo 4 ;; fri|friday) echo 5 ;; sat|saturday) echo 6 ;;
    sun|sunday) echo 7 ;; *) echo 0 ;;
  esac
}

# nth_date <year> <month> <weekday 1-7> <n>: the date of the nth such weekday, or 0.
nth_date() {
  local year=$1 month=$2 wd=$3 n=$4 first delta day last
  first=$(date -d "$year-$month-01" +%u)
  delta=$(( (wd - first + 7) % 7 ))
  day=$(( 1 + delta + (n - 1) * 7 ))
  last=$(date -d "$year-$month-01 +1 month -1 day" +%d)
  if (( day < 1 || day > 10#$last )); then echo 0; return; fi
  printf '%04d-%02d-%02d\n' "$year" "$month" "$day"
}

# next_net: sets NN_NAME, NN_TS and NN_LABEL for the soonest net; rc 1 if none.
next_net() {
  local conf="$XX_CONFIG_DIR/nets.conf" now name days which when zone wd tz n ts ymd offset
  local y m cy cm label
  local -a nth
  now="${XX_NOW:-$(date +%s)}"
  NN_NAME="" NN_TS=0 NN_LABEL=""
  while IFS='|' read -r name days which when zone || [ -n "$name" ]; do
    [[ -z "${name// }" || "$name" == \#* ]] && continue
    name="${name#"${name%%[![:space:]]*}"}"; name="${name%"${name##*[![:space:]]}"}"
    days="${days// /}"; which="${which// /}"; when="${when// /}"; zone="${zone// /}"
    wd="$(dow_num "$days")"
    [ "$wd" != 0 ] || continue
    [[ "$when" =~ ^([01]?[0-9]|2[0-3]):[0-5][0-9]$ ]] || continue
    [ -n "$zone" ] || zone=local
    case "${zone^^}" in Z|UTC) tz=UTC ;; LOCAL) tz="" ;; *) tz="$zone" ;; esac
    if [ -n "$tz" ]; then
      [[ "$tz" =~ ^[A-Za-z][A-Za-z0-9_+-]*(/[A-Za-z0-9_+-]+)*$ ]] || continue
      # date treats an unknown zone as UTC without a word: skip it instead.
      [ "$tz" = UTC ] || [ -f "${TZDIR:-/usr/share/zoneinfo}/$tz" ] || continue
    fi
    [ "$which" != "*" ] || which="1,2,3,4,5"
    IFS=',' read -ra nth <<< "$which"
    # This month in the net's own zone (local nets: this computer's zone).
    if [ -n "$tz" ]; then
      read -r cy cm < <(TZ="$tz" date -d "@$now" '+%Y %m')
    else
      read -r cy cm < <(date -d "@$now" '+%Y %m')
    fi
    cm=$((10#$cm))
    for offset in 0 1 2 3; do
      m=$((cm + offset)); y=$cy
      if [ "$m" -gt 12 ]; then m=$((m - 12)); y=$((y + 1)); fi
      for n in "${nth[@]}"; do
        [[ "$n" =~ ^[1-5]$ ]] || continue
        ymd="$(nth_date "$y" "$m" "$wd" "$n")"
        [ "$ymd" != 0 ] || continue
        if [ -z "$tz" ]; then
          ts="$(date -d "$ymd $when" +%s 2>/dev/null)" || continue
          label="$(date -d "@$ts" '+%b %d %H:%M %Z')"
        elif [ "$tz" = UTC ]; then
          ts="$(TZ=UTC date -d "$ymd $when" +%s 2>/dev/null)" || continue
          label="$(TZ=UTC date -d "@$ts" '+%b %d %H:%MZ')"
        else
          ts="$(TZ="$tz" date -d "$ymd $when" +%s 2>/dev/null)" || continue
          label="$(TZ="$tz" date -d "@$ts" '+%b %d %H:%M %Z')"
        fi
        if (( ts > now && (NN_TS == 0 || ts < NN_TS) )); then
          NN_TS=$ts NN_NAME="$name" NN_LABEL="$label"
        fi
      done
    done
  done < "$conf"
  [ "$NN_TS" -gt 0 ]
}

field="${1:-}"
case "$field" in
  call)
    v="$(kv "$XX_CONFIG_DIR/user.conf" XX_CALL)" || v=""
    case "$v" in
      '') printf 'no callsign: run amrron user\n' ;;
      NOCALL) printf 'NOCALL (listen only)\n' ;;
      *) printf '%s\n' "$v" ;;
    esac ;;
  grid)
    v="$(kv "$XX_CONFIG_DIR/user.conf" XX_GRID)" || v=""
    if [ -n "$v" ]; then printf '%s\n' "$v"; else printf 'no grid: run amrron grid\n'; fi ;;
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
      # shellcheck disable=SC2086  # first address only; word splitting is the point
      set -- $ips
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
        { [ -r "${d}type" ] && [ -r "${d}status" ]; } || continue
        read -r t < "${d}type" || continue
        [ "$t" = Battery ] || continue
        if [ -r "${d}scope" ] && read -r s < "${d}scope" && [ "$s" = Device ]; then continue; fi
        read -r st < "${d}status" || continue
        if [ -r "${d}capacity" ]; then read -r cap < "${d}capacity" || cap=""; fi
        if [ "$st" = Discharging ]; then onbat=1; break; fi
      done
    fi
    if [ "$onbat" = 1 ]; then printf 'Battery %s%%\n' "${cap:-?}"; else printf 'AC\n'; fi ;;
  amcon)
    f="$XX_STATE_DIR/amcon" lvl=""
    if [ ! -f "$f" ]; then printf 'not fetched yet\n'; exit 0; fi
    IFS= read -r lvl < "$f" || true # allow-fail: an empty or unreadable cache shows "unknown" below
    if ! [[ "$lvl" =~ ^AmCON-[1-5]$ ]]; then printf 'unknown\n'; exit 0; fi
    mt="$(stat -c %Y "$f" 2>/dev/null)" || { printf 'unknown\n'; exit 0; }
    age=$(( ${XX_NOW:-$(date +%s)} - mt ))
    [ "$age" -ge 0 ] || age=0
    printf '%s (%s ago)\n' "$lvl" "$(ago "$age")" ;;
  nextnet|netwhen)
    if [ ! -f "$XX_CONFIG_DIR/nets.conf" ]; then
      printf 'no nets.conf: run amrron setup --only conky\n'; exit 0
    fi
    if ! next_net; then printf 'none set (edit nets.conf)\n'; exit 0; fi
    if [ "$field" = nextnet ]; then plain 24 "$NN_NAME"; exit 0; fi
    d=$(( NN_TS - ${XX_NOW:-$(date +%s)} ))
    if [ "$d" -ge 86400 ]; then in="$((d / 86400))d $((d % 86400 / 3600))h"
    elif [ "$d" -ge 3600 ]; then in="$((d / 3600))h $((d % 3600 / 60))m"
    else in="$((d / 60))m"; fi
    printf '%s, in %s\n' "$NN_LABEL" "$in" ;;
  temp)
    # A CPU sensor first (Intel coretemp, AMD k10temp/zenpower), then the ACPI zone.
    t=""
    for want in 'coretemp k10temp zenpower cpu_thermal' 'acpitz'; do
      for d in "${XX_HWMON_DIR:-/sys/class/hwmon}"/hwmon*/; do
        if [ ! -r "${d}name" ] || [ ! -r "${d}temp1_input" ]; then continue; fi
        read -r nm < "${d}name" || continue
        case " $want " in *" $nm "*) read -r t < "${d}temp1_input" || t=""; [ -z "$t" ] || break 2 ;; esac
      done
    done
    if [ -z "$t" ]; then
      for d in "${XX_THERMAL_DIR:-/sys/class/thermal}"/thermal_zone*/; do
        if [ ! -r "${d}type" ] || [ ! -r "${d}temp" ]; then continue; fi
        read -r ty < "${d}type" || continue
        case "$ty" in x86_pkg_temp|acpitz|cpu*) read -r t < "${d}temp" || t=""; [ -z "$t" ] || break ;; esac
      done
    fi
    if [[ "$t" =~ ^-?[0-9]+$ ]]; then printf '%d°C\n' $(( (t + 500) / 1000 )); else printf 'n/a\n'; fi ;;
  wifi)
    # /proc/net/wireless lists Wi-Fi interfaces; link quality is out of 70.
    ifc="" q=""
    if [ -r "${XX_PROC_NET_WIRELESS:-/proc/net/wireless}" ]; then
      while read -r a _ b _; do
        case "$a" in *:) ifc="${a%:}"; q="${b%.}"; break ;; esac
      done < <(tail -n +3 "${XX_PROC_NET_WIRELESS:-/proc/net/wireless}")
    fi
    if [ -z "$ifc" ]; then printf 'no Wi-Fi\n'; exit 0; fi
    ssid=""
    if command -v iw >/dev/null 2>&1 && out="$(iw dev "$ifc" link 2>/dev/null)"; then
      while IFS= read -r line; do
        line="${line#"${line%%[![:space:]]*}"}"
        case "$line" in 'SSID: '*) ssid="${line#SSID: }"; break ;; esac
      done <<< "$out"
    elif command -v nmcli >/dev/null 2>&1; then
      ssid="$(nmcli -t -g GENERAL.CONNECTION device show "$ifc" 2>/dev/null)" || ssid=""
    fi
    if [ -z "$ssid" ]; then printf 'not connected\n'; exit 0; fi
    [[ "$q" =~ ^[0-9]+$ ]] || q=0
    q=$(( q * 100 / 70 )); [ "$q" -le 100 ] || q=100
    printf '%s %s%%\n' "$(plain 20 "$ssid")" "$q" ;;
  update)
    # The weekly update check's file (lib/updatecheck.sh): one release tag, else nothing.
    t=""
    if [ -f "$XX_STATE_DIR/update-available" ]; then IFS= read -r t < "$XX_STATE_DIR/update-available" || t="${t:-}"; fi
    if [[ "$t" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$ ]]; then printf '%s: %s update\n' "$t" "${name:-amrron}"; fi ;;
  *)
    printf 'Usage: amrron-status.sh call|grid|mode|rig|radio|ip|battery|amcon|nextnet|netwhen|temp|wifi|update\n' >&2
    exit 2 ;;
esac
