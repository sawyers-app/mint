#!/bin/sh
# Host-side test launcher. Runs bats (or lint) inside a Linux Mint container.
# Usage: tests/run.sh [unit|integration|all|lint] [--mint | --image <tag>]
#        tests/run.sh smoke <app id>... [--image <tag>]   (really installs those apps in the container)
# unit and lint default to a fast native-architecture ubuntu:24.04 image, bats in parallel.
# --mint (or --image <tag>) runs them in the amd64 Linux Mint image (emulated on Apple silicon: slow).
# integration, all and smoke always use the amd64 Mint image.
# Works under macOS bash 3.2 / sh and Linux.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
mode=unit
image=""
ids=""

while [ $# -gt 0 ]; do
  case $1 in
    unit|integration|all|lint|smoke) mode=$1 ;;
    --mint) image=mint22.3-amd64 ;;
    --image)
      [ $# -ge 2 ] || { echo "run.sh: --image needs a tag" >&2; exit 2; }
      image=$2; shift ;;
    -h|--help) sed -n '2,4p' "$0"; exit 0 ;;
    *)
      if [ "$mode" = smoke ] && printf '%s' "$1" | grep -Eq '^[a-z0-9][a-z0-9-]*$'; then
        ids="$ids $1"
      else
        echo "run.sh: unknown argument: $1" >&2; exit 2
      fi ;;
  esac
  shift
done

command -v docker >/dev/null 2>&1 || { echo "run.sh: docker not found. Start Docker Desktop and retry." >&2; exit 1; }
docker info >/dev/null 2>&1 || { echo "run.sh: Docker is not running. Start Docker Desktop and retry." >&2; exit 1; }

# Fast path: unit and lint need no Mint specifics, so use native ubuntu:24.04 (same
# package versions as Mint 22) without emulation. Everything else needs amd64 Mint.
if [ -z "$image" ]; then
  case $mode in
    unit|lint) image=native ;;
    *) image=mint22.3-amd64 ;;
  esac
fi

if [ "$image" = native ]; then
  tag="amrron-unit:noble"
  platform=""
  if ! docker image inspect "$tag" >/dev/null 2>&1; then
    docker build --build-arg "BASE_IMAGE=ubuntu:24.04" \
      -t "$tag" -f "$ROOT/tests/Dockerfile" "$ROOT/tests"
  fi
else
  short=${image%-amd64}
  tag="amrron-test:$short"
  platform="--platform linux/amd64"
  if ! docker image inspect "$tag" >/dev/null 2>&1; then
    docker build --platform linux/amd64 \
      --build-arg "BASE_IMAGE=linuxmintd/$image" \
      -t "$tag" -f "$ROOT/tests/Dockerfile" "$ROOT/tests"
  fi
fi

# bats runs files and tests in parallel when GNU parallel is in the image.
bats_cmd='bats -r'
[ "$mode" = unit ] && bats_cmd='bats -r $(command -v parallel >/dev/null 2>&1 && echo "--jobs $(nproc)")'
# Unit tests: tests/unit and each add-on's tests (addons/<name>/tests).
unit_dirs='d=tests/unit; for a in addons/*/tests; do if [ -d "$a" ]; then d="$d $a"; fi; done'


case $mode in
  unit)        run="$unit_dirs; $bats_cmd \$d" ;;
  integration) run='ls tests/integration/*.bats >/dev/null 2>&1 || { echo "no integration tests yet"; exit 0; }; bats -r tests/integration' ;;
  all)         run="$unit_dirs"'; ls tests/integration/*.bats >/dev/null 2>&1 && d="$d tests/integration"; bats -r $d' ;;
  lint)        run='dev/lint' ;;
  smoke)       run='bash tests/integration/smoke.sh "$@"'
               [ -n "$ids" ] || { echo "run.sh: smoke needs at least one app id, e.g. tests/run.sh smoke flwrap" >&2; exit 2; } ;;
esac

# Repo is mounted read-only at /src and copied to /work (no .git, no Android/).
docker run --rm $platform -v "$ROOT:/src:ro" "$tag" bash -c '
  set -e
  mkdir -p /work
  tar -C /src --exclude=./.git --exclude=./Android --exclude=./.superpowers -cf - . | tar -C /work -xf -
  cd /work
  export PATH="/work/tests/lib/bats-core/bin:$PATH"
  '"$run"'
' amrron-smoke $ids
