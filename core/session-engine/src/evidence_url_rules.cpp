#include "evidence_url_rules.h"

#include <cstddef>
#include <utility>
#include <vector>

#include "text.h"

namespace tugboat {
namespace engine {
namespace {

bool is_hex(char c) {
  return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') ||
         (c >= 'A' && c <= 'F');
}

int hex_value(char c) {
  if (c >= '0' && c <= '9') return c - '0';
  if (c >= 'a' && c <= 'f') return c - 'a' + 10;
  return c - 'A' + 10;
}

bool is_alnum(char c) {
  return (c >= '0' && c <= '9') || (c >= 'a' && c <= 'z') ||
         (c >= 'A' && c <= 'Z');
}

std::string lower_ascii(std::string_view text) {
  std::string out(text);
  for (char& c : out) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return out;
}

// Lowercased, runs of `*` collapsed to one (Dart `_normalize`).
std::string normalize_glob(std::string_view glob) {
  std::string out;
  for (const char c : lower_ascii(glob)) {
    if (c == '*' && !out.empty() && out.back() == '*') continue;
    out.push_back(c);
  }
  return out;
}

// Whitespace, control, DEL, non-ASCII (any byte >= 0x80), `?` or `#`.
bool has_bad_char(std::string_view pattern) {
  for (const char c : pattern) {
    const unsigned char u = static_cast<unsigned char>(c);
    if (u <= 0x20 || u >= 0x7f || c == '?' || c == '#') return true;
  }
  return false;
}

bool has_bad_host_char(std::string_view host) {
  return host.find_first_of(":@[]") != std::string_view::npos;
}

bool has_bad_path_char(std::string_view path) {
  return path.find_first_of("[]{}|^\"<>`\\") != std::string_view::npos;
}

// A `.` or `..` segment (the path is split at every `/`).
bool has_dot_segment(std::string_view path) {
  size_t start = 0;
  while (start <= path.size()) {
    size_t end = path.find('/', start);
    if (end == std::string_view::npos) end = path.size();
    const std::string_view segment = path.substr(start, end - start);
    if (segment == "." || segment == "..") return true;
    start = end + 1;
  }
  return false;
}

// A `%` not followed by two hex digits, or an escape of an unreserved
// character (`-._~`, a letter, a digit).
bool has_bad_escape(std::string_view path) {
  for (size_t i = 0; i < path.size(); ++i) {
    if (path[i] != '%') continue;
    if (i + 2 >= path.size() || !is_hex(path[i + 1]) || !is_hex(path[i + 2])) {
      return true;
    }
    const char decoded =
        static_cast<char>(hex_value(path[i + 1]) * 16 + hex_value(path[i + 2]));
    if (decoded == '-' || decoded == '.' || decoded == '_' || decoded == '~' ||
        is_alnum(decoded)) {
      return true;
    }
  }
  return false;
}

bool is_unusable_path(std::string_view path) {
  return has_bad_path_char(path) ||
         path.find("//") != std::string_view::npos || has_dot_segment(path) ||
         has_bad_escape(path);
}

// Iterative glob match: `*` matches any run, everything else is literal.
bool glob_matches(std::string_view glob, std::string_view text) {
  size_t g = 0;
  size_t t = 0;
  size_t star_g = std::string_view::npos;
  size_t star_t = 0;
  while (t < text.size()) {
    if (g < glob.size() && glob[g] == '*') {
      star_g = g++;
      star_t = t;
    } else if (g < glob.size() && glob[g] == text[t]) {
      ++g;
      ++t;
    } else if (star_g != std::string_view::npos) {
      g = star_g + 1;
      t = ++star_t;
    } else {
      return false;
    }
  }
  for (; g < glob.size(); ++g) {
    if (glob[g] != '*') return false;
  }
  return true;
}

// `url.path` is already normalised (see `permits`).
bool glob_hits(const UrlGlob& glob, const UrlHostPath& url) {
  if (!glob_matches(glob.host, lower_ascii(url.host))) return false;
  if (!glob.path) return true;
  return glob_matches(*glob.path, lower_ascii(url.path));
}

bool any_hit(const std::vector<UrlGlob>& globs, const UrlHostPath& url) {
  for (const UrlGlob& glob : globs) {
    if (glob_hits(glob, url)) return true;
  }
  return false;
}

// Compiles every usable pattern; sets `*invalid` when one is unusable.
std::vector<UrlGlob> compile_all(const std::vector<std::string>& patterns,
                                 bool* invalid) {
  std::vector<UrlGlob> out;
  for (const std::string& pattern : patterns) {
    std::optional<UrlGlob> glob = compile_url_glob(pattern);
    if (glob) {
      out.push_back(std::move(*glob));
    } else {
      *invalid = true;
    }
  }
  return out;
}

}  // namespace

std::string normalize_url_path(std::string_view raw_path) {
  // Unreserved escapes decoded and `[` `]` encoded first, as `Uri.parse` does.
  std::string path;
  for (size_t i = 0; i < raw_path.size(); ++i) {
    const char c = raw_path[i];
    if (c == '%' && i + 2 < raw_path.size() && is_hex(raw_path[i + 1]) &&
        is_hex(raw_path[i + 2])) {
      const char decoded = static_cast<char>(hex_value(raw_path[i + 1]) * 16 +
                                             hex_value(raw_path[i + 2]));
      if (decoded == '-' || decoded == '.' || decoded == '_' ||
          decoded == '~' || is_alnum(decoded)) {
        path.push_back(decoded);
      } else {
        path.append(raw_path.substr(i, 3));
      }
      i += 2;
    } else if (c == '[') {
      path += "%5B";
    } else if (c == ']') {
      path += "%5D";
    } else {
      path.push_back(c);
    }
  }
  // Dot segments (RFC 3986 remove_dot_segments: `..` drops the previous
  // segment, an empty one included), then runs of `/` collapse.
  std::vector<std::string> kept;
  std::string_view rest = path;
  if (!rest.empty() && rest[0] == '/') rest.remove_prefix(1);
  bool trailing_dot = false;
  size_t start = 0;
  while (start <= rest.size()) {
    size_t end = rest.find('/', start);
    if (end == std::string_view::npos) end = rest.size();
    const std::string_view segment = rest.substr(start, end - start);
    trailing_dot = segment.empty() || segment == "." || segment == "..";
    if (segment == "..") {
      if (!kept.empty()) kept.pop_back();
    } else if (segment != ".") {
      kept.emplace_back(segment);
    }
    start = end + 1;
  }
  std::string out;
  for (const std::string& segment : kept) {
    if (segment.empty()) continue;
    out += '/';
    out += segment;
  }
  if (trailing_dot && !out.empty()) out += '/';
  return out.empty() ? "/" : out;
}

std::optional<UrlGlob> compile_url_glob(std::string_view pattern) {
  const std::string_view trimmed = dart_trim(pattern);
  if (trimmed.empty() || trimmed[0] == '/' || has_bad_char(trimmed)) {
    return std::nullopt;
  }
  const size_t slash = trimmed.find('/');
  const std::string_view host =
      slash == std::string_view::npos ? trimmed : trimmed.substr(0, slash);
  if (has_bad_host_char(host)) return std::nullopt;
  UrlGlob glob;
  glob.host = normalize_glob(host);
  if (slash != std::string_view::npos) {
    const std::string_view path = trimmed.substr(slash);
    if (is_unusable_path(path)) return std::nullopt;
    glob.path = normalize_glob(path);
  }
  return glob;
}

ErrorBodyUrlPolicy::ErrorBodyUrlPolicy(
    const std::vector<std::string>& deny,
    const std::optional<std::vector<std::string>>& allow) {
  deny_ = compile_all(deny, &deny_all_);
  if (allow) {
    bool ignored = false;  // an unusable allow pattern is just skipped
    allow_ = compile_all(*allow, &ignored);
  }
}

bool ErrorBodyUrlPolicy::permits(
    const std::vector<UrlHostPath>& raw_urls) const {
  if (deny_all_ || raw_urls.empty()) return false;
  for (const UrlHostPath& raw : raw_urls) {
    const UrlHostPath url{raw.host, normalize_url_path(raw.path)};
    if (any_hit(deny_, url)) return false;
    if (allow_ && !any_hit(*allow_, url)) return false;
  }
  return true;
}

}  // namespace engine
}  // namespace tugboat
