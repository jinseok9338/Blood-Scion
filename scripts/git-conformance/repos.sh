# Cases of scripts/check-git-conformance.sh on one server of two repositories.

# Two repositories of one server, each imported from its own git history: git clone, git fetch
# after a bl land (what stands in for a push) and git ls-remote of each give what plain git gives
# of its own source, and never the other's commits. A deleted repository is served no more, and
# its name, made again, starts empty.
case_two_repos() {
  admin=bl_conformance_admin_token; reader=bl_conformance_reader_token
  printf '%s admin a 9999999999\n%s read r 9999999999\n' "$(printf %s $admin | shasum -a 256 | cut -d' ' -f1)" "$(printf %s $reader | shasum -a 256 | cut -d' ' -f1)" > tokens
  auth=$admin
  base=${url%/r/default/main}
  web="$base/r/acme/web"
  git init -q src; grow src 3
  git init -q other; echo other > other/o.txt; (cd other && commit "the other history"); grow other 2
  serve tokens; may_read default
  BL_TOKEN=$admin "$bl" repo create "$base" acme/web | grep -q "made acme/web" || fail "bl repo create did not make acme/web"
  may_read acme
  [ "$(BL_TOKEN=$reader "$bl" repo list "$base" | tr '\n' ' ')" = "acme/web default/main " ] || fail "bl repo list gives $(BL_TOKEN=$reader "$bl" repo list "$base")"
  ! BL_TOKEN=$reader "$bl" repo create "$base" acme/api 2> /dev/null || fail "a read token made a repository"
  import src
  BL_TOKEN=$auth "$bl" import other "$web" > import.out 2>&1 || { cat import.out; fail "bl import other failed"; }
  g clone -q "$url" bmain; git clone -q "file://$PWD/src" pmain
  g clone -q "$web" bweb; git clone -q "file://$PWD/other" pweb
  for r in main web; do
    git -C "b$r" fsck --strict --full > fsck.out 2>&1 || { cat fsck.out; fail "git fsck --strict --full failed on b$r"; }
    git -C "p$r" log --format=%H origin/main > want; git -C "b$r" log --format=%H origin/main > got
    cmp -s got want || { diff got want || true; fail "the clone of $r does not hold its own history"; }
    same_checkout "b$r" "p$r"
  done
  git -C bmain rev-list origin/main | sort > main.ids; git -C bweb rev-list origin/main | sort > web.ids
  [ -z "$(comm -12 main.ids web.ids)" ] || fail "the two repositories share commits"
  export USER='Ann <ann@example.com>'
  BL_TOKEN=$auth "$bl" clone "$web" wc > /dev/null
  echo landed > wc/landed.txt
  BL_TOKEN=$auth "$bl" commit -m "landed on web" wc > /dev/null; BL_TOKEN=$auth "$bl" land wc > /dev/null
  before=$(git -C bmain rev-parse origin/main)
  g -C bweb fetch -q origin; g -C bmain fetch -q origin
  [ "$(git -C bweb log -1 --format=%s origin/main)" = "landed on web" ] || fail "git fetch of web did not bring the land"
  [ "$(git -C bweb show origin/main:landed.txt)" = landed ] || fail "the land's file is not in web's main"
  [ "$(git -C bmain rev-parse origin/main)" = "$before" ] || fail "a land on web moved main of default/main"
  [ "$(g ls-remote "$web" refs/heads/main | cut -f1)" = "$(git -C bweb rev-parse origin/main)" ] || fail "ls-remote of web does not list its main"
  BL_TOKEN=$admin "$bl" repo delete "$base" acme/web | grep -q "deleted acme/web" || fail "bl repo delete did not delete acme/web"
  ! g ls-remote "$web" > /dev/null 2>&1 || fail "a deleted repository is still served"
  g ls-remote "$url" refs/heads/main | grep -q "$before" || fail "default/main changed when acme/web was deleted"
  BL_TOKEN=$admin "$bl" repo create "$base" acme/web > /dev/null || fail "acme/web was not made again"
  [ -z "$(g ls-remote "$web" refs/heads/main)" ] || fail "acme/web made again is not empty"
}
