# shellcheck shell=bash
# AmRRON categories in the app menu: every installed app, sorted into sections that each
# show as their own category ("AmRRON · Digital Modes", "AmRRON · Winlink", …), so they
# are easy to find, sort together, and stay searchable.
#
# How (freedesktop menu spec): one merge file, ~/.config/menus/applications-merged/amrron.menu,
# adds one top-level submenu per section to the system menu (Cinnamon reads that folder
# through its cinnamon-applications-merged link); each gets its name and icon from
# ~/.local/share/desktop-directories/amrron-<section>.directory. Apps are listed by the file name of
# their OWN menu entry (<Filename>), so no entry is copied or edited: apt and Flatpak
# updates keep replacing their entries as usual, and each app also stays in its normal
# menu category. Rewritten from the installed apps after every install and remove; with
# nothing installed the files are removed.
# The sections are top-level on purpose: Cinnamon's menu applet (appUtils.js) lists the
# apps of sub-folders under their top folder, so nested sections would show as one category.
# Which entries belong to an app: every visible menu entry its apt/deb packages ship
# (dpkg-query -L), or that its source build has in /opt/<id>-<ver>/share/applications;
# otherwise the single best match (menu_app_entry).
# Needs lib/catalog.sh and lib/state.sh. Test override: XX_APPLICATIONS_DIRS (colon-separated).

# Section id -> name shown in the menu, and its icon (standard icon-theme names).
declare -gA _MENU_NAME=(
  [digital]="Digital Modes" [winlink]="Winlink" [packet]="Packet and APRS" [rig]="Rig Control"
  [sdr]="SDR Receivers" [mesh]="Mesh Networks" [programming]="Radio Programming"
  [propagation]="Propagation" [maps]="Maps and GPS" [comms]="Chat and Voice" [email]="Email"
  [security]="Security" [utilities]="Utilities"
)
declare -gA _MENU_ICON=(
  [digital]=audio-card [winlink]=mail-send-receive [packet]=network-wireless [rig]=preferences-system
  [sdr]=audio-input-microphone [mesh]=network-workgroup [programming]=document-edit
  [propagation]=weather-few-clouds [maps]=find-location [comms]=user-available [email]=mail-unread
  [security]=security-high [utilities]=applications-utilities
)

# menu_section <id>: the app's section: its menu field, else from its cat.
menu_section() {
  local s c
  s="$(cat_get "$1" menu)" || return 1
  if [ -z "$s" ]; then
    c="$(cat_get "$1" cat)" || return 1
    case "$c" in
      desktop) s=utilities ;;
      *) s="$c" ;;
    esac
  fi
  printf '%s\n' "$s"
}

# menu_appdirs: folders that hold menu entries, most specific first.
menu_appdirs() {
  local data="${XDG_DATA_HOME:-$HOME/.local/share}"
  printf '%s\n' "${XX_APPLICATIONS_DIRS:-$data/applications:/usr/local/share/applications:/usr/share/applications:$data/flatpak/exports/share/applications:/var/lib/flatpak/exports/share/applications}" | tr ':' '\n'
}

# menu_index: fill _SD_NAME[file name] and _SD_BIN[program] with menu entries that are
# shown in the menu (no NoDisplay/Hidden); the first folder listed wins.
menu_index() {
  local d f line ex hide grp w
  declare -gA _SD_NAME=() _SD_BIN=()
  while IFS= read -r d; do
    if [ -z "$d" ] || [ ! -d "$d" ]; then continue; fi
    for f in "$d"/*.desktop; do
      [ -f "$f" ] || continue
      ex="" hide=0 grp=""
      while IFS= read -r line || [ -n "$line" ]; do
        case "$line" in
          '['*) [ -z "$grp" ] || break; grp="$line" ;;
          Exec=*) [ -n "$ex" ] || ex="${line#Exec=}" ;;
          NoDisplay=true|Hidden=true) hide=1 ;;
        esac
      done < "$f"
      [ "$hide" = 0 ] || continue
      [ -n "${_SD_NAME[${f##*/}]+x}" ] || _SD_NAME[${f##*/}]="$f"
      # The program: the first word of Exec (after "env VAR=value" words), no folder.
      read -r -a w <<< "$ex"
      while [ "${#w[@]}" -gt 0 ] && { [ "${w[0]}" = env ] || [[ "${w[0]}" == *=* ]]; }; do w=("${w[@]:1}"); done
      [ "${#w[@]}" -gt 0 ] || continue
      w[0]="${w[0]//\"/}"; w[0]="${w[0]##*/}"
      [ -z "${w[0]}" ] || [ -n "${_SD_BIN[${w[0]}]+x}" ] || _SD_BIN[${w[0]}]="$f"
    done
  done < <(menu_appdirs)
}

# menu_app_entry <id>: the path of the app's menu entry (after menu_index): <id>.desktop,
# else the Flatpak app id's, else the one whose program is the catalog's bin. rc 1 if none.
menu_app_entry() {
  local id="$1" f="" pkg bin n
  f="${_SD_NAME[$id.desktop]:-}"
  if [ -z "$f" ] && [ "$(cat_get "$id" method 2>/dev/null)" = flatpak ]; then
    pkg="$(cat_get "$id" pkg 2>/dev/null)" || pkg=""
    [ -z "$pkg" ] || f="${_SD_NAME[$pkg.desktop]:-}"
  fi
  if [ -z "$f" ]; then
    bin="$(cat_get "$id" bin 2>/dev/null)" || bin=""
    [ -z "$bin" ] || f="${_SD_BIN[$bin]:-}"
  fi
  # A downloaded .deb made by jpackage (PFTE) adds its entry from its install script with
  # xdg-desktop-menu, as <package>-<name>.desktop, so dpkg's file list does not hold it.
  if [ -z "$f" ] && [ "$(cat_get "$id" method 2>/dev/null)" = deb ]; then
    pkg="$(cat_get "$id" pkg 2>/dev/null)" || pkg=""
    for n in "${!_SD_NAME[@]}"; do
      if [ -z "$pkg" ] || [[ "$n" != "$pkg"-*.desktop ]]; then continue; fi
      if [ -z "$f" ] || [[ "$n" < "${f##*/}" ]]; then f="${_SD_NAME[$n]}"; fi
    done
  fi
  [ -n "$f" ] || return 1
  printf '%s\n' "$f"
}

# menu_app_entries <id>: every visible menu entry of the app (after menu_index), one path
# per line. rc 1 if none.
menu_app_entries() {
  local id="$1" method pkg p f n ver found=0
  method="$(cat_get "$id" method 2>/dev/null)" || method=""
  case "$method" in
    apt|deb|apt-repo)
      pkg="$(cat_get "$id" pkg 2>/dev/null)" || pkg=""
      for p in $pkg; do
        while IFS= read -r f; do
          case "$f" in */applications/*.desktop) ;; *) continue ;; esac
          n="${f##*/}"
          [ -n "${_SD_NAME[$n]:-}" ] || continue
          printf '%s\n' "${_SD_NAME[$n]}"; found=1
        done < <(dpkg-query -L "$p" 2>/dev/null)
      done ;;
    source)
      ver="$(cat_get "$id" ver 2>/dev/null)" || ver=""
      for f in "${XX_OPT_DIR:-/opt}/$id-$ver/share/applications/"*.desktop; do
        [ -f "$f" ] || continue
        n="${f##*/}"
        [ -n "${_SD_NAME[$n]:-}" ] || continue
        printf '%s\n' "${_SD_NAME[$n]}"; found=1
      done ;;
  esac
  [ "$found" = 1 ] && return 0
  menu_app_entry "$id"
}

_menu_xml() { # _menu_xml <text>: escaped for XML
  # \& : a bare & in the replacement means "the match" in bash 5.2 (patsub_replacement).
  local s="${1//&/\&amp;}"
  s="${s//</\&lt;}"; s="${s//>/\&gt;}"; s="${s//\"/\&quot;}"
  printf '%s' "${s//\'/\&apos;}"
}

_menu_dir() { printf '%s/menus\n' "${XDG_CONFIG_HOME:-$HOME/.config}"; }
_menu_file() { printf '%s/applications-merged/%s.menu\n' "$(_menu_dir)" "$XX_PREFIX"; }
_menu_dirdir() { printf '%s/desktop-directories\n' "${XDG_DATA_HOME:-$HOME/.local/share}"; }

# _menu_directory <file> <name> <comment> <icon>: write one .directory file.
_menu_directory() {
  printf '[Desktop Entry]\nType=Directory\nName=%s\nComment=%s\nIcon=%s\n' "$2" "$3" "$4" > "$1"
}

# _menu_clean: remove our merge file and our .directory files (nothing else).
# (amrron.directory is the parent folder an earlier version wrote: always removed.)
_menu_clean() {
  local f
  rm -f "$(_menu_file)" || return 1
  for f in "$(_menu_dirdir)/$XX_PREFIX.directory" "$(_menu_dirdir)/$XX_PREFIX"-*.directory; do
    [ ! -e "$f" ] || rm -f "$f" || return 1
  done
}

# _menu_write: build the merge file and .directory files from the installed apps.
_menu_write() {
  local id f s n entries=0 file tmp ddir merged
  local -A files=() seen=()
  menu_index
  while IFS= read -r id; do
    [ -n "$id" ] || continue
    cat_get "$id" name >/dev/null 2>&1 || continue   # no longer in the catalog
    s="$(menu_section "$id")" || continue
    [ -n "${_MENU_NAME[$s]+x}" ] || s=utilities
    while IFS= read -r f; do
      [ -n "$f" ] || continue
      [ -z "${seen[${f##*/}]:-}" ] || continue
      seen[${f##*/}]=1
      files[$s]+="${f##*/}"$'\n'
      entries=$((entries + 1))
    done < <(menu_app_entries "$id")
  done < <(state_ids ok)
  # VARA's launchers, VarAC and Winlink Express (amrron vara) are not catalog installs.
  for n in "${!_SD_NAME[@]}"; do
    case "$n" in "$XX_PREFIX"-vara-*.desktop|"$XX_PREFIX"-varac.desktop|"$XX_PREFIX"-winlink-express.desktop) ;; *) continue ;; esac
    [ -z "${seen[$n]:-}" ] || continue
    seen[$n]=1
    files[winlink]+="$n"$'\n'
    entries=$((entries + 1))
  done
  if [ "$entries" = 0 ]; then
    _menu_clean
    return
  fi
  file="$(_menu_file)"
  ddir="$(_menu_dirdir)"
  merged="$(_menu_dir)/cinnamon-applications-merged"
  mkdir -p "${file%/*}" "$ddir" || return 1
  # Cinnamon makes this link itself when it starts; make it now if it is missing so the
  # folder shows up without logging out. Never replace what is there.
  if [ ! -e "$merged" ] && [ ! -L "$merged" ]; then
    ln -s "${file%/*}" "$merged" || return 1
  fi
  rm -f "$ddir/$XX_PREFIX.directory" || return 1
  tmp="$file.tmp.$$"
  {
    printf '%s\n' '<!DOCTYPE Menu PUBLIC "-//freedesktop//DTD Menu 1.0//EN"' \
      ' "http://www.freedesktop.org/standards/menu-spec/1.0/menu.dtd">' \
      "<!-- Written by $XX_PREFIX after every install and remove; your edits here are lost. -->" \
      '<Menu>' '  <Name>Applications</Name>'
    for s in $CAT_VALID_MENUS; do
      [ -n "${files[$s]:-}" ] || continue
      printf '  <Menu>\n    <Name>%s</Name>\n    <Directory>%s</Directory>\n    <Include>\n' \
        "$(_menu_xml "$XX_DISPLAY_NAME ${_MENU_NAME[$s]}")" "$(_menu_xml "$XX_PREFIX-$s.directory")"
      while IFS= read -r f; do
        [ -z "$f" ] || printf '      <Filename>%s</Filename>\n' "$(_menu_xml "$f")"
      done <<< "${files[$s]}"
      printf '    </Include>\n  </Menu>\n'
    done
    printf '%s\n' '</Menu>'
  } > "$tmp" || { rm -f "$tmp"; return 1; }
  mv -f "$tmp" "$file" || { rm -f "$tmp"; return 1; }
  for s in $CAT_VALID_MENUS; do
    f="$ddir/$XX_PREFIX-$s.directory"
    if [ -n "${files[$s]:-}" ]; then
      _menu_directory "$f" "$XX_DISPLAY_NAME · ${_MENU_NAME[$s]}" "${_MENU_NAME[$s]} programs installed by $XX_PREFIX" "${_MENU_ICON[$s]}" || return 1
    else
      rm -f "$f" || return 1
    fi
  done
}

# menu_refresh: bring the AmRRON menu categories up to date. Never fails an install: a
# problem is a note with the fix.
menu_refresh() {
  if ! _menu_write 2>>"${XX_LOG_FILE:-/dev/null}"; then
    ui_note "The $XX_DISPLAY_NAME menu categories could not be updated (see: $XX_PREFIX log). Your apps are still in their usual menu places. Fix: check that $(_menu_dir) is a folder you can write to, then run: $XX_PREFIX setup"
    return 0
  fi
  log_info "$XX_DISPLAY_NAME menu categories updated."
}
