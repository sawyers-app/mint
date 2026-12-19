# shellcheck shell=bash
# load_libs: source every lib/*.sh the way bin/dispatch does: the same files in the same
# order (the list is read from bin/dispatch, so the two cannot drift apart). Needs REPO_ROOT.
# Sourced by tests/helpers.bash and tests/integration/smoke.sh.
load_libs() {
  local libs l
  libs="$(sed -n '/^for _lib in /,/; do$/{s/^for _lib in //;s/; do$//;s/\\$//;p;}' "$REPO_ROOT/bin/dispatch")"
  [ -n "$libs" ] || { echo "load_libs: no library list found in bin/dispatch" >&2; return 1; }
  for l in $libs; do
    # shellcheck source=/dev/null
    source "$REPO_ROOT/lib/$l.sh"
  done
}
