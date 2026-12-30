#!/bin/sh
# Fails if this tree has fewer contracts, linear types, pkg/verify uses or allocation checks
# than BASE, unless PR_BODY has a line `contract-ratchet: <reason>`.
# Usage: scripts/check-ratchet.sh BASE
set -eu
base=$1
count() {
  rev=$1 pattern=$2 paths=$3
  if [ "$rev" = . ]; then
    git grep -h -o -E "$pattern" -- $paths 2>/dev/null | wc -l | tr -d ' '
  else
    git grep -h -o -E "$pattern" "$rev" -- $paths 2>/dev/null | wc -l | tr -d ' '
  fi
}
code="pkg/*.blood apps/*.blood :!*_tests.blood"
all="pkg/*.blood apps/*.blood"
dropped=""
for row in "requires|code|(^| )requires " "ensures|code|ensures \{" "linear|code|linear (struct|enum)" \
  "verify|all|verify\.[A-Za-z]" "budget|all|@budget\(" "heap_checks|all|std\.perf\.heap_(allocs|bytes)\("; do
  name=${row%%|*} rest=${row#*|}
  where=${rest%%|*} pattern=${rest#*|}
  [ "$where" = code ] && specs=$code || specs=$all
  was=$(count "$base" "$pattern" "$specs")
  now=$(count . "$pattern" "$specs")
  printf '%-12s %5s -> %5s\n' "$name" "$was" "$now"
  [ "$now" -lt "$was" ] && dropped="$dropped $name"
done
[ -z "$dropped" ] && exit 0
reason=$(printf '%s\n' "${PR_BODY:-}" | sed -n 's/^contract-ratchet: *\(..*\)$/\1/p' | head -1)
if [ -n "$reason" ]; then
  echo "dropped:$dropped. Allowed by the PR body: $reason"
  exit 0
fi
echo "Fewer$dropped than $base. Keep them, or say why in the PR body with a line: contract-ratchet: <reason>"
exit 1
