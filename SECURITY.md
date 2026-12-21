# Security policy

## Supported versions

Only the latest release (the newest `vYY.M.D` tag) is supported. Update first with
`rngr update`, then check whether the problem is still there.

## Reporting a vulnerability

Please do **not** open a public issue for a security problem.

Report it privately through this repository's **Security** tab: choose
**Report a vulnerability** (GitHub private vulnerability reporting). Only the
maintainers can read the report, and we can talk with you in it.

What to include:

- What you found and what it lets someone do.
- The `rngr` version (`rngr --version`) and your Linux Mint version.
- The steps to reproduce it, and the command or file involved.
- Whether it is already public anywhere.

Never put passwords, keys or other secrets in a report. Leave them out or black them out.

## What is in scope

- The installer itself: the scripts in this repository (`install.sh`, `bin/`,
  `cmd/`, `lib/`, `apps.sh`, the config templates and the maintainer tools).
- What it downloads and how it checks it: addresses, pinned versions and checksums,
  signing-key fingerprints, and anything that could make it install or run something
  other than what it says.
- What it changes on your computer: file permissions, firewall rules, services,
  secrets files, and the undo journal.

## What is out of scope

Bugs in the programs the installer installs (WSJT-X, Pat, fldigi, Signal and so on)
belong to their authors. Please report those upstream. If the installer sets one of
them up in an unsafe way, that part is in scope.
