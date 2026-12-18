# shellcheck shell=bash
# Radio setup: radio + interface profiles -> udev rules, groups, radio.conf, app configs.
#
# Profiles live in radios/: <id>.conf (a radio) and iface-<id>.conf (how it connects).
# Both are KEY=VALUE files, parsed with _kv_get, never sourced.
#   radio: NAME RIG_MODEL BAUD CAT=yes|no NOTE IFACES, and optionally RIG_NAME FLRIG_RIG
#          HANDSHAKE, CAT_USB (glob of the radio's own CAT port in /dev/serial/by-id),
#          CAT_USB_LABEL, BUILTIN_AUDIO (sound card names for the "builtin" interface)
#   iface: NAME PTT_METHOD=cat|rts|vox USB_MATCH (vid:pid, radio or none) AUDIO_MATCH (sound
#          card names separated by |, radio or none) NOTE, and optionally USB_EXCLUDE
#          (by-id glob to skip), USB_LABEL, RULES (udev rule file in config/udev)
#
# Keying: when the radio has CAT and an interface is connected, apps key over CAT (the
# vendors' first choice); otherwise the interface's PTT_METHOD is used.
#
# Every change outside $HOME goes through journal_* under scope "radio", so
# `journal_undo radio` takes it all back. radio.conf in $XX_CONFIG_DIR is the contract
# lib/template.sh reads.
#
# Test overrides: XX_SERIAL_BYID_DIR (/dev/serial/by-id), XX_UDEV_DIR (/etc/udev/rules.d),
# XX_MODPROBE_DIR (/etc/modprobe.d), XX_RADIO_DIR ($XX_REPO_DIR/radios).
# Sourced, never executed. Needs core, ui, journal, identity (_kv_get, _kv_write) and,
# for radio_apply, state + template (template_render_all).

_RADIO_GROUPS="dialout audio plugdev"

_radio_dir() { printf '%s\n' "${XX_RADIO_DIR:-$XX_REPO_DIR/radios}"; }
_radio_byid_dir() { printf '%s\n' "${XX_SERIAL_BYID_DIR:-/dev/serial/by-id}"; }
_radio_udev_dir() { printf '%s\n' "${XX_UDEV_DIR:-/etc/udev/rules.d}"; }
_radio_modprobe_dir() { printf '%s\n' "${XX_MODPROBE_DIR:-/etc/modprobe.d}"; }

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
  for id in ft-891 ic-7300 ic-705 ic-9700 anytone baofeng other; do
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
}

# ---- detection ----

# _radio_usb_props <path>: set _RP_VID _RP_PID _RP_SERIAL _RP_IF from udev; rc 1 if unknown.
_radio_usb_props() {
  local out line
  _RP_VID=""; _RP_PID=""; _RP_SERIAL=""; _RP_IF=""
  out="$(udevadm info -q property -n "$1" 2>/dev/null)" || return 1
  while IFS= read -r line; do
    case "$line" in
      ID_VENDOR_ID=*) _RP_VID="${line#*=}" ;;
      ID_MODEL_ID=*) _RP_PID="${line#*=}" ;;
      ID_SERIAL_SHORT=*) _RP_SERIAL="${line#*=}" ;;
      ID_USB_INTERFACE_NUM=*) _RP_IF="${line#*=}" ;;
    esac
  done <<< "$out"
  [ -n "$_RP_VID" ] && [ -n "$_RP_PID" ]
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

# _radio_cards: print "<num><TAB><id><TAB><name><TAB><dev>" per capture card from
# `arecord -l` (first device of each card). No arecord or no cards prints nothing.
_radio_cards() {
  local out line seen=" "
  local re='^card ([0-9]+): ([^ ]+) \[([^]]*)\], device ([0-9]+):'
  command -v arecord >/dev/null 2>&1 || return 0
  # arecord -l fails when there is no sound card at all: that is "no cards", not an error.
  out="$(LC_ALL=C arecord -l 2>/dev/null)" || return 0
  while IFS= read -r line; do
    [[ "$line" =~ $re ]] || continue
    case "$seen" in *" ${BASH_REMATCH[1]} "*) continue ;; esac
    seen+="${BASH_REMATCH[1]} "
    printf '%s\t%s\t%s\t%s\n' "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[4]}"
  done <<< "$out"
}

# radio_detect_devices: list USB serial devices (vendor:product, by-id name) and sound cards.
radio_detect_devices() {
  local n any=0 num id name dev d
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
  while IFS=$'\t' read -r num id name dev; do
    [ -n "$num" ] || continue
    any=1
    printf '  card %s: %s [%s], device %s\n' "$num" "$id" "$name" "$dev"
  done < <(_radio_cards)
  [ "$any" = 1 ] || printf '  (none found)\n'
}

# _radio_find_iface_serial <iface>: print the by-id name of the interface's serial port.
_radio_find_iface_serial() {
  local match excl n
  match="$(radio_iface_get "$1" USB_MATCH)" || return 1
  excl="$(radio_iface_get "$1" USB_EXCLUDE)" || excl=""
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    # shellcheck disable=SC2053  # USB_EXCLUDE is a glob on purpose
    if [ -n "$excl" ] && [[ "$n" == $excl ]]; then continue; fi
    _radio_usb_props "$(_radio_byid_dir)/$n" || continue
    if [ "$_RP_VID:$_RP_PID" = "$match" ]; then
      printf '%s\n' "$n"
      return 0
    fi
  done < <(_radio_byid_names)
  return 1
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

# _radio_pick_card <label> <patterns>: set _RADIO_CARD to "plughw:CARD=<id>,DEV=<dev>".
# One match is used as is; several are offered in a menu.
# rc 0 picked, 1 none found, 2 cancelled.
_radio_pick_card() {
  local label="$1" num id name dev p hit choice i
  local -a pats=() opts=() vals=()
  IFS='|' read -r -a pats <<< "$2"
  _RADIO_CARD=""
  while IFS=$'\t' read -r num id name dev; do
    [ -n "$num" ] || continue
    hit=0
    for p in "${pats[@]}"; do
      if [ -n "$p" ] && [[ "${name,,}" == *"${p,,}"* || "${id,,}" == *"${p,,}"* ]]; then hit=1; fi
    done
    [ "$hit" = 1 ] || continue
    opts+=("card $num: $name ($id)")
    vals+=("plughw:CARD=$id,DEV=$dev")
  done < <(_radio_cards)
  case "${#opts[@]}" in
    0) return 1 ;;
    1) _RADIO_CARD="${vals[0]}"; return 0 ;;
  esac
  choice="$(ui_choose "More than one sound card looks like the $label. Which sound card is it? (If unsure, unplug the others and run this again.)" "${opts[@]}")" || return 2
  for i in "${!opts[@]}"; do
    if [ "${opts[i]}" = "$choice" ]; then _RADIO_CARD="${vals[i]}"; return 0; fi
  done
  return 2
}

# ---- udev ----

# _radio_udev_match <vid> <pid> [serial] [ifnum]: set _RADIO_MATCH to the rule's match keys.
# A serial that cannot sit safely in a rule (spaces, quotes) is left out, with a warning.
_radio_udev_match() {
  local m="ENV{ID_VENDOR_ID}==\"$1\", ENV{ID_MODEL_ID}==\"$2\""
  if [ -z "${3:-}" ]; then
    log_warn "This USB device reports no serial number, so its rule matches any device with id $1:$2. If the wrong adapter gets the name, unplug the other one."
  elif [[ "$3" =~ ^[A-Za-z0-9._-]+$ ]]; then
    m+=", ENV{ID_SERIAL_SHORT}==\"$3\""
  else
    log_info "USB serial '$3' has characters a udev rule cannot match safely; matching id $1:$2 (and port) only."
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
# changed when a device is missing or the sound-card question is cancelled.
radio_apply() {
  local r="${1:-}" i="${2:-}" rname iname use_cat=0 ptt ptt_dev=none cat_dev=none
  local model rig_name flrig baud hs amatch umatch serial_n="" cat_n="" label rc=0 rules
  _radio_check_ids "$r" "$i" || return 2
  rname="$(radio_profile_get "$r" NAME)"
  iname="$(radio_iface_get "$i" NAME)"
  if [ "$(radio_profile_get "$r" CAT)" = yes ] && [ "$i" != none ]; then use_cat=1; fi

  # 1. Find every device first; refuse before touching anything.
  umatch="$(radio_iface_get "$i" USB_MATCH)"
  if [ "$umatch" != none ] && [ "$umatch" != radio ]; then
    serial_n="$(_radio_find_iface_serial "$i")" || {
      label="$(radio_iface_get "$i" USB_LABEL)" || label="its USB cable"
      log_error "The $iname was not found. Plug $label into the computer, wait 5 seconds, and check it shows up in: ls -l /dev/serial/by-id (or run '$XX_PREFIX radio --detect'). Then run '$XX_PREFIX radio' again. Nothing was changed."
      return 1
    }
  fi
  if [ "$use_cat" = 1 ]; then
    cat_n="$(_radio_find_cat_usb "$r")" || {
      label="$(radio_profile_get "$r" CAT_USB_LABEL)" || label="the radio's USB cable"
      log_error "The $rname's own USB port (computer control) was not found. Plug in $label, turn the radio on, and check it shows up in: ls -l /dev/serial/by-id (or run '$XX_PREFIX radio --detect'). Then run '$XX_PREFIX radio' again. Nothing was changed."
      return 1
    }
  fi
  amatch="$(radio_iface_get "$i" AUDIO_MATCH)"
  if [ "$amatch" = radio ]; then amatch="$(radio_profile_get "$r" BUILTIN_AUDIO)" || amatch=none; fi
  _RADIO_CARD=default
  if [ "$amatch" != none ]; then
    _radio_pick_card "$iname" "$amatch" || rc=$?
    case "$rc" in
      0) ;;
      2) printf 'Nothing was changed.\n' >&2; return 1 ;;
      *)
        log_error "The $iname's sound card was not found. Check its USB cable is plugged in, then run 'arecord -l': it should list a card named like ${amatch//|/ or }. Then run '$XX_PREFIX radio' again. Nothing was changed."
        return 1 ;;
    esac
  fi

  # 2. Work out the settings.
  baud="$(radio_profile_get "$r" BAUD)"
  if [ "$use_cat" = 1 ]; then
    model="$(radio_profile_get "$r" RIG_MODEL)"
    rig_name="$(radio_profile_get "$r" RIG_NAME)" || rig_name=None
    flrig="$(radio_profile_get "$r" FLRIG_RIG)" || flrig=NONE
    hs="$(radio_profile_get "$r" HANDSHAKE)" || hs=None
    cat_dev=/dev/radio-cat
    ptt="cat"
  else
    model=1; rig_name=None; flrig=NONE; hs=None
    ptt="$(radio_iface_get "$i" PTT_METHOD)"
    if [ "$ptt" = cat ]; then ptt=vox; fi
    if [ "$ptt" = rts ]; then ptt_dev=/dev/digirig; fi
  fi

  # 3. System changes, all journaled under "radio".
  _radio_udev_prepare || return 1
  rules="$(radio_iface_get "$i" RULES)" || rules=""
  if [ -n "$rules" ]; then
    _radio_usb_props "$(_radio_byid_dir)/$serial_n" \
      || { log_error "Could not read the USB details of $serial_n. Unplug it, plug it back in and retry."; return 1; }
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
  _radio_udev_reload || return 1
  # shellcheck disable=SC2086  # the group list is split on purpose
  _radio_groups $_RADIO_GROUPS || return 1

  # 4. radio.conf (atomic, mode 600), then the app configs.
  _kv_write "$XX_CONFIG_DIR/radio.conf" \
    "XX_RADIO=$r" "XX_IFACE=$i" "XX_RIG_MODEL=$model" "XX_RIG_NAME=$rig_name" \
    "XX_FLRIG_RIG=$flrig" "XX_RIG_BAUD=$baud" "XX_RIG_HANDSHAKE=$hs" "XX_CAT_DEV=$cat_dev" \
    "XX_PTT_METHOD=$ptt" "XX_PTT_DEV=$ptt_dev" "XX_AUDIO_IN=$_RADIO_CARD" "XX_AUDIO_OUT=$_RADIO_CARD" \
    || { log_error "Could not save radio.conf. Check free disk space, then run '$XX_PREFIX radio' again."; return 1; }
  ui_ok "Saved: $rname with $iname (keying: $ptt, sound card: $_RADIO_CARD)."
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
