#!/bin/sh
set -eu
top=$(git tag --list 'v[0-9]*.[0-9]*.[0-9]*' --sort=-v:refname | head -1)
[ -n "$top" ] && git merge-base --is-ancestor HEAD "$top" && exit 0
last=$(git describe --tags --abbrev=0 --match 'v[0-9]*.[0-9]*.[0-9]*' 2>/dev/null || true)
range=${last:+$last..}HEAD
log=$(git log --format='%s%n%b' "$range")
cur=${top#v}
cur=${cur:-0.0.0}
major=${cur%%.*}; rest=${cur#*.}; minor=${rest%%.*}; patch=${rest#*.}
if printf '%s\n' "$log" | grep -qE '^[a-z]+(\([^)]*\))?!:|^BREAKING CHANGE'; then
  if [ "$major" = 0 ]; then minor=$((minor + 1)); patch=0; else major=$((major + 1)); minor=0; patch=0; fi
elif printf '%s\n' "$log" | grep -qE '^feat(\([^)]*\))?:'; then
  minor=$((minor + 1)); patch=0
elif printf '%s\n' "$log" | grep -qE '^fix(\([^)]*\))?:'; then
  patch=$((patch + 1))
else
  exit 0
fi
echo "$major.$minor.$patch"
