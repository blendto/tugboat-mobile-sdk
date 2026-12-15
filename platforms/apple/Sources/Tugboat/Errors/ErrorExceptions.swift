import Foundation

/// Turns a Swift `Error` or an `NSException` into `evidence.error` entries:
/// the thrown one first, then its causes (`NSUnderlyingErrorKey`), stopping
/// at the 11th entry or at an error already in the list (evidence-messages.md
/// section 6.4). Only the thrown entry carries a stack; Foundation keeps none
/// for an underlying error.
enum ErrorExceptions {
  /// `error` and its causes.
  static func entries(_ error: Error, mechanism: String, handled: Bool, stack: String?) -> [ErrorMessages.Exception] {
    var out = [entry(error, mechanism: mechanism, handled: handled, stack: stack)]
    var seen: [NSError] = [error as NSError]
    appendCauses(of: error as NSError, to: &out, seen: &seen, mechanism: mechanism, handled: handled)
    return out
  }

  /// `exception` (its name is the type, its reason the value) and the
  /// causes of the `NSError` under `NSUnderlyingErrorKey` in its `userInfo`.
  static func entries(_ exception: NSException, mechanism: String, handled: Bool, stack: String?)
    -> [ErrorMessages.Exception]
  {
    var out = [
      ErrorMessages.Exception(
        type: exception.name.rawValue, value: exception.reason, mechanism: mechanism, handled: handled, stack: stack)
    ]
    if let cause = exception.userInfo?[NSUnderlyingErrorKey] as? NSError {
      var seen: [NSError] = []
      appendCause(cause, to: &out, seen: &seen, mechanism: mechanism, handled: handled)
    }
    return out
  }

  /// A Swift error's type is its type's full name (`MyApp.CheckoutError`) and
  /// its value `errorDescription` (a `LocalizedError`) or its description.
  /// An `NSError` is `<domain> (<code>)` with its localized description: its
  /// class name says nothing.
  static func entry(_ error: Error, mechanism: String, handled: Bool, stack: String?) -> ErrorMessages.Exception {
    let errorType = type(of: error)
    if errorType is NSError.Type {
      let ns = error as NSError
      return ErrorMessages.Exception(
        type: "\(ns.domain) (\(ns.code))", value: ns.localizedDescription, mechanism: mechanism, handled: handled,
        stack: stack)
    }
    let value = (error as? LocalizedError)?.errorDescription ?? String(describing: error)
    return ErrorMessages.Exception(
      type: String(reflecting: errorType), value: value, mechanism: mechanism, handled: handled, stack: stack)
  }

  private static func appendCauses(
    of error: NSError, to out: inout [ErrorMessages.Exception], seen: inout [NSError], mechanism: String, handled: Bool
  ) {
    guard let cause = error.userInfo[NSUnderlyingErrorKey] as? NSError else { return }
    appendCause(cause, to: &out, seen: &seen, mechanism: mechanism, handled: handled)
  }

  private static func appendCause(
    _ first: NSError, to out: inout [ErrorMessages.Exception], seen: inout [NSError], mechanism: String, handled: Bool
  ) {
    var next: NSError? = first
    while let cause = next, out.count < ErrorMessages.maxExceptionsSent, !seen.contains(where: { $0 === cause }) {
      seen.append(cause)
      out.append(entry(cause as Error, mechanism: mechanism, handled: handled, stack: nil))
      next = cause.userInfo[NSUnderlyingErrorKey] as? NSError
    }
  }

  /// A stack in its raw text form: one `callStackSymbols` line per frame.
  static func raw(_ symbols: [String]) -> String? {
    symbols.isEmpty ? nil : symbols.joined(separator: "\n")
  }
}
