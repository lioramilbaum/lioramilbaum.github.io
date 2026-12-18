#!/usr/bin/env bash
# Docker test for snapshot-site.sh: it must reject a page that the browser sees as 404.
# Needs Docker, network, python3 and curl.
# Prints one line per case and exits 1 if any case fails. Set AWK to test another
# awk (default: awk).
set -euo pipefail

awk_bin=${AWK:-awk}
root=$(cd "$(dirname "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/test-snapshot-site.XXXXXX")
trap 'rm -rf "$tmp"' EXIT
failures=0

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

command -v docker >/dev/null 2>&1 || { echo "error: docker is needed" >&2; exit 1; }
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
