import 'package:flutter/material.dart';
import 'package:tugboat/tugboat.dart';

import 'e2e.dart';
import 'error_demo.dart';
import 'profiling.dart';
import 'screens/home_screen.dart';

/// HTTP collector config for production ingestion. See
/// `docs/integration/collector.md` for setup. Keep API keys out of source
/// control — mobile tokens are client-visible.
const TugboatCollectorConfig? _productionCollector = null;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (profilingEnabled) CaptureProfiler.instance.start();
  // Set only by the scripted end-to-end run (see lib/e2e.dart).
  final e2eCollector = await loadE2eCollector();
  if (errorDemoEnabled) installErrorDemoHandlers();
  runApp(
    ReplayDemoApp(
      collector:
          e2eCollector ??
          (errorDemoEnabled ? await errorDemoCollector() : null),
      captureMemorySamples: e2eCollector != null,
    ),
  );
}

class ReplayDemoApp extends StatelessWidget {
  const ReplayDemoApp({
    this.collector,
    this.captureMemorySamples = false,
    this.memorySampleInterval = const Duration(seconds: 30),
    super.key,
  });

  /// Overrides the (unset) production collector. Null keeps the default.
  final TugboatCollectorConfig? collector;
  final bool captureMemorySamples;
  final Duration memorySampleInterval;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Tugboat Replay Demo',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      navigatorObservers: [TugboatReplay.navigatorObserver],
      builder: (context, child) => TugboatReplay.wrapApp(
        config: TugboatReplayConfig(
          appInfo: const TugboatCollectorAppInfo(
            name: 'Tugboat Replay Demo',
            version: '1.0.0',
            buildNumber: '1',
            installationId: 'demo-installation',
            appId: 'com.example.tugboat.demo',
          ),
          // Standalone HTTP collector for production ingestion.
          collector: collector ?? _productionCollector,
          // Backend comparison runs: see integration_test/README.md.
          enabled: profilingEnabled || collector != null,
          screenshotCaptureBackend: profileBackend,
          emitCaptureDiagnostics: profilingEnabled,
          captureMemorySamples: captureMemorySamples,
          memorySampleInterval: memorySampleInterval,
          sinkFactories: [
            if (profilingEnabled) CaptureProfiler.instance,
            if (errorDemoEnabled) const ErrorDemoLogSink(),
          ],
          // Off unless TUGBOAT_ERROR_DEMO: the collector does not accept
          // `error` yet.
          errorTracking: errorDemoEnabled
              ? const TugboatErrorTracking(autocapture: true)
              : null,
        ),
        child: child!,
      ),
      home: const HomeScreen(),
    );
  }
}
