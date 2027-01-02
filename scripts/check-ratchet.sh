#!/bin/sh
# Fails if this tree has weaker contracts, fewer linear types, pkg/verify uses or allocation checks
# than BASE, unless PR_BODY has a line `contract-ratchet: <reason>`.
# Contracts are read from the compiler, not the text: `blood show --sig` of every function outside
# *_tests.blood gives its requires and ensures, each split into its top-level `&&` clauses
# (`true` counts as none). It fails when the clauses drop in number, or when a function in both
# trees lost a clause (a weaker predicate with the same count). Words in comments count for nothing.
# First it weakens three contracts in a copy of HEAD (scripts/fixtures/ratchet/weaken.sh, the
# audit's probe among them) and fails unless each is reported.
# Usage: scripts/check-ratchet.sh BASE
set -eu
base=$1
cd "$(dirname "$0")/.."
. scripts/lib/pr-body.sh
tmp=$(mktemp -d)
trees=""
cleanup() {
  for t in $trees; do git worktree remove --force "$t" >/dev/null 2>&1 || true; done
  rm -rf "$tmp"
}
trap cleanup EXIT

cat > "$tmp/clauses.awk" <<'AWK'
BEGIN { FS = "\t" }
function emit(name, kind, text, binder,   parts, n, i, c) {
  n = split_and(text, parts)
  for (i = 1; i <= n; i++) {
    c = parts[i]
    gsub(/[ \t]+/, "", c)
    while (c ~ /^\(.*\)$/ && balanced(substr(c, 2, length(c) - 2))) c = substr(c, 2, length(c) - 2)
    if (binder != "") c = rename(c, binder)
    if (c == "" || c == "true") continue
    print name "\t" kind "\t" c
  }
}
function balanced(s,   i, ch, d) {
  d = 0
  for (i = 1; i <= length(s); i++) {
    ch = substr(s, i, 1)
    if (ch == "(") d++
    if (ch == ")") { d--; if (d < 0) return 0 }
  }
  return d == 0
}
function rename(s, b,   out, pre, post) {
  out = ""
  while (match(s, "[A-Za-z0-9_.]*" b "[A-Za-z0-9_]*")) {
    pre = substr(s, 1, RSTART - 1); post = substr(s, RSTART, RLENGTH)
    out = out pre (post == b ? "$r" : post)
    s = substr(s, RSTART + RLENGTH)
  }
  return out s
}
function split_and(s, parts,   i, ch, d, q, n, start) {
  d = 0; q = 0; n = 0; start = 1
  for (i = 1; i <= length(s); i++) {
    ch = substr(s, i, 1)
    if (q) { if (ch == "\\") i++; else if (ch == "\"") q = 0; continue }
    if (ch == "\"") q = 1
    else if (ch ~ /[([{]/) d++
    else if (ch ~ /[)\]}]/) d--
    else if (d == 0 && substr(s, i, 2) == "&&") { parts[++n] = substr(s, start, i - start); start = i + 2; i++ }
  }
  parts[++n] = substr(s, start)
  return n
}
{
  name = $1; t = $2
  d = 0; q = 0; req = 0; ens = 0
  for (i = 1; i <= length(t); i++) {
    ch = substr(t, i, 1)
    if (q) { if (ch == "\\") i++; else if (ch == "\"") q = 0; continue }
    if (ch == "\"") q = 1
    else if (ch ~ /[([{]/) d++
    else if (ch ~ /[)\]}]/) d--
    else if (d == 0 && substr(t, i, 10) == " requires ") req = i + 10
    else if (d == 0 && substr(t, i, 10) == " ensures {") ens = i + 10
  }
  if (req) emit(name, "requires", substr(t, req, (ens ? ens - 10 : length(t) + 1) - req), "")
  if (ens) {
    body = substr(t, ens); sub(/}[ \t]*$/, "", body)
    arrow = index(body, "=>")
    binder = substr(body, 1, arrow - 1); gsub(/[ \t]/, "", binder)
    emit(name, "ensures", substr(body, arrow + 2), binder == "_" ? "" : binder)
  }
}
AWK

# clauses DIR OUT: OUT gets one `fn<TAB>requires|ensures<TAB>clause` line per contract clause in
# DIR, OUT.fns the functions there.
clauses() {
  (cd "$1" && blood pkg fetch > /dev/null)
  (cd "$1" && blood map --names --kind fn --json pkg apps) | jq -r '.[] | select(.file | test("_tests[.]blood$") | not) | .name' | sort -u > "$2.fns"
  (cd "$1" && blood show --sig --json $(cat "$2.fns")) | jq -r '.items[] | [.name, .text] | @tsv' | awk -f "$tmp/clauses.awk" | sort > "$2"
}

# counts DIR: `name count` rows.
counts() {
  printf 'requires %s\n' "$(grep -c '	requires	' "$2" || true)"
  printf 'ensures %s\n' "$(grep -c '	ensures	' "$2" || true)"
  for row in "linear|code|linear (struct|enum)" "verify|all|verify\.[A-Za-z]" "budget|all|@budget\(" "heap_checks|all|std\.perf\.heap_(allocs|bytes)\("; do
    name=${row%%|*} rest=${row#*|}
    where=${rest%%|*} pattern=${rest#*|}
    files=$(cd "$1" && find pkg apps -name '*.blood')
    [ "$where" = code ] && files=$(printf '%s\n' "$files" | grep -v '_tests\.blood$')
    n=$(cd "$1" && cat $files | grep -v -E '^[[:space:]]*//' | grep -o -E "$pattern" | wc -l | tr -d ' ')
    printf '%s %s\n' "$name" "$n"
  done
}

# compare OLD NEW: prints what NEW lost against OLD; exit 1 if anything.
compare() {
  counts "$1" "$tmp/c.$3.old" > "$tmp/n.$3.old"
  counts "$2" "$tmp/c.$3.new" > "$tmp/n.$3.new"
  lost=0
  while read -r name was; do
    now=$(awk -v n="$name" '$1 == n { print $2 }' "$tmp/n.$3.new")
    printf '%-12s %5s -> %5s\n' "$name" "$was" "$now"
    [ "$now" -lt "$was" ] && lost=1
  done < "$tmp/n.$3.old"
  comm -12 "$tmp/c.$3.old.fns" "$tmp/c.$3.new.fns" > "$tmp/f.both"
  awk -F '\t' 'NR == FNR { both[$1] = 1; next } both[$1]' "$tmp/f.both" "$tmp/c.$3.old" > "$tmp/k.old"
  gone=$(comm -23 "$tmp/k.old" "$tmp/c.$3.new")
  if [ -n "$gone" ]; then
    printf '%s\n' "$gone" | awk -F '\t' '{ print "lost: " $1 " " $2 " " $3 }'
    lost=1
  fi
  return $lost
}

tree() {
  git worktree add --detach --quiet "$tmp/$1" "$2"
  trees="$trees $tmp/$1"
}

tree base "$base"
clauses "$tmp/base" "$tmp/c.pr.old"
clauses . "$tmp/c.pr.new"

tree head HEAD
tree weak HEAD
sh scripts/fixtures/ratchet/weaken.sh "$tmp/weak"
clauses "$tmp/head" "$tmp/c.fx.old"
clauses "$tmp/weak" "$tmp/c.fx.new"
caught=$(compare "$tmp/head" "$tmp/weak" fx || true)
for fn in $(sed -n 's/^# caught: //p' scripts/fixtures/ratchet/weaken.sh); do
  printf '%s\n' "$caught" | grep -q "^lost: $fn " || {
    printf '%s\n' "$caught"
    echo "-> scripts/fixtures/ratchet/weaken.sh weakens $fn, and the ratchet did not see it."
    exit 1
  }
done
echo "ok: the ratchet sees each contract scripts/fixtures/ratchet/weaken.sh weakens"

compare "$tmp/base" . pr && exit 0
reason=$(pr_lines contract-ratchet | sed -n 's/^contract-ratchet: *\(..*\)$/\1/p' | head -1)
if [ -n "$reason" ]; then
  echo "Allowed by the PR body: $reason"
  exit 0
fi
echo "Weaker than $base. Keep them, or say why in the PR body with a line: contract-ratchet: <reason>"
exit 1
