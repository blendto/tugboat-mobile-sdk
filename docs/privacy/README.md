Privacy rules for native capture live in
[native-capture-contracts.md](../architecture/native-capture-contracts.md).

Mask-before-encode ownership is summarized in [pipeline.md](pipeline.md).

Host-side tests cover the Dart ↔ native contract. Physical-device privacy and
performance rows remain an internal lab gate. Do not enable native capture as
the default while those rows are open.

Exploration-only evidence is separate from capture. A Flutter exploration build
that sets `TUGBOAT_CODE_ROOT` adds `codeChain` (app source paths under `lib/`
and line positions, never user data) to tap anchors and scene inventory entries;
it is compiled out of normal builds and is never identity or hash input. See
[capture-and-fingerprint.md](../design/capture-and-fingerprint.md).
