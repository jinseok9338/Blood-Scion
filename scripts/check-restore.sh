#!/bin/sh
# Restore rehearsal for the backup order in the README, over two repositories. Lands a history in
# acme/web, then one in default/main through bl; copies each repository (format, then log, then
# blobs.pack, and acme/web's store) while a writer keeps landing in default/main, starts a second
# server on the copies and fails unless it serves a main of default/main the first server had, no
# older than the one it had when the copy began, and acme/web's main, with every file on both
# reading back byte for byte. Then it copies default/main in the wrong order (blobs.pack before log)
# and fails unless the same check catches that copy.
# With BLOODLINE_PG_URL and BLOODLINE_S3_* set (as CI does under scripts/test-services.sh), every
# server keeps its log and blobs there too: acme/web is then restored from its format and store
# files alone, so its log and blobs must come back from its own key in the stores, and the
# wrong-order copy is not checked, since the stores make up what it lacks.
# Usage: scripts/check-restore.sh  (BLOODLINE_RESTORE_COMMITS, BLOODLINE_RESTORE_PORT change the defaults;
# the script uses that port and the next two)
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
commits=${BLOODLINE_RESTORE_COMMITS:-200}
port=${BLOODLINE_RESTORE_PORT:-18996}
tmp=$(mktemp -d)
pids=""
cleanup() { touch "$tmp/stop"; for p in $pids; do kill "$p" 2>/dev/null || true; done; wait 2>/dev/null || true; rm -rf "$tmp"; }
trap cleanup EXIT
fail() { echo "check-restore: $*" >&2; exit 1; }
sha() { if command -v sha256sum >/dev/null; then sha256sum "$@"; else shasum -a 256 "$@"; fi }
began=$(date +%s)

cd "$root"
blood build bloodline_server.main --release -o "$tmp/bloodline-server" >/dev/null
blood build bl.main --release -o "$tmp/bl" >/dev/null

serve() {
  "$tmp/bloodline-server" "$1" "$2" 2>>"$tmp/server.err" &
  pids="$pids $!"
  for _ in $(seq 1 200); do curl -s -o /dev/null "http://127.0.0.1:$2/health" && return; sleep 0.05; done
  cat "$tmp/server.err"; fail "the server on $1 did not start"
}

land_forever() {
  cd "$tmp/work"
  n=0
  while [ ! -e "$tmp/stop" ]; do
    mkdir -p "src/d$((n % 7))"
    awk -v n="$n" 'BEGIN { for (i = 0; i < 200; i++) printf "commit %d line %d\n", n, i }' > "src/d$((n % 7))/f$((n % 40)).txt"
    [ $((n % 9)) -eq 0 ] && rm -f "src/d$(((n + 3) % 7))/f$(((n + 11) % 40)).txt"
    if ! "$tmp/bl" commit -m "change $n" >/dev/null || ! "$tmp/bl" land >/dev/null; then touch "$tmp/writer.failed"; return 1; fi
    printf '%s\n' "$(curl -fsS "http://127.0.0.1:$port/r/default/main/head")" >> "$tmp/heads"
    n=$((n + 1))
  done
}

external=""
[ -n "${BLOODLINE_PG_URL:-}" ] && [ -n "${BLOODLINE_S3_BUCKET:-}" ] && external=yes

landings() { wc -l < "$tmp/heads" | tr -d ' '; }
wait_lands() {
  want=$(($(landings) + $1))
  waited=0
  while [ "$(landings)" -lt "$want" ]; do
    [ -e "$tmp/writer.failed" ] && fail "the writer failed: $(cat "$tmp/writer.log")"
    waited=$((waited + 1))
    [ "$waited" -gt 3000 ] && fail "nothing landed for 60 s"
    sleep 0.02
  done
}

check() {
  url="http://127.0.0.1:$1/r/default/main"
  head=$(curl -fsS "$url/head") || return 1
  at=$(grep -n -x "$head" "$tmp/heads" | cut -d: -f1)
  from=$(grep -n -x "$start" "$tmp/heads" | cut -d: -f1)
  [ -n "$at" ] || { echo "$2: main $head is not one the first server had"; return 1; }
  [ "$at" -ge "$from" ] || { echo "$2: main is landing $at, older than landing $from at backup time"; return 1; }
  curl -fsS "$url/log" | jq -r '.[].id' > "$tmp/$2.log" || return 1
  awk -v n="$at" 'NR <= n { a[NR] = $0 } END { for (i = n; i > n - 100 && i > 0; i--) print a[i] }' "$tmp/heads" > "$tmp/$2.want-log"
  cmp -s "$tmp/$2.log" "$tmp/$2.want-log" || { echo "$2: /log differs from the first server's history"; return 1; }
  curl -fsS "$url/list/main" > "$tmp/$2.list" || return 1
  curl -fsS "http://127.0.0.1:$port/r/default/main/list/$head" > "$tmp/$2.want-list" || return 1
  cmp -s "$tmp/$2.list" "$tmp/$2.want-list" || { echo "$2: the files on main differ from the first server's at $head"; return 1; }
  "$tmp/bl" clone "$url" "$tmp/$2.clone" >/dev/null || { echo "$2: bl clone failed"; return 1; }
  jq -r '.[] | "\(.blob)  \(.path)"' "$tmp/$2.list" > "$tmp/$2.sums"
  (cd "$tmp/$2.clone" && sha -c --quiet "$tmp/$2.sums") || { echo "$2: a cloned file does not match its blob id"; return 1; }
  files=$(jq length "$tmp/$2.list")
  got=$(cd "$tmp/$2.clone" && find . -type f ! -path './.bl/*' | wc -l | tr -d ' ')
  [ "$got" -eq "$files" ] || { echo "$2: the clone has $got files, main lists $files"; return 1; }
  echo "$2: main is landing $at of $(landings) (landing $from when the copy began); $files files read back"
  same_web "$1" "$2"
}

same_web() {
  url="http://127.0.0.1:$1/r/acme/web"
  [ "$(curl -fsS "$url/head")" = "$web_head" ] || { echo "$2: acme/web's main is not the one landed"; return 1; }
  curl -fsS "$url/list/main" > "$tmp/$2.web.list" || return 1
  cmp -s "$tmp/$2.web.list" "$tmp/web.want-list" || { echo "$2: the files on acme/web's main differ"; return 1; }
  "$tmp/bl" clone "$url" "$tmp/$2.web.clone" >/dev/null || { echo "$2: bl clone of acme/web failed"; return 1; }
  jq -r '.[] | "\(.blob)  \(.path)"' "$tmp/$2.web.list" > "$tmp/$2.web.sums"
  (cd "$tmp/$2.web.clone" && sha -c --quiet "$tmp/$2.web.sums") || { echo "$2: a cloned file of acme/web does not match its blob id"; return 1; }
  echo "$2: acme/web's main and its $(jq length "$tmp/$2.web.list") files read back"
}

mkdir -p "$tmp/root" "$tmp/good/repos/default/main" "$tmp/good/repos/acme/web" "$tmp/bad/repos/default/main"
repo="$tmp/root/repos/default/main"
web="$tmp/root/repos/acme/web"
serve "$tmp/root" "$port"
export USER=ci
"$tmp/bl" repo create "http://127.0.0.1:$port" acme/web >/dev/null
"$tmp/bl" clone "http://127.0.0.1:$port/r/acme/web" "$tmp/webwork" >/dev/null
(cd "$tmp/webwork" && for n in $(seq 1 20); do
  mkdir -p "w$((n % 3))" && printf 'web %d\n' "$n" > "w$((n % 3))/f$((n % 7)).txt"
  "$tmp/bl" commit -m "web $n" >/dev/null && "$tmp/bl" land >/dev/null || exit 1
done) || fail "landing in acme/web failed"
web_head=$(curl -fsS "http://127.0.0.1:$port/r/acme/web/head")
curl -fsS "http://127.0.0.1:$port/r/acme/web/list/main" > "$tmp/web.want-list"
"$tmp/bl" clone "http://127.0.0.1:$port/r/default/main" "$tmp/work" >/dev/null
: > "$tmp/heads"
land_forever > "$tmp/writer.log" 2>&1 &
writer=$!
pids="$pids $writer"
wait_lands "$commits"

start=$(curl -fsS "http://127.0.0.1:$port/r/default/main/head")
cp "$repo/format" "$tmp/good/repos/default/main/"
cp "$repo/log" "$tmp/good/repos/default/main/"
wait_lands 2
cp "$repo/blobs.pack" "$tmp/good/repos/default/main/"
if [ -n "$external" ]; then
  cp "$web/format" "$web/store" "$tmp/good/repos/acme/web/"
else
  cp "$web/format" "$web/log" "$web/blobs.pack" "$web/store" "$tmp/good/repos/acme/web/"
fi

cp "$repo/format" "$tmp/bad/repos/default/main/"
cp "$repo/blobs.pack" "$tmp/bad/repos/default/main/"
wait_lands 2
cp "$repo/log" "$tmp/bad/repos/default/main/"
cp -R "$tmp/good/repos/acme" "$tmp/bad/repos/"
touch "$tmp/stop"
wait "$writer" || fail "the writer failed: $(cat "$tmp/writer.log")"

serve "$tmp/good" $((port + 1))
check $((port + 1)) restored || fail "the copy taken in the documented order does not restore"
if [ -n "$external" ]; then
  echo "wrong-order copy not checked: the stores hold what it lacks"
  echo "restore rehearsal passed in $(($(date +%s) - began)) s"
  exit 0
fi
serve "$tmp/bad" $((port + 2))
if caught=$(check $((port + 2)) wrong-order 2>&1); then fail "a copy with blobs.pack taken before log restored cleanly, so this check cannot tell"; fi
echo "wrong-order copy caught as it should be: $(printf '%s\n' "$caught" | tail -1)"
echo "restore rehearsal passed in $(($(date +%s) - began)) s"
