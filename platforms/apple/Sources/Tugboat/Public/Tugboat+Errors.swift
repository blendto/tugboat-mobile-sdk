#if canImport(UIKit)
import Foundation

extension Tugboat {
  /// Records a handled error as an `error` event in the running session
  /// (`level: error`, mechanism `manual`, `handled: true`), with the calling
  /// thread's stack and the error's causes (`NSUnderlyingErrorKey`):
  ///
  /// ```swift
  /// do {
  ///   try checkout.submit()
  /// } catch {
  ///   Tugboat.captureException(error, properties: ["step": "payment"])
  /// }
  /// ```
  ///
  /// A Swift error's type is its full type name (`MyApp.CheckoutError`), and
  /// its message its `LocalizedError.errorDescription` or its description;
  /// an `NSError`'s type is `<domain> (<code>)` and its message its
  /// `localizedDescription`. `TugboatConfig.errorTracking.messages` `.drop`
  /// sends no messages. `properties` follow the `eventHook` parameter rules
  /// under `.allowAll`.
  ///
  /// Records nothing unless `TugboatConfig.errorTracking` is set, or while no
  /// session runs. Any thread; never throws. Do not
  /// call it until your collector accepts `error` events: today's collector
  /// rejects a whole event batch that holds one.
  public static func captureException(_ error: Error, properties: [String: Any]? = nil) {
    ErrorTracker.shared.capture(error, properties: properties, stack: Thread.callStackSymbols)
  }

  /// Records a handled `NSException` (for example one an Objective-C call
  /// raised and the app caught), as `captureException(_:properties:)` does
  /// for an `Error`: its name is the type, its `reason` the message, and its
  /// own `callStackSymbols` the stack when it was raised (else the calling
  /// thread's).
  public static func captureException(_ exception: NSException, properties: [String: Any]? = nil) {
    ErrorTracker.shared.capture(exception, properties: properties, stack: Thread.callStackSymbols)
  }
}
#endif
