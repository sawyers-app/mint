# shellcheck shell=bash
# Verified, cached downloads. Sourced, never executed. Needs lib/core.sh.
#
#   dl_fetch <url> <sha256|float> [name]   prints the cached file path
#     rc 0 ok | 10 network | 11 HTTP error or HTML page | 12 checksum mismatch | 13 disk full
#     other nonzero: bad arguments or local file trouble
#   dl_class_for_rc <rc>                   maps 10/11/12 to a failure class
#
# `float`: no pinned hash, for the SDR++ nightly (rebuilt daily) and for small files that
# something else vouches for (apt signing keys, checked against their pinned fingerprint;
# see the trust model in CONTRIBUTING.md). The computed hash goes to <name>.sha256 beside
# the file and, when fd 3 is open, onto fd 3.

# Echo the sha256 of a file.
_dl_sha256() {
  local out
  out="$(sha256sum "$1")" || return 1
  printf '%s\n' "${out%% *}"
}

# dl_sha256 <file>: public form of the above (used by the maintainer tools).
dl_sha256() { _dl_sha256 "$@"; }

# True when the file starts (after whitespace) with an HTML document marker.
_dl_looks_like_html() {
  local top
  top="$(head -c 512 "$1" | tr -d ' \t\r\n\0' | tr '[:upper:]' '[:lower:]')" || return 1
  case "$top" in
    '<!doctypehtml'*|'<html'*) return 0 ;;
    *) return 1 ;;
  esac
}

# Emit a float hash on fd 3 when it is open. A closed or broken fd 3 is fine.
_dl_emit_float() { { printf '%s\n' "$1" >&3; } 2>/dev/null || return 0; }

# _dl_curl <part> <url>: the download itself; curl's messages go to the log.
_dl_curl() {
  curl --proto =https --proto-redir =https --fail --location --retry 3 --retry-delay 2 --connect-timeout 15 \
    --speed-limit 1024 --speed-time 60 \
    --silent --show-error -o "$1" "$2" 2>>"${XX_LOG_FILE:-/dev/null}"
}

# _dl_progress_state <part>: ui_progress state: how much has arrived (the total size is
# not known: curl runs silent).
_dl_progress_state() {
  local n=""
  [ ! -f "$1" ] || n="$(wc -c < "$1")" || n=""
  n="${n//[[:space:]]/}"
  if [ -z "$n" ]; then printf '\tconnecting\n'; return 0; fi
  awk -v n="$n" 'BEGIN { if (n < 1024) s = sprintf("%d B", n); else if (n < 1048576) s = sprintf("%.0f kB", n / 1024); else if (n < 1073741824) s = sprintf("%.1f MB", n / 1048576); else s = sprintf("%.2f GB", n / 1073741824); printf "\t%s so far\n", s }'
}

dl_fetch() {
  local url="${1:-}" want="${2:-}" name="${3:-}"
  local dir file part side rc=0 got recorded
  if [ -z "$url" ] || [ -z "$want" ]; then
    log_error "Internal error: dl_fetch needs a URL and a checksum (or 'float')."
    return 2
  fi
  if [ -z "$name" ]; then
    name="${url%%\?*}"
    name="${name##*/}"
  fi
  case "$url" in
    https://*) ;;
    *)
      log_error "Refusing to download $url: only https:// links are allowed. Use an https link."
      return 2 ;;
  esac
  case "$name" in
    ''|.|..|*/*)
      log_error "Cannot pick a file name for $url. Pass a plain file name without '/'."
      return 2 ;;
  esac
  want="$(printf '%s' "$want" | tr '[:upper:]' '[:lower:]')"

  dir="$XX_CACHE_DIR/downloads"
  mkdir -p "$dir" || { log_error "Could not create the download folder $dir. Check free disk space and permissions."; return 3; }
  file="$dir/$name"
  part="$file.part"
  side="$file.sha256"

  # Reuse a cached copy only if it still matches what we trust.
  if [ -f "$file" ]; then
    got="$(_dl_sha256 "$file")" || got=""
    if [ "$want" = float ]; then
      recorded=""
      [ -f "$side" ] && recorded="$(head -n 1 "$side")"
      if [ -n "$got" ] && [ "$got" = "$recorded" ]; then
        log_info "Using cached $name (recorded checksum still matches)."
        _dl_emit_float "$got"
        printf '%s\n' "$file"
        return 0
      fi
    elif [ -n "$got" ] && [ "$got" = "$want" ]; then
      log_info "Using cached $name (checksum matches)."
      printf '%s\n' "$file"
      return 0
    fi
    log_info "Cached $name does not match; downloading it again."
    rm -f "$file" "$side"
  fi

  rm -f "$part"
  log_info "Downloading $url"
  # With lib/ui.sh loaded: a live line (size so far) outside an install job, which shows
  # its own; this function reports a failure itself (--quiet).
  if declare -F ui_progress >/dev/null; then
    ui_progress --quiet --grace 0 "Downloading $name" _dl_progress_state "$part" _dl_curl "$part" "$url" || rc=$?
  else
    _dl_curl "$part" "$url" || rc=$?
  fi
  # Ctrl+C: stopped, not failed; nothing to explain (as when curl ran in the foreground).
  [ "$rc" -ne 130 ] || { rm -f "$part"; return 130; }
  if [ "$rc" -ne 0 ]; then
    rm -f "$part"
    case "$rc" in
      6|7|18|28|35|52|56)
        log_error "Could not download $name because of a network problem (curl code $rc). Check your internet connection and run the installer again."
        return 10 ;;
      23)
        log_error "Could not save $name to disk (curl code 23). The disk may be full; free some space and run the installer again."
        return 13 ;;
      22)
        log_error "The server refused or could not find $name (an HTTP error). Try again later; if it keeps failing the link may have moved."
        return 11 ;;
      *)
        log_error "The download of $name failed (curl exit code $rc). Try again later; if it keeps failing, report this code."
        return 11 ;;
    esac
  fi

  case "$name" in
    *.html|*.htm|*.json|*.txt) ;;
    *)
      if _dl_looks_like_html "$part"; then
        rm -f "$part"
        log_error "The server sent a web page instead of $name (a login, error, or moved-link page). Try again later or download it manually."
        return 11
      fi ;;
  esac

  got="$(_dl_sha256 "$part")" || { rm -f "$part"; log_error "Could not compute the checksum of $name."; return 3; }
  if [ "$want" != float ] && [ "$got" != "$want" ]; then
    rm -f "$part"
    log_error "The checksum of $name did not match (expected $want, got $got). The file was deleted; it may be corrupted or tampered with. Run the installer again, and report this if it repeats."
    return 12
  fi

  mv -f "$part" "$file" || { rm -f "$part"; log_error "Could not save $name into $dir."; return 3; }
  if [ "$want" = float ]; then
    if ! printf '%s\n' "$got" > "$side"; then
      rm -f "$file" "$side"
      log_error "Could not record the checksum for $name."
      return 3
    fi
    _dl_emit_float "$got"
  fi
  printf '%s\n' "$file"
}

dl_class_for_rc() {
  case "${1:-}" in
    10) printf 'network\n' ;;
    11) printf 'download\n' ;;
    12) printf 'checksum\n' ;;
    13) printf 'disk_full\n' ;;
    *) return 1 ;;
  esac
}
