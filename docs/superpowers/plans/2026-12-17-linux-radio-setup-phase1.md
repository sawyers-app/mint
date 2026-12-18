# Linux Radio Setup — Phase 1 Implementation Plan

> **Naming (2026-12-17):** the command is `amrron <subcommand>` (e.g. `amrron doctor`); read every `xx-<cmd>` below as `amrron <cmd>`; XX_NAME=amrron; installer checkout is ~/.local/share/amrron/src.

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** A public, CLI-only Bash tool that turns stock Linux Mint 22.x (amd64) into a working ham/emcomm station. It has a one-command bootstrap, a gum menu, Easy Install, guided radio and VARA setup, a set of `xx-` commands, Conky, opt-in hardening, and maintainer tooling.

**Architecture:** Bash 5 with no runtime language other than what Mint ships. `apps.sh` is the single catalog. Each app is registered with one `app` call, with optional `<id>::install|configure|check|remove` override functions below it. `lib/*.sh` holds focused modules (core, ui, state, journal, download, catalog, methods, runner, …). One dispatcher script serves every `xx-*` command, picking the command from `$0`, so the brand and prefix are set in one file. Tests are bats-core, run inside the official `linuxmintd/mint22.x-amd64` Docker images. External commands (sudo, apt-get, curl, flatpak…) are stubbed through `PATH` for unit tests.

**Tech Stack:** Bash 5.2 (Mint 22), gum 2.0.2 (charmbracelet, pinned .deb + SHA256), bats-core + bats-support + bats-assert (git submodules under `tests/lib/`), ShellCheck, Docker (`linuxmintd/mint22.3-amd64`, `linuxmintd/mint22-amd64`), GitHub Actions, stow, pipx, systemd user units.

**Spec:** `docs/specs/2026-12-17-linux-radio-setup-design.md`. The app source list is `docs/specs/app-sources.md`. Executors read both.

## Global Constraints

- Target: Linux Mint 22.x (codenames `wilma|xia|zara|zena`), amd64 only. Any other OS refuses to run unless `--force` is given, and then prints a warning. CI may set `XX_ALLOW_UBUNTU=1` for `noble`.
- Must not run as root. It uses `sudo` per command.
- Brand: `lib/brand.sh` is the only place the name and prefix live: `XX_NAME="radio-setup"` (placeholder), `XX_PREFIX="xx"`. Every path and command name derives from these.
- Paths: repo `~/.local/share/$XX_NAME`; commands linked into `~/.local/bin`; config `~/.config/$XX_NAME/` (`user.conf` and `secrets.conf`, both mode 600); state `~/.local/state/$XX_NAME/` (`state.tsv`, `journal.tsv`, `logs/`); cache `~/.cache/$XX_NAME/downloads/`.
- `set -Eeuo pipefail` in every entry point. **No `|| true`** and no swallowed errors anywhere in `lib/`, `apps.sh` or `bin/`. Tests enforce this with a grep, except where a line is marked `# allow-fail: <reason>`.
- Each app installs in its own subshell. A failure is classified and recorded, and the run continues.
- Failure classes (exact keys): `network`, `download`, `checksum`, `apt_lock`, `dpkg_interrupted`, `dependency`, `build`, `disk_full`, `unsupported`, `user_skipped`, `unknown`.
- Trust model (spec §12): `deb`, `appimage`, `tarball`, `source`, and `script` methods require `ver` + `sha256`. `apt` relies on apt's signature checks. `apt-repo` pins the signing key by fingerprint (`key_fpr`), and its version floats. `flatpak` installs `--user` from Flathub, and its version floats. Never pipe a download into a shell. The SHA256 exception is the `sha256=float` value, allowed only for SDR++ nightly. For it, the computed hash is recorded in state.
- Never re-host VARA, Winlink Express, VarAC, the VB6 runtime, PFTE, AmRRON Forms, or CommStat. User-supplied files use the `manual` method or the `xx-vara` prompt.
- Easy Install never changes UFW, MAC, fail2ban, or OpenSnitch settings. Conky is core: always installed and autostarted.
- Source builds install to `/opt/<id>-<ver>` and are linked into `/usr/local` with `stow`. Python apps use pipx, or a venv under `~/.local/share/$XX_NAME/venvs/<id>`.
- Every system change outside `$HOME` goes through `journal_*` helpers so it can be undone.
- License GPL-3.0. Code adapted from AmRRON (GPL-3.0) keeps attribution comments. ETC logos and images are never copied.
- Every `platform` value has at least one `easy=yes` app (Sawyer's rule).
- Copy tone: plain English, beginner-safe, and every error comes with a fix or a retry command.

## Review Focus

1. **The run is interrupted** (Ctrl-C, power loss, or a terminal closed mid-`dpkg`). On the next run, preflight detects the interrupted dpkg, offers `sudo dpkg --configure -a`, and the run resumes and skips apps already recorded `ok`. Task 9 covers the interrupted-run resume test. Task 8 covers the dpkg-interrupted detection test.
2. **Bad or malicious download** (404, captive-portal HTML, or a checksum mismatch). The app fails with the `download` or `checksum` class, no file is executed, and the cache entry is deleted. Task 5 covers this.
3. **Bad user input** (lowercase callsign, `/P` or `/M` suffixes, invalid grid, empty name, cancelled gum prompt). The input is normalized or re-prompted, never stored bad, and Esc never crashes the script. Task 10 covers this.
4. **Hardware not plugged in or changed** (no Digirig at `xx-radio` or `xx-test` time, or two USB sound cards). The script says which device is missing and how to fix it, and it never writes a config pointing at a wrong device. Task 14 covers this.
5. **Re-run on a working system** (Easy Install twice). The second run changes nothing, reports every app as `↷ current`, and adds no duplicate journal entries. Task 9 covers this, and Task 21 covers it end to end.

---

## File Structure

```
install.sh                 bootstrap (curl|bash target)
apps.sh                    catalog + per-app overrides (single file)
lib/brand.sh               XX_NAME, XX_PREFIX, XX_VERSION
lib/core.sh                paths, logging, die, run_logged, require_cmd, os detection
lib/ui.sh                  gum wrappers + plain fallback
lib/state.sh               state.tsv read/write
lib/journal.sh             system-change journal + undo
lib/download.sh            cached, verified downloads
lib/catalog.sh             app() registration, accessors, lint
lib/methods.sh             generic install/check/remove per method
lib/preflight.sh           preflight checks
lib/runner.sh              install engine, summary
lib/identity.sh            callsign/grid/name, secrets
lib/template.sh            config rendering
lib/radio.sh               profiles, udev, groups, SDR
lib/modes.sh               systemd user units for xx-mode
lib/harden.sh              opt-in hardening
bin/dispatch               single entry; picks command from basename($0)
cmd/setup.sh cmd/user.sh cmd/radio.sh cmd/mode.sh cmd/grid.sh cmd/test.sh
cmd/doctor.sh cmd/update.sh cmd/log.sh cmd/vara.sh
config/templates/*.tmpl    fldigi, flrig, js8call, wsjtx, pat, direwolf, conky, systemd units
config/udev/*.rules        digirig, radio CAT, SDR
radios/*.conf              radio + interface profiles
dev/new-app dev/bump dev/check-links dev/lint
tests/run.sh               runs bats inside Mint containers
tests/stubs/               fake sudo, apt-get, dpkg, curl, wget, flatpak, pipx, systemctl, gum
tests/unit/*.bats          one per lib module/command
tests/integration/*.bats   container end-to-end
.github/workflows/ci.yml, links.yml
LICENSE README.md CONTRIBUTING.md
```

---

### Task 1: Repo skeleton, brand, test harness, CI

**Files:**
- Create: `.gitignore`, `LICENSE` (GPL-3.0 full text), `lib/brand.sh`, `tests/run.sh`, `tests/helpers.bash`, `tests/stubs/` (directory with a `README`), `tests/unit/harness.bats`, `.github/workflows/ci.yml`, `dev/lint`
- Submodules: `tests/lib/bats-core`, `tests/lib/bats-support`, `tests/lib/bats-assert`
- Leave alone: `build.sh` and `Android/` (Phase 2 input). Add `build.sh` to `docs/legacy/` via `git mv`.

**Interfaces:**
- Produces: `tests/run.sh [unit|integration|all] [--image <tag>]` runs bats in `linuxmintd/mint22.3-amd64` (default) with `--platform linux/amd64`, mounting the repo read-only at `/src`, and copying it to `/work` before running. `tests/helpers.bash` exposes `setup_sandbox` (creates `$BATS_TEST_TMPDIR/home`, sets `HOME`, `XDG_*`, and prepends `tests/stubs` to `PATH`) and `stub_log` (path of the file the stubs append their argv to). `dev/lint` runs ShellCheck on all shell files, then checks the "no `|| true` without `# allow-fail:`" rule.

- [ ] **Step 1:** `git init`, add the submodules, and write `lib/brand.sh` with `XX_NAME="radio-setup"`, `XX_PREFIX="xx"`, and `XX_VERSION="0.1.0-dev"`.
- [ ] **Step 2: Write the failing test** `tests/unit/harness.bats`. The test `brand defines name and prefix` sources `lib/brand.sh` and asserts that `$XX_PREFIX == xx`. The test `sandbox isolates HOME` asserts that `$HOME` is under `$BATS_TEST_TMPDIR`. The test `lint rejects swallowed errors` writes a temp file containing `foo || true` and asserts that `dev/lint <file>` fails, with output containing `allow-fail`.
- [ ] **Step 3: Run** `tests/run.sh unit`. Expected: FAIL (helpers and lint missing). Docker Desktop must be running. If it isn't, stop and tell Sawyer.
- [ ] **Step 4:** Implement `tests/run.sh`, `tests/helpers.bash`, and `dev/lint`. The Docker image installs `shellcheck stow` at test start; cache this in a `tests/Dockerfile` built as `xx-test:mint22.3`.
- [ ] **Step 5: Run** `tests/run.sh unit`. Expected: 3 tests, 0 failures.
- [ ] **Step 6:** Write `ci.yml` with jobs: `lint` (dev/lint), and `unit` (matrix over `mint22-amd64` and `mint22.3-amd64`, running `tests/run.sh unit --image …`).
- [ ] **Step 7: Commit** with the message `chore: skeleton, brand, bats harness, CI`.

### Task 2: Core — paths, logging, OS detection

**Files:** Create `lib/core.sh`, `tests/unit/core.bats`

**Interfaces:**
- Produces: `xx_paths_init` (exports `XX_CONFIG_DIR XX_STATE_DIR XX_CACHE_DIR XX_LOG_DIR XX_REPO_DIR` and creates them), `log_init` (sets `XX_LOG_FILE=$XX_LOG_DIR/<YYYYmmdd-HHMMSS>.log` and creates the symlink `$XX_LOG_DIR/latest.log`), `log_info|log_warn|log_error <msg>` (write to the log file, and to stderr for warn/error), `run_logged <cmd…>` (runs with stdout and stderr appended to the log, returns the command's exit code), `die <msg> [code]`, `require_cmd <cmd>`, `os_codename` (reads `/etc/os-release` `VERSION_CODENAME`, using `XX_OS_RELEASE` as the path override for tests), `os_is_supported` (0 when the codename is in `wilma|xia|zara|zena`, or when it is `noble` and `XX_ALLOW_UBUNTU=1`), and `arch_is_amd64`.

- [ ] **Step 1: Write failing tests.**
  - `os_is_supported` accepts each of `wilma xia zara zena` from a fake os-release and rejects `jammy`.
  - It accepts `noble` only when `XX_ALLOW_UBUNTU=1`.
  - `run_logged false` returns 1 and the log contains the command line.
  - `log_init` creates `latest.log` pointing at the new file.
  - Secrets never reach the log: `log_info "pw=$(printf secret)"` is not tested here; that rule is covered in Task 10.
- [ ] **Step 2: Run** `tests/run.sh unit`. Expected: FAIL.
- [ ] **Step 3: Implement** `lib/core.sh`.
- [ ] **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Commit** with the message `feat(core): paths, logging, OS detection`.

### Task 3: UI — gum wrappers with plain fallback

**Files:** Create `lib/ui.sh`, `tests/unit/ui.bats`, `tests/stubs/gum`

**Interfaces:**
- Produces:
  - `ui_header <title>`
  - `ui_choose <prompt> <opt…>`: prints the choice, returns 1 on cancel
  - `ui_multi <prompt> <preselected-csv> <opt…>`: prints the choices one per line
  - `ui_input <prompt> [default] [--password]`
  - `ui_confirm <prompt>`: returns 0/1
  - `ui_spin <title> <cmd…>`: runs the cmd and returns its exit code
  - `ui_table <tsv-file>`
  - `ui_ok|ui_skip|ui_fail|ui_note <msg>`: prints the glyphs ✓ ↷ ✗ •
- Backend: gum when `command -v gum` succeeds and `XX_UI=plain` is not set. Otherwise it falls back to `read`/`select` with numbered menus. Any non-TTY stdin forces the plain backend.

- [ ] **Step 1: Write failing tests.**
  - With `XX_UI=plain` and input `2\n`, `ui_choose "Pick" a b c` prints `b`.
  - With input `q\n`, `ui_choose` returns 1.
  - `ui_confirm` with `y\n` returns 0; with `n\n`, 1.
  - `ui_input --password` doesn't echo: the output doesn't contain the typed value.
  - The gum stub returning exit 130 (Esc) makes `ui_choose` return 1, not crash under `set -e`.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3: Implement.** Style: one accent color (`XX_ACCENT`, default `#FF8C00`, amber), no emoji except the four status glyphs, and a header box with the brand name and version.
- [ ] **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Commit** with the message `feat(ui): gum wrappers with plain fallback`.

### Task 4: State and system-change journal

**Files:** Create `lib/state.sh`, `lib/journal.sh`, `tests/unit/state.bats`, `tests/unit/journal.bats`

**Interfaces:**
- State file `state.tsv` has the columns `id ver method status epoch`. Status is `ok`, `failed:<class>`, or `skipped`.
  - `state_set <id> <ver> <method> <status>` replaces the id's row atomically (writes a temp file, then `mv`).
  - `state_get <id> <field>`
  - `state_is_current <id> <ver>` returns 0 when status is `ok` and ver matches, or when ver is `float`.
- Journal file `journal.tsv` has the columns `epoch scope action arg1 arg2`. Scope is `radio|harden|install|vara`.
  - `journal_file_install <scope> <src> <dest> [mode]`: backs up an existing dest to `$XX_STATE_DIR/backup/`, then runs `sudo install`.
  - `journal_group_add <scope> <group>`
  - `journal_apt_source <scope> <name> <sources-file> <keyring>`
  - `journal_cmd <scope> <do-cmd> <undo-cmd>`
  - `journal_undo <scope>`: replays the scope's entries in reverse, then removes them.
  - `journal_list [scope]`
- Idempotency: the same action with the same args isn't journaled twice.

- [ ] **Step 1: Write failing tests.**
  - `state_set` twice for the same id leaves one row.
  - `state_is_current` is true only for a matching version with status `ok`.
  - `journal_file_install` then `journal_undo radio` restores the original file content. The sudo stub runs the command directly with root in the sandbox.
  - `journal_group_add radio dialout` twice gives one journal row. Its undo calls `gpasswd -d $USER dialout` (asserted from the stub log).
  - `journal_undo harden` doesn't touch `radio` entries.
- [ ] **Step 2: Run.** Expected: FAIL. **Step 3: Implement.** **Step 4: Run.** Expected: PASS.
- [ ] **Step 5: Commit** with the message `feat: state file and undoable system-change journal`.

### Task 5: Verified, cached downloads

**Files:** Create `lib/download.sh`, `tests/unit/download.bats`, `tests/stubs/curl`

**Interfaces:**
- Produces: `dl_fetch <url> <sha256|float> [name]`. It prints the cached file path. On success it returns 0. It returns 10 for a network failure (DNS or connect, from curl exit codes 6 and 7), 11 for an HTTP error or HTML-instead-of-binary, and 12 for a checksum mismatch.
- Behavior:
  - Uses curl with `--fail --location --retry 3 --retry-delay 2 --connect-timeout 15`.
  - Downloads to `<name>.part`, then verifies, then `mv`s into place.
  - Deletes the file on mismatch.
  - A cached file whose hash matches is reused without network.
  - When the value is `float`, the computed hash is written to `$XX_CACHE_DIR/<name>.sha256` and printed on fd 3 if fd 3 is open.
- Also produces `dl_class_for_rc <rc>`, which maps 10→`network`, 11→`download`, and 12→`checksum`.

- [ ] **Step 1: Write failing tests,** using a curl stub that serves files from `tests/fixtures/`:
  - The correct hash returns 0 and the path exists.
  - A wrong hash returns 12, and neither the file nor the `.part` exists.
  - A stub exit of 22 returns 11.
  - A stub exit of 6 returns 10.
  - A body starting with `<!DOCTYPE html` for a `.deb` URL returns 11.
  - A second call with a matching cache makes no curl call (stub log is empty).
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat(download): cached SHA256-verified downloads`.

### Task 6: Catalog engine and lint

**Files:** Create `lib/catalog.sh`, `tests/unit/catalog.bats`, `tests/fixtures/apps-mini.sh`

**Interfaces:**
- Registration syntax, which `apps.sh` and `dev/new-app` use:
```bash
app js8call \
  name="JS8Call" cat=digital platform=hf-digital easy=yes \
  method=deb ver=2.3.1 \
  url="https://github.com/js8call/js8call/releases/download/v{ver}/js8call_{ver}_amd64.deb" \
  sha256=<hex> bin=js8call \
  desc="Keyboard-to-keyboard messaging over HF, works on weak signals"
```
- Fields:
  - Required: `name cat platform easy method desc`.
  - Per method:
    - `apt`: `pkg`
    - `deb`, `appimage`, `tarball`: `ver url sha256`
    - `apt-repo`: `pkg key_url key_fpr sources`
    - `flatpak`: `pkg`
    - `pipx`: `pkg ver`
    - `source`: `ver url sha256 build`
    - `script`: `ver url sha256`
    - `manual`: `hint`
    - `bookmark`: `url`
    - `config`: none
  - Optional: `deps` (space-separated ids), `bin`, `i386=yes`, `core=yes` (always installed; Conky only), `note`.
- `{ver}` in `url` is substituted when the field is read.
- Valid `cat` values: `digital winlink packet sdr mesh programming propagation comms email security utilities desktop`.
- Valid `platform` values: `hf-digital hf-data winlink packet mesh messaging email fileshare sdr none`.
- Accessors:
  - `cat_ids` lists all ids in file order.
  - `cat_get <id> <field>`
  - `cat_ids_where <field> <value>`
  - `cat_has_fn <id> <hook>`: 0 if `<id>::<hook>` is defined.
  - `cat_resolve <ids…>` prints the ids plus their deps in dependency order and fails on a cycle or an unknown id.
  - `cat_lint` prints one line per problem and returns non-zero if any. It checks:
    - unique ids
    - required fields present
    - enum values valid
    - `sha256` is 64 hex characters or `float` (and `float` only when `allow_float=yes`)
    - every platform except `none` has an easy app
    - every `<id>::*` function refers to a registered id

- [ ] **Step 1: Write failing tests** against `apps-mini.sh`, which has 5 apps covering apt, deb, flatpak, manual, and a deps chain:
  - `cat_get` returns the substituted URL.
  - `cat_resolve` orders deps first.
  - A cycle fails with a message naming both ids.
  - Lint flags a missing `sha256` on a deb.
  - Lint flags `platform=mesh` with no easy app.
  - Lint flags an orphan `ghost::install` function.
  - Lint passes on the clean fixture.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat(catalog): app registration, resolve, lint`.

### Task 7: Generic install methods

**Files:** Create `lib/methods.sh`, `tests/unit/methods.bats`, stubs `apt-get dpkg dpkg-query flatpak pipx stow gpg sudo`

**Interfaces:**
- Consumes: `cat_get`, `dl_fetch`, `journal_*`, `run_logged`.
- Produces: `method_install <id>`, `method_check <id>`, and `method_remove <id>`. Each dispatches to `<id>::<hook>` when it is defined, and otherwise to `m_<method>_<hook>`.
- Return codes: 0 means ok. Otherwise the return is an exit code that `runner` maps to a class (Task 9) via `XX_FAIL_CLASS`, which the method sets before returning non-zero.
- Generic behaviors:
  - **apt:** `sudo DEBIAN_FRONTEND=noninteractive apt-get install -y <pkg…>`. Check: every pkg is `ii` in `dpkg-query`.
  - **deb:** `dl_fetch`, then `sudo apt-get install -y ./<file>` (so deps resolve). Check: `dpkg-query` on the package name read from `dpkg-deb -f <file> Package`, recorded in state as a field.
  - **apt-repo:**
    - Fetch the key.
    - Verify that `gpg --show-keys --with-colons` lists `key_fpr`. If not, fail with class `checksum`.
    - Write the keyring to `/usr/share/keyrings/<id>.gpg` and the sources file to `/etc/apt/sources.list.d/<id>.sources` via `journal_apt_source`.
    - Run `apt-get update`, then install `pkg`.
  - **flatpak:** ensure the user remote `flathub` exists, then `flatpak install --user -y --noninteractive flathub <pkg>`. Check: `flatpak info --user <pkg>`.
  - **appimage:** `dl_fetch`, then install to `~/Applications/<Name>.AppImage` with chmod +x, write a `.desktop` file to `~/.local/share/applications/`, and ensure `libfuse2t64`.
  - **tarball:** extract to `~/.local/opt/<id>-<ver>` and link `bin` into `~/.local/bin`.
  - **pipx:** ensure `pipx` (apt), then `pipx install <pkg>==<ver>`.
  - **source:**
    - `dl_fetch`, then extract to a temp build directory.
    - Install `build_deps` with apt.
    - Run the `build` field, a command string run in the source directory with `PREFIX=/opt/<id>-<ver>`.
    - Then `sudo stow -d /opt -t /usr/local <id>-<ver>`, journaled.
    - Failure class: `build`.
  - **script:** `dl_fetch` then `bash <file>`. The script is never piped.
  - **manual:** prompt with `hint` for the path to a user-downloaded file. An empty answer returns with class `user_skipped`.
  - **bookmark:** append to `~/.local/share/$XX_NAME/bookmarks.html`, a Netscape bookmark file. Print an import note once.
  - **config:** no-op install; check is `true` (only overrides do work).
- `i386=yes` runs `sudo dpkg --add-architecture i386` once, journaled.

- [ ] **Step 1: Write failing tests,** one or two per method, asserting stub-log argv:
  - deb calls `apt-get install -y ./…deb`.
  - flatpak uses `--user`.
  - An apt-repo key fingerprint mismatch fails with class `checksum` and writes no sources file.
  - A source build lands under `/opt/<id>-<ver>`, and stow is called.
  - manual with empty input sets `user_skipped`.
  - A defined `<id>::install` override is called instead of the generic.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat(methods): generic install/check/remove per method`.

### Task 8: Preflight

**Files:** Create `lib/preflight.sh`, `tests/unit/preflight.bats`

**Interfaces:**
- Produces: `preflight_run [--force]`. It prints a ✓/✗ line per check and returns non-zero if a blocking check failed.
- Each check is `pf_<name>` and returns 0 (pass), 1 (blocking fail), or 2 (warning only). It sets `PF_MSG` (a plain-English problem) and `PF_FIX` (a command or instruction).
- Checks (B = blocking, W = warning):
  - `os` (B unless `--force`)
  - `arch` (B)
  - `not_root` (B)
  - `sudo` (B; runs `sudo -v` with the reason explained first)
  - `internet` (B; `curl -sI https://github.com` within 10 s)
  - `disk` (B under 15 GB free in `$HOME`, W under 25 GB)
  - `dpkg_state` (B when `dpkg --audit` prints output or `/var/lib/dpkg/updates` is non-empty; fix `sudo dpkg --configure -a`)
  - `apt_lock` (B when `fuser /var/lib/dpkg/lock-frontend` succeeds; the message names the process)
  - `battery` (W when on battery)
  - `wayland` (W when `XDG_SESSION_TYPE=wayland`)
- When `dpkg_state` fails and the user confirms, preflight runs the fix and re-checks.

- [ ] **Step 1: Write failing tests,** one per check covering both outcomes, using env overrides `XX_DF_GB`, `XX_ON_BATTERY`, and stubbed `dpkg`/`fuser`.
  - The interrupted-dpkg test asserts the message contains `dpkg --configure -a`, and that after confirming, the stub log shows that command.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat(preflight): blocking and warning checks with fixes`.

### Task 9: Install runner and summary

**Files:** Create `lib/runner.sh`, `tests/unit/runner.bats`

**Interfaces:**
- Consumes: `cat_resolve`, `method_install/check`, `state_*`, `ui_*`, `log_*`.
- Produces: `run_install <ids…>`. It returns 0 if nothing failed and 3 if any app failed; `user_skipped` doesn't count as failure.
- Per app:
  - Skip if `state_is_current` and `method_check` both pass (↷).
  - Skip dependents of a failed dependency with class `dependency`.
  - Otherwise run `( method_install id && <id>::configure if defined && method_check id )` in a subshell with output appended to the log. Progress line: `[n/N] Installing <Name>…` via `ui_spin`.
  - Record state.
- After the run, `run_summary` prints a table: `✓ installed`, `↷ current`, `✗ failed — <reason sentence for class>`, and for every failure `Retry: ${XX_PREFIX}-setup --only <id>`, plus `Full log: <path>`.
- Class-to-sentence map: `RUNNER_REASON[<class>]` (one plain sentence each).
- On SIGINT: finish recording the current app as `failed:unknown`, print the summary, and exit 130.

- [ ] **Step 1: Write failing tests,** with a fixture catalog where app `b` fails and app `c` depends on `b`:
  - Exit is 3.
  - The summary contains `✗` for `b` with its reason, and `c` is marked `dependency`.
  - `a` and `d` are ✓.
  - The retry line is exact.
  - **Re-run:** a second run of the same ids reports `a` and `d` as `↷` and makes no install calls for them.
  - **Interrupted resume:** a run killed after `a` (via a fixture that sends `kill -INT $$` in `b::install`) exits 130, and the next run skips `a`.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat(runner): isolated per-app installs, summary, resume`.

### Task 10: Identity, `xx-user`, and dispatcher

**Files:** Create `lib/identity.sh`, `bin/dispatch`, `cmd/user.sh`, `tests/unit/identity.bats`

**Interfaces:**
- Produces:
  - `id_valid_call <s>`: uppercases and strips `/P /M /MM /QRP` portable suffixes, then matches `^[A-Z0-9]{1,3}[0-9][A-Z0-9]{0,3}[A-Z]$`.
  - `id_valid_grid <s>`: normalizes to `AA00` or `AA00aa` (first pair upper, last pair lower), with fields `A–R`, `0–9`, `a–x`.
  - `id_load`: exports `XX_CALL XX_GRID XX_NAME_OP` from `user.conf`.
  - `id_save`: writes atomically with mode 600.
  - `id_prompt`: interactive; re-prompts on invalid input; Esc keeps existing values.
  - `secret_set <key>` / `secret_get <key>`: `secrets.conf`, mode 600. Values never pass through `log_*`.
- `bin/dispatch`:
  - Sources `lib/*.sh` and `apps.sh`.
  - Derives `cmd=${0##*/}` and strips `${XX_PREFIX}-`, then runs `cmd/<cmd>.sh`.
  - An unknown command prints usage listing every `cmd/*.sh`.
- `xx-user`:
  - No args shows the identity.
  - `--edit` runs `id_prompt`.
  - After a change, it calls `template_render_all` (Task 13) if that function is defined.

- [ ] **Step 1: Write failing tests:**
  - `kd7abc` normalizes to `KD7ABC`.
  - `KD7ABC/P` is valid and stores `KD7ABC`.
  - `KD7` is invalid.
  - `cn87` normalizes to `CN87`.
  - `CN87UP` normalizes to `CN87up`.
  - `CN8` and `ZZ99` are invalid.
  - `user.conf` and `secrets.conf` have mode 600.
  - After `secret_set winlink` the log file doesn't contain the secret.
  - The dispatcher invoked as `xx-user` runs `cmd/user.sh`, and invoked as `xx-bogus` prints usage and exits 2.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat: identity, xx-user, command dispatcher`.

### Task 11: Catalog part A — radio apps

**Files:** Create `apps.sh` (header, comment block documenting every field, and these sections), `tests/unit/apps.bats`

Use `docs/specs/app-sources.md` for every URL and version. Compute each SHA256 by downloading the exact asset; never copy a hash from anywhere else. Add a `# source: <official page>` comment above each `app` call.

| id | method | easy | notes |
|---|---|---|---|
| hamlib | source 4.7.2 | yes | deps for flrig/fldigi |
| fldigi (provides flarq) | source 4.2.13 | yes | |
| flrig | source 2.0.12 | yes | |
| flmsg | source 4.0.24 | yes | |
| flamp | source 2.2.14 | yes | |
| flwrap | apt `flwrap` | yes | |
| amrron-forms | config + override `amrron-forms::install` | yes | `dl_fetch` from the official amrron.com URL at runtime, with a pinned sha256 (downloaded from the source, not re-hosted), then unzip to `~/.nbems/CUSTOM/` |
| flmsgviewer | config + override (git clone pinned commit → venv) | yes | |
| js8call | deb 2.3.1 | yes | |
| js8call-improved | appimage 3.0.3 | no | conflicts note |
| commstat | override: fetch CommStat-6.2.zip pinned sha → venv | yes | |
| commstatone | override: git clone pinned commit → venv | no | |
| wsjtx | deb 3.0.2 | yes | |
| pat | deb 1.1.0 | yes | |
| ardopcf | override: single binary 1.0.4.1.3 → `/usr/local/bin` (journaled) | yes | |
| findardop | script-like override: gist raw at pinned commit + sha | yes | |
| arim, garim | tarball 2.12 / 1.7 | yes | |
| varim | tarball 1.14 | yes | `deps` none; `note` "needs VARA (xx-vara)" |
| qttermtcp | override, `i386=yes` | no | |
| mercury | source v1.9.28 | no | |
| modem73 | deb (debian-12) 2.5.0 | no | |
| data2g | appimage 0.6.2 | yes | platform hf-data |
| ragtime | override: zip containing AppImage 0.6.0-beta | yes | platform hf-data |
| direwolf | source 1.8.1 | yes | |
| yaac | override: YAAC.zip pinned sha + `default-jre` | yes | |
| sdrpp | deb nightly, `sha256=float allow_float=yes` | yes | |
| chirp | appimage (pin a dated next build) | yes | |
| qdmr | apt `qdmr` | yes | note: newer flatpak bundle later |
| voacapl | source 0.7.7 | yes | then `makeitshfbc` |
| pythonprop | source 0.30.1 | no | stale |
| reticulum | pipx `rns` 1.6.2 | yes | |
| nomadnet | pipx `nomadnet` 1.5.2 | yes | |
| meshchatx | deb 4.13.0 | yes | before install, back up `~/.reticulum-meshchat` if present |
| gps | apt `gpsd gpsd-clients gpsd-tools chrony` | yes | |

- [ ] **Step 1: Write failing tests** in `apps.bats`:
  - `cat_lint` passes on `apps.sh`.
  - Every `deb`, `appimage`, `tarball`, and `source` app has a `# source:` comment on the preceding line (grep).
  - Every platform except `sdr` has an easy app so far; Task 12 adds the rest.
  - `cat_resolve fldigi` lists `hamlib` before `fldigi`.
- [ ] **Step 2: Run.** Expected: FAIL.
- [ ] **Step 3:** Add the rows, and override sections under `# === <Name> ===` banners. Overrides for fldigi, js8call, wsjtx, pat, and direwolf define only `::check`, not configuration; configuration comes in Task 13.
- [ ] **Step 4: Run** unit tests, then **smoke-install each source and deb app** in the container. Run `tests/run.sh integration --only <id>` (added in Task 21), or, until then, `docker run … bin/dispatch` as `xx-setup --only <id> --yes`. Expected: each reports ✓. Record any that can't install in the container, such as GUI-only checks, in `tests/integration/known-container-gaps.txt` with the reason.
- [ ] **Step 5: Commit** with the message `feat(apps): radio, winlink, packet, mesh, SDR catalog`.

### Task 12: Catalog part B — comms, security, utilities, desktop

**Files:** Modify `apps.sh` (append sections), `tests/unit/apps.bats`

| id | method | easy |
|---|---|---|
| signal | apt-repo (Signal key fingerprint pinned) | yes |
| session | deb 1.19.1 | yes |
| simplex | deb `simplex-desktop-ubuntu-24_04-x86_64.deb` 7.1.7 | yes |
| adamant | appimage 4.12.1 | yes |
| thunderbird | apt (Mint repo) | yes |
| protonmail | override: parse `version.json`, verify SHA-512 | yes |
| tuta | appimage. The URL is unversioned, so the override records its hash as `float` with `allow_float=yes` and a `note` | yes |
| nmail | tarball 5.18.25 | yes |
| blackmail | bookmark `https://black.com` | yes |
| localsend | deb 1.19.1 | yes |
| keepassxc | flatpak `org.keepassxc.KeePassXC` | yes |
| veracrypt | deb `veracrypt-1.26.31-Ubuntu-24.04-amd64.deb`, plus `.sig` verified in override | yes |
| kleopatra | flatpak `org.kde.kleopatra` | yes |
| gpa, gtkhash | apt | yes |
| pgpony | deb 3.1.1 | yes |
| pfte | manual (hint: official URL `paranoiaworks.com/download/`) | yes |
| wireshark | apt, with an override that preseeds `wireshark-common/install-setuid boolean true` and runs `journal_group_add install wireshark` | yes |
| etcher | deb 2.1.12 | yes |
| lynis | apt-repo CISOfy | yes |
| opensnitch | deb 1.8.0 (2 debs). Install only, with the daemon disabled until Hardening | yes |
| fail2ban, ufw | apt (install only) | yes |
| libreoffice | apt | yes |
| audio | apt `pavucontrol pulseaudio-utils pipewire` | yes |
| adb | apt `adb android-sdk-platform-tools-common` | yes |
| uad-ng | tarball/binary `uad-ng-noselfupdate-linux` v1.3.1 + checksum file | yes |
| vicinae | appimage 0.31.2 | yes; first verify X11/Cinnamon support (spec §11 unverified). If unsupported, set `easy=no` with a `note` |
| conky | apt `conky-all`, `core=yes` | yes (core) |
| wine | apt `wine winetricks`, `i386=yes`, plus pinned upstream winetricks via override | no (pulled in by `xx-vara`) |
| gum | deb 2.0.2 `core=yes` | core |

- [ ] **Step 1: Failing tests:**
  - lint passes
  - every platform has an easy app (now including `sdr`, `messaging`, `email`, `fileshare`)
  - `cat_ids_where core yes` equals `conky gum`
  - no app id from the never-rehost list (`vara`, `winlink-express`, `varac`, `vb6`) has a `url` on our own domains
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS),** then smoke-install as in Task 11.
- [ ] **Step 5: Commit** with the message `feat(apps): comms, security, utilities, desktop catalog`.

### Task 13: Config templating for radio apps

**Files:** Create `lib/template.sh`, `config/templates/{fldigi_def.xml,flrig.prefs,js8call.ini,wsjtx.ini,pat.json,ardop.env,direwolf.conf}.tmpl`, `tests/unit/template.bats`

**Interfaces:**
- Produces:
  - `template_render <tmpl> <dest>`: replaces `{{VAR}}` from the environment, fails on any unset `{{VAR}}`, backs up an existing dest to `<dest>.xx-bak` once, and writes atomically.
  - `template_render_all`: renders every template whose app is installed (state `ok`), using the identity plus the active radio profile (`XX_RIG_MODEL XX_RIG_BAUD XX_CAT_DEV XX_PTT_METHOD XX_PTT_DEV XX_AUDIO_IN XX_AUDIO_OUT`).
- Destinations:
  - fldigi: `~/.fldigi/fldigi_def.xml`
  - flrig: `~/.flrig/<rig>.prefs`
  - JS8Call: `~/.config/JS8Call.ini`
  - WSJT-X: `~/.config/WSJT-X.ini`
  - Pat: `~/.config/pat/config.json`, with the Winlink password from `secret_get winlink`
  - Dire Wolf: `~/.config/direwolf/direwolf.conf`
  - ardop: the env file used by the mode units
- Merge rule: for `.ini` and `.json` destinations that already exist, only the managed keys are updated. Use `crudini`-style key replacement implemented in Bash for INI, and `jq` (apt) for JSON. The user's other settings are kept.

- [ ] **Step 1: Failing tests:**
  - Rendering with `XX_CALL=KD7ABC` puts `MyCall=KD7ABC` in js8call.ini.
  - An unset variable fails, and the message names it.
  - An existing JS8Call.ini with a user key `Font=Mono` keeps that key after the render.
  - Pat's JSON has `"mycall": "KD7ABC"` and `"locator": "CN87up"`.
  - The password appears only in Pat's config file, which has mode 600.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat(template): identity + radio config rendering`.

### Task 14: Radio setup — profiles, udev, groups, SDR, `xx-radio`, `xx-test`

**Files:** Create `lib/radio.sh`, `radios/{ft-891,ic-7300,ic-705,ic-9700,anytone,baofeng,other}.conf`, `radios/iface-{digirig,signalink,builtin,none}.conf`, `config/udev/{60-xx-digirig.rules,60-xx-radio.rules,60-xx-sdr.rules}`, `config/modprobe/xx-rtlsdr-blacklist.conf`, `cmd/radio.sh`, `cmd/test.sh`, `tests/unit/radio.bats`

**Interfaces:**
- Profile format: KEY=VALUE. Radio profiles have `NAME RIG_MODEL BAUD CAT=yes|no NOTE`. Interface profiles have `NAME PTT_METHOD=cat|rts|vox USB_MATCH AUDIO_MATCH NOTE`.
- Hamlib model numbers must be verified against `rigctl -l` from the installed Hamlib 4.7.2 and recorded in the profile with a comment.
- `radio_detect_devices`: lists USB serial devices (vendor:product, `/dev/serial/by-id`) and ALSA cards (`arecord -l`).
- `radio_apply <radio> <iface>` does the following:
  - installs the udev rules via `journal_file_install radio`
  - runs `journal_group_add radio dialout`, plus `audio` and `plugdev`
  - writes `~/.config/$XX_NAME/radio.conf`
  - calls `template_render_all`
  - says "log out and back in" if any group was newly added
- `radio_apply` refuses to write configs if the selected interface's device isn't detected. It prints which device is missing and how to plug or check it.
- If two audio cards match, `xx-radio` asks the user to pick one.
- `xx-radio`: pick a radio, pick an interface, show the profile `NOTE`s (Baofeng has no CAT; AnyTone uses qdmr), apply, then offer `xx-test`. `xx-radio --undo` runs `journal_undo radio`.
- `xx-test`:
  - Rigs with CAT: `rigctl -m … -r /dev/radio-cat f` reads the frequency, then a 1-second PTT key and unkey, after confirmation with an on-air warning.
  - Rigs with rts: key via `rigctl -p RTS -P /dev/digirig`.
  - VOX: plays a 1-second 1500 Hz tone with `speaker-test` or `paplay`.
  - In every case, record 3 seconds with `arecord` and report the RMS level as too low, OK, or too hot.
- SDR (in Easy Install via `sdrpp::configure`): installs the blacklist (`dvb_usb_rtl28xxu rtl2832 rtl2830`) and udev rules for RTL-SDR, HackRF, and Airspy, journaled under scope `radio`.

- [ ] **Step 1: Failing tests:**
  - Each profile loads and has the required keys.
  - With the Digirig absent (no fake `/dev/serial/by-id` entry), `radio_apply ft-891 digirig` fails with a message containing `Digirig` and writes no config.
  - With fake devices present, it installs udev rules and journals 3 groups.
  - Two fake ALSA cards trigger a choice prompt (the plain UI picks via stdin).
  - `--undo` restores the rules and removes the groups.
  - The Baofeng note text is shown.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat(radio): profiles, udev, groups, SDR, xx-radio, xx-test`.

### Task 15: `xx-vara` — guided VARA under Wine

**Files:** Create `cmd/vara.sh`, `tests/unit/vara.bats`. Adapt from AmRRON `AmRRON-Vara-setup.sh` (GPL-3.0; keep the attribution comment). Read the upstream script in full before adapting it.

**Interfaces:**
- `xx-vara [--hf|--fm] [--zip <path>] [--undo]`.
- Steps, all run as the normal user:
  1. Ensure the `wine` app is installed (runner).
  2. Prefix `~/.wine-vara`, `WINEARCH=win32`, `WINEDEBUG=-all`.
  3. Install `vb6run` and `sound=pulse` with the pinned winetricks. winetricks downloads the VB6 runtime from Microsoft itself; we don't host it.
  4. Ask for the user-downloaded zip, showing the official page `https://rosmodem.wordpress.com/` and the note that the Winlink download server blocks scripts.
  5. Unzip it to a temp dir and run the setup `.exe` silently (`/VERYSILENT /SUPPRESSMSGBOXES /DIR=C:\VARA`) under `WINEDLLOVERRIDES=winemenubuilder.exe=d`. If the silent install fails, fall back to an interactive run.
  6. Map the COM port with `wine reg add HKCU\Software\Wine\Ports /v COM1 /d /dev/radio-cat`.
  7. Set `UseTakeFocus=N`.
  8. Write a `.desktop` launcher.
  9. Record state `vara-hf`/`vara-fm` as `ok`.
- With no zip given, or on Esc, it records `user_skipped` and returns 0. The Easy Install flow calls `xx-vara` after the runner, and a skip is not a failure.
- `--undo` removes the prefix and launchers after confirmation.

- [ ] **Step 1: Failing tests,** with wine and winetricks stubbed:
  - An empty zip path gives `user_skipped`, exit 0.
  - A valid fixture zip runs winetricks with `vb6run sound=pulse`, then wine with `/VERYSILENT`, then the registry command containing `/dev/radio-cat`.
  - Running as root is refused.
  - Nothing in `cmd/vara.sh` contains `http` URLs pointing to VARA binaries. Grep for `VARA.*\.zip` URLs and expect none.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat(vara): guided VARA setup from user-supplied zip`.

### Task 16: `xx-mode` and `xx-grid`

**Files:** Create `lib/modes.sh`, `config/templates/systemd/{xx-rigctld,xx-ardop,xx-pat,xx-direwolf,xx-vara-hf,xx-vara-fm}.service.tmpl`, `cmd/mode.sh`, `cmd/grid.sh`, `tests/unit/mode.bats`

**Interfaces:**
- Modes are defined in `lib/modes.sh` as `MODE_UNITS[<mode>]="unit …"` and `MODE_APPS[<mode>]="gui-app …"`:
  - `winlink-ardop`: rigctld, ardop, pat
  - `winlink-vara`: rigctld, vara-hf, pat
  - `js8`: rigctld, and launch js8call
  - `fldigi`: flrig, and launch fldigi
  - `ft8`: rigctld, and launch wsjtx
  - `aprs`: direwolf, and launch yaac
  - `packet`: direwolf
- Units are rendered into `~/.config/systemd/user/` and managed with `systemctl --user`.
- `xx-mode <mode>` stops every unit from other modes and kills conflicting GUI apps (they hold the audio or serial device) after confirming, then starts this mode's units and apps. It writes the active mode to `$XX_STATE_DIR/mode`, which Conky reads.
- `xx-mode stop` and `xx-mode status`. An unknown mode lists the valid ones.
- `xx-grid`:
  - Reads a fix from gpsd (`gpspipe -w -n 10`, then the first TPV with lat/lon, parsed with `jq`).
  - Converts it to a 6-character grid.
  - Offers to save it via `id_save`. Within 30 seconds with no fix, it says "no GPS fix — go near a window" and exits 1.
- `grid_from_latlon <lat> <lon>`.

- [ ] **Step 1: Failing tests:**
  - `grid_from_latlon 47.6588 -117.4260` gives `DN17gp` (Spokane, worked out by hand: field D/N, square 1/7, subsquare g/p).
  - `grid_from_latlon 0 0` gives `JJ00aa`.
  - `xx-mode js8` while `winlink-ardop` is active issues `systemctl --user stop xx-ardop.service xx-pat.service` before starting the new units (stub log order).
  - An unknown mode exits 2 with the list.
  - A gpspipe stub with no TPV times out with the window message (set the timeout to 1 second in the test via `XX_GPS_TIMEOUT`).
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat: xx-mode stacks via systemd user units, xx-grid`.

### Task 17: Conky (core)

**Files:** Create `config/templates/conky.conf.tmpl`, `config/conky/xx-status.sh`, the `conky::configure` override in `apps.sh`, `tests/unit/conky.bats`

**Interfaces:**
- `conky::configure` does three things:
  - renders `~/.config/conky/$XX_NAME.conf`
  - installs an autostart entry at `~/.config/autostart/$XX_NAME-conky.desktop` with a 10-second delay
  - starts Conky if a display is present
- `xx-status.sh <field>` prints `call`, `grid`, `mode` (from the mode state file, or `idle`), `radio` (`connected` if `/dev/radio-cat` or `/dev/digirig` exists, else `not connected`), `ip`, or `battery`.
- Look: top-right, transparent background with an `own_window_argb_value` scrim so text stays readable on any wallpaper, monospace font, the brand accent for headings, and UTC and local clocks. The `own_window_type` must work on Cinnamon, MATE, and Xfce (use `desktop`, plus `own_window_hints undecorated,below,sticky,skip_taskbar,skip_pager`).

- [ ] **Step 1: Failing tests:**
  - The rendered conf contains the callsign line and calls `xx-status.sh mode`.
  - The autostart file exists with `X-GNOME-Autostart-Delay=10`.
  - `xx-status.sh radio` prints `not connected` with no devices.
  - With `XX_ON_BATTERY` unset and no battery present, `battery` prints `AC`.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat(conky): core status overlay`.

### Task 18: Hardening (opt-in, undoable)

**Files:** Create `lib/harden.sh`, `tests/unit/harden.bats`

**Interfaces:**
- `harden_menu` shows a multi-select of items, each with a plain-English explanation and the side-effect warning:
  - `ufw`: default deny incoming, allow outgoing. Allow rules: LocalSend 53317 tcp/udp, Pat web 8080 on loopback only, Reticulum AutoInterface UDP 29716 on the LAN, and an optional SSH rule asked separately.
  - `mac`: NetworkManager drop-in at `/etc/NetworkManager/conf.d/99-$XX_NAME-mac.conf` with `stable` as the default choice, `random` offered with the captive-portal warning, then restart NetworkManager.
  - `fail2ban`: enable the sshd jail, only if SSH is installed.
  - `opensnitch`: enable the daemon, with a warning about the pop-ups.
  - `lynis`: run `sudo lynis audit system --quick` and save the report path. This is read-only.
- Every change goes through `journal_*` under scope `harden`. `harden_undo` runs `journal_undo harden`.

- [ ] **Step 1: Failing tests:**
  - Selecting `ufw` issues the exact allow rules in the stub log, including `53317`.
  - `mac` writes a drop-in containing `wifi.cloned-mac-address=stable`.
  - `harden_undo` removes the drop-in and runs `ufw disable`.
  - Selecting nothing changes nothing.
  - Easy Install never calls `harden_*`: grep `lib/runner.sh` and `cmd/setup.sh` for `harden_` outside the menu handler.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat(harden): opt-in, journaled hardening`.

### Task 19: `xx-doctor`, `xx-log`, `xx-update`

**Files:** Create `cmd/doctor.sh`, `cmd/log.sh`, `cmd/update.sh`, `tests/unit/maint.bats`

**Interfaces:**
- `xx-doctor` prints a check per line (✓/✗ plus fix) and exits 1 if anything is ✗. Sections:
  - preflight (non-blocking re-use)
  - each installed app's `method_check`
  - group membership versus `radio.conf` (are the groups active in this session? if not, "log out and back in")
  - udev symlinks present
  - Conky running
  - active mode units healthy
  - the journal listing (`--journal`)
- `xx-log`: shows `latest.log` with `less -R`, or `--path` to print just the path. `--failures` shows only failed-app sections.
- `xx-update`:
  - `git fetch --tags`, then check out the newest tag matching `v*` (semver sort). Record the previous tag in `$XX_STATE_DIR/prev_tag`.
  - Re-exec the dispatcher, then run `run_install` for every installed id whose catalog `ver` differs from state.
  - Upgrade floats: `flatpak update --user -y`, and `sudo apt-get install --only-upgrade` for apt-repo packages.
  - `--rollback` checks out `prev_tag`. `--check` only reports.

- [ ] **Step 1: Failing tests,** using a local bare git repo fixture with tags v0.1.0 and v0.2.0:
  - Update moves from v0.1.0 to v0.2.0 and `prev_tag=v0.1.0`.
  - `--rollback` returns to v0.1.0.
  - Doctor flags a missing group with a "log out" fix.
  - Doctor exits 0 on a healthy stubbed system.
  - `xx-log --path` prints the symlink target.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat: xx-doctor, xx-log, xx-update with rollback`.

### Task 20: `xx-setup` menu, first-run flow, bootstrap

**Files:** Create `cmd/setup.sh`, `install.sh`, `tests/unit/setup.bats`

**Interfaces:**
- `xx-setup` flags: `--easy`, `--only <id,…>`, `--category <cat>`, `--remove <id,…>`, `--yes` (non-interactive: no prompts, VARA skipped), and `--force`.
- Flow:
  1. `preflight_run`.
  2. If `user.conf` is missing, run `id_prompt` (offering `xx-grid` if a u-blox device is detected via `lsusb` vendor `1546`).
  3. Install the core apps (gum first, so the UI upgrades from plain to gum).
  4. Show the main menu.
- Main menu items:
  - Easy Install (Recommended): all `easy=yes` plus core, then the `xx-vara` offer, then the `xx-radio` offer.
  - Pick categories: `ui_multi` over categories, each shown as `Name — description`. `CAT_DESC[<cat>]` lives at the top of `apps.sh`. Then a per-category app toggle with installed apps preselected.
  - Set up my radio
  - Harden this system
  - Status / Doctor
  - Update
  - Exit
- After a run, print the summary and the next step ("Next: run `xx-radio` to connect your radio").
- `install.sh`:
  - Refuses root, and checks the OS with the same logic as `os_is_supported` (copied inline, since lib isn't available yet; a test asserts the two copies stay in sync).
  - Installs `git` if missing.
  - Clones `https://github.com/<owner>/<repo>` (`XX_REPO_URL` placeholder defined at the top) into `~/.local/share/$XX_NAME`, and checks out the latest `v*` tag (`main` if no tags yet, with a warning).
  - Symlinks `~/.local/bin/${XX_PREFIX}-<cmd>` to `bin/dispatch` for each `cmd/*.sh`.
  - Ensures `~/.local/bin` is on PATH (appends to `~/.bashrc` once), then `exec`s `xx-setup`.
  - The whole file is wrapped in a `main` function called on the last line, so a truncated curl download never executes partially.

- [ ] **Step 1: Failing tests:**
  - `xx-setup --only js8call --yes` on the fixture catalog installs exactly hamlib, if it's a dep, then js8call.
  - `--easy --yes` selects every easy and core id and never calls `harden_`.
  - The first run without `user.conf` under `--yes` fails with "run `xx-user --edit` first or pass identity via `XX_CALL`/`XX_GRID`".
  - The `install.sh` OS check is identical in behavior to `os_is_supported` (same 6 codename cases).
  - `install.sh` ends with a `main "$@"` line.
  - The symlinks are created for every `cmd/*.sh`.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5: Commit** with the message `feat: xx-setup menu, first-run flow, one-line bootstrap`.

### Task 21: Maintainer tools, docs, and end-to-end verification

**Files:** Create `dev/new-app`, `dev/bump`, `dev/check-links`, `.github/workflows/links.yml`, `tests/integration/easy.bats`, `README.md`, `CONTRIBUTING.md`

**Interfaces:**
- `dev/new-app`:
  - Asks for the id, method, and fields (plain prompts).
  - Appends an `app` call before the `# === Overrides ===` marker in `apps.sh`.
  - For deb, appimage, tarball, and source, downloads the asset and fills in `sha256`.
  - Runs `cat_lint`.
- `dev/bump <id>|--all`:
  - For GitHub-hosted URLs, queries `api.github.com/repos/<o>/<r>/releases/latest`.
  - For w1hkj and whitemesa, parses the directory listing.
  - Rewrites `ver` and `sha256` in place.
  - Prints a diff.
  - `--all --report` only lists outdated apps.
- `dev/check-links`: does a HEAD/GET on every resolved URL and re-verifies the SHA256 for pinned assets. It exits non-zero listing the failures, and also runs `cat_lint` (which includes the every-platform rule).
- `links.yml`: runs weekly (cron) and on manual dispatch, runs `dev/check-links`, and opens an issue on failure.
- `tests/integration/easy.bats` (container, `linuxmintd/mint22.3-amd64` with sudo configured):
  - `XX_CALL=KD7ABC XX_GRID=CN87up xx-setup --easy --yes` exits 0, or 3 only for apps listed in `known-container-gaps.txt`.
  - A second identical run reports zero installs (all `↷`).
  - `xx-doctor` exits 0 apart from the hardware sections, which are skipped with `XX_NO_HARDWARE=1`.

- [ ] **Step 1: Failing tests** for `dev/new-app` and `dev/bump`, using a fake GitHub API fixture:
  - Bump rewrites `ver=2.3.1` to `ver=2.3.2` and updates `sha256`.
  - `new-app` with a deb produces a lint-clean row.
- [ ] **Step 2–4: Run (FAIL), implement, run (PASS).**
- [ ] **Step 5:** Run `tests/run.sh integration`. Expected: easy.bats passes. This is slow (emulated amd64 on Apple silicon), so run it in the background and report the timing.
- [ ] **Step 6:** Write the README for beginners: the one-line install, what Easy Install does, the table of the commands, and how to get help. Write CONTRIBUTING for Sawyer: every catalog field, how to add or bump an app, and the never-re-host rule.
- [ ] **Step 7:** Write a **hardware checklist** in `docs/hardware-test.md` for Sawyer's real Mint 22 machine with the Digirig and FT-891:
  - the bootstrap one-liner
  - Easy Install
  - `xx-radio` (FT-891 + Digirig)
  - `xx-test`
  - `xx-mode winlink-ardop` with a Pat telnet check, then an ARDOP RF connect to a gateway from `findardop`
  - JS8Call heartbeat
  - an fldigi QSO
  - `xx-vara` with a real zip

  This is the spec's success test and cannot be run in CI.
- [ ] **Step 8: Commit** with the message `feat(dev): new-app, bump, check-links; docs; e2e test`.
