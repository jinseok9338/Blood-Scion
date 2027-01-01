# Cases of scripts/check-git-conformance.sh on a server with tokens.

# code ARGS: the HTTP status curl gets.
code() { curl -s -o /dev/null -w '%{http_code}' "$@"; }
# issue USER SCOPE: a token the server issues USER for a day within SCOPE ("org", role read).
issue() {
  curl -fsS -X POST -H "Authorization: Bearer $admin" -H 'content-type: application/json' -d "{\"days\":1,\"scopes\":[{\"at\":\"$2\",\"role\":\"read\"}]}" "$base/users/$1/tokens" | sed 's/.*"token":"\([^"]*\)".*/\1/'
}
# id TOKEN: the id the server names TOKEN by.
tid() { printf 'bloodline token id %s' "$1" | shasum -a 256 | cut -c1-16; }
# basic TOKEN: an Authorization header carrying TOKEN as Basic's password.
basic() { echo "Authorization: Basic $(printf 'x:%s' "$1" | base64)"; }

# Real git reads a repository with a token sent the ways git sends one (a URL's password, a
# credential helper, a Bearer header), and is refused, with no prompt, without a token (401), with
# a wrong one (401), with a token of a user who may not read there (403), scoped elsewhere (403), of
# a disabled user (403), withdrawn (401), or past its expiry (401). A token withdrawn, or expiring,
# between git ls-remote and git fetch fails the fetch and leaves the clone as it was.
case_auth() {
  admin=bl_conformance_admin_token
  soon=bl_conformance_soon_token
  printf '%s operator a 9999999999\n' "$(printf %s $admin | shasum -a 256 | cut -d' ' -f1)" > tokens
  auth=$admin
  base=${url%/r/default/main}
  refs="$url/info/refs?service=git-upload-pack"
  export GIT_TERMINAL_PROMPT=0
  git init -q src; grow src 3
  serve tokens
  import src
  may_read default
  tok=$reader; reader=""
  line src > want
  git -c protocol.version=2 clone -q "http://x:$tok@${url#http://}" by-url
  git -c protocol.version=2 -c credential.helper= -c "credential.helper=!f() { echo username=x; echo password=$tok; }; f" clone -q "$url" by-helper
  git -c protocol.version=2 -c "http.extraHeader=Authorization: Bearer $tok" clone -q "$url" by-bearer
  for c in by-url by-helper by-bearer; do same_history $c want; done
  [ "$(code -H "$(basic "$tok")" "$refs")" = 200 ] || fail "Basic did not carry the token"
  BL_TOKEN=$admin "$bl" repo create "$base" acme/web > /dev/null
  for u in n d; do curl -fsS -o /dev/null -X POST -H "Authorization: Bearer $admin" -H 'content-type: application/json' -d "{\"name\":\"$u\"}" "$base/users"; done
  curl -fsS -o /dev/null -X PUT -H "Authorization: Bearer $admin" "$base/orgs/default/roles/users/d?role=read"
  none=$(issue n default); dis=$(issue d default)
  curl -fsS -o /dev/null -X POST -H "Authorization: Bearer $admin" "$base/users/d/disable?why=left"
  for c in "$refs  401" "$refs bl_wrong 401" "$refs $none 403" "$refs $dis 403" "$base/r/acme/web/info/refs?service=git-upload-pack $tok 403"; do
    set -- $c
    if [ $# -eq 2 ]; then got=$(code "$1"); want=$2; else got=$(code -H "$(basic "$2")" "$1"); want=$3; fi
    [ "$got" = "$want" ] || fail "$1 with ${2:-no token} answered $got, not $want"
  done
  ! git ls-remote "$url" > /dev/null 2>&1 || fail "git read without a token"
  ! git ls-remote "http://x:$none@${url#http://}" > /dev/null 2>&1 || fail "git read with a token of a user who may not read"
  before=$(git -C by-url rev-parse origin/main)
  git -C by-url ls-remote origin > /dev/null || fail "ls-remote before the withdrawal failed"
  grow src 1; import src
  curl -fsS -o /dev/null -X DELETE -H "Authorization: Bearer $admin" "$base/users/r/tokens/$(tid "$tok")?why=lost"
  ! git -C by-url fetch -q origin 2> fetch.err || fail "a fetch with a withdrawn token brought commits"
  [ "$(git -C by-url rev-parse origin/main)" = "$before" ] || fail "a refused fetch moved origin/main"
  git -C by-url fsck --strict --full > /dev/null 2>&1 || fail "a refused fetch left the clone broken"
  [ "$(code -H "$(basic "$tok")" "$refs")" = 401 ] || fail "a withdrawn token was let through"
  halt
  printf '%s operator s %s\n' "$(printf %s $soon | shasum -a 256 | cut -d' ' -f1)" "$(($(date +%s) + 4))" >> tokens
  serve tokens
  git -c protocol.version=2 clone -q "http://x:$soon@${url#http://}" by-soon
  before=$(git -C by-soon rev-parse origin/main)
  grow src 1; import src
  git -C by-soon ls-remote origin > /dev/null || fail "ls-remote before the expiry failed"
  sleep 5
  ! git -C by-soon fetch -q origin 2> fetch.err || fail "a fetch with an expired token brought commits"
  [ "$(git -C by-soon rev-parse origin/main)" = "$before" ] || fail "a refused fetch moved origin/main"
  git -C by-soon fsck --strict --full > /dev/null 2>&1 || fail "a refused fetch left the clone broken"
}
