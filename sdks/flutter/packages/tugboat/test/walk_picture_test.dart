import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/collector_config.dart';
import 'package:tugboat/src/launch_options.dart';
import 'package:tugboat/src/replay_config.dart';
import 'package:tugboat/src/tugboat.dart';
import 'package:tugboat/src/walk_picture.dart';

const _pngSignature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

/// The calls the app made on the walk picture channel.
List<String> _recordChannel() {
  final calls = <String>[];
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(TugboatWalkPictures.channel, (call) async {
        calls.add(call.method);
        return null;
      });
  return calls;
}

TugboatCollectorConfig _collector() {
  return const TugboatCollectorConfig(
    baseUrl: 'https://prod.example',
    apiKey: 'key',
    appInfo: TugboatCollectorAppInfo(
      name: 'app',
      version: '1',
      buildNumber: '1',
      installationId: 'id',
      appId: 'com.example',
    ),
    deviceInfo: TugboatCollectorDeviceInfo(
      id: 'device',
      platform: 'android',
      screenSize: TugboatCollectorScreenSize(width: 100, height: 200),
      screenDensity: 2,
      screenDpi: 320,
      screenPixelDensity: 2,
    ),
    ipInfo: TugboatCollectorIpInfo(ip: '127.0.0.1'),
    locale: TugboatCollectorLocaleInfo(),
  );
}

Future<void> _mountApp(
  WidgetTester tester,
  TugboatLaunchOptions launch,
  Widget home,
) async {
  TugboatReplay.debugLaunchOptionsOverride = launch;
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => TugboatReplay.wrapApp(
        config: TugboatReplayConfig(collector: _collector()),
        child: child!,
      ),
      home: home,
    ),
  );
  await tester.pump();
}

void main() {
  setUp(() {
    TugboatReplay.resetForTest();
    // As on a device with the app's window focused.
    TestWidgetsFlutterBinding.ensureInitialized()
        .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
  tearDown(() {
    TugboatReplay.resetForTest();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(TugboatWalkPictures.channel, null);
  });

  test(
    'the walk pictures launch input is read on its own and is off by default',
    () {
      final on = TugboatLaunchOptions.fromMap({'walkPictures': '1'});
      expect(on.walkPictures, isTrue);
      expect(
        on.captureRequested,
        isFalse,
        reason: 'pictures change no capture settings',
      );
      expect(on.toJson()['walkPictures'], isTrue);
      final off = TugboatLaunchOptions.fromMap(const {});
      expect(off.walkPictures, isFalse);
      expect(off.toJson().containsKey('walkPictures'), isFalse);
    },
  );

  testWidgets(
    "a walk's launch asks the plugin to listen for picture requests",
    (tester) async {
      final calls = _recordChannel();
      await _mountApp(
        tester,
        const TugboatLaunchOptions(
          emitSceneInventory: true,
          walkPictures: true,
        ),
        const Text('home'),
      );
      expect(calls, ['listen']);
    },
  );

  testWidgets('without the walk pictures input nothing listens', (
    tester,
  ) async {
    final calls = _recordChannel();
    await _mountApp(
      tester,
      const TugboatLaunchOptions(emitSceneInventory: true),
      const Text('home'),
    );
    expect(calls, isEmpty);
  });

  testWidgets(
    'a host that scales its UI to a design width is pictured at the pixels it '
    'draws, not at the view ratio',
    (tester) async {
      // A 1080x2340 phone at ratio 3 whose binding lays the app out 390 wide.
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const scaled = 1080 / 390;
      final renderView = tester.binding.renderViews.single;
      final unscaled = renderView.configuration;
      final constraints = BoxConstraints.tight(const Size(1080, 2340));
      renderView.configuration = ViewConfiguration(
        physicalConstraints: constraints,
        logicalConstraints: constraints / scaled,
        devicePixelRatio: scaled,
      );
      addTearDown(() => renderView.configuration = unscaled);
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: const SizedBox.expand(
            child: ColoredBox(color: Color(0xFF00FF00)),
          ),
        ),
      );
      final picture = (await tester.runAsync(
        () => TugboatWalkPictures.take(key),
      ))!;
      expect(picture['error'], isNull);
      // At the view ratio it would be 1170x2535.
      expect([picture['width'], picture['height']], [1080, 2340]);
    },
  );

  testWidgets(
    "a picture is the app's own pixels, lossless PNG at the device pixel ratio",
    (tester) async {
      tester.view.devicePixelRatio = 3;
      addTearDown(tester.view.resetDevicePixelRatio);
      final key = GlobalKey();
      await tester.pumpWidget(
        Center(
          child: RepaintBoundary(
            key: key,
            child: const SizedBox(
              width: 40,
              height: 20,
              child: ColoredBox(color: Color(0xFF00FF00)),
            ),
          ),
        ),
      );
      final picture = (await tester.runAsync(
        () => TugboatWalkPictures.take(key),
      ))!;
      expect(picture['error'], isNull);
      expect([picture['width'], picture['height']], [120, 60]);
      final png = picture['png']! as Uint8List;
      expect(png.sublist(0, 8), _pngSignature);
    },
  );

  testWidgets(
    'a screen with a texture or platform view is refused, never pictured with a hole',
    (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: const Column(
            textDirection: TextDirection.ltr,
            children: [
              SizedBox(height: 20, child: ColoredBox(color: Color(0xFFFF0000))),
              SizedBox(width: 40, height: 20, child: Texture(textureId: 7)),
            ],
          ),
        ),
      );
      final picture = (await tester.runAsync(
        () => TugboatWalkPictures.take(key),
      ))!;
      expect(picture, {'error': 'platform_view'});
    },
  );

  testWidgets(
    'another window on top (a dialog, a system prompt) is refused, never pictured as the screen underneath',
    (tester) async {
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: const SizedBox(
            width: 40,
            height: 20,
            child: ColoredBox(color: Color(0xFF00FF00)),
          ),
        ),
      );
      // Android reports a lost window focus as inactive.
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      final picture = (await tester.runAsync(
        () => TugboatWalkPictures.take(key),
      ))!;
      expect(picture, {'error': 'other_window'});
    },
  );

  testWidgets('no mounted boundary: not_mounted, never a throw', (
    tester,
  ) async {
    final picture = (await tester.runAsync(
      () => TugboatWalkPictures.take(GlobalKey()),
    ))!;
    expect(picture, {'error': 'not_mounted'});
  });

  testWidgets('the plugin\'s take call gets the picture of the mounted app', (
    tester,
  ) async {
    _recordChannel();
    await _mountApp(
      tester,
      const TugboatLaunchOptions(emitSceneInventory: true, walkPictures: true),
      const ColoredBox(color: Color(0xFF0000FF)),
    );
    final answer = await tester.runAsync(() async {
      final completer = <Object?>[];
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            TugboatWalkPictures.channel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('take'),
            ),
            (data) => completer.add(
              const StandardMethodCodec().decodeEnvelope(data!),
            ),
          );
      return completer.single! as Map<Object?, Object?>;
    });
    expect(answer!['error'], isNull);
    expect((answer['png']! as Uint8List).sublist(0, 8), _pngSignature);
  });
}
