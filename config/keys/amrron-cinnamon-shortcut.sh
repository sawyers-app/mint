#!/usr/bin/env bash
# Cinnamon keyboard shortcuts for amrron (lib/keys.sh). Run by the undo journal too, so
# it is a stand-alone script that needs nothing but gsettings.
#
#   add <name> <keys> <command>   a custom shortcut, like Keyboard > Shortcuts > Add custom
#                                 shortcut does (same name again: that one is updated)
#   del <name>                    remove the custom shortcut with that name (none: nothing to do)
#   wm-free <keys>                take <keys> off "open the window menu"
#   wm-restore <keys>             put <keys> back on "open the window menu" (once)
#   conflicts <keys> [name]       print what else uses <keys> (not the window menu, not
#                                 the custom shortcut called [name]); always exit 0
#   available                     exit 0 when Cinnamon's keyboard settings are there
#
# Cinnamon's rules (cinnamon 6.x keybindings.js and cs_keyboard.py): custom shortcuts live
# at /org/cinnamon/desktop/keybindings/custom-keybindings/customN/ and must be named
# customN (the Settings page reads N as a number); Cinnamon reloads them when the
# custom-list key changes, which is why an update toggles the "__dummy__" entry.
set -Eeuo pipefail

KB=org.cinnamon.desktop.keybindings
WM=org.cinnamon.desktop.keybindings.wm
MK=org.cinnamon.desktop.keybindings.media-keys
SLOT_SCHEMA=org.cinnamon.desktop.keybindings.custom-keybinding
SLOT_BASE=/org/cinnamon/desktop/keybindings/custom-keybindings

die() { printf 'amrron-cinnamon-shortcut: %s\n' "$*" >&2; exit 1; }

# strv_items <gvariant string list>: one item per line (items hold no quotes or commas).
strv_items() { grep -o "'[^']*'" <<< "$1" | sed "s/^'//; s/'\$//" || [ $? -eq 1 ]; }

# strv_text <items…>: the GVariant text of a string list.
strv_text() {
  local out="" i
  [ $# -gt 0 ] || { printf '@as []\n'; return 0; }
  for i in "$@"; do out+="${out:+, }'$i'"; done
  printf '[%s]\n' "$out"
}

# gv_str <text>: a GVariant string literal ('…' with \ and ' escaped).
gv_str() {
  local s="${1//\\/\\\\}"
  printf "'%s'\n" "${s//\'/\\\'}"
}

# gv_unstr <GVariant string>: the plain text back.
gv_unstr() {
  local s="$1"
  s="${s#\'}"; s="${s%\'}"
  s="${s//\\\'/\'}"
  printf '%s\n' "${s//\\\\/\\}"
}

slot() { printf '%s:%s/%s/\n' "$SLOT_SCHEMA" "$SLOT_BASE" "$1"; }

list_get() { gsettings get "$KB" custom-list; }

# find_slot <name>: the customN whose name is <name>.
find_slot() {
  local item n
  while IFS= read -r item; do
    case "$item" in ''|__dummy__) continue ;; esac
    n="$(gsettings get "$(slot "$item")" name)" || continue
    if [ "$(gv_unstr "$n")" = "$1" ]; then printf '%s\n' "$item"; return 0; fi
  done < <(strv_items "$(list_get)")
  return 1
}

# set_list <items…>
set_list() { gsettings set "$KB" custom-list "$(strv_text "$@")"; }

# toggle_dummy: change custom-list without changing a shortcut, so Cinnamon reloads them.
toggle_dummy() {
  local -a items=() out=() ; local i had=0
  mapfile -t items < <(strv_items "$(list_get)")
  for i in "${items[@]}"; do
    if [ "$i" = __dummy__ ]; then had=1; else out+=("$i"); fi
  done
  [ "$had" = 1 ] || out+=(__dummy__)
  set_list "${out[@]}"
}

cmd_add() {
  local name="$1" keys="$2" command="$3" s n=0 i
  local -a items=()
  if s="$(find_slot "$name")"; then
    gsettings set "$(slot "$s")" command "$(gv_str "$command")"
    gsettings set "$(slot "$s")" binding "$(strv_text "$keys")"
    toggle_dummy
    return 0
  fi
  mapfile -t items < <(strv_items "$(list_get)")
  while :; do
    for i in "${items[@]}"; do [ "$i" != "custom$n" ] || { n=$((n + 1)); continue 2; }; done
    break
  done
  s="custom$n"
  # The slot first, then the list: the list change is what makes Cinnamon load it.
  gsettings set "$(slot "$s")" name "$(gv_str "$name")"
  gsettings set "$(slot "$s")" command "$(gv_str "$command")"
  gsettings set "$(slot "$s")" binding "$(strv_text "$keys")"
  set_list "${items[@]}" "$s"
}

cmd_del() {
  local s k i
  local -a items=() out=()
  s="$(find_slot "$1")" || return 0
  mapfile -t items < <(strv_items "$(list_get)")
  for i in "${items[@]}"; do [ "$i" = "$s" ] || out+=("$i"); done
  set_list "${out[@]}"
  for k in name command binding; do gsettings reset "$(slot "$s")" "$k"; done
}

# same_keys <a> <b>: Cinnamon treats <Alt>space and <Alt>Space alike.
same_keys() { [ "${1,,}" = "${2,,}" ]; }

cmd_wm_free() {
  local i
  local -a items=() out=()
  mapfile -t items < <(strv_items "$(gsettings get "$WM" activate-window-menu)")
  for i in "${items[@]}"; do same_keys "$i" "$1" || out+=("$i"); done
  [ "${#out[@]}" -ne "${#items[@]}" ] || return 0
  gsettings set "$WM" activate-window-menu "$(strv_text "${out[@]}")"
}

cmd_wm_restore() {
  local i
  local -a items=()
  mapfile -t items < <(strv_items "$(gsettings get "$WM" activate-window-menu)")
  for i in "${items[@]}"; do ! same_keys "$i" "$1" || return 0; done
  gsettings set "$WM" activate-window-menu "$(strv_text "${items[@]}" "$1")"
}

cmd_conflicts() {
  local keys="$1" ours="${2:-}" schema key val i item n
  for schema in "$WM" "$MK"; do
    while read -r _ key val; do
      [ "$schema|$key" != "$WM|activate-window-menu" ] || continue
      while IFS= read -r i; do
        if [ -n "$i" ] && same_keys "$i" "$keys"; then printf '%s %s\n' "${schema##*.}" "$key"; fi
      done < <(strv_items "$val")
    done < <(gsettings list-recursively "$schema")
  done
  while IFS= read -r item; do
    case "$item" in ''|__dummy__) continue ;; esac
    n="$(gv_unstr "$(gsettings get "$(slot "$item")" name)")"
    [ "$n" != "$ours" ] || continue
    while IFS= read -r i; do
      if [ -n "$i" ] && same_keys "$i" "$keys"; then printf "custom shortcut '%s'\n" "$n"; fi
    done < <(strv_items "$(gsettings get "$(slot "$item")" binding)")
  done < <(strv_items "$(list_get)")
}

case "${1:-}" in
  add) [ $# -eq 4 ] || die "usage: add <name> <keys> <command>"; cmd_add "$2" "$3" "$4" ;;
  del) [ $# -eq 2 ] || die "usage: del <name>"; cmd_del "$2" ;;
  wm-free) [ $# -eq 2 ] || die "usage: wm-free <keys>"; cmd_wm_free "$2" ;;
  wm-restore) [ $# -eq 2 ] || die "usage: wm-restore <keys>"; cmd_wm_restore "$2" ;;
  conflicts) [ $# -ge 2 ] || die "usage: conflicts <keys> [name]"; cmd_conflicts "$2" "${3:-}" ;;
  available) gsettings get "$KB" custom-list >/dev/null 2>&1 ;;
  *) die "unknown command '${1:-}'. Use add, del, wm-free, wm-restore, conflicts or available." ;;
esac
