#!/usr/bin/env python3
"""Times the server's hot paths over one keep-alive connection and prints one line per metric:
`<metric> <p50_ms> <p90_ms> <requests>`.
Each upload size is timed in ROUNDS rounds of N, one line per round, and `disk.fsync <p50_ms> <p99_ms>
<appends>` before and after the uploads times 4 KiB appends, each fsynced, in DISK_DIR (default the
working directory): how fast the runner's disk syncs then.
Usage: scripts/perf.py BASE OPERATOR_SECRET USERS [DISK_DIR]
Sets up first: USERS users u0..u{USERS-1}, org acme with repository acme/web, u1 with read on acme and
a token scoped to it, and user lander with land on default/main and a token scoped to it."""
import http.client, json, os, sys, time, urllib.parse

base, op, users = sys.argv[1], sys.argv[2], int(sys.argv[3])
disk_dir = sys.argv[4] if len(sys.argv) > 4 else "."
u = urllib.parse.urlparse(base)
conn = http.client.HTTPConnection(u.hostname, u.port, timeout=60)
WARM, N, ROUNDS, APPENDS = 20, 300, 3, 500


def call(method, path, body=None, tok=op, raw=None):
    h = {"Authorization": "Bearer " + tok}
    data = raw
    if body is not None:
        data = json.dumps(body).encode()
        h["content-type"] = "application/json"
    t = time.perf_counter()
    conn.request(method, path, body=data, headers=h)
    r = conn.getresponse()
    out = r.read()
    return r.status, out, (time.perf_counter() - t) * 1000


def ok(method, path, body=None, tok=op, raw=None, want=(200, 201)):
    c, out, ms = call(method, path, body, tok, raw)
    if c not in want:
        sys.exit(f"perf.py: {method} {path} answered {c}: {out[:300]!r}")
    return out, ms


def text(out):
    s = out.decode().strip()
    try:
        v = json.loads(s)
        return v if isinstance(v, str) else s
    except ValueError:
        return s


def pct(xs, p):
    xs = sorted(xs)
    return xs[min(len(xs) - 1, int(len(xs) * p))]


def report(name, xs):
    print(f"{name} {pct(xs, 0.5):.3f} {pct(xs, 0.9):.3f} {len(xs)}", flush=True)


def timed(name, step, n=N):
    for i in range(WARM):
        step(i)
    report(name, [step(WARM + i) for i in range(n)])


ok("POST", "/orgs", {"name": "acme"})
ok("POST", "/repos", {"org": "acme", "name": "web"})
for i in range(users):
    ok("POST", "/users", {"name": f"u{i}"})
ok("POST", "/users", {"name": "lander"})
ok("PUT", "/orgs/acme/roles/users/u1?role=read")
ok("PUT", "/orgs/default/repos/main/roles/users/lander?role=land")
reader = json.loads(ok("POST", "/users/u1/tokens", {"days": 7, "scopes": [{"at": "acme", "role": "read"}]})[0])["token"]
lander = json.loads(ok("POST", "/users/lander/tokens", {"days": 7, "scopes": [{"at": "default/main", "role": "land"}]})[0])["token"]

for who, tok in (("operator", op), ("user", reader)):
    timed(f"dir.user.{who}", lambda i: ok("GET", "/users/u1", tok=tok)[1])
    timed(f"dir.roles.{who}", lambda i: ok("GET", "/orgs/acme/roles", tok=tok)[1])
timed("dir.users.user", lambda i: ok("GET", "/users", tok=reader)[1])


def disk():
    path = os.path.join(disk_dir, "perf-fsync")
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_TRUNC)
    xs = []
    for _ in range(APPENDS):
        t = time.perf_counter()
        os.write(fd, os.urandom(4096))
        os.fsync(fd)
        xs.append((time.perf_counter() - t) * 1000)
    os.close(fd)
    os.remove(path)
    print(f"disk.fsync {pct(xs, 0.5):.3f} {pct(xs, 0.99):.3f} {len(xs)}", flush=True)


r = "/r/default/main"
disk()
for size, name in ((4096, "upload.4k"), (262144, "upload.256k")):
    for _ in range(ROUNDS):
        timed(name, lambda i: ok("PUT", f"{r}/blobs", tok=lander, raw=os.urandom(size))[1])
disk()

blob = text(ok("PUT", f"{r}/blobs", tok=lander, raw=b"perf")[0])
heads = []


def land(i):
    parent = text(ok("GET", f"{r}/head", tok=lander)[0])
    cs = {"parent": parent, "author": "perf", "message": f"perf {i}", "time": 1, "changes": [{"path": f"p/f{i}", "blob": blob}]}
    d = text(ok("POST", f"{r}/changesets", cs, tok=lander)[0])
    out, ms = ok("POST", f"{r}/land/{d}", tok=lander)
    heads.append(json.loads(out)["head"])
    return ms


timed("land", land)
timed("head", lambda i: ok("GET", f"{r}/head", tok=lander)[1])
a, b = heads[-2], heads[-1]
ok("POST", f"{r}/env/perf", {"at": a, "why": "perf"}, tok=lander)
timed("move", lambda i: ok("POST", f"{r}/env/perf", {"at": b if i % 2 == 0 else a, "why": "perf"}, tok=lander)[1])
