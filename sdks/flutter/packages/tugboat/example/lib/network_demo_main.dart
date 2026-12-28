// Device check for `network_call` body sizes and `connectivity_changed`.
//
//   flutter run -t lib/network_demo_main.dart
//
// The app runs its own server on loopback. The server plays both the API the
// adapters call and the Tugboat collector, so the check needs no network, no
// host machine and no `adb reverse`, and keeps working with every radio off.
// Every event of the two types that reaches the collector endpoint is shown on
// screen and printed as one `NETWORK_DEMO <json>` line.
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:tugboat/tugboat.dart';
import 'package:tugboat_dio/tugboat_dio.dart';
import 'package:tugboat_http/tugboat_http.dart';

final _received = ValueNotifier<List<String>>(const []);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.autoCompress = true;
  server.listen((request) => unawaited(_serve(request)));
  final baseUrl = 'http://127.0.0.1:${server.port}';
  final collector = await TugboatCollectorHost.fromPlatform(
    baseUrl: baseUrl,
    apiKey: 'network-demo',
  );
  _report('session_start networkType=${collector.deviceInfo.networkType}');
  runApp(_NetworkDemoApp(collector: collector, baseUrl: baseUrl));
}

void _report(String line) {
  _received.value = [..._received.value, line];
  // stdout reaches `devicectl --console`; debugPrint reaches logcat.
  if (Platform.isIOS) {
    stdout.writeln('NETWORK_DEMO $line');
  } else {
    debugPrint('NETWORK_DEMO $line');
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
      for (final event in batch['events']! as List) {
        final type = (event as Map)['eventType'];
        if (type == 'network_call' || type == 'connectivity_changed') {
          _report(jsonEncode(event));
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
    case '/fixed':
      response.headers.contentType = ContentType.json;
      final bytes = utf8.encode(jsonEncode({'items': 'x' * 1000}));
      response.contentLength = bytes.length;
      response.add(bytes);
    default: // '/chunked': no Content-Length, gzip when the client accepts it.
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({'items': 'x' * 2000}));
  }
  await response.close();
}

class _NetworkDemoApp extends StatelessWidget {
  const _NetworkDemoApp({required this.collector, required this.baseUrl});

  final TugboatCollectorConfig collector;
  final String baseUrl;

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorObservers: [TugboatReplay.navigatorObserver],
    builder: (context, child) => TugboatReplay.wrapApp(
      config: TugboatReplayConfig(
        enabled: true,
        collector: collector,
        captureNetworkBytes: true,
      ),
      child: child!,
    ),
    home: _NetworkDemoScreen(baseUrl: baseUrl),
  );
}

class _NetworkDemoScreen extends StatefulWidget {
  const _NetworkDemoScreen({required this.baseUrl});

  final String baseUrl;

  @override
  State<_NetworkDemoScreen> createState() => _NetworkDemoScreenState();
}

class _NetworkDemoScreenState extends State<_NetworkDemoScreen> {
  late final Dio _dio = Dio(BaseOptions(baseUrl: widget.baseUrl));
  late final http.Client _http = TugboatHttpClient(
    http.Client(),
    routeResolver: (url) => '/http${url.path}',
  );

  @override
  void initState() {
    super.initState();
    TugboatDioInterceptor.install(
      _dio,
      routeResolver: (request) => '/dio${request.path}',
    );
    // Let the capture session start first.
    Timer(const Duration(seconds: 2), () => unawaited(_send()));
  }

  Future<void> _send() async {
    const body = {'name': 'Zoë'};
    for (final path in ['/fixed', '/chunked']) {
      await _dio.post<Object?>(path, data: body);
      await _http.post(
        Uri.parse('${widget.baseUrl}$path'),
        body: jsonEncode(body),
      );
    }
  }

  @override
  void dispose() {
    _dio.close();
    _http.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Network evidence')),
    floatingActionButton: FloatingActionButton(
      onPressed: () => unawaited(_send()),
      child: const Icon(Icons.send),
    ),
    body: ValueListenableBuilder(
      valueListenable: _received,
      builder: (context, lines, _) => ListView(
        padding: const EdgeInsets.all(16),
        children: [for (final line in lines) Text('$line\n')],
      ),
    ),
  );
}
