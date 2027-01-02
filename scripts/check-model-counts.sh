#!/bin/sh
# A pkg/verify model's explored space is asserted exactly: `states_len() == N` and
# `generated_edges() == M`, never a lower bound, so a model that loses a branch fails. Fails if
#   1. a test asserts a lower bound on a space's states or edges,
#   2. a test asserts a space's states without its edges in the same assertion, or a test file
#      explores more spaces than it asserts exactly, or
#   3. given BASE, a line asserting a count changed since BASE and PR_BODY has no line
#      `model-states: <old> -> <new>, <reason>`.
# Usage: scripts/check-model-counts.sh [BASE]
set -u
cd "$(dirname "$0")/.."
. scripts/lib/pr-body.sh
bad=0
low=$(grep -rnE '(states_len|generated_edges)\(\) *>' pkg apps --include='*_tests.blood')
if [ -n "$low" ]; then
  echo "$low"
  echo "-> assert the exact count: (states_len() == N && generated_edges() == M), measured."
  bad=1
fi
exact='states_len\(\) *== *[0-9_]+ *&& *[A-Za-z_.]*generated_edges\(\) *== *[0-9_]+'
half=$(grep -rnE 'states_len\(\) *==|generated_edges\(\) *==' pkg apps --include='*_tests.blood' | grep -vE "$exact")
if [ -n "$half" ]; then
  echo "$half"
  echo "-> assert states and edges together: (states_len() == N && generated_edges() == M), measured."
  bad=1
fi
for f in $(grep -rlE '\.explore\(' pkg apps --include='*_tests.blood'); do
  spaces=$(grep -cE '\.explore\(' "$f")
  asserted=$(grep -cE "$exact" "$f")
  if [ "$asserted" -lt "$spaces" ]; then
    echo "$f: explores $spaces spaces and asserts $asserted exactly"
    bad=1
  fi
done
if [ $# -ge 1 ]; then
  changed=$(git diff -U0 "$1" -- 'pkg/*_tests.blood' 'apps/*_tests.blood' | grep -E '^[-+][^-+].*(states_len|generated_edges)\(\) *==')
  reason=$(pr_lines model-states | grep -E '^model-states: *[^ ].*->.*,' | head -1)
  if [ -n "$changed" ] && [ -z "$reason" ]; then
    echo "$changed"
    echo "-> a model's state or edge count changed: say why in the PR body with a line: model-states: <old> -> <new>, <reason>"
    bad=1
  fi
  [ -n "$changed" ] && [ -n "$reason" ] && echo "model counts changed. Allowed by the PR body: $reason"
fi
exit $bad
