#!/usr/bin/env bash
# Tests for check-delivery.sh (AGENTS.md rule 6), qodo-status.sh and qodo-gate.sh (AGENTS.md rule 9).
# Offline by default: no Docker and no network. Each case builds a throwaway git repo with the real
# scripts and template. gh, date and nap are stubs on PATH; gh serves fixture JSON and applies --jq
# with jq. "--snapshot" runs the one Docker test instead: snapshot-site.sh must reject a page that
# the browser sees as 404. It needs Docker and no network.
# Prints one line per case and exits 1 if any case fails. Set AWK to test another
# awk (default: awk).
set -euo pipefail
unset GITHUB_ACTIONS
# The clock is fixed: the window is open on this date, and the cases set NOW themselves.
export NOW=2026-11-06T12:00:00Z

mode=offline
case "${1:-}" in
  --snapshot) mode=snapshot ;;
  "") ;;
  *) echo "usage: scripts/test-delivery.sh [--snapshot]" >&2; exit 1 ;;
esac

awk_bin=${AWK:-awk}
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/test-delivery.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
failures=0
doc_name=deliveries/2026-11-05-demo-change.md
stem=2026-11-05-demo-change

# report NAME STATUS [DETAIL]: STATUS 0 is a pass.
report() {
  if [ "$2" -eq 0 ]; then
    echo "ok   $1"
  else
    echo "FAIL $1"
    [ -z "${3:-}" ] || echo "     $3"
    failures=$((failures + 1))
  fi
}

# png_width FILE: the IHDR width. BSD od prints a trailing blank line, so only
# the first non-empty line is read.
# shellcheck disable=SC2016 # awk program, not the shell
png_width() { od -An -tu1 -j16 -N4 "$1" | "$awk_bin" 'NF { print $1 * 16777216 + $2 * 65536 + $3 * 256 + $4; exit }'; }

if [ "$mode" = snapshot ]; then
  command -v docker >/dev/null 2>&1 || { echo "error: docker is needed for --snapshot" >&2; exit 1; }
  # A page that exists, and a path that does not: the browser sees a 404 for it.
  mkdir -p "$tmp/site"
  printf '<html><h1>Snapshot page</h1></html>\n' > "$tmp/site/index.html"
  port=$(python3 -c 'import socket; s = socket.socket(); s.bind(("", 0)); print(s.getsockname()[1]); s.close()')
  # All interfaces: on native Linux, host-gateway is the Docker bridge, not 127.0.0.1.
  python3 -m http.server "$port" --bind 0.0.0.0 --directory "$tmp/site" >"$tmp/http.log" 2>&1 &
  server_pid=$!
  trap 'kill "$server_pid" 2>/dev/null || true; rm -rf "$tmp"' EXIT
  ready=0
  for _ in $(seq 1 10); do
    if curl -fsS -o /dev/null "http://127.0.0.1:$port/" 2>/dev/null; then ready=1; break; fi
    sleep 1
  done
  [ "$ready" -eq 1 ] || { echo "error: the fixture server did not answer on port $port (see $tmp/http.log)" >&2; exit 1; }
  if bash "$root/scripts/snapshot-site.sh" "http://host.docker.internal:$port" "$tmp/shot-ok" >"$tmp/shot-ok.log" 2>&1 \
    && [ -s "$tmp/shot-ok/desktop.png" ] && [ "$(png_width "$tmp/shot-ok/desktop.png")" -eq 1280 ]; then
    report "snapshot: a 200 page writes desktop.png at 1280 px" 0
  else
    report "snapshot: a 200 page writes desktop.png at 1280 px" 1 "$(cat "$tmp/shot-ok.log")"
  fi
  if bash "$root/scripts/snapshot-site.sh" "http://host.docker.internal:$port/nope" "$tmp/shot-404" >"$tmp/shot-404.log" 2>&1; then
    report "snapshot: a page the browser sees as 404 fails with no PNG" 1 "snapshot succeeded"
  elif [ -e "$tmp/shot-404/desktop.png" ]; then
    report "snapshot: a page the browser sees as 404 fails with no PNG" 1 "a PNG was left behind"
  elif ! grep -qF 'returned HTTP 404 to the browser' "$tmp/shot-404.log"; then
    report "snapshot: a page the browser sees as 404 fails with no PNG" 1 "failed for another reason: $(cat "$tmp/shot-404.log")"
  else
    report "snapshot: a page the browser sees as 404 fails with no PNG" 0
  fi
  if [ "$failures" -ne 0 ]; then exit 1; fi
  echo "snapshot tests passed (docker)"
  exit 0
fi

command -v jq >/dev/null 2>&1 || { echo "error: jq is needed by the gh stub" >&2; exit 1; }
awk_version=$({ "$awk_bin" --version </dev/null 2>/dev/null || "$awk_bin" -W version </dev/null 2>/dev/null; } | head -n 1) || true
echo "awk: $awk_bin ${awk_version:-unknown}"
bin="$tmp/bin"
mkdir -p "$bin"

# Stubs -----------------------------------------------------------------------

cat > "$bin/gh" <<'STUB'
#!/usr/bin/env bash
# Stub gh: serves $GH_FIXTURES files and applies --jq with jq. It logs every call's
# argv, and the token it was given (gh-token.log: the first word is GH_TOKEN). A -F value
# with "@" is what gh would read from a file: it is recorded as a violation and the call
# fails. A --body-file is kept as body-<command>-<subcommand>.md.
set -euo pipefail
prev=""
for arg in "$@"; do
  if [ "$prev" = -F ]; then
    case "$arg" in
      *=@*|@*) echo "$*" >> "$GH_FIXTURES/gh-violations.log"; exit 3 ;;
    esac
  fi
  prev=$arg
done
echo "$*" >> "$GH_FIXTURES/gh-calls.log"
# One line per call: a GraphQL query has newlines, so its argv is joined before it is logged.
echo "${GH_TOKEN:-none} $(printf '%s ' "$@" | tr '\n' ' ')" >> "$GH_FIXTURES/gh-token.log"
prev=""
for arg in "$@"; do
  if [ "$prev" = --body-file ]; then cp "$arg" "$GH_FIXTURES/body-$1-$2.md"; fi
  prev=$arg
done
# A file named gh-fail-<command>-<subcommand> makes that call fail (qodo-status cases).
if [ -e "$GH_FIXTURES/gh-fail-$1-$2" ]; then echo "gh: simulated failure" >&2; exit 1; fi
# gh-fail-add-assignee makes the --add-assignee edit fail (the delivery run cases).
if [ "$1 $2" = "pr edit" ] && [ -e "$GH_FIXTURES/gh-fail-add-assignee" ]; then
  case " $* " in *" --add-assignee "*) echo "gh: simulated failure" >&2; exit 1 ;; esac
fi
case "$1 $2" in
  "pr view")
    if [ -e "$GH_FIXTURES/pr-${3:-x}.fail" ]; then echo "gh: simulated failure" >&2; exit 1; fi
    fixture=$GH_FIXTURES/pr.json
    if [ -e "$GH_FIXTURES/pr-${3:-x}.json" ]; then fixture=$GH_FIXTURES/pr-$3.json; fi
    # pr-N-view-K.json answers the K-th view of PR N (a re-read that sees the head from before a push).
    c=$(cat "$GH_FIXTURES/pr-${3:-x}-calls" 2>/dev/null || echo 0)
    c=$((c + 1))
    echo "$c" > "$GH_FIXTURES/pr-${3:-x}-calls"
    # pr-N-view-K.fail makes only the K-th view fail (the delivery run's second read of a reused body).
    if [ -e "$GH_FIXTURES/pr-${3:-x}-view-$c.fail" ]; then echo "gh: simulated failure" >&2; exit 1; fi
    if [ -e "$GH_FIXTURES/pr-${3:-x}-view-$c.json" ]; then fixture=$GH_FIXTURES/pr-$3-view-$c.json; fi ;;
  "pr list") fixture=$GH_FIXTURES/prlist.json ;;
  "pr create") fixture=$GH_FIXTURES/pr-create-out.txt ;;
  "pr edit") fixture=/dev/null ;;
  "run list") fixture=$GH_FIXTURES/runs.json ;;
  "run view") fixture=$GH_FIXTURES/run-$3.json ;;
  "api repos/"*"/commits/"*"/pulls")
    # The lookup's n-th call reads pulls-n.json when the case has one, else pulls.json.
    if [ -e "$GH_FIXTURES/gh-fail-commit-pulls" ]; then echo "gh: simulated failure" >&2; exit 1; fi
    n=$(cat "$GH_FIXTURES/pulls-calls" 2>/dev/null || echo 0)
    n=$((n + 1))
    echo "$n" > "$GH_FIXTURES/pulls-calls"
    fixture=$GH_FIXTURES/pulls-$n.json
    [ -e "$fixture" ] || fixture=$GH_FIXTURES/pulls.json ;;
  "api repos/"*"/pulls/"*"/files")
    # The PR's changed files (the qodo-gate cases): pr-files.json, a list of {filename, previous_filename};
    # pr-files.fail makes the call fail.
    if [ -e "$GH_FIXTURES/pr-files.fail" ]; then echo "gh: simulated failure" >&2; exit 1; fi
    fixture=$GH_FIXTURES/pr-files.json ;;
  "api repos/"*"/pulls/"*)
    if [ -e "$GH_FIXTURES/gh-fail-pulls" ]; then echo "gh: simulated failure" >&2; exit 1; fi
    # pull-N.json is PR N's pulls read; pull-N.404 and pull-N.500 make it fail (a missing PR, another error).
    num=${2##*/}
    if [ -e "$GH_FIXTURES/pull-$num.404" ]; then echo "gh: Not Found (HTTP 404)" >&2; exit 1; fi
    if [ -e "$GH_FIXTURES/pull-$num.500" ]; then echo "gh: HTTP 500" >&2; exit 1; fi
    fixture=$GH_FIXTURES/pull.json
    if [ -e "$GH_FIXTURES/pull-$num.json" ]; then fixture=$GH_FIXTURES/pull-$num.json; fi
    # pull-N-read-K.json (or pull-N-read-K.fail) answers the K-th pulls read of PR N in the case (the
    # qodo-gate skipped cases: the changed-file count is read 2nd, the head again 3rd).
    k=$(cat "$GH_FIXTURES/pull-$num-calls" 2>/dev/null || echo 0)
    k=$((k + 1))
    echo "$k" > "$GH_FIXTURES/pull-$num-calls"
    if [ -e "$GH_FIXTURES/pull-$num-read-$k.fail" ]; then echo "gh: simulated failure" >&2; exit 1; fi
    if [ -e "$GH_FIXTURES/pull-$num-read-$k.json" ]; then fixture=$GH_FIXTURES/pull-$num-read-$k.json; fi ;;
  "api repos/"*"/statuses/"*)
    if [ -e "$GH_FIXTURES/gh-fail-status" ]; then echo "gh: simulated failure" >&2; exit 1; fi
    fixture=$GH_FIXTURES/status-reply.json ;;
  "api graphql")
    query=""; id=""; after=""
    for arg in "$@"; do
      case "$arg" in
        query=*) query=$arg ;;
        id=*) id=${arg#id=} ;;
        after=*) after=${arg#after=} ;;
      esac
    done
    case "$query" in
      *comments\(*)
        # on-comments-read, when a case set it, runs at each comments read (a hook: the doc merging during the wait).
        if [ -x "$GH_FIXTURES/on-comments-read" ]; then "$GH_FIXTURES/on-comments-read"; fi
        # comments-poll-K.json answers the K-th comments read of the run (a Qodo review that settles later).
        k=$(cat "$GH_FIXTURES/comments-calls" 2>/dev/null || echo 0)
        k=$((k + 1))
        echo "$k" > "$GH_FIXTURES/comments-calls"
        fixture=$GH_FIXTURES/comments-poll-$k.json
        [ -e "$fixture" ] || fixture=$GH_FIXTURES/comments-${after:-null}.json ;;
      *userContentEdits*) fixture=$GH_FIXTURES/edits-$id-${after:-first}.json ;;
      *pullRequests\(*)
        # merged-prs.json is the recently merged PRs (delivery run); merged-prs.fail makes the list fail.
        if [ -e "$GH_FIXTURES/merged-prs.fail" ]; then echo "gh: simulated failure" >&2; exit 1; fi
        fixture=$GH_FIXTURES/merged-prs.json ;;
      *) echo "gh stub: unsupported query" >&2; exit 2 ;;
    esac
    ;;
  *) echo "gh stub: unsupported call: $*" >&2; exit 2 ;;
esac
# A fixture with @HEAD@ names this clone's HEAD (the PR's head as the run left it).
if grep -q '@HEAD@' "$fixture" 2>/dev/null; then
  sed "s/@HEAD@/$(git rev-parse HEAD)/" "$fixture" > "$GH_FIXTURES/resolved.json"
  fixture=$GH_FIXTURES/resolved.json
fi
jq_expr=""
prev=""
for arg in "$@"; do
  if [ "$prev" = --jq ]; then jq_expr=$arg; fi
  prev=$arg
done
if [ -n "$jq_expr" ]; then jq -r "$jq_expr" "$fixture"; else cat "$fixture"; fi
STUB

# date: the gate cases' clock. A case that sets $GH_FIXTURES/clock gets that time; any other call
# gets the real date. nap: the gate's wait (QODO_GATE_SLEEP): it logs the wait and, if the case set
# $GH_FIXTURES/clock-next, moves the clock there.
cat > "$bin/date" <<'STUB'
#!/usr/bin/env bash
if [ -n "${GH_FIXTURES:-}" ] && [ -e "$GH_FIXTURES/clock" ]; then cat "$GH_FIXTURES/clock"; else exec /bin/date "$@"; fi
STUB
cat > "$bin/nap" <<'STUB'
#!/usr/bin/env bash
echo "$*" >> "$GH_FIXTURES/naps.log"
if [ -e "$GH_FIXTURES/clock-next" ]; then cp "$GH_FIXTURES/clock-next" "$GH_FIXTURES/clock"; fi
STUB
chmod +x "$bin/gh" "$bin/date" "$bin/nap"

# Helpers ---------------------------------------------------------------------

# new_case NAME: a repo with check-delivery.sh, qodo-review.awk and the doc template, a base
# homepage, and a fixture directory (outside the repo) for the gh stub.
new_case() {
  CASE="$tmp/$1"
  FX="$tmp/$1-fx"
  mkdir -p "$CASE/scripts" "$CASE/deliveries" "$CASE/site-src/assets/images" "$FX"
  cp "$root/scripts/check-delivery.sh" "$root/scripts/qodo-review.awk" "$CASE/scripts/"
  cp "$root/deliveries/TEMPLATE.md" "$CASE/deliveries/TEMPLATE.md"
  printf '<html><h1>Base homepage</h1><img src="/assets/images/profile.jpg"><link rel="icon" href="/favicon.ico"></html>\n' \
    > "$CASE/site-src/index.html"
  printf 'profile-v1' > "$CASE/site-src/assets/images/profile.jpg"
  printf 'icon-v1' > "$CASE/site-src/favicon.ico"
  git -C "$CASE" init -q
  commit_all base
  BASE=$(git -C "$CASE" rev-parse HEAD)
}

commit_all() {  # commit_all MESSAGE
  git -C "$CASE" add -A
  git -C "$CASE" -c user.name=test -c user.email=t@example.invalid commit -q --allow-empty -m "$1"
}

head_sha() { git -C "$CASE" rev-parse HEAD; }

# drop_from_clone CASE: expires the reflogs and prunes unreachable objects, so a commit that no
# branch reaches is gone from the clone (as a commit a PR force-pushed over is).
drop_from_clone() {
  git -C "$1" reflog expire --expire=now --all
  git -C "$1" gc -q --prune=now
}

body_plain() {
  cat <<'BODY'
## Why

A plain PR.

## How

Plainly.

## What

Nothing much.

## Assistance and third-party material

None.

## Limitations

None known.
BODY
}

# fx_pr HEAD_SHA BODY_FILE: the PR as gh would report it, merged (PR_STATE overrides).
# mergedAt is 2026-11-06 unless PR_MERGED_AT is set (empty gives null): after every fixture run.
fx_pr() {
  jq -n --arg head "$1" --arg base "$BASE" --arg state "${PR_STATE:-MERGED}" --rawfile body "$2" \
    --arg merged "${PR_MERGED_AT-2026-11-06T00:00:00Z}" '{
    state: $state,
    baseRefName: "main",
    title: "Demo change",
    createdAt: "2026-11-05T09:00:00Z",
    mergedAt: (if $merged == "" then null else $merged end),
    headRefName: "feat/demo-change",
    headRefOid: $head,
    baseRefOid: $base,
    url: "https://github.com/lioramilbaum/lioramilbaum.github.io/pull/24",
    body: $body
  }' > "$FX/pr.json"
}

# fx_runs [ID SHA BUILD DELIVERY-DOC]...: Check site runs on the branch, each with
# the conclusions of its build and delivery-doc jobs (and the job file gh run view reads).
fx_runs() {
  local runs='[]' id sha build delivery at
  while [ $# -ge 4 ]; do
    id=$1; sha=$2; build=$3; delivery=$4
    at=$(printf '2026-11-05T%02d:00:00Z' $(( id - 101 + 10 )))
    runs=$(jq -c --argjson id "$id" --arg sha "$sha" --arg at "$at" '. + [{
      databaseId: $id, headSha: $sha, status: "completed", createdAt: $at, event: "pull_request",
      url: ("https://github.com/lioramilbaum/lioramilbaum.github.io/actions/runs/" + ($id | tostring))
    }]' <<< "$runs")
    jq -n --arg b "$build" --arg d "$delivery" \
      '{jobs: [{name: "build", conclusion: $b}, {name: "delivery-doc", conclusion: $d}]}' > "$FX/run-$id.json"
    shift 4
  done
  printf '%s\n' "$runs" > "$FX/runs.json"
}

# review_body SHA SEVERITY SPEC...: a Qodo-style review body with one severity
# group. SPEC is "findings-uuid|title|kind".
review_body() {
  local sha=$1 sev=$2 n=0 spec u t k
  shift 2
  printf '<h3>Code Review by Qodo</h3>\n\n<details><summary><ins><strong>View %s (%s)</strong></ins></summary><br/>\n\n' "$sev" "$#"
  for spec in "$@"; do
    IFS='|' read -r u t k <<< "$spec"
    n=$((n + 1))
    printf '<details>\n<summary>  %s.  %s <code>%s</code> <code>⭐ New</code></summary>\n\n<br/>\n\n' "$n" "$t" "$k"
    printf '[Dismiss ↗](https://app.qodo.ai/findings/%s?action=dismiss&origin=git) | [View ↗](https://app.qodo.ai/findings/%s)\n\n</details>\n\n' "$u" "$u"
  done
  printf '</details>\n\n<!-- qodo-self-review-slot -->\n<!-- https://github.com/lioramilbaum/lioramilbaum.github.io/commit/%s -->\n' "$sha"
}

# review_clear SHA: a Qodo review with no open findings, in the layout of PR #34's final body.
review_clear() {
  printf '<h3>Code Review by Qodo</h3>\n\n<br/>\n\n'
  printf '<img src="https://img.shields.io/badge/High-634FD1?style=flat-square" height="20px" alt="Action required">\n\n_Nice, no open findings for this group_\n\n<br/>\n\n'
  printf '<img src="https://img.shields.io/badge/Medium-634FD1?style=flat-square" height="20px" alt="Remediation recommended">\n\n_Nice, no open findings for this group_\n\n<br/>\n\n'
  printf '<img src="https://img.shields.io/badge/Low-634FD1?style=flat-square" height="20px" alt="Informational">\n\n_Nice, no open findings for this group_\n\n<br/>\n\n'
  printf '<!-- qodo-self-review-slot -->\n<!-- https://github.com/lioramilbaum/lioramilbaum.github.io/commit/%s -->\n' "$1"
}

# review_great SHA: a Qodo review with no findings, in the "Great, no issues found!" layout
# (PR #35's body).
review_great() {
  printf '<h3>Code Review by Qodo</h3>\n<code>🐞 Bugs (0)</code>  <code>📘 Rule violations (0)</code>  <code>📎 Requirement gaps (0)</code>\n\n<br/>\n\n'
  printf '<h3>Great, no issues found!</h3>\nQodo reviewed your code and found no material issues that require review\n\n<br/>\n\n'
  printf '<!-- https://github.com/lioramilbaum/lioramilbaum.github.io/commit/%s -->\n' "$1"
}

# review_groups SHA HIGH MEDIUM LOW: a Qodo review with one badge group per severity, in PR #34's
# layout. Each state is nice (the clear line), open (no clear line, no finding) or finding (a block
# with no "<summary> N." line, so no parse reads it).
review_groups() {
  local sha=$1 sev state
  shift
  printf '<h3>Code Review by Qodo</h3>\n\n<br/>\n\n'
  for sev in High Medium Low; do
    state=$1
    shift
    printf '<img src="https://img.shields.io/badge/%s-634FD1?style=flat-square" height="20px" alt="Severity">\n\n' "$sev"
    case "$state" in
      nice) printf '_Nice, no open findings for this group_\n\n' ;;
      finding) printf '<details><summary>Unparsed finding</summary>\n\nA finding in markup this parse does not read.\n\n</details>\n\n' ;;
    esac
    printf '<br/>\n\n'
  done
  printf '<!-- qodo-self-review-slot -->\n<!-- https://github.com/lioramilbaum/lioramilbaum.github.io/commit/%s -->\n' "$sha"
}

# fx_qodo LATEST_BODY_FILE [EDIT_AT EDIT_BODY_FILE]...: Qodo's comment with its edit
# history (one page). Each edit's diff is the body as of that edit.
fx_qodo() {
  local latest=$1 edits='[]'
  shift
  while [ $# -ge 2 ]; do
    edits=$(jq -c --arg at "$1" --rawfile d "$2" '. + [{editedAt: $at, diff: $d}]' <<< "$edits")
    shift 2
  done
  jq -n --rawfile body "$latest" '{data: {repository: {pullRequest: {comments: {
    pageInfo: {hasNextPage: false, endCursor: null},
    nodes: [
      {id: "IC_qodo", url: "https://github.com/lioramilbaum/lioramilbaum.github.io/pull/24#issuecomment-IC_qodo",
        createdAt: "2026-11-05T15:50:27Z", lastEditedAt: null, author: {login: "qodo-code-review"}, body: $body},
      {id: "IC_human", createdAt: "2026-11-05T15:51:00Z", author: {login: "someone"}, body: "a human comment"}
    ]}}}}}' > "$FX/comments-null.json"
  jq -n --argjson edits "$edits" '{data: {node: {userContentEdits: {
    pageInfo: {hasNextPage: false, endCursor: null}, nodes: $edits}}}}' > "$FX/edits-IC_qodo-first.json"
}

fx_qodo_none() {
  jq -n '{data: {repository: {pullRequest: {comments: {
    pageInfo: {hasNextPage: false, endCursor: null},
    nodes: [{id: "IC_human", createdAt: "2026-11-05T15:51:00Z", author: {login: "someone"}, body: "a human comment"}]
  }}}}}' > "$FX/comments-null.json"
}

# fx_qodo_clear SHA: Qodo's latest review of SHA lists no open findings.
fx_qodo_clear() {
  review_clear "$1" > "$FX/review-clear.md"
  fx_qodo "$FX/review-clear.md"
}

# skipped_review_for HEAD OUT: PR 148's skipped review (test-fixtures/qodo-skipped-pr148.md), with
# its commit marker set to HEAD, as Qodo's comment for that head.
skipped_review_for() {
  sed "s/e950c4e13abfa7cde39dd3f18f195a8fcc253b95/$1/" "$root/scripts/test-fixtures/qodo-skipped-pr148.md" > "$2"
}

# fx_qodo_pair BODY_A AT_A BODY_B AT_B: two Qodo comments on one page, A listed first (ids
# IC_a and IC_b), each created at its AT and never edited.
fx_qodo_pair() {
  jq -n --rawfile a "$1" --arg ta "$2" --rawfile b "$3" --arg tb "$4" '{data: {repository: {pullRequest: {comments: {
    pageInfo: {hasNextPage: false, endCursor: null},
    nodes: [
      {id: "IC_a", url: "https://github.com/lioramilbaum/lioramilbaum.github.io/pull/24#issuecomment-IC_a",
        createdAt: $ta, lastEditedAt: null, author: {login: "qodo-code-review"}, body: $a},
      {id: "IC_b", url: "https://github.com/lioramilbaum/lioramilbaum.github.io/pull/24#issuecomment-IC_b",
        createdAt: $tb, lastEditedAt: null, author: {login: "qodo-code-review"}, body: $b}
    ]}}}}}' > "$FX/comments-null.json"
}

# fx_qodo_edited_at AT: the fixture's Qodo comment was last edited at AT (lastEditedAt).
fx_qodo_edited_at() {
  jq --arg at "$1" '(.data.repository.pullRequest.comments.nodes[] | select(.id == "IC_qodo") | .lastEditedAt) = $at' \
    "$FX/comments-null.json" > "$FX/comments-edited.json"
  mv "$FX/comments-edited.json" "$FX/comments-null.json"
}

# pr_case NAME CHANGE BODY: a PR with one commit, CI run 101 passing on it, and no
# Qodo review. CHANGE is home (the homepage changes), other (a file off the homepage),
# photo (only profile.jpg's bytes change) or broken (the homepage loads a missing file).
# BODY is full or plain.
pr_case() {
  new_case "$1"
  case "$2" in
    home)
      printf '<html><h1>New homepage</h1><img src="/assets/images/profile.jpg"><link rel="icon" href="/favicon.ico"></html>\n' \
        > "$CASE/site-src/index.html"
      commit_all "change the homepage" ;;
    other)
      printf 'notes\n' > "$CASE/notes.txt"
      commit_all "a change that is not on the homepage" ;;
    photo)
      printf 'profile-v2' > "$CASE/site-src/assets/images/profile.jpg"
      commit_all "a new profile photo" ;;
    broken)
      printf '<img src="/missing.png">\n' > "$CASE/site-src/index.html"
      commit_all "a homepage that loads a missing file" ;;
  esac
  "body_$3" > "$FX/body.md"
  fx_pr "$(head_sha)" "$FX/body.md"
  fx_runs 101 "$(head_sha)" success success
  fx_qodo_none
}

# check CASE [NOW] [GITHUB_ACTIONS]: runs check-delivery.sh in CASE as CI runs it on a PR:
# HEAD is the PR and HEAD^1 its base. CHECK_BASE, if set, is passed as BASE_SHA. Sets
# CHECK_RC to its status.
check() {
  CHECK_RC=0
  (cd "$1" && unset BASE_SHA && if [ -n "${CHECK_BASE:-}" ]; then export BASE_SHA=$CHECK_BASE; fi \
    && NOW="${2:-$NOW}" GITHUB_ACTIONS="${3:-}" bash scripts/check-delivery.sh) > "$FX/check.log" 2>&1 || CHECK_RC=$?
  return 0
}

# win CASE NOW: runs check-delivery.sh --window at NOW. Sets WIN_RC.
win() {
  WIN_RC=0
  (cd "$1" && NOW="$2" bash scripts/check-delivery.sh --window) > /dev/null 2>&1 || WIN_RC=$?
  return 0
}

# qs_setup: copies qodo-status.sh into the case. If the script is missing, the copy fails
# quietly and the case fails when it runs the script.
qs_setup() { cp "$root/scripts/qodo-status.sh" "$CASE/scripts/" 2>/dev/null || true; }

# qstat CASE NOW [ARGS]: runs scripts/qodo-status.sh in CASE with the stubs, the clock at
# NOW. Sets QSTAT_RC; stdout goes to $FX/qs.out and stderr to $FX/qs.err.
qstat() {
  local c=$1 now=$2
  shift 2
  QSTAT_RC=0
  (cd "$c" && PATH="$bin:$PATH" GH_FIXTURES="$FX" QODO_STATUS_NOW="$now" bash scripts/qodo-status.sh "$@") \
    > "$FX/qs.out" 2> "$FX/qs.err" || QSTAT_RC=$?
  return 0
}

# qstat_is TEXT: the last qstat's stdout is exactly TEXT.
qstat_is() { [ "$(cat "$FX/qs.out")" = "$1" ]; }

# Cases -----------------------------------------------------------------------

# code. A PR that changes code carries no doc: the check passes with neither a warning nor an
# error, and says the doc comes after the merge. A stale doc it also carries is not read.
pr_case code other plain
check "$CASE" "" 1
code_plain=$CHECK_RC:$(cat "$FX/check.log")
printf 'stale\n<!-- delivery: content=%040d head=%040d homepage=%040d qodo-open=0 -->\n' 0 0 0 > "$CASE/$doc_name"
printf 'more\n' >> "$CASE/notes.txt"
commit_all "a code change that also carries a stale doc"
check "$CASE" "" 1
if [ "${code_plain%%:*}" -eq 0 ] && [ "$CHECK_RC" -eq 0 ] && grep -qF 'after it merges' "$FX/check.log" \
  && ! grep -qE '::(warning|error)' "$FX/check.log" && ! grep -q '::' <<< "$code_plain"; then
  report "code. a code PR needs no delivery doc: the check passes without a warning" 0
else
  report "code. a code PR needs no delivery doc: the check passes without a warning" 1 "first: $code_plain; then rc $CHECK_RC: $(cat "$FX/check.log")"
fi

# shot. A docs PR that changes only a screenshot and TEMPLATE.md has no doc to check: it passes.
pr_case shot other plain
mkdir -p "$CASE/deliveries/$stem"
printf 'png' > "$CASE/deliveries/$stem/desktop.png"
printf '\n' >> "$CASE/deliveries/TEMPLATE.md"
commit_all "a screenshot and a template change"
check "$CASE"
if [ "$CHECK_RC" -eq 0 ] && grep -qF 'docs PR: 0 delivery doc(s) checked' "$FX/check.log"; then
  report "shot. a docs PR with only a screenshot and TEMPLATE.md passes with no doc read" 0
else
  report "shot. a docs PR with only a screenshot and TEMPLATE.md passes with no doc read" 1 "rc $CHECK_RC: $(cat "$FX/check.log")"
fi

# del. A docs PR that deletes a delivery doc passes: the deleted doc is not in HEAD, so it is
# skipped and never read.
new_case del
printf 'old\n' > "$CASE/deliveries/2026-10-01-old.md"
commit_all "a doc that is on the base"
git -C "$CASE" rm -q deliveries/2026-10-01-old.md
commit_all "delete a doc"
check "$CASE"
if [ "$CHECK_RC" -eq 0 ] && grep -qF 'docs PR: 0 delivery doc(s) checked' "$FX/check.log" \
  && ! grep -qF '2026-10-01-old.md' "$FX/check.log" && ! grep -qF 'no delivery metadata' "$FX/check.log" \
  && ! grep -qF 'fatal:' "$FX/check.log"; then
  report "del. a docs PR that deletes a delivery doc passes and does not read it" 0
else
  report "del. a docs PR that deletes a delivery doc passes and does not read it" 1 "rc $CHECK_RC: $(cat "$FX/check.log")"
fi

# tab. A docs PR whose doc's name has a tab is a docs PR, and that doc is read under its own
# name: with no metadata, it fails. (Git quotes such a name unless the list is -z, and a
# quoted name is outside deliveries/, so the PR passed as a code PR.)
pr_case tab other plain
tab_doc=$'deliveries/2026-11-05-a\tb.md'
printf 'no metadata\n' > "$CASE/$tab_doc"
commit_all "a doc whose name has a tab"
check "$CASE"
if [ "$CHECK_RC" -ne 0 ] && grep -q 'no delivery metadata' "$FX/check.log" && grep -qF "$tab_doc" "$FX/check.log"; then
  report "tab. a doc whose name has a tab is read under its own name: no metadata fails" 0
else
  report "tab. a doc whose name has a tab is read under its own name: no metadata fails" 1 "rc $CHECK_RC: $(cat "$FX/check.log")"
fi

# cut. The window is exclusive at 2026-12-02T23:00:00Z: a stale doc passes once it has
# ended and fails one second before.
new_case cut
printf 'stale\n<!-- delivery: content=%040d head=%s homepage=%040d qodo-open=0 -->\n' 0 "$BASE" 0 > "$CASE/$doc_name"
commit_all "a docs commit with a stale doc"
check "$CASE" 2026-12-02T23:00:00Z
if [ "$CHECK_RC" -eq 0 ] && grep -q 'ended' "$FX/check.log"; then
  report "cut. at 23:00:00Z the check passes without reading the doc" 0
else
  report "cut. at 23:00:00Z the check passes without reading the doc" 1 "rc $CHECK_RC: $(cat "$FX/check.log")"
fi
check "$CASE" 2026-12-02T22:59:59Z
if [ "$CHECK_RC" -ne 0 ] && grep -q 'stale' "$FX/check.log"; then
  report "cut. at 22:59:59Z the stale doc fails" 0
else
  report "cut. at 22:59:59Z the stale doc fails" 1 "rc $CHECK_RC: $(cat "$FX/check.log")"
fi
win "$CASE" 2026-12-02T22:59:59Z
w1=$WIN_RC
win "$CASE" 2026-12-02T23:00:00Z
w2=$WIN_RC
if [ "$w1" -eq 0 ] && [ "$w2" -eq 3 ]; then
  report "cut. --window exits 0 open, 3 ended" 0
else
  report "cut. --window exits 0 open, 3 ended" 1 "22:59:59 gave $w1, 23:00:00 gave $w2"
fi

clock=$tmp/clock
mkdir -p "$clock"
printf '#!/bin/sh\necho 2026-12-02T23:00:00Z\n' > "$clock/date"
chmod +x "$clock/date"
clock_rc=0
(cd "$CASE" && env -u NOW PATH="$clock:$PATH" bash scripts/check-delivery.sh --window >/dev/null 2>&1) || clock_rc=$?
if [ "$clock_rc" -eq 3 ]; then
  report "cut. with NOW unset, the clock (date) at 23:00:00Z ends the window" 0
else
  report "cut. with NOW unset, the clock (date) at 23:00:00Z ends the window" 1 "exit $clock_rc"
fi

# qodo-status.sh (AGENTS.md rule 9). Its clock is QODO_STATUS_NOW = 2026-11-06T12:00:00Z. The
# fixture comment was created at 2026-11-05T15:50:27Z, so an unedited comment is 72573 s old.
qs_now=2026-11-06T12:00:00Z
qs_review=https://github.com/lioramilbaum/lioramilbaum.github.io/pull/24#issuecomment-IC_qodo

# qs1. The review names the head and has been quiet for longer than 5 minutes: settled.
pr_case qs1 other plain
qs_setup
h1=$(head_sha)
fx_qodo_clear "$h1"
qstat "$CASE" "$qs_now" --pr 24
qs1_want=$(cat <<EOF
head: $h1
review: $qs_review
reviewed: $h1
matches-head: yes
last-change: 2026-11-05T15:50:27Z
quiet: yes (72573s since last change, need 300s)
open: 0
status: settled
EOF
)
if [ "$QSTAT_RC" -eq 0 ] && qstat_is "$qs1_want"; then
  report "qs1. the review names the head and is quiet: settled, exit 0" 0
else
  report "qs1. the review names the head and is quiet: settled, exit 0" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs2. The review names an earlier commit whose content is the head's (the head adds only
# the delivery doc): settled through the digest, exit 0.
pr_case qs2 other plain
qs_setup
r=$(head_sha)
fx_qodo_clear "$r"
# Only the doc is committed: qs_setup's copy of the script is untracked and must not join the
# head's content.
printf 'doc\n' > "$CASE/$doc_name"
git -C "$CASE" add "$doc_name"
git -C "$CASE" -c user.name=test -c user.email=t@example.invalid commit -q -m "delivery doc"
h=$(head_sha)
fx_pr "$h" "$FX/body.md"
qstat "$CASE" "$qs_now" --pr 24
qs2_want=$(cat <<EOF
head: $h
review: $qs_review
reviewed: $r
matches-head: digest
last-change: 2026-11-05T15:50:27Z
quiet: yes (72573s since last change, need 300s)
open: 0
status: settled
EOF
)
if [ "$QSTAT_RC" -eq 0 ] && qstat_is "$qs2_want"; then
  report "qs2. the review names a commit with the head's content: settled through the digest, exit 0" 0
else
  report "qs2. the review names a commit with the head's content: settled through the digest, exit 0" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs3. The review names the head, but its comment was edited 60 s before now: waiting, exit 2.
pr_case qs3 other plain
qs_setup
h1=$(head_sha)
fx_qodo_clear "$h1"
fx_qodo_edited_at 2026-11-06T11:59:00Z
qstat "$CASE" "$qs_now" --pr 24
qs3_want=$(cat <<EOF
head: $h1
review: $qs_review
reviewed: $h1
matches-head: yes
last-change: 2026-11-06T11:59:00Z
quiet: no (60s since last change, need 300s)
open: 0
status: waiting
EOF
)
if [ "$QSTAT_RC" -eq 2 ] && qstat_is "$qs3_want"; then
  report "qs3. edited 60 s ago with the default 5 minutes: waiting, exit 2" 0
else
  report "qs3. edited 60 s ago with the default 5 minutes: waiting, exit 2" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs4. The same comment, with --quiet-minutes 1: 60 s is enough, so waiting becomes settled.
pr_case qs4 other plain
qs_setup
h1=$(head_sha)
fx_qodo_clear "$h1"
fx_qodo_edited_at 2026-11-06T11:59:00Z
qstat "$CASE" "$qs_now" --pr 24 --quiet-minutes 1
qs4_want=$(cat <<EOF
head: $h1
review: $qs_review
reviewed: $h1
matches-head: yes
last-change: 2026-11-06T11:59:00Z
quiet: yes (60s since last change, need 60s)
open: 0
status: settled
EOF
)
if [ "$QSTAT_RC" -eq 0 ] && qstat_is "$qs4_want"; then
  report "qs4. --quiet-minutes 1: the 60 s edit is quiet enough, settled, exit 0" 0
else
  report "qs4. --quiet-minutes 1: the 60 s edit is quiet enough, settled, exit 0" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs5. The latest review is of the base commit, not of the head's content: stale, exit 3.
pr_case qs5 other plain
qs_setup
h1=$(head_sha)
fx_qodo_clear "$BASE"
qstat "$CASE" "$qs_now" --pr 24
qs5_want=$(cat <<EOF
head: $h1
review: $qs_review
reviewed: $BASE
matches-head: no
last-change: 2026-11-05T15:50:27Z
quiet: yes (72573s since last change, need 300s)
open: 0
status: stale
EOF
)
if [ "$QSTAT_RC" -eq 3 ] && qstat_is "$qs5_want"; then
  report "qs5. the latest review is of the base commit: stale, exit 3" 0
else
  report "qs5. the latest review is of the base commit: stale, exit 3" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs6. No Qodo comment at all: no-review, exit 4.
pr_case qs6 other plain
qs_setup
h1=$(head_sha)
qstat "$CASE" "$qs_now" --pr 24
qs6_want=$(cat <<EOF
head: $h1
review: none
reviewed: none
matches-head: no
last-change: none
quiet: no (no review)
open: none
status: no-review
EOF
)
if [ "$QSTAT_RC" -eq 4 ] && qstat_is "$qs6_want"; then
  report "qs6. no Qodo comment: no-review, exit 4" 0
else
  report "qs6. no Qodo comment: no-review, exit 4" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs7. A Qodo comment with no commit marker: no-review, exit 4, with the comment's time.
pr_case qs7 other plain
qs_setup
h1=$(head_sha)
printf '<h3>Code Review by Qodo</h3>\n\nA review without a commit marker.\n' > "$FX/review-nomark.md"
fx_qodo "$FX/review-nomark.md"
qstat "$CASE" "$qs_now" --pr 24
qs7_want=$(cat <<EOF
head: $h1
review: $qs_review
reviewed: none
matches-head: no
last-change: 2026-11-05T15:50:27Z
quiet: yes (72573s since last change, need 300s)
open: unknown
status: no-review
EOF
)
if [ "$QSTAT_RC" -eq 4 ] && qstat_is "$qs7_want"; then
  report "qs7. a Qodo comment with no commit marker: no-review, exit 4" 0
else
  report "qs7. a Qodo comment with no commit marker: no-review, exit 4" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs8. Qodo's comments are paged. The newest review, which names the head, is on page 2 and
# is by a "[bot]" login; the older review on page 1 names the base. Page 2 must be read.
pr_case qs8 other plain
qs_setup
h1=$(head_sha)
review_clear "$BASE" > "$FX/review-old.md"
review_clear "$h1" > "$FX/review-new.md"
jq -n --rawfile old "$FX/review-old.md" '{data: {repository: {pullRequest: {comments: {
  pageInfo: {hasNextPage: true, endCursor: "C1"},
  nodes: [{id: "IC_old", url: "https://example.invalid/old", createdAt: "2026-11-05T15:50:27Z", lastEditedAt: null,
    author: {login: "qodo-code-review"}, body: $old}]}}}}}' > "$FX/comments-null.json"
jq -n --rawfile new "$FX/review-new.md" '{data: {repository: {pullRequest: {comments: {
  pageInfo: {hasNextPage: false, endCursor: null},
  nodes: [{id: "IC_new", url: "https://github.com/lioramilbaum/lioramilbaum.github.io/pull/24#issuecomment-IC_new",
    createdAt: "2026-11-05T16:10:00Z", lastEditedAt: null, author: {login: "qodo-code-review[bot]"}, body: $new}]}}}}}' \
  > "$FX/comments-C1.json"
qstat "$CASE" "$qs_now" --pr 24
qs8_want=$(cat <<EOF
head: $h1
review: https://github.com/lioramilbaum/lioramilbaum.github.io/pull/24#issuecomment-IC_new
reviewed: $h1
matches-head: yes
last-change: 2026-11-05T16:10:00Z
quiet: yes (71400s since last change, need 300s)
open: 0
status: settled
EOF
)
if [ "$QSTAT_RC" -eq 0 ] && qstat_is "$qs8_want"; then
  report "qs8. paged comments: the newest review, on page 2, is the one read" 0
else
  report "qs8. paged comments: the newest review, on page 2, is the one read" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs9. gh fails reading the PR, and then gh fails reading the comments: error, exit 1 each.
pr_case qs9 other plain
qs_setup
touch "$FX/gh-fail-pr-view"
qstat "$CASE" "$qs_now" --pr 24
if [ "$QSTAT_RC" -eq 1 ] && grep -qF 'error: could not read PR 24 with gh' "$FX/qs.err"; then
  report "qs9. a gh failure reading the PR: error, exit 1" 0
else
  report "qs9. a gh failure reading the PR: error, exit 1" 1 "rc $QSTAT_RC: $(cat "$FX/qs.err")"
fi
rm -f "$FX/gh-fail-pr-view"
touch "$FX/gh-fail-api-graphql"
qstat "$CASE" "$qs_now" --pr 24
if [ "$QSTAT_RC" -eq 1 ] && grep -qF "error: could not read Qodo's review comments on PR 24 with gh" "$FX/qs.err"; then
  report "qs9b. a gh failure reading the comments: error, exit 1" 0
else
  report "qs9b. a gh failure reading the comments: error, exit 1" 1 "rc $QSTAT_RC: $(cat "$FX/qs.err")"
fi

# qs10. Usage errors: no --pr, a non-numeric --quiet-minutes, an unknown option, and --pr or
# --quiet-minutes as the last argument (no value). Each exits 1 with the usage line.
pr_case qs10 other plain
qs_setup
qstat "$CASE" "$qs_now"
u1=$QSTAT_RC; u1e=$(cat "$FX/qs.err")
qstat "$CASE" "$qs_now" --pr 24 --quiet-minutes x
u2=$QSTAT_RC; u2e=$(cat "$FX/qs.err")
qstat "$CASE" "$qs_now" --pr 24 --bogus
u3=$QSTAT_RC; u3e=$(cat "$FX/qs.err")
qstat "$CASE" "$qs_now" --pr
u4=$QSTAT_RC; u4e=$(cat "$FX/qs.err")
qstat "$CASE" "$qs_now" --pr 24 --quiet-minutes
u5=$QSTAT_RC; u5e=$(cat "$FX/qs.err")
if [ "$u1" -eq 1 ] && [ "$u2" -eq 1 ] && [ "$u3" -eq 1 ] && [ "$u4" -eq 1 ] && [ "$u5" -eq 1 ] \
  && printf '%s\n' "$u1e" "$u2e" "$u3e" "$u4e" "$u5e" | grep -c '^usage: scripts/qodo-status.sh' | grep -qx 5; then
  report "qs10. usage errors (no --pr, bad --quiet-minutes, unknown option, a flag with no value): exit 1" 0
else
  report "qs10. usage errors (no --pr, bad --quiet-minutes, unknown option, a flag with no value): exit 1" 1 "rc $u1 $u2 $u3 $u4 $u5: $u1e $u2e $u3e $u4e $u5e"
fi

# qs11. A QODO_STATUS_NOW that is not an ISO time is an error, exit 1.
pr_case qs11 other plain
qs_setup
qstat "$CASE" yesterday --pr 24
if [ "$QSTAT_RC" -eq 1 ] && grep -qF 'not an ISO time' "$FX/qs.err"; then
  report "qs11. a QODO_STATUS_NOW that is not ISO: error, exit 1" 0
else
  report "qs11. a QODO_STATUS_NOW that is not ISO: error, exit 1" 1 "rc $QSTAT_RC: $(cat "$FX/qs.err")"
fi

# qs12. The review names a commit that is not in this clone: its content cannot be compared,
# so it is an error (exit 1), not stale.
pr_case qs12 other plain
qs_setup
fx_qodo_clear 0123456789012345678901234567890123456789
qstat "$CASE" "$qs_now" --pr 24
if [ "$QSTAT_RC" -eq 1 ] && grep -qF 'is not in this clone' "$FX/qs.err"; then
  report "qs12. a reviewed commit that is not in the clone: error, exit 1" 0
else
  report "qs12. a reviewed commit that is not in the clone: error, exit 1" 1 "rc $QSTAT_RC: $(cat "$FX/qs.err")"
fi

# qs13. No QODO_STATUS_NOW: the clock is date (faked here at 2026-11-06T12:00:00Z), and the
# same settled review as qs1 gives the same output.
pr_case qs13 other plain
qs_setup
h1=$(head_sha)
fx_qodo_clear "$h1"
clock2=$tmp/qs-clock
mkdir -p "$clock2"
printf '#!/bin/sh\necho 2026-11-06T12:00:00Z\n' > "$clock2/date"
chmod +x "$clock2/date"
qs13_rc=0
(cd "$CASE" && env -u QODO_STATUS_NOW PATH="$clock2:$bin:$PATH" GH_FIXTURES="$FX" bash scripts/qodo-status.sh --pr 24) \
  > "$FX/qs.out" 2> "$FX/qs.err" || qs13_rc=$?
qs13_want=$(cat <<EOF
head: $h1
review: $qs_review
reviewed: $h1
matches-head: yes
last-change: 2026-11-05T15:50:27Z
quiet: yes (72573s since last change, need 300s)
open: 0
status: settled
EOF
)
if [ "$qs13_rc" -eq 0 ] && qstat_is "$qs13_want"; then
  report "qs13. no QODO_STATUS_NOW: the clock is date, settled, exit 0" 0
else
  report "qs13. no QODO_STATUS_NOW: the clock is date, settled, exit 0" 1 "rc $qs13_rc: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs14. Two Qodo reviews: the newer one (naming the head) is listed first, the older one (naming
# the base) second. The newer one is read: settled, exit 0.
pr_case qs14 other plain
qs_setup
h1=$(head_sha)
review_clear "$h1" > "$FX/review-new.md"
review_clear "$BASE" > "$FX/review-old.md"
fx_qodo_pair "$FX/review-new.md" 2026-11-05T16:10:00Z "$FX/review-old.md" 2026-11-05T15:50:27Z
qstat "$CASE" "$qs_now" --pr 24
qs14_want=$(cat <<EOF
head: $h1
review: https://github.com/lioramilbaum/lioramilbaum.github.io/pull/24#issuecomment-IC_a
reviewed: $h1
matches-head: yes
last-change: 2026-11-05T16:10:00Z
quiet: yes (71400s since last change, need 300s)
open: 0
status: settled
EOF
)
if [ "$QSTAT_RC" -eq 0 ] && qstat_is "$qs14_want"; then
  report "qs14. the newer review, listed first, wins over the older one listed second: settled, exit 0" 0
else
  report "qs14. the newer review, listed first, wins over the older one listed second: settled, exit 0" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs15. An exact tie: both reviews were created at 2026-11-05T16:10:00Z. The later-listed one
# wins (qodo-status.sh replaces the pick unless the new time is less than the picked one), so
# IC_b, which names the base, is read: stale, exit 3.
pr_case qs15 other plain
qs_setup
h1=$(head_sha)
review_clear "$h1" > "$FX/review-new.md"
review_clear "$BASE" > "$FX/review-old.md"
fx_qodo_pair "$FX/review-new.md" 2026-11-05T16:10:00Z "$FX/review-old.md" 2026-11-05T16:10:00Z
qstat "$CASE" "$qs_now" --pr 24
qs15_want=$(cat <<EOF
head: $h1
review: https://github.com/lioramilbaum/lioramilbaum.github.io/pull/24#issuecomment-IC_b
reviewed: $BASE
matches-head: no
last-change: 2026-11-05T16:10:00Z
quiet: yes (71400s since last change, need 300s)
open: 0
status: stale
EOF
)
if [ "$QSTAT_RC" -eq 3 ] && qstat_is "$qs15_want"; then
  report "qs15. an exact tie in creation time: the later-listed review wins, stale, exit 3" 0
else
  report "qs15. an exact tie in creation time: the later-listed review wins, stale, exit 3" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs16. The digest matches (qs2's doc-only amend, the review naming the earlier commit), and the
# comment was edited 60 s before now (qs3): matches-head digest, waiting, exit 2.
pr_case qs16 other plain
qs_setup
r=$(head_sha)
fx_qodo_clear "$r"
printf 'doc\n' > "$CASE/$doc_name"
git -C "$CASE" add "$doc_name"
git -C "$CASE" -c user.name=test -c user.email=t@example.invalid commit -q -m "delivery doc"
h=$(head_sha)
fx_pr "$h" "$FX/body.md"
fx_qodo_edited_at 2026-11-06T11:59:00Z
qstat "$CASE" "$qs_now" --pr 24
qs16_want=$(cat <<EOF
head: $h
review: $qs_review
reviewed: $r
matches-head: digest
last-change: 2026-11-06T11:59:00Z
quiet: no (60s since last change, need 300s)
open: 0
status: waiting
EOF
)
if [ "$QSTAT_RC" -eq 2 ] && qstat_is "$qs16_want"; then
  report "qs16. the digest matches but the comment was edited 60 s ago: waiting, exit 2" 0
else
  report "qs16. the digest matches but the comment was edited 60 s ago: waiting, exit 2" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs17. The reviewed commit's tree is missing from the clone, though its commit is there (as in
# a partial clone): its digest cannot be computed. Error, exit 1, not stale.
pr_case qs17 other plain
qs_setup
fx_qodo_clear "$BASE"
t=$(git -C "$CASE" rev-parse "$BASE^{tree}")
rm "$CASE/.git/objects/${t:0:2}/${t:2}"
qstat "$CASE" "$qs_now" --pr 24
if [ "$QSTAT_RC" -eq 1 ] && grep -qF "error: could not compute the content digest of $BASE" "$FX/qs.err"; then
  report "qs17. the reviewed commit's digest cannot be computed: error, exit 1" 0
else
  report "qs17. the reviewed commit's digest cannot be computed: error, exit 1" 1 "rc $QSTAT_RC: $(cat "$FX/qs.err")"
fi

# qs18. The same, for the head's tree: the reviewed digest is computed, the head's is not. Error,
# exit 1, naming the head.
pr_case qs18 other plain
qs_setup
h1=$(head_sha)
fx_qodo_clear "$BASE"
t=$(git -C "$CASE" rev-parse "$h1^{tree}")
rm "$CASE/.git/objects/${t:0:2}/${t:2}"
qstat "$CASE" "$qs_now" --pr 24
if [ "$QSTAT_RC" -eq 1 ] && grep -qF "error: could not compute the content digest of $h1" "$FX/qs.err"; then
  report "qs18. the head's digest cannot be computed: error, exit 1" 0
else
  report "qs18. the head's digest cannot be computed: error, exit 1" 1 "rc $QSTAT_RC: $(cat "$FX/qs.err")"
fi

# qs19. check-delivery.sh --digest exits 0 with no output for the reviewed commit (a stub stands
# in for an empty digest, which the real script never prints): error, exit 1.
pr_case qs19 other plain
qs_setup
h1=$(head_sha)
fx_qodo_clear "$BASE"
mv "$CASE/scripts/check-delivery.sh" "$CASE/scripts/check-delivery-real.sh"
cat > "$CASE/scripts/check-delivery.sh" <<WRAP
#!/usr/bin/env bash
# Test stub: an empty digest for BASE, otherwise the real script.
if [ "\$1" = --digest ] && [ "\$2" = "$BASE" ]; then exit 0; fi
exec bash "\$(dirname "\$0")/check-delivery-real.sh" "\$@"
WRAP
qstat "$CASE" "$qs_now" --pr 24
if [ "$QSTAT_RC" -eq 1 ] && grep -qF "error: the content digest of $BASE or $h1 is empty" "$FX/qs.err"; then
  report "qs19. an empty digest for the reviewed commit: error, exit 1" 0
else
  report "qs19. an empty digest for the reviewed commit: error, exit 1" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs20. A newer comment by a lookalike login (qodo-code-review-fake) names a commit that is not in
# the clone. It is not Qodo's review, so the real older review, which names the head, is read:
# settled, exit 0. Before the allowlist, the lookalike was read and the script errored (exit 1).
pr_case qs20 other plain
qs_setup
h1=$(head_sha)
review_clear 0123456789012345678901234567890123456789 > "$FX/review-fake.md"
review_clear "$h1" > "$FX/review-real.md"
jq -n --rawfile fake "$FX/review-fake.md" --rawfile real "$FX/review-real.md" '{data: {repository: {pullRequest: {comments: {
  pageInfo: {hasNextPage: false, endCursor: null},
  nodes: [
    {id: "IC_fake", url: "https://example.invalid/fake", createdAt: "2026-11-05T16:10:00Z", lastEditedAt: null,
      author: {login: "qodo-code-review-fake"}, body: $fake},
    {id: "IC_real", url: "https://github.com/lioramilbaum/lioramilbaum.github.io/pull/24#issuecomment-IC_real",
      createdAt: "2026-11-05T15:50:27Z", lastEditedAt: null, author: {login: "qodo-code-review"}, body: $real}
  ]}}}}}' > "$FX/comments-null.json"
qstat "$CASE" "$qs_now" --pr 24
qs20_want=$(cat <<EOF
head: $h1
review: https://github.com/lioramilbaum/lioramilbaum.github.io/pull/24#issuecomment-IC_real
reviewed: $h1
matches-head: yes
last-change: 2026-11-05T15:50:27Z
quiet: yes (72573s since last change, need 300s)
open: 0
status: settled
EOF
)
if [ "$QSTAT_RC" -eq 0 ] && qstat_is "$qs20_want"; then
  report "qs20. a lookalike login (qodo-code-review-fake) is not Qodo: the real review is read, settled, exit 0" 0
else
  report "qs20. a lookalike login (qodo-code-review-fake) is not Qodo: the real review is read, settled, exit 0" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs21. The clock is one second before the review's last change (clock skew): the printed age is
# 0s, not -1s. The comparison is unchanged, so the comment is not quiet: waiting, exit 2.
pr_case qs21 other plain
qs_setup
h1=$(head_sha)
fx_qodo_clear "$h1"
qstat "$CASE" 2026-11-05T15:50:26Z --pr 24
qs21_want=$(cat <<EOF
head: $h1
review: $qs_review
reviewed: $h1
matches-head: yes
last-change: 2026-11-05T15:50:27Z
quiet: no (0s since last change, need 300s)
open: 0
status: waiting
EOF
)
if [ "$QSTAT_RC" -eq 2 ] && qstat_is "$qs21_want"; then
  report "qs21. a clock one second before the last change: the age prints 0s, waiting, exit 2" 0
else
  report "qs21. a clock one second before the last change: the age prints 0s, waiting, exit 2" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs22. The number of findings: the distinct keys of the findings the review lists. Three lines
# with two keys (one listed twice) count 2; a clear "Great" review counts 0; a layout the parser
# does not know counts unknown.
pr_case qs22 other plain
qs_setup
h1=$(head_sha)
review_body "$h1" medium 'u-1|First finding|🐞 Bug' 'u-1|First finding again|🐞 Bug' 'u-2|Second finding|📘 Rule violation' > "$FX/review-two.md"
review_great "$h1" > "$FX/review-great.md"
printf '<h3>Code Review by Qodo</h3>\n\n<p>Qodo finished a pass on this change.</p>\n\n<!-- qodo-self-review-slot -->\n<!-- https://github.com/lioramilbaum/lioramilbaum.github.io/commit/%s -->\n' "$h1" > "$FX/review-unknown.md"
qs22_got=""
for qs22_body in review-two review-great review-unknown; do
  fx_qodo "$FX/$qs22_body.md"
  qstat "$CASE" "$qs_now" --pr 24
  qs22_got="$qs22_got|$(sed -n 's/^open: //p' "$FX/qs.out")"
done
if [ "$qs22_got" = "|2|0|unknown" ]; then
  report "qs22. open: the distinct finding keys (2), a Great review (0), an unknown layout (unknown)" 0
else
  report "qs22. open: the distinct finding keys (2), a Great review (0), an unknown layout (unknown)" 1 "got $qs22_got"
fi

# qs23. --fetch: the reviewed commit R is on the remote under refs/pull/24/head and is not in this
# clone (the head is a doc-only amend of R, and R is then pruned). R is fetched by SHA, its digest
# is the head's, and the review settles: exit 0, matches-head digest.
pr_case qs23 other plain
qs_setup
r=$(head_sha)
fx_qodo_clear "$r"
qs23_remote=$tmp/qs23-remote.git
git init -q --bare "$qs23_remote"
git -C "$qs23_remote" config uploadpack.allowAnySHA1InWant true
git -C "$CASE" push -q "file://$qs23_remote" "$r:refs/pull/24/head"
printf 'doc\n' > "$CASE/$doc_name"
git -C "$CASE" add "$doc_name"
git -C "$CASE" -c user.name=test -c user.email=t@example.invalid commit -q --amend --no-edit
h=$(head_sha)
fx_pr "$h" "$FX/body.md"
drop_from_clone "$CASE"
qs23_gone=no
if ! git -C "$CASE" cat-file -e "$r^{commit}" 2>/dev/null; then qs23_gone=yes; fi
qstat "$CASE" "$qs_now" --pr 24 --fetch "file://$qs23_remote"
qs23_want=$(cat <<EOF
head: $h
review: $qs_review
reviewed: $r
matches-head: digest
last-change: 2026-11-05T15:50:27Z
quiet: yes (72573s since last change, need 300s)
open: 0
status: settled
EOF
)
if [ "$qs23_gone" = yes ] && [ "$QSTAT_RC" -eq 0 ] && qstat_is "$qs23_want"; then
  report "qs23. --fetch gets the reviewed commit from the remote: its digest matches, settled, exit 0" 0
else
  report "qs23. --fetch gets the reviewed commit from the remote: its digest matches, settled, exit 0" 1 "pruned $qs23_gone; rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs24. --fetch, and the reviewed commit is absent from the remote too: a note on stderr, the
# review counts as other content (matches-head no), stale, exit 3.
pr_case qs24 other plain
qs_setup
r=$(head_sha)
fx_qodo_clear "$r"
qs24_remote=$tmp/qs24-remote.git
git init -q --bare "$qs24_remote"
printf 'doc\n' > "$CASE/$doc_name"
git -C "$CASE" add "$doc_name"
git -C "$CASE" -c user.name=test -c user.email=t@example.invalid commit -q --amend --no-edit
h=$(head_sha)
fx_pr "$h" "$FX/body.md"
drop_from_clone "$CASE"
qstat "$CASE" "$qs_now" --pr 24 --fetch "file://$qs24_remote"
qs24_want=$(cat <<EOF
head: $h
review: $qs_review
reviewed: $r
matches-head: no
last-change: 2026-11-05T15:50:27Z
quiet: yes (72573s since last change, need 300s)
open: 0
status: stale
EOF
)
qs24_note="note: the reviewed commit $r could not be fetched from file://$qs24_remote; it counts as other content"
if [ "$QSTAT_RC" -eq 3 ] && qstat_is "$qs24_want" && grep -qxF "$qs24_note" "$FX/qs.err"; then
  report "qs24. --fetch and the reviewed commit is on no remote: a note, stale, exit 3" 0
else
  report "qs24. --fetch and the reviewed commit is on no remote: a note, stale, exit 3" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs25. --fetch, and the head is in neither this clone nor the remote: an error, exit 1.
pr_case qs25 other plain
qs_setup
fx_qodo_clear "$BASE"
fx_pr 0123456789012345678901234567890123456789 "$FX/body.md"
qs25_remote=$tmp/qs25-remote.git
git init -q --bare "$qs25_remote"
qstat "$CASE" "$qs_now" --pr 24 --fetch "file://$qs25_remote"
if [ "$QSTAT_RC" -eq 1 ] && grep -qF 'commit 0123456789012345678901234567890123456789 is not in this clone' "$FX/qs.err"; then
  report "qs25. --fetch and the head is in neither the clone nor the remote: error, exit 1" 0
else
  report "qs25. --fetch and the head is in neither the clone nor the remote: error, exit 1" 1 "rc $QSTAT_RC: $(cat "$FX/qs.err")"
fi

# qs26. --fetch with no value, or an empty one: usage, exit 1; the usage line names --fetch.
pr_case qs26 other plain
qs_setup
qstat "$CASE" "$qs_now" --pr 24 --fetch
u1=$QSTAT_RC; u1e=$(cat "$FX/qs.err")
qstat "$CASE" "$qs_now" --pr 24 --fetch ""
u2=$QSTAT_RC; u2e=$(cat "$FX/qs.err")
if [ "$u1" -eq 1 ] && [ "$u2" -eq 1 ] \
  && [ "$(printf '%s\n' "$u1e" "$u2e" | grep -c -x -F 'usage: scripts/qodo-status.sh --pr N [--quiet-minutes M] [--fetch REMOTE]')" -eq 2 ]; then
  report "qs26. --fetch with no value (or an empty one): usage, exit 1" 0
else
  report "qs26. --fetch with no value (or an empty one): usage, exit 1" 1 "rc $u1 $u2: $u1e $u2e"
fi

# qs27. The head from gh is not a commit SHA. "HEAD" names this clone's head commit, which the
# review names, so without the check the script would settle. The head must be 40 hex: error,
# exit 1, nothing on stdout.
pr_case qs27 other plain
qs_setup
fx_qodo_clear "$(head_sha)"
fx_pr HEAD "$FX/body.md"
qstat "$CASE" "$qs_now" --pr 24
if [ "$QSTAT_RC" -eq 1 ] && [ ! -s "$FX/qs.out" ] && grep -qxF 'error: PR 24 head is not a commit SHA: HEAD' "$FX/qs.err"; then
  report "qs27. the head from gh is not a commit SHA: error, exit 1, nothing settled" 0
else
  report "qs27. the head from gh is not a commit SHA: error, exit 1, nothing settled" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs28. --fetch, and the head from gh is an option-shaped value. git fetch reads --upload-pack=
# as an option (without --) and runs its command, so the old script would run touch. The head
# is checked first: error, exit 1, and the command does not run.
pr_case qs28 other plain
qs_setup
fx_qodo_clear "$(head_sha)"
qs28_ran=$FX/qs28-ran
fx_pr "--upload-pack=touch $qs28_ran" "$FX/body.md"
git init -q --bare "$tmp/qs28-remote.git"
qstat "$CASE" "$qs_now" --pr 24 --fetch "file://$tmp/qs28-remote.git"
qs28_want="error: PR 24 head is not a commit SHA: --upload-pack=touch $qs28_ran"
if [ "$QSTAT_RC" -eq 1 ] && [ ! -e "$qs28_ran" ] && grep -qxF "$qs28_want" "$FX/qs.err"; then
  report "qs28. --fetch and the head is option-shaped: error, exit 1, no fetch runs" 0
else
  report "qs28. --fetch and the head is option-shaped: error, exit 1, no fetch runs" 1 "rc $QSTAT_RC ran $([ -e "$qs28_ran" ] && echo yes || echo no): $(cat "$FX/qs.err")"
fi

# qs29. Qodo skipped its review of the head as trivial (PR 148's layout): the review names the head
# and is quiet, so it is settled, and open reads skipped, not 0 and not unknown.
pr_case qs29 other plain
qs_setup
h1=$(head_sha)
skipped_review_for "$h1" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
qstat "$CASE" "$qs_now" --pr 24
qs29_want=$(cat <<EOF
head: $h1
review: $qs_review
reviewed: $h1
matches-head: yes
last-change: 2026-11-05T15:50:27Z
quiet: yes (72573s since last change, need 300s)
open: skipped
status: settled
EOF
)
if [ "$QSTAT_RC" -eq 0 ] && qstat_is "$qs29_want"; then
  report "qs29. a skipped review (PR 148's layout) of the head: open skipped, settled, exit 0" 0
else
  report "qs29. a skipped review (PR 148's layout) of the head: open skipped, settled, exit 0" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs30. The skip sentence with a group opener (a Medium badge, with no clear line): the layout is
# not one the parser reads as skipped, so open is unknown, never skipped.
pr_case qs30 other plain
qs_setup
h1=$(head_sha)
skipped_review_for "$h1" "$FX/review-skip.md"
printf '<img src="https://img.shields.io/badge/Medium-634FD1?style=flat-square" height="20px" alt="Remediation recommended">\n' >> "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
qstat "$CASE" "$qs_now" --pr 24
if [ "$QSTAT_RC" -eq 0 ] && grep -qxF 'open: unknown' "$FX/qs.out" && ! grep -qxF 'open: skipped' "$FX/qs.out"; then
  report "qs30. the skip sentence with a group opener: open unknown, never skipped" 0
else
  report "qs30. the skip sentence with a group opener: open unknown, never skipped" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qs31. The skip sentence with no "No findings to report" heading (the heading half of the skip
# condition): the layout is not one the parser reads as skipped, so open is unknown, never skipped.
pr_case qs31 other plain
qs_setup
h1=$(head_sha)
skipped_review_for "$h1" "$FX/review-skip.md"
sed '/No findings to report/d' "$FX/review-skip.md" > "$FX/review-skip-noheading.md"
fx_qodo "$FX/review-skip-noheading.md"
qstat "$CASE" "$qs_now" --pr 24
if [ "$QSTAT_RC" -eq 0 ] && grep -qxF 'open: unknown' "$FX/qs.out" && grep -qxF 'status: settled' "$FX/qs.out" && ! grep -qxF 'open: skipped' "$FX/qs.out"; then
  report "qs31. the skip sentence with no No-findings heading: open unknown, settled, never skipped" 0
else
  report "qs31. the skip sentence with no No-findings heading: open unknown, settled, never skipped" 1 "rc $QSTAT_RC: $(cat "$FX/qs.out") $(cat "$FX/qs.err")"
fi

# qodo-gate.sh (AGENTS.md rule 9). Each gate case asserts the exact POST it makes, or that it makes
# none. The gate's clock is the case's $FX/clock (the date stub), or QODO_STATUS_NOW when a case
# sets GATE_QSN.
gate_now=2026-11-06T12:00:00Z
gate_review_url=$qs_review

# gate_setup: copies qodo-gate.sh and qodo-status.sh (which it runs) and a gh reply for the POST.
# A missing copy fails the case.
gate_setup() {
  cp "$root/scripts/qodo-gate.sh" "$CASE/scripts/" 2>/dev/null || true
  qs_setup
  echo '{}' > "$FX/status-reply.json"
}

# fx_pull STATE DRAFT LOGIN [CHANGED]: the PR as the REST API reports it, its head at the case's head,
# and its changed_files (CHANGED, default 1).
fx_pull() {
  jq -n --arg state "$1" --argjson draft "$2" --arg login "$3" --arg sha "$(head_sha)" --argjson changed "${4:-1}" \
    '{state: $state, draft: $draft, user: {login: $login}, head: {sha: $sha}, changed_files: $changed}' > "$FX/pull.json"
}

# gate CASE NOW [ARGS]: runs scripts/qodo-gate.sh in CASE with the stubs and the clock at NOW.
# Its gh calls go to $FX/gh-calls.log and its waits to $FX/naps.log. Sets GATE_RC; stdout goes to
# $FX/gate.out and stderr to $FX/gate.err. GATE_RUN_ID and GATE_SERVER_URL set the Actions values.
gate() {
  local c=$1 now=$2
  shift 2
  GATE_RC=0
  printf '%s\n' "$now" > "$FX/clock"
  : > "$FX/gh-calls.log"
  : > "$FX/naps.log"
  (cd "$c" && PATH="$bin:$PATH" GH_FIXTURES="$FX" QODO_STATUS_NOW="${GATE_QSN:-}" \
    QODO_GATE_SLEEP="$bin/nap" GITHUB_RUN_ID="${GATE_RUN_ID:-}" GITHUB_SERVER_URL="${GATE_SERVER_URL:-}" \
    bash scripts/qodo-gate.sh "$@") > "$FX/gate.out" 2> "$FX/gate.err" || GATE_RC=$?
  return 0
}

# gate_posts: the POST calls the gate made, one per line.
gate_posts() { grep -- '--method POST' "$FX/gh-calls.log" || true; }

# post_line SHA STATE DESCRIPTION [URL]: the gh arguments of the POST the gate makes for these fields.
post_line() {
  local line="api repos/lioramilbaum/lioramilbaum.github.io/statuses/$1 --method POST -f state=$2 -f context=qodo-findings -f description=$3"
  if [ -n "${4:-}" ]; then line="$line -f target_url=$4"; fi
  printf '%s\n' "$line"
}

# g1. A Renovate PR is exempt: success, with no call to Qodo's review.
pr_case g1 other plain
gate_setup
fx_pull open false 'renovate[bot]'
gate "$CASE" "$gate_now" --pr 24
g1_want=$(post_line "$(head_sha)" success "Renovate PR: exempt from Qodo review (AGENTS.md rule 9)")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g1_want" ] && ! grep -qF 'graphql' "$FX/gh-calls.log"; then
  report "g1. a Renovate PR: success (exempt), and no review is read" 0
else
  report "g1. a Renovate PR: success (exempt), and no review is read" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g2. A draft: pending, with no read of the review.
pr_case g2 other plain
gate_setup
fx_pull open true someone
gate "$CASE" "$gate_now" --pr 24
g2_want=$(post_line "$(head_sha)" pending "Draft: Qodo reviews this PR once it is marked ready")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g2_want" ] && ! grep -qF 'graphql' "$FX/gh-calls.log"; then
  report "g2. a draft: pending, and no review is read" 0
else
  report "g2. a draft: pending, and no review is read" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g3. A closed PR gets no status at all.
pr_case g3 other plain
gate_setup
fx_pull closed false someone
gate "$CASE" "$gate_now" --pr 24
if [ "$GATE_RC" -eq 0 ] && [ -z "$(gate_posts)" ] && grep -qF 'is closed; no status to set' "$FX/gate.out"; then
  report "g3. a closed PR: exit 0, no POST" 0
else
  report "g3. a closed PR: exit 0, no POST" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.out")"
fi

# g4. Qodo's latest review of the head is clear: success, linking the review.
pr_case g4 other plain
gate_setup
fx_qodo_clear "$(head_sha)"
fx_pull open false someone
gate "$CASE" "$gate_now" --pr 24
g4_want=$(post_line "$(head_sha)" success "Qodo's latest review of this head lists no open findings" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g4_want" ]; then
  report "g4. a clear review of the head: success, with the review as target_url" 0
else
  report "g4. a clear review of the head: success, with the review as target_url" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g5. Two findings open: failure, with the count.
pr_case g5 other plain
gate_setup
review_body "$(head_sha)" medium 'u-1|One finding|🐞 Bug' 'u-2|Two finding|🐞 Bug' > "$FX/review.md"
fx_qodo "$FX/review.md"
fx_pull open false someone
gate "$CASE" "$gate_now" --pr 24
g5_want=$(post_line "$(head_sha)" failure "Qodo lists 2 open finding(s); fix or dismiss each (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g5_want" ]; then
  report "g5. two open findings: failure, with the count" 0
else
  report "g5. two open findings: failure, with the count" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g6. A layout the parser does not know: failure, pointing at scripts/qodo-review.awk.
pr_case g6 other plain
gate_setup
printf '<h3>Code Review by Qodo</h3>\n\n<p>Qodo finished a pass on this change.</p>\n\n<!-- qodo-self-review-slot -->\n<!-- https://github.com/lioramilbaum/lioramilbaum.github.io/commit/%s -->\n' "$(head_sha)" > "$FX/review.md"
fx_qodo "$FX/review.md"
fx_pull open false someone
gate "$CASE" "$gate_now" --pr 24
g6_want=$(post_line "$(head_sha)" failure "Qodo's review could not be read; update scripts/qodo-review.awk (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g6_want" ]; then
  report "g6. an unknown layout: failure, pointing at scripts/qodo-review.awk" 0
else
  report "g6. an unknown layout: failure, pointing at scripts/qodo-review.awk" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g7. Qodo's latest review is of the base commit: pending, naming that commit.
pr_case g7 other plain
gate_setup
fx_qodo_clear "$BASE"
fx_pull open false someone
gate "$CASE" "$gate_now" --pr 24
g7_want=$(post_line "$(head_sha)" pending "Qodo has not reviewed this head yet; its latest review is of ${BASE:0:7}" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g7_want" ]; then
  report "g7. a review of the base commit: pending, naming it" 0
else
  report "g7. a review of the base commit: pending, naming it" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g8. No review: pending. The target is this run's page when Actions set the run, on the server
# Actions names (or github.com when it names none), and none outside Actions.
pr_case g8 other plain
gate_setup
fx_qodo_none
fx_pull open false someone
gate "$CASE" "$gate_now" --pr 24
g8_want=$(post_line "$(head_sha)" pending "Qodo has not reviewed this PR yet")
g8_ok=1
if [ "$GATE_RC" -ne 0 ] || [ "$(gate_posts)" != "$g8_want" ]; then g8_ok=0; fi
GATE_RUN_ID=77
gate "$CASE" "$gate_now" --pr 24
g8_want=$(post_line "$(head_sha)" pending "Qodo has not reviewed this PR yet" "https://github.com/lioramilbaum/lioramilbaum.github.io/actions/runs/77")
if [ "$GATE_RC" -ne 0 ] || [ "$(gate_posts)" != "$g8_want" ]; then g8_ok=0; fi
GATE_SERVER_URL=https://ghe.example.invalid
gate "$CASE" "$gate_now" --pr 24
g8_want=$(post_line "$(head_sha)" pending "Qodo has not reviewed this PR yet" "https://ghe.example.invalid/lioramilbaum/lioramilbaum.github.io/actions/runs/77")
if [ "$GATE_RC" -ne 0 ] || [ "$(gate_posts)" != "$g8_want" ]; then g8_ok=0; fi
GATE_RUN_ID=""; GATE_SERVER_URL=""
if [ "$g8_ok" -eq 1 ]; then
  report "g8. no review: pending, with the run's page as target_url when Actions set it" 0
else
  report "g8. no review: pending, with the run's page as target_url when Actions set it" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g9. The review was edited 60 s before the clock, and the first wait moves the clock 6 minutes on:
# pending while it settles, then success after one wait.
pr_case g9 other plain
gate_setup
fx_qodo_clear "$(head_sha)"
fx_qodo_edited_at 2026-11-06T11:59:00Z
fx_pull open false someone
printf '2026-11-06T12:06:00Z\n' > "$FX/clock-next"
gate "$CASE" "$gate_now" --pr 24
g9_want=$(printf '%s\n%s\n' \
  "$(post_line "$(head_sha)" pending "Qodo's review is settling (5 quiet minutes)" "$gate_review_url")" \
  "$(post_line "$(head_sha)" success "Qodo's latest review of this head lists no open findings" "$gate_review_url")")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g9_want" ] && [ "$(wc -l < "$FX/naps.log" | tr -d ' ')" -eq 1 ]; then
  report "g9. a review still settling: pending, then success after one 30 s wait" 0
else
  report "g9. a review still settling: pending, then success after one 30 s wait" 1 "rc $GATE_RC: $(gate_posts) naps $(cat "$FX/naps.log")"
fi

# g10. The clock never moves on: twelve waits, then pending "still changing", exit 0.
pr_case g10 other plain
gate_setup
fx_qodo_clear "$(head_sha)"
fx_qodo_edited_at 2026-11-06T11:59:00Z
fx_pull open false someone
GATE_QSN=2026-11-06T12:00:00Z
gate "$CASE" "$gate_now" --pr 24
GATE_QSN=""
g10_want=$(printf '%s\n%s\n' \
  "$(post_line "$(head_sha)" pending "Qodo's review is settling (5 quiet minutes)" "$gate_review_url")" \
  "$(post_line "$(head_sha)" pending "Qodo's review is still changing; its next edit re-runs this check" "$gate_review_url")")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g10_want" ] && [ "$(wc -l < "$FX/naps.log" | tr -d ' ')" -eq 12 ]; then
  report "g10. a review that never settles: twelve waits, then pending, exit 0" 0
else
  report "g10. a review that never settles: twelve waits, then pending, exit 0" 1 "rc $GATE_RC: $(gate_posts) naps $(wc -l < "$FX/naps.log")"
fi

# g11. Reading the review fails: error on the head, with the run's page, and exit 1.
pr_case g11 other plain
gate_setup
touch "$FX/gh-fail-api-graphql"
fx_pull open false someone
gate "$CASE" "$gate_now" --pr 24
g11_want=$(post_line "$(head_sha)" error "Could not read Qodo's review; see the workflow run")
if [ "$GATE_RC" -eq 1 ] && [ "$(gate_posts)" = "$g11_want" ] && grep -qF 'could not read Qodo' "$FX/gate.err"; then
  report "g11. a failed read of the review: error on the head, exit 1" 0
else
  report "g11. a failed read of the review: error on the head, exit 1" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g12. The status cannot be set: exit 1, naming the commit.
pr_case g12 other plain
gate_setup
touch "$FX/gh-fail-status"
fx_pull open true someone
gate "$CASE" "$gate_now" --pr 24
if [ "$GATE_RC" -eq 1 ] && grep -qF "error: could not set the qodo-findings status on $(head_sha)" "$FX/gate.err"; then
  report "g12. a status that cannot be posted: exit 1, naming the commit" 0
else
  report "g12. a status that cannot be posted: exit 1, naming the commit" 1 "rc $GATE_RC: $(cat "$FX/gate.err")"
fi

# g13. Usage: no --pr, a non-numeric --pr, and --fetch with no value. Each exits 1 with the usage
# line and makes no gh call.
pr_case g13 other plain
gate_setup
g13_ok=1
# shellcheck disable=SC2086 # the argument lists are word-split on purpose
for g13_args in "" "--pr x" "--pr 24 --fetch"; do
  gate "$CASE" "$gate_now" $g13_args
  if [ "$GATE_RC" -ne 1 ] || ! grep -qxF 'usage: scripts/qodo-gate.sh --pr N [--fetch REMOTE]' "$FX/gate.err" \
    || [ -s "$FX/gh-calls.log" ]; then
    g13_ok=0
  fi
done
if [ "$g13_ok" -eq 1 ]; then
  report "g13. usage: no --pr, a non-numeric one, or --fetch with no value: exit 1, no gh call" 0
else
  report "g13. usage: no --pr, a non-numeric one, or --fetch with no value: exit 1, no gh call" 1 "$(cat "$FX/gate.err")"
fi

# g14. qodo-status.sh reports an open count that is neither a number nor unknown: the gate stops
# (exit 1) and posts nothing. The case's copy of qodo-status.sh is replaced by a stub.
pr_case g14 other plain
gate_setup
fx_pull open false someone
g14_head=$(head_sha)
cat > "$CASE/scripts/qodo-status.sh" <<STUB
#!/usr/bin/env bash
printf 'head: %s\nreview: none\nreviewed: none\nopen: weird\nstatus: settled\n' "$g14_head"
STUB
gate "$CASE" "$gate_now" --pr 24
if [ "$GATE_RC" -eq 1 ] && [ -z "$(gate_posts)" ] && grep -qF 'reported open: weird' "$FX/gate.err"; then
  report "g14. an open count that is neither a number nor unknown: exit 1, no POST" 0
else
  report "g14. an open count that is neither a number nor unknown: exit 1, no POST" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g15. --fetch REMOTE reaches qodo-status.sh. The case's copy records its arguments and reports no
# review, so the gate posts pending.
pr_case g15 other plain
gate_setup
fx_pull open false someone
g15_head=$(head_sha)
cat > "$CASE/scripts/qodo-status.sh" <<STUB
#!/usr/bin/env bash
echo "\$*" > "$FX/qs-args.log"
printf 'head: %s\nreview: none\nreviewed: none\nopen: none\nstatus: no-review\n' "$g15_head"
exit 4
STUB
gate "$CASE" "$gate_now" --pr 24 --fetch origin
g15_want=$(post_line "$(head_sha)" pending "Qodo has not reviewed this PR yet")
if [ "$GATE_RC" -eq 0 ] && [ "$(cat "$FX/qs-args.log")" = "--pr 24 --fetch origin" ] && [ "$(gate_posts)" = "$g15_want" ]; then
  report "g15. --fetch REMOTE is passed to qodo-status.sh" 0
else
  report "g15. --fetch REMOTE is passed to qodo-status.sh" 1 "rc $GATE_RC: $(cat "$FX/qs-args.log" 2>/dev/null) $(gate_posts)"
fi

# g16. The PR cannot be read (gh fails), or its head is not a commit SHA: exit 1, no POST.
pr_case g16 other plain
gate_setup
touch "$FX/gh-fail-pulls"
fx_pull open false someone
gate "$CASE" "$gate_now" --pr 24
g16a_ok=0
if [ "$GATE_RC" -eq 1 ] && [ -z "$(gate_posts)" ] && grep -qF 'could not read PR 24 with gh' "$FX/gate.err"; then g16a_ok=1; fi
rm -f "$FX/gh-fail-pulls"
jq -n '{state: "open", draft: false, user: {login: "someone"}, head: {sha: "not-a-sha"}}' > "$FX/pull.json"
gate "$CASE" "$gate_now" --pr 24
if [ "$g16a_ok" -eq 1 ] && [ "$GATE_RC" -eq 1 ] && [ -z "$(gate_posts)" ] && grep -qF 'no usable head SHA' "$FX/gate.err"; then
  report "g16. the PR cannot be read, or its head is not a SHA: exit 1, no POST" 0
else
  report "g16. the PR cannot be read, or its head is not a SHA: exit 1, no POST" 1 "a $g16a_ok rc $GATE_RC: $(cat "$FX/gate.err")"
fi

# g17. Qodo skipped the review as trivial, and the PR changes only files under deliveries/: success,
# saying Qodo skipped the review, with the review as target_url.
pr_case g17 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone 2
printf '%s\n' '[{"filename": "deliveries/2026-11-05-demo.md"}, {"filename": "deliveries/2026-11-05-demo/desktop.png"}]' > "$FX/pr-files.json"
gate "$CASE" "$gate_now" --pr 24
g17_want=$(post_line "$(head_sha)" success "Qodo skipped the review as trivial; this docs PR changes only deliveries/ (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g17_want" ]; then
  report "g17. a skipped review on a PR that changes only deliveries/: success, saying so" 0
else
  report "g17. a skipped review on a PR that changes only deliveries/: success, saying so" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g18. Qodo skipped the review and the PR also changes notes.txt: pending, saying Qodo skipped the
# review of this head, not success.
pr_case g18 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone 2
printf '%s\n' '[{"filename": "notes.txt"}, {"filename": "deliveries/x.md"}]' > "$FX/pr-files.json"
gate "$CASE" "$gate_now" --pr 24
g18_want=$(post_line "$(head_sha)" pending "Qodo skipped the review of this head as trivial; ask Qodo for a review, or merge knowing (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g18_want" ]; then
  report "g18. a skipped review on a PR that also changes notes.txt: pending, not success" 0
else
  report "g18. a skipped review on a PR that also changes notes.txt: pending, not success" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g19. A rename out of deliveries/ (deliveries/x.md, previous_filename scripts/x.sh) counts by its old
# path too: pending, not success.
pr_case g19 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone
printf '%s\n' '[{"filename": "deliveries/x.md", "previous_filename": "scripts/x.sh"}]' > "$FX/pr-files.json"
gate "$CASE" "$gate_now" --pr 24
g19_want=$(post_line "$(head_sha)" pending "Qodo skipped the review of this head as trivial; ask Qodo for a review, or merge knowing (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g19_want" ]; then
  report "g19. a rename out of scripts/ into deliveries/: pending, counted by its old path" 0
else
  report "g19. a rename out of scripts/ into deliveries/: pending, counted by its old path" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g20. Qodo skipped the review, and the PR's changed files cannot be read: an error on the head,
# exit 1 (rule 11), both when the call fails and when it returns an empty list.
pr_case g20 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone
g20_want=$(post_line "$(head_sha)" error "Could not list this PR's changed files; see the workflow run")
touch "$FX/pr-files.fail"
gate "$CASE" "$gate_now" --pr 24
g20a_ok=0
if [ "$GATE_RC" -eq 1 ] && [ "$(gate_posts)" = "$g20_want" ]; then g20a_ok=1; fi
rm -f "$FX/pr-files.fail"
printf '[]\n' > "$FX/pr-files.json"
gate "$CASE" "$gate_now" --pr 24
if [ "$g20a_ok" -eq 1 ] && [ "$GATE_RC" -eq 1 ] && [ "$(gate_posts)" = "$g20_want" ]; then
  report "g20. the changed files cannot be read, or are empty: error on the head, exit 1" 0
else
  report "g20. the changed files cannot be read, or are empty: error on the head, exit 1" 1 "a $g20a_ok rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g21. Qodo skipped the review, and the only changed file is deliveries-evil/x.md: pending, not
# success. The docs-PR test is a prefix on deliveries/ with its slash, so a sibling directory does not count.
pr_case g21 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone
printf '%s\n' '[{"filename": "deliveries-evil/x.md"}]' > "$FX/pr-files.json"
gate "$CASE" "$gate_now" --pr 24
g21_want=$(post_line "$(head_sha)" pending "Qodo skipped the review of this head as trivial; ask Qodo for a review, or merge knowing (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g21_want" ]; then
  report "g21. a skipped review on a PR that changes only deliveries-evil/: pending, not success" 0
else
  report "g21. a skipped review on a PR that changes only deliveries-evil/: pending, not success" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g22. Qodo skipped the review, the listed files are all docs, but the PR has 3 changed files: the
# list is not known to be whole, so pending, not success (pulls/N/files caps at 3,000 files).
pr_case g22 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone 3
printf '%s\n' '[{"filename": "deliveries/2026-11-05-demo.md"}, {"filename": "deliveries/2026-11-05-demo/desktop.png"}]' > "$FX/pr-files.json"
gate "$CASE" "$gate_now" --pr 24
g22_want=$(post_line "$(head_sha)" pending "Qodo skipped the review as trivial and the PR's file list is incomplete; ask Qodo for a review (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g22_want" ]; then
  report "g22. a list with fewer files than changed_files: pending, saying the list is incomplete" 0
else
  report "g22. a list with fewer files than changed_files: pending, saying the list is incomplete" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g23. Qodo skipped the review, and the PR's changed-file count cannot be read (the call fails): an
# error on the head, exit 1 (rule 11), not a success on the list alone.
pr_case g23 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone 2
printf '%s\n' '[{"filename": "deliveries/2026-11-05-demo.md"}, {"filename": "deliveries/2026-11-05-demo/desktop.png"}]' > "$FX/pr-files.json"
touch "$FX/pull-24-read-2.fail"
gate "$CASE" "$gate_now" --pr 24
g23_want=$(post_line "$(head_sha)" error "Could not read this PR's changed-file count; see the workflow run")
if [ "$GATE_RC" -eq 1 ] && [ "$(gate_posts)" = "$g23_want" ]; then
  report "g23. the changed-file count cannot be read: error on the head, exit 1" 0
else
  report "g23. the changed-file count cannot be read: error on the head, exit 1" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g24. A docs file renamed within deliveries/ is one file: its two paths do not make the list look
# longer than the PR's changed_files (1), so success.
pr_case g24 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone 1
printf '%s\n' '[{"filename": "deliveries/x.md", "previous_filename": "deliveries/old.md"}]' > "$FX/pr-files.json"
gate "$CASE" "$gate_now" --pr 24
g24_want=$(post_line "$(head_sha)" success "Qodo skipped the review as trivial; this docs PR changes only deliveries/ (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g24_want" ]; then
  report "g24. a docs file renamed within deliveries/ counts once: success" 0
else
  report "g24. a docs file renamed within deliveries/ counts once: success" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g25. The PR's head changes between the status's head and the re-read (a push during the checks):
# no status is posted for this run, the line says so, and the gate exits 0 (rule 11).
pr_case g25 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone 2
printf '%s\n' '[{"filename": "deliveries/2026-11-05-demo.md"}, {"filename": "deliveries/2026-11-05-demo/desktop.png"}]' > "$FX/pr-files.json"
jq '.head.sha = "0123456789abcdef0123456789abcdef01234567"' "$FX/pull.json" > "$FX/pull-24-read-3.json"
gate "$CASE" "$gate_now" --pr 24
if [ "$GATE_RC" -eq 0 ] && [ -z "$(gate_posts)" ] && grep -qF 'the head changed during the check' "$FX/gate.out"; then
  report "g25. the head changed during the check: no POST, a line saying so, exit 0" 0
else
  report "g25. the head changed during the check: no POST, a line saying so, exit 0" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.out") $(cat "$FX/gate.err")"
fi

# g26. The head re-read fails: an error on the head, exit 1 (rule 11), not a success on the old head.
pr_case g26 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone 2
printf '%s\n' '[{"filename": "deliveries/2026-11-05-demo.md"}, {"filename": "deliveries/2026-11-05-demo/desktop.png"}]' > "$FX/pr-files.json"
touch "$FX/pull-24-read-3.fail"
gate "$CASE" "$gate_now" --pr 24
g26_want=$(post_line "$(head_sha)" error "Could not read this PR's head; see the workflow run")
if [ "$GATE_RC" -eq 1 ] && [ "$(gate_posts)" = "$g26_want" ]; then
  report "g26. the head re-read fails: error on the head, exit 1" 0
else
  report "g26. the head re-read fails: error on the head, exit 1" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g27. Qodo skipped the review, and the only changed file is deliveries/TEMPLATE.md: pending. The
# template is what every doc is built from, and nothing checks it (AGENTS.md rule 9).
pr_case g27 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone 1
printf '%s\n' '[{"filename": "deliveries/TEMPLATE.md"}]' > "$FX/pr-files.json"
gate "$CASE" "$gate_now" --pr 24
g27_want=$(post_line "$(head_sha)" pending "Qodo skipped the review of this head as trivial; ask Qodo for a review, or merge knowing (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g27_want" ]; then
  report "g27. a skipped review on a PR that changes only deliveries/TEMPLATE.md: pending, not success" 0
else
  report "g27. a skipped review on a PR that changes only deliveries/TEMPLATE.md: pending, not success" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g28. A doc renamed from deliveries/TEMPLATE.md: the old path counts, so pending, not success.
pr_case g28 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone 1
printf '%s\n' '[{"filename": "deliveries/x.md", "previous_filename": "deliveries/TEMPLATE.md"}]' > "$FX/pr-files.json"
gate "$CASE" "$gate_now" --pr 24
g28_want=$(post_line "$(head_sha)" pending "Qodo skipped the review of this head as trivial; ask Qodo for a review, or merge knowing (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g28_want" ]; then
  report "g28. a doc renamed from deliveries/TEMPLATE.md: pending, counted by its old path" 0
else
  report "g28. a doc renamed from deliveries/TEMPLATE.md: pending, counted by its old path" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g29. Qodo skipped the review, the listed files are all docs, but changed_files is not a number (null):
# pending, saying the list is incomplete. A count that cannot be read is not a match (AGENTS.md rules 8 and 11).
pr_case g29 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone null
printf '%s\n' '[{"filename": "deliveries/2026-11-05-demo.md"}]' > "$FX/pr-files.json"
gate "$CASE" "$gate_now" --pr 24
g29_want=$(post_line "$(head_sha)" pending "Qodo skipped the review as trivial and the PR's file list is incomplete; ask Qodo for a review (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g29_want" ]; then
  report "g29. a skipped review, docs-only list, changed_files not a number: pending, not success" 0
else
  report "g29. a skipped review, docs-only list, changed_files not a number: pending, not success" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

# g30. Qodo skipped the review, and the only changed file is deliveries/TEMPLATE.md.bak (one file, the
# count matches): success. The template rule matches the exact path deliveries/TEMPLATE.md, not a prefix.
pr_case g30 other plain
gate_setup
skipped_review_for "$(head_sha)" "$FX/review-skip.md"
fx_qodo "$FX/review-skip.md"
fx_pull open false someone 1
printf '%s\n' '[{"filename": "deliveries/TEMPLATE.md.bak"}]' > "$FX/pr-files.json"
gate "$CASE" "$gate_now" --pr 24
g30_want=$(post_line "$(head_sha)" success "Qodo skipped the review as trivial; this docs PR changes only deliveries/ (AGENTS.md rule 9)" "$gate_review_url")
if [ "$GATE_RC" -eq 0 ] && [ "$(gate_posts)" = "$g30_want" ]; then
  report "g30. a skipped review on a PR whose only file is deliveries/TEMPLATE.md.bak: success" 0
else
  report "g30. a skipped review on a PR whose only file is deliveries/TEMPLATE.md.bak: success" 1 "rc $GATE_RC: $(gate_posts) $(cat "$FX/gate.err")"
fi

if [ "$failures" -ne 0 ]; then
  echo "$failures case(s) failed (awk: $awk_bin)" >&2
  exit 1
fi
echo "all cases passed (awk: $awk_bin)"
