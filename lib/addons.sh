# shellcheck shell=bash
# Add-ons: optional parts of the installer kept in addons/<name>/ of this same checkout, so
# '$XX_PREFIX update' brings them along. An add-on folder holds any of:
#   catalog.sh   app rows and their <id>::<hook> functions; cat_load sources it after apps.sh
#   cmd/<x>.sh   commands, run by bin/dispatch like cmd/<x>.sh (a core command of the same
#                name wins); '# summary:' on line 2
#   tests/       bats tests, run by 'tests/run.sh unit'; known-container-gaps.txt lines
#   its own files (templates, requirements), found from its own folder
# Without the folder everything else works the same; its apps and commands are not offered.
# Hooks the core calls for any catalog app that defines them: <id>::doctor (cmd/doctor.sh),
# <id>::backup (lib/backup.sh), <id>::harden_undo_note (lib/harden.sh).
# Sourced, never executed.

# addon_dirs <root>: the add-on folders under <root>/addons, sorted, one per line.
addon_dirs() {
  local d
  for d in "$1"/addons/*/; do
    [ -d "$d" ] || continue
    if [ -f "$d/catalog.sh" ] || [ -d "$d/cmd" ]; then printf '%s\n' "${d%/}"; fi
  done
  return 0
}

# xx_cmd_files <root>: every command file (core cmd/*.sh, then the add-ons'), sorted by
# command name, one per line.
xx_cmd_files() {
  local f d n
  local -a dirs=()
  local -A seen=()
  mapfile -t dirs < <(addon_dirs "$1")
  {
    for d in "$1" ${dirs[@]+"${dirs[@]}"}; do
      for f in "$d"/cmd/*.sh; do
        [ -f "$f" ] || continue
        n="${f##*/}"; n="${n%.sh}"
        [ -z "${seen[$n]:-}" ] || continue
        seen[$n]=1
        printf '%s\t%s\n' "$n" "$f"
      done
    done
  } | LC_ALL=C sort -t $'\t' -k1,1 | cut -f2-
}

# xx_cmd_file <root> <name>: the file of that command (rc 1 when there is none).
xx_cmd_file() {
  local d
  local -a dirs=()
  mapfile -t dirs < <(addon_dirs "$1")
  for d in "$1" ${dirs[@]+"${dirs[@]}"}; do
    if [ -f "$d/cmd/$2.sh" ]; then printf '%s\n' "$d/cmd/$2.sh"; return 0; fi
  done
  return 1
}
