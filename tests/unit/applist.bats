#!/usr/bin/env bats
# The app list clean-up: the hidden=yes field (helpers the user never sees), AmRRON's
# PGP keys on every run, "already on this computer" for apt apps Linux Mint ships, apps
# that left the catalog, and the helper installs that other commands now do themselves.
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester
  export XX_OS_RELEASE="$BATS_TEST_TMPDIR/os-release"
  printf 'VERSION_CODENAME=wilma\n' > "$XX_OS_RELEASE"
  export XX_DF_GB=100 XX_ON_BATTERY=0 CURL_STUB_RC=0
  export XX_DPKG_UPDATES_DIR="$BATS_TEST_TMPDIR/dpkg-updates"
  mkdir -p "$XX_DPKG_UPDATES_DIR"
  export XX_REPO_DIR="$REPO_ROOT"
  unset XDG_SESSION_TYPE XX_CALL XX_GRID XX_NAME_OP XX_YES DPKG_STUB_INSTALLED
  export CALLS="$BATS_TEST_TMPDIR/calls" MARK="$BATS_TEST_TMPDIR/mark"
  mkdir -p "$MARK"
  : > "$CALLS"
  export XX_LINT_PARTIAL=yes
  export XX_CATALOG="$BATS_TEST_TMPDIR/apps.sh"
  cat > "$XX_CATALOG" <<'CAT'
catdesc digital "Keyboard modes, like FT8 and JS8"
catdesc utilities "Helpers other apps need"
catdesc desktop "Desktop bits"
catdesc security "Keys"
catdesc email "Email"
app conky name="Conky" cat=desktop platform=none easy=yes core=yes method=apt pkg=conky-all desc="Status panel"
app gum name="gum" cat=desktop platform=none easy=no core=yes hidden=yes method=apt pkg=gum desc="Nicer menus"
app hamlib name="Hamlib" cat=utilities platform=none easy=yes hidden=yes method=apt pkg=hamlib desc="Rig control"
app js8call name="JS8Call" cat=digital platform=hf-digital easy=yes method=apt pkg=js8call deps="hamlib" desc="JS8, keyboard chat"
app wsjtx name="WSJT-X" cat=digital platform=hf-digital easy=no method=apt pkg=wsjtx desc="FT8 contacts"
app amrron-keys name="AmRRON PGP keys" cat=security platform=none easy=yes hidden=yes method=config desc="AmRRON's keys"
app thunderbird name="Thunderbird" cat=email platform=email easy=yes method=apt pkg=thunderbird desc="Email"
for _i in conky gum hamlib js8call wsjtx amrron-keys; do
  eval "$_i::install() { echo \"install $_i\" >> \"\$CALLS\"; : > \"\$MARK/$_i\"; }"
  eval "$_i::check() { [ -e \"\$MARK/$_i\" ]; }"
  eval "$_i::remove() { echo \"remove $_i\" >> \"\$CALLS\"; rm -f \"\$MARK/$_i\"; }"
done
unset _i
CAT
  STATE="$XDG_STATE_HOME/amrron/state.tsv"
  CONF="$XDG_CONFIG_HOME/amrron"
  UPG="$XDG_STATE_HOME/amrron/system-update"
  mkdir -p "${UPG%/*}"
  printf 'declined 1\n' > "$UPG"
  export XX_REBOOT_REQUIRED_FILE="$BATS_TEST_TMPDIR/reboot-required"
}

amrron() { "$REPO_ROOT/bin/dispatch" "$@"; }

have_user() {
  mkdir -p "$CONF"
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\nXX_NAME_OP=Pat\n' > "$CONF/user.conf"
}

installed() { # installed <id…>: already installed (state + check)
  local i
  mkdir -p "${STATE%/*}"
  for i in "$@"; do
    : > "$MARK/$i"
    printf '%s\tfloat\tapt\tok\t1\n' "$i" >> "$STATE"
  done
}

# ---------------------------------------------------------------- the real catalog

@test "catalog: the six removed apps are gone and nothing in the repo still names them" {
  load_libs
  cat_load "$REPO_ROOT/apps.sh"
  local id
  for id in vim speedtest onboard putty freedv minicom; do
    ! cat_get "$id" name 2>/dev/null || { echo "$id is still in the catalog"; false; }
  done
  run -1 grep -nE '(^|[^a-z-])(freedv|putty|minicom|onboard)([^a-z-]|$)' "$REPO_ROOT/apps.sh" "$REPO_ROOT/tests/integration/known-container-gaps.txt"
}

@test "catalog: exactly these thirteen apps are hidden" {
  load_libs
  cat_load "$REPO_ROOT/apps.sh"
  local got want
  got="$(cat_ids_where hidden yes | sort | tr '\n' ' ')"
  want="adb amrron-keys apksigner fail2ban gum hamlib jq keyd lynis meshcore-tools qrencode uad-ng ufw "
  [ "$got" = "$want" ]
}

@test "catalog: PythonProp is part of Easy Install; the PGP keys are not a menu choice" {
  load_libs
  cat_load "$REPO_ROOT/apps.sh"
  [ "$(cat_get pythonprop easy)" = yes ]
  cat_hidden amrron-keys
  ! cat_hidden pythonprop
}

@test "catalog: hidden only takes yes, and the FIELDS header explains it" {
  XX_CATALOG="$BATS_TEST_TMPDIR/bad.sh"
  printf 'catdesc utilities "u"\napp x name="X" cat=utilities platform=none easy=no hidden=no method=apt pkg=x desc="x"\n' > "$XX_CATALOG"
  load_libs
  cat_load "$XX_CATALOG"
  run cat_lint
  [ "$status" -ne 0 ]
  [[ "$output" == *"x: hidden 'no' is not valid. Use hidden=yes or leave it out."* ]]
  grep -qE '^#   hidden ' "$REPO_ROOT/apps.sh"
}

@test "catalog: Easy Install README list leaves hidden helpers out" {
  run grep -E '^- (jq|gum|Hamlib|ADB|Universal Android Debloater|MeshCore flashing tools|AmRRON PGP keys):' "$REPO_ROOT/README.md"
  [ "$status" -eq 1 ]
  grep -q '^- PythonProp:' "$REPO_ROOT/README.md"
}

# ---------------------------------------------------------------- menus

@test "menu: a hidden app is not offered in its category list, a visible one is" {
  load_libs
  xx_paths_init
  log_init
  cat_load "$XX_CATALOG"
  source "$REPO_ROOT/cmd/setup.sh"
  [ -z "$(_setup_cat_apps utilities)" ]
  [ "$(_setup_cat_apps digital | tr '\n' ' ')" = "js8call wsjtx " ]
  [ -z "$(_setup_cat_apps security)" ]
  [[ " $(_setup_cats | tr '\n' ' ') " != *" utilities "* ]]
  [[ " $(_setup_cats | tr '\n' ' ') " != *" security "* ]]
}

@test "setup --only for a hidden app by its id still works" {
  have_user
  installed conky gum amrron-keys
  run amrron setup --only hamlib --yes
  [ "$status" -eq 0 ]
  grep -qx 'install hamlib' "$CALLS"
}

# ---------------------------------------------------------------- results list

@test "results: a hidden dependency is installed but not listed or counted; the app that needed it is" {
  have_user
  installed conky gum amrron-keys
  run amrron setup --only js8call --yes
  [ "$status" -eq 0 ]
  grep -qx 'install hamlib' "$CALLS"
  [[ "$output" == *"✓ JS8Call — installed"* ]]
  [[ "$output" != *"Hamlib — installed"* ]]
  [[ "$output" == *"1 installed · 0 failed · 0 already current"* ]]
}

@test "results: a hidden app that fails is still shown, with its reason" {
  have_user
  installed conky gum amrron-keys
  cat >> "$XX_CATALOG" <<'CAT'
hamlib::install() { method_fail network "Could not download Hamlib. Check your internet connection, then retry."; }
CAT
  run amrron setup --only js8call --yes
  [ "$status" -eq 3 ]
  [[ "$output" == *"✗ Hamlib — Could not download Hamlib."* ]]
  [[ "$output" == *"✗ JS8Call"*"needs Hamlib, which failed"* ]]
  [[ "$output" == *"0 installed · 2 failed"* ]]
}

# ---------------------------------------------------------------- PGP keys

@test "keys: every run that installs anything also installs the AmRRON keys (--only, --easy, --category)" {
  have_user
  installed conky gum
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  grep -qx 'install amrron-keys' "$CALLS"
  [[ "$output" != *"PGP keys — "* ]]

  rm -f "$MARK/amrron-keys" "$STATE"
  installed conky gum
  : > "$CALLS"
  run amrron setup --category digital --yes
  [ "$status" -eq 0 ]
  grep -qx 'install amrron-keys' "$CALLS"

  rm -f "$MARK/amrron-keys" "$STATE"
  installed conky gum
  : > "$CALLS"
  export DPKG_STUB_INSTALLED="thunderbird"
  run amrron setup --easy --yes
  [ "$status" -eq 0 ]
  [ "$(grep -c '^install amrron-keys$' "$CALLS")" -eq 1 ]
}

@test "keys: already installed means they are not installed again" {
  have_user
  installed conky gum amrron-keys
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "install wsjtx" ]
}

@test "keys: a run with nothing to install does not add them" {
  have_user
  installed conky gum
  load_libs
  xx_paths_init
  log_init
  cat_load "$XX_CATALOG"
  source "$REPO_ROOT/cmd/setup.sh"
  run _setup_run
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
}

# ---------------------------------------------------------------- already on this computer

@test "preinstalled: an apt app whose packages are already here is not installed again" {
  have_user
  installed conky gum amrron-keys
  export DPKG_STUB_INSTALLED="thunderbird"
  run amrron setup --only thunderbird --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"✓ Thunderbird — already on this computer"* ]]
  [[ "$output" == *"0 installed · 0 failed · 0 already current · 1 already on this computer"* ]]
  run grep -E '^apt-get .*install' "$STUB_LOG"
  [ "$status" -eq 1 ]
  [ "$(awk -F'\t' '$1 == "thunderbird" { print $2 "/" $3 "/" $4 }' "$STATE")" = "float/apt/ok" ]
}

@test "preinstalled: LibreOffice's three programs installed (the real catalog row) -> already on this computer, no apt" {
  have_user
  installed conky gum amrron-keys
  {
    cat "$XX_CATALOG"
    awk '/^app libreoffice /{p=1} p{print} p&&!/\\$/{exit}' "$REPO_ROOT/apps.sh"
  } > "$BATS_TEST_TMPDIR/cat2.sh"
  export XX_CATALOG="$BATS_TEST_TMPDIR/cat2.sh"
  grep -q 'pkg="libreoffice-writer libreoffice-calc libreoffice-impress"' "$XX_CATALOG"
  export DPKG_STUB_INSTALLED="libreoffice-writer libreoffice-calc libreoffice-impress"
  run amrron setup --only libreoffice --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"✓ LibreOffice — already on this computer"* ]]
  run grep -E '^apt-get .*install' "$STUB_LOG"
  [ "$status" -eq 1 ]
}

@test "preinstalled: the second run says already current, not already on this computer" {
  have_user
  installed conky gum amrron-keys
  export DPKG_STUB_INSTALLED="thunderbird"
  run amrron setup --only thunderbird --yes
  [ "$status" -eq 0 ]
  run amrron setup --only thunderbird --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Thunderbird — already current"* ]]
  [[ "$output" != *"already on this computer"* ]]
}

@test "preinstalled: an apt app that is not on the computer is installed with apt as before" {
  have_user
  installed conky gum amrron-keys
  run amrron setup --only thunderbird --yes
  grep -qE '^apt-get .*install.* thunderbird' "$STUB_LOG"
  [[ "$output" != *"already on this computer"* ]]
}

@test "preinstalled: --reinstall still runs apt for an app that is already here" {
  have_user
  installed conky gum amrron-keys
  export DPKG_STUB_INSTALLED="thunderbird"
  run amrron setup --only thunderbird --yes --reinstall
  grep -qE '^apt-get .*install.* thunderbird' "$STUB_LOG"
  [[ "$output" != *"already on this computer"* ]]
}

@test "preinstalled: only a plain apt app counts (an app with its own install step is installed)" {
  have_user
  installed conky gum amrron-keys
  export DPKG_STUB_INSTALLED="wsjtx"
  run amrron setup --only wsjtx --yes
  grep -qx 'install wsjtx' "$CALLS"
  [[ "$output" == *"✓ WSJT-X — installed"* ]]
}

# ---------------------------------------------------------------- apps that left the catalog

@test "gone apps: rows for the removed ids trip nothing in setup, update or the menu" {
  have_user
  installed conky gum amrron-keys
  local id
  for id in vim speedtest onboard putty freedv minicom; do
    printf '%s\tfloat\tapt\tok\t1\n' "$id" >> "$STATE"
  done
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  grep -qx 'install wsjtx' "$CALLS"
  [[ "$output" != *"vim"* ]]
  run amrron setup --remove wsjtx --yes
  [ "$status" -eq 0 ]
  grep -qx 'remove wsjtx' "$CALLS"
  load_libs
  xx_paths_init
  log_init
  cat_load "$XX_CATALOG"
  source "$REPO_ROOT/cmd/update.sh"
  run _update_stale_ids
  [ "$status" -eq 0 ]
  [ -z "${output//[[:space:]]/}" ]
  menu_refresh
}

@test "gone apps: the real catalog's update check skips a removed app without failing" {
  load_libs
  xx_paths_init
  log_init
  load_libs
  cat_load "$REPO_ROOT/apps.sh"
  state_set vim float apt ok
  state_set freedv 2.4.1 appimage ok
  source "$REPO_ROOT/cmd/update.sh"
  run _update_stale_ids
  [ "$status" -eq 0 ]
  run _update_float_apps
  [ "$status" -eq 0 ]
}

# ---------------------------------------------------------------- helpers installed by their commands

@test "meshcore: a missing esptool is installed (meshcore-tools) after a yes, before flashing an ESP32" {
  load_libs
  xx_paths_init
  log_init
  source "$REPO_ROOT/cmd/meshcore.sh"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  local c
  for c in "$REPO_ROOT"/tests/stubs/*; do
    case "${c##*/}" in esptool|st-flash) ;; *) ln -sf "$c" "$BATS_TEST_TMPDIR/bin/" ;; esac
  done
  PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin"
  run_install() { printf 'run_install %s\n' "$*" >> "$STUB_LOG"; return 0; }
  MC_ASK=1
  run -0 _mc_ensure_tools esp32 < <(printf 'y\n')
  grep -qx 'run_install meshcore-tools' "$STUB_LOG"
  : > "$STUB_LOG"
  run -0 _mc_ensure_tools stm32 < <(printf 'y\n')
  grep -qx 'run_install meshcore-tools' "$STUB_LOG"
}

@test "meshcore: a no leaves the flashing tools alone and says how to get them; no tool needed for UF2 boards" {
  load_libs
  xx_paths_init
  log_init
  source "$REPO_ROOT/cmd/meshcore.sh"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  local c
  for c in "$REPO_ROOT"/tests/stubs/*; do
    case "${c##*/}" in esptool|st-flash) ;; *) ln -sf "$c" "$BATS_TEST_TMPDIR/bin/" ;; esac
  done
  PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin"
  run_install() { printf 'run_install %s\n' "$*" >> "$STUB_LOG"; return 0; }
  MC_ASK=1
  run -1 _mc_ensure_tools esp32 < <(printf 'n\n')
  [[ "$output" == *"setup --only meshcore-tools"* ]]
  run -0 _mc_ensure_tools nrf52 < /dev/null
  run -1 grep -q '^run_install' "$STUB_LOG"
}

@test "meshcore: with the tools already here nothing is installed" {
  load_libs
  xx_paths_init
  log_init
  source "$REPO_ROOT/cmd/meshcore.sh"
  run_install() { printf 'run_install %s\n' "$*" >> "$STUB_LOG"; return 0; }
  run -0 _mc_ensure_tools esp32 < /dev/null
  run -0 _mc_ensure_tools stm32 < /dev/null
  run -1 grep -q '^run_install' "$STUB_LOG"
}

@test "helpers: keyd is installed by 'keys --hyper on', adb tools and UAD-NG by 'android' step 1" {
  grep -q 'run_install keyd' "$REPO_ROOT/cmd/keys.sh"
  grep -q 'adb qrencode jq uad-ng' "$REPO_ROOT/cmd/android.sh"
  grep -q 'run_install meshcore-tools' "$REPO_ROOT/cmd/meshcore.sh"
  # hamlib is a dependency of the apps that are built against it
  load_libs
  cat_load "$REPO_ROOT/apps.sh"
  local id
  for id in fldigi flrig mercury; do
    [[ " $(cat_get "$id" deps) " == *" hamlib "* ]] || { echo "$id does not depend on hamlib"; false; }
  done
}
