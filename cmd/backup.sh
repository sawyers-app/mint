# shellcheck shell=bash
# summary: Save your station settings to one file you can restore later
# Sourced by bin/dispatch (amrron backup); defines cmd_main. The work is in lib/backup.sh.

# shellcheck source=lib/backup.sh
source "$XX_REPO_DIR/lib/backup.sh"

_backup_usage() {
  cat <<U
Usage: ${XX_PREFIX} backup [--output <file|folder>] [--with-secrets] [--with-gpg]
  Saves your ${XX_DISPLAY_NAME} settings and the radio apps' settings (fldigi, flrig, flmsg,
  JS8Call, WSJT-X, Pat and its mailbox, Dire Wolf, ARIM) into one file only you can read.
  --output <file|folder>  where to save it (default: ~/${XX_NAME}-backup-<date>.tar.gz;
                    a folder, such as a USB stick, gets that dated name inside it)
  --with-secrets    also save secrets: your passwords (Winlink), the VARA licence key
                    (VARA.ini, VARAFM.ini), Reticulum's identity and network passphrase,
                    and QtTermTCP's settings (they can hold host passwords).
                    Keep that file safe.
  --with-gpg        also save ~/.gnupg, which holds your PGP PRIVATE keys. Keep that file offline.
  SSH private keys are never saved. Restore with: ${XX_PREFIX} restore <file>
U
}

cmd_main() {
  local out="" secrets=0 gpg=0
  while [ $# -gt 0 ]; do
    case "$1" in
      -h|--help) _backup_usage; return 0 ;;
      --with-secrets) secrets=1 ;;
      --with-gpg) gpg=1 ;;
      --output)
        if [ $# -lt 2 ] || [ -z "$2" ]; then printf 'Error: --output needs a file name.\n' >&2; _backup_usage >&2; return 2; fi
        out="$2"; shift ;;
      *) printf 'Unknown option: %s\n' "$1" >&2; _backup_usage >&2; return 2 ;;
    esac
    shift
  done
  [ -n "$out" ] || out="$HOME/$(backup_default_name)"
  backup_create "$out" "$secrets" "$gpg"
}
