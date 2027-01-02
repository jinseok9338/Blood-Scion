#!/bin/sh
# A pkg/verify model's explored space is asserted exactly: `states_len() == N` and
# `generated_edges() == M`, never a lower bound, so a model that loses a branch fails. Fails if
#   1. a test asserts a lower bound on a space's states or edges, or
#   2. given BASE, a line asserting a count changed since BASE and PR_BODY has no line
#      `model-states: <old> -> <new>, <reason>`.
# Usage: scripts/check-model-counts.sh [BASE]
set -u
cd "$(dirname "$0")/.."
bad=0
low=$(grep -rnE '(states_len|generated_edges)\(\) *>' pkg apps --include='*_tests.blood')
if [ -n "$low" ]; then
  echo "$low"
  echo "-> assert the exact count: (states_len() == N && generated_edges() == M), measured."
  bad=1
fi
if [ $# -ge 1 ]; then
  changed=$(git diff -U0 "$1" -- 'pkg/*_tests.blood' 'apps/*_tests.blood' | grep -E '^[-+][^-+].*(states_len|generated_edges)\(\) *==')
  reason=$(printf '%s\n' "${PR_BODY:-}" | tr -d '\r' | grep -E '^model-states: *[^ ].*->.*,' | head -1)
  if [ -n "$changed" ] && [ -z "$reason" ]; then
    echo "$changed"
    echo "-> a model's state or edge count changed: say why in the PR body with a line: model-states: <old> -> <new>, <reason>"
    bad=1
  fi
  [ -n "$changed" ] && [ -n "$reason" ] && echo "model counts changed. Allowed by the PR body: $reason"
fi
exit $bad
