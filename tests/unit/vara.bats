#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain
  source "$REPO_ROOT/lib/brand.sh"
  export XX_REPO_DIR="$REPO_ROOT"
  PREFIX_DIR="$XDG_DATA_HOME/amrron/wine/vara"
  STATE="$XDG_STATE_HOME/amrron/state.tsv"
  ZIP="$BATS_TEST_TMPDIR/VARA HF v4.9.3 setup.zip"
  cp "$REPO_ROOT/tests/fixtures/vara-fixture.zip" "$ZIP"
  FMZIP="$BATS_TEST_TMPDIR/VARA FM v4.4.3 setup.zip"
  cp "$REPO_ROOT/tests/fixtures/vara-fixture.zip" "$FMZIP"
}

vara() { "$REPO_ROOT/bin/dispatch" vara "$@"; }

# line number of the first stub-log line matching a fixed string (0 if none)
logline() { grep -nF -m1 -- "$1" "$STUB_LOG" | cut -d: -f1 || true; }

@test "empty zip path: user_skipped, exit 0" {
  run vara --hf --zip ''
  [ "$status" -eq 0 ]
  grep -qP '^vara-hf\t.*\tfailed:user_skipped\t' "$STATE"
  run -1 grep -q '^winetricks' "$STUB_LOG"
}

@test "no zip given and nothing typed: user_skipped, exit 0" {
  run vara --hf < /dev/null
  [ "$status" -eq 0 ]
  grep -qP '^vara-hf\t.*\tfailed:user_skipped\t' "$STATE"
}

@test "Esc at the HF/FM question skips cleanly and records both" {
  export XX_UI=gum GUM_STUB_ESC=1
  run vara
  [ "$status" -eq 0 ]
  grep -qP '^vara-hf\t.*\tfailed:user_skipped\t' "$STATE"
  grep -qP '^vara-fm\t.*\tfailed:user_skipped\t' "$STATE"
}

@test "Esc at the zip question skips cleanly" {
  export XX_UI=gum GUM_STUB_ESC=1
  run vara --fm
  [ "$status" -eq 0 ]
  grep -qP '^vara-fm\t.*\tfailed:user_skipped\t' "$STATE"
}

@test "fixture zip: winetricks vb6run sound=pulse, then silent setup, then COM port mapping" {
  run vara --hf --zip "$ZIP"
  [ "$status" -eq 0 ]
  a="$(logline 'winetricks -q vb6run sound=pulse')"
  b="$(logline '/VERYSILENT')"
  c="$(logline '/dev/radio-cat')"
  [ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ]
  w="$(logline 'winetricks -q win7')"
  [ -n "$w" ] && [ "$a" -lt "$w" ] && [ "$w" -lt "$b" ]
  [ "$a" -lt "$b" ]
  [ "$b" -lt "$c" ]
  grep -qF '/SUPPRESSMSGBOXES' "$STUB_LOG"
  grep -qF '/DIR=C:\VARA' "$STUB_LOG"
  grep -qF 'HKLM\Software\Wine\Ports' "$STUB_LOG"
  grep -qF 'UseTakeFocus' "$STUB_LOG"
  grep -q 'WINEDLLOVERRIDES=winemenubuilder.exe=d' "$STUB_LOG"
  grep -q "WINEPREFIX=$PREFIX_DIR WINEARCH=win32 WINEDEBUG=-all" "$STUB_LOG"
  grep -qP '^vara-hf\t.*\tok\t' "$STATE"
}

@test "success writes launcher script and desktop entry for the mode task" {
  run vara --hf --zip "$ZIP"
  [ "$status" -eq 0 ]
  l="$XDG_DATA_HOME/amrron/bin/${XX_PREFIX}-vara-hf"
  [ -x "$l" ]
  grep -q 'WINEARCH=win32' "$l"
  grep -q 'VARA.exe' "$l"
  d="$XDG_DATA_HOME/applications/${XX_PREFIX}-vara-hf.desktop"
  grep -q '^Exec=' "$d"
  grep -qF "$l" "$d"
  bash -n "$l"
}

@test "FM zip installs into C:\\VARA FM and records vara-fm" {
  run vara --fm --zip "$FMZIP"
  [ "$status" -eq 0 ]
  grep -qF '/DIR=C:\VARA FM' "$STUB_LOG"
  grep -qP '^vara-fm\t.*\tok\t' "$STATE"
  grep -q 'VARAFM.exe' "$XDG_DATA_HOME/amrron/bin/${XX_PREFIX}-vara-fm"
}

@test "flavor is guessed from the zip name when no flag is given" {
  run vara --zip "$FMZIP"
  [ "$status" -eq 0 ]
  grep -qP '^vara-fm\t.*\tok\t' "$STATE"
}

@test "silent install failure falls back to an interactive run" {
  export WINE_STUB_FAIL_SILENT=1
  run vara --hf --zip "$ZIP"
  [ "$status" -eq 0 ]
  grep -qP '^vara-hf\t.*\tok\t' "$STATE"
  # a second setup run happened without /VERYSILENT
  [ "$(grep -c '^wine .*setup.*\.exe' "$STUB_LOG")" -eq 2 ]
  # Wine is waited on after the silent run and before the interactive one
  first="$(grep -n -m1 '^wine .*VERYSILENT' "$STUB_LOG" | cut -d: -f1)"
  second="$(grep -n '^wine .*setup.*\.exe' "$STUB_LOG" | sed -n 2p | cut -d: -f1)"
  ws="$(grep -n -m1 '^wineserver -w' "$STUB_LOG" | cut -d: -f1)"
  [ "$first" -lt "$ws" ] && [ "$ws" -lt "$second" ]
}

@test "setup that installs nothing is reported as a failure with a fix" {
  export WINE_STUB_NO_INSTALL=1
  run vara --hf --zip "$ZIP"
  [ "$status" -ne 0 ]
  [[ "$output" == *"$XX_PREFIX vara"* ]]
  grep -qP '^vara-hf\t.*\tfailed:' "$STATE"
}

@test "a bad zip (saved web page) is refused with a pointer to the official page" {
  cp "$REPO_ROOT/tests/fixtures/vara-blocked.zip" "$BATS_TEST_TMPDIR/bad.zip"
  run vara --hf --zip "$BATS_TEST_TMPDIR/bad.zip"
  [ "$status" -ne 0 ]
  [[ "$output" == *"rosmodem.wordpress.com"* ]]
  run -1 grep -q '^winetricks' "$STUB_LOG"
}

@test "winetricks failure stops before installing VARA" {
  export WINETRICKS_STUB_RC=1
  run vara --hf --zip "$ZIP"
  [ "$status" -ne 0 ]
  run -1 grep -q '/VERYSILENT' "$STUB_LOG"
  grep -qP '^vara-hf\t.*\tfailed:' "$STATE"
}

@test "refuses to run as root" {
  export ID_STUB_UID=0
  run vara --hf --zip "$ZIP"
  [ "$status" -ne 0 ]
  [[ "$output" == *"normal user"* ]]
  run -1 grep -q '^winetricks' "$STUB_LOG"
}

@test "unknown option exits 2 with usage" {
  run vara --bogus
  [ "$status" -eq 2 ]
  [[ "$output" == *"Usage"* ]]
}

@test "explains registration and what a license key is" {
  run vara --hf --zip "$ZIP"
  [[ "$output" == *"license key"* ]]
  [[ "$output" == *"rosmodem.wordpress.com"* ]]
}

@test "finds a matching zip in ~/Downloads after a confirm" {
  mkdir -p "$HOME/Downloads"
  cp "$ZIP" "$HOME/Downloads/"
  run bash -c "echo 1 | '$REPO_ROOT/bin/dispatch' vara --hf"
  [ "$status" -eq 0 ]
  grep -qP '^vara-hf\t.*\tok\t' "$STATE"
}

@test "declining the ~/Downloads zip then typing nothing skips" {
  mkdir -p "$HOME/Downloads"
  cp "$ZIP" "$HOME/Downloads/"
  run bash -c "printf '2\n\n' | '$REPO_ROOT/bin/dispatch' vara --hf"
  [ "$status" -eq 0 ]
  grep -qP '^vara-hf\t.*\tfailed:user_skipped\t' "$STATE"
}

@test "--undo removes prefix, launchers and desktop entries after confirmation" {
  run vara --hf --zip "$ZIP"
  [ "$status" -eq 0 ]
  [ -d "$PREFIX_DIR" ]
  run bash -c "echo y | '$REPO_ROOT/bin/dispatch' vara --undo"
  [ "$status" -eq 0 ]
  [ ! -e "$PREFIX_DIR" ]
  [ ! -e "$XDG_DATA_HOME/amrron/bin/${XX_PREFIX}-vara-hf" ]
  [ ! -e "$XDG_DATA_HOME/applications/${XX_PREFIX}-vara-hf.desktop" ]
}

@test "--undo answered no leaves everything alone" {
  run vara --hf --zip "$ZIP"
  run bash -c "echo n | '$REPO_ROOT/bin/dispatch' vara --undo"
  [ "$status" -eq 0 ]
  [ -d "$PREFIX_DIR" ]
}

@test "cmd/vara.sh: attribution, summary line, and no VARA download URLs" {
  [ "$(sed -n 2p "$REPO_ROOT/cmd/vara.sh")" = "# summary: Guided VARA HF/FM setup under Wine from a zip you downloaded" ]
  grep -q 'AmRRON-Vara-setup.sh' "$REPO_ROOT/cmd/vara.sh"
  grep -q 'GPL-3.0' "$REPO_ROOT/cmd/vara.sh"
  grep -q 'gitlab.com/amrron/setup-scripts' "$REPO_ROOT/cmd/vara.sh"
  run grep -nE 'https?://[^ ]*VARA[^ ]*\.zip' "$REPO_ROOT/cmd/vara.sh"
  [ "$status" -eq 1 ]
  run grep -nE '(wget|curl|dl_fetch)' "$REPO_ROOT/cmd/vara.sh"
  [ "$status" -eq 1 ]
}

@test "a skip never overwrites an installed (ok) state" {
  run vara --hf --zip "$ZIP"
  [ "$status" -eq 0 ]
  run vara --hf --zip ''
  [ "$status" -eq 0 ]
  grep -qP '^vara-hf\t.*\tok\t' "$STATE"
  export XX_UI=gum GUM_STUB_ESC=1
  run vara
  [ "$status" -eq 0 ]
  grep -qP '^vara-hf\t.*\tok\t' "$STATE"
  grep -qP '^vara-fm\t.*\tfailed:user_skipped\t' "$STATE"
}

@test "zip with a symlink entry is refused before anything runs" {
  cp "$REPO_ROOT/tests/fixtures/vara-symlink.zip" "$BATS_TEST_TMPDIR/VARA HF link.zip"
  run vara --hf --zip "$BATS_TEST_TMPDIR/VARA HF link.zip"
  [ "$status" -ne 0 ]
  [[ "$output" == *"rosmodem.wordpress.com"* ]]
  run -1 grep -q '^winetricks' "$STUB_LOG"
}

@test "zip with a .. path entry is refused before anything runs" {
  cp "$REPO_ROOT/tests/fixtures/vara-dotdot.zip" "$BATS_TEST_TMPDIR/VARA HF dots.zip"
  run vara --hf --zip "$BATS_TEST_TMPDIR/VARA HF dots.zip"
  [ "$status" -ne 0 ]
  run -1 grep -q '^winetricks' "$STUB_LOG"
  [ ! -e "$BATS_TEST_TMPDIR/evil.exe" ]
}

@test "a zip whose name starts with a dash is handled (path made absolute)" {
  cd "$BATS_TEST_TMPDIR"
  cp "$ZIP" ./-VARA-HF-v4.9.3.zip
  run vara --hf --zip ./-VARA-HF-v4.9.3.zip
  [ "$status" -eq 0 ]
  run vara --hf --zip -VARA-HF-v4.9.3.zip
  [ "$status" -eq 0 ]
}

@test "missing unzip records failed:dependency" {
  export XX_UNZIP=/nonexistent/unzip
  run vara --hf --zip "$ZIP"
  [ "$status" -ne 0 ]
  [[ "$output" == *"apt install unzip"* ]]
  grep -qP '^vara-hf\t.*\tfailed:dependency\t' "$STATE"
}

@test "Esc at the Downloads-zip question cancels with one Esc" {
  mkdir -p "$HOME/Downloads"
  cp "$ZIP" "$HOME/Downloads/"
  export XX_UI=gum GUM_STUB_ESC=1
  run vara --hf
  [ "$status" -eq 0 ]
  grep -qP '^vara-hf\t.*\tfailed:user_skipped\t' "$STATE"
  run -1 grep -q '^gum input' "$STUB_LOG"
}

@test "tells the user to use only the official page zip" {
  run vara --hf --zip ''
  [[ "$output" == *"Only use a zip from that official page"* ]]
}

@test "vara: a run that changes things points latest.log at its log" {
  local latest="$XDG_STATE_HOME/amrron/logs/latest.log"
  [ ! -e "$latest" ]
  run bash -c "echo n | '$REPO_ROOT/bin/dispatch' vara --undo"
  [ "$status" -eq 0 ]
  [ -L "$latest" ]
  [ -f "$(readlink "$latest")" ]
}
