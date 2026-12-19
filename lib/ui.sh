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

# ui_spin <title> <cmd…>: run cmd (program or shell function) and show that it is
# working until it exits: elapsed time and the last line it wrote to the log (callers
# send its output to the log), through ui_progress (same look with or without gum).
# Returns cmd's exit code; failure is never hidden: a ✗ line follows. Ctrl+C stops the
# job at once and then runs the caller's INT trap.
ui_spin() {
  local title="$1" off=0
  shift
  if [ -n "${XX_LOG_FILE:-}" ] && [ -f "$XX_LOG_FILE" ]; then
    off="$(wc -c < "$XX_LOG_FILE")" || off=0
  fi
  ui_progress --grace 0 "$title" ui_log_state "${off//[[:space:]]/}" "$@"
}

# ui_log_last <offset>: the last non-empty line written to the log after <offset> bytes,
# as shown on screen: only the text after the last carriage return, the log's own
# "HH:MM:SS [LEVEL] " prefix and control characters removed ("[CMD] x" reads
# "running: x"), spaces squeezed.
ui_log_last() {
  local f="${XX_LOG_FILE:-}" size n
  [ -n "$f" ] && [ -f "$f" ] || return 0
  size="$(wc -c < "$f")" || return 0
  n=$((size - $1))
  [ "$n" -gt 0 ] || return 0
  [ "$n" -le 8192 ] || n=8192
  tail -c "$n" "$f" | awk '
    { sub(/\r+$/, ""); sub(/.*\r/, ""); gsub(/[ \t]+/, " "); gsub(/[[:cntrl:]]/, ""); sub(/^ /, ""); sub(/ $/, "") }
    match($0, /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9] \[[A-Z]+\] /) {
      k = substr($0, 11, index($0, "]") - 11); $0 = substr($0, RLENGTH + 1)
      if (k == "CMD") $0 = "running: " $0
    }
    $0 != "" { last = $0 }
    END { print last }'
}

# ui_log_state <offset>: ui_progress state for ui_spin: no percent, the last log line.
ui_log_state() {
  local l
  l="$(ui_log_last "$1")" || l=""
  printf '\t%s\n' "${l:-working}"
}

# ui_progress_line <cols> <title> <elapsed> <pct> <detail> [<mark>]: print one status
# line that fits in <cols>-1 characters (the last column would wrap on some terminals):
#   "<title> <elapsed>  [#########-----------]  45%  <detail>"
# The bar takes the room the detail leaves (10 to 30 wide), then goes; the detail is
# then shortened with "…".
# An empty <pct> means no total is known: "<title> <elapsed>  <mark> <detail>" instead.
# Plain text; ui_progress colours the bar.
ui_progress_line() {
  local cols="$1" head="$2${3:+ $3}" pct="$4" detail="$5" mark="${6:--}" max room bw fill line pre
  # Count and cut characters, not bytes, whatever the user's locale.
  local LC_ALL=C.UTF-8
  max=$((cols - 1))
  [ "$max" -ge 1 ] || max=1
  if [ -z "$pct" ]; then
    line="$head  $mark $detail"
  else
    case "$pct" in *[!0-9]*) pct=0 ;; esac
    [ "$pct" -le 100 ] || pct=100
    pre="$(printf '%3d%%' "$pct")"
    room=$((max - ${#head} - ${#pre} - 8))   # 8: the spaces and the brackets
    if [ "$room" -ge 10 ]; then
      # The bar takes what the detail leaves (10 to 30 wide).
      bw=$((room - ${#detail} - 2))
      [ -n "$detail" ] || bw=$((room + 2))
      [ "$bw" -ge 10 ] || bw=10
      [ "$bw" -le 30 ] || bw=30
      fill=$((pct * bw / 100))
      line="$(printf '%s  [%s%s]  %s' "$head" "$(_ui_rep '#' "$fill")" "$(_ui_rep '-' "$((bw - fill))")" "$pre")"
    else
      line="$head  $pre"
    fi
    [ -z "$detail" ] || line="$line  $detail"
  fi
  if [ "${#line}" -gt "$max" ]; then
    line="${line:0:max-1}…"
  fi
  printf '%s\n' "$line"
}

# _ui_color_bar <line>: the line with the bar's filled part in the accent colour
# (_ui_pre/_ui_post, set by _ui_sgr).
_ui_color_bar() {
  local head="${1%%  [*}" rest="${1#*  [}" bar fill
  bar="${rest%%]*}"
  fill="${bar%%-*}"
  printf '%s  [%s%s%s%s]%s' "$head" "$_ui_pre" "$fill" "$_ui_post" "${bar#"$fill"}" "${rest#*]}"
}

_ui_rep() { local s=""; [ "$2" -le 0 ] || printf -v s '%*s' "$2" ''; printf '%s' "${s// /$1}"; }

# _ui_elapsed <seconds>: m:ss, or h:mm:ss from an hour on.
_ui_elapsed() {
  local s="$1"
  if [ "$s" -ge 3600 ]; then
    printf '%d:%02d:%02d' $((s / 3600)) $((s % 3600 / 60)) $((s % 60))
  else
    printf '%d:%02d' $((s / 60)) $((s % 60))
  fi
}

# _ui_cols: the terminal's width (XX_PROGRESS_COLS overrides; 80 when unknown).
_ui_cols() {
  local c="${XX_PROGRESS_COLS:-}" size
  if [ -z "$c" ]; then
    size="$(stty size 2>/dev/null < /dev/tty)" || size=""
    c="${size#* }"
  fi
  case "$c" in ''|*[!0-9]*|0) c=80 ;; esac
  printf '%s\n' "$c"
}

# ui_progress [--head <pct> <title> <detail>] [--label <text>] [--grace <secs>|wait]
#             [--stopping <text>] [--quiet] <title> <state-fn> <state-arg> <cmd…>
# Run cmd (program or shell function) as a background job and show how far it has got
# until it exits; return its exit code (a ✗ "<title> (exit N)" line follows a failure,
# unless --quiet: for callers that report their own failures).
# Every tick (XX_PROGRESS_TICK, 0.5 s) `<state-fn> <state-arg>` prints
# "<pct><TAB><detail>" (pct empty = no total known: an activity mark instead of a bar).
# On a terminal (stderr is one and TERM is not "dumb"; XX_PROGRESS_TTY=1/0 overrides
# both) a line "<label> <elapsed> …" is redrawn in place, fitted to the width,
# below the --head line if given (e.g. the overall "Installing apps" bar), and both are
# cleared at the end (also when TERM or HUP ends the shell). Otherwise the title is
# printed once ("… <title>"), then a plain line every XX_PROGRESS_EVERY seconds (30)
# when the state has changed. The caller sends the job's output somewhere (the log):
# only this function draws. Gum is not used (it has no progress bar): the same look
# with either backend. The job has no keyboard: its stdin is /dev/null (bash gives a
# background job that), as in the runner's jobs. The runner's saved terminal fds are
# closed in it. Inside another ui_progress job (an install step that downloads, …)
# nothing is drawn: cmd just runs.
# Ctrl+C: the job (which gets the terminal's SIGINT too) is given --grace seconds
# (XX_PROGRESS_GRACE, default 5) to stop, then stopped with ui_kill_tree; with
# "--grace wait" it is never stopped (apt must finish the package it is on): the
# --stopping text is shown and the job is waited for. Then the caller's INT trap runs
# (or the default) and 130 is returned. A caller that ignores Ctrl+C (trap '' INT)
# keeps ignoring it, in the job too.
_UI_PROG_INT=0
_UI_PROG_TTY=0 _UI_PROG_HEAD=0 _UI_PROG_DRAWN=0
_ui_progress_on_int() { trap '' INT; _UI_PROG_INT=1; }
_UI_PROG_STOPD=""
_ui_progress_rmstop() { # delete the private stop-marker folder
  [ -z "$_UI_PROG_STOPD" ] || rm -rf "$_UI_PROG_STOPD" || log_warn "Could not delete $_UI_PROG_STOPD."
  _UI_PROG_STOPD=""
}
_ui_progress_on_sig() { # <signal> <saved trap>: wipe the live line, then die of the signal as before
  _ui_progress_clear "$_UI_PROG_TTY" "$_UI_PROG_HEAD" "$_UI_PROG_DRAWN"
  _ui_progress_rmstop
  trap - "$1"
  [ -z "$2" ] || eval "$2"
  kill -s "$1" $$
}
# _ui_progress_job <ignore:0|1> <cmd…>: the job's own subshell: Ctrl+C at its default
# (unless the caller ignores it) and marked, so a ui_progress inside draws nothing.
_ui_progress_job() {
  [ "$1" = 1 ] || trap - INT QUIT
  export _UI_PROGRESS_ACTIVE=1 _UI_PROGRESS_STOP="$2"
  shift 2
  "$@"
}

# ui_stop_requested: inside a ui_progress job, 0 once Ctrl+C was pressed: a job that may
# not be cut off (the Linux Mint update) checks it between its steps and stops there.
ui_stop_requested() { [ -n "${_UI_PROGRESS_STOP:-}" ] && [ -e "$_UI_PROGRESS_STOP" ]; }

ui_progress() {
  local hpct="" htitle="" hdetail="" head=0 label="" grace="${XX_PROGRESS_GRACE:-5}" stopping="" quiet=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --head) hpct="$2"; htitle="$3"; hdetail="$4"; head=1; shift 4 ;;
      --label) label="$2"; shift 2 ;;
      --grace) grace="$2"; shift 2 ;;
      --stopping) stopping="$2"; shift 2 ;;
      --quiet) quiet=1; shift ;;
      *) break ;;
    esac
  done
  local title="$1" sfn="$2" sarg="$3" rc=0 pid tty=0 start="$SECONDS" tick="${XX_PROGRESS_TICK:-0.5}"
  local every="${XX_PROGRESS_EVERY:-30}" st pct detail el n=0 cols frame hl ignore=0
  local shown="" last="$SECONDS" marks='-\|/' saved_trap saved_term saved_hup stopf stopd
  shift 3
  if [ -n "${_UI_PROGRESS_ACTIVE:-}" ]; then
    "$@" || rc=$?
    return "$rc"
  fi
  [ -n "$label" ] || label="$title"
  case "$every" in ''|*[!0-9]*) every=30 ;; esac
  case "$grace" in wait) ;; ''|*[!0-9]*) grace=5 ;; esac
  if [ "${XX_PROGRESS_TTY:-}" = 1 ] || { [ "${XX_PROGRESS_TTY:-}" != 0 ] && [ -t 2 ] && [ "${TERM:-}" != dumb ]; }; then
    tty=1
  fi
  [ "$tty" = 1 ] || printf '… %s\n' "$title" >&2
  _ui_sgr 2
  # The Ctrl+C marker for ui_stop_requested in the job: in a private folder (mktemp -d,
  # 0700), never at a name in a shared /tmp another user could guess or plant a link at.
  stopd="$(mktemp -d "${TMPDIR:-/tmp}/${XX_PREFIX:-xx}-progress.XXXXXX")" || stopd=""
  stopf=""
  [ -z "$stopd" ] || stopf="$stopd/stop"
  _UI_PROG_STOPD="$stopd"
  saved_trap="$(trap -p INT)"
  [ "$saved_trap" != "trap -- '' SIGINT" ] || ignore=1
  # The handler is in place before the job starts: a Ctrl+C right at the start is not
  # missed. The job's subshell starts with it reset (bash resets caught signals there).
  _UI_PROG_INT=0
  [ "$ignore" = 1 ] || trap _ui_progress_on_int INT
  # A function or subshell job keeps SIGINT (only simple async commands ignore it), so
  # Ctrl+C on the terminal reaches it just as it would a foreground command; a caller's
  # trap '' INT is inherited instead.
  if [ -n "${_RUNNER_OUT:-}" ] && [ -n "${_RUNNER_ERR:-}" ]; then
    ( _ui_progress_job "$ignore" "$stopf" "$@" ) {_RUNNER_OUT}>&- {_RUNNER_ERR}>&- &
  else
    ( _ui_progress_job "$ignore" "$stopf" "$@" ) &
  fi
  pid=$!
  _UI_PROG_TTY="$tty" _UI_PROG_HEAD="$head" _UI_PROG_DRAWN=0
  if [ "$tty" = 1 ]; then
    saved_term="$(trap -p TERM)"; saved_hup="$(trap -p HUP)"
    # shellcheck disable=SC2064  # the saved traps are fixed now, on purpose
    trap "_ui_progress_on_sig TERM $(printf '%q' "$saved_term")" TERM
    # shellcheck disable=SC2064
    trap "_ui_progress_on_sig HUP $(printf '%q' "$saved_hup")" HUP
  fi
  while [ "$_UI_PROG_INT" = 0 ] && kill -0 "$pid" 2>/dev/null; do
    st="$("$sfn" "$sarg" 2>/dev/null)" || st=""
    pct=""; detail="$st"
    if [[ "$st" == *$'\t'* ]]; then pct="${st%%$'\t'*}"; detail="${st#*$'\t'}"; fi
    el="$(_ui_elapsed $((SECONDS - start)))"
    if [ "$tty" = 1 ]; then
      cols="$(_ui_cols)"
      frame="$(ui_progress_line "$cols" "$label" "$el" "$pct" "$detail" "${marks:n%4:1}")"
      [ -z "$_ui_pre" ] || [ -z "$pct" ] || [[ "$frame" != *"  ["*"]"* ]] || frame="$(_ui_color_bar "$frame")"
      if [ "$head" = 1 ]; then
        hl="$(ui_progress_line "$cols" "$htitle" "" "$hpct" "$hdetail")"
        [ -z "$_ui_pre" ] || [ -z "$hpct" ] || [[ "$hl" != *"  ["*"]"* ]] || hl="$(_ui_color_bar "$hl")"
        [ "$_UI_PROG_DRAWN" = 0 ] || printf '\033[1A' >&2
        printf '\r%s\033[K\n%s\033[K' "$hl" "$frame" >&2
      else
        printf '\r%s\033[K' "$frame" >&2
      fi
      _UI_PROG_DRAWN=1
    elif [ -n "$st" ] && [ "$st" != "$shown" ] && [ $((SECONDS - last)) -ge "$every" ]; then
      if [ -n "$pct" ]; then
        printf '  %s  %3d%%  %s\n' "$el" "$pct" "$detail" >&2
      else
        printf '  %s  %s\n' "$el" "$detail" >&2
      fi
      shown="$st"; last="$SECONDS"
    fi
    n=$((n + 1))
    sleep "$tick"
  done
  _ui_progress_clear "$tty" "$head" "$_UI_PROG_DRAWN"
  _UI_PROG_DRAWN=0
  if [ "$tty" = 1 ]; then
    trap - TERM HUP
    [ -z "$saved_term" ] || eval "$saved_term"
    [ -z "$saved_hup" ] || eval "$saved_hup"
  fi
  if [ "$_UI_PROG_INT" = 1 ]; then
    [ -z "$stopf" ] || : > "$stopf" || log_warn "Could not write $stopf; the job may go on to its next step."
    if [ "$grace" = wait ]; then
      [ -z "$stopping" ] || printf '%s\n' "$stopping" >&2
      while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
    else
      n=0
      while kill -0 "$pid" 2>/dev/null && [ "$n" -lt $((grace * 10)) ]; do sleep 0.1; n=$((n + 1)); done
      ! kill -0 "$pid" 2>/dev/null || ui_kill_tree "$pid"
    fi
    wait "$pid" || rc=$?  # reap the job; after Ctrl+C its status is irrelevant here
    _ui_progress_rmstop
    trap - INT
    # Re-raise in this very process: in a subshell ($(dl_fetch …)) that ends the subshell
    # as Ctrl+C would have; the caller's trap belongs to the main shell, which got its
    # own SIGINT.
    if [ "$BASHPID" = "$$" ] && [ -n "$saved_trap" ]; then eval "$saved_trap"; fi
    kill -INT "$BASHPID"
    [ "$quiet" = 1 ] || ui_fail "$title (interrupted)"
    return 130
  fi
  if [ "$ignore" = 0 ]; then
    trap - INT
    [ -z "$saved_trap" ] || eval "$saved_trap"
  fi
  wait "$pid" || rc=$?
  _ui_progress_rmstop
  [ "$rc" -eq 0 ] || [ "$quiet" = 1 ] || ui_fail "$title (exit $rc)"
  return "$rc"
}

# _ui_progress_clear <tty> <head> <drawn>: wipe the live line(s), cursor at the start.
_ui_progress_clear() {
  [ "$1" = 1 ] && [ "$3" = 1 ] || return 0
  if [ "$2" = 1 ]; then
    printf '\r\033[K\033[1A\r\033[K' >&2
  else
    printf '\r\033[K' >&2
  fi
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
