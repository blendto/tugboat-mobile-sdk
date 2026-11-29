#!/usr/bin/env python3
"""BLE-730: checks that a built JS bundle matches its variant.
usage: verify-strip.py <withid|noid> <bundle-file> <example-dir>
The testID literals of the example's sources (`testID="..."`, with a hyphen): ALL of them must be
in a `withid` bundle (a missing one means it was stripped or renamed by mistake), and none may be in a `noid` bundle,
(`tabBarButtonTestID` is only reported: react-navigation's own code has that name too)."""
import pathlib
import re
import sys

variant, bundle, example = sys.argv[1], sys.argv[2], pathlib.Path(sys.argv[3])
ids = set()
for p in list(example.glob("src/**/*.tsx")) + [example / "App.tsx"]:
    ids |= {m for m in re.findall(r'testID="([^"]+)"', p.read_text()) if "-" in m}
if not ids:
    sys.exit("verify-strip: found no testID literals in the example sources")
data = pathlib.Path(bundle).read_bytes()
# An unminified JS bundle (iOS) keeps full-line source comments, which may name a testID.
data = re.sub(rb"(?m)^[ \t]*//[^\n]*$", b"", data)
found = sorted(i for i in ids if i.encode() in data)
tab = b"tabBarButtonTestID" in data
if variant == "noid":
    if found:
        sys.exit(f"verify-strip: the noid bundle still has testIDs: {found[:5]}")
else:
    if len(found) != len(ids):
        sys.exit(f"verify-strip: the withid bundle lacks testIDs of the sources: {sorted(ids - set(found))[:5]}")
print(f"verify-strip: {variant} bundle ok ({len(found)} of {len(ids)} testID literals present, tabBarButtonTestID={tab})")
