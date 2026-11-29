// Per-URL error-body rules for `evidence.networkCall`: a C++ port of Dart's
// `error_body_url_policy.dart` (`tugboat_dio`, BLE-575), written once for every
// native host (BLE-623, docs/evidence-messages.md section 5). Not part of the C ABI.
#ifndef TUGBOAT_SESSION_ENGINE_EVIDENCE_URL_RULES_H
#define TUGBOAT_SESSION_ENGINE_EVIDENCE_URL_RULES_H

#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace tugboat {
namespace engine {

// One compiled `host[/path]` glob (Dart `UrlGlob`).
struct UrlGlob {
  std::string host;
  std::optional<std::string> path;  // nullopt: bare host glob (any path)
};

// The host and path of one URL as the host reads them (request URL first,
// then each redirect hop): the ASCII (punycode) host and the raw
// percent-encoded path, which `permits` normalises with
// `normalize_url_path`. Matching lowercases both (ASCII).
struct UrlHostPath {
  std::string host;
  std::string path;
};

// A URL path in the form Dart's `hostAndPathOf` reads it (BLE-623): the raw
// percent-encoded path a host sends, with escapes of unreserved characters
// decoded (`%61` -> `a`, `%2e` -> `.`), `.` and `..` segments resolved (RFC
// 3986, before runs of `/` are collapsed), runs of `/` collapsed, `[` and `]`
// encoded as `%5B` and `%5D`, and `/` when empty. Case is left alone (the
// matcher lowercases both sides).
std::string normalize_url_path(std::string_view raw_path);

// Dart `compileUrlGlob`: nullopt when the pattern is unusable.
std::optional<UrlGlob> compile_url_glob(std::string_view pattern);

// Dart `ErrorBodyUrlPolicy`.
class ErrorBodyUrlPolicy {
 public:
  // `allow` nullopt: every URL is allowed (an empty list allows none).
  ErrorBodyUrlPolicy(const std::vector<std::string>& deny,
                     const std::optional<std::vector<std::string>>& allow);

  // True when no list restricts anything (the retain-everything default).
  bool is_unrestricted() const {
    return !deny_all_ && !allow_.has_value() && deny_.empty();
  }

  // Whether a body may be kept for every URL of the call. Fails closed: a
  // restricted policy with no URLs (the host could not read one) keeps none.
  bool permits(const std::vector<UrlHostPath>& urls) const;

 private:
  std::vector<UrlGlob> deny_;
  std::optional<std::vector<UrlGlob>> allow_;
  bool deny_all_ = false;
};

}  // namespace engine
}  // namespace tugboat

#endif  // TUGBOAT_SESSION_ENGINE_EVIDENCE_URL_RULES_H
