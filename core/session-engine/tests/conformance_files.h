// Files under <repo>/conformance/ that are shared inputs, not fixtures. Used
// by the conformance runner and the unit tests that read them.
#ifndef TUGBOAT_SESSION_ENGINE_TESTS_CONFORMANCE_FILES_H
#define TUGBOAT_SESSION_ENGINE_TESTS_CONFORMANCE_FILES_H

namespace conformance {

// Shared Retry-After parser vectors (C++ engine and Dart sink).
constexpr char kRetryAfterVectorsFile[] = "retry_after_vectors.json";

// Shared session/event id format vectors (C++ engine and Dart), BLE-618.
constexpr char kCaptureIdVectorsFile[] = "capture_id_vectors.json";

// Shared tap press duration and routeKey vectors (C++ engine and Dart),
// BLE-619.
constexpr char kInteractionPayloadVectorsFile[] =
    "interaction_payload_vectors.json";

// Raw URL to the host and path the per-URL error-body rules compare (BLE-623):
// the engine checks its path normalisation, Dart, OkHttp and Swift check how
// they read a URL.
constexpr char kUrlPathVectorsFile[] = "url_path_vectors.json";

// Accepted and rejected React Native testIDs, read by the platform hosts' tests
// (Android now, Swift in BLE-683); the engine neither reads nor runs it.
constexpr char kReactNativeTestIdFile[] =
    "fingerprint/react_native_testid/usable.json";

// `<Tugboat.Sensitive>` is transparent to the path: the same canonical path
// with and without the wrapper. Read by the platform hosts' tests (BLE-644);
// the engine neither reads nor runs it.
constexpr char kReactNativeMaskFile[] =
    "fingerprint/react_native_mask/transparent.json";
// React Native list rows: trees with the native index hint and the path of a tap (BLE-729),
// read by the platform hosts' tests; the engine neither reads nor runs it.
constexpr char kReactNativeListItemFile[] =
    "fingerprint/react_native_list_item/rows.json";
// React Native screen markers are an ordinal scope: trees and the path of a tap (BLE-738),
// read by the platform hosts' tests; the engine neither reads nor runs it.
constexpr char kReactNativeRouteMarkerFile[] =
    "fingerprint/react_native_route_marker/scope.json";

// The route a React Native network call is recorded with, from `networkRoutes` and
// `networkUnmatchedRoutes` (BLE-671). Read by the React Native hosts' tests and `npm test`; the
// engine neither reads nor runs it.
constexpr char kNetworkRoutePatternsFile[] = "network/route_patterns.json";

// Whether a gesture's down point lies inside a sensitive region, per toolkit
// host (BLE-688): marked node, marked ancestor, padding, sibling, overlay,
// undecidable. Read by the host children's tests; the engine neither reads nor
// runs it.
constexpr char kSensitiveHitFile[] = "fingerprint/sensitive_hit/cases.json";

}  // namespace conformance

#endif  // TUGBOAT_SESSION_ENGINE_TESTS_CONFORMANCE_FILES_H
