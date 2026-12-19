#!/usr/bin/env bash
# Smoke install: really installs the given catalog apps (real sudo, real network,
# real tools: no stubs). Meant to run inside the test container as user "tester":
#   tests/run.sh smoke <id>...
# Exits with run_install's code (0 = every app installed, 3 = a failure).
set -Eeuo pipefail

# Smoke installs change the system for real: only ever run them inside the test container.
if [ ! -f /.dockerenv ] && [ -z "${XX_IN_CONTAINER:-}" ]; then
  echo "smoke.sh really installs software and must run inside the test container: use tests/run.sh smoke <id>..." >&2
  exit 2
fi

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export XX_REPO_DIR="$root"

if [ $# -eq 0 ]; then
  echo "usage: smoke.sh <app id>..." >&2
  exit 2
fi

# Same order as bin/dispatch.
for lib in brand core ui state journal download catalog methods preflight runner identity menu keys template; do
  # shellcheck source=/dev/null
  source "$root/lib/$lib.sh"
done

# Start from what a stock Linux Mint has: take away the test-only tools (jq, git, ...).
bash "$root/tests/integration/mint-baseline.sh"

# The test image is a minimal Mint without a desktop. Some .deb post-install scripts
# (xdg-desktop-menu) need the menu folders a real Mint desktop always has.
sudo mkdir -p /etc/xdg/menus/applications-merged /usr/share/desktop-directories

xx_paths_init
log_init
cat_load "$root/apps.sh"

# Flatpak talks to the system message bus, which a container does not run. Start one
# (a real Mint desktop always has it) when a requested app comes from Flathub.
for id in "$@"; do
  if [ "$(cat_get "$id" method)" = flatpak ]; then
    sudo apt-get update -qq >/dev/null
    sudo apt-get install -y -qq dbus >/dev/null
    sudo mkdir -p /run/dbus
    sudo dbus-daemon --system --fork
    break
  fi
done

rc=0
run_install "$@" || rc=$?

if [ "$rc" -ne 0 ]; then
  echo "---- last 60 lines of the log ($XX_LOG_FILE) ----"
  tail -n 60 "$XX_LOG_FILE"
fi
exit "$rc"
