#!/usr/bin/env bats
# Phase 1.1 G5 items 8 and 22: AmCON level, next net, CPU, memory, temperature, Wi-Fi.
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester
  for l in brand core ui state journal download catalog methods identity template; do
    source "$REPO_ROOT/lib/$l.sh"
  done
  export XX_REPO_DIR="$REPO_ROOT"
  xx_paths_init
  log_init
  cat_load "$REPO_ROOT/apps.sh"
  ST="$REPO_ROOT/config/conky/amrron-status.sh"
  FETCH="$REPO_ROOT/config/conky/amrron-amcon-fetch.sh"
  CONF="$XDG_CONFIG_HOME/conky/$XX_NAME.conf"
  SECT="$XX_CONFIG_DIR/conky-sections"
  UNITS="$XDG_CONFIG_HOME/systemd/user"
  unset DISPLAY
  export XX_DEV_DIR="$BATS_TEST_TMPDIR/dev" TZ=UTC
  mkdir -p "$XX_DEV_DIR"
  # Friday 2026-12-18 12:00:00 UTC
  export XX_NOW=1797595200
  # Test-local stubs (iw, curl for the AmCON page) go first on PATH.
  LSTUB="$BATS_TEST_TMPDIR/lstub"; mkdir -p "$LSTUB"; PATH="$LSTUB:$PATH"
}

nets() { printf '%s\n' "$@" > "$XX_CONFIG_DIR/nets.conf"; }

# ---- AmCON ----

@test "amcon: nothing fetched yet says so" {
  run "$ST" amcon
  [ "$status" -eq 0 ]
  [ "$output" = "not fetched yet" ]
}

@test "amcon: shows the cached level and its age" {
  printf 'AmCON-3\n' > "$XX_STATE_DIR/amcon"
  touch -d "@$((XX_NOW - 720))" "$XX_STATE_DIR/amcon"
  run "$ST" amcon
  [ "$output" = "AmCON-3 (12m ago)" ]
  touch -d "@$((XX_NOW - 5 * 3600 - 60))" "$XX_STATE_DIR/amcon"
  run "$ST" amcon
  [ "$output" = "AmCON-3 (5h ago)" ]
  touch -d "@$((XX_NOW - 3 * 86400))" "$XX_STATE_DIR/amcon"
  run "$ST" amcon
  [ "$output" = "AmCON-3 (3d ago)" ]
}

@test "amcon: anything but AmCON-1..5 in the cache shows unknown" {
  printf '${exec touch /tmp/x}\n' > "$XX_STATE_DIR/amcon"
  run "$ST" amcon
  [ "$output" = "unknown" ]
}

@test "fetch: stores the level from the AmCON page atomically" {
  printf '#!/bin/sh\nprintf "<html><p>AmCON Level Text</p>\\n<p>AmCON-2</p></html>\\n"\n' > "$LSTUB/curl"; chmod +x "$LSTUB/curl"
  run "$FETCH"
  [ "$status" -eq 0 ]
  [ "$(cat "$XX_STATE_DIR/amcon")" = AmCON-2 ]
  [ -z "$(find "$XX_STATE_DIR" -name 'amcon.*')" ]
}

@test "fetch: network failure or a page without a level keeps the old value and fails" {
  printf 'AmCON-4\n' > "$XX_STATE_DIR/amcon"
  printf '#!/bin/sh\nexit 6\n' > "$LSTUB/curl"; chmod +x "$LSTUB/curl"
  run "$FETCH"
  [ "$status" -ne 0 ]
  [[ "$output" == *"Could not reach"* ]]
  [ "$(cat "$XX_STATE_DIR/amcon")" = AmCON-4 ]
  printf '#!/bin/sh\necho "<html>maintenance</html>"\n' > "$LSTUB/curl"
  run "$FETCH"
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_STATE_DIR/amcon")" = AmCON-4 ]
}

@test "fetch: only https, with a time limit" {
  printf '#!/bin/sh\necho "$*" > "%s/args"\necho AmCON-1\n' "$BATS_TEST_TMPDIR" > "$LSTUB/curl"; chmod +x "$LSTUB/curl"
  "$FETCH"
  grep -q -- '--proto =https' "$BATS_TEST_TMPDIR/args"
  grep -q -- '--max-time' "$BATS_TEST_TMPDIR/args"
  grep -q 'https://amrron.com/amcon-level-text/' "$BATS_TEST_TMPDIR/args"
}

# ---- next net ----

@test "nextnet: picks the next 1st/3rd Tuesday net in UTC (crosses into next month)" {
  nets 'National Voice|tue|1,3|19:00|UTC' 'National Digital|tue|1,3|20:00|UTC'
  run "$ST" nextnet
  [ "$status" -eq 0 ]
  [ "$output" = "National Voice" ]
  run "$ST" netwhen
  [ "$output" = "Jan 05 19:00Z, in 18d 7h" ]
}

@test "nextnet: every-week nets, local time and named zones" {
  nets 'Weekly|fri|*|13:30|local' 'Coast|sat|*|09:00|America/Los_Angeles'
  run "$ST" nextnet; [ "$output" = "Weekly" ]
  run "$ST" netwhen; [ "$output" = "Dec 18 13:30 UTC, in 1h 30m" ]
  # The unit-test image has no tzdata (Linux Mint always does).
  [ -e "${TZDIR:-/usr/share/zoneinfo}/America/Los_Angeles" ] || skip "no tzdata in this image"
  nets 'Coast|sat|*|09:00|America/Los_Angeles'
  run "$ST" netwhen; [ "$output" = "Dec 19 09:00 PST, in 1d 5h" ]
}

@test "nextnet: comments, bad lines and odd zones are skipped; none left says so" {
  nets '# National Voice|tue|1,3|19:00|UTC' 'Bad day|xyz|*|19:00|UTC' 'Bad time|tue|*|7pm|UTC' \
       'Bad zone|tue|*|19:00|../../etc/passwd' 'No such zone|tue|*|19:00|Mars/Olympus_Mons'
  run "$ST" nextnet
  [ "$status" -eq 0 ]
  [[ "$output" == "none set"* ]]
}

@test "nextnet: no nets.conf gives a hint" {
  run "$ST" nextnet
  [[ "$output" == *"amrron setup --only conky"* ]]
}

@test "nextnet: names are shown as plain text, control characters dropped, length capped" {
  nets "\$(touch $BATS_TEST_TMPDIR/pwned)"$'\e[31m'"A very long net name that goes on and on|fri|*|23:00|UTC"
  run "$ST" nextnet
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
  [[ "$output" != *$'\e'* ]]
  [ "${#output}" -le 24 ]
  [[ "$output" == '$(touch'* ]]
}

# ---- temperature and Wi-Fi ----

@test "temp: CPU sensor preferred, rounded; none gives n/a" {
  export XX_HWMON_DIR="$BATS_TEST_TMPDIR/hwmon" XX_THERMAL_DIR="$BATS_TEST_TMPDIR/thermal"
  mkdir -p "$XX_HWMON_DIR/hwmon0" "$XX_HWMON_DIR/hwmon1" "$XX_THERMAL_DIR"
  run "$ST" temp; [ "$output" = "n/a" ]
  printf 'acpitz\n' > "$XX_HWMON_DIR/hwmon0/name"; printf '40000\n' > "$XX_HWMON_DIR/hwmon0/temp1_input"
  run "$ST" temp; [ "$output" = "40°C" ]
  printf 'coretemp\n' > "$XX_HWMON_DIR/hwmon1/name"; printf '52500\n' > "$XX_HWMON_DIR/hwmon1/temp1_input"
  run "$ST" temp; [ "$output" = "53°C" ]
}

@test "temp: falls back to a thermal zone" {
  export XX_HWMON_DIR="$BATS_TEST_TMPDIR/none" XX_THERMAL_DIR="$BATS_TEST_TMPDIR/thermal"
  mkdir -p "$XX_THERMAL_DIR/thermal_zone0"
  printf 'x86_pkg_temp\n' > "$XX_THERMAL_DIR/thermal_zone0/type"; printf '61000\n' > "$XX_THERMAL_DIR/thermal_zone0/temp"
  run "$ST" temp; [ "$output" = "61°C" ]
}

@test "wifi: SSID and link quality; not connected; no Wi-Fi at all" {
  export XX_PROC_NET_WIRELESS="$BATS_TEST_TMPDIR/wireless"
  printf 'Inter-| sta-|   Quality        |   Discarded packets\n face | tus | link level noise |  nwid  crypt\n' > "$XX_PROC_NET_WIRELESS"
  run "$ST" wifi; [ "$output" = "no Wi-Fi" ]
  printf 'wlp2s0: 0000   60.  -50.  -256        0      0      0      0      0        0\n' >> "$XX_PROC_NET_WIRELESS"
  printf '#!/bin/sh\n[ "$1 $2 $3" = "dev wlp2s0 link" ] || exit 1\nprintf "Connected to 00:11:22:33:44:55 (on wlp2s0)\\n\\tSSID: HomeNet\\n\\tfreq: 2437\\n"\n' > "$LSTUB/iw"; chmod +x "$LSTUB/iw"
  run "$ST" wifi; [ "$output" = "HomeNet 85%" ]
  printf '#!/bin/sh\necho "Not connected."\n' > "$LSTUB/iw"
  run "$ST" wifi; [ "$output" = "not connected" ]
}

@test "wifi: a hostile SSID is plain text: control characters dropped, length capped" {
  export XX_PROC_NET_WIRELESS="$BATS_TEST_TMPDIR/wireless"
  printf 'h\nh\nwlan0: 0000   35.  -50.  -256 0 0 0 0 0 0\n' > "$XX_PROC_NET_WIRELESS"
  cat > "$LSTUB/iw" <<'EOF'
#!/bin/sh
printf '\tSSID: \033[2J${exec reboot}AAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\n'
EOF
  chmod +x "$LSTUB/iw"
  run "$ST" wifi
  [[ "$output" != *$'\e'* ]]
  [[ "$output" == '[2J${exec reboot}'*' 50%' ]]
  [ "${#output}" -le 26 ]
}

# ---- conky::configure ----

@test "configure: default rows include AmCON and the next net; cpu mem temp wifi are offered commented out" {
  conky::configure
  grep -q 'status.sh. amcon' "$CONF"
  grep -q 'status.sh. nextnet' "$CONF"
  grep -q 'status.sh. netwhen' "$CONF"
  grep -Eq '^# *[A-Za-z ]+\|cpu$' "$SECT"
  grep -Eq '^# *[A-Za-z ]+\|mem$' "$SECT"
  grep -Eq '^# *[A-Za-z ]+\|temp$' "$SECT"
  grep -Eq '^# *[A-Za-z -]+\|wifi$' "$SECT"
  run -1 grep -q 'execpi' "$CONF"
}

@test "configure: cpu and mem use Conky's own counters; temp and wifi the status script" {
  mkdir -p "$XX_CONFIG_DIR"
  printf 'CPU|cpu\nRAM|mem\nTemp|temp\nWi-Fi|wifi\n' > "$SECT"
  run conky::configure
  [ "$status" -eq 0 ]
  grep -qF '${cpu cpu0}%' "$CONF"
  grep -qF '${memperc}%' "$CONF"
  grep -q 'execi 10 .*status.sh. temp' "$CONF"
  grep -q 'execi 10 .*status.sh. wifi' "$CONF"
  run -1 grep -q 'skipped' "$XX_LOG_FILE"
}

@test "configure: nets.conf is seeded once from AmRRON's schedule, never overwritten" {
  conky::configure
  grep -q '^National Voice|tue|1,3|19:00|UTC$' "$XX_CONFIG_DIR/nets.conf"
  printf 'Mine|wed|*|18:00|local\n' > "$XX_CONFIG_DIR/nets.conf"
  conky::configure
  [ "$(cat "$XX_CONFIG_DIR/nets.conf")" = 'Mine|wed|*|18:00|local' ]
}

@test "configure: an amcon row installs and starts the 15-minute timer" {
  run conky::configure
  [ "$status" -eq 0 ]
  [ -f "$UNITS/amrron-amcon.timer" ] && [ -f "$UNITS/amrron-amcon.service" ]
  grep -qx 'OnUnitActiveSec=15min' "$UNITS/amrron-amcon.timer"
  grep -qx "ExecStart=\"$REPO_ROOT/config/conky/amrron-amcon-fetch.sh\"" "$UNITS/amrron-amcon.service"
  grep -q 'systemctl --user daemon-reload' "$STUB_LOG"
  grep -q 'systemctl --user enable --now amrron-amcon.timer' "$STUB_LOG"
  run -1 grep -q '{{' "$UNITS/amrron-amcon.service"
}

@test "configure: no amcon row means no timer (and an old one is stopped and removed)" {
  conky::configure
  printf 'Call|call\n' > "$SECT"
  : > "$STUB_LOG"
  run conky::configure
  [ "$status" -eq 0 ]
  grep -q 'systemctl --user disable --now amrron-amcon.timer' "$STUB_LOG"
  [ ! -e "$UNITS/amrron-amcon.timer" ] && [ ! -e "$UNITS/amrron-amcon.service" ]
  : > "$STUB_LOG"
  conky::configure
  run -1 grep -q 'amcon' "$STUB_LOG"
}

@test "configure: a timer that cannot start (no user session) is a warning with the command to run" {
  export SYSTEMCTL_STUB_FAIL_ON=enable
  run conky::configure
  [ "$status" -eq 0 ]
  grep -q 'systemctl --user enable --now amrron-amcon.timer' "$XX_LOG_FILE"
}

@test "remove: conky removal stops the AmCON timer and drops the autostart entry" {
  conky::configure
  : > "$STUB_LOG"
  m_apt_remove() { printf 'm_apt_remove %s\n' "$1" >> "$STUB_LOG"; }
  run conky::remove
  [ "$status" -eq 0 ]
  grep -q 'systemctl --user disable --now amrron-amcon.timer' "$STUB_LOG"
  [ ! -e "$UNITS/amrron-amcon.timer" ]
  [ ! -e "$XDG_CONFIG_HOME/autostart/$XX_NAME-conky.desktop" ]
  grep -qx 'm_apt_remove conky' "$STUB_LOG"
}

# ---- review fixes ----

@test "review: an empty or unreadable AmCON cache shows unknown, never a blank row" {
  : > "$XX_STATE_DIR/amcon"
  run "$ST" amcon
  [ "$status" -eq 0 ]
  [ "$output" = "unknown" ]
}

@test "review: a 5th-weekday net three months away is still found" {
  nets 'Fifth Monday|mon|5|19:00|UTC'
  run "$ST" nextnet; [ "$output" = "Fifth Monday" ]
  run "$ST" netwhen; [ "$output" = "Mar 29 19:00Z, in 101d 7h" ]
}

@test "review: the month is taken in the net's own zone (east of UTC at a month end)" {
  # 2026-12-31 20:00Z is already January 1 in Japan; the UTC net is still on Dec 31.
  export TZ=JST-9 XX_NOW=1798747200
  nets 'Year end|thu|5|23:00|UTC'
  run "$ST" netwhen
  [ "$output" = "Dec 31 23:00Z, in 3h 0m" ]
}
