#!/bin/sh
# The order proofs (bloodline.order.Planned, bloodline.saved.LogSynced/TablesOrdered/NodesOrdered/PackPublished/PackSynced,
# bloodline.table.Ordered, bloodline.kept.Kept, bloodline.hosts.Hosting) and the auth proof
# (bloodline.permit.Permit) are
# sealed by their packages: Blood seals a struct to its package and namespace, never its file
# (blood #8547), so any file of a package that holds them could build one. For each proof
# package this fails if
#   1. code in a package that uses the proof (bloodline, or bl for bloodline.kept) and declares into
#      the proof's namespace can build a proof (it writes three forge forms into a scratch file and
#      expects blood check to refuse each),
#   2. a file outside the package enters its namespace, or
#   3. the package gains a file not listed here: every file there can build the proofs,
# and 4. a file other than the auth layer's (pkg/bloodline/server/auth.blood, permit.blood) calls
# bloodline.permit's minting functions, tests aside.
# scripts/check-held.sh does the same for bloodline.held.
set -u
cd "$(dirname "$0")/.."
bad=0

forge=pkg/bloodline/zz_forge_proofs.blood
forge_bl=apps/bl/zz_forge_proofs.blood
forge_srv=pkg/bloodline/server/zz_forge_proofs.blood
trap 'rm -f "$forge" "$forge_bl" "$forge_srv"' EXIT
cat > "$forge_srv" <<'BLOOD'
namespace bloodline.server

pub fn bloodline.permit.forge(actor: str) -> bloodline.permit.Permit { bloodline.permit.Permit { actor: actor.clone(), rank: 4, org: "", repo: "" } }

pub fn bloodline.permit.Permit.mint(actor: str) -> bloodline.permit.Permit { bloodline.permit.Permit { actor: actor.clone(), rank: 4, org: "", repo: "" } }

namespace bloodline.permit

pub fn forge_reopened(actor: str) -> Permit { Permit { actor: actor.clone(), rank: 4, org: "", repo: "" } }
BLOOD
cat > "$forge" <<'BLOOD'
namespace bloodline

pub fn bloodline.order.forge(at: u64) -> bloodline.order.Planned<u64> { bloodline.order.Planned { at, plan: at } }

pub fn bloodline.order.Planned.mint(at: u64) -> bloodline.order.Planned<u64> { bloodline.order.Planned { at, plan: at } }

pub fn bloodline.saved.forge(main: u64) -> bloodline.saved.LogSynced { bloodline.saved.LogSynced { main } }

pub fn bloodline.saved.LogSynced.mint(end: u64) -> bloodline.saved.NodesOrdered { bloodline.saved.NodesOrdered { end, tables: [] } }

pub fn bloodline.saved.forge_tables(main: u64) -> bloodline.saved.TablesOrdered { bloodline.saved.TablesOrdered { main, tables: [] } }

pub fn bloodline.saved.forge_pack(idx: str) -> bloodline.saved.PackPublished { bloodline.saved.PackPublished { idx: idx.clone() } }

pub fn bloodline.saved.PackPublished.mint(idx: str) -> bloodline.saved.PackPublished { bloodline.saved.PackPublished { idx: idx.clone() } }

pub fn bloodline.saved.forge_synced(end: u64) -> bloodline.saved.PackSynced { bloodline.saved.PackSynced { end } }

pub fn bloodline.saved.PackSynced.mint(end: u64) -> bloodline.saved.PackSynced { bloodline.saved.PackSynced { end } }

pub fn bloodline.table.forge(len: u64) -> bloodline.table.Ordered { bloodline.table.Ordered { name: "ids", len } }

pub fn bloodline.table.Ordered.mint(len: u64) -> bloodline.table.Ordered { bloodline.table.Ordered { name: "ids", len } }

pub fn bloodline.hosts.forge(root: str) -> bloodline.hosts.Hosting { bloodline.hosts.Hosting { root: root.clone() } }

pub fn bloodline.hosts.Hosting.mint(root: str) -> bloodline.hosts.Hosting { bloodline.hosts.Hosting { root: root.clone() } }

namespace bloodline.hosts

pub fn forge_reopened(root: str) -> Hosting { Hosting { root: root.clone() } }

namespace bloodline.order

pub fn forge_reopened(at: u64) -> Planned<u64> { Planned { at, plan: at } }

namespace bloodline.saved

pub fn forge_reopened(end: u64) -> NodesOrdered { NodesOrdered { end, tables: [] } }

pub fn forge_pack_reopened(idx: str) -> PackPublished { PackPublished { idx: idx.clone() } }

pub fn forge_synced_reopened(end: u64) -> PackSynced { PackSynced { end } }

namespace bloodline.table

pub fn forge_reopened(len: u64) -> Ordered { Ordered { name: "ids", len } }
BLOOD
cat > "$forge_bl" <<'BLOOD'
namespace bl

pub fn bloodline.kept.forge(id: str) -> bloodline.kept.Kept { bloodline.kept.Kept { id: id.clone() } }

pub fn bloodline.kept.Kept.mint(id: str) -> bloodline.kept.Kept { bloodline.kept.Kept { id: id.clone() } }

namespace bloodline.kept

pub fn forge_reopened(id: str) -> Kept { Kept { id: id.clone() } }
BLOOD
out=$(blood check 2>&1)
rm -f "$forge" "$forge_bl" "$forge_srv"
for name in bloodline.permit.forge bloodline.permit.Permit.mint bloodline.permit.forge_reopened bloodline.kept.forge bloodline.kept.Kept.mint bloodline.kept.forge_reopened bloodline.order.forge bloodline.order.Planned.mint bloodline.order.forge_reopened bloodline.saved.forge bloodline.saved.LogSynced.mint bloodline.saved.forge_tables bloodline.saved.forge_reopened bloodline.saved.forge_pack bloodline.saved.PackPublished.mint bloodline.saved.forge_pack_reopened bloodline.saved.forge_synced bloodline.saved.PackSynced.mint bloodline.saved.forge_synced_reopened bloodline.table.forge bloodline.table.Ordered.mint bloodline.table.forge_reopened bloodline.hosts.forge bloodline.hosts.Hosting.mint bloodline.hosts.forge_reopened; do
  if ! printf '%s\n' "$out" | grep -q "privacy_violation.*($name)"; then
    echo "a proof built outside its package was not refused: $name"
    bad=1
  fi
done
[ "$bad" -eq 0 ] && echo "ok: blood check refuses all twenty-five forged order and auth proofs (privacy_violation)"

for owned in "permit:permit.blood package.blood" "hosts:hosts.blood package.blood" "kept:kept.blood package.blood" "order:order.blood package.blood" "saved:saved.blood package.blood" "table:bulk.blood idtable.blood package.blood rows.blood table.blood"; do
  ns=${owned%%:*}
  files=${owned#*:}
  home=pkg/bloodline/$ns
  hits=$(find pkg apps -name '*.blood' -not -path "$home/*" | while read -r f; do
    grep -n -E "^[[:space:]]*namespace[[:space:]]+bloodline\\.$ns([[:space:]]|\$)|^[[:space:]]*(pub[[:space:]]+|priv[[:space:]]+)?(fn|struct|linear[[:space:]]+struct|enum|const|trait|service|layer|type)[[:space:]]+bloodline\\.$ns\\." "$f" | sed "s#^#$f:#"
  done)
  if [ -n "$hits" ]; then
    echo "$hits"
    echo "-> only $home may declare into namespace bloodline.$ns."
    bad=1
  fi
  for f in $(ls "$home"); do
    case " $files " in *" $f "*) ;; *) echo "$home/$f: a new file in a proof package can build its proofs; add it to scripts/check-proofs.sh only after review"; bad=1 ;; esac
  done
done
mints=$(grep -rn -E 'bloodline\.permit\.(operator|any|grant)\(' pkg apps --include='*.blood' | grep -v '_tests\.blood:' | grep -v -E '^pkg/bloodline/(permit/|server/(auth|permit)\.blood:)')
if [ -n "$mints" ]; then
  echo "$mints"
  echo "-> only the auth layer (pkg/bloodline/server/auth.blood, permit.blood) mints a bloodline.permit.Permit."
  bad=1
fi
exit $bad
