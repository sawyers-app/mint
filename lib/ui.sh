# shellcheck shell=bash
# UI: gum wrappers with a plain read/select fallback. Sourced, never executed.
# Functions that return an answer print it on stdout so callers can use $(...).
# Everything interactive (menus, prompts, spinners) draws on stderr.
# Backend: gum when installed, XX_UI is not "plain", and stdin is a terminal.
# XX_UI=gum forces gum (tests); XX_UI=plain forces the fallback.

_xx_ui_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/brand.sh
[ -n "${XX_NAME:-}" ] || source "$_xx_ui_dir/brand.sh"

# One accent color (amber) for the whole UI.
XX_ACCENT="${XX_ACCENT:-#FF8C00}"

_ui_use_gum() {
  [ "${XX_UI:-}" != plain ] || return 1
  command -v gum >/dev/null 2>&1 || return 1
  [ "${XX_UI:-}" = gum ] || [ -t 0 ]
}

# Wrap text in the accent color (24-bit ANSI) only when stdout is a terminal.
_ui_accent() {
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
    local hex="${XX_ACCENT#\#}"
    printf '\033[38;2;%d;%d;%dm%s\033[0m' \
      "$((16#${hex:0:2}))" "$((16#${hex:2:2}))" "$((16#${hex:4:2}))" "$1"
  else
    printf '%s' "$1"
  fi
}

# _ui_gum_run <out-var> <gum args…>: run gum capturing stdout.
# Returns 0 on success, 1 on cancel (Esc 130, Ctrl-C 1), else gum's own code.
_ui_gum_run() {
  local __var="$1" __out __rc=0
  shift
  __out="$(gum "$@")" || __rc=$?
  case "$__rc" in
    0) printf -v "$__var" '%s' "$__out"; return 0 ;;
    1|130) return 1 ;;
    *) return "$__rc" ;;
  esac
}

ui_header() {
  local title="$1" sub="$XX_NAME $XX_VERSION"
  if _ui_use_gum; then
    gum style --border rounded --border-foreground "$XX_ACCENT" \
      --foreground "$XX_ACCENT" --padding "0 2" --bold "$title" "$sub"
    return 0
  fi
  local w=${#title}
  [ ${#sub} -gt "$w" ] && w=${#sub}
  local bar
  bar="$(printf '%*s' "$((w + 2))" '' | tr ' ' '-')"
  _ui_accent "+${bar}+"; printf '\n'
  _ui_accent "$(printf '| %-*s |' "$w" "$title")"; printf '\n'
  _ui_accent "$(printf '| %-*s |' "$w" "$sub")"; printf '\n'
  _ui_accent "+${bar}+"; printf '\n'
}

# ui_choose <prompt> <opt…>: print the choice; return 1 on cancel.
ui_choose() {
  local prompt="$1"; shift
  if _ui_use_gum; then
    local out
    _ui_gum_run out choose --header "$prompt" "$@" || return $?
    printf '%s\n' "$out"
    return 0
  fi
  local i ans
  while :; do
    {
      printf '%s\n' "$prompt"
      i=1
      local o
      for o in "$@"; do printf '  %d) %s\n' "$i" "$o"; i=$((i + 1)); done
      printf 'Number (q to cancel): '
    } >&2
    IFS= read -r ans || { printf '\n' >&2; return 1; }
    case "$ans" in
      q|Q) return 1 ;;
      ''|*[!0-9]*) printf 'Please enter a number from 1 to %d, or q.\n' "$#" >&2 ;;
      *)
        if [ "$ans" -ge 1 ] && [ "$ans" -le "$#" ]; then
          printf '%s\n' "${!ans}"
          return 0
        fi
        printf 'Please enter a number from 1 to %d, or q.\n' "$#" >&2 ;;
    esac
  done
}

# ui_multi <prompt> <preselected-csv> <opt…>: print chosen options, one per line.
ui_multi() {
  local prompt="$1" pre="$2"; shift 2
  if _ui_use_gum; then
    local out args=(--no-limit --header "$prompt")
    [ -z "$pre" ] || args+=(--selected "$pre")
    _ui_gum_run out choose "${args[@]}" "$@" || return $?
    [ -z "$out" ] || printf '%s\n' "$out"
    return 0
  fi
  local o i ans n tok bad
  local -a sel=()
  while :; do
    {
      printf '%s\n' "$prompt"
      i=1
      for o in "$@"; do
        case ",$pre," in *",$o,"*) printf '  %d) [x] %s\n' "$i" "$o" ;; *) printf '  %d) [ ] %s\n' "$i" "$o" ;; esac
        i=$((i + 1))
      done
      printf 'Numbers separated by spaces, Enter to keep [x] marks, q to cancel: '
    } >&2
    IFS= read -r ans || { printf '\n' >&2; return 1; }
    case "$ans" in q|Q) return 1 ;; esac
    sel=()
    bad=0
    if [ -z "$ans" ]; then
      for o in "$@"; do
        case ",$pre," in *",$o,"*) sel+=("$o") ;; esac
      done
    else
      for tok in ${ans//,/ }; do
        case "$tok" in ''|*[!0-9]*) bad=1; break ;; esac
        n=$tok
        if [ "$n" -lt 1 ] || [ "$n" -gt "$#" ]; then bad=1; break; fi
        sel+=("${!n}")
      done
    fi
    if [ "$bad" = 1 ]; then
      printf 'Please enter numbers from 1 to %d, or q.\n' "$#" >&2
      continue
    fi
    [ "${#sel[@]}" -eq 0 ] || printf '%s\n' "${sel[@]}"
    return 0
  done
}

# ui_input <prompt> [default] [--password]: print the typed text.
ui_input() {
  local prompt="$1" default="" pw=0
  shift
  if [ $# -gt 0 ] && [ "$1" != --password ]; then default="$1"; shift; fi
  [ "${1:-}" != --password ] || pw=1
  if _ui_use_gum; then
    local out args=(--prompt "$prompt: " --value "$default")
    [ "$pw" = 0 ] || args+=(--password)
    _ui_gum_run out input "${args[@]}" || return $?
    printf '%s\n' "$out"
    return 0
  fi
  local ans
  if [ -n "$default" ] && [ "$pw" = 0 ]; then
    printf '%s [%s]: ' "$prompt" "$default" >&2
  else
    printf '%s: ' "$prompt" >&2
  fi
  if [ "$pw" = 1 ]; then
    IFS= read -r -s ans || { printf '\n' >&2; return 1; }
    printf '\n' >&2
  else
    IFS= read -r ans || { printf '\n' >&2; return 1; }
  fi
  printf '%s\n' "${ans:-$default}"
}

# ui_confirm <prompt>: return 0 for yes, 1 for no/cancel.
ui_confirm() {
  local prompt="$1" rc=0
  if _ui_use_gum; then
    gum confirm "$prompt" || rc=$?
    case "$rc" in 0) return 0 ;; *) return 1 ;; esac
  fi
  local ans
  printf '%s [y/N]: ' "$prompt" >&2
  IFS= read -r ans || { printf '\n' >&2; return 1; }
  case "$ans" in y|Y|yes|YES|Yes) return 0 ;; *) return 1 ;; esac
}

# ui_spin <title> <cmd…>: run cmd with a spinner; return cmd's exit code.
# Failures are never hidden: gum shows stderr (--show-error) and we print a ✗ line.
# gum can only spawn real programs, so shell functions run in the plain path.
ui_spin() {
  local title="$1" rc=0
  shift
  if _ui_use_gum && [ "$(type -t "$1")" = file ]; then
    gum spin --spinner dot --title "$title" --show-error -- "$@" || rc=$?
  else
    printf '… %s\n' "$title" >&2
    "$@" || rc=$?
  fi
  if [ "$rc" -ne 0 ]; then
    ui_fail "$title (exit $rc)" >&2
  fi
  return "$rc"
}

# ui_table <tsv-file>: show a tab-separated file as a table.
ui_table() {
  local f="$1"
  if _ui_use_gum; then
    gum table --print --separator $'\t' --file "$f"
  elif command -v column >/dev/null 2>&1; then
    column -t -s $'\t' < "$f"
  else
    cat "$f"
  fi
}

ui_ok()   { printf '%s %s\n' "$(_ui_accent '✓')" "$*"; }
ui_skip() { printf '%s %s\n' "$(_ui_accent '↷')" "$*"; }
ui_fail() { printf '%s %s\n' "$(_ui_accent '✗')" "$*"; }
ui_note() { printf '%s %s\n' "$(_ui_accent '•')" "$*"; }
