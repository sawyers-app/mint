# shellcheck shell=bash
# Identity: operator callsign/grid/name (user.conf) and secrets (secrets.conf).
# Both files are KEY=VALUE, mode 600, written atomically, and only ever PARSED,
# never sourced, so a value like $(rm -rf ~) stays inert text.
# Sourced, never executed. Needs core.sh (paths) and ui.sh (prompts).

# id_valid_call <s>: print the normalized callsign (upper case, /P /M /MM /QRP
# stripped) and return 0, or return 1.
id_valid_call() {
  local c p best="" prev=""
  local -a parts
  c="$(printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]')"
  c="${c#"${c%%[![:space:]]*}"}"
  c="${c%"${c##*[![:space:]]}"}"
  # strip portable suffixes (/P /M /MM /QRP /AM /A /B /<digit>) until stable
  while [ "$c" != "$prev" ]; do
    prev="$c"
    case "$c" in
      */QRP) c="${c%/QRP}" ;;
      */MM)  c="${c%/MM}" ;;
      */AM)  c="${c%/AM}" ;;
      */[PMAB0-9]) c="${c%/?}" ;;
    esac
  done
  case "$c" in /*|*/|*//*) return 1 ;; esac
  IFS='/' read -r -a parts <<< "$c"
  for p in "${parts[@]}"; do
    [[ "$p" =~ ^[A-Z0-9]{1,3}[0-9][A-Z0-9]{0,3}[A-Z]$ ]] || continue
    [ "${#p}" -gt "${#best}" ] && best="$p"
  done
  [ -n "$best" ] || return 1
  printf '%s\n' "$best"
}

# id_valid_grid <s>: print AA00 or AA00aa (Maidenhead) and return 0, or return 1.
id_valid_grid() {
  local g
  g="$(printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]')"
  g="${g#"${g%%[![:space:]]*}"}"
  g="${g%"${g##*[![:space:]]}"}"
  [[ "$g" =~ ^[A-R]{2}[0-9]{2}([A-X]{2})?$ ]] || return 1
  if [ "${#g}" -eq 6 ]; then
    g="${g:0:4}$(printf '%s' "${g:4:2}" | tr '[:upper:]' '[:lower:]')"
  fi
  printf '%s\n' "$g"
}

# No callsign yet: stored and written into the app configs as NOCALL (the placeholder
# Dire Wolf and ARIM use themselves). The apps are then set up to listen only.
XX_NOCALL=NOCALL

# _id_trim_upper <s>: print <s> upper-cased with leading/trailing blanks removed.
_id_trim_upper() {
  local c
  c="$(printf '%s' "${1:-}" | tr '[:lower:]' '[:upper:]')"
  c="${c#"${c%%[![:space:]]*}"}"
  printf '%s\n' "${c%"${c##*[![:space:]]}"}"
}

# id_norm_call <s>: like id_valid_call, but a blank answer, "nocall" or "n0call" (with a
# zero, an easy mistype; Dire Wolf treats it as no callsign too), any case, is accepted
# and printed as NOCALL.
id_norm_call() {
  local c
  c="$(_id_trim_upper "${1:-}")"
  if [ -z "$c" ] || [ "$c" = "$XX_NOCALL" ] || [ "$c" = N0CALL ]; then
    printf '%s\n' "$XX_NOCALL"
    return 0
  fi
  id_valid_call "$c"
}

# id_norm_grid <s>: like id_valid_grid, but a blank answer or "none" (any case: clears
# a saved grid) is accepted and prints nothing.
id_norm_grid() {
  local g
  g="$(_id_trim_upper "${1:-}")"
  if [ -z "$g" ] || [ "$g" = NONE ]; then
    printf '\n'
    return 0
  fi
  id_valid_grid "$g"
}

# id_is_nocall <call>: rc 0 when there is no real callsign (NOCALL or empty).
id_is_nocall() {
  [ -z "${1:-}" ] || [ "$1" = "$XX_NOCALL" ]
}

# id_nocall_note: the one listen-only note shown while there is no callsign.
id_nocall_note() {
  ui_note "No callsign set: the radio apps are set up to listen only. Don't transmit until you have a license and have run: ${XX_PREFIX:-amrron} user --edit"
}

# id_nogrid_note: without a grid, ARIM, gARIM and vARIM still send one. ARIM 2.12
# (src/ini.c, ini.h DEFAULT_TNC_GRIDSQ) uses "DM65" when arim.ini has no valid gridsq and
# hands it to the TNC (ardop_cmds.c: GRIDSQUARE) and to its beacon.
id_nogrid_note() {
  ui_note "No grid square set: ARIM, gARIM and vARIM send a made-up grid (DM65) when they transmit. Set yours first with: ${XX_PREFIX:-amrron} grid <your grid>"
}

# id_notes <call> <grid>: the listen-only note without a callsign, the grid note without a grid.
id_notes() {
  if id_is_nocall "${1:-}"; then id_nocall_note; fi
  if [ -z "${2:-}" ]; then id_nogrid_note; fi
}

# id_winlink_hint <old call> <new call>: from no callsign to a real one, point at the
# Winlink password (never asked while there was no callsign), unless one is stored.
id_winlink_hint() {
  id_is_nocall "${1:-}" || return 0
  ! id_is_nocall "${2:-}" || return 0
  if secret_get winlink >/dev/null 2>&1; then return 0; fi
  ui_note "Have a Winlink account? Add its password so Pat can use it: ${XX_PREFIX:-amrron} user --set-winlink-password"
}

# id_valid_name <s>: print the trimmed name and return 0 (1-64 chars, no control
# characters), or return 1.
id_valid_name() {
  local n="${1:-}"
  n="${n#"${n%%[![:space:]]*}"}"
  n="${n%"${n##*[![:space:]]}"}"
  [ -n "$n" ] || return 1
  [ "${#n}" -le 64 ] || return 1
  [[ "$n" != *[[:cntrl:]]* ]] || return 1
  printf '%s\n' "$n"
}

# _kv_get <file> <key>: print the value of the last matching KEY=VALUE line.
# Return 1 when the file or key is missing. Pure parsing, nothing is executed.
_kv_get() {
  local file="$1" key="$2" line found=1 val=""
  [ -f "$file" ] || return 1
  while IFS= read -r line || [ -n "$line" ]; do
    if [ "${line%%=*}" = "$key" ] && [[ "$line" == *=* ]]; then
      val="${line#*=}"
      found=0
    fi
  done < "$file"
  [ "$found" -eq 0 ] || return 1
  printf '%s\n' "$val"
}

# _kv_write <file> <key=value…>: replace those keys in <file> (other keys kept)
# atomically, mode 600 (the temp file is private before any content is written).
_kv_write() {
  local file="$1" pair rc=0
  shift
  for pair in "$@"; do
    case "$pair" in
      *$'\n'*) printf 'Error: a value contains a line break, which is not allowed. Remove the line break and try again.\n' >&2; return 1 ;;
    esac
  done
  mkdir -p "$(dirname "$file")"
  write_atomic --mode 600 "$file" _kv_lines "$file" "$@" || rc=$?
  case "$rc" in
    0) return 0 ;;
    1) printf 'Error: could not create a temporary file next to %s. Check free disk space and permissions.\n' "$file" >&2 ;;
    2) printf 'Error: could not write %s. Check free disk space.\n' "$file" >&2 ;;
    *) printf 'Error: could not replace %s. Check permissions on its folder.\n' "$file" >&2 ;;
  esac
  return 1
}

# _kv_lines <file> <key=value…>: print <file> without those keys, then the new pairs.
_kv_lines() {
  local file="$1" line pair k
  shift
  if [ -f "$file" ]; then
    while IFS= read -r line || [ -n "$line" ]; do
      for pair in "$@"; do
        k="${pair%%=*}"
        [ "${line%%=*}" != "$k" ] || continue 2
      done
      printf '%s\n' "$line"
    done < "$file"
  fi
  printf '%s\n' "$@"
}

# id_load: export XX_CALL XX_GRID XX_NAME_OP from user.conf. A non-empty value
# already in the environment wins over the file.
id_load() {
  local f="$XX_CONFIG_DIR/user.conf" v
  local env_call="${XX_CALL:-}" env_grid="${XX_GRID:-}" env_name="${XX_NAME_OP:-}"
  XX_CALL=""; XX_GRID=""; XX_NAME_OP=""
  if [ -f "$f" ]; then
    v="$(_kv_get "$f" XX_CALL)" && XX_CALL="$v"
    v="$(_kv_get "$f" XX_GRID)" && XX_GRID="$v"
    v="$(_kv_get "$f" XX_NAME_OP)" && XX_NAME_OP="$v"
  fi
  [ -z "$env_call" ] || XX_CALL="$env_call"
  [ -z "$env_grid" ] || XX_GRID="$env_grid"
  [ -z "$env_name" ] || XX_NAME_OP="$env_name"
  export XX_CALL XX_GRID XX_NAME_OP
}

# id_save: write XX_CALL XX_GRID XX_NAME_OP to user.conf (atomic, mode 600).
id_save() {
  _kv_write "$XX_CONFIG_DIR/user.conf" \
    "XX_CALL=${XX_CALL:-}" "XX_GRID=${XX_GRID:-}" "XX_NAME_OP=${XX_NAME_OP:-}"
}

# _id_ask <prompt> <what> <validator> <example> <current> <out-var>
# Re-prompts until valid. Cancel keeps <current>; returns 1 only when cancelled
# with nothing to keep. A validator may accept a blank answer (id_norm_call/grid).
_id_ask() {
  local prompt="$1" what="$2" validator="$3" example="$4" cur="$5" __out="$6" ans norm
  while :; do
    ans="$(ui_input "$prompt" "$cur")" || {
      [ -n "$cur" ] || return 1
      printf -v "$__out" '%s' "$cur"
      return 0
    }
    if norm="$("$validator" "$ans")"; then
      printf -v "$__out" '%s' "$norm"
      return 0
    fi
    printf '%s looks wrong — example: %s\n' "$what" "$example" >&2
  done
}

# id_prompt: ask for callsign, grid and name; sets (does not save) the XX_*
# variables. A blank callsign (or "nocall") becomes NOCALL and a blank grid stays
# blank: not everyone has a callsign yet or knows their grid square. Esc/cancel keeps
# the existing value; returns 1 if a value was cancelled and there was nothing to keep.
id_prompt() {
  local call grid name
  _id_ask "Callsign (leave blank if you don't have one yet)" Callsign id_norm_call \
    "KD7ABC, or leave it blank" "${XX_CALL:-}" call || return 1
  _id_ask "Grid square (leave blank if you don't know it, or type none to clear it; add it later with: ${XX_PREFIX:-amrron} grid)" "Grid square" id_norm_grid \
    "CN87 or CN87up, or leave it blank" "${XX_GRID:-}" grid || return 1
  _id_ask "Name" Name id_valid_name "Pat Smith" "${XX_NAME_OP:-}" name || return 1
  XX_CALL="$call"; XX_GRID="$grid"; XX_NAME_OP="$name"
  export XX_CALL XX_GRID XX_NAME_OP
}

# _secret_key_ok <key>: secret names are letters, digits and underscores (else an Error).
_secret_key_ok() {
  [[ "${1:-}" =~ ^[A-Za-z0-9_]+$ ]] && return 0
  printf 'Error: secret names may only use letters, digits and underscores.\n' >&2
  return 1
}

# secret_put <key> <value>: store the value in secrets.conf (mode 600), no questions.
# Failures print "Error: ..." on stderr. The value never goes through log_* or run_logged.
secret_put() {
  _secret_key_ok "${1:-}" || return 1
  [ -n "${2:-}" ] || { printf 'Error: the secret was empty, so nothing was saved. Run the command again and type a value.\n' >&2; return 1; }
  _kv_write "$XX_CONFIG_DIR/secrets.conf" "$1=$2"
}

# secret_set <key>: read the value with a hidden prompt, then secret_put it.
secret_set() {
  local val
  _secret_key_ok "${1:-}" || return 1
  val="$(ui_input "Enter the $1 secret" --password)" || return 1
  secret_put "$1" "$val"
}

# secret_get <key>: print the stored value on stdout only; return 1 if unset.
secret_get() {
  _secret_key_ok "${1:-}" || return 1
  _kv_get "$XX_CONFIG_DIR/secrets.conf" "$1"
}
