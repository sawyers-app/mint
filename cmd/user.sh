# shellcheck shell=bash
# summary: Show or change your callsign, grid and name
# Sourced by bin/dispatch (amrron user).

_user_usage() {
  cat <<U
Usage: ${XX_PREFIX} user [--edit | --set-winlink-password | --set-amrronnet]
  (no options)             show your callsign, grid and name
  --edit                   change them
  --set-winlink-password   store your Winlink password
  --set-amrronnet          store AmRRONNet's Reticulum network name and passphrase
U
}

cmd_main() {
  if [ $# -gt 1 ]; then
    printf 'Unknown option: %s\n' "$*" >&2
    _user_usage >&2
    return 2
  fi
  case "${1:-}" in
    "")
      id_load
      if [ "${XX_CALL:-}" = "$XX_NOCALL" ]; then
        printf 'Callsign: %s (none yet: listen only)\n' "$XX_NOCALL"
      else
        printf 'Callsign: %s\n' "${XX_CALL:-(not set)}"
      fi
      printf 'Grid: %s\n' "${XX_GRID:-(not set)}"
      printf 'Name: %s\n' "${XX_NAME_OP:-(not set)}"
      ;;
    --edit)
      id_load
      local was="$XX_CALL"
      if ! id_prompt; then
        printf 'Nothing was saved. Run %s user --edit again when you are ready.\n' "$XX_PREFIX" >&2
        return 1
      fi
      id_save || return 1
      ui_ok "Saved your identity."
      if declare -F template_render_all >/dev/null; then
        template_render_all || return 1
      fi
      id_notes "$XX_CALL" "$XX_GRID"
      id_winlink_hint "$was" "$XX_CALL"
      ;;
    --set-winlink-password)
      secret_set winlink || return 1
      ui_ok "Saved your Winlink password."
      # Pat reads it from its own config.json (secure_login_password).
      if declare -F template_render_all >/dev/null && ! template_render_all; then
        ui_fail "Your Winlink password is saved, but Pat's settings could not be updated with it (see the message above). Fix that, then run: $XX_PREFIX user --set-winlink-password"
        return 1
      fi
      ;;
    --set-amrronnet)
      # reticulum_set_amrronnet lives with the Reticulum app in the catalog (apps.sh).
      if ! declare -F reticulum_set_amrronnet >/dev/null; then
        ui_fail "The app list (apps.sh) is missing, so AmRRONNet cannot be set. Re-run the installer to restore it."
        return 1
      fi
      reticulum_set_amrronnet
      ;;
    -h|--help) _user_usage ;;
    *)
      printf 'Unknown option: %s\n' "$1" >&2
      _user_usage >&2
      return 2
      ;;
  esac
}
