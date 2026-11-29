import TugboatCaptureRuntime
import UIKit

// Size probe (BLE-632): the pixel runtime alone.
@main
final class ProbeDelegate: UIResponder, UIApplicationDelegate {
  var window: UIWindow?

  func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
  ) -> Bool {
    window = UIWindow(frame: UIScreen.main.bounds)
    let controller = UIViewController()
    window?.rootViewController = controller
    window?.makeKeyAndVisible()
    let runtime = CaptureRuntime()
    print(runtime.capabilities())
    runtime.capture(
      view: controller.view,
      request: CaptureRequest(requestId: 1, pixelWidth: 100, pixelHeight: 100, force: true)
    ) { print($0) }
    return true
  }
}
