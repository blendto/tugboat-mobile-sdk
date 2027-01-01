import 'dart:async';

import 'package:battery_plus/battery_plus.dart';
import 'package:flutter/services.dart';

import 'app_start.dart';

/// Why a device-state event was recorded.
enum TugboatDeviceStateTrigger {
  sessionStart('session_start'),
  changed('changed'),
  interval('interval'),
  appBackgrounded('app_backgrounded'),
  appForegrounded('app_foregrounded');

  const TugboatDeviceStateTrigger(this.wireName);

  final String wireName;
}

/// One scale for both platforms' thermal levels. Android's are the
/// `PowerManager.THERMAL_STATUS_*` names, iOS's the `ProcessInfo.ThermalState`
/// cases; `critical` is on both.
const Map<String, String> _thermalLevels = {
  'none': 'nominal',
  'light': 'fair',
  'moderate': 'fair',
  'severe': 'serious',
  'critical': 'critical',
  'emergency': 'critical',
  'shutdown': 'critical',
  'nominal': 'nominal',
  'fair': 'fair',
  'serious': 'serious',
};

/// Reads the device's thermal state, low-power mode, battery and free storage.
///
/// Thermal state and low-power mode are recorded at session start and on each
/// change; battery and storage are sampled when asked. Raw readings only: what
/// they mean is decided downstream. A reading the platform cannot give records
/// nothing, and nothing here throws into the host app.
class DeviceStateCapture {
  DeviceStateCapture({
    required this.thermalState,
    required this.lowPowerMode,
    required this.battery,
    required this.storage,
    required this.nowMs,
    required this.emit,
  });

  /// The plugin's channel for process and device facts.
  static const MethodChannel channel = TugboatColdStartTracker.channel;

  /// The capture that owns [channel]'s handler and the native listeners.
  static DeviceStateCapture? _watching;

  final bool thermalState;
  final bool lowPowerMode;
  final bool battery;
  final bool storage;
  final int Function() nowMs;

  /// `atMs` is when the reading was asked for, or when a change arrived.
  final void Function(String type, Map<String, Object?> data, int atMs) emit;

  /// Drops readings that finish after their session ended.
  int _session = 0;
  bool _running = false;
  String? _platformLevel;
  bool? _lowPower;

  /// Starts a session, replacing the one before.
  void start() {
    _session++;
    _running = true;
    _platformLevel = null;
    _lowPower = null;
    if (thermalState || lowPowerMode) {
      _watching = this;
      _setHandler(_onPlatformCall);
      unawaited(_readState('startDeviceState'));
    }
    unawaited(_sampleBattery(TugboatDeviceStateTrigger.sessionStart));
  }

  void stop() {
    _session++;
    _running = false;
    if (!identical(_watching, this)) return;
    _watching = null;
    _setHandler(null);
    unawaited(_invoke<void>('stopDeviceState'));
  }

  void appBackgrounded() {
    if (!_running) return;
    unawaited(_sampleBattery(TugboatDeviceStateTrigger.appBackgrounded));
    unawaited(_sampleStorage(TugboatDeviceStateTrigger.appBackgrounded));
  }

  void appForegrounded() {
    if (!_running) return;
    // A suspended app may have missed a change.
    if (thermalState || lowPowerMode) unawaited(_readState('getDeviceState'));
    unawaited(_sampleBattery(TugboatDeviceStateTrigger.appForegrounded));
    unawaited(_sampleStorage(TugboatDeviceStateTrigger.appForegrounded));
  }

  void intervalElapsed() {
    if (_running) unawaited(_sampleBattery(TugboatDeviceStateTrigger.interval));
  }

  Future<void> _onPlatformCall(MethodCall call) async {
    if (call.method == 'deviceStateChanged' && call.arguments is Map) {
      _applyState(call.arguments as Map, nowMs());
    }
  }

  Future<void> _readState(String method) async {
    final session = _session;
    final atMs = nowMs();
    final state = await _invoke<Map<Object?, Object?>>(method, {
      'thermalState': thermalState,
      'lowPowerMode': lowPowerMode,
    });
    if (state != null && session == _session) _applyState(state, atMs);
  }

  /// Records what differs from the session's last known state. The first
  /// known value is the session's starting one.
  void _applyState(Map<Object?, Object?> state, int atMs) {
    final platformLevel = state['thermalState'];
    if (thermalState &&
        platformLevel is String &&
        platformLevel != _platformLevel) {
      final trigger = _changeTrigger(_platformLevel);
      _platformLevel = platformLevel;
      emit('thermal_state', {
        'trigger': trigger,
        'level': _thermalLevels[platformLevel] ?? 'unknown',
        'platformLevel': platformLevel,
      }, atMs);
    }
    final lowPower = state['lowPowerMode'];
    if (lowPowerMode && lowPower is bool && lowPower != _lowPower) {
      final trigger = _changeTrigger(_lowPower);
      _lowPower = lowPower;
      emit('low_power_mode', {'trigger': trigger, 'enabled': lowPower}, atMs);
    }
  }

  static String _changeTrigger(Object? previous) =>
      (previous == null
              ? TugboatDeviceStateTrigger.sessionStart
              : TugboatDeviceStateTrigger.changed)
          .wireName;

  Future<void> _sampleBattery(TugboatDeviceStateTrigger trigger) async {
    if (!battery) return;
    final session = _session;
    final atMs = nowMs();
    final source = Battery();
    final (level, state) = await (
      _orNull(() => source.batteryLevel),
      _orNull(() => source.batteryState),
    ).wait;
    if (session != _session) return;
    final percent = level != null && level >= 0 && level <= 100 ? level : null;
    final charging = switch (state) {
      BatteryState.charging => 'charging',
      BatteryState.discharging => 'discharging',
      BatteryState.full => 'full',
      BatteryState.connectedNotCharging => 'connected_not_charging',
      BatteryState.unknown || null => null,
    };
    if (percent == null && charging == null) return;
    emit('battery_sample', {
      'trigger': trigger.wireName,
      'batteryPercent': ?percent,
      'chargingState': ?charging,
    }, atMs);
  }

  Future<void> _sampleStorage(TugboatDeviceStateTrigger trigger) async {
    if (!storage) return;
    final session = _session;
    final atMs = nowMs();
    final freeBytes = await readFreeStorageBytes();
    if (session != _session || freeBytes == null) return;
    emit('storage_sample', {
      'trigger': trigger.wireName,
      'freeBytes': freeBytes,
    }, atMs);
  }

  /// Free bytes on the device's storage volume; null when unknown.
  static Future<int?> readFreeStorageBytes() async {
    final bytes = await _invoke<int>('getFreeStorageBytes');
    return bytes == null || bytes < 0 ? null : bytes;
  }

  static Future<T?> _invoke<T>(String method, [Object? arguments]) =>
      _orNull(() => channel.invokeMethod<T>(method, arguments));

  static Future<T?> _orNull<T>(Future<T?> Function() read) async {
    try {
      return await read();
    } on Object {
      return null;
    }
  }

  static void _setHandler(Future<void> Function(MethodCall call)? handler) {
    try {
      channel.setMethodCallHandler(handler);
    } on Object {
      // No binding on this host, so no platform to listen to.
    }
  }
}
