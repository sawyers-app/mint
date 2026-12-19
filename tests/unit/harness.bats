#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
}

@test "brand defines name and prefix" {
  source "$REPO_ROOT/lib/brand.sh"
  [ "$XX_PREFIX" = "amrron" ]
  [ "$XX_NAME" = "amrron" ]
}

@test "sandbox isolates HOME" {
  [[ "$HOME" == "$BATS_TEST_TMPDIR"* ]]
  [ -d "$HOME" ]
}

@test "lint rejects swallowed errors" {
  printf '#!/usr/bin/env bash\nfoo || true\n' > "$BATS_TEST_TMPDIR/bad.sh"
  run "$REPO_ROOT/dev/lint" "$BATS_TEST_TMPDIR/bad.sh"
  assert_failure
  assert_output --partial "allow-fail"
}

@test "simple stubs log their name and argv, and honour <NAME>_STUB_OUT and <NAME>_STUB_RC" {
  FAIL2BAN_CLIENT_STUB_OUT=hi FAIL2BAN_CLIENT_STUB_RC=3 run fail2ban-client status sshd
  [ "$status" -eq 3 ]
  [ "$output" = hi ]
  grep -qx 'fail2ban-client status sshd' "$STUB_LOG"
  run conky -d
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "load_libs reads a one-line list too, and fails (loading nothing) on a name that is not a lib" {
  local fake="$BATS_TEST_TMPDIR/repo"
  mkdir -p "$fake/bin"
  ln -s "$REPO_ROOT/lib" "$fake/lib"
  printf '%s\n' 'for _lib in brand core; do source x; done' 'for f in a b; do' '  echo "$f"' 'done' > "$fake/bin/dispatch"
  REPO_ROOT="$fake" load_libs
  declare -F xx_paths_init
  run -1 declare -F cat_load
  printf '%s\n' 'for _lib in brand nosuch \' '            core; do' 'done' > "$fake/bin/dispatch"
  REPO_ROOT="$fake" run load_libs
  assert_failure
  assert_output "load_libs: 'nosuch' in bin/dispatch's library list is not a file lib/nosuch.sh"
}
