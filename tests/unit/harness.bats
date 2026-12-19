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

# pipe_case <name> <line...>: a two-line-or-more shell file under $BATS_TEST_TMPDIR/pipe/.
pipe_case() {
  local n="$1"; shift
  mkdir -p "$BATS_TEST_TMPDIR/pipe"
  { printf '#!/usr/bin/env bash\n'; printf '%s\n' "$@"; } > "$BATS_TEST_TMPDIR/pipe/$n.sh"
}

@test "lint: every kind of early-stopping pipe reader is flagged" {
  pipe_case opt-after-e  'find . | grep -e x -q'
  pipe_case opt-after-pat 'find . | grep x -q'
  pipe_case egrep        'find . | egrep -q x'
  pipe_case fgrep        'find . | fgrep -q x'
  pipe_case zgrep        'cat a.gz | zgrep -q x'
  pipe_case sudo-grep    'find . | sudo grep -q x'
  pipe_case command-grep 'find . | command grep -q x'
  pipe_case vars-grep    'find . | A=1 B=2 grep -q x'
  pipe_case grep-l       'find . | grep -l x'
  pipe_case grep-L       'find . | grep -L x'
  pipe_case grep-fwm     'find . | grep --files-with-matches x'
  pipe_case grep-m       'find . | grep -m1 x'
  pipe_case sed-1q       'find . | sed 1q'
  pipe_case sed-block-q  "find . | sed -n '/x/{p;q}'"
  pipe_case bar-amp      'find . |& grep -q x'
  pipe_case awk-f        'find . | awk -f prog.awk'
  pipe_case read         'find . | read -r y'
  pipe_case head-c       'find . | head -c 10'
  pipe_case next-line    'find . |' '  grep -q x'
  pipe_case backslash    'find . \' '  | grep -q x'
  pipe_case awk-multi    "find . | awk '" '  /x/ { print; exit }' "  END { print \"done\" }'"
  pipe_case awk-nested   "find . | awk '{ if (\$0 == \"x\") { exit } }'"
  local f
  for f in "$BATS_TEST_TMPDIR"/pipe/*.sh; do
    run "$REPO_ROOT/dev/lint" "$f"
    assert_failure
    assert_output --partial "allow-pipe"
    assert_output --partial "$f:2:"
  done
}

@test "lint: pipe readers that read everything are not flagged" {
  pipe_case ok \
    'x=1' \
    'has_line() { [[ $'"'"'\n'"'"'"$2"$'"'"'\n'"'"' == *$'"'"'\n'"'"'"$1"$'"'"'\n'"'"'* ]]; }' \
    'has_line 1 "$x"' \
    'find . | sed -n 1p' \
    'find . | head -n -1' \
    'find . | grep -c x' \
    "find . | awk '!f { f = 1 } END { if (!f) { g = 1 } exit !f }'" \
    "y=\"\$(find . | awk '{ print }')\" || exit 1" \
    "find . | awk '" '  { n++ }' '  END { if (n == 0) { exit 1 } }' "  '" \
    'find . | sed "s/a/b/"' \
    'find . | grep -q x  # allow-pipe: checked by hand' \
    'echo "$y"'
  run "$REPO_ROOT/dev/lint" "$BATS_TEST_TMPDIR/pipe/ok.sh"
  assert_success
}
