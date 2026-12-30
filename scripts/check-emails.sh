#!/bin/sh
# Fails if a commit in BASE..HEAD has an author or committer email outside the allowed list:
# the owner's address, and GitHub's no-reply addresses (web merges, Actions bots, users who keep
# their email private). Usage: scripts/check-emails.sh BASE [HEAD]
set -eu
base=$1
head=${2:-HEAD}
allowed() {
  case "$1" in
    jinseok9338@gmail.com) return 0 ;;
    noreply@github.com) return 0 ;;
    *@users.noreply.github.com) return 0 ;;
  esac
  return 1
}
bad=0
for c in $(git rev-list "$base..$head"); do
  for who in "author $(git log -1 --format=%ae "$c")" "committer $(git log -1 --format=%ce "$c")"; do
    email=${who#* }
    if ! allowed "$email"; then
      echo "$c ${who%% *} <$email>: $(git log -1 --format=%s "$c")"
      bad=1
    fi
  done
done
[ "$bad" -eq 0 ] && exit 0
echo "Commit only as jinseok9338@gmail.com or a GitHub no-reply address. Set git config user.email and rewrite these commits (git commit --amend --reset-author)."
exit 1
