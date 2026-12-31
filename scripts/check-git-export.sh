#!/bin/sh
# Exports a landed history with bl export and checks it with real git: git fsck --strict is clean,
# and git log lists, oldest first, the commits GET /git/sha/<N> answers for every main position.
# The history has files, an executable, a symlink, nested directories, deletions, a gitlink, a committer in
# another zone, a signed commit and a message that is not UTF-8. A second export after more
# landings, each editing one line of the same file, must add one pack that stores the later
# versions of that file as deltas and pass the same checks, and a fresh export of the whole history
# must name the same main.
# Usage: scripts/check-git-export.sh  (BLOODLINE_EXPORT_PORT changes the port, 18990)
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
port=${BLOODLINE_EXPORT_PORT:-18990}
url="http://127.0.0.1:$port"
tmp=$(mktemp -d)
pid=""
cleanup() { [ -n "$pid" ] && kill "$pid" 2>/dev/null; wait 2>/dev/null || true; rm -rf "$tmp"; }
trap cleanup EXIT
fail() { echo "check-git-export: $*" >&2; exit 1; }

cd "$root"
blood build bloodline_server.main --release -o "$tmp/bloodline-server" >/dev/null
blood build bl.main --release -o "$tmp/bl" >/dev/null

start() {
  "$tmp/bloodline-server" "$tmp/repo" "$port" 2>>"$tmp/server.err" &
  pid=$!
  for _ in $(seq 1 200); do curl -s -o /dev/null "$url/health" && return; sleep 0.05; done
  cat "$tmp/server.err"; fail "the server did not start"
}
stop() { kill "$pid"; wait "$pid" 2>/dev/null || true; pid=""; }

# blob FORMAT: stores the bytes printf FORMAT makes and prints their id.
blob() { printf "$1" | curl -fsS -X PUT --data-binary @- "$url/blobs"; }

# notes N: stores 60 lines of which line 10*N reads differently, and prints their id.
notes() { seq -f 'line %g of a file every landing edits once' 1 60 | sed "s/^line $(($1 * 10)) .*/edited by landing $1/" | curl -fsS -X PUT --data-binary @- "$url/blobs"; }

# land MESSAGE TIME CHANGES [EXTRA]: lands one changeset on main by Ann.
land() {
  head=$(curl -fsS "$url/head")
  json="{\"parent\":\"$head\",\"author\":\"Ann <ann@example.com>\",\"message\":\"$1\",\"time\":$2,\"changes\":[$3]${4:-}}"
  id=$(curl -fsS -X POST -H 'Content-Type: application/json' --data-binary "$json" "$url/changesets") || fail "commit refused: $json"
  curl -fsS -X POST "$url/land/$id" >/dev/null || fail "land refused: $json"
}

# shas: every main position's commit, oldest first, as GET /git/sha/<N> answers.
shas() {
  n=1
  while sha=$(curl -fsS "$url/git/sha/$n" 2>/dev/null); do echo "$sha"; n=$((n + 1)); done
}

# check DIR WANT: git finds DIR clean and its main's history is WANT, oldest first.
check() {
  git -C "$1" fsck --strict --full || fail "git fsck --strict failed on $1"
  git -C "$1" log --reverse --format=%H main > "$tmp/got"
  cmp -s "$tmp/got" "$2" || { diff "$tmp/got" "$2"; fail "git log of $1 is not what /git/sha answers"; }
}

start
readme=$(blob 'hello\n'); run=$(blob '#!/bin/sh\necho hi\n'); deep=$(blob 'deep\n'); target=$(blob 'README')
sub=fedcba9876543210fedcba9876543210fedcba98
land 'files, an executable, a symlink and nested directories\n' 1700000001 \
  "{\"path\":\"README\",\"blob\":\"$readme\"},{\"path\":\"bin/run\",\"blob\":\"$run\",\"exec\":true},{\"path\":\"link\",\"blob\":\"$target\",\"kind\":\"Symlink\"},{\"path\":\"a/b/c/deep.txt\",\"blob\":\"$deep\"}"
land 'deletions, a submodule, and a committer in another zone\n' 1700000002 \
  "{\"path\":\"README\"},{\"path\":\"a/b/c/deep.txt\"},{\"path\":\"vendor/lib\",\"kind\":{\"Gitlink\":{\"commit\":\"$sub\"}}}" \
  ",\"author_tz\":\"-0700\",\"committer\":{\"name\":\"Bo <bo@example.com>\",\"time\":1700000100,\"tz\":\"+0530\"}"
sig='-----BEGIN PGP SIGNATURE-----\n\niQEzBAABCAAdFiEE0000000000000000000000000000000000000000\n=abcd\n-----END PGP SIGNATURE-----'
land 'signed\n' 1700000003 "{\"path\":\"signed.txt\",\"blob\":\"$(blob 'signed\n')\"}" \
  ",\"git\":{\"sha\":\"0123456789abcdef0123456789abcdef01234567\",\"headers\":[{\"name\":\"gpgsig\",\"value\":\"$sig\"}]}"
land 'caf?\n' 1700000004 "{\"path\":\"latin1.txt\",\"blob\":\"$(blob 'caf\351\n')\"}" \
  ",\"git\":{\"sha\":\"89abcdef0123456789abcdef0123456789abcdef\",\"raw_message\":\"636166e90a\"}"
shas > "$tmp/want"
stop
[ "$(wc -l < "$tmp/want" | tr -d ' ')" -eq 4 ] || fail "main should have 4 positions: $(cat "$tmp/want")"

"$tmp/bl" export "$tmp/repo" "$tmp/out.git"
check "$tmp/out.git" "$tmp/want"
git -C "$tmp/out.git" ls-tree -r main > "$tmp/tree"
grep -q "^100755 blob .*	bin/run$" "$tmp/tree" || fail "bin/run is not executable: $(cat "$tmp/tree")"
grep -q "^120000 blob .*	link$" "$tmp/tree" || fail "link is not a symlink: $(cat "$tmp/tree")"
grep -q "^160000 commit $sub	vendor/lib$" "$tmp/tree" || fail "vendor/lib is not a gitlink to $sub: $(cat "$tmp/tree")"
[ "$(git -C "$tmp/out.git" cat-file blob main:link)" = README ] || fail "link does not point at README"
git -C "$tmp/out.git" cat-file commit main~1 | grep -q '^gpgsig -----BEGIN PGP SIGNATURE-----' || fail "the signed commit lost its gpgsig header"
git -C "$tmp/out.git" cat-file commit main | tail -c 5 | od -An -tx1 | tr -d ' \n' | grep -qx 636166e90a || fail "the message bytes are not the ones imported"
git -C "$tmp/out.git" cat-file commit main~2 | grep -q '^committer Bo <bo@example.com> 1700000100 +0530$' || fail "the committer is not Bo in +0530"

start
for i in 1 2 3; do
  gone=""
  [ "$i" -eq 1 ] && gone=",{\"path\":\"bin/run\"}"
  land "more $i\\n" $((1700000010 + i)) "{\"path\":\"more/m$i.txt\",\"blob\":\"$(blob "more $i\\n")\"},{\"path\":\"notes.txt\",\"blob\":\"$(notes "$i")\"}$gone"
done
shas > "$tmp/want"
stop
"$tmp/bl" export "$tmp/repo" "$tmp/out.git"
check "$tmp/out.git" "$tmp/want"
packs=$(ls "$tmp/out.git/objects/pack" | grep -c '\.pack$')
[ "$packs" -eq 2 ] || fail "the second export should add one pack, found $packs"
git -C "$tmp/out.git" verify-pack -v "objects/pack/pack-$(tail -1 "$tmp/want").idx" > "$tmp/verify"
for rev in main main~1; do
  id=$(git -C "$tmp/out.git" rev-parse "$rev:notes.txt")
  awk -v id="$id" '$1 == id && NF == 7' "$tmp/verify" | grep -q . || { cat "$tmp/verify"; fail "notes.txt at $rev is not stored as a delta"; }
done
"$tmp/bl" export "$tmp/repo" "$tmp/out.git" | grep -q 'main@7..main@7: 0 objects' || fail "an export with nothing new wrote something"

"$tmp/bl" export "$tmp/repo" "$tmp/whole.git"
check "$tmp/whole.git" "$tmp/want"
echo "check-git-export: $(wc -l < "$tmp/want" | tr -d ' ') commits exported in 2 packs, git fsck --strict clean, ids match /git/sha"
