# shellcheck shell=bash
# Radio setup: radio + interface profiles -> udev rules, groups, radio.conf, app configs.
#
# Profiles live in radios/: <id>.conf (a radio) and iface-<id>.conf (how it connects).
# Both are KEY=VALUE files, parsed with _kv_get, never sourced.
#   radio: NAME RIG_MODEL BAUD CAT=yes|no NOTE IFACES, and optionally RIG_NAME FLRIG_RIG
#          HANDSHAKE, CAT_USB (glob of the radio's own CAT port in /dev/serial/by-id),
#          CAT_USB_LABEL, BUILTIN_AUDIO (sound card names for the "builtin" interface),
#          TESTED=no (USB names are a best guess, not checked on real hardware),
#          CAT_VIA=usb|iface (default usb: CAT is the radio's own USB port, CAT_USB; iface: the
#          radio has no USB, so CAT goes through the interface's serial port, e.g. a Digirig)
#   iface: NAME PTT_METHOD=cat|rts|vox USB_MATCH (vid:pid, radio or none) AUDIO_MATCH (sound
#          card names separated by |, radio or none) NOTE, and optionally CAT_USE
#          (required|optional|none: whether a CAT radio's own USB port must be present),
#          USB_EXCLUDE (by-id glob to skip), USB_LABEL, RULES (udev rule file in config/udev)
#
# Keying: VOX interfaces (SignaLink: its Auto-PTT keys the radio) always use vox. When CAT runs
# over the interface's own serial port (Digirig), the radio is keyed by RTS on that same port:
# Linux raises RTS when a port opens, and only with PTT by RTS does Hamlib drop it again at once
# (src/rig.c rig_open), and RTS keying works for radios Hamlib cannot key over CAT (IC-718).
# Otherwise a radio controlled over CAT is keyed over CAT (the vendors' first choice), and a
# radio without CAT is keyed by the interface (Digirig: RTS on its own serial port).
#
# "Other" radios: radio_set_other <hamlib model> <by-id port> picks any radio Hamlib knows
# (`rigctl -l`), reading its name, top serial rate and CAT keying from `rigctl -m <n> -u`.
#
# GPS time (gps_time_*): opt-in. gpsd reads one GPS (by its /dev/serial/by-id name) all the time
# and chrony takes the time from gpsd's shared memory; both files are journaled under "gps".
#
# Every change outside $HOME goes through journal_* under scope "radio", so
# `journal_undo radio` takes it all back. radio.conf in $XX_CONFIG_DIR is the contract
# lib/template.sh reads.
#
# Test overrides: XX_SERIAL_BYID_DIR (/dev/serial/by-id), XX_UDEV_DIR (/etc/udev/rules.d),
# XX_MODPROBE_DIR (/etc/modprobe.d), XX_RADIO_DIR ($XX_REPO_DIR/radios),
# XX_SOUND_SYSFS (/sys/class/sound), XX_CHRONY_CONF (/etc/chrony/chrony.conf),
# XX_CHRONY_CONFD (/etc/chrony/conf.d), XX_GPSD_DEFAULT (/etc/default/gpsd).
# Sourced, never executed. Needs core, ui, journal, identity (_kv_get, _kv_write) and,
# for radio_apply, state + template (template_render_all).

_RADIO_GROUPS="dialout audio plugdev"

_radio_dir() { printf '%s\n' "${XX_RADIO_DIR:-$XX_REPO_DIR/radios}"; }
_radio_byid_dir() { printf '%s\n' "${XX_SERIAL_BYID_DIR:-/dev/serial/by-id}"; }
_radio_udev_dir() { printf '%s\n' "${XX_UDEV_DIR:-/etc/udev/rules.d}"; }
_radio_modprobe_dir() { printf '%s\n' "${XX_MODPROBE_DIR:-/etc/modprobe.d}"; }
_radio_sound_sysfs() { printf '%s\n' "${XX_SOUND_SYSFS:-/sys/class/sound}"; }

# radio_conf_get <key>: the key's value in $XX_CONFIG_DIR/radio.conf, as written (_kv_get:
# parsed, never sourced); rc 1 when the file or the key is missing.
radio_conf_get() { _kv_get "$XX_CONFIG_DIR/radio.conf" "$1"; }

# ---- profiles ----

# _radio_valid_id <id>: profile ids are lower-case words with dashes.
_radio_valid_id() { [[ "${1:-}" =~ ^[a-z0-9][a-z0-9-]*$ ]]; }

# radio_profile_get <radio> <KEY>: print the value; rc 1 if the profile or key is missing.
radio_profile_get() {
  _radio_valid_id "${1:-}" || return 1
  case "$1" in iface-*) return 1 ;; esac
  _kv_get "$(_radio_dir)/$1.conf" "$2"
}

# radio_iface_get <iface> <KEY>
radio_iface_get() {
  _radio_valid_id "${1:-}" || return 1
  _kv_get "$(_radio_dir)/iface-$1.conf" "$2"
}

# radio_list_profiles: "<id><TAB><NAME>" per radio, in a fixed beginner-friendly order.
radio_list_profiles() {
  local id f name
  for id in ft-891 ft-991a ft-710 ftdx-10 ftdx-3000 ft-817 ft-818 ft-857 ft-897 ft-990 \
            ic-7300 ic-705 ic-9700 ic-7100 ic-7200 ic-7410 ic-718 ic-706mkiig kx2 kx3 \
            anytone baofeng other; do
    f="$(_radio_dir)/$id.conf"
    [ -f "$f" ] || continue
    name="$(_kv_get "$f" NAME)" || name="$id"
    printf '%s\t%s\n' "$id" "$name"
  done
}

# radio_list_ifaces <radio>: "<id><TAB><NAME>" for each interface the radio supports.
radio_list_ifaces() {
  local ifaces i name
  ifaces="$(radio_profile_get "$1" IFACES)" || return 1
  for i in $ifaces; do
    name="$(radio_iface_get "$i" NAME)" || continue
    printf '%s\t%s\n' "$i" "$name"
  done
}

# radio_notes <radio> <iface>: show both profiles' notes.
radio_notes() {
  local n
  if n="$(radio_profile_get "$1" NOTE)"; then ui_note "$n"; fi
  if n="$(radio_iface_get "$2" NOTE)"; then ui_note "$n"; fi
  if [ "$(radio_profile_get "$1" TESTED)" = no ]; then
    ui_note "This radio's profile has not been checked on a real radio yet (tested on hardware: no): its USB names or cable path are a best guess. If setup cannot find it, run '$XX_PREFIX radio --detect' and report what it lists."
  fi
}

# ---- detection ----

# _radio_usb_props <path> [-p]: set _RP_VID _RP_PID _RP_SERIAL _RP_IF _RP_PATH from udev
# (-p: <path> is a sysfs path, else a device node). rc 1 if udev knows no USB ids for it.
_radio_usb_props() {
  local out line flag=-n
  [ "${2:-}" != -p ] || flag=-p
  _RP_VID=""; _RP_PID=""; _RP_SERIAL=""; _RP_IF=""; _RP_PATH=""
  out="$(udevadm info -q property "$flag" "$1" 2>/dev/null)" || return 1
  while IFS= read -r line; do
    case "$line" in
      ID_VENDOR_ID=*) _RP_VID="${line#*=}" ;;
      ID_MODEL_ID=*) _RP_PID="${line#*=}" ;;
      ID_SERIAL_SHORT=*) _RP_SERIAL="${line#*=}" ;;
      ID_USB_INTERFACE_NUM=*) _RP_IF="${line#*=}" ;;
      ID_PATH=*) _RP_PATH="${line#*=}" ;;
    esac
  done <<< "$out"
  [ -n "$_RP_VID" ] && [ -n "$_RP_PID" ]
}

# _radio_hub <ID_PATH>: print the USB hub part of a udev ID_PATH: drop the ":config.interface"
# tail and the last port, so two devices inside one Digirig print the same value.
_radio_hub() {
  local p="$1"
  [ -n "$p" ] || return 1
  p="${p%:*}"
  case "${p##*-usb-}" in *.*) p="${p%.*}" ;; esac
  printf '%s\n' "$p"
}

# _radio_byid_names: print the /dev/serial/by-id entry names, sorted (glob order).
_radio_byid_names() {
  local d f
  d="$(_radio_byid_dir)"
  [ -d "$d" ] || return 0
  for f in "$d"/*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    printf '%s\n' "${f##*/}"
  done
}

# _radio_cards [arecord|aplay]: print "<num><TAB><id><TAB><name><TAB><dev><TAB><pcm name>"
# per card from `arecord -l` (default) or `aplay -l`, first device of each card.
# No tool or no cards prints nothing.
_radio_cards() {
  local tool="${1:-arecord}" out line seen=" "
  local re='^card ([0-9]+): ([^ ]+) \[([^]]*)\], device ([0-9]+): [^[]*\[([^]]*)\]'
  command -v "$tool" >/dev/null 2>&1 || return 0
  # "-l" fails when there is no sound card at all: that is "no cards", not an error.
  out="$(LC_ALL=C "$tool" -l 2>/dev/null)" || return 0
  while IFS= read -r line; do
    [[ "$line" =~ $re ]] || continue
    case "$seen" in *" ${BASH_REMATCH[1]} "*) continue ;; esac
    seen+="${BASH_REMATCH[1]} "
    printf '%s\t%s\t%s\t%s\t%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" \
      "${BASH_REMATCH[4]}" "${BASH_REMATCH[5]}"
  done <<< "$out"
}

# radio_detect_devices: list USB serial devices (vendor:product, by-id name) and sound cards.
radio_detect_devices() {
  local n any=0 num id name dev pcm d p untested=""
  d="$(_radio_byid_dir)"
  printf 'USB serial devices (%s):\n' "$d"
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    any=1
    if _radio_usb_props "$d/$n"; then
      printf '  %s:%s  %s\n' "$_RP_VID" "$_RP_PID" "$n"
    else
      printf '  ????:????  %s\n' "$n"
    fi
  done < <(_radio_byid_names)
  [ "$any" = 1 ] || printf '  (none found)\n'
  printf 'Sound cards (arecord -l):\n'
  any=0
  while IFS=$'\t' read -r num id name dev pcm; do
    [ -n "$num" ] || continue
    any=1
    printf '  card %s: %s [%s], device %s [%s]\n' "$num" "$id" "$name" "$dev" "$pcm"
  done < <(_radio_cards)
  [ "$any" = 1 ] || printf '  (none found)\n'
  while IFS=$'\t' read -r p _; do
    if [ "$(radio_profile_get "$p" TESTED)" = no ]; then untested+=" $p"; fi
  done < <(radio_list_profiles)
  for p in $untested; do
    printf 'Profile %s (%s): tested on hardware: no. Its USB names are a best guess; if setup cannot find your radio, please report the lists above.\n' \
      "$p" "$(radio_profile_get "$p" NAME)"
  done
}

# _radio_pick_iface_serial <iface> <card-num>: set _RADIO_SERIAL to the by-id name of the
# interface's serial port. Candidates match USB_MATCH (vid:pid) minus USB_EXCLUDE; the one on
# the same USB hub as the chosen sound card wins; if that still leaves several, ask.
# rc 0 picked, 1 none found, 2 cancelled.
_radio_pick_iface_serial() {
  local match excl n hub="" choice
  local -a all=() near=()
  _RADIO_SERIAL=""
  match="$(radio_iface_get "$1" USB_MATCH)" || return 1
  excl="$(radio_iface_get "$1" USB_EXCLUDE)" || excl=""
  if [ -n "${2:-}" ] && _radio_usb_props "$(_radio_sound_sysfs)/card$2" -p; then
    hub="$(_radio_hub "$_RP_PATH")" || hub=""
  fi
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    # shellcheck disable=SC2053  # USB_EXCLUDE is a glob on purpose
    if [ -n "$excl" ] && [[ "$n" == $excl ]]; then continue; fi
    _radio_usb_props "$(_radio_byid_dir)/$n" || continue
    [ "$_RP_VID:$_RP_PID" = "$match" ] || continue
    all+=("$n")
    if [ -n "$hub" ] && [ "$(_radio_hub "$_RP_PATH")" = "$hub" ]; then near+=("$n"); fi
  done < <(_radio_byid_names)
  if [ "${#near[@]}" -gt 0 ]; then all=("${near[@]}"); fi
  case "${#all[@]}" in
    0) return 1 ;;
    1) _RADIO_SERIAL="${all[0]}"; return 0 ;;
  esac
  choice="$(ui_choose "More than one USB serial port looks like the $(radio_iface_get "$1" NAME). Which one is it? (If unsure, unplug the others and run this again.)" "${all[@]}")" || return 2
  _RADIO_SERIAL="$choice"
}

# _radio_find_cat_usb <radio>: print the by-id name of the radio's own CAT port.
_radio_find_cat_usb() {
  local glob n
  glob="$(radio_profile_get "$1" CAT_USB)" || return 1
  while IFS= read -r n; do
    # shellcheck disable=SC2053  # CAT_USB is a glob on purpose
    if [ -n "$n" ] && [[ "$n" == $glob ]]; then
      printf '%s\n' "$n"
      return 0
    fi
  done < <(_radio_byid_names)
  return 1
}

# _radio_pulse_name <sources|sinks> <card-num>: print the PipeWire/PulseAudio node name of
# that ALSA card (monitor sources skipped). rc 1 if pactl is missing or nothing matches.
_radio_pulse_name() {
  local out line name="" card re_name='^[[:space:]]*Name: (.+)$' re_card='^[[:space:]]*alsa\.card = "([0-9]+)"'
  command -v pactl >/dev/null 2>&1 || return 1
  out="$(LC_ALL=C pactl list "$1" 2>/dev/null)" || return 1
  while IFS= read -r line; do
    if [[ "$line" =~ $re_name ]]; then name="${BASH_REMATCH[1]}"; continue; fi
    if [[ "$line" =~ $re_card ]]; then
      card="${BASH_REMATCH[1]}"
      if [ "$card" = "$2" ] && [ -n "$name" ] && [[ "$name" != *.monitor ]]; then
        printf '%s\n' "$name"
        return 0
      fi
    fi
  done <<< "$out"
  return 1
}

# _radio_pick_card <label> <patterns>: choose the interface's sound card and set
#   _RADIO_CARD_NUM, _RADIO_ALSA_IN/_OUT  plughw:CARD=<id>,DEV=<n>   (Dire Wolf, ardopcf)
#   _RADIO_PA_IN/_OUT                     "<card>: <pcm> (hw:N,D)"   (fldigi's PortAudio name)
# One match is used as is; several are offered in a menu.
# rc 0 picked, 1 none found, 2 cancelled.
_radio_pick_card() {
  local label="$1" num id name dev pcm p hit choice i k
  local -a pats=() opts=() nums=()
  IFS='|' read -r -a pats <<< "$2"
  _RADIO_CARD_NUM=""
  while IFS=$'\t' read -r num id name dev pcm; do
    [ -n "$num" ] || continue
    hit=0
    for p in "${pats[@]}"; do
      if [ -n "$p" ] && [[ "${name,,}" == *"${p,,}"* || "${id,,}" == *"${p,,}"* ]]; then hit=1; fi
    done
    [ "$hit" = 1 ] || continue
    opts+=("card $num: $name ($id)")
    nums+=("$num")
  done < <(_radio_cards)
  case "${#opts[@]}" in
    0) return 1 ;;
    1) k=0 ;;
    *)
      choice="$(ui_choose "More than one sound card looks like the $label. Which sound card is it? (If unsure, unplug the others and run this again.)" "${opts[@]}")" || return 2
      k=""
      for i in "${!opts[@]}"; do
        if [ "${opts[i]}" = "$choice" ]; then k="$i"; fi
      done
      [ -n "$k" ] || return 2 ;;
  esac
  _RADIO_CARD_NUM="${nums[k]}"
  while IFS=$'\t' read -r num id name dev pcm; do
    if [ "$num" = "$_RADIO_CARD_NUM" ]; then
      _RADIO_ALSA_IN="plughw:CARD=$id,DEV=$dev"
      _RADIO_PA_IN="$name: $pcm (hw:$num,$dev)"
    fi
  done < <(_radio_cards arecord)
  _RADIO_ALSA_OUT="$_RADIO_ALSA_IN"; _RADIO_PA_OUT="$_RADIO_PA_IN"
  while IFS=$'\t' read -r num id name dev pcm; do
    if [ "$num" = "$_RADIO_CARD_NUM" ]; then
      _RADIO_ALSA_OUT="plughw:CARD=$id,DEV=$dev"
      _RADIO_PA_OUT="$name: $pcm (hw:$num,$dev)"
    fi
  done < <(_radio_cards aplay)
}

# ---- udev ----

# _radio_udev_match <vid> <pid> [serial] [ifnum]: set _RADIO_MATCH to the rule's match keys.
# A serial that cannot sit safely in a rule (quotes, spaces) is left out.
_radio_udev_match() {
  local m="ENV{ID_VENDOR_ID}==\"$1\", ENV{ID_MODEL_ID}==\"$2\""
  if [ -z "${3:-}" ]; then
    ui_note "This USB device ($1:$2) reports no serial number, so its fixed name goes to any device of the same kind. If you plug in two of them, the wrong one may get the name: unplug the other one."
  elif [[ "$3" =~ ^[A-Za-z0-9._-]+$ ]]; then
    m+=", ENV{ID_SERIAL_SHORT}==\"$3\""
  else
    ui_note "This USB device's serial number ('$3') cannot be used in a udev rule, so its fixed name goes to any $1:$2 device on that port. Unplug other devices of the same kind if the wrong one gets the name."
  fi
  if [ -n "${4:-}" ]; then m+=", ENV{ID_USB_INTERFACE_NUM}==\"$4\""; fi
  _RADIO_MATCH="$m"
}

# _radio_install_rule <rules-name> <match>: fill @MATCH@ in config/udev/<name>, install it.
_radio_install_rule() {
  local name="$1" src tmp text
  src="$XX_REPO_DIR/config/udev/$name"
  [ -f "$src" ] || { log_error "The udev rule template $src is missing. Re-run the installer to restore it."; return 1; }
  text="$(cat "$src")" || { log_error "Could not read $src. Re-run the installer to restore it."; return 1; }
  text="${text//@MATCH@/$2}"
  tmp="$(mktemp "$XX_STATE_DIR/$name.XXXXXX")" || { log_error "Could not create a temporary file in $XX_STATE_DIR. Check free disk space."; return 1; }
  printf '%s\n' "$text" > "$tmp" || { rm -f "$tmp"; log_error "Could not write $tmp. Check free disk space."; return 1; }
  journal_file_install radio "$tmp" "$(_radio_udev_dir)/$name" 0644 || { rm -f "$tmp"; return 1; }
  rm -f "$tmp"
}

# _radio_udev_prepare: journal the udev reload that undo needs. It is journaled before any
# rule file, so journal_undo (newest first) removes the files and only then reloads udev.
_radio_udev_prepare() {
  journal_cmd radio "sudo udevadm control --reload" "sudo udevadm control --reload && sudo udevadm trigger --subsystem-match=tty --subsystem-match=usb"
}

# _radio_udev_reload: make the new rules take effect now, without replugging.
_radio_udev_reload() {
  run_logged sudo udevadm control --reload \
    || { log_error "Could not reload the udev rules. Run 'sudo udevadm control --reload' yourself, or restart the computer."; return 1; }
  run_logged sudo udevadm trigger --subsystem-match=tty --subsystem-match=usb \
    || { log_error "Could not re-scan USB devices. Unplug the radio's USB cables and plug them back in."; return 1; }
}

# ---- groups ----

_radio_group_rows() {
  local rows
  rows="$(journal_list radio)" || return 1
  printf '%s\n' "$rows" | awk -F'\t' '$3 == "group" { n++ } END { print n + 0 }'
}

# _radio_groups <group…>: add the user to each group; say "log out" if any was new.
_radio_groups() {
  local before after g
  before="$(_radio_group_rows)" || return 1
  for g in "$@"; do
    journal_group_add radio "$g" || return 1
  done
  after="$(_radio_group_rows)" || return 1
  if [ "$after" -gt "$before" ]; then
    ui_note "You were added to the $* groups so the radio apps can use serial ports and sound cards. Log out and back in (or restart the computer) before using them: new groups only take effect at login."
  fi
}

# radio_session_ready: rc 0 when this login session already has the groups that let the radio
# apps open serial ports and sound cards (dialout, audio). `amrron radio` adds them, but new
# groups only take effect at the next login, so until then the radio cannot be used.
radio_session_ready() {
  local have g
  if ! have="$(id -nG)"; then
    log_warn "Could not list this session's groups (id -nG failed); assuming the radio permissions are in place."
    return 0
  fi
  for g in dialout audio; do
    [[ " $have " == *" $g "* ]] || return 1
  done
}

# radio_relogin_msg <command>: the fix when the session lacks the radio groups.
radio_relogin_msg() {
  printf "Log out and back in (so your account gets the radio permissions), then run \`%s\`.\n" "$1"
}

# ---- "Other": any radio Hamlib knows ----

_RADIO_OTHER_MODEL=""; _RADIO_OTHER_NAME=""; _RADIO_OTHER_BAUD=""; _RADIO_OTHER_PTT=""; _RADIO_OTHER_CAT=""

# _radio_need_rigctl: rc 0 when Hamlib's rigctl is installed, else an error with the fix.
_radio_need_rigctl() {
  command -v rigctl >/dev/null 2>&1 && return 0
  log_error "Hamlib's rigctl was not found, so its list of radios cannot be shown. Fix: run '$XX_PREFIX setup --only hamlib', then run '$XX_PREFIX radio' again."
  return 1
}

# radio_rig_list: "<model><TAB><make> <model name>" for every radio Hamlib knows (`rigctl -l`).
# Hamlib 4.7.2 prints rows as "%6d  %-23s%-24s..." (tests/rigctl_parse.c print_model_list), so
# make and model are cut by column. Backend 0 (ids below 1000: Dummy, NET rigctl, FLRig...) is
# Hamlib's own pseudo-rigs, not radios, and is left out.
radio_rig_list() {
  local out line id mfg mdl
  _radio_need_rigctl || return 1
  out="$(LC_ALL=C rigctl -l 2>/dev/null)" \
    || { log_error "Could not list Hamlib's radios (rigctl -l failed). Fix: run '$XX_PREFIX setup --only hamlib' to reinstall Hamlib, then try again."; return 1; }
  while IFS= read -r line; do
    id="${line:0:6}"; id="${id// /}"
    if ! [[ "$id" =~ ^[0-9]+$ ]] || [ "$id" -lt 1000 ]; then continue; fi
    mfg="${line:8:23}"; mdl="${line:31:24}"
    mfg="${mfg%"${mfg##*[! ]}"}"; mdl="${mdl%"${mdl##*[! ]}"}"
    if [ -z "$mfg" ] || [ -z "$mdl" ]; then continue; fi
    printf '%s\t%s %s\n' "$id" "$mfg" "$mdl"
  done <<< "$out"
}

# radio_rig_caps <model>: from `rigctl -m <model> -u` (Hamlib's caps, no radio needed) set
# _RIG_NAME ("<make> <model>"), _RIG_BAUD (its top serial rate) and _RIG_PTT (cat when Hamlib
# can key it over CAT, else none). rc 1 for an unknown model or one with no serial port.
radio_rig_caps() {
  local m="${1:-}" out line mdl="" mfg="" ptt="" port="" baud=""
  local re='^Serial speed: [0-9]+\.\.([0-9]+) baud'
  [[ "$m" =~ ^[1-9][0-9]*$ ]] || { log_error "'$m' is not a Hamlib model number. Pick the radio from the list, or see 'rigctl -l'."; return 1; }
  _radio_need_rigctl || return 1
  out="$(LC_ALL=C rigctl -m "$m" -u 2>/dev/null)" \
    || { log_error "Hamlib does not know radio model $m. Pick the radio from the list again (or see 'rigctl -l')."; return 1; }
  while IFS= read -r line; do
    case "$line" in
      "Model name:"*) mdl="${line#*:}" ;;
      "Mfg name:"*) mfg="${line#*:}" ;;
      "PTT type:"*) ptt="${line#*:}" ;;
      "Port type:"*) port="${line#*:}" ;;
    esac
    if [[ "$line" =~ $re ]]; then baud="${BASH_REMATCH[1]}"; fi
  done <<< "$out"
  mdl="${mdl#"${mdl%%[! $'\t']*}"}"; mfg="${mfg#"${mfg%%[! $'\t']*}"}"
  ptt="${ptt#"${ptt%%[! $'\t']*}"}"; port="${port#"${port%%[! $'\t']*}"}"
  if [ "$port" != RS-232 ] || [ -z "$baud" ]; then
    log_error "Hamlib's $mfg $mdl is not controlled over a serial (USB) port (port type: ${port:-unknown}), so it cannot be set up here. Choose it in each app's own radio settings instead."
    return 1
  fi
  # Names go into radio.conf and app settings: keep plain characters only.
  _RIG_NAME="$(printf '%s %s' "$mfg" "$mdl" | tr -c 'A-Za-z0-9 ._/()+-' ' ')"
  _RIG_BAUD="$baud"
  case "$ptt" in "Rig capable"*) _RIG_PTT="cat" ;; *) _RIG_PTT="none" ;; esac
}

# radio_pick_rig: let the user find their radio in Hamlib's list; print its model number.
# gum: a type-to-search list; plain: ask for part of the name, then pick by number.
# rc 1 cancelled or no list.
radio_pick_rig() {
  local list q choice n
  local -a lines=() hits=()
  list="$(radio_rig_list)" || return 1
  while IFS=$'\t' read -r n q; do
    [ -n "$n" ] && lines+=("$q ($n)")
  done <<< "$list"
  [ "${#lines[@]}" -gt 0 ] || { log_error "Hamlib listed no radios. Fix: run '$XX_PREFIX setup --only hamlib', then try again."; return 1; }
  if _ui_use_gum; then
    _ui_gum_run choice filter --header "Which radio do you have? Type part of its name to search (Esc cancels)." \
      --placeholder "for example FT-817 or IC-7300" < <(printf '%s\n' "${lines[@]}") || return 1
  else
    while :; do
      q="$(ui_input "Type part of your radio's name, for example FT-817 or IC-7300 (Enter on its own cancels)")" || return 1
      [ -n "$q" ] || return 1
      hits=()
      for n in "${lines[@]}"; do
        if [[ "${n,,}" == *"${q,,}"* ]]; then hits+=("$n"); fi
      done
      if [ "${#hits[@]}" -eq 0 ]; then
        printf 'No radio matches "%s". Try part of the model only, such as 817 or 7300.\n' "$q" >&2
      elif [ "${#hits[@]}" -gt 40 ]; then
        printf '%s radios match "%s". Type more of the name.\n' "${#hits[@]}" "$q" >&2
      else
        choice="$(ui_choose "Which one is your radio?" "${hits[@]}")" || return 1
        break
      fi
    done
  fi
  n="${choice##*(}"; n="${n%)}"
  [[ "$n" =~ ^[0-9]+$ ]] || return 1
  printf '%s\n' "$n"
}

# radio_pick_cat_port: ask which /dev/serial/by-id port the radio's CAT cable is; print its name.
radio_pick_cat_port() {
  local n choice
  local -a names=()
  while IFS= read -r n; do
    [ -n "$n" ] && names+=("$n")
  done < <(_radio_byid_names)
  if [ "${#names[@]}" -eq 0 ]; then
    log_error "No USB serial port was found for the radio's computer control (CAT) cable. Plug it in, turn the radio on, wait 5 seconds and check: ls -l /dev/serial/by-id. Then run '$XX_PREFIX radio' again. Nothing was changed."
    return 1
  fi
  choice="$(ui_choose "Which USB serial port is the radio's computer control (CAT) cable? (A Digirig shows as Silicon_Labs_CP2102N. If unsure, unplug the others and run this again.)" "${names[@]}")" || return 1
  printf '%s\n' "$choice"
}

# radio_set_other <model> <by-id port>: use Hamlib model <model> on that port for the "other"
# radio in the next radio_apply. rc 1 (nothing set) for an unknown model or a missing port.
radio_set_other() {
  local m="${1:-}" port="${2:-}" d
  _RADIO_OTHER_MODEL=""
  d="$(_radio_byid_dir)"
  if [ -z "$port" ] || [[ "$port" == */* ]] || [[ "$port" == .* ]] || [ ! -c "$d/$port" ]; then
    log_error "The port '$port' is not in /dev/serial/by-id. Plug in the radio's CAT cable and check: ls -l /dev/serial/by-id (use the name shown there). Nothing was changed."
    return 1
  fi
  radio_rig_caps "$m" || return 1
  _RADIO_OTHER_MODEL="$m"; _RADIO_OTHER_NAME="$_RIG_NAME"; _RADIO_OTHER_BAUD="$_RIG_BAUD"
  _RADIO_OTHER_PTT="$_RIG_PTT"; _RADIO_OTHER_CAT="$port"
  ui_note "Hamlib model $m ($_RIG_NAME) at $_RIG_BAUD baud: set the radio's CAT (or CI-V) baud rate to $_RIG_BAUD so they match."
  if [ "$_RIG_PTT" != cat ]; then
    ui_note "Hamlib cannot key the $_RIG_NAME over CAT, so a Digirig's RTS line (or VOX) keys it."
  fi
}

# ---- apply ----

# _radio_check_ids <radio> <iface>: both profiles exist and the interface suits the radio.
_radio_check_ids() {
  local list ifaces
  if ! radio_profile_get "$1" NAME >/dev/null; then
    list="$(radio_list_profiles | cut -f1 | tr '\n' ' ')"
    log_error "Unknown radio '$1'. Choose one of: ${list% } (or run '$XX_PREFIX radio' to pick from a menu)."
    return 2
  fi
  ifaces="$(radio_profile_get "$1" IFACES)" || ifaces=""
  if ! radio_iface_get "$2" NAME >/dev/null || [[ " $ifaces " != *" $2 "* ]]; then
    log_error "Interface '$2' does not fit the $(radio_profile_get "$1" NAME). Choose one of: $ifaces."
    return 2
  fi
}

# radio_apply <radio> <iface>: check the devices are plugged in, then install the udev
# rules, add the groups, write radio.conf and re-render the app configs. Nothing is
# changed when a device is missing or a question is cancelled.
radio_apply() {
  local r="${1:-}" i="${2:-}" rname iname cat_use use_cat=0 ptt iptt ptt_dev=none cat_dev=none
  local model rig_name flrig baud hs amatch umatch cat_n="" label rc=0 rules pin="" pout="" sdr_st
  local cat_via picked=0 cat_on_iface=0 can_key=cat need_serial=0 excl
  _radio_check_ids "$r" "$i" || return 2
  rname="$(radio_profile_get "$r" NAME)"
  iname="$(radio_iface_get "$i" NAME)"
  iptt="$(radio_iface_get "$i" PTT_METHOD)"
  cat_use="$(radio_iface_get "$i" CAT_USE)" || cat_use=required
  cat_via="$(radio_profile_get "$r" CAT_VIA)" || cat_via=usb
  umatch="$(radio_iface_get "$i" USB_MATCH)"
  if [ "$r" = other ] && [ -n "${_RADIO_OTHER_MODEL:-}" ]; then picked=1; fi

  # 1. Find every device first; refuse before touching anything.
  if [ "$picked" = 1 ] && [ "$cat_use" != none ]; then
    # An unlisted radio picked from Hamlib's list, on the port the user chose.
    if [ ! -e "$(_radio_byid_dir)/$_RADIO_OTHER_CAT" ] && [ ! -L "$(_radio_byid_dir)/$_RADIO_OTHER_CAT" ]; then
      log_error "The CAT port $_RADIO_OTHER_CAT is not plugged in any more. Plug in the radio's CAT cable, check ls -l /dev/serial/by-id, then run '$XX_PREFIX radio' again. Nothing was changed."
      return 1
    fi
    use_cat=1; cat_n="$_RADIO_OTHER_CAT"; can_key="$_RADIO_OTHER_PTT"
    # The interface's own port (same USB id, not excluded: an Icom's CP2102 shares the Digirig's
    # id but carries "_IC-" in its name) means CAT and keying share it.
    excl="$(radio_iface_get "$i" USB_EXCLUDE)" || excl=""
    # shellcheck disable=SC2053  # USB_EXCLUDE is a glob on purpose
    if { [ -z "$excl" ] || [[ "$cat_n" != $excl ]]; } \
      && _radio_usb_props "$(_radio_byid_dir)/$cat_n" && [ "$_RP_VID:$_RP_PID" = "$umatch" ]; then
      cat_on_iface=1
    fi
  elif [ "$(radio_profile_get "$r" CAT)" = yes ] && [ "$cat_use" != none ] && [ "$cat_via" = iface ]; then
    # No USB on the radio: CAT runs over the interface's own serial port (picked below).
    if [[ "$umatch" == *:* ]]; then
      need_serial=1
    else
      ui_note "The $rname is controlled (CAT) through a serial cable, which the $iname does not have, so apps will not read or set the frequency. A Digirig with the cable for this radio adds that."
    fi
  elif [ "$(radio_profile_get "$r" CAT)" = yes ] && [ "$cat_use" != none ]; then
    if cat_n="$(_radio_find_cat_usb "$r")"; then
      use_cat=1
    elif [ "$cat_use" = required ]; then
      label="$(radio_profile_get "$r" CAT_USB_LABEL)" || label="the radio's USB cable"
      log_error "The $rname's own USB port (computer control) was not found. Plug in $label, turn the radio on, and check it shows up in: ls -l /dev/serial/by-id (or run '$XX_PREFIX radio --detect'). Then run '$XX_PREFIX radio' again. Nothing was changed."
      return 1
    else
      ui_note "The $rname's own USB control port was not found, so apps will not read or set the frequency. Plug in its USB cable and run '$XX_PREFIX radio' again if you want that."
    fi
  fi
  amatch="$(radio_iface_get "$i" AUDIO_MATCH)"
  if [ "$amatch" = radio ]; then amatch="$(radio_profile_get "$r" BUILTIN_AUDIO)" || amatch=none; fi
  _RADIO_CARD_NUM=""; _RADIO_ALSA_IN=default; _RADIO_ALSA_OUT=default; _RADIO_PA_IN=default; _RADIO_PA_OUT=default
  if [ "$amatch" != none ]; then
    _radio_pick_card "$iname" "$amatch" || rc=$?
    case "$rc" in
      0) ;;
      2) printf 'Nothing was changed.\n' >&2; return 1 ;;
      *)
        log_error "The $iname was not found: no sound card named like ${amatch//|/ or } is plugged in. Plug $(radio_iface_get "$i" USB_LABEL || printf 'its USB cable') into the computer, wait 5 seconds, and check 'arecord -l' lists it (or run '$XX_PREFIX radio --detect'). Then run '$XX_PREFIX radio' again. Nothing was changed."
        return 1 ;;
    esac
  fi
  # The interface's own serial port is needed when it carries CAT (CAT_VIA=iface) or does the
  # keying (RTS): no CAT, or a CAT radio Hamlib cannot key whose CAT is on another port.
  _RADIO_SERIAL=""
  if [ "$iptt" = rts ] && [ "$umatch" != none ] && [ "$cat_on_iface" = 0 ] \
    && { [ "$use_cat" = 0 ] || [ "$can_key" != cat ]; }; then
    need_serial=1
  fi
  if [ "$need_serial" = 1 ]; then
    rc=0
    _radio_pick_iface_serial "$i" "$_RADIO_CARD_NUM" || rc=$?
    case "$rc" in
      0) ;;
      2) printf 'Nothing was changed.\n' >&2; return 1 ;;
      *)
        label="$(radio_iface_get "$i" USB_LABEL)" || label="its USB cable"
        log_error "The $iname's serial port (used for computer control and keying) was not found. Plug $label into the computer, wait 5 seconds, and check it shows up in: ls -l /dev/serial/by-id (or run '$XX_PREFIX radio --detect'). Then run '$XX_PREFIX radio' again. Nothing was changed."
        return 1 ;;
    esac
    if [ "$cat_via" = iface ] && [ "$picked" = 0 ] && [ "$(radio_profile_get "$r" CAT)" = yes ]; then
      use_cat=1; cat_on_iface=1; cat_n="$_RADIO_SERIAL"; _RADIO_SERIAL=""
    fi
  fi
  if [ -n "$_RADIO_CARD_NUM" ]; then
    pin="$(_radio_pulse_name sources "$_RADIO_CARD_NUM")" || pin=""
    pout="$(_radio_pulse_name sinks "$_RADIO_CARD_NUM")" || pout=""
    if [ -z "$pin" ] || [ -z "$pout" ]; then
      ui_note "Could not find this sound card in the desktop sound system (pactl), so WSJT-X and JS8Call keep their own sound card choice: pick it in their Settings > Audio."
    fi
  fi

  # 2. Work out the settings.
  baud="$(radio_profile_get "$r" BAUD)"
  hs="$(radio_profile_get "$r" HANDSHAKE)" || hs=None
  if [ "$use_cat" = 1 ] && [ "$picked" = 1 ]; then
    model="$_RADIO_OTHER_MODEL"; rig_name="$_RADIO_OTHER_NAME"; flrig=NONE; baud="$_RADIO_OTHER_BAUD"
    cat_dev=/dev/radio-cat
  elif [ "$use_cat" = 1 ]; then
    model="$(radio_profile_get "$r" RIG_MODEL)"
    rig_name="$(radio_profile_get "$r" RIG_NAME)" || rig_name=None
    flrig="$(radio_profile_get "$r" FLRIG_RIG)" || flrig=NONE
    cat_dev=/dev/radio-cat
  else
    model=1; rig_name=None; flrig=NONE
  fi
  if [ "$iptt" = vox ]; then
    ptt=vox
  elif [ "$cat_on_iface" = 1 ]; then
    ptt=rts; ptt_dev=/dev/radio-cat
  elif [ "$use_cat" = 1 ] && [ "$can_key" = cat ]; then
    ptt="cat"
  elif [ "$iptt" = rts ] && [ -n "$_RADIO_SERIAL" ]; then
    ptt=rts; ptt_dev=/dev/digirig
  else
    ptt=vox
  fi

  # 3. System changes, all journaled under "radio".
  _radio_udev_prepare || return 1
  rules="$(radio_iface_get "$i" RULES)" || rules=""
  if [ -n "$rules" ] && [ -n "$_RADIO_SERIAL" ]; then
    _radio_usb_props "$(_radio_byid_dir)/$_RADIO_SERIAL" \
      || { log_error "Could not read the USB details of $_RADIO_SERIAL. Unplug it, plug it back in and retry."; return 1; }
    _radio_udev_match "$_RP_VID" "$_RP_PID" "$_RP_SERIAL"
    _radio_install_rule "$rules" "$_RADIO_MATCH" || return 1
  else
    journal_file_uninstall radio "$(_radio_udev_dir)/60-amrron-digirig.rules" || return 1
  fi
  if [ "$use_cat" = 1 ]; then
    _radio_usb_props "$(_radio_byid_dir)/$cat_n" \
      || { log_error "Could not read the USB details of $cat_n. Unplug it, plug it back in and retry."; return 1; }
    _radio_udev_match "$_RP_VID" "$_RP_PID" "$_RP_SERIAL" "$_RP_IF"
    _radio_install_rule 60-amrron-radio.rules "$_RADIO_MATCH" || return 1
  else
    journal_file_uninstall radio "$(_radio_udev_dir)/60-amrron-radio.rules" || return 1
  fi
  # SDR++'s receiver rules are journaled under "radio" too (sdrpp::configure), so
  # `amrron radio --undo` removed them: put them back while SDR++ is installed.
  # state_get returns 1 when SDR++ has no state row: not installed.
  sdr_st="$(state_get sdrpp status)" || sdr_st=""
  if [ "$sdr_st" = ok ]; then
    journal_file_install radio "$XX_REPO_DIR/config/udev/60-amrron-sdr.rules" "$(_radio_udev_dir)/60-amrron-sdr.rules" 0644 || return 1
  fi
  _radio_udev_reload || return 1
  # shellcheck disable=SC2086  # the group list is split on purpose
  _radio_groups $_RADIO_GROUPS || return 1

  # 4. radio.conf (atomic, mode 600), then the app configs.
  _kv_write "$XX_CONFIG_DIR/radio.conf" \
    "XX_RADIO=$r" "XX_IFACE=$i" "XX_RIG_MODEL=$model" "XX_RIG_NAME=$rig_name" \
    "XX_FLRIG_RIG=$flrig" "XX_RIG_BAUD=$baud" "XX_RIG_HANDSHAKE=$hs" "XX_CAT_DEV=$cat_dev" \
    "XX_PTT_METHOD=$ptt" "XX_PTT_DEV=$ptt_dev" \
    "XX_AUDIO_ALSA_IN=$_RADIO_ALSA_IN" "XX_AUDIO_ALSA_OUT=$_RADIO_ALSA_OUT" \
    "XX_AUDIO_IN=$_RADIO_ALSA_IN" "XX_AUDIO_OUT=$_RADIO_ALSA_OUT" \
    "XX_AUDIO_PULSE_IN=$pin" "XX_AUDIO_PULSE_OUT=$pout" \
    "XX_AUDIO_PA_IN=$_RADIO_PA_IN" "XX_AUDIO_PA_OUT=$_RADIO_PA_OUT" \
    || { log_error "Could not save radio.conf. Check free disk space, then run '$XX_PREFIX radio' again."; return 1; }
  ui_ok "Saved: $rname with $iname (keying: $ptt, sound card: $_RADIO_ALSA_IN)."
  template_render_all \
    || { log_error "The radio is set up, but some app settings could not be updated (see above). Fix that, then run '$XX_PREFIX radio' again."; return 1; }
}

# radio_sdr_apply [rtlsdr]: udev rules for RTL-SDR, HackRF and Airspy plus the plugdev
# group; with "rtlsdr" also stop Linux's TV driver from grabbing an RTL-SDR stick.
radio_sdr_apply() {
  local src="$XX_REPO_DIR/config/udev/60-amrron-sdr.rules"
  local bl="$XX_REPO_DIR/config/modprobe/amrron-rtlsdr-blacklist.conf"
  [ -f "$src" ] || { log_error "$src is missing. Re-run the installer to restore it."; return 1; }
  _radio_udev_prepare || return 1
  journal_file_install radio "$src" "$(_radio_udev_dir)/60-amrron-sdr.rules" 0644 || return 1
  if [ "${1:-}" = rtlsdr ]; then
    [ -f "$bl" ] || { log_error "$bl is missing. Re-run the installer to restore it."; return 1; }
    journal_file_install radio "$bl" "$(_radio_modprobe_dir)/amrron-rtlsdr-blacklist.conf" 0644 || return 1
    ui_note "RTL-SDR: Linux normally treats the stick as a TV tuner and locks it. That TV driver is now switched off so SDR programs can use the stick. Unplug the stick and plug it back in (or restart) for this to take effect."
  fi
  _radio_udev_reload || return 1
  _radio_groups plugdev
}

# ---- GPS time ----
# Without internet nothing sets the clock, and FT8/JS8 fail once it drifts about 1 s. gpsd reads
# the GPS all the time (-n) and chrony takes the time from gpsd's shared memory segment 0.
# Adapted from AmRRON's setup script (gitlab.com/amrron/setup-scripts, GPL-3.0, S:2026-2075),
# but as journaled drop-in files with an undo, and the GPS named by /dev/serial/by-id.
# Everything is journaled under its own scope "gps": `amrron radio --undo` leaves the clock alone,
# and `gps_time_off` (amrron grid --gps-time-off) is the undo.

_gps_chrony_conf() { printf '%s\n' "${XX_CHRONY_CONF:-/etc/chrony/chrony.conf}"; }
_gps_chrony_confd() { printf '%s\n' "${XX_CHRONY_CONFD:-/etc/chrony/conf.d}"; }
_gps_default() { printf '%s\n' "${XX_GPSD_DEFAULT:-/etc/default/gpsd}"; }
_gps_dropin() { printf '%s/%s-gps.conf\n' "$(_gps_chrony_confd)" "$XX_NAME"; }
# Undo commands must also finish once gpsd or chrony is uninstalled (systemctl then says
# "Unit not found"); a failing row would stop every later undo.
_GPS_RESTART="sudo systemctl try-restart gpsd.service chrony.service 2>/dev/null || true" # allow-fail: the units may be gone when this is undone
_GPS_DISABLE="sudo systemctl disable --now gpsd.service 2>/dev/null || true" # allow-fail: gpsd may be uninstalled by then

# gps_time_devices: print the /dev/serial/by-id names that look like a GPS receiver
# (u-blox, or GPS/GNSS in the name).
gps_time_devices() {
  local n
  while IFS= read -r n; do
    case "${n,,}" in *u-blox*|*gps*|*gnss*) printf '%s\n' "$n" ;; esac
  done < <(_radio_byid_names)
}

# _gps_other_ports: by-id names that are not the radio's CAT or keying port (radio.conf), for
# GPS receivers whose name does not say GPS (e.g. a Prolific-based BU-353).
_gps_other_ports() {
  local n d c p t
  local -a radio=()
  for c in XX_CAT_DEV XX_PTT_DEV; do
    p="$(radio_conf_get "$c" 2>/dev/null)" || p=""
    case "$p" in /*) t="$(readlink -f -- "$p")" && radio+=("$t") ;; esac
  done
  d="$(_radio_byid_dir)"
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    t="$(readlink -f -- "$d/$n")" || t=""
    for p in "${radio[@]}"; do
      if [ -n "$t" ] && [ "$t" = "$p" ]; then continue 2; fi
    done
    printf '%s\n' "$n"
  done < <(_radio_byid_names)
}

# gps_time_is_set: rc 0 when our chrony drop-in is installed (journaled).
gps_time_is_set() {
  local rows
  rows="$(journal_list gps)" || return 1
  XX_J_A1="$(_gps_dropin)" awk -F'\t' '$3 == "file" && $4 == ENVIRON["XX_J_A1"] { f = 1 } END { exit !f }' <<< "$rows"
}

# _gps_render <src> <device> <dest>: copy a config/ template, filling @PREFIX@ and @DEVICE@.
_gps_render() {
  local text
  [ -f "$1" ] || { log_error "$1 is missing. Re-run the installer to restore it."; return 1; }
  text="$(cat "$1")" || { log_error "Could not read $1. Re-run the installer to restore it."; return 1; }
  text="${text//@PREFIX@/$XX_PREFIX}"; text="${text//@DEVICE@/$2}"
  printf '%s\n' "$text" > "$3" || { log_error "Could not write $3. Check free disk space."; return 1; }
}

# gps_time_apply [by-id name]: set the clock from the GPS (opt-in). Without a name: the GPS
# found by name, a question when there are several, and when none is named like a GPS, a pick
# from the other USB serial ports (never the radio's). Nothing is changed when something is missing.
gps_time_apply() {
  local dev="${1:-}" conf confd n tdir rc=0
  local -a found=()
  if ! command -v gpsd >/dev/null 2>&1 || ! command -v chronyc >/dev/null 2>&1; then
    log_error "Setting the clock from the GPS needs gpsd and chrony. Fix: run '$XX_PREFIX setup --only gps', then try again. Nothing was changed."
    return 1
  fi
  conf="$(_gps_chrony_conf)"; confd="$(_gps_chrony_confd)"
  if ! grep -qF -- "$confd" <<< "$(grep -E '^[[:space:]]*confdir[[:space:]]' "$conf" 2>/dev/null)"; then
    log_error "$conf does not read extra settings from $confd, so the GPS clock cannot be added safely. Fix: add the line 'confdir $confd' to $conf (Linux Mint 22's chrony has it), then try again. Nothing was changed."
    return 1
  fi
  if [ -z "$dev" ]; then
    while IFS= read -r n; do
      [ -n "$n" ] && found+=("$n")
    done < <(gps_time_devices)
    if [ "${#found[@]}" -eq 0 ]; then
      while IFS= read -r n; do
        [ -n "$n" ] && found+=("$n")
      done < <(_gps_other_ports)
      if [ "${#found[@]}" -eq 0 ]; then
        log_error "No GPS receiver was found. Plug the GPS into a USB port, wait 5 seconds and check it shows up in: ls -l /dev/serial/by-id (a u-blox GPS shows as usb-u-blox_...). Then try again. Nothing was changed."
        return 1
      fi
      dev="$(ui_choose "No port is named like a GPS. Which USB serial port is your GPS? (Not the radio's. If unsure, unplug the GPS, see which line goes away, and run this again.)" "${found[@]}")" \
        || { printf 'Nothing was changed.\n' >&2; return 1; }
    elif [ "${#found[@]}" -eq 1 ]; then
      dev="${found[0]}"
    else
      dev="$(ui_choose "More than one GPS was found. Which one should set the clock?" "${found[@]}")" \
        || { printf 'Nothing was changed.\n' >&2; return 1; }
    fi
  fi
  if ! [[ "$dev" =~ ^[A-Za-z0-9._:+-]+$ ]] || [[ "$dev" == .* ]] \
    || { [ ! -e "$(_radio_byid_dir)/$dev" ] && [ ! -L "$(_radio_byid_dir)/$dev" ]; }; then
    log_error "The GPS '$dev' is not in /dev/serial/by-id. Plug it in and check: ls -l /dev/serial/by-id (use a name shown there). Nothing was changed."
    return 1
  fi
  tdir="$(mktemp -d "$XX_STATE_DIR/gps.XXXXXX")" || { log_error "Could not create a temporary folder in $XX_STATE_DIR. Check free disk space."; return 1; }
  _gps_render "$XX_REPO_DIR/config/gpsd/gpsd.default" "/dev/serial/by-id/$dev" "$tdir/gpsd" \
    && _gps_render "$XX_REPO_DIR/config/chrony/amrron-gps.conf" "" "$tdir/chrony" || rc=1
  # Journaled first, so an undo restarts both services after their files are restored.
  if [ "$rc" = 0 ]; then journal_cmd gps "$_GPS_RESTART" "$_GPS_RESTART" || rc=1; fi
  if [ "$rc" = 0 ]; then journal_file_install gps "$tdir/gpsd" "$(_gps_default)" 0644 || rc=1; fi
  if [ "$rc" = 0 ]; then journal_file_install gps "$tdir/chrony" "$(_gps_dropin)" 0644 || rc=1; fi
  rm -rf "$tdir"
  [ "$rc" = 0 ] || return 1
  # gpsd must run from boot, not only when a program connects. Journaled only if we enable it.
  if ! systemctl is-enabled gpsd.service >/dev/null 2>&1; then
    journal_cmd gps "sudo systemctl enable gpsd.service" "$_GPS_DISABLE" || return 1
  fi
  run_logged sudo systemctl restart gpsd.service \
    || { log_error "Could not restart gpsd. Fix: run 'sudo systemctl restart gpsd' and look at 'systemctl status gpsd'."; return 1; }
  run_logged sudo systemctl restart chrony.service \
    || { log_error "Could not restart chrony. Fix: run 'sudo systemctl restart chrony' and look at 'systemctl status chrony'."; return 1; }
  ui_ok "The computer's clock now follows the GPS ($dev)."
  ui_note "It takes a few minutes after the GPS gets a fix (near a window or outside). Check with: $XX_PREFIX doctor. gpsd now reads only this GPS, so it never grabs other USB serial ports such as the radio's. Turn it off with: $XX_PREFIX grid --gps-time-off"
}

# gps_time_off: take GPS time sync back (journal scope gps): gpsd disabled again only if we
# enabled it, the chrony drop-in removed, gpsd's settings restored, both services restarted.
gps_time_off() {
  if ! gps_time_is_set; then
    ui_note "GPS time sync is not set up, so there is nothing to take back."
    return 0
  fi
  journal_undo gps || return 1
  ui_ok "GPS time sync is off: gpsd and chrony are back to how they were."
}
