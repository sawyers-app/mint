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
  pipe_case awk-F-quoted "find . | awk -F'\\t' '\$1 == \"a\" { print; exit }'"
  pipe_case awk-F-space  "find . | awk -F '\\t' '\$1 == \"a\" { print; exit }'"
  pipe_case awk-v-quoted "find . | awk -v k='a' '\$1 == k { print; exit }'"
  pipe_case sed-re-q     "find . | sed '/re/q'"
  pipe_case sed-n-re-q   "find . | sed -n '/x/q'"
  pipe_case sed-s-then-q "find . | sed 's/a/b/;/x/q'"
  pipe_case sed-last-q   "find . | sed '\$q'"
  pipe_case sed-Q        'find . | sed 2Q'
  pipe_case sed-e-q      "find . | sed -e 's/a/b/' -e '3q'"
  local f
  for f in "$BATS_TEST_TMPDIR"/pipe/*.sh; do
    run "$REPO_ROOT/dev/lint" "$f"
    assert_failure
    assert_output --partial "allow-pipe"
    assert_output --partial "$f:"
  done
}

@test "lint: an awk program left open is reported, not swallowed, and stops at 50 lines" {
  local i body=()
  for i in $(seq 1 60); do body+=("  { n++ }"); done
  pipe_case open "find . | awk '" "${body[@]}"
  run "$REPO_ROOT/dev/lint" "$BATS_TEST_TMPDIR/pipe/open.sh"
  assert_failure
  assert_output --partial "open.sh:2:find . | awk '  (unterminated awk program"
}

@test "lint: a quote outside the awk program does not join lines, and a marker covers its own line only" {
  pipe_case apostrophe \
    'echo "it'"'"'s" | awk "{ print }"' \
    'find . | grep -q z  # allow-pipe: checked' \
    'find . | grep -q v'
  run "$REPO_ROOT/dev/lint" "$BATS_TEST_TMPDIR/pipe/apostrophe.sh"
  assert_failure
  assert_output --partial "apostrophe.sh:4:find . | grep -q v"
  refute_output --partial "apostrophe.sh:3:"
  pipe_case marker-other-line \
    'find . | grep -q a && \' \
    '  find . | grep -q b  # allow-pipe: checked'
  run "$REPO_ROOT/dev/lint" "$BATS_TEST_TMPDIR/pipe/marker-other-line.sh"
  assert_failure
  assert_output --partial "marker-other-line.sh:2:find . | grep -q a"
  refute_output --partial "marker-other-line.sh:3:"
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
    "find . | sed 's/ q/x/'" \
    "find . | sed -n '/q/p'" \
    "find . | awk -F'\\t' -v k='a' '\$1 == k && !f { print; f = 1 } END { exit !f }'" \
    'find . |' \
    '  grep -q x  # allow-pipe: the reader line is marked' \
    'find . | grep -q x  # allow-pipe: checked by hand' \
    'echo "$y"'
  run "$REPO_ROOT/dev/lint" "$BATS_TEST_TMPDIR/pipe/ok.sh"
  assert_success
}
