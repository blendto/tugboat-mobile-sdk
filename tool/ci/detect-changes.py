#!/usr/bin/env python3
"""Turn a pull request's changed files into CI flags (BLE-788).

Reads the areas in .github/file-filters.yml and prints one `name=true|false`
line per flag, in the format of $GITHUB_OUTPUT. ci.yml's `changes` job runs
it; every other job in ci.yml runs on these flags.

It fails open: when in doubt, it runs more.
  - --all (pushes to main, manual runs, the `device-report` label) sets
    every flag.
  - A changed file that matches no area sets every flag.
  - A change under `ci` sets every flag, unless the file also matches a
    platform area (android, ios, flutter, rn): a workflow or script that
    serves one platform, listed under that area in the filter file, runs
    only that platform's jobs.
  - A change under `core` or `conformance` sets every platform flag.
  - No list of changed files (an empty or missing file) sets every flag.

Flags:
  core, conformance, android, ios, flutter, rn, ci  one per area
  all                                               everything runs
  device_platforms  "android", "ios", "android,ios" or "" for the device
                    suite (the Flutter example on an emulator and a
                    simulator)
  e2e_platforms     "android", "ios", "android,ios" or "" and
  e2e_sdks          "flutter", "rn", "flutter,rn" or "" for the Maestro
                    end-to-end suites (device-e2e.yml). An SDK change tests
                    that SDK on both platforms; a platform change tests every
                    SDK on that platform.

Usage:
  detect-changes.py --filters .github/file-filters.yml --files changed.txt
  detect-changes.py --filters .github/file-filters.yml --all

The filter file is a mapping of area name to a list of quoted or bare glob
patterns. Only that subset of YAML is read, so CI needs no YAML library.
"""

from __future__ import annotations

import argparse
import re
import sys
from pathlib import Path

AREAS = ("core", "conformance", "android", "ios", "flutter", "rn", "ci")
PLATFORMS = ("android", "ios", "flutter", "rn")
# Areas that may appear in the filter file but set no flag.
QUIET_AREAS = ("docs",)


def parse_filters(text: str) -> dict[str, list[str]]:
    filters: dict[str, list[str]] = {}
    current: str | None = None
    for lineno, raw in enumerate(text.splitlines(), 1):
        line = raw.split(" #", 1)[0].rstrip() if not raw.lstrip().startswith("#") else ""
        if not line.strip():
            continue
        key = re.fullmatch(r"([A-Za-z_][A-Za-z0-9_-]*):", line)
        if key:
            current = key.group(1)
            if current in filters:
                raise ValueError(f"line {lineno}: area '{current}' appears twice")
            filters[current] = []
            continue
        item = re.fullmatch(r"\s+-\s+(.+)", line)
        if item and current is not None:
            value = item.group(1).strip()
            if len(value) >= 2 and value[0] == value[-1] and value[0] in "'\"":
                value = value[1:-1]
            filters[current].append(value)
            continue
        raise ValueError(f"line {lineno}: cannot read {raw!r}")
    unknown = set(filters) - set(AREAS) - set(QUIET_AREAS)
    if unknown:
        raise ValueError(f"unknown areas {sorted(unknown)}; known: {AREAS + QUIET_AREAS}")
    return filters


def glob_to_regex(pattern: str) -> re.Pattern[str]:
    out = []
    i = 0
    while i < len(pattern):
        if pattern.startswith("**/", i):
            out.append("(?:.*/)?")
            i += 3
        elif pattern.startswith("**", i):
            out.append(".*")
            i += 2
        elif pattern[i] == "*":
            out.append("[^/]*")
            i += 1
        elif pattern[i] == "?":
            out.append("[^/]")
            i += 1
        else:
            out.append(re.escape(pattern[i]))
            i += 1
    return re.compile("".join(out) + r"\Z")


def detect(filters: dict[str, list[str]], files: list[str] | None, run_all: bool) -> dict[str, str]:
    flags = {area: False for area in AREAS}
    unmatched: list[str] = []
    everything = run_all or not files
    if not everything:
        compiled = {area: [glob_to_regex(p) for p in pats] for area, pats in filters.items()}
        for path in files:
            hits = {area for area, regexes in compiled.items() if any(r.match(path) for r in regexes)}
            if not hits:
                unmatched.append(path)
                continue
            # A ci file that a platform area also claims runs that platform only.
            if "ci" in hits and hits & set(PLATFORMS):
                hits.discard("ci")
            for area in hits:
                if area in flags:
                    flags[area] = True
        everything = bool(unmatched) or flags["ci"]
    if everything:
        flags = {area: True for area in AREAS}
    elif flags["core"] or flags["conformance"]:
        for p in PLATFORMS:
            flags[p] = True

    device = [p for p, on in (
        ("android", flags["android"] or flags["flutter"]),
        ("ios", flags["ios"] or flags["flutter"]),
    ) if on]

    sdk_on = {s: flags[s] for s in ("flutter", "rn")}
    e2e_platforms = [p for p in ("android", "ios") if flags[p] or any(sdk_on.values())]
    e2e_sdks = [s for s, on in sdk_on.items() if on or flags["android"] or flags["ios"]]
    if not e2e_platforms or not e2e_sdks:
        e2e_platforms, e2e_sdks = [], []

    out = {area: str(on).lower() for area, on in flags.items()}
    out["all"] = str(everything).lower()
    out["device_platforms"] = ",".join(device)
    out["e2e_platforms"] = ",".join(e2e_platforms)
    out["e2e_sdks"] = ",".join(e2e_sdks)
    for path in unmatched[:20]:
        print(f"::notice::{path} matches no area in the filter file, so everything runs", file=sys.stderr)
    return out


def main(argv: list[str]) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--filters", required=True, type=Path)
    ap.add_argument("--files", type=Path, help="changed paths, one per line")
    ap.add_argument("--all", action="store_true", help="run everything")
    args = ap.parse_args(argv)

    filters = parse_filters(args.filters.read_text())
    files = None
    if args.files is not None and args.files.exists():
        files = [l.strip() for l in args.files.read_text().splitlines() if l.strip()]
    for key, value in detect(filters, files, args.all).items():
        print(f"{key}={value}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
