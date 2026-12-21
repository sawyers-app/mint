# Maintaining rngr

This is the maintainer's guide: how the pieces fit, how to add or update an app,
how to change what Easy Install includes, and the rules every change must follow.
(For using the installer, see `README.md`.)

## Layout

| Path | What lives there |
|---|---|
| `apps.sh` | **The catalog.** One `app ...` row per program, plus per-app override functions below the `# === Overrides ===` marker. Data, not logic. |
| `lib/` | The engine (sourced, never run): `catalog.sh` (rows, lint), `methods.sh` (how each install method works), `download.sh` (verified downloads), `runner.sh` (install loop, summary), `journal.sh` (undo), `radio.sh`, `modes.sh`, `template.sh`, `harden.sh`, ... |
| `cmd/*.sh` | One file per `rngr <command>`. Line 2 is `# summary: ...`, which feeds `rngr help` and the README command table. |
| `bin/dispatch` | The single launcher (`~/.local/bin/rngr` points here). |
| `install.sh` | The one-line bootstrap. |
| `assets/icons/` | Menu icons for the entries the installer writes itself (AmRRON's images, GPL-3.0), each listed with its SHA-256 in `SOURCE.md`. Named by an app's `icon` field. |
| `config/`, `radios/` | App config templates, udev rules, systemd units, radio and interface profiles. |
| `addons/<name>/` | Optional parts kept in this checkout (today: `opentak`, OpenTAK Server): `catalog.sh` (its rows and overrides, loaded after `apps.sh`), `cmd/`, `templates/`, `requirements/`, `tests/`. Only the add-ons listed in `XX_ADDONS` (`lib/addons.sh`) load; see that file for the hooks. |
| `dev/` | Maintainer tools (below). Not installed for users. |
| `tests/` | `unit/` (bats), `integration/` (real installs in a container), `stubs/` (fake `sudo`, `apt-get`, `curl`...), `fixtures/`. |
| `docs/hardware-test.md` | The by-hand checklist for real radio hardware. |
| `docs/specs/app-sources.md` | Where each app in the catalog comes from: its official source, version and any red flags, checked live when written. |

Brand lives only in `lib/brand.sh` (`XX_NAME`, `XX_PREFIX`); every path and command
name derives from it.

## Supported desktops

Linux Mint **Cinnamon on X11** is the supported target. MATE and Xfce are best
effort (the Conky panel is written to work on all three). Wayland is not supported:
preflight warns when the session is Wayland.

## The catalog: every field

A row looks like this (the `# source:` line above it is mandatory: say where the
information came from):

```bash
# source: https://github.com/js8call/js8call/releases/tag/v2.3.1
app js8call \
  name="JS8Call" cat=digital platform=hf-digital easy=yes \
  method=deb ver=2.3.1 pkg=js8call bin=js8call \
  url="https://github.com/js8call/js8call/releases/download/v{ver}/js8call_{ver}_amd64.deb" \
  sha256=<64 hex characters> \
  desc="Keyboard-to-keyboard messaging over HF that works in weak signals."
```

Quote any value with spaces: `field="a value"`. Unknown fields and duplicate ids
make the catalog refuse to load. The same list, with the same wording, is at the top
of `apps.sh`.

| Field | Meaning |
|---|---|
| `name` | Name shown to users. **Required.** |
| `cat` | Menu group: `digital winlink packet sdr mesh programming propagation comms email security utilities desktop`. Each needs a `catdesc` line. **Required.** |
| `platform` | Kind of station, used by Easy Install: `hf-digital hf-data winlink packet mesh messaging email fileshare sdr`, or `none` for helper apps that are only a dependency. **Required.** |
| `easy` | `yes` = included in Easy Install; `no` = only on request. **Required.** |
| `method` | How it installs (list below). **Required.** |
| `desc` | One plain-English sentence for beginners. **Required.** |
| `deps` | Other app ids that must be installed first (space-separated). |
| `hidden` | `yes` = a helper the user never needs to see: left out of the setup menus and of the installed / current lines of the results (a failure is still shown). It is still installed as a dependency or by the command that needs it. |
| `bin` | Main program name; used to tell whether it is installed. |
| `pkg` | apt / pipx / flatpak package name(s). For a `.deb`, the package name dpkg knows it by (set it on every deb row). |
| `ver` | The pinned version. `{ver}` inside `url` and `build` is replaced by it. Needed for deb, appimage, tarball, source, pipx. Must be letters, digits and `. _ + ~ -` only. |
| `url` | Download address. `https://` only. Write `{ver}` where the version appears, so `dev/bump` can update it. |
| `sha256` | 64-hex checksum of the real download (never copied from a web page). `float` only with `allow_float=yes`. |
| `allow_float` | `yes` permits `sha256=float`. Used by exactly one app (SDR++ nightly). |
| `build` | Source apps: commands that build into `$PREFIX` using `$DESTDIR` (single-quoted in the file so the variables reach the build shell). |
| `build_deps` | apt packages needed only to build a source app. |
| `stow_only` | Source apps: link only these top-level folders (e.g. `bin`) into `/usr/local`; the rest stays private in `/opt/<id>-<ver>`. Hamlib uses `bin` so apps that need the system's own libhamlib keep it. |
| `i386` | `yes` = a 32-bit program; the installer first enables i386 packages. |
| `core` | `yes` = always installed, never optional (Conky, gum). |
| `note` | Extra advice shown beside the app. |
| `key_url`, `key_fpr`, `sources` | `apt-repo` only: the signing key's address, its full 40-character fingerprint, and the `.sources` text (use `\n` for line breaks). |
| `menu` | Which Ranger menu category the app goes in, when it should not follow `cat`: `digital winlink packet rig sdr mesh programming propagation maps comms email security utilities`. The app's menu entry is found by `<id>.desktop`, the Flatpak id, the `bin`, the deb's own files, or (jpackage `.deb`s like PFTE) `<pkg>-*.desktop`. |
| `icon` | Menu icon for an entry the installer writes itself (AppImages, Python/Java apps, Mercury, QtTermTCP...): a PNG in `assets/icons` (square, a standard size such as 64 or 256; installed as `rngr-<id>` in your icon theme) or a stock icon name that Linux Mint's Mint-Y theme has, such as `network-wireless`. Apps whose own package brings a menu entry and icon do not need it. |

Methods: `apt` (Mint's own package list), `deb`, `appimage`, `tarball` (ready-made
`.tar.gz`), `source` (source `.tar.gz` built here), `pipx` (PyPI, in its own folder),
`apt-repo` (the author's apt repository, key pinned), `flatpak` (Flathub, `--user`),
`bookmark` (a browser bookmark), `config` (no generic install: an override does the work).

**Overrides.** When a program needs special steps, define `<id>::install`,
`<id>::check` (return 0 when installed), `<id>::remove` and optionally
`<id>::configure` below the `# === Overrides ===` marker. The name must be a real app
id; the lint checks. Overrides that download anything must still pin it by SHA-256
(or a git commit) and must never pipe a download into a shell.

**Vicinae settings template.** Put `*.json` / `*.jsonc` files in `config/vicinae/`.
They are imported into the user's Vicinae settings through Vicinae's `imports` list. An
existing settings.json is never edited; the user is told the line to add.

## Add an app

```bash
dev/new-app
```

It asks (plain prompts) for the id, name, menu group, station kind, easy yes/no,
method, a one-line description, the official page, and the fields the method needs.
For deb, appimage, tarball and source apps it **downloads the file and
fills in `sha256` from the real download** (the file is only hashed, never run), then
inserts the row above the Overrides marker and runs the catalog lint. If anything
fails, `apps.sh` is left untouched. Then:

1. If the method is `config`, or the app needs extra steps, write its `::install` /
   `::check` overrides by hand.
2. `tests/run.sh lint` and `tests/run.sh unit`.
3. `tests/run.sh smoke <id>` really installs it in the container (real network,
   real apt). Add the app to `tests/integration/known-container-gaps.txt` with the
   reason if it installs but cannot be run there (no display, no sound card).
4. If it is `easy=yes`: `dev/gen-readme-easy --write` so the README lists it.

## Update an app

```bash
dev/bump <id>              # one app: newest release, new ver and sha256, shows the diff
dev/bump --all --report    # list what is outdated; changes nothing
dev/bump --all             # bump everything it can
```

`dev/bump` looks up the newest release (GitHub apps through the "latest release"
API; `GITHUB_TOKEN` is used if set, to avoid rate limits, and never printed;
w1hkj.org and whitemesa.net apps through their web folder listing), downloads
the new file to compute its SHA-256, and rewrites **only `ver` and `sha256`**
(`url` keeps its `{ver}`). It refuses to change anything if the download fails or the
result does not pass the lint. It skips, and says why, anything it cannot follow
(fixed addresses like SDR++ nightly, PyPI apps, gists, `.git` addresses): bump those
by hand, with a real checksum.

After a bump: read the diff, then `tests/run.sh unit`, then `tests/run.sh smoke <id>`.
Check by hand when the tool prints a note: overrides that pin extra files (VeraCrypt's
`_VERACRYPT_SIG_SHA`, OpenSnitch's second package) and build lines that mention the old version (fldigi
and flrig point at `/opt/hamlib-<ver>`: a Hamlib bump must update them too).
Pre-releases are not offered (GitHub's "latest" skips them): pin those by hand.

MeshCore firmware is not in apps.sh: `config/meshcore/firmware.tsv` lists one file per
board and role, made by `dev/bump-meshcore [version]` (default: the newest
`companion-v<ver>` release; `repeater-v<ver>` must exist too). It pins GitHub's own sha256
digest of each asset, skips room servers, takes the nRF52 eraser for each board from the
web flasher's `config.json` (pinned from meshcore-dev/nRF52-Flash-Format when it is there;
otherwise from `https://flasher.meshcore.io/firmware/`, MeshCore's own site, downloaded once,
checked to be an nRF52840 UF2 (magic and family ID) and hashed), and prints the diff. Never edit the list by hand: a row whose URL is
not a meshcore-dev GitHub release download (or, for an `erase` row only, a `.uf2` under
`https://flasher.meshcore.io/firmware/`) with a 64-hex sha256 makes `rngr meshcore` refuse
the whole list.

## Change what Easy Install installs

Easy Install is simply **every app with `easy=yes`**. Edit that one word on the row
(`easy=yes` / `easy=no`), then:

```bash
dev/gen-readme-easy --write     # refresh the README list
tests/run.sh unit               # lint rule: every platform keeps at least one easy app
```

Rules: every `platform` value (all except `none`) must keep at least one `easy=yes`
app. Easy Install may install the UFW package but never enables or configures it;
fail2ban and OpenSnitch stay `easy=no` and switched off. Users opt in with
`rngr harden` (or `rngr setup` -> Harden this system).
Conky is `core`: always installed and autostarted.

## Keeping links alive

```bash
dev/check-links            # full: every address answers; pinned files are downloaded and re-hashed
dev/check-links --quick    # addresses only
```

It also runs the catalog lint and checks that the generated parts of `README.md`
(Easy Install list, command table) are current. `.github/workflows/links.yml` runs
it every week (and on demand) on Ubuntu 24.04 and opens or updates **one** issue
when something fails. Fix with `dev/bump <id>`, or by hand if the author moved the file.

## The trust model (what every download is checked against)

| Method | What makes it trusted |
|---|---|
| `deb`, `appimage`, `tarball`, `source` | Pinned `ver` + `sha256`, computed by us from the real download. A changed file fails the install (class `checksum`) and is deleted. |
| `apt` | Linux Mint / Ubuntu's own signed archive. |
| `apt-repo` | The author's repository; its signing key is pinned by full **fingerprint** (`key_fpr`) and checked before it is trusted. The version floats (apt keeps it current). |
| `flatpak` | Flathub, `--user`. The version floats. |
| `pipx` | Pinned version from PyPI; hash-locked requirements where we ship a lock file (`requirements/`, built with `dev/lock-requirements`). |
| Float exceptions | `sha256=float` is allowed on a catalog row only for **SDR++ nightly** (it is rebuilt daily); the hash we computed is recorded in state. Two overrides also fetch one small file with a float hash because something else vouches for it: Proton's version list (the `.deb` is then checked against Proton's own SHA-512) and VeraCrypt's public key (checked against the pinned fingerprint before it verifies the `.deb`'s signature; the signature file itself is pinned by SHA-256 in `apps.sh`). |
| ProtonMail: trust on origin | There is no fixed checksum to pin: the override reads Proton's own version list over https, downloads the stable `.deb` and checks Proton's published SHA-512. The trust is in Proton's https origin, which is as strong as their own download page. This is a deliberate, documented exception. |
| Mercury's window: Go modules | Mercury's source tarball is pinned by SHA-256, but building its window (`make fyne-ui`) downloads the Go 1.26.9 toolchain and the Fyne libraries. Those are not pinned in this repo: they are checked by Go itself against Mercury's own `go.sum` and Go's public checksum database (sum.golang.org), which works like a hash lock. The build sets `GOFLAGS="-modcacherw -mod=readonly"` and `GOSUMDB=sum.golang.org` with `GONOSUMDB`, `GONOSUMCHECK`, `GOPRIVATE` and `GOINSECURE` empty, so a module missing from `go.sum` (or one that fails the checksum database) stops the build. This is a deliberate, documented exception. |

Always: https only (plain http and non-https redirects are refused), never pipe a
download into a shell, never run a downloaded file before its checksum matches, and
every system change outside `$HOME` goes through the `journal_*` helpers so
`rngr` can undo it. Source builds are staged as the normal user, copied to
`/opt/<id>-<ver>` and linked into `/usr/local` with `stow`. Python apps use pipx or
a venv under `~/.local/share/rngr/venvs/<id>`.

## Never re-host

Do **not** host, mirror, or commit any of these, ever. The installer links to the
author and has the user download the file themselves (the `rngr vara` prompt):

- VARA HF / VARA FM (and the VB6 runtime that goes with it)
- Winlink Express
- VarAC
- PFTE (Paranoia File and Text Encryption; downloaded from Paranoia Works' own site)
- AmRRON Forms and CommStat (downloaded from AmRRON's / the author's own site)
- ETC logos and images (never copied)
- AmRRONNet's network name and passphrase: asked at run time (`rngr user
  --set-amrronnet`) and kept only in the user's secrets file. A test (apps-p11.bats)
  compares the sha256 of words in the code, config, docs and tests against them, so
  never write them anywhere, not even in a test.

Code adapted from AmRRON (GPL-3.0) keeps its attribution comment. The project is
GPL-3.0.

## The station rule: rigctld owns the CAT port

On a radio with CAT control (or RTS keying), the serial port `/dev/radio-cat` has
**one owner: `rigctld`**, started by the mode, listening on `127.0.0.1:4532`.
WSJT-X, JS8Call and fldigi connect as Hamlib "NET rigctl" (model 2) at
`127.0.0.1:4532`; Pat keys ARDOP and VARA through it; Dire Wolf keys with
`PTT RIG 2 localhost:4532`; flrig is not used by modes. ardopcf has no network CAT
option (1.0.4.1.3), so it keys through `rngr-ardop-cat`: socat makes a pseudo serial
port (`$XDG_RUNTIME_DIR/rngr-ardop-cat`) and forwards ardopcf's `T 1`/`T 0` key
strings to rigctld, discarding the replies; ardopcf's `-c` points at that pseudo port,
never at the radio, and Pat's `ardop.ptt_ctrl` is always false. Two programs opening
one serial port breaks keying, so **never write a template or a mode that opens the CAT
device directly.** With VOX keying and no CAT cable there is no rigctld at all. The check on real
hardware is `fuser /dev/radio-cat` (`docs/hardware-test.md`).

## Running the tests

Tests run in a container; Docker must be running. Never run the project's own code with the host's
bash on macOS (3.2).

```bash
tests/run.sh lint                # ShellCheck + "no || true without # allow-fail: reason"
tests/run.sh unit                # bats unit tests with stubbed sudo/apt/curl (native + parallel; --mint for the Mint image): run before every commit
tests/run.sh smoke <id>...       # REALLY install those apps in the container (network + sudo): after adding/bumping an app
tests/run.sh integration         # end to end: `rngr setup --easy --yes` for real, twice; then doctor. Slow (hours when emulated): run it in the background
```

- `lint` and `unit` default to a fast native-architecture `ubuntu:24.04` image (the same
  package versions as Mint 22, no emulation) with bats running in parallel: about 15
  seconds on an Apple-silicon Mac. `tests/run.sh unit --mint` (or `--image <tag>`) runs the
  unit tests in the amd64 Mint image instead: slow when emulated, so use it as the
  full-fidelity check before a release. `smoke` and `integration` always use the amd64 Mint
  image. Tests must keep to `BATS_TEST_TMPDIR` so they stay parallel-safe.
- `tests/integration/easy.bats` accepts exit code 3 from Easy Install **only** when
  every failed app is listed in `tests/integration/known-container-gaps.txt`
  (`<id> | <reason>`). Only list an app for a genuine container reason; a real bug
  must be fixed, not listed.
- If you change `tests/Dockerfile`, run `docker rmi rngr-unit:noble rngr-test:mint22.3` so the images rebuild.
- Test the maintainer tools with `tests/unit/dev.bats` (a fake web serves the
  GitHub API and downloads from local files, so no real network is used).
- Hardware (radio, sound card, Wine/VARA, desktop): `docs/hardware-test.md`.

Code rules checked by lint/tests: `set -Eeuo pipefail` in every entry point; no
`|| true` without `# allow-fail: <reason>`; no swallowed errors in `lib/`, `apps.sh`,
`bin/`, `cmd/`, `dev/`, `addons/`; every user-facing error is plain English and says how to fix
or retry it; failure classes are exactly `network download checksum apt_lock
dpkg_interrupted dependency build disk_full unsupported user_skipped unknown`.

## Release checklist

1. `tests/run.sh lint && tests/run.sh unit && tests/run.sh integration`.
2. `dev/check-links` (full) and `dev/bump --all --report`. `dev/bump-meshcore` (newest
   MeshCore release; it prints the diff of `config/meshcore/firmware.tsv`), then commit
   the list.
3. `docs/hardware-test.md` on a real Mint 22 machine.
4. If the project moves, update the address in `install.sh` (`_INSTALL_REPO_URL`) and
   the README's install line.
5. AmRRON's PGP keys (`config/pgp-keys/`, fingerprints in apps.sh): when AmRRON renews
   one (Western Actual expires 2027-06-18), replace the file and its pinned fingerprint.
6. Set `XX_VERSION` in `lib/brand.sh` to the tag without the `v` (`26.12.20`). `rngr --version` and
   `rngr update` read the git tag itself, but the banner at the top of every menu and the
   backup header print this value, so it must not still say `0.1.0-dev`. Commit it.
7. In `CHANGELOG.md`, move what is under `## Unreleased` to a new heading for the tag (`## v26.12.18 - 2026-12-18`) and leave an empty `## Unreleased` above it.
8. Tag the release (from the commit that has steps 6 and 7) with today's date, year first: vYY.M.D (e.g. v26.12.18); a second
   release the same day adds .2, .3 … (`v26.12.18.2`; `v26.12.18` counts as .1). No
   leading zeros (`v27.1.3`, not `v27.01.03`). `install.sh` and `rngr update` use the
   newest such tag (`sort -V`: v26.12.18 < v26.12.18.2 < v27.1.3). Users are told within a
   week: the weekly check (`rngr-update-check.timer`, `lib/updatecheck.sh`) sees the new
   tag and shows a desktop notice, a Conky row and a line before commands. Other tags
   (`v27.1.3-rc1`, `v26.12`) are never offered.
9. Push the tag (`git push origin <tag>`). Then check from a clean account that the
   install line prints `Using version <tag>.` and that `rngr --version` shows the tag.
