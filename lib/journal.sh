# shellcheck shell=bash
# Undoable journal of every system change outside $HOME.
# $XX_STATE_DIR/journal.tsv, columns: epoch scope action arg1 arg2 (tab-separated,
# no field empty, none may contain a tab or newline).
#   file   arg1=dest        arg2=backup path, or "-" if dest did not exist before us
#   group  arg1=group       arg2=user we added (only journaled if they were not already in it)
#   cmd    arg1=do-command  arg2=undo-command (run with bash -c)
# Requires xx_paths_init and log_init (lib/core.sh); system commands go through run_logged.

_journal_file() { printf '%s/journal.tsv\n' "$XX_STATE_DIR"; }

# _journal_check <arg>...: reject empty, tab, or newline fields.
_journal_check() {
  local a
  for a in "$@"; do
    case "$a" in
      '') log_error "Journal: an empty value was given. Pass a real value (this is a bug in the installer)."; return 2 ;;
      *[$'\t\n']*) log_error "Journal: a value contains a tab or newline: '${a//[$'\t\n']/ }'. Remove it and retry."; return 2 ;;
    esac
  done
}

_journal_check_scope() {
  case "${1:-}" in
    radio|harden|install|vara|gps|hyper|update) return 0 ;;
    *) log_error "Journal: unknown scope '${1:-}'. Use radio, harden, install, vara, gps, hyper, or update."; return 2 ;;
  esac
}

# _journal_has <scope> <action> <arg1> [arg2]: 0 if a matching row exists.
# Values go through ENVIRON, because awk -v would interpret backslash escapes.
_journal_has() {
  local f
  f="$(_journal_file)"
  [ -f "$f" ] || return 1
  XX_J_S="$1" XX_J_A="$2" XX_J_A1="$3" XX_J_A2="${4-}" XX_J_N="$#" awk -F'\t' '
    $2 == ENVIRON["XX_J_S"] && $3 == ENVIRON["XX_J_A"] && $4 == ENVIRON["XX_J_A1"] \
      && (ENVIRON["XX_J_N"] < 4 || $5 == ENVIRON["XX_J_A2"]) { found = 1; exit }
    END { exit !found }' "$f"
}

# _journal_file_owner <dest>: print the scope that already journaled a file row for dest.
_journal_file_owner() {
  local f
  f="$(_journal_file)"
  [ -f "$f" ] || return 0
  XX_J_A1="$1" awk -F'\t' '$3 == "file" && $4 == ENVIRON["XX_J_A1"] { print $2; exit }' "$f"
}

# _journal_append <scope> <action> <arg1> <arg2>: append a row; the row is left in _JOURNAL_LAST.
_journal_append() {
  if [ -z "${_JOURNAL_MARKED:-}" ]; then
    _JOURNAL_MARKED=1
    log_mark_latest
  fi
  _JOURNAL_LAST="$(printf '%s\t%s\t%s\t%s\t%s' "$(date +%s)" "$1" "$2" "$3" "$4")"
  printf '%s\n' "$_JOURNAL_LAST" >> "$(_journal_file)"
}

# _journal_remove_line <full line>: drop the first row equal to the line, atomically.
_journal_remove_line() {
  local f tmp
  f="$(_journal_file)"
  tmp="$f.tmp.$$"
  XX_J_LINE="$1" awk '!done && $0 == ENVIRON["XX_J_LINE"] { done = 1; next } { print }' "$f" > "$tmp" \
    || { rm -f "$tmp"; log_error "Could not rewrite the journal. Check free disk space and retry."; return 1; }
  mv -f "$tmp" "$f" || { rm -f "$tmp"; log_error "Could not update the journal. Check free disk space and retry."; return 1; }
}

# journal_file_install <scope> <src> <dest> [mode]
# Backs up an existing dest (first time only), installs src over it with sudo.
journal_file_install() {
  local scope="${1:-}" src="${2:-}" dest="${3:-}" mode="${4:-0644}" backup="-" bdir owner
  _journal_check_scope "$scope" || return 2
  _journal_check "$src" "$dest" "$mode" || return 2
  [ -f "$src" ] || { log_error "Journal: source file '$src' does not exist. Check the installer files are complete."; return 1; }
  owner="$(_journal_file_owner "$dest")"
  if [ -n "$owner" ] && [ "$owner" != "$scope" ]; then
    log_error "$dest is already managed by the '$owner' changes. Undo those first (or choose a different file), then retry."
    return 1
  fi
  if [ -z "$owner" ]; then
    if sudo test -e "$dest"; then
      bdir="$XX_STATE_DIR/backup/$scope"
      mkdir -p "$bdir"
      backup="$bdir/$(printf '%s' "$dest" | cksum | cut -d' ' -f1)-$(basename "$dest")"
      run_logged sudo cp -p "$dest" "$backup" || { log_error "Could not back up $dest. Free some disk space or check sudo, then retry."; return 1; }
    fi
    # Journal first: a crash mid-install must never leave an unjournaled change.
    _journal_append "$scope" file "$dest" "$backup"
    if ! run_logged sudo install -D -m "$mode" "$src" "$dest"; then
      _journal_remove_line "$_JOURNAL_LAST"
      log_error "Could not install $dest. Check sudo works ('sudo -v') and retry."
      return 1
    fi
  else
    run_logged sudo install -D -m "$mode" "$src" "$dest" || { log_error "Could not update $dest. Check sudo works ('sudo -v') and retry."; return 1; }
  fi
}

# _journal_in_group_db <user> <group>: 0 if getent lists user as a member of group.
_journal_in_group_db() {
  local line
  line="$(getent group "$2")" || return 1
  grep -qx -- "$1" <<< "$(printf '%s\n' "${line##*:}" | tr ',' '\n')"
}

# journal_group_add <scope> <group>: add the current user to a group.
# Journaled only when we actually add them, so undo never removes a pre-existing membership.
journal_group_add() {
  local scope="${1:-}" group="${2:-}" user
  _journal_check_scope "$scope" || return 2
  _journal_check "$group" || return 2
  user="${USER:-$(id -un)}"
  _journal_check "$user" || return 2
  _journal_has "$scope" group "$group" "$user" && return 0
  # Session groups (id) miss memberships added but not yet active; check the group database too.
  if grep -qx -- "$group" <<< "$(id -nG "$user" | tr ' ' '\n')" || _journal_in_group_db "$user" "$group"; then
    log_info "$user is already in group $group; nothing to journal."
    return 0
  fi
  run_logged sudo usermod -aG "$group" "$user" || { log_error "Could not add $user to group $group. Run 'sudo usermod -aG $group $user' yourself and retry."; return 1; }
  _journal_append "$scope" group "$group" "$user"
}

# journal_apt_source <scope> <name> <sources-file> <keyring>
# Installs the .sources file and keyring through journal_file_install, so each
# is backed up if it pre-existed and removed/restored on undo.
journal_apt_source() {
  local scope="${1:-}" name="${2:-}" sources="${3:-}" keyring="${4:-}" apt="${XX_APT_DIR:-/etc/apt}"
  _journal_check_scope "$scope" || return 2
  _journal_check "$name" "$sources" "$keyring" || return 2
  case "$name" in */*) log_error "Journal: apt source name '$name' must not contain '/'."; return 2 ;; esac
  journal_file_install "$scope" "$keyring" "$apt/keyrings/$name.gpg" 0644 || return 1
  journal_file_install "$scope" "$sources" "$apt/sources.list.d/$name.sources" 0644
}

# journal_cmd <scope> <do-cmd> <undo-cmd>: run do-cmd (bash -c), journal undo-cmd.
# The same pair is never run or journaled twice.
journal_cmd() {
  local scope="${1:-}" do_cmd="${2:-}" undo_cmd="${3:-}"
  _journal_check_scope "$scope" || return 2
  _journal_check "$do_cmd" "$undo_cmd" || return 2
  _journal_has "$scope" cmd "$do_cmd" "$undo_cmd" && return 0
  run_logged bash -c "$do_cmd" < /dev/null || { log_error "Command failed: $do_cmd. See the log (latest.log) for details, fix the cause, and retry."; return 1; }
  _journal_append "$scope" cmd "$do_cmd" "$undo_cmd"
}

# journal_file_uninstall <scope> <dest>: undo one journal_file_install: restore the
# backup (or delete the file if it did not exist before us) and drop the row.
# A file we never installed is left alone (rc 0).
journal_file_uninstall() {
  local scope="${1:-}" dest="${2:-}" f line a1 a2
  _journal_check_scope "$scope" || return 2
  _journal_check "$dest" || return 2
  f="$(_journal_file)"
  line=""
  if [ -f "$f" ]; then
    line="$(XX_J_S="$scope" XX_J_A1="$dest" awk -F'\t' '$2 == ENVIRON["XX_J_S"] && $3 == "file" && $4 == ENVIRON["XX_J_A1"] { print; exit }' "$f")" \
      || { log_error "Could not read the journal. Retry."; return 1; }
  fi
  if [ -z "$line" ]; then
    log_info "$dest was not installed by us; leaving it alone."
    return 0
  fi
  IFS=$'\t' read -r _ _ _ a1 a2 <<< "$line"
  _journal_undo_one file "$a1" "$a2" < /dev/null \
    || { log_error "Could not restore $dest. Fix the problem (see latest.log) and retry."; return 1; }
  _journal_remove_line "$line"
}

# journal_cmd_uninstall <scope> <do-cmd>: undo one journal_cmd row (the first of that scope
# with that do-cmd): run its undo-cmd, then drop the row. No such row: nothing to do (rc 0).
# A failing undo keeps the row (rc 1), so it can be retried.
journal_cmd_uninstall() {
  local scope="${1:-}" do_cmd="${2:-}" f line a1 a2
  _journal_check_scope "$scope" || return 2
  _journal_check "$do_cmd" || return 2
  f="$(_journal_file)"
  [ -f "$f" ] || return 0
  line="$(XX_J_S="$scope" XX_J_A1="$do_cmd" awk -F'\t' '$2 == ENVIRON["XX_J_S"] && $3 == "cmd" && $4 == ENVIRON["XX_J_A1"] { print; exit }' "$f")" \
    || { log_error "Could not read the journal. Retry."; return 1; }
  [ -n "$line" ] || return 0
  IFS=$'\t' read -r _ _ _ a1 a2 <<< "$line"
  _journal_undo_one cmd "$a1" "$a2" < /dev/null \
    || { log_error "Could not undo: $a1. Fix the problem (see latest.log) and retry."; return 1; }
  _journal_remove_line "$line"
}

# journal_list [scope]: print matching rows (raw TSV).
journal_list() {
  local f
  f="$(_journal_file)"
  [ -f "$f" ] || return 0
  if [ -n "${1:-}" ]; then
    awk -F'\t' -v s="$1" '$2 == s' "$f"
  else
    cat "$f"
  fi
}

# _journal_undo_one <action> <arg1> <arg2>
_journal_undo_one() {
  case "$1" in
    file)
      if [ "$3" = "-" ]; then
        run_logged sudo rm -f "$2"
      else
        [ -f "$3" ] || { log_error "Backup $3 is missing, so $2 cannot be restored. Restore it by hand if you have another copy."; return 1; }
        run_logged sudo cp -p "$3" "$2" && run_logged rm -f "$3"
      fi
      ;;
    group)
      if ! run_logged sudo gpasswd -d "$3" "$2"; then
        # Already out of the group (removed by hand) counts as undone.
        _journal_in_group_db "$3" "$2" && return 1
        log_info "$3 is not in group $2; treating the undo as done."
      fi
      ;;
    cmd) run_logged bash -c "$3" ;;
    *) log_error "Journal: unknown action '$1' in journal.tsv."; return 1 ;;
  esac
}

# journal_undo <scope>: replay the scope's rows newest-first; each row is removed
# only after its undo succeeds. A failing step stops the run (rc 1) and leaves it
# and all older rows in place, so the undo can simply be run again. Other scopes
# are never touched. The list is read on fd 3 and every undo gets no stdin, so an undo
# command that reads its stdin (rabbitmq-plugins, apt-get's maintainer scripts, ssh) cannot
# swallow the rest of the list.
journal_undo() {
  local scope="${1:-}" f snap line action a1 a2 rc=0
  _journal_check_scope "$scope" || return 2
  f="$(_journal_file)"
  [ -f "$f" ] || return 0
  snap="$f.undo.$$"
  awk -F'\t' -v s="$scope" '$2 == s { a[n++] = $0 } END { for (i = n - 1; i >= 0; i--) print a[i] }' "$f" > "$snap" \
    || { rm -f "$snap"; log_error "Could not read the journal. Check free disk space and retry."; return 1; }
  while IFS= read -r line <&3; do
    IFS=$'\t' read -r _ _ action a1 a2 <<< "$line"
    if ! _journal_undo_one "$action" "$a1" "$a2" < /dev/null; then
      log_error "Undo stopped at: $action $a1. Fix the problem (see latest.log) and run the undo again; remaining steps are kept."
      rc=1
      break
    fi
    _journal_remove_line "$line"
  done 3< "$snap"
  rm -f "$snap"
  return "$rc"
}
