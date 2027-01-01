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
report "an IoError made by hand: IoError is for a disk or network call that failed, passed on as it came. Give other cases their own failure type, or show one cannot happen with ensures." \
    "$(grep -nE 'fail (std\.sys\.)?IoError *\{|std\.sys\.io\(' $src)"
report "a repository file removed or renamed outside bloodline.held, or a repository directory outside bloodline.hosts: take a bloodline.held.Writable or a bloodline.hosts.Hosting, which only holding the lock builds, and do it there." \
    "$(grep -nE 'Fs\.(remove_tree|rename)\(' $(find pkg/bloodline -name '*.blood' -not -name '*_tests.blood' -not -path "pkg/bloodline/held/*" -not -path "pkg/bloodline/hosts/*"))"
report "a repository file cut outside bloodline.held: take a bloodline.held.Writable and cut it with Writable.cut or cut_tail." \
    "$(grep -nE 'Fs\.truncate\(' $(find pkg/bloodline -name '*.blood' -not -name '*_tests.blood' -not -path "pkg/bloodline/held/*"))"
report "a blob compressed outside a lane: only bloodline.zip.Compress.OnLane builds encoders, on a lane's own thread." \
    "$(grep -nE 'zstd\.(Encoder\.|compress)' $(find pkg/bloodline -name '*.blood' -not -name '*_tests.blood' -not -path '*/zip/lane.blood'))"
report "access decided by a token name: add an Access variant instead." \
    "$(grep -nE 'name *(==|!=) *"' pkg/bloodline/server/auth.blood)"

[ $bad -eq 0 ] && exit 0
echo "Signatures must say what the code does: see AGENTS.md (실패와 의존)."
exit 1
