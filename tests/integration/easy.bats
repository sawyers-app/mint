#!/usr/bin/env bats
# End-to-end: the real Easy Install, in the test container, as user "tester" with real
# sudo and real network (no stubs, no install.sh, no git clone):
#   tests/run.sh integration
# Slow (hours when the amd64 image is emulated on Apple silicon): run it in the background.
#
# Exit 3 from Easy Install is accepted only when EVERY failed app is listed in
# tests/integration/known-container-gaps.txt. A failure for any other app is a real bug.
load '../helpers'
bats_require_minimum_version 1.5.0

setup_file() {
  if [ ! -f /.dockerenv ] && [ -z "${XX_IN_CONTAINER:-}" ]; then
    echo "easy.bats really installs software: run it with tests/run.sh integration (inside the test container)." >&2
    return 1
  fi
  # Start from what a stock Linux Mint has: take away the test-only tools (jq, git, ...).
  bash "$REPO_ROOT/tests/integration/mint-baseline.sh"
  # Same container fixes as smoke.sh: a real Mint desktop always has these.
  sudo mkdir -p /etc/xdg/menus/applications-merged /usr/share/desktop-directories
  # Flatpak apps (KeePassXC, Kleopatra) need the system message bus, which a container does not run.
  sudo apt-get update -qq >/dev/null
  sudo apt-get install -y -qq dbus >/dev/null
  sudo mkdir -p /run/dbus
  sudo dbus-daemon --system --fork
  # The test image is Ubuntu noble underneath a Mint userland; CI is allowed to say so.
  export XX_ALLOW_UBUNTU=1
  export XX_CALL=KD7ABC XX_GRID=CN87up
}

# gap_ids: ids in known-container-gaps.txt and the add-ons' (first field before " | ").
gap_ids() {
  local f
  for f in "$REPO_ROOT/tests/integration/known-container-gaps.txt" "$REPO_ROOT"/addons/*/tests/known-container-gaps.txt; do
    [ -f "$f" ] || continue
    sed -e '/^[[:space:]]*#/d' -e '/^[[:space:]]*$/d' -e 's/[[:space:]]*|.*$//' "$f"
  done
}

# failed_ids: ids whose last install attempt failed (state.tsv column 4 = failed:<class>).
failed_ids() {
  local f="$HOME/.local/state/amrron/state.tsv"
  [ -f "$f" ] || return 0
  awk -F'\t' '$4 ~ /^failed:/ { print $1 }' "$f"
}

# assert_failures_are_known_gaps: every failed app is a documented container gap.
assert_failures_are_known_gaps() {
  local id bad="" gaps
  gaps="$(gap_ids)"
  for id in $(failed_ids); do
    if ! printf '%s\n' "$gaps" | grep -qxF "$id"; then bad="$bad $id"; fi
  done
  if [ -n "$bad" ]; then
    echo "These apps failed and are NOT in known-container-gaps.txt (real bugs, or add them with a reason):$bad" >&2
    return 1
  fi
}

# easy_once <outfile>: run Easy Install (output shown live in the bats log and kept in
# <outfile>); print its exit code.
easy_once() {
  local out="$1" status=0
  { local rc=0; "$REPO_ROOT/bin/dispatch" setup --easy --yes 2>&1 || rc=$?; printf '__RC__=%s\n' "$rc"; } | tee "$out" >&3
  status="$(sed -n 's/^__RC__=//p' "$out" | tail -n 1)"
  printf '%s\n' "$status"
}

@test "easy: first run installs everything (exit 0, or 3 only for known container gaps)" {
  local rc started ended
  started="$(date +%s)"
  rc="$(easy_once "$BATS_FILE_TMPDIR/run1.out")"
  ended="$(date +%s)"
  echo "# first run: exit $rc after $((ended - started)) s" >&3
  case "$rc" in
    0) ;;
    3) [ -n "$(failed_ids)" ] || { echo "Exit 3 but no app is recorded as failed." >&2; return 1; }
       assert_failures_are_known_gaps ;;
    *) echo "Easy Install exited with $rc (expected 0 or 3). Last lines:" >&2; tail -n 40 "$BATS_FILE_TMPDIR/run1.out" >&2; return 1 ;;
  esac
  # A callsign and grid were saved from the environment.
  grep -q 'KD7ABC' "$HOME/.config/amrron/user.conf"
  [ -L "$HOME/.local/state/amrron/logs/latest.log" ]
}

@test "easy: a second identical run installs nothing new" {
  local rc
  rc="$(easy_once "$BATS_FILE_TMPDIR/run2.out")"
  case "$rc" in
    0) ;;
    3) assert_failures_are_known_gaps ;;
    *) echo "Second Easy Install exited with $rc. Last lines:" >&2; tail -n 40 "$BATS_FILE_TMPDIR/run2.out" >&2; return 1 ;;
  esac
  grep -qE '^0 installed' "$BATS_FILE_TMPDIR/run2.out" || {
    echo "The second run installed something (the summary line is not '0 installed'):" >&2
    grep -E ' installed · ' "$BATS_FILE_TMPDIR/run2.out" >&2
    return 1
  }
}

@test "easy: doctor passes with the hardware sections skipped" {
  local rc=0 out="$BATS_FILE_TMPDIR/doctor.out" bad
  XX_NO_HARDWARE=1 "$REPO_ROOT/bin/dispatch" doctor > "$out" 2>&1 || rc=$?
  cat "$out" >&3
  assert_failures_are_known_gaps
  if [ -z "$(failed_ids)" ]; then
    [ "$rc" -eq 0 ]
  else
    # Only known-gap apps may be flagged, and only as "did not install".
    local id name
    bad="$(grep '✗' "$out" | grep -v 'problem(s) found' || test $? -eq 1)"
    for id in $(failed_ids); do
      name="$(source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/catalog.sh"; cat_load "$REPO_ROOT/apps.sh"; cat_get "$id" name)"
      bad="$(printf '%s\n' "$bad" | grep -vF "$name did not install" || test $? -eq 1)"
    done
    [ -z "$bad" ] || { echo "doctor reported problems beyond the known gaps:" >&2; echo "$bad" >&2; return 1; }
  fi
}
