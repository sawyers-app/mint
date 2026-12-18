# amrron: a ham-radio station installer for Linux Mint

`amrron` turns a fresh **Linux Mint 22** computer into a working ham-radio and
emergency-communications station. It installs the programs hams actually use
(FT8, JS8Call, fldigi, Winlink, packet radio, mesh networking, secure messaging
and more), sets them up with your callsign and grid square, and helps you hook up
your radio. Every change it makes to your system is written down so it can be undone.

It is made for everyone: if you have never typed a command, the menus walk you
through it. If you already know your way around, every step also has a plain
command-line form.

> **Status:** early release. Linux Mint 22.x on a 64-bit Intel/AMD computer only
> (not Raspberry Pi / ARM yet).

## Install

What the one line below does: it makes sure `git` is installed, downloads this
project into `~/.local/share/amrron/src`, adds one command, `amrron`, to
`~/.local/bin`, and starts `amrron setup`. Run it again any time to update. It never
needs to be run as root; it asks for your password only when a step needs it.
The first time, `amrron setup` offers to bring Linux Mint up to date before it
installs anything (recommended; it uses Mint's own updater, or run it any time with
`amrron setup --upgrade`).

Want to read the script first? Good idea: open the address in the command in your
browser before you run it.

Open a terminal (press `Ctrl+Alt+T`) and paste this one line:

```bash
curl -fsSL https://raw.githubusercontent.com/OWNER/REPO/main/install.sh | bash
```

> **Maintainer note:** `OWNER/REPO` is a placeholder. Replace it with the real
> GitHub project path here, in `install.sh` (`_INSTALL_PLACEHOLDER_URL`), and
> before the first release. Until then the installer refuses to run.

## Easy Install

The setup menu's first choice, **Easy Install**, installs the recommended apps for
every kind of station in one go. You can also start it directly:

```bash
amrron setup --easy
```

It first asks for your callsign, your grid square (your spot on the ham-radio map,
like `CN87`) and your name once, and puts them into every app's settings. Then it
installs the apps below, one at a time, with a progress line for each. If one
app fails, the rest still install, and the summary at the end tells you exactly how
to retry it.

Easy Install **never** changes your firewall, fail2ban or OpenSnitch settings
(those are optional: `amrron harden`, or `amrron setup` then "Harden this system"). The status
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
- Black Mail (black.com): Adds a browser bookmark for the black.com private email service.

**Security and privacy**

- KeePassXC: Password manager that keeps everything in one encrypted file on your computer.
- VeraCrypt: Encrypts a whole drive, a USB stick or a single container file.
- Kleopatra: Manage OpenPGP keys, and encrypt, sign and check files and email.
- GPA: A simple window for managing your encryption keys (GnuPG).
- GtkHash: Check a downloaded file's checksum to see that it was not changed or damaged.
- PGPony: Simple OpenPGP program for encrypting, signing and checking messages and files.
- Wireshark: Look at the network traffic on your computer, for troubleshooting and learning.
- Lynis: Security checkup: scans your computer and lists what to fix.
- UFW firewall: A simple firewall that blocks unwanted connections to your computer.

**Helpers**

- Hamlib: Rig-control library that lets radio programs talk to your transceiver (rigctl, rigctld).
- GPS tools: GPS daemon, viewers, u-blox tools and accurate time-keeping from a GPS receiver.
- jq: Reads and writes JSON files. The installer uses it to merge your radio settings.
- Audio tools: Volume control window and sound-card tools for choosing which radio interface your programs hear and speak through.
- ADB (Android tools): Talk to an Android phone over USB, for example to install radio apps or clean it up.
- Universal Android Debloater: Remove unwanted pre-installed apps from an Android phone, safely and with an undo list.
- balenaEtcher: Write a Linux or Raspberry Pi image to a USB stick or SD card.
- LibreOffice: Word processor, spreadsheet and presentations, for logs, forms and nets.
- gum: Draws the friendly menus and progress bars in this installer.

**Desktop**

- Conky status panel: Always-on desktop panel: callsign, grid, UTC and local time, active mode, radio, IP and battery.
- Vicinae: Fast launcher: press a key, type, and open apps, files, clipboard history and more.
<!-- easy-install:end -->

Everything else in the catalog (more apps, other modems, security tools) is one
`amrron setup --only <name>` away, or in the "Pick categories" menu.

VARA (a fast Winlink modem) is not included: its author does not allow anyone to
share it. Download it yourself from the author's site, then run `amrron vara` and
the installer sets it up for you.

## Commands

You only need `amrron setup` to start. Run `amrron help` any time for this list.

<!-- commands:start -->
<!-- Generated from the "# summary:" lines in cmd/*.sh by dev/gen-readme-easy. Do not edit between these markers. -->

| Command | What it does |
|---|---|
| `amrron doctor` | Check that everything is installed and working (changes nothing) |
| `amrron grid` | Show or set your Maidenhead grid square, or read it from a GPS |
| `amrron harden` | Turn on optional security settings (firewall, fail2ban, OpenSnitch) |
| `amrron log` | Show the log of your last install or update |
| `amrron mode` | Switch the radio mode (Winlink, JS8Call, FT8, APRS...) and start what it needs |
| `amrron radio` | Set up your radio and interface (USB names, groups, app settings) |
| `amrron setup` | Install radio apps: a guided menu, Easy Install, or apps by name |
| `amrron test` | Check the radio: computer control, keying (only with your OK) and sound level |
| `amrron update` | Update the installer and your apps (--check, --rollback) |
| `amrron user` | Show or change your callsign, grid and name |
| `amrron vara` | Guided VARA HF/FM setup under Wine from a zip you downloaded |
<!-- commands:end -->

Run `amrron <command> --help` for the options of any command.

## Your radio: quick start

1. **Plug it in and tell `amrron` what you have:**
   ```bash
   amrron radio
   ```
   Pick your radio (for example Yaesu FT-891) and how it is connected (for
   example Digirig). This gives the radio fixed names, adds you to the groups
   that may use it, and writes every app's radio settings.
   You may be asked to log out and back in once, so the new groups apply.
2. **Check that it works:**
   ```bash
   amrron test
   ```
   It checks that the radio answers, offers a one-second test transmission
   (only after you say yes, so put a dummy load or a free frequency on it), and
   checks your sound level.
3. **Pick what you want to do with it:**
   ```bash
   amrron mode winlink-ardop
   ```
   A *mode* starts exactly the programs that job needs and stops the previous
   one. See them all with `amrron mode`. Winlink over ARDOP is the usual first
   choice: open Pat in your browser at <http://localhost:8080> to send mail.

Only one program may talk to the radio's control port at a time. `amrron`
handles this for you: a small background program (`rigctld`) owns the port, and
WSJT-X, JS8Call, fldigi, Pat and Dire Wolf all go through it.

## Getting help

- **Something looks wrong?** Run `amrron doctor`. It checks your system, apps,
  radio and background programs, changes nothing, and prints a *Fix:* line under
  every problem.
- **An install failed?** Run `amrron log --failures` to see which apps failed and
  why. The end-of-run summary also prints a `Retry:` line for each one.
- **Want the whole log?** `amrron log` (or `amrron log --path` for its location).
- **Undo:** `amrron doctor --journal` lists every system change; `amrron radio --undo`
  takes back the radio setup and `amrron harden --undo` the hardening (firewall,
  fail2ban, Wi-Fi address). `amrron setup --remove <name>` removes an app.
- **Still stuck?** Open an issue on the project page and paste the output of
  `amrron doctor`. Never paste passwords; the installer never puts them in logs.

## Safety, in short

- Programs are downloaded only over `https`, from their authors' own sites, at a
  specific version, and checked against a SHA-256 checksum before anything is
  installed. A file that doesn't match is thrown away.
- Nothing the installer downloads is ever piped straight into a shell, and nothing is run as root except
  single commands that need it (installing packages, rules for your radio's USB).
- Passwords are kept in a private file only you can read.
- Hardening (firewall, brute-force protection, network privacy) is opt-in and undoable: `amrron harden` (or `amrron setup` then "Harden this system"). Easy Install may install the UFW package but never turns it on.
- Pat's web page listens only on this computer (`localhost:8080`). The ARDOP modem
  (ardopcf, ports 8515-8516) accepts connections from your local network while a
  Winlink ARDOP mode runs; turn on the firewall with `amrron harden` to keep other
  computers away from it (`amrron mode` reminds you while the firewall is off).

See `CONTRIBUTING.md` for the full list of rules.

## Credits

- **AmRRON** (American Redoubt Radio Operators Network): this project grew out of
  the AmRRON `setup-scripts`, and keeps their attribution (GPL-3.0). Used with
  AmRRON's blessing. Their forms and CommStat are downloaded from their own
  site, never re-hosted here.
- **EmComm Tools Community** (ETC): the inspiration for a one-stop emcomm station
  on Linux. Their logos and images are not used here.
- The authors of every program installed: Hamlib, fldigi and the Fl* suite, WSJT-X, JS8Call,
  Pat, ardopcf, Dire Wolf, Reticulum, and many more. Each is installed from its own
  official source.

## License

GPL-3.0. See `LICENSE`.
