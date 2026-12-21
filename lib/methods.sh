# shellcheck shell=bash
# Generic install methods. Sourced, never executed. Needs core, ui, journal,
# download and catalog (all sourced first) and xx_paths_init + log_init.
#
#   method_install <id> | method_check <id> | method_remove <id>
#
# Each dispatches to <id>::<hook> when that function exists, otherwise to
# m_<method>_<hook> (dashes in the method name become underscores).
# rc 0 = ok. Any other rc has been through method_fail, which sets
# XX_FAIL_CLASS and writes the class to $XX_FAIL_FILE (the runner runs every app
# in a subshell and reads that file). method_check returning 1 plainly means
# "not installed" and carries no class.
#
# Test/override hooks: XX_OPT_DIR (default /opt), XX_STOW_TARGET (default
# /usr/local), XX_APT_DIR (default /etc/apt, honoured by journal_apt_source).

XX_FAIL_CLASS=""

# method_fail <class> <plain-English message>: always returns 1. The class goes to
# $XX_FAIL_FILE and the message to $XX_FAIL_FILE.msg (so a caller whose output went
# to the log can still show the reason).
method_fail() {
  local class="${1:-unknown}" msg="${2:-The install failed.}"
  log_error "$msg"
  XX_FAIL_CLASS="$class"
  if [ -n "${XX_FAIL_FILE:-}" ]; then
    { printf '%s\n' "$class" > "$XX_FAIL_FILE" && printf '%s\n' "$msg" > "$XX_FAIL_FILE.msg"; } \
      || log_warn "Could not record the failure in $XX_FAIL_FILE."
  fi
  return 1
}

# _m_fail_reset / _m_fail_finish: method_fail may run inside $(...) where the variable is
# lost, so the fail file is the source of truth. Reset it per call; afterwards pick up
# its class, or class a bare non-zero return as unknown.
_m_fail_reset() {
  XX_FAIL_CLASS=""
  [ -z "${XX_FAIL_FILE:-}" ] || rm -f "$XX_FAIL_FILE" "$XX_FAIL_FILE.msg"
}

_m_fail_finish() { # <what> <id> <rc>
  if [ -z "$XX_FAIL_CLASS" ] && [ -n "${XX_FAIL_FILE:-}" ] && [ -s "$XX_FAIL_FILE" ]; then
    XX_FAIL_CLASS="$(head -n 1 "$XX_FAIL_FILE")"
  fi
  if [ -z "$XX_FAIL_CLASS" ]; then
    method_fail unknown "$1 '$2' failed (code $3). See the log (latest.log) for details, then retry."
  fi
}

# --- helpers --------------------------------------------------------------

_m_opt_dir() { printf '%s\n' "${XX_OPT_DIR:-/opt}"; }

_m_all_installed() {
  local p
  for p in "$@"; do
    pkg_installed "$p" || return 1
  done
}

# _m_log_size: the log's size in bytes now (0 without a log).
_m_log_size() {
  local n=0
  if [ -n "${XX_LOG_FILE:-}" ]; then
    n="$(wc -c < "$XX_LOG_FILE")" || n=0
  fi
  printf '%s\n' "${n//[[:space:]]/}"
}

# _m_log_since <bytes>: what was written to the log after that point ("" on error).
_m_log_since() {
  [ -n "${XX_LOG_FILE:-}" ] || return 0
  tail -c +"$(($1 + 1))" "$XX_LOG_FILE" || log_warn "Could not read back the log $XX_LOG_FILE."
}

# _m_is_net_error <text>: 0 when the text says the internet (or DNS) could not be reached.
_m_is_net_error() {
  case "$1" in
    *"Temporary failure resolving"*|*"Temporary failure in name resolution"*|*"Failed to fetch"*|\
    *"Could not resolve"*|*"Couldn't resolve"*|*"Network is unreachable"*) return 0 ;;
  esac
  return 1
}

_M_NET_FIX="Check your internet connection (open a web page to test it), then retry."

# _m_apt_sudo <args...>: run `sudo LC_ALL=C <args>` through run_logged; on failure
# classify the new log lines (lock / interrupted dpkg / network / unknown package /
# other) and fail. LC_ALL=C keeps apt's messages in English on any system language,
# which the classification needs.
_m_apt_sudo() {
  local before rc=0
  before="$(_m_log_size)"
  run_logged sudo LC_ALL=C "$@" || rc=$?
  [ "$rc" -ne 0 ] || return 0
  _m_apt_fail "$(_m_log_since "$before")" "apt exit code $rc"
}

# _m_apt_fail <apt output> <what failed, e.g. "apt exit code 100">: classify the
# output and method_fail with that class. Always returns 1.
_m_apt_fail() {
  local out="$1" what="$2"
  if [[ "$out" == *"Could not get lock"* ]]; then
    method_fail apt_lock "Another program is using the package system (apt is locked). Close Software Manager or Update Manager, wait a minute, then run the installer again."
  elif [[ "$out" == *"dpkg was interrupted"* ]]; then
    method_fail dpkg_interrupted "A previous package install was interrupted. Run 'sudo dpkg --configure -a' in a terminal, then run the installer again."
  elif _m_is_net_error "$out"; then
    method_fail network "The package manager could not download what it needs. $_M_NET_FIX"
  elif [[ "$out" == *"Unable to locate package"* ]]; then
    method_fail unsupported "Linux Mint could not find a package this app needs. It may not exist for your Mint release; skip it for now, or run 'sudo apt-get update' and retry."
  else
    method_fail dependency "The package manager could not finish ($what). Run 'sudo apt-get install -f' and retry; details are in the log (latest.log)."
  fi
}

# _m_apt_refresh [force]: sudo apt-get update, at most once an hour (stamp file mtime).
_m_apt_refresh() {
  local stamp="$XX_STATE_DIR/apt-updated"
  if [ "${1:-}" != force ] && [ -f "$stamp" ] && [ -n "$(find "$stamp" -mmin -60 2>/dev/null)" ]; then
    return 0
  fi
  _m_apt_sudo apt-get update || return 1
  touch "$stamp" || { log_warn "Could not write $stamp; apt will refresh again next time."; return 0; }
}

# _m_apt_install <pkg>...: refresh the index if due, then install.
_m_apt_install() {
  _m_apt_refresh || return 1
  _m_apt_sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "$@"
}

# _m_apt_ensure <pkg>...: install only the packages that are not installed yet.
_m_apt_ensure() {
  local p missing=()
  for p in "$@"; do
    pkg_installed "$p" || missing+=("$p")
  done
  [ "${#missing[@]}" -eq 0 ] || _m_apt_install "${missing[@]}"
}

# --- packages we added ------------------------------------------------------
# Removing an app must never take software that was on the computer before us
# (Linux Mint ships pipewire, for example). Installs record, per app, only the
# packages that were missing beforehand, in $XX_STATE_DIR/pkgs/<id>; removal
# takes only those, and only after apt shows nothing else would go with them.

_m_pkgs_file() { printf '%s/pkgs/%s\n' "$XX_STATE_DIR" "$1"; }

# _m_missing_pkgs <pkg>...: set the array _M_NEW to the ones not installed right now.
_m_missing_pkgs() {
  local p
  _M_NEW=()
  for p in "$@"; do
    pkg_installed "$p" || _M_NEW+=("$p")
  done
}

# _m_pkgs_record <id> <name>...: add the names to the app's record (no duplicates).
# A record that cannot be written only means a later removal leaves them installed.
_m_pkgs_record() {
  local id="$1" f p
  shift
  [ $# -gt 0 ] || return 0
  f="$(_m_pkgs_file "$id")"
  if ! mkdir -p "${f%/*}"; then
    log_warn "Could not create ${f%/*}, so removing $id later will leave $* installed."
    return 0
  fi
  for p in "$@"; do
    if [ -f "$f" ] && grep -qxF -- "$p" "$f"; then continue; fi
    if ! printf '%s\n' "$p" >> "$f"; then
      log_warn "Could not write $f, so removing $id later will leave $p installed."
      return 0
    fi
  done
}

# _m_apt_remove_ours <id> <pkg>...: remove the packages we added for <id>. The named
# packages we did not add are left alone (and the user is told). Before anything is
# removed, `apt-get -s remove` must show that nothing else would go with them.
_m_apt_remove_ours() {
  local id="$1" f name p sim extra bases=" "
  local -a ours=() gone=() kept=()
  shift
  name="$(cat_name "$id")"
  f="$(_m_pkgs_file "$id")"
  if [ -s "$f" ] && ! mapfile -t ours < "$f"; then
    method_fail unknown "Could not read $f, so nothing was removed. Check its permissions and retry."
    return 1
  fi
  for p in "$@"; do
    [[ " ${ours[*]} " == *" $p "* ]] || kept+=("$p")
  done
  if [ "${#kept[@]}" -gt 0 ]; then
    ui_note "$name: ${kept[*]} — these were already on your system, so they were left alone."
  fi
  for p in "${ours[@]}"; do
    [ -n "$p" ] || continue
    if ! cat_valid_words apt "$p"; then
      method_fail unsupported "The list of packages added for $name ($f) has an unsafe entry ('$p'), so nothing was removed. Delete that file and remove $name with Software Manager."
      return 1
    fi
    if pkg_installed "$p"; then
      gone+=("$p")
      bases+="${p%%:*} "
    fi
  done
  if [ "${#gone[@]}" -eq 0 ]; then
    rm -f "$f" || log_warn "Could not delete $f; it is only a list and can be deleted by hand."
    return 0
  fi
  if ! sim="$(LC_ALL=C apt-get -s remove "${gone[@]}" 2>>"${XX_LOG_FILE:-/dev/null}")"; then
    method_fail dependency "Could not check what removing $name would take with it (apt-get -s remove failed), so nothing was removed. Fix: run 'sudo apt-get install -f', then retry; details are in the log (latest.log)."
    return 1
  fi
  log_info "apt simulation for removing $id: $(printf '%s\n' "$sim" | grep -c '^Remv ') package(s)"
  extra="$(printf '%s\n' "$sim" | XX_M_KEEP="$bases" awk '
    $1 == "Remv" { n = $2; sub(/:.*/, "", n); if (index(ENVIRON["XX_M_KEEP"], " " n " ") == 0) printf "%s ", $2 }')"
  if [ -n "$extra" ]; then
    method_fail dependency "Removing $name would also remove other software that needs it: ${extra% }. Nothing was removed. Fix: keep $name, or check that list and remove it yourself with: sudo apt-get remove ${gone[*]}"
    return 1
  fi
  _m_apt_sudo apt-get remove -y "${gone[@]}" || return 1
  rm -f "$f" || log_warn "Could not delete $f; it is only a list and can be deleted by hand."
}

# _m_ensure_i386 <id>: when i386=yes, add the architecture once (journaled), then refresh.
_m_ensure_i386() {
  [ "$(cat_get "$1" i386)" = yes ] || return 0
  if grep -qx i386 <<< "$(dpkg --print-foreign-architectures)"; then
    return 0
  fi
  # Undo removes i386 only when no 32-bit package is left, so it can never stall the undo.
  # shellcheck disable=SC2016  # the ${Architecture} must reach the undo shell unexpanded
  local undo='if dpkg-query -W -f="\${Architecture}\\n" 2>/dev/null | grep -qx i386; then echo "Kept 32-bit (i386) support: 32-bit packages are still installed."; else sudo dpkg --remove-architecture i386; fi'  # allow-pipe: the undo runs in bash -c, where pipefail is off
  if ! journal_cmd install "sudo dpkg --add-architecture i386" "$undo"; then
    method_fail dependency "Could not enable 32-bit (i386) packages, which this app needs. Run 'sudo dpkg --add-architecture i386' yourself and retry."
    return 1
  fi
  _m_apt_refresh force
}

# fetch_pinned [--fix <text>] <what> <url> <sha256|float> [name]: dl_fetch with a classed
# failure naming <what>; <text> replaces the default fix. The cached path lands in _M_FILE
# (run it in the current shell, never in $(...)).
fetch_pinned() {
  local fix="Check your internet connection and run the installer again." rc=0
  if [ "$1" = --fix ]; then fix="$2"; shift 2; fi
  _M_FILE=""
  _M_FILE="$(dl_fetch "$2" "$3" "${4:-}")" || rc=$?
  [ "$rc" -eq 0 ] && return 0
  method_fail "$(dl_class_for_rc "$rc" || echo unknown)" "Could not get $1 (download step failed, code $rc). $fix"
}

# _m_fetch <id>: fetch_pinned the app's url/sha256.
_m_fetch() {
  local url sha
  url="$(cat_get "$1" url)" || return 1
  sha="$(cat_get "$1" sha256)" || return 1
  fetch_pinned "$(cat_name "$1")" "$url" "$sha"
}

# _m_extract <archive> <dest>: unpack into <dest>, dropping a single top-level dir.
_m_extract() {
  local file="$1" dest="$2" tmp="$2.extract" n first
  rm -rf "$tmp" "$dest"
  mkdir -p "$tmp" || return 1
  case "$file" in
    *.zip) _m_apt_ensure unzip || { rm -rf "$tmp"; return 1; } ;;
  esac
  case "$file" in
    *.zip) run_logged unzip -q "$file" -d "$tmp" || { rm -rf "$tmp"; return 1; } ;;
    *) run_logged tar -xf "$file" -C "$tmp" || { rm -rf "$tmp"; return 1; } ;;
  esac
  n="$(find "$tmp" -mindepth 1 -maxdepth 1 | wc -l)"
  first="$(find "$tmp" -mindepth 1 -maxdepth 1 | sed -n 1p)"
  if [ "${n//[[:space:]]/}" = 1 ] && [ -L "$first" ]; then
    rm -rf "$tmp"
    log_error "The archive's only top-level entry is a symbolic link, which is not allowed. Report this."
    return 1
  fi
  if [ "${n//[[:space:]]/}" = 1 ] && [ -d "$first" ]; then
    mv "$first" "$dest" && rmdir "$tmp"
  else
    mv "$tmp" "$dest"
  fi
}

# _m_find_bin <dir> <bin>: print the path of an executable named bin inside dir.
_m_find_bin() {
  local dir="$1" bin="$2" c
  for c in "$dir/$bin" "$dir/bin/$bin"; do
    if [ -f "$c" ]; then printf '%s\n' "$c"; return 0; fi
  done
  c="$(find "$dir" -maxdepth 3 -type f -name "$bin" | sed -n 1p)"
  [ -n "$c" ] || return 1
  printf '%s\n' "$c"
}

# --- dispatch -------------------------------------------------------------

_m_dispatch() {
  local hook="$1" id="$2" method fn rc=0
  if cat_has_fn "$id" "$hook"; then
    "$id::$hook" || rc=$?
  else
    method="$(cat_get "$id" method)" || return 1
    fn="m_${method//-/_}_$hook"
    if ! declare -F "$fn" >/dev/null; then
      method_fail unsupported "There is no built-in way to $hook '$id' (method '$method'). Report this."
      return 1
    fi
    "$fn" "$id" || rc=$?
  fi
  return "$rc"
}

method_install() {
  local id="${1:?method_install needs an app id}" rc=0
  _m_fail_reset
  _m_ensure_i386 "$id" || return 1
  _m_dispatch install "$id" || rc=$?
  [ "$rc" -eq 0 ] || _m_fail_finish Installing "$id" "$rc"
  return "$rc"
}

# method_check <id>: 0 installed, 1 not installed (or a classed failure).
method_check() {
  local id="${1:?method_check needs an app id}"
  _m_fail_reset
  _m_dispatch check "$id"
}

method_remove() {
  local id="${1:?method_remove needs an app id}" rc=0
  _m_fail_reset
  _m_dispatch remove "$id" || rc=$?
  [ "$rc" -eq 0 ] || _m_fail_finish Removing "$id" "$rc"
  return "$rc"
}

# --- apt ------------------------------------------------------------------

# _m_pkgs <id> [kind]: the validated pkg field (kind: apt (default), flatpak, pipx).
_m_pkgs() {
  local p
  p="$(cat_get "$1" pkg)" || return 1
  if [ -z "$p" ]; then
    method_fail unsupported "App '$1' has no 'pkg' field in the catalog. Report this."
    return 1
  fi
  if ! cat_valid_words "${2:-apt}" "$p"; then
    method_fail unsupported "App '$1' has an unsafe package name ('$p') in the catalog, so it was not installed. Report this."
    return 1
  fi
  printf '%s\n' "$p"
}

# _m_ver <id>: the validated ver field (never empty).
_m_ver() {
  local v
  v="$(cat_get "$1" ver)" || return 1
  if [ -z "$v" ] || ! cat_valid_ver "$v"; then
    method_fail unsupported "App '$1' has a missing or unsafe version ('$v') in the catalog, so it was not installed. Report this."
    return 1
  fi
  printf '%s\n' "$v"
}

# _m_words <string>: split into the array _M_WORDS without globbing.
_m_words() {
  _M_WORDS=()
  read -ra _M_WORDS <<< "${1:-}"
}

m_apt_install() {
  local pkgs
  pkgs="$(_m_pkgs "$1")" || return 1
  _m_words "$pkgs"
  _m_missing_pkgs "${_M_WORDS[@]}"
  _m_apt_install "${_M_WORDS[@]}" || return 1
  _m_pkgs_record "$1" "${_M_NEW[@]}"
}

m_apt_check() {
  local pkgs
  pkgs="$(cat_get "$1" pkg)" || return 1
  [ -n "$pkgs" ] || return 1
  _m_words "$pkgs"
  _m_all_installed "${_M_WORDS[@]}"
}

m_apt_remove() {
  local pkgs
  pkgs="$(_m_pkgs "$1")" || return 1
  _m_words "$pkgs"
  _m_apt_remove_ours "$1" "${_M_WORDS[@]}"
}

# --- deb ------------------------------------------------------------------

m_deb_install() {
  local id="$1" dir base old rc=0 pkg
  pkg="$(cat_get "$id" pkg)" || return 1
  [ -z "$pkg" ] || pkg="$(_m_pkgs "$id")" || return 1
  _m_fetch "$id" || return 1
  dir="$(dirname "$_M_FILE")"
  base="$(basename "$_M_FILE")"
  _m_apt_refresh || return 1
  _m_words "$pkg"
  _m_missing_pkgs "${_M_WORDS[@]}"
  old="$PWD"
  cd "$dir" || { method_fail dependency "Could not open the download folder $dir."; return 1; }
  _m_apt_sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "./$base" || rc=$?
  cd "$old" || log_warn "Could not return to $old."
  [ "$rc" -eq 0 ] || return "$rc"
  _m_pkgs_record "$id" "${_M_NEW[@]}"
}

# Generic deb/appimage/tarball check (ruling R2): dpkg-query on pkg, else command -v bin.
_m_check_pkg_or_bin() {
  local id="$1" pkg bin
  pkg="$(cat_get "$id" pkg)" || return 1
  bin="$(cat_get "$id" bin)" || return 1
  if [ -n "$pkg" ]; then
    if ! cat_valid_words apt "$pkg"; then
      method_fail unsupported "App '$id' has an unsafe package name ('$pkg') in the catalog. Report this."
      return 1
    fi
    _m_words "$pkg"
    _m_all_installed "${_M_WORDS[@]}"
  elif [ -n "$bin" ]; then
    command -v "$bin" >/dev/null 2>&1
  else
    method_fail unsupported "Cannot tell whether '$id' is installed: the catalog entry has neither a 'pkg' nor a 'bin' field. Report this."
    return 1
  fi
}

m_deb_check() { _m_check_pkg_or_bin "$1"; }

m_deb_remove() {
  local pkg
  pkg="$(cat_get "$1" pkg)" || return 1
  if [ -z "$pkg" ]; then
    method_fail unsupported "Cannot remove '$1': the catalog entry has no 'pkg' field. Remove it with Software Manager."
    return 1
  fi
  pkg="$(_m_pkgs "$1")" || return 1
  _m_words "$pkg"
  _m_apt_remove_ours "$1" "${_M_WORDS[@]}"
}

# --- apt-repo -------------------------------------------------------------

# _m_key_primary_fprs <keyfile>: print the fingerprint of every PRIMARY key (pub record)
# in the file, one per line, upper case. Subkey (sub) fingerprints are ignored.
# rc 0 on success; non-zero when gpg itself fails.
_m_key_primary_fprs() {
  local out
  out="$(gpg --show-keys --with-colons "$1" 2>>"${XX_LOG_FILE:-/dev/null}")" || return 1
  printf '%s\n' "$out" | awk -F: '
    $1 == "pub" { want = 1; next }
    $1 == "sub" { want = 0; next }
    $1 == "fpr" && want { print toupper($10); want = 0 }'
}

m_apt_repo_install() {
  local id="$1" url fpr src keyfile fprs nfpr workdir keyring sources_file content rc=0 pkgs name line gh
  local re='^[0-9A-F]{40}$'
  name="$(cat_name "$id")"
  url="$(cat_get "$id" key_url)" || return 1
  fpr="$(cat_get "$id" key_fpr)" || return 1
  src="$(cat_get "$id" sources)" || return 1
  pkgs="$(_m_pkgs "$id")" || return 1
  fpr="$(printf '%s' "$fpr" | tr -d '[:space:]' | tr '[:lower:]' '[:upper:]')"
  if ! [[ "$fpr" =~ $re ]]; then
    method_fail unsupported "The catalog entry for $name has no valid 40-character signing-key fingerprint, so it was not installed. Report this."
    return 1
  fi

  keyfile="$(dl_fetch "$url" float "$id.signing-key" 3>/dev/null)" || {
    rc=$?
    method_fail "$(dl_class_for_rc "$rc" || echo unknown)" "Could not download the signing key for $name (code $rc). Check your internet connection and retry."
    return 1
  }
  fprs="$(_m_key_primary_fprs "$keyfile")" \
    || { method_fail dependency "Could not read the signing key for $name (is gnupg installed? try 'sudo apt install gnupg'). Details are in the log (latest.log)."; return 1; }
  nfpr="$(printf '%s\n' "$fprs" | grep -c .)" || nfpr=0
  if [ "$nfpr" != 1 ] || [ "$fprs" != "$fpr" ]; then
    method_fail checksum "The signing key for $name is not the single key we expect, so it was not installed. This could mean the vendor changed its key; report it and try again later."
    return 1
  fi

  workdir="$(mktemp -d "$XX_CACHE_DIR/repo.XXXXXX")" || { method_fail dependency "Could not create a temporary folder in $XX_CACHE_DIR. Check free disk space."; return 1; }
  keyring="$workdir/$id.gpg"
  gh="$workdir/gnupg"
  # Export only the verified key, via a throw-away keyring home.
  if ! { mkdir -m 700 "$gh" \
      && run_logged env GNUPGHOME="$gh" gpg --batch --import "$keyfile" \
      && run_logged env GNUPGHOME="$gh" gpg --batch --export --output "$keyring" "$fpr" \
      && [ -s "$keyring" ]; }; then
    rm -rf "$workdir"
    method_fail dependency "Could not prepare the signing key for $name. Retry; details are in the log (latest.log)."
    return 1
  fi
  # The catalog may write line breaks as \n. Drop any Signed-By it carries and point at our keyring.
  src="${src//\\n/$'\n'}"
  content=""
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in [Ss]igned-[Bb]y:*) continue ;; esac
    content="$content$line"$'\n'
  done <<< "$src"
  content="${content}Signed-By: ${XX_APT_DIR:-/etc/apt}/keyrings/$id.gpg"$'\n'
  sources_file="$workdir/$id.sources"
  if ! printf '%s' "$content" > "$sources_file"; then
    rm -rf "$workdir"
    method_fail disk_full "Could not write the software-source file for $name. Check free disk space and retry."
    return 1
  fi
  if ! journal_apt_source install "$id" "$sources_file" "$keyring"; then
    rm -rf "$workdir"
    method_fail dependency "Could not add the software source for $name. Check sudo works ('sudo -v') and retry."
    return 1
  fi
  rm -rf "$workdir"
  _m_apt_refresh force || return 1
  _m_words "$pkgs"
  _m_missing_pkgs "${_M_WORDS[@]}"
  _m_apt_sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "${_M_WORDS[@]}" || return 1
  _m_pkgs_record "$id" "${_M_NEW[@]}"
}

m_apt_repo_check() { m_apt_check "$1"; }

# Packages first (only ours); then the software source and key we added (journaled).
m_apt_repo_remove() {
  local apt="${XX_APT_DIR:-/etc/apt}"
  m_apt_remove "$1" || return 1
  if ! { journal_file_uninstall install "$apt/sources.list.d/$1.sources" \
      && journal_file_uninstall install "$apt/keyrings/$1.gpg"; }; then
    method_fail unknown "$(cat_name "$1") was removed, but its software source in $apt could not be. Check that sudo works ('sudo -v') and retry."
    return 1
  fi
  # The removed source's package list is still cached: refresh it on the next install.
  rm -f "$XX_STATE_DIR/apt-updated" || log_warn "Could not delete $XX_STATE_DIR/apt-updated; run 'sudo apt-get update' once."
}

# --- flatpak --------------------------------------------------------------

m_flatpak_install() {
  local id="$1" pkg had=0 before
  pkg="$(_m_pkgs "$id" flatpak)" || return 1
  command -v flatpak >/dev/null 2>&1 || _m_apt_ensure flatpak || return 1
  if ! grep -qx flathub <<< "$(flatpak remotes --user --columns=name 2>>"${XX_LOG_FILE:-/dev/null}")"; then
    run_logged flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo \
      || { method_fail network "Could not add the Flathub app store. Check your internet connection and retry."; return 1; }
  fi
  # Already there before us: never ours to remove later.
  if run_logged flatpak info --user "$pkg"; then had=1; fi
  before="$(_m_log_size)"
  if ! run_logged flatpak install --user -y --noninteractive flathub "$pkg"; then
    if _m_is_net_error "$(_m_log_since "$before")"; then
      method_fail network "Flatpak could not download $(cat_name "$id"). $_M_NET_FIX"
    else
      method_fail dependency "Flatpak could not install $(cat_name "$id"). Retry; details are in the log (latest.log)."
    fi
    return 1
  fi
  [ "$had" = 1 ] || _m_pkgs_record "$id" "$pkg"
}

m_flatpak_check() {
  local pkg
  pkg="$(cat_get "$1" pkg)" || return 1
  [ -n "$pkg" ] || return 1
  run_logged flatpak info --user "$pkg"
}

m_flatpak_remove() {
  local pkg f
  pkg="$(_m_pkgs "$1" flatpak)" || return 1
  f="$(_m_pkgs_file "$1")"
  if [ ! -s "$f" ] || ! grep -qxF -- "$pkg" "$f"; then
    ui_note "$(cat_name "$1"): $pkg — this was already on your system, so it was left alone."
    return 0
  fi
  run_logged flatpak uninstall --user -y --noninteractive "$pkg" \
    || { method_fail dependency "Flatpak could not remove $(cat_name "$1"). Retry, or run 'flatpak uninstall --user $pkg'."; return 1; }
  rm -f "$f" || log_warn "Could not delete $f; it is only a list and can be deleted by hand."
}

# --- appimage and menu entries ---------------------------------------------

# desktop_entry_write <file> <Key=Value>...: a .desktop (or .directory) file: the
# [Desktop Entry] line, then each argument as its own line, in order. Values go in as
# given: quote an Exec program with _m_desktop_quote first. rc 1 when it cannot be written.
desktop_entry_write() {
  local f="$1"
  shift
  printf '%s\n' '[Desktop Entry]' "$@" > "$f"
}

# _m_data_home: the base folder of the user's menu entries and icons.
_m_data_home() { printf '%s\n' "${XDG_DATA_HOME:-$HOME/.local/share}"; }
# desktop_apps_dir: where the user's app-menu entries live.
desktop_apps_dir() { printf '%s/applications\n' "$(_m_data_home)"; }

# desktop_app_entry <id> <Name> <comment> <command> [icon file]: the app-menu entry
# $(desktop_apps_dir)/<id>.desktop, Exec quoted. Without an icon file the app's
# catalog icon is used (app_icon_install).
desktop_app_entry() {
  local dir old v="${5:-}"
  local -a icon=()
  dir="$(desktop_apps_dir)"
  if [ -z "$v" ]; then
    app_icon_install "$1"
    v="$_M_ICON"
    # An icon that could not be installed never replaces the one the entry already has.
    if [ "$_M_ICON_OK" = 0 ] && old="$(desktop_entry_icon "$dir/$1.desktop")" && [ -n "$old" ]; then v="$old"; fi
  fi
  # Icon= takes a plain path (no quoting rules), so only one without a line break.
  if [ -n "$v" ] && [[ "$v" != *$'\n'* ]]; then icon=("Icon=$v"); fi
  mkdir -p "$dir" || return 1
  desktop_entry_write "$dir/$1.desktop" Type=Application "Name=$2" "Comment=$3" "Exec=$(_m_desktop_quote "$4")" \
    Terminal=false "Categories=HamRadio;Network;" "${icon[@]}"
}

# --- app icons -------------------------------------------------------------
# An app's catalog `icon` is either a stock icon name (used as is) or a PNG in the
# checkout's assets/icons (AmRRON's images, see assets/icons/SOURCE.md). A PNG is
# copied into the user's hicolor theme as <prefix>-<id> at its own size, so Icon= is a
# plain theme name. A missing or unusable PNG never fails an install: a warning, and
# the menu entry gets the generic icon below.
_M_ICON_FALLBACK=applications-other
_M_ICON_SIDES="16 22 24 32 48 64 96 128 256 512"

_m_icon_theme_dir() { printf '%s/icons/hicolor\n' "$(_m_data_home)"; }
# _m_icon_journal <id>: the journal's do-command for an app's icon (a no-op naming it).
_m_icon_journal() { printf ': app icon %s-%s\n' "$XX_PREFIX" "$1"; }

# _m_png_side <file>: the side in pixels of a square PNG of a hicolor size, else rc 1.
_m_png_side() {
  local s w h
  local -a b
  s="$(od -An -v -tu1 -N24 "$1" 2>/dev/null)" || return 1
  read -r -a b <<< "${s//$'\n'/ }"
  [ "${#b[@]}" -eq 24 ] || return 1
  [ "${b[*]:0:8}" = "137 80 78 71 13 10 26 10" ] || return 1
  w=$(( (b[16] << 24) | (b[17] << 16) | (b[18] << 8) | b[19] ))
  h=$(( (b[20] << 24) | (b[21] << 16) | (b[22] << 8) | b[23] ))
  if [ "$w" -ne "$h" ] || ! _cat_in_list "$w" "$_M_ICON_SIDES"; then return 1; fi
  printf '%s\n' "$w"
}

# _m_icon_cache_refresh: a running menu notices the change. Rebuild the theme's cache
# only when one exists (without one GTK reads the folders), and touch the icons folder.
_m_icon_cache_refresh() {
  local dir
  dir="$(_m_icon_theme_dir)"
  if [ -f "$dir/icon-theme.cache" ] && command -v gtk-update-icon-cache >/dev/null 2>&1; then
    run_logged gtk-update-icon-cache -f -t -q "$dir" \
      || log_warn "Could not refresh the icon cache in $dir; new menu icons may show after you log out and in."
  fi
  [ ! -d "${dir%/*}" ] || touch "${dir%/*}" 2>/dev/null \
    || log_warn "Could not touch ${dir%/*}; new menu icons may show after you log out and in."
}

# desktop_entry_icon <file>: the Icon= value of the file's [Desktop Entry] group
# (rc 1 when the file or the line is missing).
desktop_entry_icon() {
  [ -f "$1" ] || return 1
  awk '/^\[/ { g = ($0 == "[Desktop Entry]"); next }
    g && /^Icon=/ { print substr($0, 6); found = 1; exit }
    END { exit !found }' "$1"
}

# app_icon_install <id>: install the app's catalog icon; the Icon= value lands in _M_ICON
# (empty when the catalog names none) and _M_ICON_OK is 0 when it fell back to the
# generic icon. Run it in the current shell. Always rc 0. An icon already in place byte
# for byte is not copied again (and the cache is left alone).
app_icon_install() {
  local id="$1" v src side dest undo
  _M_ICON=""
  _M_ICON_OK=0
  v="$(cat_get "$id" icon 2>/dev/null)" || return 0
  case "$v" in
    "") _M_ICON_OK=1; return 0 ;;
    *.png) ;;
    *) _M_ICON="$v"; _M_ICON_OK=1; return 0 ;;
  esac
  _M_ICON="$_M_ICON_FALLBACK"
  src="$XX_REPO_DIR/assets/icons/$v"
  if [ ! -f "$src" ]; then
    log_warn "The menu icon $v for $id is missing from $XX_REPO_DIR/assets/icons, so its menu entry uses a generic icon. Run '$XX_PREFIX update' to repair the installer files."
    return 0
  fi
  if ! side="$(_m_png_side "$src")"; then
    log_warn "The menu icon $src is not a square PNG of a standard size, so $id's menu entry uses a generic icon. Report this."
    return 0
  fi
  dest="$(_m_icon_theme_dir)/${side}x$side/apps/$XX_PREFIX-$id.png"
  if [ -f "$dest" ] && cmp -s "$src" "$dest"; then
    _M_ICON="$XX_PREFIX-$id"
    _M_ICON_OK=1
    return 0
  fi
  if ! { mkdir -p "${dest%/*}" && cp -f "$src" "$dest" && chmod 644 "$dest"; } 2>/dev/null; then
    log_warn "Could not copy the menu icon for $id into ${dest%/*}, so its menu entry uses a generic icon. Check free disk space and permissions on ~/.local/share/icons."
    return 0
  fi
  printf -v undo 'rm -f %q/*/apps/%q' "$(_m_icon_theme_dir)" "$XX_PREFIX-$id.png"
  journal_cmd install "$(_m_icon_journal "$id")" "$undo" \
    || log_warn "Could not record the menu icon $dest for undo; '$XX_PREFIX setup --remove $id' still deletes it."
  _M_ICON="$XX_PREFIX-$id"
  _M_ICON_OK=1
  _m_icon_cache_refresh
}

# app_icon_remove <id>: delete the icon app_icon_install added (every size) and its
# journal row. Never fails the remove: a leftover icon only gets a warning.
app_icon_remove() {
  local id="$1" f
  local -a icons=()
  for f in "$(_m_icon_theme_dir)"/*/apps/"$XX_PREFIX-$id.png"; do
    [ ! -e "$f" ] || icons+=("$f")
  done
  journal_cmd_uninstall install "$(_m_icon_journal "$id")" \
    || log_warn "Could not undo the journal row for $id's menu icon; it is deleted below."
  [ "${#icons[@]}" -gt 0 ] || return 0
  rm -f "${icons[@]}" || log_warn "Could not delete the menu icon ${icons[*]}; delete it yourself."
  _m_icon_cache_refresh
  return 0
}

# _m_desktop_quote <path>: a quoted Exec argument per the Desktop Entry spec
# (the backslash is doubled once more for the .desktop string layer).
_m_desktop_quote() {
  local s="$1" out="" c i
  for ((i = 0; i < ${#s}; i++)); do
    c="${s:i:1}"
    case "$c" in
      $'\\') out+=$'\\\\' ;;
      '"') out+='\\"' ;;
      '`') out+='\\`' ;;
      '$') out+='\\$' ;;
      '%') out+='%%' ;;
      *) out+="$c" ;;
    esac
  done
  printf '"%s"\n' "$out"
}

_m_appimage_paths() { # <id>: sets _M_APPIMAGE and _M_DESKTOP
  local name
  name="$(cat_name "$1")"
  name="${name// /}"
  name="${name//\//}"
  _M_APPIMAGE="$HOME/Applications/$name.AppImage"
  _M_DESKTOP="$(desktop_apps_dir)/$1.desktop"
}

m_appimage_install() {
  local id="$1" name desc
  _m_fetch "$id" || return 1
  _m_apt_ensure libfuse2t64 || return 1
  _m_appimage_paths "$id" || return 1
  name="$(cat_name "$id")"
  desc="$(cat_get "$id" desc)" || return 1
  if ! { mkdir -p "$HOME/Applications" "$(desktop_apps_dir)" \
      && cp -f "$_M_FILE" "$_M_APPIMAGE" \
      && chmod +x "$_M_APPIMAGE"; }; then
    method_fail disk_full "Could not save $name into $HOME/Applications. Check free disk space and retry."
    return 1
  fi
  desktop_app_entry "$id" "$name" "$desc" "$_M_APPIMAGE" \
    || { method_fail disk_full "Could not write the menu entry $_M_DESKTOP. Check free disk space and retry."; return 1; }
}

m_appimage_check() {
  _m_appimage_paths "$1" || return 1
  [ -x "$_M_APPIMAGE" ]
}

m_appimage_remove() {
  _m_appimage_paths "$1" || return 1
  rm -f "$_M_APPIMAGE" "$_M_DESKTOP" \
    || { method_fail unknown "Could not delete $_M_APPIMAGE. Remove it by hand."; return 1; }
  app_icon_remove "$1"
}

# --- tarball --------------------------------------------------------------

_m_tarball_paths() { # <id>: sets _M_TDIR and _M_TLINK (link empty when no bin)
  local ver bin
  ver="$(_m_ver "$1")" || return 1
  bin="$(cat_get "$1" bin)" || return 1
  _M_TDIR="$HOME/.local/opt/$1-$ver"
  _M_TLINK=""
  [ -z "$bin" ] || _M_TLINK="$HOME/.local/bin/$bin"
}

m_tarball_install() {
  local id="$1" bin target
  _m_fetch "$id" || return 1
  _m_tarball_paths "$id" || return 1
  bin="$(cat_get "$id" bin)" || return 1
  if ! { mkdir -p "$HOME/.local/opt" "$HOME/.local/bin" && _m_extract "$_M_FILE" "$_M_TDIR"; }; then
    method_fail unknown "Could not unpack $(cat_name "$id") into $_M_TDIR. Check free disk space and retry."
    return 1
  fi
  [ -n "$bin" ] || return 0
  target="$(_m_find_bin "$_M_TDIR" "$bin")" \
    || { method_fail dependency "Unpacked $(cat_name "$id") but could not find the program '$bin' inside it. Report this."; return 1; }
  if ! { chmod +x "$target" && ln -sfn "$target" "$_M_TLINK"; }; then
    method_fail unknown "Could not link $bin into $HOME/.local/bin. Check permissions and retry."
    return 1
  fi
}

m_tarball_check() {
  _m_tarball_paths "$1" || return 1
  [ -d "$_M_TDIR" ] || return 1
  [ -z "$_M_TLINK" ] || [ -L "$_M_TLINK" ]
}

m_tarball_remove() {
  _m_tarball_paths "$1" || return 1
  rm -rf "$_M_TDIR" \
    || { method_fail unknown "Could not delete $_M_TDIR. Remove it by hand."; return 1; }
  [ -z "$_M_TLINK" ] || rm -f "$_M_TLINK"
}

# --- pipx -----------------------------------------------------------------

m_pipx_install() {
  local id="$1" pkg ver before
  pkg="$(_m_pkgs "$id" pipx)" || return 1
  ver="$(_m_ver "$id")" || return 1
  command -v pipx >/dev/null 2>&1 || _m_apt_ensure pipx || return 1
  before="$(_m_log_size)"
  if ! run_logged pipx install "$pkg==$ver"; then
    if _m_is_net_error "$(_m_log_since "$before")"; then
      method_fail network "pipx could not download $(cat_name "$id"). $_M_NET_FIX"
    else
      method_fail dependency "pipx could not install $(cat_name "$id"). Retry; details are in the log (latest.log)."
    fi
    return 1
  fi
}

m_pipx_check() {
  local pkg ver list
  pkg="$(cat_get "$1" pkg)" || return 1
  ver="$(cat_get "$1" ver)" || return 1
  command -v pipx >/dev/null 2>&1 || return 1
  list="$(pipx list --short 2>>"${XX_LOG_FILE:-/dev/null}")" || return 1
  grep -qixF -- "$pkg $ver" <<< "$list"
}

m_pipx_remove() {
  local pkg
  pkg="$(_m_pkgs "$1" pipx)" || return 1
  run_logged pipx uninstall "$pkg" \
    || { method_fail dependency "pipx could not remove $(cat_name "$1"). Retry, or run 'pipx uninstall $pkg'."; return 1; }
}

# --- source ---------------------------------------------------------------

# _m_source_paths <id>: sets _M_SDIRNAME, _M_STARGET, _M_SDO, _M_SUNDO.
_m_source_paths() {
  local ver opt tgt only alt
  ver="$(_m_ver "$1")" || return 1
  only="$(cat_get "$1" stow_only)" || return 1
  _M_SIGN=()
  if [ -n "$only" ]; then
    # Link only these top-level folders (e.g. bin); the rest stays private in /opt.
    alt="${only// /|}"
    _M_SIGN=("--ignore=^(?!($alt)(/|\$))[^/]+(/.*)?")
  fi
  opt="$(_m_opt_dir)"
  tgt="${XX_STOW_TARGET:-/usr/local}"
  _M_SDIRNAME="$1-$ver"
  _M_STARGET="$opt/$_M_SDIRNAME"
  if [ "${#_M_SIGN[@]}" -gt 0 ]; then
    printf -v _M_SDO 'sudo stow --ignore=%q -d %q -t %q %q' "${_M_SIGN[0]#--ignore=}" "$opt" "$tgt" "$_M_SDIRNAME"
    printf -v _M_SUNDO 'sudo stow -D --ignore=%q -d %q -t %q %q && sudo rm -rf %q' "${_M_SIGN[0]#--ignore=}" "$opt" "$tgt" "$_M_SDIRNAME" "$_M_STARGET"
  else
    printf -v _M_SDO 'sudo stow -d %q -t %q %q' "$opt" "$tgt" "$_M_SDIRNAME"
    printf -v _M_SUNDO 'sudo stow -D -d %q -t %q %q && sudo rm -rf %q' "$opt" "$tgt" "$_M_SDIRNAME" "$_M_STARGET"
  fi
}

# _m_stow_ensure: GNU stow links source builds into /usr/local and unlinks them on
# removal. Stock Linux Mint does not ship it, so it is installed (only when missing)
# before it is needed. Like build_deps it is shared, so no app's removal takes it away.
_m_stow_ensure() { _m_apt_ensure stow; }

m_source_install() {
  local id="$1" build deps tmp src stage prefix rc=0
  build="$(cat_get "$id" build)" || return 1
  deps="$(cat_get "$id" build_deps)" || return 1
  _m_source_paths "$id" || return 1
  prefix="$_M_STARGET"
  _m_fetch "$id" || return 1
  if [ -n "$deps" ]; then
    if ! cat_valid_words apt "$deps"; then
      method_fail unsupported "App '$id' has unsafe build dependencies ('$deps') in the catalog, so it was not built. Report this."
      return 1
    fi
    _m_words "$deps"
    _m_apt_ensure "${_M_WORDS[@]}" || return 1
  fi
  # Before the (long) build, so a missing stow fails fast instead of after it.
  _m_stow_ensure || return 1
  if ! { mkdir -p "$XX_CACHE_DIR" && tmp="$(mktemp -d "$XX_CACHE_DIR/build.XXXXXX")"; }; then
    method_fail disk_full "Could not create a build folder in $XX_CACHE_DIR. Check free disk space and retry."
    return 1
  fi
  src="$tmp/src"
  stage="$tmp/stage"
  mkdir -p "$stage"
  if ! _m_extract "$_M_FILE" "$src"; then
    rm -rf "$tmp"
    method_fail build "Could not unpack the source code for $(cat_name "$id"). The download may be damaged; delete ~/.cache/$XX_NAME/downloads and retry."
    return 1
  fi
  log_info "Building $id in $src (PREFIX=$prefix)"
  ( cd "$src" && run_logged env PREFIX="$prefix" DESTDIR="$stage" bash -c "$build" ) || rc=$?
  if [ "$rc" -ne 0 ]; then
    rm -rf "$tmp"
    method_fail build "Building $(cat_name "$id") from source failed (code $rc). The build log is in latest.log; fix the cause or skip this app and report it."
    return 1
  fi
  if [ ! -d "$stage$prefix" ]; then
    rm -rf "$tmp"
    method_fail build "The build of $(cat_name "$id") finished but installed nothing under \$DESTDIR\$PREFIX. This is a catalog bug; report it."
    return 1
  fi
  if ! _m_source_deploy "$stage$prefix"; then
    rm -rf "$tmp"
    method_fail build "Could not install $(cat_name "$id") into $_M_STARGET. Check free disk space and that sudo works ('sudo -v'), then retry."
    return 1
  fi
  rm -rf "$tmp"
  # Libraries stowed into /usr/local/lib are only found once the linker cache is refreshed.
  if ! run_logged sudo ldconfig; then
    method_fail build "$(cat_name "$id") was installed, but 'sudo ldconfig' (which makes its libraries findable) failed. Run 'sudo ldconfig' yourself, then retry."
    return 1
  fi
}

# _m_source_deploy <staged-tree>: copy to the opt dir and stow it (journaled).
# If linking or journaling fails, the copied tree is removed again.
_m_source_deploy() {
  local staged="$1" opt
  opt="$(_m_opt_dir)"
  if [ -d "$_M_STARGET" ]; then
    run_logged sudo stow -D "${_M_SIGN[@]}" -d "$opt" -t "${XX_STOW_TARGET:-/usr/local}" "$_M_SDIRNAME" || return 1
    run_logged sudo rm -rf "$_M_STARGET" || return 1
  fi
  run_logged sudo mkdir -p "$opt" || return 1
  run_logged sudo cp -a "$staged" "$_M_STARGET" || { run_logged sudo rm -rf "$_M_STARGET"; return 1; }
  if _journal_has install cmd "$_M_SDO" "$_M_SUNDO"; then
    run_logged bash -c "$_M_SDO" || { run_logged sudo rm -rf "$_M_STARGET"; return 1; }   # already journaled: relink
  else
    journal_cmd install "$_M_SDO" "$_M_SUNDO" || { run_logged sudo rm -rf "$_M_STARGET"; return 1; }
  fi
}

# Installed means: the opt dir exists AND our journal row says it was stowed.
m_source_check() {
  _m_source_paths "$1" || return 1
  [ -d "$_M_STARGET" ] && _journal_has install cmd "$_M_SDO" "$_M_SUNDO"
}

m_source_remove() {
  local line
  _m_source_paths "$1" || return 1
  if [ -d "$_M_STARGET" ]; then
    _m_stow_ensure || return 1
    run_logged bash -c "$_M_SUNDO" \
      || { method_fail unknown "Could not remove $_M_STARGET. Run 'stow -D' and delete it by hand: $_M_SUNDO"; return 1; }
  fi
  line="$(journal_list install | awk -F'\t' -v d="$_M_SDO" -v u="$_M_SUNDO" '$3 == "cmd" && $4 == d && $5 == u && !f { print; f = 1 }')" || line=""
  [ -z "$line" ] || _journal_remove_line "$line"
}

# --- bookmark -------------------------------------------------------------

_m_bm_file() { printf '%s/bookmarks.html\n' "$XX_CONFIG_DIR"; }

_m_html_escape() {
  local s="$1"
  s="${s//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"; s="${s//\"/&quot;}"
  printf '%s\n' "$s"
}

# _m_bm_fields <id>: sets _M_BMURL and _M_BMNAME (raw); fails on an empty url.
_m_bm_fields() {
  local raw
  raw="$(cat_get "$1" url)" || return 1
  if [ -z "$raw" ]; then
    method_fail unsupported "The bookmark '$1' has no url in the catalog. Report this."
    return 1
  fi
  _M_BMURL="$raw"
  _M_BMNAME="$(cat_name "$1")"
}

# --- Firefox policy (bookmarks on the toolbar) -----------------------------
# Firefox on Linux reads /etc/firefox/policies/policies.json (XX_FIREFOX_POLICY overrides,
# for tests). Our bookmarks are the "Bookmarks" entries whose Folder is "Ranger"; every
# other policy and bookmark in the file is kept. Changes go through the journal (scope
# install), so undo restores the previous file exactly, or removes it if there was none.

_m_ffpol_file() { printf '%s\n' "${XX_FIREFOX_POLICY:-/etc/firefox/policies/policies.json}"; }

# _m_ffpol_ok <json>: 0 when it is an object whose policies (if any) is an object and whose
# Bookmarks (if any) is an array, so our merge cannot damage it.
_m_ffpol_ok() {
  printf '%s' "$1" | jq -e '
    type == "object" and ((.policies // {}) | type == "object")
    and (((.policies // {}).Bookmarks // []) | type == "array")' >/dev/null 2>&1
}

# _m_ffpol_has <url>: 0 when the policy file lists that bookmark in our folder.
_m_ffpol_has() {
  local f
  f="$(_m_ffpol_file)"
  [ -f "$f" ] && jq -e --arg u "$1" 'any((.policies.Bookmarks // [])[]?; .Folder == "Ranger" and .URL == $u)' "$f" >/dev/null 2>&1
}

# _m_ffpol_sync <add|del> <url> [name]: merge our entry into (or out of) the policy file.
# Sets _M_FFPOL_OK=1 when the policy is in place. Never fails the app: on a problem it
# warns and leaves bookmarks.html as the way in.
_m_ffpol_sync() {
  local op="$1" url="$2" name="${3:-}" f cur="" new tmp backup
  _M_FFPOL_OK=0
  f="$(_m_ffpol_file)"
  if ! command -v jq >/dev/null 2>&1; then
    log_warn "jq is missing, so the bookmarks were not added to Firefox. Install jq and run this again."
    return 0
  fi
  if sudo test -e "$f"; then
    cur="$(sudo cat "$f")" || { log_warn "Could not read $f, so the bookmarks were not added to Firefox."; return 0; }
    if ! _m_ffpol_ok "$cur"; then
      log_warn "Firefox policy file $f is not valid JSON (or has an unexpected layout), so it was left alone and the bookmarks were not added to Firefox. Fix or remove it, then run this again."
      return 0
    fi
  else
    [ "$op" = add ] || return 0
    cur='{}'
  fi
  if [ "$op" = add ]; then
    new="$(printf '%s' "$cur" | jq --arg u "$url" --arg n "$name" '
      .policies.Bookmarks = ((.policies.Bookmarks // []) as $b
        | if any($b[]; .Folder == "Ranger" and .URL == $u) then $b
          else $b + [{Title: $n, URL: $u, Placement: "toolbar", Folder: "Ranger"}] end)')" \
      || { log_warn "Could not update the Firefox bookmark list. Bookmarks stay in bookmarks.html."; return 0; }
  else
    new="$(printf '%s' "$cur" | jq --arg u "$url" '
      if (.policies.Bookmarks // null) == null then .
      else .policies.Bookmarks |= map(select((.Folder == "Ranger" and .URL == $u) | not))
        | if (.policies.Bookmarks | length) == 0 then del(.policies.Bookmarks) else . end end')" \
      || { log_warn "Could not update the Firefox bookmark list. Remove the bookmark by hand."; return 0; }
  fi
  _M_FFPOL_OK=1
  if [ "$(printf '%s' "$cur" | jq -S .)" = "$(printf '%s' "$new" | jq -S .)" ] && sudo test -e "$f"; then
    return 0   # nothing to change
  fi
  if [ "$op" = del ] && [ "$(printf '%s' "$new" | jq -c '(.policies // {}) | length')" = 0 ]; then
    # We made this file and nothing else is in it now: put things back as they were.
    backup="$(journal_list install | awk -F'\t' -v d="$f" '$3 == "file" && $4 == d && !f { print $5; f = 1 }')" || backup=""
    if [ "$backup" = "-" ]; then
      journal_file_uninstall install "$f" || log_warn "Could not remove $f. Delete it by hand if Firefox still shows the Ranger folder."
      return 0
    fi
  fi
  tmp="$(mktemp "$XX_CACHE_DIR/ffpol.XXXXXX")" || { log_warn "Could not make a temporary file. Bookmarks stay in bookmarks.html."; _M_FFPOL_OK=0; return 0; }
  printf '%s\n' "$new" > "$tmp"
  if ! journal_file_install install "$tmp" "$f" 0644; then
    log_warn "Could not update $f. Bookmarks stay in bookmarks.html."
    _M_FFPOL_OK=0
  fi
  rm -f "$tmp"
  return 0
}

# _m_bm_add <url> <name>: add one bookmark to bookmarks.html (once per url) and to
# Firefox's policy file. Also used by catalog overrides that add several bookmarks
# (amrron-library).
_m_bm_add() {
  local url name f note
  url="$(_m_html_escape "$1")"
  name="$(_m_html_escape "$2")"
  f="$(_m_bm_file)"
  mkdir -p "$(dirname "$f")" || { method_fail disk_full "Could not create $(dirname "$f"). Check free disk space and retry."; return 1; }
  if [ ! -f "$f" ]; then
    printf '%s\n' '<!DOCTYPE NETSCAPE-Bookmark-file-1>' \
      '<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">' \
      '<TITLE>Bookmarks</TITLE>' '<H1>Bookmarks</H1>' '<DL><p>' '</DL><p>' > "$f" \
      || { method_fail disk_full "Could not write $f. Check free disk space and retry."; return 1; }
  fi
  if ! grep -qF "HREF=\"$url\"" "$f"; then
    if ! XX_BM_LINE="    <DT><A HREF=\"$url\">$name</A>" write_atomic "$f" awk '
        /^<\/DL><p>$/ && !done { print ENVIRON["XX_BM_LINE"]; done = 1 } { print }' "$f"; then
      method_fail disk_full "Could not update $f. Check free disk space and retry."
      return 1
    fi
  fi
  _m_ffpol_sync add "$1" "$2"
  note="$XX_STATE_DIR/bookmarks-note"
  if [ ! -f "$note" ]; then
    if [ "$_M_FFPOL_OK" = 1 ]; then
      ui_note "Your bookmarks are in Firefox's toolbar, in the \"Ranger\" folder. If Firefox is open, restart it to see them. A copy for other browsers is in $f."
    else
      ui_note "Bookmarks saved to $f. Firefox could not be set up automatically; import that file from Firefox's Bookmarks > Manage Bookmarks > Import and Backup."
    fi
    # Marked shown only once it reached the user: kept for the run summary, or on a terminal.
    if ui_notes_captured || [ -t 1 ]; then
      : > "$note" || log_warn "Could not write $note; the note may show again."
    fi
  fi
}

# _m_bm_has <url>: 0 when bookmarks.html has that url (and, when Firefox's policy file
# is usable, that file has it too).
_m_bm_has() {
  local f pf cur
  f="$(_m_bm_file)"
  [ -f "$f" ] && grep -qF "HREF=\"$(_m_html_escape "$1")\"" "$f" || return 1
  pf="$(_m_ffpol_file)"
  command -v jq >/dev/null 2>&1 || return 0
  if [ -f "$pf" ]; then
    cur="$(cat "$pf" 2>/dev/null)" || return 0
    _m_ffpol_ok "$cur" || return 0   # malformed: we never touch it, so don't loop on it
  fi
  _m_ffpol_has "$1"
}

# _m_bm_del <url>: remove that url's bookmark (nothing else).
_m_bm_del() {
  local f
  f="$(_m_bm_file)"
  _m_ffpol_sync del "$1"
  [ -f "$f" ] || return 0
  # shellcheck disable=SC2016  # an awk program, not shell
  if ! XX_BM_URL="HREF=\"$(_m_html_escape "$1")\"" write_atomic "$f" awk 'index($0, ENVIRON["XX_BM_URL"]) == 0' "$f"; then
    method_fail unknown "Could not update $f. Remove the bookmark by hand."
    return 1
  fi
}

m_bookmark_install() {
  _m_bm_fields "$1" || return 1
  _m_bm_add "$_M_BMURL" "$_M_BMNAME"
}

m_bookmark_check() {
  _m_bm_fields "$1" || return 1
  _m_bm_has "$_M_BMURL"
}

m_bookmark_remove() {
  _m_bm_fields "$1" || return 1
  _m_bm_del "$_M_BMURL"
}

# --- config ---------------------------------------------------------------

m_config_install() { return 0; }
m_config_check() { return 0; }
m_config_remove() { return 0; }
