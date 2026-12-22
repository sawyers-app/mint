# Ranger: a ham-radio station installer for Linux Mint

Ranger (the command is `rngr`) turns a fresh **Linux Mint 22** computer into a working ham-radio and
emergency-communications station. It installs the programs hams actually use
(FT8, JS8Call, fldigi, Winlink, packet radio, mesh networking, secure messaging
and more), sets them up with your callsign and grid square, and helps you hook up
your radio. Every change it makes to your system is written down so it can be undone.

It is made for everyone: if you have never typed a command, the menus walk you
through it. If you already know your way around, every step also has a plain
command-line form.

> **Status:** early release. Linux Mint 22.x on a 64-bit Intel/AMD computer only
> (not Raspberry Pi / ARM yet). The radio profiles were written from the radios'
> manuals and Hamlib's data and are still being checked on real hardware (a profile
> says `TESTED=no` until someone reports that it works, and `rngr radio` tells you). Reports are
> welcome: use the **Radio test report** form (see Getting help).

## Install

What the one line below does: it makes sure `git` is installed, downloads this
project into `~/.local/share/rngr/src`, adds one command, `rngr`, to
`~/.local/bin`, and starts `rngr setup`. Run it again any time to update. It never
needs to be run as root; it asks for your password only when a step needs it.
The first time, `rngr setup` offers to bring Linux Mint up to date before it
installs anything (recommended; it uses Mint's own updater, or run it any time with
`rngr setup --upgrade`). While it works, one live progress line shows what is
happening. If the update needs a restart, setup asks at the very end, after your apps
are installed, so you can restart right there.

Want to read the script first? Good idea: open the address in the command in your
browser before you run it.

Open a terminal (press `Ctrl+Alt+T`) and paste this one line:

```bash
curl -fsSL https://raw.githubusercontent.com/sawyers-app/ranger/main/install.sh | bash
```

## Easy Install

The setup menu's first choice, **Easy Install**, installs the recommended apps for
every kind of station in one go. You can also start it directly:

```bash
rngr setup --easy
```

It first asks for your callsign, your grid square (your spot on the ham-radio map,
like `CN87`) and your name once, and puts them into every app's settings (and, if you
want, your Winlink password and AmRRONNet details; Enter skips each). No callsign
yet, or don't know your grid square? Leave them blank: the apps are set up to listen
only, and you add them later with `rngr user --edit` (or `rngr grid`). Then it
installs the apps below, one at a time, with a progress line for each. If one
app fails, the rest still install, and the summary at the end tells you exactly how
to retry it.

Easy Install **never** changes your firewall, fail2ban or OpenSnitch settings.
Those are optional: in `rngr setup`, Pick categories > Security is one choice that asks
once, then turns on the firewall, Wi-Fi address privacy, SSH login protection and a
Lynis security check (`rngr harden --undo` puts it all back). `rngr harden` stays
for fine-tuning (key-only SSH, OpenSnitch, random Wi-Fi addresses). The status
overlay (Conky) is always installed and started with your desktop.

<!-- easy-install:start -->
<!-- Generated from apps.sh by dev/gen-readme-easy. Do not edit between these markers. -->

**Digital modes**

- fldigi: Multimode soundcard modem: PSK31, RTTY, Olivia, MFSK and more. Also installs flarq for file transfer.
- flrig: Controls your radio's frequency, mode and power from the computer, and works with fldigi.
- flwrap: Wraps a file with a checksum so it can be sent over fldigi and checked on arrival.
- flmsg: Fill in standard message forms (ICS-213, radiograms and more) and send them with fldigi.
- flamp: Send one file to many stations at once, with automatic repeats for the pieces they miss.
- AmRRON Forms: AmRRON's STATREP, SITREP and SPOTREP report forms for flmsg.
- AmRRON reference library: Firefox toolbar bookmarks (in the "Ranger" folder) to AmRRON's forms, white papers, net schedule, AmCON level and a grid-square map.
- FLMsg Viewer: Browse, tag and search the flmsg messages and forms you have received.
- JS8Call: Keyboard-to-keyboard messaging over HF that works in weak signals.
- CommStat: Map and log of STATREP and message traffic heard through JS8Call.
- WSJT-X: FT8, FT4 and WSPR: weak-signal contacts that work when almost nothing else does.
- Data2G: HF data modem for sending files and messages between stations.
- Ragtime: Chat and file-transfer program that runs over Data2G.

**Winlink (email over radio)**

- Pat: Winlink email client you use from a web page or the terminal.
- ardopcf: ARDOP modem (TNC): the sound-card modem Pat uses for Winlink over HF.
- findardop: Finds nearby ARDOP Winlink gateways for your grid square.
- ARIM: Text-mode messaging and file transfer over an ARDOP modem.
- gARIM: The windowed version of ARIM: messaging and file transfer over ARDOP.
- vARIM: ARIM-style messaging that uses the VARA modem.

**Packet radio and APRS**

- Dire Wolf: Sound-card packet modem: APRS, AX.25 packet and digipeater / iGate duty.
- YAAC: APRS client with maps (written in Java).

**Software-defined radio**

- SDR++: Software-defined radio receiver with a waterfall display.

**Mesh networking**

- Reticulum: Encrypted mesh networking that runs over radio, LoRa, Wi-Fi and the internet.
- NomadNet: Text-mode messaging and pages over a Reticulum network.
- MeshChatX: Desktop chat app for Reticulum and LXMF mesh networks.

**Radio programming**

- CHIRP: Program channels and settings into hundreds of handheld and mobile radios.
- qdmr: Program DMR digital radios (Anytone, TYT, Radioddity and others).

**Propagation**

- VOACAP (voacapl): HF propagation prediction engine: which bands will be open, and when.
- PythonProp: Point-and-click window for VOACAP propagation predictions.

**Chat, voice and video**

- Signal: Private, end-to-end encrypted text, voice and video messaging.
- Session: Private messenger that needs no phone number and routes messages through an anonymous network.
- SimpleX Chat: Private messenger with no user IDs at all, not even a random number.
- ADAMANT Messenger: Blockchain-based anonymous messenger with no phone number or email needed.
- LocalSend: Send files to phones and computers on the same Wi-Fi or network, with no internet and no account.

**Email**

- Thunderbird: Email, calendar and contacts in one program.
- Proton Mail: Desktop app for Proton Mail, encrypted email.
- Tuta Mail: Desktop app for Tuta, encrypted email and calendar.
- nmail: Email in a terminal window: light, fast and works over slow links.
- Black Mail (black.com): Adds a Firefox toolbar bookmark for the black.com private email service.

**Security and privacy**

- KeePassXC: Password manager that keeps everything in one encrypted file on your computer.
- VeraCrypt: Encrypts a whole drive, a USB stick or a single container file.
- Kleopatra: Manage OpenPGP keys, and encrypt, sign and check files and email.
- GPA: A simple window for managing your encryption keys (GnuPG).
- GtkHash: Check a downloaded file's checksum to see that it was not changed or damaged.
- PGPony: Simple OpenPGP program for encrypting, signing and checking messages and files.
- PFTE (Paranoia File and Text Encryption): Encrypt files and text with a password, for sending secure messages over radio.
- Wireshark: Look at the network traffic on your computer, for troubleshooting and learning.

**Helpers**

- GPS tools: GPS daemon, viewers, u-blox tools and accurate time-keeping from a GPS receiver.
- Audio tools: Volume control window and sound-card tools for choosing which radio interface your programs hear and speak through.
- balenaEtcher: Write a Linux or Raspberry Pi image to a USB stick or SD card.
- LibreOffice: Word processor, spreadsheet and presentations, for logs, forms and nets.

**Desktop**

- Conky status panel: Always-on desktop panel: callsign, grid, UTC and local time, active mode, radio, IP and battery.
- Vicinae: Fast launcher: press Alt+Space, type, and open apps, files, clipboard history and more.
<!-- easy-install:end -->

Everything else in the catalog (more apps, other modems, security tools) is one
`rngr setup --only <name>` away, or in the "Pick categories" menu.

VARA (a fast Winlink modem) is not included: its author does not allow anyone to
share it. Download it yourself from the author's site, then run `rngr vara` and
the installer sets it up for you. The same goes for **VarAC** and **Winlink Express**:
download the installer yourself (VarAC: <https://www.varac-hamradio.com/download>,
Winlink Express: <https://winlink.org/WinlinkExpress>), then run `rngr vara --varac`
or `rngr vara --winlink-express`. They go into the same Wine folder as VARA; .NET 4.8
comes from Microsoft through winetricks, which is slow. In VarAC tick Settings > Misc >
**Linux Compatible Mode**. To keep an older VARA beside the main one (with its own menu
entry), run for example
`rngr vara --hf --keep-version --zip "~/Downloads/VARA HF v4.9.0 setup.zip"`. Run one
VARA at a time. Use VARA HF 4.9.3 / FM 4.4.3 or newer: its author says to replace
HF 4.9.1 and FM 4.4.1, which stop connecting to older VARA from 2027-01-01, and
`rngr vara` warns if you give it one of those.

## Commands

You only need `rngr setup` to start. Run `rngr help` any time for this list.

<!-- commands:start -->
<!-- Generated from the "# summary:" lines in cmd/*.sh and addons/*/cmd/*.sh by dev/gen-readme-easy. Do not edit between these markers. -->

| Command | What it does |
|---|---|
| `rngr android` | Guided Android phone setup over USB: reset, Test DPC, Obtainium, debloat, ATAK |
| `rngr backup` | Save your station settings to one file you can restore later |
| `rngr doctor` | Check that everything is installed and working (changes nothing) |
| `rngr grid` | Show or set your Maidenhead grid square, or read it from a GPS |
| `rngr harden` | Turn on optional security settings (firewall, Wi-Fi address privacy, SSH login protection, Lynis, OpenSnitch) |
| `rngr keygen` | Make a one-time pad or random encryption keys (no sudo needed) |
| `rngr keys` | Optional keyboard setting: Caps Lock as a Hyper key (off unless you turn it on) |
| `rngr log` | Show the log of your last install or update |
| `rngr meshcore` | Put MeshCore firmware on a LoRa board (Companion or Repeater), online or offline |
| `rngr mode` | Switch the radio mode (Winlink, JS8Call, FT8, Tri-Mode, APRS...) and start what it needs |
| `rngr opentak` | OpenTAK Server: show its login, open its firewall ports, plain ports on/off |
| `rngr pat` | Pat Winlink helpers: add nearby gateways to Pat's connect list, open Pat to your network |
| `rngr radio` | Set up your radio and interface (USB names, groups, app settings) |
| `rngr restore` | Put settings back from a file made by backup |
| `rngr setup` | Install radio apps: a guided menu, Easy Install, or apps by name |
| `rngr test` | Check the radio: computer control, keying (only with your OK) and sound level |
| `rngr update` | Update the installer and your apps (--check, --rollback, --notify) |
| `rngr user` | Show or change your callsign, grid and name |
| `rngr vara` | Guided VARA HF/FM setup under Wine from a zip you downloaded |
<!-- commands:end -->

Run `rngr <command> --help` for the options of any command.

## Your radio: quick start

1. **Plug it in and tell `rngr` what you have:**
   ```bash
   rngr radio
   ```
   Pick your radio (for example Yaesu FT-891) and how it is connected (for
   example Digirig). This gives the radio fixed names, adds you to the groups
   that may use it, and writes every app's radio settings.
   You may be asked to log out and back in once, so the new groups apply.
2. **Check that it works:**
   ```bash
   rngr test
   ```
   It checks that the radio answers, offers a one-second test transmission
   (only after you say yes, so put a dummy load or a free frequency on it), and
   checks your sound level.
3. **Pick what you want to do with it:**
   ```bash
   rngr mode winlink-ardop
   ```
   A *mode* starts exactly the programs that job needs and stops the previous
   one. See them all with `rngr mode`. Winlink over ARDOP is the usual first
   choice: open Pat in your browser at <http://localhost:8080> to send mail.

Only one program may talk to the radio's control port at a time. `rngr`
handles this for you: a small background program (`rigctld`) owns the port, and
WSJT-X, JS8Call, fldigi, Pat and Dire Wolf all go through it.

**Radios.** `rngr radio` lists 23 radios, among them the Yaesu FT-817/818/857/897
and FT-990 (through a Digirig's CAT cable), FT-991A, FT-710, FTDX10, FTDX-3000, Icom
IC-7100, IC-7200, IC-7410, IC-718, IC-706MkIIG (through a Digirig) and Elecraft KX2/KX3
(KXUSB). **Other radio** finds any radio Hamlib knows by name and sets up computer
control on the port you choose. For scripts:
`rngr radio --profile other --iface digirig --rig-model <n> --cat-port <name in /dev/serial/by-id>`.

**More modes.**
- `rngr mode trimode` (**Tri-Mode**): ARDOP (for ARIM/gARIM), fldigi and JS8Call at
  the same time, all sharing the radio through rigctld. Everything listens at once;
  transmit with one program at a time. Tri-Mode switches fldigi to the shared desktop
  sound while it runs and back afterwards; run `rngr radio` with the radio plugged in
  first so its sound card is known.
- With a CAT or RTS radio, ARDOP keys the radio itself (through rigctld), so ARIM and
  gARIM transmit too.
- `rngr mode gui` turns on ARDOP's own screen (signal, levels) and opens it at
  <http://localhost:8514>. It is off by default and only allowed while the firewall is
  on (`rngr harden`), because ardopcf shares that screen with your whole network.
  `rngr mode gui off` turns it off. The menu entry **ARDOP screen** (Ranger · Winlink)
  runs `rngr mode gui` in a terminal.

**Winlink helpers.**
- `rngr pat aliases` finds Winlink gateways near a grid square (by band, ARDOP or VARA)
  and adds them to Pat's Connect list. `--list` shows them, `--remove` takes some out,
  `--refresh` downloads fresh gateway lists. On the command line, put quotes around a
  gateway name: `pat connect "K0ABC ARDOP 40m 7.098.50"`.
- `rngr pat lan on` lets your phone or tablet open Pat's web page over your home
  network. It is off by default, needs the firewall on first (`rngr harden`), and Pat
  has no password, so use it only on a network you trust. `rngr pat lan off` closes it.
- **Gateway lists.** `findardop` / `getardoplist` (ARDOP) and `findvara` / `getvaralist`
  (VARA) list nearby Winlink gateways; the lists refresh every night at 23:30
  (`systemctl --user list-timers rngr-gatewaylist.timer`).

**AmRRONNet (Reticulum).** Installing Reticulum creates `~/.reticulum/config` (local
network only) and starts `rnsd` for you (user service `rngr-rnsd`). To join AmRRON's
hub, get the network name and passphrase from AmRRON, then run
`rngr user --set-amrronnet` (setup also offers this on the first run). They are stored
only on this computer, never shown.

**Clock from a GPS.** FT8 and JS8 need the clock right within a second. Without
internet, `rngr setup --only gps`, then `rngr grid --gps-time [<port>]` keeps it right
from a USB GPS (opt-in; `rngr grid --gps-time-off` turns it off). Installing the GPS
tools stops gpsd from grabbing every USB serial port, so it leaves your radio alone.
`rngr doctor` checks the clock, also offline.

## Your desktop

- **Conky panel.** Besides callsign, grid and time it can show AmRRON's current
  **AmCON level** (row `amcon`, fetched from amrron.com every 15 minutes while the row is
  shown), your **next net** (`nextnet`, `netwhen`; edit the schedule in
  `~/.config/rngr/nets.conf`) and **CPU, memory, temperature and Wi-Fi** (`cpu`, `mem`,
  `temp`, `wifi`). If you installed before these rows existed, add the ones you want to
  `~/.config/rngr/conky-sections` (see the comments at its top), then run
  `rngr setup --only conky`.
- **Menu.** After each install or removal, `rngr` sorts your radio programs into their
  own menu categories: **Ranger · Digital Modes**, **Ranger · Winlink**, **Ranger · Rig
  Control** and so on, each its own entry in the menu's left column. Only categories with
  programs in them appear, and searching the menu still finds every program.
- **Desktop shortcuts.** `rngr setup --desktop-shortcuts` puts shortcuts to your
  installed radio apps on the desktop (setup also offers this once after installing).
- **Vicinae launcher.** Press **Alt+Space**, type, and start apps or find files. On Mint,
  Alt+Space used to open a window's menu (Move, Resize, Close); that menu is still there
  when you right-click a window's title bar. `rngr` adds a shortcut called **Vicinae
  (rngr)** in Keyboard settings; if you already open Vicinae with your own shortcut, it
  leaves yours alone. Set it up or remove it from a terminal on your desktop (not over SSH).
- **Caps Lock as a Hyper key** (optional): `rngr keys --hyper on`. Holding Caps Lock
  then counts as Ctrl+Alt+Shift+Super, so shortcuts you make with it never clash with a
  program's own; Caps Lock no longer types capitals (use Shift). It builds the small keyd
  program the first time (a minute or two). `rngr keys --hyper off` puts everything back
  exactly as it was; `--status` shows which is on. If the keyboard ever stops responding
  while it is on, press Backspace+Escape+Enter together.
- **Your callsign everywhere.** `rngr user` also writes your callsign into flmsg and
  flamp (`~/.nbems`) and your callsign and grid into ARIM, gARIM and vARIM (`~/arim`,
  `~/garim`, `~/varim`, where these programs keep their settings, messages and files).

## Backups, keys and security

- **Back up and restore.** `rngr backup` saves your settings and the radio apps'
  settings into one private file in your home folder; `--output` can be a file or a
  folder (for example a USB stick). Saved passwords (Winlink), the VARA licence key,
  Reticulum's identity and network passphrase, QtTermTCP's settings (they can hold
  host passwords) and OpenTAK Server's `~/ots` (its passwords and certificate authority;
  not its logs or video recordings) are only included with `--with-secrets`; PGP private
  keys only with `--with-gpg`; SSH private keys never. OpenTAK Server's database is never
  included: save it with `sudo -u postgres pg_dump ots > ots-database.sql`. The records of
  `rngr android` (what it switched off) are included, so `--restore --all` still works
  after a rebuild. A FAT32/exFAT stick cannot keep the file private:
  keep the stick safe. `rngr restore <file>` lists what it will replace, asks, and saves
  a safety copy of those files first. It lists any SSH login keys in the backup with their
  fingerprints and asks before adding them (never with `--yes`); it never removes a key.
  Only restore backups you made yourself.
- **One-time pads and keys.** `rngr keygen otp` makes a printable one-time pad book;
  `rngr keygen aes` makes AES-256 keys; `rngr keygen arc4` makes the short ARC4 keys
  some AmRRON plans use. Nothing needs sudo. Use each pad page once and keep pads secret.
  US amateur rules do not allow encoded messages on the air.
- **Key-only SSH.** If an SSH server is installed, `rngr harden` offers "key-only SSH
  login". It refuses until your key is set up, checks the new setting before using it,
  and `rngr harden --undo` turns passwords back on.
- **AmRRON PGP keys.** AmRRON's three public keys ship with this installer, are checked
  against their full fingerprints, and go into your keyring (Kleopatra, GPA) and into
  PGPony when it is installed. The Western Actual key expires on 2027-06-18;
  `rngr doctor` warns 90 days before.

## OpenTAK Server

Optional: `rngr setup --only opentakserver` sets up your own TAK server for ATAK
(Android) and iTAK (iPhone/iPad). Phones on your network share positions, chat, photos
and video with no internet needed.
- **Log in.** The web page is https://<this computer's address> (accept the certificate
  warning). `rngr opentak password` shows the login (`administrator`) and the random
  password made at install, plus the random certificate password. Add a user per person.
- **Phones.** In ATAK add a server: this computer's address, port 8089, SSL, "Enroll for
  Client Certificate" with that person's user name and password.
- **Old TAK apps** that cannot use certificates: `rngr opentak plain on` opens plain
  ports 8088 and 8080, unencrypted and without login (it asks first, and only works while
  the firewall is on, which keeps them to your local network);
  `rngr opentak plain off` closes them. Pat also uses 8080 on this computer, so the two
  clash while plain is on.
- **Firewall.** Without the firewall the server is open to every network you join. Turn
  it on with `rngr harden`, then `rngr opentak firewall` (local network only, IPv4).
  `rngr doctor` checks this.
- Removing it keeps `~/ots` (settings, certificates) and its database; the closing note
  says how to delete them. Its logs: `journalctl -u opentakserver`.
- OpenTAK Server 1.8.4 briefly passes its certificate password to openssl on the command line while it makes certificates; on a computer other people log in to, they could see it.

## Android phone

`rngr android` walks you, over USB, through turning an Android phone into a dedicated
radio phone: the reset, carrier-activation bypass with Google's Test DPC (its QR code is
drawn in the terminal), Obtainium with your app list, turning off bloat and Google apps
(they are disabled, never uninstalled: undo with `rngr android --restore --all`), ATAK
with plugins, maps, KML and forms, and a copy of your station details. The Moto G Power
2026, Moto G Play 2024, Moto G 2025 and Samsung A16 5G (Straight Talk) are the models the
steps were written for; other phones get a general plan, a "not a known model" notice and
one extra question. The phone app,
texting and emergency calling are never touched. Put the ATAK-CIV APK, plugins, KML, map
sources and forms in the `Android/` folder, or pass `--files`.
With the phone plugged in by USB, the steps that need to know the phone's brand find it themselves and skip the question.
Once HeliBoard is installed, `rngr android` switches it on and makes it the keyboard itself; Fennec is the browser it looks for. The AmRRON public PGP keys are always copied to the phone, and opened in OpenKeychain when it is installed. MeshCore and NXP TagWriter are only on Google Play: if Aurora Store is on the phone, the Obtainium step opens each one there for you to tap Install.

## MeshCore boards

[MeshCore](https://meshcore.io) is off-grid text messaging over small LoRa radios that relay
for each other. `rngr meshcore` puts MeshCore's own firmware on any board it publishes
firmware for (about 110 boards), as one of:

- **Companion, Bluetooth** (`companion-ble`): your phone's MeshCore app connects to it
  (PIN 123456, or the one on its screen).
- **Companion, USB** (`companion-usb`): a computer or phone talks to it over a USB cable.
- **Repeater** (`repeater`): sits up high and relays messages for everyone; no app connects
  to it. Set it up afterwards over USB (frequency, name, admin password).

Run `rngr meshcore` and answer the questions (board, role, wipe first or not), or say it
all at once: `rngr meshcore flash --board "Heltec v3" --role repeater`. `rngr meshcore
list` shows every board. Install the tools with Easy Install (Mesh), or
`rngr setup --only meshcore-tools`.

How each kind of board is flashed (the command tells you when):

| Chip | Boards (examples) | How |
|---|---|---|
| ESP32 | Heltec V3/V4, T-Beam, T-Deck, Xiao S3/C3, Station G2 | over its USB port with esptool. If it cannot connect: hold BOOT, press and let go of RESET, let go of BOOT, run it again. |
| nRF52 | RAK4631, T-Echo, T1000-E, Heltec T114, ProMicro | double-tap RESET when told: a new drive appears and the firmware is copied onto it (a drive that was already there is used only if you say yes, or name it with `--drive`) |
| RP2040 | Pico W, Pico 2 W, RAK11310, Xiao RP2040 | hold BOOTSEL while plugging it in: the RPI-RP2 drive appears |
| STM32 | Wio-E5, RAK3172, Nucleo-WL55 | through an ST-Link programmer wired to SWDIO, SWCLK, GND and 3.3V (a Nucleo has one built in) |

`--erase` wipes the board first: recommended when it ran Meshtastic or other firmware
before (its settings and contacts are lost). On nRF52 boards it uses MeshCore's own eraser
for that board (from MeshCore's GitHub or its web flasher, flasher.meshcore.io, pinned by
checksum); about 20 nRF52 boards have none listed, and the command says so. RP2040 boards
have no eraser (none is needed).

**Offline:** `rngr meshcore download --all` (a few hundred MB) saves every file under
`~/.local/state/rngr/meshcore/<version>/`; later flashes use those copies, with no
internet. Backups (`rngr backup`) do not include these saved files: after restoring onto a
rebuilt machine, run `rngr meshcore download --all` again (while online) before flashing
offline. Every file comes from MeshCore (its GitHub releases, or its web flasher for some
erasers) and is checked against a pinned checksum before the board is erased and again
right before it is written. Use a USB data cable (some only charge). Your station's own
serial ports are never offered: the radio's control and keying ports (every port of the
radio's USB cable), the Digirig, the GPS, and any board with the same USB chip as the
radio's cable when nothing tells them apart (unplug the radio's cable to flash such a board).
If your radio's port cannot be traced, the command asks which port is the board (or needs
`--port`). No room server firmware is offered.
Removing the tools keeps the saved firmware; delete that folder yourself to free the space.

## Updating

- **You are told when there is a new version.** Once a week a background check
  downloads only the list of versions (nothing is installed or changed). When a newer
  one is out you get a desktop notice (once per version), an **Update** line on the
  Conky panel, and one line before other `rngr` commands. `rngr doctor` shows it too.
- **Versions are release dates**, year first: `v26.12.18` is 18 December 2026; a second
  release on the same day is `v26.12.18.2`.
- **To update:** `rngr update`. It switches to the new version, upgrades the apps
  whose versions changed, and can be undone with `rngr update --rollback`.
- **Your settings are kept.** Your callsign, grid, radio and rig address come from
  `rngr user --edit` and `rngr radio`, and are written into the apps again after an
  update. Every other app setting you changed is kept, and so are your Conky rows,
  nets and saved passwords.
- `rngr update --check` checks right now. `rngr update --notify off` turns the
  weekly check off (`--notify on` turns it back on).

## Getting help

- **Something looks wrong?** Run `rngr doctor`. It checks your system, apps,
  radio and background programs, changes nothing, and prints a *Fix:* line under
  every problem.
- **An install failed?** Run `rngr log --failures` to see which apps failed and
  why. The end-of-run summary also prints a `Retry:` line for each one.
- **Want the whole log?** `rngr log` (or `rngr log --path` for its location).
- **Undo:** `rngr doctor --journal` lists every system change; `rngr radio --undo`
  takes back the radio setup, `rngr grid --gps-time-off` the GPS clock,
  `rngr keys --hyper off` the Hyper key, `rngr vara --undo` VARA, VarAC and Winlink
  Express, and `rngr harden --undo` the hardening (firewall, fail2ban, Wi-Fi address,
  key-only SSH, Pat on your network). `rngr setup --remove <name>` removes an app.
- **Still stuck, or found a bug?** Open an issue on the project page and choose the
  **Something is broken** form: it asks for the output of `rngr doctor` and `rngr log`
  and your Linux Mint version. Never paste passwords; the installer never puts them in logs.
- **Want a program added?** Use the **Add a program** form.
- **Tried it on a real radio?** Tell us with the **Radio test report** form, good or bad:
  that is how a radio profile gets marked as tested.
- **A security problem?** Do not open a public issue. Read `SECURITY.md` and use the
  repository's **Report a vulnerability** button.
- What changed in each version is in `CHANGELOG.md`.

## Safety, in short

- Programs are downloaded only over `https`. Most come from their authors' own sites at
  a specific version and are checked against a SHA-256 checksum before anything is
  installed; a file that doesn't match is thrown away. Programs from an apt repository
  or Flathub are trusted to that repository's own signing (an apt repository's key is
  pinned by fingerprint), and a few special cases (the SDR++ nightly, Proton Mail,
  Mercury's Go modules, pipx packages pinned by version) are listed in the trust table
  in `CONTRIBUTING.md`.
- Nothing the installer downloads is ever piped straight into a shell, and nothing is run as root except
  single commands that need it (installing packages, rules for your radio's USB).
- Passwords are kept in a private file only you can read.
- Hardening (firewall, brute-force protection, network privacy) is opt-in and undoable: pick **Security** in Pick categories (one question, then it is on), or fine-tune with `rngr harden` (or `rngr setup` then "Harden this system"). `rngr harden --undo` puts it all back. Easy Install may install the UFW package but never turns it on.
- Pat's web page listens only on this computer (`localhost:8080`). The ARDOP modem
  (ardopcf, ports 8515-8516) accepts connections from your local network while a
  Winlink ARDOP mode runs; turn on the firewall with `rngr harden` to keep other
  computers away from it (`rngr mode` reminds you while the firewall is off).
- Anything that opens a port to your network (Pat on your network, ARDOP's screen)
  is off by default and refuses to turn on unless the firewall is on.

See `CONTRIBUTING.md` for the full list of rules.

## Credits

- **AmRRON** (American Redoubt Radio Operators Network): this project grew out of
  the AmRRON `setup-scripts`, and keeps their attribution (GPL-3.0). Used with
  AmRRON's blessing. Their forms and CommStat are downloaded from their own
  site, never re-hosted here.
  The menu icons in `assets/icons` (CommStat, Mercury, Ragtime, QtTermTCP, YAAC, ARDOP screen) are
  AmRRON's images from that repository (GPL-3.0); see `assets/icons/SOURCE.md`.
- **Ranger and the `ranger` file manager.** Ranger is an independent project, inspired by
  AmRRON's setup scripts, that installs AmRRON's forms, keys and reference links. It is not
  the unrelated `ranger` terminal file manager; that is why the command here is `rngr`.
- **EmComm Tools Community** (ETC): the inspiration for a one-stop emcomm station
  on Linux. Their logos and images are not used here.
- The authors of every program installed: Hamlib, fldigi and the Fl* suite, WSJT-X, JS8Call,
  Pat, ardopcf, Dire Wolf, Reticulum, and many more. Each is installed from its own
  official source.

## License

GPL-3.0. See `LICENSE`.
