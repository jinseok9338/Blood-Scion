# Sourced by the scripts that let a pull request say why it changes what they guard.
# pr_lines KEY: the lines of PR_BODY that start with `KEY:`, carriage returns dropped (a body
# edited on GitHub ends its lines with CRLF).
pr_lines() { printf '%s\n' "${PR_BODY:-}" | tr -d '\r' | grep -E "^$1:"; }
