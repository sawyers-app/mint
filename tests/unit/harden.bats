#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  source "$REPO_ROOT/lib/ui.sh"
  source "$REPO_ROOT/lib/journal.sh"
  source "$REPO_ROOT/lib/harden.sh"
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
    run grep -c 'harden_' "$REPO_ROOT/cmd/setup.sh"
    [ "$output" = 1 ]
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

@test "amrron harden --help works through the dispatcher with no folders created" {
  export XX_REPO_DIR="$REPO_ROOT"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  ln -s "$REPO_ROOT/bin/dispatch" "$BATS_TEST_TMPDIR/bin/amrron"
  run "$BATS_TEST_TMPDIR/bin/amrron" harden --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage: $XX_PREFIX harden"* ]]
  [[ "$output" == *"--undo"* ]]
}

@test "cmd/harden.sh: summary line, cmd_main runs harden_menu / harden_undo, bad option exits 2" {
  [ "$(sed -n 2p "$REPO_ROOT/cmd/harden.sh")" = "# summary: Turn on optional security settings (firewall, fail2ban, OpenSnitch)" ]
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
