Privacy rules for native capture live in
[native-capture-contracts.md](../architecture/native-capture-contracts.md).

Mask-before-encode ownership is summarized in [pipeline.md](pipeline.md).

Host-side tests cover the Dart ↔ native contract. Physical-device privacy and
performance rows remain an internal lab gate. Do not enable native capture as
the default while those rows are open.

Exploration-only evidence is separate from capture. A Flutter app in exploration
mode (`emitSceneInventory`) with widget creation tracking on adds `codeChain` to
tap anchors and scene inventory entries: entries of the form
`Type@<path under lib/>:line:column`, where `Type` is the widget's class name,
followed by an app source path and a position, never user data. Release builds
neither run exploration mode nor are built with `--track-widget-creation`, so
they record none. It is never identity or hash input. See
[capture-and-fingerprint.md](../design/capture-and-fingerprint.md).
