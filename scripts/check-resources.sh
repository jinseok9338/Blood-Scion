#!/bin/sh
# Lands a fixed generated history through bl, then fails if the pack, the log, the derived tree or the server's
# memory grew past scripts/resources.txt. Memory is checked on Linux only (/proc): peak_kb is the
# server's peak while landing the history, index_kb what a restart on it holds beyond an empty one.
# Usage: scripts/check-resources.sh [--update]  (--update rewrites the baseline from this run)
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
baseline="$root/scripts/resources.txt"
commits=${BLOODLINE_RESOURCE_COMMITS:-1000}
port=${BLOODLINE_RESOURCE_PORT:-18999}
tmp=$(mktemp -d)
pid=""
cleanup() { [ -n "$pid" ] && kill "$pid" 2>/dev/null; rm -rf "$tmp"; }
trap cleanup EXIT

cd "$root"
blood build bloodline_server.main --release -o "$tmp/bloodline-server" >/dev/null
blood build bl.main --release -o "$tmp/bl" >/dev/null

serve() {
  "$tmp/bloodline-server" "$tmp/root" "$port" 2>"$tmp/server.err" &
  pid=$!
  for _ in $(seq 1 200); do curl -s -o /dev/null "http://127.0.0.1:$port/health" && return; sleep 0.05; done
  echo "server did not start"; cat "$tmp/server.err"; exit 1
}
mem() { if [ -r "/proc/$pid/status" ]; then awk -v k="$1:" '$1 == k { print $2 }' "/proc/$pid/status"; else echo 0; fi }
stop() { kill "$pid"; wait "$pid" 2>/dev/null || true; pid=""; }

mkdir -p "$tmp/root"
repo="$tmp/root/repos/default/main"
serve
empty=$(mem VmRSS)
export USER=ci
"$tmp/bl" clone "http://127.0.0.1:$port/r/default/main" "$tmp/work" >/dev/null
cd "$tmp/work"
mkdir -p src
awk 'BEGIN { for (i = 0; i < 1500; i++) printf "dep-%04d@%d.%d.%d integrity sha512-%08x%08x\n", i, i % 9, i % 31, i % 17, i * 2654435761 % 4294967296, i * 40503 % 4294967296 }' > deps.lock
for k in $(seq 0 39); do awk -v k="$k" 'BEGIN { for (i = 0; i < 80; i++) printf "module %d line %d value %d\n", k, i, (i * 7919 + k * 104729) % 1000003 }' > "src/m$k.txt"; done
n=0
while [ "$n" -lt "$commits" ]; do
  awk -v n="$n" '{ if ((NR * 31 + n * 17) % 300 == 0) sub(/@[0-9.]+/, "@" n "." NR % 7 ".0"); print }' deps.lock > deps.next && mv deps.next deps.lock
  for k in $((n % 40)) $(((n * 7 + 3) % 40)); do
    awk -v n="$n" '{ if (NR == (n * 13) % 80 + 1) print "edited by commit " n; else print }' "src/m$k.txt" > src/next && mv src/next "src/m$k.txt"
  done
  [ $((n % 25)) -eq 0 ] && echo "added by commit $n" > "src/new$n.txt"
  "$tmp/bl" commit -m "change $n" >/dev/null
  "$tmp/bl" land >/dev/null
  n=$((n + 1))
done
cd "$root"
peak=$(mem VmHWM)
stop
serve
index=$(($(mem VmRSS) - empty))
stop
pack=$(wc -c < "$repo/blobs.pack" | tr -d ' ')
log=$(wc -c < "$repo/log" | tr -d ' ')
derived=$(wc -c < "$repo/derived.pack" | tr -d ' ')
roots=$(wc -c < "$repo/derived.roots" | tr -d ' ')

if [ "${1:-}" = "--update" ]; then
  printf 'pack_bytes %s\nlog_bytes %s\nderived_bytes %s\nroots_bytes %s\npeak_kb %s\nindex_kb %s\n' "$pack" "$log" "$derived" "$roots" "$peak" "$index" > "$baseline"
  cat "$baseline"
  exit 0
fi

want() { awk -v k="$1" '$1 == k { print $2 }' "$baseline"; }
fail=0
check() {
  name=$1 got=$2 allow=$3
  base=$(want "$name")
  limit=$((base + base * allow / 100))
  if [ "$got" -gt "$limit" ]; then verdict="FAIL (over $limit)"; fail=1; else verdict=ok; fi
  printf '%-10s %12s  baseline %12s  +%s%% allowed  %s\n' "$name" "$got" "$base" "$allow" "$verdict"
}
check pack_bytes "$pack" 2
check log_bytes "$log" 2
check derived_bytes "$derived" 2
check roots_bytes "$roots" 2
if [ -r /proc/self/status ]; then
  check peak_kb "$peak" 20
  check index_kb "$index" 15
else
  echo "peak_kb, index_kb: not checked (no /proc on this system)"
fi
if [ "$fail" -ne 0 ]; then
  echo "Resource use grew. If that is intended, say why in the PR and run scripts/check-resources.sh --update on Linux."
  exit 1
fi
