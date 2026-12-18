# shellcheck shell=bash
# Per-app install state: $XX_STATE_DIR/state.tsv, columns: id ver method status epoch.
# status is ok | skipped | failed:<class>. Fields are tab-separated, never empty.
# Requires xx_paths_init (lib/core.sh).

_state_file() { printf '%s/state.tsv\n' "$XX_STATE_DIR"; }

_state_classes="network download checksum apt_lock dpkg_interrupted dependency build disk_full unsupported user_skipped unknown"

# _state_valid_status <status>
_state_valid_status() {
  local c
  case "$1" in
    ok|skipped) return 0 ;;
    failed:*)
      for c in $_state_classes; do
        [ "failed:$c" = "$1" ] && return 0
      done
      ;;
  esac
  return 1
}

# state_set <id> <ver> <method> <status>: replace the id's row atomically.
state_set() {
  local id="${1:-}" ver="${2:-}" method="${3:-}" status="${4:-}" f tmp f_arg
  for f_arg in "$id" "$ver" "$method" "$status"; do
    case "$f_arg" in
      '') log_error "state_set: empty field. Every state field needs a value (use 'float' for floating versions)."; return 2 ;;
      *[$'\t\n']*) log_error "state_set: a field contains a tab or newline. Remove it and retry."; return 2 ;;
    esac
  done
  if ! _state_valid_status "$status"; then
    log_error "state_set: unknown status '$status'. Use ok, skipped, or failed:<class> with a known class."
    return 2
  fi
  f="$(_state_file)"
  tmp="$f.tmp.$$"
  if [ -f "$f" ]; then
    XX_S_ID="$id" awk -F'\t' '$1 != ENVIRON["XX_S_ID"]' "$f" > "$tmp" \
      || { rm -f "$tmp"; log_error "Could not update the state file. Check free disk space and retry."; return 1; }
  else
    : > "$tmp"
  fi
  printf '%s\t%s\t%s\t%s\t%s\n' "$id" "$ver" "$method" "$status" "$(date +%s)" >> "$tmp" \
    || { rm -f "$tmp"; log_error "Could not update the state file. Check free disk space and retry."; return 1; }
  mv -f "$tmp" "$f" || { rm -f "$tmp"; log_error "Could not update the state file. Check free disk space and retry."; return 1; }
}

# state_get <id> <field>: print one field (id|ver|method|status|epoch); rc 1 if no row.
state_get() {
  local id="${1:-}" field="${2:-}" col f out
  case "$field" in
    id) col=1 ;; ver) col=2 ;; method) col=3 ;; status) col=4 ;; epoch) col=5 ;;
    *) log_error "state_get: unknown field '$field'. Use id, ver, method, status, or epoch."; return 2 ;;
  esac
  f="$(_state_file)"
  [ -f "$f" ] || return 1
  out="$(XX_S_ID="$id" awk -F'\t' -v c="$col" '$1 == ENVIRON["XX_S_ID"] { print $c; found = 1; exit } END { exit !found }' "$f")" || return 1
  printf '%s\n' "$out"
}

# state_is_current <id> <ver>: 0 when status is ok and the recorded ver matches,
# or when the wanted ver is "float" (floating apps have nothing to compare).
state_is_current() {
  local id="${1:-}" ver="${2:-}" st have
  st="$(state_get "$id" status)" || return 1
  [ "$st" = ok ] || return 1
  [ "$ver" = float ] && return 0
  have="$(state_get "$id" ver)" || return 1
  [ "$have" = "$ver" ]
}

# state_del <id>: forget the id's row (after an app is removed). No row is fine.
state_del() {
  local id="${1:-}" f tmp
  [ -n "$id" ] || { log_error "state_del: no app id given."; return 2; }
  f="$(_state_file)"
  [ -f "$f" ] || return 0
  tmp="$f.tmp.$$"
  XX_S_ID="$id" awk -F'\t' '$1 != ENVIRON["XX_S_ID"]' "$f" > "$tmp" \
    || { rm -f "$tmp"; log_error "Could not update the state file. Check free disk space and retry."; return 1; }
  mv -f "$tmp" "$f" || { rm -f "$tmp"; log_error "Could not update the state file. Check free disk space and retry."; return 1; }
}

# state_ids <status>: ids whose recorded status is exactly <status>, file order.
state_ids() {
  local f
  f="$(_state_file)"
  [ -f "$f" ] || return 0
  XX_S_ST="${1:-}" awk -F'\t' '$4 == ENVIRON["XX_S_ST"] { print $1 }' "$f"
}
