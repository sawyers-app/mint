# shellcheck shell=bash
# UI: gum wrappers with a plain read/select fallback. Sourced, never executed.
# Functions that return an answer print it on stdout so callers can use $(...).
# Everything interactive (menus, prompts, spinners) draws on stderr.
# Backend: gum when installed, XX_UI is not "plain", and stdin is a terminal.
# XX_UI=gum forces gum (tests); XX_UI=plain forces the fallback.

_xx_ui_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/brand.sh
[ -n "${XX_NAME:-}" ] || source "$_xx_ui_dir/brand.sh"

# One accent color (amber) for the whole UI. An invalid value falls back.
XX_ACCENT="${XX_ACCENT:-#FF8C00}"
case "$XX_ACCENT" in
  \#[0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f][0-9A-Fa-f]) ;;
  *) XX_ACCENT="#FF8C00" ;;
esac

_ui_use_gum() {
  [ "${XX_UI:-}" != plain ] || return 1
  command -v gum >/dev/null 2>&1 || return 1
  [ "${XX_UI:-}" = gum ] || [ -t 0 ]
}

# _ui_sgr <fd>: set _ui_pre/_ui_post to the accent ANSI codes when <fd> is a
# terminal (or XX_FORCE_COLOR=1) and NO_COLOR is unset; else both empty.
# Sets globals (no subshell) so the test sees the real fd.
_ui_sgr() {
  _ui_pre=""; _ui_post=""
  [ -z "${NO_COLOR:-}" ] || return 0
  if [ "${XX_FORCE_COLOR:-}" = 1 ] || [ -t "$1" ]; then
    local hex="${XX_ACCENT#\#}"
    # shellcheck disable=SC2059
    printf -v _ui_pre '\033[38;2;%d;%d;%dm' \
      "$((16#${hex:0:2}))" "$((16#${hex:2:2}))" "$((16#${hex:4:2}))"
    _ui_post=$'\033[0m'
  fi
}

# _ui_gum_run <out-var> <gum args…>: run gum capturing stdout.
# 0 = success; 1 = cancel (Esc 130, abort 1); any other code is a real error:
# a note goes to stderr and the code is returned.
_ui_gum_run() {
  local __var="$1" __out __rc=0
  shift
  __out="$(gum "$@")" || __rc=$?
  case "$__rc" in
    0) printf -v "$__var" '%s' "$__out"; return 0 ;;
    1|130) return 1 ;;
    *) _ui_gum_error "$1" "$__rc"; return "$__rc" ;;
  esac
}

_ui_gum_error() {
  printf 'Error: gum %s failed (exit %s). Re-run with XX_UI=plain to use simple prompts.\n' "$1" "$2" >&2
}

ui_header() {
  local title="$1" sub="$XX_NAME $XX_VERSION"
  if _ui_use_gum; then
    gum style --border rounded --border-foreground "$XX_ACCENT" \
      --foreground "$XX_ACCENT" --padding "0 2" --bold "$title" "$sub"
    return 0
  fi
  _ui_sgr 1
  local w=${#title}
  [ ${#sub} -gt "$w" ] && w=${#sub}
  local bar
  bar="$(printf '%*s' "$((w + 2))" '' | tr ' ' '-')"
  printf '%s+%s+%s\n' "$_ui_pre" "$bar" "$_ui_post"
  printf '%s| %-*s |%s\n' "$_ui_pre" "$w" "$title" "$_ui_post"
  printf '%s| %-*s |%s\n' "$_ui_pre" "$w" "$sub" "$_ui_post"
  printf '%s+%s+%s\n' "$_ui_pre" "$bar" "$_ui_post"
}

# ui_choose <prompt> <opt…>: print the choice; return 1 on cancel.
ui_choose() {
  local prompt="$1"; shift
  if _ui_use_gum; then
    local out
    _ui_gum_run out choose --header "$prompt" "$@" || return $?
    printf '%s\n' "$out"
    return 0
  fi
  local i ans
  while :; do
    {
      printf '%s\n' "$prompt"
      i=1
      local o
      for o in "$@"; do printf '  %d) %s\n' "$i" "$o"; i=$((i + 1)); done
      printf 'Number (q to cancel): '
    } >&2
    IFS= read -r ans || { printf '\n' >&2; return 1; }
    case "$ans" in
      q|Q) return 1 ;;
      ''|*[!0-9]*) printf 'Please enter a number from 1 to %d, or q.\n' "$#" >&2 ;;
      *)
        if [ "$ans" -ge 1 ] && [ "$ans" -le "$#" ]; then
          printf '%s\n' "${!ans}"
          return 0
        fi
        printf 'Please enter a number from 1 to %d, or q.\n' "$#" >&2 ;;
    esac
  done
}

# ui_multi <prompt> <preselected-csv> <opt…>: print chosen options, one per line.
ui_multi() {
  local prompt="$1" pre="$2"; shift 2
  if _ui_use_gum; then
    local out args=(--no-limit --header "$prompt")
    [ -z "$pre" ] || args+=(--selected "$pre")
    _ui_gum_run out choose "${args[@]}" "$@" || return $?
    [ -z "$out" ] || printf '%s\n' "$out"
    return 0
  fi
  local o i ans n tok bad
  local -a sel=()
  while :; do
    {
      printf '%s\n' "$prompt"
      i=1
      for o in "$@"; do
        case ",$pre," in *",$o,"*) printf '  %d) [x] %s\n' "$i" "$o" ;; *) printf '  %d) [ ] %s\n' "$i" "$o" ;; esac
        i=$((i + 1))
      done
      printf 'Numbers separated by spaces, Enter to keep [x] marks, q to cancel: '
    } >&2
    IFS= read -r ans || { printf '\n' >&2; return 1; }
    case "$ans" in q|Q) return 1 ;; esac
    sel=()
    bad=0
    if [ -z "$ans" ]; then
      for o in "$@"; do
        case ",$pre," in *",$o,"*) sel+=("$o") ;; esac
      done
    else
      for tok in ${ans//,/ }; do
        case "$tok" in ''|*[!0-9]*) bad=1; break ;; esac
        n=$tok
        if [ "$n" -lt 1 ] || [ "$n" -gt "$#" ]; then bad=1; break; fi
        sel+=("${!n}")
      done
    fi
    if [ "$bad" = 1 ]; then
      printf 'Please enter numbers from 1 to %d, or q.\n' "$#" >&2
      continue
    fi
    [ "${#sel[@]}" -eq 0 ] || printf '%s\n' "${sel[@]}"
    return 0
  done
}

# ui_input <prompt> [default] [--password]: print the typed text.
ui_input() {
  local prompt="$1" default="" pw=0
  shift
  if [ $# -gt 0 ] && [ "$1" != --password ]; then default="$1"; shift; fi
  [ "${1:-}" != --password ] || pw=1
  if _ui_use_gum; then
    local out args=(--prompt "$prompt: " --value "$default")
    [ "$pw" = 0 ] || args+=(--password)
    _ui_gum_run out input "${args[@]}" || return $?
    printf '%s\n' "$out"
    return 0
  fi
  local ans
  if [ -n "$default" ] && [ "$pw" = 0 ]; then
    printf '%s [%s]: ' "$prompt" "$default" >&2
  else
    printf '%s: ' "$prompt" >&2
  fi
  if [ "$pw" = 1 ]; then
    IFS= read -r -s ans || { printf '\n' >&2; return 1; }
    printf '\n' >&2
  else
    IFS= read -r ans || { printf '\n' >&2; return 1; }
  fi
  printf '%s\n' "${ans:-$default}"
}

# ui_confirm <prompt> [--default-yes] [--yes-ok] [--cancel-2]: return 0 for yes, 1 for
# no/cancel. Enter means no (gum and plain alike), or yes with --default-yes; end of input
# (or Esc) is always no. --yes-ok: yes without asking under XX_YES=1 (--yes).
# --cancel-2: end of input, Esc or a gum failure return 2 instead (no gum error printed),
# for callers that ask again next time when there was no real answer.
ui_confirm() {
  local prompt="$1" dyes=0 cancel=1 rc=0 a
  shift
  for a in "$@"; do
    case "$a" in
      --default-yes) dyes=1 ;;
      --yes-ok) [ "${XX_YES:-}" != 1 ] || return 0 ;;
      --cancel-2) cancel=2 ;;
    esac
  done
  if _ui_use_gum; then
    if [ "$dyes" = 1 ]; then
      gum confirm --default=true "$prompt" || rc=$?
    else
      gum confirm --default=false "$prompt" || rc=$?
    fi
    case "$rc" in
      0|1) return "$rc" ;;
      130) return "$cancel" ;;
      *) [ "$cancel" = 1 ] || return 2; _ui_gum_error confirm "$rc"; return "$rc" ;;
    esac
  fi
  local ans
  if [ "$dyes" = 1 ]; then
    printf '%s [Y/n]: ' "$prompt" >&2
  else
    printf '%s [y/N]: ' "$prompt" >&2
  fi
  IFS= read -r ans || { printf '\n' >&2; return "$cancel"; }
  [ -n "$ans" ] || [ "$dyes" = 0 ] || return 0
  case "$ans" in y|Y|yes|YES|Yes) return 0 ;; *) return 1 ;; esac
}

# ui_kill_tree <pid>: stop a process and every descendant. The tree is frozen first
# (SIGSTOP, parent before children) so nothing can fork after it has been listed,
# then each process gets TERM and CONT. Dead processes are ignored; a live one we
# cannot signal (permissions) is reported on stderr.
_UI_KT_LIST=()
_ui_kt_stop() {
  local pid="$1" kid kids=""
  _UI_KT_LIST+=("$pid")
  kill -STOP "$pid" 2>/dev/null || return 0  # already gone, or reported below
  if command -v pgrep >/dev/null 2>&1; then
    kids="$(pgrep -P "$pid")" || kids=""
  fi
  for kid in $kids; do
    _ui_kt_stop "$kid"
  done
}
ui_kill_tree() {
  local p rc=0
  _UI_KT_LIST=()
  _ui_kt_stop "$1"
  for p in "${_UI_KT_LIST[@]}"; do
    if ! kill -TERM "$p" 2>/dev/null && kill -0 "$p" 2>/dev/null; then
      printf 'Warning: could not stop process %s (not permitted to signal it).\n' "$p" >&2
    fi
    kill -CONT "$p" 2>/dev/null || rc=$?  # a dead process needs no CONT
  done
}

# ui_spin <title> <cmd…>: run cmd (program or shell function) with a spinner;
# return cmd's exit code. Failure is never hidden: output goes where it normally
# goes and a ✗ line follows. Under gum the command runs as a background job and
# gum shows a spinner until it exits; `wait` supplies the true exit code.
ui_spin() {
  local title="$1" rc=0 pid grc=0
  shift
  if _ui_use_gum; then
    if [ -n "${_RUNNER_OUT:-}" ] && [ -n "${_RUNNER_ERR:-}" ]; then
      # The runner's saved terminal fds must not leak into the app's processes.
      "$@" {_RUNNER_OUT}>&- {_RUNNER_ERR}>&- &
    else
      "$@" &
    fi
    pid=$!
    # shellcheck disable=SC2016  # $1 is expanded by the inner bash, on purpose
    gum spin --spinner dot --title "$title" -- \
      bash -c 'while kill -0 "$1" 2>/dev/null; do sleep 0.2; done' _ "$pid" || grc=$?
    if [ "$grc" -eq 130 ]; then
      # gum reads Ctrl+C as a key (raw tty), so no SIGINT reached us: stop the job
      # and raise the interrupt ourselves so the caller's INT trap (or the default) runs.
      ui_kill_tree "$pid"
      kill -INT $$
      wait "$pid" || rc=$?  # reap the killed job; its status is irrelevant here
      ui_fail "$title (interrupted)"
      return 130
    fi
    if [ "$grc" -ne 0 ]; then
      printf 'Note: spinner stopped (gum exit %s); still waiting for "%s".\n' "$grc" "$title" >&2
    fi
    wait "$pid" || rc=$?
  else
    printf '… %s\n' "$title" >&2
    "$@" || rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    ui_fail "$title (exit $rc)"
  fi
  return "$rc"
}

# ui_table <tsv-file>: show a tab-separated file as a table.
ui_table() {
  local f="$1"
  if _ui_use_gum; then
    gum table --print --separator $'\t' --file "$f"
  elif command -v column >/dev/null 2>&1; then
    column -t -s $'\t' < "$f"
  else
    cat "$f"
  fi
}

# _ui_status <fd> <glyph> <msg…>: print "<glyph> msg" to <fd>, glyph in accent.
_ui_status() {
  local fd="$1" g="$2"
  shift 2
  _ui_sgr "$fd"
  printf '%s%s%s %s\n' "$_ui_pre" "$g" "$_ui_post" "$*" >&"$fd"
}

ui_ok()   { _ui_status 1 '✓' "$@"; }
ui_skip() { _ui_status 1 '↷' "$@"; }
# ui_note <msg…>: "• msg" on stdout. Inside an install job the runner sets
# XX_NOTES_FILE, because a job's output only reaches the log: the note is then also
# saved there and the summary shows it under "Things to do next".
ui_note() {
  _ui_status 1 '•' "$@"
  [ -n "${XX_NOTES_FILE:-}" ] || return 0
  printf '%s\n' "$*" >> "$XX_NOTES_FILE" \
    || printf 'Warning: could not save this note for the summary: %s\n' "$*" >&2
}
# ui_notes_captured: 0 when ui_note text is kept for the summary (see ui_note).
ui_notes_captured() { [ -n "${XX_NOTES_FILE:-}" ]; }
ui_fail() { _ui_status 2 '✗' "$@"; }
