# BLE-730: first end-to-end run of the React Native tap identity gate

`sdks/react-native/example/tools/gate.sh` (both platforms, 3 cold launches, with and without `testID`s), Release builds
of the RN example from the BLE-730 branch on `main` at 3219a0f2: Android on the Nokia 5.4 (arm64), iOS on an iPhone 17
simulator (iOS 27.2). The collector ran on a free port the gate picked (57xxx; 3000 was not used by the app build).
`summary.txt` is the verdict, produced by `tools/gate.py` over these runs; per run `steps.tsv` and
`collector/requests.jsonl` (API keys redacted by the collector). Stripped bundles were verified: 68 of 68 app `testID`
literals in the `withid` bundles, 0 of 68 in the `noid` bundles.

Result: PASS. 84 of 87 control taps resolve (97%) on every OS and build (the 3 misses are `Text onPress` "Dismiss",
allowlisted); every step keeps its fingerprint across launches. Across OSes `canonicalPath` and fingerprint match on
24 of 32 steps with `testID`s (75%) and 23 of 32 without (71%); the differences are native chrome (Android
`ImageButton#0` vs iOS `Host#0/Control#0`), list-row indexes, and the dead tap.

Before the allowlist the same runs FAILED on Android: `tap Item 13` and `tapat Item 2 -360 0` share fingerprint
`3ac6d42019bd4e9d` (`Scrollable#0/Pressable#2`, the un-hinted list row, BLE-729). That is the one allowlisted collision.
