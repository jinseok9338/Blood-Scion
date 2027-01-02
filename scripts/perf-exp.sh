#!/bin/sh
# Experiment for #441: raw per-sample timings of scripts/perf.py on a runner, 3 fresh servers, plus a disk fsync probe.
set -u
root=$(cd "$(dirname "$0")/.." && pwd)
out=${1:-$root/perf-exp}
mkdir -p "$out"
tmp=$(mktemp -d)
cd "$root"
blood build bloodline_server.main --release -o "$tmp/bloodline-server" >/dev/null || exit 1
df -T "$tmp" > "$out/df.txt"; nproc >> "$out/df.txt"; uname -r >> "$out/df.txt"
vmstat -t 1 > "$out/vmstat.txt" & vm=$!
for n in 0 1 2; do
  op=$(python3 -c 'import secrets; print(secrets.token_hex(24))')
  mkdir "$tmp/$n"
  echo "$(printf %s "$op" | sha256sum | cut -d' ' -f1) operator root $(( $(date +%s) + 86400 * 30 ))" > "$tmp/$n/tokens"
  BLOODLINE_TOKENS_FILE=$tmp/$n/tokens BLOODLINE_RATE=1000000 "$tmp/bloodline-server" "$tmp/$n/root" $((18980 + n)) 2>/dev/null & pid=$!
  for _ in $(seq 1 200); do curl -s -o /dev/null "http://127.0.0.1:$((18980 + n))/health" && break; sleep 0.05; done
  echo "start $n $(date +%s.%N)" >> "$out/marks.txt"
  PERF_DUMP=$out/samples-$n.txt PERF_UPLOAD_N=${PERF_UPLOAD_N:-1500} python3 scripts/perf.py "http://127.0.0.1:$((18980 + n))" "$op" 10000 | tee "$out/got-$n.txt"
  kill "$pid"; wait "$pid" 2>/dev/null
  rm -rf "$tmp/$n"
done
python3 - "$tmp" "$out/fsync.txt" <<'P'
import os, sys, time
d, o = sys.argv[1], open(sys.argv[2], "w")
fd = os.open(os.path.join(d, "probe"), os.O_WRONLY | os.O_CREAT | os.O_APPEND)
t0 = time.perf_counter()
for i in range(3000):
    t = time.perf_counter(); os.write(fd, os.urandom(4096)); os.fsync(fd)
    o.write(f"{i} {t - t0:.4f} {(time.perf_counter() - t) * 1000:.4f}\n")
P
kill $vm
