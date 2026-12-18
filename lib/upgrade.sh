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
# --yes replaces them with the package's). Run as root, it honours
# /etc/mintupdate.blacklist but not a blacklist set in Update Manager (that one is
# stored per user). When the updater itself has an update waiting, it installs only
# that one (aptUpdater.add_update), hence the repeated passes.
_UPGRADE_MINT_ARGS=(upgrade --refresh-cache --yes --keep-configuration)
_UPGRADE_MAX_PASSES=3
# mint-refresh-cache's own error line (exit 0); the exception text follows on the next line.
_UPGRADE_REFRESH_ERR="Error: mint-refresh-cache could not update the cache."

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

# _upgrade_mint: one pass through mintupdate-cli, classified like any apt failure. It
# exits 0 even when apt-get fails (it ignores apt-get's exit code), so its output is
# read too. A failed cache refresh alone (one dead source) is only a warning: the
# install step then reports its own errors.
_upgrade_mint() {
  local before rc=0 out rest
  before="$(_m_log_size)"
  run_logged sudo LC_ALL=C mintupdate-cli "${_UPGRADE_MINT_ARGS[@]}" || rc=$?
  out="$(_m_log_since "$before")"
  rest="$(_upgrade_strip_refresh "$out")"
  if [ "$rest" != "$out" ]; then
    log_warn "Some update sources could not be read (mint-refresh-cache); the update went on with the lists it had."
    _upgrade_info refresh_failed
  fi
  if [ "$rc" -eq 0 ] && ! printf '%s\n' "$rest" | grep -qE '^(E:|Traceback )'; then return 0; fi
  if [ "$rc" -ne 0 ]; then
    _m_apt_fail "$out" "mintupdate-cli exit code $rc"
  else
    _m_apt_fail "$rest" "mintupdate-cli reported an error"
  fi
}

# _upgrade_apt: one pass of the fallback where Mint's updater is missing (non-Mint
# test systems).
_upgrade_apt() {
  _m_apt_sudo LC_ALL=C apt-get update || return 1
  touch "$XX_STATE_DIR/apt-updated" || log_warn "Could not write $XX_STATE_DIR/apt-updated; apt will refresh again next time."
  _m_apt_sudo LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get -y \
    -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade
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
  while :; do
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
