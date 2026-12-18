# shellcheck shell=bash
# Shared helpers for the maintainer tools (dev/bump, dev/new-app, dev/check-links,
# dev/gen-readme-easy). Sourced, never run. Loads the same catalog and download
# libraries the installer uses, so a tool sees exactly what the installer sees.
#
# Rules every tool follows: https only, downloaded files are only hashed (never
# run, never unpacked), and the GitHub token is never printed.

DEV_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
for _dev_lib in brand core download catalog; do
  # shellcheck source=/dev/null
  source "$DEV_ROOT/lib/$_dev_lib.sh"
done
unset _dev_lib

DEV_CATALOG="${XX_CATALOG:-$DEV_ROOT/apps.sh}"
export DEV_CATALOG
DEV_GITHUB_API="${XX_GITHUB_API:-https://api.github.com}"

# A throw-away download cache: tools never touch the user's real ~/.cache.
XX_CACHE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/amrron-dev.XXXXXX")"
export XX_CACHE_DIR
_dev_cleanup() { rm -rf "$XX_CACHE_DIR"; }
trap _dev_cleanup EXIT

dev_die() { printf 'Error: %s\n' "$*" >&2; exit 1; }

# dev_http_get <url>: print the page. The GitHub token (when set) goes to the
# GitHub API host only, through curl's config on stdin so it never shows in
# `ps` or in any message.
dev_http_get() {
  local url="$1"
  local -a args=(--proto '=https' --proto-redir '=https' --fail --location --silent --show-error
                 --connect-timeout 15 --max-time 60 -H 'Accept: application/vnd.github+json')
  if [ -n "${GITHUB_TOKEN:-}" ] && [[ "$url" == "$DEV_GITHUB_API"/* ]]; then
    if ! [[ "$GITHUB_TOKEN" =~ ^[A-Za-z0-9_.-]+$ ]]; then
      printf 'Error: GITHUB_TOKEN has characters a token never has; check how it was set (the value is not shown).\n' >&2
      return 2
    fi
    printf 'header = "Authorization: Bearer %s"\n' "$GITHUB_TOKEN" | curl "${args[@]}" -K - "$url"
  else
    curl "${args[@]}" "$url"
  fi
}

# dev_sha_of_url <url>: download it (hashing only), print its SHA-256, delete it.
# Returns dl_fetch's code: 10 network, 11 HTTP/HTML, 12, 13 disk full.
dev_sha_of_url() {
  local url="$1" name file rc=0
  name="${url%%\?*}"; name="${name##*/}"
  [ -n "$name" ] || name="download.bin"
  file="$(dl_fetch "$url" float "$name" 3>/dev/null)" || rc=$?
  [ "$rc" -eq 0 ] || return "$rc"
  _dl_sha256 "$file" || rc=$?
  rm -f "$file" "$file.sha256"
  return "$rc"
}

# dev_url_ok <url>: the address answers (HEAD, then a 1-byte GET for servers
# that refuse HEAD). Plain https only.
dev_url_ok() {
  local url="$1"
  local -a args=(--proto '=https' --proto-redir '=https' --fail --location --silent
                 --connect-timeout 15 --max-time 60 -o /dev/null)
  case "$url" in https://*) ;; *) return 2 ;; esac
  curl "${args[@]}" --head "$url" 2>/dev/null && return 0
  curl "${args[@]}" -r 0-0 "$url" 2>/dev/null
}
