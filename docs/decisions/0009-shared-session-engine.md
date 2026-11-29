# ADR 0009: Shared session engine for all adapters

Status: Accepted (2026-11-26)
Date: 2026-10-08
Amended: 2026-11-26 (see "Amendment: external review"), 2026-11-29 (see "Amendment: React Native identity")

## Context

Tugboat will ship full capture SDKs for native Android (Views, Compose),
native iOS (UIKit, SwiftUI), and React Native, not only the Flutter
adapter. Today the native runtimes are pixel pipelines for the Flutter
engine surface. Everything else — session model, interaction transactions,
frame dedup, collector mapping, batching, flush, delivery-gap accounting,
health — is about 8k lines of Dart inside `package:tugboat`, and it is the
part that changes most often (0.10.8 dedup, 0.10.9 delivery gaps).
Porting it to Kotlin and Swift would mean every engine change ships three
times and drifts.

Target identity cannot be shared: each UI toolkit has its own tree, so
canonicalization is per toolkit regardless of where the engine lives.

## Decision

Split every SDK into four layers:

| Layer | Owns | Implemented |
| --- | --- | --- |
| Session engine | Session model, event sequencing, interaction transactions, frame dedup decisions, collector record mapping and serialization, batching and delivery-gap policy, fingerprint hashing of supplied identity parts | Once, in the C++ core behind a versioned C ABI |
| Platform host | Threads, timers, lifecycle and launch signals, durable outbox, HTTP and WebSocket I/O, device metadata | Kotlin and Swift only, for every adapter |
| Toolkit adapter | Canonical identity parts, route key, mask geometry, input hit-testing | Per toolkit: Flutter, View, Compose, UIKit, SwiftUI, React Native |
| Pixel runtime | Surface capture, mask fill, dHash, JPEG, SHA-256 | Existing core and platform runtimes |

The session engine is single-threaded and performs no I/O. The host drives
it through one serialized queue; the engine returns records and effect
requests (send this batch, schedule a flush) for the host to execute. This
keeps the existing invariant that capture and sink failures never reach the
host app, and makes the engine testable without a device.

The platform host is native for every adapter, including Flutter and
React Native. Process lifecycle, launch source, exit reasons, and
background-capable delivery are only reliable from the OS layer, and one
host per OS gives hybrid apps (native screens hosting Flutter or RN views)
one session and one outbox. The outbox persists to disk so evidence
survives process death within its bounds.

The Flutter adapter moves onto the engine. Dart keeps only the Flutter
toolkit adapter (anchor resolution, masks, pointer and scroll input,
navigator events) and forwards its facts to the native host;
`TugboatReplayController` is decomposed accordingly and the Dart HTTP and
WebSocket sinks retire.

React Native resolves target identity natively, by hit-testing the native
views on each OS, with one React Native path grammar shared by the Android
and iOS hosts (see "Amendment: React Native identity"). JavaScript sends
navigation facts, the route key and small hints where native views carry no
data (list row index, `<Tugboat.Tag>` ids); it never computes or hashes identity. JavaScript
also sends mask rectangles to native. Raw pixels, the engine, and transport
stay native; raw pixels never enter JavaScript.

Anchors gain a `toolkit` field (`flutter`, `view`, `compose`, `uikit`,
`swiftui`, `react-native`). It is not a hash input, so existing Flutter
fingerprints are unchanged. Consumers namespace identity by build metadata,
`fingerprintSchemaVersion`, and `toolkit`.

Cross-language golden fixtures (event inputs to expected collector records,
identity parts to fingerprints) are the conformance gate for the engine and
every adapter.

## Considered options

- **Port per platform** (Kotlin and Swift engines beside Dart). Fastest to
  start; three implementations of a fast-moving contract held together
  only by fixtures.
- **Kotlin Multiplatform.** Because every adapter reaches the engine
  through a native host, KMP could also serve Flutter and RN. Rejected
  because it adds a Kotlin/Native runtime and toolchain to every iOS app
  and a second packaging story beside the C++ core that both runtimes
  already ship (ADR 0002). Revisit if the engine grows I/O or concurrency
  that C++ makes costly.
- **Rust behind a C ABI.** Better ergonomics for JSON and state machines,
  but a second native toolchain. ADR 0002 already allows Rust to replace
  core internals later without changing the ABI.

## Consequences

- The C ABI grows from pixel processing into the session contract. It
  becomes the main compatibility boundary, and ABI changes are contract
  changes in the sense of `AGENTS.md`.
- The engine ships inside the platform runtimes; adapters still never
  compile the core (ADR 0003). Engine changes bump the runtime and then
  each adapter, so the compatibility table carries more weight than under
  ADR 0008.
- The adapter-to-host seam (Pigeon for Flutter, the RN bridge for
  JavaScript) carries every pointer, scroll, navigation, and anchor fact.
  It is batched and asynchronous and stays off the UI thread's critical
  path.
- `package:tugboat` host tests need the core built for the host OS, or an
  engine fake behind the adapter-to-host seam.
- Public Dart extension points keep working: `TugboatCaptureSinkFactory`
  sinks receive engine records forwarded from the host, and `tugboat_dio`
  submits network evidence to the host instead of the Dart controller.
- The native host outlives a Flutter hot restart or a recreated RN bridge;
  the adapter must re-attach to, or explicitly end, the running session.
- A persistent outbox changes sink behavior (in-memory queues no longer
  vanish on process death). It is a contract change and needs its own
  bounds, retention, and privacy rules before it ships.
- Native SDKs are new artifacts distinct from `capture-runtime` and
  `TugboatCaptureRuntime`, which stay pixel-only. Coordinates are decided
  when the first native SDK is scheduled.
- `docs/design/capture-and-fingerprint.md` gains one canonicalization
  section per toolkit; the hash function and confidence levels stay shared.
- Hybrid apps produce anchors from more than one toolkit in one session;
  the `toolkit` field keeps them separable.
- Evidence the native host enables — launch source, exit reason, OS-level
  network, system events, transition performance — reaches Flutter and RN
  apps too. Each new event type is opt-in until the collector accepts it.

## Amendment: external review (2026-11-26)

We checked this decision against how established mobile session-replay and
error-reporting SDKs are built, mostly from their public documentation.
Each finding below was checked by several independent reviewers. The
decision stands. This section records what the review confirmed, what it
could not confirm, and the rules it adds.

### What the review confirmed

- **Screenshots, masked before encoding.** Mobile replay SDKs record
  screenshots. One that offered wireframe replay removed it from its native
  SDKs and now always records masked screenshots, because Compose screens
  showed up as empty boxes under wireframe. The pixel runtime stays a core
  layer.
- **Masking on the device, everything masked by default.** The SDKs we
  reviewed mask text, images, inputs and web views by default, and none
  sends masked content off the device.
- **Masking APIs that suit each toolkit.** The SDKs we reviewed give
  Compose, SwiftUI, Flutter and React Native their own masking API over one
  privacy model. At least one ships Compose support as a separate package
  that plugs into its core.
- **A short snapshot on the UI thread, everything else elsewhere.** One SDK
  reports about 3 ms per capture on the UI thread, with all processing on a
  background thread. That is the vendor's own figure.
- **Golden fixtures in a neutral format.** Our `conformance/` suite already
  follows this pattern. It is also what makes replacing engine internals
  (for example with Rust) behind the same C ABI safe.

### What the review could not confirm

- **A shared core is uncommon.** The SDKs whose internals are documented
  ship one native SDK per OS and wrap it for Flutter and React Native. The
  only shared-core example found is a Rust core described publicly in 2020.
  Our reason for a shared engine, that one contract shipped three times
  will drift, is our own. This review neither supports nor refutes it.
- **Kotlin Multiplatform and Rust.** No verified evidence covered binary
  size, startup cost or toolchain cost. Rejecting them rests on the
  reasoning above. We measure our own release size and cold-start cost per
  ABI and per architecture before the first public native release, and
  revisit this choice if the numbers call for it.

### Rules this amendment adds

1. **One privacy model, a masking API per toolkit.** The masking levels and
   how an override inherits from the nearest ancestor are defined once, as
   a contract shared by every adapter. Each toolkit exposes it through its
   own idioms: a modifier in Compose, a view modifier in SwiftUI, a widget
   in Flutter, a component in React Native. An adapter that cannot place a
   mask masks more, never less.
2. **A time budget on the UI thread.** Each adapter's work on the UI thread
   per capture and per input event has a stated budget, held by a benchmark
   in that adapter's tests. Everything past the snapshot runs on the host's
   threads.
3. **Consent states in the outbox.** The host outbox supports three states:
   not granted (nothing is written to disk), pending (written to an area
   that is never uploaded), and granted (uploadable). Moving from pending
   to granted makes pending data uploadable, and moving to not granted
   deletes it. This is separate from activation (`activate` / `deactivate`):
   activation decides whether a session runs, and consent decides whether
   its evidence may be stored or sent. Whether outbox files are encrypted
   at rest is decided before the outbox is on by default. This is a sink
   behaviour change.
4. **React Native masks keep a native view and fail closed.** The React
   Native mask component (`<Tugboat.Sensitive>`) is a native view of its own
   class, which React Native's view flattening never removes (it flattens
   plain views only; `collapsable={false}` is belt and braces). Flattening
   could otherwise remove a mask view from the native hierarchy and expose
   what it covered. JavaScript sends a mark, an id; native reads the mask's
   rectangles from that view at draw time, never from JavaScript. This is
   the New Architecture (Fabric) only, the only architecture React Native
   0.82 and later has. A mark that cannot be placed masks more, never less:
   the element, then the React root view, then the whole frame. A mark is
   missing when JavaScript expects an id and no native instance was ever
   created for it; a view that was created and has since been detached draws
   nothing and is not missing. A React Native version the adapter is not
   tested on, and a native view it cannot classify, mask the React root view
   whole, and so does any React Native content presented outside it in the
   same window (an iOS `Modal`). The mark follows the native tree: a `Modal`
   rendered inside a `Sensitive` is not covered by it. Device tests run with Fabric on and check,
   in the captured frame, that masked regions are masked.
5. **Flutter reaches the engine through the host.** The Dart adapter talks
   to the native host through Pigeon, never to the engine or the pixel
   runtime through `dart:ffi`. iOS release builds can strip the symbols
   that FFI needs, so an FFI path would force apps to change their strip
   settings. If a direct FFI path is ever added, the exported symbols are
   guaranteed and CI builds and runs an iOS release archive.
6. **Toolkit adapters ship as optional artifacts.** Compose, Views, UIKit,
   SwiftUI and the HTTP-client adapters are separate packages that register
   with the host. An app pulls in only the toolkits it uses.
7. **Crash-time code never runs in the engine.** Errors that a framework
   reports to the app (Dart, Kotlin, Swift, JavaScript) are ordinary
   evidence that goes through the engine. A fatal crash is reported by the
   host on the next launch, from the OS exit-reason APIs:
   `ApplicationExitInfo` on Android, with the session id stored through
   `setProcessStateSummary`, and MetricKit on iOS. If an in-process crash
   handler is ever added, it is a separate, minimal C module that follows
   async-signal-safe rules, chains to existing handlers, leaves the OS crash
   report intact, and is off by default. Error and crash reporting gets its
   own ADR.

### Sources

The vendor-by-vendor review is kept outside this repository. Platform
references:

- Android `ApplicationExitInfo`:
  https://developer.android.com/reference/android/app/ApplicationExitInfo
- Apple Developer Forums, guidance on in-process crash reporters:
  https://developer.apple.com/forums/thread/113742

## Amendment: React Native identity (2026-11-29)

Contract change. Awaiting user sign-off (BLE-731). Decided in BLE-726;
evidence in
[the tap-identity write-up](../../internal/docs/plans/2026-11-29-rn-tap-identity-native-vs-js.md).

### What changes

The original text said React Native computes target identity in JavaScript
from the React tree, "so an RN app's iOS and Android builds produce the same
fingerprints". That sentence is replaced by:

> React Native resolves target identity by **native hit-testing** on both
> OSes, with **one React Native path grammar** shared by the Android and iOS
> hosts. For identity, JavaScript supplies the route key, the list-index
> hint and `<Tugboat.Tag>` ids only.
> **Cross-OS fingerprint equality is best effort**, not a guarantee and not a
> release gate.

The grammar is specified in
[Capture and fingerprint: React Native canonicalization](../design/capture-and-fingerprint.md#react-native-canonicalization).

### Why

- **The cross-OS guarantee has no consumer that needs it.** Context Graph keeps
  one app id per platform, Atlas corpora and manifest aliases are keyed by
  platform, and the dashboard works per session. The only cross-OS path is
  Atlas's fallback to a sibling platform's corpus, which matches by
  normalized canonical path first and caps confidence below an exact-build
  match. Equality helps that fallback; nothing breaks without it.
  `tagFingerprint` is read by no consumer today, so it is not the cross-OS
  claim either.
- **The evidence is thin.** The Android numbers come from our sample app (29
  controls); iOS is unmeasured, which is why rule 2 below gates the release.
  Path matching by screen class downstream has nothing to match in a React
  Native path (role tokens only), as for Android Views today.
- **Stability across builds on one platform matters more.** Manifest
  revisions and dashboard findings key on the fingerprint. The measured
  native identity was stable (32 of 32 steps over 3 launches and React
  Native 0.87 and 0.88, Android, no `testID`).
- **JavaScript identity is expensive.** It depends on private React
  internals, holds the native `up` on the touch path, needs a FlashList
  branch and a canary per React Native release, and costs an estimated 3 to
  5 engineer-weeks, against about 1.5 for native identity with fixes.

### What stays the same

- The hash, `fingerprintParts` and confidence tiers are shared and owned by
  the engine. Anchors carry `toolkit: "react-native"`, still not a hash input.
- JavaScript never sees raw pixels and never hashes.
- Navigation facts stay in JavaScript, and the route key is the same string
  on both OSes (BLE-687).

### Rules this amendment adds

1. **One grammar, two hosts.** The Android and Swift hosts emit the same
   portable role tokens and segment forms for React Native views. Where the
   two OSes keep the same set of views, the structural fingerprint is equal.
   Where they do not, it is not, and that is not a defect.
2. **iOS must resolve taps without `testID`.** For 0.1.0 the Swift host treats a
   React Native view that is an accessibility element as a `Pressable`, and
   resolves the target by the design doc's target rule (nearest `Pressable`,
   `TextInput` or `Switch` at or above the hit view). A measurement on a
   simulator and a device with the no-`testID` script gates the release. If
   under about 90%
   of control taps resolve after that rule, JavaScript identity is reopened.
3. **`testID` is in the path by default and carries no user data.** The path
   leaves the device in clear. A data-derived filter and the
   `identity.testIdInPath` switch ship in 0.1.0.
4. **Reopen JavaScript identity only if** iOS fails rule 2, or the product
   decides Atlas must serve one OS from the other's corpus at exact-match grade
   for unnamed controls.
5. **Network is recorded natively in React Native** (BLE-671): by the OkHttp
   client factory on Android and `TugboatHTTPRequestHandler` on iOS, not by a
   JavaScript wrapper. JavaScript sends only the `networkRoutes` patterns, which
   native code applies.
