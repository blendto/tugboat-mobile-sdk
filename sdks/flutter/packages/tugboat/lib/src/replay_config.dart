import 'collector_config.dart';
import 'error_tracking.dart';
import 'interaction_transaction.dart' show tugboatDefaultReconciliationWindow;
import 'screenshot_capture_backend.dart';
import 'screenshot_mask_level.dart';
import 'sinks/capture_sink.dart' show TugboatCaptureSinkFactory;
import 'viewport_semantic_mode.dart';

export 'viewport_semantic_mode.dart' show TugboatViewportSemanticMode;

/// Resolved viewport-semantics capabilities for the controller.
class TugboatViewportSemanticPolicy {
  const TugboatViewportSemanticPolicy({
    required this.engineEnabled,
    required this.emitEvents,
    required this.debugLogs,
    required this.holdPersistentSemanticsHandle,
  });

  static const off = TugboatViewportSemanticPolicy(
    engineEnabled: false,
    emitEvents: false,
    debugLogs: false,
    holdPersistentSemanticsHandle: false,
  );

  final bool engineEnabled;
  final bool emitEvents;
  final bool debugLogs;
  final bool holdPersistentSemanticsHandle;
}

TugboatViewportSemanticPolicy resolveViewportSemanticPolicy({
  required TugboatViewportSemanticMode mode,
  bool emitEvents = false,
}) {
  if (mode == TugboatViewportSemanticMode.off) {
    return TugboatViewportSemanticPolicy.off;
  }
  final verboseMode =
      mode == TugboatViewportSemanticMode.full ||
      mode == TugboatViewportSemanticMode.fullWithDebugLogs;
  final shouldEmitEvents = emitEvents && verboseMode;
  final debugLogs =
      emitEvents && mode == TugboatViewportSemanticMode.fullWithDebugLogs;

  return TugboatViewportSemanticPolicy(
    engineEnabled: true,
    emitEvents: shouldEmitEvents,
    debugLogs: debugLogs,
    holdPersistentSemanticsHandle: shouldEmitEvents,
  );
}

/// Time budget for screenshot processing within a rolling window.
class TugboatScreenshotBudgetConfig {
  const TugboatScreenshotBudgetConfig({
    this.window = const Duration(seconds: 5),
    // 60ms / 5s: engage eligible-capture skipping sooner under load now that
    // post-capture state-signature short circuit no longer filters work.
    this.budgetMicros = 60 * 1000,
    this.skipEligibleWhenDegraded = true,
  });

  final Duration window;
  final int budgetMicros;
  final bool skipEligibleWhenDegraded;

  static const defaults = TugboatScreenshotBudgetConfig();
}

/// Capture session configuration.
class TugboatReplayConfig {
  const TugboatReplayConfig({
    this.enabled = false,
    this.settleDelay = const Duration(seconds: 1),
    this.scrollEndCaptureDelay = Duration.zero,
    this.interactionClaimWindow = tugboatDefaultReconciliationWindow,
    this.maxFrames = 500,
    this.maxEvents = 5000,
    this.scrollCaptureInterval = const Duration(seconds: 2),
    this.captureScrollSamples = false,
    this.captureScrollScreenshots = false,
    this.capturePixelRatio = 0.75,
    this.captureMaxWidth,
    this.captureMaxHeight,
    this.degradedCaptureScale = 0.80,
    this.enableGlobalPointerCapture = true,
    this.emitSceneInventory = false,
    this.resampleSettledInventory = true,
    this.emitViewportSemanticMap = false,
    this.emitCaptureDiagnostics = false,
    this.acceptActionContext = false,
    this.captureFocusChanges = false,
    this.captureSystemInput = false,
    this.capturePressDuration = false,
    this.captureResultFrames = false,
    this.captureOrientationChanges = true,
    this.captureMemorySamples = false,
    this.memorySampleInterval = const Duration(seconds: 30),
    this.captureFrameTiming = true,
    this.captureAppStart = true,
    this.captureAppExits = true,
    this.captureAppVersionChanges = true,
    this.captureNetworkBytes = false,
    this.captureUnfinishedRequests = true,
    this.captureConnectivityChanges = true,
    this.captureDeepLinks = false,
    this.captureTextShortening = false,
    this.captureThermalState = true,
    this.captureLowPowerMode = true,
    this.captureBatterySamples = true,
    this.captureStorageSamples = true,
    this.explorationRunId,
    this.userId,
    this.appInfo,
    this.collector,
    this.screenshotMaskLevel,
    this.widgetNames = const {},
    this.viewportSemanticMode = TugboatViewportSemanticMode.tapResolutionOnly,
    this.viewportSemanticMapMaxNodes = 120,
    this.viewportSemanticMapMaxBytes = 48000,
    this.sinkFactories = const [],
    this.screenshotBudget = TugboatScreenshotBudgetConfig.defaults,
    this.screenshotCaptureBackend =
        TugboatScreenshotCaptureBackend.flutterRepaintBoundary,
    this.errorTracking,
  }) : assert(capturePixelRatio > 0),
       assert(captureMaxWidth == null || captureMaxWidth > 0),
       assert(captureMaxHeight == null || captureMaxHeight > 0),
       assert(degradedCaptureScale > 0 && degradedCaptureScale <= 1);

  /// Whether the normal privacy-safe capture lifecycle starts with the app.
  ///
  /// [TugboatReplay.activate] can start a disabled configuration at runtime.
  final bool enabled;
  final Duration settleDelay;

  /// Delay before the optional visual observation taken after a scroll ends.
  /// This runs outside the controller queue so route and pointer work remain
  /// responsive while the scroll settles.
  final Duration scrollEndCaptureDelay;

  /// Released-tap window for delayed route/modal attribution.
  ///
  /// Default is [tugboatDefaultReconciliationWindow] (1,250 ms). Set to
  /// [Duration.zero] for microtask-only same-turn claims.
  final Duration interactionClaimWindow;

  final int maxFrames;
  final int maxEvents;
  final Duration scrollCaptureInterval;
  final bool captureScrollSamples;

  /// Whether to request visual checkpoints while a scroll is in progress.
  /// Most applications should keep this false and retain scroll
  /// metrics instead; a single deferred scroll-end frame is cheaper and more
  /// coherent than repeated full-screen readbacks during scrolling.
  final bool captureScrollScreenshots;
  final double capturePixelRatio;
  final int? captureMaxWidth;
  final int? captureMaxHeight;

  /// Additional scale applied while the rolling screenshot budget is degraded.
  final double degradedCaptureScale;
  final bool enableGlobalPointerCapture;

  /// Allows bounded `scene_inventory` events for this app launch.
  final bool emitSceneInventory;

  /// Re-samples the inventory once the page settles after a tap, a gesture, a
  /// scroll end or a load, and emits it only when it adds a control or
  /// content path (list positions collapsed) not yet sent in the route visit,
  /// or flips a sent one between enabled and disabled. It is labelled `tap`,
  /// `gesture` or `scroll` after that moment, else `settled`. Exploration
  /// only: it has no effect unless [emitSceneInventory] is also true. Bounded: at most 50 re-sampled
  /// inventories per route visit, and the watch ends on route change, pause,
  /// session end and dispose. Default on in exploration mode; set false to
  /// keep exploration inventories to the capture triggers only.
  final bool resampleSettledInventory;

  /// Allows bounded viewport semantic-map events for this app launch.
  final bool emitViewportSemanticMap;

  /// Allows bounded capture diagnostic events for this app launch.
  final bool emitCaptureDiagnostics;

  /// Allows the host to attach external action context to captured events.
  final bool acceptActionContext;

  /// Records `focus_changed` evidence when primary focus moves into, out of,
  /// or between editable text fields (including keyboard "next" actions and
  /// programmatic focus that no pointer caused), and requests one visual
  /// observation after [settleDelay] so the keyboard and focus state are
  /// captured. Off by default: the collector must accept the event type.
  final bool captureFocusChanges;

  /// Records `system_input` evidence for system buttons (Android back and the
  /// hardware keys Flutter receives, such as volume and media keys) and
  /// requests one visual observation after [settleDelay]. Off by default: the
  /// collector must accept the event type.
  final bool captureSystemInput;

  /// Adds `payload.pressDurationMs` to tap interactions: milliseconds from
  /// pointer-down to pointer-up, so a long press is no longer a plain tap
  /// downstream. Off by default: the collector must keep the fact.
  final bool capturePressDuration;

  /// Takes one extra frame of what a tap's network calls rendered, such as an
  /// error message, a reply or a loaded list (BLE-782). A network call that
  /// starts within 1 s after a pointer release is caused by that interaction.
  /// Once the caused calls have been quiet for 300 ms, the SDK requests a
  /// `result` frame, and each caused `network_call` event carries
  /// `relatedEventId` (the interaction) and `afterFrame` (the result frame).
  /// Calls that finish more than 10 s after the release, or after the next
  /// pointer-down, get no frame. Off by default: the collector must accept the
  /// `result` frame trigger.
  final bool captureResultFrames;

  /// Records `orientation_changed` evidence when the app's view flips between
  /// portrait and landscape, with both orientations and the new screen size.
  /// One event per flip, however many resizes it takes. On by default.
  final bool captureOrientationChanges;

  /// Records `memory_sample` evidence: the app process's current and peak
  /// resident memory, at session start, every [memorySampleInterval] in the
  /// foreground, after each `route_change`, and when the app goes to the
  /// background or returns. Raw readings only; the SDK draws no conclusion.
  ///
  /// Off by default: the interval samples are events too, so a session left
  /// open with nobody using the app no longer reaches the collector's idle
  /// timeout.
  final bool captureMemorySamples;

  /// Time between interval samples while [captureMemorySamples] is on. Values
  /// under 5 seconds are raised to 5 seconds.
  final Duration memorySampleInterval;

  /// Records `frame_timing` evidence: per screen, how many frames were drawn
  /// and how long they took to build and raster (sum, maximum, duration
  /// buckets and the slowest frame). One event when the screen
  /// changes, the app goes to the background or the session ends, never on a
  /// timer. Measurements only: the SDK does not judge a frame. On by default;
  /// it runs only while frames are drawn.
  final bool captureFrameTiming;

  /// Records `app_start` evidence: the cold start (process start to the first
  /// rasterized frame, once per process) and each warm start (resumed after
  /// the background to the next frame; read `foregroundToFirstFrameMs` for how
  /// long the user waited). On by default. The cold start is recorded in the
  /// process's first session, also when capture starts after the app's first
  /// frame.
  final bool captureAppStart;

  /// Records an `app_exit` event for each earlier process of the app that has
  /// ended since the last one reported: when and why Android says it ended
  /// (`ApplicationExitInfo`), its importance, memory, exit status and
  /// description, and for an ANR the first lines of the main thread's stack.
  /// Read once per process, in its first session. Each exit is sent at most
  /// once. The first launch with this on only marks what is already there as
  /// seen. Android 11 (API 30) and later; nothing on iOS. On by default.
  final bool captureAppExits;

  /// Records an `app_version_changed` event in the first session after the
  /// installed version or build number changed, with the previous and the new
  /// pair. Android and iOS. On by default.
  final bool captureAppVersionChanges;

  /// Adds request and response body sizes to `network_call` events:
  /// `requestBytes` / `responseBytes`, each with a `...BytesSource` of
  /// `content_length` or `measured`. A size that is not known without reading
  /// or re-encoding a body is left out. Off by default: a collector that does
  /// not know these fields rejects the whole event batch.
  final bool captureNetworkBytes;

  /// Records an `unfinished_requests` event with the network calls that have
  /// started and not finished, each time the screen changes, the app goes to
  /// the background or the session ends. Each has its method, the `route` its
  /// `network_call` carries, how long it has been in flight and the screen it
  /// started on. Nothing is sent when no call is in flight. On by default.
  final bool captureUnfinishedRequests;

  /// Records a `connectivity_changed` event when the device's connection type
  /// changes, with `networkType` and `previousNetworkType` in the vocabulary
  /// of [TugboatCollectorNetworkType]. On by default.
  final bool captureConnectivityChanges;

  /// Records a `deep_link` event when the app receives a route or link from
  /// the platform, before the `route_change` it causes: `scheme`, `host`,
  /// `path` and `arrival` (`launch` or `running`). The query and fragment are
  /// dropped, and a path segment that does not read as plain words becomes
  /// `:id`. Links that a plugin such as app_links takes before Flutter are not
  /// seen. Off by default: a path word can still name a person (`/u/jane`), and
  /// the collector must accept the event type.
  final bool captureDeepLinks;

  /// Records a `text_field_shortened` event when one edit empties a text field
  /// or removes at least half of it: the field's `targetAnchor`, `lengthBefore`,
  /// `lengthAfter` and `route`, never the text. Covers fields that have held
  /// focus; password fields and fields under `TugboatSensitive` are skipped.
  /// Off by default: the collector must accept the event type.
  final bool captureTextShortening;

  /// Records `thermal_state` at session start and when it changes: the
  /// platform's own level and one on a scale both platforms share. Android 10
  /// and later, and iOS. On by default.
  final bool captureThermalState;

  /// Records `low_power_mode` at session start and when it changes: Android's
  /// battery saver or iOS's Low Power Mode. On by default.
  final bool captureLowPowerMode;

  /// Records `battery_sample` (level and charging state) at session start and
  /// when the app goes to the background or returns. With
  /// [captureMemorySamples] on, also every [memorySampleInterval] in the
  /// foreground. On by default.
  final bool captureBatterySamples;

  /// Records `storage_sample` (free storage in bytes) when the app goes to the
  /// background or returns. On by default.
  final bool captureStorageSamples;

  final String? explorationRunId;
  final String? userId;
  final TugboatCollectorAppInfo? appInfo;

  /// HTTP destination for session delivery. Omit to capture without HTTP upload.
  final TugboatCollectorConfig? collector;

  /// Screenshot masking override. When omitted, [effectiveScreenshotMaskLevel]
  /// resolves to [TugboatScreenshotMaskLevel.allTextAndMedia].
  final TugboatScreenshotMaskLevel? screenshotMaskLevel;

  /// App-supplied widget names used in structural paths, including in obfuscated builds.
  final Map<Type, String> widgetNames;
  final TugboatViewportSemanticMode viewportSemanticMode;
  final int viewportSemanticMapMaxNodes;
  final int viewportSemanticMapMaxBytes;

  /// Additional capture destinations. Each factory creates a sink per session.
  final List<TugboatCaptureSinkFactory> sinkFactories;
  final TugboatScreenshotBudgetConfig screenshotBudget;

  /// Pixel backend. [TugboatScreenshotCaptureBackend.flutterRepaintBoundary]
  /// is the supported default. Native CPU capture is experimental opt-in.
  final TugboatScreenshotCaptureBackend screenshotCaptureBackend;

  /// Error capture: [TugboatReplay.captureException] and, with
  /// [TugboatErrorTracking.autocapture], the uncaught-error hooks. Null (the
  /// default) turns error tracking off. Do not set it until the collector
  /// accepts the `error` event (see [TugboatErrorTracking]).
  final TugboatErrorTracking? errorTracking;

  TugboatScreenshotMaskLevel get effectiveScreenshotMaskLevel =>
      screenshotMaskLevel ?? TugboatScreenshotMaskLevel.allTextAndMedia;

  bool get sceneInventoryEmissionEnabled => emitSceneInventory;

  bool get settledInventoryResampleEnabled =>
      emitSceneInventory && resampleSettledInventory;

  bool get semanticMapEmissionEnabled => viewportSemanticPolicy.emitEvents;

  bool get actionContextEnabled => acceptActionContext;

  TugboatViewportSemanticPolicy get viewportSemanticPolicy =>
      resolveViewportSemanticPolicy(
        mode: viewportSemanticMode,
        emitEvents: emitViewportSemanticMap,
      );

  TugboatReplayConfig copyWith({
    bool? enabled,
    Duration? settleDelay,
    Duration? scrollEndCaptureDelay,
    Duration? interactionClaimWindow,
    int? maxFrames,
    int? maxEvents,
    Duration? scrollCaptureInterval,
    bool? captureScrollSamples,
    bool? captureScrollScreenshots,
    double? capturePixelRatio,
    int? captureMaxWidth,
    int? captureMaxHeight,
    bool clearCaptureMaxWidth = false,
    bool clearCaptureMaxHeight = false,
    double? degradedCaptureScale,
    bool? enableGlobalPointerCapture,
    bool? emitSceneInventory,
    bool? resampleSettledInventory,
    bool? emitViewportSemanticMap,
    bool? emitCaptureDiagnostics,
    bool? acceptActionContext,
    bool? captureFocusChanges,
    bool? captureSystemInput,
    bool? capturePressDuration,
    bool? captureResultFrames,
    bool? captureOrientationChanges,
    bool? captureMemorySamples,
    Duration? memorySampleInterval,
    bool? captureFrameTiming,
    bool? captureAppStart,
    bool? captureAppExits,
    bool? captureAppVersionChanges,
    bool? captureNetworkBytes,
    bool? captureUnfinishedRequests,
    bool? captureConnectivityChanges,
    bool? captureDeepLinks,
    bool? captureTextShortening,
    bool? captureThermalState,
    bool? captureLowPowerMode,
    bool? captureBatterySamples,
    bool? captureStorageSamples,
    String? explorationRunId,
    String? userId,
    TugboatCollectorAppInfo? appInfo,
    TugboatCollectorConfig? collector,
    TugboatScreenshotMaskLevel? screenshotMaskLevel,
    Map<Type, String>? widgetNames,
    TugboatViewportSemanticMode? viewportSemanticMode,
    int? viewportSemanticMapMaxNodes,
    int? viewportSemanticMapMaxBytes,
    List<TugboatCaptureSinkFactory>? sinkFactories,
    TugboatScreenshotBudgetConfig? screenshotBudget,
    TugboatScreenshotCaptureBackend? screenshotCaptureBackend,
    TugboatErrorTracking? errorTracking,
  }) {
    return TugboatReplayConfig(
      enabled: _or(enabled, this.enabled),
      settleDelay: _or(settleDelay, this.settleDelay),
      scrollEndCaptureDelay: _or(
        scrollEndCaptureDelay,
        this.scrollEndCaptureDelay,
      ),
      interactionClaimWindow: _or(
        interactionClaimWindow,
        this.interactionClaimWindow,
      ),
      maxFrames: _or(maxFrames, this.maxFrames),
      maxEvents: _or(maxEvents, this.maxEvents),
      scrollCaptureInterval: _or(
        scrollCaptureInterval,
        this.scrollCaptureInterval,
      ),
      captureScrollSamples: _or(
        captureScrollSamples,
        this.captureScrollSamples,
      ),
      captureScrollScreenshots: _or(
        captureScrollScreenshots,
        this.captureScrollScreenshots,
      ),
      capturePixelRatio: _or(capturePixelRatio, this.capturePixelRatio),
      captureMaxWidth: clearCaptureMaxWidth
          ? null
          : _or(captureMaxWidth, this.captureMaxWidth),
      captureMaxHeight: clearCaptureMaxHeight
          ? null
          : _or(captureMaxHeight, this.captureMaxHeight),
      degradedCaptureScale: _or(
        degradedCaptureScale,
        this.degradedCaptureScale,
      ),
      enableGlobalPointerCapture: _or(
        enableGlobalPointerCapture,
        this.enableGlobalPointerCapture,
      ),
      emitSceneInventory: _or(emitSceneInventory, this.emitSceneInventory),
      resampleSettledInventory: _or(
        resampleSettledInventory,
        this.resampleSettledInventory,
      ),
      emitViewportSemanticMap: _or(
        emitViewportSemanticMap,
        this.emitViewportSemanticMap,
      ),
      emitCaptureDiagnostics: _or(
        emitCaptureDiagnostics,
        this.emitCaptureDiagnostics,
      ),
      acceptActionContext: _or(acceptActionContext, this.acceptActionContext),
      captureFocusChanges: _or(captureFocusChanges, this.captureFocusChanges),
      captureSystemInput: _or(captureSystemInput, this.captureSystemInput),
      capturePressDuration: _or(
        capturePressDuration,
        this.capturePressDuration,
      ),
      captureResultFrames: _or(captureResultFrames, this.captureResultFrames),
      captureOrientationChanges: _or(
        captureOrientationChanges,
        this.captureOrientationChanges,
      ),
      captureMemorySamples: _or(
        captureMemorySamples,
        this.captureMemorySamples,
      ),
      memorySampleInterval: _or(
        memorySampleInterval,
        this.memorySampleInterval,
      ),
      captureFrameTiming: _or(captureFrameTiming, this.captureFrameTiming),
      captureAppStart: _or(captureAppStart, this.captureAppStart),
      captureAppExits: _or(captureAppExits, this.captureAppExits),
      captureAppVersionChanges: _or(
        captureAppVersionChanges,
        this.captureAppVersionChanges,
      ),
      captureNetworkBytes: _or(captureNetworkBytes, this.captureNetworkBytes),
      captureUnfinishedRequests: _or(
        captureUnfinishedRequests,
        this.captureUnfinishedRequests,
      ),
      captureConnectivityChanges: _or(
        captureConnectivityChanges,
        this.captureConnectivityChanges,
      ),
      captureDeepLinks: _or(captureDeepLinks, this.captureDeepLinks),
      captureTextShortening: _or(
        captureTextShortening,
        this.captureTextShortening,
      ),
      captureThermalState: _or(captureThermalState, this.captureThermalState),
      captureLowPowerMode: _or(captureLowPowerMode, this.captureLowPowerMode),
      captureBatterySamples: _or(
        captureBatterySamples,
        this.captureBatterySamples,
      ),
      captureStorageSamples: _or(
        captureStorageSamples,
        this.captureStorageSamples,
      ),
      explorationRunId: _or(explorationRunId, this.explorationRunId),
      userId: _or(userId, this.userId),
      appInfo: _or(appInfo, this.appInfo),
      collector: _or(collector, this.collector),
      screenshotMaskLevel: _or(screenshotMaskLevel, this.screenshotMaskLevel),
      widgetNames: _or(widgetNames, this.widgetNames),
      viewportSemanticMode: _or(
        viewportSemanticMode,
        this.viewportSemanticMode,
      ),
      viewportSemanticMapMaxNodes: _or(
        viewportSemanticMapMaxNodes,
        this.viewportSemanticMapMaxNodes,
      ),
      viewportSemanticMapMaxBytes: _or(
        viewportSemanticMapMaxBytes,
        this.viewportSemanticMapMaxBytes,
      ),
      sinkFactories: _or(sinkFactories, this.sinkFactories),
      screenshotBudget: _or(screenshotBudget, this.screenshotBudget),
      screenshotCaptureBackend: _or(
        screenshotCaptureBackend,
        this.screenshotCaptureBackend,
      ),
      errorTracking: _or(errorTracking, this.errorTracking),
    );
  }
}

T _or<T>(T? override, T current) => override ?? current;
