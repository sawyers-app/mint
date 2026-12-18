# shellcheck shell=bash
# Radio modes: which background services (systemd --user units) and GUI apps each
# mode needs, plus the Maidenhead grid helpers used by `amrron grid`.
#
# Units are rendered from config/templates/systemd/amrron-<name>.service.tmpl into
# ~/.config/systemd/user (user scope: no sudo) and removed again when the mode stops.
# Only one mode is active at a time; the name is kept in $XX_STATE_DIR/mode.
#
# Sourced, never executed. Needs core.sh, ui.sh, identity.sh (_kv_get, id_*),
# template.sh (template_render, _tpl_load_radio) and radio.sh (radio_session_ready).

declare -gA MODE_UNITS=(
  [winlink-ardop]="rigctld ardop pat"
  [winlink-vara]="rigctld vara-hf pat"
  [js8]="rigctld"
  [fldigi]="rigctld"
  [ft8]="rigctld"
  [aprs]="rigctld direwolf"
  [packet]="rigctld direwolf"
)
declare -gA MODE_APPS=(
  [winlink-ardop]=""
  [winlink-vara]=""
  [js8]="js8call"
  [fldigi]="fldigi"
  [ft8]="wsjtx"
  [aprs]="yaac"
  [packet]=""
)
MODE_ORDER=(winlink-ardop winlink-vara js8 fldigi ft8 aprs packet)
# Every unit a mode may use (also the ones `mode off` cleans up).
MODE_ALL_UNITS=(rigctld ardop pat direwolf vara-hf vara-fm)

modes_unit_dir() { printf '%s\n' "${XX_UNIT_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user}"; }
_mode_file() { printf '%s\n' "$XX_STATE_DIR/mode"; }
_mode_conf() { _kv_get "$XX_CONFIG_DIR/radio.conf" "$1"; }

mode_list() { printf '%s\n' "${MODE_ORDER[@]}"; }

# mode_valid <name>: rc 0 if it is one of the known modes.
mode_valid() {
  [[ "${1:-}" =~ ^[a-z0-9-]+$ ]] && [ -n "${MODE_UNITS[$1]+x}" ]
}

# mode_active: print the active mode (rc 0), or rc 1 if none is recorded.
mode_active() {
  local f m=""
  f="$(_mode_file)"
  [ -f "$f" ] || return 1
  IFS= read -r m < "$f" || [ -n "$m" ]
  mode_valid "$m" || return 1
  printf '%s\n' "$m"
}

# _mode_ptt_rigctld: rc 0 when rigctld keys the radio (PTT cat or rts).
_mode_ptt_rigctld() {
  local ptt
  ptt="$(_mode_conf XX_PTT_METHOD)" || ptt=""
  [ "$ptt" = cat ] || [ "$ptt" = rts ]
}

# mode_wants_rigctld: rc 0 when PTT goes through rigctld (cat or rts) or the radio has CAT
# (a real Hamlib model and a CAT device): the same rule lib/template.sh uses to point
# WSJT-X, JS8Call and fldigi at rigctld. While it runs, rigctld is the only process that
# opens the serial port.
mode_wants_rigctld() {
  local dev model
  if _mode_ptt_rigctld; then return 0; fi
  dev="$(_mode_conf XX_CAT_DEV)" || dev=""
  model="$(_mode_conf XX_RIG_MODEL)" || model=""
  if [ -n "$dev" ] && [ "$dev" != none ] && [ -n "$model" ] && [ "$model" != 1 ]; then return 0; fi
  return 1
}

# mode_units_for <mode>: the units this mode will run here, one per line, in start order.
# Dire Wolf (aprs, packet) needs rigctld only to key the radio (PTT RIG 2 localhost:4532).
mode_units_for() {
  local u
  for u in ${MODE_UNITS[$1]:-}; do
    if [ "$u" = rigctld ]; then
      mode_wants_rigctld || continue
      case "$1" in aprs|packet) _mode_ptt_rigctld || continue ;; esac
    fi
    printf '%s\n' "$u"
  done
}

# _mode_vara_launcher <vara-hf|vara-fm>: the launcher script 'vara' installs.
_mode_vara_launcher() { printf '%s/bin/%s-%s\n' "$XX_DATA_DIR" "$XX_PREFIX" "$1"; }

_mode_unit_name() { printf 'amrron-%s.service\n' "$1"; }

# _mode_safe <value>: rc 0 if the value is safe to put in a unit's ExecStart line.
_mode_safe() { [[ "${1:-}" =~ ^[A-Za-z0-9._:,=/+-]+$ ]]; }

_mode_dw_conf() { printf '%s/direwolf/direwolf.conf\n' "${XDG_CONFIG_HOME:-$HOME/.config}"; }
_mode_has_dev() { [ -n "${1:-}" ] && [ "$1" != none ]; }

# _mode_session_ok: a systemd user manager must be reachable (desktop session, normal user).
mode_session_ok() {
  local out="" msg="Run this from your desktop session as your normal user (not with sudo or over ssh)."
  if [ -z "${XDG_RUNTIME_DIR:-}" ]; then ui_fail "$msg"; return 1; fi
  if out="$(systemctl --user is-system-running 2>&1)"; then return 0; fi
  case "$out" in degraded|starting|initializing) return 0 ;; esac
  ui_fail "$msg"
  return 1
}

# _mode_rigctld_args: print rigctld's arguments. Needs _tpl_load_radio + _tpl_derive first.
_mode_rigctld_args() {
  local out v hs
  for v in "$XX_RIG_MODEL" "$XX_RIG_BAUD"; do
    if ! _mode_safe "$v"; then
      log_error "radio.conf has '$v' where a Hamlib model or baud rate belongs. Run '$XX_PREFIX radio' again."
      return 1
    fi
  done
  out="-m $XX_RIG_MODEL"
  if _mode_has_dev "$XX_CAT_DEV"; then
    if ! _mode_safe "$XX_CAT_DEV"; then
      log_error "XX_CAT_DEV '$XX_CAT_DEV' is not a usable device path. Run '$XX_PREFIX radio' again."
      return 1
    fi
    out+=" -r $XX_CAT_DEV"
  elif [ "$XX_PTT_METHOD" = cat ]; then
    log_error "PTT is set to cat but radio.conf has no CAT device. Run '$XX_PREFIX radio' again."
    return 1
  fi
  hs="$(_mode_conf XX_RIG_HANDSHAKE)" || hs=""
  : "${hs:=None}"
  case "$hs" in
    None|Hardware|XONXOFF) ;;
    *)
      log_error "XX_RIG_HANDSHAKE is '$hs'. Use None, Hardware or XONXOFF (edit radio.conf or run '$XX_PREFIX radio' again)."
      return 1 ;;
  esac
  out+=" -s $XX_RIG_BAUD -C serial_handshake=$hs"
  case "$XX_PTT_METHOD" in
    cat) out+=" -P RIG" ;;
    rts)
      if ! _mode_safe "$XX_PTT_DEV"; then
        log_error "XX_PTT_DEV '$XX_PTT_DEV' is not a usable device path. Run '$XX_PREFIX radio' again."
        return 1
      fi
      out+=" -P RTS -p $XX_PTT_DEV" ;;
  esac
  printf '%s\n' "$out"
}

# _mode_ardop_args: print ardopcf's arguments. Port/audio come from the rendered
# ardop.env when there is one, else radio.conf. ardopcf gets no CAT port and no -p:
# rigctld is the only process that opens the serial port, and Pat keys through it.
# Run after _tpl_load_radio.
_mode_ardop_args() {
  local envf="$XX_CONFIG_DIR/ardop.env" port cap play v
  port="$(_kv_get "$envf" ARDOP_PORT)" || port=""
  cap="$(_kv_get "$envf" ARDOP_CAPTURE)" || cap=""
  play="$(_kv_get "$envf" ARDOP_PLAYBACK)" || play=""
  : "${port:=8515}" "${cap:=$XX_AUDIO_IN}" "${play:=$XX_AUDIO_OUT}"
  for v in "$port" "$cap" "$play" "$XX_LOG_DIR"; do
    if ! _mode_safe "$v"; then
      log_error "Audio or port setting '$v' has characters that cannot go in a service file. Run '$XX_PREFIX radio' again to pick the device."
      return 1
    fi
  done
  printf '%s\n' "-l $XX_LOG_DIR $port $cap $play"
}

# _mode_validate <units…>: in a subshell, check the radio settings every unit will use
# and that the serial devices exist. Prints one fix per problem; rc 1 on any.
_mode_validate() {
  local mode="$1"
  shift
  (
    local u d
    _tpl_load_radio
    _tpl_derive || exit 1
    for u in "$@"; do
      case "$u" in
        rigctld)
          _mode_rigctld_args >/dev/null || exit 1
          for d in "$XX_CAT_DEV" "$( [ "$XX_PTT_METHOD" = rts ] && printf '%s' "$XX_PTT_DEV" )"; do
            if _mode_has_dev "$d" && [ ! -e "$d" ]; then
              ui_fail "The radio's device $d is not there. Plug in and power on the radio, then run: $XX_PREFIX mode $mode"
              exit 1
            fi
            if _mode_has_dev "$d" && { [ ! -r "$d" ] || [ ! -w "$d" ]; }; then
              ui_fail "Your account cannot open the radio's device $d yet. $(radio_relogin_msg "$XX_PREFIX mode $mode")"
              exit 1
            fi
          done ;;
        ardop) _mode_ardop_args >/dev/null || exit 1 ;;
      esac
    done
  )
}

# mode_check <mode> <units…>: verify what the units need; print one fix per problem, rc 1 if any.
mode_check() {
  local m="$1" u bad=0 bin="${XX_RIGCTLD_BIN:-/usr/local/bin/rigctld}" dw
  shift
  dw="$(_mode_dw_conf)"
  for u in "$@"; do
    case "$u" in
      rigctld)
        if [ ! -x "$bin" ]; then
          ui_fail "Hamlib's rigctld was not found at $bin. Install it with: $XX_PREFIX setup --only hamlib"
          bad=1
        fi ;;
      direwolf)
        if [ ! -f "$dw" ]; then
          ui_fail "Dire Wolf has no config yet ($dw). Save your callsign and grid with '$XX_PREFIX user --edit' (it writes the config), then try again."
          bad=1
        elif ! _mode_safe "$dw"; then
          ui_fail "The Dire Wolf config path $dw has characters a service file cannot hold."
          bad=1
        fi ;;
      vara-hf|vara-fm)
        if [ ! -x "$(_mode_vara_launcher "$u")" ]; then
          ui_fail "VARA is not set up yet. run: $XX_PREFIX vara first"
          bad=1
        fi ;;
    esac
  done
  [ "$bad" -eq 0 ] || return 1
  # Every service a mode runs opens the radio's serial port or sound card.
  if [ $# -gt 0 ] && ! radio_session_ready; then
    ui_fail "This login session cannot use the radio's serial port and sound card yet. $(radio_relogin_msg "$XX_PREFIX mode $m")"
    return 1
  fi
  _mode_validate "$m" "$@"
}

# mode_render <units…>: write the unit files (runs in a subshell, nothing leaks).
# shellcheck disable=SC2034  # the XX_* values set here are read by the template expander
mode_render() {
  (
    local u dir
    dir="$(modes_unit_dir)"
    mkdir -p "$dir" || { ui_fail "Could not create $dir. Check permissions on your home folder."; exit 1; }
    _tpl_load_radio
    XX_RIGCTLD_BIN="${XX_RIGCTLD_BIN:-/usr/local/bin/rigctld}"
    XX_DW_CONF="$(_mode_dw_conf)"
    XX_VARA_DISPLAY=""; XX_VARA_XAUTH=""
    if [ -n "${DISPLAY:-}" ]; then
      if _mode_safe "$DISPLAY"; then XX_VARA_DISPLAY="$DISPLAY"; else log_warn "DISPLAY '$DISPLAY' has characters a service file cannot hold, so VARA may not find your screen."; fi
    fi
    if [ -n "${XAUTHORITY:-}" ]; then
      if _mode_safe "$XAUTHORITY"; then XX_VARA_XAUTH="$XAUTHORITY"; else log_warn "XAUTHORITY '$XAUTHORITY' has characters a service file cannot hold, so VARA may not find your screen."; fi
    fi
    _tpl_derive || exit 1
    for u in "$@"; do
      case "$u" in
        rigctld) XX_RIGCTLD_ARGS="$(_mode_rigctld_args)" || exit 1 ;;
        ardop) XX_ARDOP_ARGS="$(_mode_ardop_args)" || exit 1 ;;
        vara-hf|vara-fm) XX_VARA_LAUNCHER="$(_mode_vara_launcher "$u")" ;;
      esac
      template_render "$(_tpl_dir)/systemd/$(_mode_unit_name "$u").tmpl" "$dir/$(_mode_unit_name "$u")" || exit 1
    done
  )
}

# _mode_systemctl <args…>: run systemctl --user; on failure say what to look at.
_mode_systemctl() {
  local out
  if out="$(systemctl --user "$@" 2>&1)"; then return 0; fi
  ui_fail "systemctl --user $* failed: ${out:-no message}. Details: journalctl --user -e"
  return 1
}

# mode_stop_units <units…>: stop them and remove their unit files.
mode_stop_units() {
  local u dir names=() f
  [ $# -gt 0 ] || return 0
  dir="$(modes_unit_dir)"
  for u in "$@"; do names+=("$(_mode_unit_name "$u")"); done
  _mode_systemctl stop "${names[@]}" || return 1
  for u in "${names[@]}"; do
    f="$dir/$u"
    if [ -e "$f" ]; then rm -f "$f" || { ui_fail "Could not remove $f. Check its permissions."; return 1; }; fi
  done
  _mode_systemctl daemon-reload
}

_mode_app_running() { pgrep -x "$1" >/dev/null 2>&1; }

# _mode_launch <app>: start a GUI app detached, unless it is already running.
_mode_launch() {
  if _mode_app_running "$1"; then ui_note "$1 is already running."; return 0; fi
  if ! command -v "$1" >/dev/null 2>&1; then
    ui_fail "$1 is not installed. Install it with: $XX_PREFIX setup --only $1"
    return 1
  fi
  setsid -f "$1" >/dev/null 2>&1 < /dev/null || { ui_fail "Could not start $1."; return 1; }
  ui_ok "Started $1."
}

# _mode_confirm <question>: yes automatically under XX_YES=1.
_mode_confirm() {
  [ "${XX_YES:-}" = 1 ] && return 0
  ui_confirm "$1"
}

# _mode_firewall_on: rc 0 when ufw is switched on. Works without sudo (`ufw status` needs
# root): the ufw service is active and /etc/ufw/ufw.conf (world-readable) says ENABLED=yes.
# The service alone is not enough: it stays "active" after running with ENABLED=no.
_mode_firewall_on() {
  local conf="${XX_UFW_CONF:-/etc/ufw/ufw.conf}"
  systemctl is-active --quiet ufw >/dev/null 2>&1 || return 1
  [ -r "$conf" ] && grep -Eq '^[[:space:]]*ENABLED[[:space:]]*=[[:space:]]*"?yes"?[[:space:]]*$' "$conf"
}

# _mode_verify_started <mode> <unit names…>: give the services $XX_MODE_SETTLE (3) seconds to
# come up, then check each is still running. A service that crashed at once (bad config,
# device busy) is restarted by systemd every few seconds, so `start` alone looks fine.
# For each one that is not active: its last log lines and a fix. rc 1 if any.
_mode_verify_started() {
  local m="$1" name st bad=0 log
  shift
  if [ "${XX_MODE_SETTLE:-3}" != 0 ]; then sleep "${XX_MODE_SETTLE:-3}"; fi
  for name in "$@"; do
    if st="$(systemctl --user is-active "$name" 2>&1)"; then continue; fi
    bad=1
    ui_fail "$name did not stay running (${st:-not active}). Its last log lines:"
    if log="$(journalctl --user -u "$name" -n 5 --no-pager 2>&1)"; then
      printf '%s\n' "$log" | sed 's/^/    /'
    else
      printf '    (could not read its log: %s)\n' "${log%%$'\n'*}"
    fi
  done
  [ "$bad" = 0 ] && return 0
  ui_note "Fix: correct what the log lines above name (the full log: journalctl --user -u <service> -e), then run: $XX_PREFIX mode $m (or stop everything with: $XX_PREFIX mode off)"
  return 1
}

# mode_start <mode>: switch to the mode. rc 0 ok, 1 refused/failed.
mode_start() {
  local m="$1" u a n="" app f
  local -a new=() present=() stop=() apps=() conflicts=() names=() restart=()
  local -A before=()
  if [ ! -f "$XX_CONFIG_DIR/radio.conf" ]; then
    ui_fail "No radio is set up yet. run: $XX_PREFIX radio first"
    return 1
  fi
  mode_session_ok || return 1
  while IFS= read -r u; do [ -z "$u" ] || new+=("$u"); done < <(mode_units_for "$m")
  mode_check "$m" "${new[@]}" || return 1
  # What is running now comes from the unit files we wrote, not from the mode file.
  for u in "${MODE_ALL_UNITS[@]}"; do
    f="$(modes_unit_dir)/$(_mode_unit_name "$u")"
    if [ -e "$f" ]; then
      present+=("$u")
      before[$u]="$(cat "$f")"
      case " ${new[*]} " in *" $u "*) ;; *) stop+=("$u") ;; esac
    fi
  done
  # GUI apps of other modes hold the audio or serial device.
  for n in "${MODE_ORDER[@]}"; do
    [ "$n" != "$m" ] || continue
    for app in ${MODE_APPS[$n]}; do
      case " ${MODE_APPS[$m]} ${conflicts[*]} " in *" $app "*) continue ;; esac
      if _mode_app_running "$app"; then conflicts+=("$app"); fi
    done
  done
  # flrig is in no mode: it would fight rigctld for the serial port.
  case " ${new[*]} " in *" rigctld "*) if _mode_app_running flrig; then conflicts+=(flrig); fi ;; esac
  if [ "${#conflicts[@]}" -gt 0 ]; then
    if ! _mode_confirm "${conflicts[*]} is running and holds the radio's audio or serial port. Close it for $m?"; then
      ui_note "Nothing was changed. Close ${conflicts[*]} yourself, then run: $XX_PREFIX mode $m"
      return 1
    fi
    for a in "${conflicts[@]}"; do
      if ! pkill -x "$a"; then log_info "mode: $a had already closed"; fi
    done
  fi
  # From here the old mode is being taken apart: never leave its name behind if we fail.
  if [ -e "$(_mode_file)" ]; then rm -f "$(_mode_file)" || { ui_fail "Could not clear $(_mode_file)."; return 1; }; fi
  mode_stop_units "${stop[@]}" || return 1
  if [ "${#new[@]}" -gt 0 ]; then
    mode_render "${new[@]}" || return 1
    _mode_systemctl daemon-reload || return 1
    for u in "${new[@]}"; do
      names+=("$(_mode_unit_name "$u")")
      if [ -n "${before[$u]+x}" ] && [ "${before[$u]}" != "$(cat "$(modes_unit_dir)/$(_mode_unit_name "$u")")" ]; then
        restart+=("$(_mode_unit_name "$u")")
      fi
    done
    if [ "${#restart[@]}" -gt 0 ]; then _mode_systemctl try-restart "${restart[@]}" || return 1; fi
    _mode_systemctl start "${names[@]}" || return 1
    _mode_verify_started "$m" "${names[@]}" || return 1
  fi
  mkdir -p "$XX_STATE_DIR" || return 1
  printf '%s\n' "$m" > "$(_mode_file)" || { ui_fail "Could not record the mode in $(_mode_file)."; return 1; }
  ui_ok "Mode: $m"
  if [ "$m" = winlink-vara ]; then ui_note "$_MODE_VARA_NOTE"; fi
  case " ${new[*]} " in
    *" ardop "*) _mode_firewall_on || ui_note "ardopcf accepts connections from your local network; turn on the firewall with \`$XX_PREFIX harden\`." ;;
  esac
  read -r -a apps <<< "${MODE_APPS[$m]}"
  for app in "${apps[@]}"; do _mode_launch "$app" || return 1; done
}

_MODE_VARA_NOTE="In VARA, set PTT to none/VOX: Pat keys the radio through rigctld."

# mode_off: stop everything we started and clear the mode.
mode_off() {
  local m="" u dir have=() apps=() app running=()
  dir="$(modes_unit_dir)"
  m="$(mode_active)" || m=""
  for u in "${MODE_ALL_UNITS[@]}"; do
    if [ -e "$dir/$(_mode_unit_name "$u")" ]; then have+=("$u"); fi
  done
  if [ -z "$m" ] && [ "${#have[@]}" -eq 0 ]; then
    ui_note "No mode is active."
    return 0
  fi
  if [ "${#have[@]}" -gt 0 ]; then mode_session_ok || return 1; fi
  mode_stop_units "${have[@]}" || return 1
  if [ -n "$m" ]; then
    read -r -a apps <<< "${MODE_APPS[$m]}"
    for app in "${apps[@]}"; do
      if _mode_app_running "$app"; then running+=("$app"); fi
    done
    if [ "${#running[@]}" -gt 0 ]; then
      if _mode_confirm "Close ${running[*]} too?"; then
        for app in "${running[@]}"; do
          if ! pkill -x "$app"; then log_info "mode: $app had already closed"; fi
        done
      else
        ui_note "Left ${running[*]} running."
      fi
    fi
  fi
  if [ -e "$(_mode_file)" ]; then rm -f "$(_mode_file)" || { ui_fail "Could not remove $(_mode_file)."; return 1; }; fi
  ui_ok "Mode stopped${m:+ ($m)}."
}

# mode_status: show the active mode and each unit's state.
mode_status() {
  local m u st
  if ! m="$(mode_active)"; then
    ui_note "No mode is active. Start one with: $XX_PREFIX mode <name>"
    printf 'Modes: %s\n' "${MODE_ORDER[*]}"
    return 0
  fi
  printf 'Active mode: %s\n' "$m"
  while IFS= read -r u; do
    [ -n "$u" ] || continue
    if st="$(systemctl --user is-active "$(_mode_unit_name "$u")" 2>&1)"; then
      st="${st:-active}"
    else
      st="${st:-inactive}"
    fi
    printf '  %-26s %s\n' "$(_mode_unit_name "$u")" "$st"
  done < <(mode_units_for "$m")
  if [ -n "${MODE_APPS[$m]}" ]; then printf '  apps: %s\n' "${MODE_APPS[$m]}"; fi
  if [ "$m" = winlink-vara ]; then printf '  Note: %s\n' "$_MODE_VARA_NOTE"; fi
}

# ---- grid ----

# _grid_micro <decimal>: print the value in millionths (truncated); rc 1 if not a number.
_grid_micro() {
  local s="$1" neg=0 ip fp
  [[ "$s" =~ ^[-+]?[0-9]+(\.[0-9]*)?$ ]] || return 1
  case "$s" in -*) neg=1; s="${s#-}" ;; +*) s="${s#+}" ;; esac
  ip="${s%%.*}"
  fp=""
  if [[ "$s" == *.* ]]; then fp="${s#*.}"; fi
  fp="${fp}000000"; fp="${fp:0:6}"
  ip=$((10#$ip)); fp=$((10#$fp))
  s=$((ip * 1000000 + fp))
  if [ "$neg" = 1 ]; then s=$((-s)); fi
  printf '%s\n' "$s"
}

# grid_from_latlon <lat> <lon>: print the 6-character Maidenhead grid.
grid_from_latlon() {
  local lat lon s t A=ABCDEFGHIJKLMNOPQR a=abcdefghijklmnopqrstuvwx
  if ! lat="$(_grid_micro "${1:-}")" || ! lon="$(_grid_micro "${2:-}")"; then
    printf 'Error: latitude and longitude must be plain numbers such as 47.6588 -117.4260.\n' >&2
    return 1
  fi
  if [ "$lat" -lt -90000000 ] || [ "$lat" -gt 90000000 ] || [ "$lon" -lt -180000000 ] || [ "$lon" -gt 180000000 ]; then
    printf 'Error: latitude must be -90 to 90 and longitude -180 to 180.\n' >&2
    return 1
  fi
  # Subsquares: 5 minutes of longitude (1/12 degree), 2.5 of latitude (1/24 degree).
  s=$(((lon + 180000000) * 12 / 1000000))
  t=$(((lat + 90000000) * 24 / 1000000))
  if [ "$s" -gt 4319 ]; then s=4319; fi
  if [ "$t" -gt 4319 ]; then t=4319; fi
  printf '%s%s%s%s%s%s\n' "${A:$((s / 240)):1}" "${A:$((t / 240)):1}" \
    "$(((s % 240) / 24))" "$(((t % 240) / 24))" "${a:$((s % 24)):1}" "${a:$((t % 24)):1}"
}

# gps_fix: print "<lat> <lon>" from gpsd. rc 1: no fix within $XX_GPS_TIMEOUT (30) seconds;
# rc 2: gpsd or a tool is unavailable (message printed).
gps_fix() {
  local limit="${XX_GPS_TIMEOUT:-30}" start="$SECONDS" left tmp rc fix
  if ! command -v gpspipe >/dev/null 2>&1; then
    ui_fail "gpspipe was not found. Install it with: sudo apt install gpsd gpsd-clients, then plug in your GPS."
    return 2
  fi
  if ! command -v jq >/dev/null 2>&1; then
    ui_fail "jq was not found. Install it with: sudo apt install jq"
    return 2
  fi
  tmp="$(mktemp)" || { ui_fail "Could not create a temporary file. Check free disk space."; return 2; }
  while :; do
    left=$((limit - (SECONDS - start)))
    if [ "$left" -le 0 ]; then break; fi
    rc=0
    timeout "$left" gpspipe -w -n 10 > "$tmp" 2> "$tmp.err" || rc=$?
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ]; then
      ui_fail "gpspipe could not read from gpsd ($(head -n 1 "$tmp.err")). Start it with: sudo systemctl start gpsd"
      rm -f "$tmp" "$tmp.err"
      return 2
    fi
    if fix="$(jq -r -R 'fromjson? | select(type == "object" and .class == "TPV" and (.lat | type) == "number" and (.lon | type) == "number") | "\(.lat) \(.lon)"' "$tmp" 2>/dev/null)" && [ -n "$fix" ]; then
      fix="${fix%%$'\n'*}"
      rm -f "$tmp" "$tmp.err"
      printf '%s\n' "$fix"
      return 0
    fi
    if [ $((SECONDS - start)) -lt "$limit" ]; then sleep 1; fi
  done
  rm -f "$tmp" "$tmp.err"
  return 1
}
