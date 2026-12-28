import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';

import 'device_runtime_snapshot.dart';

/// Reports the device's connection type, now and on every platform update.
///
/// Uses the same source and mapping as `session_start`'s `device.networkType`.
/// Updates can repeat a type; the receiver compares.
class ConnectivityCapture {
  ConnectivityCapture({required this.onNetworkType});

  final void Function(String type) onNetworkType;

  StreamSubscription<List<ConnectivityResult>>? _subscription;
  bool _disposed = false;

  Future<void> install() async {
    try {
      final connectivity = Connectivity();
      // Checked first on purpose: without the plugin (a widget test, say) this
      // throws here, where listening would report a FlutterError to the host.
      final current = await connectivity.checkConnectivity();
      if (_disposed) return;
      _report(current);
      _subscription = connectivity.onConnectivityChanged.listen(
        _report,
        onError: (Object _) {},
      );
    } on Object {
      // No plugin on this host: the type is unknown, as at session start.
    }
  }

  void dispose() {
    _disposed = true;
    unawaited(_subscription?.cancel());
    _subscription = null;
  }

  void _report(List<ConnectivityResult> results) {
    if (_disposed) return;
    try {
      onNetworkType(tugboatNetworkTypeOf(results));
    } catch (error, stackTrace) {
      debugPrint('[tugboat] connectivity capture failed: $error\n$stackTrace');
    }
  }
}
