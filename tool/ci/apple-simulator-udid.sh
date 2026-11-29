#!/usr/bin/env bash
# Print the UDID of an available iPhone simulator on the newest installed iOS
# runtime (so a runner image change does not break CI), or TUGBOAT_SIMULATOR_ID
# when set. Needs Xcode.
#
# The pick prefers a regular numbered iPhone (device type `...iPhone-17`,
# `...iPhone-17-Pro`): the highest number, then Pro, on the newest runtime that
# has one. Unusual form factors (Air, 17e, Duo) are only used when no regular
# iPhone is available on any runtime. The chosen name and runtime go to stderr.
#
# Reads `xcrun simctl list -j` and does not parse runtime identifiers or
# device-type names: runtimes come from the `runtimes` list (platform, version,
# availability), devices from `devices` keyed by runtime identifier, and an
# iPhone is a device whose `deviceTypeIdentifier` contains ".iPhone".
set -euo pipefail
if [[ -n "${TUGBOAT_SIMULATOR_ID:-}" ]]; then
  echo "$TUGBOAT_SIMULATOR_ID"
  exit 0
fi
xcrun simctl list -j | python3 -c '
import json, re, sys

data = json.load(sys.stdin)

def version(text):
    parts = []
    for part in str(text or "").split("."):
        digits = "".join(c for c in part if c.isdigit())
        parts.append(int(digits) if digits else 0)
    return parts

def is_ios(runtime):
    ident = runtime.get("identifier", "")
    return runtime.get("platform") == "iOS" or ".iOS-" in ident or ident.endswith(".iOS")

runtimes = [r for r in data.get("runtimes", []) if is_ios(r) and r.get("isAvailable")]
# Newest version first; a stable tie-break keeps the choice deterministic.
runtimes.sort(key=lambda r: (version(r.get("version")), r.get("identifier", "")), reverse=True)

def is_iphone(device):
    kind = device.get("deviceTypeIdentifier", "")
    return ".iPhone" in kind or (not kind and device.get("name", "").startswith("iPhone"))

# A regular numbered iPhone: iPhone-17 or iPhone-17-Pro, nothing after.
REGULAR = re.compile(r"\.iPhone-(\d+)(-Pro)?$")

def regular_rank(device):
    match = REGULAR.search(device.get("deviceTypeIdentifier", ""))
    if not match:
        return None
    return (int(match.group(1)), 1 if match.group(2) else 0)

devices = data.get("devices", {})

def available(runtime, wanted):
    return [d for d in devices.get(runtime["identifier"], []) if d.get("isAvailable") and wanted(d)]

def pick(wanted, rank):
    for runtime in runtimes:
        found = available(runtime, wanted)
        if found:
            return runtime, sorted(found, key=rank)[0]
    return None, None

# Highest number, then Pro, then name (descending), on the newest runtime that has one.
runtime, device = pick(lambda d: regular_rank(d) is not None,
                       lambda d: (tuple(-x for x in regular_rank(d)), d.get("name", "")))
fallback = device is None
if fallback:
    runtime, device = pick(is_iphone, lambda d: d.get("name", ""))
if device is None:
    sys.exit("no available iPhone simulator")

print(device["udid"])
note = " (no regular iPhone available; fallback)" if fallback else ""
print("apple-simulator-udid: %s on %s, UDID %s%s" % (
    device.get("name", "?"), runtime.get("name") or runtime.get("version", "?"), device["udid"], note),
    file=sys.stderr)
'
