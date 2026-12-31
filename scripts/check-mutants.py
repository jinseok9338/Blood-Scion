#!/usr/bin/env python3
"""Mutation check on the lines a PR changes in non-test .blood code.

For each changed line it makes small mutants (drop a call statement such as a sync or a lock,
make an if condition false, flip a comparison, swap && and ||, move a bound by one, flip a
boolean). On a fn line only its requires/ensures clauses are mutated, and only to be stricter.
Each runs in its own copy of the tree, several at once, through blood check,
scripts/check-contracts.sh, then the few tests that reach the line and whose names share the most
words with it and its function (test names say what they check, so these are the likeliest to
catch it, and they run in seconds), then the file's own tests (`blood test <file>`: its *_tests.blood and
its direct callers' tests), then every test that reaches the function the line is in (every test
that reaches the file when the line is outside a function). A mutant any of them refuses is killed.
A mutant that passes them all survived. So did one that no step refuses within the time a mutant
gets (killed mutants take 5-25 s; a survivor runs every reaching test, over 2 minutes in a cold
copy). A survivor fails the check unless scripts/mutation-waivers.txt waives it:

    <path> <kind> <changed line, trimmed> -- <reason>

Usage: scripts/check-mutants.py BASE [--max N] [--seconds S] [--each S] [--jobs J]
(defaults: 8 mutants, start none after 90 s, 90 s per mutant, one job per CPU)
"""
import concurrent.futures, functools, os, re, shutil, signal, subprocess, sys, tempfile, threading, time

print = functools.partial(print, flush=True)
ROOT = subprocess.run(["git", "rev-parse", "--show-toplevel"], capture_output=True, text=True, check=True).stdout.strip()
WAIVERS = os.path.join(ROOT, "scripts", "mutation-waivers.txt")

OPS = [
    ("cmp", r" == ", " != "), ("cmp", r" != ", " == "),
    ("cmp", r" < ", " <= "), ("cmp", r" <= ", " < "), ("cmp", r" > ", " >= "), ("cmp", r" >= ", " > "),
    ("logic", r" && ", " || "), ("logic", r" \|\| ", " && "),
    ("bound", r" \+ 1\b", " - 1"), ("bound", r" - 1\b", " + 1"), ("bound", r"\+= 1\b", "+= 0"),
    ("bool", r"\btrue\b", "false"), ("bool", r"\bfalse\b", "true"),
]
CALL = re.compile(r"^\s*[A-Za-z_][\w.]*(\[[^\]]*\])?(\.[A-Za-z_][\w.]*)*\(.*\)\??\s*$")
IF = re.compile(r"^(\s*(?:\} else )?if )(.+?)( \{.*)$")
FN = re.compile(r"^(?:pub |priv )?fn ([A-Za-z_][\w.]*)\s*[(<]")


# blood test runs about one test at a time unless BLOOD_JOBS is set (measured: 117 tests in 162 s
# by default, 57 s with BLOOD_JOBS=4), so give every run all the CPUs.
ENV = dict(os.environ, BLOOD_JOBS=os.environ.get("BLOOD_JOBS", str(os.cpu_count() or 2)))


def run(cmd, cwd=ROOT, timeout=900):
    """(exit code, output), or (None, output) when `cmd` and every process it started are stopped at `timeout`."""
    p = subprocess.Popen(cmd, cwd=cwd, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, env=ENV, start_new_session=True)
    try:
        out = p.communicate(timeout=max(timeout, 1))[0]
        return p.returncode, out
    except subprocess.TimeoutExpired:
        os.killpg(p.pid, signal.SIGKILL)
        return None, p.communicate()[0]


def changed_lines(base):
    _, out = run(["git", "diff", "-U0", base, "--", "pkg", "apps"])
    lines, path = {}, None
    for l in out.splitlines():
        if l.startswith("+++ "):
            p = l[6:] if l.startswith("+++ b/") else None
            path = p if p and p.endswith(".blood") and not p.endswith("_tests.blood") else None
        elif path and l.startswith("@@"):
            m = re.search(r"\+(\d+)(?:,(\d+))?", l)
            start, n = int(m.group(1)), int(m.group(2) or "1")
            lines.setdefault(path, []).extend(range(start, start + n))
    return lines


def outside_strings(line, start):
    return line[:start].count('"') % 2 == 0


CLAUSE = re.compile(r" (requires|ensures) ")


def contract_span(s):
    """Where the requires/ensures clauses of the fn line `s` start and where its body's `{` is, or None."""
    hits = [m.start() for m in CLAUSE.finditer(s) if outside_strings(s, m.start())]
    if not hits:
        return None
    depth = 0
    for i in range(hits[0], len(s)):
        if s[i] == "{":
            if depth == 0 and not s[:i].rstrip().endswith("ensures"):
                return hits[0], i
            depth += 1
        elif s[i] == "}":
            depth -= 1
    return None


# A contract can only be seen to fail: no test can expect one to trap. So a contract is mutated only
# in ways that make it stricter, which a test kills by calling it at its edge; a weaker or dropped
# contract would survive every run whatever the tests do.
WEAKER = {(" < ", " <= "), (" > ", " >= "), (r" && ", " || ")}


def mutants_of(text):
    """Mutants of one line, each kind numbered in order (`cmp`, `cmp#2`, ...) so a waiver names one
    mutant. A fn line is mutated only in its requires/ensures clauses."""
    s = text.rstrip("\n")
    body = s.strip()
    if not body or body.startswith("//"):
        return []
    lo, hi, contract = 0, len(s), body.startswith(("requires ", "ensures "))
    raw = []
    if re.search(r"\bfn ", body):
        span = contract_span(s)
        if not span:
            return []
        lo, hi = span
        contract = True
    elif not contract:
        if CALL.match(s) and not body.startswith(("let ", "return", "fail ", "}", "pub ", "priv ")):
            raw.append(("drop", ""))
        m = IF.match(s)
        if m and " is ." not in m.group(2):
            raw.append(("if", m.group(1) + "false" + m.group(3)))
    for kind, pat, rep in OPS:
        if contract and (pat, rep) in WEAKER:
            continue
        for hit in re.finditer(pat, s):
            if lo <= hit.start() < hi and outside_strings(s, hit.start()):
                raw.append((kind, s[:hit.start()] + rep + s[hit.end():]))
    out, seen = [], {}
    for kind, new in raw:
        seen[kind] = seen.get(kind, 0) + 1
        out.append((f"{kind}#{seen[kind]}" if seen[kind] > 1 else kind, new))
    return out


def function_at(src, n):
    """The full name of the top-level function line `n` is in, or None."""
    space = next((l.split()[1] for l in src if l.startswith("namespace ")), None)
    m = FN.match(src[n - 1])
    if m:
        return f"{space}.{m.group(1)}" if space else None
    for i in range(n - 2, -1, -1):
        if src[i].startswith("}"):
            return None
        m = FN.match(src[i])
        if m:
            return f"{space}.{m.group(1)}" if space else None
    return None


def waivers():
    keep = set()
    if os.path.exists(WAIVERS):
        for l in open(WAIVERS):
            l = l.strip()
            if not l or l.startswith("#") or " -- " not in l:
                continue
            head = l.split(" -- ", 1)[0].split(None, 2)
            if len(head) == 3:
                keep.add(tuple(head))
    return keep


def pick(rows, cap):
    """Spread over files first, then lines, then kinds (drops and conditions come first)."""
    by_file = {}
    for r in rows:
        by_file.setdefault(r["path"], {}).setdefault(r["line"], []).append(r)
    queues = {p: [m for rank in range(16) for ms in lines.values() for m in ms[rank:rank + 1]] for p, lines in by_file.items()}
    picked = []
    while len(picked) < cap and any(queues.values()):
        for q in queues.values():
            if q and len(picked) < cap:
                picked.append(q.pop(0))
    return picked


def copy_tree(dest):
    files = run(["git", "ls-files", "-z"])[1].split("\0")
    for f in files:
        if f and os.path.isfile(os.path.join(ROOT, f)):
            os.makedirs(os.path.join(dest, os.path.dirname(f)), exist_ok=True)
            shutil.copy2(os.path.join(ROOT, f), os.path.join(dest, f))


FOCUS = 6
COMMON = {"self", "true", "false", "fail", "return", "catch", "with", "move", "else", "some", "none", "main", "clone", "push", "bloodline", "from", "that", "this", "each"}


def words(text):
    """The first four letters of each word of four or more letters in `text`, identifiers split at _ . and case."""
    split = re.sub(r"[_.]", " ", re.sub(r"([a-z])([A-Z])", r"\1 \2", text)).lower()
    return {w[:4] for w in re.findall(r"[a-z]{4,}", split)} - {c[:4] for c in COMMON}


def focused(m, listing):
    """From a `blood test --list` of the tests that reach `m`, the FOCUS whose names share the most
    words with the mutated line and its function's name, nearest first on a tie."""
    key = words(m["old"] + " " + (m["fn"] or "").split(".")[-1])
    rows = []
    for l in listing.splitlines():
        hit = re.match(r"^(\S.*) \(depth (\d+),", l)
        if hit and key & words(hit.group(1)):
            rows.append((-len(key & words(hit.group(1))), int(hit.group(2)), hit.group(1)))
    return [name for _, _, name in sorted(rows)[:FOCUS]]


def judge(m, tree, took, each):
    """Why the mutant `m` is killed in `tree`, or None when nothing refused it within `each` seconds.
    Appends each step's seconds to `took`."""
    end = time.time() + each

    def listed(cmd):
        t = time.time()
        code, out = run(cmd, tree, end - t)
        took.append(f"list {time.time() - t:.0f}s")
        if code is None:
            raise TimeoutError
        return out

    def step(name, cmd):
        t = time.time()
        code, out = run(cmd, tree, end - t)
        took.append(f"{name} {time.time() - t:.0f}s" + (" (stopped: out of time)" if code is None else ""))
        if code is None:
            raise TimeoutError
        # blood test exits 2 when no test matches: nothing ran, so nothing refused the mutant.
        return code != 0 and not (code == 2 and "no matching tests" in out)
    full = os.path.join(tree, m["path"])
    orig = open(full).read()
    lines = orig.split("\n")
    lines[m["line"] - 1] = m["new"]
    open(full, "w").write("\n".join(lines))
    try:
        if step("check", ["blood", "check"]):
            return "killed by blood check"
        if step("contracts", ["./scripts/check-contracts.sh"]):
            return "killed by check-contracts"
        target = [m["fn"]] if m["fn"] else ["--all-reaching", m["path"]]
        near = focused(m, listed(["blood", "test", "--list", *target]))
        if near and step("focused tests", ["blood", "test", "-x", *near]):
            return "killed by the focused tests"
        if step("file tests", ["blood", "test", "-x", m["path"]]):
            return "killed by the file's tests"
        if step("reaching tests", ["blood", "test", "-x", *target]):
            return "killed by the tests that reach it"
        return None
    except TimeoutError:
        return None
    finally:
        open(full, "w").write(orig)


def main():
    args = sys.argv[1:]
    if not args:
        sys.exit(__doc__)
    opt = lambda name, default: int(args[args.index(name) + 1]) if name in args else default
    base, cap, seconds, jobs = args[0], opt("--max", 8), opt("--seconds", 90), opt("--jobs", os.cpu_count() or 2)
    each = opt("--each", 90)
    start = time.time()
    rows = []
    for path, nums in changed_lines(base).items():
        src = open(os.path.join(ROOT, path)).read().split("\n")
        for n in nums:
            if n - 1 < len(src):
                for kind, new in mutants_of(src[n - 1]):
                    rows.append({"path": path, "line": n, "kind": kind, "old": src[n - 1], "new": new, "fn": function_at(src, n)})
    picked = pick(rows, cap)
    jobs = max(1, min(jobs, len(picked)))
    print(f"{len(rows)} mutants on {len({(r['path'], r['line']) for r in rows})} changed lines in "
          f"{len({r['path'] for r in rows})} files; running {len(picked)}, {jobs} at once")
    allowed, survivors, skipped = waivers(), [], []
    trees = []
    lock = threading.Lock()
    with tempfile.TemporaryDirectory(prefix="mutants-") as tmp:
        if jobs == 1:
            trees.append(ROOT)
        for i in range(jobs if jobs > 1 else 0):
            trees.append(os.path.join(tmp, f"t{i}"))
            copy_tree(trees[-1])
        free = list(trees)

        def work(m):
            with lock:
                if time.time() - start > seconds:
                    skipped.append(m)
                    return
                tree = free.pop()
            took = []
            try:
                verdict = judge(m, tree, took, each)
            finally:
                with lock:
                    free.append(tree)
            label = f"{m['path']}:{m['line']}: {m['kind']}: {m['old'].strip()}  ->  {m['new'].strip() or '(dropped)'}  [{', '.join(took)}]"
            key = (m["path"], m["kind"], m["old"].strip())
            with lock:
                if verdict:
                    print(f"{verdict}: {label}")
                elif key in allowed:
                    print(f"survived, waived: {label}")
                else:
                    print(f"SURVIVED: {label}")
                    survivors.append(f"{m['path']} {m['kind']} {m['old'].strip()} -- <reason>")

        with concurrent.futures.ThreadPoolExecutor(jobs) as pool:
            list(pool.map(work, picked))
    if skipped:
        print(f"time budget of {seconds}s spent: {len(skipped)} mutants not run")
    print(f"{len(picked) - len(skipped)} mutants in {time.time() - start:.0f}s")
    if survivors:
        print("Mutants no check caught. Add a test or a contract that catches them, or waive each in scripts/mutation-waivers.txt:")
        print("\n".join(survivors))
        sys.exit(1)


main()
