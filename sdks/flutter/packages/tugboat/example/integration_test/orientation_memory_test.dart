// Rotates the real app and checks that `orientation_changed` and
// `memory_sample` leave the device in the SDK's HTTP batches. The collector is
// a loopback server in this process, so a phone needs no route to the host.
//
//   flutter test integration_test/orientation_memory_test.dart -d <device-id>
//
// The received events are also written to `tugboat_signals.json` in the app's
// temporary directory, for runs with no attached tool.
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:tugboat/tugboat.dart';
import 'package:tugboat_example/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  // `flutter test` on the package also loads this folder on the host, which has
  // no plugins and nothing to rotate.
  final onDevice = Platform.isAndroid || Platform.isIOS;
  testWidgets('orientation and memory events are delivered', skip: !onDevice, (
    tester,
  ) async {
    final received = <Map<String, dynamic>>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final bytes = await request.expand((chunk) => chunk).toList();
      if (request.uri.path == '/v1/events/batch') {
        final body = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
        received.addAll((body['events'] as List).cast());
      }
      final reply = request.uri.path == '/v1/sessions'
          ? {'sessionId': (jsonDecode(utf8.decode(bytes)) as Map)['sessionId']}
          : const <String, Object?>{};
      request.response
        ..statusCode = HttpStatus.accepted
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(reply));
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    addTearDown(() => SystemChrome.setPreferredOrientations(const []));

    Future<void> pumpFor(Duration duration) async {
      final watch = Stopwatch()..start();
      while (watch.elapsed < duration) {
        await tester.pump(const Duration(milliseconds: 50));
      }
    }

    Future<void> rotate(DeviceOrientation orientation) async {
      await SystemChrome.setPreferredOrientations([orientation]);
      await pumpFor(const Duration(seconds: 3));
    }

    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    await tester.pumpWidget(
      ReplayDemoApp(
        captureMemorySamples: true,
        memorySampleInterval: const Duration(seconds: 5),
        collector: await TugboatCollectorHost.fromPlatform(
          baseUrl: 'http://127.0.0.1:${server.port}',
          apiKey: 'device-test',
        ),
      ),
    );
    await pumpFor(const Duration(seconds: 3));
    await rotate(DeviceOrientation.landscapeLeft);
    await rotate(DeviceOrientation.portraitUp);
    // TUGBOAT_SIGNALS_HOLD leaves time to background and reopen the app.
    await pumpFor(
      const Duration(seconds: int.fromEnvironment('TUGBOAT_SIGNALS_HOLD')),
    );
    await TugboatReplay.controller!.flushCapture();
    await pumpFor(const Duration(seconds: 2));

    final signals = [
      for (final event in received)
        if (const {
          'orientation_changed',
          'memory_sample',
          'app_backgrounded',
          'app_foregrounded',
        }.contains(event['eventType']))
          event,
    ];
    await File(
      '${Directory.systemTemp.path}/tugboat_signals.json',
    ).writeAsString(jsonEncode(signals), flush: true);
    for (final event in signals) {
      debugPrint(
        'SIGNAL ${event['atMs']} ${event['eventType']} '
        '${jsonEncode(event['payload'])}',
      );
    }

    final flips = [
      for (final event in signals)
        if (event['eventType'] == 'orientation_changed')
          (event['payload'] as Map)['orientation'],
    ];
    expect(flips, ['landscape', 'portrait']);
    final samples = [
      for (final event in signals)
        if (event['eventType'] == 'memory_sample') event['payload'] as Map,
    ];
    expect(
      samples.map((sample) => sample['trigger']),
      containsAll(['session_start', 'route_change', 'interval']),
    );
    expect(samples.map((s) => s['rssBytes'] as int), everyElement(isPositive));
  });
}
