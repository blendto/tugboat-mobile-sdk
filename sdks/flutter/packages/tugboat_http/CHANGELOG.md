## 0.16.0

### Added

- Requests still in flight when the screen changes, the app goes to the
  background or the session ends are listed in one `unfinished_requests` event
  (`TugboatReplayConfig.captureUnfinishedRequests`, default on). Needs no
  change in the host app. The `tugboat` floor is now `^0.16.0`.

### Changed

- Released with `tugboat` 0.16.0, which also adds `thermal_state`,
  `low_power_mode`, `battery_sample`, `storage_sample`, `app_exit` and
  `app_version_changed` (default on), `deep_link` and `text_field_shortened`
  (default off), an iOS privacy manifest, and drops `disk_space_plus`.

## 0.15.2

### Changed

- Compatibility release for `tugboat` 0.15.2 (the cold `app_start` is recorded
  when the host starts the SDK after its first frame). The `tugboat` floor is
  now `^0.15.2`.

## 0.15.1

### Changed

- Compatibility release for `tugboat` 0.15.1 (the last `frame_timing` window is
  sent when `deactivate()` ends the session). The `tugboat` floor is now
  `^0.15.1`.

## 0.15.0

### Changed

- Released with `tugboat` 0.15.0 (orientation changes, memory samples, frame
  timing, app start and connectivity changes).

### Added

- Request and response body sizes on `network_call` events when
  `TugboatReplayConfig.captureNetworkBytes` is on (default off), from the
  declared content length. The `tugboat` floor is now `^0.15.0`.

## 0.14.1

### Changed

- Compatibility release for `tugboat` 0.14.1 (debug and profile builds accept
  an `https` collector URL from a walk); its `tugboat` floor is now `^0.14.1`.
  The HTTP adapter has no runtime behavior change.

## 0.14.0

### Changed

- Compatibility release for `tugboat` 0.14.0 (error tracking, off by
  default; the collector base URL is required); its `tugboat` floor is now
  `^0.14.0`. The HTTP adapter has no runtime behavior change.

## 0.13.7

### Changed

- Compatibility release for `tugboat` 0.13.7 (a nested navigator's first
  screen is folded into the route change that showed it); its `tugboat`
  floor is now `^0.13.7`. The HTTP adapter has no runtime behavior change.

## 0.13.6

### Changed

- Compatibility release for `tugboat` 0.13.6 (taps are linked to screen
  changes on a parent navigator); its `tugboat` floor is now `^0.13.6`.
  The HTTP adapter has no runtime behavior change.

## 0.13.5

### Changed

- Compatibility release for `tugboat` 0.13.5 (`route_change` carries
  `causeOutcome`, session schema 11); its `tugboat` floor is now `^0.13.5`.
  The HTTP adapter has no runtime behavior change.

## 0.13.4

### Changed

- Compatibility release for `tugboat` 0.13.4 (the default mask level masks
  decoration images, textures, platform views and painted content; native
  CPU capture fails closed when the boundary repaints between the mask walk
  and the copy); its `tugboat` floor is now `^0.13.4`. The HTTP adapter has no runtime behavior
  change.

## 0.13.2

### Changed

- Compatibility release for `tugboat` 0.13.2 (walk pictures at the pixels the
  app draws); its `tugboat` floor is now `^0.13.2`. The HTTP adapter has no
  runtime behavior change.

## 0.13.1

### Changed

- Compatibility release for `tugboat` 0.13.1 (walk pictures, off unless a
  walk asks); its `tugboat` floor is now `^0.13.1`. The HTTP adapter has no
  runtime behavior change.

## 0.13.0

### Changed

- Compatibility release for `tugboat` 0.13.0 (Swift Package Manager on iOS);
  its `tugboat` floor is now `^0.13.0` and it requires Flutter 3.41.0 or
  newer. The HTTP adapter has no runtime behavior change.

## 0.12.22

### Changed

- Compatibility release for `tugboat` 0.12.22 (`captureResultFrames`, off by
  default); its `tugboat` floor is now `^0.12.22`. The HTTP adapter has no
  runtime behavior change.

## 0.12.21

### Changed

- Compatibility release for `tugboat` 0.12.21 (iOS pins
  `TugboatCaptureRuntime` 0.2.0); its `tugboat` floor is now `^0.12.21`. The
  HTTP adapter has no runtime behavior change.

## 0.12.20

### Changed

- Compatibility release for `tugboat` 0.12.20 (`wrapApp` applies a walk's
  launch inputs itself); its `tugboat` floor is now `^0.12.20`.

## 0.12.19

### Changed

- Compatibility release for `tugboat` 0.12.19 (interactions right after a
  navigation keep their position); its `tugboat` floor is now `^0.12.19`.

## 0.12.18

### Changed

- Compatibility release for `tugboat` 0.12.18 (`Retry-After` on the collector
  sink). Its `tugboat` floor is now `^0.12.18`.

## 0.12.17

### Changed

- Compatibility release for `tugboat` 0.12.17 (exploration `codeChain`, BLE-761). No `tugboat_http`
  change; its `tugboat` floor is now `^0.12.17`.

## 0.12.16

### Changed

- Compatibility release for `tugboat` 0.12.16 (fingerprint schema 8, BLE-757). No `tugboat_http`
  change; its `tugboat` floor is now `^0.12.16`.

## 0.12.15

### Fixed

- A `TugboatHttpClient` wrapped in another `TugboatHttpClient` recorded each
  call twice. The outermost client now records it and the inner one skips it,
  through a Dart zone value on the inner send (same method and URL; never a
  header). README: install one adapter per client stack. Its `tugboat` floor is
  now `^0.12.15`.

## 0.12.14

### Changed

- Compatibility release for `tugboat` 0.12.14 (an invisible route removal
  leaves the stack). No `tugboat_http` change; its `tugboat` floor is now `^0.12.14`.

## 0.12.13

### Changed

- Compatibility release for `tugboat` 0.12.13 (a cross-axis drag is a swipe).
  No `tugboat_http` change; its `tugboat` floor is now `^0.12.13`.

## 0.12.12

### Changed

- Compatibility release for `tugboat` 0.12.12 (scrollable anchors carry
  `enabled`). No `tugboat_http` change; its `tugboat` floor is now `^0.12.12`.

## 0.12.11

### Changed

- Compatibility release for `tugboat` 0.12.11 (switch tap role, overscroll
  count). No `tugboat_http` change; its `tugboat` floor is now `^0.12.11`.

## 0.12.10

### Changed

- Compatibility release for `tugboat` 0.12.10 (pop back several screens in one
  step). No `tugboat_http` change; its `tugboat` floor is now `^0.12.10`.

## 0.12.9

### Changed

- Compatibility release for `tugboat` 0.12.9 (tap target actions fix). No
  `tugboat_http` change; its `tugboat` floor is now `^0.12.9`.

## 0.12.8

### Changed

- Compatibility release for `tugboat` 0.12.8 (screenshot masking fix). No
  `tugboat_http` change; its `tugboat` floor is now `^0.12.8`.

## 0.12.7

### Changed

- Compatibility release for `tugboat` 0.12.7 (sink failures stay inside the
  SDK). No `tugboat_http` change; its `tugboat` floor is now `^0.12.7`.

## 0.12.6

### Changed

- Compatibility release for `tugboat` 0.12.6 (dot-notation markers and an
  opt-in accessibility identifier on tags). No `tugboat_http` change; its
  `tugboat` floor is now `^0.12.6`.

## 0.12.5

### Changed

- `tugboat_http` now versions in lockstep with `tugboat` and `tugboat_dio`:
  every release of the three shares one version number and one `v<version>`
  tag. This jumps from 0.1.0 to 0.12.5; there is no API change.
- The `tugboat` floor is now `^0.12.5`, so apps on `tugboat_http` get iOS
  sessions that report the exact device model (`iPhone17,1`).

## 0.1.0

- Add `TugboatHttpClient` to record network evidence from `package:http`.
