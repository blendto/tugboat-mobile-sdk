# React Native mask levels on iOS: Simulator check (BLE-781, 2026-12-03)

**iOS Simulator (iPhone 18 Pro, iOS 27.2, Xcode 27.2), not a device.** Release builds with the JS bundle embedded.
`levels-ios-simulator-rn088/` is the example app (React Native 0.88.1, Fabric); `levels-ios-simulator-rn081/` is the
scratch app of BLE-773 (React Native 0.81.6, the package packed with `npm pack` from this branch). Both ran
the SDK from this branch (the Swift host vendored into the package).

Method: the example's `MaskLevelLabScreen` (`-tugboatLevelLab 1`) draws one element per colour: a `<Text>` (red),
an `<Image>` (green), a plain, a secure, an email-keyboard and a phone-keyboard `<TextInput>` (blue, orange, purple,
lime), a `<Tugboat.Sensitive>` magenta view, and cyan and yellow controls outside any mask. For each level
(`-tugboatMaskLevel`) a cold launch sends frames to a local collector; `example/tools/maskcheck_levels.py` counts
the colour pixels of the last frame (present at 150 px or more, absent at 12 px or fewer). `run-mask-levels-ios.sh`
runs the three levels. Frames are the masked JPEGs as the SDK sent them (`<level>.jpg`); `results.json` has the counts.

| Level | Text | Image | Plain input | Secure, email, phone inputs | Sensitive mark | Controls | 0.88 | 0.81 |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `allTextAndMedia` (default) | masked | masked | masked | masked | masked | present | pass | pass |
| `allText` | masked | **visible** | masked | masked | masked | present | pass | pass |
| `sensitiveInputsOnly` | **visible** | **visible** | **visible** | masked | masked | present | pass | pass |

Coverage was `precise`, with no fail-closed reason, in every frame.

## Not covered here

- Content the SDK cannot see into (web views, renderers) and the fail-closed rules (root, missing mark, unverified
  version) staying masked at every level: Swift unit tests (`MaskLevelTests`, `HostMaskClassifierTests`); the lab
  has no web view and the existing 15-step Mask lab (`../ios-simulator/`) was not re-run at the narrower levels.
- A textContentType-only email or phone field (no keyboard type), and a multiline `TextInput` (UITextView): unit tests only.
- A device run is still owed (human gate).
- Not run: Expo.
