# shellcheck shell=bash
# The weekly update notice. A systemd --user timer (amrron-update-check.timer, weekly)
# runs '<prefix> update --check --notify-only': it downloads only the list of versions,
# over https, exactly as 'update --check' does, and writes or clears
# $XX_STATE_DIR/update-available (one line: the newer release). Nothing is checked out,
# installed or changed. The desktop notice (once per release), the Conky row and the one
# line printed before other commands all read that file.
# 'update --notify on|off' switches the timer; the choice is UPDATE_NOTIFY in
# $XX_CONFIG_DIR/update.conf (default on). Switching on is journaled (scope "update").
# Requires lib/core.sh, lib/journal.sh, lib/template.sh and lib/identity.sh (_kv_get).

_UC_TIMER=amrron-update-check.timer
_UC_UNITS=(amrron-update-check.service amrron-update-check.timer)
_UC_TAG_RE='^v[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$'  # as cmd/update.sh

uc_file() { printf '%s/update-available\n' "$XX_STATE_DIR"; }
_uc_notified_file() { printf '%s/update-notified\n' "$XX_STATE_DIR"; }
_uc_conf() { printf '%s/update.conf\n' "$XX_CONFIG_DIR"; }
_uc_unit_dir() { printf '%s\n' "${XX_UNIT_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user}"; }

# uc_enabled: 0 unless the user turned the weekly check off.
uc_enabled() { [ "$(_kv_get "$(_uc_conf)" UPDATE_NOTIFY 2>/dev/null)" != off ]; }

# _uc_read_tag <file>: print the file's first line if it is a release tag (vYY.M.D[.N]).
_uc_read_tag() {
  local t=""
  [ -f "$1" ] || return 1
  IFS= read -r t < "$1" || [ -n "$t" ] || return 1
  [[ "$t" =~ $_UC_TAG_RE ]] || return 1
  printf '%s\n' "$t"
}

# uc_pending: print the waiting release, rc 1 when none (or the file is not a tag).
uc_pending() { _uc_read_tag "$(uc_file)"; }

# _uc_write <file> <line>: atomic one-line write.
_uc_write() {
  mkdir -p "$(dirname "$1")" && printf '%s\n' "$2" > "$1.tmp.$$" && mv -f "$1.tmp.$$" "$1" && return 0
  rm -f "$1.tmp.$$"
  log_warn "Could not write $1. Check free disk space."
  return 1
}

uc_set() { _uc_write "$(uc_file)" "$1"; }
uc_clear() { rm -f "$(uc_file)"; }

# _uc_session_ok: 0 when a systemd user manager answers (a desktop login, not sudo/ssh).
_uc_session_ok() {
  local out
  [ -n "${XDG_RUNTIME_DIR:-}" ] || return 1
  if out="$(systemctl --user is-system-running 2>&1)"; then return 0; fi
  case "$out" in degraded|starting|initializing) return 0 ;; esac
  return 1
}

# uc_notify <tag>: a desktop notification, once per release. Needs notify-send and the
# session bus; without them nothing is recorded, so the next weekly run tries again.
uc_notify() {
  local tag="$1"
  [ "$(_uc_read_tag "$(_uc_notified_file)" 2>/dev/null)" != "$tag" ] || return 0
  command -v notify-send >/dev/null 2>&1 || { log_info "Weekly update check: notify-send is not installed; no desktop notice."; return 0; }
  if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ] && [ -n "${XDG_RUNTIME_DIR:-}" ] && [ -S "$XDG_RUNTIME_DIR/bus" ]; then
    export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
  fi
  if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    log_info "Weekly update check: no desktop session to show the notice in; it is shown next time."
    return 0
  fi
  if run_logged notify-send --app-name="$XX_NAME" "$XX_PREFIX $tag is available — run: $XX_PREFIX update" \
      "Your settings are kept. Turn these notices off with: $XX_PREFIX update --notify off"; then
    _uc_write "$(_uc_notified_file)" "$tag" || return 0
  else
    log_info "Weekly update check: the desktop notice could not be shown; it is tried again next time."
  fi
}

# _uc_do_cmd / _uc_undo_cmd: the journaled pair. The undo also works with no desktop
# session (it then deletes the timer's enable link by hand).
_uc_do_cmd() { printf 'systemctl --user daemon-reload && systemctl --user enable --now %s' "$_UC_TIMER"; }
_uc_undo_cmd() {
  printf 'systemctl --user disable --now %s || rm -f %q' "$_UC_TIMER" "$(_uc_unit_dir)/timers.target.wants/$_UC_TIMER"
}

# uc_on: write the two units and switch the timer on (journaled). Without a desktop
# session the files are written and a note says how to switch it on. rc 1 only when a
# file could not be written.
uc_on() {
  local u dir
  dir="$(_uc_unit_dir)"
  # shellcheck disable=SC2034  # read by template_render (indirect expansion)
  XX_UPDATE_DISPATCH="$XX_REPO_DIR/bin/dispatch"
  for u in "${_UC_UNITS[@]}"; do
    if ! template_render "$(_tpl_dir)/systemd/$u.tmpl" "$dir/$u"; then
      log_warn "Could not write $dir/$u (see the message above)."
      return 1
    fi
  done
  if ! _uc_session_ok; then
    log_warn "The weekly update check could not be switched on now (no desktop session)."
    ui_note "To switch on the weekly update check (once, from your desktop session), run: $XX_PREFIX update --notify on"
    return 0
  fi
  # A row from an earlier switch-on whose timer was later switched off by hand: drop it first.
  if grep -qF "$_UC_TIMER" <<< "$(journal_list update)" && ! systemctl --user is-enabled "$_UC_TIMER" >/dev/null 2>&1; then
    journal_cmd_uninstall update "$(_uc_do_cmd)" || return 0
  fi
  journal_cmd update "$(_uc_do_cmd)" "$(_uc_undo_cmd)" \
    || ui_note "The weekly update check could not be switched on now. Try again with: $XX_PREFIX update --notify on"
  return 0
}

# uc_off: switch the timer off, delete the units, forget a waiting notice.
uc_off() {
  local u dir rc=0
  dir="$(_uc_unit_dir)"
  journal_cmd_uninstall update "$(_uc_do_cmd)" || rc=1
  if _uc_session_ok && [ -e "$dir/$_UC_TIMER" ]; then
    run_logged systemctl --user disable --now "$_UC_TIMER" || log_warn "Could not switch off $_UC_TIMER; it stops at your next login."
  fi
  rm -f "$dir/timers.target.wants/$_UC_TIMER"
  for u in "${_UC_UNITS[@]}"; do
    rm -f "$dir/$u" || { log_error "Could not delete $dir/$u. Delete it by hand."; rc=1; }
  done
  if _uc_session_ok; then
    run_logged systemctl --user daemon-reload || log_warn "systemctl --user daemon-reload failed; it is redone at your next login."
  fi
  uc_clear
  rm -f "$(_uc_notified_file)"
  return "$rc"
}

# uc_ensure: switch the weekly check on unless the user turned it off. Used by setup and
# after every update, so existing installs get it. Never fails the caller.
uc_ensure() {
  uc_enabled || return 0
  uc_on || ui_note "The weekly update check could not be set up (see: $XX_PREFIX log). Retry: $XX_PREFIX update --notify on"
  return 0
}

# uc_dispatch_note <cmd> <args…>: the one line before an interactive command while a
# release is waiting. Not without a terminal, under --yes, for update, or for doctor
# (doctor has its own line). XX_TEST_TTY=1 stands in for a terminal, only under bats.
uc_dispatch_note() {
  local cmd="$1" a tag
  shift
  case "$cmd" in update|doctor) return 0 ;; esac
  for a in "$@"; do [ "$a" != --yes ] || return 0; done
  if ! { [ -t 0 ] && [ -t 2 ]; } && ! { [ "${XX_TEST_TTY:-}" = 1 ] && [ -n "${BATS_TEST_FILENAME:-}" ]; }; then
    return 0
  fi
  uc_enabled || return 0
  tag="$(uc_pending 2>/dev/null)" || return 0
  printf '%s %s is available. Run: %s update   (your settings are kept)\n' "$XX_PREFIX" "$tag" "$XX_PREFIX" >&2
}
