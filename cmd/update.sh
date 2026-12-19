# shellcheck shell=bash
# summary: Update the installer and your apps (--check, --rollback, --notify)
# Sourced by bin/dispatch; defines cmd_main.

_update_usage() {
  cat <<U
Usage: ${XX_PREFIX} update [--check | --rollback | --apps | --notify on|off]
  (no options)   switch to the newest released version, then upgrade your apps
  --check        say whether a newer version exists; change nothing
  --rollback     go back to the version you had before the last update
  --apps         only upgrade your installed apps (no installer version change)
  --notify on|off  the weekly check for a new version (on by default): a desktop notice,
                 a line on the Conky panel and before other commands. It only downloads
                 the list of versions; updating is always your choice.
Your callsign, grid, radio and rig address come from '${XX_PREFIX} user --edit' and
'${XX_PREFIX} radio', and are written into the apps again after an update; every other
app setting you changed is kept.
U
}

# Release tags are the release date, year first: vYY.M.D (v26.12.18); a second release the
# same day adds a 4th number (v26.12.18.2; v26.12.18 counts as .1). sort -V orders them.
# Old-style vMAJOR.MINOR.PATCH tags match too.
_update_tag_re='^v[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$'

_update_git() { git -C "$XX_REPO_DIR" "$@"; }

# _update_newest: the newest release tag (pre-releases and other tags ignored).
_update_newest() {
  _update_git tag -l | awk '/^v[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$/' | sort -V | tail -n 1
}

# _update_current: the tag we are on, else the commit id.
_update_current() {
  _update_git describe --tags --exact-match HEAD 2>/dev/null || _update_git rev-parse HEAD
}

_update_is_ref() { [[ "$1" =~ $_update_tag_re ]] || [[ "$1" =~ ^[0-9a-f]{40}$ ]]; }

# _update_short <ref>: a commit id shortened for display; tags unchanged.
_update_short() {
  if [[ "$1" =~ ^[0-9a-f]{40}$ ]]; then printf '%s\n' "${1:0:8}"; else printf '%s\n' "$1"; fi
}

# _update_prepare: checks shared by update/rollback: a git checkout without local edits.
_update_prepare() {
  local dirty
  if ! _update_git rev-parse --git-dir >/dev/null 2>&1; then
    printf 'This copy of %s was not installed with git, so it cannot update itself. Re-run the install command from the project page.\n' "$XX_NAME" >&2
    return 1
  fi
  if ! dirty="$(_update_git status --porcelain --untracked-files=no)"; then
    log_error "Could not read the state of $XX_REPO_DIR. Run 'git -C $XX_REPO_DIR status' to see why."
    return 1
  fi
  if [ -n "$dirty" ]; then
    printf 'There are changes in %s that you made yourself, and updating could overwrite them.\nSave or undo them (see: git -C %s status), then run %s update again.\n' "$XX_REPO_DIR" "$XX_REPO_DIR" "$XX_PREFIX" >&2
    return 1
  fi
}

_update_fetch() {
  # https only. GIT_ALLOW_PROTOCOL is removed from git's environment so a user's own setting
  # cannot widen this. XX_UPDATE_TEST_FILE_REMOTE=1 (TEST-ONLY: honoured just under bats) lets
  # the unit tests fetch from a local file remote.
  local -a allow=(-c protocol.allow=never -c protocol.https.allow=always)
  if [ "${XX_UPDATE_TEST_FILE_REMOTE:-}" = 1 ] && [ -n "${BATS_TEST_FILENAME:-}" ]; then
    allow+=(-c protocol.file.allow=always)
  fi
  if ! ui_spin "Checking for new versions" run_logged env -u GIT_ALLOW_PROTOCOL git -C "$XX_REPO_DIR" "${allow[@]}" \
      fetch --tags --prune --prune-tags --quiet origin; then
    printf 'Could not download the list of versions. Updates are only fetched over https, so check your internet connection and that the project address in %s starts with https://, then try again. Details: %s log\n' "$XX_REPO_DIR" "$XX_PREFIX" >&2
    return 1
  fi
}

# _update_checkout <tag|commit>: detached checkout, output to the log.
_update_checkout() {
  local ref="$1"
  if [[ "$ref" =~ $_update_tag_re ]]; then ref="refs/tags/$ref"; fi
  if ! run_logged git -C "$XX_REPO_DIR" checkout --quiet --detach "$ref"; then
    printf 'Could not switch to %s. Details: %s log\n' "$1" "$XX_PREFIX" >&2
    return 1
  fi
}

_update_write_prev() { # atomic write of $XX_STATE_DIR/prev_tag
  if ! write_atomic "$XX_STATE_DIR/prev_tag" printf '%s\n' "$1"; then
    log_error "Could not save the previous version. Check free disk space and retry."
    return 1
  fi
}

# _update_up_to_date <current> <newest>
_update_up_to_date() {
  local top
  if [[ "$1" =~ $_update_tag_re ]]; then
    top="$(printf '%s\n%s\n' "$1" "$2" | sort -V | tail -n 1)"
    [ "$top" = "$1" ]
  else
    [ "$1" = "$(_update_git rev-parse "refs/tags/$2^{commit}")" ]
  fi
}

# _update_stale_ids: installed apps whose catalog version differs from the recorded one.
_update_stale_ids() {
  local id ver method status want
  [ -f "$XX_STATE_DIR/state.tsv" ] || return 0
  while IFS=$'\t' read -r id ver method status _; do
    [ "$status" = ok ] || continue
    # VARA is set up by `amrron vara` from your own zip, not from the catalog.
    case "$id" in vara-hf|vara-fm) continue ;; esac
    if ! want="$(run_app_ver "$id" 2>/dev/null)"; then
      # An app that left the catalog (an old state row) is skipped without a word.
      log_info "Skipped $id: it is no longer in the catalog."
      continue
    fi
    [ "$want" != float ] || continue
    [ "$want" = "$ver" ] || printf '%s\n' "$id"
  done < "$XX_STATE_DIR/state.tsv"
}

# _update_float_apps: lines "flatpak" and "apt <pkg>" for installed floating apps.
_update_float_apps() {
  local id method status pkg
  [ -f "$XX_STATE_DIR/state.tsv" ] || return 0
  while IFS=$'\t' read -r id _ _ status _; do
    [ "$status" = ok ] || continue
    method="$(cat_get "$id" method 2>/dev/null)" || continue  # already reported by _update_stale_ids
    case "$method" in
      flatpak) printf 'flatpak\n' ;;
      apt-repo)
        pkg="$(cat_get "$id" pkg)"
        if [ -z "$pkg" ] || ! cat_valid_words apt "$pkg"; then
          ui_note "Skipped $id: its catalog entry has no usable package name. Report this." >&2
          continue
        fi
        printf 'apt %s\n' "$pkg" ;;
    esac
  done < "$XX_STATE_DIR/state.tsv"
}

# _update_apps: upgrade version-pinned apps, then floating ones. rc 0 ok, 3 anything failed.
_update_apps() {
  local rc=0 ids line have_flatpak=0 w
  local -a stale=() pkgs=()
  while IFS= read -r line; do
    [ -z "$line" ] || stale+=("$line")
  done < <(_update_stale_ids)
  if [ "${#stale[@]}" -gt 0 ]; then
    ui_note "Upgrading ${#stale[@]} app(s) to the versions in this release…"
    run_install "${stale[@]}" || rc=3
  fi
  while IFS= read -r line; do
    case "$line" in
      flatpak) have_flatpak=1 ;;
      apt\ *) for w in ${line#apt }; do pkgs+=("$w"); done ;;
    esac
  done < <(_update_float_apps)
  if [ "$have_flatpak" -eq 1 ]; then
    if ui_spin "Updating Flatpak apps…" run_logged flatpak update --user -y; then
      ui_ok "Flatpak apps are up to date"
    else
      ui_fail "Flatpak apps could not be updated — check your internet connection, then run: $XX_PREFIX update --apps"
      rc=3
    fi
  fi
  if [ "${#pkgs[@]}" -gt 0 ]; then
    ids="${pkgs[*]}"
    XX_FAIL_CLASS=""
    if _m_apt_refresh force && _m_apt_sudo DEBIAN_FRONTEND=noninteractive apt-get install --only-upgrade -y "${pkgs[@]}"; then
      ui_ok "Apps from extra package sources are up to date ($ids)"
    else
      ui_fail "Could not upgrade $ids — ${RUNNER_REASON[${XX_FAIL_CLASS:-unknown}]:-${RUNNER_REASON[unknown]}} Then run: $XX_PREFIX update --apps"
      rc=3
    fi
  fi
  return "$rc"
}

_update_post() { # <prev|"">
  local rc=0 now
  log_mark_latest
  if [ -n "${1:-}" ]; then
    now="$(_update_current)" || now="?"
    ui_ok "Updated from $(_update_short "$1") to $(_update_short "$now")"
    uc_clear
  fi
  # The weekly update notice: switched on here too, so existing installs get it.
  uc_ensure
  # The Conky panel's config is rewritten so it has this version's rows (the Update row).
  if [ "$(state_get conky status 2>/dev/null)" = ok ] && declare -F conky::configure >/dev/null; then
    conky::configure || ui_note "The Conky panel could not be refreshed (see: $XX_PREFIX log). Retry: $XX_PREFIX setup --only conky"
  fi
  # Menu icons (and QtTermTCP's menu entry) for apps an earlier version installed.
  if declare -F apps_menu_refresh >/dev/null; then apps_menu_refresh; fi
  _update_apps || rc=$?
  # New versions may bring new settings files: write them from your callsign and radio.
  if ! template_render_all; then
    ui_note "Some app settings (callsign, radio) could not be written; the reason is above and in: $XX_PREFIX log"
    printf "    Retry: %s user --edit   (press Enter to keep each answer; it writes the settings again)\n" "$XX_PREFIX"
  fi
  if [ "$rc" -ne 0 ]; then
    printf '\nThe new version is in place, but some apps did not upgrade (see above).\nTo try the apps again: %s update --apps\nTo go back to the previous version: %s update --rollback\n' "$XX_PREFIX" "$XX_PREFIX" >&2
  else
    ui_ok "All up to date."
  fi
  return "$rc"
}

_update_rollback() {
  local prev
  if [ ! -s "$XX_STATE_DIR/prev_tag" ]; then
    printf 'Nothing to roll back to — no earlier version is recorded (that happens after an update).\n' >&2
    return 1
  fi
  prev="$(head -n 1 "$XX_STATE_DIR/prev_tag")"
  if ! _update_is_ref "$prev"; then
    log_error "The saved previous version ('$prev') does not look right. Delete $XX_STATE_DIR/prev_tag and reinstall if you need an older version."
    return 1
  fi
  _update_prepare || return 1
  _update_checkout "$prev" || return 1
  ui_ok "Rolled back to $(_update_short "$prev")"
  printf 'Your installed apps were not changed. Run: %s setup   to line them up with this version.\n' "$XX_PREFIX"
}

# _update_notify_only: the weekly timer's run. Quiet: a failure is logged, never shown,
# and never an error. Writes or clears update-available; the run log stays as it is.
_update_notify_only() {
  local newest cur
  uc_enabled || return 0
  if ! _update_git rev-parse --git-dir >/dev/null 2>&1; then
    log_info "Weekly update check: this copy was not installed with git; nothing to check."
    return 0
  fi
  if ! _update_fetch 2>/dev/null; then
    log_info "Weekly update check: could not download the list of versions (offline?); it tries again next week."
    return 0
  fi
  newest="$(_update_newest)"
  cur="$(_update_current 2>/dev/null)" || return 0
  if [ -z "$newest" ] || _update_up_to_date "$cur" "$newest" 2>/dev/null; then
    uc_clear
    return 0
  fi
  if ! [[ "$cur" =~ $_update_tag_re ]] && ! _update_git merge-base --is-ancestor HEAD "refs/tags/$newest"; then
    uc_clear  # a development copy: 'update' would leave it alone
    return 0
  fi
  log_info "Weekly update check: $newest is available."
  uc_set "$newest" || return 0
  uc_notify "$newest"
  return 0
}

# _update_notify_set <on|off>
_update_notify_set() {
  case "${1:-}" in
    on)
      _kv_write "$XX_CONFIG_DIR/update.conf" UPDATE_NOTIFY=on || return 1
      if ! uc_on; then
        printf 'Could not write the weekly check'"'"'s timer files (see: %s log). Check free disk space, then run: %s update --notify on
' "$XX_PREFIX" "$XX_PREFIX" >&2
        return 1
      fi
      ui_ok "The weekly update check is on. Turn it off with: $XX_PREFIX update --notify off" ;;
    off)
      _kv_write "$XX_CONFIG_DIR/update.conf" UPDATE_NOTIFY=off || return 1
      if ! uc_off; then
        printf 'The weekly check is turned off, but its timer could not be fully removed (see: %s log). Run: %s update --notify off   again.
' "$XX_PREFIX" "$XX_PREFIX" >&2
        return 1
      fi
      ui_ok "The weekly update check is off. To check by hand: $XX_PREFIX update --check" ;;
    *)
      printf 'Use: %s update --notify on   or   %s update --notify off
' "$XX_PREFIX" "$XX_PREFIX" >&2
      return 2 ;;
  esac
}

cmd_main() {
  local mode="" newest cur oldprev
  if [ "${1:-}" = --check ] && [ "${2:-}" = --notify-only ] && [ $# -eq 2 ]; then
    _update_notify_only
    return 0
  fi
  if [ "${1:-}" = --notify ]; then
    if [ $# -ne 2 ]; then _update_notify_set ""; return; fi
    _update_notify_set "$2"
    return
  fi
  case "${1:-}" in
    "") ;;
    --check) mode=check ;;
    --rollback) mode=rollback ;;
    --apps) mode=apps ;;
    --post) mode=post ;;
    -h|--help) _update_usage; return 0 ;;
    *) printf 'Unknown option: %s\n' "$1" >&2; _update_usage >&2; return 2 ;;
  esac
  if [ "$mode" = post ]; then
    if [ $# -gt 2 ] || { [ $# -eq 2 ] && ! _update_is_ref "$2"; }; then
      printf 'Internal option --post got a bad version. Run: %s update\n' "$XX_PREFIX" >&2
      return 2
    fi
  elif [ $# -gt 1 ]; then
    printf 'Too many options: %s\n' "$*" >&2
    _update_usage >&2
    return 2
  fi

  case "$mode" in
    rollback) _update_rollback; return ;;
    apps) _update_post ""; return ;;
    post) _update_post "${2:-}"; return ;;
  esac

  if [ "$mode" != check ]; then
    _update_prepare || return 1
  elif ! _update_git rev-parse --git-dir >/dev/null 2>&1; then
    printf 'This copy of %s was not installed with git, so it cannot check for updates.\n' "$XX_NAME" >&2
    return 1
  fi
  _update_fetch || return 1
  newest="$(_update_newest)"
  if [ -z "$newest" ]; then
    printf 'No released versions were found yet, so there is nothing to update to.\n'
    return 0
  fi
  cur="$(_update_current)" || { log_error "Could not tell which version is installed. Run 'git -C $XX_REPO_DIR status'."; return 1; }
  if _update_up_to_date "$cur" "$newest"; then
    uc_clear
    ui_ok "You already have the newest version ($(_update_short "$cur"))."
    return 0
  fi
  if ! [[ "$cur" =~ $_update_tag_re ]] && ! _update_git merge-base --is-ancestor HEAD "refs/tags/$newest"; then
    printf 'This copy is a development version (%s) that is not part of release %s, so it is left alone. Check out a release yourself, or reinstall, to use releases.\n' "$(_update_short "$cur")" "$newest" >&2
    return 1
  fi
  if [ "$mode" = check ]; then
    printf 'A newer version is available: %s (you have %s). Run: %s update\n' "$newest" "$(_update_short "$cur")" "$XX_PREFIX"
    return 0
  fi
  oldprev=""
  [ ! -s "$XX_STATE_DIR/prev_tag" ] || oldprev="$(head -n 1 "$XX_STATE_DIR/prev_tag")"
  _update_write_prev "$cur" || return 1
  if ! _update_checkout "$newest"; then
    if [ -n "$oldprev" ]; then _update_write_prev "$oldprev"; else rm -f "$XX_STATE_DIR/prev_tag"; fi
    return 1
  fi
  exec "$XX_REPO_DIR/bin/dispatch" update --post "$cur"
}
