# shellcheck shell=bash
# load_libs: source every lib/*.sh the way bin/dispatch does: the same files in the same
# order (the list is read from bin/dispatch, so the two cannot drift apart). Needs REPO_ROOT.
# Every name must be a lib/<name>.sh, else nothing is loaded and it says why.
# Sourced by tests/helpers.bash and tests/integration/smoke.sh.
load_libs() {
  local libs l
  # From "for _lib in" up to the first "; do", across "\" line continuations.
  libs="$(awk '/^for _lib in /{ on = 1; sub(/^for _lib in /, "") }
    on { last = sub(/; do.*$/, ""); sub(/\\$/, ""); print; if (last) exit }' "$REPO_ROOT/bin/dispatch")"
  [ -n "$libs" ] || { echo "load_libs: no library list found in bin/dispatch" >&2; return 1; }
  for l in $libs; do
    [ -f "$REPO_ROOT/lib/$l.sh" ] \
      || { echo "load_libs: '$l' in bin/dispatch's library list is not a file lib/$l.sh" >&2; return 1; }
  done
  for l in $libs; do
    # shellcheck source=/dev/null
    source "$REPO_ROOT/lib/$l.sh"
  done
}
