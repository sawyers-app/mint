# shellcheck shell=bash
# summary: Guided VARA HF/FM setup under Wine from a zip you downloaded
#
# amrron vara: guided VARA HF / VARA FM setup under Wine, plus VarAC and Winlink
# Express from installers you downloaded yourself. Sourced by bin/dispatch.
#
# Adapted from AmRRON-Vara-setup.sh v1.5 by TB-14 (AmRRON), GPL-3.0:
#   https://gitlab.com/amrron/setup-scripts  (file: AmRRON-Vara-setup.sh)
# Changes from upstream: no yad dialogs; no re-hosted installers (the user supplies
# the official VARA zip, VarAC installer and Winlink Express zip; winetricks fetches
# the VB6 runtime, pdh.dll, the common controls and .NET 4.8 from Microsoft itself,
# so no DLL or OCX file is ever copied); one private 32-bit Wine prefix under our
# data dir instead of ~/.wine, and an older VARA kept beside it in its own
# version-named prefix; no sudo and nothing outside $HOME.
#
# Hooks for `amrron mode` (Task 16). After a successful run these exist:
#   launcher scripts   $XX_DATA_DIR/bin/amrron-vara-hf      (start VARA HF under Wine)
#                      $XX_DATA_DIR/bin/amrron-vara-fm      (start VARA FM under Wine)
#   Set AMRRON_VARA_HEADLESS=1 to run them inside xvfb-run (no window on your screen).
#   systemd user units should be named amrron-vara-hf.service / amrron-vara-fm.service
#   with ExecStart pointing at the launcher above.
#   state rows         vara-hf / vara-fm  (status ok when installed)
# Also written, for the user only (no state rows, `amrron mode` does not use them):
#   amrron-vara-hf-<ver> / amrron-vara-fm-<ver>  (--keep-version), amrron-varac,
#   amrron-winlink-express. All live in $XX_DATA_DIR/bin with a menu entry each.
# Functions below that other code may call once this file is sourced:
#   vara_prefix            path of the Wine prefix
#   vara_launcher <hf|fm>  path of the launcher script

VARA_OFFICIAL_PAGE="https://rosmodem.wordpress.com/"
VARAC_OFFICIAL_PAGE="https://www.varac-hamradio.com/download"
WLE_OFFICIAL_PAGE="https://winlink.org/WinlinkExpress"
VARA_COM_TARGET="/dev/radio-cat"
VARA_UNZIP="${XX_UNZIP:-unzip}"  # XX_UNZIP: test hook
# Inno Setup log for Winlink Express, inside the prefix's C: drive.
WLE_SETUP_LOG="amrron-winlink-setup.log"

# Set by cmd_main for one run: the prefix in use, and whether this is a kept
# (side-by-side) VARA version, which never touches the vara-hf/vara-fm state rows.
_VARA_PFX=""
_VARA_KEEP=""
_VARA_FAIL_CLASS=unknown
_VARA_FLAVOR=""
_VARA_MARK=""

_vara_usage() {
  cat <<U
Usage: ${XX_PREFIX} vara [--hf | --fm] [--zip <path>] [--keep-version]
       ${XX_PREFIX} vara --varac [<path>]
       ${XX_PREFIX} vara --winlink-express [<path>]
       ${XX_PREFIX} vara --undo
  --hf, --fm      which modem: VARA HF (HF radio) or VARA FM (VHF/UHF)
  --zip <path>    the VARA zip you downloaded (otherwise you are asked)
  --keep-version  install this VARA zip beside the main one, in its own Wine folder
                  with its own menu entry (for example keep HF 4.9.0 next to a newer
                  VARA; Winlink needs the newer one from 2027-01-01)
  --varac         set up VarAC (keyboard chat over VARA) from the installer you downloaded
  --winlink-express
                  set up Winlink Express (the Windows Winlink mail program) from its zip
  --undo          remove VARA, kept versions, VarAC and Winlink Express (Wine folders,
                  launchers and menu entries)
None of these are ours to share. Download them yourself:
  VARA             ${VARA_OFFICIAL_PAGE}
  VarAC            ${VARAC_OFFICIAL_PAGE}
  Winlink Express  ${WLE_OFFICIAL_PAGE}
U
}

vara_prefix() { printf '%s/wine/vara\n' "$XX_DATA_DIR"; }
vara_launcher() { printf '%s/bin/%s-vara-%s\n' "$XX_DATA_DIR" "$XX_PREFIX" "$1"; }
# _vara_cur_prefix: the prefix this run works in (the main one unless --keep-version).
_vara_cur_prefix() { if [ -n "$_VARA_PFX" ]; then printf '%s\n' "$_VARA_PFX"; else vara_prefix; fi; }
# _vara_tool_launcher / _vara_tool_desktop <name>: launcher and menu entry for <name>
# (vara-hf, vara-hf-4.9.0, varac, winlink-express).
_vara_tool_launcher() { printf '%s/bin/%s-%s\n' "$XX_DATA_DIR" "$XX_PREFIX" "$1"; }
_vara_tool_desktop() { printf '%s/applications/%s-%s.desktop\n' "${XDG_DATA_HOME:-$HOME/.local/share}" "$XX_PREFIX" "$1"; }
_vara_id() { printf 'vara-%s\n' "$1"; }
_vara_dir() { if [ "$1" = fm ]; then printf 'VARA FM\n'; else printf 'VARA\n'; fi; }
_vara_exe() { if [ "$1" = fm ]; then printf 'VARAFM.exe\n'; else printf 'VARA.exe\n'; fi; }
_vara_label() { if [ "$1" = fm ]; then printf 'VARA FM\n'; else printf 'VARA HF\n'; fi; }

# _vara_record <flavor> <ver> <status>: a kept version never writes the main rows.
_vara_record() {
  [ -z "$_VARA_KEEP" ] || return 0
  state_set "$(_vara_id "$1")" "${2:-float}" manual "$3"
}

# _vara_skip <flavor|both|none> <why> [command]: a skip is not a failure; exit status stays 0.
_vara_skip() {
  local f="$1" why="$2" cmd="${3:-${XX_PREFIX} vara}" x
  for x in hf fm; do
    [ "$f" = both ] || [ "$f" = "$x" ] || continue
    # Never overwrite a working install with "skipped".
    if [ "$(state_get "$(_vara_id "$x")" status 2>/dev/null)" = ok ]; then
      continue
    fi
    _vara_record "$x" float failed:user_skipped || return 1
  done
  ui_skip "$why"
  ui_note "No problem. Run '$cmd' whenever you have the file."
  return 0
}

# _vara_fail <flavor> <class> <message>: record the failure, say what to do, return 1.
_vara_fail() {
  _vara_record "$1" float "failed:$2" || log_warn "Could not save the failure in the state file."
  log_error "$3"
  return 1
}

# Run a command in the current prefix with its output going to the log.
_vara_logged() {
  run_logged env "WINEPREFIX=$(_vara_cur_prefix)" WINEARCH=win32 WINEDEBUG=-all "$@"
}

# Same, but on the screen (for an installer's own window).
_vara_screen() {
  env "WINEPREFIX=$(_vara_cur_prefix)" WINEARCH=win32 WINEDEBUG=-all "$@"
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

# _vara_find_named <iname-pattern>...: newest file in ~/Downloads matching any pattern.
_vara_find_named() {
  local out args=() p
  [ -d "$HOME/Downloads" ] || return 1
  for p in "$@"; do
    [ ${#args[@]} -eq 0 ] || args+=(-o)
    args+=(-iname "$p")
  done
  out="$(find "$HOME/Downloads" -maxdepth 1 -type f \( "${args[@]}" \) | sort -V | tail -n 1)" || return 1
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
}

# _vara_pick_file <what> <iname-pattern>...: offer a match from ~/Downloads, else ask
# for a path. Prints the path; rc 1 when the user cancels or types nothing.
_vara_pick_file() {
  local what="$1" cand pick="" f
  shift
  if cand="$(_vara_find_named "$@")"; then
    pick="$(ui_choose "Found ${cand##*/} in your Downloads folder." "Use this file" "Choose a different file")" || return 1
  fi
  if [ "$pick" = "Use this file" ]; then
    f="$cand"
  else
    f="$(ui_input "Full path to the $what you downloaded (Enter to skip)")" || f=""
    if [[ "$f" == \~/* ]]; then f="$HOME/${f:2}"; fi
    [ -n "$f" ] || return 1
  fi
  printf '%s\n' "$f"
}

_vara_need_unzip() {
  command -v "$VARA_UNZIP" >/dev/null 2>&1 && command -v zipinfo >/dev/null 2>&1
}

# _vara_zip_safe <zip>: 0 only if no entry is a symlink, absolute, or has a ".." component.
_vara_zip_safe() {
  local listing names n re='(^|[/\\])\.\.([/\\]|$)|^[/\\]'
  listing="$(zipinfo "$1")" || return 1
  names="$(zipinfo -1 "$1")" || return 1
  # Matched in the shell: a here-string this big would need a temp file, which can fail.
  if has_line_prefix l "$listing"; then return 1; fi
  while IFS= read -r n; do
    if [[ $n =~ $re ]]; then return 1; fi
  done < <(printf '%s\n' "$names")
  return 0
}

# _vara_check_zip <zip> <what> <page> <retry>: rc 0 usable, 1 refused, 3 unzip missing.
_vara_check_zip() {
  local zip="$1" what="$2" page="$3" retry="$4"
  if ! _vara_need_unzip; then
    log_error "The 'unzip' tool is missing. Run: sudo apt install unzip   then run: $retry"
    return 3
  fi
  if [ ! -f "$zip" ] || ! "$VARA_UNZIP" -tq "$zip" >/dev/null 2>&1; then
    log_error "'$zip' is not a usable zip file. A saved web page or a half-finished download looks like this. Download the $what again in your browser from ${page} and run: $retry"
    return 1
  fi
  if ! _vara_zip_safe "$zip"; then
    log_error "'$zip' contains links or paths that point outside its own folder, which a real $what never does. Do not use it. Download the $what again from ${page} and run: $retry"
    return 1
  fi
}

# _vara_check_exe <exe> <what> <page> <retry>: 0 if it is a real file that starts like a
# Windows program ("MZ"). A saved web page or an empty download fails here.
_vara_check_exe() {
  local exe="$1" what="$2" page="$3" retry="$4" magic=""
  if [ -f "$exe" ] && [ ! -L "$exe" ]; then
    magic="$(head -c 2 "$exe")" || magic=""
  fi
  if [ "$magic" != MZ ]; then
    log_error "'$exe' is not a Windows installer. A saved web page or a half-finished download looks like this. Download the $what again in your browser from ${page} and run: $retry"
    return 1
  fi
}

# _vara_check_file <file> <what> <page> <retry>: .zip or .exe; same rc as _vara_check_zip.
_vara_check_file() {
  case "$(printf '%s' "${1##*/}" | tr '[:upper:]' '[:lower:]')" in
    *.zip) _vara_check_zip "$@" ;;
    *.exe) _vara_check_exe "$@" ;;
    *)
      log_error "'$1' is not a .zip or .exe file. Download the $2 from $3 and run: $4"
      return 1 ;;
  esac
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
  p="$(_vara_cur_prefix)"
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

# _vara_prepare <retry>: Wine, the prefix, and the Windows parts VARA, VarAC and
# Winlink Express rely on. winetricks downloads each part from Microsoft; already
# installed parts are skipped by winetricks itself. On failure: error printed,
# _VARA_FAIL_CLASS set, rc 1.
_vara_prepare() {
  local retry="$1"
  _VARA_FAIL_CLASS=dependency
  if ! _vara_ensure_tools; then
    log_error "Wine is not ready, so nothing was installed. Fix the message above, then run: $retry"
    return 1
  fi
  if ! _vara_ensure_prefix; then
    log_error "The Wine prefix could not be created. Run '$retry' to retry."
    return 1
  fi
  _VARA_FAIL_CLASS=unknown
  ui_note "Installing the Visual Basic 6 runtime that VARA needs (winetricks downloads it from Microsoft; a few minutes)."
  if ! ui_spin "Installing vb6run and sound=pulse" _vara_logged winetricks -q vb6run sound=pulse; then
    log_error "winetricks could not finish (often a dropped internet connection). Check your internet, then run: $retry   Details: ${XX_PREFIX} log"
    return 1
  fi
  if ! ui_spin "Setting the Windows version to 7" _vara_logged winetricks -q win7; then
    log_error "winetricks could not set the Windows version. Check your internet, then run: $retry   Details: ${XX_PREFIX} log"
    return 1
  fi
  # pdh.dll (NT4 build, 32-bit) and the VB6 common controls (MSCOMCTL.OCX). AmRRON's
  # script copied these files from its own repo; winetricks gets them from Microsoft.
  if ! ui_spin "Adding pdh.dll and the common controls (from Microsoft)" _vara_logged winetricks -q pdh_nt4 comctl32ocx; then
    log_error "winetricks could not add pdh.dll and the common controls (often a dropped internet connection). Check your internet, then run: $retry   Details: ${XX_PREFIX} log"
    return 1
  fi
}

# _vara_ndp_release: the .NET 4 "Release" number Wine's registry file holds for the
# current prefix (HKLM\Software\Microsoft\NET Framework Setup\NDP\v4\Full), in decimal.
_vara_ndp_release() {
  local f hex
  f="$(_vara_cur_prefix)/system.reg"
  [ -f "$f" ] || return 1
  hex="$(XX_SEC='[Software\\Microsoft\\NET Framework Setup\\NDP\\v4\\Full]' awk '
    index($0, ENVIRON["XX_SEC"]) == 1 { sec = 1; next }
    /^\[/ { sec = 0 }
    sec && /^"Release"=dword:[0-9a-fA-F]+/ { sub(/^"Release"=dword:/, ""); print; exit }
  ' "$f")" || return 1
  [[ "$hex" =~ ^[0-9a-fA-F]{1,8}$ ]] || return 1
  printf '%d\n' "$((16#$hex))"
}

# _vara_dotnet <retry>: .NET Framework 4.8 for VarAC and Winlink Express, from
# Microsoft via winetricks. Skipped when the prefix already has 4.8 (Release >= 528040;
# Microsoft's documented minimum for 4.8). An older 4.x is upgraded.
_vara_dotnet() {
  local rel
  if rel="$(_vara_ndp_release)" && [ "$rel" -ge 528040 ]; then
    ui_ok ".NET Framework 4.8 is already installed in the Wine prefix."
    return 0
  fi
  ui_note "Installing Microsoft .NET Framework 4.8 (winetricks downloads it from Microsoft). This is slow: often 15 to 30 minutes. Please leave it running."
  if ! ui_spin "Installing .NET Framework 4.8" _vara_logged winetricks -q dotnet48; then
    log_error "winetricks could not install .NET Framework 4.8 (often a dropped internet connection). Check your internet, then run: $1   Details: ${XX_PREFIX} log"
    return 1
  fi
}

# _vara_unpack_setup <zip> <workdir> <iname-pattern>: unzip, print the setup program's path.
_vara_unpack_setup() {
  local zip="$1" work="$2" found
  run_logged "$VARA_UNZIP" -q -o -d "$work" "$zip" || return 1
  found="$(find "$work" -maxdepth 2 -type f -iname "$3" | sort | sed -n 1p)" || return 1
  [ -n "$found" ] || return 1
  printf '%s\n' "$found"
}

# _vara_find_exe [--fresh] <name>...: path of the first program with one of these names
# on C:. --fresh: only one written during this install (its change time is after the
# marker _vara_run_setup touches; installers keep the files' original modify times,
# so ctime is the honest clock). An old copy from an earlier install does not count.
_vara_find_exe() {
  local p args=() n out fresh=()
  if [ "${1:-}" = --fresh ]; then
    shift
    [ -n "$_VARA_MARK" ] && [ -f "$_VARA_MARK" ] || return 1
    fresh=(-cnewer "$_VARA_MARK")
  fi
  p="$(_vara_cur_prefix)/drive_c"
  [ -d "$p" ] || return 1
  for n in "$@"; do
    [ ${#args[@]} -eq 0 ] || args+=(-o)
    args+=(-iname "$n")
  done
  out="$(find "$p" -maxdepth 4 -path "$p/windows" -prune -o -type f \( "${args[@]}" \) "${fresh[@]}" -print | sort | sed -n 1p)" || return 1
  [ -n "$out" ] || return 1
  printf '%s\n' "$out"
}

# _vara_run_setup <label> <hint> <setup> <done-fn> -- <quiet args>...
# Quiet install, wait for Wine, check with "<done-fn> quiet"; if that fails, open the
# installer's own window (with <hint>) and check with "<done-fn> window".
# Menu-entry and web-browser helpers are off so nothing appears on the desktop and
# no web page opens (VarAC's installer otherwise opens the VARA download page).
_vara_run_setup() {
  local label="$1" hint="$2" setup="$3" done_fn="$4" ovr="winemenubuilder.exe=d;winebrowser.exe=d" rc=0
  shift 5
  _VARA_MARK="$(mktemp "$XX_CACHE_DIR/vara-install-mark.XXXXXX")" \
    || { log_error "Could not make a temporary file in $XX_CACHE_DIR. Free some disk space and retry."; return 1; }
  _vara_run_setup_inner "$label" "$hint" "$setup" "$done_fn" "$ovr" "$@" || rc=$?
  rm -f "$_VARA_MARK" || log_warn "Could not remove the temporary file $_VARA_MARK. You can delete it."
  _VARA_MARK=""
  return "$rc"
}

_vara_run_setup_inner() {
  local label="$1" hint="$2" setup="$3" done_fn="$4" ovr="$5"
  shift 5
  if ! ui_spin "Installing $label quietly" \
    _vara_logged env "WINEDLLOVERRIDES=$ovr" wine "$setup" "$@"; then
    log_warn "The quiet install reported an error; checking what was installed."
  fi
  # Inno Setup can hand over to a second process; wait until Wine is idle
  # before judging the result or starting another installer in the same prefix.
  _vara_logged wineserver -w || log_warn "Wine did not report idle; continuing."
  "$done_fn" quiet && return 0
  ui_note "The quiet install did not finish. Opening the $label installer window instead."
  ui_note "$hint"
  _vara_screen env "WINEDLLOVERRIDES=$ovr" wine "$setup" || log_warn "The $label installer window exited with an error; checking what was installed."
  _vara_logged wineserver -w || log_warn "Wine did not report idle; continuing."
  "$done_fn" window
}

# Done checks for _vara_run_setup. _VARA_FLAVOR is set by cmd_main.
_vara_done_vara() {
  [ -f "$(_vara_cur_prefix)/drive_c/$(_vara_dir "$_VARA_FLAVOR")/$(_vara_exe "$_VARA_FLAVOR")" ]
}
# VarAC (NSIS, overwrites by default): the exe must be written during this install.
_vara_done_varac() { _vara_find_exe --fresh VarAC.exe >/dev/null; }
# Winlink Express: the quiet run must also leave Inno's "Installation process succeeded."
# in a log removed before the run, which is the fresh proof here (Inno may keep an
# unchanged same-version exe, so the exe's own times prove nothing).
_vara_done_wle() {
  _vara_find_exe "RMS Express.exe" "Winlink Express.exe" >/dev/null || return 1
  [ "$1" = window ] && return 0
  grep -q "Installation process succeeded" "$(_vara_cur_prefix)/drive_c/$WLE_SETUP_LOG" 2>/dev/null
}

# _vara_log_ocx: note in the log which of the other ActiveX controls AmRRON's script
# copied (MSCOMM32, MSWINSCK, MSCHRT20; winetricks has no verb for them) are present
# after VARA's own installer ran. For the hardware test; nothing is copied.
_vara_log_ocx() {
  local s n
  s="$(_vara_cur_prefix)/drive_c/windows/system32"
  for n in mscomm32.ocx mswinsck.ocx mschrt20.ocx; do
    if [ -n "$(find "$s" -maxdepth 1 -iname "$n" 2>/dev/null | sed -n 1p)" ]; then
      log_info "VARA support control $n is present in the Wine prefix."
    else
      log_info "VARA support control $n is not in the Wine prefix. If VARA reports it missing, see docs/hardware-test.md."
    fi
  done
}

# _vara_write_launcher <name> <label> <linux-dir> <exe>: script that starts <exe> in the
# current prefix. Safe to run by hand or from systemd.
_vara_write_launcher() {
  local l p
  l="$(_vara_tool_launcher "$1")"
  p="$(_vara_cur_prefix)"
  mkdir -p "$(dirname "$l")" || return 1
  {
    printf '#!/usr/bin/env bash\n'
    printf '# Written by %s vara. Starts %s under Wine. Safe to run by hand or from systemd.\n' "$XX_PREFIX" "$2"
    printf '# AMRRON_VARA_HEADLESS=1 runs it on a private virtual screen (needs xvfb-run).\n'
    printf 'export WINEPREFIX=%q WINEARCH=win32 WINEDEBUG=-all\n' "$p"
    printf 'cd %q || exit 1\n' "$3"
    # shellcheck disable=SC2016  # these $-expressions belong to the generated script
    printf 'if [ "${AMRRON_VARA_HEADLESS:-}" = 1 ]; then\n'
    printf '  command -v xvfb-run >/dev/null 2>&1 || { echo "Headless mode needs xvfb-run: sudo apt install xvfb" >&2; exit 1; }\n'
    printf '  exec xvfb-run -a wine %q\n' "$4"
    printf 'fi\n'
    printf 'exec wine %q\n' "$4"
  } > "$l" || return 1
  chmod 755 "$l" || return 1
}

# _vara_write_desktop <name> <label> <comment>: menu entry for the launcher <name>.
_vara_write_desktop() {
  local d
  d="$(_vara_tool_desktop "$1")"
  mkdir -p "$(dirname "$d")" || return 1
  cat > "$d" <<EOF || return 1
[Desktop Entry]
Type=Application
Name=$2 (Wine)
Comment=$3, installed by ${XX_PREFIX} vara
Exec="$(_vara_tool_launcher "$1")"
Terminal=false
StartupNotify=false
Icon=applications-internet
Categories=Network;HamRadio;
EOF
}

# _vara_write_entry <name> <label> <comment> <program-path>: launcher + menu entry.
_vara_write_entry() {
  _vara_write_launcher "$1" "$2" "$(dirname "$4")" "$(basename "$4")" \
    && _vara_write_desktop "$1" "$2" "$3"
}

_vara_registration_note() {
  local f="$1" label="$2" name="$3"
  ui_note "One-time VARA registration (optional to start):"
  ui_note "  VARA runs for free but slowly until it is registered. A 'license key' is the code the VARA author"
  ui_note "  (EA5HVK) emails you after you pay for a registration; it is tied to your callsign."
  ui_note "  Buy it from ${VARA_OFFICIAL_PAGE}, then open $label > Settings > Registration and type your callsign and key. You only do this once."
  ui_note "First start: in $label open Settings > SoundCard and pick your radio's audio device."
  ui_note "Start it from the menu ('$label (Wine)') or with: $(_vara_tool_launcher "$name")"
  if [ -n "$_VARA_KEEP" ]; then
    ui_note "This copy is kept beside your main $(_vara_label "$f"). Run only one VARA at a time: they share the same network ports."
    ui_note "From 2027-01-01 Winlink gateways need the newer VARA. Use this copy for nets that still use $label, and the main one for Winlink."
  else
    ui_note "Or run a whole Winlink-over-VARA stack with: ${XX_PREFIX} mode winlink-vara"
  fi
  if [ ! -e "$VARA_COM_TARGET" ]; then
    ui_note "Note: $VARA_COM_TARGET does not exist yet. It appears once your radio cable is set up (${XX_PREFIX} radio) and plugged in."
  fi
}

# _vara_kept_prefixes: existing kept-version prefixes, one per line.
_vara_kept_prefixes() {
  local d
  for d in "$XX_DATA_DIR"/wine/vara-hf-* "$XX_DATA_DIR"/wine/vara-fm-*; do
    [ -d "$d" ] || continue
    [[ "${d##*/}" =~ ^vara-(hf|fm)-[0-9]+(\.[0-9]+)+$ ]] || continue
    printf '%s\n' "$d"
  done
}

# _vara_entry_names: every launcher name we may have written that exists now.
_vara_entry_names() {
  local f n
  for n in vara-hf vara-fm varac winlink-express; do
    if [ -e "$(_vara_tool_launcher "$n")" ] || [ -e "$(_vara_tool_desktop "$n")" ]; then printf '%s\n' "$n"; fi
  done
  for f in "$XX_DATA_DIR/bin/$XX_PREFIX"-vara-hf-* "$XX_DATA_DIR/bin/$XX_PREFIX"-vara-fm-* \
    "${XDG_DATA_HOME:-$HOME/.local/share}/applications/$XX_PREFIX"-vara-hf-*.desktop \
    "${XDG_DATA_HOME:-$HOME/.local/share}/applications/$XX_PREFIX"-vara-fm-*.desktop; do
    [ -e "$f" ] || continue
    n="${f##*/}"; n="${n%.desktop}"; n="${n#"$XX_PREFIX"-}"
    [[ "$n" =~ ^vara-(hf|fm)-[0-9]+(\.[0-9]+)+$ ]] && printf '%s\n' "$n"
  done | sort -u
}

# _vara_launchers_changed: after a launcher was added or removed, bring the AmRRON menu
# categories (lib/menu.sh) and, for users who said yes to desktop shortcuts, the desktop
# (cmd/setup.sh: it prunes dead shortcuts, then adds new ones) up to date. Never fails the run.
_vara_launchers_changed() {
  if declare -F menu_refresh >/dev/null; then menu_refresh; fi
  if [ "$(head -n 1 "$XX_STATE_DIR/desktop-shortcuts" 2>/dev/null)" = yes ]; then
    "$XX_REPO_DIR/bin/dispatch" setup --desktop-shortcuts \
      || ui_note "The desktop shortcut could not be updated. Run: $XX_PREFIX setup --desktop-shortcuts"
  fi
  return 0
}

_vara_undo() {
  local p f d n any=0 kept names
  p="$(vara_prefix)"
  if [ -z "${XX_DATA_DIR:-}" ] || [ "$p" != "$XX_DATA_DIR/wine/vara" ]; then
    log_error "Refusing to remove '$p': it is not the expected VARA folder. Nothing was changed."
    return 1
  fi
  kept="$(_vara_kept_prefixes)" || return 1
  names="$(_vara_entry_names)" || return 1
  if [ -d "$p" ] || [ -n "$kept" ] || [ -n "$names" ]; then any=1; fi
  if [ "$any" = 0 ]; then
    ui_skip "VARA is not set up here. Nothing to remove."
    return 0
  fi
  if [ "${XX_YES:-}" != 1 ] && ! ui_confirm "Remove VARA, any kept VARA versions, VarAC and Winlink Express (their Wine folders, launchers and menu entries)? The files you downloaded are not touched."; then
    ui_skip "Nothing was removed."
    return 0
  fi
  if [ -d "$p" ]; then
    rm -rf "$p" || { log_error "Could not remove $p. Close VARA, then run '${XX_PREFIX} vara --undo' again."; return 1; }
  fi
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    rm -rf "$d" || { log_error "Could not remove $d. Close VARA, then run '${XX_PREFIX} vara --undo' again."; return 1; }
  done <<< "$kept"
  while IFS= read -r n; do
    [ -n "$n" ] || continue
    rm -f "$(_vara_tool_launcher "$n")" "$(_vara_tool_desktop "$n")" \
      || { log_error "Could not remove the $n launcher. Check permissions on $XX_DATA_DIR/bin."; return 1; }
  done <<< "$names"
  for f in hf fm; do
    if state_get "$(_vara_id "$f")" status >/dev/null 2>&1; then
      _vara_record "$f" float skipped || return 1
    fi
  done
  _vara_launchers_changed
  ui_ok "VARA was removed. Run '${XX_PREFIX} vara' to set it up again."
}

# _vara_choose_target: print hf|fm|varac|wle; rc 1 on Esc.
_vara_choose_target() {
  local pick
  pick="$(ui_choose "What are you setting up?" "VARA HF (shortwave)" "VARA FM (VHF/UHF)" \
    "VarAC (keyboard chat over VARA)" "Winlink Express (Windows Winlink mail)")" || return 1
  case "$pick" in
    VarAC*) printf 'varac\n' ;;
    Winlink*) printf 'wle\n' ;;
    *FM*) printf 'fm\n' ;;
    *) printf 'hf\n' ;;
  esac
}

# _vara_extra <varac|wle> <file or empty> <file given 0|1>: VarAC or Winlink Express
# from the installer the user downloaded, into the main VARA prefix.
_vara_extra() {
  local what="$1" file="$2" given="$3" label page opt pats inner name comment setup="" work="" rc=0 exe crc=0
  if [ "$what" = varac ]; then
    label="VarAC"; page="$VARAC_OFFICIAL_PAGE"; opt="--varac"
    pats=("VarAC*.exe" "VarAC*.zip"); inner="VarAC*.exe"; name=varac
    comment="VarAC keyboard chat over VARA"
  else
    label="Winlink Express"; page="$WLE_OFFICIAL_PAGE"; opt="--winlink-express"
    pats=("*Winlink*Express*.zip" "*Winlink*Express*.exe"); inner="*Winlink*Express*.exe"; name=winlink-express
    comment="Winlink Express mail over VARA, ARDOP or packet"
  fi
  ui_header "$label setup"
  ui_note "$label is free Windows software, but it is not ours to share, so you download it yourself."
  ui_note "Official page: ${page}  (open it in your web browser). Only use a file from that page."
  ui_note "Save the installer (.exe or .zip) in your Downloads folder. We do the rest."
  if [ "$given" = 0 ]; then
    file="$(_vara_pick_file "$label installer" "${pats[@]}")" \
      || { _vara_skip none "No $label installer given." "${XX_PREFIX} vara $opt"; return 0; }
  elif [ -z "$file" ]; then
    _vara_skip none "No $label installer given." "${XX_PREFIX} vara $opt"
    return 0
  fi
  if [[ "$file" == \~/* ]]; then file="$HOME/${file:2}"; fi
  case "$file" in /*) ;; *) file="$PWD/$file" ;; esac
  local retry="${XX_PREFIX} vara $opt \"$file\""
  _vara_check_file "$file" "$label installer" "$page" "$retry" || return 1

  _vara_prepare "$retry" || return 1
  _vara_dotnet "$retry" || return 1

  if [[ "$file" == *.[Zz][Ii][Pp] ]]; then
    work="$(mktemp -d "$XX_CACHE_DIR/vara-unzip.XXXXXX")" \
      || { log_error "Could not make a temporary folder. Free some disk space and retry: $retry"; return 1; }
    setup="$(_vara_unpack_setup "$file" "$work" "$inner")" || rc=2
  else
    setup="$file"
  fi
  if [ "$rc" = 0 ]; then
    if [ "$what" = varac ]; then
      # VarAC's installer is NSIS: /S is its quiet switch.
      _vara_run_setup "$label" "Click through it and keep the default folder. Close it when it says it is done." \
        "$setup" _vara_done_varac -- /S || crc=$?
    else
      rm -f "$(_vara_cur_prefix)/drive_c/$WLE_SETUP_LOG" || log_warn "Could not clear the old Winlink Express setup log."
      _vara_run_setup "$label" "Click through it and keep the default folder. Close it when it says it is done." \
        "$setup" _vara_done_wle -- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART "/LOG=C:\\$WLE_SETUP_LOG" || crc=$?
    fi
  fi
  if [ -n "$work" ]; then
    rm -rf "$work" || log_warn "Could not remove the temporary folder $work. You can delete it."
  fi
  if [ "$rc" = 2 ]; then
    log_error "That zip has no $label setup program inside. Make sure it is the official $label download from ${page}, then run: ${XX_PREFIX} vara $opt <path>"
    return 1
  fi
  if [ "$crc" != 0 ]; then
    log_error "$label did not finish installing. Run '$retry' to try again; details: ${XX_PREFIX} log (Winlink Express also writes C:\\$WLE_SETUP_LOG in the Wine folder)."
    return 1
  fi
  if [ "$what" = varac ]; then
    exe="$(_vara_find_exe VarAC.exe)" || { log_error "VarAC.exe was not found after the install. Run '$retry' to try again."; return 1; }
  else
    exe="$(_vara_find_exe "RMS Express.exe" "Winlink Express.exe")" || { log_error "Winlink Express was not found after the install. Run '$retry' to try again."; return 1; }
  fi
  if ! _vara_write_entry "$name" "$label" "$comment" "$exe"; then
    log_error "Could not write the $label launcher under $XX_DATA_DIR/bin and ~/.local/share/applications. Check free space and permissions, then run: $retry"
    return 1
  fi
  ui_ok "$label is ready. Start it from the menu ('$label (Wine)') or with: $(_vara_tool_launcher "$name")"
  _vara_launchers_changed
  if [ ! -x "$(vara_launcher hf)" ] && [ ! -x "$(vara_launcher fm)" ]; then
    ui_note "$label uses the VARA modem, which is not set up yet. Run: ${XX_PREFIX} vara --hf"
  fi
  ui_note "Radio keying: only one program may use the radio's cable (${VARA_COM_TARGET}), and while '${XX_PREFIX} mode' runs that is rigctld. If $label's rig settings offer Hamlib / rigctld over the network, use 127.0.0.1 port 4532; otherwise use VOX. Do not point $label or VARA at COM1 while rigctld is running."
  if [ "$what" = varac ]; then
    ui_note "Important: in VarAC open Settings > Misc and tick 'Linux Compatible Mode'. VarAC needs it under Wine."
    ui_note "In VarAC's VARA settings, point it at C:\\VARA\\VARA.exe (same Wine folder) and pick your sound card in VARA on first start."
  else
    ui_note "In Winlink Express choose a 'VARA HF Winlink' session; in its Settings point it at C:\\VARA\\VARA.exe (same Wine folder). Leave the session's radio control off (VOX) while rigctld is running."
  fi
}

cmd_main() {
  local flavor="" zip="" have_zip=0 undo=0 keep=0 extra="" extra_file="" extra_given=0
  local work setup ver rc=0 dir label name retry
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
      --keep-version) keep=1 ;;
      --varac|--winlink-express)
        if [ "$1" = --varac ]; then extra=varac; else extra=wle; fi
        if [ $# -ge 2 ] && [[ "$2" != --* ]]; then extra_file="$2"; extra_given=1; shift; fi ;;
      --varac=*) extra=varac; extra_file="${1#--varac=}"; extra_given=1 ;;
      --winlink-express=*) extra=wle; extra_file="${1#--winlink-express=}"; extra_given=1 ;;
      --undo) undo=1 ;;
      -h|--help) _vara_usage; return 0 ;;
      *)
        printf 'Unknown option: %s\n' "$1" >&2
        _vara_usage >&2
        return 2 ;;
    esac
    shift
  done
  if [ -n "$extra" ] && { [ "$keep" = 1 ] || [ -n "$flavor" ] || [ "$have_zip" = 1 ]; }; then
    printf '%s\n' "--varac and --winlink-express take their own file; use them without --hf, --fm, --zip or --keep-version." >&2
    _vara_usage >&2
    return 2
  fi

  if [ "$(id -u)" = 0 ]; then
    log_error "Run this as your normal user, not root or with sudo. VARA is installed into your own home folder."
    return 1
  fi
  log_mark_latest
  if [ "$undo" = 1 ]; then
    _vara_undo
    return
  fi
  if [ -n "$extra" ]; then
    _vara_extra "$extra" "$extra_file" "$extra_given"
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
    flavor="$(_vara_choose_target)" || { _vara_skip both "Cancelled."; return; }
    case "$flavor" in
      varac|wle)
        [ "$keep" = 0 ] || { log_error "--keep-version is only for VARA HF or FM zips. Run: ${XX_PREFIX} vara --hf --keep-version"; return 2; }
        _vara_extra "$flavor" "" 0
        return ;;
    esac
  fi
  if [ "$keep" = 1 ]; then _VARA_KEEP=1; fi
  if [ "$have_zip" = 0 ]; then
    zip="$(_vara_pick_file "$(_vara_label "$flavor") zip" "VARA*$(printf '%s' "$flavor" | tr '[:lower:]' '[:upper:]')*.zip")" \
      || { _vara_skip "$flavor" "No zip given."; return; }
  fi
  # Info-ZIP tools do not understand "--", so make the path absolute: it can then never start with "-".
  case "$zip" in /*) ;; *) zip="$PWD/$zip" ;; esac
  label="$(_vara_label "$flavor")"
  retry="${XX_PREFIX} vara --${flavor}$([ "$keep" = 0 ] || printf ' --keep-version') --zip \"$zip\""
  _vara_check_zip "$zip" "$label zip" "$VARA_OFFICIAL_PAGE" "$retry" || rc=$?
  if [ "$rc" = 3 ]; then
    _vara_record "$flavor" float failed:dependency || log_warn "Could not save the failure in the state file."
    return 1
  fi
  [ "$rc" = 0 ] || return 1
  ver="$(_vara_ver_from_name "$zip")"
  name="vara-$flavor"
  if [ "$keep" = 1 ]; then
    if [ "$ver" = user ]; then
      log_error "--keep-version needs the version in the zip's name, like 'VARA HF v4.9.0 setup.zip', to name the kept copy. Rename the zip that way and run: ${XX_PREFIX} vara --${flavor} --keep-version --zip <path>"
      return 1
    fi
    _VARA_PFX="$(vara_prefix)-$flavor-$ver"
    name="vara-$flavor-$ver"
    label="$label $ver"
    ui_note "Keeping $label beside your main $(_vara_label "$flavor"), in its own Wine folder: $_VARA_PFX"
  fi

  # 2. Tools, prefix, VB6 runtime, sound, Windows 7, pdh.dll and the common controls.
  _vara_prepare "$retry" || { _vara_record "$flavor" float "failed:$_VARA_FAIL_CLASS" || log_warn "Could not save the failure in the state file."; return 1; }

  # 3. Unpack, install.
  work="$(mktemp -d "$XX_CACHE_DIR/vara-unzip.XXXXXX")" \
    || { _vara_fail "$flavor" disk_full "Could not make a temporary folder. Free some disk space and retry: $retry"; return 1; }
  dir="$(_vara_dir "$flavor")"
  _VARA_FLAVOR="$flavor"
  if setup="$(_vara_unpack_setup "$zip" "$work" '*setup*.exe')"; then
    _vara_run_setup "$label" "Click through it and keep the default folder (C:\\$dir). Close it when it says it is done." \
      "$setup" _vara_done_vara -- /VERYSILENT /SUPPRESSMSGBOXES /NORESTART "/DIR=C:\\$dir" || rc=$?
  else
    rc=2
  fi
  rm -rf "$work" || log_warn "Could not remove the temporary folder $work. You can delete it."
  if [ "$rc" = 2 ]; then
    _vara_fail "$flavor" unknown "That zip has no VARA setup program inside. Make sure it is the official $(_vara_label "$flavor") zip from ${VARA_OFFICIAL_PAGE}, then run: ${XX_PREFIX} vara --${flavor} --zip <path>"
    return 1
  fi
  if [ "$rc" != 0 ]; then
    _vara_fail "$flavor" unknown "$label did not finish installing. Run '$retry' to try again; details: ${XX_PREFIX} log"
    return 1
  fi
  ui_ok "$label installed in C:\\$dir"
  _vara_log_ocx

  # 4. COM port to the radio's stable name, and the focus-stealing fix.
  if ! _vara_logged wine reg add 'HKLM\Software\Wine\Ports' /v COM1 /t REG_SZ /d "$VARA_COM_TARGET" /f; then
    _vara_fail "$flavor" unknown "Could not map the radio port in Wine. Run '$retry' to retry."
    return 1
  fi
  if ! _vara_logged wine reg add 'HKCU\Software\Wine\X11 Driver' /v UseTakeFocus /t REG_SZ /d N /f; then
    _vara_fail "$flavor" unknown "Could not set the window-focus fix in Wine. Run '$retry' to retry."
    return 1
  fi
  ui_ok "Radio port COM1 points at $VARA_COM_TARGET; focus fix set."

  # 5. Launchers, state.
  if ! _vara_write_entry "$name" "$label" "$label radio modem" "$(_vara_cur_prefix)/drive_c/$dir/$(_vara_exe "$flavor")"; then
    _vara_fail "$flavor" unknown "Could not write the VARA launchers under $XX_DATA_DIR/bin and ~/.local/share/applications. Check free space and permissions, then retry."
    return 1
  fi
  _vara_record "$flavor" "$ver" ok || return 1
  ui_ok "$label is ready."
  _vara_launchers_changed
  _vara_registration_note "$flavor" "$label" "$name"
}
