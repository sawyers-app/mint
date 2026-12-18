#!/usr/bin/env bats
# amrron android: guided Android phone setup over ADB. Every test drives the adb stub
# (tests/stubs/adb), a pretend phone kept in files; no real device is ever touched.
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain
  export XX_REPO_DIR="$REPO_ROOT"
  export XX_ANDROID_WAIT=0
  export XX_ANDROID_UAD_SHA256=2b38abb23d758565285cf6afbddd764f8bca4ad4396288ad1ecc02270401b4e2
  export XX_ANDROID_OBTAINIUM_SHA256=391de658663d796bd91429207f95d38b4f2e997d847e85df89de346173d1b937
  export DPKG_STUB_INSTALLED="adb android-sdk-platform-tools-common qrencode"
  P="$BATS_TEST_TMPDIR/phone"
  mkdir -p "$P"
  ST="$(sdir STUB0001)"
  FILES="$BATS_TEST_TMPDIR/Android"
  mkdir -p "$FILES"
}

android() { "$REPO_ROOT/bin/dispatch" android "$@"; }

# sdir <serial>: the phone's state folder (named by the serial's sha256, never by the serial).
sdir() { printf '%s/amrron/android/%s\n' "$XDG_STATE_HOME" "$(printf '%s' "$1" | sha256sum | cut -c1-64)"; }

# A Moto G Power 2026 that finished setup through the bypass and has USB debugging on.
moto_phone() {
  printf '%s\n' 'ro.product.model=moto g power - 2026' 'ro.boot.hardware.sku=XT2617V' \
    'ro.build.fingerprint=motorola/fp/1:16/W1WEOS36' > "$P/props"
  printf '%s\n' com.android.systemui com.android.settings com.motorola.launcher3 \
    com.motorola.bloat.rec com.motorola.bloat.adv com.motorola.expert.thing com.motorola.unsafe.thing \
    com.google.android.setupwizard com.google.android.inputmethod.latin com.google.android.apps.maps \
    com.android.vending com.google.android.gms com.huub.tiger com.custom.launcher \
    com.motorola.needs.keep com.motorola.chain.a com.google.android.dialer org.codeaurora.ims \
    com.android.chrome com.gboard.second com.other.home > "$P/packages"
  cp "$P/packages" "$P/system"
  printf '%s\n' com.google.android.apps.maps > "$P/disabled"
  printf '%s\n' 'global device_provisioned=1' 'secure user_setup_complete=1' \
    'secure default_input_method=com.google.android.inputmethod.latin/com.android.inputmethod.latin.LatinIME' \
    'secure android_id=0123456789abcdef' > "$P/settings"
  printf 'com.custom.launcher\n' > "$P/home"
  printf 'com.google.android.dialer\n' > "$P/dialer"
}

# ready: the starting state is saved and the replacement apps were checked (defaults step).
ready() { snapshot; printf 'defaults\n' >> "$ST/steps"; }

samsung_phone() {
  moto_phone
  printf '%s\n' 'ro.product.model=SM-S166V' 'ro.build.fingerprint=samsung/a16/1:15/S166V' > "$P/props"
  printf '%s\n' com.sec.android.app.samsungapps com.sec.android.app.launcher >> "$P/packages"
}

unknown_phone() {
  moto_phone
  printf '%s\n' 'ro.product.model=Pixel 9' 'ro.build.fingerprint=google/pixel/1:16/X' > "$P/props"
}

# inplan <package>: the package is in the saved debloat plan.
inplan() { cut -f1 "$ST/plan.tsv" | grep -qx -- "$1"; }

# The starting state as the snapshot step saves it (before anything was added).
snapshot() { run -0 android --step snapshot; }

# --- command basics ---------------------------------------------------------

@test "summary line 2 starts with a capital letter and help lists the options" {
  sed -n 2p "$REPO_ROOT/cmd/android.sh" | grep -Eq '^# summary: [A-Z]'
  run -0 android --help
  for o in --step --serial --restore --dry-run --force-model --presets --files --include-secrets --status; do
    [[ "$output" == *"$o"* ]]
  done
}

@test "unknown option: exit 2 with usage" {
  run -2 android --bogus
  [[ "$output" == *"Unknown option: --bogus"* ]]
  [[ "$output" == *"Usage:"* ]]
}

@test "unknown step name: exit 2 and the list of steps" {
  run -2 android --step nonsense
  [[ "$output" == *"debloat"* ]]
}

# --- prep -------------------------------------------------------------------

@test "prep: adb, the udev rules and qrencode all present -> ok, nothing installed" {
  run -0 android --step prep < /dev/null
  [[ "$output" == *"ADB"* ]]
  run -1 grep -q '^apt-get' "$STUB_LOG"
}

@test "prep: a missing udev rules package is named with the exact fix" {
  export DPKG_STUB_INSTALLED="adb qrencode"
  run android --step prep < /dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"android-sdk-platform-tools-common"* ]]
  [[ "$output" == *"Fix:"* ]]
}

# --- reset walkthrough and QR ---------------------------------------------------

@test "reset: Motorola walkthrough has recovery keys and the account-lock warning" {
  run -0 android --step reset --model moto-g-power-2026 < /dev/null
  [[ "$output" == *"Volume Down"* ]]
  [[ "$output" == *"Recovery"* ]]
  [[ "$output" == *"Google account"* ]]
  [[ "$output" == *"SIM"* ]]
}

@test "reset: Samsung walkthrough uses Volume Up and the USB cable" {
  run -0 android --step reset --model samsung-a16-5g < /dev/null
  [[ "$output" == *"Volume Up"* ]]
  [[ "$output" == *"USB"* ]]
}

@test "qr: shows Google's official Test DPC payload with qrencode, plus the tips" {
  run -0 android --step qr < /dev/null
  grep -q '^qrencode -t ANSIUTF8' "$STUB_LOG"
  grep -qF 'com.afwsamples.testdpc/com.afwsamples.testdpc.DeviceAdminReceiver' "$STUB_LOG"
  grep -qF 'gJD2YwtOiWJHkSMkkIfLRlj-quNqG1fb6v100QmzM9w=' "$STUB_LOG"
  grep -qF 'https://testdpc-latest-apk.appspot.com' "$STUB_LOG"
  [[ "$output" == *"6 times"* ]]
  [[ "$output" == *"Wi-Fi"* ]]
  [[ "$output" == *"work only"* ]]
  [[ "$output" == *"Only ever scan this"* ]]
}

@test "qr: qrencode failing is reported with a fix" {
  export QRENCODE_STUB_RC=1
  run android --step qr < /dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"Fix:"* ]]
}

# --- finding the phone --------------------------------------------------------

@test "device: none connected -> clear message with a fix, exit 1" {
  moto_phone
  : > "$P/devices"
  run -1 android --step snapshot
  [[ "$output" == *"No phone"* ]]
  [[ "$output" == *"Fix:"* ]]
}

@test "device: unauthorized -> tells the user to tap Allow on the phone" {
  moto_phone
  printf 'STUB0001\tunauthorized\n' > "$P/devices"
  run -1 android --step snapshot
  [[ "$output" == *"Allow"* ]]
}

@test "device: two phones without --serial -> refuses and names both" {
  moto_phone
  printf 'AAA1\tdevice\nBBB2\tdevice\n' > "$P/devices"
  run -1 android --step snapshot
  [[ "$output" == *"AAA1"* ]]
  [[ "$output" == *"BBB2"* ]]
  [[ "$output" == *"--serial"* ]]
}

@test "device: --serial picks one of two phones and every adb call uses it" {
  moto_phone
  printf 'AAA1\tdevice\nBBB2\tdevice\n' > "$P/devices"
  run -0 android --step snapshot --serial BBB2
  [ -f "$(sdir BBB2)/packages-before.txt" ]
  grep -qx BBB2 "$(sdir BBB2)/serial"
  run -1 grep -E '^adb shell' "$STUB_LOG"
  grep -q '^adb -s BBB2 shell' "$STUB_LOG"
}

@test "device: a malformed --serial is refused before adb is used" {
  run -2 android --step snapshot --serial 'a b;rm'
  run -1 grep -q '^adb' "$STUB_LOG"
}

# --- Test DPC removal ---------------------------------------------------------

@test "dpc: clears the device owner, verifies it, then uninstalls Test DPC" {
  moto_phone
  printf 'com.afwsamples.testdpc\n' >> "$P/packages"
  printf 'Device Owner:\n  admin=ComponentInfo{com.afwsamples.testdpc/com.afwsamples.testdpc.DeviceAdminReceiver}\n' > "$P/policy"
  run -0 android --step dpc
  a="$(grep -n 'clear-device-owner' "$STUB_LOG" | head -n1 | cut -d: -f1)"
  b="$(grep -n 'pm uninstall com.afwsamples.testdpc' "$STUB_LOG" | head -n1 | cut -d: -f1)"
  [ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ]
  run -1 grep -qx com.afwsamples.testdpc "$P/packages"
  grep -qx dpc "$ST/steps"
}

@test "dpc: ownership remains -> stops before uninstalling, with a fix" {
  moto_phone
  printf 'com.afwsamples.testdpc\n' >> "$P/packages"
  printf 'Device Owner:\n  admin=ComponentInfo{com.afwsamples.testdpc/com.afwsamples.testdpc.DeviceAdminReceiver}\n' > "$P/policy"
  export ADB_STUB_DPC_STUCK=1
  run -1 android --step dpc
  [[ "$output" == *"Fix:"* ]]
  run -1 grep -q 'pm uninstall com.afwsamples.testdpc' "$STUB_LOG"
  grep -qx com.afwsamples.testdpc "$P/packages"
}

@test "dpc: Test DPC already gone -> ok without touching anything" {
  moto_phone
  run -0 android --step dpc
  run -1 grep -q 'clear-device-owner' "$STUB_LOG"
}

# --- starting state -----------------------------------------------------------

@test "snapshot: saves fingerprint and package lists; a second run keeps the first" {
  moto_phone
  snapshot
  grep -qx 'motorola/fp/1:16/W1WEOS36' "$ST/build.txt"
  grep -qx com.motorola.bloat.rec "$ST/packages-before.txt"
  grep -qx com.google.android.apps.maps "$ST/disabled-before.txt"
  [ -s "$ST/system-before.txt" ]
  printf 'com.user.added.app\n' >> "$P/packages"
  snapshot
  [[ "$output" == *"kept"* ]]
  run -1 grep -qx com.user.added.app "$ST/packages-before.txt"
}

# --- Obtainium ----------------------------------------------------------------

@test "obtainium: pinned APK is installed and the preset list is pushed to Download" {
  moto_phone
  printf 'obtainium-1.7.6-arm64-v8a.apk\tdev.imranr.obtainium\n' > "$P/apkmap"
  printf '{"apps":[]}\n' > "$FILES/obtainium-presets.json"
  run -0 android --step obtainium --files "$FILES" < /dev/null
  grep -q 'curl .*ImranR98/Obtainium/releases/download/v1.7.6/app-arm64-v8a-release.apk' "$STUB_LOG"
  grep -qE '^adb -s STUB0001 install -r .*obtainium-1.7.6-arm64-v8a.apk' "$STUB_LOG"
  grep -qx '/sdcard/Download/obtainium-presets.json' "$P/pushed"
  [[ "$output" == *"Import/Export"* ]]
}

@test "obtainium: --presets path wins; no preset list -> note, Obtainium still installed" {
  moto_phone
  printf 'obtainium-1.7.6-arm64-v8a.apk\tdev.imranr.obtainium\n' > "$P/apkmap"
  run -0 android --step obtainium --files "$FILES" < /dev/null
  [ ! -f "$P/pushed" ]
  [[ "$output" == *"obtainium-presets.json"* ]]
  printf '{"apps":[]}\n' > "$BATS_TEST_TMPDIR/mine.json"
  run -0 android --step obtainium --files "$FILES" --presets "$BATS_TEST_TMPDIR/mine.json" < /dev/null
  grep -qx '/sdcard/Download/obtainium-presets.json' "$P/pushed"
}

@test "obtainium: a preset file that is not an Obtainium export is refused" {
  moto_phone
  printf 'obtainium-1.7.6-arm64-v8a.apk\tdev.imranr.obtainium\n' > "$P/apkmap"
  printf 'not json\n' > "$FILES/obtainium-presets.json"
  run -1 android --step obtainium --files "$FILES" < /dev/null
  [[ "$output" == *"Fix:"* ]]
  [ ! -f "$P/pushed" ]
}

@test "obtainium: checksum mismatch -> nothing installed on the phone" {
  moto_phone
  export XX_ANDROID_OBTAINIUM_SHA256=0000000000000000000000000000000000000000000000000000000000000000
  run -1 android --step obtainium --files "$FILES" < /dev/null
  run -1 grep -q ' install ' "$STUB_LOG"
}

@test "obtainium: adb install failure is reported with a fix" {
  moto_phone
  export ADB_STUB_INSTALL_FAIL=1
  run -1 android --step obtainium --files "$FILES" < /dev/null
  [[ "$output" == *"Fix:"* ]]
}

# --- replacements set as defaults -----------------------------------------------

@test "defaults: stock keyboard still active -> says what to do; HeliBoard + browser -> ok" {
  moto_phone
  snapshot
  run android --step defaults < /dev/null
  [ "$status" -ne 0 ]
  [[ "$output" == *"HeliBoard"* ]]
  printf '%s\n' helium314.keyboard me.zhanghai.android.files org.mozilla.fennec_fdroid >> "$P/packages"
  sed -i 's|^secure default_input_method=.*|secure default_input_method=helium314.keyboard/.latin.LatinIME|' "$P/settings"
  printf 'org.mozilla.fennec_fdroid\n' > "$P/browser"
  run -0 android --step defaults < /dev/null
  grep -qx defaults "$ST/steps"
}

# --- debloat ----------------------------------------------------------------------

@test "debloat: unknown phone model is refused with a clear message; rest of the guide unaffected" {
  unknown_phone
  snapshot
  run -1 android --step debloat --dry-run
  [[ "$output" == *"Pixel 9"* ]]
  [[ "$output" == *"--force-model"* ]]
  run -1 grep -q 'pm uninstall' "$STUB_LOG"
}

@test "debloat: --force-model lets an unknown phone through (UAD-NG lists only)" {
  unknown_phone
  snapshot
  run -0 android --step debloat --dry-run --force-model
  [[ "$output" == *"com.motorola.bloat.rec"* ]]
  [[ "$output" != *"com.huub.tiger"* ]]
}

@test "debloat --dry-run: exact plan = UAD Recommended+Advanced + AmRRON list, minus protected; nothing removed" {
  moto_phone
  snapshot
  printf 'com.user.added.app\n' >> "$P/packages"
  run -0 android --step debloat --dry-run
  grep -q 'raw.githubusercontent.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation/31e3dea4546c9b05eb975474d30ea7c88fd0b930/resources/assets/uad_lists.json' "$STUB_LOG"
  for p in com.motorola.bloat.rec com.motorola.bloat.adv com.google.android.apps.maps com.android.vending com.google.android.gms com.huub.tiger; do
    [[ "$output" == *"$p"* ]]
  done
  # protected: list, active keyboard, active home, added after the snapshot, Expert/Unsafe not targeted
  for p in com.google.android.setupwizard com.google.android.inputmethod.latin com.custom.launcher \
           com.user.added.app com.motorola.expert.thing com.motorola.unsafe.thing com.android.systemui; do
    run -1 inplan "$p"
  done
  inplan com.huub.tiger
  run -1 grep -q 'pm uninstall' "$STUB_LOG"
}

@test "debloat: answer no -> nothing removed" {
  moto_phone
  ready
  run -0 android --step debloat < <(printf 'n\n')
  [[ "$output" == *"Nothing was removed"* ]]
  run -1 grep -q 'pm uninstall' "$STUB_LOG"
}

@test "debloat: answer yes -> pm uninstall -k --user 0 in batches, record kept, failures listed" {
  moto_phone
  ready
  export ADB_STUB_FAIL_PKGS=com.huub.tiger
  run -0 android --step debloat < <(printf 'y\n')
  [[ "$output" == *"could not be removed"*"com.huub.tiger"* ]]
  grep -q 'pm uninstall -k --user 0 com.motorola.bloat.rec' "$STUB_LOG"
  grep -q 'pm uninstall -k --user 0 com.google.android.gms' "$STUB_LOG"
  run -1 grep -qx com.motorola.bloat.rec "$P/packages"
  grep -qP '^com\.motorola\.bloat\.rec\t' "$ST/removed.tsv"
  grep -qP '^com\.google\.android\.apps\.maps\t.*\t1\t' "$ST/removed.tsv"
  run -1 grep -qP '^com\.huub\.tiger\t' "$ST/removed.tsv"
  [ -s "$ST/packages-after.txt" ]
  grep -qx debloat "$ST/steps"
  # never one adb call per package: batches share one shell
  [ "$(grep -c 'pm uninstall -k --user 0' "$STUB_LOG")" -lt 3 ]
}

@test "debloat: refuses when Android setup is not finished" {
  moto_phone
  snapshot
  sed -i 's/device_provisioned=1/device_provisioned=0/' "$P/settings"
  run -1 android --step debloat --dry-run
  [[ "$output" == *"setup"* ]]
}

@test "debloat: refuses while a second user or work profile exists" {
  moto_phone
  snapshot
  export ADB_STUB_USERS='Users:\n\tUserInfo{0:Owner:c13} running\n\tUserInfo{10:Work profile:1030} running'
  run -1 android --step debloat --dry-run
  [[ "$output" == *"work profile"* ]]
}

@test "debloat: needs the starting state first" {
  moto_phone
  run -1 android --step debloat --dry-run
  [[ "$output" == *"--step snapshot"* ]]
}

@test "debloat: Samsung adds the Galaxy Store" {
  samsung_phone
  snapshot
  run -0 android --step debloat --dry-run
  inplan com.sec.android.app.samsungapps
  run -1 inplan com.sec.android.app.launcher
}

@test "debloat: a list entry UAD-NG marks Unsafe is never removed" {
  moto_phone
  snapshot
  conf="$BATS_TEST_TMPDIR/conf"
  cp -R "$REPO_ROOT/config/android" "$conf"
  printf 'com.amrron.listed.unsafe\n' >> "$conf/amrron-removals.list"
  printf 'com.amrron.listed.unsafe\n' >> "$P/packages"
  export XX_ANDROID_CONF_DIR="$conf"
  run -0 android --step debloat --dry-run
  run -1 inplan com.amrron.listed.unsafe
}

@test "debloat: UAD list checksum mismatch -> stops, nothing removed" {
  moto_phone
  ready
  export XX_ANDROID_UAD_SHA256=0000000000000000000000000000000000000000000000000000000000000000
  run -1 android --step debloat < <(printf 'y\n')
  run -1 grep -q 'pm uninstall' "$STUB_LOG"
}

# --- restore ------------------------------------------------------------------

@test "restore --all: every removed app comes back, disabled ones stay disabled" {
  moto_phone
  ready
  run -0 android --step debloat < <(printf 'y\n')
  : > "$STUB_LOG"
  run -0 android --restore --all
  grep -q 'cmd package install-existing --user 0 com.motorola.bloat.rec' "$STUB_LOG"
  grep -qx com.motorola.bloat.rec "$P/packages"
  grep -q 'pm disable-user --user 0 com.google.android.apps.maps' "$STUB_LOG"
  run -1 grep -q 'pm disable-user --user 0 com.motorola.bloat.rec' "$STUB_LOG"
  [ ! -s "$ST/removed.tsv" ]
}

@test "restore <pkg>: only that app comes back" {
  moto_phone
  ready
  run -0 android --step debloat < <(printf 'y\n')
  run -0 android --restore com.huub.tiger
  grep -qx com.huub.tiger "$P/packages"
  run -1 grep -qx com.motorola.bloat.rec "$P/packages"
  run -1 grep -qP '^com\.huub\.tiger\t' "$ST/removed.tsv"
  grep -qP '^com\.motorola\.bloat\.rec\t' "$ST/removed.tsv"
}

@test "restore <pkg>: an app brought back by name is left alone by later debloat runs" {
  moto_phone
  ready
  run -0 android --step debloat < <(printf 'y\n')
  run -0 android --restore com.huub.tiger
  [[ "$output" == *"left alone"* ]]
  run -0 android --step debloat --dry-run
  run -1 inplan com.huub.tiger
}

@test "restore: nothing recorded -> says so, exit 0" {
  moto_phone
  run -0 android --restore --all
  [[ "$output" == *"Nothing"* ]]
}

@test "restore: needs --all or a package name" {
  run -2 android --restore
  [[ "$output" == *"--all"* ]]
}

# --- ATAK -----------------------------------------------------------------------

@test "atak: no ATAK APK in the folder -> refused with where to get it" {
  moto_phone
  run -1 android --step atak --files "$FILES" < /dev/null
  [[ "$output" == *"ATAK"* ]]
  [[ "$output" == *"$FILES"* ]]
  run -1 grep -q ' install ' "$STUB_LOG"
}

@test "atak: installs ATAK and plugins, pushes KML and map sources to ATAK's folders" {
  moto_phone
  printf 'x' > "$FILES/ATAK-CIV-5.4.0-civ-release.apk"
  mkdir -p "$FILES/ATAK Plugins" "$FILES/KML" "$FILES/Map Sources"
  printf 'x' > "$FILES/ATAK Plugins/plugin one.apk"
  printf 'x' > "$FILES/KML/Roundabouts (ID).kml"
  printf 'x' > "$FILES/KML/States.zip"
  printf 'x' > "$FILES/Map Sources/esri.xml"
  printf 'ATAK-CIV-5.4.0-civ-release.apk\tcom.atakmap.app.civ\n' > "$P/apkmap"
  run -0 android --step atak --files "$FILES" < /dev/null
  grep -q 'install -r .*ATAK-CIV-5.4.0-civ-release.apk' "$STUB_LOG"
  grep -q 'install -r .*plugin one.apk' "$STUB_LOG"
  grep -qx '/sdcard/atak/overlays/Roundabouts (ID).kml' "$P/pushed"
  grep -qx '/sdcard/atak/imagery/mobile/mapsources/esri.xml' "$P/pushed"
  grep -qx '/sdcard/Download/amrron-atak/States.zip' "$P/pushed"
  grep -q 'appops set --uid com.atakmap.app.civ MANAGE_EXTERNAL_STORAGE allow' "$STUB_LOG"
}

# --- copy for redundancy ------------------------------------------------------

@test "copy: station card + bookmarks + public keys; never the Winlink password by default" {
  moto_phone
  mkdir -p "$XDG_CONFIG_HOME/amrron"
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\nXX_NAME_OP=Pat\n' > "$XDG_CONFIG_HOME/amrron/user.conf"
  printf 'winlink=hunter2\n' > "$XDG_CONFIG_HOME/amrron/secrets.conf"
  printf '<html></html>\n' > "$XDG_CONFIG_HOME/amrron/bookmarks.html"
  export XX_ANDROID_KEYS_DIR="$BATS_TEST_TMPDIR/keys"
  mkdir -p "$XX_ANDROID_KEYS_DIR"
  printf '%s\n' '-----BEGIN PGP PUBLIC KEY BLOCK-----' 'x' > "$XX_ANDROID_KEYS_DIR/amrron-actual.asc"
  printf '%s\n' '-----BEGIN PGP PRIVATE KEY BLOCK-----' 'x' > "$XX_ANDROID_KEYS_DIR/secret.asc"
  run -0 android --step copy < <(printf '\n')
  card="$P/fs/sdcard/Download/amrron/station-card.txt"
  grep -q KD7ABC "$card"
  grep -q CN87 "$card"
  grep -q 'KD7ABC@winlink.org' "$card"
  run -1 grep -q hunter2 "$card"
  grep -qx '/sdcard/Download/amrron/bookmarks.html' "$P/pushed"
  grep -qx '/sdcard/Download/amrron/pgp-keys/amrron-actual.asc' "$P/pushed"
  run -1 grep -q secret.asc "$P/pushed"
  [ -z "$(find "$XDG_CACHE_HOME" -name station-card.txt)" ]
}

@test "copy: no public keys in the tree -> skipped with a note" {
  moto_phone
  export XX_ANDROID_KEYS_DIR="$BATS_TEST_TMPDIR/nokeys"
  run -0 android --step copy < <(printf '\n')
  [[ "$output" == *"PGP"* ]]
}

@test "copy --include-secrets: the Winlink password goes on the card, with a warning, never in the log" {
  moto_phone
  mkdir -p "$XDG_CONFIG_HOME/amrron"
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\nXX_NAME_OP=Pat\n' > "$XDG_CONFIG_HOME/amrron/user.conf"
  printf 'winlink=hunter2\n' > "$XDG_CONFIG_HOME/amrron/secrets.conf"
  run -0 android --step copy --include-secrets < <(printf '\n')
  grep -q hunter2 "$P/fs/sdcard/Download/amrron/station-card.txt"
  [[ "$output" == *"password"* ]]
  run -1 grep -rq hunter2 "$XDG_STATE_HOME/amrron/logs"
}

# --- finish, status, resume ---------------------------------------------------

@test "finish: checklist, and USB debugging is turned off only after a yes" {
  moto_phone
  run -0 android --step finish < <(printf 'n\n')
  [[ "$output" == *"PIN"* ]]
  run -1 grep -q 'settings put global adb_enabled 0' "$STUB_LOG"
  run -0 android --step finish < <(printf 'y\n')
  grep -q 'settings put global adb_enabled 0' "$STUB_LOG"
}

@test "status: lists each step and which are done for the phone" {
  moto_phone
  snapshot
  run -0 android --status
  [[ "$output" == *"snapshot"* ]]
  [[ "$output" == *"debloat"* ]]
  [[ "$output" == *"STUB0001"* ]]
}

@test "guided run resumes at the first unfinished step for a phone with progress" {
  moto_phone
  mkdir -p "$ST"
  printf '%s\n' dpc snapshot obtainium defaults debloat atak copy > "$ST/steps"
  printf 'com.motorola.bloat.rec\n' > "$ST/packages-before.txt"
  run -0 android < <(printf 'n\n')
  [[ "$output" == *"finish"* || "$output" == *"Finish"* ]]
  run -1 grep -q 'qrencode' "$STUB_LOG"
}

@test "prep: missing qrencode -> offered, and a yes installs adb + qrencode through the catalog" {
  export DPKG_STUB_INSTALLED="adb android-sdk-platform-tools-common"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  # hide the qrencode stub so prep sees it missing
  for c in "$REPO_ROOT"/tests/stubs/*; do [ "${c##*/}" = qrencode ] || ln -sf "$c" "$BATS_TEST_TMPDIR/bin/"; done
  PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin"
  run android --step prep < <(printf 'y\n')
  [[ "$output" == *"qrencode"* ]]
  grep -q 'apt-get .*install.*qrencode' "$STUB_LOG"
}

@test "restore: a value that is not a package name is refused" {
  run -2 android --restore 'rm -rf'
  [[ "$output" == *"not an Android package name"* ]]
}

# --- UV-CORE plugin (TAK-UV-CORE), AmRRON forms, and the maintainer's preset list --------

atak_on_phone() {  # <versionName>
  moto_phone
  printf 'com.atakmap.app.civ\n' >> "$P/packages"
  printf '%s\n' "$1" > "$P/atakver"
}

@test "atak: ATAK 5.6 and a yes -> pinned UV-CORE plugin downloaded from GitHub and installed" {
  atak_on_phone 5.6.0.12
  export XX_ANDROID_UVCORE_SHA256="$(sha256sum "$REPO_ROOT/tests/fixtures/uvpro-tpc-3.0.2-5.6.0.apk" | cut -d' ' -f1)"
  run -0 android --step atak --files "$FILES" < <(printf 'y\n')
  grep -q 'curl .*https://github.com/atakmaps/TAK-UV-CORE/releases/download/v3.0.2/uvpro-tpc-3.0.2-5.6.0.apk' "$STUB_LOG"
  grep -q 'install -r .*uvpro-tpc-3.0.2-5.6.0.apk' "$STUB_LOG"
}

@test "atak: UV-CORE answer no -> nothing downloaded" {
  atak_on_phone 5.6.0.12
  run -0 android --step atak --files "$FILES" < <(printf 'n\n')
  run -1 grep -q 'TAK-UV-CORE' "$STUB_LOG"
}

@test "atak: ATAK that is not 5.6 -> UV-CORE is not offered, and the note says why" {
  atak_on_phone 5.4.0.21
  run -0 android --step atak --files "$FILES" < <(printf 'y\n')
  [[ "$output" == *"5.6"* ]]
  run -1 grep -q 'TAK-UV-CORE' "$STUB_LOG"
}

@test "atak: UV-CORE checksum mismatch -> plugin not installed, step reports it" {
  atak_on_phone 5.6.0.12
  export XX_ANDROID_UVCORE_SHA256=0000000000000000000000000000000000000000000000000000000000000000
  run -1 android --step atak --files "$FILES" < <(printf 'y\n')
  run -1 grep -q 'install -r .*uvpro' "$STUB_LOG"
}

@test "atak: report forms in 'ATAK Forms' go to ATAK's report templates folder" {
  atak_on_phone 5.4.0.21
  mkdir -p "$FILES/ATAK Forms"
  printf 'x' > "$FILES/ATAK Forms/amrron-sitrep.xml"
  run -0 android --step atak --files "$FILES" < /dev/null
  grep -qx '/sdcard/atak/tools/reports/templates/amrron-sitrep.xml' "$P/pushed"
}

@test "obtainium: a preset list without a keyboard app says to add HeliBoard" {
  moto_phone
  printf 'obtainium-1.7.6-arm64-v8a.apk\tdev.imranr.obtainium\n' > "$P/apkmap"
  printf '{"apps":[{"id":"org.mozilla.fennec_fdroid"}]}\n' > "$FILES/obtainium-presets.json"
  run -0 android --step obtainium --files "$FILES" < /dev/null
  [[ "$output" == *"no keyboard"* ]]
  [[ "$output" == *"github.com/Helium314/HeliBoard"* ]]
}

@test "the maintainer's preset list ships as Android/obtainium-presets.json, without Obtainium's settings" {
  f="$REPO_ROOT/Android/obtainium-presets.json"
  [ -f "$f" ] || skip "Android/ is not copied into the test container"
  jq -e '(.apps | length) > 0 and (has("settings") | not)' "$f"
}

# --- hostile serials and the ATAK signature ----------------------------------------------

@test "device: a hostile auto-detected serial is refused and nothing is created outside the state folder" {
  moto_phone
  printf '../../evil\tdevice\n' > "$P/devices"
  run -1 android --step snapshot
  [[ "$output" == *"Fix:"* ]]
  [ ! -e "$XDG_STATE_HOME/evil" ]
  [ ! -e "$XDG_STATE_HOME/amrron/evil" ]
  run -1 grep -q '^adb -s' "$STUB_LOG"
}

@test "device: a serial with a slash, or '..', is refused" {
  moto_phone
  printf 'a/b\tdevice\n' > "$P/devices"
  run -1 android --step snapshot
  run -1 grep -q '^adb -s' "$STUB_LOG"
  run -2 android --step snapshot --serial ..
}

@test "status: shows the readable serial kept inside the hashed folder" {
  moto_phone
  snapshot
  [ "$(cat "$ST/serial")" = STUB0001 ]
  run -0 android --status
  [[ "$output" == *"Phone STUB0001"* ]]
}

atak_apk() {
  moto_phone
  printf 'x' > "$FILES/ATAK-CIV-5.6.0-civ-release.apk"
  printf 'ATAK-CIV-5.6.0-civ-release.apk\tcom.atakmap.app.civ\n' > "$P/apkmap"
}

@test "atak: the APK's signature is verified and its signing-cert SHA-256 recorded before install" {
  atak_apk
  run -0 android --step atak --files "$FILES" < /dev/null
  [[ "$output" == *"5a5a5a5a"* ]]
  grep -q 'apksigner verify --print-certs .*ATAK-CIV-5.6.0-civ-release.apk' "$STUB_LOG"
  grep -q '5a5a5a5a' "$ST/atak-cert.txt"
  a="$(grep -n '^apksigner' "$STUB_LOG" | head -n1 | cut -d: -f1)"
  b="$(grep -n 'install -r .*ATAK-CIV' "$STUB_LOG" | head -n1 | cut -d: -f1)"
  [ "$a" -lt "$b" ]
}

@test "atak: a bad signature -> ATAK is not installed" {
  atak_apk
  export APKSIGNER_STUB_RC=1
  run -1 android --step atak --files "$FILES" < /dev/null
  [[ "$output" == *"Fix:"* ]]
  run -1 grep -q 'install -r .*ATAK-CIV' "$STUB_LOG"
}

@test "atak: apksigner missing and the offer declined -> refused with the fix" {
  atak_apk
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  for c in "$REPO_ROOT"/tests/stubs/*; do [ "${c##*/}" = apksigner ] || ln -sf "$c" "$BATS_TEST_TMPDIR/bin/"; done
  PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin"
  run -1 android --step atak --files "$FILES" < <(printf 'n\n')
  [[ "$output" == *"apksigner"* ]]
  run -1 grep -q 'install -r .*ATAK-CIV' "$STUB_LOG"
}

# --- review fixes: emergency calling, fail-closed reads, batches, user apps, neededBy ------

@test "C1: the IMS stack and the default dialer are never removed" {
  moto_phone
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan org.codeaurora.ims
  run -1 inplan com.google.android.dialer
}

@test "C1: the dialer is read live: a different dialer app is protected, the stock one goes" {
  moto_phone
  printf 'com.other.home\n' > "$P/dialer"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.other.home
  inplan com.google.android.dialer
}

@test "C1: the dialer cannot be read -> debloat stops, nothing removed" {
  moto_phone
  ready
  export ADB_STUB_FAIL_CMD='*DIALER*'
  run -1 android --step debloat < <(printf 'y\n')
  [[ "$output" == *"dialer"* ]]
  run -1 grep -q 'pm uninstall' "$STUB_LOG"
}

@test "I1: keyboard or home screen unreadable -> debloat stops, nothing removed" {
  moto_phone
  ready
  export ADB_STUB_FAIL_CMD='*default_input_method*'
  run -1 android --step debloat < <(printf 'y\n')
  [[ "$output" == *"keyboard"* ]]
  export ADB_STUB_FAIL_CMD='*query-activities*'
  run -1 android --step debloat < <(printf 'y\n')
  run -1 grep -q 'pm uninstall' "$STUB_LOG"
}

@test "I1: every enabled keyboard and every home app are protected" {
  moto_phone
  printf '%s\n' com.google.android.inputmethod.latin/.LatinIME com.gboard.second/.Ime > "$P/imes"
  printf '%s\n' com.custom.launcher com.other.home > "$P/homes"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.gboard.second
  run -1 inplan com.other.home
}

@test "I1: --step debloat needs the defaults step first (a dry run is still allowed)" {
  moto_phone
  snapshot
  run -1 android --step debloat < <(printf 'y\n')
  [[ "$output" == *"--step defaults"* ]]
  run -1 grep -q 'pm uninstall' "$STUB_LOG"
  run -0 android --step debloat --dry-run
}

@test "I2: the phone drops mid-batch -> what was removed is recorded, restore brings it back, step not done" {
  moto_phone
  ready
  export ADB_STUB_BATCH_DIE_AFTER=2
  run -1 android --step debloat < <(printf 'y\n')
  [[ "$output" == *"--restore --all"* ]]
  run -1 grep -qx debloat "$ST/steps"
  [ "$(wc -l < "$P/removed")" -eq 2 ]
  for p in $(cat "$P/removed"); do grep -qP "^${p//./\\.}\t" "$ST/removed.tsv" || grep -qP "^${p//./\\.}\t" "$ST/inflight.tsv"; done
  unset ADB_STUB_BATCH_DIE_AFTER
  run -0 android --restore --all
  [ ! -s "$P/removed" ]
}

@test "I2: the package list cannot be re-read after a batch -> stops, inflight kept" {
  moto_phone
  ready
  export ADB_STUB_BATCH_DIE_AFTER=1 ADB_STUB_GO_OFFLINE=1
  run -1 android --step debloat < <(printf 'y\n')
  [ -s "$ST/inflight.tsv" ]
  run -1 grep -qx debloat "$ST/steps"
}

@test "I3: a non-system app's APK is pulled before removal and restore reinstalls it" {
  moto_phone
  printf 'com.user.preload\n' >> "$P/packages"
  ready
  run -0 android --step debloat < <(printf 'y\n')
  grep -q 'pull /data/app/~~x/com.user.preload-1/base.apk' "$STUB_LOG"
  [ -f "$ST/apks/com.user.preload/base.apk" ]
  run -1 grep -qx com.user.preload "$P/packages"
  run -0 android --restore com.user.preload
  grep -q 'install-multiple' "$STUB_LOG"
  grep -qx com.user.preload "$P/packages"
}

@test "I3: a non-system app whose APK cannot be saved needs its own yes" {
  moto_phone
  printf 'com.user.preload\n' >> "$P/packages"
  ready
  export ADB_STUB_PULL_FAIL=1
  run -0 android --step debloat < <(printf 'y\nn\n')
  [[ "$output" == *"cannot be undone"* ]]
  grep -qx com.user.preload "$P/packages"
  run -1 grep -qx com.motorola.bloat.rec "$P/packages"
}

@test "I4: a package UAD-NG says another kept package needs stays (and so does what it needs)" {
  moto_phone
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.motorola.needs.keep
  run -1 inplan com.motorola.chain.a
}

@test "I5: the app list cannot be read -> dpc step fails, not 'nothing to remove'" {
  moto_phone
  export ADB_STUB_FAIL_CMD='pm list packages*'
  run -1 android --step dpc
  [[ "$output" != *"Nothing to remove"* ]]
  [ ! -f "$ST/steps" ] || run -1 grep -qx dpc "$ST/steps"
}

@test "I5: device owner status unreadable -> dpc and debloat both refuse" {
  moto_phone
  printf 'com.afwsamples.testdpc\n' >> "$P/packages"
  export ADB_STUB_FAIL_CMD='*device_policy*'
  run -1 android --step dpc
  run -1 grep -q 'pm uninstall com.afwsamples.testdpc' "$STUB_LOG"
  unset ADB_STUB_FAIL_CMD
  grep -v testdpc "$P/packages" > "$P/p2"; mv "$P/p2" "$P/packages"
  ready
  export ADB_STUB_FAIL_CMD='*device_policy*'
  run -1 android --step debloat --dry-run
  [[ "$output" == *"Fix:"* ]]
}

@test "I5: Test DPC still installed -> debloat refuses" {
  moto_phone
  ready
  printf 'com.afwsamples.testdpc\n' >> "$P/packages"
  run -1 android --step debloat --dry-run
  [[ "$output" == *"--step dpc"* ]]
}

@test "I6: every plugin APK is signature-checked and its certificate recorded; a bad one is not installed" {
  atak_on_phone 5.4.0.21
  mkdir -p "$FILES/ATAK Plugins"
  printf 'x' > "$FILES/ATAK Plugins/good.apk"
  run -0 android --step atak --files "$FILES" < /dev/null
  grep -q 'apksigner verify --print-certs .*good.apk' "$STUB_LOG"
  grep -q 'good.apk' "$ST/plugin-certs.txt"
  export APKSIGNER_STUB_RC=1
  : > "$STUB_LOG"
  run -1 android --step atak --files "$FILES" < /dev/null
  run -1 grep -q 'install -r .*good.apk' "$STUB_LOG"
}

@test "I6: a pinned ATAK certificate that does not match refuses the APK" {
  atak_apk
  export XX_ANDROID_ATAK_CERT=1111111111111111111111111111111111111111111111111111111111111111
  run -1 android --step atak --files "$FILES" < /dev/null
  [[ "$output" == *"does not match"* ]]
  run -1 grep -q 'install -r .*ATAK-CIV' "$STUB_LOG"
}

@test "M1: the WebView in use is protected even when it is Chrome" {
  moto_phone
  printf 'com.android.chrome\n' > "$P/webview"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.android.chrome
}

@test "M2: the Play services warning shows only when Play services or the Play Store are in the plan" {
  unknown_phone
  ready
  run -0 android --step debloat --dry-run --force-model
  [[ "$output" != *"Play services"* ]]
}

@test "M3: the copy step says how to import the keys in PGPony too" {
  moto_phone
  export XX_ANDROID_KEYS_DIR="$BATS_TEST_TMPDIR/keys"
  mkdir -p "$XX_ANDROID_KEYS_DIR"
  printf '%s\n' '-----BEGIN PGP PUBLIC KEY BLOCK-----' 'x' > "$XX_ANDROID_KEYS_DIR/a.asc"
  run -0 android --step copy < <(printf '\n')
  [[ "$output" == *"PGPony"* ]]
}

@test "M4: a factory-reset phone (new android_id) gets a fresh folder; the old one is kept aside" {
  moto_phone
  ready
  printf 'com.x.y\tUAD-NG Advanced\t0\t1\n' > "$ST/removed.tsv"
  sed -i 's/android_id=0123456789abcdef/android_id=fedcba9876543210/' "$P/settings"
  run -0 android --step snapshot
  [[ "$output" == *"reset"* ]]
  [ ! -s "$ST/removed.tsv" ]
  ls -d "$ST".old-* >/dev/null
}
