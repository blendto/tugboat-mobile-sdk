# React Native install and setup

`@tugboat-ai/react-native` records sessions from a React Native app on Android
and iOS. It is a thin native module over the Tugboat Android SDK and the Swift
host: capture, masking, taps, scrolls and network evidence happen in native
code, and the shared session engine builds the events. JavaScript starts the
SDK, names screens and marks sensitive regions. Raw pixels never enter
JavaScript.

This guide gets an app from install to a verified session. The package
[README](../../sdks/react-native/README.md) is the reference for every option
and known gap.

**Versions.** npm has `0.0.11`. This guide is written for `0.0.16`, which is
not published yet. What is missing from `0.0.11` is marked *(0.0.12 or
later)*. Check what is current in the
[compatibility table](../releases/compatibility.md).

## Requirements

- React Native 0.81 or later, New Architecture (the only one from 0.82 on; on 0.81
  keep `newArchEnabled` on).
- Android: `minSdk` 24.
- iOS: 15.1 or later.
- Expo: SDK 54 or later, in a development build. Expo Go cannot load the
  package.
- A collector URL and API key ([collector.md](collector.md)).
- On React Native 0.81 with Xcode 27 / iOS 27, see "React Native 0.81 and Xcode 27" in the
  package README (`fmt` pod flag, UIScene lifecycle, `react-native-screens` version).

## 1. Install

```sh
npm install @tugboat-ai/react-native
```

- **Android** takes `com.gettugboat.sdk:tugboat-android` and `tugboat-okhttp`
  from Maven Central as dependencies of the package. Nothing else to add.
- **iOS** compiles the Swift host, the engine and the capture runtime from the
  package itself. Run `pod install`. Do not add the `Tugboat`,
  `TugboatSessionEngine` or `TugboatCaptureRuntime` pods from CocoaPods trunk:
  the same symbols would be defined twice.
- **Expo:** `npx expo install @tugboat-ai/react-native`, add the config plugin
  to `app.json`, then `npx expo prebuild`:

  ```json
  { "expo": { "plugins": ["@tugboat-ai/react-native"] } }
  ```

  The plugin edits no native files. It fails `prebuild` with a message if
  `newArchEnabled` is `false`.

## 2. Start and activate

Call `Tugboat.start` once, as early as you can (the module scope of your entry
file is fine).

```ts
import { Tugboat } from '@tugboat-ai/react-native';

Tugboat.start({
  collector: { baseUrl: '<collector URL>', apiKey: '<key>' }, // both required: no default collector URL
  app: { name: 'My app' },
  enabled: true,
});
```

- **Dormant by default.** `enabled` defaults to `false`: nothing is captured
  or sent until `Tugboat.activate(activationRequestId)`. `Tugboat.deactivate()`
  returns to dormant. `Tugboat.stop()` ends the session.
  This is the same activation contract as the other SDKs.
- Identify the person or the device with `Tugboat.setUserId(id)` and
  `Tugboat.setTraits({ ... })`. Both are evidence you choose to send: pass no
  data you would not put in a log.
- A repeated `start` in the same JavaScript context (Fast Refresh, a
  StrictMode double effect) is ignored. A reload that calls `start` again ends
  the session and begins a new one.
- Nothing here throws into your app. Where the native module is not linked,
  each call warns once and does nothing.

## 3. Name the screens

React Native draws views, not screens, so JavaScript names them.

React Navigation or Expo Router, from the navigation container ref:

```tsx
const ref = useNavigationContainerRef(); // or `createNavigationContainerRef()`
useEffect(() => Tugboat.trackNavigation(ref), [ref]);
```

A custom navigator calls `Tugboat.setScreen(name, instanceId?)` instead. Do not
use both for the same screens. A screen is named by the path of its route names
without params (`Main/Tabs/Home`), the same on Android and iOS. Without
screens, an iOS session reports no routes.

*(0.0.14)* So that a tab bar or a header has one identity on every tab, set
`screenLayout={Tugboat.screenLayout}` on every navigator, down to the
innermost. See the README, "Expo".

## 4. Masking

Screenshots are masked **before** they leave native code. React Native text,
text inputs (a `secureTextEntry` field included) and images are masked by
default (`allTextAndMedia`), with nothing to set *(0.0.14 classifies them by view
type on Android)*. To see more of the screen in replays, set `maskLevel` *(0.0.15, Android and iOS)*:

```ts
Tugboat.start({ /* ... */ maskLevel: 'allText' });
```

- `'allTextAndMedia'` (default): all text, every input, images.
- `'allText'`: all text and every input. Images stay visible.
- `'sensitiveInputsOnly'`: only secure inputs (`secureTextEntry`, email and phone
  keyboards, visible password). Other text and images stay visible.

At every level web views, video and other surfaces the SDK cannot see into,
`<Tugboat.Sensitive>` marks and the fail-closed rules below stay masked. Any other
value falls back to `'allTextAndMedia'` with a warning.

Wrap anything that must never be recorded, whatever its type, in
`<Tugboat.Sensitive>`:

```tsx
<Tugboat.Sensitive>
  <CardFields />
</Tugboat.Sensitive>
```

- It masks its view and everything below it *(0.0.14; 0.0.11 masked only the
  mark's own frame on iOS)*. It changes no identity: it is not a path segment and
  never changes a fingerprint.
- It fails closed *(0.0.14)*: a mark that no native view backs masks the whole
  React root view until it goes away.
- A `<Modal>` or a portal rendered inside it is a different native tree *(0.0.14)*:
  wrap the modal's content in its own `<Tugboat.Sensitive>`.
- Masks are verified on React Native 0.81 and 0.88 *(0.0.14)*. On another version the
  app view is masked whole, and the SDK warns once.

The privacy model is in
[native-capture-contracts.md](../architecture/native-capture-contracts.md#privacy-model).

## 5. Tag your key flows

React Native has no `tugboatTag` call. A control's identity is its **`testID`**
*(a `testID` in the tap path needs 0.0.12 or later)*:

```tsx
<Pressable testID="checkout.pay" onPress={pay}><Text>Pay</Text></Pressable>
```

Use the naming rules of [tagging.md](tagging.md). A `testID` that looks built
from data (`item-8841`, a UUID, an email, an all-digit value, 16 or more hex
digits, over 64 bytes) is ignored and the view is named by its ordinal.
`testID`s leave the device, so if yours can carry user data, start with
`identity: { testIdInPath: false }` *(0.0.12)*.

For a `FlatList`, give each row its data index so a path does not change as the
list scrolls *(0.0.14)*:

```tsx
<FlatList CellRendererComponent={Tugboat.CellRenderer} data={data} renderItem={...} />
```

## 6. Network evidence

`fetch`, `XMLHttpRequest` and libraries built on them (axios) are recorded
natively, below JavaScript: once per call, with the path and never the query or
a body (except a bounded error body). Add nothing to your requests and no
interceptor.

- Android: an OkHttp client factory installed at process start *(0.0.13; 0.0.11
  replaced the app's own builder)*. If your app
  sets its own factory (for example for certificate pinning), see the README,
  "Known gaps".
- iOS: `TugboatHTTPRequestHandler` replaces React Native's HTTP handler.
- Expo on iOS: `fetch` from `expo/fetch` is not recorded.
- `captureNetwork: false` turns it off. `networkAllowHosts` limits it to hosts.

Keep ids and tokens out of recorded paths *(0.0.14)*:

```ts
Tugboat.start({
  // ...
  networkRoutes: ['/orders/:id', '/users/:userId/addresses'],
  networkUnmatchedRoutes: 'drop', // record nothing for a path no pattern matches
  networkErrorBodyDenyUrls: ['api.example.com/auth/*'], // keep no error body for these
});
```

`GET /orders/8841?email=ada@example.com` is recorded as `GET /orders/:id`. A
bad pattern fails closed, with a warning.

## 7. Outbox and delivery

The native host sends to the collector in the background. `durableOutbox: true` (default `false`) also keeps every
request the collector has not confirmed on disk and sends it in a later
session, including after the app was killed. Bounds: 20 MB, 1000 entries,
72 hours, 8 attempts. Entries are deleted when the identity of the app config
changes (a new key, app id or collector URL), and when `start` runs with the
outbox off.

The details are in the Android and Apple SDK READMEs, "Durable outbox". React
Native exposes the switch only; there is no JavaScript call to clear pending
data.

`await Tugboat.health()` *(0.0.14)* returns `{ pending, accepted, dropped }`,
the collector sink's counters for the whole process. It sends nothing.

### Exploration runs *(0.0.16 or later, Android only)*

Context Graph's exploration walk needs a scene inventory (the controls on screen, with
surface, viewport and scroll metadata). `emitSceneInventory: true` turns it on and
`explorationRunId` names the run. iOS ignores both for now.

An automation run can also switch this on from the launch intent, with
`deviceFarmOverrides` (default `false`). Set it from the build, never `true` in a
release build:

```ts
Tugboat.start({ /* ... */ deviceFarmOverrides: __DEV__ });
```

Why: with the option on, any app or `adb` command that can start your launcher activity
can pass `--ez tugboat_emit_scene_inventory true` and force capture on. The collector URL
extra is already limited to debuggable builds and local `http` hosts; `enabled` is not.
The extras are `tugboat_emit_scene_inventory`, `tugboat_accept_action_context` (`1`,
`true` or `yes`), `tugboat_automation_run_id` (logged only) and `tugboat_collector_base_url`.
See the package README, "Exploration mode (Android)".

## 8. Verify

1. Build and run a development or release build (a release build needs an
   HTTPS collector; a development build also allows `http://localhost` with
   `adb reverse`).
2. Start with `enabled: true`, open two screens, tap a tagged control and
   scroll a list.
3. In the collector you should see a `session_start`, `route_change` events
   with your screen names, an `interaction` whose anchor path contains your
   `testID`, frames with the sensitive regions filled, and `network_call`
   events with routes and no ids.
4. `Tugboat.health()` shows `accepted` rising.

If nothing arrives, check for a `[Tugboat]` console warning (module not linked,
bad option) and the `TugboatRN` Android log tag.
