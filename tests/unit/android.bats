#!/usr/bin/env bats
# rngr android: guided Android phone setup over ADB. Every test drives the adb stub
# (tests/stubs/adb), a pretend phone kept in files; no real device is ever touched.
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain
  export XX_REPO_DIR="$REPO_ROOT"
  export XX_ANDROID_WAIT=0
  export XX_ANDROID_UAD_SHA256=186a49a28bed81655390bc3b47c58faa463c753dc5114a6964c88c53be87b926
  export XX_ANDROID_OBTAINIUM_SHA256=391de658663d796bd91429207f95d38b4f2e997d847e85df89de346173d1b937
  export DPKG_STUB_INSTALLED="adb android-sdk-platform-tools-common qrencode"
  P="$BATS_TEST_TMPDIR/phone"
  mkdir -p "$P"
  ST="$(sdir STUB0001)"
  FILES="$BATS_TEST_TMPDIR/Android"
  mkdir -p "$FILES"
  # The stub apksigner prints a 5a5a… certificate: pin that here; tests of the real pins unset these.
  export XX_ANDROID_ATAK_CERT=5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a5a
  export XX_ANDROID_PLUGIN_CERT=$XX_ANDROID_ATAK_CERT
  # An empty plugin list unless a test writes one (the real list would download seven APKs).
  export XX_ANDROID_PLUGINS="$BATS_TEST_TMPDIR/plugins.tsv"
  : > "$XX_ANDROID_PLUGINS"
  # UAD-NG is on this computer unless a test removes it (prep offers to install it).
  mkdir -p "$HOME/.local/bin"
  : > "$HOME/.local/bin/uad-ng"
}

android() { "$REPO_ROOT/bin/dispatch" android "$@"; }

# sdir <serial>: the phone's state folder (named by the serial's sha256, never by the serial).
sdir() { printf '%s/rngr/android/%s\n' "$XDG_STATE_HOME" "$(printf '%s' "$1" | sha256sum | cut -c1-64)"; }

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
    'secure android_id=0123456789abcdef' 'secure sms_default_application=com.android.messaging' > "$P/settings"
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

# newly_off: packages the debloat switched off (moto_phone starts with Maps already off).
newly_off() { grep -vx com.google.android.apps.maps "$P/disabled" || true; }

# inplan <package>: the package is in the saved debloat plan.
inplan() { cut -f1 "$ST/plan.tsv" | grep -qx -- "$1"; }

# The starting state as the snapshot step saves it (before anything was added).
snapshot() { run -0 android --step snapshot; }

# --- command basics ---------------------------------------------------------

@test "summary line 2 starts with a capital letter and help lists the options" {
  sed -n 2p "$REPO_ROOT/cmd/android.sh" | grep -Eq '^# summary: [A-Z]'
  run -0 android --help
  for o in --step --serial --restore --dry-run --presets --files --include-secrets --status; do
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

# repl_phone <what>...: the phone already has a replacement for each thing named (keyboard,
# browser, files), installed by the user (not a system app), before the starting state is saved.
repl_phone() {
  moto_phone
  local w
  for w in "$@"; do
    case "$w" in
      keyboard) printf 'helium314.keyboard\n' >> "$P/packages"
        sed -i 's|^secure default_input_method=.*|secure default_input_method=helium314.keyboard/.latin.LatinIME|' "$P/settings" ;;
      browser) printf 'org.mozilla.fennec_fdroid\n' >> "$P/packages"; printf 'org.mozilla.fennec_fdroid\n' > "$P/browser" ;;
      files) printf 'me.zhanghai.android.files\n' >> "$P/packages" ;;
    esac
  done
}

@test "defaults: a browser and keyboard the user installed before the starting state still pass" {
  repl_phone keyboard browser files
  snapshot
  grep -qx org.mozilla.fennec_fdroid "$ST/packages-before.txt"
  run -0 android --step defaults < /dev/null
  [[ "$output" == *"Browser: org.mozilla.fennec_fdroid"* ]]
  [[ "$output" == *"Keyboard: helium314.keyboard"* ]]
  grep -qx defaults "$ST/steps"
}

@test "defaults: a stock browser that was there at the start (not user-installed) still fails" {
  repl_phone keyboard files
  printf 'com.android.chrome\n' > "$P/browser"
  snapshot
  run -1 android --step defaults < <(printf '3\n')
  [[ "$output" == *"Browser: no new default browser yet"* ]]
  [[ "$output" == *"not set up yet"* ]]
  run -1 grep -qx defaults "$ST/steps"
}

@test "defaults: a stock keyboard that was there at the start (not user-installed) still fails" {
  repl_phone browser files
  snapshot
  run -1 android --step defaults < <(printf '3\n')
  [[ "$output" == *"Keyboard: the phone still types with com.google.android.inputmethod.latin"* ]]
  run -1 grep -qx defaults "$ST/steps"
}

@test "defaults: an unreadable user-installed list gives no credit for apps from before the starting state" {
  repl_phone keyboard browser files
  snapshot
  export ADB_STUB_FAIL_CMD='pm list packages -3*'
  run -1 android --step defaults < <(printf '3\n')
  [[ "$output" == *"Browser: no new default browser yet"* ]]
  [[ "$output" == *"Keyboard: the phone still types with"* ]]
}

@test "defaults: skip keyboard -> defaults-skipped lists it, step done, rc 0" {
  repl_phone browser files
  snapshot
  run -0 android --step defaults < <(printf '2\n')
  [ "$(cat "$ST/defaults-skipped")" = keyboard ]
  [[ "$output" == *"original keyboard will be kept switched on"* ]]
  grep -qx defaults "$ST/steps"
}

@test "defaults: skip browser -> defaults-skipped lists it, step done, rc 0" {
  repl_phone keyboard files
  snapshot
  run -0 android --step defaults < <(printf '2\n')
  [ "$(cat "$ST/defaults-skipped")" = browser ]
  [[ "$output" == *"original browser will be kept switched on"* ]]
  grep -qx defaults "$ST/steps"
}

@test "defaults: skip files -> defaults-skipped lists it, step done, rc 0" {
  repl_phone keyboard browser
  snapshot
  run -0 android --step defaults < <(printf '2\n')
  [ "$(cat "$ST/defaults-skipped")" = files ]
  [[ "$output" == *"original files app will be kept switched on"* ]]
  grep -qx defaults "$ST/steps"
}

@test "defaults: skip with several missing lists each, one per line" {
  moto_phone
  snapshot
  run -0 android --step defaults < <(printf '2\n')
  [ "$(cat "$ST/defaults-skipped")" = $'keyboard\nbrowser\nfiles' ]
}

@test "defaults: stop -> rc 1 with the old message, nothing saved" {
  moto_phone
  snapshot
  run -1 android --step defaults < <(printf '3\n')
  [[ "$output" == *"switching off the original apps would leave you without them"* ]]
  [ ! -e "$ST/defaults-skipped" ]
  run -1 grep -qx defaults "$ST/steps"
}

@test "defaults: a clean re-check removes defaults-skipped" {
  repl_phone browser files
  snapshot
  run -0 android --step defaults < <(printf '2\n')
  [ -f "$ST/defaults-skipped" ]
  printf 'helium314.keyboard\n' >> "$P/packages"
  sed -i 's|^secure default_input_method=.*|secure default_input_method=helium314.keyboard/.latin.LatinIME|' "$P/settings"
  run -0 android --step defaults < /dev/null
  [ ! -e "$ST/defaults-skipped" ]
}

# gstock: stock Google browsers and file manager that the debloat would normally switch off.
gstock() {
  printf '%s\n' com.google.android.stock.browser com.google.android.other.browser \
    com.google.android.apps.nbu.files com.sec.android.app.myfiles | tee -a "$P/packages" >> "$P/system"
  printf 'com.google.android.stock.browser\n' > "$P/browser"
  printf '%s\n' com.google.android.stock.browser com.google.android.other.browser > "$P/browsers"
}

@test "debloat: without a skip the stock browsers and files app are switched off" {
  moto_phone; gstock
  ready
  run -0 android --step debloat --dry-run
  inplan com.google.android.stock.browser
  inplan com.google.android.other.browser
  inplan com.google.android.apps.nbu.files
  [[ "$output" != *"you skipped it"* ]]
}

@test "debloat: browser skipped -> the default browser and every app that opens web links stay" {
  moto_phone; gstock
  ready
  printf 'browser\n' > "$ST/defaults-skipped"
  run -0 android --step debloat --dry-run
  local out="$output"
  run -1 inplan com.google.android.stock.browser
  run -1 inplan com.google.android.other.browser
  inplan com.google.android.apps.nbu.files
  [[ "$out" == *"Kept because you skipped it in step 8: browser (com.google.android.stock.browser)"* ]]
}

@test "debloat: files skipped -> the stock file managers stay" {
  moto_phone; gstock
  ready
  printf 'files\n' > "$ST/defaults-skipped"
  run -0 android --step debloat --dry-run
  local out="$output"
  run -1 inplan com.google.android.apps.nbu.files
  run -1 inplan com.sec.android.app.myfiles
  inplan com.google.android.stock.browser
  [[ "$out" == *"Kept because you skipped it in step 8: files"* ]]
}

@test "debloat: keyboard skipped -> the current keyboard stays (already protected)" {
  moto_phone; gstock
  ready
  printf 'keyboard\n' > "$ST/defaults-skipped"
  run -0 android --step debloat --dry-run
  local out="$output"
  run -1 inplan com.google.android.inputmethod.latin
  [[ "$out" == *"Kept because you skipped it in step 8: keyboard (com.google.android.inputmethod.latin)"* ]]
}

@test "debloat: browser skipped and the browser query unreadable -> rc 1, no plan" {
  moto_phone; gstock
  ready
  printf 'browser\n' > "$ST/defaults-skipped"
  export ADB_STUB_FAIL_CMD='*VIEW*'
  run -1 android --step debloat --dry-run
  [[ "$output" == *"which browser"* ]]
  [ ! -e "$ST/plan.tsv" ]
  run -1 grep -q 'pm disable-user' "$STUB_LOG"
}

# --- debloat ----------------------------------------------------------------------

@test "debloat: an untested model gets the generic profile: plain warning, no model lists" {
  unknown_phone
  snapshot
  run -0 android --step debloat --dry-run
  [[ "$output" == *"This phone model is not one the steps were written for. The same safety checks apply and everything can be restored with 'rngr android --restore --all'."* ]]
  inplan com.motorola.bloat.rec
  run -1 inplan com.huub.tiger
}

@test "debloat: an untested model needs one extra yes; a no there disables nothing" {
  unknown_phone
  ready
  run -0 android --step debloat < <(printf 'y\nn\n')
  run -1 grep -q 'pm disable-user' "$STUB_LOG"
  run -0 android --step debloat < <(printf 'y\ny\n')
  grep -q 'pm disable-user' "$STUB_LOG"
}

@test "debloat: a tested model gets its own lists and no untested warning or extra question" {
  moto_phone
  ready
  run -0 android --step debloat < <(printf 'y\n')
  [[ "$output" != *"is not one the steps were written for"* ]]
  grep -q '^com.huub.tiger'$'\t''AmRRON list' "$ST/removed.tsv"
}

@test "--force-model is gone: every phone gets the full flow" {
  run -2 android --force-model
  run -0 android --help
  [[ "$output" != *"--force-model"* ]]
}

@test "debloat --dry-run: exact plan = UAD Recommended+Advanced + AmRRON list, minus protected; nothing removed" {
  moto_phone
  snapshot
  printf 'com.user.added.app\n' >> "$P/packages"
  run -0 android --step debloat --dry-run
  grep -q 'raw.githubusercontent.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation/31e3dea4546c9b05eb975474d30ea7c88fd0b930/resources/assets/uad_lists.json' "$STUB_LOG"
  for p in com.motorola.bloat.rec com.motorola.bloat.adv com.android.vending com.google.android.gms com.huub.tiger; do
    [[ "$output" == *"$p"* ]]
  done
  # already switched off on the phone: left out of the plan, counted
  run -1 inplan com.google.android.apps.maps
  # protected: list, active keyboard, active home, added after the snapshot, Expert/Unsafe not targeted
  for p in com.google.android.setupwizard com.google.android.inputmethod.latin com.custom.launcher \
           com.user.added.app com.motorola.expert.thing com.motorola.unsafe.thing com.android.systemui; do
    run -1 inplan "$p"
  done
  inplan com.huub.tiger
  run -1 grep -q 'pm disable-user' "$STUB_LOG"
}

@test "debloat: answer no -> nothing removed" {
  moto_phone
  ready
  run -0 android --step debloat < <(printf 'n\n')
  [[ "$output" == *"Nothing was switched off"* ]]
  run -1 grep -q 'pm disable-user' "$STUB_LOG"
}

@test "debloat: answer yes -> every app is DISABLED (never uninstalled) in batches; refusals are kept by the phone" {
  moto_phone
  ready
  export ADB_STUB_FAIL_PKGS=com.huub.tiger
  run -0 android --step debloat < <(printf 'y\n')
  [[ "$output" == *"Kept by the phone"*"com.huub.tiger"* ]]
  grep -q 'pm disable-user --user 0 com.motorola.bloat.rec' "$STUB_LOG"
  grep -q 'pm disable-user --user 0 com.motorola.bloat.adv' "$STUB_LOG"
  grep -q 'pm disable-user --user 0 com.google.android.gms' "$STUB_LOG"
  run -1 grep -q 'pm uninstall -k' "$STUB_LOG"
  grep -qx com.motorola.bloat.rec "$P/packages"
  grep -qx com.motorola.bloat.rec "$P/disabled"
  grep -qP '^com\.motorola\.bloat\.rec\tUAD-NG Recommended\t0\t[0-9]+\tdisable$' "$ST/removed.tsv"
  grep -qP '^com\.motorola\.bloat\.adv\tUAD-NG Advanced\t0\t[0-9]+\tdisable$' "$ST/removed.tsv"
  run -1 grep -qP '^com\.huub\.tiger\t' "$ST/removed.tsv"
  [ -s "$ST/packages-after.txt" ]
  grep -qx debloat "$ST/steps"
  # never one adb call per package: batches share one shell
  [ "$(grep -c 'pm disable-user --user 0' "$STUB_LOG")" -lt 3 ]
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
  run -1 grep -q 'pm disable-user' "$STUB_LOG"
}

# --- restore ------------------------------------------------------------------

@test "restore --all: every disabled app is enabled again; apps that were already off stay off" {
  moto_phone
  ready
  run -0 android --step debloat < <(printf 'y\n')
  : > "$STUB_LOG"
  run -0 android --restore --all
  grep -q 'pm enable --user 0 com.motorola.bloat.rec' "$STUB_LOG"
  run -1 grep -qx com.motorola.bloat.rec "$P/disabled"
  grep -qx com.google.android.apps.maps "$P/disabled"
  run -1 grep -q 'install-existing' "$STUB_LOG"
  [ ! -s "$ST/removed.tsv" ]
}

@test "restore <pkg>: an app that is not on the phone (and not recorded) comes back with install-existing" {
  moto_phone
  ready
  grep -vx com.huub.tiger "$P/packages" > "$P/p2"; mv "$P/p2" "$P/packages"
  printf 'com.huub.tiger\n' > "$P/removed"
  run -0 android --restore com.huub.tiger
  grep -q 'cmd package install-existing --user 0 com.huub.tiger' "$STUB_LOG"
  grep -qx com.huub.tiger "$P/packages"
}

@test "restore <pkg>: only that app comes back" {
  moto_phone
  ready
  run -0 android --step debloat < <(printf 'y\n')
  run -0 android --restore com.huub.tiger
  run -1 grep -qx com.huub.tiger "$P/disabled"
  grep -qx com.motorola.bloat.rec "$P/disabled"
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
  printf 'x' > "$FILES/KML/Roundabouts (ID).kml"
  printf 'x' > "$FILES/KML/States.zip"
  printf 'x' > "$FILES/Map Sources/esri.xml"
  printf 'ATAK-CIV-5.4.0-civ-release.apk\tcom.atakmap.app.civ\n' > "$P/apkmap"
  run -0 android --step atak --files "$FILES" < /dev/null
  grep -q 'install -r .*ATAK-CIV-5.4.0-civ-release.apk' "$STUB_LOG"
  grep -qx '/sdcard/atak/overlays/Roundabouts (ID).kml' "$P/pushed"
  grep -qx '/sdcard/atak/imagery/mobile/mapsources/esri.xml' "$P/pushed"
  grep -qx '/sdcard/Download/rngr-atak/States.zip' "$P/pushed"
  grep -q 'appops set --uid com.atakmap.app.civ MANAGE_EXTERNAL_STORAGE allow' "$STUB_LOG"
}

# --- copy for redundancy ------------------------------------------------------

@test "copy: station card + bookmarks + public keys; never the Winlink password by default" {
  moto_phone
  mkdir -p "$XDG_CONFIG_HOME/rngr"
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\nXX_NAME_OP=Pat\n' > "$XDG_CONFIG_HOME/rngr/user.conf"
  printf 'winlink=hunter2\n' > "$XDG_CONFIG_HOME/rngr/secrets.conf"
  printf '<html></html>\n' > "$XDG_CONFIG_HOME/rngr/bookmarks.html"
  export XX_ANDROID_KEYS_DIR="$BATS_TEST_TMPDIR/keys"
  mkdir -p "$XX_ANDROID_KEYS_DIR"
  printf '%s\n' '-----BEGIN PGP PUBLIC KEY BLOCK-----' 'x' > "$XX_ANDROID_KEYS_DIR/amrron-actual.asc"
  printf '%s\n' '-----BEGIN PGP PRIVATE KEY BLOCK-----' 'x' > "$XX_ANDROID_KEYS_DIR/secret.asc"
  run -0 android --step copy < <(printf '\n')
  card="$P/fs/sdcard/Download/rngr/station-card.txt"
  grep -q KD7ABC "$card"
  grep -q CN87 "$card"
  grep -q 'KD7ABC@winlink.org' "$card"
  run -1 grep -q hunter2 "$card"
  grep -qx '/sdcard/Download/rngr/bookmarks.html' "$P/pushed"
  grep -qx '/sdcard/Download/rngr/pgp-keys/amrron-actual.asc' "$P/pushed"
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
  mkdir -p "$XDG_CONFIG_HOME/rngr"
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\nXX_NAME_OP=Pat\n' > "$XDG_CONFIG_HOME/rngr/user.conf"
  printf 'winlink=hunter2\n' > "$XDG_CONFIG_HOME/rngr/secrets.conf"
  run -0 android --step copy --include-secrets < <(printf '\n')
  grep -q hunter2 "$P/fs/sdcard/Download/rngr/station-card.txt"
  [[ "$output" == *"password"* ]]
  run -1 grep -rq hunter2 "$XDG_STATE_HOME/rngr/logs"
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

@test "prep: missing jq (stock Mint has none) -> offered, and a yes installs it through the catalog" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  # A PATH that has everything except jq: the stubs, then the system's programs.
  for c in "$REPO_ROOT"/tests/stubs/* /usr/bin/*; do
    [ "${c##*/}" = jq ] || [ -e "$BATS_TEST_TMPDIR/bin/${c##*/}" ] || ln -s "$c" "$BATS_TEST_TMPDIR/bin/"
  done
  PATH="$BATS_TEST_TMPDIR/bin"
  run android --step prep < <(printf 'y\n')
  [[ "$output" == *"jq"* ]]
  grep -q 'apt-get .*install.* jq' "$STUB_LOG"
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
  [ ! -e "$XDG_STATE_HOME/rngr/evil" ]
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

@test "C1: the dialer is read live: a different dialer app is protected (the stock one is kept by its name)" {
  moto_phone
  printf 'com.other.home\n' > "$P/dialer"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.other.home
  run -1 inplan com.google.android.dialer
}

@test "C1: the dialer cannot be read -> debloat stops, nothing removed" {
  moto_phone
  ready
  export ADB_STUB_FAIL_CMD='*DIALER*'
  run -1 android --step debloat < <(printf 'y\n')
  [[ "$output" == *"dialer"* ]]
  run -1 grep -q 'pm disable-user' "$STUB_LOG"
}

@test "I1: keyboard or home screen unreadable -> debloat stops, nothing removed" {
  moto_phone
  ready
  export ADB_STUB_FAIL_CMD='*default_input_method*'
  run -1 android --step debloat < <(printf 'y\n')
  [[ "$output" == *"keyboard"* ]]
  export ADB_STUB_FAIL_CMD='*query-activities*'
  run -1 android --step debloat < <(printf 'y\n')
  run -1 grep -q 'pm disable-user' "$STUB_LOG"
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
  run -1 grep -q 'pm disable-user' "$STUB_LOG"
  run -0 android --step debloat --dry-run
}

@test "I2: the phone drops mid-batch -> what was removed is recorded, restore brings it back, step not done" {
  moto_phone
  ready
  export ADB_STUB_BATCH_DIE_AFTER=2
  run -1 android --step debloat < <(printf 'y\n')
  [[ "$output" == *"--restore --all"* ]]
  run -1 grep -qx debloat "$ST/steps"
  [ "$(newly_off | wc -l)" -eq 2 ]
  for p in $(newly_off); do grep -qP "^${p//./\\.}\t" "$ST/removed.tsv" || grep -qP "^${p//./\\.}\t" "$ST/inflight.tsv"; done
  unset ADB_STUB_BATCH_DIE_AFTER
  run -0 android --restore --all
  [ -z "$(newly_off)" ]
}

@test "I2: the package list cannot be re-read after a batch -> stops, inflight kept" {
  moto_phone
  ready
  export ADB_STUB_BATCH_DIE_AFTER=1 ADB_STUB_GO_OFFLINE=1
  run -1 android --step debloat < <(printf 'y\n')
  [ -s "$ST/inflight.tsv" ]
  run -1 grep -qx debloat "$ST/steps"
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
  printf '%s\n' com.google.android.gms com.android.vending > "$BATS_TEST_TMPDIR/g"
  grep -vxFf "$BATS_TEST_TMPDIR/g" "$P/packages" > "$P/p2"; mv "$P/p2" "$P/packages"
  run -0 android --step debloat --dry-run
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

# --- re-review fixes ------------------------------------------------------------------

bulk() { local i; for i in $(seq -w 1 30); do printf 'com.motorola.bulk.p%s\n' "$i"; done; }

@test "NEW-1: more than one batch (30+ apps): every batch runs, not just the first" {
  moto_phone
  bulk >> "$P/packages"; bulk >> "$P/system"
  ready
  run -0 android --step debloat < <(printf 'y\n')
  for p in $(bulk); do
    grep -qx "$p" "$P/disabled"
    grep -q "^$p"$'\t' "$ST/removed.tsv"
  done
  grep -qx debloat "$ST/steps"
}

@test "C1: carrier services and the other IMS pieces the re-review named are never removed" {
  moto_phone
  printf '%s\n' com.motorola.carrierconfig >> "$P/packages"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.motorola.carrierconfig
  for p in com.motorola.carrierconfig com.samsung.advp.imssettings com.samsung.ims.smk \
      com.shannon.qualifiednetworksservice vendor.qti.imsdatachannel vendor.qti.iwlan com.mediatek.gba \
      com.android.carrierconfig.overlay.common com.android.phone.auto_generated_characteristics_rro \
      com.android.providers.telephony.auto_generated_characteristics_rro com.android.phone.overlay.motcommon \
      com.android.stk; do
    grep -q "^$p[[:space:]]" "$REPO_ROOT/config/android/protected.list"
  done
}

@test "C1: name guard: a telephony-looking package is kept unless the allow-list names it" {
  moto_phone
  printf '%s\n' com.vendor.telephony.thing com.cnn.mobile.android.phone >> "$P/packages"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.vendor.telephony.thing
  inplan com.cnn.mobile.android.phone
}

@test "C1: every allow-list entry gives a reason" {
  while IFS= read -r l; do
    case "$l" in ''|'#'*) continue ;; esac
    [[ "$l" =~ ^[A-Za-z0-9._]+[[:space:]]+#\ .+ ]]
  done < "$REPO_ROOT/config/android/telephony-allow.list"
}

@test "C1: an empty or not-installed dialer answer refuses" {
  moto_phone
  ready
  : > "$P/dialer"
  run -1 android --step debloat --dry-run
  [[ "$output" == *"dialer"* ]]
  printf 'com.not.on.phone\n' > "$P/dialer"
  run -1 android --step debloat --dry-run
  [[ "$output" == *"dialer"* ]]
}

@test "C1: with Play services in the plan, the screen says 911 loses the phone's GPS location" {
  moto_phone
  ready
  run -0 android --step debloat --dry-run
  [[ "$output" == *"Emergency Location Service"* ]]
}

@test "I2: re-running debloat after a lost phone keeps the lost batch restorable" {
  moto_phone
  ready
  export ADB_STUB_BATCH_DIE_AFTER=1 ADB_STUB_GO_OFFLINE=1
  run -1 android --step debloat < <(printf 'y\n')
  [ -s "$ST/inflight.tsv" ]
  first="$(newly_off | head -n 1)"
  rm -f "$P/offline"; unset ADB_STUB_BATCH_DIE_AFTER ADB_STUB_GO_OFFLINE
  run -0 android --step debloat < <(printf 'y\n')
  grep -q "^$first"$'\t' "$ST/removed.tsv"
  run -0 android --restore --all
  run -1 grep -qx "$first" "$P/disabled"
}

# --- pinned ATAK-CIV certificate and the pinned plugin list ------------------------------

UVFIX=7b93e8254a0a187a2626f16e84aab70e06a22657371afa713c8a34cb4142022d
UVURL=https://github.com/atakmaps/TAK-UV-CORE/releases/download/v3.0.2/uvpro-tpc-3.0.2-5.6.0.apk

# plugin_row <name> <file> <url> <sha256> <package>: add a row (built for ATAK 5.6.0).
plugin_row() { printf '%s\t%s\t%s\t%s\t%s\t5.6.0\n' "$@" >> "$XX_ANDROID_PLUGINS"; }

# local_plugin <file> <package>: a plugin APK in "ATAK Plugins", pinned by its sha256.
local_plugin() {
  mkdir -p "$FILES/ATAK Plugins"
  printf 'plugin %s\n' "$1" > "$FILES/ATAK Plugins/$1"
  plugin_row "${1%%.apk}" "$1" "https://github.com/example/$1" "$(sha256sum "$FILES/ATAK Plugins/$1" | cut -d' ' -f1)" "$2"
  printf '%s\t%s\n' "$1" "$2" >> "$P/apkmap"
}

@test "ATAK pin: the default is the ATAK Development Group certificate; another one is refused" {
  grep -q '94cf4bac08acfd8a90ddfce88f5772215ae0639833d5dd8bfe3fd6819c8961da' "$REPO_ROOT/lib/android.sh"
  grep -q 'c0e15e42bcaf34ba09eb57ec687a587502a2d44f' "$REPO_ROOT/lib/android.sh"
  atak_apk
  unset XX_ANDROID_ATAK_CERT
  run -1 android --step atak --files "$FILES" < /dev/null
  [[ "$output" == *"does not match"* ]]
  run -1 grep -q 'install -r .*ATAK-CIV' "$STUB_LOG"
}

@test "plugins: the shipped list pins all seven plugins (https, sha256, package, ATAK 5.6.0) and their signer" {
  grep -q 'f24a38057275fcecf67be975ab803d12f75dc23581bef69cba9eb03a15bb8c17' "$REPO_ROOT/lib/android.sh"
  t="$REPO_ROOT/config/android/atak-plugins.tsv"
  [ "$(grep -vc '^#' "$t")" -eq 7 ]
  for p in com.atakmap.android.tfr.plugin com.atakmap.android.quicksearch.plugin com.atakmap.android.ghostmaps.plugin \
      com.atakmap.android.illum.plugin com.atakmap.android.blast.plugin com.atakmap.android.haztak.plugin com.uvpro.plugin; do
    grep -v '^#' "$t" | awk -F'\t' -v p="$p" '$5 == p && $3 ~ /^https:\/\/github\.com\// && $4 ~ /^[0-9a-f]{64}$/ && $6 == "5.6.0" { f = 1 } END { exit !f }'
  done
}

@test "plugins: a local plugin that matches its pins is installed and its certificate recorded" {
  atak_on_phone 5.6.0.18
  local_plugin ATAK-Plugin-TFR-1.1--5.6.0-civ-release.apk com.atakmap.android.tfr.plugin
  run -0 android --step atak --files "$FILES" < /dev/null
  grep -q 'install -r .*ATAK-Plugin-TFR-1.1--5.6.0-civ-release.apk' "$STUB_LOG"
  run -1 grep -q 'curl .*example' "$STUB_LOG"
  grep -q 'ATAK-Plugin-TFR' "$ST/plugin-certs.txt"
  grep -qx com.atakmap.android.tfr.plugin "$P/packages"
}

@test "plugins: a plugin missing locally is downloaded from its release URL and checked" {
  atak_on_phone 5.6.0.18
  plugin_row TAK-UV-CORE uvpro-tpc-3.0.2-5.6.0.apk "$UVURL" "$UVFIX" com.uvpro.plugin
  printf 'uvpro-tpc-3.0.2-5.6.0.apk\tcom.uvpro.plugin\n' >> "$P/apkmap"
  run -0 android --step atak --files "$FILES" < /dev/null
  grep -q "curl .*$UVURL" "$STUB_LOG"
  grep -q 'install -r .*uvpro-tpc-3.0.2-5.6.0.apk' "$STUB_LOG"
}

@test "plugins: a local file that does not match its sha256 is not installed" {
  atak_on_phone 5.6.0.18
  local_plugin ATAK-Plugin-Blast-1.2--5.6.0-civ-release.apk com.atakmap.android.blast.plugin
  printf 'tampered\n' >> "$FILES/ATAK Plugins/ATAK-Plugin-Blast-1.2--5.6.0-civ-release.apk"
  run -1 android --step atak --files "$FILES" < /dev/null
  run -1 grep -q 'install -r .*Blast' "$STUB_LOG"
}

@test "plugins: a different signing certificate is refused" {
  atak_on_phone 5.6.0.18
  local_plugin ATAK-Plugin-Illum-1.1.1--5.6.0-civ-release.apk com.atakmap.android.illum.plugin
  export XX_ANDROID_PLUGIN_CERT=1111111111111111111111111111111111111111111111111111111111111111
  run -1 android --step atak --files "$FILES" < /dev/null
  [[ "$output" == *"does not match"* ]]
  run -1 grep -q 'install -r .*Illum' "$STUB_LOG"
}

@test "plugins: an ATAK other than 5.6.0 -> plugins skipped with a note saying why" {
  atak_on_phone 5.7.0.3
  local_plugin ATAK-Plugin-HazTak-1.0--5.6.0-civ-release.apk com.atakmap.android.haztak.plugin
  run -0 android --step atak --files "$FILES" < /dev/null
  [[ "$output" == *"5.6.0"* ]]
  [[ "$output" == *"5.7.0.3"* ]]
  run -1 grep -q 'install -r .*HazTak' "$STUB_LOG"
}

@test "plugins: an APK in 'ATAK Plugins' that is not on the pinned list is not installed" {
  atak_on_phone 5.6.0.18
  mkdir -p "$FILES/ATAK Plugins"
  printf 'x' > "$FILES/ATAK Plugins/random.apk"
  run -0 android --step atak --files "$FILES" < /dev/null
  [[ "$output" == *"random.apk"* ]]
  run -1 grep -q 'install -r .*random.apk' "$STUB_LOG"
}

@test "finish: the checklist says ATAK updates through Aurora and a 5.7 update breaks the plugins" {
  moto_phone
  run -0 android --step finish < <(printf 'n\n')
  [[ "$output" == *"Aurora"* ]]
  [[ "$output" == *"5.7"* ]]
}

# --- everything Google goes (maintainer's decision), except what Android needs ----------

@test "google: every installed com.google.* app, GSF and the Play Store are in the plan" {
  moto_phone
  printf '%s\n' com.google.android.youtube com.google.android.apps.photos com.google.android.gsf >> "$P/packages"
  ready
  run -0 android --step debloat --dry-run
  for p in com.google.android.youtube com.google.android.apps.photos com.google.android.gsf com.google.android.gms com.android.vending; do
    inplan "$p"
  done
  grep -q '^com.google.android.youtube'$'\t''Google' "$ST/plan.tsv"
}

@test "google: system modules, the live WebView, IMS and the active dialer stay" {
  moto_phone
  printf '%s\n' com.google.android.permissioncontroller com.google.android.ext.services com.google.android.webview \
    com.google.android.ims com.google.android.foo.mod com.google.android.modulemetadata >> "$P/packages"
  printf 'com.google.android.foo.mod\n' > "$P/apexpkgs"
  ready
  run -0 android --step debloat --dry-run
  for p in com.google.android.permissioncontroller com.google.android.ext.services com.google.android.webview \
      com.google.android.ims com.google.android.dialer com.google.android.foo.mod com.google.android.modulemetadata; do
    run -1 inplan "$p"
  done
}

@test "google: the module list cannot be read -> debloat refuses" {
  moto_phone
  ready
  export ADB_STUB_FAIL_CMD='*packages -f*'
  run -1 android --step debloat --dry-run
  [[ "$output" == *"Fix:"* ]]
}

@test "google: Gboard stays while it is the keyboard, goes once another keyboard is the default" {
  moto_phone
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.google.android.inputmethod.latin
  printf 'helium314.keyboard\n' >> "$P/packages"
  sed -i 's|default_input_method=.*|default_input_method=helium314.keyboard/.LatinIME|' "$P/settings"
  printf '%s\n' helium314.keyboard/.LatinIME com.google.android.inputmethod.latin/.LatinIME > "$P/imes"
  run -0 android --step debloat --dry-run
  inplan com.google.android.inputmethod.latin
  run -1 inplan helium314.keyboard
}

@test "google: the plan screen spells out what removing Play services means" {
  moto_phone
  ready
  run -0 android --step debloat --dry-run
  [[ "$output" == *"Disabling Google Play services: no Google account, no Play Store, no push notifications for apps that rely on Google; 911 still connects but won't send your GPS location (Emergency Location Service). Aurora Store, F-Droid and ATAK keep working."* ]]
}

@test "reset: untested phones get brand steps (Pixel) or the maker's recovery steps" {
  run -0 android --step reset < <(printf '7\n')
  [[ "$output" == *"Fastboot"* ]]
  run -0 android --step reset < <(printf '8\n')
  [[ "$output" == *"recovery steps"* ]]
  [[ "$output" != *"Samsung only opens recovery"* ]]
}

@test "google: the default SMS app (texts to 911) stays even when it is Google Messages" {
  moto_phone
  printf 'com.google.android.apps.messaging\n' >> "$P/packages"
  printf 'com.google.android.apps.messaging\n' > "$P/sms"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.google.android.apps.messaging
  export ADB_STUB_FAIL_CMD='*role.SMS*'
  run -1 android --step debloat --dry-run
}

# --- re-review 2: Expert Google packages, RIL config, overlays, SMS fallback, apksigner, getprop

@test "NEW-2: UAD Expert Google packages are not swept, except Play services, GSF and the Play Store" {
  unknown_phone
  printf '%s\n' com.google.android.expert.thing com.google.android.gsf >> "$P/packages"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.google.android.expert.thing
  inplan com.google.android.gsf
  inplan com.google.android.gms
  inplan com.android.vending
}

@test "NEW-2: RIL config and carrier location stay" {
  moto_phone
  printf '%s\n' com.google.RilConfigService com.google.android.carrierlocation >> "$P/packages"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.google.RilConfigService
  run -1 inplan com.google.android.carrierlocation
}

@test "NEW-2: Google overlays stay, by name and by the phone's live overlay list" {
  moto_phone
  printf '%s\n' com.google.android.overlay.gmsconfig.comms com.google.android.someskin >> "$P/packages"
  printf '%s\n' android com.google.android.someskin > "$P/overlays"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.google.android.overlay.gmsconfig.comms
  run -1 inplan com.google.android.someskin
}

@test "NEW-2: the overlay list cannot be read -> debloat refuses" {
  moto_phone
  ready
  export ADB_STUB_FAIL_CMD='cmd overlay list*'
  run -1 android --step debloat --dry-run
  [[ "$output" == *"overlay"* ]]
}

@test "m1: no SMS role holder -> the SMS default setting is used and protected" {
  moto_phone
  printf 'com.google.android.apps.messaging\n' >> "$P/packages"
  sed -i 's/sms_default_application=.*/sms_default_application=com.google.android.apps.messaging/' "$P/settings"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.google.android.apps.messaging
}

@test "m1: a phone with telephony and no SMS app answer at all -> refuses; a Wi-Fi-only device is fine" {
  moto_phone
  sed -i '/sms_default_application/d' "$P/settings"
  ready
  run -1 android --step debloat --dry-run
  [[ "$output" == *"text messaging"* ]]
  touch "$P/notelephony"
  run -0 android --step debloat --dry-run
}

@test "m1: Android 9 or older is refused up front with a clear reason" {
  moto_phone
  printf 'ro.build.version.sdk=28\n' >> "$P/props"
  ready
  run -1 android --step debloat --dry-run
  [[ "$output" == *"Android 10"* ]]
}

@test "m2: apksigner is offered once, before the plugin list is read (the answer is not eaten)" {
  atak_on_phone 5.6.0.18
  local_plugin ATAK-Plugin-TFR-1.1--5.6.0-civ-release.apk com.atakmap.android.tfr.plugin
  local_plugin ATAK-Plugin-Blast-1.2--5.6.0-civ-release.apk com.atakmap.android.blast.plugin
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  for c in "$REPO_ROOT"/tests/stubs/*; do [ "${c##*/}" = apksigner ] || ln -sf "$c" "$BATS_TEST_TMPDIR/bin/"; done
  PATH="$BATS_TEST_TMPDIR/bin:/usr/bin:/bin"
  run android --step atak --files "$FILES" < <(printf 'y\n')
  [[ "$output" != *"cannot be checked without apksigner"* ]]
  [ "$(grep -c 'Install apksigner' <<< "$output")" -le 1 ]
}

@test "m3: the model cannot be read -> debloat refuses instead of using the generic profile" {
  moto_phone
  ready
  export ADB_STUB_FAIL_CMD='getprop ro.product.model'
  run -1 android --step debloat --dry-run
  [[ "$output" != *"generic profile"* ]]
  [[ "$output" == *"Fix:"* ]]
}

# --- disable, never uninstall; wallpaper pickers stay --------------------------------------

@test "disable: a non-system app in the plan is disabled too (nothing is ever uninstalled)" {
  moto_phone
  printf '%s\n' com.user.preload com.user.preload2 >> "$P/packages"
  ready
  run -0 android --step debloat < <(printf 'y\n')
  grep -qx com.user.preload "$P/disabled"
  grep -qx com.user.preload2 "$P/disabled"
  run -1 grep -q 'pm uninstall -k\|pull ' "$STUB_LOG"
}

@test "wallpaper: phone-maker wallpaper and theme pickers stay; Google's wallpaper app goes" {
  moto_phone
  printf '%s\n' com.motorola.wallpaper.picker com.android.wallpaper.livepicker com.sec.android.wallpapercropper2 \
    com.google.android.apps.wallpaper >> "$P/packages"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.motorola.wallpaper.picker
  run -1 inplan com.android.wallpaper.livepicker
  run -1 inplan com.sec.android.wallpapercropper2
  inplan com.google.android.apps.wallpaper
}

# --- final whole-branch review, slice A ----------------------------------------------------

@test "final I1: the home screen is read with --components, as flat or indented lines" {
  moto_phone
  printf '%s\n' com.custom.launcher com.other.home > "$P/homes"
  ready
  run -0 android --step debloat --dry-run
  grep -q 'query-activities --brief --components --user 0 -a android.intent.action.MAIN -c android.intent.category.HOME' "$STUB_LOG"
  run -1 inplan com.other.home
  export ADB_STUB_QA_INDENT=1
  run -0 android --step debloat --dry-run
  run -1 inplan com.other.home
}

@test "final I2: Samsung's and Motorola's wallpaper apps and every live non-Google wallpaper picker stay" {
  moto_phone
  printf '%s\n' com.samsung.android.app.dressroom com.motorola.personalize com.vendor.gallery \
    com.google.android.apps.wallpaper >> "$P/packages"
  printf '%s\n' com.vendor.gallery com.google.android.apps.wallpaper > "$P/wallpapers"
  ready
  run -0 android --step debloat --dry-run
  grep -q 'query-activities --brief --components --user 0 -a android.intent.action.SET_WALLPAPER' "$STUB_LOG"
  run -1 inplan com.samsung.android.app.dressroom
  run -1 inplan com.motorola.personalize
  run -1 inplan com.vendor.gallery
  inplan com.google.android.apps.wallpaper
}

@test "final I2: the wallpaper pickers cannot be read -> debloat stops, nothing switched off" {
  moto_phone
  ready
  export ADB_STUB_FAIL_CMD='*SET_WALLPAPER*'
  run -1 android --step debloat < <(printf 'y\n')
  [[ "$output" == *"wallpaper"* ]]
  run -1 grep -q 'pm disable-user' "$STUB_LOG"
}

@test "final I3: a package UAD-NG describes as IMS, VoLTE/VoWiFi, emergency, 911 or SOS stays (allow-list honoured)" {
  moto_phone
  printf '%s\n' com.motorola.rcsConfigService com.vendor.sos.helper com.vendor.lte.helper \
    com.vendor.alerts.helper com.sec.imslogger com.vendor.rewards.app >> "$P/packages"
  ready
  run -0 android --step debloat --dry-run
  run -1 inplan com.motorola.rcsConfigService
  run -1 inplan com.vendor.sos.helper
  run -1 inplan com.vendor.lte.helper
  run -1 inplan com.vendor.alerts.helper
  inplan com.sec.imslogger          # in telephony-allow.list
  inplan com.vendor.rewards.app     # "Claims ... aims": not the word IMS
}

@test "final I3: the five IMS and emergency packages the review named are on the protected list" {
  for p in com.motorola.rcsConfigService com.sec.android.app.safetyassurance com.android.sdm.plugins.dcmo \
      com.sec.internal.vsim.VSimServiceApp com.qualcomm.qti.xrcb; do
    grep -q "^$p[[:space:]]" "$REPO_ROOT/config/android/protected.list"
  done
}

@test "final M1: --restore <pkg> of an app that is already on still keeps it out of later runs" {
  moto_phone
  ready
  run -0 android --step debloat < <(printf 'y\n')
  run -0 android --restore --all
  run -0 android --restore com.huub.tiger
  grep -qx com.huub.tiger "$ST/keep.txt"
  run -0 android --step debloat --dry-run
  run -1 inplan com.huub.tiger
}

@test "final M4: the disable-only steps never say 'remove' about the phone's apps" {
  run -1 grep -nE 'Remove the bloat|removing the (originals|original apps)|has not removed any|record of removed apps' \
    "$REPO_ROOT/cmd/android.sh" "$REPO_ROOT/lib/android.sh"
  moto_phone
  ready
  run -0 android --step debloat --dry-run
  [[ "$output" == *"Switch off the bloat"* ]]
}

@test "final M5: --help says --model only picks the walkthrough; debloat detects the phone" {
  run -0 android --help
  [[ "$output" == *"debloat detects the phone itself"* ]]
}

@test "final M6: the keyboard and browser fixes use Samsung's menus on a Samsung" {
  samsung_phone
  snapshot
  # HeliBoard is there but cannot be switched on from here: the phone's own menus are shown.
  printf 'helium314.keyboard\n' >> "$P/packages"
  printf '%s\n' 'helium314.keyboard/helium314.keyboard.latin.LatinIME' > "$P/allimes"
  export ADB_STUB_FAIL_CMD='ime set*'
  run android --step defaults --model samsung-a16-5g < /dev/null
  [[ "$output" == *"General management > Keyboard list and default"* ]]
  [[ "$output" == *"Choose default apps"* ]]
  printf 'ro.product.manufacturer=samsung\n' >> "$P/props"
  run android --step defaults < /dev/null
  [[ "$output" == *"General management > Keyboard list and default"* ]]
  moto_phone
  printf 'helium314.keyboard\n' >> "$P/packages"
  run android --step defaults < /dev/null
  [[ "$output" == *"System > Keyboard"* ]]
  [[ "$output" != *"General management"* ]]
}

@test "final M7: the QR step keeps the steps on screen, says to maximise first, and repeats the next steps under the code" {
  run -0 android --step qr < /dev/null
  [[ "$output" != *$'\033[2J'* ]]
  grep -q '^qrencode -t ANSIUTF8 -m 1 ' "$STUB_LOG"
  [[ "$output" == *"aximi"* ]]
  local after="${output#*\[QR CODE\]}"
  [[ "$after" == *"Wi-Fi"* ]]
  [[ "$after" == *"work only"* ]]
  [[ "$after" == *"sign-in"* ]]
}

@test "final M8: switching off Play services says Google Messages and Phone may stop, with a replacement" {
  moto_phone
  ready
  run -0 android --step debloat --dry-run
  [[ "$output" == *"Google Messages"* ]]
  [[ "$output" == *"Fossify"* ]]
}

@test "final M9: ATAK fixes point to AmRRON's APK or Aurora Store, never to tak.gov" {
  run -1 grep -n 'tak\.gov' "$REPO_ROOT/cmd/android.sh"
  moto_phone
  run -1 android --step atak --files "$FILES" < /dev/null
  [[ "$output" == *"Aurora Store"* ]]
  [[ "$output" == *"AmRRON"* ]]
}

# --- cleanup area 8: shared install offer, one adb install, one restore path ------------

# offer_env: the libraries and cmd/android.sh sourced in-process, with run_install stubbed
# (RUN_INSTALL_RC decides its answer; its arguments go to the stub log).
offer_env() {
  load_libs
  source "$REPO_ROOT/cmd/android.sh"
  xx_paths_init
  log_init
  run_install() { printf 'run_install %s\n' "$*" >> "$STUB_LOG"; return "${RUN_INSTALL_RC:-0}"; }
}

@test "a8: _android_offer_install yes -> installs the catalog ids; rc 0" {
  offer_env
  run -0 _android_offer_install "Install the thing?" "The thing" "Needed: thing" prep "pkg-a pkg-b" id-a id-b < <(printf 'y\n')
  grep -qx 'run_install id-a id-b' "$STUB_LOG"
  [[ "$output" != *"Fix:"* ]]
}

@test "a8: _android_offer_install yes but the install fails -> '<name> did not install' and the apt fix" {
  offer_env
  export RUN_INSTALL_RC=3
  run -1 _android_offer_install "Install the thing?" "The thing" "Needed: thing" prep "pkg-a pkg-b" id-a < <(printf 'y\n')
  [[ "$output" == *"The thing did not install (see above)."* ]]
  [[ "$output" == *"Fix: Run: sudo apt install pkg-a pkg-b   then: rngr android --step prep"* ]]
}

@test "a8: _android_offer_install declined -> the refusal, the apt fix, nothing installed" {
  offer_env
  run -1 _android_offer_install "Install the thing?" "The thing" "Needed: thing" atak "apksigner" apksigner < <(printf 'n\n')
  [[ "$output" == *"Needed: thing"* ]]
  [[ "$output" == *"Fix: Run: sudo apt install apksigner   then: rngr android --step atak"* ]]
  run -1 grep -q '^run_install' "$STUB_LOG"
}

@test "a8: prep with something missing, accepted, install fails -> the Android tools fix" {
  export DPKG_STUB_INSTALLED="adb qrencode"
  offer_env
  export RUN_INSTALL_RC=3
  run -1 _step_prep < <(printf 'y\n')
  grep -qx 'run_install adb qrencode jq uad-ng' "$STUB_LOG"
  [[ "$output" == *"The Android tools did not install (see above)."* ]]
  [[ "$output" == *"sudo apt install adb android-sdk-platform-tools-common qrencode jq   then: rngr android --step prep"* ]]
}

@test "prep: UAD-NG missing (everything else there) -> offered, and a yes installs it through the catalog" {
  offer_env
  export DPKG_STUB_INSTALLED="adb android-sdk-platform-tools-common qrencode"
  rm -f "$HOME/.local/bin/uad-ng"
  run -0 _step_prep < <(printf 'y\n')
  [[ "$output" == *"Missing on this computer: uad-ng"* ]]
  grep -qx 'run_install adb qrencode jq uad-ng' "$STUB_LOG"
}

@test "prep: UAD-NG already there -> nothing is offered" {
  offer_env
  export DPKG_STUB_INSTALLED="adb android-sdk-platform-tools-common qrencode"
  run -0 _step_prep < /dev/null
  [[ "$output" != *"Missing on this computer"* ]]
  run -1 grep -q '^run_install' "$STUB_LOG"
}

@test "a8: obtainium install failure is quiet about the adb line and logs adb's answer" {
  moto_phone
  export ADB_STUB_INSTALL_FAIL=1
  run -1 android --step obtainium --files "$FILES" < /dev/null
  [[ "$output" == *"Obtainium did not install on the phone."* ]]
  [[ "$output" != *"did not install: "* ]]
  grep -q 'install -r .*obtainium-1.7.6-arm64-v8a.apk (exit ' "$XDG_STATE_HOME"/rngr/logs/*.log
  grep -q 'adb install said: ' "$XDG_STATE_HOME"/rngr/logs/*.log
}

@test "a8: restore <pkg> switched off by hand (not recorded) -> pm enable, never install-existing" {
  moto_phone
  ready
  printf 'com.huub.tiger\n' >> "$P/disabled"
  run -0 android --restore com.huub.tiger
  grep -q 'pm enable --user 0 com.huub.tiger' "$STUB_LOG"
  run -1 grep -q 'install-existing' "$STUB_LOG"
  run -1 grep -qx com.huub.tiger "$P/disabled"
  grep -qx com.huub.tiger "$ST/keep.txt"
}

@test "a8: restore <pkg> already on and not recorded -> nothing sent to the phone, kept by name" {
  moto_phone
  ready
  run -0 android --restore com.huub.tiger
  run -1 grep -q 'pm enable' "$STUB_LOG"
  run -1 grep -q 'install-existing' "$STUB_LOG"
  grep -qx com.huub.tiger "$ST/keep.txt"
}

@test "a8: restore <pkg> recorded but gone from the phone -> pm enable fails, the row stays, exit 1" {
  moto_phone
  ready
  run -0 android --step debloat < <(printf 'y\n')
  grep -vx com.huub.tiger "$P/packages" > "$P/p2"; mv "$P/p2" "$P/packages"
  run -1 android --restore com.huub.tiger
  [[ "$output" == *"Could not restore com.huub.tiger"* ]]
  run -1 grep -q 'install-existing' "$STUB_LOG"
  grep -qP '^com\.huub\.tiger\t' "$ST/removed.tsv"
}

# --- big phones: package lists over 128 KB ------------------------------------------
# Everything runs under pipefail. A reader that stops at its first match (grep -q, head,
# awk exit) used to leave the writer to die of SIGPIPE, so a match read as a failure once
# the list outgrew the pipe buffer, as a real phone's does.

# pad_phone <prefix> [off]: 6000 more installed apps <prefix>00001… after the phone's own
# (also switched off with "off"), so every package list is well over 128 KB. Pick a prefix
# that sorts after the apps a test looks for: the reader must stop early to show the bug.
pad_phone() {
  seq -f "$1%05g" 1 6000 > "$BATS_TEST_TMPDIR/pad"
  cat "$BATS_TEST_TMPDIR/pad" >> "$P/packages"
  [ "${2:-}" != off ] || cat "$BATS_TEST_TMPDIR/pad" >> "$P/disabled"
  [ "$(wc -c < "$P/packages")" -gt 131072 ]
}

@test "big phone: installed apps are found in a package list over 128 KB (defaults)" {
  moto_phone
  snapshot
  printf '%s\n' helium314.keyboard me.zhanghai.android.files org.mozilla.fennec_fdroid >> "$P/packages"
  sed -i 's|^secure default_input_method=.*|secure default_input_method=helium314.keyboard/.latin.LatinIME|' "$P/settings"
  printf 'org.mozilla.fennec_fdroid\n' > "$P/browser"
  pad_phone zz.pad.filler.app
  run -0 android --step defaults < /dev/null
  grep -qx defaults "$ST/steps"
}

@test "big phone: system modules, the Google plan and the Play services note over 128 KB" {
  moto_phone
  printf 'com.google.android.foo.mod\n' >> "$P/packages"
  printf 'com.google.android.foo.mod\n' > "$P/apexpkgs"
  pad_phone com.google.android.pad.app
  ready
  run -0 android --step debloat --dry-run
  [[ "$output" == *"Disabling Google Play services:"* ]]
  [ "$(cut -f1 "$ST/plan.tsv" | wc -c)" -gt 131072 ]
  inplan com.google.android.gms
  inplan com.google.android.pad.app06000
  run -1 inplan com.google.android.foo.mod
}

@test "big phone: switched-off apps are confirmed against a disabled list over 128 KB" {
  moto_phone
  pad_phone zz.pad.filler.app off
  ready
  run -0 android --step debloat < <(printf 'y\n')
  [[ "$output" != *"Kept by the phone"* ]]
  grep -qP '^com\.motorola\.bloat\.rec\tUAD-NG Recommended\t0\t[0-9]+\tdisable$' "$ST/removed.tsv"
  grep -qP '^com\.google\.android\.gms\t' "$ST/removed.tsv"
  grep -qx debloat "$ST/steps"
}

# no_bigfiles <cmd...>: run with every file capped at 100 KB (SIGXFSZ ignored, so a bigger
# write fails with EFBIG). A here-string over the pipe size then cannot get its temp file.
# (An unwritable TMPDIR alone does not do it: bash falls back to /tmp.)
no_bigfiles() { bash -c 'trap "" XFSZ; ulimit -f 100; exec "$@"' no_bigfiles "$@"; }

@test "big phone, no room for temp files: installed apps are still found (defaults)" {
  moto_phone
  snapshot
  printf '%s\n' helium314.keyboard me.zhanghai.android.files org.mozilla.fennec_fdroid >> "$P/packages"
  sed -i 's|^secure default_input_method=.*|secure default_input_method=helium314.keyboard/.latin.LatinIME|' "$P/settings"
  printf 'org.mozilla.fennec_fdroid\n' > "$P/browser"
  pad_phone zz.pad.filler.app
  run -0 no_bigfiles "$REPO_ROOT/bin/dispatch" android --step defaults < /dev/null
  grep -qx defaults "$ST/steps"
}

@test "big phone, no room for temp files: restore by name finds the app in the list" {
  moto_phone
  pad_phone zz.pad.filler.app
  run -0 no_bigfiles "$REPO_ROOT/bin/dispatch" android --restore com.google.android.apps.maps
  grep -q 'pm enable --user 0 com.google.android.apps.maps' "$STUB_LOG"
  run -1 grep -qx com.google.android.apps.maps "$P/disabled"
}

@test "batch confirm, no room for temp files: an app that is off is recorded, not 'kept by the phone'" {
  seq -f 'zz.pad.filler.app%05g' 1 6000 > "$BATS_TEST_TMPDIR/pad"
  run -0 no_bigfiles bash -c '
    set -Eeuo pipefail
    T="$2"
    for l in brand core ui state journal download catalog methods preflight runner upgrade identity \
             template radio modes harden menu keys updatecheck android; do source "$1/lib/$l.sh"; done
    xx_paths_init; log_init
    AND_DIR="$T/and"; mkdir -p "$AND_DIR"; AND_BATCH=10
    printf "com.bloat.one\tAmRRON list\n" > "$AND_DIR/plan.tsv"
    and_sh() { printf "ok\n"; }
    and_pkgs() { [ "${1:-}" = -d ] || return 0; printf "com.bloat.one\n"; cat "$T/pad"; }
    and_apply_plan
    printf "applied=%s failed=%s\n" "$AND_APPLY_OK" "$AND_APPLY_FAILED"' _ "$REPO_ROOT" "$BATS_TEST_TMPDIR"
  [[ "$output" == *"applied=1 failed=0"* ]]
  grep -q '^com\.bloat\.one'$'\t' "$BATS_TEST_TMPDIR/and/removed.tsv"
}

@test "restore: the switched-off list cannot be read -> stops, nothing restored, no record dropped" {
  moto_phone
  ready
  run -0 android --step debloat < <(printf 'y\n')
  cp "$ST/removed.tsv" "$BATS_TEST_TMPDIR/removed.before"
  [ -s "$BATS_TEST_TMPDIR/removed.before" ]
  : > "$STUB_LOG"
  export ADB_STUB_FAIL_CMD='*packages -d*'
  run -1 android --restore --all
  [[ "$output" == *"Fix:"* ]]
  cmp "$ST/removed.tsv" "$BATS_TEST_TMPDIR/removed.before"
  run -1 grep -q 'pm enable' "$STUB_LOG"
  run -1 android --restore com.motorola.bloat.rec
  cmp "$ST/removed.tsv" "$BATS_TEST_TMPDIR/removed.before"
}

@test "debloat: the switched-off list cannot be re-read after a good batch -> stops (lost), inflight kept" {
  moto_phone
  ready
  export ADB_STUB_FAIL_AFTER_DISABLE='*packages -d*'
  run -1 android --step debloat < <(printf 'y\n')
  [[ "$output" == *"Disabling stopped part way"* ]]
  [[ "$output" != *"Kept by the phone"* ]]
  [ -s "$ST/inflight.tsv" ]
  run -1 grep -qx debloat "$ST/steps"
}

@test "nocall: the station card says no callsign yet and has no Winlink address" {
  moto_phone
  mkdir -p "$XDG_CONFIG_HOME/rngr"
  printf 'XX_CALL=NOCALL\nXX_GRID=\nXX_NAME_OP=Pat\n' > "$XDG_CONFIG_HOME/rngr/user.conf"
  run -0 android --step copy < <(printf '\n')
  card="$P/fs/sdcard/Download/rngr/station-card.txt"
  grep -q 'Callsign: *none yet' "$card"
  grep -q 'Grid square: *not set' "$card"
  run -1 grep -q 'winlink.org' "$card"
}

# --- phone brand from the USB maker ID ------------------------------------------------

# usb_dev <name> <vendor id> <interface class>...: a fake sysfs USB device with one interface per class.
usb_dev() {
  local n="$1" vid="$2" d i=0
  shift 2
  d="$XX_SYSFS_DIR/bus/usb/devices/$n"
  mkdir -p "$d"
  printf '%s\n' "$vid" > "$d/idVendor"
  for c in "$@"; do
    mkdir -p "$d:1.$i"
    printf '%s\n' "$c" > "$d:1.$i/bInterfaceClass"
    i=$((i + 1))
  done
}

usb_setup() {
  export XX_SYSFS_DIR="$BATS_TEST_TMPDIR/sys"
  mkdir -p "$XX_SYSFS_DIR/bus/usb/devices"
  load_libs
  source "$REPO_ROOT/lib/android.sh"
}

@test "usb brand: one Samsung, Motorola or Pixel phone is named by its vendor ID" {
  usb_setup
  usb_dev 1-1 04e8 06
  run -0 and_usb_brand
  [ "$output" = samsung ]
  rm -r "$XX_SYSFS_DIR/bus/usb/devices"/*
  usb_dev 1-1 22b8 ff
  run -0 and_usb_brand
  [ "$output" = moto ]
  rm -r "$XX_SYSFS_DIR/bus/usb/devices"/*
  usb_dev 1-1 18D1 06
  run -0 and_usb_brand
  [ "$output" = pixel ]
}

@test "usb brand: a Samsung disk (only storage, keyboard or hub interfaces) is not a phone" {
  usb_setup
  usb_dev 1-1 04e8 08
  run -1 and_usb_brand
  usb_dev 1-2 04e8 03 09
  run -1 and_usb_brand
  usb_dev 1-3 04e8 08 06
  run -0 and_usb_brand
  [ "$output" = samsung ]
}

@test "usb brand: two phones, none, another maker or no USB list give no answer" {
  usb_setup
  run -1 and_usb_brand
  usb_dev 1-1 8087 e0
  run -1 and_usb_brand
  usb_dev 1-2 04e8 06
  usb_dev 1-3 04e8 06
  run -1 and_usb_brand
  rm -r "$XX_SYSFS_DIR/bus"
  run -1 and_usb_brand
}

@test "pick phone: a USB Samsung and yes sets the brand and skips the picker" {
  usb_setup
  : > "$P/devices"
  usb_dev 1-1 04e8 06
  run -0 android --step reset < <(printf 'y\n')
  [[ "$output" == *"Found a Samsung phone on USB. Is that the phone you are setting up?"* ]]
  [[ "$output" != *"Which phone are you setting up?"* ]]
  [[ "$output" == *"Volume Up"* ]]
}

@test "pick phone: a USB Samsung and no shows the picker" {
  usb_setup
  : > "$P/devices"
  usb_dev 1-1 04e8 06
  run -0 android --step reset < <(printf 'n\n7\n')
  [[ "$output" == *"Found a Samsung phone on USB"* ]]
  [[ "$output" == *"Which phone are you setting up?"* ]]
  [[ "$output" == *"Fastboot"* ]]
}

@test "pick phone: an authorized tested phone is found without any question" {
  usb_setup
  moto_phone
  usb_dev 1-1 22b8 06
  run -0 android --step reset < /dev/null
  [[ "$output" == *"Found your phone: "* ]]
  [[ "$output" != *"Which phone are you setting up?"* ]]
  [[ "$output" != *"on USB"* ]]
  [[ "$output" == *"Motorola:"* ]]
}

@test "pick phone: an authorized phone that is not a tested model is named with its brand" {
  usb_setup
  printf '%s\n' 'ro.product.model=Pixel 9' 'ro.product.manufacturer=Google' > "$P/props"
  run -0 android --step reset < /dev/null
  [[ "$output" == *"Found your phone: Pixel 9 (Google Pixel)"* ]]
  [[ "$output" != *"Which phone are you setting up?"* ]]
  [[ "$output" == *"Fastboot"* ]]
}

@test "pick phone: --model skips every kind of detection" {
  usb_setup
  usb_dev 1-1 04e8 06
  : > "$STUB_LOG"
  run -0 android --step reset --model moto-g-power-2026 < /dev/null
  [[ "$output" != *"Found"* ]]
  [[ "$output" != *"Tip:"* ]]
  run -1 grep -q 'adb' "$STUB_LOG"
}

@test "pick phone: nothing found shows the tip and the picker" {
  usb_setup
  : > "$P/devices"
  run -0 android --step reset < <(printf '8\n')
  [[ "$output" == *"Tip: plug the phone in by USB first and this question is skipped."* ]]
  [[ "$output" == *"Which phone are you setting up?"* ]]
  [[ "$output" == *"recovery steps"* ]]
}

@test "pick phone: --serial naming another phone is not identified over adb, and nothing stays selected" {
  usb_setup
  moto_phone
  run -0 android --step reset --serial OTHER12345 < <(printf '8\n')
  [[ "$output" != *"Found your phone: "* ]]
}

@test "pick phone: detection over adb leaves no phone selected (later steps still connect)" {
  usb_setup
  moto_phone
  offer_env
  AND_SERIAL=""; AND_DIR=""; AND_MODEL=""; AND_BRAND=""; AND_WANT_SERIAL=""
  _android_pick_model < /dev/null
  [ -n "$AND_MODEL" ]
  [ -z "$AND_SERIAL" ]
  [ -z "$AND_DIR" ]
}

# --- HeliBoard switched on by rngr ---------------------------------------------------

# heli_phone: HeliBoard was installed after the starting state; the stock keyboard is still the default.
heli_phone() {
  moto_phone
  snapshot
  printf '%s\n' helium314.keyboard me.zhanghai.android.files org.mozilla.fennec_fdroid >> "$P/packages"
  printf 'org.mozilla.fennec_fdroid\n' > "$P/browser"
  printf '%s\n' 'com.google.android.inputmethod.latin/com.android.inputmethod.latin.LatinIME' \
    'helium314.keyboard/helium314.keyboard.latin.LatinIME' > "$P/allimes"
}

@test "heliboard: installed and not the default -> ime enable and set use the id from ime list, step passes" {
  heli_phone
  run -0 android --step defaults < /dev/null
  [[ "$output" == *"HeliBoard switched on and set as the keyboard"* ]]
  grep -qx 'adb -s STUB0001 shell ime list -a -s' "$STUB_LOG"
  grep -qx 'adb -s STUB0001 shell ime enable helium314.keyboard/helium314.keyboard.latin.LatinIME' "$STUB_LOG"
  grep -qx 'adb -s STUB0001 shell ime set helium314.keyboard/helium314.keyboard.latin.LatinIME' "$STUB_LOG"
  grep -qx 'secure default_input_method=helium314.keyboard/helium314.keyboard.latin.LatinIME' "$P/settings"
  grep -qx defaults "$ST/steps"
}

@test "heliboard: ime set failing -> the manual instructions are shown" {
  heli_phone
  export ADB_STUB_FAIL_CMD='ime set*'
  run -1 android --step defaults < <(printf '3\n')
  [[ "$output" == *"could not be switched on from this computer"* ]]
  [[ "$output" == *"turn HeliBoard on"* ]]
  run -1 grep -qx defaults "$ST/steps"
}

@test "heliboard: not installed -> no ime commands, and the user is only told to install it" {
  moto_phone
  snapshot
  run -1 android --step defaults < <(printf '3\n')
  [[ "$output" == *"Install HeliBoard with Obtainium"* ]]
  [[ "$output" != *"Settings > System > Keyboard"* ]]
  run -1 grep -q 'shell ime \(enable\|set\)' "$STUB_LOG"
  run -1 grep -q 'ime list -a' "$STUB_LOG"
}

@test "heliboard: already the default -> no ime commands" {
  repl_phone keyboard browser files
  snapshot
  run -0 android --step defaults < /dev/null
  run -1 grep -q 'shell ime \(enable\|set\)' "$STUB_LOG"
}

@test "fennec only: no user-facing text names Privacy Browser" {
  run -1 grep -n 'Privacy Browser' "$REPO_ROOT/cmd/android.sh" "$REPO_ROOT/lib/android.sh" "$REPO_ROOT/README.md" "$REPO_ROOT/docs/hardware-test.md"
}

# --- AmRRON PGP keys always copied, opened in OpenKeychain ------------------------------

pgp_keys() {
  export XX_ANDROID_KEYS_DIR="$BATS_TEST_TMPDIR/keys"
  mkdir -p "$XX_ANDROID_KEYS_DIR"
  printf '%s\n' '-----BEGIN PGP PUBLIC KEY BLOCK-----' 'x' > "$XX_ANDROID_KEYS_DIR/a.asc"
  printf '%s\n' '-----BEGIN PGP PUBLIC KEY BLOCK-----' 'y' > "$XX_ANDROID_KEYS_DIR/b.asc"
}

@test "copy: PGP keys are pushed without being offered as a choice" {
  moto_phone
  pgp_keys
  run -0 android --step copy < <(printf '\n')
  [[ "$output" != *") AmRRON public PGP keys"* ]]
  grep -qx '/sdcard/Download/rngr/pgp-keys/a.asc' "$P/pushed"
  grep -qx '/sdcard/Download/rngr/pgp-keys/b.asc' "$P/pushed"
}

@test "copy: keys are pushed even when nothing else is picked" {
  moto_phone
  pgp_keys
  run -0 android --step copy < <(printf '0\n')
  grep -qx '/sdcard/Download/rngr/pgp-keys/a.asc' "$P/pushed"
}

@test "copy: OpenKeychain absent -> instructions only, no am start" {
  moto_phone
  pgp_keys
  run -0 android --step copy < <(printf '\n')
  [[ "$output" == *"In OpenKeychain: the + button"* ]]
  [[ "$output" == *"PGPony"* ]]
  [ ! -e "$P/am-started" ]
}

@test "copy: OpenKeychain installed -> its import screen is opened for each key" {
  moto_phone
  pgp_keys
  printf 'org.sufficientlysecure.keychain\n' >> "$P/packages"
  run -0 android --step copy < <(printf '\n1\n1\n')
  grep -qx 'am start -a android.intent.action.VIEW -d file:///sdcard/Download/rngr/pgp-keys/a.asc -p org.sufficientlysecure.keychain' "$P/am-started"
  grep -qx 'am start -a android.intent.action.VIEW -d file:///sdcard/Download/rngr/pgp-keys/b.asc -p org.sufficientlysecure.keychain' "$P/am-started"
  [[ "$output" != *"the + button"* ]]
  [[ "$output" == *"PGPony"* ]]
}

@test "copy: OpenKeychain installed but am start fails -> manual instructions" {
  moto_phone
  pgp_keys
  printf 'org.sufficientlysecure.keychain\n' >> "$P/packages"
  export ADB_STUB_FAIL_CMD='am start*'
  run -0 android --step copy < <(printf '\n')
  [[ "$output" == *"In OpenKeychain: the + button"* ]]
}

@test "copy: OpenKeychain showed an error -> manual instructions, no more keys opened" {
  moto_phone
  pgp_keys
  printf 'org.sufficientlysecure.keychain\n' >> "$P/packages"
  run -0 android --step copy < <(printf '\n2\n')
  [[ "$output" == *"In OpenKeychain: the + button"* ]]
  run -1 grep -q 'b.asc' "$P/am-started"
}

# --- Google Play-only apps through Aurora Store -----------------------------------------

obtainium_phone() {
  moto_phone
  printf 'obtainium-1.7.6-arm64-v8a.apk\tdev.imranr.obtainium\n' > "$P/apkmap"
  printf '{"apps":[]}\n' > "$FILES/obtainium-presets.json"
}

@test "recommended: Aurora present -> each missing app opens on its Aurora page, an installed one is skipped" {
  obtainium_phone
  printf '%s\n' com.aurora.store com.nxp.nfc.tagwriter >> "$P/packages"
  run -0 android --step obtainium --files "$FILES" < <(printf '3\n')
  grep -qx 'am start -a android.intent.action.VIEW -d market://details?id=com.liamcottle.meshcore.android -p com.aurora.store' "$P/am-started"
  [[ "$output" == *"NXP TagWriter is already installed"* ]]
  [[ "$output" == *"Skipped MeshCore"* ]]
  run -1 grep -q 'tagwriter' "$P/am-started"
  grep -qx obtainium "$ST/steps"
}

@test "recommended: check again says not installed yet, then skip works" {
  obtainium_phone
  printf '%s\n' com.aurora.store com.nxp.nfc.tagwriter >> "$P/packages"
  run -0 android --step obtainium --files "$FILES" < <(printf '1\n3\n')
  [[ "$output" == *"MeshCore is not installed yet"* ]]
  grep -qx obtainium "$ST/steps"
}

@test "recommended: Aurora's first-launch note, the search hint, and the three choices" {
  obtainium_phone
  printf '%s\n' com.aurora.store com.nxp.nfc.tagwriter >> "$P/packages"
  run -0 android --step obtainium --files "$FILES" < <(printf '3\n')
  [[ "$output" == *"The first time, Aurora Store asks for some permissions and a sign-in. Allow them and choose Anonymous."* ]]
  [[ "$output" == *"Or search Aurora Store for MeshCore."* ]]
  [[ "$output" == *"Check again"*"Open the page again"*"Skip this app"* ]]
  [ "$(grep -c 'The first time, Aurora Store' <<< "$output")" -eq 1 ]
}

@test "recommended: Open the page again re-sends the intent and stays in the loop; then Check again succeeds" {
  obtainium_phone
  printf '%s\n' com.aurora.store com.nxp.nfc.tagwriter >> "$P/packages"
  # 2 = open the page again; once the intent was sent a second time the app "appears" on
  # the phone, then 1 = check again. The answers are fed in step with the stub's record.
  answers() {
    local i
    printf '2\n'
    for i in $(seq 200); do
      [ "$(grep -c 'id=com.liamcottle.meshcore.android' "$P/am-started" 2>/dev/null)" -ge 2 ] && break
      sleep 0.05
    done
    printf 'com.liamcottle.meshcore.android\n' >> "$P/packages"
    printf '1\n'
  }
  run -0 android --step obtainium --files "$FILES" < <(answers)
  [ "$(grep -c 'market://details?id=com.liamcottle.meshcore.android -p com.aurora.store' "$P/am-started")" -eq 2 ]
  [[ "$output" == *"MeshCore is installed."* ]]
  grep -qx obtainium "$ST/steps"
}

@test "recommended: Aurora absent -> one note, no am start, step still passes" {
  obtainium_phone
  run -0 android --step obtainium --files "$FILES" < /dev/null
  [[ "$output" == *"add Aurora Store in Obtainium"* ]]
  [[ "$output" == *"gitlab.com/AuroraOSS/AuroraStore"* ]]
  [ ! -e "$P/am-started" ]
  grep -qx obtainium "$ST/steps"
}

@test "recommended: a bad package name in the tsv is refused and never reaches adb" {
  obtainium_phone
  printf '%s\n' com.aurora.store >> "$P/packages"
  printf 'bad;rm -rf /\tEvil\tx\ncom.good.app\tGood\tok\n' > "$BATS_TEST_TMPDIR/rec.tsv"
  export XX_ANDROID_RECOMMENDED="$BATS_TEST_TMPDIR/rec.tsv"
  run -0 android --step obtainium --files "$FILES" < <(printf '2\n')
  [[ "$output" == *"invalid package name"* ]]
  run -1 grep -q 'rm -rf' "$STUB_LOG"
  grep -q 'com.good.app' "$P/am-started"
}

@test "recommended: recommended.tsv has the two Play-only apps with valid package names" {
  grep -q '^com.liamcottle.meshcore.android	MeshCore	' "$REPO_ROOT/config/android/recommended.tsv"
  grep -q '^com.nxp.nfc.tagwriter	NXP TagWriter	' "$REPO_ROOT/config/android/recommended.tsv"
}
