# shellcheck shell=bash
# Core: paths, logging, OS detection. Sourced, never executed.
# Entry points set `set -Eeuo pipefail`; every function here is safe under it.

_xx_core_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/brand.sh
[ -n "${XX_NAME:-}" ] || source "$_xx_core_dir/brand.sh"

# has_line <line> <text>: 0 when <line> is one whole line of <text> (like grep -qxF).
# has_line_prefix <prefix> <text>: 0 when a line of <text> starts with <prefix>.
# Both match in the shell: no pipe (a reader that stops early gets its writer killed by
# SIGPIPE under pipefail) and no here-string, whose temp file (over the pipe size) can
# fail to be written, which would read as "no match".
has_line() { [[ $'\n'"$2"$'\n' == *$'\n'"$1"$'\n'* ]]; }
has_line_prefix() { [[ $'\n'"$2" == *$'\n'"$1"* ]]; }

# Export and create the config/state/cache/log/repo paths (XDG-aware).
# A preset XX_REPO_DIR (dispatcher, tests) is kept.
xx_paths_init() {
  XX_CONFIG_DIR="${XDG_CONFIG_HOME:-$HOME/.config}/$XX_NAME"
  XX_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/$XX_NAME"
  XX_CACHE_DIR="${XDG_CACHE_HOME:-$HOME/.cache}/$XX_NAME"
  XX_LOG_DIR="$XX_STATE_DIR/logs"
  # XX_DATA_DIR holds everything we keep per user: the installer checkout (src/),
  # app folders (apps/) and Python venvs (venvs/) sit side by side, never inside src/.
  XX_DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/$XX_NAME"
  XX_REPO_DIR="${XX_REPO_DIR:-$XX_DATA_DIR/src}"
  export XX_CONFIG_DIR XX_STATE_DIR XX_CACHE_DIR XX_LOG_DIR XX_REPO_DIR XX_DATA_DIR
  mkdir -p "$XX_CONFIG_DIR" "$XX_STATE_DIR" "$XX_CACHE_DIR" "$XX_LOG_DIR"
}

# Start a new timestamped log. latest.log is NOT repointed here: read-only commands
# (doctor, log, update --check) must not hide the log of the last real run.
# Empty logs older than a day (read-only commands that logged nothing) are pruned.
log_init() {
  local pruned=0
  find "$XX_LOG_DIR" -maxdepth 1 -type f -name '*.log' -empty -mmin +1440 -delete 2>/dev/null || pruned=$?
  XX_LOG_FILE="$XX_LOG_DIR/$(date +%Y%m%d-%H%M%S).log"
  export XX_LOG_FILE
  : >> "$XX_LOG_FILE"
  [ "$pruned" -eq 0 ] || _log_write WARN "Could not prune old empty logs in $XX_LOG_DIR (find exit $pruned)."
}

# log_mark_latest: point latest.log at this run's log (atomic). Commands that change
# the system call it once they start doing so.
log_mark_latest() {
  [ -n "${XX_LOG_FILE:-}" ] || return 0
  local tmp="$XX_LOG_DIR/.latest.$$"
  if ! { ln -sfn "$XX_LOG_FILE" "$tmp" && mv -fT "$tmp" "$XX_LOG_DIR/latest.log"; }; then
    rm -f "$tmp"
    log_warn "Could not update $XX_LOG_DIR/latest.log; the log is $XX_LOG_FILE."
  fi
}

# _log_write <LEVEL> <msg>: append to the log file when one is open.
_log_write() {
  [ -n "${XX_LOG_FILE:-}" ] || return 0
  printf '%s [%s] %s\n' "$(date +%H:%M:%S)" "$1" "$2" >> "$XX_LOG_FILE"
}

log_info()  { _log_write INFO "$*"; }
log_warn()  { _log_write WARN "$*"; printf 'Warning: %s\n' "$*" >&2; }
log_error() { _log_write ERROR "$*"; printf 'Error: %s\n' "$*" >&2; }

# Run a command with stdout+stderr appended to the log; return its exit code.
run_logged() {
  local rc=0
  if [ -z "${XX_LOG_FILE:-}" ]; then
    printf 'Internal error: run_logged called before log_init. Call log_init first.\n' >&2
    return 70
  fi
  _log_write CMD "$*"
  "$@" >> "$XX_LOG_FILE" 2>&1 || rc=$?
  return "$rc"
}

# die <msg> [code]: log, print to stderr, exit.
die() {
  log_error "$1"
  exit "${2:-1}"
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 \
    || die "Required command '$1' was not found. Install it (sudo apt install $1) and run again."
}

# Print VERSION_CODENAME from os-release (path override: XX_OS_RELEASE).
os_codename() {
  local f="${XX_OS_RELEASE:-/etc/os-release}"
  [ -r "$f" ] || return 1
  sed -n 's/^VERSION_CODENAME=//p' "$f" | sed -n 1p | tr -d '"'
}

os_is_supported() {
  local c
  c="$(os_codename)" || return 1
  case "$c" in
    wilma|xia|zara|zena) return 0 ;;
    noble) [ "${XX_ALLOW_UBUNTU:-}" = "1" ] ;;
    *) return 1 ;;
  esac
}

arch_is_amd64() {
  case "$(uname -m)" in
    x86_64|amd64) return 0 ;;
    *) return 1 ;;
  esac
}
