#!/usr/bin/env bash
# Smoke install: really installs the given catalog apps (real sudo, real network,
# real tools: no stubs). Meant to run inside the test container as user "tester":
#   tests/run.sh smoke <id>...
# Exits with run_install's code (0 = every app installed, 3 = a failure).
set -Eeuo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
export XX_REPO_DIR="$root"

if [ $# -eq 0 ]; then
  echo "usage: smoke.sh <app id>..." >&2
  exit 2
fi

# Same order as bin/dispatch.
for lib in brand core ui state journal download catalog methods preflight runner identity; do
  # shellcheck source=/dev/null
  source "$root/lib/$lib.sh"
done

xx_paths_init
log_init
cat_load "$root/apps.sh"

rc=0
run_install "$@" || rc=$?

if [ "$rc" -ne 0 ]; then
  echo "---- last 60 lines of the log ($XX_LOG_FILE) ----"
  tail -n 60 "$XX_LOG_FILE"
fi
exit "$rc"
