# Tugboat for Flutter

See what your app showed before and after a user interaction. Tugboat captures
masked screenshots, gestures, scrolling, and navigation alongside structural
anchors for the Flutter widgets involved. Use the same SDK to capture app
sessions or collect evidence during automated exploration.

Tugboat supports Android and iOS. It requires Flutter 3.41.0 or newer,
Dart 3.9.2 or newer, and iOS 15 or newer for iOS builds. On iOS the plugin
supports both Swift Package Manager (Flutter's default from 3.44) and
CocoaPods, and needs no pod from the CocoaPods trunk.

## Quick start

**Already using session replay?** Run one recorder per session. When
switching to Tugboat, remove the previous replay integration or disable its
replay feature before enabling Tugboat. If you keep both during a rollout,
use one feature flag to select the recorder for each session. Two active
recorders can duplicate capture work, increasing CPU and memory use and
making scrolling or animations less smooth.

From your app directory, install the [tugboat package](https://pub.dev/packages/tugboat):

```sh
flutter pub add tugboat
```

Import `package:tugboat/tugboat.dart` and add two hooks to your existing
`MaterialApp` or `CupertinoApp`:

```dart
import 'package:flutter/material.dart';
import 'package:tugboat/tugboat.dart';

// Add these settings to the app you already use.
MaterialApp(
  navigatorObservers: [TugboatReplay.navigatorObserver],
  builder: (context, child) => TugboatReplay.wrapApp(
    child: child!,
    config: const TugboatReplayConfig(enabled: true),
  ),
  home: const HomeScreen(),
);
```

Keep your existing observers and builder behavior. The wrapper installs the
capture boundary and input listeners. The observer supplies navigation events
and route context for anchors. For a Router-based app, attach the observer to
the router's Navigator. Add a separate observer from
`TugboatReplay.createNavigatorObserver()` to each nested Navigator you want to
track.

Run the app on Android or iOS, tap a control, open a second screen, and wait
for the transition to settle. In the debugger, check
`TugboatReplay.controller?.session` for `interaction` and `route_change`
events and masked frames. See `TugboatReplay.health` for
sanitized capture outcomes, screenshot budget, and sink counts. This setup
keeps a bounded session in memory. Add a collector to send evidence off the
device.

## Send sessions to a collector

After `WidgetsFlutterBinding.ensureInitialized()` and before `runApp`, load
the app and device metadata and build the config. Pass `config` to the
`wrapApp` call above.

```dart
final collector = await TugboatCollectorHost.fromPlatform(
  baseUrl: collectorBaseUrl,
  apiKey: collectorToken,
);

final config = TugboatReplayConfig(
  enabled: true,
  collector: collector,
);
```

Supply your app's collector URL and client-visible collector token through
your existing configuration. `baseUrl` is required: the SDK has no built-in
collector address. For local exploration, pass a `baseUrl` reachable from the
device (`http://10.0.2.2:3000` from the Android emulator). Delivery is best effort with
bounded in-memory queues. Pending data is lost when the process exits.
[Collector setup and wire behavior](https://github.com/blendto/tugboat-flutter/blob/main/docs/integration/collector.md)

For an end-to-end check, confirm the collector accepts `session_start`, then
look for event and frame uploads. In a debug build, use
`--dart-define=TUGBOAT_HTTP_PROOF=true` for redacted HTTP proof logs. The SDK's
`captureSessionId` identifies the emitted session. The collector can assign a
separate `collectorSessionId` when it accepts `session_start`.

## Control when capture runs

Capture is off by default. Set `enabled: true` for startup capture, or leave
it off and activate the mounted wrapper from your host's own consent or
feature-flag flow. The activation request ID correlates the host's request
with the SDK lifecycle.

```dart
TugboatReplay.activate(activationRequestId: captureRequestId);
// When capture should end:
TugboatReplay.deactivate();
```

The mounted wrapper handles these transitions without rebuilding
`MaterialApp`. Setting `TugboatReplay.disabled = true` is a process-wide kill
switch that tears down active capture. A session starts once the capture
boundary has a non-zero viewport. Pausing or hiding the app schedules a sink
flush, and detaching the app ends the session.

To associate a user with collector sessions, call
`TugboatReplay.setUserId(currentUserId)` and send a full traits snapshot with
`TugboatReplay.setTraits({'plan': 'pro'})`. Values set before activation can
be included at session start. [Collector identity and lifecycle](https://github.com/blendto/tugboat-flutter/blob/main/docs/integration/collector.md)

## Protect captured data

The default screenshot policy, `allTextAndMedia`, masks text and media
before JPEG encoding. Use `TugboatSensitive` around a widget that must always
be hidden.

```dart
TugboatSensitive(
  child: Text(accountNumber),
)
```

Verify masking and coverage in the target app, especially for custom-painted
widgets, textures, platform views, and overlays. The supported default is
Flutter `RepaintBoundary` capture. Native CPU capture is experimental and
requires app-specific coverage and privacy validation.
[Privacy pipeline](https://github.com/blendto/tugboat-flutter/blob/main/docs/privacy/pipeline.md) ·
[Experimental native CPU capture](https://github.com/blendto/tugboat-flutter/blob/main/docs/integration/native-cpu-experimental.md)

Target identity uses structural paths. Developer-authored route names, tag
IDs, subview labels, and widget names can appear in evidence, so use stable
values without personal data. The SDK also records the active app locale
as evidence. It observes `Localizations` when installed in the app builder.
If you mount it above `Localizations`, use `TugboatReplay.setLocale` to
report the app locale. [Capture and fingerprint contract](https://github.com/blendto/tugboat-flutter/blob/main/docs/design/capture-and-fingerprint.md)

## Make targets and routes easier to identify

### Start with Flutter semantics

Use Flutter’s built-in controls where they fit. An `IconButton` with a
localized `tooltip`, for example, already exposes a named button to screen
readers. With capture enabled, Tugboat’s default `tapResolutionOnly` mode
automatically uses available semantic roles, actions, and on-screen bounds
to help identify what was tapped. This works locally; emitting viewport
semantic maps is a separate opt-in.

For a custom control, use Flutter’s `Semantics` widget to describe what the
user can do. This cart control exposes one button named by `cartLabel`
(the localized “Open cart” string). Screen-reader activation and a physical
tap both call `openCart`.

```dart
Semantics(
  label: cartLabel,
  button: true,
  enabled: true,
  onTap: openCart,
  excludeSemantics: true,
  child: InkWell(
    onTap: openCart,
    child: const SizedBox.square(
      dimension: 48,
      child: Icon(Icons.shopping_cart_outlined),
    ),
  ),
)
```

For a row with an on/off setting, `SwitchListTile` makes the label and switch
one accessible control. The same callback handles a tap on the row and a
screen-reader action. Pass `null` to `onChanged` when the setting is disabled.

```dart
SwitchListTile(
  title: Text(deliveryUpdatesLabel),
  value: deliveryUpdatesEnabled,
  onChanged: canEdit ? setDeliveryUpdates : null,
)
```

If automation still needs a specific target alias, wrap the accessible
control in `TugboatTag('cart-open', child: cartButton)`. The tag adds an
explicit ID to the captured target. Keep the spoken label meaningful and
localized; viewport semantic maps omit raw labels, values, and hints.

### Name pages pushed with Navigator

You can keep using `Navigator.push` and pass data directly to the page.
Give the route a stable name in `MaterialPageRoute.settings`. An observer on
this Navigator can then record `/orders/detail` for every order, while
`orderId` stays out of the route name.

```dart
Navigator.of(context).push<void>(
  MaterialPageRoute<void>(
    settings: const RouteSettings(name: '/orders/detail'),
    builder: (_) => OrderDetailsPage(orderId: orderId),
  ),
);
```

### Name dialogs and bottom sheets at the call site

Pass `routeSettings` to the function that presents the overlay. These names
let a reader or agent distinguish the cancellation prompt from the
payment picker in `route_change` events, even when the UI is translated.

```dart
Future<bool?> confirmCancellation(BuildContext context) {
  return showDialog<bool>(
    context: context,
    routeSettings: const RouteSettings(name: '/orders/confirm-cancel'),
    builder: (_) => const CancelOrderDialog(),
  );
}

Future<String?> choosePaymentMethod(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    routeSettings: const RouteSettings(name: '/checkout/payment-method'),
    builder: (_) => const PaymentMethodSheet(),
  );
}
```

Observe the Navigator that presents the overlay. This matters in tabbed
apps: `showDialog` uses the root Navigator by default, while
`showModalBottomSheet` uses the nearest one. Give each observed nested
Navigator its own `TugboatReplay.createNavigatorObserver()`.

For a tab or wizard step that changes inside a single route, wrap its content
in `TugboatSubView(label: 'checkout-payment', child: paymentForm)` to identify
the section. To verify the wiring, open the sheet and inspect the session's
`route_change` event for `route: /checkout/payment-method` and
`routeNamed: true`.

Session JSON uses schema version `10` and structural fingerprints use
version `8`. Scope fingerprints by app build and schema version. A later
frame shows what was visible after an interaction. Use explicit event
attribution when linking it to a route change, especially for rapid modal
chains and automatic redirects. [Event and fingerprint details](https://github.com/blendto/tugboat-flutter/blob/main/docs/design/capture-and-fingerprint.md)

## Enable optional evidence

Enable capabilities individually in `TugboatReplayConfig`.

| To capture | Configure |
| --- | --- |
| Actionable controls and images for exploration | `emitSceneInventory: true` |
| A bounded viewport semantic map | `emitViewportSemanticMap: true`, `viewportSemanticMode: TugboatViewportSemanticMode.full` |
| External action context | `acceptActionContext: true` |
| Capture diagnostics as session events | `emitCaptureDiagnostics: true`. Health counters are available by default. |
| Text-field focus, system input, or tap press duration | `captureFocusChanges`, `captureSystemInput`, or `capturePressDuration` |
| Links that open the app, without query or ids | `captureDeepLinks: true`, once your collector accepts `deep_link` |
| Text fields that are cleared or cut by half or more (lengths only) | `captureTextShortening: true`, once your collector accepts `text_field_shortened` |
| Process memory readings | `captureMemorySamples: true`, `memorySampleInterval` |
| No frame timing or app start events (both are on by default) | `captureFrameTiming: false`, `captureAppStart: false` |
| Request and response body sizes on `network_call` events | `captureNetworkBytes: true`, once your collector accepts the fields |
| Scroll samples or in-motion screenshots | `captureScrollSamples` or `captureScrollScreenshots` |

Changes of connection type (Wi-Fi, cellular, none and so on) are recorded as
`connectivity_changed` events by default. Set
`captureConnectivityChanges: false` to turn them off.

Network calls that have started and not finished are recorded as one
`unfinished_requests` event when the screen changes, the app goes to the
background or the session ends. It needs `tugboat_dio`, `tugboat_http` or your
own `TugboatReplay.beginNetworkCall`. Set `captureUnfinishedRequests: false` to
turn it off.

The first session of a process also records how the app's earlier processes
ended (`app_exit`, Android 11 and later: ANR, crash, low memory and so on) and
whether the app's version changed since (`app_version_changed`). Set
`captureAppExits: false` or `captureAppVersionChanges: false` to turn them off.

Device state is recorded by default too: `thermal_state` and `low_power_mode`
at session start and on change, `battery_sample` and `storage_sample` when the
app goes to the background or returns. Turn each off with
`captureThermalState`, `captureLowPowerMode`, `captureBatterySamples` or
`captureStorageSamples: false`.

### Device Farm launch options

In a debug or profile build, `TugboatReplay.wrapApp` reads the following
launch inputs (`TugboatLaunchOptions.fromPlatform()`) before capture starts and
merges them into your config, so a Tugboat walk of your own build reports to
its local collector with no code of yours. A release build never reads them.
Either evidence flag starts capture for the launch. To merge them yourself,
for example before deciding whether to wrap at all, call
`await baseConfig.withDeviceFarmOverrides()`; merging twice is harmless.

| Android Intent extra | iOS environment | iOS launch argument |
| --- | --- | --- |
| `tugboat_emit_scene_inventory` | `TUGBOAT_EMIT_SCENE_INVENTORY` | `--tugboat-emit-scene-inventory[=value]` |
| `tugboat_accept_action_context` | `TUGBOAT_ACCEPT_ACTION_CONTEXT` | `--tugboat-accept-action-context[=value]` |
| `tugboat_collector_base_url` | `TUGBOAT_COLLECTOR_BASE_URL` | `--tugboat-collector-base-url=<url>` |
| `tugboat_automation_run_id` | `TUGBOAT_AUTOMATION_RUN_ID` | `--tugboat-automation-run-id=<id>` |

On iOS, a bare evidence flag means true and the environment takes precedence.
Collector URL overrides apply to an existing collector config in non-release
builds. They accept a local `http` endpoint (`127.0.0.1`, `localhost` or
`10.0.2.2`) or an `https` endpoint on any host, such as a tunnel to a walk's
local collector from a cloud device with no `adb reverse`; the URL has no
path, query or credentials. Anything else, plain `http` to another host
included, is ignored. `resolveTugboatCollectorBaseUrl` applies the same rule to
a build-time URL (for example `--dart-define=TUGBOAT_COLLECTOR_BASE_URL`).
Because a debug or profile build can be pointed at another collector this way,
do not ship one to users.

The run ID is non-secret correlation metadata. In a non-release build whose
config sets no `explorationRunId`, it becomes the session's `explorationRunId`,
so every collector event of the run carries it (top-level `explorationRunId`,
which the collector stores in the event payload). An ID longer than 256
characters is not used.

#### Walk pictures (Android)

With the extra `tugboat_walk_pictures=1` (debug or profile builds only), the
plugin answers a walk's
`adb shell am broadcast -a com.tugboat.WALK_PICTURE -p <package> --es requestId <id>`
with a picture of the app's own screen: the pixels under the capture boundary
one picture pixel per device pixel the app draws, lossless PNG, no masks, and
so no system bars. It
writes `<external files dir>/tugboat/walk-pictures/<id>.png` and `<id>.json`
(`width`, `height`, `source`), or `<id>.json` with `error` alone:
`other_window` when another window has focus over the app (a permission
prompt, a billing sheet, a native dialog, the notification shade; not the
keyboard), whose pixels Flutter does not draw, `platform_view` when a platform view or texture (video, maps, camera, web) is
in the tree, whose pixels Flutter does not draw, and `not_mounted` before
capture starts. Only a sender holding `android.permission.DUMP` (the adb
shell) may ask. The request ID is 1 to 64 letters, digits, `-` or `_`.

### App events and network observations

Add host events through `eventHook` and observe selected network calls
through `beginNetworkCall` or the matching version of the
[tugboat_dio adapter](https://pub.dev/packages/tugboat_dio).

```dart
final events = TugboatReplay.eventHook(
  source: 'analytics',
  parameterPolicy: TugboatParameterPolicy.allowList({'method'}),
);
events.record('LOGIN', parameters: {'method': 'email'});

final call = TugboatReplay.beginNetworkCall(
  method: 'POST',
  route: '/projects',
);
call.complete(statusCode: 422, errorResponseBody: {'code': 'invalid_project'});
```

App event parameters default to `allowAll` for bounded JSON-safe values. Use
`namesOnly` for keys only, or an allow-list or transform to select values.
Network routes must be bounded absolute paths. Prefer host-owned route
templates because dynamic path segments can expose user or tenant IDs.
Network observations can retain up to 4 KiB of JSON or text error-body
evidence for HTTP status `>= 400`. Omit `errorResponseBody` to capture only
network metadata. The Dio adapter provides URL-based controls for body
retention. Both APIs append to the active session's evidence stream. Calls
with no active session are safe no-ops, and an in-flight token cannot append
to a later session.

### Errors

> **Not ready to turn on.** The Tugboat collector does not accept the `error`
> event yet, and it rejects a whole event batch that holds an event type it
> does not know, so every tap, screen and network call in that batch would be
> lost. Leave `errorTracking` unset until the collector release that accepts
> `error` is deployed.

Error tracking is off by default. Set `errorTracking` to record errors in the
session, with the screen they happened on:

```dart
TugboatReplayConfig(
  enabled: true,
  collector: collector,
  errorTracking: const TugboatErrorTracking(
    autocapture: true, // also record uncaught Dart errors (default false)
    messages: TugboatErrorMessagePolicy.keep, // or .drop
    buildId: null, // default: the Dart AOT build id (absent in debug builds)
  ),
);

try {
  await checkout();
} catch (error, stackTrace) {
  TugboatReplay.captureException(
    error,
    stackTrace: stackTrace,
    properties: {'orderId': orderId},
  );
}
```

- `captureException` records a handled error (mechanism `manual`). It never
  throws, and records nothing without `errorTracking` or an active session.
  Without `stackTrace` it uses the error's own stack, or the stack of the
  call. Call it from the root isolate; elsewhere it is a no-op.
- `autocapture: true` wraps `FlutterError.onError` (mechanism
  `flutter_error`) and `PlatformDispatcher.instance.onError` (mechanism
  `platform_dispatcher`) when capture first mounts. Install Sentry,
  Crashlytics or your own handlers in any order: Tugboat always calls the
  handler that was set before it and returns its result, so whether an error
  counts as handled does not change. The hooks are installed once per
  process. Errors Flutter marks as silent, and errors in other isolates, are
  not recorded.
- Messages can contain user data. `keep` (the default) cuts each message to
  1024 characters; `drop` sends none. Type names and raw stacks (at most 128
  lines, 16 KiB) are always sent.
- `buildId` defaults to the Dart AOT build id (`NativeRuntime.buildId`), the
  same id a release stack prints as `build_id` and that `flutter symbolize`
  matches against `--split-debug-info` symbols. **The default is absent in
  debug (JIT) builds**, so their errors carry no `buildId`. Set
  `TugboatErrorTracking(buildId: ...)` to send your own id instead (for
  example the one you upload symbols under); null or blank keeps the
  default.
- An uncaught error is also written to disk, as a `fatal` error of the current
  session, before the earlier handler runs, and deleted when that handler
  returns. If the process dies first, the next launch with `errorTracking` set
  sends it to the collector with the session id and time it happened at.

### Record requests from an existing Dio client

If your app uses Dio, run `flutter pub add tugboat_dio`. Install the
interceptor on the client that makes your requests, after auth, retry, and
cache interceptors. This example records calls to `/orders` and keeps
metadata only. Leave those requests out of manual `beginNetworkCall`
instrumentation so each call produces one observation.

```dart
import 'package:dio/dio.dart';
import 'package:tugboat_dio/tugboat_dio.dart';

void configureNetworkEvidence(Dio dio) {
  TugboatDioInterceptor.install(
    dio,
    routeResolver: (request) => request.path == '/orders' ? '/orders' : null,
    errorBodyUrls: const [],
  );
}
```

During an active session, call `dio.get('/orders')` and look for a
`network_call` event with route `/orders`. Omitting `errorBodyUrls` allows
bounded JSON or text error bodies by default. See the
[Dio adapter guide](https://pub.dev/packages/tugboat_dio) for URL filters,
retries, and cache behavior.

## Reference

- [Dart API](https://pub.dev/documentation/tugboat/latest/tugboat/) for
  configuration defaults, session models, health, markers, and sink factories.
- [Example app](https://github.com/blendto/tugboat-flutter/tree/main/sdks/flutter/packages/tugboat/example)
  for a Flutter app with the wrapper and observer installed.
- [Capture and fingerprint architecture](https://github.com/blendto/tugboat-flutter/blob/main/docs/design/capture-and-fingerprint.md)
  for gesture classification, route attribution, semantic modes, and frame reuse.
- [Changelog](https://pub.dev/packages/tugboat/changelog) and
  [release notes and compatibility](https://github.com/blendto/tugboat-flutter/tree/main/docs/releases)
  for version-specific changes.
