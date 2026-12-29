# Security policy

## Reporting a vulnerability

Report privately through GitHub: **Security → Report a vulnerability** on this repository. Do not open a public issue.

Include what is affected, how to reproduce it, and the version (`scion` prints it at start). You will get an answer within 7 days, and a fix or a plan within 30 days of a confirmed report.

## Supported versions

Only the latest release gets security fixes.

## Verifying a release

Each release carries `provenance.sigstore.json` (SLSA build provenance for the binaries and the SBOM) and `sbom.cdx.json` (CycloneDX 1.6: the Blood toolchain and every locked package with its hash). Check a binary with `gh attestation verify scion-linux-x86_64 --repo jinseok9338/Blood-Scion`.

## Known limits

- Blood's TLS and cryptography, including the SHA-256 used for ids and the HMAC-SHA256 used to sign S3 requests, are unaudited (Blood's own warning). Terminate TLS in front of the server with an audited implementation.
- Progress against OWASP ASVS 5.0 level 2 is tracked in GitHub issues.
- The server does not encrypt what it stores and does not scan uploads. Turn on encryption at rest in the stores (server-side encryption for R2 or S3, an encrypted volume for the repository directory and PostgreSQL), and treat downloaded files as untrusted: blobs are served as `application/octet-stream` with `Content-Disposition: attachment`.
