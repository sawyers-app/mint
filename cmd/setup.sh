# shellcheck shell=bash
# summary: Install radio apps: a guided menu, Easy Install, or apps by name
# Sourced by bin/dispatch (amrron setup); defines cmd_main.
#
# Flow: preflight checks → your callsign/grid (first run only) → the offer to bring
# Linux Mint up to date (first run; --upgrade) → the core apps
# (gum first, so the menus switch from plain text to gum) → the main menu, or
# straight to the job given by --easy / --only / --category / --remove.

_setup_usage() {
  cat <<U
Usage: ${XX_PREFIX} setup [options]
  (no options)          open the menu: Easy Install, pick apps, radio, hardening, status, update
  --easy                Easy Install: the recommended apps for every kind of station
  --only <id,id…>       install just these apps (plus anything they need)
  --category <name>     choose apps from one category (with --yes: install all of them)
  --remove <id,id…>     remove these apps
  --upgrade             bring Linux Mint up to date first (with Mint's own updater);
                        on its own, it only updates the system
  --yes                 ask no questions (VARA, radio setup and the system update are
                        skipped; add --upgrade to update)
  --force               keep going on a system this installer is not tested on
  --reinstall           install the chosen apps again even if they are already current
  --desktop-shortcuts   put shortcuts to your installed radio apps on the desktop (and
                        to the apps you install later)
Examples:
  ${XX_PREFIX} setup                      the guided menu (start here)
  ${XX_PREFIX} setup --only js8call,wsjtx
  ${XX_PREFIX} setup --upgrade            just bring Linux Mint up to date
U
}

_SETUP_REINSTALL=0
_SETUP_UPGRADE=0

_SETUP_MENU=(
  "Easy Install (Recommended) — the usual radio apps, all at once"
  "Pick categories — choose exactly which apps to install or remove"
  "Set up my radio — tell the apps which radio and cable you use"
  "Harden this system — optional firewall and privacy settings"
  "Status / Doctor — check that everything works"
  "Update — get the newest version of this installer and your apps"
  "Exit"
)

# Menu names of the categories (catdesc holds only the description). A test checks
# every category has one.
declare -gA _SETUP_CAT_NAMES=(
  [digital]="Digital modes" [winlink]="Winlink" [packet]="Packet and APRS"
  [sdr]="SDR receivers" [mesh]="Mesh networks" [programming]="Radio programming"
  [propagation]="Propagation" [comms]="Chat and calls" [email]="Email"
  [security]="Security" [utilities]="Utilities" [desktop]="Desktop"
)

# _setup_cat_name <cat>: short menu name of a category.
_setup_cat_name() { printf '%s' "${_SETUP_CAT_NAMES[$1]:-${1^}}"; }

# _setup_cat_label <cat>: "Name — description" for the category menu.
_setup_cat_label() {
  local d
  d="$(cat_desc "$1")" || return 1
  printf '%s — %s\n' "$(_setup_cat_name "$1")" "$d"
}

# _setup_app_label <id>: "Name — description". Commas become semicolons because
# the menus use commas to separate the pre-ticked choices.
_setup_app_label() {
  local n d l
  n="$(cat_get "$1" name)" || return 1
  d="$(cat_get "$1" desc)" || return 1
  l="$n — $d"
  printf '%s\n' "${l//,/;}"
}

_setup_is_core() { [ "$(cat_get "$1" core 2>/dev/null)" = yes ]; }

# _setup_installed <id>: 0 when our state says it is installed.
_setup_installed() { [ "$(state_get "$1" status 2>/dev/null)" = ok ]; }

# _setup_installed_ids: every id recorded as installed.
_setup_installed_ids() { state_ids ok; }

# _setup_cat_apps <cat>: the non-core, non-hidden apps in a category, catalog order.
_setup_cat_apps() {
  local id
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    _setup_is_core "$id" || cat_hidden "$id" || printf '%s\n' "$id"
  done < <(cat_ids_where cat "$1")
}

# _setup_cats: categories that have at least one optional app, menu order.
_setup_cats() {
  local c
  for c in $CAT_VALID_CATS; do
    [ -z "$(_setup_cat_apps "$c")" ] || printf '%s\n' "$c"
  done
}

# _setup_list_wrapped <words…>: print words wrapped and indented.
_setup_list_wrapped() {
  printf '%s ' "$@" | fold -s -w 74 | sed 's/^/    /'
  printf '\n'
}

# _setup_parse_ids <csv> <array-name>: split, de-duplicate and check app ids.
# Unknown ids: list the valid ones, return 2.
_setup_parse_ids() {
  local csv="$1" id
  local -n _out="$2"
  local -a raw=() bad=() all=()
  local -A seen=()
  IFS=', ' read -r -a raw <<< "$csv"
  _out=()
  for id in "${raw[@]}"; do
    [ -n "$id" ] || continue
    [ -z "${seen[$id]:-}" ] || continue
    seen[$id]=1
    if cat_get "$id" name >/dev/null 2>&1; then
      _out+=("$id")
    else
      bad+=("$id")
    fi
  done
  if [ "${#bad[@]}" -gt 0 ]; then
    mapfile -t all < <(cat_ids)
    printf 'Unknown app id: %s\nThe app ids you can use are:\n' "${bad[*]}" >&2
    _setup_list_wrapped "${all[@]}" >&2
    return 2
  fi
  if [ "${#_out[@]}" -eq 0 ]; then
    printf 'No app ids were given. Example: %s setup --only js8call,wsjtx\n' "$XX_PREFIX" >&2
    return 2
  fi
}

# _setup_check_cat <cat>: 0 if it is a category with apps; else list them, return 2.
_setup_check_cat() {
  local -a cats=()
  mapfile -t cats < <(_setup_cats)
  local c
  for c in "${cats[@]}"; do
    [ "$c" != "$1" ] || return 0
  done
  printf 'Unknown category: %s\nThe categories are:\n' "$1" >&2
  _setup_list_wrapped "${cats[@]}" >&2
  return 2
}

# _setup_core_pending: core apps not yet installed at the catalog version, gum first.
_setup_core_pending() {
  local id ver
  local -a core=() out=()
  mapfile -t core < <(cat_ids_where core yes)
  for id in "${core[@]}"; do
    [ -n "$id" ] || continue
    # A version that can't be read means "not known to be current": let the runner try.
    if ver="$(run_app_ver "$id")" && state_is_current "$id" "$ver"; then continue; fi
    if [ "$id" = gum ]; then out=(gum "${out[@]}"); else out+=("$id"); fi
  done
  [ "${#out[@]}" -eq 0 ] || printf '%s\n' "${out[@]}"
}

# _setup_has_id <id> <ids…>: 0 when <id> is among the ids.
_setup_has_id() {
  local want="$1" i
  shift
  for i in "$@"; do [ "$i" != "$want" ] || return 0; done
  return 1
}

# _setup_run <ids…>: install the pending core apps plus <ids> in one run (core first),
# then write the apps' settings from your callsign and radio.
# Returns run_install's code (0 ok, 3 something failed).
_setup_run() {
  local id rc=0
  local -a core=() all=()
  mapfile -t core < <(_setup_core_pending)
  all=("${core[@]}" "$@")
  if [ "${#all[@]}" -eq 0 ]; then
    menu_refresh
    return 0
  fi
  # AmRRON's PGP keys go in on every run that installs anything (they are not a menu
  # choice). The runner skips them when they are already current.
  if cat_get amrron-keys name >/dev/null 2>&1 && ! _setup_has_id amrron-keys "${all[@]}"; then all+=(amrron-keys); fi
  if [ "$_SETUP_REINSTALL" = 1 ]; then
    # --reinstall: forget the recorded result so the runner installs them again.
    for id in "$@"; do state_del "$id" || return 1; done
  fi
  RUN_FORCE="$_SETUP_REINSTALL" run_install "${all[@]}" || rc=$?
  # gum may have just been installed: forget cached command paths so the next
  # menu finds it and switches from plain prompts to gum.
  hash -r
  # Picked Security: its packages are in; now the one question (never during Easy Install).
  if _setup_has_id security "$@" && [ "$(state_get security status 2>/dev/null)" = ok ]; then
    harden_security || rc=$?
  fi
  _setup_render
  menu_refresh
  uc_ensure
  _setup_desktop_offer
  return "$rc"
}

# _setup_render: write every installed app's settings (callsign, grid, radio). A
# failure is reported with a retry line; the apps themselves are installed.
_setup_render() {
  template_render_all && return 0
  ui_note "Your apps are installed, but some of their settings (callsign, radio) could not be written; the reason is above and in: $XX_PREFIX log"
  printf "    Retry: %s user --edit   (press Enter to keep each answer; it writes the settings again)\n" "$XX_PREFIX"
  return 0
}

# _setup_next [rc]: the one thing to do after an install run.
_setup_next() {
  if [ "${1:-0}" -ne 0 ]; then
    printf "\nNext: fix the failed apps first (see the Retry lines above), then run '%s setup' again.\n" "$XX_PREFIX"
  elif [ -f "$XX_CONFIG_DIR/radio.conf" ]; then
    printf "\nNext: run '%s doctor' to check that everything works.\n" "$XX_PREFIX"
  else
    printf "\nNext: run '%s radio' to connect your radio.\n" "$XX_PREFIX"
  fi
}

# _setup_sub <cmd> [args]: run another amrron command; a failure is reported, not fatal.
_setup_sub() {
  local rc=0
  "$XX_REPO_DIR/bin/dispatch" "$@" || rc=$?
  [ "$rc" -eq 0 ] || ui_note "'$XX_PREFIX $*' did not finish (exit $rc). You can run it again later on its own."
  return "$rc"
}

# --------------------------------------------------------------- identity

# _setup_gps_hint: how to get the GPS tools later.
_setup_gps_hint() {
  if cat_get gps name >/dev/null 2>&1; then
    ui_note "Later: $XX_PREFIX setup --only gps, then $XX_PREFIX grid --gps"
  else
    ui_note "Later: sudo apt install gpsd gpsd-clients, then $XX_PREFIX grid --gps"
  fi
}

# _setup_gps_offer: a u-blox GPS (USB vendor 1546) can fill in the grid square,
# but only once the GPS tools (gpspipe from gpsd-clients, and jq) are installed.
_setup_gps_offer() {
  command -v lsusb >/dev/null 2>&1 || return 0
  # lsusb -d exits 1 when no such device is plugged in: that just means no offer.
  lsusb -d 1546: >/dev/null 2>&1 || return 0
  if ! command -v gpspipe >/dev/null 2>&1 || ! command -v jq >/dev/null 2>&1; then
    ui_note "A u-blox GPS receiver is plugged in. Once the GPS tools are installed it can fill in your grid square; for now, type it below."
    _setup_gps_hint
    return 0
  fi
  ui_note "A u-blox GPS receiver is plugged in. It can work out your grid square for you."
  if ui_confirm "Read your grid square from the GPS now ($XX_PREFIX grid --gps)?"; then
    _setup_sub grid --gps \
      || ui_note "No problem, just type your grid square below. Try the GPS again later with: $XX_PREFIX grid --gps"
  else
    ui_note "You can do it later with: $XX_PREFIX grid --gps"
  fi
}

# _setup_have_identity: user.conf holds a valid callsign or NOCALL (no callsign yet,
# chosen on purpose); the environment is ignored.
_setup_have_identity() {
  ( unset XX_CALL XX_GRID XX_NAME_OP; id_load; [ "$XX_CALL" = "$XX_NOCALL" ] || id_valid_call "$XX_CALL" >/dev/null )
}

# _setup_saved_notes: the listen-only and grid notes for what user.conf holds.
_setup_saved_notes() {
  local c g
  c="$(_kv_get "$XX_CONFIG_DIR/user.conf" XX_CALL)" || c=""
  g="$(_kv_get "$XX_CONFIG_DIR/user.conf" XX_GRID)" || g=""
  id_notes "$c" "$g"
}

# _setup_env_upgrade: under --yes, a callsign in XX_CALL replaces a saved NOCALL (with
# XX_GRID, when given, replacing the grid). Otherwise the apps would get the callsign
# from the environment while user.conf still said NOCALL. rc 1 on a bad value.
_setup_env_upgrade() {
  local call grid
  [ "${XX_YES:-}" = 1 ] && [ -n "${XX_CALL:-}" ] || return 0
  [ "$(_kv_get "$XX_CONFIG_DIR/user.conf" XX_CALL)" = "$XX_NOCALL" ] || return 0
  if ! call="$(id_norm_call "$XX_CALL")" || ! grid="$(id_norm_grid "${XX_GRID:-}")"; then
    _setup_env_bad
    return 1
  fi
  id_is_nocall "$call" && return 0
  ( unset XX_CALL XX_GRID; id_load
    XX_CALL="$call"
    [ -z "$grid" ] || XX_GRID="$grid"
    id_save ) || return 1
  # The environment wins in id_load: keep it the normalized value the apps should get.
  XX_CALL="$call"
  [ -z "$grid" ] || XX_GRID="$grid"
  ui_ok "Saved your callsign ($call) from XX_CALL."
  id_winlink_hint "$XX_NOCALL" "$call"
}

# _setup_env_bad: XX_CALL or XX_GRID did not check out.
_setup_env_bad() {
  ui_fail "XX_CALL or XX_GRID is not valid."
  # shellcheck disable=SC2016  # the backticks are shown to the user, not run
  printf '    Fix: run `%s user --edit` first or pass identity via `XX_CALL`/`XX_GRID` (leave either out if you do not have it yet), for example:\n         XX_CALL=KD7ABC XX_GRID=CN87 %s setup --easy --yes\n' "$XX_PREFIX" "$XX_PREFIX" >&2
}

# _setup_winlink_password: optional, hidden; Enter skips. Stored with secret_put (the
# value never goes into the log or onto the screen).
_setup_winlink_password() {
  local pw="" err rc=0
  if secret_get winlink >/dev/null 2>&1; then return 0; fi
  ui_note "Optional: if you have a Winlink account, type its password now so Winlink email (Pat) is ready to use. It is stored only on this computer, readable by you alone."
  pw="$(ui_input "Winlink password (hidden; press Enter to skip)" --password)" || pw=""
  if [ -z "$pw" ]; then
    ui_note "Skipped. Add it any time with: $XX_PREFIX user --set-winlink-password"
    return 0
  fi
  err="$(secret_put winlink "$pw" 2>&1)" || rc=$?
  pw=""
  if [ "$rc" -ne 0 ]; then
    ui_note "The Winlink password could not be saved (${err##*Error: }). Add it later with: $XX_PREFIX user --set-winlink-password"
    return 0
  fi
  ui_ok "Saved your Winlink password."
}

# _setup_amrronnet: optional, after the Winlink password. Runs the same hidden-input
# flow as '$XX_PREFIX user --set-amrronnet' (reticulum_set_amrronnet, apps.sh); Enter
# skips. Never under --yes, and only at a keyboard: piped answers are not secrets to
# guess at. XX_STDIN_TTY=1 stands in for a keyboard in tests.
_setup_amrronnet() {
  [ "${XX_YES:-}" != 1 ] || return 0
  declare -F reticulum_set_amrronnet >/dev/null || return 0
  if secret_get amrronnet_name >/dev/null 2>&1 && secret_get amrronnet_pass >/dev/null 2>&1; then return 0; fi
  local later="Join AmRRONNet (AmRRON's Reticulum hub) any time with: $XX_PREFIX user --set-amrronnet"
  if [ "${XX_STDIN_TTY:-}" != 1 ] && [ ! -t 0 ]; then
    ui_note "$later"
    return 0
  fi
  ui_note "Optional: if AmRRON gave you the AmRRONNet network name and passphrase, type them now (press Enter to skip)."
  reticulum_set_amrronnet || return 0
  if ! { secret_get amrronnet_name >/dev/null 2>&1 && secret_get amrronnet_pass >/dev/null 2>&1; }; then
    ui_note "$later"
  fi
}

# _setup_identity: first run only (no user.conf): ask for callsign, grid and name.
_setup_identity() {
  local call grid name="" conf="$XX_CONFIG_DIR/user.conf" existed=0
  if _setup_have_identity; then
    _setup_env_upgrade || return 1
    _setup_saved_notes
    return 0
  fi
  [ ! -f "$conf" ] || existed=1
  if [ "${XX_YES:-}" = 1 ]; then
    # No XX_CALL means no callsign yet (NOCALL); no XX_GRID means no grid yet.
    id_load
    if ! call="$(id_norm_call "${XX_CALL:-}")" || ! grid="$(id_norm_grid "${XX_GRID:-}")"; then
      _setup_env_bad
      return 1
    fi
    if [ -n "${XX_NAME_OP:-}" ]; then name="$(id_valid_name "$XX_NAME_OP")" || name=""; fi
    XX_CALL="$call"; XX_GRID="$grid"; XX_NAME_OP="$name"
    id_save || return 1
    _setup_identity_saved
    return 0
  fi
  ui_note "First, a little about you. Your callsign, your grid square (your spot on the ham-radio map, like CN87) and your name go into every radio app's settings, so you only type them once. No callsign yet, or don't know your grid? Leave them blank and add them later."
  _setup_gps_offer
  id_load
  if ! id_prompt; then
    # A file this run created (the GPS step saves the grid) must not survive a cancel.
    [ "$existed" = 1 ] || rm -f "$conf"
    ui_fail "Nothing was saved, and nothing was installed."
    printf "    Fix: run '%s setup' again (you can leave the callsign and grid blank).\n" "$XX_PREFIX" >&2
    return 1
  fi
  id_save || return 1
  _setup_identity_saved
  # A Winlink account needs a callsign.
  id_is_nocall "$XX_CALL" || _setup_winlink_password
  _setup_amrronnet
}

# _setup_identity_saved: say what was saved (and the listen-only / grid notes).
_setup_identity_saved() {
  local call="$XX_CALL" grid="${XX_GRID:-not set yet}"
  if id_is_nocall "$call"; then call="no callsign yet"; fi
  ui_ok "Saved: $call, grid $grid. Change them any time with: $XX_PREFIX user --edit"
  id_notes "$XX_CALL" "${XX_GRID:-}"
}

# --------------------------------------------------------------- Linux Mint update

_SETUP_UPG_WEEK=604800
_SETUP_UPG_PENDING=""

# _setup_upgrade_should_offer: 0 when the update offer should be shown. First run:
# always. Declined once: never again (doctor still counts waiting updates). Accepted
# before: only when updates are waiting and the last update was over a week ago.
_setup_upgrade_should_offer() {
  local d word t now n
  _SETUP_UPG_PENDING=""
  d="$(upgrade_decision)"
  [ -n "$d" ] || return 0
  read -r word t <<< "$d"
  [ "$word" = accepted ] || return 1
  now="$(date +%s)"
  [ $((now - t)) -ge "$_SETUP_UPG_WEEK" ] || return 1
  n="$(upgrade_pending_count)" || return 1
  [ "$n" -gt 0 ] || return 1
  _SETUP_UPG_PENDING="$n"
}

# _setup_upgrade_ask: 0 = yes, update now. No is recorded so it is not asked again.
_setup_upgrade_ask() {
  local rc=0 n="$_SETUP_UPG_PENDING" why="installing on an up-to-date system avoids confusing failures."
  printf '\n'
  # The count comes from apt's cached lists, which may be old: a 0 is not trusted.
  [ -n "$n" ] || n="$(upgrade_pending_count)" || n=""
  case "$n" in
    ''|0|*[!0-9]*) ui_note "Linux Mint may have updates waiting; $why" ;;
    1) ui_note "1 update is waiting for Linux Mint; $why" ;;
    *) ui_note "$n updates are waiting for Linux Mint; $why" ;;
  esac
  ui_confirm "Bring Linux Mint up to date first? (recommended, about 10–30 minutes)" --default-yes || rc=$?
  [ "$rc" -ne 0 ] || return 0
  [ "$rc" -ne 1 ] || upgrade_decision_set declined
  ui_note "Skipped. Update any time with: $XX_PREFIX setup --upgrade (or use Update Manager)."
  return 1
}

# _setup_upgrade_job <dir>: upgrade_system with its failure class and message, and
# what is still waiting, in <dir>.
# The saved terminal fds are closed in it, so services the update starts can't hold them.
_setup_upgrade_job() {
  ( exec {_SETUP_UPG_OUT}>&- {_SETUP_UPG_ERR}>&-
    XX_FAIL_FILE="$1/fail" XX_UPGRADE_INFO="$1/info" XX_UPGRADE_PROGRESS="$1" upgrade_system )
}

# _setup_upgrade_failed <class> <only> [<message> <fix>]: say what went wrong and how
# to fix it (in the given words, else the class's); offer the dpkg repair; then carry
# on (rc 0) or stop (rc 3). --yes and --upgrade on its own stop.
_setup_upgrade_failed() {
  local class="$1" only="$2" why fix
  case "$class" in
    network)
      why="the update server could not be reached"
      fix="Check your internet connection (open a web page to test it)." ;;
    apt_lock)
      why="another program is using the package system"
      fix="Wait for Update Manager (or the other installer) to finish. Do not delete lock files." ;;
    dpkg_interrupted)
      why="a software install was interrupted and left the package system unfinished"
      fix="sudo dpkg --configure -a" ;;
    *)
      why="the package manager reported an error"
      fix="Open Update Manager to see what is wrong (details: $XX_PREFIX log)." ;;
  esac
  if [ $# -ge 4 ]; then
    ui_fail "Linux Mint was not updated: $3"
    fix="$4"
  else
    ui_fail "Linux Mint could not be brought up to date: $why."
  fi
  printf '    Fix: %s\n' "$fix" >&2
  # The same repair offer as the preflight check (under --yes it only says what to run).
  if [ "$class" = dpkg_interrupted ] && ! _pf_repair_dpkg && [ "${XX_YES:-}" != 1 ]; then
    ui_note "The package system still needs repairing: ${PF_MSG:-run 'sudo dpkg --configure -a' in a terminal.}"
  fi
  if [ "$only" = 0 ] && [ "${XX_YES:-}" != 1 ] \
      && ui_confirm "Continue installing your radio apps anyway? (No stops here so you can fix this first.)"; then
    ui_note "Carrying on without the update. Update later with: $XX_PREFIX setup --upgrade"
    return 0
  fi
  printf '    Retry: %s setup --upgrade\n' "$XX_PREFIX" >&2
  return 3
}

# _setup_upgrade_run <only>: update Linux Mint now. rc 0 = carry on with the installs,
# 10 = stop with exit 0 (--upgrade on its own is done: a restart it needs was offered
# here), 3 = failed and stopping. In a full setup a restart the update needs is left to
# the end (_SETUP_RESTART=1, _setup_restart_at_end), so nothing is cut short.
_SETUP_UPG_TMP=""
_SETUP_RESTART=0
_SETUP_UPG_OUT=""  # the terminal's stdout/stderr, saved for the INT handler
_SETUP_UPG_ERR=""

# _setup_upgrade_on_int: Ctrl+C during the update (the INT trap of _setup_upgrade_run).
# Stop the sudo refresher, remove the temp folder, say what to do, exit 130. It can run
# inside run_logged's redirect to the log, so it writes to the saved terminal fds.
_setup_upgrade_on_int() {
  trap '' INT  # a second Ctrl+C must not cut the cleanup short
  {
    run_sudo_release
    [ -z "$_SETUP_UPG_TMP" ] || rm -rf "$_SETUP_UPG_TMP" || log_warn "Could not delete the temporary folder $_SETUP_UPG_TMP."
    log_info "System update interrupted (Ctrl+C)."
    printf '\n' >&2
    # shellcheck disable=SC2016  # the backticks are shown to the user, not run
    ui_fail "$(printf 'The update was stopped part-way. Don'"'"'t turn the computer off; run `%s setup --upgrade` (it will offer to repair the package system).' "$XX_PREFIX")"
  } 1>&"$_SETUP_UPG_OUT" 2>&"$_SETUP_UPG_ERR"
  exit 130
}

_setup_upgrade_run() {
  local only="$1" tmp rc=0 class="" left="" refresh=0 saved_trap
  # Update Manager may have started on its own since the preflight checks.
  if ! pf_apt_lock; then
    _setup_upgrade_failed lock_check "$only" "$PF_MSG" "$PF_FIX"
    return
  fi
  if ! run_sudo_hold updated; then
    printf '    Retry: %s setup --upgrade\n' "$XX_PREFIX" >&2
    return 3
  fi
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/${XX_PREFIX}-upgrade.XXXXXX")" || {
    run_sudo_release
    ui_fail "Could not create a temporary folder, so Linux Mint was not updated. Check free disk space and retry."
    return 3
  }
  ui_note "This can take 10–30 minutes. The details go to the log ($XX_PREFIX log)."
  _SETUP_UPG_TMP="$tmp"
  exec {_SETUP_UPG_OUT}>&1 {_SETUP_UPG_ERR}>&2
  saved_trap="$(trap -p INT)"
  trap _setup_upgrade_on_int INT
  # The live progress line reads apt's progress from $tmp/feed (lib/upgrade.sh).
  # Ctrl+C: apt is never cut off; it stops after the package it is on (--grace wait).
  ui_progress --grace wait --stopping "Stopping after the current package… (this can take a minute)" \
    "Updating Linux Mint" upgrade_progress_state "$tmp" run_logged _setup_upgrade_job "$tmp" || rc=$?
  trap - INT
  [ -z "$saved_trap" ] || eval "$saved_trap"
  exec {_SETUP_UPG_OUT}>&- {_SETUP_UPG_ERR}>&-
  _SETUP_UPG_TMP=""
  run_sudo_release
  [ ! -s "$tmp/fail" ] || class="$(head -n 1 "$tmp/fail")"
  if [ -s "$tmp/info" ]; then
    left="$(sed -n 's/^left \([0-9][0-9]*\)$/\1/p' "$tmp/info" | tail -n 1)"
    ! grep -qx refresh_failed "$tmp/info" || refresh=1
  fi
  rm -rf "$tmp" || log_warn "Could not delete the temporary folder $tmp."
  if [ "$rc" -ne 0 ]; then
    _setup_upgrade_failed "${class:-unknown}" "$only"
    return
  fi
  upgrade_decision_set accepted
  if [ -n "$left" ] && [ "$left" -gt 0 ]; then
    ui_note "Linux Mint was updated, but $left updates are still waiting — finish them in Update Manager."
  elif [ -z "$left" ]; then
    ui_ok "Linux Mint was updated. (Could not check whether anything is still waiting; Update Manager will show it.)"
  else
    ui_ok "Linux Mint is up to date."
  fi
  [ "$refresh" = 0 ] || ui_note "Some update sources could not be reached, so their updates may be missing. Update Manager shows which source (details: $XX_PREFIX log)."
  if [ "$only" = 1 ]; then
    # On a refused restart it has said how to restart by hand.
    upgrade_restart_offer "Linux Mint needs a restart to finish the updates. Restart now?" \
      || log_info "The restart after the update did not happen."
    return 10
  fi
  if upgrade_reboot_needed; then
    _SETUP_RESTART=1
    # Should the run end early (Ctrl+C during the installs exits 130), still say it.
    trap _setup_restart_on_exit EXIT
    ui_note "Linux Mint needs a restart to finish updating; you will be asked at the end, after your apps are installed."
  fi
  return 0
}

# _setup_restart_on_exit: the EXIT trap while a restart is pending: a run that ends
# before _setup_restart_at_end (Ctrl+C) still says to restart.
_setup_restart_on_exit() {
  [ "$_SETUP_RESTART" = 1 ] || return 0
  _SETUP_RESTART=0
  ui_note "Restart the computer when you can to finish the updates."
}

# _setup_restart_at_end: the restart an update in this run needs, offered once everything
# else (installs, summary, menu) is done.
_setup_restart_at_end() {
  [ "$_SETUP_RESTART" = 1 ] || return 0
  _SETUP_RESTART=0
  printf '\n'
  upgrade_restart_offer "Restart now to finish the Linux Mint updates?" \
    || log_info "The restart after setup did not happen."
}

# _setup_upgrade_step <only>: --upgrade updates now; otherwise (never under --yes) the
# offer is shown when due. Same return codes as _setup_upgrade_run.
_setup_upgrade_step() {
  if [ "$_SETUP_UPGRADE" != 1 ]; then
    [ "${XX_YES:-}" != 1 ] || return 0
    _setup_upgrade_should_offer || return 0
    _setup_upgrade_ask || return 0
  fi
  _setup_upgrade_run "$1"
}

# --------------------------------------------------------------- removal

# _setup_remove_check <ids…>: refuse core apps and apps another installed app needs.
_setup_remove_check() {
  local id other dep refused=0
  local -A going=()
  local -a inst=()
  for id in "$@"; do going[$id]=1; done
  mapfile -t inst < <(_setup_installed_ids)
  for id in "$@"; do
    if _setup_is_core "$id"; then
      ui_fail "$(cat_name "$id") is part of the basic setup and can't be removed."
      refused=1
      continue
    fi
    for other in "${inst[@]}"; do
      if [ -z "$other" ] || [ -n "${going[$other]:-}" ]; then continue; fi
      for dep in $(cat_get "$other" deps 2>/dev/null); do
        [ "$dep" = "$id" ] || continue
        ui_fail "$(cat_name "$id") is needed by $(cat_name "$other"), so it was not removed."
        printf '    Fix: remove both together (%s setup --remove %s,%s), or keep %s.\n' \
          "$XX_PREFIX" "$other" "$id" "$(cat_name "$id")" >&2
        refused=1
      done
    done
  done
  return "$refused"
}

# _setup_keep_installed <array-name>: drop ids we did not install (with a note).
_setup_keep_installed() {
  local -n _ids="$1"
  local id
  local -a keep=()
  for id in "${_ids[@]}"; do
    if _setup_installed "$id"; then
      keep+=("$id")
    else
      ui_skip "$(cat_name "$id") — not installed by $XX_PREFIX, so there is nothing to remove"
    fi
  done
  _ids=("${keep[@]}")
}

# _setup_remove_job <id> <dir>: method_remove with its output going to the log, and its
# notes and failure reason saved in <dir> (notes, fail, fail.msg) for the screen.
_setup_remove_job() {
  ( export XX_NOTES_FILE="$2/notes" XX_FAIL_FILE="$2/fail"; method_remove "$1" )
}

# _setup_remove <ids…>: remove apps we installed. rc 0 ok, 1 refused, 3 a removal failed.
_setup_remove() {
  local id name rc=0 tmp line why
  _setup_remove_check "$@" || return 1
  log_mark_latest
  # Removing may need sudo: ask now, before the live line would draw over the prompt.
  run_sudo_hold removed || return 3
  tmp="$(mktemp -d "${TMPDIR:-/tmp}/${XX_PREFIX}-remove.XXXXXX")" \
    || { run_sudo_release; ui_fail "Could not create a temporary folder, so nothing was removed. Check free disk space and retry."; return 3; }
  for id in "$@"; do
    name="$(cat_name "$id")"
    if ! _setup_installed "$id"; then
      ui_skip "$name — not installed by $XX_PREFIX, so there is nothing to remove"
      continue
    fi
    rm -f "$tmp/notes" "$tmp/fail" "$tmp/fail.msg"
    if ui_spin "Removing $name…" run_logged _setup_remove_job "$id" "$tmp"; then
      if state_del "$id"; then
        ui_ok "$name — removed"
      else
        ui_fail "$name — removed, but its record could not be updated, so $XX_PREFIX may still list it. Check free disk space, then run: $XX_PREFIX setup --remove $id"
        rc=3
      fi
    else
      why=""
      [ ! -s "$tmp/fail.msg" ] || why="$(cat "$tmp/fail.msg")"
      ui_fail "$name — could not be removed.${why:+ $why}"
      printf '    Details: %s log\n' "$XX_PREFIX" >&2
      rc=3
    fi
    if [ -s "$tmp/notes" ]; then
      while IFS= read -r line; do
        [ -z "$line" ] || ui_note "$line"
      done < "$tmp/notes"
    fi
  done
  rm -rf "$tmp" || log_warn "Could not delete the temporary folder $tmp."
  run_sudo_release
  menu_refresh
  _setup_desktop_prune
  return "$rc"
}

# _setup_confirm_remove <ids…>: list what will go and ask (no question under --yes).
_setup_confirm_remove() {
  local id
  local -a names=()
  for id in "$@"; do names+=("$(cat_name "$id")"); done
  printf '\nThese apps will be REMOVED from this computer:\n' >&2
  printf '    %s\n' "${names[@]}" >&2
  ui_confirm "Remove them now?" --yes-ok
}

# --------------------------------------------------------------- desktop shortcuts
# Optional: copies of the installed apps' own app-menu entries on the desktop, marked
# executable and trusted (gio metadata::trusted) so the desktop starts them without
# a warning. Asked once (the answer is kept in $XX_STATE_DIR/desktop-shortcuts);
# after a yes, apps installed later get theirs too. Every shortcut we make is listed
# in desktop-shortcuts.list (shortcut TAB menu entry TAB sha256 of our copy) and
# removed again when its app's menu entry goes away, but only while it is still our
# unchanged copy. A file already on the desktop is never overwritten.
# Test overrides: XX_DESKTOP_DIR, XX_APPLICATIONS_DIRS (colon-separated).

_setup_desktop_dir() {
  local d=""
  if [ -n "${XX_DESKTOP_DIR:-}" ]; then printf '%s\n' "$XX_DESKTOP_DIR"; return 0; fi
  # xdg-user-dir prints $HOME when no desktop folder is set up: use ~/Desktop then.
  if command -v xdg-user-dir >/dev/null 2>&1; then d="$(xdg-user-dir DESKTOP 2>/dev/null)" || d=""; fi
  if [ -z "$d" ] || [ "$d" = "$HOME" ]; then d="$HOME/Desktop"; fi
  printf '%s\n' "$d"
}

# The menu-entry index (menu_index, menu_app_entry) lives in lib/menu.sh; the AmRRON
# menu folder uses the same matching.

_setup_desktop_list() { printf '%s/desktop-shortcuts.list\n' "$XX_STATE_DIR"; }

# _setup_desktop_candidates: "Name<TAB>menu entry" for each installed app (and VARA)
# that has a menu entry not yet on the desktop and not handled before.
_setup_desktop_candidates() {
  local id f desk list n label
  local -A seen=() done_src=()
  desk="$(_setup_desktop_dir)"
  list="$(_setup_desktop_list)"
  if [ -f "$list" ]; then
    while IFS=$'\t' read -r _ f _; do [ -z "$f" ] || done_src[$f]=1; done < "$list"
  fi
  menu_index
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    ! _setup_is_core "$id" || continue
    f="$(menu_app_entry "$id")" || continue
    if [ -n "${seen[$f]:-}" ] || [ -n "${done_src[$f]:-}" ] || [ -e "$desk/${f##*/}" ]; then continue; fi
    seen[$f]=1
    printf '%s\t%s\n' "$(cat_name "$id")" "$f"
  done < <(_setup_installed_ids)
  for n in "${!_SD_NAME[@]}"; do
    case "$n" in
      "$XX_PREFIX"-vara-*.desktop) label=VARA ;;
      "$XX_PREFIX"-varac.desktop) label=VarAC ;;
      "$XX_PREFIX"-winlink-express.desktop) label="Winlink Express" ;;
      *) continue ;;
    esac
    f="${_SD_NAME[$n]}"
    if [ -n "${done_src[$f]:-}" ] || [ -e "$desk/$n" ]; then continue; fi
    printf '%s\t%s\n' "$label" "$f"
  done
}

# _setup_desktop_add <menu entries…>: copy them to the desktop, executable and trusted.
_setup_desktop_add() {
  local desk list src dest added=0 untrusted=0
  desk="$(_setup_desktop_dir)"
  list="$(_setup_desktop_list)"
  if ! mkdir -p "$desk" "${list%/*}"; then
    ui_note "Could not create $desk, so no shortcuts were added. Check permissions on your home folder, then run: $XX_PREFIX setup --desktop-shortcuts"
    return 0
  fi
  for src in "$@"; do
    dest="$desk/${src##*/}"
    [ ! -e "$dest" ] || continue
    if ! { cp "$src" "$dest.tmp" && chmod 755 "$dest.tmp" && mv -f "$dest.tmp" "$dest"; }; then
      rm -f "$dest.tmp"
      ui_note "Could not put ${src##*/} on the desktop. Check free disk space, then run: $XX_PREFIX setup --desktop-shortcuts"
      continue
    fi
    printf '%s\t%s\t%s\n' "$dest" "$src" "$(_setup_desktop_sum "$dest")" >> "$list" \
      || log_warn "Could not record $dest in $list; remove that shortcut yourself if you remove its app."
    if ! command -v gio >/dev/null 2>&1 || ! gio set "$dest" metadata::trusted true >>"${XX_LOG_FILE:-/dev/null}" 2>&1; then
      untrusted=1
    fi
    added=$((added + 1))
  done
  [ "$added" = 0 ] || ui_ok "Put $added shortcut(s) on your desktop."
  [ "$untrusted" = 0 ] || ui_note "If a desktop shortcut says it is untrusted, right-click it and choose Allow Launching (or 'Trust and Launch')."
}

# _setup_desktop_sum <file>: its sha256 (empty if it cannot be read).
_setup_desktop_sum() {
  local s
  s="$(sha256sum < "$1" 2>/dev/null)" || s=""
  printf '%s\n' "${s%% *}"
}

# _setup_desktop_prune: remove shortcuts we made whose app's menu entry is gone. A file
# that is no longer our unchanged copy (you replaced or edited it) is left alone.
_setup_desktop_prune() {
  local list dest src sum tmp
  list="$(_setup_desktop_list)"
  [ -s "$list" ] || return 0
  tmp="$list.tmp"
  : > "$tmp" || { log_warn "Could not update $list."; return 0; }
  while IFS=$'\t' read -r dest src sum; do
    [ -n "$src" ] || continue
    if [ -e "$src" ]; then
      printf '%s\t%s\t%s\n' "$dest" "$src" "$sum" >> "$tmp"
    elif [ -e "$dest" ] && [ -n "$sum" ] && [ "$(_setup_desktop_sum "$dest")" = "$sum" ]; then
      rm -f "$dest" || log_warn "Could not remove the desktop shortcut $dest; delete it yourself."
    fi
  done < "$list"
  mv -f "$tmp" "$list" || log_warn "Could not update $list."
}

# _setup_desktop_question <names…>: the yes/no question, short even for many apps.
_setup_desktop_question() {
  local line
  if [ $# -gt 5 ]; then
    printf 'Put shortcuts on the desktop for your %d radio apps (%s, %s, %s, …)?\n' "$#" "$1" "$2" "$3"
  else
    line="$(printf '%s, ' "$@")"
    printf 'Put shortcuts on the desktop for %s?\n' "${line%, }"
  fi
}

# _setup_desktop_offer: after installs. Asks once (never under --yes); after a yes,
# adds the new apps' shortcuts without asking.
_setup_desktop_offer() {
  local choice="" f name src rc=0
  local -a names=() srcs=()
  f="$XX_STATE_DIR/desktop-shortcuts"
  _setup_desktop_prune
  [ ! -f "$f" ] || choice="$(head -n 1 "$f")"
  [ "$choice" != no ] || return 0
  while IFS=$'\t' read -r name src; do
    [ -n "$src" ] || continue
    names+=("$name"); srcs+=("$src")
  done < <(_setup_desktop_candidates)
  [ "${#srcs[@]}" -gt 0 ] || return 0
  if [ "$choice" != yes ]; then
    [ "${XX_YES:-}" != 1 ] || return 0
    printf '\n'
    # rc 2 (no real answer: end of input, Esc, Ctrl+C) is not saved, so it is asked again.
    ui_confirm "$(_setup_desktop_question "${names[@]}")" --default-yes --cancel-2 || rc=$?
    if [ "$rc" = 2 ]; then
      ui_note "No shortcuts for now; you will be asked again next time. Or run: $XX_PREFIX setup --desktop-shortcuts"
      return 0
    fi
    if [ "$rc" != 0 ]; then
      printf 'no\n' > "$f" || log_warn "Could not save your answer in $f; you may be asked again."
      ui_note "No shortcuts. Add them any time with: $XX_PREFIX setup --desktop-shortcuts"
      return 0
    fi
    printf 'yes\n' > "$f" || log_warn "Could not save your answer in $f; you may be asked again."
  fi
  _setup_desktop_add "${srcs[@]}"
}

# _setup_desktop_now: setup --desktop-shortcuts: turn it on and add them now.
_setup_desktop_now() {
  local f="$XX_STATE_DIR/desktop-shortcuts"
  if ! { mkdir -p "$XX_STATE_DIR" && printf 'yes\n' > "$f"; }; then
    ui_fail "Could not save the setting in $f."
    printf '    Fix: check free disk space and permissions on ~/.local/state, then retry.\n' >&2
    return 1
  fi
  _setup_desktop_offer
  [ -n "$(_setup_desktop_candidates)" ] || ui_note "Shortcuts are on: apps you install from now on get one on the desktop too."
}

# --------------------------------------------------------------- menus

# _setup_easy: every easy=yes app plus core, then the VARA and radio offers.
# Hardening is never part of it.
_setup_easy() {
  local rc=0
  local -a ids=()
  mapfile -t ids < <(cat_ids_where easy yes)
  ui_note "Easy Install: the recommended apps for HF digital, Winlink, packet, mesh and more. It does not change your firewall or network privacy settings."
  _setup_run "${ids[@]}" || rc=$?
  if [ "${XX_YES:-}" = 1 ]; then
    ui_skip "VARA skipped: it needs a file you download yourself. When you have it, run: $XX_PREFIX vara"
  else
    printf '\n'
    ui_note "VARA HF is a fast modem for Winlink. Its author doesn't allow sharing it, so you download the zip yourself from https://rosmodem.wordpress.com/ and this installer sets it up."
    if ui_confirm "Set up VARA now? (Only if you already downloaded the VARA zip.)"; then
      # Its launchers can go on the desktop now (asks nothing new once answered).
      if _setup_sub vara; then _setup_desktop_offer; else rc=3; fi
    else
      ui_note "No problem. Run '$XX_PREFIX vara' whenever you have the VARA zip."
    fi
    if ui_confirm "Set up your radio now ($XX_PREFIX radio)? You pick your radio and how it is plugged in."; then
      _setup_sub radio || rc=3
    fi
  fi
  _setup_next "$rc"
  return "$rc"
}

# _setup_multi <out-array> <prompt> <pre-csv> <opts…>: ui_multi into an array.
# rc 1 = cancelled (Esc / q); other non-zero = a real menu error.
_setup_multi() {
  local -n _sel="$1"
  local out rc=0
  shift
  out="$(ui_multi "$@")" || rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  _sel=()
  [ -z "$out" ] || mapfile -t _sel <<< "$out"
}

# _setup_pick [cat]: choose categories (or use the one given), then toggle apps in
# each. Ticked + not installed → install; unticked + installed → remove (after a
# confirm). Esc anywhere returns to the main menu with nothing changed.
_setup_pick() {
  local c id l rc=0 rrc=0 irc=0 ticked=0
  local -a cats=() labels=() sel=() apps=() alabels=() pre=() add=() del=()
  local -A want=()
  if [ $# -gt 0 ]; then
    cats=("$1")
  else
    mapfile -t cats < <(_setup_cats)
    for c in "${cats[@]}"; do labels+=("$(_setup_cat_label "$c")"); done
    _setup_multi sel "Which kinds of programs do you want? (You choose the exact apps next.)" "" "${labels[@]}" || rc=$?
    case "$rc" in 0) ;; 1) return 0 ;; *) return "$rc" ;; esac
    local -a chosen=()
    for l in "${sel[@]}"; do
      for c in "${!labels[@]}"; do
        [ "${labels[c]}" != "$l" ] || chosen+=("${cats[c]}")
      done
    done
    cats=("${chosen[@]}")
    if [ "${#cats[@]}" -eq 0 ]; then
      ui_note "Nothing was picked, so nothing changed."
      return 0
    fi
  fi

  for c in "${cats[@]}"; do
    mapfile -t apps < <(_setup_cat_apps "$c")
    alabels=(); pre=()
    for id in "${apps[@]}"; do
      l="$(_setup_app_label "$id")"
      alabels+=("$l")
      ! _setup_installed "$id" || pre+=("$l")
    done
    _setup_multi sel "$(_setup_cat_name "$c"): tick the apps you want. Apps you already have are ticked; untick one to remove it." \
      "$(IFS=,; printf '%s' "${pre[*]}")" "${alabels[@]}" || rc=$?
    case "$rc" in 0) ;; 1) return 0 ;; *) return "$rc" ;; esac
    want=()
    ticked=$((ticked + ${#sel[@]}))
    for l in "${sel[@]}"; do want[$l]=1; done
    for id in "${!apps[@]}"; do
      if [ -n "${want[${alabels[id]}]:-}" ]; then
        _setup_installed "${apps[id]}" || add+=("${apps[id]}")
      elif _setup_installed "${apps[id]}"; then
        del+=("${apps[id]}")
      fi
    done
  done

  if [ "${#add[@]}" -eq 0 ] && [ "${#del[@]}" -eq 0 ]; then
    if [ "$ticked" -eq 0 ]; then
      ui_note "Nothing was ticked, so nothing changed."
    else
      ui_note "No changes: everything you ticked is already installed."
    fi
    return 0
  fi
  if [ "${#add[@]}" -gt 0 ]; then
    _setup_run "${add[@]}" || irc=$?
    rrc="$irc"
  fi
  if [ "${#del[@]}" -gt 0 ]; then
    if ! _setup_remove_check "${del[@]}"; then
      ui_note "Nothing was removed; the apps you unticked are still installed."
      rrc=1
    elif _setup_confirm_remove "${del[@]}"; then
      _setup_remove "${del[@]}" || rrc=$?
    else
      ui_note "Kept them. Nothing was removed."
    fi
  fi
  [ "${#add[@]}" -eq 0 ] || _setup_next "$irc"
  return "$rrc"
}

# _setup_menu: the main menu. Esc / q here leaves setup (exit 0).
_setup_menu() {
  local choice rc
  while :; do
    printf '\n'
    rc=0
    choice="$(ui_choose "What would you like to do?" "${_SETUP_MENU[@]}")" || rc=$?
    case "$rc" in 0) ;; 1) return 0 ;; *) return "$rc" ;; esac
    rc=0
    case "$choice" in
      "Easy Install"*) _setup_easy || rc=$? ;;
      "Pick categories"*) _setup_pick || rc=$? ;;
      "Set up my radio"*) _setup_sub radio || rc=$? ;;
      "Harden this system"*) harden_menu || rc=$? ;;
      "Status / Doctor"*) _setup_sub doctor || rc=$? ;;
      "Update"*)
        if _setup_sub update; then
          ui_note "If a new version was installed, start '$XX_PREFIX setup' again to use it."
          return 0
        fi ;;
      Exit) return 0 ;;
    esac
    [ "$rc" -eq 0 ] || ui_note "That step did not finish cleanly (see above). You can try it again from this menu."
  done
}

# --------------------------------------------------------------- main

cmd_main() {
  local action="" arg="" rc=0 urc=0 a
  local -a ids=() pf=()
  _SETUP_REINSTALL=0
  _SETUP_UPGRADE=0
  _SETUP_RESTART=0
  while [ $# -gt 0 ]; do
    a=""
    case "$1" in
      --easy) a=easy ;;
      --only|--category|--remove)
        if [ $# -lt 2 ] || [ -z "$2" ]; then
          a=js8call
          [ "$1" != --category ] || a=digital
          printf '%s needs a value, for example: %s setup %s %s\n' "$1" "$XX_PREFIX" "$1" "$a" >&2
          return 2
        fi
        a="${1#--}"; arg="$2"; shift ;;
      --yes) export XX_YES=1 ;;
      --force) pf+=(--force) ;;
      --reinstall) _SETUP_REINSTALL=1 ;;
      --upgrade) _SETUP_UPGRADE=1 ;;
      --desktop-shortcuts) a=desktop ;;
      -h|--help) _setup_usage; return 0 ;;
      *) printf 'Unknown option: %s\n\n' "$1" >&2; _setup_usage >&2; return 2 ;;
    esac
    if [ -n "$a" ]; then
      if [ -n "$action" ] && [ "$action" != "$a" ]; then
        printf 'Choose just one of --easy, --only, --category, --remove or --desktop-shortcuts.\n' >&2
        return 2
      fi
      action="$a"
    fi
    shift
  done

  # Only copies menu entries in $HOME: no checks, catalog or callsign needed.
  if [ "$action" = desktop ]; then
    _setup_desktop_now
    return
  fi
  if [ "$_SETUP_UPGRADE" = 1 ] && [ "$action" = remove ]; then
    printf -- '--upgrade cannot be combined with --remove. Run them one after the other.\n' >&2
    return 2
  fi
  if [ -z "$(cat_ids)" ]; then
    printf 'The app catalog could not be loaded, so there is nothing to install. Re-run the install command from the project page to repair this copy of %s.\n' "$XX_NAME" >&2
    return 1
  fi
  case "$action" in
    only|remove) _setup_parse_ids "$arg" ids || return 2 ;;
    category) _setup_check_cat "$arg" || return 2 ;;
    '')
      if [ "${XX_YES:-}" = 1 ] && [ "$_SETUP_UPGRADE" != 1 ]; then
        printf 'With --yes, also say what to do: --easy, --only <apps>, --category <name>, --remove <apps> or --upgrade.\nExample: %s setup --easy --yes\n' "$XX_PREFIX" >&2
        return 2
      fi ;;
  esac
  if [ "$action" = remove ]; then
    _setup_keep_installed ids
    [ "${#ids[@]}" -gt 0 ] || return 0
    _setup_remove_check "${ids[@]}" || return 1
  fi

  log_mark_latest
  ui_header "$XX_DISPLAY_NAME station setup"
  # Removing needs neither the internet nor free disk space.
  [ "$action" != remove ] || pf+=(--remove)
  if ! preflight_run "${pf[@]}"; then
    printf "Fix the problems above, then run '%s setup' again.\n" "$XX_PREFIX" >&2
    return 1
  fi

  if [ "$action" = remove ]; then
    _setup_confirm_remove "${ids[@]}" || { ui_note "Nothing was removed."; return 0; }
    _setup_remove "${ids[@]}"
    return
  fi

  # --upgrade on its own: just update the system (no callsign needed for that).
  if [ -z "$action" ] && [ "$_SETUP_UPGRADE" = 1 ]; then
    _setup_upgrade_run 1 || urc=$?
    [ "$urc" -eq 10 ] || return "$urc"
    return 0
  fi

  _setup_identity || return 1

  # Before the core apps and anything else is installed.
  _setup_upgrade_step 0 || urc=$?
  case "$urc" in 0) ;; 10) return 0 ;; *) return "$urc" ;; esac

  case "$action" in
    easy) _setup_easy || rc=$? ;;
    only)
      _setup_run "${ids[@]}" || rc=$?
      _setup_next "$rc" ;;
    category)
      if [ "${XX_YES:-}" = 1 ]; then
        mapfile -t ids < <(_setup_cat_apps "$arg")
        _setup_run "${ids[@]}" || rc=$?
        _setup_next "$rc"
      else
        _setup_run || rc=$?
        _setup_pick "$arg" || rc=$?
      fi ;;
    '')
      _setup_run || rc=$?
      [ "$rc" -eq 0 ] || ui_note "Some basic apps did not install (see above). You can retry them from the menu with Easy Install."
      rc=0
      _setup_menu || rc=$? ;;
  esac
  _setup_restart_at_end
  return "$rc"
}
