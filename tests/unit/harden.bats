#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  load_libs
  xx_paths_init
  log_init
  export XX_UI=plain USER=tester
  export XX_HARDEN_NM_DIR="$BATS_TEST_TMPDIR/nm"
  export XX_HARDEN_F2B_DIR="$BATS_TEST_TMPDIR/f2b"
  export XX_UFW_DEFAULTS="$BATS_TEST_TMPDIR/default-ufw"
  export XX_LYNIS_REPORT="$BATS_TEST_TMPDIR/lynis-report.dat"
  printf 'DEFAULT_INPUT_POLICY="DROP"\nDEFAULT_OUTPUT_POLICY="ACCEPT"\n' > "$XX_UFW_DEFAULTS"
  export DPKG_STUB_INSTALLED="ufw fail2ban opensnitch python3-opensnitch-ui lynis"
  DROPIN="$XX_HARDEN_NM_DIR/99-$XX_NAME-mac.conf"
}

@test "ufw: issues the exact rules, default policy, and enables" {
  harden_apply ufw
  grep -q '^ufw allow 53317/tcp$' "$STUB_LOG"
  grep -q '^ufw allow 53317/udp$' "$STUB_LOG"
  grep -q '^ufw allow from 192.168.0.0/16 to any port 29716 proto udp$' "$STUB_LOG"
  grep -q '^ufw --force enable$' "$STUB_LOG"
  run -1 grep -q '8080' "$STUB_LOG"
  [ "$(journal_list harden | wc -l)" -ge 6 ]
}

@test "ufw: setting default deny incoming/allow outgoing is skipped when already so" {
  harden_apply ufw
  run -1 grep -q '^ufw default' "$STUB_LOG"
}

@test "ufw: no ssh rule unless ufw-ssh is chosen" {
  harden_apply ufw
  run -1 grep -q ' 22/tcp' "$STUB_LOG"
  harden_undo
  : > "$STUB_LOG"
  harden_apply ufw ufw-ssh
  grep -q '^ufw limit 22/tcp$' "$STUB_LOG"
  : > "$STUB_LOG"
  harden_undo
  grep -q '^ufw delete limit 22/tcp$' "$STUB_LOG"
}

@test "ufw-ssh uses the sshd port" {
  SSHD_STUB_PORT=2222 harden_apply ufw ufw-ssh
  grep -q '^ufw limit 2222/tcp$' "$STUB_LOG"
  run -1 grep -q '^ufw limit 22/tcp$' "$STUB_LOG"
}

@test "ufw-ssh without ufw is refused" {
  run harden_apply ufw-ssh
  [ "$status" -ge 1 ]
}

@test "ufw: every Reticulum port/source combination is opened" {
  harden_apply ufw
  local net port
  for net in 192.168.0.0/16 10.0.0.0/8 172.16.0.0/12 fe80::/10; do
    for port in 29716 42671; do
      grep -q "^ufw allow from $net to any port $port proto udp\$" "$STUB_LOG"
    done
  done
}

@test "ufw: IPv6=no skips the link-local rules with a note and still succeeds" {
  printf 'IPV6=no\nDEFAULT_INPUT_POLICY="DROP"\nDEFAULT_OUTPUT_POLICY="ACCEPT"\n' > "$XX_UFW_DEFAULTS"
  run harden_apply ufw
  [ "$status" -eq 0 ]
  assert_output --partial "IPv6 is off"
  run -1 grep -q 'fe80::/10' "$STUB_LOG"
  grep -q '^ufw allow from 10.0.0.0/8 to any port 42671 proto udp$' "$STUB_LOG"
  grep -q '^ufw --force enable$' "$STUB_LOG"
}

@test "ufw: parsed ufw calls run under LC_ALL=C inside sudo" {
  export UFW_STUB_STATUS=active
  harden_apply ufw
  grep -q '^sudo env LC_ALL=C ufw status$' "$STUB_LOG"
  grep -q '^sudo env LC_ALL=C ufw show added$' "$STUB_LOG"
  run -1 grep -q '^ufw --force enable' "$STUB_LOG"
}

@test "ufw: undo disables first, then deletes rules" {
  harden_apply ufw
  : > "$STUB_LOG"
  harden_undo
  d="$(grep -n '^ufw disable$' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  r="$(grep -n '^ufw delete ' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  [ -n "$d" ] && [ -n "$r" ] && [ "$d" -lt "$r" ]
}

@test "ufw: undo disables ufw and deletes the rules we added" {
  harden_apply ufw
  : > "$STUB_LOG"
  harden_undo
  grep -q '^ufw disable$' "$STUB_LOG"
  grep -q '^ufw delete allow 53317/tcp$' "$STUB_LOG"
  [ "$(journal_list harden | wc -l)" -eq 0 ]
}

@test "ufw already active: undo does NOT disable it and keeps pre-existing rules" {
  export UFW_STUB_STATUS=active UFW_STUB_ADDED='ufw allow 53317/tcp'
  harden_apply ufw
  run -1 grep -q '^ufw --force enable' "$STUB_LOG"
  [ "$(journal_list harden | grep -c 'ufw allow 53317/tcp')" -eq 0 ]
  [ "$(journal_list harden | grep -c 'ufw allow 53317/udp')" -ge 1 ]
  : > "$STUB_LOG"
  harden_undo
  run -1 grep -q '^ufw disable' "$STUB_LOG"
  run -1 grep -q '^ufw delete allow 53317/tcp$' "$STUB_LOG"
  grep -q '^ufw delete allow 53317/udp$' "$STUB_LOG"
}

@test "ufw: a different prior default is restored on undo" {
  export UFW_STUB_STATUS=active UFW_STUB_DEFAULTS='allow (incoming), allow (outgoing), disabled (routed)'
  harden_apply ufw
  grep -q '^ufw default deny incoming$' "$STUB_LOG"
  : > "$STUB_LOG"
  harden_undo
  grep -q '^ufw default allow incoming$' "$STUB_LOG"
}

@test "mac: writes a stable drop-in and restarts NetworkManager" {
  harden_apply mac
  grep -q 'wifi.cloned-mac-address=stable' "$DROPIN"
  grep -q '^systemctl restart NetworkManager$' "$STUB_LOG"
}

@test "mac-random: writes random" {
  harden_apply mac-random
  grep -q 'wifi.cloned-mac-address=random' "$DROPIN"
}

@test "mac applied twice (stable then random): one drop-in, one undo clears it" {
  harden_apply mac
  harden_apply mac-random
  grep -q 'wifi.cloned-mac-address=random' "$DROPIN"
  run -1 grep -q 'wifi.cloned-mac-address=stable' "$DROPIN"
  [ "$(journal_list harden | wc -l)" -ge 1 ]
  harden_undo
  [ ! -e "$DROPIN" ]
}

@test "mac: undo removes the drop-in then restarts NetworkManager again" {
  harden_apply mac
  : > "$STUB_LOG"
  harden_undo
  [ ! -e "$DROPIN" ]
  grep -q '^systemctl restart NetworkManager$' "$STUB_LOG"
  [ "$(journal_list harden | wc -l)" -eq 0 ]
}

@test "harden_undo removes the drop-in and runs ufw disable" {
  harden_apply ufw mac
  harden_undo
  [ ! -e "$DROPIN" ]
  grep -q '^ufw disable$' "$STUB_LOG"
}

@test "selecting nothing changes nothing" {
  harden_apply
  [ ! -s "$STUB_LOG" ]
  [ "$(journal_list | wc -l)" -eq 0 ]
  [ ! -e "$DROPIN" ]
}

@test "unknown item is refused" {
  run harden_apply bogus
  [ "$status" -ge 1 ]
  assert_output --partial "bogus"
}

@test "fail2ban: skipped without an SSH server" {
  run harden_apply fail2ban
  [ "$status" -eq 0 ]
  assert_output --partial "SSH"
  run -1 grep -q 'fail2ban' "$STUB_LOG"
}

@test "fail2ban: with SSH, enables the sshd jail and the service; undo reverses" {
  export DPKG_STUB_INSTALLED="ufw fail2ban opensnitch python3-opensnitch-ui lynis openssh-server"
  harden_apply fail2ban
  grep -q 'enabled = true' "$XX_HARDEN_F2B_DIR/99-$XX_NAME-sshd.local"
  grep -q '^systemctl enable --now fail2ban$' "$STUB_LOG"
  : > "$STUB_LOG"
  harden_undo
  grep -q '^systemctl try-reload-or-restart fail2ban$' "$STUB_LOG"
  [ ! -e "$XX_HARDEN_F2B_DIR/99-$XX_NAME-sshd.local" ]
  grep -q '^systemctl disable --now fail2ban$' "$STUB_LOG"
}

@test "fail2ban already running: reloads it now" {
  export DPKG_STUB_INSTALLED="ufw fail2ban opensnitch python3-opensnitch-ui lynis openssh-server" SYSTEMCTL_STUB_ENABLED=fail2ban
  harden_apply fail2ban
  grep -q '^fail2ban-client reload$' "$STUB_LOG"
}

@test "opensnitch also installs the GUI that shows the pop-ups" {
  export DPKG_STUB_INSTALLED=""
  harden_apply opensnitch
  grep -q 'apt-get install -y opensnitch$' "$STUB_LOG"
  grep -q 'apt-get install -y python3-opensnitch-ui$' "$STUB_LOG"
}

@test "service already enabled: nothing journaled, undo leaves it alone" {
  export SYSTEMCTL_STUB_ENABLED="opensnitch"
  harden_apply opensnitch
  run -1 grep -q 'enable --now' "$STUB_LOG"
  [ "$(journal_list harden | wc -l)" -eq 0 ]
}

@test "opensnitch: enables and undo disables" {
  harden_apply opensnitch
  grep -q '^systemctl enable --now opensnitch$' "$STUB_LOG"
  harden_undo
  grep -q '^systemctl disable --now opensnitch$' "$STUB_LOG"
}

@test "missing package is installed through the journal and removed on undo" {
  export DPKG_STUB_INSTALLED=""
  harden_apply opensnitch
  grep -q 'apt-get install -y opensnitch' "$STUB_LOG"
  harden_undo
  grep -q 'apt-get remove -y opensnitch' "$STUB_LOG"
}

@test "lynis: runs the audit, prints and saves the report path, journals nothing" {
  run harden_apply lynis
  [ "$status" -eq 0 ]
  assert_output --partial "$XX_LYNIS_REPORT"
  grep -q '^lynis audit system --quick$' "$STUB_LOG"
  [ "$(cat "$XX_STATE_DIR/lynis-report-path")" = "$XX_LYNIS_REPORT" ]
  [ "$(journal_list | wc -l)" -eq 0 ]
}

@test "menu: nothing selected changes nothing" {
  run harden_menu <<< ""
  [ "$status" -eq 0 ]
  assert_output --partial "What it does"
  assert_output --partial "What could break"
  run grep -E '^(sudo|ufw|systemctl|apt-get) ' "$STUB_LOG"
  [ "$status" -ne 0 ]
  [ "$(journal_list | wc -l)" -eq 0 ]
}

@test "menu: declining the SSH rule warns that new SSH logins will be blocked" {
  export DPKG_STUB_INSTALLED="ufw fail2ban opensnitch python3-opensnitch-ui lynis openssh-server"
  run harden_menu <<< $'1\nn'
  [ "$status" -eq 0 ]
  assert_output --partial "NEW SSH logins"
  run -1 grep -q ' 22/tcp' "$STUB_LOG"
}

@test "menu: random MAC needs the captive-portal confirm; declining falls back to stable" {
  # items listed: ufw mac fail2ban? (no ssh) opensnitch lynis -> mac is 2; then choice 2 (random), confirm n
  run harden_menu <<< $'2\n2\nn'
  [ "$status" -eq 0 ]
  assert_output --partial "captive"
  grep -q 'wifi.cloned-mac-address=stable' "$DROPIN"
}

@test "menu: random MAC confirmed" {
  run harden_menu <<< $'2\n2\ny'
  [ "$status" -eq 0 ]
  grep -q 'wifi.cloned-mac-address=random' "$DROPIN"
}

@test "easy install paths never call harden_" {
  run grep -n 'harden_' "$REPO_ROOT/lib/runner.sh"
  [ "$status" -ne 0 ]
  if [ -f "$REPO_ROOT/cmd/setup.sh" ]; then
    # The only hardening call is the main menu's own "Harden this system" item;
    # Easy Install never reaches it (behaviour tested in setup.bats).
    # (and the Security choice's one question, asked after a run that picked it; it never
    # runs for Easy Install because "security" is easy=no)
    run grep -c 'harden_' "$REPO_ROOT/cmd/setup.sh"
    [ "$output" = 2 ]
    grep -q 'harden_security' "$REPO_ROOT/cmd/setup.sh"
    grep -q '"Harden this system"\*) harden_menu ' "$REPO_ROOT/cmd/setup.sh"
    run sed -n '/^_setup_easy() {/,/^}/p' "$REPO_ROOT/cmd/setup.sh"
    [[ "$output" == *"_setup_run"* ]]
    [[ "$output" != *"harden"* ]]
  fi
}

@test "opensnitch: turning it on restores the tray icon link, and undo removes it again" {
  export XX_AUTOSTART_DIR="$BATS_TEST_TMPDIR/autostart" XX_OPENSNITCH_UI_DESKTOP="$BATS_TEST_TMPDIR/opensnitch_ui.desktop"
  mkdir -p "$XX_AUTOSTART_DIR"
  : > "$XX_OPENSNITCH_UI_DESKTOP"
  harden_apply opensnitch
  [ -L "$XX_AUTOSTART_DIR/opensnitch_ui.desktop" ]
  harden_undo
  [ ! -e "$XX_AUTOSTART_DIR/opensnitch_ui.desktop" ]
}

@test "opensnitch: an existing tray icon link is left alone and not journaled" {
  export XX_AUTOSTART_DIR="$BATS_TEST_TMPDIR/autostart" XX_OPENSNITCH_UI_DESKTOP="$BATS_TEST_TMPDIR/opensnitch_ui.desktop"
  mkdir -p "$XX_AUTOSTART_DIR"
  : > "$XX_OPENSNITCH_UI_DESKTOP"
  ln -s "$XX_OPENSNITCH_UI_DESKTOP" "$XX_AUTOSTART_DIR/opensnitch_ui.desktop"
  harden_apply opensnitch
  if journal_list harden | grep -q 'ln -sf'; then false; fi
}

@test "rngr harden --help works through the dispatcher with no folders created" {
  export XX_REPO_DIR="$REPO_ROOT"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  ln -s "$REPO_ROOT/bin/dispatch" "$BATS_TEST_TMPDIR/bin/rngr"
  run "$BATS_TEST_TMPDIR/bin/rngr" harden --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage: $XX_PREFIX harden"* ]]
  [[ "$output" == *"--undo"* ]]
}

@test "cmd/harden.sh: summary line, cmd_main runs harden_menu / harden_undo, bad option exits 2" {
  [ "$(sed -n 2p "$REPO_ROOT/cmd/harden.sh")" = "# summary: Turn on optional security settings (firewall, Wi-Fi address privacy, SSH login protection, Lynis, OpenSnitch)" ]
  source "$REPO_ROOT/cmd/harden.sh"
  harden_menu() { echo menu >> "$BATS_TEST_TMPDIR/calls"; }
  harden_undo() { echo undo >> "$BATS_TEST_TMPDIR/calls"; }
  cmd_main
  cmd_main --undo
  [ "$(cat "$BATS_TEST_TMPDIR/calls")" = "$(printf 'menu\nundo')" ]
  run -2 cmd_main --bogus
  run -2 cmd_main --undo extra
  run -2 cmd_main extra
}

# ---- ssh-keys: key-only SSH login ----------------------

_ssh_setup() {
  export DPKG_STUB_INSTALLED="ufw fail2ban opensnitch python3-opensnitch-ui lynis openssh-server"
  export XX_HARDEN_SSHD_DIR="$BATS_TEST_TMPDIR/sshd_config.d"
  mkdir -p "$XX_HARDEN_SSHD_DIR" "$HOME/.ssh"
  chmod 755 "$HOME"
  chmod 700 "$HOME/.ssh"
  printf '# my laptop\nssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGq0tIqUuFhgNvWkJ3Dn4lGkD3x4c5W2nJ7hX0d8kKfE me@laptop\n' > "$HOME/.ssh/authorized_keys"
  chmod 600 "$HOME/.ssh/authorized_keys"
  SSHDROP="$XX_HARDEN_SSHD_DIR/00-$XX_NAME-key-only.conf"
}

@test "ssh-keys: writes the drop-in, tests the config before reloading, journals it" {
  _ssh_setup
  run harden_apply ssh-keys
  [ "$status" -eq 0 ]
  grep -qx 'PasswordAuthentication no' "$SSHDROP"
  grep -qx 'KbdInteractiveAuthentication no' "$SSHDROP"
  grep -qx 'PubkeyAuthentication yes' "$SSHDROP"
  t="$(grep -n '^sshd -t$' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  r="$(grep -n '^systemctl try-reload-or-restart ssh$' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  [ -n "$t" ] && [ -n "$r" ] && [ "$t" -lt "$r" ]
  journal_list harden | grep -q "$SSHDROP"
  assert_output --partial "harden --undo"
  assert_output --partial "undoes all hardening choices"
  assert_output --partial "sudo rm $SSHDROP && sudo systemctl reload ssh"
}

@test "ssh-keys: undo removes the drop-in and reloads ssh again" {
  _ssh_setup
  harden_apply ssh-keys
  : > "$STUB_LOG"
  harden_undo
  [ ! -e "$SSHDROP" ]
  grep -q '^systemctl try-reload-or-restart ssh$' "$STUB_LOG"
  [ "$(journal_list harden | wc -l)" -eq 0 ]
}

@test "ssh-keys: refused without an SSH server" {
  _ssh_setup
  export DPKG_STUB_INSTALLED="ufw"
  run harden_apply ssh-keys
  [ "$status" -eq 1 ]
  assert_output --partial "SSH server"
  [ ! -e "$SSHDROP" ]
  [ "$(journal_list | wc -l)" -eq 0 ]
}

@test "ssh-keys: refused without an authorized key, with guidance; creates a private ~/.ssh/authorized_keys" {
  _ssh_setup
  rm -f "$HOME/.ssh/authorized_keys"
  rmdir "$HOME/.ssh"
  run harden_apply ssh-keys
  [ "$status" -eq 1 ]
  assert_output --partial "ssh-copy-id"
  [ ! -e "$SSHDROP" ]
  [ "$(journal_list | wc -l)" -eq 0 ]
  [ "$(stat -c %a "$HOME/.ssh")" = 700 ]
  [ "$(stat -c %a "$HOME/.ssh/authorized_keys")" = 600 ]
}

@test "ssh-keys: comments and junk lines do not count as a key" {
  _ssh_setup
  printf '# ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGq0tIqUuFhgNvWkJ3Dn4lGkD3x4c5W2nJ7hX0d8kKfE\nhello\n\n' > "$HOME/.ssh/authorized_keys"
  run harden_apply ssh-keys
  [ "$status" -eq 1 ]
  [ ! -e "$SSHDROP" ]
}

@test "ssh-keys: a key with options in front counts" {
  _ssh_setup
  printf 'from="192.168.1.0/24",no-agent-forwarding ecdsa-sha2-nistp256 AAAAE2VjZHNhLXNoYTItbmlzdHAyNTYAAAAIbmlzdHAyNTY= me\n' > "$HOME/.ssh/authorized_keys"
  run harden_apply ssh-keys
  [ "$status" -eq 0 ]
  [ -e "$SSHDROP" ]
}

@test "ssh-keys: uses the AuthorizedKeysFile sshd really reads" {
  _ssh_setup
  mkdir -p "$HOME/keys"
  mv "$HOME/.ssh/authorized_keys" "$HOME/keys/tester.pub"
  export SSHD_STUB_AKF="%h/keys/%u.pub"
  run harden_apply ssh-keys
  [ "$status" -eq 0 ]
  [ -e "$SSHDROP" ]
}

@test "ssh-keys: refused when ~/.ssh is writable by others (sshd would ignore the key)" {
  _ssh_setup
  chmod 777 "$HOME/.ssh"
  run harden_apply ssh-keys
  [ "$status" -eq 1 ]
  assert_output --partial "chmod 700"
  [ ! -e "$SSHDROP" ]
}

@test "ssh-keys: a config that fails 'sshd -t' is taken back out and ssh is never reloaded" {
  _ssh_setup
  export SSHD_STUB_T_RC=255
  run harden_apply ssh-keys
  [ "$status" -eq 1 ]
  assert_output --partial "Fix"
  [ ! -e "$SSHDROP" ]
  run -1 grep -q 'try-reload-or-restart ssh' "$STUB_LOG"
  [ "$(journal_list | wc -l)" -eq 0 ]
}

@test "ssh-keys: an earlier setting that keeps passwords on is detected; drop-in removed" {
  _ssh_setup
  export SSHD_STUB_PASSAUTH=yes
  run harden_apply ssh-keys
  [ "$status" -eq 1 ]
  assert_output --partial "PasswordAuthentication"
  [ ! -e "$SSHDROP" ]
  run -1 grep -q 'try-reload-or-restart ssh' "$STUB_LOG"
  [ "$(journal_list | wc -l)" -eq 0 ]
}

@test "ssh-keys: applying twice keeps one drop-in and one undo" {
  _ssh_setup
  harden_apply ssh-keys
  harden_apply ssh-keys
  [ "$(journal_list harden | grep -c "$SSHDROP")" -eq 1 ]
  harden_undo
  [ ! -e "$SSHDROP" ]
}

@test "menu: ssh-keys offered only with an SSH server, and needs a 'key already works' confirm" {
  run harden_menu <<< ""
  [[ "$output" != *"KEY-ONLY SSH"* ]]
  _ssh_setup
  # items: ufw mac fail2ban ssh-keys opensnitch lynis -> 4; decline the confirm
  run harden_menu <<< $'4\nn'
  [ "$status" -eq 0 ]
  assert_output --partial "KEY-ONLY SSH"
  [ ! -e "$SSHDROP" ]
  run harden_menu <<< $'4\ny'
  [ "$status" -eq 0 ]
  [ -e "$SSHDROP" ]
}

# ---------------------------------------------------------------- the one Security choice

_sec_stub_apply() { export XX_ASSUME_TTY=1; harden_apply() { printf '%s\n' "$*" >> "$BATS_TEST_TMPDIR/applied"; }; }

@test "security: not in Easy Install; ufw, fail2ban and lynis are hidden helpers" {
  cat_load "$REPO_ROOT/apps.sh"
  [ "$(cat_get security easy)" = no ]
  [ "$(cat_get security method)" = config ]
  [ "$(cat_get ufw easy)" = no ]
  [ "$(cat_get lynis easy)" = no ]
  [ "$(cat_get security deps)" = "ufw fail2ban lynis" ]
  ! cat_ids_where easy yes | grep -qx security
  local id
  for id in ufw fail2ban lynis; do cat_hidden "$id"; done
  ! cat_hidden security
  ! cat_hidden opensnitch
}

@test "security: yes turns on ufw, mac and lynis (no SSH server: fail2ban stays off, with a note)" {
  _sec_stub_apply
  run harden_security <<< "y"
  [ "$status" -eq 0 ]
  assert_output --partial "FIREWALL (ufw)"
  assert_output --partial "WI-FI MAC ADDRESS"
  assert_output --partial "LYNIS"
  assert_output --partial "Turn all of this on?"
  assert_output --partial "Fail2ban only guards SSH logins and stays off"
  rm -f "$BATS_TEST_TMPDIR/applied"
  harden_security <<< "y" >/dev/null
  [ "$(cat "$BATS_TEST_TMPDIR/applied")" = "ufw mac lynis" ]
}

@test "security: with an SSH server it adds fail2ban and asks the SSH-rule question once" {
  export DPKG_STUB_INSTALLED="ufw fail2ban opensnitch python3-opensnitch-ui lynis openssh-server"
  _sec_stub_apply
  run harden_security <<< $'y\ny'
  assert_output --partial "FAIL2BAN"
  assert_output --partial "allow incoming SSH"
  rm -f "$BATS_TEST_TMPDIR/applied"
  harden_security <<< $'y\ny' >/dev/null
  [ "$(cat "$BATS_TEST_TMPDIR/applied")" = "ufw ufw-ssh mac fail2ban lynis" ]
  : > "$BATS_TEST_TMPDIR/applied"
  run harden_security <<< $'y\nn'
  assert_output --partial "NEW SSH logins"
  : > "$BATS_TEST_TMPDIR/applied"
  harden_security <<< $'y\nn' >/dev/null
  [ "$(cat "$BATS_TEST_TMPDIR/applied")" = "ufw mac fail2ban lynis" ]
}

@test "security: no (or no keyboard) turns nothing on and says how to later" {
  _sec_stub_apply
  run harden_security <<< "n"
  [ "$status" -eq 0 ]
  assert_output --partial "Nothing was turned on"
  assert_output --partial "$XX_PREFIX harden"
  [ ! -e "$BATS_TEST_TMPDIR/applied" ]
  run harden_security < /dev/null
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/applied" ]
}

@test "security: stdin that is not a terminal never turns anything on (a piped empty line is not a yes)" {
  _sec_stub_apply
  unset XX_ASSUME_TTY
  run harden_security <<< ""
  [ "$status" -eq 0 ]
  assert_output --partial "Run '$XX_PREFIX harden' to turn it on."
  [ ! -e "$BATS_TEST_TMPDIR/applied" ]
}

@test "security: --yes never turns anything on and prints the hint" {
  _sec_stub_apply
  XX_YES=1 run harden_security <<< "y"
  [ "$status" -eq 0 ]
  assert_output --partial "Run '$XX_PREFIX harden' to turn it on."
  [ ! -e "$BATS_TEST_TMPDIR/applied" ]
}

@test "security: removing it runs harden_undo; the check wants the three packages" {
  cat_load "$REPO_ROOT/apps.sh"
  harden_undo() { echo undo >> "$BATS_TEST_TMPDIR/applied"; }
  security::remove
  [ "$(cat "$BATS_TEST_TMPDIR/applied")" = undo ]
  security::check
  DPKG_STUB_INSTALLED="ufw lynis"
  ! security::check
}

@test "security: picked through setup, yes applies the real items; --yes installs only" {
  export XX_UI=plain XX_REPO_DIR="$REPO_ROOT" XX_DF_GB=100 XX_ON_BATTERY=0 CURL_STUB_RC=0
  export XX_DPKG_UPDATES_DIR="$BATS_TEST_TMPDIR/dpkg-updates"; mkdir -p "$XX_DPKG_UPDATES_DIR"; unset XDG_SESSION_TYPE
  export XX_OS_RELEASE="$BATS_TEST_TMPDIR/os-release"
  printf 'VERSION_CODENAME=wilma\n' > "$XX_OS_RELEASE"
  export XX_CATALOG="$BATS_TEST_TMPDIR/apps.sh"
  cat > "$XX_CATALOG" <<'CAT'
catdesc security "Keys"
app ufw name="UFW" cat=security platform=none easy=no hidden=yes method=apt pkg=ufw desc="fw"
app fail2ban name="Fail2ban" cat=security platform=none easy=no hidden=yes method=apt pkg=fail2ban desc="f2b"
app lynis name="Lynis" cat=security platform=none easy=no hidden=yes method=apt pkg=lynis desc="l"
app security name="Security" cat=security platform=none easy=no method=config deps="ufw fail2ban lynis" desc="s"
security::check() { pkg_installed ufw && pkg_installed fail2ban && pkg_installed lynis; }
security::remove() { harden_undo; }
CAT
  mkdir -p "$XDG_CONFIG_HOME/rngr"
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\nXX_NAME_OP=Pat\n' > "$XDG_CONFIG_HOME/rngr/user.conf"
  mkdir -p "$XDG_STATE_HOME/rngr"; printf 'declined 1\n' > "$XDG_STATE_HOME/rngr/system-update"
  export XX_REBOOT_REQUIRED_FILE="$BATS_TEST_TMPDIR/reboot-required"
  run "$REPO_ROOT/bin/dispatch" setup --only security --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Run 'rngr harden' to turn it on."* ]]
  run grep -E '^ufw --force enable$' "$STUB_LOG"
  [ "$status" -eq 1 ]
  [ "$(awk -F'\t' '$1 == "security" { print $4 }' "$XDG_STATE_HOME/rngr/state.tsv")" = ok ]
  XX_ASSUME_TTY=1 run "$REPO_ROOT/bin/dispatch" setup --only security --reinstall <<< "y"
  [ "$status" -eq 0 ]
  grep -qE '^ufw --force enable$' "$STUB_LOG"
  grep -q 'wifi.cloned-mac-address=stable' "$DROPIN"
}
