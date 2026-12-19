#!/usr/bin/env bats
# amrron setup (cmd/setup.sh) and the one-line bootstrap (install.sh).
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
  unset XDG_SESSION_TYPE XX_CALL XX_GRID XX_NAME_OP XX_YES
  export CALLS="$BATS_TEST_TMPDIR/calls" MARK="$BATS_TEST_TMPDIR/mark"
  mkdir -p "$MARK"
  : > "$CALLS"
  export XX_LINT_PARTIAL=yes
  export XX_CATALOG="$BATS_TEST_TMPDIR/apps.sh"
  cat > "$XX_CATALOG" <<'CAT'
catdesc digital "Keyboard modes, like FT8 and JS8"
catdesc utilities "Helpers other apps need"
catdesc desktop "Desktop bits"
app conky name="Conky" cat=desktop platform=none easy=yes core=yes method=apt pkg=conky-all desc="Status panel"
app gum name="gum" cat=desktop platform=none easy=no core=yes method=apt pkg=gum desc="Nicer menus"
app hamlib name="Hamlib" cat=utilities platform=none easy=yes method=apt pkg=hamlib desc="Rig control"
app js8call name="JS8Call" cat=digital platform=hf-digital easy=yes method=apt pkg=js8call deps="hamlib" desc="JS8, keyboard chat"
app wsjtx name="WSJT-X" cat=digital platform=hf-digital easy=no method=apt pkg=wsjtx desc="FT8 contacts"
app fldigi name="fldigi" cat=digital platform=hf-digital easy=no method=apt pkg=fldigi deps="hamlib" desc="Keyboard modes"
for _i in conky gum hamlib js8call wsjtx fldigi; do
  eval "$_i::install() { echo \"install $_i\" >> \"\$CALLS\"; : > \"\$MARK/$_i\"; }"
  eval "$_i::check() { [ -e \"\$MARK/$_i\" ]; }"
  eval "$_i::remove() { echo \"remove $_i\" >> \"\$CALLS\"; rm -f \"\$MARK/$_i\"; }"
done
unset _i
# Any hardening call is recorded so tests can prove Easy Install never makes one.
harden_menu() { echo "harden_menu" >> "$CALLS"; }
harden_apply() { echo "harden_apply $*" >> "$CALLS"; }
harden_undo() { echo "harden_undo" >> "$CALLS"; }
CAT
  STATE="$XDG_STATE_HOME/amrron/state.tsv"
  CONF="$XDG_CONFIG_HOME/amrron"
  # The Linux Mint update offer: the earlier tests model a user who already said no,
  # so their scripted answers are not used up by it. The upgrade tests remove this.
  UPG="$XDG_STATE_HOME/amrron/system-update"
  mkdir -p "${UPG%/*}"
  printf 'declined 1\n' > "$UPG"
  export XX_REBOOT_REQUIRED_FILE="$BATS_TEST_TMPDIR/reboot-required"
}

amrron() { "$REPO_ROOT/bin/dispatch" "$@"; }

have_user() { # write a user.conf so the first-run identity step is skipped
  mkdir -p "$CONF"
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\nXX_NAME_OP=Pat\n' > "$CONF/user.conf"
}

installed() { # installed <id…>: mark as already installed (state + check)
  local i
  mkdir -p "${STATE%/*}"
  for i in "$@"; do
    : > "$MARK/$i"
    printf '%s\tfloat\tapt\tok\t1\n' "$i" >> "$STATE"
  done
}

# ---------------------------------------------------------------- flags

@test "setup --only js8call --yes installs exactly hamlib then js8call" {
  have_user
  installed conky gum
  run amrron setup --only js8call --yes
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "$(printf 'install hamlib\ninstall js8call')" ]
  [[ "$output" == *"✓ JS8Call — installed"* ]]
}

@test "setup --easy --yes installs every easy and core id, gum first, never hardens" {
  have_user
  run amrron setup --easy --yes
  [ "$status" -eq 0 ]
  [ "$(head -n 1 "$CALLS")" = "install gum" ]
  for i in gum conky hamlib js8call; do grep -qx "install $i" "$CALLS"; done
  run grep -c '^install ' "$CALLS"
  [ "$output" -eq 4 ]
  run grep -q harden "$CALLS"
  [ "$status" -ne 0 ]
  run grep -q 'ufw' "$STUB_LOG"
  [ "$status" -ne 0 ]
}

@test "setup --easy --yes skips the VARA and radio offers and says what to run next" {
  have_user
  run amrron setup --easy --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"amrron vara"* ]]
  [[ "$output" == *"Next: run 'amrron radio' to connect your radio"* ]]
}

@test "setup: Next points at doctor once radio.conf exists" {
  have_user
  installed conky gum
  : > "$CONF/radio.conf"
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"Next: run 'amrron doctor'"* ]]
}

@test "setup: core apps are installed before the ones asked for, gum first" {
  have_user
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "$(printf 'install gum\ninstall conky\ninstall wsjtx')" ]
}

@test "nocall: first run under --yes without identity saves NOCALL and a blank grid, with the listen-only note" {
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  grep -qx 'XX_CALL=NOCALL' "$CONF/user.conf"
  grep -qx 'XX_GRID=' "$CONF/user.conf"
  [[ "$output" == *"No callsign set: the radio apps are set up to listen only. Don't transmit until you have a license and have run: amrron user --edit"* ]]
  grep -q 'install wsjtx' "$CALLS"
}

@test "nocall: XX_CALL=nocall under --yes is saved as NOCALL" {
  XX_CALL=nocall XX_GRID=cn87 run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  grep -qx 'XX_CALL=NOCALL' "$CONF/user.conf"
  grep -qx 'XX_GRID=CN87' "$CONF/user.conf"
}

@test "nocall: an invalid XX_GRID under --yes is still refused" {
  XX_CALL=KD7ABC XX_GRID=ZZ99 run amrron setup --only wsjtx --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"amrron user --edit"* ]]
  [ ! -s "$CALLS" ]
}

@test "nocall: interactive first run accepts a blank callsign and grid, skips the Winlink password" {
  installed conky gum
  run amrron setup <<< "$(printf '\n\nPat\nq\n')"
  [ "$status" -eq 0 ]
  grep -qx 'XX_CALL=NOCALL' "$CONF/user.conf"
  grep -qx 'XX_GRID=' "$CONF/user.conf"
  grep -qx 'XX_NAME_OP=Pat' "$CONF/user.conf"
  [[ "$output" == *"leave blank if you don't have one yet"* ]]
  [[ "$output" != *"Winlink password"* ]]
  [[ "$output" == *"No callsign set: the radio apps are set up to listen only"* ]]
}

@test "nocall: a saved NOCALL counts as set up: not asked again, the note is shown" {
  installed conky gum
  mkdir -p "$CONF"
  printf 'XX_CALL=NOCALL\nXX_GRID=\nXX_NAME_OP=Pat\n' > "$CONF/user.conf"
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  [[ "$output" != *"Callsign ("* ]]
  [ "$(grep -c 'No callsign set' <<< "$output")" -eq 1 ]
  grep -qx 'XX_CALL=NOCALL' "$CONF/user.conf"
}

@test "setup: first run under --yes saves identity from XX_CALL/XX_GRID" {
  XX_CALL=kd7abc XX_GRID=cn87up run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  grep -qx 'XX_CALL=KD7ABC' "$CONF/user.conf"
  grep -qx 'XX_GRID=CN87up' "$CONF/user.conf"
}

@test "setup: an invalid XX_CALL under --yes is refused" {
  XX_CALL='not a call' XX_GRID=CN87 run amrron setup --easy --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"amrron user --edit"* ]]
  [ ! -s "$CALLS" ]
}

@test "setup: unknown --only id exits 2 and lists the valid ids" {
  have_user
  run amrron setup --only js8call,nope --yes
  [ "$status" -eq 2 ]
  [[ "$output" == *"nope"* ]]
  [[ "$output" == *"wsjtx"* ]]
  [[ "$output" == *"fldigi"* ]]
  [ ! -s "$CALLS" ]
}

@test "setup: unknown --category exits 2 and lists the categories" {
  have_user
  run amrron setup --category nope --yes
  [ "$status" -eq 2 ]
  [[ "$output" == *"digital"* ]]
  [[ "$output" == *"utilities"* ]]
}

@test "setup: unknown --remove id exits 2" {
  have_user
  run amrron setup --remove nope --yes
  [ "$status" -eq 2 ]
  [[ "$output" == *"wsjtx"* ]]
}

@test "setup: two actions at once is a usage error" {
  run amrron setup --easy --only wsjtx --yes
  [ "$status" -eq 2 ]
}

@test "setup --yes with no action asks for one" {
  have_user
  run amrron setup --yes
  [ "$status" -eq 2 ]
  [[ "$output" == *"--easy"* ]]
  [ ! -s "$CALLS" ]
}

@test "setup --category digital --yes installs every app in it" {
  have_user
  installed conky gum
  run amrron setup --category digital --yes
  [ "$status" -eq 0 ]
  for i in hamlib js8call wsjtx fldigi; do grep -qx "install $i" "$CALLS"; done
}

@test "setup --remove wsjtx --yes removes it and forgets its state" {
  have_user
  installed conky gum wsjtx
  run amrron setup --remove wsjtx --yes
  [ "$status" -eq 0 ]
  grep -qx 'remove wsjtx' "$CALLS"
  run grep -q '^wsjtx	' "$STATE"
  [ "$status" -ne 0 ]
  grep -q '^conky	' "$STATE"
}

@test "setup --remove refuses an app another installed app needs" {
  have_user
  installed conky gum hamlib fldigi
  run amrron setup --remove hamlib --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"fldigi"* ]]
  run grep -q 'remove' "$CALLS"
  [ "$status" -ne 0 ]
}

@test "setup --remove refuses a core app" {
  have_user
  installed conky gum
  run amrron setup --remove conky --yes
  [ "$status" -ne 0 ]
  [ ! -s "$CALLS" ]
}

@test "setup: a failed install exits 3 with the retry line" {
  have_user
  installed conky gum
  cat >> "$XX_CATALOG" <<'CAT'
wsjtx::install() { method_fail network "no net"; }
CAT
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 3 ]
  [[ "$output" == *"Retry: amrron setup --only wsjtx"* ]]
}

@test "setup: latest.log points at this run's log" {
  have_user
  installed conky gum
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  [ -L "$XDG_STATE_HOME/amrron/logs/latest.log" ]
  grep -q 'wsjtx begin' "$XDG_STATE_HOME/amrron/logs/latest.log"
}

@test "minor4: setup --force continues on an unsupported OS but does not reinstall current apps" {
  have_user
  installed conky gum wsjtx
  printf 'VERSION_CODENAME=jammy\n' > "$XX_OS_RELEASE"
  run amrron setup --only wsjtx --yes
  [ "$status" -ne 0 ]
  [ ! -s "$CALLS" ]
  run amrron setup --only wsjtx --yes --force
  [ "$status" -eq 0 ]
  [[ "$output" == *"--force"* ]]
  [[ "$output" == *"WSJT-X — already current"* ]]
  [ ! -s "$CALLS" ]
}

@test "minor4: setup --reinstall reinstalls current apps (and does not excuse the OS check)" {
  have_user
  installed conky gum wsjtx
  run amrron setup --only wsjtx --yes --reinstall
  [ "$status" -eq 0 ]
  grep -qx 'install wsjtx' "$CALLS"
  printf 'VERSION_CODENAME=jammy\n' > "$XX_OS_RELEASE"
  : > "$CALLS"
  run amrron setup --only wsjtx --yes --reinstall
  [ "$status" -ne 0 ]
  [ ! -s "$CALLS" ]
  run amrron setup --help
  [[ "$output" == *"--reinstall"* ]]
}

@test "setup: a failed preflight stops before anything is installed" {
  have_user
  export XX_DF_GB=3
  run amrron setup --only wsjtx --yes
  [ "$status" -ne 0 ]
  [ ! -s "$CALLS" ]
}

# ---------------------------------------------------------------- interactive

@test "setup menu: q at the main menu exits 0 after installing the core apps" {
  have_user
  run amrron setup <<< "q"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Easy Install (Recommended)"* ]]
  [[ "$output" == *"Harden this system"* ]]
  [ "$(cat "$CALLS")" = "$(printf 'install gum\ninstall conky')" ]
}

@test "setup menu: Exit item exits 0" {
  have_user
  installed conky gum
  run amrron setup <<< "7"
  [ "$status" -eq 0 ]
}

@test "setup menu: Easy Install offers VARA and the radio, declining both is fine" {
  have_user
  installed conky gum
  run amrron setup <<< "$(printf '1\nn\nn\nq\n')"
  [ "$status" -eq 0 ]
  grep -qx 'install js8call' "$CALLS"
  [[ "$output" == *"VARA"* ]]
  [[ "$output" == *"amrron radio"* ]]
  run grep -q harden "$CALLS"
  [ "$status" -ne 0 ]
}

@test "setup menu: Harden calls harden_menu" {
  have_user
  installed conky gum
  run amrron setup <<< "$(printf '4\nq\n')"
  [ "$status" -eq 0 ]
  grep -qx 'harden_menu' "$CALLS"
}

@test "setup menu: categories show their description; picked apps install" {
  have_user
  installed conky gum
  # main: 2 (pick) / categories: 1 (Digital) / apps: 2 (WSJT-X) / main: q
  run amrron setup <<< "$(printf '2\n1\n2\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Digital modes — Keyboard modes, like FT8 and JS8"* ]]
  [ "$(cat "$CALLS")" = "install wsjtx" ]
}

@test "setup menu: installed apps are preselected; unselecting one removes it after a confirm" {
  have_user
  installed conky gum wsjtx
  # main 2 / cat 1 / apps: 1 (JS8Call only, WSJT-X dropped) / confirm y / main q
  run amrron setup <<< "$(printf '2\n1\n1\ny\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"[x] WSJT-X"* ]]
  [[ "$output" == *"WSJT-X"*"removed"* ]]
  grep -qx 'remove wsjtx' "$CALLS"
  grep -qx 'install js8call' "$CALLS"
}

@test "setup menu: declining the remove confirm keeps the app" {
  have_user
  installed conky gum wsjtx
  run amrron setup <<< "$(printf '2\n1\n1\nn\nq\n')"
  [ "$status" -eq 0 ]
  run grep -q 'remove' "$CALLS"
  [ "$status" -ne 0 ]
  grep -q '^wsjtx	' "$STATE"
}

@test "setup menu: Esc (q) in the category list returns to the main menu" {
  have_user
  installed conky gum
  run amrron setup <<< "$(printf '2\nq\nq\n')"
  [ "$status" -eq 0 ]
  [ ! -s "$CALLS" ]
  [ "$(grep -c 'What would you like to do' <<< "$output")" -eq 2 ]
}

@test "setup: interactive first run asks for identity and saves it" {
  installed conky gum
  run amrron setup <<< "$(printf 'kd7abc\ncn87\nPat Smith\n\nq\n')"
  [ "$status" -eq 0 ]
  grep -qx 'XX_CALL=KD7ABC' "$CONF/user.conf"
  grep -qx 'XX_NAME_OP=Pat Smith' "$CONF/user.conf"
  [[ "$output" != *"GPS"* ]]
}

@test "setup: a u-blox GPS (vendor 1546) gets the grid --gps offer" {
  installed conky gum
  export LSUSB_STUB_OUT="Bus 001 Device 004: ID 1546:01a8 U-Blox AG [u-blox 8]"
  run amrron setup <<< "$(printf 'n\nkd7abc\ncn87\nPat Smith\n\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Read your grid square from the GPS now"* ]]
  [[ "$output" == *"amrron grid --gps"* ]]
  grep -q '^lsusb' "$STUB_LOG"
}

@test "setup: cancelling the identity questions saves nothing and exits non-zero" {
  installed conky gum
  run amrron setup < /dev/null
  [ "$status" -ne 0 ]
  [ ! -e "$CONF/user.conf" ]
  [[ "$output" == *"amrron setup"* ]]
}

# ---------------------------------------------------------------- dispatch / cmds

@test "every cmd/*.sh has a '# summary:' line 2" {
  local f
  for f in "$REPO_ROOT"/cmd/*.sh; do
    sed -n 2p "$f" | grep -q '^# summary: ..*' || { echo "missing summary: $f"; return 1; }
  done
}

@test "amrron with no arguments lists setup" {
  run amrron
  [[ "$output" == *"amrron setup "*"Install radio apps"* ]]
}

# ---------------------------------------------------------------- install.sh

load_install() { # source install.sh's functions without running main
  # shellcheck source=/dev/null
  source <(sed '$d' "$REPO_ROOT/install.sh")
}

@test "install.sh ends with a main \"\$@\" line" {
  [ "$(tail -n 1 "$REPO_ROOT/install.sh")" = 'main "$@"' ]
}

@test "install.sh brand matches lib/brand.sh" {
  local n p
  n="$(sed -n 's/^export XX_NAME="\(.*\)"/\1/p' "$REPO_ROOT/lib/brand.sh")"
  p="$(sed -n 's/^export XX_PREFIX="\(.*\)"/\1/p' "$REPO_ROOT/lib/brand.sh")"
  grep -qx "XX_NAME=\"$n\"" "$REPO_ROOT/install.sh"
  grep -qx "XX_PREFIX=\"$p\"" "$REPO_ROOT/install.sh"
}

@test "install.sh OS check behaves exactly like os_is_supported" {
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  load_install
  local c u a b
  for u in "" 1; do
    for c in wilma xia zara zena noble jammy; do
      printf 'VERSION_CODENAME=%s\n' "$c" > "$XX_OS_RELEASE"
      a=0; b=0
      XX_ALLOW_UBUNTU="$u" os_is_supported || a=1
      XX_ALLOW_UBUNTU="$u" _install_os_ok || b=1
      [ "$a" = "$b" ] || { echo "mismatch for $c (XX_ALLOW_UBUNTU=$u): core=$a install=$b"; return 1; }
    done
  done
  rm -f "$XX_OS_RELEASE"
  a=0; b=0
  os_is_supported || a=1
  _install_os_ok || b=1
  [ "$a" = "$b" ]
}

# make_fixture_repo <tags…>: a git repo holding this project's bin/ lib/ cmd/ apps.sh.
make_fixture_repo() {
  FIX="$BATS_TEST_TMPDIR/fixture-repo"
  mkdir -p "$FIX"
  cp -R "$REPO_ROOT/bin" "$REPO_ROOT/lib" "$REPO_ROOT/cmd" "$FIX/"
  git -C "$FIX" init -q -b main
  git -C "$FIX" -c user.email=t@example.org -c user.name=t add -A
  git -C "$FIX" -c user.email=t@example.org -c user.name=t commit -q -m one
  local t
  for t in "$@"; do git -C "$FIX" tag "$t"; done
  export XX_REPO_URL="file://$FIX" XX_INSTALL_ALLOW_FILE=1
  SRC="$XDG_DATA_HOME/amrron/src"
}

@test "install.sh refuses to run as root" {
  ID_STUB_UID=0 run bash "$REPO_ROOT/install.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"root"* ]]
}

@test "install.sh refuses an unsupported OS unless --force" {
  make_fixture_repo v0.1.0
  printf 'VERSION_CODENAME=jammy\n' > "$XX_OS_RELEASE"
  run bash "$REPO_ROOT/install.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Linux Mint 22"* ]]
  [ ! -e "$SRC" ]
}

@test "install.sh defaults to the project's https address on GitHub" {
  grep -qx '_INSTALL_REPO_URL="https://github.com/sawyers-app/mint.git"' "$REPO_ROOT/install.sh"
  grep -q 'raw.githubusercontent.com/sawyers-app/mint/main/install.sh' "$REPO_ROOT/README.md"
  run -1 grep -rn 'OWNER/REPO' "$REPO_ROOT/install.sh" "$REPO_ROOT/README.md" "$REPO_ROOT/CONTRIBUTING.md"
}

@test "install.sh refuses a non-https address" {
  XX_REPO_URL="http://example.org/x.git" run bash "$REPO_ROOT/install.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"https"* ]]
  XX_REPO_URL="file:///tmp/x" run bash "$REPO_ROOT/install.sh"
  [ "$status" -ne 0 ]
}

@test "install.sh clones, checks out the newest release tag, links the launcher and runs setup" {
  make_fixture_repo v0.2.0 v0.10.0 v0.9.1 v1.0.0-rc1
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -eq 0 ]
  [ "$(git -C "$SRC" describe --tags --exact-match HEAD)" = v0.10.0 ]
  [ -L "$HOME/.local/bin/amrron" ]
  [ "$(readlink -f "$HOME/.local/bin/amrron")" = "$(readlink -f "$SRC/bin/dispatch")" ]
  [[ "$output" == *"Usage: amrron setup"* ]]
  # The launcher resolves every command.
  run "$HOME/.local/bin/amrron" help
  [ "$status" -eq 0 ]
  local f name
  for f in "$REPO_ROOT"/cmd/*.sh; do
    name="${f##*/}"; name="${name%.sh}"
    [[ "$output" == *"amrron $name "* ]] || { echo "launcher does not list $name"; return 1; }
    [ -f "$SRC/cmd/$name.sh" ]
  done
}

@test "install.sh adds ~/.local/bin to PATH in .bashrc exactly once" {
  make_fixture_repo v0.1.0
  PATH="${PATH//$HOME\/.local\/bin:/}"
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -eq 0 ]
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -eq 0 ]
  [ "$(grep -c 'amrron installer' "$HOME/.bashrc")" -eq 1 ]
}

@test "install.sh leaves .bashrc alone when ~/.local/bin is already on PATH" {
  make_fixture_repo v0.1.0
  touch "$HOME/.bashrc"
  PATH="$HOME/.local/bin:$PATH" run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -eq 0 ]
  run grep -q 'amrron installer' "$HOME/.bashrc"
  [ "$status" -ne 0 ]
}

@test "install.sh with no release tags uses main and warns" {
  make_fixture_repo
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"main"* ]]
  [[ "$output" == *"Warning"* ]]
}

@test "install.sh re-run updates an existing checkout to the new tag" {
  make_fixture_repo v0.1.0
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -eq 0 ]
  echo "# new" >> "$FIX/lib/brand.sh"
  git -C "$FIX" -c user.email=t@example.org -c user.name=t commit -q -am two
  git -C "$FIX" tag v0.2.0
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -eq 0 ]
  [ "$(git -C "$SRC" describe --tags --exact-match HEAD)" = v0.2.0 ]
}

@test "install.sh refuses to update a checkout with local changes" {
  make_fixture_repo v0.1.0
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -eq 0 ]
  echo "# mine" >> "$SRC/lib/brand.sh"
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -ne 0 ]
  [[ "$output" == *"changes"* ]]
}

@test "install.sh installs git with apt only when it is missing" {
  load_install
  command() { if [ "$1" = -v ] && [ "$2" = git ]; then return 1; fi; builtin command "$@"; }
  run _install_ensure_git
  [ "$status" -eq 0 ]
  grep -q '^sudo apt-get install -y git' "$STUB_LOG"
  unset -f command
  : > "$STUB_LOG"
  run _install_ensure_git
  [ "$status" -eq 0 ]
  run grep -q 'apt-get' "$STUB_LOG"
  [ "$status" -ne 0 ]
}

@test "setup --remove of an app we never installed changes nothing and asks nothing" {
  have_user
  installed conky gum
  run amrron setup --remove wsjtx < /dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"nothing to remove"* ]]
  [[ "$output" != *"REMOVED"* ]]
  [ ! -s "$CALLS" ]
}

# ---------------------------------------------------------------- fix round 1

no_gps_tools() { # a PATH whose stubs have no gpspipe (the image has no real one)
  mkdir -p "$BATS_TEST_TMPDIR/stubs"
  cp -R "$REPO_ROOT/tests/stubs/." "$BATS_TEST_TMPDIR/stubs/"
  rm -f "$BATS_TEST_TMPDIR/stubs/gpspipe"
  PATH="$BATS_TEST_TMPDIR/stubs:${PATH//$REPO_ROOT\/tests\/stubs:/}"
}

@test "fix1: u-blox GPS without gpsd tools gets a one-line hint, not the offer" {
  installed conky gum
  no_gps_tools
  printf 'app gps name="GPS tools" cat=utilities platform=none easy=no method=apt pkg=gpsd desc="GPS"\n' >> "$XX_CATALOG"
  export LSUSB_STUB_OUT="Bus 001 Device 004: ID 1546:01a8 U-Blox AG [u-blox 8]"
  run amrron setup <<< "$(printf 'kd7abc\ncn87\nPat Smith\n\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Later: amrron setup --only gps, then amrron grid --gps"* ]]
  [[ "$output" != *"Read your grid square from the GPS now"* ]]
  grep -qx 'XX_CALL=KD7ABC' "$CONF/user.conf"
}

@test "fix1: GPS offer accepted fills the grid from the GPS" {
  installed conky gum
  export LSUSB_STUB_OUT="Bus 001 Device 004: ID 1546:01a8 U-Blox AG [u-blox 8]"
  export GPSPIPE_STUB_OUT='{"class":"TPV","lat":47.6,"lon":-122.3}'
  # offer: y / save grid: y / callsign / grid: Enter keeps the GPS one / name / menu q
  run amrron setup <<< "$(printf 'y\ny\nkd7abc\n\nPat Smith\n\nq\n')"
  [ "$status" -eq 0 ]
  grep -q '^gpspipe' "$STUB_LOG"
  grep -qx 'XX_GRID=CN87uo' "$CONF/user.conf"   # 47.6 N, 122.3 W
  grep -qx 'XX_CALL=KD7ABC' "$CONF/user.conf"
}

@test "fix1: cancelling after the GPS saved a grid removes the user.conf this run made" {
  installed conky gum
  export LSUSB_STUB_OUT="Bus 001 Device 004: ID 1546:01a8 U-Blox AG [u-blox 8]"
  export GPSPIPE_STUB_OUT='{"class":"TPV","lat":47.6,"lon":-122.3}'
  run amrron setup <<< "$(printf 'y\ny\n')"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Nothing was saved"* ]]
  [ ! -e "$CONF/user.conf" ]
}

@test "fix1: a user.conf without a valid callsign still gets the identity questions" {
  installed conky gum
  mkdir -p "$CONF"
  printf 'XX_GRID=CN87\n' > "$CONF/user.conf"
  run amrron setup <<< "$(printf 'kd7abc\n\nPat\n\nq\n')"
  [ "$status" -eq 0 ]
  grep -qx 'XX_CALL=KD7ABC' "$CONF/user.conf"
  grep -qx 'XX_GRID=CN87' "$CONF/user.conf"
}

@test "fix1: cancelling keeps a user.conf that existed before this run" {
  installed conky gum
  mkdir -p "$CONF"
  printf 'XX_GRID=CN87\n' > "$CONF/user.conf"
  run amrron setup < /dev/null
  [ "$status" -ne 0 ]
  grep -qx 'XX_GRID=CN87' "$CONF/user.conf"
}

@test "fix2: state_ids lists ids by status" {
  source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/state.sh"
  xx_paths_init
  state_set a 1 apt ok; state_set b 1 apt failed:network; state_set c 1 apt ok
  [ "$(state_ids ok | tr '\n' ' ')" = "a c " ]
  [ "$(state_ids failed:network)" = b ]
}

@test "fix2: setup no longer calls private runner helpers" {
  run grep -n '_runner_' "$REPO_ROOT/cmd/setup.sh"
  [ "$status" -ne 0 ]
}

@test "fix3: a removal whose state update fails is not shown as removed" {
  have_user
  installed conky gum wsjtx
  mkdir -p "${STATE%/*}/logs"   # the log folder must stay writable
  chmod 555 "${STATE%/*}"
  run amrron setup --remove wsjtx --yes
  chmod 755 "${STATE%/*}"
  [ "$status" -eq 3 ]
  [[ "$output" != *"✓ WSJT-X — removed"* ]]
  [[ "$output" == *"WSJT-X"* ]]
}

@test "fix4: pick flow refuses a needed app before asking, and keeps it" {
  have_user
  installed conky gum hamlib fldigi
  # main 2 / categories: 2 (Utilities) / apps: none ticked (q would cancel, so 'Enter' keeps; use a space) / main q
  run amrron setup <<< "$(printf '2\n2\n \nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"needed by fldigi"* ]]
  [[ "$output" != *"REMOVED"* ]]
  run grep -q remove "$CALLS"
  [ "$status" -ne 0 ]
  grep -q '^hamlib	' "$STATE"
}

@test "fix5: after a failure the Next line says to fix the failed apps first" {
  have_user
  installed conky gum
  cat >> "$XX_CATALOG" <<'CAT'
wsjtx::install() { method_fail network "no net"; }
CAT
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 3 ]
  [[ "$output" == *"Next: fix the failed apps first (see the Retry lines above)"* ]]
  [[ "$output" != *"Next: run 'amrron radio'"* ]]
}

@test "fix7: ticking nothing says so (not 'already installed')" {
  have_user
  installed conky gum
  run amrron setup <<< "$(printf '2\n1\n \nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Nothing was ticked"* ]]
  [[ "$output" != *"already installed"* ]]
}

@test "fix7: every category has a display name" {
  source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/catalog.sh"
  source "$REPO_ROOT/cmd/setup.sh"
  XX_REPO_DIR="$REPO_ROOT" cat_load "$REPO_ROOT/apps.sh"
  local c
  for c in $CAT_VALID_CATS "${!CAT_DESC[@]}"; do
    [ -n "${_SETUP_CAT_NAMES[$c]:-}" ] || { echo "no display name for $c"; return 1; }
  done
}

@test "fix6: install.sh --force continues on an unsupported OS with a warning" {
  make_fixture_repo v0.1.0
  printf 'VERSION_CODENAME=jammy\n' > "$XX_OS_RELEASE"
  run bash "$REPO_ROOT/install.sh" --help --force
  [ "$status" -eq 0 ]
  [[ "$output" == *"Warning"*"--force"* ]]
  [ -L "$HOME/.local/bin/amrron" ]
}

@test "fix6: install.sh refuses a non-amd64 computer" {
  make_fixture_repo v0.1.0
  UNAME_STUB_M=aarch64 run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -ne 0 ]
  [[ "$output" == *"64-bit"* ]]
  [ ! -e "$SRC" ]
}

@test "fix6: install.sh arch check behaves exactly like arch_is_amd64" {
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  load_install
  local m a b
  for m in x86_64 amd64 aarch64 armv7l i686; do
    a=0; b=0
    UNAME_STUB_M="$m" arch_is_amd64 || a=1
    UNAME_STUB_M="$m" _install_arch_ok || b=1
    [ "$a" = "$b" ] || { echo "mismatch for $m"; return 1; }
  done
}

@test "fix6: install.sh never lets git ask for a password" {
  grep -q '^export GIT_TERMINAL_PROMPT=0' "$REPO_ROOT/install.sh"
}

@test "fix6: install.sh re-run refuses a checkout from a different address" {
  make_fixture_repo v0.1.0
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -eq 0 ]
  git -C "$SRC" remote set-url origin "file://$BATS_TEST_TMPDIR/elsewhere"
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -ne 0 ]
  [[ "$output" == *"downloaded from"* ]]
  [[ "$output" == *"move the folder away"* ]]
}

@test "fix6: install.sh dirty-checkout message says to move the folder away" {
  make_fixture_repo v0.1.0
  run bash "$REPO_ROOT/install.sh" --help
  echo "# mine" >> "$SRC/lib/brand.sh"
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -ne 0 ]
  [[ "$output" == *"move the folder away and run this again"* ]]
}

# ---------------------------------------------------------------- final review fixes (part B)

@test "I1: every installing run writes the app settings afterwards (template_render_all)" {
  have_user
  installed conky gum
  printf 'template_render_all() { echo render >> "$CALLS"; }\n' >> "$XX_CATALOG"
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "$(printf 'install wsjtx\nrender')" ]
}

@test "I1: settings that cannot be written are a note with a retry line, not a failure" {
  have_user
  installed conky gum
  printf 'template_render_all() { echo render >> "$CALLS"; return 1; }\n' >> "$XX_CATALOG"
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  grep -qx render "$CALLS"
  [[ "$output" == *"settings"*"amrron user --edit"* ]]
}

@test "I2: first run offers an optional hidden Winlink password; Enter skips it" {
  installed conky gum
  run amrron setup <<< "$(printf 'kd7abc\ncn87\nPat Smith\n\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Winlink password"* ]]
  [[ "$output" == *"amrron user --set-winlink-password"* ]]
  run grep -q '^winlink=' "$CONF/secrets.conf"
  [ "$status" -ne 0 ]
}

@test "I2: a typed Winlink password is saved as a secret and never logged or shown" {
  installed conky gum
  run amrron setup <<< "$(printf 'kd7abc\ncn87\nPat Smith\ns3cretPW\nq\n')"
  [ "$status" -eq 0 ]
  grep -qx 'winlink=s3cretPW' "$CONF/secrets.conf"
  [ "$(stat -c %a "$CONF/secrets.conf")" = 600 ]
  [[ "$output" != *s3cretPW* ]]
  run grep -rq s3cretPW "$XDG_STATE_HOME/amrron"
  [ "$status" -ne 0 ]
}

@test "I2: --yes never asks for the Winlink password" {
  installed conky gum
  XX_CALL=KD7ABC XX_GRID=CN87 run amrron setup --only wsjtx --yes < /dev/null
  [ "$status" -eq 0 ]
  [[ "$output" != *"Winlink password"* ]]
}

# (f) AmRRONNet beside the Winlink password: the real 'amrron user --set-amrronnet' flow
# (reticulum_set_amrronnet from apps.sh). XX_STDIN_TTY=1 stands in for a keyboard.
# The values here are made up (never AmRRONNet's real ones).
amrronnet_flow() {
  { sed -n '/^reticulum_set_amrronnet() {/,/^}/p' "$REPO_ROOT/apps.sh"
    printf '_rns_cfg() { echo "%s/no-reticulum/config"; }\n' "$BATS_TEST_TMPDIR"
  } >> "$XX_CATALOG"
}

@test "(f): first run at a keyboard offers AmRRONNet after the Winlink password; values are saved, never shown" {
  installed conky gum
  amrronnet_flow
  XX_STDIN_TTY=1 run amrron setup <<< "$(printf 'kd7abc\ncn87\nPat Smith\n\nFakeNetXYZ\nFakePassWordXYZ1\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Winlink password"*"AmRRONNet network name"* ]]
  [[ "$output" == *"Saved the AmRRONNet network name and passphrase."* ]]
  grep -qx 'amrronnet_name=FakeNetXYZ' "$CONF/secrets.conf"
  grep -qx 'amrronnet_pass=FakePassWordXYZ1' "$CONF/secrets.conf"
  [[ "$output" != *FakeNetXYZ* ]]
  [[ "$output" != *FakePassWordXYZ1* ]]
  run grep -rqE 'FakeNetXYZ|FakePassWordXYZ1' "$XDG_STATE_HOME/amrron"
  [ "$status" -ne 0 ]
}

@test "(f): Enter skips AmRRONNet and says how to add it later" {
  installed conky gum
  amrronnet_flow
  XX_STDIN_TTY=1 run amrron setup <<< "$(printf 'kd7abc\ncn87\nPat Smith\n\n\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"AmRRONNet network name"* ]]
  [[ "$output" == *"amrron user --set-amrronnet"* ]]
  run grep -q '^amrronnet_' "$CONF/secrets.conf"
  [ "$status" -ne 0 ]
}

@test "(f): without a keyboard (piped input) AmRRONNet is not asked; a note says how to add it" {
  installed conky gum
  amrronnet_flow
  run amrron setup <<< "$(printf 'kd7abc\ncn87\nPat Smith\n\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" != *"AmRRONNet network name"* ]]
  [[ "$output" == *"amrron user --set-amrronnet"* ]]
  run grep -q '^amrronnet_' "$CONF/secrets.conf"
  [ "$status" -ne 0 ]
}

@test "(f): --yes never asks for AmRRONNet" {
  installed conky gum
  amrronnet_flow
  XX_STDIN_TTY=1 XX_CALL=KD7ABC XX_GRID=CN87 run amrron setup --only wsjtx --yes < /dev/null
  [ "$status" -eq 0 ]
  [[ "$output" != *"AmRRONNet network name"* ]]
}

@test "(f): AmRRONNet already stored: not asked again" {
  installed conky gum
  amrronnet_flow
  mkdir -p "$CONF"
  printf 'amrronnet_name=FakeNetXYZ\namrronnet_pass=FakePassWordXYZ1\n' > "$CONF/secrets.conf"
  chmod 600 "$CONF/secrets.conf"
  XX_STDIN_TTY=1 run amrron setup <<< "$(printf 'kd7abc\ncn87\nPat Smith\n\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" != *"AmRRONNet network name"* ]]
}

@test "(f): no AmRRONNet flow in the app list (old apps.sh): nothing is asked, setup goes on" {
  installed conky gum
  XX_STDIN_TTY=1 run amrron setup <<< "$(printf 'kd7abc\ncn87\nPat Smith\n\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" != *"AmRRONNet"* ]]
}

@test "C2: a removal that is refused shows why, the fix, and the method's notes" {
  have_user
  installed conky gum wsjtx
  cat >> "$XX_CATALOG" <<'CAT'
wsjtx::remove() {
  ui_note "WSJT-X: wsjtx-data — these were already on your system, so they were left alone."
  method_fail dependency "Removing WSJT-X would also remove other software that needs it: other-app. Nothing was removed. Fix: keep WSJT-X."
}
CAT
  run amrron setup --remove wsjtx --yes
  [ "$status" -eq 3 ]
  [[ "$output" == *"other-app"* ]]
  [[ "$output" == *"Fix: keep WSJT-X."* ]]
  [[ "$output" == *"left alone"* ]]
  grep -q '^wsjtx	' "$STATE"
}

@test "minor1: setup --remove skips the internet and disk-space checks" {
  have_user
  installed conky gum wsjtx
  CURL_STUB_RC=6 XX_DF_GB=3 run amrron setup --remove wsjtx --yes
  [ "$status" -eq 0 ]
  grep -qx 'remove wsjtx' "$CALLS"
  run grep -q '^curl' "$STUB_LOG"
  [ "$status" -ne 0 ]
}

_probe_repo() { # _probe_repo <cmd_main body>: a repo copy with cmd/probe.sh
  r="$BATS_TEST_TMPDIR/repo"
  rm -rf "$r"
  mkdir -p "$r/bin" "$r/cmd"
  for e in "$REPO_ROOT"/*; do
    case "${e##*/}" in bin|cmd) ;; *) ln -s "$e" "$r/${e##*/}" ;; esac
  done
  cp "$REPO_ROOT/bin/dispatch" "$r/bin/"
  printf '%s\n' '# shellcheck shell=bash' '# summary: probe' "cmd_main() { $1; }" > "$r/cmd/probe.sh"
}

@test "I7: an unexpected failure says what went wrong and where the log is, once" {
  _probe_repo 'f() { mkdir /proc/amrron-nope 2>/dev/null; }; f'
  run env XX_REPO_DIR="$r" "$r/bin/dispatch" probe
  [ "$status" -eq 1 ]
  [[ "$output" == *"Something went wrong (exit 1). See: amrron log"* ]]
  [ "$(grep -c 'Something went wrong' <<< "$output")" -eq 1 ]
  _probe_repo 'local x; x="$(false)"'
  run env XX_REPO_DIR="$r" "$r/bin/dispatch" probe
  [ "$status" -eq 1 ]
  [ "$(grep -c 'Something went wrong' <<< "$output")" -eq 1 ]
}

@test "I7: die and a command's own error return are not reported twice" {
  _probe_repo 'die "Boom happened." 4'
  run env XX_REPO_DIR="$r" "$r/bin/dispatch" probe
  [ "$status" -eq 4 ]
  [[ "$output" == *"Error: Boom happened."* ]]
  [[ "$output" != *"Something went wrong"* ]]
  _probe_repo 'printf "Bad input.\n" >&2; return 2'
  run env XX_REPO_DIR="$r" "$r/bin/dispatch" probe
  [ "$status" -eq 2 ]
  [[ "$output" != *"Something went wrong"* ]]
}

@test "I7: grid whose settings render fails print its error, not the generic line" {
  h="$BATS_TEST_TMPDIR/home"
  mkdir -p "$h/.config/pat/config.json" "$h/.config/amrron"
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87up\n' > "$h/.config/amrron/user.conf"
  mkdir -p "$h/.local/state/amrron"
  printf 'pat\t1.1.0\tdeb\tok\t1\n' > "$h/.local/state/amrron/state.tsv"
  run env HOME="$h" XDG_CONFIG_HOME="$h/.config" XDG_DATA_HOME="$h/.local/share" XDG_STATE_HOME="$h/.local/state" \
    "$REPO_ROOT/bin/dispatch" grid CN88
  [ "$status" -ne 0 ]
  [[ "$output" == *"config.json"* ]]
  [[ "$output" != *"Something went wrong"* ]]
}

# ---------------------------------------------------------------- Linux Mint update offer

MINT_UPG='sudo LC_ALL=C mintupdate-cli upgrade --refresh-cache --yes --keep-configuration'
UPG_Q='Bring Linux Mint up to date first? (recommended, about 10–30 minutes)'
REBOOT_LATER='Restart the computer when you can to finish the updates.'
REBOOT_END_Q='Restart now to finish the Linux Mint updates?'
REBOOT_NOW_Q='Linux Mint needs a restart to finish the updates. Restart now?'

# The update runs with APT_CONFIG (apt's status lines for the progress display) when sudo
# allows it, which the stub does.
ran_mint_upgrade() { grep -qE '^sudo LC_ALL=C (APT_CONFIG=[^ ]+ )?mintupdate-cli upgrade --refresh-cache --yes --keep-configuration$' "$STUB_LOG"; }

reboot_into_calls() { # a systemctl whose reboot is written to $CALLS (to check the order)
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/bash\nprintf "systemctl %%s\\n" "$*" >> "$STUB_LOG"\n[ "$1" != reboot ] || echo "reboot" >> "$CALLS"\n' \
    > "$BATS_TEST_TMPDIR/bin/systemctl"
  chmod +x "$BATS_TEST_TMPDIR/bin/systemctl"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

mint_upgrade_into_calls() { # a mintupdate-cli that also writes to $CALLS (to check the order)
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/bash\nprintf "mintupdate-cli %%s\\n" "$*" >> "$STUB_LOG"\n[ "$1" != upgrade ] || echo "upgrade system" >> "$CALLS"\n' \
    > "$BATS_TEST_TMPDIR/bin/mintupdate-cli"
  chmod +x "$BATS_TEST_TMPDIR/bin/mintupdate-cli"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

no_mintupdate() { # a PATH whose stubs have no mintupdate-cli (a non-Mint system)
  mkdir -p "$BATS_TEST_TMPDIR/stubs"
  cp -R "$REPO_ROOT/tests/stubs/." "$BATS_TEST_TMPDIR/stubs/"
  rm -f "$BATS_TEST_TMPDIR/stubs/mintupdate-cli"
  PATH="$BATS_TEST_TMPDIR/stubs:${PATH//$REPO_ROOT\/tests\/stubs:/}"
}

@test "upgrade: first run asks after the identity step; Enter (yes) updates before any install" {
  rm -f "$UPG"
  mint_upgrade_into_calls
  # callsign / grid / name / Winlink password (Enter) / update offer (Enter = yes) / menu q
  run amrron setup <<< "$(printf 'kd7abc\ncn87\nPat\n\n\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Saved: KD7ABC"*"$UPG_Q"* ]]
  [[ "$output" == *"[Y/n]"* ]]
  [[ "$output" == *"installing on an up-to-date system avoids confusing failures"* ]]
  grep -qx 'mintupdate-cli upgrade --refresh-cache --yes --keep-configuration' "$STUB_LOG"
  [ "$(cat "$CALLS")" = "$(printf 'upgrade system\ninstall gum\ninstall conky')" ]
  grep -q '^accepted [0-9][0-9]*$' "$UPG"
  [[ "$output" == *"Linux Mint is up to date"* ]]
}

@test "upgrade: the updater runs as one sudo call, logged, with sudo kept alive" {
  rm -f "$UPG"
  have_user
  installed conky gum
  run amrron setup <<< "$(printf '\nq\n')"
  [ "$status" -eq 0 ]
  ran_mint_upgrade
  grep -q 'mintupdate-cli' "$XDG_STATE_HOME/amrron/logs/latest.log"
  grep -q 'using mintupdate-cli' "$XDG_STATE_HOME/amrron/logs/latest.log"
  # sudo -v before the update (the keep-alive asks once, then refreshes in the background)
  [ "$(grep -n '^sudo -v' "$STUB_LOG" | tail -n 1 | cut -d: -f1)" -lt "$(grep -n '^sudo LC_ALL=C .*mintupdate-cli' "$STUB_LOG" | cut -d: -f1)" ]
}

@test "upgrade: declining skips it, the installs carry on, and it is not asked again" {
  rm -f "$UPG"
  have_user
  run amrron setup <<< "$(printf 'n\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"$UPG_Q"* ]]
  [[ "$output" == *"amrron setup --upgrade"* ]]
  run ! ran_mint_upgrade
  [ "$(cat "$CALLS")" = "$(printf 'install gum\ninstall conky')" ]
  grep -q '^declined ' "$UPG"
  export APT_STUB_SIM_OUT="$(printf 'Inst a [1] (2 x)\nInst b [1] (2 x)')"
  run amrron setup <<< "q"
  [ "$status" -eq 0 ]
  [[ "$output" != *"$UPG_Q"* ]]
}

@test "upgrade: after an earlier update, asked again only when updates wait and a week has passed" {
  have_user
  installed conky gum
  export APT_STUB_SIM_OUT="$(printf 'Inst a [1] (2 x)\nInst b [1] (2 x)\nConf a (2 x)')"
  printf 'accepted %s\n' "$(date +%s)" > "$UPG"
  run amrron setup <<< "q"
  [[ "$output" != *"$UPG_Q"* ]]
  printf 'accepted 1\n' > "$UPG"
  APT_STUB_SIM_OUT="" run amrron setup <<< "q"
  [[ "$output" != *"$UPG_Q"* ]]
  run amrron setup <<< "$(printf 'n\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 updates are waiting"*"$UPG_Q"* ]]
  grep -q '^declined ' "$UPG"
}

@test "upgrade: --yes without --upgrade never runs or offers it" {
  rm -f "$UPG"
  have_user
  installed conky gum
  run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  [[ "$output" != *"$UPG_Q"* ]]
  run ! ran_mint_upgrade
  grep -qx 'install wsjtx' "$CALLS"
}

@test "upgrade: --yes --upgrade updates first, then installs" {
  have_user
  installed conky gum
  mint_upgrade_into_calls
  run amrron setup --only wsjtx --yes --upgrade
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "$(printf 'upgrade system\ninstall wsjtx')" ]
}

@test "upgrade: --upgrade on its own just updates the system (with or without --yes)" {
  run amrron setup --upgrade --yes
  [ "$status" -eq 0 ]
  ran_mint_upgrade
  [ ! -s "$CALLS" ]
  [ ! -e "$CONF/user.conf" ]
  : > "$STUB_LOG"
  run amrron setup --upgrade < /dev/null
  [ "$status" -eq 0 ]
  ran_mint_upgrade
  [[ "$output" != *"What would you like to do"* ]]
  [ ! -s "$CALLS" ]
  run amrron setup --help
  [[ "$output" == *"--upgrade"* ]]
}

@test "upgrade: --upgrade cannot be combined with --remove" {
  have_user
  installed conky gum wsjtx
  run amrron setup --remove wsjtx --upgrade --yes
  [ "$status" -eq 2 ]
  [ ! -s "$CALLS" ]
}

@test "restart: in a full setup the installs carry on and the restart is offered at the very end" {
  have_user
  installed conky gum
  rm -f "$UPG"
  mint_upgrade_into_calls
  reboot_into_calls
  : > "$XX_REBOOT_REQUIRED_FILE"
  # update offer (Enter = yes) / restart offer (y)
  XX_ASSUME_TTY=1 run amrron setup --only wsjtx <<< "$(printf '\ny')"
  [ "$status" -eq 0 ]
  [ "$(cat "$CALLS")" = "$(printf 'upgrade system\ninstall wsjtx\nreboot')" ]
  [[ "$output" == *"Linux Mint needs a restart to finish updating; you will be asked at the end"* ]]
  [[ "$output" == *"WSJT-X"*"$REBOOT_END_Q [Y/n]"* ]]
  [[ "$output" != *"$REBOOT_NOW_Q"* ]]
  grep -q 'Restarting the computer' "$XDG_STATE_HOME/amrron/logs/latest.log"
}

@test "restart: the menu run asks when the menu is left, and no means no" {
  have_user
  installed conky gum
  rm -f "$UPG"
  reboot_into_calls
  : > "$XX_REBOOT_REQUIRED_FILE"
  # update offer (Enter) / menu q / restart offer n
  XX_ASSUME_TTY=1 run amrron setup <<< "$(printf '\nq\nn\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"What would you like to do"*"$REBOOT_END_Q"* ]]
  [[ "$output" == *"$REBOOT_LATER"* ]]
  run ! grep -q reboot "$CALLS"
}

@test "restart: --yes and runs without a terminal never restart; they say to restart later" {
  have_user
  reboot_into_calls
  : > "$XX_REBOOT_REQUIRED_FILE"
  XX_ASSUME_TTY=1 run amrron setup --easy --yes --upgrade
  [ "$status" -eq 0 ]
  ran_mint_upgrade
  grep -qx 'install js8call' "$CALLS"
  [[ "$output" == *"$REBOOT_LATER"* ]]
  [[ "$output" != *"Restart now"* ]]
  XX_ASSUME_TTY=1 run amrron setup --upgrade --yes
  [[ "$output" == *"$REBOOT_LATER"* ]]
  run amrron setup --upgrade < /dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"$REBOOT_LATER"* ]]
  [[ "$output" != *"Restart now"* ]]
  run ! grep -q reboot "$CALLS"
}

@test "restart: --upgrade on its own offers the restart right after the update" {
  reboot_into_calls
  : > "$XX_REBOOT_REQUIRED_FILE"
  XX_ASSUME_TTY=1 run amrron setup --upgrade <<< ""
  [ "$status" -eq 0 ]
  [[ "$output" == *"$REBOOT_NOW_Q [Y/n]"* ]]
  [ "$(cat "$CALLS")" = "reboot" ]
}

@test "restart: never offered when Linux Mint does not need one" {
  have_user
  installed conky gum
  rm -f "$UPG"
  reboot_into_calls
  XX_ASSUME_TTY=1 run amrron setup --upgrade <<< "y"
  [[ "$output" != *"Restart"* ]]
  XX_ASSUME_TTY=1 run amrron setup --only wsjtx <<< "$(printf '\ny\n')"
  [ "$status" -eq 0 ]
  [[ "$output" != *"Restart"* ]]
  run ! grep -q reboot "$CALLS"
}

@test "upgrade: a failed update under --yes exits 3 with a network fix and a Retry line" {
  have_user
  installed conky gum
  # mintupdate-cli exits 0 even when apt fails: the output is what tells.
  export MINTUPDATE_STUB_OUT="E: Failed to fetch http://packages.linuxmint.com/x  Temporary failure resolving 'packages.linuxmint.com'"
  run amrron setup --only wsjtx --yes --upgrade
  [ "$status" -eq 3 ]
  [[ "$output" == *"Linux Mint could not be brought up to date"* ]]
  [[ "$output" == *"Fix: Check your internet connection"* ]]
  [[ "$output" == *"Retry: amrron setup --upgrade"* ]]
  [ ! -s "$CALLS" ]
  run ! grep -q '^accepted' "$UPG"
}

@test "upgrade: a failed update asks whether to carry on; yes installs, no stops with exit 3" {
  have_user
  installed conky gum
  export MINTUPDATE_STUB_RC=1 MINTUPDATE_STUB_OUT="Traceback (most recent call last):"
  rm -f "$UPG"
  run amrron setup --only wsjtx <<< "$(printf '\ny\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"Continue installing your radio apps anyway?"* ]]
  grep -qx 'install wsjtx' "$CALLS"
  : > "$CALLS"
  rm -f "$UPG"
  run amrron setup --only wsjtx <<< "$(printf '\nn\n')"
  [ "$status" -eq 3 ]
  [[ "$output" == *"Retry: amrron setup --upgrade"* ]]
  [ ! -s "$CALLS" ]
}

@test "upgrade: an interrupted dpkg after the update gets the dpkg --configure -a offer" {
  have_user
  installed conky gum
  export MINTUPDATE_STUB_OUT="E: dpkg was interrupted, you must manually run 'sudo dpkg --configure -a' to correct the problem."
  rm -f "$UPG"
  # offer yes / repair yes / continue no
  run amrron setup --only wsjtx <<< "$(printf '\ny\nn\n')"
  [ "$status" -eq 3 ]
  [[ "$output" == *"Run 'sudo dpkg --configure -a' now to repair it?"* ]]
  grep -q '^sudo LC_ALL=C dpkg --configure -a' "$STUB_LOG"
  run amrron setup --only wsjtx --yes --upgrade
  [ "$status" -eq 3 ]
  [[ "$output" == *"sudo dpkg --configure -a"* ]]
  [[ "$output" == *"Retry: amrron setup --upgrade"* ]]
}

@test "upgrade: without mintupdate-cli it falls back to apt-get full-upgrade and logs that" {
  have_user
  installed conky gum
  no_mintupdate
  run amrron setup --only wsjtx --yes --upgrade
  [ "$status" -eq 0 ]
  grep -qx 'sudo LC_ALL=C apt-get update' "$STUB_LOG"
  grep -qx 'sudo LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold -o APT::Status-Fd=2 full-upgrade' "$STUB_LOG"
  run ! grep -q mintupdate-cli "$STUB_LOG"
  grep -q 'mintupdate-cli not found, using apt-get' "$XDG_STATE_HOME/amrron/logs/latest.log"
  grep -qx 'install wsjtx' "$CALLS"
}

@test "upgrade: an apt-get fallback that cannot reach the network fails with the network fix" {
  have_user
  installed conky gum
  no_mintupdate
  export APT_STUB_RC=100 APT_STUB_RC_FOR=update APT_STUB_OUT="Temporary failure resolving 'archive.ubuntu.com'"
  run amrron setup --only wsjtx --yes --upgrade
  [ "$status" -eq 3 ]
  [[ "$output" == *"Fix: Check your internet connection"* ]]
  [ ! -s "$CALLS" ]
}

@test "upgrade: a busy package system stops with the usual preflight message" {
  have_user
  export FUSER_STUB_PID=4242
  run amrron setup --upgrade --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"is installing or updating software right now"* ]]
  run ! grep -q mintupdate-cli "$STUB_LOG"
}

# ---------------------------------------------------------------- update offer, fix round 1

n_upgrades() { grep -c '^mintupdate-cli upgrade' "$STUB_LOG"; }

@test "upgrade fix: updates still waiting after a pass (Mint updates its updater first) start another pass" {
  have_user
  installed conky gum
  export MINTUPDATE_STUB_LISTS="9,3,0"   # before any pass, after pass 1, after pass 2
  run amrron setup --only wsjtx --yes --upgrade
  [ "$status" -eq 0 ]
  [ "$(n_upgrades)" -eq 2 ]
  grep -qx 'mintupdate-cli list' "$STUB_LOG"
  [[ "$output" == *"Linux Mint is up to date"* ]]
  grep -qx 'install wsjtx' "$CALLS"
}

@test "upgrade fix: at most 3 passes; updates still waiting are said plainly and the install carries on" {
  have_user
  installed conky gum
  export MINTUPDATE_STUB_LISTS="5,4,3,2"
  run amrron setup --only wsjtx --yes --upgrade
  [ "$status" -eq 0 ]
  [ "$(n_upgrades)" -eq 3 ]
  [[ "$output" == *"2 updates are still waiting — finish them in Update Manager"* ]]
  [[ "$output" != *"Linux Mint is up to date"* ]]
  grep -qx 'install wsjtx' "$CALLS"
}

@test "upgrade fix: a count that does not shrink stops repeating" {
  have_user
  installed conky gum
  export MINTUPDATE_STUB_LISTS="5,5"
  run amrron setup --only wsjtx --yes --upgrade
  [ "$status" -eq 0 ]
  [ "$(n_upgrades)" -eq 2 ]
  [[ "$output" == *"5 updates are still waiting"* ]]
}

@test "upgrade fix: Ctrl+C during the update releases sudo, cleans up and exits 130 with what to do" {
  have_user
  installed conky gum
  export TMPDIR="$BATS_TEST_TMPDIR/tmp" XX_SUDO_REFRESH_SECS=37 MINTUPDATE_STUB_INT=1
  mkdir -p "$TMPDIR"
  # setsid: the stub's SIGINT reaches only amrron's own process group, once, like Ctrl+C on
  # a terminal. Under plain `timeout` the group includes timeout itself, which forwards the
  # SIGINT a second time; under load that second one landed after the handler's `trap - INT`
  # and killed it before it could print and clean up (a flake, not the product).
  run timeout 60 setsid -w "$REPO_ROOT/bin/dispatch" setup --only wsjtx --yes --upgrade
  [ "$status" -eq 130 ]
  [[ "$output" == *'The update was stopped part-way. Don'"'"'t turn the computer off; run `amrron setup --upgrade` (it will offer to repair the package system).'* ]]
  [ -z "$(ls -A "$TMPDIR")" ]
  [ ! -s "$CALLS" ]
  sleep 1
  run /usr/bin/pgrep -f 'sleep 37'
  [ "$status" -ne 0 ]
}

@test "upgrade fix: Ctrl+C pressed twice still cleans up and says what to do" {
  have_user
  installed conky gum
  export TMPDIR="$BATS_TEST_TMPDIR/tmp" MINTUPDATE_STUB_INT=2
  mkdir -p "$TMPDIR"
  run timeout 60 setsid -w "$REPO_ROOT/bin/dispatch" setup --only wsjtx --yes --upgrade
  [ "$status" -eq 130 ]
  [ ! -e "$STUB_LOG.int-again" ]   # the second SIGINT really was sent
  [[ "$output" == *"The update was stopped part-way"* ]]
  [ -z "$(ls -A "$TMPDIR")" ]
}

@test "upgrade fix: with gum installed the update shows the same progress line, and Ctrl+C is handled the same way" {
  have_user
  installed conky gum
  export TMPDIR="$BATS_TEST_TMPDIR/tmp" MINTUPDATE_STUB_INT=1
  mkdir -p "$TMPDIR"
  XX_UI=gum run timeout 60 setsid -w "$REPO_ROOT/bin/dispatch" setup --upgrade --yes
  [ "$status" -eq 130 ]
  [[ "$output" == *"The update was stopped part-way"* ]]
  [ -z "$(ls -A "$TMPDIR")" ]
  run ! grep -q '^gum spin' "$STUB_LOG"
}

# ---------------------------------------------------------------- update progress

@test "progress: without a terminal the update prints its progress as plain lines" {
  have_user
  installed conky gum
  export MINTUPDATE_STUB_PROGRESS=1 MINTUPDATE_STUB_STEP=0.2 XX_PROGRESS_TICK=0.05 XX_PROGRESS_EVERY=0
  run amrron setup --upgrade --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *"… Updating Linux Mint"*"downloading file"*"installed "*" of 3 — now: "*"Linux Mint is up to date"* ]]
  run ! grep -q 'status:' "$XDG_STATE_HOME/amrron/logs/latest.log"
  grep -q 'Setting up pkg3' "$XDG_STATE_HOME/amrron/logs/latest.log"
}

@test "progress: on a terminal the update redraws one line with a bar, fitted to the width" {
  have_user
  installed conky gum
  export MINTUPDATE_STUB_PROGRESS=1 MINTUPDATE_STUB_STEP=0.2 XX_PROGRESS_TICK=0.05 XX_PROGRESS_TTY=1 XX_PROGRESS_COLS=60
  run amrron setup --upgrade --yes
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\r'"Updating Linux Mint "*"  ["*"]"*"%"* ]]
  [[ "$output" == *"Linux Mint is up to date"* ]]
  local frame
  while IFS= read -r -d $'\r' frame; do
    frame="${frame//$'\033[K'/}"
    frame="${frame%%$'\n'*}"
    [ "$(LC_ALL=C.UTF-8 bash -c 'printf %s "${#1}"' _ "$frame")" -le 59 ]
  done <<< "$output"
}

@test "upgrade fix: a dead update source (mint-refresh-cache error) is a warning when the update itself worked" {
  have_user
  installed conky gum
  export MINTUPDATE_STUB_OUT="$(printf '%s\n' 'Error: mint-refresh-cache could not update the cache.' \
    'E:Failed to fetch https://dead.example.org/dists/noble/InRelease  404  Not Found, E:Some index files failed to download.' \
    'Reading package lists...' '0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.')"
  run amrron setup --only wsjtx --yes --upgrade
  [ "$status" -eq 0 ]
  [[ "$output" == *"Linux Mint is up to date"* ]]
  [[ "$output" == *"Some update sources could not be reached"* ]]
  grep -qx 'install wsjtx' "$CALLS"
}

@test "upgrade fix: a refresh error followed by an apt error is still a failure" {
  have_user
  installed conky gum
  export MINTUPDATE_STUB_OUT="$(printf '%s\n' 'Error: mint-refresh-cache could not update the cache.' \
    'E:Failed to fetch https://dead.example.org/x 404' 'Reading package lists...' \
    "E: Unable to fetch some archives, maybe run apt-get update or try with --fix-missing?")"
  run amrron setup --only wsjtx --yes --upgrade
  [ "$status" -eq 3 ]
  [[ "$output" == *"Retry: amrron setup --upgrade"* ]]
}

@test "upgrade fix: a lock taken after the preflight is reported once, in the preflight's words" {
  have_user
  installed conky gum
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  # free for the two preflight checks, held from the third call on
  cat > "$BATS_TEST_TMPDIR/bin/fuser" <<'F'
#!/bin/bash
printf 'fuser %s\n' "$*" >> "$STUB_LOG"
c="$STUB_LOG.fuser"; n=$(( $(cat "$c" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$c"
[ "$n" -ge 3 ] || exit 1
echo " 4242"
F
  chmod +x "$BATS_TEST_TMPDIR/bin/fuser"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run amrron setup --upgrade --yes
  [ "$status" -eq 3 ]
  [[ "$output" == *"is installing or updating software right now"* ]]
  [ "$(grep -c 'Fix:' <<< "$output")" -eq 1 ]
  [ "$(grep -c '✗' <<< "$output")" -eq 1 ]
  [[ "$output" == *"Retry: amrron setup --upgrade"* ]]
  run ! grep -q '^mintupdate-cli upgrade' "$STUB_LOG"
}

@test "upgrade fix: a refused password for the update has a Retry line" {
  have_user
  installed conky gum
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  # the preflight's sudo -v works; the update's (second) one is refused
  cat > "$BATS_TEST_TMPDIR/bin/sudo" <<F
#!/bin/bash
if [ "\$1" = -v ]; then
  c="\$STUB_LOG.sudo-v"; n=\$(( \$(cat "\$c" 2>/dev/null || echo 0) + 1 )); echo "\$n" > "\$c"
  [ "\$n" -lt 2 ] || exit 1
fi
exec "$REPO_ROOT/tests/stubs/sudo" "\$@"
F
  chmod +x "$BATS_TEST_TMPDIR/bin/sudo"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run amrron setup --upgrade --yes
  [ "$status" -eq 3 ]
  [[ "$output" == *"password was not accepted"* ]]
  [[ "$output" == *"Retry: amrron setup --upgrade"* ]]
}

@test "upgrade fix: the offer's note counts the waiting updates instead of assuming a fresh system" {
  rm -f "$UPG"
  have_user
  installed conky gum
  export APT_STUB_SIM_OUT="$(printf 'Inst a [1] (2 x)\nInst b [1] (2 x)')"
  run amrron setup <<< "$(printf 'n\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"2 updates are waiting for Linux Mint; installing on an up-to-date system avoids confusing failures"* ]]
  [[ "$output" != *"A fresh Linux Mint"* ]]
}

@test "notice: setup switches on the weekly update check (unless it was turned off)" {
  have_user
  installed conky gum
  run -0 amrron setup --only js8call --yes
  [ -f "$XDG_CONFIG_HOME/systemd/user/amrron-update-check.timer" ]
  rm -f "$XDG_CONFIG_HOME/systemd/user/amrron-update-check."*
  printf 'UPDATE_NOTIFY=off\n' > "$CONF/update.conf"
  run -0 amrron setup --only wsjtx --yes
  [ ! -e "$XDG_CONFIG_HOME/systemd/user/amrron-update-check.timer" ]
}

@test "date tags: install.sh picks the newest of vYY.M.D and a same-day vYY.M.D.N; malformed tags are ignored" {
  make_fixture_repo v0.9.1 v26.12.18 v26.12.18.2 v26.12 v99.1.1.x v99.1.1.1.1
  run bash "$REPO_ROOT/install.sh" --help
  [ "$status" -eq 0 ]
  [[ "$output" == *"Using version v26.12.18.2."* ]]
}

@test "nocall M6: under --yes a callsign in XX_CALL replaces a saved NOCALL" {
  installed conky gum
  mkdir -p "$CONF"
  printf 'XX_CALL=NOCALL\nXX_GRID=\nXX_NAME_OP=Pat\n' > "$CONF/user.conf"
  XX_CALL=kd7abc XX_GRID=cn87 run amrron setup --only wsjtx --yes
  [ "$status" -eq 0 ]
  grep -qx 'XX_CALL=KD7ABC' "$CONF/user.conf"
  grep -qx 'XX_GRID=CN87' "$CONF/user.conf"
  grep -qx 'XX_NAME_OP=Pat' "$CONF/user.conf"
  [[ "$output" != *"No callsign set"* ]]
  [[ "$output" == *"set-winlink-password"* ]]
}

@test "nocall M7: cancelling the first questions says blanks are fine" {
  installed conky gum
  run amrron setup < /dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"you can leave the callsign and grid blank"* ]]
}

@test "nocall I1: a blank grid gets the made-up-grid note in setup" {
  installed conky gum
  run amrron setup --only wsjtx --yes
  [[ "$output" == *"No grid square set"*"DM65"* ]]
}

# ---------------------------------------------------------------- fix round 1

@test "upgrade fix (I1): Ctrl+C lets apt finish what it is doing; its output still reaches the log" {
  have_user
  installed conky gum
  export TMPDIR="$BATS_TEST_TMPDIR/tmp"
  mkdir -p "$TMPDIR" "$BATS_TEST_TMPDIR/bin"
  # apt-like: Ctrl+C reaches the whole group; apt finishes the package, still writing, then exits by itself
  cat > "$BATS_TEST_TMPDIR/bin/mintupdate-cli" <<'F'
#!/bin/bash
printf 'mintupdate-cli %s\n' "$*" >> "$STUB_LOG"
[ "${1:-}" != list ] || { printf '%-15s %-45s %s\n' package pkg9 1.1; exit 0; }
[ "${1:-}" = upgrade ] || exit 0
trap 'echo "stub got INT" >> "$STUB_LOG"' INT
echo 'Setting up pkg1 (1) ...'
kill -INT 0
for i in 1 2 3 4 5 6 7 8; do echo "late line $i"; sleep 0.2; done
echo "stub finished on its own" >> "$STUB_LOG"
exit 0
F
  chmod +x "$BATS_TEST_TMPDIR/bin/mintupdate-cli"
  # updates still waiting after this pass: a second pass must not start after Ctrl+C
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run timeout 60 setsid -w "$REPO_ROOT/bin/dispatch" setup --upgrade --yes
  [ "$status" -eq 130 ]
  [ "$(grep -c '^mintupdate-cli upgrade' "$STUB_LOG")" -eq 1 ]
  [[ "$output" == *"Stopping after the current package… (this can take a minute)"* ]]
  [[ "$output" == *"The update was stopped part-way"* ]]
  grep -qx 'stub got INT' "$STUB_LOG"
  grep -qx 'stub finished on its own' "$STUB_LOG"
  grep -qx 'late line 8' "$XDG_STATE_HOME/amrron/logs/latest.log"
}

@test "restart fix (M4): Ctrl+C during the installs still says to restart" {
  have_user
  installed conky gum
  : > "$XX_REBOOT_REQUIRED_FILE"
  printf '%s\n' 'wsjtx::install() { kill -INT $$; sleep 5; }' >> "$XX_CATALOG"
  run timeout 60 setsid -w "$REPO_ROOT/bin/dispatch" setup --only wsjtx --yes --upgrade
  [ "$status" -eq 130 ]
  [[ "$output" == *"$REBOOT_LATER"* ]]
}

@test "remove fix (M1): the password is asked before the live line starts" {
  have_user
  installed conky gum wsjtx
  run amrron setup --remove wsjtx --yes
  [ "$status" -eq 0 ]
  [ "$(grep -c '^sudo -v' "$STUB_LOG")" -ge 2 ]
}

# ---------------------------------------------------------------- re-review leftovers

@test "remove fix: a refused password says nothing was removed (not 'installed')" {
  have_user
  installed conky gum wsjtx
  # the preflight's sudo -v works; the remove step's one is refused (e.g. typed wrong)
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/sudo" <<F
#!/bin/bash
if [ "\$1" = -v ]; then
  c="\$STUB_LOG.sudo-v"; n=\$(( \$(cat "\$c" 2>/dev/null || echo 0) + 1 )); echo "\$n" > "\$c"
  [ "\$n" -lt 2 ] || exit 1
fi
exec "$REPO_ROOT/tests/stubs/sudo" "\$@"
F
  chmod +x "$BATS_TEST_TMPDIR/bin/sudo"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run amrron setup --remove wsjtx --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *"Your password was not accepted (sudo), so nothing was removed."* ]]
  [[ "$output" != *"nothing was installed"* ]]
  grep -q '^wsjtx	' "$STATE"
}

@test "upgrade fix: Ctrl+C during the fallback's apt-get update starts no full-upgrade" {
  have_user
  installed conky gum
  no_mintupdate
  cat > "$BATS_TEST_TMPDIR/stubs/apt-get" <<'F'
#!/bin/bash
printf 'apt-get %s\n' "$*" >> "$STUB_LOG"
case " $* " in
  *" update "*) trap 'echo "apt got INT" >> "$STUB_LOG"' INT; kill -INT 0; sleep 0.5; echo "Reading package lists..."; exit 0 ;;
esac
exit 0
F
  chmod +x "$BATS_TEST_TMPDIR/stubs/apt-get"
  run timeout 60 setsid -w "$REPO_ROOT/bin/dispatch" setup --upgrade --yes
  [ "$status" -eq 130 ]
  grep -q '^apt-get update' "$STUB_LOG"
  run ! grep -q 'full-upgrade' "$STUB_LOG"
}
