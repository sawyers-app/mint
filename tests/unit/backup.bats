#!/usr/bin/env bats
# amrron backup / amrron restore (Phase 1.1 item 26).
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  source "$REPO_ROOT/lib/ui.sh"
  source "$REPO_ROOT/lib/backup.sh"
  xx_paths_init
  log_init
  export XX_UI=plain USER=tester
  C="${XDG_CONFIG_HOME}"
  mkdir -p "$HOME/.fldigi" "$HOME/.flrig" "$HOME/.nbems/CUSTOM" "$C/pat" "$C/direwolf" "$C/conky" \
           "$HOME/.ssh" "$HOME/.gnupg/private-keys-v1.d" "$HOME/.reticulum/storage" \
           "$XDG_DATA_HOME/pat/mailbox/N0CALL/in" "$XX_DATA_DIR/wine/vara/drive_c/VARA" \
           "$XX_DATA_DIR/wine/vara/drive_c/VARA FM"
  printf 'XX_CALL=N0CALL\nXX_GRID=EM48\n' > "$XX_CONFIG_DIR/user.conf"
  printf 'XX_RIG_MODEL=1\n' > "$XX_CONFIG_DIR/radio.conf"
  (umask 077; printf 'winlink=hunter2\n' > "$XX_CONFIG_DIR/secrets.conf")
  printf '<FLDIGI/>\n' > "$HOME/.fldigi/fldigi_def.xml"
  printf 'trace\n' > "$HOME/.fldigi/trace.txt"
  printf 'rig\n' > "$HOME/.flrig/IC-7300.prefs"
  printf 'form\n' > "$HOME/.nbems/CUSTOM/form.html"
  printf '[Configuration]\nMyCall=N0CALL\n' > "$C/JS8Call.ini"
  printf '[Configuration]\nMyCall=N0CALL\n' > "$C/WSJT-X.ini"
  printf '{"mycall":"N0CALL","secure_login_password":"hunter2","locator":"EM48"}\n' > "$C/pat/config.json"
  printf 'MYCALL N0CALL\n' > "$C/direwolf/direwolf.conf"
  printf 'conky\n' > "$C/conky/$XX_NAME.conf"
  printf 'msg\n' > "$XDG_DATA_HOME/pat/mailbox/N0CALL/in/ABC.b2f"
  printf '[Setup]\nRegistration=1\n' > "$XX_DATA_DIR/wine/vara/drive_c/VARA/VARA.ini"
  printf '[Setup]\n' > "$XX_DATA_DIR/wine/vara/drive_c/VARA FM/VARAFM.ini"
  printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGq0 me\n' > "$HOME/.ssh/authorized_keys"
  printf 'Host radio\n' > "$HOME/.ssh/config"
  printf 'PRIVATE KEY\n' > "$HOME/.ssh/id_ed25519"
  printf 'GPG PRIVATE\n' > "$HOME/.gnupg/private-keys-v1.d/abc.key"
  printf 'IDENTITY\n' > "$HOME/.reticulum/storage/identity"
  OUT="$BATS_TEST_TMPDIR/out.tar.gz"
}

members() { tar -tzf "$1"; }

@test "backup: radio/app settings in, private keys, secrets, logs and Reticulum out; file mode 600" {
  run backup_create "$OUT" 0 0
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$OUT")" = 600 ]
  run members "$OUT"
  for m in .config/amrron/user.conf .config/amrron/radio.conf .fldigi/fldigi_def.xml .flrig/IC-7300.prefs \
           .nbems/CUSTOM/form.html .config/JS8Call.ini .config/WSJT-X.ini .config/pat/config.json \
           .config/direwolf/direwolf.conf ".config/conky/$XX_NAME.conf" .local/share/pat/mailbox/N0CALL/in/ABC.b2f \
           ".local/share/$XX_NAME/wine/vara/drive_c/VARA/VARA.ini" ".local/share/$XX_NAME/wine/vara/drive_c/VARA FM/VARAFM.ini" \
           .ssh/authorized_keys .ssh/config "$XX_NAME-backup.txt"; do
    printf '%s\n' "$output" | grep -qxF -- "$m" || { echo "missing $m"; false; }
  done
  for m in .config/amrron/secrets.conf .ssh/id_ed25519 .gnupg/private-keys-v1.d/abc.key .fldigi/trace.txt .reticulum/storage/identity; do
    if printf '%s\n' "$output" | grep -qxF -- "$m"; then echo "should not contain $m"; false; fi
  done
  [ "$(tar -xzOf "$OUT" "$XX_NAME-backup.txt" | grep -c '^secrets=no$')" -eq 1 ]
}

@test "backup: only regular files are archived (no directories, no symlinks)" {
  ln -s /etc/passwd "$HOME/.fldigi/link"
  backup_create "$OUT" 0 0
  run -1 bash -c "LC_ALL=C tar -tvzf '$OUT' | grep -v '^-'"
  run members "$OUT"
  [[ "$output" != *".fldigi/link"* ]]
}

@test "backup: without --with-secrets the Winlink password is blanked in Pat's settings" {
  backup_create "$OUT" 0 0
  run tar -xzOf "$OUT" .config/pat/config.json
  [[ "$output" != *hunter2* ]]
  [[ "$output" == *'"mycall": "N0CALL"'* || "$output" == *'"mycall":"N0CALL"'* ]]
  # the real file is untouched
  grep -q hunter2 "$C/pat/config.json"
}

@test "backup --with-secrets: password store and Pat password included, with a warning" {
  run backup_create "$OUT" 1 0
  [ "$status" -eq 0 ]
  assert_output --partial "password"
  members "$OUT" | grep -qx .config/amrron/secrets.conf
  tar -xzOf "$OUT" .config/pat/config.json | grep -q hunter2
  [ "$(tar -xzOf "$OUT" "$XX_NAME-backup.txt" | grep -c '^secrets=yes$')" -eq 1 ]
}

@test "backup --with-gpg: ~/.gnupg included (private keys) with a plain warning; sockets skipped" {
  run backup_create "$OUT" 0 1
  [ "$status" -eq 0 ]
  assert_output --partial "PRIVATE"
  members "$OUT" | grep -qx .gnupg/private-keys-v1.d/abc.key
  [ "$(tar -xzOf "$OUT" "$XX_NAME-backup.txt" | grep -c '^gnupg=yes$')" -eq 1 ]
}

@test "backup: covers every app config file the templates write" {
  source "$REPO_ROOT/lib/template.sh"
  export XX_T_FLRIG_RIG=IC-7300
  local tmpl app dest rel covered item
  while IFS='|' read -r tmpl app dest; do
    rel="${dest#"$HOME"/}"
    covered=0
    while IFS= read -r item; do
      item="${item#"$HOME"/}"
      case "$rel" in "$item"|"$item"/*) covered=1 ;; esac
    done < <(_bk_items 1)
    [ "$covered" = 1 ] || { echo "not backed up: $dest ($tmpl)"; false; }
  done < <(_tpl_table)
}

@test "backup: refuses to overwrite an existing file" {
  : > "$OUT"
  run backup_create "$OUT" 0 0
  [ "$status" -eq 1 ]
  assert_output --partial "already exists"
  [ ! -s "$OUT" ]
}

@test "backup: a missing destination folder fails with a fix" {
  run backup_create "$BATS_TEST_TMPDIR/nope/out.tar.gz" 0 0
  [ "$status" -eq 1 ]
  assert_output --partial "Fix"
}

@test "backup: nothing to back up is a clear failure" {
  rm -rf "$HOME/.fldigi" "$HOME/.flrig" "$HOME/.nbems" "$C/pat" "$C/direwolf" "$C/conky" "$HOME/.ssh" \
         "$XDG_DATA_HOME/pat" "$XX_DATA_DIR/wine" "$C/JS8Call.ini" "$C/WSJT-X.ini" "$XX_CONFIG_DIR"/*
  run backup_create "$OUT" 0 0
  [ "$status" -eq 1 ]
  assert_output --partial "Nothing to back up"
  [ ! -e "$OUT" ]
}

@test "restore: puts files back, shows what it overwrites, keeps a pre-restore backup" {
  backup_create "$OUT" 0 0
  printf 'CHANGED\n' > "$C/JS8Call.ini"
  rm -f "$HOME/.fldigi/fldigi_def.xml"
  run backup_restore "$OUT" 1
  [ "$status" -eq 0 ]
  assert_output --partial ".config/JS8Call.ini"
  grep -q 'MyCall=N0CALL' "$C/JS8Call.ini"
  [ -f "$HOME/.fldigi/fldigi_def.xml" ]
  [ ! -e "$HOME/$XX_NAME-backup.txt" ]
  pre="$(ls "$XX_DATA_DIR"/backups/pre-restore-*.tar.gz)"
  [ "$(stat -c %a "$pre")" = 600 ]
  tar -xzOf "$pre" .config/JS8Call.ini | grep -q CHANGED
  assert_output --partial "$pre"
}

@test "restore: the pre-restore backup can itself be restored (undo)" {
  backup_create "$OUT" 0 0
  printf 'CHANGED\n' > "$C/JS8Call.ini"
  backup_restore "$OUT" 1
  pre="$(ls "$XX_DATA_DIR"/backups/pre-restore-*.tar.gz)"
  backup_restore "$pre" 1
  grep -q CHANGED "$C/JS8Call.ini"
}

@test "restore: answering no changes nothing" {
  backup_create "$OUT" 0 0
  printf 'CHANGED\n' > "$C/JS8Call.ini"
  run backup_restore "$OUT" 0 <<< "n"
  [ "$status" -eq 0 ]
  assert_output --partial "Nothing was restored"
  grep -q CHANGED "$C/JS8Call.ini"
  [ ! -d "$XX_DATA_DIR/backups" ] || [ -z "$(ls "$XX_DATA_DIR/backups")" ]
}

@test "restore: answering yes restores" {
  backup_create "$OUT" 0 0
  printf 'CHANGED\n' > "$C/JS8Call.ini"
  run backup_restore "$OUT" 0 <<< "y"
  [ "$status" -eq 0 ]
  grep -q 'MyCall=N0CALL' "$C/JS8Call.ini"
}

@test "restore: nothing overwritten means no pre-restore backup" {
  backup_create "$OUT" 0 0
  mkdir "$BATS_TEST_TMPDIR/newhome"
  export HOME="$BATS_TEST_TMPDIR/newhome"
  run backup_restore "$OUT" 1
  [ "$status" -eq 0 ]
  [ -f "$HOME/.config/JS8Call.ini" ]
  [ ! -d "$XX_DATA_DIR/backups" ] || [ -z "$(ls "$XX_DATA_DIR/backups")" ]
}

@test "restore: without secrets in the backup, says how to enter the Winlink password again" {
  backup_create "$OUT" 0 0
  run backup_restore "$OUT" 1
  assert_output --partial "user --set-winlink-password"
}

@test "restore: secrets come back private (600) and ~/.gnupg comes back 700" {
  backup_create "$OUT" 1 1
  rm -rf "$HOME/.gnupg" "$XX_CONFIG_DIR/secrets.conf"
  backup_restore "$OUT" 1
  [ "$(stat -c %a "$XX_CONFIG_DIR/secrets.conf")" = 600 ]
  [ "$(stat -c %a "$HOME/.gnupg")" = 700 ]
  [ -f "$HOME/.gnupg/private-keys-v1.d/abc.key" ]
}

_evil() {  # _evil <name> <tar args...>: build an archive with our manifest plus extra members
  local d="$BATS_TEST_TMPDIR/evil"
  mkdir -p "$d"
  printf 'format=1\n' > "$d/$XX_NAME-backup.txt"
  EVIL="$BATS_TEST_TMPDIR/$1.tar.gz"; shift
  (cd "$d" && "$@")
}

@test "restore: refuses a file that is not one of our backups" {
  tar -czf "$BATS_TEST_TMPDIR/other.tar.gz" -C "$HOME" .fldigi/fldigi_def.xml
  run backup_restore "$BATS_TEST_TMPDIR/other.tar.gz" 1
  [ "$status" -eq 1 ]
  assert_output --partial "not a $XX_NAME backup"
}

@test "restore: refuses absolute paths, '..' and symlinks inside the archive" {
  _evil abs tar -czf "$BATS_TEST_TMPDIR/abs.tar.gz" -P "$XX_NAME-backup.txt" "$HOME/.ssh/config"
  run backup_restore "$EVIL" 1
  [ "$status" -eq 1 ]
  assert_output --partial "unsafe"
  _evil dots bash -c "printf x > x && tar -czf '$BATS_TEST_TMPDIR/dots.tar.gz' --transform 's,^x\$,sub/../../x,' '$XX_NAME-backup.txt' x"
  tar -tzf "$EVIL" | grep -qxF 'sub/../../x'
  run backup_restore "$EVIL" 1
  [ "$status" -eq 1 ]
  assert_output --partial "unsafe"
  _evil link bash -c "ln -sf /etc lnk && tar -czf '$BATS_TEST_TMPDIR/link.tar.gz' '$XX_NAME-backup.txt' lnk"
  run backup_restore "$EVIL" 1
  [ "$status" -eq 1 ]
  assert_output --partial "unsafe"
  [ ! -e "$HOME/lnk" ]
}

@test "restore: a missing or damaged file fails with a fix" {
  run backup_restore "$BATS_TEST_TMPDIR/none.tar.gz" 1
  [ "$status" -eq 1 ]
  assert_output --partial "Fix"
  printf 'garbage' > "$BATS_TEST_TMPDIR/bad.tar.gz"
  run backup_restore "$BATS_TEST_TMPDIR/bad.tar.gz" 1
  [ "$status" -eq 1 ]
  assert_output --partial "Fix"
}

@test "cmd/backup.sh and cmd/restore.sh: summary lines, options, bad input exits 2" {
  [[ "$(sed -n 2p "$REPO_ROOT/cmd/backup.sh")" == "# summary: "[A-Z]* ]]
  [[ "$(sed -n 2p "$REPO_ROOT/cmd/restore.sh")" == "# summary: "[A-Z]* ]]
  export XX_REPO_DIR="$REPO_ROOT"
  run "$REPO_ROOT/bin/dispatch" backup --help
  [ "$status" -eq 0 ]
  assert_output --partial "--with-secrets"
  assert_output --partial "--with-gpg"
  run "$REPO_ROOT/bin/dispatch" restore --help
  [ "$status" -eq 0 ]
  run -2 "$REPO_ROOT/bin/dispatch" backup --bogus
  run -2 "$REPO_ROOT/bin/dispatch" restore
  run -2 "$REPO_ROOT/bin/dispatch" restore a b
}

@test "amrron backup then amrron restore --yes through the dispatcher" {
  export XX_REPO_DIR="$REPO_ROOT"
  run "$REPO_ROOT/bin/dispatch" backup --output "$OUT"
  [ "$status" -eq 0 ]
  [ -f "$OUT" ]
  printf 'CHANGED\n' > "$C/JS8Call.ini"
  run "$REPO_ROOT/bin/dispatch" restore --yes "$OUT"
  [ "$status" -eq 0 ]
  grep -q 'MyCall=N0CALL' "$C/JS8Call.ini"
}

@test "amrron backup with no --output writes a dated file in the home folder" {
  export XX_REPO_DIR="$REPO_ROOT"
  run "$REPO_ROOT/bin/dispatch" backup
  [ "$status" -eq 0 ]
  ls "$HOME/$XX_NAME"-backup-*.tar.gz
}

@test "amrron restore re-applies the stored Winlink password to Pat after a backup without secrets" {
  export XX_REPO_DIR="$REPO_ROOT"
  source "$REPO_ROOT/lib/state.sh"
  state_set pat 0.16.0 deb ok
  "$REPO_ROOT/bin/dispatch" backup --output "$OUT"
  run "$REPO_ROOT/bin/dispatch" restore --yes "$OUT"
  [ "$status" -eq 0 ]
  grep -q hunter2 "$C/pat/config.json"
  [[ "$output" != *"set-winlink-password"* ]]
}
