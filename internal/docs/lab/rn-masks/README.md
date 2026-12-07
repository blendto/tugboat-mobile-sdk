# React Native masks: device checks (BLE-644, 2026-11-29)

Do `<Tugboat.Sensitive>` regions stay masked **in the captured frame**? This
checks the pixels the collector received, not the view tree.

## Method

The example app's "Mask lab" (`sdks/react-native/example/src/screens/MaskLabScreen.tsx`)
has two kinds of view, both plain views, neither text nor an image:

- **MAGENTA (`#FF00FF`)** inside `<Tugboat.Sensitive>`. Only a mask hides it.
- **CYAN (`#00FFFF`)** and **YELLOW (`#FFFF00`)** controls outside any mask. If one is
  missing the frame was masked whole, so a "masked" result could be a false pass.

Each step drives the app, waits for the next frame at the local capture collector,
converts the JPEG to BMP with `sips`, and counts pixels of each colour
(`example/tools/maskdrive.py`). Magenta is absent when it counts 12 pixels or fewer;
a control is present at 150 or more. The `capture_masking` diagnostic of each frame
(mode and reasons) is read from the collector log. React Native 0.88.1, Fabric (the only
architecture; `newArchEnabled=true`), debug build with the JS bundle embedded.

Each step's frame is kept here (small, masked JPEGs, masked as the SDK sent them).

## Android: Nokia 5.4, Android 12, 720 x 1560

`android-nokia-5-4/`, `results.json`. 11 of 11 steps pass.

| # | Step | MAGENTA | Control | Coverage |
| - | --- | --- | --- | --- |
| 1 | Lab screen: children overflowing their parent (a 30 px sensitive view with a 90 px magenta child below it), and a clipped list row (a 220 px row in a 100 px viewport) | 0 px | cyan 4886 | precise |
| 2 | **Control**: marks unwrapped (plain `View`), same layout | **33885 px** | cyan 7576 | precise |
| 3 | Marks wrapped again (new native views) | 0 px | cyan 4886 | precise |
| 4 | Native-stack push to a screen with its own sensitive region | 0 px | cyan 4886 | precise |
| 5 | Covered stack screen: a transparent modal over the lab, which stays painted above it | 0 px | cyan 4886 | precise |
| 6 | Cover closed | 0 px | cyan 4886 | precise |
| 7 | Tabs: tab A (sensitive, mounted) active | 0 px | cyan 4886 | precise |
| 8 | Tabs: tab A inactive (`lazy: false`, still mounted), tab B active | 0 px | yellow 4883, cyan 0 | precise |
| 9 | Relaunch: lab screen | 0 px | cyan 4886 | precise |
| 10 | **Fail closed**: JavaScript expects a mark and no native view was ever created | 0 px | **cyan 0** | wholeHost, `walkExhausted` |
| 11 | Mark released: the lab is unmasked again | 0 px | cyan 4886 | precise |

Step 2 is the control that shows the check can see magenta: without the wrapper the
sensitive-looking region is in the frame. Step 10 shows the ladder: the React root view
is masked whole (the frame is dark), and step 11 shows it lifts when the mark goes. The
inactive tab (8) and the covered screen (5) are not false failures: nothing is masked whole.

Fabric view flattening is the reason the marks are a view of their own class: a plain
`<View style={{ height: 30 }}>` is layout-only and is flattened away.

## Not covered

- **Fabric off**: React Native 0.82 and later have no legacy architecture, and this package
  requires 0.88, so there is nothing to turn off.
- **An unverified React Native version** (the React root view masked whole) is tested in
  the JVM (`ReactNativeMasksTest`), not on a device: it would need a build against another version.
- **A mark whose root view cannot be found** (the whole frame): JVM test only.
- A `Modal` is its own window and the Android capture covers the activity only (existing
  `overlayWindow` behaviour); a mark inside a `Modal` is not part of these checks.
- The Android lab shows no leak at all, so there is nothing to fix; every step above is as
  measured, with no re-runs filtered out. The first run of step 8 timed out because the tab
  tap hit the label rather than the tab button; the driver now taps by position and then a
  Pressable on tab B (a tab switch alone does not ask for a frame).

## iOS: Simulator (iPhone 17, iOS 27.2). Not a device.

`ios-simulator/` (its own README and `results.json`). 15 of 15 steps pass on the same lab, with the
same expectations, driven by an XCUITest and checked by `example/tools/maskcheck_ios.py`.
Step 10 (fail closed) is `wholeFrame` with reason `walkExhausted`; step 8 (inactive tab) has no
cyan, as intended. Steps 12 to 15 add a React Native `<Modal>` (presented by UIKit outside the
root view): with a mark missing (step 14) the modal's unmarked magenta view is masked too.

**A real leak was found and fixed.** The first iOS run failed 9 of 11 steps: the host masked a
marked view at its own frame only, and React Native views do not clip, so the magenta child
that overflows its 30 pt Sensitive parent was in every frame. `markSensitive` now masks every
visible view below the marked view (in `WindowMasks.swift`; in the `Tugboat` 0.1.3 changelog,
with a unit test). The failing first run is recorded in `ios-simulator/README.md`.

A device run on an iPhone is still owed (human gate).

## Android, React Native 0.81.6: Nokia 5.4, Android 12 (BLE-774, 2026-12-02)

`android-nokia-5-4-rn-0-81/`, `results.json`. **11 of 11 steps pass**, with the same expectations and the
same pixel counts as the 0.88 run above (cyan 4886 px, magenta 0 px except the unwrapped control at 21756 px,
step 10 `wholeHost` with `walkExhausted`, every other step `precise`). Debug build with the JavaScript bundle
embedded, New Architecture, driven by `example/tools/maskdrive.py` with this run's `--pkg` (an application id
suffix, so no other app on the phone was touched). 0.81 was added to `verifiedMinors` and `VERIFIED_MINORS`
for the run. The app is a copy of `example/` on `react-native` 0.81.6, `react-native-screens` 4.16.0 and the
0.81 template's `MainApplication.kt` (the 0.88 example's host API does not exist in 0.81); the SDK sources
are the ones in this repository. The step 9 and 10 frame numbers restart because the app is relaunched.
The first read of `coverageMode` by the script came before the diagnostics reached the collector, so the
mode and reasons in `results.json` were joined from the collector log afterwards.

iOS on 0.81 is not run: the iOS list is unchanged.

### Why frames were dark on 0.81 (and on 0.88): a development build

The "frames are dark with precise masks" report was a **development build** (JavaScript from Metro), not
React Native 0.81. This lab, like the 0.88 one, embeds the bundle, so it never saw it. `AppContainer` renders a
`DebuggingOverlay` in every development build: a full-screen, childless native view of an internal class. The
host's "unknown React Native view with no children is masked as an image" rule boxed it at its bounds, which
is the whole screen. The walk reported `mode: "precise"` with no reasons, because a view mask is not a
fallback. Fixed in `ReactNativeMasks.kt` (the overlay only draws inspector highlights and has no content).

Measured on the Nokia, Metro build, a tap after the first render, share of the frame's pixels:

| Build | Frame after a tap |
| --- | --- |
| 0.81.6, before the fix | 100% mask fill (`#1a1a1a`), no page |
| 0.88.1, before the fix | 100% mask fill: not specific to 0.81 |
| 0.81.6, with the fix | white page, about 9% mask fill (text boxes) |

(0.81.6 with the fix: frames of 207k px and 132k px, 17845 and 12187 px of mask fill.) The first frames of a
Metro build (before JavaScript has rendered) are the blank window, a uniform `#303030`: real pixels, not a
mask, and the same with and without the fix. They are the surface of an app that has drawn nothing yet.

## iOS on React Native 0.81 (BLE-777, 2026-12-02)

The same iOS lab ran on React Native 0.81.6 with `81` in the Swift `verifiedMinors`: Mask lab 15 of 15, text input lab
5 of 5, text and image masked, taps recorded. See `ios-simulator-rn081/`. A static screen posting no frames after its
launch frames is by design. Simulator only; a device run is still owed.

Why the Metro dev overlay is not boxed on iOS 0.81 (by reading the code, not a separate run): `RCTDebuggingOverlayComponentView` sets `self.contentView = _overlay`, a `RCTDebuggingOverlay`, and `RCTViewComponentView` adds that as a subview, so the view is not childless and `isUnknownLeaf` in `ios/ReactNativeMasks.swift` (which needs `subviews.isEmpty`) never matches it; the inner `RCTDebuggingOverlay` is a plain `UIView`, not an `RCTViewComponentView`, so no rule applies to it either. Re-check this case if the unknown-leaf rule changes.

## Mask levels on Android (BLE-780, 2026-12-03)

`allText` and `sensitiveInputsOnly` on React Native 0.88 and 0.81, Nokia 5.4: every level passes
(0.88: 14 of 14 at each level, 0.81: 3 of 3). See `android-nokia-5-4-levels/README.md`; frames and
`results.json` are in `android-nokia-5-4-levels-rn-0-88/` and `android-nokia-5-4-levels-rn-0-81/`.
