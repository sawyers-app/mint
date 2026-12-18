# shellcheck shell=bash
# shellcheck disable=SC2034  # the AND_* settings and results here are read by cmd/android.sh
# Android helpers for `amrron android`: one phone over ADB, its package lists, the
# debloat plan and its undo. Sourced by cmd/android.sh (after core, ui, download).
#
# Per-phone files live in $XX_STATE_DIR/android/<sha256 of serial>/ (AND_DIR):
#   serial                the phone's serial, as adb reports it
#   atak-cert.txt         signing-certificate SHA-256 of the ATAK-CIV APK that was installed
#   steps                 finished steps, one name per line
#   build.txt model.txt   build fingerprint and model at the starting state
#   packages-before.txt   packages for user 0 at the starting state (never overwritten)
#   system-before.txt disabled-before.txt
#   plan.tsv              the last debloat plan: package<TAB>reason<TAB>system|user
#   apks/<package>/       saved APKs of non-system apps in the plan (restore reinstalls them)
#   inflight.tsv          the batch being removed right now (an interrupted run leaves it)
#   removed.tsv           package<TAB>reason<TAB>was-disabled(0|1)<TAB>epoch: what undo restores
#   keep.txt              packages brought back by name: later debloat runs leave them alone
#   packages-after.txt    packages after the last debloat
#
# Removal is `pm uninstall -k --user 0`: the app is taken away for the phone's user but
# stays on the system partition, so `cmd package install-existing` brings it back and a
# factory reset restores everything.

# --- Pinned sources (https only, checked by sha256 / commit) ---------------------------
# UAD-NG package list (GPL-3.0, Universal Debloater Alliance), fetched at run time and
# never copied into this repo. Commit of 2026-11-05 on main.
AND_UAD_COMMIT=31e3dea4546c9b05eb975474d30ea7c88fd0b930
AND_UAD_URL="https://raw.githubusercontent.com/Universal-Debloater-Alliance/universal-android-debloater-next-generation/$AND_UAD_COMMIT/resources/assets/uad_lists.json"
# XX_ANDROID_*_SHA256: test hooks only (tests serve small fixtures in place of the real files).
AND_UAD_SHA256="${XX_ANDROID_UAD_SHA256:-69e3e7f33a64f165217a58bb426aada13385f5427a5123e34d31041416f593a6}"
# Obtainium (GPL-3.0) from its official GitHub release; arm64 build (every supported phone is arm64).
AND_OBTAINIUM_VER=1.7.6
AND_OBTAINIUM_URL="https://github.com/ImranR98/Obtainium/releases/download/v$AND_OBTAINIUM_VER/app-arm64-v8a-release.apk"
AND_OBTAINIUM_SHA256="${XX_ANDROID_OBTAINIUM_SHA256:-0e15ab30650e7b6ef9166e2b81cc09251009fb2430b8544c9d78fdd4819c9010}"
AND_OBTAINIUM_PKG=dev.imranr.obtainium
# Google's official Test DPC provisioning payload, verbatim from the TestDPC README
# ("QR code provisioning"), github.com/googlesamples/android-testdpc at commit
# e027da9bd9d88e9de77b4180b9457e72747bc374. The phone downloads Test DPC from Google itself.
AND_TESTDPC_PKG=com.afwsamples.testdpc
AND_TESTDPC_QR='{"android.app.extra.PROVISIONING_DEVICE_ADMIN_COMPONENT_NAME":"com.afwsamples.testdpc/com.afwsamples.testdpc.DeviceAdminReceiver","android.app.extra.PROVISIONING_DEVICE_ADMIN_SIGNATURE_CHECKSUM":"gJD2YwtOiWJHkSMkkIfLRlj-quNqG1fb6v100QmzM9w=","android.app.extra.PROVISIONING_DEVICE_ADMIN_PACKAGE_DOWNLOAD_LOCATION":"https://testdpc-latest-apk.appspot.com"}'
AND_ATAK_PKG=com.atakmap.app.civ
# ATAK-CIV signing certificate (SHA-256), signer "O=ATAK Development Group". Taken from the
# 5.6.0.18 APK AmRRON distributes. Its SHA-1, c0e15e42bcaf34ba09eb57ec687a587502a2d44f, is
# the signer fingerprint Exodus Privacy reports for the Google Play ATAK-CIV builds
# (reports.exodus-privacy.eu.org/en/reports/488748/ and /420554/): the same key as Play,
# which is also why Aurora Store can update it. A different certificate is refused.
AND_ATAK_CERT=${XX_ANDROID_ATAK_CERT:-94cf4bac08acfd8a90ddfce88f5772215ae0639833d5dd8bfe3fd6819c8961da}
# ATAK plugins: config/android/atak-plugins.tsv pins each one (release URL, sha256, package,
# the ATAK version it is built for). Every one is signed with TAK's shared third-party key,
# "CN=TAK Product Center ATAK Untrusted Plugin Release, O=TAK": certificate SHA-256 below.
AND_PLUGIN_CERT=${XX_ANDROID_PLUGIN_CERT:-f24a38057275fcecf67be975ab803d12f75dc23581bef69cba9eb03a15bb8c17}
AND_PLUGINS_TSV=${XX_ANDROID_PLUGINS:-}
# Names that look like calling, SIM or emergency-alert parts (see and_build_plan).
AND_TEL_GUARD='ims|telephony|carrierconfig|emergency|iwlan|qualifiednetworks|\.stk|simapp|simtoolkit|cellbroadcast|dialer|incallui|\.phone($|\.)|\.server\.telecom|euicc'
# Google-named parts of Android itself (module APKs, their overlays and resources): kept.
AND_GOOGLE_SYSTEM='^com\.google\.(mainline\.|RilConfigService$|android\.(overlay\.|carrierlocation$|.*\.module$|.*\.resources$|.*\.rro|.*\.overlay$|.*modulemetadata$|ext\.|.*networkstack|.*captiveportallogin$|.*tethering|.*permissioncontroller$|.*packageinstaller$|.*documentsui$|.*adservices|.*sdksandbox|.*ondevicepersonalization|.*federatedcompute|.*rkpdapp$|.*healthconnect|.*safetycenter|.*appsearch|.*configinfrastructure|.*uwb|.*bluetooth$|.*media\.swcodec|.*providers\.media|.*mediaprovider|.*os\.statsd|.*sdkext|.*wifi\.|.*hotspot2|.*virtualmachine|.*art$|.*apex))'
AND_BATCH=25

AND_SERIAL=""
AND_DIR=""

and_conf_dir() { printf '%s\n' "${XX_ANDROID_CONF_DIR:-$XX_REPO_DIR/config/android}"; }

# and_fail <problem> <fix>: print the problem and a "Fix:" line on stderr; return 1.
and_fail() {
  log_error "$1"
  printf 'Fix: %s\n' "$2" >&2
  _log_write INFO "Fix: $2"
  return 1
}

and_valid_pkg() { [[ "${1:-}" =~ ^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$ ]]; }
# and_valid_serial <serial>: the one check for every serial, typed or reported by adb.
and_valid_serial() {
  case "${1:-}" in ''|.|..|*/*) return 1 ;; esac
  [[ "$1" =~ ^[A-Za-z0-9._:-]+$ ]]
}

# and_serial_dir <serial>: the phone's state folder. Named by the serial's sha256, so
# nothing in the path comes from the device; the readable serial is kept in <dir>/serial.
and_serial_dir() {
  local h
  h="$(printf '%s' "$1" | sha256sum)" || return 1
  printf '%s/android/%s\n' "$XX_STATE_DIR" "${h%% *}"
}

# and_use_serial <serial>: validate, then set AND_SERIAL and AND_DIR (created).
and_use_serial() {
  if ! and_valid_serial "$1"; then
    and_fail "The phone reported a serial number that cannot be used safely: '$1'." \
      "Unplug other Android devices and network ADB connections (adb disconnect), plug the phone in by USB, then run the command again."
    return 1
  fi
  AND_SERIAL="$1"
  AND_DIR="$(and_serial_dir "$1")" || { log_error "Could not compute the phone's folder name."; return 1; }
  mkdir -p "$AND_DIR" || { log_error "Could not create $AND_DIR. Check free disk space."; return 1; }
  [ -f "$AND_DIR/serial" ] || printf '%s\n' "$1" > "$AND_DIR/serial" \
    || { log_error "Could not write to $AND_DIR. Check free disk space."; return 1; }
}

# _and_list_file <file>: the package names in a list file (comments and blanks dropped).
_and_list_file() {
  [ -f "$1" ] || return 0
  sed -e 's/#.*//' -e 's/[[:space:]]//g' "$1" | grep -v '^$' || [ $? -eq 1 ]
}

# --- Talking to the phone ---------------------------------------------------------------

# and_devices: "serial<TAB>state" for each phone adb sees (state: device, unauthorized,
# offline, no, ...).
and_devices() {
  local out
  out="$(adb devices 2>&1)" || {
    log_error "adb could not list phones: $out"
    return 1
  }
  printf '%s\n' "$out" | tr -d '\r' | awk 'NR > 1 && NF >= 2 && $1 !~ /^\*/ { print $1 "\t" $2 }'
}

# and_connect [serial]: wait (up to XX_ANDROID_WAIT seconds, default 300) for exactly one
# authorized phone, or the named one. Sets AND_SERIAL and AND_DIR.
and_connect() {
  local want="${1:-}" list n state="" said="" wait="${XX_ANDROID_WAIT:-300}" deadline found=""
  deadline=$((SECONDS + wait))
  while :; do
    list="$(and_devices)" || return 1
    if [ -n "$want" ]; then
      state="$(printf '%s\n' "$list" | awk -F'\t' -v s="$want" '$1 == s { print $2; exit }')"
      [ -n "$state" ] || state=none
    else
      n="$(printf '%s\n' "$list" | grep -c . || [ $? -eq 1 ])"
      if [ "$n" -gt 1 ]; then
        log_error "More than one phone is connected: $(printf '%s\n' "$list" | cut -f1 | tr '\n' ' ')"
        printf 'Fix: unplug the other phones, or pick one with --serial <serial>, for example: %s android --serial %s\n' \
          "$XX_PREFIX" "$(printf '%s\n' "$list" | head -n 1 | cut -f1)" >&2
        return 1
      fi
      if [ "$n" -eq 1 ]; then
        found="$(printf '%s\n' "$list" | cut -f1)"
        state="$(printf '%s\n' "$list" | cut -f2)"
      else
        state=none
      fi
    fi
    if [ "$state" = device ]; then
      and_use_serial "${want:-$found}" || return 1
      log_info "Using phone $AND_SERIAL"
      return 0
    fi
    if [ "$state" != "$said" ]; then
      case "$state" in
        unauthorized) ui_note "The phone is connected. Unlock it and tap Allow on the 'Allow USB debugging?' question (tick 'Always allow from this computer')." ;;
        none) ui_note "Waiting for the phone. Plug it in with a USB data cable and unlock it." ;;
        *) ui_note "The phone shows as '$state'. Unplug it and plug it back in." ;;
      esac
      said="$state"
    fi
    if [ "$SECONDS" -ge "$deadline" ]; then
      case "$state" in
        unauthorized) and_fail "The phone has not allowed this computer yet (it shows as unauthorized)." \
          "Unlock the phone and tap Allow on 'Allow USB debugging?'. No question on screen? Unplug the cable, plug it back in, then run the command again." ;;
        none) and_fail "No phone was found over USB${want:+ with serial $want}." \
          "Use a USB data cable (some cables only charge), unlock the phone, turn on USB debugging (${XX_PREFIX} android --step usb), then run the command again." ;;
        no) and_fail "Linux does not let your user talk to the phone (no permissions)." \
          "Run: sudo apt install android-sdk-platform-tools-common   then unplug the phone, plug it back in and run the command again." ;;
        *) and_fail "The phone shows as '$state' and cannot be used right now." \
          "Unplug the phone, plug it back in, unlock it, then run the command again." ;;
      esac
      return 1
    fi
    sleep 2
  done
}

# and_sh <command line>: run one shell line on the phone; print its output without CRs.
# Every value in the line has been checked (package names, fixed paths) by the caller.
and_sh() {
  local out rc=0
  out="$(adb -s "$AND_SERIAL" shell "$1" < /dev/null 2>&1)" || rc=$?
  _log_write CMD "adb -s $AND_SERIAL shell $1 (exit $rc)"
  [ -z "$out" ] || printf '%s\n' "${out//$'\r'/}"
  return "$rc"
}

and_getprop() { and_sh "getprop $1"; }

# and_setting <namespace> <key>: print the setting ("null" when unset).
and_setting() { and_sh "settings get $1 $2"; }

# and_pkgs [-s|-d|-3]: sorted package names installed for user 0. rc 1 when unreadable.
and_pkgs() {
  local out
  out="$(and_sh "pm list packages ${1:+$1 }--user 0")" || {
    log_error "Could not read the phone's app list: $out"
    return 1
  }
  printf '%s\n' "$out" | sed -n 's/^package://p' | LC_ALL=C sort -u
}

# and_has_pkg <package>: 0 installed, 1 not installed, 2 the app list could not be read.
and_has_pkg() {
  local l
  l="$(and_pkgs)" || return 2
  printf '%s\n' "$l" | grep -qxF -- "$1"
}

# _and_resolved_pkg <resolve-activity args>: package of the app that answers, or nothing
# when no default has been picked. rc 1 when the phone could not be asked.
_and_resolved_pkg() {
  local out last
  out="$(and_sh "cmd package resolve-activity --brief --user 0 $1")" || return 1
  last="$(printf '%s\n' "$out" | tail -n 1)"
  case "$last" in
    */*) last="${last%%/*}" ;;
    *) return 0 ;;
  esac
  # "android" is the chooser: no default app has been picked yet.
  [ "$last" = android ] || printf '%s\n' "$last"
}
and_browser_pkg() { _and_resolved_pkg "-a android.intent.action.VIEW -c android.intent.category.BROWSABLE -d https://example.com"; }

# and_ime_pkg: package of the default keyboard. rc 1 when unreadable or not set.
and_ime_pkg() {
  local v
  v="$(and_setting secure default_input_method)" || return 1
  case "$v" in */*) printf '%s\n' "${v%%/*}" ;; *) return 1 ;; esac
}

# --- What must never be removed, read live from the phone. Each reader fails closed:
# rc 1 (and no output to trust) when the phone could not be asked.

# and_ime_pkgs: the default keyboard and every enabled keyboard.
# Gboard is the exception: it is protected only while it is the default keyboard (the
# maintainer's "everything Google goes" once a replacement keyboard is active).
and_ime_pkgs() {
  local out def
  def="$(and_ime_pkg)" || return 1
  printf '%s\n' "$def"
  out="$(and_sh "ime list -s")" || return 1
  printf '%s\n' "$out" | awk -F/ -v d="$def" 'NF >= 2 && !($1 == "com.google.android.inputmethod.latin" && d != $1) { print $1 }'
}

# and_module_pkgs: packages that live inside an APEX (Android system modules, updated by
# Google Play system updates). `pm list packages -f` shows their path under /apex/.
and_module_pkgs() {
  local out
  out="$(and_sh "pm list packages -f --user 0")" || return 1
  printf '%s\n' "$out" | grep -q '^package:' || return 1
  printf '%s\n' "$out" | sed -n 's|^package:/apex/.*=\([A-Za-z0-9_.]*\)$|\1|p'
}

# and_home_pkgs: the default home screen and every app that can be the home screen.
and_home_pkgs() {
  local out pkgs
  _and_resolved_pkg "-a android.intent.action.MAIN -c android.intent.category.HOME" || return 1
  out="$(and_sh "cmd package query-activities --brief --user 0 -a android.intent.action.MAIN -c android.intent.category.HOME")" || return 1
  pkgs="$(printf '%s\n' "$out" | awk -F/ 'NF >= 2 && $1 !~ /[[:space:]=]/ { print $1 }')"
  [ -n "$pkgs" ] || return 1   # every phone has a home screen: none found means a bad read
  printf '%s\n' "$pkgs"
}

# and_dialer_pkgs: the phone app (DIALER role holder) and the system dialer. Telecom uses
# them to show emergency calls.
# rc 1 unless at least one valid package that is installed comes back.
and_dialer_pkgs() {
  local a b inst found
  a="$(and_sh "cmd role get-role-holders --user 0 android.app.role.DIALER")" || return 1
  b="$(and_sh "telecom get-system-dialer")" || return 1
  inst="$(and_pkgs)" || return 1
  # telecom answers "ComponentInfo{pkg/cls}" on some builds: take what is before the "/".
  found="$(printf '%s\n%s\n' "$a" "$b" | tr -s ';, {}' '\n' | sed 's|/.*||' \
    | grep -xE '[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+' | sort -u | grep -xFf <(printf '%s\n' "$inst"))" || return 1
  [ -n "$found" ] || return 1
  printf '%s\n' "$found"
}

# and_sms_pkgs: the default SMS app (texts to 911 go through it): the SMS role holder, else
# the sms_default_application setting. A phone with telephony must answer with one;
# a device without telephony (Wi-Fi only) may have none. rc 1 when unreadable.
# (Android 9 and older have no role service: the debloat step needs Android 10 or newer.)
and_sms_pkgs() {
  local out feat
  local re='^[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z0-9_]+)+$'
  out="$(and_sh "cmd role get-role-holders --user 0 android.app.role.SMS")" || return 1
  out="$(printf '%s\n' "$out" | tr -s ';, ' '\n' | grep -E "$re")" || out=""
  if [ -z "$out" ]; then
    out="$(and_setting secure sms_default_application)" || return 1
    out="$(printf '%s\n' "$out" | grep -E "$re")" || out=""
  fi
  if [ -z "$out" ]; then
    feat="$(and_sh "pm list features")" || return 1
    printf '%s\n' "$feat" | grep -q '^feature:' || return 1
    printf '%s\n' "$feat" | grep -qx 'feature:android.hardware.telephony' && return 1
    return 0
  fi
  printf '%s\n' "$out"
}

# and_overlay_pkgs: every package the phone lists as an overlay (RROs change how system
# apps look and behave; removing one can crash Settings). Every phone has some: none
# found counts as a bad read.
and_overlay_pkgs() {
  local out pkgs
  out="$(and_sh "cmd overlay list --user 0")" || return 1
  pkgs="$(printf '%s\n' "$out" | sed -n 's/^[[:space:]]*\(\[.\]\|---\)[[:space:]]*\([A-Za-z0-9_.]*\).*/\2/p')"
  [ -n "$pkgs" ] || return 1
  printf '%s\n' "$pkgs"
}

# and_webview_pkg: the WebView package in use (can be Chrome on some builds).
and_webview_pkg() {
  local out p
  out="$(and_sh "dumpsys webviewupdate")" || return 1
  p="$(printf '%s\n' "$out" | sed -n 's/.*Current WebView package (name, version): (\([^,)]*\),.*/\1/p' | head -n 1)"
  and_valid_pkg "$p" || return 1
  printf '%s\n' "$p"
}

# --- Steps progress -----------------------------------------------------------------------

and_step_done() { [ -n "$AND_DIR" ] && [ -f "$AND_DIR/steps" ] && grep -qxF -- "$1" "$AND_DIR/steps"; }
and_mark_done() {
  and_step_done "$1" && return 0
  printf '%s\n' "$1" >> "$AND_DIR/steps" || { log_error "Could not save progress in $AND_DIR/steps. Check free disk space."; return 1; }
}

# --- Models -----------------------------------------------------------------------------

# and_model_rows: the non-comment rows of models.tsv.
and_model_rows() { grep -v '^#' "$(and_conf_dir)/models.tsv" | grep -v '^[[:space:]]*$' || [ $? -eq 1 ]; }

# and_model_field <key> <brand|match|lists|name>
and_model_field() {
  local col
  case "$2" in brand) col=2 ;; match) col=3 ;; lists) col=4 ;; name) col=5 ;; *) return 2 ;; esac
  and_model_rows | awk -F'\t' -v k="$1" -v c="$col" '$1 == k { print $c; found = 1; exit } END { exit !found }'
}

# and_model_detect: print the key of the connected phone's model; rc 1 if unknown, rc 2
# if the phone could not be asked (never guess "untested" from a failed read).
and_model_detect() {
  local key match v prop
  while IFS=$'\t' read -r key _ match _ _; do
    for prop in ro.product.model ro.boot.hardware.sku ro.product.vendor.model; do
      v="$(and_getprop "$prop")" || return 2
      [ -n "$v" ] || continue
      if printf '%s\n' "$v" | grep -Eiq -- "$match"; then
        printf '%s\n' "$key"
        return 0
      fi
    done
  done < <(and_model_rows)
  return 1
}

# --- Debloat plan -----------------------------------------------------------------------

# and_uad_fetch: print the path of the pinned UAD-NG list (downloaded and checked).
and_uad_fetch() {
  local f rc=0
  f="$(dl_fetch "$AND_UAD_URL" "$AND_UAD_SHA256" "uad_lists-${AND_UAD_COMMIT:0:12}.json")" || rc=$?
  if [ "$rc" -ne 0 ]; then
    and_fail "Could not get UAD-NG's package list (see the message above)." \
      "Check the internet connection on this computer, then run: ${XX_PREFIX} android --step debloat"
    return 1
  fi
  printf '%s\n' "$f"
}

# and_uad_levels <file>: "package<TAB>removal level<TAB>neededBy (comma-separated)" for
# every package in the UAD-NG list.
and_uad_levels() {
  command -v jq >/dev/null 2>&1 || {
    and_fail "jq is needed to read UAD-NG's package list and was not found." "Run: sudo apt install jq   then try again."
    return 1
  }
  jq -r 'to_entries[] | select(.value | type == "object")
    | "\(.key)\t\(.value.removal // "")\t\((.value.neededBy // []) | map(tostring) | join(","))"' "$1" || {
    and_fail "UAD-NG's package list could not be read." "Run the command again; if it repeats, report it."
    return 1
  }
}

# _and_live_protect <tmp file>: append everything read live that must stay; rc 1 (after
# telling the user) if any of it could not be read. Nothing is removed on a bad read.
_and_live_protect() {
  local out="$1" what fn
  for fn in and_ime_pkgs:keyboard and_home_pkgs:"home screen" and_dialer_pkgs:"phone (dialer) app" and_sms_pkgs:"text messaging app" and_webview_pkg:"WebView" and_module_pkgs:"system modules" and_overlay_pkgs:"overlay packages"; do
    what="${fn#*:}"; fn="${fn%%:*}"
    if ! "$fn" >> "$out"; then
      and_fail "Could not read which $what the phone uses, so nothing was removed (removing it could break the phone)." \
        "Keep the phone unlocked and plugged in, then run: ${XX_PREFIX} android --step debloat"
      return 1
    fi
  done
}

# and_build_plan <model key or ""> : write $AND_DIR/plan.tsv (package<TAB>reason<TAB>system|user).
# Targets: UAD-NG Recommended + Advanced, then the model's extra lists, keeping only what is
# installed now. Never: protected.list, every enabled keyboard, every home app, the phone
# app, the WebView in use, anything installed after the starting state, anything UAD-NG
# marks Unsafe, apps brought back by name, and anything UAD-NG says a staying app needs.
and_build_plan() {
  local model="$1" uad levels conf lists l tmp
  conf="$(and_conf_dir)"
  uad="$(and_uad_fetch)" || return 1
  tmp="$(mktemp -d "$XX_CACHE_DIR/android-plan.XXXXXX")" || { log_error "Could not make a temporary folder. Free some disk space."; return 1; }
  levels="$tmp/levels"
  and_uad_levels "$uad" > "$levels" || { rm -rf "$tmp"; return 1; }
  if ! and_pkgs > "$tmp/installed" || ! and_pkgs -d > "$tmp/disabled" || ! and_pkgs -s > "$tmp/system"; then
    rm -rf "$tmp"
    and_fail "Could not read the phone's app lists, so nothing was removed." "Keep the phone unlocked and plugged in, then run: ${XX_PREFIX} android --step debloat"
    return 1
  fi
  : > "$tmp/live"
  _and_live_protect "$tmp/live" || { rm -rf "$tmp"; return 1; }
  {
    _and_list_file "$conf/protected.list"
    cat "$tmp/live"
    LC_ALL=C comm -13 "$AND_DIR/packages-before.txt" "$tmp/installed"   # added since the starting state
    awk -F'\t' '$2 == "Unsafe" { print $1 }' "$levels"
    [ ! -f "$AND_DIR/keep.txt" ] || cat "$AND_DIR/keep.txt"   # brought back by name
  } | sort -u > "$tmp/protected"
  # Candidates with their reason; the first reason given for a package wins.
  {
    awk -F'\t' '$2 == "Recommended" || $2 == "Advanced" { print $1 "\tUAD-NG " $2 }' "$levels"
    if [ -n "$model" ]; then
      lists="$(and_model_field "$model" lists)" || lists=""
      for l in ${lists//,/ }; do
        _and_list_file "$conf/$l.list" | awk -v r="$l" '{ print $1 "\t" (r == "galaxy-store" ? "Galaxy Store" : "AmRRON list") }'
      done
    fi
    # Everything Google (the maintainer's decision, every phone): the protections above
    # and the guards below keep what Android itself needs.
    # UAD-NG Expert ones ("may break things") are left out, except the three the maintainer
    # named: Play services, Google Services Framework and the Play Store.
    grep -E '^(com\.google\.|com\.android\.vending$)' "$tmp/installed" | awk -v L="$levels" '
      BEGIN { while ((getline l < L) > 0) { split(l, f, "\t"); lvl[f[1]] = f[2] } }
      $1 == "com.google.android.gms" || $1 == "com.google.android.gsf" || $1 == "com.android.vending" || lvl[$1] != "Expert" { print $1 "\tGoogle" }
    ' || [ $? -eq 1 ]
  } > "$tmp/candidates"
  # Name guard (belt and braces for emergency calling): a candidate whose name looks like
  # telephony stays unless telephony-allow.list names it.
  cut -f1 "$tmp/candidates" | grep -E "$AND_GOOGLE_SYSTEM" >> "$tmp/protected" || [ $? -eq 1 ]
  cut -f1 "$tmp/candidates" | grep -E "$AND_TEL_GUARD" | grep -vxFf <(_and_list_file "$conf/telephony-allow.list" | awk '{ print $1 }') >> "$tmp/protected" || [ $? -eq 1 ]
  # Choose, then drop (until nothing changes) every candidate UAD-NG says is needed by a
  # package that stays on the phone.
  if ! awk -F'\t' -v P="$tmp/protected" -v I="$tmp/installed" -v L="$levels" -v S="$tmp/system" \
      -v K="$tmp/kept" -v D="$tmp/dropped" '
    BEGIN {
      while ((getline l < P) > 0) prot[l] = 1
      while ((getline l < I) > 0) inst[l] = 1
      while ((getline l < S) > 0) sys[l] = 1
      while ((getline l < L) > 0) { split(l, f, "\t"); if (f[3] != "") need[f[1]] = f[3] }
    }
    ($1 in inst) && !($1 in seen) { seen[$1] = 1; if ($1 in prot) kept++; else { plan[$1] = $2; order[++n] = $1 } }
    END {
      changed = 1
      while (changed) {
        changed = 0
        for (i = 1; i <= n; i++) {
          p = order[i]
          if (!(p in plan) || !(p in need)) continue
          m = split(need[p], by, ",")
          for (j = 1; j <= m; j++) {
            q = by[j]
            if ((q in inst) && !(q in plan)) { delete plan[p]; kept++; print p "\tneeded by " q > D; changed = 1; break }
          }
        }
      }
      for (i = 1; i <= n; i++) { p = order[i]; if (p in plan) print p "\t" plan[p] "\t" ((p in sys) ? "system" : "user") }
      print kept + 0 > K
    }' "$tmp/candidates" | LC_ALL=C sort -t$'\t' -k2,2 -k1,1 > "$AND_DIR/plan.tsv.tmp"; then
    rm -rf "$tmp" "$AND_DIR/plan.tsv.tmp"; log_error "Could not save the plan in $AND_DIR. Check free disk space."; return 1
  fi
  mv -f "$AND_DIR/plan.tsv.tmp" "$AND_DIR/plan.tsv" || {
    rm -rf "$tmp"; log_error "Could not save the plan in $AND_DIR. Check permissions on that folder."; return 1
  }
  AND_PLAN_KEPT="$(cat "$tmp/kept")"
  if [ -s "$tmp/dropped" ]; then
    while IFS= read -r l; do log_info "Kept (UAD-NG dependency): $l"; done < "$tmp/dropped"
  fi
  cp "$tmp/disabled" "$AND_DIR/.disabled-now" || { rm -rf "$tmp"; log_error "Could not save to $AND_DIR."; return 1; }
  rm -rf "$tmp"
}

# _and_tsv_drop <file> <package>: remove the package's row (atomic).
_and_tsv_drop() {
  local f="$1" tmp="$1.tmp.$$"
  [ -f "$f" ] || return 0
  if ! awk -F'\t' -v p="$2" '$1 != p' "$f" > "$tmp" || ! mv -f "$tmp" "$f"; then
    rm -f "$tmp"; log_error "Could not update $f. Check free disk space."; return 1
  fi
}

# and_backup_user_apps: for every plan row that is not a system app (removing it for user 0
# deletes it for good on a one-user phone), copy its APK files to $AND_DIR/apks/<pkg>/ so
# restore can reinstall it. Prints the packages whose APKs could NOT be saved.
and_backup_user_apps() {
  local pkg reason kind out path d ok
  while IFS=$'\t' read -r pkg reason kind; do
    [ "$kind" = user ] || continue
    and_valid_pkg "$pkg" || continue
    d="$AND_DIR/apks/$pkg"
    ok=1
    # Start empty: old split APKs from an earlier version would break install-multiple.
    if ! rm -rf "$d" || ! mkdir -p "$d"; then
      log_error "Could not write $d."
      return 1
    fi
    if out="$(and_sh "pm path $pkg")"; then
      while IFS= read -r path; do
        path="${path#package:}"
        [ -n "$path" ] || continue
        if [[ ! "$path" =~ ^/[A-Za-z0-9._~/=+-]+\.apk$ ]]; then ok=0; break; fi
        adb -s "$AND_SERIAL" pull "$path" "$d/" < /dev/null >> "$XX_LOG_FILE" 2>&1 || { ok=0; break; }
      done <<< "$out"
      compgen -G "$d/*.apk" >/dev/null || ok=0
    else
      ok=0
    fi
    if [ "$ok" = 1 ]; then
      log_info "Saved the APK of $pkg in $d"
    else
      rm -rf "$d"
      printf '%s\n' "$pkg"
    fi
  done < "$AND_DIR/plan.tsv"
}

# and_apply_plan: remove every package in plan.tsv, in batches of AND_BATCH, one adb
# shell per batch. After each batch the app list is read again: whatever is gone is
# recorded in removed.tsv, whatever the phone refused is listed. rc 1 (step not done) when
# the connection dropped; when even the app list cannot be read, inflight.tsv is kept so
# --restore --all still covers that batch.
and_apply_plan() {
  local plan="$AND_DIR/plan.tsv" removed="$AND_DIR/removed.tsv" inflight="$AND_DIR/inflight.tsv"
  local -a batch=() reasons=()
  local pkg reason n=0 total ok=0 failed=0
  total="$(grep -c . "$plan" || [ $? -eq 1 ])"
  touch "$removed" || { log_error "Could not write $removed. Check free disk space."; return 1; }
  # A run that lost the phone left its batch in inflight.tsv: record what of it is really
  # gone before the next batch overwrites the file, so --restore --all still covers it.
  if [ -s "$inflight" ]; then
    local before_now
    before_now="$(and_pkgs)" || { log_error "Could not read the phone's app list to settle the interrupted batch."; return 1; }
    local row
    while IFS= read -r row; do
      pkg="${row%%$'\t'*}"
      and_valid_pkg "$pkg" || continue
      printf '%s\n' "$before_now" | grep -qxF -- "$pkg" && continue
      printf '%s\n' "$row" >> "$removed" || return 1
    done < "$inflight"
    rm -f "$inflight" || return 1
  fi
  AND_FAILED_PKGS=""
  _and_run_batch() {
    local cmd="" out p was i line cur shrc=0 now
    local -A said=()
    [ "${#batch[@]}" -gt 0 ] || return 0
    : > "$inflight" || return 1
    for i in "${!batch[@]}"; do
      p="${batch[$i]}"
      was=0; grep -qxF -- "$p" "$AND_DIR/.disabled-now" && was=1
      printf '%s\t%s\t%s\t%s\n' "$p" "${reasons[$i]}" "$was" "$(date +%s)" >> "$inflight" || return 1
      cmd+="${cmd:+; }echo amrron-pkg:$p; pm uninstall -k --user 0 $p"
    done
    out="$(and_sh "$cmd")" || shrc=$?
    cur=""
    while IFS= read -r line; do
      case "$line" in
        amrron-pkg:*) cur="${line#amrron-pkg:}" ;;
        Success*|Failure*) [ -z "$cur" ] || said[$cur]="$line"; cur="" ;;
      esac
    done <<< "$out"
    # What is really gone decides, not what the output said.
    if ! now="$(and_pkgs)"; then
      AND_STOP="lost"
      return 1   # inflight.tsv stays: --restore --all covers this batch
    fi
    for p in "${batch[@]}"; do
      if ! printf '%s\n' "$now" | grep -qxF -- "$p"; then
        awk -F'\t' -v p="$p" '$1 == p' "$inflight" >> "$removed" || return 1
        ok=$((ok + 1))
      elif [[ "${said[$p]:-}" == Failure* ]]; then
        log_info "Not removed: $p (${said[$p]})"
        AND_FAILED_PKGS+="$p "
        failed=$((failed + 1))
      fi
    done
    rm -f "$inflight"
    batch=(); reasons=()
    printf '  … %s of %s done\n' "$((ok + failed))" "$total"
    # 255 is adb itself failing (cable pulled, phone restarted): stop here.
    if [ "$shrc" -eq 255 ]; then AND_STOP="dropped"; return 1; fi
  }
  AND_STOP=""
  while IFS=$'\t' read -r pkg reason _; do
    and_valid_pkg "$pkg" || { log_warn "Skipping '$pkg': not a valid package name."; continue; }
    batch+=("$pkg"); reasons+=("$reason"); n=$((n + 1))
    if [ "${#batch[@]}" -ge "$AND_BATCH" ]; then _and_run_batch || break; fi
  done < "$plan"
  [ -n "$AND_STOP" ] || _and_run_batch || true  # allow-fail: AND_STOP records why it stopped
  AND_APPLY_OK="$ok"; AND_APPLY_FAILED="$failed"
  [ -z "$AND_STOP" ] || return 1
  and_pkgs > "$AND_DIR/packages-after.txt" || log_warn "Could not save the app list after removal."
}

# _and_reinstall_saved <package>: install the APKs saved by and_backup_user_apps.
_and_reinstall_saved() {
  local d="$AND_DIR/apks/$1" out
  local -a apks=()
  [ -d "$d" ] || return 1
  mapfile -t apks < <(find "$d" -maxdepth 1 -type f -name '*.apk' | sort)
  [ "${#apks[@]}" -gt 0 ] || return 1
  out="$(adb -s "$AND_SERIAL" install-multiple -r "${apks[@]}" < /dev/null 2>&1)" || { log_info "install-multiple: $out"; return 1; }
  [[ "$out" == *Success* ]]
}

# and_restore <--all | package...>: bring removed packages back (install-existing, or the
# saved APKs for non-system apps), then put back a disabled state the package had before.
# Rows that came back leave removed.tsv.
and_restore() {
  local removed="$AND_DIR/removed.tsv" inflight="$AND_DIR/inflight.tsv" p reason was rc=0 out line now=""
  local -a rows=()
  if [ "$1" = --all ]; then
    # An interrupted removal left its batch here: bring those back too.
    if [ -s "$inflight" ]; then
      cat "$inflight" >> "$removed" || { log_error "Could not update $removed. Check free disk space."; return 1; }
    fi
    rm -f "$inflight"
    if [ -s "$removed" ]; then
      mapfile -t rows < <(tac "$removed")
    fi
  else
    for p in "$@"; do
      if [ -f "$removed" ] && awk -F'\t' -v p="$p" '$1 == p { f = 1 } END { exit !f }' "$removed"; then
        rows+=("$(awk -F'\t' -v p="$p" '$1 == p { print; exit }' "$removed")")
      else
        ui_note "$p was not removed by ${XX_PREFIX} android on this phone; trying to bring it back anyway."
        rows+=("$p"$'\t'"by hand"$'\t'0$'\t'0)
      fi
    done
  fi
  if [ "${#rows[@]}" -eq 0 ]; then
    ui_ok "Nothing to restore: ${XX_PREFIX} android has not removed any apps from phone $AND_SERIAL."
    return 0
  fi
  if [ -f "$AND_DIR/build.txt" ] && [ "$(and_getprop ro.build.fingerprint)" != "$(cat "$AND_DIR/build.txt")" ]; then
    log_warn "The phone's firmware changed since the starting state was saved. Restoring anyway; an app the update dropped cannot come back."
  fi
  now="$(and_pkgs)" || now=""
  for line in "${rows[@]}"; do
    IFS=$'\t' read -r p reason was _ <<< "$line"
    and_valid_pkg "$p" || { log_warn "Skipping '$p': not a valid package name."; continue; }
    if [ -n "$now" ] && printf '%s\n' "$now" | grep -qxF -- "$p"; then
      _and_tsv_drop "$removed" "$p" || return 1
      log_info "$p is already on the phone; nothing to restore."
      continue
    fi
    out="$(and_sh "cmd package install-existing --user 0 $p")" || true  # allow-fail: judged by the output below
    if [[ "$out" == *"installed for user"* ]] || _and_reinstall_saved "$p"; then
      if [ "$was" = 1 ]; then
        and_sh "pm disable-user --user 0 $p" >/dev/null || log_warn "$p is back but could not be disabled again as it was before."
      fi
      _and_tsv_drop "$removed" "$p" || return 1
      ui_ok "Restored $p"
      if [ "$1" != --all ] && ! grep -qxF -- "$p" "$AND_DIR/keep.txt" 2>/dev/null; then
        printf '%s\n' "$p" >> "$AND_DIR/keep.txt" || { log_error "Could not write $AND_DIR/keep.txt. Check free disk space."; return 1; }
        ui_note "$p will be left alone when the debloat step runs again (the list is $AND_DIR/keep.txt)."
      fi
    else
      ui_fail "Could not restore $p: ${out:-no answer from the phone}"
      rc=1
    fi
  done
  if [ "$rc" -ne 0 ]; then
    printf 'Fix: plug the phone in, unlock it and run the restore again. A package that no longer exists on the phone (a firmware update can remove it) cannot come back this way; a factory reset restores everything.\n' >&2
  fi
  return "$rc"
}
