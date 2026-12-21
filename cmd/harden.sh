# shellcheck shell=bash
# summary: Turn on optional security settings (firewall, Wi-Fi address privacy, SSH login protection, Lynis, OpenSnitch)
# Sourced by bin/dispatch (rngr harden); defines cmd_main.

_harden_usage() {
  cat <<U
Usage: ${XX_PREFIX} harden [--undo]
  (no options)   choose optional security settings; nothing is changed until you pick something
  --undo         undo every hardening change this installer made
U
}

cmd_main() {
  case "${1:-}" in
    "") [ $# -eq 0 ] || { _harden_usage >&2; return 2; }; harden_menu ;;
    -h|--help) _harden_usage; return 0 ;;
    --undo) [ $# -eq 1 ] || { _harden_usage >&2; return 2; }; harden_undo ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; _harden_usage >&2; return 2 ;;
  esac
}
