// The `error` evidence event (BLE-651, ADR 0011): its limits and message
// policy, written once for Flutter. The session engine applies the same rules
// to `evidence.error` (core/session-engine/docs/evidence-messages.md section
// 6), and `conformance/evidence/error/` holds both to the same output.
//
// Internal: nothing here is exported from `package:tugboat` yet. The public
// `captureException` API and the automatic hooks come in later work.
import 'external_event.dart';
import 'network_observer.dart';

/// How bad an error was: [error] when the app survived it, [fatal] when it
/// ended the process (an uncaught exception that kills the app).
enum TugboatErrorLevel {
  error,
  fatal;

  String get wireName => name;
}

/// What happens to exception messages (`value`). [keep] cuts each one to
/// [TugboatErrorLimits.maxValueLength] UTF-16 units; [drop] sends none,
/// because messages can contain user data.
enum TugboatErrorMessagePolicy {
  keep,
  drop;

  String get wireName => name;
}

/// Hard limits for the `error` event.
abstract final class TugboatErrorLimits {
  /// Exceptions kept from the chain: the thrown one and its first causes.
  static const maxExceptions = 10;

  /// Exception type name, after trimming, in UTF-16 units.
  static const maxTypeLength = 256;

  /// Exception message (`value`), in UTF-16 units. Not trimmed.
  static const maxValueLength = 1024;

  /// Mechanism type, after trimming, in UTF-16 units.
  static const maxMechanismTypeLength = 64;

  /// Lines of a raw stack (split at `\n`).
  static const maxStackLines = 128;

  /// UTF-8 bytes of a raw stack, after the line cut.
  static const maxStackBytes = 16 * 1024;

  /// Build id, after trimming, in UTF-16 units.
  static const maxBuildIdLength = 128;
}

/// Where an error came from ([type]: `manual`, `flutter_error`,
/// `platform_dispatcher`, `uncaught_exception_handler`, `nsexception`,
/// `js_global`, `unhandled_rejection`, ...) and whether the app handled it.
class TugboatErrorMechanism {
  const TugboatErrorMechanism({required this.type, required this.handled});

  final String type;
  final bool handled;
}

/// One exception of an error: the thrown one, or one of its causes.
class TugboatErrorException {
  const TugboatErrorException({
    required this.type,
    required this.mechanism,
    this.value,
    this.rawStack,
  });

  /// The runtime type name, such as `StateError`.
  final String type;

  /// The message, or null when there is none.
  final String? value;

  final TugboatErrorMechanism mechanism;

  /// The stack in the runtime's raw form (Dart `StackTrace.toString()`).
  final String? rawStack;
}

/// The mechanism type recorded when the host's is empty after trimming.
const tugboatGenericErrorMechanism = 'generic';

/// The `error` event data for one error, or null when no exception with a
/// type is left (nothing is recorded).
///
/// [exceptions] lists the thrown exception first, then each cause in turn.
/// [screen] is the visible route when the error is recorded. Key order is
/// part of the contract: the engine's data is byte-identical.
Map<String, Object?>? snapshotErrorPayload({
  required TugboatErrorLevel level,
  required List<TugboatErrorException> exceptions,
  TugboatErrorMessagePolicy messages = TugboatErrorMessagePolicy.keep,
  String? buildId,
  Map<String, Object?>? properties,
  String? screen,
}) {
  final state = _ErrorSnapshotState();
  final kept = <Map<String, Object?>>[];
  for (var i = 0; i < exceptions.length; i++) {
    if (i >= TugboatErrorLimits.maxExceptions) {
      state.dropException();
      continue;
    }
    final data = _exceptionData(exceptions[i], messages, state);
    if (data == null) {
      state.dropException();
      continue;
    }
    kept.add(data);
  }
  if (kept.isEmpty) return null;
  final boundedBuildId = buildId == null
      ? null
      : _boundLabel(buildId, TugboatErrorLimits.maxBuildIdLength, state);
  final snapshot = snapshotExternalParameters(
    policy: TugboatParameterPolicy.allowAll,
    parameters: properties,
  );
  if (snapshot.truncated) state.truncated = true;
  return {
    'level': level.wireName,
    'exceptions': kept,
    if (boundedBuildId != null) 'buildId': boundedBuildId,
    if (screen != null) 'screen': screen,
    'properties': snapshot.parameters ?? <String, Object?>{},
    'capture': {
      'messages': messages.wireName,
      'truncated': state.truncated,
      'droppedExceptions': state.droppedExceptions,
      'droppedProperties': snapshot.droppedCount,
    },
  };
}

/// The first [TugboatErrorLimits.maxStackLines] lines of [raw] (everything up
/// to and including its `maxStackLines`-th `\n`), then the longest
/// prefix of whole code points within [TugboatErrorLimits.maxStackBytes]
/// UTF-8 bytes.
({String value, bool truncated}) boundRawStack(String raw) {
  var lines = raw;
  var newlines = 0;
  for (var i = 0; i < raw.length; i++) {
    if (raw.codeUnitAt(i) == 0x0A &&
        ++newlines == TugboatErrorLimits.maxStackLines) {
      lines = raw.substring(0, i + 1);
      break;
    }
  }
  final bounded = boundedUtf8Prefix(lines, TugboatErrorLimits.maxStackBytes);
  return (value: bounded.value, truncated: bounded.value.length != raw.length);
}

class _ErrorSnapshotState {
  var truncated = false;
  var droppedExceptions = 0;

  void dropException() {
    droppedExceptions += 1;
    truncated = true;
  }
}

/// Trimmed and cut to [maxLength] UTF-16 units; null when empty after
/// trimming.
String? _boundLabel(String value, int maxLength, _ErrorSnapshotState state) {
  final trimmed = value.trim();
  if (trimmed.isEmpty) return null;
  if (trimmed.length > maxLength) {
    state.truncated = true;
    return trimmed.substring(0, maxLength);
  }
  return trimmed;
}

Map<String, Object?>? _exceptionData(
  TugboatErrorException exception,
  TugboatErrorMessagePolicy messages,
  _ErrorSnapshotState state,
) {
  final type = _boundLabel(
    exception.type,
    TugboatErrorLimits.maxTypeLength,
    state,
  );
  if (type == null) return null;
  String? value;
  final rawValue = exception.value;
  if (messages == TugboatErrorMessagePolicy.keep &&
      rawValue != null &&
      rawValue.isNotEmpty) {
    if (rawValue.length > TugboatErrorLimits.maxValueLength) {
      state.truncated = true;
      value = rawValue.substring(0, TugboatErrorLimits.maxValueLength);
    } else {
      value = rawValue;
    }
  }
  final mechanismType = _boundLabel(
    exception.mechanism.type,
    TugboatErrorLimits.maxMechanismTypeLength,
    state,
  );
  final rawStack = exception.rawStack;
  ({String value, bool truncated})? stack;
  if (rawStack != null && rawStack.isNotEmpty) {
    stack = boundRawStack(rawStack);
    if (stack.truncated) state.truncated = true;
  }
  return {
    'type': type,
    if (value != null) 'value': value,
    'mechanism': {
      'type': mechanismType ?? tugboatGenericErrorMechanism,
      'handled': exception.mechanism.handled,
    },
    if (stack != null) 'stacktrace': {'type': 'raw', 'raw': stack.value},
  };
}
