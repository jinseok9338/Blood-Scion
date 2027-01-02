# Sourced by the checks that prove themselves on scripts/fixtures/<check>/: the cases they once
# missed, copied into the tree, must each be reported. Makes $tmp (removed on exit with the
# copies) and keeps the copies' paths in $placed.
tmp=$(mktemp -d)
placed=""
cleanup() { for f in $placed; do rm -f "$f"; done; placed=""; rm -rf "$tmp"; }
trap cleanup EXIT

# place_fixtures DIR: copies each .blood file under DIR to the same path in the tree, refusing to
# overwrite a real file, and exits unless the tree still compiles with them.
place_fixtures() {
  for fx in $(cd "$1" && find . -name '*.blood' | sed 's#^\./##'); do
    [ -e "$fx" ] && { echo "$fx: a fixture would overwrite a real file"; exit 1; }
    cp "$1/$fx" "$fx"
    placed="$placed $fx"
  done
  checked=$(blood check 2>&1) || { echo "$checked"; echo "-> a fixture in $1 does not compile, so it proves nothing"; exit 1; }
}

# expect_caught REPORT WHAT: for each placed fixture no line of REPORT starts with, prints
# `<fixture>: WHAT was not reported` and sets bad=1.
expect_caught() {
  for fx in $placed; do
    if ! printf '%s\n' "$1" | grep -q "^$fx:"; then
      echo "$fx: $2 was not reported"
      bad=1
    fi
  done
}
