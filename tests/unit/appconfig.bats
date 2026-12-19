#!/usr/bin/env bats
# Phase 1.1 G5 item 11: callsign/grid written into flmsg, flamp, ARIM, gARIM and vARIM.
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
}

prep() {
  id_save
  unset XX_CALL XX_GRID XX_NAME_OP
  for a in "$@"; do state_set "$a" 1.0 tarball ok; done
}

# The model arim.ini / garim.ini shipped in the author's packages (cut down: two [tnc]
# sections, an [arim] section, comments with = in them).
model_ini() {
  cat <<'EOF'
# Example configuration file.
[tnc]
ipaddr = 127.0.0.1
port = 8515
mycall = NOCALL
netcall = QST
gridsq = FN31
name = TNC-1
#tnc-init-cmd = LEADER 300
[tnc]
interface = serial
mycall = NOCALL
gridsq = FN31
[arim]
# the From: call
mycall = NOCALL
# ac-allow = NW8L*, W1AW
max-file-size = 4096
[ui]
font-size = 14
EOF
}

@test "flmsg: FLMSG.prefs gets mycall and the version marker flmsg needs to read it" {
  prep flmsg
  run template_render_all
  [ "$status" -eq 0 ]
  F="$HOME/.nbems/FLMSG.prefs"
  grep -qx 'mycall:KD7ABC' "$F"
  grep -q '^version:' "$F"
  grep -qx '\[\.\]' "$F"
}

@test "flmsg: an existing FLMSG.prefs keeps the user's other settings" {
  prep flmsg
  mkdir -p "$HOME/.nbems"
  printf '; FLTK preferences file format 1.0\n; vendor: w1hkj.com\n; application: FLMSG\n\n[.]\n\nversion:4.0.24\nmycall:N0CALL\nmytel:555-1234\n' > "$HOME/.nbems/FLMSG.prefs"
  template_render_all
  F="$HOME/.nbems/FLMSG.prefs"
  grep -qx 'mycall:KD7ABC' "$F"
  grep -qx 'mytel:555-1234' "$F"
  [ "$(grep -c '^mycall:' "$F")" -eq 1 ]
}

@test "flamp: FLAMP/FLAMP.prefs gets mycall" {
  prep flamp
  run template_render_all
  [ "$status" -eq 0 ]
  F="$HOME/.nbems/FLAMP/FLAMP.prefs"
  grep -qx 'mycall:KD7ABC' "$F"
  grep -q '^version:' "$F"
}

@test "garim: every mycall and gridsq in the model garim.ini is set; comments and other keys kept" {
  prep garim
  mkdir -p "$HOME/garim"
  model_ini > "$HOME/garim/garim.ini"
  run template_render_all
  [ "$status" -eq 0 ]
  F="$HOME/garim/garim.ini"
  [ "$(grep -c '^mycall=KD7ABC$' "$F")" -eq 3 ]
  [ "$(grep -c '^gridsq=CN87up$' "$F")" -eq 2 ]
  run -1 grep -q 'NOCALL' "$F"
  grep -qx 'port = 8515' "$F"
  grep -qx '# ac-allow = NW8L\*, W1AW' "$F"
  grep -qx 'font-size = 14' "$F"
  [ "$(grep -c '^\[tnc\]$' "$F")" -eq 2 ]
}

@test "arim: a missing arim.ini is created with the call in [tnc] and [arim]" {
  prep arim
  run template_render_all
  [ "$status" -eq 0 ]
  F="$HOME/arim/arim.ini"
  [ -f "$F" ]
  awk '/^\[tnc\]/{s="tnc"} /^\[arim\]/{s="arim"} /^mycall=KD7ABC$/{print s}' "$F" | sort | tr '\n' ' ' | grep -qx 'arim tnc '
}

@test "varim: [port] mycall/gridsq and [arim] mycall are set" {
  prep varim
  mkdir -p "$HOME/varim"
  printf '[port]\nip-addr = 127.0.0.1\nmycall = NOCALL\ngridsq = FN31\nptt-mode = DTR\n[port]\nmycall = NOCALL\ngridsq = FN31\n[arim]\nmycall = NOCALL\n' > "$HOME/varim/varim.ini"
  template_render_all
  F="$HOME/varim/varim.ini"
  [ "$(grep -c '^mycall=KD7ABC$' "$F")" -eq 3 ]
  [ "$(grep -c '^gridsq=CN87up$' "$F")" -eq 2 ]
  grep -qx 'ptt-mode = DTR' "$F"
}

@test "not installed: nothing is written for flmsg, flamp or the ARIM family" {
  prep
  run template_render_all
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.nbems" ]
  [ ! -e "$HOME/garim" ] && [ ! -e "$HOME/arim" ] && [ ! -e "$HOME/varim" ]
}

# ---- ARIM family launcher: the author's portable binaries read <name>.ini from $PWD ----

# Load the catalog and hooks; fake the download+unpack so only our hook code runs.
load_apps() {
  for l in journal download catalog methods; do source "$REPO_ROOT/lib/$l.sh"; done
  cat_load "$REPO_ROOT/apps.sh"
  _m_apt_ensure() { :; }
  m_tarball_install() {
    _m_tarball_paths "$1" || return 1
    mkdir -p "$_M_TDIR/files" "$_M_TDIR/doc" "$HOME/.local/bin"
    printf '#!/bin/sh\necho "ran in $PWD"\n' > "$_M_TDIR/$1"; chmod +x "$_M_TDIR/$1"
    printf '[tnc]\nmycall = NOCALL\n' > "$_M_TDIR/$1.ini"
    : > "$_M_TDIR/in.mbox"; printf 'help\n' > "$_M_TDIR/doc/help.txt"
    [ "$1" = arim ] || printf 'PNG' > "$_M_TDIR/$1.png"
    ln -sfn "$_M_TDIR/$1" "$_M_TLINK"
  }
}

@test "garim: install seeds ~/garim once and the launcher starts gARIM there" {
  load_apps
  run garim::install
  [ "$status" -eq 0 ]
  [ -f "$HOME/garim/garim.ini" ] && [ -f "$HOME/garim/in.mbox" ] && [ -d "$HOME/garim/files" ]
  L="$HOME/.local/bin/garim"
  [ -x "$L" ] && [ ! -L "$L" ]
  cd "$BATS_TEST_TMPDIR"
  run "$L"
  [ "$output" = "ran in $HOME/garim" ]
  [ -f "$HOME/.local/share/applications/garim.desktop" ]
  run garim::check
  [ "$status" -eq 0 ]
}

@test "garim: reinstalling keeps your garim.ini and mailboxes" {
  load_apps
  garim::install
  printf 'mine\n' > "$HOME/garim/garim.ini"; printf 'msg\n' > "$HOME/garim/in.mbox"
  garim::install
  [ "$(cat "$HOME/garim/garim.ini")" = mine ]
  [ "$(cat "$HOME/garim/in.mbox")" = msg ]
}

@test "arim/varim: same launcher; an old plain link counts as not installed (so it is redone)" {
  load_apps
  arim::install && varim::install
  cd "$BATS_TEST_TMPDIR"
  run "$HOME/.local/bin/arim";  [ "$output" = "ran in $HOME/arim" ]
  run "$HOME/.local/bin/varim"; [ "$output" = "ran in $HOME/varim" ]
  _m_tarball_paths arim
  ln -sfn "$_M_TDIR/arim" "$HOME/.local/bin/arim"
  run arim::check
  [ "$status" -ne 0 ]
}

@test "garim: remove deletes the program, launcher and menu entry but keeps ~/garim" {
  load_apps
  garim::install
  run garim::remove
  [ "$status" -eq 0 ]
  [ ! -e "$HOME/.local/bin/garim" ]
  [ ! -e "$HOME/.local/share/applications/garim.desktop" ]
  [ -f "$HOME/garim/garim.ini" ]
}

@test "review: gARIM and vARIM menu entries use the icon from the package" {
  load_apps
  garim::install
  _m_tarball_paths garim
  grep -qx "Icon=$_M_TDIR/garim.png" "$HOME/.local/share/applications/garim.desktop"
}

# ---- NOCALL / blank grid (review I1, I2, M3) ----
# The model files exactly as the authors' packages seed them (apps.sh _apps_arim_install).
model_varim() {
  cat <<'EOF'
[port]
ipaddr = 127.0.0.1
mycall = NOCALL
gridsq = FN31
listen = ON
[port]
mycall = NOCALL
gridsq = FN31
listen = ON
[arim]
mycall = NOCALL
EOF
}
seed_models() {
  for a in arim garim; do mkdir -p "$HOME/$a"; model_ini | sed 's/^gridsq = FN31$/gridsq = FN31\nenpingack = TRUE\nlisten = TRUE/' > "$HOME/$a/$a.ini"; done
  mkdir -p "$HOME/varim"; model_varim > "$HOME/varim/varim.ini"
}

@test "nocall I1/I2: from the real model files, a blank grid comments gridsq out and automatic answers go off" {
  export XX_CALL=NOCALL XX_GRID=""
  prep arim garim varim
  seed_models
  run template_render_all
  [ "$status" -eq 0 ]
  for a in arim garim varim; do
    F="$HOME/$a/$a.ini"
    run -1 grep -Eq '^[[:space:]]*gridsq' "$F"
    [ "$(grep -c '^#amrron-off: gridsq = FN31$' "$F")" -eq 2 ]
    [ "$(grep -c '^mycall=NOCALL$' "$F")" -eq 3 ]
  done
  for a in arim garim; do
    [ "$(grep -c '^listen=FALSE$' "$HOME/$a/$a.ini")" -eq 2 ]
    [ "$(grep -c '^enpingack=FALSE$' "$HOME/$a/$a.ini")" -eq 2 ]
    [ -e "$XX_STATE_DIR/nocall-off/$a" ]
  done
  [ "$(grep -c '^listen=OFF$' "$HOME/varim/varim.ini")" -eq 2 ]
  run -1 grep -q '^enpingack' "$HOME/varim/varim.ini"
}

@test "nocall I1/I2: a callsign and grid saved later restore gridsq and turn the answers back on, once" {
  export XX_CALL=NOCALL XX_GRID=""
  prep arim garim varim
  seed_models
  template_render_all
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87up\nXX_NAME_OP=Pat\n' > "$XX_CONFIG_DIR/user.conf"
  run template_render_all
  [ "$status" -eq 0 ]
  for a in arim garim varim; do
    F="$HOME/$a/$a.ini"
    run -1 grep -q 'amrron-off' "$F"
    [ "$(grep -c '^gridsq=CN87up$' "$F")" -eq 2 ]
    [ ! -e "$XX_STATE_DIR/nocall-off/$a" ]
  done
  for a in arim garim; do
    [ "$(grep -c '^listen=TRUE$' "$HOME/$a/$a.ini")" -eq 2 ]
    [ "$(grep -c '^enpingack=TRUE$' "$HOME/$a/$a.ini")" -eq 2 ]
  done
  [ "$(grep -c '^listen=ON$' "$HOME/varim/varim.ini")" -eq 2 ]
  # Once: the user's own later choice is left alone.
  sed -i 's/^listen=TRUE$/listen=FALSE/' "$HOME/arim/arim.ini"
  template_render_all
  [ "$(grep -c '^listen=FALSE$' "$HOME/arim/arim.ini")" -eq 2 ]
}

@test "nocall M3: put back only what is still the value we wrote" {
  export XX_CALL=NOCALL XX_GRID=""
  prep arim
  seed_models
  template_render_all
  sed -i 's/^enpingack=FALSE$/enpingack = TRUE/' "$HOME/arim/arim.ini"
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\n' > "$XX_CONFIG_DIR/user.conf"
  template_render_all
  [ "$(grep -c '^listen=TRUE$' "$HOME/arim/arim.ini")" -eq 2 ]
  [ "$(grep -c '^enpingack = TRUE$' "$HOME/arim/arim.ini")" -eq 2 ]
}

@test "nocall: clearing a saved grid later comments gridsq out again" {
  prep arim
  template_render_all
  grep -qx 'gridsq=CN87up' "$HOME/arim/arim.ini"
  printf 'XX_CALL=KD7ABC\nXX_GRID=\n' > "$XX_CONFIG_DIR/user.conf"
  template_render_all
  grep -qx '#amrron-off: gridsq=CN87up' "$HOME/arim/arim.ini"
  run -1 grep -q '^gridsq' "$HOME/arim/arim.ini"
}

# ---- re-review edge cases ----
@test "nocall rereview 1: a [tnc] section without listen/enpingack gets them added as FALSE (fail closed)" {
  export XX_CALL=NOCALL XX_GRID=""
  prep arim varim
  mkdir -p "$HOME/arim" "$HOME/varim"
  printf '[tnc]\nmycall = NOCALL\nlisten = TRUE\nenpingack = TRUE\n[tnc]\nmycall = NOCALL\n[arim]\nmycall = NOCALL\n' > "$HOME/arim/arim.ini"
  printf '[port]\nmycall = NOCALL\nlisten = ON\n[port]\nmycall = NOCALL\n[arim]\nmycall = NOCALL\n' > "$HOME/varim/varim.ini"
  run template_render_all
  [ "$status" -eq 0 ]
  [ "$(grep -c '^listen=FALSE$' "$HOME/arim/arim.ini")" -eq 2 ]
  [ "$(grep -c '^enpingack=FALSE$' "$HOME/arim/arim.ini")" -eq 2 ]
  [ "$(grep -c '^listen=OFF$' "$HOME/varim/varim.ini")" -eq 2 ]
  # The second section really holds them (not appended after [arim]).
  [ "$(awk '/^\[/{s++} s==2 && /^listen=FALSE$/' "$HOME/arim/arim.ini" | wc -l)" -eq 1 ]
  run -1 awk '/^\[arim\]/{a=1} a && /^(listen|enpingack)=/{f=1} END{exit !f}' "$HOME/arim/arim.ini"
  printf 'XX_CALL=KD7ABC\nXX_GRID=CN87\n' > "$XX_CONFIG_DIR/user.conf"
  template_render_all
  [ "$(grep -c '^listen=TRUE$' "$HOME/arim/arim.ini")" -eq 2 ]
  run -1 grep -q 'FALSE' "$HOME/arim/arim.ini"
  [ "$(grep -c '^listen=ON$' "$HOME/varim/varim.ini")" -eq 2 ]
}

@test "nocall rereview 2: an active gridsq next to our commented one is never written twice" {
  prep arim
  mkdir -p "$HOME/arim"
  printf '[tnc]\nmycall = KD7ABC\n#amrron-off: gridsq = FN31\ngridsq = EM10\n[arim]\nmycall = KD7ABC\n' > "$HOME/arim/arim.ini"
  template_render_all
  [ "$(grep -c 'gridsq' "$HOME/arim/arim.ini")" -eq 1 ]
  grep -qx 'gridsq=CN87up' "$HOME/arim/arim.ini"
  # Blank grid: the active one is commented out, and only one commented copy stays.
  printf '[tnc]\nmycall = KD7ABC\ngridsq = EM10\n#amrron-off: gridsq = FN31\n[arim]\nmycall = KD7ABC\n' > "$HOME/arim/arim.ini"
  printf 'XX_CALL=KD7ABC\nXX_GRID=\n' > "$XX_CONFIG_DIR/user.conf"
  template_render_all
  [ "$(grep -c 'gridsq' "$HOME/arim/arim.ini")" -eq 1 ]
  grep -qx '#amrron-off: gridsq = EM10' "$HOME/arim/arim.ini"
}
