#!/usr/bin/env bash
# Print the UDID of an available iPhone simulator on the newest installed iOS
# runtime (so a runner image change does not break CI), or TUGBOAT_SIMULATOR_ID
# when set. Needs Xcode.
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
import json, sys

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

devices = data.get("devices", {})
for runtime in runtimes:
    candidates = [d for d in devices.get(runtime["identifier"], []) if d.get("isAvailable") and is_iphone(d)]
    candidates.sort(key=lambda d: d.get("name", ""))
    if candidates:
        print(candidates[0]["udid"])
        sys.exit(0)
sys.exit("no available iPhone simulator")
'
