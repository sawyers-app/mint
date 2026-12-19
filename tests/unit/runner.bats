#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export USER=tester XX_UI=plain
  export XX_FAIL_FILE="$BATS_TEST_TMPDIR/outer-fail"
  export CALLS="$BATS_TEST_TMPDIR/calls" MARK="$BATS_TEST_TMPDIR/mark"
  mkdir -p "$MARK"
  : > "$CALLS"
  # Fixture catalog + hooks, shared with the standalone interrupt script.
  cat > "$BATS_TEST_TMPDIR/apps.sh" <<'CAT'
catdesc utilities "Handy helpers"
app a name="Alpha" cat=utilities platform=none easy=no method=apt pkg=alpha desc="A"
app b name="Hamlib" cat=utilities platform=none easy=no method=apt pkg=hamlib desc="B"
app c name="Carrot" cat=utilities platform=none easy=no method=apt pkg=carrot deps="b" desc="C"
app d name="Delta" cat=utilities platform=none easy=no method=apt pkg=delta desc="D"
app e name="Echo" cat=utilities platform=none easy=no method=deb ver=1.2 pkg=echo desc="E"
CAT
  cat > "$BATS_TEST_TMPDIR/hooks.sh" <<'HOOKS'
_ok_install() { echo "install $1" >> "$CALLS"; : > "$MARK/$1"; }
_chk() { [ -e "$MARK/$1" ]; }
a::install() { [ "${A_SLOW:-}" = 1 ] && { sleep 20; true; }; _ok_install a; }
a::check() { [ -e "$MARK/a" ] || return 1; [ "${A_CHECK_INT:-}" = 1 ] && kill -INT $$; return 0; }
b::check() { _chk b; }
b::install() {
  echo "install b" >> "$CALLS"
  case "${B_MODE:-network}" in
    ok) : > "$MARK/b" ;;
    network) method_fail network "Could not download Hamlib. Check your internet connection, then retry." ;;
    svc) method_fail dependency "OpenTAK Server did not start. Run 'sudo systemctl status opentakserver' to see why, then retry." ;;
    skip) method_fail user_skipped "user said no" ;;
    bare) return 1 ;;
    int) sleep "${B_SLEEP:-30}" & kill -INT $$; wait ;;   # B_SLEEP: a duration of its own per test (they run in parallel; pgrep looks for it)
    int2) echo 0 > "$STUB_LOG.int-again"; sleep 32 & kill -INT $$; wait ;;
    grand) bash -c 'sleep 31; true' & kill -INT $$; wait ;;
  esac
}
c::install() { _ok_install c; }
c::check() { _chk c; }
d::install() { _ok_install d; }
d::check() { _chk d; }
e::install() { _ok_install e; }
e::check() { _chk e; }
HOOKS
  _load_libs
}

_load_libs() {
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  source "$REPO_ROOT/lib/ui.sh"
  source "$REPO_ROOT/lib/journal.sh"
  source "$REPO_ROOT/lib/download.sh"
  source "$REPO_ROOT/lib/catalog.sh"
  source "$REPO_ROOT/lib/methods.sh"
  source "$REPO_ROOT/lib/state.sh"
  source "$REPO_ROOT/lib/runner.sh"
  xx_paths_init
  log_init
  XX_LINT_PARTIAL=yes cat_load "$BATS_TEST_TMPDIR/apps.sh"
  source "$BATS_TEST_TMPDIR/hooks.sh"
}

@test "failing app b: exit 3, b shows its reason, c is a dependency failure, a and d are installed" {
  run run_install a b c d
  [ "$status" -eq 3 ]
  [[ "$output" == *"✓ Alpha"* ]]
  [[ "$output" == *"✓ Delta"* ]]
  [[ "$output" == *"✗ Hamlib — Could not download Hamlib. Check your internet connection, then retry."* ]]
  [[ "$output" == *"✗ Carrot"* ]]
  [[ "$output" == *"needs Hamlib, which failed"* ]]
  [[ "$output" == *"2 installed · 2 failed · 0 already current"* ]]
  [[ "$output" == *"Retry: amrron setup --only b"* ]]
  [[ "$output" == *"Retry: amrron setup --only c"* ]]
  [[ "$output" == *"Retry all failed: amrron setup --only b,c"* ]]
  [[ "$output" == *"Full log: $XX_LOG_FILE"* ]]
  [ "$(grep -c '^install c$' "$CALLS")" -eq 0 ]
}

@test "summary lists failures first" {
  run run_install a b d
  [ "$status" -eq 3 ]
  fpos="${output%%✗ Hamlib*}"; apos="${output%%✓ Alpha*}"
  [ "${#fpos}" -lt "${#apos}" ]
}

@test "state records ok as float for apt, catalog ver for deb, failed:<class> otherwise" {
  run run_install a b c e
  [ "$(state_get a ver)" = float ]
  [ "$(state_get a method)" = apt ]
  [ "$(state_get a status)" = ok ]
  [ "$(state_get e ver)" = 1.2 ]
  [ "$(state_get e method)" = deb ]
  [ "$(state_get b status)" = failed:network ]
  [ "$(state_get c status)" = failed:dependency ]
}

@test "re-run: a and d are current with no install calls" {
  run run_install a b c d
  : > "$CALLS"
  run run_install a b c d
  [ "$status" -eq 3 ]
  [[ "$output" == *"↷ Alpha"* ]]
  [[ "$output" == *"↷ Delta"* ]]
  [[ "$output" == *"2 already current"* ]]
  [ "$(grep -c '^install [ad]$' "$CALLS")" -eq 0 ]
}

@test "state says ok but check fails: app is reinstalled" {
  run run_install a
  rm -f "$MARK/a"
  : > "$CALLS"
  run run_install a
  [ "$status" -eq 0 ]
  [ "$(grep -c '^install a$' "$CALLS")" -eq 1 ]
}

@test "retry after fixing b installs b and c" {
  run run_install a b c
  B_MODE=ok
  run run_install a b c
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 installed · 0 failed · 1 already current"* ]]
  [ "$(state_get c status)" = ok ]
}

@test "user_skipped: not a failure, state skipped, dependents fail naming the skip, retry line shown" {
  B_MODE=skip
  run run_install b c
  [ "$status" -eq 3 ]
  [ "$(state_get b status)" = skipped ]
  [[ "$output" == *"↷ Hamlib — skipped — you can run it later"* ]]
  [[ "$output" == *"Retry: amrron setup --only b"* ]]
  [[ "$output" == *"needs Hamlib, which was skipped"* ]]
  run run_install b
  [ "$status" -eq 0 ]
  [[ "$output" != *"1 failed"* ]]
}

@test "failure with no recorded class becomes unknown" {
  B_MODE=bare
  run run_install b
  [ "$status" -eq 3 ]
  [ "$(state_get b status)" = failed:unknown ]
}

@test "install that passes but fails its check is a failure" {
  b::install() { echo "install b" >> "$CALLS"; }
  run run_install b
  [ "$status" -eq 3 ]
  [ "$(state_get b status)" = failed:unknown ]
}

@test "configure hook runs between install and check" {
  a::configure() { echo "configure a" >> "$CALLS"; }
  run run_install a
  [ "$status" -eq 0 ]
  [ "$(sed -n 2p "$CALLS")" = "configure a" ]
}

@test "failing configure fails the app" {
  a::configure() { return 1; }
  run run_install a
  [ "$status" -eq 3 ]
  [ "$(state_get a status)" = failed:unknown ]
}

@test "progress line names the app and position" {
  run run_install a d
  [[ "$output" == *"[1/2] Installing Alpha…"* ]]
  [[ "$output" == *"[2/2] Installing Delta…"* ]]
}

@test "install output goes to the log, not the screen" {
  a::install() { echo "noisy-output-xyz"; : > "$MARK/a"; }
  run run_install a
  grep -q noisy-output-xyz "$XX_LOG_FILE"
  [[ "$output" != *noisy-output-xyz* ]]
}

@test "dependencies are installed first (cat_resolve)" {
  B_MODE=ok
  run run_install c
  [ "$(sed -n 1p "$CALLS")" = "install b" ]
  [ "$(sed -n 2p "$CALLS")" = "install c" ]
}

@test "RUNNER_REASON has a sentence for every class" {
  local c
  for c in network download checksum apt_lock dpkg_interrupted dependency build disk_full unsupported user_skipped unknown; do
    [ -n "${RUNNER_REASON[$c]}" ]
  done
  [[ "${RUNNER_REASON[network]}" == *"internet connection"* ]]
}

@test "run_install restores XX_FAIL_FILE and leaves no INT trap" {
  before="$(trap -p INT)"
  rc=0
  run_install a b > /dev/null 2>&1 || rc=$?
  [ "$rc" -eq 3 ]
  [ "$(trap -p INT)" = "$before" ]
  [ "$XX_FAIL_FILE" = "$BATS_TEST_TMPDIR/outer-fail" ]
}

@test "run_install restores a pre-existing INT trap" {
  trap 'echo mine' INT
  run_install a > /dev/null 2>&1
  [[ "$(trap -p INT)" == *"echo mine"* ]]
  trap - INT
}

@test "run_install without log_init returns 70" {
  unset XX_LOG_FILE
  run run_install a
  [ "$status" -eq 70 ]
  [[ "$output" == *log_init* ]]
}

@test "unknown id is refused with exit 2" {
  run run_install nope
  [ "$status" -eq 2 ]
}

_mkdrive() {
  cat > "$BATS_TEST_TMPDIR/drive.sh" <<DRV
set -Eeuo pipefail
export REPO_ROOT="$REPO_ROOT"
for f in brand core ui journal download catalog methods state runner; do
  source "\$REPO_ROOT/lib/\$f.sh"
done
xx_paths_init; log_init
XX_LINT_PARTIAL=yes cat_load "$BATS_TEST_TMPDIR/apps.sh"
source "$BATS_TEST_TMPDIR/hooks.sh"
run_install "\$@"
DRV
}

@test "SIGINT mid-app: exit 130, app recorded failed:unknown 'interrupted', next run skips a" {
  _mkdrive
  export B_MODE=int
  run timeout 60 bash "$BATS_TEST_TMPDIR/drive.sh" a b c d
  [ "$status" -eq 130 ]
  [[ "$output" == *"✗ Hamlib"* ]]
  [[ "$output" == *"interrupted"* ]]
  [[ "$output" == *"Full log:"* ]]
  [ "$(state_get a status)" = ok ]
  [ "$(state_get b status)" = failed:unknown ]
  [ "$(grep -c '^install c$' "$CALLS")" -eq 0 ]
  [[ "$output" == *"Not started: Carrot, Delta"* ]]
  [[ "$output" == *"Retry: amrron setup --only c,d"* ]]
  [[ "$output" == *"sudo dpkg --configure -a"* ]]
  run /usr/bin/pgrep -f 'sleep 30'
  [ "$status" -ne 0 ]
  : > "$CALLS"
  export B_MODE=ok
  run timeout 60 bash "$BATS_TEST_TMPDIR/drive.sh" a b c d
  [ "$status" -eq 0 ]
  [ "$(grep -c '^install a$' "$CALLS")" -eq 0 ]
  [[ "$output" == *"↷ Alpha"* ]]
}

@test "gum backend (background subshell): failure class and state still come through" {
  export XX_UI=gum
  run run_install a b c
  [ "$status" -eq 3 ]
  [ "$(state_get a status)" = ok ]
  [ "$(state_get b status)" = failed:network ]
  [ "$(state_get c status)" = failed:dependency ]
  [[ "$output" == *"Could not download Hamlib. Check your internet connection"* ]]
}

@test "SIGINT during the already-current check: exit 130, summary on screen, no unbound variable" {
  _mkdrive
  run timeout 60 bash "$BATS_TEST_TMPDIR/drive.sh" a d
  [ "$status" -eq 0 ]
  A_CHECK_INT=1 run --separate-stderr timeout 60 bash "$BATS_TEST_TMPDIR/drive.sh" a d
  [ "$status" -eq 130 ]
  [[ "$output" == *"Full log:"* ]]
  [[ "$output" == *"Not started: Alpha, Delta"* ]]
  [[ "$stderr" != *"unbound variable"* ]]
}

@test "SIGINT: grandchildren of the job do not survive" {
  _mkdrive
  B_MODE=grand run timeout 60 bash "$BATS_TEST_TMPDIR/drive.sh" b
  [ "$status" -eq 130 ]
  sleep 1
  run /usr/bin/pgrep -f 'sleep 31'
  [ "$status" -ne 0 ]
}

@test "gum backend: Ctrl+C mid-app records interrupted and exits 130 (no gum spinner in the way)" {
  _mkdrive
  B_MODE=int B_SLEEP=33 XX_UI=gum run timeout 60 bash "$BATS_TEST_TMPDIR/drive.sh" b
  [ "$status" -eq 130 ]
  [[ "$output" == *"interrupted"* ]]
  [ "$(state_get b status)" = failed:unknown ]
  run -1 grep -q 'gum spin' "$STUB_LOG"
  sleep 1
  run /usr/bin/pgrep -f 'sleep 33'
  [ "$status" -ne 0 ]
}

@test "live display: on a terminal an overall line sits above the app's own line" {
  a::install() { echo "Setting up alpha-thing (1.0) ..."; sleep 0.6; _ok_install a; }
  export XX_PROGRESS_TTY=1 XX_PROGRESS_TICK=0.05
  local w frame
  for w in 40 80 120; do
    : > "$MARK/a"; rm -f "$MARK/a"
    XX_PROGRESS_COLS=$w run --separate-stderr run_install a d
    [ "$status" -eq 0 ]
    [[ "$stderr" == *"Installing apps"*"1 of 2"*$'\n'"Alpha 0:0"* ]] || [ "$w" -eq 40 ]
    [[ "$stderr" == *"Installing apps"* ]]
    [[ "$stderr" == *$'\033[1A'* ]]
    while IFS= read -r -d $'\r' frame; do
      frame="${frame//$'\033[K'/}"; frame="${frame//$'\033[1A'/}"
      while IFS= read -r l; do
        [ "$(LC_ALL=C.UTF-8 bash -c 'printf %s "${#1}"' _ "$l")" -le $((w - 1)) ]
      done <<< "$frame"
    done <<< "$stderr"
  done
}

@test "live display: without a terminal the [n/N] lines are unchanged and no live line is drawn" {
  run --separate-stderr run_install a d
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"… [1/2] Installing Alpha…"*"… [2/2] Installing Delta…"* ]]
  [[ "$stderr" != *$'\r'* ]]
}

@test "configure hook: method_fail class is kept; bare failure is logged" {
  a::configure() { method_fail network "cfg boom"; }
  run run_install a
  [ "$status" -eq 3 ]
  [ "$(state_get a status)" = failed:network ]
  a::configure() { return 1; }
  run run_install a
  [ "$(state_get a status)" = failed:unknown ]
  grep -q "a installed, but its setup step failed." "$XX_LOG_FILE"
}

@test "dependency failure tells the user what to do next" {
  run run_install b c
  [[ "$output" == *"needs Hamlib, which failed — fix Hamlib first, then retry"* ]]
}

# ---------------------------------------------------------------- final review fixes (part B)

_manual_cat() {
  cat >> "$BATS_TEST_TMPDIR/apps.sh" <<'CAT'
app m name="Manual App" cat=utilities platform=none easy=no method=manual hint="Download it yourself from https://example.org/m" bin=mbin desc="M"
app n name="Needs Manual" cat=utilities platform=none easy=no method=apt pkg=n deps="m" desc="N"
CAT
  XX_LINT_PARTIAL=yes cat_load "$BATS_TEST_TMPDIR/apps.sh"
}

@test "I2a: a manual app never prompts: it is listed under Things to do next, not failed or skipped" {
  _manual_cat
  run run_install m < /dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"0 installed · 0 failed · 0 already current · 1 to do by hand"* ]]
  [[ "$output" == *"Things to do next"* ]]
  [[ "$output" == *"Manual App: Download it yourself from https://example.org/m"* ]]
  [[ "$output" == *"When that is done, run: amrron setup --only m"* ]]
  [[ "$output" != *"Retry: amrron setup --only m"* ]]
  [[ "$output" != *"skipped"* ]]
  run state_get m status
  [ "$status" -ne 0 ]
}

@test "I2a: a manual app the user has installed is detected and recorded" {
  _manual_cat
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/sh\n' > "$BATS_TEST_TMPDIR/bin/mbin"
  chmod +x "$BATS_TEST_TMPDIR/bin/mbin"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run run_install m
  [ "$status" -eq 0 ]
  [[ "$output" == *"✓ Manual App — installed"* ]]
  [ "$(state_get m status)" = ok ]
}

@test "I2a: an app that needs a manual app that is not there yet names it" {
  _manual_cat
  run run_install n
  [ "$status" -eq 3 ]
  [[ "$output" == *"needs Manual App, which you install by hand"* ]]
}

@test "I3: a note from inside an install job reaches the summary under Things to do next" {
  a::install() { _ok_install a; ui_note "Alpha: log out and back in once."; }
  run run_install a d
  [ "$status" -eq 0 ]
  [[ "$output" == *"Things to do next"* ]]
  [[ "$output" == *"• Alpha: log out and back in once."* ]]
  tail="${output##*Things to do next}"
  [[ "$tail" == *"Alpha: log out and back in once."* ]]
}

@test "I3: the catalog note of a freshly installed app is shown under its summary line" {
  cat >> "$BATS_TEST_TMPDIR/apps.sh" <<'CAT'
app t name="Texty" cat=utilities platform=none easy=no method=apt pkg=t note="Text-only. Open a terminal and type: texty" desc="T"
t::install() { _ok_install t; }
t::check() { _chk t; }
CAT
  XX_LINT_PARTIAL=yes cat_load "$BATS_TEST_TMPDIR/apps.sh"
  run run_install t
  [ "$status" -eq 0 ]
  [[ "$output" == *"✓ Texty — installed"*"Text-only. Open a terminal and type: texty"* ]]
}

@test "I4: run_install asks for sudo once, keeps it fresh in the background, and stops the refresher" {
  export XX_SUDO_REFRESH_SECS=1
  a::install() { sleep 3; _ok_install a; }
  run run_install a
  [ "$status" -eq 0 ]
  [ "$(grep -c '^sudo -v$' "$STUB_LOG")" -ge 2 ]
  sleep 2
  n="$(grep -c '^sudo -v$' "$STUB_LOG")"
  sleep 2
  [ "$(grep -c '^sudo -v$' "$STUB_LOG")" -eq "$n" ]
}

@test "I4: a refused sudo password stops the run before anything installs" {
  SUDO_STUB_RC=1 run run_install a
  [ "$status" -eq 1 ]
  [[ "$output" == *"sudo -v"* ]]
  [ ! -s "$CALLS" ]
}

@test "I4: sudo inside a job never prompts; an expired password fails cleanly with a sudo -v fix" {
  a::install() { run_logged sudo true || { method_fail dependency "sudo failed"; return 1; }; _ok_install a; }
  SUDO_STUB_EXPIRED=1 run run_install a
  [ "$status" -eq 3 ]
  [[ "$output" == *"✗ Alpha"*"sudo -v"* ]]
  [ ! -s "$CALLS" ]
}

@test "SIGINT twice (Ctrl+C pressed again during the cleanup): still records, summarises and exits 130" {
  _mkdrive
  B_MODE=int2 run timeout 60 bash "$BATS_TEST_TMPDIR/drive.sh" a b c
  [ "$status" -eq 130 ]
  [ ! -e "$STUB_LOG.int-again" ]   # the second SIGINT really was sent
  [[ "$output" == *"interrupted"* ]]
  [[ "$output" == *"Full log:"* ]]
  [ "$(state_get b status)" = failed:unknown ]
  sleep 1
  run /usr/bin/pgrep -f 'sleep 32'
  [ "$status" -ne 0 ]
}

# ---- final whole-branch review (slice B I1) ----

@test "final B-I1: the summary shows the method's own message and fix, not the class's generic sentence" {
  B_MODE=svc run run_install b
  [ "$status" -eq 3 ]
  [[ "$output" == *"✗ Hamlib — OpenTAK Server did not start. Run 'sudo systemctl status opentakserver' to see why, then retry."* ]]
  [[ "$output" != *"apt-get install -f"* ]]
}

@test "final B-I1: a failure with no message of its own still gets the class's sentence; no stale message leaks" {
  printf 'STALE message from an earlier app\n' > "$XX_FAIL_FILE.msg"
  _runner_dir_for_test="$BATS_TEST_TMPDIR"
  B_MODE=bare run run_install b
  [ "$status" -eq 3 ]
  [[ "$output" != *"STALE"* ]]
  [[ "$output" == *"✗ Hamlib"* ]]
}

@test "live display (M10): one app has no overall line" {
  export XX_PROGRESS_TTY=1 XX_PROGRESS_TICK=0.05 XX_PROGRESS_COLS=80
  a::install() { sleep 0.3; _ok_install a; }
  run --separate-stderr run_install a
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Alpha 0:0"* ]]
  [[ "$stderr" != *"Installing apps"* ]]
}
