# shellcheck shell=bash
# shellcheck disable=SC2016
# (SC2016: the `build` strings below are single-quoted on purpose. $PREFIX,
#  $DESTDIR and $(nproc) must reach the build shell unexpanded.)
#
# The app catalog: every program the installer knows how to install.
# This file is read by lib/catalog.sh; it is sourced, never run by itself.
#
# HOW TO ADD AN APP
#   1. Add a `# source: <official page>` comment on the line directly above.
#   2. Add an `app <id> field=value ...` call (fields are explained below).
#   3. If a program needs special steps, add a section under the
#      "# === Overrides ===" marker further down (see "OVERRIDES").
#   4. Run `tests/run.sh unit` and `tests/run.sh lint`.
#
# FIELDS (write them as field="value"; quote anything with spaces)
#   name         Name shown to the user.                                   (required)
#   cat          Menu group. One of the catdesc lines below.               (required)
#   platform     Which kind of station the app belongs to, for the
#                "Easy Install" choices: hf-digital, hf-data, winlink,
#                packet, mesh, messaging, email, fileshare, sdr, or none
#                (helper apps that are only installed as a dependency).    (required)
#   easy         yes = included in Easy Install. no = only on request.     (required)
#   method       How it is installed. One of:                              (required)
#                  apt       a package from Linux Mint's own software list
#                  deb       a .deb file downloaded from the author
#                  appimage  a single-file app downloaded from the author
#                  tarball   a ready-made .tar.gz downloaded from the author
#                  source    a source-code .tar.gz, built on this computer
#                  pipx      a Python app from PyPI, kept in its own folder
#                  apt-repo  the author's own apt repository (key is pinned)
#                  flatpak   a Flatpak from Flathub (installed for you only)
#                  bookmark  just a web-browser bookmark
#                  config    no generic install: the override section does it
#   desc         One plain-English sentence about what the app is for.     (required)
#   deps         Other app ids that must be installed first (space-separated).
#   bin          Name of the main program (used to tell if it is installed).
#   pkg          apt/pipx/flatpak package name(s). For a .deb: its package
#                name, so the installer can ask dpkg whether it is installed.
#   ver          Version we install. {ver} inside url/build is replaced by it.
#                Needed for deb, appimage, tarball, source, script and pipx.
#   url          Where the file is downloaded from. Use https:// only.
#   sha256       The file's SHA-256 checksum (64 hex characters). It was
#                computed from the real download, never copied from a web
#                page. A changed download fails the install instead of
#                being trusted. (SDR++ nightly is the one `float` exception.)
#   allow_float  yes = permit sha256=float (a build that changes daily).
#   build        Source apps: shell commands that build and install into
#                $PREFIX using $DESTDIR (a staging folder), e.g.
#                  ./configure --prefix=$PREFIX && make -j$(nproc) &&
#                  make install DESTDIR=$DESTDIR
#                The installer then copies the result to /opt/<id>-<ver>
#                and links it into /usr/local with GNU stow.
#   build_deps   apt packages needed only to build a source app.
#   stow_only    Source apps: link ONLY these top-level folders (e.g. "bin")
#                into /usr/local; everything else stays private in /opt/<id>-<ver>.
#                Hamlib uses it so programs that need the system's own Hamlib
#                library keep it.
#   i386         yes = the app is a 32-bit program, so the installer first
#                turns on 32-bit (i386) packages.
#   core         yes = always installed, never optional.
#   note         Extra advice shown next to the app.
#   key_url, key_fpr, sources   apt-repo only: signing key address, its
#                full 40-character fingerprint, and the .sources text.
#   menu         Section of the AmRRON folder in the app menu (lib/menu.sh) when it
#                should not follow `cat`: digital, winlink, packet, rig, sdr, mesh,
#                programming, propagation, maps, comms, email, security, utilities.
#   icon         Menu icon for an entry the installer writes itself (AppImages,
#                Python/Java apps, Mercury, QtTermTCP...): a PNG file name in
#                assets/icons (AmRRON's images, installed into your icon theme as
#                amrron-<id>), or a stock icon name such as network-wireless.
#
# OVERRIDES
#   When one app needs special steps, define functions named
#   <id>::install, <id>::check, <id>::remove (and optionally <id>::configure,
#   which runs after a successful install). `check` must return 0 when the
#   app is installed. Any function you define must name a real app id.
#   An override that downloads something must still pin it with a SHA-256
#   checksum (or a git commit) and must never pipe a download into a shell.

# --- Categories (one line each, beginner wording) ---------------------------
catdesc digital "Programs that turn your computer's sound card into a radio modem (FT8, JS8, keyboard modes)."
catdesc winlink "Send and receive email over radio, with no internet needed."
catdesc packet "Packet radio and APRS: small data messages and position reports over VHF/UHF."
catdesc sdr "Software-defined radio receivers that listen to the airwaves through a USB dongle."
catdesc mesh "Off-grid messaging networks that hop from radio to radio."
catdesc programming "Load channels and settings into your handheld and mobile radios."
catdesc propagation "Predict which bands will work, and when."
catdesc comms "Everyday communication tools: chat, voice and video."
catdesc email "Email and calendar programs."
catdesc security "Password, encryption and privacy tools."
catdesc utilities "Helpers that other radio programs rely on, like GPS and rig control."
catdesc desktop "Desktop look, clocks and conveniences for your radio station."

# --- Radio libraries and helpers --------------------------------------------

# source: https://github.com/Hamlib/Hamlib/releases/tag/4.7.2
app hamlib \
  name="Hamlib" cat=utilities platform=none easy=yes \
  method=source ver=4.7.2 bin=rigctl stow_only=bin \
  url="https://github.com/Hamlib/Hamlib/releases/download/{ver}/hamlib-{ver}.tar.gz" \
  sha256=ae1fcf2dbc80ea0786ea8f047b09399c3f7737d1930442f61a031708ed33e88f \
  build_deps="build-essential pkg-config libusb-1.0-0-dev libltdl-dev libreadline-dev libxml2-dev" \
  build='./configure --prefix=$PREFIX && make -j$(nproc) && make install DESTDIR=$DESTDIR' \
  desc="Rig-control library that lets radio programs talk to your transceiver (rigctl, rigctld)." \
  note="Version 4.7.2, newer than Linux Mint's. Kept private in /opt: only rigctl/rigctld are added to your commands, so apps that use Linux Mint's own Hamlib (like JS8Call) are not disturbed. fldigi, flrig and Mercury are built against it."

# --- Digital modes -----------------------------------------------------------

# source: https://www.w1hkj.org/files/fldigi/
app fldigi \
  name="fldigi" cat=digital platform=hf-digital easy=yes deps="hamlib" \
  method=source ver=4.2.13 bin=fldigi \
  url="https://www.w1hkj.org/files/fldigi/fldigi-{ver}.tar.gz" \
  sha256=a1e8d990359ce9c0cce3ceb5116fd0cf72c95528969766898640ca6ca2dba8d4 \
  build_deps="build-essential pkg-config libfltk1.3-dev libpng-dev libjpeg-dev libsamplerate0-dev libsndfile1-dev portaudio19-dev libpulse-dev libasound2-dev libxft-dev libxinerama-dev libxcursor-dev libxfixes-dev libxrender-dev libx11-dev libfontconfig1-dev libudev-dev libusb-1.0-0-dev gettext" \
  build='export PKG_CONFIG_PATH=/opt/hamlib-4.7.2/lib/pkgconfig LDFLAGS=-Wl,-rpath,/opt/hamlib-4.7.2/lib && ./configure --prefix=$PREFIX && make -j$(nproc) && make install DESTDIR=$DESTDIR' \
  desc="Multimode soundcard modem: PSK31, RTTY, Olivia, MFSK and more. Also installs flarq for file transfer." \
  note="Built from source (Linux Mint's version is about ten releases old). Includes flarq."

# source: https://www.w1hkj.org/files/flrig/
app flrig \
  name="flrig" cat=digital platform=hf-digital easy=yes deps="hamlib" \
  method=source ver=2.0.13a bin=flrig \
  url="https://www.w1hkj.org/files/flrig/flrig-{ver}.tar.gz" \
  sha256=bdebf4d7e92308efb4344c8a378bce5b50e08f1afd2c7e3aef936ccf82574ac9 \
  build_deps="build-essential pkg-config libfltk1.3-dev libpng-dev libjpeg-dev libxft-dev libxinerama-dev libxcursor-dev libxfixes-dev libxrender-dev libx11-dev libfontconfig1-dev libudev-dev libusb-1.0-0-dev gettext" \
  build='export PKG_CONFIG_PATH=/opt/hamlib-4.7.2/lib/pkgconfig LDFLAGS=-Wl,-rpath,/opt/hamlib-4.7.2/lib && ./configure --prefix=$PREFIX && make -j$(nproc) && make install DESTDIR=$DESTDIR' \
  desc="Controls your radio's frequency, mode and power from the computer, and works with fldigi." \
  menu=rig \
  note="Built from source (Linux Mint's version cannot talk to newer radios)."

# source: https://packages.ubuntu.com/noble/flwrap
app flwrap \
  name="flwrap" cat=digital platform=hf-data easy=yes \
  method=apt pkg=flwrap bin=flwrap \
  desc="Wraps a file with a checksum so it can be sent over fldigi and checked on arrival."

# source: https://www.w1hkj.org/files/flmsg/
app flmsg \
  name="flmsg" cat=digital platform=hf-data easy=yes \
  method=source ver=4.0.24 bin=flmsg \
  url="https://www.w1hkj.org/files/flmsg/flmsg-{ver}.tar.gz" \
  sha256=93340798d0f9ccafc7cb8d19d1146cb67279c79723c436b1d25da276399e0694 \
  build_deps="build-essential pkg-config libfltk1.3-dev libpng-dev libjpeg-dev libxft-dev libxinerama-dev libxcursor-dev libxfixes-dev libxrender-dev libx11-dev libfontconfig1-dev gettext" \
  build='export CXXFLAGS="-O2 -include pthread.h" && ./configure --prefix=$PREFIX && make -j$(nproc) && make install DESTDIR=$DESTDIR' \
  desc="Fill in standard message forms (ICS-213, radiograms and more) and send them with fldigi." \
  note="Built from source (one release newer than Linux Mint's). The build adds a missing pthread header the author's code forgot."

# source: https://www.w1hkj.org/files/flamp/
app flamp \
  name="flamp" cat=digital platform=hf-data easy=yes \
  method=source ver=2.2.14 bin=flamp \
  url="https://www.w1hkj.org/files/flamp/flamp-{ver}.tar.gz" \
  sha256=db8f7dd481db7661c80d7afaa43b044360ee6072d3f3faa1f362b1043a421cb2 \
  build_deps="build-essential pkg-config libfltk1.3-dev libpng-dev libjpeg-dev libxft-dev libxinerama-dev libxcursor-dev libxfixes-dev libxrender-dev libx11-dev libfontconfig1-dev gettext" \
  build='./configure --prefix=$PREFIX && make -j$(nproc) && make install DESTDIR=$DESTDIR' \
  desc="Send one file to many stations at once, with automatic repeats for the pieces they miss." \
  note="Built from source (Linux Mint's version is behind)."

# source: https://amrron.com/amrron-forms/
app amrron-forms \
  name="AmRRON Forms" cat=digital platform=hf-data easy=yes \
  method=config ver=5.0-20241127 \
  url="https://amrron.com/wp-content/uploads/2023/02/V5.0-Forms_27Nov2024-1.zip" \
  sha256=9b76a507c113a3e4230dea548ad39950659447e47cbe212cd72828fd1f8f5aff \
  desc="AmRRON's STATREP, SITREP and SPOTREP report forms for flmsg." \
  note="Downloaded from amrron.com when you install; not stored in this project."

# source: https://amrron.com/communications-resources/
app amrron-library \
  name="AmRRON reference library" cat=digital platform=none easy=yes \
  method=config \
  desc="Browser bookmarks to AmRRON's forms, white papers, net schedule, AmCON level and a grid-square map." \
  note="Links only: the pages stay on amrron.com (and arrl.org for the map), so you always read the current version."

# source: https://gitlab.com/amrron/flmsg-viewer
app flmsgviewer \
  name="FLMsg Viewer" cat=digital platform=hf-data easy=yes \
  method=config ver=3.8 bin=flmsgviewer \
  url="https://gitlab.com/amrron/flmsg-viewer.git" \
  desc="Browse, tag and search the flmsg messages and forms you have received." \
  note="AmRRON's own tool, installed from a fixed, checked version of its source."

# source: https://github.com/js8call/js8call/releases/tag/v2.3.1
app js8call \
  name="JS8Call" cat=digital platform=hf-digital easy=yes \
  method=deb ver=2.3.1 pkg=js8call bin=js8call \
  url="https://github.com/js8call/js8call/releases/download/v{ver}/js8call_{ver}_amd64.deb" \
  sha256=5ff3622e52867a4c3e4683aa438c0fa430191b5ec7baafe3e4d923ce2257eecd \
  desc="Keyboard-to-keyboard messaging over HF that works in weak signals." \
  note="The author asks every JS8Call user to join the JS8Call group at https://groups.io/g/js8call, where news, updates and help are posted."

# source: https://github.com/JS8Call-improved/JS8Call-improved/releases/tag/v3.0.3
app js8call-improved \
  name="JS8Call Improved" cat=digital platform=hf-digital easy=no \
  method=appimage ver=3.0.3 \
  url="https://github.com/JS8Call-improved/JS8Call-improved/releases/download/v{ver}/JS8Call-v{ver}-x86_64.AppImage" \
  sha256=3f89bd821f281c59a9384c08a3ad783ea3b9ac6abf319ce6c0d881c2ecc6e6cd \
  icon=network-wireless \
  desc="The newer community fork of JS8Call (version 3), as a single-file app." \
  note="Use this OR JS8Call, not both: they share the same settings folder and would fight over it. CommStat is tested with the original."

# source: https://commstat.app/downloads.php
app commstat \
  name="CommStat" cat=digital platform=hf-digital easy=yes \
  method=config ver=6.2 bin=commstat \
  url="https://commstat.app/downloads/commstat-{ver}.zip" \
  sha256=299e79e0b1b53f808f06e31e98f12e5c7dac2f21845b7f2c9d5411bb8010bf6e \
  icon=commstat-256.png \
  desc="Map and log of STATREP and message traffic heard through JS8Call." \
  note="Downloaded from commstat.app when you install; not stored in this project."

# source: https://github.com/W5DMH/commstatone
app commstatone \
  name="CommStat One" cat=digital platform=hf-digital easy=no \
  method=config ver=20231015 bin=commstatone \
  url="https://github.com/W5DMH/commstatone.git" \
  icon=commstat-256.png \
  desc="The older CommStat for JS8Call net and STATREP traffic." \
  note="Not updated since 2023. Prefer CommStat unless your group still uses this one."

# source: https://wsjtx.github.io/wsjtx/
app wsjtx \
  name="WSJT-X" cat=digital platform=hf-digital easy=yes \
  method=deb ver=3.0.2 pkg=wsjtx bin=wsjtx \
  url="https://github.com/WSJTX/wsjtx/releases/download/v{ver}/wsjtx-{ver}-linux-x86_64.deb" \
  sha256=a0a00ebb74f2159b45930be1b2694b22f1a83a802622cd1d2edacb7c11e80e15 \
  desc="FT8, FT4 and WSPR: weak-signal contacts that work when almost nothing else does."

# source: https://github.com/Rhizomatica/mercury/releases/tag/v1.9.28
app mercury \
  name="Mercury" cat=winlink platform=winlink easy=no deps="hamlib" \
  method=source ver=1.9.28 bin=mercury \
  url="https://github.com/Rhizomatica/mercury/archive/refs/tags/v{ver}.tar.gz" \
  sha256=f8632866368221e71f73f43433c0cbd08bc214ff3f402c39255a6d4d80276880 \
  build_deps="build-essential pkg-config libasound2-dev libpulse-dev make golang-go libgl1-mesa-dev xorg-dev libwayland-dev libxkbcommon-dev" \
  build='export PKG_CONFIG_PATH=/opt/hamlib-4.7.2/lib/pkgconfig LDFLAGS="-L/opt/hamlib-4.7.2/lib -Wl,-rpath,/opt/hamlib-4.7.2/lib" && make -j$(nproc) && make install prefix=$PREFIX DESTDIR=$DESTDIR && { ( export GOTOOLCHAIN=go1.26.9 GOFLAGS="-modcacherw -mod=readonly" GOSUMDB=sum.golang.org GONOSUMDB= GONOSUMCHECK= GOPRIVATE= GOINSECURE= GOPATH="$PWD/.go" GOCACHE="$PWD/.gocache" && make fyne-ui && install -D -m 755 mercury-ui $DESTDIR$PREFIX/bin/mercury-ui ) || echo "amrron: the Mercury window could not be built (see above); the modem itself is installed." >&2; }' \
  icon=mercury-64.png \
  desc="Open-source HF data modem with error correction, used by the HERMES emergency network." \
  note="New and still changing quickly; both stations need the same version. Also tries to build Mercury's window (Mercury Modem in the menu); if that part fails, the modem is still installed and runs as: mercury. Your settings go in ~/.config/mercury/mercury.ini, created once from Mercury's example: set your sound card there or in the window. For PTT set [ptt] method = hamlib, hamlib_model = 2 (NET rigctl) and device = 127.0.0.1:4532, and start a mode with rigctld first ($XX_PREFIX mode); or keep method = none with VOX. Never point Mercury at /dev/radio-cat: rigctld owns that port. If you also run VARA, give one of them other ports. The build downloads the Go 1.26.9 compiler and Mercury's window libraries, each checked by Go against Mercury's go.sum and Go's checksum database."

# source: https://github.com/RFnexus/modem73/releases/tag/v2.5.0
app modem73 \
  name="Modem 73" cat=digital platform=hf-data easy=no \
  method=deb ver=2.5.0 pkg=modem73 bin=modem73 \
  url="https://github.com/RFnexus/modem73/releases/download/v{ver}/modem73_{ver}_debian-12_amd64.deb" \
  sha256=f9d3dbf4d469b189dc715fbc0d481e85e3bd6332ac3f436dd20790de9a0392f1 \
  desc="Soundcard data modem (OFDM) for HF, VHF and UHF, with a Reticulum interface." \
  note="Built by the author for Debian 12, not for Linux Mint; it is tested here but not guaranteed."

# source: https://github.com/arodland/Data2G/releases/tag/v0.6.2
app data2g \
  name="Data2G" cat=digital platform=hf-data easy=yes \
  method=appimage ver=0.6.2 \
  url="https://github.com/arodland/Data2G/releases/download/v{ver}/data2g-{ver}-linux-x86_64.AppImage" \
  sha256=5ed5d7e7ed22a04dbdad0daa4256e6518510b18fc80e2135e6da552c2994d5e6 \
  icon=network-wireless \
  desc="HF data modem for sending files and messages between stations." \
  note="Very new and changing fast."

# source: https://github.com/baitisj/ragtime/releases/tag/v0.6.0-beta
app ragtime \
  name="Ragtime" cat=digital platform=hf-data easy=yes deps="data2g" \
  method=config ver=0.6.0-beta bin=ragtime \
  url="https://github.com/baitisj/ragtime/releases/download/v{ver}/ragtime-appimage-x86_64.zip" \
  sha256=6bb219de54a0ad376b64a318e7c3fe04ea34bdf757cf31c26595d9d6d6728f69 \
  icon=ragtime.png \
  desc="Chat and file-transfer program that runs over Data2G." \
  note="Beta software."

# source: https://github.com/drowe67/freedv-gui/releases/tag/v2.4.1
app freedv \
  name="FreeDV" cat=digital platform=hf-digital easy=no \
  method=appimage ver=2.4.1 \
  url="https://github.com/drowe67/freedv-gui/releases/download/v{ver}/FreeDV-{ver}-x86_64.AppImage" \
  sha256=469a9ffeefb700996676f815255837ae25a0134b3409280f16b23bc7ef3d7356 \
  icon=audio-input-microphone \
  desc="Digital voice for HF: clear, noise-free speech through your sound card and radio." \
  note="Pick your radio interface's sound card in FreeDV's Audio settings. For rig control, choose Hamlib 'NET rigctl' at 127.0.0.1:4532 while a mode with rigctld is running."

# --- Winlink and packet ------------------------------------------------------

# source: https://github.com/la5nta/pat/releases/tag/v1.1.0
app pat \
  name="Pat" cat=winlink platform=winlink easy=yes deps="jq" \
  method=deb ver=1.1.0 pkg=pat bin=pat \
  url="https://github.com/la5nta/pat/releases/download/v{ver}/pat_{ver}_linux_amd64.deb" \
  sha256=9333aca06e66d42fdf21de48622e14f431e12602c5c69273658a2ee29a6ea9f3 \
  desc="Winlink email client you use from a web page or the terminal." \
  note="Version 1.1.0; Linux Mint ships the much older 0.15."

# source: https://github.com/pflarue/ardop/releases/tag/1.0.4.1.3
app ardopcf \
  name="ardopcf" cat=winlink platform=winlink easy=yes \
  method=config ver=1.0.4.1.3 bin=ardopcf \
  url="https://github.com/pflarue/ardop/releases/download/{ver}/ardopcf_amd64_Linux_64" \
  sha256=caf256ca1138ea992323bf8c6729a06aaaacb1b62181d0a7b2abba3dffaa9ad8 \
  icon=tnc_icon-128.png \
  desc="ARDOP modem (TNC): the sound-card modem Pat uses for Winlink over HF."

# source: https://gist.github.com/km4ack/7af44d08d95215da45be3e69decf6def
app findardop \
  name="findardop" cat=winlink platform=winlink easy=yes deps="pat" \
  method=config ver=20181223 bin=findardop \
  url="https://gist.githubusercontent.com/km4ack/7af44d08d95215da45be3e69decf6def/raw/1aeff0d78f85e86b868a4ba83ebce99e90532f48/findardop" \
  sha256=725b40c1371b6f51dc636df11ad3c7acc89a5fae1b940d694b927bfce437e29d \
  desc="Finds nearby ARDOP Winlink gateways for your grid square." \
  note="A small script by KM4ACK (with its helper getardoplist). It asks Pat for the gateway list."

# source: https://www.whitemesa.net/arim/arim.html
app arim \
  name="ARIM" cat=winlink platform=winlink easy=yes \
  method=tarball ver=2.12 bin=arim \
  url="https://www.whitemesa.net/arim/pkg/arim-{ver}-bin-linux-gnu-x86_64.tar.gz" \
  sha256=94e507086b8c18c5e60f59943988bf90275838eb61d42fd8ca4f373afe0711dd \
  desc="Text-mode messaging and file transfer over an ARDOP modem."

# source: https://www.whitemesa.net/garim/garim.html
app garim \
  name="gARIM" cat=winlink platform=winlink easy=yes \
  method=tarball ver=1.7 bin=garim \
  url="https://www.whitemesa.net/garim/pkg/garim-{ver}-bin-linux-gnu-x86_64.tar.gz" \
  sha256=2b38f409e228df0abf8e021a3fd2db1b6a35ab6905fa8117e1a79d0bd8fc4bce \
  desc="The windowed version of ARIM: messaging and file transfer over ARDOP."

# source: https://www.whitemesa.net/varim/varim.html
app varim \
  name="vARIM" cat=winlink platform=winlink easy=yes \
  method=tarball ver=1.14 bin=varim \
  url="https://www.whitemesa.net/varim/pkg/varim-{ver}-bin-linux-gnu-x86_64.tar.gz" \
  sha256=6b7e4c727d46f131deda09726641010f4d1c48f764f7255822d67970b720dc15 \
  desc="ARIM-style messaging that uses the VARA modem." \
  note="needs VARA (amrron vara)"

# source: https://www.cantab.net/users/john.wiseman/Documents/QtTermTCP.html
app qttermtcp \
  name="QtTermTCP" cat=packet platform=packet easy=no i386=yes \
  method=config ver=20260218 bin=QtTermTCP \
  url="https://www.cantab.net/users/john.wiseman/Downloads/QtTermTCP" \
  sha256=86fe187025ab685e0153b3430fea9a5627b725c4a1c911e9d4ed797c0b0ed06d \
  icon=qttermtcp.png \
  desc="Terminal for BPQ packet nodes; also works as a front end for VARA, ARDOP and Mercury." \
  note="The author only publishes a 32-bit program, so 32-bit support is switched on for it."

# source: https://github.com/wb2osz/direwolf/releases/tag/1.8.1
app direwolf \
  name="Dire Wolf" cat=packet platform=packet easy=yes \
  method=source ver=1.8.1 bin=direwolf \
  url="https://github.com/wb2osz/direwolf/archive/refs/tags/{ver}.tar.gz" \
  sha256=89d5f7992ae1e74d8cf26ec6479dde74d1f480bde950043756e875a689d065d7 \
  build_deps="build-essential cmake libasound2-dev libudev-dev" \
  build='cmake -B build -DCMAKE_INSTALL_PREFIX=$PREFIX && cmake --build build -j$(nproc) && DESTDIR=$DESTDIR cmake --install build' \
  desc="Sound-card packet modem: APRS, AX.25 packet and digipeater / iGate duty." \
  note="Version 1.8.1, built from source (Linux Mint has 1.7)."

# source: https://www.ka2ddo.org/ka2ddo/YAAC.html
app yaac \
  name="YAAC" cat=packet platform=packet easy=yes \
  method=config ver=20261115 bin=yaac \
  url="https://www.ka2ddo.org/ka2ddo/YAAC.zip" \
  sha256=bc895c0bea03fd2123ffc9d450236636a8705e54c1fa3f8f42c81fd5cddea6fd \
  icon=yaaclogo-256.png \
  desc="APRS client with maps (written in Java)." \
  note="The author's download has no version number; the version shown is its release date."

# source: https://packages.ubuntu.com/noble/ax25-tools
app ax25 \
  name="AX.25 tools" cat=packet platform=packet easy=no \
  method=apt pkg="ax25-tools ax25-apps" bin=axcall \
  desc="Linux's own packet-radio tools: kissattach links a TNC (or Dire Wolf) to the system, axcall connects to a packet station." \
  note="For experienced packet users; Dire Wolf and QtTermTCP work without them."

# source: https://packages.ubuntu.com/noble/minicom
app minicom \
  name="minicom" cat=packet platform=packet easy=no \
  method=apt pkg=minicom bin=minicom \
  desc="Text terminal for a serial port: talk to a hardware TNC, a GPS or a radio's serial menu." \
  note="Runs in a terminal window. Start it with: minicom -s"

# source: https://packages.ubuntu.com/noble/gtkterm
app gtkterm \
  name="GtkTerm" cat=packet platform=packet easy=no \
  method=apt pkg=gtkterm bin=gtkterm \
  desc="Simple windowed serial-port terminal, for hardware TNCs and other serial devices."

# source: https://packages.ubuntu.com/noble/putty
app putty \
  name="PuTTY" cat=packet platform=packet easy=no \
  method=apt pkg=putty bin=putty \
  desc="Terminal for serial ports, SSH and telnet: reach a packet node, a TNC or another computer."

# --- SDR ----------------------------------------------------------------------

# source: https://github.com/AlexandreRouma/SDRPlusPlus/releases/tag/nightly
app sdrpp \
  name="SDR++" cat=sdr platform=sdr easy=yes allow_float=yes \
  method=deb ver=nightly pkg=sdrpp bin=sdrpp \
  url="https://github.com/AlexandreRouma/SDRPlusPlus/releases/download/nightly/sdrpp_ubuntu_noble_amd64.deb" \
  sha256=float \
  desc="Software-defined radio receiver with a waterfall display." \
  note="Only a daily 'nightly' build exists, so it can change or break without warning; the installer records the file's checksum when it installs. Using an RTL-SDR stick? Also run: amrron radio --rtlsdr"

# --- Radio programming --------------------------------------------------------

# source: https://flathub.org/apps/com.chirpmyradio.chirp
app chirp \
  name="CHIRP" cat=programming platform=none easy=yes \
  method=flatpak pkg=com.chirpmyradio.chirp \
  desc="Program channels and settings into hundreds of handheld and mobile radios." \
  note="The newest CHIRP (CHIRP-next) from Flathub, so new radios are supported and Update Manager keeps it current. It needs the 'dialout' group to reach your radio's cable: run 'amrron radio' once (it adds you), then log out and back in."

# source: https://github.com/hmatuschek/qdmr
app qdmr \
  name="qdmr" cat=programming platform=none easy=yes \
  method=apt pkg=qdmr bin=qdmr \
  desc="Program DMR digital radios (Anytone, TYT, Radioddity and others)." \
  note="Linux Mint's version is 0.11; a newer flatpak bundle exists and will be offered later."

# --- Propagation --------------------------------------------------------------

# source: https://github.com/jawatson/voacapl/releases/tag/v0.7.7
app voacapl \
  name="VOACAP (voacapl)" cat=propagation platform=none easy=yes \
  method=source ver=0.7.7 bin=voacapl \
  url="https://github.com/jawatson/voacapl/archive/refs/tags/v{ver}.tar.gz" \
  sha256=744ba977bb97394e3ba68fd53e82fc0d51ef1234023ebee89b4fe4bbc98c922c \
  build_deps="build-essential gfortran" \
  build='./configure --prefix=$PREFIX && make && make install DESTDIR=$DESTDIR' \
  desc="HF propagation prediction engine: which bands will be open, and when." \
  note="Sets up your ~/itshfbc data folder after install."

# source: https://github.com/jawatson/pythonprop/releases/tag/v0.30.1
app pythonprop \
  name="PythonProp" cat=propagation platform=none easy=no deps="voacapl" \
  method=source ver=0.30.1 bin=voacapgui \
  url="https://github.com/jawatson/pythonprop/releases/download/v{ver}/pythonprop-{ver}.tar.gz" \
  sha256=07246da6e0bd05c7ab2caa1d437201d6bcd2046ff1f300a5aed964d691756039 \
  build_deps="build-essential pkg-config python3 python3-gi gir1.2-gtk-3.0 python3-matplotlib python3-cartopy python3-scipy yelp-tools" \
  build='PYV=$(python3 --version | sed "s/Python \([0-9]*\.[0-9]*\).*/\1/") && echo exit 0 > py-compile && ./configure --prefix=$PREFIX && make && make install DESTDIR=$DESTDIR pythondir=$PREFIX/lib/python$PYV/dist-packages' \
  desc="Point-and-click window for VOACAP propagation predictions." \
  note="Last released in 2020, so it may misbehave with newer plotting libraries."

# --- Mesh ---------------------------------------------------------------------

# source: https://pypi.org/project/rns/1.6.2/
app reticulum \
  name="Reticulum" cat=mesh platform=mesh easy=yes \
  method=pipx pkg=rns ver=1.6.2 bin=rnsd \
  desc="Encrypted mesh networking that runs over radio, LoRa, Wi-Fi and the internet."

# source: https://pypi.org/project/nomadnet/1.5.2/
app nomadnet \
  name="NomadNet" cat=mesh platform=mesh easy=yes \
  method=pipx pkg=nomadnet ver=1.5.2 bin=nomadnet \
  desc="Text-mode messaging and pages over a Reticulum network."

# source: https://github.com/Quad4-Software/MeshChatX/releases/tag/v4.13.0
app meshchatx \
  name="MeshChatX" cat=mesh platform=mesh easy=yes \
  method=deb ver=4.13.0 pkg=meshchatx-desktop bin=meshchatx-desktop \
  url="https://github.com/Quad4-Software/MeshChatX/releases/download/v{ver}/meshchatx-desktop-x64.deb" \
  sha256=51330a16bef10e09cb5a47b10015b3f10831ac386189e216529b2414c678411f \
  desc="Desktop chat app for Reticulum and LXMF mesh networks." \
  note="A community fork of MeshChat. It converts your old MeshChat data on first run, so the installer copies ~/.reticulum-meshchat to a backup first."

# source: https://packages.ubuntu.com/noble/esptool (and noble/stlink-tools); firmware: https://github.com/meshcore-dev/MeshCore/releases
app meshcore-tools \
  name="MeshCore flashing tools" cat=mesh platform=mesh easy=yes \
  method=apt pkg="esptool stlink-tools" bin=esptool \
  desc="Puts MeshCore firmware on LoRa boards (ESP32, nRF52, RP2040, STM32) with the amrron meshcore command." \
  note="Run 'amrron meshcore' and follow the steps. 'amrron meshcore download --all' saves every firmware file for flashing without internet."

# --- Utilities ----------------------------------------------------------------

# source: https://gpsd.io/
app gps \
  name="GPS tools" cat=utilities platform=none easy=yes deps="jq" \
  method=apt pkg="gpsd gpsd-clients gpsd-tools chrony" bin=gpsd \
  desc="GPS daemon, viewers, u-blox tools and accurate time-keeping from a GPS receiver." \
  menu=maps \
  note="u-center (the u-blox Windows program) has no Linux version; ubxtool, in gpsd, replaces it."

# source: https://packages.ubuntu.com/noble/jq
app jq \
  name="jq" cat=utilities platform=none easy=yes \
  method=apt pkg=jq bin=jq \
  desc="Reads and writes JSON files. The installer uses it to merge your radio settings." \
  note="Installed automatically so other tools can rely on it."

# source: https://packages.ubuntu.com/noble/pavucontrol
app audio \
  name="Audio tools" cat=utilities platform=none easy=yes \
  method=apt pkg="pavucontrol pulseaudio-utils" bin=pavucontrol \
  desc="Volume control window and sound-card tools for choosing which radio interface your programs hear and speak through."

# source: https://packages.ubuntu.com/noble/adb
app adb \
  name="ADB (Android tools)" cat=utilities platform=none easy=yes \
  method=apt pkg="adb android-sdk-platform-tools-common" bin=adb \
  desc="Talk to an Android phone over USB, for example to install radio apps or clean it up." \
  note="Includes the rules that let a normal user use a phone over USB."

# source: https://packages.ubuntu.com/noble/qrencode
app qrencode \
  name="QR code tool" cat=utilities platform=none easy=no \
  method=apt pkg=qrencode bin=qrencode \
  desc="Draws QR codes in the terminal. amrron android uses it to show the phone setup code." \
  note="Installed by amrron android when it is needed."

# source: https://packages.ubuntu.com/noble/apksigner
app apksigner \
  name="APK signature checker" cat=utilities platform=none easy=no \
  method=apt pkg=apksigner bin=apksigner \
  desc="Checks an Android app's signature. amrron android uses it before installing ATAK from a file." \
  note="Installed by amrron android when it is needed. It brings Java with it."

# source: https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation/releases/tag/v1.3.1
app uad-ng \
  name="Universal Android Debloater" cat=utilities platform=none easy=yes deps="adb" \
  method=tarball ver=1.3.1 bin=uad-ng-noselfupdate-linux \
  url="https://github.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation/releases/download/v{ver}/uad-ng-noselfupdate-linux.tar.gz" \
  sha256=f4dd84f4bbce870e3be9a6803b8406a3685b0b7c17003de7c2ff885b610404cc \
  icon=phone \
  desc="Remove unwanted pre-installed apps from an Android phone, safely and with an undo list." \
  note="The 'noselfupdate' build never updates itself, so what you run is what was checked here. Start it with: uad-ng. Plug in the phone with USB debugging on."

# source: https://etcher.balena.io/
app etcher \
  name="balenaEtcher" cat=utilities platform=none easy=yes \
  method=deb ver=2.1.12 pkg=balena-etcher bin=balena-etcher \
  url="https://github.com/balena-io/etcher/releases/download/v{ver}/balena-etcher_{ver}_amd64.deb" \
  sha256=1210dd4c708746e1760575f0c65cfa600bc435a759471165eda8c36e308b4629 \
  desc="Write a Linux or Raspberry Pi image to a USB stick or SD card." \
  note="Large download (about 150 MB)."

# source: https://packages.ubuntu.com/noble/libreoffice
app libreoffice \
  name="LibreOffice" cat=utilities platform=none easy=yes \
  method=apt pkg=libreoffice bin=libreoffice \
  desc="Word processor, spreadsheet and presentations, for logs, forms and nets." \
  note="Already part of most Linux Mint installs; this makes sure it is there."

# source: https://packages.ubuntu.com/noble/screen
app screen \
  name="screen" cat=utilities platform=none easy=no \
  method=apt pkg=screen bin=screen \
  desc="Keeps terminal programs running after you close the window or lose an SSH link."

# source: https://packages.ubuntu.com/noble/vim
app vim \
  name="Vim" cat=utilities platform=none easy=no \
  method=apt pkg=vim bin=vim \
  desc="Powerful text editor that runs in a terminal." \
  note="For beginners, Linux Mint's own Text Editor (xed) is easier."

# source: https://packages.ubuntu.com/noble/filezilla
app filezilla \
  name="FileZilla" cat=utilities platform=none easy=no \
  method=apt pkg=filezilla bin=filezilla \
  desc="Copy files to and from other computers and servers (FTP and SFTP)."

# source: https://packages.ubuntu.com/noble/speedtest-cli
app speedtest \
  name="speedtest-cli" cat=utilities platform=none easy=no \
  method=apt pkg=speedtest-cli bin=speedtest-cli \
  desc="Measures your internet speed from a terminal." \
  note="Type: speedtest-cli. It uses Ookla's servers, which sometimes refuse this older client; try again later if it does."

# source: https://packages.ubuntu.com/noble/onboard
app onboard \
  name="On-screen keyboard (Onboard)" cat=utilities platform=none easy=no \
  method=apt pkg=onboard bin=onboard \
  desc="A keyboard on the screen, for touch-screen laptops and tablets in the field." \
  note="Linux Mint usually has it already; this makes sure it is there. Turn it on in Accessibility settings."

# source: https://www.winehq.org/ (Ubuntu noble packages; winetricks from github.com/Winetricks/winetricks tag 20260125)
app wine \
  name="Wine (Windows programs)" cat=utilities platform=none easy=no \
  method=apt pkg="wine wine64 wine32:i386 winetricks" bin=wine i386=yes ver=20260125 \
  url="https://raw.githubusercontent.com/Winetricks/winetricks/{ver}/src/winetricks" \
  sha256=431f82fc74000e6c864409f1d8fb495d696c03928808e3e8acffc45179312a7b \
  desc="Runs Windows programs on Linux. Needed for VARA, installed for you by 'amrron vara'." \
  note="Turns on 32-bit (i386) packages. Linux Mint's winetricks is old, so a newer winetricks, checked against a fixed checksum, is installed over it in /usr/local/bin."

# --- Comms --------------------------------------------------------------------

# source: https://signal.org/download/linux/
app signal \
  name="Signal" cat=comms platform=messaging easy=yes \
  method=apt-repo pkg=signal-desktop bin=signal-desktop \
  key_url="https://updates.signal.org/desktop/apt/keys.asc" \
  key_fpr=DBA36B5181D0C816F630E889D980A17457F6FB06 \
  sources="Types: deb\nURIs: https://updates.signal.org/desktop/apt\nSuites: xenial\nComponents: main\nArchitectures: amd64" \
  desc="Private, end-to-end encrypted text, voice and video messaging." \
  note="Installed from Signal's own software source, so Update Manager keeps it current. Needs the Signal app on your phone to link."

# source: https://github.com/session-foundation/session-desktop/releases/tag/v1.19.2
app session \
  name="Session" cat=comms platform=messaging easy=yes \
  method=deb ver=1.19.2 pkg=session-desktop bin=session-desktop \
  url="https://github.com/session-foundation/session-desktop/releases/download/v{ver}/session-desktop-linux-amd64-{ver}.deb" \
  sha256=324844989191ed709ae342b0e0027d25cc28f41ec209100785930dad98b4794a \
  desc="Private messenger that needs no phone number and routes messages through an anonymous network." \
  note="Large download (about 130 MB)."

# source: https://github.com/simplex-chat/simplex-chat/releases/tag/v7.1.7
app simplex \
  name="SimpleX Chat" cat=comms platform=messaging easy=yes \
  method=deb ver=7.1.7 pkg=simplex bin=simplex-chat \
  url="https://github.com/simplex-chat/simplex-chat/releases/download/v{ver}/simplex-desktop-ubuntu-24_04-x86_64.deb" \
  sha256=0ad9e5a8240c0317dc8751bca1eae41ebcae37bfbfe002f691bb1bdab60082f1 \
  desc="Private messenger with no user IDs at all, not even a random number." \
  note="Large download (about 260 MB)."

# source: https://github.com/adamant-im/adamant-im/releases/tag/v4.12.1
app adamant \
  name="ADAMANT Messenger" cat=comms platform=messaging easy=yes \
  method=appimage ver=4.12.1 \
  url="https://github.com/adamant-im/adamant-im/releases/download/v{ver}/ADAMANT-Messenger-{ver}.AppImage" \
  sha256=fa0ce6eff0f9c32ea708a1ccd2c48eebf142c80bed2d1fbb9094d5da3cb7e6bf \
  icon=empathy \
  desc="Blockchain-based anonymous messenger with no phone number or email needed." \
  note="Large download (about 130 MB)."

# source: https://localsend.org/download
app localsend \
  name="LocalSend" cat=comms platform=fileshare easy=yes \
  method=deb ver=1.19.1 pkg=localsend bin=localsend \
  url="https://github.com/localsend/localsend/releases/download/v{ver}/LocalSend-{ver}-linux-x86-64.deb" \
  sha256=18b5973b332144b75470f1a28d51321da33ba698e286211226fe5278a0181ef8 \
  desc="Send files to phones and computers on the same Wi-Fi or network, with no internet and no account." \
  note="Works on your local network only. Allow it through your firewall if you turn one on."

# --- Email --------------------------------------------------------------------

# source: https://packages.ubuntu.com/noble/thunderbird
app thunderbird \
  name="Thunderbird" cat=email platform=email easy=yes \
  method=apt pkg=thunderbird bin=thunderbird \
  desc="Email, calendar and contacts in one program." \
  note="Linux Mint's own package (not a snap)."

# source: https://proton.me/mail/download
app protonmail \
  name="Proton Mail" cat=email platform=email easy=yes \
  method=config ver=stable bin=proton-mail \
  desc="Desktop app for Proton Mail, encrypted email." \
  note="Needs a Proton account (the desktop app needs a paid plan). The installer reads Proton's own version list, downloads the stable .deb and checks Proton's published SHA-512 before installing."

# source: https://tuta.com/
app tuta \
  name="Tuta Mail" cat=email platform=email easy=yes \
  method=appimage ver=377.261215.0 \
  url="https://github.com/tutao/tutanota/releases/download/tutanota-desktop-release-{ver}/tutanota-desktop-linux.AppImage" \
  sha256=0b73de0d9b517d7cb431229274b4b2d7966214639483ec6de0391d7699702875 \
  icon=internet-mail \
  desc="Desktop app for Tuta, encrypted email and calendar." \
  note="Tuta only publishes an AppImage (no .deb). Large download (about 150 MB). It is the build Tuta posts on GitHub, fixed to one release."

# source: https://github.com/d99kris/nmail/releases/tag/v5.18.25
app nmail \
  name="nmail" cat=email platform=email easy=yes \
  method=tarball ver=5.18.25 bin=nmail \
  url="https://github.com/d99kris/nmail/releases/download/v{ver}/nmail-{ver}-linux-x86_64-glibc.tar.gz" \
  sha256=a482c0df56db4c492d87df1822b3f23a355ea61299ce85727d107a4b3621a260 \
  desc="Email in a terminal window: light, fast and works over slow links." \
  note="Text-only. Open a terminal and type: nmail"

# source: https://black.com
app blackmail \
  name="Black Mail (black.com)" cat=email platform=email easy=yes \
  method=bookmark url="https://black.com" \
  desc="Adds a browser bookmark for the black.com private email service." \
  note="A web service, not a program: the installer only saves a bookmark."

# --- Security and privacy -------------------------------------------------------

# source: https://flathub.org/apps/org.keepassxc.KeePassXC
app keepassxc \
  name="KeePassXC" cat=security platform=none easy=yes \
  method=flatpak pkg=org.keepassxc.KeePassXC \
  desc="Password manager that keeps everything in one encrypted file on your computer."

# source: https://veracrypt.io/en/Downloads.html
app veracrypt \
  name="VeraCrypt" cat=security platform=none easy=yes \
  method=deb ver=1.26.31 pkg=veracrypt bin=veracrypt \
  url="https://github.com/VeraCrypt/VeraCrypt/releases/download/VeraCrypt_{ver}/veracrypt-{ver}-Ubuntu-24.04-amd64.deb" \
  sha256=3892504464054312b255698e1034e6374315a9cd8046006fde046830995466c6 \
  desc="Encrypts a whole drive, a USB stick or a single container file." \
  note="Also checked against VeraCrypt's own signature before it is installed. Not in Linux Mint's software list."

# source: https://flathub.org/apps/org.kde.kleopatra
app kleopatra \
  name="Kleopatra" cat=security platform=none easy=yes \
  method=flatpak pkg=org.kde.kleopatra deps="amrron-keys" \
  desc="Manage OpenPGP keys, and encrypt, sign and check files and email." \
  note="Brings AmRRON's three public keys with it. The Flathub version uses your own keyring (~/.gnupg), so it sees them."

# source: https://packages.ubuntu.com/noble/gpa
app gpa \
  name="GPA" cat=security platform=none easy=yes \
  method=apt pkg=gpa bin=gpa \
  desc="A simple window for managing your encryption keys (GnuPG)."

# source: https://packages.ubuntu.com/noble/gtkhash
app gtkhash \
  name="GtkHash" cat=security platform=none easy=yes \
  method=apt pkg=gtkhash bin=gtkhash \
  desc="Check a downloaded file's checksum to see that it was not changed or damaged."

# source: https://gitlab.com/amrron/setup-scripts/-/tree/master/Files/pgp-keys
app amrron-keys \
  name="AmRRON PGP keys" cat=security platform=none easy=yes \
  method=config \
  desc="Adds AmRRON's three public keys (AmRRON Actual, GA-SC Eastern Actual, Western Actual) to your keyring, so you can check that signed AmRRON traffic is genuine, even off-grid." \
  note="The keys come with this installer (copied from AmRRON's own setup scripts). Each is checked against its full fingerprint before and after it is added. Kleopatra and GPA see them, and PGPony gets them too. The Western Actual key expires on 2027-06-18."

# source: https://github.com/norsehorse-dev/PGPonyDesktop/releases/tag/v3.1.1
app pgpony \
  name="PGPony" cat=security platform=none easy=yes \
  method=deb ver=3.1.1 pkg=pgpony deps="amrron-keys" \
  url="https://github.com/norsehorse-dev/PGPonyDesktop/releases/download/v{ver}/PGPony-linux.deb" \
  sha256=b9f7bba25dbc9f087bc94dd76708b37f79b9596fadfc5dfc62f6e7c10c2d5a51 \
  desc="Simple OpenPGP program for encrypting, signing and checking messages and files." \
  note="Large download (about 110 MB). Comes with AmRRON's three public keys already loaded. Open it from the menu: PGPony."

# source: https://paranoiaworks.com/download/
app pfte \
  name="PFTE (Paranoia File and Text Encryption)" cat=security platform=none easy=yes \
  method=deb ver=17.3.43 pkg=pfte \
  url="https://paranoiaworks.com/download/pfte_{ver}-1_amd64.deb" \
  sha256=f6f95e8e9e97c28fffed1254226aa5dd91b745e91e2e4b05ba9c41190624ef47 \
  desc="Encrypt files and text with a password, for sending secure messages over radio." \
  note="Downloaded from Paranoia Works (its authors) when you install; not stored in this project. Large download (about 50 MB). Open it from the menu: Paranoia File and Text Encryption."

# source: https://packages.ubuntu.com/noble/wireshark
app wireshark \
  name="Wireshark" cat=security platform=none easy=yes \
  method=apt pkg=wireshark bin=wireshark \
  desc="Look at the network traffic on your computer, for troubleshooting and learning." \
  note="Your user is added to the 'wireshark' group so you can capture without root. Log out and back in once for it to take effect."

# source: https://cisofy.com/lynis/
app lynis \
  name="Lynis" cat=security platform=none easy=yes \
  method=apt-repo pkg=lynis bin=lynis \
  key_url="https://packages.cisofy.com/keys/cisofy-software-public.key" \
  key_fpr=84FAA9983B24AEF24D6C87F1FEBB7D1812576482 \
  sources="Types: deb\nURIs: https://packages.cisofy.com/community/lynis/deb/\nSuites: stable\nComponents: main" \
  desc="Security checkup: scans your computer and lists what to fix." \
  note="Installed from CISOfy's own software source (newer than Linux Mint's). Run it with: sudo lynis audit system"

# source: https://github.com/evilsocket/opensnitch/releases/tag/v1.8.0
app opensnitch \
  name="OpenSnitch" cat=security platform=none easy=no \
  method=deb ver=1.8.0 pkg="opensnitch python3-opensnitch-ui" bin=opensnitch-ui \
  url="https://github.com/evilsocket/opensnitch/releases/download/v{ver}/opensnitch_{ver}-1_amd64.deb" \
  sha256=9f517926877f07761ca95ec43dc9daefecac582574f9856079e1064be3fa1c8a \
  desc="Application firewall: asks you before a program may connect to the internet." \
  note="Only installed when you pick it. The installer switches it off straight after installing (and keeps its tray icon from starting at login), because it would ask a question for every connection. It is switched on only by Hardening (amrron harden)."

# source: https://packages.ubuntu.com/noble/fail2ban
app fail2ban \
  name="Fail2ban" cat=security platform=none easy=no \
  method=apt pkg=fail2ban bin=fail2ban-client \
  desc="Blocks computers that keep guessing your passwords." \
  note="Only installed when you pick it. The installer switches it off straight after installing, because the Linux Mint package would start watching SSH logins on its own. It is switched on only by Hardening (amrron harden)."

# source: https://packages.ubuntu.com/noble/ufw
app ufw \
  name="UFW firewall" cat=security platform=none easy=yes \
  method=apt pkg=ufw bin=ufw \
  desc="A simple firewall that blocks unwanted connections to your computer." \
  note="Installed only, and not turned on. Choose its rules in Hardening (amrron harden)."

# --- Desktop ------------------------------------------------------------------

# source: https://conky.cc/ (noble package conky-all)
app conky \
  name="Conky status panel" cat=desktop platform=none easy=yes core=yes \
  method=apt pkg=conky-all bin=conky \
  desc="Always-on desktop panel: callsign, grid, UTC and local time, active mode, radio, IP and battery." \
  note="Edit which rows it shows in the conky-sections file in your config folder (see the comments inside)."

# source: https://github.com/vicinaehq/vicinae/releases/tag/v0.31.2
app vicinae \
  name="Vicinae" cat=desktop platform=none easy=yes \
  method=appimage ver=0.31.2 bin=vicinae \
  url="https://github.com/vicinaehq/vicinae/releases/download/v{ver}/Vicinae-x86_64.AppImage" \
  sha256=187de8fa655a67d989ed9076df41a99306cb644ebcbdfdd90f0eefd6d0232b51 \
  desc="Fast launcher: press Alt+Space, type, and open apps, files, clipboard history and more." \
  note="Opens with Alt+Space. On Linux Mint, Alt+Space used to open the window menu; that menu is still there when you right-click a window's title bar. Set up the way vicinae.com's own installer does it, but for you only and checked by SHA-256. It works on Linux Mint's X11 desktop, but it is built for Wayland: 'paste into the other app' and text snippets do not work on X11 (copy does). Large download (about 130 MB)."

# source: https://github.com/rvaiya/keyd/releases/tag/v2.6.0
app keyd \
  name="keyd" cat=desktop platform=none easy=no \
  method=source ver=2.6.0 stow_only=bin \
  url="https://github.com/rvaiya/keyd/archive/refs/tags/v{ver}.tar.gz" \
  sha256=697089681915b89d9e98caf93d870dbd4abce768af8a647d54650a6a90744e26 \
  build_deps="build-essential" \
  build='make FORCE_SYSTEMD=1 PREFIX=$PREFIX && make install FORCE_SYSTEMD=1 PREFIX=$PREFIX DESTDIR=$DESTDIR' \
  desc="Small key-remapping service used for the optional Caps Lock Hyper key." \
  note="Installing it changes nothing: Caps Lock stays normal until you run 'amrron keys --hyper on'. Built from source (Linux Mint 22 has no keyd package)."

# source: https://github.com/charmbracelet/gum/releases/tag/v2.0.2
app gum \
  name="gum" cat=utilities platform=none easy=yes core=yes \
  method=deb ver=2.0.2 pkg=gum bin=gum \
  url="https://github.com/charmbracelet/gum/releases/download/v{ver}/gum_{ver}_amd64.deb" \
  sha256=9aad8600d9d280d91544439f35db4c9583cc0201bb718ac6afcc0f4989ea945b \
  desc="Draws the friendly menus and progress bars in this installer." \
  note="Always installed; this installer falls back to plain text without it."

# === Overrides ===============================================================
# Per-app special steps. Each section starts with a banner like the ones below.

# === Shared helpers ===
# Used by several override sections below. Not apps, so no `::` in the names.

# _apps_data_dir: parent of apps/ (app folders) and venvs/ (Python environments);
# both sit beside the installer checkout (src/), never inside it.
_apps_data_dir() { printf '%s\n' "${XX_DATA_DIR:-${XDG_DATA_HOME:-$HOME/.local/share}/$XX_NAME}"; }

# _apps_tgt: the folder tree single files are installed into (default /usr/local).
_apps_tgt() { printf '%s\n' "${XX_STOW_TARGET:-/usr/local}"; }

# _apps_launcher_path <name>: where the command launcher lives.
_apps_launcher_path() { printf '%s/.local/bin/%s\n' "$HOME" "$1"; }

# _apps_sq <text>: the text as one POSIX-shell word, in single quotes.
_apps_sq() {
  local s="$1" q="'"
  printf "'%s'" "${s//$q/$q\\$q$q}"
}

# _apps_write_launcher <name> <folder to run in> <command and args...>
_apps_write_launcher() {
  local name="$1" dir="$2" path arg
  shift 2
  path="$(_apps_launcher_path "$name")"
  mkdir -p "$(dirname "$path")" || return 1
  {
    printf '#!/bin/sh\n# Written by %s. Delete it, or reinstall the app, to change it.\ncd %s || exit 1\nexec' "$XX_NAME" "$(_apps_sq "$dir")"
    for arg in "$@"; do
      printf ' %s' "$(_apps_sq "$arg")"
    done
    printf ' "$@"\n'
  } > "$path.tmp" || { rm -f "$path.tmp"; return 1; }
  chmod 755 "$path.tmp" && mv -f "$path.tmp" "$path"
}

# _apps_venv <id> [venv options]: a fresh Python venv for the app.
_apps_venv() {
  local id="$1" venv
  shift
  venv="$(_apps_data_dir)/venvs/$id"
  _m_apt_ensure python3-venv || return 1
  mkdir -p "$(dirname "$venv")" || { method_fail disk_full "Could not create $(dirname "$venv"). Check free disk space and retry."; return 1; }
  run_logged python3 -m venv --clear "$@" "$venv" \
    || { method_fail dependency "Could not create a Python environment for $(cat_name "$id"). Run 'sudo apt install python3-venv' and retry; details are in the log (latest.log)."; return 1; }
}

# _apps_pip_locked <id>: install exactly the hash-locked libraries in
# requirements/<id>.txt into the app's venv. pip refuses anything whose hash
# differs, anything not listed, and anything without a prebuilt wheel.
_apps_pip_locked() {
  local id="$1" venv lock
  venv="$(_apps_data_dir)/venvs/$id"
  lock="$XX_REPO_DIR/requirements/$id.txt"
  if [ ! -s "$lock" ]; then
    method_fail unsupported "The library list $lock is missing, so $(cat_name "$id") was not installed. Re-run the installer to restore it."
    return 1
  fi
  run_logged "$venv/bin/python" -m pip install --disable-pip-version-check \
    --require-hashes --only-binary=:all: --no-deps -r "$lock" \
    || { method_fail network "Could not download the Python libraries $(cat_name "$id") needs, or one did not match its checksum. Check your internet connection and retry; details are in the log (latest.log)."; return 1; }
}

# _apps_copy_keep <src> <dest> <names to keep...>: copy a folder over dest, but
# never overwrite the named files if dest already has them (your data/settings).
_apps_copy_keep() {
  local src="$1" dest="$2" k
  shift 2
  local -a excl=()
  mkdir -p "$dest" || return 1
  for k in "$@"; do
    [ ! -e "$dest/$k" ] || excl+=("--exclude=./$k")
  done
  ( cd "$src" && tar -cf - "${excl[@]}" . ) | tar -xf - -C "$dest"
}

# _apps_git_pin <repo url> <full commit id> <folder>: fetch exactly one commit
# and refuse anything whose commit id differs (a git id covers every file).
_apps_git_pin() {
  local url="$1" commit="$2" dest="$3" head
  rm -rf "$dest"
  mkdir -p "$dest" || return 1
  if ! { run_logged git -C "$dest" init -q \
      && run_logged git -C "$dest" fetch -q --depth 1 "$url" "$commit" \
      && run_logged git -C "$dest" checkout -q FETCH_HEAD; }; then
    method_fail network "Could not download the source code from $url. Check your internet connection and retry; details are in the log (latest.log)."
    return 1
  fi
  head="$(git -C "$dest" rev-parse HEAD)" || return 1
  if [ "$head" != "$commit" ]; then
    method_fail checksum "The source code from $url is not the exact version we checked, so it was not installed. Try again later and report this if it repeats."
    return 1
  fi
  rm -rf "$dest/.git"
}

# _apps_user_remove <id> <launcher name>: remove what we added in $HOME for a
# Python/Java app. The app's own folder is kept: it may hold your data.
_apps_user_remove() {
  local id="$1" launcher="$2" dir
  dir="$(_apps_data_dir)/apps/$id"
  rm -rf "$(_apps_data_dir)/venvs/$id" \
    || { method_fail unknown "Could not delete the Python environment for $id. Remove $(_apps_data_dir)/venvs/$id by hand."; return 1; }
  rm -f "$(_apps_launcher_path "$launcher")" "$(desktop_apps_dir)/$id.desktop"
  app_icon_remove "$id"
  [ ! -d "$dir" ] || ui_note "Removed $id, but kept its folder $dir because it may hold your data. Delete it yourself if you don't need it."
}

# _apps_bin_path <name>: where a single program file is installed.
_apps_bin_path() { printf '%s/bin/%s\n' "$(_apps_tgt)" "$1"; }

# _apps_install_bin <id> <source file> <name>: install one program into bin/, journaled.
_apps_install_bin() {
  local id="$1" src="$2" name="$3"
  journal_file_install install "$src" "$(_apps_bin_path "$name")" 0755 \
    || { method_fail dependency "Could not install $name into $(_apps_tgt)/bin. Check that sudo works ('sudo -v') and retry."; return 1; }
}

# _apps_units_write <unit>...: render config/templates/systemd/<unit>.tmpl into the user
# unit folder (the caller sets the template's {{XX_...}} values first).
_apps_units_write() {
  local u
  for u in "$@"; do
    template_render "$(_tpl_dir)/systemd/$u.tmpl" "$(user_unit_dir)/$u" \
      || { method_fail unknown "Could not write the service file $(user_unit_dir)/$u. Read the message above, check free disk space, and retry."; return 1; }
  done
}

# _apps_units_enable <unit>...: switch user units on now and at every login. Without a
# desktop session (or if systemd refuses) the files stay in place and a note says how
# to switch them on; that never fails the app.
_apps_units_enable() {
  local how="systemctl --user enable --now $*"
  if user_session_ok && run_logged systemctl --user daemon-reload && run_logged systemctl --user enable --now "$@"; then
    return 0
  fi
  log_warn "Could not switch on $* now."
  ui_note "To switch on $* (once, from your desktop session), run: $how"
}

# _apps_units_remove <unit>...: switch our user units off and delete their files.
_apps_units_remove() {
  local u dir
  dir="$(user_unit_dir)"
  for u in "$@"; do
    [ -e "$dir/$u" ] || continue
    if user_session_ok; then
      run_logged systemctl --user disable --now "$u" || log_warn "Could not switch off $u; it stops at your next login."
    fi
    rm -f "$dir/$u" || { method_fail unknown "Could not delete $dir/$u. Delete it by hand."; return 1; }
  done
  if user_session_ok; then run_logged systemctl --user daemon-reload || log_warn "systemctl --user daemon-reload failed; it is redone at your next login."; fi
  return 0
}

# === Hamlib ===
# Generic source method; nothing to override.

# === fldigi ===
# Its settings file is written from your callsign and radio by lib/template.sh
# after every install run; only the installed-check lives here.
fldigi::check() {
  m_source_check fldigi && [ -x "$(_apps_bin_path fldigi)" ] && [ -x "$(_apps_bin_path flarq)" ]
}

# === flrig / flmsg / flamp ===
# Generic source method; nothing to override.

# === AmRRON Forms ===
# The forms zip is downloaded from amrron.com (never re-hosted) and unpacked
# into flmsg's custom-forms folder.
_AMRRON_FORMS_FILES=(amrron_blank_Form_V5.00.html amrron_sitrep_V5.00.html amrron_spotrep_V5.00.html amrron_statrep_V5.00.html amrron_statrep_V5.1.html)

amrron-forms::install() {
  local dest="$HOME/.nbems/CUSTOM"
  _m_fetch amrron-forms || return 1
  _m_apt_ensure unzip || return 1
  mkdir -p "$dest" || { method_fail disk_full "Could not create $dest. Check free disk space and retry."; return 1; }
  run_logged unzip -q -o "$_M_FILE" -d "$dest" \
    || { method_fail unknown "Could not unpack the AmRRON forms into $dest. Delete $_M_FILE and retry."; return 1; }
}

amrron-forms::check() {
  local f
  for f in "${_AMRRON_FORMS_FILES[@]}"; do
    [ -f "$HOME/.nbems/CUSTOM/$f" ] || return 1
  done
}

amrron-forms::remove() {
  local f
  for f in "${_AMRRON_FORMS_FILES[@]}"; do
    rm -f "$HOME/.nbems/CUSTOM/$f"
  done
  rm -f "$HOME/.nbems/CUSTOM/AmRRON Custom html Forms README"
}

# === Menu icons for apps installed earlier ===
# apps_menu_refresh: `amrron update` (and update --apps) gives the menu entries of apps
# installed by an earlier version the icon this version names, and adds QtTermTCP's
# entry, so nothing needs reinstalling. Only entries we wrote (<id>.desktop, for apps
# with a catalog icon) are looked at, and in them only the Icon= line of the
# [Desktop Entry] group, and only when it is missing, empty, a value we wrote before, or
# a file that no longer exists: an icon you chose yourself is kept. A symlinked entry is
# left alone. Never fails the update: problems are warnings.
declare -gA _APPS_OLD_ICONS=([ardopcf]=mail-send-receive)

# _apps_icon_is_ours <id> <current Icon= value>: 0 when the refresh may replace it.
_apps_icon_is_ours() {
  case "$2" in
    "" | "$XX_PREFIX-$1" | "$_M_ICON_FALLBACK" | "$(cat_get "$1" icon)" | "${_APPS_OLD_ICONS[$1]:-$XX_PREFIX-$1}") return 0 ;;
    /*) [ ! -e "$2" ] ;;
    *) return 1 ;;
  esac
}

# _apps_entry_set_icon <file> <value>: replace (or add right after the [Desktop Entry]
# header) that group's Icon= line; the file keeps its mode, every other line stays.
_apps_entry_set_icon() {
  local f="$1" has=0 mode
  ! desktop_entry_icon "$f" >/dev/null || has=1
  mode="$(stat -c %a "$f")" || return 1
  # shellcheck disable=SC2016  # awk program, not shell
  write_atomic --mode "$mode" "$f" env XX_ICON="$2" XX_HAS="$has" awk '
    /^\[/ { g = ($0 == "[Desktop Entry]"); print
      if (g && ENVIRON["XX_HAS"] != 1 && !done) { print "Icon=" ENVIRON["XX_ICON"]; done = 1 }
      next }
    g && !done && /^Icon=/ { print "Icon=" ENVIRON["XX_ICON"]; done = 1; next }
    { print }' "$f"
}

apps_menu_refresh() {
  local id f v cur apps changed=0
  apps="$(desktop_apps_dir)"
  for id in $(cat_ids); do
    [ "$(state_get "$id" status 2>/dev/null)" = ok ] || continue
    f="$apps/$id.desktop"
    if [ "$id" = qttermtcp ] && [ ! -e "$f" ] && [ ! -L "$f" ] && [ -x "$(_apps_bin_path QtTermTCP)" ]; then
      if _qttermtcp_menu_entry; then changed=1; else log_warn "Could not add QtTermTCP to the app menu. Retry: $XX_PREFIX setup --only qttermtcp"; fi
      continue
    fi
    if [ -L "$f" ]; then
      log_info "$f is a link, so its menu icon was not changed."
      continue
    fi
    [ -f "$f" ] || continue
    if [ "$id" != flmsgviewer ] && [ -z "$(cat_get "$id" icon)" ]; then continue; fi
    cur="$(desktop_entry_icon "$f")" || cur=""
    if [ "$id" = flmsgviewer ]; then
      v="$(_apps_data_dir)/apps/flmsgviewer/app_icon.png"
      [ -f "$v" ] || continue
      [ -z "$cur" ] || [ "$cur" = "$v" ] || _apps_icon_is_ours "$id" "$cur" || continue
    else
      _apps_icon_is_ours "$id" "$cur" || continue
      app_icon_install "$id"
      v="$_M_ICON"
      # An icon that could not be installed never replaces the one the entry has.
      if [ "$_M_ICON_OK" = 0 ] && [ -n "$cur" ]; then continue; fi
    fi
    [ "$cur" != "$v" ] || continue
    if _apps_entry_set_icon "$f" "$v"; then
      changed=1
    else
      log_warn "Could not set the menu icon in $f. Retry: $XX_PREFIX setup --only $id"
    fi
  done
  [ "$changed" = 0 ] || menu_refresh
  return 0
}

# === FLMsg Viewer ===
# Adapted from AmRRON's setup scripts (GPL-3.0). Installs one pinned commit
# of the viewer into its own folder, with a Python venv that can see the
# system PyQt5.
_FLMSGVIEWER_COMMIT=fc248f49d8362f91120ca4ca31c0c1c94d55a57f

flmsgviewer::install() {
  local tmp dir
  dir="$(_apps_data_dir)/apps/flmsgviewer"
  _m_apt_ensure git python3-pyqt5 || return 1
  tmp="$(mktemp -d "$XX_CACHE_DIR/flmsgviewer.XXXXXX")" || { method_fail disk_full "Could not create a temporary folder in $XX_CACHE_DIR. Check free disk space."; return 1; }
  if ! _apps_git_pin "$(cat_get flmsgviewer url)" "$_FLMSGVIEWER_COMMIT" "$tmp/src"; then
    rm -rf "$tmp"
    return 1
  fi
  if ! { mkdir -p "$dir" && cp -a "$tmp/src/flmsgviewer3_8_Share/." "$dir/"; }; then
    rm -rf "$tmp"
    method_fail disk_full "Could not copy FLMsg Viewer into $dir. Check free disk space and retry."
    return 1
  fi
  rm -rf "$tmp"
  _apps_venv flmsgviewer --system-site-packages || return 1
  if ! { _apps_write_launcher flmsgviewer "$dir" "$(_apps_data_dir)/venvs/flmsgviewer/bin/python" flmsgviewer.py \
      && desktop_app_entry flmsgviewer "FLMsg Viewer" "Browse received flmsg messages" "$(_apps_launcher_path flmsgviewer)" "$dir/app_icon.png"; }; then
    method_fail disk_full "Could not write the FLMsg Viewer launcher. Check free disk space and retry."
    return 1
  fi
}

flmsgviewer::check() {
  [ -x "$(_apps_launcher_path flmsgviewer)" ] \
    && [ -x "$(_apps_data_dir)/venvs/flmsgviewer/bin/python" ] \
    && [ -f "$(_apps_data_dir)/apps/flmsgviewer/flmsgviewer.py" ]
}

flmsgviewer::remove() { _apps_user_remove flmsgviewer flmsgviewer; }

# === JS8Call ===
# Its settings file is written from your callsign and radio by lib/template.sh
# after every install run; only the installed-check lives here.
js8call::check() { m_deb_check js8call && command -v js8call >/dev/null 2>&1; }

# === CommStat ===
# The zip comes from commstat.app (never re-hosted). Python libraries go into a
# venv that can see the system PyQt5. Your database and settings
# (traffic.db3, config.ini) are never overwritten on reinstall.
commstat::install() {
  local dir
  dir="$(_apps_data_dir)/apps/commstat"
  _m_fetch commstat || return 1
  _m_apt_ensure unzip python3-pyqt5 python3-pyqt5.qtwebengine python3-pyqt5.qtmultimedia libqt5multimedia5-plugins libenchant-2-dev python3-tk || return 1
  mkdir -p "$dir" || { method_fail disk_full "Could not create $dir. Check free disk space and retry."; return 1; }
  run_logged unzip -q -o "$_M_FILE" -x 'traffic.db3' 'config.ini' 'docs/*' -d "$dir" \
    || { method_fail unknown "Could not unpack CommStat into $dir. Delete $_M_FILE and retry."; return 1; }
  _apps_venv commstat --system-site-packages || return 1
  _apps_pip_locked commstat || return 1
  if ! { _apps_write_launcher commstat "$dir" "$(_apps_data_dir)/venvs/commstat/bin/python" commstat.py \
      && desktop_app_entry commstat "CommStat" "STATREP and message map for JS8Call" "$(_apps_launcher_path commstat)"; }; then
    method_fail disk_full "Could not write the CommStat launcher. Check free disk space and retry."
    return 1
  fi
}

commstat::check() {
  [ -x "$(_apps_launcher_path commstat)" ] \
    && [ -x "$(_apps_data_dir)/venvs/commstat/bin/python" ] \
    && [ -f "$(_apps_data_dir)/apps/commstat/commstat.py" ]
}

commstat::remove() { _apps_user_remove commstat commstat; }

# === CommStat One ===
# Adapted from AmRRON's setup scripts (GPL-3.0). One pinned commit, own venv.
# The author's traffic.db3 is full of his own 2023 traffic and settings. On a FIRST
# install it is emptied (AmRRON ships a cleaned copy instead; we clean it here), keeping
# one welcome line in the marquee table, which CommStat One needs to start. A database
# you already have is never touched.
_COMMSTATONE_COMMIT=f068dbc4f05a062a92a5e72927e6daf4ede58f20

_commstatone_clean_db() {
  local db="$1" now t sql=""
  now="$(date -u '+%Y-%m-%d %H:%M:%S')"
  for t in StatRep_Data bulletins_Data checkins_Data heard_Data members_Data responder_Data Settings_Data NETS marquees_Data; do
    sql+="DELETE FROM $t;"$'\n'
  done
  sql+="INSERT INTO marquees_Data (idnum,callsign,groupname,date,color,message) VALUES ('0000','AMRRON','AMRRON','$now','1','Welcome to CommStat One');"$'\n'
  sql+="VACUUM;"$'\n'
  printf '%s' "$sql" | run_logged sqlite3 "$db" \
    || { method_fail unknown "Could not empty the old sample traffic in $db. Delete that file and run 'amrron setup --only commstatone' again; details are in the log (latest.log)."; return 1; }
}

commstatone::install() {
  local tmp dir first=0
  dir="$(_apps_data_dir)/apps/commstatone"
  [ -e "$dir/traffic.db3" ] || first=1
  _m_apt_ensure git python3-pyqt5 python3-pyqt5.qtwebengine sqlite3 || return 1
  tmp="$(mktemp -d "$XX_CACHE_DIR/commstatone.XXXXXX")" || { method_fail disk_full "Could not create a temporary folder in $XX_CACHE_DIR. Check free disk space."; return 1; }
  if ! _apps_git_pin "$(cat_get commstatone url)" "$_COMMSTATONE_COMMIT" "$tmp/src"; then
    rm -rf "$tmp"
    return 1
  fi
  # Reinstalls update the program files but keep your database and settings.
  if ! _apps_copy_keep "$tmp/src" "$dir" traffic.db3 config.ini; then
    rm -rf "$tmp"
    method_fail disk_full "Could not copy CommStat One into $dir. Check free disk space and retry."
    return 1
  fi
  rm -rf "$tmp"
  [ "$first" = 0 ] || _commstatone_clean_db "$dir/traffic.db3" || return 1
  _apps_venv commstatone --system-site-packages || return 1
  _apps_pip_locked commstatone || return 1
  if ! { _apps_write_launcher commstatone "$dir" "$(_apps_data_dir)/venvs/commstatone/bin/python" commstat.py \
      && desktop_app_entry commstatone "CommStat One" "JS8Call net and STATREP tool" "$(_apps_launcher_path commstatone)"; }; then
    method_fail disk_full "Could not write the CommStat One launcher. Check free disk space and retry."
    return 1
  fi
}

commstatone::check() {
  [ -x "$(_apps_launcher_path commstatone)" ] \
    && [ -x "$(_apps_data_dir)/venvs/commstatone/bin/python" ] \
    && [ -f "$(_apps_data_dir)/apps/commstatone/commstat.py" ]
}

commstatone::remove() { _apps_user_remove commstatone commstatone; }

# === WSJT-X ===
# Its settings file is written from your callsign and radio by lib/template.sh
# after every install run; only the installed-check lives here.
wsjtx::check() { m_deb_check wsjtx && command -v wsjtx >/dev/null 2>&1; }

# === Pat ===
# Its settings file is written from your callsign and radio by lib/template.sh
# after every install run; only the installed-check lives here.
pat::check() { m_deb_check pat && command -v pat >/dev/null 2>&1; }

# === ardopcf ===
# One program file, installed into /usr/local/bin (journaled, so it can be undone).
# socat and libasound2-plugins are for the mode that keys the radio through rigctld
# (lib/modes.sh): socat bridges ardopcf's CAT port to rigctld; the ALSA plugins route sound.
ardopcf::install() {
  _m_apt_ensure libasound2t64 socat libasound2-plugins || return 1
  _m_fetch ardopcf || return 1
  _apps_install_bin ardopcf "$_M_FILE" ardopcf || return 1
  _ardopcf_menu_entry
}

# _ardopcf_menu_entry: "ARDOP screen" in the menu (AmRRON · Winlink, as ardopcf's own entry):
# runs '$XX_PREFIX mode gui' in a terminal (it keeps the firewall check) and waits for Enter
# so the messages can be read.
_ardopcf_menu_entry() {
  local dir cmd
  dir="$(desktop_apps_dir)"
  app_icon_install ardopcf
  printf -v cmd "%q mode gui; read -r -p 'Press Enter to close this window. ' _" "$HOME/.local/bin/$XX_PREFIX"
  if ! { mkdir -p "$dir" \
      && desktop_entry_write "$dir/ardopcf.desktop" Type=Application "Name=ARDOP screen" \
        "Comment=ARDOP's web screen (runs: $XX_PREFIX mode gui)" "Exec=bash -c $(_m_desktop_quote "$cmd")" \
        Terminal=true "Icon=$_M_ICON" "Categories=HamRadio;Network;"; }; then
    method_fail disk_full "Could not write the ARDOP screen menu entry in $dir. Check free disk space and retry."
    return 1
  fi
}

ardopcf::check() { [ -x "$(_apps_bin_path ardopcf)" ]; }

# Undo through the journal: puts back a program you already had there.
ardopcf::remove() {
  journal_file_uninstall install "$(_apps_bin_path ardopcf)" \
    || { method_fail unknown "Could not remove $(_apps_bin_path ardopcf). Check that sudo works ('sudo -v') and retry."; return 1; }
  rm -f "$(desktop_apps_dir)/ardopcf.desktop"
  app_icon_remove ardopcf
}

# === findardop ===
# Two small scripts by KM4ACK, each pinned to a gist commit and checked by SHA-256.
# getardoplist is findardop's helper; findardop calls it from /usr/local/bin.
# findvara/getvaralist are the same scripts with every "ardop" changed to "vara"
# (exactly as AmRRON's setup script makes them, GPL-3.0), so they list VARA gateways
# in ~/Documents/vara-list. A nightly user timer refreshes both lists.
_GETARDOPLIST_URL="https://gist.githubusercontent.com/km4ack/2b5db90724cab67ed50cbf48ed223efd/raw/efe402285290b46c700d9d29e285c0686b79314f/getardoplist"
_GETARDOPLIST_SHA=c31cb6e71d1922ec7a080d61c3e01109d4e19be3ffc456202c152f5b4cd55ea8

findardop::install() {
  local own
  _m_fetch findardop || return 1
  own="$_M_FILE"
  fetch_pinned getardoplist "$_GETARDOPLIST_URL" "$_GETARDOPLIST_SHA" || return 1
  _apps_install_bin findardop "$own" findardop || return 1
  _apps_install_bin findardop "$_M_FILE" getardoplist || return 1
  _findardop_vara "$own" findvara || return 1
  _findardop_vara "$_M_FILE" getvaralist
}

# _findardop_vara <pinned script> <name>: install the VARA copy of a checked script.
_findardop_vara() {
  local tmp
  tmp="$(mktemp "$XX_CACHE_DIR/$2.XXXXXX")" || { method_fail disk_full "Could not create a temporary file in $XX_CACHE_DIR. Check free disk space."; return 1; }
  if ! sed 's/ardop/vara/g' "$1" > "$tmp"; then
    rm -f "$tmp"
    method_fail disk_full "Could not make $2 from $(basename "$1"). Check free disk space and retry."
    return 1
  fi
  _apps_install_bin findardop "$tmp" "$2" || { rm -f "$tmp"; return 1; }
  rm -f "$tmp"
}

_FINDARDOP_BINS=(findardop getardoplist findvara getvaralist)
_FINDARDOP_UNITS=(amrron-gatewaylist.service amrron-gatewaylist.timer)

findardop::check() {
  local b
  for b in "${_FINDARDOP_BINS[@]}"; do [ -x "$(_apps_bin_path "$b")" ] || return 1; done
}

# Setup: the nightly refresh (23:30, like KM4ACK's suggested cron line). Needs the
# internet and a configured Pat at that time; otherwise that night's run does nothing.
findardop::configure() {
  # shellcheck disable=SC2034  # read by template_render (indirect expansion)
  XX_GETARDOPLIST_BIN="$(_apps_bin_path getardoplist)"
  # shellcheck disable=SC2034
  XX_GETVARALIST_BIN="$(_apps_bin_path getvaralist)"
  _apps_units_write "${_FINDARDOP_UNITS[@]}" || return 1
  _apps_units_enable amrron-gatewaylist.timer
}

findardop::remove() {
  local b
  _apps_units_remove "${_FINDARDOP_UNITS[@]}" || return 1
  for b in "${_FINDARDOP_BINS[@]}"; do
    journal_file_uninstall install "$(_apps_bin_path "$b")" \
      || { method_fail unknown "Could not remove $b from $(_apps_tgt)/bin. Check that sudo works ('sudo -v') and retry."; return 1; }
  done
}

# === ARIM / gARIM / vARIM ===
# Generic tarball method, plus the libraries each program needs to start.
# The author's binary packages are "portable": the program reads <name>.ini, its
# mailboxes and shared files from the folder it is STARTED in (ARIM 2.12 src/ini.c,
# PORTABLE_BIN uses $PWD). A plain link in ~/.local/bin would start it wherever you
# happen to be, where it finds no .ini and quits. So your data lives in ~/<name> (where
# a source install keeps it, and where AmRRON's scripts look), copied from the package
# once and never overwritten, and the launcher starts the program there. The callsign
# and grid are written into ~/<name>/<name>.ini by lib/template.sh.
arim::install() { _m_apt_ensure libncurses6 libtinfo6 zlib1g || return 1; _apps_arim_install arim; }
garim::install() { _m_apt_ensure libfltk1.3t64 libfltk-images1.3t64 zlib1g || return 1; _apps_arim_install garim "gARIM" "Messages and files over the ARDOP modem"; }
varim::install() { _m_apt_ensure libfltk1.3t64 libfltk-images1.3t64 zlib1g || return 1; _apps_arim_install varim "vARIM" "Messages and files over the VARA modem"; }
arim::check() { _apps_arim_check arim; }
garim::check() { _apps_arim_check garim; }
varim::check() { _apps_arim_check varim; }
arim::remove() { _apps_arim_remove arim; }
garim::remove() { _apps_arim_remove garim; }
varim::remove() { _apps_arim_remove varim; }

# _apps_arim_install <id> [menu name] [menu comment]: unpack, seed ~/<id>, write the
# launcher (and, for the windowed ones, an app-menu entry).
_apps_arim_install() {
  local id="$1" home="$HOME/$1" item
  m_tarball_install "$id" || return 1
  _m_tarball_paths "$id" || return 1
  if ! mkdir -p "$home"; then
    method_fail unknown "Could not create $home for $(cat_name "$id")'s settings and messages. Check free disk space and retry."
    return 1
  fi
  for item in "$id.ini" in.mbox out.mbox sent.mbox files arim-themes; do
    if [ -e "$_M_TDIR/$item" ] && [ ! -e "$home/$item" ]; then
      cp -R "$_M_TDIR/$item" "$home/$item" \
        || { method_fail unknown "Could not copy $item into $home. Check free disk space and retry."; return 1; }
    fi
  done
  # The help files belong to this version: always refreshed.
  if [ -d "$_M_TDIR/doc" ]; then
    { rm -rf "$home/doc" && cp -R "$_M_TDIR/doc" "$home/doc"; } \
      || { method_fail unknown "Could not copy the help files into $home/doc. Check free disk space and retry."; return 1; }
  fi
  if ! { rm -f "$_M_TLINK" && _apps_write_launcher "$id" "$home" "$_M_TDIR/$id"; }; then
    method_fail unknown "Could not write the $id launcher in ~/.local/bin. Check permissions and retry."
    return 1
  fi
  if [ $# -ge 3 ]; then
    local icon=""
    [ ! -f "$_M_TDIR/$id.png" ] || icon="$_M_TDIR/$id.png"
    desktop_app_entry "$id" "$2" "$3" "$(_apps_launcher_path "$id")" "$icon" \
      || { method_fail unknown "Could not add $2 to the app menu. Check permissions on ~/.local/share/applications and retry."; return 1; }
  fi
}

# _apps_arim_check <id>: unpacked, and our launcher (not an older plain link) in place.
_apps_arim_check() {
  _m_tarball_paths "$1" || return 1
  [ -d "$_M_TDIR" ] && [ -x "$_M_TLINK" ] && [ ! -L "$_M_TLINK" ]
}

# _apps_arim_remove <id>: the program, launcher and menu entry; ~/<id> holds your messages.
_apps_arim_remove() {
  m_tarball_remove "$1" || return 1
  rm -f "$(desktop_apps_dir)/$1.desktop"
  [ ! -d "$HOME/$1" ] || ui_note "Removed $(cat_name "$1"), but kept $HOME/$1: it holds your messages, files and $1.ini. Delete it yourself if you don't need it."
}

# === QtTermTCP ===
# A 32-bit program: the framework enables i386 first (i386=yes). It also needs
# the 32-bit Qt5 libraries.
qttermtcp::install() {
  _m_apt_ensure libqt5widgets5t64:i386 libqt5gui5t64:i386 libqt5core5t64:i386 libqt5network5t64:i386 libqt5multimedia5:i386 libqt5serialport5:i386 libgl1:i386 || return 1
  _m_fetch qttermtcp || return 1
  _apps_install_bin qttermtcp "$_M_FILE" QtTermTCP || return 1
  _qttermtcp_menu_entry \
    || { method_fail disk_full "Could not write the QtTermTCP menu entry. Check free disk space and retry."; return 1; }
}

_qttermtcp_menu_entry() {
  desktop_app_entry qttermtcp "QtTermTCP" "Packet radio terminal (BPQ nodes, VARA, ARDOP)" "$(_apps_bin_path QtTermTCP)"
}

qttermtcp::check() { [ -x "$(_apps_bin_path QtTermTCP)" ]; }

qttermtcp::remove() {
  journal_file_uninstall install "$(_apps_bin_path QtTermTCP)" \
    || { method_fail unknown "Could not remove $(_apps_bin_path QtTermTCP). Check that sudo works ('sudo -v') and retry."; return 1; }
  rm -f "$(desktop_apps_dir)/qttermtcp.desktop"
  app_icon_remove qttermtcp
}

# === Mercury ===
# Generic source build (which also builds the Fyne window, mercury-ui). After install:
# a menu entry for the window, and ~/.config/mercury/mercury.ini made once from the
# example Mercury installs (never overwritten: you edit it for your sound card and PTT).
# Adapted from AmRRON's setup script (GPL-3.0).
mercury::configure() {
  local ver ex ini="${XDG_CONFIG_HOME:-$HOME/.config}/mercury/mercury.ini"
  ver="$(_m_ver mercury)" || return 1
  ex="$(_m_opt_dir)/mercury-$ver/share/doc/mercury/mercury.ini.example"
  if [ -x "$(_apps_bin_path mercury-ui)" ]; then
    desktop_app_entry mercury "Mercury Modem" "HF data modem (Mercury)" "$(_apps_bin_path mercury-ui)" \
      || { method_fail disk_full "Could not write the Mercury menu entry. Check free disk space and retry."; return 1; }
  else
    rm -f "$(desktop_apps_dir)/mercury.desktop"
    app_icon_remove mercury
    ui_note "Mercury: the modem is installed (run it with: mercury), but its window could not be built, so there is no menu entry. The reason is in the log (latest.log); to try again run: $XX_PREFIX setup --only mercury"
  fi
  [ ! -e "$ini" ] || return 0
  if [ ! -f "$ex" ]; then
    ui_note "Mercury: no example settings file was found at $ex. Open Mercury Modem from the menu and set your sound card and PTT there; it saves them to $ini."
    return 0
  fi
  { mkdir -p "$(dirname "$ini")" && cp "$ex" "$ini"; } \
    || { method_fail disk_full "Could not create $ini. Check free disk space, then copy $ex to $ini yourself."; return 1; }
  ui_note "Mercury: your settings file is $ini. Set your sound card in it, or in Mercury Modem (menu). For PTT through rigctld set [ptt] method = hamlib, hamlib_model = 2 and device = 127.0.0.1:4532, then start a mode with rigctld ($XX_PREFIX mode) before Mercury; never /dev/radio-cat (rigctld owns it; a second program on that port breaks keying). If you also run VARA, give one of them other ports."
}

mercury::remove() {
  m_source_remove mercury || return 1
  rm -f "$(desktop_apps_dir)/mercury.desktop"
  app_icon_remove mercury
}

# === Modem 73 ===
# Generic deb method; nothing to override.

# === Data2G ===
# Generic appimage method; nothing to override.

# === Ragtime ===
# The download is a zip that holds the AppImage. Unpack it, then install the
# AppImage the same way the generic appimage method does.
ragtime::install() {
  local tmp img name desc
  _m_fetch ragtime || return 1
  _m_apt_ensure unzip libfuse2t64 || return 1
  _m_appimage_paths ragtime || return 1
  name="$(cat_name ragtime)"
  desc="$(cat_get ragtime desc)" || return 1
  tmp="$(mktemp -d "$XX_CACHE_DIR/ragtime.XXXXXX")" || { method_fail disk_full "Could not create a temporary folder in $XX_CACHE_DIR. Check free disk space."; return 1; }
  if ! run_logged unzip -q "$_M_FILE" -d "$tmp"; then
    rm -rf "$tmp"
    method_fail unknown "Could not unpack Ragtime. Delete $_M_FILE and retry."
    return 1
  fi
  img="$(find "$tmp" -maxdepth 3 -type f -iname '*.AppImage' | sed -n 1p)"
  if [ -z "$img" ]; then
    rm -rf "$tmp"
    method_fail dependency "The Ragtime download did not contain an AppImage. Report this."
    return 1
  fi
  if ! { mkdir -p "$HOME/Applications" "$(desktop_apps_dir)" \
      && cp -f "$img" "$_M_APPIMAGE" && chmod +x "$_M_APPIMAGE"; }; then
    rm -rf "$tmp"
    method_fail disk_full "Could not save Ragtime into $HOME/Applications. Check free disk space and retry."
    return 1
  fi
  rm -rf "$tmp"
  desktop_app_entry ragtime "$name" "$desc" "$_M_APPIMAGE" \
    || { method_fail disk_full "Could not write the menu entry $_M_DESKTOP. Check free disk space and retry."; return 1; }
}

ragtime::check() { m_appimage_check ragtime; }
ragtime::remove() { m_appimage_remove ragtime; }

# === Dire Wolf ===
# Its settings file is written from your callsign and radio by lib/template.sh
# after every install run; only the installed-check lives here.
direwolf::check() { m_source_check direwolf && [ -x "$(_apps_bin_path direwolf)" ]; }

# === YAAC ===
# A Java program: unpack the zip into its own folder and add a launcher.
# Reinstalling over an existing folder keeps your settings (YAAC keeps them
# in ~/.config/YAAC, outside this folder).
yaac::install() {
  local dir
  dir="$(_apps_data_dir)/apps/yaac"
  _m_fetch yaac || return 1
  _m_apt_ensure unzip default-jre || return 1
  mkdir -p "$dir" || { method_fail disk_full "Could not create $dir. Check free disk space and retry."; return 1; }
  run_logged unzip -q -o "$_M_FILE" -d "$dir" \
    || { method_fail unknown "Could not unpack YAAC into $dir. Delete $_M_FILE and retry."; return 1; }
  if ! { _apps_write_launcher yaac "$dir" java -jar "$dir/YAAC.jar" \
      && desktop_app_entry yaac "YAAC" "APRS client with maps" "$(_apps_launcher_path yaac)"; }; then
    method_fail disk_full "Could not write the YAAC launcher. Check free disk space and retry."
    return 1
  fi
}

yaac::check() {
  [ -x "$(_apps_launcher_path yaac)" ] && [ -f "$(_apps_data_dir)/apps/yaac/YAAC.jar" ] \
    && pkg_installed default-jre
}

yaac::remove() {
  rm -f "$(_apps_launcher_path yaac)" "$(desktop_apps_dir)/yaac.desktop"
  app_icon_remove yaac
  ui_note "Removed the YAAC launcher but kept $(_apps_data_dir)/apps/yaac. Delete it yourself if you don't need it."
}

# === SDR++ / qdmr ===
# Generic methods; nothing to override.

# === CHIRP ===
# The Flathub CHIRP (CHIRP-next) replaced Linux Mint's old apt package. If an earlier
# run of this installer added the apt package, it is left installed (it may hold your
# habits and menu entry) and you are told how to remove it; it is dropped from our
# record so removing CHIRP later takes only the Flatpak.
_chirp_forget_apt() {
  local f
  _CHIRP_HAD_APT=0
  f="$(_m_pkgs_file chirp)"
  if [ -s "$f" ] && grep -qxF chirp "$f"; then
    if ! { grep -vxF chirp "$f" > "$f.tmp" || [ ! -s "$f.tmp" ]; } || ! mv -f "$f.tmp" "$f"; then
      rm -f "$f.tmp"
      method_fail unknown "Could not update $f. Check free disk space and retry."
      return 1
    fi
    [ -s "$f" ] || rm -f "$f"
    _CHIRP_HAD_APT=1
    if pkg_installed chirp; then
      ui_note "CHIRP now comes from Flathub (the newest version). The older Linux Mint CHIRP this installer added earlier is still installed, so you may see CHIRP twice in the menu. Remove the old one with: sudo apt remove chirp"
    fi
  fi
}

chirp::install() { _chirp_forget_apt || return 1; m_flatpak_install chirp; }

# Also run on remove: someone who upgraded amrron and removes CHIRP without reinstalling
# it still has only the old apt line in the record.
chirp::remove() {
  _chirp_forget_apt || return 1
  # Only the old apt package was ours (now explained): no Flatpak of ours to remove.
  if [ "$_CHIRP_HAD_APT" = 1 ] && [ ! -s "$(_m_pkgs_file chirp)" ]; then return 0; fi
  m_flatpak_remove chirp
}

# === VOACAP (voacapl) ===
# After install, create your personal ~/itshfbc data folder (once; it is never
# overwritten, because you may edit files in it).
voacapl::configure() {
  [ ! -d "$HOME/itshfbc" ] || return 0
  run_logged makeitshfbc \
    || { method_fail dependency "voacapl installed, but 'makeitshfbc' (which creates ~/itshfbc) failed. Run 'makeitshfbc' yourself and check the log (latest.log)."; return 1; }
}

# === PythonProp / NomadNet ===
# Generic methods; nothing to override.

# === Reticulum ===
# Setup step, adapted from AmRRON's setup script (GPL-3.0):
#   - ~/.reticulum/config is created if missing (local AutoInterface). An existing
#     config is kept; only interface blocks it lacks are added.
#   - AmRRONNet (AmRRON's Reticulum hub) is added only when you have stored its network
#     name and passphrase with 'amrron user --set-amrronnet'. Those two values are
#     AmRRON's to hand out, so they are never written into this project; the hub
#     address is the one in AmRRON's public setup script.
#   - The ratspeak.org community hubs Ruby and Emerald are added switched OFF (they
#     connect over the internet); change their interface_enabled to true to use them.
#   - rnsd runs as the user service amrron-rnsd, so every Reticulum app shares one
#     instance. An rnsd.service made by AmRRON's own script is left alone.
_RNS_AMRRONNET_HOST=31.220.30.74
_RNS_AMRRONNET_PORT=4242

_rns_cfg() { printf '%s/.reticulum/config\n' "$HOME"; }

# _rns_has_block <cfg> <name>: 0 when the config has a [[name]] interface.
_rns_has_block() {
  XX_RNS_N="$2" awk '{ l = $0; gsub(/^[ \t]+|[ \t]+$/, "", l) } l == "[[" ENVIRON["XX_RNS_N"] "]]" { f = 1 } END { exit !f }' "$1"
}

# _rns_block <name>: print one interface block (AmRRONNet reads the stored secrets).
_rns_block() {
  case "$1" in
    AmRRONNet)
      printf '\n  [[AmRRONNet]]\n    type = TCPClientInterface\n    interface_enabled = true\n    target_host = %s\n    target_port = %s\n    network_name = %s\n    passphrase = %s\n' \
        "$_RNS_AMRRONNET_HOST" "$_RNS_AMRRONNET_PORT" "$(secret_get amrronnet_name)" "$(secret_get amrronnet_pass)" ;;
    Ruby)
      printf '\n  # ratspeak.org community hub (over the internet). To use it, change interface_enabled below to true.\n  [[Ruby]]\n    type = TCPClientInterface\n    interface_enabled = false\n    target_host = 1.ratspeak.org\n    target_port = 4141\n' ;;
    Emerald)
      printf '\n  # ratspeak.org community hub (over the internet). To use it, change interface_enabled below to true.\n  [[Emerald]]\n    type = TCPClientInterface\n    interface_enabled = false\n    target_host = 2.ratspeak.org\n    target_port = 4242\n' ;;
  esac
}

# _rns_edit <cfg> <awk program> [awk -v args]: rewrite the config atomically (mode 600:
# it may hold the AmRRONNet passphrase).
_rns_edit() {
  local cfg="$1" prog="$2" rc=0
  shift 2
  write_atomic --mode 600 "$cfg" awk "$@" "$prog" "$cfg" || rc=$?
  case "$rc" in
    0) return 0 ;;
    1) method_fail disk_full "Could not create a temporary file next to $cfg. Check free disk space." ;;
    *) method_fail disk_full "Could not update $cfg. Check free disk space and permissions on ~/.reticulum." ;;
  esac
  return 1
}

# _rns_add_block <cfg> <name>: insert the block right after the [interfaces] line
# (added at the end when the file has none), like AmRRON's script does.
_rns_add_block() {
  local cfg="$1" blk
  blk="$(_rns_block "$2")" || return 1
  if ! grep -q '^\[interfaces\][[:space:]]*$' "$cfg"; then
    printf '\n[interfaces]\n' >> "$cfg" || { method_fail disk_full "Could not update $cfg. Check free disk space."; return 1; }
  fi
  XX_RNS_BLK="$blk" _rns_edit "$cfg" '
    /^\[interfaces\][[:space:]]*$/ && !done { print; print ENVIRON["XX_RNS_BLK"]; done = 1; next } { print }'
}

# _rns_drop_block <cfg> <name>: remove the [[name]] block (up to the next [ or [[ line).
# Blank and comment lines met while skipping are held back: if another [ or [[ line
# follows, they belong to it and are printed before it.
_rns_drop_block() {
  XX_RNS_N="$2" _rns_edit "$1" '
    { l = $0; gsub(/^[ \t]+|[ \t]+$/, "", l) }
    l == "[[" ENVIRON["XX_RNS_N"] "]]" { skip = 1; held = ""; next }
    skip && (l == "" || l ~ /^#/) { held = held $0 "\n"; next }
    skip && l ~ /^\[/ { skip = 0; printf "%s", held; held = "" }
    skip { held = ""; next }
    { print }
    END { if (skip) printf "%s", held }'
}

# _rns_have_amrronnet: 0 when both AmRRONNet secrets are stored.
_rns_have_amrronnet() { secret_get amrronnet_name >/dev/null 2>&1 && secret_get amrronnet_pass >/dev/null 2>&1; }

# reticulum_write_config: create or complete ~/.reticulum/config (see the banner above).
reticulum_write_config() {
  local cfg b
  cfg="$(_rns_cfg)"
  if [ ! -f "$cfg" ]; then
    if ! { mkdir -p "$(dirname "$cfg")" && (umask 077; printf '%s\n' \
        '# Reticulum settings, first written by amrron. Edit freely: amrron only ever adds' \
        '# interface blocks that are missing, it never changes the ones you have.' \
        '[reticulum]' '  enable_transport = No' '  share_instance = Yes' '  shared_instance_port = 37428' \
        '  instance_name = default' '' '[logging]' '  loglevel = 4' '' '[interfaces]' '' \
        '  [[Default Interface]]' '    type = AutoInterface' '    interface_enabled = true' > "$cfg"); }; then
      method_fail disk_full "Could not create $cfg. Check free disk space and permissions on your home folder."
      return 1
    fi
  fi
  for b in Emerald Ruby; do
    _rns_has_block "$cfg" "$b" || _rns_add_block "$cfg" "$b" || return 1
  done
  if _rns_have_amrronnet; then
    _rns_has_block "$cfg" AmRRONNet || _rns_add_block "$cfg" AmRRONNet || return 1
  elif ! _rns_has_block "$cfg" AmRRONNet; then
    ui_note "Reticulum: to join AmRRONNet (AmRRON's Reticulum hub), get its network name and passphrase from AmRRON, then run: $XX_PREFIX user --set-amrronnet"
  fi
}

reticulum::configure() {
  local dir
  reticulum_write_config || return 1
  dir="$(user_unit_dir)"
  if [ -e "$dir/rnsd.service" ] || [ -e /etc/systemd/system/rnsd.service ]; then
    ui_note "Reticulum: an rnsd.service from another setup script already runs rnsd, so it was left as it is and amrron-rnsd was not added."
    return 0
  fi
  # pipx puts rnsd in ~/.local/bin unless PIPX_BIN_DIR says otherwise (AmRRON's script
  # looks it up the same way).
  # shellcheck disable=SC2034  # read by template_render (indirect expansion)
  XX_RNSD_BIN="$(command -v rnsd)" || XX_RNSD_BIN=""
  if [ -z "$XX_RNSD_BIN" ] && [ -x "$HOME/.local/bin/rnsd" ]; then XX_RNSD_BIN="$HOME/.local/bin/rnsd"; fi
  if [ -z "$XX_RNSD_BIN" ]; then
    XX_RNSD_BIN="$HOME/.local/bin/rnsd"
    ui_note "Reticulum: rnsd was not found on your PATH, so the amrron-rnsd service expects it at $XX_RNSD_BIN. If it lives elsewhere, run: $XX_PREFIX setup --only reticulum"
  fi
  _apps_units_write amrron-rnsd.service || return 1
  _apps_units_enable amrron-rnsd.service
}

reticulum::remove() {
  _apps_units_remove amrron-rnsd.service || return 1
  m_pipx_remove reticulum || return 1
  [ ! -f "$(_rns_cfg)" ] || ui_note "Removed Reticulum, but kept your settings in $(_rns_cfg). Delete ~/.reticulum yourself if you don't need it."
}

# reticulum_set_amrronnet: ask (hidden input) for AmRRONNet's network name and
# passphrase, store them with secret_put, and rewrite the AmRRONNet block. Enter skips.
# Used by 'amrron user --set-amrronnet'.
reticulum_set_amrronnet() {
  local name pass err rc=0 v re='^[A-Za-z0-9._@+:/!%^&*()=?~ -]+$'
  ui_note "AmRRONNet is AmRRON's Reticulum hub. Its network name and passphrase come from AmRRON (ask your AmRRON contact or see amrron.com); they are stored only on this computer, readable by you alone."
  name="$(ui_input "AmRRONNet network name (hidden; press Enter to skip)" --password)" || name=""
  if [ -z "$name" ]; then
    ui_note "Skipped. Nothing was changed."
    return 0
  fi
  pass="$(ui_input "AmRRONNet passphrase (hidden)" --password)" || pass=""
  if [ -z "$pass" ]; then
    ui_note "Skipped: no passphrase was typed, so nothing was saved."
    return 0
  fi
  for v in "$name" "$pass"; do
    if ! [[ "$v" =~ $re ]] || [[ "$v" == " "* || "$v" == *" " ]]; then
      ui_fail "That value has a character Reticulum's settings file cannot hold (such as # , ' \" [ ]) or starts or ends with a space. Fix: type it exactly as AmRRON gave it; if it really has such a character, ask AmRRON."
      return 1
    fi
  done
  err="$(secret_put amrronnet_name "$name" 2>&1)" || rc=$?
  [ "$rc" -ne 0 ] || err="$(secret_put amrronnet_pass "$pass" 2>&1)" || rc=$?
  pass=""
  if [ "$rc" -ne 0 ]; then
    ui_fail "Could not save the AmRRONNet details (${err##*Error: }). Fix that, then run: $XX_PREFIX user --set-amrronnet"
    return 1
  fi
  ui_ok "Saved the AmRRONNet network name and passphrase."
  if [ -f "$(_rns_cfg)" ]; then
    if ! { _rns_drop_block "$(_rns_cfg)" AmRRONNet && reticulum_write_config; }; then
      ui_fail "Saved, but $(_rns_cfg) could not be updated (see the message above). Fix that, then run: $XX_PREFIX user --set-amrronnet"
      return 1
    fi
    ui_ok "Added AmRRONNet to $(_rns_cfg)."
    if user_session_ok && [ -e "$(user_unit_dir)/amrron-rnsd.service" ]; then
      run_logged systemctl --user try-restart amrron-rnsd.service \
        || ui_note "Restart Reticulum to use it: systemctl --user restart amrron-rnsd"
    fi
  else
    ui_note "Reticulum is not set up yet; AmRRONNet is added when you install it: $XX_PREFIX setup --only reticulum"
  fi
}

# === MeshChatX ===
# MeshChatX converts old MeshChat data on first run, so copy it aside first.
meshchatx::install() {
  local src="$HOME/.reticulum-meshchat" bak
  bak="$src.backup-$(date +%Y%m%d)"
  if [ -d "$src" ] && [ ! -e "$bak" ]; then
    if ! cp -a "$src" "$bak"; then
      method_fail disk_full "Could not back up $src before installing MeshChatX. Free some disk space and retry."
      return 1
    fi
    log_info "Backed up $src to $bak"
  fi
  m_deb_install meshchatx
}

# === GPS tools ===
# Generic apt method; nothing to override.

# === SDR++ ===
# USB permissions for RTL-SDR, HackRF and Airspy receivers (udev rules + plugdev group),
# journaled under "radio" (lib/radio.sh). The RTL-SDR TV-driver blacklist is only added
# when the user says they have that stick: amrron radio --rtlsdr.
sdrpp::configure() { radio_sdr_apply; }

# === Conky ===
# The panel rows come from ~/.config/<name>/conky-sections (seeded once from
# config/conky/conky-sections.default, never overwritten). Each row is
# `Label|field`; configure turns them into Conky lines and renders
# config/templates/conky.conf.tmpl to ~/.config/conky/<name>.conf.
# nets.conf (the "Next net" rows) is seeded the same way. An "amcon" row also
# switches on the amrron-amcon.timer user unit that fetches the AmCON level; with no
# such row the timer is switched off, so nothing is fetched unless it is shown.
conky::configure() {
  local sections="$XX_CONFIG_DIR/conky-sections" status qstatus n=0 line label field body i amcon=off
  local conf="${XDG_CONFIG_HOME:-$HOME/.config}/conky/$XX_NAME.conf"
  local auto="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/$XX_NAME-conky.desktop"
  status="$XX_REPO_DIR/config/conky/amrron-status.sh"
  if [ ! -f "$sections" ]; then
    { mkdir -p "$XX_CONFIG_DIR" && cp "$XX_REPO_DIR/config/conky/conky-sections.default" "$sections"; } \
      || { method_fail unknown "Could not create $sections. Check free disk space and permissions on ~/.config."; return 1; }
  fi
  if [ ! -f "$XX_CONFIG_DIR/nets.conf" ]; then
    cp "$XX_REPO_DIR/config/conky/nets.conf.default" "$XX_CONFIG_DIR/nets.conf" \
      || { method_fail unknown "Could not create $XX_CONFIG_DIR/nets.conf. Check free disk space and permissions on ~/.config."; return 1; }
  fi
  case "$status" in
    *[\$\{\}\'\"]*|*$'\n'*)
      method_fail unknown "The installer folder path ($status) contains a character Conky cannot handle ( \$ { } quotes). Move the installer to a plain path such as ~/.local/share and run 'amrron setup --only conky' again."
      return 1 ;;
  esac
  qstatus="$(_apps_sq "$status")"
  CONKY_ACCENT="${XX_ACCENT:-#FF8C00}"; CONKY_ACCENT="${CONKY_ACCENT#\#}"
  # shellcheck disable=SC2034  # CONKY_* are read by template_render (indirect expansion)
  CONKY_TITLE="${XX_DISPLAY_NAME:-$XX_NAME} Station"
  for i in $(seq 1 16); do unset "CONKY_L$i"; done
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line#"${line%%[![:space:]]*}"}"
    case "$line" in ''|'#'*) continue ;; esac
    label="${line%%|*}"; field="${line#*|}"
    label="${label%"${label##*[![:space:]]}"}"
    field="${field#"${field%%[![:space:]]*}"}"; field="${field%"${field##*[![:space:]]}"}"
    if [[ "$line" != *'|'* ]] || [ -z "$label" ] || [[ "$label" == *[\$\{\}\]]* ]]; then
      log_warn "Conky: skipped the row '$line' in $sections (use Label|field, with no \$ { } or ] in the label)."
      continue
    fi
    case "$field" in
      utc) body='${tztime UTC %H:%M:%S}' ;;
      local) body='${time %H:%M:%S %Z}' ;;
      cpu) body='${cpu cpu0}%' ;;
      mem) body='${memperc}%' ;;
      call|grid|mode|rig|radio|ip|battery) body="\${execi 5 $qstatus $field}" ;;
      temp|wifi) body="\${execi 10 $qstatus $field}" ;;
      nextnet|netwhen) body="\${execi 30 $qstatus $field}" ;;
      amcon) body="\${execi 60 $qstatus $field}" ;;
      *) log_warn "Conky: skipped the row '$line' in $sections: '$field' is not one of call grid mode rig radio ip battery utc local amcon nextnet netwhen cpu mem temp wifi."
         continue ;;
    esac
    if [ "$n" -ge 16 ]; then
      log_warn "Conky: only the first 16 rows of $sections are shown."
      break
    fi
    [ "$field" != amcon ] || amcon=on
    n=$((n + 1))
    printf -v "CONKY_L$n" '%s' "\${color1}$label\${color}\${alignr}$body"
  done < "$sections"
  # The weekly update check's row, below your rows: shown only while a release is waiting
  # (lib/updatecheck.sh writes the file). Not in conky-sections, so existing panels get it.
  # shellcheck disable=SC2034  # read by template_render (indirect expansion)
  CONKY_UPDATE=""
  # shellcheck disable=SC2034
  case "$XX_STATE_DIR" in
    *[!A-Za-z0-9_./-]*) log_warn "Conky: no Update row, because the folder $XX_STATE_DIR has a character Conky cannot handle." ;;
    *) CONKY_UPDATE="\${if_existing $XX_STATE_DIR/update-available}\${color1}Update\${color}\${alignr}\${execi 300 $qstatus update}\${endif}" ;;
  esac
  template_render "$(_tpl_dir)/conky.conf.tmpl" "$conf" \
    || { method_fail unknown "Could not write the Conky config $conf. Read the message above, then run 'amrron setup --only conky' again."; return 1; }
  { mkdir -p "$(dirname "$auto")" \
    && desktop_entry_write "$auto" Type=Application "Name=Conky status panel" "Comment=AmRRON station status on the desktop" \
      "Exec=conky -c $(_m_desktop_quote "$conf")" X-GNOME-Autostart-Delay=10 X-GNOME-Autostart-enabled=true Terminal=false; } \
    || { method_fail unknown "Could not write the autostart entry $auto. Check free disk space and permissions on ~/.config."; return 1; }
  _apps_amcon_timer "$amcon"
  if [ -n "${DISPLAY:-}" ] && ! pgrep -u "$(id -u)" -f "conky.*$XX_NAME.conf" >/dev/null 2>&1; then
    run_logged conky -d -c "$conf" \
      || log_warn "Conky could not start now. It will start at your next login; to try again run: conky -c $conf"
  fi
}

# conky::remove: the package, plus the panel's autostart entry and the AmCON timer.
conky::remove() {
  _apps_amcon_timer off
  rm -f "${XDG_CONFIG_HOME:-$HOME/.config}/autostart/$XX_NAME-conky.desktop"
  m_apt_remove conky
}

# _apps_amcon_timer <on|off>: install and start, or stop and remove, the
# amrron-amcon.timer user unit. Problems are warnings: the panel works without it
# (the AmCON row then says how old its value is).
_apps_amcon_timer() {
  local dir out
  local svc="amrron-amcon.service" tmr="amrron-amcon.timer"
  dir="$(user_unit_dir)"
  if [ "$1" = on ]; then
    # shellcheck disable=SC2034  # read by template_render (indirect expansion)
    AMCON_FETCH="$XX_REPO_DIR/config/conky/amrron-amcon-fetch.sh"
    case "$AMCON_FETCH" in
      *[\"\\%\$]*|*$'\n'*)
        log_warn "Conky: the AmCON level cannot be fetched because the installer folder ($XX_REPO_DIR) has a character systemd cannot handle (\" \\ % \$). Move the installer to a plain path such as ~/.local/share and run '$XX_PREFIX setup --only conky' again."
        return 0 ;;
    esac
    if ! { template_render "$(_tpl_dir)/systemd/$svc.tmpl" "$dir/$svc" \
           && template_render "$(_tpl_dir)/systemd/$tmr.tmpl" "$dir/$tmr"; }; then
      log_warn "Conky: could not write the AmCON timer into $dir (see the message above), so the AmCON level will not update. Run '$XX_PREFIX setup --only conky' again."
      return 0
    fi
    if ! out="$(systemctl --user daemon-reload 2>&1 && systemctl --user enable --now "$tmr" 2>&1)"; then
      log_warn "Conky: the AmCON timer could not be started now (${out:-no message}). It starts at your next login; to start it now run: systemctl --user enable --now $tmr"
    fi
    return 0
  fi
  [ -e "$dir/$tmr" ] || [ -e "$dir/$svc" ] || return 0
  out="$(systemctl --user disable --now "$tmr" 2>&1)" \
    || log_warn "Conky: could not stop the AmCON timer (${out:-no message}). Stop it with: systemctl --user disable --now $tmr"
  rm -f "$dir/$tmr" "$dir/$svc" \
    || { log_warn "Conky: could not delete $dir/$tmr and $dir/$svc. Delete them by hand."; return 0; }
  out="$(systemctl --user daemon-reload 2>&1)" \
    || log_warn "Conky: systemd did not reload its unit list (${out:-no message}); it will at your next login."
}

# === Shared helper for several .deb files ===

# _apps_apt_install_debs <file>...: install downloaded .deb files in ONE apt call
# (apt works out their dependencies). The files must sit in the same folder.
_apps_apt_install_debs() {
  local dir old f rc=0
  local -a args=()
  dir="$(dirname "$1")"
  for f in "$@"; do
    args+=("./$(basename "$f")")
  done
  _m_apt_refresh || return 1
  old="$PWD"
  cd "$dir" || { method_fail dependency "Could not open the download folder $dir."; return 1; }
  _m_apt_sudo DEBIAN_FRONTEND=noninteractive apt-get install -y "${args[@]}" || rc=$?
  cd "$old" || log_warn "Could not return to $old."
  return "$rc"
}

# _apps_service_off <unit>: switch a service off now and at boot. Without a running
# systemd (a container) `--root=/` edits the unit links directly.
_apps_service_off() {
  if [ -d "${XX_SYSTEMD_DIR:-/run/systemd/system}" ]; then
    run_logged sudo systemctl disable --now "$1"
  else
    run_logged sudo systemctl --root=/ disable "$1.service"
  fi
}

# === Proton Mail ===
# Proton publishes a version list. Read it, take the STABLE .deb, download it and
# check Proton's own SHA-512 before installing (the file's name always says "beta").
_PROTON_MANIFEST_URL="https://proton.me/download/mail/linux/version.json"
# Never accept an older version than the one we tested (a replayed old manifest).
_PROTON_MIN_VER=1.16.1

protonmail::install() {
  local manifest row ver url want got
  _m_apt_ensure jq || return 1
  fetch_pinned "Proton's version list" "$_PROTON_MANIFEST_URL" float protonmail.version.json 3>/dev/null || return 1
  manifest="$_M_FILE"
  row="$(jq -r 'first(.Releases[] | select(.CategoryName == "Stable")) as $r
      | first($r.File[] | select(.Identifier | test("deb"))) as $f
      | [$r.Version, $f.Url, $f.Sha512CheckSum] | @tsv' "$manifest" 2>>"${XX_LOG_FILE:-/dev/null}")" || row=""
  IFS=$'\t' read -r ver url want <<< "$row"
  want="$(printf '%s' "$want" | tr '[:upper:]' '[:lower:]')"
  if [ -z "$ver" ] || ! cat_valid_ver "$ver" \
      || [[ "$url" != https://proton.me/download/mail/linux/* ]] \
      || ! [[ "$want" =~ ^[0-9a-f]{128}$ ]]; then
    method_fail download "Proton's version list did not have a stable .deb with a checksum, so Proton Mail was not installed. Try again later, or download it from https://proton.me/mail/download."
    return 1
  fi
  if [ "$(printf '%s\n%s\n' "$_PROTON_MIN_VER" "$ver" | sort -V | sed -n 1p)" != "$_PROTON_MIN_VER" ]; then
    method_fail checksum "Proton's version list offers Proton Mail $ver, which is older than $_PROTON_MIN_VER, the oldest version we tested. It was not installed. Try again later and report this if it repeats."
    return 1
  fi
  fetch_pinned "Proton Mail $ver" "$url" float "protonmail-$ver.deb" 3>/dev/null || return 1
  got="$(sha512sum "$_M_FILE")" || got=""
  got="${got%% *}"
  if [ "$got" != "$want" ]; then
    rm -f "$_M_FILE" "$_M_FILE.sha256"
    method_fail checksum "The Proton Mail download does not match the SHA-512 Proton published, so it was not installed. The file was deleted. Try again, and report this if it repeats."
    return 1
  fi
  log_info "Proton Mail $ver matches Proton's SHA-512."
  _m_missing_pkgs proton-mail
  _apps_apt_install_debs "$_M_FILE" || return 1
  _m_pkgs_record protonmail "${_M_NEW[@]}"
}

protonmail::check() { pkg_installed proton-mail; }
protonmail::remove() { _m_apt_remove_ours protonmail proton-mail; }

# === VeraCrypt ===
# The .deb is pinned by SHA-256 like any other, and ALSO checked against VeraCrypt's
# detached signature (.sig). The signing key must be the one whose fingerprint is
# published on https://veracrypt.io/en/Downloads.html.
_VERACRYPT_FPR=5069A233D55A0EEB174A5FC3821ACD02680D16DE
_VERACRYPT_KEY_URL="https://veracrypt.io/VeraCrypt_PGP_public_key.asc"
_VERACRYPT_SIG_SHA=c7f4d6d10f504fd064f9a19006e294b85cdd527c182e85bdc749175a3062f592

veracrypt::install() {
  local deb sig key fprs gh status ver sigurl
  ver="$(_m_ver veracrypt)" || return 1
  sigurl="${_VERACRYPT_SIG_URL:-https://github.com/VeraCrypt/VeraCrypt/releases/download/VeraCrypt_$ver/veracrypt-$ver-Ubuntu-24.04-amd64.deb.sig}"
  _m_fetch veracrypt || return 1
  deb="$_M_FILE"
  fetch_pinned "the VeraCrypt signature" "$sigurl" "$_VERACRYPT_SIG_SHA" veracrypt.deb.sig 3>/dev/null || return 1
  sig="$_M_FILE"
  fetch_pinned "the VeraCrypt signing key" "$_VERACRYPT_KEY_URL" float veracrypt.signing-key 3>/dev/null || return 1
  key="$_M_FILE"
  fprs="$(_m_key_primary_fprs "$key")" \
    || { method_fail dependency "Could not read the VeraCrypt signing key (is gnupg installed? try 'sudo apt install gnupg'). Details are in the log (latest.log)."; return 1; }
  if [ "$fprs" != "$_VERACRYPT_FPR" ]; then
    method_fail checksum "The VeraCrypt signing key is not the one we expect, so VeraCrypt was not installed. This could mean VeraCrypt changed its key; report it and try again later."
    return 1
  fi
  gh="$(mktemp -d "$XX_CACHE_DIR/gpg.XXXXXX")" || { method_fail disk_full "Could not create a temporary folder in $XX_CACHE_DIR. Check free disk space."; return 1; }
  if ! { chmod 700 "$gh" && run_logged env GNUPGHOME="$gh" gpg --batch --import "$key"; }; then
    rm -rf "$gh"
    method_fail dependency "Could not load the VeraCrypt signing key. Retry; details are in the log (latest.log)."
    return 1
  fi
  status="$(GNUPGHOME="$gh" gpg --batch --status-fd 1 --verify "$sig" "$deb" 2>>"${XX_LOG_FILE:-/dev/null}")" || status=""
  rm -rf "$gh"
  if ! printf '%s\n' "$status" | awk -v f="$_VERACRYPT_FPR" '$1 == "[GNUPG:]" && $2 == "VALIDSIG" && $NF == f { ok = 1 } END { exit !ok }'; then
    method_fail checksum "The VeraCrypt download is not signed by VeraCrypt's key, so it was not installed. The file may be damaged or tampered with; try again, and report this if it repeats."
    return 1
  fi
  log_info "VeraCrypt's signature is valid."
  m_deb_install veracrypt
}

# === GPS tools ===
# Ubuntu's gpsd ships USBAUTO="true", and its udev rules hand USB serial chips that radios use
# (10c4:ea60 Digirig and Icom CP2102, 067b:2303 Prolific CAT cables) to gpsd. Once a gpsd client
# watches, gpsd would open them: raising RTS keys a Digirig, and its probe bytes land on the CAT
# port beside rigctld. So installing the GPS tools turns the auto-grab off (journaled; AmRRON's
# script does the same), and removing them puts it back. `amrron grid --gps-time` names the GPS.
_gps_usbauto() { # _gps_usbauto <true|false>: the command that sets USBAUTO in gpsd's defaults
  local f="${XX_GPSD_DEFAULT:-/etc/default/gpsd}"
  printf "if [ -e '%s' ]; then sudo sed -i 's/^USBAUTO=.*/USBAUTO=\"%s\"/' '%s'; fi" "$f" "$1" "$f"
}

gps::install() {
  m_apt_install gps || return 1
  journal_cmd install "$(_gps_usbauto false)" "$(_gps_usbauto true)" \
    || { method_fail dependency "GPS tools installed, but gpsd's USB auto-start could not be turned off. Set USBAUTO=\"false\" in /etc/default/gpsd yourself (it stops gpsd grabbing the radio's USB port)."; return 1; }
}

gps::remove() {
  # GPS time sync needs gpsd and chrony: take it back first.
  gps_time_off || return 1
  journal_cmd_uninstall install "$(_gps_usbauto false)" \
    || { method_fail dependency "Could not put gpsd's USB auto-start setting back. See latest.log, then retry."; return 1; }
  m_apt_remove gps
}

# === Wireshark ===
# Ask the package to let your user capture packets without root, then add you to
# the 'wireshark' group (both journaled). You must log out and in once.
wireshark::install() {
  local on off
  on="echo 'wireshark-common wireshark-common/install-setuid boolean true' | sudo debconf-set-selections"
  off="echo 'wireshark-common wireshark-common/install-setuid boolean false' | sudo debconf-set-selections"
  journal_cmd install "$on" "$off" \
    || { method_fail dependency "Could not prepare Wireshark's capture permission. Check that sudo works ('sudo -v') and retry."; return 1; }
  m_apt_install wireshark || return 1
  journal_group_add install wireshark \
    || { method_fail dependency "Wireshark installed, but adding you to the 'wireshark' group failed. Run 'sudo usermod -aG wireshark $USER' yourself, then log out and back in."; return 1; }
  ui_note "Wireshark: log out and back in once so you can capture network traffic."
}

# === OpenSnitch ===
# Two .debs (the daemon and its window; the window URL follows the catalog version). The daemon would start asking about every
# connection straight away, so it is switched off after install; Hardening turns it on.
# (Without a running systemd, e.g. in a container, `--root=/` edits the unit links directly.)
_OPENSNITCH_UI_SHA=3597e6ae5eedbf706622cd64bddc9649acca165ac1f63a444585dfda5435003d

opensnitch::install() {
  local daemon ui ver url auto app pkgs
  ver="$(_m_ver opensnitch)" || return 1
  url="${_OPENSNITCH_UI_URL:-https://github.com/evilsocket/opensnitch/releases/download/v$ver/python3-opensnitch-ui_$ver-1_all.deb}"
  _m_fetch opensnitch || return 1
  daemon="$_M_FILE"
  fetch_pinned "the OpenSnitch window program" "$url" "$_OPENSNITCH_UI_SHA" "python3-opensnitch-ui_$ver-1_all.deb" 3>/dev/null || return 1
  ui="$_M_FILE"
  pkgs="$(_m_pkgs opensnitch)" || return 1
  _m_words "$pkgs"
  _m_missing_pkgs "${_M_WORDS[@]}"
  _apps_apt_install_debs "$daemon" "$ui" || return 1
  _m_pkgs_record opensnitch "${_M_NEW[@]}"
  _apps_service_off opensnitch \
    || { method_fail dependency "OpenSnitch installed, but its background service could not be turned off. Run 'sudo systemctl disable --now opensnitch' yourself."; return 1; }
  # No tray icon at login until Hardening turns OpenSnitch on (undo puts the link back).
  auto="${XX_AUTOSTART_DIR:-/etc/xdg/autostart}/opensnitch_ui.desktop"
  app="${XX_OPENSNITCH_UI_DESKTOP:-/usr/share/applications/opensnitch_ui.desktop}"
  journal_cmd install "sudo rm -f $auto" "if [ -e $app ]; then sudo ln -sf $app $auto; fi" \
    || { method_fail dependency "OpenSnitch installed, but its tray icon could not be kept from starting at login. Run 'sudo rm $auto' yourself."; return 1; }
}

# === Fail2ban ===
# The noble package turns on an SSH jail and starts the service as soon as it is
# installed. Install it, then switch it off: only Hardening turns it on.
fail2ban::install() {
  m_apt_install fail2ban || return 1
  _apps_service_off fail2ban \
    || { method_fail dependency "Fail2ban installed, but its background service could not be turned off. Run 'sudo systemctl disable --now fail2ban' yourself."; return 1; }
}

# === Wine ===
# Linux Mint's own packages (with 32-bit support, turned on by `i386=yes`), plus
# upstream's newer winetricks script, pinned by SHA-256, installed over the old one.
wine::install() {
  m_apt_install wine || return 1
  _m_fetch wine || return 1
  _apps_install_bin wine "$_M_FILE" winetricks
}

wine::check() { m_apt_check wine && [ -x "$(_apps_bin_path winetricks)" ]; }

wine::remove() {
  m_apt_remove wine || return 1
  journal_file_uninstall install "$(_apps_bin_path winetricks)" \
    || { method_fail unknown "Wine was removed, but the newer winetricks in $(_apps_tgt)/bin could not be. Check that sudo works ('sudo -v') and retry."; return 1; }
}

# === Universal Android Debloater (uad-ng) ===
# The tarball holds one program, uad-ng-noselfupdate-linux. A short `uad-ng` command
# and a menu entry are added after it is unpacked.
uad-ng::install() {
  m_tarball_install uad-ng || return 1
  ln -sfn "$HOME/.local/bin/uad-ng-noselfupdate-linux" "$HOME/.local/bin/uad-ng" \
    || { method_fail unknown "Could not add the short 'uad-ng' command in ~/.local/bin. Check permissions and retry."; return 1; }
  desktop_app_entry uad-ng "Universal Android Debloater" "Remove unwanted apps from an Android phone" "$HOME/.local/bin/uad-ng-noselfupdate-linux" \
    || { method_fail disk_full "Could not write the UAD menu entry. Check free disk space and retry."; return 1; }
}

uad-ng::remove() {
  m_tarball_remove uad-ng || return 1
  rm -f "$HOME/.local/bin/uad-ng" "$(desktop_apps_dir)/uad-ng.desktop"
  app_icon_remove uad-ng
}

# === Vicinae ===
# Does what vicinae.com's install script does with "--prefix ~/.local" (read from
# https://vicinae.com/install, v0.31.2 era), but from the pinned AppImage instead of
# "latest", and without piping a script: unpack the AppImage (--appimage-extract, no
# FUSE needed) into ~/.local/lib/vicinae, link ~/.local/bin/vicinae, copy its menu
# entries (Exec pointed at that program), URL handler, icon and themes.
# Left out on purpose:
#   - their systemd user service: Cinnamon never starts graphical-session.target, so it
#     would not run; a login (autostart) entry starts "vicinae server" instead;
#   - root-only steps (setcap cap_dac_override on the input server, uinput module): that
#     capability lets the program open any file, for every user; it only serves snippets
#     and paste, which do not work on X11 anyway.
# Alt+Space opens it (keys_shortcut_set, lib/keys.sh). A settings template the
# maintainer ships in config/vicinae/ (*.json, *.jsonc) is imported once there is one.
_apps_vicinae_lib() { printf '%s/.local/lib/vicinae\n' "$HOME"; }
_apps_vicinae_link() { printf '%s/.local/bin/vicinae\n' "$HOME"; }
_apps_vicinae_apps() { printf '%s/applications\n' "${XDG_DATA_HOME:-$HOME/.local/share}"; }
_apps_vicinae_icon() { printf '%s/icons/hicolor/512x512/apps/vicinae.png\n' "${XDG_DATA_HOME:-$HOME/.local/share}"; }
_apps_vicinae_themes() { printf '%s/vicinae/themes\n' "${XDG_DATA_HOME:-$HOME/.local/share}"; }
_apps_vicinae_autostart() { printf '%s/autostart/%s-vicinae.desktop\n' "${XDG_CONFIG_HOME:-$HOME/.config}" "$XX_PREFIX"; }

# _apps_vicinae_exec: the program as an Exec word (quoted only when it must be).
_apps_vicinae_exec() {
  local p
  p="$(_apps_vicinae_link)"
  if [[ "$p" =~ ^[A-Za-z0-9_./+-]+$ ]]; then printf '%s\n' "$p"; else _m_desktop_quote "$p"; fi
}

# _apps_vicinae_command: the shortcut's command line (GLib shell syntax).
_apps_vicinae_command() {
  local p
  p="$(_apps_vicinae_link)"
  if [[ "$p" =~ ^[A-Za-z0-9_./+-]+$ ]]; then printf '%s toggle\n' "$p"; else printf '%s toggle\n' "$(_apps_sq "$p")"; fi
}

# _apps_vicinae_desktop <src> <dest>: copy a menu entry, "Exec=vicinae …" -> the real program.
_apps_vicinae_desktop() {
  local line ex
  ex="$(_apps_vicinae_exec)"
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      Exec=vicinae) line="Exec=$ex" ;;
      "Exec=vicinae "*) line="Exec=$ex ${line#Exec=vicinae }" ;;
    esac
    printf '%s\n' "$line"
  done < "$1" > "$2.tmp" && mv -f "$2.tmp" "$2"
}

# _apps_vicinae_files <lib> <applications dir>: menu entries, icon and themes.
_apps_vicinae_files() {
  local lib="$1" apps="$2" f icon
  icon="$(_apps_vicinae_icon)"
  mkdir -p "$apps" "$(_apps_vicinae_themes)" "${icon%/*}" || return 1
  for f in "$lib"/usr/share/applications/vicinae*.desktop; do
    [ ! -f "$f" ] || _apps_vicinae_desktop "$f" "$apps/${f##*/}" || return 1
  done
  [ ! -f "$lib/usr/share/icons/hicolor/512x512/apps/vicinae.png" ] \
    || cp -f "$lib/usr/share/icons/hicolor/512x512/apps/vicinae.png" "$icon" || return 1
  [ ! -d "$lib/usr/share/vicinae/themes" ] || cp -rf "$lib/usr/share/vicinae/themes/." "$(_apps_vicinae_themes)/"
}

vicinae::install() {
  local tmp root lib bin f apps old
  _m_fetch vicinae || return 1
  lib="$(_apps_vicinae_lib)"
  tmp="$(mktemp -d "$XX_CACHE_DIR/vicinae.XXXXXX")" \
    || { method_fail disk_full "Could not create a folder in $XX_CACHE_DIR. Check free disk space and retry."; return 1; }
  root="$tmp/squashfs-root"
  if ! { cp "$_M_FILE" "$tmp/Vicinae.AppImage" && chmod 700 "$tmp/Vicinae.AppImage" \
      && ( cd "$tmp" && run_logged ./Vicinae.AppImage --appimage-extract ) \
      && [ -d "$root/usr" ]; }; then
    rm -rf "$tmp"
    method_fail build "Could not unpack the Vicinae download. Delete ~/.cache/$XX_NAME/downloads and retry; details are in the log (latest.log)."
    return 1
  fi
  bin="usr/bin/vicinae"
  [ -f "$root/$bin" ] || bin=AppRun
  if [ ! -f "$root/$bin" ]; then
    rm -rf "$tmp"
    method_fail build "The Vicinae download has no vicinae program inside. Report this."
    return 1
  fi
  # Their installer's fix_permissions (the AppImage ships some folders without o+rx).
  if ! { chmod -R u=rwX,go=rX "$root" && mkdir -p "${lib%/*}" "$HOME/.local/bin" \
      && rm -rf "$lib" && mv "$root" "$lib" && rm -rf "$tmp" \
      && ln -sfn "$lib/$bin" "$(_apps_vicinae_link)"; }; then
    rm -rf "$tmp"
    method_fail disk_full "Could not put Vicinae into $lib. Check free disk space and retry."
    return 1
  fi
  apps="$(_apps_vicinae_apps)"
  if ! _apps_vicinae_files "$lib" "$apps"; then
    method_fail disk_full "Could not add Vicinae's menu entries, icon or themes. Check free disk space and retry."
    return 1
  fi
  # Makes the vicinae:// links (used by extensions' sign-in) open in Vicinae.
  if command -v update-desktop-database >/dev/null 2>&1; then
    run_logged update-desktop-database "$apps" || log_warn "update-desktop-database failed; vicinae:// links may not open until you log out and in."
  fi
  f="$(_apps_vicinae_autostart)"
  if ! { mkdir -p "${f%/*}" \
      && desktop_entry_write "$f" Type=Application "Name=Vicinae launcher" \
           "Comment=Starts the Vicinae launcher in the background (added by $XX_PREFIX)" \
           "Exec=$(_apps_vicinae_exec) server --replace" NoDisplay=true X-GNOME-Autostart-enabled=true; }; then
    method_fail disk_full "Could not add Vicinae to the programs that start at login. Check free disk space and retry."
    return 1
  fi
  # The AppImage an older version of this installer put in ~/Applications.
  old="$HOME/Applications/Vicinae.AppImage"
  [ ! -e "$old" ] || rm -f "$old" || log_warn "Could not delete the old $old; delete it yourself."
  # Start it now in a desktop session; otherwise it starts at the next login.
  if [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ] && command -v setsid >/dev/null 2>&1; then
    setsid -f "$(_apps_vicinae_link)" server --replace </dev/null >/dev/null 2>&1 \
      || ui_note "Vicinae will start at your next login (starting it now did not work)."
  fi
}

vicinae::check() {
  [ -f "$(_apps_vicinae_lib)/usr/bin/vicinae" ] || [ -f "$(_apps_vicinae_lib)/AppRun" ] || return 1
  [ -L "$(_apps_vicinae_link)" ] && [ -e "$(_apps_vicinae_link)" ]
}

# _apps_vicinae_template: import config/vicinae/*.json(c), if the maintainer ships any.
_apps_vicinae_template() {
  local src="${XX_VICINAE_TEMPLATE_DIR:-$XX_REPO_DIR/config/vicinae}" cfg f names="" n
  local -a files=()
  for f in "$src"/*.json "$src"/*.jsonc; do [ ! -f "$f" ] || files+=("$f"); done
  if [ "${#files[@]}" -eq 0 ]; then
    log_info "No Vicinae template in $src yet; nothing imported."
    return 0
  fi
  cfg="${XDG_CONFIG_HOME:-$HOME/.config}/vicinae"
  mkdir -p "$cfg" || { ui_note "Could not create $cfg, so the AmRRON Vicinae settings were not added. Check permissions, then run: $XX_PREFIX setup --reinstall --only vicinae"; return 0; }
  for f in "${files[@]}"; do
    n="$XX_PREFIX-${f##*/}"
    cp -f "$f" "$cfg/$n" || { ui_note "Could not copy $n into $cfg. Check free disk space, then run: $XX_PREFIX setup --reinstall --only vicinae"; return 0; }
    names+="${names:+, }\"$n\""
  done
  if [ ! -e "$cfg/settings.json" ]; then
    printf '{\n  "imports": [%s]\n}\n' "$names" > "$cfg/settings.json" \
      || ui_note "Could not write $cfg/settings.json. Check free disk space, then run: $XX_PREFIX setup --reinstall --only vicinae"
    return 0
  fi
  # Your settings.json is yours (Vicinae also writes to it): never edited, only checked.
  for f in "${files[@]}"; do
    grep -qF "\"$XX_PREFIX-${f##*/}\"" "$cfg/settings.json" && continue
    ui_note "Vicinae: to use the $XX_DISPLAY_NAME settings, add this line inside the { } of $cfg/settings.json:  \"imports\": [$names],"
    return 0
  done
}

# The shortcut's name in Keyboard settings: ours alone, so a "Vicinae" shortcut you made
# yourself is never taken over or removed.
_apps_vicinae_shortcut() { printf 'Vicinae (%s)\n' "$XX_PREFIX"; }

vicinae::configure() {
  _apps_vicinae_template
  keys_shortcut_set "$(_apps_vicinae_shortcut)" "<Alt>space" "$(_apps_vicinae_command)" vicinae "vicinae toggle" \
    || ui_note "Vicinae is installed, but Alt+Space could not be set up (see: $XX_PREFIX log). Set it yourself in Keyboard settings: a custom shortcut running '$(_apps_vicinae_command)'."
}

vicinae::remove() {
  local lib f td
  lib="$(_apps_vicinae_lib)"
  td="$(_apps_vicinae_themes)"
  keys_shortcut_unset "$(_apps_vicinae_shortcut)" "<Alt>space" "$(_apps_vicinae_command)" vicinae \
    || { method_fail unknown "Could not remove the Alt+Space shortcut for Vicinae. Remove it in Keyboard settings, Shortcuts, then retry."; return 1; }
  # Only what came out of our copy of the AppImage (its file names), nothing of yours.
  for f in "$lib"/usr/share/applications/vicinae*.desktop; do
    [ ! -e "$f" ] || rm -f "$(_apps_vicinae_apps)/${f##*/}"
  done
  for f in "$lib"/usr/share/vicinae/themes/*; do
    [ ! -e "$f" ] || rm -rf "${td:?}/${f##*/}"
  done
  [ ! -f "$lib/usr/share/icons/hicolor/512x512/apps/vicinae.png" ] || rm -f "$(_apps_vicinae_icon)"
  if [ -L "$(_apps_vicinae_link)" ]; then rm -f "$(_apps_vicinae_link)"; fi
  rm -f "$(_apps_vicinae_autostart)"
  rm -rf "$lib" || { method_fail unknown "Could not delete $lib. Remove it by hand."; return 1; }
  ui_note "Vicinae: your own Vicinae settings (~/.config/vicinae) were kept. A running Vicinae stops when you log out."
}

# === keyd (Caps Lock Hyper key) ===
# Built from source (Linux Mint 22 / Ubuntu 24.04 have no keyd package; it arrived in
# 25.04). Only its programs are linked into /usr/local/bin; nothing is switched on here.
# The service and /etc/keyd settings are written only by "amrron keys --hyper on"
# (lib/keys.sh, journal scope "hyper"). The keyd group is what upstream's "make install"
# and sysusers.d file create; keyd uses it for its control socket.
keyd::install() {
  m_source_install keyd || return 1
  if ! getent group keyd >/dev/null 2>&1; then
    journal_cmd install "sudo groupadd --system keyd" "sudo groupdel keyd" \
      || { method_fail dependency "keyd was built, but its 'keyd' group could not be created. Run 'sudo groupadd --system keyd' yourself."; return 1; }
  fi
}

keyd::remove() {
  if [ "$(keys_hyper_status)" = on ] || [ -n "$(journal_list hyper)" ]; then
    keys_hyper_off \
      || { method_fail unknown "Caps Lock could not be put back to normal, so keyd was kept. Run '$XX_PREFIX keys --hyper off', then retry."; return 1; }
  fi
  m_source_remove keyd || return 1
  journal_cmd_uninstall install "sudo groupadd --system keyd" \
    || { method_fail unknown "keyd was removed, but its 'keyd' group was not. Run 'sudo groupdel keyd' yourself."; return 1; }
}

# === AmRRON reference library ===
# Browser bookmarks to AmRRON's own pages (never copies of their PDFs), listed in
# config/bookmarks-amrron.txt as Name|https address.
_amrron_library_each() { # <function> : call it with url and name for every line
  local f="$XX_REPO_DIR/config/bookmarks-amrron.txt" line name url
  [ -f "$f" ] || { method_fail unsupported "The bookmark list $f is missing. Re-run the installer to restore it."; return 1; }
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in ''|'#'*) continue ;; esac
    name="${line%%|*}"; url="${line#*|}"
    [[ "$url" == https://* ]] || { log_warn "Skipped the bookmark line '$line' in $f (not an https address)."; continue; }
    "$1" "$url" "$name" || return 1
  done < "$f"
}

amrron-library::install() { _amrron_library_each _m_bm_add; }
amrron-library::check() { _amrron_library_each _m_bm_has; }
amrron-library::remove() { _amrron_library_each _m_bm_del; }

# === AmRRON PGP keys ===
# AmRRON's three public keys ship in config/pgp-keys (copied from AmRRON's own setup
# scripts, see the README there). Each file must hold exactly one primary key, with the
# full fingerprint below; one wrong file and NO key is added. Keys go into your own GnuPG
# keyring (~/.gnupg), which GPA and the Kleopatra Flatpak both use, and each is looked
# up again by fingerprint after the import. When PGPony is installed they also go into
# PGPony's own keyring (~/.local/share/pgpony), through its command line.
# Removing deletes from GnuPG only the keys we added.
_AMRRON_KEYS=(
  "amrron-actual-ecc.asc 77F888F3524F00C75FF9F91A8D518D7A50612239"
  "ga-sc-eastern-actual.asc F50815552E08C167A1DE438DA42814D4794AE373"
  "western-actual.asc 746B4CCADD91BC56B13CBEEC3BE272DAF3511842"
)

_amrron_key_file() { printf '%s/config/pgp-keys/%s\n' "$XX_REPO_DIR" "${1%% *}"; }

# PGPony's .deb (jpackage) installs one program that is both the window and the command
# line; it puts nothing on PATH.
_amrron_pgpony_bin() { printf '%s\n' "${XX_PGPONY_BIN:-/opt/pgpony/bin/PGPony}"; }

# _amrron_keys_verify: every bundled file holds exactly its one pinned key (else fail, nothing added).
_amrron_keys_verify() {
  local e file fpr got
  for e in "${_AMRRON_KEYS[@]}"; do
    file="$(_amrron_key_file "$e")"; fpr="${e##* }"
    [ -s "$file" ] || { method_fail unsupported "The AmRRON key file $file is missing, so no keys were added. Re-run the installer to restore it."; return 1; }
    got="$(_m_key_primary_fprs "$file")" \
      || { method_fail dependency "Could not read the AmRRON key file $file (is gnupg installed? try 'sudo apt install gnupg'). Details are in the log (latest.log)."; return 1; }
    if [ "$got" != "$fpr" ]; then
      method_fail checksum "The AmRRON key file $file is not the key we checked (fingerprint $fpr), so no keys were added. Download the installer again, and report this if it repeats."
      return 1
    fi
  done
}

_amrron_keys_gpg_has() { run_logged gpg --batch --list-keys "$1"; }

# _amrron_keys_pgpony_list: PGPony's fingerprints (upper case, one per line).
_amrron_keys_pgpony_list() {
  local out
  out="$("$(_amrron_pgpony_bin)" list-keys 2>>"${XX_LOG_FILE:-/dev/null}")" || return 1
  printf '%s\n' "$out" | awk '$1 ~ /^[0-9A-Fa-f]{40}$/ { print toupper($1) }'
}

_amrron_keys_pgpony_fix() { printf 'Close PGPony if it is open, then run: %s setup --only amrron-keys\n' "$XX_PREFIX"; }

# _amrron_keys_pgpony: load the keys into PGPony when it is installed (no-op otherwise).
_amrron_keys_pgpony() {
  local bin e fpr have
  bin="$(_amrron_pgpony_bin)"
  [ -x "$bin" ] || return 0
  have="$(_amrron_keys_pgpony_list)" \
    || { method_fail dependency "PGPony could not list its keys. $(_amrron_keys_pgpony_fix)"; return 1; }
  for e in "${_AMRRON_KEYS[@]}"; do
    fpr="${e##* }"
    grep -qxF "$fpr" <<< "$have" && continue
    run_logged "$bin" import "$(_amrron_key_file "$e")" \
      || { method_fail dependency "PGPony did not accept the AmRRON key $fpr. $(_amrron_keys_pgpony_fix)"; return 1; }
  done
  have="$(_amrron_keys_pgpony_list)" \
    || { method_fail dependency "PGPony could not list its keys. $(_amrron_keys_pgpony_fix)"; return 1; }
  for e in "${_AMRRON_KEYS[@]}"; do
    grep -qxF "${e##* }" <<< "$have" \
      || { method_fail checksum "The AmRRON key ${e##* } is not in PGPony after the import. $(_amrron_keys_pgpony_fix)"; return 1; }
  done
}

amrron-keys::install() {
  local e fpr
  _amrron_keys_verify || return 1
  for e in "${_AMRRON_KEYS[@]}"; do
    fpr="${e##* }"
    _amrron_keys_gpg_has "$fpr" && continue
    run_logged gpg --batch --import "$(_amrron_key_file "$e")" \
      || { method_fail dependency "Could not add the AmRRON key $fpr to your keyring. Retry; details are in the log (latest.log)."; return 1; }
    _amrron_keys_gpg_has "$fpr" \
      || { method_fail checksum "The AmRRON key $fpr is not in your keyring after the import, so it was not trusted. Retry, and report this if it repeats."; return 1; }
    _m_pkgs_record amrron-keys "$fpr"
  done
  _amrron_keys_pgpony
}

amrron-keys::check() {
  local e have
  for e in "${_AMRRON_KEYS[@]}"; do
    _amrron_keys_gpg_has "${e##* }" || return 1
  done
  [ -x "$(_amrron_pgpony_bin)" ] || return 0
  have="$(_amrron_keys_pgpony_list)" || return 1
  for e in "${_AMRRON_KEYS[@]}"; do
    grep -qxF "${e##* }" <<< "$have" || return 1
  done
}

# amrron-keys::doctor: for `amrron doctor` (changes nothing). Rows "ok|info|bad<TAB>message<TAB>fix":
# a bundled key that expires within 90 days, or has expired, means the bundle needs refreshing.
amrron-keys::doctor() {
  local e file exp now day d warned=0
  now="${XX_NOW:-$(date +%s)}"
  day=86400
  for e in "${_AMRRON_KEYS[@]}"; do
    file="$(_amrron_key_file "$e")"
    exp="$(gpg --show-keys --with-colons "$file" 2>/dev/null | awk -F: '$1 == "pub" && !f { print $7; f = 1 }')" || continue
    case "$exp" in ''|*[!0-9]*) continue ;; esac
    d="$(date -u -d "@$exp" +%Y-%m-%d)"
    if [ "$exp" -le "$now" ]; then
      printf "bad\tAmRRON's key %s expired on %s, so new messages signed with it cannot be checked.\trun '%s update' for a refreshed copy; if it is still expired, get AmRRON's current key from AmRRON\n" "${file##*/}" "$d" "$XX_PREFIX"
      warned=1
    elif [ "$exp" -le $((now + 90 * day)) ]; then
      printf "info\tAmRRON's key %s expires on %s (within 90 days). Once AmRRON renews it, run '%s update' to get the renewed copy.\t\n" "${file##*/}" "$d" "$XX_PREFIX"
      warned=1
    fi
  done
  [ "$warned" = 1 ] || printf "ok\tAmRRON's keys are all current\t\n"
}

amrron-keys::remove() {
  local f fpr
  f="$(_m_pkgs_file amrron-keys)"
  if [ -s "$f" ]; then
    while IFS= read -r fpr; do
      [[ "$fpr" =~ ^[0-9A-F]{40}$ ]] || continue
      run_logged gpg --batch --yes --delete-keys "$fpr" \
        || { method_fail dependency "Could not delete the AmRRON key $fpr. Run: gpg --delete-keys $fpr"; return 1; }
    done < "$f"
    rm -f "$f" || log_warn "Could not delete $f; it is only a list and can be deleted by hand."
  else
    ui_note "The AmRRON keys were already in your keyring before this installer, so they were left there."
  fi
  if [ -x "$(_amrron_pgpony_bin)" ]; then
    ui_note "PGPony keeps its own copy of the AmRRON keys (it has no command to delete keys). Delete them in PGPony's key list if you no longer want them."
  fi
}

# === PGPony ===
# Generic deb install; afterwards AmRRON's keys are loaded into PGPony's own keyring.
pgpony::configure() { _amrron_keys_pgpony; }

# === Everything else in the comms, security, utilities and desktop groups ===
# Signal, Lynis (apt-repo), Session, SimpleX, LocalSend, PGPony, balenaEtcher, gum
# (deb), ADAMANT, Tuta, nmail (tarball), KeePassXC, Kleopatra
# (flatpak), Thunderbird, GPA, GtkHash, Fail2ban, UFW, LibreOffice, audio tools,
# ADB, jq, screen, Vim, FileZilla, speedtest-cli, Onboard (apt), Black Mail (bookmark),
# PFTE (deb): the generic methods do everything; nothing to override.

# === meshcore-tools ===
# meshcore-tools::doctor: one row for `amrron doctor` (changes nothing): esptool and st-flash
# are there, and the firmware saved for offline use matches the list (lib/meshcore.sh).
meshcore-tools::doctor() {
  # shellcheck source=lib/meshcore.sh
  source "$XX_REPO_DIR/lib/meshcore.sh" || return 1
  mc_doctor_row
}

# meshcore-tools::remove: the generic apt removal, then say where the firmware saved for
# offline use is (kept: it is the user's download, a few hundred MB).
meshcore-tools::remove() {
  local d="$XX_STATE_DIR/meshcore"
  m_apt_remove meshcore-tools || return 1
  [ -d "$d" ] || return 0
  ui_note "The MeshCore firmware saved for offline use is still in $d. Delete that folder to free the space if you no longer need it."
}
