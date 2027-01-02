#!/bin/sh
# Times the hot paths of a release server (scripts/perf.py: directory reads as the operator and as a
# user token at 10,000 users, uploads of 4 KiB and 256 KiB, land, /head, a pointer move) and fails if
# a metric's p50 or p90 is slower than scripts/perf-baselines.txt allows: more than its margin (percent)
# plus its floor (ms) above the baseline. A slow metric is timed once more on a fresh server and
# fails only if both runs are slow (the faster of the two counts), so one hiccup of the runner does
# not fail a PR. Uploads are timed in rounds and the fastest round counts. Their p90 is a disk
# sync's tail, so it is not judged when the runner's own 4 KiB fsync p99 (disk.fsync, timed around
# the uploads) was above the file's disk limit in every run: that disk, not the code, sets it. The
# baselines and margins are measured on the runner the file names; elsewhere (PERF_REPORT=1) it
# only reports.
# Usage: scripts/check-perf.sh  (PERF_PORT changes the port, 18980, and the next one)
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
base=$root/scripts/perf-baselines.txt
port=${PERF_PORT:-18980}
tmp=$(mktemp -d)
pid=""
cleanup() { [ -n "$pid" ] && kill "$pid" 2>/dev/null; rm -rf "$tmp"; }
trap cleanup EXIT
cd "$root"
blood build bloodline_server.main --release -o "$tmp/bloodline-server" >/dev/null || exit 1
users=$(awk '$1 == "users" { print $2 }' "$base")

# measure N OUT: a fresh root and server on port+N, timed by scripts/perf.py into OUT.
measure() {
  op=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
  mkdir "$tmp/$1"
  echo "$(printf %s "$op" | python3 -c 'import hashlib, sys; print(hashlib.sha256(sys.stdin.buffer.read()).hexdigest())') operator root $(( $(date +%s) + 86400 * 30 ))" > "$tmp/$1/tokens"
  BLOODLINE_TOKENS_FILE=$tmp/$1/tokens BLOODLINE_RATE=1000000 "$tmp/bloodline-server" "$tmp/$1/root" $((port + $1)) 2>/dev/null &
  pid=$!
  for _ in $(seq 1 200); do curl -s -o /dev/null "http://127.0.0.1:$((port + $1))/health" && break; sleep 0.05; done
  python3 scripts/perf.py "http://127.0.0.1:$((port + $1))" "$op" "$users" "$tmp/$1" > "$2" || { echo "scripts/perf.py failed"; exit 1; }
  kill "$pid"; wait "$pid" 2>/dev/null; pid=""
}

# judge GOT...: checks the faster p50 and p90 of each metric over the GOT files against the baselines.
judge() {
  awk '
    FILENAME == ARGV[1] && $1 == "margin" { m50 = $2; m90 = $3; next }
    FILENAME == ARGV[1] && $1 == "floor" { floor = $2; next }
    FILENAME == ARGV[1] && $1 == "disk" { disk = $2; next }
    FILENAME == ARGV[1] && $1 !~ /^(#|runner|users)/ && NF == 3 { b50[$1] = $2; b90[$1] = $3; next }
    FILENAME == ARGV[1] { next }
    { if (!($1 in g50) || $2 < g50[$1]) g50[$1] = $2; if (!($1 in g90) || $3 < g90[$1]) g90[$1] = $3 }
    END {
      noisy = ("disk.fsync" in g90) && g90["disk.fsync"] > disk
      if (noisy) printf "note: upload.* p90 not judged: the quietest 4 KiB fsync p99 of the runs was %.3f ms, above %s\n", g90["disk.fsync"], disk
      for (k in g50) {
        if (k ~ /^disk\./) continue
        if (!(k in b50)) { print k ": no baseline in scripts/perf-baselines.txt"; bad = 1; continue }
        l50 = b50[k] * (1 + m50 / 100) + floor; l90 = b90[k] * (1 + m90 / 100) + floor
        if (g50[k] > l50) { printf "%s: p50 %.3f ms is above %.3f (baseline %s, +%s%% +%s ms)\n", k, g50[k], l50, b50[k], m50, floor; bad = 1 }
        if (g90[k] > l90 && !(noisy && k ~ /^upload\./)) { printf "%s: p90 %.3f ms is above %.3f (baseline %s, +%s%% +%s ms)\n", k, g90[k], l90, b90[k], m90, floor; bad = 1 }
      }
      for (k in b50) if (!(k in g50)) { print k ": has a baseline but scripts/perf.py did not time it"; bad = 1 }
      exit bad
    }' "$base" "$@"
}

measure 0 "$tmp/got0"
cat "$tmp/got0"
[ "${PERF_REPORT:-0}" = 1 ] && { echo "report only"; exit 0; }
judge "$tmp/got0" > "$tmp/slow0" && { cat "$tmp/slow0"; echo "ok: every metric within its baseline"; exit 0; }
cat "$tmp/slow0"
echo "timing again on a fresh server:"
measure 1 "$tmp/got1"
cat "$tmp/got1"
judge "$tmp/got0" "$tmp/got1" && { echo "ok: every metric within its baseline on the second run"; exit 0; }
echo "-> slower than scripts/perf-baselines.txt allows in both runs. If that is intended, change the baseline and say why in the PR body: perf: <metric> <old> -> <new>, <reason>"
exit 1
