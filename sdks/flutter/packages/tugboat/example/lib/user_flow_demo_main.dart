// Shows the opt-in user-flow events as they leave the device: `deep_link` and
// `text_field_shortened`, with the `route_change` events around them.
//
//   flutter run -t lib/user_flow_demo_main.dart
//   adb shell am start -a android.intent.action.VIEW \
//     -d 'tugboatdemo://orders/list/48213?token=secret'
//   xcrun simctl openurl booted 'tugboatdemo://orders/list/48213?token=secret'
//
// The collector is a loopback server in this process. Each event it receives
// is listed on screen and logged after `USER_FLOW_DEMO`.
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
    apiKey: 'user-flow-demo',
  );
  runApp(_UserFlowDemoApp(collector: collector));
}

Future<void> _serve(HttpRequest request) async {
  final bytes = await request.expand((chunk) => chunk).toList();
  Object reply = const <String, Object?>{};
  if (request.uri.path == '/v1/sessions') {
    reply = {'sessionId': (jsonDecode(utf8.decode(bytes)) as Map)['sessionId']};
  } else if (request.uri.path == '/v1/events/batch') {
    final batch = jsonDecode(utf8.decode(bytes)) as Map<String, Object?>;
    (batch['events']! as List).cast<Map<String, Object?>>().forEach(_report);
  }
  request.response
    ..statusCode = HttpStatus.accepted
    ..write(jsonEncode(reply));
  await request.response.close();
}

void _report(Map<String, Object?> event) {
  final shown = switch (event['eventType']) {
    'deep_link' || 'text_field_shortened' => {
      for (final key in ['atMs', 'eventType', 'payload', 'targetAnchor'])
        key: ?event[key],
    },
    'route_change' => {
      for (final key in ['atMs', 'eventType', 'navigation', 'routeType'])
        key: ?event[key],
    },
    _ => null,
  };
  if (shown == null) return;
  final line = jsonEncode(shown);
  _received.value = [line, ..._received.value];
  debugPrint('USER_FLOW_DEMO $line');
}

class _UserFlowDemoApp extends StatelessWidget {
  const _UserFlowDemoApp({required this.collector});

  final TugboatCollectorConfig collector;

  @override
  Widget build(BuildContext context) => MaterialApp(
    navigatorObservers: [TugboatReplay.navigatorObserver],
    builder: (context, child) => TugboatReplay.wrapApp(
      config: TugboatReplayConfig(
        enabled: true,
        collector: collector,
        captureDeepLinks: true,
        captureTextShortening: true,
      ),
      child: child!,
    ),
    onGenerateRoute: (settings) => MaterialPageRoute<void>(
      settings: RouteSettings(
        name: settings.name == '/' ? '/home' : '/opened-by-link',
      ),
      builder: (_) => const _UserFlowDemoScreen(),
    ),
  );
}

class _UserFlowDemoScreen extends StatefulWidget {
  const _UserFlowDemoScreen();

  @override
  State<_UserFlowDemoScreen> createState() => _UserFlowDemoScreenState();
}

class _UserFlowDemoScreenState extends State<_UserFlowDemoScreen> {
  final _search = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _search.dispose();
    _password.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(ModalRoute.of(context)?.settings.name ?? 'User flow'),
    ),
    body: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          TextField(
            controller: _search,
            decoration: const InputDecoration(labelText: 'Search'),
          ),
          TextField(
            controller: _password,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Password'),
          ),
          Wrap(
            spacing: 8,
            children: [
              TextButton(
                onPressed: _search.clear,
                child: const Text('Clear search'),
              ),
              TextButton(
                onPressed: () =>
                    _search.text = _search.text.characters.take(3).toString(),
                child: const Text('Keep three'),
              ),
              TextButton(
                onPressed: _password.clear,
                child: const Text('Clear password'),
              ),
            ],
          ),
          Expanded(
            child: ValueListenableBuilder(
              valueListenable: _received,
              builder: (context, lines, _) => ListView(
                children: [for (final line in lines) Text('$line\n')],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
