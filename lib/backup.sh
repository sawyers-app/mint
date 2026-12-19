# shellcheck shell=bash
# Backup and restore of the station's settings (amrron backup / amrron restore).
#
# A backup is a .tar.gz of regular files only, stored relative to $HOME, plus a small
# manifest ($XX_NAME-backup.txt) at the top. It covers our own settings folder, every
# app config file the templates write, and the radio/app settings AmRRON's
# list-backup.txt covers that live in the home folder (idea from AmRRON's backup.sh /
# restore.sh, https://gitlab.com/amrron/setup-scripts, GPL-3.0; rewritten here).
#
# Secrets go in only with --with-secrets: the password store (secrets.conf, and Pat's
# copy of the Winlink password, blanked otherwise), the VARA licence keys (VARA.ini,
# VARAFM.ini), Reticulum's config and identities (private keys and the network
# passphrase) and QtTermTCP's settings (~/.config/G8BPQ: they can hold host passwords).
# ~/.gnupg (PGP private keys) needs --with-gpg. A catalog app adds its own files and notes
# with an <id>::backup hook (_bk_hook below). Never included at all: SSH private keys,
# logs, a leftover temporary copy of secrets.conf. System files (udev rules, time sync)
# are not backed up: they are journaled changes, and '$XX_PREFIX radio' writes them
# again from the saved settings. Also in: the Android phone records
# ($XX_STATE_DIR/android: what '$XX_PREFIX android' switched off and kept, and each phone's
# starting state), so '$XX_PREFIX android --restore --all' works after a rebuild.
#
# Archives are built in our private cache at mode 600, then copied to the destination
# (a USB stick formatted FAT32/exFAT cannot keep that mode: the user is told). Restore
# accepts only plain files at paths a backup can contain, lists what it will overwrite,
# asks, keeps a pre-restore safety copy (itself restorable), and merges SSH keys into
# ~/.ssh/authorized_keys instead of replacing it (key-only SSH must never lock anyone out).
# Sourced by cmd/backup.sh and cmd/restore.sh. Needs lib/core.sh and lib/ui.sh,
# xx_paths_init and log_init.

_bk_manifest_name() { printf '%s-backup.txt\n' "$XX_NAME"; }

# _bk_hook <query> [args]: ask every catalog app with an <id>::backup hook, in catalog
# order, and print their answers (a hook that fails is logged). Queries:
#   secret-items          absolute paths taken only with --with-secrets (one per line)
#   secret-note           its part of the "This backup holds secrets: ..." list
#   left-out-note         its part of the "Left out: ..." list (backups without secrets)
#   created <secrets>     its own notes after a backup
#   restored-private <names>            make its restored files private
#   restored <secrets yes|no> <names>   its own notes after a restore
# _bk_hook_any <query> <rel>: rc 0 when any app answers 0. Queries:
#   is-secret <rel>       that file (relative to $HOME) holds passwords or keys
#   skip <rel>            that file is left out of every backup
_bk_hook() {
  local id
  for id in $(cat_ids_with_fn backup); do
    "$id::backup" "$@" || log_warn "$id: its backup step '$1' failed (see the lines above in the log)."
  done
  return 0
}
_bk_hook_any() {
  local id
  for id in ${CAT_ORDER[@]+"${CAT_ORDER[@]}"}; do
    if declare -F "$id::backup" >/dev/null && "$id::backup" "$@"; then return 0; fi
  done
  return 1
}

# _bk_list <part>...: "a, b, and c".
_bk_list() {
  local out="" i
  for ((i = 1; i <= $#; i++)); do
    if [ "$i" -eq 1 ]; then out="${!i}"
    elif [ "$i" -eq $# ]; then out="$out, and ${!i}"
    else out="$out, ${!i}"; fi
  done
  printf '%s' "$out"
}

# _bk_items <secrets:0|1> <gpg:0|1>: absolute paths (files or folders) a backup takes,
# one per line. A '*' in the last part is a pattern. This list is also restore's
# allowlist: nothing outside it is ever written. Keep in step with lib/template.sh
# _tpl_table (a unit test checks every destination).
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
    "$HOME/arim" \
    "$HOME/garim" \
    "$HOME/varim" \
    "$HOME/.ssh/authorized_keys" \
    "$HOME/.ssh/config" \
    "$XX_STATE_DIR/android" \
    "$XX_STATE_DIR/nocall-off"
  if [ "${1:-0}" = 1 ]; then
    printf '%s\n' \
      "$vara/VARA/VARA.ini" \
      "$vara/VARA FM/VARAFM.ini" \
      "$HOME/.reticulum/config" \
      "$HOME/.reticulum/storage/*identity*" \
      "$cfg/G8BPQ"
    _bk_hook secret-items
  fi
  [ "${2:-0}" = 0 ] || printf '%s\n' "$HOME/.gnupg"
}

# _bk_is_secret <path relative to $HOME>: 0 for files that hold passwords or private keys.
_bk_is_secret() {
  local cfgrel="${XX_CONFIG_DIR#"$HOME"/}" patrel="${XDG_CONFIG_HOME:-$HOME/.config}/pat/config.json"
  patrel="${patrel#"$HOME"/}"
  local g8rel="${XDG_CONFIG_HOME:-$HOME/.config}/G8BPQ"
  g8rel="${g8rel#"$HOME"/}"
  case "$1" in
    "$cfgrel"/secrets.conf*|"$patrel"|*/VARA.ini|*/VARAFM.ini|.reticulum/*|.gnupg/*|"$g8rel"/*) return 0 ;;
  esac
  _bk_hook_any is-secret "$1"
}

# _bk_allowed <member>: 0 if a backup made by this version could hold that path.
_bk_allowed() {
  local item rel
  [ "$1" != "$(_bk_manifest_name)" ] || return 0
  while IFS= read -r item; do
    rel="${item#"$HOME"/}"
    case "$rel" in /*) continue ;; esac
    # shellcheck disable=SC2254  # rel is matched as a pattern on purpose ('*' entries)
    case "$1" in $rel|$rel/*) return 0 ;; esac
  done < <(_bk_items 1 1)
  return 1
}

# _bk_stage_file <stage> <file> <secrets:0|1>: copy one file into the staging tree at its
# path relative to $HOME, leaving out what must not go in. 0 = copied or skipped, 1 = error.
_bk_stage_file() {
  local stage="$1" f="$2" secrets="$3" rel dest
  rel="${f#"$HOME"/}"
  case "$rel" in
    /*) log_info "backup: skipped $f (not inside the home folder)"; return 0 ;;
    trace.txt*|*/trace.txt*|*.log) return 0 ;;  # debug traces and logs: large and useless later
  esac
  ! _bk_hook_any skip "$rel" || return 0
  case "$f" in
    # A leftover temporary copy of the password store (an interrupted save): never.
    "$XX_CONFIG_DIR"/secrets.conf?*) return 0 ;;
    "$XX_CONFIG_DIR/secrets.conf") [ "$secrets" = 1 ] || return 0 ;;
  esac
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

# _bk_tar <stage> <archive>: tar every regular file under <stage> into <archive>
# (private); messages to the log.
_bk_tar() {
  (umask 077 && cd "$1" && find . -type f -printf '%P\0' | tar -czf "$2" --null -T -) 2>> "$XX_LOG_FILE"
}

# _bk_pack <stage> <out>: tar every regular file under <stage> (names relative to it)
# into a private file in our cache, then copy it to <out> through a temporary name made
# in the same folder, so a failure leaves nothing behind. Sets _BK_PRIVATE=1 when <out>
# could be made mode 600, else 0 (FAT32/exFAT sticks cannot) with a warning.
_bk_pack() {
  local stage="$1" out="$2" tmp part
  _BK_PRIVATE=0
  if ! tmp="$(mktemp "$XX_CACHE_DIR/archive.XXXXXX")"; then
    log_error "Could not prepare the backup. Check free disk space in your home folder, then retry."
    return 1
  fi
  _BK_TMP="$tmp"
  if ! ui_spin "Packing the backup" _bk_tar "$stage" "$tmp"; then
    rm -f "$tmp"
    log_error "Could not build the backup. Check free disk space in your home folder, then retry."
    return 1
  fi
  if part="$(mktemp "$(dirname "$out")/.$(basename "$out").part.XXXXXX" 2>> "$XX_LOG_FILE")"; then
    _BK_PART="$part"
  else
    rm -f "$tmp"
    log_error "Could not write in $(dirname "$out"). Fix: check that you may write there, that it has free space and that the drive is not read-only, or choose another place with --output."
    return 1
  fi
  if ! { cp -- "$tmp" "$part" && mv -f -- "$part" "$out"; } 2>> "$XX_LOG_FILE"; then
    rm -f "$tmp" "$part"
    log_error "Could not save $out. Fix: check free space on that drive, then retry."
    return 1
  fi
  rm -f "$tmp"
  _BK_TMP="" _BK_PART=""
  if chmod 600 "$out" 2>> "$XX_LOG_FILE"; then
    _BK_PRIVATE=1
  else
    if [ -n "${_BK_HAS_SECRETS:-}" ]; then
      log_warn "This drive cannot keep the file private: anyone who has the stick can read it, and this backup holds passwords or keys. Keep the stick somewhere safe."
    else
      log_warn "This drive cannot keep the file private: anyone who has the stick can read it. Keep the stick somewhere safe."
    fi
  fi
}

_bk_write_manifest() {  # <file> <secrets yes|no> <gnupg yes|no>
  printf '# %s backup. Restore it with: %s restore <this file>\nformat=1\ncreated=%s\nversion=%s\nsecrets=%s\ngnupg=%s\n' \
    "$XX_DISPLAY_NAME" "$XX_PREFIX" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$XX_VERSION" "$2" "$3" > "$1"
}

# _bk_expand <item>: print the existing paths an item names ('*' entries are expanded).
_bk_expand() {
  local IFS='' p
  case "$1" in
    *'*'*)
      # shellcheck disable=SC2086  # glob expansion wanted; IFS is empty so no splitting
      for p in $1; do [ -e "$p" ] && printf '%s\n' "$p"; done ;;
    *) [ -e "$1" ] && printf '%s\n' "$1" ;;
  esac
  return 0
}

_bk_create_in() {
  local stage="$1" out="$2" secrets="$3" gpg="$4" item path f n yn_s=no yn_g=no
  local -a parts=()
  while IFS= read -r item; do
    while IFS= read -r path; do
      if [ -f "$path" ] && [ ! -L "$path" ]; then
        _bk_stage_file "$stage" "$path" "$secrets" || return 1
      elif [ -d "$path" ] && [ ! -L "$path" ]; then
        # Regular files only: no symlinks, sockets (gpg-agent) or device files.
        while IFS= read -r -d '' f; do
          _bk_stage_file "$stage" "$f" "$secrets" || return 1
        done < <(find "$path" -type f -print0)
      fi
    done < <(_bk_expand "$item")
  done < <(_bk_items "$secrets" "$gpg")
  n="$(find "$stage" -type f | wc -l)"
  if [ "$n" -eq 0 ]; then
    log_error "Nothing to back up yet: no settings were found. Fix: run '$XX_PREFIX setup' and '$XX_PREFIX user' first."
    return 1
  fi
  [ "$secrets" = 0 ] || yn_s=yes
  [ "$gpg" = 0 ] || yn_g=yes
  _bk_write_manifest "$stage/$(_bk_manifest_name)" "$yn_s" "$yn_g" || { log_error "Could not prepare the backup. Check free disk space, then retry."; return 1; }
  _BK_HAS_SECRETS=""
  if [ "$secrets" = 1 ] || [ "$gpg" = 1 ]; then _BK_HAS_SECRETS=1; fi
  _bk_pack "$stage" "$out" || return 1
  ui_ok "Backed up $n files to: $out"
  [ "$_BK_PRIVATE" = 0 ] || ui_note "Only you can read this file."
  ui_note "Keep a copy on a USB stick or another computer; restore it with: $XX_PREFIX restore \"$out\""
  if [ "$secrets" = 1 ]; then
    mapfile -t parts < <(_bk_hook secret-note)
    ui_note "This backup holds secrets: $(_bk_list "your saved passwords (Winlink)" "the VARA licence key" "Reticulum's identity and network passphrase" "QtTermTCP's host logins" ${parts[@]+"${parts[@]}"}). Anyone who gets the file can use them: keep it somewhere safe."
  else
    mapfile -t parts < <(_bk_hook left-out-note)
    ui_note "Left out: $(_bk_list "your saved passwords (Winlink)" "the VARA licence key (VARA.ini/VARAFM.ini)" "Reticulum's identity and network passphrase (~/.reticulum)" "QtTermTCP's settings with its host passwords (~/.config/G8BPQ)" ${parts[@]+"${parts[@]}"}). To include them: $XX_PREFIX backup --with-secrets"
  fi
  _bk_hook created "$secrets"
  if [ "$gpg" = 1 ]; then
    ui_note "This backup holds your PGP PRIVATE keys (~/.gnupg). Anyone who gets the file can sign and read messages as you: keep it offline and safe."
  else
    ui_note "Left out: your PGP keys (~/.gnupg). To include them: $XX_PREFIX backup --with-gpg"
  fi
  ui_note "SSH private keys are never saved."
}

# backup_default_name: the file name used when none (or only a folder) is given.
backup_default_name() { printf '%s-backup-%s.tar.gz\n' "$XX_NAME" "$(date +%Y%m%d-%H%M%S)"; }

# backup_create <out file or folder> <secrets:0|1> <gpg:0|1>
backup_create() {
  local out="$1" secrets="${2:-0}" gpg="${3:-0}" stage rc=0 saved_int saved_term
  if [ -d "$out" ] && [ ! -L "$out" ]; then out="${out%/}/$(backup_default_name)"; fi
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
  # Ctrl+C (or TERM) mid-backup: remove the stage, the cache archive and any half-copied
  # .part file (world-readable on a FAT32 stick), then stop.
  _BK_STAGE="$stage" _BK_TMP="" _BK_PART=""
  saved_int="$(trap -p INT)"; saved_term="$(trap -p TERM)"
  # The trap can run inside a command's redirect to the log: keep the terminal's stderr.
  exec {_BK_ERR}>&2
  trap _bk_on_int INT TERM
  _bk_create_in "$stage" "$out" "$secrets" "$gpg" || rc=$?
  trap - INT TERM
  exec {_BK_ERR}>&-
  [ -z "$saved_int" ] || eval "$saved_int"
  [ -z "$saved_term" ] || eval "$saved_term"
  _bk_cleanup
  return "$rc"
}

_bk_cleanup() {
  rm -rf "${_BK_STAGE:-}" "${_BK_TMP:-}" "${_BK_PART:-}"
  _BK_STAGE="" _BK_TMP="" _BK_PART=""
}

_bk_on_int() {
  trap '' INT TERM
  _bk_cleanup
  { printf '\n'; ui_fail "Backup stopped (Ctrl+C): nothing was saved."; } 2>&"$_BK_ERR"
  exit 130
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
  local archive="$1" list="$2" dir="$XX_DATA_DIR/backups" stage out stamp i=1 rel rc=0 ys=no yg=no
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
    ! _bk_is_secret "$rel" || ys=yes
    case "$rel" in .gnupg/*) yg=yes ;; esac
  done < "$list"
  if [ "$rc" = 0 ]; then
    # Labelled by what was really copied (the current files can hold secrets even when
    # the backup being restored does not).
    if ! { _bk_write_manifest "$stage/$(_bk_manifest_name)" "$ys" "$yg" \
           && printf 'note=files as they were before a restore of %s\n' "$(basename "$archive")" >> "$stage/$(_bk_manifest_name)"; }; then
      rc=1
    fi
  fi
  if [ "$rc" = 0 ] && ! _bk_pack "$stage" "$out"; then rc=1; fi
  rm -rf "$stage"
  [ "$rc" = 0 ] || { log_error "Could not make a safety copy of your current files, so nothing was restored. Check free disk space, then retry."; return 1; }
  printf '%s\n' "$out"
}

# _bk_new_keys <archive> <outfile>: write the backup's login keys that are not in
# ~/.ssh/authorized_keys yet, one per line: CR stripped, blank, whitespace-only and comment
# lines skipped, duplicates once. rc 1 = could not read the archive.
_bk_new_keys() {
  local file="$1" out="$2" dest="$HOME/.ssh/authorized_keys" keys line
  : > "$out" || return 1
  if ! keys="$(tar -xzOf "$file" .ssh/authorized_keys 2>> "$XX_LOG_FILE")"; then
    log_error "Could not read the SSH keys from the backup. Fix: copy the backup file again and retry."
    return 1
  fi
  while IFS= read -r line; do
    line="${line%$'\r'}"
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    if [ -f "$dest" ] && has_line "$line" "$(tr -d '\r' < "$dest")"; then continue; fi
    grep -qxF -- "$line" "$out" && continue
    printf '%s\n' "$line" >> "$out"
  done <<< "$keys"
}

# _bk_key_desc <key line>: "SHA256:… comment (TYPE)" from ssh-keygen, else the key type and
# comment with a note that the fingerprint could not be read.
_bk_key_desc() {
  local tmp fp="" type comment
  tmp="$(mktemp "$XX_CACHE_DIR/key.XXXXXX")" || return 1
  printf '%s\n' "$1" > "$tmp"
  if command -v ssh-keygen >/dev/null 2>&1; then
    fp="$(ssh-keygen -lf "$tmp" 2>> "$XX_LOG_FILE" | sed -n 1p)" || fp=""
  fi
  rm -f "$tmp"
  if [ -n "$fp" ]; then printf '%s\n' "${fp#* }"; return 0; fi
  # Options may come first; the type is the word before the base64 blob.
  read -r type comment < <(printf '%s\n' "$1" | awk '!f { for (i = 1; i < NF; i++) if ($(i+1) ~ /^AAAA/) { c = ""; for (j = i + 2; j <= NF; j++) c = c (c == "" ? "" : " ") $j; print $i, c; f = 1; break } }')
  printf '%s %s (fingerprint could not be read)\n' "${type:-unknown-type}" "${comment:-no comment}"
}

# _bk_add_keys <keyfile>: append those lines to ~/.ssh/authorized_keys (never removes one;
# a missing final newline is added first so the current last key stays intact). Prints
# how many were added.
_bk_add_keys() {
  local keys="$1" dest="$HOME/.ssh/authorized_keys" line added=0
  if ! (umask 077 && mkdir -p "$HOME/.ssh" && : >> "$dest") 2>> "$XX_LOG_FILE" || ! chmod 600 "$dest" 2>> "$XX_LOG_FILE"; then
    log_error "Could not open $dest. Fix: run 'chmod 700 ~/.ssh && chmod 600 ~/.ssh/authorized_keys', then retry."
    return 1
  fi
  if [ -s "$dest" ] && [ -n "$(tail -c 1 "$dest")" ]; then
    printf '\n' >> "$dest" || { log_error "Could not update $dest. Check free disk space, then retry."; return 1; }
  fi
  while IFS= read -r line; do
    printf '%s\n' "$line" >> "$dest" || { log_error "Could not add a key to $dest. Check free disk space, then retry."; return 1; }
    added=$((added + 1))
  done < "$keys"
  printf '%s\n' "$added"
}

# backup_restore <archive> <yes:0|1>
backup_restore() {
  local file="$1" yes="${2:-0}" man mtext names listing m n=0 over pre="" secrets shown=0 ak=.ssh/authorized_keys added=0 newkeys="" nk=0 kr=0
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
  if ! has_line "$man" "$names" \
     || ! mtext="$(tar -xzOf "$file" "$man" 2>/dev/null)" \
     || ! has_line format=1 "$mtext"; then
    log_error "$file is not a $XX_NAME backup (or was made by a newer version). Fix: choose a file made by '$XX_PREFIX backup', or update with '$XX_PREFIX update'."
    return 1
  fi
  if [ -z "$listing" ] || [[ $'\n'"$listing" == *$'\n'[!-]* ]]; then   # a line that is not a plain file
    log_error "$file holds links or folders, which $XX_NAME backups never contain, so it looks unsafe and nothing was restored. Fix: use a backup made by '$XX_PREFIX backup'."
    return 1
  fi
  while IFS= read -r m; do
    if _bk_unsafe_name "$m"; then
      log_error "$file has an entry that would write outside your home folder ($m), so it looks unsafe and nothing was restored. Fix: use a backup made by '$XX_PREFIX backup'."
      return 1
    fi
    if ! _bk_allowed "$m"; then
      log_error "$file holds $m, which a $XX_NAME backup never contains (it could run commands when you log in), so it looks unsafe and nothing was restored. Fix: use a backup you made yourself with '$XX_PREFIX backup'."
      return 1
    fi
  done < <(printf '%s\n' "$names")   # not <<<: a big list needs a temp file, which can fail
  secrets="$(tar -xzOf "$file" "$man" | sed -n 's/^secrets=//p')"
  over="$(mktemp "$XX_CACHE_DIR/restore.XXXXXX")" || { log_error "Could not prepare the restore. Check free disk space, then retry."; return 1; }
  while IFS= read -r m; do
    [ "$m" != "$man" ] || continue
    n=$((n + 1))
    [ "$m" != "$ak" ] || continue  # merged, never replaced
    if [ -e "$HOME/$m" ] || [ -L "$HOME/$m" ]; then printf '%s\n' "$m" >> "$over"; fi
  done < <(printf '%s\n' "$names")   # not <<<: a big list needs a temp file, which can fail
  ui_note "This restores $n files into your home folder ($HOME)."
  if [ -s "$over" ]; then
    ui_note "These $(wc -l < "$over") files already exist and will be replaced (a safety copy is kept first):"
    while IFS= read -r m; do
      shown=$((shown + 1))
      [ "$shown" -le 20 ] || { printf '    … and %s more\n' "$(( $(wc -l < "$over") - 20 ))"; break; }
      printf '    %s\n' "$m"
    done < "$over"
  fi
  if has_line "$ak" "$names"; then
    newkeys="$(mktemp "$XX_CACHE_DIR/keys.XXXXXX")" || { rm -f "$over"; log_error "Could not prepare the restore. Check free disk space, then retry."; return 1; }
    _bk_new_keys "$file" "$newkeys" || { rm -f "$over" "$newkeys"; return 1; }
    nk="$(wc -l < "$newkeys")"
    if [ "$nk" -gt 0 ]; then
      ui_note "The backup has $nk SSH login key(s) that are not on this computer yet. Anyone holding the matching private key could log in here:"
      while IFS= read -r m; do printf '    %s\n' "$(_bk_key_desc "$m")"; done < "$newkeys"
      ui_note "Keys are only ever added, never removed. You are asked about them separately."
    fi
  fi
  ui_note "Only restore backups you made yourself: app settings (and ~/.ssh/config) can run commands."
  ui_note "Close the radio programs first (fldigi, flrig, JS8Call, WSJT-X, Pat, VARA): they save their settings when they close and would undo the restore."
  if [ "$yes" != 1 ] && ! ui_confirm "Restore now?"; then
    rm -f "$over" "$newkeys"
    ui_note "Nothing was restored."
    return 0
  fi
  if [ -s "$over" ]; then
    pre="$(_bk_pre_restore "$file" "$over")" || { rm -f "$over" "$newkeys"; return 1; }
  fi
  rm -f "$over"
  if ! ui_spin "Restoring your files" run_logged tar -xzf "$file" -C "$HOME" --no-same-owner --keep-directory-symlink --anchored --exclude="$man" --exclude="$ak"; then
    rm -f "$newkeys"
    log_error "The restore stopped partway (see '$XX_PREFIX log'). Fix: free some disk space and run it again.${pre:+ Your files from before are saved in $pre (restore them with: $XX_PREFIX restore \"$pre\").}"
    return 1
  fi
  # Keep private things private, whatever the umask did on the way in.
  while IFS= read -r m; do
    case "$m" in */secrets.conf|.reticulum/*) chmod 600 "$HOME/$m" ;; esac
  done < <(printf '%s\n' "$names")   # not <<<: a big list needs a temp file, which can fail
  if has_line_prefix .reticulum/ "$names"; then
    chmod 700 "$HOME/.reticulum" || log_warn "Could not make ~/.reticulum private. Run: chmod 700 ~/.reticulum"
  fi
  if has_line_prefix .ssh/ "$names"; then
    chmod 700 "$HOME/.ssh" || log_warn "Could not set ~/.ssh to 700. Run: chmod 700 ~/.ssh"
  fi
  if has_line_prefix .gnupg/ "$names"; then
    chmod -R go-rwx "$HOME/.gnupg" || log_warn "Could not make ~/.gnupg private. Run: chmod -R go-rwx ~/.gnupg"
  fi
  _bk_hook restored-private "$names"
  # Login keys last (after the privacy pass, so a failure here cannot skip it), and only
  # with a person's own yes: --yes never adds them.
  if [ "$nk" -gt 0 ]; then
    if [ "$yes" = 1 ]; then
      ui_note "The $nk SSH login key(s) were NOT added: adding a login key always needs your own yes. To add them, run: $XX_PREFIX restore \"$file\" (without --yes)"
    elif ui_confirm "Add these $nk SSH login key(s) to ~/.ssh/authorized_keys?"; then
      added="$(_bk_add_keys "$newkeys")" || kr=1
    else
      ui_note "SSH login keys were not added."
    fi
  fi
  rm -f "$newkeys"
  if [ "$kr" = 1 ]; then
    log_error "Your files were restored, but the SSH keys could not be added (see above)."
    return 1
  fi
  ui_ok "Restored $n files."
  [ "$added" = 0 ] || ui_note "$added SSH key(s) added to ~/.ssh/authorized_keys."
  if [ -n "$pre" ]; then
    ui_note "Your files from before the restore are saved in $pre (to go back: $XX_PREFIX restore \"$pre\")."
    ui_note "Safety copies are kept in $(dirname "$pre"); delete old ones when you no longer need them."
  fi
  _bk_hook restored "$secrets" "$names"
  if [ "$secrets" != yes ]; then
    if ! secret_get winlink >/dev/null 2>&1; then
      ui_note "Passwords were not in this backup. Enter your Winlink password again with: $XX_PREFIX user --set-winlink-password"
    fi
    ui_note "If you use VARA: the VARA licence key was not in this backup: enter it again in VARA (Settings, Registration)."
  fi
  ui_note "On a newly installed computer, next run '$XX_PREFIX setup' to install the apps and '$XX_PREFIX radio' to set up the radio's USB connection again."
}
