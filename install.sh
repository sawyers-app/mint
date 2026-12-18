#!/usr/bin/env bash
# One-line bootstrap for the AmRRON station installer (Linux Mint 22, amd64).
#
#   bash <(curl -fsSL https://raw.githubusercontent.com/OWNER/REPO/main/install.sh)
#
# It downloads the installer with git into ~/.local/share/amrron/src, puts one
# command, "amrron", in ~/.local/bin, and starts "amrron setup". Running it again
# updates an existing copy instead. Anything after the command is passed on to
# "amrron setup" (for example: --easy).
#
# Everything lives inside main(), called on the very last line, so a download that
# was cut off part-way can never run half a script.
#
# License: GPL-3.0.
set -Eeuo pipefail
# git must never stop to ask for a username or password (a wrong address would
# otherwise hang the install at a hidden prompt).
export GIT_TERMINAL_PROMPT=0

# MAINTAINER: set this to the real project address before the first release.
# Until then the script refuses to run unless XX_REPO_URL is set in the environment.
_INSTALL_PLACEHOLDER_URL="https://github.com/OWNER/REPO.git"

# Must match lib/brand.sh (a test checks that the two stay the same).
XX_NAME="amrron"
XX_PREFIX="amrron"

_install_say()  { printf '%s\n' "$*"; }
_install_warn() { printf 'Warning: %s\n' "$*" >&2; }
_install_die()  { printf 'Error: %s\n' "$*" >&2; exit 1; }

# _install_os_ok: the same rule as os_is_supported in lib/core.sh, copied here
# because the library is not downloaded yet. A test keeps the two in step.
_install_os_ok() {
  local f="${XX_OS_RELEASE:-/etc/os-release}" c
  [ -r "$f" ] || return 1
  c="$(sed -n 's/^VERSION_CODENAME=//p' "$f" | head -n 1 | tr -d '"')"
  case "$c" in
    wilma|xia|zara|zena) return 0 ;;
    noble) [ "${XX_ALLOW_UBUNTU:-}" = "1" ] ;;
    *) return 1 ;;
  esac
}

# _install_arch_ok: the same rule as arch_is_amd64 in lib/core.sh (test keeps them in step).
_install_arch_ok() {
  case "$(uname -m)" in
    x86_64|amd64) return 0 ;;
    *) return 1 ;;
  esac
}

# _install_ensure_git: install git with apt only when it is missing.
_install_ensure_git() {
  command -v git >/dev/null 2>&1 && return 0
  _install_say "Installing git (the tool that downloads and updates the installer). Your password may be asked for."
  if sudo apt-get install -y git; then return 0; fi
  _install_say "Refreshing the software list and trying again…"
  sudo apt-get update && sudo apt-get install -y git && return 0
  _install_die "Could not install git. Check your internet connection, then run: sudo apt-get install git — and start this installer again."
}

# _install_url: the project address, checked. Prints it.
_install_url() {
  local url="${XX_REPO_URL:-$_INSTALL_PLACEHOLDER_URL}"
  if [ "$url" = "$_INSTALL_PLACEHOLDER_URL" ]; then
    _install_die "This copy of install.sh does not know the project's address yet (XX_REPO_URL is still the placeholder). Get install.sh from the official project page, or set XX_REPO_URL=https://… and run it again."
  fi
  case "$url" in
    https://*) ;;
    file://*)
      [ "${XX_INSTALL_ALLOW_FILE:-}" = 1 ] \
        || _install_die "Only https:// project addresses are allowed (got: $url). Use the https:// address from the project page." ;;
    *) _install_die "Only https:// project addresses are allowed (got: $url). Use the https:// address from the project page." ;;
  esac
  printf '%s\n' "$url"
}

# _install_git <dir> <args…>: git limited to https (file too, for tests only).
_install_git() {
  local dir="$1"
  shift
  local -a allow=(-c protocol.allow=never -c protocol.https.allow=always)
  [ "${XX_INSTALL_ALLOW_FILE:-}" != 1 ] || allow+=(-c protocol.file.allow=always)
  if [ -n "$dir" ]; then
    git -C "$dir" "${allow[@]}" "$@"
  else
    git "${allow[@]}" "$@"
  fi
}

# _install_fetch <url> <dest>: clone, or update an existing clean checkout.
_install_fetch() {
  local url="$1" dest="$2" dirty have
  if [ -d "$dest/.git" ]; then
    _install_say "Updating the installer in $dest…"
    have="$(_install_git "$dest" remote get-url origin)" \
      || _install_die "$dest looks like a half-finished download. Move the folder away and run this again."
    if [ "$have" != "$url" ]; then
      _install_die "$dest was downloaded from $have, not from $url. To switch, move the folder away and run this again."
    fi
    dirty="$(_install_git "$dest" status --porcelain --untracked-files=no)" \
      || _install_die "Could not read $dest (it may be a half-finished download). Move the folder away and run this again."
    if [ -n "$dirty" ]; then
      _install_die "There are changes in $dest that you made yourself, and updating could overwrite them. Save or undo them (see: git -C $dest status), or move the folder away and run this again."
    fi
    _install_git "$dest" fetch --quiet --tags --prune --prune-tags origin \
      || _install_die "Could not download the update. Check your internet connection and try again."
    return 0
  fi
  if [ -e "$dest" ] && [ -n "$(ls -A "$dest")" ]; then
    _install_die "$dest already exists but is not an installer download. Move it somewhere else (or delete it), then run this again."
  fi
  _install_say "Downloading the installer into $dest…"
  mkdir -p "$(dirname "$dest")"
  _install_git "" clone --quiet "$url" "$dest" \
    || _install_die "Could not download the installer from $url. Check your internet connection and try again."
}

# _install_checkout <dest>: the newest vX.Y.Z release; main (with a warning) if none.
_install_checkout() {
  local dest="$1" tag
  tag="$(_install_git "$dest" tag -l | awk '/^v[0-9]+\.[0-9]+\.[0-9]+$/' | sort -V | tail -n 1)" \
    || _install_die "Could not list the released versions in $dest. Run 'git -C $dest tag' to see why."
  if [ -n "$tag" ]; then
    _install_git "$dest" checkout --quiet --detach "refs/tags/$tag" \
      || _install_die "Could not switch to version $tag. Run 'git -C $dest status' to see why."
    _install_say "Using version $tag."
    return 0
  fi
  _install_warn "No released version exists yet, so the newest development code (main) is used. It may have rough edges."
  _install_git "$dest" checkout --quiet --detach origin/main \
    || _install_die "Could not switch to main. Run 'git -C $dest status' to see why."
}

# _install_launcher <dest>: ~/.local/bin/amrron → <dest>/bin/dispatch.
_install_launcher() {
  local dest="$1" bin="$HOME/.local/bin" link
  link="$bin/$XX_PREFIX"
  mkdir -p "$bin"
  if [ -e "$link" ] && [ ! -L "$link" ]; then
    _install_die "There is already a program at $link that is not ours. Rename or remove it, then run this again."
  fi
  ln -sfn "$dest/bin/dispatch" "$link"
}

# _install_path: make sure ~/.local/bin is on PATH now and in future terminals.
_install_path() {
  local bin="$HOME/.local/bin" rc="$HOME/.bashrc" marker="# added by the $XX_NAME installer"
  case ":$PATH:" in
    *":$bin:"*) return 0 ;;
  esac
  export PATH="$bin:$PATH"
  if [ -f "$rc" ] && grep -qF "$marker" "$rc"; then return 0; fi
  # shellcheck disable=SC2016  # $HOME/$PATH must be expanded later, by .bashrc
  printf '\nexport PATH="$HOME/.local/bin:$PATH"  %s\n' "$marker" >> "$rc" \
    || _install_die "Could not add ~/.local/bin to your PATH in $rc. Check that the file is writable."
  _install_say "Added ~/.local/bin to your PATH (in ~/.bashrc), so '$XX_PREFIX' works in new terminals."
}

main() {
  local arg force=0 url dest
  for arg in "$@"; do [ "$arg" != --force ] || force=1; done

  if [ "$(id -u)" = 0 ]; then
    _install_die "Don't run this as root or with sudo. Run it as your normal user; it asks for your password only when it needs it."
  fi
  if ! _install_arch_ok; then
    _install_die "This installer only works on 64-bit Intel/AMD computers (amd64); this one is $(uname -m). ARM machines such as the Raspberry Pi are not supported yet."
  fi
  if ! _install_os_ok; then
    if [ "$force" = 1 ]; then
      _install_warn "This computer is not running Linux Mint 22. Continuing because you used --force; things may not work."
    else
      _install_die "This installer is made for Linux Mint 22 (64-bit). This computer is running something else. To try anyway at your own risk, add --force at the end of the command."
    fi
  fi

  url="$(_install_url)" || exit 1
  _install_ensure_git
  dest="${XDG_DATA_HOME:-$HOME/.local/share}/$XX_NAME/src"
  _install_fetch "$url" "$dest"
  _install_checkout "$dest"
  _install_launcher "$dest"
  _install_path

  _install_say "Starting: $XX_PREFIX setup $*"
  # Run from a pipe (curl … | bash), stdin is the script itself: give the menus the keyboard.
  if [ ! -t 0 ] && { : < /dev/tty; } 2>/dev/null; then
    exec "$HOME/.local/bin/$XX_PREFIX" setup "$@" < /dev/tty
  fi
  exec "$HOME/.local/bin/$XX_PREFIX" setup "$@"
}

main "$@"
