#!/bin/sh
# The git conformance suite. Each case builds a history with real git or bl, puts it through
# Bloodline (bl import or bl land) and reads it back the two ways git tools do: bl export, and git
# clone or fetch over protocol v2. What comes back must be what real git makes of the same history,
# byte for byte: git fsck --strict --full clean, the same commits (git log --format=%H), trees
# (git ls-tree -r) and objects (git cat-file -p), and the same checked-out bytes and modes.
# A known difference is asserted as it is documented and printed as "reported", naming its issue.
# Usage: scripts/check-git-conformance.sh [CASE...]  (every case when none is named;
#        BLOODLINE_CONFORMANCE_PORT changes the port, 18990)
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
for f in lib history content import repos auth; do . "$root/scripts/git-conformance/$f.sh"; done
all="export export-return fetch tags-env bl-land attributes lfs-pointer submodule modes paths large-file import-linear old-mode non-utf8 two-repos auth"
setup
failed=""
for c in ${*:-$all}; do
  began=$(date +%s)
  set +e
  (set -e; mkdir "$tmp/$c"; cd "$tmp/$c"; trap halt EXIT; "case_$(echo "$c" | tr - _)") > "$tmp/$c.log" 2>&1
  status=$?
  set -e
  if [ "$status" -eq 0 ]; then
    echo "ok       $c ($(($(date +%s) - began)) s)"
    grep '^reported: ' "$tmp/$c.log" | sed 's/^/         /' || true
  else
    echo "FAILED   $c"
    sed 's/^/  | /' "$tmp/$c.log"
    failed="$failed $c"
  fi
done
[ -z "$failed" ] || { echo "check-git-conformance: failed:$failed" >&2; exit 1; }
echo "check-git-conformance: every case matches real git"
