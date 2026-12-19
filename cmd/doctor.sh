# shellcheck shell=bash
# summary: Check that everything is installed and working (changes nothing)
# Sourced by bin/dispatch (which has loaded the radio and mode libraries); defines cmd_main. Never runs sudo and never changes anything.

_doctor_usage() {
  cat <<U
Usage: ${XX_PREFIX} doctor [--journal]
  (no options)   check your system, apps, radio and background services
  --journal      list every system change the installer has made (what it can undo)
U
}

_DOCTOR_BAD=0

_doctor_ok() { ui_ok "$1"; }
_doctor_info() { ui_note "$1"; }
# _doctor_warn <problem> <fix>: worth fixing, but not counted as a failure.
_doctor_warn() {
  ui_note "Warning: $1"
  printf '    Fix: %s\n' "$2"
}
# _doctor_bad <problem> <fix>
_doctor_bad() {
  ui_fail "$1"
  printf '    Fix: %s\n' "$2" >&2
  _DOCTOR_BAD=$((_DOCTOR_BAD + 1))
}

# --- names shared with the radio, mode and Conky tasks: change them here only ---

# radio.conf keys read here (parsed, never sourced).
_doctor_radio_conf() { printf '%s/radio.conf\n' "$XX_CONFIG_DIR"; }

# _doctor_conf_get <key>: value from radio.conf, quotes stripped; empty if absent.
_doctor_conf_get() {
  local f v
  f="$(_doctor_radio_conf)"
  [ -f "$f" ] || return 0
  v="$(sed -n "s/^$1=//p" "$f" | tail -n 1)"
  v="${v#\"}"; v="${v%\"}"; v="${v#\'}"; v="${v%\'}"
  printf '%s\n' "$v"
}

# Device paths (udev symlinks) the radio setup created: the ones radio.conf points at.
# A radio keyed by RTS on its CAT port has the same path twice: list it once.
_doctor_radio_devices() {
  local d cat
  cat="$(_doctor_conf_get XX_CAT_DEV)"
  case "$cat" in /*) printf '%s\n' "$cat" ;; esac
  d="$(_doctor_conf_get XX_PTT_DEV)"
  case "$d" in /*) [ "$d" = "$cat" ] || printf '%s\n' "$d" ;; esac
}

# Groups the user must be in: lib/radio.sh's list when it is loaded, else the same literal.
_doctor_required_groups() {
  if declare -p _RADIO_GROUPS >/dev/null 2>&1; then
    local -a gs
    read -ra gs <<< "$_RADIO_GROUPS"
    printf '%s\n' "${gs[@]}"
  else
    printf '%s\n' dialout audio plugdev
  fi
}

_doctor_conky_installed() { command -v conky >/dev/null 2>&1; }
_doctor_conky_running() { pgrep -x conky >/dev/null 2>&1; }
_doctor_conky_start_hint() { printf 'conky -d -c %s/conky/%s.conf' "${XDG_CONFIG_HOME:-$HOME/.config}" "$XX_NAME"; }

_doctor_mode_file() { printf '%s/mode\n' "$XX_STATE_DIR"; }

# _doctor_mode_units <mode>: systemd user unit names for the mode (none if unknown).
# Uses lib/modes.sh when loaded, so a VOX setup is not told rigctld should run.
_doctor_mode_units() {
  local u
  if declare -F mode_units_for >/dev/null && declare -F _mode_unit_name >/dev/null; then
    while IFS= read -r u; do
      [ -z "$u" ] || _mode_unit_name "$u"
    done < <(mode_units_for "$1")
    return 0
  fi
  declare -p MODE_UNITS >/dev/null 2>&1 || return 0
  for u in ${MODE_UNITS[$1]:-}; do
    printf '%s-%s.service\n' "$XX_PREFIX" "$u"
  done
}

# --- sections -------------------------------------------------------------------

# Preflight, reused without prompts, sudo or repairs. Blocking problems are failures.
_doctor_system() {
  local name rc
  printf '\n%s\n' "System"
  for name in os arch not_root internet disk dpkg_state battery wayland; do
    rc=0
    "pf_$name" || rc=$?
    # The radio apps work without the internet; only installing and updating need it.
    if [ "$name" = internet ] && [ "$rc" != 0 ]; then
      _doctor_info "$PF_MSG Installing and updating need the internet; your radio apps do not."
      continue
    fi
    case "$rc" in
      0) _doctor_ok "$(_pf_label "$name")" ;;
      2) _doctor_info "$PF_MSG Fix: $PF_FIX" ;;
      *) _doctor_bad "$PF_MSG" "$PF_FIX" ;;
    esac
  done
  _doctor_updates
  _doctor_update_notice
  _doctor_time
}

# The clock: FT8 and JS8 need it within about 1 second. Asks only the local time daemon
# (chronyc -n: no name lookups; or timedatectl), so it works offline. Never a failure.
_doctor_time() {
  local out line ref="" leap="" off="" dir="" src s
  if command -v chronyc >/dev/null 2>&1; then
    if ! out="$(LC_ALL=C chronyc -n tracking 2>/dev/null)"; then
      _doctor_info "Clock: chrony is installed but did not answer, so the clock was not checked. If FT8 or JS8 decode nothing, run: sudo systemctl restart chrony"
    else
      while IFS= read -r line; do
        case "$line" in
          "Reference ID"*) ref="${line#*: }" ;;
          "System time"*) read -r off _ dir _ <<< "${line#*: }" ;;
          "Leap status"*) leap="${line#*: }" ;;
        esac
      done <<< "$out"
      if { [ "$leap" = "Not synchronised" ] || ! [[ "$off" =~ ^[0-9]+(\.[0-9]+)?$ ]]; } && gps_time_is_set; then
        _doctor_warn "GPS time is on, but the GPS has no fix yet, so the clock is not set from it. FT8 and JS8 need the clock within 1 second." \
          "put the GPS near a window or outside and wait a few minutes; 'chronyc sources' then shows NMEA with a * in front"
      elif [ "$leap" = "Not synchronised" ] || ! [[ "$off" =~ ^[0-9]+(\.[0-9]+)?$ ]]; then
        _doctor_warn "The clock is not set from any time source (no internet time and no GPS time). FT8 and JS8 need it within 1 second." \
          "connect to the internet, or plug in a GPS and run: $XX_PREFIX grid --gps-time"
      else
        case "$ref" in *"(NMEA)"*|*"(GPS)"*|*"(PPS)"*) src="the GPS" ;; *) src="internet time" ;; esac
        if awk -v o="$off" 'BEGIN { exit !(o > 0.5) }'; then
          _doctor_warn "The clock is $(LC_ALL=C printf '%.1f' "$off") seconds $dir (set from $src). FT8 and JS8 need it within 1 second; chrony is correcting it." \
            "wait a few minutes and run $XX_PREFIX doctor again; if it stays off, run: sudo chronyc makestep"
        else
          _doctor_ok "Clock is on time (set from $src, off by $(LC_ALL=C printf '%.3f' "$off") s)"
        fi
      fi
    fi
  elif command -v timedatectl >/dev/null 2>&1; then
    s="$(timedatectl show -p NTPSynchronized --value 2>/dev/null)" || s=""
    case "$s" in
      yes) _doctor_ok "Clock is on time (internet time)" ;;
      no) _doctor_warn "The clock is not synced to internet time. FT8 and JS8 need it within 1 second." \
            "connect to the internet; for use without internet run '$XX_PREFIX setup --only gps', plug in a GPS and run: $XX_PREFIX grid --gps-time" ;;
    esac
  fi
  if [ -n "$(gps_time_devices)" ] && ! gps_time_is_set; then
    _doctor_info "A GPS is plugged in. To keep the clock right without internet, run: $XX_PREFIX grid --gps-time"
  fi
}

# Waiting Linux Mint updates: information only, never a problem. Counted from apt's
# cached lists (no sudo, no network); skipped quietly when the count can't be read.
_doctor_updates() {
  local n s=s
  n="$(upgrade_pending_count 2>/dev/null)" || return 0
  case "$n" in ''|*[!0-9]*|0) return 0 ;; esac
  [ "$n" != 1 ] || s=""
  # shellcheck disable=SC2016  # the backticks are shown to the user, not run
  _doctor_info "$(printf '%s system update%s waiting — run `%s setup --upgrade` or use Update Manager' "$n" "$s" "$XX_PREFIX")"
}

# _doctor_update_notice: is the weekly update check on, and is a newer release waiting?
# Information only (lib/updatecheck.sh; skipped when it is not loaded).
_doctor_update_notice() {
  local tag timer
  declare -F uc_enabled >/dev/null || return 0
  timer="$(_uc_unit_dir)/$_UC_TIMER"
  if uc_enabled && [ -e "$timer" ] && { ! _uc_session_ok || systemctl --user is-enabled "$_UC_TIMER" >/dev/null 2>&1; }; then
    _doctor_info "The weekly update check is on (turn it off with: $XX_PREFIX update --notify off)"
  else
    _doctor_info "The weekly update check is off — turn it on with: $XX_PREFIX update --notify on"
  fi
  if tag="$(uc_pending 2>/dev/null)"; then
    _doctor_info "$XX_PREFIX $tag is available — run: $XX_PREFIX update (your settings are kept)"
  fi
}

# _doctor_vara <hf|fm> <status>: VARA rows come from `amrron vara`, not the catalog.
# Set up means its launcher (which starts VARA under Wine) is in place.
_doctor_vara() {
  local f="$1" status="$2" label=HF launcher
  [ "$f" = hf ] || label=FM
  launcher="$XX_DATA_DIR/bin/$XX_PREFIX-vara-$f"
  case "$status" in
    ok)
      if [ -x "$launcher" ]; then
        _doctor_ok "VARA $label"
      else
        _doctor_bad "VARA $label is recorded as set up, but its launcher $launcher is missing." "$XX_PREFIX vara --$f"
      fi ;;
    failed:user_skipped|skipped)
      _doctor_info "VARA $label is not set up. When you have the VARA zip, run: $XX_PREFIX vara --$f" ;;
    failed:*)
      _doctor_bad "VARA $label setup did not finish (${status#failed:})." "$XX_PREFIX vara --$f" ;;
  esac
}

# _doctor_vara_unq <text>: undo printf %q for the launcher lines below (backslash escapes);
# rc 1 for $'...' quoting, which is not parsed here.
_doctor_vara_unq() {
  case "$1" in "\$'"*) return 1 ;; esac
  printf '%s\n' "$1" | sed 's/\\\(.\)/\1/g'
}

# _doctor_vara_tool <name>: VarAC, Winlink Express and kept VARA versions have no state rows
# (`amrron vara` writes only a launcher and a menu entry), so check the launcher and the
# Windows program it starts.
_doctor_vara_tool() {
  local n="$1" label fix l d dir exe
  case "$n" in
    varac) label=VarAC; fix="$XX_PREFIX vara --varac" ;;
    winlink-express) label="Winlink Express"; fix="$XX_PREFIX vara --winlink-express" ;;
    vara-hf-*|vara-fm-*)
      d="${n#vara-}"; d="${d%%-*}"
      label="VARA $(printf '%s' "$d" | tr '[:lower:]' '[:upper:]') ${n#vara-"$d"-}"
      fix="$XX_PREFIX vara --$d --keep-version --zip <the $label zip>"
      label="$label (kept beside your main VARA)" ;;
    *) return 0 ;;
  esac
  l="$XX_DATA_DIR/bin/$XX_PREFIX-$n"
  if [ ! -x "$l" ]; then
    _doctor_bad "$label: its launcher $l is missing or cannot be run." "$fix"
    return 0
  fi
  dir="$(sed -n 's/^cd \(.*\) || exit 1$/\1/p' "$l" | tail -n 1)"
  exe="$(sed -n 's/^exec wine //p' "$l" | tail -n 1)"
  if ! dir="$(_doctor_vara_unq "$dir")" || ! exe="$(_doctor_vara_unq "$exe")" || [ -z "$dir" ] || [ -z "$exe" ]; then
    _doctor_info "$label: its launcher $l could not be read, so it was not checked."
  elif [ -f "$dir/$exe" ]; then
    _doctor_ok "$label"
  else
    _doctor_bad "$label is set up, but its program $dir/$exe is missing." "$fix"
  fi
}

# _doctor_vara_tool_names: every VarAC / Winlink Express / kept VARA launcher or menu entry there is.
_doctor_vara_tool_names() {
  local f n apps="${XDG_DATA_HOME:-$HOME/.local/share}/applications"
  for f in "$XX_DATA_DIR/bin/$XX_PREFIX"-* "$apps/$XX_PREFIX"-*.desktop; do
    [ -e "$f" ] || continue
    n="${f##*/}"; n="${n%.desktop}"; n="${n#"$XX_PREFIX"-}"
    case "$n" in
      varac|winlink-express) printf '%s\n' "$n" ;;
      vara-hf-*|vara-fm-*) if [[ "$n" =~ ^vara-(hf|fm)-[0-9]+(\.[0-9]+)+$ ]]; then printf '%s\n' "$n"; fi ;;
    esac
  done | sort -u
}

_doctor_vara_tools() {
  local n
  while IFS= read -r n; do _doctor_vara_tool "$n"; done < <(_doctor_vara_tool_names)
}

# _doctor_app_extra <id>: the app's own extra checks (<id>::doctor in apps.sh, which never
# runs sudo or changes anything either), given as rows "ok|info|bad<TAB>message<TAB>fix".
_doctor_app_extra() {
  local lvl msg fix
  cat_has_fn "$1" doctor || return 0
  while IFS=$'\t' read -r lvl msg fix; do
    case "$lvl" in
      ok) _doctor_ok "$msg" ;;
      info) _doctor_info "$msg" ;;
      bad) _doctor_bad "$msg" "$fix" ;;
    esac
  done < <("$1::doctor" 2>>"$XX_LOG_FILE")
}

_doctor_apps() {
  local id status name skipped=0
  printf '\n%s\n' "Apps"
  if [ ! -f "$XX_STATE_DIR/state.tsv" ]; then
    _doctor_info "No apps installed yet — run: $XX_PREFIX setup"
    return 0
  fi
  while IFS=$'\t' read -r id _ _ status _; do
    [ -n "$id" ] || continue
    case "$id" in vara-hf|vara-fm) _doctor_vara "${id#vara-}" "$status"; continue ;; esac
    # Apps no longer in the catalog (older state rows) are not checked.
    if ! name="$(cat_get "$id" name 2>/dev/null)"; then skipped=$((skipped + 1)); continue; fi
    [ -n "$name" ] || name="$id"
    case "$status" in
      ok)
        if ( method_check "$id" ) >> "$XX_LOG_FILE" 2>&1; then
          _doctor_ok "$name"
          _doctor_app_extra "$id"
        else
          _doctor_bad "$name is installed but not working." "$XX_PREFIX setup --only $id"
        fi ;;
      failed:*)
        _doctor_bad "$name did not install (${status#failed:})." "$XX_PREFIX setup --only $id" ;;
    esac
  done < "$XX_STATE_DIR/state.tsv"
  if [ "$skipped" -gt 0 ]; then
    _doctor_info "$skipped installed app(s) are not in this version's catalog, so they were not checked."
  fi
}

# _doctor_is_primary <user> <group>: 0 when <group> is the user's primary group.
_doctor_is_primary() {
  local pw gid pgid line
  pw="$(getent passwd "$1")" || return 1
  IFS=: read -r _ _ _ gid _ <<< "$pw"
  line="$(getent group "$2")" || return 1
  IFS=: read -r _ _ pgid _ <<< "$line"
  [ -n "$gid" ] && [ "$gid" = "${pgid:-}" ]
}

_doctor_groups() {
  local g me session configured line
  me="$(id -un)"
  session=" $(id -nG) "
  while IFS= read -r g; do
    line="$(getent group "$g")" || line=""
    configured=no
    case ",${line##*:}," in *",$me,"*) configured=yes ;; esac
    if [ "$configured" = no ] && _doctor_is_primary "$me" "$g"; then configured=yes; fi
    if [ "$configured" = no ]; then
      _doctor_bad "You are not in the '$g' group, which the radio needs." "$XX_PREFIX radio"
    elif [[ "$session" != *" $g "* ]]; then
      _doctor_bad "You were added to '$g' but this login session doesn't have it yet." "log out and back in (or restart), then run $XX_PREFIX doctor again"
    else
      _doctor_ok "Group '$g'"
    fi
  done < <(_doctor_required_groups)
}

_doctor_radio() {
  local d
  printf '\n%s\n' "Radio"
  if [ ! -f "$(_doctor_radio_conf)" ]; then
    _doctor_info "Radio not set up yet — run: $XX_PREFIX radio"
    return 0
  fi
  _doctor_groups
  while IFS= read -r d; do
    if [ -e "$d" ]; then
      _doctor_ok "Radio device $d is present"
    else
      _doctor_bad "Radio device $d is missing." "plug in and power on the radio or interface, check the cable, then run $XX_PREFIX radio if it stays missing"
    fi
  done < <(_doctor_radio_devices)
}

_doctor_conky() {
  _doctor_conky_installed || return 0
  if _doctor_conky_running; then
    _doctor_ok "Conky status overlay is running"
  elif [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    _doctor_bad "Conky is installed but not running." "$(_doctor_conky_start_hint)"
  fi
}

_doctor_mode() {
  local mode u
  [ -s "$(_doctor_mode_file)" ] || return 0
  mode="$(head -n 1 "$(_doctor_mode_file)")"
  case "$mode" in ''|idle|*[!a-z0-9_-]*) return 0 ;; esac
  while IFS= read -r u; do
    if systemctl --user is-active "$u" >/dev/null 2>&1; then
      _doctor_ok "Mode $mode: $u is running"
    else
      _doctor_bad "Mode $mode: $u is not running." "$XX_PREFIX mode $mode   (details: systemctl --user status $u)"
    fi
  done < <(_doctor_mode_units "$mode")
  # ARDOP's web screen is shared with every network: a problem when the firewall no longer
  # keeps it in (lib/modes.sh prints the warning and its Fix; --no-sudo: doctor never runs sudo).
  if declare -F mode_gui_check >/dev/null && ! mode_gui_check --no-sudo; then
    _DOCTOR_BAD=$((_DOCTOR_BAD + 1))
  fi
}

# Keyboard: the Caps Lock Hyper key (keyd running) and Vicinae's Alt+Space shortcut, each
# only when it was set up. Silent otherwise.
_doctor_keys() {
  local name
  declare -F keys_hyper_status >/dev/null || return 0
  if [ "$(keys_hyper_status)" = on ]; then
    if systemctl is-active keyd >/dev/null 2>&1; then
      _doctor_ok "Caps Lock Hyper key (keyd is running)"
    else
      _doctor_bad "Caps Lock is set up as your Hyper key, but keyd is not running." "sudo systemctl restart keyd   (or put Caps Lock back: $XX_PREFIX keys --hyper off)"
    fi
  fi
  name="Vicinae ($XX_PREFIX)"
  keys_shortcut_recorded "$name" || return 0
  if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    _doctor_info "Vicinae's Alt+Space shortcut can only be checked from your desktop."
  elif bash "$(_keys_helper)" has "$name" 2>/dev/null; then
    _doctor_ok "Alt+Space opens Vicinae"
  else
    _doctor_bad "Vicinae's Alt+Space shortcut is missing from Keyboard settings." "$XX_PREFIX setup --reinstall --only vicinae"
  fi
}

# No callsign yet (NOCALL): the listen-only note. Informational, never a failure.
# No grid: ARIM, gARIM and vARIM send a made-up one (id_nogrid_note).
_doctor_identity() {
  local c g
  # _kv_get returns 1 when nothing is saved yet: setup asks for it, nothing to say here.
  c="$(_kv_get "$XX_CONFIG_DIR/user.conf" XX_CALL)" || return 0
  g="$(_kv_get "$XX_CONFIG_DIR/user.conf" XX_GRID)" || g=""
  if [ "$c" = "$XX_NOCALL" ]; then id_nocall_note; fi
  if [ -z "$g" ]; then id_nogrid_note; fi
}

_doctor_journal() {
  local lines
  lines="$(journal_list)" || return 1
  if [ -z "$lines" ]; then
    printf 'The installer has not made any system changes yet.\n'
    return 0
  fi
  printf 'System changes the installer has made (undo with the matching %s command):\n' "$XX_PREFIX"
  printf '%s\n' "$lines" | tr '\t' ' '
}

cmd_main() {
  case "${1:-}" in
    "") ;;
    --journal) [ $# -eq 1 ] || { _doctor_usage >&2; return 2; }; _doctor_journal; return ;;
    -h|--help) _doctor_usage; return 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; _doctor_usage >&2; return 2 ;;
  esac
  [ $# -eq 0 ] || { _doctor_usage >&2; return 2; }
  _DOCTOR_BAD=0
  _doctor_system
  _doctor_identity
  _doctor_apps
  _doctor_vara_tools
  _doctor_keys
  if [ "${XX_NO_HARDWARE:-}" = 1 ]; then
    # For test machines and containers with no radio: skip the sections that need one.
    printf '\n%s\n' "Radio"
    _doctor_info "Radio and mode checks skipped (XX_NO_HARDWARE=1)."
    _doctor_conky
  else
    _doctor_radio
    _doctor_conky
    _doctor_mode
  fi
  if [ "$_DOCTOR_BAD" -gt 0 ]; then
    ui_fail "$_DOCTOR_BAD problem(s) found — see the Fix lines above."
    return 1
  fi
  ui_ok "Everything checks out."
}
