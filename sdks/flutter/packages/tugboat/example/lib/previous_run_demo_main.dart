// Device check for `app_exit` and `app_version_changed`.
//
//   flutter run -t lib/previous_run_demo_main.dart
//
// The app runs its own collector on loopback, so the check needs no network.
// Each launch prints every event of the two types that reaches the collector
// endpoint as one or more `PREVIOUS_RUN_DEMO <json>` lines, then `ready`, and
// shows them on screen. The buttons end or block the process:
//
// - Block: the main thread sleeps for 30 s. Tap the screen meanwhile and
//   Android reports an ANR.
// - Native crash: raises SIGSEGV.
// - Exit: ends the process with status 3.
//
// `adb shell am kill com.example.example` (app in the background) and
// `adb shell am crash com.example.example` cover the other reasons.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:tugboat/tugboat.dart';

final _received = ValueNotifier<List<String>>(const []);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) => unawaited(_serve(request)));
  final collector = await TugboatCollectorHost.fromPlatform(
    baseUrl: 'http://127.0.0.1:${server.port}',
    apiKey: 'previous-run-demo',
  );
  runApp(_PreviousRunDemoApp(collector: collector));
}

void _report(String line) {
  _received.value = [..._received.value, line];
  // Logcat cuts long lines.
  for (var i = 0; i < line.length; i += 800) {
    final part = line.substring(i, i + 800 < line.length ? i + 800 : null);
    // stdout reaches `devicectl --console`; debugPrint reaches logcat.
    Platform.isIOS
        ? stdout.writeln('PREVIOUS_RUN_DEMO $part')
        : debugPrint('PREVIOUS_RUN_DEMO $part');
  }
}

Future<void> _serve(HttpRequest request) async {
  final body = await request.fold<List<int>>(
    [],
    (all, part) => all..addAll(part),
  );
  final response = request.response..statusCode = 202;
  switch (request.uri.path) {
    case '/v1/events/batch':
      final batch = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
      for (final event in batch['events']! as List) {
        final type = (event as Map)['eventType'];
        if (type == 'app_exit' || type == 'app_version_changed') {
          _report(jsonEncode(event));
        }
      }
      response.write('{}');
    case '/v1/sessions':
      final session = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
      if (session['eventType'] == 'session_start') {
        final app = session['appInfo']! as Map;
        _report(
          'session ${session['sessionId']} pid=$pid '
          'version=${app['version']}+${app['buildNumber']}',
        );
        // The events follow the session start within a flush or two.
        Timer(const Duration(seconds: 8), () => _report('ready'));
      }
      response.write(jsonEncode({'sessionId': session['sessionId']}));
    default:
      response.write('{}');
  }
  await response.close();
}

class _PreviousRunDemoApp extends StatelessWidget {
  const _PreviousRunDemoApp({required this.collector});

  final TugboatCollectorConfig collector;

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorObservers: [TugboatReplay.navigatorObserver],
    builder: (context, child) => TugboatReplay.wrapApp(
      config: TugboatReplayConfig(enabled: true, collector: collector),
      child: child!,
    ),
    home: Scaffold(
      appBar: AppBar(title: const Text('Previous run')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                onPressed: () => sleep(const Duration(seconds: 30)),
                child: const Text('Block'),
              ),
              FilledButton(
                onPressed: () => Process.killPid(pid, ProcessSignal.sigsegv),
                child: const Text('Native crash'),
              ),
              FilledButton(onPressed: () => exit(3), child: const Text('Exit')),
            ],
          ),
          ValueListenableBuilder(
            valueListenable: _received,
            builder: (context, lines, _) => Text(lines.join('\n\n')),
          ),
        ],
      ),
    ),
  );
}
