# shellcheck shell=bash
# Opt-in, undoable hardening. Nothing here runs unless the user picks it in
# harden_menu (or a caller passes items to harden_apply). Easy Install never calls it.
# Every system change goes through journal_* with scope "harden"; harden_undo reverses
# exactly what we changed (a firewall or service that was already on is left alone).
# Needs lib/core.sh, lib/ui.sh, lib/journal.sh, and xx_paths_init + log_init.
# Test/path overrides: XX_HARDEN_NM_DIR, XX_HARDEN_F2B_DIR, XX_HARDEN_SSHD_DIR, XX_UFW_DEFAULTS, XX_LYNIS_REPORT.

_harden_ssh_installed() { pkg_installed openssh-server; }

# _harden_ensure_pkg <pkg>: install through the journal if missing (undo removes it).
_harden_ensure_pkg() {
  pkg_installed "$1" && return 0
  ui_note "Installing $1 first (it is not on this computer yet)."
  journal_cmd harden "sudo apt-get install -y $1" "sudo apt-get remove -y $1"
}

# _harden_service <unit>: enable --now unless it is already enabled (then undo leaves it).
_harden_service() {
  if systemctl is-enabled "$1" >/dev/null 2>&1; then
    ui_skip "$1 was already switched on; leaving it as it is."
    return 0
  fi
  journal_cmd harden "sudo systemctl enable --now $1" "sudo systemctl disable --now $1"
}

# ---- UFW -------------------------------------------------------------------

# _harden_ufwq <args…>: run ufw for output we parse. env runs INSIDE sudo (sudo's
# env_reset would strip a prefix), so the text is always English on any locale.
_harden_ufwq() { sudo env LC_ALL=C ufw "$@"; }

# _harden_ufw_prior_policy <incoming|outgoing> <active:0|1>: print deny|allow|reject as it is now.
_harden_ufw_prior_policy() {
  local dir="$1" active="$2" line pol="" f="${XX_UFW_DEFAULTS:-/etc/default/ufw}"
  if [ "$active" = 1 ]; then
    line="$(_harden_ufwq status verbose | sed -n 's/^Default: //p')"
    pol="$(printf '%s\n' "$line" | tr ',' '\n' | sed -n "s/^ *\\([a-z]*\\) ($dir).*/\\1/p" | sed -n 1p)"
  elif [ -r "$f" ]; then
    case "$dir" in incoming) line="$(sed -n 's/^DEFAULT_INPUT_POLICY="\(.*\)"/\1/p' "$f")" ;; *) line="$(sed -n 's/^DEFAULT_OUTPUT_POLICY="\(.*\)"/\1/p' "$f")" ;; esac
    case "$line" in DROP) pol=deny ;; REJECT) pol=reject ;; ACCEPT) pol=allow ;; esac
  fi
  [ -n "$pol" ] || { log_error "Could not read the current firewall default for $dir traffic. Run 'sudo ufw status verbose' to check it, then retry."; return 1; }
  printf '%s\n' "$pol"
}

# _harden_ufw_rule <ufw args…>: add the rule; journal its removal only if the rule list
# really changed (so a rule the user already had is never deleted by our undo).
_harden_ufw_rule() {
  local before after
  before="$(_harden_ufwq show added)" || { log_error "Could not read the firewall rules. Run 'sudo ufw status' to check ufw works, then retry."; return 1; }
  run_logged sudo ufw "$@" || { log_error "Firewall rule 'ufw $*' failed. See the log (latest.log), then retry."; return 1; }
  after="$(_harden_ufwq show added)" || { log_error "Could not read the firewall rules. Run 'sudo ufw status' to check ufw works, then retry."; return 1; }
  if [ "$before" = "$after" ]; then
    ui_skip "Firewall rule '$*' already existed; leaving it."
    return 0
  fi
  _journal_append harden cmd "sudo ufw $*" "sudo ufw delete $*"
}

# _harden_sshd_port: the SSH server's port (default 22).
_harden_sshd_port() {
  local port=""
  port="$(sudo sshd -T 2>/dev/null | awk '/^port / && !f { print $2; f = 1 }')" || port=""
  case "$port" in ''|*[!0-9]*) port=22 ;; esac
  printf '%s\n' "$port"
}

# _harden_ufw_ipv6: 0 if ufw is set to handle IPv6.
_harden_ufw_ipv6() {
  ! grep -qi '^IPV6=no' "${XX_UFW_DEFAULTS:-/etc/default/ufw}" 2>/dev/null
}

# _harden_ufw <ssh:0|1>
_harden_ufw() {
  local ssh="$1" active=0 pin pout net st port sshport
  _harden_ensure_pkg ufw || return 1
  st="$(_harden_ufwq status)" || { log_error "Could not read the firewall status. Run 'sudo ufw status' to check ufw works, then retry."; return 1; }
  case "$st" in *"Status: active"*) active=1 ;; esac
  pin="$(_harden_ufw_prior_policy incoming "$active")" || return 1
  pout="$(_harden_ufw_prior_policy outgoing "$active")" || return 1
  if [ "$pin" != deny ]; then
    journal_cmd harden "sudo ufw default deny incoming" "sudo ufw default $pin incoming" || return 1
  fi
  if [ "$pout" != allow ]; then
    journal_cmd harden "sudo ufw default allow outgoing" "sudo ufw default $pout outgoing" || return 1
  fi
  # LocalSend
  _harden_ufw_rule allow 53317/tcp || return 1
  _harden_ufw_rule allow 53317/udp || return 1
  # Reticulum AutoInterface: discovery UDP 29716 + data UDP 42671, local network only
  # (private IPv4 ranges + IPv6 link-local, which it uses for multicast).
  for net in 192.168.0.0/16 10.0.0.0/8 172.16.0.0/12 fe80::/10; do
    if [ "$net" = fe80::/10 ] && ! _harden_ufw_ipv6; then
      ui_note "IPv6 is off in your firewall settings, so the IPv6 local-network rules are skipped."
      continue
    fi
    for port in 29716 42671; do
      _harden_ufw_rule allow from "$net" to any port "$port" proto udp || return 1
    done
  done
  if [ "$ssh" = 1 ]; then
    sshport="$(_harden_sshd_port)"
    _harden_ufw_rule limit "$sshport/tcp" || return 1
  fi
  # Pat's web page (8080) listens on loopback only, so it needs no rule at all (unless the
  # user opens it with `amrron pat lan on`, which adds its own local-network rules below).
  if [ "$active" = 0 ]; then
    journal_cmd harden "sudo ufw --force enable" "sudo ufw disable" || return 1
  fi
  ui_ok "Firewall is on: incoming blocked except the rules above."
}

# ---- checks for features that listen on the network ------------------------

# harden_fw_fix: the Fix line shown when such a feature needs the firewall first.
harden_fw_fix() { printf "Fix: turn on the firewall with '%s harden' (choose the firewall), then try again.\n" "$XX_PREFIX"; }

# harden_fw_active: rc 0 when ufw is installed and switched on (asks ufw itself, via sudo).
harden_fw_active() {
  local st
  pkg_installed ufw || return 1
  st="$(_harden_ufwq status)" || return 1
  case "$st" in *"Status: active"*) return 0 ;; *) return 1 ;; esac
}

# _harden_fw_verbose: print `ufw status verbose` when ufw is installed, on, and refuses
# incoming connections by default (deny or reject); rc 1 otherwise (or if ufw can't be read).
_harden_fw_verbose() {
  local out def
  pkg_installed ufw || return 1
  out="$(_harden_ufwq status verbose)" || return 1
  case "$out" in *"Status: active"*) ;; *) return 1 ;; esac
  def="$(printf '%s\n' "$out" | sed -n 's/^Default: //p')"
  case "$def" in "deny (incoming)"*|"reject (incoming)"*) ;; *) return 1 ;; esac
  printf '%s\n' "$out"
}

# harden_fw_default_deny: rc 0 when ufw is installed and on and refuses incoming
# connections by default. Every feature that listens on the network needs this first.
harden_fw_default_deny() { _harden_fw_verbose >/dev/null; }

# harden_fw_ports_closed <port…>: rc 0 when harden_fw_default_deny holds and no ALLOW/LIMIT
# rule opens any of these TCP ports. It fails closed: a rule opens the ports unless its
# "To" column has a port spec ([0-9,:] with /tcp, /udp or no protocol) that holds none of
# them, or is udp only. So "Anywhere" (every port), an address-only rule ("192.168.1.5",
# "10.0.0.0/8"), an app name, and anything not recognised all count as open; an address
# followed by a port spec ("192.168.1.5 8514/tcp") is judged by the port spec.
harden_fw_ports_closed() {
  local out
  out="$(_harden_fw_verbose)" || return 1
  printf '%s\n' "$out" | XX_H_PORTS="$*" awk '
    BEGIN { n = split(ENVIRON["XX_H_PORTS"], want, " ") }
    open { next }   # decided: read the rest without stopping (no SIGPIPE for the writer)
    /^--/ { rules = 1; next }
    !rules || NF < 2 { next }
    {
      a = 0
      for (k = 1; k <= NF; k++) if ($k ~ /^(ALLOW|LIMIT|DENY|REJECT)$/) { a = k; break }
      if (a == 0) { open = 1; next }
      if ($a != "ALLOW" && $a != "LIMIT") next
      if ($1 == "Anywhere") { open = 1; next }
      spec = ""
      for (k = 1; k < a; k++) if ($k ~ /^[0-9][0-9,:]*(\/(tcp|udp))?$/) { spec = $k; break }
      if (spec == "") { open = 1; next }
      proto = ""
      if (index(spec, "/")) { proto = substr(spec, index(spec, "/") + 1); spec = substr(spec, 1, index(spec, "/") - 1) }
      if (proto == "udp") next
      m = split(spec, part, ",")
      for (i = 1; i <= m; i++) {
        lo = part[i]; hi = part[i]
        if (index(lo, ":")) { hi = substr(lo, index(lo, ":") + 1); lo = substr(lo, 1, index(lo, ":") - 1) }
        if (lo !~ /^[0-9]+$/ || hi !~ /^[0-9]+$/) { open = 1; next }
        for (j = 1; j <= n; j++) if (want[j] + 0 >= lo + 0 && want[j] + 0 <= hi + 0) { open = 1; next }
      }
    }
    END { exit open ? 1 : 0 }'
}

# ---- Pat on the local network (amrron pat lan) -------------------------------

# Private IPv4 ranges: Pat's web page listens on 0.0.0.0 (IPv4) when opened to the network.
_HARDEN_LAN_NETS="192.168.0.0/16 10.0.0.0/8 172.16.0.0/12"

# harden_pat_lan_open <port>: allow Pat's web page from the local network only. Each rule
# is journaled (scope harden) only if we added it, so `pat lan off` and harden undo remove
# exactly ours. Refused (rc 1) unless ufw is installed, on and refusing incoming connections
# by default: otherwise the page would be open to every network the computer joins.
harden_pat_lan_open() {
  local port="${1:-}" net
  [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] || { log_error "harden_pat_lan_open: '$port' is not a port number."; return 2; }
  if ! harden_fw_default_deny; then
    ui_fail "The firewall is not on (or lets all incoming connections in), so Pat's page would be open to every network this computer joins (public Wi-Fi too). $(harden_fw_fix)"
    return 1
  fi
  for net in $_HARDEN_LAN_NETS; do
    _harden_ufw_rule allow from "$net" to any port "$port" proto tcp || return 1
  done
  ui_ok "Firewall: Pat's page (port $port) is allowed from your local network only."
}

# harden_pat_lan_close <port>: remove the rules harden_pat_lan_open added (a matching rule
# the user had before is not ours and stays).
harden_pat_lan_close() {
  local port="${1:-}" net
  [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] || { log_error "harden_pat_lan_close: '$port' is not a port number."; return 2; }
  for net in $_HARDEN_LAN_NETS; do
    _harden_undo_cmd "sudo ufw allow from $net to any port $port proto tcp" \
      "sudo ufw delete allow from $net to any port $port proto tcp" || return 1
  done
}

# _harden_pat_addr_undo <config> <port>: the shell command that puts Pat back on
# localhost:<port> (mode 600). A missing file is fine, so it never blocks harden undo.
_harden_pat_addr_undo() {
  local f q
  printf -v f '%q' "$1"
  printf -v q '%q' "localhost:$2"
  # shellcheck disable=SC2016  # $f and $a belong to the undo command, expanded when it runs
  printf 'f=%s; if [ -f "$f" ]; then jq --arg a %s %s "$f" > "$f.amrron-tmp" && chmod 600 "$f.amrron-tmp" && mv -f "$f.amrron-tmp" "$f" || exit 1; systemctl --user try-restart amrron-pat.service 2>/dev/null; fi; :\n' \
    "$f" "$q" "'.http_addr = \$a'"
}

# harden_pat_lan_journal_addr <config> <port>: journal (scope harden) how to put Pat back on
# localhost, so `harden undo` never leaves Pat open after it removed the firewall rules.
harden_pat_lan_journal_addr() {
  journal_cmd harden ":" "$(_harden_pat_addr_undo "$1" "$2")"
}

# harden_pat_lan_drop_addr <config> <port>: `pat lan off` did it itself: drop that row.
harden_pat_lan_drop_addr() {
  _harden_undo_cmd ":" "$(_harden_pat_addr_undo "$1" "$2")"
}

# _harden_undo_cmd <do> <undo>: if we journaled that pair, run its undo and drop the row.
_harden_undo_cmd() {
  local f line
  f="$(_journal_file)"
  [ -f "$f" ] || return 0
  line="$(XX_J_D="$1" XX_J_U="$2" awk -F'\t' '$2 == "harden" && $3 == "cmd" && $4 == ENVIRON["XX_J_D"] && $5 == ENVIRON["XX_J_U"] { print; exit }' "$f")" \
    || { log_error "Could not read the journal. Retry."; return 1; }
  [ -n "$line" ] || return 0
  run_logged bash -c "$2" || { log_error "Command failed: $2. See the log (latest.log), fix the cause, and retry."; return 1; }
  _journal_remove_line "$line"
}

# ---- MAC address -----------------------------------------------------------

# _harden_mac <stable|random>
_harden_mac() {
  local mode="$1" dir="${XX_HARDEN_NM_DIR:-/etc/NetworkManager/conf.d}" tmp
  tmp="$(mktemp "$XX_CACHE_DIR/mac.XXXXXX")" || return 1
  printf '[device-mac-randomization]\nwifi.scan-rand-mac-address=yes\n\n[connection-mac-randomization]\nethernet.cloned-mac-address=%s\nwifi.cloned-mac-address=%s\n' "$mode" "$mode" > "$tmp" \
    || { rm -f "$tmp"; log_error "Could not write a temporary file. Check free disk space and retry."; return 1; }
  # Journaled first (undone last): after undo has removed the drop-in, restart NetworkManager once more.
  journal_cmd harden ":" "sudo systemctl restart NetworkManager" || { rm -f "$tmp"; return 1; }
  journal_file_install harden "$tmp" "$dir/99-$XX_NAME-mac.conf" 0644 || { rm -f "$tmp"; return 1; }
  rm -f "$tmp"
  run_logged sudo systemctl restart NetworkManager \
    || { log_error "NetworkManager did not restart. Run 'sudo systemctl restart NetworkManager' yourself (the Wi-Fi may drop for a moment)."; return 1; }
  ui_ok "MAC address setting '$mode' saved. Reconnect to Wi-Fi if it dropped."
}

# ---- fail2ban / opensnitch / lynis -----------------------------------------

_harden_fail2ban() {
  local dir="${XX_HARDEN_F2B_DIR:-/etc/fail2ban/jail.d}" tmp
  if ! _harden_ssh_installed; then
    ui_skip "fail2ban guards the SSH server, and no SSH server is installed here, so nothing to do."
    return 0
  fi
  _harden_ensure_pkg fail2ban || return 1
  tmp="$(mktemp "$XX_CACHE_DIR/f2b.XXXXXX")" || return 1
  printf '[sshd]\nenabled = true\n' > "$tmp" \
    || { rm -f "$tmp"; log_error "Could not write a temporary file. Check free disk space and retry."; return 1; }
  # Journaled first (undone last): once undo has removed the jail file, reload a running fail2ban.
  journal_cmd harden ":" "sudo systemctl try-reload-or-restart fail2ban" || { rm -f "$tmp"; return 1; }
  journal_file_install harden "$tmp" "$dir/99-$XX_NAME-sshd.local" 0644 || { rm -f "$tmp"; return 1; }
  rm -f "$tmp"
  if systemctl is-enabled fail2ban >/dev/null 2>&1; then
    run_logged sudo fail2ban-client reload \
      || { log_error "fail2ban did not reload. Run 'sudo fail2ban-client reload' yourself and check 'sudo fail2ban-client status sshd'."; return 1; }
  fi
  _harden_service fail2ban || return 1
  ui_ok "fail2ban is watching SSH logins."
}

_harden_opensnitch() {
  _harden_ensure_pkg opensnitch || return 1
  _harden_ensure_pkg python3-opensnitch-ui || return 1  # the pop-ups come from this GUI
  _harden_service opensnitch || return 1
  # Turning it on also brings back the tray icon at login (the catalog install removed that link).
  local auto="${XX_AUTOSTART_DIR:-/etc/xdg/autostart}/opensnitch_ui.desktop" app="${XX_OPENSNITCH_UI_DESKTOP:-/usr/share/applications/opensnitch_ui.desktop}"
  if [ -e "$app" ] && [ ! -e "$auto" ]; then
    journal_cmd harden "sudo ln -sf $app $auto" "sudo rm -f $auto" \
      || { log_error "Could not restore the OpenSnitch tray icon at login. Run 'sudo ln -s $app $auto' yourself."; return 1; }
  fi
  ui_ok "OpenSnitch is running. Expect a pop-up the first time each program goes online."
}

# lynis is a read-only audit: nothing to undo, so nothing is journaled.
_harden_lynis() {
  local report="${XX_LYNIS_REPORT:-/var/log/lynis-report.dat}"
  _harden_ensure_pkg lynis || return 1
  ui_note "Running the security audit (a few minutes). It only looks; it changes nothing."
  run_logged sudo lynis audit system --quick \
    || { log_error "The audit did not finish. See the log (latest.log), then run 'sudo lynis audit system --quick' to retry."; return 1; }
  printf '%s\n' "$report" > "$XX_STATE_DIR/lynis-report-path" \
    || { log_error "Could not save the report location. Check free disk space and retry."; return 1; }
  ui_ok "Audit done. Report: $report"
}

# ---- SSH key-only login ----------------------------------------------------

# _harden_ssh_akfiles: the authorized_keys files sshd reads for this user, one per line
# (from `sshd -T`, %h/%u/%% expanded, relative paths taken from $HOME).
_harden_ssh_akfiles() {
  local list f user="${USER:-$(id -un)}"
  list="$(sudo sshd -T 2>/dev/null | awk '/^authorizedkeysfile / && !f { $1 = ""; print; f = 1 }')" || list=""
  [ -n "${list// /}" ] || list=".ssh/authorized_keys .ssh/authorized_keys2"
  for f in $list; do
    [ "$f" != none ] || continue
    f="${f//%h/$HOME}"; f="${f//%u/$user}"; f="${f//%%/%}"
    case "$f" in /*) ;; *) f="$HOME/$f" ;; esac
    printf '%s\n' "$f"
  done
}

# _harden_ssh_has_key <file>: 0 if the file holds at least one public key line
# (options in front of the key type are allowed; comments and junk are not keys).
_harden_ssh_has_key() {
  [ -f "$1" ] || return 1
  grep -Eq '^[^#]*(^|[[:space:]])(ssh-(ed25519|rsa|dss)|ecdsa-sha2-nistp(256|384|521)|sk-ssh-ed25519@openssh\.com|sk-ecdsa-sha2-nistp256@openssh\.com)[[:space:]]+AAAA[A-Za-z0-9+/]+=*([[:space:]]|$)' "$1"
}

# _harden_ssh_writable_by_others <path>: 0 if group or others may write to it
# (sshd's StrictModes then ignores the key, so key-only login would lock the user out).
_harden_ssh_writable_by_others() {
  local m
  m="$(stat -c %a "$1" 2>/dev/null)" || return 1
  case "${m: -2:1}${m: -1}" in *[2367]*) return 0 ;; esac
  return 1
}

# _harden_ssh_no_key_help: guidance when there is no key yet. Creates an empty, private
# ~/.ssh/authorized_keys (like AmRRON's setup script) so the guide's commands just work.
_harden_ssh_no_key_help() {
  local host
  host="$(hostname 2>/dev/null)" || host="this-computer"
  if [ ! -e "$HOME/.ssh/authorized_keys" ]; then
    if (umask 077 && mkdir -p "$HOME/.ssh" && : >> "$HOME/.ssh/authorized_keys") \
      && chmod 700 "$HOME/.ssh" && chmod 600 "$HOME/.ssh/authorized_keys"; then
      ui_note "Made an empty ~/.ssh/authorized_keys for you (only you can read it)."
    else
      log_warn "Could not create ~/.ssh/authorized_keys. Run 'mkdir -p ~/.ssh && chmod 700 ~/.ssh' yourself."
    fi
  fi
  printf '%s\n' \
    "  How to add your key, from the OTHER computer you log in from:" \
    "    1. If it has no key yet, make one:   ssh-keygen -t ed25519" \
    "    2. Copy it to this computer:          ssh-copy-id ${USER:-you}@$host" \
    "    3. Log in once to test it:            ssh ${USER:-you}@$host" \
    "       (it must NOT ask for this computer's password)" \
    "    4. Then choose this item again:       ${XX_PREFIX} harden" >&2
}

# _harden_ssh_keyonly: SSH logins with a key only (no passwords). Refused unless an SSH
# server is installed and this user already has a key sshd will accept. The drop-in is
# checked with `sshd -t` and `sshd -T` BEFORE ssh is reloaded; a bad or ineffective
# config is taken straight back out, so ssh never runs with it and nobody is locked out.
_harden_ssh_keyonly() {
  local dir="${XX_HARDEN_SSHD_DIR:-/etc/ssh/sshd_config.d}" dest f found="" tmp eff reload_row=""
  local reload="sudo systemctl try-reload-or-restart ssh"
  # 00- so it is read first: sshd keeps the FIRST value it sees for a setting.
  dest="$dir/00-$XX_NAME-key-only.conf"
  if ! _harden_ssh_installed; then
    log_error "Key-only SSH login needs an SSH server, and none is installed here. Fix: install one with 'sudo apt install openssh-server', add your key, then choose this item again."
    return 1
  fi
  while IFS= read -r f; do
    if _harden_ssh_has_key "$f"; then found="$f"; break; fi
  done < <(_harden_ssh_akfiles)
  if [ -z "$found" ]; then
    log_error "No SSH key is set up for ${USER:-you} yet, so turning passwords off would lock you out. Nothing was changed. Fix: add your key first (steps below)."
    _harden_ssh_no_key_help
    return 1
  fi
  for f in "$HOME" "$HOME/.ssh" "$found"; do
    [ -e "$f" ] || continue
    if _harden_ssh_writable_by_others "$f"; then
      log_error "$f can be changed by other users, so the SSH server would ignore your key and lock you out. Nothing was changed. Fix: run 'chmod go-w ~ && chmod 700 ~/.ssh && chmod 600 $found', then choose this item again."
      return 1
    fi
  done
  tmp="$(mktemp "$XX_CACHE_DIR/sshd.XXXXXX")" || return 1
  printf '# Written by %s harden: SSH logins need a key; passwords are refused.\n# Undo: %s harden --undo\nPubkeyAuthentication yes\nPasswordAuthentication no\nKbdInteractiveAuthentication no\n' \
    "$XX_PREFIX" "$XX_PREFIX" > "$tmp" \
    || { rm -f "$tmp"; log_error "Could not write a temporary file. Check free disk space and retry."; return 1; }
  # Journaled first (undone last): once undo has removed the drop-in, reload ssh again.
  if ! _journal_has harden cmd ":" "$reload"; then
    journal_cmd harden ":" "$reload" || { rm -f "$tmp"; return 1; }
    reload_row="$_JOURNAL_LAST"
  fi
  if ! journal_file_install harden "$tmp" "$dest" 0644; then
    rm -f "$tmp"
    [ -z "$reload_row" ] || _journal_remove_line "$reload_row"
    return 1
  fi
  rm -f "$tmp"
  eff=""
  if ! run_logged sudo sshd -t; then
    log_error "The SSH server rejected its settings with this change, so it was taken back out and ssh was not reloaded. Fix: run 'sudo sshd -t' to see the problem in your SSH settings, correct it, then choose this item again."
  else
    eff="$(sudo sshd -T 2>/dev/null)" || eff=""
    if ! grep -qx 'passwordauthentication no' <<< "$eff" \
      || ! grep -qx 'kbdinteractiveauthentication no' <<< "$eff"; then
      log_error "Another SSH setting read earlier keeps password logins on, so this change would do nothing; it was taken back out. Fix: run 'grep -ri -e PasswordAuthentication -e KbdInteractiveAuthentication /etc/ssh/sshd_config /etc/ssh/sshd_config.d/' and change the 'yes' line it finds to 'no', then choose this item again."
      eff=""
    fi
  fi
  if [ -z "$eff" ]; then
    journal_file_uninstall harden "$dest" || return 1
    [ -z "$reload_row" ] || _journal_remove_line "$reload_row"
    return 1
  fi
  run_logged bash -c "$reload" \
    || { log_error "ssh did not reload. Run 'sudo systemctl reload ssh' yourself; until then the old login rules stay in force."; return 1; }
  ui_ok "SSH now accepts keys only (key found in $found)."
  ui_note "Keep this window open and test a NEW SSH login from your other computer now. If it fails, turn passwords back on with: sudo rm $dest && sudo systemctl reload ssh"
  ui_note "(Or run '$XX_PREFIX harden --undo', but that undoes all hardening choices, the firewall too.)"
}

# ---- public API ------------------------------------------------------------

# harden_apply <item…>: items are ufw, ufw-ssh (with ufw), mac, mac-random, fail2ban,
# ssh-keys, opensnitch, lynis. No items = no changes. Returns 1 if any item failed, 2 on bad input.
harden_apply() {
  local item rc=0 ufw=0 ssh=0
  for item in "$@"; do
    case "$item" in
      ufw) ufw=1 ;;
      ufw-ssh) ssh=1 ;;
      mac|mac-random|fail2ban|ssh-keys|opensnitch|lynis) ;;
      *) log_error "Unknown hardening item '$item'. Choose from: ufw ufw-ssh mac mac-random fail2ban ssh-keys opensnitch lynis."; return 2 ;;
    esac
  done
  if [ "$ssh" = 1 ] && [ "$ufw" = 0 ]; then
    log_error "ufw-ssh is part of the firewall item. Choose 'ufw' too."
    return 2
  fi
  for item in "$@"; do
    case "$item" in
      ufw) _harden_ufw "$ssh" || rc=1 ;;
      mac) _harden_mac stable || rc=1 ;;
      mac-random) _harden_mac random || rc=1 ;;
      fail2ban) _harden_fail2ban || rc=1 ;;
      ssh-keys) _harden_ssh_keyonly || rc=1 ;;
      opensnitch) _harden_opensnitch || rc=1 ;;
      lynis) _harden_lynis || rc=1 ;;
    esac
  done
  return "$rc"
}

harden_undo() {
  local msg id
  journal_undo harden || return 1
  ui_ok "Hardening changes undone."
  # An app whose ports were open to the local network only because the firewall was on
  # says so (<id>::harden_undo_note prints the warning, or nothing).
  for id in $(cat_ids_with_fn harden_undo_note); do
    if ! msg="$("$id::harden_undo_note")"; then
      log_warn "$id: its check after undoing the hardening failed (see the lines above in the log)."
      continue
    fi
    [ -n "$msg" ] || continue
    log_warn "$msg"
    ui_note "WARNING: $msg"
  done
}

# _harden_explain <item>: what it does / why / what could break, in plain English.
_harden_explain() {
  case "$1" in
    ufw)
      printf '%s\n' "FIREWALL (ufw)" \
        "  What it does: blocks all unsolicited incoming connections and lets your computer connect out as usual." \
        "                It opens only: LocalSend (port 53317) and Reticulum (UDP 29716 and 42671, home network only)." \
        "                Pat's web page (port 8080) only listens on this computer itself, so it needs no hole at all" \
        "                (unless you open it to your network with '$XX_PREFIX pat lan on', which adds its own rule)." \
        "                It also keeps other computers away from ardopcf (ports 8514-8516), which accepts connections" \
        "                from your local network while a Winlink ARDOP mode runs." \
        "  Why it helps:  other devices on a shared or public network cannot poke at programs running here." \
        "  What could break: anything else that expects incoming connections (file sharing, a game server, remote desktop)" \
        "                will stop working until you allow it. Undo restores the firewall exactly as it was." ;;
    mac)
      printf '%s\n' "WI-FI MAC ADDRESS (NetworkManager)" \
        "  What it does: uses a different, stable fake hardware address for each Wi-Fi network (or a random one each time)." \
        "  Why it helps:  networks and trackers cannot follow your laptop from place to place by its real address." \
        "  What could break: 'random' can break captive-portal Wi-Fi (hotels, cafes) and networks that remember your" \
        "                device; 'stable' (the default) avoids that. NetworkManager restarts, so Wi-Fi drops for a moment." ;;
    fail2ban)
      printf '%s\n' "FAIL2BAN (SSH only)" \
        "  What it does: temporarily bans addresses that keep guessing SSH passwords." \
        "  Why it helps:  it stops password-guessing bots from hammering your SSH server." \
        "  What could break: you can lock yourself out for a while if you mistype your password many times." ;;
    ssh-keys)
      printf '%s\n' "KEY-ONLY SSH LOGIN" \
        "  What it does: the SSH server stops accepting passwords; only computers holding your SSH key can log in." \
        "                It is refused until a key is set up for you, and the new setting is checked before it is used." \
        "  Why it helps:  password-guessing bots can never get in, however many times they try." \
        "  What could break: you cannot log in over SSH from a computer that does not have your key." \
        "                Sitting at this computer always works. Undo turns passwords back on." ;;
    opensnitch)
      printf '%s\n' "OPENSNITCH (application firewall)" \
        "  What it does: asks you before any program is allowed to connect to the internet." \
        "  Why it helps:  you see exactly what talks to the network and can say no." \
        "  What could break: expect a pop-up the first time each program goes online; denying one can make that" \
        "                program (updates, radio apps that sync online) quietly stop working." ;;
    lynis)
      printf '%s\n' "LYNIS SECURITY AUDIT" \
        "  What it does: scans this computer's settings and lists suggestions." \
        "  Why it helps:  gives you a to-do list of real weak spots." \
        "  What could break: nothing. It is read-only; it changes no settings (it installs the lynis program if missing)." ;;
  esac
}

# _harden_ask_ssh_rule: with an SSH server installed, ask whether the firewall should allow
# incoming SSH (rc 0 = yes, add ufw-ssh). rc 1 = no SSH server, or the answer was no (then
# a warning). Shared by harden_menu and harden_security.
_harden_ask_ssh_rule() {
  _harden_ssh_installed || return 1
  if ui_confirm "An SSH server is installed. Also allow incoming SSH (rate-limited)?"; then
    return 0
  fi
  ui_note "Warning: with the firewall on and no SSH rule, NEW SSH logins to this computer will be blocked."
  return 1
}

# harden_security: the one "Security" choice (firewall, Wi-Fi privacy, SSH login protection,
# Lynis check). Shows what it does once and asks one question. Under --yes (XX_YES=1), when
# stdin is not a terminal ([ -t 0 ] false; tests set XX_ASSUME_TTY=1, as lib/upgrade.sh
# does), or when the answer is no, nothing is turned on.
harden_security() {
  local item ssh=0
  local -a items=(ufw mac)
  _harden_ssh_installed && ssh=1
  [ "$ssh" = 0 ] || items+=(fail2ban)
  items+=(lynis)
  if [ "${XX_YES:-}" = 1 ] || { [ "${XX_ASSUME_TTY:-}" != 1 ] && [ ! -t 0 ]; }; then
    ui_note "Security: the packages are installed, but nothing is turned on. Run '$XX_PREFIX harden' to turn it on."
    return 0
  fi
  ui_header "Security"
  for item in "${items[@]}"; do printf '\n'; _harden_explain "$item"; done
  printf '\n'
  [ "$ssh" = 1 ] || ui_note "Fail2ban only guards SSH logins and stays off, because no SSH server is installed."
  ui_note "Everything above can be undone with '$XX_PREFIX harden --undo'."
  if ! ui_confirm "Turn all of this on?" --default-yes; then
    ui_note "Nothing was turned on. Run '$XX_PREFIX harden' whenever you want it."
    return 0
  fi
  local -a apply=(ufw)
  ! _harden_ask_ssh_rule || apply+=(ufw-ssh)
  apply+=(mac)
  [ "$ssh" = 0 ] || apply+=(fail2ban)
  apply+=(lynis)
  harden_apply "${apply[@]}"
}

# harden_menu: interactive. Nothing is pre-selected; choosing nothing changes nothing.
harden_menu() {
  local ssh=0 item choice line
  local -a opts=(ufw mac) picks=() apply=()
  _harden_ssh_installed && ssh=1
  [ "$ssh" = 0 ] || opts+=(fail2ban ssh-keys)
  opts+=(opensnitch lynis)
  ui_header "Hardening (optional)"
  ui_note "None of this is done by Easy Install. Everything chosen here can be undone later."
  ui_note "The quick way: in Pick categories > Security, one choice turns on the firewall, Wi-Fi privacy, login protection (with an SSH server) and a security check. Use this menu to fine-tune: key-only SSH, OpenSnitch, random MAC addresses."
  for item in "${opts[@]}"; do printf '\n'; _harden_explain "$item"; done
  printf '\n'
  while IFS= read -r line; do [ -z "$line" ] || picks+=("$line"); done < <(ui_multi "Choose what to apply" "" "${opts[@]}")  # cancel (Esc/q) prints nothing = choose nothing
  if [ "${#picks[@]}" -eq 0 ]; then
    ui_note "Nothing selected. No changes were made."
    return 0
  fi
  for item in "${picks[@]}"; do
    case "$item" in
      ufw)
        apply+=(ufw)
        ! _harden_ask_ssh_rule || apply+=(ufw-ssh) ;;
      mac)
        choice="$(ui_choose "MAC address mode" "stable (recommended)" "random")" || choice="stable (recommended)"
        if [ "$choice" = random ]; then
          if ui_confirm "Random MAC addresses can break captive-portal Wi-Fi (hotel/cafe sign-in pages) and networks that know your device. Use random anyway?"; then
            apply+=(mac-random)
          else
            ui_note "Keeping the safer 'stable' setting."
            apply+=(mac)
          fi
        else
          apply+=(mac)
        fi ;;
      ssh-keys)
        if ui_confirm "Have you already logged in to this computer over SSH with your key, from your other computer, WITHOUT typing this computer's password?"; then
          apply+=(ssh-keys)
        else
          ui_note "Skipping key-only SSH. Set up and test your key first ('ssh-copy-id' from the other computer), then choose it again."
        fi ;;
      *) apply+=("$item") ;;
    esac
  done
  [ "${#apply[@]}" -gt 0 ] || return 0
  harden_apply "${apply[@]}"
}
