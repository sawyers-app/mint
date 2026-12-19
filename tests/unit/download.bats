#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  load_libs
  xx_paths_init
  log_init
  GOOD_SHA="$(sha256sum "$REPO_ROOT/tests/fixtures/good.deb" | cut -d' ' -f1)"
  DL="$XX_CACHE_DIR/downloads"
}

@test "correct hash returns 0 and prints the cached path" {
  run --separate-stderr dl_fetch https://example.test/x/good.deb "$GOOD_SHA"
  assert_success
  [ "$output" = "$DL/good.deb" ]
  [ -f "$DL/good.deb" ]
  [ ! -e "$DL/good.deb.part" ]
}

@test "hash is accepted in upper case" {
  run --separate-stderr dl_fetch https://example.test/good.deb "$(printf %s "$GOOD_SHA" | tr a-f A-F)"
  assert_success
}

@test "curl is called with the retry and timeout flags" {
  run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA"
  assert_success
  run grep -F -e '--fail --location --retry 3 --retry-delay 2 --connect-timeout 15' "$STUB_LOG"
  assert_success
}

@test "wrong hash returns 12 and leaves neither file nor .part" {
  run --separate-stderr dl_fetch https://example.test/good.deb "$(printf '0%.0s' $(seq 64))"
  [ "$status" -eq 12 ]
  [ ! -e "$DL/good.deb" ]
  [ ! -e "$DL/good.deb.part" ]
  [[ "$stderr" == *"checksum"* ]]
}

@test "HTTP error (curl 22) returns 11 and leaves no .part" {
  CURL_STUB_RC=22 run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA"
  [ "$status" -eq 11 ]
  [ ! -e "$DL/good.deb.part" ]
}

@test "network failure (curl 6 and 7) returns 10" {
  CURL_STUB_RC=6 run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA"
  [ "$status" -eq 10 ]
  CURL_STUB_RC=7 run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA"
  [ "$status" -eq 10 ]
  [ ! -e "$DL/good.deb.part" ]
}

@test "HTML body for a .deb URL returns 11 and leaves no files" {
  run --separate-stderr dl_fetch https://example.test/htmlpage.deb "$GOOD_SHA"
  [ "$status" -eq 11 ]
  [ ! -e "$DL/htmlpage.deb" ]
  [ ! -e "$DL/htmlpage.deb.part" ]
}

@test "HTML body is fine when the file is .html" {
  sum="$(sha256sum "$REPO_ROOT/tests/fixtures/page.html" | cut -d' ' -f1)"
  run --separate-stderr dl_fetch https://example.test/page.html "$sum"
  assert_success
}

@test "second call with a matching cache makes no curl call" {
  dl_fetch https://example.test/good.deb "$GOOD_SHA" >/dev/null
  : > "$STUB_LOG"
  run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA"
  assert_success
  [ "$output" = "$DL/good.deb" ]
  [ ! -s "$STUB_LOG" ]
}

@test "cached file with the wrong content is re-downloaded" {
  mkdir -p "$DL"
  echo corrupt > "$DL/good.deb"
  run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA"
  assert_success
  [ "$(sha256sum "$DL/good.deb" | cut -d' ' -f1)" = "$GOOD_SHA" ]
  [ -s "$STUB_LOG" ]
}

@test "name defaults to the URL basename without the query string" {
  run --separate-stderr dl_fetch "https://example.test/good.deb?token=abc" "$GOOD_SHA"
  assert_success
  [ "$output" = "$DL/good.deb" ]
}

@test "explicit name is used; slash or empty name is rejected" {
  run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA" renamed.deb
  assert_success
  [ -f "$DL/renamed.deb" ]
  run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA" ../evil.deb
  [ "$status" -ne 0 ]
  run --separate-stderr dl_fetch https://example.test/ "$GOOD_SHA"
  [ "$status" -ne 0 ]
}

@test "float records the hash in a .sha256 sidecar and prints it on fd 3" {
  run --separate-stderr dl_fetch https://example.test/good.deb float 3>"$BATS_TEST_TMPDIR/fd3"
  assert_success
  [ "$(cat "$DL/good.deb.sha256")" = "$GOOD_SHA" ]
  [ "$(cat "$BATS_TEST_TMPDIR/fd3")" = "$GOOD_SHA" ]
}

@test "float works with fd 3 closed" {
  run --separate-stderr dl_fetch https://example.test/good.deb float 3>&-
  assert_success
  [ "$(cat "$DL/good.deb.sha256")" = "$GOOD_SHA" ]
}

@test "float reuses a cached file whose sidecar still matches" {
  dl_fetch https://example.test/good.deb float >/dev/null 3>&-
  : > "$STUB_LOG"
  run --separate-stderr dl_fetch https://example.test/good.deb float 3>&-
  assert_success
  [ ! -s "$STUB_LOG" ]
}

@test "float re-downloads when the cached file no longer matches its sidecar" {
  dl_fetch https://example.test/good.deb float >/dev/null 3>&-
  echo tampered > "$DL/good.deb"
  : > "$STUB_LOG"
  run --separate-stderr dl_fetch https://example.test/good.deb float 3>&-
  assert_success
  [ -s "$STUB_LOG" ]
  [ "$(cat "$DL/good.deb.sha256")" = "$GOOD_SHA" ]
}

@test "float cache hit re-emits the hash on an open fd 3" {
  dl_fetch https://example.test/good.deb float >/dev/null 3>&-
  : > "$STUB_LOG"
  run --separate-stderr dl_fetch https://example.test/good.deb float 3>"$BATS_TEST_TMPDIR/fd3"
  assert_success
  [ ! -s "$STUB_LOG" ]
  [ "$(cat "$BATS_TEST_TMPDIR/fd3")" = "$GOOD_SHA" ]
}

@test "a broken fd 3 does not abort a float fetch" {
  run --separate-stderr dl_fetch https://example.test/good.deb float 3</dev/null
  assert_success
  [ -f "$DL/good.deb" ]
}

@test "names made only of dots are rejected" {
  run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA" ..
  [ "$status" -ne 0 ]
  run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA" .
  [ "$status" -ne 0 ]
}

@test "other connectivity codes (18 28 35 52 56) return 10 and clean .part" {
  for c in 18 28 35 52 56; do
    CURL_STUB_RC=$c run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA"
    [ "$status" -eq 10 ]
    [ ! -e "$DL/good.deb.part" ]
  done
}

@test "write error (curl 23) returns 13 and maps to disk_full" {
  CURL_STUB_RC=23 run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA"
  [ "$status" -eq 13 ]
  [ ! -e "$DL/good.deb.part" ]
  [ "$(dl_class_for_rc 13)" = disk_full ]
}

@test "unknown curl code returns 11 and names the code" {
  CURL_STUB_RC=99 run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA"
  [ "$status" -eq 11 ]
  [[ "$stderr" == *"99"* ]]
  [[ "$stderr" != *"server answered"* ]]
  [ ! -e "$DL/good.deb.part" ]
}

@test "curl gets the stall flags" {
  run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA"
  run grep -F -e '--speed-limit 1024 --speed-time 60' "$STUB_LOG"
  assert_success
}

@test "dl_class_for_rc maps 10/11/12" {
  [ "$(dl_class_for_rc 10)" = network ]
  [ "$(dl_class_for_rc 11)" = download ]
  [ "$(dl_class_for_rc 12)" = checksum ]
  run dl_class_for_rc 99
  [ "$status" -ne 0 ]
}

@test "plain http URLs are refused and curl is never called" {
  run --separate-stderr dl_fetch http://example.test/good.deb "$GOOD_SHA"
  [ "$status" -ne 0 ]
  [[ "$stderr" == *https* ]]
  run grep -c '^curl' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "curl itself is limited to https, including redirects" {
  run --separate-stderr dl_fetch https://example.test/good.deb "$GOOD_SHA"
  assert_success
  grep -q -- '--proto =https' "$STUB_LOG"
  grep -q -- '--proto-redir =https' "$STUB_LOG"
}

@test "a binary download containing NUL bytes is accepted without any shell warning" {
  local sha
  sha="$(sha256sum "$REPO_ROOT/tests/fixtures/nulls.bin" | cut -d' ' -f1)"
  run --separate-stderr dl_fetch https://example.test/nulls.bin "$sha"
  [ "$status" -eq 0 ]
  # Only the live line's title (no terminal: printed once, lib/ui.sh ui_progress).
  [ "$stderr" = "… Downloading nulls.bin" ]
}
