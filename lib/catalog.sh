# shellcheck shell=bash
# Catalog engine: app registration, accessors, dependency resolution, lint.
# Sourced, never executed. Needs Bash 5 (associative arrays).
# The catalog file (apps.sh) calls `app` and `catdesc`; everything else reads
# through the cat_* accessors below.

_xx_catalog_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=lib/brand.sh
[ -n "${XX_NAME:-}" ] || source "$_xx_catalog_dir/brand.sh"
# shellcheck source=lib/addons.sh
declare -F addon_dirs >/dev/null || source "$_xx_catalog_dir/addons.sh"

CAT_VALID_CATS="digital winlink packet sdr mesh programming propagation comms email security utilities desktop"
CAT_VALID_PLATFORMS="hf-digital hf-data winlink packet mesh messaging email fileshare sdr none"
CAT_VALID_METHODS="apt deb appimage tarball apt-repo flatpak pipx source bookmark config"
CAT_REQUIRED_FIELDS="name cat platform easy method desc"
CAT_OPTIONAL_FIELDS="deps bin i386 core note pkg allow_float build_deps sha256 ver url stow_only menu icon hidden"
# Sections of the AmRRON folder in the app menu (lib/menu.sh). An app's `menu` field picks
# one; without it the section follows the app's cat.
CAT_VALID_MENUS="digital winlink packet rig sdr mesh programming propagation maps comms email security utilities"
CAT_METHOD_FIELDS="build key_url key_fpr sources"
CAT_ALL_FIELDS="$CAT_REQUIRED_FIELDS $CAT_OPTIONAL_FIELDS $CAT_METHOD_FIELDS"

declare -gA CAT_DATA=()    # "<id>|<field>" -> raw value
declare -gA CAT_DESC=()    # category -> one-line description
declare -ga CAT_ORDER=()   # ids in registration order
declare -gA CAT_SEEN=()    # id -> 1 once registered (existence marker)

_cat_in_list() { # _cat_in_list <word> <space-separated list>
  case " $2 " in *" $1 "*) return 0 ;; *) return 1 ;; esac
}

# Forget everything registered so far.
cat_reset() {
  CAT_DATA=()
  CAT_DESC=()
  CAT_ORDER=()
  CAT_SEEN=()
}

# cat_load [file]: reset, then source the catalog file, then the catalog.sh of each add-on
# in the addons/ folder next to it (lib/addons.sh). Default: ${XX_CATALOG:-$XX_REPO_DIR/apps.sh}.
cat_load() {
  local file="${1:-${XX_CATALOG:-}}" _cat_addon
  local -a _cat_addons=()
  if [ -z "$file" ]; then
    if [ -z "${XX_REPO_DIR:-}" ]; then
      printf 'Error: cannot find the app catalog because neither XX_CATALOG nor XX_REPO_DIR is set. Set XX_CATALOG to the apps.sh path, or run the installer normally.\n' >&2
      return 1
    fi
    file="$XX_REPO_DIR/apps.sh"
  fi
  if [ ! -f "$file" ]; then
    printf 'Error: the app catalog was not found at %s. Re-run the installer to restore it, or set XX_CATALOG to the right file.\n' "$file" >&2
    return 1
  fi
  cat_reset
  # shellcheck source=/dev/null
  source "$file" || return
  mapfile -t _cat_addons < <(addon_dirs "$(dirname "$file")")
  for _cat_addon in ${_cat_addons[@]+"${_cat_addons[@]}"}; do
    [ -f "$_cat_addon/catalog.sh" ] || continue
    # shellcheck source=/dev/null
    source "$_cat_addon/catalog.sh" || return
  done
}

# app <id> field=value ...: register one app. Unknown fields and duplicate
# ids are rejected so typos in the catalog are caught immediately.
app() {
  local id="${1:-}" kv key val
  if [ -z "$id" ]; then
    printf 'Error: app was called without an id. Usage: app <id> name="..." cat=... (see apps.sh).\n' >&2
    return 1
  fi
  shift
  if [ -n "${CAT_SEEN[$id]+x}" ]; then
    printf "Error: app '%s' is registered twice in the catalog. Ids must be unique; rename or remove one.\n" "$id" >&2
    return 1
  fi
  for kv in "$@"; do
    case "$kv" in
      *=*) ;;
      *) printf "Error: app '%s': '%s' is not field=value. Write it like name=\"My App\".\n" "$id" "$kv" >&2; return 1 ;;
    esac
    key="${kv%%=*}"
    if ! _cat_in_list "$key" "$CAT_ALL_FIELDS"; then
      printf "Error: app '%s': unknown field '%s'. Allowed fields: %s.\n" "$id" "$key" "$CAT_ALL_FIELDS" >&2
      return 1
    fi
  done
  CAT_ORDER+=("$id")
  CAT_SEEN["$id"]=1
  for kv in "$@"; do
    key="${kv%%=*}"
    val="${kv#*=}"
    CAT_DATA["$id|$key"]="$val"
  done
}

# catdesc <cat> "<description>": one-line description shown in menus.
catdesc() {
  if [ $# -ne 2 ] || [ -z "$1" ]; then
    printf 'Error: catdesc needs a category and a description: catdesc digital "Keyboard modes".\n' >&2
    return 1
  fi
  CAT_DESC["$1"]="$2"
}

cat_desc() {
  if [ -z "${CAT_DESC[$1]+x}" ]; then
    printf "Error: category '%s' has no description. Add: catdesc %s \"...\" to the catalog.\n" "$1" "$1" >&2
    return 1
  fi
  printf '%s\n' "${CAT_DESC[$1]}"
}

cat_ids() {
  local id
  for id in "${CAT_ORDER[@]:-}"; do
    [ -z "$id" ] || printf '%s\n' "$id"
  done
}

_cat_exists() { [ -n "${CAT_SEEN[$1]+x}" ]; }

# cat_get <id> <field>: field value with {ver} substituted; empty if unset.
cat_get() {
  local id="$1" field="$2" val ver
  if ! _cat_exists "$id"; then
    printf "Error: there is no app '%s' in the catalog. Check the spelling (see apps.sh).\n" "$id" >&2
    return 1
  fi
  val="${CAT_DATA["$id|$field"]:-}"
  ver="${CAT_DATA["$id|ver"]:-}"
  printf '%s\n' "${val//\{ver\}/$ver}"
}

# cat_name <id>: the display name, falling back to the id (also for an id not in the
# catalog, where cat_get's error still goes to stderr). Always returns 0.
cat_name() {
  local n
  n="$(cat_get "$1" name)" || n=""
  printf '%s\n' "${n:-$1}"
}

# cat_hidden <id>: 0 when the app is a helper (hidden=yes): never offered in the menus or
# listed in the results, but still installed as a dependency or by its own command.
cat_hidden() { [ "${CAT_DATA["$1|hidden"]:-}" = yes ]; }

# cat_ids_where <field> <value>: ids whose raw field equals value.
cat_ids_where() {
  local id
  for id in "${CAT_ORDER[@]:-}"; do
    [ -n "$id" ] || continue
    if [ "${CAT_DATA["$id|$1"]:-}" = "$2" ]; then
      printf '%s\n' "$id"
    fi
  done
}

# cat_has_fn <id> <hook>: 0 if <id>::<hook> is a defined function.
cat_has_fn() {
  declare -F "$1::$2" >/dev/null
}

# cat_ids_with_fn <hook>: the ids (catalog order) that define <id>::<hook>, one per line.
cat_ids_with_fn() {
  local id
  for id in ${CAT_ORDER[@]+"${CAT_ORDER[@]}"}; do
    if declare -F "$id::$1" >/dev/null; then printf '%s\n' "$id"; fi
  done
  return 0
}

# cat_resolve <ids...>: ids plus their deps, deps first. Fails on an unknown
# id or a dependency loop.
cat_resolve() {
  local -A _state=()
  local -a _out=() _path=()
  local id
  for id in "$@"; do
    _cat_visit "$id" "" || return 1
  done
  for id in "${_out[@]:-}"; do
    [ -z "$id" ] || printf '%s\n' "$id"
  done
}

# Depth-first walk. Uses _state/_out/_path from cat_resolve (dynamic scope).
_cat_visit() {
  local id="$1" parent="$2" dep p loop=""
  if ! _cat_exists "$id"; then
    if [ -n "$parent" ]; then
      printf "Error: app '%s' needs '%s' (field deps), but '%s' is not in the catalog. Fix the deps list or add the app.\n" "$parent" "$id" "$id" >&2
    else
      printf "Error: there is no app '%s' in the catalog. Check the spelling.\n" "$id" >&2
    fi
    return 1
  fi
  case "${_state[$id]:-}" in
    done) return 0 ;;
    visiting)
      for p in "${_path[@]}"; do
        if [ "$p" = "$id" ] || [ -n "$loop" ]; then loop="$loop$p -> "; fi
      done
      printf "Error: dependency loop: %s%s. Remove one of the deps so they stop pointing at each other.\n" "$loop" "$id" >&2
      return 1 ;;
  esac
  _state[$id]=visiting
  _path+=("$id")
  for dep in ${CAT_DATA["$id|deps"]:-}; do
    _cat_visit "$dep" "$id" || return 1
  done
  unset '_path[${#_path[@]}-1]'
  _state[$id]='done'
  _out+=("$id")
}

# cat_valid_ver <ver>: 0 for a safe version string (no path tricks, no leading dash).
cat_valid_ver() {
  local re='^[A-Za-z0-9._+~-]+$'
  [[ "${1:-}" =~ $re ]] || return 1
  case "$1" in -*|*..*) return 1 ;; esac
}

# cat_valid_words <kind> <words>: every space-separated word must be a safe name.
#   apt     debian package name, optional :arch   (^[a-z0-9][a-z0-9.+:-]*$)
#   flatpak application id                        (^[A-Za-z0-9._-]+$, no leading dash)
#   pipx    python distribution name              (^[A-Za-z0-9][A-Za-z0-9._-]*$)
# Empty input is valid (callers check presence separately). Globbing is off.
cat_valid_words() {
  local kind="$1" re w
  local -a words=()
  case "$kind" in
    apt) re='^[a-z0-9][a-z0-9.+:-]*$' ;;
    flatpak) re='^[A-Za-z0-9._][A-Za-z0-9._-]*$' ;;
    pipx) re='^[A-Za-z0-9][A-Za-z0-9._-]*$' ;;
    *) return 1 ;;
  esac
  read -ra words <<< "${2:-}"
  for w in "${words[@]}"; do
    [[ "$w" =~ $re ]] || return 1
  done
}

# Report one lint problem; sets `bad` in cat_lint (dynamic scope).
_cat_problem() { printf '%s\n' "$*"; bad=1; }

# cat_lint: print one line per problem; non-zero if any.
# Platform coverage: every valid platform except none needs an easy=yes app.
# XX_LINT_PARTIAL=yes relaxes that to platforms used by some app (small
# test catalogs only).
cat_lint() {
  local bad=0 id f m v p c err
  local -A plat_used=() plat_easy=() cat_used=()

  for id in "${CAT_ORDER[@]:-}"; do
    [ -n "$id" ] || continue
    for f in $CAT_REQUIRED_FIELDS; do
      [ -n "${CAT_DATA["$id|$f"]:-}" ] || _cat_problem "$id: $f is missing (required for every app)."
    done
    c="${CAT_DATA["$id|cat"]:-}"
    if [ -n "$c" ]; then
      _cat_in_list "$c" "$CAT_VALID_CATS" || _cat_problem "$id: cat '$c' is not valid. Use one of: $CAT_VALID_CATS."
      cat_used["$c"]=1
    fi
    p="${CAT_DATA["$id|platform"]:-}"
    if [ -n "$p" ]; then
      _cat_in_list "$p" "$CAT_VALID_PLATFORMS" || _cat_problem "$id: platform '$p' is not valid. Use one of: $CAT_VALID_PLATFORMS."
      plat_used["$p"]=1
      [ "${CAT_DATA["$id|easy"]:-}" != yes ] || plat_easy["$p"]=1
    fi
    v="${CAT_DATA["$id|easy"]:-}"
    if [ -n "$v" ] && [ "$v" != yes ] && [ "$v" != no ]; then
      _cat_problem "$id: easy '$v' is not valid. Use yes or no."
    fi
    for f in core i386 allow_float hidden; do
      v="${CAT_DATA["$id|$f"]:-}"
      if [ -n "$v" ] && [ "$v" != yes ]; then _cat_problem "$id: $f '$v' is not valid. Use $f=yes or leave it out."; fi
    done

    m="${CAT_DATA["$id|method"]:-}"
    if [ -n "$m" ]; then
      if ! _cat_in_list "$m" "$CAT_VALID_METHODS"; then
        _cat_problem "$id: method '$m' is not valid. Use one of: $CAT_VALID_METHODS."
      else
        local need=""
        case "$m" in
          apt|flatpak) need="pkg" ;;
          deb|appimage|tarball) need="ver url sha256" ;;
          apt-repo) need="pkg key_url key_fpr sources" ;;
          pipx) need="pkg ver" ;;
          source) need="ver url sha256 build" ;;
          bookmark) need="url" ;;
        esac
        for f in $need; do
          [ -n "${CAT_DATA["$id|$f"]:-}" ] || _cat_problem "$id: $f is missing (method '$m' needs it)."
        done
      fi
    fi

    v="${CAT_DATA["$id|ver"]:-}"
    if [ -n "$v" ] && ! cat_valid_ver "$v"; then
      _cat_problem "$id: ver '$v' is not valid. Use letters, digits and . _ + ~ - only (no '..', no leading '-')."
    fi
    v="${CAT_DATA["$id|pkg"]:-}"
    if [ -n "$v" ]; then
      case "$m" in flatpak) f=flatpak ;; pipx) f=pipx ;; *) f=apt ;; esac
      cat_valid_words "$f" "$v" || _cat_problem "$id: pkg '$v' is not a valid $f package name. Use plain names (no leading '-', no special characters)."
    fi
    v="${CAT_DATA["$id|stow_only"]:-}"
    if [ -n "$v" ] && ! [[ "$v" =~ ^[a-z0-9]+( [a-z0-9]+)*$ ]]; then
      _cat_problem "$id: stow_only '$v' must be top-level folder names such as: bin (lowercase, space-separated)."
    fi
    v="${CAT_DATA["$id|menu"]:-}"
    if [ -n "$v" ] && ! _cat_in_list "$v" "$CAT_VALID_MENUS"; then
      _cat_problem "$id: menu '$v' is not valid. Use one of: $CAT_VALID_MENUS."
    fi
    v="${CAT_DATA["$id|icon"]:-}"
    if [ -n "$v" ] && ! [[ "$v" =~ ^[A-Za-z0-9][A-Za-z0-9._-]*$ ]]; then
      _cat_problem "$id: icon '$v' must be a stock icon name or a file name in assets/icons (letters, digits and . _ - only)."
    fi
    v="${CAT_DATA["$id|build_deps"]:-}"
    if [ -n "$v" ]; then
      cat_valid_words apt "$v" || _cat_problem "$id: build_deps '$v' must be plain apt package names (lowercase letters, digits, . + - and :arch)."
    fi

    v="${CAT_DATA["$id|sha256"]:-}"
    if [ -n "$v" ]; then
      if [ "$v" = float ]; then
        [ "${CAT_DATA["$id|allow_float"]:-}" = yes ] || _cat_problem "$id: sha256=float is only allowed with allow_float=yes (SDR++ nightly only). Use the real 64-character checksum."
      elif ! [[ "$v" =~ ^[0-9a-fA-F]{64}$ ]]; then
        _cat_problem "$id: sha256 '$v' must be 64 hex characters (or float with allow_float=yes)."
      fi
    fi

    for f in ${CAT_DATA["$id|deps"]:-}; do
      _cat_exists "$f" || _cat_problem "$id: deps lists '$f', which is not in the catalog."
    done
    # Missing deps are reported above; here only loops (with the real cause).
    err="$(cat_resolve "$id" 2>&1 >/dev/null)" || case "$err" in
      *"dependency loop"*) _cat_problem "$id: ${err#Error: }" ;;
    esac
  done

  for c in "${!CAT_DESC[@]}"; do
    _cat_in_list "$c" "$CAT_VALID_CATS" || _cat_problem "catdesc '$c' is not a valid category. Use one of: $CAT_VALID_CATS."
  done
  for c in "${!cat_used[@]}"; do
    _cat_in_list "$c" "$CAT_VALID_CATS" || continue
    [ -n "${CAT_DESC[$c]+x}" ] || _cat_problem "category '$c' is used by an app but has no description. Add: catdesc $c \"...\""
  done

  for p in $CAT_VALID_PLATFORMS; do
    [ "$p" != none ] || continue
    if [ -n "${plat_used[$p]:-}" ] || [ "${XX_LINT_PARTIAL:-}" != yes ]; then
      [ -n "${plat_easy[$p]:-}" ] || _cat_problem "platform '$p' has no easy=yes app. Every platform needs at least one easy app."
    fi
  done

  for f in $(compgen -A function); do
    case "$f" in
      bats::*) ;; # bats' own internals, present only under the test runner
      *::*)
        id="${f%%::*}"
        _cat_exists "$id" || _cat_problem "function $f refers to '$id', which is not a registered app. Rename it or register the app."
        ;;
    esac
  done

  return "$bad"
}
