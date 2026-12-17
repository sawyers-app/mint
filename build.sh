#!/bin/bash

set -euo pipefail

# ====================== CONFIG ======================
USERDIR="$HOME/Radio"
PACKETDIR="$HOME/Radio/Packet"
SECDIR="$HOME/Security"
APPIMAGE_DIR="$HOME/Applications"
DESKTOP_DIR="$HOME/.local/share/applications"
DATA_BACKUP="$HOME/Radio-Data-Backup"
ATAK_LOCAL_DIR="./atak-local"
OBTANIUM_PRESET="./obtainium-presets.json"

# APT packages (tools only)
APT_PACKAGES=(
  git curl wget build-essential cmake
  libfltk1.3-dev libjpeg-dev libsndfile1-dev portaudio19-dev libpulse-dev
  libusb-1.0-0-dev libudev-dev libasound2-dev
  python3 python3-pip python3-venv python3-wxgtk4.0 python3-serial python3-requests python3-six python3-future
  minicom gtkterm putty screen filezilla
  keepassxc fail2ban adb android-tools-adb libfuse2
  gpsd gpsd-clients chrony
  ax25-apps ax25-tools ax25-xtools ax25mail-utils
  veracrypt signal-desktop proton-mail
  mullvad-vpn ivpn-ui wireguard
  openjdk-17-jre librxtx-java
  yad zenity
  qtbase5-dev qttools5-dev
  opensnitch
)

# DEB packages: "name|url"
DEB_APPS=(
  # "js8call|https://github.com/js8call/js8call/releases/latest/download/js8call_amd64.deb"
)

# AppImages
APPIMAGE_APPS=()

# Source builds
SOURCE_BUILDS=(
  hamlib
  fldigi
  flmsg
  flamp
  flrig
  flwrap
  ardopcf
  pat
  chirp
  direwolf
  yaac
  qdmr
  vicinae
  arim
  garim
  varim
  voacapl
  pythonprop
  modem73
  mercury
  commstat
  commstatone
)

# Android debloat
ANDROID_DEBLOAT=(
  com.google.android.gms
  com.google.android.gsf
  com.android.vending
  com.google.android.overlay.gmsconfig.common
  com.google.android.overlay.gmsconfig.comms
  com.google.android.overlay.gmsconfig.geotz
  com.google.android.overlay.gmsconfig.personalsafety
  com.swishme.tracfone
  com.tracfone.generic.mysites
  com.dti.folderlauncher
  com.huub.tiger
  com.google.android.apps.maps
  com.google.android.youtube
  com.google.android.googlequicksearchbox
  com.google.android.apps.photos
  com.google.android.gm
  com.google.android.apps.messaging
)

OBTANIUM_APK="https://github.com/ImranR98/Obtainium/releases/latest/download/app-release.apk"

# =====================================================

mkdir -p "$USERDIR" "$PACKETDIR" "$SECDIR" "$APPIMAGE_DIR" "$DESKTOP_DIR" "$DATA_BACKUP" "$ATAK_LOCAL_DIR"

log() { echo -e "\n[$(date +%T)] $*"; }

create_desktop() {
  local name="$1" exec="$2" icon="${3:-utilities-terminal}" comment="${4:-Tool}"
  local file="$DESKTOP_DIR/${name// /}.desktop"
  cat > "$file" <<EOF
[Desktop Entry]
Name=$name
Exec=$exec
Icon=$icon
Terminal=false
Type=Application
Categories=HamRadio;Network;Utility;
Comment=$comment
EOF
  chmod +x "$file"
  log "Menu entry: $name"
}

# ===================== CORE SOURCE BUILDS =====================

build_hamlib() {
  log "Building Hamlib..."
  sudo apt-get install -y build-essential libusb-1.0-0-dev g++
  cd "$USERDIR"
  local ver=$(curl -sL https://sourceforge.net/projects/hamlib/files/latest/download | grep -oP 'hamlib/\K[0-9.]+' | head -1 || echo "4.5.5")
  wget -N "https://sourceforge.net/projects/hamlib/files/hamlib/${ver}/hamlib-${ver}.tar.gz"
  tar xzf "hamlib-${ver}.tar.gz"
  cd "hamlib-${ver}"
  ./configure && make -j"$(nproc)" && sudo make install && sudo ldconfig
  create_desktop "rigctl" "rigctl"
}

build_fldigi() {
  log "Building FLDigi..."
  sudo apt-get install -y libfltk1.3-dev libjpeg-dev libsndfile1-dev portaudio19-dev libpulse-dev libusb-1.0-0-dev
  cd "$USERDIR"
  local ver=$(curl -s https://www.w1hkj.org/files/fldigi/ | grep -Eo 'fldigi-[0-9.]+\.tar\.gz' | sort -V | tail -1 | sed 's/fldigi-//;s/\.tar\.gz//' || echo "4.2.13")
  wget -N "https://www.w1hkj.org/files/fldigi/fldigi-${ver}.tar.gz"
  tar xzf "fldigi-${ver}.tar.gz"
  cd "fldigi-${ver}"
  ./configure --enable-optimizations=native && make -j"$(nproc)" && sudo make install
  create_desktop "FLDigi" "fldigi" "fldigi"
}

build_flmsg() {
  log "Building FLMsg..."
  cd "$USERDIR"
  local ver=$(curl -s https://www.w1hkj.org/files/flmsg/ | grep -Eo 'flmsg-[0-9.]+\.tar\.gz' | sort -V | tail -1 | sed 's/flmsg-//;s/\.tar\.gz//' || echo "4.0.24")
  wget -N "https://www.w1hkj.org/files/flmsg/flmsg-${ver}.tar.gz"
  tar xzf "flmsg-${ver}.tar.gz"
  cd "flmsg-${ver}"
  ./configure --enable-optimizations=native && make -j"$(nproc)" && sudo make install
  create_desktop "FLMsg" "flmsg" "flmsg"
}

build_flamp() {
  log "Building FLAmp..."
  cd "$USERDIR"
  local ver=$(curl -s https://www.w1hkj.org/files/flamp/ | grep -Eo 'flamp-[0-9.]+\.tar\.gz' | sort -V | tail -1 | sed 's/flamp-//;s/\.tar\.gz//' || echo "2.2.14")
  wget -N "https://www.w1hkj.org/files/flamp/flamp-${ver}.tar.gz"
  tar xzf "flamp-${ver}.tar.gz"
  cd "flamp-${ver}"
  ./configure --enable-optimizations=native && make -j"$(nproc)" && sudo make install
  create_desktop "FLAmp" "flamp" "flamp"
}

build_flrig() {
  log "Building FLRig..."
  cd "$USERDIR"
  local ver=$(curl -s https://www.w1hkj.org/files/flrig/ | grep -Eo 'flrig-[0-9.]+\.tar\.gz' | sort -V | tail -1 | sed 's/flrig-//;s/\.tar\.gz//' || echo "2.0.12")
  wget -N "https://www.w1hkj.org/files/flrig/flrig-${ver}.tar.gz"
  tar xzf "flrig-${ver}.tar.gz"
  cd "flrig-${ver}"
  ./configure --enable-optimizations=native && make -j"$(nproc)" && sudo make install
  create_desktop "FLRig" "flrig" "flrig"
}

build_flwrap() {
  log "Building FLWrap..."
  cd "$USERDIR"
  local ver=$(curl -s https://www.w1hkj.org/files/flwrap/ | grep -Eo 'flwrap-[0-9.]+\.tar\.gz' | sort -V | tail -1 | sed 's/flwrap-//;s/\.tar\.gz//' || echo "1.3.6")
  wget -N "https://www.w1hkj.org/files/flwrap/flwrap-${ver}.tar.gz"
  tar xzf "flwrap-${ver}.tar.gz"
  cd "flwrap-${ver}"
  ./configure --enable-optimizations=native && make -j"$(nproc)" && sudo make install
  create_desktop "FLWrap" "flwrap" "flwrap"
}

build_ardopcf() {
  log "Building ARDOPCF..."
  mkdir -p "$USERDIR/ARDOP"
  cd "$USERDIR/ARDOP"
  git clone https://github.com/pflarue/ardop.git build 2>/dev/null || true
  cd build && make || true
  cp ardopcf "$USERDIR/ARDOP/" 2>/dev/null || true
  chmod +x "$USERDIR/ARDOP/ardopcf" 2>/dev/null || true
  create_desktop "ARDOPCF" "$USERDIR/ARDOP/ardopcf"
}

build_pat() {
  log "Installing PAT..."
  local ver=$(curl -s https://api.github.com/repos/la5nta/pat/releases/latest | grep tag_name | cut -d'"' -f4 | sed 's/v//' || echo "0.20.0")
  local arch=$(uname -m | sed 's/x86_64/amd64/;s/aarch64/arm64/')
  wget -N "https://github.com/la5nta/pat/releases/download/v${ver}/pat_${ver}_linux_${arch}.deb" || true
  sudo apt install -y "./pat_${ver}_linux_${arch}.deb" || true
  create_desktop "PAT" "pat"
}

build_chirp() {
  log "Installing Chirp-Next..."
  cd "$USERDIR"
  wget -N https://archive.chirpmyradio.com/chirp_next/next-20260612/chirp-20260612.tar.gz || true
  tar xzf chirp-*.tar.gz && cd chirp-* || return
  sudo apt install -y python3-wxgtk4.0 python3-serial python3-six python3-future python3-requests
  sudo python3 setup.py install || true
  create_desktop "Chirp" "chirp"
}

build_direwolf() {
  log "Building Direwolf..."
  sudo apt-get install -y libasound2-dev cmake
  cd "$PACKETDIR"
  git clone https://github.com/wb2osz/direwolf.git 2>/dev/null || true
  cd direwolf && mkdir -p build && cd build
  cmake .. && make -j"$(nproc)" && sudo make install || true
  create_desktop "Direwolf" "direwolf"
}

build_yaac() {
  log "Installing YAAC..."
  cd "$PACKETDIR"
  wget -N https://www.ka2ddo.org/ka2ddo/YAAC.zip || true
  unzip -o YAAC.zip -d YAAC || true
  sudo apt install -y openjdk-17-jre librxtx-java
  cat > /tmp/yaac <<EOF
#!/bin/bash
java -jar $PACKETDIR/YAAC/YAAC.jar
EOF
  chmod +x /tmp/yaac && sudo mv /tmp/yaac /usr/local/bin/yaac
  create_desktop "YAAC" "yaac"
}

build_qdmr() {
  log "Building QDMR (latest)..."
  sudo apt-get install -y cmake build-essential qtbase5-dev qttools5-dev libusb-1.0-0-dev
  cd "$USERDIR"
  git clone https://github.com/hmatuschek/qdmr.git 2>/dev/null || true
  cd qdmr
  mkdir -p build && cd build
  cmake .. && make -j"$(nproc)" && sudo make install || true
  create_desktop "QDMR" "qdmr"
}

build_vicinae() {
  log "Installing Vicinae..."
  if ! command -v vicinae &>/dev/null; then
    cd "$HOME"
    git clone https://github.com/vicinae/vicinae.git 2>/dev/null || true
    cd vicinae && cargo build --release || true
    sudo cp target/release/vicinae /usr/local/bin/ 2>/dev/null || true
  fi
  create_desktop "Vicinae" "vicinae toggle"
}

# ===================== ADDITIONAL TOOLS =====================

build_arim() {
  log "Building ARIM..."
  cd "$USERDIR"
  git clone https://github.com/whr-git/arim.git arim-build 2>/dev/null || true
  cd arim-build && make || true
  sudo cp arim /usr/local/bin/ 2>/dev/null || true
  create_desktop "ARIM" "arim"
}

build_garim() {
  log "Building GARIM..."
  cd "$USERDIR"
  git clone https://github.com/whr-git/garim.git 2>/dev/null || true
  cd garim && make || true
  sudo cp garim /usr/local/bin/ 2>/dev/null || true
  create_desktop "GARIM" "garim"
}

build_varim() {
  log "Building VARIM..."
  cd "$USERDIR"
  git clone https://github.com/whr-git/varim.git 2>/dev/null || true
  cd varim && make || true
  sudo cp varim /usr/local/bin/ 2>/dev/null || true
  create_desktop "VARIM" "varim"
}

build_voacapl() {
  log "Building VOACAP..."
  cd "$USERDIR"
  wget -N https://www.qsl.net/hz1jw/voacapl/downloads/voacapl-0.7.7.tar.gz || true
  tar xzf voacapl-*.tar.gz && cd voacapl-* || return
  ./configure && make && sudo make install || true
  create_desktop "VOACAP" "voacapl"
}

build_pythonprop() {
  log "Installing pythonprop (VOACAP GUI)..."
  cd "$USERDIR"
  wget -N https://www.qsl.net/hz1jw/pythonprop/downloads/pythonprop-0.30.1.tar.gz || true
  tar xzf pythonprop-*.tar.gz && cd pythonprop-* || return
  sudo python3 setup.py install || true
  create_desktop "pythonprop" "pythonprop"
  create_desktop "voacapgui" "voacapgui"
}

build_modem73() {
  log "Building Modem73..."
  cd "$USERDIR"
  git clone https://github.com/8cH9azbsFifZ/modem73.git 2>/dev/null || true
  cd modem73 && make || true
  sudo cp modem73 /usr/local/bin/ 2>/dev/null || true
  create_desktop "Modem73" "modem73"
}

build_mercury() {
  log "Building Mercury (ADL)..."
  cd "$USERDIR"
  git clone https://github.com/ADL-Projects/Mercury.git 2>/dev/null || true
  cd Mercury && make || true
  create_desktop "Mercury" "$USERDIR/Mercury/mercury"
}

build_commstat() {
  log "Building / installing CommStat..."
  cd "$USERDIR"
  git clone https://github.com/AmRRON/CommStat.git commstat-build 2>/dev/null || \
  git clone https://github.com/whr-git/CommStat.git commstat-build 2>/dev/null || true

  if [[ -d commstat-build ]]; then
    cd commstat-build
    if [[ -f install.sh ]]; then
      chmod +x install.sh && ./install.sh || true
    elif [[ -f setup.py ]]; then
      sudo python3 setup.py install || true
    elif [[ -f Makefile ]]; then
      make && sudo make install || true
    else
      sudo cp -a . /opt/CommStat 2>/dev/null || true
    fi
  fi

  if [[ -x "$USERDIR/commstat-build/commstat" ]]; then
    create_desktop "CommStat" "$USERDIR/commstat-build/commstat"
  elif command -v commstat &>/dev/null; then
    create_desktop "CommStat" "commstat"
  else
    cat > /tmp/commstat <<EOF
#!/bin/bash
cd "$USERDIR/commstat-build" 2>/dev/null || exit 1
python3 commstat.py "\$@" 2>/dev/null || java -jar CommStat.jar "\$@" 2>/dev/null || true
EOF
    chmod +x /tmp/commstat && sudo mv /tmp/commstat /usr/local/bin/commstat
    create_desktop "CommStat" "commstat"
  fi
}

build_commstatone() {
  log "Building / installing CommstatOne..."
  cd "$USERDIR"
  git clone https://github.com/AmRRON/CommstatOne.git commstatone-build 2>/dev/null || \
  git clone https://github.com/whr-git/commstatone.git commstatone-build 2>/dev/null || true

  if [[ -d commstatone-build ]]; then
    cd commstatone-build
    if [[ -f install.sh ]]; then
      chmod +x install.sh && ./install.sh || true
    elif [[ -f setup.py ]]; then
      sudo python3 setup.py install || true
    elif [[ -f Makefile ]]; then
      make && sudo make install || true
    else
      sudo cp -a . /opt/CommstatOne 2>/dev/null || true
    fi
  fi

  if [[ -x "$USERDIR/commstatone-build/commstatone" ]]; then
    create_desktop "CommstatOne" "$USERDIR/commstatone-build/commstatone"
  elif command -v commstatone &>/dev/null; then
    create_desktop "CommstatOne" "commstatone"
  else
    cat > /tmp/commstatone <<EOF
#!/bin/bash
cd "$USERDIR/commstatone-build" 2>/dev/null || exit 1
python3 commstatone.py "\$@" 2>/dev/null || java -jar CommstatOne.jar "\$@" 2>/dev/null || true
EOF
    chmod +x /tmp/commstatone && sudo mv /tmp/commstatone /usr/local/bin/commstatone
    create_desktop "CommstatOne" "commstatone"
  fi
}

install_amrron_forms() {
  log "Installing AmRRON forms..."
  mkdir -p "$HOME/.nbems/CUSTOM"
  cd "$HOME/.nbems/CUSTOM"
  wget -N https://amrron.com/wp-content/uploads/2023/02/V5.0-Forms_27Nov2024-1.zip || true
  unzip -oj '*.zip' && rm -f *.zip || true
}

# ===================== HELPERS =====================

install_apt() {
  log "APT packages..."
  sudo apt update
  sudo apt install -y "${APT_PACKAGES[@]}" || true
}

install_debs() {
  local tmp=$(mktemp -d)
  for entry in "${DEB_APPS[@]}"; do
    [[ -z "$entry" ]] && continue
    local name="${entry%%|*}" url="${entry#*|}"
    wget -q -O "$tmp/${name}.deb" "$url" && sudo apt install -y "$tmp/${name}.deb" || true
    create_desktop "$name" "$name"
  done
  rm -rf "$tmp"
}

install_appimages() {
  for entry in "${APPIMAGE_APPS[@]}"; do
    [[ -z "$entry" ]] && continue
    IFS='|' read -r name url <<< "$entry"
    local target="$APPIMAGE_DIR/${name}.AppImage"
    wget -q -O "$target" "$url" && chmod +x "$target"
    create_desktop "$name" "$target"
  done
}

run_source_builds() {
  for name in "${SOURCE_BUILDS[@]}"; do
    if declare -f "build_$name" &>/dev/null; then
      "build_$name" || log "Warning: $name build had issues"
    fi
  done
}

backup_data() {
  log "Backing up configs..."
  cp -a "$HOME/.nbems" "$DATA_BACKUP/" 2>/dev/null || true
  cp -a "$HOME/.local/share/JS8Call" "$DATA_BACKUP/" 2>/dev/null || true
  cp -a "$HOME/.flrig" "$DATA_BACKUP/" 2>/dev/null || true
  cp -a "$HOME/.reticulum" "$DATA_BACKUP/" 2>/dev/null || true
  log "Backup: $DATA_BACKUP"
}

restore_data() {
  log "Restoring configs..."
  [[ -d "$DATA_BACKUP/.nbems" ]] && cp -a "$DATA_BACKUP/.nbems" "$HOME/"
  [[ -d "$DATA_BACKUP/JS8Call" ]] && mkdir -p "$HOME/.local/share" && cp -a "$DATA_BACKUP/JS8Call" "$HOME/.local/share/"
  [[ -d "$DATA_BACKUP/.flrig" ]] && cp -a "$DATA_BACKUP/.flrig" "$HOME/"
  [[ -d "$DATA_BACKUP/.reticulum" ]] && cp -a "$DATA_BACKUP/.reticulum" "$HOME/"
  log "Restore done"
}

install_android() {
  log "=== Android: Debloat + Obtainium + local ATAK/UV-CORE ==="
  adb wait-for-device || { log "No device."; return; }

  for pkg in "${ANDROID_DEBLOAT[@]}"; do
    adb shell pm uninstall --user 0 "$pkg" 2>/dev/null || true
    adb shell pm disable-user --user 0 "$pkg" 2>/dev/null || true
  done

  local tmp=$(mktemp -d)
  wget -q -O "$tmp/obtainium.apk" "$OBTANIUM_APK" && adb install -r "$tmp/obtainium.apk" || true

  if [[ -f "$OBTANIUM_PRESET" ]]; then
    adb push "$OBTANIUM_PRESET" /sdcard/Download/obtainium-presets.json
  fi

  if [[ -d "$ATAK_LOCAL_DIR" ]]; then
    for apk in "$ATAK_LOCAL_DIR"/*.apk; do
      [[ -f "$apk" ]] && adb install -r "$apk" || true
    done
  fi

  log "Android done."
  rm -rf "$tmp"
}

# ===================== MAIN =====================

DO_LINUX=false
DO_ANDROID=false
DO_BACKUP=false
DO_RESTORE=false

for arg in "$@"; do
  case $arg in
    --linux) DO_LINUX=true ;;
    --android) DO_ANDROID=true ;;
    --all) DO_LINUX=true; DO_ANDROID=true ;;
    --backup-data) DO_BACKUP=true ;;
    --restore-data) DO_RESTORE=true ;;
  esac
done

[[ $# -eq 0 ]] && DO_LINUX=true && DO_ANDROID=true

if $DO_BACKUP; then backup_data; fi

if $DO_LINUX; then
  install_apt
  install_debs
  install_appimages
  run_source_builds
  install_amrron_forms
fi

if $DO_ANDROID; then
  install_android
fi

if $DO_RESTORE; then
  restore_data
fi

log "=== Complete ==="
log "Menu entries in $DESKTOP_DIR"
log "Tools in $USERDIR"