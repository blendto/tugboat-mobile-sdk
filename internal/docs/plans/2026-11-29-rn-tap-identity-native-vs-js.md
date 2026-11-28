# React Native tap identity: native views or JavaScript? (BLE-726)

Status: research result, 2026-11-29 · BLE-726 · Android measured on a device, iOS
from code and earlier results only

Working note, not product docs. It answers the five questions in BLE-726 and
recommends one approach. It does not change SDK behaviour. Related:
[design note](2026-11-27-react-native-adapter-design-note.md) (section 10 is the
JS identity design), [spike probes](2026-11-27-react-native-spike-probes.md)
(BLE-681), [`docs/design/capture-and-fingerprint.md`](../../../docs/design/capture-and-fingerprint.md).

## 1. Answer in short

**Keep native hit-testing for 0.1.0. Do not build full JS identity.** Fix four
concrete defects in native identity (section 5) and add RN-aware path segments
and a JS list-index hint (the "middle option", section 6).

Why, in order of weight:

1. Downstream does not need one fingerprint across Android and iOS. The contract
   promises identity inside one build and one schema version, and tells consumers
   to namespace by build metadata (Q1). Android and iOS builds are different
   builds. The cross-OS alias is `tagFingerprint`, which already matches when a
   `testID` exists.
2. Native identity on Android works on an app with no `testID` at all: 97% of
   taps on a control resolved to that control, and all 32 steps kept the same
   fingerprint over 3 cold launches and across React Native 0.87.1 and 0.88.1
   (Q2, Q3).
3. Full JS identity costs a private-API dependency (`__internalInstanceHandle`),
   a hold on the touch path, a FlashList branch, a React/RN version canary and a
   second code path per OS, and it has not been run on a release iOS build or
   on a second RN version (Q5).
4. Native identity has real problems, but JS identity as designed does not fix
   most of them (list-window ordinals, Modal collisions). They need targeted
   fixes either way.
5. The one place native is clearly worse is **iOS without `testID`**: a tap
   resolves to `no_actionable_candidate`. That is a hit-testing gap, not an
   argument for a JS tree. It needs a native rule (section 6) and an iOS
   measurement that this note could not make.

## 2. What was measured (and what was not)

| Item | Detail |
|---|---|
| Device | Nokia 5.4, Android 12, 720x1560, arm64 |
| Build | `sdks/react-native/example`, RN 0.88.1, New Architecture, Hermes, **release** APK (JS embedded, R8 off as in the example), SDK built from this repo's `main` (`tugboat-android` from `.local-maven`) |
| Variants | **with testIDs**: the sample app as it is. **no testIDs**: same app, a Babel plugin removes every `testID` JSX attribute and the tab bar's `tabBarButtonTestID` at build time (`example/tools/strip-testid.js`, `STRIP_TESTID=1`). The bundle was checked to contain no testID strings |
| New screen | `RealisticScreen` (never has a `testID`): `TouchableOpacity`, `TouchableHighlight`, `TouchableWithoutFeedback`, `Pressable`, `Text onPress`, custom segmented tabs, a `FlatList` of 40 cards (each a `TouchableOpacity` holding an image, two texts and a nested `Pressable`), a banner that appears and disappears above the tabs, and a `Modal` |
| Script | 32 steps, `example/tools/script-main.txt`: 31 taps (2 on plain text, to test collapse; 2 on the native "Navigate up" button) and 1 swipe. Targets are found by visible text through `uiautomator`, so the same script runs on both variants. Input is `adb input` |
| Repeats | 3 cold launches (force-stop, launch) per build, each against a fresh local capture collector: with-testID and no-testID on RN 0.88.1, no-testID on RN 0.87.1 (section 3.4) |
| Tools | `adbdrive.py` (driver), `run-matrix.sh` (launches), `analyze_taps.py` and `metrics.py` (read `requests.jsonl`; steps match events by order, and every run had 32 steps and 32 events) |

**Not measured:** iOS (no device run; section 4), a with-testID build on
0.87.1, RN versions other than 0.87.1 and 0.88.1, FlashList (not in the sample),
`react-native-screens` native header taps beyond the back button, multiple
windows other than one `Modal`, release builds with R8/minification of app
classes. `adb input` produces single-finger taps and swipes only.

## 3. Results on Android (Q2, Q3)

### 3.1 Share of taps with a specific target

"Control taps" are the 29 intended taps on a control, over 3 launches (87 taps).
"Resolved" means the anchor is an actionable native view (role set).

| | with testIDs | no testIDs |
|---|---|---|
| Control taps resolved to an actionable view | 84 of 87 (97%) | 84 of 87 (97%) |
| Misses | 3: `Text onPress` ("Dismiss") resolves to the `TextView` leaf, role none | the same 3 |
| Taps that returned no target (`no_actionable_candidate`, `no_target_at_point`) | 0 | 0 |
| Plain-text taps (2 steps x 3) | resolve to the `TextView` leaf, role none, never a container and never no target | same |
| Taps collapsing onto a container (a card, a page, a `ScrollView`) | 0 | 0 |
| Confidence `medium` / `low` | 39 / 54 | 0 / 93 |
| `tagFingerprint` present | 39 of 96 events | 0 of 96 |

Why there are no container collapses: in the `uiautomator` dumps every
`Pressable` and `Touchable*` host view is `clickable` (React Native's view
manager appears to make a focusable view clickable; I did not read its source),
so every touchable is an actionable native view. A text with
`onPress` is the exception: it is handled in JS and is not clickable natively.
So "collapse onto containers" does not happen on Android for ordinary touchables;
the real failures are the next three subsections.

### 3.2 Distinctness: identities that collide

The 31 tap steps (some hit the same control more than once) gave 26 distinct fingerprints. Two
fingerprints are shared by two different controls, in **both** variants:

| Fingerprint | Controls | Cause |
|---|---|---|
| `dbfff67264d205a9` | header "+" button on the screen **and** the first item of the `Modal` menu ("Settings") | the `Modal` is a Dialog window with its own root; its first kept view is `ViewGroup#0` under the same route, exactly like the header button. No window segment in the path |
| `57257349de6ec2b1` | card "Item 2" before the scroll **and** card "Item 13" after it | a React Native `FlatList` is a `ScrollView` of `ViewGroup`s, not a `RecyclerView`: no `[item:N]` segment, and the ordinal is the position among the **currently attached** children. Clipped rows are detached, so the ordinal tracks the window, not the data index |

The same list problem hides one more case: "Like" in the first visible row has
one fingerprint for every row (`ScrollView#0/ViewGroup#0/ViewGroup#0`).

### 3.3 Stability

| Check | Result |
|---|---|
| Same step, 3 cold launches, same build | 32 of 32 stable, both variants |
| Banner above the tabs shown, hidden, shown (re-render adds a plain `View`) | "New" tab: `ViewGroup#5`, same fingerprint all three times. A plain container collapses, so it does not shift ordinals |
| List scroll | ordinals shift with the window (3.2). "Item 1" and "Item 2" differ by ordinal only |
| Adding testIDs to an app | changes fingerprints: only 18 of 32 steps keep the same fingerprint with and without testIDs, because a `testID` becomes the path segment (`ViewGroup#home-catalog`) |
| testID content | the sample app's testIDs carry data (`product-add-mini-crossbody`, `cart-plus-canvas-weekender`); they go straight into the path |

### 3.4 Across React Native minor versions (Q3)

I built the same app on **0.87.1** as a throwaway copy (`example87/`, same sources;
a project-local `npm install`, deleted afterwards), no-testID variant, and ran 3
cold launches.

| Comparison | Result |
|---|---|
| 0.87.1 vs 0.88.1, no testIDs, 32 steps | **32 of 32 fingerprints identical** (path, role, confidence) |
| 0.87.1, 3 launches | 32 of 32 stable |

Only two adjacent minors, one of them below the package's stated floor (`>=0.88`;
the peer range was not enforced for the throwaway build). Static analysis of the
rest: the native path uses the first `android.*` superclass (`ViewGroup`,
`TextView`, `ImageView`, `ScrollView`, `HorizontalScrollView`) plus clickability.
That survives a rename of RN's own classes, and a change that turned a
touchable's clickability off would be loud (every control would disappear). What
can move it is **Fabric view flattening**: a layout-only parent that gets
flattened (or stops being flattened) adds or removes a `ViewGroup` segment. Plain
containers collapse in the native rules already (only actionable, scrollable,
maskable and named views get segments), which is why the banner test and the
0.87/0.88 comparison were stable. Flattening matters for a parent that is
clickable or has a testID, and those are not flattened by RN either. Not
measured: RN 0.76 to 0.86 (below the package floor), and a flattening rule
change in a future version. The JS design has the same exposure to RN changes,
in a worse form: it reads fiber internals and host component names.

## 4. iOS (no device run)

Sources: PR #213's results, `sdks/react-native/README.md` and the Swift host
(`platforms/apple/Sources/Tugboat/SwiftUI/Identity/`). Nothing here is measured
by this note.

- A view is a tap target only with a name from `setViewNameProvider`, which the
  RN module wires to `accessibilityIdentifier` (= `testID`). The segment is
  `Named#<ordinal>`; the name becomes the `tag`, so `tagFingerprint` is the alias.
- RN iOS views are plain `UIView`s. The host cannot tell a `Pressable` from a
  `View`, so **an app with no `testID` has no target**: the tap fails with
  `no_actionable_candidate` (the Apple README says so in plain words).
  Expected share of taps with a specific target on iOS, no testIDs: about 0%,
  against 97% on Android. This follows from the code and is not measured.
- The testID is not in the iOS path (`Named#<ordinal>`), so iOS and Android
  `fingerprint` differ even for the same control; `tagFingerprint` matches.

## 5. Q1: does downstream need the same fingerprint on both OSes?

No, by the contract, and no evidence in the repo says the pipeline needs it.

- `docs/design/capture-and-fingerprint.md`: identity is "deterministic within one
  build and fingerprint schema version"; "cross-build stability is not promised.
  Consumers should namespace identity by build metadata and
  `fingerprintSchemaVersion`"; "cross-build fingerprint equivalence remains
  outside this repository". Every event carries `build.platform` and
  `build.appId`, so an Android and an iOS build are two namespaces already.
- Flutter's contract is the same. Flutter's contract makes no cross-OS promise either; any equality there
  would come from a shared widget tree, and I did not check it.
- ADR 0009's sentence ("JS computes identity so an app's iOS and Android builds
  produce the same fingerprints") is the only source of the requirement. It was
  a design preference, and BLE-669 repeated it as a done-when. I found no
  consumer that joins on it. **Open question for the user:** if Context Graph
  needs one fingerprint per control across OSes, that changes this
  recommendation. `tagFingerprint` (testID) already gives a cross-OS key without
  JS identity.

## 6. Defects found, and the middle option (Q4)

### 6.1 Defects in native identity (fix regardless of the choice)

| # | Defect | Fix (estimate, not built) |
|---|---|---|
| D1 | `FlatList` rows collide: no data index, window-relative ordinals (3.2) | JS marks the cell with its index. A `FlatList` `CellRendererComponent` wrapper, or `Tugboat.ListItem index` around the row, sets a native view tag the host reads into `[item:N]`. About 2 to 3 days with a test. FlashList needs its own wrapper (not measured) |
| D2 | `Modal` and other Dialog windows collide with the main window (3.2) | add a window segment (e.g. `[window:1]`) to paths from a non-main window. Native-only, about 1 day. Changes fingerprints of existing Dialog taps, so a schema-version question |
| D3 | `Text onPress` resolves to the leaf text, not an actionable role | JS marks pressable texts, or the host treats a `ReactTextView` in a touchable ancestor as the target. About 1 day |
| D4 | testIDs enter the path and carry data (3.3) | already designed: `identity.testIdInPath` switch, and a data-derived filter (BLE-669's done-when). Android-only work, about 1 day |
| D5 | iOS: no target without `testID` (section 4) | native rule: an RN component view that is an accessibility element (`Pressable` and `Touchable*` default `accessible` to true) is a target. **Unmeasured:** must be checked on a simulator first. About 2 days plus a measurement |

### 6.2 The middle option

Native hit-testing on both OSes, with the path built from React Native host
component names and testID, and a JS hint only where native has no data:

- **Token.** Replace the Android platform-class token (`ViewGroup`) with the RN
  host name where the view class is a known RN class
  (`ReactViewGroup` -> `RCTView`, `ReactTextView` -> `RCTText`,
  `ReactImageView` -> `RCTImageView`, `ReactScrollView` -> `RCTScrollView`,
  `ReactHorizontalScrollView` -> `AndroidHorizontalScrollView`, ...). iOS uses
  the matching `RCT*` names. This needs one new seam in each host (a token
  mapper next to `setViewNameProvider`), about 2 days on Android and 2 on Swift,
  and it is a public host API addition, so API dumps and versions move.
- **Segment form.** `Token#<testID>` or `Token#<ordinal>` on both OSes. Then the
  structural `fingerprint` matches across OSes **for named controls** (and for
  unnamed ones only if the two OSes build the same kept-view set, which section
  4 says they do not).
- **Index, window, pressable text** from D1 to D3.

I did **not** prototype it on the device: the dominant defects (D1, D2) are not
token problems, so a token patch would not have changed the measured outcome,
and the device lock was needed by another agent. The estimate rests on reading
`AnchorResolver.kt`, `CanonicalPath.kt`, `PlatformToken.kt` and `ViewRules.kt`.
Expected result: Android fingerprints change once (schema or build namespace),
stability stays as measured, cross-OS `fingerprint` equality holds for
testID-named controls and not for the rest.

## 7. Q5: cost and risk of the full JS version

From the design note (section 10, 15), the spike (BLE-681, one RN version, no
release iOS) and the 0.87/0.88 builds here.

| Item | Cost or risk |
|---|---|
| Private React internals | `event._targetInst` is gone on 0.88; the fallback is `event.target.__internalInstanceHandle`. Both are undocumented, and Hermes release builds were only partly exercised. Needs a canary per React and RN release |
| Touch path | the anchor must be matched to the native `up`, with a hold (design: 100 ms) on the host queue; busy JS delays or loses taps. Android matching by `nativeEvent.timestamp` is **not hooked** natively (S7 partial) |
| Roles from host names | names differ by OS (S3 partial); pager, FlashList v2 and some third-party views are open |
| FlashList 2 | cell rule fails as written (S4) |
| Native-only taps (back button, tab bar, alert) | the host still has to resolve them natively, so native identity stays |
| Region seam | BLE-682 and BLE-683 (asynchronous anchor, held `up`, in-order facts, no host-path prefix) are the largest part of the work and exist only for JS identity |
| iOS | spike was debug and simulator only; release not run; Modal unproven |
| Total (my estimate) | 3 to 5 engineer-weeks for both OSes with conformance, against about 1.5 weeks for the middle option |

What JS identity buys: the same `fingerprint` string on both OSes for unnamed
controls, list indexes from `FlatList` props, and no dependence on native
clickability. The first is not a requirement (Q1); the second is also available
from D1's hint.

## 8. Recommendation

1. **Native hit-testing stays the source of identity in 0.1.0** (Android and iOS).
2. **Do the middle option**: D1 to D5 plus RN host tokens. Cross-OS equality is a
   property of `tagFingerprint` and of testID-named controls; the docs say so.
3. **Decide the cross-OS question with the Context Graph owners** (Q1). Reopen JS
   identity only if they confirm a join on one fingerprint across OSes, and then
   as a later release.
4. **Measure iOS** before BLE-669's replacement is accepted: the accessibility
   element rule (D5) and a no-testID run on a simulator with the same script.
5. Keep `strip-testid.js` and the script for regression: a fixed script, 3
   launches, `metrics.py`, the collision list as the pass criterion.

## 9. Suggested Linear comments (not applied)

- **BLE-669** (rescope, rename to "React Native taps have stable fingerprints"):
  drop "the same on Android and iOS" and the JS canonicalization done-when.
  New done-when: D1 to D4 (list index hint, window segment, pressable text,
  testID-in-path switch and data-derived filter); `tagFingerprint` is the
  cross-OS alias; sample-app script has zero shared fingerprints between
  distinct controls, stable over 3 launches (`metrics.py`). Keep the schema
  version statement. Blocked by the Q1 decision, no longer by BLE-681.
- **BLE-644** (masks): no change from this research. Note that taps in a
  `Modal` are recorded on Android (event seen), but the Dialog window's pixels
  are an `overlayWindow` gap; keep as is.
- **BLE-682** (Android region): reduce to the parts that do not need an
  asynchronous anchor: route key from the region, suppress `react-native-screens`
  fragment navigation, window segment (D2). Drop the asynchronous anchor and the
  held `up` unless JS identity is reopened.
- **BLE-683** (Swift region): same reduction. Add the D5 rule (accessibility
  element RN views are targets) as the first task, with a simulator measurement
  of the no-testID script. Drop the asynchronous anchor.
- **BLE-685** (scroll facts): drop "JS sends scrollable-ancestor anchors with the
  down anchor". Native resolves the scroll view anchor as it does today (a
  `ScrollView` target). Keep native offsets and phases. Add D1 so FlatList
  scrolls and rows share the index. Check on device that horizontal lists give
  the same facts (not measured here).
- **BLE-686** (text input): role comes from the native view (`EditText`,
  `UITextField` inside RN's input), already `textField` on Android. Done-when:
  anchor role and focus facts checked on both OSes. No JS involvement.
- **BLE-687** (navigation): unchanged (navigation facts stay in JS). Make the
  route key the same string in facts and in the native anchors (the Android
  host already reports `Tabs/Home`, `Cart`, `Realistic`). Note: a tab-bar tap
  carries the route at `down`, so "tab-catalog" is attributed to `Tabs/Home`;
  document it next to the order of `up` and navigation facts.
- **New (suggest):** a Linear issue for the iOS no-testID measurement and the
  decision on Q1.
- **BLE-668** (release): the "same fingerprints on both OSes" gate becomes
  "same `tagFingerprint` for testID-named controls on both OSes".

## 10. Judgment calls made without asking

- Stripped testIDs with a Babel plugin rather than editing every screen: it
  keeps one source tree and removes `tabBarButtonTestID` too.
- Used the example app's own Pressable-based screens plus one new screen
  without testIDs, instead of a separate app.
- Did not prototype the middle option on the device (reason in 6.2).
- Skipped the with-testID run on 0.87.1: another agent held the device lock
  after I yielded it.
- Built only arm64 APKs to save time; behaviour is not ABI-dependent.
