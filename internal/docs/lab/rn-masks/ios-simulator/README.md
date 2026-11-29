# React Native masks on iOS: Simulator check (BLE-644, 2026-11-29; re-run for the review fixes)

**iOS Simulator (iPhone 17, iOS 27.2), not a device.** Nothing here was run on an iPhone. The Simulator has no
real device timing or GPU path, so a device run is still owed (a human gate).

Same question and method as the Android check in `../README.md`: do the `<Tugboat.Sensitive>` regions of the
example app's Mask lab stay masked in the frame the collector received? Magenta (`#FF00FF`) is a plain view
inside `<Tugboat.Sensitive>` and must be absent; cyan and yellow controls outside any mask must be present
(or the frame was masked whole, which would be a false pass), except in the fail-closed step where the whole
React root must be masked. Pixels are counted with `sips` and the counter in `example/tools/maskdrive.py`.

The app is driven by the XCUITest `RnExampleUITests/testMaskLab` (`example/ios/RnExampleUITests/`), which logs
each step's start and end time; `example/tools/maskcheck_ios.py` maps every step to the last frame the
collector received in that step's window and checks the expectations. React Native 0.88.1 (Fabric), Debug
build with Metro, collector on port 3107, `captureDiagnostics: true`. Tab B is reached through its tab bar
button found by label, not by coordinates. The native-stack header is masked as a solid band (known), so the
controls are in the screen body. Frames are small masked JPEGs, as the SDK sent them: `NN-<step>.jpg`.

Result: 15 of 15 steps pass. Steps 12 to 15 are the React Native `<Modal>` (see "The Modal steps"); step 10 now reports
`walkExhausted`, the engine's reason for a mask that could not be placed.

| # | Step | Expected | Counts (px) | Result | Coverage |
| - | --- | --- | --- | --- | --- |
| 1 | lab-screen | magenta absent, cyan present | magenta 0, cyan 7608, yellow 0 | pass | precise (representable, renderer) |
| 2 | unwrap-marks-control | magenta present, cyan present | magenta 33143, cyan 7608, yellow 0 | pass | precise (representable, renderer) |
| 3 | wrap-marks-again | magenta absent, cyan present | magenta 0, cyan 7608, yellow 0 | pass | precise (representable, renderer) |
| 4 | native-stack-push | magenta absent, cyan present | magenta 0, cyan 7608, yellow 0 | pass | precise (representable, renderer) |
| 5 | cover-screen-transparent-modal | magenta absent, cyan present | magenta 0, cyan 7608, yellow 0 | pass | precise (representable, renderer) |
| 6 | cover-closed | magenta absent, cyan present | magenta 0, cyan 4744, yellow 0 | pass | precise (representable, renderer) |
| 7 | tabs-tab-a-active | magenta absent, cyan present | magenta 0, cyan 7608, yellow 0 | pass | precise (representable, renderer) |
| 8 | tabs-tab-b-active | magenta absent, cyan absent, yellow present | magenta 0, cyan 0, yellow 4726 | pass | precise (representable, renderer) |
| 9 | relaunch-lab-screen | magenta absent, cyan present | magenta 0, cyan 7608, yellow 0 | pass | precise (representable, renderer) |
| 10 | fail-closed-expect-missing-mark | magenta absent, cyan absent | magenta 0, cyan 0, yellow 0 | pass | wholeFrame (walkExhausted) |
| 11 | mark-released | magenta absent, cyan present | magenta 0, cyan 7608, yellow 0 | pass | precise (representable, renderer) |
| 12 | rn-modal-open | magenta present, cyan present | magenta 18894, cyan 7612, yellow 0 | pass | precise (none) |
| 13 | rn-modal-closed | magenta absent, cyan present | magenta 0, cyan 7608, yellow 0 | pass | precise (representable, renderer) |
| 14 | rn-modal-fail-closed-expect-missing-mark | magenta absent, cyan absent | magenta 0, cyan 0, yellow 0 | pass | wholeFrame (walkExhausted) |
| 15 | rn-modal-fail-closed-closed-and-released | magenta absent, cyan present | magenta 0, cyan 7608, yellow 0 | pass | precise (representable, renderer) |

## What the first run found

The first run of this check failed 9 of 11 steps: the magenta child that overflows its 30 point
`<Tugboat.Sensitive>` parent was visible in every frame. The Swift host masked a marked view at its own frame
only, and a React Native view does not clip. Fixed in the Swift host (`Tugboat` 0.1.3): a view marked with
`markSensitive` now masks the frame of every visible view below it. The table above is the run after the fix.

## The Modal steps (review of PR 244)

A React Native `<Modal>` is presented by UIKit in the same window, outside the React root view, so the root-view
step of the ladder did not cover it. The lab screen has an "Open Modal" button; the modal holds a cyan control and a
magenta view that has **no mark of its own** (a mark does not follow a Modal).

- Step 12, no mark missing, version verified: the modal is in the captured frame and its magenta view is visible
  (the check can see it; `<Tugboat.Sensitive>` is what would hide it).
- Step 14, a mark expected and never created (`lab-expect`) with the modal open: the whole frame carries no cyan and
  no magenta. Every React Native view the walk reaches outside the root view is boxed whole, and the coverage is
  `wholeFrame` / `walkExhausted`. Before the fix, the modal was walked by the normal rules and its magenta view
  stayed visible.
- An unverified version takes the same path; its rule is covered by the unit tests
  (`ReactNativeMasksTests`), because the lab runs on 0.88 only.
