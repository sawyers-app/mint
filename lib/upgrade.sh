# shellcheck shell=bash
# Linux Mint system update: bring the system up to date before installing.
# Sourced, never executed. Needs core, ui, methods and preflight (sourced first),
# plus xx_paths_init + log_init.
#
#   upgrade_system             update everything with Mint's own updater
#                              (mintupdate-cli, the rules Update Manager uses), or
#                              apt-get full-upgrade where it is missing. Output goes to
#                              the log. rc 0 ok; else failed through method_fail (class
#                              and message in $XX_FAIL_FILE and $XX_FAIL_FILE.msg).
#   upgrade_pending_count      print how many package updates are waiting. No sudo, no
#                              network: apt's cached lists. rc 1 = could not tell.
#   upgrade_reboot_needed      0 when Linux Mint wants a restart to finish updating.
#   upgrade_decision           print the recorded answer to the update offer:
#                              "accepted <epoch>" / "declined <epoch>", or nothing.
#   upgrade_decision_set <accepted|declined>
#
# Test hooks: XX_REBOOT_REQUIRED_FILE (default /var/run/reboot-required).

# mintupdate-cli upgrade options (verified against linuxmint/mintupdate,
# usr/lib/linuxmint/mintUpdate/mintupdate-cli.py): --refresh-cache runs
# mint-refresh-cache (apt update) first; --yes answers every question;
# --keep-configuration keeps the user's own changes to config files (without it,
# --yes replaces them with the package's).
_UPGRADE_MINT_ARGS=(upgrade --refresh-cache --yes --keep-configuration)

# _upgrade_output_failed <text>: 0 when mintupdate-cli's output shows a failure. It
# exits 0 even when apt-get fails (it ignores apt-get's exit code) and when the cache
# refresh fails (mint-refresh-cache prints "Error: …" and exits 0).
_upgrade_output_failed() {
  printf '%s\n' "$1" | grep -qE '^(E:|Error: |Traceback )'
}

# _upgrade_mint: the update through mintupdate-cli, classified like any apt failure.
_upgrade_mint() {
  local before rc=0 out
  before="$(_m_log_size)"
  run_logged sudo mintupdate-cli "${_UPGRADE_MINT_ARGS[@]}" || rc=$?
  out="$(_m_log_since "$before")"
  if [ "$rc" -eq 0 ] && ! _upgrade_output_failed "$out"; then return 0; fi
  if [ "$rc" -ne 0 ]; then
    _m_apt_fail "$out" "mintupdate-cli exit code $rc"
  else
    _m_apt_fail "$out" "mintupdate-cli reported an error"
  fi
}

# _upgrade_apt: the fallback where Mint's updater is missing (non-Mint test systems).
_upgrade_apt() {
  _m_apt_refresh force || return 1
  _m_apt_sudo DEBIAN_FRONTEND=noninteractive apt-get -y \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade
}

upgrade_system() {
  _m_fail_reset
  if command -v mintupdate-cli >/dev/null 2>&1; then
    log_info "System update: using mintupdate-cli (Linux Mint's Update Manager rules)."
    _upgrade_mint || return 1
  else
    log_info "System update: mintupdate-cli not found, using apt-get full-upgrade."
    _upgrade_apt || return 1
  fi
  # An update that stopped half-way leaves dpkg unfinished: say so, not "up to date".
  if ! pf_dpkg_state; then
    if [ "$PF_REPAIRABLE" = 1 ]; then
      method_fail dpkg_interrupted "The update stopped half-way and left the package system unfinished. Run 'sudo dpkg --configure -a' to finish it."
    else
      method_fail unknown "$PF_MSG"
    fi
    return 1
  fi
}

upgrade_pending_count() {
  local out
  command -v apt-get >/dev/null 2>&1 || return 1
  out="$(LC_ALL=C apt-get -s dist-upgrade 2>/dev/null)" || return 1
  printf '%s\n' "$out" | awk '/^Inst /{n++} END{print n+0}'
}

upgrade_reboot_needed() { [ -e "${XX_REBOOT_REQUIRED_FILE:-/var/run/reboot-required}" ]; }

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
