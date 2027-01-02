#!/bin/sh
# Weakens three contracts in the tree at $1; scripts/check-ratchet.sh must report each.
# caught: bloodline.order.landing
# caught: bloodline.hosts.Hosting.publish
# caught: bloodline.hosts.Hosting.bury
set -eu
edit() {
  file=$1/$2
  cp "$file" "$file.was"
  sed "$3" "$file.was" > "$file"
  if cmp -s "$file" "$file.was"; then echo "weaken.sh: $2 no longer matches: $3"; exit 1; fi
  rm "$file.was"
}
# The audit's probe: the requires behind bloodline.order.Planned deleted, the same words added to a doc line.
edit "$1" pkg/bloodline/order/order.blood 's/ -> T requires now == p.at {/ -> T {/; s#^/// Lets go of a plan that will not be recorded.#/// Lets go of a plan that will not be recorded; it requires nothing, ensures { nothing }.#'
edit "$1" pkg/bloodline/hosts/hosts.blood '/fn Hosting.publish/s/requires is_part(org) \&\& is_part(name)/requires true/'
edit "$1" pkg/bloodline/hosts/hosts.blood '/fn Hosting.bury/s/requires is_part(org) \&\& is_part(name)/requires is_part(org) || is_part(name)/'
