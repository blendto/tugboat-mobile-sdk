import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/app_start.dart';
import 'package:tugboat/src/deep_link_capture.dart';
import 'package:tugboat/tugboat.dart';

import 'helpers/widget_capture_wait.dart';

const _config = TugboatReplayConfig(
  enabled: true,
  captureDeepLinks: true,
  screenshotMaskLevel: TugboatScreenshotMaskLevel.explicitOnly,
  settleDelay: Duration.zero,
  interactionClaimWindow: Duration.zero,
  enableGlobalPointerCapture: false,
  capturePixelRatio: 1.0,
);

Map<String, Object?>? _data(String link) =>
    tugboatDeepLinkData(Uri.parse(link), TugboatLinkArrival.running);

/// Sends [link] the way the platform does.
Future<void> _push(WidgetTester tester, String link) async {
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    'flutter/navigation',
    const JSONMethodCodec().encodeMethodCall(
      MethodCall('pushRouteInformation', {'location': link, 'state': null}),
    ),
    (_) {},
  );
  await tester.pumpAndSettle();
  if (TugboatReplay.controller != null) await waitForTugboatCaptureWork(tester);
}

Future<void> _pumpApp(
  WidgetTester tester, {
  TugboatReplayConfig config = _config,
}) async {
  TugboatReplay.debugConfigureControllerForTest = (controller) {
    controller.debugExecuteCapture =
        ({required trigger, required force}) async =>
            controller.debugSeedFrame(trigger: trigger);
  };
  await tester.pumpWidget(
    MaterialApp(
      navigatorObservers: [TugboatReplay.navigatorObserver],
      builder: (context, child) =>
          TugboatReplay.wrapApp(config: config, child: child!),
      onGenerateRoute: (settings) => MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => Scaffold(body: Text('at ${settings.name}')),
      ),
    ),
  );
  await waitForTugboatCaptureWork(tester);
}

List<TugboatEvent> _events() => TugboatReplay.controller!.session!.events;

List<TugboatEvent> _links() =>
    _events().where((event) => event.type == 'deep_link').toList();

void main() {
  group('link data', () {
    test('keeps scheme, host and path; drops the rest', () {
      expect(
        _data('https://user:pw@shop.example.com:8443/orders/list?t=s3cret#top'),
        {
          'arrival': 'running',
          'scheme': 'https',
          'host': 'shop.example.com',
          'path': '/orders/list',
        },
      );
      expect(_data('/settings?token=abc'), {
        'arrival': 'running',
        'path': '/settings',
      });
    });

    test('masks segments that look like ids', () {
      const id = tugboatLinkIdPlaceholder;
      final cases = {
        '/orders/48213': '/orders/$id',
        '/o/3f2504e0-4f89-11d3-9a0c-0305e82c3301/items': '/o/$id/items',
        '/reset/kJhGfDsAqW': '/reset/$id',
        '/promo/KJHGFD': '/promo/$id',
        '/objects/deadbeef': '/objects/$id',
        '/invite/jane@example.com': '/invite/$id',
        '/invite/jane%40example.com': '/invite/$id',
        '/a%2Fb/c': '/$id/c',
        '/pay;token=abc/now': '/$id/now',
        '/u/زهرة': '/u/$id',
        '/api/v2/orderDetails': '/api/v2/orderDetails',
        '/gift-cards/how_it_works/Index.html':
            '/gift-cards/how_it_works/Index.html',
        '/${'a' * 41}': '/$id',
      };
      for (final MapEntry(:key, :value) in cases.entries) {
        expect(_data('https://x.example$key')!['path'], value, reason: key);
      }
    });

    test('masks an id in the host of a custom scheme only', () {
      expect(_data('shop://product/42'), {
        'arrival': 'running',
        'scheme': 'shop',
        'host': 'product',
        'path': '/:id',
      });
      expect(_data('shop://48213/edit')!['host'], ':id');
      expect(_data('https://eu1.example.com/')!['host'], 'eu1.example.com');
      expect(_data('shop:reset?token=abc'), {
        'arrival': 'running',
        'scheme': 'shop',
        'path': 'reset',
      });
    });

    test('bounds the path and ignores an empty link', () {
      expect(
        _data('/${List.filled(20, 'a').join('/')}')!['path'],
        endsWith('/…'),
      );
      expect(_data('?token=abc'), isNull);
      expect(_data('/')!['path'], '/');
    });
  });

  testWidgets('a pushed link is recorded before its route_change', (
    tester,
  ) async {
    addTearDown(TugboatReplay.resetForTest);
    TugboatColdStartTracker.debugFirstFrameRasterized = true;
    await _pumpApp(tester);

    await _push(tester, 'https://shop.example.com/orders/991?token=s3cret');

    // The app still handled it.
    expect(find.textContaining('/orders/991'), findsOneWidget);
    final link = _links().single;
    expect(link.stream, TugboatEventStream.evidence);
    expect(link.data, {
      'arrival': 'running',
      'scheme': 'https',
      'host': 'shop.example.com',
      'path': '/orders/:id',
    });
    final events = _events();
    final route = events.lastWhere((event) => event.type == 'route_change');
    expect(route.data['navigation'], 'route_push');
    expect(events.indexOf(link), lessThan(events.indexOf(route)));
  });

  testWidgets('the initial route is recorded once, before the first route', (
    tester,
  ) async {
    addTearDown(TugboatReplay.resetForTest);
    TugboatLaunchLinks.debugInitialRoute = 'shop://product/42?ref=mail';
    await _pumpApp(tester);

    expect(_links().single.data, {
      'arrival': 'launch',
      'scheme': 'shop',
      'host': 'product',
      'path': '/:id',
    });
    expect(_events().map((event) => event.type).take(3), [
      'session_start',
      'deep_link',
      'route_change',
    ]);

    TugboatReplay.controller!.clear();
    expect(_links(), isEmpty);
  });

  testWidgets('a link pushed with the first frame launched the app', (
    tester,
  ) async {
    addTearDown(TugboatReplay.resetForTest);
    TugboatColdStartTracker.debugFirstFrameRasterized = false;
    TugboatColdStartTracker.instance.arm();
    // Before capture starts, as on iOS.
    await _push(tester, 'shop://cart');
    await _pumpApp(tester);
    expect(_links().single.data, {
      'arrival': 'launch',
      'scheme': 'shop',
      'host': 'cart',
    });
  });

  testWidgets('nothing is recorded for a plain launch or unless enabled', (
    tester,
  ) async {
    addTearDown(TugboatReplay.resetForTest);
    await _pumpApp(tester);
    expect(_links(), isEmpty);

    TugboatReplay.resetForTest();
    TugboatLaunchLinks.debugInitialRoute = '/orders';
    await tester.pumpWidget(const SizedBox());
    await _pumpApp(tester, config: _config.copyWith(captureDeepLinks: false));
    await _push(tester, 'https://shop.example.com/orders');
    expect(_links(), isEmpty);
  });
}
