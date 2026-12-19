#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain
  load_libs
  export XX_REPO_DIR="$REPO_ROOT"
  xx_paths_init
  log_init
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  ln -s "$REPO_ROOT/bin/dispatch" "$BATS_TEST_TMPDIR/bin/amrron"
  ln -s "$REPO_ROOT/bin/dispatch" "$BATS_TEST_TMPDIR/bin/xx-user"
  ln -s "$REPO_ROOT/bin/dispatch" "$BATS_TEST_TMPDIR/bin/dispatch"
}

mode_of() { stat -c %a "$1"; }

@test "callsign: lowercase normalizes to upper" {
  run id_valid_call kd7abc
  [ "$status" -eq 0 ]; [ "$output" = KD7ABC ]
}
@test "callsign: /P suffix is stripped" {
  run id_valid_call KD7ABC/P
  [ "$status" -eq 0 ]; [ "$output" = KD7ABC ]
  run id_valid_call kd7abc/qrp
  [ "$output" = KD7ABC ]
}
@test "callsign: KD7 is invalid" {
  run id_valid_call KD7
  [ "$status" -ne 0 ]
}
@test "callsign: garbage and empty are invalid" {
  run id_valid_call 'KD7ABC; rm'
  [ "$status" -ne 0 ]
  run id_valid_call ''
  [ "$status" -ne 0 ]
}
@test "grid: cn87 normalizes to CN87" {
  run id_valid_grid cn87
  [ "$status" -eq 0 ]; [ "$output" = CN87 ]
}
@test "grid: CN87UP normalizes to CN87up" {
  run id_valid_grid CN87UP
  [ "$status" -eq 0 ]; [ "$output" = CN87up ]
}
@test "grid: CN8 and ZZ99 are invalid" {
  run id_valid_grid CN8
  [ "$status" -ne 0 ]
  run id_valid_grid ZZ99
  [ "$status" -ne 0 ]
  run id_valid_grid CN87zz
  [ "$status" -ne 0 ]
}
@test "save then load round-trips, file is mode 600" {
  XX_CALL=KD7ABC XX_GRID=CN87up XX_NAME_OP="Pat Q. Smith"
  id_save
  [ "$(mode_of "$XX_CONFIG_DIR/user.conf")" = 600 ]
  XX_CALL="" XX_GRID="" XX_NAME_OP=""
  id_load
  [ "$XX_CALL" = KD7ABC ]; [ "$XX_GRID" = CN87up ]; [ "$XX_NAME_OP" = "Pat Q. Smith" ]
}
@test "id_load never executes file contents" {
  printf 'XX_CALL=$(touch %s/pwned)\nXX_NAME_OP=`touch %s/pwned2`\n' "$BATS_TEST_TMPDIR" "$BATS_TEST_TMPDIR" > "$XX_CONFIG_DIR/user.conf"
  XX_CALL="" XX_GRID="" XX_NAME_OP=""
  id_load
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]; [ ! -e "$BATS_TEST_TMPDIR/pwned2" ]
  [[ "$XX_CALL" == '$(touch '* ]]
}
@test "id_load: non-empty env wins over file, empty env does not" {
  XX_CALL=KD7ABC XX_GRID=CN87 XX_NAME_OP=Pat
  id_save
  XX_CALL=W1AW XX_GRID="" XX_NAME_OP=""
  id_load
  [ "$XX_CALL" = W1AW ]; [ "$XX_GRID" = CN87 ]; [ "$XX_NAME_OP" = Pat ]
}
@test "id_save rejects newline values and leaves the old file" {
  XX_CALL=KD7ABC XX_GRID=CN87 XX_NAME_OP=Pat
  id_save
  XX_NAME_OP=$'Pat\nXX_CALL=EVIL'
  run id_save
  [ "$status" -ne 0 ]
  XX_CALL="" XX_NAME_OP=""
  id_load
  [ "$XX_CALL" = KD7ABC ]; [ "$XX_NAME_OP" = Pat ]
}
@test "name validation: trims, rejects empty/long/control" {
  run id_valid_name "  Pat  "
  [ "$status" -eq 0 ]; [ "$output" = Pat ]
  run id_valid_name "   "
  [ "$status" -ne 0 ]
  run id_valid_name "$(printf 'a%.0s' $(seq 65))"
  [ "$status" -ne 0 ]
  run id_valid_name $'Pa\x01t'
  [ "$status" -ne 0 ]
}
@test "id_prompt re-prompts with an example, then accepts" {
  XX_CALL="" XX_GRID="" XX_NAME_OP=""
  run id_prompt <<< $'KD7\nkd7abc/p\ncn87\nPat'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Callsign looks wrong — example: KD7ABC, or leave it blank"* ]]
  XX_CALL="" XX_GRID="" XX_NAME_OP=""
  id_prompt <<< $'KD7\nkd7abc/p\ncn87\nPat' >/dev/null 2>&1
  [ "$XX_CALL" = KD7ABC ]; [ "$XX_GRID" = CN87 ]; [ "$XX_NAME_OP" = Pat ]
}
@test "id_prompt cancel keeps existing values" {
  XX_CALL=KD7ABC XX_GRID=CN87 XX_NAME_OP=Pat
  run id_prompt < /dev/null
  [ "$status" -eq 0 ]
  id_prompt < /dev/null >/dev/null 2>&1
  [ "$XX_CALL" = KD7ABC ]; [ "$XX_GRID" = CN87 ]
}
@test "id_prompt cancel on first run returns 1" {
  XX_CALL="" XX_GRID="" XX_NAME_OP=""
  run id_prompt < /dev/null
  [ "$status" -eq 1 ]
}
@test "id_prompt under gum Esc keeps existing" {
  export XX_UI=gum GUM_STUB_ESC=1
  XX_CALL=KD7ABC XX_GRID=CN87 XX_NAME_OP=Pat
  run id_prompt
  [ "$status" -eq 0 ]
}
@test "secret_set/get round trip, mode 600, not in log" {
  secret_set winlink <<< 'hunter2-s3cret' >/dev/null 2>&1
  [ "$(mode_of "$XX_CONFIG_DIR/secrets.conf")" = 600 ]
  [ "$(secret_get winlink)" = hunter2-s3cret ]
  run -1 grep -rq 'hunter2-s3cret' "$XX_LOG_DIR"
}
@test "secret_set replaces, keeps other keys; missing key returns 1" {
  secret_set winlink <<< 'one' >/dev/null 2>&1
  secret_set other <<< 'two' >/dev/null 2>&1
  secret_set winlink <<< 'three' >/dev/null 2>&1
  [ "$(secret_get winlink)" = three ]; [ "$(secret_get other)" = two ]
  [ "$(grep -c '^winlink=' "$XX_CONFIG_DIR/secrets.conf")" = 1 ]
  run secret_get nope
  [ "$status" -eq 1 ]; [ -z "$output" ]
}
@test "secret_get does not execute stored values" {
  printf 'winlink=$(touch %s/pwned)\n' "$BATS_TEST_TMPDIR" > "$XX_CONFIG_DIR/secrets.conf"
  run secret_get winlink
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
  [[ "$output" == '$(touch '* ]]
}
@test "secret_set rejects empty and bad key" {
  run secret_set winlink <<< ''
  [ "$status" -ne 0 ]
  run secret_set 'bad key' <<< 'x'
  [ "$status" -ne 0 ]
}
@test "dispatch as amrron user runs cmd/user.sh and shows identity, no secrets" {
  XX_CALL=KD7ABC XX_GRID=CN87 XX_NAME_OP=Pat
  id_save
  secret_set winlink <<< 'topsecret' >/dev/null 2>&1
  run "$BATS_TEST_TMPDIR/bin/amrron" user
  [ "$status" -eq 0 ]
  [[ "$output" == *"Callsign: KD7ABC"* ]]
  [[ "$output" == *"Grid: CN87"* ]]
  [[ "$output" == *"Name: Pat"* ]]
  [[ "$output" != *topsecret* ]]
}
@test "dispatch as dispatch <cmd> works" {
  run "$BATS_TEST_TMPDIR/bin/dispatch" user
  [ "$status" -eq 0 ]
  [[ "$output" == *"Callsign:"* ]]
}
@test "amrron bogus prints usage listing commands and exits 2" {
  run "$BATS_TEST_TMPDIR/bin/amrron" bogus
  [ "$status" -eq 2 ]
  [[ "$output" == *"amrron user"* ]]
}
@test "amrron with no args prints usage on stdout with summaries, exit 0" {
  run --separate-stderr "$BATS_TEST_TMPDIR/bin/amrron"
  [ "$status" -eq 0 ]
  [[ "$output" == *"amrron user"*"Show or change"* ]]
  [ -z "$stderr" ]
}
@test "amrron help / --version create no folders" {
  fresh="$BATS_TEST_TMPDIR/fresh"
  local -a invocations=("help" "-h" "--help" "--version" "help update" "radio --help")
  for f in "$REPO_ROOT"/cmd/*.sh "$REPO_ROOT"/addons/*/cmd/*.sh; do [ -f "$f" ] || continue; n="${f##*/}"; invocations+=("${n%.sh} --help" "${n%.sh} -h" "help ${n%.sh}"); done
  for a in "${invocations[@]}"; do
    # shellcheck disable=SC2086  # $a is "word word" on purpose
    run env HOME="$fresh/h" XDG_CONFIG_HOME="$fresh/c" XDG_DATA_HOME="$fresh/d" \
      XDG_STATE_HOME="$fresh/s" XDG_CACHE_HOME="$fresh/k" "$BATS_TEST_TMPDIR/bin/amrron" $a
    [ "$status" -eq 0 ] || { echo "amrron $a: status $status: $output"; return 1; }
    [ ! -e "$fresh" ] || { echo "amrron $a created folders"; return 1; }
  done
}
@test "amrron help <command> shows that command's own help; unknown topic shows the list" {
  run "$BATS_TEST_TMPDIR/bin/amrron" help update
  [ "$status" -eq 0 ]
  [[ "$output" == *"Usage: amrron update"* ]]
  run "$BATS_TEST_TMPDIR/bin/amrron" help nonesuch
  [ "$status" -eq 0 ]
  [[ "$output" == *"Commands:"* ]]
}
@test "amrron rejects a leading dash with Unknown option, exit 2" {
  run "$BATS_TEST_TMPDIR/bin/amrron" --bogus
  [ "$status" -eq 2 ]
  [[ "$output" == *"Unknown option: --bogus"* ]]
  run "$BATS_TEST_TMPDIR/bin/amrron" -x
  [ "$status" -eq 2 ]
}
@test "usage columns line up on the longest command name" {
  run "$BATS_TEST_TMPDIR/bin/amrron" help
  longest=0
  for f in "$REPO_ROOT"/cmd/*.sh "$REPO_ROOT"/addons/*/cmd/*.sh; do [ -f "$f" ] || continue; n="${f##*/}"; n="${n%.sh}"; [ "${#n}" -le "$longest" ] || longest="${#n}"; done
  # every summary starts at the same column: prefix + longest name + 2 spaces
  seen=0
  while IFS= read -r l; do
    [[ "$l" == "  amrron "* ]] || continue
    seen=$((seen + 1))
    d="${l:$((2 + 7 + longest + 2))}"
    { [ "${d:0:1}" != " " ] && [ -n "$d" ] && [ "${l:$((2 + 7 + longest)):2}" = "  " ]; } || { echo "bad line: $l"; return 1; }
  done <<< "$output"
  [ "$seen" -ge 1 ]
}
@test "every cmd/*.sh (and add-on command) has a '# summary:' comment on line 2" {
  for f in "$REPO_ROOT"/cmd/*.sh "$REPO_ROOT"/addons/*/cmd/*.sh; do [ -f "$f" ] || continue;
    [[ "$(sed -n 2p "$f")" == "# summary: "?* ]] || { echo "no summary on line 2 of $f"; return 1; }
  done
}
@test "every cmd summary starts with a capital letter" {
  for f in "$REPO_ROOT"/cmd/*.sh "$REPO_ROOT"/addons/*/cmd/*.sh; do [ -f "$f" ] || continue;
    [[ "$(sed -n 2p "$f")" == "# summary: "[A-Z]* ]] || { echo "summary of $f starts lower-case"; return 1; }
  done
}
@test "amrron help / -h / --help print usage and exit 0" {
  for a in help -h --help; do
    run "$BATS_TEST_TMPDIR/bin/amrron" "$a"
    [ "$status" -eq 0 ]
    [[ "$output" == *"amrron user"*"Show or change"* ]]
  done
}
@test "amrron --version prints the version" {
  run "$BATS_TEST_TMPDIR/bin/amrron" --version
  [ "$status" -eq 0 ]
  # a release tag, dev-<commit>, or (no git checkout here) brand.sh's constant
  [[ "$output" =~ ^v[0-9]+\.[0-9]+\.[0-9]+(\.[0-9]+)?$ ]] || [[ "$output" =~ ^dev-[0-9a-f]{8}$ ]] || [ "$output" = "$XX_VERSION" ]
}
@test "legacy xx-user basename is no longer supported: usage, exit 2" {
  run "$BATS_TEST_TMPDIR/bin/xx-user"
  [ "$status" -eq 2 ]
  [[ "$output" == *"amrron user"* ]]
}
@test "amrron rejects a subcommand with path characters, exit 2" {
  run "$BATS_TEST_TMPDIR/bin/amrron" ../lib/core
  [ "$status" -eq 2 ]
}
@test "amrron user --edit prompts, saves, and re-renders the installed apps' configs" {
  # bin/dispatch loads lib/template.sh, so the real template_render_all runs: an app with
  # an ok state row gets its config written with the new callsign.
  state_set js8call 1.0 apt ok
  run bash -c "XX_UI=plain; printf 'kd7abc\ncn87up\nPat\n' | '$BATS_TEST_TMPDIR/bin/amrron' user --edit"
  [ "$status" -eq 0 ]
  grep -qx 'MyCall=KD7ABC' "$XDG_CONFIG_HOME/JS8Call.ini"
  XX_CALL="" XX_GRID="" XX_NAME_OP=""
  id_load
  [ "$XX_CALL" = KD7ABC ]; [ "$XX_GRID" = CN87up ]
}
@test "amrron user --edit cancelled on first run saves nothing, exits 1" {
  run "$BATS_TEST_TMPDIR/bin/amrron" user --edit < /dev/null
  [ "$status" -eq 1 ]
  [ ! -e "$XX_CONFIG_DIR/user.conf" ]
}
@test "amrron user --set-winlink-password stores the secret" {
  run bash -c "printf 'pw123\n' | '$BATS_TEST_TMPDIR/bin/amrron' user --set-winlink-password"
  [ "$status" -eq 0 ]
  [ "$(secret_get winlink)" = pw123 ]
}
@test "amrron user --set-winlink-password writes the password into Pat's config" {
  XX_CALL=KD7ABC XX_GRID=CN87up XX_NAME_OP=Pat id_save
  state_set pat 1.0 deb ok
  run bash -c "printf 'pw123\n' | '$BATS_TEST_TMPDIR/bin/amrron' user --set-winlink-password"
  [ "$status" -eq 0 ]
  [ "$(jq -r .secure_login_password "$XDG_CONFIG_HOME/pat/config.json")" = pw123 ]
}
@test "amrron user --set-winlink-password: Pat config update failure keeps the secret and says how to retry" {
  XX_CALL=KD7ABC XX_GRID=CN87up XX_NAME_OP=Pat id_save
  state_set pat 1.0 deb ok
  mkdir -p "$XDG_CONFIG_HOME/pat"
  printf '{not json' > "$XDG_CONFIG_HOME/pat/config.json"
  run bash -c "printf 'pw123\n' | '$BATS_TEST_TMPDIR/bin/amrron' user --set-winlink-password"
  [ "$status" -ne 0 ]
  [ "$(secret_get winlink)" = pw123 ]
  [[ "$output" == *"Pat"* ]]
  [[ "$output" == *"amrron user --set-winlink-password"* ]]
}
@test "dispatcher resolves its own repo through the symlink when XX_REPO_DIR is unset" {
  run env -u XX_REPO_DIR "$BATS_TEST_TMPDIR/bin/amrron" user
  [ "$status" -eq 0 ]
  [[ "$output" == *"Callsign:"* ]]
}
@test "callsign: plain forms stay valid" {
  for c in VE7ABC W1AW K7A 2E0ABC 9A1A; do
    run id_valid_call "$c"
    [ "$status" -eq 0 ]; [ "$output" = "$c" ]
  done
}
@test "callsign: portable forms reduce to the base call" {
  for c in KD7ABC/MM KD7ABC/AM KD7ABC/A KD7ABC/B KD7ABC/7 VE7/KD7ABC " kd7abc " VE70/KD7ABC KD7ABC/P/QRP; do
    run id_valid_call "$c"
    [ "$status" -eq 0 ]; [ "$output" = KD7ABC ]
  done
  run id_valid_call W1AW/7
  [ "$output" = W1AW ]
}
@test "callsign: still invalid" {
  for c in KD7 7ABC "" "   " "/" "KD7ABC/"; do
    run id_valid_call "$c"
    [ "$status" -ne 0 ]
  done
}
@test "grid: whitespace is trimmed" {
  run id_valid_grid "  cn87up "
  [ "$status" -eq 0 ]; [ "$output" = CN87up ]
}
@test "secret_get validates its key" {
  run secret_get 'bad key'
  [ "$status" -ne 0 ]
  run secret_get ''
  [ "$status" -ne 0 ]
}
@test "amrron user --set-winlink-password with empty value fails without Saved" {
  run bash -c "printf '\n' | '$BATS_TEST_TMPDIR/bin/amrron' user --set-winlink-password"
  [ "$status" -ne 0 ]
  [[ "$output" != *Saved* ]]
}
@test "amrron user --edit when saving fails exits non-zero without Saved" {
  mkdir "$XX_CONFIG_DIR/user.conf"
  run bash -c "printf 'kd7abc\ncn87\nPat\n' | '$BATS_TEST_TMPDIR/bin/amrron' user --edit"
  [ "$status" -ne 0 ]
  [[ "$output" != *Saved* ]]
}
@test "amrron user rejects unknown and extra arguments with exit 2" {
  run "$BATS_TEST_TMPDIR/bin/amrron" user --bogus
  [ "$status" -eq 2 ]
  run "$BATS_TEST_TMPDIR/bin/amrron" user --edit extra
  [ "$status" -eq 2 ]
  run "$BATS_TEST_TMPDIR/bin/amrron" user extra
  [ "$status" -eq 2 ]
}
@test "dispatcher: name without the prefix is unknown, exit 2" {
  ln -s "$REPO_ROOT/bin/dispatch" "$BATS_TEST_TMPDIR/bin/user"
  run "$BATS_TEST_TMPDIR/bin/user"
  [ "$status" -eq 2 ]
  [[ "$output" == *Usage* ]]
}
@test "dispatcher: command file without cmd_main gives a friendly error, exit 70" {
  mkdir -p "$BATS_TEST_TMPDIR/repo"
  cp -R "$REPO_ROOT/lib" "$REPO_ROOT/bin" "$BATS_TEST_TMPDIR/repo/"
  mkdir "$BATS_TEST_TMPDIR/repo/cmd"
  echo '# nothing' > "$BATS_TEST_TMPDIR/repo/cmd/empty.sh"
  ln -s "$BATS_TEST_TMPDIR/repo/bin/dispatch" "$BATS_TEST_TMPDIR/repo/amrron"
  run env XX_REPO_DIR="$BATS_TEST_TMPDIR/repo" "$BATS_TEST_TMPDIR/repo/amrron" empty
  [ "$status" -eq 70 ]
  [[ "$output" == *"cmd_main"* ]]
}

@test "secret_put: stores a value without asking (mode 600, keeps other keys); bad name or empty value is an Error" {
  secret_put winlink 'one two' < /dev/null
  secret_put amrronnet_name net1 < /dev/null
  [ "$(secret_get winlink)" = "one two" ]
  [ "$(secret_get amrronnet_name)" = net1 ]
  [ "$(stat -c %a "$XX_CONFIG_DIR/secrets.conf")" = 600 ]
  run -1 --separate-stderr secret_put 'bad-name' x
  [ "$stderr" = "Error: secret names may only use letters, digits and underscores." ]
  run -1 --separate-stderr secret_put winlink ""
  [[ "$stderr" == "Error: the secret was empty"* ]]
  [ "$(secret_get winlink)" = "one two" ]
  run -1 grep -rq 'one two' "$XX_LOG_DIR"
}

# ---- no callsign yet (NOCALL) and no grid ----
@test "nocall: id_norm_call turns blank or nocall (any case, spaces) into NOCALL" {
  run id_norm_call ""; [ "$status" -eq 0 ]; [ "$output" = NOCALL ]
  run id_norm_call "   "; [ "$status" -eq 0 ]; [ "$output" = NOCALL ]
  run id_norm_call " nocall "; [ "$status" -eq 0 ]; [ "$output" = NOCALL ]
  run id_norm_call NoCall; [ "$status" -eq 0 ]; [ "$output" = NOCALL ]
  run id_norm_call kd7abc/p; [ "$status" -eq 0 ]; [ "$output" = KD7ABC ]
  run id_norm_call KD7; [ "$status" -ne 0 ]
}
@test "nocall: id_norm_grid accepts a blank grid, still checks a typed one" {
  run id_norm_grid ""; [ "$status" -eq 0 ]; [ -z "$output" ]
  run id_norm_grid "  "; [ "$status" -eq 0 ]; [ -z "$output" ]
  run id_norm_grid cn87up; [ "$status" -eq 0 ]; [ "$output" = CN87up ]
  run id_norm_grid ZZ99; [ "$status" -ne 0 ]
}
@test "nocall: id_is_nocall is true for NOCALL and for no callsign at all" {
  id_is_nocall NOCALL
  id_is_nocall ""
  run id_is_nocall KD7ABC; [ "$status" -ne 0 ]
}
@test "nocall: id_prompt says blank is fine, and blank answers give NOCALL and no grid" {
  XX_CALL="" XX_GRID="" XX_NAME_OP=""
  run id_prompt <<< $'\n\nPat'
  [ "$status" -eq 0 ]
  [[ "$output" == *"Callsign (leave blank if you don't have one yet)"* ]]
  [[ "$output" == *"Grid square (leave blank if you don't know it"*"amrron grid"* ]]
  XX_CALL="" XX_GRID="" XX_NAME_OP=""
  id_prompt <<< $'\n\nPat' >/dev/null 2>&1
  [ "$XX_CALL" = NOCALL ]; [ -z "$XX_GRID" ]; [ "$XX_NAME_OP" = Pat ]
}
@test "nocall: typing nocall in any case gives NOCALL" {
  XX_CALL="" XX_GRID="" XX_NAME_OP=""
  id_prompt <<< $' NoCall \ncn87\nPat' >/dev/null 2>&1
  [ "$XX_CALL" = NOCALL ]; [ "$XX_GRID" = CN87 ]
}
@test "nocall: re-running the questions keeps NOCALL and a blank grid when Enter is pressed" {
  XX_CALL=NOCALL XX_GRID="" XX_NAME_OP=Pat
  id_prompt <<< $'\n\n\n' >/dev/null 2>&1
  [ "$XX_CALL" = NOCALL ]; [ -z "$XX_GRID" ]; [ "$XX_NAME_OP" = Pat ]
}
@test "nocall: user --edit with blank answers saves NOCALL and a blank grid, and shows the listen-only note" {
  run "$REPO_ROOT/bin/dispatch" user --edit <<< $'\n\nPat'
  [ "$status" -eq 0 ]
  grep -qx 'XX_CALL=NOCALL' "$XX_CONFIG_DIR/user.conf"
  grep -qx 'XX_GRID=' "$XX_CONFIG_DIR/user.conf"
  [[ "$output" == *"No callsign set: the radio apps are set up to listen only. Don't transmit until you have a license and have run: amrron user --edit"* ]]
}
@test "nocall: user shows NOCALL as no callsign yet" {
  printf 'XX_CALL=NOCALL\nXX_GRID=\nXX_NAME_OP=Pat\n' > "$XX_CONFIG_DIR/user.conf"
  run "$REPO_ROOT/bin/dispatch" user
  [ "$status" -eq 0 ]
  [[ "$output" == *"Callsign: NOCALL (none yet: listen only)"* ]]
  [[ "$output" == *"Grid: (not set)"* ]]
}
@test "nocall M1: N0CALL (zero) is taken as no callsign too" {
  run id_norm_call n0call; [ "$status" -eq 0 ]; [ "$output" = NOCALL ]
}
@test "nocall: typing none at the grid question clears a saved grid" {
  XX_CALL=KD7ABC XX_GRID=CN87 XX_NAME_OP=Pat
  run id_prompt <<< $'\nnone\n\n'
  [[ "$output" == *"type none to clear it"* ]]
  id_prompt <<< $'\n NONE \n\n' >/dev/null 2>&1
  [ "$XX_CALL" = KD7ABC ]; [ -z "$XX_GRID" ]
}
@test "nocall M8: going from NOCALL to a real callsign points at the Winlink password" {
  printf 'XX_CALL=NOCALL\nXX_GRID=CN87\nXX_NAME_OP=Pat\n' > "$XX_CONFIG_DIR/user.conf"
  run "$REPO_ROOT/bin/dispatch" user --edit <<< $'kd7abc\n\n\n'
  [ "$status" -eq 0 ]
  [[ "$output" == *"amrron user --set-winlink-password"* ]]
  run "$REPO_ROOT/bin/dispatch" user --edit <<< $'w1aw\n\n\n'
  [[ "$output" != *"set-winlink-password"* ]]
}
@test "nocall I1: a blank grid gets the made-up-grid note from user --edit" {
  run "$REPO_ROOT/bin/dispatch" user --edit <<< $'kd7abc\n\nPat'
  [ "$status" -eq 0 ]
  [[ "$output" == *"No grid square set: ARIM, gARIM and vARIM send a made-up grid (DM65)"* ]]
  run "$REPO_ROOT/bin/dispatch" user --edit <<< $'\ncn87\n\n'
  [[ "$output" != *"No grid square set"* ]]
}
