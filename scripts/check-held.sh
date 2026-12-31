#!/bin/sh
# The lock proofs (bloodline.held.Locked, bloodline.held.Writable) are sealed by their package: Blood seals
# a struct to its package and namespace, never its file (blood #8547), so any file of the package
# that holds them could build one. Fails if
#   1. code outside pkg/bloodline/held/ that declares into namespace bloodline.held can build a proof
#      (it writes the three forms into a scratch file and expects blood check to refuse each),
#   2. a file outside pkg/bloodline/held/ enters namespace bloodline.held at all, or
#   3. pkg/bloodline/held/ gains a file not listed here: every file there can build the proofs.
set -u
cd "$(dirname "$0")/.."
held=pkg/bloodline/held
owned="format.blood held.blood package.blood"
bad=0

forge=pkg/bloodline/zz_forge_check.blood
trap 'rm -f "$forge"' EXIT
cat > "$forge" <<'BLOOD'
namespace bloodline

pub fn bloodline.held.forge(dir: str) -> bloodline.held.Writable { bloodline.held.Writable { dir: dir.clone() } }

pub fn bloodline.held.Writable.mint(dir: str) -> bloodline.held.Writable { bloodline.held.Writable { dir: dir.clone() } }

namespace bloodline.held

pub fn forge_reopened(dir: str) -> Writable { Writable { dir: dir.clone() } }
BLOOD
out=$(blood check 2>&1)
rm -f "$forge"
for name in bloodline.held.forge bloodline.held.Writable.mint bloodline.held.forge_reopened; do
  if ! printf '%s\n' "$out" | grep -q "privacy_violation.*($name)"; then
    echo "a proof built outside $held was not refused: $name"
    bad=1
  fi
done
[ "$bad" -eq 0 ] && echo "ok: blood check refuses all three forged proofs (privacy_violation)"

hits=$(find pkg apps -name '*.blood' -not -path "$held/*" | while read -r f; do
  grep -n -E '^[[:space:]]*namespace[[:space:]]+bloodline\.held([[:space:]]|$)|^[[:space:]]*(pub[[:space:]]+|priv[[:space:]]+)?(fn|struct|linear[[:space:]]+struct|enum|const|trait|service|layer|type)[[:space:]]+bloodline\.held\.' "$f" | sed "s#^#$f:#"
done)
if [ -n "$hits" ]; then
  echo "$hits"
  echo "-> only $held may declare into namespace bloodline.held."
  bad=1
fi

for f in $(ls "$held"); do
  case " $owned " in *" $f "*) ;; *) echo "$held/$f: a new file in the package that holds the lock proofs can build them; add it to scripts/check-held.sh only after review"; bad=1 ;; esac
done
exit $bad
