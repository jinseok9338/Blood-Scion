#!/bin/sh
# Fails if a line of scripts/perf-baselines.txt changed since BASE (a metric's baseline, the
# margin, the floor, the runner or the user count) and PR_BODY has no line
# `perf: <name> <old> -> <new>, <reason>` naming it, where <name> is the metric or the key.
# Usage: scripts/check-perf-baselines.sh BASE
set -u
cd "$(dirname "$0")/.."
file=scripts/perf-baselines.txt
old=$(git show "$1:$file" 2>/dev/null || true)
names=$( { printf '%s\n' "$old" | grep -vE '^(#|$)'; grep -vE '^(#|$)' "$file" 2>/dev/null; } | sort | uniq -u | awk '{ print $1 }' | sort -u)
[ -z "$names" ] && exit 0
body=$(printf '%s\n' "${PR_BODY:-}" | tr -d '\r')
bad=0
for n in $names; do
  if printf '%s\n' "$body" | grep -qE "^perf: *$(printf '%s' "$n" | sed 's/\./\\./g') +[^ ]+ *-> *[^ ]+ *, *[^ ]"; then
    echo "$n changed. Allowed by the PR body: $(printf '%s\n' "$body" | grep -E "^perf: *$(printf '%s' "$n" | sed 's/\./\\./g') " | head -1)"
  else
    echo "$file: $n changed since $1 and the PR body has no line: perf: $n <old> -> <new>, <reason>"
    bad=1
  fi
done
exit $bad
