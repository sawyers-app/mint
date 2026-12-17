# shellcheck shell=bash
# Install runner: every app installs in its own subshell, a failure is classified
# and recorded, and the run carries on. Sourced, never executed. Needs core, ui,
# catalog, methods and state (all sourced first) plus xx_paths_init + log_init.
#
#   run_install <ids…>   resolve deps, install each app, print the summary.
#                        rc 0 = nothing failed, 3 = at least one failure,
#                        2 = bad id/dependency, 70 = log_init has not run.
#                        Ctrl+C: the app in flight is recorded failed:unknown,
#                        the summary is printed and the shell exits 130.
#   run_summary          print the table for the last run_install.
#
# Per-run results (reset by run_install): RUN_ORDER (ids in run order) and
# RUN_STATUS[id] = installed | failed | skipped | current, with RUN_CLASS[id]
# (failure class) and RUN_DETAIL[id] (a reason that overrides RUNNER_REASON).

declare -gA RUNNER_REASON=(
  [network]="Couldn't reach the download server — check your internet connection and try again."
  [download]="The download didn't come through properly — wait a minute and try again; if it keeps happening the download site may be down."
  [checksum]="The downloaded file didn't match its safety checksum, so it was not installed — try again, and report it if it keeps happening."
  [apt_lock]="Another program is using the package system — close Software Manager or Update Manager, wait a minute, then try again."
  [dpkg_interrupted]="A previous package install was interrupted — run 'sudo dpkg --configure -a' in a terminal, then try again."
  [dependency]="A package this app needs couldn't be installed — run 'sudo apt-get install -f', then try again."
  [build]="Building this app from source failed — details are in the log; try again, and report it if it keeps failing."
  [disk_full]="There isn't enough free disk space — free up some space (empty the Trash, remove big files), then try again."
  [unsupported]="This app isn't available for your Linux Mint version — skip it for now, or check for a newer release of this installer."
  [user_skipped]="You chose to skip this app — you can run it later whenever you're ready."
  [unknown]="Something unexpected went wrong — the log has the details; try again, and report it if it keeps happening."
)

_RUNNER_DIR=""     # per-run temp dir: fail file + job pid file
_RUNNER_CUR=""     # id of the app in flight ("" between apps)
_RUNNER_ACTIVE=""  # "yes" while run_install is running

# _runner_ver <id>: the version to record: catalog ver, or "float" for methods whose
# version floats (apt, apt-repo, flatpak, sha256=float) and anything unversioned.
_runner_ver() {
  local m v s
  m="$(cat_get "$1" method)" || return 1
  v="$(cat_get "$1" ver)" || return 1
  s="$(cat_get "$1" sha256)" || return 1
  case "$m" in
    apt|apt-repo|flatpak) printf 'float\n'; return 0 ;;
  esac
  if [ "$s" = float ] || [ -z "$v" ]; then
    printf 'float\n'
  else
    printf '%s\n' "$v"
  fi
}

# _runner_name <id>: display name, falling back to the id.
_runner_name() {
  local n
  n="$(cat_get "$1" name)" || n=""
  printf '%s\n' "${n:-$1}"
}

# _runner_record <id> <installed|failed|skipped|current> [class] [detail]
# Updates the in-memory results and (except for current) state.tsv.
_runner_record() {
  local id="$1" kind="$2" class="${3:-}" detail="${4:-}" ver method status
  RUN_STATUS[$id]="$kind"
  RUN_CLASS[$id]="$class"
  RUN_DETAIL[$id]="$detail"
  case "$kind" in
    current) return 0 ;;
    installed) status=ok ;;
    skipped) status=skipped ;;
    failed) status="failed:$class" ;;
  esac
  ver="$(_runner_ver "$id")" || ver=float
  method="$(cat_get "$id" method)" || method=""
  [ -n "$method" ] || method=unknown
  state_set "$id" "$ver" "$method" "$status" \
    || log_warn "Could not save the result for $id. Check free disk space; the next run may redo it."
}

# _runner_job <id>: the app's work, in its own subshell with all output going to the
# log. Runs in the background and is waited on so a trapped Ctrl+C is handled at
# once. Talks back only through its return code and XX_FAIL_FILE.
_runner_job() {
  local id="$1"
  (
    local rc=0
    printf '%s\n' "$BASHPID" > "$_RUNNER_DIR/job.pid"
    method_install "$id" || rc=$?
    if [ "$rc" -eq 0 ] && cat_has_fn "$id" configure; then
      "$id::configure" || rc=$?
    fi
    if [ "$rc" -eq 0 ]; then
      if ! method_check "$id"; then
        rc=1
        [ -s "$XX_FAIL_FILE" ] || printf 'unknown\n' > "$XX_FAIL_FILE"
        log_error "$id finished installing but is not detected afterwards."
      fi
    fi
    exit "$rc"
  ) >> "$XX_LOG_FILE" 2>&1 &
  wait $!
}

# _runner_read_class: the class method_fail left in XX_FAIL_FILE, else unknown.
_runner_read_class() {
  local c=""
  if [ -s "$XX_FAIL_FILE" ]; then
    c="$(head -n 1 "$XX_FAIL_FILE")"
  fi
  if [ -z "$c" ] || [ -z "${RUNNER_REASON[$c]:-}" ]; then
    c=unknown
  fi
  printf '%s\n' "$c"
}

# _runner_bad_dep <id>: print the name+word of the first failed/skipped dependency.
_runner_bad_dep() {
  local dep d
  d="$(cat_get "$1" deps)" || return 1
  for dep in $d; do
    case "${RUN_STATUS[$dep]:-}" in
      failed) printf '%s, which failed\n' "$(_runner_name "$dep")"; return 0 ;;
      skipped) printf '%s, which was skipped\n' "$(_runner_name "$dep")"; return 0 ;;
    esac
  done
  return 1
}

# _runner_one <id> <n> <N>: handle one app.
_runner_one() {
  local id="$1" n="$2" total="$3" name ver bad rc=0 class
  name="$(_runner_name "$id")"
  RUN_ORDER+=("$id")

  if bad="$(_runner_bad_dep "$id")"; then
    _runner_record "$id" failed dependency "needs $bad"
    return 0
  fi

  ver="$(_runner_ver "$id")" || ver=float
  if state_is_current "$id" "$ver" && method_check "$id" >> "$XX_LOG_FILE" 2>&1; then
    _runner_record "$id" current
    return 0
  fi

  _RUNNER_CUR="$id"
  : > "$XX_FAIL_FILE"
  rm -f "$_RUNNER_DIR/job.pid"
  ui_spin "[$n/$total] Installing $name…" _runner_job "$id" || rc=$?
  _RUNNER_CUR=""
  if [ "$rc" -eq 0 ]; then
    _runner_record "$id" installed
    return 0
  fi
  class="$(_runner_read_class)"
  if [ "$class" = user_skipped ]; then
    _runner_record "$id" skipped user_skipped
  else
    _runner_record "$id" failed "$class"
  fi
}

# _runner_kill_job: stop the in-flight app job and its children.
_runner_kill_job() {
  local pid=""
  [ -r "$_RUNNER_DIR/job.pid" ] && pid="$(head -n 1 "$_RUNNER_DIR/job.pid")"
  [ -n "$pid" ] || return 0
  if command -v pkill >/dev/null 2>&1; then
    pkill -TERM -P "$pid" || log_info "No child processes of the install job to stop."
  fi
  kill -TERM "$pid" 2>/dev/null || log_info "The install job had already finished."
}

_runner_cleanup() {
  [ -z "$_RUNNER_DIR" ] || rm -rf "$_RUNNER_DIR"
  _RUNNER_DIR=""
}

_runner_on_int() {
  trap - INT
  printf '\n' >&2
  _runner_kill_job
  if [ -n "$_RUNNER_CUR" ]; then
    _runner_record "$_RUNNER_CUR" failed unknown "interrupted (Ctrl+C) — run it again to finish"
    _RUNNER_CUR=""
  fi
  run_summary
  _runner_cleanup
  exit 130
}

run_install() {
  local resolved id n=0 total rc=0 saved_trap had_ff=0 saved_ff=""
  local -a ids=()
  if [ -z "${XX_LOG_FILE:-}" ]; then
    printf 'Internal error: run_install called before log_init. Call log_init first.\n' >&2
    return 70
  fi
  resolved="$(cat_resolve "$@")" || return 2
  while IFS= read -r id; do
    [ -z "$id" ] || ids+=("$id")
  done <<< "$resolved"
  total="${#ids[@]}"

  declare -gA RUN_STATUS=() RUN_CLASS=() RUN_DETAIL=()
  declare -ga RUN_ORDER=()

  _RUNNER_DIR="$(mktemp -d "${TMPDIR:-/tmp}/${XX_PREFIX}-run.XXXXXX")" \
    || { log_error "Could not create a temporary folder. Check free disk space and retry."; return 1; }
  if [ -n "${XX_FAIL_FILE+x}" ]; then
    had_ff=1
    saved_ff="$XX_FAIL_FILE"
  fi
  XX_FAIL_FILE="$_RUNNER_DIR/fail-class"
  export XX_FAIL_FILE
  saved_trap="$(trap -p INT)"
  trap _runner_on_int INT

  for id in "${ids[@]}"; do
    n=$((n + 1))
    _runner_one "$id" "$n" "$total"
  done

  trap - INT
  if [ -n "$saved_trap" ]; then
    eval "$saved_trap"
  fi
  if [ "$had_ff" -eq 1 ]; then
    XX_FAIL_FILE="$saved_ff"
  else
    unset XX_FAIL_FILE
  fi
  _runner_cleanup

  run_summary
  for id in "${RUN_ORDER[@]}"; do
    [ "${RUN_STATUS[$id]}" != failed ] || rc=3
  done
  return "$rc"
}

# run_summary: counts line, failures first, then installed, skipped, current.
run_summary() {
  local id kind line
  local -a failed=()
  local -A count=([installed]=0 [failed]=0 [skipped]=0 [current]=0)
  for id in "${RUN_ORDER[@]:-}"; do
    [ -n "$id" ] || continue
    count[${RUN_STATUS[$id]}]=$((count[${RUN_STATUS[$id]}] + 1))
  done
  line="${count[installed]} installed · ${count[failed]} failed · ${count[current]} already current"
  if [ "${count[skipped]}" -gt 0 ]; then
    line="$line · ${count[skipped]} skipped"
  fi
  printf '\n%s\n\n' "$line"

  for id in "${RUN_ORDER[@]:-}"; do
    [ "${RUN_STATUS[$id]:-}" = failed ] || continue
    failed+=("$id")
    ui_fail "$(_runner_name "$id") — ${RUN_DETAIL[$id]:-${RUNNER_REASON[${RUN_CLASS[$id]}]}}"
    printf '    Retry: %s-setup --only %s\n' "$XX_PREFIX" "$id" >&2
  done
  for kind in installed skipped current; do
    for id in "${RUN_ORDER[@]:-}"; do
      [ "${RUN_STATUS[$id]:-}" = "$kind" ] || continue
      case "$kind" in
        installed) ui_ok "$(_runner_name "$id") — installed" ;;
        skipped)
          ui_skip "$(_runner_name "$id") — skipped — you can run it later"
          printf '    Retry: %s-setup --only %s\n' "$XX_PREFIX" "$id"
          ;;
        current) ui_skip "$(_runner_name "$id") — already current" ;;
      esac
    done
  done
  if [ "${#failed[@]}" -ge 2 ]; then
    printf '\nRetry all failed: %s-setup --only %s\n' "$XX_PREFIX" "$(IFS=,; printf '%s' "${failed[*]}")"
  fi
  printf '\nFull log: %s\n' "${XX_LOG_FILE:-}"
}
