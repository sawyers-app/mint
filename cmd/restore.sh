# shellcheck shell=bash
# summary: Put settings back from a file made by backup
# Sourced by bin/dispatch (amrron restore); defines cmd_main. The work is in lib/backup.sh.

# shellcheck source=lib/backup.sh
source "$XX_REPO_DIR/lib/backup.sh"

_restore_usage() {
  cat <<U
Usage: ${XX_PREFIX} restore [--yes] <backup file>
  Puts back the settings saved by '${XX_PREFIX} backup'. It first lists the files it will
  replace and asks; those files are saved to a safety copy before anything changes.
  --yes   do not ask (for scripts)
U
}

cmd_main() {
  local yes=0 file=""
  while [ $# -gt 0 ]; do
    case "$1" in
      -h|--help) _restore_usage; return 0 ;;
      --yes) yes=1 ;;
      -*) printf 'Unknown option: %s\n' "$1" >&2; _restore_usage >&2; return 2 ;;
      *)
        [ -z "$file" ] || { printf 'Error: give one backup file only.\n' >&2; _restore_usage >&2; return 2; }
        file="$1" ;;
    esac
    shift
  done
  [ -n "$file" ] || { printf 'Error: which backup file? For example: %s restore ~/%s-backup-20261218-120000.tar.gz\n' "$XX_PREFIX" "$XX_NAME" >&2; _restore_usage >&2; return 2; }
  backup_restore "$file" "$yes" || return $?
  # Re-apply identity, radio and the stored Winlink password to the installed apps, so the
  # restored settings and Pat's password (blanked in a backup made without secrets) agree.
  if declare -F template_render_all >/dev/null; then template_render_all || return 1; fi
}
