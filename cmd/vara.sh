# shellcheck shell=bash
# summary: Guided VARA HF/FM setup under Wine from a zip you downloaded
#
# amrron vara: guided VARA HF / VARA FM setup under Wine. Sourced by bin/dispatch.
#
# Adapted from AmRRON-Vara-setup.sh v1.5 by TB-14 (AmRRON), GPL-3.0:
#   https://gitlab.com/amrron/setup-scripts  (file: AmRRON-Vara-setup.sh)
# Changes from upstream: no yad dialogs; no re-hosted installers (the user supplies
# the official VARA zip; winetricks fetches the VB6 runtime from Microsoft itself);
# one private 32-bit Wine prefix under our data dir instead of ~/.wine; no sudo and
# nothing outside $HOME. See the task report for the full step-by-step mapping.
#
# Hooks for `amrron mode` (Task 16). After a successful run these exist:
#   launcher scripts   $XX_DATA_DIR/bin/amrron-vara-hf      (start VARA HF under Wine)
#                      $XX_DATA_DIR/bin/amrron-vara-fm      (start VARA FM under Wine)
#   Set AMRRON_VARA_HEADLESS=1 to run them inside xvfb-run (no window on your screen).
#   systemd user units should be named amrron-vara-hf.service / amrron-vara-fm.service
#   with ExecStart pointing at the launcher above.
#   state rows         vara-hf / vara-fm  (status ok when installed)
# Functions below that other code may call once this file is sourced:
#   vara_prefix            path of the Wine prefix
#   vara_launcher <hf|fm>  path of the launcher script

VARA_OFFICIAL_PAGE="https://rosmodem.wordpress.com/"
VARA_COM_TARGET="/dev/radio-cat"
VARA_UNZIP="${XX_UNZIP:-unzip}"  # XX_UNZIP: test hook

_vara_usage() {
  cat <<U
Usage: ${XX_PREFIX} vara [--hf | --fm] [--zip <path>] [--undo]
  --hf, --fm      which modem: VARA HF (HF radio) or VARA FM (VHF/UHF)
  --zip <path>    the VARA zip you downloaded (otherwise you are asked)
  --undo          remove the VARA Wine prefix, launchers and menu entries
VARA is not ours to share. Download it yourself from ${VARA_OFFICIAL_PAGE}
U
}

vara_prefix() { printf '%s/wine/vara\n' "$XX_DATA_DIR"; }
vara_launcher() { printf '%s/bin/%s-vara-%s\n' "$XX_DATA_DIR" "$XX_PREFIX" "$1"; }
_vara_desktop() { printf '%s/applications/%s-vara-%s.desktop\n' "${XDG_DATA_HOME:-$HOME/.local/share}" "$XX_PREFIX" "$1"; }
_vara_id() { printf 'vara-%s\n' "$1"; }
_vara_dir() { if [ "$1" = fm ]; then printf 'VARA FM\n'; else printf 'VARA\n'; fi; }
_vara_exe() { if [ "$1" = fm ]; then printf 'VARAFM.exe\n'; else printf 'VARA.exe\n'; fi; }
_vara_label() { if [ "$1" = fm ]; then printf 'VARA FM\n'; else printf 'VARA HF\n'; fi; }

# _vara_record <flavor> <ver> <status>
_vara_record() {
  state_set "$(_vara_id "$1")" "${2:-float}" manual "$3"
}

# _vara_skip <flavor|both> <why>: a skip is not a failure; exit status stays 0.
_vara_skip() {
  local f="$1" why="$2" x
  for x in hf fm; do
    [ "$f" = both ] || [ "$f" = "$x" ] || continue
    # Never overwrite a working install with "skipped".
    if [ "$(state_get "$(_vara_id "$x")" status 2>/dev/null)" = ok ]; then
      continue
    fi
    _vara_record "$x" float failed:user_skipped || return 1
  done
  ui_skip "$why"
  ui_note "No problem. Run '${XX_PREFIX} vara' whenever you have the VARA zip."
  return 0
}

# _vara_fail <flavor> <class> <message>: record the failure, say what to do, return 1.
_vara_fail() {
  _vara_record "$1" float "failed:$2" || log_warn "Could not save the failure in the state file."
  log_error "$3"
  return 1
}

# Run a command in the VARA prefix with its output going to the log.
_vara_logged() {
  run_logged env "WINEPREFIX=$(vara_prefix)" WINEARCH=win32 WINEDEBUG=-all "$@"
}

# Same, but on the screen (for VARA's own installer window).
_vara_screen() {
  env "WINEPREFIX=$(vara_prefix)" WINEARCH=win32 WINEDEBUG=-all "$@"
}

_vara_intro() {
  ui_header "VARA HF / FM setup"
  ui_note "VARA is a sound-card radio modem by EA5HVK. It is not free software and we are not allowed to hand it out, so you download it yourself."
  ui_note "Official page: ${VARA_OFFICIAL_PAGE}  (open it in your web browser)"
  ui_note "The Winlink download server blocks scripts, so a browser download is the only way."
  ui_note "Only use a zip from that official page. A zip from anywhere else could contain anything."
  ui_note "Save the zip for HF (or FM) in your Downloads folder. We do the rest."
}

_vara_flavor_from_name() {
  local n
  n="$(printf '%s' "${1##*/}" | tr '[:upper:]' '[:lower:]')"
  case "$n" in
    *fm*) printf 'fm\n' ;;
    *hf*) printf 'hf\n' ;;
    *) return 1 ;;
  esac
}

_vara_ver_from_name() {
  local n="${1##*/}"
  if [[ "$n" =~ [vV]([0-9]+(\.[0-9]+)+) ]]; then
    printf '%s\n' "${BASH_REMATCH[1]}"
  else
    printf 'user\n'
  fi
}

# _vara_find_download <flavor>: newest matching zip in ~/Downloads, if any.
_vara_find_download() {
  local up out
  [ -d "$HOME/Downloads" ] || return 1
  up="$(printf '%s' "$1" | tr '[:lower:]' '[:upper:]')"
  out="$(find "$HOME/Downloads" -maxdepth 1 -type f -iname "VARA*${up}*.zip" | sort -V | tail -n 1)" || return 1
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
}

_vara_need_unzip() {
  command -v "$VARA_UNZIP" >/dev/null 2>&1 && command -v zipinfo >/dev/null 2>&1
}

# _vara_zip_safe <zip>: 0 only if no entry is a symlink, absolute, or has a ".." component.
_vara_zip_safe() {
  local listing names
  listing="$(zipinfo "$1")" || return 1
  names="$(zipinfo -1 "$1")" || return 1
  if printf '%s\n' "$listing" | grep -q '^l'; then return 1; fi
  if printf '%s\n' "$names" | grep -Eq '(^|[/\\])\.\.([/\\]|$)|^[/\\]'; then return 1; fi
  return 0
}

_vara_ensure_tools() {
  local c
  if command -v wine >/dev/null 2>&1 && command -v winetricks >/dev/null 2>&1 \
    && command -v wineboot >/dev/null 2>&1; then
    return 0
  fi
  if [[ " $(cat_ids 2>/dev/null | tr '\n' ' ') " == *" wine "* ]]; then
    ui_note "Wine (the Windows compatibility layer) is not installed yet. Installing it first."
    run_install wine || {
      log_error "Wine did not install. See the log (${XX_PREFIX} log), fix that, then run '${XX_PREFIX} vara' again."
      return 1
    }
  fi
  for c in wine winetricks wineboot; do
    if ! command -v "$c" >/dev/null 2>&1; then
      log_error "'$c' is not installed. Run: ${XX_PREFIX} setup --only wine   then run '${XX_PREFIX} vara' again."
      return 1
    fi
  done
}

_vara_ensure_prefix() {
  local p
  p="$(vara_prefix)"
  if [ -f "$p/system.reg" ]; then
    ui_ok "Wine prefix already exists: $p"
    return 0
  fi
  mkdir -p "$p" || return 1
  ui_spin "Creating the 32-bit Wine prefix" _vara_logged wineboot -u || {
    log_error "Could not create the Wine prefix. VARA needs 32-bit Wine: run '${XX_PREFIX} setup --only wine' to add it, check '${XX_PREFIX} log', then retry."
    return 1
  }
}

# _vara_unpack_setup <zip> <workdir>: unzip and print the path of the setup program.
_vara_unpack_setup() {
  local zip="$1" work="$2" found
  run_logged "$VARA_UNZIP" -q -o -d "$work" "$zip" || return 1
  found="$(find "$work" -maxdepth 2 -type f -iname '*setup*.exe' | sort | sed -n 1p)" || return 1
  [ -n "$found" ] || return 1
  printf '%s\n' "$found"
}

# _vara_install_exe <flavor> <setup.exe>: silent install, interactive fallback, verify.
_vara_install_exe() {
  local f="$1" setup="$2" dir exe p
  dir="$(_vara_dir "$f")"
  exe="$(_vara_exe "$f")"
  p="$(vara_prefix)"
  if ! ui_spin "Installing $(_vara_label "$f") quietly" \
    _vara_logged env WINEDLLOVERRIDES=winemenubuilder.exe=d \
    wine "$setup" /VERYSILENT /SUPPRESSMSGBOXES /NORESTART "/DIR=C:\\$dir"; then
    log_warn "The quiet install reported an error; checking what was installed."
  fi
  # Inno Setup can hand over to a second process; wait until Wine is idle
  # before judging the result or starting another installer in the same prefix.
  _vara_logged wineserver -w || log_warn "Wine did not report idle; continuing."
  if [ ! -f "$p/drive_c/$dir/$exe" ]; then
    ui_note "The quiet install did not finish. Opening VARA's own installer window instead."
    ui_note "Click through it and keep the default folder (C:\\$dir). Close it when it says it is done."
    _vara_screen env WINEDLLOVERRIDES=winemenubuilder.exe=d wine "$setup" || log_warn "VARA's installer window exited with an error; checking what was installed."
    _vara_logged wineserver -w || log_warn "Wine did not report idle; continuing."
  fi
  [ -f "$p/drive_c/$dir/$exe" ]
}

_vara_write_launcher() {
  local f="$1" l p dir exe
  l="$(vara_launcher "$f")"
  p="$(vara_prefix)"
  dir="$(_vara_dir "$f")"
  exe="$(_vara_exe "$f")"
  mkdir -p "$(dirname "$l")" || return 1
  {
    printf '#!/usr/bin/env bash\n'
    printf '# Written by %s vara. Starts %s under Wine. Safe to run by hand or from systemd.\n' "$XX_PREFIX" "$(_vara_label "$f")"
    printf '# AMRRON_VARA_HEADLESS=1 runs it on a private virtual screen (needs xvfb-run).\n'
    printf 'export WINEPREFIX=%q WINEARCH=win32 WINEDEBUG=-all\n' "$p"
    printf 'cd %q || exit 1\n' "$p/drive_c/$dir"
    # shellcheck disable=SC2016  # these $-expressions belong to the generated script
    printf 'if [ "${AMRRON_VARA_HEADLESS:-}" = 1 ]; then\n'
    printf '  command -v xvfb-run >/dev/null 2>&1 || { echo "Headless mode needs xvfb-run: sudo apt install xvfb" >&2; exit 1; }\n'
    printf '  exec xvfb-run -a wine %q\n' "$exe"
    printf 'fi\n'
    printf 'exec wine %q\n' "$exe"
  } > "$l" || return 1
  chmod 755 "$l" || return 1
}

_vara_write_desktop() {
  local f="$1" d
  d="$(_vara_desktop "$f")"
  mkdir -p "$(dirname "$d")" || return 1
  cat > "$d" <<EOF || return 1
[Desktop Entry]
Type=Application
Name=$(_vara_label "$f") (Wine)
Comment=$(_vara_label "$f") radio modem, installed by ${XX_PREFIX} vara
Exec="$(vara_launcher "$f")"
Terminal=false
StartupNotify=false
Icon=applications-internet
Categories=Network;HamRadio;
EOF
}

_vara_registration_note() {
  local f="$1"
  ui_note "One-time VARA registration (optional to start):"
  ui_note "  VARA runs for free but slowly until it is registered. A 'license key' is the code the VARA author"
  ui_note "  (EA5HVK) emails you after you pay for a registration; it is tied to your callsign."
  ui_note "  Buy it from ${VARA_OFFICIAL_PAGE}, then open $(_vara_label "$f") > Settings > Registration and type your callsign and key. You only do this once."
  ui_note "First start: in $(_vara_label "$f") open Settings > SoundCard and pick your radio's audio device."
  ui_note "Start it from the menu ('$(_vara_label "$f") (Wine)') or with: $(vara_launcher "$f")"
  ui_note "Or run a whole Winlink-over-VARA stack with: ${XX_PREFIX} mode winlink-vara"
  if [ ! -e "$VARA_COM_TARGET" ]; then
    ui_note "Note: $VARA_COM_TARGET does not exist yet. It appears once your radio cable is set up (${XX_PREFIX} radio) and plugged in."
  fi
}

_vara_undo() {
  local p f any=0
  p="$(vara_prefix)"
  if [ -z "${XX_DATA_DIR:-}" ] || [ "$p" != "$XX_DATA_DIR/wine/vara" ]; then
    log_error "Refusing to remove '$p': it is not the expected VARA folder. Nothing was changed."
    return 1
  fi
  for f in hf fm; do
    if [ -e "$(vara_launcher "$f")" ] || [ -e "$(_vara_desktop "$f")" ]; then any=1; fi
  done
  [ -d "$p" ] && any=1
  if [ "$any" = 0 ]; then
    ui_skip "VARA is not set up here. Nothing to remove."
    return 0
  fi
  if [ "${XX_YES:-}" != 1 ] && ! ui_confirm "Remove VARA (its Wine folder, launchers and menu entries)? The zip you downloaded is not touched."; then
    ui_skip "Nothing was removed."
    return 0
  fi
  rm -rf "$p" || { log_error "Could not remove $p. Close VARA, then run '${XX_PREFIX} vara --undo' again."; return 1; }
  for f in hf fm; do
    rm -f "$(vara_launcher "$f")" "$(_vara_desktop "$f")" \
      || { log_error "Could not remove the VARA $f launcher. Check permissions on $XX_DATA_DIR/bin."; return 1; }
    if state_get "$(_vara_id "$f")" status >/dev/null 2>&1; then
      _vara_record "$f" float skipped || return 1
    fi
  done
  ui_ok "VARA was removed. Run '${XX_PREFIX} vara' to set it up again."
}

# _vara_choose_flavor: print hf|fm; rc 1 on Esc.
_vara_choose_flavor() {
  local pick
  pick="$(ui_choose "Which VARA are you setting up?" "VARA HF (shortwave)" "VARA FM (VHF/UHF)")" || return 1
  case "$pick" in
    *FM*) printf 'fm\n' ;;
    *) printf 'hf\n' ;;
  esac
}

cmd_main() {
  local flavor="" zip="" have_zip=0 undo=0 pick cand work setup ver rc=0 dir
  while [ $# -gt 0 ]; do
    case "$1" in
      --hf) flavor=hf ;;
      --fm) flavor=fm ;;
      --zip)
        if [ $# -lt 2 ]; then
          printf '%s\n' "--zip needs a path, for example: --zip ~/Downloads/VARA-HF.zip" >&2
          return 2
        fi
        zip="$2"; have_zip=1; shift ;;
      --zip=*) zip="${1#--zip=}"; have_zip=1 ;;
      --undo) undo=1 ;;
      -h|--help) _vara_usage; return 0 ;;
      *)
        printf 'Unknown option: %s\n' "$1" >&2
        _vara_usage >&2
        return 2 ;;
    esac
    shift
  done

  if [ "$(id -u)" = 0 ]; then
    log_error "Run this as your normal user, not root or with sudo. VARA is installed into your own home folder."
    return 1
  fi
  log_mark_latest
  if [ "$undo" = 1 ]; then
    _vara_undo
    return
  fi

  _vara_intro

  # 1. Which modem, which zip. Asked up front so a skip costs nothing.
  if [ "$have_zip" = 1 ] && [ -z "$zip" ]; then
    _vara_skip "${flavor:-both}" "No zip given."
    return
  fi
  if [ -z "$flavor" ] && [ "$have_zip" = 1 ]; then
    flavor="$(_vara_flavor_from_name "$zip")" || flavor=""
  fi
  if [ -z "$flavor" ]; then
    flavor="$(_vara_choose_flavor)" || { _vara_skip both "Cancelled."; return; }
  fi
  if [ "$have_zip" = 0 ]; then
    pick=""
    if cand="$(_vara_find_download "$flavor")"; then
      pick="$(ui_choose "Found ${cand##*/} in your Downloads folder." "Use this file" "Choose a different file")" \
        || { _vara_skip "$flavor" "Cancelled."; return; }
    fi
    if [ "$pick" = "Use this file" ]; then
      zip="$cand"
    else
      zip="$(ui_input "Full path to the $(_vara_label "$flavor") zip you downloaded (Enter to skip)")" || zip=""
      if [[ "$zip" == \~/* ]]; then zip="$HOME/${zip:2}"; fi
      if [ -z "$zip" ]; then
        _vara_skip "$flavor" "No zip given."
        return
      fi
    fi
  fi
  # Info-ZIP tools do not understand "--", so make the path absolute: it can then never start with "-".
  case "$zip" in /*) ;; *) zip="$PWD/$zip" ;; esac
  if ! _vara_need_unzip; then
    _vara_fail "$flavor" dependency "The 'unzip' tool is missing. Run: sudo apt install unzip   then run: ${XX_PREFIX} vara --${flavor} --zip \"$zip\""
    return 1
  fi
  if [ ! -f "$zip" ] || ! "$VARA_UNZIP" -tq "$zip" >/dev/null 2>&1; then
    log_error "'$zip' is not a usable zip file. A saved web page or a half-finished download looks like this. Download the $(_vara_label "$flavor") zip again in your browser from ${VARA_OFFICIAL_PAGE} and run: ${XX_PREFIX} vara --${flavor} --zip <path>"
    return 1
  fi
  if ! _vara_zip_safe "$zip"; then
    log_error "'$zip' contains links or paths that point outside its own folder, which a real VARA zip never does. Do not use it. Download the $(_vara_label "$flavor") zip again from ${VARA_OFFICIAL_PAGE} and run: ${XX_PREFIX} vara --${flavor} --zip <path>"
    return 1
  fi
  ver="$(_vara_ver_from_name "$zip")"

  # 2. Tools and prefix.
  if ! _vara_ensure_tools; then
    _vara_fail "$flavor" dependency "Wine is not ready, so VARA was not installed. Fix the message above, then run: ${XX_PREFIX} vara --${flavor} --zip \"$zip\""
    return 1
  fi
  _vara_ensure_prefix || { _vara_fail "$flavor" dependency "The Wine prefix could not be created. Run '${XX_PREFIX} vara --${flavor} --zip \"$zip\"' to retry."; return 1; }

  # 3. Visual Basic 6 runtime + PulseAudio sound. winetricks fetches the runtime from Microsoft.
  ui_note "Installing the Visual Basic 6 runtime that VARA needs (winetricks downloads it from Microsoft; a few minutes)."
  if ! ui_spin "Installing vb6run and sound=pulse" _vara_logged winetricks -q vb6run sound=pulse; then
    _vara_fail "$flavor" unknown "winetricks could not finish (often a dropped internet connection). Check your internet, then run: ${XX_PREFIX} vara --${flavor} --zip \"$zip\"   Details: ${XX_PREFIX} log"
    return 1
  fi
  if ! ui_spin "Setting the Windows version to 7" _vara_logged winetricks -q win7; then
    _vara_fail "$flavor" unknown "winetricks could not set the Windows version. Check your internet, then run: ${XX_PREFIX} vara --${flavor} --zip \"$zip\"   Details: ${XX_PREFIX} log"
    return 1
  fi

  # 4. Unpack, install.
  work="$(mktemp -d "$XX_CACHE_DIR/vara-unzip.XXXXXX")" \
    || { _vara_fail "$flavor" disk_full "Could not make a temporary folder. Free some disk space and retry: ${XX_PREFIX} vara --${flavor} --zip \"$zip\""; return 1; }
  if setup="$(_vara_unpack_setup "$zip" "$work")"; then
    _vara_install_exe "$flavor" "$setup" || rc=$?
  else
    rc=2
  fi
  rm -rf "$work" || log_warn "Could not remove the temporary folder $work. You can delete it."
  if [ "$rc" = 2 ]; then
    _vara_fail "$flavor" unknown "That zip has no VARA setup program inside. Make sure it is the official $(_vara_label "$flavor") zip from ${VARA_OFFICIAL_PAGE}, then run: ${XX_PREFIX} vara --${flavor} --zip <path>"
    return 1
  fi
  if [ "$rc" != 0 ]; then
    _vara_fail "$flavor" unknown "$(_vara_label "$flavor") did not finish installing. Run '${XX_PREFIX} vara --${flavor} --zip \"$zip\"' to try again; details: ${XX_PREFIX} log"
    return 1
  fi
  dir="$(_vara_dir "$flavor")"
  ui_ok "$(_vara_label "$flavor") installed in C:\\$dir"

  # 5. COM port to the radio's stable name, and the focus-stealing fix.
  if ! _vara_logged wine reg add 'HKLM\Software\Wine\Ports' /v COM1 /t REG_SZ /d "$VARA_COM_TARGET" /f; then
    _vara_fail "$flavor" unknown "Could not map the radio port in Wine. Run '${XX_PREFIX} vara --${flavor} --zip \"$zip\"' to retry."
    return 1
  fi
  if ! _vara_logged wine reg add 'HKCU\Software\Wine\X11 Driver' /v UseTakeFocus /t REG_SZ /d N /f; then
    _vara_fail "$flavor" unknown "Could not set the window-focus fix in Wine. Run '${XX_PREFIX} vara --${flavor} --zip \"$zip\"' to retry."
    return 1
  fi
  ui_ok "Radio port COM1 points at $VARA_COM_TARGET; focus fix set."

  # 6. Launchers, state.
  if ! _vara_write_launcher "$flavor" || ! _vara_write_desktop "$flavor"; then
    _vara_fail "$flavor" unknown "Could not write the VARA launchers under $XX_DATA_DIR/bin and ~/.local/share/applications. Check free space and permissions, then retry."
    return 1
  fi
  _vara_record "$flavor" "$ver" ok || return 1
  ui_ok "$(_vara_label "$flavor") is ready."
  _vara_registration_note "$flavor"
}
