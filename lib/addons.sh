# shellcheck shell=bash
# Add-ons: optional parts of the installer kept in addons/<name>/ of this same checkout, so
# '$XX_PREFIX update' brings them along. Only the add-ons named in XX_ADDONS below (reviewed,
# shipped with this version) are loaded; any other folder in addons/ is ignored (one line in
# the log). An add-on folder holds any of:
#   catalog.sh   app rows and their <id>::<hook> functions; cat_load sources it after apps.sh
#   cmd/<x>.sh   commands, run by bin/dispatch like cmd/<x>.sh; '# summary:' on line 2. A
#                name used twice (by two add-ons, or an add-on and the core) is an error.
#   tests/       bats tests, run by 'tests/run.sh unit'; known-container-gaps.txt lines
#   its own files (templates, requirements), found from its own folder
# Without the folder everything else works the same; its apps and commands are not offered.
# Hooks the core calls for any catalog app that defines them: <id>::doctor (cmd/doctor.sh),
# <id>::backup (lib/backup.sh), <id>::harden_undo_note (lib/harden.sh).
# Sourced, never executed.

# The add-ons this version ships, in load order.
XX_ADDONS=(opentak)

# addon_dirs <root>: the folders of the XX_ADDONS add-ons present under <root>/addons
# (with a catalog.sh or a cmd/ folder), in XX_ADDONS order, one per line.
addon_dirs() {
  local d n
  for d in "$1"/addons/*/; do
    [ -d "$d" ] || continue
    d="${d%/}"; n="${d##*/}"
    case " ${XX_ADDONS[*]} " in *" $n "*) continue ;; esac
    if declare -F log_info >/dev/null; then
      log_info "Ignored $d: it is not one of the add-ons this version ships (XX_ADDONS in lib/addons.sh)."
    fi
  done
  for n in "${XX_ADDONS[@]}"; do
    d="$1/addons/$n"
    if [ -f "$d/catalog.sh" ] || [ -d "$d/cmd" ]; then printf '%s\n' "$d"; fi
  done
  return 0
}

# _xx_cmd_all <root>: "<name><TAB><file>" for every command file, core first, then the add-ons'.
_xx_cmd_all() {
  local f d n
  local -a dirs=()
  mapfile -t dirs < <(addon_dirs "$1")
  for d in "$1" ${dirs[@]+"${dirs[@]}"}; do
    for f in "$d"/cmd/*.sh; do
      [ -f "$f" ] || continue
      n="${f##*/}"
      printf '%s\t%s\n' "${n%.sh}" "$f"
    done
  done
}

# xx_cmd_check <root>: rc 0 when no command name is used twice; else says which files clash
# (on stderr) and returns 1.
# Plain bash only: bin/dispatch runs it before even --version, which must work with a bare PATH.
xx_cmd_check() {
  local n f dup=""
  local -A seen=()
  while IFS=$'\t' read -r n f; do
    if [ -n "${seen[$n]:-}" ]; then
      dup="${dup:+$dup; }$n (${seen[$n]} and $f)"
    else
      seen[$n]="$f"
    fi
  done < <(_xx_cmd_all "$1")
  [ -n "$dup" ] || return 0
  printf "Error: a command is defined twice: %s. Each command may come from one file only: remove the extra file, or run '%s update' to restore the installer's files.\n" \
    "$dup" "${XX_PREFIX:-amrron}" >&2
  return 1
}

# xx_cmd_files <root>: every command file (core and add-ons), sorted by command name.
xx_cmd_files() {
  _xx_cmd_all "$1" | LC_ALL=C sort -s -t $'\t' -k1,1 | cut -f2-
}

# xx_cmd_file <root> <name>: the file of that command (rc 1 when there is none).
xx_cmd_file() {
  local n f
  while IFS=$'\t' read -r n f; do
    if [ "$n" = "$2" ]; then printf '%s\n' "$f"; return 0; fi
  done < <(_xx_cmd_all "$1")
  return 1
}
