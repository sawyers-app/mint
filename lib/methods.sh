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

# method_fail <class> <plain-English message>: always returns 1.
method_fail() {
  local class="${1:-unknown}" msg="${2:-The install failed.}"
  log_error "$msg"
  XX_FAIL_CLASS="$class"
  if [ -n "${XX_FAIL_FILE:-}" ]; then
    printf '%s\n' "$class" > "$XX_FAIL_FILE" \
      || log_warn "Could not record the failure class in $XX_FAIL_FILE."
  fi
  return 1
}

# --- helpers --------------------------------------------------------------

_m_name() { local n; n="$(cat_get "$1" name)" || return 1; printf '%s\n' "${n:-$1}"; }

_m_opt_dir() { printf '%s\n' "${XX_OPT_DIR:-/opt}"; }

# _m_pkg_installed <pkg>: 0 when dpkg reports it as installed (ii).
_m_pkg_installed() {
  local out
  out="$(dpkg-query -W -f='${db:Status-Abbrev}' "$1" 2>/dev/null)" || return 1
  [ "${out%% *}" = ii ]
}

_m_all_installed() {
  local p
  for p in "$@"; do
    _m_pkg_installed "$p" || return 1
  done
}

# _m_apt_sudo <args...>: run `sudo <args>` through run_logged; on failure classify
# the new log lines (lock / interrupted dpkg / unknown package / other) and fail.
_m_apt_sudo() {
  local before=0 rc=0 out
  if [ -n "${XX_LOG_FILE:-}" ]; then
    before="$(wc -c < "$XX_LOG_FILE")" || before=0
    before="${before//[[:space:]]/}"
  fi
  run_logged sudo "$@" || rc=$?
  [ "$rc" -ne 0 ] || return 0
  out=""
  if [ -n "${XX_LOG_FILE:-}" ]; then
    out="$(tail -c +"$((before + 1))" "$XX_LOG_FILE")" || out=""
  fi
  case "$out" in
    *"Could not get lock"*)
      method_fail apt_lock "Another program is using the package system (apt is locked). Close Software Manager or Update Manager, wait a minute, then run the installer again." ;;
    *"dpkg was interrupted"*)
      method_fail dpkg_interrupted "A previous package install was interrupted. Run 'sudo dpkg --configure -a' in a terminal, then run the installer again." ;;
    *"Unable to locate package"*)
      method_fail unsupported "Linux Mint could not find a package this app needs. It may not exist for your Mint release; skip it for now, or run 'sudo apt-get update' and retry." ;;
    *)
      method_fail dependency "The package manager could not finish (apt exit code $rc). Run 'sudo apt-get install -f' and retry; details are in the log (latest.log)." ;;
  esac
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
    _m_pkg_installed "$p" || missing+=("$p")
  done
  [ "${#missing[@]}" -eq 0 ] || _m_apt_install "${missing[@]}"
}

# _m_ensure_i386 <id>: when i386=yes, add the architecture once (journaled), then refresh.
_m_ensure_i386() {
  [ "$(cat_get "$1" i386)" = yes ] || return 0
  if dpkg --print-foreign-architectures | grep -qx i386; then
    return 0
  fi
  if ! journal_cmd install "sudo dpkg --add-architecture i386" "sudo dpkg --remove-architecture i386"; then
    method_fail dependency "Could not enable 32-bit (i386) packages, which this app needs. Run 'sudo dpkg --add-architecture i386' yourself and retry."
    return 1
  fi
  _m_apt_refresh force
}

# _m_fetch <id>: dl_fetch the app's url/sha256; the cached path lands in _M_FILE.
_m_fetch() {
  local id="$1" url sha rc=0 class name
  url="$(cat_get "$id" url)" || return 1
  sha="$(cat_get "$id" sha256)" || return 1
  name="$(_m_name "$id")" || return 1
  _M_FILE=""
  _M_FILE="$(dl_fetch "$url" "$sha")" || rc=$?
  if [ "$rc" -ne 0 ]; then
    class="$(dl_class_for_rc "$rc")" || class=unknown
    method_fail "$class" "Could not get $name (download step failed, code $rc). Check your internet connection and run the installer again."
    return 1
  fi
}

# _m_extract <archive> <dest>: unpack into <dest>, dropping a single top-level dir.
_m_extract() {
  local file="$1" dest="$2" tmp="$2.extract" n first
  rm -rf "$tmp" "$dest"
  mkdir -p "$tmp" || return 1
  case "$file" in
    *.zip) run_logged unzip -q "$file" -d "$tmp" || { rm -rf "$tmp"; return 1; } ;;
    *) run_logged tar -xf "$file" -C "$tmp" || { rm -rf "$tmp"; return 1; } ;;
  esac
  n="$(find "$tmp" -mindepth 1 -maxdepth 1 | wc -l)"
  first="$(find "$tmp" -mindepth 1 -maxdepth 1 | head -n 1)"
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
  c="$(find "$dir" -maxdepth 3 -type f -name "$bin" | head -n 1)"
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
  XX_FAIL_CLASS=""
  _m_ensure_i386 "$id" || return 1
  _m_dispatch install "$id" || rc=$?
  if [ "$rc" -ne 0 ] && [ -z "$XX_FAIL_CLASS" ]; then
    method_fail unknown "Installing '$id' failed (code $rc). See the log (latest.log) for details, then retry."
  fi
  return "$rc"
}

# method_check <id>: 0 installed, 1 not installed (or a classed failure).
method_check() {
  local id="${1:?method_check needs an app id}"
  XX_FAIL_CLASS=""
  _m_dispatch check "$id"
}

method_remove() {
  local id="${1:?method_remove needs an app id}" rc=0
  XX_FAIL_CLASS=""
  _m_dispatch remove "$id" || rc=$?
  if [ "$rc" -ne 0 ] && [ -z "$XX_FAIL_CLASS" ]; then
    method_fail unknown "Removing '$id' failed (code $rc). See the log (latest.log) for details, then retry."
  fi
  return "$rc"
}

# --- apt ------------------------------------------------------------------

_m_pkgs() { # <id>: pkg field or fail
  local p
  p="$(cat_get "$1" pkg)" || return 1
  if [ -z "$p" ]; then
    method_fail unsupported "App '$1' has no 'pkg' field in the catalog. Report this."
    return 1
  fi
  printf '%s\n' "$p"
}

m_apt_install() {
  local pkgs
  pkgs="$(_m_pkgs "$1")" || return 1
  # shellcheck disable=SC2086 # pkg is a space-separated list
  _m_apt_install $pkgs
}

m_apt_check() {
  local pkgs
  pkgs="$(cat_get "$1" pkg)" || return 1
  [ -n "$pkgs" ] || return 1
  # shellcheck disable=SC2086
  _m_all_installed $pkgs
}

m_apt_remove() {
  local pkgs
  pkgs="$(_m_pkgs "$1")" || return 1
  # shellcheck disable=SC2086
  _m_apt_sudo apt-get remove -y $pkgs
}

# --- deb ------------------------------------------------------------------

m_deb_install() {
  local id="$1" dir base old rc=0
  _m_fetch "$id" || return 1
  dir="$(dirname "$_M_FILE")"
  base="$(basename "$_M_FILE")"
  _m_apt_refresh || return 1
  old="$PWD"
  cd "$dir" || { method_fail dependency "Could not open the download folder $dir."; return 1; }
  _m_apt_sudo apt-get install -y "./$base" || rc=$?
  cd "$old" || log_warn "Could not return to $old."
  return "$rc"
}

# Generic deb/appimage/tarball/script check (ruling R2): dpkg-query on pkg, else command -v bin.
_m_check_pkg_or_bin() {
  local id="$1" pkg bin
  pkg="$(cat_get "$id" pkg)" || return 1
  bin="$(cat_get "$id" bin)" || return 1
  if [ -n "$pkg" ]; then
    # shellcheck disable=SC2086
    _m_all_installed $pkg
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
  # shellcheck disable=SC2086
  _m_apt_sudo apt-get remove -y $pkg
}

# --- apt-repo -------------------------------------------------------------

m_apt_repo_install() {
  local id="$1" url fpr src keyfile fprs workdir keyring sources_file content rc=0 pkgs
  url="$(cat_get "$id" key_url)" || return 1
  fpr="$(cat_get "$id" key_fpr)" || return 1
  src="$(cat_get "$id" sources)" || return 1
  pkgs="$(_m_pkgs "$id")" || return 1

  _M_FILE=""
  keyfile="$(dl_fetch "$url" float 3>/dev/null)" || {
    rc=$?
    method_fail "$(dl_class_for_rc "$rc" || echo unknown)" "Could not download the signing key for $(_m_name "$id") (code $rc). Check your internet connection and retry."
    return 1
  }
  fprs="$(gpg --show-keys --with-colons "$keyfile" 2>>"${XX_LOG_FILE:-/dev/null}" | awk -F: '$1 == "fpr" { print toupper($10) }')" || fprs=""
  fpr="$(printf '%s' "$fpr" | tr -d ' ' | tr '[:lower:]' '[:upper:]')"
  if ! printf '%s\n' "$fprs" | grep -qxF -- "$fpr"; then
    method_fail checksum "The signing key for $(_m_name "$id") does not match the fingerprint we expect, so it was not installed. This could mean the vendor changed its key; report it and try again later."
    return 1
  fi

  workdir="$(mktemp -d "$XX_CACHE_DIR/repo.XXXXXX")" || { method_fail dependency "Could not create a temporary folder in $XX_CACHE_DIR. Check free disk space."; return 1; }
  keyring="$workdir/$id.gpg"
  if head -c 64 "$keyfile" | grep -q 'BEGIN PGP'; then
    run_logged gpg --dearmor -o "$keyring" "$keyfile" || rc=$?
  else
    run_logged cp "$keyfile" "$keyring" || rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    rm -rf "$workdir"
    method_fail dependency "Could not prepare the signing key for $(_m_name "$id"). Retry; details are in the log (latest.log)."
    return 1
  fi
  # The catalog may write line breaks as \n; make sure the key is referenced.
  content="${src//\\n/$'\n'}"
  case "$content" in *Signed-By:*) ;; *) content="$content"$'\n'"Signed-By: ${XX_APT_DIR:-/etc/apt}/keyrings/$id.gpg" ;; esac
  sources_file="$workdir/$id.sources"
  printf '%s\n' "$content" > "$sources_file"
  if ! journal_apt_source install "$id" "$sources_file" "$keyring"; then
    rm -rf "$workdir"
    method_fail dependency "Could not add the software source for $(_m_name "$id"). Check sudo works ('sudo -v') and retry."
    return 1
  fi
  rm -rf "$workdir"
  _m_apt_refresh force || return 1
  # shellcheck disable=SC2086
  _m_apt_sudo DEBIAN_FRONTEND=noninteractive apt-get install -y $pkgs
}

m_apt_repo_check() { m_apt_check "$1"; }
m_apt_repo_remove() { m_apt_remove "$1"; }

# --- flatpak --------------------------------------------------------------

m_flatpak_install() {
  local id="$1" pkg
  pkg="$(_m_pkgs "$id")" || return 1
  command -v flatpak >/dev/null 2>&1 || _m_apt_ensure flatpak || return 1
  if ! flatpak remotes --user --columns=name 2>>"${XX_LOG_FILE:-/dev/null}" | grep -qx flathub; then
    run_logged flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo \
      || { method_fail network "Could not add the Flathub app store. Check your internet connection and retry."; return 1; }
  fi
  run_logged flatpak install --user -y --noninteractive flathub "$pkg" \
    || { method_fail dependency "Flatpak could not install $(_m_name "$id"). Check your internet connection and retry; details are in the log (latest.log)."; return 1; }
}

m_flatpak_check() {
  local pkg
  pkg="$(cat_get "$1" pkg)" || return 1
  [ -n "$pkg" ] || return 1
  run_logged flatpak info --user "$pkg"
}

m_flatpak_remove() {
  local pkg
  pkg="$(_m_pkgs "$1")" || return 1
  run_logged flatpak uninstall --user -y --noninteractive "$pkg" \
    || { method_fail dependency "Flatpak could not remove $(_m_name "$1"). Retry, or run 'flatpak uninstall --user $pkg'."; return 1; }
}

# --- appimage -------------------------------------------------------------

_m_appimage_paths() { # <id>: sets _M_APPIMAGE and _M_DESKTOP
  local name
  name="$(_m_name "$1")" || return 1
  name="${name// /}"
  _M_APPIMAGE="$HOME/Applications/$name.AppImage"
  _M_DESKTOP="$HOME/.local/share/applications/$1.desktop"
}

m_appimage_install() {
  local id="$1" name desc
  _m_fetch "$id" || return 1
  _m_apt_ensure libfuse2t64 || return 1
  _m_appimage_paths "$id" || return 1
  name="$(_m_name "$id")" || return 1
  desc="$(cat_get "$id" desc)" || return 1
  if ! { mkdir -p "$HOME/Applications" "$HOME/.local/share/applications" \
      && cp -f "$_M_FILE" "$_M_APPIMAGE" \
      && chmod +x "$_M_APPIMAGE"; }; then
    method_fail disk_full "Could not save $name into $HOME/Applications. Check free disk space and retry."
    return 1
  fi
  printf '[Desktop Entry]\nType=Application\nName=%s\nComment=%s\nExec=%s\nTerminal=false\nCategories=HamRadio;Network;\n' \
    "$name" "$desc" "$_M_APPIMAGE" > "$_M_DESKTOP" \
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
}

# --- tarball --------------------------------------------------------------

_m_tarball_paths() { # <id>: sets _M_TDIR and _M_TLINK (link empty when no bin)
  local ver bin
  ver="$(cat_get "$1" ver)" || return 1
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
    method_fail unknown "Could not unpack $(_m_name "$id") into $_M_TDIR. Check free disk space and retry."
    return 1
  fi
  [ -n "$bin" ] || return 0
  target="$(_m_find_bin "$_M_TDIR" "$bin")" \
    || { method_fail dependency "Unpacked $(_m_name "$id") but could not find the program '$bin' inside it. Report this."; return 1; }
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
  local id="$1" pkg ver
  pkg="$(_m_pkgs "$id")" || return 1
  ver="$(cat_get "$id" ver)" || return 1
  command -v pipx >/dev/null 2>&1 || _m_apt_ensure pipx || return 1
  run_logged pipx install "$pkg==$ver" \
    || { method_fail dependency "pipx could not install $(_m_name "$id"). Check your internet connection and retry; details are in the log (latest.log)."; return 1; }
}

m_pipx_check() {
  local pkg ver list
  pkg="$(cat_get "$1" pkg)" || return 1
  ver="$(cat_get "$1" ver)" || return 1
  command -v pipx >/dev/null 2>&1 || return 1
  list="$(pipx list --short 2>>"${XX_LOG_FILE:-/dev/null}")" || return 1
  printf '%s\n' "$list" | grep -qixF -- "$pkg $ver"
}

m_pipx_remove() {
  local pkg
  pkg="$(_m_pkgs "$1")" || return 1
  run_logged pipx uninstall "$pkg" \
    || { method_fail dependency "pipx could not remove $(_m_name "$1"). Retry, or run 'pipx uninstall $pkg'."; return 1; }
}

# --- source ---------------------------------------------------------------

# _m_source_paths <id>: sets _M_SDIRNAME, _M_STARGET, _M_SDO, _M_SUNDO.
_m_source_paths() {
  local ver opt tgt
  ver="$(cat_get "$1" ver)" || return 1
  opt="$(_m_opt_dir)"
  tgt="${XX_STOW_TARGET:-/usr/local}"
  _M_SDIRNAME="$1-$ver"
  _M_STARGET="$opt/$_M_SDIRNAME"
  printf -v _M_SDO 'sudo stow -d %q -t %q %q' "$opt" "$tgt" "$_M_SDIRNAME"
  printf -v _M_SUNDO 'sudo stow -D -d %q -t %q %q && sudo rm -rf %q' "$opt" "$tgt" "$_M_SDIRNAME" "$_M_STARGET"
}

m_source_install() {
  local id="$1" build deps tmp src stage prefix rc=0
  build="$(cat_get "$id" build)" || return 1
  deps="$(cat_get "$id" build_deps)" || return 1
  _m_source_paths "$id" || return 1
  prefix="$_M_STARGET"
  _m_fetch "$id" || return 1
  if [ -n "$deps" ]; then
    # shellcheck disable=SC2086
    _m_apt_ensure $deps || return 1
  fi
  if ! { mkdir -p "$XX_CACHE_DIR" && tmp="$(mktemp -d "$XX_CACHE_DIR/build.XXXXXX")"; }; then
    method_fail disk_full "Could not create a build folder in $XX_CACHE_DIR. Check free disk space and retry."
    return 1
  fi
  src="$tmp/src"
  stage="$tmp/stage"
  mkdir -p "$stage"
  if ! _m_extract "$_M_FILE" "$src"; then
    rm -rf "$tmp"
    method_fail build "Could not unpack the source code for $(_m_name "$id"). The download may be damaged; delete ~/.cache/$XX_NAME/downloads and retry."
    return 1
  fi
  log_info "Building $id in $src (PREFIX=$prefix)"
  ( cd "$src" && run_logged env PREFIX="$prefix" DESTDIR="$stage" bash -c "$build" ) || rc=$?
  if [ "$rc" -ne 0 ]; then
    rm -rf "$tmp"
    method_fail build "Building $(_m_name "$id") from source failed (code $rc). The build log is in latest.log; fix the cause or skip this app and report it."
    return 1
  fi
  if [ ! -d "$stage$prefix" ]; then
    rm -rf "$tmp"
    method_fail build "The build of $(_m_name "$id") finished but installed nothing under \$DESTDIR\$PREFIX. This is a catalog bug; report it."
    return 1
  fi
  if ! _m_source_deploy "$stage$prefix"; then
    rm -rf "$tmp"
    method_fail build "Could not install $(_m_name "$id") into $_M_STARGET. Check free disk space and that sudo works ('sudo -v'), then retry."
    return 1
  fi
  rm -rf "$tmp"
}

# _m_source_deploy <staged-tree>: copy to the opt dir and stow it (journaled).
_m_source_deploy() {
  local staged="$1" opt
  opt="$(_m_opt_dir)"
  if [ -d "$_M_STARGET" ]; then
    run_logged sudo stow -D -d "$opt" -t "${XX_STOW_TARGET:-/usr/local}" "$_M_SDIRNAME" || return 1
    run_logged sudo rm -rf "$_M_STARGET" || return 1
  fi
  run_logged sudo mkdir -p "$opt" || return 1
  run_logged sudo cp -a "$staged" "$_M_STARGET" || return 1
  if _journal_has install cmd "$_M_SDO" "$_M_SUNDO"; then
    run_logged bash -c "$_M_SDO"   # already journaled: relink the fresh files
  else
    journal_cmd install "$_M_SDO" "$_M_SUNDO"
  fi
}

m_source_check() {
  _m_source_paths "$1" || return 1
  [ -d "$_M_STARGET" ]
}

m_source_remove() {
  local line
  _m_source_paths "$1" || return 1
  if [ -d "$_M_STARGET" ]; then
    run_logged bash -c "$_M_SUNDO" \
      || { method_fail unknown "Could not remove $_M_STARGET. Run 'stow -D' and delete it by hand: $_M_SUNDO"; return 1; }
  fi
  line="$(journal_list install | awk -F'\t' -v d="$_M_SDO" -v u="$_M_SUNDO" '$3 == "cmd" && $4 == d && $5 == u { print; exit }')" || line=""
  [ -z "$line" ] || _journal_remove_line "$line"
}

# --- script ---------------------------------------------------------------

m_script_install() {
  local id="$1"
  _m_fetch "$id" || return 1
  run_logged bash "$_M_FILE" \
    || { method_fail dependency "The setup script for $(_m_name "$id") failed. Details are in the log (latest.log); retry, or skip this app."; return 1; }
}

m_script_check() { _m_check_pkg_or_bin "$1"; }

m_script_remove() {
  method_fail unsupported "$(_m_name "$1") was set up by a script, so it cannot be removed automatically. Follow the app's own uninstall steps."
}

# --- manual ---------------------------------------------------------------

m_manual_install() {
  local id="$1" hint name ans dest
  hint="$(cat_get "$id" hint)" || return 1
  name="$(_m_name "$id")" || return 1
  ui_note "$name: $hint"
  ans="$(ui_input "Full path to the file you downloaded (leave empty to skip $name)")" || ans=""
  if [ -z "$ans" ]; then
    method_fail user_skipped "Skipped $name: no file was given. Run the installer again when you have downloaded it."
    return 1
  fi
  ans="${ans/#\~/$HOME}"
  if [ ! -f "$ans" ]; then
    method_fail user_skipped "Skipped $name: '$ans' is not a file. Check the path and run the installer again."
    return 1
  fi
  dest="$XX_CACHE_DIR/downloads"
  if ! { mkdir -p "$dest" && cp -f "$ans" "$dest/"; }; then
    method_fail disk_full "Could not copy $ans into $dest. Check free disk space and retry."
    return 1
  fi
}

m_manual_check() {
  local bin
  bin="$(cat_get "$1" bin)" || return 1
  [ -n "$bin" ] && command -v "$bin" >/dev/null 2>&1
}

m_manual_remove() { return 0; }

# --- bookmark -------------------------------------------------------------

_m_bm_file() { printf '%s/%s/bookmarks.html\n' "${XDG_DATA_HOME:-$HOME/.local/share}" "$XX_NAME"; }

_m_html_escape() {
  local s="$1"
  s="${s//&/&amp;}"; s="${s//</&lt;}"; s="${s//>/&gt;}"; s="${s//\"/&quot;}"
  printf '%s\n' "$s"
}

m_bookmark_install() {
  local id="$1" f url name tmp note
  f="$(_m_bm_file)"
  url="$(_m_html_escape "$(cat_get "$id" url)")" || return 1
  name="$(_m_html_escape "$(_m_name "$id")")" || return 1
  mkdir -p "$(dirname "$f")" || { method_fail disk_full "Could not create $(dirname "$f"). Check free disk space and retry."; return 1; }
  if [ ! -f "$f" ]; then
    printf '%s\n' '<!DOCTYPE NETSCAPE-Bookmark-file-1>' \
      '<META HTTP-EQUIV="Content-Type" CONTENT="text/html; charset=UTF-8">' \
      '<TITLE>Bookmarks</TITLE>' '<H1>Bookmarks</H1>' '<DL><p>' '</DL><p>' > "$f" \
      || { method_fail disk_full "Could not write $f. Check free disk space and retry."; return 1; }
  fi
  if ! grep -qF "HREF=\"$url\"" "$f"; then
    tmp="$f.tmp.$$"
    if ! { XX_BM_LINE="    <DT><A HREF=\"$url\">$name</A>" awk '
        /^<\/DL><p>$/ && !done { print ENVIRON["XX_BM_LINE"]; done = 1 } { print }' "$f" > "$tmp" \
        && mv -f "$tmp" "$f"; }; then
      rm -f "$tmp"
      method_fail disk_full "Could not update $f. Check free disk space and retry."
      return 1
    fi
  fi
  note="$XX_STATE_DIR/bookmarks-note"
  if [ ! -f "$note" ]; then
    ui_note "Bookmarks saved to $f. In Firefox, import them once: Bookmarks > Manage Bookmarks > Import and Backup > Import Bookmarks from HTML."
    : > "$note" || log_warn "Could not write $note; the import note may show again."
  fi
}

m_bookmark_check() {
  local url
  url="$(_m_html_escape "$(cat_get "$1" url)")" || return 1
  [ -f "$(_m_bm_file)" ] && grep -qF "HREF=\"$url\"" "$(_m_bm_file)"
}

m_bookmark_remove() {
  local f url tmp
  f="$(_m_bm_file)"
  [ -f "$f" ] || return 0
  url="$(_m_html_escape "$(cat_get "$1" url)")" || return 1
  tmp="$f.tmp.$$"
  if ! { XX_BM_URL="HREF=\"$url\"" awk 'index($0, ENVIRON["XX_BM_URL"]) == 0' "$f" > "$tmp" \
      && mv -f "$tmp" "$f"; }; then
    rm -f "$tmp"
    method_fail unknown "Could not update $f. Remove the bookmark by hand."
    return 1
  fi
}

# --- config ---------------------------------------------------------------

m_config_install() { return 0; }
m_config_check() { return 0; }
m_config_remove() { return 0; }
