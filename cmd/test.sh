# shellcheck shell=bash
# summary: Check the radio: computer control, keying (only with your OK) and sound level
# Sourced by bin/dispatch. Reads radio.conf (written by the radio command); changes nothing.
#
# CAT ownership: when the station's rigctld (amrron-rigctld, started by the mode command)
# is running it is the only program that opens the radio's serial port, so every check
# goes through it on 127.0.0.1:4532. Otherwise rigctl opens the port directly.

_TEST_RIGCTLD_UNIT=amrron-rigctld.service
_TEST_RIGCTLD_ADDR=127.0.0.1:4532

_test_usage() {
  cat <<U
Usage: $XX_PREFIX test [--no-ptt]
  Checks that the radio answers over its control cable, offers a 1-second test
  transmission (only after you say yes), and records 3 seconds of sound to check the level.
  --no-ptt   skip the test transmission
U
}

# _test_unkey <rigctl args…>: send PTT off. Runs from a trap, so it never fails silently.
_test_unkey() {
  if ! run_logged timeout 5 rigctl "$@" T 0; then
    ui_fail "Could not confirm the radio stopped transmitting. If it is still transmitting, press its PTT/MOX button or switch it off NOW."
  fi
}

# _test_key <rigctl args…>: key, wait 1 second and unkey inside ONE rigctl run (its own
# \pause command), capped at 4 seconds. The EXIT trap sends PTT off again however the
# subshell ends (error, Ctrl+C, timeout).
_test_key() {
  (
    trap '_test_unkey "$@"' EXIT
    trap 'exit 130' INT TERM
    run_logged timeout 4 rigctl "$@" T 1 '\pause' 1 T 0
  )
}

# _test_rms_db <raw S16_LE file>: print the RMS level in dBFS (whole number), or "none".
_test_rms_db() {
  od -An -v -td2 "$1" | awk '
    { for (i = 1; i <= NF; i++) { s += $i * $i; n++ } }
    END {
      if (n == 0) { print "none"; exit }
      r = sqrt(s / n)
      if (r < 1) { print -99; exit }
      printf "%d\n", 20 * log(r / 32768) / log(10)
    }'
}

_test_audio() {
  local dev="$1" raw db
  command -v arecord >/dev/null 2>&1 || { ui_fail "arecord is missing, so the sound level cannot be checked. Install it with: sudo apt install alsa-utils"; return 1; }
  raw="$(mktemp "$XX_STATE_DIR/test-rec.XXXXXX")" || { ui_fail "Could not create a temporary file in $XX_STATE_DIR. Check free disk space."; return 1; }
  ui_note "Recording 3 seconds from $dev. Leave the radio on a quiet, open frequency (receiving noise is fine)."
  if ! run_logged arecord -D "$dev" -d 3 -f S16_LE -c 1 -r 8000 -t raw "$raw"; then
    rm -f "$raw"
    ui_fail "Could not record from $dev. If it says the device is busy, another program has the sound card: stop a running mode with '$XX_PREFIX mode off' (and close WSJT-X, JS8Call or fldigi), then retry. Otherwise check the interface's USB cable and run '$XX_PREFIX radio' again."
    return 1
  fi
  db="$(_test_rms_db "$raw")" || { rm -f "$raw"; ui_fail "Could not measure the recording."; return 1; }
  rm -f "$raw"
  if [ "$db" = none ]; then
    ui_fail "Nothing was recorded from $dev. Check the interface's USB cable, then run '$XX_PREFIX radio' again."
    return 1
  elif [ "$db" -lt -70 ]; then
    ui_fail "Receive sound is too low ($db dBFS): the computer hears almost nothing. Turn up the radio's data/line output level, or raise the capture level in 'alsamixer' (F6 to pick the card). When it is right, WSJT-X's input meter shows about 30 dB."
    return 1
  elif [ "$db" -gt -15 ]; then
    ui_fail "Receive sound is too hot ($db dBFS) and may distort. Turn down the radio's data/line output level, or lower the capture level in 'alsamixer' (F6 to pick the card). When it is right, WSJT-X's input meter shows about 30 dB."
    return 1
  fi
  ui_ok "Receive sound level OK ($db dBFS; WSJT-X's input meter should show about 30 dB)."
}

cmd_main() {
  local ptt_ok=1 conf fails=0 k v net=0 freq rc
  local XX_RIG_MODEL XX_RIG_BAUD XX_CAT_DEV XX_PTT_METHOD XX_PTT_DEV XX_AUDIO_IN XX_AUDIO_OUT XX_RIG_HANDSHAKE
  local XX_AUDIO_ALSA_IN XX_AUDIO_ALSA_OUT
  case "${1:-}" in
    "") ;;
    --no-ptt) ptt_ok=0 ;;
    -h|--help) _test_usage; return 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; _test_usage >&2; return 2 ;;
  esac
  conf="$XX_CONFIG_DIR/radio.conf"
  [ -f "$conf" ] || { ui_fail "No radio is set up yet. Run '$XX_PREFIX radio' first, then '$XX_PREFIX test'."; return 1; }
  if ! radio_session_ready; then
    ui_fail "This login session cannot use the radio's serial port and sound card yet. $(radio_relogin_msg "$XX_PREFIX test")"
    return 1
  fi
  for k in XX_RIG_MODEL XX_RIG_BAUD XX_CAT_DEV XX_PTT_METHOD XX_PTT_DEV XX_AUDIO_IN XX_AUDIO_OUT XX_RIG_HANDSHAKE \
           XX_AUDIO_ALSA_IN XX_AUDIO_ALSA_OUT; do
    v="$(_kv_get "$conf" "$k")" || v=""
    printf -v "$k" '%s' "$v"
  done
  local ain="${XX_AUDIO_ALSA_IN:-${XX_AUDIO_IN:-default}}" aout="${XX_AUDIO_ALSA_OUT:-${XX_AUDIO_OUT:-default}}"
  local -a cat_args=(-m "${XX_RIG_MODEL:-1}" -r "${XX_CAT_DEV:-none}" -s "${XX_RIG_BAUD:-9600}" -C "serial_handshake=${XX_RIG_HANDSHAKE:-None}")
  local -a key_args=()
  # CAT and RTS keying on one port (a radio whose CAT runs through the Digirig): Linux raises RTS
  # when the port opens and Hamlib only drops it again when PTT is RTS on that same port, so
  # without this the CAT read would key the radio.
  if [ "${XX_PTT_METHOD:-}" = rts ] && [ "${XX_PTT_DEV:-none}" != none ] && [ "${XX_PTT_DEV:-}" = "${XX_CAT_DEV:-}" ]; then
    cat_args+=(-P RTS -p "$XX_PTT_DEV")
  fi
  if systemctl --user is-active --quiet "$_TEST_RIGCTLD_UNIT" >/dev/null 2>&1; then
    net=1
    cat_args=(-m 2 -r "$_TEST_RIGCTLD_ADDR")
    ui_note "The station's rigctld is running, so the radio is checked through it ($_TEST_RIGCTLD_ADDR)."
  fi

  # 1. Computer control (CAT).
  if [ "${XX_CAT_DEV:-none}" != none ]; then
    if [ "$net" = 0 ] && [ ! -e "$XX_CAT_DEV" ]; then
      ui_fail "The radio's control port $XX_CAT_DEV was not found. Plug in the radio's USB cable and turn the radio on; if it still fails, run '$XX_PREFIX radio' again."
      fails=$((fails + 1)); ptt_ok=0
    elif [ "$net" = 0 ] && { [ ! -r "$XX_CAT_DEV" ] || [ ! -w "$XX_CAT_DEV" ]; }; then
      ui_fail "Your account cannot open the radio's control port $XX_CAT_DEV yet. $(radio_relogin_msg "$XX_PREFIX test")"
      fails=$((fails + 1)); ptt_ok=0
    elif ! command -v rigctl >/dev/null 2>&1; then
      ui_fail "rigctl (Hamlib) is not installed. Install it with: $XX_PREFIX setup --only hamlib"
      fails=$((fails + 1)); ptt_ok=0
    elif freq="$(timeout 10 rigctl "${cat_args[@]}" f 2>> "$XX_LOG_FILE")" && [[ "$freq" =~ ^[0-9]+$ ]]; then
      ui_ok "The radio answered: $(awk -v f="$freq" 'BEGIN { printf "%.6f", f / 1000000 }') MHz."
    else
      ui_fail "The radio did not answer on $XX_CAT_DEV. Check it is on, and that its CAT/CI-V baud rate menu matches ${XX_RIG_BAUD:-9600} (see the notes in '$XX_PREFIX radio')."
      fails=$((fails + 1)); ptt_ok=0
    fi
  else
    ui_skip "No computer control (CAT) for this radio; skipping the frequency check."
  fi

  # 2. Keying: only with an explicit yes, at most about 1 second.
  case "${XX_PTT_METHOD:-vox}" in
    cat) key_args=("${cat_args[@]}") ;;
    rts)
      if [ "$net" = 1 ]; then
        key_args=("${cat_args[@]}")
      elif [ ! -e "${XX_PTT_DEV:-none}" ]; then
        if [ "$ptt_ok" = 1 ]; then
          ui_fail "The keying port ${XX_PTT_DEV:-none} was not found. Plug in the interface's USB cable; if it still fails, run '$XX_PREFIX radio' again."
          fails=$((fails + 1)); ptt_ok=0
        fi
      elif [ ! -r "$XX_PTT_DEV" ] || [ ! -w "$XX_PTT_DEV" ]; then
        if [ "$ptt_ok" = 1 ]; then
          ui_fail "Your account cannot open the keying port $XX_PTT_DEV yet. $(radio_relogin_msg "$XX_PREFIX test")"
          fails=$((fails + 1)); ptt_ok=0
        fi
      else
        key_args=(-m 1 -P RTS -p "$XX_PTT_DEV")
      fi ;;
  esac
  if [ "$ptt_ok" = 1 ]; then
    printf 'WARNING: the next step makes your radio TRANSMIT for 1 second. Only say yes if an antenna or dummy load is connected, you are licensed for the frequency, and it is clear.\n'
    if ui_confirm "Transmit for 1 second now?"; then
      if [ "${XX_PTT_METHOD:-vox}" = vox ]; then
        rc=0
        run_logged timeout 1 speaker-test -D "$aout" -t sine -f 1500 -c 1 || rc=$?
        # timeout ends the tone after 1 second on purpose (exit 124).
        if [ "$rc" -ne 0 ] && [ "$rc" -ne 124 ]; then
          ui_fail "Could not play the test tone on $aout. If the sound card is busy, stop a running mode with '$XX_PREFIX mode off'; otherwise run '$XX_PREFIX radio' again to pick the sound card."
          fails=$((fails + 1))
        fi
      elif ! _test_key "${key_args[@]}"; then
        ui_fail "Keying the radio failed; see latest.log."
        fails=$((fails + 1))
      fi
      ui_note "Did the radio's TX light come on for about a second? If not, see the notes in '$XX_PREFIX radio'."
    else
      ui_skip "Test transmission skipped."
    fi
  fi

  # 3. Receive sound level.
  _test_audio "$ain" || fails=$((fails + 1))

  if [ "$fails" -gt 0 ]; then
    ui_fail "$fails check(s) need attention (details above; full log: latest.log)."
    return 1
  fi
  ui_ok "All radio checks passed."
}
