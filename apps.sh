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
#                  script    a setup script downloaded from the author
#                  manual    a file YOU must download yourself (e.g. VARA)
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
#   hint         manual only: what to tell the user to download.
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
  method=source ver=2.0.12 bin=flrig \
  url="https://www.w1hkj.org/files/flrig/flrig-{ver}.tar.gz" \
  sha256=c16dc007b68e7be5dab363381085d0bc5c8842906116ecd9e16ee75c9d5accbf \
  build_deps="build-essential pkg-config libfltk1.3-dev libpng-dev libjpeg-dev libxft-dev libxinerama-dev libxcursor-dev libxfixes-dev libxrender-dev libx11-dev libfontconfig1-dev libudev-dev libusb-1.0-0-dev gettext" \
  build='export PKG_CONFIG_PATH=/opt/hamlib-4.7.2/lib/pkgconfig LDFLAGS=-Wl,-rpath,/opt/hamlib-4.7.2/lib && ./configure --prefix=$PREFIX && make -j$(nproc) && make install DESTDIR=$DESTDIR' \
  desc="Controls your radio's frequency, mode and power from the computer, and works with fldigi." \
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
  desc="Keyboard-to-keyboard messaging over HF that works in weak signals."

# source: https://github.com/JS8Call-improved/JS8Call-improved/releases/tag/v3.0.3
app js8call-improved \
  name="JS8Call Improved" cat=digital platform=hf-digital easy=no \
  method=appimage ver=3.0.3 \
  url="https://github.com/JS8Call-improved/JS8Call-improved/releases/download/v{ver}/JS8Call-v{ver}-x86_64.AppImage" \
  sha256=3f89bd821f281c59a9384c08a3ad783ea3b9ac6abf319ce6c0d881c2ecc6e6cd \
  desc="The newer community fork of JS8Call (version 3), as a single-file app." \
  note="Use this OR JS8Call, not both: they share the same settings folder and would fight over it. CommStat is tested with the original."

# source: https://commstat.app/downloads.php
app commstat \
  name="CommStat" cat=digital platform=hf-digital easy=yes \
  method=config ver=6.2 bin=commstat \
  url="https://commstat.app/downloads/commstat-{ver}.zip" \
  sha256=299e79e0b1b53f808f06e31e98f12e5c7dac2f21845b7f2c9d5411bb8010bf6e \
  desc="Map and log of STATREP and message traffic heard through JS8Call." \
  note="Downloaded from commstat.app when you install; not stored in this project."

# source: https://github.com/W5DMH/commstatone
app commstatone \
  name="CommStat One" cat=digital platform=hf-digital easy=no \
  method=config ver=20231015 bin=commstatone \
  url="https://github.com/W5DMH/commstatone.git" \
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
  build_deps="build-essential pkg-config libasound2-dev libpulse-dev make" \
  build='export PKG_CONFIG_PATH=/opt/hamlib-4.7.2/lib/pkgconfig LDFLAGS=-Wl,-rpath,/opt/hamlib-4.7.2/lib && make -j$(nproc) && make install prefix=$PREFIX DESTDIR=$DESTDIR' \
  desc="Open-source HF data modem with error correction, used by the HERMES emergency network." \
  note="New and still changing quickly; both stations need the same version."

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
  desc="HF data modem for sending files and messages between stations." \
  note="Very new and changing fast."

# source: https://github.com/baitisj/ragtime/releases/tag/v0.6.0-beta
app ragtime \
  name="Ragtime" cat=digital platform=hf-data easy=yes deps="data2g" \
  method=config ver=0.6.0-beta bin=ragtime \
  url="https://github.com/baitisj/ragtime/releases/download/v{ver}/ragtime-appimage-x86_64.zip" \
  sha256=6bb219de54a0ad376b64a318e7c3fe04ea34bdf757cf31c26595d9d6d6728f69 \
  desc="Chat and file-transfer program that runs over Data2G." \
  note="Beta software."

# --- Winlink and packet ------------------------------------------------------

# source: https://github.com/la5nta/pat/releases/tag/v1.1.0
app pat \
  name="Pat" cat=winlink platform=winlink easy=yes \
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
  desc="APRS client with maps (written in Java)." \
  note="The author's download has no version number; the version shown is its release date."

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

# source: https://chirpmyradio.com/projects/chirp/wiki/ChirpOnLinux
app chirp \
  name="CHIRP" cat=programming platform=none easy=yes \
  method=apt pkg=chirp bin=chirp \
  desc="Program channels and settings into hundreds of handheld and mobile radios." \
  note="Linux Mint's package: its radio list dates from February 2024, so newer radios may be missing. For the newest radios, download the official CHIRP-next AppImage by hand from https://chirpmyradio.com/projects/chirp/wiki/ChirpOnLinux (the site blocks automated downloads, so the installer cannot fetch it)."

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

# --- Utilities ----------------------------------------------------------------

# source: https://gpsd.io/
app gps \
  name="GPS tools" cat=utilities platform=none easy=yes \
  method=apt pkg="gpsd gpsd-clients gpsd-tools chrony" bin=gpsd \
  desc="GPS daemon, viewers, u-blox tools and accurate time-keeping from a GPS receiver." \
  note="u-center (the u-blox Windows program) has no Linux version; ubxtool, in gpsd, replaces it."

# --- Desktop ------------------------------------------------------------------

# source: https://conky.cc/ (noble package conky-all)
app conky \
  name="Conky status panel" cat=desktop platform=none easy=yes core=yes \
  method=apt pkg=conky-all bin=conky \
  desc="Always-on desktop panel: callsign, grid, UTC and local time, active mode, radio, IP and battery." \
  note="Edit which rows it shows in the conky-sections file in your config folder (see the comments inside)."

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

# _apps_write_desktop <id> <Name> <comment> <command>: an app-menu entry.
_apps_write_desktop() {
  local id="$1" name="$2" comment="$3" cmd="$4" dir="$HOME/.local/share/applications" exec_q
  exec_q="$(_m_desktop_quote "$cmd")"
  mkdir -p "$dir" || return 1
  printf '[Desktop Entry]\nType=Application\nName=%s\nComment=%s\nExec=%s\nTerminal=false\nCategories=HamRadio;Network;\n' \
    "$name" "$comment" "$exec_q" > "$dir/$id.desktop"
}

# _apps_venv <id> [venv options]: a fresh Python venv for the app.
_apps_venv() {
  local id="$1" venv
  shift
  venv="$(_apps_data_dir)/venvs/$id"
  _m_apt_ensure python3-venv || return 1
  mkdir -p "$(dirname "$venv")" || { method_fail disk_full "Could not create $(dirname "$venv"). Check free disk space and retry."; return 1; }
  run_logged python3 -m venv --clear "$@" "$venv" \
    || { method_fail dependency "Could not create a Python environment for $(_m_name "$id"). Run 'sudo apt install python3-venv' and retry; details are in the log (latest.log)."; return 1; }
}

# _apps_pip_locked <id>: install exactly the hash-locked libraries in
# requirements/<id>.txt into the app's venv. pip refuses anything whose hash
# differs, anything not listed, and anything without a prebuilt wheel.
_apps_pip_locked() {
  local id="$1" venv lock
  venv="$(_apps_data_dir)/venvs/$id"
  lock="$XX_REPO_DIR/requirements/$id.txt"
  if [ ! -s "$lock" ]; then
    method_fail unsupported "The library list $lock is missing, so $(_m_name "$id") was not installed. Re-run the installer to restore it."
    return 1
  fi
  run_logged "$venv/bin/python" -m pip install --disable-pip-version-check \
    --require-hashes --only-binary=:all: --no-deps -r "$lock" \
    || { method_fail network "Could not download the Python libraries $(_m_name "$id") needs, or one did not match its checksum. Check your internet connection and retry; details are in the log (latest.log)."; return 1; }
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
  rm -f "$(_apps_launcher_path "$launcher")" "$HOME/.local/share/applications/$id.desktop"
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

# === Hamlib ===
# Generic source method; nothing to override.

# === fldigi ===
# Configuration is added in a later task; only the installed-check lives here.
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
      && _apps_write_desktop flmsgviewer "FLMsg Viewer" "Browse received flmsg messages" "$(_apps_launcher_path flmsgviewer)"; }; then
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
# Configuration is added in a later task; only the installed-check lives here.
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
      && _apps_write_desktop commstat "CommStat" "STATREP and message map for JS8Call" "$(_apps_launcher_path commstat)"; }; then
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
_COMMSTATONE_COMMIT=f068dbc4f05a062a92a5e72927e6daf4ede58f20

commstatone::install() {
  local tmp dir
  dir="$(_apps_data_dir)/apps/commstatone"
  _m_apt_ensure git python3-pyqt5 python3-pyqt5.qtwebengine || return 1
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
  _apps_venv commstatone --system-site-packages || return 1
  _apps_pip_locked commstatone || return 1
  if ! { _apps_write_launcher commstatone "$dir" "$(_apps_data_dir)/venvs/commstatone/bin/python" commstat.py \
      && _apps_write_desktop commstatone "CommStat One" "JS8Call net and STATREP tool" "$(_apps_launcher_path commstatone)"; }; then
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
# Configuration is added in a later task; only the installed-check lives here.
wsjtx::check() { m_deb_check wsjtx && command -v wsjtx >/dev/null 2>&1; }

# === Pat ===
# Configuration is added in a later task; only the installed-check lives here.
pat::check() { m_deb_check pat && command -v pat >/dev/null 2>&1; }

# === ardopcf ===
# One program file, installed into /usr/local/bin (journaled, so it can be undone).
ardopcf::install() {
  _m_apt_ensure libasound2t64 || return 1
  _m_fetch ardopcf || return 1
  _apps_install_bin ardopcf "$_M_FILE" ardopcf
}

ardopcf::check() { [ -x "$(_apps_bin_path ardopcf)" ]; }

# Undo through the journal: puts back a program you already had there.
ardopcf::remove() {
  journal_file_uninstall install "$(_apps_bin_path ardopcf)" \
    || { method_fail unknown "Could not remove $(_apps_bin_path ardopcf). Check that sudo works ('sudo -v') and retry."; return 1; }
}

# === findardop ===
# Two small scripts by KM4ACK, each pinned to a gist commit and checked by SHA-256.
# getardoplist is findardop's helper; findardop calls it from /usr/local/bin.
_GETARDOPLIST_URL="https://gist.githubusercontent.com/km4ack/2b5db90724cab67ed50cbf48ed223efd/raw/efe402285290b46c700d9d29e285c0686b79314f/getardoplist"
_GETARDOPLIST_SHA=c31cb6e71d1922ec7a080d61c3e01109d4e19be3ffc456202c152f5b4cd55ea8

findardop::install() {
  local helper rc=0
  _m_fetch findardop || return 1
  helper="$(dl_fetch "$_GETARDOPLIST_URL" "$_GETARDOPLIST_SHA")" || rc=$?
  if [ "$rc" -ne 0 ]; then
    method_fail "$(dl_class_for_rc "$rc" || echo unknown)" "Could not get getardoplist (download step failed, code $rc). Check your internet connection and run the installer again."
    return 1
  fi
  _apps_install_bin findardop "$_M_FILE" findardop || return 1
  _apps_install_bin findardop "$helper" getardoplist
}

findardop::check() { [ -x "$(_apps_bin_path findardop)" ] && [ -x "$(_apps_bin_path getardoplist)" ]; }

findardop::remove() {
  if ! { journal_file_uninstall install "$(_apps_bin_path findardop)" \
      && journal_file_uninstall install "$(_apps_bin_path getardoplist)"; }; then
    method_fail unknown "Could not remove findardop from $(_apps_tgt)/bin. Check that sudo works ('sudo -v') and retry."
    return 1
  fi
}

# === ARIM / gARIM / vARIM ===
# Generic tarball method, plus the libraries each program needs to start.
arim::install() { _m_apt_ensure libncurses6 libtinfo6 zlib1g || return 1; m_tarball_install arim; }
garim::install() { _m_apt_ensure libfltk1.3t64 libfltk-images1.3t64 zlib1g || return 1; m_tarball_install garim; }
varim::install() { _m_apt_ensure libfltk1.3t64 libfltk-images1.3t64 zlib1g || return 1; m_tarball_install varim; }

# === QtTermTCP ===
# A 32-bit program: the framework enables i386 first (i386=yes). It also needs
# the 32-bit Qt5 libraries.
qttermtcp::install() {
  _m_apt_ensure libqt5widgets5t64:i386 libqt5gui5t64:i386 libqt5core5t64:i386 libqt5network5t64:i386 libqt5multimedia5:i386 libqt5serialport5:i386 libgl1:i386 || return 1
  _m_fetch qttermtcp || return 1
  _apps_install_bin qttermtcp "$_M_FILE" QtTermTCP
}

qttermtcp::check() { [ -x "$(_apps_bin_path QtTermTCP)" ]; }

qttermtcp::remove() {
  journal_file_uninstall install "$(_apps_bin_path QtTermTCP)" \
    || { method_fail unknown "Could not remove $(_apps_bin_path QtTermTCP). Check that sudo works ('sudo -v') and retry."; return 1; }
}

# === Mercury / Modem 73 ===
# Generic methods; nothing to override.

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
  name="$(_m_name ragtime)" || return 1
  desc="$(cat_get ragtime desc)" || return 1
  tmp="$(mktemp -d "$XX_CACHE_DIR/ragtime.XXXXXX")" || { method_fail disk_full "Could not create a temporary folder in $XX_CACHE_DIR. Check free disk space."; return 1; }
  if ! run_logged unzip -q "$_M_FILE" -d "$tmp"; then
    rm -rf "$tmp"
    method_fail unknown "Could not unpack Ragtime. Delete $_M_FILE and retry."
    return 1
  fi
  img="$(find "$tmp" -maxdepth 3 -type f -iname '*.AppImage' | head -n 1)"
  if [ -z "$img" ]; then
    rm -rf "$tmp"
    method_fail dependency "The Ragtime download did not contain an AppImage. Report this."
    return 1
  fi
  if ! { mkdir -p "$HOME/Applications" "$HOME/.local/share/applications" \
      && cp -f "$img" "$_M_APPIMAGE" && chmod +x "$_M_APPIMAGE"; }; then
    rm -rf "$tmp"
    method_fail disk_full "Could not save Ragtime into $HOME/Applications. Check free disk space and retry."
    return 1
  fi
  rm -rf "$tmp"
  printf '[Desktop Entry]\nType=Application\nName=%s\nComment=%s\nExec=%s\nTerminal=false\nCategories=HamRadio;Network;\n' \
    "$name" "$desc" "$(_m_desktop_quote "$_M_APPIMAGE")" > "$_M_DESKTOP" \
    || { method_fail disk_full "Could not write the menu entry $_M_DESKTOP. Check free disk space and retry."; return 1; }
}

ragtime::check() { m_appimage_check ragtime; }
ragtime::remove() { m_appimage_remove ragtime; }

# === Dire Wolf ===
# Configuration is added in a later task; only the installed-check lives here.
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
      && _apps_write_desktop yaac "YAAC" "APRS client with maps" "$(_apps_launcher_path yaac)"; }; then
    method_fail disk_full "Could not write the YAAC launcher. Check free disk space and retry."
    return 1
  fi
}

yaac::check() {
  [ -x "$(_apps_launcher_path yaac)" ] && [ -f "$(_apps_data_dir)/apps/yaac/YAAC.jar" ] \
    && _m_pkg_installed default-jre
}

yaac::remove() {
  rm -f "$(_apps_launcher_path yaac)" "$HOME/.local/share/applications/yaac.desktop"
  ui_note "Removed the YAAC launcher but kept $(_apps_data_dir)/apps/yaac. Delete it yourself if you don't need it."
}

# === SDR++ / CHIRP / qdmr ===
# Generic methods; nothing to override.

# === VOACAP (voacapl) ===
# After install, create your personal ~/itshfbc data folder (once; it is never
# overwritten, because you may edit files in it).
voacapl::configure() {
  [ ! -d "$HOME/itshfbc" ] || return 0
  run_logged makeitshfbc \
    || { method_fail dependency "voacapl installed, but 'makeitshfbc' (which creates ~/itshfbc) failed. Run 'makeitshfbc' yourself and check the log (latest.log)."; return 1; }
}

# === PythonProp / Reticulum / NomadNet ===
# Generic methods; nothing to override.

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
sdrpp::configure() {
  if ! declare -F radio_sdr_apply >/dev/null; then
    # shellcheck source=/dev/null
    source "$XX_REPO_DIR/lib/radio.sh" || return 1
  fi
  radio_sdr_apply
}

# === Conky ===
# The panel rows come from ~/.config/<name>/conky-sections (seeded once from
# config/conky/conky-sections.default, never overwritten). Each row is
# `Label|field`; configure turns them into Conky lines and renders
# config/templates/conky.conf.tmpl to ~/.config/conky/<name>.conf.
conky::configure() {
  local sections="$XX_CONFIG_DIR/conky-sections" status qstatus n=0 line label field body i
  local conf="${XDG_CONFIG_HOME:-$HOME/.config}/conky/$XX_NAME.conf"
  local auto="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/$XX_NAME-conky.desktop"
  status="$XX_REPO_DIR/config/conky/amrron-status.sh"
  if [ ! -f "$sections" ]; then
    { mkdir -p "$XX_CONFIG_DIR" && cp "$XX_REPO_DIR/config/conky/conky-sections.default" "$sections"; } \
      || { method_fail unknown "Could not create $sections. Check free disk space and permissions on ~/.config."; return 1; }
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
      call|grid|mode|rig|radio|ip|battery) body="\${execi 5 $qstatus $field}" ;;
      *) log_warn "Conky: skipped the row '$line' in $sections: '$field' is not one of call grid mode rig radio ip battery utc local."
         continue ;;
    esac
    if [ "$n" -ge 16 ]; then
      log_warn "Conky: only the first 16 rows of $sections are shown."
      break
    fi
    n=$((n + 1))
    printf -v "CONKY_L$n" '%s' "\${color1}$label\${color}\${alignr}$body"
  done < "$sections"
  template_render "$(_tpl_dir)/conky.conf.tmpl" "$conf" \
    || { method_fail unknown "Could not write the Conky config $conf. Read the message above, then run 'amrron setup --only conky' again."; return 1; }
  { mkdir -p "$(dirname "$auto")" \
    && printf '[Desktop Entry]\nType=Application\nName=Conky status panel\nComment=AmRRON station status on the desktop\nExec=conky -c %s\nX-GNOME-Autostart-Delay=10\nX-GNOME-Autostart-enabled=true\nTerminal=false\n' \
      "$(_m_desktop_quote "$conf")" > "$auto"; } \
    || { method_fail unknown "Could not write the autostart entry $auto. Check free disk space and permissions on ~/.config."; return 1; }
  if [ -n "${DISPLAY:-}" ] && ! pgrep -u "$(id -u)" -f "conky.*$XX_NAME.conf" >/dev/null 2>&1; then
    run_logged conky -d -c "$conf" \
      || log_warn "Conky could not start now. It will start at your next login; to try again run: conky -c $conf"
  fi
}
