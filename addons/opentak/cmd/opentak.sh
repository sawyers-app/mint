# shellcheck shell=bash
# summary: OpenTAK Server: show its login, open its firewall ports, plain ports on/off
# amrron opentak: sourced by bin/dispatch, which has loaded the catalog with this add-on's
# catalog.sh (where the OpenTAK Server install lives). Passwords are printed on your screen
# only, never logged.

_opentak_usage() {
  cat <<U
Usage: ${XX_PREFIX} opentak <password | firewall | plain on | plain off>
  password    show the web page login (administrator) and the passwords made at install
  firewall    open OpenTAK Server's ports to your local network only (the firewall must be on)
  plain on    also let old TAK apps that cannot use certificates connect: plain TAK on port
              8088 and the Marti API on 8080. These are unencrypted and have no login. Asks first;
              needs the firewall on ('${XX_PREFIX} harden'), which keeps them to your local network.
  plain off   switch those plain ports off again (the default)
U
}

# _opentak_ready: 0 when OpenTAK Server's install finished; else says how to install it.
_opentak_ready() {
  _ots_paths
  [ -s "$_OTS_DONE" ] && return 0
  ui_fail "OpenTAK Server is not installed, or its install did not finish. Fix: run $XX_PREFIX setup --only opentakserver"
  return 1
}

_opentak_password() {
  local admin ca
  _opentak_ready || return 1
  if ! admin="$(secret_get opentakserver_admin 2>/dev/null)"; then
    ui_fail "No web page password was saved for OpenTAK Server. Fix: run $XX_PREFIX setup --reinstall --only opentakserver (it makes one when none is saved)."
    return 1
  fi
  printf 'OpenTAK Server web page: https://localhost (from another device: https://<this computer'"'"'s address>)\n'
  printf '  Login:    administrator\n'
  printf '  Password: %s\n' "$admin"
  printf '  (If you changed it on the web page since, your new one is the one that works.)\n'
  if ca="$(secret_get opentakserver_ca 2>/dev/null)"; then
    printf 'Certificate password (for the .p12 certificate files OpenTAK Server makes): %s\n' "$ca"
  fi
}

_opentak_firewall() {
  _opentak_ready || return 1
  _ots_firewall || return 1
  if [ "$_OTS_FW" != open ]; then
    ui_fail "The firewall is not on (or lets every incoming connection in), so no rules were added. Fix: $(_ots_fw_fix)."
    return 1
  fi
  ui_ok "OpenTAK Server's firewall rules are in place."
}

_opentak_plain_on() {
  _opentak_ready || return 1
  if [ -s "$_OTS_PLAIN_REC" ]; then
    ui_ok "The plain ports (8080, 8088) are already on. Switch them off with: $XX_PREFIX opentak plain off"
    return 0
  fi
  # Like Pat's LAN page: a no-login port is only opened behind a firewall that refuses
  # incoming connections by default (then the rules let in your local network only).
  if ! harden_fw_default_deny; then
    ui_fail "The firewall is not on (or lets every incoming connection in), so the plain ports would be open to every network this computer joins (a café or hotel Wi-Fi too). Nothing was changed. $(harden_fw_fix)"
    return 1
  fi
  printf '%s\n' "WARNING: the plain ports are unencrypted and have no login. Anyone on your network can read every position, chat and file sent through them, and send fake ones. Only switch them on for old TAK apps that cannot use certificates (port 8089 with enrollment is the safe way)."
  if [ "${XX_YES:-}" != 1 ] && ! ui_confirm "Switch on the plain ports 8080 and 8088?"; then
    ui_note "Nothing was changed."
    return 1
  fi
  _ots_plain_on || return 1
  ui_ok "Plain ports on: TAK on port 8088 (TCP, no SSL) and the Marti API on 8080. Switch them off with: $XX_PREFIX opentak plain off"
}

_opentak_plain_off() {
  _ots_paths
  if [ ! -s "$_OTS_PLAIN_REC" ]; then
    ui_ok "The plain ports (8080, 8088) are already off."
    return 0
  fi
  _ots_plain_off || return 1
  ui_ok "Plain ports off: only the encrypted ports with a login are open."
}

cmd_main() {
  # Help answers before anything else (bin/dispatch shows it before loading the catalog).
  case "${1:-}" in -h|--help) _opentak_usage; return 0 ;; esac
  if ! declare -F _ots_paths >/dev/null; then
    printf 'Internal error: the OpenTAK Server part of the catalog (addons/opentak/catalog.sh) is not loaded. Reinstall or update %s.\n' "$XX_NAME" >&2
    return 70
  fi
  case "${1:-}" in
    password|firewall)
      [ $# -eq 1 ] || { _opentak_usage >&2; return 2; }
      "_opentak_$1" ;;
    plain)
      [ $# -eq 2 ] || { _opentak_usage >&2; return 2; }
      case "$2" in
        on) _opentak_plain_on ;;
        off) _opentak_plain_off ;;
        *) printf 'Unknown choice: %s (use on or off)\n' "$2" >&2; _opentak_usage >&2; return 2 ;;
      esac ;;
    "") _opentak_usage >&2; return 2 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; _opentak_usage >&2; return 2 ;;
  esac
}
