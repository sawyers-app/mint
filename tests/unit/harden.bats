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
  export DPKG_STUB_INSTALLED="ufw fail2ban opensnitch lynis"
  DROPIN="$XX_HARDEN_NM_DIR/99-$XX_NAME-mac.conf"
}

@test "ufw: issues the exact rules, default policy, and enables" {
  harden_apply ufw
  grep -q '^ufw allow 53317/tcp$' "$STUB_LOG"
  grep -q '^ufw allow 53317/udp$' "$STUB_LOG"
  grep -q '^ufw allow from 192.168.0.0/16 to any port 29716 proto udp$' "$STUB_LOG"
  grep -q '^ufw --force enable$' "$STUB_LOG"
  ! grep -q '8080' "$STUB_LOG"
  [ "$(journal_list harden | wc -l)" -ge 6 ]
}

@test "ufw: setting default deny incoming/allow outgoing is skipped when already so" {
  harden_apply ufw
  ! grep -q '^ufw default' "$STUB_LOG"
}

@test "ufw: no ssh rule unless ufw-ssh is chosen" {
  harden_apply ufw
  ! grep -q ' 22/tcp' "$STUB_LOG"
  harden_undo
  : > "$STUB_LOG"
  harden_apply ufw ufw-ssh
  grep -q '^ufw limit 22/tcp$' "$STUB_LOG"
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
  ! grep -q '^ufw --force enable' "$STUB_LOG"
  ! grep -q '^ufw allow 53317/tcp$' "$STUB_LOG"
  grep -q '^ufw allow 53317/udp$' "$STUB_LOG"
  : > "$STUB_LOG"
  harden_undo
  ! grep -q '^ufw disable' "$STUB_LOG"
  ! grep -q '^ufw delete allow 53317/tcp$' "$STUB_LOG"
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
  [ "$status" -eq 2 ]
  assert_output --partial "bogus"
}

@test "fail2ban: skipped without an SSH server" {
  run harden_apply fail2ban
  [ "$status" -eq 0 ]
  assert_output --partial "SSH"
  ! grep -q 'fail2ban' "$STUB_LOG"
}

@test "fail2ban: with SSH, enables the sshd jail and the service; undo reverses" {
  export DPKG_STUB_INSTALLED="ufw fail2ban opensnitch lynis openssh-server"
  harden_apply fail2ban
  grep -q 'enabled = true' "$XX_HARDEN_F2B_DIR/99-$XX_NAME-sshd.local"
  grep -q '^systemctl enable --now fail2ban$' "$STUB_LOG"
  harden_undo
  [ ! -e "$XX_HARDEN_F2B_DIR/99-$XX_NAME-sshd.local" ]
  grep -q '^systemctl disable --now fail2ban$' "$STUB_LOG"
}

@test "service already enabled: nothing journaled, undo leaves it alone" {
  export SYSTEMCTL_STUB_ENABLED="opensnitch"
  harden_apply opensnitch
  ! grep -q 'enable --now' "$STUB_LOG"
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
    run grep -n 'harden_' "$REPO_ROOT/cmd/setup.sh"
    [ "$status" -ne 0 ]
  fi
}
