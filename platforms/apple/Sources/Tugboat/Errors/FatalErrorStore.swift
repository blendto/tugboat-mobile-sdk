import Foundation

/// Fatal errors written to disk in the uncaught-exception handler, before
/// the process dies, and sent on a later launch (evidence-messages.md
/// section 6.4, "Fatal errors").
///
/// One file per error, `Application Support/Tugboat/errors/v1/<id>.json`
/// (excluded from backup, file protection
/// `completeUntilFirstUserAuthentication`), holding the `evidence.error`
/// input exactly as it would have been sent, the id of the session it
/// happened in, and when. Nothing here throws: a failed write or read is
/// logged and skipped.
final class FatalErrorStore {
  struct Pending: Equatable {
    let id: String
    /// The session the error happened in (for the log; the engine cannot
    /// record into a session that ended).
    let sessionId: String?
    let wallMs: Int64
    let inputJSON: String
  }

  let root: URL
  private let fileManager = FileManager.default

  init(root: URL) {
    self.root = root
  }

  /// The process's store, or nil when Application Support is unavailable.
  static let shared: FatalErrorStore? = {
    guard let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
    else { return nil }
    return FatalErrorStore(root: support.appendingPathComponent("Tugboat/errors/v1", isDirectory: true))
  }()

  /// Writes `pending` synchronously; true once it is on disk. Any thread,
  /// including a crashing one.
  @discardableResult
  func write(_ pending: Pending) -> Bool {
    let object: [String: Any] = [
      "v": 1, "id": pending.id, "wallMs": pending.wallMs, "inputJSON": pending.inputJSON,
      "sessionId": pending.sessionId ?? NSNull(),
    ]
    guard let data = try? JSONSerialization.data(withJSONObject: object), ensureRoot() else {
      HostLog.error("could not write a fatal error to disk")
      return false
    }
    var options: Data.WritingOptions = [.atomic]
    #if os(iOS) || os(tvOS) || os(watchOS) || os(visionOS)
    options.insert(.completeFileProtectionUntilFirstUserAuthentication)
    #endif
    do {
      try data.write(to: file(pending.id), options: options)
      return true
    } catch {
      HostLog.error("could not write a fatal error to disk: \(error)")
      return false
    }
  }

  /// Every readable pending error, oldest first. An unreadable file is
  /// deleted.
  func pending() -> [Pending] {
    guard let names = try? fileManager.contentsOfDirectory(atPath: root.path) else { return [] }
    var out: [Pending] = []
    for name in names where name.hasSuffix(".json") {
      let url = root.appendingPathComponent(name)
      guard let data = try? Data(contentsOf: url),
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
        let id = object["id"] as? String, let input = object["inputJSON"] as? String
      else {
        HostLog.warning("deleting an unreadable fatal error file")
        try? fileManager.removeItem(at: url)
        continue
      }
      out.append(
        Pending(
          id: id, sessionId: object["sessionId"] as? String,
          wallMs: (object["wallMs"] as? NSNumber)?.int64Value ?? 0, inputJSON: input))
    }
    return out.sorted { ($0.wallMs, $0.id) < ($1.wallMs, $1.id) }
  }

  func delete(id: String) {
    try? fileManager.removeItem(at: file(id))
  }

  private func file(_ id: String) -> URL {
    root.appendingPathComponent(id + ".json")
  }

  private func ensureRoot() -> Bool {
    if fileManager.fileExists(atPath: root.path) { return true }
    do {
      try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
      var errors = root.deletingLastPathComponent()
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? errors.setResourceValues(values)
      return true
    } catch {
      return false
    }
  }
}
