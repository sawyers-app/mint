#!/usr/bin/env bats
# Maintainer tools: dev/bump, dev/new-app, dev/check-links, dev/gen-readme-easy.
# A fake web (tests/fixtures/fake-web-curl) answers every request from files in $FAKE_WEB.
load '../helpers'
bats_require_minimum_version 1.5.0

setup() {
  setup_sandbox
  mkdir -p "$BATS_TEST_TMPDIR/bin" "$BATS_TEST_TMPDIR/web"
  ln -s "$REPO_ROOT/tests/fixtures/fake-web-curl" "$BATS_TEST_TMPDIR/bin/curl"
  export PATH="$BATS_TEST_TMPDIR/bin:$PATH"
  export FAKE_WEB="$BATS_TEST_TMPDIR/web" FAKE_WEB_STDIN="$BATS_TEST_TMPDIR/stdin.txt"
  export XX_LINT_PARTIAL=yes
  export XX_CATALOG="$BATS_TEST_TMPDIR/apps.sh"
  OLD_SHA="$(printf 'widget-2.3.1' | sha256sum | cut -d' ' -f1)"
  NEW_SHA="$(printf 'widget-2.3.2' | sha256sum | cut -d' ' -f1)"
  TAR_OLD_SHA="$(printf 'tarthing-4.2.13' | sha256sum | cut -d' ' -f1)"
  TAR_NEW_SHA="$(printf 'tarthing-4.3.0' | sha256sum | cut -d' ' -f1)"
  write_catalog
}

# web_put <url> <content>: make the fake web serve <content> at <url>.
web_put() {
  local key="${1#https://}"
  key="${key//[\/?&=:]/_}"
  printf '%s' "$2" > "$FAKE_WEB/$key"
}

write_catalog() {
  cat > "$XX_CATALOG" <<CAT
# shellcheck shell=bash
catdesc digital "Digital modes"
catdesc utilities "Helpers"

# source: https://github.com/acme/widget/releases
app widget \\
  name="Widget" cat=digital platform=hf-digital easy=yes \\
  method=deb ver=2.3.1 pkg=widget bin=widget \\
  url="https://github.com/acme/widget/releases/download/v{ver}/widget_{ver}_amd64.deb" \\
  sha256=$OLD_SHA \\
  desc="A widget."

# source: https://www.w1hkj.org/files/tarthing/
app tarthing \\
  name="Tarthing" cat=digital platform=hf-digital easy=no \\
  method=source ver=4.2.13 bin=tarthing \\
  url="https://www.w1hkj.org/files/tarthing/tarthing-{ver}.tar.gz" \\
  sha256=$TAR_OLD_SHA \\
  build='./configure && make' \\
  desc="A tarball thing."

# source: https://example.org/
app nightly \\
  name="Nightly" cat=utilities platform=none easy=no \\
  method=deb ver=nightly pkg=nightly bin=nightly \\
  url="https://example.org/nightly.deb" \\
  sha256=$OLD_SHA \\
  desc="Fixed address, cannot be bumped by tool."

# === Overrides ===============================================================
# nothing here
CAT
}

# The fake web as it looks on the upstream sites right now.
serve_upstream() {
  web_put "https://api.github.com/repos/acme/widget/releases/latest" '{
  "url": "x",
  "tag_name": "v2.3.2",
  "name": "Widget 2.3.2"
}'
  web_put "https://github.com/acme/widget/releases/download/v2.3.2/widget_2.3.2_amd64.deb" 'widget-2.3.2'
  web_put "https://github.com/acme/widget/releases/download/v2.3.1/widget_2.3.1_amd64.deb" 'widget-2.3.1'
  web_put "https://www.w1hkj.org/files/tarthing/" '<html><body>
<a href="tarthing-4.2.12.tar.gz">tarthing-4.2.12.tar.gz</a>
<a href="tarthing-4.2.13.tar.gz">tarthing-4.2.13.tar.gz</a>
<a href="tarthing-4.3.0.tar.gz">tarthing-4.3.0.tar.gz</a>
<a href="tarthing-4.3.0.tar.gz.sig">tarthing-4.3.0.tar.gz.sig</a>
<a href="tarthing-9.9.9-rc1.tar.gz">rc</a></body></html>'
  web_put "https://www.w1hkj.org/files/tarthing/tarthing-4.3.0.tar.gz" 'tarthing-4.3.0'
  web_put "https://www.w1hkj.org/files/tarthing/tarthing-4.2.13.tar.gz" 'tarthing-4.2.13'
  web_put "https://example.org/nightly.deb" 'widget-2.3.1'
}

# ---------------------------------------------------------------- bump

@test "bump: a GitHub app gets the new ver and sha256, prints a diff, touches nothing else" {
  serve_upstream
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -0 "$REPO_ROOT/dev/bump" widget
  [[ "$output" == *"-  method=deb ver=2.3.1 pkg=widget"* ]]
  [[ "$output" == *"+  method=deb ver=2.3.2 pkg=widget"* ]]
  [[ "$output" == *"+  sha256=$NEW_SHA"* ]]
  grep -q "ver=2.3.2 pkg=widget" "$XX_CATALOG"
  grep -q "sha256=$NEW_SHA" "$XX_CATALOG"
  ! grep -q "$OLD_SHA.*widget" <(sed -n '/^app widget/,/^$/p' "$XX_CATALOG")
  # Every line outside the widget row is byte-identical.
  diff <(sed '/^app widget/,/^$/d' "$BATS_TEST_TMPDIR/before.sh") <(sed '/^app widget/,/^$/d' "$XX_CATALOG")
  # url keeps its {ver} placeholder.
  grep -q 'v{ver}/widget_{ver}_amd64.deb' "$XX_CATALOG"
}

@test "bump: the result still loads and passes lint" {
  serve_upstream
  run -0 "$REPO_ROOT/dev/bump" widget
  source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/catalog.sh"
  cat_load "$XX_CATALOG"
  [ "$(cat_get widget ver)" = 2.3.2 ]
  cat_lint
}

@test "bump: w1hkj directory listing picks the newest plain version" {
  serve_upstream
  run -0 "$REPO_ROOT/dev/bump" tarthing
  grep -q "ver=4.3.0 bin=tarthing" "$XX_CATALOG"
  grep -q "sha256=$TAR_NEW_SHA" "$XX_CATALOG"
}

@test "bump: already current changes nothing and says so" {
  serve_upstream
  web_put "https://api.github.com/repos/acme/widget/releases/latest" '{"tag_name": "v2.3.1"}'
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -0 "$REPO_ROOT/dev/bump" widget
  [[ "$output" == *"up to date"* ]]
  cmp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
}

@test "bump: --all --report lists outdated apps and changes nothing" {
  serve_upstream
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -0 "$REPO_ROOT/dev/bump" --all --report
  [[ "$output" == *"widget"*"2.3.1"*"2.3.2"* ]]
  [[ "$output" == *"tarthing"*"4.2.13"*"4.3.0"* ]]
  cmp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -1 grep -q 'widget_2.3.2_amd64.deb' "$STUB_LOG"
}

@test "bump: --all updates every outdated app" {
  serve_upstream
  run -0 "$REPO_ROOT/dev/bump" --all
  grep -q "ver=2.3.2 pkg=widget" "$XX_CATALOG"
  grep -q "ver=4.3.0 bin=tarthing" "$XX_CATALOG"
  grep -q "ver=nightly" "$XX_CATALOG"
}

@test "bump: a failed download leaves apps.sh unchanged and exits non-zero" {
  serve_upstream
  rm "$FAKE_WEB/github.com_acme_widget_releases_download_v2.3.2_widget_2.3.2_amd64.deb"
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -1 "$REPO_ROOT/dev/bump" widget
  [[ "$output" == *"widget"* ]]
  cmp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
}

@test "bump: a GitHub API failure is reported and apps.sh is unchanged" {
  serve_upstream
  rm "$FAKE_WEB/api.github.com_repos_acme_widget_releases_latest"
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -1 "$REPO_ROOT/dev/bump" widget
  [[ "$output" == *"widget"* ]]
  cmp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
}

@test "bump: unknown id and no arguments fail with a plain message" {
  run -1 "$REPO_ROOT/dev/bump" nosuchapp
  [[ "$output" == *"nosuchapp"* ]]
  run -2 "$REPO_ROOT/dev/bump"
  [[ "$output" == *"Usage"* ]]
}

@test "bump: GITHUB_TOKEN reaches the API through stdin only and is never printed" {
  serve_upstream
  GITHUB_TOKEN=ghp_secretvalue123 run -0 "$REPO_ROOT/dev/bump" widget
  [[ "$output" != *ghp_secretvalue123* ]]
  grep -q 'Authorization: Bearer ghp_secretvalue123' "$FAKE_WEB_STDIN"
  run -1 grep -q ghp_secretvalue123 "$STUB_LOG"
}

@test "bump: whitemesa (folder listing forbidden) is read from the product page" {
  OLD="$(printf 'meshy-2.12' | sha256sum | cut -d' ' -f1)"
  NEWH="$(printf 'meshy-2.13' | sha256sum | cut -d' ' -f1)"
  sed -i '/^# === Overrides/i\
# source: https://www.whitemesa.net/meshy/meshy.html\
app meshy \\\
  name="Meshy" cat=utilities platform=none easy=no \\\
  method=tarball ver=2.12 bin=meshy \\\
  url="https://www.whitemesa.net/meshy/pkg/meshy-{ver}-bin-linux-gnu-x86_64.tar.gz" \\\
  sha256='"$OLD"' \\\
  desc="Mesh thing."\
' "$XX_CATALOG"
  serve_upstream
  web_put "https://www.whitemesa.net/meshy/meshy.html" '<a href="https://www.whitemesa.net/meshy/pkg/meshy-2.13-bin-linux-gnu-x86_64.tar.gz">x</a> <a href=".../meshy-2.12-bin-linux-gnu-x86_64.tar.gz">old</a> meshy-2.13-bin-linux-gnu-armv7l.tar.gz'
  web_put "https://www.whitemesa.net/meshy/pkg/meshy-2.13-bin-linux-gnu-x86_64.tar.gz" 'meshy-2.13'
  run -0 "$REPO_ROOT/dev/bump" meshy
  grep -q "ver=2.13 bin=meshy" "$XX_CATALOG"
  grep -q "sha256=$NEWH" "$XX_CATALOG"
}

@test "bump: a repository whose latest release belongs to another product is skipped with the reason" {
  serve_upstream
  web_put "https://api.github.com/repos/acme/widget/releases/latest" '{"tag_name": "widget-android-2.3.2"}'
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -0 "$REPO_ROOT/dev/bump" widget
  [[ "$output" == *"widget-android-2.3.2"*"by hand"* ]]
  cmp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
}

@test "bump: an app whose address has no {ver} is skipped, not guessed" {
  serve_upstream
  run -0 "$REPO_ROOT/dev/bump" nightly
  [[ "$output" == *"by hand"* ]]
}

# ---------------------------------------------------------------- new-app

new_app_input() { # id name cat platform easy method desc source ver url pkg bin deps note
  printf '%s\n' "$@"
}

@test "new-app: a deb app gets a lint-clean row with the sha256 of the real download" {
  serve_upstream
  web_put "https://github.com/acme/gadget/releases/download/v1.0.0/gadget_1.0.0_amd64.deb" 'gadget-1.0.0'
  want="$(printf 'gadget-1.0.0' | sha256sum | cut -d' ' -f1)"
  run -0 "$REPO_ROOT/dev/new-app" < <(new_app_input gadget Gadget digital hf-digital no deb "A gadget for tests." https://github.com/acme/gadget/releases 1.0.0 'https://github.com/acme/gadget/releases/download/v{ver}/gadget_{ver}_amd64.deb' gadget gadget '' '')
  grep -q "sha256=$want" "$XX_CATALOG"
  grep -q '^# source: https://github.com/acme/gadget/releases$' "$XX_CATALOG"
  # Row sits before the Overrides marker.
  [ "$(grep -n '^app gadget' "$XX_CATALOG" | cut -d: -f1)" -lt "$(grep -n '^# === Overrides' "$XX_CATALOG" | cut -d: -f1)" ]
  source "$REPO_ROOT/lib/brand.sh"; source "$REPO_ROOT/lib/core.sh"; source "$REPO_ROOT/lib/catalog.sh"
  cat_load "$XX_CATALOG"
  cat_lint
  [ "$(cat_get gadget url)" = "https://github.com/acme/gadget/releases/download/v1.0.0/gadget_1.0.0_amd64.deb" ]
  [ "$(cat_get gadget easy)" = no ]
}

@test "new-app: a failed download adds nothing" {
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -1 "$REPO_ROOT/dev/new-app" < <(new_app_input gadget Gadget digital hf-digital no deb "A gadget." https://example.org 1.0.0 'https://example.org/g_{ver}.deb' gadget gadget '' '')
  cmp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
}

@test "new-app: an apt app needs no download" {
  run -0 "$REPO_ROOT/dev/new-app" < <(printf '%s\n' hamthing HamThing utilities none no apt "Helps." https://packages.ubuntu.com/noble/hamthing hamthing '' '' '')
  grep -q '^app hamthing' "$XX_CATALOG"
  grep -q 'pkg=hamthing' "$XX_CATALOG"
  run -1 grep -q '^curl' "$STUB_LOG"
}

@test "new-app: duplicate id, bad id and bad method are refused with a plain message" {
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -1 "$REPO_ROOT/dev/new-app" < <(printf '%s\n' widget)
  [[ "$output" == *"already"* ]]
  run -1 "$REPO_ROOT/dev/new-app" < <(printf '%s\n' 'Bad Id')
  [[ "$output" == *"lowercase"* ]]
  cmp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
}

@test "new-app: values that could run code in apps.sh are refused" {
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -1 "$REPO_ROOT/dev/new-app" < <(printf '%s\n' gadget 'Gadg$(touch /tmp/x)et')
  [[ "$output" == *"not allowed"* ]]
  cmp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
}

# ---------------------------------------------------------------- check-links

@test "check-links: passes when every address answers and every checksum matches" {
  serve_upstream
  run -0 "$REPO_ROOT/dev/check-links"
  [[ "$output" == *"widget"* ]]
}

@test "check-links: a vanished download is listed by id and the exit is non-zero" {
  serve_upstream
  rm "$FAKE_WEB/github.com_acme_widget_releases_download_v2.3.1_widget_2.3.1_amd64.deb"
  run -1 "$REPO_ROOT/dev/check-links"
  [[ "$output" == *"widget"*"FAIL"* || "$output" == *"FAIL"*"widget"* ]]
}

@test "check-links: a changed file (checksum mismatch) is reported" {
  serve_upstream
  web_put "https://github.com/acme/widget/releases/download/v2.3.1/widget_2.3.1_amd64.deb" 'tampered'
  run -1 "$REPO_ROOT/dev/check-links"
  [[ "$output" == *"widget"* ]]
  [[ "$output" == *"checksum"* ]]
}

@test "check-links: --quick only checks the address, not the checksum" {
  serve_upstream
  web_put "https://github.com/acme/widget/releases/download/v2.3.1/widget_2.3.1_amd64.deb" 'tampered'
  run -0 "$REPO_ROOT/dev/check-links" --quick
}

@test "check-links: catalog lint problems fail the check" {
  serve_upstream
  printf 'app broken name="Broken"\n' >> "$XX_CATALOG"
  run -1 "$REPO_ROOT/dev/check-links" --quick
  [[ "$output" == *"broken"* ]]
}

@test "check-links: on the real catalog the Easy Install list in README.md is current" {
  run -0 env -u XX_CATALOG -u XX_README "$REPO_ROOT/dev/gen-readme-easy" --check
}

# ---------------------------------------------------------------- gen-readme-easy

@test "gen-readme-easy: --write fills the marked block and --check then agrees" {
  printf 'intro\n<!-- easy-install:start -->\nold stuff\n<!-- easy-install:end -->\noutro\n' > "$BATS_TEST_TMPDIR/README.md"
  export XX_README="$BATS_TEST_TMPDIR/README.md"
  run -1 "$REPO_ROOT/dev/gen-readme-easy" --check
  run -0 "$REPO_ROOT/dev/gen-readme-easy" --write
  grep -q 'Widget' "$XX_README"
  run -1 grep -q 'Tarthing' "$XX_README"
  grep -q '^intro$' "$XX_README"
  grep -q '^outro$' "$XX_README"
  run -0 "$REPO_ROOT/dev/gen-readme-easy" --check
}

@test "gen-readme-easy: the command table lists every cmd/*.sh and add-on command with its summary" {
  grep -q '^<!-- commands:start -->$' "$REPO_ROOT/README.md"
  local f name
  for f in "$REPO_ROOT"/cmd/*.sh "$REPO_ROOT"/addons/*/cmd/*.sh; do [ -f "$f" ] || continue;
    name="$(basename "$f" .sh)"
    grep -q "^| \`rngr $name\` | " "$REPO_ROOT/README.md"
  done
}

# ---------------------------------------------------------------- links workflow

@test "links.yml: weekly + manual, minimal permissions, ubuntu-24.04, actions pinned by commit SHA" {
  wf="$REPO_ROOT/.github/workflows/links.yml"
  grep -q 'cron:' "$wf"
  grep -q 'workflow_dispatch' "$wf"
  grep -q 'runs-on: ubuntu-24.04' "$wf"
  grep -q 'issues: write' "$wf"
  grep -q 'contents: read' "$wf"
  grep -q 'dev/check-links' "$wf"
  # every `uses:` is owner/repo@<40 hex>
  grep -qE 'uses:' "$wf"
  run -1 bash -c "grep -E 'uses:' '$wf' | grep -vE '@[0-9a-f]{40}\\s*\$'"
}

# ---------------------------------------------------------------- fix round 1

@test "new-app: unquoted fields are validated strictly (pkg, bin, fingerprint, deps)" {
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -1 "$REPO_ROOT/dev/new-app" < <(printf '%s\n' hamthing HamThing utilities none no apt "Helps." https://example.org 'a;id' '' '' '')
  [[ "$output" == *"pkg"* ]]
  run -1 "$REPO_ROOT/dev/new-app" < <(printf '%s\n' hamthing HamThing utilities none no apt "Helps." https://example.org hamthing 'x;id' '' '')
  [[ "$output" == *"bin"* ]]
  run -1 "$REPO_ROOT/dev/new-app" < <(printf '%s\n' hamthing HamThing utilities none no apt "Helps." https://example.org hamthing hamthing 'ok;id' '')
  [[ "$output" == *"deps"* ]]
  run -1 "$REPO_ROOT/dev/new-app" < <(printf '%s\n' repo Repo security none no apt-repo "Helps." https://example.org repo https://example.org/key.asc 'ZZ' 'Types: deb' '' '' '')
  [[ "$output" == *"key_fpr"* ]]
  cmp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
}

@test "new-app: bookmark url with a quote or \$( and sources with a trailing backslash are refused" {
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  run -1 "$REPO_ROOT/dev/new-app" < <(printf '%s\n' bm Bm email none no bookmark "Link." https://example.org 'https://x.org/"; id; "' '' '')
  [[ "$output" == *"not allowed"* ]]
  run -1 "$REPO_ROOT/dev/new-app" < <(printf '%s\n' bm Bm email none no bookmark "Link." https://example.org 'https://x.org/$(id)' '' '')
  [[ "$output" == *"not allowed"* ]]
  run -1 "$REPO_ROOT/dev/new-app" < <(printf '%s\n' repo Repo security none no apt-repo "Helps." https://example.org repo https://example.org/key.asc 0123456789ABCDEF0123456789ABCDEF01234567 'Types: deb\' '' '' '')
  [[ "$output" == *"backslash"* ]]
  cmp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
}

@test "bump: a write-back that fails exits non-zero, leaves apps.sh alone and prints no success line" {
  serve_upstream
  cp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
  chmod a-w "$BATS_TEST_TMPDIR"
  run -1 "$REPO_ROOT/dev/bump" widget
  chmod u+w "$BATS_TEST_TMPDIR"
  [[ "$output" != *"widget: 2.3.1 -> 2.3.2"* ]]
  [[ "$output" == *"apps.sh was not changed"* || "$output" == *"left as it was"* ]]
  cmp "$XX_CATALOG" "$BATS_TEST_TMPDIR/before.sh"
}

@test "bump: a repository with only pre-releases is skipped, not an error" {
  serve_upstream
  rm "$FAKE_WEB/api.github.com_repos_acme_widget_releases_latest"
  web_put "https://api.github.com/repos/acme/widget" '{"name":"widget"}'
  run -0 "$REPO_ROOT/dev/bump" --all -v
  [[ "$output" == *"no stable release"* ]]
}

# ---------------------------------------------------------------- ci workflow (final review, part B)

@test "minor9: ci.yml: read-only token, one run per ref, checkout pinned by SHA, manual-only integration" {
  wf="$REPO_ROOT/.github/workflows/ci.yml"
  grep -qE '^permissions:' "$wf"
  grep -qE '^  contents: read' "$wf"
  grep -qE '^concurrency:' "$wf"
  grep -q 'workflow_dispatch' "$wf"
  run -1 bash -c "grep -E 'uses:' '$wf' | grep -vE '@[0-9a-f]{40}\\s*\$'"
  grep -q 'tests/run.sh integration' "$wf"
  grep -q "if: github.event_name == 'workflow_dispatch'" "$wf"
}

@test "minor13: tests/run.sh, CONTRIBUTING and dev/lock-requirements use real names and commands" {
  run -1 grep -n 'xx-' "$REPO_ROOT/CONTRIBUTING.md" "$REPO_ROOT/tests/run.sh"
  run -1 grep -n 'tests/run.sh lock' "$REPO_ROOT/dev/lock-requirements"
}

@test "minor12: install.sh header shows the same curl | bash command as the README" {
  grep -q '^#   curl -fsSL https://raw.githubusercontent.com/sawyers-app/ranger/main/install.sh | bash$' "$REPO_ROOT/install.sh"
}
