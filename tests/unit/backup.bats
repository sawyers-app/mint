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
           "$XX_DATA_DIR/wine/vara/drive_c/VARA FM" "$HOME/.reticulum/storage/cache" \
           "$HOME/arim" "$HOME/garim" "$HOME/varim" "$C/G8BPQ"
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
  printf 'TRANSPORT\n' > "$HOME/.reticulum/storage/transport_identity"
  printf 'cached\n' > "$HOME/.reticulum/storage/cache/x"
  printf '[reticulum]\n  network_name = secret\n' > "$HOME/.reticulum/config"
  printf 'ini\n' > "$HOME/arim/arim.ini"
  printf 'log\n' > "$HOME/arim/arim.log"
  printf 'ini\n' > "$HOME/garim/garim.ini"
  printf 'ini\n' > "$HOME/varim/varim.ini"
  printf 'ini\n' > "$C/G8BPQ/QtTermTCP.ini"
  OUT="$BATS_TEST_TMPDIR/out.tar.gz"
}

members() { tar -tzf "$1"; }

@test "backup: radio/app settings in, private keys, secrets, VARA licence, logs and Reticulum out; file mode 600" {
  run backup_create "$OUT" 0 0
  [ "$status" -eq 0 ]
  assert_output --partial "Left out"
  assert_output --partial "VARA"
  assert_output --partial "Reticulum"
  assert_output --partial "QtTermTCP"
  assert_output --partial "--with-secrets"
  assert_output --partial "--with-gpg"
  assert_output --partial "SSH private keys"
  [ "$(stat -c %a "$OUT")" = 600 ]
  run members "$OUT"
  for m in .config/amrron/user.conf .config/amrron/radio.conf .fldigi/fldigi_def.xml .flrig/IC-7300.prefs \
           .nbems/CUSTOM/form.html .config/JS8Call.ini .config/WSJT-X.ini .config/pat/config.json \
           .config/direwolf/direwolf.conf ".config/conky/$XX_NAME.conf" .local/share/pat/mailbox/N0CALL/in/ABC.b2f \
           arim/arim.ini garim/garim.ini varim/varim.ini \
           .ssh/authorized_keys .ssh/config "$XX_NAME-backup.txt"; do
    printf '%s\n' "$output" | grep -qxF -- "$m" || { echo "missing $m"; false; }
  done
  for m in .config/amrron/secrets.conf .ssh/id_ed25519 .gnupg/private-keys-v1.d/abc.key .fldigi/trace.txt arim/arim.log \
           .reticulum/storage/identity .reticulum/storage/transport_identity .reticulum/config .config/G8BPQ/QtTermTCP.ini \
           ".local/share/$XX_NAME/wine/vara/drive_c/VARA/VARA.ini" ".local/share/$XX_NAME/wine/vara/drive_c/VARA FM/VARAFM.ini"; do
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

@test "backup --with-secrets: passwords, VARA licence and Reticulum identities/config included, with a warning" {
  run backup_create "$OUT" 1 0
  [ "$status" -eq 0 ]
  assert_output --partial "password"
  assert_output --partial "VARA"
  assert_output --partial "Reticulum"
  members "$OUT" | grep -qx .config/amrron/secrets.conf
  for m in .reticulum/config .reticulum/storage/identity .reticulum/storage/transport_identity .config/G8BPQ/QtTermTCP.ini \
           ".local/share/$XX_NAME/wine/vara/drive_c/VARA/VARA.ini" ".local/share/$XX_NAME/wine/vara/drive_c/VARA FM/VARAFM.ini"; do
    members "$OUT" | grep -qxF -- "$m" || { echo "missing $m"; false; }
  done
  run -1 bash -c "tar -tzf '$OUT' | grep -q 'reticulum/storage/cache'"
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
    done < <(_bk_items 1 1)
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
         "$XDG_DATA_HOME/pat" "$XX_DATA_DIR/wine" "$C/JS8Call.ini" "$C/WSJT-X.ini" "$XX_CONFIG_DIR"/* \
         "$HOME/arim" "$HOME/garim" "$HOME/varim" "$C/G8BPQ"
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
  export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share" XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
  xx_paths_init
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


@test "backup --output <folder> saves a dated file inside that folder" {
  mkdir "$BATS_TEST_TMPDIR/stick"
  run backup_create "$BATS_TEST_TMPDIR/stick" 0 0
  [ "$status" -eq 0 ]
  ls "$BATS_TEST_TMPDIR/stick/$XX_NAME"-backup-*.tar.gz
  [ "$(ls -A "$BATS_TEST_TMPDIR/stick" | wc -l)" -eq 1 ]
}

@test "backup to a drive that cannot keep files private (FAT32 stick): saved, with a plain warning" {
  mkdir -p "$BATS_TEST_TMPDIR/stick" "$BATS_TEST_TMPDIR/fakebin"
  real="$(command -v chmod)"
  # chmod on the stick fails like FAT32/exFAT does (EPERM); everywhere else it works.
  printf '#!/bin/bash\nfor a; do case "$a" in %s/*) echo "chmod: Operation not permitted" >&2; exit 1 ;; esac; done\nexec %s "$@"\n' \
    "$BATS_TEST_TMPDIR/stick" "$real" > "$BATS_TEST_TMPDIR/fakebin/chmod"
  "$real" +x "$BATS_TEST_TMPDIR/fakebin/chmod"
  PATH="$BATS_TEST_TMPDIR/fakebin:$PATH" run backup_create "$BATS_TEST_TMPDIR/stick/b.tar.gz" 1 0
  [ "$status" -eq 0 ]
  [ -s "$BATS_TEST_TMPDIR/stick/b.tar.gz" ]
  assert_output --partial "cannot keep the file private"
  [[ "$output" != *"Only you can read this file"* ]]
  [ "$(ls -A "$BATS_TEST_TMPDIR/stick" | wc -l)" -eq 1 ]
}

@test "restore: refuses files a backup can never contain (.bashrc, autostart, ~/.local/bin)" {
  printf 'echo safe\n' > "$HOME/.bashrc"
  for evil in .bashrc .config/autostart/x.desktop .local/bin/x; do
    _evil "plant$RANDOM" bash -c "mkdir -p \"\$(dirname '$evil')\" && printf 'evil\n' > '$evil' && tar -czf '$BATS_TEST_TMPDIR/plant.tar.gz' '$XX_NAME-backup.txt' '$evil'"
    run backup_restore "$BATS_TEST_TMPDIR/plant.tar.gz" 1
    [ "$status" -eq 1 ]
    assert_output --partial "unsafe"
  done
  [ "$(cat "$HOME/.bashrc")" = "echo safe" ]
  [ ! -e "$HOME/.config/autostart/x.desktop" ]
  [ ! -e "$HOME/.local/bin/x" ]
}

@test "restore: warns to restore only backups you made yourself" {
  backup_create "$OUT" 0 0
  run backup_restore "$OUT" 1
  assert_output --partial "made yourself"
}

@test "restore: SSH keys are merged, never removed (no lock-out with key-only SSH)" {
  backup_create "$OUT" 0 0
  printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINEWKEY now\n' > "$HOME/.ssh/authorized_keys"
  run backup_restore "$OUT" 0 <<< $'y\ny'
  [ "$status" -eq 0 ]
  grep -q 'INEWKEY now' "$HOME/.ssh/authorized_keys"
  grep -q 'AAAAIGq0 me' "$HOME/.ssh/authorized_keys"
  [ "$(wc -l < "$HOME/.ssh/authorized_keys")" -eq 2 ]
  assert_output --partial "1 SSH key"
  # restoring again adds nothing twice (and asks nothing about keys)
  backup_restore "$OUT" 0 <<< "y"
  [ "$(wc -l < "$HOME/.ssh/authorized_keys")" -eq 2 ]
}

@test "restore: on a fresh home ~/.ssh comes back 700 and authorized_keys 600" {
  backup_create "$OUT" 0 0
  rm -rf "$HOME/.ssh"
  backup_restore "$OUT" 0 <<< $'y\ny'
  [ "$(stat -c %a "$HOME/.ssh")" = 700 ]
  [ "$(stat -c %a "$HOME/.ssh/authorized_keys")" = 600 ]
  grep -q 'AAAAIGq0 me' "$HOME/.ssh/authorized_keys"
}

@test "restore: Reticulum files come back private; a no-secrets backup mentions the VARA licence" {
  backup_create "$OUT" 1 0
  rm -rf "$HOME/.reticulum"
  backup_restore "$OUT" 1
  [ "$(stat -c %a "$HOME/.reticulum")" = 700 ]
  [ "$(stat -c %a "$HOME/.reticulum/config")" = 600 ]
  [ "$(stat -c %a "$HOME/.reticulum/storage/identity")" = 600 ]
  backup_create "$BATS_TEST_TMPDIR/plain.tar.gz" 0 0
  run backup_restore "$BATS_TEST_TMPDIR/plain.tar.gz" 1
  assert_output --partial "VARA licence key was not in this backup"
}

@test "restore: a safety copy holding secrets is labelled secrets=yes, and says where copies pile up" {
  backup_create "$OUT" 0 0
  run backup_restore "$OUT" 1
  pre="$(ls "$XX_DATA_DIR"/backups/pre-restore-*.tar.gz)"
  tar -xzOf "$pre" .config/pat/config.json | grep -q hunter2
  [ "$(tar -xzOf "$pre" "$XX_NAME-backup.txt" | grep -c '^secrets=yes$')" -eq 1 ]
  assert_output --partial "delete old ones"
}


# ---- fix round 3: SSH key merge hardening, QtTermTCP secret, cleanup on Ctrl+C ----

@test "restore: a current last key with no newline and no comment survives byte for byte (N1)" {
  backup_create "$OUT" 0 0
  printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICUR' > "$HOME/.ssh/authorized_keys"
  run backup_restore "$OUT" 0 <<< $'y\ny'
  [ "$status" -eq 0 ]
  [ "$(sed -n 1p "$HOME/.ssh/authorized_keys")" = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAICUR' ]
  [ "$(sed -n 2p "$HOME/.ssh/authorized_keys")" = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGq0 me' ]
  [ "$(wc -l < "$HOME/.ssh/authorized_keys")" -eq 2 ]
}

@test "restore: CRLF and blank/whitespace lines in the backup's keys are normalised; count is exact (N2)" {
  printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGq0 me\r\n   \r\n\t\nssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOLD old\r\n' > "$HOME/.ssh/authorized_keys"
  backup_create "$OUT" 0 0
  printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIGq0 me\n' > "$HOME/.ssh/authorized_keys"
  run backup_restore "$OUT" 0 <<< $'y\ny'
  [ "$status" -eq 0 ]
  assert_output --partial "1 SSH key(s) added"
  [ "$(wc -l < "$HOME/.ssh/authorized_keys")" -eq 2 ]
  [ "$(sed -n 2p "$HOME/.ssh/authorized_keys")" = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOLD old' ]
  run grep -c $'\r' "$HOME/.ssh/authorized_keys"
  [ "$output" = 0 ]
}

@test "restore: new login keys are listed with type, comment and fingerprint, and need their own yes (N3)" {
  backup_create "$OUT" 0 0
  printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINEWKEY now\n' > "$HOME/.ssh/authorized_keys"
  run backup_restore "$OUT" 0 <<< $'y\nn'
  [ "$status" -eq 0 ]
  assert_output --partial "SHA256:"
  assert_output --partial "me (ED25519)"
  assert_output --partial "could log in"
  run grep -c 'AAAAIGq0 me' "$HOME/.ssh/authorized_keys"
  [ "$output" = 0 ]
}

@test "restore --yes never adds login keys; it says how to add them (N3 ruling)" {
  backup_create "$OUT" 0 0
  printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINEWKEY now\n' > "$HOME/.ssh/authorized_keys"
  run backup_restore "$OUT" 1
  [ "$status" -eq 0 ]
  assert_output --partial "were NOT added"
  assert_output --partial "without --yes"
  [ "$(cat "$HOME/.ssh/authorized_keys")" = 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINEWKEY now' ]
}

@test "restore: a key whose fingerprint cannot be read is still listed by type and comment" {
  backup_create "$OUT" 0 0
  printf 'ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAINEWKEY now\n' > "$HOME/.ssh/authorized_keys"
  SSH_KEYGEN_STUB_RC=1 run backup_restore "$OUT" 0 <<< $'y\nn'
  assert_output --partial "ssh-ed25519"
  assert_output --partial "me"
  assert_output --partial "fingerprint could not be read"
}

@test "restore: privacy modes are set even when adding the keys fails (ordering)" {
  backup_create "$OUT" 1 0
  rm -rf "$HOME/.reticulum" "$HOME/.ssh/authorized_keys"
  mkdir "$HOME/.ssh/authorized_keys"   # adding keys will fail
  run backup_restore "$OUT" 0 <<< $'y\ny'
  [ "$status" -eq 1 ]
  [ "$(stat -c %a "$HOME/.reticulum")" = 700 ]
  [ "$(stat -c %a "$HOME/.reticulum/config")" = 600 ]
}

@test "backup: Ctrl+C mid-backup leaves no stage folder, no cache archive and no .part file (N5)" {
  mkdir -p "$BATS_TEST_TMPDIR/stick" "$BATS_TEST_TMPDIR/fakebin"
  real="$(command -v cp)"
  # Ctrl+C arrives while the archive is copied to the destination.
  printf '#!/bin/bash\ncase "${*: -1}" in *.part.*) kill -INT $PPID ;; esac\nexec %s "$@"\n' "$real" > "$BATS_TEST_TMPDIR/fakebin/cp"
  chmod +x "$BATS_TEST_TMPDIR/fakebin/cp"
  PATH="$BATS_TEST_TMPDIR/fakebin:$PATH" run backup_create "$BATS_TEST_TMPDIR/stick/b.tar.gz" 1 0
  [ "$status" -eq 130 ]
  [ -z "$(ls -A "$BATS_TEST_TMPDIR/stick")" ]
  saved_out="$output"
  run find "$XX_CACHE_DIR" -name 'backup.*' -o -name 'archive.*'
  [ -z "$output" ]
  [[ "$saved_out" == *"nothing was saved"* ]]
}

@test "backup: the caller's INT/TERM traps are the same afterwards" {
  trap 'echo mine' INT
  before_int="$(trap -p INT)" before_term="$(trap -p TERM)"
  backup_create "$OUT" 0 0
  [ "$(trap -p INT)" = "$before_int" ]
  [ "$(trap -p TERM)" = "$before_term" ]
  trap - INT
}

# ---- final whole-branch review ----

@test "final A-M2: the Android phone records (switched-off list, keep list, starting state) are in a default backup" {
  local d="$XX_STATE_DIR/android/0123abcd"
  mkdir -p "$d"
  printf 'com.huub.tiger\tAmRRON list\t0\t1\tdisable\n' > "$d/removed.tsv"
  printf 'com.huub.tiger\n' > "$d/keep.txt"
  printf 'com.huub.tiger\n' > "$d/packages-before.txt"
  run -0 backup_create "$OUT" 0 0
  local rel="${XX_STATE_DIR#"$HOME"/}/android/0123abcd"
  members "$OUT" | grep -qx "$rel/removed.tsv"
  members "$OUT" | grep -qx "$rel/keep.txt"
  members "$OUT" | grep -qx "$rel/packages-before.txt"
  rm -rf "$XX_STATE_DIR/android"
  run -0 backup_restore "$OUT" 1
  [ -f "$d/removed.tsv" ]
}

# ots_home: a small ~/ots as OpenTAK Server leaves it.
ots_home() {
  mkdir -p "$HOME/ots/ca/certs/opentakserver" "$HOME/ots/logs" "$HOME/ots/mediamtx/recordings/cam1"
  (umask 077; printf 'OTS_CA_PASSWORD: x\n' > "$HOME/ots/config.yml")
  printf 'CA KEY\n' > "$HOME/ots/ca/ca-do-not-share.key"
  printf 'CERT\n' > "$HOME/ots/ca/certs/opentakserver/opentakserver.pem"
  printf 'log\n' > "$HOME/ots/logs/opentakserver.log.2026-12-17"
  printf 'video\n' > "$HOME/ots/mediamtx/recordings/cam1/a.mp4"
  printf 'ELF\n' > "$HOME/ots/mediamtx/mediamtx"
  printf 'rtsp: yes\n' > "$HOME/ots/mediamtx/mediamtx.yml"
}

@test "final B-m3: ~/ots goes in only with --with-secrets (no logs, recordings or MediaMTX program); the database is named as left out" {
  ots_home
  run -0 backup_create "$OUT" 0 0
  assert_output --partial "OpenTAK Server"
  assert_output --partial "pg_dump ots"
  run -1 grep -q '^ots/' <(members "$OUT")
  local out2="$BATS_TEST_TMPDIR/s.tar.gz"
  run -0 backup_create "$out2" 1 0
  assert_output --partial "pg_dump ots"
  members "$out2" | grep -qx 'ots/config.yml'
  members "$out2" | grep -qx 'ots/ca/ca-do-not-share.key'
  members "$out2" | grep -qx 'ots/mediamtx/mediamtx.yml'
  run -1 grep -q '^ots/logs/\|^ots/mediamtx/recordings/\|^ots/mediamtx/mediamtx$' <(members "$out2")
}

@test "final B-m5: a leftover secrets.conf temp file never goes into a backup" {
  (umask 077; printf 'winlink=hunter2\n' > "$XX_CONFIG_DIR/secrets.conf.Ab12Cd")
  run -0 backup_create "$OUT" 0 0
  run -1 grep -q 'secrets\.conf' <(members "$OUT")
  local out2="$BATS_TEST_TMPDIR/s.tar.gz"
  run -0 backup_create "$out2" 1 0
  members "$out2" | grep -q '/secrets\.conf$'
  run -1 grep -q 'secrets\.conf\.' <(members "$out2")
  _bk_is_secret "${XX_CONFIG_DIR#"$HOME"/}/secrets.conf.Ab12Cd"
}

@test "final B-m9: restoring a backup with secrets on a computer with OpenTAK Server says its passwords now come from the backup" {
  ots_home
  local out2="$BATS_TEST_TMPDIR/s.tar.gz"
  run -0 backup_create "$out2" 1 0
  printf '1.8.4\n' > "$XX_STATE_DIR/opentakserver.done"
  run -0 backup_restore "$out2" 1
  assert_output --partial "OpenTAK Server"
  assert_output --partial "backed-up computer"
  assert_output --partial "setup --reinstall --only opentakserver"
  [ "$(stat -c %a "$HOME/ots/config.yml")" = 600 ]
  [ "$(stat -c %a "$HOME/ots")" = 700 ]
}

@test "nocall M2: the put-back-once records (nocall-off) are in a default backup and come back" {
  mkdir -p "$XX_STATE_DIR/nocall-off"
  : > "$XX_STATE_DIR/nocall-off/js8call"; : > "$XX_STATE_DIR/nocall-off/arim"
  run -0 backup_create "$OUT" 0 0
  local rel="${XX_STATE_DIR#"$HOME"/}/nocall-off"
  members "$OUT" | grep -qx "$rel/js8call"
  members "$OUT" | grep -qx "$rel/arim"
  rm -rf "$XX_STATE_DIR/nocall-off"
  run -0 backup_restore "$OUT" 1
  [ -f "$XX_STATE_DIR/nocall-off/js8call" ]
}
