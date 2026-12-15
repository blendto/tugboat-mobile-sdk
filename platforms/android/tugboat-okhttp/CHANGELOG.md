# tugboat-okhttp

## 0.1.2

Released 2026-11-30 on Maven Central (`tugboat-okhttp-v0.1.2`).

- `TugboatOkHttpInterceptor(errorBodyDenyUrls, errorBodyUrls, routeResolver)` (BLE-623): choose which
  request URLs may keep an error body, with the rules of `tugboat_dio`'s `errorBodyDenyUrls` and
  `errorBodyUrls` (the engine applies them: `host[/path]` globs, deny wins, an allow list must allow every
  redirect hop). Defaults keep every error body, and the one-argument constructor is unchanged. A second
  constructor takes a function that returns the rules for each call, for a client built before the app's
  options are known (React Native). Needs `tugboat-android` 0.1.5.

## 0.1.1

- `attemptCount` is now recorded, as `tugboat_dio` does: 1 plus the earlier responses OkHttp
  followed to retry the request (an authenticator's 401/407, a 408, a 421 on OkHttp 4 and later, a 503 with `Retry-After: 0`).
  Redirects are not attempts. A call that fails with an exception records 1, even after an authenticator retry. Retries by interceptors below this one are
  not observable. Evidence has `attemptCount` on every call where it had none.
- Built against `tugboat-android` 0.1.2 (the engine's finish-time `atMs` and non-ASCII methods).

## 0.1.0

Published on Maven Central. The OkHttp adapter for the native Android SDK: automatic
`network_call` evidence, the counterpart of Flutter's `tugboat_dio`.

- Public API: `TugboatOkHttpInterceptor(routeResolver: (Request) -> String?)`,
  an application interceptor. Install it first (`addInterceptor`, outermost),
  wrapping the app's auth and retry interceptors; as a network interceptor it
  records nothing. A second instance in the same chain records nothing.
- The resolver's result is trimmed as Dart's `String.trim`; null, blank, or
  a throwing resolver records nothing. It runs only while Tugboat takes
  evidence.
- A response is `complete(statusCode)`; an `IOException` is
  `fail(NETWORK_ERROR)` (timeouts, the call timeout included) and a cancelled
  call `fail(CANCELLED)`, with the exception rethrown unchanged. Other
  throwables are rethrown and record nothing. `attemptCount` is not recorded:
  retries are not observable from the outermost interceptor.
- Error bodies (status 400 or more) follow section 4.5 of
  `core/session-engine/docs/evidence-messages.md`: `peekBody(65_537)` (never
  consumed), JSON by media type (`application/json`, `text/json`, `+json`, as Dio), a
  maximal-subpart UTF-8 decoder, the complete JSON body as `jsonText`, and
  anything else as text cut to 4100 bytes.
- Never read: query strings, headers (except `Content-Type`), request bodies,
  success bodies, and exception text.
- OkHttp is `compileOnly`, compiled against the floor 3.14.9; tested on
  3.14.9, 4.12.0, and 5.3.2.
- Depends on `tugboat-android` 0.1.0 and its opt-in HTTP-adapter seam
  (`com.tugboat.android.adapter`).
