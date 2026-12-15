import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'replay_config.dart';

/// Device Farm launch inputs for Tugboat capture.
///
/// The SDK reads these at runtime from the host platform so host apps need
/// no native code of their own:
///
/// * Android: `Intent` extras `tugboat_emit_scene_inventory`,
///   `tugboat_accept_action_context`, `tugboat_collector_base_url`,
///   `tugboat_automation_run_id`, `tugboat_walk_pictures`
///   (e.g. `adb shell am start ... -e tugboat_emit_scene_inventory 1`).
/// * iOS: process environment `TUGBOAT_EMIT_SCENE_INVENTORY`,
///   `TUGBOAT_ACCEPT_ACTION_CONTEXT`, `TUGBOAT_COLLECTOR_BASE_URL`,
///   `TUGBOAT_AUTOMATION_RUN_ID`
///   (set by the XCUITest/Device Farm runner), or launch arguments
///   `--tugboat-emit-scene-inventory[=value]`,
///   `--tugboat-accept-action-context[=value]`,
///   `--tugboat-collector-base-url=<url>`,
///   `--tugboat-automation-run-id=<id>`
///   (e.g. agent-device `--launch-args`; a bare flag means true).
///   The environment wins when both are present.
///
/// Values `1`, `true`, and `yes` (case-insensitive) enable a capability.
/// Everything else — including absent — means off. The collector URL is
/// accepted for a local `http` host or any `https` host; see
/// [TugboatLaunchParsers.parseAutomationCollectorUrl]. Release builds always
/// use the configured collector; the override never replaces it.
///
/// The automation run id is non-secret correlation metadata only. It is
/// echoed in the `TUGBOAT_LAUNCH` log line and, in a debug or profile build
/// whose config names no `explorationRunId`, becomes the session's
/// `explorationRunId`, so every collector event of the run carries it. It
/// MUST NOT carry Firebase custom tokens, credentials, or anything that
/// determines entitlements or authentication. The SDK is not coupled to
/// Firebase or RevenueCat.
class TugboatLaunchOptions {
  const TugboatLaunchOptions({
    this.emitSceneInventory = false,
    this.acceptActionContext = false,
    this.collectorBaseUrl,
    this.automationRunId,
    this.walkPictures = false,
  });

  static const MethodChannel channel = MethodChannel('tugboat/launch');

  static const String keyEmitSceneInventory = 'emitSceneInventory';
  static const String keyAcceptActionContext = 'acceptActionContext';
  static const String keyCollectorBaseUrl = 'collectorBaseUrl';
  static const String keyAutomationRunId = 'automationRunId';
  static const String keyWalkPictures = 'walkPictures';

  final bool emitSceneInventory;
  final bool acceptActionContext;

  /// Raw (unvalidated) collector URL from the launch environment, if any.
  ///
  /// Validate with [TugboatLaunchParsers.parseAutomationCollectorUrl] before
  /// use.
  final String? collectorBaseUrl;

  /// Non-secret automation run correlation id from the launch environment,
  /// if any. Blank values decode to null.
  ///
  /// This is correlation metadata only: it is echoed in `toJson` (and hence
  /// the `TUGBOAT_LAUNCH` debug line) so automation logs can be tied to one
  /// run, and outside release builds it names the session's
  /// `explorationRunId` when the config names none
  /// ([TugboatDeviceFarmConfig.withLaunchOptions]). It MUST NOT carry
  /// Firebase custom tokens, credentials, or determine
  /// entitlements/authentication.
  final String? automationRunId;

  /// A walk asks for pictures of the app's own screen ([TugboatWalkPictures]):
  /// Android only, never in a release build (launch inputs are not read there).
  /// Separate from capture: it changes no masking, cadence, or sink.
  final bool walkPictures;

  bool get captureRequested => emitSceneInventory || acceptActionContext;

  /// Reads launch inputs from the host platform. Never throws: a missing
  /// plugin, platform error, or unexpected payload yields defaults (off).
  ///
  /// Pass [channel] in tests to avoid touching the real binary messenger.
  static Future<TugboatLaunchOptions> fromPlatform({
    MethodChannel? channel,
  }) async {
    try {
      final values = await (channel ?? TugboatLaunchOptions.channel)
          .invokeMapMethod<String, Object?>('getLaunchOptions');
      return TugboatLaunchOptions.fromMap(values ?? const {});
    } on MissingPluginException {
      return const TugboatLaunchOptions();
    } on PlatformException {
      return const TugboatLaunchOptions();
    }
  }

  factory TugboatLaunchOptions.fromMap(Map<String, Object?> values) {
    final rawBaseUrl = values[keyCollectorBaseUrl] as String?;
    final rawRunId = values[keyAutomationRunId] as String?;
    return TugboatLaunchOptions(
      emitSceneInventory: TugboatLaunchParsers.parseBool(
        values[keyEmitSceneInventory],
      ),
      acceptActionContext: TugboatLaunchParsers.parseBool(
        values[keyAcceptActionContext],
      ),
      collectorBaseUrl: rawBaseUrl?.trim().isEmpty == true
          ? null
          : rawBaseUrl?.trim(),
      automationRunId: rawRunId?.trim().isEmpty == true
          ? null
          : rawRunId?.trim(),
      walkPictures: TugboatLaunchParsers.parseBool(values[keyWalkPictures]),
    );
  }

  Map<String, Object?> toJson() => {
    'captureRequested': captureRequested,
    'emitSceneInventory': emitSceneInventory,
    'acceptActionContext': acceptActionContext,
    if (automationRunId != null) 'automationRunId': automationRunId,
    if (walkPictures) 'walkPictures': true,
  };
}

/// Pure parsers for launch inputs. Single source of truth so Android,
/// iOS, and Dart never drift (natives pass raw strings through).
abstract final class TugboatLaunchParsers {
  TugboatLaunchParsers._();

  static const localHosts = {'127.0.0.1', 'localhost', '10.0.2.2'};

  static bool parseBool(Object? value) {
    if (value is bool) return value;
    final normalized = value?.toString().trim().toLowerCase();
    return normalized == '1' || normalized == 'true' || normalized == 'yes';
  }

  /// Returns [value] only when it is a local `http` collector endpoint.
  ///
  /// Rejects `https`, user-info, queries, fragments, and non-root paths so a
  /// farmed launch can never redirect evidence to an arbitrary host.
  static String? parseLocalCollectorUrl(String? value) {
    final normalized = value?.trim();
    if (normalized == null || normalized.isEmpty) return null;
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        uri.scheme != 'http' ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return null;
    }
    return localHosts.contains(uri.host.toLowerCase()) ? normalized : null;
  }

  /// Returns [value] when an automation (non-release) build may send to it:
  /// a local `http` collector ([parseLocalCollectorUrl]) or an `https`
  /// collector on any host, such as a tunnel to a walk's local collector on a
  /// cloud device that has no `adb reverse`.
  ///
  /// Rejects malformed URLs, plain `http` to a non-local host, user-info,
  /// queries, fragments, and non-root paths. Callers apply it only outside
  /// release builds ([resolveTugboatCollectorBaseUrl]).
  static String? parseAutomationCollectorUrl(String? value) {
    final local = parseLocalCollectorUrl(value);
    if (local != null) return local;
    final normalized = value?.trim();
    if (normalized == null || normalized.isEmpty) return null;
    final uri = Uri.tryParse(normalized);
    if (uri == null ||
        uri.scheme != 'https' ||
        !_httpsHost.hasMatch(uri.host) ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        (uri.path.isNotEmpty && uri.path != '/')) {
      return null;
    }
    return normalized;
  }

  /// A DNS name or IPv4 address, or an IPv6 literal (which `Uri.host` gives
  /// without brackets): no space or escaped character.
  static final _httpsHost = RegExp(
    r'^(?:[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*|[0-9A-Fa-f:.]*:[0-9A-Fa-f:.]*)$',
  );

  /// The collector's limit on an event's `explorationRunId`; a longer one
  /// would make it reject the whole batch.
  static const maxExplorationRunIdLength = 256;

  /// Returns [value] when it can name a session's `explorationRunId`: not
  /// blank and at most [maxExplorationRunIdLength] characters. A longer id is
  /// dropped, not cut, so it never names the wrong run.
  static String? parseExplorationRunId(String? value) {
    final normalized = value?.trim();
    if (normalized == null ||
        normalized.isEmpty ||
        normalized.length > maxExplorationRunIdLength) {
      return null;
    }
    return normalized;
  }
}

/// Resolves the effective collector base URL for one app launch.
///
/// Precedence: validated runtime (Device Farm) URL > validated build-time
/// (`--dart-define`) URL > [localFallbackBaseUrl] (e.g. `.env → local`
/// mapping, already validated or null) > [configuredBaseUrl], the app's own
/// collector URL. Runtime and build-time URLs are validated with
/// [TugboatLaunchParsers.parseAutomationCollectorUrl]: a local `http` host or
/// any `https` host; anything else is ignored. Release builds always return
/// [configuredBaseUrl]: nothing replaces the app's URL there, and the SDK has
/// no URL of its own.
String resolveTugboatCollectorBaseUrl({
  required bool isRelease,
  required String configuredBaseUrl,
  String? runtimeBaseUrl,
  String? buildBaseUrl,
  String? localFallbackBaseUrl,
}) {
  if (isRelease) return configuredBaseUrl;
  return TugboatLaunchParsers.parseAutomationCollectorUrl(runtimeBaseUrl) ??
      TugboatLaunchParsers.parseAutomationCollectorUrl(buildBaseUrl) ??
      localFallbackBaseUrl ??
      configuredBaseUrl;
}

/// Device Farm merge for [TugboatReplayConfig]. Additive only: enabling a
/// launch capability never changes masking, limits, transport, or lifecycle
/// behavior beyond what the matching config field already does.
extension TugboatDeviceFarmConfig on TugboatReplayConfig {
  /// Returns `this` merged with [launchOptions] (read from the platform when
  /// omitted).
  ///
  /// * `enabled` becomes true when any launch capability is requested.
  /// * `emitSceneInventory` / `acceptActionContext` are OR-ed in.
  /// * `collector.baseUrl` is replaced only by a validated URL (a local
  ///   `http` host or any `https` host) in non-release builds; release builds
  ///   keep the configured endpoint.
  /// * In non-release builds, the launch's `automationRunId` becomes
  ///   `explorationRunId` when the config names none, so every collector
  ///   event carries it. Release builds ignore it.
  /// * Emits one `TUGBOAT_LAUNCH` debug line when launch capture is
  ///   requested so Device Farm log scraping can confirm the merge without
  ///   leaking tokens or URLs. Pass `logLaunch: false` to silence it.
  Future<TugboatReplayConfig> withDeviceFarmOverrides({
    TugboatLaunchOptions? launchOptions,
    bool? isRelease,
    String? buildCollectorBaseUrl,
    String? defaultLocalBaseUrl,
    bool logLaunch = true,
  }) async {
    final launch = launchOptions ?? await TugboatLaunchOptions.fromPlatform();
    final config = withLaunchOptions(
      launch,
      isRelease: isRelease,
      buildCollectorBaseUrl: buildCollectorBaseUrl,
      defaultLocalBaseUrl: defaultLocalBaseUrl,
    );
    if (logLaunch && launch.captureRequested) {
      // No launch token, API key, or URL is included here.
      debugPrint('TUGBOAT_LAUNCH ${launch.toJson()}');
    }
    return config;
  }

  /// [withDeviceFarmOverrides] for launch options already read: the same
  /// merge, synchronous and without the log line.
  TugboatReplayConfig withLaunchOptions(
    TugboatLaunchOptions launch, {
    bool? isRelease,
    String? buildCollectorBaseUrl,
    String? defaultLocalBaseUrl,
  }) {
    final release = isRelease ?? kReleaseMode;
    var config = this;
    if (launch.captureRequested) {
      config = config.copyWith(
        enabled: true,
        emitSceneInventory: emitSceneInventory || launch.emitSceneInventory,
        acceptActionContext: acceptActionContext || launch.acceptActionContext,
      );
    }
    final runId = release
        ? null
        : TugboatLaunchParsers.parseExplorationRunId(launch.automationRunId);
    if (runId != null && config.explorationRunId == null) {
      config = config.copyWith(explorationRunId: runId);
    }
    final currentCollector = config.collector;
    if (currentCollector != null) {
      final baseUrl = resolveTugboatCollectorBaseUrl(
        isRelease: release,
        configuredBaseUrl: currentCollector.baseUrl,
        runtimeBaseUrl: launch.collectorBaseUrl,
        buildBaseUrl: buildCollectorBaseUrl,
        localFallbackBaseUrl: defaultLocalBaseUrl,
      );
      if (baseUrl != currentCollector.baseUrl) {
        config = config.copyWith(
          collector: currentCollector.withBaseUrl(baseUrl),
        );
      }
    }
    return config;
  }
}
