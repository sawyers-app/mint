#!/usr/bin/env bash
# Fetch AmRRON's current AmCON level for the Conky panel. Run every 15 minutes by the
# amrron-amcon.timer systemd --user unit (installed only while the Conky rows file
# has an "amcon" row). Writes one line, e.g. "AmCON-3", to <state dir>/amcon; the
# status script only reads that file, so the panel itself never touches the network.
# Source: the same page AmRRON's own Conky panel reads (AmRRON-Setup-Script.sh v1.12,
# conky_install: https://amrron.com/amcon-level-text/, first "AmCON-[1-5]").
# On any failure the last good value is kept (the panel shows its age) and the exit
# status is non-zero, so `systemctl --user status amrron-amcon` shows why.
# Test override: XX_STATE_DIR.
set -Eeuo pipefail

url="https://amrron.com/amcon-level-text/"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ -z "${XX_STATE_DIR:-}" ]; then
  name=""
  # lib/brand.sh is the one place the name lives; read it as text.
  if [ -f "$here/../../lib/brand.sh" ]; then
    while IFS= read -r line; do
      case "$line" in 'export XX_NAME="'*'"') name="${line#export XX_NAME=\"}"; name="${name%\"}" ;; esac
    done < "$here/../../lib/brand.sh"
  fi
  XX_STATE_DIR="${XDG_STATE_HOME:-$HOME/.local/state}/${name:-amrron}"
fi

if ! page="$(curl -fsSL --proto '=https' --tlsv1.2 --max-time 30 "$url" 2>&1)"; then
  printf 'Could not reach %s (%s). The panel keeps the last level it had; this runs again in 15 minutes. Check your internet connection.\n' \
    "$url" "${page##*curl: }" >&2
  exit 1
fi
if ! [[ "$page" =~ AmCON-[1-5] ]]; then
  printf 'The page %s did not contain an AmCON level (AmCON-1 to AmCON-5); AmRRON may have changed it. The panel keeps the last level it had. Report this if it lasts.\n' "$url" >&2
  exit 1
fi
level="${BASH_REMATCH[0]}"
mkdir -p "$XX_STATE_DIR"
tmp="$(mktemp "$XX_STATE_DIR/amcon.XXXXXX")"
trap 'rm -f "$tmp"' EXIT
printf '%s\n' "$level" > "$tmp"
chmod 644 "$tmp"
mv -f "$tmp" "$XX_STATE_DIR/amcon"
trap - EXIT
