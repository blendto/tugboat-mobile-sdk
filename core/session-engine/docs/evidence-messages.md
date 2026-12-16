# Evidence messages: external events, network calls and errors

Status: Accepted · 2026-10-16 · native evidence slice N1 · `evidence.error`
added 2026-12-15 (BLE-651, section 6)

`evidence.externalEvent` and `evidence.networkCall` move Flutter's coded-event
and network-call evidence into the engine
([stateful design](stateful-engine.md) section 4.3.1). The engine applies the
parameter policy, every limit, label bounding, method and route
normalization, error-body normalization, and the duration arithmetic, once,
in C++. Hosts keep only what needs the host's runtime:

- running a `transform` policy's closure;
- converting typed values into the value encoding below;
- reading an error response body from the transport.

The reference is the Dart implementation in `package:tugboat`
(`external_event.dart`, `network_observer.dart`, `evidence_recorder.dart`).
The event `data` is byte-identical to what Dart records for the same input.
The `conformance/evidence/` fixtures pin that equality, and both the C++
runner and the Dart runner run them. Dart keeps its own implementation until
Flutter moves onto the engine (Q1).

## 1. Messages

All three (`evidence.error` is in section 6) are event-producing: without a
live session the dispatcher drops them and records nothing. All record on the
`evidence` stream, and none inherits an action context
(`attachActionContext: false`, section 4.4).

### `evidence.externalEvent`

`{name, source?, policy, parameters?, atMonoUs?}`

| Field | Type | Meaning |
| --- | --- | --- |
| `name` | string | Event name, sent in full. Trimmed (Dart `String.trim`) and cut to 256 UTF-16 code units. Empty after trimming: nothing is recorded. |
| `source` | string, optional | Hook source, sent in full. Trimmed and cut to 128 units. Empty after trimming: omitted. |
| `policy` | object | `{mode, allowedKeys?}`. `mode` is `names_only`, `allow_list`, `transform`, or `allow_all`. `allowedKeys` (array of strings) is required with `allow_list` and not allowed otherwise. |
| `parameters` | value, optional | A `map` value (section 2) holding the parameters, written by the rules in section 4.4 and read by section 3.1. Absent, `null`, or a map without entries: no parameters. |
| `atMonoUs` | integer, optional | Fact time, in [0, 2^62]. Default `at.monoUs`. |

The recorded `external_event` data is, in this key order:
`source?`, `name`, `parameterKeys`, `parameters?`,
`capture {values, truncated, droppedCount}`.

### `evidence.networkCall`

`{method, route, startMonoUs, endMonoUs?, statusCode?, outcome, attemptCount?, errorResponseBody?, errorBodyDenyUrls?, errorBodyUrls?, requestUrls?}`

| Field | Type | Meaning |
| --- | --- | --- |
| `method` | string | Request method as the host has it. Trimmed and upper-cased exactly as Dart's `String.toUpperCase` does, for every script (the engine uses a table generated from Dart by `tool/dev/gen_method_upper_table.dart`). Empty after trimming, or longer than 16 UTF-16 units after upper-casing: nothing is recorded. |
| `route` | string | The host's route resolver output, untrimmed. It must be an absolute path of at most 256 units: no surrounding whitespace, no `//` prefix, no `://`, and no control character, space, DEL, `%`, `#`, `?`, or `\`. Otherwise nothing is recorded (Dart's no-op token). |
| `startMonoUs` | integer | Host monotonic time when the call began, in [0, 2^62]. The event is stamped with the finish (`endMonoUs`), as Dart stamps it; `startMonoUs` gives `durationMs`. A call that began before the live session started is dropped, as Dart drops a token from an earlier session. |
| `endMonoUs` | integer, optional | When the call finished, in [0, 2^62]. Default `at.monoUs`. |
| `statusCode` | integer, optional | HTTP status. Recorded when present. |
| `outcome` | string | `response`, `network_error`, or `cancelled`. |
| `attemptCount` | integer, optional | Recorded only when greater than 0. |
| `errorResponseBody` | object, optional | `{"value": <value>}` or `{"jsonText": "<text>"}` (section 3.2). Read only when `statusCode` is 400 or more. It is validated either way: an invalid body rejects the message. |
| `errorBodyDenyUrls` | array of strings, optional | URLs whose error body is never kept (section 5). Absent or `null`: none. |
| `errorBodyUrls` | array of strings, optional | When present, only URLs matching one of these keep an error body; `[]` keeps none (section 5). Absent or `null`: every URL. |
| `requestUrls` | array of `{host, path}`, optional | The request URL and each redirect hop, for the two lists above (section 5). |

`durationMs` is `floor((end - sessionStart) / 1000) - floor((start -
sessionStart) / 1000)`, clamped to `[0, 86400000]`: Dart subtracts two
`Stopwatch.elapsedMilliseconds` readings.

The recorded `network_call` data is, in this key order: `method`, `route`,
`statusCode?`, `outcome`, `durationMs`, `attemptCount?`,
`errorResponseBody?`, `errorResponseBodyCapture? {format, representation,
truncated}`.

### Lengths

Wherever Dart measures `String.length`, the engine counts UTF-16 code units
(a code point above U+FFFF counts 2). Cutting at a unit count can split a
surrogate pair; the engine keeps the lone high surrogate, as Dart does, and
writes it as a `\uXXXX` escape (Dart's `jsonEncode` escapes unpaired
surrogates). Wherever Dart measures `utf8.encode(...).length`, the engine
counts UTF-8 bytes, with a lone surrogate counting 3 (Dart encodes it as
U+FFFD).

## 2. Value encoding

Parameter values and error bodies are host-typed values. A host writes each
one as JSON in this grammar. It is unambiguous whatever JSON writer the host
uses, because no meaning depends on number formatting or object key order:

| Host value | Encoding |
| --- | --- |
| null | `null` |
| boolean | `true` / `false` |
| string | a JSON string. A lone surrogate is written as a `\uXXXX` escape. |
| integer (64-bit) | a JSON integer literal (no fraction, no exponent, within int64) |
| floating point | `{"double": <JSON number>}`, or `{"double": "NaN" \| "Infinity" \| "-Infinity" \| "-0.0"}` |
| list (Dart `List`) | a JSON array, or `{"list": [ ... ], "omitted": n}` when the host sends only the first items |
| any other iterable (Dart non-`List` `Iterable`, such as a set) | `{"iterable": [ ... ], "omitted"?: n}` |
| map | `{"map": [entry, ...], "omitted"?: n}`, entries in host order (section 4) |
| an ancestor collection (a cycle) | `{"ref": n}`: the collection `n` levels up, `1` being the collection that directly contains this value |
| anything else (not a JSON type) | `{"unsupported": true}` |
| transform drop sentinel | `{"drop": true}`: only as a top-level parameter value under `transform` |

Map entries:

- `[key, value]`: `key` is a JSON string.
- `{"nonStringKeys": n}`: `n` (≥ 1) consecutive entries whose keys are not
  strings. Their values are never read, so they are not sent. In parameters
  it also stands for keys that are strings but invalid (section 4.4).
  Adjacent runs must be merged into one: a host never sends two runs next
  to each other.

Rules:

- Every JSON object in a value is one of the tags above, with exactly that
  tag's keys. A bare JSON number must be an integer within int64: write a
  double as `{"double": 1.0}` even when the writer prints `1`. Negative
  zero is `{"double": "-0.0"}`, since writers print it as `0` or `-0`, which
  read as the integer 0.
- `omitted` is a count ≥ 1 of items or entries after the sent ones.
- `ref` counts collections within the value. For parameters, the top-level
  parameters map is not a collection of any value: a value that is the
  parameters map itself is written out once as an ordinary map. Cycles are
  identity: a collection is an ancestor when it is the same instance, not an
  equal one.
- A repeated key is invalid in a parameters map. In an error body map it is
  kept in order (a host's cut can make two long keys equal, section 4.5).
- `drop` anywhere else, an unknown tag, a bad count, or a `ref` above the
  value's root is an invalid message, wherever it appears: an invalid
  `errorResponseBody` rejects the message even when `statusCode` is below
  400. Hosts never send one.

Items the host did not send (`omitted`) are evaluated as unsupported values,
and omitted map entries as string-keyed entries with unsupported values. The
rules in section 4 only omit items Dart never reaches, so that stand-in is
exact.

## 3. Engine semantics

### 3.1 Parameters (Dart `snapshotExternalParameters`)

- Only the first 64 entries are considered. Each further entry (`omitted` on
  the parameters map) adds 1 to `droppedCount` and sets `truncated`.
- A key is valid when it is a string of 1 to 128 units. An invalid key adds 1
  to `droppedCount`, sets `truncated`, and is not listed.
- Valid keys are listed in `parameterKeys` in order. The policy then decides
  the value:
  - `names_only`: the value is not read, and `parameters` is omitted.
  - `allow_list`: a key outside `allowedKeys` adds 1 to `droppedCount`
    (without `truncated`) and its value is not read.
  - `transform`: the sent value is the transform's result; `{"drop": true}`
    adds 1 to `droppedCount` without `truncated`.
  - `allow_all`: the value is kept.
- Kept values are copied at depth 1 (a nested value is one deeper). Each of
  these adds 1 to `droppedCount`, sets `truncated`, and leaves the value out:
  a value deeper than 4; a non-finite double; a string longer than 1024
  units; an unsupported value; a `ref` (cycle); a nested entry whose key is
  invalid.
- Collection items (map entries with valid keys, and list or iterable items)
  share one budget of 256 across the whole event. The first item over budget
  in a collection adds 1 to `droppedCount`, sets `truncated`, and ends that
  collection.
- A map, list, or iterable that is kept stays in the output (possibly empty).
  An iterable is copied as a list.
- `parameters` is omitted when no value was kept.
- When the kept values, as Dart's `jsonEncode`, exceed 16384 UTF-8 bytes, all
  of them are left out: `parameters` is omitted, `droppedCount` grows by the
  number of kept keys, and `truncated` is set.

### 3.2 Error body (Dart `snapshotNetworkErrorResponseBody`)

Read only for `statusCode` ≥ 400 (below that it is still validated).
`{"value": v}` is the body as Dart receives it:

- `null` or unsupported: no body.
- A string: `format: text`. Kept whole when its UTF-8 length is at most 4096
  bytes. Otherwise the longest prefix of whole code points within 4096 bytes,
  with `truncated: true`.
- Anything else is normalized at depth 0. Strings, booleans, `null`, and
  integers are kept; a non-finite double is unsupported. A list or map
  deeper than depth 5, an iterable, or an unsupported value is unsupported.
  Lists and maps keep their first 128 items (a non-string key uses up one of
  them). An unsupported item, a non-string key, or more than 128 items sets
  `truncated`. Cycles (`ref`) are followed until the depth limit, as Dart
  has no cycle check here. An unsupported root means no body.
- The normalized value, as `jsonEncode`, at most 4096 UTF-8 bytes:
  `format: json`, `representation: native`, the value, and its `truncated`.
- Longer: `format: json`, `representation: serialized_prefix`, the longest
  prefix of whole code points of that encoding within 4096 bytes, and
  `truncated: true`. The engine stops normalizing once its encoding passes
  4096 bytes.

`{"jsonText": t}` is a body the host did not decode. The engine decodes it
as Dart's `jsonDecode` does: repeated keys keep the first position and the
last value, lone surrogates in strings are kept, and nesting has no limit
(subtrees below the depth Dart reads are checked and skipped). It then
continues as for `{"value": ...}`. Empty text means no body, as Dio returns
`null` for an empty JSON response. Text that is not valid JSON is treated as
`{"value": t}` (a text body).

Error-body `representation` is `native` except for `serialized_prefix`.

## 4. Host obligations

Kotlin (`tugboat-android`) and Swift (`Tugboat`) implement exactly this.
Anything not listed stays in the engine. Sections 4.4 and 4.5 are
mandatory: they bound the host's own work and the message size, and each
rule only leaves out what Dart never reads, so the event stays
byte-identical.

### 4.1 Typed values

- Kotlin: `null` → `null`; `Boolean`; `String`; `Byte`, `Short`, `Int`,
  `Long` → integer; `Float`, `Double` → `double` (`Float` widened);
  `List` → list; any other `Iterable`/`Collection` (a `Set`) → `iterable`;
  `Array<*>` → list; `Map` → map; everything else, including `Char`,
  `BigInteger`, `BigDecimal`, primitive arrays, and the drop sentinel nested
  inside a value, → `unsupported`.
- Swift: classify an `Any` in this order, so bridging cannot change the
  answer:
  1. `nil`, `Optional.none`, or `NSNull` → `null`.
  2. `NSNumber` (every bridged `Bool`, integer, and floating value lands
     here; test it before the Swift types): if
     `CFGetTypeID(n) == CFBooleanGetTypeID()` → boolean; else if
     `CFNumberIsFloatType(n)` → `double` (`n.doubleValue`); else an integer:
     `n.int64Value` when it represents the value exactly (for a `UInt64`
     above `Int64.max` it does not) → integer, otherwise `unsupported`.
  3. `Bool` → boolean; `Int`, `Int8`…`Int64`, `UInt`, `UInt8`…`UInt64` →
     integer when it fits in `Int64`, otherwise `unsupported`; `Double`,
     `Float`, `CGFloat` → `double`.
  4. `String` → string.
  5. `Array`/`NSArray` → list; `Set`/`NSSet` → `iterable`;
     `Dictionary`/`NSDictionary` → map.
  6. Everything else, including `Character`, `Decimal`, `Data`, `Date`, and
     the drop sentinel nested inside a value, → `unsupported`.

  An analytics parameter `1.0` (a floating `NSNumber`) is a `double`, never
  the integer `1`.
- Lone surrogates (Kotlin strings can hold them) must be written as
  `\uXXXX`; `org.json` writes them raw, and the UTF-8 conversion then
  replaces them. Swift strings cannot hold them.

### 4.2 Map order

The engine keeps the host's order, and Dart's limits depend on it.

- Kotlin: the map's own iteration order (`LinkedHashMap` insertion order, as
  in Dart; other maps' iteration order as they define it).
- Swift: dictionaries have no order, so hosts sort string keys by Swift
  `String` `<`, at the top level and in every nested map, followed by one
  (merged) `nonStringKeys` run for the remaining keys. This order is
  host-defined: Dart has no equivalent, and a Swift event can differ from a
  Kotlin or Dart one with the same keys when a limit cuts the map.

"Visit order" below is this order, depth first: a collection's items in
order, each item's own contents before the next item.

### 4.3 The transform contract

Under `transform` the host calls the closure exactly once for each entry
among the first 64, in order, whose key is valid (a string of 1 to 128
UTF-16 units: Kotlin `String.length`, Swift `key.utf16.count`), and never for
any other entry. It sends the result as the entry's value: the encoded
return value, or `{"drop": true}` when the closure returned the drop
sentinel or threw. Entries with invalid keys go into `nonStringKeys` runs.
Entries after the 64th are never sent (section 4.4); if a host sends them
anyway, their values are never read. The engine applies everything else (the
policy mode label, limits, encoding).

### 4.4 Parameters

Keys:

- A key is valid when it is a string of 1 to 128 UTF-16 units. Consecutive
  entries with invalid keys (not strings, empty, or longer) are sent as one
  `{"nonStringKeys": n}` run, at every level; adjacent runs are merged.

Top level:

- Send the first 64 entries (a run counts each entry it stands for), then
  `omitted` = the exact number of further entries. Dart counts them all.
- A value the engine never reads is sent as `null` and is not encoded: every
  value under `names_only`, and the values of keys outside `allowedKeys`
  under `allow_list`.

Inside each value that is read (top-level values are depth 1):

- A value at depth 5 or more is sent as `{"unsupported": true}`, without
  reading it.
- A string longer than 1024 UTF-16 units is sent as `{"unsupported": true}`.
- Item budget. The host keeps one counter `c`, starting at 0, for the whole
  parameters tree. Walking the read values in visit order, a counted slot is
  a list or iterable item, or a map entry whose key is valid (run entries are
  never counted). At each counted slot:
  - if `c` is below 256: `c += 1`, then send the slot (encoding its value,
    which may count further slots);
  - if `c` is 256: send `"omitted": 1` on this collection and stop sending
    it. Nothing after that slot in this collection is read.

  Later collections follow the same rule, so after the budget each one sends
  its leading run (if any) and `"omitted": 1` at its first counted slot, or
  is empty. The walk never descends into more than 256 items.

### 4.5 Error bodies

Sources:

- A decoded value the app passes to `complete`/`fail` (the manual API):
  `{"value": <encoded value>}` with the rules below. A string is a text
  body.
- A byte-reading adapter (OkHttp, URLSession; slice N2) peeks at the body
  without consuming it:
  - Peek 65,537 bytes (64 KiB + 1). The body is complete if and only if the
    peek returned at most 65,536 bytes. `Content-Length` is not trusted.
  - The media type is JSON when `Content-Type`, compared case-insensitively
    with its parameters ignored, is `application/json`, `text/json`, or any
    `type/subtype` whose subtype ends in `+json` (Dio's
    `Transformer.isJsonMimeType`, which `tugboat_dio` relies on).
  - Bytes are decoded as UTF-8, replacing each maximal invalid subsequence
    with U+FFFD (the Unicode "maximal subpart" practice, as Dart's
    `utf8.decode(allowMalformed: true)` and Swift's
    `String(decoding:as: UTF8.self)` do). Kotlin: the JVM's
    `CodingErrorAction.REPLACE` decoder (OpenJDK 21, checked against Dart)
    matches except for an encoded surrogate (`ED A0..BF xx`), which it
    replaces with one U+FFFD where the practice gives three; Android's
    decoder must be checked on device, and a host whose decoder differs
    decodes with its own maximal-subpart decoder.
  - Complete and JSON: send `{"jsonText": <decoded body>}`.
  - Otherwise: send `{"value": <decoded text>}`, cut to the complete
    characters of the first 4100 bytes (any prefix longer than 4096 UTF-8
    bytes keeps the text body exact).

  So a JSON body over 64 KiB is recorded as `text` where Dio would record a
  json `serialized_prefix`. Both are cut to 4096 bytes; only bodies Dart
  truncates anyway are affected.
- Bodies for status codes below 400 are never read or sent.

Encoding a value body (the root is depth 0), in visit order:

- A list, map, or iterable at depth 6 or more is sent as
  `{"unsupported": true}`. Strings, numbers, booleans, and `null` at that
  depth are still sent.
- Per collection: send only the first 128 items (a map's first 128 entries,
  each non-string key counting as one entry of its run), then
  `"omitted": n` with `n ≥ 1` when there are more. Items past the 128th are
  never read.
- A string or a key longer than 4097 UTF-16 units is cut to its first 4097
  units. A cut can make two keys equal; the engine keeps both.
- The counted values are what Dart encodes within those caps: every list,
  map, string, finite number, boolean, and `null` the host sends, except
  anything inside an `iterable` and the values under non-string keys (which
  are not sent). `unsupported`, non-finite doubles, and `ref` are not
  counted, and neither is the key of an entry whose value is not counted.
- Node budget: the host counts the counted values. When the count reaches
  4097, it stops.
- Text budget: the host adds up the UTF-16 units of every counted string and
  of the key of every entry whose value is counted. After writing the
  string or key that takes the total past 4096, it stops (a key it stops
  after is sent with the value `null`).
- Stopping means writing nothing more and closing the open collections
  as they are. A collection closed early carries no `"omitted"`: in a body
  only the 128-item cap uses `omitted` (in parameters, the rules of section
  4.4 do).

Both budgets are exact. Each counted value adds at least one byte to Dart's
encoding, and each UTF-16 unit of a counted string or key at least one
byte, so the encoding is past 4096 bytes before the cut and the
`serialized_prefix` is unchanged. Together they bound a value body to
about 8,200 units of text and 4,097 values, well within the engine's
message size.

Not elided: `name` and `source` are sent in full (trimming needs both ends),
and `jsonText` must be the complete body.

### 4.6 Tokens and timing (unchanged host work)

The host's network-call token keeps `startMonoUs` from the host monotonic
clock (section 5) at begin, sends one `evidence.networkCall` on the first
`complete`/`fail`, and ignores later ones. Method and route validity are
decided by the engine at that point, so a token always looks live to the
app. Failures never reach the app: encoding errors drop the evidence.

### 4.7 One call, one record: stacked adapters (BLE-648)

An app can end up with two Tugboat adapters over the same client (a client
built from one that already has the adapter, an adapter installed in a library
and again in the app). Each network call is recorded once. The rule:

- **The outermost adapter owns the call.** Inner adapters see the mark and
  record nothing: no token, no route resolver, no evidence.
- **The mark is an in-process property of the request**, never a header, a
  URL part or anything sent to the server: a Dio `extra` entry, an OkHttp
  request tag or call-keyed thread-local, a `URLProtocol` property, a Dart zone
  value. It is built only for a stack that can have a second adapter, and only
  when the outer adapter is recording (a dormant adapter builds none).
- **Install one adapter per client stack.** The guards below are a safety net
  for mistakes, not a way to compose adapters.

| Stack | Second adapter | Guard |
|---|---|---|
| Android: two `TugboatOkHttpInterceptor`s in one OkHttp chain | Same client twice, or a client built from one with it | Thread-local holding the `Call` being recorded (`ActiveCalls`): the inner interceptor sees its own call active and proceeds. A call an interceptor makes itself is another `Call`, recorded on its own. Pinned by `TugboatOkHttpInterceptorTest.installedTwiceItRecordsOnce`. |
| Apple: `Tugboat.data(for:)` on an instrumented session | The helper and the session's delegate | The helper hands URLSession a task delegate that marks the task as recorded by the helper, so the session's recorder skips it. Pinned by `DataHelperTests.testOnAnInstrumentedSessionTheCallIsRecordedOnce`. |
| Flutter: `tugboat_dio` twice on one `Dio` | Two `TugboatDioInterceptor`s | `extra['tugboat.network_call']` holds the call: a second interceptor finds the key and only counts an attempt. `install` also refuses a duplicate. |
| Flutter: `TugboatHttpClient` wrapping another | A client over a client | Dart zone value on the inner send, keyed by method and URL: the inner client forwards without recording. Another request made while it runs is its own call. Pinned by `tugboat_http_test.dart`. |
| Flutter: `tugboat_dio` over a `package:http` client that is a `TugboatHttpClient` | Dio's HTTP adapter wraps a `TugboatHttpClient` | **Not guarded; docs only.** Dio's `extra` is not visible to the `http` client and the call crosses a Dio adapter, so both record. Use one adapter per client stack. |
| Flutter: `tugboat_http` or `tugboat_dio` over `cupertino_http`, `cronet_http` or `ok_http` | None | **Cannot double record.** Checked against `cupertino_http` 3.1.1 (its own `URLSession` and delegate), `cronet_http` 1.10.2 (Cronet, not OkHttp) and `ok_http` 0.1.0 (its own `OkHttpClient`, redirect interceptor only). The Flutter plugin installs no native network capture, so no native adapter sits under the Dart one. |
| React Native | None | Native capture records once: a single `TugboatHTTPRequestHandler` (iOS) or `OkHttpClientProvider` factory interceptor (Android) sits under `fetch`, `XMLHttpRequest` and libraries built on them. There is no JS adapter, so no mark is needed. |

## 5. Error-body URL rules (BLE-623)

`errorBodyDenyUrls`, `errorBodyUrls`, and `requestUrls` move `tugboat_dio`'s
`errorBodyDenyUrls` / `errorBodyUrls` (BLE-575, `error_body_url_policy.dart`) into
the engine, so OkHttp, URLSession, Alamofire, and the React Native package apply
exactly Flutter's rules. A host sends the two lists as its app configured them and
the host and path of every URL the call went through. The engine decides whether the
error body (which the host may have read already) is kept. A refused body is
absent from the record, as if the host had sent none: `errorResponseBody` and
`errorResponseBodyCapture` are both omitted; the call, its status, and its
duration are recorded as usual.

The three fields are additive: a message without them is unchanged.

**Restricted or not.** The rules restrict nothing when `errorBodyDenyUrls` is empty
or absent and `errorBodyUrls` is absent: `requestUrls` is then ignored and may be
omitted. Otherwise (a non-empty deny list, or any allow list, an empty one included)
the policy is *restricted*.

**Patterns** (Dart `compileUrlGlob`). A pattern is `host[/path]`. It is trimmed
(Dart `String.trim`), runs of `*` collapse to one, and matching ignores ASCII case.
It is split at its first `/`: the part before it is the host glob, compared to the
URL host only, so a `*` there never reaches into the path; the rest, starting at `/`,
is the path glob, where `*` matches any run of characters, slashes included. A
pattern without `/` is a bare host glob and matches that host with any path. `*` is the
only wildcard, and the glob is anchored at both ends. A pattern is **unusable** when
it is blank or starts with `/`; contains a character at or below U+0020, DEL, or
above ASCII, `?` or `#`; has `:`, `@`, `[`, or `]` in the host part; has any of `[ ] { } | ^ " < >`, a backtick, or a
backslash in the path part, a `//`, a `.` or `..` segment, a `%` not followed by two
hex digits, or an escape of an unreserved character (`%41`, `%7E`, `%2D`, `%2E`, `%5F`).
Unusable patterns never throw.

**Matching.** A URL is `{host, path}`. The host is the ASCII form of the URL's host:
punycode for an internationalized name (`xn--bcher-kva.example`, never `bücher.example`),
without brackets for an IPv6 literal. Hosts send it as their URL type reads it (OkHttp
`HttpUrl.host`, Swift `URL.host`) and the engine lowercases ASCII again. (Dart's own `Uri`
gives `b%c3%bccher.example` for a URL written in Unicode, so a Unicode host cannot be
named by an ASCII pattern there; write the punycode name.) The host sends the path raw, as
the request has it, percent-encoded, and **the engine normalises it once** so every host
agrees with Flutter's `hostAndPathOf`. In this order: escapes of unreserved characters are
decoded (`/%61dmin` is `/admin`, `%7E` is `~`, `%2e` is `.`), `[` and `]` are encoded as
`%5B` and `%5D`, `.` and `..` segments are resolved (RFC 3986; an empty segment counts, so
`/a//../b` is `/a/b`), runs of `/` are collapsed to one, and an empty path is `/`. The path
is then compared lowercased. Only host and path are ever compared: the query, fragment,
user-info, and port never reach the engine. `conformance/url_path_vectors.json` pins raw
URL to host and path for the engine, Dart, OkHttp and Swift.

**Decision** (Dart `ErrorBodyUrlPolicy.permits`). In order:

1. Any unusable pattern in `errorBodyDenyUrls`: no body, for any URL (fail closed).
2. Restricted but `requestUrls` is absent or empty (the host could not read a URL): no body.
3. For every URL in `requestUrls`: a match in `errorBodyDenyUrls` means no body; and when
   `errorBodyUrls` is present, a URL matching none of its usable patterns means no body.
   So a deny match always wins over an allow match, and an allow list must allow the
   request URL and every redirect hop. An unusable pattern in `errorBodyUrls` is skipped:
   an allow list with no usable pattern allows nothing.
4. Otherwise the body is kept, by section 3.2.

A host that cannot see redirect hops (a helper that only knows the request and the
final response) sends the URLs it has.

`conformance/evidence/network_call/url-*.json` pin these rules. The C++ runner runs them
on the engine, and `tugboat_dio`'s `error_body_url_conformance_test.dart` runs them on
the Dart policy (the `tugboat` package's runner skips them with `runners: ["cpp"]`: its
recorder has no URL input).

## 6. Errors: `evidence.error` (BLE-651)

`evidence.error` records one `error` event: an exception the app reported or a
hook caught, with its chained causes ([ADR 0011](../../../docs/decisions/0011-error-and-crash-reporting.md),
decision 1). It travels in the session's normal event batch, like
`network_call`; there is no separate endpoint. The engine applies every limit
and the message policy below. Flutter applies the same rules in Dart
(`snapshotErrorPayload` in `package:tugboat`'s `error_event.dart`, called by
`TugboatEvidenceRecorder.recordError`). `conformance/evidence/error/` pins
both, and both runners run it.

**Off by default.** No SDK sends this message until the app sets
`errorTracking`. The collector accepts `error` from the release that adds
error events (BLE-651); an older collector stores it as a generic event
without checking it
([collector contract](../../../docs/integration/collector.md#errors)).

### 6.1 Message

`{level, messages, exceptions, buildId?, properties?, atMonoUs?}`

| Field | Type | Meaning |
| --- | --- | --- |
| `level` | string | `error`: the app survived it. `fatal`: an uncaught exception that ends the process. Anything else rejects the message. |
| `messages` | string | The message policy. `keep`: each `value` is cut to 1024 UTF-16 units. `drop`: no `value` is recorded (messages can hold user data). Anything else rejects the message. |
| `exceptions` | array | The thrown exception first, then its cause, then the cause's cause, and so on. Entries below. |
| `buildId` | string, optional | The build identifier stacks are symbolicated against later (Dart `build_id`, a native build UUID, ...). Trimmed (Dart `String.trim`) and cut to 128 units. Empty after trimming: omitted. |
| `properties` | value, optional | A `map` value (section 2) of app-supplied properties, bounded by the parameter rules of section 3.1 under `allow_all` (64 keys, depth 4, 256 collection items, 1024-unit strings, 16 KiB encoded). |
| `atMonoUs` | integer, optional | Fact time, in [0, 2^62]. Default `at.monoUs`. A host recording a fatal error passes the time it caught it. |

An `exceptions` entry is `{type, value?, mechanism, stacktrace?}`:

| Field | Type | Meaning |
| --- | --- | --- |
| `type` | string | The runtime type name (`StateError`, `java.lang.IllegalStateException`, `NSInvalidArgumentException`, `TypeError`). Trimmed and cut to 256 units. Empty after trimming: the entry is left out and counted in `droppedExceptions`. |
| `value` | string, optional | The message. Not trimmed. Under `keep`, cut to 1024 units (a cut inside a surrogate pair keeps the lone high surrogate, as Dart `substring` does). Under `drop`, never recorded. Empty: omitted. |
| `mechanism` | object | `{type, handled}`. `type` (string) says where the error came from: `manual`, `flutter_error`, `platform_dispatcher`, `uncaught_exception_handler`, `nsexception`, `js_global`, `unhandled_rejection`. The list is open: an unknown type is kept. Trimmed and cut to 64 units; empty after trimming: `generic`. `handled` (boolean, required) says whether the app handled it. |
| `stacktrace` | object, optional | `{type: "raw", raw}`: the stack in the runtime's own text form. Only `raw` is accepted in v1 (parsed `frames` and symbolication come later without changing the shape). `raw` keeps its first 128 lines (everything up to and including the 128th `\n`; `\r` is ordinary text), then the longest prefix of whole code points within 16384 UTF-8 bytes (a lone surrogate counts 3, as Dart's `utf8.encode` writes U+FFFD). Empty: omitted. |

Only the first 10 entries are read. Each further entry adds 1 to
`droppedExceptions`. When no entry with a type is left (an empty list
included), nothing is recorded.

A wrong JSON type, an unknown key, a missing `mechanism` or `handled`, or a
`stacktrace.type` other than `raw` rejects the message (`invalid_message`).
Those are host bugs that Dart's typed API cannot make.

### 6.2 Recorded data

The recorded `error` data is, in this key order:

```json
{
  "level": "error",
  "exceptions": [
    {
      "type": "StateError",
      "value": "Bad state: no element",
      "mechanism": {"type": "flutter_error", "handled": false},
      "stacktrace": {"type": "raw", "raw": "#0 ...\n#1 ...\n"}
    }
  ],
  "buildId": "5f2b8c1e9a7d4e3f",
  "screen": "/checkout",
  "properties": {},
  "capture": {"messages": "keep", "truncated": false, "droppedExceptions": 0, "droppedProperties": 0}
}
```

- Exception keys are in the order `type`, `value?`, `mechanism {type, handled}`,
  `stacktrace? {type, raw}`.
- `buildId` is omitted when absent or empty.
- `screen` is the visible route when the engine records the error (the route
  an interaction would record, section 8 of the stateful design). Omitted when
  no route is visible. The engine fills it in; hosts do not send it. Flutter's
  controller passes its current route to `recordError`.
- `properties` is always present: `{}` when none was sent or none was kept.
- `capture.messages` is the policy. `capture.truncated` is true when anything
  was cut or left out: a type, value, mechanism type, stack or build id cut, an
  exception left out, or a property dropped. Dropping messages under `drop` is
  the policy, not a cut, and does not set it. `droppedExceptions` counts the
  entries left out; `droppedProperties` is the parameter rules' `droppedCount`.

### 6.3 Limits

| Limit | Value | Measured in |
| --- | --- | --- |
| Exceptions per event | 10 | entries, the thrown one first |
| `type` | 256 | UTF-16 units, after trimming |
| `value` | 1024 | UTF-16 units, not trimmed |
| `mechanism.type` | 64 | UTF-16 units, after trimming |
| `stacktrace.raw` lines | 128 | lines (`\n`) |
| `stacktrace.raw` size | 16384 | UTF-8 bytes, after the line cut |
| `buildId` | 128 | UTF-16 units, after trimming |
| `properties` | section 3.1 | as event parameters, `allow_all` |

Why these: 1024 units is the parameter string limit and Sentry's long-standing
default for a message. 128 lines covers the crash site and the frames that led
to it in every runtime we capture (a release Dart stack is usually under 60
frames); 16 KiB holds 128 typical frames. Ten chained causes is more than any
runtime produces in practice. The worst case is about 170 KiB per event, which
the 1 MiB message limit holds; a typical error is 2 to 8 KiB.

### 6.4 Host obligations

A host (Kotlin, Swift, the React Native package) sends the message from its
`captureException` and its hooks. Recording an error never throws to the app
and never changes whether the app crashes.

- **Causes.** Walk the cause chain (`Throwable.cause`, `NSUnderlyingErrorKey`,
  JavaScript `Error.cause`) from the thrown exception, stopping at the 11th
  entry or at an exception already in the list (a cycle). Sending the 11th lets
  the engine count the cut.
- **Elision (mandatory, so a message stays far below 1 MiB, and exact):** send
  `value` cut to its first 1025 UTF-16 units, and `raw` cut first to its first
  129 lines (up to and including the 129th `\n`), then to the complete
  characters of its first 16388 UTF-8 bytes. Under `drop`, send no `value`.
  Any prefix past the limit leaves the engine's cut, and its `truncated`,
  unchanged.
- **Properties** follow sections 4.1 to 4.4 with the `allow_all` rules.
- **Fatal errors.** A host recording a `fatal` error is about to lose the
  process. It writes the message to disk synchronously in its handler and sends
  it on the next launch (ADR 0011). That persistence is host work; the engine
  records the message like any other when it arrives.
- **Build id.** Send the build identifier symbols are uploaded under, when the
  host knows it.
