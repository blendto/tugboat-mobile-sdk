import Foundation
import SwiftUI
import Tugboat

/// A handled error (`Tugboat.captureException`) and an uncaught
/// `NSException`, which `errorTracking.autocapture` (`-TugboatErrorAutocapture
/// YES`) records as fatal before the app crashes.
struct ErrorDemo: View {
  var body: some View {
    HStack {
      Button("Handled error") { Self.captureHandledError() }
        .tugboatTag("handled-error")
      Button("Crash (NSException)", role: .destructive) { Self.crash() }
        .tugboatTag("crash")
    }
    .buttonStyle(.bordered)
  }

  struct PaymentDeclined: LocalizedError {
    var errorDescription: String? { "payment declined by the issuer" }
  }

  static func captureHandledError() {
    let cause = NSError(
      domain: NSURLErrorDomain, code: NSURLErrorTimedOut,
      userInfo: [NSLocalizedDescriptionKey: "The request timed out."])
    let error = NSError(
      domain: "SampleCheckout", code: 402,
      userInfo: [NSLocalizedDescriptionKey: "Checkout failed", NSUnderlyingErrorKey: cause])
    Tugboat.captureException(error, properties: ["step": "payment", "attempt": 2])
    Tugboat.captureException(PaymentDeclined())
  }

  /// An uncaught Objective-C exception (`NSRangeException`) on the main thread.
  static func crash() {
    DispatchQueue.main.async {
      _ = NSArray().object(at: 3)
    }
  }
}
