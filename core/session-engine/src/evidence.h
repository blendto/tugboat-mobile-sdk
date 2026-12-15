// External-event and network-call evidence: Flutter's parameter policy,
// limits, and normalization, written once for every host
// (docs/evidence-messages.md). Inputs are decoded evidence values
// (evidence_value.h). Not part of the C ABI.
#ifndef TUGBOAT_SESSION_ENGINE_EVIDENCE_H
#define TUGBOAT_SESSION_ENGINE_EVIDENCE_H

#include <cstddef>
#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

#include "evidence_value.h"
#include "json.h"
#include "models.h"

namespace tugboat {
namespace engine {

// Dart `TugboatParameterLimits`.
struct ParameterLimits {
  static constexpr size_t kMaxDepth = 4;
  static constexpr size_t kMaxTopLevelKeys = 64;
  static constexpr size_t kMaxCollectionItems = 256;
  static constexpr size_t kMaxKeyLength = 128;
  static constexpr size_t kMaxStringLength = 1024;
  static constexpr size_t kMaxEncodedBytes = 16 * 1024;
  static constexpr size_t kMaxNameLength = 256;
  static constexpr size_t kMaxSourceLength = 128;
};

// Dart `TugboatNetworkLimits`.
struct NetworkLimits {
  static constexpr size_t kMaxMethodLength = 16;
  static constexpr size_t kMaxRouteLength = 256;
  static constexpr size_t kMaxErrorResponseBodyBytes = 4 * 1024;
  static constexpr size_t kMaxErrorResponseBodyDepth = 6;
  static constexpr size_t kMaxErrorResponseBodyCollectionItems = 128;
};

enum class ParameterMode { kNamesOnly, kAllowList, kTransform, kAllowAll };

// `names_only`, `allow_list`, `transform`, `allow_all`.
std::optional<ParameterMode> parse_parameter_mode(const std::string& name);
const char* parameter_mode_name(ParameterMode mode);

struct ParameterPolicy {
  ParameterMode mode = ParameterMode::kAllowAll;
  std::vector<std::string> allowed_keys;  // sorted, for allow_list
};

// Dart `boundExternalLabel`: trimmed, cut to `max_units` UTF-16 units;
// nullopt when empty after trimming.
std::optional<std::string> bound_external_label(std::string_view value,
                                                size_t max_units);

// Dart `TugboatParameterSnapshot`: the listed keys, the kept values (nullopt
// when none are kept), and the capture counts.
struct ParameterSnapshot {
  Value keys = Value::array();
  std::optional<Value> parameters;
  int64_t dropped = 0;
  bool truncated = false;
};

// Dart `snapshotExternalParameters` (section 3.1 of evidence-messages.md).
// `parameters` is the decoded parameters map, or nullptr.
ParameterSnapshot snapshot_parameters(const ParameterPolicy& policy,
                                      const EvidenceValue* parameters);

// The `external_event` data (Dart `recordExternalEvent`), or nullopt when
// the name is empty after trimming (nothing is recorded). `parameters` is
// the decoded parameters map, or nullptr.
std::optional<Value> external_event_data(
    std::string_view name, const std::optional<std::string>& source,
    const ParameterPolicy& policy, const EvidenceValue* parameters);

// Dart `normalizeNetworkMethod`: trimmed, upper-cased, at most 16 UTF-16
// units. Upper-casing is Dart's, code point by code point, from a table
// generated from Dart (method_upper_table.h).
std::optional<std::string> normalize_network_method(std::string_view method);

// Dart `normalizeNetworkRoute`.
std::optional<std::string> normalize_network_route(std::string_view route);

// `errorResponseBody`: a decoded value (`{"value"}`) or JSON text the
// engine decodes as Dart's `jsonDecode` would (`{"jsonText"}`).
struct ErrorBody {
  std::optional<EvidenceValue> value;
  std::string json_text;
};

// Dart `TugboatNetworkErrorBodySnapshot`.
struct ErrorBodySnapshot {
  Value value;
  std::string format;  // `text` or `json`
  std::string representation = "native";
  bool truncated = false;
};

// Dart `snapshotNetworkErrorResponseBody`; nullopt for no body.
std::optional<ErrorBodySnapshot> snapshot_error_body(const ErrorBody& body);

// Dart `TugboatNetworkOutcome`.
enum class NetworkOutcome { kResponse, kNetworkError, kCancelled };

std::optional<NetworkOutcome> parse_network_outcome(const std::string& name);
const char* network_outcome_name(NetworkOutcome outcome);

// A finished call as the host reports it.
struct NetworkCall {
  std::string method;  // as sent, normalized when recorded
  std::string route;
  std::optional<int64_t> status_code;
  NetworkOutcome outcome = NetworkOutcome::kResponse;
  std::optional<int64_t> attempt_count;
  std::optional<ErrorBody> error_body;
};

// The `network_call` data (Dart `_finishNetworkCall`) for the normalized
// `method` and `route`. The body is read only for status >= 400.
Value network_call_data(const NetworkCall& call, std::string method,
                        std::string route, int64_t duration_ms);

// Dart `TugboatErrorLimits` (docs/evidence-messages.md section 6).
struct ErrorLimits {
  static constexpr size_t kMaxExceptions = 10;
  static constexpr size_t kMaxTypeLength = 256;
  static constexpr size_t kMaxValueLength = 1024;
  static constexpr size_t kMaxMechanismTypeLength = 64;
  static constexpr size_t kMaxStackLines = 128;
  static constexpr size_t kMaxStackBytes = 16 * 1024;
  static constexpr size_t kMaxBuildIdLength = 128;
};

// Dart `TugboatErrorLevel`: `error` (the app survived it) or `fatal` (it
// ended the process).
enum class ErrorLevel { kError, kFatal };

std::optional<ErrorLevel> parse_error_level(const std::string& name);
const char* error_level_name(ErrorLevel level);

// Dart `TugboatErrorMessagePolicy`: `keep` cuts each message to
// `kMaxValueLength`, `drop` sends none.
enum class ErrorMessages { kKeep, kDrop };

std::optional<ErrorMessages> parse_error_messages(const std::string& name);
const char* error_messages_name(ErrorMessages messages);

// One entry of `exceptions`, as the host sends it.
struct ErrorException {
  std::string type;
  std::optional<std::string> value;
  std::string mechanism_type;
  bool handled = false;
  std::optional<std::string> raw_stack;  // `stacktrace.raw`
};

// One `evidence.error` message, as the host sends it.
struct ErrorReport {
  ErrorLevel level = ErrorLevel::kError;
  ErrorMessages messages = ErrorMessages::kKeep;
  std::vector<ErrorException> exceptions;  // the thrown one, then its causes
  std::optional<std::string> build_id;
  std::optional<EvidenceValue> properties;  // a parameters `map` value
};

// Dart `boundRawStack`: the first `kMaxStackLines` lines (everything up to
// and including the `kMaxStackLines`-th `\n`), then the longest prefix of
// whole code points within `kMaxStackBytes` UTF-8 bytes. Sets `*truncated`
// when anything was cut.
std::string bound_raw_stack(std::string_view raw, bool* truncated);

// The `error` data (Dart `snapshotErrorPayload`), or nullopt when no
// exception with a type is left (nothing is recorded). `screen` is the
// visible route when the error is recorded.
std::optional<Value> error_data(const ErrorReport& report,
                                const OptString& screen);

}  // namespace engine
}  // namespace tugboat

#endif  // TUGBOAT_SESSION_ENGINE_EVIDENCE_H
