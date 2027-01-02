# Cases of scripts/check-git-conformance.sh on how history is read: export, clone and fetch at
# every depth, tags and environment pointers, and landing with bl.

# grow REPO N: N more commits on REPO, each adding a file and editing one line of notes.txt.
grow() {
  for i in $(seq 1 "$2"); do
    k=$(($(git -C "$1" rev-list --count HEAD 2>/dev/null || echo 0) + 1))
    seq -f 'line %g of a file every commit edits once' 1 60 | sed "s/^line $((k % 60 + 1)) .*/edited by commit $k/" > "$1/notes.txt"
    echo "$k" > "$1/f$k.txt"
    git -C "$1" add -A; git -C "$1" commit -q -m "commit $k"
  done
}

# bl export adds one pack of what is new, storing a file's older versions as deltas against its
# newest; an export with nothing new writes nothing, and a fresh export of the whole history names
# the same commits.
# Exported into the repository's git.export, the stored pack goes to a clone as it is, deltas and
# all, with the commits landed after it.
case_export() {
  git init -q src; grow src 6
  serve; import src HEAD~3; halt
  "$bl" export "$repo" out.git > /dev/null
  line src HEAD~3 > want; same_history out.git want main
  serve; import src; halt
  "$bl" export "$repo" out.git > /dev/null
  line src > want; same_history out.git want main
  same_objects src HEAD out.git main
  [ "$(ls out.git/objects/pack | grep -c '\.pack$')" -eq 2 ] || fail "the second export did not add exactly one pack"
  git -C out.git verify-pack -v "objects/pack/pack-$(tail -1 want).idx" > verify
  for rev in main~1 main~2; do
    awk -v id="$(git -C out.git rev-parse "$rev:notes.txt")" '$1 == id && NF == 7' verify | grep -q . || fail "notes.txt at $rev is not a delta"
  done
  awk -v id="$(git -C out.git rev-parse main:notes.txt)" '$1 == id && NF == 5' verify | grep -q . || fail "notes.txt at main, its newest version in the pack, is not whole"
  "$bl" export "$repo" out.git | grep -q 'main@6..main@6: 0 objects' || fail "an export with nothing new wrote something"
  "$bl" export "$repo" whole.git > /dev/null
  same_history whole.git want main
  "$bl" export "$repo" "$repo"/git.export > /dev/null
  grow src 2; serve; import src; line src > want
  g clone -q "$url" reused; same_history reused want; same_objects src HEAD reused HEAD
  git verify-pack -v reused/.git/objects/pack/*.idx | grep -q '^chain length = ' || fail "the clone did not get the stored pack's deltas"
}

# A file and its directory going back to bytes an earlier export packed: each export packs only
# what no earlier pack holds, so a clone gets the three stored packs together, each object once
# (transfer.fsckObjects). A last pack as an older build wrote it (every object of its head, from
# git pack-objects), with no bloodline-disjoint, is not sent with the packs before it.
case_export_return() {
  git init -q src; mkdir src/d
  for v in one two one; do
    echo "$v" > src/d/x.txt; echo "$v" > src/top.txt; (cd src && commit "x is $v")
    serve; import src; halt
    "$bl" export "$repo" "$repo"/git.export > /dev/null
  done
  [ "$(ls "$repo"/git.export/objects/pack | grep -c '\.pack$')" -eq 3 ] || fail "three exports did not add three packs"
  line src > want; serve
  g clone -q "$url" reused 2> clone.err || { cat clone.err; fail "a clone of packs holding bytes a path went back to was refused"; }
  same_history reused want; same_objects src HEAD reused HEAD
  g clone -q --depth 1 "$url" shallow 2> clone.err || { cat clone.err; fail "a depth-1 clone sent from whole entries of the export's packs was refused"; }
  [ "$(git -C shallow rev-parse HEAD^{tree})" = "$(git -C src rev-parse HEAD^{tree})" ] || fail "a depth-1 clone from the export's packs has another tree"
  halt
  x=$repo/git.export; head=$(git -C "$x" rev-parse main)
  { echo "$head"; git -C "$x" rev-parse "$head^{tree}"; git -C "$x" ls-tree -r -t "$head" | awk '$2 != "commit" { print $3 }'; } | git -C "$x" pack-objects -q --delta-base-offset --stdout > older.pack
  rm "$x/objects/pack/pack-$head.idx" "$x/objects/pack/pack-$head.pack" "$x/bloodline-disjoint"
  mv older.pack "$x/objects/pack/pack-$head.pack"; git index-pack -o "$x/objects/pack/pack-$head.idx" "$x/objects/pack/pack-$head.pack" > /dev/null
  serve
  g clone -q "$url" older 2> clone.err || { cat clone.err; fail "a clone of packs an older build wrote, overlapping, was refused"; }
  same_history older want; same_objects src HEAD older HEAD
}

# git clone, clone --depth 1 and --depth 2, fetch, fetch --deepen and --unshallow, and ls-remote,
# with a read token: each has the commits plain git has for the same request. Requests without a
# token, older protocols and pushes are refused.
case_fetch() {
  admin=bl_conformance_admin_token
  printf '%s operator a 9999999999\n' "$(printf %s $admin | shasum -a 256 | cut -d' ' -f1)" > tokens
  auth=$admin
  git init -q src; grow src 3
  serve tokens; may_read default; import src
  for d in full 1 2; do
    depth=""; [ $d = full ] || depth="--depth $d"
    g clone -q $depth "$url" "b$d"; git clone -q $depth "file://$PWD/src" "p$d"
    alike "$d"
  done
  grow src 2; import src
  for step in "fetch -q origin" "fetch -q --deepen 1 origin" "fetch -q --unshallow origin"; do
    for d in full 1 2; do
      if git -C "p$d" $step 2>/dev/null; then want=0; else want=1; fi
      if g -C "b$d" $step 2>/dev/null; then got=0; else got=1; fi
      [ $got = $want ] || fail "git $step on b$d exits $got, on plain git $want"
      alike "$d" "$step"
    done
  done
  [ ! -f b1/.git/shallow ] || fail "the unshallowed clone is still shallow"
  g ls-remote "$url" > refs; git ls-remote src HEAD refs/heads/main > plain-refs
  cmp -s refs plain-refs || { diff refs plain-refs || true; fail "ls-remote does not list what plain git lists"; }
  [ -z "$(g ls-remote "$url" 'refs/bloodline/*')" ] || fail "a refs/bloodline pattern matched"
  ! git ls-remote "$url" > /dev/null 2>&1 || fail "git read without a token"
  g -c protocol.version=0 ls-remote "$url" 2> v0 && fail "protocol version 0 was served"
  grep -q "protocol version 2 only" v0 || fail "protocol version 0 was not told why: $(cat v0)"
  ! g -C bfull push -q origin HEAD:refs/heads/x 2> /dev/null || fail "a push was taken"
}

# alike D: the clones of Bloodline bD and of plain git pD are clean, equally shallow and hold the same history.
alike() {
  git -C "p$1" log --format=%H origin/main > want
  git -C "b$1" fsck --strict --full > fsck.out 2>&1 || { cat fsck.out; fail "git fsck --strict --full failed on b$1"; }
  git -C "b$1" log --format=%H origin/main > got
  cmp -s got want || { diff got want || true; fail "after git ${2:-clone}, b$1 does not hold the history plain git has"; }
  [ "$(cat "b$1/.git/shallow" 2>/dev/null)" = "$(cat "p$1/.git/shallow" 2>/dev/null)" ] || fail "after git ${2:-clone}, b$1 is shallow at $(cat "b$1/.git/shallow" 2>/dev/null | tr '\n' ' ')and plain git at $(cat "p$1/.git/shallow" 2>/dev/null | tr '\n' ' ')"
}

# bl tag with a note makes an annotated tag, the very object git tag -a makes, and without one a
# lightweight tag; ls-remote peels the annotated one and lists env/<name> but nothing internal.
# A clone of env/prod alone, as a deploy tool keeps, follows the pointer forward and back with git
# fetch, and tags keep their ids while main grows and git fetch --tags brings new ones.
case_tags_env() {
  serve
  export USER='Ann <ann@example.com>'
  "$bl" clone "$url" wc > /dev/null
  for i in 1 2 3; do echo "$i" > "wc/f$i"; "$bl" commit -m "landing $i" wc > /dev/null; "$bl" land wc > /dev/null; done
  USER='Tia <tia@example.com>' "$bl" tag v1 main@1 -m 'first release' -C wc > /dev/null
  "$bl" tag v2 main@2 -C wc > /dev/null
  "$bl" env prod main@2 -m deploy -C wc > /dev/null
  g ls-remote "$url" > refs
  [ "$(cut -f2 refs | tr '\n' ' ')" = "HEAD refs/heads/env/prod refs/heads/main refs/tags/v1 refs/tags/v1^{} refs/tags/v2 " ] || fail "ls-remote lists $(cut -f2 refs)"
  grep -q "^$(sha 1)	refs/tags/v1^{}$" refs || fail "v1 does not peel to main@1"
  g clone -q "$url" clone
  shas > want; same_history clone want
  [ "$(git -C clone cat-file -t v1) $(git -C clone cat-file -t v2)" = "tag commit" ] || fail "v1 is not annotated or v2 not lightweight"
  [ "$(git -C clone rev-parse v1^{commit} v2 origin/env/prod | tr '\n' ' ')" = "$(sha 1) $(sha 2) $(sha 2) " ] || fail "tags or env/prod name the wrong commits"
  v1=$(git -C clone rev-parse v1)
  tagger=$(git -C clone cat-file tag v1 | sed -n 's/^tagger //p')
  when=${tagger##*> }; who=${tagger%" $when"}; email=${who##*<}
  git -C clone cat-file tag v1 | sed '1,/^$/d' > message
  git -C clone tag -d v1 > /dev/null
  GIT_COMMITTER_NAME=${who% <*} GIT_COMMITTER_EMAIL=${email%>} GIT_COMMITTER_DATE=$when git -C clone tag -a --cleanup=verbatim -F "$PWD/message" v1 "$(sha 1)"
  [ "$(git -C clone rev-parse v1)" = "$v1" ] || { git -C clone cat-file tag "$v1"; fail "v1 is not the object git tag -a makes"; }
  g clone -q --single-branch --branch env/prod "$url" deploy
  for to in 3 2 3; do
    "$bl" env prod "main@$to" -m deploy -C wc > /dev/null
    g -C deploy fetch -q origin; git -C deploy checkout -q origin/env/prod
    [ "$(git -C deploy rev-parse HEAD)" = "$(sha $to)" ] || fail "a fetch of env/prod did not follow it to main@$to"
  done
  echo 4 > wc/f4; "$bl" commit -m 'landing 4' wc > /dev/null; "$bl" land wc > /dev/null
  "$bl" tag v3 main@4 -m third -C wc > /dev/null
  g -C clone fetch -q --tags origin
  [ "$(git -C clone rev-parse v1 v2 v3^{commit} | tr '\n' ' ')" = "$v1 $(sha 2) $(sha 4) " ] || fail "a tag moved, or fetch --tags did not bring v3"
  git -C clone fsck --strict --full > /dev/null 2>&1 || fail "git fsck --strict failed after fetch --tags"
}

# Files landed with bl commit and bl land (an executable, an empty file, spaces, a deep path, a
# UTF-8 name, exec bits flipped, a deletion, symlinks to a file, a directory and nothing, and
# changes between files and symlinks) make the trees real git writes for the same folder, and a
# bl clone checks out the paths, bytes and modes a git clone does.
case_bl_land() {
  serve
  export USER='Ann <ann@example.com>'
  "$bl" clone "$url" wc > /dev/null
  git init -q --bare ref.git
  printf 'hello\n' > wc/README; printf 'echo\n' > wc/run.sh; chmod +x wc/run.sh; : > wc/empty
  mkdir -p "wc/with space" wc/a/b/c/d; printf 's\n' > "wc/with space/a file"; echo deep > wc/a/b/c/d/deep; echo nfc > "wc/$(printf 'caf\303\251')"
  land_like_git files
  chmod -x wc/run.sh; chmod +x wc/README; rm wc/a/b/c/d/deep; printf 'hello again\n' >> wc/README
  land_like_git 'exec bits flip, a deletion'
  mkdir wc/many; for i in $(seq 1 200); do echo "$i" > "wc/many/f$i"; done
  land_like_git 'many files'
  ln -s README wc/link; ln -s a/b wc/dirlink; ln -s nowhere wc/dangling; rm "wc/with space/a file"; ln -s ../README "wc/with space/a file"
  land_like_git 'symlinks, and a file becomes one'
  rm wc/link; printf 'README' > wc/link; rm wc/dirlink; ln -s many wc/dirlink
  land_like_git 'a symlink becomes a file, another points elsewhere'
  g clone -q "$url" clone; shas > want; same_history clone want
  "$bl" clone "$url" bl-clone > /dev/null; rm -r bl-clone/.bl; same_checkout clone bl-clone
}

# land_like_git MESSAGE: bl commit and bl land of ./wc, then main's tree is what git write-tree
# makes of the same folder.
land_like_git() {
  "$bl" commit -m "$1" wc > /dev/null; "$bl" land wc > /dev/null
  git -C wc --git-dir=../ref.git --work-tree=. add -A -- . ':!.bl'
  g --git-dir=ref.git fetch -q "$url" main
  [ "$(git --git-dir=ref.git rev-parse FETCH_HEAD^{tree})" = "$(git --git-dir=ref.git write-tree)" ] || fail "after $1, main's tree is not the tree git writes"
}
