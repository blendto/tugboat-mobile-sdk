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
followed by an app source path and a position, never user data. Flutter never
tracks widget creation in release builds (the Flutter tool forces it off, even
with the flag), so a release build has no locations to read and never sends
`codeChain`. Debug and profile builds track by default in `flutter run`,
`flutter build apk` and `flutter build appbundle`, and exploration mode is not
release-gated (an Android intent extra or an iOS launch argument turns
`emitSceneInventory` on in any build), so any debug or profile build running in
exploration mode records it. `flutter build ios` and `flutter build ipa` have no `--track-widget-creation` flag, so those builds do not track (iOS exploration needs `flutter run`). It is never identity or hash input. See
[capture-and-fingerprint.md](../design/capture-and-fingerprint.md).
