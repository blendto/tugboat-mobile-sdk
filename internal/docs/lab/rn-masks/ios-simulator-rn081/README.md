# React Native 0.81 masks on iOS: Simulator check (BLE-777, 2026-12-02)

**iOS Simulator (iPhone 17, iOS 27.2, Xcode 27.2), not a device.** React Native **0.81.6**, New Architecture, Debug
build with Metro, `captureDiagnostics: true`, collector on port 3107. `81` was added to `verifiedMinors` in
`ios/ReactNativeMasks.swift` (`[81, 88]`) before the run, so no frame was masked whole for being an unverified version.

The app is a copy of `sdks/react-native/example` with its dependencies moved to 0.81 (`react-native` 0.81.6,
`react` 19.1.4, `react-native-screens` 4.16.0, the newest 4.x tried whose codegen accepts 0.81; 4.30.1 fails), built
outside the repo. The example in the repo stays on 0.88.1. The copy carries the two app-side workarounds a stock 0.81
app needs on Xcode 27 / iOS 27 (neither is ours): `CLANG_CXX_LANGUAGE_STANDARD = c++17` for the `fmt` pod, and the
UIScene lifecycle (a `SceneDelegate` and the scene manifest), or the app traps at launch.

Same method and checks as `../README.md` and `../ios-simulator/README.md`: the XCUITest drives the app, the collector
receives frames, and the pixels of the frame are counted (magenta must be absent where masked; cyan or yellow controls
must be present, or the frame was masked whole).

## Result: pass

| Check | Driver | Result |
| --- | --- | --- |
| `<Tugboat.Sensitive>`: the 15-step Mask lab | `testMaskLab`, `maskcheck_ios.py` | **15 of 15 pass**, the same counts as on 0.88 (`masks/`) |
| Text inputs, plain and secure | `testTextInputLab`, `inputcheck.py ios` | **5 of 5 pass**; 3 taps with a `TextInput` anchor, 4 focus facts, neither typed string in any request body (`inputs/`) |
| Text and image (outside any mark) | scratch screen, see below | magenta text and image: **0 px** in the frame, 354,904 px on the unmasked screen; yellow control present (`content/`) |
| Taps | `analyze_taps.py` over the Mask lab run | 18 taps recorded, `medium` confidence (two `low`: the stack back button and a tab bar button), paths as expected (`Pressable#lab-unwrap`, `Window#modal/Pressable#lab-modal-close`, ...) |

Coverage per frame (`capture_masking`): `precise` for every step except the two fail-closed steps, which are
`wholeFrame` with `walkExhausted`, as on 0.88. Step 12 (RN `<Modal>`, no mark missing) is `precise` with no reasons and
its magenta view is visible, the control that shows the check can see magenta. No step was re-run.

Text and images: the repo example has no screen for them, so a scratch `ContentLab` screen (not in the repo) draws a
64 pt `<Text>` in `#FF00FF` and a 160 x 160 `<Image>` of a magenta PNG, with a yellow bar, outside any mark. The
control is `content/unmasked-screen-control.jpg`, a screenshot the test took at the same moment; the frame the
collector received is `content/masked-frame.jpg`. One step, one run.

## "No frames on a static screen": expected, not a bug

The capture is event driven, not periodic. A frame is taken on a trigger (`lifecycle` at session start, `route` on
screen entry, `interaction` on a tap, and a settled re-sample after a change). `SceneWatcher` is armed for a route
visit but posts a frame only when the draw token changed, so "an idle armed screen posts nothing"
(`platforms/apple/Sources/Tugboat/Host/SceneWatcher.swift`). On 0.81 with `81` verified, a cold launch of the lab app
with no touch gave two frames in the first second (`lifecycle` at 123 ms, `route` at 230 ms) and then none for 40 s.

So "no frames in 40 s" on a static screen is what the design gives. I could not reproduce a run with no frames at all:
here the launch frames arrived every time. If the spike counted only frames after launch, that explains it; if a run
ever shows no frame at launch, check that the collector is reachable first.

## Not covered

- A device run is still owed (human gate), as for 0.88.
- Expo 54 (precompiled React Native) was not run through the lab.
- The legacy architecture on 0.81 (`<Tugboat.Sensitive>` logs `No component found`) is a separate issue.
- Only the Swift list changed here; the Android and JS lists are BLE-774.
