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
}

/// The only parts of a URL the rules ever see: the lowercased host and the
/// percent-encoded path, with dot segments resolved and runs of `/`
/// collapsed (as `tugboat_dio` reads a Dio URL). The query, fragment,
/// user-info and port are never read.
struct RequestHostPath: Sendable, Equatable {
  let host: String
  let path: String

  /// nil when the URL has no host (it cannot be judged, which fails closed).
  init?(_ url: URL) {
    guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
      let host = components.host, !host.isEmpty
    else { return nil }
    self.host = host.lowercased()
    self.path = Self.normalized(components.percentEncodedPath)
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

  /// Dot segments resolved (RFC 3986 `remove_dot_segments`), runs of `/`
  /// collapsed; `/` when empty.
  static func normalized(_ path: String) -> String {
    let raw = path.split(separator: "/", omittingEmptySubsequences: false)
    var kept: [Substring] = []
    for segment in raw where !segment.isEmpty {
      if segment == "." { continue }
      if segment == ".." {
        if !kept.isEmpty { kept.removeLast() }
        continue
      }
      kept.append(segment)
    }
    let last = raw.last.map(String.init) ?? ""
    let trailingSlash = last.isEmpty || last == "." || last == ".."
    var out = "/" + kept.joined(separator: "/")
    if trailingSlash && !kept.isEmpty { out += "/" }
    return out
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
