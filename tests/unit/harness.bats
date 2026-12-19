#!/usr/bin/env bats
load '../helpers'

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
