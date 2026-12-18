# Linux Radio Setup — Design

> **Naming (2026-12-17):** the command is `amrron <subcommand>` (e.g. `amrron doctor`); read every `xx-<cmd>` below as `amrron <cmd>`; XX_NAME=amrron; installer checkout is ~/.local/share/amrron/src.

**Date:** 2026-12-17 · **Status:** Approved 2026-12-17 · **Working name:** TBD (placeholder command prefix `xx-`, defined in one place) · **License:** GPL-3.0 (Sawyer's decision)

## 1. Intent

A public, open-source, CLI-only setup tool that turns a fresh Linux Mint 22.x install into a working ham-radio / emergency-communications station. It is inspired by AmRRON's setup-scripts (gitlab.com/amrron/setup-scripts) and EmComm Tools OS Community (github.com/thetechprepper/emcomm-tools-os-community). Unlike ETC, it does not ship a custom OS image. It installs onto stock Mint.

**Who uses it:** the public, from first-time Linux beginners to experts.

**Success:** a beginner runs one command, picks Easy Install, sets up their radio, and by the end of the day can **send and receive Winlink email (Pat), JS8Call, and fldigi messages**.

**Why the existing `build.sh` is not the base:** it is a rough draft. It uses invented repo URLs, apt names that don't exist on Mint (e.g. `veracrypt`, `proton-mail`), and `|| true` everywhere, which hides every failure. Treat it only as a wish list. Its config backup and restore paths are still a useful reference for a later phase.

## 2. Phasing

| Phase | Scope |
|---|---|
| **1 (this design)** | Linux installer, menu, Easy Install, radio setup, `xx-` command suite, Conky, hardening step, maintainer tooling, CI |
| 2 | Android script over ADB: debloat list, Obtainium, ATAK + plugins, KML push, MeshCore, OsmAnd~, etc. (existing `Android/` folder holds assets) |
| 3 | Features for both: backup/restore, offline mirror ("download everything locally"), ISO builder, radio manuals library, PNW CHIRP base files, MeshCore flasher + firmware |

Phase 1 must not block phases 2–3. Keep download, cache, and logging code reusable, because the offline mirror will reuse the download/cache layer.

## 3. Goals / Non-goals / Anti-goals

**Goals**
- One-command bootstrap. Clean, modern terminal UI. Works for beginners. Gives experts per-app control.
- Foolproof. Safe to run more than once, resumable, loud and specific about failures, never silently broken.
- Easy for one person (Sawyer) to maintain: add, remove, or update apps, and change what Easy Install includes.

**Non-goals (Phase 1)**
- No GUI installer windows (zenity/yad).
- No custom ISO.
- No ARM / Raspberry Pi. Target is amd64 only.
- No Linux distros other than Mint 22.x. The script refuses to run elsewhere unless the user passes an explicit `--force` that comes with a warning.

**Anti-goals (failure even if it "works")**
- Silent failure: any `|| true`-style swallowing, or a summary that claims success for something broken.
- Redistributing software we aren't licensed to share (VARA, other shareware). The script points users to the official download and then installs or configures what they downloaded.
- Turning on network-altering security settings by default (firewall, MAC rotation, OpenSnitch) and breaking Winlink, VARA, LocalSend, etc. for beginners.
- Unverified downloads. Every remote binary or archive is pinned by version and checked by SHA256 before install.
- Leaving the system half-modified with no way back. Every system-file change is recorded and can be undone.

## 4. User experience

### 4.1 Bootstrap
```
curl -fsSL https://raw.githubusercontent.com/<owner>/<repo>/main/install.sh | bash
```
`install.sh` is small and readable. It does the following:
1. Checks it is running on Mint 22.x amd64 and not as root.
2. Installs `git` if missing.
3. Clones the repo to `~/.local/share/<name>`, or pulls if already present.
4. Links the `xx-` commands into `~/.local/bin`.
5. Launches `xx-setup`.

### 4.2 Preflight (every run)
Checks Mint version, internet reachability, free disk space (threshold set by the builder; full Easy Install will be several GB), and sudo access. It warns if the laptop is on battery. It prints each failed check in plain English with a fix.

### 4.3 First-run identity
Asks for callsign, grid square (offers USB GPS lookup if a u-blox device is detected), name, and optionally Winlink password. Answers are validated: callsign format, 4/6-char Maidenhead grid. They are stored in one user config file and are editable later with `xx-user`. Secrets are stored with `600` permissions, never logged, and never echoed.

### 4.4 Main menu (built with `gum`; plain `select`/`read` fallback if gum is unavailable)
- **Easy Install (Recommended)**: installs every app marked `EASY_INSTALL=yes`. That is nearly everything, minus a few specialist/expert tools.
- **Pick categories**: each category shows a one-line description. Selecting a category lets the user toggle individual apps.
- **Set up my radio** (§6)
- **Harden this system** (§7)
- **Status / Doctor**, **Update**, **Exit**

Starting categories (Sawyer can edit them in the catalog):
Digital Modes · Winlink & Email · Packet/APRS · SDR · Mesh & Off-Grid Networks · Radio Programming · Propagation · Secure Comms · Security & Privacy · Utilities · Desktop (Conky, Vicinae).

### 4.5 Install run
Shows live per-app progress: `[12/58] Installing JS8Call…`. It never stops at the first failure. It finishes with a summary table showing ✓ installed / ↷ already current / ✗ failed with a one-line plain-English reason and the exact retry command (`xx-setup --only js8call`), plus the log path.

## 5. Architecture

### 5.1 Repo layout (builder may refine)
```
install.sh            bootstrap (curl | bash target)
apps.sh               THE single app catalog + all per-app logic
lib/                  shared code: ui, log, download/verify, state, pkg methods, config templating, system-change journal
bin/xx-*              user commands
config/templates/     config templates for fldigi, flrig, js8call, wsjtx, pat, ardop, direwolf, conky…
radios/               radio + interface profiles (data, not code)
dev/                  maintainer tools: bump, check-links, new-app
tests/                bats tests + CI scripts
docs/                 README, CONTRIBUTING (how to add an app), specs
```

### 5.2 The catalog: `apps.sh` (one file, Sawyer's decision)
All apps live in one file.
- **Top: a single catalog table.** One row or record per app with: `id`, display name, category, description, `EASY_INSTALL` yes/no, method (`apt` | `deb` | `apt-repo` | `flatpak` | `appimage` | `source` | `script` | `manual`), version, URL (version-templated), SHA256, optional dependencies on other app ids. Most of Sawyer's edits happen here.
- **Below: per-app sections**, each under a clear `# === App Name ===` banner. A section exists only for an app that needs custom `install`, `configure`, `check` (is it installed and working?), or `remove` logic. Apps without a section use the generic handler for their method.
- The menu, Easy Install, `xx-doctor`, `xx-update`, and the dev tools all read from this file. Nothing else lists apps.

Install method preference, best first:
1. Mint/Ubuntu apt package, unless it is badly outdated versus upstream and the old version matters, as with JS8Call, WSJT-X, fldigi, Hamlib, and Direwolf.
2. Official vendor `.deb` or vendor apt repo.
3. Flathub (installed `--user` from flathub) or official AppImage.
4. Source build pinned to a release tag, with build deps listed.

### 5.3 State and safe re-runs
- Per-app state records the installed version and method in a state file, so re-runs skip apps that are current and resume after an interruption.
- Each app's `check` decides "installed and working." Re-running never breaks a working install.
- Downloads go to a cache directory and are verified by SHA256 before use. A bad checksum fails that app loudly. The cache later feeds the Phase 3 offline mirror.

### 5.4 Failure handling
- `set -Eeuo pipefail` globally. Each app's install runs in an isolated subshell, so one failure is caught, classified, and recorded while the run continues.
- Failure classes, each with a plain-English message: no network, download/404, checksum mismatch, apt lock held / dpkg interrupted (offer the fix), dependency missing, build failed, disk full, unsupported.
- Full logs go to a timestamped file. The screen shows only the summary and the last relevant lines on failure.
- Apt lock and interrupted-dpkg are detected up front, with a guided fix.

### 5.5 System-change journal and undo
Every change outside the user's home is recorded with enough information to reverse it: udev rules, group membership, sysctl/modprobe blacklists, firewall rules, NetworkManager settings, apt repos/keys. `xx-doctor` can show the journal. The hardening step and radio setup can undo their own changes.

## 6. Radio setup (`xx-radio`)

A guided step that runs after install and can be re-run any time.
- **Radio list:** Yaesu FT-891; common Icoms (IC-7300, IC-705, IC-9700, others as profiles allow); AnyTone; Baofeng/UV-series; "Other / manual."
- **Interface list:** Digirig, SignaLink, radio's built-in USB audio/CAT, none.
- Profiles are data files in `radios/`: rig model (Hamlib number), baud, PTT method (CAT / RTS-DTR on Digirig serial / VOX), audio device match.
- **Writes config into** fldigi, flrig/Hamlib rigctld, JS8Call, WSJT-X, Pat + ardopcf, and Direwolf, using the identity from §4.3.
- **udev rules** give stable names (e.g. `/dev/digirig`, `/dev/radio-cat`). The user is added to the `dialout`/`audio`/`plugdev` groups, and the script tells them a logout is required when it is.
- **SDR:** blacklists the DVB driver for RTL-SDR, and installs udev permissions for RTL-SDR, HackRF, and Airspy.
- **Test (`xx-test`):** brief PTT key and audio-level check, so the user knows it works before going on air.
- Notes it must tell users: Baofengs have no CAT. They key via Digirig serial PTT or SignaLink VOX. AnyTone's official CPS is Windows-only; qdmr covers many AnyTone models on Linux.

## 7. Hardening (`Harden this system`, opt-in, Sawyer agreed)

Easy Install installs the security apps but does not change system-wide security settings. A separate step explains each change, applies only what the user picks, journals it, and can undo it: UFW (with rules that keep Winlink/VARA/LocalSend/Reticulum working), MAC address randomization via NetworkManager, fail2ban, OpenSnitch daemon, Lynis audit run.

## 8. Desktop

**Conky is core.** It is always installed and enabled with autostart, and is not optional. It shows callsign, grid, UTC and local time, active `xx-mode`, radio/Digirig connected, battery, and IP. Vicinae is an app in the Desktop category.

## 9. User command suite (`xx-` prefix)
| Command | Does |
|---|---|
| `xx-setup` | Open menu; flags for experts: `--easy`, `--only <ids>`, `--category <c>`, `--remove <ids>`, `--yes` (non-interactive) |
| `xx-user` | Show or change callsign, grid, and name, then re-template all app configs |
| `xx-radio` | Radio and interface setup (§6) |
| `xx-mode <mode>` | Start a full stack and stop whatever conflicts with it (e.g. `winlink-ardop`, `winlink-vara`, `js8`, `fldigi`, `aprs`, `packet`); `xx-mode stop` |
| `xx-grid` | Grid square from u-blox GPS via gpsd |
| `xx-test` | PTT and audio check |
| `xx-doctor` | Health check: devices, groups, versions, broken installs, journal; prints fixes |
| `xx-update` | Self-update (git pull) and upgrade installed apps to catalog versions |
| `xx-log` | Show last run's log |
| `xx-vara` | Guided VARA HF/FM setup under Wine from a user-supplied zip |

## 10. Maintainer tooling (Sawyer's ask: easy to change what's included, add apps, update apps)
- **Change Easy Install contents:** flip `EASY_INSTALL` on the app's catalog row.
- **Add an app:** `dev/new-app` scaffolds a catalog row (and optional section) in `apps.sh`. CONTRIBUTING.md documents the fields.
- **Update an app:** `dev/bump <id>` finds the latest upstream release, downloads it, computes SHA256, and rewrites the row for review. `dev/bump --all` reports what's outdated.
- **Link health:** `dev/check-links` checks every catalog URL and checksum.
- **CI (GitHub Actions):** ShellCheck, bats unit tests, weekly link check, and an install test of the catalog on a clean Ubuntu 24.04 / Mint 22 container or VM. GUI apps are verified by their `check`, not launched.

## 11. App inventory

`docs/specs/app-sources.md` is the source list for the catalog. It covers 66 apps, with official source, recommended method, version, and red flags, checked live on 2026-12-17. The catalog starts from it.

**Key findings that shape the build:**
- **Ubuntu's own copies are badly out of date** for fldigi, flrig, flamp, Hamlib, WSJT-X, JS8Call, Pat, Dire Wolf, qdmr, OpenSnitch, Lynis, and CHIRP. Use the vendor's `.deb`, AppImage, or a pinned source build instead.
- **Source builds** go to `/opt/<app>-<version>` and are linked into `/usr/local` with `stow`, following ETC's layout. This keeps versions side by side and removal clean.
- **Python apps** (Reticulum, NomadNet, CommStat, CommStatOne, flmsgviewer) go in pipx/venvs, because Mint 22 blocks system pip.
- **32-bit support (i386)** is turned on only when it's needed: for Wine/VARA, and for QtTermTCP, whose official binary is 32-bit.
- **Wireshark** has a setup question that blocks unattended installs, so the answer is pre-filled. **OpenSnitch's** pop-up prompts are disruptive, so its daemon is only enabled in Hardening.
- **SDR++** only has rolling nightly builds. It is the one `deb` exception to version pinning: its version floats, but its checksum is recorded at install.
- **Thunderbird** comes from Mint's own repo, because Ubuntu's version is a snap stub.

**Never re-hosted, so the user downloads these and the script installs them:** VARA HF/FM (its download server also blocks scripts), Winlink Express, VarAC, the VB6 runtime, PFTE, and AmRRON Forms/CommStat (no stated license). The two reference projects re-host some of these. We don't.

**VARA under Wine:** follows the ETC/AmRRON approach. A 32-bit Wine prefix, winetricks `vb6run` plus sound, then the installer, then a registry entry that maps the COM port to the radio's stable `/dev` name, then the focus-stealing fix, all run as the normal user and never as root. The script asks for the path to the VARA zip the user downloaded.

**Easy Install covers every communication platform (Sawyer's rule).** Each platform has at least one working Easy Install app, so a beginner can talk on any of them:
| Platform | Easy Install app(s) |
|---|---|
| HF keyboard/digital | fldigi suite, JS8Call (+ CommStat), WSJT-X |
| HF data chat | Data2G + Ragtime (beta, Claude's call to include so this platform isn't empty; failures don't block the run) |
| Winlink email | Pat + ARDOP (+ findardop), guided VARA step, ARIM/gARIM, vARIM if VARA was installed |
| Packet / APRS | Dire Wolf, YAAC |
| Mesh / off-grid | Reticulum, NomadNet, MeshChatX |
| Secure messaging (internet) | Signal, Session, SimpleX, ADAMANT |
| Email | Thunderbird, Proton Mail, Tuta, nmail, black.com bookmark |
| Local file share | LocalSend |
| Receive / SDR | SDR++ |

`dev/check-links` CI also confirms that every platform still has an Easy Install app.

**Specialist (EASY_INSTALL=no):** Modem 73 (no noble build), Mercury, CommStatOne (inactive since 2023), JS8Call Improved. Each extends a platform that Easy Install already covers. Rayhunter, HackRF, PortaPack, and KrakenSDR move to Phase 3.

**Unverified, to check during build:** whether Vicinae works on X11/Cinnamon, the latest CHIRP build date, and YAAC's license.

## 12. Calls made during design review (Claude's, Sawyer to check)
- **Trust model per install method** (how "pinned + SHA256" applies):
  - `deb`, `appimage`, `source` tarball, standalone downloads: pinned version + SHA256, no exceptions.
  - `apt` (Ubuntu/Mint repos): trusted via apt's own signatures.
  - `apt-repo` (vendor repos, e.g. Signal): vendor signing key pinned by fingerprint in the catalog. Version floats with the repo.
  - `flatpak`: trusted via Flathub signatures. Version floats.
  - Vendor `curl | bash` installers are never piped. The script is downloaded, pinned + SHA256'd, then run.
  - Wine/winetricks: winetricks pinned by version + SHA256.

  The state file records "floating" for apt-repo/flatpak, and `xx-update` upgrades those through their own tools.
- **Update channel:** users follow tagged releases, not `main`. `install.sh` checks out the latest release tag, `xx-update` moves to the newest tag, and `xx-update --rollback` returns to the previous one. CI runs on every PR to `main`, and tags are cut only from green `main`.
- **Desktop:** Mint **Cinnamon on X11** is the supported, CI-tested target. MATE and Xfce are best-effort, with Conky config written to work on all three. Wayland is out of scope for Phase 1, and preflight warns if the session is Wayland.

- **JS8Call:** use the original `js8call/js8call` 2.3.1 `.deb`, not the "Improved" 3.x fork. CommStat reads JS8Call's files, and its compatibility with 3.x isn't proven. The fork can be offered as a specialist option.
- **MeshChat:** MeshChatX only (Sawyer: the original MeshChat is outdated). It is in Easy Install, as the vendor `.deb`. The original MeshChat is not offered.
- **Winlink on day one (Sawyer pointed to AmRRON's VARA script):** Easy Install sets up Pat with ARDOP, which needs no user download. It then runs a guided VARA step adapted from AmRRON's `AmRRON-Vara-setup.sh` (GPL-3.0). That step asks for the VARA zip the user downloaded from the official site. Skipping it is allowed and doesn't count as a failure. It can be re-run any time with `xx-vara`. Unlike AmRRON, the VB6 runtime and VARA are never re-hosted.
- **Bookmarks:** black.com is installed as a browser bookmark (Sawyer confirmed).
- **Reusing reference code:** AmRRON's scripts are GPL-3.0. ETC's code is Apache-2.0, but its logos and images are restricted, so none of them are copied.

## 13. Left to the builder
Exact gum version and fallback mechanics; state-file format; disk-space threshold; bats layout; CI runner specifics; Conky visual design (must look clean, not default); exact catalog record syntax, as long as it stays one file and is readable for a non-expert maintainer.
