# Helpers of scripts/check-git-conformance.sh. Each case runs in its own folder, with its own
# repository and server.
port=${BLOODLINE_CONFORMANCE_PORT:-18990}
url="http://127.0.0.1:$port/r/default/main"
# The first repository of the server's root ./srv, where bl export reads it.
repo=srv/repos/default/main
pid=""
auth=""
reader=""
fail() { echo "$*" >&2; exit 1; }

# setup: builds the server and bl, and makes git read no configuration of this machine. Git's
# automatic maintenance is off: with git 2.56.1 (CI's git; 2.50 did not) a fetch leaves it
# repacking the clone in the background, and a fsck that runs meanwhile finds its .tmp- pack gone (#258).
setup() {
  tmp=$(mktemp -d)
  trap 'rm -rf "$tmp"' EXIT
  (cd "$root" && blood build bloodline_server.main --release -o "$tmp/bloodline-server" >/dev/null && blood build bl.main --release -o "$tmp/bl" >/dev/null)
  bl="$tmp/bl"
  export HOME="$tmp/home" GIT_CONFIG_NOSYSTEM=1 LC_ALL=C
  export GIT_AUTHOR_NAME=Ann GIT_AUTHOR_EMAIL=ann@example.com GIT_AUTHOR_DATE='1700000000 +0000'
  export GIT_COMMITTER_NAME=Ann GIT_COMMITTER_EMAIL=ann@example.com GIT_COMMITTER_DATE='1700000000 +0000'
  mkdir "$HOME"
  git config --global init.defaultBranch main
  git config --global protocol.file.allow always
  git config --global advice.detachedHead false
  git config --global maintenance.auto false
}

# serve [TOKENS]: serves the root ./srv, made if new, with the tokens file TOKENS if given.
serve() {
  if [ -n "${1:-}" ]; then BLOODLINE_TOKENS_FILE=$1 "$tmp/bloodline-server" "$PWD/srv" "$port" 2>>server.err &
  else "$tmp/bloodline-server" "$PWD/srv" "$port" 2>>server.err &
  fi
  pid=$!
  for _ in $(seq 1 200); do curl -s -o /dev/null "$url/health" && return; sleep 0.05; done
  cat server.err; fail "the server did not start"
}
halt() { if [ -n "$pid" ]; then kill "$pid"; wait "$pid" 2>/dev/null || true; pid=""; fi; }

# api ARGS: curl, with the token $auth if set.
api() { if [ -n "$auth" ]; then curl -fsS -H "Authorization: Bearer $auth" "$@"; else curl -fsS "$@"; fi; }
# may_read ORG...: makes user r, lets it read every repository of each ORG, and sets $reader to a
# token the server issues r for a day, reading those orgs.
may_read() {
  base=${url%/r/default/main}
  curl -fsS -o /dev/null -X POST -H "Authorization: Bearer $admin" -H 'content-type: application/json' -d '{"name":"r"}' "$base/users"
  scopes=""
  for o in "$@"; do
    curl -fsS -o /dev/null -X PUT -H "Authorization: Bearer $admin" "$base/orgs/$o/roles/users/r?role=read"
    scopes="$scopes${scopes:+,}{\"at\":\"$o\",\"role\":\"read\"}"
  done
  reader=$(curl -fsS -X POST -H "Authorization: Bearer $admin" -H 'content-type: application/json' -d "{\"days\":1,\"scopes\":[$scopes]}" "$base/users/r/tokens" | sed 's/.*"token":"\([^"]*\)".*/\1/')
  case "$reader" in bl_*) ;; *) fail "no token was issued for r";; esac
}
# g ARGS: git over protocol v2, checking every object it receives, with the token $reader if set.
g() {
  if [ -n "$reader" ]; then git -c "http.extraHeader=Authorization: Bearer $reader" -c protocol.version=2 -c transfer.fsckObjects=true "$@"
  else git -c protocol.version=2 -c transfer.fsckObjects=true "$@"
  fi
}
# shas: every main position's commit, oldest first, as GET /git/sha/<N> answers.
shas() { n=1; while s=$(api "$url/git/sha/$n" 2>/dev/null); do echo "$s"; n=$((n + 1)); done; }
# sha N: main@N's commit.
sha() { api "$url/git/sha/$1"; }
# line REPO [REV]: the first-parent commits of REV (HEAD), oldest first.
line() { git -C "$1" rev-list --first-parent --reverse "${2:-HEAD}"; }
# import REPO [REV]: bl import of REPO's first-parent history up to REV (HEAD), as $auth.
import() { BL_TOKEN=$auth "$bl" import "$1" "$url" --rev "${2:-HEAD}" > import.out 2>&1 || { cat import.out; fail "bl import $1 failed"; }; }
# commit MESSAGE: commits everything in the current folder with real git.
commit() { git add -A && git commit -q --allow-empty -m "$1"; }

# same_history DIR WANT [REV]: git finds DIR clean, and REV's (HEAD's) first-parent history, oldest
# first, is the list in file WANT.
same_history() {
  git -C "$1" fsck --strict --full > fsck.out 2>&1 || { cat fsck.out; fail "git fsck --strict --full failed on $1"; }
  git -C "$1" log --first-parent --reverse --format=%H "${3:-HEAD}" > got
  cmp -s got "$2" || { diff got "$2" || true; fail "the history of $1 is not $2"; }
}

# same_objects A REV_A B REV_B: git ls-tree -r and git cat-file -p give the same bytes for both.
same_objects() {
  git -C "$1" ls-tree -r "$2" > tree.a; git -C "$3" ls-tree -r "$4" > tree.b
  cmp -s tree.a tree.b || { diff tree.a tree.b || true; fail "git ls-tree -r differs: $1 $2, $3 $4"; }
  git -C "$1" cat-file -p "$2" > object.a; git -C "$3" cat-file -p "$4" > object.b
  cmp -s object.a object.b || { diff object.a object.b || true; fail "git cat-file -p differs: $1 $2, $3 $4"; }
}

# kinds DIR: every path of the checkout DIR, outside .git, as a directory, symlink, executable or file.
kinds() {
  (cd "$1" && {
    find . -name .git -prune -o -type d -print | sed 's/^/dir /'
    find . -name .git -prune -o -type l -print | sed 's/^/symlink /'
    find . -name .git -prune -o -type f -perm -u+x -print | sed 's/^/exec /'
    find . -name .git -prune -o -type f ! -perm -u+x -print | sed 's/^/file /'
  } | sort)
}

# same_checkout A B: the checkouts A and B hold the same paths, kinds, modes, bytes and link targets.
same_checkout() {
  kinds "$1" > kinds.a; kinds "$2" > kinds.b
  cmp -s kinds.a kinds.b || { diff kinds.a kinds.b || true; fail "checked-out paths or modes differ: $1, $2"; }
  diff -r --no-dereference -x .git "$1" "$2" > checkout.diff 2>&1 || { head -20 checkout.diff; fail "checked-out bytes differ: $1, $2"; }
}

# roundtrip SRC: imports SRC's first-parent history into a new server, then GET /git/sha, a git
# clone and a bl export each hold exactly SRC's commits, trees and objects, and a checkout of the
# clone is a checkout of SRC. So is a clone served from that export, stored as the repository's
# git.export. Leaves the clones in ./clone and ./reused, SRC's in ./plain, the export in ./out.git.
roundtrip() {
  serve
  import "$1"
  line "$1" > want
  shas > mirrored
  cmp -s mirrored want || { diff mirrored want || true; fail "GET /git/sha does not give the commits $1 has"; }
  g clone -q "$url" clone
  same_history clone want
  same_objects "$1" HEAD clone HEAD
  git clone -q --no-local "$1" plain
  same_checkout plain clone
  halt
  "$bl" export "$repo" out.git > /dev/null
  same_history out.git want main
  same_objects "$1" HEAD out.git main
  "$bl" export "$repo" "$repo"/git.export > /dev/null
  serve
  g clone -q "$url" reused
  same_history reused want
  same_checkout plain reused
  halt
}
