# React Native adapter

`@tugboat-ai/react-native` 0.0.20: Android and iOS. A thin TurboModule over
`tugboat-android` and the Swift host (`platforms/apple`). React Native draws real
native views, so the host's adapter records frames, masks, taps and scrolls as in
a native app. JavaScript starts the SDK and marks sensitive regions; events are
built by the shared C++ engine, never in JavaScript. Raw pixels never enter
JavaScript.

```sh
npm install @tugboat-ai/react-native
```

React Native 0.81 or later, New Architecture only. On the legacy architecture `Tugboat.start` logs one
error and nothing is captured; `Tugboat.Sensitive` and `Tugboat.ListItem` render as plain `View`s with their props so the app still works. The native Android SDKs
(`com.gettugboat.sdk:tugboat-android` and `tugboat-okhttp` on Maven Central) come in
as dependencies of the package. On iOS the package carries its own native code (the
Swift host, the session engine and the capture runtime) and compiles it with your app,
so `pod install` needs no registry entry. An app needs nothing else. To build against the in-repo SDKs instead, see "Building
against the in-repo SDKs" below.

```ts
Tugboat.start({
  collector: { baseUrl, apiKey }, // both required: the SDK has no default collector URL
  app: { name },
  enabled: true, // default false: dormant until Tugboat.activate(id)
});
<Tugboat.Sensitive>{/* card fields, ... */}</Tugboat.Sensitive>
```

Also `activate`, `deactivate`, `stop`, `setUserId`, `setTraits`, `captureException` (see "Errors"), and `health()`, which returns a
`Promise<{ pending, accepted, dropped }>`: the collector sink's counters (Flutter's `TugboatSinkHealth`,
same names and meaning). They are native and for the whole app process, so they include earlier
sessions and survive a new activation or a reload; they are zero before the first session. It never
rejects (zeros where the native module is not linked) and sends nothing to the collector. `fetch`,
`XMLHttpRequest` and, in Expo, `expo/fetch` are recorded through an OkHttp interceptor
(path only). On Android the interceptor comes from an `OkHttpClientProvider` client
factory that the package installs at process start. React Native has one factory slot:
see "Known gaps" if your app sets its own.

## Lists

A tap path names a control by where it sits in the native view tree. A `FlatList` only keeps the
rows near the screen attached, so without help a row's path counts it among the rows attached
right now, and the same row has a different path after a scroll (and two different rows can
share one: "Item 2" before a scroll and "Item 13" after it). Give every row its data index and the
path reads `Scrollable#0/[item:13]/Pressable#like` however far the list has scrolled.

Opt in once per list, with the cell renderer:

```tsx
<FlatList CellRendererComponent={Tugboat.CellRenderer} data={data} renderItem={...} />
```

It works the same for `VirtualizedList` (a section list's index counts its section headers and
footers, as `VirtualizedList` does). `SectionList` is built on `VirtualizedList` and should work
the same, but it is not tested with the hint. To do it by hand, make the root of
the row `<Tugboat.ListItem index={index}>`. Wrap the row and style a child: on Android the native
view does not apply `View`'s border (`borderWidth`, `borderColor`), `overflow`, `pointerEvents`,
`hitSlop` or `accessible` props, so a row styled on `Tugboat.ListItem` itself can render differently
from a `View` (`Tugboat.CellRenderer` is not affected; a list passes it layout and transform styles
only). With `numColumns` above 1 a cell is a row of several items, so `N` is the row's index and the
items inside it are counted as ordinals within the row. The index is the row's position in the data, a whole number from 0; anything else is ignored
and the row has no list segment. Nested lists give one `[item:N]` per level. The row's own
view takes no segment of its own, so a row view does not change a sibling's ordinal, and the row
wrapper is never a tap target: a tap on a row's empty area resolves to the nearest kept ancestor,
the same on Android and iOS. A control in a hinted row is reported with `medium` confidence even
with no `testID`.

Opting in is explicit. React Native has no hook that wraps every list, and patching
`VirtualizedList` would break on each React Native release. The native view the hint rides on is
never flattened (`collapsable={false}`).

Without it, a list works, with a weaker path:

- A row's controls are numbered among the **attached** rows, so they shift when the list
  scrolls. Two rows can share a fingerprint, and a tap can have the fingerprint of a different
  row later. The anchor's confidence is `low` unless the control has a usable `testID`.
- A control with a usable `testID` is still named: `Pressable#like` in every row is one
  fingerprint for all rows, so pass the hint when rows repeat a `testID`.
- `testID`s built from the data (`item-8841`) are never used (see `identity.testIdInPath`).

`FlashList` and other list components need their own hint and are not covered yet; they behave as
a list without the hint. Do not use `Tugboat.CellRenderer` or `Tugboat.ListItem` with them until
they are covered, as a recycled row would keep an index that is no longer its own.

## Scrolls

Scrolls are recorded natively, with nothing to configure and nothing sent from JavaScript: the host
adapter watches React Native's scroll views (`ScrollView`, `FlatList`, horizontal lists, nested
scrollers) for their offsets, and a scroll is `start`, `update`s, `end` (and `overscroll` at an
edge). `start` carries the scroll view's anchor, built with the same path grammar as a tap, so a
`FlatList` with `testID="feed"` is `Scrollable#feed`, and a vertical list inside a horizontal pager is
`Scrollable#pager/Scrollable#page-0`. A horizontal list is `Scrollable` too, on both OSes (not
`AndroidHorizontalScrollView`), so a carousel has the same path and fingerprint on Android and iOS. A
list's anchor is the list, not a row, so it is the same with and without `Tugboat.CellRenderer`.

Checked on a Nokia 5.4 and an iPhone simulator with the example's Scroll playground
(`example/tools/script-scroll.txt`: an unhinted and a hinted `FlatList`, a carousel, the page, a nested
vertical page and a nested horizontal pager): every swipe is one `scroll` event, and the fingerprints
and paths are the same on both OSes. Run it from `sdks/react-native/example`:
`SCRIPT=tools/script-scroll.txt tools/gate.sh` (`SCRIPT` is relative to the directory you run it from).

- A swipe in the first second or so after a navigation can lose its `position` (and `beforeFrame`) on
  Android: the route change is reported after the swipe. The scroll still has its anchor.
- `FlashList` is not tested: it is not a dependency of the example. It is built on `ScrollView`, so its
  scroll view should be recorded like any other, but its rows are not hinted (see "Lists").
- `SectionList` is not tested. It is built on `VirtualizedList` and should be recorded like a `FlatList`,
  but no run in the example covers it.

## Expo

Needs a development build (`expo prebuild`, `expo run:android`, or EAS Build).
**Expo Go cannot load the package**: it has native code that Expo Go does not
contain. Expo SDK 54 (React Native 0.81) or later; the New Architecture must be on (it is
the default, and always on from SDK 55). Checked on Android with Expo SDK 54 and 58,
Expo Router and `expo-dev-client`; iOS needs no separate native install (see "iOS"),
and builds with Expo SDK 54 (see "React Native 0.81 and Xcode 27" below).

```sh
npx expo install @tugboat-ai/react-native
```

Add the config plugin to `app.json`, then `npx expo prebuild`:

```json
{ "expo": { "plugins": ["@tugboat-ai/react-native"] } }
```

The plugin edits no native files (autolinking and the library manifest do the
work). It only fails `prebuild` with a clear message if `newArchEnabled` is `false`.

Expo Router: pass its navigation container ref, from the root layout.

```tsx
import { Stack, useNavigationContainerRef } from 'expo-router';
import { useEffect } from 'react';
import { Tugboat } from '@tugboat-ai/react-native';

Tugboat.start({ collector: { baseUrl, apiKey }, app: { name }, enabled: true });

export default function RootLayout() {
  const ref = useNavigationContainerRef();
  useEffect(() => Tugboat.trackNavigation(ref), [ref]);
  return <Stack />;
}
```

Screens are named by route file name: `index`, `detail/[id]` (Expo Router's `__root`
prefix is dropped). The development build's dev menu is not a screen.

A tab bar or a JS header sits outside the focused screen. To keep one fingerprint for it on every
tab, pass `Tugboat.screenLayout` as the navigator's `screenLayout` option (React Navigation 7;
Expo Router takes the same option on `<Stack>` and `<Tabs>`). It wraps each screen in a plain `View` with
`nativeID="tugboat-route:<route key>"`, and a tap is rooted at the route of the nearest wrapper above
the tapped view (the focused route when there is none). The wrapper also scopes the unnamed ordinals
(`Pressable#1`): the controls inside a screen do not count toward the ordinals of views outside it, so a tab
bar button has one route key and one fingerprint on every tab, with or without a `testID`.

**Set it on every navigator, down to the innermost** (the root stack, each tab navigator, each stack
inside a tab):

```tsx
<Stack.Navigator screenLayout={Tugboat.screenLayout}>…</Stack.Navigator>
<Tab.Navigator screenLayout={Tugboat.screenLayout}>…</Tab.Navigator>
```

Set on the outer navigator only, the screens inside a tab have no wrapper of their own, so every
control in every tab is rooted at the outer wrapper's route (`Tabs`, not `Tabs/Home`) and two controls
with the same path on different tabs share a fingerprint. Chrome of the root navigator (a root stack's
header above the tabs) has no wrapper above it and follows the focused route. If your app already sets
`screenLayout`, compose: `screenLayout: (p) => Tugboat.screenLayout({ ...p, children: yours(p) })`
(the wrapper is a plain `View` with `flex: 1`; check a `formSheet` that fits its contents and a
transparent modal).

Network:
- **Android:** `fetch` (Expo's `expo/fetch`, also imported directly), `XMLHttpRequest`
  and libraries built on it (axios) are each recorded once. Expo's client is built
  from the same `OkHttpClientProvider` factory as React Native's. Not recorded:
  `Image` and `expo-image` loads (the factory skips the clients React Native's Fresco
  and `expo-image`'s Glide build), the shared `OkHttpClientProvider.getOkHttpClient()`
  client, and `expo-file-system` transfers (they use `createClientBuilder()`, which
  never calls the factory). Libraries that call `OkHttpClientProvider.createClient()`
  (for example `react-native-worklets`) are recorded. No `EXPO_PUBLIC_USE_RN_FETCH`
  workaround is needed. If your app sets its own `OkHttpClientFactory` (for example
  for certificate pinning), `expo/fetch` is not recorded: see "Known gaps".
- **iOS:** `fetch` and `XMLHttpRequest` in a bare React Native app, and `XMLHttpRequest` and axios in Expo,
  are recorded natively, once each. Expo's `fetch` (`expo/fetch`, the global `fetch` in Expo 58) builds its
  own `URLSession` that React Native's networking never sees, so `Tugboat.start` records it with a
  JavaScript wrapper around the global `fetch` instead (BLE-745): it tells the native SDK when a call
  begins and how it ends, passes your arguments through unchanged and returns a promise derived from the original, so
  your app gets the same `Response` or the same error object and the same streamed body as without
  Tugboat, and an unhandled rejection of a `fetch` you never awaited is still reported by your
  unhandled-rejection tracker. Only
  the method, status and the route (scheme, host and path, never the query) are recorded. For a direct
  import, pass it through the helper: `import { fetch as expoFetch } from 'expo/fetch'; const fetch =
  Tugboat.wrapFetch(expoFetch);` (it returns its argument unchanged on Android, and for a function that
  is already wrapped or is React Native's own `fetch`).
  Limits of this path: no error body is kept for these calls; the call ends when the response headers
  arrive, not when the body ends; a `fetch` reference captured before `Tugboat.start` is not recorded; a library that wraps the global
  `fetch` before `Tugboat.start` (crash reporters and RUM SDKs often do) hides Expo's mark, so nothing
  is recorded and nothing warns; an `AbortSignal.timeout` abort is recorded as `cancelled`; a
  direct `expo/fetch` import is recorded only through `Tugboat.wrapFetch`. The wrapper is installed only
  on iOS, with `captureNetwork` not `false`, when the global `fetch` is Expo's. With
  `EXPO_PUBLIC_USE_RN_FETCH=1` the global is React Native's `fetch`, which is recorded natively, so it is
  not wrapped (one event per call, never two). `networkRoutes`, `networkUnmatchedRoutes` and
  `networkAllowHosts` apply to this path as to every native call. `Tugboat.stop()` puts the original back.
  Checked on the iOS simulator in Expo 58 with and without that flag (a `fetch`, a streamed direct import,
  `XMLHttpRequest`, a refused connection and an aborted `fetch`: one event each); not checked on a device,
  nor with axios itself (it runs on `XMLHttpRequest`).
- **Each call is recorded once.** Network capture is native and sits below `fetch`, `XMLHttpRequest` and
  every library built on them, so there is one recorder per call and no JS-side adapter to double it. The
  one exception is Expo's `fetch` on iOS, above, which is recorded by the JavaScript wrapper and, by
  construction, not also natively. No mark is needed on a request: do not add `tugboat_dio`-style interceptors or a second native Tugboat
  adapter to the same app.
- **Network capture is native, on purpose.** Calls are recorded by the OkHttp client factory on Android
  and by `TugboatHTTPRequestHandler` on iOS, not by a JavaScript `XMLHttpRequest` wrapper. A wrapper
  around `XMLHttpRequest` would record a call twice (React Native's `fetch` is built on it) unless it
  added a request header, and a header reaches your servers (CORS, signed requests); and nothing may block
  a network thread on the JavaScript thread. So no JavaScript runs per request, and the route is chosen by
  patterns native code applies. The one exception is Expo's `fetch` on iOS: BLE-745 checked (by reading the
  Expo source, not by a run) that it builds its own `URLSession`, which native capture cannot see, so a
  small JavaScript wrapper reports its begin and end to native code, which applies the same route rules.
  It adds no header and runs no JavaScript before the request is sent.
- **Which route a call is recorded with** (Android and iOS): by default the URL path, so an id, an email
  or a token in a path (`/reset/<token>`) is recorded as it is. `networkRoutes` lists path patterns
  instead; `:name` matches exactly one path segment, the first pattern that matches wins, and the call is
  recorded with the PATTERN as its route:

  ```ts
  Tugboat.start({
    // ...
    networkRoutes: ['/orders/:id', '/users/:userId/addresses'],
    networkUnmatchedRoutes: 'drop', // optional: 'path' (default) or 'drop'
  });
  ```

  `GET /orders/8841?email=ada@example.com` is recorded as `GET /orders/:id`: the id, the email and the
  query never leave the device. A path no pattern matches is recorded as its path (`'path'`, the default
  and the behaviour before this option) or not at all (`'drop'`, the stricter choice for an app whose paths
  can carry user data; with no `networkRoutes` it records no network call). Matching runs in native code
  for every request, on the path after the engine's normalisation (the one the error-body URL rules use:
  escapes of unreserved characters decoded, `.` and `..` segments resolved, runs of `/` collapsed, one
  trailing `/` ignored); the query is never read. Literal segments match exactly, with case. A segment
  that holds other `%` escapes is still one segment and matches `:name`: that is how a path with
  percent-encoded characters (`/reset/a%40b.com`) is recorded, which the engine otherwise refuses.
  A pattern is a path of plain segments. One with a `?`, `#` or `%`, a host or scheme (it must start
  with `/`), an empty, `.` or `..` segment, a `:name` that is not a letter or `_` followed by letters,
  digits and `_`, a character a path does not keep as typed (a space, a non-ASCII character, `[`, `]`,
  `{`, ...), or more than 256 characters, is refused: it is skipped with one warning, and unmatched paths
  are then not recorded (as with `'drop'`), so a refused pattern never records the raw path it was written
  to replace. A well-formed pattern that matches nothing (`/order/:id` for `/orders/...`) does not turn
  that on: its paths are recorded as their path, so check the collector after you add a route. The same holds for a `networkRoutes` that is not an array of strings and a
  `networkUnmatchedRoutes` that is neither `'path'` nor `'drop'`. Read for every request; a later `start`
  applies from then on. The same cases (`conformance/network/route_patterns.json`) run on Android, iOS and
  in `npm test`.
- **Which URLs keep an error body** (Android and iOS): by default a failed call (status 400 or more) keeps a
  bounded copy of its response body. `networkErrorBodyDenyUrls` and `networkErrorBodyUrls` choose which
  request URLs may, with the rules of `tugboat_dio`'s `errorBodyDenyUrls` / `errorBodyUrls`:

  ```ts
  Tugboat.start({
    // ...
    networkErrorBodyDenyUrls: ['api.example.com/auth/*', '*.payments.example.com'],
    networkErrorBodyUrls: ['api.example.com/*'], // optional: only these keep a body
  });
  ```

  A pattern is `host[/path]`: `*` is the only wildcard (a `*` in the host never reaches into the path),
  matching ignores case, and a pattern without `/` matches every path of that host. A
  `networkErrorBodyDenyUrls` match always wins. A set `networkErrorBodyUrls` allows only matching URLs (`[]`
  allows none); unset (default) allows every URL not denied. The request URL and every redirect hop must be
  allowed. An unusable pattern (a scheme, port, query, space, non-ASCII character, `//`, ...) in
  `networkErrorBodyDenyUrls` drops every error body; in `networkErrorBodyUrls` it is skipped. Only the host and
  path are compared (never the query, and never recorded), read as Flutter reads them: escapes of
  unreserved characters are decoded (`/%61dmin` is `/admin`), `.` and `..` segments are resolved, runs of `/`
  collapse, and an internationalized host is its punycode name (`xn--bcher-kva.example`, never
  `bücher.example`: write the punycode name in a pattern). The call, its status, and its duration are recorded
  whatever the rules say. The rules are read for every request, on both platforms, so a later `start` with a
  tightened list applies from then on. A value that is not an array of strings (a plain string, a non-string
  entry) keeps no error body at all until it is fixed, with one warning: a typo never leaks one.
- A development build allows cleartext HTTP, so a local collector at
  `http://localhost:<port>` works (`adb reverse`). A release build needs HTTPS.

## React Native 0.81 and Xcode 27

React Native 0.81 (Expo SDK 54) is the lowest supported version; 0.81 and 0.88 are the
ones tested. Notes for apps on it. The iOS ones are not caused by this package:
a stock app without it fails the same way on Xcode 27 and iOS 27.

- **Xcode 27, bare React Native 0.81:** the `fmt` pod fails to build with `call to consteval
  function ... is not a constant expression`. Build it as C++17: add the `each` block below to the
  `post_install` your `Podfile` already has (keep its existing `react_native_post_install(...)` call as it is):

  ```ruby
  post_install do |installer|
    react_native_post_install(installer) # your existing call, with its existing arguments
    installer.pods_project.targets.each do |target|
      next unless target.name == 'fmt'
      target.build_configurations.each do |c|
        c.build_settings['CLANG_CXX_LANGUAGE_STANDARD'] = 'c++17'
      end
    end
  end
  ```

  Expo SDK 54 builds React Native from precompiled binaries on iOS, so it does not need the
  `fmt` change (unless `ios.buildReactNativeFromSource` is `true`, which takes the bare path).
- **Xcode 27, Expo SDK 54 (and bare 0.81):** pods such as `SDWebImage` still declare iOS 9.0 as
  their deployment target, which Xcode 27 rejects (it supports 15.0 and up). Raise it in the
  `post_install` of the `Podfile`, after the `react_native_post_install(...)` call:

  ```ruby
  installer.pods_project.targets.each do |target|
    target.build_configurations.each do |c|
      c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '15.1' if c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'].to_f < 15.0
    end
  end
  ```

  In Expo the `Podfile` is generated, so a hand edit is lost on `npx expo prebuild --clean`.
  `expo-build-properties` does not help: its `ios.deploymentTarget` only sets the `platform :ios`
  line, not each pod. To keep the fix, add a small local config plugin (`plugins/pods-ios-target.js`,
  listed in `app.json` `plugins` after `@tugboat-ai/react-native`) that patches the `Podfile`
  at prebuild:

  ```js
  const { withDangerousMod } = require('@expo/config-plugins');
  const fs = require('fs');
  const path = require('path');

  const FIX = `
      installer.pods_project.targets.each do |target|
        target.build_configurations.each do |c|
          c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '15.1' if c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'].to_f < 15.0
        end
      end`;

  module.exports = (config) =>
    withDangerousMod(config, ['ios', (cfg) => {
      const file = path.join(cfg.modRequest.platformProjectRoot, 'Podfile');
      const src = fs.readFileSync(file, 'utf8');
      if (src.includes('IPHONEOS_DEPLOYMENT_TARGET')) return cfg; // already patched
      const call = /react_native_post_install\([\s\S]*?\n\s*\)/;
      if (!call.test(src)) throw new Error('Podfile has no react_native_post_install call');
      fs.writeFileSync(file, src.replace(call, (m) => m + FIX));
      return cfg;
    }]);
  ```
- **iOS 27, any app from a React Native 0.81 or Expo 54 template:** the app crashes at
  launch (`EXC_BREAKPOINT` in `UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption`)
  until it adopts the UIScene lifecycle: a `UIApplicationSceneManifest` in `Info.plist`
  and a `SceneDelegate` that creates the window. Expo 54 needs this too.
- **`react-native-screens`:** 4.30.x fails codegen on React Native 0.81; 4.16.x works.
- **Android:** needs `tugboat-android` 0.2.0 and `tugboat-okhttp` 0.1.2 from Maven Central,
  which this version pins (see "Android").

## iOS

The module (`ios/`) calls the Swift host through `TugboatRN.swift`. The npm package
ships the host, the session engine (C++17), the capture runtime and the privacy
manifest under `ios/vendor/`, and `TugboatReactNative.podspec` compiles them as one
pod. `pod install` is all an app needs: iOS has no separate native install and no
CocoaPods trunk dependency. Only two linking modes are tested: default static
linking and `use_frameworks! :linkage => :static`. Dynamic frameworks are untested.

Do not mix this package with the `Tugboat`, `TugboatSessionEngine` or
`TugboatCaptureRuntime` pods from CocoaPods trunk in one app: both would define the
same symbols (duplicate symbols at link time). Use one or the other.

How iOS differs from Android:
- JavaScript names every screen (`setScreen`, `trackNavigation`); no view
  controller is a route (`trackHostingControllers: false`). The first screen named
  is the session's initial route (`session_start`, with a frame of its own, as on
  Android), and an app that never names one reports no routes.
- A `testID` is the view's `accessibilityIdentifier`. Like Android (0.0.12), iOS puts a usable
  `testID` in the path as `<Role>#<testID>` (`Pressable#pay`, roles `View`, `Text`, `Image`,
  `Scrollable`, `TextInput`, `Switch`, `Pressable`, `Node`), and the name is the anchor's `tag`, so
  `tagFingerprint` is the alias. `identity.testIdInPath` applies on iOS too. A native navigation bar
  button is `Host#<k>/Control#<n>`; a React Native `Pressable` in the bar (`headerLeft` /
  `headerRight`) resolves by the same rules as any other, e.g. `Host#0/Pressable#save`.
- React Native's paragraph and image views draw their own pixels and are masked
  whole (the host's `setViewRoleClassifier`); `UITextField`/`UITextView` inside
  text inputs are masked as in any app. `<Tugboat.Sensitive>` masks its view and
  everything under it.
- Network: `TugboatHTTPRequestHandler` replaces React Native's HTTP handler while
  `captureNetwork` is on (after `Tugboat.start`), with the same session setup (no
  custom session configuration or interceptor, which RN lets an app set through
  `RCTSetCustomNSURLSessionConfigurationProvider`). `captureNetwork: false` leaves
  the default handler alone. Route is the `networkRoutes` pattern the URL path matches, else the URL
  path, percent-encoded (see "Which route a call is recorded with"), never the query.
- Tap targets: only a view with a `testID` is a target (Android targets any
  clickable view), so a `Pressable` without one resolves to its nearest named
  ancestor. A named target's anchor carries `actions: ["tap"]` and `enabled` (the
  view takes touches and is not marked not-enabled); iOS cannot tell a `Pressable` from a plain view, so every named view
  reports `tap`. `<Text
  testID>` and a `testID` on a `TextInput` or scroll view are not used as the tag.
  `captureSystemInput` is ignored on iOS. On iOS a `testID` is read as the view's
  `accessibilityIdentifier`, under the same rule as Android: a value that looks built
  from data is dropped, and the view is named by its ordinal.
- Network: remote `<Image>` downloads also go through React Native's networking
  but are not recorded (as on Android and in Flutter): the handler skips requests
  React Native's image loader tags (`trackingName` `RCTImageLoader`). A `fetch` or
  `XMLHttpRequest` of an image URL is still recorded. The handler also bypasses anything that wraps
  `RCTHTTPRequestHandler` (certificate pinning by category or swizzle), and copies
  RN 0.88's handler, so check it on an RN upgrade. It handles requests from `start`
  on, also while Tugboat is dormant.
- There is no early install as on Android: the host adopts the key window that
  already exists when `Tugboat.start` runs, so frames begin at `start`.

## Android

The library takes `tugboat-android` and `tugboat-okhttp` from Maven Central.

Known gaps in 0.0.20 (Android unless noted):
- Screens: `Tugboat.trackNavigation(navigationRef)` (React Navigation, Expo Router)
  or `Tugboat.setScreen(name, instanceId?)` (a custom navigator). A `testID` is the
  view's tag and fingerprint name. A content provider installs the observation
  before the first activity, so `Tugboat.start` may run late.
- Tap identity: a tap's path uses the same role names as on iOS, never an Android class
  name: `Pressable#pay` for a view with `testID="pay"`, `Pressable#0` without one, then
  `Pressable#pay/Text#0` below it. A `testID` that looks built from data (`item-8841`, a
  UUID, an email, an all-digit value, 16+ hex digits, or longer than 64 bytes) is not used: that view
  is named by its ordinal. The path leaves the device in clear, so a `testID` must carry no
  user data. If yours can, start with `identity: { testIdInPath: false }`: no `testID` enters
  a path or becomes the tag, and every segment is `Role#<ordinal>`. Views that are not React
  Native views (a native header, a third-party native view) keep their Android names.
- Navigation: JavaScript diffs the container state into `push`, `pop`, `replace` and
  `remove` per navigator and keeps the seeds in native, which replays them at every
  session start (activation, restart); only the seed the visible chain ends on records
  a `session_start`, the others register their stacks silently. A route is named by the path of route names
  without params (`Main/Tabs/Home`), the same string in navigation facts and tap
  anchors on Android and iOS. A tab or drawer switch is a `replace` on that navigator;
  a navigator that mounts later (a lazy tab, an auth switch) is seeded silently and
  records nothing: its parent's fact already names the screen by its focused leaf. Because JavaScript owns the model, a recreated activity, a paused
  activity and a reused instance id (a rename is a `replace`) no longer lose or
  mis-name a screen.
- A `pop` or `replace` that follows a tap is attributed to it as `delayed_likely`:
  the navigation fact arrives after the native pointer-up (stateful-engine.md
  9.3 item 6).
- Reload: when the JavaScript context is recreated (a reload) and `Tugboat.start` runs
  again, the session this package started ends and a new one begins (a new session
  id; the activation, user id and traits carry over). A repeated `start` in the same
  JavaScript context (Fast Refresh, a StrictMode double effect, two call sites) is
  ignored. If the new context never calls `start`, the old session continues. A session your own native code
  started is not told apart, so brownfield apps are not supported. A `start` after
  the first screen is up (`Tugboat.start` runs from JavaScript) adopts that screen on
  Android, so a first `setScreen` and the launch correlation are not missed.
- iOS network: Expo's `fetch` is recorded by a JavaScript wrapper, with no error body, ending at the response
  headers, and not for a `fetch` reference captured before `Tugboat.start` or a direct `expo/fetch` import
  not passed through `Tugboat.wrapFetch` (see "Network" above).
- Network: a call whose URL path has percent-encoded characters (spaces,
  non-ASCII) is not recorded, unless a `networkRoutes` pattern matches it (the pattern is
  then the route, and it has no `%`).
- Android network: the package installs `OkHttpClientProvider.setOkHttpClientFactory`
  at process start and never removes it (clients are cached on first use); with
  `captureNetwork: false` it records nothing and the clients it builds equal the
  defaults, except for third-party `OkHttpClientProvider.createClient()` callers that
  pass no context (`react-native-worklets`): they get React Native's HTTP disk cache
  (10 MB, `cacheDir/http-cache`, shared with `fetch` and XHR), which they would not
  have by default. The package ships `consumer-rules.pro` (keep rules) so the client
  checks hold in minified release builds. The slot is single. A factory set before ours is wrapped. A factory
  your app (or another library) sets later, usually for certificate pinning, replaces
  ours (the package starts first): at `Tugboat.start` the package then logs a
  `TugboatRN` warning and records React Native's `fetch` and `XMLHttpRequest` through
  `NetworkingModule.setCustomClientBuilder`, as 0.0.11 did, replacing an app's own
  custom builder. `expo/fetch` is not recorded in that case, because the app's factory
  builds its client; in Expo the global `fetch` is `expo/fetch`, so only XHR and axios
  are recorded there (device-checked). Otherwise an app's own custom builder is not replaced and still applies.
- `<Tugboat.Sensitive>` is a real view on Android and iOS; on other platforms it
  renders its children only (no wrapper view, `style` ignored). See "Masks" below.
- Masks (BLE-644): React Native's own text, input and image views are masked by type; a
  React Native view with no children the SDK does not know (an SVG, a map) is masked at
  its bounds as an image; the React root view is masked whole on a React Native version
  this package is not tested on (anything but 0.81 and 0.88), so an untested version records
  blank frames until a release adds it. `Tugboat.start` and the native module log one
  warning per process in that case ("React Native X.Y is not verified for Tugboat masks;
  the app view is masked whole"). Needs `tugboat-android` 0.1.6.
- If the native module is not linked, calls warn once ("the native module is not
  linked") and `<Tugboat.Sensitive>` fails to render.

## Exploration mode (Android)

*(0.0.16, Android only: iOS ignores all three options for now.)* Context Graph's exploration walk needs a scene
inventory: the controls on screen, with surface, viewport and scroll metadata, and a settled re-sample.

- `emitSceneInventory: true` turns the inventory on. `explorationRunId` names the run on `session.start`.
- `deviceFarmOverrides: true` (default `false`) lets an automation run switch this on from the launch intent, as
  Flutter's `withDeviceFarmOverrides()` does. Set it from the build (`deviceFarmOverrides: __DEV__`, or a build
  flag), never a constant `true` in a release build: with it on, another app or `adb` that can start your
  launcher activity can force capture on (`enabled` is not limited to debuggable builds; the collector URL is). The extras are read from the launch
  activity at `Tugboat.start`, with Flutter's names and parsing (`1`, `true` or `yes`, any case):
  - `tugboat_emit_scene_inventory` and `tugboat_accept_action_context` force `enabled` and are OR-ed into the
    config. The Android host has no `acceptActionContext` option yet, so the second one only forces `enabled`.
  - `tugboat_automation_run_id` is only logged (`TUGBOAT_LAUNCH` on tag `Tugboat`). It is not `explorationRunId`.
  - `tugboat_collector_base_url` replaces `collector.baseUrl` only in a debuggable build and only with a local
    `http` host (`127.0.0.1`, `localhost` or `10.0.2.2`, no path, query or credentials).

```sh
adb reverse tcp:3000 tcp:3000
adb shell am start -n com.tugboat.rnexample/.MainActivity --ez tugboat_emit_scene_inventory true \
  --es tugboat_automation_run_id run-1 --es tugboat_collector_base_url http://127.0.0.1:3000
```

## Text inputs

No JavaScript is involved: a `TextInput` is a native text field (`ReactEditText` on Android, a
`UITextField` or `UITextView` inside `RCTTextInputComponentView` on iOS), so the native hosts record it.

- A tap on a `TextInput` is an interaction whose anchor path ends in the role token `TextInput`
  (`TextInput#email` with a `testID`), with the same anchor fields as any other control (`role`
  `textField`, `actions: ["input"]`). The fingerprint is the same on Android and iOS.
- `captureFocusChanges: true` (default `false`, as in Flutter and Kotlin) adds `focus_changed` facts:
  `text_input` when a text input takes focus; when focus leaves it, `other` if another focusable view
  takes focus (Android) or `none` if nothing does. On Android hiding the keyboard
  does not take focus away from the field, so it is not a focus change (leaving the screen is).
- Typed text is never recorded: neither a tap nor a focus fact carries it, and the captured frame masks
  every text input, a `secureTextEntry` one included, as text (the privacy model's "secure input"), with
  no `<Tugboat.Sensitive>` needed. Checked in a captured frame on Android (Nokia 5.4) and the iOS
  Simulator with the "Text input lab" screen of `example/` (`example/tools/inputcheck.py`).

## Masks

`<Tugboat.Sensitive>` masks its children in every captured frame: one mark, no
per-dimension props, no way to reveal. It changes nothing else: it is not a path
segment (whatever `testID` you give it) and never changes a target's fingerprint.

- It is a native view of its own class, so React Native's view flattening never
  removes it, and each native view below it is masked at its own bounds, so
  children that overflow it are masked too. Native reads the rectangles when the frame is
  drawn; JavaScript only says a mark exists. New Architecture (Fabric) only, which is the
  only one React Native 0.82 and later has.
- It fails closed. If JavaScript renders a mark and no native view is ever created for
  it, the React root view is masked whole until the mark goes away, and the whole frame if
  the root view cannot be found. A view that was created and is now detached (a screen
  covered by another, an inactive tab) draws nothing and is not a failure.
- On iOS a React Native `<Modal>` and a modally presented native-stack screen are
  presented by UIKit in the same window, outside the React root view. While a mark is
  missing or the React Native version is not verified, every React Native view the
  capture reaches there is masked whole too, not only the root view.
- **The mark follows the native view tree, not the React tree.** A `<Modal>` or a
  portal rendered inside `<Tugboat.Sensitive>` is not a native descendant of the mark,
  so the mark does not cover it: only the default text and image masking applies to it.
  Wrap the modal's content in its own `<Tugboat.Sensitive>`
  (`<Modal><Tugboat.Sensitive>…</Tugboat.Sensitive></Modal>`). A mark that never got a
  native view still fails closed, as above.
- **Verified versions.** The masks are verified on React Native 0.81 and 0.88 (Android and
  iOS, both); any other version masks the app view
  whole (and warns once). A minor becomes verified when the mask lab (`example/`,
  `internal/docs/lab/rn-masks/`) passes on it; then it is added to the verified lists in
  `src/maskVersion.ts`, `ReactNativeMasks.kt` and `ReactNativeMasks.swift`, and to the docs and
  the changelog. The package requires React Native 0.81 or later (`peerDependencies`); the lab
  results for 0.81 and 0.88 are in `internal/docs/lab/rn-masks/`.
- Device checks of the captured frame, Android (Nokia 5.4) and iOS (Simulator, not a
  device), are in `internal/docs/lab/rn-masks/`; `example/` has the "Mask lab" screens
  they drive (`example/tools/maskdrive.py`).

## Mask level

`Tugboat.start({ maskLevel })` (Android and iOS): `'allTextAndMedia'` (default), `'allText'` (all text and
inputs; images visible) or `'sensitiveInputsOnly'` (secure inputs only: `secureTextEntry`, email and phone
keyboards, visible password). Web views, surfaces (video, camera, maps drawn into a `SurfaceView` or
`TextureView`), `<Tugboat.Sensitive>` marks and the fail-closed rules are masked at every level. An unknown value
is `'allTextAndMedia'`, with one warning. After a reload the level of the newest `start` applies. The levels are defined in
`docs/architecture/native-capture-contracts.md` ("Levels"). The mask lab runs at all three
(`internal/docs/lab/rn-masks/`).

## Result frames

`Tugboat.start({ captureResultFrames: true })` (Android and iOS, default `false`) takes one more frame of
what a tap's network calls rendered, such as an error message, a reply or a loaded list (BLE-782). A tap's
after-frame is taken right after release, so anything that renders when a call returns is otherwise missing
until the next tap. A `fetch` or `XMLHttpRequest` that starts within 1 s after a pointer release, before the
next pointer-down, is caused by that interaction. Once the caused calls have been quiet for 300 ms, the SDK
takes one frame with trigger `result`, and each caused `network_call` carries `relatedEventId` (the
interaction) and `afterFrame` (the result frame). The next pointer-down, going to the background, or a call
finishing more than 10 s after the release records the call with `relatedEventId` only. Turning it on is a
contract change (a new frame trigger value, new `network_call` fields), so turn it on only once your collector
accepts them. The rules are the session engine's (`core/session-engine/docs/stateful-engine.md`, "Result
frames"), shared with Flutter's `captureResultFrames`.

## Frame resolution

Replay frames are JPEGs at `capturePixelRatio` pixels per logical point (dp), default `0.75`: on a
1080 x 2400 px Android phone at density 2.625 (411 x 914 dp) a frame is 309 x 686 px, and small text can be
hard to read. Raise it for sharper frames (Android and iOS, the same names and meaning as Flutter's
`TugboatReplayConfig`):

```ts
Tugboat.start({
  // ...
  capturePixelRatio: 1.5,     // 618 x 1372 px on that phone
  captureMaxWidth: 1080,      // optional: lowers the ratio so a frame is at most 1080 px wide
  captureMaxHeight: undefined,
  degradedCaptureScale: 0.8,  // default: frames shrink by this while screenshots exceed 60 ms per 5 s
});
```

- `capturePixelRatio` is never above the screen's own pixels per point (frames are not upscaled) and at most
  4. A value that is not a positive number is the default, with one warning.
- `captureMaxWidth` / `captureMaxHeight` (pixels) lower the ratio so the frame fits, before the degraded scale.
  A value under 1 or not a number means no limit, with one warning.
- `degradedCaptureScale` multiplies the ratio while screenshots exceed their time budget (60 ms per 5 s).
  A value outside (0, 1] is `0.8`, with one warning.

Mask rectangles and tap positions do not depend on these options. Larger frames cost more main-thread
capture time, memory and upload bytes (roughly with the pixel count: 1.5 is four times the pixels of 0.75),
and they reach the degraded scale sooner on slow devices. Frames waiting to upload are capped at 8 MiB (the
oldest are dropped past it), and the durable outbox at 20 MiB, so on a slow or offline network larger frames
mean fewer frames kept. A very small ratio (below about 0.1) gives frames of a few pixels; a
`degradedCaptureScale` below 0.1 acts as 0.1.

These options are read by the first `start` of the app process. A JavaScript reload keeps the frame size of
that first `start` (only `maskLevel` follows the newest one): restart the app to try another value.

Flutter has the same options with no upper bound: there a ratio above the screen's renders more pixels than
the screen has, and a value that is not positive is rejected only in debug builds.

## Errors

**Off by default. Do not set `errorTracking` until your collector accepts `error` events:** today's collector rejects a whole event batch that holds one, so the taps, screens and network calls
in that batch would be lost too.

Errors are `error` evidence events in the session's normal batch (`level`, `exceptions`, `buildId`,
`properties`; `docs/integration/collector.md`, "Errors"). JavaScript reads an error into plain parts and
native records them through the session engine, as `Tugboat.captureException` does in the Android and iOS
SDKs. Android and iOS. Without `errorTracking` in `start` (the default), `captureException` records nothing;
set it, even to `{}`, to record handled errors. Every automatic hook stays off until you turn it on.

```ts
try {
  await submitOrder();
} catch (e) {
  Tugboat.captureException(e, { step: 'payment' }); // level error, mechanism manual, handled
}

Tugboat.start({
  // ...
  errorTracking: {
    autocapture: { uncaughtExceptions: true, unhandledRejections: true }, // both default false
    messages: 'keep', // default; 'drop' sends no messages
    buildId: undefined, // default `<appId>@<version>+<buildNumber>`
  },
});
```

- `captureException(error, properties?)` records a handled error in the running session, and nothing without
  `errorTracking` or while no session runs. It never throws. An `Error` is its `name` (`TypeError`) and `message`; its `cause` chain adds an
  entry each (up to 10; a cycle stops it). A thrown value that is not an `Error` is type `Error` with the value
  as text (a plain object: `Object with keys: a, b`). `properties` follow the event parameter rules (64 keys,
  JSON-like values; a function, `undefined` or a cycle is left out).
- `autocapture.uncaughtExceptions` chains `ErrorUtils.setGlobalHandler` once per JavaScript context: an
  uncaught error is recorded (mechanism `js_global`, `handled: false`, `level: fatal` when React Native
  reports it fatal, else `error`), then the handler installed before Tugboat's runs, so a red box, a crash or
  your own handler behave exactly as before. A fatal error is recorded synchronously before that handler,
  which may end the app: it is written to disk and, with `durableOutbox` on, into the outbox under the session
  it happened in (else it is sent into the next launch's first session). It also turns on the native SDK's
  uncaught exception capture (an Android uncaught `Throwable`, an iOS `NSException`): crashes in native code
  are recorded too (mechanisms `uncaught_exception_handler` and `nsexception`). React Native's own native
  rethrow of a fatal JavaScript error (`JavascriptException`, `RCTFatalException`) is not recorded a second
  time.
- `autocapture.unhandledRejections` records an unhandled promise rejection (mechanism `unhandled_rejection`,
  `handled: false`, `level: error`) through Hermes' rejection tracker, then calls React Native's own tracker
  (the development "Uncaught (in promise)" warning; a release build has none), so nothing changes for the app.
  Hermes keeps one tracker: one another library installs before `Tugboat.start` is replaced, one installed
  after replaces Tugboat's. Hermes only: on JavaScriptCore it logs one warning and records no rejections.
- A later `start` with a hook off leaves it installed but recording nothing. A reload installs the hooks of the
  new JavaScript context once.
- `messages: 'drop'` sends no message (`value`); messages can hold user data. The stack never repeats the
  message: its header line (`TypeError: ...`) is removed. Any value other than `'keep'` or `'drop'` drops
  messages, with one warning. Messages are cut to 1024 UTF-16 units, stacks to 128 lines and 16 KiB.
- Stacks are Hermes' raw text (`stacktrace.type: raw`), for example
  `    at pay (address at index.android.bundle:1:886873)` on Android and `    at pay (main.jsbundle:58161:30)` on
  iOS (where Hermes reports the bundle's path at build time). They are not symbolicated on the device.
- `buildId` names the JavaScript bundle the stacks come from, so they can be symbolicated against its source
  map later (symbol upload is not part of this release). The default is the app release,
  `<appId>@<version>+<buildNumber>` from `app` or the native package info (`com.example.shop@2.4.0+240`): keep
  the release build's source map (`index.android.bundle.map`, `main.jsbundle.map`) under it. If the bundle can
  change without a new native build (an over-the-air update), pass that bundle's id (the update id). Errors
  native code records keep the native SDK's build id (Android `<appId>@<version>+<buildNumber>`, iOS the main
  executable's UUID).

## Building against the in-repo SDKs

For contributors changing the native SDKs together with the module. `example/`
does this.

Android: the library also looks in the git-ignored `.local-maven`. Publish the
SDKs there first (needs the NDK in `AGENTS.md`):

```sh
cd platforms/android && ./gradlew :capture-runtime:publishAllPublicationsToLocalCaptureRepository \
  :tugboat-android:publishAllPublicationsToLocalCaptureRepository \
  :tugboat-okhttp:publishAllPublicationsToLocalCaptureRepository
```

iOS: the package compiles copies of the Swift host, the engine and the capture runtime
that `scripts/vendor-ios.sh` puts in `ios/vendor/` (generated and ignored by version
control; `npm pack` runs it as `prepack`). `example/ios/Podfile` runs it before
`pod install`, so the example always builds the in-repo sources. In another checkout,
run `npm run vendor:ios` in `sdks/react-native` first. Then
`cd example/ios && pod install` and build `RnExample.xcworkspace`.

(Vendored copies rather than SwiftPM or trunk pods: CocoaPods trunk is read-only from
December 2, 2026, React Native's CocoaPods integration can only add a SwiftPM package
by URL and version, and a local path cannot be a dependency of an autolinked pod. The
engine and the image core are built as C++17 through per-file flags in the podspec,
because React Native sets C++20 on every pod and the engine's JSON types do not
compile under that.)
