import Foundation

/// Navigation a host reports itself (React Native: the container state, diffed
/// in JavaScript, `TugboatAdapters.reportNavigation`). The host sends the facts
/// to post now, the `session_start` seeds of every navigator (the visible chain
/// last), and the route path a tap is rooted at without a screen marker, and the route key to route path map of the markers. The seeds are kept
/// and replayed at every session start (an activation, a restart), so the
/// engine has the stack whenever a session begins. Facts reach the engine only
/// while the adapter records; one reported while none runs is dropped, and the
/// next session starts from the seeds.
///
/// Main thread only.
final class HostNavigation {
  static let shared = HostNavigation()
  static let routeType = "ReactNavigationRoute"
  /// The route key before the host names a route.
  static let rootRoute = "rn:root"

  private var seeds: [JSONObject] = []
  private var post: (([JSONObject]) -> Void)?

  /// The route path tap anchors are rooted at; nil before the host names one.
  private(set) var focusedRoute: String?

  private var routePaths: [String: String] = [:]

  /// The route path of the screen marker that names route `key`; nil when the host never reported it.
  func routePath(forKey key: String) -> String? { routePaths[key] }

  /// The focused route as a route entry (the route key source for identity).
  var focusedEntry: RouteEntry? {
    focusedRoute.map { RouteEntry(instanceId: "host-route", name: $0, type: HostNavigation.routeType) }
  }

  /// Where facts go while a session records (the adapter sets it at start, clears it at stop).
  func setPosting(_ post: (([JSONObject]) -> Void)?) {
    self.post = post
  }

  /// Keeps `seedsJSON` and `focusedRoute`, then posts `factsJSON` when a session records.
  func report(factsJSON: String, seedsJSON: String, focusedRoute: String?, routePathsJSON: String? = nil) {
    seeds = HostNavigation.parse(seedsJSON)
    routePaths = HostNavigation.parsePaths(routePathsJSON)
    self.focusedRoute = focusedRoute.flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 }
    guard let post = post else { return }
    let facts = HostNavigation.parse(factsJSON)
    if !facts.isEmpty { post(facts) }
  }

  /// The kept seeds, the visible chain last (the host orders them).
  var seedInputs: [JSONObject] { seeds }

  /// Forgets the seeds and the focused route (a new JavaScript context starts over).
  func clear() {
    seeds = []
    focusedRoute = nil
    routePaths = [:]
  }

  /// A JSON object of route key to route path; anything else is empty.
  static func parsePaths(_ json: String?) -> [String: String] {
    guard let data = json?.data(using: .utf8),
      let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    else { return [:] }
    return object.compactMapValues { ($0 as? String).flatMap { $0.trimmingCharacters(in: .whitespaces).isEmpty ? nil : $0 } }
  }

  /// A JSON array of objects; anything else is an empty list.
  static func parse(_ json: String) -> [JSONObject] {
    guard let data = json.data(using: .utf8),
      let array = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
    else { return [] }
    return array.compactMap { object in
      guard case let .object(value)? = JSONValue(foundation: object) else { return nil }
      return value
    }
  }
}

extension JSONValue {
  /// A value from `JSONSerialization` output; nil for what JSON cannot hold.
  init?(foundation any: Any) {
    switch any {
    case let value as String:
      self = .string(value)
    case let value as NSNumber:
      if CFGetTypeID(value) == CFBooleanGetTypeID() {
        self = .bool(value.boolValue)
      } else if value.doubleValue == value.doubleValue.rounded(), abs(value.doubleValue) < 1e15 {
        self = .int(value.int64Value)
      } else {
        self = .double(value.doubleValue)
      }
    case let value as [String: Any]:
      var object = JSONObject()
      // Sorted for a stable output; the engine does not read member order.
      for key in value.keys.sorted() {
        if let member = JSONValue(foundation: value[key] as Any) { object.set(key, member) }
      }
      self = .object(object)
    case let value as [Any]:
      self = .array(value.compactMap { JSONValue(foundation: $0) })
    default:
      return nil
    }
  }
}
