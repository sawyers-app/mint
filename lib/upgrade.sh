# shellcheck shell=bash
# Linux Mint system update: bring the system up to date before installing.
# Sourced, never executed. Needs core, ui, methods and preflight (sourced first),
# plus xx_paths_init + log_init.
#
#   upgrade_system             update everything with Mint's own updater
#                              (mintupdate-cli), or apt-get full-upgrade where it is
#                              missing, repeating while updates are still waiting and
#                              their number keeps going down (at most 3 passes). Output
#                              goes to the log. rc 0 ok; else failed through method_fail
#                              (class and message in $XX_FAIL_FILE and $XX_FAIL_FILE.msg).
#                              When $XX_UPGRADE_INFO is set, it gets "left <n>" (updates
#                              still waiting at the end, if known) and "refresh_failed"
#                              (some update sources could not be read).
#   upgrade_pending_count      print how many package updates are waiting. No sudo, no
#                              network: apt's cached lists. rc 1 = could not tell.
#   upgrade_progress_state <dir>
#                              print "<pct><TAB><detail>" for ui_progress: how far the
#                              update in progress has got (see Progress below).
#   upgrade_reboot_needed      0 when Linux Mint wants a restart to finish updating.
#   upgrade_restart_offer <question>
#                              when a restart is needed, ask <question> (Enter = yes) and
#                              restart the computer on yes. Never asks under --yes or
#                              without a terminal: says to restart later. rc 1 = the
#                              restart was refused (said why and how to do it by hand).
#   upgrade_decision           print the recorded answer to the update offer:
#                              "accepted <epoch>" / "declined <epoch>", or nothing.
#   upgrade_decision_set <accepted|declined>
#
# Progress: with XX_UPGRADE_PROGRESS=<dir>, each pass appends "@pass <n> <max>" to
# <dir>/feed, and the commands' output goes through _upgrade_logged: to the log as
# before, except apt's machine-readable status lines (dlstatus:/pmstatus:, asked for
# with APT::Status-Fd 2), which go only to the feed; the lines that show progress
# ("N upgraded, M newly installed", Get:, Unpacking, Setting up, Removing, Processing
# triggers) go to both.
#
# Test hooks: XX_REBOOT_REQUIRED_FILE (default /var/run/reboot-required); XX_ASSUME_TTY=1
# (upgrade_restart_offer treats stdin as a terminal).

# mintupdate-cli upgrade options (verified against linuxmint/mintupdate,
# usr/lib/linuxmint/mintUpdate/mintupdate-cli.py): --refresh-cache runs
# mint-refresh-cache (apt update) first; --yes answers every question;
# --keep-configuration keeps the user's own changes to config files (without it,
# --yes replaces them with the package's). Run as root, it honours
# /etc/mintupdate.blacklist but not a blacklist set in Update Manager (that one is
# stored per user). When the updater itself has an update waiting, it installs only
# that one (aptUpdater.add_update), hence the repeated passes.
_UPGRADE_MINT_ARGS=(upgrade --refresh-cache --yes --keep-configuration)
_UPGRADE_MAX_PASSES=3
# mint-refresh-cache's own error line (exit 0); the exception text follows on the next line.
_UPGRADE_REFRESH_ERR="Error: mint-refresh-cache could not update the cache."

# mintupdate-cli passes no apt options through, but it runs apt-get with its own
# environment, so apt reads APT_CONFIG: a file that adds APT::Status-Fd "2" makes apt-get
# write its status lines to stderr. Everything else (the packages chosen, the blacklist,
# --keep-configuration) stays Mint's.
_UPGRADE_ENV=()

_upgrade_info() { [ -z "${XX_UPGRADE_INFO:-}" ] || printf '%s\n' "$*" >> "$XX_UPGRADE_INFO"; }

# _upgrade_strip_refresh <text>: the text without mint-refresh-cache's error line and
# the exception line after it.
_upgrade_strip_refresh() {
  printf '%s\n' "$1" | awk -v e="$_UPGRADE_REFRESH_ERR" '
    skip && /^E:/ { skip = 0; next }
    { skip = 0 }
    $0 == e { skip = 1; next }
    { print }'
}

_upgrade_feed() { [ -z "${XX_UPGRADE_PROGRESS:-}" ] || printf '%s\n' "$*" >> "$XX_UPGRADE_PROGRESS/feed"; }

# _upgrade_split <feed>: stdin to the log, apt's status lines to <feed> instead, and the
# progress lines to both. It reads to the end whatever happens: if it stopped early, the
# update writing into it would be killed (SIGPIPE). So it ignores Ctrl+C from the moment
# it starts (_upgrade_logged); apt gets the terminal's SIGINT and stops by itself.
_upgrade_split() {
  local line
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      dlstatus:*|pmstatus:*) printf '%s\n' "$line" >&3 ;;
      *)
        printf '%s\n' "$line"
        case "$line" in
          [0-9]*' upgraded, '*|Get:[0-9]*|'Unpacking '*|'Setting up '*|'Removing '*|'Processing triggers for '*)
            printf '%s\n' "$line" >&3 ;;
        esac ;;
    esac
  done >> "$XX_LOG_FILE" 3>> "$1" || cat >> "$XX_LOG_FILE" || cat > /dev/null
}

# _upgrade_logged <cmd…>: run_logged, but with XX_UPGRADE_PROGRESS set the output goes
# through _upgrade_split (stdout and stderr together, as in the log). Returns cmd's code.
_upgrade_logged() {
  local -a st=()
  if [ -z "${XX_UPGRADE_PROGRESS:-}" ] || [ -z "${XX_LOG_FILE:-}" ]; then
    run_logged "$@"
    return
  fi
  _log_write CMD "$*"
  # The splitter must already ignore Ctrl+C when it starts (a trap inside it could come
  # too late), so INT is ignored around the pipeline and set back to the default for the
  # command: apt must still get it. PIPESTATUS in both branches: right with and without
  # pipefail, and errexit-safe.
  local saved_int
  saved_int="$(trap -p INT)"
  trap '' INT
  if { trap - INT; "$@"; } 2>&1 | _upgrade_split "$XX_UPGRADE_PROGRESS/feed"; then
    st=("${PIPESTATUS[@]}")
  else
    st=("${PIPESTATUS[@]}")
  fi
  trap - INT
  [ -z "$saved_int" ] || eval "$saved_int"
  [ "${st[1]:-0}" -eq 0 ] || log_warn "Some of the update's output could not be saved (exit ${st[1]})."
  return "${st[0]:-1}"
}

# _upgrade_status_env: set _UPGRADE_ENV, the VAR=value words sudo passes to mintupdate-cli:
# LC_ALL=C, and APT_CONFIG for apt's status lines when there is a progress display and
# sudo allows setting it (a sudoers file may not; then the display counts output lines).
_upgrade_status_env() {
  local conf
  _UPGRADE_ENV=(LC_ALL=C)
  [ -n "${XX_UPGRADE_PROGRESS:-}" ] || return 0
  conf="$XX_UPGRADE_PROGRESS/apt.conf"
  if ! printf 'APT::Status-Fd "2";\n' > "$conf"; then
    log_warn "Could not write $conf; the progress display counts apt's output lines instead."
    return 0
  fi
  # shellcheck disable=SC2024  # the log is ours; only sudo's own messages go there
  if sudo -n LC_ALL=C APT_CONFIG="$conf" true >> "$XX_LOG_FILE" 2>&1; then
    _UPGRADE_ENV+=(APT_CONFIG="$conf")
  else
    log_info "sudo would not pass APT_CONFIG on, so the progress display counts apt's output lines instead of reading apt status lines."
  fi
}

# _upgrade_mint: one pass through mintupdate-cli, classified like any apt failure. It
# exits 0 even when apt-get fails (it ignores apt-get's exit code), so its output is
# read too. A failed cache refresh alone (one dead source) is only a warning: the
# install step then reports its own errors.
_upgrade_mint() {
  local before rc=0 out rest
  before="$(_m_log_size)"
  _upgrade_logged sudo "${_UPGRADE_ENV[@]}" mintupdate-cli "${_UPGRADE_MINT_ARGS[@]}" || rc=$?
  out="$(_m_log_since "$before")"
  rest="$(_upgrade_strip_refresh "$out")"
  if [ "$rest" != "$out" ]; then
    log_warn "Some update sources could not be read (mint-refresh-cache); the update went on with the lists it had."
    _upgrade_info refresh_failed
  fi
  if [ "$rc" -eq 0 ] && ! has_line_prefix E: "$rest" && ! has_line_prefix 'Traceback ' "$rest"; then return 0; fi
  if [ "$rc" -ne 0 ]; then
    _m_apt_fail "$out" "mintupdate-cli exit code $rc"
  else
    _m_apt_fail "$rest" "mintupdate-cli reported an error"
  fi
}

# _upgrade_apt: one pass of the fallback where Mint's updater is missing (non-Mint
# test systems).
_upgrade_apt() {
  local -a status=()
  [ -z "${XX_UPGRADE_PROGRESS:-}" ] || status=(-o APT::Status-Fd=2)
  _upgrade_apt_sudo apt-get update || return 1
  touch "$XX_STATE_DIR/apt-updated" || log_warn "Could not write $XX_STATE_DIR/apt-updated; apt will refresh again next time."
  # Ctrl+C during the list refresh: install nothing.
  if declare -F ui_stop_requested >/dev/null && ui_stop_requested; then
    method_fail unknown "The update was stopped (Ctrl+C)."
    return 1
  fi
  _upgrade_apt_sudo DEBIAN_FRONTEND=noninteractive apt-get -y \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold "${status[@]}" full-upgrade
}

# _upgrade_apt_sudo <args…>: _m_apt_sudo (sudo LC_ALL=C, failures classified) through
# _upgrade_logged.
_upgrade_apt_sudo() {
  local before rc=0
  before="$(_m_log_size)"
  _upgrade_logged sudo LC_ALL=C "$@" || rc=$?
  [ "$rc" -ne 0 ] || return 0
  _m_apt_fail "$(_m_log_since "$before")" "apt exit code $rc"
}

# _upgrade_left <mint|apt>: updates still waiting, as the tool doing the update sees
# them (mintupdate-cli list needs no root); rc 1 = could not tell.
_upgrade_left() {
  local out
  if [ "$1" = mint ]; then
    if out="$(LC_ALL=C mintupdate-cli list 2>/dev/null)"; then
      printf '%s\n' "$out" | awk 'NF >= 3 {n++} END {print n+0}'
      return 0
    fi
    log_warn "mintupdate-cli list failed; counting waiting updates with apt instead."
  fi
  upgrade_pending_count
}

upgrade_system() {
  local tool=apt pass=1 left="" prev=""
  _m_fail_reset
  if command -v mintupdate-cli >/dev/null 2>&1; then
    tool=mint
    log_info "System update: using mintupdate-cli (Linux Mint's own updater)."
  else
    log_info "System update: mintupdate-cli not found, using apt-get full-upgrade."
  fi
  [ "$tool" != mint ] || _upgrade_status_env
  while :; do
    # Ctrl+C: apt has finished the package it was on; start nothing new.
    if declare -F ui_stop_requested >/dev/null && ui_stop_requested; then
      method_fail unknown "The update was stopped (Ctrl+C)."
      return 1
    fi
    _upgrade_feed "@pass $pass $_UPGRADE_MAX_PASSES"
    if [ "$tool" = mint ]; then _upgrade_mint || return 1; else _upgrade_apt || return 1; fi
    # An update that stopped half-way leaves dpkg unfinished: say so, not "up to date".
    if ! pf_dpkg_state; then
      if [ "$PF_REPAIRABLE" = 1 ]; then
        method_fail dpkg_interrupted "The update stopped half-way and left the package system unfinished. Run 'sudo dpkg --configure -a' to finish it."
      else
        method_fail unknown "$PF_MSG"
      fi
      return 1
    fi
    left="$(_upgrade_left "$tool")" || { left=""; log_warn "Could not count the updates still waiting."; break; }
    [ "$left" -gt 0 ] || break
    if [ "$pass" -ge "$_UPGRADE_MAX_PASSES" ]; then
      log_warn "System update: $left updates still waiting after $pass passes."
      break
    fi
    if [ -n "$prev" ] && [ "$left" -ge "$prev" ]; then
      log_warn "System update: $left updates still waiting and the number is not going down; stopping."
      break
    fi
    prev="$left"
    pass=$((pass + 1))
    log_info "System update: $left updates still waiting; pass $pass."
  done
  [ -z "$left" ] || _upgrade_info "left $left"
}

upgrade_pending_count() {
  local out
  command -v apt-get >/dev/null 2>&1 || return 1
  out="$(LC_ALL=C apt-get -s dist-upgrade 2>/dev/null)" || return 1
  printf '%s\n' "$out" | awk '/^Inst /{n++} END{print n+0}'
}

# upgrade_progress_state <dir>: see Progress above. Before apt has said how many packages
# it will install there is no total, so no percent: "checking for updates". Then the
# download (apt's dlstatus percent, else Get: lines against the total), then the install
# (apt's pmstatus percent, else Unpacking + Setting up lines against twice the total),
# with what dpkg is doing now. A pass after the first says "pass <n> of <max>: ".
upgrade_progress_state() {
  local f="$1/feed"
  if [ ! -s "$f" ]; then printf '\tchecking for updates\n'; return 0; fi
  awk '
    function reset() { total = -1; gets = 0; dl = -1; dlmsg = ""; pm = -1; unp = 0; set = 0; now = "" }
    function pkg(s) { sub(/[ :].*/, "", s); return s }
    BEGIN { reset(); pass = 1; maxp = 1 }
    /^@pass / { pass = $2; maxp = $3; reset(); next }
    /^[0-9]+ upgraded, [0-9]+ newly installed/ { total = $1 + $3; next }
    total < 0 { next }
    /^dlstatus:/ {
      split($0, a, ":"); dl = a[3] + 0
      m = $0; sub(/^dlstatus:[^:]*:[^:]*:/, "", m)
      if (m ~ /^Retrieving file [0-9]+ of [0-9]+$/) { split(m, w, " "); dlmsg = "file " w[3] " of " w[5] }
      next
    }
    /^pmstatus:/ {
      split($0, a, ":"); p = a[3]; skip = 3
      if (p !~ /^[0-9.]+$/) { p = a[4]; skip = 4 }   # a package name with its architecture
      if (p !~ /^[0-9.]+$/) next
      m = $0; for (k = 0; k < skip; k++) sub(/^[^:]*:/, "", m)
      sub(/ \([^)]*\)$/, "", m)
      pm = p + 0; now = tolower(substr(m, 1, 1)) substr(m, 2)
      next
    }
    /^Get:[0-9]+ / { g = substr($1, 5) + 0; if (g > gets) gets = g; next }
    /^Unpacking / { unp++; now = "unpacking " pkg($2); next }
    /^Setting up / { set++; now = "setting up " pkg($3); next }
    /^Removing / { now = "removing " pkg($2); next }
    /^Processing triggers for / { now = "processing triggers for " pkg($4); next }
    END {
      pre = (pass > 1) ? "pass " pass " of " maxp ": " : ""
      if (total < 0) { print "\t" pre "checking for updates"; exit }
      if (total == 0) { print "\t" pre "no updates to install"; exit }
      if (pm < 0 && unp == 0 && set == 0) {
          # apt downloads in parallel, so its "file N of M" lags; the Get: count does not.
        if (dl >= 0) printf "%d\t%sdownloading %s\n", dl, pre, (gets > 0 ? gets " of " total " packages" : (dlmsg != "" ? dlmsg : "packages"))
        else if (gets > 0) printf "%d\t%sdownloading %d of %d packages\n", gets * 100 / total, pre, gets, total
        else printf "\t%sgetting ready to install %d packages\n", pre, total
        exit
      }
      d = (set > total) ? total : set
      p = (pm >= 0) ? pm : (unp + set) * 100 / (2 * total)
      if (p > 100) p = 100
      printf "%d\t%sinstalled %d of %d%s\n", p, pre, d, total, (now != "" ? " — now: " now : "")
    }' "$f"
}

upgrade_reboot_needed() { [ -e "${XX_REBOOT_REQUIRED_FILE:-/var/run/reboot-required}" ]; }

# upgrade_restart_offer <question>: see the top. Linux Mint's Update Manager also goes by
# /var/run/reboot-required (upgrade_reboot_needed). systemctl reboot needs no password
# for the desktop user (polkit); elsewhere (SSH, a text console) sudo is asked.
upgrade_restart_offer() {
  local later="Restart the computer when you can to finish the updates."
  upgrade_reboot_needed || return 0
  if [ "${XX_YES:-}" = 1 ] || { [ "${XX_ASSUME_TTY:-}" != 1 ] && [ ! -t 0 ]; }; then
    ui_note "$later"
    return 0
  fi
  if ! ui_confirm "$1" --default-yes; then
    ui_note "$later"
    return 0
  fi
  log_info "Restarting the computer to finish the Linux Mint updates. This $XX_PREFIX run is finished."
  sync || log_warn "sync failed; restarting anyway."
  ui_note "Restarting now…"
  if run_logged systemctl reboot; then return 0; fi
  log_info "systemctl reboot was refused (no polkit permission here); asking sudo."
  if run_logged sudo systemctl reboot; then return 0; fi
  ui_fail "Could not restart the computer (details: $XX_PREFIX log)."
  printf '    Fix: restart it from the menu (Menu → Quit → Restart), or run: sudo systemctl reboot\n' >&2
  return 1
}

_upgrade_decision_file() { printf '%s/system-update\n' "$XX_STATE_DIR"; }

upgrade_decision() {
  local f word="" t=""
  f="$(_upgrade_decision_file)"
  [ -s "$f" ] || return 0
  # A last line without a newline still counts.
  { read -r word t || [ -n "${word:-}" ]; } < "$f" || return 0
  case "$word" in accepted|declined) ;; *) return 0 ;; esac
  case "$t" in ''|*[!0-9]*) t=0 ;; esac
  printf '%s %s\n' "$word" "$t"
}

upgrade_decision_set() {
  local f tmp
  f="$(_upgrade_decision_file)"
  tmp="$f.tmp.$$"
  if ! { mkdir -p "${f%/*}" && printf '%s %s\n' "$1" "$(date +%s)" > "$tmp" && mv -f "$tmp" "$f"; }; then
    rm -f "$tmp"
    log_warn "Could not save your answer to the update offer in $f; it may be asked again."
  fi
  return 0
}
