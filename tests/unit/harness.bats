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

@test "lint rejects pipes into readers that stop early, unless marked allow-pipe" {
  printf '#!/usr/bin/env bash\nx=1\nprintf "%%s\\n" "$x" | grep -q 1\n' > "$BATS_TEST_TMPDIR/q.sh"
  printf '#!/usr/bin/env bash\nfind . | head -n 1\n' > "$BATS_TEST_TMPDIR/h.sh"
  printf '#!/usr/bin/env bash\nfind . | awk %s\n' "'{ print; exit }'" > "$BATS_TEST_TMPDIR/a.sh"
  for f in q h a; do
    run "$REPO_ROOT/dev/lint" "$BATS_TEST_TMPDIR/$f.sh"
    assert_failure
    assert_output --partial "allow-pipe"
  done
  printf '#!/usr/bin/env bash\nx=1\ngrep -q 1 <<< "$x"\nfind . | sed -n 1p\nfind . | awk %s\nfind . | grep -c .\nfind . | grep -q . # allow-pipe: checked\n' \
    "'!f { print; f = 1 } END { exit !f }'" > "$BATS_TEST_TMPDIR/ok.sh"
  run "$REPO_ROOT/dev/lint" "$BATS_TEST_TMPDIR/ok.sh"
  assert_success
}
