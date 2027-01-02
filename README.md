# Bloodline

A small version control server in the spirit of Meta's [Mononoke](https://github.com/facebook/sapling/tree/main/eden/mononoke), written in [Blood](https://github.com/anomalyco/blood).

Clients send changes; the **server** puts them on a single `main`, rebasing on the server (pushrebase). People and agents who edit different files never fetch, rebase and retry: their land succeeds the first time.

> **Status: early.** Blood itself is pre-1.0 (this repository pins 0.0.26), and Blood's TLS and cryptography, including the SHA-256 used for ids, are unaudited. Put the server behind a TLS reverse proxy and treat it as a tool for teams that can tolerate an early project.

## Why

Measured against git on the same history (a real repository's 1,452 first-parent commits replayed into both, squashed into one line), on a busy laptop:

| | git | Bloodline |
|---|---|---|
| 16 writers landing different files at once | 58.5 s, 1,699 push retries, worst commit waited 50 s | **14.1 s, 0 retries**, worst 0.85 s |
| One commit published (upload, commit, land) | 60.6 ms (`git push`) | **9.8 ms** |
| Fetch the tree (5,135 files) | 1.66 s (`git clone`) | **1.0–1.4 s** (`bl clone`) |
| Status, nothing changed | 0.047 s | **0.04 s** |
| Storage | **72 MB** | 86 MB |

The trade-off: conflicts are decided per **file**. Two edits to different lines of the same file are a conflict (409) that the client resolves with `bl rebase`, where git's rebase would merge them. Mononoke makes the same choice. In two real repositories, 10.2% and 5.0% of commits shared a file with one landed in the previous 10 minutes: in the first through a few core source files, in the second mostly through generated translation files.

## Quick start

Build with Blood 0.0.26, or take `bloodline-server-linux-x86_64` and `bl-linux-x86_64` from the [releases](../../releases).

```sh
blood build bl.main -o bl           # one binary: client and server

bl serve repos -p 8080               # serve a folder of repositories (made if missing), on 127.0.0.1 without tokens
bl clone http://localhost:8080/r/default/main work  # in another terminal
cd work
echo hello > hello.txt
bl status                            # A hello.txt
bl commit -m "add hello"             # a draft on the server; main does not move
bl land                              # onto main, then pull
bl log
```

If a land is refused because main changed the same files: `bl rebase`, fix the files marked `C` (main's version is under `.bl/theirs/`), then `bl commit` and `bl land` again.

**Access.** Without `BLOODLINE_TOKENS_FILE` the server listens on 127.0.0.1 only. To serve others, make an operator's token and put the printed line in that file; then make users, give them roles, and have the server issue each a token:

```sh
bl token operator root --days 366   # prints the token once; the file line goes to stderr
BLOODLINE_TOKENS_FILE=tokens bl serve repos -p 8080
export BL_TOKEN=bl_...          # the operator's
bl user create http://server:8080 ada
bl role grant http://server:8080 acme ada --role land
bl token create http://server:8080 ada --scope acme:land --days 30   # prints ada's token once
bl token list http://server:8080 ada
bl token revoke http://server:8080 ada <id> --why lost
```

**Sign-in with OpenID Connect.** Set `BLOODLINE_OIDC_ISSUER` (the provider's `iss`, such as `https://token.actions.githubusercontent.com` or `https://accounts.google.com`; use `https://`) and `BLOODLINE_OIDC_AUDIENCE` (the `aud` its ID tokens carry for this server), both or neither. The operator links a user's sign-in at that provider (`PUT /users/{name}/identities` with `{"issuer", "subject"}`); then `bl login http://server:8080 --id-token-file F --scope acme:land --days 1` trades an ID token of that sign-in for a token of the user, no stronger than the user (`POST /login/oidc`, see `/llms.txt`). The server fetches the provider's keys from its `/.well-known/openid-configuration`, so it must be able to reach the provider.

The file holds only operator lines: each token's SHA-256, `operator`, a name and an expiry. Issued tokens are kept as SHA-256 hashes in the server's `directory/` log; each must expire (at most 366 days, and no later than the token that issued it: `bl token operator` makes one for `--days` 1 to 366, default 90, so make it for longer than the tokens it should issue), carries scopes (`org` or `org/repo` with a role cap) and acts with the lower of its scope and its user's role; a revoked one is refused on its next request. An agent's owner issues, lists and revokes the agent's tokens with its own token (`bl token create http://server:8080 bot --scope acme:submit`), each scope at most what the owner's token may do there. Each user may make `BLOODLINE_RATE` requests a second with all its tokens together, and each operator's token under its name (default 50, bursts of 500); more get 429. Each user may upload 8 GiB a day (an agent 2 GiB) unless the operator sets another limit (`bl agent limits <server> <user> --bytes N`); past it, uploads get 429 until enough of the last day has aged out. The operator's tokens have no limit, and the server does not watch free disk space (Blood cannot read it yet), so watch it from outside. A commit's author is the token's user.

**Repositories.** One server keeps many repositories, each named `org/repo` and served under `/r/{org}/{repo}` (`git clone http://server:8080/r/acme/web` works too). A new folder starts with `default/main`; a folder holding one repository of an older version becomes `default/main` in place at the first start. `bl repo list http://server:8080` lists them (`GET /repos`: all for the operator, else those the token may read); with the operator's token, or `admin` on the org, `bl repo create http://server:8080 acme/web` makes one (`POST /repos`) and `bl repo delete http://server:8080 acme/web` deletes one for good (`DELETE /repos/acme/web`). The server also keeps users, orgs and nested teams (in `directory/` of its folder): `bl user create http://server:8080 ada`, `bl org create http://server:8080 acme`, `bl team create http://server:8080 acme/web --parent eng`, `bl team add http://server:8080 acme/web ada`, and `disable <name> --why <reason>` for each; changes need the operator's token. A read shows a token only what it may read: the orgs it may read a repository of (404 for the rest, as for a missing one), their roles on all of the org and on those repositories, an org's teams only with `read` on all of it, and of the users only its own and that user's agents; the operator sees everything. With S3 or PostgreSQL configured (below), each repository keeps its records there under a key of its own.

**Request and audit log.** The server writes JSON lines to standard error: one `request` line per answered request (token name, method, route pattern such as `/r/{org}/{repo}/land/{id}`, status, `took_us`), and for every refusal or failure a `refused` or `failed` line with its cause (401, 403, 429, store errors, disk errors). Tokens are never logged; clients get only generic reasons for 5xx answers. Ship standard error off the host. Put a TLS proxy in front: tokens must not cross a network in plain HTTP.

A running server describes itself and its whole API at `GET /llms.txt`. `GET /list` answers at most 1,000 files at a time: ask for more in pages with `limit` and `after`, and a listing of more without `limit` is refused (400). `GET /health` answers `ok` from memory, without a token and without asking any store. It is answered on the thread that answers reads, and like any request it gets 503 `busy` while the open-file limit is nearly used up (Deploying), so it says the process is up and taking requests, not that every repository is. `GET /r/{org}/{repo}/health` needs a token and answers that repository's main once its blob and log stores answer, and 503 while one does not. On SIGTERM or SIGINT the server stops accepting connections and gives requests in flight 30 s to finish. `GET /metrics` gives, in the Prometheus text format, how many requests each route answered with each status and how long they took (`bloodline_request_seconds`): lands are `route="/r/{org}/{repo}/land/{id}"`, refused ones `status="409"`. It needs an operator's token (403 for any other): give the scraper an operator line of its own in the tokens file (`bl token operator metrics`), so it can be revoked alone.

To keep blobs in an S3-compatible bucket as well (S3, R2), so that a lost disk does not lose them, set all of `BLOODLINE_S3_ENDPOINT` (e.g. `https://<account>.r2.cloudflarestorage.com`), `BLOODLINE_S3_BUCKET`, `BLOODLINE_S3_ACCESS_KEY` and `BLOODLINE_S3_SECRET_KEY`, and optionally `BLOODLINE_S3_REGION` (default `us-east-1`). `default/main` keeps its blobs at the top of the bucket, as servers of one repository did, and every other repository under `<org>/<repo>/<key>/`. The endpoint must be `https://` unless it is on 127.0.0.1, ::1 or localhost.

To keep the log in PostgreSQL as well, set `BLOODLINE_PG_URL` (e.g. `postgres://user:pass@host/db`) and optionally `BLOODLINE_PG_REPO` (default `main`): `default/main` keeps its records under that name, as servers of one repository did, and every other repository under `<BLOODLINE_PG_REPO>/<org>/<repo>/<key>`, so one database holds many servers and repositories. Off this machine the URL must set `sslmode=require` or `sslmode=verify-full` (both check the certificate and the host name); the server refuses to start otherwise. Any `BLOODLINE_<NAME>` setting can instead come from a file named by `BLOODLINE_<NAME>_FILE` (Docker and Kubernetes secrets). The database role needs only `SELECT` and `INSERT` on `scion_log` once the table exists. With both a bucket and a database, a server started on an empty folder serves the same main, history and files; several servers on one database land in one order, and each read of main (`/head`, `/log`, `/files`, `/list` of `default/main`) first asks the database what the others landed, so a read on one server sees a landing on another that answered before it. That costs one database round trip per read: measured on one MacBook Pro with PostgreSQL in Docker, about 3,400 `/head` a second per server instead of about 44,000 without a database (measured before those reads moved to the workers, below). With a database, every route of a repository, reads included, runs on the 8 worker threads instead of the read thread, so a slow or unreachable database holds up only requests to repositories, never `/health` or the directory; such reads count toward the 64 requests that may run or wait for a worker, and past that are answered 503 with `Retry-After: 1`.

## How it works

- **Changesets** list only the files that changed, like Mononoke's Bonsai changesets. A changeset's id is the SHA-256 hash of a fixed encoding; a blob's id is the hash of its bytes.
- **The log** (`log`) is append-only. Every landing appends one record and is synced before the server answers. Restarting replays it into an in-memory index of paths, blob ids and changeset ids; a changeset's author, message and changes are read back from the log when `/log` or a landed draft needs them. With a database configured, each record is first written there at the next position; a server that finds the position taken reads what it missed and plans again.
- **Blobs** live in one append-only pack (`blobs.pack`), zstd-compressed, as a delta from the previous version of the same path when that is smaller. `bl repack <dir>`, run while the server is stopped, rewrites the pack like `git gc`: main's version of each file whole, older versions as deltas from newer ones, up to 50 deep. Measured on vuejs/core (6,699 commits): 15.1 MB to 10.9 MB in 4.5 s, clone of main 0.11-0.13 s to 0.10-0.11 s, reading old versions about twice as slow (pnpm-lock.yaml median 1.2 ms to 2.8 ms). It also drops uploaded blobs that no draft and no version of main names, once an earlier `bl repack` found them so at least `--keep-days` days before (default 7; `0` drops them at once). The pack records no upload time, so the first repack only notes them, with its own time, in `blobs.unnamed`; losing that file only delays the drop, and a backup need not copy it. A blob dropped this way answers 404 like one never uploaded. Redacted blobs keep their tombstone. With a bucket configured, each record is also put there before the upload is answered, and a blob missing from the pack is read back from the bucket.
- **Format:** the file `format` in the repository directory names the format its log and pack are written in (now 1), and with a database each format a server used is a row at position minus that number. A server refuses a repository in a newer format before changing anything in it, so going back to an older release after a format change fails at start instead of cutting off records it cannot read. A repository from before this file existed is format 1 and gets the file on its next start. Releases before v0.31 do not check it.
- **Durability** is tested by cutting power at every disk operation of a landing and checking what a restart serves (95 cuts over HTTP), plus every sequence of commits, landings and restarts of three drafts on two files (34,584 states) checked against a model of pushrebase, on the index and on disk.
- **Specification:** what is reproduced from Mononoke and what is not is in [issue #11](../../issues/11).

## Deploying

The server speaks plain HTTP. Put a TLS reverse proxy with an audited TLS stack in front of it (Caddy below) and keep the server itself on loopback or a private network. Behind a proxy, always set `BLOODLINE_TOKENS_FILE`: the proxy makes even a 127.0.0.1 server reachable from the network. With tokens the server listens on every address, so the container network, the unit's address filter or a firewall must keep its port private.

`bloodline-server <repo dir> [port]` (default 8080) reads `BLOODLINE_TOKENS_FILE`, `BLOODLINE_RATE`, `BLOODLINE_OIDC_ISSUER`, `BLOODLINE_OIDC_AUDIENCE`, `BLOODLINE_S3_ENDPOINT`, `BLOODLINE_S3_BUCKET`, `BLOODLINE_S3_ACCESS_KEY`, `BLOODLINE_S3_SECRET_KEY`, `BLOODLINE_S3_REGION`, `BLOODLINE_PG_URL`, `BLOODLINE_PG_REPO`, and `BLOODLINE_<NAME>_FILE` for each of them except the tokens file, all described above. It logs to standard error and stops on SIGTERM. It holds at most the open-file limit less 64 connections and closes one past that at once. Each open repository also keeps about 14 descriptors open (measured on macOS), from the same limit, so those 64 run out from about 5 repositories on: then a flood of connections can leave a write or the git export without a file to open, and from about 11 repositories on at the limit of 256 every request, `/health` too, is answered 503. Set the limit to at least 14 per repository plus the connections you want (`LimitNOFILE=65536` below). Within 16 connections of that cap (measured in open descriptors) it answers new requests 503 with `Retry-After: 1` and closes the connection, so a client hears why; requests that continue an upload (`/uploads/{id}`) still go through. `bl` waits and sends a request answered so again, up to four times. At start it raises its soft open-file limit to 65,536, or as far as the hard limit lets it (on macOS to 10,240 if the system refuses more), and uses the limit in effect. Each open repository holds about 14 descriptors, counted in the same limit: An allowed `POST /repos` (after the token check) is answered 507 `files` once another repository's files would leave fewer than 64 connections (checked by opening that many descriptors and seeing where they land). A server whose repositories need more than its limit (16 descriptors each plus 64) does not start and says how many it needs; a root made under a limit starts again under it. Raise the hard limit with `ulimit -Hn` or systemd's `LimitNOFILE=` for more repositories or connections. Reads are answered on one thread, writes and uploads on 8 worker threads, and blobs are compressed on one thread of its own, so the encoders' memory is held once and not once per worker; after each write the freed heap is handed back to the system. On macOS the system allocator keeps freed memory cached for reuse, so during a large import the server's footprint can read several times its Linux peak (a git.git import: 177–310 MB on macOS, 61–63 MB on Linux). Setting `MallocLargeCache=0` in its environment keeps it near 34 MB, at about a third more import time (102 → 133 s). Without a database a read never waits for a disk sync or a pack write; with one, a read of a repository asks the database what other servers landed and syncs what it learns, on a worker. Writers waiting for a sync share one. A read sees a commit or a landing only once it is on disk, the same moment the client that wrote it hears back, so nothing a read saw can vanish in a power cut. When 64 writes are running or waiting, the next one gets 503 with `Retry-After: 1`.

The proxy must read a whole request head before it opens a connection to the server (Caddy and nginx do). The server gives a head up to 60 s to arrive, so without that, a couple of hundred connections that each send a header line every few seconds hold every connection the server has, for anyone, with no token (measured: 192 such connections kept `/health` unanswered for 60 s at the limit of 256).

**Limit by address at the proxy.** The server never learns a client's address: Blood 0.0.26's HTTP server passes none to it, and behind a proxy every connection comes from the proxy anyway. So it cannot cap connections or requests per address, and its only rate limit (`BLOODLINE_RATE`) counts authenticated users. A request with no token or a wrong one is answered 401 with no limit (measured: one client sent about 5,700 a second, each writing a `refused` and a `request` log line). The proxy has to limit per address. Core Caddy has no rate limiter; build it with the [caddy-ratelimit](https://github.com/mholt/caddy-ratelimit) module (`xcaddy build --with github.com/mholt/caddy-ratelimit`) and give each address a window, and cut Caddy's own head timeout from its default 1 minute:

```
# Caddyfile with caddy-ratelimit
{
	servers {
		timeouts {
			read_header 10s
		}
	}
}
bloodline.example.com {
	rate_limit {
		zone per_address {
			key {remote_host}
			events 1000
			window 10s
		}
	}
	reverse_proxy bloodline:8080
}
```

1,000 requests in 10 s per address sits above the server's own per-user rate (50 a second, bursts of 500), so a user or a CI runner behind one address is not cut off before the server would refuse it. Lower it if many users share no address. The Caddy image then has to be this build, not `caddy:2`. With nginx, the same is `limit_req_zone $binary_remote_addr zone=bl:10m rate=100r/s;` and, in the `location`, `limit_req zone=bl burst=500 nodelay;` and `limit_conn` with a `limit_conn_zone` on `$binary_remote_addr` for connections, plus `client_header_timeout 10s;`. The server's log has no address either, so keep the proxy's access log to find who sent a flood.

**A full disk.** After a write or sync fails, for a full disk or anything else, the repository takes no more writes (503 `broken`) until the server restarts, because the process cannot know what reached the disk; reads go on. A start writes too (it rebuilds tables and clears `spool/`), so a server does not start on a full disk. Watch free space and alert well before it runs out; to recover, free space and restart. Uploaded blobs that no commit names stay in `blobs.pack`, and only agents have a byte quota, so a user who can submit can fill the disk.

**Container.** The [`Dockerfile`](Dockerfile) builds the server from this checkout and runs it as user 10001 on the volume `/data`, port 8080. It is linux/amd64 on every host because Blood ships only an x86_64 Linux toolchain. With Caddy on the same Compose network, only Caddy publishes a port:

```yaml
# compose.yaml
services:
  bloodline:
    build: .
    environment: { BLOODLINE_TOKENS_FILE: /run/secrets/bloodline_tokens }
    secrets: [bloodline_tokens]
    volumes: [bloodline-data:/data]
    restart: unless-stopped
  caddy:
    image: caddy:2
    ports: ["80:80", "443:443"]
    volumes: [./Caddyfile:/etc/caddy/Caddyfile:ro, caddy-data:/data]
    restart: unless-stopped
secrets: { bloodline_tokens: { file: ./tokens } }
volumes: { bloodline-data: {}, caddy-data: {} }
```

```
# Caddyfile: Caddy gets and renews the certificate itself
bloodline.example.com {
	reverse_proxy bloodline:8080
}
```

The `tokens` file must be readable by user 10001 in the container. Keep S3 and database secrets out of `compose.yaml`: add them as secrets and point `BLOODLINE_S3_SECRET_KEY_FILE` or `BLOODLINE_PG_URL_FILE` at `/run/secrets/<name>`.

**systemd.** On a host without containers, with Caddy on the same host (`reverse_proxy 127.0.0.1:8080`):

```ini
# /etc/systemd/system/bloodline.service
[Unit]
Description=Bloodline server
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/local/bin/bloodline-server /var/lib/bloodline 8080
LoadCredential=tokens:/etc/bloodline/tokens
Environment=BLOODLINE_TOKENS_FILE=%d/tokens
DynamicUser=yes
StateDirectory=bloodline
ProtectSystem=strict
ProtectHome=yes
PrivateTmp=yes
NoNewPrivileges=yes
IPAddressDeny=any
IPAddressAllow=localhost
Restart=on-failure
TimeoutStopSec=40
LimitNOFILE=65536

[Install]
WantedBy=multi-user.target
```

`IPAddressDeny`/`IPAddressAllow` drop every packet to or from an address other than this host, so the port stays private even though the server listens on every address. They block the server's own connections too: with a bucket, a remote database or an OpenID provider, allow those addresses as well, or drop the two lines and close port 8080 in the firewall. Further secrets go in the same way: `LoadCredential=s3_secret:/etc/bloodline/s3_secret` and `Environment=BLOODLINE_S3_SECRET_KEY_FILE=%d/s3_secret`. `TimeoutStopSec` is above the 30 s the server gives requests in flight. `LimitNOFILE` leaves room for about 14 descriptors per repository besides the connections; systemd's default soft limit is 1,024.

## Backup and restore

Each repository of a server's folder is the directory `repos/<org>/<repo>/` (the first, `repos/default/main/`); back each up on its own. The server's users, orgs and teams are in `directory/`, a repository of the same form: back it up the same way. A repository directory holds `format`, `log` and `blobs.pack`. `spool/` and `uploads/` are scratch the server empties at start; `blobs/` holds files only in repositories from before the pack (copy it too if it does). The log and the pack only grow, and the server writes and syncs a blob to the pack before it accepts a commit that names it. So copy them in this order, while the server runs:

```sh
cp repos/default/main/format backup/
cp repos/default/main/log backup/
cp repos/default/main/blobs.pack backup/
```

Every blob the copied log names is then in the copied pack, and the copy serves main as it was when the log copy began or later. Copied the other way round, a commit landed between the two copies names blobs the pack copy lacks. A file copied in the middle of a write ends in part of a record: the server started on the copy moves that tail to `log.torn.<offset>` or `blobs.pack.torn.<offset>` and serves the whole records before it. `rsync` works the same as `cp`; an atomic snapshot of the volume (ZFS, LVM) needs no order. Do not copy while `bl repack` runs, since it replaces the pack. From a container, copy out of the volume the same way: `docker run --rm -v bloodline-data:/data:ro -v "$PWD/backup":/backup ubuntu:24.04 sh -c 'cd /data/repos/default/main && cp format log blobs.pack /backup/'` (`cp` copies the files in the order given).

To restore, put each repository's files in `repos/<org>/<repo>/` of an empty directory and start the server on it (`default/main`'s alone may instead go at the top of the directory, as a server of one repository kept them). A repository made by `POST /repos` also has a `store` file: copy it with the rest. It names the key `<org>/<repo>/<key>` the repository's records are under in a bucket or database, new for every repository made, so one made again under a deleted one's name reads none of the deleted one's records; with both a bucket and a database, `format` and `store` alone bring the repository back. `default/main` from before keys has no `store` file: its records are under the first key (`BLOODLINE_PG_REPO` itself, the bucket's top), which a server started on an empty folder reads back. Deleting that `default/main` first writes a mark in the database, so such a server starts without `default/main` instead of serving the deleted history; one made again gets a key of its own. [`scripts/check-restore.sh`](scripts/check-restore.sh) rehearses this in CI over two repositories: it lands a history in `acme/web` and one in `default/main` through `bl`, copies both in this order while landings in `default/main` continue, starts a second server on the copies, and fails unless its `default/main` is one the first server had, no older than at the start of the copy, with the same history, and `acme/web` is the one landed, every file of both reading back byte for byte. It also copies `default/main` in the wrong order and fails unless that copy is caught. CI runs it again with a database and a bucket, restoring `acme/web` from its `format` and `store` alone.

With a bucket configured, a blob the pack lacks is read from the bucket, so a restored directory needs the same `BLOODLINE_S3_*` settings and a bucket that still holds what it held. The server never deletes an object, not even a deleted repository's (nor its rows in the database, whose role needs no `DELETE`): remove them by the key its `store` file named if they must go; turn on versioning or replication in the bucket so an operator mistake can be undone. With a database configured, the database is the log of record: back it up with `pg_dump --table=scion_log` first and copy the bucket after it (a blob reaches the bucket before the record that names it reaches the database). Restore the table before starting a server: a server does not copy its local log into an empty table, and its writes fail until the records before them are there.

## Development

```sh
./scripts/test-services.sh           # SeaweedFS and PostgreSQL in Docker for the store tests
blood check && blood test && blood lint
./scripts/check-comments.sh && ./scripts/check-size.sh
```

Conventions for people and agents are in [AGENTS.md](AGENTS.md); plans and work live in [GitHub issues](../../issues).

## License

MIT
