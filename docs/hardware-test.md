# Hardware test checklist

The success test for amrron. It needs a **real Linux Mint 22 computer** (a spare
SSD or a fresh install is best) with a **Yaesu FT-891 and a Digirig**. Items marked
"if available" need other radios. CI cannot run any of
this: the container has no display, sound card, USB or radio.

How to use it: work top to bottom. For every item run the exact command, compare
with **Expect**, and write what you saw under **Record**. Anything that differs is
a bug: copy the log (`amrron log --path`) and the output of `amrron doctor` into an
issue. Tick the box only when Expect is true.

Date: ______  Machine: ______  Mint version (`cat /etc/os-release`): ______
Installer version (`amrron --version`): ______  Commit/tag: ______

Safety: use a **dummy load** (or a quiet, free frequency you may transmit on, with
your callsign) for every transmitting step, with the power at the lowest setting
(5 W for the first checks).

---

## 1. Fresh install

### 1.1 The one-line bootstrap

- [ ] Run, in a terminal on a fresh account (no `~/.local/share/amrron`):
  ```bash
  curl -fsSL https://raw.githubusercontent.com/sawyers-app/mint/main/install.sh | bash
  ```
  (use the real project address.)
- **Expect:** git is installed if it was missing (password asked once); text says
  "Downloading the installer into ~/.local/share/amrron/src" and "Using version vYY.M.D" (the release date)
  (or the main-branch warning if no tag exists); `~/.local/bin` is added to PATH if
  needed; the `amrron setup` menu appears and takes the keyboard even though the
  script came through a pipe.
- Check afterwards: `ls -l ~/.local/bin/amrron` points at
  `~/.local/share/amrron/src/bin/dispatch`; `amrron --version` prints a version;
  a **new** terminal also finds `amrron`.
- **Record:** version, anything confusing in the wording, did the menu accept keys?

### 1.1a Bring Linux Mint up to date (fresh Mint)

- [ ] On a freshly installed Mint that has not been updated yet, after the callsign
  questions.  **Expect:** "Linux Mint may have updates waiting; …" (or "N updates are waiting for
  Linux Mint; …" when the count is known) and
  "Bring Linux Mint up to date first? (recommended, about 10–30 minutes)" with Yes as
  the default; nothing is installed before you answer.
- [ ] Press Enter (Yes).  **Expect:** one live line that keeps changing:
  "Updating Linux Mint 0:42  - checking for updates", then a bar with a percent:
  "… [####------]   40%  downloading file 85 of 212", then "… installed 96 of 212 — now:
  setting up libfoo" (a later pass says "pass 2 of 3:"), then "Linux Mint is up to date."
  Resize the terminal narrow (40 columns): the line still fits on one row. `amrron log` shows `mintupdate-cli upgrade
  --refresh-cache --yes --keep-configuration` (often twice: when Mint's updater has an
  update itself, it installs only that first) and the packages it installed; Update
  Manager afterwards shows no waiting updates. If some remain, setup says "N updates are
  still waiting — finish them in Update Manager" and carries on.
- [ ] Optional: press Ctrl+C during the update.  **Expect:** "Stopping after the current
  package… (this can take a minute)" (apt is never cut off mid-package), then "The update was stopped
  part-way. Don't turn the computer off; run `amrron setup --upgrade` (it will offer to
  repair the package system)." and exit; running that command offers the repair if needed.
- [ ] If a kernel update came in.  **Expect:** "Linux Mint needs a restart to finish
  updating; you will be asked at the end, after your apps are installed." The installs
  carry on; after the summary (or when you leave the menu): "Restart now to finish the
  Linux Mint updates? [Y/n]". Enter restarts the computer (no password on the desktop).
  With `amrron setup --upgrade` on its own the question comes right after the update:
  "Linux Mint needs a restart to finish the updates. Restart now?". Under `--yes`:
  "Restart the computer when you can to finish the updates." and no restart.
- [ ] `amrron doctor` while a restart is pending.  **Expect:** an info line "Linux Mint
  needs a restart to finish installing updates — restart when you can".
- [ ] `amrron doctor` on a system with waiting updates.  **Expect:** an info line
  "N system updates waiting — run `amrron setup --upgrade` or use Update Manager"
  (a •, not a ✗).
- **Record:** how long the update took, the restart message (if any), anything confusing.

### 1.2 Refuses what it should

- [ ] `sudo bash install.sh` (as root).  **Expect:** "Don't run this as root…", exit 1.
- [ ] Optional, on a non-Mint machine: it refuses unless `--force`, with a clear message.
- **Record:** the messages.

## 2. gum menus on a real terminal

The unit tests use a fake `gum`; these need the real one. Run in a normal terminal
window (not over a pipe).

### 2.1 Preselected toggles

- [ ] After Easy Install (section 3), run `amrron setup`, choose **Pick categories**, open
  a category that has an installed app.
- **Expect:** already-installed apps are **ticked in advance**; Space toggles; Enter
  confirms; unticking an installed app asks before removing anything ("Kept them. Nothing
  was removed." if you say no); Esc backs out with no change.
- **Record:** which apps were pre-ticked vs installed; any wrong ones.

### 2.2 Plain menus become gum menus mid-run

- [ ] On a machine where `command -v gum` prints nothing, run `amrron setup --easy`
  (no `--yes`). (The first run can use the plain numbered/typed prompts because gum is
  not installed yet; gum is installed as a core app during the run.)
- **Expect:** the first questions (callsign, grid, name) work as plain prompts; once
  gum is installed, the later questions at the end ("Set up VARA now?", "Set up your radio
  now?") use gum's styled prompts; no garbled screen, no hang at the switch.
- Check: `command -v gum` now prints a path.
- **Record:** the point where the look changed; any glitch.

### 2.3 The live install display, and Ctrl+C during a build

- [ ] `amrron setup --only fldigi` (a long source build) on a machine where fldigi is not
  installed.  **Expect:** two lines redrawn in place: "Installing apps  [###---]  …  2 of
  3 — fldigi" and below it "fldigi 1:23  - compiling: 212 files done · CXX …" (the phase
  goes downloading → configuring the build → compiling → linking → installing files →
  linking into /usr/local), with or without gum installed. Narrow the terminal to 40
  columns: still two rows, no wrapping.
- [ ] While it is compiling, press **Ctrl+C** once.
- **Expect:** within a few seconds the live lines go, a summary appears showing what was
  not started or interrupted, the shell prompt returns, **the cursor is visible**,
  and `echo $?` printed right after shows `130`. Nothing keeps running:
  `pgrep -af 'make|dpkg|apt-get|curl'` prints nothing (or only other work of yours).
- Then run `amrron setup --only fldigi` again.  **Expect:** it completes (no stuck lock,
  no half-installed state); `amrron doctor` is clean.
- **Record:** exit code, time to stop, leftovers from `pgrep`, whether the terminal
  needed `reset`.

## 3. Easy Install

- [ ] `XX_CALL=<your call> XX_GRID=<your grid> amrron setup --easy --yes` (or without
  the variables to be asked).
- **Expect:** a progress line per app; exit code 0 (or 3 with a summary line and a
  `Retry:` command for each failed app, and nothing else broken); no firewall or
  fail2ban changes (`sudo ufw status` still says what it said before).
- **Record:** wall time, apps that failed and the class (`amrron log --failures`).
- [ ] Check SDR++ specifically: it must **not** be in the failed list. (In the test container its last
  step, `udevadm control --reload`, always fails because there is no udev; on a real Mint it must work.)
  **Record:** `amrron log --failures` output (should be empty or only things you understand).
- [ ] Run the same command again.  **Expect:** every app says "already current"; zero
  installs; it finishes in a minute or two.
- [ ] Long-run password check: Easy Install asks for your password once and keeps it fresh in
  the background. **Expect:** no second password prompt during the whole run, and no app
  failing with "run `sudo -v` and retry". **Record:** any such failure, and the output of
  `sudo grep -r timestamp_timeout /etc/sudoers /etc/sudoers.d` (a value of 0 makes every
  step fail this way).
- [ ] `amrron doctor`  **Expect:** green ticks for System, Apps, Conky; the Radio section says
  the radio is not set up yet (that is next). Exit 0: `echo $?`.
- [ ] After setup, Firefox's toolbar has an AmRRON folder with Black Mail and the AmRRON library links
  (restart Firefox first if it was open). `cat /etc/firefox/policies/policies.json` shows them under
  `Bookmarks`. **Record:** whether Linux Mint's Firefox also ships its own
  `/usr/lib/firefox/distribution/policies.json` (if it does, the folder may not show; say so).
- [ ] Reboot or log out/in.  **Expect:** the Conky status overlay starts by itself.

### 3.1 Conky renders on Cinnamon

- [ ] Look at the desktop after login (or run `conky -c ~/.config/conky/amrron.conf`).
- **Expect:** a translucent panel at the top right showing callsign, grid, mode and radio
  state; it stays **below** other windows, has no title bar, does not appear in the taskbar
  or Alt-Tab, and stays on every workspace; text is readable on your wallpaper.
- The config uses `own_window_type = 'desktop'`. If it does not show, or flickers, or
  hides behind the wallpaper: edit `~/.config/conky/amrron.conf`, change it to
  `own_window_type = 'normal'`, run `pkill conky; conky -d -c ~/.config/conky/amrron.conf`,
  and note which setting works.
- **Record:** `desktop` or `normal` needed; screenshot if wrong; any flicker.

## 4. Radio setup: FT-891 + Digirig

Connect the FT-891 to the Digirig as in the Digirig manual; connect the Digirig to the
computer; the radio on.

- [ ] `amrron radio --detect`  **Expect:** it lists the USB serial devices and sound
  cards it found: the FT-891's own CP2105 ports, and the Digirig's "USB Audio Device" /
  "USB PnP Sound Device". **Record:** the raw lines.
- [ ] `amrron radio`, pick **Yaesu FT-891**, interface **Digirig**.
- **Expect:** you are added to `dialout audio plugdev`; a udev rule is installed; it
  asks you to log out and back in (do it); `ls -l /dev/radio-cat` shows a link to a
  `ttyUSB` device.

### 4.1 FT-891 CP2105 port mapping

- [ ] `ls -l /dev/radio-cat && udevadm info -q property -n /dev/radio-cat | grep -E 'ID_USB_INTERFACE_NUM|ID_VENDOR_ID|ID_MODEL_ID|ID_SERIAL'`
- **Expect:** vendor `10c4`, model `ea70` (the radio's CP2105), and
  `ID_USB_INTERFACE_NUM=00` (the "Enhanced" port is CAT). The second port, `01`
  ("Standard"), must **not** be `/dev/radio-cat`.
- [ ] `rigctl -m 1036 -r /dev/radio-cat -s 9600 f` (stop `amrron mode` first)
  **Expect:** it prints the radio's frequency in Hz.
- **Record:** `ls -l /dev/ttyUSB*` and `ls -l /dev/serial/by-id/`; whether CAT is on
  interface 00 or 01 on your unit; baud that works (menu 05-06 CAT RATE).

### 4.2 Digirig DR-891 (if you have one) and other radios

- [ ] **DR-891 ALSA card name:** `arecord -l; aplay -l` and `grep ^XX_AUDIO ~/.config/amrron/radio.conf`
  **Expect:** one card whose name contains "USB Audio Device" (or "USB PnP Sound Device" /
  "Digirig"), and `XX_AUDIO_ALSA_IN/OUT` use `plughw:CARD=<that name>,DEV=0`.
  **Record:** the exact card name your DR-891 reports.
- [ ] **IC-705 / IC-9700 (if available):** `amrron radio --detect` then
  `lsusb | grep -i -E '0c26|icom|10c4'` and `ls -l /dev/serial/by-id/`.
  **Expect:** the by-id names carry `IC-705` / `IC-9700`; the radio profile picks the
  right port; `/dev/radio-cat` exists. **Record:** the by-id names (they are used for
  the USB name patterns), CI-V address and baud that work.

### 4.3 The radio test, PTT in 2 seconds

- [ ] `amrron test --no-ptt` first.  **Expect:** "radio answers" with the frequency, and a
  sound level reading from 3 seconds of recording (not silent, not clipping).
- [ ] `amrron test` (with a dummy load), answer **yes** to the transmission.
- **Expect:** the radio's TX light turns on for about one second and **off again**,
  and the whole PTT step finishes within **2 seconds** (time it:
  `time amrron test`, ignoring the time you take to type "yes"; or watch the
  TX light). It never stays keyed after the command ends or after Ctrl+C: press
  Ctrl+C during the transmission once to confirm the radio un-keys.
- **Record:** the measured TX duration, whether the light stuck on, the sound level text.

### 4.4 RTS keying through rigctld (Baofeng / AnyTone with a Digirig)

For a radio without CAT, the Digirig's RTS line is the PTT.

- [ ] `amrron radio --profile baofeng --iface digirig` (or `anytone`), then
  `amrron mode packet` (or `aprs`); then `amrron test`.
- **Expect:** `systemctl --user status amrron-rigctld` is active; the test (with
  the radio on a dummy load or a free simplex channel) keys the radio for about a second
  through rigctld (`PTT RTS`), not through any app opening the serial port itself.
  `grep PTT ~/.config/direwolf/direwolf.conf` shows `PTT RIG 2 localhost:4532`.
- **Record:** whether keying works; which RTS polarity if inverted; the Baofeng audio
  levels.

## 5. rigctld is the sole owner of the CAT port

With a CAT radio (FT-891) and a mode running:

- [ ] `amrron mode winlink-ardop` then `fuser -v /dev/radio-cat` and
  `ss -ltnp | grep 4532`.
- **Expect:** exactly **one** process holds `/dev/radio-cat`: `rigctld`. Nothing
  else (no `pat`, no `ardopcf`, no `fldigi`, no `flrig`, no `wsjtx`) is listed.
  `rigctld` listens on `127.0.0.1:4532` only.
- [ ] Repeat for `amrron mode js8`, `amrron mode ft8`, `amrron mode fldigi`, and
  with the app window open. **Expect:** still only `rigctld` holds the port; the app's
  own radio settings show "Hamlib NET rigctl" at `127.0.0.1:4532` (fldigi: Rig Control,
  Hamlib; WSJT-X/JS8Call: Radio tab).
- [ ] Change frequency in the app. **Expect:** the radio follows; changing the dial on
  the radio shows in the app.
- **Record:** the `fuser -v` output for each mode.

## 6. Sound devices in the apps

With the radio set up (section 4) and a mode's app open:

- [ ] **WSJT-X and JS8Call:** `amrron mode ft8`, open WSJT-X -> File -> Settings -> Audio.
  **Expect:** Input and Output are the **Digirig's USB sound card** (the PipeWire/Pulse
  device), not the laptop's built-in audio. Same for `amrron mode js8` and JS8Call.
  Cross-check with `pactl list short sources | grep -i usb` and
  `grep -i -E 'soundin|soundout|AudioInput|AudioOutput' ~/.config/WSJT-X.ini ~/.config/JS8Call.ini`.
  **Record:** the device names shown in the app and in the ini file.
- [ ] **fldigi:** `amrron mode fldigi`, Configure -> Sound Card -> Devices (PortAudio).
  **Expect:** the PortAudio device named like the Digirig's card is selected for capture
  and playback (the name must match an entry in the drop-down; an empty or "(none)" field is a bug).
  **Record:** the exact PortAudio device string in `~/.fldigi/fldigi_def.xml`
  (`grep -i portaudio ~/.fldigi/fldigi_def.xml`).
- [ ] Receive test: tune an FT8 frequency (e.g. 14.074 MHz USB) for two minutes.
  **Expect:** decodes appear in WSJT-X; the audio level bar sits mid-scale.

## 7. Winlink over ARDOP

### 7.1 `amrron mode winlink-ardop` and the Pat telnet check

- [ ] Start from a fresh Pat config: `amrron mode off`, then
  `mv ~/.config/pat/config.json ~/.config/pat/config.json.before-test` (if it exists).
- [ ] `amrron user --set-winlink-password` (your Winlink account password), then
  `amrron mode winlink-ardop`.
- **Expect:** Pat starts on the **first try**: the mode reports `Mode: winlink-ardop`
  with no "did not stay running" error; `amrron mode status` lists rigctld, ardop
  and pat as running; `systemctl --user is-active amrron-rigctld amrron-ardop amrron-pat`
  prints `active` three times; `journalctl --user -u amrron-pat -n 20 --no-pager` shows
  no restart and no `invalid addr format`.
- [ ] `ss -ltnp | grep 8080`
- **Expect:** Pat's web page listens on `127.0.0.1:8080` only (this computer; a
  `[::1]:8080` loopback line is fine too). **Fail** if it shows `0.0.0.0:8080`, `*:8080`
  or `[::]:8080`.
  **Record:** the line, and `jq .http_addr ~/.config/pat/config.json` (expect `"localhost:8080"`).
- [ ] **Telnet first (no RF):** open <http://localhost:8080> (Pat) -> Connect -> `telnet`.
  or `pat connect telnet`.
- **Expect:** it logs in to the Winlink CMS over the internet, exchanges mail, and
  disconnects with no error; this proves your Winlink account, callsign and Pat config.
- **Record:** error text if any (wrong password, `locator` missing).

### 7.2 ARDOP over the air, to a gateway from `findardop`

- [ ] `findardop` (it lists nearby ARDOP gateways for your grid; choose one in range and
  note its call and frequency). Tune the radio to its **dial** frequency (per the
  gateway's listing, USB), 5 W or less.
- [ ] In Pat's web page choose **ardop**, enter the gateway's call, **Connect**
  (or `pat connect ardop:///<GATEWAYCALL>`).
- **Expect:** your radio keys (TX light), the ARDOP session connects ("CONNECTED"),
  Pat exchanges messages, then disconnects; the radio un-keys. A message you sent
  appears in the Winlink web inbox (<https://www.winlink.org>).
- **Record:** gateway, frequency, SNR/quality reported, how many tries; see section 10.1
  for the sound levels if it does not connect.

### 7.3 ardopcf listens on all interfaces: check the firewall

ardopcf's host ports are 8515 (control) and 8516 (data). They bind on **all**
interfaces, not just localhost, so on a shared network anyone could connect to them.

- [ ] `ss -ltnp | grep -E ':(8515|8516)\b'`
- **Expect:** both ports listed, probably as `0.0.0.0:8515` / `0.0.0.0:8516` (or `*:`).
  **Record** exactly what it shows.
- [ ] The one Security choice: `amrron setup` -> **Pick categories** -> **Security** -> pick it, answer **yes** once.
  **Expect:** `sudo ufw status` says `Status: active`; the Wi-Fi MAC setting is saved
  (`/etc/NetworkManager/conf.d/99-amrron-mac.conf` exists, `wifi.cloned-mac-address=stable`); the Lynis report
  exists (`/var/log/lynis-report.dat`); Fail2ban is on only if an SSH server is installed. With `--yes`
  nothing is turned on and it says "Run 'amrron harden' to turn it on." `amrron harden --undo` restores all of it.
- [ ] Turn on the firewall: `amrron harden` (or `amrron setup` -> **Harden this system**) -> choose **UFW**
  (default deny incoming). Then `sudo ufw status verbose` and, from a **second computer on
  the same network**, `nc -vz <this-machine-ip> 8515`.
- **Expect:** `Status: active`, default `deny (incoming)`, **no** allow rule for 8515/8516;
  the other computer's `nc` times out or is refused, while Pat on this machine still connects
  to ardopcf (it uses `localhost:8515`, which UFW does not block). Undo test: the hardening
  menu's undo removes the rules (`sudo ufw status` returns to what it was).
- **Record:** whether 8515/8516 were reachable from the other machine before and
  after enabling UFW.

## 8. JS8Call heartbeat

- [ ] `amrron mode js8`; open JS8Call; check callsign and grid are already filled in
  (Settings -> General) and the radio is "Hamlib NET rigctl" at `127.0.0.1:4532`.
- [ ] Tune the JS8 frequency for your band (e.g. 14.078 MHz USB) and wait for a decode.
  Use the **HB** (heartbeat) button, with a dummy load or a real antenna.
- **Expect:** the radio keys within a few seconds of the transmit window, **un-keys**
  after about 15 seconds of JS8 normal speed, and your heartbeat appears on
  <https://pskreporter.info> (search your call) a few minutes later, or another
  station answers.
- **Record:** time to key, audio level (no ALC overdrive), whether the CAT frequency
  display followed the dial.

## 9. fldigi QSO

- [ ] `amrron mode fldigi`, open fldigi; confirm callsign, name and grid are set
  (Configure -> Operator) and the rig is Hamlib NET rigctl.
- [ ] Choose PSK31 on 14.070 MHz USB, call CQ (or answer a station).
- **Expect:** transmit keys the radio and sends clean PSK31; received text decodes;
  the macros contain your call and grid; the frequency follows the radio; the waterfall
  moves (the Digirig input level is not zero).
- **Record:** the contact (call, report), any CAT or sound issue.

## 10. VARA HF with a real zip (`amrron vara`)

Download the VARA HF zip yourself from <https://rosmodem.wordpress.com/> (the
installer will never fetch it). Install Wine first: `amrron setup --only wine` (`amrron vara` also offers to).

- [ ] `amrron vara --hf --zip ~/Downloads/<VARA zip name>.zip`
- **Expect:** it creates a Wine prefix under `~/.local/share/amrron/wine/vara`,
  installs the 32-bit pieces, unpacks the zip (it refuses a zip with `..` or links),
  runs the VARA installer window (click through it), then says the radio port COM1
  points at `/dev/radio-cat`, and adds an **AmRRON VARA HF** menu entry and a launcher
  `~/.local/share/amrron/bin/amrron-vara-hf`.
- **Record:** time taken, any Wine dialog that needed manual clicks.

### 10.1 COM mapping under HKLM and win7

- [ ] `WINEPREFIX=~/.local/share/amrron/wine/vara wine reg query 'HKLM\Software\Wine\Ports'`
  **Expect:** `COM1    REG_SZ    /dev/radio-cat`. (It is **HKLM**, not HKCU: if it only
  exists under HKCU the mapping is a no-op.)
- [ ] `WINEPREFIX=~/.local/share/amrron/wine/vara winecfg` -> Applications tab.
  **Expect:** Windows version **Windows 7**.
- [ ] `amrron mode winlink-vara`; start the VARA HF launcher; in VARA: Settings ->
  SoundCard (Digirig's card for input and output) and Settings -> VARA Setup -> TCP
  ports 8300/8301; PTT/COM: leave unset in VARA (Pat keys via rigctld).
- **Expect:** VARA's window opens without stealing focus on every redraw; its
  sound level meter moves when you receive; in Pat choose **varahf**, connect to a VARA
  gateway; VARA connects and exchanges mail; the radio keys through rigctld.
- **Record:** VARA version, which settings it needed, whether `fuser -v /dev/radio-cat`
  shows only `rigctld` while VARA runs (Wine must **not** hold the port).
- [ ] `amrron vara --undo` removes the prefix, launcher and menu entry. **Expect:**
  those are gone; your zip file is untouched.

### 10.2 Support files, VarAC, Winlink Express, a kept VARA

- [ ] After `amrron vara --hf`, `amrron log` shows whether mscomm32.ocx / mswinsck.ocx /
  mschrt20.ocx are in the prefix. **Record** them, and any "component missing" error VARA
  shows at start.
- [ ] `amrron vara --varac ~/Downloads/<VarAC installer>`. **Expect:** .NET 4.8 installs
  (long), a VarAC menu entry appears; tick Linux Compatible Mode; VarAC starts VARA and
  connects. **Record** whether VarAC needs anything beyond pdh_nt4.
- [ ] `amrron vara --winlink-express ~/Downloads/Winlink_Express_install_*.zip`.
  **Expect:** "Winlink Express is ready"; a VARA HF Winlink session connects with radio
  control off (VOX) or through rigctld.
- [ ] `amrron vara --hf --keep-version --zip <4.9.0 zip>`. **Expect:** a "VARA HF 4.9.0
  (Wine)" menu entry beside "VARA HF (Wine)"; both start (one at a time); both show under
  AmRRON · Winlink in the menu; `amrron doctor` lists VarAC, Winlink Express and the kept
  VARA with ticks; `amrron vara --undo` removes them all, menu entries and desktop
  shortcuts included.

## 11. Final health check

- [ ] `amrron doctor`  **Expect:** all green with the radio plugged in; exit 0.
- [ ] Unplug the radio and run it again. **Expect:** a red line "Radio device /dev/radio-cat
  is missing" with a Fix line; exit 1; plug back in, green again.
- [ ] `amrron update --check` **Expect:** says whether a newer version exists.
- [ ] `systemctl --user list-timers` shows amrron-update-check. With an older release checked
  out, `systemctl --user start amrron-update-check.service`: a desktop notice appears once,
  the Conky panel shows an **Update** row, and `amrron log --path` (in a terminal) prints the
  "is available" line. `amrron update --notify off` removes the timer.
- [ ] `amrron radio --undo` then `amrron doctor --journal`.  **Expect:** the radio's
  udev rule and group changes are gone from the journal list.
- **Record:** anything you would change about the wording of any message.

## 12. Desktop: menu, shortcuts, Vicinae, Hyper key, Conky

- [ ] Accept the desktop-shortcuts offer on Cinnamon. **Expect:** icons appear and open
  without an "untrusted" prompt.
- [ ] After installing two apps in different sections, the menu shows each section as its
  own left-column category named "AmRRON · …", grouped together; each app still shows in
  its usual category; searching "fldigi" finds it. xgps and xgpsspeed both appear under
  AmRRON · Maps and GPS. After `apt upgrade` of an apt app its AmRRON entry still opens
  the new version.
- [ ] Vicinae (Easy Install or `amrron setup --only vicinae`): Alt+Space opens and closes
  it, right away and after logging out and in; right-clicking a title bar still shows the
  window menu; Keyboard settings > Shortcuts > Custom shows "Vicinae (amrron)";
  `xdg-open vicinae://toggle` opens it. With a pre-made "Vicinae" shortcut on Super+Space,
  installing leaves yours alone and Alt+Space still opens the window menu.
- [ ] `amrron setup --remove vicinae`: Alt+Space opens the window menu again, the custom
  shortcut is gone, `~/.local/lib/vicinae` is gone.
- [ ] `amrron keys --hyper on`: keyd builds, the log shows "keyd check" before enabling;
  holding Caps Lock+T acts as Ctrl+Alt+Shift+Super+T (check with `xev`); a lone tap of Caps
  Lock does not open the menu; Shift still types capitals; after a reboot Caps Lock is still
  Hyper.
- [ ] `amrron keys --hyper off`: keyd stops first, Caps Lock types capitals again,
  `systemctl is-enabled keyd` says disabled, /etc/keyd/default.conf and
  /etc/systemd/system/keyd.service are gone.
- [ ] Conky: the AmCON row shows a level within a minute of login
  (`systemctl --user status amrron-amcon.timer`); Next net / Net time look right;
  uncomment CPU/Memory/Temp/Wi-Fi and check them (including `°C`).
- [ ] `garim` and `varim` from the menu and `arim` from a terminal in any folder start
  and show your callsign.
- [ ] Menu icons: after `amrron setup --only <id>` (or Easy Install), open the Cinnamon menu
  and look at each of the 12 entries that carry an icon. **Expect:** the picture shows (not a
  blank or "missing image" square) for: js8call-improved, data2g (network icon), commstat and
  commstatone (CommStat picture), mercury (Mercury picture), ragtime,
  ardopcf (TNC picture), qttermtcp, yaac, uad-ng (phone), adamant (chat) and tuta (mail).
  `ls ~/.local/share/icons/hicolor/*/apps/amrron-*.png` lists the files for the ones that use
  a project picture, and the same entry as a desktop shortcut shows the same icon.
  **Record:** any entry whose icon is missing or the wrong picture.
- [ ] Icons after an upgrade: on a machine installed with a version from before the icons,
  run `amrron update`. **Expect:** the menu entries now show their icons without installing
  anything again (log in again or run `gtk-update-icon-cache` only if the menu is stale), and
  QtTermTCP has a menu entry.
- [ ] `amrron setup --remove <id>` for one of them: its `amrron-<id>.png` files are gone.

## 12a. Setup without a callsign (NOCALL)

Use a machine (or a fresh user) with no saved callsign. Needs the radio apps installed.

- [ ] Run `amrron setup` and press Enter at the callsign and grid questions. **Expect:** a
  note that no callsign is set and the apps are listen-only; no Winlink question; setup
  carries on and finishes. `amrron user` says "Callsign: NOCALL (none yet: listen only)".
- [ ] JS8Call: open Settings. **Expect:** callsign NOCALL and auto-reply at startup OFF
  (`grep AutoreplyOnAtStartup ~/.config/JS8Call*.ini` says false).
- [ ] Run `amrron user --edit` and enter your real callsign. **Expect:** the JS8Call line now
  says true again (once: set it off yourself, run `amrron user --edit` again, and it stays
  off).
- [ ] Back to NOCALL. ARIM, gARIM and vARIM: `listen` and `enpingack` are FALSE (vARIM:
  `listen` OFF) in their ini files. With no grid, the grid line is commented out, and
  `amrron mode winlink-ardop` prints the note that ARIM, gARIM and vARIM send a made-up
  grid (DM65) when they transmit. Save a real call: the values return to TRUE (ON).
- [ ] Pat refusal: in Pat's config.json put `"ax25"` or `"ardop"` into `listen`, with no
  callsign. Run `amrron mode winlink-ardop`. **Expect:** "No callsign set, and Pat is set to
  transmit by itself", a Fix line, and nothing started. Empty `listen` (telnet may stay) and
  it starts.
- [ ] Dire Wolf (`amrron mode aprs`) with MYCALL NOCALL, radio connected. **Expect:** no
  beacon, no digipeating and no IGate: nothing keys the radio during ten minutes (watch the
  PTT light).
- [ ] `amrron grid <your grid>` and then `amrron grid --clear`. **Expect:** the second writes
  the apps again without a grid.

## 13. More radios and GPS time

- [ ] For each new USB radio on hand, run `amrron radio --detect` and report the by-id
  names (all new profiles are untested).
- [ ] A serial-CAT radio (FT-817/857/897 or IC-718) on a Digirig: the radio does not key
  while `amrron mode ft8` runs idle (RTS held low), `amrron test` keys and unkeys it, and
  the frequency reads.
- [ ] Other radio: pick a radio from the Hamlib search on a real terminal.
- [ ] GPS time: `grep confdir /etc/chrony/chrony.conf`, then `amrron grid --gps-time` with
  a u-blox GPS, go offline, wait about 5 min. **Expect:** `chronyc sources` shows `#* NMEA`;
  `amrron doctor` shows "Clock is on time (set from the GPS…)". Then
  `amrron grid --gps-time-off` restores /etc/default/gpsd.

## 14. ARDOP keying, Tri-Mode, ARDOP screen, Pat helpers

- [ ] `amrron mode winlink-ardop` with a CAT radio: in ARIM or gARIM, connect or beacon.
  **Expect:** the radio keys and unkeys, `systemctl --user status amrron-ardop-cat` is
  active; Pat over ARDOP keys only once (no double keying) and still QSYs. Repeat with an
  RTS (Digirig) radio.
- [ ] During an ARDOP transmit, `pkill -9 ardopcf`. **Expect:** the radio is back on
  receive within about 1 s and `journalctl --user -u amrron-ardop` shows the restart. Same
  with `systemctl --user kill -s KILL amrron-ardop-cat` (the bridge): the radio un-keys and
  both come back.
- [ ] `systemctl --user kill -s KILL amrron-rigctld`: ardop-cat, ardop and pat come back by
  themselves within about 10 s.
- [ ] `amrron mode trimode` (with a CM108/Digirig, and with an IC-7300): fldigi, JS8Call
  and ardopcf all decode at once with no pavucontrol changes, and each transmits on its
  own. `pactl list source-outputs` shows ardopcf on the radio's source, not the laptop
  microphone. Afterwards `amrron mode fldigi` uses the direct card again.
- [ ] `amrron mode gui` is refused with the firewall off and works with it on (opens the
  ARDOP screen). From another LAN machine, port 8514 is blocked. Then
  `sudo ufw allow 9999/tcp` and `systemctl --user restart amrron-ardop`: `ss -ltn` shows no
  listener on 8514, the journal says "left off", and `amrron doctor` reports the screen as
  a problem. `amrron mode gui` again opens it. Repeat in Tri-Mode.
- [ ] `amrron mode packet`, then `sudo kissattach /tmp/kisstnc radio` and `axcall` work.
- [ ] `amrron pat aliases`: picked gateways show in Pat's Connect list after the restart,
  and the rig QSYs to the alias frequency. `amrron pat lan on`: a phone on the LAN opens
  Pat; `amrron pat lan off` closes it.

## 15. Backup, restore, keys, key-only SSH

- [ ] Key-only SSH: on a machine with openssh-server, add a key from a second computer
  (`ssh-copy-id`), run `amrron harden`, choose key-only SSH. **Expect:** a new login with
  the key works, `ssh -o PubkeyAuthentication=no user@host` is refused, and
  `amrron harden --undo` brings password login back. If the key login fails:
  `sudo rm /etc/ssh/sshd_config.d/00-amrron-key-only.conf && sudo systemctl reload ssh`.
- [ ] `amrron backup`, change a setting in fldigi, `amrron restore <file>`. **Expect:** the
  setting is back and the pre-restore copy is listed. Restore the backup on a second, fresh
  Mint machine with a different user name.
- [ ] Restore a backup whose authorized_keys has a new key. **Expect:** the fingerprint
  shown matches `ssh-keygen -lf` on the other computer; answering no leaves the file
  unchanged.
- [ ] Back up straight to a FAT32 USB stick (`amrron backup --output /media/$USER/STICK`).
  **Expect:** the privacy warning appears and the file restores. Press Ctrl+C during a
  backup to the stick: nothing is left on it.
- [ ] `amrron keygen otp`: print it. **Expect:** one page per pad page.

## 16. Android phone (`amrron android`)

Run every step on each phone you have (Moto G Power 2026, Moto G Play 2024, Moto G 2025,
Samsung A16 5G; any other phone counts as untested).

- [ ] Each step of `amrron android` on a real phone: reset, Test DPC (QR code drawn in the
  terminal), Obtainium, debloat, ATAK with plugins, finish. **Record:** the model strings
  and `ro.boot.hardware.sku`, the `dumpsys device_policy` text, the recovery keys and QR
  taps on the Samsung, and how many packages the phone refused to disable.
- [ ] Before saying yes to debloat, check `pm list packages -f` (modules under /apex/),
  `cmd overlay list` and plan.tsv: nothing Android needs is in the plan. **Record:** the output
  of `adb shell cmd package query-activities --brief --components --user 0 -a
  android.intent.action.MAIN -c android.intent.category.HOME` (and the same with
  `-a android.intent.action.SET_WALLPAPER`): one `package/class` line each, which is what
  the debloat step reads to keep the home screen and the wallpaper pickers.
- [ ] Steps 2 and 4: with the phone plugged in by USB, the brand is found and the question is skipped.
- [ ] Step 8 with HeliBoard installed but not the keyboard: it is switched on and set by itself
  (`ime list -a -s` shows its id). **Record:** the id, and whether a Samsung needs the manual steps.
- [ ] Step 11: the three PGP keys are always copied. With OpenKeychain installed, each key opens
  its import screen (a file:// link to /sdcard). **Record:** per Android version, whether
  OpenKeychain can read the file or shows an error (then the manual steps are the way).
- [ ] Step 7 with Aurora Store installed: MeshCore and NXP TagWriter each open on their Aurora
  Store page; Install, then Check again says installed.
- [ ] The QR step: maximise the terminal first; the whole code (67 columns, 33 lines) fits
  and the next-steps lines show under it.
- [ ] After debloat and a reboot, with and without a SIM: the emergency-calling screen opens
  from the Phone app and from the lock screen's "Emergency call"; IMS registers
  (`*#*#4636#*#*` > Phone info, or `adb shell dumpsys telephony_ims`). Never place a real
  911 call. With Google Play services off, place a test call and send an SMS after the
  reboot; Settings opens; Obtainium installs an app; the wallpaper can still be changed.
- [ ] GPS outdoors: note the time to first fix (especially on the G Play 2024).
- [ ] ATAK-CIV 5.6.x starts, the UV-CORE plugin loads, KML files show, and
  `amrron android --restore --all` turns everything back on.

## 17. AmRRON catalog: CHIRP, Reticulum, Mercury, gateways

- [ ] `amrron user --set-amrronnet` with AmRRON's values. **Expect:** `rnstatus` shows
  AmRRONNet up; `systemctl --user status amrron-rnsd` is active. A first `amrron setup`
  offers the same two hidden questions after the Winlink password.
- [ ] `findvara` lists VARA gateways after `getvaralist`; `systemctl --user list-timers`
  shows amrron-gatewaylist.
- [ ] `amrron setup --only mercury`. **Expect:** the **Mercury Modem** window opens from the
  menu (AmRRON · Winlink) and `~/.config/mercury/mercury.ini` exists. With `[ptt] method =
  hamlib`, `hamlib_model = 2`, `device = 127.0.0.1:4532` and a mode running, Mercury keys
  the radio and `fuser /dev/radio-cat` shows only rigctld. This is the only test
  of the window build (Go 1.26.9 toolchain download + private Hamlib link): it cannot run
  under emulation. If it fails, the install still says the modem is in place.
- [ ] CHIRP (Flatpak) reads a radio over the programming cable (dialout group).
- [ ] PFTE opens from the menu (AmRRON · Security) and is offered as a desktop shortcut.
- [ ] CommStat One starts on a first install (welcome marquee, no old traffic).

## 18. AmRRON PGP keys and OpenTAK Server

- [ ] `gpg --list-keys 746B4CCADD91BC56B13CBEEC3BE272DAF3511842` (and the other two) lists
  AmRRON's keys. Kleopatra (Flatpak) lists all three, with no "gpg-agent is older"
  warning. PGPony's key list shows the three after installing PGPony.
- [ ] `amrron setup --only opentakserver`, reboot. **Expect:**
  `sudo systemctl status opentakserver eud_handler_ssl cot_parser mediamtx` all running
  (MediaMTX crashed only under emulation); `eud_handler` is absent until `plain on`.
  https://localhost loads; `amrron opentak password` logs in.
- [ ] An Android phone with ATAK enrolls on port 8089 with a web-created user and shows its
  position on the web map; iTAK too if possible.
- [ ] `ss -ltn`: 1883 and 5672 on 127.0.0.1 only. Note whether noble's `epmd.socket` is
  active (information only).
- [ ] From a phone on the LAN: `mosquitto_sub -h <ip> -p 8883 --insecure -t '#'` with no
  user is refused; Meshtastic or MQTT clients with an OpenTAK web user still log in on 8883.
- [ ] `curl -sk -o /dev/null -w '%{http_code}' -X POST https://<ip>/api/rabbitmq/auth`
  returns 403.
- [ ] With ufw off, `amrron opentak plain on` is refused (fix: `amrron harden`).
- [ ] `amrron opentak plain on`, then `plain off`. **Expect:** afterwards
  `ss -ltn | grep -E ':8080|:8088'` is empty (Pat's 127.0.0.1:8080 aside).
- [ ] With ufw on and `amrron opentak firewall`: a phone still connects; `sudo ufw status`
  shows 6 LAN rules (9 with plain on); `amrron doctor` shows the OpenTAK firewall line OK.
- [ ] Remove OpenTAK Server (setup, untick). **Expect:** nginx's default page is back on
  port 80 and `~/ots` still exists.

## 19. MeshCore flashing (`amrron meshcore`)

Needs one **ESP32 board** (e.g. Heltec V3) and one **nRF52 board** (e.g. RAK4631 or
T-Echo), each with a USB data cable. Keep the FT-891 + Digirig plugged in the whole time.
Install the tools first: `amrron setup --only meshcore-tools`.

- [ ] `amrron meshcore list`. **Expect:** about 110 boards with chip and roles; no room
  server anywhere.
- [ ] Offline first: `amrron meshcore download --all`, then turn Wi-Fi off / unplug the
  network for every step below. **Expect:** "Saved N file(s)", files under
  `~/.local/state/amrron/meshcore/<version>/`.
- [ ] ESP32, Companion Bluetooth, wiped first: `amrron meshcore`, search the board, pick
  "Companion, Bluetooth", answer **y** to "Wipe the board completely first?", confirm.
  **Expect:** the port offered is the board's, never the Digirig's (`/dev/radio-cat`);
  "Checking which chip" then erase, then write; the MeshCore phone app finds the board
  over Bluetooth and pairs with PIN 123456. **Record:** ______
- [ ] ESP32, Companion USB, then Repeater, non-interactive:
  `amrron meshcore flash --board "<name>" --role companion-usb` and then `--role repeater`.
  **Expect:** no questions; for the repeater, `picocom -b 115200 <port>` answers `ver`.
- [ ] ESP32 wrong board: flash it as a board with a different chip (e.g. "Xiao C3" on a
  Heltec V3). **Expect:** refused before writing ("has an ESP32-S3 chip, but this firmware
  is for ESP32-C3"); the board still runs its firmware.
- [ ] `--port /dev/radio-cat` (or the Digirig's by-id name). **Expect:** refused: "your
  radio's control (CAT) port"; `amrron test` still keys the radio afterwards.
- [ ] ESP32 with native USB (T-Deck, Xiao S3, Heltec V4...) with `--erase`. **Expect:** if
  the board comes back under another `/dev/serial/by-id` name after the erase, the command
  says "The board came back as ...", reads the chip again, and writes to the new port. A
  board that keeps its port is used once it has dropped off USB and come back (or after 2 s
  if it never drops off). **Record:** the port name before and after, and whether it dropped
  off: ______
- [ ] ESP32 with native USB and `--erase` while a SECOND MeshCore board is plugged in.
  **Expect:** if the first board's port changes, the second board is never written ("cannot
  be told apart ... Nothing was written"); otherwise the first board is flashed.
- [ ] A Heltec or other board with a CH340/CP2102 chip while the radio's cable uses the same
  chip. **Expect:** the board's port is not offered and the fix says to unplug the radio's
  cable while flashing; with the radio's cable unplugged, the board flashes.
  **Note:** if the radio's /dev/radio-cat rule matches only by vendor:product, udev can give
  /dev/radio-cat to the board while the radio's cable is unplugged; then the board is still
  refused (fail-closed). **Record** whether that happened: ______
- [ ] ESP32 `--erase` with `--port /dev/ttyACM0` (raw tty) while a USB GPS is plugged in.
  **Expect:** the board is found again only on its own USB port; if it does not come back
  there, "Nothing was written" and no other device is opened.
- [ ] A RAK4631 (Board-ID `WisBlock-RAK4631-Board`, not "nRF52"). **Expect:** accepted
  and flashed.
- [ ] Put an nRF52 board in bootloader mode BEFORE running the command, then run it with
  `--board/--role`. **Expect:** that drive is not used; "already mounted ... --drive".
  Interactively, the command asks whether that drive is the board.
- [ ] A dual-port radio cable (FT-991A/FT-710/FTDX10, CP2105) plugged in. **Expect:**
  neither of its two ports is offered; `--port` with either is refused.
- [ ] A T-Echo or Wio Tracker L1 with `--erase` (eraser from flasher.meshcore.io).
  **Expect:** the QSPI eraser is copied, then the firmware.
- [ ] nRF52, Companion Bluetooth with `--erase`: when told, double-tap RESET. **Expect:**
  the drive is found, MeshCore's eraser is copied, the board restarts, the drive comes back
  (double-tap again if it does not), the firmware is copied; the phone app pairs.
  **Record:** drive name and the Board-ID line shown: ______
- [ ] nRF52 Repeater without `--erase`. **Expect:** works; `picocom` console answers.
- [ ] Unplug the network cable and run a flash for a board you did not download
  individually but which `download --all` saved. **Expect:** no download attempted.
- [ ] `amrron doctor`. **Expect:** "MeshCore flashing tools are ready; saved firmware is
  <version>, matching the list".
- [ ] With ModemManager running (`systemctl status ModemManager`), the ESP32 flash shows the
  ModemManager warning and still succeeds.

## Result

| Section | Pass / fail | Notes |
|---|---|---|
| 1 Bootstrap | | |
| 2 gum menus | | |
| 3 Easy Install + Conky | | |
| 4 Radio + test | | |
| 5 rigctld ownership | | |
| 6 Sound devices | | |
| 7 Winlink ARDOP + ports | | |
| 8 JS8Call | | |
| 9 fldigi | | |
| 10 VARA | | |
| 11 Doctor | | |
| 12 Desktop + menu icons | | |
| 12a No callsign (NOCALL) | | |
| 13 More radios + GPS time | | |
| 14 ARDOP keying, Tri-Mode, Pat | | |
| 15 Backup + SSH | | |
| 16 Android | | |
| 17 AmRRON catalog | | |
| 18 PGP keys + OpenTAK | | |
| 19 MeshCore flashing | | |

The spec's success test is passed when sections 1, 3, 4, 5, 7.1 and 7.2 pass on the FT-891 + Digirig.
