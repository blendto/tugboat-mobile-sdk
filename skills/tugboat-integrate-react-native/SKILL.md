---
name: tugboat-integrate-react-native
description: Integrate the Tugboat capture SDK (@tugboat-ai/react-native) into a bare React Native or Expo app. Covers installing it, the Expo config plugin, the new-architecture and version requirements, the Xcode 27 build notes, starting it behind environment variables, tracking navigation (React Navigation and expo-router), screenLayout, testIDs for taps, and marking sensitive regions. Also covers exploration builds for Context Graph on Android (scene inventory, Device Farm launch extras; see exploration.md), only when asked. Use when adding Tugboat to a React Native or Expo app.
---

# Integrate Tugboat into a React Native app

Tugboat records masked screenshots, taps, scrolls, navigation and network calls
so a reader can see what the app showed before and after each interaction.
Capture, masking and events happen in native code; JavaScript starts the SDK,
names screens and marks sensitive regions. The integration is done when every
screen has a stable name, every control that matters has a `testID`, anything
that must never be recorded is wrapped in `Tugboat.Sensitive`, and the app
behaves exactly as before for its users, including when Tugboat is not
configured.

Work in the app's own conventions: read its `AGENTS.md` / `CLAUDE.md`, and run
its lints, type checks and tests. **Minor refactors** are allowed when they
create a **seam**: one place that covers many call sites, such as a `testID`
prop on the app's shared Button component. Larger restructuring goes in the
report as a proposal.

The package README (`sdks/react-native/README.md`, linked under Reference) is
the authority for every option. Do not install anything beyond the package
itself and what the steps below name.

## 1. Inventory

Read before editing. Record each item with `file:line`, or "none":

- **Flavour**: bare React Native (`ios/` and `android/` checked in) or Expo
  (`app.json` / `app.config.*`, `expo` in `package.json`), and whether Expo
  uses prebuild (generated `ios/` and `android/`, usually git-ignored).
- **Versions**: `react-native` and `expo` in `package.json`, and whether the
  New Architecture is on (`newArchEnabled` in `app.json`,
  `gradle.properties`, or `RCT_NEW_ARCH_ENABLED` in the Podfile). Expo Go
  users: the app must run in a development build.
- **Navigation**: React Navigation (which navigators: root stack, each tab
  navigator, each stack inside a tab), expo-router (`app/_layout.tsx` and
  every nested `_layout.tsx`), or a custom navigator.
- **Existing `screenLayout`** or `screenOptions` on any navigator.
- **Shared controls**: the app's own Button, Row, Chip, ListItem and similar
  components, and whether each forwards a `testID`. Existing `testID`s, and
  whether any are built from data (`item-8841`, a UUID, an email).
- **Lists**: every `FlatList`, `SectionList` and `VirtualizedList`; any
  `FlashList` (not covered yet).
- **Sensitive content**: card, one-time-code, password, address, chat, journal
  and note screens, and anything else that must never appear in a screenshot.
  Modals and portals among them.
- **HTTP**: `fetch`, axios or other clients; whether paths carry IDs, emails
  or tokens; on Android, any custom `OkHttpClientFactory` (certificate
  pinning); on Expo, any `expo/fetch` imports.
- **Incumbent recorder**: any other session replay or Tugboat native pod in
  `package.json`, `Podfile` or `build.gradle`. Do not run two recorders in one
  session, and never add the `Tugboat`, `TugboatSessionEngine` or
  `TugboatCaptureRuntime` pods from CocoaPods trunk next to this package.
- **Config source**: how the app reads environment values (`EXPO_PUBLIC_*`,
  `react-native-config`, a config module), and where the collector URL and
  key could come from.
- **Startup**: the entry file (`index.js`, `app/_layout.tsx`) and what runs
  before the first screen.

Done when every bullet has an answer.

## 2. Check the requirements

- React Native **0.81 or later**, or Expo **SDK 54 or later**. Below that, stop
  and report: do not upgrade the app's React Native for this.
- The **New Architecture is required**. On 0.81 keep `newArchEnabled` on; it
  is the only architecture from 0.82, and always on from Expo SDK 55. On the
  legacy architecture `Tugboat.start` logs one error and nothing is captured.
- Android `minSdk` 24 or later; iOS 15.1 or later.
- Android and iOS only. Other platforms (web, `react-native-web`) get no
  capture; importing the package does not throw there.
- Expo needs a development build (`expo prebuild`, `expo run:android`,
  `expo run:ios` or EAS Build). **Expo Go cannot load the package.**
- **Package version 0.0.14 or later** (0.0.15 for `maskLevel`, 0.0.16 for the exploration options). This skill describes 0.0.16. npm may
  still serve `0.0.11` (check `npm view @tugboat-ai/react-native version` and the
  [compatibility table](https://github.com/blendto/tugboat-flutter/blob/main/docs/releases/compatibility.md)):
  it needs React Native 0.88 / Expo SDK 58 and lacks `screenLayout`,
  `CellRenderer`, `health()`, `networkRoutes`, native masks and the legacy
  architecture check. If only 0.0.11 is available and the app is below those
  versions, stop and report; do not install a tarball or git ref unless the
  developer gives one.
- A collector URL and API key
  ([collector setup](https://github.com/blendto/tugboat-flutter/blob/main/docs/integration/collector.md)).
  If the app has none, ask the developer; if none comes, wire everything with
  capture off and put the missing key first in the report.

Done when each requirement is met or reported.

## 3. Install

Bare React Native:

```sh
npm install @tugboat-ai/react-native
cd ios && pod install
```

Expo:

```sh
npx expo install @tugboat-ai/react-native
```

Then add the config plugin to `app.json` (or `app.config.*`) and prebuild:

```json
{ "expo": { "plugins": ["@tugboat-ai/react-native"] } }
```

The plugin edits no native files; it only fails `prebuild` with a message if
`newArchEnabled` is `false`.

- Use the package manager the app already uses (npm, yarn, pnpm, bun).
- `npm install` may fail on a peer-dependency conflict that has nothing to do
  with Tugboat. Only then use `--legacy-peer-deps`, and report it. Never use
  it to get past a conflict Tugboat causes.
- Android pulls `tugboat-android` and `tugboat-okhttp` from Maven Central as
  dependencies of the package; add nothing. iOS compiles the Swift host, the
  engine and the capture runtime from the package: `pod install` is all it
  needs.

Done when the install succeeds, `package-lock.json` (or the app's lockfile)
resolves `@tugboat-ai/react-native`, and `pod install` in `ios/` succeeds on a
Mac.

## 4. Xcode 27 and iOS 27 notes

Apply these only when the app builds on Xcode 27 or runs on iOS 27, and only
the ones that apply. A stock app without Tugboat fails the same way, so they
are app fixes, not Tugboat changes. Report each one you make.

- **Bare 0.81, `fmt` pod fails** (`call to consteval function ... is not a
  constant expression`): build `fmt` as C++17. In the `Podfile`'s existing
  `post_install`, keep the existing `react_native_post_install(...)` call and
  add:

  ```ruby
  installer.pods_project.targets.each do |target|
    next unless target.name == 'fmt'
    target.build_configurations.each do |c|
      c.build_settings['CLANG_CXX_LANGUAGE_STANDARD'] = 'c++17'
    end
  end
  ```

  Expo SDK 54 builds React Native from precompiled binaries, so it does not
  need this unless `ios.buildReactNativeFromSource` is `true`.
- **Pods declare iOS 9.0** (`SDWebImage` and others; Xcode 27 rejects
  anything below 15.0): raise each pod's deployment target in the `post_install`
  after `react_native_post_install(...)`:

  ```ruby
  installer.pods_project.targets.each do |target|
    target.build_configurations.each do |c|
      c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'] = '15.1' if c.build_settings['IPHONEOS_DEPLOYMENT_TARGET'].to_f < 15.0
    end
  end
  ```

  In **Expo** the `Podfile` is generated, so a hand edit is lost on
  `npx expo prebuild --clean`, and `expo-build-properties`
  `ios.deploymentTarget` does not reach each pod. Add a small local config
  plugin that patches the `Podfile` at prebuild (`plugins/pods-ios-target.js`,
  listed in `plugins` after `@tugboat-ai/react-native`). The full plugin
  (a `withDangerousMod` that inserts the block above after the
  `react_native_post_install(...)` call and is idempotent) is in the README
  under "React Native 0.81 and Xcode 27"; copy it from there.
- **iOS 27 crash at launch** (`EXC_BREAKPOINT` in
  `UIApplicationEvaluateRuntimeIssueForNoSceneLifecycleAdoption`) on any app
  from a 0.81 or Expo 54 template: adopt the UIScene lifecycle, that is a
  `UIApplicationSceneManifest` in `Info.plist` and a `SceneDelegate` that
  creates the window. Expo 54 needs this too (in an Expo app, through a config
  plugin, since `ios/` is generated).
- **`react-native-screens`**: 4.30.x fails codegen on React Native 0.81; use
  4.16.x there. Pin it with the smallest change and report the pin.

Done when the iOS app builds on the Xcode the team uses, or the fixes that
apply are listed in the report.

## 5. Start Tugboat behind environment variables

Call `Tugboat.start` once, as early as possible: the module scope of the entry
file (`index.js`, or `app/_layout.tsx` in expo-router). Put it in one module
(`src/tugboat.ts`) so the rest of the app imports from one place.

Import that module for its side effect first thing in the entry file
(`import './src/tugboat';` at the top of `index.js`, or of `app/_layout.tsx`
in expo-router), before the navigation and screen imports; a module nothing
imports never runs, and nothing is captured.

Gate it on the collector values, so the app behaves exactly as before when
they are not set:

```ts
import { Tugboat } from '@tugboat-ai/react-native';

// Optional: unset is Tugboat's collector, https://collector.gettugboat.com.
const baseUrl = process.env.EXPO_PUBLIC_TUGBOAT_URL || undefined; // or the app's config module
const apiKey = process.env.EXPO_PUBLIC_TUGBOAT_KEY;

export const tugboatRecording = Boolean(apiKey);

if (tugboatRecording) {
  Tugboat.start({
    collector: { baseUrl, apiKey: apiKey! },
    app: { name: 'My app' },
    enabled: true,
  });
}
```

- Use the app's own config mechanism. In Expo, only `EXPO_PUBLIC_*` values
  reach JavaScript, and Metro inlines them at bundle time (restart Metro after
  changing them). In bare React Native use what the app already has; do not
  add a config library for this.
- Keep one value (`tugboatRecording`) and guard every other Tugboat call that
  has a side effect with it. `Tugboat.Sensitive`, `Tugboat.screenLayout` and
  `Tugboat.CellRenderer` are safe without `start`.
- `enabled` defaults to `false`: nothing is captured or sent until
  `Tugboat.activate(activationRequestId)`. Use `enabled: true` for always on.
  If the app gates recording on consent, a flag or sampling, start with
  `enabled: false` and call `Tugboat.activate(id)` / `Tugboat.deactivate()`
  from that gate. `Tugboat.stop()` ends the session.
- A repeated `start` in the same JavaScript context (Fast Refresh, a
  StrictMode double effect) is ignored; a reload that calls it again ends the
  session and begins a new one.
- Nothing in the API throws into the app. If the native module is not linked,
  each call warns once and does nothing.
- A development build allows cleartext HTTP, so a local collector at
  `http://localhost:<port>` works with `adb reverse`. A release build needs
  HTTPS.
- Identity: on sign-in call `Tugboat.setUserId(id)`; on sign-out
  `Tugboat.setUserId(null)` and `Tugboat.setTraits({})`. Traits are evidence
  you choose to send: pass nothing you would not put in a log.
- Masking: the default is `allTextAndMedia`: text, text inputs
  (`secureTextEntry` included) and images are masked. Do not set `maskLevel`
  unless the user asks to see more of the screen. From 0.0.15, `maskLevel:
  'allText'` leaves images visible and `'sensitiveInputsOnly'` masks only
  secure inputs (password, email, phone); web views, video and other surfaces
  the SDK cannot see into, and `<Tugboat.Sensitive>`, stay masked at every
  level, and an unknown value is the default. Never choose a narrower level on
  your own: it records more of what the user's customers see.
- Exploration options (0.0.16 or later, Android only; iOS ignores them): `emitSceneInventory`,
  `explorationRunId` and `deviceFarmOverrides`. Do not set them unless the user asks for
  Context Graph exploration runs. If they do, follow section 10 and `exploration.md`:
  `deviceFarmOverrides: __DEV__` (or a build flag), never a constant `true` in a release
  build: with it on, another app or `adb` can force capture on through launch extras.

Done when the app builds and runs with the variables unset (no capture, no
Tugboat warnings) and with them set.

## 6. Track navigation

React Native draws views, not screens, so JavaScript names them. A screen is
named by the path of its route names without params (`Main/Tabs/Home`), the
same on Android and iOS. Without this, an iOS session reports no routes.

- **React Navigation**: pass the container ref once.

  ```tsx
  const navigationRef = createNavigationContainerRef();
  Tugboat.trackNavigation(navigationRef); // module scope, or in a useEffect
  <NavigationContainer ref={navigationRef}>…</NavigationContainer>
  ```

  Inside a component, `const ref = useNavigationContainerRef();` and
  `useEffect(() => Tugboat.trackNavigation(ref), [ref]);` (it returns the
  function that stops tracking).
- **expo-router**: in `app/_layout.tsx`, the root layout:

  ```tsx
  import { Stack, useNavigationContainerRef } from 'expo-router';
  import { useEffect } from 'react';
  import { Tugboat } from '@tugboat-ai/react-native';

  export default function RootLayout() {
    const ref = useNavigationContainerRef();
    useEffect(() => Tugboat.trackNavigation(ref), [ref]);
    return <Stack screenLayout={Tugboat.screenLayout} />;
  }
  ```

  Screens are named by route file name (`index`, `detail/[id]`).
- **Custom navigator**: `Tugboat.setScreen(name, instanceId?)` on each change.
  Never combine it with `trackNavigation` for the same screens.
- Route names are templates. Check that no route name carries an ID, email or
  translated text; rename the route, not the param.

### screenLayout

A tab bar or a JS header sits outside the focused screen. So that it has one
fingerprint on every tab, pass `Tugboat.screenLayout` as the `screenLayout`
option of **every navigator, down to the innermost**: the root stack, each tab
navigator, each stack inside a tab. In expo-router, set it on every `<Stack>`
and `<Tabs>`, in every nested `_layout.tsx`.

```tsx
<Stack.Navigator screenLayout={Tugboat.screenLayout}>…</Stack.Navigator>
<Tab.Navigator screenLayout={Tugboat.screenLayout}>…</Tab.Navigator>
```

Set only on the outer navigator, the controls inside a tab are rooted at the
outer route (`Tabs`, not `Tabs/Home`), and two controls with the same path on
different tabs share a fingerprint. If a navigator already sets
`screenLayout`, compose, so the existing wrapper stays:

```tsx
screenLayout: (p) => Tugboat.screenLayout({ ...p, children: yours(p) })
```

The wrapper is a plain `View` with `flex: 1`: check a `formSheet` that fits
its contents and a transparent modal after adding it.

Done when every navigator from the inventory has `screenLayout` and
navigation is tracked once.

## 7. testIDs are the tap seam

React Native has no tag call. A control's identity in a tap path is its
**`testID`**: `Pressable#pay` for `testID="pay"`. Without one, a control is
named by its ordinal (`Pressable#0`), which shifts when the layout changes. On
iOS only a view with a `testID` is a tap target at all; a `Pressable` without
one resolves to its nearest named ancestor.

- **Seam first**: give the app's shared Button, Row, Chip and similar
  components a `testID` prop and forward it to the `Pressable` or `View` they
  render. One edit covers every call site; then name the call sites in the key
  flows (sign-up, log-in, onboarding, purchase, each tab's primary action).
- **Tab buttons**: give each tab a `testID` with `tabBarButtonTestID` in the
  screen's options (React Navigation bottom tabs; expo-router `<Tabs.Screen
  options={{ tabBarButtonTestID: 'tab-home' }}>`).
- **Names are stable and static**: `checkout.pay`, `catalog-view-cart`. A
  `testID` that looks built from data (`item-8841`, a UUID, an email, an
  all-digit value, 16 or more hex digits, over 64 bytes) is ignored and the
  view falls back to its ordinal. Never build a `testID` from user content or
  a row ID.
- `testID`s leave the device in clear. If the app's `testID`s can carry user
  data, start with `identity: { testIdInPath: false }`: no `testID` enters a
  path, and every segment is `Role#<ordinal>`.
- A `testID` on `Text`, on a `TextInput` or on a scroll view is not used as a
  tap tag on iOS; a `TextInput` and a scroll view are still named in paths.
- **Lists**: give every row its data index so a row's path does not change as
  the list scrolls. Opt in once per list, with the cell renderer:

  ```tsx
  <FlatList CellRendererComponent={Tugboat.CellRenderer} data={data} renderItem={…} />
  ```

  It works for `FlatList` and `VirtualizedList`; `SectionList` should work but
  is untested. Do **not** use `CellRenderer` or `Tugboat.ListItem` with
  `FlashList` or other recycling lists: a recycled row would keep an index
  that is no longer its own. Report those lists.

Done when the shared controls forward `testID`, every tab and key-flow control
has a static one, and lists are hinted or listed in the report.

## 8. Mark sensitive regions

Text, text inputs and images are masked by default. Wrap anything else that
must never be recorded, whatever its type, in `Tugboat.Sensitive`:

```tsx
<Tugboat.Sensitive>
  <CardFields />
</Tugboat.Sensitive>
```

- It masks its view and everything below it, changes no identity (it is not a
  path segment), and fails closed: a mark no native view backs masks the whole
  React root view until it goes away.
- A `<Modal>` or portal rendered inside it is a different native tree and is
  **not** covered: wrap the modal's own content in its own
  `<Tugboat.Sensitive>`.
- Wrap payment fields, one-time-code inputs, ID or document images and screens
  excluded from the previous recorder. List free-text screens (chat, journal,
  notes) for the developer to decide.
- On other platforms it renders its children only, so it is safe to leave in
  shared code.
- Masks are verified on React Native 0.81 and 0.88. On another version the app
  view is masked whole and the SDK warns once (`React Native X.Y is not
  verified for Tugboat masks`): recordings are blank until a release adds it.

Done when every sensitive region from the inventory is wrapped or listed in
the report.

## 9. Network

`fetch`, `XMLHttpRequest` and libraries built on them (axios) are recorded
natively, below JavaScript, once per call: path only, never the query or a
body (except a bounded error body). Add no interceptor and no request header.

- Default route is the URL path, so an ID, email or token in a path is
  recorded as it is. If paths can carry them, set patterns, and prefer
  dropping unmatched paths:

  ```ts
  Tugboat.start({
    // …
    networkRoutes: ['/orders/:id', '/users/:userId/addresses'],
    networkUnmatchedRoutes: 'drop',
    networkErrorBodyDenyUrls: ['api.example.com/auth/*'],
  });
  ```

  Check every pattern against the API client's real paths: a well-formed
  pattern that matches nothing records the raw path. `'drop'` with no
  `networkRoutes` records no calls.
- Error bodies are kept by default for failed calls. Deny them for endpoints
  whose errors carry personal data.
- On Expo, iOS does not record `fetch` from `expo/fetch` (BLE-745); report it
  if the app uses it. On Android, a custom `OkHttpClientFactory` (pinning)
  that is set after the package's replaces its factory: the package warns and
  falls back, and `expo/fetch` is then not recorded. Report both.
- `captureNetwork: false` turns it off; `networkAllowHosts` limits it to hosts.

Done when route patterns cover the app's API paths, or the report says why
the default is acceptable.

## 10. Exploration builds (Context Graph, Android)

Skip this section unless the user asks for Context Graph exploration or Device
Farm runs. Nothing in a normal integration sets these options.

- Needs package 0.0.16 or later. Android only: iOS ignores the options.
- Add `deviceFarmOverrides: __DEV__` (or a build-time flag that is off in the
  store build) to the `Tugboat.start` call. Never a constant `true` in release
  code. `emitSceneInventory` and `explorationRunId` are the other two options.
- The launch extras, the `adb` commands, the debug cleartext setting for a local
  collector, how to verify and the known gaps are in
  [exploration.md](exploration.md). Read it in full before editing.

Done when the checklist at the end of `exploration.md` is met, or the report
says why it was not (no device, Expo dev client unverified).

## 11. Verify

1. Run the app's type check, lint and tests. They must pass with the variables
   unset (capture off).
2. Build and run a development or release build on an Android or iOS device
   or simulator, with the variables set. No app build is possible in some
   environments: then say so and report the strongest check that ran.
3. Open two screens, switch tabs, tap a `testID`-tagged control and scroll a
   list. In the collector, or the session viewer, confirm:
   - a `session_start`, and `route_change` events with the expected route
     names (`Main/Tabs/Home`, no IDs);
   - an `interaction` whose anchor path contains your `testID`
     (`Pressable#checkout.pay`), and the same tab-bar fingerprint on every tab;
   - frames with text, images and every `Tugboat.Sensitive` region filled;
   - `network_call` events with routes and no IDs.
4. `await Tugboat.health()` returns `{ pending, accepted, dropped }`; `accepted`
   rises as events leave the device. It sends nothing itself.
5. If nothing arrives, look for a `[Tugboat]` console warning (module not
   linked, legacy architecture, bad option) and the `TugboatRN` Android log
   tag. After a native change, rebuild: Fast Refresh does not reload native
   code.
6. Remove temporary logs.

## 12. Report

Reply with:

- **Inventory**: the step 1 list with `file:line`.
- **Changed files**, one line each on why.
- **Decisions and defaults**: activation (`enabled`, any gate), config source
  for the collector values, `identity.testIdInPath`, network route patterns
  and error-body rules.
- **For the developer**: a missing collector URL or key, versions below the
  minimum, Xcode 27 fixes made, `react-native-screens` pin, `--legacy-peer-deps`
  if used, platforms not captured, lists left unhinted (`FlashList`), controls
  without a `testID`, free-text screens left unmasked, `expo/fetch` on iOS and
  custom OkHttp factories, any incumbent recorder left in place, and any
  refactor proposed but not made.
- **Exploration** (only if asked): how `deviceFarmOverrides` is gated, the
  commands used, what the collector received, and the known gaps and
  unverified items from `exploration.md`.
- **Verification**: what ran and what it showed.

## Reference

- [Package README](https://github.com/blendto/tugboat-flutter/blob/main/sdks/react-native/README.md)
- [Install and setup guide](https://github.com/blendto/tugboat-flutter/blob/main/docs/integration/react-native.md)
- [Compatibility table](https://github.com/blendto/tugboat-flutter/blob/main/docs/releases/compatibility.md)
- [Collector setup](https://github.com/blendto/tugboat-flutter/blob/main/docs/integration/collector.md)
- [Privacy model](https://github.com/blendto/tugboat-flutter/blob/main/docs/architecture/native-capture-contracts.md#privacy-model)
