# Collector integration

This page documents the transport behavior implemented by the Flutter SDK.
Server-side storage, enrichment, and Atlas behavior are outside this repository
and must be verified against the service that receives these requests.

The SDK's built-in destination is the standalone HTTP collector. Exploration
runs use the same collector: point `collector.baseUrl` at a local HTTP
collector.

Evidence remains authoritative in the controller's bounded, in-memory session.
Transport failures are isolated from the host app.
Session and event IDs are opaque. The current SDK sends `session-<UUIDv4>`
and `event-<UUIDv4>`. Frame uploads carry a UTC `frameMetadata.triggeredAt`
calculated from the session start and frame offset, so collectors can recover
capture time even when an upload arrives late.

## Required app integration

Install the wrapper and navigator observer. Capture is disabled by default.
Set `enabled: true` for startup capture, or call `TugboatReplay.activate` later:

```dart
MaterialApp(
  navigatorObservers: [TugboatReplay.navigatorObserver],
  builder: (context, child) => TugboatReplay.wrapApp(
    child: child!,
    config: config,
  ),
);
```

The default configuration masks all text and media. Optional inventory,
semantic-map, diagnostic, and action-context evidence stays off until the host
enables each matching capability.

Without the observer, pointer and scroll evidence still works but route-change
events and route-backed anchors are incomplete. Without the wrapper no capture
controller or transport is installed.

Screenshot JPEG frames are schema-v10 `frame` records regardless of
`TugboatScreenshotCaptureBackend`. Switching to `nativeCpuExperimental` does
not change collector URLs, event names, or the frame transport schema. Keep
the default `flutterRepaintBoundary` backend for production collector cohorts.

## Local exploration runs

An interactive local run uses the HTTP collector with a local `baseUrl`. Turn
on the exploration evidence you need:

```dart
final config = TugboatReplayConfig(
  enabled: true,
  emitSceneInventory: true,
  emitViewportSemanticMap: true,
  acceptActionContext: true,
  explorationRunId: 'optional-run-id',
  collector: localCollectorConfig,
);
```

The same switches are available at launch through the Android Intent extras
and iOS launch inputs listed in the package README. For an Android emulator the
host-side runner must make the local collector reachable (`10.0.2.2` from the
emulator, or `adb reverse`). A cloud device with no `adb reverse` can reach it
through an `https` tunnel: Flutter debug and profile builds accept an `https`
collector URL on any host from the launch input or a build-time URL, and a
launch's automation run id becomes `explorationRunId` on every event when the
config sets none. Release builds ignore both. Connection setup is not
performed by the Flutter package.

The optional `locale` object on session metadata contains `language`, optional
`country` and `script`, and a BCP 47 `tag`. Every SDK event carries the current
locale when known. A `locale_changed` evidence event contains `previousLocale`
when known and the new `locale` in its payload.

Action windows and capture pause are in-process controller calls
(`setActionContext`, `clearActionContext`, `setCapturePaused`). The SDK does
not receive control messages over the network.

The external exploration runner may record its own before/after screenshots,
but that behavior is not implemented or guaranteed by this Flutter package.

## HTTP collector

For the lowest-friction host metadata setup:

```dart
final collector = await TugboatCollectorHost.fromPlatform(
  baseUrl: collectorBaseUrl, // required: the app's own collector URL
  apiKey: apiKey,
  userId: currentUserId,
);

final config = TugboatReplayConfig(
  enabled: true,
  collector: collector,
);
```

### Installation id

`session_start` sends `appInfo.installationId`, one id per app install. The
SDK owns it: on first launch it mints a random UUID (version 4, lowercase)
and keeps it in its own file, `tugboat/installation_id` under the app's
support directory (`path_provider`'s `getApplicationSupportDirectory`). It is
not stored in the host's shared preferences, so clearing those (for example on
logout) does not change it. The id survives launches and app updates and is
new after a reinstall or when the app's data is cleared. Like any app file it
is included in platform backups, so a restore onto another device carries it
over, and both devices then report the same id. To avoid that, pass your own
`installationId` or exclude `tugboat/installation_id` from backup (Android
backup rules, iOS backup exclusion). If the file cannot be read or written,
the SDK still sends an id that is stable for the process and retries the
write on later reads; if it never persists, the next launch mints a new one.
Stores racing on first launch (several isolates or processes) all end up with
the id that reached disk.

On iOS the first id is the device's `identifierForVendor` (unchanged, so
uppercase), not a random UUID, so installs that reported it as `device.id`
before 0.11.5 keep the same value. After that it is persisted like on Android.
On Android the first id is always random: `device.id` there is the OS build
label (`Build.ID`), shared by every device on that build, so nothing worth
keeping existed.

A host that has its own installation id passes it, and a non-empty host id
wins:

```dart
final collector = await TugboatCollectorHost.fromPlatform(
  baseUrl: collectorBaseUrl,
  apiKey: apiKey,
  installationId: myInstallationId, // optional; SDK id when null or empty
);
```

With a manually built `TugboatCollectorConfig`, `appInfo.installationId` is
sent exactly as given, so do not fill it from `device_info_plus` ids such as
Android's `Build.ID`, which every device on that OS build shares. `TugboatCollectorHost.installationId()` returns the
SDK's own id, for hosts that want to log it next to their user id.

The native Android and Swift SDKs follow the same rules: `AppInfo` /
`TugboatConfig.App` take an optional `installationId`; when it is blank the
SDK mints and persists its own id (`tugboat/installation_id` under `filesDir`
on Android and under the Application Support directory on iOS, the same
places Flutter keeps it; on iOS the first value is `identifierForVendor`) and
sends it as `appInfo.installationId`. Like Flutter's, the file is not excluded
from backup. A non-blank
host id wins. Their session and event ids are `session-<UUIDv4>` and
`event-<UUIDv4>` too: the host passes the engine 32 fresh random bytes with
every `session.start`, because the engine itself does no I/O.

`device.id` is unchanged: it is still the platform-reported value
(`Build.ID` on Android, `identifierForVendor` on iOS) and is device
metadata, not identity. Key installs on `appInfo.installationId`.

### Platform metadata

`fromPlatform` uses `package_info_plus`, `device_info_plus`, `battery_plus`,
`connectivity_plus` and the plugin's own free-storage call to populate app, device, viewport,
platform locale, and time-zone fields. `device.model` is the exact hardware
identifier: on iOS the `utsname` machine string such as `iPhone17,1` (on the
simulator, the simulated device's `SIMULATOR_MODEL_IDENTIFIER`), and on
Android `Build.MODEL` such as `24044RN32L`, with `Build.MANUFACTURER` in
`device.manufacturer`. iOS SDKs before 0.12.5 sent the family name `iPhone` or
`iPad` instead. Mapping identifiers to marketing names is left to consumers.
The active Flutter app locale overrides
the platform locale in `session_start` when the capture root can observe it.
On `session_start`, the `device` bag may also
include optional runtime facts when observable:

- `batteryPercent` — battery level at session start (0–100);
- `storageFreeMb` — free internal storage in megabytes;
- `ramMb` — physical RAM in megabytes on Android;
- `networkType` — `wifi`, `cellular`, `ethernet`, `vpn`, `none`, or `other`.

Each optional field is omitted independently when the platform cannot observe
it. This is connection type only; HTTP request evidence remains separate via
`TugboatReplay.beginNetworkCall`.

`baseUrl` is required on every SDK: the app always passes its collector URL,
and no SDK has a built-in address. For a local collector, pass a URL the device
can reach, such as `http://10.0.2.2:3000` from the Android emulator or
`http://127.0.0.1:3000` from the iOS simulator.

The derived IP field is only a reachability placeholder (`10.0.2.2` or
`127.0.0.1`); it is not public-IP discovery.

### Manual HTTP configuration

Build `TugboatCollectorConfig` directly when the host owns metadata:

```dart
final collector = TugboatCollectorConfig(
  baseUrl: 'https://collector.example.com',
  apiKey: 'client-visible-token',
  userId: currentUserId,
  appInfo: const TugboatCollectorAppInfo(
    name: 'My App',
    version: '1.0.0',
    buildNumber: '42',
    installationId: 'installation-id',
    appId: 'com.example.my_app',
  ),
  deviceInfo: const TugboatCollectorDeviceInfo(
    id: 'device-id',
    platform: 'ios',
    screenSize: TugboatCollectorScreenSize(width: 390, height: 844),
    screenDensity: 3,
    screenDpi: 480,
    screenPixelDensity: 3,
  ),
  ipInfo: const TugboatCollectorIpInfo(ip: '127.0.0.1'),
  locale: const TugboatCollectorLocaleInfo(
    language: 'en',
    country: 'US',
    timezone: 'America/New_York',
  ),
);
```

`appId` is the native package or bundle identifier. The serialized app metadata
currently includes the same value under both `appId` and legacy
`packageName` keys for consumer compatibility.

### HTTP request contract

The SDK calls:

| Request | Purpose |
| --- | --- |
| `POST /v1/sessions` | Session lifecycle and identity: `session_start`, `session_identify`, `session_end`, `traits_updated`, `user_changed` |
| `POST /v1/events/batch` | JSON event batches |
| `POST /v1/frames` | multipart JPEG frame upload |

Every request includes both `X-PMKit-API-Key` and `X-Tugboat-API-Key`, plus
platform, build number, version name, and app ID headers. Mobile API keys are
client-visible; use the narrowest possible scope and assume a determined user
can extract them from the app or process.

The start lifecycle request uses the SDK's local session ID. The sink waits for
an accepted start response and reads its `sessionId`; events, frames, and the
end lifecycle request then use that collector-issued ID. Events and frames are
not uploaded before this handshake completes.

Session payloads may include:

- `atMs` — milliseconds since session start, on the same time base as event
  `atMs` (so `session_end` is not before the session's last event), plus
  absolute UTC `triggeredAt`;
- `userId` — current runtime user on every session lifecycle event, including
  `session_end`. After start, `null` is an explicit identity-clear on
  `user_changed` / `session_identify` and the current (possibly anonymous)
  identity on `traits_updated` and `session_end`;
- `traits` — full traits snapshot when the host has set a bag (`session_start`,
  `session_identify`, `traits_updated`, `user_changed`, `session_end`); the
  collector stores the bag as-is (no server-side partial merge);
- `traitsId` — pass-through of a prior collector-issued id when no new bag is
  sent (for example `session_end` or `session_start` after only an id is
  cached). Ignored by the collector when `traits` is present.

Accepted session responses (`202`) may return `traitsId`. The SDK caches that
value in process memory and stamps it onto subsequent event batches. Host apps
register traits with `TugboatReplay.setTraits` and change the runtime user with
`TugboatReplay.setUserId`. While `session_start` is still pending, both APIs
update in-memory identity only (folded into start at send time). After start,
changes within 3s coalesce into one lifecycle POST: `session_identify` when
both user and traits change, otherwise `user_changed` or `traits_updated`.
Debounced updates are flushed before `session_end`. The SDK does **not** call
`/v1/identify` or `/v1/events/identify`.

Event payloads contain:

- event ID, type, `atMs`, and absolute UTC `triggeredAt`;
- optional user/session/run/action IDs;
- optional `traitsId` (pass-through only; does not upsert the traits dictionary);
- optional before/after frame references, related-event ID, and result;
- serialized target anchors, when captured;
- event-specific data under `payload`, except for schema-v2 `interaction` and
  `route_change`, which are flat facts-only records at the top level
  (`interactionSchema` or `routeChangeSchema` == `2`). `interaction` carries
  gesture facts under nested `payload` (omitted for `cancelled`);
- build identity: app ID, platform, version name, build number, and fingerprint
  schema version.

An `interaction` record carries `route`, `targetFingerprint`, `gesture`,
`payload` and `targetAnchor`, plus `targetResolutionFailureReason` when no
target resolved. Every tap with a `targetFingerprint` also carries `routeKey`
(the route key the fingerprint was hashed under; production taps since
0.12.4). Join a tap to a scene inventory on `(routeKey, targetFingerprint)`,
not on `route`: for unnamed pages, dialogs and anonymous sheets `route` is the
route's runtime type. Exploration taps (scene inventory emission on) also carry
`fingerprintConfidence`, `fingerprintSource` (how the fingerprint was
resolved) and `surface` (`kind`, optional `widgetClass`). These three are
exploration-only.

A `route_change` record of a live navigation carries `causeOutcome`, the
outcome of the claim that looked for its cause: `claimed` (with
`causeEventId`), `competing`, `navigator_mismatch`, `window_expired` or
`none`. A `session_start` record has none. Session schema 11: Flutter `tugboat`
0.13.5 and the session engine 0.1.2 (every SDK that compiles it in) send it;
older SDKs never do.

The collector must accept all SDK schema-v2 gesture names: `tap`, `swipe`,
`scroll`, `pan`, `zoom_in`, `zoom_out`, and `cancelled`. The mapper preserves
these names. It does not rename zoom to swipe or scroll.
Pan and zoom can carry `pointerCount` in the nested `payload`. Zoom can also
carry `scale`, a positive contact-span ratio. This is not a measured canvas
or layer transform. A multi-contact swipe can carry `pointerCount` too.

Collector versions that accept only the older four gesture names reject a
mixed batch containing pan or zoom with HTTP `400`. The SDK drops that batch
without retrying, including other events in the batch. Frame uploads remain
separate, so visible frame changes do not prove event acceptance. Deploy
collector contract support before testing a production session with these
gestures. Check both zoom directions and the stored `pointerCount` and `scale`.

With `TugboatReplayConfig.capturePressDuration` on, a tap's nested `payload`
also carries `pressDurationMs`: whole milliseconds from pointer-down to
pointer-up on the event `atMs` clock. A long press stays `gesture: tap`; the
duration is what tells it apart. It is omitted when the tap has no pointer-up
time. Collectors before the BLE-567 change accept and store it as an unknown
`payload` key but do not validate it; turn the flag on once the collector that
validates it is deployed.

The opt-in `focus_changed` and `system_input` evidence events
(`TugboatReplayConfig.captureFocusChanges` / `captureSystemInput`) use the
generic envelope with `stream: evidence`. Their `payload` is the closed
vocabulary described in
[Capture and fingerprint](../design/capture-and-fingerprint.md#focus-and-system-input).
The observed frame, when present, is the envelope's `afterFrame`. Deploy
collector acceptance for these event types before enabling either capability
in production: a non-retryable rejection drops the whole batch.

### Orientation and memory

Flutter `tugboat` 0.15.0 and later send two more evidence events in the generic
envelope with `stream: evidence`. The other SDKs do not send them. Neither
carries an action ID or a frame.

`orientation_changed` (on by default, `captureOrientationChanges`):

| `payload` key | Value |
| --- | --- |
| `previousOrientation`, `orientation` | `portrait` or `landscape`, from the aspect of the app's view |
| `screenSize` | `{width, height}` of the view after the flip, in logical pixels |
| `route` | The visible route, when known |

`atMs` is when the flip was first seen. The event is sent 300 ms after the
view's last resize, so it can follow events with a later `atMs`. A flip that is
undone within that time sends nothing. Resizing a split-screen or foldable
window past square counts as a flip. Flips in the background are not recorded;
one still in place when the app returns is.

`memory_sample` (off by default, `captureMemorySamples`):

| `payload` key | Value |
| --- | --- |
| `trigger` | `session_start`, `interval`, `route_change`, `app_backgrounded` or `app_foregrounded` |
| `rssBytes` | Resident memory of the whole app process now, in bytes |
| `maxRssBytes` | Peak resident memory since the process started, in bytes |
| `route` | The visible route, when known |

Interval samples come every `memorySampleInterval` (default 30 s, minimum 5 s)
and only in the foreground. Resident memory includes shared pages, so compare
samples within one session, not across platforms. The SDK sends readings only
and makes no leak judgement.

The collector accepts and stores both types as generic events. It counts every
event as session activity, so interval samples keep an unattended foreground
session from reaching the collector's idle timeout. That is why memory sampling
is opt-in.

### Frame timing and app start

Flutter `tugboat` 0.15.0 and later sends `frame_timing` and `app_start`, both
on by default (`TugboatReplayConfig.captureFrameTiming` / `captureAppStart`).
They use the generic envelope with `stream: evidence`; the collector validates
no field of their `payload`. All values are measurements. The SDK applies no
threshold and never says that a frame or a start was slow. See
[Capture and fingerprint](../design/capture-and-fingerprint.md#frame-timing-and-app-start)
for how they are measured. The native and React Native SDKs do not send them.

`frame_timing` payload, one event per stay on a screen, split when the
app goes to the background:

| Field | Meaning |
| --- | --- |
| `route` | The screen the frames belong to, as in `route_change.route`. Absent when unknown. |
| `reason` | What closed the window: `route_change`, `app_backgrounded` or `session_end` |
| `startAtMs`, `endAtMs` | Build start of the first frame and raster end of the last, on the event `atMs` clock. The event's own `atMs` is when the window was closed, which is later by however long the screen stood still. Frames drawn just before the app went to the background can be reported too late for that window; they count in the next one, whose `startAtMs` is then before the `app_backgrounded` event. |
| `frameCount` | Frames drawn. A window without frames is not sent. |
| `refreshRateHz` | The display's refresh rate, when known |
| `bucketBoundsUs` | Inclusive upper bounds of the buckets, in microseconds |
| `build`, `raster`, `total` | `{sumUs, maxUs, buckets}`. `total` is vsync to raster end. `buckets` has one count per bound and a last one for everything above. |
| `worstFrame` | The frame with the longest `total`: `{atMs, buildUs, rasterUs, vsyncOverheadUs, totalUs}` |

It is never sent on a timer. The collector counts every event as session
activity, so a screen left open with a running animation sends nothing and its
session can still reach the idle timeout. What was counted after the last of
these moments is lost if the process is killed in the foreground.

`app_start` payload:

| Field | Meaning |
| --- | --- |
| `kind` | `cold` (at most once per process) or `warm` |
| `startPoint` | Where `durationMs` starts: `process_start` (the OS started the process), `sdk_init` (the app's first use of the SDK, when the process start is unknown) or `app_resumed` |
| `endPoint` | `first_frame_rasterized` |
| `durationMs` | From `startPoint` to `endPoint`. The value to use for a cold start; for a warm start use `foregroundToFirstFrameMs`. |
| `sdkInitToFirstFrameMs` | Cold only: from the app's first use of the SDK. Absent when that came after the first frame. |
| `prewarmed` | Cold only, `true` when iOS says it prewarmed the process |
| `foregroundToFirstFrameMs` | Warm only, and the value to use for a warm start: from the first lifecycle change out of the background to the first frame after it |
| `route` | The visible screen when the event was recorded |

For a warm start `durationMs` covers only the part after `resumed`. iOS reports
`resumed` once its foreground animation is over, so there `durationMs` is short
(10 to 18 ms on an iPhone 12) while the user waited
`foregroundToFirstFrameMs` (269 to 276 ms in the same events).

### Deep links and shortened text fields

Flutter sends `deep_link` and `text_field_shortened` when the host turns them on
(`TugboatReplayConfig.captureDeepLinks`, `captureTextShortening`). Both use the
generic envelope with `stream: evidence` and carry no frame. Turn them on once
your collector accepts the event types. See
[Capture and fingerprint](../design/capture-and-fingerprint.md#deep-links-and-shortened-text-fields)
for when each is recorded.

`deep_link` payload:

| Field | Meaning |
| --- | --- |
| `arrival` | `launch` (the link launched the app) or `running` |
| `scheme` | Such as `https` or the app's own scheme. Absent when the platform sent a bare path. |
| `host` | Without user info or port. Absent when the link has none. |
| `path` | Segments that do not read as plain words are `:id`; `/…` ends a path of more than 12 segments. Absent when empty. |

The query and the fragment are never sent, nor is the fact that there was one.

`text_field_shortened` names the field in the envelope's `targetAnchor`, as an
interaction does; it is absent when the field was removed at the same moment. Its
payload:

| Field | Meaning |
| --- | --- |
| `lengthBefore`, `lengthAfter` | Characters in the field before and after the edit, as the user sees them (an emoji is one) |
| `route` | The visible route, when known |

### Earlier runs of the app

In the first session of a process, Flutter can record what happened to the app
before it. Both events use the generic envelope with `stream: evidence` and are
on by default. `atMs` is when they were recorded, not when the exit or update
happened.

`app_exit` (`TugboatReplayConfig.captureAppExits`), Android 11 (API 30) and
later: one event for each process of the app that ended since the last one
reported, oldest first, from Android's `ApplicationExitInfo`. Nothing is sent
on iOS or older Android.

| `payload` key | Value |
| --- | --- |
| `exitedAt` | When the process ended, ISO 8601 in UTC, on the device's wall clock |
| `reason` | Android's reason: `unknown`, `exit_self`, `signaled`, `low_memory`, `crash`, `crash_native`, `anr`, `initialization_failure`, `permission_change`, `excessive_resource_usage`, `user_requested`, `user_stopped`, `dependency_died`, `other`, `freezer`, `package_state_change` or `package_updated`. A code this SDK has no name for is `unknown`. |
| `reasonCode` | The `ApplicationExitInfo.REASON_*` value |
| `status` | The exit code for `exit_self`, the signal number for `signaled` and `crash_native`, otherwise 0 |
| `importance` | How important the process was when it ended: `foreground`, `foreground_service`, `visible`, `perceptible`, `service`, `top_sleeping`, `cant_save_state`, `cached`, `gone` or `unknown` |
| `importanceCode` | The `RunningAppProcessInfo.IMPORTANCE_*` value |
| `processName` | The process: the package name, with a `:suffix` for an extra process |
| `pssBytes`, `rssBytes` | Android's last memory readings of the process. Absent when it took none. |
| `description` | Android's own sentence, at most 256 characters, without intent data, URLs and email addresses. Often absent. |
| `mainThreadStack` | `anr` only, when Android kept the trace: state, frames and lock lines of the main thread, at most 40 lines and 4096 characters |
| `previousSessionId` | The last session recorded in the process that ended, when there was one |

Each exit is sent at most once. The SDK stores the time of the last one before
it sends, so an exit is lost when the app dies again before the upload. On the
first launch with this on, or after the app's data was cleared, the exits
already on record are marked as seen and not sent.

`app_version_changed` (`captureAppVersionChanges`), Android and iOS: the first
session after the installed version or build number changed, up or down.

| `payload` key | Value |
| --- | --- |
| `previousVersion`, `previousBuildNumber` | What was installed when the SDK last recorded a session |
| `version`, `buildNumber` | What is installed now, as the platform reports it |

### Connectivity

Flutter records `connectivity_changed` when the device's connection type
changes (`TugboatReplayConfig.captureConnectivityChanges`, on by default). It
uses the generic envelope with `stream: evidence`. Its `payload` is
`networkType` and `previousNetworkType`, in the vocabulary of
`session_start`'s `device.networkType`: `wifi`, `cellular`, `ethernet`, `vpn`,
`none`, `other`. The cellular generation is not known. The first event's
`previousNetworkType` is what `session_start` reported, so a session that
starts on another connection than its configuration names records the change at
once. A change while the app is suspended is recorded when the app runs again.
The collector stores event types it does not know, so this needs no collector
change.

### Unfinished requests

Flutter records `unfinished_requests` when the visible route changes, the app
goes to the background or the session ends, if network calls have started and
not finished (`TugboatReplayConfig.captureUnfinishedRequests`, on by default).
It uses the generic envelope with `stream: evidence`. There is one event per
such moment and none when no call is in flight. The native and React Native
SDKs do not send it. `payload`:

| Field | Meaning |
| --- | --- |
| `reason` | `route_change`, `app_backgrounded` or `session_end` |
| `screen` | The visible route until that moment, as in `route_change.route`. For a route change, the screen being left. Absent when unknown. |
| `inFlightCount` | Calls in flight, also those the list has no room for. At most 256. |
| `requests` | The calls in flight the longest, oldest first: at most 20, and at most 8 KiB of JSON |
| `requests[].method` | HTTP method, as in `network_call` |
| `requests[].route` | The host's bounded path, exactly the value the call's `network_call.route` has. Never a query string. |
| `requests[].inFlightMs` | Time since the call started |
| `requests[].startedOnScreen` | The visible route when the call started. Absent when unknown. |

A call is in flight until its `network_call` is recorded: for `tugboat_http`,
and for a streamed Dio response, that is when the headers arrive, not the end
of the body. A retried call counts once, from its first attempt. A call that
finishes later still sends its `network_call`, unless the session has ended.
The same call is listed again at each later moment it is still in flight. For a
route change, `atMs` is the navigation itself, before the `route_change` event.

### Device state

Flutter records four events about the device, each on by default with its own
`TugboatReplayConfig` flag. They use the generic envelope with
`stream: evidence` and carry no action ID, frame or route. The collector must
accept these event types and `payload` keys before an app sends them. The other
SDKs do not send them.

| Event | Flag | Recorded |
| --- | --- | --- |
| `thermal_state` | `captureThermalState` | At session start and on each change of the platform's level |
| `low_power_mode` | `captureLowPowerMode` | At session start and on each change |
| `battery_sample` | `captureBatterySamples` | At session start and on `app_backgrounded` / `app_foregrounded`; with `captureMemorySamples` on, also every `memorySampleInterval` in the foreground |
| `storage_sample` | `captureStorageSamples` | On `app_backgrounded` / `app_foregrounded`; `session_start` has the first reading in `device.storageFreeMb` |

| Event | `payload` key | Value |
| --- | --- | --- |
| `thermal_state` | `trigger` | `session_start` or `changed` |
| | `platformLevel` | Android: `none`, `light`, `moderate`, `severe`, `critical`, `emergency` or `shutdown` (`PowerManager.THERMAL_STATUS_*`). iOS: `nominal`, `fair`, `serious` or `critical` (`ProcessInfo.ThermalState`). `unknown` for a level newer than the SDK. |
| | `level` | `nominal`, `fair`, `serious`, `critical` or `unknown`: the iOS scale, onto which Android's levels are mapped below |
| `low_power_mode` | `trigger` | `session_start` or `changed` |
| | `enabled` | Whether Android's battery saver or iOS's Low Power Mode is on |
| `battery_sample` | `trigger` | `session_start`, `interval`, `app_backgrounded` or `app_foregrounded` |
| | `batteryPercent` | 0 to 100. Absent when unknown. |
| | `chargingState` | `charging`, `discharging`, `full` or `connected_not_charging` (Android only). Absent when unknown. |
| `storage_sample` | `trigger` | `app_backgrounded` or `app_foregrounded` |
| | `freeBytes` | Free bytes on the volume that `device.storageFreeMb` measures. On iOS this includes space the system can free by purging. |

Android `none` is `nominal`; `light` and `moderate` are `fair`; `severe` is
`serious`; `critical`, `emergency` and `shutdown` are `critical`. A change
between two Android levels with one `level` is still recorded.

`atMs` is when the reading was asked for, or when the change arrived. A change
while the app is suspended is recorded when the app returns. What the platform
cannot tell is not sent: Android has no thermal status before Android 10, and an
iOS simulator has no battery.

### Network calls and external events

`network_call` and `external_event` use the generic envelope with
`stream: evidence`. They never carry an action ID or target anchor. Every SDK
sends the same `payload` shape and applies the same limits and parameter
policies before anything leaves the device. Flutter does this in Dart. The
native SDKs do it in the shared session engine, held to the same conformance
fixtures (`conformance/evidence/`). So the collector treats the two kinds of
SDK the same. Query strings, headers, request bodies, and transport error text
are never captured. An error body is captured only for HTTP status 400 or
more, and it is bounded to 4 KiB.

With `TugboatReplayConfig.captureNetworkBytes` on, Flutter adds body sizes to
the `network_call` `payload`, in bytes and without headers:

| Field | Meaning |
| --- | --- |
| `requestBytes` | Size of the request body, also when the call failed. |
| `responseBytes` | Size of the response body. |
| `requestBytesSource`, `responseBytesSource` | `content_length`: the message's `Content-Length` (the compressed size of a compressed response). `measured`: bytes the adapter counted (the decompressed size, when the HTTP client decompresses). |

A size comes only with its source, and is left out when it is not known
without reading or re-encoding a body: a streamed upload of undeclared
length, a `tugboat_dio` response with `ResponseType.stream` and no
`Content-Length`, and every `tugboat_http` response with no `Content-Length`.
A response to `HEAD`, or with status 1xx, 204 or 304, is `measured` 0.

**Off by default.** The collector accepts only the `network_call` payload keys
it knows. Until it knows these four, it rejects the whole batch with HTTP
`400`, and the SDK drops that batch.

| | Coded events (`external_event`) | Manual network calls (`network_call`) | Automatic network capture |
| --- | --- | --- | --- |
| Flutter | `TugboatReplay.eventHook(source:, parameterPolicy:).record(name, parameters:)` | `TugboatReplay.beginNetworkCall(method:, route:)` then `.complete(...)` / `.fail(...)` | `tugboat_dio` interceptor |
| Android | `Tugboat.eventHook(source, parameterPolicy).record(name, parameters)` | `Tugboat.beginNetworkCall(method, route)` then `.complete(...)` / `.fail(NetworkFailure...)` | `tugboat-okhttp`: `TugboatOkHttpInterceptor(routeResolver)`, added first with `addInterceptor` |
| Apple | `Tugboat.eventHook(source:parameterPolicy:).record(_:parameters:)` | `Tugboat.beginNetworkCall(method:route:)` then `.complete(...)` / `.fail(...)` | `Tugboat.instrumentedSession(configuration:delegate:delegateQueue:routeResolver:)`; `Tugboat.data(for:session:delegate:route:)` for `async` calls; optional `TugboatAlamofire` `TugboatAlamofireMonitor` |

The route always comes from the host, as a bounded absolute path, never a URL.
An empty route records nothing. On Apple, `URLSession.shared` and other
sessions are covered only when the app routes calls through an instrumented
session or the `data(for:)` helper. The SDK does not swizzle `URLSession`.

Differences between the SDKs that the collector may see:

- **`atMs` of `network_call`.** Flutter stamps the call's finish, and
  `durationMs` is the same in every SDK. Android does the same from
  `tugboat-android` 0.1.2; earlier Android releases stamped the start.
  Apple stamps the start until the next `TugboatSessionEngine` and `Tugboat`
  releases, which carry the engine change.
- **Non-ASCII methods.** Flutter records the method upper-cased as Dart's
  `String.toUpperCase` does, for every script. The native engine upper-cases
  with a table generated from that function (every code point Dart changes, so
  the result is byte-identical, including the 16-unit limit after
  upper-casing). Android does this from `tugboat-android` 0.1.2; earlier
  releases dropped such a call. Apple drops it until the next
  `TugboatSessionEngine` and `Tugboat` releases. HTTP methods are ASCII
  tokens, so this is rarely seen in practice.
- **Large JSON error bodies on native adapters.** OkHttp and URLSession peek
  at most 64 KiB of an error body, to bound memory. A JSON body larger than
  that is recorded as a 4 KiB text prefix, where `tugboat_dio` (which holds
  the whole decoded body) records a 4 KiB JSON `serialized_prefix`. Deliberate.
- **Error bodies of URLSession completion-handler tasks.** URLSession gives
  its delegate no body bytes for a task made with a completion handler, so
  such a task records its status and outcome without an error body. Delegate
  tasks, `async` `Tugboat.data(for:)` and Alamofire record one. Deliberate:
  the SDK does not swizzle `URLSession`.
- **Empty error bodies.** An empty error response records an empty text body,
  or none when its `Content-Type` is JSON, in `tugboat_dio`, OkHttp and
  URLSession alike.
- **`attemptCount`.** Every adapter reports it (at least 1), with the versions
  below: `tugboat-okhttp` from 0.1.1 (earlier releases sent none), URLSession
  from the next `Tugboat` release (until then it sends none), Alamofire
  already. `tugboat_dio`
  counts each re-entry of the call through the Dio chain (a retry
  interceptor). `TugboatAlamofire` reports `retryCount + 1`. The OkHttp
  interceptor reports 1 plus the retried requests OkHttp itself made (an
  authenticator's 401/407, 408, 421 on OkHttp 4 and later, 503 with
  `Retry-After: 0`; redirects are not attempts). A call that fails with an
  exception after an authenticator or other retry records 1, where
  `tugboat_dio` would report the attempts made: OkHttp throws no prior
  responses. Instrumented URLSession sessions report 1: URLSession does not
  expose its own retries, and an app's retry creates a new task, so it is a
  new call. Retries made by an interceptor below the OkHttp interceptor, and
  OkHttp's silent retry after a connection failure, are not observable.

For schema-v2 interactions, `afterFrame` is a temporal visual observation. It
does not assert that the interaction caused that frame, route, or UI state.

Frame uploads are sorted by numeric frame suffix and sent as multipart files
named `<frameNo>.jpg`, with `sessionId` and comma-separated `frameNos` fields.
Backend identity (`requestedBackend` / `resolvedBackend`) lives on the in-memory
`TugboatFrame`, not on this multipart upload.
Malformed frame IDs and frames belonging to a stale SDK session are dropped.
Queued frames are uploaded as-is: events reference exact `beforeFrame` /
`afterFrame` IDs, and the multipart protocol has no hash alias, so intermediate
scroll or duplicate-content captures cannot be dropped without breaking those
refs. Backpressure may still drop pending frames when `maxPendingFrames` or
`maxPendingFrameBytes` is exceeded. Eviction drops the oldest frame that no
recorded event references (`beforeFrame` / `afterFrame`) first, keeps the
newest frame, and drops a referenced frame only when nothing else is left.
Both bounds cover frames waiting for upload: a flush takes one batch of up to
20 frames from the queue at a time, so at most that batch is held beyond them.

### Errors

> **Off by default.** All four SDKs (Android, Apple, Flutter, React Native)
> ship `captureException` and automatic capture, and none sends an `error`
> until the app sets `errorTracking` in its config: without it,
> `captureException` records nothing, and automatic capture stays off until
> the app turns it on.
>
> **Collector support.** The collector release that accepts error events
> (BLE-651) also checks each one against the limits below. Turn
> `errorTracking` on only once your collector runs that release. An older
> collector does not reject the batch: it accepts any `eventType`, so it stores
> an `error` as a generic event, without checking its payload. It also stores
> lone surrogates as they are (see
> [What the collector requires](#what-the-collector-requires)), and storage
> rejects them, so one such event can hold up the events stored after it.

`error` records an exception the app reported (`captureException`) or a hook
caught, with its chained causes (ADR 0011). Like `network_call`, it is one
more evidence event in the session's normal batch, linked to the session by
the `sessionId` every event already carries. There is no separate endpoint.
It uses the generic envelope with `stream: evidence`, and never carries an
action ID or target anchor. The `payload` is the event data as-is (fixture
`conformance/collector/event/generic-error.json`). Every SDK sends the same `payload` and applies
the same limits before anything leaves the device: Flutter in Dart, the
native SDKs in the shared session engine, held to the same fixtures
(`conformance/evidence/error/`).

```json
{
  "id": "event-...",
  "atMs": 48210,
  "triggeredAt": "2026-12-15T10:00:48.210Z",
  "sessionId": "collector-session-9",
  "eventType": "error",
  "stream": "evidence",
  "enrichmentCandidate": false,
  "payload": {
    "level": "error",
    "exceptions": [
      {
        "type": "StateError",
        "value": "Bad state: no element",
        "mechanism": {"type": "flutter_error", "handled": false},
        "stacktrace": {"type": "raw", "raw": "#0      CheckoutBloc._submit (package:shop/checkout/bloc.dart:88:7)\n#1      ...\n"}
      }
    ],
    "buildId": "5f2b8c1e9a7d4e3f",
    "screen": "/checkout",
    "properties": {"orderId": "o-123"},
    "capture": {"messages": "keep", "truncated": false, "droppedExceptions": 0, "droppedProperties": 0}
  },
  "build": {"appId": "com.example.app", "platform": "android", "versionName": "2.4.0", "buildNumber": "240", "fingerprintSchemaVersion": 8}
}
```

| `payload` field | Meaning |
| --- | --- |
| `level` | `error`: the app survived it. `fatal`: an uncaught exception that ended the process. A fatal error is written to disk before the process dies and sent on the next launch, so its batch arrives in a later session's upload. Which errors are `fatal`, and which `sessionId` and `atMs` they carry, differ per SDK: see [Fatal errors](#fatal-errors-delivery-level-and-sessionid). |
| `exceptions` | At most 10 entries: the thrown exception first, then its cause, then the cause's cause. |
| `exceptions[].type` | The runtime type name. At most 256 UTF-16 units. |
| `exceptions[].value` | The message, optional. At most 1024 UTF-16 units. Absent when the app turned messages off (`capture.messages: "drop"`) or the exception had none. Messages can contain user data. |
| `exceptions[].mechanism` | `type`: where the error came from: `manual`, `flutter_error`, `platform_dispatcher`, `uncaught_exception_handler`, `nsexception`, `js_global`, `unhandled_rejection`, or `generic` when the SDK did not say. The list is open: accept and store unknown values. At most 64 units. `handled`: whether the app handled it. |
| `exceptions[].stacktrace` | Optional. `{"type": "raw", "raw": "..."}`: the stack in the runtime's own text form, at most 128 lines and 16 KiB of UTF-8. Release stacks are obfuscated or unsymbolicated until symbol upload exists. Later SDKs may send `{"type": "frames", ...}`; store `type` and treat an unknown one as opaque. |
| `buildId` | Optional. The build identifier stacks are symbolicated against later. At most 128 units. |
| `screen` | Optional. The visible screen (route) when the error was recorded, as in `interaction.route`. |
| `properties` | Properties the app attached, bounded like `external_event` parameters (64 keys, depth 4, 16 KiB). `{}` when none. |
| `capture` | What the SDK cut: `messages` (`keep` or `drop`), `truncated` (anything was cut or left out), `droppedExceptions`, `droppedProperties`. |

#### What the collector requires

- **An `id`.** The collector rejects an `error` without an event `id` with
  `400`. Every SDK sends one. The `id` keeps a replay from the durable outbox
  deduplicated: a replayed event keeps its `id`, so the collector derives the
  same stored `id` and sort key, and the copy collapses into the first (see
  [Fatal errors](#fatal-errors-delivery-level-and-sessionid)). A copy that
  lands in another month's partition is kept twice, so readers still
  deduplicate by `id`.
- **The limits above.** A payload that breaks one, or is larger than 512 KiB,
  is rejected with `400`. The SDKs apply these limits before sending, so only
  a contract break hits them. Unknown keys, and unknown `mechanism.type` and
  `stacktrace.type` values, are stored as they are.
- **`screen` has no length limit.** The SDKs send the route name as it is, and
  the collector only checks that `screen`, when present, is a string. The
  512 KiB cap on the whole payload is its only bound.
- **Lone surrogates are stored as U+FFFD.** The SDKs keep a lone UTF-16
  surrogate in a message (fixture
  `conformance/evidence/error/value-lone-surrogate.json`), and the collector
  replaces each one in an `error` payload with U+FFFD before storing it. The
  SDKs already count a lone surrogate as 3 bytes of UTF-8, the same as U+FFFD,
  so no limit changes.

A `400` rejects the whole `POST /v1/events/batch`, and the SDK drops a
rejected batch without retrying, with the other events in it.

#### Fatal errors: delivery, `level` and `sessionId`

**Delivery is at least once, on every SDK. Deduplicate `error` events by
their event `id`.** An event keeps its `id` across every retry and replay. The
SDKs avoid the duplicates they can: a dying process never uploads a batch
that holds its own fatal error, so only the next launch sends it. But a
launch can still die between the collector accepting a request and the
SDK deleting its copy on disk, and the next launch then sends the same
events again, with the same `id`s. On Android this was seen for an ordinary
batch uploaded about a second before an unrelated crash: it was sent again
after the relaunch. That is the general behaviour of the durable outbox
(`durableOutbox`), not specific to errors, so the same deduplication by `id`
suits every event type.

What `level: fatal` means, and which session a fatal error is filed under:

| SDK | `level: fatal` | `sessionId` and `atMs` of a fatal error |
| --- | --- | --- |
| Android | An uncaught JVM exception (`uncaught_exception_handler`), with `errorTracking.autocapture` on. | With `durableOutbox` on: the crashed session's, sent by the next launch's outbox replay. **v1 limit:** with the outbox off, or when the outbox never wrote the batch before the process died, the error is sent into the next launch's first session and carries that session's `sessionId`, `atMs` and `screen`. |
| Apple | An uncaught `NSException` (`nsexception`), with `errorTracking.autocapture` on. Swift runtime traps and signals are not recorded. | As on Android. **v1 limit:** with the outbox off, or when the outbox did not write the batch within 1 s of the crash, the error is sent into the next launch's first session, with that session's `sessionId`, `atMs` and `screen`. |
| Flutter | Only the copy written to disk (`flutter_error`, `platform_dispatcher`), and only when the process died before the error's earlier handler returned. The same error is recorded in the session as `level: error`, `handled: false`, under another `id`: most uncaught Dart errors do not end the process. | Always the crashed session's: the copy on disk is a complete event, sent by the next launch in its own request. Only with the HTTP collector sink; with custom sinks only there is no fatal copy. If the session's batch with the `level: error` event was uploaded before the process died, a crash shows up as two events with different `id`s. |
| React Native | `js_global` when React Native reports the JavaScript error as fatal, with `autocapture.uncaughtExceptions` on; native crashes as on Android and Apple. `unhandled_rejection` is always `level: error`. | As the native SDK it runs on (Android or Apple), including its v1 limit. |

There are no breadcrumbs: the session's own events (taps, screens, network
calls) before the error do that job. Grouping and fingerprinting are server
work. Symbol upload, OS crash reports, and a `beforeSend` filter are not part
of this version.

### Batching, retry, and backpressure

`TugboatCollectorConfig` defaults are:

| Field | Default |
| --- | --- |
| `eventBatchSize` | `10` |
| `eventFlushInterval` | `3 seconds` |
| `maxPendingBatches` | `20` |
| `maxPendingEvents` | `60` |
| `maxPendingFrames` | `400` |
| `maxPendingFrameBytes` | `8 MiB` |
| `maxRetryAfter` | `60 seconds` |
| `maxEndingRetryAfter` | `10 seconds` |

A full batch triggers a flush; the periodic timer sends partial batches.
Lifecycle backgrounding also asks the sink hub to flush, and session end drains
frames and events before posting the final lifecycle message. Flushes run one
at a time; a flush requested while one runs queues a single follow-up pass, so
work recorded mid-flush (such as the session's last frame) is never left
behind. A pass sends pending lifecycle posts, then frames, then the events
queued when it reached them, uploading newly captured frames between event
batches. When an event post fails or times out, the pass stops posting events
and moves the rest of them to the retry queue unsent. When the oldest retry
batch gets no response at all (timeout or transport error), fresh events are
also moved there unsent, so a hung endpoint costs one event timeout per pass.
When it answers with an error status, one fresh batch is still tried, so a
batch the collector keeps rejecting cannot hold every later event. Every
collector request times out after 15 seconds; the request is then aborted, so
its connection and body are released, and retried.

A `429` or `503` that carries a parseable `Retry-After` (delta-seconds or an
HTTP date) holds that delivery lane (lifecycle, events, or frames) until the
wait ends; the other lanes keep sending. The wait is capped by `maxRetryAfter`,
and by `maxEndingRetryAfter` (never above `maxRetryAfter`) for the lifecycle
lane once the session is ending. A newer value replaces the older wait; a
missing, zero, or unparseable value keeps the normal retry pacing. Held items
stay queued and bounded as above, and a timer resumes the lane when the wait
ends: a held `session_start` goes first, then events and frames, then
`session_end`. `endSession` does not wait for a held lifecycle post. At
dispose, a `session_end` still queued behind a lifecycle wait gets one
immediate attempt that ignores the wait; it is not retried, and events and
frames on a waiting lane are dropped. Starting a new session clears the waits,
so its `session_start` posts at once.

Bounded `capture_diagnostic` events describe delivery problems without image
contents, payloads, or credentials: `collector_frame_upload` (frame upload
failures, evictions, recovery), `collector_request` (the first failed
`/v1/sessions` or `/v1/events/batch` post per outage, with `statusCode` or
`error: timeout | transport`, and its recovery), and `collector_flush` (the
first pass per outage slower than 10 seconds, with `durationMs`, the slowest
`step`, and `stepDurationMs`; the outage ends with a fast pass once nothing
is waiting for a retry: no frame upload, event retry batch, or lifecycle
post).

The sink treats HTTP `202` as accepted. It retries transport failures, `408`,
`429`, and `5xx`; other response codes are dropped. That includes a lifecycle
post such as `user_changed`, so it cannot hold later lifecycle posts, except
`session_start`, which is retried until accepted because uploads wait for its
session id. Retry batches, unsent events, and frames are bounded in memory.
When a bound is exceeded the oldest items are discarded (frames by the
eviction order above), a debug message is printed, and the discarded events
and frames are counted in `TugboatReplay.health.sinks.dropped`
(`health.sinks.pending` counts what is still held, including a request in
flight). A new session or disposing the sink clears the queued events and
frames, and those count as dropped too. Items already in a request stay in
`pending` until that request finishes, and count as dropped only if the
collector leaves them to retry, since a request from the old session is never
retried. These health counts cover the whole process, not one activation:
`accepted` and `dropped` are running totals across `TugboatReplay.activate` /
`deactivate` cycles, and a deactivated session's sink keeps contributing to
`pending` and `dropped` until its last request finishes. Frame evictions emit a `collector_frame_upload` diagnostic with
`result: dropped` when the running count reaches a power of two, and once more
with the final count before `session_end`. Each carries `droppedFrameCount`
and `droppedReferencedFrameCount`.

Collector delivery is best-effort. Bounded in-memory queues retry
temporary failures while the process remains alive. The SDK does not persist
events or frames across process restarts.

Fresh events can continue to flush even while an older retry head remains
blocked. Session epochs prevent an in-flight response from a prior session from
stamping or clearing a newer session's evidence.

## Custom destinations

Custom destinations can be registered through `sinkFactories` on
`TugboatReplayConfig`; the SDK owns one sink instance per capture session. The
sink hub fans each session, event, and frame to every sink and isolates
failures per sink.

## Operational limits

- Collector HTTP delivery stays process-local.
- `activationRequestId` and `captureSessionId` are distinct and both emitted.
- Platform-view / video-texture capture adapters are deferred.
- Disposal requests asynchronous finalization; a force-killed process can lose
  queued or in-flight work.

See [Capture and fingerprint architecture](../design/capture-and-fingerprint.md)
for identity, screenshot, privacy, and lifecycle details.
