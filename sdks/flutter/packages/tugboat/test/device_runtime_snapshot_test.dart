import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tugboat/src/device_runtime_snapshot.dart';
import 'package:tugboat/src/device_state_capture.dart';

const _mb = 1024 * 1024;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<int?> storageFreeMb(Object? Function() freeBytes) async {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      DeviceStateCapture.channel,
      (call) async => call.method == 'getFreeStorageBytes' ? freeBytes() : null,
    );
    addTearDown(
      () =>
          messenger.setMockMethodCallHandler(DeviceStateCapture.channel, null),
    );
    return (await TugboatDeviceRuntimeSnapshot.capture()).storageFreeMb;
  }

  test(
    'storageFreeMb comes from the plugin\'s own free-storage call',
    () async {
      expect(await storageFreeMb(() => 48512 * _mb), 48512);
      expect(await storageFreeMb(() => 0), 0);
    },
  );

  test('storageFreeMb is left out when the platform cannot tell', () async {
    expect(await storageFreeMb(() => null), isNull);
    expect(await storageFreeMb(() => -1), isNull);
    expect(
      await storageFreeMb(() => throw PlatformException(code: 'x')),
      isNull,
    );
  });

  test('rounds as before: down on iOS, to the nearest on Android', () {
    const bytes = 100 * _mb + _mb * 3 ~/ 4;
    expect(tugboatStorageFreeMb(bytes, roundDown: true), 100);
    expect(tugboatStorageFreeMb(bytes, roundDown: false), 101);
  });
}
