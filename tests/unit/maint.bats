#!/usr/bin/env bats
# amrron doctor / log / update (cmd/doctor.sh, cmd/log.sh, cmd/update.sh).
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  load_libs
  xx_paths_init
  export XX_REPO_DIR="$REPO_ROOT"
  log_init
  export XX_UI=plain USER=tester
  export XX_OS_RELEASE="$BATS_TEST_TMPDIR/os-release"
  printf 'VERSION_CODENAME=wilma\n' > "$XX_OS_RELEASE"
  export XX_DF_GB=100 XX_ON_BATTERY=0 CURL_STUB_RC=0
  export XX_DPKG_UPDATES_DIR="$BATS_TEST_TMPDIR/dpkg-updates"
  mkdir -p "$XX_DPKG_UPDATES_DIR"
  export XX_CATALOG="$REPO_ROOT/tests/fixtures/apps-mini.sh"
  export XX_LINT_PARTIAL=yes
  cat_load
  export DPKG_STUB_INSTALLED="wsjtx"
  export ID_STUB_GROUPS="tester users dialout audio plugdev"
  export GETENT_STUB_LINE="dialout:x:20:tester"
  mkdir -p "$BATS_TEST_TMPDIR/dev"
  : > "$BATS_TEST_TMPDIR/dev/radio-cat"
  unset XDG_SESSION_TYPE DISPLAY WAYLAND_DISPLAY
}

load_cmd() { # load_cmd <name>: source cmd/<name>.sh fresh
  unset -f cmd_main
  source "$REPO_ROOT/cmd/$1.sh"
}

write_radio_conf() { # extra lines…
  {
    printf 'XX_CAT_DEV=%s\n' "$BATS_TEST_TMPDIR/dev/radio-cat"
    printf '%s\n' "$@"
  } > "$XX_CONFIG_DIR/radio.conf"
}

# ---------------------------------------------------------------- doctor

@test "doctor: exits 0 on a healthy stubbed system" {
  load_cmd doctor
  state_set wsjtx float apt ok
  write_radio_conf
  run -0 cmd_main
  [[ "$output" == *"✓"* ]]
  [[ "$output" != *"✗"* ]]
  grep -q '^dpkg-query ' "$STUB_LOG"
}

@test "doctor: XX_NO_HARDWARE=1 skips the radio and mode sections (for machines with no radio)" {
  load_cmd doctor
  state_set wsjtx float apt ok
  write_radio_conf
  rm -f "$BATS_TEST_TMPDIR/dev/radio-cat"
  run -1 cmd_main
  [[ "$output" == *"Radio device"*"missing"* ]]
  XX_NO_HARDWARE=1 run -0 cmd_main
  [[ "$output" != *"Radio device"* ]]
  [[ "$output" == *"Radio and mode checks skipped"* ]]
}

@test "doctor: nothing is changed and sudo is never run" {
  load_cmd doctor
  state_set wsjtx float apt ok
  write_radio_conf
  run -0 cmd_main
  run -1 grep -q '^sudo ' "$STUB_LOG"
}

@test "doctor: a missing group is flagged with a log-out fix when configured but not in this session" {
  load_cmd doctor
  write_radio_conf
  ID_STUB_GROUPS="tester users" run -1 cmd_main
  [[ "$output" == *"dialout"* ]]
  [[ "$output" == *"log out and back in"* ]]
}

@test "doctor: a group that is not configured at all says to run radio setup" {
  load_cmd doctor
  write_radio_conf
  ID_STUB_GROUPS="tester users" GETENT_STUB_LINE="dialout:x:20:" run -1 cmd_main
  [[ "$output" == *"dialout"* ]]
  [[ "$output" == *"$XX_PREFIX radio"* ]]
}

@test "doctor: dialout, audio and plugdev are all required" {
  load_cmd doctor
  write_radio_conf
  ID_STUB_GROUPS="tester users dialout" run -1 cmd_main
  [[ "$output" == *"'audio'"* ]]
  [[ "$output" == *"'plugdev'"* ]]
  [[ "$output" != *"'dialout' group"* ]]
}

@test "doctor: uses lib/radio.sh's group list when it is loaded" {
  load_cmd doctor
  write_radio_conf
  _RADIO_GROUPS="dialout lp"
  ID_STUB_GROUPS="tester users dialout" run -1 cmd_main
  [[ "$output" == *"'lp'"* ]]
  [[ "$output" != *"'audio'"* ]]
}

@test "doctor: a primary-group membership counts as configured" {
  load_cmd doctor
  write_radio_conf
  GETENT_STUB_LINE="grp:x:20:20" run -0 cmd_main
  [[ "$output" == *"Group 'audio'"* ]]
}

@test "doctor: no radio.conf is informational, not a failure" {
  load_cmd doctor
  run -0 cmd_main
  [[ "$output" == *"Radio not set up yet"* ]]
  [[ "$output" == *"$XX_PREFIX radio"* ]]
}

@test "doctor: a missing radio device link fails with a fix" {
  load_cmd doctor
  write_radio_conf
  rm "$BATS_TEST_TMPDIR/dev/radio-cat"
  run -1 cmd_main
  [[ "$output" == *"radio-cat"* ]]
}

@test "doctor: an installed app that fails its check is flagged with a retry" {
  load_cmd doctor
  write_radio_conf
  state_set wsjtx float apt ok
  DPKG_STUB_INSTALLED="" run -1 cmd_main
  [[ "$output" == *"WSJT-X"* ]]
  [[ "$output" == *"$XX_PREFIX setup --only wsjtx"* ]]
}

@test "doctor: a blocking preflight problem fails (and never prompts to repair dpkg)" {
  load_cmd doctor
  write_radio_conf
  DPKG_STUB_AUDIT="half-installed foo" run -1 cmd_main < /dev/null
  [[ "$output" == *"interrupted"* ]]
  run -1 grep -q -- '--configure' "$STUB_LOG"
}

@test "doctor: Conky not installed is skipped silently" {
  load_cmd doctor
  write_radio_conf
  run -0 cmd_main
  [[ "$output" != *"Conky"* ]]
}

@test "doctor: Conky installed but not running fails when a display is present" {
  load_cmd doctor
  write_radio_conf
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/conky"
  chmod +x "$BATS_TEST_TMPDIR/bin/conky"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" DISPLAY=:0 run -1 cmd_main
  [[ "$output" == *"Conky"* ]]
}

@test "doctor: Conky running passes" {
  load_cmd doctor
  write_radio_conf
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/conky"
  chmod +x "$BATS_TEST_TMPDIR/bin/conky"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" DISPLAY=:0 PGREP_STUB_RUNNING=conky run -0 cmd_main
  [[ "$output" == *"Conky"* ]]
}

@test "doctor: no active mode is skipped" {
  load_cmd doctor
  write_radio_conf
  run -0 cmd_main
  [[ "$output" != *"Mode "* ]]
  [[ "$output" != *"is not running"* ]]
  run -1 grep -q 'systemctl' "$STUB_LOG"
  # an idle marker is skipped just the same
  printf 'idle\n' > "$XX_STATE_DIR/mode"
  run -0 cmd_main
  [[ "$output" != *"Mode "* ]]
}

@test "doctor: a restart Linux Mint still needs is one info line" {
  load_cmd doctor
  write_radio_conf
  export XX_REBOOT_REQUIRED_FILE="$BATS_TEST_TMPDIR/reboot-required"
  run -0 cmd_main
  [[ "$output" != *"needs a restart"* ]]
  : > "$XX_REBOOT_REQUIRED_FILE"
  run -0 cmd_main
  [ "$(grep -c 'needs a restart' <<< "$output")" -eq 1 ]
  [[ "$output" == *"• Linux Mint needs a restart to finish installing updates — restart when you can"* ]]
}

@test "doctor: waiting system updates are an info line that does not change the exit code" {
  load_cmd doctor
  write_radio_conf
  export APT_STUB_SIM_OUT="$(printf 'Inst a [1] (2 x)\nInst b [1] (2 x)\nInst c [1] (2 x)\nConf a (2 x)')"
  run -0 cmd_main
  [[ "$output" == *'• 3 system updates waiting — run `amrron setup --upgrade` or use Update Manager'* ]]
  grep -q '^apt-get -s dist-upgrade' "$STUB_LOG"
  run -1 grep -q '^sudo ' "$STUB_LOG"
  # a real problem still fails, with the line shown
  state_set wsjtx float apt ok
  DPKG_STUB_INSTALLED="" run -1 cmd_main
  [[ "$output" == *"3 system updates waiting"* ]]
  APT_STUB_SIM_OUT='Inst a [1] (2 x)' run -0 cmd_main
  [[ "$output" == *"1 system update waiting"* ]]
}

@test "doctor: no waiting updates, or a count that can't be read, prints nothing about updates" {
  load_cmd doctor
  write_radio_conf
  APT_STUB_SIM_OUT="" run -0 cmd_main
  [[ "$output" != *"updates waiting"* ]]
  APT_STUB_SIM_OUT="Inst a [1] (2 x)" APT_STUB_SIM_RC=100 run -0 cmd_main
  [[ "$output" != *"waiting"* ]]
}

@test "doctor: active mode units are checked, an inactive one fails" {
  load_cmd doctor
  write_radio_conf 'XX_PTT_METHOD=cat'
  printf 'js8\n' > "$XX_STATE_DIR/mode"
  run -0 cmd_main
  grep -q "^systemctl --user is-active ${XX_PREFIX}-rigctld.service" "$STUB_LOG"
  SYSTEMCTL_STUB_INACTIVE="${XX_PREFIX}-rigctld.service" run -1 cmd_main
  [[ "$output" == *"rigctld"* ]]
  [[ "$output" == *"$XX_PREFIX mode js8"* ]]
}

@test "doctor: with modes.sh loaded, a VOX setup is not checked for rigctld" {
  load_cmd doctor
  # the real lib/modes.sh is loaded: rigctld only runs for cat/rts PTT or when a CAT device is set
  printf 'winlink-ardop\n' > "$XX_STATE_DIR/mode"
  printf 'XX_CAT_DEV=none\nXX_PTT_METHOD=vox\n' > "$XX_CONFIG_DIR/radio.conf"
  SYSTEMCTL_STUB_INACTIVE="amrron-rigctld.service" run -0 cmd_main
  run -1 grep -q 'amrron-rigctld' "$STUB_LOG"
  grep -q 'is-active amrron-pat.service' "$STUB_LOG"
  write_radio_conf 'XX_PTT_METHOD=cat'
  SYSTEMCTL_STUB_INACTIVE="amrron-rigctld.service" run -1 cmd_main
  [[ "$output" == *"amrron-rigctld.service is not running"* ]]
}

@test "doctor: notes installed apps that are not in the catalog" {
  load_cmd doctor
  write_radio_conf
  state_set ghost float apt ok
  run -0 cmd_main
  [[ "$output" == *"1 installed app(s) are not in this version's catalog"* ]]
}

@test "doctor: the Conky hint honours XDG_CONFIG_HOME" {
  load_cmd doctor
  write_radio_conf
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/conky"
  chmod +x "$BATS_TEST_TMPDIR/bin/conky"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" DISPLAY=:0 run -1 cmd_main
  [[ "$output" == *"$XDG_CONFIG_HOME/conky/$XX_NAME.conf"* ]]
}

# vara_tool <name> <label> <prefix> <exe path in the prefix>: the launcher + menu entry
# `amrron vara` writes for VarAC, Winlink Express or a kept VARA (its own writer).
vara_tool() {
  ( _VARA_PFX="$3"; source "$REPO_ROOT/cmd/vara.sh"; _vara_write_entry "$1" "$2" "test" "$3/drive_c/$4" )
  mkdir -p "$(dirname "$3/drive_c/$4")"; : > "$3/drive_c/$4"
}

@test "doctor: VarAC, Winlink Express and a kept VARA are checked through their launchers" {
  load_cmd doctor
  write_radio_conf
  local w="$XX_DATA_DIR/wine"
  vara_tool varac VarAC "$w/vara" "VarAC/VarAC.exe"
  vara_tool winlink-express "Winlink Express" "$w/vara" "RMS Express/RMS Express.exe"
  vara_tool vara-hf-4.9.0 "VARA HF 4.9.0" "$w/vara-hf-4.9.0" "VARA/VARA.exe"
  run -0 cmd_main
  [[ "$output" == *"✓ VarAC"* ]]
  [[ "$output" == *"✓ Winlink Express"* ]]
  [[ "$output" == *"✓ VARA HF 4.9.0 (kept beside your main VARA)"* ]]
  # the program is gone from the Wine folder: a problem with the command that puts it back
  rm "$w/vara/drive_c/RMS Express/RMS Express.exe"
  run -1 cmd_main
  [[ "$output" == *"Winlink Express is set up, but"*"RMS Express.exe is missing"* ]]
  [[ "$output" == *"Fix: $XX_PREFIX vara --winlink-express"* ]]
  # a menu entry whose launcher was deleted
  rm "$XX_DATA_DIR/bin/$XX_PREFIX-vara-hf-4.9.0"
  run -1 cmd_main
  [[ "$output" == *"VARA HF 4.9.0"*"launcher"*"is missing"* ]]
  [[ "$output" == *"Fix: $XX_PREFIX vara --hf --keep-version --zip"* ]]
}

@test "doctor: nothing is said about VarAC or Winlink Express when they were never set up" {
  load_cmd doctor
  write_radio_conf
  run -0 cmd_main
  [[ "$output" != *"VarAC"* ]]
  [[ "$output" != *"Winlink Express"* ]]
}

@test "doctor --journal lists the journal and runs no checks" {
  load_cmd doctor
  ID_STUB_GROUPS="tester" GETENT_STUB_LINE="" journal_group_add radio dialout
  : > "$STUB_LOG"
  run -0 cmd_main --journal
  [[ "$output" == *"dialout"* ]]
  run -1 grep -q '^dpkg-query' "$STUB_LOG"
}

@test "doctor: unknown option exits 2" {
  load_cmd doctor
  run -2 cmd_main --bogus
}

# ---------------------------------------------------------------- log

mk_log() { # mk_log <name> <content>: a log file that latest.log points at
  printf '%b' "$2" > "$XX_LOG_DIR/$1"
  ln -sfn "$XX_LOG_DIR/$1" "$XX_LOG_DIR/latest.log"
}

@test "log --path prints the file latest.log points at" {
  mk_log 20200101-000000.log 'old\n'
  mk_log 20200102-000000.log 'newer\n'
  run -0 "$REPO_ROOT/bin/dispatch" log --path
  [ "$output" = "$XX_LOG_DIR/20200102-000000.log" ]
}

@test "log: with no latest.log says so and exits 1" {
  run -1 "$REPO_ROOT/bin/dispatch" log --path
  [[ "$output" == *"no log"* ]]
}

@test "log: not a terminal, so it is printed with cat (no pager)" {
  mk_log 20200102-000000.log 'hello log\n'
  run -0 "$REPO_ROOT/bin/dispatch" log
  [ "$output" = "hello log" ]
}

@test "log --failures shows only the failed apps' sections" {
  mk_log 20200102-000000.log '10:00:00 [INFO] ==== wsjtx begin ====
wsjtx chatter
10:00:01 [INFO] ==== wsjtx end: installed ====
10:00:02 [INFO] ==== js8call begin ====
js8call exploded here
10:00:03 [ERROR] Download failed
10:00:03 [INFO] ==== js8call end: failed (network) ====
10:00:04 [INFO] ==== hamclock end: failed (dependency) ====\n'
  run -0 "$REPO_ROOT/bin/dispatch" log --failures
  [[ "$output" == *"js8call exploded here"* ]]
  [[ "$output" == *"hamclock end: failed"* ]]
  [[ "$output" != *"wsjtx chatter"* ]]
}

@test "log --failures with no failures says so" {
  mk_log 20200102-000000.log '10:00:00 [INFO] ==== wsjtx end: installed ====\n'
  run -0 "$REPO_ROOT/bin/dispatch" log --failures
  [[ "$output" == *"No failed apps"* ]]
}

@test "a doctor run after a failed setup does not hide the setup's log" {
  mk_log 20200102-000000.log '10:00:03 [INFO] ==== js8call end: failed (network) ====\n'
  run "$REPO_ROOT/bin/dispatch" doctor
  run -0 "$REPO_ROOT/bin/dispatch" log --failures
  [[ "$output" == *"js8call end: failed"* ]]
}

@test "run_install and the first journal write point latest.log at this run's log" {
  [ ! -e "$XX_LOG_DIR/latest.log" ]
  ID_STUB_GROUPS="tester" GETENT_STUB_LINE="" journal_group_add radio dialout
  [ "$(readlink "$XX_LOG_DIR/latest.log")" = "$XX_LOG_FILE" ]
  rm "$XX_LOG_DIR/latest.log"
  run_install wsjtx || true
  [ "$(readlink "$XX_LOG_DIR/latest.log")" = "$XX_LOG_FILE" ]
}

@test "runner writes the section markers that log --failures reads" {
  export XX_FAIL_FILE
  XX_CATALOG="$REPO_ROOT/tests/fixtures/apps-mini.sh" cat_load
  DPKG_STUB_INSTALLED="" run_install wsjtx || true
  cat "$XX_LOG_FILE" >/dev/null
  grep -q '==== wsjtx begin ====' "$XX_LOG_FILE"
  grep -Eq '==== wsjtx end: failed \(' "$XX_LOG_FILE"
}

# ---------------------------------------------------------------- update

make_origin() { # a bare repo with v0.1.0 and v0.2.0 (+ ignorable tags), cloned at v0.1.0
  local w="$BATS_TEST_TMPDIR/work" g="git -c user.name=t -c user.email=t@t.invalid -c init.defaultBranch=main"
  ORIGIN="$BATS_TEST_TMPDIR/origin.git"
  mkdir -p "$w"
  cp -R "$REPO_ROOT/bin" "$REPO_ROOT/lib" "$REPO_ROOT/cmd" "$REPO_ROOT/config" "$w/"
  : > "$w/apps.sh"
  printf '0.1.0\n' > "$w/VERSION"
  $g -C "$w" init -q
  $g -C "$w" add -A
  $g -C "$w" commit -q -m one
  $g -C "$w" tag v0.1.0
  printf '0.2.0\n' > "$w/VERSION"
  $g -C "$w" commit -q -am two
  $g -C "$w" tag v0.2.0
  printf '0.3.0-rc1\n' > "$w/VERSION"
  $g -C "$w" commit -q -am rc
  $g -C "$w" tag v0.3.0-rc1
  $g -C "$w" tag release-9
  $g clone -q --bare "$w" "$ORIGIN"
  export XX_REPO_DIR="$XX_DATA_DIR/src"
  mkdir -p "$XX_DATA_DIR"
  $g clone -q "$ORIGIN" "$XX_REPO_DIR"
  $g -C "$XX_REPO_DIR" checkout -q v0.1.0
  export XX_UPDATE_TEST_FILE_REMOTE=1  # test-only: lets cmd/update.sh fetch from a file remote
  export GIT_CONFIG_GLOBAL="$BATS_TEST_TMPDIR/gitconfig"
  printf '[user]\n name = t\n email = t@t.invalid\n' > "$GIT_CONFIG_GLOBAL"
}

dispatch() { "$XX_REPO_DIR/bin/dispatch" "$@"; }

@test "update: moves v0.1.0 to v0.2.0, records prev_tag, ignores pre-releases and odd tags" {
  make_origin
  run -0 dispatch update
  [ "$(cat "$XX_REPO_DIR/VERSION")" = 0.2.0 ]
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v0.2.0 ]
  [ "$(cat "$XX_STATE_DIR/prev_tag")" = v0.1.0 ]
}

@test "update: the NEW code runs the post-update step (re-exec)" {
  make_origin
  run -0 dispatch update
  [[ "$output" == *"… Checking for new versions"* ]]
  [[ "$output" == *"Updated"* ]]
  [[ "$output" == *"v0.1.0"* ]] && [[ "$output" == *"v0.2.0"* ]]
}

@test "update --rollback returns to v0.1.0" {
  make_origin
  run -0 dispatch update
  run -0 dispatch update --rollback
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v0.1.0 ]
}

@test "update --rollback with no earlier version says so and exits 1" {
  make_origin
  run -1 dispatch update --rollback
  [[ "$output" == *"Nothing to roll back"* ]]
}

@test "update --check reports and changes nothing" {
  make_origin
  run -0 dispatch update --check
  [[ "$output" == *"v0.2.0"* ]]
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v0.1.0 ]
  [ ! -e "$XX_STATE_DIR/prev_tag" ]
}

@test "update: already on the newest version says so and exits 0" {
  make_origin
  run -0 dispatch update
  run -0 dispatch update
  [[ "$output" == *"already"* ]]
  [ "$(cat "$XX_STATE_DIR/prev_tag")" = v0.1.0 ]
}

@test "update: refuses when the checkout has local changes" {
  make_origin
  printf 'mine\n' >> "$XX_REPO_DIR/VERSION"
  run -1 dispatch update
  [[ "$output" == *"changes"* ]]
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v0.1.0 ]
}

@test "update: a development checkout that is not part of the release is left alone" {
  make_origin
  git -C "$XX_REPO_DIR" checkout -q -b dev
  printf 'x\n' > "$XX_REPO_DIR/extra.txt"
  git -C "$XX_REPO_DIR" add extra.txt
  git -C "$XX_REPO_DIR" commit -q -m dev
  run -1 dispatch update
  [[ "$output" == *"development version"* ]]
  [ ! -e "$XX_STATE_DIR/prev_tag" ]
}

@test "update: a tag retracted upstream disappears (pruned)" {
  make_origin
  git -C "$ORIGIN" tag -d v0.2.0
  run -0 dispatch update --check
  [[ "$output" == *"already have the newest version (v0.1.0)"* ]]
}

@test "update: prev_tag is written before the checkout and the old one restored if it fails" {
  make_origin
  printf 'v0.0.9\n' > "$XX_STATE_DIR/prev_tag"
  # make the checkout fail: v0.2.1 adds a file that already exists untracked here
  local w="$BATS_TEST_TMPDIR/work" g="git -c user.name=t -c user.email=t@t.invalid"
  printf 'new\n' > "$w/extra.txt"
  $g -C "$w" add extra.txt
  $g -C "$w" commit -q -m extra
  $g -C "$w" tag v0.2.1
  $g -C "$w" push -q "$ORIGIN" v0.2.1
  printf 'mine\n' > "$XX_REPO_DIR/extra.txt"
  run -1 dispatch update
  [ "$(cat "$XX_STATE_DIR/prev_tag")" = v0.0.9 ]
}

@test "update: a GIT_ALLOW_PROTOCOL in the user's environment cannot allow file remotes" {
  make_origin
  unset XX_UPDATE_TEST_FILE_REMOTE
  export GIT_ALLOW_PROTOCOL="file:https"
  run -1 dispatch update
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v0.1.0 ]
}

@test "update --post and --apps point latest.log at this run's log" {
  make_origin
  [ ! -e "$XX_LOG_DIR/latest.log" ]
  run -0 dispatch update --post v0.1.0
  [ -L "$XX_LOG_DIR/latest.log" ]
  t="$(readlink "$XX_LOG_DIR/latest.log")"
  [ "$(dirname "$t")" = "$XX_LOG_DIR" ]
  [ -f "$t" ]
  rm -f "$XX_LOG_DIR/latest.log"
  run -0 dispatch update --apps
  [ -L "$XX_LOG_DIR/latest.log" ]
  t="$(readlink "$XX_LOG_DIR/latest.log")"
  [ "$(dirname "$t")" = "$XX_LOG_DIR" ]
  [ -f "$t" ]
}

@test "update: XX_UPDATE_TEST_FILE_REMOTE does nothing outside bats (file remote still refused)" {
  make_origin
  export XX_UPDATE_TEST_FILE_REMOTE=1
  run -1 env -u BATS_TEST_FILENAME "$XX_REPO_DIR/bin/dispatch" update
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v0.1.0 ]
}

@test "update: fetches over https only" {
  make_origin
  unset XX_UPDATE_TEST_FILE_REMOTE
  run -1 dispatch update
  [[ "$output" == *"https"* ]] || [[ "$output" == *"fetch"* ]]
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v0.1.0 ]
}

@test "update --post: upgrades only apps whose catalog version differs, then floats" {
  make_origin
  load_cmd update
  cat > "$BATS_TEST_TMPDIR/cat.sh" <<'C'
catdesc digital "d"
app js8call name="JS8Call" cat=digital platform=hf-digital easy=yes method=deb ver=2.3.1 \
  url="https://example.org/j_{ver}.deb" sha256=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef bin=js8call desc="x"
app olddeb name="Old" cat=digital platform=hf-digital easy=yes method=deb ver=1.0.0 \
  url="https://example.org/o_{ver}.deb" sha256=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef bin=olddeb desc="x"
app gridtracker name="GridTracker" cat=digital platform=hf-digital easy=no method=flatpak pkg=org.example.GridTracker desc="x"
app repoapp name="RepoApp" cat=digital platform=hf-digital easy=no method=apt-repo pkg=repoapp desc="x"
C
  XX_CATALOG="$BATS_TEST_TMPDIR/cat.sh" cat_load
  state_set js8call 2.3.0 deb ok
  state_set olddeb 1.0.0 deb ok
  state_set gridtracker float flatpak ok
  state_set repoapp float apt-repo ok
  run_install() { printf 'RUN_INSTALL %s\n' "$*" >> "$STUB_LOG"; RUN_ORDER=(); return 0; }
  run -0 cmd_main --post v0.1.0
  grep -q '^RUN_INSTALL js8call$' "$STUB_LOG"
  run -1 grep -q 'RUN_INSTALL.*olddeb' "$STUB_LOG"
  grep -q '^flatpak update --user -y' "$STUB_LOG"
  grep -q '^sudo LC_ALL=C apt-get update' "$STUB_LOG"
  grep -q "^sudo .*apt-get install .*--only-upgrade.* repoapp" "$STUB_LOG"
}

@test "update --post: a failed app upgrade keeps the new code and points at rollback" {
  make_origin
  load_cmd update
  XX_CATALOG="$BATS_TEST_TMPDIR/cat.sh"
  printf 'catdesc d "d"\napp js8call name=J cat=d platform=hf-digital easy=yes method=deb ver=2.3.1 url="https://example.org/j_{ver}.deb" sha256=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef bin=js8call desc=x\n' > "$XX_CATALOG"
  cat_load
  state_set js8call 2.3.0 deb ok
  run_install() { return 3; }
  run -3 cmd_main --post v0.1.0
  [[ "$output" == *"$XX_PREFIX update --rollback"* ]]
  [[ "$output" == *"$XX_PREFIX update --apps"* ]]
}

# ---------------------------------------------------------------- final review fixes (part B)

@test "minor3: doctor: no internet is information, not a problem" {
  load_cmd doctor
  write_radio_conf
  state_set wsjtx float apt ok
  CURL_STUB_RC=6 run -0 cmd_main
  [[ "$output" == *"github.com"* ]]
  [[ "$output" != *"✗"* ]]
}

@test "minor5: doctor checks VARA HF/FM rows instead of calling them not in the catalog" {
  load_cmd doctor
  write_radio_conf
  state_set vara-hf 4.8.9 manual ok
  state_set vara-fm float manual failed:user_skipped
  mkdir -p "$XX_DATA_DIR/bin"
  printf '#!/bin/sh\n' > "$XX_DATA_DIR/bin/amrron-vara-hf"
  chmod +x "$XX_DATA_DIR/bin/amrron-vara-hf"
  run -0 cmd_main
  [[ "$output" == *"✓ VARA HF"* ]]
  [[ "$output" == *"VARA FM is not set up"*"amrron vara --fm"* ]]
  [[ "$output" != *"not in this version's catalog"* ]]
  rm "$XX_DATA_DIR/bin/amrron-vara-hf"
  run -1 cmd_main
  [[ "$output" == *"VARA HF"*"amrron vara --hf"* ]]
}

@test "minor5: update --post skips VARA rows quietly (they are not catalog apps)" {
  make_origin
  load_cmd update
  XX_CATALOG="$BATS_TEST_TMPDIR/cat.sh"
  printf 'catdesc d "d"\n' > "$XX_CATALOG"
  cat_load
  state_set vara-hf 4.8.9 manual ok
  state_set vara-fm float manual skipped
  run_install() { printf 'RUN_INSTALL %s\n' "$*" >> "$STUB_LOG"; RUN_ORDER=(); return 0; }
  template_render_all() { printf 'RENDER\n' >> "$STUB_LOG"; }
  run -0 cmd_main --apps
  [[ "$output" != *"no longer in the catalog"* ]]
  run -1 grep -q RUN_INSTALL "$STUB_LOG"
}

@test "I1: update --post writes the app settings after upgrading; a failure is a note" {
  make_origin
  load_cmd update
  XX_CATALOG="$BATS_TEST_TMPDIR/cat.sh"
  printf 'catdesc d "d"\n' > "$XX_CATALOG"
  cat_load
  template_render_all() { printf 'RENDER\n' >> "$STUB_LOG"; }
  run -0 cmd_main --post v0.1.0
  grep -qx RENDER "$STUB_LOG"
  template_render_all() { return 1; }
  run -0 cmd_main --apps
  [[ "$output" == *"amrron user --edit"* ]]
}

# ---------------------------------------------------------------- weekly update notice

notice_env() { # a desktop session: systemd user manager, session bus, notify-send stub
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"; mkdir -p "$XDG_RUNTIME_DIR"
  export DBUS_SESSION_BUS_ADDRESS="unix:path=$XDG_RUNTIME_DIR/bus"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\nprintf "notify-send %%s\\n" "$*" >> "%s"\n' "$STUB_LOG" > "$BATS_TEST_TMPDIR/bin/notify-send"
  chmod +x "$BATS_TEST_TMPDIR/bin/notify-send"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}
UNITDIR() { printf '%s/systemd/user\n' "$XDG_CONFIG_HOME"; }

@test "notice: a newer release is written to update-available and shown on the desktop once; nothing else changes" {
  make_origin; notice_env
  run -0 dispatch update --check --notify-only
  [ -z "$output" ]
  [ "$(cat "$XX_STATE_DIR/update-available")" = v0.2.0 ]
  [ "$(grep -c '^notify-send' "$STUB_LOG")" -eq 1 ]
  grep -q '^notify-send .*amrron v0.2.0 is available — run: amrron update' "$STUB_LOG"
  run -0 dispatch update --check --notify-only
  [ "$(grep -c '^notify-send' "$STUB_LOG")" -eq 1 ]
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v0.1.0 ]
  [ ! -e "$XX_STATE_DIR/prev_tag" ]
  [ ! -e "$XX_LOG_DIR/latest.log" ]
}

@test "notice: a release newer than the one already shown is shown again" {
  make_origin; notice_env
  run -0 dispatch update --check --notify-only
  local w="$BATS_TEST_TMPDIR/work" g="git -c user.name=t -c user.email=t@t.invalid"
  printf '0.2.1\n' > "$w/VERSION"; $g -C "$w" commit -q -am three; $g -C "$w" tag v0.2.1
  $g -C "$w" push -q "$ORIGIN" v0.2.1
  run -0 dispatch update --check --notify-only
  [ "$(cat "$XX_STATE_DIR/update-available")" = v0.2.1 ]
  [ "$(grep -c '^notify-send' "$STUB_LOG")" -eq 2 ]
}

@test "notice: with no desktop session it only writes the file (and tries the desktop notice next time)" {
  make_origin; notice_env
  unset DBUS_SESSION_BUS_ADDRESS
  run -0 dispatch update --check --notify-only
  [ "$(cat "$XX_STATE_DIR/update-available")" = v0.2.0 ]
  run -1 grep -q '^notify-send' "$STUB_LOG"
  [ ! -e "$XX_STATE_DIR/update-notified" ]
}

@test "notice: up to date clears update-available" {
  make_origin; notice_env
  git -C "$XX_REPO_DIR" checkout -q v0.2.0
  printf 'v0.2.0\n' > "$XX_STATE_DIR/update-available"
  run -0 dispatch update --check --notify-only
  [ ! -e "$XX_STATE_DIR/update-available" ]
  run -1 grep -q '^notify-send' "$STUB_LOG"
}

@test "notice: a failed download is silent, exits 0 and is logged" {
  make_origin; notice_env
  unset XX_UPDATE_TEST_FILE_REMOTE
  run -0 dispatch update --check --notify-only
  [ -z "$output" ]
  [ ! -e "$XX_STATE_DIR/update-available" ]
  run -1 grep -q '^notify-send' "$STUB_LOG"
  grep -rq 'Weekly update check: could not download the list of versions' "$XX_LOG_DIR"
}

@test "notice: --notify on writes and switches on the weekly timer (journaled); off switches it off and removes it" {
  make_origin; notice_env
  run -0 dispatch update --notify on
  grep -qx 'OnCalendar=weekly' "$(UNITDIR)/amrron-update-check.timer"
  grep -qx 'Persistent=true' "$(UNITDIR)/amrron-update-check.timer"
  grep -qx 'RandomizedDelaySec=6h' "$(UNITDIR)/amrron-update-check.timer"
  grep -q "^ExecStart=.*bin/dispatch\"\? update --check --notify-only$" "$(UNITDIR)/amrron-update-check.service"
  grep -q 'systemctl --user enable --now amrron-update-check.timer' "$STUB_LOG"
  journal_list update | grep -q 'amrron-update-check.timer'
  printf 'v0.2.0\n' > "$XX_STATE_DIR/update-available"
  run -0 dispatch update --notify off
  [ ! -e "$(UNITDIR)/amrron-update-check.timer" ]
  [ ! -e "$(UNITDIR)/amrron-update-check.service" ]
  grep -q 'systemctl --user disable --now amrron-update-check.timer' "$STUB_LOG"
  [ -z "$(journal_list update)" ]
  [ ! -e "$XX_STATE_DIR/update-available" ]
  # off stays off: the check does nothing and an update does not switch it back on
  run -0 dispatch update --check --notify-only
  [ ! -e "$XX_STATE_DIR/update-available" ]
  run -0 dispatch update --post v0.1.0
  [ ! -e "$(UNITDIR)/amrron-update-check.timer" ]
  run -2 dispatch update --notify maybe
}

@test "notice: off without a desktop session still removes the timer for good" {
  make_origin; notice_env
  run -0 dispatch update --notify on
  export SYSTEMCTL_STUB_SYSRUN_RC=1
  run -0 dispatch update --notify off
  [ ! -e "$(UNITDIR)/amrron-update-check.timer" ]
  [ ! -e "$(UNITDIR)/timers.target.wants/amrron-update-check.timer" ]
  [ -z "$(journal_list update)" ]
}

@test "notice: an update switches the weekly check on for existing users and clears the waiting notice" {
  make_origin; notice_env
  printf 'v0.2.0\n' > "$XX_STATE_DIR/update-available"
  run -0 dispatch update
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v0.2.0 ]
  [ ! -e "$XX_STATE_DIR/update-available" ]
  [ -f "$(UNITDIR)/amrron-update-check.timer" ]
}

@test "notice: any interactive command prints one line about the waiting update" {
  make_origin
  printf 'v0.2.0\n' > "$XX_STATE_DIR/update-available"
  export XX_TEST_TTY=1
  run dispatch log --path
  [[ "$output" == *"amrron v0.2.0 is available. Run: amrron update"* ]]
  [ "$(grep -c 'is available' <<< "$output")" -eq 1 ]
}

@test "notice: no line without a terminal, under --yes, for update or doctor, or when notices are off" {
  make_origin
  printf 'v0.2.0\n' > "$XX_STATE_DIR/update-available"
  run dispatch log --path
  [[ "$output" != *"is available"* ]]
  export XX_TEST_TTY=1
  run dispatch log --path --yes
  [[ "$output" != *"is available"* ]]
  run dispatch update --bogus
  [[ "$output" != *"is available"* ]]
  run dispatch doctor --bogus
  [[ "$output" != *"is available"* ]]
  printf 'UPDATE_NOTIFY=off\n' > "$XX_CONFIG_DIR/update.conf"
  run dispatch log --path
  [[ "$output" != *"is available"* ]]
  # a broken file never prints junk
  rm -f "$XX_CONFIG_DIR/update.conf"
  printf 'v0.2.0; rm -rf ~\n' > "$XX_STATE_DIR/update-available"
  run dispatch log --path
  [[ "$output" != *"is available"* ]]
  # the test switch does nothing outside bats
  printf 'v0.2.0\n' > "$XX_STATE_DIR/update-available"
  run env -u BATS_TEST_FILENAME "$XX_REPO_DIR/bin/dispatch" log --path
  [[ "$output" != *"is available"* ]]
}

@test "notice: doctor says whether the weekly check is on and whether an update is waiting" {
  load_cmd doctor
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"; mkdir -p "$XDG_RUNTIME_DIR"
  run _doctor_update_notice
  [[ "$output" == *"weekly update check is off"* ]]
  [[ "$output" == *"$XX_PREFIX update --notify on"* ]]
  mkdir -p "$(UNITDIR)"; : > "$(UNITDIR)/amrron-update-check.timer"
  export SYSTEMCTL_STUB_ENABLED="amrron-update-check.timer"
  run _doctor_update_notice
  [[ "$output" == *"weekly update check is on"* ]]
  [[ "$output" != *"is available"* ]]
  printf 'v0.2.0\n' > "$XX_STATE_DIR/update-available"
  run _doctor_update_notice
  [[ "$output" == *"v0.2.0 is available"* ]]
  [[ "$output" == *"$XX_PREFIX update"* ]]
}

# ---------------------------------------------------------------- date release tags

date_origin() { # make_origin, plus date tags on new commits: v26.12.18, v26.12.18.2, v27.1.3 and junk
  make_origin
  local w="$BATS_TEST_TMPDIR/work" g="git -c user.name=t -c user.email=t@t.invalid" t
  for t in v26.12.18 v26.12.18.2 v27.1.3; do
    printf '%s\n' "$t" > "$w/VERSION"; $g -C "$w" commit -q -am "$t"; $g -C "$w" tag "$t"
  done
  printf 'junk\n' > "$w/VERSION"; $g -C "$w" commit -q -am junk
  for t in v26.12 v26.12.18.x v99.1 v99.1.1.1.1 v99.1.1-rc1; do $g -C "$w" tag "$t"; done
  $g -C "$w" push -q --tags "$ORIGIN"
  git -C "$XX_REPO_DIR" fetch -q --tags origin
}

@test "date tags: the newest of v26.12.18, v26.12.18.2 and v27.1.3 is v27.1.3; malformed tags never count" {
  date_origin
  load_cmd update
  [ "$(_update_newest)" = v27.1.3 ]
  git -C "$XX_REPO_DIR" tag -d v27.1.3 >/dev/null
  [ "$(_update_newest)" = v26.12.18.2 ]
  git -C "$XX_REPO_DIR" tag -d v26.12.18.2 >/dev/null
  [ "$(_update_newest)" = v26.12.18 ]
  _update_is_ref v26.12.18.2
  _update_is_ref v26.12.18
  _update_is_ref v0.1.0
  run -1 _update_is_ref v26.12
  run -1 _update_is_ref v26.12.18.x
  run -1 _update_is_ref v26.12.18.2.1
  _update_up_to_date v26.12.18.2 v26.12.18
  run -1 _update_up_to_date v26.12.18 v26.12.18.2
}

@test "date tags: check, update and rollback work with a same-day v26.12.18.2" {
  date_origin
  git -C "$ORIGIN" tag -d v27.1.3 >/dev/null
  git -C "$XX_REPO_DIR" checkout -q v26.12.18
  run -0 dispatch update --check
  [[ "$output" == *"A newer version is available: v26.12.18.2 (you have v26.12.18)"* ]]
  run -0 dispatch update
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v26.12.18.2 ]
  [ "$(cat "$XX_STATE_DIR/prev_tag")" = v26.12.18 ]
  run -0 dispatch update --check
  [[ "$output" == *"already have the newest version (v26.12.18.2)"* ]]
  run -0 dispatch update --rollback
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v26.12.18 ]
  printf 'v26.12.18.2\n' > "$XX_STATE_DIR/prev_tag"
  run -0 dispatch update --rollback
  [ "$(git -C "$XX_REPO_DIR" describe --tags --exact-match)" = v26.12.18.2 ]
}

@test "date tags: the weekly notice and the command line accept v26.12.18.2" {
  date_origin
  git -C "$ORIGIN" tag -d v27.1.3 >/dev/null
  git -C "$XX_REPO_DIR" checkout -q v26.12.18
  run -0 dispatch update --check --notify-only
  [ "$(cat "$XX_STATE_DIR/update-available")" = v26.12.18.2 ]
  export XX_TEST_TTY=1
  run dispatch log --path
  [[ "$output" == *"amrron v26.12.18.2 is available"* ]]
  run -0 env XX_STATE_DIR="$XX_STATE_DIR" XX_CONFIG_DIR="$XX_CONFIG_DIR" "$REPO_ROOT/config/conky/amrron-status.sh" update
  [ "$output" = "v26.12.18.2: amrron update" ]
}

# ---------------------------------------------------------------- --version

@test "version: --version is the release tag checked out (a same-day vYY.M.D.N too)" {
  date_origin
  run -0 dispatch --version
  [ "$output" = v0.1.0 ]
  git -C "$XX_REPO_DIR" checkout -q v26.12.18.2
  run -0 dispatch --version
  [ "$output" = v26.12.18.2 ]
}

@test "version: a commit that is not a release, or a malformed tag, is dev-<short commit>" {
  date_origin
  git -C "$XX_REPO_DIR" checkout -q v26.12.18.x
  run -0 dispatch --version
  [ "$output" = "dev-$(git -C "$XX_REPO_DIR" rev-parse --short=8 HEAD)" ]
}

@test "version: without a git checkout (or without git) it is brand.sh's version" {
  make_origin
  rm -rf "$XX_REPO_DIR/.git"
  run -0 dispatch --version
  [ "$output" = "$XX_VERSION" ]
  make_origin_nogit_path="$BATS_TEST_TMPDIR/nogit"; mkdir -p "$make_origin_nogit_path"
  local b; for b in bash dirname readlink sed; do ln -sf "$(command -v "$b")" "$make_origin_nogit_path/$b"; done
  run -0 env PATH="$make_origin_nogit_path" "$XX_REPO_DIR/bin/dispatch" --version
  [ "$output" = "$XX_VERSION" ]
}

@test "the weekly update check has a start timeout so a stalled download can't block next week's" {
  grep -qx 'TimeoutStartSec=15min' "$XX_REPO_DIR/config/templates/systemd/amrron-update-check.service.tmpl"
}

@test "nocall: doctor shows the listen-only note without a callsign, and it is not a failure" {
  load_cmd doctor
  state_set wsjtx float apt ok
  write_radio_conf
  printf 'XX_CALL=NOCALL\nXX_GRID=\n' > "$XX_CONFIG_DIR/user.conf"
  run -0 cmd_main
  [[ "$output" == *"No callsign set: the radio apps are set up to listen only. Don't transmit until you have a license and have run: amrron user --edit"* ]]
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\n' > "$XX_CONFIG_DIR/user.conf"
  run -0 cmd_main
  [[ "$output" != *"No callsign set"* ]]
}

@test "nocall I1: doctor says a blank grid makes ARIM send a made-up grid" {
  load_cmd doctor
  state_set wsjtx float apt ok
  write_radio_conf
  printf 'XX_CALL=KD7ABC\nXX_GRID=\n' > "$XX_CONFIG_DIR/user.conf"
  run -0 cmd_main
  [[ "$output" == *"No grid square set: ARIM, gARIM and vARIM send a made-up grid (DM65)"* ]]
}
