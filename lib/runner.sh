# shellcheck shell=bash
# Install runner: every app installs in its own subshell, a failure is classified
# and recorded, and the run carries on. Sourced, never executed. Needs core, ui,
# catalog, methods and state (all sourced first) plus xx_paths_init + log_init.
#
#   run_install <ids…>   resolve deps, install each app, print the summary.
#                        rc 0 = nothing failed, 3 = at least one failure,
#                        2 = bad id/dependency, 1 = could not make the temp folder,
#                        70 = log_init has not run.
#                        Ctrl+C: the app in flight is recorded failed:unknown,
#                        the summary is printed and the shell exits 130.
#   run_summary          print the table for the last run_install.
#
# Per-run results (reset by run_install): RUN_ORDER (ids in run order) and
# RUN_STATUS[id] = installed | failed | skipped | current | manual, with RUN_CLASS[id]
# (failure class) and RUN_DETAIL[id] (a reason that overrides RUNNER_REASON; for
# manual apps, the catalog hint).
#
# Manual apps (method=manual) are never run as jobs (a job has no keyboard): when
# their check fails they are listed under "Things to do next" with their hint.
# Notes that jobs print with ui_note are collected (XX_NOTES_FILE) and shown there
# too. sudo: run_install asks for the password once, keeps it fresh in the
# background (every XX_SUDO_REFRESH_SECS, default 50) and gives jobs a sudo that
# never prompts, so a timed-out password fails with a "run sudo -v" fix.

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
_RUNNER_IDS=()     # resolved ids of the current run, in order
_RUNNER_INTERRUPTED=""  # "yes" once Ctrl+C was handled (summary lists unreached apps)
_RUNNER_OUT=""     # saved terminal stdout/stderr fds, used by the INT handler
_RUNNER_ERR=""
_RUNNER_NOTES=()   # notes the jobs left for "Things to do next"
_RUNNER_SUDO_PID=""  # background sudo refresher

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

# run_app_ver <id>: public form of _runner_ver — the version a run would record
# (catalog ver, or "float"). rc 1 when the catalog entry can't be read.
run_app_ver() { _runner_ver "$@"; }

# _runner_name <id>: display name, falling back to the id.
_runner_name() {
  local n
  n="$(cat_get "$1" name)" || n=""
  printf '%s\n' "${n:-$1}"
}

# _runner_record <id> <installed|failed|skipped|current|manual> [class] [detail]
# Updates the in-memory results and (except for current and manual) state.tsv.
_runner_record() {
  local id="$1" kind="$2" class="${3:-}" detail="${4:-}" ver method status
  [ "$_RUNNER_CUR" != "$id" ] || _RUNNER_CUR=""
  # Section marker read by `log --failures` (cmd/log.sh); keep the two in step.
  log_info "==== $id end: $kind${class:+ ($class)} ===="
  RUN_ORDER+=("$id")
  RUN_STATUS[$id]="$kind"
  RUN_CLASS[$id]="$class"
  RUN_DETAIL[$id]="$detail"
  case "$kind" in
    current|manual) return 0 ;;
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
  local id="$1" jrc=0
  (
    local rc=0
    printf '%s\n' "$BASHPID" > "$_RUNNER_DIR/job.pid"
    # Notes reach the summary; the job's own output only reaches the log.
    export XX_NOTES_FILE="$_RUNNER_DIR/notes"
    if [ -n "$_RUNNER_SUDO_PID" ]; then
      # No keyboard here: sudo must never prompt. It fails with a fix instead.
      export _RUNNER_SUDO_MARK="$_RUNNER_DIR/sudo-expired"
      # shellcheck disable=SC2317  # called by name, here and in child bash processes
      sudo() {
        if ! command sudo -n true 2>/dev/null; then
          printf "Your administrator password (sudo) timed out, so this step could not run. Run 'sudo -v' in a terminal, then retry.\n" >&2
          : > "$_RUNNER_SUDO_MARK" || return 1
          return 1
        fi
        command sudo -n "$@"
      }
      export -f sudo
    fi
    method_install "$id" || rc=$?
    if [ "$rc" -eq 0 ] && cat_has_fn "$id" configure; then
      rm -f "$XX_FAIL_FILE"
      "$id::configure" || rc=$?
      [ "$rc" -eq 0 ] || log_error "$id installed, but its setup step failed."
    fi
    if [ "$rc" -eq 0 ]; then
      if ! method_check "$id"; then
        rc=1
        [ -s "$XX_FAIL_FILE" ] || printf 'unknown\n' > "$XX_FAIL_FILE"
        log_error "$id finished installing but is not detected afterwards."
      fi
    fi
    printf '%s\n' "$rc" > "$_RUNNER_DIR/job.rc"
    exit "$rc"
  ) {_RUNNER_OUT}>&- {_RUNNER_ERR}>&- >> "$XX_LOG_FILE" 2>&1 &
  wait $! || jrc=$?
  rm -f "$_RUNNER_DIR/job.pid"
  return "$jrc"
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
  d="$(cat_get "$1" deps)" || return 2
  for dep in $d; do
    case "${RUN_STATUS[$dep]:-}" in
      failed) printf '%s, which failed — fix %s first, then retry\n' "$(_runner_name "$dep")" "$(_runner_name "$dep")"; return 0 ;;
      skipped) printf '%s, which was skipped — install %s first, then retry\n' "$(_runner_name "$dep")" "$(_runner_name "$dep")"; return 0 ;;
      manual) printf '%s, which you install by hand — see Things to do next, then retry\n' "$(_runner_name "$dep")"; return 0 ;;
    esac
  done
  return 1
}

# _runner_finish <id> <job rc>: record the outcome of a finished job. The summary shows the
# method's own message (method_fail's first line in $XX_FAIL_FILE.msg: what happened and the
# fix), else the class's sentence; a timed-out sudo password wins over both.
_runner_finish() {
  local id="$1" rc="$2" class msg=""
  if [ "$rc" -eq 0 ]; then
    _runner_record "$id" installed
    return 0
  fi
  class="$(_runner_read_class)"
  if [ -s "$XX_FAIL_FILE.msg" ]; then
    msg="$(head -n 1 "$XX_FAIL_FILE.msg")" || msg=""
  fi
  if [ -n "$_RUNNER_DIR" ] && [ -e "$_RUNNER_DIR/sudo-expired" ]; then
    rm -f "$_RUNNER_DIR/sudo-expired"
    _runner_record "$id" failed "$class" "your administrator password (sudo) timed out — run 'sudo -v' in a terminal, then retry"
  elif [ "$class" = user_skipped ]; then
    _runner_record "$id" skipped user_skipped
  else
    _runner_record "$id" failed "$class" "$msg"
  fi
}

# _runner_check <id>: method_check in a subshell with the saved terminal fds closed
# (they must not leak into app processes) and output sent to the log. The closing
# happens in the child only, so the INT handler in this shell keeps its fds.
_runner_check() {
  ( method_check "$1" ) {_RUNNER_OUT}>&- {_RUNNER_ERR}>&- >> "$XX_LOG_FILE" 2>&1
}

# _runner_one <id> <n> <N>: handle one app.
_runner_one() {
  local id="$1" n="$2" total="$3" name ver bad rc=0 brc=0
  name="$(_runner_name "$id")"

  bad="$(_runner_bad_dep "$id")" || brc=$?
  case "$brc" in
    0) _runner_record "$id" failed dependency "needs $bad"; return 0 ;;
    1) ;;
    *) _runner_record "$id" failed unknown "the catalog entry for $id could not be read — report this"; return 0 ;;
  esac

  ver="$(_runner_ver "$id")" || ver=float
  if [ "$(cat_get "$id" method)" = manual ] && ! cat_has_fn "$id" install; then
    # Downloaded by the user: never a job (no keyboard there). Detected, or listed.
    if _runner_check "$id"; then
      if state_is_current "$id" "$ver"; then _runner_record "$id" current; else _runner_record "$id" installed; fi
    else
      _runner_record "$id" manual "" "$(cat_get "$id" hint)"
    fi
    return 0
  fi
  if state_is_current "$id" "$ver" && _runner_check "$id"; then
    _runner_record "$id" current
    return 0
  fi

  _RUNNER_CUR="$id"
  log_info "==== $id begin ===="
  : > "$XX_FAIL_FILE"
  # A message left by the previous app must never show as this one's reason.
  rm -f "$XX_FAIL_FILE.msg" "$_RUNNER_DIR/job.pid" "$_RUNNER_DIR/job.rc"
  # The live display: an overall line above the app's own (lib/ui.sh ui_progress);
  # without a terminal, "… [n/N] Installing <name>…" and a plain line now and then.
  local off=0
  off="$(_m_log_size)"
  local -a head=()
  # One app needs no overall line.
  [ "$total" -le 1 ] || head=(--head "$(((n - 1) * 100 / total))" "Installing apps" "$n of $total — $name")
  rm -f "$_RUNNER_DIR/progress.state" "$_RUNNER_DIR/progress.seen"
  ui_progress --grace 0 "${head[@]}" --label "$name" "[$n/$total] Installing $name…" \
    run_progress_state "$off" _runner_job "$id" || rc=$?
  _runner_finish "$id" "$rc"
}

# run_progress_state <log-offset>: what the app being installed is doing, read from what
# its job wrote to the log after <log-offset> (ui_progress's "<pct><TAB><detail>"):
#   downloading <file> — <size so far> (curl's .part file; the total size is not known)
#   apt: "installed 2 of 12 packages — now: setting up libfoo", percent from Unpacking +
#   Setting up lines against apt's total
#   building from source: "configuring the build" / "compiling: 412 files done" (each
#   object counted once, whatever make -j or V=1 prints; the label stays until the
#   install step) / "installing files", with cmake's own percent when it gives one
#   stow / pipx / Flathub: what it is doing
# each followed by " · <the last log line>", else that line alone.
# During a run it reads only what is new since the last call (counts kept in
# $_RUNNER_DIR/progress.*), at most the last 256 kB, so a long build costs the same
# per tick at the end as at the start.
_RUNNER_PROG_CAP=262144
run_progress_state() {
  local off="$1" f="${XX_LOG_FILE:-}" sd="${_RUNNER_DIR:-}" stf="" seen="/dev/null" pos soff spos vars=""
  local size chunk out st name part fsize last
  if [ -z "$f" ] || [ ! -f "$f" ]; then printf '\tworking\n'; return 0; fi
  pos="$off"
  if [ -n "$sd" ] && [ -d "$sd" ]; then
    stf="$sd/progress.state"; seen="$sd/progress.seen"
    soff="" spos=""
    [ ! -s "$stf" ] || IFS=$'\t' read -r soff spos vars < "$stf" || vars=""
    if [ "$soff" = "$off" ] && [ -n "$spos" ]; then
      pos="$spos"
    else
      vars=""
      : > "$seen" || seen="/dev/null"
    fi
  fi
  size="$(wc -c < "$f")" || size="$pos"
  size="${size//[[:space:]]/}"
  local cut=0
  if [ $((size - pos)) -gt "$_RUNNER_PROG_CAP" ]; then pos=$((size - _RUNNER_PROG_CAP)); cut=1; fi
  chunk="$(tail -c +"$((pos + 1))" "$f"; printf x)" || chunk="x"
  chunk="${chunk%x}"
  # Whole lines only: a line still being written is read next time.
  if [[ "$chunk" == *$'\n'* ]]; then chunk="${chunk%$'\n'*}"$'\n'; else chunk=""; fi
  pos=$((pos + $(_runner_bytelen "$chunk")))
  # A read cut at the cap starts mid-line: that piece is not a line of its own.
  [ "$cut" = 0 ] || chunk="${chunk#*$'\n'}"
  out="$(LC_ALL=C awk -v vars="$vars" -v seenf="$seen" '
    function pkg(s) { sub(/[ :].*/, "", s); return s }
    function clean(s) { sub(/\r+$/, "", s); sub(/.*\r/, "", s); gsub(/[ \t]+/, " ", s); gsub(/[[:cntrl:]]/, "", s); sub(/^ /, "", s); sub(/ $/, "", s); return s }
    function obj(t) { sub(/^.*\//, "", t); sub(/\.(lo|o|obj)$/, "", t); return t }
    function counted(k) { k = dir ":" k; if (k in seen) return; seen[k] = 1; comp++; print k >> seenf }
    BEGIN {
      phase = "-"; total = -1; unp = 0; set = 0; comp = 0; pct = ""; now = ""; last = ""; dl = ""; dir = ""
      if (vars != "") {
        split(vars, v, "\t")
        phase = substr(v[1], 2); total = v[2] + 0; unp = v[3] + 0; set = v[4] + 0; comp = v[5] + 0
        pct = substr(v[6], 2); now = substr(v[7], 2); last = substr(v[8], 2); dl = substr(v[9], 2); dir = substr(v[10], 2)
      }
      while ((getline k < seenf) > 0) seen[k] = 1
    }
    { line = clean($0); kind = ""
      if (match(line, /^[0-9][0-9]:[0-9][0-9]:[0-9][0-9] \[[A-Z]+\] /)) {
        kind = substr(line, 11, index(line, "]") - 11); line = substr(line, RLENGTH + 1)
        if (kind == "CMD") line = "running: " line
      } }
    kind == "INFO" && line ~ /^Downloading [a-z]+:\/\// { phase = "dl"; dl = line; sub(/.*\//, "", dl); last = line; next }
    kind == "INFO" && line ~ /^(Using cached|Cached) / && phase == "dl" { phase = "-" }
    kind == "CMD" && phase == "dl" { phase = "-" }
    /^make(\[[0-9]+\])?: Entering directory / { dir = line; sub(/^[^`'"'"']*[`'"'"']/, "", dir); sub(/[`'"'"']$/, "", dir); next }
    /^[0-9]+ upgraded, [0-9]+ newly installed/ { total = $1 + $3; phase = "apt"; unp = 0; set = 0 }
    /^Unpacking / && phase == "apt" { unp++; now = "unpacking " pkg($2) }
    /^Setting up / && phase == "apt" { set++; now = "setting up " pkg($3) }
    /^Processing triggers for / && phase == "apt" { now = "processing triggers for " pkg($4) }
    /^checking / { phase = "configure"; last = line; next }   # never a compile line
    /^-- (Detecting|Check|Looking|Performing|Found|The [A-Z]+ compiler)/ { phase = "configure" }
    /^\[ *[0-9]+%\] / { p = $0; sub(/^\[ */, "", p); sub(/%.*/, "", p); pct = p + 0
                         if ($0 ~ /Building/) { phase = "compile"; counted($NF) } else if (comp == 0) phase = "link" }
    /^ *(CC|CXX|FC) +[^ ]/ { phase = "compile"; counted(obj($2)) }
    /(^|[ \/=])(gcc|g\+\+|cc|c\+\+|clang|clang\+\+)(-[0-9]+)? .* -c / {
      t = ""; for (i = 1; i < NF; i++) if ($i == "-o") t = $(i + 1)
      if (t == "") t = $NF
      phase = "compile"; counted(obj(t))
    }
    /^ *(CCLD|CXXLD) +[^ ]/ && comp == 0 { phase = "link" }
    /^(libtool: install:|Install the project|-- Install(ing|ed|-)|Making install in )/ || /\/usr\/bin\/install -c/ { phase = "install" }
    kind == "CMD" && line ~ / stow / { phase = "stow" }
    kind == "CMD" && line ~ /(^| )pipx / { phase = "pipx" }
    kind == "CMD" && line ~ /(^| )flatpak / { phase = "flatpak" }
    line != "" { last = line }
    END {
      printf "x%s\t%d\t%d\t%d\t%d\tx%s\tx%s\tx%s\tx%s\tx%s\n", phase, total, unp, set, comp, pct, now, last, dl, dir
      if (phase == "dl") printf "@dl\t%s\t%s\n", dl, last
      else if (phase == "apt" && total > 0) {
        d = (set > total) ? total : set; p = int((unp + set) * 100 / (2 * total)); if (p > 100) p = 100
        printf "%d\tinstalled %d of %d packages%s\n", p, d, total, (now != "" ? " — now: " now : "")
      } else {
        w = ""
        if (phase == "configure") w = "configuring the build"
        else if (phase == "compile") w = "compiling: " comp " files done"
        else if (phase == "link") w = "linking"
        else if (phase == "install") w = "installing files"
        else if (phase == "stow") w = "linking into /usr/local"
        else if (phase == "pipx") w = "installing with pipx"
        else if (phase == "flatpak") w = "installing from Flathub"
        if (w == "") printf "\t%s\n", (last != "" ? last : "working")
        else printf "%s\t%s%s\n", (phase == "compile" || phase == "link" ? pct : ""), w, (last != "" ? " · " last : "")
      }
    }' <<< "$chunk")" || out=""
  [ -z "$stf" ] || [ -z "$out" ] || printf '%s\t%s\t%s\n' "$off" "$pos" "${out%%$'\n'*}" > "$stf" \
    || log_warn "Could not save the install's progress in $stf."
  st="${out#*$'\n'}"
  [ "$st" != "$out" ] || st=""
  if [[ "$st" == @dl$'\t'* ]]; then
    st="${st#*$'\t'}"; name="${st%%$'\t'*}"; last="${st#*$'\t'}"
    part="$XX_CACHE_DIR/downloads/$name.part"
    if [ -f "$part" ]; then
      fsize="$(wc -c < "$part")" || fsize=""
      fsize="${fsize//[[:space:]]/}"
      if [ -n "$fsize" ]; then
        printf '\tdownloading %s — %s\n' "$name" "$(_runner_bytes "$fsize")"
      else
        printf '\tdownloading %s\n' "$name"
      fi
    else
      # The download is over (or not started yet): show what the log says now.
      printf '\t%s\n' "${last:-downloading $name}"
    fi
    return 0
  fi
  printf '%s\n' "${st:-$'\t'working}"
}

# _runner_bytelen <text>: its length in bytes.
_runner_bytelen() { local LC_ALL=C; printf '%s\n' "${#1}"; }

# _runner_bytes <n>: 512 B / 3.4 MB style.
_runner_bytes() {
  awk -v n="$1" 'BEGIN { if (n < 1024) printf "%d B", n; else if (n < 1048576) printf "%.0f kB", n / 1024; else if (n < 1073741824) printf "%.1f MB", n / 1048576; else printf "%.2f GB", n / 1073741824 }'
}

# _runner_kill_job: stop the in-flight app job and everything it started.
_runner_kill_job() {
  local pid=""
  [ -r "$_RUNNER_DIR/job.pid" ] && pid="$(head -n 1 "$_RUNNER_DIR/job.pid")"
  [ -n "$pid" ] || return 0
  ui_kill_tree "$pid"
}

# _runner_sudo_start [what]: ask for the sudo password once, here on the terminal, then
# keep it fresh in the background until _runner_sudo_stop. rc 1 = password refused,
# said as "so nothing was <what>" (default: installed).
_runner_sudo_start() {
  local secs="${XX_SUDO_REFRESH_SECS:-50}" parent="$$" what="${1:-installed}"
  _RUNNER_SUDO_PID=""
  if ! command -v sudo >/dev/null 2>&1; then
    log_warn "sudo was not found, so apps that need administrator rights will fail. Install it: apt install sudo (as root)."
    return 0
  fi
  case "$secs" in ''|*[!0-9]*|0) secs=50 ;; esac
  # shellcheck disable=SC2024  # the log only gets sudo's own messages; the prompt uses the terminal
  if ! sudo -v >> "$XX_LOG_FILE"; then
    ui_fail "Your password was not accepted (sudo), so nothing was $what."
    printf "    Fix: run 'sudo -v' in a terminal to check that your password works, then retry.\n" >&2
    return 1
  fi
  # Stops by itself if this shell dies; _runner_sudo_stop stops it normally.
  ( while sleep "$secs" && kill -0 "$parent" 2>/dev/null; do sudo -n -v || exit 0; done ) \
    < /dev/null > /dev/null 2>&1 3>&- &
  _RUNNER_SUDO_PID=$!
}

_runner_sudo_stop() {
  local pid="$_RUNNER_SUDO_PID"
  [ -n "$pid" ] || return 0
  _RUNNER_SUDO_PID=""
  ui_kill_tree "$pid"
  # A killed refresher exits non-zero by design.
  wait "$pid" 2>/dev/null || log_info "Stopped the sudo refresher."
}

# run_sudo_hold / run_sudo_release: the same password-once keep-alive as run_install,
# for other long sudo jobs (the Linux Mint update). rc 1 = password refused (said why).
run_sudo_hold() { _runner_sudo_start "$@"; }   # [what]: as _runner_sudo_start
run_sudo_release() { _runner_sudo_stop; }

# _runner_collect_notes: keep the jobs' notes (once each) before the temp dir goes.
_runner_collect_notes() {
  local line n
  [ -n "$_RUNNER_DIR" ] && [ -s "$_RUNNER_DIR/notes" ] || return 0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    for n in "${_RUNNER_NOTES[@]:-}"; do
      [ "$n" != "$line" ] || continue 2
    done
    _RUNNER_NOTES+=("$line")
  done < "$_RUNNER_DIR/notes"
}

_runner_cleanup() {
  _runner_sudo_stop
  [ -z "$_RUNNER_DIR" ] || rm -rf "$_RUNNER_DIR"
  _RUNNER_DIR=""
}

_runner_on_int() {
  local jrc extra=""
  trap '' INT  # a second Ctrl+C must not cut the cleanup short
  _runner_kill_job
  _RUNNER_INTERRUPTED=yes
  if [ -n "$_RUNNER_CUR" ]; then
    if [ -s "$_RUNNER_DIR/job.rc" ]; then
      # The job had already finished; keep its real result.
      jrc="$(head -n 1 "$_RUNNER_DIR/job.rc")"
      _runner_finish "$_RUNNER_CUR" "$jrc"
    else
      case "$(cat_get "$_RUNNER_CUR" method)" in
        apt|apt-repo|deb) extra="; if it was installing packages, run 'sudo dpkg --configure -a' first" ;;
      esac
      _runner_record "$_RUNNER_CUR" failed unknown "interrupted (Ctrl+C) — run it again to finish$extra"
    fi
    _RUNNER_CUR=""
  fi
  _runner_collect_notes
  { printf '\n'; run_summary; } 1>&"$_RUNNER_OUT" 2>&"$_RUNNER_ERR"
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
  log_mark_latest
  resolved="$(cat_resolve "$@")" || return 2
  while IFS= read -r id; do
    [ -z "$id" ] || ids+=("$id")
  done <<< "$resolved"
  total="${#ids[@]}"
  _RUNNER_IDS=("${ids[@]}")
  _RUNNER_INTERRUPTED=""
  _RUNNER_CUR=""
  _RUNNER_NOTES=()

  declare -gA RUN_STATUS=() RUN_CLASS=() RUN_DETAIL=()
  declare -ga RUN_ORDER=()

  _RUNNER_DIR="$(mktemp -d "${TMPDIR:-/tmp}/${XX_PREFIX}-run.XXXXXX")" \
    || { log_error "Could not create a temporary folder. Check free disk space and retry."; return 1; }
  _runner_sudo_start || { _runner_cleanup; return 1; }
  if [ -n "${XX_FAIL_FILE+x}" ]; then
    had_ff=1
    saved_ff="$XX_FAIL_FILE"
  fi
  XX_FAIL_FILE="$_RUNNER_DIR/fail-class"
  export XX_FAIL_FILE
  exec {_RUNNER_OUT}>&1 {_RUNNER_ERR}>&2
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
  _runner_collect_notes
  _runner_cleanup
  exec {_RUNNER_OUT}>&- {_RUNNER_ERR}>&-

  run_summary
  for id in "${RUN_ORDER[@]}"; do
    [ "${RUN_STATUS[$id]}" != failed ] || rc=3
  done
  return "$rc"
}

# run_summary: counts line, failures first, then installed, skipped, current, then
# "Things to do next" (manual apps and the notes the jobs left).
run_summary() {
  local id kind line note hint bin
  # Our own notes here are printed, not collected again.
  local XX_NOTES_FILE=""
  local -a failed=() manual=()
  local -A count=([installed]=0 [failed]=0 [skipped]=0 [current]=0 [manual]=0)
  for id in "${RUN_ORDER[@]:-}"; do
    [ -n "$id" ] || continue
    count[${RUN_STATUS[$id]}]=$((count[${RUN_STATUS[$id]}] + 1))
  done
  line="${count[installed]} installed · ${count[failed]} failed · ${count[current]} already current"
  if [ "${count[skipped]}" -gt 0 ]; then
    line="$line · ${count[skipped]} skipped"
  fi
  if [ "${count[manual]}" -gt 0 ]; then
    line="$line · ${count[manual]} to do by hand"
  fi
  printf '\n%s\n\n' "$line"

  for id in "${RUN_ORDER[@]:-}"; do
    [ -n "$id" ] || continue
    [ "${RUN_STATUS[$id]:-}" = failed ] || continue
    failed+=("$id")
    ui_fail "$(_runner_name "$id") — ${RUN_DETAIL[$id]:-${RUNNER_REASON[${RUN_CLASS[$id]}]}}"
    printf '    Retry: %s setup --only %s\n' "$XX_PREFIX" "$id" >&2
  done
  for kind in installed skipped current; do
    for id in "${RUN_ORDER[@]:-}"; do
      [ -n "$id" ] || continue
      [ "${RUN_STATUS[$id]:-}" = "$kind" ] || continue
      case "$kind" in
        installed)
          ui_ok "$(_runner_name "$id") — installed"
          note="$(cat_get "$id" note 2>/dev/null)" || note=""
          [ -z "$note" ] || printf '    %s\n' "$note"
          ;;
        skipped)
          ui_skip "$(_runner_name "$id") — skipped — you can run it later"
          printf '    Retry: %s setup --only %s\n' "$XX_PREFIX" "$id"
          ;;
        current) ui_skip "$(_runner_name "$id") — already current" ;;
      esac
    done
  done
  if [ "${#failed[@]}" -ge 2 ]; then
    printf '\nRetry all failed: %s setup --only %s\n' "$XX_PREFIX" "$(IFS=,; printf '%s' "${failed[*]}")"
  fi
  for id in "${RUN_ORDER[@]:-}"; do
    [ -n "$id" ] || continue
    [ "${RUN_STATUS[$id]:-}" != manual ] || manual+=("$id")
  done
  if [ "${#manual[@]}" -gt 0 ] || [ -n "${_RUNNER_NOTES[*]:-}" ]; then
    printf '\nThings to do next:\n'
    for id in "${manual[@]:-}"; do
      [ -n "$id" ] || continue
      hint="${RUN_DETAIL[$id]:-}"
      ui_note "$(_runner_name "$id"): ${hint:-install it by hand (see its project page).}"
      bin="$(cat_get "$id" bin 2>/dev/null)" || bin=""
      [ -z "$bin" ] || printf '    When that is done, run: %s setup --only %s\n' "$XX_PREFIX" "$id"
    done
    for note in "${_RUNNER_NOTES[@]:-}"; do
      [ -z "$note" ] || ui_note "$note"
    done
  fi
  if [ "$_RUNNER_INTERRUPTED" = yes ]; then
    local -a left=() leftnames=()
    for id in "${_RUNNER_IDS[@]:-}"; do
      [ -n "$id" ] || continue
      [ -z "${RUN_STATUS[$id]:-}" ] || continue
      left+=("$id")
      leftnames+=("$(_runner_name "$id")")
    done
    if [ "${#left[@]}" -gt 0 ]; then
      printf '\nNot started: %s\n' "$(IFS=,; printf '%s' "${leftnames[*]}" | sed 's/,/, /g')"
      printf 'Retry: %s setup --only %s\n' "$XX_PREFIX" "$(IFS=,; printf '%s' "${left[*]}")"
    fi
  fi
  printf '\nFull log: %s\n' "${XX_LOG_FILE:-}"
}
