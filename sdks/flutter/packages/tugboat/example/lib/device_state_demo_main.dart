// Device check for `thermal_state`, `low_power_mode`, `battery_sample` and
// `storage_sample`.
//
//   flutter run -t lib/device_state_demo_main.dart
//
// The app runs its own collector on loopback, so the check needs no network and
// no host machine. Every event of these types that the collector receives is
// shown on screen, newest first, and printed as one `DEVICE_STATE <json>` line.
// So is the `device` object of the session start it receives.
// Events are also appended to `device_state.jsonl` in the app's temporary
// directory as they are captured: unplugging a phone can end its console, and
// iOS can close the loopback server while the app is suspended.
// Heat the device, toggle battery saver or Low Power Mode, and send the app to
// the background and back.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:tugboat/tugboat.dart';

const _types = {
  'thermal_state',
  'low_power_mode',
  'battery_sample',
  'storage_sample',
};

final _log = File('${Directory.systemTemp.path}/device_state.jsonl');

final _received = ValueNotifier<List<String>>(const []);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) => unawaited(_serve(request)));
  final collector = await TugboatCollectorHost.fromPlatform(
    baseUrl: 'http://127.0.0.1:${server.port}',
    apiKey: 'device-state-demo',
  );
  final device = collector.deviceInfo;
  _report(
    'device ${device.model} ${device.platform} ${device.osVersion} '
    'batteryPercent=${device.batteryPercent} '
    'storageFreeMb=${device.storageFreeMb}',
  );
  runApp(_DeviceStateDemoApp(collector: collector));
}

void _report(String line) {
  _received.value = [line, ..._received.value];
  // stdout reaches `devicectl --console`; debugPrint reaches logcat.
  if (Platform.isIOS) {
    stdout.writeln('DEVICE_STATE $line');
  } else {
    debugPrint('DEVICE_STATE $line');
  }
}

Future<void> _serve(HttpRequest request) async {
  final body = await request.fold<List<int>>(
    [],
    (all, part) => all..addAll(part),
  );
  Object? reply = const <String, Object?>{};
  switch (request.uri.path) {
    case '/v1/events/batch':
      final batch = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
      for (final event in batch['events']! as List) {
        if (_types.contains((event as Map)['eventType'])) {
          _report(jsonEncode(event));
        }
      }
    case '/v1/sessions':
      final session = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
      _report('session_start device=${jsonEncode(session['device'])}');
      reply = {'sessionId': session['sessionId']};
  }
  request.response
    ..statusCode = HttpStatus.accepted
    ..write(jsonEncode(reply));
  await request.response.close();
}

/// Writes device-state and app lifecycle events to [_log] at capture time.
class _FileSink
    implements TugboatCaptureSinkFactory, TugboatSessionCaptureSink {
  const _FileSink();

  @override
  TugboatSessionCaptureSink create(TugboatSinkSessionContext context) => this;

  @override
  void accept(TugboatCaptureEnvelope envelope) {
    final event = envelope.event;
    if (event == null) return;
    if (!_types.contains(event.type) && !event.type.startsWith('app_')) return;
    _log.writeAsStringSync(
      '${jsonEncode(event.toJson())}\n',
      mode: FileMode.append,
      flush: true,
    );
  }

  @override
  Future<void> start(TugboatSinkSessionContext context) async {}

  @override
  Future<void> flush() async {}

  @override
  Future<void> finish() async {}

  @override
  Future<void> dispose() async {}
}

class _DeviceStateDemoApp extends StatelessWidget {
  const _DeviceStateDemoApp({required this.collector});

  final TugboatCollectorConfig collector;

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorObservers: [TugboatReplay.navigatorObserver],
    builder: (context, child) => TugboatReplay.wrapApp(
      config: TugboatReplayConfig(
        enabled: true,
        collector: collector,
        sinkFactories: const [_FileSink()],
        captureMemorySamples: true,
        memorySampleInterval: const Duration(seconds: 15),
      ),
      child: child!,
    ),
    home: Scaffold(
      appBar: AppBar(title: const Text('Device state evidence')),
      body: ValueListenableBuilder(
        valueListenable: _received,
        builder: (context, lines, _) => ListView(
          padding: const EdgeInsets.all(16),
          children: [for (final line in lines) Text('$line\n')],
        ),
      ),
    ),
  );
}
