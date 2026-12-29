#!/bin/sh
found=$(grep -rnE '(^|[[:space:]])//([^/]|$)' --include='*.blood' . | grep -vE '//[[:space:]]*(shortcut|Kernel|Reference|Test):')
[ -z "$found" ] && exit 0
echo "$found"
echo "// comments are banned. Use names, test names or /// docs."
exit 1
