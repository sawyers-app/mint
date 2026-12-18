#!/usr/bin/env bats
# amrron doctor / log / update (cmd/doctor.sh, cmd/log.sh, cmd/update.sh).
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  local _lib
  for _lib in ui state journal download catalog methods preflight runner identity; do
    source "$REPO_ROOT/lib/$_lib.sh"
  done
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
  export ID_STUB_GROUPS="tester users dialout"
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

@test "doctor: nothing is changed and sudo is never run" {
  load_cmd doctor
  state_set wsjtx float apt ok
  write_radio_conf
  run -0 cmd_main
  ! grep -q '^sudo ' "$STUB_LOG"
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

@test "doctor: groups listed in radio.conf are required too" {
  load_cmd doctor
  write_radio_conf 'XX_GROUPS="dialout plugdev"'
  run -1 cmd_main
  [[ "$output" == *"plugdev"* ]]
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
  ! grep -q -- '--configure' "$STUB_LOG"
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
  [[ "$output" != *"mode"* ]] || [[ "$output" != *"Mode"* ]]
  ! grep -q 'systemctl' "$STUB_LOG"
}

@test "doctor: active mode units are checked, an inactive one fails" {
  load_cmd doctor
  write_radio_conf
  declare -gA MODE_UNITS=([js8]="rigctld")
  printf 'js8\n' > "$XX_STATE_DIR/mode"
  run -0 cmd_main
  grep -q "^systemctl --user is-active ${XX_PREFIX}-rigctld.service" "$STUB_LOG"
  SYSTEMCTL_STUB_INACTIVE="${XX_PREFIX}-rigctld.service" run -1 cmd_main
  [[ "$output" == *"rigctld"* ]]
  [[ "$output" == *"$XX_PREFIX mode js8"* ]]
}

@test "doctor --journal lists the journal and runs no checks" {
  load_cmd doctor
  ID_STUB_GROUPS="tester" GETENT_STUB_LINE="" journal_group_add radio dialout
  : > "$STUB_LOG"
  run -0 cmd_main --journal
  [[ "$output" == *"dialout"* ]]
  ! grep -q '^dpkg-query' "$STUB_LOG"
}

@test "doctor: unknown option exits 2" {
  load_cmd doctor
  run -2 cmd_main --bogus
}

# ---------------------------------------------------------------- log

@test "log --path prints the newest log of an earlier run (the symlink target)" {
  mkdir -p "$XX_LOG_DIR"
  printf 'old\n' > "$XX_LOG_DIR/20200101-000000.log"
  printf 'newer\n' > "$XX_LOG_DIR/20200102-000000.log"
  ln -sfn "$XX_LOG_DIR/20200102-000000.log" "$XX_LOG_DIR/latest.log"
  run -0 "$REPO_ROOT/bin/dispatch" log --path
  [ "$output" = "$XX_LOG_DIR/20200102-000000.log" ]
}

@test "log: with no earlier log says so and exits 1" {
  run -1 "$REPO_ROOT/bin/dispatch" log --path
  [[ "$output" == *"no log"* ]] || [[ "$output" == *"No log"* ]]
}

@test "log: not a terminal, so it is printed with cat (no pager)" {
  printf 'hello log\n' > "$XX_LOG_DIR/20200102-000000.log"
  run -0 "$REPO_ROOT/bin/dispatch" log
  [[ "$output" == *"hello log"* ]]
}

@test "log --failures shows only the failed apps' sections" {
  cat > "$XX_LOG_DIR/20200102-000000.log" <<'L'
10:00:00 [INFO] ==== wsjtx begin ====
wsjtx chatter
10:00:01 [INFO] ==== wsjtx end: installed ====
10:00:02 [INFO] ==== js8call begin ====
js8call exploded here
10:00:03 [ERROR] Download failed
10:00:03 [INFO] ==== js8call end: failed (network) ====
10:00:04 [INFO] ==== hamclock end: failed (dependency) ====
L
  run -0 "$REPO_ROOT/bin/dispatch" log --failures
  [[ "$output" == *"js8call exploded here"* ]]
  [[ "$output" == *"hamclock end: failed"* ]]
  [[ "$output" != *"wsjtx chatter"* ]]
}

@test "log --failures with no failures says so" {
  printf '10:00:00 [INFO] ==== wsjtx end: installed ====\n' > "$XX_LOG_DIR/20200102-000000.log"
  run -0 "$REPO_ROOT/bin/dispatch" log --failures
  [[ "$output" == *"No failed apps"* ]]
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
  cp -R "$REPO_ROOT/bin" "$REPO_ROOT/lib" "$REPO_ROOT/cmd" "$w/"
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
  export XX_UPDATE_PROTOCOLS="file:https"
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

@test "update: fetches over https only" {
  make_origin
  unset XX_UPDATE_PROTOCOLS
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
  ! grep -q 'RUN_INSTALL.*olddeb' "$STUB_LOG"
  grep -q '^flatpak update --user -y' "$STUB_LOG"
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
}
