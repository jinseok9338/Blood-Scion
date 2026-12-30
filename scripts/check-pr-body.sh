#!/bin/sh
# Fails unless the pull request body in the GitHub event file has each section below with text,
# or `n/a: <reason>`. Template hints in <!-- --> do not count. docs: PRs and PRs opened by
# GitHub Actions are exempt.
# Usage: scripts/check-pr-body.sh EVENT_JSON
set -eu
event=$1
title=$(jq -r '.pull_request.title // ""' "$event")
author=$(jq -r '.pull_request.user.login // ""' "$event")
case "$title" in docs:* | docs\(*) echo "docs PR: exempt"; exit 0 ;; esac
[ "$author" = "github-actions[bot]" ] && { echo "opened by GitHub Actions: exempt"; exit 0; }
body=$(jq -r '.pull_request.body // ""' "$event" | tr -d '\r')
bad=0
for heading in "Order (typestate)" "State/concurrency (pkg/verify)" "Invariants (requires/ensures)" "Resources" "Mutation evidence"; do
  text=$(printf '%s\n' "$body" | awk -v h="## $heading" '
    $0 == h { on = 1; next }
    on && /^## / { exit }
    on && NF && !/^<!--.*-->$/ { print }')
  if [ -z "$text" ]; then
    echo "missing or empty: ## $heading"
    bad=1
  elif printf '%s\n' "$text" | head -1 | grep -qiE '^n/a:? *$'; then
    echo "n/a without a reason: ## $heading (write n/a: <reason>)"
    bad=1
  fi
done
[ "$bad" -eq 0 ] && exit 0
echo "Fill in every section of .github/pull_request_template.md."
exit 1
