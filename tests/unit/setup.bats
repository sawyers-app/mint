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

@test "setup: first run under --yes without identity fails and installs nothing" {
  run amrron setup --easy --yes
  [ "$status" -ne 0 ]
  [[ "$output" == *'run `amrron user --edit` first or pass identity via `XX_CALL`/`XX_GRID`'* ]]
  [ ! -s "$CALLS" ]
  [ ! -e "$CONF/user.conf" ]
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

@test "setup --force continues on an unsupported OS and reinstalls current apps" {
  have_user
  installed conky gum wsjtx
  printf 'VERSION_CODENAME=jammy\n' > "$XX_OS_RELEASE"
  run amrron setup --only wsjtx --yes
  [ "$status" -ne 0 ]
  [ ! -s "$CALLS" ]
  run amrron setup --only wsjtx --yes --force
  [ "$status" -eq 0 ]
  [[ "$output" == *"--force"* ]]
  grep -qx 'install wsjtx' "$CALLS"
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
  run amrron setup <<< "$(printf 'kd7abc\ncn87\nPat Smith\nq\n')"
  [ "$status" -eq 0 ]
  grep -qx 'XX_CALL=KD7ABC' "$CONF/user.conf"
  grep -qx 'XX_NAME_OP=Pat Smith' "$CONF/user.conf"
  [[ "$output" != *"GPS"* ]]
}

@test "setup: a u-blox GPS (vendor 1546) gets the grid --gps offer" {
  installed conky gum
  export LSUSB_STUB_OUT="Bus 001 Device 004: ID 1546:01a8 U-Blox AG [u-blox 8]"
  run amrron setup <<< "$(printf 'n\nkd7abc\ncn87\nPat Smith\nq\n')"
  [ "$status" -eq 0 ]
  [[ "$output" == *"GPS"* ]]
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
  [[ "$output" == *"amrron setup "*"install radio apps"* ]]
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

@test "install.sh refuses the placeholder project address" {
  unset XX_REPO_URL
  run bash "$REPO_ROOT/install.sh"
  [ "$status" -ne 0 ]
  [[ "$output" == *"XX_REPO_URL"* ]]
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
