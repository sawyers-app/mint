# shellcheck shell=bash
# Preflight: checks run before anything is installed. Sourced, never executed.
# Each check is pf_<name>: returns 0 (pass), 1 (blocking), 2 (warning only);
# on non-zero it sets PF_MSG (plain-English problem) and PF_FIX (what to do).
# Needs lib/core.sh and lib/ui.sh.
#
# Test overrides: XX_DF_GB (free GB in $HOME), XX_ON_BATTERY (1/0),
# XX_DPKG_UPDATES_DIR (default /var/lib/dpkg/updates).

PF_MSG=""
PF_FIX=""
PF_REPAIRABLE=0

_pf_reset() { PF_MSG=""; PF_FIX=""; }

pf_os() {
  _pf_reset
  os_is_supported && return 0
  PF_MSG="This computer is not running Linux Mint 22, which is the only version this installer is tested on."
  PF_FIX="Install Linux Mint 22 (https://linuxmint.com), or re-run with --force at your own risk."
  return 1
}

pf_arch() {
  _pf_reset
  arch_is_amd64 && return 0
  PF_MSG="This installer only supports 64-bit Intel/AMD computers (amd64); this one is $(uname -m)."
  PF_FIX="Run it on an amd64 computer. ARM machines such as the Raspberry Pi are not supported yet."
  return 1
}

pf_not_root() {
  _pf_reset
  [ "$(id -u)" != 0 ] && return 0
  PF_MSG="You are logged in as the administrator (root). The installer must run as your normal user so your files end up in your own home folder."
  PF_FIX="Log in as your normal user and run the installer again. It asks for your password only when it needs it."
  return 1
}

pf_sudo() {
  _pf_reset
  printf 'Some steps install system software, so your password is needed.\n'
  sudo -v && return 0
  PF_MSG="Your password was not accepted, or this user is not allowed to use sudo (administrator rights)."
  PF_FIX="Try again and type your login password carefully. If it keeps failing, ask the computer's owner to add you to the 'sudo' group."
  return 1
}

pf_internet() {
  _pf_reset
  local rc=0
  curl -sI --max-time 10 https://github.com >/dev/null || rc=$?
  [ "$rc" = 0 ] && return 0
  PF_FIX="Check your Wi-Fi or network cable and open a web page to confirm it works, then run the installer again."
  case "$rc" in
    28) PF_MSG="github.com did not answer within 10 seconds. Your connection may be very slow or down." ;;
    6) PF_MSG="Could not look up github.com, so there is no working internet (or DNS) connection." ;;
    7) PF_MSG="Could not connect to github.com. Your network may be blocking it." ;;
    35|51|58|59|60|77|83)
      PF_MSG="Reached the network but could not make a secure connection to github.com (curl error $rc)."
      PF_FIX="If you are on public Wi-Fi, open a web page and finish the Wi-Fi login (captive portal) first; also check the computer's date and time. Then run the installer again." ;;
    *) PF_MSG="Could not reach github.com (curl error $rc)." ;;
  esac
  return 1
}

# Free GB (rounded down) in $HOME; prints the number.
_pf_free_gb() {
  if [ -n "${XX_DF_GB:-}" ]; then
    printf '%s\n' "$XX_DF_GB"
    return 0
  fi
  local kb
  kb="$(df -Pk "$HOME" | awk 'NR==2 {print $4}')" || return 1
  case "$kb" in ''|*[!0-9]*) return 1 ;; esac
  printf '%s\n' "$((kb / 1048576))"
}

pf_disk() {
  _pf_reset
  local gb
  if ! gb="$(_pf_free_gb)"; then
    PF_MSG="Could not measure the free disk space in your home folder."
    PF_FIX="Run 'df -h ~' to check it by hand. You need at least 15 GB free (25 GB is comfortable)."
    return 1
  fi
  if [ "$gb" -lt 15 ]; then
    PF_MSG="Only $gb GB free in your home folder; at least 15 GB is needed."
    PF_FIX="Free up space (empty the Trash, remove large downloads), then run the installer again."
    return 1
  fi
  if [ "$gb" -lt 25 ]; then
    PF_MSG="$gb GB free in your home folder. That is enough for the basics, but installing everything wants 25 GB."
    PF_FIX="Free up some space if you plan to install every app."
    return 2
  fi
  return 0
}

# Sets PF_REPAIRABLE=1 only when an interrupted install was actually detected.
pf_dpkg_state() {
  _pf_reset
  PF_REPAIRABLE=0
  local audit updates="${XX_DPKG_UPDATES_DIR:-/var/lib/dpkg/updates}" broken=0 err="" errf
  errf="$(mktemp)" || { PF_MSG="Could not create a temporary file."; PF_FIX="Check that /tmp is writable and has space."; return 1; }
  if ! audit="$(dpkg --audit 2>"$errf")"; then
    err="$(cat "$errf")"
    rm -f "$errf"
    PF_MSG="Could not check the package system: ${err:-dpkg --audit failed}"
    PF_FIX="Run 'dpkg --audit' in a terminal to see the error, fix it, then run this again."
    return 1
  fi
  rm -f "$errf"
  [ -z "$audit" ] || broken=1
  if [ -d "$updates" ] && [ -n "$(ls -A "$updates")" ]; then broken=1; fi
  [ "$broken" = 0 ] && return 0
  PF_MSG="A previous software install was interrupted and left the package system half-finished."
  PF_FIX="sudo dpkg --configure -a"
  PF_REPAIRABLE=1
  return 1
}

# Needs sudo already cached (pf_sudo runs first): root-owned lock holders are
# invisible to a normal user's fuser.
pf_apt_lock() {
  _pf_reset
  local f pids pid name rc errf
  if ! command -v fuser >/dev/null 2>&1; then
    PF_MSG="The 'fuser' tool is missing, so the installer cannot tell whether another install is running."
    PF_FIX="sudo apt install psmisc"
    return 1
  fi
  errf="${XX_LOG_FILE:-/dev/null}"
  for f in /var/lib/dpkg/lock-frontend /var/lib/dpkg/lock; do
    rc=0
    pids="$(sudo fuser "$f" 2>>"$errf")" || rc=$?
    case "$rc" in
      0) ;;
      1) continue ;;
      127)
        PF_MSG="The 'fuser' tool is missing, so the installer cannot tell whether another install is running."
        PF_FIX="sudo apt install psmisc"
        return 1 ;;
      *)
        log_error "fuser $f exited $rc"
        PF_MSG="Could not check whether another program is using the package lock (fuser error $rc)."
        PF_FIX="Run 'sudo fuser $f' in a terminal to see the error. Details are in ${XX_LOG_FILE:-the log}."
        return 1 ;;
    esac
    read -r pid _ <<< "$pids"
    pid="${pid//[!0-9]/}"
    name=""
    if [ -n "$pid" ]; then name="$(ps -o comm= -p "$pid" 2>/dev/null)" || name=""; fi
    PF_MSG="Another program (${name:-unknown}${pid:+, process $pid}) is installing or updating software right now."
    PF_FIX="Wait for Update Manager (or the other installer) to finish, then run this again. Do not delete lock files."
    return 1
  done
  return 0
}

_pf_on_battery() {
  if [ -n "${XX_ON_BATTERY:-}" ]; then
    [ "$XX_ON_BATTERY" = 1 ]
    return
  fi
  local d
  for d in "${XX_POWER_SUPPLY_DIR:-/sys/class/power_supply}"/*/; do
    [ -r "${d}type" ] || continue
    [ -r "${d}status" ] || continue
    [ "$(cat "${d}type")" = Battery ] || continue
    # Skip peripherals (wireless mouse, keyboard...): scope is "Device".
    if [ -r "${d}scope" ] && [ "$(cat "${d}scope")" = Device ]; then continue; fi
    if [ "$(cat "${d}status")" = Discharging ]; then return 0; fi
  done
  return 1
}

pf_battery() {
  _pf_reset
  _pf_on_battery || return 0
  PF_MSG="This computer is running on battery. Installing can take a long time."
  PF_FIX="Plug in the charger before you continue."
  return 2
}

pf_wayland() {
  _pf_reset
  [ "${XDG_SESSION_TYPE:-}" = wayland ] || return 0
  PF_MSG="You are using a Wayland desktop session; a few radio apps work best under X11."
  PF_FIX="Optional: log out, click the gear next to your name on the login screen, and choose an X11 session."
  return 2
}

# Plain-English name of a passing check.
_pf_label() {
  case "$1" in
    os) printf 'Linux Mint 22' ;;
    arch) printf '64-bit computer' ;;
    not_root) printf 'Running as your normal user' ;;
    sudo) printf 'Administrator password accepted' ;;
    internet) printf 'Internet connection works' ;;
    disk) printf 'Enough free disk space' ;;
    dpkg_state) printf 'Package system is healthy' ;;
    apt_lock) printf 'No other install is running' ;;
    battery) printf 'Running on mains power' ;;
    wayland) printf 'Desktop session is X11' ;;
    *) printf '%s' "$1" ;;
  esac
}

# Offer the interrupted-dpkg repair. 0 = fixed, 1 = not fixed (declined or failed).
_pf_repair_dpkg() {
  if [ "${XX_YES:-}" = 1 ]; then
    ui_note "Not repairing automatically. Run this yourself, then start again: sudo dpkg --configure -a"
    return 1
  fi
  ui_confirm "Run 'sudo dpkg --configure -a' now to repair it?" || return 1
  if ! run_logged sudo LC_ALL=C dpkg --configure -a; then
    PF_MSG="The repair command failed. Details are in $XX_LOG_FILE"
    return 1
  fi
  if pf_dpkg_state; then
    ui_ok "Package system repaired."
    return 0
  fi
  PF_MSG="The package system is still not healthy after running the repair. Details are in $XX_LOG_FILE"
  PF_FIX="Open the log to see why, then try 'sudo dpkg --configure -a' in a terminal or ask for help."
  return 1
}

# preflight_run [--force] [--remove]: run every check, print one line each and a
# verdict. --force downgrades the OS check to a warning; --remove (only removing apps)
# skips the internet and disk-space checks. Returns 0 when nothing blocking failed.
preflight_run() {
  local force=0 removing=0 check name rc blocked=0 warned=0 repaired lock_held=0 what=install
  local checks="os arch not_root sudo internet disk apt_lock dpkg_state battery wayland"
  while [ $# -gt 0 ]; do
    case "$1" in
      --force) force=1 ;;
      --remove) removing=1 ;;
      *) ui_fail "Unknown option '$1' for the preflight checks. The options are --force and --remove."; return 2 ;;
    esac
    shift
  done
  if [ "$removing" = 1 ]; then
    checks="os arch not_root sudo apt_lock dpkg_state battery wayland"
    what=remove
  fi
  for name in $checks; do
    check="pf_$name"
    rc=0
    "$check" || rc=$?
    [ "$name" != apt_lock ] || [ "$rc" = 0 ] || lock_held=1
    if [ "$rc" = 1 ] && [ "$name" = dpkg_state ] && [ "$PF_REPAIRABLE" = 1 ] && [ "$lock_held" = 0 ]; then
      repaired=0
      _pf_repair_dpkg && repaired=1
      [ "$repaired" = 1 ] && rc=0
    fi
    if [ "$rc" = 1 ] && [ "$name" = os ] && [ "$force" = 1 ]; then
      ui_note "Warning: $PF_MSG Continuing because you used --force; things may not work."
      warned=$((warned + 1))
      continue
    fi
    case "$rc" in
      0) ui_ok "$(_pf_label "$name")" ;;
      2) ui_note "$PF_MSG Fix: $PF_FIX"; warned=$((warned + 1)) ;;
      *)
        ui_fail "$PF_MSG"
        printf '    Fix: %s\n' "$PF_FIX" >&2
        log_error "preflight $name failed: $PF_MSG"
        blocked=$((blocked + 1)) ;;
    esac
  done
  if [ "$blocked" -gt 0 ]; then
    ui_fail "Not ready: $blocked problem(s) must be fixed first (see above)."
    return 1
  fi
  if [ "$warned" -gt 0 ]; then
    ui_ok "Ready to $what, with $warned warning(s)."
  else
    ui_ok "All checks passed. Ready to $what."
  fi
  return 0
}
