#!/bin/sh
# The order proofs (scion.order.Planned, scion.saved.LogSynced/TablesOrdered/NodesOrdered and
# scion.table.Ordered) are
# sealed by their packages: Blood seals a struct to its package and namespace, never its file
# (blood #8547), so any file of a package that holds them could build one. For each proof
# package this fails if
#   1. code in package scion that declares into the proof's namespace can build a proof (it
#      writes three forge forms into a scratch file and expects blood check to refuse each),
#   2. a file outside the package enters its namespace, or
#   3. the package gains a file not listed here: every file there can build the proofs.
# scripts/check-held.sh does the same for scion.held.
set -u
cd "$(dirname "$0")/.."
bad=0

forge=pkg/scion/zz_forge_proofs.blood
trap 'rm -f "$forge"' EXIT
cat > "$forge" <<'BLOOD'
namespace scion

pub fn scion.order.forge(at: u64) -> scion.order.Planned<u64> { scion.order.Planned { at, plan: at } }

pub fn scion.order.Planned.mint(at: u64) -> scion.order.Planned<u64> { scion.order.Planned { at, plan: at } }

pub fn scion.saved.forge(main: u64) -> scion.saved.LogSynced { scion.saved.LogSynced { main } }

pub fn scion.saved.LogSynced.mint(end: u64) -> scion.saved.NodesOrdered { scion.saved.NodesOrdered { end, tables: [] } }

pub fn scion.saved.forge_tables(main: u64) -> scion.saved.TablesOrdered { scion.saved.TablesOrdered { main, tables: [] } }

pub fn scion.table.forge(len: u64) -> scion.table.Ordered { scion.table.Ordered { name: "ids", len } }

pub fn scion.table.Ordered.mint(len: u64) -> scion.table.Ordered { scion.table.Ordered { name: "ids", len } }

namespace scion.order

pub fn forge_reopened(at: u64) -> Planned<u64> { Planned { at, plan: at } }

namespace scion.saved

pub fn forge_reopened(end: u64) -> NodesOrdered { NodesOrdered { end, tables: [] } }

namespace scion.table

pub fn forge_reopened(len: u64) -> Ordered { Ordered { name: "ids", len } }
BLOOD
out=$(blood check 2>&1)
rm -f "$forge"
for name in scion.order.forge scion.order.Planned.mint scion.order.forge_reopened scion.saved.forge scion.saved.LogSynced.mint scion.saved.forge_tables scion.saved.forge_reopened scion.table.forge scion.table.Ordered.mint scion.table.forge_reopened; do
  if ! printf '%s\n' "$out" | grep -q "privacy_violation.*($name)"; then
    echo "a proof built outside its package was not refused: $name"
    bad=1
  fi
done
[ "$bad" -eq 0 ] && echo "ok: blood check refuses all ten forged order proofs (privacy_violation)"

for owned in "order:order.blood package.blood" "saved:saved.blood package.blood" "table:bulk.blood idtable.blood package.blood rows.blood table.blood"; do
  ns=${owned%%:*}
  files=${owned#*:}
  home=pkg/scion/$ns
  hits=$(find pkg apps -name '*.blood' -not -path "$home/*" | while read -r f; do
    grep -n -E "^[[:space:]]*namespace[[:space:]]+scion\\.$ns([[:space:]]|\$)|^[[:space:]]*(pub[[:space:]]+|priv[[:space:]]+)?(fn|struct|linear[[:space:]]+struct|enum|const|trait|service|layer|type)[[:space:]]+scion\\.$ns\\." "$f" | sed "s#^#$f:#"
  done)
  if [ -n "$hits" ]; then
    echo "$hits"
    echo "-> only $home may declare into namespace scion.$ns."
    bad=1
  fi
  for f in $(ls "$home"); do
    case " $files " in *" $f "*) ;; *) echo "$home/$f: a new file in a proof package can build its proofs; add it to scripts/check-proofs.sh only after review"; bad=1 ;; esac
  done
done
exit $bad
