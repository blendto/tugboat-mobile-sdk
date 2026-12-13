# Nested navigator walk (BLE-926)

A fixed walk through nested navigators on four samples, and a script that
measures how many tap-caused `route_change`s carry their tap as
`causeEventId`. It is the before/after check for linking a tap to a route
change on another navigator (a parent, a tab container).

| Sample | Screens | Navigators |
| --- | --- | --- |
| `android-views` | `tugboat-sample` `NestedNavActivity` | activity task → root `FragmentManager` (`tabs`, `paywall`) → tab container (`tab_home`, `tab_profile`) → one stack per tab (`home_list`/`home_detail`, `profile_main`/`profile_detail`), all through `FragmentNavigation` |
| `swiftui` | `TugboatSwiftUISample` with `-TugboatNestedNav YES` (`NestedNavScreens.swift`) | root `swiftui-screens` (`tabs`, `paywall` as a full-screen cover) → one `NavigationStack` per tab of a `TabView`, each `.tugboatNavigator` hosted by `tabs`. A `TabView` is not a navigator. |
| `flutter` | example `lib/nested_nav_main.dart` (go_router) | root (`tabs` shell page, `paywall` with `parentNavigatorKey: root`) → tab `ShellRoute(observers:)` (`tab_home`, `tab_profile`) → one `ShellRoute(observers:)` per tab (`home_list`/`home_detail`, `profile_main`/`profile_detail`) |
| `flutter-stateful` | example `lib/nested_nav_stateful_main.dart` (go_router `StatefulShellRoute.indexedStack`) | root (`tabs` shell page, `paywall`) → one `StatefulShellBranch(observers:)` navigator per tab, kept alive side by side; tabs switch with `goBranch`, so there is no tab navigator |

The walk (`walk.json`), one tap per step, two seconds apart:

1. `home_list` "Open item": push on the home stack (same navigator).
2. `home_detail` "Back": pop on the home stack (same navigator).
3. `home_list` "Open paywall": the paywall on the root (child to parent).
4. `paywall` "Close paywall": pop on the root (same navigator).
5. The tab bar's "Profile tab", right after the paywall closed.
6. `profile_main` "Go to Home tab": a tab switch from inside a tab.
7. `home_list` "Show in Profile": the profile tab with `profile_detail` on
   its stack (sibling: the profile stack's changes must stay unlinked).
8. `profile_detail` "Back": pop on the profile stack (same navigator).

Android and Flutter are driven by Maestro (`android-views.yaml`,
`flutter.yaml`, `flutter-stateful.yaml`), SwiftUI by XCUITest
(`NestedNavWalkUITests`). Every button carries a Tugboat tag equal to its
step's `tap` (the SwiftUI tab bar cannot), so each recorded tap is checked.

## Run

From the repository root, with Maestro, a booted Android emulator or a
phone (`adb`), and for SwiftUI Xcode and XcodeGen:

```sh
# Android Views (builds and installs tugboat-sample)
ANDROID_SERIAL=emulator-5556 tool/dev/nested-nav-walk/run-walk.sh android-views runs/android-views

# Flutter go_router (needs the in-repo runtime: bash tool/ci/publish-android-runtime-local.sh)
ANDROID_SERIAL=emulator-5556 tool/dev/nested-nav-walk/run-walk.sh flutter runs/flutter
ANDROID_SERIAL=emulator-5556 tool/dev/nested-nav-walk/run-walk.sh flutter-stateful runs/flutter-stateful

# SwiftUI on a simulator
IOS_DEVICE=<simulator id> tool/dev/nested-nav-walk/run-walk.sh swiftui runs/swiftui

# SwiftUI on an iPhone (unlocked; allow Local Network when asked)
IOS_DEVICE=<udid> IOS_TEAM=<team id> COLLECTOR_HOST=<mac LAN IP> \
  tool/dev/nested-nav-walk/run-walk.sh swiftui runs/swiftui-phone
```

`run-walk.sh` starts the local capture collector on port 3917 (`PORT`),
reverses it to the Android device, builds and installs the sample
(`SKIP_BUILD=1` reuses it), runs the walk, and prints the measurement to
the terminal and `<out>/baseline.md`. To measure an earlier run again:

```sh
python3 tool/dev/nested-nav-walk/analyze_walk.py <sample> <out-dir> [--json]
```

## What it measures

**Taps.** The session's taps, in time order, are the steps, one each. Each
tagged tap's `tagFingerprint` must be its step's `tap` (sha256 of the tap's
`routeKey` and the tag, as the SDKs hash it); a tap without a tag is
reported as unchecked. More or fewer taps than steps, or a tap on the wrong
button, makes the walk **invalid**: the table is still printed, and the
script exits 1.

**Route changes.** A `route_change` whose `causeEventId` names a tap of the
session belongs to that tap's step, wherever it falls in time; one counted
that way on an earlier step than its time says is marked `late`. Any other
`route_change` belongs to the last tap before it. Its cause is `linked` (its
step's tap), `none` (no `causeEventId`) or `other (<id>)` (it names
something else), each counted.

Per row: the tap's screen and navigator, the route and route key the tap
was recorded with, the change and the navigator that changed (the engine id
from the new route's `routeStack` entry), and how the two navigators are
related (`same`, `ancestor`, `descendant`, `sibling`). The collector wire
format has no `parentNavigatorId`, so the navigator tree is the one in
`walk.json`. It also counts `session_start`s, lists the route changes
before the first tap, and every navigator whose first route was recorded as
a `route_push` (BLE-928).

`baseline/` holds the measurement on main before the fix (Android
emulator `bija_api36`, Android 16; iPhone 17 simulator, iOS 27.2), for
comparison after it. Each sample was walked twice with the same rows.
