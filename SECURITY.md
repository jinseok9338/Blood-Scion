# Security policy

## Reporting a vulnerability

Report privately through GitHub: **Security → Report a vulnerability** on this repository. Do not open a public issue.

Include what is affected, how to reproduce it, and the version (`bloodline-server` prints it at start). You will get an answer within 7 days, and a fix or a plan within 30 days of a confirmed report.

## Supported versions

Only the latest release gets security fixes.

## Verifying a release

Each release carries `provenance.sigstore.json` (SLSA build provenance for the binaries and the SBOM) and `sbom.cdx.json` (CycloneDX 1.6: the Blood toolchain and every locked package with its hash). Check a binary with `gh attestation verify bloodline-server-linux-x86_64 --repo jinseok9338/Blood-Scion`.

## Cryptography

Every primitive the server and `bl` use. All are Blood 0.0.26's own implementations (see Known limits). Inbound TLS is not here: it ends at the reverse proxy.

| Use | Primitive | Code | Why it is enough |
|---|---|---|---|
| Changeset and blob ids | SHA-256 | `pkg/bloodline/model.blood` | Approved hash. The changeset encoding starts with `scion.changeset.v2` and the repository names its `format`, so a new hash means a new tag and format, never ids that silently change meaning. FIPS 180-2 vectors (`model_tests.blood`) catch a changed implementation. |
| Tokens | 32 bytes from the OS (`getentropy`), base64url | `pkg/bloodline/server/auth.blood` | 256 random bits. |
| Tokens file | SHA-256 of each token | `pkg/bloodline/server/auth.blood` | A 256-bit random token cannot be guessed from its hash, so no salt or slow hash is needed. The file never holds a token. |
| Upload ids | 16 bytes from the OS | `pkg/bloodline/upload.blood` | 128 bits: only the client that opened an upload can add to it. |
| Maps keyed by client-chosen paths and ids | SipHash, 128-bit key drawn from the OS at each start and kept only in memory | `index.blood`, `main_ids.blood`, `pack.blood` | Crafted paths cannot pile into one bucket. |
| Requests to S3 or R2 | AWS SigV4: HMAC-SHA256 and SHA-256 | `pkg/bloodline/s3.blood` | Approved MAC. Signatures equal botocore's for the same requests (`s3_tests.blood`). |
| PostgreSQL login | SCRAM-SHA-256 | `pg` package | MD5 is refused; a cleartext password is sent only inside TLS. |
| Connections to S3, R2 and PostgreSQL | TLS 1.3 only: AES-GCM or ChaCha20-Poly1305, X25519 or P-256, ECDSA, Ed25519 or RSA-PSS certificates checked against the system roots | `tls` package | TLS 1.2 and older, RSA PKCS#1 v1.5 and SHA-1 signatures are refused. Plaintext is refused off loopback. |
| Log record checksum | BLAKE3 | `pkg/bloodline/repo.blood`, `paged.blood` | Not a security control, see below. |
| Locked dependencies | BLAKE3 in `package.lock` | Blood toolchain | The toolchain's own content hash. Releases add SLSA provenance and the SBOM. |

**BLAKE3 in the log stays (decided 2026-12-30).** Each log record carries the BLAKE3 hash of its body, so replay stops at a record torn by a power cut and a read refuses a record that changed on disk since replay. It finds accidents, not attacks: whoever can write the log can write a matching hash too, whatever the hash. The log is as trustworthy as the disk and database holding it, which should be writable by the server's account alone. So this is not a cryptographic use (ASVS 11.4.1), and moving to SHA-256 would change the format of every repository without protecting anything more. A log that must resist whoever stores it needs a keyed MAC (HMAC-SHA256 with a key the store does not have) and a new format.

**Keys and secrets.**
- Operator tokens (the tokens file): `bl token operator` shows each once; the file keeps the hash, name and expiry. To rotate one, add a new line and remove the old; to revoke one, remove its line. Both take effect at restart.
- Issued tokens: `bl token create` shows each once; the server keeps the hash, scopes, user and expiry in its `directory/` log. Give each person and job its own, with `--days` (at most 366). `bl token revoke <server> <user> <id> --why <reason>` withdraws one, refused from its next request on, without a restart.
- S3 keys and the database password come from the operator, preferably through `BLOODLINE_<NAME>_FILE`. They are never logged or answered. Scope the S3 key to one bucket and the database role to `SELECT` and `INSERT` on `scion_log`. To rotate, change the secret and restart.
- The SipHash key is drawn at every start and never written down.

## Data the server holds

| Class | What | Who may read it | How it is protected |
|---|---|---|---|
| Secrets | tokens, token hashes, S3 keys, database password | the operator | Tokens travel only in the `Authorization` header, never in a URL. None is logged or sent in an answer. |
| Repository content | blobs, paths, messages | the operator, and tokens whose user has at least `read` on the repository and whose scopes cover it | TLS at the proxy; `Cache-Control: no-store` on every answer; at rest, the stores' encryption (Known limits). |
| Personal data | `author` (the token's name with tokens), `time` | as the repository's content | As content. History is append-only and cannot forget a name: name tokens after roles where that matters. |
| Audit log | time, route, status, token name, cause of a failure | the operator | Written to standard error without tokens; ship it off the host. |

## Uploaded files

The server stores any bytes and never runs, renders, unpacks or inspects them, so it checks no file type and scans for no malware (decided 2026-12-29). Blobs live in one pack under their hash, never at a path a client chose, and are served only as `application/octet-stream` with `Content-Disposition: attachment` and `X-Content-Type-Options: nosniff`. Whoever runs repository content (a developer, CI) must treat it as untrusted, as with any git host; scan there if you need to. A blob is at most 256 MiB, and at most 64 unfinished uploads per repository (16 GiB of disk for each repository) wait until they finish or the server restarts; the 65th is refused until then. Blobs uploaded but named by no commit stay on disk, and only agents have a byte quota.

## Known limits

- Blood's TLS and cryptography, including the SHA-256 used for ids and the HMAC-SHA256 used to sign S3 requests, are unaudited (Blood's own warning). Terminate TLS in front of the server with an audited implementation.
- The same unaudited TLS carries the server's own connections to S3 or R2 and to PostgreSQL. Blood 0.0.26 has an OpenSSL backend (`tls.openssl`), but only on Linux, and its HTTP client cannot be told to use it. For PostgreSQL, run an audited TLS proxy next to the server (stunnel, HAProxy) and give `BLOODLINE_PG_URL` its loopback address; the server allows no `sslmode` only there. For S3 no such workaround is offered: the request signature covers the host name, so a proxy on 127.0.0.1 would break it.
- The server sees no client address (Blood 0.0.26's HTTP server gives none), so it cannot limit or log by address, and requests with no token or a wrong one (401) are not rate limited at all: the proxy in front has to limit per address and keep the access log (README, Deploying, with a Caddy example).
- Progress against OWASP ASVS 5.0 level 2 is tracked in GitHub issues.
- The server does not encrypt what it stores. Turn on encryption at rest in the stores (server-side encryption for R2 or S3, an encrypted volume for the repository directory and PostgreSQL).
