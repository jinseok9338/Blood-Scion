# Blood Scion

A small version control server in the spirit of Meta's [Mononoke](https://github.com/facebook/sapling/tree/main/eden/mononoke), written in [Blood](https://github.com/anomalyco/blood).

Clients send changes; the **server** puts them on a single `main`, rebasing on the server (pushrebase). People and agents who edit different files never fetch, rebase and retry: their land succeeds the first time.

> **Status: early.** Blood itself is pre-1.0 (this repository pins 0.0.26), and Blood's TLS and cryptography, including the SHA-256 used for ids, are unaudited. Put the server behind a TLS reverse proxy and treat it as a tool for teams that can tolerate an early project.

## Why

Measured against git on the same history (a real repository's 1,452 first-parent commits replayed into both, squashed into one line), on a busy laptop:

| | git | Scion |
|---|---|---|
| 16 writers landing different files at once | 58.5 s, 1,699 push retries, worst commit waited 50 s | **14.1 s, 0 retries**, worst 0.85 s |
| One commit published (upload, commit, land) | 60.6 ms (`git push`) | **9.8 ms** |
| Fetch the tree (5,135 files) | 1.66 s (`git clone`) | **1.0–1.4 s** (`scn clone`) |
| Status, nothing changed | 0.047 s | **0.04 s** |
| Storage | **72 MB** | 86 MB |

The trade-off: conflicts are decided per **file**. Two edits to different lines of the same file are a conflict (409) that the client resolves with `scn rebase`, where git's rebase would merge them. Mononoke makes the same choice. In two real repositories, 10.2% and 5.0% of commits shared a file with one landed in the previous 10 minutes: in the first through a few core source files, in the second mostly through generated translation files.

## Quick start

Build with Blood 0.0.26, or take `scion-linux-x86_64` and `scn-linux-x86_64` from the [releases](../../releases).

```sh
blood build scn.main -o scn          # one binary: client and server

scn serve myrepo -p 8080              # serve a repository (created if missing), on 127.0.0.1 without tokens
scn clone http://localhost:8080 work  # in another terminal
cd work
echo hello > hello.txt
scn status                            # A hello.txt
scn commit -m "add hello"             # a draft on the server; main does not move
scn land                              # onto main, then pull
scn log
```

If a land is refused because main changed the same files: `scn rebase`, fix the files marked `C` (main's version is under `.scn/theirs/`), then `scn commit` and `scn land` again.

**Access.** Without `SCION_TOKENS_FILE` the server listens on 127.0.0.1 only. To serve others, make a token per user or CI job and put the printed line in that file:

```sh
scn token alice                 # prints the token once; the file line goes to stderr
scn token ci --read-only --days 30
SCION_TOKENS_FILE=tokens scn serve myrepo -p 8080
SCN_TOKEN=scn_... scn clone http://server:8080 work
```

The file holds only each token's SHA-256, its role (`read` or `write`), a name and an expiry. Remove a line and restart to revoke a token. Each token may make `SCION_RATE` requests a second (default 50, bursts of 500); more get 429. A commit's author is the token's name.

**Request and audit log.** The server writes JSON lines to standard error: one `request` line per answered request (token name, method, route pattern such as `/land/{id}`, status, `took_us`), and for every refusal or failure a `refused` or `failed` line with its cause (401, 403, 429, store errors, disk errors). Tokens are never logged; clients get only generic reasons for 5xx answers. Ship standard error off the host. Put a TLS proxy in front: tokens must not cross a network in plain HTTP.

A running server describes itself and its whole API at `GET /llms.txt`. `GET /health` answers main once the blob and log stores answer, and 503 while one does not. On SIGTERM or SIGINT the server stops accepting connections and gives requests in flight 30 s to finish. `GET /metrics` gives, in the Prometheus text format, how many requests each route answered with each status and how long they took (`scion_request_seconds`): lands are `route="/land/{id}"`, refused ones `status="409"`. It needs a token like any read, so a scraper gets its own: `scn token metrics --read-only`.

To keep blobs in an S3-compatible bucket as well (S3, R2), so that a lost disk does not lose them, set all of `SCION_S3_ENDPOINT` (e.g. `https://<account>.r2.cloudflarestorage.com`), `SCION_S3_BUCKET`, `SCION_S3_ACCESS_KEY` and `SCION_S3_SECRET_KEY`, and optionally `SCION_S3_REGION` (default `us-east-1`). The endpoint must be `https://` unless it is on 127.0.0.1, ::1 or localhost.

To keep the log in PostgreSQL as well, set `SCION_PG_URL` (e.g. `postgres://user:pass@host/db`) and optionally `SCION_PG_REPO` (default `main`; one database can hold several repositories). Off this machine the URL must set `sslmode=require` or `sslmode=verify-full` (both check the certificate and the host name); the server refuses to start otherwise. Any `SCION_<NAME>` setting can instead come from a file named by `SCION_<NAME>_FILE` (Docker and Kubernetes secrets). The database role needs only `SELECT` and `INSERT` on `scion_log` once the table exists. With both a bucket and a database, a server started on an empty folder serves the same main, history and files; several servers on one database land in one order, and each read of main (`/head`, `/log`, `/files`, `/list`) first asks the database what the others landed, so a read on one server sees a landing on another that answered before it. That costs one database round trip per read: measured on one MacBook Pro with PostgreSQL in Docker, about 3,400 `/head` a second per server instead of about 44,000 without a database.

## How it works

- **Changesets** list only the files that changed, like Mononoke's Bonsai changesets. A changeset's id is the SHA-256 hash of a fixed encoding; a blob's id is the hash of its bytes.
- **The log** (`log`) is append-only. Every landing appends one record and is synced before the server answers. Restarting replays it into an in-memory index of paths, blob ids and changeset ids; a changeset's author, message and changes are read back from the log when `/log` or a landed draft needs them. With a database configured, each record is first written there at the next position; a server that finds the position taken reads what it missed and plans again.
- **Blobs** live in one append-only pack (`blobs.pack`), zstd-compressed, as a delta from the previous version of the same path when that is smaller. `scn repack <dir>`, run while the server is stopped, rewrites the pack like `git gc`: main's version of each file whole, older versions as deltas from newer ones, up to 50 deep. Measured on vuejs/core (6,699 commits): 15.1 MB to 10.9 MB in 4.5 s, clone of main 0.11-0.13 s to 0.10-0.11 s, reading old versions about twice as slow (pnpm-lock.yaml median 1.2 ms to 2.8 ms). With a bucket configured, each record is also put there before the upload is answered, and a blob missing from the pack is read back from the bucket.
- **Format:** the file `format` in the repository directory names the format its log and pack are written in (now 1), and with a database each format a server used is a row at position minus that number. A server refuses a repository in a newer format before changing anything in it, so going back to an older release after a format change fails at start instead of cutting off records it cannot read. A repository from before this file existed is format 1 and gets the file on its next start. Releases before v0.31 do not check it.
- **Durability** is tested by cutting power at every disk operation of a landing and checking what a restart serves (912 cuts over HTTP), plus randomized commit, land and restart sequences.
- **Specification:** what is reproduced from Mononoke and what is not is in [issue #11](../../issues/11).

## Development

```sh
./scripts/test-services.sh           # SeaweedFS and PostgreSQL in Docker for the store tests
blood check && blood test && blood lint
./scripts/check-comments.sh && ./scripts/check-size.sh
```

Conventions for people and agents are in [AGENTS.md](AGENTS.md); plans and work live in [GitHub issues](../../issues).

## License

MIT
