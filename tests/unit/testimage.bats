#!/usr/bin/env bats
# The test image must not hide a missing tool: everything tests/Dockerfile pre-installs is
# either on a stock Linux Mint 22 Cinnamon install, or taken away again by
# tests/integration/mint-baseline.sh before a real (smoke / integration) install.
load '../helpers'
bats_require_minimum_version 1.5.0

# In the Mint 22.3 Cinnamon ISO's casper/filesystem.manifest (the minimal linuxmintd
# image lacks them, so the Dockerfile adds them back to match a real Mint).
STOCK_MINT="sudo curl unzip ca-certificates psmisc bsdextrautils"

# image_pkgs: the package names the Dockerfile's apt-get install line names.
image_pkgs() {
  sed -n 's/.*apt-get install -y --no-install-recommends \(.*\)\\$/\1/p' "$REPO_ROOT/tests/Dockerfile" | tr ' ' '\n' | sed '/^$/d'
}

@test "test image: every pre-installed package is on stock Mint or removed before real installs" {
  local p stripped bad=""
  stripped=" $(bash "$REPO_ROOT/tests/integration/mint-baseline.sh" --list | tr '\n' ' ') "
  [ -n "$(image_pkgs)" ]
  for p in $(image_pkgs); do
    [[ " $STOCK_MINT " == *" $p "* || "$stripped" == *" $p "* ]] || bad="$bad $p"
  done
  [ -z "$bad" ] || { echo "pre-installed but not on a stock Mint and not removed by mint-baseline.sh:$bad"; false; }
}

@test "test image: stow is not pre-installed (stock Mint has none; the installer must install it)" {
  run -1 grep -qw stow <(image_pkgs)
  [[ " $(bash "$REPO_ROOT/tests/integration/mint-baseline.sh" --list | tr '\n' ' ') " == *" stow "* ]]
}

@test "test image: smoke and integration installs start from the stock-Mint baseline" {
  grep -q 'mint-baseline.sh' "$REPO_ROOT/tests/integration/smoke.sh"
  grep -q 'mint-baseline.sh' "$REPO_ROOT/tests/integration/easy.bats"
}
