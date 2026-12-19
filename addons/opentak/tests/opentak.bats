#!/usr/bin/env bats
# OpenTAK Server add-on (addons/opentak): install, check, doctor, remove and 'amrron opentak'
# (moved from tests/unit/apps-p11-g7.bats, Phase 1.1 group G7), plus existing installs
# read the same after the move into the add-on folder.
load '../../../tests/helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  load_libs
  export XX_REPO_DIR="$REPO_ROOT"
  xx_paths_init
  log_init
  export USER=tester XX_UI=plain
  # ufw counts as installed (dpkg) for the firewall checks in lib/harden.sh.
  export DPKG_STUB_INSTALLED="ufw"
  export XX_FAIL_FILE="$BATS_TEST_TMPDIR/fail-class"
  export XX_NOTES_FILE="$BATS_TEST_TMPDIR/notes"
  APPS="$REPO_ROOT/addons/opentak/catalog.sh"
  OTS="$REPO_ROOT/addons/opentak"
  FX="$REPO_ROOT/tests/fixtures"
  cat_load "$REPO_ROOT/apps.sh"
}

notes() { cat "$XX_NOTES_FILE" 2>/dev/null; }

# --- OpenTAK Server (Sawyer 2026-12-18: "an option for opentak server install") ---------

# ots_env: system folders inside the sandbox, an nginx with its default site, pinned
# downloads pointed at small fixtures, and a stand-in venv (bin/flask fakes the three
# `flask ots …`/`flask db upgrade` steps; bin/python logs the pip calls).
ots_env() {
  local t="$BATS_TEST_TMPDIR"
  export XX_SYSTEMD_DIR="$t/etc/systemd/system" XX_NGINX_DIR="$t/etc/nginx" \
    XX_RABBITMQ_DIR="$t/etc/rabbitmq" XX_WWW_DIR="$t/var/www/html" \
    XX_UFW_CONF="$t/etc/ufw/ufw.conf" XX_UFW_DEFAULTS="$t/etc/default/ufw" XX_OTS_WAIT=2
  mkdir -p "$t/etc/ufw" "$t/etc/default"
  printf 'ENABLED=no\n' > "$XX_UFW_CONF"
  printf 'IPV6=yes\n' > "$XX_UFW_DEFAULTS"
  export SYSTEMCTL_STUB_INACTIVE="eud_handler" SS_STUB_OUT=""
  mkdir -p "$XX_NGINX_DIR/sites-available" "$XX_NGINX_DIR/sites-enabled"
  printf 'user www-data;\nhttp {\n}\n' > "$XX_NGINX_DIR/nginx.conf"
  printf 'server { listen 80; }\n' > "$XX_NGINX_DIR/sites-available/default"
  ln -s "$XX_NGINX_DIR/sites-available/default" "$XX_NGINX_DIR/sites-enabled/default"
  _OTS_MTX_SHA="$(sha256sum "$FX/mediamtx_v1.13.0_linux_amd64.tar.gz" | cut -d' ' -f1)"
  _OTS_UI_SHA="$(sha256sum "$FX/OpenTAKServer-UI-v1.8.2.zip" | cut -d' ' -f1)"
  _OTS_YML_SHA="$(sha256sum "$FX/mediamtx.yml" | cut -d' ' -f1)"
  _apps_venv() {
    local v; v="$(_apps_data_dir)/venvs/$1"
    mkdir -p "$v/bin" "$v/lib/python3.12/site-packages/opentakserver" \
      "$v/lib/python3.12/site-packages/opentakserver-1.8.4.dist-info"
    printf '#!/bin/bash\nprintf "venvpython %%s\\n" "$*" >> "$STUB_LOG"\n' > "$v/bin/python"
    cat > "$v/bin/flask" <<'FLASK'
#!/bin/bash
printf 'flask %s (in %s)\n' "$*" "$PWD" >> "$STUB_LOG"
case "$*" in
  "ots generate-config")
    [ -e "$HOME/ots/config.yml" ] || printf '%s\n' 'OTS_CA_PASSWORD: atakatak' 'OTS_ENABLE_TCP_STREAMING_PORT: true' \
      'OTS_RABBITMQ_PASSWORD: guest' 'OTS_RABBITMQ_USERNAME: guest' \
      'SQLALCHEMY_DATABASE_URI: postgresql+psycopg://ots:POSTGRESQL_PASSWORD@127.0.0.1/ots' > "$HOME/ots/config.yml" ;;
  "users change_password administrator")
    cat >> "$STUB_LOG.flask-stdin" ;;
  "ots create-ca")
    grep '^OTS_CA_PASSWORD: ' "$HOME/ots/config.yml" >> "$STUB_LOG.ca-seen"
    mkdir -p "$HOME/ots/ca/certs/opentakserver"
    : > "$HOME/ots/ca/ca.pem"; : > "$HOME/ots/ca/certs/opentakserver/opentakserver.pem"
    : > "$HOME/ots/ca/certs/opentakserver/opentakserver.nopass.key" ;;
esac
FLASK
    chmod +x "$v/bin/python" "$v/bin/flask"
  }
}

# hide_ufw: the stubs without ufw (as on a computer with no firewall installed).
hide_ufw() {
  local d="$BATS_TEST_TMPDIR/stubs-noufw" f
  mkdir -p "$d"
  for f in "$REPO_ROOT"/tests/stubs/*; do
    [ "${f##*/}" != ufw ] || continue
    printf '#!/bin/bash\nexec %q "$@"\n' "$f" > "$d/${f##*/}"
    chmod +x "$d/${f##*/}"
  done
  PATH="$d:${PATH#"$REPO_ROOT/tests/stubs:"}"
  ! command -v ufw >/dev/null
}
ots_pw() { sed -n 's#.*postgresql+psycopg://ots:\([^@]*\)@.*#\1#p' "$HOME/ots/config.yml"; }

@test "OTS: opt-in catalog row, OpenTAK Server pinned to 1.8.4 and hash-locked with all its libraries" {
  [ "$(cat_get opentakserver easy)" = no ]
  [ "$(cat_get opentakserver ver)" = 1.8.4 ]
  [[ "$(grep -B1 '^app opentakserver ' "$APPS" | head -n 1)" == "# source: https://github.com/brian7704/OpenTAKServer"* ]]
  grep -qx 'opentakserver==1.8.4' "$OTS/requirements/opentakserver.in"
  grep -q '^opentakserver==1.8.4 \\$' "$OTS/requirements/opentakserver.txt"
  # Every pin in both locks carries a sha256.
  local f n h
  for f in opentakserver opentakserver-build; do
    n="$(grep -c '^[A-Za-z0-9_.-]*==' "$OTS/requirements/$f.txt")"
    h="$(awk '/^[A-Za-z0-9_.-]+==/ { p = 1 } p && /--hash=sha256:[0-9a-f]{64}/ { c++; p = 0 } END { print c + 0 }' "$OTS/requirements/$f.txt")"
    [ "$n" -gt 0 ] && [ "$n" = "$h" ]
  done
  grep -q '^setuptools==' "$OTS/requirements/opentakserver-build.txt"
}

@test "OTS: MediaMTX, its settings file and the web page are pinned https downloads (sha256)" {
  [ "$_OTS_MTX_URL" = "https://github.com/bluenviron/mediamtx/releases/download/v1.13.0/mediamtx_v1.13.0_linux_amd64.tar.gz" ]
  [ "$_OTS_MTX_SHA" = a5d54f97265f2caf5822877b31f5ea86afedf17f489566dab5a8dd6c43f5acda ]
  [[ "$_OTS_YML_URL" == https://raw.githubusercontent.com/brian7704/OpenTAKServer-Installer/0381aac9f9b62fe536a110b39746191163501a63/mediamtx.yml ]]
  [ "$_OTS_YML_SHA" = 5ddcd005301601b8128141c17c642175a6b73e02880757c1abf31c389630e9ea ]
  [ "$_OTS_UI_URL" = "https://github.com/brian7704/OpenTAKServer-UI/releases/download/v1.8.2/OpenTAKServer-UI-v1.8.2.zip" ]
  [ "$_OTS_UI_SHA" = 1978133347ff92a7ef3c4ad8fba62683417729e50a8a75f7136d636a0656322c ]
}

@test "OTS: never installs as root" {
  ots_env
  ID_STUB_UID=0 run method_install opentakserver
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = unsupported ]
  run -1 grep -q '^apt-get' "$STUB_LOG"
}

@test "OTS: a server set up by OpenTAK's own installer is left alone (nothing changed)" {
  ots_env
  mkdir -p "$HOME/.opentakserver_venv"
  run method_install opentakserver
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = unsupported ]
  [[ "$output" == *"OpenTAK"* ]]
  run -1 grep -q '^apt-get' "$STUB_LOG"
  [ ! -e "$XX_STATE_DIR/journal.tsv" ] || [ ! -s "$XX_STATE_DIR/journal.tsv" ]
}

@test "OTS: install sets up packages, the hash-checked venv, database, CA, MediaMTX, nginx, RabbitMQ and the services" {
  ots_env
  method_install opentakserver
  # apt packages, recorded as ours
  grep -q 'apt-get install -y .*rabbitmq-server' "$STUB_LOG"
  grep -q 'apt-get install -y .*postgresql-16-postgis-3' "$STUB_LOG"
  grep -qx nginx "$XX_STATE_DIR/pkgs/opentakserver"
  # pip: build tools first, then everything with hashes and no other build downloads
  grep -q '^venvpython -m pip install .*--require-hashes .*-r .*requirements/opentakserver-build.txt' "$STUB_LOG"
  grep -q '^venvpython -m pip install .*--require-hashes .*--no-build-isolation .*-r .*requirements/opentakserver.txt' "$STUB_LOG"
  # OpenTAK's own setup steps, run from its package folder
  grep -q '^flask ots generate-config (in .*/site-packages/opentakserver)' "$STUB_LOG"
  grep -q '^flask db upgrade' "$STUB_LOG"
  grep -q '^flask ots create-ca' "$STUB_LOG"
  grep -q "sudo -u postgres psql" "$STUB_LOG"
  grep -q 'CREATE EXTENSION IF NOT EXISTS postgis' "$STUB_LOG.psql-stdin"
  [ "$(stat -c %a "$HOME/ots/config.yml")" = 600 ]
  # MediaMTX with OpenTAK's settings, its API on this computer only
  [ -x "$HOME/ots/mediamtx/mediamtx" ]
  grep -q "serverCert: $HOME/ots/ca/certs/opentakserver/opentakserver.pem" "$HOME/ots/mediamtx/mediamtx.yml"
  grep -q "logFile: $HOME/ots/mediamtx/mediamtx.log" "$HOME/ots/mediamtx/mediamtx.yml"
  grep -qx 'apiAddress: 127.0.0.1:9997' "$HOME/ots/mediamtx/mediamtx.yml"
  # services run as the user, from our venv
  local u
  for u in mediamtx opentakserver cot_parser eud_handler_ssl; do
    grep -qx "User=tester" "$XX_SYSTEMD_DIR/$u.service"
    run -1 grep -q '^User=root\|{{' "$XX_SYSTEMD_DIR/$u.service"
    grep -q "sudo systemctl enable $u" "$STUB_LOG"
  done
  grep -q "ExecStart=$(_apps_data_dir)/venvs/opentakserver/bin/eud_handler --ssl" "$XX_SYSTEMD_DIR/eud_handler_ssl.service"
  grep -qx 'Requires=eud_handler_ssl.service cot_parser.service' "$XX_SYSTEMD_DIR/opentakserver.service"
  # nginx: stream block, OTS sites + streams on, default site off, config tested
  grep -q 'include .*/streams-enabled/\*;' "$XX_NGINX_DIR/nginx.conf"
  [ -L "$XX_NGINX_DIR/sites-enabled/ots_https" ] && [ -L "$XX_NGINX_DIR/streams-enabled/rabbitmq" ]
  [ ! -e "$XX_NGINX_DIR/sites-enabled/default" ]
  grep -q "ssl_client_certificate $HOME/ots/ca/ca.pem;" "$XX_NGINX_DIR/sites-available/ots_https"
  grep -q '^nginx -t' "$STUB_LOG"
  grep -q '<html>OTS UI</html>' "$XX_WWW_DIR/opentakserver/index.html"
  # RabbitMQ
  grep -q 'auth_http.user_path' "$XX_RABBITMQ_DIR/rabbitmq.conf"
  grep -q 'rabbitmq-plugins enable rabbitmq_mqtt rabbitmq_auth_backend_http' "$STUB_LOG"
  method_check opentakserver
}

@test "OTS: the database password is random, stored only in ~/ots/config.yml, never on a command line or in the log" {
  ots_env
  method_install opentakserver
  local pw; pw="$(ots_pw)"
  [[ "$pw" =~ ^[A-Za-z0-9]{24}$ ]]
  grep -q "CREATE ROLE ots WITH LOGIN PASSWORD '$pw'" "$STUB_LOG.psql-stdin"
  run -1 grep -qF "$pw" "$STUB_LOG"
  run -1 grep -qF "$pw" "$XX_LOG_FILE"
}

@test "OTS: an existing 'ots' database user gets the password from config.yml (ALTER ROLE), never a second user" {
  ots_env
  PSQL_STUB_ROLE=1 PSQL_STUB_DB=1 method_install opentakserver
  grep -q "ALTER ROLE ots WITH LOGIN PASSWORD '$(ots_pw)'" "$STUB_LOG.psql-stdin"
  run -1 grep -q 'CREATE ROLE\|CREATE DATABASE' "$STUB_LOG.psql-stdin"
}

@test "OTS: a failing nginx config check stops with a fix that names the ports" {
  ots_env
  NGINX_STUB_T_RC=1 run method_install opentakserver
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = dependency ]
  [[ "$output" == *"sudo nginx -t"* ]]
  [[ "$output" == *"443"* ]]
}

@test "OTS: with the firewall on, only the server's ports open, and only to the home network" {
  ots_env
  UFW_STUB_STATUS=active method_install opentakserver
  local net
  for net in 192.168.0.0/16 10.0.0.0/8 172.16.0.0/12; do
    grep -q "^ufw allow from $net to any port .*8089.* proto tcp$" "$STUB_LOG"
    grep -q "^ufw allow from $net to any port .*8189.* proto udp$" "$STUB_LOG"
  done
  run -1 grep -E '^ufw allow [0-9]' "$STUB_LOG"
  run -1 grep -E '^ufw allow .*(port |,)(22|5672|9997|1883|8080|8088|4369|25672)(,| )' "$STUB_LOG"
  [ "$(grep -c '^ufw allow from' "$STUB_LOG")" -eq 6 ]
}

@test "OTS: with the firewall off, no rule is added and a loud WARNING names the open ports and the fix" {
  ots_env
  run method_install opentakserver
  [ "$status" -eq 0 ]
  [[ "$output" == *"Warning: "*"firewall"* ]]
  run -1 grep -q '^ufw allow' "$STUB_LOG"
  grep -q 'WARN.*firewall' "$XX_LOG_FILE"
  notes | grep -q '^WARNING: '
  notes | grep -q '8089'
  notes | grep -q -- "$XX_PREFIX harden"
  notes | grep -q -- "$XX_PREFIX opentak firewall"
  run -1 grep -q -- "setup --reinstall --only opentakserver" "$XX_NOTES_FILE"
}

@test "OTS: no firewall installed at all also gets the loud WARNING" {
  ots_env
  hide_ufw
  run method_install opentakserver
  [ "$status" -eq 0 ]
  [[ "$output" == *"Warning: "* ]]
  notes | grep -q '^WARNING: '
}

@test "OTS: a firewall with IPv6 switched off gets a warning (the server also listens on IPv6)" {
  ots_env
  printf 'IPV6=no\n' > "$XX_UFW_DEFAULTS"
  UFW_STUB_STATUS=active run method_install opentakserver
  [ "$status" -eq 0 ]
  notes | grep -q 'IPV6=no'
  [[ "$output" == *"Warning: "*"IPv6"* ]]
}

@test "OTS: the closing note tells a beginner how phones connect and how to see the admin password" {
  ots_env
  method_install opentakserver
  notes | grep -q 'ATAK'
  notes | grep -q 'iTAK'
  notes | grep -q '8089'
  notes | grep -q 'administrator'
  notes | grep -q -- "$XX_PREFIX opentak password"
  notes | grep -q -- "$XX_PREFIX opentak plain"
  run -1 grep -qi "password 'password'\|8088 also works" "$XX_NOTES_FILE"
  run -1 grep -qi "'password'" <<< "$(cat_get opentakserver note)"
  cat_get opentakserver note | grep -q -- "opentak password"
}

@test "OTS: remove undoes every system change it made and keeps your data in ~/ots" {
  ots_env
  local conf_before; conf_before="$(cat "$XX_NGINX_DIR/nginx.conf")"
  UFW_STUB_STATUS=active method_install opentakserver
  [ -n "$(journal_list install)" ]
  method_remove opentakserver
  [ -z "$(journal_list install)" ]
  local u
  for u in mediamtx opentakserver cot_parser eud_handler_ssl; do
    [ ! -e "$XX_SYSTEMD_DIR/$u.service" ]
    grep -q "systemctl disable --now $u" "$STUB_LOG"
  done
  [ "$(cat "$XX_NGINX_DIR/nginx.conf")" = "$conf_before" ]
  [ -L "$XX_NGINX_DIR/sites-enabled/default" ]
  [ ! -e "$XX_NGINX_DIR/sites-enabled/ots_https" ] && [ ! -e "$XX_NGINX_DIR/sites-available/ots_https" ]
  [ ! -e "$XX_RABBITMQ_DIR/rabbitmq.conf" ]
  [ ! -e "$XX_WWW_DIR/opentakserver" ]
  grep -q 'rabbitmq-plugins disable rabbitmq_mqtt rabbitmq_auth_backend_http' "$STUB_LOG"
  [ "$(grep -c '^ufw delete allow from' "$STUB_LOG")" -eq 6 ]
  [ ! -e "$(_apps_data_dir)/venvs/opentakserver" ]
  [ -f "$HOME/ots/config.yml" ]
  notes | grep -q 'dropdb'
  run method_check opentakserver
  [ "$status" -ne 0 ]
}

@test "OTS: installing twice adds no second copy of any journal row or firewall rule" {
  ots_env
  UFW_STUB_STATUS=active method_install opentakserver
  local n; n="$(journal_list install | wc -l)"
  UFW_STUB_STATUS=active method_install opentakserver
  [ "$(journal_list install | wc -l)" = "$n" ]
  [ "$(grep -c "^ufw allow from 10.0.0.0/8 to any port .* proto tcp$" "$STUB_LOG.ufw-added")" -eq 1 ]
}

@test "OTS: every template credits OpenTAK's installer and every unit runs as {{USER}}" {
  local f
  for f in "$OTS"/templates/*; do
    grep -q 'github.com/brian7704/OpenTAKServer-Installer' "$f"
  done
  for f in "$OTS"/templates/*.service; do
    grep -qx 'User={{USER}}' "$f"
  done
}

@test "OTS: remove undoes every row even when an undo command reads its standard input" {
  ots_env
  UFW_STUB_STATUS=active method_install opentakserver
  RMQ_STUB_READS_STDIN=1 method_remove opentakserver
  [ -z "$(journal_list install)" ]
  [ ! -e "$XX_SYSTEMD_DIR/opentakserver.service" ]
  [ "$(grep -c '^ufw delete allow from' "$STUB_LOG")" -eq 6 ]
}

# ---- Review fixes (C1, C2, I1-I6, M1-M8) ----

# ots_cmd <args>: run `amrron opentak <args>` in this shell (cmd/opentak.sh, catalog loaded).
ots_cmd() {
  unset -f cmd_main
  source "$OTS/cmd/opentak.sh"
  cmd_main "$@"
}
rmq_pw() { sed -n 's/^OTS_RABBITMQ_PASSWORD: //p' "$HOME/ots/config.yml"; }

@test "OTS C1: a first install sets a random admin password through stdin, saves it as a secret, never logs it" {
  ots_env
  method_install opentakserver
  local pw; pw="$(secret_get opentakserver_admin)"
  [[ "$pw" =~ ^[A-Za-z0-9]{24}$ ]]
  grep -q '^flask users change_password administrator (in .*/site-packages/opentakserver)$' "$STUB_LOG"
  [ "$(cat "$STUB_LOG.flask-stdin")" = "$(printf '%s\n%s' "$pw" "$pw")" ]
  grep -q 'CMD.*setsid -w .*/bin/flask users change_password administrator$' "$XX_LOG_FILE"
  run -1 grep -qF "$pw" "$STUB_LOG"
  run -1 grep -qF "$pw" "$XX_LOG_FILE"
  run -1 grep -qF "$pw" "$XX_NOTES_FILE"
  # Order: the server answers on 127.0.0.1:8081 first; nginx (the network side) only afterwards.
  local start health chpw nginx
  start="$(grep -n 'systemctl restart mediamtx opentakserver' "$STUB_LOG" | head -n1 | cut -d: -f1)"
  health="$(grep -n '^curl .*http://127.0.0.1:8081/api/health' "$STUB_LOG" | head -n1 | cut -d: -f1)"
  chpw="$(grep -n 'users change_password' "$STUB_LOG" | cut -d: -f1)"
  nginx="$(grep -n '^nginx -t' "$STUB_LOG" | head -n1 | cut -d: -f1)"
  [ "$start" -lt "$health" ] && [ "$health" -lt "$chpw" ] && [ "$chpw" -lt "$nginx" ]
}

@test "OTS C1: a reinstall never resets the admin password" {
  ots_env
  method_install opentakserver
  local pw; pw="$(secret_get opentakserver_admin)"
  PSQL_STUB_ROLE=1 PSQL_STUB_DB=1 method_install opentakserver   # the database is there now
  [ "$(grep -c 'users change_password' "$STUB_LOG")" -eq 1 ]
  [ "$(secret_get opentakserver_admin)" = "$pw" ]
}

@test "OTS C1: a server that never answers stops before nginx, with a fix, and saves no password" {
  ots_env
  CURL_STUB_LOCAL_RC=7 XX_OTS_WAIT=1 run method_install opentakserver
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_FAIL_FILE")" = dependency ]
  [[ "$output" == *"opentakserver.log"* ]]
  run -1 grep -q '^nginx -t' "$STUB_LOG"
  run -1 secret_get opentakserver_admin
}

@test "OTS C1: 'amrron opentak password' shows the web login and the passwords made at install" {
  ots_env
  run ots_cmd password
  [ "$status" -ne 0 ]
  [[ "$output" == *"setup --only opentakserver"* ]]
  method_install opentakserver
  run ots_cmd password
  [ "$status" -eq 0 ]
  [[ "$output" == *"administrator"* ]]
  [[ "$output" == *"$(secret_get opentakserver_admin)"* ]]
  [[ "$output" == *"$(secret_get opentakserver_ca)"* ]]
  run -1 grep -qF "$(secret_get opentakserver_admin)" "$XX_LOG_FILE"
}

@test "OTS C2/I1: RabbitMQ refuses anonymous MQTT, sees real client addresses, and listens on this computer only" {
  ots_env
  method_install opentakserver
  local c="$XX_RABBITMQ_DIR/rabbitmq.conf"
  grep -qx 'mqtt.allow_anonymous = false' "$c"
  grep -qx 'mqtt.proxy_protocol = true' "$c"
  grep -qx 'mqtt.listeners.tcp.default = 127.0.0.1:1883' "$c"
  grep -qx 'listeners.tcp.default = 127.0.0.1:5672' "$c"
  [ ! -e "$XX_RABBITMQ_DIR/rabbitmq-env.conf" ]   # Erlang's ports: see the template's note
  grep -Eq '^[[:space:]]*proxy_protocol on;' "$XX_NGINX_DIR/streams-available/rabbitmq"
  grep -Eq '^[[:space:]]*listen +8883 ssl;' "$XX_NGINX_DIR/streams-available/rabbitmq"
}

@test "OTS C2: OpenTAK gets its own RabbitMQ login (random, via stdin, in config.yml mode 600) and 'guest' is deleted" {
  ots_env
  method_install opentakserver
  local pw; pw="$(rmq_pw)"
  [[ "$pw" =~ ^[A-Za-z0-9]{24}$ ]]
  grep -qx 'OTS_RABBITMQ_USERNAME: ots' "$HOME/ots/config.yml"
  [ "$(stat -c %a "$HOME/ots/config.yml")" = 600 ]
  grep -qx "ots $pw" "$STUB_LOG.rmq-stdin"
  grep -q '^rabbitmqctl add_user ots$' "$STUB_LOG"
  [ "$(grep -n '^rabbitmqctl -q await_startup' "$STUB_LOG" | head -n1 | cut -d: -f1)" -lt "$(grep -n '^rabbitmqctl add_user' "$STUB_LOG" | cut -d: -f1)" ]
  grep -q '^rabbitmqctl set_permissions -p / ots \.\* \.\* \.\*$' "$STUB_LOG"
  grep -q '^rabbitmqctl delete_user guest$' "$STUB_LOG"
  [ "$(cat "$STUB_LOG.rmq-users")" = ots ]
  run -1 grep -qF "$pw" "$STUB_LOG"
  run -1 grep -qF "$pw" "$XX_LOG_FILE"
  journal_list install | grep -q 'delete_user guest'
}

@test "OTS C2: a reinstall keeps one RabbitMQ user and password; remove deletes it and never re-creates guest" {
  ots_env
  method_install opentakserver
  local pw n; pw="$(rmq_pw)"; n="$(journal_list install | wc -l)"
  method_install opentakserver
  [ "$(rmq_pw)" = "$pw" ]
  [ "$(grep -c '^rabbitmqctl add_user' "$STUB_LOG")" -eq 1 ]
  [ "$(journal_list install | wc -l)" = "$n" ]
  method_remove opentakserver
  grep -q '^rabbitmqctl delete_user ots$' "$STUB_LOG"
  [ ! -s "$STUB_LOG.rmq-users" ]
  [ "$(grep -c '^rabbitmqctl add_user' "$STUB_LOG")" -eq 1 ]
  [ -z "$(journal_list install)" ]
  notes | grep -q 'guest'
}

@test "OTS I2: plain unencrypted ports 8080 and 8088 are off by default" {
  ots_env
  UFW_STUB_STATUS=active method_install opentakserver
  run -1 grep -Eq 'listen +(\[::\]:)?8080' "$XX_NGINX_DIR/sites-available/ots_http"
  grep -Eq 'listen +80;' "$XX_NGINX_DIR/sites-available/ots_http"
  [ ! -e "$XX_SYSTEMD_DIR/eud_handler.service" ]
  [ ! -e "$XX_NGINX_DIR/sites-enabled/ots_plain" ]
  run -1 grep -q 'enable.* eud_handler$' "$STUB_LOG"
  grep -qx 'OTS_ENABLE_TCP_STREAMING_PORT: false' "$HOME/ots/config.yml"
  run -1 grep -E '^ufw allow .*(port |,)(8080|8088)(,| )' "$STUB_LOG"
}

@test "OTS I2: 'opentak plain on' warns, switches 8080/8088 on, LAN-only; 'plain off' and remove undo it" {
  ots_env
  UFW_STUB_STATUS=active method_install opentakserver
  run ots_cmd plain on
  [ "$status" -ne 0 ]                     # asks first; no answer means no
  [ ! -e "$XX_SYSTEMD_DIR/eud_handler.service" ]
  XX_YES=1 UFW_STUB_STATUS=active run ots_cmd plain on
  [ "$status" -eq 0 ]
  [[ "$output" == *"unencrypted"* ]]
  [[ "$output" == *"no login"* ]]
  grep -qx 'User=tester' "$XX_SYSTEMD_DIR/eud_handler.service"
  grep -q 'sudo systemctl enable --now eud_handler' "$STUB_LOG"
  [ -L "$XX_NGINX_DIR/sites-enabled/ots_plain" ]
  grep -Eq 'listen +8080' "$XX_NGINX_DIR/sites-available/ots_plain"
  grep -qx 'OTS_ENABLE_TCP_STREAMING_PORT: true' "$HOME/ots/config.yml"
  local net
  for net in 192.168.0.0/16 10.0.0.0/8 172.16.0.0/12; do
    grep -q "^ufw allow from $net to any port 8080,8088 proto tcp$" "$STUB_LOG"
  done
  run -1 grep -E '^ufw allow (8080|8088)' "$STUB_LOG"
  XX_YES=1 run ots_cmd plain off
  [ "$status" -eq 0 ]
  [ ! -e "$XX_SYSTEMD_DIR/eud_handler.service" ]
  [ ! -e "$XX_NGINX_DIR/sites-enabled/ots_plain" ]
  [ "$(grep -c '^ufw delete allow from .* port 8080,8088' "$STUB_LOG")" -eq 3 ]
  grep -qx 'OTS_ENABLE_TCP_STREAMING_PORT: false' "$HOME/ots/config.yml"
  # on again, then remove takes everything away
  XX_YES=1 UFW_STUB_STATUS=active ots_cmd plain on
  method_remove opentakserver
  [ -z "$(journal_list install)" ]
  [ ! -e "$XX_SYSTEMD_DIR/eud_handler.service" ]
  [ ! -e "$XX_STATE_DIR/opentakserver-plain.journal" ]
}

@test "OTS I3: doctor flags OpenTAK Server's ports when the firewall is off, missing rules, or IPv6 off" {
  ots_env
  UFW_STUB_STATUS=active method_install opentakserver
  run opentakserver::doctor
  [[ "$output" == "bad"*"firewall"*"$XX_PREFIX harden"* ]]
  printf 'ENABLED=yes\n' > "$XX_UFW_CONF"
  run opentakserver::doctor
  [[ "$output" == "ok"*"local network"* ]]
  printf 'IPV6=no\n' > "$XX_UFW_DEFAULTS"
  run opentakserver::doctor
  [[ "$output" == *"bad"*"IPV6=no"* ]]
  printf 'IPV6=yes\n' > "$XX_UFW_DEFAULTS"
  sed -i '/ufw allow from 10.0.0.0/d' "$XX_STATE_DIR/opentakserver.journal"
  run opentakserver::doctor
  [[ "$output" == "bad"*"$XX_PREFIX opentak firewall"* ]]
  hide_ufw
  run opentakserver::doctor
  [[ "$output" == "bad"*"no firewall"* ]]
}

@test "OTS I3: amrron doctor runs the OpenTAK Server and AmRRON key checks for installed apps" {
  ots_env
  unset -f cmd_main; source "$REPO_ROOT/cmd/doctor.sh"
  opentakserver::check() { return 0; }
  amrron-keys::check() { return 0; }
  opentakserver::doctor() { printf 'bad\tOTS probe problem\tOTS probe fix\n'; }
  amrron-keys::doctor() { printf 'info\tKEYS probe note\t\n'; }
  state_set opentakserver 1.8.4 config ok
  state_set amrron-keys float config ok
  _DOCTOR_BAD=0
  run _doctor_apps
  [[ "$output" == *"OTS probe problem"* ]]
  [[ "$output" == *"OTS probe fix"* ]]
  [[ "$output" == *"KEYS probe note"* ]]
}

@test "OTS M6: 'amrron opentak firewall' opens the ports (LAN only) without a reinstall, and remove deletes them" {
  ots_env
  method_install opentakserver
  run -1 grep -q '^ufw allow' "$STUB_LOG"
  UFW_STUB_STATUS=active run ots_cmd firewall
  [ "$status" -eq 0 ]
  [ "$(grep -c '^ufw allow from' "$STUB_LOG")" -eq 6 ]
  run -1 grep -q 'pip install' <(grep -n . "$STUB_LOG" | sed -n '/ufw allow/,$p')
  UFW_STUB_STATUS=inactive run ots_cmd firewall
  [ "$status" -ne 0 ]
  [[ "$output" == *"$XX_PREFIX harden"* ]]
  method_remove opentakserver
  [ "$(grep -c '^ufw delete allow from' "$STUB_LOG")" -eq 6 ]
}

@test "OTS I5: a failing nginx check takes back every nginx change it made" {
  ots_env
  local conf_before; conf_before="$(cat "$XX_NGINX_DIR/nginx.conf")"
  NGINX_STUB_T_RC=1 run method_install opentakserver
  [ "$status" -ne 0 ]
  [ "$(cat "$XX_NGINX_DIR/nginx.conf")" = "$conf_before" ]
  [ -L "$XX_NGINX_DIR/sites-enabled/default" ]
  [ ! -e "$XX_NGINX_DIR/sites-enabled/ots_https" ] && [ ! -e "$XX_NGINX_DIR/sites-available/ots_https" ]
  [ ! -e "$XX_NGINX_DIR/streams-enabled/rabbitmq" ]
  run -1 grep -q 'nginx' <(journal_list install)
  journal_list install | grep -q 'systemctl enable opentakserver'   # earlier steps stay (undone on remove)
}

@test "OTS I6: a half-finished install is not reported as installed" {
  ots_env
  NGINX_STUB_T_RC=1 run method_install opentakserver
  [ "$status" -ne 0 ]
  [ -f "$XX_SYSTEMD_DIR/opentakserver.service" ]
  run method_check opentakserver
  [ "$status" -ne 0 ]
  method_install opentakserver
  method_check opentakserver
}

@test "OTS M1: only the server packages are recorded as ours (shared tools like curl and compilers are not)" {
  ots_env
  method_install opentakserver
  local f="$XX_STATE_DIR/pkgs/opentakserver" p
  for p in nginx libnginx-mod-stream rabbitmq-server postgresql postgresql-16-postgis-3; do grep -qx "$p" "$f"; done
  for p in python3-venv python3-dev build-essential curl openssl ffmpeg; do run -1 grep -qx "$p" "$f"; done
  grep -q 'apt-get install -y .*build-essential' "$STUB_LOG"
}

@test "OTS M2/M3: remove keeps your own later edits to nginx.conf, and says what stays" {
  ots_env
  method_install opentakserver
  printf '# my own edit\n' >> "$XX_NGINX_DIR/nginx.conf"
  method_remove opentakserver
  [ "$(cat "$XX_NGINX_DIR/nginx.conf")" = "$(printf 'user www-data;\nhttp {\n}\n# my own edit')" ]
  notes | grep -q 'autoremove'
  notes | grep -q "PostgreSQL 16 keeps running"
  run -1 grep -q 'while PostgreSQL is still installed' "$XX_NOTES_FILE"
}

@test "OTS M3: our marked block in a file without a final line break comes out cleanly" {
  ots_env
  _ots_paths
  local f="$BATS_TEST_TMPDIR/x.conf" g="$BATS_TEST_TMPDIR/new.conf"
  printf 'a\nb' > "$f"
  _ots_block "$f" "one line"
  [ "$(sed -n 3p "$f")" = "# >>> $XX_NAME: OpenTAK Server (removing OpenTAK Server takes this out again)" ]
  _ots_block "$g" "only ours"
  [ -f "$g" ]
  journal_undo install
  [ "$(cat "$f")" = "$(printf 'a\nb')" ]
  [ ! -e "$g" ]
}

@test "OTS M4/M5: ~/ots is private, and the certificate password is random (set before the CA is made) and saved" {
  ots_env
  method_install opentakserver
  [ "$(stat -c %a "$HOME/ots")" = 700 ]
  local ca; ca="$(secret_get opentakserver_ca)"
  [[ "$ca" =~ ^[A-Za-z0-9]{24}$ ]]
  grep -qx "OTS_CA_PASSWORD: $ca" "$HOME/ots/config.yml"
  [ "$(cat "$STUB_LOG.ca-seen")" = "OTS_CA_PASSWORD: $ca" ]
  run -1 grep -qF "$ca" "$XX_LOG_FILE"
  run -1 grep -qF "$ca" "$XX_NOTES_FILE"
}

@test "OTS M8: remove leaves no empty streams-enabled folder behind" {
  ots_env
  method_install opentakserver
  [ -d "$XX_NGINX_DIR/streams-enabled" ]
  method_remove opentakserver
  [ ! -e "$XX_NGINX_DIR/streams-enabled" ]
}

# ---- Fix round 2 (re-review N1-N3, upstream /api/rabbitmq) ----

@test "OTS N1: a RabbitMQ that was already installed keeps its 'guest' login, and a note says how to delete it" {
  ots_env
  DPKG_STUB_INSTALLED="rabbitmq-server" method_install opentakserver
  run -1 grep -q '^rabbitmqctl delete_user guest' "$STUB_LOG"
  grep -qx guest "$STUB_LOG.rmq-users"
  grep -qx ots "$STUB_LOG.rmq-users"
  notes | grep -q "guest"
  notes | grep -q 'sudo rabbitmqctl delete_user guest'
  run -1 grep -q 'delete_user guest' <(journal_list install)
}

@test "OTS N2: firewall rules you already had count as in place (doctor never reports them missing)" {
  ots_env
  export UFW_STUB_ADDED="ufw allow from 10.0.0.0/8 to any port $_OTS_TCP proto tcp"
  UFW_STUB_STATUS=active method_install opentakserver
  [ "$(grep -c 'ufw allow from' "$XX_STATE_DIR/opentakserver.journal")" -eq 5 ]
  printf 'ENABLED=yes\n' > "$XX_UFW_CONF"
  run opentakserver::doctor
  [[ "$output" == "ok"*"local network"* ]]
  [[ "$output" != *"bad"* ]]
  method_remove opentakserver
  [ "$(grep -c '^ufw delete allow from' "$STUB_LOG")" -eq 5 ]   # yours is kept
}

@test "OTS N3: doctor flags the plain ports running while they are meant to be off (Pat's 127.0.0.1:8080 is fine)" {
  ots_env
  UFW_STUB_STATUS=active method_install opentakserver
  printf 'ENABLED=yes\n' > "$XX_UFW_CONF"
  SS_STUB_OUT="LISTEN 0 4096 127.0.0.1:8080 0.0.0.0:*" run opentakserver::doctor
  [[ "$output" != *"bad"* ]]
  SYSTEMCTL_STUB_INACTIVE="" run opentakserver::doctor
  [[ "$output" == *"bad"*"eud_handler"*"$XX_PREFIX opentak plain off"* ]]
  SS_STUB_OUT="LISTEN 0 4096 0.0.0.0:8088 0.0.0.0:*" run opentakserver::doctor
  [[ "$output" == *"bad"*"8088"* ]]
  SS_STUB_OUT="LISTEN 0 511 [::]:8080 [::]:*" run opentakserver::doctor
  [[ "$output" == *"bad"*"8080"* ]]
  XX_YES=1 UFW_STUB_STATUS=active ots_cmd plain on
  SYSTEMCTL_STUB_INACTIVE="" SS_STUB_OUT="LISTEN 0 4096 0.0.0.0:8088 0.0.0.0:*" run opentakserver::doctor
  [[ "$output" != *"bad"* ]]
}

@test "OTS upstream: web visitors cannot reach OpenTAK's RabbitMQ login check (/api/rabbitmq) through nginx" {
  local f n want
  for f in ots_http ots_https ots_plain; do
    n="$OTS/templates/nginx-site-$f"
    want="$(grep -cE 'location (/api|~ \^/\(api\|Marti\)) \{' "$n")"
    [ "$want" -ge 1 ]
    [ "$(grep -c 'location \^~ /api/rabbitmq { deny all; }' "$n")" = "$want" ]
  done
}

# ---- final whole-branch review, slice B ----

@test "final B-I2: 'opentak plain on' refuses unless the firewall is on and denies incoming by default" {
  ots_env
  method_install opentakserver
  XX_YES=1 UFW_STUB_STATUS=inactive run ots_cmd plain on
  [ "$status" -ne 0 ]
  [[ "$output" == *"every network"* ]]
  [[ "$output" == *"$XX_PREFIX harden"* ]]
  [ ! -e "$XX_SYSTEMD_DIR/eud_handler.service" ]
  [ ! -e "$XX_NGINX_DIR/sites-enabled/ots_plain" ]
  [ ! -s "$XX_STATE_DIR/opentakserver-plain.journal" ]
  XX_YES=1 UFW_STUB_STATUS=active UFW_STUB_DEFAULTS="allow (incoming), allow (outgoing), disabled (routed)" run ots_cmd plain on
  [ "$status" -ne 0 ]
  [ ! -e "$XX_SYSTEMD_DIR/eud_handler.service" ]
  hide_ufw
  XX_YES=1 run ots_cmd plain on
  [ "$status" -ne 0 ]
  [ ! -e "$XX_SYSTEMD_DIR/eud_handler.service" ]
}

@test "final B-m1: a firewall that is on but lets every incoming connection in opens no rules and warns" {
  ots_env
  UFW_STUB_STATUS=active UFW_STUB_DEFAULTS="allow (incoming), allow (outgoing), disabled (routed)" run method_install opentakserver
  [ "$status" -eq 0 ]
  run -1 grep -q '^ufw allow' "$STUB_LOG"
  notes | grep -q '^WARNING: .*lets every incoming connection in'
  notes | grep -q -- "$XX_PREFIX harden"
  run -1 grep -q 'open to your local network only' "$XX_NOTES_FILE"
}

@test "final B-m1: doctor flags a firewall whose default lets every incoming connection in" {
  ots_env
  UFW_STUB_STATUS=active method_install opentakserver
  printf 'ENABLED=yes\n' > "$XX_UFW_CONF"
  printf 'IPV6=yes\nDEFAULT_INPUT_POLICY="ACCEPT"\n' > "$XX_UFW_DEFAULTS"
  run opentakserver::doctor
  [[ "$output" == "bad"*"lets every incoming connection in"* ]]
  printf 'IPV6=yes\nDEFAULT_INPUT_POLICY="DROP"\n' > "$XX_UFW_DEFAULTS"
  run opentakserver::doctor
  [[ "$output" == "ok"*"local network"* ]]
}

@test "final B-m6: OpenTAK Server's services log to journald, never to append: files in a user folder" {
  local f
  for f in "$OTS"/templates/*.service; do
    run -1 grep -q '=append:' "$f"
  done
  ots_env
  method_install opentakserver
  run -1 grep -q '=append:' "$XX_SYSTEMD_DIR/opentakserver.service"
  notes | grep -q 'journalctl -u opentakserver'
}

@test "final B-m7: the database password statement runs after log_min_error_statement = panic, in the same session" {
  ots_env
  method_install opentakserver
  [ "$(grep -n 'SET log_min_error_statement = panic;' "$STUB_LOG.psql-stdin" | head -n1 | cut -d: -f1)" -eq \
    "$(( $(grep -n 'ROLE ots WITH LOGIN PASSWORD' "$STUB_LOG.psql-stdin" | head -n1 | cut -d: -f1) - 1 ))" ]
}

@test "final B-m3: the install note says what 'amrron backup --with-secrets' keeps of ~/ots and how to save the database" {
  ots_env
  method_install opentakserver
  notes | grep -q -- "$XX_PREFIX backup --with-secrets"
  notes | grep -q 'pg_dump ots'
  run -1 grep -q 'Back that folder up' "$XX_NOTES_FILE"
}

# ---- Add-on move (cleanup area 5): existing installs keep working ----

@test "add-on: an install made before the move is read the same (state files, journal rows, secrets, units)" {
  ots_env
  # As the previous release left it, written by hand: the done marker, our journal record
  # (its row also in the journal, scope install), the unit file, the venv, the secrets.
  local venv; venv="$(_apps_data_dir)/venvs/opentakserver"
  mkdir -p "$XX_SYSTEMD_DIR" "$venv/lib/python3.12/site-packages/opentakserver-1.8.4.dist-info"
  printf '[Unit]\n' > "$XX_SYSTEMD_DIR/opentakserver.service"
  printf '1.8.4\n' > "$XX_STATE_DIR/opentakserver.done"
  _JOURNAL_LAST=""
  journal_cmd install "touch $BATS_TEST_TMPDIR/did" "rm -f $BATS_TEST_TMPDIR/did"
  printf '%s\n' "$_JOURNAL_LAST" > "$XX_STATE_DIR/opentakserver.journal"
  printf 'web-pw-before\n' | XX_UI=plain secret_set opentakserver_admin >/dev/null
  printf 'ca-pw-before\n' | XX_UI=plain secret_set opentakserver_ca >/dev/null
  state_set opentakserver 1.8.4 config ok
  # The catalog as `amrron update` leaves it: OpenTAK Server comes from the add-on folder.
  cat_load "$REPO_ROOT/apps.sh"
  [ "$(cat_get opentakserver ver)" = 1.8.4 ]
  run -0 method_check opentakserver
  run -0 ots_cmd password
  [[ "$output" == *"web-pw-before"* && "$output" == *"ca-pw-before"* ]]
  run -0 "$REPO_ROOT/bin/dispatch" help opentak
  [[ "$output" == *"Usage: amrron opentak <password | firewall | plain on | plain off>"* ]]
  # harden --undo and restore still speak for it (state read from opentakserver.done).
  run -0 opentakserver::harden_undo_note
  [[ "$output" == *"OpenTAK Server is installed"* ]]
  # Remove undoes exactly the recorded row and clears the same state files.
  [ -e "$BATS_TEST_TMPDIR/did" ]
  method_remove opentakserver
  [ ! -e "$BATS_TEST_TMPDIR/did" ]
  [ -z "$(journal_list install)" ]
  [ ! -e "$XX_STATE_DIR/opentakserver.done" ] && [ ! -e "$XX_STATE_DIR/opentakserver.journal" ]
}

@test "add-on: a fresh install writes the same state file, secret, unit and template names as before the move" {
  ots_env
  UFW_STUB_STATUS=active method_install opentakserver
  local f
  for f in opentakserver.done opentakserver.journal pkgs/opentakserver; do
    [ -s "$XX_STATE_DIR/$f" ] || { echo "missing $f"; return 1; }
  done
  secret_get opentakserver_admin >/dev/null
  secret_get opentakserver_ca >/dev/null
  for f in mediamtx opentakserver cot_parser eud_handler_ssl; do
    [ -f "$XX_SYSTEMD_DIR/$f.service" ]
    # Rendered from the add-on's own template, unchanged.
    grep -qx 'User=tester' "$XX_SYSTEMD_DIR/$f.service"
  done
  [ -f "$XX_NGINX_DIR/sites-available/ots_https" ] && [ -f "$XX_RABBITMQ_DIR/rabbitmq.conf" ]
  # Every journal row is scope install, and each is in our record.
  [ "$(journal_list install | wc -l)" -eq "$(wc -l < "$XX_STATE_DIR/opentakserver.journal")" ]
  # The pinned library lists come from the add-on folder.
  grep -q "pip install .*-r $OTS/requirements/opentakserver-build.txt" "$STUB_LOG"
  grep -q "pip install .*-r $OTS/requirements/opentakserver.txt" "$STUB_LOG"
}

@test "add-on: backup and harden --undo notes match the text from before the move" {
  printf '1.8.4\n' > "$XX_STATE_DIR/opentakserver.done"
  run -0 opentakserver::harden_undo_note
  [ "$output" = "OpenTAK Server is installed, and with the firewall off its ports are open to every network this computer joins (a café or hotel Wi-Fi too). Fix: turn the firewall back on with '$XX_PREFIX harden' (choose the firewall), or switch the plain ports off ('$XX_PREFIX opentak plain off') and remove OpenTAK Server if you no longer use it ('$XX_PREFIX setup --remove opentakserver')." ]
  source "$REPO_ROOT/lib/backup.sh"
  printf 'XX_CALL=N0CALL\n' > "$XX_CONFIG_DIR/user.conf"
  run -0 backup_create "$BATS_TEST_TMPDIR/s.tar.gz" 1 0
  [[ "$output" == *"This backup holds secrets: your saved passwords (Winlink), the VARA licence key, Reticulum's identity and network passphrase, QtTermTCP's host logins, and OpenTAK Server's settings and certificate authority (~/ots, with its passwords and the CA's private key). Anyone who gets the file can use them: keep it somewhere safe."* ]]
  run -0 backup_create "$BATS_TEST_TMPDIR/n.tar.gz" 0 0
  [[ "$output" == *"Left out: your saved passwords (Winlink), the VARA licence key (VARA.ini/VARAFM.ini), Reticulum's identity and network passphrase (~/.reticulum), QtTermTCP's settings with its host passwords (~/.config/G8BPQ), and OpenTAK Server's settings and certificates (~/ots). To include them: $XX_PREFIX backup --with-secrets"* ]]
}
