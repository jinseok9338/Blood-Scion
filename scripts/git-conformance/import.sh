# Cases of scripts/check-git-conformance.sh on bl import of commits written byte by byte with git
# plumbing: what Bloodline keeps exactly, and the leftovers of #198 it reports.

# raw TEXT: stores the commit object printf %b TEXT makes, as is, and prints its id.
raw() { printf '%b' "$1" | git hash-object -t commit -w --literally --stdin; }

# A linear history with a signature, a separate committer, zones -0000 and +0530, a latin1
# message with its encoding header and a commit that changes nothing keeps every commit id and
# object through GET /git/sha, a clone and an export. Then a commit dated before 1970, which git
# fsck --strict calls a bad date, keeps its id too, and git finds the export as faulty as the source.
case_import_linear() {
  git init -q src; cd src
  b=$(printf 'hello\n' | git hash-object -w --stdin); a='Ann <ann@example.com>'
  t1=$(printf '100644 blob %s\tREADME\n' "$b" | git mktree); t2=$(printf '100644 blob %s\tREADME\n100755 blob %s\trun\n' "$b" "$b" | git mktree)
  c=$(raw "tree $t1\nauthor $a 1700000000 +0000\ncommitter $a 1700000000 +0000\n\nfirst\n")
  c=$(raw "tree $t2\nparent $c\nauthor $a 1700000050 +0530\ncommitter Bob <bob@example.com> 1700000100 -0000\n\nsecond\n")
  c=$(raw "tree $t2\nparent $c\nauthor $a 1700000200 -0700\ncommitter $a 1700000200 -0700\ngpgsig -----BEGIN PGP SIGNATURE-----\n \n iQEz\n =AbCd\n -----END PGP SIGNATURE-----\n\nsigned\n")
  c=$(raw "tree $t1\nparent $c\nauthor $a 1700000300 +0000\ncommitter $a 1700000300 +0000\nencoding latin1\n\ncaf\0351\n")
  c=$(raw "tree $t1\nparent $c\nauthor $a 1700000400 +0000\ncommitter $a 1700000400 +0000\n\nno change\n")
  git update-ref refs/heads/main "$c"; cd ..
  roundtrip src
  while read -r c; do same_objects src "$c" clone "$c"; same_objects src "$c" out.git "$c"; done < want
  git -C src update-ref refs/heads/main "$(cd src && raw "tree $t1\nparent $(git rev-parse HEAD)\nauthor Old <old@example.com> -86400 +0100\ncommitter Old <old@example.com> -86400 +0100\n\nbefore 1970\n")"
  serve; import src; line src > want; shas > mirrored; halt
  cmp -s mirrored want || fail "a commit dated before 1970 did not keep its id"
  "$bl" export repo out.git > /dev/null
  git -C out.git log --first-parent --reverse --format=%H main | cmp -s - want || fail "the export of a commit dated before 1970 is not the source's"
  [ "$(git -C out.git fsck --strict 2>&1 | grep -c badDate)" = "$(git -C src fsck --strict 2>&1 | grep -c badDate)" ] || fail "git fsck finds other faults in the export than in the source"
}

# A tree written in the old mode 100664 (leftover of #198): the mirror writes it as 100644, so
# commit ids differ from the first commit on, which bl import names. The clone is clean, holds the
# tree git writes for the same file today, and checks out as plain git does.
case_old_mode() {
  git init -q src; cd src
  x=$(printf 'x\n' | git hash-object -w --stdin); p='A <a@example.com> 1 +0000'
  c=$(raw "tree $(printf '100664 blob %s\tf\n' "$x" | git mktree)\nauthor $p\ncommitter $p\n\none\n")
  git update-ref refs/heads/main "$(raw "tree $(git rev-parse "$c^{tree}")\nparent $c\nauthor $p\ncommitter $p\n\ntwo\n")"; cd ..
  serve; import src
  grep -q 'then new ones: .*old file mode like 100664' import.out || fail "bl import did not name the old mode: $(cat import.out)"
  [ "$(sha 1)" != "$(line src | head -1)" ] || fail "main@1 kept its git id: #198's old-mode leftover is fixed, so make this case a roundtrip"
  g clone -q "$url" clone; shas > want; same_history clone want
  [ "$(git -C clone rev-parse HEAD^{tree})" = "$(printf '100644 blob %s\tf\n' "$x" | git -C src mktree)" ] || fail "the mirror's tree is not the one git writes for f"
  git clone -q --no-local src plain; same_checkout plain clone
  echo "reported: a tree in old mode 100664 gets new commit ids from its first commit on (#198)"
}

# A non-UTF-8 author (leftover of #198) is read lossily, so ids differ from that commit on; a
# non-UTF-8 path stops bl import as Unfit and main does not move.
case_non_utf8() {
  git init -q src; cd src
  x=$(printf 'x\n' | git hash-object -w --stdin); p='A <a@example.com> 1 +0000'; j='Jos\0351 <j@example.com> 2 +0000'
  c=$(raw "tree $(printf '100644 blob %s\tf\n' "$x" | git mktree)\nauthor $p\ncommitter $p\n\none\n")
  c=$(raw "tree $(git rev-parse "$c^{tree}")\nparent $c\nauthor $j\ncommitter $j\n\nlatin1 author\n")
  git update-ref refs/heads/main "$c"
  git update-ref refs/heads/bad "$(raw "tree $(printf '100644 blob %s\tcaf\351\n' "$x" | git mktree)\nparent $c\nauthor $p\ncommitter $p\n\nlatin1 path\n")"; cd ..
  serve; import src main
  [ "$(sha 1)" = "$(line src | head -1)" ] || fail "main@1 lost its git id"
  [ "$(sha 2)" != "$(line src | sed -n 2p)" ] || fail "main@2 kept its git id: #198's non-UTF-8 author leftover is fixed, so make this case a roundtrip"
  g clone -q "$url" clone; shas > want; same_history clone want
  echo "reported: a non-UTF-8 author gets a new commit id from that commit on (#198)"
  ! "$bl" import src "$url" --rev bad > bad.out 2>&1 || fail "a non-UTF-8 path was imported"
  grep -q 'a path is not UTF-8' bad.out || fail "bl import did not say why: $(cat bad.out)"
  [ "$(shas | wc -l | tr -d ' ')" -eq 2 ] || fail "main moved"
  echo "reported: a non-UTF-8 path stops bl import as unfit (#198)"
}
