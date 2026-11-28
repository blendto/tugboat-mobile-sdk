import Foundation
import TugboatSessionEngine
import XCTest

@testable import Tugboat

/// The `scene-inventory-*` engine scenarios (BLE-621) through the Swift host's
/// effect path: each step's message goes to the real engine, its effects are
/// parsed by `EffectParser` and run by `EffectDispatcher`, and the host's
/// `scene.watch` / `scene.sample` calls must be the scenario's, step by step.
/// The scenario's own `scene.frame` and `scene.inventory` steps are what a
/// host sends back.
final class SceneResampleConformanceTests: XCTestCase {
  private static let root = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .deletingLastPathComponent().deletingLastPathComponent()
  private static let engineDir = root.appendingPathComponent("conformance/engine")

  /// A fixed clock far in the past, so no timer the engine asks for fires during the replay.
  private struct PastClock: HostClock {
    func now() -> HostTime { HostTime(monoUs: -1_000_000_000_000, wallUs: 0) }
  }

  private final class Recording: SceneWatchSink {
    var calls: [String] = []
    func onSceneWatch(armed: Bool) { calls.append("watch \(armed)") }
    func onSceneSample() { calls.append("sample") }
  }

  private func json(_ url: URL) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any], url.lastPathComponent)
  }

  private func text(_ value: Any) throws -> String {
    String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]), as: UTF8.self)
  }

  /// `input.configure` with its `$preset` groups expanded (conformance/README.md "Presets").
  private func configure(_ raw: [String: Any], presets: [String: Any]) throws -> [String: Any] {
    var out: [String: Any] = [:]
    for (key, value) in raw {
      guard let group = value as? [String: Any], let name = group["$preset"] as? String else {
        out[key] = value
        continue
      }
      var expanded = try XCTUnwrap(presets[name] as? [String: Any], "preset \(name)")
      for (member, override) in group where member != "$preset" { expanded[member] = override }
      out[key] = expanded
    }
    return out
  }

  private func scenes() throws -> [URL] {
    try FileManager.default.contentsOfDirectory(
      at: Self.engineDir.appendingPathComponent("scenario"), includingPropertiesForKeys: nil
    )
    .filter { $0.lastPathComponent.hasPrefix("scene-inventory-") && $0.pathExtension == "json" }
    .sorted { $0.lastPathComponent < $1.lastPathComponent }
  }

  func testTheSceneInventoryScenariosDriveTheHostWatchAsTheFixturesExpect() throws {
    let presets = try XCTUnwrap(json(Self.engineDir.appendingPathComponent("presets.json"))["presets"] as? [String: Any])
    let files = try scenes()
    XCTAssertGreaterThanOrEqual(files.count, 8, "scenario fixtures at \(Self.engineDir.path)")
    var watchOrSample = 0
    for file in files {
      let name = file.deletingPathExtension().lastPathComponent
      let input = try XCTUnwrap(json(file)["input"] as? [String: Any], name)
      let bridge = try XCTUnwrap(EngineBridge.open(), name)
      defer { bridge.close() }
      let sink = Recording()
      let queue = TestQueues.engine()
      let timers = TimerExecutor(queue: queue, clock: PastClock()) { _, _ in }
      defer { queue.sync { timers.cancelAll() } }
      let dispatcher = EffectDispatcher(
        timers: timers, http: FakeHTTPSender(), frames: FrameHandleTable(), captures: RecordingCaptureSink(),
        scenes: sink, post: { _, _ in }, log: { _ in })

      let configureInput = try configure(XCTUnwrap(input["configure"] as? [String: Any], name), presets: presets)
      let configured = bridge.submit(
        Data("{\"type\":\"engine.configure\",\"input\":\(try text(configureInput))}".utf8))
      XCTAssertEqual(configured.status, TB_SESSION_OK, "\(name): \(configured.text)")

      for (index, item) in try XCTUnwrap(input["steps"] as? [[String: Any]], name).enumerated() {
        let send = try XCTUnwrap(item["send"], "\(name) step \(index)")
        let response = bridge.submit(Data(try text(send).utf8))
        if let error = (item["expect"] as? [String: Any])?["error"] as? [String: Any] {
          // A message the engine rejects: the host drops it and runs no effect.
          XCTAssertEqual(
            String(cString: tb_session_status_name(response.status)), error["status"] as? String,
            "\(name) step \(index)")
          continue
        }
        XCTAssertEqual(response.status, TB_SESSION_OK, "\(name) step \(index): \(response.text)")
        let effects = try EffectParser.parse(response.json)
        sink.calls.removeAll()
        queue.sync { effects.forEach(dispatcher.dispatch) }

        let expected = ((item["expect"] as? [String: Any])?["effects"] as? [[String: Any]] ?? []).compactMap {
          effect -> String? in
          switch effect["type"] as? String {
          case "scene.watch": return "watch \(effect["armed"] as? Bool ?? false)"
          case "scene.sample": return "sample"
          default: return nil
          }
        }
        XCTAssertEqual(sink.calls, expected, "\(name) step \(index)")
        watchOrSample += expected.count
      }
    }
    XCTAssertGreaterThan(watchOrSample, 10, "the scenarios arm, sample and disarm the watch")
  }
}
