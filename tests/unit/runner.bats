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
    network) method_fail network "boom" ;;
    skip) method_fail user_skipped "user said no" ;;
    bare) return 1 ;;
    int) sleep 30 & kill -INT $$; wait ;;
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
  [[ "$output" == *"✗ Hamlib"* ]]
  [[ "$output" == *"${RUNNER_REASON[network]}"* ]]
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
  run pgrep -f 'sleep 30'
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
  [[ "$output" == *"${RUNNER_REASON[network]}"* ]]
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
  run pgrep -f 'sleep 31'
  [ "$status" -ne 0 ]
}

@test "gum spinner exit 130 (Ctrl+C read as a key): runner records interrupted and exits 130" {
  _mkdrive
  A_SLOW=1 XX_UI=gum GUM_STUB_ESC=1 run timeout 60 bash "$BATS_TEST_TMPDIR/drive.sh" a
  [ "$status" -eq 130 ]
  [[ "$output" == *"interrupted"* ]]
  [ "$(state_get a status)" = failed:unknown ]
  sleep 1
  run pgrep -f 'sleep 20'
  [ "$status" -ne 0 ]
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
