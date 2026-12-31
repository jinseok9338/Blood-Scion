# Cases of scripts/check-git-conformance.sh on what a tree holds: attributes, LFS pointers,
# submodules, modes, symlinks, odd paths and a large file, each imported from real git.

# .gitattributes is an ordinary file, and its text, eol and filter attributes leave the stored
# bytes as git stored them; checkouts with core.autocrlf true, input and false match plain git.
case_attributes() {
  git init -q src; cd src
  printf '* text=auto\n*.txt text eol=crlf\n*.sh text eol=lf\n*.raw -text\n*.dat filter=absent\n*.id ident\n' > .gitattributes
  printf 'one\r\ntwo\r\n' > crlf.raw; printf 'mixed\r\nline\n' > mixed.raw; printf 'a\nb\n' > lf.txt; printf 'a\r\nb\r\n' > crlf.txt
  printf '#!/bin/sh\r\necho hi\r\n' > run.sh; printf 'data\r\n' > x.dat; printf '$Id$\n' > x.id; printf 'auto\r\n' > auto
  commit attributes 2>/dev/null
  printf 'two\r\n' >> crlf.txt; commit 'more lines' 2>/dev/null; cd ..
  roundtrip src
  [ "$(git -C clone ls-tree HEAD .gitattributes | cut -c1-12)" = "100644 blob " ] || fail ".gitattributes is not an ordinary file"
  git -C clone cat-file blob HEAD:crlf.raw | od -c | grep -q '\\r' || fail "crlf.raw lost its CR bytes"
  serve
  for a in true input false; do
    git -c core.autocrlf=$a clone -q --no-local src "plain-$a"; g -c core.autocrlf=$a clone -q "$url" "clone-$a"
    same_checkout "plain-$a" "clone-$a"
  done
}

# An LFS pointer file is an ordinary blob: stored, served and checked out byte for byte.
case_lfs_pointer() {
  git init -q src; cd src
  printf '*.bin filter=lfs diff=lfs merge=lfs -text\n' > .gitattributes
  printf 'version https://git-lfs.github.com/spec/v1\noid sha256:4d7a214614ab2935c943f9e0ff69d22eadbb8f32b1258daaa5e2ca24d17e2393\nsize 12345\n' > ../pointer
  cp ../pointer big.bin; mkdir assets; cp ../pointer assets/model.bin; commit 'two LFS pointers'; cd ..
  roundtrip src
  git -C clone cat-file blob HEAD:big.bin > got.bin
  cmp -s got.bin pointer || fail "the stored pointer is not the pointer git stored"
  cmp -s clone/assets/model.bin pointer || fail "the checked-out pointer is not the pointer"
}

# A submodule is a gitlink (160000) and .gitmodules: the clone lists it, git submodule status sees
# it, and git submodule update checks out the commit it names, as from plain git.
case_submodule() {
  git init -q sub; git -C sub commit -q --allow-empty -m one
  git init -q src; cd src; echo top > README
  git submodule add -q "$OLDPWD/sub" vendor/sub; commit 'a submodule'
  git -C ../sub commit -q --allow-empty -m two; git -C vendor/sub pull -q; commit 'the submodule moves'; cd ..
  roundtrip src
  head=$(git -C sub rev-parse HEAD)
  [ "$(git -C clone ls-tree HEAD vendor/sub)" = "160000 commit $head	vendor/sub" ] || fail "vendor/sub is not a gitlink to $head"
  [ "$(git -C clone submodule status)" = "-$head vendor/sub" ] || fail "git submodule status says $(git -C clone submodule status)"
  git -C clone submodule -q update --init; git -C plain submodule -q update --init
  [ "$(git -C clone/vendor/sub rev-parse HEAD)" = "$head" ] || fail "git submodule update did not check out $head"
  same_checkout plain clone
}

# Executables (100755) and symlinks (120000) to a file, to a directory and to nothing, through
# every change of kind: exec bits flip, a symlink becomes a file and back, a file and a directory
# become symlinks, a symlink becomes a directory. Every commit checks out as from plain git.
case_modes() {
  git init -q src; cd src
  printf 'echo\n' > run.sh; chmod +x run.sh; printf 'x\n' > plain; mkdir dir; echo in > dir/f
  ln -s plain link; ln -s dir dirlink; ln -s nowhere dangling; commit modes
  chmod -x run.sh; chmod +x plain; commit 'exec bits flip'
  rm link; printf 'now a file\n' > link; commit 'a symlink becomes a file'
  rm link; ln -s plain link; commit 'and a symlink again'
  rm plain; ln -s run.sh plain; commit 'a file becomes a symlink'
  rm -r dir; ln -s run.sh dir; commit 'a directory becomes a symlink'
  rm dirlink; mkdir dirlink; echo x > dirlink/f; commit 'a symlink becomes a directory'; cd ..
  roundtrip src
  git -C clone log --format= --raw | grep -q ' 120000 ' || fail "no symlink was carried"
  every_checkout
}

# Odd paths: NFC and NFD spellings of one name stay two paths, spaces, a 100-deep directory, an
# empty file, an empty commit and 2,000 files in one directory.
case_paths() {
  git init -q src; cd src
  : > empty; mkdir -p "with space/and more"; printf 's\n' > "with space/and more/a file"
  p=d1; for i in $(seq 2 100); do p="$p/d$i"; done; mkdir -p "$p"; echo deep > "$p/leaf"
  mkdir many; for i in $(seq 1 2000); do echo "$i" > "many/f$i"; done
  commit paths; commit empty
  nfc=$(printf 'nfc\n' | git hash-object -w --stdin); nfd=$(printf 'nfd\n' | git hash-object -w --stdin)
  t=$({ git ls-tree HEAD; printf '100644 blob %s\tcaf\303\251\n100644 blob %s\tcafe\314\201\n' "$nfc" "$nfd"; } | git mktree)
  git update-ref refs/heads/main "$(git commit-tree -p HEAD -m 'NFC and NFD' "$t")"; cd ..
  roundtrip src
  git -C clone ls-tree HEAD > top
  grep -qF '"caf\303\251"' top && grep -qF '"cafe\314\201"' top || fail "the NFC and NFD names are not both kept: $(cat top)"
}

# A 50 MiB file of random bytes, then a change to it, cloned whole and at depth 1.
case_large_file() {
  git init -q src; cd src
  head -c 52428800 /dev/urandom > large; commit 'a large file'
  printf 'tail\n' >> large; commit 'it grows'; cd ..
  roundtrip src
  serve
  g clone -q --depth 1 "$url" shallow
  same_objects src HEAD shallow HEAD
  cmp -s src/large shallow/large || fail "the shallow clone's large file differs"
}

# every_checkout: checking out each commit of ./want in ./clone and in ./plain gives the same files.
every_checkout() {
  while read -r c; do
    git -C clone checkout -q "$c"; git -C plain checkout -q "$c"
    same_checkout plain clone
  done < want
}
