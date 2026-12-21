#!/usr/bin/env bats
# The live progress line (lib/ui.sh ui_progress, ui_progress_line) and the Linux Mint
# update's progress feed (lib/upgrade.sh).
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  source "$REPO_ROOT/lib/brand.sh"
  source "$REPO_ROOT/lib/core.sh"
  local _lib
  for _lib in ui state journal download catalog methods preflight runner upgrade; do
    source "$REPO_ROOT/lib/$_lib.sh"
  done
  xx_paths_init
  log_init
  export XX_UI=plain
  unset XX_PROGRESS_TTY XX_PROGRESS_COLS XX_PROGRESS_EVERY XX_PROGRESS_TICK NO_COLOR XX_FORCE_COLOR
  P="$BATS_TEST_TMPDIR/progress"
  mkdir -p "$P"
}

# len <text>: characters (not bytes) in the text.
len() { LC_ALL=C.UTF-8 bash -c 'printf "%s" "${#1}"' _ "$1"; }

LONG="installed 96 of 212 — now: configuring libreoffice-core-nogui-with-a-very-long-name"

# ---------------------------------------------------------------- the line

@test "line: 120 columns has the bar, the percent and the whole detail" {
  run -0 ui_progress_line 120 "Updating Linux Mint" "3:12" 45 "installed 96 of 212 — now: configuring libfoo"
  [[ "$output" == "Updating Linux Mint 3:12  ["*"]   45%  installed 96 of 212 — now: configuring libfoo" ]]
  [ "$(len "$output")" -le 119 ]
}

@test "line: the bar is filled in proportion to the percent" {
  run -0 ui_progress_line 120 "T" "0:01" 50 "x"
  bar="${output#*[}"; bar="${bar%%]*}"
  fill="${bar//-/}"
  [ "${#fill}" -gt 0 ]
  [ "${#fill}" -eq "$(( ${#bar} * 50 / 100 ))" ]
  run -0 ui_progress_line 120 "T" "0:01" 0 "x"
  [[ "$output" == *"[--"*"--]    0%"* ]]
  run -0 ui_progress_line 120 "T" "0:01" 100 "x"
  [[ "$output" == *"[##"*"##]  100%"* ]]
}

@test "line: 80 columns fits, the detail is shortened with …" {
  run -0 ui_progress_line 80 "Updating Linux Mint" "12:05" 45 "$LONG"
  [ "$(len "$output")" -le 79 ]
  [[ "$output" == "Updating Linux Mint 12:05  ["*"]   45%  installed 96 of 212"*"…" ]]
}

@test "line: 40 columns drops the bar but keeps the percent and fits" {
  run -0 ui_progress_line 40 "Updating Linux Mint" "12:05" 45 "$LONG"
  [ "$(len "$output")" -le 39 ]
  [[ "$output" != *"["* ]]
  [[ "$output" == "Updating Linux Mint 12:05   45%  "* ]]
}

@test "line: an unknown total shows the activity mark and the detail, no bar or percent" {
  run -0 ui_progress_line 80 "Updating Linux Mint" "0:07" "" "checking for updates" '/'
  [ "$output" = "Updating Linux Mint 0:07  / checking for updates" ]
  run -0 ui_progress_line 30 "Updating Linux Mint" "0:07" "" "checking for updates" '/'
  [ "$(len "$output")" -le 29 ]
}

@test "line: a terminal too narrow for the title still never wraps" {
  run -0 ui_progress_line 12 "Updating Linux Mint" "0:07" 45 "x"
  [ "$(len "$output")" -le 11 ]
}

# ---------------------------------------------------------------- the driver

# A job that moves its state on in steps, and the state reader the driver polls.
stepper() { # stepper <state-file> <rc>
  local s
  for s in $'\tchecking for updates' $'30\tdownloading 1 of 3 packages' $'80\tinstalled 2 of 3'; do
    printf '%s\n' "$s" > "$1"; sleep 0.3
  done
  return "$2"
}
read_state() { cat "$1" 2>/dev/null; }

@test "driver: without a terminal it prints the title, then plain lines as the state changes" {
  export XX_PROGRESS_TTY=0 XX_PROGRESS_EVERY=0 XX_PROGRESS_TICK=0.05
  run --separate-stderr ui_progress "Updating Linux Mint" read_state "$P/st" stepper "$P/st" 0
  [ "$status" -eq 0 ]
  [ -z "$output" ]
  [[ "$stderr" == "… Updating Linux Mint"* ]]
  [[ "$stderr" == *"checking for updates"*" 30%  downloading 1 of 3 packages"*" 80%  installed 2 of 3"* ]]
  [[ "$stderr" != *$'\r'* ]]
  # each state once, however many ticks it lasted
  [ "$(grep -c 'downloading 1 of 3' <<< "$stderr")" -eq 1 ]
}

@test "driver: without a terminal, plain lines come at most every XX_PROGRESS_EVERY seconds" {
  export XX_PROGRESS_TTY=0 XX_PROGRESS_EVERY=60 XX_PROGRESS_TICK=0.05
  run --separate-stderr ui_progress "Updating Linux Mint" read_state "$P/st" stepper "$P/st" 0
  [ "$status" -eq 0 ]
  [ "$(grep -c '%\|checking' <<< "$stderr")" -le 1 ]
}

@test "driver: on a terminal it redraws one line in place, fitted to the width, and clears it" {
  export XX_PROGRESS_TTY=1 XX_PROGRESS_COLS=40 XX_PROGRESS_TICK=0.05
  run --separate-stderr ui_progress "Updating Linux Mint" read_state "$P/st" stepper "$P/st" 0
  [ "$status" -eq 0 ]
  [[ "$stderr" == *$'\r'* ]]
  [[ "$stderr" == *"80%"* ]]
  [[ "$stderr" != *$'\n'* ]]   # never a new line: no scrolling garbage
  [[ "$stderr" == *$'\r\033[K' ]]   # cleared at the end
  local frame
  while IFS= read -r -d $'\r' frame; do
    frame="${frame//$'\033[K'/}"
    [ "$(len "$frame")" -le 39 ]
  done <<< "$stderr"
}

@test "driver: returns the job's exit code and says it failed, like ui_spin" {
  export XX_PROGRESS_TTY=0 XX_PROGRESS_TICK=0.05
  run --separate-stderr ui_progress "Updating Linux Mint" read_state "$P/st" stepper "$P/st" 7
  [ "$status" -eq 7 ]
  [[ "$stderr" == *"✗ Updating Linux Mint (exit 7)"* ]]
}

@test "driver: Ctrl+C stops the job and runs the caller's INT trap" {
  cat > "$P/int.sh" <<'S'
source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/ui.sh"
trap 'echo "caller trap ran"; exit 130' INT
job() { sleep 0.3; kill -INT $$; sleep 38; }
quiet() { :; }
ui_progress "Updating Linux Mint" quiet "" job
echo "not reached"
S
  XX_PROGRESS_TTY=0 XX_PROGRESS_TICK=0.05 XX_PROGRESS_GRACE=1 run timeout 20 bash "$P/int.sh"
  [ "$status" -eq 130 ]
  [[ "$output" == *"caller trap ran"* ]]
  [[ "$output" != *"not reached"* ]]
  sleep 0.5
  run /usr/bin/pgrep -f 'sleep 38'
  [ "$status" -ne 0 ]
}

# ---------------------------------------------------------------- the update's feed

feed() { printf '%s\n' "$@" >> "$P/feed"; }
state() { upgrade_progress_state "$P"; }

@test "state: before apt says how much there is, it is checking for updates (no percent)" {
  run -0 state
  [ "$output" = $'\tchecking for updates' ]
  feed '@pass 1 3' 'Get:1 http://archive.ubuntu.com noble InRelease [126 kB]'
  run -0 state
  [ "$output" = $'\tchecking for updates' ]
}

@test "state: downloads counted from Get: lines against apt's total" {
  feed '@pass 1 3' 'Get:9 http://x noble InRelease' '3 upgraded, 1 newly installed, 0 to remove and 0 not upgraded.' \
    'Get:1 http://x pkg1' 'Get:2 http://x pkg2'
  run -0 state
  [ "$output" = $'50\tdownloading 2 of 4 packages' ]
}

@test "state: apt's dlstatus lines give the download percent" {
  feed '@pass 1 3' '212 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.' \
    'dlstatus:3:7.0296:Retrieving file 3 of 210'
  run -0 state
  [ "$output" = $'7\tdownloading file 3 of 210' ]
  # apt downloads in parallel: its "file N" lags (seen in a real run), the Get: count does not
  feed 'Get:3 http://x pkg3' 'Get:4 http://x pkg4' 'dlstatus:5:32.0:Retrieving file 5 of 210' \
    'Get:96 http://x pkg96'
  run -0 state
  [ "$output" = $'32\tdownloading 96 of 212 packages' ]
}

@test "state: apt's pmstatus lines give the install percent and what it is doing now" {
  feed '@pass 1 3' '4 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.' \
    'dlstatus:4:100.0000:Retrieving file 4 of 4' \
    'pmstatus:liba:12.5:Unpacking liba (amd64)' 'Unpacking liba:amd64 (2) over (1) ...' \
    'Setting up liba:amd64 (2) ...' 'pmstatus:libfoo:62.5000:Configuring libfoo (amd64)'
  run -0 state
  [ "$output" = $'62\tinstalled 1 of 4 — now: configuring libfoo' ]
}

@test "state: without status lines the install percent comes from Unpacking and Setting up" {
  feed '@pass 1 3' '4 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.' \
    'Unpacking a (2) over (1) ...' 'Unpacking b:amd64 (2) over (1) ...' 'Unpacking c (2) ...' 'Unpacking d (2) ...' \
    'Setting up a (2) ...' 'Setting up b:amd64 (2) ...'
  run -0 state
  [ "$output" = $'75\tinstalled 2 of 4 — now: setting up b' ]
  feed 'Processing triggers for man-db (2.12.0-4build2) ...'
  run -0 state
  [ "$output" = $'75\tinstalled 2 of 4 — now: processing triggers for man-db' ]
}

@test "state: a later pass starts again and says which pass it is" {
  feed '@pass 1 3' '4 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.' 'Setting up a (2) ...' \
    '@pass 2 3'
  run -0 state
  [ "$output" = $'\tpass 2 of 3: checking for updates' ]
  feed '2 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.' 'Get:1 http://x a'
  run -0 state
  [ "$output" = $'50\tpass 2 of 3: downloading 1 of 2 packages' ]
}

@test "state: nothing to install says so" {
  feed '@pass 1 3' '0 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.'
  run -0 state
  [ "$output" = $'\tno updates to install' ]
}

# ---------------------------------------------------------------- the feed's plumbing

noisy() { # apt-like output on both streams, then exit 7
  echo 'Reading package lists...'
  echo 'dlstatus:1:0.0000:Retrieving file 1 of 1' >&2
  echo '1 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.'
  echo 'pmstatus:a:50.0:Configuring a (amd64)' >&2
  echo 'Setting up a (2) ...'
  echo 'E: something broke' >&2
  return 7
}

@test "feed: apt's status lines go to the feed, not the log; progress lines go to both; rc kept" {
  XX_UPGRADE_PROGRESS="$P" run _upgrade_logged noisy
  [ "$status" -eq 7 ]
  grep -qx 'Reading package lists...' "$XX_LOG_FILE"
  grep -qx 'Setting up a (2) ...' "$XX_LOG_FILE"
  grep -qx 'E: something broke' "$XX_LOG_FILE"
  grep -q '\[CMD\] noisy' "$XX_LOG_FILE"
  run -1 grep -q 'status:' "$XX_LOG_FILE"
  grep -qx 'dlstatus:1:0.0000:Retrieving file 1 of 1' "$P/feed"
  grep -qx 'pmstatus:a:50.0:Configuring a (amd64)' "$P/feed"
  grep -qx 'Setting up a (2) ...' "$P/feed"
  grep -qx '1 upgraded, 0 newly installed, 0 to remove and 0 not upgraded.' "$P/feed"
  run -1 grep -q 'Reading package lists' "$P/feed"
}

@test "feed: without a progress folder it is plain run_logged" {
  run _upgrade_logged noisy
  [ "$status" -eq 7 ]
  grep -qx 'pmstatus:a:50.0:Configuring a (amd64)' "$XX_LOG_FILE"
  [ ! -e "$P/feed" ]
}

@test "update: Mint's updater gets apt's Status-Fd through APT_CONFIG and each pass is marked" {
  export XX_UPGRADE_PROGRESS="$P" MINTUPDATE_STUB_PROGRESS=1 MINTUPDATE_STUB_LISTS="2,0"
  export XX_FAIL_FILE="$P/fail"
  run -0 upgrade_system
  grep -q "^sudo LC_ALL=C APT_CONFIG=$P/apt.conf mintupdate-cli upgrade --refresh-cache --yes --keep-configuration\$" "$STUB_LOG"
  grep -q 'APT::Status-Fd "2";' "$P/apt.conf"
  grep -qx '@pass 1 3' "$P/feed"
  grep -q '^pmstatus:pkg3:' "$P/feed"
  run -1 grep -q 'pmstatus:' "$XX_LOG_FILE"
  grep -qx 'Setting up pkg3 (1.3) ...' "$XX_LOG_FILE"
  run -0 upgrade_progress_state "$P"
  [[ "$output" == *"installed 3 of 3 — now: processing triggers for man-db" ]]
}

@test "update: when sudo may not set APT_CONFIG, the update runs as before and counts lines" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/sudo" <<F
#!/bin/bash
case " \$* " in *" APT_CONFIG="*) echo "sudo: sorry, you are not allowed to set the following environment variables: APT_CONFIG" >&2; exit 1 ;; esac
exec "$REPO_ROOT/tests/stubs/sudo" "\$@"
F
  chmod +x "$BATS_TEST_TMPDIR/bin/sudo"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  export XX_UPGRADE_PROGRESS="$P" MINTUPDATE_STUB_PROGRESS=1 XX_FAIL_FILE="$P/fail"
  run -0 upgrade_system
  grep -qx 'sudo LC_ALL=C mintupdate-cli upgrade --refresh-cache --yes --keep-configuration' "$STUB_LOG"
  grep -q 'apt status lines' "$XX_LOG_FILE"
  run -1 grep -q '^pmstatus' "$P/feed"
  run -0 upgrade_progress_state "$P"
  [[ "$output" == $'100\tinstalled 3 of 3'* ]]
}

@test "update: the apt-get fallback asks apt for its status lines itself" {
  mkdir -p "$BATS_TEST_TMPDIR/stubs"
  cp -R "$REPO_ROOT/tests/stubs/." "$BATS_TEST_TMPDIR/stubs/"
  rm -f "$BATS_TEST_TMPDIR/stubs/mintupdate-cli"
  PATH="$BATS_TEST_TMPDIR/stubs:${PATH//$REPO_ROOT\/tests\/stubs:/}"
  export XX_UPGRADE_PROGRESS="$P" XX_FAIL_FILE="$P/fail"
  run -0 upgrade_system
  grep -qx 'sudo LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold -o APT::Status-Fd=2 full-upgrade' "$STUB_LOG"
  grep -qx '@pass 1 3' "$P/feed"
  unset XX_UPGRADE_PROGRESS
  : > "$STUB_LOG"
  run -0 upgrade_system
  grep -qx 'sudo LC_ALL=C DEBIAN_FRONTEND=noninteractive apt-get -y -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade' "$STUB_LOG"
}

# ---------------------------------------------------------------- the restart offer

restart() { upgrade_restart_offer "Linux Mint needs a restart to finish the updates. Restart now?"; }

@test "restart: offered only when Linux Mint says a restart is needed" {
  export XX_REBOOT_REQUIRED_FILE="$BATS_TEST_TMPDIR/reboot-required" XX_ASSUME_TTY=1
  run -0 restart <<< "y"
  [ -z "$output" ]
  run -1 grep -q reboot "$STUB_LOG"
  : > "$XX_REBOOT_REQUIRED_FILE"
  run -0 restart <<< ""
  [[ "$output" == *"Linux Mint needs a restart to finish the updates. Restart now? [Y/n]"* ]]
  grep -qx 'systemctl reboot' "$STUB_LOG"
  grep -q 'Restarting the computer' "$XX_LOG_FILE"
}

@test "restart: no means no, and says to restart later" {
  export XX_REBOOT_REQUIRED_FILE="$BATS_TEST_TMPDIR/reboot-required" XX_ASSUME_TTY=1
  : > "$XX_REBOOT_REQUIRED_FILE"
  run -0 restart <<< "n"
  [[ "$output" == *"Restart the computer when you can to finish the updates."* ]]
  run -1 grep -q reboot "$STUB_LOG"
}

@test "restart: never under --yes or without a terminal" {
  export XX_REBOOT_REQUIRED_FILE="$BATS_TEST_TMPDIR/reboot-required"
  : > "$XX_REBOOT_REQUIRED_FILE"
  run -0 restart <<< "y"
  [[ "$output" == *"Restart the computer when you can to finish the updates."* ]]
  [[ "$output" != *"Restart now?"* ]]
  XX_ASSUME_TTY=1 XX_YES=1 run -0 restart <<< "y"
  [[ "$output" == *"Restart the computer when you can to finish the updates."* ]]
  [[ "$output" != *"Restart now?"* ]]
  run -1 grep -q reboot "$STUB_LOG"
}

@test "restart: when polkit refuses systemctl reboot, it asks sudo" {
  export XX_REBOOT_REQUIRED_FILE="$BATS_TEST_TMPDIR/reboot-required" XX_ASSUME_TTY=1
  : > "$XX_REBOOT_REQUIRED_FILE"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/sudo" <<F
#!/bin/bash
export FAKE_ROOT=1
exec "$REPO_ROOT/tests/stubs/sudo" "\$@"
F
  cat > "$BATS_TEST_TMPDIR/bin/systemctl" <<'F'
#!/bin/bash
printf 'systemctl %s\n' "$*" >> "$STUB_LOG"
[ -n "${FAKE_ROOT:-}" ] || { echo "Failed to reboot: Interactive authentication required." >&2; exit 1; }
F
  chmod +x "$BATS_TEST_TMPDIR/bin/sudo" "$BATS_TEST_TMPDIR/bin/systemctl"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run -0 restart <<< "y"
  grep -qx 'sudo systemctl reboot' "$STUB_LOG"
  [ "$(grep -c 'systemctl reboot' "$STUB_LOG")" -eq 3 ]   # systemctl, sudo, systemctl (via sudo)
}

@test "restart: when it cannot restart at all, it says how to do it by hand" {
  export XX_REBOOT_REQUIRED_FILE="$BATS_TEST_TMPDIR/reboot-required" XX_ASSUME_TTY=1
  : > "$XX_REBOOT_REQUIRED_FILE"
  SYSTEMCTL_STUB_FAIL_ON=reboot run -1 restart <<< "y"
  [[ "$output" == *"Could not restart the computer"* ]]
  [[ "$output" == *"Fix:"* ]]
}

# ---------------------------------------------------------------- ui_spin and the log

logline() { printf '%s\n' "$@" >> "$XX_LOG_FILE"; }

@test "log: the last log line is the text a person would see" {
  off="$(wc -c < "$XX_LOG_FILE")"
  run -0 ui_log_last "$off"
  [ -z "$output" ]
  logline 'first' '12:00:01 [INFO] Building hamlib in /tmp/x' ''
  run -0 ui_log_last "$off"
  [ "$output" = "Building hamlib in /tmp/x" ]
  printf '(Reading database ... 5%%\r(Reading database ... 95%%\r\n' >> "$XX_LOG_FILE"
  run -0 ui_log_last "$off"
  [ "$output" = "(Reading database ... 95%" ]
  logline $'  CC\t\tlibhamlib-adat.la  '
  run -0 ui_log_state "$off"
  [ "$output" = $'\tCC libhamlib-adat.la' ]
  run -0 ui_log_state "$(wc -c < "$XX_LOG_FILE")"
  [ "$output" = $'\tworking' ]
}

slow_logger() { local i; for i in one two three; do echo "step $i" >> "$XX_LOG_FILE"; sleep 0.3; done; }

@test "ui_spin: without a terminal, the title, then the last log line now and then" {
  export XX_PROGRESS_TTY=0 XX_PROGRESS_EVERY=0 XX_PROGRESS_TICK=0.05
  run --separate-stderr ui_spin "Installing .NET" slow_logger
  [ "$status" -eq 0 ]
  # The elapsed time is not pinned: under emulation the first line can land at 0:01.
  [[ "$stderr" == "… Installing .NET"*"  0:0"?"  step one"*"step two"*"step three"* ]]
}

@test "ui_spin: without a terminal and a short step, only the title (no extra lines)" {
  export XX_PROGRESS_TTY=0 XX_PROGRESS_TICK=0.05
  run --separate-stderr ui_spin "Installing .NET" slow_logger
  [ "$status" -eq 0 ]
  [ "$stderr" = "… Installing .NET" ]
}

@test "ui_spin: on a terminal, elapsed time and the last log line, fitted at 40/80/120" {
  export XX_PROGRESS_TTY=1 XX_PROGRESS_TICK=0.05
  local w frame
  for w in 40 80 120; do
    XX_PROGRESS_COLS=$w run --separate-stderr ui_spin "Installing .NET Framework 4.8" slow_logger
    [ "$status" -eq 0 ]
    [[ "$stderr" == *$'\r'"Installing .NET"* ]]
    [ "$w" -eq 40 ] || [[ "$stderr" == *"Installing .NET Framework 4.8 0:0"?"  "?" step two"* ]]
    while IFS= read -r -d $'\r' frame; do
      frame="${frame//$'\033[K'/}"
      [ "$(len "$frame")" -le $((w - 1)) ]
    done <<< "$stderr"
  done
}

@test "ui_progress --head: two lines redrawn in place, both fitted, both cleared" {
  export XX_PROGRESS_TTY=1 XX_PROGRESS_TICK=0.05 XX_PROGRESS_COLS=60
  run --separate-stderr ui_progress --head 40 "Installing apps" "5 of 22 — fldigi" --label fldigi \
    "[5/22] Installing fldigi…" read_state "$P/st" stepper "$P/st" 0
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Installing apps  ["*"]   40%  5 of 22 — fldigi"$'\033[K\n'"fldigi 0:0"* ]]
  [[ "$stderr" == *$'\033[1A\r'"Installing apps"* ]]
  [[ "$stderr" == *$'\r\033[K\033[1A\r\033[K' ]]
  [[ "$stderr" != *"[5/22]"* ]]
}

# ---------------------------------------------------------------- an app's live state

app_state() { run_progress_state "$OFF"; }
start_app() { OFF="$(wc -c < "$XX_LOG_FILE")"; }

@test "app: a download shows the file and how much has arrived" {
  start_app
  logline '12:00:00 [INFO] ==== hamlib begin ====' '12:00:00 [INFO] Downloading https://github.com/Hamlib/Hamlib/releases/download/4.7.2/hamlib-4.7.2.tar.gz'
  mkdir -p "$XX_CACHE_DIR/downloads"
  head -c 3565158 /dev/zero > "$XX_CACHE_DIR/downloads/hamlib-4.7.2.tar.gz.part"
  run -0 app_state
  [ "$output" = $'\tdownloading hamlib-4.7.2.tar.gz — 3.4 MB' ]
  logline '12:00:09 [INFO] Using cached hamlib-4.7.2.tar.gz (checksum matches).'
  run -0 app_state
  [ "$output" = $'\tUsing cached hamlib-4.7.2.tar.gz (checksum matches).' ]
}

@test "app: apt shows packages installed out of apt's total, with a percent" {
  start_app
  logline '12:00:00 [CMD] sudo LC_ALL=C apt-get install -y js8call' '0 upgraded, 4 newly installed, 0 to remove and 3 not upgraded.' \
    'Unpacking a (1) ...' 'Unpacking b (1) ...' 'Setting up a (1) ...'
  run -0 app_state
  [ "$output" = $'37\tinstalled 1 of 4 packages — now: setting up a' ]
}

@test "app: a source build names its phase, counts compiled files and shows the last line" {
  start_app
  logline '12:00:00 [CMD] env PREFIX=/opt/hamlib-4.7.2 bash -c ./configure && make' 'checking for gcc... gcc'
  run -0 app_state
  [ "$output" = $'\tconfiguring the build · checking for gcc... gcc' ]
  # a configure question that mentions the compiler is not a compile (seen in a real build)
  logline 'checking whether gcc understands -c and -o together... yes'
  run -0 app_state
  [ "$output" = $'\tconfiguring the build · checking whether gcc understands -c and -o together... yes' ]
  logline '  CC       adat.lo' '  CC       ar7030.lo' '  CXX      rigctl.o'
  run -0 app_state
  [ "$output" = $'\tcompiling: 3 files done · CXX rigctl.o' ]
  logline 'g++ -DHAVE_CONFIG_H -I. -O2 -c -o flmsg.o flmsg.cxx'
  run -0 app_state
  [ "$output" = $'\tcompiling: 4 files done · g++ -DHAVE_CONFIG_H -I. -O2 -c -o flmsg.o flmsg.cxx' ]
  logline '  CXXLD    rigctl'
  run -0 app_state
  [ "$output" = $'\tcompiling: 4 files done · CXXLD rigctl' ]
  logline 'libtool: install: /usr/bin/install -c rigctl /stage/bin/rigctl'
  run -0 app_state
  [ "$output" = $'\tinstalling files · libtool: install: /usr/bin/install -c rigctl /stage/bin/rigctl' ]
  logline '12:00:09 [CMD] bash -c sudo stow -d /opt -t /usr/local hamlib-4.7.2'
  run -0 app_state
  [ "$output" = $'\tlinking into /usr/local · running: bash -c sudo stow -d /opt -t /usr/local hamlib-4.7.2' ]
}

@test "app: cmake's own percent is used" {
  start_app
  logline '-- Detecting CXX compiler ABI info' '[ 12%] Building CXX object CMakeFiles/js8.dir/main.cpp.o' '[ 45%] Building CXX object CMakeFiles/js8.dir/b.cpp.o'
  run -0 app_state
  [ "$output" = $'45\tcompiling: 2 files done · [ 45%] Building CXX object CMakeFiles/js8.dir/b.cpp.o' ]
  logline '[ 99%] Linking CXX executable js8call'
  run -0 app_state
  [ "$output" = $'99\tcompiling: 2 files done · [ 99%] Linking CXX executable js8call' ]
}

@test "app: pipx and Flathub say what they are doing; anything else shows the last line" {
  start_app
  logline '12:00:00 [CMD] pipx install --force pat-tools'
  run -0 app_state
  [ "$output" = $'\tinstalling with pipx · running: pipx install --force pat-tools' ]
  start_app
  logline '12:00:00 [CMD] flatpak install --user -y flathub org.example.App' 'Installing 2/3… 40%'
  run -0 app_state
  [ "$output" = $'\tinstalling from Flathub · Installing 2/3… 40%' ]
  start_app
  logline 'Extracting the AppImage'
  run -0 app_state
  [ "$output" = $'\tExtracting the AppImage' ]
  start_app
  run -0 app_state
  [ "$output" = $'\tworking' ]
}

# ---------------------------------------------------------------- later fixes

@test "app (M5): after a fresh download the next step shows, not a stale 'downloading'" {
  start_app
  logline '12:00:00 [INFO] Downloading https://example.test/flmsg-4.0.24.tar.gz'
  run -0 app_state
  [ "$output" = $'\tDownloading https://example.test/flmsg-4.0.24.tar.gz' ]   # no .part yet
  logline '12:00:05 [CMD] tar -xf /c/flmsg-4.0.24.tar.gz -C /c/src.extract'
  run -0 app_state
  [ "$output" = $'\trunning: tar -xf /c/flmsg-4.0.24.tar.gz -C /c/src.extract' ]
}

@test "app (M6): make -j link lines do not flip the label; V=1 libtool lines count once; paths with install are not installing" {
  start_app
  logline 'checking for gcc... gcc' "make[1]: Entering directory '/b/src/install-helpers'" '  CC       a.lo' '  CCLD     liba.la' '  CC       b.lo'
  run -0 app_state
  [ "$output" = $'\tcompiling: 2 files done · CC b.lo' ]
  logline '  CCLD     libb.la'
  run -0 app_state
  [ "$output" = $'\tcompiling: 2 files done · CCLD libb.la' ]
  start_app
  logline '/bin/bash ../libtool --tag=CC --mode=compile gcc -O2 -c -o rig.lo rig.c' \
    'libtool: compile: gcc -O2 -c rig.c -fPIC -DPIC -o .libs/rig.o' \
    'libtool: compile: gcc -O2 -c rig.c -o rig.o >/dev/null 2>&1' \
    'gcc -O2 -c -o tune.o tune.c'
  run -0 app_state
  [[ "$output" == $'\tcompiling: 2 files done · '* ]]
  logline 'Making install in src'
  run -0 app_state
  [[ "$output" == $'\tinstalling files · Making install in src' ]]
}

@test "app (M8): a long build keeps its count past the read cap, read a bit at a time" {
  export _RUNNER_DIR="$P"
  start_app
  local i
  for i in $(seq 1 50); do logline "  CC       f$i.lo"; done
  run -0 app_state
  [ "$output" = $'\tcompiling: 50 files done · CC f50.lo' ]
  # 400 kB of compiler warnings: more than the 256 kB read cap
  awk 'BEGIN { for (i = 0; i < 4000; i++) printf "warning: something long %0100d\n", i }' >> "$XX_LOG_FILE"
  run -0 app_state
  for i in $(seq 51 60); do logline "  CC       f$i.lo"; done
  run -0 app_state
  [ "$output" = $'\tcompiling: 60 files done · CC f60.lo' ]
}

@test "driver (M3): a caller that ignores Ctrl+C keeps ignoring it" {
  cat > "$P/ign.sh" <<'S'
source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/ui.sh"
trap '' INT
job() { kill -INT 0; sleep 0.5; echo "job survived"; }
quiet() { :; }
ui_progress "Busy" quiet "" job
echo "rc=$?"
S
  XX_PROGRESS_TTY=0 XX_PROGRESS_TICK=0.05 run timeout 20 setsid -w bash "$P/ign.sh"
  [ "$status" -eq 0 ]
  [[ "$output" == *"job survived"*"rc=0"* ]]
}

@test "driver (I1): --grace wait never stops the job; it says so and waits for it" {
  cat > "$P/wait.sh" <<'S'
source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/ui.sh"
trap 'echo "caller trap ran"; exit 130' INT
# Ctrl+C is sent again until ui_progress has taken it (the stop marker exists): bash drops a
# SIGINT that arrives while it waits on a child that then exits normally (here the state
# reader or the tick's sleep), so one single signal can be lost under load.
job() {
  trap 'echo "job got INT" >> "$P/job"' INT
  until ui_stop_requested; do kill -INT 0; sleep 0.05; done
  sleep 2; echo "job finished on its own" >> "$P/job"
}
quiet() { :; }
ui_progress --grace wait --stopping "Stopping after the current package… (this can take a minute)" "Updating" quiet "" job
S
  P="$P" XX_PROGRESS_TTY=0 XX_PROGRESS_TICK=0.05 run timeout 30 setsid -w bash "$P/wait.sh"
  [ "$status" -eq 130 ]
  [[ "$output" == *"Stopping after the current package… (this can take a minute)"*"caller trap ran"* ]]
  grep -qx "job finished on its own" "$P/job"
}

@test "driver (M9): on a real terminal TERM=dumb gets plain lines, no escape codes" {
  cat > "$P/pty.sh" <<'S'
source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/ui.sh"
job() { sleep 0.4; }
st() { printf '\tworking\n'; }
ui_progress "Busy" st "" job
S
  unset XX_PROGRESS_TTY
  export XX_PROGRESS_TICK=0.05 XX_PROGRESS_EVERY=0 XX_PROGRESS_COLS=80
  TERM=dumb run script -qec "bash $P/pty.sh" /dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *"… Busy"* ]]
  [[ "$output" != *$'\033'* ]]
  TERM=xterm run script -qec "bash $P/pty.sh" /dev/null
  [ "$status" -eq 0 ]
  [[ "$output" == *$'\r'"Busy 0:0"* ]]
}

@test "driver (M9): killed with TERM, the live line is wiped first" {
  cat > "$P/term.sh" <<'S'
source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/ui.sh"
job() { sleep 0.4; kill -TERM $$; sleep 5; }
st() { printf '\tworking\n'; }
ui_progress "Busy" st "" job
echo "not reached"
S
  XX_PROGRESS_TTY=1 XX_PROGRESS_TICK=0.05 run --separate-stderr timeout 20 bash "$P/term.sh"
  [ "$status" -eq 143 ]
  [[ "$stderr" == *$'\r\033[K' ]]
  [[ "$output" != *"not reached"* ]]
}

@test "nested: a ui_spin inside a ui_progress job draws nothing of its own" {
  inner() { ui_spin "Inner step" sleep 0.3; }
  export XX_PROGRESS_TTY=1 XX_PROGRESS_TICK=0.05 XX_PROGRESS_COLS=80
  run --separate-stderr ui_progress "Outer" read_state "$P/st" inner
  [ "$status" -eq 0 ]
  [[ "$stderr" == *"Outer"* ]]
  [[ "$stderr" != *"Inner step"* ]]
}

@test "download: dl_fetch shows a live line outside an install job, quietly reports nothing extra on failure" {
  export XX_PROGRESS_TTY=1 XX_PROGRESS_TICK=0.05 XX_PROGRESS_COLS=80
  local sha
  sha="$(sha256sum "$REPO_ROOT/tests/fixtures/hello-1.0.tar.gz" | cut -d' ' -f1)"
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/bash\nsleep 0.4\nexec "%s/tests/stubs/curl" "$@"\n' "$REPO_ROOT" > "$BATS_TEST_TMPDIR/bin/curl"
  chmod +x "$BATS_TEST_TMPDIR/bin/curl"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" run --separate-stderr dl_fetch https://example.test/hello-1.0.tar.gz "$sha"
  [ "$status" -eq 0 ]
  [ "$output" = "$XX_CACHE_DIR/downloads/hello-1.0.tar.gz" ]
  [[ "$stderr" == *$'\r'"Downloading hello-1.0.tar.gz 0:0"* ]]
  CURL_STUB_RC=7 run --separate-stderr dl_fetch https://example.test/other.tar.gz float
  [ "$status" -ne 0 ]
  [[ "$stderr" != *"✗ Downloading"* ]]
}

@test "driver (security): the Ctrl+C stop marker lives in a private 0700 folder; a planted link is never followed" {
  cat > "$P/sec.sh" <<'S'
source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/ui.sh"
trap 'exit 130' INT
victim="$P/victim"; echo "precious" > "$victim"
# the old marker name, guessed: same pid, same $RANDOM seed
RANDOM=7; n=$RANDOM; RANDOM=7
ln -s "$victim" "${TMPDIR:-/tmp}/${XX_PREFIX:-xx}-stop.$$.$n"
job() {
  d="$(dirname "$_UI_PROGRESS_STOP")"
  stat -c '%a %u' "$d" > "$P/dir"; echo "$d" >> "$P/dir"
  trap : INT   # Ctrl+C again until ui_progress has taken it (see the --grace wait test): one signal can be lost under load
  until ui_stop_requested; do kill -INT 0; sleep 0.05; done
  sleep 0.3
}
quiet() { :; }
ui_progress "Busy" quiet "" job
S
  P="$P" XX_PROGRESS_TTY=0 XX_PROGRESS_TICK=0.05 run timeout 20 setsid -w bash "$P/sec.sh"
  [ "$status" -eq 130 ]
  [ "$(cat "$P/victim")" = precious ]
  [ "$(sed -n 1p "$P/dir")" = "700 $UID" ]   # $UID: the id command is stubbed here
  [ ! -e "$(sed -n 2p "$P/dir")" ]   # removed afterwards
}

@test "download: Ctrl+C inside \$(dl_fetch …) exits 130 quietly, as a plain curl did" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  printf '#!/bin/bash\nsleep 5\n' > "$BATS_TEST_TMPDIR/bin/curl"
  chmod +x "$BATS_TEST_TMPDIR/bin/curl"
  cat > "$P/dl.sh" <<'S'
for l in brand core ui download; do source "$REPO_ROOT/lib/$l.sh"; done
xx_paths_init; log_init
trap 'echo "caller trap ran"; exit 130' INT
( sleep 0.5; kill -INT 0 ) &
f="$(dl_fetch https://example.test/big.tar.gz float)"
echo "after rc=$?"
S
  PATH="$BATS_TEST_TMPDIR/bin:$PATH" XX_PROGRESS_TTY=0 XX_PROGRESS_TICK=0.05 run timeout 30 setsid -w bash "$P/dl.sh"
  [ "$status" -eq 130 ]
  [[ "$output" == *"caller trap ran"* ]]
  [[ "$output" != *"after rc="* ]]
  [[ "$output" != *"interrupted"* ]]
  [[ "$output" != *"curl exit code"* ]]
}

@test "app (M8): a read cut at the 256 kB cap drops its first, partial line" {
  export _RUNNER_DIR="$P"
  start_app
  logline '  CC       f1.lo'
  run -0 app_state
  [ "$output" = $'\tcompiling: 1 files done · CC f1.lo' ]
  # one long note whose tail would read as the install step if the read started mid-line
  local tailtxt='Making install in src' fill
  printf 'note: %s%s\n' "$(printf 'z%.0s' $(seq 1 50))" "$tailtxt" >> "$XX_LOG_FILE"
  # then exactly enough to put the cap boundary on the "M": 262144 bytes from it to the end
  fill=$((262144 - ${#tailtxt} - 1 - 17))
  awk -v n="$fill" 'BEGIN { while (n > 0) { l = (n > 100 ? 100 : n); s = ""; for (i = 1; i < l; i++) s = s "w"; print s; n -= l } }' >> "$XX_LOG_FILE"
  logline 'warning: unused1'   # 16 characters, like the 17 bytes counted above
  [ "$(tail -c 262144 "$XX_LOG_FILE" | head -c ${#tailtxt})" = "$tailtxt" ]   # allow-pipe: test probe
  run -0 app_state
  [ "$output" = $'\tcompiling: 1 files done · warning: unused1' ]
}
