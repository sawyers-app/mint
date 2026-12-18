#!/bin/sh
# Host-side test launcher. Runs bats (or lint) inside a Linux Mint container.
# Usage: tests/run.sh [unit|integration|all|lint] [--image <tag>]
#        tests/run.sh smoke <app id>... [--image <tag>]   (really installs those apps in the container)
# Works under macOS bash 3.2 / sh and Linux.
set -eu

ROOT=$(cd "$(dirname "$0")/.." && pwd)
mode=unit
image=mint22.3-amd64
ids=""

while [ $# -gt 0 ]; do
  case $1 in
    unit|integration|all|lint|smoke) mode=$1 ;;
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

short=${image%-amd64}
tag="amrron-test:$short"

if ! docker image inspect "$tag" >/dev/null 2>&1; then
  docker build --platform linux/amd64 \
    --build-arg "BASE_IMAGE=linuxmintd/$image" \
    -t "$tag" -f "$ROOT/tests/Dockerfile" "$ROOT/tests"
fi

case $mode in
  unit)        run='bats -r tests/unit' ;;
  integration) run='ls tests/integration/*.bats >/dev/null 2>&1 || { echo "no integration tests yet"; exit 0; }; bats -r tests/integration' ;;
  all)         run='d=tests/unit; ls tests/integration/*.bats >/dev/null 2>&1 && d="$d tests/integration"; bats -r $d' ;;
  lint)        run='dev/lint' ;;
  smoke)       run='bash tests/integration/smoke.sh "$@"'
               [ -n "$ids" ] || { echo "run.sh: smoke needs at least one app id, e.g. tests/run.sh smoke flwrap" >&2; exit 2; } ;;
esac

# Repo is mounted read-only at /src and copied to /work (no .git, no Android/).
docker run --rm --platform linux/amd64 -v "$ROOT:/src:ro" "$tag" bash -c '
  set -e
  mkdir -p /work
  tar -C /src --exclude=./.git --exclude=./Android --exclude=./.superpowers -cf - . | tar -C /work -xf -
  cd /work
  export PATH="/work/tests/lib/bats-core/bin:$PATH"
  '"$run"'
' amrron-smoke $ids
