#!/bin/sh
# Who may call a function that builds a proof from its caller's word, or that changes a repository's
# files, is decided by the compiler here, not by grep: spacing, a line break or a function value cannot
# hide a call. Each rule names a function and the files that may call it (tests always may):
#   call     a Blood function: `blood show <fn> --callers` lists every function that names it,
#            called or passed as a value (callers inside std or other packages are theirs).
#   op       a service operation (std.sys.Fs.*), which --callers does not list one by one: a blood
#            rewrite .Replace preview, matched on the syntax tree, finds every call.
# Then the same check runs with each file of scripts/fixtures/callers/ copied into place (the calls
# the grep rules missed) and fails unless every one is reported.
set -u
cd "$(dirname "$0")/.."
fixtures=scripts/fixtures/callers

rules() {
  cat <<'RULES'
call bloodline.permit.operator ^pkg/bloodline/server/(auth|permit)\.blood$ only the auth layer mints a bloodline.permit.Permit.
call bloodline.permit.any ^pkg/bloodline/server/(auth|permit)\.blood$ only the auth layer mints a bloodline.permit.Permit.
call bloodline.permit.grant ^pkg/bloodline/server/(auth|permit)\.blood$ only the auth layer mints a bloodline.permit.Permit.
call bloodline.order.planned ^pkg/bloodline/land\.blood$ only the land planner records a bloodline.order.Planned, at the main position it read.
call bloodline.saved.sync_log ^pkg/bloodline/(durable/durable|mirror/derive)\.blood$ a LogSynced says the log is on disk through main: only the syncs that read main build one.
call bloodline.saved.sync_pack ^pkg/bloodline/unsynced\.blood$ a PackSynced says the pack is on disk through end: only the pack writer, which knows the end, builds one.
call bloodline.saved.published ^pkg/bloodline/mirror/(reuse|run)\.blood$ a PackPublished says a mirror pack is whole at its path: only the mirror's pack writer builds one.
call bloodline.saved.publish_pack ^pkg/bloodline/mirror/run\.blood$ a PackPublished says a mirror pack is whole at its path: only the mirror's pack writer builds one.
call bloodline.held.Locked.take ^pkg/bloodline/(repo|root)\.blood$ a Locked binds a lock on a fd to a directory: only opening a repository takes one, on its own log.
call bloodline.held.Writable.again ^pkg/bloodline/(derived|mirror/store|table/idtable|table/rows)\.blood$ a copy of a Writable proves the lock only while the Repo holding it is open: only the parts a Repo opens and closes with it copy one.
call bloodline.hosts.RootLock.take ^pkg/bloodline/root\.blood$ only opening the server root takes its lock.
call bloodline.hosts.RootLock.hosting ^pkg/bloodline/(root|server/serve)\.blood$ a Hosting is used only while its RootLock is held: only the code that holds and releases it builds one.
call bloodline.kept.keep ^apps/bl/(amend|status)\.blood$ a Kept says a file's bytes are kept under its id: only the client's keep step builds one.
call bloodline.durable.sync ^pkg/bloodline/repo\.blood$ a Synced is what reads may see: only the repository's log sync builds one.
call std.compress.zstd.Encoder.new ^pkg/bloodline/zip/lane\.blood$ only bloodline.zip.Compress.OnLane compresses, on a lane's own thread.
call std.compress.zstd.Encoder.with_dict ^pkg/bloodline/zip/lane\.blood$ only bloodline.zip.Compress.OnLane compresses, on a lane's own thread.
call std.compress.zstd.Encoder.with_options ^pkg/bloodline/zip/lane\.blood$ only bloodline.zip.Compress.OnLane compresses, on a lane's own thread.
call std.compress.zstd.compress ^pkg/bloodline/zip/lane\.blood$ only bloodline.zip.Compress.OnLane compresses, on a lane's own thread.
call std.compress.zstd.compress_into ^pkg/bloodline/zip/lane\.blood$ only bloodline.zip.Compress.OnLane compresses, on a lane's own thread.
call std.compress.zstd.compress_with_dict ^pkg/bloodline/zip/lane\.blood$ only bloodline.zip.Compress.OnLane compresses, on a lane's own thread.
call std.compress.zstd.compress_with_dict_options ^pkg/bloodline/zip/lane\.blood$ only bloodline.zip.Compress.OnLane compresses, on a lane's own thread.
call std.compress.zstd.compress_with_scratch ^pkg/bloodline/zip/lane\.blood$ only bloodline.zip.Compress.OnLane compresses, on a lane's own thread.
call std.compress.zstd.compress_with_scratch_into ^pkg/bloodline/zip/lane\.blood$ only bloodline.zip.Compress.OnLane compresses, on a lane's own thread.
call std.sys.Fs.write_durable ^(apps/bl/state|pkg/bloodline/(held/held|kept/kept|mirror/export|mirror/run|repack|root|saved/saved|server/used))\.blood$ a file written whole in a new place: repository files change only through bloodline.held.Writable or the writers listed in scripts/check-callers.sh.
call std.sys.Fs.write_durable_os ^$ a file written whole in a new place: repository files change only through bloodline.held.Writable or the writers listed in scripts/check-callers.sh.
call std.perf.now_ns ^$ std.perf.now_ns reads a clock without needs { std.sys.Clock }: a function that uses it looks pure and is not. Use std.sys.Clock.
op remove($a) ^(apps/bl/(clone|rebase|sync)|pkg/bloodline/(held/held|mirror/export|repack|table/idtable|pack|root|upload))\.blood$ a file removed in a new place: repository files are removed only through bloodline.held.Writable or the places listed in scripts/check-callers.sh.
op remove_os($a) ^$ a file removed in a new place: repository files are removed only through bloodline.held.Writable or the places listed in scripts/check-callers.sh.
op write($a,$b) ^$ a file written whole in a new place: repository files change only through bloodline.held.Writable or the writers listed in scripts/check-callers.sh.
op write_os($a,$b) ^$ a file written whole in a new place: repository files change only through bloodline.held.Writable or the writers listed in scripts/check-callers.sh.
op remove_tree($a) ^(pkg/bloodline/(held|hosts)/|apps/bl/) a repository file removed outside bloodline.held, or a repository directory outside bloodline.hosts: take a Writable or a Hosting and do it there.
op rename($a,$b) ^(pkg/bloodline/(held|hosts)/|apps/bl/) a repository file renamed outside bloodline.held, or a repository directory outside bloodline.hosts: take a Writable or a Hosting and do it there.
op rename_os($a,$b) ^(pkg/bloodline/(held|hosts)/|apps/bl/) a repository file renamed outside bloodline.held, or a repository directory outside bloodline.hosts: take a Writable or a Hosting and do it there.
op truncate($a,$b) ^(pkg/bloodline/held/|apps/bl/) a repository file cut outside bloodline.held: take a Writable and cut it with Writable.cut or cut_tail.
RULES
}

# Prints `file:line: fn -> message` for each call outside its rule's files.
violations() {
  calls=$(rules | awk '$1 == "call" { print $2 }')
  shown=$(blood show $calls --callers 2>&1) || { printf '%s\n' "$shown" | grep -E '^error'; echo "-> a rule names a function blood show cannot find: fix the rule"; return; }
  printf '%s\n' "$shown" | awk '
    /^callers of / { fn = $3; next }
    NF >= 2 && $NF ~ /\.blood:[0-9]+$/ { print fn " " $NF }
  ' > "$tmp/calls"
  rules | while read -r kind name allow message; do
    [ "$kind" = call ] || continue
    awk -v fn="$name" '$1 == fn { print $2 }' "$tmp/calls" | while read -r at; do
      file=${at%:*}
      case "$file" in *_tests.blood) continue ;; pkg/*|apps/*) ;; *) continue ;; esac
      printf '%s\n' "$file" | grep -qE "$allow" && continue
      echo "$at: $name -> $message"
    done
  done
  n=0
  printf 'Migration { rules: [\n' > "$tmp/ops.blood"
  rules | while read -r kind name allow message; do
    [ "$kind" = op ] || continue
    n=$((n + 1))
    args=${name#*(}
    printf '  .Replace { pattern: r#"std.sys.Fs.%s"#, to: r#"zz_callers_hit_%s(%s"# }\n' "$name" "$n" "$args" >> "$tmp/ops.blood"
    printf '%s %s %s\n' "$n" "$name" "$allow" >> "$tmp/ops"
  done
  printf '] }\n' >> "$tmp/ops.blood"
  blood rewrite "$tmp/ops.blood" --in pkg --in apps 2>&1 | awk '
    /^\+\+\+ / { file = $2; next }
    /^@@ / { split($2, o, ","); old = -o[1]; pend = ""; next }
    /^-/ { if (pend == "") pend = old; old++; next }
    /^\+/ {
      line = $0
      while (match(line, /zz_callers_hit_[0-9]+\(/)) {
        id = substr(line, RSTART + 15, RLENGTH - 16)
        print file " " (pend == "" ? old : pend) " " id
        line = substr(line, RSTART + RLENGTH)
      }
      next
    }
    { pend = ""; old++ }
  ' | while read -r file line id; do
    case "$file" in *_tests.blood) continue ;; esac
    set -- $(awk -v id="$id" '$1 == id { print $2, $3 }' "$tmp/ops")
    printf '%s\n' "$file" | grep -qE "$2" && continue
    message=$(rules | awk -v n="$id" '$1 == "op" { i++; if (i == n) { $1 = $2 = $3 = ""; sub(/^ +/, ""); print } }')
    echo "$file:$line: std.sys.Fs.${1%%(*} -> $message"
  done
}

tmp=$(mktemp -d)
placed=""
cleanup() { for f in $placed; do rm -f "$f"; done; rm -rf "$tmp"; }
trap cleanup EXIT
bad=0

found=$(violations)
if [ -n "$found" ]; then
  echo "$found"
  bad=1
fi

for fx in $(cd "$fixtures" && find . -name '*.blood' | sed 's#^\./##'); do
  [ -e "$fx" ] && { echo "$fx: a fixture would overwrite a real file"; exit 1; }
  cp "$fixtures/$fx" "$fx"
  placed="$placed $fx"
done
checked=$(blood check 2>&1) || { echo "$checked"; echo "-> a fixture in $fixtures does not compile, so it proves nothing"; exit 1; }
caught=$(violations)
for fx in $placed; do
  if ! printf '%s\n' "$caught" | grep -q "^$fx:"; then
    echo "$fx: this call outside its allowed files was not reported"
    bad=1
  fi
done
cleanup
placed=""
[ "$bad" -eq 0 ] && echo "ok: every listed call is in its allowed files, and all $(find "$fixtures" -name '*.blood' | wc -l | tr -d ' ') fixtures are caught"
exit $bad
