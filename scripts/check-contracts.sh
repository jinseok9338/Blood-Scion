#!/bin/sh
# Fails when code says less than its signature: blood lint findings (advice included), and the
# rules below that a reader of the text can check. Each source line is read with a line that starts
# with `??` joined to the one before, and with `//` lines dropped; `in defer` means the line is
# inside a defer or errdefer statement (the statement starts there, or its block is still open).
# Failures turned into values, `?? <value>` and `try <expr>`, pass only when the compiler says the
# left side cannot fail (every function of that name in std, the deps and this workspace has no
# fails) or when scripts/defaults.txt lists the place with a reason. Test files are read for one
# rule only: no IoError made by hand, except stopped() in stopped_tests.blood and an IoError passed
# on with the fields it was caught with.
# Then the rules run on scripts/fixtures/contracts/ (the audit's bypasses), which must all be caught.
set -u
cd "$(dirname "$0")/.."
fixtures=scripts/fixtures/contracts
allow=scripts/defaults.txt
tmp=$(mktemp -d)
placed=""
cleanup() { for f in $placed; do rm -f "$f"; done; rm -rf "$tmp"; }
trap cleanup EXIT
bad=0

lint=$(blood lint 2>&1)
code=$?
if [ $code -ne 0 ] || echo "$lint" | grep -q 'lint\['; then
  echo "$lint" | grep 'lint\['
  echo "-> blood lint findings, advice included, fail here: an unused fails or needs is a signature that lies."
  echo
  bad=1
fi

{
  for ns in std http pg jwt html schedule tls; do blood map --sig --all "$ns" 2>/dev/null; done
  blood show --sig $(blood map --names --kind fn --json pkg apps | jq -r '.[].name') 2>/dev/null | sed 's/^/  /'
} | awk '
  / fn / {
    s = $0; sub(/\(.*/, "", s); sub(/<.*/, "", s); sub(/.* /, "", s)
    f = index($0, " fails {") > 0
    full[s] = f
    n = split(s, p, "."); name = p[n]
    if (f) fails[name] = 1; else if (!(name in fails)) fails[name] = 0
  }
  END { for (k in full) print k, full[k] }
  END { for (k in fails) print k, fails[k] }' > "$tmp/fails"

cat > "$tmp/lines.awk" <<'AWK'
function flush() { if (have) print file ":" at "\t" deferred "\t" text; have = 0 }
FNR == 1 { flush(); depth = 0 }
/^[[:space:]]*\/\// { next }
{
  line = $0
  if (have && (line ~ /^[[:space:]]*\?\?/ || text ~ /catch[[:space:]]*\{[[:space:]]*$/)) { text = text " " line; next }
  flush()
  starts = line ~ /^[[:space:]]*(defer|errdefer)([[:space:]{]|$)/
  deferred = (starts || depth > 0) ? 1 : 0
  if (starts || depth > 0) {
    o = gsub(/\{/, "{", line); c = gsub(/\}/, "}", line)
    depth += o - c
    if (depth < 0) depth = 0
  }
  have = 1; file = FILENAME; at = FNR; text = line
}
END { flush() }
AWK

cat > "$tmp/defaults.awk" <<'AWK'
BEGIN { FS = "\t"; while ((getline l < FAILS) > 0) { split(l, p, " "); if (index(p[1], ".")) full[p[1]] = p[2]; else fails[p[1]] = p[2] } }
function left_of(s,   i, c, d) {
  d = 0
  for (i = length(s); i >= 1; i--) {
    c = substr(s, i, 1)
    if (c ~ /[)\]}]/) d++
    else if (c ~ /[([{]/) { if (d == 0) break; d-- }
    else if (d == 0 && c == ",") break
    else if (d == 0 && c == "=" && substr(s, i - 1, 1) !~ /[=!<>]/ && substr(s, i + 1, 1) !~ /[=>]/) break
  }
  s = substr(s, i + 1)
  sub(/^[[:space:]]*(return|if|else|in|while)[[:space:]]+/, "", s)
  return s
}
function may_fail(l,   t, m, name, d, i, c) {
  t = l; sub(/[[:space:]]+$/, "", t)
  if (t ~ /\)\?$/ || t ~ /\?$/) return 0
  if (t !~ /\)$/) return (t ~ /(^|[^A-Za-z0-9_])try[[:space:]]/) ? 1 : 0
  if (t ~ /(^|[^A-Za-z0-9_])try[[:space:]]/) return 1
  m = t; d = 0
  for (i = length(m); i >= 1; i--) {
    c = substr(m, i, 1)
    if (c == ")") d++
    if (c == "(") { d--; if (d == 0) break }
  }
  m = substr(m, 1, i - 1); sub(/<[^<>]*>$/, "", m)
  if (match(m, /(^|[^A-Za-z0-9_.])[a-z][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)+$/)) {
    name = substr(m, RSTART, RLENGTH); sub(/^[^A-Za-z]/, "", name)
    if (name in full) return full[name]
    if (name ~ /\.[A-Z][A-Za-z0-9_]*\.[a-z_][A-Za-z0-9_]*$/) return 1
  }
  if (!match(m, /[A-Za-z_][A-Za-z0-9_]*$/)) return 1
  name = substr(m, RSTART, RLENGTH)
  return (name in fails) ? fails[name] : 1
}
function mask(s,   out, i, c, q) {
  out = ""; q = 0
  for (i = 1; i <= length(s); i++) {
    c = substr(s, i, 1)
    if (q) { if (c == "\\") { out = out "xx"; i++; continue } if (c == "\"") q = 0; else c = "x" }
    else if (c == "\"") q = 1
    out = out c
  }
  return out
}
$2 == 0 {
  t = $3; m = mask(t); off = 0
  while ((k = index(substr(m, off + 1), "??")) > 0) {
    k += off
    l = left_of(substr(t, 1, k - 1))
    r = substr(t, k + 2); sub(/^[[:space:]]+/, "", r)
    d = r; sub(/[[:space:],;]+.*$/, "", d); sub(/[)?}]+$/, "", d)
    off = k + 1
    if (d ~ /^(fail|\()/ || d == "") continue
    if (!may_fail(l)) continue
    key = l "??" d; gsub(/[[:space:]]/, "", key)
    print $1 "\t??\t" key
  }
  off = 0
  while (match(substr(m, off + 1), /(^|[^A-Za-z0-9_.])try[[:space:]]+[^{[:space:]]/)) {
    at = off + RSTART; off = off + RSTART + RLENGTH - 1
    rest = substr(t, at); sub(/^[^t]*/, "", rest)
    key = rest; gsub(/[[:space:]]/, "", key)
    if (m !~ /let _[^=]*= *try /) print $1 "\ttry\t" key
  }
}
AWK

rules() {
  find pkg apps -name '*.blood' -not -name '*_tests.blood' | sort | xargs awk -f "$tmp/lines.awk" > "$tmp/lines"
  awk -F '\t' '$2 == 0 && $3 ~ /\?\?[[:space:]]*\([[:space:]]*\)/ { print $1 ": " $3 "\n-> a failure dropped with ?? () outside defer cleanup: name the kinds you expect, or show it cannot happen with ensures.\n" }' "$tmp/lines"
  awk -F '\t' '$2 == 0 && $3 ~ /let _[^=]*=[[:space:]]*try[[:space:]]/ { print $1 ": " $3 "\n-> a try whose failure is thrown away: only defer and errdefer cleanup may do that.\n" }' "$tmp/lines"
  awk -F '\t' 'match($3, /catch[[:space:]]*\{[[:space:]]*_[[:space:]]*=>[[:space:]]*/) && substr($3, RSTART + RLENGTH) !~ /^(\?|fail([^A-Za-z0-9_]|$))/ { print $1 ": " $3 "\n-> a catch-all arm that turns any failure into a value: name the types, and pass the rest on with _ => ?.\n" }' "$tmp/lines"
  awk -F '\t' '$3 ~ /IoError[[:space:]]*\{[^}]*path:[[:space:]]*"[^"$]* [^"]*"/ { print $1 ": " $3 "\n-> a sentence in IoError.path: the path holds a path. Give the case its own failure type.\n" }' "$tmp/lines"
  awk -F '\t' '$3 ~ /fail[[:space:]]+(std\.sys\.)?IoError[[:space:]]*\{|std\.sys\.io\(/ { print $1 ": " $3 "\n-> an IoError made by hand: IoError is for a disk or network call that failed, passed on as it came. Give other cases their own failure type, or show one cannot happen with ensures.\n" }' "$tmp/lines"
  find pkg apps -name '*_tests.blood' -not -name 'stopped_tests.blood' | sort | xargs awk -f "$tmp/lines.awk" > "$tmp/tests"
  awk -F '\t' '$3 ~ /fail[[:space:]]+(std\.sys\.)?IoError[[:space:]]*\{|std\.sys\.io\(/ && $3 !~ /fail[[:space:]]+(std\.sys\.)?IoError[[:space:]]*\{[[:space:]]*(path,[[:space:]]*kind|kind,[[:space:]]*path)[[:space:]]*\}/ { print $1 ": " $3 "\n-> an IoError made by hand in a test: where only an IoError may pass (a CutSweepTarget step), fail with stopped() from stopped_tests.blood; elsewhere let the failure pass as its own type.\n" }' "$tmp/tests"
  awk -F '\t' '$1 ~ /^pkg\/bloodline\/server\/auth\.blood:/ && $3 ~ /name[[:space:]]*(==|!=)[[:space:]]*"/ { print $1 ": " $3 "\n-> access decided by a token name: add an Access variant instead.\n" }' "$tmp/lines"
  awk -v FAILS="$tmp/fails" -f "$tmp/defaults.awk" "$tmp/lines" | sort > "$tmp/found"
  grep -v -E '^(#|$)' "$allow" | awk -F '\t' '{ print $1 "\t" $2 "\t" $3 }' | sort > "$tmp/listed"
  awk -F '\t' 'FILENAME == ARGV[1] { ok[$1 "\t" $2 "\t" $3] = 1; next } { split($1, a, ":"); if (!ok[a[1] "\t" $2 "\t" $3]) print $1 ": " $2 " " $3 "\n-> a failure turned into a value (" $2 "): name the kinds you expect, or list the place in scripts/defaults.txt with why the default is right.\n" }' "$tmp/listed" "$tmp/found"
}

found=$(rules)
if [ -n "$found" ]; then
  echo "$found"
  bad=1
fi
stale=$(awk -F '\t' 'FILENAME == ARGV[1] { split($1, a, ":"); seen[a[1] "\t" $2 "\t" $3] = 1; next } !seen[$1 "\t" $2 "\t" $3] { print $1 ": " $2 " " $3 }' "$tmp/found" "$tmp/listed")
if [ -n "$stale" ]; then
  echo "$stale"
  echo "-> listed in scripts/defaults.txt but gone from the code: remove the line."
  bad=1
fi

for fx in $(cd "$fixtures" && find . -name '*.blood' | sed 's#^\./##'); do
  [ -e "$fx" ] && { echo "$fx: a fixture would overwrite a real file"; exit 1; }
  cp "$fixtures/$fx" "$fx"
  placed="$placed $fx"
done
checked=$(blood check 2>&1) || { echo "$checked"; echo "-> a fixture in $fixtures does not compile, so it proves nothing"; exit 1; }
caught=$(rules)
for fx in $placed; do
  if ! printf '%s\n' "$caught" | grep -q "^$fx:"; then
    echo "$fx: this failure turned into a value was not reported"
    bad=1
  fi
done

[ $bad -eq 0 ] && exit 0
echo "Signatures must say what the code does: see AGENTS.md (실패와 의존)."
exit 1
