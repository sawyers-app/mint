# shellcheck shell=bash
# shellcheck disable=SC2034  # XX_T_* and XX_WINLINK_PASS are read indirectly (${!name}) by _tpl_expand
# Config templating for the radio apps: identity + radio profile -> app config files.
#
# Templates live in config/templates/*.tmpl and use {{VAR}} placeholders. A template
# line that starts with {{! is a comment for maintainers (upstream source checked,
# notes) and is dropped before rendering, so JSON templates can carry them too.
#
# Rendering a template yields the full desired file. When the destination already
# exists only the keys the template manages are changed and everything else the user
# has there is kept:
#   ini    [section] key=value, replaced inside the right section (pure Bash)
#   json   deep merge with jq (an empty secure_login_password never wipes a real one);
#          a new file starts from <template>.defaults when there is one (see _tpl_json_merge)
#   xml    one <ELEMENT>text</ELEMENT> per line: element text replaced (fldigi)
#   colon  key:value lines (flrig, flmsg, flamp: FLTK preferences)
#   eq     KEY=VALUE lines (ardop.env)
#   dw     Dire Wolf directive lines (first word is the key)
# Missing managed lines are appended (xml: before the closing root tag).
#
# Sourced, never executed. Needs core.sh (paths, log_*), identity.sh (_kv_get,
# id_load, secret_get) and state.sh (state_get).

_TPL_BAUDS="300 600 1200 2400 4800 9600 19200 38400 57600 115200 230400 460800"

_tpl_dir() { printf '%s\n' "${XX_TEMPLATE_DIR:-$XX_REPO_DIR/config/templates}"; }

# ---- placeholder expansion ----

# _tpl_escape <xml|json|ini|raw> <value>: sets _TPL_ESC.
_tpl_escape() {
  local v="$2" amp='&amp;' lt='&lt;' gt='&gt;' quot='&quot;' apos='&apos;'
  local bs=$'\\\\' dq=$'\\"' tab=$'\\t' cr=$'\\r'
  case "$1" in
    xml)
      v="${v//&/"$amp"}"; v="${v//</"$lt"}"; v="${v//>/"$gt"}"
      v="${v//\"/"$quot"}"; v="${v//\'/"$apos"}"
      ;;
    json)
      v="${v//\\/"$bs"}"; v="${v//\"/"$dq"}"
      v="${v//$'\t'/"$tab"}"; v="${v//$'\r'/"$cr"}"
      ;;
    ini)
      # Qt QSettings rules: a leading @ is doubled; a value with , ; " \ or leading/
      # trailing space is double-quoted with \ and " backslash-escaped (an unquoted
      # comma would be read back as a string list).
      if [[ "$v" == @* ]]; then v="@$v"; fi
      if [[ "$v" == *[,\;\"\\]* || "$v" == " "* || "$v" == *" " ]]; then
        v="${v//\\/"$bs"}"; v="${v//\"/"$dq"}"
        v="\"$v\""
      fi
      ;;
  esac
  _TPL_ESC="$v"
}

# _tpl_expand <text> <xml|json|raw>: replace every {{VAR}} from the shell/environment.
# Sets _TPL_OUT. Fails (naming every offender) on an unset variable or a value that
# contains a line break. Values are never re-scanned, so a value like "{{X}}" is inert.
_tpl_expand() {
  local rest="$1" mode="$2" out="" tok name val pre missing="" badnl=""
  local re='\{\{([A-Za-z_][A-Za-z0-9_]*)\}\}'
  while [[ "$rest" =~ $re ]]; do
    tok="${BASH_REMATCH[0]}"
    name="${BASH_REMATCH[1]}"
    pre="${rest%%"$tok"*}"
    rest="${rest#*"$tok"}"
    out+="$pre"
    if [ -z "${!name+x}" ]; then
      missing+=" $name"
      continue
    fi
    val="${!name}"
    if [[ "$val" == *$'\n'* ]]; then
      badnl+=" $name"
      continue
    fi
    _tpl_escape "$mode" "$val"
    out+="$_TPL_ESC"
  done
  out+="$rest"
  if [ -n "$missing" ]; then
    log_error "A config template needs a value that is not set:$missing. Run '${XX_PREFIX:-amrron} user' (name, callsign, grid) or '${XX_PREFIX:-amrron} radio', then try again."
    return 1
  fi
  if [ -n "$badnl" ]; then
    log_error "A value contains a line break, which config files cannot hold:$badnl. Re-enter it on one line and try again."
    return 1
  fi
  _TPL_OUT="$out"
}

# ---- derived values ----

# _tpl_derive: from XX_RIG_* / XX_PTT_* / XX_CAT_DEV / XX_AUDIO_* build the XX_T_*
# helper variables the templates use.
# CAT ownership (station-wide rule): rigctld (the amrron-rigctld unit) is the only program
# that opens the radio's serial port. When the radio has CAT (a real Hamlib model and a CAT
# device) apps reach it as Hamlib's "NET rigctl" rig (model 2) on 127.0.0.1:4532.
# Audio: XX_AUDIO_ALSA_* (plughw:CARD=...) for Dire Wolf/ardopcf, XX_AUDIO_PULSE_* (PipeWire/
# PulseAudio node names) for WSJT-X/JS8Call, XX_AUDIO_PA_* (PortAudio names) for fldigi;
# XX_AUDIO_IN/OUT are the older names of the ALSA pair. Sources that are unset derive nothing (a
# template needing them then fails naming the variable). Bad values fail with a fix.
_tpl_derive() {
  local b i=0 found=""
  unset XX_T_BAUD_IDX XX_T_PTT_CAT XX_T_PTT_RTS XX_T_PTT_ENUM XX_T_PTT_PORT \
        XX_T_PAT_PTT XX_T_DW_PTT_LINE XX_T_ARDOP_CAT XX_T_ARDOP_PTT XX_T_USE_RIGCTLD XX_T_RIG_NAME XX_T_FLRIG_RIG \
        XX_T_CAT_NET XX_T_HAM_MODEL XX_T_HAM_DEV XX_T_HAM_PTT XX_T_PTT_RIGCTLD XX_T_ALSA_IN XX_T_ALSA_OUT \
        XX_T_PULSE_IN XX_T_PULSE_OUT XX_T_PA_IN XX_T_PA_OUT XX_T_PAT_VOX
  if [ -n "${XX_RIG_BAUD:-}" ]; then
    for b in $_TPL_BAUDS; do
      if [ "$b" = "$XX_RIG_BAUD" ]; then found="$i"; fi
      i=$((i + 1))
    done
    if [ -z "$found" ]; then
      log_error "XX_RIG_BAUD is '$XX_RIG_BAUD', which is not a standard serial speed. Use one of: $_TPL_BAUDS (edit ${XX_CONFIG_DIR:-~/.config}/radio.conf or run '${XX_PREFIX:-amrron} radio' again)."
      return 1
    fi
    XX_T_BAUD_IDX="$found"
  fi
  if [ -n "${XX_RIG_MODEL:-}" ] && ! [[ "$XX_RIG_MODEL" =~ ^[1-9][0-9]*$ ]]; then
    log_error "XX_RIG_MODEL is '$XX_RIG_MODEL', but it must be a Hamlib model number such as 1049. Edit ${XX_CONFIG_DIR:-~/.config}/radio.conf or run '${XX_PREFIX:-amrron} radio' again."
    return 1
  fi
  if [ -n "${XX_FLRIG_RIG:-}" ] && ! [[ "$XX_FLRIG_RIG" =~ ^[A-Za-z0-9][A-Za-z0-9._\ -]*$ ]]; then
    log_error "XX_FLRIG_RIG is '$XX_FLRIG_RIG', which is not a usable flrig rig name (letters, digits, . _ - and spaces only). Edit ${XX_CONFIG_DIR:-~/.config}/radio.conf or run '${XX_PREFIX:-amrron} radio' again."
    return 1
  fi
  if [ -n "${XX_PTT_METHOD:-}" ]; then
    case "$XX_PTT_METHOD" in
      cat)
        XX_T_PTT_CAT=1; XX_T_PTT_RTS=0; XX_T_PTT_ENUM=PTT_method_CAT; XX_T_PTT_PORT=CAT
        XX_T_PAT_PTT=true; XX_T_ARDOP_PTT=""; XX_T_USE_RIGCTLD=1; XX_T_PTT_RIGCTLD=1; XX_T_HAM_PTT=1
        XX_T_DW_PTT_LINE="PTT RIG 2 localhost:4532"
        ;;
      rts)
        case "${XX_PTT_DEV:-none}" in
          none|'')
            log_error "XX_PTT_METHOD is rts but XX_PTT_DEV is not set. Set XX_PTT_DEV to the PTT serial device in ${XX_CONFIG_DIR:-~/.config}/radio.conf, or run '${XX_PREFIX:-amrron} radio' again."
            return 1 ;;
        esac
        # rigctld (-P RTS -p dev) is the only process that opens the port. Every app keys
        # through it exactly as for CAT radios (WSJT-X/JS8Call PTT_method_CAT, fldigi
        # hamlib PTT, Dire Wolf PTT RIG 2, Pat). XX_T_PTT_RTS is only for flrig, which
        # never runs alongside rigctld.
        XX_T_PTT_CAT=0; XX_T_PTT_RTS=1; XX_T_PTT_ENUM=PTT_method_CAT; XX_T_PTT_PORT=CAT
        XX_T_PAT_PTT=true; XX_T_ARDOP_PTT=""; XX_T_USE_RIGCTLD=1; XX_T_PTT_RIGCTLD=1; XX_T_HAM_PTT=1
        XX_T_DW_PTT_LINE="PTT RIG 2 localhost:4532"
        ;;
      vox)
        XX_T_PTT_CAT=0; XX_T_PTT_RTS=0; XX_T_PTT_ENUM=PTT_method_VOX; XX_T_PTT_PORT=""
        XX_T_PAT_PTT=false; XX_T_PAT_VOX=1; XX_T_ARDOP_PTT=""; XX_T_HAM_PTT=0
        XX_T_DW_PTT_LINE="#AMRRON-PTT not used with VOX keying"
        ;;
      *)
        log_error "XX_PTT_METHOD is '$XX_PTT_METHOD'. Use cat, rts or vox (edit ${XX_CONFIG_DIR:-~/.config}/radio.conf or run '${XX_PREFIX:-amrron} radio' again)."
        return 1 ;;
    esac
    # ardopcf -c without key strings does no PTT and would grab the port rigctld holds.
    XX_T_ARDOP_CAT=""
  fi
  # "None" is how WSJT-X/JS8Call name the dummy rig (TransceiverFactory basic_transceiver_name_);
  # "Hamlib NET rigctl" is Hamlib 4.7.2's model 2 (rigs/dummy/netrigctl.c: mfg "Hamlib",
  # model "NET rigctl"), named "<mfg> <model>" like every Hamlib rig in those apps.
  # Apps reach the radio through rigctld when it keys the radio (cat, rts) or when the radio
  # has CAT (a real model and a CAT device): the same rule as mode_wants_rigctld in lib/modes.sh.
  XX_T_CAT_NET=127.0.0.1:4532
  if [ -n "${XX_T_PTT_RIGCTLD:-}" ] \
     || { [ -n "${XX_RIG_MODEL:-}" ] && [ "$XX_RIG_MODEL" != 1 ] && [ "${XX_CAT_DEV:-none}" != none ]; }; then
    XX_T_RIG_NAME="Hamlib NET rigctl"; XX_T_HAM_MODEL=2; XX_T_HAM_DEV="$XX_T_CAT_NET"
  else
    XX_T_RIG_NAME=None; XX_T_HAM_MODEL="${XX_RIG_MODEL:-1}"; XX_T_HAM_DEV="${XX_CAT_DEV:-none}"
  fi
  XX_T_HAM_PTT="${XX_T_HAM_PTT:-0}"
  XX_T_FLRIG_RIG="${XX_FLRIG_RIG:-NONE}"
  XX_T_ALSA_IN="${XX_AUDIO_ALSA_IN:-${XX_AUDIO_IN:-default}}"
  XX_T_ALSA_OUT="${XX_AUDIO_ALSA_OUT:-${XX_AUDIO_OUT:-default}}"
  XX_T_PULSE_IN="${XX_AUDIO_PULSE_IN:-}"
  XX_T_PULSE_OUT="${XX_AUDIO_PULSE_OUT:-}"
  XX_T_PA_IN="${XX_AUDIO_PA_IN:-default}"
  XX_T_PA_OUT="${XX_AUDIO_PA_OUT:-default}"
}

# ---- merging into an existing file (all print the merged file on stdout) ----

# _tpl_line_key <kind> <line>: sets _TPL_KEY to the managed key on that line; rc 1 if none.
_tpl_line_key() {
  local kind="$1" line="$2" k
  local re_open='^[[:space:]]*<([A-Za-z0-9_]+)>'
  local re_empty='^[[:space:]]*<([A-Za-z0-9_]+)[[:space:]]*/>[[:space:]]*$'
  _TPL_KEY=""
  case "$kind" in
    xml)
      if [[ "$line" =~ $re_empty ]]; then _TPL_KEY="${BASH_REMATCH[1]}"; return 0; fi
      if [[ "$line" =~ $re_open ]]; then
        k="${BASH_REMATCH[1]}"
        [[ "$line" == *"</$k>"* ]] || return 1
        _TPL_KEY="$k"; return 0
      fi
      return 1 ;;
    colon)
      [[ "$line" == *:* ]] || return 1
      k="${line%%:*}" ;;
    eq)
      [[ "$line" == *=* ]] || return 1
      k="${line%%=*}" ;;
    dw)
      line="${line#"${line%%[![:space:]]*}"}"
      # \#XX- is the marker older versions wrote; still recognised so an upgrade does not duplicate the PTT line.
      line="${line#\#XX-}"; line="${line#\#AMRRON-}"
      k="${line%%[[:space:]]*}"
      k="${k^^}" ;;
    *) return 1 ;;
  esac
  [[ "$k" =~ ^[A-Za-z0-9_]+$ ]] || return 1
  _TPL_KEY="$k"
}

# _tpl_plain_merge <kind> <existing-file> <rendered-text>
_tpl_plain_merge() {
  local kind="$1" file="$2" line i trimmed indent hit close_seen=0
  _TP_K=(); _TP_L=(); _TP_D=()
  while IFS= read -r line || [ -n "$line" ]; do
    if _tpl_line_key "$kind" "$line"; then
      _TP_K+=("$_TPL_KEY"); _TP_L+=("$line"); _TP_D+=(0)
    fi
  done <<< "$3"
  while IFS= read -r line || [ -n "$line" ]; do
    trimmed="${line#"${line%%[![:space:]]*}"}"
    if [ "$kind" = xml ] && [[ "$trimmed" == "</"*">" ]] && [ "$close_seen" = 0 ]; then
      close_seen=1
      _tpl_plain_flush || return 1
    fi
    hit=""
    if _tpl_line_key "$kind" "$line"; then
      for i in "${!_TP_K[@]}"; do
        if [ "${_TP_K[i]}" = "$_TPL_KEY" ] && [ "${_TP_D[i]}" = 0 ]; then
          if [ "$kind" = xml ]; then
            indent="${line%%[![:space:]]*}"
            printf '%s%s\n' "$indent" "${_TP_L[i]#"${_TP_L[i]%%[![:space:]]*}"}" || return 1
          else
            printf '%s\n' "${_TP_L[i]}" || return 1
          fi
          _TP_D[i]=1
          hit=1
          break
        fi
      done
    fi
    if [ -z "$hit" ]; then printf '%s\n' "$line" || return 1; fi
  done < "$file"
  _tpl_plain_flush
}

# Print managed lines the existing file did not have.
_tpl_plain_flush() {
  local i
  for i in "${!_TP_K[@]}"; do
    if [ "${_TP_D[i]}" = 0 ]; then
      printf '%s\n' "${_TP_L[i]}" || return 1
      _TP_D[i]=1
    fi
  done
}

# _tpl_ini_flush <section>: print managed keys of that section not yet written.
_tpl_ini_flush() {
  local i
  for i in "${!_TI_K[@]}"; do
    if [ "${_TI_S[i]}" = "$1" ] && [ "${_TI_D[i]}" = 0 ]; then
      printf '%s\n' "${_TI_L[i]}" || return 1
      _TI_D[i]=1
    fi
  done
}

# _tpl_ini_merge <existing-file> <rendered-text>
_tpl_ini_merge() {
  local line k i cur="" hit s
  local re_sec='^\[([^]]*)\][[:space:]]*$'
  local -A seen=()
  _TI_S=(); _TI_K=(); _TI_L=(); _TI_D=()
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ "$line" =~ $re_sec ]]; then cur="${BASH_REMATCH[1]}"; continue; fi
    [[ "$line" == *=* ]] || continue
    k="${line%%=*}"
    case "$k" in '#'*|';'*) continue ;; esac
    _TI_S+=("$cur"); _TI_K+=("$k"); _TI_L+=("$line"); _TI_D+=(0)
  done <<< "$2"
  cur=""
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ "$line" =~ $re_sec ]]; then
      _tpl_ini_flush "$cur" || return 1
      cur="${BASH_REMATCH[1]}"
      seen["s:$cur"]=1
      printf '%s\n' "$line" || return 1
      continue
    fi
    hit=""
    if [[ "$line" == *=* ]]; then
      k="${line%%=*}"
      k="${k%"${k##*[![:space:]]}"}"
      for i in "${!_TI_K[@]}"; do
        if [ "${_TI_S[i]}" = "$cur" ] && [ "${_TI_K[i]}" = "$k" ]; then
          printf '%s\n' "${_TI_L[i]}" || return 1
          _TI_D[i]=1
          hit=1
          break
        fi
      done
    fi
    if [ -z "$hit" ]; then printf '%s\n' "$line" || return 1; fi
  done < "$1"
  _tpl_ini_flush "$cur" || return 1
  for i in "${!_TI_K[@]}"; do
    s="${_TI_S[i]}"
    if [ "${_TI_D[i]}" = 0 ] && [ -n "$s" ] && [ -z "${seen["s:$s"]+x}" ]; then
      printf '\n[%s]\n' "$s" || return 1
      _tpl_ini_flush "$s" || return 1
      seen["s:$s"]=1
    fi
  done
}

# JSON addresses that must never be missing or empty, as jq paths. Pat does not fill its
# defaults into an existing config.json: an empty http_addr makes its web page listen on
# every network ("host:port" with no host), and a varahf/varafm block with a rig but no
# addr is refused ("invalid addr format"), so `pat http` would not start.
_tpl_json_ensure() {
  case "$1" in
    pat.json) printf '%s\n' '[["http_addr"],["varahf","addr"],["varahf","bandwidth"],["varafm","addr"],["ardop","addr"]]' ;;
    *) printf '%s\n' '[]' ;;
  esac
}

# _tpl_json_merge <dest> <rendered-text> <defaults-file|""> <ensure-paths> [new]
# Print the JSON to write: the existing dest (or, with "new", the defaults file: the
# complete config the app itself would write) deep-merged with the rendered text, rendered
# values winning (an empty secure_login_password never wipes a real one). Then every
# ensure path still missing or empty gets its value from the defaults file, so a user's
# own address is kept but a missing one is filled in.
# The rendered text reaches jq through a file descriptor, never argv (it may hold a password).
_tpl_json_merge() {
  local dest="$1" defs="${3:-}" ens="${4:-[]}" new="${5:-}" out base
  command -v jq >/dev/null 2>&1 || {
    log_error "jq is needed to update JSON configs and was not found. Install it with: sudo apt install jq"
    return 1
  }
  if [ -n "$new" ]; then base=/dev/null; else base="$dest"; fi
  out="$(jq -n --argjson ens "$ens" --argjson new "$([ -n "$new" ] && printf true || printf false)" \
    --slurpfile d "${defs:-/dev/null}" --slurpfile cur "$base" --slurpfile r <(printf '%s\n' "$2") '
    def ensure($dv): reduce $ens[] as $p (.;
      if (getpath($p) // "") == "" and ($dv | getpath($p)) != null then setpath($p; $dv | getpath($p)) else . end);
    ($d[0] // {}) as $dv
    | (if $new then $dv else ($cur[0] // {}) end)
      * ($r[0] | if $new or (.secure_login_password // null) != "" then . else del(.secure_login_password) end)
    | ensure($dv)' 2>&1)" || {
    if [ -n "$new" ]; then
      log_error "The rendered $dest is not valid JSON (${out%%$'\n'*}). Check the values in user.conf and radio.conf."
    else
      log_error "Could not merge into $dest (is it valid JSON?): ${out%%$'\n'*}. Fix or remove the file (a copy is kept as $dest.amrron-bak once we have touched it) and try again."
    fi
    return 1
  }
  printf '%s\n' "$out"
}

# ---- bookkeeping ----

# Destinations we have already written once: never back those up (the backup is for
# the user's original file only).
_tpl_seen_file() { [ -n "${XX_STATE_DIR:-}" ] && printf '%s/template.seen\n' "$XX_STATE_DIR"; }

_tpl_seen_has() {
  local f
  f="$(_tpl_seen_file)" || return 1
  [ -f "$f" ] && grep -Fxq -- "$1" "$f"
}

_tpl_seen_add() {
  local f
  f="$(_tpl_seen_file)" || return 0
  printf '%s\n' "$1" >> "$f" || log_warn "Could not record $1 in $f. The next render may back it up again; this is harmless."
}

# ---- public API ----

# template_render <tmpl> <dest>: render one template to dest (merge if dest exists).
template_render() {
  local tmpl="${1:-}" dest="${2:-}" base kind emode secret=0 line text tmp dmode merged defs=""
  [ -f "$tmpl" ] || { log_error "Template '$tmpl' was not found. Re-run the installer to restore it."; return 1; }
  [ -n "$dest" ] || { log_error "template_render: no destination given."; return 2; }
  _tpl_derive || return 1
  base="${tmpl##*/}"; base="${base%.tmpl}"
  emode=raw
  case "$base" in
    *.ini) kind=ini; emode=ini ;;
    *.json) kind=json; emode=json ;;
    *.xml) kind=xml; emode=xml ;;
    flrig*.prefs|FLMSG.prefs|FLAMP.prefs) kind="colon" ;;
    *.env) kind=eq ;;
    direwolf.conf) kind=dw ;;
    *) kind=plain ;;
  esac
  if [ "$base" = pat.json ]; then secret=1; fi
  # <name>.defaults next to a JSON template: the app's complete default config, used as the
  # starting point of a brand-new file.
  if [ "$kind" = json ] && [ -f "${tmpl%.tmpl}.defaults" ]; then defs="${tmpl%.tmpl}.defaults"; fi
  text=""
  local re_cond='^\{\{\?([A-Za-z_][A-Za-z0-9_]*)\}\}(.*)$' cv cn
  while IFS= read -r line || [ -n "$line" ]; do
    if [[ "$line" == '{{!'* ]]; then continue; fi
    # {{?VAR}}rest: keep the line (as "rest") only when VAR is set, non-empty and not 0.
    if [[ "$line" =~ $re_cond ]]; then
      cn="${BASH_REMATCH[1]}"
      line="${BASH_REMATCH[2]}"
      cv="${!cn:-}"
      if [ -z "$cv" ] || [ "$cv" = 0 ]; then continue; fi
    fi
    text+="$line"$'\n'
  done < "$tmpl"
  _tpl_expand "$text" "$emode" || return 1
  mkdir -p "$(dirname "$dest")" || { log_error "Could not create the folder for $dest. Check permissions on your home folder."; return 1; }
  tmp="$(umask 077; mktemp "$dest.XXXXXX")" || { log_error "Could not create a temporary file next to $dest. Check free disk space and permissions."; return 1; }
  if [ -f "$dest" ]; then
    case "$kind" in
      ini) merged=_tpl_ini_merge ;;
      json) merged=json ;;
      xml|colon|eq|dw) merged="_tpl_plain_merge $kind" ;;
      *) merged="" ;;
    esac
    if [ "$merged" = json ]; then
      _tpl_json_merge "$dest" "$_TPL_OUT" "$defs" "$(_tpl_json_ensure "$base")" > "$tmp" || { rm -f "$tmp"; log_error "Could not update $dest; it was left as it was."; return 1; }
    elif [ -n "$merged" ]; then
      # shellcheck disable=SC2086  # $merged is "function [kind]", split on purpose
      $merged "$dest" "$_TPL_OUT" > "$tmp" || { rm -f "$tmp"; log_error "Could not update $dest; it was left as it was."; return 1; }
    else
      printf '%s' "$_TPL_OUT" > "$tmp" || { rm -f "$tmp"; log_error "Could not write $dest. Check free disk space."; return 1; }
    fi
    dmode="$(stat -c %a "$dest")" || { rm -f "$tmp"; log_error "Could not read the permissions of $dest, so it was left alone."; return 1; }
  else
    if [ "$kind" = json ]; then
      # Built (and so validated and pretty-printed) by jq too, so a bad value cannot leave a broken file.
      merged="$(_tpl_json_merge "$dest" "$_TPL_OUT" "$defs" "$(_tpl_json_ensure "$base")" new)" || { rm -f "$tmp"; return 1; }
      _TPL_OUT="$merged"$'\n'
    fi
    printf '%s' "$_TPL_OUT" > "$tmp" || { rm -f "$tmp"; log_error "Could not write $dest. Check free disk space."; return 1; }
    dmode=644
  fi
  if [ "$secret" = 1 ]; then dmode=600; fi
  chmod "$dmode" "$tmp" || { rm -f "$tmp"; log_error "Could not set permissions on $dest."; return 1; }
  if [ -f "$dest" ] && [ ! -e "$dest.amrron-bak" ] && ! _tpl_seen_has "$dest"; then
    cp -p "$dest" "$dest.amrron-bak" || { rm -f "$tmp"; log_error "Could not back up $dest first, so it was left alone. Check free disk space."; return 1; }
    if [ "$secret" = 1 ]; then chmod 600 "$dest.amrron-bak" || { rm -f "$tmp"; log_error "Could not lock down $dest.amrron-bak."; return 1; }; fi
  fi
  mv -fT "$tmp" "$dest" || { rm -f "$tmp"; log_error "Could not replace $dest. Check permissions on its folder."; return 1; }
  _tpl_seen_add "$dest"
}

# _tpl_load_radio: set XX_RIG_MODEL XX_RIG_BAUD XX_CAT_DEV XX_PTT_METHOD XX_PTT_DEV
# XX_AUDIO_IN XX_AUDIO_OUT XX_RIG_HANDSHAKE (and optional XX_RIG_NAME, XX_FLRIG_RIG,
# XX_AUDIO_{ALSA,PULSE,PA}_{IN,OUT}) from the environment, else $XX_CONFIG_DIR/radio.conf
# (parsed, never sourced), else defaults.
_tpl_load_radio() {
  local f="$XX_CONFIG_DIR/radio.conf" pair k v
  local -a defs=(XX_RIG_MODEL=1 XX_RIG_BAUD=9600 XX_CAT_DEV=/dev/radio-cat XX_PTT_METHOD=vox
                 XX_PTT_DEV=none XX_AUDIO_IN=default XX_AUDIO_OUT=default XX_RIG_HANDSHAKE=None)
  for pair in "${defs[@]}"; do
    k="${pair%%=*}"
    if [ -n "${!k:-}" ]; then continue; fi
    if v="$(_kv_get "$f" "$k")" && [ -n "$v" ]; then
      printf -v "$k" '%s' "$v"
    else
      printf -v "$k" '%s' "${pair#*=}"
    fi
  done
  for k in XX_RIG_NAME XX_FLRIG_RIG XX_AUDIO_ALSA_IN XX_AUDIO_ALSA_OUT XX_AUDIO_PULSE_IN \
           XX_AUDIO_PULSE_OUT XX_AUDIO_PA_IN XX_AUDIO_PA_OUT; do
    if [ -z "${!k:-}" ] && v="$(_kv_get "$f" "$k")"; then printf -v "$k" '%s' "$v"; fi
  done
}

# Template file | app id | destination, one per line.
_tpl_table() {
  printf '%s|%s|%s\n' \
    fldigi_def.xml.tmpl fldigi "$HOME/.fldigi/fldigi_def.xml" \
    flrig.prefs.tmpl flrig "$HOME/.flrig/${XX_T_FLRIG_RIG}.prefs" \
    flrig-state.prefs.tmpl flrig "$HOME/.flrig/flrig.prefs" \
    js8call.ini.tmpl js8call "${XDG_CONFIG_HOME:-$HOME/.config}/JS8Call.ini" \
    wsjtx.ini.tmpl wsjtx "${XDG_CONFIG_HOME:-$HOME/.config}/WSJT-X.ini" \
    pat.json.tmpl pat "${XDG_CONFIG_HOME:-$HOME/.config}/pat/config.json" \
    direwolf.conf.tmpl direwolf "${XDG_CONFIG_HOME:-$HOME/.config}/direwolf/direwolf.conf" \
    ardop.env.tmpl ardopcf "$XX_CONFIG_DIR/ardop.env" \
    FLMSG.prefs.tmpl flmsg "$HOME/.nbems/FLMSG.prefs" \
    FLAMP.prefs.tmpl flamp "$HOME/.nbems/FLAMP/FLAMP.prefs" \
    arim.ini.tmpl arim "$HOME/arim/arim.ini" \
    garim.ini.tmpl garim "$HOME/garim/garim.ini" \
    varim.ini.tmpl varim "$HOME/varim/varim.ini"
}

# JS8Call answers some calls by itself when its auto-reply is on, which JS8Call 2.3.1
# turns on at start by default (Configuration.cpp: AutoreplyOnAtStartup, default true).
# Without a callsign (NOCALL) it is written off, and this marker remembers that we did
# it, so once a callsign is saved it is put back to JS8Call's default (on) exactly once.
_tpl_js8_marker() { printf '%s/js8-autoreply-off\n' "$XX_STATE_DIR"; }

_tpl_render_all() {
  local tmpl app dest st failed=0 done_n=0 nocall=0
  id_load
  # A grid is optional (blank until the operator knows it); a callsign may be NOCALL.
  if [ -z "${XX_CALL:-}" ]; then
    log_info "templates: nothing rendered yet, no callsign saved. Run '${XX_PREFIX:-amrron} user' first."
    return 0
  fi
  if [ "$XX_CALL" = "${XX_NOCALL:-NOCALL}" ]; then
    nocall=1; XX_T_JS8_AUTOREPLY=false
  elif [ -e "$(_tpl_js8_marker)" ]; then
    XX_T_JS8_AUTOREPLY=true
  else
    XX_T_JS8_AUTOREPLY=""
  fi
  _tpl_load_radio
  _tpl_derive || return 1
  if [ "$XX_PTT_METHOD" = cat ] && { [ "${XX_RIG_MODEL:-1}" = 1 ] || [ "${XX_CAT_DEV:-none}" = none ]; }; then
    log_warn "radio.conf asks for keying over CAT but has no CAT rig (XX_RIG_MODEL is 1 or XX_CAT_DEV is none), so the radio cannot be keyed. Run '${XX_PREFIX:-amrron} radio' again."
  fi
  if XX_WINLINK_PASS="$(secret_get winlink)"; then
    :
  else
    # secret_get returns 1 when no Winlink password has been stored yet: not an error.
    XX_WINLINK_PASS=""
    log_info "templates: no Winlink password stored; Pat's secure_login_password is left as it is."
  fi
  while IFS='|' read -r tmpl app dest; do
    # state_get returns 1 when the app has no state row: treated as not installed.
    st="$(state_get "$app" status)" || st=""
    if [ "$st" != ok ]; then
      log_info "templates: skipped $dest ($app is not installed)"
      continue
    fi
    if template_render "$(_tpl_dir)/$tmpl" "$dest"; then
      log_info "templates: rendered $dest"
      done_n=$((done_n + 1))
      if [ "$app" = js8call ]; then _tpl_js8_mark "$nocall" || failed=$((failed + 1)); fi
    else
      log_error "templates: could not update $dest (see the message above)."
      failed=$((failed + 1))
    fi
  done < <(_tpl_table)
  # Tri-Mode (lib/modes.sh, when loaded): fldigi_def.xml was just rendered with AUDIOIO 1;
  # put it back on the shared desktop sound while Tri-Mode is active.
  if declare -F mode_fldigi_reapply >/dev/null && ! mode_fldigi_reapply; then failed=$((failed + 1)); fi
  if [ "$failed" -gt 0 ]; then
    log_error "$failed app config file(s) could not be updated, $done_n were. Fix the problem named above, then run '${XX_PREFIX:-amrron} user' again."
    return 1
  fi
}

# _tpl_js8_mark <nocall 0|1>: after JS8Call.ini was written, set or clear the marker.
_tpl_js8_mark() {
  local m
  m="$(_tpl_js8_marker)"
  if [ "$1" = 1 ]; then
    [ -e "$m" ] && return 0
    mkdir -p "$XX_STATE_DIR" && : > "$m" && return 0
    log_error "Could not write $m. Check free disk space."
    return 1
  fi
  [ -e "$m" ] || return 0
  rm -f "$m" && return 0
  log_error "Could not remove $m. Check permissions on $XX_STATE_DIR."
  return 1
}

# template_render_all: render every template whose app has state ok. Attempts all of
# them, logs one line per file, returns non-zero if any failed. Runs in a subshell so
# the radio variables and the Winlink password never leak into the caller.
template_render_all() {
  ( _tpl_render_all )
}
