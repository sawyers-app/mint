# shellcheck shell=bash
# summary: Pat Winlink helpers: add nearby gateways to Pat's connect list, open Pat to your network
# shellcheck disable=SC2016  # the '...' strings given to jq are jq programs ($k, $a), not shell
# amrron pat: sourced by bin/dispatch.
#
# aliases: a station finder over the findardop/findvara gateway lists (getardoplist and
# getvaralist save `pat rmslist` output in ~/Documents/<modem>-list/<band><modem>list.txt).
# The picked gateways become Pat connect_aliases, merged into ~/.config/pat/config.json
# with the same JSON merge the config templates use (lib/template.sh _tpl_json_merge).
# Idea from AmRRON's AmRRON-PAT-GUI.sh (GPL-3.0, gitlab.com/amrron/setup-scripts).
#
# lan: opt-in, off by default. "on" makes Pat's web page listen on the network
# (http_addr 0.0.0.0:<port>) and allows that port from the local network only in the
# firewall (journaled, lib/harden.sh harden_pat_lan_open); "off" undoes both.

_PAT_BANDS=(80m 40m 30m 20m)

_pat_usage() {
  cat <<U
Usage: ${XX_PREFIX} pat <action>
  ${XX_PREFIX} pat aliases [--modem ardop|vara] [--band 80m|40m|30m|20m] [--grid <letters>] [--refresh]
      Find Winlink gateways near a grid square and add the ones you pick to Pat's
      connect list (Pat's web page > Connect shows them by name).
  ${XX_PREFIX} pat aliases --list      show the gateways already in Pat's connect list
  ${XX_PREFIX} pat aliases --remove    pick saved gateways to take out of the list
  ${XX_PREFIX} pat lan [status|on|off]
      Let other devices on your network (a phone, a tablet) open Pat's web page.
      Off unless you turn it on; "off" closes it again.
U
}

_pat_cfg() { printf '%s/pat/config.json\n' "${XDG_CONFIG_HOME:-$HOME/.config}"; }

# _pat_cfg_ready: Pat's settings file must exist (amrron user writes it).
_pat_cfg_ready() {
  local f
  f="$(_pat_cfg)"
  if [ ! -f "$f" ]; then
    ui_fail "Pat has no settings yet ($f). Save your callsign first with: $XX_PREFIX user (it writes Pat's settings), then try again."
    return 1
  fi
  command -v jq >/dev/null 2>&1 || { ui_fail "jq was not found. Install it with: sudo apt install jq"; return 1; }
}

# _pat_write <json>: replace Pat's config with the given JSON, mode 600 (it holds the
# Winlink password), atomically. The user's original file is kept once as .amrron-bak.
_pat_write() {
  local f tmp
  f="$(_pat_cfg)"
  tmp="$(umask 077; mktemp "$f.XXXXXX")" || { ui_fail "Could not create a temporary file next to $f. Check free disk space."; return 1; }
  printf '%s\n' "$1" > "$tmp" || { rm -f "$tmp"; ui_fail "Could not write $f. Check free disk space."; return 1; }
  if [ ! -e "$f.amrron-bak" ] && ! _tpl_seen_has "$f"; then
    if ! { cp -p "$f" "$f.amrron-bak" && chmod 600 "$f.amrron-bak"; }; then
      rm -f "$tmp"; ui_fail "Could not back up $f first, so it was left alone. Check free disk space."; return 1
    fi
  fi
  if ! { chmod 600 "$tmp" && mv -fT "$tmp" "$f"; }; then
    rm -f "$tmp"; ui_fail "Could not replace $f. Check permissions on its folder."; return 1
  fi
}

# _pat_jq <jq args…>: run jq on Pat's config and print the result; a clear error on bad JSON.
_pat_jq() {
  local out
  if out="$(jq "$@" "$(_pat_cfg)" 2>&1)"; then printf '%s\n' "$out"; return 0; fi
  ui_fail "Could not read $(_pat_cfg) (${out%%$'\n'*}). Fix the file, or restore the copy $(_pat_cfg).amrron-bak, then try again."
  return 1
}

# _pat_restart: a running amrron-pat service is restarted so it loads the change.
_pat_restart() {
  if [ -e "$(modes_unit_dir)/amrron-pat.service" ]; then
    if systemctl --user try-restart amrron-pat.service >/dev/null 2>&1; then
      ui_ok "Restarted Pat so it uses the change."
    else
      ui_note "Restart Pat to use the change: $XX_PREFIX mode off, then start your Winlink mode again."
    fi
  else
    ui_note "Pat uses the change the next time it starts (for example: $XX_PREFIX mode winlink-ardop)."
  fi
}

# ---- aliases ----

# _pat_list_file <ardop|vara> <band>: where get<modem>list saved that band's gateways.
_pat_list_file() { printf '%s/Documents/%s-list/%s%slist.txt\n' "$HOME" "$1" "$2" "$1"; }

# _pat_fetch_lists <ardop|vara>: run get<modem>list (it downloads every band's list).
_pat_fetch_lists() {
  local tool="get${1}list"
  if ! command -v "$tool" >/dev/null 2>&1; then
    ui_fail "$tool is not installed, so there is no gateway list to search. Install it with: $XX_PREFIX setup --only findardop"
    return 1
  fi
  ui_note "Downloading the gateway lists with $tool (needs internet; this can take a few minutes)..."
  run_logged "$tool" || { ui_fail "$tool could not download the lists. Check your internet connection, then run: $XX_PREFIX pat aliases --refresh"; return 1; }
}

# _pat_parse <list-file> <grid-prefix|""> [modem]: print gateways as TSV
# call, grid, km, azimuth, dial MHz, url, closest first. Lines are `pat rmslist` output:
#   W1AW-10 [FN31pr] 1234 75 ARDOP 2000 7.101.50 MHz 7.103.00 MHz N/A ardop:///W1AW-10?freq=7101.5
# The dial frequency is the first d.ddd.dd token; lines without a connect address are skipped.
# For modem vara only VARA HF gateways (varahf:) are kept: the list (made like AmRRON's,
# getardoplist with "ardop" changed to "vara") also holds VARA FM ones (varafm:).
_pat_parse() {
  XX_P_GRID="${2^^}" XX_P_MODEM="${3:-}" awk '
    $1 == "callsign" || $1 == "List" || NF < 6 { next }
    {
      url = $NF
      if (url !~ /^[a-z0-9]+:\/\//) next
      if (ENVIRON["XX_P_MODEM"] == "vara" && url !~ /^varahf:/) next
      # A gateway with no grid square prints "[      ]": keep the columns in place.
      if (sub(/\[ *\]/, "[-]")) $0 = $0
      grid = $2; gsub(/[][]/, "", grid)
      if (ENVIRON["XX_P_GRID"] != "" && index(toupper(grid), ENVIRON["XX_P_GRID"]) != 1) next
      dial = ""
      for (i = 5; i < NF; i++) if ($i ~ /^[0-9]+\.[0-9][0-9][0-9]\.[0-9][0-9]$/) { dial = $i; break }
      if (dial == "") next
      printf "%s\t%s\t%s\t%s\t%s\t%s\n", $1, grid, $3, $4, dial, url
    }' "$1" | sort -t$'\t' -k3,3n -k1,1 -k5,5
}

# _pat_drop_freq <url>: the url without its freq= parameter (no rig to change frequency).
_pat_drop_freq() {
  local u="$1" base q p out=""
  case "$u" in *\?*) ;; *) printf '%s\n' "$u"; return 0 ;; esac
  base="${u%%\?*}"; q="${u#*\?}"
  local IFS='&'
  for p in $q; do
    case "$p" in freq=*|'') ;; *) out+="${out:+&}$p" ;; esac
  done
  printf '%s%s\n' "$base" "${out:+?$out}"
}

_pat_aliases_add() {
  local modem="$1" band="$2" grid="$3" refresh="$4" file section rig label name url kept=0 json
  local -a rows=() labels=() picks=()
  local -A row_of=()
  _pat_cfg_ready || return 1
  if [ -z "$modem" ]; then
    modem="$(ui_choose "Which modem will you use?" "ARDOP" "VARA HF")" || { ui_note "Nothing changed."; return 0; }
  fi
  case "${modem,,}" in ardop) modem=ardop ;; vara|"vara hf"|varahf) modem=vara ;;
    *) printf 'Unknown modem: %s (use ardop or vara)\n' "$modem" >&2; return 2 ;; esac
  if [ -z "$band" ]; then
    band="$(ui_choose "Which band?" "${_PAT_BANDS[@]}")" || { ui_note "Nothing changed."; return 0; }
  fi
  band="${band,,}"
  case " ${_PAT_BANDS[*]} " in *" $band "*) ;; *) printf 'Unknown band: %s (use one of: %s)\n' "$band" "${_PAT_BANDS[*]}" >&2; return 2 ;; esac
  file="$(_pat_list_file "$modem" "$band")"
  if [ "$refresh" = 1 ]; then
    _pat_fetch_lists "$modem" || return 1
  elif [ ! -f "$file" ]; then
    if ! command -v "get${modem}list" >/dev/null 2>&1; then
      ui_fail "There is no ${modem^^} gateway list yet, and get${modem}list is not installed. Install it with: $XX_PREFIX setup --only findardop"
      return 1
    fi
    if ! { [ "${XX_YES:-}" = 1 ] || ui_confirm "There is no ${modem^^} gateway list yet. Download it now (needs internet, a few minutes)?"; }; then
      ui_note "Nothing changed. Download the lists later with: $XX_PREFIX pat aliases --refresh"
      return 1
    fi
    _pat_fetch_lists "$modem" || return 1
  fi
  if [ ! -f "$file" ]; then
    ui_fail "get${modem}list ran but did not make $file. Run it by hand to see why: get${modem}list"
    return 1
  fi
  ui_note "Gateway list: $(head -n 1 "$file")"
  if [ -z "$grid" ]; then
    id_load
    grid="$(ui_input "Grid square to search near (first letters, e.g. EN or EN34; 'all' for every gateway)" "${XX_GRID:0:2}")" || { ui_note "Nothing changed."; return 0; }
  fi
  case "${grid,,}" in all|'*') grid="" ;; esac
  if [ -n "$grid" ] && ! [[ "$grid" =~ ^[A-Ra-r]{2}([0-9]{2}([A-Xa-x]{2})?)?$|^[A-Ra-r]$|^[A-Ra-r]{2}[0-9]$ ]]; then
    printf 'Not a grid square: %s (use letters and digits like EN, EN3 or EN34ab)\n' "$grid" >&2
    return 2
  fi
  while IFS= read -r label; do [ -z "$label" ] || rows+=("$label"); done < <(_pat_parse "$file" "$grid" "$modem")
  if [ "${#rows[@]}" -eq 0 ]; then
    ui_fail "No ${modem^^} gateways on $band${grid:+ in grid ${grid^^}}. Try another band, fewer grid letters, or 'all'."
    return 1
  fi
  local c g km az dial u
  for label in "${rows[@]}"; do
    IFS=$'\t' read -r c g km az dial u <<< "$label"
    label="$(printf '%-10s %-6s %6s km  az %3s  %s MHz' "$c" "$g" "$km" "$az" "$dial")"
    [ -z "${row_of[$label]+x}" ] || continue
    row_of[$label]="$c"$'\t'"$dial"$'\t'"$u"
    labels+=("$label")
  done
  while IFS= read -r label; do [ -z "$label" ] || picks+=("$label"); done \
    < <(ui_multi "Pick the gateways to add to Pat (call, grid, distance, direction, dial frequency)" "" "${labels[@]}")
  if [ "${#picks[@]}" -eq 0 ]; then
    ui_note "Nothing picked. Nothing changed."
    return 0
  fi
  if [ "$modem" = ardop ]; then section=ardop; else section=varahf; fi
  rig="$(_pat_jq -r --arg s "$section" '.[$s].rig // ""')" || return 1
  json='{}'
  for label in "${picks[@]}"; do
    IFS=$'\t' read -r c dial url <<< "${row_of[$label]}"
    if [ -z "$rig" ]; then url="$(_pat_drop_freq "$url")"; fi
    name="$c ${modem^^} $band $dial"
    json="$(jq -c --arg n "$name" --arg u "$url" '.connect_aliases[$n] = $u' <<< "$json")" \
      || { ui_fail "Could not build the alias list (jq failed)."; return 1; }
    kept=$((kept + 1))
  done
  json="$(_tpl_json_merge "$(_pat_cfg)" "$json" "" "[]")" || return 1
  _pat_write "$json" || return 1
  ui_ok "Added $kept gateway(s) to Pat's connect list (Pat's web page > Connect, or: pat connect \"<name>\")."
  if [ -z "$rig" ]; then
    ui_note "Pat cannot change your radio's frequency (no radio control set up for ${modem^^}), so tune the radio to the dial frequency in the name yourself before connecting."
  fi
  _pat_restart
}

_pat_aliases_list() {
  local out
  _pat_cfg_ready || return 1
  out="$(_pat_jq -r '(.connect_aliases // {}) | to_entries[] | "  \(.key)  ->  \(.value)"')" || return 1
  if [ -z "$out" ]; then ui_note "Pat's connect list is empty. Add gateways with: $XX_PREFIX pat aliases"; return 0; fi
  printf "Pat's connect list:\n%s\n" "$out"
}

_pat_aliases_remove() {
  local n json out del
  local -a names=() picks=()
  _pat_cfg_ready || return 1
  out="$(_pat_jq -r '(.connect_aliases // {}) | keys[]')" || return 1
  while IFS= read -r n; do [ -z "$n" ] || names+=("$n"); done <<< "$out"
  if [ "${#names[@]}" -eq 0 ]; then ui_note "Pat's connect list is empty. Nothing to remove."; return 0; fi
  while IFS= read -r n; do [ -z "$n" ] || picks+=("$n"); done < <(ui_multi "Pick the gateways to remove" "" "${names[@]}")
  if [ "${#picks[@]}" -eq 0 ]; then ui_note "Nothing picked. Nothing changed."; return 0; fi
  del="$(printf '%s\n' "${picks[@]}" | jq -R . | jq -sc .)" || { ui_fail "Could not build the list to remove (jq failed)."; return 1; }
  json="$(_pat_jq --argjson d "$del" '.connect_aliases |= with_entries(select(.key as $k | $d | any(. == $k) | not))')" || return 1
  _pat_write "$json" || return 1
  ui_ok "Removed ${#picks[@]} gateway(s) from Pat's connect list."
  _pat_restart
}

# ---- lan ----

# _pat_addr: print "host port" from http_addr (Pat's default localhost:8080 when unset).
_pat_addr() {
  local a host port
  a="$(_pat_jq -r '.http_addr // ""')" || return 1
  : "${a:=localhost:8080}"
  host="${a%:*}"; port="${a##*:}"
  [[ "$port" =~ ^[1-9][0-9]{0,4}$ ]] || port=8080
  printf '%s %s\n' "${host:-*}" "$port"
}

_pat_lan_open_host() { case "$1" in '*'|0.0.0.0|::|'[::]') return 0 ;; *) return 1 ;; esac; }

_pat_my_ip() {
  local ip="" unknown="<this computer's address>"
  ip="$(hostname -I 2>/dev/null)" || ip=""
  ip="${ip%% *}"
  printf '%s\n' "${ip:-$unknown}"
}

_pat_set_addr() {
  local json
  json="$(_pat_jq --arg a "$1" '.http_addr = $a')" || return 1
  _pat_write "$json"
}

_pat_lan() {
  local act="${1:-status}" host port
  _pat_cfg_ready || return 1
  read -r host port < <(_pat_addr) || return 1
  case "$act" in
    status)
      if _pat_lan_open_host "$host"; then
        printf "Pat's web page is open to your local network: http://%s:%s (turn off with: %s pat lan off)\n" "$(_pat_my_ip)" "$port" "$XX_PREFIX"
        if ! harden_fw_active; then
          ui_fail "Warning: the firewall is off, so Pat's page is open to every network this computer joins. Fix: run '$XX_PREFIX pat lan off', or turn on the firewall with '$XX_PREFIX harden'."
        fi
      else
        printf "Pat's web page is for only this computer: http://localhost:%s (open it to your network with: %s pat lan on)\n" "$port" "$XX_PREFIX"
      fi ;;
    on)
      log_mark_latest
      if ! { [ "${XX_YES:-}" = 1 ] || ui_confirm "Anyone on your network will be able to open Pat and read and send your Winlink mail: Pat's page has no password. Only do this on a network you trust. Open it?"; }; then
        ui_note "Nothing changed."
        return 1
      fi
      # The firewall must be on first: without it the page would be open on every network.
      if ! harden_fw_default_deny; then
        ui_fail "Pat's page can only be opened to your network while the firewall is on and refuses incoming connections by default (otherwise it would be open on public Wi-Fi too). Nothing changed. $(harden_fw_fix)"
        return 1
      fi
      harden_pat_lan_open "$port" || { ui_fail "The firewall rule for Pat failed (see above), so Pat stays on this computer only. Fix that, then run '$XX_PREFIX pat lan on' again."; return 1; }
      _pat_set_addr "0.0.0.0:$port" || return 1
      # Journaled with the firewall rules, so `harden undo` also puts Pat back on localhost.
      harden_pat_lan_journal_addr "$(_pat_cfg)" "$port" || return 1
      ui_ok "Other devices on your network can open Pat at http://$(_pat_my_ip):$port"
      _pat_restart ;;
    off)
      log_mark_latest
      _pat_set_addr "localhost:$port" || return 1
      harden_pat_lan_close "$port" || return 1
      harden_pat_lan_drop_addr "$(_pat_cfg)" "$port" || return 1
      ui_ok "Pat's web page is for only this computer again (http://localhost:$port)."
      _pat_restart ;;
    *) printf 'Unknown lan action: %s (use status, on or off)\n' "$act" >&2; return 2 ;;
  esac
}

cmd_main() {
  local act="${1:-}" modem="" band="" grid="" refresh=0
  case "$act" in
    ''|-h|--help) _pat_usage; return 0 ;;
    lan)
      shift
      if [ $# -gt 1 ]; then printf 'Too many arguments: %s\n' "$*" >&2; return 2; fi
      _pat_lan "${1:-status}" ;;
    aliases)
      shift
      case "${1:-}" in
        --list) _pat_aliases_list; return ;;
        --remove) log_mark_latest; _pat_aliases_remove; return ;;
      esac
      while [ $# -gt 0 ]; do
        case "$1" in
          --modem|--band|--grid)
            [ $# -ge 2 ] || { printf '%s needs a value\n' "$1" >&2; return 2; }
            case "$1" in --modem) modem="$2" ;; --band) band="$2" ;; --grid) grid="$2" ;; esac
            shift 2 ;;
          --refresh) refresh=1; shift ;;
          *) printf 'Unknown option: %s\n' "$1" >&2; _pat_usage >&2; return 2 ;;
        esac
      done
      log_mark_latest
      # A saved gateway is for connecting, which transmits: not without a callsign.
      id_load
      if id_is_nocall "$XX_CALL"; then id_nocall_note; fi
      _pat_aliases_add "$modem" "$band" "$grid" "$refresh" ;;
    *)
      printf 'Unknown action: %s\n' "$act" >&2
      _pat_usage >&2
      return 2 ;;
  esac
}
