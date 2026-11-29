#!/usr/bin/env python3
"""BLE-730: the verdict of the React Native tap identity gate.

usage: gate.py <runs-dir> [--allowlist FILE] [--script FILE] [--oses android,ios]
               [--variants withid,noid] [--launches N]

<runs-dir> holds the runs `gate.sh` made: `<os>-<variant>-<n>/` with `steps.tsv` and
`collector/requests.jsonl` (os: android | ios; variant: withid | noid; n: 1..N cold launches).

GATE (exit 1 when any fails, after the allowlist is applied). The expected matrix is every os in --oses
(default android,ios) x every variant in --variants (default withid,noid) x launches 1..--launches
(default 3); a run directory that is missing, or lacks `steps.tsv` or `collector/requests.jsonl`, fails.
Per os and variant:
  1. every launch ran exactly the steps of --script (default script-main.txt), in order (no truncated launch);
  2. every launch recorded one interaction event per step, a swipe as a scroll and a tap as a tap;
  3. every control tap (not a DEAD plain-text tap) resolved to a fingerprint and a role;
  4. no two distinct controls share a fingerprint. Every scripted step is its own control, keyed by
     (route, step text, occurrence number): the second `tap Like` is `tap Like#2`. A step written more
     than once that really is one control is declared with `same-control`;
  5. every step keeps the same fingerprint across the launches;
  6. a `noid` launch has no testID in any event path;
  7. a tab-bar step (a `# tab-bar <step>` line of the script: the same button tapped while different
     tabs are focused, BLE-738) has one route key on every occurrence, and with testIDs (`withid`) one fingerprint, in every launch.
REPORT (never fails): resolved-tap share per os (warns below 90%); the share of steps whose
canonicalPath and fingerprint match between the two OSes.

Allowlist lines (`#` starts a comment; `*` matches any os or variant):
  shared-fingerprint <os> <variant> <step A> || <step B>   two controls that share a fingerprint
  unstable           <os> <variant> <step>                 a step whose fingerprint changes between launches
  unresolved         <os> <variant> <step>                 a tap that resolves to no actionable view
  same-control       <os> <variant> <step>                 a step written several times that taps one control
Steps are written as in the tap script; a repeated step that is not `same-control` is `<step>#<n>` (n from 1).
An entry that matches nothing is listed as stale."""
import os
import re
import sys
from collections import defaultdict

from analyze_taps import interactions, row
from metrics import DEAD, steps

WARN_BELOW = 0.90
KINDS = ("shared-fingerprint", "unstable", "unresolved", "same-control")
HERE = os.path.dirname(os.path.abspath(__file__))


def load_allowlist(path):
    allow = []
    if path and os.path.exists(path):
        for n, line in enumerate(open(path), 1):
            line = re.sub(r"(^|\s)#.*", "", line).strip()  # a comment starts with # at a word start; 'Like#1' is a step
            if not line:
                continue
            kind, osn, variant, rest = line.split(None, 3)
            if kind not in KINDS:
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


def script_steps(path):
    out = []
    for line in open(path):
        line = line.split("#")[0].strip()
        if line.split(" ", 1)[0] in ("tap", "tapat", "tapxy", "swipe"):
            out.append(line)
    return out


def tab_bar_steps(path):
    """The steps the script declares as tab-bar buttons: `# tab-bar tap 🏠, Home` lines (comments to the drivers)."""
    out = set()
    for line in open(path):
        m = re.match(r"#\s*tab-bar\s+(.+?)\s*$", line)
        if m:
            out.add(m.group(1))
    return out


def load(base, oses, variants, launches):
    """The expected matrix: ({(os, variant): [(dir, steps, events)]}, [descriptions of missing runs])."""
    out, missing = {}, []
    for osn in oses:
        for variant in variants:
            runs = []
            for n in range(1, launches + 1):
                d = f"{base}/{osn}-{variant}-{n}"
                if not (os.path.exists(f"{d}/steps.tsv") and os.path.exists(f"{d}/collector/requests.jsonl")):
                    missing.append(f"{osn}-{variant}-{n}: run missing (no steps.tsv or collector/requests.jsonl)")
                    continue
                runs.append((d, steps(d), [row(e) for e in interactions(d)]))
            if runs:
                out[(osn, variant)] = runs
    return out, missing


def names(osn, variant, st, allow, tab_bar=frozenset()):
    """The control name of each step: the text, plus #n when the text repeats and is not `same-control`
    (a tab-bar step is one control by declaration)."""
    total = defaultdict(int)
    for s in st:
        total[s] += 1
    seen = defaultdict(int)
    out = []
    for s in st:
        seen[s] += 1
        if total[s] == 1 or s in tab_bar:
            out.append(s)
        elif allowed(allow, "same-control", osn, variant, s):
            out.append(s)
        else:
            out.append(f"{s}#{seen[s]}")
    return out


def has_test_id(path):
    """True when a canonicalPath segment `Role#x` has anything but an index after the `#`."""
    for seg in (path or "").split("/"):
        if seg == "Window#modal":  # the name of a Modal's native window, not a testID
            continue
        if "#" in seg and not re.fullmatch(r"\d+", seg.split("#", 1)[1]):
            return True
    return False


def check(osn, variant, runs, allow, fails, notes, script, tab_bar=frozenset()):
    tag = f"{osn}/{variant}"
    if len(runs) < 2:
        fails.append(f"{tag}: {len(runs)} launch(es); stability needs at least 2")
    bad = False
    for d, st, ev in runs:
        b = os.path.basename(d)
        if st != script:
            bad = True
            i = next((k for k, (x, y) in enumerate(zip(st, script)) if x != y), min(len(st), len(script)))
            got = st[i] if i < len(st) else "(end)"
            want = script[i] if i < len(script) else "(end)"
            fails.append(f"{b}: ran {len(st)} of the script's {len(script)} steps; first difference at step {i + 1}: {got!r} vs script {want!r}")
        if len(st) != len(ev):
            bad = True
            fails.append(f"{b}: {len(st)} steps but {len(ev)} interaction events (lost or extra events)")
        else:
            for i, (s, e) in enumerate(zip(st, ev)):
                want = "scroll" if s.startswith("swipe") else "tap"
                if e["gesture"] != want:
                    bad = True
                    fails.append(f"{b}: step {i + 1} '{s}' recorded a {e['gesture']} event, expected {want}")
                    break
    if bad:
        return
    # 3. every control tap resolved
    unresolved = defaultdict(list)
    for d, st, ev in runs:
        for s, e in zip(st, ev):
            if s.startswith("swipe") or s in DEAD:
                continue
            if e["fp"] is None or e["role"] is None:
                unresolved[s].append(os.path.basename(d).rsplit("-", 1)[1])
    for s, ls in unresolved.items():
        msg = f"{tag}: '{s}' resolved to no fingerprint or role in launch(es) {','.join(ls)}"
        if allowed(allow, "unresolved", osn, variant, s):
            notes.append("allowed " + msg)
        else:
            fails.append(msg)
    # 4. no two distinct controls share a fingerprint
    by_fp = defaultdict(set)
    for _, st, ev in runs:
        for n, e in zip(names(osn, variant, st, allow, tab_bar), ev):
            if e["fp"]:
                by_fp[e["fp"]].add(((e["route"] or "-"), n))
    for fp, members in sorted(by_fp.items()):
        if len(members) < 2:
            continue
        ns = sorted({n for _, n in members})
        pairs = [(a, b) for i, a in enumerate(ns) for b in ns[i + 1:]] or [(ns[0], ns[0])]
        unlisted = [p for p in pairs if not allowed(allow, "shared-fingerprint", osn, variant, p)]
        if unlisted:
            fails.append(f"{tag}: fingerprint {fp} is shared by {sorted(members)}")
        else:
            notes.append(f"{tag}: allowed shared fingerprint {fp}: {ns}")
    # 5. same step -> same fingerprint across launches
    for i in range(len(script)):
        fps = [ev[i]["fp"] for _, _, ev in runs]
        if len(set(fps)) > 1:
            s = script[i]
            msg = f"{tag}: step {i + 1} '{s}' changes fingerprint across launches: {fps}"
            if allowed(allow, "unstable", osn, variant, s):
                notes.append("allowed " + msg)
            else:
                fails.append(msg)
    # 7. a tab-bar button is one control on every tab: one fingerprint and one route key
    for step in sorted(tab_bar):
        for d, st, ev in runs:
            seen = [(e["fp"], e["route"]) for s, e in zip(st, ev) if s == step]
            b = os.path.basename(d)
            if len(seen) < 2:
                fails.append(f"{b}: tab-bar step '{step}' is tapped {len(seen)} time(s); it must be tapped from two tabs")
            else:
                # The route key is the same in both variants. The fingerprint is compared only with testIDs:
                # without one a path is `Pressable#<ordinal>` among the unnamed views of its scope, and the
                # focused screen's own unnamed controls are in that scope, so the ordinal follows the tab.
                key = seen if variant == "withid" else [(None, r) for _, r in seen]
                if len(set(key)) > 1:
                    what = "fingerprint or route key" if variant == "withid" else "route key"
                    fails.append(f"{b}: tab-bar step '{step}' changes {what} across tabs: {seen}")
    # 6. a noid build has no testID in any path
    if variant == "noid":
        for d, st, ev in runs:
            for s, e in zip(st, ev):
                if has_test_id(e["path"]):
                    fails.append(f"{os.path.basename(d)}: '{s}' has a testID in its path {e['path']} (the noid build was not stripped)")
                    break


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


def main(base, allowlist, script_path, oses, variants, launches):
    script = script_steps(script_path)
    tab_bar = tab_bar_steps(script_path)
    data, missing = load(base, oses, variants, launches)
    allow = load_allowlist(allowlist)
    fails, notes = list(missing), []
    print("== React Native tap identity gate ==")
    if not script:
        fails.append(f"{script_path}: no steps")
    for (osn, variant), runs in sorted(data.items()):
        check(osn, variant, runs, allow, fails, notes, script, tab_bar)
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
    for variant in variants:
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


def option(a, name, default):
    if name in a:
        i = a.index(name)
        v = a[i + 1]
        del a[i:i + 2]
        return v
    return default


if __name__ == "__main__":
    a = sys.argv[1:]
    al = option(a, "--allowlist", os.path.join(HERE, "gate-allowlist.txt"))
    sc = option(a, "--script", os.path.join(HERE, "script-main.txt"))
    oses = option(a, "--oses", "android,ios").split(",")
    variants = option(a, "--variants", "withid,noid").split(",")
    n = int(option(a, "--launches", "3"))
    if len(a) != 1:
        raise SystemExit(__doc__)
    sys.exit(main(a[0], al, sc, oses, variants, n))
