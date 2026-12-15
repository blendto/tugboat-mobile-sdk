// Error capture for Flutter (BLE-652, ADR 0011): the config, the exception
// chain built from a Dart error, the automatic hooks on `FlutterError.onError`
// and `PlatformDispatcher.instance.onError`, and the file that holds an error
// whose handler may not return.
//
// The payload rules (limits, the message policy) live in `error_event.dart`
// and are shared with the session engine through conformance/evidence/error.
import 'dart:async' show AsyncError;
import 'dart:convert';
import 'dart:developer' show NativeRuntime;
import 'dart:io';
import 'dart:ui' show ErrorCallback, PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'error_event.dart';

/// Error tracking settings for [TugboatReplayConfig.errorTracking].
///
/// Leaving [TugboatReplayConfig.errorTracking] null (the default) turns error
/// tracking off: [TugboatReplay.captureException] records nothing and no hook
/// is installed. Passing `TugboatErrorTracking()` turns on
/// [TugboatReplay.captureException]; set [autocapture] to also record
/// uncaught Dart errors.
///
/// Do not turn error tracking on until the Tugboat collector accepts the
/// `error` event. Today's collector rejects a whole event batch that holds an
/// event type it does not know, so every tap, screen and network call in that
/// batch would be lost.
@immutable
class TugboatErrorTracking {
  const TugboatErrorTracking({
    this.autocapture = false,
    this.messages = TugboatErrorMessagePolicy.keep,
    this.buildId,
  });

  /// Records errors that reach `FlutterError.onError` (mechanism
  /// `flutter_error`) and `PlatformDispatcher.instance.onError` (mechanism
  /// `platform_dispatcher`). Off by default.
  ///
  /// The hooks are installed once, when capture first mounts with this on,
  /// and stay installed for the life of the process. They wrap the handlers
  /// already set (Sentry, Crashlytics, the app's own), always call them, and
  /// return what they return, so whether an error counts as handled is
  /// unchanged. Errors Flutter marks as silent are not recorded. Errors in
  /// other isolates are not recorded in this version.
  final bool autocapture;

  /// What happens to exception messages. [TugboatErrorMessagePolicy.keep]
  /// (the default) cuts each message to 1024 UTF-16 units;
  /// [TugboatErrorMessagePolicy.drop] sends none, because messages can contain
  /// user data. Type names and stacks are always sent.
  final TugboatErrorMessagePolicy messages;

  /// The build id sent with every error: what its stacks are symbolicated
  /// against later. Null or blank (the default): the Dart AOT snapshot's
  /// build id ([NativeRuntime.buildId]), the `build_id:` a release stack
  /// prints and `flutter symbolize` matches against the `--split-debug-info`
  /// symbols. That default is absent in debug (JIT) builds, so their errors
  /// carry no `buildId` unless you set one here. Pass your own when you
  /// upload symbols under another id.
  final String? buildId;

  @override
  bool operator ==(Object other) =>
      other is TugboatErrorTracking &&
      other.autocapture == autocapture &&
      other.messages == messages &&
      other.buildId == buildId;

  @override
  int get hashCode => Object.hash(autocapture, messages, buildId);
}

/// Mechanism types this SDK records.
abstract final class TugboatErrorMechanisms {
  static const manual = 'manual';
  static const flutterError = 'flutter_error';
  static const platformDispatcher = 'platform_dispatcher';
}

/// The default build id sent with every error (see
/// [TugboatErrorTracking.buildId]): the Dart AOT snapshot's build id
/// ([NativeRuntime.buildId]), the same value a release stack prints in its
/// `build_id:` header and that `flutter symbolize` matches against the
/// `--split-debug-info` symbols. Null in debug (JIT) builds, where stacks are
/// already readable.
String? tugboatErrorBuildId() {
  try {
    final id = NativeRuntime.buildId;
    return id == null || id.isEmpty ? null : id;
  } catch (_) {
    return null;
  }
}

/// [TugboatErrorTracking.buildId] when set and not blank, else
/// [tugboatErrorBuildId].
String? tugboatErrorBuildIdFor(TugboatErrorTracking? tracking) {
  final override = tracking?.buildId;
  if (override != null && override.trim().isNotEmpty) return override;
  return tugboatErrorBuildId();
}

/// The exceptions of one Dart error, the thrown one first.
///
/// Dart has no standard cause field, so a chain only grows where Dart wraps
/// an error: an [AsyncError] is unwrapped to the error it carries (its stack
/// fills in a missing one). The walk stops at a cycle and after
/// `TugboatErrorLimits.maxExceptions + 1` entries, so the recorder can count
/// the cut.
List<TugboatErrorException> tugboatExceptionChain(
  Object error,
  StackTrace? stackTrace, {
  required String mechanism,
  required bool handled,
}) {
  final exceptions = <TugboatErrorException>[];
  final seen = <Object>[];
  Object? current = error;
  StackTrace? stack = stackTrace;
  final errorMechanism = TugboatErrorMechanism(
    type: mechanism,
    handled: handled,
  );
  while (current != null &&
      exceptions.length <= TugboatErrorLimits.maxExceptions) {
    final candidate = current;
    if (seen.any((s) => identical(s, candidate))) break;
    seen.add(candidate);
    if (candidate is AsyncError) {
      stack ??= candidate.stackTrace;
      current = candidate.error;
      continue;
    }
    exceptions.add(
      TugboatErrorException(
        type: _typeName(candidate),
        value: _message(candidate),
        mechanism: errorMechanism,
        rawStack: _rawStack(stack ?? _ownStack(candidate)),
      ),
    );
    current = null;
  }
  return exceptions;
}

String _typeName(Object error) {
  try {
    return error.runtimeType.toString();
  } catch (_) {
    return 'Object';
  }
}

String? _message(Object error) {
  try {
    // Never more than the host elision bound (section 6.4): the recorder
    // cuts to 1024 units and flags the cut from the 1025th.
    final text = error.toString();
    return text.length > TugboatErrorLimits.maxValueLength + 1
        ? text.substring(0, TugboatErrorLimits.maxValueLength + 1)
        : text;
  } catch (_) {
    return null;
  }
}

StackTrace? _ownStack(Object error) {
  try {
    return error is Error ? error.stackTrace : null;
  } catch (_) {
    return null;
  }
}

String? _rawStack(StackTrace? stack) {
  if (stack == null) return null;
  try {
    final raw = stack.toString();
    return raw.isEmpty ? null : raw;
  } catch (_) {
    return null;
  }
}

/// Called by a hook with an error it caught, before the previous handler
/// runs.
typedef TugboatCaughtErrorCallback =
    void Function(Object error, StackTrace? stackTrace, String mechanism);

/// The automatic hooks. Installed at most once per process; a later
/// [install] only replaces the callbacks, so the hooks never chain to
/// themselves.
abstract final class TugboatErrorHooks {
  static bool _installed = false;
  static FlutterExceptionHandler? _previousFlutterOnError;
  static ErrorCallback? _previousPlatformOnError;
  static TugboatCaughtErrorCallback? _onCaught;
  static VoidCallback? _afterChain;

  static bool get installed => _installed;

  /// Wraps the current `FlutterError.onError` and
  /// `PlatformDispatcher.instance.onError`.
  ///
  /// [onCaught] runs first and must not throw (it is guarded anyway). The
  /// previous handler runs next, with the same arguments, and its result is
  /// returned as is. [afterChain] runs once the previous handler has returned
  /// or thrown.
  static void install({
    required TugboatCaughtErrorCallback onCaught,
    required VoidCallback afterChain,
  }) {
    _onCaught = onCaught;
    _afterChain = afterChain;
    if (_installed) return;
    _installed = true;
    final flutterOnError = FlutterError.onError;
    if (!identical(flutterOnError, _onFlutterError)) {
      _previousFlutterOnError = flutterOnError;
      FlutterError.onError = _onFlutterError;
    }
    final dispatcher = PlatformDispatcher.instance;
    final platformOnError = dispatcher.onError;
    if (!identical(platformOnError, _onPlatformError)) {
      _previousPlatformOnError = platformOnError;
      dispatcher.onError = _onPlatformError;
    }
  }

  static void _onFlutterError(FlutterErrorDetails details) {
    if (!details.silent) {
      _caught(
        details.exception,
        details.stack,
        TugboatErrorMechanisms.flutterError,
      );
    }
    try {
      _previousFlutterOnError?.call(details);
    } finally {
      _chained();
    }
  }

  static bool _onPlatformError(Object error, StackTrace stack) {
    _caught(error, stack, TugboatErrorMechanisms.platformDispatcher);
    try {
      return _previousPlatformOnError?.call(error, stack) ?? false;
    } finally {
      _chained();
    }
  }

  static void _caught(Object error, StackTrace? stack, String mechanism) {
    try {
      _onCaught?.call(error, stack, mechanism);
    } catch (_) {
      // Recording never changes what happens to the error.
    }
  }

  static void _chained() {
    try {
      _afterChain?.call();
    } catch (_) {}
  }

  /// Puts back the handlers seen at install, where ours are still the
  /// current ones, and forgets the install. Tests only.
  @visibleForTesting
  static void debugUninstall() {
    if (identical(FlutterError.onError, _onFlutterError)) {
      FlutterError.onError = _previousFlutterOnError;
    }
    final dispatcher = PlatformDispatcher.instance;
    if (identical(dispatcher.onError, _onPlatformError)) {
      dispatcher.onError = _previousPlatformOnError;
    }
    _installed = false;
    _previousFlutterOnError = null;
    _previousPlatformOnError = null;
    _onCaught = null;
    _afterChain = null;
  }
}

/// Locates the directory that holds the SDK's own files.
typedef TugboatErrorStoreDirectory = Future<Directory> Function();

/// The file that keeps an uncaught error alive across a process death.
///
/// A hook writes the error, as a `fatal` collector event of the session it
/// happened in, synchronously before it calls the previous handler, and
/// deletes it once that handler returns. When the process dies in between
/// (the previous handler exits, or the platform kills the app), the file
/// survives, and the next launch sends it ([takeUnsent], then
/// [deleteUnsent] once the collector has answered).
///
/// Writes need the directory resolved first ([prepare], which is async); a
/// write before that is skipped. Every failure is swallowed.
class TugboatPendingFatalStore {
  TugboatPendingFatalStore({required TugboatErrorStoreDirectory directory})
    : _directory = directory;

  static TugboatPendingFatalStore instance = TugboatPendingFatalStore(
    directory: getApplicationSupportDirectory,
  );

  static const directoryName = 'tugboat';
  static const pendingFileName = 'pending_fatal_error.json';
  static const unsentFileName = 'unsent_fatal_error.json';

  /// Largest file read back; anything bigger is treated as corrupt.
  static const maxFileBytes = 512 * 1024;

  final TugboatErrorStoreDirectory _directory;
  Directory? _resolved;
  Future<Directory?>? _preparing;

  /// Resolves (and creates) the directory. Safe to call repeatedly.
  Future<Directory?> prepare() => _preparing ??= _resolve();

  Future<Directory?> _resolve() async {
    try {
      final base = await _directory();
      final dir = Directory('${base.path}/$directoryName');
      await dir.create(recursive: true);
      return _resolved = dir;
    } catch (_) {
      _preparing = null;
      return null;
    }
  }

  File? _file(String name) {
    final dir = _resolved;
    return dir == null ? null : File('${dir.path}/$name');
  }

  /// Writes [event] synchronously. False when the directory is not resolved
  /// yet or the write failed.
  bool writeSync(Map<String, Object?> event) {
    try {
      final file = _file(pendingFileName);
      if (file == null) return false;
      file.writeAsStringSync(jsonEncode(event), flush: true);
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Deletes the pending file synchronously: the handler returned.
  void clearSync() {
    try {
      final file = _file(pendingFileName);
      if (file != null && file.existsSync()) file.deleteSync();
    } catch (_) {}
  }

  /// The event left by a process that died while handling an error, or an
  /// empty list. The pending file is moved aside first, so this launch's own
  /// hooks cannot overwrite it before it is sent.
  Future<List<Map<String, Object?>>> takeUnsent() async {
    try {
      final dir = await prepare();
      if (dir == null) return const [];
      final pending = File('${dir.path}/$pendingFileName');
      final unsent = File('${dir.path}/$unsentFileName');
      if (await pending.exists()) await pending.rename(unsent.path);
      if (!await unsent.exists()) return const [];
      if (await unsent.length() > maxFileBytes) {
        await unsent.delete();
        return const [];
      }
      final decoded = jsonDecode(await unsent.readAsString());
      if (decoded is! Map<String, Object?> || decoded['eventType'] != 'error') {
        await unsent.delete();
        return const [];
      }
      return [decoded];
    } catch (_) {
      return const [];
    }
  }

  /// Deletes the event [takeUnsent] returned: the collector answered.
  Future<void> deleteUnsent() async {
    try {
      final dir = await prepare();
      if (dir == null) return;
      final unsent = File('${dir.path}/$unsentFileName');
      if (await unsent.exists()) await unsent.delete();
    } catch (_) {}
  }
}
