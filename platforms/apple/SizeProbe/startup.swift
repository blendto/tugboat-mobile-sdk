import Darwin
import Foundation
import Network
import SwiftUI
import Tugboat
import UIKit

// Cold-start probe (BLE-632), measurement only. Appends one line per launch to
// Documents/probe.txt:
//   proc_to_launch_ms  process start to didFinishLaunching (the platform's cost)
//   start_ms           how long Tugboat.start blocks the main thread
//   session_start_ms   from the start call to the first request carrying session_start,
//                      seen by a collector on this process's loopback (bounded above by
//                      the engine's 3 s periodic flush)
@main
struct ProbeApp: App {
  @UIApplicationDelegateAdaptor(ProbeDelegate.self) private var delegate

  var body: some Scene {
    WindowGroup { Text("probe").tugboatTag("probe") }
  }
}

final class ProbeDelegate: NSObject, UIApplicationDelegate {
  static var startNanos: UInt64 = 0
  static var procToLaunch = 0.0
  static var listener: NWListener?

  static func record(_ line: String) {
    let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    let url = dir.appendingPathComponent("probe.txt")
    let data = (line + "\n").data(using: .utf8)!
    if let handle = try? FileHandle(forWritingTo: url) {
      handle.seekToEndOfFile()
      handle.write(data)
      try? handle.close()
    } else {
      try? data.write(to: url)
    }
  }

  static func processStartMillisAgo() -> Double {
    var info = kinfo_proc()
    var size = MemoryLayout<kinfo_proc>.stride
    var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
    sysctl(&mib, 4, &info, &size, nil, 0)
    let started = Double(info.kp_proc.p_un.__p_starttime.tv_sec) * 1000
      + Double(info.kp_proc.p_un.__p_starttime.tv_usec) / 1000
    return Date().timeIntervalSince1970 * 1000 - started
  }

  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    let procToLaunch = Self.processStartMillisAgo()
    let listener = try! NWListener(using: .tcp, on: .any)
    var seen = false
    listener.newConnectionHandler = { connection in
      connection.start(queue: .global())
      var text = ""
      func read() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 16) { data, _, done, error in
          let arrived = DispatchTime.now().uptimeNanoseconds
          if let data { text += String(decoding: data, as: UTF8.self) }
          if !seen, text.contains("session_start") {
            seen = true
            let ms = Double(arrived - Self.startNanos) / 1e6
            Self.record(String(format: "session_start_ms=%.1f proc_to_launch_ms=%.1f", ms, procToLaunch))
          }
          if done || error != nil || text.contains("session_start") || text.hasSuffix("}") {
            let reply = "HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
            connection.send(content: reply.data(using: .utf8), completion: .contentProcessed { _ in connection.cancel() })
          } else {
            read()
          }
        }
      }
      read()
    }
    let ready = DispatchSemaphore(value: 0)
    listener.stateUpdateHandler = { if case .ready = $0 { ready.signal() } }
    listener.start(queue: .global())
    ready.wait()
    Self.listener = listener
    let port = listener.port!.rawValue

    let t0 = DispatchTime.now().uptimeNanoseconds
    Self.startNanos = t0
    Tugboat.start(
      TugboatConfig(
        collector: .init(baseURL: URL(string: "http://127.0.0.1:\(port)")!, apiKey: "probe-key"),
        app: .init(name: "size-probe", version: "1.0", buildNumber: "1", appId: "com.tugboat.probe"),
        enabled: true
      )
    )
    let startMs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6
    Self.record(String(format: "start_ms=%.1f state=%@ proc_to_launch_ms=%.1f", startMs, "\(Tugboat.lifecycleState)", procToLaunch))
    return true
  }
}
