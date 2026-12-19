# shellcheck shell=bash
# OpenTAK Server add-on: its catalog row and install/check/doctor/remove/backup functions.
# Sourced by cat_load (lib/catalog.sh) right after apps.sh, never run by itself; it uses
# the same helpers as apps.sh. Its own files sit next to it: cmd/opentak.sh ('amrron
# opentak'), templates/ (systemd units, nginx sites, rabbitmq.conf), requirements/ (the
# hash-locked Python libraries) and tests/. Without this folder the installer works the
# same, OpenTAK Server is simply not offered.
_OTS_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# source: https://github.com/brian7704/OpenTAKServer
app opentakserver \
  name="OpenTAK Server" cat=comms platform=messaging easy=no \
  method=config ver=1.8.4 \
  desc="Your own TAK server: phones and tablets running ATAK or iTAK share map positions, chat, photos and video over your local network, with no internet needed." \
  note="A server: it runs in the background all the time and opens network ports (to your local network only, if your firewall is on). It also installs PostgreSQL, RabbitMQ, nginx and MediaMTX (about 1 GB). Its web page login is 'administrator' with a random password made at install: see it with 'amrron opentak password'."

# === OpenTAK Server ===
# Adapted from OpenTAK Server's own Ubuntu installer (github.com/brian7704/OpenTAKServer-Installer,
# ubuntu_installer.sh, GPL-3.0, commit 0381aac). That installer is meant to be piped from
# curl into bash and always takes the newest everything; here we do its steps ourselves,
# pinned: OpenTAK Server 1.8.4 and every library it uses, hash-checked
# (requirements/opentakserver*.txt here), in its own venv; MediaMTX 1.13.0 (the version their
# installer uses), their mediamtx.yml and web page (OpenTAKServer-UI 1.8.2), all by sha256.
# Everything runs as you, never as root. Every change outside your home folder is
# journaled, and listed in $XX_STATE_DIR/opentakserver.journal, so removing OpenTAK Server
# undoes exactly those changes (newest first). Your data (~/ots: settings, certificates,
# recordings) and the 'ots' database are kept on remove.
# Safer than theirs: the web login 'administrator' gets a random password (theirs is
# 'password'), and so does the certificate (.p12) password (theirs is 'atakatak'); both are
# saved as secrets and shown by `amrron opentak password`. RabbitMQ's well-known 'guest' login
# is deleted and OpenTAK Server gets its own; MQTT never lets anyone in without a login, and
# AMQP and plain MQTT listen on this computer only. The plain, unencrypted
# ports with no login (8080 Marti API, 8088 TAK) are off unless you run `amrron opentak plain on`.
# Not done (their installer asks about them): ZeroTier and Mumble. pgloader (only for
# moving an old SQLite database) is left out.
# Test/path overrides: XX_SYSTEMD_DIR, XX_NGINX_DIR, XX_RABBITMQ_DIR, XX_WWW_DIR, XX_UFW_CONF,
# XX_UFW_DEFAULTS, XX_OTS_WAIT (how many 2-second waits for the server to answer, default 60).
# Tools it needs, which other apps share: installed, but never removed with OpenTAK Server.
_OTS_TOOLS=(python3-venv python3-dev build-essential curl openssl ffmpeg)
# The server programs themselves: removed again with OpenTAK Server if it added them.
_OTS_APT=(nginx libnginx-mod-stream rabbitmq-server postgresql postgresql-16-postgis-3)
_OTS_MTX_URL="https://github.com/bluenviron/mediamtx/releases/download/v1.13.0/mediamtx_v1.13.0_linux_amd64.tar.gz"
_OTS_MTX_SHA=a5d54f97265f2caf5822877b31f5ea86afedf17f489566dab5a8dd6c43f5acda
_OTS_YML_URL="https://raw.githubusercontent.com/brian7704/OpenTAKServer-Installer/0381aac9f9b62fe536a110b39746191163501a63/mediamtx.yml"
_OTS_YML_SHA=5ddcd005301601b8128141c17c642175a6b73e02880757c1abf31c389630e9ea
_OTS_UI_URL="https://github.com/brian7704/OpenTAKServer-UI/releases/download/v1.8.2/OpenTAKServer-UI-v1.8.2.zip"
_OTS_UI_SHA=1978133347ff92a7ef3c4ad8fba62683417729e50a8a75f7136d636a0656322c
# eud_handler (plain TCP 8088) is not here: only `amrron opentak plain on` installs it.
_OTS_UNITS=(mediamtx opentakserver cot_parser eud_handler_ssl)
_OTS_SITES=(ots_http ots_https ots_certificate_enrollment)
_OTS_STREAMS=(rabbitmq mediamtx)
# Libraries that only exist as source code (built with the pinned setuptools/wheel).
_OTS_SDIST=flask-apscheduler,flask-principal,simplekml,unishox2-py3
# Firewall (only when ufw is on): these ports, from private IPv4 addresses (your local network)
# only. TCP: web page 80/443, TAK 8089 (SSL) and 8443, certificate enrollment 8446, MQTT over
# TLS 8883, video RTMP 1935/1936, RTSP 8554/8322, HLS 8888, WebRTC 8889. UDP: RTP/RTCP
# 8000/8001, WebRTC 8189, RTSP 8554, SRT 8890. Plain MQTT 1883, AMQP 5672, Erlang 4369/25672
# and the MediaMTX API 9997 listen on this computer only and stay closed. The plain ports
# 8080/8088 open only while `amrron opentak plain on` is in effect.
# The video ports need a login: the pinned mediamtx.yml sets "authMethod: http" with
# authHTTPAddress http://127.0.0.1:8081/api/external_auth and excludes only api/metrics/pprof,
# and OpenTAK Server 1.8.4 answers 401 there unless the user name and password (or its own
# token, or a JWT) are right; only 127.0.0.1 is let in without one (OTS_IP_WHITELIST). So they
# stay LAN-only rather than opt-in; their plain forms (RTMP 1935, RTSP 8554, HLS 8888) carry
# that login unencrypted, so prefer the TLS ones (RTMPS 1936, RTSPS 8322).
_OTS_LAN=(192.168.0.0/16 10.0.0.0/8 172.16.0.0/12)
_OTS_TCP=80,443,8089,8443,8446,8883,1935,1936,8322,8554,8888,8889
_OTS_UDP=8000,8001,8189,8554,8890
_OTS_PLAIN_TCP=8080,8088

_ots_paths() {
  _OTS_HOME="$HOME/ots"
  _OTS_VENV="$(_apps_data_dir)/venvs/opentakserver"
  _OTS_SYS="${XX_SYSTEMD_DIR:-/etc/systemd/system}"
  _OTS_NGINX="${XX_NGINX_DIR:-/etc/nginx}"
  _OTS_RMQ="${XX_RABBITMQ_DIR:-/etc/rabbitmq}"
  _OTS_WWW="${XX_WWW_DIR:-/var/www/html}/opentakserver"
  _OTS_REC="$XX_STATE_DIR/opentakserver.journal"
  # The rows of `amrron opentak plain on` (also in _OTS_REC), so `plain off` undoes just those.
  _OTS_PLAIN_REC="$XX_STATE_DIR/opentakserver-plain.journal"
  # Written as the install's last step: a half-finished install is not "installed".
  _OTS_DONE="$XX_STATE_DIR/opentakserver.done"
  # Firewall rules OpenTAK Server needs that you already had: never deleted by us, but they
  # count as in place for `amrron doctor`.
  _OTS_FW_KEPT="$XX_STATE_DIR/opentakserver-fw-kept"
  _OTS_USER="${USER:-$(id -un)}"
}

# _ots_rec_add <journal row>: list it in our record (and in _OTS_ALSO when set).
_ots_rec_add() {
  printf '%s\n' "$1" >> "$_OTS_REC" || return 1
  [ -z "${_OTS_ALSO:-}" ] || printf '%s\n' "$1" >> "$_OTS_ALSO"
}

# _ots_j <journal function> <args...>: run it; a journal row it adds is listed in our
# record too, so removing OpenTAK Server undoes exactly its own changes.
_ots_j() {
  _JOURNAL_LAST=""
  "$@" || return 1
  [ -n "$_JOURNAL_LAST" ] || return 0
  _ots_rec_add "$_JOURNAL_LAST" \
    || { log_error "Could not write $_OTS_REC. Check free disk space, then retry."; return 1; }
}

# _ots_replay <record> [<keep>]: undo the record's rows newest first, all but its first <keep>
# rows, then shorten the record to those. Rows already undone are skipped. The list is read on
# fd 3 and every undo gets no stdin: some programs (rabbitmq-plugins) read their stdin and
# would otherwise swallow the rest of the list. On failure _OTS_UNDO_FAILED names the step.
_ots_replay() {
  local rec="$1" keep="${2:-0}" jf line action a1 a2
  _OTS_UNDO_FAILED=""
  [ -s "$rec" ] || return 0
  jf="$(_journal_file)"
  while IFS= read -r line <&3; do
    if [ -z "$line" ] || [ ! -f "$jf" ] || ! grep -qxF -- "$line" "$jf"; then continue; fi   # already undone
    IFS=$'\t' read -r _ _ action a1 a2 <<< "$line"
    if ! _journal_undo_one "$action" "$a1" "$a2" < /dev/null; then
      _OTS_UNDO_FAILED="$action $a1"
      return 1
    fi
    _journal_remove_line "$line" || { _OTS_UNDO_FAILED="(updating the journal)"; return 1; }
  done 3< <(tail -n +"$((keep + 1))" "$rec" | tac)
  if [ "$keep" -gt 0 ]; then
    head -n "$keep" "$rec" > "$rec.tmp" && mv -f "$rec.tmp" "$rec"
  fi
}

# _ots_lines <file>: its line count (0 when missing).
_ots_lines() { if [ -f "$1" ]; then wc -l < "$1"; else echo 0; fi; }

# _ots_render <template> <out>: fill {{HOME}}, {{USER}} and {{VENV}} (values checked safe first).
_ots_render() {
  local t="$_OTS_DIR/templates/$1"
  [ -f "$t" ] || return 1
  XX_T_HOME="$HOME" XX_T_USER="$_OTS_USER" XX_T_VENV="$_OTS_VENV" awk '{
    gsub(/\{\{HOME\}\}/, ENVIRON["XX_T_HOME"]); gsub(/\{\{USER\}\}/, ENVIRON["XX_T_USER"])
    gsub(/\{\{VENV\}\}/, ENVIRON["XX_T_VENV"]); print }' "$t" > "$2"
}

# _ots_file <template> <dest>: render it and install it at dest (journaled).
_ots_file() {
  local tmp
  if ! { mkdir -p "$XX_CACHE_DIR" && tmp="$(mktemp "$XX_CACHE_DIR/ots.XXXXXX")"; }; then
    method_fail disk_full "Could not create a temporary file in $XX_CACHE_DIR. Check free disk space and retry."
    return 1
  fi
  if ! _ots_render "$1" "$tmp"; then
    rm -f "$tmp"
    method_fail unsupported "The OpenTAK Server file template $1 is missing. Re-run the installer to restore it."
    return 1
  fi
  if ! _ots_j journal_file_install install "$tmp" "$2" 0644; then
    rm -f "$tmp"
    method_fail dependency "Could not install $2. Check that sudo works ('sudo -v') and retry; details are in the log (latest.log)."
    return 1
  fi
  rm -f "$tmp"
}

# _ots_cmd <do> <undo> <what failed>: a journaled system command.
_ots_cmd() {
  _ots_j journal_cmd install "$1" "$2" \
    || { method_fail dependency "$3 Details are in the log (latest.log); fix the cause and retry."; return 1; }
}

# _ots_block <file> <line>...: add our lines to a system settings file, between two marker
# lines (journaled). The undo deletes exactly those lines, so edits you make to the file later
# are kept; a file that did not exist before is deleted again if nothing else is in it.
_ots_block() {
  local f="$1" q b e l body="" undo
  shift
  b="# >>> $XX_NAME: OpenTAK Server (removing OpenTAK Server takes this out again)"
  e="# <<< $XX_NAME: OpenTAK Server"
  ! grep -qxF -- "$b" "$f" 2>/dev/null || return 0
  printf -v q '%q' "$f"
  # A file whose last line has no line break gets one first, so our lines start on their own.
  if [ -s "$f" ] && [ -n "$(tail -c 1 "$f")" ]; then body=" ''"; fi
  for l in "$b" "$@" "$e"; do printf -v l '%q' "$l"; body+=" $l"; done
  undo="sudo sed -i '/^# >>> $XX_NAME: OpenTAK Server /,/^# <<< $XX_NAME: OpenTAK Server\$/d' $q"
  [ -e "$f" ] || undo+=" && if [ ! -s $q ]; then sudo rm -f $q; fi"
  _ots_cmd "printf '%s\n'$body | sudo tee -a $q >/dev/null" "$undo" "Could not add OpenTAK Server's settings to $f."
}

# _ots_dl <url> <sha256> <name>: a pinned download; the cached path lands in _OTS_FILE.
_ots_dl() {
  local rc=0
  _OTS_FILE="$(dl_fetch "$1" "$2")" || rc=$?
  [ "$rc" -eq 0 ] && return 0
  method_fail "$(dl_class_for_rc "$rc" || echo unknown)" "Could not get $3 for OpenTAK Server (download step failed, code $rc). Check your internet connection and retry."
}

# _ots_service_on <unit>: make sure a system service runs now and at boot. Switching on one
# that was off is journaled (undo switches it off again); one already on is only started.
_ots_service_on() {
  local q; printf -v q '%q' "$1"
  if systemctl is-enabled "$1" >/dev/null 2>&1; then
    run_logged sudo systemctl start "$1" \
      || { method_fail dependency "Could not start $1, which OpenTAK Server needs. Run 'sudo systemctl status $1' to see why, then retry."; return 1; }
  else
    _ots_cmd "sudo systemctl enable --now $q" "if systemctl cat $q >/dev/null 2>&1; then sudo systemctl disable --now $q; fi" \
      "Could not switch on $1, which OpenTAK Server needs. Run 'sudo systemctl status $1' to see why."
  fi
}

_ots_appdir() {
  local d
  for d in "$_OTS_VENV"/lib/python3.*/site-packages/opentakserver; do
    [ -d "$d" ] && { printf '%s\n' "$d"; return 0; }
  done
  return 1
}

# _ots_flask <args>: one of OpenTAK Server's own setup commands, run from its package folder
# (as its installer does). It reads and writes ~/ots.
_ots_flask() {
  local app
  app="$(_ots_appdir)" || return 1
  ( cd "$app" && run_logged "$_OTS_VENV/bin/flask" "$@" )
}

# _ots_q <sql>: one value from PostgreSQL (as its admin user). _ots_psql: SQL from stdin, so a
# password is never on a command line or in the log.
_ots_q() { sudo -u postgres psql -X -tA -c "$1" 2>>"${XX_LOG_FILE:-/dev/null}"; }
_ots_psql() { run_logged sudo -u postgres psql -X -q -v ON_ERROR_STOP=1 "$@"; }

# _ots_foreign: 0 when OpenTAK Server's own installer already set it up here (we leave that alone).
_ots_foreign() {
  _OTS_FOREIGN=""
  if [ -d "$HOME/.opentakserver_venv" ]; then
    _OTS_FOREIGN="$HOME/.opentakserver_venv"
  elif [ -e "$_OTS_SYS/opentakserver.service" ] && ! _journal_has install file "$_OTS_SYS/opentakserver.service"; then
    _OTS_FOREIGN="$_OTS_SYS/opentakserver.service"
  elif [ -e "$_OTS_WWW" ] && ! _journal_has install cmd "sudo mkdir -p $(printf '%q' "$_OTS_WWW")"; then
    _OTS_FOREIGN="$_OTS_WWW"
  fi
  [ -n "$_OTS_FOREIGN" ]
}

_ots_python() {
  local req="$_OTS_DIR/requirements"
  if [ ! -s "$req/opentakserver.txt" ] || [ ! -s "$req/opentakserver-build.txt" ]; then
    method_fail unsupported "The library lists in $req are missing, so OpenTAK Server was not installed. Re-run the installer to restore them."
    return 1
  fi
  _apps_venv opentakserver || return 1
  if ! { run_logged "$_OTS_VENV/bin/python" -m pip install --disable-pip-version-check \
        --require-hashes --only-binary=:all: --no-deps -r "$req/opentakserver-build.txt" \
      && run_logged "$_OTS_VENV/bin/python" -m pip install --disable-pip-version-check \
        --require-hashes --only-binary=:all: "--no-binary=$_OTS_SDIST" --no-build-isolation \
        --no-deps -r "$req/opentakserver.txt"; }; then
    method_fail network "Could not download or build the Python libraries OpenTAK Server needs, or one did not match its checksum. Check your internet connection and retry; details are in the log (latest.log)."
    return 1
  fi
  _ots_appdir >/dev/null \
    || { method_fail dependency "OpenTAK Server's files are missing from $_OTS_VENV after the install. Retry; details are in the log (latest.log)."; return 1; }
}

# _ots_newpw: 24 random letters and digits.
_ots_newpw() {
  local b
  b="$(head -c 96 /dev/urandom | base64 -w0)" || return 1
  b="${b//[^A-Za-z0-9]/}"
  [ "${#b}" -ge 24 ] || return 1
  printf '%s\n' "${b:0:24}"
}

# _ots_secret <name> <value>: save a password with the installer's secrets (never logged).
_ots_secret() {
  local err
  err="$(printf '%s\n' "$2" | XX_UI=plain secret_set "$1" 2>&1 >/dev/null)" && return 0
  method_fail disk_full "Could not save a password for OpenTAK Server (${err##*Error: }). Check free disk space, then retry."
}

# _ots_yml_get <key>: a top-level setting from ~/ots/config.yml.
_ots_yml_get() { XX_T_K="$1" awk 'index($0, ENVIRON["XX_T_K"] ": ") == 1 { print substr($0, length(ENVIRON["XX_T_K"]) + 3); exit }' "$_OTS_HOME/config.yml"; }

# _ots_yml_set <key> <value>: change a top-level setting in ~/ots/config.yml (it stays mode 600).
_ots_yml_set() {
  local cfg="$_OTS_HOME/config.yml"
  if ! grep -q "^$1: " "$cfg"; then
    method_fail unsupported "$cfg has no '$1' line, so it does not look like OpenTAK Server's settings file. Move it aside, then retry (OpenTAK Server makes a new one)."
    return 1
  fi
  if ! { ( umask 077; XX_T_K="$1" XX_T_V="$2" awk 'index($0, ENVIRON["XX_T_K"] ": ") == 1 { print ENVIRON["XX_T_K"] ": " ENVIRON["XX_T_V"]; next } { print }' "$cfg" > "$cfg.tmp" ) \
      && chmod 600 "$cfg.tmp" && mv -f "$cfg.tmp" "$cfg"; }; then
    rm -f "$cfg.tmp"
    method_fail disk_full "Could not update $cfg. Check free disk space and retry."
    return 1
  fi
}

# _ots_config: ~/ots (private), its settings file (made by OpenTAK Server itself) and the
# passwords in it. On a first install (the file is new) the certificate password becomes
# random and the plain TCP port is marked off. OpenTAK Server always gets its own RabbitMQ
# login (user 'ots', random password), never RabbitMQ's well-known 'guest'.
_ots_config() {
  local cfg="$_OTS_HOME/config.yml" pw
  if ! { mkdir -p "$_OTS_HOME/logs" "$_OTS_HOME/mediamtx/recordings" && chmod 700 "$_OTS_HOME" \
      && touch "$_OTS_HOME/logs/opentakserver.log"; }; then
    method_fail disk_full "Could not create $_OTS_HOME. Check free disk space and retry."
    return 1
  fi
  if ! { _ots_flask ots generate-config && [ -f "$cfg" ]; }; then
    method_fail dependency "OpenTAK Server could not write its settings file $cfg. Details are in the log (latest.log); retry."
    return 1
  fi
  chmod 600 "$cfg" || { method_fail unknown "Could not make $cfg private (chmod 600). Check its owner, then retry."; return 1; }
  if grep -q POSTGRESQL_PASSWORD "$cfg"; then
    pw="$(_ots_newpw)" || { method_fail unknown "Could not make a random password. Retry."; return 1; }
    _ots_secret opentakserver_ca "$pw" || return 1
    _ots_yml_set OTS_CA_PASSWORD "$pw" || return 1
    # OpenTAK Server 1.8.4 itself does not read this; whether plain port 8088 runs is decided by
    # its service (eud_handler), which only `amrron opentak plain on` installs. Kept in step.
    _ots_yml_set OTS_ENABLE_TCP_STREAMING_PORT false || return 1
    # Last: once the placeholder is gone, this is no longer a first install.
    pw="$(_ots_newpw)" || { method_fail unknown "Could not make a random database password. Retry."; return 1; }
    if ! { ( umask 077; XX_T_PW="$pw" awk '{ gsub(/POSTGRESQL_PASSWORD/, ENVIRON["XX_T_PW"]); print }' "$cfg" > "$cfg.tmp" ) \
        && chmod 600 "$cfg.tmp" && mv -f "$cfg.tmp" "$cfg"; }; then
      rm -f "$cfg.tmp"
      method_fail disk_full "Could not update $cfg. Check free disk space and retry."
      return 1
    fi
  fi
  _OTS_RMQ_PW="$(_ots_yml_get OTS_RABBITMQ_PASSWORD)"
  if [ "$(_ots_yml_get OTS_RABBITMQ_USERNAME)" != ots ] || ! [[ "$_OTS_RMQ_PW" =~ ^[A-Za-z0-9]{24,}$ ]]; then
    _OTS_RMQ_PW="$(_ots_newpw)" || { method_fail unknown "Could not make a random RabbitMQ password. Retry."; return 1; }
    _ots_yml_set OTS_RABBITMQ_USERNAME ots || return 1
    _ots_yml_set OTS_RABBITMQ_PASSWORD "$_OTS_RMQ_PW" || return 1
  fi
  _OTS_PW="$(sed -n 's#^SQLALCHEMY_DATABASE_URI: postgresql+psycopg://ots:\([A-Za-z0-9]*\)@127\.0\.0\.1/ots$#\1#p' "$cfg" | head -n 1)"
  [ -n "$_OTS_PW" ] || { method_fail unsupported "$cfg no longer points at the local 'ots' database this installer sets up. Put back the line 'SQLALCHEMY_DATABASE_URI: postgresql+psycopg://ots:<password>@127.0.0.1/ots' (letters and digits only), then retry."; return 1; }
}

_ots_database() {
  local role db fix="Run 'sudo systemctl status postgresql' to check PostgreSQL is running, then retry; details are in the log (latest.log)."
  _ots_service_on postgresql || return 1
  role="$(_ots_q "SELECT 1 FROM pg_roles WHERE rolname='ots'")" \
    || { method_fail dependency "Could not ask PostgreSQL about the 'ots' user. $fix"; return 1; }
  if [ "$role" = 1 ]; then role=ALTER; else role=CREATE; fi
  # Same session: a failing statement is then never written to PostgreSQL's server log
  # (log_min_error_statement would otherwise log it in full, password included).
  printf "SET log_min_error_statement = panic;\n%s ROLE ots WITH LOGIN PASSWORD '%s';\n" "$role" "$_OTS_PW" | _ots_psql -d postgres \
    || { method_fail dependency "Could not set up the database user 'ots'. $fix"; return 1; }
  db="$(_ots_q "SELECT 1 FROM pg_database WHERE datname='ots'")" \
    || { method_fail dependency "Could not ask PostgreSQL about the 'ots' database. $fix"; return 1; }
  if [ "$db" != 1 ]; then
    printf 'CREATE DATABASE ots OWNER ots;\n' | _ots_psql -d postgres \
      || { method_fail dependency "Could not create the database 'ots'. $fix"; return 1; }
    _OTS_NEWDB=1
  fi
  printf 'GRANT ALL PRIVILEGES ON DATABASE ots TO ots;\nGRANT ALL ON SCHEMA public TO ots;\nCREATE EXTENSION IF NOT EXISTS postgis;\n' \
    | _ots_psql -d ots || { method_fail dependency "Could not prepare the 'ots' database (PostGIS). $fix"; return 1; }
  _ots_flask db upgrade \
    || { method_fail dependency "OpenTAK Server could not set up its database tables (flask db upgrade). Details are in the log (latest.log); retry."; return 1; }
}

_ots_ca() {
  local ca="$_OTS_HOME/ca"
  if ! { _ots_flask ots create-ca && [ -f "$ca/ca.pem" ] \
      && [ -f "$ca/certs/opentakserver/opentakserver.pem" ] && [ -f "$ca/certs/opentakserver/opentakserver.nopass.key" ]; }; then
    method_fail dependency "OpenTAK Server could not create its certificates in $ca. Details are in the log (latest.log); retry."
    return 1
  fi
}

_ots_mediamtx() {
  local dir="$_OTS_HOME/mediamtx" tmp="$XX_CACHE_DIR/ots-mediamtx" cert="$_OTS_HOME/ca/certs/opentakserver"
  _ots_dl "$_OTS_MTX_URL" "$_OTS_MTX_SHA" MediaMTX || return 1
  if ! { _m_extract "$_OTS_FILE" "$tmp" && install -m 755 "$tmp/mediamtx" "$dir/mediamtx"; }; then
    rm -rf "$tmp"
    method_fail unknown "Could not unpack MediaMTX into $dir. Check free disk space and retry."
    return 1
  fi
  rm -rf "$tmp"
  [ ! -f "$dir/mediamtx.yml" ] || return 0   # your own settings are kept
  _ots_dl "$_OTS_YML_URL" "$_OTS_YML_SHA" "MediaMTX's settings" || return 1
  # Their settings, with their placeholders filled in as their installer does; the API that
  # OpenTAK Server uses (localhost:9997) listens on this computer only.
  if ! XX_T_CERT="$cert/opentakserver.pem" XX_T_KEY="$cert/opentakserver.nopass.key" XX_T_OTS="$_OTS_HOME" awk '
      $0 == "apiAddress: :9997" { print "apiAddress: 127.0.0.1:9997"; next }
      { gsub(/SERVER_CERT_FILE/, ENVIRON["XX_T_CERT"]); gsub(/SERVER_KEY_FILE/, ENVIRON["XX_T_KEY"])
        gsub(/OTS_FOLDER/, ENVIRON["XX_T_OTS"]); print }' "$_OTS_FILE" > "$dir/mediamtx.yml"; then
    rm -f "$dir/mediamtx.yml"
    method_fail disk_full "Could not write $dir/mediamtx.yml. Check free disk space and retry."
    return 1
  fi
}

_ots_units() {
  local u
  for u in "${_OTS_UNITS[@]}"; do
    _ots_file "$u.service" "$_OTS_SYS/$u.service" || return 1
  done
  run_logged sudo systemctl daemon-reload \
    || { method_fail dependency "systemd did not reload its service list. Run 'sudo systemctl daemon-reload' yourself, then retry."; return 1; }
}

# _ots_site <name>: install an nginx site and switch it on (both journaled).
_ots_site() {
  local n="$_OTS_NGINX" qa qe
  _ots_file "nginx-site-$1" "$n/sites-available/$1" || return 1
  printf -v qa '%q' "$n/sites-available/$1"; printf -v qe '%q' "$n/sites-enabled/$1"
  _ots_cmd "sudo ln -sfn $qa $qe" "sudo rm -f $qe" "Could not switch on the nginx site $1."
}

# _ots_nginx_check <keep> <ports>: test nginx's settings; on failure take back every change
# after the record's first <keep> rows, so nginx is never left broken for its next restart.
_ots_nginx_check() {
  run_logged sudo nginx -t && return 0
  _ots_replay "$_OTS_REC" "$1" \
    || log_warn "Could not take back every nginx change (stopped at: $_OTS_UNDO_FAILED). Remove OpenTAK Server to finish undoing them."
  method_fail dependency "nginx refused the OpenTAK Server settings, so they were taken out again. Another website or program on this computer may already use port $2. Run 'sudo nginx -t' to see the problem, fix it, then retry."
  return 1
}

_ots_nginx_restart() {
  _ots_service_on nginx || return 1
  run_logged sudo systemctl restart nginx \
    || { method_fail dependency "nginx did not restart. Run 'sudo systemctl status nginx' to see why, then retry."; return 1; }
}

# _ots_nginx_files: OpenTAK Server's nginx settings (each change journaled).
_ots_nginx_files() {
  local n="$_OTS_NGINX" s qa qe qd
  if ! grep -q 'streams-enabled' "$n/nginx.conf"; then
    _ots_block "$n/nginx.conf" "stream {" "        include $n/streams-enabled/*;" "}" || return 1
  fi
  for s in "${_OTS_SITES[@]}"; do
    _ots_site "$s" || return 1
  done
  printf -v qd '%q' "$n/streams-enabled"
  for s in "${_OTS_STREAMS[@]}"; do
    _ots_file "nginx-stream-$s" "$n/streams-available/$s" || return 1
    printf -v qa '%q' "$n/streams-available/$s"; printf -v qe '%q' "$n/streams-enabled/$s"
    # The undo also removes the streams-enabled folder once it is empty (it is ours).
    _ots_cmd "sudo mkdir -p $qd && sudo ln -sfn $qa $qe" \
      "sudo rm -f $qe && if [ -d $qd ]; then sudo rmdir --ignore-fail-on-non-empty $qd; fi" \
      "Could not switch on the nginx stream $s." || return 1
  done
  # nginx's own welcome site also wants port 80: switch it off (undo switches it back on).
  if [ -L "$n/sites-enabled/default" ]; then
    printf -v qa '%q' "$n/sites-available/default"; printf -v qe '%q' "$n/sites-enabled/default"
    _ots_cmd "sudo rm -f $qe" "sudo ln -sfn $qa $qe" "Could not switch off nginx's default site." || return 1
  elif [ -e "$n/sites-enabled/default" ]; then
    method_fail dependency "$n/sites-enabled/default is a file (not a link), and it would clash with OpenTAK Server on port 80. Move it out of sites-enabled, then retry."
    return 1
  fi
}

_ots_nginx() {
  local keep
  keep="$(_ots_lines "$_OTS_REC")"
  if ! _ots_nginx_files; then
    _ots_replay "$_OTS_REC" "$keep" || log_warn "Could not take back every nginx change (stopped at: $_OTS_UNDO_FAILED)."
    return 1
  fi
  _ots_nginx_check "$keep" "80, 443, 8443, 8446 or 8883" || return 1
  _ots_nginx_restart
}

_ots_webui() {
  local tmp="$XX_CACHE_DIR/ots-ui" q
  printf -v q '%q' "$_OTS_WWW"
  _ots_dl "$_OTS_UI_URL" "$_OTS_UI_SHA" "the OpenTAK Server web page" || return 1
  _m_extract "$_OTS_FILE" "$tmp" \
    || { rm -rf "$tmp"; method_fail unknown "Could not unpack the OpenTAK Server web page. Check free disk space and retry."; return 1; }
  _ots_cmd "sudo mkdir -p $q" "sudo rm -rf $q" "Could not create $_OTS_WWW." || { rm -rf "$tmp"; return 1; }
  if ! { run_logged sudo find "$_OTS_WWW" -mindepth 1 -delete \
      && run_logged sudo cp -R "$tmp/." "$_OTS_WWW/" \
      && run_logged sudo chmod -R a+rX "$_OTS_WWW"; }; then
    rm -rf "$tmp"
    method_fail dependency "Could not copy the OpenTAK Server web page into $_OTS_WWW. Check that sudo works ('sudo -v') and retry."
    return 1
  fi
  rm -rf "$tmp"
}

# _ots_rmq_users: OpenTAK Server's own RabbitMQ login ('ots', password from config.yml, given on
# stdin so it is never on a command line or in the log), then RabbitMQ's built-in 'guest' login
# is deleted. Removing OpenTAK Server deletes 'ots' again and never puts 'guest' back.
_ots_rmq_users() {
  local users fix="Run 'sudo systemctl status rabbitmq-server' to check RabbitMQ is running, then retry; details are in the log (latest.log)."
  # RabbitMQ answers only once it has fully started (it can take a minute on a slow computer).
  run_logged sudo rabbitmqctl -q await_startup --timeout 180 \
    || { method_fail dependency "RabbitMQ did not finish starting. $fix"; return 1; }
  users="$(sudo rabbitmqctl -q --no-table-headers list_users 2>>"${XX_LOG_FILE:-/dev/null}" | cut -f1)" \
    || { method_fail dependency "Could not list RabbitMQ's logins. $fix"; return 1; }
  if printf '%s\n' "$users" | grep -qx ots; then
    printf '%s\n' "$_OTS_RMQ_PW" | run_logged sudo rabbitmqctl change_password ots \
      || { method_fail dependency "Could not set the password of OpenTAK Server's RabbitMQ login 'ots'. $fix"; return 1; }
  else
    printf '%s\n' "$_OTS_RMQ_PW" | run_logged sudo rabbitmqctl add_user ots \
      || { method_fail dependency "Could not create OpenTAK Server's RabbitMQ login 'ots'. $fix"; return 1; }
    _JOURNAL_LAST=""
    if ! { _journal_append install cmd "sudo rabbitmqctl add_user ots" \
        "if command -v rabbitmqctl >/dev/null 2>&1 && sudo rabbitmqctl -q --no-table-headers list_users | cut -f1 | grep -qx ots; then sudo rabbitmqctl delete_user ots; fi" \
        && _ots_rec_add "$_JOURNAL_LAST"; }; then
      method_fail disk_full "Could not write the journal. Check free disk space; then delete the RabbitMQ login by hand if you remove OpenTAK Server: sudo rabbitmqctl delete_user ots"
      return 1
    fi
  fi
  run_logged sudo rabbitmqctl set_permissions -p / ots '.*' '.*' '.*' \
    || { method_fail dependency "Could not give OpenTAK Server's RabbitMQ login its rights. $fix"; return 1; }
  printf '%s\n' "$users" | grep -qx guest || return 0
  # 'guest' is deleted only from a RabbitMQ that OpenTAK Server brought: on one you already
  # had, another program may use it (with PROXY protocol it only works from this computer).
  if grep -qx rabbitmq-server "$(_m_pkgs_file opentakserver)" 2>/dev/null; then
    _ots_cmd "sudo rabbitmqctl delete_user guest" \
      ": the RabbitMQ guest login is not put back, its password is public" \
      "Could not delete RabbitMQ's built-in 'guest' login." || return 1
  else
    ui_note "RabbitMQ was already installed, so its built-in 'guest' login (password 'guest') was left in place for your other programs; it only works from this computer. If nothing else uses it, delete it with: sudo rabbitmqctl delete_user guest"
  fi
}

_ots_rabbitmq() {
  local p="rabbitmq_mqtt rabbitmq_auth_backend_http"
  _ots_file rabbitmq.conf "$_OTS_RMQ/rabbitmq.conf" || return 1
  _ots_cmd "sudo rabbitmq-plugins enable $p" \
    "if command -v rabbitmq-plugins >/dev/null 2>&1; then sudo rabbitmq-plugins disable $p; fi" \
    "Could not switch on RabbitMQ's MQTT and login plugins." || return 1
  _ots_service_on rabbitmq-server || return 1
  run_logged sudo systemctl restart rabbitmq-server \
    || { method_fail dependency "RabbitMQ did not restart. Run 'sudo systemctl status rabbitmq-server' to see why, then retry."; return 1; }
  _ots_rmq_users
}

_ots_start() {
  local u
  for u in "${_OTS_UNITS[@]}"; do
    _ots_cmd "sudo systemctl enable $u" "sudo systemctl disable --now $u" "Could not switch on the service $u." || return 1
  done
  run_logged sudo systemctl restart mediamtx opentakserver \
    || { method_fail dependency "OpenTAK Server did not start. Run 'journalctl -u opentakserver -e' (or read ~/ots/logs/opentakserver.log) to see why, then retry."; return 1; }
}

# _ots_up: wait (up to XX_OTS_WAIT tries, 2 s apart) until OpenTAK Server answers on this computer.
_ots_up() {
  local i max="${XX_OTS_WAIT:-60}"
  for ((i = 1; i <= max; i++)); do
    curl -fsS --max-time 5 http://127.0.0.1:8081/api/health >/dev/null 2>&1 && return 0
    [ "$i" -ge "$max" ] || sleep 2
  done
  return 1
}

# _ots_admin: on a first install (a new database, or no saved password yet), give the web login
# 'administrator' a random password instead of OpenTAK Server's built-in 'password'. It runs
# before nginx, so the web page is not reachable from the network while 'password' still works.
# The password goes in on stdin, twice (entry and confirmation); setsid takes away the terminal,
# so the prompt reads stdin. It is never on a command line, in the log or in a note.
_ots_admin() {
  local pw app
  if [ -z "${_OTS_NEWDB:-}" ] && secret_get opentakserver_admin >/dev/null 2>&1; then return 0; fi
  if ! _ots_up; then
    method_fail dependency "OpenTAK Server did not answer on this computer (127.0.0.1:8081) within 2 minutes. Run 'journalctl -u opentakserver -e' (or read ~/ots/logs/opentakserver.log) to see why, then retry."
    return 1
  fi
  pw="$(_ots_newpw)" || { method_fail unknown "Could not make a random password. Retry."; return 1; }
  app="$(_ots_appdir)" || { method_fail dependency "OpenTAK Server's files are missing from $_OTS_VENV. Retry."; return 1; }
  if ! ( cd "$app" && printf '%s\n%s\n' "$pw" "$pw" | run_logged setsid -w "$_OTS_VENV/bin/flask" users change_password administrator ); then
    method_fail dependency "Could not set the password of the web login 'administrator'. Details are in the log (latest.log); retry."
    return 1
  fi
  _ots_secret opentakserver_admin "$pw"
}

# _ots_ufw_rule <ufw args>: add it; journal its removal only if the rule list really changed
# (a rule you already had is never deleted by us).
_ots_ufw_rule() {
  local before after
  before="$(sudo env LC_ALL=C ufw show added 2>>"${XX_LOG_FILE:-/dev/null}")" \
    || { method_fail dependency "Could not read the firewall rules. Run 'sudo ufw status' to check ufw works, then retry."; return 1; }
  run_logged sudo ufw "$@" \
    || { method_fail dependency "The firewall rule 'ufw $*' failed. See the log (latest.log), then retry."; return 1; }
  after="$(sudo env LC_ALL=C ufw show added 2>>"${XX_LOG_FILE:-/dev/null}")" \
    || { method_fail dependency "Could not read the firewall rules. Run 'sudo ufw status' to check ufw works, then retry."; return 1; }
  if [ "$before" = "$after" ]; then
    # You had this rule already: it stays yours (never deleted), but it counts as in place.
    grep -qxF -- "ufw $*" "$_OTS_FW_KEPT" 2>/dev/null || printf 'ufw %s\n' "$*" >> "$_OTS_FW_KEPT" \
      || log_warn "Could not write $_OTS_FW_KEPT; amrron doctor may report this firewall rule as missing."
    return 0
  fi
  _JOURNAL_LAST=""
  _journal_append install cmd "sudo ufw $*" "sudo ufw delete $*"
  _ots_rec_add "$_JOURNAL_LAST" \
    || { method_fail disk_full "Could not write $_OTS_REC. Check free disk space; then remove the rule 'ufw $*' by hand if you remove OpenTAK Server."; return 1; }
}

# _ots_ports: the TCP ports open while OpenTAK Server runs (plus the plain ones when on).
_ots_ports() {
  local t="$_OTS_TCP"
  [ ! -s "$_OTS_PLAIN_REC" ] || t="$t,$_OTS_PLAIN_TCP"
  printf 'TCP %s and UDP %s\n' "$t" "$_OTS_UDP"
}

_ots_fw_fix() { printf "run '%s harden' and switch the firewall on, then run '%s opentak firewall'" "$XX_PREFIX" "$XX_PREFIX"; }

# _ots_firewall: with ufw on and refusing incoming connections by default
# (harden_fw_default_deny), open OpenTAK Server's ports to private addresses only (your local
# network). Otherwise a loud warning. _OTS_FW says which: open, off or none.
_ots_firewall() {
  local net msg
  _OTS_FW=none
  if command -v ufw >/dev/null 2>&1; then
    _OTS_FW=off
    if harden_fw_default_deny; then _OTS_FW=open; fi
  fi
  if [ "$_OTS_FW" != open ]; then
    if [ "$_OTS_FW" = none ]; then msg="No firewall (ufw) is installed"; else msg="Your firewall (ufw) is off, or lets every incoming connection in"; fi
    msg="$msg, so OpenTAK Server's ports ($(_ots_ports)) are open to every network this computer joins, not just your own: a café or hotel Wi-Fi too. Fix: $(_ots_fw_fix)."
    log_warn "$msg"
    ui_note "WARNING: $msg"
    return 0
  fi
  for net in "${_OTS_LAN[@]}"; do
    _ots_ufw_rule allow from "$net" to any port "$_OTS_TCP" proto tcp || return 1
    _ots_ufw_rule allow from "$net" to any port "$_OTS_UDP" proto udp || return 1
  done
  if [ -s "$_OTS_PLAIN_REC" ]; then
    _OTS_ALSO="$_OTS_PLAIN_REC"
    for net in "${_OTS_LAN[@]}"; do
      _ots_ufw_rule allow from "$net" to any port "$_OTS_PLAIN_TCP" proto tcp || { _OTS_ALSO=""; return 1; }
    done
    _OTS_ALSO=""
  fi
  ui_note "Firewall: OpenTAK Server's ports are open to your local network only (private addresses: 192.168.x.x, 10.x.x.x, 172.16-31.x.x), not to the internet."
  if grep -qi '^IPV6=no' "${XX_UFW_DEFAULTS:-/etc/default/ufw}" 2>/dev/null; then
    msg="your firewall does not filter IPv6 (IPV6=no in /etc/default/ufw), and OpenTAK Server also listens on IPv6, so over IPv6 its ports are open to every network. Fix: set IPV6=yes in /etc/default/ufw, then run 'sudo ufw reload'."
    log_warn "OpenTAK Server: $msg"
    ui_note "WARNING: $msg"
  fi
}

# _ots_plain_on: the plain, unencrypted ports with no login, for old TAK apps that cannot use
# certificates: TAK on 8088 (eud_handler) and the Marti API on 8080 (nginx site ots_plain).
# Every change is listed in _OTS_PLAIN_REC too, so _ots_plain_off undoes exactly those.
_ots_plain_on() {
  local keep net
  keep="$(_ots_lines "$_OTS_REC")"
  _OTS_ALSO="$_OTS_PLAIN_REC"
  if ! { _ots_file eud_handler.service "$_OTS_SYS/eud_handler.service" \
      && run_logged sudo systemctl daemon-reload \
      && _ots_cmd "sudo systemctl enable --now eud_handler" "sudo systemctl disable --now eud_handler" "Could not switch on the plain TAK service (eud_handler)." \
      && _ots_site ots_plain && _ots_nginx_check "$keep" "8080 (Pat's web page uses 8080 too: if Pat runs, plain mode cannot)" \
      && _ots_nginx_restart; }; then
    _OTS_ALSO=""
    _ots_replay "$_OTS_REC" "$keep" || log_warn "Could not take back every change (stopped at: $_OTS_UNDO_FAILED). Run: $XX_PREFIX opentak plain off"
    rm -f "$_OTS_PLAIN_REC"
    return 1
  fi
  if command -v ufw >/dev/null 2>&1 && harden_fw_default_deny; then
    for net in "${_OTS_LAN[@]}"; do
      _ots_ufw_rule allow from "$net" to any port "$_OTS_PLAIN_TCP" proto tcp || { _OTS_ALSO=""; return 1; }
    done
  fi
  _OTS_ALSO=""
  _ots_yml_set OTS_ENABLE_TCP_STREAMING_PORT true
}

_ots_plain_off() {
  if ! _ots_replay "$_OTS_PLAIN_REC"; then
    method_fail unknown "Could not switch the plain ports off (stopped at: $_OTS_UNDO_FAILED). Fix the problem (see latest.log), then run '$XX_PREFIX opentak plain off' again."
    return 1
  fi
  rm -f "$_OTS_PLAIN_REC"
  run_logged sudo systemctl daemon-reload || log_warn "systemctl daemon-reload failed; it happens again at the next boot."
  if systemctl is-active nginx >/dev/null 2>&1; then
    run_logged sudo systemctl restart nginx || log_warn "nginx did not restart. Run 'sudo nginx -t' to see why."
  fi
  _ots_yml_set OTS_ENABLE_TCP_STREAMING_PORT false
}

opentakserver::install() {
  _ots_paths
  _OTS_NEWDB=""
  _OTS_ALSO=""
  if [ "$(id -u)" = 0 ]; then
    method_fail unsupported "OpenTAK Server must run as your own user, never as root. Run the installer without sudo."
    return 1
  fi
  if ! [[ "$HOME" =~ ^/[A-Za-z0-9._/-]+$ && "$_OTS_VENV" =~ ^/[A-Za-z0-9._/-]+$ && "$_OTS_USER" =~ ^[a-z_][a-z0-9_-]*$ ]]; then
    method_fail unsupported "OpenTAK Server's service files cannot use your home folder ($HOME) or user name ($_OTS_USER): only letters, digits, '.', '_', '-' and '/' work there. Install it under a user whose home folder is a plain path."
    return 1
  fi
  if _ots_foreign; then
    method_fail unsupported "OpenTAK Server was already set up here by its own installer (found $_OTS_FOREIGN). This installer leaves that setup alone: keep using OpenTAK's own upgrade steps, or remove it first."
    return 1
  fi
  mkdir -p "$XX_CACHE_DIR" || { method_fail disk_full "Could not create $XX_CACHE_DIR. Check free disk space and retry."; return 1; }
  rm -f "$_OTS_DONE"
  _m_missing_pkgs "${_OTS_APT[@]}"
  _m_apt_install "${_OTS_TOOLS[@]}" "${_OTS_APT[@]}" || return 1
  _m_pkgs_record opentakserver "${_M_NEW[@]}"
  _ots_python || return 1
  _ots_config || return 1
  _ots_database || return 1
  _ots_ca || return 1
  _ots_mediamtx || return 1
  _ots_units || return 1
  _ots_rabbitmq || return 1
  _ots_start || return 1
  _ots_admin || return 1
  _ots_nginx || return 1
  _ots_webui || return 1
  _ots_firewall || return 1
  printf '%s\n' "$(cat_get opentakserver ver)" > "$_OTS_DONE" \
    || { method_fail disk_full "Could not write $_OTS_DONE. Check free disk space and retry."; return 1; }
  ui_note "OpenTAK Server is running. Its web page: https://localhost on this computer, or https://<this computer's address> from another device on your network ('hostname -I' shows the address). Your browser warns about the certificate the first time: that is expected, it was made on this computer."
  ui_note "OpenTAK Server: the web page login is 'administrator', with a random password made for you. See it with: $XX_PREFIX opentak password. Then add one user per person on the web page."
  ui_note "OpenTAK Server: phones and tablets (ATAK on Android, iTAK on iPhone/iPad) must be on the same network. In ATAK: Settings > Network Preferences > TAK Servers > Add; address = this computer's address, port 8089, SSL, tick 'Enroll for Client Certificate' and use that person's user name and password. iTAK: Settings > Network > Servers > Add, the same address, port 8089, and sign in. Old TAK apps that cannot use certificates need the plain ports 8080/8088, which are off because they are unencrypted and have no login; see: $XX_PREFIX opentak plain on"
  ui_note "OpenTAK Server keeps its settings, certificates and recordings in $_OTS_HOME. '$XX_PREFIX backup --with-secrets' saves its settings and certificates (not the recordings). Its database (users and enrolled devices) needs its own copy: sudo -u postgres pg_dump ots > ots-database.sql"
  ui_note "OpenTAK Server's logs: journalctl -u opentakserver (and $_OTS_HOME/logs/opentakserver.log, which OpenTAK Server writes itself)."
}

opentakserver::check() {
  local ver
  _ots_paths
  ver="$(cat_get opentakserver ver)" || return 1
  [ -s "$_OTS_DONE" ] && [ -s "$_OTS_REC" ] && [ -f "$_OTS_SYS/opentakserver.service" ] || return 1
  compgen -G "$_OTS_VENV/lib/python3.*/site-packages/opentakserver-$ver.dist-info" >/dev/null
}

# _ots_fw_rules: the firewall rules OpenTAK Server needs (ufw arguments, one per line).
_ots_fw_rules() {
  local net
  for net in "${_OTS_LAN[@]}"; do
    printf 'allow from %s to any port %s proto tcp\n' "$net" "$_OTS_TCP"
    printf 'allow from %s to any port %s proto udp\n' "$net" "$_OTS_UDP"
    [ ! -s "$_OTS_PLAIN_REC" ] || printf 'allow from %s to any port %s proto tcp\n' "$net" "$_OTS_PLAIN_TCP"
  done
}

# _ots_doctor_fw: the firewall rows of opentakserver::doctor. A needed rule is in place when we
# added it (its row is in our record and the journal) or you already had it (_OTS_FW_KEPT).
_ots_doctor_fw() {
  local fix rule jf missing=0
  fix="$XX_PREFIX harden (switch the firewall on), then $XX_PREFIX opentak firewall"
  if ! command -v ufw >/dev/null 2>&1; then
    printf 'bad\tOpenTAK Server is open to every network: no firewall (ufw) is installed.\t%s\n' "$fix"
    return 0
  fi
  if ! grep -qx 'ENABLED=yes' "${XX_UFW_CONF:-/etc/ufw/ufw.conf}" 2>/dev/null; then
    printf 'bad\tOpenTAK Server is open to every network: the firewall (ufw) is off.\t%s\n' "$fix"
    return 0
  fi
  if grep -Eq '^DEFAULT_INPUT_POLICY="?ACCEPT' "${XX_UFW_DEFAULTS:-/etc/default/ufw}" 2>/dev/null; then
    printf 'bad\tOpenTAK Server is open to every network: the firewall (ufw) is on but lets every incoming connection in (DEFAULT_INPUT_POLICY="ACCEPT" in /etc/default/ufw).\t%s\n' "$fix"
    return 0
  fi
  if grep -qi '^IPV6=no' "${XX_UFW_DEFAULTS:-/etc/default/ufw}" 2>/dev/null; then
    printf "bad\tThe firewall does not filter IPv6 (IPV6=no in /etc/default/ufw), so OpenTAK Server is open over IPv6.\tset IPV6=yes in /etc/default/ufw, then run 'sudo ufw reload'\n"
  fi
  jf="$(_journal_file)"
  while IFS= read -r rule; do
    grep -qxF -- "ufw $rule" "$_OTS_FW_KEPT" 2>/dev/null && continue
    if [ -f "$_OTS_REC" ] && [ -f "$jf" ] \
        && grep -F -- $'\tcmd\tsudo ufw '"$rule"$'\t' "$_OTS_REC" | grep -qxFf - "$jf"; then
      continue
    fi
    missing=$((missing + 1))
  done < <(_ots_fw_rules)
  if [ "$missing" -gt 0 ]; then
    printf "bad\tOpenTAK Server's firewall rules are not all in place (%s missing), so phones on your network may not reach it.\t%s opentak firewall\n" "$missing" "$XX_PREFIX"
  else
    printf "ok\tOpenTAK Server: the firewall is on and its ports are open to your local network only\t\n"
  fi
}

# _ots_doctor_plain: with the plain ports meant to be off, are they really off? (eud_handler not
# running; nothing listening on 8080/8088 except on this computer only, like Pat's 127.0.0.1:8080.)
_ots_doctor_plain() {
  local fix addr open=""
  [ ! -s "$_OTS_PLAIN_REC" ] || return 0
  fix="$XX_PREFIX opentak plain off, or: sudo systemctl disable --now eud_handler"
  if systemctl is-active --quiet eud_handler 2>/dev/null; then
    printf "bad\tOpenTAK Server's plain, unencrypted TAK service (eud_handler, port 8088) is running although plain mode is off.\t%s\n" "$fix"
  fi
  while read -r _ _ _ addr _; do
    case "$addr" in
      127.*|\[::1\]:*) ;;
      *:8080|*:8088) open="$open ${addr##*:}" ;;
    esac
  done < <(ss -Hltn 2>/dev/null)
  if [ -n "$open" ]; then
    printf "bad\tSomething listens on the plain port(s)%s for the whole network although OpenTAK Server's plain mode is off.\t%s; or check which program it is: sudo ss -ltnp\n" "$open" "$fix"
  fi
}

# opentakserver::doctor: for `amrron doctor` (no sudo, changes nothing). Rows
# "ok|info|bad<TAB>message<TAB>fix": is the firewall guarding OpenTAK Server's ports, and are the
# plain ports really off when they should be?
opentakserver::doctor() {
  _ots_paths
  _ots_doctor_fw
  _ots_doctor_plain
}

opentakserver::remove() {
  _ots_paths
  rm -f "$_OTS_DONE"
  if ! _ots_replay "$_OTS_REC"; then
    method_fail unknown "Could not undo an OpenTAK Server change ($_OTS_UNDO_FAILED). Fix the problem (see latest.log), then remove OpenTAK Server again; the remaining steps are kept."
    return 1
  fi
  rm -f "$_OTS_PLAIN_REC" "$_OTS_FW_KEPT"
  run_logged sudo systemctl daemon-reload || log_warn "systemctl daemon-reload failed; it happens again at the next boot."
  if systemctl is-active nginx >/dev/null 2>&1; then
    run_logged sudo systemctl restart nginx || log_warn "nginx did not restart after OpenTAK Server's settings were taken out. Run 'sudo nginx -t' to see why."
  fi
  if systemctl is-active rabbitmq-server >/dev/null 2>&1; then
    run_logged sudo systemctl restart rabbitmq-server || log_warn "RabbitMQ did not restart. Run 'sudo systemctl status rabbitmq-server' to see why."
  fi
  _m_apt_remove_ours opentakserver "${_OTS_APT[@]}" || return 1
  rm -rf "$_OTS_VENV" || { method_fail unknown "Could not delete $_OTS_VENV. Delete it by hand."; return 1; }
  rm -f "$_OTS_REC" || log_warn "Could not delete $_OTS_REC; it is only a list and can be deleted by hand."
  ui_note "OpenTAK Server was removed. Kept: your data in $_OTS_HOME (settings, certificates, recordings) and its database 'ots': PostgreSQL 16 keeps running with it. RabbitMQ's built-in 'guest' login, deleted for safety, is not put back. To delete your OpenTAK data too, run: rm -rf ~/ots; sudo -u postgres dropdb ots; sudo -u postgres dropuser ots. Then 'sudo apt autoremove' removes the leftover database and RabbitMQ programs."
}

# opentakserver::backup <query> [args]: OpenTAK Server's part of `amrron backup` and
# `amrron restore` (the queries are listed at _bk_hook in lib/backup.sh). ~/ots (its
# passwords and the CA's private key) goes in only with --with-secrets; its logs, video
# recordings and the MediaMTX program (installed again by setup) never; its PostgreSQL
# database never (the user is told to pg_dump it).
opentakserver::backup() {
  case "$1" in
    secret-items) printf '%s\n' "$HOME/ots" ;;
    is-secret) case "$2" in ots/*) return 0 ;; esac; return 1 ;;
    skip) case "$2" in ots/logs/*|ots/mediamtx/recordings/*|ots/mediamtx/mediamtx) return 0 ;; esac; return 1 ;;
    secret-note) printf '%s\n' "OpenTAK Server's settings and certificate authority (~/ots, with its passwords and the CA's private key)" ;;
    left-out-note) printf '%s\n' "OpenTAK Server's settings and certificates (~/ots)" ;;
    created)
      if [ -d "$HOME/ots" ]; then
        ui_note "Left out: OpenTAK Server's database (its users and enrolled devices) is never in this backup. Save it separately with: sudo -u postgres pg_dump ots > ots-database.sql   (its video recordings in ~/ots/mediamtx/recordings are not saved either)."
      fi ;;
    restored-private)
      if printf '%s\n' "$2" | grep -q '^ots/'; then
        chmod -R go-rwx "$HOME/ots" || log_warn "Could not make ~/ots private. Run: chmod -R go-rwx ~/ots"
      fi ;;
    restored)
      if [ "$2" = yes ] && [ -s "$XX_STATE_DIR/opentakserver.done" ]; then
        ui_note "OpenTAK Server: the passwords '$XX_PREFIX opentak password' shows now match the backed-up computer's. The web login's password lives in this computer's database: if the one shown does not work, use the one you had here, or change it on the web page."
        if printf '%s\n' "$3" | grep -q '^ots/'; then
          ui_note "OpenTAK Server: its settings and certificates (~/ots) came from the backup too. Run '$XX_PREFIX setup --reinstall --only opentakserver' so its database and RabbitMQ use the restored passwords."
        fi
      fi ;;
    *) return 1 ;;
  esac
  return 0
}

# opentakserver::harden_undo_note: for `amrron harden --undo`. Its ports were open to the
# local network only because the firewall was on.
opentakserver::harden_undo_note() {
  [ -s "$XX_STATE_DIR/opentakserver.done" ] || return 0
  printf '%s\n' "OpenTAK Server is installed, and with the firewall off its ports are open to every network this computer joins (a café or hotel Wi-Fi too). Fix: turn the firewall back on with '$XX_PREFIX harden' (choose the firewall), or switch the plain ports off ('$XX_PREFIX opentak plain off') and remove OpenTAK Server if you no longer use it ('$XX_PREFIX setup --remove opentakserver')."
}
