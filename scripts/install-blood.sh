#!/bin/sh
set -eu
version=0.0.26
sha=48d8559540831112ae35d5699db990eec5176566eee8e3ac29505fd34e62c1e6
archive=blood-$version-linux-x86_64.tar.gz
curl -fsSLO "https://github.com/anomalyco/blood/releases/download/v$version/$archive"
echo "$sha  $archive" | sha256sum -c
dir=$HOME/.blood/toolchains/v$version
mkdir -p "$dir" "$HOME/.blood/bin"
tar xzf "$archive" -C "$dir"
rm "$archive"
echo anomalyco/blood > "$dir/.source-repo"
echo "$sha" > "$dir/.archive-sha256"
ln -sfn "toolchains/v$version" "$HOME/.blood/default"
ln -sf ../default/blood "$HOME/.blood/bin/blood"
