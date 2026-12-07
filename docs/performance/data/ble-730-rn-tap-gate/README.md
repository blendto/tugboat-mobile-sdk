# BLE-730: first end-to-end run of the React Native tap identity gate

`sdks/react-native/example/tools/gate.sh` (both platforms, 3 cold launches, with and without `testID`s), Release builds
of the RN example from the BLE-730 branch on `main` at 3219a0f2: Android on the Nokia 5.4 (arm64), iOS on an iPhone 17
simulator (iOS 27.2). The collector ran on a free port the gate picked (57xxx; 3000 was not used by the app build).
`summary.txt` is the verdict, produced by `tools/gate.py` over these runs; per run `steps.tsv` and
`collector/requests.jsonl` (API keys redacted by the collector). Stripped bundles were verified: 68 of 68 app `testID`
literals in the `withid` bundles, 0 of 68 in the `noid` bundles.

Result: PASS. 84 of 87 control taps resolve (97%) on every OS and build (the 3 misses are `Text onPress` "Dismiss",
allowlisted); every step keeps its fingerprint across launches. Across OSes `canonicalPath` and fingerprint match on
25 of 32 steps with `testID`s (78%) and 24 of 32 without (75%); the differences are native chrome (Android
`ImageButton#0` vs iOS `Host#0/Control#0`), list-row indexes, and the dead tap.

Before the allowlist the same runs FAIL on Android on two collisions, both the un-hinted list row (BLE-729) and both
allowlisted: `tap Item 13` and `tapat Item 2 -360 0` share `3ac6d42019bd4e9d` (`Scrollable#0/Pressable#2`), and
`tap Like#1` / `tap Like#2` (the two `tap Like` steps, before and after the swipe, which are different rows) share
`96c69e1482839c3a` (`Scrollable#0/Pressable#0/Pressable#0`). Every scripted step is its own control (route, step, occurrence);
`tap New` (3 times, one chip) and, on iOS only, `tap Like` are declared `same-control`.

iOS `tap Like` is not the Android tap: XCUITest's first match for the label "Like" is the whole list row (its label ends
with ", Like"), so both steps tap the centre of row 0 at (0.5, 0.3), while Android taps the Like text at x=0.94.
The summary was regenerated with the stricter `gate.py` over these same runs; the runs were not repeated.

## After BLE-729 (list rows carry their data index)

The committed runs and `summary.txt` are from this second gate run (same device and simulator, the two BLE-729 allowlist entries removed)
(the example's `FlatList` uses `Tugboat.CellRenderer`). PASS on both OSes, 3 launches each. `tap Like` before the swipe is
`Scrollable#0/[item:0]/...` and after it `Scrollable#0/[item:11]/...` on Android: two different rows, two fingerprints.
On iOS both `tap Like` steps hit row 0 (see above), so the two share `Scrollable#0/[item:0]/Pressable#0`; that is why the
list shows one fingerprint fewer on iOS than on Android (8 against 9), a property of the XCUITest tap, not of the identity.

## After BLE-738 (screen markers scope ordinals)

Committed runs and `summary.txt` are from the BLE-738 branch (`script-main.txt` has 36 steps: the last four tap each
tab-bar button from two tabs, `# tab-bar`). Same devices (Nokia 5.4, iPhone 17 simulator, iOS 27.2). PASS on both OSes,
3 launches each, with and without `testID`s; the tab-bar fingerprint is compared in both builds. The Android runs
and the iOS runs are from two invocations of `gate.sh` over the same code: the first full run failed one iOS check
(`ios-withid-1` step 26, a `tap Like` on a list row recorded as a scroll event, a touch-synthesis flake on the
simulator, nothing the tab-bar steps touch), and the iOS half was re-run once and passed. Cross-OS match is 29 of 36
steps with `testID`s (80%) and 28 of 36 without (77%).

## After BLE-749 (iOS `tap Like` taps the Like button of an on-screen row)

The iOS runs (`ios-*`) are new; the Android runs are the BLE-738 ones above, unchanged. The XCUITest driver now taps
`Like` on the first list row that is on screen with its middle below the chip bar, at x=0.94 of the row (where the
button is, as on Android), once the row has stopped moving; the `same-control ios * tap Like` allowlist entry is gone.
Recorded with `gate.sh --ios` on a GitHub `macos-26` runner (Xcode 26.6, iPhone 17 simulator, iOS 26.5), 3 launches
each with and without `testID`s: PASS. The two `tap Like` steps are now two rows on iOS too: `[item:0]` before the
swipe (the same `canonicalPath` as Android) and `[item:8]` after it (Android lands on `[item:11]`; the swipe scrolls
a different distance). Cross-OS match is 30 of 36 steps with `testID`s (83%) and 29 of 36 without (80%). On this
iOS version the header back button is `Control#0` rather than `Host#0/Control#0`.

A first recording, with the row picked by its top edge, failed: after the swipe the list settles with a row's top
right at the chip bar, so that test chose row 8 in two launches and row 9 in one. The row's middle is half a row
clear of that edge. That recording's first launch also stalled on a cold simulator ("Popular" not found after 2
minutes); the second recording had no such stall.
