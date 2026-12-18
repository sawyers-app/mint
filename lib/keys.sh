# shellcheck shell=bash
# Keyboard: the opt-in Caps Lock -> Hyper key (keyd), and Cinnamon keyboard shortcuts
# that apps ask for (Vicinae's Alt+Space).
#
# Hyper: keyd (a small key-remapping service, built from source as the catalog app
# "keyd") turns Caps Lock into Hyper = Ctrl+Alt+Shift+Super held at once. Off by
# default: installing keyd changes nothing; only keys_hyper_on writes /etc/keyd and
# switches the service on, all journaled in scope "hyper", so keys_hyper_off (journal
# undo) puts everything back exactly. Your own keyd setup is never touched.
#
# Shortcuts: config/keys/amrron-cinnamon-shortcut.sh does the gsettings work; each change
# is journaled (scope "install", with the app) with its undo, so removing the app takes
# its shortcut back out.
# Needs lib/core.sh, lib/ui.sh, lib/journal.sh. Test overrides: XX_KEYD_DIR,
# XX_SYSTEMD_SYSTEM_DIR, XX_STOW_TARGET.

KEYS_HYPER_LINE="Hyper is one extra modifier key: holding Caps Lock counts as Ctrl+Alt+Shift+Super, so shortcuts you make with it never clash with any program's own."

_keys_keyd_dir() { printf '%s\n' "${XX_KEYD_DIR:-/etc/keyd}"; }
_keys_conf() { printf '%s/default.conf\n' "$(_keys_keyd_dir)"; }
_keys_unit() { printf '%s/keyd.service\n' "${XX_SYSTEMD_SYSTEM_DIR:-/etc/systemd/system}"; }
keys_keyd_bin() { printf '%s/bin/keyd\n' "${XX_STOW_TARGET:-/usr/local}"; }

# keys_hyper_status: prints on or off (on = our keyd settings are in place).
keys_hyper_status() {
  if _journal_has hyper file "$(_keys_conf)"; then echo on; else echo off; fi
}

# keys_hyper_on: rc 0 on (or already on), 1 refused or failed (with the reason and a fix).
keys_hyper_on() {
  local conf unit tmp f bin
  conf="$(_keys_conf)"
  unit="$(_keys_unit)"
  bin="$(keys_keyd_bin)"
  if [ "$(keys_hyper_status)" = on ]; then
    ui_ok "Caps Lock is already your Hyper key."
    return 0
  fi
  if [ ! -x "$bin" ]; then
    ui_fail "keyd (the program that remaps Caps Lock) is not installed. Install it with: $XX_PREFIX setup --only keyd   then run: $XX_PREFIX keys --hyper on"
    return 1
  fi
  for f in "$(_keys_keyd_dir)"/*.conf; do
    [ -e "$f" ] || continue
    ui_fail "keyd already has your own settings in $f, so $XX_PREFIX leaves keyd alone. To get Hyper, add these lines to that file yourself:"
    printf '        [main]\n        capslock = layer(hyper)\n\n        [hyper:C-A-M-S]\n' >&2
    printf '    then run: sudo systemctl restart keyd\n' >&2
    return 1
  done
  if systemctl is-enabled keyd >/dev/null 2>&1; then
    ui_fail "keyd is already switched on by someone else on this computer, so $XX_PREFIX leaves it alone. Fix: turn it off with 'sudo systemctl disable --now keyd', or add the Hyper lines to its settings yourself (see 'man keyd')."
    return 1
  fi
  tmp="$(mktemp "$XX_CACHE_DIR/keyd.XXXXXX")" || { ui_fail "Could not write a temporary file. Check free disk space and retry."; return 1; }
  printf '# Written by %s ("%s keys --hyper on"). Removed by: %s keys --hyper off\n[Unit]\nDescription=key remapping daemon (keyd), for the Caps Lock Hyper key\n\n[Service]\nType=simple\nExecStart=%s\n\n[Install]\nWantedBy=multi-user.target\n' \
    "$XX_PREFIX" "$XX_PREFIX" "$XX_PREFIX" "$bin" > "$tmp" \
    || { rm -f "$tmp"; ui_fail "Could not write a temporary file. Check free disk space and retry."; return 1; }
  # Journal order matters: undo runs newest first, so the service goes off before its
  # files go, and systemd reloads last.
  if ! { journal_cmd hyper ":" "sudo systemctl daemon-reload" \
      && journal_file_install hyper "$XX_REPO_DIR/config/keys/keyd-hyper.conf" "$conf" 0644 \
      && journal_file_install hyper "$tmp" "$unit" 0644 \
      && journal_cmd hyper "sudo systemctl daemon-reload && sudo systemctl enable --now keyd" "sudo systemctl disable --now keyd"; }; then
    rm -f "$tmp"
    ui_fail "Caps Lock could not be switched to Hyper (see: $XX_PREFIX log). Run '$XX_PREFIX keys --hyper off' to undo what was done, fix the cause, then retry."
    return 1
  fi
  rm -f "$tmp"
  ui_ok "Caps Lock is now your Hyper key. $KEYS_HYPER_LINE"
  ui_note "Caps Lock no longer turns on capital letters: use Shift. Undo any time: $XX_PREFIX keys --hyper off"
  ui_note "If the keyboard ever stops responding, press Backspace+Escape+Enter together: that stops keyd and gives you the normal keyboard back."
}

# keys_hyper_off: undo everything keys_hyper_on did.
keys_hyper_off() {
  if [ "$(keys_hyper_status)" = off ] && [ -z "$(journal_list hyper)" ]; then
    ui_skip "Caps Lock is already normal; nothing to undo."
    return 0
  fi
  if ! journal_undo hyper; then
    ui_fail "Caps Lock could not be fully put back (see: $XX_PREFIX log). Fix the cause, then run: $XX_PREFIX keys --hyper off"
    return 1
  fi
  ui_ok "Caps Lock is back to normal."
}

# ---- Cinnamon shortcuts -------------------------------------------------------------------

_keys_helper() { printf '%s/config/keys/%s-cinnamon-shortcut.sh\n' "$XX_REPO_DIR" "$XX_PREFIX"; }

# _keys_helper_cmd <args…>: the helper call as one shell command line (for the journal).
_keys_helper_cmd() {
  local out a
  printf -v out 'bash %q' "$(_keys_helper)"
  for a in "$@"; do printf -v out '%s %q' "$out" "$a"; done
  printf '%s\n' "$out"
}

_keys_by_hand() { # _keys_by_hand <keys> <command>
  printf "To set it yourself: open Keyboard settings, Shortcuts, Add custom shortcut, with the command '%s', and press %s.\n" "$2" "$1"
}

# keys_shortcut_set <name> <keys> <command> [app id]: a Cinnamon custom shortcut. Alt+Space is
# taken off the window menu first (with a warning). Keys used for anything else are left
# alone (a note says what to do). Never fails an install: rc 0 unless the journal broke.
keys_shortcut_set() {
  local name="$1" keys="$2" command="$3" app="${4:-}" helper wm others pretty again
  helper="$(_keys_helper)"
  pretty="${keys//<Alt>/Alt+}"; pretty="${pretty//space/Space}"
  if ! bash "$helper" available; then
    ui_note "$name: this desktop is not Cinnamon, so no shortcut was set. $(_keys_by_hand "$pretty" "$command")"
    return 0
  fi
  if [ -z "${DBUS_SESSION_BUS_ADDRESS:-}" ]; then
    again="the install again"
    [ -z "$app" ] || again="'$XX_PREFIX setup --reinstall --only $app'"
    ui_note "$name: the $pretty shortcut can only be set from your desktop. Run $again in a terminal there. $(_keys_by_hand "$pretty" "$command")"
    return 0
  fi
  others="$(bash "$helper" conflicts "$keys" "$name")" || others=""
  if [ -n "$others" ]; then
    ui_note "$name: $pretty is already used on this computer ($(printf '%s' "$others" | tr '\n' ',' | sed 's/,$//; s/,/, /g')), so it was left as it is. $(_keys_by_hand "another key" "$command")"
    return 0
  fi
  wm="$(gsettings get org.cinnamon.desktop.keybindings.wm activate-window-menu 2>/dev/null)" || wm=""
  if [[ "${wm,,}" == *"'${keys,,}'"* ]]; then
    ui_note "$pretty used to open the window menu (Move, Resize, Close…). It now opens $name; the window menu is still there when you right-click a window's title bar."
    journal_cmd install "$(_keys_helper_cmd wm-free "$keys")" "$(_keys_helper_cmd wm-restore "$keys")" || return 1
  fi
  journal_cmd install "$(_keys_helper_cmd add "$name" "$keys" "$command")" "$(_keys_helper_cmd del "$name")" || return 1
  ui_ok "$pretty now opens $name."
}

# keys_shortcut_unset <name> <keys> <command>: undo keys_shortcut_set (the same arguments).
keys_shortcut_unset() {
  journal_cmd_uninstall install "$(_keys_helper_cmd add "$1" "$2" "$3")" || return 1
  journal_cmd_uninstall install "$(_keys_helper_cmd wm-free "$2")"
}
