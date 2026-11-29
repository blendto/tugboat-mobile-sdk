#!/usr/bin/env python3
"""BLE-730: the verdict of the React Native tap identity gate.

usage: gate.py <runs-dir> [--allowlist FILE]

<runs-dir> holds the runs `gate.sh` made: `<os>-<variant>-<n>/` with `steps.tsv` and
`collector/requests.jsonl` (os: android | ios; variant: withid | noid; n: 1..N cold launches).

GATE (exit 1 when any fails, after the allowlist is applied), per os and variant:
  1. every launch recorded one interaction event per scripted tap or swipe;
  2. no two distinct controls share a fingerprint (a control is a step text on a route);
  3. every step keeps the same fingerprint across the launches.
REPORT (never fails): resolved-tap share per os (warns below 90%); the share of steps whose
canonicalPath and fingerprint match between the two OSes.

Allowlist lines (`#` starts a comment; `*` matches any os or variant):
  shared-fingerprint <os> <variant> <step A> || <step B>   two controls that share a fingerprint
  unstable           <os> <variant> <step>                 a step whose fingerprint changes between launches
  unresolved         <os> <variant> <step>                 a tap that resolves to no actionable view
Steps are written as in the tap script. An entry that matches nothing is listed as stale."""
import glob
import os
import re
import sys
from collections import defaultdict

from analyze_taps import interactions, row
from metrics import DEAD, steps

WARN_BELOW = 0.90


def load_allowlist(path):
    allow = []
    if path and os.path.exists(path):
        for n, line in enumerate(open(path), 1):
            line = line.split("#")[0].strip()
            if not line:
                continue
            kind, osn, variant, rest = line.split(None, 3)
            if kind not in ("shared-fingerprint", "unstable", "unresolved"):
                raise SystemExit(f"{path}:{n}: unknown kind {kind!r}")
            if kind == "shared-fingerprint":
                pair = tuple(sorted(s.strip() for s in rest.split("||")))
                if len(pair) != 2:
                    raise SystemExit(f"{path}:{n}: shared-fingerprint needs 'step A || step B'")
                key = pair
            else:
                key = rest.strip()
            allow.append(dict(kind=kind, os=osn, variant=variant, key=key, used=False, line=n))
    return allow


def allowed(allow, kind, osn, variant, key):
    for a in allow:
        if a["kind"] == kind and a["os"] in ("*", osn) and a["variant"] in ("*", variant) and a["key"] == key:
            a["used"] = True
            return True
    return False


def load(base):
    groups = defaultdict(list)
    for d in sorted(glob.glob(f"{base}/*-*-[0-9]*")):
        m = re.match(r"(android|ios)-(withid|noid)-(\d+)$", os.path.basename(d))
        if m and os.path.exists(f"{d}/steps.tsv") and os.path.exists(f"{d}/collector/requests.jsonl"):
            groups[(m.group(1), m.group(2))].append((int(m.group(3)), d))
    out = {}
    for k, runs in groups.items():
        out[k] = [(d, steps(d), [row(e) for e in interactions(d)]) for _, d in sorted(runs)]
    return out


def check(osn, variant, runs, allow, fails, notes):
    tag = f"{osn}/{variant}"
    if len(runs) < 2:
        fails.append(f"{tag}: {len(runs)} launch(es); stability needs at least 2")
    for d, st, ev in runs:
        if len(st) != len(ev):
            fails.append(f"{tag}: {os.path.basename(d)} has {len(st)} steps but {len(ev)} interaction events (lost or extra events)")
    if any(len(st) != len(ev) for _, st, ev in runs):
        return
    # 2. no two distinct controls share a fingerprint
    by_fp = defaultdict(set)
    for _, st, ev in runs:
        for s, e in zip(st, ev):
            if e["fp"]:
                by_fp[e["fp"]].add(((e["route"] or "-"), s))
    for fp, members in sorted(by_fp.items()):
        if len(members) < 2:
            continue
        texts = sorted({s for _, s in members})
        pairs = [(a, b) for i, a in enumerate(texts) for b in texts[i + 1:]]
        bad = [p for p in pairs if not allowed(allow, "shared-fingerprint", osn, variant, p)]
        if len({(r, s) for r, s in members}) > 1 and (bad or len(texts) == 1):
            fails.append(f"{tag}: fingerprint {fp} is shared by {sorted(members)}")
        else:
            notes.append(f"{tag}: allowed shared fingerprint {fp}: {texts}")
    # 3. same step -> same fingerprint across launches
    for i in range(len(runs[0][1])):
        fps = [ev[i]["fp"] for _, _, ev in runs]
        if len(set(fps)) > 1:
            s = runs[0][1][i]
            msg = f"{tag}: step {i + 1} '{s}' changes fingerprint across launches: {fps}"
            if allowed(allow, "unstable", osn, variant, s):
                notes.append("allowed " + msg)
            else:
                fails.append(msg)


def resolved(osn, variant, runs, allow):
    total = ok = skipped = 0
    for _, st, ev in runs:
        for s, e in zip(st, ev):
            if s.startswith("swipe") or s in DEAD:
                continue
            if allowed(allow, "unresolved", osn, variant, s):
                skipped += 1
            total += 1
            ok += e["role"] is not None
    return ok, total, skipped


def cross_os(data, variant):
    a, b = data.get(("android", variant)), data.get(("ios", variant))
    if not a or not b:
        return None
    (_, sa, ea), (_, sb, eb) = a[0], b[0]
    if len(sa) != len(ea) or len(sb) != len(eb):
        return None
    ib = {}
    for s, e in zip(sb, eb):
        ib.setdefault(s, []).append(e)
    seen = defaultdict(int)
    total = path = fp = 0
    diff = []
    for s, e in zip(sa, ea):
        k = seen[s]; seen[s] += 1
        if s not in ib or k >= len(ib[s]):
            continue
        o = ib[s][k]
        total += 1
        path += e["path"] == o["path"]
        fp += e["fp"] == o["fp"]
        if e["path"] != o["path"]:
            diff.append((s, e["path"], o["path"]))
    return total, path, fp, diff


def main(base, allowlist):
    data = load(base)
    allow = load_allowlist(allowlist)
    if not data:
        print(f"no runs found in {base}")
        return 2
    fails, notes = [], []
    print("== React Native tap identity gate ==")
    for (osn, variant), runs in sorted(data.items()):
        check(osn, variant, runs, allow, fails, notes)
        print(f"{osn:8} {variant:7} launches={len(runs)} steps={[len(s) for _, s, _ in runs]} events={[len(e) for _, _, e in runs]}")
    print("\n-- report: resolved taps (control taps whose target is an actionable view)")
    for (osn, variant), runs in sorted(data.items()):
        if any(len(s) != len(e) for _, s, e in runs):
            continue
        ok, total, skipped = resolved(osn, variant, runs, allow)
        share = ok / total if total else 0
        warn = "  WARN: below 90%" if share < WARN_BELOW else ""
        print(f"{osn:8} {variant:7} {ok}/{total} = {100 * share:.0f}%  ({skipped} unresolved taps are allowlisted){warn}")
    print("\n-- report: same step on both OSes (launch 1, Android vs iOS)")
    for variant in ("withid", "noid"):
        c = cross_os(data, variant)
        if c is None:
            print(f"{variant:7} n/a (needs both OSes)")
            continue
        total, path, fp, diff = c
        print(f"{variant:7} {total} steps: canonicalPath equal {path} ({100 * path // max(total, 1)}%), fingerprint equal {fp} ({100 * fp // max(total, 1)}%)")
        for s, pa, pi in diff:
            print(f"          {s:26} android {pa}  |  ios {pi}")
    if notes:
        print("\n-- allowlisted exceptions that applied")
        for n in sorted(set(notes)):
            print("  ", n)
    stale = [a for a in allow if not a["used"]]
    if stale:
        print("\n-- allowlist entries that matched nothing in this run (check before deleting; an OS may not have run)")
        for a in stale:
            print(f"   line {a['line']}: {a['kind']} {a['os']} {a['variant']} {a['key']}")
    print()
    if fails:
        print("GATE FAIL")
        for f in fails:
            print("  -", f)
        return 1
    print("GATE PASS")
    return 0


if __name__ == "__main__":
    a = sys.argv[1:]
    al = os.path.join(os.path.dirname(os.path.abspath(__file__)), "gate-allowlist.txt")
    if "--allowlist" in a:
        i = a.index("--allowlist"); al = a[i + 1]; del a[i:i + 2]
    sys.exit(main(a[0], al))
