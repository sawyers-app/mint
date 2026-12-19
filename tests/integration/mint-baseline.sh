#!/usr/bin/env bash
# Make the test container match a stock Linux Mint 22 Cinnamon install before a REAL
# install (smoke.sh, easy.bats): remove the tools the test image carries only for the
# unit tests and lint, none of which a stock Mint ships. Without this, an install could
# lean on them and pass here but fail on a real laptop (it happened with stow).
#   tests/integration/mint-baseline.sh          remove them (needs sudo; container only)
#   tests/integration/mint-baseline.sh --list   print the list
# Checked against the Mint 22.3 Cinnamon ISO's casper/filesystem.manifest: none of these
# is in it. jq and git: the unit tests run the real programs. shellcheck: lint.
# parallel: bats --jobs. stow: no longer pre-installed, listed so it can never creep back.
set -Eeuo pipefail

NOT_ON_MINT=(stow jq git shellcheck parallel)

if [ "${1:-}" = --list ]; then
  printf '%s\n' "${NOT_ON_MINT[@]}"
  exit 0
fi

if [ ! -f /.dockerenv ] && [ -z "${XX_IN_CONTAINER:-}" ]; then
  echo "mint-baseline.sh removes software and must run inside the test container." >&2
  exit 2
fi

present=()
for p in "${NOT_ON_MINT[@]}"; do
  # shellcheck disable=SC2016  # ${db:Status-Abbrev} is dpkg-query's own format
  s="$(dpkg-query -W -f='${db:Status-Abbrev}' "$p" 2>/dev/null)" || s=""
  case "$s" in ii*) present+=("$p") ;; esac
done
if [ "${#present[@]}" -gt 0 ]; then
  echo "mint-baseline: removing ${present[*]} (a stock Linux Mint 22 does not have them)"
  sudo DEBIAN_FRONTEND=noninteractive apt-get remove -y -qq "${present[@]}" >/dev/null
fi
for p in "${NOT_ON_MINT[@]}"; do
  if command -v "$p" >/dev/null 2>&1; then
    echo "mint-baseline: '$p' is still on PATH ($(command -v "$p")); a real Mint would not have it." >&2
    exit 1
  fi
done
