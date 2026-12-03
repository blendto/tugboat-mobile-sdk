# Exploration builds for Context Graph (React Native, Android)

Part of the `tugboat-integrate-react-native` skill. Do this **only when the user
asks** for Context Graph exploration or Device Farm runs. A normal integration
does not set any of these options.

Everything here is checked against `sdks/react-native` 0.0.16 (BLE-784, PR #284),
including a device run on a real Android phone. Anything not checked is marked
**unverified**.

## 1. What it is

Context Graph's exploration walk drives the app (taps, scrolls) and needs to know
which controls are on screen. In exploration mode the Android host sends, besides
the normal session events:

- `scene_inventory` events: the controls on screen (`fingerprint`,
  `canonicalPath`, `role`, `actions`, `boundsNorm`, `tier`), with the `routeKey`,
  the `surface`, the `viewport` (size, density, insets) and the `scroll` offsets.
  Each has a `trigger`: `initial`, `route`, `tap`, `scroll` or `settled` (the
  re-sample once the screen has settled), as seen on the device run.
- Two log lines on logcat tag `Tugboat`: `TUGBOAT_LAUNCH` at launch and
  `TUGBOAT_HEALTH` about ten seconds later.

Requirements: package **0.0.16 or later**, Android only. **iOS ignores all the
options below today.** Nothing here changes masking.

## 2. The JavaScript options

| Option | Type | Default | Effect |
|---|---|---|---|
| `emitSceneInventory` | `boolean` | `false` | Send the scene inventory. |
| `explorationRunId` | `string` | none | Names one exploration run on `session.start`. Blank is dropped. |
| `deviceFarmOverrides` | `boolean` | `false` | Let the launch intent's extras (section 3) switch capture on for one run. |

Only a real boolean `true` turns a flag on: the string `'true'`, `1` and
anything else count as off. A non-string or blank `explorationRunId` is
dropped.

**Never ship `deviceFarmOverrides: true` in a release build.** With it on, any
other app or `adb` command that can start the app's launcher activity can pass
`--ez tugboat_emit_scene_inventory true` and force capture on against the
production collector. Only the collector URL extra is limited to debuggable
builds; `enabled` is not. Drive it from the build:

```ts
Tugboat.start({
  collector: { baseUrl: baseUrl!, apiKey: apiKey! },
  app: { name: 'My app' },
  enabled: true,
  deviceFarmOverrides: __DEV__, // debug builds only
});
```

An exploration build that is **not** a debug build (a release-like variant that
Context Graph drives) needs a build-time flag. Use the same config source the
app already uses for the collector values (step 5 of the skill). In Expo that is
an `EXPO_PUBLIC_*` variable, which Metro inlines at bundle time:

```ts
const exploration = process.env.EXPO_PUBLIC_TUGBOAT_EXPLORATION === '1';

Tugboat.start({
  collector: { baseUrl: baseUrl!, apiKey: apiKey! },
  app: { name: 'My app' },
  enabled: true,
  deviceFarmOverrides: __DEV__ || exploration,
  // emitSceneInventory: true,  // only for a build that should always emit it
});
```

- Set the flag only in the build that is for exploration (a separate EAS
  profile, a CI variant), never in the store build.
- A release build still ignores `tugboat_collector_base_url`: it needs a debuggable
  build (section 3). Point such a build at a real collector with its own
  `collector.baseUrl`.
- `emitSceneInventory: true` in the config makes the build always emit the
  inventory. Prefer `deviceFarmOverrides` plus the extra, so the same build can
  run both ways.

## 3. Launch intent extras

Read from the launch activity's intent **when `Tugboat.start` runs**, and only
when `deviceFarmOverrides` is `true`. Names are the same as the Flutter SDK's.

| Extra | `am start` flag | Effect | Conditions |
|---|---|---|---|
| `tugboat_emit_scene_inventory` | `--ez ... true` | Turns the scene inventory on (OR-ed into `emitSceneInventory`) and forces `enabled`. | `deviceFarmOverrides` on. |
| `tugboat_accept_action_context` | `--ez ... true` | Forces `enabled`. On React Native it does nothing else today (the Android host has no such option yet). | `deviceFarmOverrides` on. |
| `tugboat_automation_run_id` | `--es ... <id>` | Logged in `TUGBOAT_LAUNCH` as `automationRunId`. It is **not** `explorationRunId` and is never sent as one. | Non-secret correlation id only; never a token. |
| `tugboat_collector_base_url` | `--es ... http://127.0.0.1:<port>` | Replaces `collector.baseUrl`. | `deviceFarmOverrides` on **and** a debuggable build **and** a local `http` host: `127.0.0.1`, `localhost` or `10.0.2.2`, no path (a lone `/` is fine), query, fragment or credentials. Anything else is ignored. It applies even when no capture flag is set. |

Flags parse as in Flutter: `1`, `true` or `yes`, any case, after trimming;
anything else, or an absent extra, is off. `--ez` (boolean) and `--es` (string)
both work. If `start` runs before the activity is attached, nothing is read
and the app logs one warning on tag `Tugboat`:
`deviceFarmOverrides is on but there is no launch activity or intent at start`.

## 4. Commands

Find the package and activity: bare React Native, `applicationId` in
`android/app/build.gradle` and the `.MainActivity` in
`android/app/src/main/AndroidManifest.xml`. Expo: `expo.android.package` in
`app.json` / `app.config.*`; the launcher activity is `.MainActivity` in the
generated manifest (check `android/app/src/main/AndroidManifest.xml` after
`npx expo prebuild`). To confirm on a device:

```sh
adb shell cmd package resolve-activity --brief -c android.intent.category.LAUNCHER <package>
```

Local collector and launch (`<port>` is a free port; the collector is the repo's
`tool/dev/capture-collector/capture_collector.py --port <port> --out <dir>`, or
any server that answers `/v1/sessions` and `/v1/events/batch` with `202`):

```sh
adb reverse tcp:<port> tcp:<port>
adb shell am force-stop <package>
adb logcat -c
adb shell am start -n <package>/.MainActivity \
  --ez tugboat_emit_scene_inventory true \
  --es tugboat_automation_run_id run-1 \
  --es tugboat_collector_base_url http://127.0.0.1:<port>
```

- **Force-stop first.** The extras are read at `start`, and a running app keeps
  its old intent.
- A debug build also needs Metro, normally on 8081 (`adb reverse tcp:8081
  tcp:8081`), or set the dev server host in the app's dev menu. Check
  `adb reverse --list` first and do not touch entries that are not yours.
- **Expo with `expo-dev-client`: unverified.** The README says the package was
  checked on Android with `expo-dev-client`, but the extras flow through a
  dev-client launcher was not tested. If the dev-client launcher screen appears
  instead of the app, `start` has not run yet; use a development build without
  `expo-dev-client`, or a release-like variant with the exploration flag (section
  2), and say so in the report. In Expo the `am start` command is the same.
- Without `deviceFarmOverrides` the extras are not read at all (device-checked:
  0 inventories).

## 5. Android setup the app needs

Capture works as usual: the package brings `tugboat-android` from Maven Central
and needs nothing else for this mode.

A local collector is plain `http`. A debug build from the standard React Native
or Expo template allows cleartext HTTP, so `http://localhost:<port>` and
`http://127.0.0.1:<port>` work (README, "Android"). **If the app has its own
network security config**, allow the host you use. The example app only
allowed `localhost` and `10.0.2.2`, and a `http://127.0.0.1:<port>` override then
failed silently (`TugboatHttp: lifecycle /v1/sessions failed: IOException`).
Debug-only change, `android/app/src/debug/res/xml/network_security_config.xml`:

```xml
<network-security-config>
    <domain-config cleartextTrafficPermitted="true">
        <domain includeSubdomains="false">localhost</domain>
        <domain includeSubdomains="false">127.0.0.1</domain>
        <domain includeSubdomains="false">10.0.2.2</domain>
    </domain-config>
</network-security-config>
```

(`android:networkSecurityConfig="@xml/network_security_config"` on the
`<application>` in the main manifest; a file with the same name under `src/debug`
overrides the main one in debug builds.) Release builds should keep HTTPS only.

For Expo, `android/` is generated, so a hand edit is lost on
`expo prebuild --clean`. The repo's Expo plugin edits no native files and the
docs do not cover this. **Unverified:** only when the app has its own network
security config, add the XML above from a local config plugin (`withDangerousMod`
writing the file under `android/app/src/debug/res/xml/` at prebuild, the same
pattern the README uses for its Podfile plugin).

## 6. Verify

```sh
adb logcat -v time Tugboat:I *:S
```

Right after the launch, real output from the device check:

```
12-03 12:39:45.713 I/Tugboat (29967): TUGBOAT_LAUNCH {"captureRequested":true,"emitSceneInventory":true,"acceptActionContext":false,"automationRunId":"test-784","captureSessionId":"session-31f51595-ba94-4864-a373-48a99b0b2488"}
12-03 12:39:55.716 I/Tugboat (29967): TUGBOAT_HEALTH {"lifecycle":"active","captureSessionId":"session-31f51595-ba94-4864-a373-48a99b0b2488"}
```

`captureSessionId` is the session the collector sees. `lifecycle` should be
`active`.

At the collector, `requests.jsonl` lines of `POST /v1/events/batch` hold
`events`. Check:

- `eventType: "scene_inventory"` events exist. The device run on the example app
  (taps and one scroll) sent 6: `initial` 1, `route` 2, `settled` 1, `tap` 1,
  `scroll` 1. A `settled` one means the re-sample ran.
- Each has `payload.routeKey`, `payload.surface` (`{"kind":"page","widgetClass":"MainActivity"}`),
  `payload.viewport` (`widthPx`, `heightPx`, `devicePixelRatio`, `insets`,
  `keyboardInset`, `referenceFrame`), `payload.scroll` (`offsetPx`,
  `maxExtentPx`, `axis`) when a scroll view is on screen, and
  `payload.elements`.
- **Tap-to-inventory join.** For each `interaction` event take `routeKey` and
  `targetFingerprint`; there should be an earlier `scene_inventory` with the same
  `payload.routeKey` and an element with `fingerprint` equal to it.
- **`testID`s matter.** A control with a static `testID` has a stable path
  (`Pressable#product-add-canvas-weekender`) and a stable fingerprint. Untagged views
  are named by ordinal (`Pressable#0`), which shifts with the layout, so their
  inventory entries are weaker.

Also confirm the negatives once: launch with the same extras in a build with
`deviceFarmOverrides` off (or without any extras) and see **no** `scene_inventory`.

## 7. Known gaps today

- **iOS** ignores all the options.
- **Tab bar taps and scrolls do not join an inventory** (BLE-787). On the device
  run only 5 of 8 taps and scrolls matched: the bottom tab bar is recorded under
  the navigator's `routeKey` (`Tabs`) while inventories use the focused leaf
  (`Tabs/Catalog`) and do not list the tab bar; a scroll has no `routeKey` and its
  scroll view is not an inventory element.
- **The host logs `TUGBOAT_LAUNCH` / `TUGBOAT_HEALTH` from the extras even when
  `deviceFarmOverrides` is off**, with `captureRequested:true`. Use
  `scene_inventory` events, not those lines, as the signal that exploration ran.
- No pre-tap evidence and no `fingerprintSource` on Android view taps.
- No `codeChain` yet (BLE-765).
- `tugboat_accept_action_context` only forces `enabled` on React Native.
- Context Graph's walk still has to read logcat tag `Tugboat:I` (BLE-785); it
  filtered `flutter:I` only.

## 8. Done when

- The package is 0.0.16 or later, and the user asked for exploration builds.
- `deviceFarmOverrides` is `__DEV__` or a build-time flag that is off in the
  store build, and is never a constant `true` in release code.
- The app builds and runs normally with the options unset.
- A launch with the extras shows `TUGBOAT_LAUNCH` and `TUGBOAT_HEALTH` on tag
  `Tugboat`, and the collector receives `scene_inventory` events (including a
  `settled` one) with `surface`, `viewport` and `scroll`.
- A tap's `(routeKey, targetFingerprint)` was checked against the preceding
  inventory, and the misses are listed in the report (tab bar, scroll).
- A launch without `deviceFarmOverrides` (or without extras) produces no
  `scene_inventory`.
- Metro, local collectors and your `adb reverse` entries are stopped; unverified
  items (Expo dev client, Expo config plugin) are listed in the report.
