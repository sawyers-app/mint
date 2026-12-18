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
#   find-command <text> [name]    print "name<TAB>keys" of a custom shortcut whose command
#                                 contains <text> (not the one called [name]); exit 1 if none
#   has <name>                    exit 0 when a custom shortcut with that name exists
#   available                     exit 0 when Cinnamon's keyboard settings are there
#
# Every change is read back: without a desktop session gsettings only warns ("failed to
# commit changes to dconf") and exits 0, so a change that did not stick is an error here,
# and the undo journal keeps its row to retry.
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

# gset <schema> <key> <value>: set it, and fail when the change did not stick.
gset() {
  local before after
  before="$(gsettings get "$1" "$2")" || die "could not read $2 from $1."
  [ "$before" != "$3" ] || return 0
  gsettings set "$1" "$2" "$3" || die "could not change $2 in $1."
  after="$(gsettings get "$1" "$2")" || die "could not read $2 from $1."
  [ "$after" != "$before" ] \
    || die "the change to $2 did not stick. gsettings needs your desktop session: run this from a terminal on your desktop."
}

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
set_list() { gset "$KB" custom-list "$(strv_text "$@")"; }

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
    gset "$(slot "$s")" command "$(gv_str "$command")"
    gset "$(slot "$s")" binding "$(strv_text "$keys")"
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
  gset "$(slot "$s")" name "$(gv_str "$name")"
  gset "$(slot "$s")" command "$(gv_str "$command")"
  gset "$(slot "$s")" binding "$(strv_text "$keys")"
  set_list "${items[@]}" "$s"
}

cmd_del() {
  local s k i
  local -a items=() out=()
  s="$(find_slot "$1")" || return 0
  mapfile -t items < <(strv_items "$(list_get)")
  for i in "${items[@]}"; do [ "$i" = "$s" ] || out+=("$i"); done
  # The list change (checked) is what removes the shortcut; clearing the slot is tidying.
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
  gset "$WM" activate-window-menu "$(strv_text "${out[@]}")"
}

cmd_wm_restore() {
  local i
  local -a items=()
  mapfile -t items < <(strv_items "$(gsettings get "$WM" activate-window-menu)")
  for i in "${items[@]}"; do ! same_keys "$i" "$1" || return 0; done
  gset "$WM" activate-window-menu "$(strv_text "${items[@]}" "$1")"
}

cmd_conflicts() {
  local keys="$1" ours="${2:-}" schema schema_out key val i item n f
  {
    # Cinnamon's own keys (top level, window manager, media keys), not the window menu
    # (handled by wm-free) and not the custom-shortcut list itself.
    for schema in "$KB" "$WM" "$MK"; do
      while read -r schema_out key val; do
        case "$schema_out|$key" in "$KB|custom-list"|"$WM|activate-window-menu") continue ;; esac
        while IFS= read -r i; do
          if [ -n "$i" ] && same_keys "$i" "$keys"; then printf '%s %s\n' "${schema_out##*.}" "$key"; fi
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
    # The Cinnamon menu applet's own hotkey lives in its settings file, not in gsettings.
    for f in "${XDG_CONFIG_HOME:-$HOME/.config}"/cinnamon/spices/menu@cinnamon.org/*.json; do
      [ -f "$f" ] || continue
      if grep -qiF -- "$keys" "$f"; then printf 'menu applet hotkey (%s)\n' "${f##*/}"; fi
    done
  } | sort -u
}

cmd_find_command() {
  local text="$1" not="${2:-}" item n c b
  while IFS= read -r item; do
    case "$item" in ''|__dummy__) continue ;; esac
    n="$(gv_unstr "$(gsettings get "$(slot "$item")" name)")"
    [ "$n" != "$not" ] || continue
    c="$(gv_unstr "$(gsettings get "$(slot "$item")" command)")"
    case "$c" in *"$text"*) ;; *) continue ;; esac
    b="$(strv_items "$(gsettings get "$(slot "$item")" binding)" | head -n 1)"
    printf '%s\t%s\n' "$n" "$b"
    return 0
  done < <(strv_items "$(list_get)")
  return 1
}

case "${1:-}" in
  add) [ $# -eq 4 ] || die "usage: add <name> <keys> <command>"; cmd_add "$2" "$3" "$4" ;;
  del) [ $# -eq 2 ] || die "usage: del <name>"; cmd_del "$2" ;;
  wm-free) [ $# -eq 2 ] || die "usage: wm-free <keys>"; cmd_wm_free "$2" ;;
  wm-restore) [ $# -eq 2 ] || die "usage: wm-restore <keys>"; cmd_wm_restore "$2" ;;
  conflicts) [ $# -ge 2 ] || die "usage: conflicts <keys> [name]"; cmd_conflicts "$2" "${3:-}" ;;
  find-command) [ $# -ge 2 ] || die "usage: find-command <text> [name]"; cmd_find_command "$2" "${3:-}" ;;
  has) [ $# -eq 2 ] || die "usage: has <name>"; find_slot "$2" >/dev/null ;;
  available) gsettings get "$KB" custom-list >/dev/null 2>&1 ;;
  *) die "unknown command '${1:-}'. Use add, del, wm-free, wm-restore, conflicts, find-command, has or available." ;;
esac
