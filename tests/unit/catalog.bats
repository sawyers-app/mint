#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  load_libs
  MINI="$REPO_ROOT/tests/fixtures/apps-mini.sh"
  export XX_LINT_PARTIAL=yes
}

@test "cat_ids lists ids in file order" {
  cat_load "$MINI"
  run cat_ids
  assert_success
  assert_output "$(printf 'wsjtx\njs8call\ngridtracker\nvara\nhamclock')"
}

@test "cat_get returns the substituted URL" {
  cat_load "$MINI"
  run cat_get js8call url
  assert_output "https://example.org/js8call/v2.3.1/js8call_2.3.1_amd64.deb"
}

@test "cat_get substitutes {ver} in any field" {
  cat_load "$MINI"
  app zed name=Z cat=digital platform=none easy=no method=source ver=9.1 \
    url=u build="make PREFIX=/opt/zed-{ver}" sha256=float desc=d
  run cat_get zed build
  assert_output "make PREFIX=/opt/zed-9.1"
}

@test "cat_name: the display name, else the id (also for an id not in the catalog)" {
  cat_load "$MINI"
  run -0 cat_name wsjtx
  assert_output "WSJT-X"
  app noname cat=digital platform=none easy=no method=apt pkg=x desc=d
  run -0 cat_name noname
  assert_output "noname"
  run -0 --separate-stderr cat_name nope
  assert_output "nope"
}

@test "cat_get on unknown id fails naming the id; unset field is empty" {
  cat_load "$MINI"
  run cat_get nope name
  assert_failure
  assert_output --partial "nope"
  run cat_get wsjtx note
  assert_success
  assert_output ""
}

@test "cat_ids_where filters by field" {
  cat_load "$MINI"
  run cat_ids_where method apt
  assert_output "$(printf 'wsjtx\nhamclock')"
}

@test "cat_has_fn detects hooks" {
  cat_load "$MINI"
  wsjtx::check() { :; }
  run cat_has_fn wsjtx check
  assert_success
  run cat_has_fn wsjtx install
  assert_failure
}

@test "cat_resolve orders deps first" {
  cat_load "$MINI"
  run cat_resolve hamclock
  assert_success
  assert_output "$(printf 'wsjtx\njs8call\nhamclock')"
}

@test "cat_resolve dedupes across several ids" {
  cat_load "$MINI"
  run cat_resolve js8call hamclock wsjtx
  assert_output "$(printf 'wsjtx\njs8call\nhamclock')"
}

@test "cat_resolve fails on unknown id" {
  cat_load "$MINI"
  run cat_resolve ghost
  assert_failure
  assert_output --partial "ghost"
}

@test "cat_resolve fails on a cycle naming both ids" {
  cat_load "$MINI"
  app aa name=A cat=digital platform=none easy=no method=apt pkg=a deps=bb desc=d
  app bb name=B cat=digital platform=none easy=no method=apt pkg=b deps=aa desc=d
  run cat_resolve aa
  assert_failure
  assert_output --partial "aa"
  assert_output --partial "bb"
}

@test "app rejects unknown field names" {
  cat_load "$MINI"
  run app zed nmae=Typo
  assert_failure
  assert_output --partial "zed"
  assert_output --partial "nmae"
}

@test "app rejects a duplicate id" {
  cat_load "$MINI"
  run app wsjtx name=Again
  assert_failure
  assert_output --partial "wsjtx"
  assert_output --partial "twice"
}

@test "cat_load fails clearly when the file is missing" {
  run cat_load "$BATS_TEST_TMPDIR/none.sh"
  assert_failure
  assert_output --partial "none.sh"
}

@test "cat_load defaults to XX_CATALOG, then XX_REPO_DIR/apps.sh" {
  XX_CATALOG="$MINI" cat_load
  run cat_ids
  assert_line wsjtx
  mkdir -p "$BATS_TEST_TMPDIR/repo"
  printf 'catdesc x "y"\n' > "$BATS_TEST_TMPDIR/repo/apps.sh"
  unset XX_CATALOG
  XX_REPO_DIR="$BATS_TEST_TMPDIR/repo" cat_load
  [ "$(cat_desc x)" = y ]
  run cat_ids
  assert_output ""
}

@test "cat_load resets previous contents" {
  cat_load "$MINI"
  cat_load "$MINI"
  run cat_ids
  [ "${#lines[@]}" -eq 5 ]
}

@test "cat_desc returns category description" {
  cat_load "$MINI"
  run cat_desc digital
  assert_output "Keyboard-to-keyboard modes"
  run cat_desc sdr
  assert_failure
}

@test "lint passes on the clean fixture" {
  cat_load "$MINI"
  run cat_lint
  assert_success
  assert_output ""
}

@test "lint is strict by default: unused platforms need an easy app" {
  cat_load "$MINI"
  unset XX_LINT_PARTIAL
  run cat_lint
  assert_failure
  assert_output --partial "platform 'mesh' has no easy=yes app"
  assert_output --partial "platform 'sdr' has no easy=yes app"
  refute_output --partial "platform 'hf-digital'"
}

@test "cat_load with no path, XX_CATALOG or XX_REPO_DIR says so" {
  unset XX_CATALOG XX_REPO_DIR
  run cat_load
  assert_failure
  assert_output --partial "XX_CATALOG"
  refute_output --partial "/apps.sh"
}

@test "lint flags catdesc for an invalid category, no description error for it" {
  cat_load "$MINI"
  catdesc bogus "x"
  app q name=Q cat=bogus platform=none easy=no method=apt pkg=q desc=d
  run cat_lint
  assert_failure
  assert_output --partial "catdesc 'bogus' is not a valid category"
  refute_output --partial "category 'bogus' is used"
}

@test "lint reports a dep loop with the real cause, once per unknown dep" {
  cat_load "$MINI"
  app aa name=A cat=digital platform=none easy=no method=apt pkg=a deps=bb desc=d
  app bb name=B cat=digital platform=none easy=no method=apt pkg=b deps=aa desc=d
  app cc name=C cat=digital platform=none easy=no method=apt pkg=c deps=nothere desc=d
  run cat_lint
  assert_failure
  assert_output --partial "aa: dependency loop: aa -> bb -> aa"
  [ "$(grep -c "^cc:" <<<"$output")" -eq 1 ]
}

@test "lint validates yes/no fields" {
  cat_load "$MINI"
  app y1 name=Y cat=digital platform=none easy=no core=no i386=1 allow_float=maybe method=apt pkg=y desc=d
  run cat_lint
  assert_failure
  assert_output --partial "y1: core 'no' is not valid"
  assert_output --partial "y1: i386 '1' is not valid"
  assert_output --partial "y1: allow_float 'maybe' is not valid"
}

@test "lint flags a deb missing sha256" {
  cat_load "$MINI"
  app bad name=Bad cat=digital platform=none easy=no method=deb ver=1 url=u desc=d
  run cat_lint
  assert_failure
  assert_output --partial "bad"
  assert_output --partial "sha256"
}

@test "lint flags a bad sha256 and float without allow_float" {
  cat_load "$MINI"
  app b1 name=B cat=digital platform=none easy=no method=deb ver=1 url=u sha256=xyz desc=d
  app b2 name=B cat=digital platform=none easy=no method=deb ver=1 url=u sha256=float desc=d
  run cat_lint
  assert_failure
  assert_output --partial "b1: sha256 'xyz' must be 64 hex"
  assert_output --partial "b2: sha256=float is only allowed with allow_float=yes"
}

@test "lint accepts float with allow_float=yes" {
  cat_load "$MINI"
  app nightly name=N cat=digital platform=none easy=no method=appimage ver=n url=u sha256=float allow_float=yes desc=d
  run cat_lint
  assert_success
}

@test "lint flags platform=mesh with no easy app" {
  cat_load "$MINI"
  app mm name=M cat=digital platform=mesh easy=no method=apt pkg=m desc=d
  run cat_lint
  assert_failure
  assert_output --partial "platform 'mesh' has no easy=yes app"
}

@test "lint flags an orphan ghost::install function" {
  cat_load "$MINI"
  ghost::install() { :; }
  run cat_lint
  assert_failure
  assert_output --partial "ghost::install"
}

@test "lint flags missing required field, bad enums, unknown dep, missing description" {
  cat_load "$MINI"
  app e1 name=E cat=bogus platform=weird easy=maybe method=apt pkg=e desc=d
  app e2 name=E cat=sdr platform=none easy=no method=apt pkg=e deps=nothere
  run cat_lint
  assert_failure
  assert_output --partial "e1: cat"
  assert_output --partial "e1: platform"
  assert_output --partial "e1: easy"
  assert_output --partial "e2: desc"
  assert_output --partial "e2: deps"
  assert_output --partial "category 'sdr'"
}

@test "lint flags missing per-method fields" {
  cat_load "$MINI"
  app m1 name=M cat=digital platform=none easy=no method=apt desc=d
  app m2 name=M cat=digital platform=none easy=no method=apt-repo pkg=p desc=d
  run cat_lint
  assert_failure
  assert_output --partial "m1: pkg"
  assert_output --partial "m2: key_url"
  assert_output --partial "m2: key_fpr"
  assert_output --partial "m2: sources"
}

@test "lint flags unsafe ver, pkg and build_deps values" {
  cat_load "$MINI"
  app v1 name=V cat=digital platform=none easy=no method=pipx pkg=ok ver=1/../2 desc=d
  app v2 name=V cat=digital platform=none easy=no method=apt pkg="good --reinstall" desc=d
  app v3 name=V cat=digital platform=none easy=no method=source ver=1.0 url=u sha256=float allow_float=yes build=b build_deps="gcc -oFoo" desc=d
  app v4 name=V cat=digital platform=none easy=no method=flatpak pkg="-bad" desc=d
  run cat_lint
  assert_failure
  assert_output --partial "v1: ver '1/../2' is not valid"
  assert_output --partial "v2: pkg 'good --reinstall'"
  assert_output --partial "v3: build_deps 'gcc -oFoo'"
  assert_output --partial "v4: pkg '-bad'"
}

# --- Phase 1.2 L1: menu field (the app's section in the Ranger app-menu folder) ------

@test "menu: an app may name its Ranger menu section; lint accepts the known sections" {
  cat_load "$MINI"
  app rigctl-gui name=R cat=digital platform=none easy=no method=apt pkg=x desc=d menu=rig
  app mapper name=M cat=utilities platform=none easy=no method=apt pkg=y desc=d menu=maps
  run cat_lint
  assert_success
  [ "$(cat_get rigctl-gui menu)" = rig ]
}

@test "menu: an unknown section is a lint problem that lists the valid ones" {
  cat_load "$MINI"
  app odd name=O cat=digital platform=none easy=no method=apt pkg=x desc=d menu=games
  run cat_lint
  assert_failure
  assert_output --partial "odd: menu 'games' is not valid. Use one of: $CAT_VALID_MENUS."
}
