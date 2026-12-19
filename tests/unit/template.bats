#!/usr/bin/env bats
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  export XX_UI=plain
  for l in brand core ui identity state template; do source "$REPO_ROOT/lib/$l.sh"; done
  export XX_REPO_DIR="$REPO_ROOT"
  xx_paths_init
  log_init
  T="$REPO_ROOT/config/templates"
  export XX_CALL=KD7ABC XX_GRID=CN87up XX_NAME_OP="Pat Smith"
  export XX_RIG_MODEL=1 XX_RIG_BAUD=9600 XX_CAT_DEV=/dev/radio-cat XX_PTT_METHOD=vox
  export XX_PTT_DEV=none XX_AUDIO_IN=default XX_AUDIO_OUT=default
}

mode_of() { stat -c %a "$1"; }

# Set up everything template_render_all needs: identity, secret, ok state rows.
prep_all() {
  id_save
  unset XX_CALL XX_GRID XX_NAME_OP XX_RIG_MODEL XX_RIG_BAUD XX_CAT_DEV XX_PTT_METHOD XX_PTT_DEV XX_AUDIO_IN XX_AUDIO_OUT
  printf 'winlink=s3cr3t-PW\n' > "$XX_CONFIG_DIR/secrets.conf"
  chmod 600 "$XX_CONFIG_DIR/secrets.conf"
  for a in fldigi flrig js8call wsjtx pat direwolf ardopcf; do
    state_set "$a" 1.0 apt ok
  done
}

# ---- template_render basics ----

@test "render: js8call.ini gets MyCall and MyGrid" {
  run template_render "$T/js8call.ini.tmpl" "$HOME/.config/JS8Call.ini"
  [ "$status" -eq 0 ]
  grep -qx 'MyCall=KD7ABC' "$HOME/.config/JS8Call.ini"
  grep -qx 'MyGrid=CN87up' "$HOME/.config/JS8Call.ini"
  grep -qx '\[Configuration\]' "$HOME/.config/JS8Call.ini"
}

@test "render: an unset variable fails and the message names it" {
  printf 'a={{XX_NOPE_ONE}} b={{XX_CALL}} c={{XX_NOPE_TWO}}\n' > "$BATS_TEST_TMPDIR/x.tmpl"
  run -1 template_render "$BATS_TEST_TMPDIR/x.tmpl" "$BATS_TEST_TMPDIR/out"
  [[ "$output" == *XX_NOPE_ONE* ]]
  [[ "$output" == *XX_NOPE_TWO* ]]
  [ ! -e "$BATS_TEST_TMPDIR/out" ]
}

@test "render: value with & and replacement-looking text stays literal" {
  export XX_NAME_OP='A & B \1 $(x)'
  printf 'n={{XX_NAME_OP}}\n' > "$BATS_TEST_TMPDIR/x.tmpl"
  run template_render "$BATS_TEST_TMPDIR/x.tmpl" "$BATS_TEST_TMPDIR/out"
  [ "$status" -eq 0 ]
  [ "$(cat "$BATS_TEST_TMPDIR/out")" = 'n=A & B \1 $(x)' ]
}

@test "render: a value containing a line break is refused" {
  export XX_NAME_OP=$'a\nb'
  printf 'n={{XX_NAME_OP}}\n' > "$BATS_TEST_TMPDIR/x.tmpl"
  run -1 template_render "$BATS_TEST_TMPDIR/x.tmpl" "$BATS_TEST_TMPDIR/out"
  [[ "$output" == *XX_NAME_OP* ]]
}

@test "render: backs up existing dest once, first render only" {
  printf 'original\n' > "$BATS_TEST_TMPDIR/out"
  printf 'v={{XX_CALL}}\n' > "$BATS_TEST_TMPDIR/x.tmpl"
  template_render "$BATS_TEST_TMPDIR/x.tmpl" "$BATS_TEST_TMPDIR/out"
  [ "$(cat "$BATS_TEST_TMPDIR/out.amrron-bak")" = original ]
  export XX_CALL=W1AW
  template_render "$BATS_TEST_TMPDIR/x.tmpl" "$BATS_TEST_TMPDIR/out"
  [ "$(cat "$BATS_TEST_TMPDIR/out.amrron-bak")" = original ]
  [ "$(cat "$BATS_TEST_TMPDIR/out")" = 'v=W1AW' ]
}

@test "render: no leftover temp files next to dest" {
  template_render "$T/js8call.ini.tmpl" "$HOME/.config/JS8Call.ini"
  run ls -A "$HOME/.config"
  [[ "$output" != *JS8Call.ini.* ]]
}

# ---- INI merge ----

@test "ini merge: user keys survive (Font=Mono) and managed keys update" {
  mkdir -p "$HOME/.config"
  printf '[Configuration]\nFont=Mono\nMyCall=OLD1\n\n[Other]\nMyCall=keepme\nZ=1\n' > "$HOME/.config/JS8Call.ini"
  template_render "$T/js8call.ini.tmpl" "$HOME/.config/JS8Call.ini"
  f="$HOME/.config/JS8Call.ini"
  grep -qx 'Font=Mono' "$f"
  grep -qx 'MyCall=KD7ABC' "$f"
  run -1 grep -qx 'MyCall=OLD1' "$f"
  # same key name in another section is untouched
  awk '/^\[Other\]/{o=1} o && /^MyCall=keepme$/{ok=1} END{exit !ok}' "$f"
  grep -qx 'MyGrid=CN87up' "$f"
  # managed keys added to [Configuration], not [Other]
  awk '/^\[Configuration\]/{c=1;next} /^\[/{c=0} c && /^MyGrid=/{ok=1} END{exit !ok}' "$f"
}

@test "ini merge: file without the section gets it appended" {
  printf '[General]\nA=1\n' > "$HOME/.config/WSJT-X.ini"
  template_render "$T/wsjtx.ini.tmpl" "$HOME/.config/WSJT-X.ini"
  f="$HOME/.config/WSJT-X.ini"
  grep -qx 'A=1' "$f"
  grep -qx '\[Configuration\]' "$f"
  grep -qx 'MyCall=KD7ABC' "$f"
}

@test "ini merge: rendering twice is stable" {
  template_render "$T/wsjtx.ini.tmpl" "$HOME/.config/WSJT-X.ini"
  cp "$HOME/.config/WSJT-X.ini" "$BATS_TEST_TMPDIR/once"
  template_render "$T/wsjtx.ini.tmpl" "$HOME/.config/WSJT-X.ini"
  cmp "$BATS_TEST_TMPDIR/once" "$HOME/.config/WSJT-X.ini"
}

@test "wsjtx: real rig keys and PTT method value" {
  export XX_PTT_METHOD=cat
  template_render "$T/wsjtx.ini.tmpl" "$HOME/.config/WSJT-X.ini"
  f="$HOME/.config/WSJT-X.ini"
  grep -qx 'CATSerialPort=/dev/radio-cat' "$f"
  grep -qx 'CATSerialRate=9600' "$f"
  grep -qx 'PTTMethod=PTT_method_CAT' "$f"
  grep -qx 'PTTport=CAT' "$f"
  grep -qx 'CATNetworkPort=127.0.0.1:4532' "$f"
  run ! grep -q '^SoundInName=' "$f"
  run ! grep -q '^SoundOutName=' "$f"
  # rigctld keys the radio for cat even without a CAT rig, so the app talks to it.
  grep -qx 'Rig=Hamlib NET rigctl' "$f"
}

@test "wsjtx/js8call: a CAT radio is reached through rigctld (Hamlib NET rigctl), else Rig=None" {
  export XX_RIG_NAME='Yaesu FT-891' XX_RIG_MODEL=1036 XX_PTT_METHOD=cat
  for a in WSJT-X:wsjtx JS8Call:js8call; do
    template_render "$T/${a#*:}.ini.tmpl" "$HOME/.config/${a%%:*}.ini"
    grep -qx 'Rig=Hamlib NET rigctl' "$HOME/.config/${a%%:*}.ini"
    grep -qx 'CATNetworkPort=127.0.0.1:4532' "$HOME/.config/${a%%:*}.ini"
    grep -qx 'PTTMethod=PTT_method_CAT' "$HOME/.config/${a%%:*}.ini"
  done
  export XX_CAT_DEV=none XX_RIG_MODEL=1 XX_PTT_METHOD=vox
  template_render "$T/wsjtx.ini.tmpl" "$HOME/.config/WSJT-X.ini"
  grep -qx 'Rig=None' "$HOME/.config/WSJT-X.ini"
  grep -qx 'PTTMethod=PTT_method_VOX' "$HOME/.config/WSJT-X.ini"
}

@test "wsjtx/js8call: sound names are the PipeWire/Pulse node names; none found keeps the user's" {
  export XX_AUDIO_PULSE_IN=alsa_input.usb-C-Media_Electronics_Inc._USB_PnP_Sound_Device-00.mono-fallback
  export XX_AUDIO_PULSE_OUT=alsa_output.usb-C-Media_Electronics_Inc._USB_PnP_Sound_Device-00.analog-stereo
  template_render "$T/js8call.ini.tmpl" "$HOME/.config/JS8Call.ini"
  grep -qx "SoundInName=$XX_AUDIO_PULSE_IN" "$HOME/.config/JS8Call.ini"
  grep -qx "SoundOutName=$XX_AUDIO_PULSE_OUT" "$HOME/.config/JS8Call.ini"
  printf '[Configuration]\nSoundInName=mine\n' > "$HOME/.config/WSJT-X.ini"
  unset XX_AUDIO_PULSE_IN XX_AUDIO_PULSE_OUT
  template_render "$T/wsjtx.ini.tmpl" "$HOME/.config/WSJT-X.ini"
  grep -qx 'SoundInName=mine' "$HOME/.config/WSJT-X.ini"
}

@test "ini values follow Qt quoting: comma device quoted, quote and backslash escaped, @ doubled" {
  export XX_AUDIO_PULSE_IN='plughw:CARD=CODEC,DEV=0' XX_AUDIO_PULSE_OUT='say "hi" \\ x' XX_CAT_DEV='@dev'
  template_render "$T/wsjtx.ini.tmpl" "$HOME/.config/WSJT-X.ini"
  f="$HOME/.config/WSJT-X.ini"
  grep -qxF 'SoundInName="plughw:CARD=CODEC,DEV=0"' "$f"
  grep -qxF 'SoundOutName="say \"hi\" \\\\ x"' "$f"
  grep -qxF 'CATSerialPort=@@dev' "$f"
}

@test "ini merge: a quoted value replaces the old value cleanly" {
  printf '[Configuration]\nSoundInName=old\n' > "$HOME/.config/WSJT-X.ini"
  export XX_AUDIO_PULSE_IN='a,b'
  template_render "$T/wsjtx.ini.tmpl" "$HOME/.config/WSJT-X.ini"
  grep -qxF 'SoundInName="a,b"' "$HOME/.config/WSJT-X.ini"
}

# ---- JSON (Pat) ----

@test "pat: JSON has mycall and locator, mode 600" {
  printf 'winlink=pw1\n' > "$XX_CONFIG_DIR/secrets.conf"
  XX_WINLINK_PASS=pw1
  template_render "$T/pat.json.tmpl" "$HOME/.config/pat/config.json"
  f="$HOME/.config/pat/config.json"
  [ "$(jq -r .mycall "$f")" = KD7ABC ]
  [ "$(jq -r .locator "$f")" = CN87up ]
  [ "$(jq -r .secure_login_password "$f")" = pw1 ]
  [ "$(mode_of "$f")" = 600 ]
}

@test "pat: JSON-special characters in the password stay valid JSON" {
  XX_WINLINK_PASS='p"w\x'
  template_render "$T/pat.json.tmpl" "$HOME/.config/pat/config.json"
  [ "$(jq -r .secure_login_password "$HOME/.config/pat/config.json")" = 'p"w\x' ]
}

@test "pat: merge keeps user keys and other rigs, tightens mode to 600" {
  mkdir -p "$HOME/.config/pat"
  printf '{"mycall":"OLD","http_addr":"0.0.0.0:9999","hamlib_rigs":{"mine":{"address":"x:1"}}}\n' > "$HOME/.config/pat/config.json"
  chmod 644 "$HOME/.config/pat/config.json"
  XX_WINLINK_PASS=pw1
  export XX_PTT_METHOD=cat
  template_render "$T/pat.json.tmpl" "$HOME/.config/pat/config.json"
  f="$HOME/.config/pat/config.json"
  [ "$(jq -r .mycall "$f")" = KD7ABC ]
  [ "$(jq -r .http_addr "$f")" = 0.0.0.0:9999 ]
  [ "$(jq -r '.hamlib_rigs.mine.address' "$f")" = x:1 ]
  [ "$(jq -r '.hamlib_rigs | keys | length' "$f")" = 2 ]
  [ "$(mode_of "$f")" = 600 ]
  [ "$(mode_of "$f.amrron-bak")" = 600 ]
}

@test "pat: an empty password never wipes an existing one" {
  mkdir -p "$HOME/.config/pat"
  printf '{"secure_login_password":"keepme"}\n' > "$HOME/.config/pat/config.json"
  XX_WINLINK_PASS=''
  template_render "$T/pat.json.tmpl" "$HOME/.config/pat/config.json"
  [ "$(jq -r .secure_login_password "$HOME/.config/pat/config.json")" = keepme ]
}

@test "pat: invalid existing JSON fails without touching it" {
  mkdir -p "$HOME/.config/pat"
  printf '{not json' > "$HOME/.config/pat/config.json"
  XX_WINLINK_PASS=pw1
  run -1 template_render "$T/pat.json.tmpl" "$HOME/.config/pat/config.json"
  [[ "$output" == *config.json* ]]
  [ "$(cat "$HOME/.config/pat/config.json")" = '{not json' ]
}

@test "pat: rts keying goes through rigctld too (rig for ARDOP and VARA; ardopcf keys ARDOP itself)" {
  XX_WINLINK_PASS=pw1
  export XX_PTT_METHOD=rts XX_PTT_DEV=/dev/radio-ptt
  template_render "$T/pat.json.tmpl" "$HOME/.config/pat/config.json"
  f="$HOME/.config/pat/config.json"
  [ "$(jq -r '.ardop.rig' "$f")" = amrron-radio ]
  [ "$(jq -r '.ardop.ptt_ctrl' "$f")" = false ]
  [ "$(jq -r '.varahf.rig' "$f")" = amrron-radio ]
  [ "$(jq -r '.varahf.ptt_ctrl' "$f")" = true ]
  [ "$(jq -r '.varafm.rig' "$f")" = amrron-radio ]
  [ "$(jq -r '.varafm.ptt_ctrl' "$f")" = true ]
}

@test "pat: vox keying writes explicit no-rig, no-ptt_ctrl values and no hamlib rig" {
  XX_WINLINK_PASS=pw1
  export XX_PTT_METHOD=vox
  template_render "$T/pat.json.tmpl" "$HOME/.config/pat/config.json"
  f="$HOME/.config/pat/config.json"
  [ "$(jq '.hamlib_rigs | has("amrron-radio")' "$f")" = false ]
  [ "$(jq -r '.ardop.rig' "$f")" = "" ]
  [ "$(jq -r '.ardop.ptt_ctrl' "$f")" = false ]
  [ "$(jq -r '.varahf.rig' "$f")" = "" ]
  [ "$(jq -r '.varahf.ptt_ctrl' "$f")" = false ]
  [ "$(jq -r '.varafm.rig' "$f")" = "" ]
  [ "$(jq -r '.varafm.ptt_ctrl' "$f")" = false ]
  [ "$(jq -r .mycall "$f")" = KD7ABC ]
}

@test "pat: switching an existing config from cat to vox turns rig and ptt_ctrl off" {
  XX_WINLINK_PASS=pw1
  f="$HOME/.config/pat/config.json"
  export XX_PTT_METHOD=cat
  template_render "$T/pat.json.tmpl" "$f"
  [ "$(jq -r '.varahf.ptt_ctrl' "$f")" = true ]
  export XX_PTT_METHOD=vox
  template_render "$T/pat.json.tmpl" "$f"
  [ "$(jq -r '.ardop.rig' "$f")" = "" ]
  [ "$(jq -r '.ardop.ptt_ctrl' "$f")" = false ]
  [ "$(jq -r '.varahf.rig' "$f")" = "" ]
  [ "$(jq -r '.varahf.ptt_ctrl' "$f")" = false ]
  [ "$(jq -r '.varafm.rig' "$f")" = "" ]
  [ "$(jq -r '.varafm.ptt_ctrl' "$f")" = false ]
}

@test "pat: an existing cat config with an empty rig switches to vox with ptt_ctrl off" {
  XX_WINLINK_PASS=pw1
  f="$HOME/.config/pat/config.json"
  mkdir -p "$HOME/.config/pat"
  printf '{"ardop":{"rig":"","ptt_ctrl":true},"varahf":{"rig":"","ptt_ctrl":true},"varafm":{"rig":"","ptt_ctrl":true}}\n' > "$f"
  export XX_PTT_METHOD=vox
  template_render "$T/pat.json.tmpl" "$f"
  [ "$(jq -r '.ardop.ptt_ctrl' "$f")" = false ]
  [ "$(jq -r '.varahf.ptt_ctrl' "$f")" = false ]
  [ "$(jq -r '.varafm.ptt_ctrl' "$f")" = false ]
  [ "$(jq -r '.ardop.rig' "$f")" = "" ]
}

@test "pat: ARDOP keying moved to ardopcf, so an old ardop.ptt_ctrl true is switched off (no double keying)" {
  XX_WINLINK_PASS=pw1
  f="$HOME/.config/pat/config.json"
  mkdir -p "$HOME/.config/pat"
  printf '{"ardop":{"rig":"amrron-radio","ptt_ctrl":true}}\n' > "$f"
  export XX_PTT_METHOD=cat
  template_render "$T/pat.json.tmpl" "$f"
  [ "$(jq -r '.ardop.ptt_ctrl' "$f")" = false ]
  [ "$(jq -r '.ardop.rig' "$f")" = amrron-radio ]
  [ "$(jq -r '.varahf.ptt_ctrl' "$f")" = true ]
}

@test "pat: a value that would make new JSON invalid is refused" {
  XX_WINLINK_PASS=$'bad\x01ctl'
  run -1 template_render "$T/pat.json.tmpl" "$HOME/.config/pat/config.json"
  [[ "$output" == *config.json* ]]
  [ ! -e "$HOME/.config/pat/config.json" ]
}

@test "pat: ardop and rigctld entries are present" {
  XX_WINLINK_PASS=pw1
  export XX_PTT_METHOD=cat
  template_render "$T/pat.json.tmpl" "$HOME/.config/pat/config.json"
  f="$HOME/.config/pat/config.json"
  [ "$(jq -r '.ardop.addr' "$f")" = localhost:8515 ]
  [ "$(jq -r '.ardop.ptt_ctrl' "$f")" = false ]
  [ "$(jq -r '.ardop.rig' "$f")" = amrron-radio ]
  [ "$(jq -r '.hamlib_rigs["amrron-radio"].address' "$f")" = localhost:4532 ]
}

@test "pat: a new file gets Pat's defaults, web page on localhost, modem addresses (cat, rts, vox)" {
  XX_WINLINK_PASS=pw1
  f="$HOME/.config/pat/config.json"
  for ptt in cat rts vox; do
    rm -f "$f"
    export XX_PTT_METHOD=$ptt XX_PTT_DEV=/dev/radio-ptt
    template_render "$T/pat.json.tmpl" "$f"
    [ "$(jq -r .http_addr "$f")" = localhost:8080 ]
    [ "$(jq -r .varahf.addr "$f")" = localhost:8300 ]
    [ "$(jq -r .varahf.bandwidth "$f")" = 2300 ]
    [ "$(jq -r .varafm.addr "$f")" = localhost:8300 ]
    [ "$(jq -r .ardop.addr "$f")" = localhost:8515 ]
    [ "$(jq -r .ardop.connect_requests "$f")" = 10 ]
    [ "$(jq -r .telnet.listen_addr "$f")" = :8774 ]
    [ "$(jq -r .connect_aliases.telnet "$f")" = 'telnet://{mycall}:CMSTelnet@cms.winlink.org:8772/wl2k' ]
    [ "$(jq -r .auto_download_size_limit "$f")" = -1 ]
    [ "$(jq -r .mycall "$f")" = KD7ABC ]
  done
}

@test "pat: an existing file keeps a custom http_addr and modem addresses, missing ones are added" {
  XX_WINLINK_PASS=pw1
  f="$HOME/.config/pat/config.json"
  mkdir -p "$HOME/.config/pat"
  printf '{"http_addr":"0.0.0.0:9090","varahf":{"addr":"192.168.1.5:8300"},"ardop":{"addr":"localhost:9515"},"motd":["mine"]}\n' > "$f"
  export XX_PTT_METHOD=cat
  template_render "$T/pat.json.tmpl" "$f"
  [ "$(jq -r .http_addr "$f")" = 0.0.0.0:9090 ]
  [ "$(jq -r .varahf.addr "$f")" = 192.168.1.5:8300 ]
  [ "$(jq -r .ardop.addr "$f")" = localhost:9515 ]
  [ "$(jq -r .varafm.addr "$f")" = localhost:8300 ]
  [ "$(jq -r .varahf.rig "$f")" = amrron-radio ]
  [ "$(jq -c .motd "$f")" = '["mine"]' ]
  # only the addresses are filled in an existing file, not every Pat default
  [ "$(jq 'has("telnet")' "$f")" = false ]
}

@test "pat: an existing file with no http_addr or empty modem addresses gets the safe defaults" {
  XX_WINLINK_PASS=pw1
  f="$HOME/.config/pat/config.json"
  mkdir -p "$HOME/.config/pat"
  printf '{"mycall":"OLD","varafm":{"addr":""}}\n' > "$f"
  export XX_PTT_METHOD=rts XX_PTT_DEV=/dev/radio-ptt
  template_render "$T/pat.json.tmpl" "$f"
  [ "$(jq -r .http_addr "$f")" = localhost:8080 ]
  [ "$(jq -r .varahf.addr "$f")" = localhost:8300 ]
  [ "$(jq -r .varafm.addr "$f")" = localhost:8300 ]
  [ "$(jq -r .ardop.addr "$f")" = localhost:8515 ]
}

# ---- XML (fldigi) ----

@test "fldigi: fresh file has real element names and hamlib rig settings" {
  export XX_RIG_MODEL=1049 XX_RIG_BAUD=19200 XX_PTT_METHOD=cat
  template_render "$T/fldigi_def.xml.tmpl" "$HOME/.fldigi/fldigi_def.xml"
  f="$HOME/.fldigi/fldigi_def.xml"
  grep -q '<MYCALL>KD7ABC</MYCALL>' "$f"
  grep -q '<MYLOC>CN87up</MYLOC>' "$f"
  grep -q '<MYNAME>Pat Smith</MYNAME>' "$f"
  # CAT goes through rigctld: Hamlib NET rigctl (model 2) on 127.0.0.1:4532.
  grep -q '<HAMRIGMODEL>2</HAMRIGMODEL>' "$f"
  grep -q '<HAMRIGBAUDRATE>6</HAMRIGBAUDRATE>' "$f"
  grep -q '<HAMRIGDEVICE>127.0.0.1:4532</HAMRIGDEVICE>' "$f"
  grep -q '<CHKUSEHAMLIBIS>1</CHKUSEHAMLIBIS>' "$f"
}

@test "fldigi: XML special characters in the name are escaped" {
  export XX_NAME_OP='Tom & <Jerry>'
  template_render "$T/fldigi_def.xml.tmpl" "$HOME/.fldigi/fldigi_def.xml"
  grep -q '<MYNAME>Tom &amp; &lt;Jerry&gt;</MYNAME>' "$HOME/.fldigi/fldigi_def.xml"
}

@test "fldigi: merge replaces only managed element text, keeps the rest" {
  mkdir -p "$HOME/.fldigi"
  cat > "$HOME/.fldigi/fldigi_def.xml" <<'X'
<FLDIGI_DEFS>

<MYCALL>OLD</MYCALL>

<MYQTH>Boise</MYQTH>

<WF_CURSOR>9</WF_CURSOR>

</FLDIGI_DEFS>
X
  template_render "$T/fldigi_def.xml.tmpl" "$HOME/.fldigi/fldigi_def.xml"
  f="$HOME/.fldigi/fldigi_def.xml"
  grep -q '<MYCALL>KD7ABC</MYCALL>' "$f"
  run -1 grep -q OLD "$f"
  grep -q '<MYQTH>Boise</MYQTH>' "$f"
  grep -q '<WF_CURSOR>9</WF_CURSOR>' "$f"
  grep -q '<MYLOC>CN87up</MYLOC>' "$f"
  # new elements land inside the root element
  [ "$(tail -n 1 "$f")" = '</FLDIGI_DEFS>' ]
  [ "$(grep -c '<MYCALL>' "$f")" = 1 ]
}

# ---- flrig, ardop, direwolf ----

@test "flrig: serial keys use flrig's own names and baud index" {
  export XX_RIG_BAUD=38400 XX_PTT_METHOD=rts XX_PTT_DEV=/dev/radio-cat
  template_render "$T/flrig.prefs.tmpl" "$HOME/.flrig/NONE.prefs"
  f="$HOME/.flrig/NONE.prefs"
  grep -qx 'xcvr_serial_port:/dev/radio-cat' "$f"
  grep -qx 'serial_baudrate:7' "$f"
  grep -qx 'ptt_via_rts:1' "$f"
  grep -qx 'ptt_via_cat:0' "$f"
}

@test "flrig: flrig.prefs gets xcvr_name, created with the FLTK header" {
  export XX_FLRIG_RIG=IC-7300
  template_render "$T/flrig-state.prefs.tmpl" "$HOME/.flrig/flrig.prefs"
  f="$HOME/.flrig/flrig.prefs"
  grep -qx 'xcvr_name:IC-7300' "$f"
  grep -qx '; vendor: w1hkj.com' "$f"
  grep -qx '; application: flrig' "$f"
  grep -qx '\[.\]' "$f"
}

@test "flrig: existing flrig.prefs keeps other lines, xcvr_name replaced" {
  mkdir -p "$HOME/.flrig"
  printf '; FLTK preferences file format 1.0\n; vendor: w1hkj.com\n; application: flrig\n[.]\nxcvr_name:NONE\nlast_used:7\n' > "$HOME/.flrig/flrig.prefs"
  export XX_FLRIG_RIG=TS-590S
  template_render "$T/flrig-state.prefs.tmpl" "$HOME/.flrig/flrig.prefs"
  f="$HOME/.flrig/flrig.prefs"
  grep -qx 'xcvr_name:TS-590S' "$f"
  grep -qx 'last_used:7' "$f"
  [ "$(grep -c '^xcvr_name' "$f")" = 1 ]
}

@test "flrig: an unsafe rig name is refused, not rewritten" {
  export XX_FLRIG_RIG='../../etc/x'
  run -1 template_render "$T/flrig-state.prefs.tmpl" "$HOME/.flrig/flrig.prefs"
  [[ "$output" == *XX_FLRIG_RIG* ]]
  [ ! -e "$HOME/.flrig/flrig.prefs" ]
}

@test "render: a bad XX_RIG_MODEL is refused with a plain message" {
  export XX_RIG_MODEL=abc
  run -1 template_render "$T/fldigi_def.xml.tmpl" "$HOME/.fldigi/fldigi_def.xml"
  [[ "$output" == *XX_RIG_MODEL* ]]
  export XX_RIG_MODEL=0
  run -1 template_render "$T/fldigi_def.xml.tmpl" "$HOME/.fldigi/fldigi_def.xml"
}

@test "flrig: merge keeps other keys" {
  mkdir -p "$HOME/.flrig"
  printf '; FLTK preferences file format 1.0\n[.]\nmainx:50\nserial_baudrate:0\n' > "$HOME/.flrig/NONE.prefs"
  template_render "$T/flrig.prefs.tmpl" "$HOME/.flrig/NONE.prefs"
  f="$HOME/.flrig/NONE.prefs"
  grep -qx 'mainx:50' "$f"
  grep -qx 'serial_baudrate:5' "$f"
  [ "$(grep -c '^serial_baudrate:' "$f")" = 1 ]
}

@test "ardop.env: values rendered KEY=VALUE" {
  template_render "$T/ardop.env.tmpl" "$XX_CONFIG_DIR/ardop.env"
  grep -qx 'ARDOP_PORT=8515' "$XX_CONFIG_DIR/ardop.env"
  grep -qx 'ARDOP_CAPTURE=default' "$XX_CONFIG_DIR/ardop.env"
}

@test "ardop.env: ARDOP_CAT stays empty even with cat keying" {
  export XX_PTT_METHOD=cat
  template_render "$T/ardop.env.tmpl" "$XX_CONFIG_DIR/ardop.env"
  grep -qx 'ARDOP_CAT=' "$XX_CONFIG_DIR/ardop.env"
}

@test "direwolf: fresh file has MYCALL, ADEVICE and PTT for cat" {
  export XX_PTT_METHOD=cat XX_RIG_MODEL=1049
  template_render "$T/direwolf.conf.tmpl" "$HOME/.config/direwolf/direwolf.conf"
  f="$HOME/.config/direwolf/direwolf.conf"
  grep -qx 'MYCALL KD7ABC' "$f"
  grep -qx 'ADEVICE default default' "$f"
  grep -qx 'PTT RIG 2 localhost:4532' "$f"
}

@test "direwolf: merge replaces managed lines, appends missing, keeps the rest" {
  mkdir -p "$HOME/.config/direwolf"
  printf '# my notes\nMYCALL N0CALL\nCHANNEL 0\nMODEM 300\nPTT /dev/ttyUSB9 RTS\n' > "$HOME/.config/direwolf/direwolf.conf"
  export XX_PTT_METHOD=rts XX_PTT_DEV=/dev/radio-ptt
  template_render "$T/direwolf.conf.tmpl" "$HOME/.config/direwolf/direwolf.conf"
  f="$HOME/.config/direwolf/direwolf.conf"
  grep -qx '# my notes' "$f"
  grep -qx 'MODEM 300' "$f"
  grep -qx 'MYCALL KD7ABC' "$f"
  # rts keying goes through rigctld too: Dire Wolf never opens the serial port itself.
  grep -qx 'PTT RIG 2 localhost:4532' "$f"
  run ! grep -q 'RTS' "$f"
  grep -qx 'ADEVICE default default' "$f"
  [ "$(grep -c '^MYCALL' "$f")" = 1 ]
}

@test "direwolf: directives match case-insensitively and with leading spaces" {
  mkdir -p "$HOME/.config/direwolf"
  printf '  mycall N0CALL\n\tAdevice x y\n' > "$HOME/.config/direwolf/direwolf.conf"
  template_render "$T/direwolf.conf.tmpl" "$HOME/.config/direwolf/direwolf.conf"
  f="$HOME/.config/direwolf/direwolf.conf"
  grep -qx 'MYCALL KD7ABC' "$f"
  grep -qx 'ADEVICE default default' "$f"
  [ "$(grep -ci 'mycall' "$f")" = 1 ]
  [ "$(grep -ci 'adevice' "$f")" = 1 ]
}

@test "direwolf: switching to vox replaces the PTT line, and re-render is stable" {
  mkdir -p "$HOME/.config/direwolf"
  printf 'PTT /dev/ttyUSB9 RTS\n' > "$HOME/.config/direwolf/direwolf.conf"
  template_render "$T/direwolf.conf.tmpl" "$HOME/.config/direwolf/direwolf.conf"
  f="$HOME/.config/direwolf/direwolf.conf"
  run -1 grep -q '^PTT ' "$f"
  cp "$f" "$BATS_TEST_TMPDIR/once"
  template_render "$T/direwolf.conf.tmpl" "$f"
  cmp "$BATS_TEST_TMPDIR/once" "$f"
}

@test "direwolf: vox marker is #AMRRON-PTT, and an old #XX-PTT marker is recognised on re-render" {
  mkdir -p "$HOME/.config/direwolf"
  f="$HOME/.config/direwolf/direwolf.conf"
  printf 'MYCALL N0CALL\n#XX-PTT not used with VOX keying\n' > "$f"
  template_render "$T/direwolf.conf.tmpl" "$f"
  grep -qx '#AMRRON-PTT not used with VOX keying' "$f"
  run -1 grep -q 'XX-PTT' "$f"
  [ "$(grep -c 'PTT' "$f")" = 1 ]
  export XX_PTT_METHOD=cat
  printf '#XX-PTT not used with VOX keying\n' > "$f"
  template_render "$T/direwolf.conf.tmpl" "$f"
  [ "$(grep -c '^PTT ' "$f")" = 1 ]
  run -1 grep -q 'XX-PTT' "$f"
}

# ---- template_render_all ----

@test "render_all: renders every app with state ok to its destination" {
  prep_all
  run template_render_all
  [ "$status" -eq 0 ]
  [ -f "$HOME/.fldigi/fldigi_def.xml" ]
  [ -f "$HOME/.flrig/NONE.prefs" ]
  grep -qx 'xcvr_name:NONE' "$HOME/.flrig/flrig.prefs"
  [ -f "$HOME/.config/JS8Call.ini" ]
  [ -f "$HOME/.config/WSJT-X.ini" ]
  [ -f "$HOME/.config/pat/config.json" ]
  [ -f "$HOME/.config/direwolf/direwolf.conf" ]
  [ -f "$XX_CONFIG_DIR/ardop.env" ]
  grep -q 'rendered' "$XX_LOG_FILE"
}

@test "render_all: during Tri-Mode fldigi stays on the shared sound after a re-render (mode_fldigi_reapply)" {
  prep_all
  source "$REPO_ROOT/lib/radio.sh"; source "$REPO_ROOT/lib/modes.sh"
  template_render_all
  grep -q '<AUDIOIO>1</AUDIOIO>' "$HOME/.fldigi/fldigi_def.xml"
  mkdir -p "$XX_STATE_DIR"; : > "$XX_STATE_DIR/fldigi-shared-audio"
  run template_render_all
  [ "$status" -eq 0 ]
  grep -q '<AUDIOIO>2</AUDIOIO>' "$HOME/.fldigi/fldigi_def.xml"
}

@test "render_all: only apps with state ok are rendered; skips are logged" {
  prep_all
  state_set js8call 1.0 deb failed:network
  state_set wsjtx 1.0 deb skipped
  run template_render_all
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.config/JS8Call.ini" ]
  [ ! -e "$HOME/.config/WSJT-X.ini" ]
  [ -f "$HOME/.config/pat/config.json" ]
  grep -q 'skip.*JS8Call.ini' "$XX_LOG_FILE"
}

@test "render_all: radio.conf is parsed (never sourced); defaults without it" {
  prep_all
  template_render_all
  grep -q '<HAMRIGMODEL>1</HAMRIGMODEL>' "$HOME/.fldigi/fldigi_def.xml"
  grep -qx 'CATSerialPort=/dev/radio-cat' "$HOME/.config/WSJT-X.ini"
  printf 'XX_RIG_MODEL=1049\nXX_RIG_BAUD=115200\nXX_PTT_METHOD=cat\nXX_AUDIO_IN=$(touch %s/pwned)\n' "$BATS_TEST_TMPDIR" > "$XX_CONFIG_DIR/radio.conf"
  run template_render_all
  [ "$status" -eq 0 ]
  [ ! -e "$BATS_TEST_TMPDIR/pwned" ]
  grep -q '<HAMRIGMODEL>2</HAMRIGMODEL>' "$HOME/.fldigi/fldigi_def.xml"
  grep -q '<HAMRIGBAUDRATE>9</HAMRIGBAUDRATE>' "$HOME/.fldigi/fldigi_def.xml"
}

@test "render_all: a bad baud in radio.conf is refused with a fix" {
  prep_all
  printf 'XX_RIG_BAUD=1234\n' > "$XX_CONFIG_DIR/radio.conf"
  run -1 template_render_all
  [[ "$output" == *XX_RIG_BAUD* ]]
}

@test "render_all: one failure still renders the rest, then returns non-zero" {
  prep_all
  mkdir -p "$HOME/.config/pat"
  printf '{broken' > "$HOME/.config/pat/config.json"
  run template_render_all
  [ "$status" -ne 0 ]
  [ -f "$HOME/.config/direwolf/direwolf.conf" ]
  [ -f "$XX_CONFIG_DIR/ardop.env" ]
}

@test "render_all: password lands only in Pat's config, never in the log or other files" {
  prep_all
  run template_render_all
  [ "$status" -eq 0 ]
  [ "$(jq -r .secure_login_password "$HOME/.config/pat/config.json")" = s3cr3t-PW ]
  [ "$(mode_of "$HOME/.config/pat/config.json")" = 600 ]
  run grep -rl 's3cr3t-PW' "$HOME" --exclude=secrets.conf
  [ "$output" = "$HOME/.config/pat/config.json" ]
  run -1 grep -q 's3cr3t-PW' "$XX_LOG_FILE"
}

@test "render_all: second run backs up nothing new and is stable" {
  prep_all
  template_render_all
  cp "$HOME/.config/WSJT-X.ini" "$BATS_TEST_TMPDIR/w1"
  template_render_all
  cmp "$BATS_TEST_TMPDIR/w1" "$HOME/.config/WSJT-X.ini"
  [ ! -e "$HOME/.config/WSJT-X.ini.amrron-bak" ]
}

@test "render_all: no identity yet means skip quietly, rc 0" {
  state_set pat 1.0 deb ok
  unset XX_CALL XX_GRID XX_NAME_OP
  run template_render_all
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.config/pat/config.json" ]
  grep -q 'amrron user' "$XX_LOG_FILE"
}

@test "render: rts keying without a PTT device is refused with a fix" {
  export XX_PTT_METHOD=rts XX_PTT_DEV=none
  run -1 template_render "$T/direwolf.conf.tmpl" "$HOME/.config/direwolf/direwolf.conf"
  [[ "$output" == *XX_PTT_DEV* ]]
  [ ! -e "$HOME/.config/direwolf/direwolf.conf" ]
}

@test "render_all: cat keying without a CAT rig warns that the radio command is needed" {
  prep_all
  printf 'XX_PTT_METHOD=cat\nXX_RIG_MODEL=1\n' > "$XX_CONFIG_DIR/radio.conf"
  run template_render_all
  [ "$status" -eq 0 ]
  grep -q 'WARN.*no CAT rig' "$XX_LOG_FILE"
  grep -qx 'Rig=Hamlib NET rigctl' "$HOME/.config/WSJT-X.ini"
}

@test "render_all: radio.conf audio names reach each app in its own format" {
  prep_all
  cat > "$XX_CONFIG_DIR/radio.conf" <<'C'
XX_AUDIO_IN=plughw:CARD=Device,DEV=0
XX_AUDIO_OUT=plughw:CARD=Device,DEV=0
XX_AUDIO_ALSA_IN=plughw:CARD=Device,DEV=0
XX_AUDIO_ALSA_OUT=plughw:CARD=Device,DEV=0
XX_AUDIO_PULSE_IN=alsa_input.usb-dev.mono-fallback
XX_AUDIO_PULSE_OUT=alsa_output.usb-dev.analog-stereo
XX_AUDIO_PA_IN=USB PnP Sound Device: USB Audio (hw:1,0)
XX_AUDIO_PA_OUT=USB PnP Sound Device: USB Audio (hw:1,0)
XX_RIG_HANDSHAKE=None
C
  template_render_all
  grep -qx 'ADEVICE plughw:CARD=Device,DEV=0 plughw:CARD=Device,DEV=0' "$HOME/.config/direwolf/direwolf.conf"
  grep -qx 'ARDOP_CAPTURE=plughw:CARD=Device,DEV=0' "$XX_CONFIG_DIR/ardop.env"
  grep -qx 'SoundInName=alsa_input.usb-dev.mono-fallback' "$HOME/.config/WSJT-X.ini"
  grep -qx 'SoundOutName=alsa_output.usb-dev.analog-stereo' "$HOME/.config/JS8Call.ini"
  grep -q '<PORTINDEVICE>USB PnP Sound Device: USB Audio (hw:1,0)</PORTINDEVICE>' "$HOME/.fldigi/fldigi_def.xml"
}

@test "render_all: XX_RIG_HANDSHAKE is loaded from radio.conf, default None" {
  prep_all
  ( _tpl_load_radio; [ "$XX_RIG_HANDSHAKE" = None ] )
  printf 'XX_RIG_HANDSHAKE=Hardware\n' > "$XX_CONFIG_DIR/radio.conf"
  ( _tpl_load_radio; [ "$XX_RIG_HANDSHAKE" = Hardware ] )
}

# ---- fix round 2: rts radios key through rigctld exactly like CAT radios ----
@test "wsjtx/js8call: rts keying renders like CAT (NET rigctl, PTT_method_CAT, PTTport=CAT)" {
  export XX_RIG_MODEL=1 XX_CAT_DEV=none XX_PTT_METHOD=rts XX_PTT_DEV=/dev/digirig
  for a in WSJT-X:wsjtx JS8Call:js8call; do
    f="$HOME/.config/${a%%:*}.ini"
    template_render "$T/${a#*:}.ini.tmpl" "$f"
    grep -qx 'Rig=Hamlib NET rigctl' "$f"
    grep -qx 'CATNetworkPort=127.0.0.1:4532' "$f"
    grep -qx 'PTTMethod=PTT_method_CAT' "$f"
    grep -qx 'PTTport=CAT' "$f"
    run ! grep -q '/dev/digirig' "$f"
  done
}

@test "fldigi: rts keying goes through rigctld (model 2, hamlib PTT, no RTS/TTY PTT)" {
  export XX_RIG_MODEL=1 XX_CAT_DEV=none XX_PTT_METHOD=rts XX_PTT_DEV=/dev/digirig
  f="$HOME/.fldigi/fldigi_def.xml"
  template_render "$T/fldigi_def.xml.tmpl" "$f"
  grep -q '<HAMRIGMODEL>2</HAMRIGMODEL>' "$f"
  grep -q '<HAMRIGDEVICE>127.0.0.1:4532</HAMRIGDEVICE>' "$f"
  grep -q '<HAMLIBCMDPTT>1</HAMLIBCMDPTT>' "$f"
  grep -q '<TTYPTT>0</TTYPTT>' "$f"
  grep -q '<RTSPTT>0</RTSPTT>' "$f"
}

@test "fldigi: cat keys through hamlib; vox keys nothing (no hamlib, RTS or TTY PTT)" {
  f="$HOME/.fldigi/fldigi_def.xml"
  export XX_RIG_MODEL=1036 XX_PTT_METHOD=cat
  template_render "$T/fldigi_def.xml.tmpl" "$f"
  grep -q '<HAMLIBCMDPTT>1</HAMLIBCMDPTT>' "$f"
  grep -q '<TTYPTT>0</TTYPTT>' "$f"
  grep -q '<RTSPTT>0</RTSPTT>' "$f"
  export XX_RIG_MODEL=1 XX_PTT_METHOD=vox
  template_render "$T/fldigi_def.xml.tmpl" "$f"
  grep -q '<HAMLIBCMDPTT>0</HAMLIBCMDPTT>' "$f"
  grep -q '<TTYPTT>0</TTYPTT>' "$f"
  grep -q '<RTSPTT>0</RTSPTT>' "$f"
}

# ---- no callsign yet (NOCALL) and no grid ----
prep_nocall() {
  export XX_CALL=NOCALL XX_GRID=""
  prep_all
  for a in flmsg flamp arim garim varim; do state_set "$a" 1.0 tarball ok; done
}
all_dests() { _tpl_derive >/dev/null 2>&1; _tpl_table | cut -d'|' -f3; }

@test "nocall: every app config renders with NOCALL and a blank grid, each one valid" {
  prep_nocall
  run template_render_all
  [ "$status" -eq 0 ]
  while IFS= read -r f; do [ -s "$f" ] || { echo "missing $f"; false; }; done < <(all_dests)
  jq -e '.mycall == "NOCALL" and .locator == ""' "$HOME/.config/pat/config.json"
  for a in WSJT-X JS8Call; do
    grep -qx 'MyCall=NOCALL' "$HOME/.config/$a.ini"
    grep -qx 'MyGrid=' "$HOME/.config/$a.ini"
  done
  grep -q '<MYCALL>NOCALL</MYCALL>' "$HOME/.fldigi/fldigi_def.xml"
  grep -q '<MYLOC></MYLOC>' "$HOME/.fldigi/fldigi_def.xml"
  grep -qx 'MYCALL NOCALL' "$HOME/.config/direwolf/direwolf.conf"
  grep -qx 'mycall:NOCALL' "$HOME/.nbems/FLMSG.prefs"
  grep -qx 'mycall:NOCALL' "$HOME/.nbems/FLAMP/FLAMP.prefs"
  for a in arim garim varim; do
    [ "$(grep -c '^mycall=NOCALL$' "$HOME/$a/$a.ini")" -eq 2 ]
    # ARIM needs a well-formed grid or none at all: the key is left out.
    run -1 grep -q '^gridsq' "$HOME/$a/$a.ini"
  done
}

@test "nocall: JS8Call's auto-reply is off at start without a callsign" {
  prep_nocall
  template_render_all
  grep -qx 'AutoreplyOnAtStartup=false' "$HOME/.config/JS8Call.ini"
}

@test "nocall: with a real callsign from the start JS8Call's auto-reply is left alone" {
  prep_all
  template_render_all
  run -1 grep -q 'AutoreplyOnAtStartup' "$HOME/.config/JS8Call.ini"
}

@test "nocall: a callsign and grid saved later replace NOCALL and fill the grid in every app" {
  prep_nocall
  template_render_all
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87up\nXX_NAME_OP=Pat Smith\n' > "$XX_CONFIG_DIR/user.conf"
  run template_render_all
  [ "$status" -eq 0 ]
  while IFS= read -r f; do
    run -1 grep -q NOCALL "$f"
  done < <(all_dests)
  jq -e '.mycall == "KD7ABC" and .locator == "CN87up"' "$HOME/.config/pat/config.json"
  grep -qx 'MyGrid=CN87up' "$HOME/.config/WSJT-X.ini"
  grep -q '<MYLOC>CN87up</MYLOC>' "$HOME/.fldigi/fldigi_def.xml"
  grep -qx 'MYCALL KD7ABC' "$HOME/.config/direwolf/direwolf.conf"
  for a in arim garim varim; do grep -qx 'gridsq=CN87up' "$HOME/$a/$a.ini"; done
  # JS8Call's auto-reply goes back to JS8Call's own default once there is a callsign.
  grep -qx 'AutoreplyOnAtStartup=true' "$HOME/.config/JS8Call.ini"
  template_render_all
  grep -qx 'AutoreplyOnAtStartup=true' "$HOME/.config/JS8Call.ini"
}

@test "nocall: amrron user --edit and amrron grid re-render the apps with the new values" {
  prep_nocall
  template_render_all
  run "$REPO_ROOT/bin/dispatch" user --edit <<< $'kd7abc\n\n\n'
  [ "$status" -eq 0 ]
  grep -qx 'MyCall=KD7ABC' "$HOME/.config/WSJT-X.ini"
  grep -qx 'MyGrid=' "$HOME/.config/WSJT-X.ini"
  [[ "$output" != *"No callsign set"* ]]
  run "$REPO_ROOT/bin/dispatch" grid cn87
  [ "$status" -eq 0 ]
  grep -qx 'MyGrid=CN87' "$HOME/.config/JS8Call.ini"
  grep -qx 'gridsq=CN87' "$HOME/arim/arim.ini"
}

@test "nocall M3: JS8Call's auto-reply is put back only while it still holds our false" {
  prep_nocall
  template_render_all
  sed -i 's/^AutoreplyOnAtStartup=false$/AutoreplyOnAtStartup=maybe/' "$HOME/.config/JS8Call.ini"
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\n' > "$XX_CONFIG_DIR/user.conf"
  template_render_all
  grep -qx 'AutoreplyOnAtStartup=maybe' "$HOME/.config/JS8Call.ini"
  [ ! -e "$XX_STATE_DIR/nocall-off/js8call" ]
}

@test "nocall M3: JS8Call open while the callsign is saved: told to close it, put back on the next run" {
  prep_nocall
  template_render_all
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\n' > "$XX_CONFIG_DIR/user.conf"
  PGREP_STUB_RUNNING=js8call run template_render_all
  [ "$status" -eq 0 ]
  [[ "$output" == *"Close JS8Call"* ]]
  [ -e "$XX_STATE_DIR/nocall-off/js8call" ]
  # JS8Call closing writes its own settings back over ours.
  sed -i 's/^AutoreplyOnAtStartup=true$/AutoreplyOnAtStartup=false/; s/^MyCall=KD7ABC$/MyCall=NOCALL/' "$HOME/.config/JS8Call.ini"
  run template_render_all
  grep -qx 'AutoreplyOnAtStartup=true' "$HOME/.config/JS8Call.ini"
  grep -qx 'MyCall=KD7ABC' "$HOME/.config/JS8Call.ini"
  [ ! -e "$XX_STATE_DIR/nocall-off/js8call" ]
}
