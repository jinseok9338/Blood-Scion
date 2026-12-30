#!/bin/sh
src=$(find pkg apps -name '*.blood' -not -name '*_tests.blood')
bad=0

report() {
    [ -z "$2" ] && return
    echo "$2"
    echo "-> $1"
    echo
    bad=1
}

lint=$(blood lint 2>&1)
code=$?
if [ $code -ne 0 ] || echo "$lint" | grep -q 'lint\['; then
    echo "$lint" | grep 'lint\['
    echo "-> blood lint findings, advice included, fail here: an unused fails or needs is a signature that lies."
    echo
    bad=1
fi

report "a failure dropped with ?? () outside defer cleanup: name the kinds you expect, or show it cannot happen with ensures." \
    "$(grep -nE '\?\? *\(\)' $src | grep -vE 'defer')"
report "a try whose failure is thrown away: only defer and errdefer cleanup may do that." \
    "$(grep -nE 'let _[^=]*= *try ' $src | grep -vE 'defer')"
report "a catch-all arm that turns any failure into a value: name the types, and pass the rest on with _ => ?." \
    "$(grep -nE 'catch \{ *_ *=> *[^?f ]' $src)"
report "a sentence in IoError.path: the path holds a path. Give the case its own failure type." \
    "$(grep -nE 'IoError \{[^}]*path: "[^"$]* [^"]*"' $src)"
report "a repository file removed or renamed outside scion.held: take a scion.held.Writable, which only holding the lock builds, and do it there." \
    "$(grep -nE 'Fs\.(remove_tree|rename)\(' $(find pkg/scion -name '*.blood' -not -name '*_tests.blood' -not -path "pkg/scion/held/*"))"
report "a repository file cut outside scion.held: take a scion.held.Writable and cut it with Writable.cut or cut_tail." \
    "$(grep -nE 'Fs\.truncate\(' $(find pkg/scion -name '*.blood' -not -name '*_tests.blood' -not -path "pkg/scion/held/*"))"
report "a blob compressed outside a lane: only scion.zip.Compress.OnLane builds encoders, on a lane's own thread." \
    "$(grep -nE 'zstd\.(Encoder\.|compress)' $(find pkg/scion -name '*.blood' -not -name '*_tests.blood' -not -path '*/zip/lane.blood'))"
for owned in order:order.blood saved:saved.blood; do
    ns=${owned%%:*} home=${owned#*:}
    report "the proof namespace scion.$ns reopened outside $home: its proofs are only as sound as the one file that builds them." \
        "$(grep -nE "^namespace scion\.$ns\b|fn scion\.$ns\." $(find pkg apps -name '*.blood' -not -path "pkg/scion/$home"))"
done
report "access decided by a token name: add an Access variant instead." \
    "$(grep -nE 'name *(==|!=) *"' pkg/scion/server/auth.blood)"

[ $bad -eq 0 ] && exit 0
echo "Signatures must say what the code does: see AGENTS.md (실패와 의존)."
exit 1
