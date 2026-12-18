# shellcheck shell=bash
# summary: Show the log of your last install or update
# Sourced by bin/dispatch; defines cmd_main.

_log_usage() {
  cat <<U
Usage: ${XX_PREFIX} log [--path | --failures]
  (no options)   show the log of your last run (arrow keys to scroll, q to quit)
  --path         print just the log file's location
  --failures     show only the apps that failed, with their messages
U
}

# _log_target: print the newest log with content from an earlier run. Every command
# starts its own (empty) log, so the log of this very run is skipped.
_log_target() {
  local f found=""
  for f in "$XX_LOG_DIR"/*.log; do
    [ -e "$f" ] || continue
    [ "$f" != "${XX_LOG_FILE:-}" ] || continue
    if [ -s "$f" ]; then found="$f"; fi
  done
  [ -n "$found" ] || return 1
  printf '%s\n' "$found"
}

# _log_failures <file>: the begin..end sections lib/runner.sh writes for failed apps.
_log_failures() {
  awk '
    / ==== [^ ]+ begin ====$/ { buf = $0; inb = 1; next }
    / ==== [^ ]+ end: / {
      if ($0 ~ /end: failed/) {
        if (inb) print buf
        print $0
        print ""
      }
      buf = ""; inb = 0; next
    }
    inb { buf = buf "\n" $0 }
    END { if (inb) { print buf; print "(this app never finished — the run was stopped)"; print "" } }
  ' "$1"
}

# _log_show: print stdin, through the pager only when stdout is a terminal.
_log_show() {
  if [ -t 1 ] && command -v less >/dev/null 2>&1; then
    less -R
  else
    cat
  fi
}

cmd_main() {
  local mode="" target out
  case "${1:-}" in
    "") ;;
    --path) mode=path ;;
    --failures) mode=failures ;;
    -h|--help) _log_usage; return 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; _log_usage >&2; return 2 ;;
  esac
  if [ $# -gt 1 ]; then
    printf 'Too many options: %s\n' "$*" >&2
    _log_usage >&2
    return 2
  fi
  if ! target="$(_log_target)"; then
    printf 'There is no log from an earlier run yet. Run %s setup first; its log shows up here.\n' "$XX_PREFIX" >&2
    return 1
  fi
  case "$mode" in
    path) printf '%s\n' "$target" ;;
    failures)
      out="$(_log_failures "$target")" || return 1
      if [ -z "$out" ]; then
        printf 'No failed apps in the last log (%s).\n' "$target"
        return 0
      fi
      printf '%s\n' "$out" | _log_show
      ;;
    *) _log_show < "$target" ;;
  esac
}
