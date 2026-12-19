# Shared bats helpers. Load from a test with: load '../helpers'
# From this file's own place, so add-on tests (addons/<name>/tests) find it the same way.
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT

load "$REPO_ROOT/tests/lib/bats-support/load"
load "$REPO_ROOT/tests/lib/bats-assert/load"
# load_libs: every lib/*.sh, as bin/dispatch loads them.
source "$REPO_ROOT/tests/libs.bash"

# Path of the file the command stubs append their argv to.
stub_log() {
  printf '%s\n' "$BATS_TEST_TMPDIR/stub.log"
}

# Isolate HOME/XDG under the per-test tmp dir and put the stubs first on PATH.
setup_sandbox() {
  export HOME="$BATS_TEST_TMPDIR/home"
  export XDG_CONFIG_HOME="$HOME/.config"
  export XDG_DATA_HOME="$HOME/.local/share"
  export XDG_STATE_HOME="$HOME/.local/state"
  export XDG_CACHE_HOME="$HOME/.cache"
  mkdir -p "$HOME" "$XDG_CONFIG_HOME" "$XDG_DATA_HOME" "$XDG_STATE_HOME" "$XDG_CACHE_HOME"
  export XX_FIREFOX_POLICY="$BATS_TEST_TMPDIR/firefox-policies/policies.json"
  STUB_LOG="$(stub_log)"
  export STUB_LOG
  : > "$STUB_LOG"
  PATH="$REPO_ROOT/tests/stubs:$PATH"
  export PATH
}
