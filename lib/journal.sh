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
    radio|harden|install|vara) return 0 ;;
    *) log_error "Journal: unknown scope '${1:-}'. Use radio, harden, install, or vara."; return 2 ;;
  esac
}

# _journal_has <scope> <action> <arg1> [arg2]: 0 if a matching row exists.
_journal_has() {
  local f
  f="$(_journal_file)"
  [ -f "$f" ] || return 1
  awk -F'\t' -v s="$1" -v a="$2" -v a1="$3" -v a2="${4-}" -v chk2="$#" '
    $2 == s && $3 == a && $4 == a1 && (chk2 < 4 || $5 == a2) { found = 1; exit }
    END { exit !found }' "$f"
}

# _journal_append <scope> <action> <arg1> <arg2>
_journal_append() {
  printf '%s\t%s\t%s\t%s\t%s\n' "$(date +%s)" "$1" "$2" "$3" "$4" >> "$(_journal_file)"
}

# _journal_remove_line <full line>: drop the first row equal to the line, atomically.
_journal_remove_line() {
  local f tmp
  f="$(_journal_file)"
  tmp="$f.tmp.$$"
  awk -v line="$1" '!done && $0 == line { done = 1; next } { print }' "$f" > "$tmp"
  mv -f "$tmp" "$f"
}

# journal_file_install <scope> <src> <dest> [mode]
# Backs up an existing dest (first time only), installs src over it with sudo.
journal_file_install() {
  local scope="${1:-}" src="${2:-}" dest="${3:-}" mode="${4:-0644}" backup="-" bdir
  _journal_check_scope "$scope" || return 2
  _journal_check "$src" "$dest" "$mode" || return 2
  [ -f "$src" ] || { log_error "Journal: source file '$src' does not exist. Check the installer files are complete."; return 1; }
  if ! _journal_has "$scope" file "$dest"; then
    if sudo test -e "$dest"; then
      bdir="$XX_STATE_DIR/backup/$scope"
      mkdir -p "$bdir"
      backup="$bdir/$(printf '%s' "$dest" | cksum | cut -d' ' -f1)-$(basename "$dest")"
      run_logged sudo cp -p "$dest" "$backup" || { log_error "Could not back up $dest. Free some disk space or check sudo, then retry."; return 1; }
    fi
    run_logged sudo install -D -m "$mode" "$src" "$dest" || { log_error "Could not install $dest. Check sudo works ('sudo -v') and retry."; return 1; }
    _journal_append "$scope" file "$dest" "$backup"
  else
    run_logged sudo install -D -m "$mode" "$src" "$dest" || { log_error "Could not update $dest. Check sudo works ('sudo -v') and retry."; return 1; }
  fi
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
  if id -nG "$user" | tr ' ' '\n' | grep -qx -- "$group"; then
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
  run_logged bash -c "$do_cmd" || { log_error "Command failed: $do_cmd. See the log (latest.log) for details, fix the cause, and retry."; return 1; }
  _journal_append "$scope" cmd "$do_cmd" "$undo_cmd"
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
    group) run_logged sudo gpasswd -d "$3" "$2" ;;
    cmd) run_logged bash -c "$3" ;;
    *) log_error "Journal: unknown action '$1' in journal.tsv."; return 1 ;;
  esac
}

# journal_undo <scope>: replay the scope's rows newest-first; each row is removed
# only after its undo succeeds. A failing step stops the run (rc 1) and leaves it
# and all older rows in place, so the undo can simply be run again. Other scopes
# are never touched.
journal_undo() {
  local scope="${1:-}" f snap line action a1 a2 rc=0
  _journal_check_scope "$scope" || return 2
  f="$(_journal_file)"
  [ -f "$f" ] || return 0
  snap="$f.undo.$$"
  awk -F'\t' -v s="$scope" '$2 == s { a[n++] = $0 } END { for (i = n - 1; i >= 0; i--) print a[i] }' "$f" > "$snap"
  while IFS= read -r line; do
    IFS=$'\t' read -r _ _ action a1 a2 <<< "$line"
    if ! _journal_undo_one "$action" "$a1" "$a2"; then
      log_error "Undo stopped at: $action $a1. Fix the problem (see latest.log) and run the undo again; remaining steps are kept."
      rc=1
      break
    fi
    _journal_remove_line "$line"
  done < "$snap"
  rm -f "$snap"
  return "$rc"
}
