# Native capture contracts

Status: accepted for the Android CPU beta
Date: 2026-08-31

This file is the behavioral spec for native CPU capture. Dart pipeline
narrative stays in
[capture-and-fingerprint.md](../design/capture-and-fingerprint.md).
Stage *names* stay in
[cpu-capture-baseline.md](../performance/cpu-capture-baseline.md).
ADRs record *why*, not a second copy of these rules.

Stop implementation if:

- Raw pixels can cross into Dart before masking
- A failure can publish an unmasked frame
- Native and Flutter paths can publish the same capture twice
- Native capture cannot keep current session and frame semantics

## Threat model

In scope: a compromised Dart isolate or plugin channel that wants unmasked
pixels; logs and crash reporters; a failed native attempt that still
publishes; a retry that publishes native and Flutter together; coordinate
mistakes that leave private widgets unmasked.

Out of scope: a compromised OS, DRM bypass, and permissioned system-wide
recording (`MediaProjection`, ScreenCaptureKit).

## Request

Dart allocates a monotonic `requestId` (`uint64`) per plugin instance.
Native is a FIFO of one in-flight capture. Different buffers are not
processed in parallel. On Android, `capture(view, …)` and
`capture(window, …)` share that one queue and one pipeline; only the
`PixelCopy` source differs.

| Field | Type | Rule |
| --- | --- | --- |
| `requestId` | uint64 | Dart-owned. Stale ids are ignored: no publish, no fallback. |
| `pixelWidth`, `pixelHeight` | int | Exact bitmap size. Equals the Dart capturer’s scaled size for this request (`capturePixelRatio`, max bounds, degraded scale). Native must not PixelCopy device pixels and hash that. |
| `force` | bool | When true, do not dHash-skip. Required so interaction frames keep session semantics. |
| `lastDHash` | 64-char `'0'/'1'` or empty | Same encoding as `computeDHashFromRgba`. Empty means “no previous”. |
| `masks` | list of `{x,y,width,height}` | Normalized CaptureBoundary local space; on window capture, the window's decor view. See Masks. |

Capture scale stays Dart-owned. If the runtime cannot map CaptureBoundary
space onto the PixelCopy bitmap, status `processingFailed` and Flutter
fallback — do not encode.

## Result

| Field | Type | Rule |
| --- | --- | --- |
| `requestId` | uint64 | Echo. Mismatch → ignore. |
| `status` | enum | Closed list below. |
| `coverage` | enum | Closed list below. Absent on non-ok / non-skip statuses. |
| `jpeg` | bytes | Masked JPEG only. Empty on `skippedByDHash`. Never raw pixels. |
| `width`, `height` | int | Bitmap pixels. |
| `dHash` | 64-char `'0'/'1'` or empty | Bit-for-bit with `sdks/flutter/packages/tugboat/lib/src/perceptual_hash.dart` on the masked RGBA buffer. |
| `contentHash` | lowercase hex SHA-256 of JPEG | Empty on skip. |
| `timings` | int microseconds | Stages in the clock table. Missing keys are zero. |
| `renderMode` | `surfaceView` / `textureView` / `hybrid` / `unknown` | Diagnostic only. Always `unknown` on window captures. |
| `incomplete` | bool | Only meaningful for `viewHierarchy`. |

The runtime does not retain JPEG or bitmap after the reply. Dart owns
`session.frameBytes` as today.

`dHash` skip uses Hamming ≤ `dHashMatchDistance` (2) unless `force`.
dHash is defined on RGBA. BGRA8888 is *sampled* as R,G,B from the BGRA
layout; the core does not physically swizzle the buffer, so a platform
JPEG encoder still sees native channel order. The core does not infer
`Bitmap.Config`; the runtime declares RGBA8888 or BGRA8888 on the ABI call.

Invalid buffers (zero size, bad stride, overflow, over limit) are
`processingFailed`. Do not clamp silently — silent clamp plus mask clip
can leave an unmasked strip.

C++ core numeric limits (`tb_image_core.h`):

- width and height in `1..8192`
- `width * height` ≤ `16_777_216`
- `stride_bytes >= width * 4`, and `stride_bytes * height` must not overflow
  `uint64`
- formats: `RGBA8888`, `BGRA8888` only

The runtime maps every core failure status onto `processingFailed`.

## Masks

Fill color `(0x1a, 0x1a, 0x1a, 0xff)` matches `_maskFillR/G/B/A` in
`screenshot_encode.dart`. Fills run on the raw buffer before dHash and
before JPEG, including on dHash-skip paths. There is no encode-then-cover
path.

Flutter discovers masks from the widget tree in **CaptureBoundary local
space** (same origin as today’s mask walk) and sends normalized rects:
`x,y ∈ [0, 1]`, `width,height ∈ (0, 1]`. Empty or non-positive sizes are
dropped before conversion.

Flutter walks for masks in Dart, before the platform-channel round trip to
the host, so the rects describe the Flutter frame drawn when the request is
sent. The host copies later. If the boundary repaints in between (a scroll,
an animation, a route change), the copy can show content the rects do not
cover. The Dart pixel source reads the boundary's paint signature
(`tugboatSubtreePaintSignature`: the identity of every retained picture,
and every transform, opacity and offset in the layer tree under the
boundary) in the same synchronous turn as the mask walk and again after
each await (the capabilities query and the capture reply). When it changed,
or cannot be read, the capture fails closed as `maskFailed`: the native
frame is not published, and the Flutter fallback is not used either,
because it would read the newer layers with the same rects. A frame that
repaints nothing under the boundary does not change the signature. A
`cancelled` or `disposed` reply stays cancelled. Before 0.13.4 the copy was
published (BLE-690). Content that repaints on every frame (a scroll in
progress, a spinner) therefore yields no native frame until it settles.

The runtime maps CaptureBoundary local space onto the PixelCopy bitmap
(boundary origin in view pixels × scale to `pixelWidth`/`pixelHeight`).
Then, privacy-expanding, same as `applyMaskRectsInPlace`:

```text
left   = floor(x * w)
top    = floor(y * h)
right  = ceil((x + width) * w)
bottom = ceil((y + height) * h)
clip to [0, w] × [0, h]
drop if right <= left or bottom <= top
```

C ABI rectangles are inclusive-start exclusive-end integers. Overlaps stay
opaque. Never round toward unmasking. A wrong origin is a privacy failure.

On Android window capture (`windowComposite`), the mask space is the
window's decor view, which is the area `PixelCopy.request(Window, …)`
copies. Callers normalize rects against the decor view's width and height.
The mapping rule above is unchanged.

With a `WindowMaskSupplier` (`capture(window, request, masks, onComplete)`),
masks are evaluated on the main thread for the frame being copied: the
supplier runs in the same main-thread task as `PixelCopy.request`, after the
committed-frame wait and the `FLAG_SECURE` re-check, and its masks replace
`request.masks`. Layout that moves between the request and the copy
(scrolling, animations, an IME resize) therefore cannot move content out of
its mask. A supplier that throws, or reports `wholeFrame`, masks the whole
frame. `CaptureResult.maskSnapshot` returns what was applied.

The native SDK adapters (Android Views, Compose, SwiftUI) build these rects
from their mask sources. A developer `tugboatSensitive` mark adds the
marked view's bounds (Views and Compose: also each view or semantics node
laid out inside it that lies outside them) in every mask mode, during the
same synchronous mask walk. The Compose mark adds no semantics node. It
only adds rects, never removes one, and is not an identity input
([tagging](../integration/tagging.md#sensitive-content-always-masked)).

## Privacy model

One model, written once here. Every toolkit adapter maps its own API onto
it ([ADR 0009](../decisions/0009-shared-session-engine.md), amendment rule
1). The model decides *what is masked*. Masks are always filled on the
device, before encoding, as in [Masks](#masks).

### Dimensions

What a mask can cover. A level (below) selects dimensions for the whole
capture; an override selects them for one subtree.

| Dimension | Covers |
| --- | --- |
| `text` | Rendered text and editable fields, including secure inputs |
| `media` | Images, video, and surfaces the SDK cannot see into (web views, `SurfaceView`, `TextureView`, interop hosts, renderers) |
| `region` | The whole box of a subtree, whatever it draws |

Other vendors' models use four dimensions (text and input, images, touch,
hide). Mapping: text and input is `text`; images is `media`; hide is
`region` (a `sensitive` override); touch is not a mask dimension: a mask hides
pixels only. A `sensitive` region also redacts the gestures that start inside
it ([Gestures inside a sensitive region](#gestures-inside-a-sensitive-region)),
and what that leaves is under [Accepted residuals](#accepted-residuals). There
is no separate hide dimension: a fill hides, and no adapter removes a view from
the app.

### Levels

`MaskLevel` is the session-wide default. Every adapter holds it as an
enum, and its names equal the Dart `TugboatScreenshotMaskLevel` names. The
level is host configuration, not part of any wire message.

| Level | Dimensions masked |
| --- | --- |
| `explicitOnly` | none (overrides still apply) |
| `allTextAndMedia` | `text`, `media`. **The default.** |
| `allText` | `text` |
| `allTextExceptActionable` | secure inputs, and `text` not inside an actionable control |
| `sensitiveInputsOnly` | secure inputs |
| `nonAssetImagesOnly` | secure inputs, and images that are not bundled assets |

Two terms, defined for every toolkit:

- **Secure input**: an editable text field that obscures its value
  (a password field), or whose input type is email address, phone number or
  visible password. This is Flutter's rule (`tugboatIsSensitiveInput`). A
  toolkit with no such input type reads only the obscured flag.
- **Bundled asset**: an image whose source is compiled into the app
  bundle and resolved through the toolkit's own asset mechanism (a Flutter
  `AssetImage`, an Android drawable resource, an Apple asset catalog or
  bundle image, a React Native `require()` of a local file). An image from
  a URI, a file path, memory or the network is not a bundled asset. An image
  whose source cannot be told is not a bundled asset.

Outside Flutter, three levels are implemented, on Android and iOS:
`allTextAndMedia` (the default), `allText` and `sensitiveInputsOnly`. The Kotlin
`MaskLevel` enum, the Swift `TugboatConfig.MaskLevel` enum and React Native's
`maskLevel` have those three. A new level reaches a native SDK only through a
contract change that names it here first.

What a narrower level leaves visible (Android and iOS alike; each toolkit reads
the secure-input rule from its own input traits):

- `allText` masks the `text` dimension: every rendered text and every
  editable field. Images, and a childless view the adapter does not know,
  are not masked.
- `sensitiveInputsOnly` masks secure inputs only: an editable field that
  obscures its value, or whose input type is email address, phone number or
  visible password. All other text and all images stay visible.

**Opaque surfaces stay masked at every level.** Content the SDK cannot see
into (a `WebView`, a `SurfaceView` such as `VideoView`, a `TextureView`, a
Compose interop host: `MaskSource.FailClosed`) is masked at every level, as
are `sensitive` overrides and the unplaceable rules (a missing mark, an
unverified React Native version, no root view). A level changes which
*visible* dimensions are masked; it never turns a fail-closed rule off. The
Flutter `explicitOnly` level is the one place a surface is not classified at
all, because that level classifies nothing.

A React Native config parses its level from a string. The parse point is
`parseMaskLevel` in `sdks/react-native/src/maskLevel.ts`, and each native
host repeats it: a value that is not one of the three names, exactly (a
different case, a Flutter-only level, a wrong type), becomes
`allTextAndMedia`, never a narrower level. Tests check this in JavaScript,
in the Android host and in the iOS host.

**A reload applies the newest level.** A React Native reload recreates the
JavaScript context and runs `Tugboat.start` again. The native SDK keeps its
first config (a second `start` is ignored), but the level in the newest start
config applies from the session the reload begins, and to every later one,
whether it is narrower or wider than the first. Nothing else of the config
changes on a reload.

A level's classification gaps are violations, not permitted residuals:
content a level says it masks, but the adapter does not classify (see
Differences), is a defect. Only the items under
[Accepted residuals](#accepted-residuals) are allowed to leave content
visible.

### Overrides and inheritance

```text
MaskOverride = inherit | sensitive      # absent means inherit
```

Each toolkit exposes it as one marker on a node (Flutter `TugboatSensitive`,
Kotlin and Swift `tugboatSensitive`, and for React Native a prop on the
mask component whose values are exactly these two). `sensitive` masks the
node's `region`, and every descendant at its own bounds, at every level.

The effective mask of a node is the level's dimensions for that node, plus
its `region` when the node or any ancestor is `sensitive`. The nearest
ancestor with a non-`inherit` value decides, and the only non-`inherit` value
is `sensitive`, so:

- An override is add-only. It never removes a mask the level gives. This is
  the rule `tugboatSensitive` already has.
- A descendant cannot loosen an ancestor. There is no un-mark, and no
  `reveal` override that would make content visible under a level that
  masks it. Adding one is a privacy-loosening contract change: it needs its
  own ADR, an explicit opt-in per app, and a decision on whether it ever
  applies to secure inputs.
- An override is not an identity input: tags, paths and fingerprints are the
  same with or without it. It does change what the gesture inside it records
  ([Gestures inside a sensitive region](#gestures-inside-a-sensitive-region)):
  the gesture's own target is then not recorded at all.

### Gestures inside a sensitive region

*Contract change, BLE-688. Engine and conformance fixtures first; each host
follows in its own change, after the privacy sign-off. The engine does nothing
different until a host sends `sensitive`.*

A mask hides pixels. It does not hide what a tap on a PIN-pad key says: the
key's identity and where it sits on the frame can reveal what was typed. So a
gesture whose down point is inside a `sensitive` region is redacted at the
source.

**The rule.** A gesture whose down point lies inside a `sensitive` region keeps
its `event`, time, `gesture`, `route`, `routeKey` and `beforeFrame` and
`afterFrame`, and carries `redaction: "sensitive"`. It records no target
fingerprint, no target anchor, no position, no end position, no delta and no
scale. `routeKey` is the host's key for the marked region when the host sent
one, else the visible route when the gesture began; it is never read from an
anchor, so its presence does not tell a tap that hit a target from one that hit
a gap ([`routeKey` of a redacted tap](#routekey-of-a-redacted-tap)). Two kinds of
gesture need their own sentence:

- A scroll whose scrollable is inside a `sensitive` region carries no offsets,
  no scroll anchor and no scroll samples. The scroll's gesture is redacted
  whole, even when the pointer driving it was not itself inside the region.
  The converse is not true: when only the pointer is inside a region and the
  scrollable is an ordinary one (a sensitive row in a plain list), the
  interaction is redacted but the scroll samples (offsets,
  `scrollableFingerprint`) are kept.
- A navigation that claims such a gesture as its cause names the interaction
  (`causeEventId`, `causedByInteractionId`, `causeGesture`) but carries no
  `causeTargetFingerprint`.

| Field | Plain gesture | Inside a `sensitive` region |
| --- | --- | --- |
| `gesture`, `route`, `routeKey`, `beforeFrame`, `afterFrame`, event time | kept | kept |
| `redaction` | absent | `"sensitive"` |
| `targetFingerprint`, `targetAnchor`, `fingerprintConfidence`, `targetResolutionFailureReason` | kept | dropped |
| `payload.position`, `payload.endPosition`, `payload.delta`, `payload.scale` | kept | dropped |
| `payload.startOffset`, `payload.endOffset`, scroll anchor | kept | dropped |
| Scroll samples (offsets, `scrollableFingerprint`) | kept | dropped when the scrollable is inside a region; kept when only the pointer is |
| `payload.pointerCount`, `payload.overscrollCount`, `payload.pressDurationMs` | kept | kept (see the residuals) |
| `route_change.causeTargetFingerprint` of a navigation the gesture caused | kept | dropped |

**Who decides.** The host adapter, with the toolkit's own view or node
geometry, because only it sees the tree (the engine is I/O-free and sees no
tree, ADR 0009). It sends `sensitive: true` on the pointer `down` and `up`
([stateful design](../../core/session-engine/docs/stateful-engine.md) section
9.1), on the `start` and `end` of a trackpad `input.panZoom`, and on a scroll
`start`. A mark on any contact of a multi-finger gesture, on its `down` or its
`up`, at any time before the gesture publishes, makes the whole gesture
sensitive (the engine keeps the mark per gesture, so a late finger that lifts
without moving, or a repeated `down` for a pointer the gesture already holds,
still counts). `sensitive: null` is the same as absent. An anchor the adapter
sends with a sensitive pointer is discarded by the engine, so an adapter that
has already resolved one is not leaking by sending it; it should not spend the
walk resolving it.

#### `routeKey` of a redacted tap

Only a tap publishes `routeKey`. For a redacted tap the engine takes it from
the first of these that exists:

1. The optional `routeKey` the host sent on the sensitive pointer `down` or
   `up` (the `down`'s wins when both carry one). The host computes it the way
   it computes the key in the anchor's `fingerprintParts.routeKey` for the
   marked region's node (`routes.routeFor(regionView)`, `RouteKey.resolve(for:)`,
   the focused route path, Dart's `_resolveRouteKey`), without resolving or
   sending an anchor. It is then the same string a plain tap on that screen
   carries. A host sends it on every sensitive gesture, so its presence does
   not tell a target from a gap.
2. Else the visible route name when the gesture began (the event's `route`).
   An existing host that sends no `routeKey` keeps this behaviour.

The field is a non-empty string of at most 256 UTF-16 units. It is allowed only
with `sensitive: true`, on pointer `down` and `up`; the engine also accepts and
validates it on trackpad `input.panZoom` `start` and `end` and on scroll `start`
so a host can send it uniformly, but those gestures publish no `routeKey`, so it
is not recorded. A `routeKey` without `sensitive: true`, on any other phase,
empty, too long or not a string is `invalid_message` at `$.input.routeKey` and
changes no state; `null` is absent.

Without a host `routeKey` the fallback, the visible route name, can differ in
format from the key neighbouring plain taps on the same screen carry:

| SDK | Anchor `routeKey` of a plain tap | Visible route name | Same string? |
| --- | --- | --- | --- |
| React Native (Android, iOS) | focused route path, else `rn:root` | the focused path | Yes once the host has named a route; before that the anchor says `rn:root` and, on Android, no route is seeded, so the fallback is absent |
| Swift with `.tugboatScreen` | name of the screen on top of the visible chain | the same `RouteEntry.name` | Yes |
| Swift without `.tugboatScreen`, UIKit | `host:<hex>` of the view's nearest hosting controller, else `swiftui:window` | `host:<hex>` of the window-covering hosting controller | Same for one hosting controller; different for a nested one, and never equal to `swiftui:window` |
| Android Views and Compose | route of the fragment the view sits in, else the activity's destination, else the activity class | `RouteEntry.routeKey` of the visible route | Same for a view in the top shown fragment or destination; different for a view outside it (toolbar, bottom bar) or in a nested or lower fragment |
| Flutter (not on the engine yet) | `sheet:<Class>` / `dialog:<Class>` for sheet and dialog routes, the route name when it is a real name, else `struct:<signature>` | the route name | Same only for a named page route; different for an unnamed route and for every sheet and dialog |

A host that sends `routeKey` closes every row. The engine does not keep "the
last plain `routeKey` for the visible route": it is absent until a plain tap
happens on that route, and on Android and Swift it is per view.

**Inside.** The point lies in the bounds of a node the developer marked, or of
a node below one, padding included. A point in a sibling's bounds is outside.
When the toolkit cannot decide (no hit test for the point, no geometry for the
node, an opaque or detached view), the answer is *inside*: this follows
[Unplaceable masks fail closed](#unplaceable-masks-fail-closed). Where a
control is drawn above a marked region, a toolkit that hit-tests may answer
outside and one that compares geometry may answer inside; both are allowed, the
second redacts more, never less. The shared cases are in
`conformance/fingerprint/sensitive_hit/cases.json`.

**Mark the keypad, not the Pay button.** A control a person needs identified
(the Pay or Continue button below a PIN pad) belongs outside the mark, so its
taps stay identifiable. A custom keypad that is not made of masked text needs
the mark itself
([tagging](../integration/tagging.md#sensitive-content-always-masked)).

**Downstream.** `redaction` is a collector key on the `interaction` record,
beside `gesture`. The `interactionSchema`, the session schema and the
fingerprint schema do not change: an absent key means a plain gesture, so an
older collector, context graph or dashboard that ignores unknown keys keeps
working, and one that wants to show redacted gestures reads the key.

### Overlays and modals

Content behind a dialog, bottom sheet, menu, drawer or scrim is still
painted, so it is masked as if the overlay were absent, and the overlay's
own content is masked too. A walk may skip a whole subtree only when nothing
in it can paint:

- hidden, or opacity zero;
- zero-size **and** clipping (a zero-size box that does not clip still shows
  its children);
- a route or view lying below an opaque one. The test is the covering
  overlay's own onstage children being opaque, not the overlay's semantics
  (a semantics block is not a paint test).

Otherwise, when a node's own mask cannot be placed, only that node's own
rect is dropped, never its children's. A scrim can be translucent or
transparent, so a scrim is never a reason to skip what is under it.

An overlay in another window (an Android dialog, a React Native `Modal`) is
masked when it is in the captured frame. The Views adapter captures the
activity window only and reports `overlayWindow` for such frames.

### Unplaceable masks fail closed

An adapter that cannot place a mask masks more, never less. Coarser
coverage is the allowed answer, in this order: the element at its own
bounds, then its region host, then the whole frame. Never an unmasked
frame, a skipped mask, or a mask that is silently dropped.

The coverage actually applied is reported per frame as `MaskCoverage`
(`mode`: `precise`, `wholeHost`, `wholeFrame`; `reasons`: the closed list in
the engine's `capture_types`). The engine only carries it
(`capture_masking` diagnostic). It never sees a view tree.

### Accepted residuals

Content an adapter may leave visible, with the reason and the follow-up.

- **Gestures inside a `sensitive` region** are redacted as above, and these
  remain:
  - *Tap count and timing.* A redacted tap still has an event time, and a
    sequence of them shows that someone tapped six times in four seconds.
    `pressDurationMs` (a tap's duration, when the host enables it) is kept
    too. Count and rhythm can hint at a PIN's length.
  - *Exploration inventories.* In exploration mode a tap inside a region
    still records the route's `scene_inventory`, which lists the elements on
    that route, the keypad's keys included. It describes the screen, not the
    tap, and is the inventory any tap on the route records.
  - *Marks the developer did not place.* Only a marked region redacts its
    gestures. A keypad that is not marked records its taps, key identity and
    position as any other tap.
  - *Content masked by level only.* Text a level masks (`allTextAndMedia`
    masks it) is not a mark: a tap on it is a plain tap with its target and
    position, though its pixels are hidden.
  - *React Native portals.* The mark follows the native view tree, so a
    `Modal` or portal rendered inside `<Tugboat.Sensitive>` is not under the
    mark and its gestures are plain ([React Native](#react-native)). The
    wrapper goes inside the modal.
  - *Geometric over-redaction.* A host that compares geometry rather than
    hit-testing redacts a gesture on a control drawn above the region, and an
    undecidable point is redacted. This loses evidence and never leaks it.
- **Drawing outside the mark's bounds** on SwiftUI and Compose (Difference
  4). An accepted exception to the fail-closed ladder: those toolkits
  cannot see what a node draws outside its frame.
- **Compose `SemanticsBestEffort`** (Difference 3), an explicit opt-in.

### Where the contract lives

- **Host API owns the input**: `MaskLevel` and the override marks, because
  only the host and its toolkit adapters can see the view tree and decide
  where a mask goes. `TugboatConfig.maskLevel` exists in Kotlin and Swift;
  the Flutter equivalent is `screenshotMaskLevel`. The shared engine is
  I/O-free and sees rectangles and coverage, not trees (ADR 0009), so
  putting the level in the engine ABI would add an input the engine cannot
  act on.
- **Engine owns the outcome**: `MaskCoverage` and its closed vocabulary.
- **This file owns the rules**: levels, dimensions, inheritance and
  fail-closed. Adapter docs link here and do not restate them.

### React Native

The React Native mask component (BLE-644, `<Tugboat.Sensitive>`) implements
this model as written, on the New Architecture (Fabric) only, which is the
only architecture React Native 0.82 and later has. A design that uses other
vendors' four dimensions maps them as in [Dimensions](#dimensions) and adds
nothing the model lacks:

- One mark with the two `MaskOverride` values; absent is `inherit`. No
  per-dimension props, no `reveal`, no touch masking.
- The level is `MaskLevel`, with `allTextAndMedia` the default.
- The component is a native view of its own class, which view flattening never
  removes. JavaScript sends a mark (an id) when it mounts one and when it
  unmounts it; native finds the view and reads its rectangles when the frame is
  drawn. JavaScript never sends a rectangle.
- A mask never changes identity. The wrapper is transparent to the path: it is
  neither a path segment, whatever `testID` it was given, nor an excluded
  subtree, so a tree has the same paths and fingerprints with and without it
  (`conformance/fingerprint/react_native_mask/transparent.json`).
- Each native descendant is masked at its own bounds, because React Native
  children overflow their parent by default.
- The adapter classifies React Native's own text, input and image views by
  type, not by class name (R8 renames those on Android), and not only the
  platform's classes. React Native text on iOS is custom-drawn rather than
  `UILabel`, and on Android a text view need not be a `TextView`. A React
  Native view with no children that the adapter does not know (an SVG, a map)
  is boxed at its bounds as media. A container is walked, and each child
  classified.
- The ladder is: the element at its own bounds, then the React root view
  (masked whole), then the whole frame. A mark is *missing* when JavaScript
  expects its id and no native instance was ever created for it: the React
  root view is masked whole, and the whole frame when no root view can be
  found. A view that was created and has since been detached (a covered screen,
  an inactive tab) draws nothing and is not missing. A mark JavaScript no
  longer renders is not expected. The React root view is masked whole for an
  unverified React Native version too, the same pattern as
  `composeVersionUnverified`: *verified* means a version the package is tested
  on (0.81 and 0.88): the mask lab passes on it, on Android and on iOS; a minor is
  added to the list (one list per host, plus the JavaScript one) when the lab
  passes on it. Each host and the JavaScript side log one warning per process
  for an unverified version, naming it and the effect. Both are reported as
  `walkExhausted` (Android as `wholeHost`, iOS as `walkExhausted` on a precise
  or whole-frame result, by the box's share of the window) until the engine's
  closed reason vocabulary has a reason of its own.
- React Native content presented outside the React root view (iOS: a `Modal`
  and a modally presented native-stack screen, which UIKit presents in the same
  window) is covered by the same steps: while a mark is missing or the version
  is unverified, every React Native view the walk reaches outside the root view
  is masked whole as well. On Android a `Modal` is a separate window that is
  not captured today; when overlay windows are captured the same rule applies
  to them.
- The mark follows the native view tree, not the React tree. A `Modal` or a
  portal rendered inside `<Tugboat.Sensitive>` is not a native descendant of the
  mark, so only the default text and image masking applies to it. The wrapper
  goes inside the modal.
- Modals and overlays follow [Overlays and modals](#overlays-and-modals).
- Tests: the same two properties as every adapter (a mark adds and never
  removes, an unplaceable mask masks more), and device checks of the captured
  frame: a covered stack screen, a clipped list row, an inactive tab, a
  native-stack push, children that overflow their parent, and a mark with no
  native view (see Tests).

### Adapter mapping

| Model | Flutter | Views | Compose | SwiftUI | React Native |
| --- | --- | --- | --- | --- | --- |
| `MaskLevel` | `TugboatReplayConfig.screenshotMaskLevel`, all six levels | `TugboatConfig.maskLevel`: `AllTextAndMedia` (default), `AllText`, `SensitiveInputsOnly` | same config as Views (Compose hosts are fail-closed at every level) | `TugboatConfig.maskLevel`: `.allTextAndMedia` (default), `.allText`, `.sensitiveInputsOnly` | `Tugboat.start({ maskLevel })`: `'allTextAndMedia'` (default), `'allText'`, `'sensitiveInputsOnly'`; read by the native hosts on Android and iOS |
| `text`, `media` at `allTextAndMedia` | `RenderParagraph` (over all its lines when `TextOverflow.visible`), `EditableText`, `RenderImage`, decoration images, a `CustomPaint` with no child | every text view, `ImageView`, `VideoView` | `WholeHost`: whole host. `SemanticsBestEffort`: text, editable text, `Role.Image`, content descriptions | text layers, UIKit text, images; allowlisted layers | React Native's text, input and image views by type (Android: `ReactCompoundView`, `ReactEditText`, `ReactImageView`, and the platform's `TextView` and `ImageView`; iOS: `RCTParagraphComponentView`, `RCTImageComponentView`, UIKit text) |
| surfaces the SDK cannot see into | `TextureBox` and platform views (`AndroidView`, `UiKitView`, `PlatformViewLink`) boxed, at every level except `explicitOnly` | `WebView`, `SurfaceView`, `TextureView` boxed, at every level | `AndroidView` interop bounds | web views, representables, renderers boxed | a childless view it does not know (`react-native-svg`, a map) boxed as media (not at `allText` or `sensitiveInputsOnly`); the platform's web views and surfaces boxed, at every level |
| `sensitive` override | `TugboatSensitive`, `.tugboatSensitive()` | `View.tugboatSensitive()` | `Modifier.tugboatSensitive()` | `.tugboatSensitive()` | `<Tugboat.Sensitive>` |
| `sensitive` region | the subtree's render boxes | the view and every view below, each at its own bounds | the element's bounds and every semantics node inside, each at its own bounds | the view's layout frame | the view and every native view below it, each at its own bounds (children overflow) |
| gesture sensitivity test (sends `sensitive: true`) | each toolkit's own geometry, below. None sends it yet (BLE-688 host children): the render object under the pointer hit test is inside a `TugboatSensitive` render box | the down point lies in the bounds of a marked view or a view below one, in window coordinates; no hit test, or a detached view: inside | the down point lies in the bounds of a node with the mark modifier, or one inside it; no node for the point: inside | the down point lies in the marked view's layout frame; an unresolvable point: inside | native: the point lies in a marked view or a native view below it (the same walk as the mask, since the mark is a native view); a modal or portal outside it is not under the mark |
| unplaceable | fails the capture (`maskFailed`) | whole frame (`noDecor`, `noWindowSize`, `walkExhausted`) | whole host (`composeVersionUnverified`); whole frame (`composeOwnerUnavailable`) | whole frame (`noWindowSize`, `unverifiedLayerAllowlist`, `walkExhausted`, `animating`) | the React root view whole (`walkExhausted`: a mark with no native view, an unverified React Native version); the whole frame (`walkExhausted`: no root view found, plus the host's reasons) |

`secureText` is in the engine's reason vocabulary, but no native adapter
emits it today.

### Differences

Each is a place an adapter does not match the model as written. None is
introduced by this section.

1. **Flutter masked less than the rule on content its walk skipped
   (BLE-679). Fixed in 0.12.8.** The mask walk reused the identity walk,
   which prunes subtrees, so these were sent unmasked in every earlier
   version:
   1. Everything under an excluding `ExcludeSemantics`, `TugboatSensitive`
      included. Flutter inserts `ExcludeSemantics` itself for
      `Text(semanticsLabel:)`, every `Icon`, `AnimatedCrossFade`, the date
      and time pickers, and `DropdownMenu` labels, so ordinary text was
      affected.
   2. A `TugboatSensitive` directly above an excluded subtree.
   3. Everything behind a `showDialog`, `showModalBottomSheet` or
      `PopupMenuButton` menu, though it is still painted.
   4. Everything below the public `TugboatInternal`.
   5. A render object whose transform failed mid-capture had its mask
      silently dropped, and a walk with no root returned no masks.

   The mask walk is now its own pass that prunes only what is not painted
   (`Offstage`, invisible `Visibility`, opacity 0, overlay entries below an
   opaque route), and a mask that cannot be placed fails the capture
   (`maskFailed`). `TugboatInternal` still leaves its subtree out of
   identity. The Flutter contract tests for each case run unskipped.
2. **Flutter's `allTextAndMedia` did not classify some content it should
   mask (BLE-680). Fixed in 0.13.4.** `DecorationImage` (including
   `CircleAvatar.backgroundImage` and `foregroundImage`, `Ink.image` and a
   `ShapeDecoration` image), `Texture` (video), platform views
   (`AndroidView`, `UiKitView`, `PlatformViewLink`: web views, maps), text
   drawn in a `CustomPaint`, and text with `TextOverflow.visible` that paints
   outside its box were sent unmasked in every earlier version. A platform
   view composited as a texture (texture layer hybrid composition, the
   Android default) appeared in the frame.

   Now `media` covers `RenderImage`, a `RenderDecoratedBox` (or `Ink`) whose
   decoration paints an image, `TextureBox`, every platform view render box,
   and a `CustomPaint` with no child. Textures and platform views are masked
   at every level except `explicitOnly`. A decoration image whose provider is
   not a bundled asset is masked at `nonAssetImagesOnly`. A paragraph with
   `TextOverflow.visible` is masked over every line of its text.

   Remaining gap: a `CustomPaint` *with* a child is not classified, because
   the framework wraps whole subtrees in one (scrollbars, overscroll glow,
   `Material` shapes, input borders, tab bars) and masking its box would mask
   them whole. Its child is walked and classified as usual, but what its
   painter draws behind or over the child is not masked. A custom
   `RenderBox` that paints text or images itself is not classified either.
   Wrap such content in `TugboatSensitive`.
3. **Compose `SemanticsBestEffort`** masks less than `allTextAndMedia`
   promises: drawn content with no semantics (`Canvas`, `drawBehind`,
   `Image` with a null description) is visible. It is an opt-in the host
   chooses and it is documented as a residual leak. `WholeHost` is the
   default and masks more. Outside the tested Compose range it falls back to
   `WholeHost`.
4. **Reach of the mark.** Flutter and Views mask each descendant at its own
   bounds, even outside the marked bounds. SwiftUI masks the layout frame
   only, so an offset overlay or a shadow drawn outside it is not covered.
   Compose covers semantics nodes laid out inside, but drawing with no
   semantics node outside the marked bounds is not. Under the model the
   mark covers the subtree's drawing, so SwiftUI and Compose are the
   narrower cases. They cannot see that drawing, so this is an accepted
   exception to the fail-closed ladder (Accepted residuals).
5. **Native adapters do not classify custom-drawn content.** The Views walk
   masks `TextView`, `ImageView` and `VideoView` and boxes `WebView`,
   `SurfaceView`, `TextureView` and Compose hosts. Custom `onDraw` text and
   image background drawables are not classified. On Apple, UIKit views
   outside hosting views are not layer-classified, so custom-drawn text and
   `CATextLayer` outside SwiftUI are not masked. By the rule above these are
   violations, not residuals. Follow-up to file; until then, mark them
   `tugboatSensitive`.
6. **Levels.** Flutter has six; Views, Compose and SwiftUI have
   `allTextAndMedia`. Flutter's other five are narrower and are opt-in.
7. **Removing a mark.** Views has no un-mark: a marked view stays marked,
   including a recycled row (it over-masks). Flutter, Compose and SwiftUI
   stop masking when the mark leaves the tree.
8. **Secure inputs** are a level dimension in Flutter. Native adapters mask
   them as `text` at the single native level.

### Tests

Each adapter has tests that an unplaceable mask masks more, and that a mark
adds and never removes.

| Adapter | Where | Run |
| --- | --- | --- |
| Gestures in a sensitive region (engine) | `conformance/engine/scenario/interaction-sensitive-*.json` and `navigation-sensitive-tap-claims-push.json` (tap, exploration mode, a discarded anchor, swipe, pinch, cancel, a plain pointer with a sensitive scroll, a sensitive scroll, validation, a navigation that claims a sensitive tap), and `conformance/collector/event/interaction-sensitive-*.json`; run by the C++ runner. Each host child adds its own `sensitive_hit` tests from `conformance/fingerprint/sensitive_hit/cases.json` | `bash tool/ci/run-session-engine-tests.sh` |
| Flutter | `sdks/flutter/packages/tugboat/test/replay/privacy_model_contract_test.dart`: the level names and default, a mark adds its subtree and never removes a mask at every level, inherits down. Twelve tests state the required behaviour for Difference 1 (BLE-679, fixed in 0.12.8), and a drawer test guards the overlay rule | `dart run melos run test:sdk` |
| Views | `ViewSensitiveMasksTest` (add-only), `MaskCoverageTest`, `WindowMasksTest.anUnreadableWindowFailsClosed` in `tugboat-android` | Gradle unit tests |
| Compose | `ComposeSensitiveMasksTest` (add-only), `ComposeWholeHostMasksTest` and `ComposeSemanticsMasksTest` (in `ComposeMasksTest.kt`), `ComposeRegionTest` (unverified version, unavailable owner) | Gradle unit tests |
| SwiftUI | `SwiftUISensitiveTests`, `WindowMaskFailClosedTests`, `MaskCoverageTests` | `swift test` on a Mac |
| React Native | Android: `HostMaskClassifierTest` (the seam adds and never removes, a failing classifier masks the frame) in `tugboat-android`; `ReactNativeMasksTest` (root view, missing mark, unknown views) and `SensitiveIdentityTest` in the module; `ReactNativeIdentityTest` against the shared transparency fixture. iOS: `HostMaskClassifierTests` and `ReactNativeIdentityTests` (which runs the same transparency fixture) in `platforms/apple`, and the example's `ReactNativeMasksTests` (root view, missing mark, a React Native view presented outside the root, the one-time warning). Device checks of the captured frame: `sdks/react-native/example/tools/maskdrive.py` (Android), the XCUITest and `maskcheck_ios.py` (iOS Simulator); results in `internal/docs/lab/rn-masks/` | Gradle unit tests, `swift test`, a device or simulator |

## Coverage

Closed: `engineSurface | windowComposite | viewHierarchy`.

| Value | First milestone |
| --- | --- |
| `engineSurface` | Android `PixelCopy` of the active `FlutterSurfaceView`, or Apple rendering of the live Flutter layer. Not the final window composition. |
| `windowComposite` | Android `PixelCopy` of one app window's surface (API 26+). Not the full-screen composition. |
| `viewHierarchy` | Optional Apple `drawHierarchy` compatibility mode. Incomplete descendants set `incomplete=true`. |

The Flutter Apple plugin reports `engineSurface` on `ok` and
`skippedByDHash`. Native Apple integrations can select `viewHierarchy` when
UIKit platform-view coverage is required. Physical-device confirmation is
still required before publication.

Not guaranteed on `engineSurface`: platform views, separate video/map
surfaces, secure / DRM content, `FlutterTextureView`, hybrid composition.

On Android the runtime looks for `FlutterSurfaceView` and
`FlutterTextureView` in the view tree. A tree with no `FlutterSurfaceView`,
or with both, reports `unsupportedRenderMode` and falls back. The Flutter
plugin only issues `engineSurface` requests; it does not switch to
`windowComposite` for texture render mode.

Hybrid composition platform views are not detected. While one is shown,
Flutter pauses the `FlutterSurfaceView` and renders into a
`FlutterImageView`. The runtime still finds the paused `FlutterSurfaceView`
and copies it. The copy can fail (`pixelCopyFailed`, so the request falls
back), or it can return the last frame drawn before the switch, which is
older than the masks applied to it. Until the runtime detects
`FlutterImageView`, hosts that show hybrid composition platform views keep
the default backend. Tracked as BLE-693.

`windowComposite` is one app window's surface: the views drawn into that
window, `TextureView` included. It is not the full-screen composition.
Missing from it:

- `SurfaceView` / `GLSurfaceView` layers (video players, camera previews,
  maps that render to a `SurfaceView`). Callers mask their bounds
  fail-closed.
- Every other window: dialogs, `PopupWindow`s, dropdowns, the IME.

A window flagged `FLAG_SECURE` when the copy is issued is never copied:
the result is `secureWindow`, with no frame. `PixelCopy` of a window returns
its last queued buffer, which can still hold a secure screen just after the
flag is cleared. So the runtime checks the flag on the main thread,
invalidates the window, waits until a frame drawn after that check has been
committed (`registerFrameCommitCallback` on API 29+ hardware-accelerated
windows, otherwise two animation frames), checks the flag again, and only
then copies. The wait counts toward the runtime timeout and `surfaceCopy`; a
window that draws no frame (for example, a hidden one) reports `timeout`.

## Status × fallback × publish

| Status | Fallback to Dart? | Publish native frame? |
| --- | --- | --- |
| `ok` | no | yes (JPEG) |
| `skippedByDHash` | no | no new JPEG; Dart coalesces as today |
| `unsupportedApi` | yes | no |
| `unsupportedRenderMode` | yes | no |
| `surfaceUnavailable` | yes | no |
| `timeout` | yes | no |
| `pixelCopyFailed` | yes | no |
| `processingFailed` | yes | no |
| `cancelled` | no | no |
| `disposed` | no | no |
| `secureWindow` | no | no |

`secureWindow` is reported only by Android window capture, for a window
with `FLAG_SECURE`. It carries no frame and no coverage. It is not a
failure: hosts emit a `capture_diagnostic` event instead of a frame, never
fall back to another pixel path for that window, and do not count it toward
the consecutive failure limit below. Window capture below API 26 reports `unsupportedApi`.

On Flutter, any reply that arrives after the capture boundary repainted
since the mask walk is neither published nor sent to fallback: the capture fails as
`maskFailed` (see [Masks](#masks)).

Fallback is one-way for that `requestId`. Do not publish native and Flutter
together. After fallback starts, a Dart failure is the outcome; do not
retry native for that id.

Native timeout is configured on the runtime, default **2000 ms**, covering
PixelCopy plus processing. It is **not** Dart’s frame-wait timeout.

After **3** consecutive native failures that would fallback, disable native
for the rest of the capture session. Reset the counter on a new session,
activity recreate, or explicit backend re-enable.

Fallback reason tokens equal the status that caused fallback
(`unsupportedApi`, `unsupportedRenderMode`, `surfaceUnavailable`,
`timeout`, `pixelCopyFailed`, `processingFailed`).

## Clock ownership

Native must not put PixelCopy into Dart `captureMicros` or mask fill into
Dart `maskMicros`. Adapters map stages into budget health without renaming
them.

| Stage | Who measures | Native PixelCopy meaning |
| --- | --- | --- |
| `frameWait` | Dart | Existing compositor wait |
| `maskCollect` | Dart | Widget-tree rects + normalize. Native emits 0 |
| `surfaceCopy` | Runtime | PixelCopy into the target bitmap. On window capture, includes the wait for one committed frame |
| `pixelReadback` | Runtime | 0 — pixels are already CPU after PixelCopy. Do not fold PixelCopy here |
| `maskFill` | C++ core | ABI timing |
| `dHash` | C++ core | ABI timing |
| `jpeg` | Runtime | 0 on dHash skip |
| `sha256` | Runtime | 0 on dHash skip |
| `platformChannel` | Dart | Pigeon `capture` round-trip. This is the Dart `encodeMicros` on the native path. |
| `dartUiIsolate` | Dart | Native path should be ~0; adapter measures |
| end-to-end | Dart | `frameWait + maskCollect + encodeMicros`. Native `encodeMicros` is only `platformChannel`. Nested native stages are diagnostics; adding them double-counts work already inside the round-trip. |

## Diagnostics

Closed vocabulary. No pixels, JPEG, paths, view dumps, or exception strings
that could include user data.

Allowed: `requestId`, `status`, `coverage`, `incomplete`, `renderMode`,
integer timings, integer width/height, dHash bit string, SHA-256 hex,
backend name, fallback reason token.
