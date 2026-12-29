#!/bin/sh
limit=300
over=$(find . -name '*.blood' -not -path './.blood/*' -exec wc -l {} + | awk -v l=$limit '$2 != "total" && $1 > l')
[ -z "$over" ] && exit 0
echo "$over"
echo "Files over $limit lines: split them where the code already divides (see AGENTS.md)."
exit 1
