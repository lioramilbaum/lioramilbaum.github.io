#!/usr/bin/env bash
# Tests the homepage's LinkedIn followers line (AGENTS.md rule 3) against _data/linkedin.yml variants.
# Each case builds a copy of this checkout with its own data, then runs check-site.sh on the result:
# valid data shows the line and passes, invalid data hides it and fails naming the missing line.
# Also tests build-site.sh's directory argument, its default directory and its image tag against a docker stub.
# Needs Docker and no network (build-site.sh); CI runs it in check-site.yml.
#
# Usage: scripts/test-site.sh
set -euo pipefail

root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT

mkdir "$tmp/copy"
tar -C "$root" --exclude=./.git --exclude=./_site --exclude=./_snapshots -cf - . | tar -C "$tmp/copy" -xf -

failures=0
pass() { echo "PASS $1"; }
fail_case() { echo "FAIL $1: $2"; failures=$((failures + 1)); }

# case_run NAME DATA WANT TEXT [nonl]: DATA is the file's content (empty deletes the file). WANT is
# "shown" (the check passes and the page says TEXT) or "hidden" (the check fails naming the missing line).
# A fifth argument "nonl" writes DATA without a trailing newline.
case_run() {
  local name=$1 data=$2 want=$3 text=$4 ending=${5:-}
  local dir="$tmp/copy" page out code=0
  page="$dir/_site/index.html"
  rm -f "$dir/_data/linkedin.yml"
  if [[ -n "$data" && "$ending" == nonl ]]; then
    printf '%s' "$data" > "$dir/_data/linkedin.yml"
  elif [[ -n "$data" ]]; then
    printf '%s\n' "$data" > "$dir/_data/linkedin.yml"
  fi
  if ! "$root/scripts/build-site.sh" "$dir" > "$tmp/build.log" 2>&1; then
    fail_case "$name" "build failed"
    tail -n 20 "$tmp/build.log"
    return
  fi
  out=$(env -u GITHUB_ACTIONS bash "$root/scripts/check-site.sh" "$dir/_site" 2>&1) || code=$?
  if [[ "$want" == shown ]]; then
    (( code == 0 )) || { fail_case "$name" "check-site.sh exited $code: $out"; return; }
    grep -Fq "$text" "$page" || { fail_case "$name" "homepage lacks '$text'"; return; }
    pass "$name"
  else
    (( code == 1 )) || { fail_case "$name" "check-site.sh exited $code, not 1: $out"; return; }
    [[ "$out" == *"error: LinkedIn followers line missing from the homepage"* ]] \
      || { fail_case "$name" "check-site.sh did not name the missing line: $out"; return; }
    if grep -Fq 'LinkedIn followers' "$page" || grep -Fq 'class="followers"' "$page"; then
      fail_case "$name" "homepage still shows the followers line"
      return
    fi
    pass "$name"
  fi
}

case_run "valid data shows the line with grouping" \
  $'followers: 1234567\nas_of: 2026-01-05' shown '1,234,567 LinkedIn followers · as of Jan 5, 2026'
case_run "1000 groups to 1,000" $'followers: 1000\nas_of: 2026-11-16' shown '1,000 LinkedIn followers'
case_run "quoted digits are accepted" $'followers: "29572"\nas_of: 2026-11-16' shown '29,572 LinkedIn followers · as of Nov 16, 2026'
case_run "no data file hides the line" '' hidden ''
case_run "no followers key hides the line" $'as_of: 2026-11-16' hidden ''
case_run "zero followers hides the line" $'followers: 0\nas_of: 2026-11-16' hidden ''
case_run "comma string hides the line" $'followers: "1,234"\nas_of: 2026-11-16' hidden ''
case_run "fractional followers hides the line" $'followers: 12.5\nas_of: 2026-11-16' hidden ''
case_run "no as_of hides the line" $'followers: 29572' hidden ''
case_run "unparseable as_of hides the line" $'followers: 29572\nas_of: soon' hidden ''
case_run "negative followers hides the line" $'followers: -5\nas_of: 2026-11-16' hidden ''
case_run "followers with a suffix hides the line" $'followers: 12abc\nas_of: 2026-11-16' hidden ''
case_run "boolean followers hides the line" $'followers: true\nas_of: 2026-11-16' hidden ''
case_run "empty as_of hides the line" $'followers: 29572\nas_of: ""' hidden ''
case_run "impossible as_of date hides the line" $'followers: 29572\nas_of: 2026-13-45' hidden ''

case_run "octal followers hides the line" $'followers: 012\nas_of: 2026-11-16' hidden ''
case_run "hex followers hides the line" $'followers: 0x1A\nas_of: 2026-11-16' hidden ''
case_run "plus-signed followers hides the line" $'followers: +5\nas_of: 2026-11-16' hidden ''
case_run "underscored followers hides the line" $'followers: 1_000\nas_of: 2026-11-16' hidden ''
case_run "single-quoted digits are accepted" $'followers: \'29572\'\nas_of: 2026-11-16' shown '29,572 LinkedIn followers'
case_run "CRLF line endings show the line" $'followers: 29572\r\nas_of: 2026-11-16\r' shown '29,572 LinkedIn followers'
case_run "duplicate followers key hides the line" $'followers: 5\nfollowers: 5\nas_of: 2026-11-16' hidden ''
case_run "commented followers line hides the line" $'followers: 29572 # note\nas_of: 2026-11-16' hidden ''
case_run "other keys starting with followers are ignored" $'followers_x: 5\nfollowers: 29572\nas_of: 2026-11-16' shown '29,572 LinkedIn followers · as of Nov 16, 2026'
# Both keys indented: valid YAML (the root mapping sits at column 2), but the raw line is not "followers:" at column 0.
case_run "indented followers line hides the line" $'  followers: 29572\n  as_of: 2026-11-16' hidden ''
case_run "no trailing newline shows the line" $'followers: 29572\nas_of: 2026-11-16' shown '29,572 LinkedIn followers · as of Nov 16, 2026' nonl

# build-site.sh's directory argument, its default and its image tag, against a docker stub: "docker info"
# succeeds, and "docker run" records its arguments, one per line, in $DOCKER_ARGV.
mkdir -p "$tmp/bin" "$tmp/other/.github/workflows"
cat > "$tmp/bin/docker" <<'STUB'
#!/usr/bin/env bash
[[ "$1" == run ]] || exit 0
printf '%s\n' "$@" > "$DOCKER_ARGV"
STUB
chmod +x "$tmp/bin/docker"
sed 's|@[0-9a-f]\{40\} # v[0-9][0-9.]*|@0000000000000000000000000000000000000000 # v9.9.9|' \
  "$root/.github/workflows/check-site.yml" > "$tmp/other/.github/workflows/check-site.yml"
grep -q 'jekyll-build-pages@0\{40\} # v9\.9\.9' "$tmp/other/.github/workflows/check-site.yml" \
  || { echo "error: the build-site.sh fixture has no v9.9.9 image tag" >&2; exit 1; }

# build_case NAME WANT_DIR [SITE_DIR]: the copy's build-site.sh, run from another directory, mounts WANT_DIR
# and uses the image tag of its own checkout.
build_case() {
  local name=$1 want out code=0 argv="$tmp/docker.argv"
  want=$(cd "$2" && pwd)
  shift 2
  rm -f "$argv"
  out=$(cd "$tmp" && DOCKER_ARGV="$argv" PATH="$tmp/bin:$PATH" "$tmp/copy/scripts/build-site.sh" "$@" 2>&1) || code=$?
  (( code == 0 )) || { fail_case "$name" "build-site.sh exited $code: $out"; return; }
  [[ -f "$argv" ]] || { fail_case "$name" "build-site.sh never called docker run"; return; }
  grep -Fxq -- "$want:/github/workspace" "$argv" \
    || { fail_case "$name" "docker run does not mount $want: $(tr '\n' ' ' < "$argv")"; return; }
  if ! grep -Eq '^ghcr\.io/actions/jekyll-build-pages:v[0-9]' "$argv" || grep -Fq 'v9.9.9' "$argv"; then
    fail_case "$name" "the image tag is not from the script's own checkout: $(tail -n 1 "$argv")"
    return
  fi
  pass "$name"
}

build_case "build-site.sh with no argument builds its own checkout" "$tmp/copy"
build_case "build-site.sh with an argument builds that directory, with its own checkout's image" "$tmp/other" "$tmp/other"

if (( failures > 0 )); then
  echo "$failures case(s) failed"
  exit 1
fi
echo "All site cases passed"
