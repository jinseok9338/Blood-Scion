#!/usr/bin/env python3
"""Mutation check on the lines a PR changes in non-test .blood code.

For each changed line it makes small mutants (drop a call statement such as a sync or a lock,
make an if condition false, flip a comparison, swap && and ||, move a bound by one, flip a
boolean), then runs blood check, scripts/check-contracts.sh and the tests that reach the file.
A mutant any of them refuses is killed. A mutant that passes all of them survived, and fails
the check unless scripts/mutation-waivers.txt waives it:

    <path> <kind> <changed line, trimmed> -- <reason>

Usage: scripts/check-mutants.py BASE [--max N] [--seconds S]  (defaults: 6 mutants, 270 s)
"""
import functools, os, re, subprocess, sys, time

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


def run(cmd, timeout=600):
    p = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    return p.returncode, p.stdout + p.stderr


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


def mutants_of(text):
    s = text.rstrip("\n")
    body = s.strip()
    if not body or body.startswith("//") or re.search(r"\bfn ", body):
        return []
    out = []
    if CALL.match(s) and not body.startswith(("let ", "return", "fail ", "}", "pub ", "priv ")):
        out.append(("drop", ""))
    m = IF.match(s)
    if m and " is ." not in m.group(2):
        out.append(("if", m.group(1) + "false" + m.group(3)))
    for kind, pat, rep in OPS:
        for i, hit in enumerate(x for x in re.finditer(pat, s) if outside_strings(s, x.start())):
            out.append((f"{kind}#{i + 1}" if i else kind, s[:hit.start()] + rep + s[hit.end():]))
    return out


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


def main():
    args = sys.argv[1:]
    if not args:
        sys.exit(__doc__)
    base, cap, seconds = args[0], 6, 270
    if "--max" in args:
        cap = int(args[args.index("--max") + 1])
    if "--seconds" in args:
        seconds = int(args[args.index("--seconds") + 1])
    rows = []
    for path, nums in changed_lines(base).items():
        src = open(os.path.join(ROOT, path)).read().split("\n")
        for n in nums:
            if n - 1 < len(src):
                for kind, new in mutants_of(src[n - 1]):
                    rows.append((path, n, kind, src[n - 1], new))
    picked, seen = [], set()
    for rank in range(8):
        for r in rows:
            key = (r[0], r[1])
            if len(picked) < cap and [x for x in rows if (x[0], x[1]) == key].index(r) == rank and r not in seen:
                picked.append(r)
                seen.add(r)
    print(f"{len(rows)} mutants on {len({(r[0], r[1]) for r in rows})} changed lines; running {len(picked)}")
    allowed, survivors, ran, start = waivers(), [], 0, time.time()
    for path, n, kind, old, new in picked:
        if time.time() - start > seconds:
            print(f"time budget of {seconds}s spent: {len(picked) - ran} mutants not run")
            break
        full = os.path.join(ROOT, path)
        orig = open(full).read()
        lines = orig.split("\n")
        lines[n - 1] = new
        open(full, "w").write("\n".join(lines))
        try:
            verdict = None
            if run(["blood", "check"])[0] != 0:
                verdict = "killed by blood check"
            elif run(["./scripts/check-contracts.sh"])[0] != 0:
                verdict = "killed by check-contracts"
            elif run(["blood", "test", "-x", "--all-reaching", path])[0] != 0:
                verdict = "killed by tests"
        finally:
            open(full, "w").write(orig)
        ran += 1
        label = f"{path}:{n}: {kind}: {old.strip()}  ->  {new.strip() or '(dropped)'}"
        if verdict:
            print(f"{verdict}: {label}")
        elif (path, kind, old.strip()) in allowed:
            print(f"survived, waived: {label}")
        else:
            print(f"SURVIVED: {label}")
            survivors.append(f"{path} {kind} {old.strip()} -- <reason>")
    print(f"{ran} mutants in {time.time() - start:.0f}s")
    if survivors:
        print("Mutants no check caught. Add a test or a contract that catches them, or waive each in scripts/mutation-waivers.txt:")
        print("\n".join(survivors))
        sys.exit(1)


main()
