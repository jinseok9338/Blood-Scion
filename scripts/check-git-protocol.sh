#!/bin/sh
# Serves a landed history over git's smart HTTP protocol (version 2) and reads it with real git,
# authenticated with a read token: git ls-remote lists HEAD, main, env/<name> and tags and never
# refs/bloodline/*; git clone and git clone --depth 1 pass git fsck --strict; after more lands,
# git fetch, git fetch --tags, git fetch --deepen and git fetch --unshallow follow; and every
# git log is, oldest first, the commits GET /git/sha/<N> answers. After bl export into the
# repository's git.export, a clone gets the stored pack as it is (its deltas show it) plus fresh
# objects after it, each once (git fsck with transfer.fsckObjects). Older protocols, pushes and
# requests without a token are refused.
# Usage: scripts/check-git-protocol.sh  (BLOODLINE_PROTOCOL_PORT changes the port, 18991)
set -eu
root=$(cd "$(dirname "$0")/.." && pwd)
port=${BLOODLINE_PROTOCOL_PORT:-18991}
url="http://127.0.0.1:$port"
tmp=$(mktemp -d)
pid=""
cleanup() { [ -n "$pid" ] && kill "$pid" 2>/dev/null; wait 2>/dev/null || true; rm -rf "$tmp"; }
trap cleanup EXIT
fail() { echo "check-git-protocol: $*" >&2; exit 1; }

cd "$root"
blood build bloodline_server.main --release -o "$tmp/bloodline-server" >/dev/null
blood build bl.main --release -o "$tmp/bl" >/dev/null

sha256() { printf %s "$1" | shasum -a 256 | cut -d' ' -f1; }
writer=bl_protocol_writer_token
reader=bl_protocol_reader_token
printf '%s write w 9999999999\n%s read r 9999999999\n' "$(sha256 $writer)" "$(sha256 $reader)" > "$tmp/tokens"
start() {
  BLOODLINE_TOKENS_FILE="$tmp/tokens" "$tmp/bloodline-server" "$tmp/repo" "$port" 2>>"$tmp/server.err" &
  pid=$!
  for _ in $(seq 1 200); do curl -s -o /dev/null "$url/health" && break; sleep 0.05; done
}
start

w() { curl -fsS -H "Authorization: Bearer $writer" "$@"; }
blob() { printf "$1" | w -X PUT --data-binary @- "$url/blobs"; }
land() {
  json="{\"parent\":\"$(w "$url/head")\",\"author\":\"Ann <ann@example.com>\",\"message\":\"$1\",\"time\":$2,\"changes\":[$3]}"
  id=$(w -X POST -H 'Content-Type: application/json' --data-binary "$json" "$url/changesets") || fail "commit refused: $json"
  w -X POST "$url/land/$id" >/dev/null || fail "land refused: $json"
}
tag() { w -X POST -H 'Content-Type: application/json' --data-binary "$1" "$url/tags" >/dev/null || fail "tag refused: $1"; }
point() { w -X POST -H 'Content-Type: application/json' --data-binary "{\"at\":\"$2\",\"why\":\"check\"}" "$url/env/$1" >/dev/null || fail "pointer move refused"; }
sha() { w "$url/git/sha/$1"; }
shas() { n=1; while s=$(w "$url/git/sha/$n" 2>/dev/null); do echo "$s"; n=$((n + 1)); done; }
g() { git -c "http.extraHeader=Authorization: Bearer $reader" -c protocol.version=2 -c transfer.fsckObjects=true "$@"; }

# check DIR: git finds DIR clean and the history of its main, oldest first, is what /git/sha answers
# from position FIRST (1 unless given).
check() {
  git -C "$1" fsck --strict --full >/dev/null 2>&1 || { git -C "$1" fsck --strict --full; fail "git fsck --strict failed on $1"; }
  git -C "$1" log --reverse --format=%H "${3:-HEAD}" > "$tmp/got"
  shas | tail -n "+${2:-1}" > "$tmp/want"
  cmp -s "$tmp/got" "$tmp/want" || { diff "$tmp/got" "$tmp/want" || true; fail "git log of $1 is not what /git/sha answers"; }
}

sub=fedcba9876543210fedcba9876543210fedcba98
land 'files, an executable, a symlink and nested directories\n' 1700000001 \
  "{\"path\":\"README\",\"blob\":\"$(blob 'hello\n')\"},{\"path\":\"bin/run\",\"blob\":\"$(blob '#!/bin/sh\necho hi\n')\",\"exec\":true},{\"path\":\"link\",\"blob\":\"$(blob 'README')\",\"kind\":\"Symlink\"},{\"path\":\"a/b/c/deep.txt\",\"blob\":\"$(blob 'deep\n')\"}"
land 'a deletion and a submodule\n' 1700000002 "{\"path\":\"a/b/c/deep.txt\"},{\"path\":\"vendor/lib\",\"kind\":{\"Gitlink\":{\"commit\":\"$sub\"}}}"
land 'README back to the first bytes\n' 1700000003 "{\"path\":\"README\",\"blob\":\"$(blob 'hello again\n')\"},{\"path\":\"src/x.txt\",\"blob\":\"$(blob 'hello\n')\"}"
tag '{"name":"v1","at":"main@1","note":{"tagger":{"name":"Ann <ann@example.com>","time":1700000100,"tz":"+0900"},"message":"first\n"}}'
tag '{"name":"v2","at":"main@2"}'
point prod main@2

g ls-remote "$url" > "$tmp/refs"
cut -f2 "$tmp/refs" | tr '\n' ' ' > "$tmp/names"
[ "$(cat "$tmp/names")" = "HEAD refs/heads/env/prod refs/heads/main refs/tags/v1 refs/tags/v1^{} refs/tags/v2 " ] || fail "ls-remote lists $(cat "$tmp/names")"
! grep -q refs/bloodline "$tmp/refs" || fail "ls-remote lists refs/bloodline"
grep -q "^$(sha 1)	refs/tags/v1^{}$" "$tmp/refs" || fail "v1 does not peel to main@1"
grep -q "^$(sha 2)	refs/heads/env/prod$" "$tmp/refs" || fail "env/prod is not main@2"
[ -z "$(g ls-remote "$url" 'refs/bloodline/*')" ] || fail "a refs/bloodline pattern matched"

g clone -q "$url" "$tmp/full"
check "$tmp/full"
[ "$(git -C "$tmp/full" cat-file -t v1)" = tag ] || fail "v1 is not an annotated tag"
[ "$(git -C "$tmp/full" rev-parse v1^{commit} v2 origin/env/prod | tr '\n' ' ')" = "$(sha 1) $(sha 2) $(sha 2) " ] || fail "tags or env/prod name the wrong commits"
[ "$(git -C "$tmp/full" ls-tree HEAD vendor/lib | cut -f1)" = "160000 commit $sub" ] || fail "vendor/lib is not a gitlink"
[ "$(git -C "$tmp/full" cat-file blob HEAD:link)" = README ] || fail "link does not point at README"

g clone -q --depth 1 "$url" "$tmp/shallow"
check "$tmp/shallow" 3
[ "$(cat "$tmp/shallow/.git/shallow")" = "$(sha 3)" ] || fail "the shallow clone is not shallow at main@3"

land 'more one\n' 1700000004 "{\"path\":\"more/one.txt\",\"blob\":\"$(blob 'one\n')\"},{\"path\":\"bin/run\"}"
land 'more two\n' 1700000005 "{\"path\":\"more/two.txt\",\"blob\":\"$(blob 'two\n')\"}"
tag '{"name":"v3","at":"main@5","note":{"tagger":{"name":"Bo <bo@example.com>","time":1700000200,"tz":"-0700"},"message":"third\n"}}'
point prod main@4

g -C "$tmp/full" fetch -q origin
check "$tmp/full" 1 origin/main
[ "$(git -C "$tmp/full" rev-parse origin/env/prod)" = "$(sha 4)" ] || fail "fetch did not move env/prod to main@4"
g -C "$tmp/full" fetch -q --tags origin
[ "$(git -C "$tmp/full" rev-parse v3^{commit})" = "$(sha 5)" ] || fail "fetch --tags did not bring v3"
git -C "$tmp/full" fsck --strict --full >/dev/null 2>&1 || fail "git fsck --strict failed after fetch --tags"

g -C "$tmp/shallow" fetch -q origin
check "$tmp/shallow" 3 origin/main
g -C "$tmp/shallow" fetch -q --deepen 1 origin
check "$tmp/shallow" 2 origin/main
g -C "$tmp/shallow" fetch -q --unshallow origin
check "$tmp/shallow" 1 origin/main
[ ! -f "$tmp/shallow/.git/shallow" ] || fail "the unshallowed clone is still shallow"

g clone -q --depth 2 --branch env/prod "$url" "$tmp/prod"
git -C "$tmp/prod" fsck --strict --full >/dev/null 2>&1 || fail "git fsck --strict failed on a clone of env/prod"
[ "$(git -C "$tmp/prod" log --reverse --format=%H | tr '\n' ' ')" = "$(sha 3) $(sha 4) " ] || fail "a clone of env/prod at depth 2 is not main@3 and main@4"

notes() { seq -f 'line %g of a file every landing edits once' 1 60 | sed "s/^line $(($1 * 10)) .*/edited by landing $1/" | w -X PUT --data-binary @- "$url/blobs"; }
land 'notes one\n' 1700000006 "{\"path\":\"notes.txt\",\"blob\":\"$(notes 1)\"}"
land 'notes two\n' 1700000007 "{\"path\":\"notes.txt\",\"blob\":\"$(notes 2)\"}"
kill "$pid"; wait "$pid" 2>/dev/null || true
"$tmp/bl" export "$tmp/repo" "$tmp/repo/git.export" >/dev/null
start
land 'notes back, README again\n' 1700000008 "{\"path\":\"notes.txt\",\"blob\":\"$(notes 1)\"},{\"path\":\"again.txt\",\"blob\":\"$(blob 'hello\n')\"}"
g clone -q "$url" "$tmp/reused"
check "$tmp/reused"
git verify-pack -v "$tmp"/reused/.git/objects/pack/*.idx | grep -q '^chain length = ' || fail "the clone did not get the stored pack's deltas"

! git ls-remote "$url" >/dev/null 2>&1 || fail "git read without a token"
g -c protocol.version=0 ls-remote "$url" 2>"$tmp/v0" && fail "protocol version 0 was served"
grep -q "protocol version 2 only" "$tmp/v0" || fail "protocol version 0 was not told why: $(cat "$tmp/v0")"
g -C "$tmp/full" push -q origin HEAD:refs/heads/x 2>/dev/null && fail "a push was taken"
echo "check-git-protocol: clone, clone --depth 1, fetch, fetch --tags, --deepen, --unshallow and ls-remote over protocol v2 match /git/sha for $(shas | wc -l | tr -d ' ') commits, git fsck --strict clean"
