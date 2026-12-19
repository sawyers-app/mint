#!/usr/bin/env bats
# Add-ons (lib/addons.sh): addons/<name>/ folders loaded by cat_load and bin/dispatch, and
# the core with no add-on folder at all.
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester
  load_libs
  export XX_REPO_DIR="$REPO_ROOT"
  xx_paths_init
  log_init
}

# core_copy: this checkout without its addons/ folder, in $CORE.
core_copy() {
  CORE="$BATS_TEST_TMPDIR/core"
  mkdir -p "$CORE"
  cp -R "$REPO_ROOT/lib" "$REPO_ROOT/bin" "$REPO_ROOT/cmd" "$REPO_ROOT/config" "$REPO_ROOT/apps.sh" "$CORE/"
  [ ! -e "$CORE/addons" ]
}

# demo_addon <root>: a small add-on with one app and one command.
demo_addon() {
  mkdir -p "$1/addons/demo/cmd"
  cat > "$1/addons/demo/catalog.sh" <<'EOF'
app demoapp name="Demo App" cat=utilities platform=none easy=no method=config desc="A demo."
demoapp::install() { :; }
demoapp::check() { :; }
DEMO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
EOF
  printf '%s\n' '# shellcheck shell=bash' '# summary: A demo add-on command' \
    'cmd_main() { printf "demo ran %s\n" "$*"; }' > "$1/addons/demo/cmd/demo.sh"
}

@test "without the add-on folder the core runs: help, catalog, lint, doctor, harden --undo and backup, no OpenTAK" {
  core_copy
  # Help lists the core commands only, with no error.
  run --separate-stderr env XX_REPO_DIR="$CORE" "$CORE/bin/dispatch"
  [ "$status" -eq 0 ]
  [ -z "$stderr" ]
  [[ "$output" == *"amrron setup"* ]]
  [[ "$output" != *"opentak"* ]]
  run env XX_REPO_DIR="$CORE" "$CORE/bin/dispatch" opentak password
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown command: opentak"* ]]
  # The catalog loads and passes its strict lint; OpenTAK Server is not offered.
  run --separate-stderr cat_load "$CORE/apps.sh"
  [ "$status" -eq 0 ] && [ -z "$stderr" ]
  cat_load "$CORE/apps.sh"
  run -0 cat_lint
  run -1 cat_get opentakserver name
  [ -z "$(cat_ids_with_fn backup)" ]
  [ -z "$(cat_ids_with_fn harden_undo_note)" ]
  # An existing OpenTAK install's state row is reported as not in this catalog, nothing else.
  state_set opentakserver 1.8.4 config ok
  printf '1.8.4\n' > "$XX_STATE_DIR/opentakserver.done"
  unset -f cmd_main; source "$REPO_ROOT/cmd/doctor.sh"
  _DOCTOR_BAD=0
  run --separate-stderr _doctor_apps
  [ "$status" -eq 0 ] && [ -z "$stderr" ]
  [[ "$output" == *"1 installed app(s) are not in this version's catalog"* ]]
  [[ "$output" != *"OpenTAK"* ]]
  # harden --undo: no add-on warning.
  export XX_UFW_DEFAULTS="$BATS_TEST_TMPDIR/default-ufw" DPKG_STUB_INSTALLED=ufw
  printf 'DEFAULT_INPUT_POLICY="DROP"\nDEFAULT_OUTPUT_POLICY="ACCEPT"\n' > "$XX_UFW_DEFAULTS"
  harden_apply ufw
  run -0 harden_undo
  [[ "$output" != *"OpenTAK"* && "$output" != *"WARNING"* ]]
  # backup: the core lists, ~/ots is not taken.
  source "$REPO_ROOT/lib/backup.sh"
  printf 'XX_CALL=N0CALL\n' > "$XX_CONFIG_DIR/user.conf"
  mkdir -p "$HOME/ots"; printf 'x\n' > "$HOME/ots/config.yml"
  run -0 backup_create "$BATS_TEST_TMPDIR/a.tar.gz" 1 0
  [[ "$output" == *"This backup holds secrets: your saved passwords (Winlink), the VARA licence key, Reticulum's identity and network passphrase, and QtTermTCP's host logins. Anyone"* ]]
  [[ "$output" != *"OpenTAK"* ]]
  run -1 grep -q '^ots/' <(tar -tzf "$BATS_TEST_TMPDIR/a.tar.gz")
  run -0 backup_create "$BATS_TEST_TMPDIR/b.tar.gz" 0 0
  [[ "$output" == *"Left out: your saved passwords (Winlink), the VARA licence key (VARA.ini/VARAFM.ini), Reticulum's identity and network passphrase (~/.reticulum), and QtTermTCP's settings with its host passwords (~/.config/G8BPQ). To include them"* ]]
}

@test "a listed add-on brings its catalog rows (after apps.sh) and its commands" {
  core_copy
  demo_addon "$CORE"
  # This version's list names the add-ons it ships; the copy ships 'demo'.
  sed -i 's/^XX_ADDONS=(.*)$/XX_ADDONS=(demo)/' "$CORE/lib/addons.sh"
  XX_ADDONS=(demo)
  run addon_dirs "$CORE"
  [ "$output" = "$CORE/addons/demo" ]
  cat_load "$CORE/apps.sh"
  [ "$(cat_get demoapp name)" = "Demo App" ]
  [ "$(cat_ids | tail -n 1)" = demoapp ]
  [ "$DEMO_DIR" = "$CORE/addons/demo" ]
  cat_has_fn demoapp install
  # An explicit catalog file elsewhere (a test fixture) gets no add-ons.
  cat_load "$REPO_ROOT/tests/fixtures/apps-mini.sh"
  run -1 cat_get demoapp name
  # Commands: listed in name order with the core ones, help and running work.
  run -0 env XX_REPO_DIR="$CORE" "$CORE/bin/dispatch"
  [[ "$output" == *"amrron demo "*"A demo add-on command"* ]]
  [[ "$output" == *"amrron backup "*"amrron demo "*"amrron doctor "* ]]
  run -0 env XX_REPO_DIR="$CORE" "$CORE/bin/dispatch" demo hello
  [[ "$output" == *"demo ran hello"* ]]
  run -0 xx_cmd_file "$CORE" demo
  [ "$output" = "$CORE/addons/demo/cmd/demo.sh" ]
  run -1 xx_cmd_file "$CORE" nonesuch
}

@test "a folder in addons/ that is not in XX_ADDONS is ignored (logged): no rows, no commands" {
  core_copy
  demo_addon "$CORE"
  [ "${XX_ADDONS[*]}" = opentak ]
  run -0 addon_dirs "$CORE"
  [ -z "$output" ]
  grep -q "Ignored $CORE/addons/demo: it is not one of the add-ons this version ships" "$XX_LOG_FILE"
  cat_load "$CORE/apps.sh"
  run -1 cat_get demoapp name
  [ -z "${DEMO_DIR:-}" ]
  run -1 xx_cmd_file "$CORE" demo
  run -0 env XX_REPO_DIR="$CORE" "$CORE/bin/dispatch"
  [[ "$output" != *"amrron demo"* ]]
  run -2 env XX_REPO_DIR="$CORE" "$CORE/bin/dispatch" demo hello
  [[ "$output" == *"Unknown command: demo"* ]]
  # A stray folder may even reuse a shipped command name: it is never looked at.
  cp "$CORE/addons/demo/cmd/demo.sh" "$CORE/addons/demo/cmd/doctor.sh"
  run -0 xx_cmd_check "$CORE"
}

@test "a command name defined twice (add-on and core, or two add-ons) is refused" {
  core_copy
  demo_addon "$CORE"
  mkdir -p "$CORE/addons/other/cmd"
  cp "$CORE/addons/demo/cmd/demo.sh" "$CORE/addons/other/cmd/demo.sh"
  sed -i 's/^XX_ADDONS=(.*)$/XX_ADDONS=(demo other)/' "$CORE/lib/addons.sh"
  XX_ADDONS=(demo other)
  run --separate-stderr xx_cmd_check "$CORE"
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"defined twice: demo ($CORE/addons/demo/cmd/demo.sh and $CORE/addons/other/cmd/demo.sh)"* ]]
  for a in "" "demo hello" "help" "doctor"; do
    # shellcheck disable=SC2086  # $a is "word word" on purpose
    run --separate-stderr env XX_REPO_DIR="$CORE" "$CORE/bin/dispatch" $a
    [ "$status" -eq 70 ] || { echo "amrron $a: status $status"; return 1; }
    [[ "$stderr" == *"defined twice"* ]]
  done
  # With the core: an add-on's doctor.sh.
  rm -rf "$CORE/addons/other"
  cp "$CORE/addons/demo/cmd/demo.sh" "$CORE/addons/demo/cmd/doctor.sh"
  XX_ADDONS=(demo)
  run --separate-stderr xx_cmd_check "$CORE"
  [ "$status" -eq 1 ]
  [[ "$stderr" == *"doctor ($CORE/cmd/doctor.sh and $CORE/addons/demo/cmd/doctor.sh)"* ]]
  run -70 env XX_REPO_DIR="$CORE" "$CORE/bin/dispatch" doctor
}

@test "with the OpenTAK add-on, 'amrron' lists the same commands in the same order as before the move" {
  run -0 "$REPO_ROOT/bin/dispatch"
  [[ "$output" == *"amrron mode "*$'\n'"  amrron opentak  "*$'\n'"  amrron pat "* ]]
  # The summary column is as wide as the longest command name (meshcore), so match any gap.
  [[ "$output" =~ "amrron opentak "\ +"OpenTAK Server: show its login, open its firewall ports, plain ports on/off" ]]
  run -0 "$REPO_ROOT/bin/dispatch" help opentak
  [[ "$output" == "Usage: amrron opentak <password | firewall | plain on | plain off>"* ]]
  cat_load "$REPO_ROOT/apps.sh"
  [ "$(cat_ids_where cat comms | tail -n 1)" = opentakserver ]
}
