// Dart `snapshotErrorPayload` (docs/evidence-messages.md section 6): the
// `error` evidence data, with every limit and the message policy applied.
#include <cstddef>
#include <optional>
#include <string>
#include <string_view>
#include <utility>

#include "evidence.h"
#include "evidence_value.h"
#include "name_table.h"
#include "text.h"

namespace tugboat {
namespace engine {

namespace {

using Limits = ErrorLimits;

constexpr NamedValue<ErrorLevel> kLevels[] = {
    {"error", ErrorLevel::kError},
    {"fatal", ErrorLevel::kFatal},
};

constexpr NamedValue<ErrorMessages> kMessages[] = {
    {"keep", ErrorMessages::kKeep},
    {"drop", ErrorMessages::kDrop},
};

// The mechanism type when the host's is empty after trimming.
constexpr char kGenericMechanism[] = "generic";

// Dart `_boundLabel`: trimmed and cut to `max_units` UTF-16 units; nullopt
// when empty after trimming. Sets `*truncated` when it cut.
std::optional<std::string> bound_label(std::string_view value,
                                       size_t max_units, bool* truncated) {
  const std::string_view trimmed = dart_trim(value);
  if (trimmed.empty()) {
    return std::nullopt;
  }
  if (utf16_longer_than(trimmed, max_units)) {
    *truncated = true;
    return utf16_prefix(trimmed, max_units);
  }
  return std::string(trimmed);
}

// One `exceptions` entry, or nullopt when its type is empty after trimming.
std::optional<Value> exception_data(const ErrorException& exception,
                                    ErrorMessages messages, bool* truncated) {
  std::optional<std::string> type =
      bound_label(exception.type, Limits::kMaxTypeLength, truncated);
  if (!type) {
    return std::nullopt;
  }
  Value out = Value::object();
  out.set("type", Value::string(std::move(*type)));
  if (messages == ErrorMessages::kKeep && exception.value &&
      !exception.value->empty()) {
    if (utf16_longer_than(*exception.value, Limits::kMaxValueLength)) {
      *truncated = true;
      out.set("value", Value::string(utf16_prefix(*exception.value,
                                                  Limits::kMaxValueLength)));
    } else {
      out.set("value", Value::string(*exception.value));
    }
  }
  std::optional<std::string> mechanism_type = bound_label(
      exception.mechanism_type, Limits::kMaxMechanismTypeLength, truncated);
  Value mechanism = Value::object();
  mechanism.set("type",
                Value::string(mechanism_type ? std::move(*mechanism_type)
                                             : std::string(kGenericMechanism)));
  mechanism.set("handled", Value::boolean(exception.handled));
  out.set("mechanism", std::move(mechanism));
  if (exception.raw_stack && !exception.raw_stack->empty()) {
    Value stacktrace = Value::object();
    stacktrace.set("type", Value::string("raw"));
    stacktrace.set("raw",
                   Value::string(bound_raw_stack(*exception.raw_stack,
                                                 truncated)));
    out.set("stacktrace", std::move(stacktrace));
  }
  return out;
}

}  // namespace

std::optional<ErrorLevel> parse_error_level(const std::string& name) {
  return parse_name(kLevels, name);
}

const char* error_level_name(ErrorLevel level) {
  return name_of(kLevels, level);
}

std::optional<ErrorMessages> parse_error_messages(const std::string& name) {
  return parse_name(kMessages, name);
}

const char* error_messages_name(ErrorMessages messages) {
  return name_of(kMessages, messages);
}

std::string bound_raw_stack(std::string_view raw, bool* truncated) {
  // The first kMaxStackLines lines: everything up to and including the
  // kMaxStackLines-th newline.
  std::string_view lines = raw;
  size_t newlines = 0;
  for (size_t i = 0; i < raw.size(); ++i) {
    if (raw[i] == '\n' && ++newlines == Limits::kMaxStackLines) {
      lines = raw.substr(0, i + 1);
      break;
    }
  }
  const std::string_view bounded = utf8_prefix(lines, Limits::kMaxStackBytes);
  if (bounded.size() != raw.size()) {
    *truncated = true;
  }
  return std::string(bounded);
}

std::optional<Value> error_data(const ErrorReport& report,
                                const OptString& screen) {
  bool truncated = false;
  int64_t dropped_exceptions = 0;
  Value exceptions = Value::array();
  size_t index = 0;
  for (const ErrorException& exception : report.exceptions) {
    if (index++ >= Limits::kMaxExceptions) {
      dropped_exceptions += 1;
      truncated = true;
      continue;
    }
    std::optional<Value> data =
        exception_data(exception, report.messages, &truncated);
    if (!data) {
      dropped_exceptions += 1;
      truncated = true;
      continue;
    }
    exceptions.push(std::move(*data));
  }
  if (exceptions.items().empty()) {
    return std::nullopt;
  }
  std::optional<std::string> build_id;
  if (report.build_id) {
    build_id =
        bound_label(*report.build_id, Limits::kMaxBuildIdLength, &truncated);
  }
  ParameterPolicy allow_all;
  ParameterSnapshot properties = snapshot_parameters(
      allow_all, report.properties ? &*report.properties : nullptr);
  if (properties.truncated) {
    truncated = true;
  }

  Value data = Value::object();
  data.set("level", Value::string(error_level_name(report.level)));
  data.set("exceptions", std::move(exceptions));
  if (build_id) {
    data.set("buildId", Value::string(std::move(*build_id)));
  }
  if (screen) {
    data.set("screen", Value::string(*screen));
  }
  data.set("properties", properties.parameters
                              ? std::move(*properties.parameters)
                              : Value::object());
  Value capture = Value::object();
  capture.set("messages", Value::string(error_messages_name(report.messages)));
  capture.set("truncated", Value::boolean(truncated));
  capture.set("droppedExceptions", Value::integer(dropped_exceptions));
  capture.set("droppedProperties", Value::integer(properties.dropped));
  data.set("capture", std::move(capture));
  return data;
}

}  // namespace engine
}  // namespace tugboat
