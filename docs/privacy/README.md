Privacy rules for native capture live in
[native-capture-contracts.md](../architecture/native-capture-contracts.md).

Mask-before-encode ownership is summarized in [pipeline.md](pipeline.md).

Host-side tests cover the Dart ↔ native contract. Physical-device privacy and
performance rows remain an internal lab gate. Do not enable native capture as
the default while those rows are open.

Exploration-only evidence is separate from capture. A Flutter exploration build
adds `codeChain` to tap anchors and scene inventory entries only when the SDK is
in exploration mode (`emitSceneInventory`), Flutter tracks widget creation, and
the build passed `--dart-define=TUGBOAT_CODE_ROOT=<absolute path to the app's
lib/>/`. Entries have the form `Type@<path under lib/>:line:column`, where
`Type` is the widget's class name, followed by an app source path and a
position, never user data. A release build never records it: the SDK returns
early when `kReleaseMode` is true, and the Flutter tool forces widget creation
tracking off in release builds, so there are no locations to read. A debug or
profile build can, but only with exploration mode on and the define set at
build time. It is never identity or hash input. See
[capture-and-fingerprint.md](../design/capture-and-fingerprint.md).
