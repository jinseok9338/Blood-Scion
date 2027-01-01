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
  "$bl" export "$repo" out.git > /dev/null
  git -C out.git log --first-parent --reverse --format=%H main | cmp -s - want || fail "the export of a commit dated before 1970 is not the source's"
  [ "$(git -C out.git fsck --strict 2>&1 | grep -c badDate)" = "$(git -C src fsck --strict 2>&1 | grep -c badDate)" ] || fail "git fsck finds other faults in the export than in the source"
}

# Trees written in the old modes 100664 and 100775, as early git wrote them, then the same file
# turned 100644 and nothing else (git diff-tree shows no change there): every commit keeps its id
# and objects, through GET /git/sha, a clone and an export, and checks out as plain git does.
case_old_mode() {
  git init -q src; cd src
  x=$(printf 'x\n' | git hash-object -w --stdin); p='A <a@example.com> 1 +0000'
  t=$(printf '100664 blob %s\tf\n100775 blob %s\trun\n' "$x" "$x" | git mktree)
  c=$(raw "tree $t\nauthor $p\ncommitter $p\n\none\n")
  c=$(raw "tree $t\nparent $c\nauthor $p\ncommitter $p\n\ntwo\n")
  git update-ref refs/heads/main "$(raw "tree $(printf '100644 blob %s\tf\n100775 blob %s\trun\n' "$x" "$x" | git mktree)\nparent $c\nauthor $p\ncommitter $p\n\nmode only\n")"; cd ..
  roundtrip src
  while read -r c; do same_objects src "$c" clone "$c"; same_objects src "$c" out.git "$c"; done < want
  grep -q 'gives each the id it has in src, up to' import.out || fail "bl import did not say the ids are kept: $(cat import.out)"
}

# A non-UTF-8 author, a non-UTF-8 committer with a signature and a latin1 message, a header with
# no value, and then latin1 paths (one a directory) keep their commit ids and objects through GET
# /git/sha, a clone and an export. Bloodline shows such a path with U+F700 plus each byte that is
# not UTF-8. The paths are compared as git trees, not checked out: some file systems refuse them.
case_non_utf8() {
  git init -q src; cd src
  x=$(printf 'x\n' | git hash-object -w --stdin); p='A <a@example.com> 1 +0000'; j='Jos\0351 <j@example.com> 2 +0000'
  t=$(printf '100644 blob %s\tf\n' "$x" | git mktree)
  c=$(raw "tree $t\nauthor $p\ncommitter $p\n\none\n")
  c=$(raw "tree $t\nparent $c\nauthor $j\ncommitter $j\n\nlatin1 author\n")
  c=$(raw "tree $t\nparent $c\nauthor $p\ncommitter Ren\0351 <r@example.com> 3 +0100\nencoding latin1\ngpgsig -----BEGIN-----\n \n -----END-----\n\ncaf\0351\n")
  c=$(raw "tree $t\nparent $c\nauthor $p\ncommitter $p\nnovalue\n\nheader without a value\n")
  git update-ref refs/heads/main "$c"
  d=$(printf '100644 blob %s\tna\357ve\n' "$x" | git mktree)
  git update-ref refs/heads/latin "$(raw "tree $(printf '100644 blob %s\tcaf\351\n100644 blob %s\ta\303\n040000 tree %s\td\351j\340\n' "$x" "$x" "$d" | git mktree)\nparent $c\nauthor $p\ncommitter $p\n\nlatin1 paths\n")"; cd ..
  roundtrip src
  while read -r c; do same_objects src "$c" clone "$c"; same_objects src "$c" out.git "$c"; done < want
  serve; import src latin; line src latin > want; shas > mirrored
  cmp -s mirrored want || { diff mirrored want || true; fail "GET /git/sha does not give the commits of the latin1 paths"; }
  api "$url/list/main" | grep -q 'caf\\uf7e9' || api "$url/list/main" | grep -q "caf$(printf '\357\237\251')" || fail "main does not show caf\\xe9 as caf U+F7E9: $(api "$url/list/main")"
  g clone -q --no-checkout "$url" latin; same_history latin want; same_objects src latin latin HEAD; halt
  "$bl" export "$repo" latin.git > /dev/null; same_history latin.git want main; same_objects src latin latin.git main
}
