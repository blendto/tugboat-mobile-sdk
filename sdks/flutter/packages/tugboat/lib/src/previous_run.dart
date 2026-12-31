// What a new process can tell about the runs before it: how earlier processes
// of the app ended (`app_exit`, Android 11 and later) and which version last
// recorded a session (`app_version_changed`, Android and iOS).
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// Locates the directory that holds the SDK's own files.
typedef TugboatPreviousRunDirectory = Future<Directory> Function();

/// The installed app version, as the platform reports it.
typedef TugboatInstalledVersion = ({String version, String buildNumber});

/// One evidence event about an earlier run.
typedef TugboatPreviousRunEvent = ({String type, Map<String, Object?> data});

/// The platform's exit records (`ApplicationExitInfo`), or null when it keeps
/// none. A null `afterMs` asks for the records without their ANR traces.
typedef TugboatExitReader =
    Future<List<Map<String, Object?>>?> Function(int? afterMs);

/// Reads what earlier runs left behind, once per process, and remembers in
/// `tugboat/previous_run.json` what was already reported.
///
/// The file is written before anything is returned, and nothing is returned
/// when it cannot be written: an exit can be lost that way, but never sent
/// twice. Without a file (a first launch, or cleared data) nothing is known to
/// be new, so the records found then are only marked as seen.
///
/// Every failure is swallowed.
class TugboatPreviousRun {
  TugboatPreviousRun({
    required TugboatPreviousRunDirectory directory,
    required Future<TugboatInstalledVersion?> Function() readVersion,
    required TugboatExitReader readExits,
    int? processId,
  }) : _directory = directory,
       _readVersion = readVersion,
       _readExits = readExits,
       _pid = processId ?? pid;

  static TugboatPreviousRun instance = _platform();

  static TugboatPreviousRun _platform() => TugboatPreviousRun(
    directory: getApplicationSupportDirectory,
    readVersion: _installedVersion,
    readExits: _platformExits,
  );

  /// Test/helper: forgets what this process already read.
  static void resetForTest() => instance = _platform();

  static const MethodChannel channel = MethodChannel('tugboat/app_exit');
  static const directoryName = 'tugboat';
  static const fileName = 'previous_run.json';

  static const _exitMarkerKey = 'lastExitAtMs';
  static const _sessionKey = 'session';
  static const _versionKey = 'app';

  final TugboatPreviousRunDirectory _directory;
  final Future<TugboatInstalledVersion?> Function() _readVersion;
  final TugboatExitReader _readExits;
  final int _pid;

  bool _taken = false;
  bool _tracksExits = false;
  Future<void> _queue = Future<void>.value();

  /// Notes that [sessionId] runs in this process, so that the next one can say
  /// which session an exit ended. The process's first call also returns the
  /// events about earlier runs, oldest exit first.
  Future<List<TugboatPreviousRunEvent>> sessionStarted({
    required String sessionId,
    required DateTime startedAt,
    required bool exits,
    required bool versionChanges,
  }) => _serial(() async {
    final file = await _file();
    final state = await _load(file);
    final events = <TugboatPreviousRunEvent>[];
    if (!_taken) {
      _taken = true;
      if (exits) events.addAll(await _takeExits(state));
      if (versionChanges) events.addAll(await _takeVersionChange(state));
    }
    if (exits && _tracksExits) {
      state[_sessionKey] = {
        'id': sessionId,
        'pid': _pid,
        'startedAtMs': startedAt.millisecondsSinceEpoch,
      };
    }
    await _save(file, state);
    return events;
  }, orElse: const []);

  /// The collector gave the running session another id than the SDK's own.
  Future<void> sessionRenamed(String sessionId) => _serial(() async {
    if (!_tracksExits) return;
    final file = await _file();
    final state = await _load(file);
    final session = state[_sessionKey];
    if (session is! Map || session['pid'] != _pid) return;
    if (session['id'] == sessionId) return;
    state[_sessionKey] = {...session, 'id': sessionId};
    await _save(file, state);
  }, orElse: null);

  Future<List<TugboatPreviousRunEvent>> _takeExits(
    Map<String, Object?> state,
  ) async {
    final marker = state[_exitMarkerKey];
    final after = marker is int ? marker : null;
    final List<Map<String, Object?>>? records;
    try {
      records = await _readExits(after);
    } catch (_) {
      return const [];
    }
    if (records == null) return const [];
    _tracksExits = true;

    final found = [
      for (final record in records)
        if (record['timestampMs'] case final int at when at > (after ?? 0))
          (at: at, record: record),
    ]..sort((a, b) => a.at.compareTo(b.at));
    state[_exitMarkerKey] = found.isEmpty ? after ?? 0 : found.last.at;
    if (after == null) return const [];

    var session = state[_sessionKey];
    final events = <TugboatPreviousRunEvent>[];
    for (final (:at, :record) in found) {
      String? sessionId;
      if (session is Map &&
          session['pid'] == record['pid'] &&
          session['startedAtMs'] is int &&
          (session['startedAtMs'] as int) <= at) {
        sessionId = session['id'] as String?;
        // The OS can give the same pid to a later process.
        session = null;
      }
      events.add((
        type: 'app_exit',
        data: tugboatAppExitData(record, previousSessionId: sessionId),
      ));
    }
    return events;
  }

  Future<List<TugboatPreviousRunEvent>> _takeVersionChange(
    Map<String, Object?> state,
  ) async {
    final TugboatInstalledVersion? now;
    try {
      now = await _readVersion();
    } catch (_) {
      return const [];
    }
    if (now == null) return const [];
    final before = state[_versionKey];
    state[_versionKey] = {
      'version': now.version,
      'buildNumber': now.buildNumber,
    };
    if (before is! Map) return const [];
    final version = before['version'];
    final buildNumber = before['buildNumber'];
    if (version is! String || buildNumber is! String) return const [];
    if (version == now.version && buildNumber == now.buildNumber) {
      return const [];
    }
    return [
      (
        type: 'app_version_changed',
        data: {
          'previousVersion': version,
          'previousBuildNumber': buildNumber,
          'version': now.version,
          'buildNumber': now.buildNumber,
        },
      ),
    ];
  }

  Future<T> _serial<T>(Future<T> Function() body, {required T orElse}) {
    final result = _queue.then((_) => body()).catchError((Object _) => orElse);
    _queue = result.then((_) {});
    return result;
  }

  Future<File> _file() async {
    final base = await _directory();
    return File('${base.path}/$directoryName/$fileName');
  }

  /// Empty when there is no file or it holds something else. A file that
  /// exists but cannot be read throws: treating it as absent would forget what
  /// was reported.
  static Future<Map<String, Object?>> _load(File file) async {
    if (!await file.exists()) return {};
    final text = await file.readAsString();
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, Object?>) return decoded;
    } on FormatException {
      // Not ours any more.
    }
    return {};
  }

  /// Replaces the file in one step, so a process killed here leaves the old
  /// or the new one.
  static Future<void> _save(File file, Map<String, Object?> state) async {
    await file.parent.create(recursive: true);
    final next = File('${file.path}.tmp');
    await next.writeAsString(jsonEncode(state), flush: true);
    await next.rename(file.path);
  }

  static Future<TugboatInstalledVersion?> _installedVersion() async {
    if (!Platform.isAndroid && !Platform.isIOS) return null;
    final info = await PackageInfo.fromPlatform();
    return (version: info.version, buildNumber: info.buildNumber);
  }

  static Future<List<Map<String, Object?>>?> _platformExits(
    int? afterMs,
  ) async {
    if (!Platform.isAndroid) return null;
    final records = await channel.invokeListMethod<Object?>('getExits', {
      'afterMs': afterMs,
    });
    if (records == null) return null;
    return [
      for (final record in records)
        if (record is Map) record.cast<String, Object?>(),
    ];
  }
}

/// `ApplicationExitInfo.REASON_*`, by value.
const List<String> _exitReasons = [
  'unknown',
  'exit_self',
  'signaled',
  'low_memory',
  'crash',
  'crash_native',
  'anr',
  'initialization_failure',
  'permission_change',
  'excessive_resource_usage',
  'user_requested',
  'user_stopped',
  'dependency_died',
  'other',
  'freezer',
  'package_state_change',
  'package_updated',
];

/// `RunningAppProcessInfo.IMPORTANCE_*`.
const Map<int, String> _importances = {
  100: 'foreground',
  125: 'foreground_service',
  200: 'visible',
  230: 'perceptible',
  300: 'service',
  325: 'top_sleeping',
  350: 'cant_save_state',
  400: 'cached',
  1000: 'gone',
};

/// The `data` of one `app_exit` event, from one platform record.
@visibleForTesting
Map<String, Object?> tugboatAppExitData(
  Map<String, Object?> record, {
  String? previousSessionId,
}) {
  final reason = record['reason'] as int? ?? 0;
  final importance = record['importance'] as int?;
  return {
    'exitedAt': DateTime.fromMillisecondsSinceEpoch(
      record['timestampMs']! as int,
      isUtc: true,
    ).toIso8601String(),
    'reason': reason >= 0 && reason < _exitReasons.length
        ? _exitReasons[reason]
        : 'unknown',
    'reasonCode': reason,
    'status': ?record['status'],
    if (importance != null) ...{
      'importance': _importances[importance] ?? 'unknown',
      'importanceCode': importance,
    },
    'processName': ?record['processName'],
    'pssBytes': ?_kbToBytes(record['pssKb']),
    'rssBytes': ?_kbToBytes(record['rssKb']),
    'description': ?tugboatExitDescription(record['description']),
    'mainThreadStack': ?tugboatMainThreadStack(record['mainThread']),
    'previousSessionId': ?previousSessionId,
  };
}

/// Null for 0, which the platform reports when it took no reading.
int? _kbToBytes(Object? kb) => kb is int && kb > 0 ? kb * 1024 : null;

const int _maxDescriptionLength = 256;

final RegExp _intentData = RegExp(r'\bdat=\S+');
final RegExp _url = RegExp(r'\b[a-zA-Z][a-zA-Z0-9+.\-]*://\S+');
final RegExp _email = RegExp(r'[\w.+\-]+@[\w\-]+(\.[\w\-]+)+');

/// The system's sentence about the exit, cut to 256 characters. An ANR in a
/// broadcast or service quotes the intent, whose data can be a full URL, so
/// intent data, URLs and email addresses are taken out.
@visibleForTesting
String? tugboatExitDescription(Object? raw) {
  if (raw is! String) return null;
  final text = raw
      .replaceAll(_intentData, 'dat=<removed>')
      .replaceAll(_url, '<removed>')
      .replaceAll(_email, '<removed>')
      .trim();
  return text.isEmpty ? null : _cut(text, _maxDescriptionLength);
}

const int _maxStackLines = 40;
const int _maxStackLineLength = 240;
const int _maxStackLength = 4096;

final RegExp _stackLine = RegExp(r'^("main"|at |native: |- )');

/// The folder Android installs the app in: its random parts are one device's.
final RegExp _installFolder = RegExp(r'/data/app/[^\s!]*==/');

/// The main thread's header, frames and lock lines from an ANR trace, cut to
/// 40 lines and 4096 characters.
@visibleForTesting
String? tugboatMainThreadStack(Object? raw) {
  if (raw is! String) return null;
  final lines = <String>[];
  var length = 0;
  for (final line in raw.split('\n')) {
    final whole = line.trim();
    if (!_stackLine.hasMatch(whole)) continue;
    final text = _cut(
      whole.replaceAll(_installFolder, '/data/app/'),
      _maxStackLineLength,
    );
    length += text.length + 1;
    if (lines.length == _maxStackLines || length > _maxStackLength) break;
    lines.add(text);
  }
  return lines.isEmpty ? null : lines.join('\n');
}

String _cut(String text, int length) =>
    text.length <= length ? text : text.substring(0, length);
