# shellcheck shell=bash
# Backup and restore of the station's settings (amrron backup / amrron restore).
#
# A backup is a .tar.gz of regular files only, stored relative to $HOME, plus a small
# manifest ($XX_NAME-backup.txt) at the top. It covers our own settings folder, every
# app config file the templates write, and the radio/app settings AmRRON's
# list-backup.txt covers that live in the home folder (idea from AmRRON's backup.sh /
# restore.sh, https://gitlab.com/amrron/setup-scripts, GPL-3.0; rewritten here).
#
# Never included silently: the password store (secrets.conf, and Pat's copy of the
# Winlink password) needs --with-secrets; ~/.gnupg (PGP private keys) needs --with-gpg.
# Never included at all: SSH private keys, Reticulum identities and config (it holds
# private keys and a network passphrase), logs. System files (udev rules, time sync)
# are not backed up: '$XX_PREFIX radio' writes them again from the saved radio settings.
#
# Every archive is written mode 600. Restore lists what it will overwrite, asks, keeps a
# pre-restore backup of those files (itself restorable), and refuses archives that hold
# anything but plain files inside the home folder.
# Sourced by cmd/backup.sh and cmd/restore.sh. Needs lib/core.sh and lib/ui.sh,
# xx_paths_init and log_init.

_bk_manifest_name() { printf '%s-backup.txt\n' "$XX_NAME"; }

# _bk_items <gpg:0|1>: absolute paths (files or folders) a backup takes, one per line.
# Keep in step with lib/template.sh _tpl_table (a unit test checks every destination).
_bk_items() {
  local cfg="${XDG_CONFIG_HOME:-$HOME/.config}" data="${XDG_DATA_HOME:-$HOME/.local/share}"
  local vara="$XX_DATA_DIR/wine/vara/drive_c"
  printf '%s\n' \
    "$XX_CONFIG_DIR" \
    "$HOME/.fldigi" \
    "$HOME/.flrig" \
    "$HOME/.nbems" \
    "$cfg/JS8Call.ini" \
    "$cfg/WSJT-X.ini" \
    "$cfg/pat" \
    "$data/pat/mailbox" \
    "$cfg/direwolf" \
    "$cfg/conky/$XX_NAME.conf" \
    "$vara/VARA/VARA.ini" \
    "$vara/VARA FM/VARAFM.ini" \
    "$HOME/.ssh/authorized_keys" \
    "$HOME/.ssh/config"
  [ "$1" = 0 ] || printf '%s\n' "$HOME/.gnupg"
}

# _bk_stage_file <stage> <file> <secrets:0|1>: copy one file into the staging tree at its
# path relative to $HOME, leaving out what must not go in. 0 = copied or skipped, 1 = error.
_bk_stage_file() {
  local stage="$1" f="$2" secrets="$3" rel dest
  rel="${f#"$HOME"/}"
  case "$rel" in
    /*) log_info "backup: skipped $f (not inside the home folder)"; return 0 ;;
    trace.txt*|*/trace.txt*) return 0 ;;  # fldigi debug traces: large and useless later
  esac
  if [ "$secrets" = 0 ] && [ "$f" = "$XX_CONFIG_DIR/secrets.conf" ]; then
    return 0
  fi
  dest="$stage/$rel"
  mkdir -p "$(dirname "$dest")" || { log_error "Could not prepare the backup. Check free disk space, then retry."; return 1; }
  if [ "$secrets" = 0 ] && [ "$f" = "${XDG_CONFIG_HOME:-$HOME/.config}/pat/config.json" ]; then
    # Pat keeps its own copy of the Winlink password: blank it unless secrets were asked for.
    if command -v jq >/dev/null 2>&1 && jq '.secure_login_password = ""' "$f" > "$dest" 2>/dev/null; then
      chmod 600 "$dest"
      return 0
    fi
    rm -f "$dest"
    log_warn "Pat's settings were left out: they may hold your Winlink password and could not be cleaned (jq is missing or the file is damaged). Use --with-secrets to include them as they are."
    return 0
  fi
  cp -p -- "$f" "$dest" || { log_error "Could not copy $f into the backup. Check free disk space, then retry."; return 1; }
}

# _bk_pack <stage> <out>: tar every regular file under <stage> (names relative to it)
# into <out>, mode 600, through a temporary file so a failure leaves nothing behind.
_bk_pack() {
  local stage="$1" out="$2" part
  part="$out.part.$$"
  if ! (umask 077 && cd "$stage" && find . -type f -printf '%P\0' | tar -czf "$part" --null -T -) 2>> "$XX_LOG_FILE"; then
    rm -f "$part"
    log_error "Could not write $out. Check free disk space and that you may write there, then retry."
    return 1
  fi
  if ! { chmod 600 "$part" && mv -f "$part" "$out"; }; then
    rm -f "$part"
    log_error "Could not save $out. Check free disk space, then retry."
    return 1
  fi
}

_bk_write_manifest() {  # <file> <secrets yes|no> <gnupg yes|no>
  printf '# %s backup. Restore it with: %s restore <this file>\nformat=1\ncreated=%s\nversion=%s\nsecrets=%s\ngnupg=%s\n' \
    "$XX_DISPLAY_NAME" "$XX_PREFIX" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$XX_VERSION" "$2" "$3" > "$1"
}

_bk_create_in() {
  local stage="$1" out="$2" secrets="$3" gpg="$4" item f n yn_s=no yn_g=no
  while IFS= read -r item; do
    if [ -f "$item" ] && [ ! -L "$item" ]; then
      _bk_stage_file "$stage" "$item" "$secrets" || return 1
    elif [ -d "$item" ] && [ ! -L "$item" ]; then
      # Regular files only: no symlinks, sockets (gpg-agent) or device files.
      while IFS= read -r -d '' f; do
        _bk_stage_file "$stage" "$f" "$secrets" || return 1
      done < <(find "$item" -type f -print0)
    fi
  done < <(_bk_items "$gpg")
  n="$(find "$stage" -type f | wc -l)"
  if [ "$n" -eq 0 ]; then
    log_error "Nothing to back up yet: no settings were found. Fix: run '$XX_PREFIX setup' and '$XX_PREFIX user' first."
    return 1
  fi
  [ "$secrets" = 0 ] || yn_s=yes
  [ "$gpg" = 0 ] || yn_g=yes
  _bk_write_manifest "$stage/$(_bk_manifest_name)" "$yn_s" "$yn_g" || { log_error "Could not prepare the backup. Check free disk space, then retry."; return 1; }
  _bk_pack "$stage" "$out" || return 1
  ui_ok "Backed up $n files to: $out"
  ui_note "Only you can read this file. Copy it to a USB stick or another computer; restore it with: $XX_PREFIX restore \"$out\""
  if [ "$secrets" = 1 ]; then
    ui_note "This backup holds your saved passwords (Winlink password). Anyone who gets the file can read them: keep it somewhere safe."
  else
    ui_note "Passwords are not in this backup (add --with-secrets to include them)."
  fi
  if [ "$gpg" = 1 ]; then
    ui_note "This backup holds your PGP PRIVATE keys (~/.gnupg). Anyone who gets the file can sign and read messages as you: keep it offline and safe."
  fi
}

# backup_create <out> <secrets:0|1> <gpg:0|1>
backup_create() {
  local out="$1" secrets="${2:-0}" gpg="${3:-0}" stage rc=0
  if [ -e "$out" ] || [ -L "$out" ]; then
    log_error "$out already exists, so it was not overwritten. Fix: choose another name with --output, or move the old file away."
    return 1
  fi
  if [ ! -d "$(dirname "$out")" ]; then
    log_error "The folder $(dirname "$out") does not exist. Fix: create it first, or choose another place with --output."
    return 1
  fi
  stage="$(umask 077 && mktemp -d "$XX_CACHE_DIR/backup.XXXXXX")" \
    || { log_error "Could not prepare the backup. Check free disk space, then retry."; return 1; }
  _bk_create_in "$stage" "$out" "$secrets" "$gpg" || rc=$?
  rm -rf "$stage"
  return "$rc"
}

# ---- restore -----------------------------------------------------------------

# _bk_unsafe_name <member>: 0 if the name could land outside the home folder.
_bk_unsafe_name() {
  case "$1" in
    /*|..|../*|*/..|*/../*|'') return 0 ;;
  esac
  return 1
}

# _bk_pre_restore <archive> <listfile>: save the files about to be overwritten (names in
# listfile, relative to $HOME) into a new backup and print its path.
_bk_pre_restore() {
  local archive="$1" list="$2" dir="$XX_DATA_DIR/backups" stage out stamp i=1 rel rc=0
  if ! { mkdir -p "$dir" && chmod 700 "$dir"; }; then
    log_error "Could not create $dir. Check free disk space, then retry."
    return 1
  fi
  stamp="$(date +%Y%m%d-%H%M%S)"
  out="$dir/pre-restore-$stamp.tar.gz"
  while [ -e "$out" ]; do i=$((i + 1)); out="$dir/pre-restore-$stamp-$i.tar.gz"; done
  stage="$(umask 077 && mktemp -d "$XX_CACHE_DIR/prerestore.XXXXXX")" \
    || { log_error "Could not prepare the safety copy. Check free disk space, then retry."; return 1; }
  while IFS= read -r rel; do
    [ -f "$HOME/$rel" ] || continue
    if ! { mkdir -p "$stage/$(dirname "$rel")" && cp -p -- "$HOME/$rel" "$stage/$rel"; }; then rc=1; break; fi
  done < "$list"
  if [ "$rc" = 0 ]; then
    # Same secrets/gnupg flags as the backup being restored: it replaces the same files.
    if ! { tar -xzOf "$archive" "$(_bk_manifest_name)" | grep -v '^note=' > "$stage/$(_bk_manifest_name)" \
           && printf 'note=files as they were before a restore\n' >> "$stage/$(_bk_manifest_name)"; }; then
      rc=1
    fi
  fi
  if [ "$rc" = 0 ] && ! _bk_pack "$stage" "$out"; then rc=1; fi
  rm -rf "$stage"
  [ "$rc" = 0 ] || { log_error "Could not make a safety copy of your current files, so nothing was restored. Check free disk space, then retry."; return 1; }
  printf '%s\n' "$out"
}

# backup_restore <archive> <yes:0|1>
backup_restore() {
  local file="$1" yes="${2:-0}" man names listing m n=0 over pre="" secrets shown=0
  man="$(_bk_manifest_name)"
  if [ ! -f "$file" ]; then
    log_error "Cannot find the backup file $file. Fix: check the name and folder (for example: $XX_PREFIX restore ~/$XX_NAME-backup-20261218-120000.tar.gz)."
    return 1
  fi
  if ! names="$(LC_ALL=C tar -tzf "$file" 2>> "$XX_LOG_FILE")" \
     || ! listing="$(LC_ALL=C tar -tvzf "$file" 2>> "$XX_LOG_FILE")"; then
    log_error "$file could not be read: it is damaged or not a backup file. Fix: copy it again from where you keep your backups, then retry."
    return 1
  fi
  if ! printf '%s\n' "$names" | grep -qxF -- "$man" \
     || ! tar -xzOf "$file" "$man" 2>/dev/null | grep -qx 'format=1'; then
    log_error "$file is not a $XX_NAME backup (or was made by a newer version). Fix: choose a file made by '$XX_PREFIX backup', or update with '$XX_PREFIX update'."
    return 1
  fi
  if printf '%s\n' "$listing" | grep -qv '^-'; then
    log_error "$file holds links or folders, which $XX_NAME backups never contain, so it looks unsafe and nothing was restored. Fix: use a backup made by '$XX_PREFIX backup'."
    return 1
  fi
  while IFS= read -r m; do
    if _bk_unsafe_name "$m"; then
      log_error "$file has an entry that would write outside your home folder ($m), so it looks unsafe and nothing was restored. Fix: use a backup made by '$XX_PREFIX backup'."
      return 1
    fi
  done <<< "$names"
  secrets="$(tar -xzOf "$file" "$man" | sed -n 's/^secrets=//p')"
  over="$(mktemp "$XX_CACHE_DIR/restore.XXXXXX")" || { log_error "Could not prepare the restore. Check free disk space, then retry."; return 1; }
  while IFS= read -r m; do
    [ "$m" != "$man" ] || continue
    n=$((n + 1))
    if [ -e "$HOME/$m" ] || [ -L "$HOME/$m" ]; then printf '%s\n' "$m" >> "$over"; fi
  done <<< "$names"
  ui_note "This restores $n files into your home folder ($HOME)."
  if [ -s "$over" ]; then
    ui_note "These $(wc -l < "$over") files already exist and will be replaced (a safety copy is kept first):"
    while IFS= read -r m; do
      shown=$((shown + 1))
      [ "$shown" -le 20 ] || { printf '    … and %s more\n' "$(( $(wc -l < "$over") - 20 ))"; break; }
      printf '    %s\n' "$m"
    done < "$over"
  fi
  ui_note "Close the radio programs first (fldigi, flrig, JS8Call, WSJT-X, Pat, VARA): they save their settings when they close and would undo the restore."
  if [ "$yes" != 1 ] && ! ui_confirm "Restore now?"; then
    rm -f "$over"
    ui_note "Nothing was restored."
    return 0
  fi
  if [ -s "$over" ]; then
    pre="$(_bk_pre_restore "$file" "$over")" || { rm -f "$over"; return 1; }
  fi
  rm -f "$over"
  if ! tar -xzf "$file" -C "$HOME" --no-same-owner --keep-directory-symlink --anchored --exclude="$man" 2>> "$XX_LOG_FILE"; then
    log_error "The restore stopped partway (see '$XX_PREFIX log'). Fix: free some disk space and run it again.${pre:+ Your files from before are saved in $pre (restore them with: $XX_PREFIX restore \"$pre\").}"
    return 1
  fi
  # Keep private things private, whatever the umask did on the way in.
  while IFS= read -r m; do
    case "$m" in */secrets.conf) chmod 600 "$HOME/$m" ;; esac
  done <<< "$names"
  if printf '%s\n' "$names" | grep -q '^\.gnupg/'; then
    chmod -R go-rwx "$HOME/.gnupg" || log_warn "Could not make ~/.gnupg private. Run: chmod -R go-rwx ~/.gnupg"
  fi
  ui_ok "Restored $n files."
  [ -z "$pre" ] || ui_note "Your files from before the restore are saved in $pre (to go back: $XX_PREFIX restore \"$pre\")."
  if [ "$secrets" != yes ] && ! { declare -F secret_get >/dev/null && secret_get winlink >/dev/null 2>&1; }; then
    ui_note "Passwords were not in this backup. Enter your Winlink password again with: $XX_PREFIX user --set-winlink-password"
  fi
  ui_note "On a newly installed computer, next run '$XX_PREFIX setup' to install the apps and '$XX_PREFIX radio' to set up the radio's USB connection again."
}
