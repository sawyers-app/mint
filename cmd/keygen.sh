# shellcheck shell=bash
# summary: Make a one-time pad or random encryption keys (no sudo needed)
# Sourced by bin/dispatch (amrron keygen); defines cmd_main.
#
# Idea and pad layout from AmRRON's Files/OTP/otp.sh, Files/aes256_key.sh and
# Files/arc4_keys.sh (https://gitlab.com/amrron/setup-scripts, GPL-3.0); rewritten here.
# Differences, on purpose: the numbers come from /dev/urandom without sudo; an AES-256
# key is 32 random bytes straight from it (theirs hashed a 16-byte salt, or a typed
# passphrase); files are private (mode 600) and never overwritten; the conversion
# table's REQ is 98 (theirs printed 88, the same number as Y).
# Test override: XX_RANDOM_SOURCE (default /dev/urandom).

_keygen_usage() {
  cat <<U
Usage: ${XX_PREFIX} keygen [otp|aes|arc4] [--pages N | --count N] [--out <file>|-]
  otp     a one-time pad book: pages of 5-digit groups, plus the conversion table
          (--pages N, 1-100, default 10)
  aes     AES-256 keys, 64 hex digits each (--count N, 1-100, default 10)
  arc4    ARC4 keys, 10 hex digits each, the format AmRRON's script made (--count N, default 10)
  --out   where to save it (default: your Documents folder). '-' prints it on the screen only.
  With no kind, you are asked which one. Files are readable by you only.
U
}

_kg_src() { printf '%s\n' "${XX_RANDOM_SOURCE:-/dev/urandom}"; }

_kg_src_ok() {
  [ -r "$(_kg_src)" ] && return 0
  log_error "Cannot read random numbers from $(_kg_src). Fix: this needs a normal Linux system; check that /dev/urandom exists, then retry."
  return 1
}

# _kg_digits <n>: print n random decimal digits. tr keeps only the bytes '0'-'9' (10 of
# the 256 equally likely byte values), so every digit is equally likely.
_kg_digits() {
  local n="$1" buf="" more
  while [ "${#buf}" -lt "$n" ]; do
    more="$(head -c $(( (n - ${#buf}) * 30 + 256 )) "$(_kg_src)" | LC_ALL=C tr -dc '0-9')" \
      || { log_error "Reading random numbers failed. Fix: retry; if it keeps failing, see '$XX_PREFIX log'."; return 1; }
    # A source that gives no digits at all would loop forever: fail closed instead.
    [ -n "$more" ] || { log_error "The random source $(_kg_src) gave no data. Fix: this needs a normal Linux system with a working /dev/urandom; retry after a restart."; return 1; }
    buf+="$more"
  done
  printf '%s\n' "${buf:0:$n}"
}

# _kg_hex <bytes>: print that many random bytes as lowercase hex.
_kg_hex() {
  local h
  h="$(od -An -v -tx1 -N "$1" "$(_kg_src)" | tr -d ' \n')" || h=""
  if [ "${#h}" -ne $(( $1 * 2 )) ]; then
    log_error "Reading random numbers failed. Fix: retry; if it keeps failing, see '$XX_PREFIX log'."
    return 1
  fi
  printf '%s\n' "$h"
}

# _kg_otp <pages> <serial>: the pad book, AmRRON otp.sh layout (10 rows of five 5-digit groups).
_kg_otp() {
  local pages="$1" serial="$2" all p r g i=0 row
  all="$(_kg_digits $(( pages * 250 )))" || return 1
  printf 'ONE-TIME PAD  book %s  (%s pages)  Use each page for ONE message, then destroy it. Keep it secret.\n\n' "$serial" "$pages"
  for ((p = 1; p <= pages; p++)); do
    printf '%s%22s\n' "$serial" "$p/$pages"
    for ((r = 1; r <= 10; r++)); do
      row=""
      for ((g = 1; g <= 5; g++)); do
        row+="${all:i:5}  "
        i=$((i + 5))
      done
      printf '%s\n' "${row%  }"
    done
    printf '%s\n' "--------------------------------"
  done
  printf '%s\n' \
    "Conversion Table No.1 (EN)" \
    "     B-70  P-80  FIG-90" \
    "A-1  C-71  Q-81  (.)-91" \
    "E-2  D-72  R-82  (:)-92" \
    "I-3  F-73  S-83  (')-93" \
    "N-4  G-74  U-84  ( )-94" \
    "O-5  H-75  V-85  (+)-95" \
    "T-6  J-76  W-86  (-)-96" \
    "     K-77  X-87  (=)-97" \
    "     L-78  Y-88  REQ-98" \
    "     M-79  Z-89  SPC-99" \
    "Code-0     -E   +D"
}

# _kg_keys <aes|arc4> <count>
_kg_keys() {
  local kind="$1" count="$2" i k dtg
  dtg="$(date -u +%Y%m%dT%H%M%SZ)"
  for ((i = 1; i <= count; i++)); do
    if [ "$kind" = aes ]; then
      k="$(_kg_hex 32)" || return 1
      printf 'AES-256 key %d %s: %s\n' "$i" "$dtg" "$k"
    else
      k="$(_kg_hex 5)" || return 1
      printf 'ARC4 key %d: %s\n' "$i" "$k"
    fi
  done
}

# _kg_notes <kind>: the plain warnings (the caller sends them to stderr when the pad itself
# went to the screen).
_kg_notes() {
  case "$1" in
    otp)
      printf '%s\n' \
        "How to use a one-time pad safely:" \
        "  - Make exactly two copies: one for you and one for the person you will write to. Hand it over in person." \
        "  - Use each page for one message only, then destroy it (burn or shred). Never use a page twice." \
        "  - Keep it secret: anyone who sees a copy can read your messages." \
        "  - Delete the file once it is printed." ;;
    aes)
      printf '%s\n' \
        "Keep these keys secret, and share each one only with the people who must read the messages." \
        "Use a new key when one may have been seen by anyone else." ;;
    arc4)
      printf '%s\n' \
        "ARC4 with a 10-digit key is weak: a computer can break it quickly. Use these keys only where your" \
        "group's plan asks for ARC4; for anything that matters use AES-256 ('$XX_PREFIX keygen aes')." ;;
  esac
  printf '%s\n' "On amateur (ham) radio, US rules (FCC Part 97.113) do not allow messages encoded to hide their meaning;" \
    "use these for practice, or on services where encryption is allowed."
}

_kg_count_ok() {  # <value> <name>
  case "$1" in ''|*[!0-9]*) ;; *) [ "$1" -ge 1 ] && [ "$1" -le 100 ] && return 0 ;; esac
  printf 'Error: %s must be a number from 1 to 100 (you gave "%s").\n' "$2" "$1" >&2
  return 1
}

cmd_main() {
  local kind="" n="" out="" choice dir stamp body serial
  case "${1:-}" in
    -h|--help) _keygen_usage; return 0 ;;
    otp|aes|arc4) kind="$1"; shift ;;
    "") ;;
    *) printf 'Unknown kind: %s\n' "$1" >&2; _keygen_usage >&2; return 2 ;;
  esac
  while [ $# -gt 0 ]; do
    case "$1" in
      --pages|--count)
        { [ "$kind" = otp ] && [ "$1" = --pages ]; } || { [ "$kind" != otp ] && [ "$1" = --count ]; } \
          || { printf 'Error: use --pages with otp and --count with aes or arc4.\n' >&2; return 2; }
        [ $# -ge 2 ] || { printf 'Error: %s needs a number.\n' "$1" >&2; return 2; }
        _kg_count_ok "$2" "$1" || return 2
        n="$2"; shift ;;
      --out)
        if [ $# -lt 2 ] || [ -z "$2" ]; then printf 'Error: --out needs a file name (or - for the screen).\n' >&2; return 2; fi
        out="$2"; shift ;;
      *) printf 'Unknown option: %s\n' "$1" >&2; _keygen_usage >&2; return 2 ;;
    esac
    shift
  done
  if [ -z "$kind" ]; then
    choice="$(ui_choose "What would you like to make?" \
      "One-time pad (paper pad of random numbers)" \
      "AES-256 keys (strong keys for encryption programs)" \
      "ARC4 keys (short keys, only if your group's plan asks for them)")" \
      || { ui_note "Nothing was made."; return 0; }
    case "$choice" in One*) kind=otp ;; AES*) kind=aes ;; *) kind=arc4 ;; esac
  fi
  [ -n "$n" ] || n=10
  _kg_src_ok || return 1
  stamp="$(date +%Y%m%d-%H%M%S)"
  if [ "$kind" = otp ]; then
    serial="$(_kg_digits 5)" || return 1
    body="$(_kg_otp "$n" "$serial")" || return 1
  else
    body="$(_kg_keys "$kind" "$n")" || return 1
  fi
  if [ "$out" = - ]; then
    printf '%s\n' "$body"
    _kg_notes "$kind" >&2
    return 0
  fi
  if [ -z "$out" ]; then
    dir="$HOME/Documents"
    [ -d "$dir" ] || dir="$HOME"
    case "$kind" in
      otp) out="$dir/otp-$serial.txt" ;;
      aes) out="$dir/aes256-keys-$stamp.txt" ;;
      arc4) out="$dir/arc4-keys-$stamp.txt" ;;
    esac
  fi
  if [ -e "$out" ] || [ -L "$out" ]; then
    log_error "$out already exists, so it was not overwritten. Fix: choose another name with --out, or move the old file away."
    return 1
  fi
  # noclobber + umask 077: a new file only, readable by you only.
  if ! (set -o noclobber; umask 077; printf '%s\n' "$body" > "$out") 2>> "$XX_LOG_FILE"; then
    log_error "Could not save $out. Fix: check the folder exists and has free space, or choose another place with --out."
    return 1
  fi
  ui_ok "Saved to: $out (only you can read it)"
  _kg_notes "$kind"
}
