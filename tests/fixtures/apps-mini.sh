# shellcheck shell=bash
# Small clean catalog used by tests/unit/catalog.bats.
catdesc digital "Keyboard-to-keyboard modes"
catdesc winlink "Email over radio"
catdesc utilities "Handy helpers"

app wsjtx \
  name="WSJT-X" cat=digital platform=hf-digital easy=yes \
  method=apt pkg=wsjtx bin=wsjtx \
  desc="Weak-signal FT8 and FT4 contacts"

app js8call \
  name="JS8Call" cat=digital platform=hf-digital easy=yes \
  method=deb ver=2.3.1 deps="wsjtx" \
  url="https://example.org/js8call/v{ver}/js8call_{ver}_amd64.deb" \
  sha256=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef bin=js8call \
  desc="Keyboard-to-keyboard messaging over HF"

app gridtracker \
  name="GridTracker" cat=digital platform=hf-digital easy=no \
  method=flatpak pkg=org.example.GridTracker \
  desc="Map of the stations you hear"

app vara \
  name="VARA HF" cat=winlink platform=none easy=no \
  method=manual hint="Download it from the author's site and run amrron vara" \
  desc="Fast HF modem for Winlink (you supply the file)"

app hamclock \
  name="HamClock" cat=utilities platform=none easy=no \
  method=apt pkg=hamclock deps="js8call" \
  desc="Clock with propagation and space weather"
