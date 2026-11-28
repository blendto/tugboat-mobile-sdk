// Dart `network_observer.dart` and `_finishNetworkCall`'s data
// (docs/evidence-messages.md section 3.2).
#include <algorithm>
#include <cmath>
#include <vector>

#include "evidence.h"
#include "evidence_value.h"
#include "name_table.h"
#include "text.h"

namespace tugboat {
namespace engine {

namespace {

using Limits = NetworkLimits;

constexpr NamedValue<NetworkOutcome> kOutcomes[] = {
    {"response", NetworkOutcome::kResponse},
    {"network_error", NetworkOutcome::kNetworkError},
    {"cancelled", NetworkOutcome::kCancelled},
};

// `jsonText` parsing: Dart's `jsonDecode` (repeated keys, lone surrogates,
// unbounded nesting). Containers below the depth normalization reads are
// checked and skipped: the root is parser depth 1, and a container at Dart
// depth 6 (parser depth 7) is unsupported whatever it holds.
ParseOptions json_text_options() {
  ParseOptions options;
  options.dart_duplicate_keys = true;
  options.wtf8 = true;
  options.build_depth = Limits::kMaxErrorResponseBodyDepth;
  options.max_depth = Limits::kMaxErrorResponseBodyDepth + 1;
  return options;
}

bool is_forbidden_route_rune(uint32_t rune) {
  return rune <= 0x20 || rune == 0x7f || rune == '%' || rune == '#' ||
         rune == '?' || rune == '\\';
}

// Dart `String.toUpperCase` for the scripts method names can plausibly use:
// ASCII, Latin-1, Latin Extended-A, Greek and Cyrillic (including the
// one-to-two expansion of U+00DF). Any other character keeps its case; the
// engine carries no full Unicode case table.
void upper_case_rune(uint32_t r, uint32_t out[2], size_t* count) {
  out[0] = r;
  *count = 1;
  if (r < 0x80) {
    if (r >= 'a' && r <= 'z') out[0] = r - 32;
  } else if (r == 0xB5) {
    out[0] = 0x39C;
  } else if (r == 0xDF) {
    out[0] = 'S';
    out[1] = 'S';
    *count = 2;
  } else if (r == 0xFF) {
    out[0] = 0x178;
  } else if (r >= 0xE0 && r <= 0xFE && r != 0xF7) {
    out[0] = r - 32;
  } else if (r == 0x131) {
    out[0] = 'I';
  } else if (r == 0x17F) {
    out[0] = 'S';
  } else if ((r >= 0x101 && r <= 0x12F) || (r >= 0x133 && r <= 0x137) ||
             (r >= 0x14B && r <= 0x177)) {
    if (r % 2 == 1) out[0] = r - 1;
  } else if ((r >= 0x13A && r <= 0x148) || (r >= 0x17A && r <= 0x17E)) {
    if (r % 2 == 0) out[0] = r - 1;
  } else if (r == 0x3AC) {
    out[0] = 0x386;
  } else if (r >= 0x3AD && r <= 0x3AF) {
    out[0] = r - 37;
  } else if (r == 0x3CC) {
    out[0] = 0x38C;
  } else if (r == 0x3CD || r == 0x3CE) {
    out[0] = r - 63;
  } else if (r == 0x3C2) {
    out[0] = 0x3A3;
  } else if ((r >= 0x3B1 && r <= 0x3C1) || (r >= 0x3C3 && r <= 0x3CB)) {
    out[0] = r - 32;
  } else if (r >= 0x430 && r <= 0x44F) {
    out[0] = r - 32;
  } else if (r >= 0x450 && r <= 0x45F) {
    out[0] = r - 80;
  }
}

// UTF-8 for a code point below U+10000 (upper-casing never leaves the BMP).
void append_bmp_rune(uint32_t r, std::string* out) {
  if (r < 0x80) {
    out->push_back(static_cast<char>(r));
  } else if (r < 0x800) {
    out->push_back(static_cast<char>(0xC0 | (r >> 6)));
    out->push_back(static_cast<char>(0x80 | (r & 0x3F)));
  } else {
    out->push_back(static_cast<char>(0xE0 | (r >> 12)));
    out->push_back(static_cast<char>(0x80 | ((r >> 6) & 0x3F)));
    out->push_back(static_cast<char>(0x80 | (r & 0x3F)));
  }
}

// Collections on the path to the current value: what `ref` counts.
using Ancestors = std::vector<const EvidenceValue*>;

// Dart `_copyJsonValue`, stopped once the encoding of what it has kept
// passes the 4096-byte cap. The kept value is then encoded once.
class BodyNormalizer {
 public:
  // False when the root is unsupported (no body).
  bool run(const EvidenceValue& root, Value* out) {
    if (!supported(root, 0)) {
      return false;
    }
    Ancestors ancestors;
    *out = normalize(root, 0, &ancestors);
    return true;
  }

  bool over() const { return bytes_ > Limits::kMaxErrorResponseBodyBytes; }
  bool truncated() const { return truncated_; }

 private:
  // Whether Dart keeps `value` at `depth` (`ref`s are resolved first).
  static bool supported(const EvidenceValue& value, size_t depth) {
    switch (value.kind) {
      case EvidenceKind::kNull:
      case EvidenceKind::kBool:
      case EvidenceKind::kInt:
      case EvidenceKind::kString:
        return true;
      case EvidenceKind::kDouble:
        return std::isfinite(value.number);
      case EvidenceKind::kList:
      case EvidenceKind::kMap:
        return depth < Limits::kMaxErrorResponseBodyDepth;
      default:  // an iterable (Dart's `value is List` is false), unsupported
        return false;
    }
  }

  // Bytes of Dart's encoding of what has been kept so far. A closing bracket
  // counts when its collection ends, so once the count passes the cap the
  // kept prefix is exactly Dart's: encoding what was kept (its open
  // collections closed early) starts with the same 4096 bytes.
  void add(size_t bytes) { bytes_ += bytes; }

  // A child value: a `ref` resolves to the collection `n` levels up, which
  // is then traversed with its own ancestors (Dart has no cycle check here),
  // held in `resolved`. Any other child keeps `*ancestors`.
  struct Child {
    const EvidenceValue* value;
    Ancestors* ancestors;
  };

  static Child resolve(const EvidenceValue& value, Ancestors* ancestors,
                       Ancestors* resolved) {
    if (value.kind != EvidenceKind::kRef) {
      return Child{&value, ancestors};
    }
    const size_t index =
        ancestors->size() - static_cast<size_t>(value.integer);
    resolved->assign(ancestors->begin(),
                     ancestors->begin() + static_cast<long>(index));
    return Child{(*ancestors)[index], resolved};
  }

  Value normalize(const EvidenceValue& value, size_t depth,
                  Ancestors* ancestors) {
    Value out;
    switch (value.kind) {
      case EvidenceKind::kNull:
        break;
      case EvidenceKind::kBool:
        out = Value::boolean(value.boolean);
        break;
      case EvidenceKind::kInt:
        out = Value::integer(value.integer);
        break;
      case EvidenceKind::kDouble:
        out = Value::number(value.number);
        break;
      case EvidenceKind::kString:
        out = Value::string(value.string);
        break;
      case EvidenceKind::kMap:
        ancestors->push_back(&value);
        out = normalize_map(value, depth, ancestors);
        ancestors->pop_back();
        return out;
      default:  // kList (`supported` excludes everything else)
        ancestors->push_back(&value);
        out = normalize_list(value, depth, ancestors);
        ancestors->pop_back();
        return out;
    }
    add(encode_json(out).size());
    return out;
  }

  bool more_than_cap(int64_t sent, int64_t omitted) {
    return add_count(sent, omitted) >
           static_cast<int64_t>(Limits::kMaxErrorResponseBodyCollectionItems);
  }

  Value normalize_list(const EvidenceValue& list, size_t depth,
                       Ancestors* ancestors) {
    Value out = Value::array();
    add(1);  // [
    if (more_than_cap(static_cast<int64_t>(list.items.size()), list.omitted)) {
      truncated_ = true;
    }
    const size_t visit =
        std::min(list.items.size(), Limits::kMaxErrorResponseBodyCollectionItems);
    for (size_t i = 0; i < visit && !over(); ++i) {
      Ancestors resolved;
      const Child child = resolve(list.items[i], ancestors, &resolved);
      if (!supported(*child.value, depth + 1)) {
        truncated_ = true;
        continue;
      }
      add(out.items().empty() ? 0 : 1);  // ,
      out.push(normalize(*child.value, depth + 1, child.ancestors));
    }
    if (visit < Limits::kMaxErrorResponseBodyCollectionItems &&
        list.omitted > 0) {
      truncated_ = true;  // an omitted item within the cap: unsupported
    }
    add(1);  // ]
    return out;
  }

  Value normalize_map(const EvidenceValue& map, size_t depth,
                      Ancestors* ancestors) {
    Value out = Value::object();
    add(1);  // {
    if (more_than_cap(entry_count(map), map.omitted)) {
      truncated_ = true;
    }
    int64_t visited = 0;
    constexpr auto kCap =
        static_cast<int64_t>(Limits::kMaxErrorResponseBodyCollectionItems);
    for (const EvidenceEntry& entry : map.entries) {
      if (over()) {
        break;
      }
      if (visited >= kCap) {
        truncated_ = true;
        break;
      }
      if (entry.non_string_keys > 0) {
        // Each non-string key uses up one visit and sets `truncated`.
        visited += std::min(entry.non_string_keys, kCap - visited);
        truncated_ = true;
        continue;
      }
      visited += 1;
      Ancestors resolved;
      const Child child = resolve(entry.value, ancestors, &resolved);
      if (!supported(*child.value, depth + 1)) {
        truncated_ = true;
        continue;
      }
      // ,"key":  (body maps keep a repeated key, in order)
      add((out.members().empty() ? 0 : 1) +
          encode_json(Value::string(entry.key)).size() + 1);
      out.members().push_back(Member{
          entry.key, normalize(*child.value, depth + 1, child.ancestors)});
    }
    if (!over() && visited < kCap && map.omitted > 0) {
      truncated_ = true;  // omitted entries: unsupported values
    }
    add(1);  // }
    return out;
  }

  size_t bytes_ = 0;
  bool truncated_ = false;
};

ErrorBodySnapshot text_snapshot(const std::string& text) {
  ErrorBodySnapshot snapshot;
  snapshot.format = "text";
  const std::string_view prefix =
      utf8_prefix(text, Limits::kMaxErrorResponseBodyBytes);
  snapshot.truncated = prefix.size() != text.size();
  snapshot.value = Value::string(std::string(prefix));
  return snapshot;
}

std::optional<ErrorBodySnapshot> snapshot_value(const EvidenceValue& root) {
  if (root.kind == EvidenceKind::kNull) {
    return std::nullopt;
  }
  if (root.kind == EvidenceKind::kString) {
    return text_snapshot(root.string);
  }
  BodyNormalizer normalizer;
  Value normalized;
  if (!normalizer.run(root, &normalized)) {
    return std::nullopt;
  }
  ErrorBodySnapshot snapshot;
  snapshot.format = "json";
  if (!normalizer.over()) {
    snapshot.value = std::move(normalized);
    snapshot.truncated = normalizer.truncated();
    return snapshot;
  }
  // What was kept begins with the first 4096 bytes of Dart's encoding.
  const std::string encoded = encode_json(normalized);
  snapshot.value = Value::string(
      std::string(utf8_prefix(encoded, Limits::kMaxErrorResponseBodyBytes)));
  snapshot.representation = "serialized_prefix";
  snapshot.truncated = true;
  return snapshot;
}

Value capture_metadata(const ErrorBodySnapshot& snapshot) {
  Value out = Value::object();
  out.set("format", Value::string(snapshot.format));
  out.set("representation", Value::string(snapshot.representation));
  out.set("truncated", Value::boolean(snapshot.truncated));
  return out;
}

}  // namespace

std::optional<NetworkOutcome> parse_network_outcome(const std::string& name) {
  return parse_name(kOutcomes, name);
}

const char* network_outcome_name(NetworkOutcome outcome) {
  return name_of(kOutcomes, outcome);
}

std::optional<std::string> normalize_network_method(std::string_view method) {
  const std::string_view trimmed = dart_trim(method);
  std::string upper;
  size_t units = 0;
  size_t i = 0;
  while (i < trimmed.size()) {
    const size_t begin = i;
    const uint32_t rune = wtf8_next(trimmed, &i);
    uint32_t mapped[2] = {rune, 0};
    size_t count = 1;
    upper_case_rune(rune, mapped, &count);
    if (count == 1 && mapped[0] == rune) {
      upper.append(trimmed.substr(begin, i - begin));  // unchanged: keep bytes
      units += rune >= 0x10000 ? 2 : 1;
    } else {
      for (size_t k = 0; k < count; ++k) {
        append_bmp_rune(mapped[k], &upper);
        units += 1;
      }
    }
    if (units > Limits::kMaxMethodLength) {
      return std::nullopt;
    }
  }
  if (upper.empty()) {
    return std::nullopt;
  }
  return upper;
}

std::optional<std::string> normalize_network_route(std::string_view route) {
  const std::string_view trimmed = dart_trim(route);
  if (trimmed.empty() || trimmed.size() != route.size() ||
      utf16_longer_than(trimmed, Limits::kMaxRouteLength)) {
    return std::nullopt;
  }
  if (trimmed[0] != '/' || trimmed.substr(0, 2) == "//" ||
      trimmed.find("://") != std::string_view::npos) {
    return std::nullopt;
  }
  size_t i = 0;
  while (i < trimmed.size()) {
    if (is_forbidden_route_rune(wtf8_next(trimmed, &i))) {
      return std::nullopt;
    }
  }
  return std::string(trimmed);
}

std::optional<ErrorBodySnapshot> snapshot_error_body(const ErrorBody& body) {
  if (body.value) {
    return snapshot_value(*body.value);
  }
  if (body.json_text.empty()) {
    return std::nullopt;
  }
  Value decoded;
  ParseError error;
  if (!parse_json(body.json_text, json_text_options(), &decoded, &error)) {
    return text_snapshot(body.json_text);
  }
  return snapshot_value(evidence_from_json(decoded));
}

Value network_call_data(const NetworkCall& call, std::string method,
                        std::string route, int64_t duration_ms) {
  Value data = Value::object();
  data.set("method", Value::string(std::move(method)));
  data.set("route", Value::string(std::move(route)));
  if (call.status_code) {
    data.set("statusCode", Value::integer(*call.status_code));
  }
  data.set("outcome", Value::string(network_outcome_name(call.outcome)));
  data.set("durationMs", Value::integer(duration_ms));
  if (call.attempt_count && *call.attempt_count > 0) {
    data.set("attemptCount", Value::integer(*call.attempt_count));
  }
  if (call.error_body && call.status_code && *call.status_code >= 400) {
    std::optional<ErrorBodySnapshot> body = snapshot_error_body(*call.error_body);
    if (body) {
      Value capture = capture_metadata(*body);
      data.set("errorResponseBody", std::move(body->value));
      data.set("errorResponseBodyCapture", std::move(capture));
    }
  }
  return data;
}

}  // namespace engine
}  // namespace tugboat
