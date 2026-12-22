#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain
  source "$REPO_ROOT/lib/brand.sh"
  export XX_REPO_DIR="$REPO_ROOT"
  PREFIX_DIR="$XDG_DATA_HOME/rngr/wine/vara"
  STATE="$XDG_STATE_HOME/rngr/state.tsv"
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
  [ -n "$a" ]
  [ -n "$b" ]
  [ -n "$c" ]
  w="$(logline 'winetricks -q win7')"
  [ -n "$w" ]
  [ "$a" -lt "$w" ]
  [ "$w" -lt "$b" ]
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
  l="$XDG_DATA_HOME/rngr/bin/${XX_PREFIX}-vara-hf"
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
  grep -q 'VARAFM.exe' "$XDG_DATA_HOME/rngr/bin/${XX_PREFIX}-vara-fm"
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
  [ ! -e "$XDG_DATA_HOME/rngr/bin/${XX_PREFIX}-vara-hf" ]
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
  local latest="$XDG_STATE_HOME/rngr/logs/latest.log"
  [ ! -e "$latest" ]
  run bash -c "echo n | '$REPO_ROOT/bin/dispatch' vara --undo"
  [ "$status" -eq 0 ]
  [ -L "$latest" ]
  [ -f "$(readlink "$latest")" ]
}

# --- support DLLs, VarAC + Winlink Express, kept versions

@test "support DLLs come from winetricks verbs (pdh_nt4 comctl32ocx), after win7 and before the install" {
  run vara --hf --zip "$ZIP"
  [ "$status" -eq 0 ]
  w="$(logline 'winetricks -q win7')"
  d="$(logline 'winetricks -q pdh_nt4 comctl32ocx')"
  b="$(logline '/VERYSILENT')"
  [ -n "$d" ]
  [ "$w" -lt "$d" ]
  [ "$d" -lt "$b" ]
  run -1 grep -qi 'regsvr32' "$STUB_LOG"
}

@test "support DLL failure stops before installing VARA and records a failure" {
  printf '#!/bin/bash\nprintf "winetricks %%s\\n" "$*" >> "$STUB_LOG"\ncase "$*" in *pdh_nt4*) exit 1 ;; esac\nexit 0\n' > "$BATS_TEST_TMPDIR/winetricks"
  chmod +x "$BATS_TEST_TMPDIR/winetricks"
  PATH="$BATS_TEST_TMPDIR:$PATH" run vara --hf --zip "$ZIP"
  [ "$status" -ne 0 ]
  run -1 grep -q '/VERYSILENT' "$STUB_LOG"
  grep -qP '^vara-hf\t.*\tfailed:' "$STATE"
}

@test "cmd/vara.sh never copies DLL or OCX files and has no VarAC/Winlink download URLs" {
  run grep -nEi '(cp|install|mv) [^#]*\.(dll|ocx)' "$REPO_ROOT/cmd/vara.sh"
  [ "$status" -eq 1 ]
  run grep -nEi 'regsvr32|k6eta' "$REPO_ROOT/cmd/vara.sh"
  [ "$status" -eq 1 ]
  run grep -nEi 'https?://[^ ]*\.(exe|zip)' "$REPO_ROOT/cmd/vara.sh"
  [ "$status" -eq 1 ]
}

@test "usage lists --varac, --winlink-express and --keep-version" {
  run vara --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"--varac"* ]]
  [[ "$output" == *"--winlink-express"* ]]
  [[ "$output" == *"--keep-version"* ]]
}

@test "VarAC from the installer exe: dotnet48 first, quiet /S install in the VARA prefix, launcher, Linux Compatible Mode note" {
  printf 'MZ varac\n' > "$BATS_TEST_TMPDIR/VarAC_Installer_v12.0.0.exe"
  run vara --varac "$BATS_TEST_TMPDIR/VarAC_Installer_v12.0.0.exe"
  [ "$status" -eq 0 ]
  n="$(logline 'winetricks -q dotnet48')"
  s="$(logline 'VarAC_Installer_v12.0.0.exe /S')"
  [ -n "$n" ] && [ -n "$s" ] && [ "$n" -lt "$s" ]
  grep -q "WINEPREFIX=$PREFIX_DIR WINEARCH=win32" "$STUB_LOG"
  grep -q 'WINEDLLOVERRIDES=.*winebrowser.exe=d' "$STUB_LOG"
  l="$XDG_DATA_HOME/rngr/bin/rngr-varac"
  [ -x "$l" ]
  bash -n "$l"
  grep -q 'VarAC.exe' "$l"
  grep -qF "$PREFIX_DIR" "$l"
  grep -qF "$l" "$XDG_DATA_HOME/applications/rngr-varac.desktop"
  [[ "$output" == *"Linux Compatible Mode"* ]]
  # VarAC is not a VARA flavour: the VARA state rows are untouched
  [ ! -f "$STATE" ] || run -1 grep -qP '^vara-hf\t' "$STATE"
}

# system.reg with .NET 4.x "Release" <hex dword> under NDP\v4\Full, as Wine writes it.
ndp_reg() {
  mkdir -p "$PREFIX_DIR/drive_c"
  printf 'WINE REGISTRY Version 2\n\n[Software\\\\Microsoft\\\\NET Framework Setup\\\\NDP\\\\v4\\\\Full] 1700000000\n#time=1\n"Install"=dword:00000001\n"Release"=dword:%s\n"Version"="4.8.03761"\n\n[Software\\\\Other] 1700000000\n"Release"=dword:00000001\n' "$1" > "$PREFIX_DIR/system.reg"
}

@test "VarAC: dotnet48 is skipped when .NET 4.8 (Release >= 528040) is already in the prefix" {
  ndp_reg 00080ff8
  printf 'MZ varac\n' > "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  run vara --varac "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  [ "$status" -eq 0 ]
  run -1 grep -q 'dotnet48' "$STUB_LOG"
}

@test "VarAC: an older .NET 4 (4.5, Release 378389) still gets dotnet48, even with mscorlib.dll present" {
  ndp_reg 0005c615
  mkdir -p "$PREFIX_DIR/drive_c/windows/Microsoft.NET/Framework/v4.0.30319"
  : > "$PREFIX_DIR/drive_c/windows/Microsoft.NET/Framework/v4.0.30319/mscorlib.dll"
  printf 'MZ varac\n' > "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  run vara --varac "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  [ "$status" -eq 0 ]
  grep -q 'winetricks -q dotnet48' "$STUB_LOG"
}

@test "VarAC re-run: an old VarAC.exe does not count as a successful install" {
  mkdir -p "$PREFIX_DIR/drive_c/VarAC"
  : > "$PREFIX_DIR/drive_c/VarAC/VarAC.exe"
  : > "$PREFIX_DIR/system.reg"
  export WINE_STUB_NO_INSTALL=1
  printf 'MZ varac\n' > "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  run vara --varac "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  [ "$status" -ne 0 ]
  [[ "$output" == *"rngr vara --varac"* ]]
  [ ! -e "$XDG_DATA_HOME/rngr/bin/rngr-varac" ]
}

@test "VarAC re-run over an old install succeeds when the installer writes VarAC.exe again" {
  mkdir -p "$PREFIX_DIR/drive_c/VarAC"
  : > "$PREFIX_DIR/drive_c/VarAC/VarAC.exe"
  : > "$PREFIX_DIR/system.reg"
  printf 'MZ varac\n' > "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  run vara --varac "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^wine .*VarAC_Installer.exe' "$STUB_LOG")" -eq 1 ]
}

@test "--varac=~/file and --winlink-express=~/file expand ~ to the home folder" {
  printf 'MZ varac\n' > "$HOME/VarAC_Installer.exe"
  run vara '--varac=~/VarAC_Installer.exe'
  [ "$status" -eq 0 ]
  [ -x "$XDG_DATA_HOME/rngr/bin/rngr-varac" ]
  cp "$REPO_ROOT/tests/fixtures/vara-winlink.zip" "$HOME/Winlink_Express_install.zip"
  run vara '--winlink-express=~/Winlink_Express_install.zip'
  [ "$status" -eq 0 ]
  [ -x "$XDG_DATA_HOME/rngr/bin/rngr-winlink-express" ]
}

@test "a bad zip with --keep-version shows the full retry command" {
  cp "$REPO_ROOT/tests/fixtures/vara-blocked.zip" "$BATS_TEST_TMPDIR/VARA HF v4.9.0.zip"
  run vara --hf --keep-version --zip "$BATS_TEST_TMPDIR/VARA HF v4.9.0.zip"
  [ "$status" -ne 0 ]
  [[ "$output" == *"rngr vara --hf --keep-version --zip"* ]]
}

@test "VarAC: dotnet48 failure stops before the installer, with a fix" {
  printf '#!/bin/bash\nprintf "winetricks %%s\\n" "$*" >> "$STUB_LOG"\ncase "$*" in *dotnet48*) exit 1 ;; esac\nexit 0\n' > "$BATS_TEST_TMPDIR/winetricks"
  chmod +x "$BATS_TEST_TMPDIR/winetricks"
  printf 'MZ varac\n' > "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  PATH="$BATS_TEST_TMPDIR:$PATH" run vara --varac "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  [ "$status" -ne 0 ]
  [[ "$output" == *"rngr vara --varac"* ]]
  run -1 grep -q 'VarAC_Installer.exe /S' "$STUB_LOG"
}

@test "VarAC from a zip works too (zip safety checks apply)" {
  cp "$REPO_ROOT/tests/fixtures/vara-varac.zip" "$BATS_TEST_TMPDIR/VarAC.zip"
  run vara --varac "$BATS_TEST_TMPDIR/VarAC.zip"
  [ "$status" -eq 0 ]
  grep -q 'VarAC_Installer_v12.0.0.exe /S' "$STUB_LOG"
  [ -x "$XDG_DATA_HOME/rngr/bin/rngr-varac" ]
}

@test "VarAC: a saved web page instead of the installer is refused before anything runs" {
  printf '<html>blocked</html>\n' > "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  run vara --varac "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  [ "$status" -ne 0 ]
  [[ "$output" == *"varac-hamradio.com"* ]]
  run -1 grep -q '^winetricks' "$STUB_LOG"
}

@test "VarAC: a zip with a symlink entry is refused before anything runs" {
  cp "$REPO_ROOT/tests/fixtures/vara-symlink.zip" "$BATS_TEST_TMPDIR/VarAC.zip"
  run vara --varac "$BATS_TEST_TMPDIR/VarAC.zip"
  [ "$status" -ne 0 ]
  run -1 grep -q '^winetricks' "$STUB_LOG"
}

@test "VarAC: no file given skips cleanly, exit 0" {
  run vara --varac < /dev/null
  [ "$status" -eq 0 ]
  run -1 grep -q '^winetricks' "$STUB_LOG"
}

@test "VarAC: found in ~/Downloads after a confirm" {
  mkdir -p "$HOME/Downloads"
  printf 'MZ varac\n' > "$HOME/Downloads/VarAC_Installer_v12.0.0.exe"
  run bash -c "echo 1 | '$REPO_ROOT/bin/dispatch' vara --varac"
  [ "$status" -eq 0 ]
  [ -x "$XDG_DATA_HOME/rngr/bin/rngr-varac" ]
}

@test "the opening menu offers VarAC and Winlink Express" {
  printf 'MZ varac\n' > "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  run bash -c "printf '3\n%s\n' '$BATS_TEST_TMPDIR/VarAC_Installer.exe' | '$REPO_ROOT/bin/dispatch' vara"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Winlink Express"* ]]
  [ -x "$XDG_DATA_HOME/rngr/bin/rngr-varac" ]
}

@test "Winlink Express from the zip: Inno quiet install with /LOG, success line checked, launcher" {
  cp "$REPO_ROOT/tests/fixtures/vara-winlink.zip" "$BATS_TEST_TMPDIR/Winlink_Express_install_1-7-28-0.zip"
  run vara --winlink-express "$BATS_TEST_TMPDIR/Winlink_Express_install_1-7-28-0.zip"
  [ "$status" -eq 0 ]
  n="$(logline 'winetricks -q dotnet48')"
  s="$(logline 'Winlink_Express_install.exe /VERYSILENT /SUPPRESSMSGBOXES /NORESTART /LOG=C:\rngr-winlink-setup.log')"
  [ -n "$n" ] && [ -n "$s" ] && [ "$n" -lt "$s" ]
  ws="$(grep -n 'wineserver -w' "$STUB_LOG" | tail -n 1 | cut -d: -f1)"
  [ "$s" -lt "$ws" ]
  l="$XDG_DATA_HOME/rngr/bin/rngr-winlink-express"
  [ -x "$l" ]
  bash -n "$l"
  grep -q 'RMS' "$l"
  grep -qF "$l" "$XDG_DATA_HOME/applications/rngr-winlink-express.desktop"
  [ "$(grep -c '^wine .*Winlink_Express_install.exe' "$STUB_LOG")" -eq 1 ]
}

@test "Winlink Express: a log without the success line falls back to the installer window" {
  export WINE_STUB_LOG_FAIL=1
  cp "$REPO_ROOT/tests/fixtures/vara-winlink.zip" "$BATS_TEST_TMPDIR/Winlink_Express_install.zip"
  run vara --winlink-express "$BATS_TEST_TMPDIR/Winlink_Express_install.zip"
  [ "$status" -eq 0 ]
  [ "$(grep -c '^wine .*Winlink_Express_install.exe' "$STUB_LOG")" -eq 2 ]
}

@test "Winlink Express: an installer that installs nothing fails with a fix" {
  export WINE_STUB_NO_INSTALL=1 WINE_STUB_LOG_FAIL=1
  cp "$REPO_ROOT/tests/fixtures/vara-winlink.zip" "$BATS_TEST_TMPDIR/Winlink_Express_install.zip"
  run vara --winlink-express "$BATS_TEST_TMPDIR/Winlink_Express_install.zip"
  [ "$status" -ne 0 ]
  [[ "$output" == *"rngr vara --winlink-express"* ]]
  [ ! -e "$XDG_DATA_HOME/rngr/bin/rngr-winlink-express" ]
}

@test "Winlink Express: a zip with a .. entry is refused" {
  cp "$REPO_ROOT/tests/fixtures/vara-dotdot.zip" "$BATS_TEST_TMPDIR/Winlink_Express_install.zip"
  run vara --winlink-express "$BATS_TEST_TMPDIR/Winlink_Express_install.zip"
  [ "$status" -ne 0 ]
  [[ "$output" == *"winlink.org"* ]]
  run -1 grep -q '^winetricks' "$STUB_LOG"
}

@test "--keep-version installs VARA HF 4.9.0 in its own prefix beside the main one" {
  run vara --hf --zip "$ZIP"
  [ "$status" -eq 0 ]
  OLD="$BATS_TEST_TMPDIR/VARA HF v4.9.0 setup.zip"
  cp "$REPO_ROOT/tests/fixtures/vara-fixture.zip" "$OLD"
  run vara --hf --keep-version --zip "$OLD"
  [ "$status" -eq 0 ]
  K="$XDG_DATA_HOME/rngr/wine/vara-hf-4.9.0"
  [ -f "$K/drive_c/VARA/VARA.exe" ]
  grep -q "WINEPREFIX=$K WINEARCH=win32" "$STUB_LOG"
  kl="$XDG_DATA_HOME/rngr/bin/rngr-vara-hf-4.9.0"
  [ -x "$kl" ]
  grep -qF "$K" "$kl"
  grep -q '^Name=VARA HF 4.9.0' "$XDG_DATA_HOME/applications/rngr-vara-hf-4.9.0.desktop"
  # main install untouched
  [ -x "$XDG_DATA_HOME/rngr/bin/rngr-vara-hf" ]
  grep -qF "$PREFIX_DIR" "$XDG_DATA_HOME/rngr/bin/rngr-vara-hf"
  grep -qP '^vara-hf\t4\.9\.3\t.*\tok\t' "$STATE"
  [[ "$output" == *"Use this copy for nets that still use VARA HF 4.9.0"* ]]
  [[ "$output" != *"2027"* ]]
}

@test "VARA HF 4.9.1 and FM 4.4.1 get the author's replace-it warning; other versions do not" {
  local z="$BATS_TEST_TMPDIR/VARA HF v4.9.1 setup.zip"
  cp "$REPO_ROOT/tests/fixtures/vara-fixture.zip" "$z"
  run vara --hf --zip "$z"
  [ "$status" -eq 0 ]
  [[ "$output" == *"This is VARA HF 4.9.1. Its author says to replace it"* ]]
  z="$BATS_TEST_TMPDIR/VARA FM v4.4.1 setup.zip"
  cp "$REPO_ROOT/tests/fixtures/vara-fixture.zip" "$z"
  run vara --fm --zip "$z"
  [[ "$output" == *"This is VARA FM 4.4.1. Its author says to replace it"* ]]
  run vara --hf --zip "$ZIP"
  [ "$status" -eq 0 ]
  [[ "$output" != *"Its author says to replace it"* ]]
}

@test "--keep-version COM mapping and DLL verbs run in the kept prefix" {
  OLD="$BATS_TEST_TMPDIR/VARA FM v4.4.0 setup.zip"
  cp "$REPO_ROOT/tests/fixtures/vara-fixture.zip" "$OLD"
  run vara --keep-version --zip "$OLD"
  [ "$status" -eq 0 ]
  K="$XDG_DATA_HOME/rngr/wine/vara-fm-4.4.0"
  [ -f "$K/drive_c/VARA FM/VARAFM.exe" ]
  [ -x "$XDG_DATA_HOME/rngr/bin/rngr-vara-fm-4.4.0" ]
  [ ! -e "$PREFIX_DIR" ]
  [ ! -f "$STATE" ] || run -1 grep -qP '^vara-fm\t' "$STATE"
  # COM1 mapping and the support-DLL verbs ran in the kept prefix (each stub logs its env next)
  grep -A1 -F 'wine reg add HKLM\Software\Wine\Ports /v COM1 /t REG_SZ /d /dev/radio-cat /f' "$STUB_LOG" \
    | grep -qF "wine-env WINEPREFIX=$K WINEARCH=win32"
  grep -A1 -F 'winetricks -q pdh_nt4 comctl32ocx' "$STUB_LOG" \
    | grep -qxF "winetricks-env WINEPREFIX=$K WINEARCH=win32"
}

@test "--keep-version needs a version in the zip name" {
  cp "$REPO_ROOT/tests/fixtures/vara-fixture.zip" "$BATS_TEST_TMPDIR/VARA HF.zip"
  run vara --hf --keep-version --zip "$BATS_TEST_TMPDIR/VARA HF.zip"
  [ "$status" -ne 0 ]
  [[ "$output" == *"version"* ]]
  run -1 grep -q '^winetricks' "$STUB_LOG"
}

@test "--keep-version cannot be combined with VarAC or Winlink Express" {
  run vara --keep-version --varac /nonexistent.exe
  [ "$status" -eq 2 ]
}

@test "--undo also removes kept versions, VarAC and Winlink Express" {
  run vara --hf --zip "$ZIP"
  OLD="$BATS_TEST_TMPDIR/VARA HF v4.9.0 setup.zip"
  cp "$REPO_ROOT/tests/fixtures/vara-fixture.zip" "$OLD"
  run vara --hf --keep-version --zip "$OLD"
  printf 'MZ varac\n' > "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  run vara --varac "$BATS_TEST_TMPDIR/VarAC_Installer.exe"
  cp "$REPO_ROOT/tests/fixtures/vara-winlink.zip" "$BATS_TEST_TMPDIR/Winlink_Express_install.zip"
  run vara --winlink-express "$BATS_TEST_TMPDIR/Winlink_Express_install.zip"
  [ "$status" -eq 0 ]
  run bash -c "echo y | '$REPO_ROOT/bin/dispatch' vara --undo"
  [ "$status" -eq 0 ]
  [ ! -e "$PREFIX_DIR" ]
  [ ! -e "$XDG_DATA_HOME/rngr/wine/vara-hf-4.9.0" ]
  for n in vara-hf vara-hf-4.9.0 varac winlink-express; do
    [ ! -e "$XDG_DATA_HOME/rngr/bin/rngr-$n" ]
    [ ! -e "$XDG_DATA_HOME/applications/rngr-$n.desktop" ]
  done
}

@test "--undo with only a kept version still finds something to remove" {
  OLD="$BATS_TEST_TMPDIR/VARA HF v4.9.0 setup.zip"
  cp "$REPO_ROOT/tests/fixtures/vara-fixture.zip" "$OLD"
  run vara --hf --keep-version --zip "$OLD"
  [ "$status" -eq 0 ]
  run bash -c "echo y | '$REPO_ROOT/bin/dispatch' vara --undo"
  [ "$status" -eq 0 ]
  [ ! -e "$XDG_DATA_HOME/rngr/wine/vara-hf-4.9.0" ]
  [[ "$output" != *"Nothing to remove"* ]]
}

# ---- integration: the Ranger menu categories and desktop shortcuts follow VARA ----

vara_desk_env() {
  export XX_DESKTOP_DIR="$BATS_TEST_TMPDIR/Desktop" XX_APPLICATIONS_DIRS="$XDG_DATA_HOME/applications"
  mkdir -p "$XX_DESKTOP_DIR"
  MENU="$XDG_CONFIG_HOME/menus/applications-merged/${XX_PREFIX}.menu"
}

@test "install and --undo: VARA's launcher joins, then leaves, the Ranger menu categories" {
  vara_desk_env
  run vara --hf --zip "$ZIP"
  [ "$status" -eq 0 ]
  grep -q "<Filename>${XX_PREFIX}-vara-hf.desktop</Filename>" "$MENU"
  XX_YES=1 run vara --undo
  [ "$status" -eq 0 ]
  run grep -q "${XX_PREFIX}-vara-hf.desktop" "$MENU"
  [ "$status" -ne 0 ]
}

@test "install and --undo: with desktop shortcuts on, VARA's shortcut is added, then dropped" {
  vara_desk_env
  mkdir -p "$XDG_STATE_HOME/rngr"; printf 'yes\n' > "$XDG_STATE_HOME/rngr/desktop-shortcuts"
  run vara --hf --zip "$ZIP"
  [ "$status" -eq 0 ]
  [ -f "$XX_DESKTOP_DIR/${XX_PREFIX}-vara-hf.desktop" ]
  XX_YES=1 run vara --undo
  [ "$status" -eq 0 ]
  [ ! -e "$XX_DESKTOP_DIR/${XX_PREFIX}-vara-hf.desktop" ]
}

@test "install: with desktop shortcuts never accepted, nothing goes on the desktop" {
  vara_desk_env
  run vara --hf --zip "$ZIP"
  [ "$status" -eq 0 ]
  [ -z "$(ls -A "$XX_DESKTOP_DIR")" ]
}

@test "VarAC: its launcher joins the Ranger menu and, with shortcuts on, the desktop" {
  vara_desk_env
  mkdir -p "$XDG_STATE_HOME/rngr"; printf 'yes\n' > "$XDG_STATE_HOME/rngr/desktop-shortcuts"
  printf 'MZ varac\n' > "$BATS_TEST_TMPDIR/VarAC_Installer_v12.0.0.exe"
  run vara --varac "$BATS_TEST_TMPDIR/VarAC_Installer_v12.0.0.exe"
  [ "$status" -eq 0 ]
  grep -q "<Filename>${XX_PREFIX}-varac.desktop</Filename>" "$MENU"
  [ -f "$XX_DESKTOP_DIR/${XX_PREFIX}-varac.desktop" ]
}

# --- cleanup area 8: shared find patterns and launcher path --------------------------

@test "a8: _vara_inames builds find's -iname list joined by -o" {
  source "$REPO_ROOT/cmd/vara.sh"
  _vara_inames "RMS Express.exe" "Winlink Express.exe"
  [ "${#_VARA_INAMES[@]}" -eq 5 ]
  [ "${_VARA_INAMES[*]}" = "-iname RMS Express.exe -o -iname Winlink Express.exe" ]
  [ "${_VARA_INAMES[1]}" = "RMS Express.exe" ]
  _vara_inames VarAC.exe
  [ "${_VARA_INAMES[*]}" = "-iname VarAC.exe" ]
}

@test "a8: vara_launcher <hf|fm> is the vara-hf / vara-fm tool launcher" {
  source "$REPO_ROOT/cmd/vara.sh"
  XX_DATA_DIR="$BATS_TEST_TMPDIR/data"
  [ "$(vara_launcher hf)" = "$XX_DATA_DIR/bin/rngr-vara-hf" ]
  [ "$(vara_launcher fm)" = "$(_vara_tool_launcher vara-fm)" ]
}
