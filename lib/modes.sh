# shellcheck shell=bash
# Radio modes: which background services (systemd --user units) and GUI apps each
# mode needs, plus the Maidenhead grid helpers used by `amrron grid`.
#
# Units are rendered from config/templates/systemd/amrron-<name>.service.tmpl into
# ~/.config/systemd/user (user scope: no sudo) and removed again when the mode stops.
# Only one mode is active at a time; the name is kept in $XX_STATE_DIR/mode.
# Tri-Mode (trimode) is one mode that runs ARDOP, fldigi and JS8Call together: all three
# are rigctld network clients and receive at once; the operator transmits with one at a time.
#
# Sourced, never executed. Needs core.sh, ui.sh, identity.sh (_kv_get, id_*),
# template.sh (template_render, _tpl_load_radio) and radio.sh (radio_session_ready).

# ardop-cat: socat bridge that lets ardopcf key the radio through rigctld (see _mode_ardop_args).
declare -gA MODE_UNITS=(
  [winlink-ardop]="rigctld ardop-cat ardop pat"
  [winlink-vara]="rigctld vara-hf pat"
  [js8]="rigctld"
  [fldigi]="rigctld"
  [ft8]="rigctld"
  [trimode]="rigctld ardop-cat ardop"
  [aprs]="rigctld direwolf"
  [packet]="rigctld direwolf"
)
declare -gA MODE_APPS=(
  [winlink-ardop]=""
  [winlink-vara]=""
  [js8]="js8call"
  [fldigi]="fldigi"
  [ft8]="wsjtx"
  [trimode]="fldigi js8call"
  [aprs]="yaac"
  [packet]=""
)
MODE_ORDER=(winlink-ardop winlink-vara js8 fldigi ft8 trimode aprs packet)
# Every unit a mode may use (also the ones `mode off` cleans up).
MODE_ALL_UNITS=(rigctld ardop-cat ardop pat direwolf vara-hf vara-fm)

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
# The ARDOP keying bridge (ardop-cat) runs only when rigctld keys the radio (cat or rts).
mode_units_for() {
  local u
  for u in ${MODE_UNITS[$1]:-}; do
    if [ "$u" = rigctld ]; then
      mode_wants_rigctld || continue
      case "$1" in aprs|packet) _mode_ptt_rigctld || continue ;; esac
    fi
    if [ "$u" = ardop-cat ]; then _mode_ptt_rigctld || continue; fi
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

# The pseudo serial port the ardop-cat unit makes (%t = $XDG_RUNTIME_DIR, expanded by systemd).
_MODE_ARDOP_PTY='%t/amrron-ardop-cat'
# ardopcf's CAT key strings, in hex: rigctld's "T 1\n" (transmit) and "T 0\n" (receive).
# Adapted from AmRRON's AmRRON-TriMode-Setup.sh (GPL-3.0, gitlab.com/amrron/setup-scripts).
_MODE_ARDOP_KEY='5420310A'
_MODE_ARDOP_UNKEY='5420300A'

# _mode_ardop_port: ardopcf's host port (ardop.env ARDOP_PORT, default 8515). rc 1 if not a port.
_mode_ardop_port() {
  local port
  port="$(_kv_get "$XX_CONFIG_DIR/ardop.env" ARDOP_PORT)" || port=""
  : "${port:=8515}"
  if ! [[ "$port" =~ ^[1-9][0-9]{3,4}$ ]] || [ "$port" -gt 65534 ]; then
    log_error "ARDOP_PORT '$port' in $XX_CONFIG_DIR/ardop.env is not a usable port (1000-65534). Fix it there, or delete the line to use 8515."
    return 1
  fi
  printf '%s\n' "$port"
}

# _mode_ardop_gui_port <host-port>: the web screen's port, by ardopcf's convention the host
# port minus one. ardopcf 1.0.4.1.3 refuses 8515 and 8516 (the default host port pair), so
# a host port of 8516 gets 8514.
_mode_ardop_gui_port() {
  local g=$(( $1 - 1 ))
  case "$g" in 8515|8516) g=8514 ;; esac
  printf '%s\n' "$g"
}

# _mode_ardop_url: the ARDOP web screen address, from the current ardop.env.
_mode_ardop_url() {
  local port
  port="$(_mode_ardop_port)" || return 1
  printf 'http://localhost:%s\n' "$(_mode_ardop_gui_port "$port")"
}

# The user asked for ARDOP's web screen (`amrron mode gui`); `mode gui off` removes it.
_mode_gui_file() { printf '%s/ardop-gui\n' "$XX_STATE_DIR"; }

# _mode_gui_allowed: rc 0 when the web screen may run: ufw is on, refuses incoming
# connections by default and no rule opens the screen's port or ardopcf's host ports
# (lib/harden.sh harden_fw_ports_closed). Asks ufw through sudo.
_mode_gui_allowed() {
  local port
  port="$(_mode_ardop_port)" || return 1
  harden_fw_ports_closed "$(_mode_ardop_gui_port "$port")" "$port" "$((port + 1))"
}

# _mode_gui_allowed_nosudo: rc 0 when the firewall still looks as it did when amrron checked it
# for the web screen (the start script's test, readable without root).
_mode_gui_allowed_nosudo() {
  local run stamp
  run="$(_mode_ardop_run)"
  # The stamp recorded in the start script: the quoted value on its user6.rules line.
  stamp="$(grep -F 'user6.rules' "$run" 2>/dev/null | sed -n "s/.* = '\([^']*\)' \] || ok=0\$/\1/p")" || return 1
  [ -n "$stamp" ] && [ "$stamp" != none ] || return 1
  grep -qx 'ENABLED=yes' "$(_mode_ufw_conf)" 2>/dev/null || return 1
  grep -Eqx 'DEFAULT_INPUT_POLICY="(DROP|REJECT)"' "$(_mode_ufw_defaults)" 2>/dev/null || return 1
  systemctl is-active --quiet ufw.service >/dev/null 2>&1 || return 1
  [ "$(_mode_ufw_stamp)" = "$stamp" ]
}

# _mode_gui_refusal: why the web screen is not allowed, with the fix.
_mode_gui_refusal() {
  local port g
  port="$(_mode_ardop_port)" || port=8515
  g="$(_mode_ardop_gui_port "$port")"
  printf "ARDOP's screen (port %s) is shared with every network this computer joins (ardopcf cannot keep it to this computer), so it only runs while the firewall is on, blocks incoming connections by default, and has no rule opening ports %s or %s-%s. %s\n" \
    "$g" "$g" "$port" "$((port + 1))" "$(harden_fw_fix)"
}

# mode_gui_check: rc 0 (quiet) unless the running ARDOP unit has its web screen on and the
# firewall no longer allows it; then print the warning with the fix and return 1. Used by
# `mode status` (and `amrron doctor`). The unit's start script drops -G at its next start anyway.
# --no-sudo (`amrron doctor`, which never runs sudo): judge by the same world-readable signs the
# unit's start script checks (ufw on, incoming refused by default, ufw.service running, rule
# files unchanged since amrron last checked); a changed rule file counts as a problem.
# shellcheck disable=SC2120  # the optional --no-sudo comes from cmd/doctor.sh
mode_gui_check() {
  grep -q -- ' -G ' "$(modes_unit_dir)/$(_mode_unit_name ardop)" 2>/dev/null || return 0
  if [ "${1:-}" = --no-sudo ]; then
    _mode_gui_allowed_nosudo && return 0
  else
    _mode_gui_allowed && return 0
  fi
  ui_fail "Warning: ARDOP's screen is on but the firewall no longer keeps it in. $(_mode_gui_refusal) Or turn the screen off: $XX_PREFIX mode gui off"
  return 1
}

# _mode_alsa_pulse_ok: rc 0 when the ALSA PulseAudio plugin (libasound2-plugins) is there.
# It also works with PipeWire (through pipewire-pulse).
_mode_alsa_pulse_ok() { [ -e "${XX_ALSA_CONF_D:-/usr/share/alsa/alsa.conf.d}/50-pulseaudio.conf" ]; }

# _mode_ardop_args <mode> <keyed 0|1>: print ardopcf's arguments. Run after _tpl_load_radio.
# Port/audio come from the rendered ardop.env when there is one, else radio.conf.
# Keyed (cat or rts): ardopcf keys the radio by sending rigctld's T 1 / T 0 over the pseudo
# serial port of the ardop-cat unit (socat to 127.0.0.1:4532). ardopcf 1.0.4.1.3 has no
# network CAT target (docs/Commandline_options.md: -c is a serial port only), and its
# undocumented "-p host:port" Hamlib PTT is never acted on in src/linux/ALSASound.c, so the
# bridge is the only way that keeps rigctld the one process that opens the radio's port.
# -G: ardopcf's built-in web screen (host port minus one, usually 8514), only when
# _MODE_ARDOP_GUI=1 (set by mode_start after _mode_gui_allowed). ardopcf binds it, like its
# host port, on every network interface with no option to limit that, so it is opt-in.
# Tri-Mode: ardopcf shares the sound card with fldigi and JS8Call through the desktop sound
# system (ALSA "pulse" PCM, as AmRRON's Tri-Mode does), on the radio's device when known.
# ardopcf copies device names into 80-byte buffers unchecked, so longer names are refused.
_mode_ardop_args() {
  local mode="$1" keyed="${2:-0}" envf="$XX_CONFIG_DIR/ardop.env" port cap play v out=""
  port="$(_mode_ardop_port)" || return 1
  if [ "$mode" = trimode ]; then
    # Plain "pulse": the radio's device names go in PULSE_SOURCE/PULSE_SINK (_mode_ardop_pulse),
    # because "pulse:DEVICE=<name>" passes ardopcf's 79-character limit for most USB codecs.
    cap=pulse; play=pulse
  else
    cap="$(_kv_get "$envf" ARDOP_CAPTURE)" || cap=""
    play="$(_kv_get "$envf" ARDOP_PLAYBACK)" || play=""
    : "${cap:=$XX_AUDIO_IN}" "${play:=$XX_AUDIO_OUT}"
  fi
  for v in "$cap" "$play" "$XX_LOG_DIR"; do
    if ! _mode_safe "$v"; then
      log_error "Audio or port setting '$v' has characters that cannot go in a service file. Run '$XX_PREFIX radio' again to pick the device."
      return 1
    fi
  done
  for v in "$cap" "$play"; do
    if [ "${#v}" -gt 79 ]; then
      log_error "The sound device name '$v' is too long for ardopcf (79 characters at most). Run '$XX_PREFIX radio' again, or set ARDOP_CAPTURE/ARDOP_PLAYBACK in $envf to a short name such as plughw:1,0."
      return 1
    fi
  done
  # -G first (amrron-ardop-run finds it anywhere, this is belt and braces).
  if [ "${_MODE_ARDOP_GUI:-0}" = 1 ]; then out="-G $(_mode_ardop_gui_port "$port") "; fi
  if [ "$keyed" = 1 ]; then out+="-c $_MODE_ARDOP_PTY:38400 -k $_MODE_ARDOP_KEY -u $_MODE_ARDOP_UNKEY "; fi
  printf '%s\n' "$out-l $XX_LOG_DIR $port $cap $play"
}

# _mode_ardop_pulse <mode> <IN|OUT>: in Tri-Mode, the desktop sound device name ardopcf's
# "pulse" device opens (the unit's PULSE_SOURCE/PULSE_SINK); empty in other modes. rc 1 when
# the name cannot go in a service file.
_mode_ardop_pulse() {
  local v=""
  if [ "$1" = trimode ]; then
    if [ "$2" = IN ]; then v="${XX_AUDIO_PULSE_IN:-}"; else v="${XX_AUDIO_PULSE_OUT:-}"; fi
  fi
  if [ -n "$v" ] && ! _mode_safe "$v"; then
    log_error "Sound device name '$v' has characters that cannot go in a service file. Run '$XX_PREFIX radio' again to pick the device."
    return 1
  fi
  printf '%s\n' "$v"
}

# _mode_ardop_run: the script the ardop unit runs (it starts ardopcf; see _mode_write_ardop_run).
_mode_ardop_run() { printf '%s/bin/amrron-ardop-run\n' "$XX_DATA_DIR"; }

# _mode_ufw_paths: ufw's world-readable settings and its rule files (the rule files themselves
# are root-only, but their change times can be read by anyone).
_mode_ufw_conf() { printf '%s\n' "${XX_UFW_CONF:-/etc/ufw/ufw.conf}"; }
_mode_ufw_defaults() { printf '%s\n' "${XX_UFW_DEFAULTS:-/etc/default/ufw}"; }
_mode_ufw_rules_dir() { printf '%s\n' "${XX_UFW_RULES_DIR:-/etc/ufw}"; }

# _mode_ufw_stamp: change times of ufw's user rule files, as the ardop start script compares them.
_mode_ufw_stamp() {
  local d
  d="$(_mode_ufw_rules_dir)"
  stat -c %Y "$d/user.rules" "$d/user6.rules" 2>/dev/null | tr '\n' ' '
}

# _mode_write_ardop_run: write the start script for ardopcf. It drops -G (the web screen, which
# ardopcf shares with every network) at every start or restart unless the firewall still looks
# as it did when amrron checked it with `ufw status`: ufw switched on (ufw.conf), incoming refused
# by default (/etc/default/ufw), ufw.service running, and the rule files not changed since. A user
# service cannot run `ufw status` (root only), so a changed rule file always means "re-check".
_mode_write_ardop_run() {
  local f v
  f="$(_mode_ardop_run)"
  XX_UFW_CONF_PATH="$(_mode_ufw_conf)"; XX_UFW_DEFAULTS_PATH="$(_mode_ufw_defaults)"; XX_UFW_RULES_PATH="$(_mode_ufw_rules_dir)"
  XX_UFW_STAMP="$(_mode_ufw_stamp)"
  # No rule files to stat: a stamp no start can match, so the screen stays off.
  [ -n "${XX_UFW_STAMP// /}" ] || XX_UFW_STAMP=none
  for v in "$f" "$XX_UFW_CONF_PATH" "$XX_UFW_DEFAULTS_PATH" "$XX_UFW_RULES_PATH" "$XX_RIGCTL_BIN"; do
    _mode_safe "$v" || { log_error "Path '$v' has characters that cannot go in a service file."; return 1; }
  done
  template_render "$(_tpl_dir)/amrron-ardop-run.sh.tmpl" "$f"
}

# _mode_validate <mode> <units…>: in a subshell, check the radio settings every unit will use
# and that the serial devices exist. Prints one fix per problem; rc 1 on any.
_mode_validate() {
  local mode="$1"
  shift
  (
    local u d keyed=0
    case " $* " in *" ardop-cat "*) keyed=1 ;; esac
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
        ardop) _mode_ardop_args "$mode" "$keyed" >/dev/null || exit 1 ;;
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
      ardop-cat)
        if ! command -v "${XX_SOCAT_BIN:-socat}" >/dev/null 2>&1; then
          ui_fail "socat was not found. ardopcf needs it to key the radio through rigctld. Install it with: sudo apt install socat"
          bad=1
        fi
        # Not fatal: ARDOP still works, but nothing un-keys the radio if ardopcf dies mid-transmit.
        if [ ! -x "${XX_RIGCTL_BIN:-${bin%/*}/rigctl}" ]; then
          log_warn "Hamlib's rigctl (${XX_RIGCTL_BIN:-${bin%/*}/rigctl}) is missing, so the radio cannot be un-keyed automatically if ARDOP stops while transmitting. Fix: install it with: $XX_PREFIX setup --only hamlib."
        fi ;;
      ardop)
        if [ "$m" = trimode ] && ! _mode_alsa_pulse_ok; then
          ui_fail "Tri-Mode shares the sound card through the desktop sound system, and its ALSA plugin is missing. Install it with: sudo apt install libasound2-plugins"
          bad=1
        fi
        if [ "$m" = trimode ] && { [ -z "$(_mode_conf XX_AUDIO_PULSE_IN)" ] || [ -z "$(_mode_conf XX_AUDIO_PULSE_OUT)" ]; }; then
          ui_fail "Tri-Mode picks the radio's sound card in the desktop sound system by name, and radio.conf does not have those names yet. Fix: plug in and power on the radio, run: $XX_PREFIX radio (it finds them), then: $XX_PREFIX mode trimode"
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

# mode_render <mode> <units…>: write the unit files (runs in a subshell, nothing leaks).
# shellcheck disable=SC2034  # the XX_* values set here are read by the template expander
mode_render() {
  local m="$1"
  shift
  (
    local u dir keyed=0
    case " $* " in *" ardop-cat "*) keyed=1 ;; esac
    XX_ARDOP_KEYED="$keyed"
    dir="$(modes_unit_dir)"
    mkdir -p "$dir" || { ui_fail "Could not create $dir. Check permissions on your home folder."; exit 1; }
    _tpl_load_radio
    XX_RIGCTLD_BIN="${XX_RIGCTLD_BIN:-/usr/local/bin/rigctld}"
    # Hamlib's rigctl, installed next to rigctld: un-keys the radio after ardopcf or the bridge stops.
    XX_RIGCTL_BIN="${XX_RIGCTL_BIN:-${XX_RIGCTLD_BIN%/*}/rigctl}"
    XX_ARDOP_PULSE_IN=""; XX_ARDOP_PULSE_OUT=""; XX_ARDOP_RUN=""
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
        ardop)
          XX_ARDOP_ARGS="$(_mode_ardop_args "$m" "$keyed")" || exit 1
          XX_ARDOP_PULSE_IN="$(_mode_ardop_pulse "$m" IN)" || exit 1
          XX_ARDOP_PULSE_OUT="$(_mode_ardop_pulse "$m" OUT)" || exit 1
          _mode_write_ardop_run || exit 1
          XX_ARDOP_RUN="$(_mode_ardop_run)" ;;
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

# _mode_launch <app> [VAR=value…]: start a GUI app detached (with those environment
# variables), unless it is already running.
_mode_launch() {
  local app="$1"
  shift
  if _mode_app_running "$app"; then ui_note "$app is already running."; return 0; fi
  if ! command -v "$app" >/dev/null 2>&1; then
    ui_fail "$app is not installed. Install it with: $XX_PREFIX setup --only $app"
    return 1
  fi
  setsid -f env "$@" "$app" >/dev/null 2>&1 < /dev/null || { ui_fail "Could not start $app."; return 1; }
  ui_ok "Started $app."
}

# _mode_app_env <mode>: print VAR=value lines for the apps this mode launches. Tri-Mode:
# PULSE_SOURCE/PULSE_SINK point programs that use the desktop sound system's default device
# (fldigi set to PulseAudio) at the radio's sound card.
_mode_app_env() {
  local v
  [ "$1" = trimode ] || return 0
  v="$(_mode_conf XX_AUDIO_PULSE_IN)" || v=""
  if [ -n "$v" ] && _mode_safe "$v"; then printf 'PULSE_SOURCE=%s\n' "$v"; fi
  v="$(_mode_conf XX_AUDIO_PULSE_OUT)" || v=""
  if [ -n "$v" ] && _mode_safe "$v"; then printf 'PULSE_SINK=%s\n' "$v"; fi
}

# Tri-Mode sound for fldigi. fldigi's AUDIOIO (src/include/configuration.h): 1 = PortAudio
# (our template: the radio card directly, "(hw:N,D)", which locks it), 2 = PulseAudio. Its
# PulseAudio backend opens the default device (src/soundcard/sound.cxx: pa_simple_new with
# device NULL), and libpulse lets $PULSE_SOURCE/$PULSE_SINK override the default
# (pulse-client.conf(5)), so fldigi launched with those lands on the radio card while
# JS8Call and ardopcf share it. Only Tri-Mode switches it; leaving Tri-Mode switches back.
_mode_fldigi_cfg() { printf '%s/.fldigi/fldigi_def.xml\n' "$HOME"; }
_mode_fldigi_flag() { printf '%s/fldigi-shared-audio\n' "$XX_STATE_DIR"; }
_mode_fldigi_shared() { grep -q '<AUDIOIO>2</AUDIOIO>' "$(_mode_fldigi_cfg)" 2>/dev/null; }

# _mode_fldigi_set_audio <1|2>: change only fldigi's AUDIOIO (the xml merge keeps the rest).
_mode_fldigi_set_audio() {
  (
    local d rc=0
    d="$(mktemp -d)" || { ui_fail "Could not create a temporary folder. Check free disk space."; exit 1; }
    printf '<AUDIOIO>%s</AUDIOIO>\n' "$1" > "$d/fldigi_def.xml.tmpl" || rc=1
    if [ "$rc" = 0 ]; then template_render "$d/fldigi_def.xml.tmpl" "$(_mode_fldigi_cfg)" || rc=1; fi
    rm -rf "$d"
    exit "$rc"
  )
}

# _mode_wait_closed <app>: give a closed app $XX_MODE_KILL_WAIT (5) seconds to exit, so
# the settings it saves on the way out are written before ours.
_mode_wait_closed() {
  local i=0 limit="${XX_MODE_KILL_WAIT:-5}"
  while [ "$i" -lt $((limit * 5)) ] && _mode_app_running "$1"; do sleep 0.2; i=$((i + 1)); done
}

# _mode_fldigi_tri_on: before Tri-Mode launches fldigi, switch it to the shared sound.
_mode_fldigi_tri_on() {
  [ -f "$(_mode_fldigi_cfg)" ] || return 0
  _mode_fldigi_shared && return 0
  _mode_fldigi_set_audio 2 || { ui_fail "Could not switch fldigi to the shared sound. Fix: check $(_mode_fldigi_cfg) can be written, then run: $XX_PREFIX mode trimode"; return 1; }
  : > "$(_mode_fldigi_flag)" || { ui_fail "Could not write $(_mode_fldigi_flag). Check free disk space."; return 1; }
  ui_ok "fldigi now shares the radio's sound card with JS8Call and ardopcf (back to its own setting when you leave Tri-Mode)."
}

# mode_fldigi_reapply: while Tri-Mode has fldigi on the shared sound (its flag file exists),
# put AUDIOIO 2 back after the app templates were rendered again (`amrron radio`/`user`
# re-merge AUDIOIO 1 from fldigi_def.xml.tmpl). rc 0 when there is nothing to do.
mode_fldigi_reapply() {
  [ -e "$(_mode_fldigi_flag)" ] || return 0
  [ -f "$(_mode_fldigi_cfg)" ] || return 0
  _mode_fldigi_shared && return 0
  _mode_fldigi_set_audio 2 || { ui_fail "Could not keep fldigi on Tri-Mode's shared sound. Fix: run: $XX_PREFIX mode trimode"; return 1; }
}

# _mode_fldigi_tri_off: after Tri-Mode, put fldigi back on its direct sound card (only if
# Tri-Mode changed it, and only while fldigi is closed: it saves its settings on exit).
_mode_fldigi_tri_off() {
  [ -e "$(_mode_fldigi_flag)" ] || return 0
  if _mode_app_running fldigi; then
    ui_note "fldigi is still open with Tri-Mode's shared sound; its own sound setting comes back the next time you switch mode with fldigi closed."
    return 0
  fi
  if _mode_fldigi_shared; then
    _mode_fldigi_set_audio 1 || { ui_fail "Could not put fldigi back on its own sound card. Fix: in fldigi open Configure > Sound Card > Devices and choose PortAudio."; return 1; }
  fi
  rm -f "$(_mode_fldigi_flag)" || { ui_fail "Could not remove $(_mode_fldigi_flag)."; return 1; }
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

# ---- no callsign yet (NOCALL): listen only ----
# Every mode still starts so the operator can listen. The app configs never transmit by
# themselves without a callsign (Dire Wolf refuses beacons, digipeating and IGate with
# NOCALL; JS8Call's auto-reply is written off; Pat's listen list is empty), so the only
# refusal is Pat set to answer other stations by itself.

# _mode_nocall: rc 0 when no callsign is saved (NOCALL, or none at all).
_mode_nocall() {
  local c
  # _kv_get returns 1 when user.conf or the key is missing: no callsign either.
  c="$(_kv_get "$XX_CONFIG_DIR/user.conf" XX_CALL)" || c=""
  id_is_nocall "$c"
}

# _mode_pat_auto: print what makes Pat transmit by itself, rc 0 if anything does:
#   "listen"   a radio listener in its "listen" list: Pat v1.1.0 app/listen.go enables ardop,
#              ax25 (ax25+agwpe, ax25+linux), varahf, varafm and pactor listeners, which answer
#              incoming connections (ax25 also sends its beacon). "telnet" is internet only.
#   "schedule" a non-empty "schedule" (cfg/config.go: cron-like commands, e.g. connect).
# Without jq (needed for Pat's settings anyway) nothing can be read: rc 1.
_mode_pat_auto() {
  local f="${XDG_CONFIG_HOME:-$HOME/.config}/pat/config.json"
  [ -f "$f" ] || return 1
  command -v jq >/dev/null 2>&1 || return 1
  jq -er '[ (if ([(.listen // [])[] | ascii_downcase | split(",")[] | select(. != "" and . != "telnet")] | length) > 0 then "listen" else empty end),
            (if ((.schedule // {}) | length) > 0 then "schedule" else empty end) ]
          | if length > 0 then join(" and ") else error("none") end' "$f" 2>/dev/null
}

# _mode_nocall_gate <mode>: without a callsign, refuse a mode that would transmit by itself.
_mode_nocall_gate() {
  _mode_nocall || return 0
  local why
  case " $(mode_units_for "$1" | tr '\n' ' ') " in
    *" pat "*)
      if why="$(_mode_pat_auto)"; then
        ui_fail "No callsign set, and Pat is set to transmit by itself (\"$why\" in its settings: answering other stations over the radio, or connecting on a timer). Nothing was started."
        printf '    Fix: empty "listen" (telnet may stay) and "schedule" in %s (Pat web page > Config), or save your callsign with: %s user --edit\n' "${XDG_CONFIG_HOME:-$HOME/.config}/pat/config.json" "$XX_PREFIX" >&2
        return 1
      fi ;;
  esac
}

# _mode_nocall_notes <mode>: the listen-only note, plus what to leave alone in this mode;
# the grid note for the modes ARIM, gARIM and vARIM use (ARDOP or VARA) when no grid is saved.
_mode_nocall_notes() {
  local g
  case " $(mode_units_for "$1" | tr '\n' ' ') " in
    *" ardop "*|*" vara-hf "*)
      g="$(_kv_get "$XX_CONFIG_DIR/user.conf" XX_GRID)" || g=""
      [ -n "$g" ] || id_nogrid_note ;;
  esac
  _mode_nocall || return 0
  id_nocall_note
  case "$1" in
    winlink-*) ui_note "Pat only transmits when you press Connect: leave it until you have your callsign." ;;
    aprs) ui_note "In YAAC, leave beacons and transmitting off until you have your callsign." ;;
  esac
}

# mode_start <mode>: switch to the mode. rc 0 ok, 1 refused/failed.
mode_start() {
  local m="$1" u a n="" app f
  local -a new=() present=() stop=() apps=() conflicts=() names=() restart=()
  local -A before=()
  _MODE_ARDOP_GUI=0
  if [ ! -f "$XX_CONFIG_DIR/radio.conf" ]; then
    ui_fail "No radio is set up yet. run: $XX_PREFIX radio first"
    return 1
  fi
  mode_session_ok || return 1
  _mode_nocall_gate "$m" || return 1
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
  # Tri-Mode: an fldigi already open on the radio card directly must restart to share it.
  if [ "$m" = trimode ] && _mode_app_running fldigi && ! _mode_fldigi_shared; then conflicts+=(fldigi); fi
  if [ "${#conflicts[@]}" -gt 0 ]; then
    if ! _mode_confirm "${conflicts[*]} is running and holds the radio's audio or serial port. Close it for $m?"; then
      ui_note "Nothing was changed. Close ${conflicts[*]} yourself, then run: $XX_PREFIX mode $m"
      return 1
    fi
    for a in "${conflicts[@]}"; do
      if ! pkill -x "$a"; then log_info "mode: $a had already closed"; fi
    done
    case " ${conflicts[*]} " in *" fldigi "*) _mode_wait_closed fldigi ;; esac
  fi
  # ARDOP's web screen: only when asked for and the firewall keeps it to this computer.
  case " ${new[*]} " in
    *" ardop "*)
      if [ -e "$(_mode_gui_file)" ]; then
        if _mode_gui_allowed; then _MODE_ARDOP_GUI=1; else ui_note "ARDOP's screen stays off this time. $(_mode_gui_refusal)"; fi
      fi ;;
  esac
  # From here the old mode is being taken apart: never leave its name behind if we fail.
  if [ -e "$(_mode_file)" ]; then rm -f "$(_mode_file)" || { ui_fail "Could not clear $(_mode_file)."; return 1; }; fi
  mode_stop_units "${stop[@]}" || return 1
  if [ "${#new[@]}" -gt 0 ]; then
    mode_render "$m" "${new[@]}" || return 1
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
  _mode_notes "$m" ui_note
  _mode_nocall_notes "$m"
  case " ${new[*]} " in
    *" ardop "*)
      _mode_firewall_on || ui_note "ardopcf accepts connections from your local network; turn on the firewall with \`$XX_PREFIX harden\`."
      if [ "$_MODE_ARDOP_GUI" = 1 ]; then ui_note "ARDOP's own screen (signal, levels): $(_mode_ardop_url) or run: $XX_PREFIX mode gui"; fi ;;
  esac
  if [ "$m" = trimode ]; then _mode_fldigi_tri_on || return 1; else _mode_fldigi_tri_off || return 1; fi
  read -r -a apps <<< "${MODE_APPS[$m]}"
  local -a env=()
  while IFS= read -r a; do [ -z "$a" ] || env+=("$a"); done < <(_mode_app_env "$m")
  for app in "${apps[@]}"; do _mode_launch "$app" "${env[@]}" || return 1; done
}

_MODE_VARA_NOTE="In VARA, set PTT to none/VOX: Pat keys the radio through rigctld."
# _mode_trimode_note: the Tri-Mode note, with ARDOP's port from ardop.env.
_mode_trimode_note() {
  local port
  port="$(_mode_ardop_port 2>/dev/null)" || port=8515
  printf '%s\n' "Tri-Mode: ARDOP (for ARIM and gARIM on localhost:$port), fldigi and JS8Call all listen at once. Transmit with one program at a time: wait until the others are quiet. Whenever ARDOP (or its keying bridge, or rigctld) stops or restarts, it un-keys the radio (T 0), which cuts a fldigi or JS8Call transmission in progress at that moment. For Winlink with Pat use: $XX_PREFIX mode winlink-ardop"
}
_MODE_PACKET_NOTE="Packet: Dire Wolf is your TNC. Programs such as QtTermTCP connect to it over KISS on TCP port 8001 or AGW on port 8000.
  For the Linux AX.25 tools (sudo apt install ax25-tools ax25-apps):
    1. Once: add a port line to /etc/ax25/axports, for example: radio YOURCALL-1 1200 255 2 Packet
    2. Each time: sudo kissattach /tmp/kisstnc radio   (/tmp/kisstnc is Dire Wolf's KISS serial port)
    3. Connect: axcall radio THEIRCALL-SSID"

# _mode_notes <mode> <printer>: the mode's standing notes (start and status).
_mode_notes() {
  case "$1" in
    winlink-vara) "$2" "$_MODE_VARA_NOTE" ;;
    trimode) "$2" "$(_mode_trimode_note)" ;;
    packet) "$2" "$_MODE_PACKET_NOTE" ;;
  esac
}

_mode_print_note() { printf '  Note: %s\n' "$1"; }

# mode_gui [on|off]: turn ARDOP's web screen on (only while the firewall allows it, see
# _mode_gui_allowed) and open it in the browser; "off" turns it off. A running ARDOP mode
# is restarted through mode_start so ardopcf gets (or loses) -G.
mode_gui() {
  local act="${1:-on}" url m="" unit
  unit="$(modes_unit_dir)/$(_mode_unit_name ardop)"
  m="$(mode_active)" || m=""
  case "$act" in
    off)
      if [ -e "$(_mode_gui_file)" ]; then rm -f "$(_mode_gui_file)" || { ui_fail "Could not remove $(_mode_gui_file)."; return 1; }; fi
      if [ -n "$m" ] && [ -e "$unit" ] && grep -q -- ' -G ' "$unit"; then mode_start "$m" || return 1; fi
      ui_ok "ARDOP's screen is off."
      return 0 ;;
    on) ;;
    *) printf 'Unknown gui action: %s (use on or off)\n' "$act" >&2; return 2 ;;
  esac
  if ! _mode_gui_allowed; then
    ui_fail "$(_mode_gui_refusal) Nothing changed."
    return 1
  fi
  if ! { mkdir -p "$XX_STATE_DIR" && : > "$(_mode_gui_file)"; }; then
    ui_fail "Could not write $(_mode_gui_file). Check free disk space."; return 1
  fi
  url="$(_mode_ardop_url)" || return 1
  if [ -z "$m" ] || [ ! -e "$unit" ]; then
    ui_ok "ARDOP's screen is on. It appears at $url once ARDOP runs."
    ui_note "Start ARDOP with: $XX_PREFIX mode winlink-ardop (or: $XX_PREFIX mode trimode), then run: $XX_PREFIX mode gui"
    return 0
  fi
  if ! grep -q -- ' -G ' "$unit"; then mode_start "$m" || return 1; fi
  if command -v xdg-open >/dev/null 2>&1 && xdg-open "$url" >/dev/null 2>&1; then
    ui_ok "Opened ARDOP's screen: $url"
    return 0
  fi
  ui_note "Could not open a web browser from here. Open this address in your browser: $url"
}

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
        case " ${running[*]} " in *" fldigi "*) _mode_wait_closed fldigi ;; esac
      else
        ui_note "Left ${running[*]} running."
      fi
    fi
  fi
  _mode_fldigi_tri_off || return 1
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
  case " $(mode_units_for "$m" | tr '\n' ' ') " in
    *" ardop "*)
      if grep -q -- ' -G ' "$(modes_unit_dir)/$(_mode_unit_name ardop)" 2>/dev/null; then
        printf '  ARDOP screen: %s (open it with: %s mode gui)\n' "$(_mode_ardop_url || printf 'see ardop.env')" "$XX_PREFIX"
        mode_gui_check || true  # allow-fail: a warning in the status, not a failure of it
      else
        printf '  ARDOP screen: off (turn it on with: %s mode gui; needs the firewall on)\n' "$XX_PREFIX"
      fi ;;
  esac
  _mode_notes "$m" _mode_print_note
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
