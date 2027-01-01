// Device check for `unfinished_requests`.
//
//   flutter run -t lib/unfinished_requests_demo_main.dart
//
// The app runs its own server on loopback, which is both the API the adapters
// call and the Tugboat collector. It holds every API request until the app
// tells it to answer. On its own the app starts one request with each adapter,
// opens a second screen and starts a third there. Then send it to the
// background and open it again: it answers the three, starts another and ends
// the session. The events that reach the collector are shown on screen and
// printed as `UNFINISHED_DEMO <json>` lines.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:tugboat/tugboat.dart';
import 'package:tugboat_dio/tugboat_dio.dart';
import 'package:tugboat_http/tugboat_http.dart';

const _shownTypes = {
  'unfinished_requests',
  'network_call',
  'route_change',
  'app_backgrounded',
  'session_end',
};

final _received = ValueNotifier<List<String>>(const []);
final _navigator = GlobalKey<NavigatorState>();
var _answer = Completer<void>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) => unawaited(_serve(request)));
  final baseUrl = 'http://127.0.0.1:${server.port}';
  final collector = await TugboatCollectorHost.fromPlatform(
    baseUrl: baseUrl,
    apiKey: 'unfinished-demo',
  );
  runApp(_DemoApp(collector: collector));
  unawaited(_run(baseUrl));
}

Future<void> _run(String baseUrl) async {
  final dio = Dio(BaseOptions(baseUrl: baseUrl));
  TugboatDioInterceptor.install(dio, routeResolver: (_) => '/dio/orders/:id');
  final client = TugboatHttpClient(
    http.Client(),
    routeResolver: (_) => '/http/orders/:id',
  );
  final url = Uri.parse('$baseUrl/orders/secret-42?token=private');

  // Let the capture session start first.
  await Future<void>.delayed(const Duration(seconds: 3));
  final calls = <Future<Object?>>[
    dio.post<Object?>('/orders/secret-42?token=private'),
    client.get(url),
  ];
  await Future<void>.delayed(const Duration(seconds: 1));
  unawaited(_navigator.currentState!.pushNamed('/details'));
  await Future<void>.delayed(const Duration(seconds: 1));
  calls.add(client.get(url));

  final resumed = Completer<void>();
  final listener = AppLifecycleListener(onShow: resumed.complete);
  _report('send the app to the background, then open it again');
  await resumed.future;
  listener.dispose();
  await Future<void>.delayed(const Duration(seconds: 2));
  _answer.complete();
  await Future.wait(calls);

  _answer = Completer<void>();
  final last = dio.get<Object?>('/orders/secret-42');
  await Future<void>.delayed(const Duration(seconds: 1));
  TugboatReplay.deactivate();
  _answer.complete();
  await last;
}

void _report(String line) {
  _received.value = [..._received.value, line];
  // stdout reaches `devicectl --console`; debugPrint reaches logcat.
  if (Platform.isIOS) {
    stdout.writeln('UNFINISHED_DEMO $line');
  } else {
    debugPrint('UNFINISHED_DEMO $line');
  }
}

Future<void> _serve(HttpRequest request) async {
  final body = await request.fold<List<int>>(
    [],
    (all, part) => all..addAll(part),
  );
  final response = request.response;
  switch (request.uri.path) {
    case '/v1/events/batch':
      final batch = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
      for (final event in (batch['events']! as List).cast<Map>()) {
        if (event['eventType'] == 'unfinished_requests') {
          _report(jsonEncode(event));
        } else if (_shownTypes.contains(event['eventType'])) {
          final payload = event['payload'] as Map?;
          _report(
            '${event['eventType']} atMs=${event['atMs']} '
            'route=${event['route'] ?? payload?['route']} '
            'durationMs=${payload?['durationMs']}',
          );
        }
      }
      response.statusCode = 202;
      response.write('{}');
    case '/v1/sessions':
      final session = jsonDecode(utf8.decode(body)) as Map<String, Object?>;
      response.statusCode = 202;
      response.write(jsonEncode({'sessionId': session['sessionId']}));
    case '/v1/frames':
      response.statusCode = 202;
      response.write('{}');
    default:
      await _answer.future;
      response.write('{}');
  }
  await response.close();
}

class _DemoApp extends StatelessWidget {
  const _DemoApp({required this.collector});

  final TugboatCollectorConfig collector;

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorKey: _navigator,
    navigatorObservers: [TugboatReplay.navigatorObserver],
    builder: (context, child) => TugboatReplay.wrapApp(
      config: TugboatReplayConfig(enabled: true, collector: collector),
      child: child!,
    ),
    routes: {
      '/': (_) => const _EventsScreen(title: 'Home'),
      '/details': (_) => const _EventsScreen(title: 'Details'),
    },
  );
}

class _EventsScreen extends StatelessWidget {
  const _EventsScreen({required this.title});

  final String title;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: ValueListenableBuilder(
      valueListenable: _received,
      builder: (context, lines, _) => ListView(
        padding: const EdgeInsets.all(12),
        children: [
          for (final line in lines)
            Text('$line\n', style: const TextStyle(fontSize: 11)),
        ],
      ),
    ),
  );
}
