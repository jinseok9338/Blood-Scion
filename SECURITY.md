# Security policy

## Reporting a vulnerability

Report privately through GitHub: **Security → Report a vulnerability** on this repository. Do not open a public issue.

Include what is affected, how to reproduce it, and the version (`scion` prints it at start). You will get an answer within 7 days, and a fix or a plan within 30 days of a confirmed report.

## Supported versions

Only the latest release gets security fixes.

## Known limits

- Blood's TLS and cryptography, including the BLAKE3 used for ids and the HMAC-SHA256 used to sign S3 requests, are unaudited (Blood's own warning). Terminate TLS in front of the server with an audited implementation.
- Progress against OWASP ASVS 5.0 level 2 is tracked in GitHub issues.
