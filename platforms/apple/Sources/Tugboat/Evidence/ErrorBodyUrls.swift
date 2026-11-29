import Foundation

/// Which request URLs may keep a retained error body (BLE-623): the native
/// counterpart of `tugboat_dio`'s `errorBodyDenyUrls` / `errorBodyUrls`. The
/// session engine applies the rules with Flutter's exact semantics
/// (`host[/path]` globs, `*` the only wildcard, ignoring case; a deny match
/// always wins; a non-nil `urls` allows only matching URLs, an empty list
/// none; an unusable pattern in `denyUrls` drops every body), so this type
/// only carries them.
struct ErrorBodyUrlRules: Sendable, Equatable {
  let denyUrls: [String]
  let urls: [String]?

  /// nil when the lists restrict nothing, which is today's retain-everything
  /// default: no URL is then read at all.
  init?(denyUrls: [String], urls: [String]?) {
    guard !denyUrls.isEmpty || urls != nil else { return nil }
    self.denyUrls = denyUrls
    self.urls = urls
  }

  /// The two lists from untyped option values (React Native hands over `NSArray`s, or whatever the
  /// app wrote). Unset (`nil` or `NSNull`) lists restrict nothing. A value that is not an array of
  /// strings fails CLOSED, never open: no URL is allowed, so no error body is kept, and `malformed`
  /// says so (the host warns). A privacy control must not be silently ignored by a typo.
  static func options(denyUrls: Any?, urls: Any?) -> (denyUrls: [String], urls: [String]?, malformed: Bool) {
    func list(_ value: Any?) -> (items: [String]?, malformed: Bool) {
      if value == nil || value is NSNull { return (nil, false) }
      if let strings = value as? [String] { return (strings, false) }
      if let array = value as? [Any] {
        let strings = array.compactMap { $0 as? String }
        return strings.count == array.count ? (strings, false) : (nil, true)
      }
      return (nil, true)
    }
    let deny = list(denyUrls)
    let allow = list(urls)
    if deny.malformed || allow.malformed { return ([], [], true) }
    return (deny.items ?? [], allow.items, false)
  }
}

/// The only parts of a URL the rules ever see: the host in ASCII form and the raw
/// percent-encoded path. The session engine normalises the path exactly as `tugboat_dio` reads a
/// Dio URL (escapes of unreserved characters decoded, dot segments resolved before runs of `/`
/// collapse, brackets encoded; evidence-messages.md section 5), so every host agrees. The query,
/// fragment, user-info and port are never read.
struct RequestHostPath: Sendable, Equatable {
  let host: String
  let path: String

  /// nil when the URL has no host (it cannot be judged, which fails closed).
  /// `URL.host` gives an internationalized name in punycode (`xn--bcher-kva.example`), as OkHttp and
  /// Dart do for such a URL, so an ASCII pattern can name it; `URLComponents.host` would give Unicode.
  init?(_ url: URL) {
    guard let host = url.host, !host.isEmpty,
      let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
    else { return nil }
    self.host = host.lowercased()
    self.path = components.percentEncodedPath
  }

  /// The distinct hosts and paths of `urls` in order (a task reports the same
  /// URL several times; an absent one is skipped), or nil when a URL has no
  /// host or none is left, which cannot be judged.
  static func all(_ urls: [URL?]) -> [RequestHostPath]? {
    var out: [RequestHostPath] = []
    for url in urls {
      guard let url = url else { continue }
      guard let hostPath = RequestHostPath(url) else { return nil }
      if !out.contains(hostPath) { out.append(hostPath) }
    }
    return out.isEmpty ? nil : out
  }

}

enum ErrorBodyUrlJSON {
  /// `,"errorBodyDenyUrls":[...],"errorBodyUrls"?:[...],"requestUrls"?:[...]`
  /// for the `evidence.networkCall` input (evidence-messages.md section 5).
  static func fields(rules: ErrorBodyUrlRules, requestUrls: [RequestHostPath]?) -> String {
    var out = ",\"errorBodyDenyUrls\":" + stringList(rules.denyUrls)
    if let urls = rules.urls {
      out += ",\"errorBodyUrls\":" + stringList(urls)
    }
    if let requestUrls = requestUrls {
      let entries = requestUrls.map {
        "{\"host\":" + JSONText.quoted($0.host) + ",\"path\":" + JSONText.quoted($0.path) + "}"
      }
      out += ",\"requestUrls\":[" + entries.joined(separator: ",") + "]"
    }
    return out
  }

  private static func stringList(_ items: [String]) -> String {
    "[" + items.map(JSONText.quoted).joined(separator: ",") + "]"
  }
}
