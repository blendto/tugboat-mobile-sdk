// `evidence.externalEvent`, `evidence.networkCall` and `evidence.error`
// (docs/evidence-messages.md): host evidence the engine bounds and
// normalizes itself, as Flutter's `TugboatEvidenceRecorder` does.
#include <algorithm>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "clock.h"
#include "evidence.h"
#include "evidence_url_rules.h"
#include "evidence_value.h"
#include "modules.h"
#include "navigation_view.h"
#include "recorder.h"
#include "result_frames.h"
#include "turn.h"

namespace tugboat {
namespace engine {

namespace {

// Records `data` as an evidence-stream event of `type` at `fact_mono_us`,
// without the action context (Dart `appendEvidence`).
void record_evidence(EngineState* state, Session& session, const char* type,
                     int64_t fact_mono_us, Value data, Output* out) {
  Event event = make_event(state, session, type, fact_mono_us);
  event.stream = EventStream::kEvidence;
  event.data = std::move(data);
  record_event(state, session, std::move(event), false, out);
}

// ------------------------------------------------- evidence.externalEvent

class RecordExternalEvent final : public Command {
 public:
  RecordExternalEvent(std::string name, std::optional<std::string> source,
                      ParameterPolicy policy,
                      std::optional<EvidenceValue> parameters,
                      int64_t fact_mono_us)
      : name_(std::move(name)),
        source_(std::move(source)),
        policy_(std::move(policy)),
        parameters_(std::move(parameters)),
        fact_mono_us_(fact_mono_us) {}

  void apply(const ModuleRegistry&, EngineState* state,
             Output* out) override {
    std::optional<Value> data = external_event_data(
        name_, source_, policy_, parameters_ ? &*parameters_ : nullptr);
    if (!data) {
      return;  // Dart `invalid_name`: nothing recorded
    }
    record_evidence(state, *state->live_session(), "external_event",
                    fact_mono_us_, std::move(*data), out);
  }

 private:
  std::string name_;
  std::optional<std::string> source_;
  ParameterPolicy policy_;
  std::optional<EvidenceValue> parameters_;
  int64_t fact_mono_us_;
};

bool decode_policy(const ObjectReader& r, ParameterPolicy* policy,
                   Error* error) {
  const Value* json = nullptr;
  if (!r.req_object("policy", &json)) {
    return false;
  }
  const ObjectReader p(*json, r.child("policy"), error);
  std::string mode;
  const Value* keys = nullptr;
  if (!p.check_keys({"mode", "allowedKeys"}) || !p.req_string("mode", &mode)) {
    return false;
  }
  const std::optional<ParameterMode> parsed = parse_parameter_mode(mode);
  if (!parsed) {
    return p.reject("mode",
                    "expected names_only, allow_list, transform, or allow_all");
  }
  policy->mode = *parsed;
  if (*parsed != ParameterMode::kAllowList) {
    return reject_present(p, {"allowedKeys"}, "only with allow_list");
  }
  if (!p.req_array("allowedKeys", &keys)) {
    return false;
  }
  for (const Value& key : keys->items()) {
    if (!key.is_string()) {
      return p.reject("allowedKeys", "expected strings");
    }
    policy->allowed_keys.push_back(key.as_string());
  }
  std::sort(policy->allowed_keys.begin(), policy->allowed_keys.end());
  return true;
}

// A parameters `map` value under `key` (`parameters`, or an error's
// `properties`).
bool decode_parameters(const ObjectReader& r, const char* key,
                       const ParameterPolicy& policy,
                       std::optional<EvidenceValue>* out, Error* error) {
  const Value* json = r.get(key);
  if (json == nullptr) {
    return true;
  }
  EvidenceValue parameters;
  if (!decode_parameters_map(*json, policy.mode == ParameterMode::kTransform,
                             r.child(key), &parameters, error)) {
    return false;
  }
  *out = std::move(parameters);
  return true;
}

std::unique_ptr<Command> decode_external_event(const CommandInput& in,
                                               Error* error) {
  const ObjectReader r(in.input, in.path, error);
  std::string name;
  std::optional<std::string> source;
  ParameterPolicy policy;
  std::optional<EvidenceValue> parameters;
  std::optional<int64_t> fact_mono_us;
  if (!r.check_keys({"name", "source", "policy", "parameters", "atMonoUs"}) ||
      !r.req_string("name", &name) || !r.opt_string("source", &source) ||
      !decode_policy(r, &policy, error) ||
      !decode_parameters(r, "parameters", policy, &parameters, error) ||
      !decode_mono_us(r, "atMonoUs", &fact_mono_us)) {
    return nullptr;
  }
  return std::make_unique<RecordExternalEvent>(
      std::move(name), std::move(source), std::move(policy),
      std::move(parameters), fact_mono_us.value_or(in.at->mono_us));
}

// --------------------------------------------------- evidence.networkCall

class RecordNetworkCall final : public Command {
 public:
  RecordNetworkCall(NetworkCall call, int64_t start_mono_us,
                    int64_t end_mono_us)
      : call_(std::move(call)),
        start_mono_us_(start_mono_us),
        end_mono_us_(end_mono_us) {}

  void apply(const ModuleRegistry&, EngineState* state,
             Output* out) override {
    Session& session = *state->live_session();
    if (start_mono_us_ < session.header().start_mono_us) {
      return;  // begun before this session: Dart's no-op or stale token
    }
    std::optional<std::string> method = normalize_network_method(call_.method);
    std::optional<std::string> route = normalize_network_route(call_.route);
    if (!method || !route) {
      return;  // Dart `invalid_route`: a no-op token
    }
    const int64_t duration_ms = std::clamp<int64_t>(
        session.at_ms(end_mono_us_) - session.at_ms(start_mono_us_), 0,
        kOneDayMs);  // Dart `_finishNetworkCall` clamps durations to a day
    // Dart stamps the finish (`atMs: nowMs()`), not the start.
    Event event = make_event(state, session, "network_call", end_mono_us_);
    event.stream = EventStream::kEvidence;
    event.data = network_call_data(call_, std::move(*method),
                                   std::move(*route), duration_ms);
    // BLE-782: a call a tap caused waits for its result frame.
    Turn turn{state, &session, At{end_mono_us_, std::nullopt}, out};
    if (result_frames_take_network_call(
            turn, session.at_ms(start_mono_us_), &event)) {
      return;
    }
    record_event(state, session, std::move(event), false, out);
  }

 private:
  NetworkCall call_;
  int64_t start_mono_us_;
  int64_t end_mono_us_;
};

// `{"value": v}` or `{"jsonText": t}`, validated whatever the status.
bool decode_error_body(const ObjectReader& r, std::optional<ErrorBody>* out,
                       Error* error) {
  const Value* json = nullptr;
  if (!r.opt_object("errorResponseBody", &json)) {
    return false;
  }
  if (json == nullptr) {
    return true;
  }
  const std::string path = r.child("errorResponseBody");
  const ObjectReader b(*json, path, error);
  std::optional<std::string> text;
  if (!b.check_keys({"value", "jsonText"}) ||
      !b.opt_string("jsonText", &text)) {
    return false;
  }
  const Value* value = json->find("value");
  if ((value != nullptr) == text.has_value()) {
    return invalid(error, path, "expected exactly one of value or jsonText");
  }
  ErrorBody body;
  if (value != nullptr) {
    body.value.emplace();
    if (!decode_evidence_value(*value, EvidenceContext::kErrorBody,
                               b.child("value"), &*body.value, error)) {
      return false;
    }
  } else {
    body.json_text = std::move(*text);
  }
  *out = std::move(body);
  return true;
}

// An array of strings under `key`: nullopt when absent or null.
bool read_string_list(const ObjectReader& r, const char* key,
                      std::optional<std::vector<std::string>>* out) {
  const Value* list = r.get(key);
  if (list == nullptr) {
    return true;
  }
  if (!list->is_array()) {
    return r.reject(key, "expected an array of strings");
  }
  std::vector<std::string> strings;
  for (const Value& item : list->items()) {
    if (!item.is_string()) {
      return r.reject(key, "expected an array of strings");
    }
    strings.push_back(item.as_string());
  }
  *out = std::move(strings);
  return true;
}

// `requestUrls`: `[{host, path}, ...]`, the request URL then each redirect hop.
bool read_request_urls(const ObjectReader& r,
                       std::vector<UrlHostPath>* urls, Error* error) {
  const Value* list = r.get("requestUrls");
  if (list == nullptr) {
    return true;
  }
  if (!list->is_array()) {
    return r.reject("requestUrls", "expected an array of {host, path}");
  }
  size_t index = 0;
  for (const Value& item : list->items()) {
    const std::string path =
        r.child("requestUrls") + "[" + std::to_string(index++) + "]";
    if (!item.is_object()) {
      return invalid(error, path, "expected {host, path}");
    }
    const ObjectReader u(item, path, error);
    UrlHostPath url;
    if (!u.check_keys({"host", "path"}) || !u.req_string("host", &url.host) ||
        !u.req_string("path", &url.path)) {
      return false;
    }
    urls->push_back(std::move(url));
  }
  return true;
}

// Drops the error body when the URL rules do not permit it (BLE-623).
bool apply_error_body_url_rules(const ObjectReader& r, NetworkCall* call,
                                Error* error) {
  std::optional<std::vector<std::string>> deny;
  std::optional<std::vector<std::string>> allow;
  std::vector<UrlHostPath> urls;
  if (!read_string_list(r, "errorBodyDenyUrls", &deny) ||
      !read_string_list(r, "errorBodyUrls", &allow) ||
      !read_request_urls(r, &urls, error)) {
    return false;
  }
  const ErrorBodyUrlPolicy policy(deny.value_or(std::vector<std::string>()),
                                  allow);
  if (!policy.is_unrestricted() && !policy.permits(urls)) {
    call->error_body.reset();
  }
  return true;
}

bool decode_outcome(const ObjectReader& r, NetworkOutcome* outcome) {
  std::string name;
  if (!r.req_string("outcome", &name)) {
    return false;
  }
  const std::optional<NetworkOutcome> parsed = parse_network_outcome(name);
  if (!parsed) {
    return r.reject("outcome",
                    "expected response, network_error, or cancelled");
  }
  *outcome = *parsed;
  return true;
}

std::unique_ptr<Command> decode_network_call(const CommandInput& in,
                                             Error* error) {
  const ObjectReader r(in.input, in.path, error);
  NetworkCall call;
  std::optional<int64_t> start;
  std::optional<int64_t> end;
  if (!r.check_keys({"method", "route", "startMonoUs", "endMonoUs",
                     "statusCode", "outcome", "attemptCount",
                     "errorResponseBody", "errorBodyDenyUrls", "errorBodyUrls",
                     "requestUrls"}) ||
      !r.req_string("method", &call.method) ||
      !r.req_string("route", &call.route) ||
      !decode_mono_us(r, "startMonoUs", &start) ||
      !decode_mono_us(r, "endMonoUs", &end) ||
      !r.opt_int("statusCode", &call.status_code) ||
      !decode_outcome(r, &call.outcome) ||
      !r.opt_int("attemptCount", &call.attempt_count) ||
      !decode_error_body(r, &call.error_body, error) ||
      !apply_error_body_url_rules(r, &call, error)) {
    return nullptr;
  }
  if (!start) {
    r.reject("startMonoUs", "required");
    return nullptr;
  }
  return std::make_unique<RecordNetworkCall>(std::move(call), *start,
                                             end.value_or(in.at->mono_us));
}

// --------------------------------------------------------- evidence.error

class RecordError final : public Command {
 public:
  RecordError(ErrorReport report, int64_t fact_mono_us)
      : report_(std::move(report)), fact_mono_us_(fact_mono_us) {}

  void apply(const ModuleRegistry&, EngineState* state,
             Output* out) override {
    // The screen is the visible route when the engine records the error.
    std::optional<Value> data =
        error_data(report_, current_route_stamp(*state).route);
    if (!data) {
      return;  // no exception with a type: nothing recorded
    }
    record_evidence(state, *state->live_session(), "error", fact_mono_us_,
                    std::move(*data), out);
  }

 private:
  ErrorReport report_;
  int64_t fact_mono_us_;
};

// `{type, value?, mechanism {type, handled}, stacktrace? {type: raw, raw}}`.
bool decode_exception(const Value& json, const std::string& path,
                      ErrorException* out, Error* error) {
  if (!json.is_object()) {
    return invalid(error, path, "expected an object");
  }
  const ObjectReader r(json, path, error);
  const Value* mechanism = nullptr;
  const Value* stacktrace = nullptr;
  if (!r.check_keys({"type", "value", "mechanism", "stacktrace"}) ||
      !r.req_string("type", &out->type) ||
      !r.opt_string("value", &out->value) ||
      !r.req_object("mechanism", &mechanism) ||
      !r.opt_object("stacktrace", &stacktrace)) {
    return false;
  }
  const ObjectReader m(*mechanism, r.child("mechanism"), error);
  std::optional<bool> handled;
  if (!m.check_keys({"type", "handled"}) ||
      !m.req_string("type", &out->mechanism_type) ||
      !m.opt_bool("handled", &handled)) {
    return false;
  }
  if (!handled) {
    return m.reject("handled", "required");
  }
  out->handled = *handled;
  if (stacktrace == nullptr) {
    return true;
  }
  const ObjectReader st(*stacktrace, r.child("stacktrace"), error);
  std::string type;
  std::string raw;
  if (!st.check_keys({"type", "raw"}) || !st.req_string("type", &type) ||
      !st.req_string("raw", &raw)) {
    return false;
  }
  if (type != "raw") {
    return st.reject("type", "expected raw");
  }
  out->raw_stack = std::move(raw);
  return true;
}

std::unique_ptr<Command> decode_error(const CommandInput& in, Error* error) {
  const ObjectReader r(in.input, in.path, error);
  ErrorReport report;
  std::string level;
  std::string messages;
  const Value* exceptions = nullptr;
  std::optional<int64_t> fact_mono_us;
  if (!r.check_keys({"level", "messages", "exceptions", "buildId",
                     "properties", "atMonoUs"}) ||
      !r.req_string("level", &level) || !r.req_string("messages", &messages) ||
      !r.req_array("exceptions", &exceptions) ||
      !r.opt_string("buildId", &report.build_id) ||
      !decode_mono_us(r, "atMonoUs", &fact_mono_us)) {
    return nullptr;
  }
  const std::optional<ErrorLevel> parsed_level = parse_error_level(level);
  if (!parsed_level) {
    r.reject("level", "expected error or fatal");
    return nullptr;
  }
  report.level = *parsed_level;
  const std::optional<ErrorMessages> parsed_messages =
      parse_error_messages(messages);
  if (!parsed_messages) {
    r.reject("messages", "expected keep or drop");
    return nullptr;
  }
  report.messages = *parsed_messages;
  size_t index = 0;
  for (const Value& item : exceptions->items()) {
    const std::string path =
        r.child("exceptions") + "[" + std::to_string(index++) + "]";
    ErrorException exception;
    if (!decode_exception(item, path, &exception, error)) {
      return nullptr;
    }
    report.exceptions.push_back(std::move(exception));
  }
  const ParameterPolicy allow_all;
  if (!decode_parameters(r, "properties", allow_all, &report.properties,
                         error)) {
    return nullptr;
  }
  return std::make_unique<RecordError>(std::move(report),
                                       fact_mono_us.value_or(in.at->mono_us));
}

}  // namespace

void register_evidence_messages_module(ModuleRegistry* registry) {
  registry->add_command("evidence.externalEvent",
                        {AtRule::kMono, SessionPolicy::kEventProducing,
                         decode_external_event});
  registry->add_command("evidence.networkCall",
                        {AtRule::kMono, SessionPolicy::kEventProducing,
                         decode_network_call});
  registry->add_command("evidence.error",
                        {AtRule::kMono, SessionPolicy::kEventProducing,
                         decode_error});
  // Only `evidence.error` records it, so its limits always apply.
  registry->add_engine_event_type("error");
}

}  // namespace engine
}  // namespace tugboat
