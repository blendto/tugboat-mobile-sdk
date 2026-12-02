# Mask levels on Android: Nokia 5.4, Android 12 (BLE-780, 2026-12-03)

`maskLevel` `allTextAndMedia` (default), `allText` and `sensitiveInputsOnly`, checked in the **captured frame**
(the JPEG the collector received), as the other labs here. Results are in
`../android-nokia-5-4-levels-rn-0-88/<level>/` and `../android-nokia-5-4-levels-rn-0-81/<level>/`
(`results.json` and the checked frames, small and masked as the SDK sent them).

## Method

The **level lab** (`sdks/react-native/example/src/screens/MaskLevelLabScreen.tsx`) is one screen of saturated
colours: a `Text` (red), an `Image` (green, a data URI), a plain `TextInput` (blue), a `secureTextEntry`
input (orange), an `email-address` input (purple), a `phone-pad` input (lime), a `<Tugboat.Sensitive>` mark
(magenta), and two plain controls outside any mask (cyan, yellow). `example/tools/maskdrive.py --level L`
launches the app with `tugboat-lab://start?maskLevel=L&collectorPort=P` (`src/tugboat.ts` reads it; one
build serves every level), converts each frame to BMP and counts pixels within 45 of each colour per
channel. A colour is *absent* at 12 pixels or fewer and *present* at 150 or more.

Per level the lab must show:

| Colour | `allTextAndMedia` | `allText` | `sensitiveInputsOnly` |
| --- | --- | --- | --- |
| text (red) | hidden | hidden | **visible** |
| image (green) | hidden | **visible** | **visible** |
| plain input (blue) | hidden | hidden | **visible** |
| secure, email, phone inputs | hidden | hidden | hidden |
| mark (magenta) | hidden | hidden | hidden |
| controls (cyan, yellow) | visible | visible | visible |

Then, at every level, **fail closed**: JavaScript expects a mark no native view was created for, and the
whole React root view must be masked (every colour absent, controls included); releasing the mark brings the
level's frame back.

On React Native 0.88 the lab also runs the 11 navigation steps of the original mask lab
(`../android-nokia-5-4/`: overflow, clipped row, push, cover, tabs, fail closed) at each level, since a
narrower level must not unmask a mark. React Native 0.81 runs the level lab alone (its scratch app has one
screen, no navigation).

## Results (debug builds with the JS bundle embedded, New Architecture)

Pixels in the level lab's frame (`open the level lab` step on 0.88; the first frame after a Release on 0.81):

| | Level | text | image | plain | secure | email | phone | mark | cyan | yellow |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| 0.88 | `allTextAndMedia` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 5417 | 5615 |
| 0.88 | `allText` | 0 | **5665** | 0 | 0 | 0 | 0 | 0 | 5417 | 5615 |
| 0.88 | `sensitiveInputsOnly` | **5644** | **5669** | **5528** | 0 | 0 | 0 | 0 | 5417 | 5615 |
| 0.81 | `allTextAndMedia` | 0 | 0 | 0 | 0 | 0 | 0 | 0 | 5647 | 5397 |
| 0.81 | `allText` | 0 | **5831** | 0 | 0 | 0 | 0 | 0 | 5647 | 5397 |
| 0.81 | `sensitiveInputsOnly` | **5362** | **5883** | **5304** | 0 | 0 | 0 | 0 | 5649 | 5397 |

**0.88: 14 of 14 steps pass at each of the three levels** (the 11 navigation steps with the same
expectations as the original lab, then the level lab, its fail-closed step and its release step).
**0.81: 3 of 3 pass at each level** (level lab, fail closed, released). The fail-closed step leaves every
colour at 0 at every level. `allTextAndMedia` is the old behaviour: the original 11 steps give the same
pixel counts as `../android-nokia-5-4/`.

## Notes

- Installed as `com.tugboat.rnexample.ble780` and `com.rn81.ble780` (an application id suffix,
  `-PappIdSuffix=.ble780` for the example), so no other app on the phone was touched. The 0.81 app is a copy of
  the BLE-773 scratch app with the package from this branch. The collector ran on its own port
  (`serve --port 47380`; the app takes it from the launch URL, `adb reverse` for that port only).
- A debug build asks the Metro server on `localhost:8081` first. Another session had that port reversed to its
  own Metro, so each app's `debug_http_host` preference was set to a dead port (`run-as`), which makes it load
  its embedded bundle. Nothing of the other session was changed.
- The first frame after a launch can come before the image has decoded; the 0.81 run checks the frame after
  the first button tap.
- Not on a device here: email and phone inputs hidden by their *input type* alone at `sensitiveInputsOnly` is
  in the frames above (purple and lime absent); a `WebView`, a `SurfaceView` and a Compose host at each level are
  JVM tests (`MaskLevelsTest`, `ComposeInViewsTest`), because the example has no web view or video.
