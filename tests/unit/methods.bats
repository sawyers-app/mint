#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  load_libs
  xx_paths_init
  log_init
  export USER=tester XX_UI=plain
  export XX_OPT_DIR="$BATS_TEST_TMPDIR/opt"
  export XX_STOW_TARGET="$BATS_TEST_TMPDIR/usr-local"
  export XX_APT_DIR="$BATS_TEST_TMPDIR/apt"
  export XX_FAIL_FILE="$BATS_TEST_TMPDIR/fail-class"
  FX="$REPO_ROOT/tests/fixtures"
  U="https://example.test"
  REPO_FPR="AAAABBBBCCCCDDDDEEEEFFFF000011112222 3333"
  REPO_FPR="${REPO_FPR// /}"
  REPO_FPR_SPACED="AAAA BBBB CCCC DDDD EEEE FFFF 0000 1111 2222 3333"
  OTHER_FPR="9999999999999999999999999999999999999999"
}

sha() { sha256sum "$FX/$1" | cut -d' ' -f1; }

# cat_from <app lines...>: write a one-off catalog and load it.
cat_from() {
  printf '%s\n' "$@" > "$BATS_TEST_TMPDIR/apps.sh"
  cat_load "$BATS_TEST_TMPDIR/apps.sh"
}

fail_file_class() { cat "$XX_FAIL_FILE"; }

# --- dispatch and failure plumbing ---------------------------------------

@test "a defined <id>::install override is called instead of the generic" {
  cat_from 'app foo name="Foo" cat=utilities platform=none easy=no method=apt pkg=foo desc="d"'
  foo::install() { echo override-ran > "$BATS_TEST_TMPDIR/ov"; }
  method_install foo
  [ "$(cat "$BATS_TEST_TMPDIR/ov")" = override-ran ]
  run grep -c apt-get "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "override check and remove take precedence too" {
  cat_from 'app foo name="Foo" cat=utilities platform=none easy=no method=apt pkg=foo desc="d"'
  foo::check() { return 0; }
  foo::remove() { echo rm-ran > "$BATS_TEST_TMPDIR/ov"; }
  method_check foo
  method_remove foo
  [ "$(cat "$BATS_TEST_TMPDIR/ov")" = rm-ran ]
}

@test "an override that fails without a class is classed unknown" {
  cat_from 'app foo name="Foo" cat=utilities platform=none easy=no method=config desc="d"'
  foo::install() { return 3; }
  run method_install foo
  [ "$status" -ne 0 ]
  method_install foo || true  # re-run unwrapped so XX_FAIL_CLASS is visible here
  [ "$XX_FAIL_CLASS" = unknown ]
  [ "$(fail_file_class)" = unknown ]
}

@test "method_fail logs, sets the class, writes the fail file, returns 1" {
  run --separate-stderr method_fail build "It broke."
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = build ]
  [[ "$stderr" == *"It broke."* ]]
}

# --- apt -----------------------------------------------------------------

@test "apt install runs apt-get install -y with a noninteractive frontend" {
  cat_from 'app wsjtx name="WSJT-X" cat=digital platform=hf-digital easy=yes method=apt pkg="wsjtx wsjtx-doc" desc="d"'
  method_install wsjtx
  grep -qx 'sudo LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get install -y wsjtx wsjtx-doc' "$STUB_LOG"
}

@test "apt calls run with LC_ALL=C so apt's errors are recognised on any language" {
  cat_from 'app wsjtx name="WSJT-X" cat=digital platform=hf-digital easy=yes method=apt pkg="wsjtx wsjtx-doc" desc="d"'
  LANG=de_DE.UTF-8 method_install wsjtx
  grep -qx 'sudo LC_ALL=C apt-get update' "$STUB_LOG"
  grep -qx 'sudo LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get install -y wsjtx wsjtx-doc' "$STUB_LOG"
  run grep -E '^sudo (DEBIAN_FRONTEND=[^ ]+ )?apt-get' "$STUB_LOG"
  [ "$status" -ne 0 ]
}

@test "apt index refresh runs once per hour via the stamp file" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg=a desc="d"' \
           'app b name="B" cat=digital platform=none easy=no method=apt pkg=b desc="d"'
  method_install a
  method_install b
  [ "$(grep -c '^apt-get update' "$STUB_LOG")" = 1 ]
  [ -f "$XX_STATE_DIR/apt-updated" ]
  touch -d '2 hours ago' "$XX_STATE_DIR/apt-updated"
  method_install b
  [ "$(grep -c '^apt-get update' "$STUB_LOG")" = 2 ]
}

@test "apt failures are classified: lock" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg=a desc="d"'
  APT_STUB_RC_FOR=install APT_STUB_RC=100 APT_STUB_OUT="E: Could not get lock /var/lib/dpkg/lock-frontend" run method_install a
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = apt_lock ]
}

@test "apt failures are classified: dpkg interrupted" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg=a desc="d"'
  APT_STUB_RC_FOR=install APT_STUB_RC=100 APT_STUB_OUT="E: dpkg was interrupted, you must manually run 'dpkg --configure -a'" run method_install a
  [ "$(fail_file_class)" = dpkg_interrupted ]
}

@test "apt failures are classified: unable to locate package is unsupported" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg=a desc="d"'
  APT_STUB_RC_FOR=install APT_STUB_RC=100 APT_STUB_OUT="E: Unable to locate package a" run method_install a
  [ "$(fail_file_class)" = unsupported ]
}

@test "other apt failures are dependency" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg=a desc="d"'
  APT_STUB_RC_FOR=install APT_STUB_RC=100 APT_STUB_OUT="E: Unmet dependencies." run method_install a
  [ "$(fail_file_class)" = dependency ]
}

@test "apt check needs every package installed" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg="p1 p2" desc="d"'
  DPKG_STUB_INSTALLED="p1" run method_check a
  [ "$status" -ne 0 ]
  DPKG_STUB_INSTALLED="p1 p2" run method_check a
  [ "$status" -eq 0 ]
}

@test "apt remove runs apt-get remove -y on the packages we added" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg="p1 p2" desc="d"'
  DPKG_STUB_INSTALLED="" method_install a
  DPKG_STUB_INSTALLED="p1 p2" method_remove a
  grep -qx 'sudo LC_ALL=C apt-get remove -y p1 p2' "$STUB_LOG"
}

@test "C2: apt install records only the packages that were not installed before" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg="p1 p2" desc="d"'
  DPKG_STUB_INSTALLED="p1" method_install a
  [ "$(cat "$XX_STATE_DIR/pkgs/a")" = p2 ]
}

@test "C2: a failed apt install records nothing" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg="p1" desc="d"'
  APT_STUB_RC_FOR=install APT_STUB_RC=100 DPKG_STUB_INSTALLED="" run method_install a
  [ "$status" -eq 1 ]
  [ ! -e "$XX_STATE_DIR/pkgs/a" ]
}

@test "C2: removing an app whose packages were already on the system removes nothing and says so" {
  cat_from 'app a name="Audio tools" cat=digital platform=none easy=no method=apt pkg="pipewire pavucontrol" desc="d"'
  DPKG_STUB_INSTALLED="pipewire pavucontrol" method_install a
  DPKG_STUB_INSTALLED="pipewire pavucontrol" run method_remove a
  [ "$status" -eq 0 ]
  [[ "$output" == *"already on your system, so they were left alone"* ]]
  run grep -c 'apt-get.* remove' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "C2: apt remove takes only what we added, after a simulation" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg="p1 p2" desc="d"'
  DPKG_STUB_INSTALLED="p1" method_install a
  DPKG_STUB_INSTALLED="p1 p2" run method_remove a
  [ "$status" -eq 0 ]
  grep -qx 'apt-get -s remove p2' "$STUB_LOG"
  grep -qx 'sudo LC_ALL=C apt-get remove -y p2' "$STUB_LOG"
  [ "$(grep -n 'apt-get -s remove' "$STUB_LOG" | cut -d: -f1)" -lt "$(grep -n 'sudo LC_ALL=C apt-get remove -y' "$STUB_LOG" | cut -d: -f1)" ]
  [[ "$output" == *"p1"*"left alone"* ]]
  [ ! -e "$XX_STATE_DIR/pkgs/a" ]
}

@test "C2: apt remove refuses when apt would also remove other packages" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg="p1" desc="d"'
  DPKG_STUB_INSTALLED="" method_install a
  APT_STUB_SIM_OUT=$'Remv p1 [1.0]\nRemv other-app:amd64 [2.0]\nRemv p1-plugin [2.0]' \
    DPKG_STUB_INSTALLED="p1" run --separate-stderr method_remove a
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = dependency ]
  [[ "$stderr" == *"other-app"* ]]
  [[ "$stderr" == *"p1-plugin"* ]]
  [[ "$stderr" == *"Nothing was removed"* ]]
  run grep -c 'apt-get remove -y' "$STUB_LOG"
  [ "$output" = 0 ]
  [ "$(cat "$XX_STATE_DIR/pkgs/a")" = p1 ]
}

@test "C2: a failing apt simulation is a dependency failure and removes nothing" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg="p1" desc="d"'
  DPKG_STUB_INSTALLED="" method_install a
  APT_STUB_SIM_RC=100 DPKG_STUB_INSTALLED="p1" run method_remove a
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = dependency ]
  run grep -c 'apt-get remove -y' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "C2: a recorded package that is already gone is not removed again" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg="p1" desc="d"'
  DPKG_STUB_INSTALLED="" method_install a
  DPKG_STUB_INSTALLED="" run method_remove a
  [ "$status" -eq 0 ]
  run grep -c 'apt-get.* remove' "$STUB_LOG"
  [ "$output" = 0 ]
  [ ! -e "$XX_STATE_DIR/pkgs/a" ]
}

@test "C2: deb install records its package only when it was new; remove follows the record" {
  deb_cat "" 'pkg=gooddeb'
  DPKG_STUB_INSTALLED="gooddeb" method_install d
  [ ! -e "$XX_STATE_DIR/pkgs/d" ]
  DPKG_STUB_INSTALLED="gooddeb" method_remove d
  run grep -c 'apt-get remove' "$STUB_LOG"
  [ "$output" = 0 ]
  DPKG_STUB_INSTALLED="" method_install d
  [ "$(cat "$XX_STATE_DIR/pkgs/d")" = gooddeb ]
  DPKG_STUB_INSTALLED="gooddeb" method_remove d
  grep -qx 'sudo LC_ALL=C apt-get remove -y gooddeb' "$STUB_LOG"
}

@test "minor2: apt network errors are class network with an internet fix" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg=a desc="d"'
  local m
  for m in "Temporary failure resolving 'archive.ubuntu.com'" \
           "E: Failed to fetch http://archive.ubuntu.com/pool/a.deb" \
           "Could not resolve 'packages.linuxmint.com'"; do
    APT_STUB_RC_FOR=install APT_STUB_RC=100 APT_STUB_OUT="$m" run --separate-stderr method_install a
    [ "$status" -eq 1 ]
    [ "$(fail_file_class)" = network ]
    [[ "$stderr" == *"internet"* ]]
  done
}

# --- deb -----------------------------------------------------------------

deb_cat() {
  cat_from "app d name=\"D\" cat=utilities platform=none easy=no method=deb ver=1.0 url=\"$U/good.deb\" sha256=\"${1:-$(sha good.deb)}\" ${2:-} desc=\"d\""
}

@test "deb downloads then runs apt-get install -y ./file.deb" {
  deb_cat "" 'pkg=dpkg-demo'
  method_install d
  grep -q 'apt-get install -y ./good.deb' "$STUB_LOG"
}

@test "deb with a wrong checksum fails with class checksum and installs nothing" {
  deb_cat "$(printf '0%.0s' $(seq 64))" 'pkg=x'
  run method_install d
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = checksum ]
  run grep -c 'apt-get install' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "deb download network failure maps to class network" {
  deb_cat "" 'pkg=x'
  CURL_STUB_RC=6 run method_install d
  [ "$(fail_file_class)" = network ]
}

@test "deb check uses dpkg-query on pkg when set" {
  deb_cat "" 'pkg=dpkg-demo'
  DPKG_STUB_INSTALLED="dpkg-demo" run method_check d
  [ "$status" -eq 0 ]
  run method_check d
  [ "$status" -ne 0 ]
}

@test "deb check falls back to command -v bin" {
  deb_cat "" 'bin=sh'
  run method_check d
  [ "$status" -eq 0 ]
  deb_cat "" 'bin=no-such-binary-xyz'
  run method_check d
  [ "$status" -ne 0 ]
}

@test "deb check with neither pkg nor bin is unsupported" {
  deb_cat ""
  run --separate-stderr method_check d
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = unsupported ]
  [[ "$stderr" == *pkg* ]]
}

# --- apt-repo ------------------------------------------------------------

repo_cat() {
  cat_from "app r name=\"R\" cat=utilities platform=none easy=no method=apt-repo pkg=rpkg key_url=\"$U/repo-key.asc\" key_fpr=\"${REPO_FPR_SPACED}\" sources=\"Types: deb\nURIs: https://repo.example/apt\nSuites: stable\nComponents: main\" desc=\"d\""
}

@test "apt-repo key fingerprint mismatch fails with class checksum and writes no sources file" {
  repo_cat
  GPG_STUB_FPR="$OTHER_FPR" run method_install r
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = checksum ]
  [ ! -e "$XX_APT_DIR/sources.list.d/r.sources" ]
  [ ! -e "$XX_APT_DIR/keyrings/r.gpg" ]
  run grep -c 'apt-get install' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "apt-repo with a matching fingerprint installs key, sources, refreshes, installs pkg" {
  repo_cat
  GPG_STUB_FPR="$REPO_FPR" method_install r
  [ -f "$XX_APT_DIR/keyrings/r.gpg" ]
  grep -q '^URIs: https://repo.example/apt' "$XX_APT_DIR/sources.list.d/r.sources"
  grep -q "^Signed-By: $XX_APT_DIR/keyrings/r.gpg" "$XX_APT_DIR/sources.list.d/r.sources"
  grep -q 'gpg --show-keys --with-colons' "$STUB_LOG"
  grep -q "gpg --batch --export --output .* $REPO_FPR" "$STUB_LOG"
  grep -q '^gnupghome ' "$STUB_LOG"
  grep -q "^exported $REPO_FPR" "$XX_APT_DIR/keyrings/r.gpg"
  [ "$(grep -c '^Signed-By:' "$XX_APT_DIR/sources.list.d/r.sources")" = 1 ]
  grep -q 'apt-get update' "$STUB_LOG"
  grep -q 'apt-get install -y rpkg' "$STUB_LOG"
  [ "$(journal_list install | wc -l)" = 2 ]
}

@test "deferred: apt-repo remove also removes its software source and signing key" {
  repo_cat
  DPKG_STUB_INSTALLED="" GPG_STUB_FPR="$REPO_FPR" method_install r
  [ -f "$XX_APT_DIR/sources.list.d/r.sources" ]
  [ "$(cat "$XX_STATE_DIR/pkgs/r")" = rpkg ]
  DPKG_STUB_INSTALLED="rpkg" method_remove r
  grep -qx 'sudo LC_ALL=C apt-get remove -y rpkg' "$STUB_LOG"
  [ ! -e "$XX_APT_DIR/sources.list.d/r.sources" ]
  [ ! -e "$XX_APT_DIR/keyrings/r.gpg" ]
  [ "$(journal_list install | wc -l)" = 0 ]
}

@test "apt-repo: a key file with two primary keys fails with class checksum" {
  repo_cat
  GPG_STUB_FPR="$REPO_FPR" GPG_STUB_FPR2="$OTHER_FPR" run method_install r
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = checksum ]
  [ ! -e "$XX_APT_DIR/sources.list.d/r.sources" ]
}

@test "apt-repo: a matching SUBKEY with a different primary key fails with class checksum" {
  repo_cat
  GPG_STUB_FPR="$OTHER_FPR" GPG_STUB_SUBFPR="$REPO_FPR" run method_install r
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = checksum ]
  [ ! -e "$XX_APT_DIR/keyrings/r.gpg" ]
}

@test "apt-repo: an all-spaces or short key_fpr fails before anything is downloaded" {
  cat_from "app r name=\"R\" cat=utilities platform=none easy=no method=apt-repo pkg=rpkg key_url=\"$U/repo-key.asc\" key_fpr=\"   \" sources=\"Types: deb\" desc=\"d\""
  run method_install r
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = unsupported ]
  run grep -c '^curl' "$STUB_LOG"
  [ "$output" = 0 ]
  cat_from "app r name=\"R\" cat=utilities platform=none easy=no method=apt-repo pkg=rpkg key_url=\"$U/repo-key.asc\" key_fpr=\"ABCD\" sources=\"Types: deb\" desc=\"d\""
  run method_install r
  [ "$(fail_file_class)" = unsupported ]
}

@test "apt-repo: gpg failure is class dependency, not checksum" {
  repo_cat
  GPG_STUB_RC=2 run method_install r
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = dependency ]
}

@test "apt-repo: an existing Signed-By in sources is replaced by our keyring" {
  cat_from "app r name=\"R\" cat=utilities platform=none easy=no method=apt-repo pkg=rpkg key_url=\"$U/repo-key.asc\" key_fpr=\"$REPO_FPR\" sources=\"Types: deb\\nSigned-By: /evil/key.gpg\\nSuites: stable\" desc=\"d\""
  GPG_STUB_FPR="$REPO_FPR" method_install r
  f="$XX_APT_DIR/sources.list.d/r.sources"
  run -1 grep -q evil "$f"
  [ "$(grep -c '^Signed-By:' "$f")" = 1 ]
  grep -q "^Signed-By: $XX_APT_DIR/keyrings/r.gpg" "$f"
}

@test "apt-repo: signing keys are cached per app, so equal key URLs do not collide" {
  cat_from "app r1 name=\"R1\" cat=utilities platform=none easy=no method=apt-repo pkg=p1 key_url=\"$U/a/repo-key.asc\" key_fpr=\"$REPO_FPR\" sources=\"Types: deb\" desc=\"d\"" \
           "app r2 name=\"R2\" cat=utilities platform=none easy=no method=apt-repo pkg=p2 key_url=\"$U/b/repo-key.asc\" key_fpr=\"$REPO_FPR\" sources=\"Types: deb\" desc=\"d\""
  GPG_STUB_FPR="$REPO_FPR" method_install r1
  GPG_STUB_FPR="$REPO_FPR" method_install r2
  [ -f "$XX_CACHE_DIR/downloads/r1.signing-key" ]
  [ -f "$XX_CACHE_DIR/downloads/r2.signing-key" ]
}

# --- flatpak -------------------------------------------------------------

@test "flatpak adds the user flathub remote when missing and installs with --user" {
  cat_from 'app f name="F" cat=utilities platform=none easy=no method=flatpak pkg=org.example.F desc="d"'
  method_install f
  grep -q 'flatpak remote-add --user --if-not-exists flathub' "$STUB_LOG"
  grep -qx 'flatpak install --user -y --noninteractive flathub org.example.F' "$STUB_LOG"
}

@test "flatpak does not re-add an existing flathub remote" {
  cat_from 'app f name="F" cat=utilities platform=none easy=no method=flatpak pkg=org.example.F desc="d"'
  FLATPAK_STUB_REMOTES="flathub" method_install f
  run grep -c 'remote-add' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "flatpak check uses flatpak info --user; remove uninstalls --user" {
  cat_from 'app f name="F" cat=utilities platform=none easy=no method=flatpak pkg=org.example.F desc="d"'
  FLATPAK_STUB_INSTALLED="org.example.F" method_check f
  grep -qx 'flatpak info --user org.example.F' "$STUB_LOG"
  run method_check f
  [ "$status" -ne 0 ]
  method_install f
  method_remove f
  grep -qx 'flatpak uninstall --user -y --noninteractive org.example.F' "$STUB_LOG"
  [ ! -e "$XX_STATE_DIR/pkgs/f" ]
}

@test "C2: flatpak remove leaves an app that was there before we installed it" {
  cat_from 'app f name="F" cat=utilities platform=none easy=no method=flatpak pkg=org.example.F desc="d"'
  FLATPAK_STUB_INSTALLED="org.example.F" method_install f
  [ ! -e "$XX_STATE_DIR/pkgs/f" ]
  run method_remove f
  [ "$status" -eq 0 ]
  [[ "$output" == *"left alone"* ]]
  run grep -c 'flatpak uninstall' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "minor2: flatpak and pipx network errors are class network" {
  cat_from 'app f name="F" cat=utilities platform=none easy=no method=flatpak pkg=org.example.F desc="d"' \
           'app p name="P" cat=utilities platform=none easy=no method=pipx pkg=pp ver=1.0 desc="d"'
  FLATPAK_STUB_REMOTES=flathub FLATPAK_STUB_INSTALL_RC=1 FLATPAK_STUB_OUT="error: Could not resolve hostname dl.flathub.org" run method_install f
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = network ]
  FLATPAK_STUB_REMOTES=flathub FLATPAK_STUB_INSTALL_RC=1 FLATPAK_STUB_OUT="error: Nothing matches org.example.F" run method_install f
  [ "$(fail_file_class)" = dependency ]
  PIPX_STUB_INSTALL_RC=1 PIPX_STUB_OUT="Temporary failure in name resolution" run method_install p
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = network ]
}

# --- appimage ------------------------------------------------------------

appimage_cat() {
  cat_from "app Demo name=\"Demo App\" cat=utilities platform=none easy=no method=appimage ver=1.0 url=\"$U/Demo-1.0.AppImage\" sha256=\"$(sha Demo-1.0.AppImage)\" desc=\"A demo\""
}

@test "appimage installs executable file, desktop entry, and libfuse2t64" {
  appimage_cat
  method_install Demo
  f="$HOME/Applications/DemoApp.AppImage"
  [ -x "$f" ]
  d="$HOME/.local/share/applications/Demo.desktop"
  grep -qx "Exec=\"$f\"" "$d"
  grep -qx 'Name=Demo App' "$d"
  grep -qx 'Comment=A demo' "$d"
  grep -qx 'Categories=HamRadio;Network;' "$d"
  grep -q 'apt-get install -y libfuse2t64' "$STUB_LOG"
  method_check Demo
}

@test "appimage name with a slash cannot escape ~/Applications" {
  cat_from "app Demo name=\"Evil/../Name\" cat=utilities platform=none easy=no method=appimage ver=1.0 url=\"$U/Demo-1.0.AppImage\" sha256=\"$(sha Demo-1.0.AppImage)\" desc=\"d\""
  method_install Demo
  [ -x "$HOME/Applications/Evil..Name.AppImage" ]
}

@test "appimage remove deletes the file and the desktop entry" {
  appimage_cat
  method_install Demo
  method_remove Demo
  [ ! -e "$HOME/Applications/DemoApp.AppImage" ]
  [ ! -e "$HOME/.local/share/applications/Demo.desktop" ]
  run method_check Demo
  [ "$status" -ne 0 ]
}

# --- tarball -------------------------------------------------------------

tarball_cat() {
  cat_from "app tool name=\"Tool\" cat=utilities platform=none easy=no method=tarball ver=1.0 bin=tool url=\"$U/tool-1.0.tar.gz\" sha256=\"$(sha tool-1.0.tar.gz)\" desc=\"d\""
}

@test "tarball extracts without the top-level dir and links bin" {
  tarball_cat
  method_install tool
  [ -x "$HOME/.local/opt/tool-1.0/bin/tool" ]
  [ -L "$HOME/.local/bin/tool" ]
  [ "$(readlink "$HOME/.local/bin/tool")" = "$HOME/.local/opt/tool-1.0/bin/tool" ]
  method_check tool
}

@test "tarball from a .zip installs unzip first and extracts without the top-level dir" {
  cat_from "app ztool name=\"ZTool\" cat=utilities platform=none easy=no method=tarball ver=1.0 bin=ztool url=\"$U/tool-zip-1.0.zip\" sha256=\"$(sha tool-zip-1.0.zip)\" desc=\"d\""
  method_install ztool
  grep -q 'apt-get install -y unzip' "$STUB_LOG"
  [ -x "$HOME/.local/opt/ztool-1.0/bin/ztool" ]
  [ -L "$HOME/.local/bin/ztool" ]
}

@test "tarball remove deletes the dir and the link" {
  tarball_cat
  method_install tool
  method_remove tool
  [ ! -e "$HOME/.local/opt/tool-1.0" ]
  [ ! -e "$HOME/.local/bin/tool" ]
}

# --- pipx ----------------------------------------------------------------

@test "pipx installs pkg==ver (and pipx itself when missing)" {
  cat_from 'app p name="P" cat=utilities platform=none easy=no method=pipx pkg=cool-tool ver=2.1 desc="d"'
  method_install p
  grep -qx 'pipx install cool-tool==2.1' "$STUB_LOG"
}

@test "a catalog ver with path tricks is refused before any command runs" {
  cat_from 'app p name="P" cat=utilities platform=none easy=no method=pipx pkg=cool-tool ver="1/../2" desc="d"'
  run method_install p
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = unsupported ]
  run grep -c '^pipx' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "an apt pkg starting with a dash is refused before sudo runs" {
  cat_from 'app a name="A" cat=digital platform=none easy=no method=apt pkg="good --reinstall" desc="d"'
  run method_install a
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = unsupported ]
  run grep -c 'apt-get' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "pipx check reads pipx list --short for 'pkg ver'" {
  cat_from 'app p name="P" cat=utilities platform=none easy=no method=pipx pkg=cool-tool ver=2.1 desc="d"'
  PIPX_STUB_LIST="other 1.0\ncool-tool 2.1" run method_check p
  [ "$status" -eq 0 ]
  grep -qx 'pipx list --short' "$STUB_LOG"
  PIPX_STUB_LIST="cool-tool 2.0" run method_check p
  [ "$status" -ne 0 ]
  method_remove p
  grep -qx 'pipx uninstall cool-tool' "$STUB_LOG"
}

@test "pipx check finds the app in a pipx list over 128 KB (pipefail, no SIGPIPE)" {
  cat_from 'app p name="P" cat=utilities platform=none easy=no method=pipx pkg=cool-tool ver=2.1 desc="d"'
  { echo 'cool-tool 2.1'; seq -f 'other-tool-%06g 1.0' 1 8000; } > "$BATS_TEST_TMPDIR/pipx-list"
  [ "$(wc -c < "$BATS_TEST_TMPDIR/pipx-list")" -gt 131072 ]
  set -o pipefail   # as every entry point runs
  PIPX_STUB_LIST_FILE="$BATS_TEST_TMPDIR/pipx-list" run method_check p
  [ "$status" -eq 0 ]
}

# --- source --------------------------------------------------------------

source_cat() {
  cat_from "app hello name=\"Hello\" cat=utilities platform=none easy=no method=source ver=1.0 url=\"$U/hello-1.0.tar.gz\" sha256=\"$(sha hello-1.0.tar.gz)\" build_deps=\"gcc make\" build='${1:-mkdir -p \"\$DESTDIR\$PREFIX/bin\" && cp hello \"\$DESTDIR\$PREFIX/bin/hello\"}' desc=\"d\""
}

@test "source build lands under /opt/<id>-<ver>, is stowed, and is journaled" {
  source_cat
  method_install hello
  [ -x "$XX_OPT_DIR/hello-1.0/bin/hello" ]
  grep -q "stow -d $XX_OPT_DIR -t $XX_STOW_TARGET hello-1.0" "$STUB_LOG"
  grep -q 'apt-get install -y gcc make' "$STUB_LOG"
  journal_list install | grep -q 'stow -D'
  method_check hello
}

@test "source build installs GNU stow first when it is missing (stock Mint has none)" {
  source_cat
  method_install hello
  grep -qx 'apt-get install -y stow' "$STUB_LOG"
  # stow is installed before anything is copied to /opt or stowed
  ensure_line="$(grep -nx 'apt-get install -y stow' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  cp_line="$(grep -n '^sudo cp -a' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  [ "$ensure_line" -lt "$cp_line" ]
}

@test "source build does not reinstall stow when it is already installed" {
  source_cat
  DPKG_STUB_INSTALLED="stow" method_install hello
  run grep -c 'apt-get install.* stow' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "source build: stow that cannot be installed fails before building, with apt's class" {
  source_cat '/usr/bin/touch "$HOME/built"; mkdir -p "$DESTDIR$PREFIX"'
  APT_STUB_RC=100 APT_STUB_RC_FOR=stow run method_install hello
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = dependency ]
  [ ! -e "$HOME/built" ]
  [ ! -e "$XX_OPT_DIR/hello-1.0" ]
}

@test "source remove installs stow first when it is missing, then unstows" {
  source_cat
  DPKG_STUB_INSTALLED="stow" method_install hello
  : > "$STUB_LOG"
  method_remove hello
  grep -qx 'apt-get install -y stow' "$STUB_LOG"
  grep -q "stow -D -d $XX_OPT_DIR" "$STUB_LOG"
}

@test "source build refreshes the library cache with sudo ldconfig after stowing" {
  source_cat
  method_install hello
  grep -qx 'sudo ldconfig' "$STUB_LOG"
  # ldconfig must come after the stow call
  stow_line="$(grep -n 'stow -d' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  ld_line="$(grep -n '^sudo ldconfig' "$STUB_LOG" | head -n 1 | cut -d: -f1)"
  [ "$ld_line" -gt "$stow_line" ]
}

@test "source build: a failing ldconfig is class build" {
  source_cat
  LDCONFIG_STUB_RC=1 run method_install hello
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = build ]
}

@test "source build: ldconfig is not run when the stow fails" {
  source_cat
  STOW_STUB_RC=1 run method_install hello
  run grep -c 'ldconfig' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "stow_only links just those top-level folders and keeps the rest private in /opt" {
  cat_from "app hello name=\"Hello\" cat=utilities platform=none easy=no method=source ver=1.0 url=\"$U/hello-1.0.tar.gz\" sha256=\"$(sha hello-1.0.tar.gz)\" stow_only=bin build='mkdir -p \"\$DESTDIR\$PREFIX/bin\" \"\$DESTDIR\$PREFIX/lib\" && cp hello \"\$DESTDIR\$PREFIX/bin/hello\" && touch \"\$DESTDIR\$PREFIX/lib/libx.so\"' desc=\"d\""
  method_install hello
  [ -e "$XX_OPT_DIR/hello-1.0/lib/libx.so" ]
  grep -q 'stow --ignore=.*bin.* -d' "$STUB_LOG"
  journal_list install | grep -q 'stow --ignore'
  method_check hello
  method_remove hello
  grep -q 'stow --ignore=.* -D\|stow -D --ignore\|stow --ignore=.*-D' "$STUB_LOG"
}

@test "without stow_only the whole tree is stowed (no ignore option)" {
  source_cat
  method_install hello
  run grep -c 'ignore' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "source build runs as the user, not through sudo" {
  source_cat '/usr/bin/id -u > "$HOME/build-uid"; mkdir -p "$DESTDIR$PREFIX"'
  method_install hello
  [ "$(cat "$HOME/build-uid")" = "$(/usr/bin/id -u)" ]
  run -1 grep -q 'sudo bash -c' "$STUB_LOG"
}

@test "source build failure is class build and nothing is stowed" {
  source_cat 'false'
  run method_install hello
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = build ]
  [ ! -e "$XX_OPT_DIR/hello-1.0" ]
  run grep -c '^stow\|^sudo stow' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "source build that stages nothing is class build" {
  source_cat 'true'
  run method_install hello
  [ "$(fail_file_class)" = build ]
}

@test "source: a stow failure removes the copied /opt dir and check says not installed" {
  source_cat
  STOW_STUB_RC=1 run method_install hello
  [ "$status" -eq 1 ]
  [ ! -e "$XX_OPT_DIR/hello-1.0" ]
  [ "$(journal_list install | wc -l)" = 0 ]
  run method_check hello
  [ "$status" -ne 0 ]
}

@test "source check needs the journal row, not just the directory" {
  source_cat
  mkdir -p "$XX_OPT_DIR/hello-1.0"
  run method_check hello
  [ "$status" -ne 0 ]
}

@test "source remove unstows, deletes the opt dir, and drops the journal row" {
  source_cat
  method_install hello
  method_remove hello
  [ ! -e "$XX_OPT_DIR/hello-1.0" ]
  grep -q "stow -D -d $XX_OPT_DIR" "$STUB_LOG"
  [ "$(journal_list install | wc -l)" = 0 ]
}

# --- bookmark / config ---------------------------------------------------

bm_cat() {
  cat_from 'app bm name="Cool Site" cat=utilities platform=none easy=no method=bookmark url="https://cool.example/?a=1&b=2" desc="d"' \
           'app bm2 name="Other" cat=utilities platform=none easy=no method=bookmark url="https://other.example/" desc="d"'
}

@test "bookmark is idempotent and prints the Firefox note once" {
  bm_cat
  f="$XX_CONFIG_DIR/bookmarks.html"
  export XX_NOTES_FILE="$BATS_TEST_TMPDIR/notes"
  run method_install bm
  [[ "$output" == *"Firefox's toolbar"* ]]
  [[ "$output" != *"Import"* ]]
  run method_install bm
  [[ "$output" != *"toolbar"* ]]
  run method_install bm2
  [[ "$output" != *"toolbar"* ]]
  [ "$(grep -c 'cool.example' "$f")" = 1 ]
  [ "$(grep -c 'other.example' "$f")" = 1 ]
  grep -q 'NETSCAPE-Bookmark-file-1' "$f"
  grep -q 'a=1&amp;b=2' "$f"
  method_check bm
}

@test "I3: the bookmark import note is not marked shown when nobody could see it" {
  bm_cat
  unset XX_NOTES_FILE
  run method_install bm < /dev/null > /dev/null
  [ ! -e "$XX_STATE_DIR/bookmarks-note" ]
  export XX_NOTES_FILE="$BATS_TEST_TMPDIR/notes"
  method_install bm2 > /dev/null
  grep -q "Ranger" "$XX_NOTES_FILE"
  [ -e "$XX_STATE_DIR/bookmarks-note" ]
}

@test "bookmark remove drops only its entry" {
  bm_cat
  method_install bm
  method_install bm2
  method_remove bm
  f="$XX_CONFIG_DIR/bookmarks.html"
  run grep -q 'cool.example' "$f"
  [ "$status" -ne 0 ]
  grep -q 'other.example' "$f"
  run method_check bm
  [ "$status" -ne 0 ]
}

# --- Firefox policy ---

ffp_urls() { jq -r '.policies.Bookmarks[] | select(.Folder == "Ranger") | .URL' "$XX_FIREFOX_POLICY"; }

@test "ffpolicy: no file is created with the Ranger toolbar folder and a journal row" {
  bm_cat
  [ ! -e "$XX_FIREFOX_POLICY" ]
  method_install bm
  method_install bm2
  [ "$(jq -r '.policies.Bookmarks[0] | [.Title, .URL, .Placement, .Folder] | join("|")' "$XX_FIREFOX_POLICY")" = "Cool Site|https://cool.example/?a=1&b=2|toolbar|Ranger" ]
  [ "$(ffp_urls | wc -l)" = 2 ]
  [ "$(stat -c %a "$XX_FIREFOX_POLICY")" = 644 ]
  [ "$(journal_list install | awk -F'\t' -v d="$XX_FIREFOX_POLICY" '$3 == "file" && $4 == d && $5 == "-"' | wc -l)" = 1 ]
  method_check bm
}

@test "ffpolicy: other policies and bookmarks are kept, and running twice adds no duplicates" {
  bm_cat
  mkdir -p "$(dirname "$XX_FIREFOX_POLICY")"
  printf '%s\n' '{"policies":{"DisableTelemetry":true,"Bookmarks":[{"Title":"Mine","URL":"https://mine.example/","Placement":"menu"}]}}' > "$XX_FIREFOX_POLICY"
  method_install bm
  method_install bm
  method_install bm2
  [ "$(jq -r '.policies.DisableTelemetry' "$XX_FIREFOX_POLICY")" = true ]
  [ "$(jq -r '.policies.Bookmarks | length' "$XX_FIREFOX_POLICY")" = 3 ]
  [ "$(jq -r '.policies.Bookmarks[0].URL' "$XX_FIREFOX_POLICY")" = https://mine.example/ ]
  [ "$(ffp_urls | wc -l)" = 2 ]
}

@test "ffpolicy: a malformed file is not touched, warns, and bookmarks.html still works" {
  bm_cat
  mkdir -p "$(dirname "$XX_FIREFOX_POLICY")"
  printf '{ not json' > "$XX_FIREFOX_POLICY"
  cp "$XX_FIREFOX_POLICY" "$BATS_TEST_TMPDIR/orig"
  run method_install bm
  [ "$status" -eq 0 ]
  [[ "$output" == *"$XX_FIREFOX_POLICY"* ]]
  cmp "$XX_FIREFOX_POLICY" "$BATS_TEST_TMPDIR/orig"
  grep -q 'cool.example' "$XX_CONFIG_DIR/bookmarks.html"
  [ -z "$(journal_list install)" ]
  method_check bm
}

@test "ffpolicy: remove drops only ours; undo restores the original bytes" {
  bm_cat
  mkdir -p "$(dirname "$XX_FIREFOX_POLICY")"
  printf '%s' '{"policies":{"DisableTelemetry":true}}' > "$XX_FIREFOX_POLICY"
  cp "$XX_FIREFOX_POLICY" "$BATS_TEST_TMPDIR/orig"
  method_install bm
  method_install bm2
  method_remove bm
  [ "$(ffp_urls)" = https://other.example/ ]
  [ "$(jq -r '.policies.DisableTelemetry' "$XX_FIREFOX_POLICY")" = true ]
  run method_check bm
  [ "$status" -ne 0 ]
  journal_undo install
  cmp "$XX_FIREFOX_POLICY" "$BATS_TEST_TMPDIR/orig"
}

@test "ffpolicy: removing the last bookmark of a file we created deletes the file; undo of none removes it" {
  bm_cat
  method_install bm
  [ -f "$XX_FIREFOX_POLICY" ]
  method_remove bm
  [ ! -e "$XX_FIREFOX_POLICY" ]
  method_install bm2
  journal_undo install
  [ ! -e "$XX_FIREFOX_POLICY" ]
}

@test "bookmark with an empty url fails and remove never matches HREF=\"\"" {
  cat_from 'app bm name="Cool" cat=utilities platform=none easy=no method=bookmark desc="d"' \
           'app bm2 name="Other" cat=utilities platform=none easy=no method=bookmark url="https://other.example/" desc="d"'
  method_install bm2
  run method_install bm
  [ "$status" -eq 1 ]
  [ "$(fail_file_class)" = unsupported ]
  run method_remove bm
  [ "$status" -eq 1 ]
  grep -q 'other.example' "$XX_CONFIG_DIR/bookmarks.html"
}

@test "config install, check, remove are no-ops that succeed" {
  cat_from 'app c name="C" cat=utilities platform=none easy=no method=config desc="d"'
  method_install c
  method_check c
  method_remove c
}

# --- i386 ----------------------------------------------------------------

@test "i386=yes adds the architecture once, journaled, then refreshes apt" {
  cat_from 'app w name="W" cat=utilities platform=none easy=no method=apt pkg=w i386=yes desc="d"'
  method_install w
  grep -q 'dpkg --add-architecture i386' "$STUB_LOG"
  journal_list install | grep -q 'dpkg --remove-architecture i386'
  # second install: the journal row exists, so no second add
  method_install w
  [ "$(grep -c '^dpkg --add-architecture i386' "$STUB_LOG")" = 1 ]
}

@test "i386=yes skips the add when the architecture is already present" {
  cat_from 'app w name="W" cat=utilities platform=none easy=no method=apt pkg=w i386=yes desc="d"'
  DPKG_STUB_ARCHS="i386" method_install w
  run grep -c 'add-architecture' "$STUB_LOG"
  [ "$output" = 0 ]
}

@test "i386 undo removes the architecture when no 32-bit package is left" {
  cat_from 'app w name="W" cat=utilities platform=none easy=no method=apt pkg=w i386=yes desc="d"'
  method_install w
  DPKG_STUB_ARCH_OUT=$'amd64\nall' run journal_undo install
  [ "$status" -eq 0 ]
  grep -q '^dpkg --remove-architecture i386' "$STUB_LOG"
  [ -z "$(journal_list install)" ]
}

@test "i386 undo keeps the architecture, says so, and does not stall when 32-bit packages remain" {
  cat_from 'app w name="W" cat=utilities platform=none easy=no method=apt pkg=w i386=yes desc="d"'
  method_install w
  DPKG_STUB_ARCH_OUT=$'amd64\ni386' run journal_undo install
  [ "$status" -eq 0 ]
  run -1 grep -q '^dpkg --remove-architecture i386' "$STUB_LOG"
  [ -z "$(journal_list install)" ]
  grep -q 'Kept 32-bit' "$XX_LOG_FILE"
}

@test "fetch_pinned: the cached path lands in _M_FILE; a failure is classed and names what was fetched" {
  fetch_pinned "the test file" "$U/good.deb" "$(sha good.deb)"
  [ "$(cat "$_M_FILE")" = "$(cat "$FX/good.deb")" ]
  fetch_pinned "the test file" "$U/good.deb" "$(sha good.deb)" renamed.deb
  [ "${_M_FILE##*/}" = renamed.deb ]
  run fetch_pinned "the test file" "$U/good.deb" "$(sha page.html)"
  assert_failure
  [ "$(fail_file_class)" = checksum ]
  assert_output --partial "Could not get the test file (download step failed, code 12). Check your internet connection and run the installer again."
  CURL_STUB_RC=6 run fetch_pinned --fix "Check your internet connection and retry." "X" "$U/other.deb" "$(sha good.deb)"
  assert_failure
  [ "$(fail_file_class)" = network ]
  assert_output --partial "Could not get X (download step failed, code 10). Check your internet connection and retry."
}

@test "desktop_entry_write: [Desktop Entry] then each line as given, in order" {
  f="$BATS_TEST_TMPDIR/x.directory"
  desktop_entry_write "$f" Type=Directory "Name=A · B" "Comment=c 100%" Icon=i
  [ "$(cat "$f")" = "$(printf '[Desktop Entry]\nType=Directory\nName=A · B\nComment=c 100%%\nIcon=i')" ]
  run desktop_entry_write "$BATS_TEST_TMPDIR/no/such/dir/x.desktop" Type=Application
  assert_failure
}

@test "desktop_app_entry: an app-menu entry with Exec quoted, and Icon only when given without a line break" {
  desktop_app_entry demo "Demo App" "Does things" "$HOME/bin/my \$app"
  f="$HOME/.local/share/applications/demo.desktop"
  [ "$(cat "$f")" = "$(printf '[Desktop Entry]\nType=Application\nName=Demo App\nComment=Does things\nExec="%s/bin/my \\\\$app"\nTerminal=false\nCategories=HamRadio;Network;' "$HOME")" ]
  desktop_app_entry demo "Demo App" "Does things" /bin/demo /icons/demo.png
  [ "$(tail -n 1 "$f")" = "Icon=/icons/demo.png" ]
  desktop_app_entry demo "Demo App" "Does things" /bin/demo $'/icons/a\nb.png'
  [ "$(tail -n 1 "$f")" = "Categories=HamRadio;Network;" ]
}
