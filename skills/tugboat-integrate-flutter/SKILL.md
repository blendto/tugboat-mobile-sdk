---
name: tugboat-integrate-flutter
description: Integrate the Tugboat capture SDK (package:tugboat) into a Flutter app. Covers installing it, mounting it on the app, observing every navigator, naming routes and sheets, replacing an existing session-replay recorder while keeping its privacy masking, and connecting the app's analytics, identity and Dio calls. Use when adding Tugboat to a Flutter app or replacing a session replay with it.
---

# Integrate Tugboat into a Flutter app

Tugboat records masked screenshots, gestures, navigation and app events so a
reader can see what the app showed before and after each interaction. The
integration is done when every screen and sheet has a stable name, every tab
and step change is recorded as an app event, masking is
at least as strict as the app's previous recorder, and the app behaves exactly
as before for its users.

Work in the app's own conventions: read its `AGENTS.md` / `CLAUDE.md`, and
run its lints and checks (including import-boundary checkers). **Minor
refactors** are allowed when they create a **seam**: one place that covers
many call sites, such as an optional `name` parameter on the app's own sheet
helper. Larger restructuring goes in the report as a proposal.

Write Tugboat markers as widgets (`TugboatTag('id', child: …)`,
`TugboatSensitive(child: …)`), which work in every published version.

## 1. Inventory

Read before editing. Record each item with `file:line`, or "none":

- **Platforms** the app builds: `android/`, `ios/`, `web/`, `macos/`,
  `windows/`, `linux/`, and CI build jobs. Tugboat runs on Android and iOS only.
- **Apps**: every `MaterialApp`, `CupertinoApp` and `WidgetsApp`, and which
  one is the main app. Bootstrap, splash and force-upgrade apps stay
  unwrapped.
- **Navigators**: the router package (go_router, auto_route, beamer, plain
  Navigator) and every Navigator: the root, each `ShellRoute`,
  each `StatefulShellBranch`, and each nested `Navigator(` widget.
- **Route names**: how pages get their `RouteSettings.name`; which pages are
  built by a shared helper; every other observer that reads route names
  (for example `PosthogObserver` sends them as `$screen` events), since
  naming a route changes what those observers report.
- **Overlay helpers**: the app's own wrappers around `showModalBottomSheet`,
  `showDialog`, `showGeneralDialog` or custom `PopupRoute`s, with call-site
  counts.
- **Tabs and steps**: tab shells (`StatefulShellRoute.indexedStack`,
  `IndexedStack`, `TabBarView`, `PageView`, bottom navigation) and
  multi-step flows inside one route (wizards, onboarding, `?step=`
  parameters), and the analytics events the app already sends when a tab or
  step changes.
- **Incumbent recorder**: any session replay in `pubspec.yaml` and its setup.
  Known: posthog_flutter (`config.sessionReplay`,
  `sessionReplayConfig.maskAllTexts` / `maskAllImages`, `PostHogMaskWidget`,
  `PostHogUnmaskWidget`), sentry_flutter (`options.replay.sessionSampleRate`
  / `onErrorSampleRate`, `options.privacy.maskAllText` / `maskAllImages`,
  `options.privacy.mask` / `unmask` / `maskCallback`, `SentryMask`,
  `SentryUnmask`). For others, search for
  `replay`, `record`, `mask`, `occlude`, `redact`, `sensitive`. Also list
  the app's own mask helpers, the recorder's gates (consent, feature flag,
  sampling, per-screen exclusions), its lifecycle or crash guards, and any
  `dependency_overrides` or vendored copy of the recorder. Sampling and flags
  can also live outside the code (the recorder's dashboard, remote config):
  list them as questions for the developer.
- **Analytics seam**: the app's analytics facade (the class that wraps
  PostHog, Firebase, Mixpanel, Amplitude, Segment and so on) and its
  track/capture, identify, person-property and reset methods.
- **HTTP**: every `Dio(` and its interceptor order; other HTTP clients.
- **Startup**: what runs before `runApp`, and whether the app draws a first
  frame before initialising SDKs.

Done when every bullet has an answer.

## 2. Install

Run `flutter pub add tugboat`, and `flutter pub add tugboat_dio` if the
app uses Dio. Use `tugboat` 0.12.8 or later: earlier versions could send
some text, images and `TugboatSensitive` regions unmasked. Keep
`tugboat_dio` on the same version as `tugboat`. Requirements: Flutter 3.35+,
Dart 3.9.2+, iOS 15+ (Podfile `platform :ios` and the Xcode deployment
target), Android `minSdk` 21+. Resolve dependency conflicts with the smallest
change and report every constraint you changed.

Done when `flutter pub get` succeeds, `pubspec.lock` resolves `tugboat` to
0.12.8 or later, and, on macOS, `pod install` in `ios/` succeeds.

## 3. Gate to Android and iOS

Put one flag in one file and use it to guard **every** Tugboat call
(wrapper, collector, observers, event hook, identity, Dio interceptor):

```dart
import 'package:flutter/foundation.dart';

final bool tugboatSupported = !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);
```

On other platforms the app stays exactly as it was. If the app builds for
web or desktop, say so in the report: those builds are not captured.

Done when no Tugboat call can run with `tugboatSupported` false.

## 4. Mount on the main app

Mount `TugboatReplay.wrapApp` in the main app's `builder`, which lets Tugboat
observe `Localizations`. If it must sit above `Localizations`, call
`TugboatReplay.setLocale`.

Where it goes inside `builder` depends on activation:

- **Always on** (`enabled: true`): wrap the app's existing builder output, so
  the app's own frames, themes and insets are inside the capture:

  ```dart
  builder: (context, child) {
    final app = ExistingWrappers(child: child!); // whatever the app had
    return tugboatSupported
        ? TugboatReplay.wrapApp(child: app, config: tugboatConfig)
        : app;
  },
  ```

- **Gated** (`enabled: false` plus `activate()`): every activation change
  rebuilds the widgets between `wrapApp` and the Navigator and resets their
  state. Wrap `child` directly, keep the app's own builder wrappers outside,
  and report that what they draw is not captured:

  ```dart
  builder: (context, child) {
    final navigator = tugboatSupported
        ? TugboatReplay.wrapApp(child: child!, config: tugboatConfig)
        : child!;
    return ExistingWrappers(child: navigator);
  },
  ```

Build `tugboatConfig` once:

- **Token**: take it from the app's existing config mechanism (env file,
  `--dart-define`, remote config). Without one, ask the developer. If none
  comes, wire everything with capture off and put the missing token first
  in the report.
- **Collector**: `await TugboatCollectorHost.fromPlatform(baseUrl: url, apiKey: token)`;
  the URL is required (the SDK has no default collector), so take it from the
  same config as the token and treat a missing one like a missing token.
  Call it after `WidgetsFlutterBinding.ensureInitialized()`, inside
  `try`/`catch`.
  It reads local device info and writes an installation ID, with no network
  call, so await it with no timeout. Capture reads the config once, when the
  wrapped app mounts, and never picks up a collector that arrives later, so
  the main app mounts only after this result. If the app draws a bootstrap
  or splash app first, await it there, before switching to the main app.
  Uploads never block startup: events and frames queue in memory (bounded;
  a long outage drops the oldest).
- **Recording**: Tugboat is *recording* on a launch when `tugboatSupported`
  is true and the collector was built. Keep that as one value
  (`tugboatRecording`); step 7 depends on it. With no token or a failed
  collector, use `enabled: false` with no activation.
- **Activation**: if the incumbent recorder was gated (consent, feature
  flag, sampling), set `enabled: false` and call
  `TugboatReplay.activate(activationRequestId: …)` /
  `TugboatReplay.deactivate()` from the same gate, only when
  `tugboatRecording` is true: `activate()` starts capture even without a
  collector. The gate keeps driving the incumbent on other launches.
  Activation changes are for rare events like consent, never per screen.
  Otherwise `enabled: true`.
- **Masking**: `screenshotMaskLevel` from step 7.

Done when the app builds, only the main app is wrapped, and a missing token
or collector failure leaves the app running with capture off.

## 5. Observe every navigator

- Root Navigator: `TugboatReplay.navigatorObserver` (in `GoRouter(observers:)`
  or `MaterialApp(navigatorObservers:)`), next to the existing observers.
- Every other Navigator from the inventory: its own
  `TugboatReplay.createNavigatorObserver()`, created once (in the router's
  setup, not in a `build` method): `StatefulShellBranch(observers:)`,
  `ShellRoute(observers:)`, `Navigator(observers:)`. If branches are
  declared in many places, add one helper that attaches the observer.

Done when each Navigator in the inventory has exactly one Tugboat observer.

## 6. Name routes and sheets

Tugboat records `route.settings.name`. An unnamed route is recorded by its
Dart type, which no reader can use. A name is a **template**: `/orders/:id`,
never `/orders/42`; no IDs, emails, query values or translated text.
Before naming or renaming a route, check the observers listed in the
inventory: a new name changes what they report, so list each affected
observer in the report.

- **go_router**: pages from `builder:` are named `state.name ?? state.path`,
  and for a sub-route `state.path` is only its own segment (`:id`). Pages
  from `pageBuilder:` have no name unless one is passed. Where the app builds
  pages in a shared helper, pass `name: state.fullPath`. Report unnamed or
  segment-only routes elsewhere rather than converting `builder` to
  `pageBuilder`.
- **Plain Navigator**: `RouteSettings(name: '/orders/detail')` on each push in
  the key flows.
- **Sheets and dialogs**: pass `routeSettings: RouteSettings(name: …)` to
  `showDialog` / `showModalBottomSheet`. If the app has its own helper, add
  an optional `String? name` that defaults to null and forwards to the
  route's settings, then name the call sites in the key flows (sign-up, log-in,
  onboarding, purchase, each tab's primary action). Report the count of
  call sites left unnamed.
- **Tabs and steps inside one route**: switching back to an already-visited
  tab, or moving between steps on one route, records no `route_change`, and
  this version has no way to name them. The app's own tab and step analytics
  events reach the session through the event hook (step 8). If the app sends
  none, list those tabs and steps in the report.

Done when every route helper and overlay helper in the inventory is named, or
listed in the report with the reason it is not, and every tab shell and step
flow is covered by an analytics event or listed in the report.

## 7. Replace the incumbent recorder and keep its privacy

Run one recorder per session. On launches where Tugboat is *recording*
(step 4), turn off the incumbent's replay only (`sessionReplay = false`,
replay sample rates to 0). On every other launch (web, desktop, no token,
collector failure) the incumbent records exactly as before, so set its
replay from `tugboatRecording`. If the incumbent starts before the collector
result (Sentry's `appRunner`, PostHog auto-init from `AndroidManifest.xml` or
`Info.plist`), await the same collector future in its options callback
where that callback can be async (Sentry's can), or move its start after the
result; if neither works, stop and ask the developer. Its analytics, surveys, error tracking and
screenshots-on-error stay on every launch.

Carry its privacy over:

| Incumbent | Tugboat |
| --- | --- |
| Masks all text and images (the default for PostHog and Sentry) | `screenshotMaskLevel: TugboatScreenshotMaskLevel.allTextAndMedia` (Tugboat's default) |
| Masks text, shows images | `TugboatScreenshotMaskLevel.allText` |
| Shows text and images (`maskAllTexts = false` and `maskAllImages = false`, or `maskAllText = false` and `maskAllImages = false`) | `TugboatScreenshotMaskLevel.sensitiveInputsOnly` (PostHog still masks password, email, phone, name, address and autofill inputs) |
| Shows text, masks images | `allTextAndMedia`, and report the choice |
| Per-widget mask (`PostHogMaskWidget`, `SentryMask`, `options.privacy.mask<T>()` or `maskCallback<T>()`) | `TugboatSensitive` around the same subtree |
| Per-widget unmask (`PostHogUnmaskWidget`, `SentryUnmask`, `options.privacy.unmask<T>()`) | No equivalent: stays masked; report it |
| Screen excluded from recording | `TugboatSensitive` around that screen's body |

- Route every mask site through one mask helper (the app's own, or a new
  one) and move direct recorder-mask call sites onto it. The helper always
  applies the incumbent's mask, and nests `TugboatSensitive` inside it when
  `tugboatSupported`. Each mask does nothing while its recorder is off, so
  both stay on every launch, and the incumbent's mask keeps covering its
  other features (Sentry applies `SentryMask` to error screenshots).
- Under `sensitiveInputsOnly`, also wrap one-time-code and payment fields in
  `TugboatSensitive`, and list free-text inputs where users write personal
  content (chat, journal, notes, search) for the developer to decide.
- The incumbent's gates also drive Tugboat activation (step 4); keep them
  on the incumbent.
- Leave the incumbent's lifecycle or crash guards and its vendored copies or
  `dependency_overrides` in place, and list each one in the report with
  the reason it was added.

Done when the incumbent's replay is off on *recording* launches and
unchanged on every other launch, every mask site from the inventory goes
through the helper, and the mask level is set.

## 8. Connect analytics, identity and network

Make each change once, in the facade or client, never per screen:

- **Events**: create one hook,
  `TugboatReplay.eventHook(source: 'analytics', parameterPolicy: …)`, and
  call `record(name, parameters: props)` in the facade's track/capture
  method, after the app's own filtering. This includes the tab and step
  events from step 6. Pick the policy by what the facade does to values:
  - It removes or rewrites every unsafe value: `TugboatParameterPolicy.allowAll`.
  - It filters by key name only (a blocklist), or not at all: values are
    unchecked, so use `TugboatParameterPolicy.allowList({...})`. List the
    keys whose values are never user content, including number and boolean
    keys such as tab indexes, counts and flags, which an allow-list
    otherwise drops. Use `TugboatParameterPolicy.namesOnly` if no key is
    safe.
- **Identity**: identify → `TugboatReplay.setUserId(id)`; reset or sign-out
  → `TugboatReplay.setUserId(null)` and `TugboatReplay.setTraits({})`, so
  the previous user's traits do not carry over. Send person properties the app already
  sends as a full snapshot with `TugboatReplay.setTraits({...})`, leaving out
  anything personal.
- **Dio**: on the main client, after the auth, retry and cache
  interceptors:

  ```dart
  TugboatDioInterceptor.install(
    dio,
    routeResolver: tugboatRouteFor,
    errorBodyUrls: const [],
  );
  ```

  `routeResolver` names each request. Real paths carry IDs, tokens and
  user text (`/orders/8f3a2c91-…`), so name every request by one rule that
  keeps plain words and replaces every other segment with `:id`. Never use a
  table of known endpoints, which silently drops every endpoint added later:

  ```dart
  // Static segments that are not plain words, from the app's API paths.
  const _staticSegments = <String>{}; // e.g. {'oauth2', '2fa'}

  // A plain word, or an API version (v1, v2).
  final _word = RegExp(r'^([a-z_-]+|v\d+)$', caseSensitive: false);

  String tugboatRouteFor(RequestOptions request) {
    final path = request.uri.path; // no query or fragment
    if (path.isEmpty) return '/';
    return path
        .split('/')
        .map((s) => s.isEmpty || _staticSegments.contains(s) ||
            _word.hasMatch(s) ? s : ':id')
        .join('/');
  }
  ```

  Anything with a digit, dot, `@`, `%` or other symbol becomes `:id`, which
  also keeps the route valid (Tugboat drops routes containing `%`). Check
  the rule against every path in the app's API client:
  - a static segment that becomes `:id` (`oauth2`, `2fa`) goes in
    `_staticSegments`;
  - a parameter that can hold personal plain words (username, name slug)
    stays as written, so add a rule mapping that position to `:id`. Leave
    other word-like parameters (content slugs, keys) as they are: they only
    split grouping. Positions holding IDs need no rule.

  Unit-test the resolver with real paths from the API client.

  `errorBodyUrls: const []` keeps metadata only (the default
  keeps every error body). Allow error bodies only for endpoints whose
  errors carry no personal data. Report other HTTP clients instead of
  instrumenting them.

Done when the facade, sign-in/out path and main Dio client each have one
Tugboat call site.

## 9. Verify

1. Run the app's analyze, tests and custom checks. Also run
   `flutter build web` when the app has a web target, to confirm the gate.
   `flutter test` reports `defaultTargetPlatform` as Android, so
   `tugboatSupported` is true in widget tests: tests must pass with no token
   (capture off).
2. Run on an Android or iOS device or simulator. Open a pushed screen, switch
   tabs, open a sheet and step through onboarding. Tab and step changes show
   up as app events, not `route_change`. In
   `TugboatReplay.controller?.session` (debugger or a temporary log),
   confirm `route_change` events carry the expected template names with
   `routeNamed: true`, and that `interaction` events and frames appear. Check
   `TugboatReplay.health` for capture failures.
3. Open a few frames where the masked screens appear and confirm the masking matches step 7.
   Platform views (WebView, maps), video textures and shaders may appear
   blank; note them.
4. With a collector, run a debug build with
   `--dart-define=TUGBOAT_HTTP_PROOF=true` and confirm `TUGBOAT_HTTP` log
   lines for `POST /v1/sessions`, `/v1/events/batch` and `/v1/frames`.
5. Remove temporary logs.

If a device run is impossible, say so and report the strongest check that
did run.

## 10. Report

Reply with:

- **Inventory**: the step 1 list with `file:line`.
- **Changed files**, one line each on why.
- **Decisions and defaults**: mask level, activation gate, event parameter
  policy, error-body retention, collector token source.
- **For the developer**: a missing token, platforms not captured (web,
  desktop), incumbent sampling or flags kept outside the code, free-text
  inputs left unmasked, unmask areas that stay masked, routes, sheets and
  HTTP clients left unnamed or uninstrumented, word-like personal path
  segments mapped by hand, incumbent guards and overrides left in place,
  likely blank areas, and any refactor proposed but not made.
- **Verification**: what ran and what it showed.

## Reference

- [README](https://pub.dev/packages/tugboat) and
  [Dart API](https://pub.dev/documentation/tugboat/latest/tugboat/)
- [Collector setup](https://github.com/blendto/tugboat-flutter/blob/main/docs/integration/collector.md)
- [Privacy pipeline](https://github.com/blendto/tugboat-flutter/blob/main/docs/privacy/pipeline.md)
- [Dio adapter](https://pub.dev/packages/tugboat_dio)
