#!/usr/bin/env bats
# amrron pat: gateway alias finder (connect_aliases) and the opt-in "open Pat to my network".
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain USER=tester
  D="$REPO_ROOT/bin/dispatch"
  CFG="$XDG_CONFIG_HOME/pat/config.json"
  mkdir -p "$XDG_CONFIG_HOME/pat"
  printf '%s\n' '{"mycall":"KD7ABC","secure_login_password":"pw","locator":"EN34ab","http_addr":"localhost:8080",
    "connect_aliases":{"telnet":"telnet://{mycall}:CMSTelnet@cms.winlink.org:8772/wl2k"},
    "ardop":{"addr":"localhost:8515","rig":"amrron-radio","ptt_ctrl":false},
    "varahf":{"addr":"localhost:8300","rig":"","ptt_ctrl":false}}' > "$CFG"
  chmod 600 "$CFG"
  mkdir -p "$XDG_CONFIG_HOME/amrron"
  printf 'XX_CALL=KD7ABC\nXX_GRID=EN34ab\nXX_NAME_OP=Pat\n' > "$XDG_CONFIG_HOME/amrron/user.conf"
  mkdir -p "$HOME/Documents/ardop-list"
  cp "$REPO_ROOT/tests/fixtures/pat-rmslist-40m.txt" "$HOME/Documents/ardop-list/40mardoplist.txt"
  export XX_UNIT_DIR="$HOME/.config/systemd/user"
  # Opening Pat to the network needs the firewall installed and on.
  export DPKG_STUB_INSTALLED="ufw" UFW_STUB_STATUS=active
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  PATH="$BATS_TEST_TMPDIR/bin:$PATH"
}

aliases() { jq -r '.connect_aliases | to_entries[] | "\(.key)=\(.value)"' "$CFG"; }

@test "pat: bare command and --help show usage; an unknown action exits 2" {
  run "$D" pat
  [ "$status" -eq 0 ]
  [[ "$output" == *"pat aliases"* ]]; [[ "$output" == *"pat lan"* ]]
  run "$D" pat --help
  [ "$status" -eq 0 ]
  run "$D" pat bogus
  [ "$status" -eq 2 ]
}
@test "pat aliases: lists gateways in the grid, closest first, and adds the picked ones (rig set: keeps the QSY frequency)" {
  run "$D" pat aliases --modem ardop --band 40m --grid en <<< $'1 2\n'
  [ "$status" -eq 0 ]
  # EN gateways only, by distance: NOURL has no address and is skipped; K0ABC x2 (300 km).
  [[ "$output" != *W1AW* ]]; [[ "$output" != *N0XYZ* ]]; [[ "$output" != *NOURL* ]]
  run aliases
  [[ "$output" == *"K0ABC ARDOP 40m 7.098.50=ardop:///K0ABC?freq=7098.5"* ]]
  [[ "$output" == *"K0ABC ARDOP 40m 7.110.50=ardop:///K0ABC?freq=7110.5&bw=2000MAX"* ]]
  [[ "$output" == *"telnet=telnet://"* ]]
  [ "$(stat -c %a "$CFG")" = 600 ]
  [ "$(jq -r .secure_login_password "$CFG")" = pw ]
}
@test "pat aliases: without a rig for that modem the frequency is left out and the user is told to tune by hand" {
  jq '.ardop.rig = ""' "$CFG" > "$CFG.t" && mv "$CFG.t" "$CFG"
  run "$D" pat aliases --modem ardop --band 40m --grid EN <<< $'2\n'
  [ "$status" -eq 0 ]
  [[ "$output" == *"tune"* ]]
  run aliases
  [[ "$output" == *"K0ABC ARDOP 40m 7.110.50=ardop:///K0ABC?bw=2000MAX"* ]]
}
@test "pat aliases: the grid search defaults to your own grid field; 'all' shows every gateway on the band" {
  run "$D" pat aliases --modem ardop --band 40m <<< $'\n\n'
  [[ "$output" == *K0ABC* ]]; [[ "$output" != *W1AW* ]]
  run "$D" pat aliases --modem ardop --band 40m <<< $'all\n4\n'
  [ "$status" -eq 0 ]
  run aliases
  [[ "$output" == *"W1AW-10 ARDOP 40m 7.101.50=ardop:///W1AW-10?freq=7101.5"* ]]
}
@test "pat aliases: asks modem and band when not given" {
  run "$D" pat aliases --grid EM <<< $'1\n2\n1\n'
  [ "$status" -eq 0 ]
  run aliases
  [[ "$output" == *"N0XYZ ARDOP 40m 7.090.50="* ]]
}
@test "pat aliases: choosing nothing changes nothing" {
  cp "$CFG" "$BATS_TEST_TMPDIR/before"
  run "$D" pat aliases --modem ardop --band 40m --grid EN <<< $'\n'
  [ "$status" -eq 0 ]
  cmp "$CFG" "$BATS_TEST_TMPDIR/before"
}
@test "pat aliases: no gateway in that grid says so" {
  run "$D" pat aliases --modem ardop --band 40m --grid DM
  [ "$status" -eq 1 ]
  [[ "$output" == *"No ARDOP gateways"*DM* ]]
}
@test "pat aliases: no list and no getardoplist says how to install it" {
  rm "$HOME/Documents/ardop-list/40mardoplist.txt"
  run "$D" pat aliases --modem ardop --band 40m --grid EN
  [ "$status" -eq 1 ]
  [[ "$output" == *"amrron setup --only findardop"* ]]
}
@test "pat aliases: no list yet: offers to download it with getvaralist, then uses it" {
  mkdir -p "$BATS_TEST_TMPDIR/bin"
  cat > "$BATS_TEST_TMPDIR/bin/getvaralist" <<EOF
#!/bin/sh
echo "getvaralist \$*" >> "$STUB_LOG"
mkdir -p "\$HOME/Documents/vara-list"
sed 's/ARDOP/VARA/; s#ardop:///#varahf:///#' "$REPO_ROOT/tests/fixtures/pat-rmslist-40m.txt" > "\$HOME/Documents/vara-list/40mvaralist.txt"
EOF
  chmod +x "$BATS_TEST_TMPDIR/bin/getvaralist"
  run "$D" pat aliases --modem vara --band 40m --grid FN <<< $'y\n1\n'
  [ "$status" -eq 0 ]
  grep -qx 'getvaralist ' "$STUB_LOG"
  run aliases
  [[ "$output" == *"W1AW-10 VARA 40m 7.101.50=varahf:///W1AW-10"* ]]
}
@test "pat aliases --refresh re-downloads the list first" {
  printf '#!/bin/sh\necho "getardoplist $*" >> "%s"\n' "$STUB_LOG" > "$BATS_TEST_TMPDIR/bin/getardoplist"
  chmod +x "$BATS_TEST_TMPDIR/bin/getardoplist"
  run "$D" pat aliases --refresh --modem ardop --band 40m --grid EN <<< $'\n'
  [ "$status" -eq 0 ]
  grep -qx 'getardoplist ' "$STUB_LOG"
}
@test "pat aliases --list shows the saved aliases" {
  run "$D" pat aliases --list
  [ "$status" -eq 0 ]
  [[ "$output" == *telnet* ]]
}
@test "pat aliases --remove drops only the chosen ones" {
  "$D" pat aliases --modem ardop --band 40m --grid EN <<< $'1 2\n'
  run "$D" pat aliases --remove <<< $'1\n'
  [ "$status" -eq 0 ]
  run aliases
  [[ "$output" != *"7.098.50"* ]]
  [[ "$output" == *"7.110.50"* ]]
  [[ "$output" == *telnet* ]]
}
@test "pat aliases: no Pat settings yet points at amrron user" {
  rm "$CFG"
  run "$D" pat aliases --modem ardop --band 40m --grid EN
  [ "$status" -eq 1 ]
  [[ "$output" == *"amrron user"* ]]
}
@test "pat aliases: a running Pat service is restarted to load them" {
  mkdir -p "$XX_UNIT_DIR"; : > "$XX_UNIT_DIR/amrron-pat.service"
  export XDG_RUNTIME_DIR="$BATS_TEST_TMPDIR/run"
  run "$D" pat aliases --modem ardop --band 40m --grid EN <<< $'1\n'
  [ "$status" -eq 0 ]
  grep -qx 'systemctl --user try-restart amrron-pat.service' "$STUB_LOG"
}

# ---- lan ----

@test "pat lan: off by default" {
  run "$D" pat lan status
  [ "$status" -eq 0 ]
  [[ "$output" == *"only this computer"* ]]
}
@test "pat lan on: declining changes nothing" {
  run "$D" pat lan on < /dev/null
  [ "$status" -eq 1 ]
  [ "$(jq -r .http_addr "$CFG")" = localhost:8080 ]
  run grep -q '^ufw ' "$STUB_LOG"
  [ "$status" -ne 0 ]
}
@test "pat lan on: listens on the network, firewall allows the local network only (journaled); off undoes both" {
  run "$D" pat lan on <<< $'y\n'
  [ "$status" -eq 0 ]
  [ "$(jq -r .http_addr "$CFG")" = 0.0.0.0:8080 ]
  [ "$(stat -c %a "$CFG")" = 600 ]
  for net in 192.168.0.0/16 10.0.0.0/8 172.16.0.0/12; do
    grep -qx "ufw allow from $net to any port 8080 proto tcp" "$STUB_LOG"
  done
  [ "$(grep -c 'ufw allow from .* port 8080 proto tcp' "$XDG_STATE_HOME/amrron/journal.tsv")" = 3 ]
  [[ "$output" == *":8080"* ]]
  run "$D" pat lan status
  [[ "$output" == *"open to your local network"* ]]
  : > "$STUB_LOG"
  run "$D" pat lan off
  [ "$status" -eq 0 ]
  [ "$(jq -r .http_addr "$CFG")" = localhost:8080 ]
  for net in 192.168.0.0/16 10.0.0.0/8 172.16.0.0/12; do
    grep -qx "ufw delete allow from $net to any port 8080 proto tcp" "$STUB_LOG"
  done
  run grep -c 'port 8080' "$XDG_STATE_HOME/amrron/journal.tsv"
  [ "$output" = 0 ]
}
@test "pat lan on: keeps a custom port" {
  jq '.http_addr = "127.0.0.1:8090"' "$CFG" > "$CFG.t" && mv "$CFG.t" "$CFG"
  XX_YES=1 run "$D" pat lan on
  [ "$status" -eq 0 ]
  [ "$(jq -r .http_addr "$CFG")" = 0.0.0.0:8090 ]
  grep -qx "ufw allow from 10.0.0.0/8 to any port 8090 proto tcp" "$STUB_LOG"
}
@test "pat lan off: a firewall rule we did not add is left alone" {
  export UFW_STUB_ADDED='ufw allow from 192.168.0.0/16 to any port 8080 proto tcp'
  XX_YES=1 "$D" pat lan on
  : > "$STUB_LOG"
  run "$D" pat lan off
  [ "$status" -eq 0 ]
  run grep -q 'ufw delete allow from 192.168.0.0/16' "$STUB_LOG"
  [ "$status" -ne 0 ]
  grep -qx "ufw delete allow from 10.0.0.0/8 to any port 8080 proto tcp" "$STUB_LOG"
}
@test "pat lan on: without ufw installed it is refused and Pat stays on this computer" {
  export DPKG_STUB_INSTALLED=""
  XX_YES=1 run "$D" pat lan on
  [ "$status" -eq 1 ]
  [ "$(jq -r .http_addr "$CFG")" = localhost:8080 ]
  [[ "$output" == *"Fix:"*"amrron harden"* ]]
  run grep -q '^ufw allow' "$STUB_LOG"
  [ "$status" -ne 0 ]
}
@test "pat lan on: with ufw installed but switched off it is refused and Pat stays on this computer" {
  export UFW_STUB_STATUS=inactive
  XX_YES=1 run "$D" pat lan on
  [ "$status" -eq 1 ]
  [ "$(jq -r .http_addr "$CFG")" = localhost:8080 ]
  [[ "$output" == *"Fix:"*"amrron harden"*"firewall"* ]]
  run grep -q '^ufw allow' "$STUB_LOG"
  [ "$status" -ne 0 ]
  [ ! -e "$XDG_STATE_HOME/amrron/journal.tsv" ] || ! grep -q 'port 8080' "$XDG_STATE_HOME/amrron/journal.tsv"
}
@test "pat lan status: open but the firewall is off warns with the fix" {
  jq '.http_addr = "0.0.0.0:8080"' "$CFG" > "$CFG.t" && mv "$CFG.t" "$CFG"
  export UFW_STUB_STATUS=inactive
  run "$D" pat lan status
  [ "$status" -eq 0 ]
  [[ "$output" == *"firewall is off"* ]]
  [[ "$output" == *"$XX_PREFIX pat lan off"* || "$output" == *"amrron pat lan off"* ]]
}
@test "pat lan: harden undo also removes the Pat rules" {
  XX_YES=1 "$D" pat lan on
  : > "$STUB_LOG"
  run bash -c 'for l in brand core ui journal harden; do source "$1/lib/$l.sh"; done; xx_paths_init; log_init; harden_undo' _ "$REPO_ROOT"
  [ "$status" -eq 0 ]
  grep -qx "ufw delete allow from 172.16.0.0/12 to any port 8080 proto tcp" "$STUB_LOG"
}

# ---- G1 review fixes ----

@test "pat lan on: a firewall that lets all incoming traffic in is refused" {
  export UFW_STUB_DEFAULTS='allow (incoming), allow (outgoing), disabled (routed)'
  XX_YES=1 run "$D" pat lan on
  [ "$status" -eq 1 ]
  [ "$(jq -r .http_addr "$CFG")" = localhost:8080 ]
  [[ "$output" == *"Fix:"* ]]
}
@test "pat lan on, then harden undo: Pat is put back on this computer (address journaled)" {
  XX_YES=1 "$D" pat lan on
  [ "$(jq -r .http_addr "$CFG")" = 0.0.0.0:8080 ]
  run bash -c 'for l in brand core ui journal harden; do source "$1/lib/$l.sh"; done; xx_paths_init; log_init; harden_undo' _ "$REPO_ROOT"
  [ "$status" -eq 0 ]
  [ "$(jq -r .http_addr "$CFG")" = localhost:8080 ]
  [ "$(stat -c %a "$CFG")" = 600 ]
  [ "$(jq -r .secure_login_password "$CFG")" = pw ]
}
@test "pat lan off drops the journaled address row too" {
  XX_YES=1 "$D" pat lan on
  grep -q 'http_addr' "$XDG_STATE_HOME/amrron/journal.tsv"
  "$D" pat lan off
  run grep -q 'http_addr' "$XDG_STATE_HOME/amrron/journal.tsv"
  [ "$status" -ne 0 ]
  [ "$(jq -r .http_addr "$CFG")" = localhost:8080 ]
}
@test "pat lan: the address undo does not block harden undo if Pat's settings file is gone" {
  XX_YES=1 "$D" pat lan on
  rm "$CFG"
  run bash -c 'for l in brand core ui journal harden; do source "$1/lib/$l.sh"; done; xx_paths_init; log_init; harden_undo' _ "$REPO_ROOT"
  [ "$status" -eq 0 ]
}
@test "pat aliases: a gateway with no grid square keeps its distance and direction in place" {
  printf 'NOGRID    [      ] 42      7 ARDOP 2000         7.070.50 MHz   7.072.00 MHz   N/A ardop:///NOGRID?freq=7070.5\n' >> "$HOME/Documents/ardop-list/40mardoplist.txt"
  run "$D" pat aliases --modem ardop --band 40m <<< $'all\n\n'
  [ "$status" -eq 0 ]
  [[ "$output" == *"NOGRID     -          42 km  az   7  7.070.50 MHz"* ]]
  run "$D" pat aliases --modem ardop --band 40m --grid EN <<< $'\n'
  [[ "$output" != *NOGRID* ]]
}

# ---- final whole-branch review, slice C M6 ----

@test "final C-M6: the VARA HF alias list leaves out VARA FM gateways" {
  mkdir -p "$HOME/Documents/vara-list"
  {
    sed 's/ARDOP/VARA/; s#ardop:///#varahf:///#' "$REPO_ROOT/tests/fixtures/pat-rmslist-40m.txt"
    printf 'K9FM-10 [EN34aa] 5 90 VARA 2750 7.101.50 MHz 7.103.00 MHz N/A varafm:///K9FM-10?freq=7101.5\n'
  } > "$HOME/Documents/vara-list/40mvaralist.txt"
  run "$D" pat aliases --modem vara --band 40m --grid en <<< $'1\n'
  [ "$status" -eq 0 ]
  [[ "$output" != *"K9FM-10"* ]]
  run -1 grep -q 'varafm' "$CFG"
  grep -q 'varahf:///' "$CFG"
}

@test "nocall: aliases warns that Pat must not connect until there is a callsign" {
  printf 'XX_CALL=NOCALL\nXX_GRID=\nXX_NAME_OP=Pat\n' > "$XDG_CONFIG_HOME/amrron/user.conf"
  run "$D" pat aliases --modem ardop --band 40m --grid en <<< $'1\n'
  [ "$status" -eq 0 ]
  [[ "$output" == *"No callsign set"* ]]
  printf 'XX_CALL=KD7ABC\nXX_GRID=EN34ab\n' > "$XDG_CONFIG_HOME/amrron/user.conf"
  run "$D" pat aliases --modem ardop --band 40m --grid en <<< $'1\n'
  [ "$status" -eq 0 ]
  [[ "$output" != *"No callsign set"* ]]
}
