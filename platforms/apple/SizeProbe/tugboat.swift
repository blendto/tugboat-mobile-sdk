import SwiftUI
import Tugboat
import UIKit

// Size probe (BLE-632): the Swift Tugboat host with a live session and a tagged SwiftUI view.
@main
final class ProbeDelegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?

  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    Tugboat.start(
      TugboatConfig(
        collector: .init(baseURL: URL(string: "http://127.0.0.1:9")!, apiKey: "probe-key"),
        app: .init(name: "size-probe", version: "1.0", buildNumber: "1", appId: "com.tugboat.probe"),
        enabled: true
      )
    )
    window = UIWindow(frame: UIScreen.main.bounds)
    window?.rootViewController = UIHostingController(rootView: Text("probe").tugboatTag("probe"))
    window?.makeKeyAndVisible()
    return true
  }
}
