import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'anchors.dart' show tugboatCaptureRootKeyPrefix;
import 'app_start.dart';
import 'capture_boundary.dart';
import 'connectivity_capture.dart';
import 'controller.dart';
import 'deep_link_capture.dart';
import 'error_tracking.dart';
import 'external_event.dart';
import 'health.dart';
import 'interaction_transaction.dart';
import 'input_capture.dart';
import 'input_context_capture.dart';
import 'launch_options.dart';
import 'lifecycle.dart';
import 'models.dart';
import 'navigator_observer_registry.dart';
import 'network_observer.dart';
import 'orientation_capture.dart';
import 'previous_run.dart';
import 'sink_ledger.dart';
import 'text_shortening_capture.dart';
import 'walk_picture.dart';

export 'input_context_capture.dart' show TugboatFocusKind, TugboatSystemInput;
export 'lifecycle.dart' show TugboatLifecycleState;
export 'screenshot_mask_level.dart' show TugboatScreenshotMaskLevel;
export 'markers.dart'
    show
        TugboatInternal,
        TugboatMarkers,
        TugboatSensitive,
        TugboatSubView,
        TugboatTag;

typedef TugboatControllerTestHook =
    void Function(TugboatReplayController controller);

/// Host-app entry point for Tugboat session capture.
///
/// Install [navigatorObserver] on [MaterialApp]/[CupertinoApp] and wrap the
/// app builder with [wrapApp]. Capture stays dormant until configuration or
/// [activate] enables it.
///
/// [wrapApp] always mounts a lightweight activation gate so [activate] and
/// [deactivate] take effect without requiring an unrelated host rebuild.
class TugboatReplay {
  TugboatReplay._();

  static TugboatReplayController? _controller;
  static final GlobalKey _boundaryKey = GlobalKey(
    debugLabel: 'tugboat-capture-boundary',
  );

  /// Process-local identity retained across controller mount/unmount.
  static Map<String, dynamic>? _pendingTraits;
  static String? _pendingTraitsId;
  static String? _pendingUserId;
  static bool _pendingUserIdSet = false;
  static TugboatLocaleInfo? _localeOverride;

  /// Convenience root [NavigatorObserver]. Prefer this for the app's primary
  /// Navigator.
  static final TugboatNavigatorObserver navigatorObserver =
      TugboatNavigatorObserver();

  /// Creates a dedicated observer for a nested [Navigator].
  ///
  /// Flutter does not safely auto-discover nested Navigators; install one
  /// observer instance per Navigator whose transitions must be attributed.
  static TugboatNavigatorObserver createNavigatorObserver() =>
      TugboatNavigatorObserver();
  static final TugboatLifecycleNotifier _lifecycle = TugboatLifecycleNotifier();

  /// Process-wide system back observer. [TugboatNavigatorObserver] registers
  /// it when constructed, which normally precedes the app's `WidgetsApp`, so
  /// it sees every back request rather than only unhandled ones. It never
  /// claims a request, and it records nothing unless the active capture
  /// enables [TugboatReplayConfig.captureSystemInput].
  static final SystemBackObserver _systemBackObserver = SystemBackObserver(
    onBack: _recordSystemBack,
  );

  static void _recordSystemBack() {
    if (!isAcceptingEvidence) return;
    _controller?.recordSystemInput(TugboatSystemInput.back);
  }

  /// Process-wide link observer, registered with [_systemBackObserver] and for
  /// the same reason. It records nothing unless the active capture enables
  /// [TugboatReplayConfig.captureDeepLinks].
  static final DeepLinkObserver _deepLinkObserver = DeepLinkObserver(
    onLink: _recordDeepLink,
  );

  static void _recordDeepLink(
    TugboatLinkArrival arrival,
    Map<String, Object?> data,
  ) {
    if (_lifecycle.disabled) return;
    if (isAcceptingEvidence) {
      _controller?.recordDeepLink(data);
    } else if (arrival == TugboatLinkArrival.launch) {
      TugboatLaunchLinks.instance.hold(data);
    }
  }

  /// Installs deterministic controller seams before its first post-frame
  /// session start. This exists only for widget tests: production callers
  /// never configure a controller before capture begins.
  @visibleForTesting
  static TugboatControllerTestHook? debugConfigureControllerForTest;

  static TugboatReplayController? get controller => _controller;
  static GlobalKey get boundaryKey => _boundaryKey;
  static TugboatLifecycleNotifier get lifecycle => _lifecycle;
  static TugboatLifecycleState get lifecycleState => _lifecycle.state;
  static bool get isActivated => _lifecycle.isActivated;
  static String? get activationRequestId => _lifecycle.activationRequestId;

  /// When `true`, the SDK is fully inert (no capture, no wrapping overhead).
  ///
  /// Setting this to `true` tears down any active session. Intended for remote
  /// config or feature-flag kill switches.
  static bool get disabled => _lifecycle.disabled;

  static set disabled(bool value) {
    _lifecycle.setDisabled(value);
    if (value) {
      _syncIdentityFromController();
      _controller?.dispose();
      _controller = null;
    }
  }

  /// Registers a full user-traits snapshot with the collector.
  ///
  /// When a capture session is active and the bag changes, debounces lifecycle
  /// posts (3s). Combined with a pending user change, posts
  /// `session_identify`; otherwise `traits_updated`. While `session_start` is
  /// still pending, updates memory only (folded into start at send time).
  static Future<void> setTraits(Map<String, dynamic> traits) async {
    if (mapEquals(_pendingTraits, traits)) return;
    _pendingTraits = Map<String, dynamic>.from(traits);
    final controller = _controller;
    if (controller == null) return;
    await controller.setTraits(traits);
    _pendingTraitsId = controller.collectorTraitsId ?? _pendingTraitsId;
  }

  /// Updates the runtime user id used on collector sessions and events.
  ///
  /// Always records a remount override via [hasPendingUserIdOverride]. Collector
  /// posting no-ops when [userId] equals the current runtime id. When a capture
  /// session is active and the id changes, debounces lifecycle posts (3s).
  /// Combined with a pending traits change, posts `session_identify`; otherwise
  /// `user_changed`. While `session_start` is still pending, updates memory only.
  static Future<void> setUserId(String? userId) async {
    _pendingUserId = userId;
    _pendingUserIdSet = true;
    final controller = _controller;
    if (controller == null) return;
    await controller.setUserId(userId);
    _pendingTraitsId = controller.collectorTraitsId ?? _pendingTraitsId;
  }

  /// Overrides automatic app-locale observation and emits later changes.
  ///
  /// Standard `MaterialApp.builder` and `CupertinoApp.builder` installation
  /// does not need this call. Use it when Tugboat wraps the app above
  /// [Localizations] or when the host owns a separate locale state.
  static void setLocale(Locale locale) {
    final info = TugboatLocaleInfo.fromLocale(locale);
    _localeOverride = info;
    _controller?.recordLocale(info);
  }

  /// Pending traits to apply when the next HTTP collector sink is created.
  static Map<String, dynamic>? get pendingTraits => _pendingTraits == null
      ? null
      : Map<String, dynamic>.unmodifiable(_pendingTraits!);

  /// Pending collector traits id applied when the next sink is created.
  static String? get pendingTraitsId => _pendingTraitsId;

  /// Whether [setUserId] has been called (including with `null`).
  static bool get hasPendingUserIdOverride => _pendingUserIdSet;

  /// Pending user id from [setUserId], when [hasPendingUserIdOverride] is true.
  static String? get pendingUserId => _pendingUserId;

  static void _syncIdentityFromController() {
    final controller = _controller;
    if (controller == null) return;
    final traits = controller.collectorTraits;
    if (traits != null) {
      _pendingTraits = Map<String, dynamic>.from(traits);
    }
    final traitsId = controller.collectorTraitsId;
    if (traitsId != null && traitsId.isNotEmpty) {
      _pendingTraitsId = traitsId;
    }
    // Only refresh when the host explicitly called setUserId. Config-applied
    // collectorUserId must not promote hasPendingUserIdOverride, or remounts
    // ignore updated TugboatReplayConfig.userId.
    if (_pendingUserIdSet) {
      _pendingUserId = controller.collectorUserId;
    }
  }

  /// Whether capture machinery is allowed to run ([disabled] is `false`).
  static bool get isEnabled => !_lifecycle.disabled;

  /// Whether the current session can accept app and network evidence now.
  ///
  /// Companion adapters should check this before invoking host callbacks or
  /// attaching observation metadata. The core APIs remain safe no-ops if the
  /// lifecycle changes before an observation reaches them.
  static bool get isAcceptingEvidence =>
      !disabled &&
      _lifecycle.state != TugboatLifecycleState.stopping &&
      (_controller?.acceptingEvidence ?? false);

  /// Enables the normal capture lifecycle at runtime.
  static void activate({required String activationRequestId}) {
    _lifecycle.activate(activationRequestId: activationRequestId);
  }

  /// Returns the SDK to dormant mode without tearing down the host app.
  static void deactivate() {
    _lifecycle.deactivate();
    // Widget teardown (and session_end) happens on the next gate rebuild.
    // Fence evidence now so same-turn host callbacks cannot append.
    _controller?.fenceEvidence();
  }

  /// Current sanitized health snapshot (empty when no controller).
  static TugboatSdkHealth get health {
    final c = _controller;
    if (c != null) return c.healthSnapshot();
    return TugboatSdkHealth(
      lifecycle: _lifecycle.state.name,
      activationRequestId: _lifecycle.activationRequestId,
    );
  }

  /// Wraps [child] with a lightweight activation gate.
  ///
  /// While dormant or disabled, the gate installs no capture machinery and
  /// preserves the host child. While active, it mounts session capture.
  static Widget wrapApp({
    required Widget child,
    TugboatReplayConfig config = const TugboatReplayConfig(),
  }) {
    if (_lifecycle.disabled) {
      return child;
    }
    TugboatColdStartTracker.instance.markSdkInit();
    return _TugboatActivationGate(config: config, child: child);
  }

  /// Returns a provider-neutral hook that records logical app/analytics events.
  ///
  /// The hook resolves the active controller at [TugboatEventHook.record] time
  /// so it never retains a stale session reference. Calls made while capture is
  /// dormant, disabled, or ended are safe no-ops.
  ///
  /// By default, [parameterPolicy] is
  /// [TugboatParameterPolicy.allowAll], so JSON-safe parameter
  /// values are retained within hard limits. Pass
  /// [TugboatParameterPolicy.namesOnly] to keep keys without values.
  static TugboatEventHook eventHook({
    String? source,
    TugboatParameterPolicy parameterPolicy = TugboatParameterPolicy.allowAll,
  }) {
    return _TugboatEventHook(source: source, parameterPolicy: parameterPolicy);
  }

  /// Whether `network_call` events of the current session keep body sizes
  /// ([TugboatReplayConfig.captureNetworkBytes]). Adapters check it before
  /// they work out a size.
  static bool get isCapturingNetworkBytes =>
      isAcceptingEvidence && (_controller?.config.captureNetworkBytes ?? false);

  /// Begins observation of one logical network call.
  ///
  /// [route] must be a bounded absolute path such as `/blend/RC-T4KE7`.
  /// Dynamic identifier segments are allowed. Returns a no-op token when
  /// Tugboat is dormant/disabled or [route] is null/invalid.
  static TugboatNetworkCall beginNetworkCall({
    required String method,
    String? route,
  }) {
    try {
      if (!isAcceptingEvidence) return const TugboatNoOpNetworkCall();
      final controller = _controller;
      if (controller == null) return const TugboatNoOpNetworkCall();
      return controller.beginNetworkCall(method: method, route: route);
    } catch (_) {
      return const TugboatNoOpNetworkCall();
    }
  }

  /// Records [error] as a handled error (mechanism `manual`) in the current
  /// session, with [stackTrace], the visible screen and this build's id.
  ///
  /// When [stackTrace] is null, the error's own stack is used if it is an
  /// [Error] that was thrown, else the stack of this call. [properties] are
  /// bounded like event parameters under [TugboatParameterPolicy.allowAll]
  /// (64 keys, depth 4, 16 KiB). The message is cut to 1024 UTF-16 units, or
  /// left out when [TugboatErrorTracking.messages] is
  /// [TugboatErrorMessagePolicy.drop].
  ///
  /// Records nothing unless [TugboatReplayConfig.errorTracking] is set and a
  /// session is accepting evidence ([isAcceptingEvidence]). Never throws.
  /// Call it from the root isolate; in any other isolate there is no capture
  /// session and the call is a no-op.
  static void captureException(
    Object error, {
    StackTrace? stackTrace,
    Map<String, Object?>? properties,
  }) {
    try {
      final controller = _controller;
      final tracking = controller?.config.errorTracking;
      if (controller == null || tracking == null || !isAcceptingEvidence) {
        return;
      }
      controller.recordError(
        error,
        stackTrace ?? _ownStackOrCurrent(error),
        mechanism: TugboatErrorMechanisms.manual,
        handled: true,
        messages: tracking.messages,
        properties: properties,
      );
    } catch (_) {
      // Error reporting must never fail because of Tugboat.
    }
  }

  static StackTrace _ownStackOrCurrent(Object error) {
    if (error is Error) {
      final own = error.stackTrace;
      if (own != null) return own;
    }
    return StackTrace.current;
  }

  /// Installs the uncaught-error hooks as a mount with autocapture does.
  @visibleForTesting
  static void debugInstallErrorHooksForTest() => _installErrorHooks();

  /// Installs the uncaught-error hooks (once per process).
  static void _installErrorHooks() {
    unawaited(TugboatPendingFatalStore.instance.prepare());
    TugboatErrorHooks.install(
      onCaught: _onUncaughtError,
      afterChain: TugboatPendingFatalStore.instance.clearSync,
    );
  }

  /// An error a hook caught, before the previous handler runs: kept on disk
  /// as `fatal` in case that handler never returns, and recorded in the
  /// session as an unhandled `error` (the process normally survives it).
  static void _onUncaughtError(
    Object error,
    StackTrace? stackTrace,
    String mechanism,
  ) {
    final controller = _controller;
    final tracking = controller?.config.errorTracking;
    if (controller == null ||
        tracking == null ||
        !tracking.autocapture ||
        !isAcceptingEvidence) {
      return;
    }
    controller.writePendingFatalError(
      error,
      stackTrace,
      mechanism: mechanism,
      messages: tracking.messages,
    );
    controller.recordError(
      error,
      stackTrace,
      mechanism: mechanism,
      handled: false,
      messages: tracking.messages,
    );
  }

  /// The launch inputs the capture gate reads instead of the platform's, in a
  /// test (the host has no launch channel).
  @visibleForTesting
  static TugboatLaunchOptions? debugLaunchOptionsOverride;

  /// Resets lifecycle state between tests.
  @visibleForTesting
  static void resetForTest() {
    debugLaunchOptionsOverride = null;
    _syncIdentityFromController();
    _controller?.dispose();
    _controller = null;
    debugConfigureControllerForTest = null;
    TugboatNavigatorObserverRegistry.resetForTest(
      retainRoot: navigatorObserver,
    );
    navigatorObserver.debugClearRetainedRouteStack();
    _lifecycle.resetForTest();
    TugboatSinkLedger.instance.resetForTest();
    TugboatColdStartTracker.resetForTest();
    TugboatLaunchLinks.resetForTest();
    TugboatPreviousRun.resetForTest();
    _pendingTraits = null;
    _pendingTraitsId = null;
    _pendingUserId = null;
    _pendingUserIdSet = false;
    _localeOverride = null;
  }
}

class _TugboatEventHook implements TugboatEventHook {
  _TugboatEventHook({required this.source, required this.parameterPolicy});

  final String? source;
  final TugboatParameterPolicy parameterPolicy;

  @override
  void record(String name, {Map<String, Object?>? parameters}) {
    try {
      if (!TugboatReplay.isAcceptingEvidence) return;
      final controller = TugboatReplay.controller;
      if (controller == null) return;
      controller.recordExternalEvent(
        name: name,
        source: source,
        parameters: parameters,
        parameterPolicy: parameterPolicy,
      );
    } catch (_) {
      // Host analytics must never fail because of Tugboat.
    }
  }
}

/// A pop waiting for the end of the synchronous turn, in case more follow.
class _PendingPop {
  _PendingPop(this.owner, this.departing, this.destination, this.cause);

  final TugboatNavigatorObserver owner;
  final RouteCauseClaim? cause;

  final Route<dynamic> departing;
  final List<Route<dynamic>> skipped = <Route<dynamic>>[];
  Route<dynamic>? destination;
}

/// Observes one [Navigator] and reports transitions to the active controller.
///
/// Install the root convenience instance via [TugboatReplay.navigatorObserver].
/// For nested Navigators that must be attributed, create a dedicated observer
/// with [TugboatReplay.createNavigatorObserver] (or `TugboatNavigatorObserver()`)
/// and install it on that Navigator — one observer instance per Navigator.
class TugboatNavigatorObserver extends NavigatorObserver
    implements TugboatObservedNavigatorSource {
  TugboatNavigatorObserver() {
    TugboatColdStartTracker.instance.markSdkInit();
    TugboatNavigatorObserverRegistry.register(this);
    TugboatReplay._systemBackObserver.ensureRegistered();
    TugboatReplay._deepLinkObserver.ensureRegistered();
  }

  final List<Route<dynamic>> _retainedRouteStack = <Route<dynamic>>[];

  @override
  NavigatorState? get observedNavigator => navigator;

  @override
  List<Route<dynamic>> get retainedRouteStack =>
      List<Route<dynamic>>.unmodifiable(_retainedRouteStack);

  @override
  bool get hasRetainedRoutes => _retainedRouteStack.isNotEmpty;

  @visibleForTesting
  void debugClearRetainedRouteStack() => _retainedRouteStack.clear();

  void _retainPush(Route<dynamic> route) {
    _retainedRouteStack.add(route);
  }

  void _retainPop(Route<dynamic> popped) {
    _retainedRouteStack.remove(popped);
  }

  void _retainReplace(Route<dynamic>? newRoute, Route<dynamic>? oldRoute) {
    if (oldRoute != null) {
      final index = _retainedRouteStack.indexOf(oldRoute);
      if (index >= 0) {
        if (newRoute == null) {
          _retainedRouteStack.removeAt(index);
        } else {
          _retainedRouteStack[index] = newRoute;
        }
        return;
      }
    }
    if (newRoute != null) {
      _retainedRouteStack.add(newRoute);
    }
  }

  void _retainRemove(Route<dynamic> removed) {
    _retainedRouteStack.remove(removed);
  }

  void _syncContext() {
    if (TugboatReplay.disabled) return;
    // Prefer the root navigator for pointer/anchor context; nested observers
    // still report their own NavigatorState into route ownership.
    if (identical(this, TugboatReplay.navigatorObserver)) {
      TugboatReplay.controller?.navigatorContext = navigator?.context;
    }
  }

  /// The pops of one synchronous turn that chain (each pops the route the
  /// last one revealed), as `Navigator.popUntil` makes them: reported once, as
  /// a pop back several screens. One for all observers, so that any other
  /// route change flushes it first and the events keep their order.
  static _PendingPop? _pendingPop;

  static void _flushPendingPop() {
    final pending = _pendingPop;
    if (pending == null) return;
    _pendingPop = null;
    pending.owner._emit(
      'route_pop',
      pending.destination,
      departing: pending.departing,
      skipped: pending.skipped,
      preClaimedCause: pending.cause,
    );
  }

  void _emit(
    String type,
    Route<dynamic>? destination, {
    Route<dynamic>? departing,
    List<Route<dynamic>> skipped = const [],
    RouteCauseClaim? preClaimedCause,
  }) {
    if (TugboatReplay.disabled) return;
    if (type != 'route_pop') _flushPendingPop();
    _syncContext();
    if (type == 'route_push') {
      if (destination != null) _retainPush(destination);
    } else if (type == 'route_pop') {
      if (departing != null) _retainPop(departing);
    } else if (type == 'route_replace') {
      _retainReplace(destination, departing);
    } else if (type == 'route_remove') {
      if (departing != null) _retainRemove(departing);
    }
    TugboatReplay.controller?.route(
      type,
      destination,
      navigatorState: navigator,
      departingRoute: departing,
      skippedRoutes: skipped,
      preClaimedCause: preClaimedCause,
    );
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _emit('route_push', route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (TugboatReplay.disabled) return;
    _retainPop(route);
    final pending = _pendingPop;
    if (pending != null &&
        identical(pending.owner, this) &&
        identical(pending.destination, route)) {
      pending.skipped.add(route);
      pending.destination = previousRoute;
      return;
    }
    _flushPendingPop();
    // The tap is claimed now, while its pointer is still down (`same_turn`),
    // not when the pop is reported at the end of the turn.
    final cause = TugboatReplay.controller?.claimRouteCause(navigator);
    _pendingPop = _PendingPop(this, route, previousRoute, cause);
    scheduleMicrotask(_flushPendingPop);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    _emit('route_replace', newRoute, departing: oldRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _emit('route_remove', previousRoute, departing: route);
  }
}

/// Always-mounted gate that mounts capture only while the lifecycle requests it.
class _TugboatActivationGate extends StatefulWidget {
  const _TugboatActivationGate({required this.config, required this.child});

  final TugboatReplayConfig config;
  final Widget child;

  @override
  State<_TugboatActivationGate> createState() => _TugboatActivationGateState();
}

class _TugboatActivationGateState extends State<_TugboatActivationGate> {
  late final VoidCallback _listener;
  int? _mountedEpoch;
  bool _captureMounted = false;

  /// The launch's Device Farm inputs (`TugboatLaunchOptions`), read once in a
  /// debug or profile build before capture mounts, so a walk's collector and
  /// evidence flags apply without the host calling `withDeviceFarmOverrides`.
  /// A release build never reads them.
  TugboatLaunchOptions? _launch;
  bool _launchRead =
      kReleaseMode ||
      (TugboatReplay.debugLaunchOptionsOverride == null &&
          !Platform.isAndroid &&
          !Platform.isIOS);

  TugboatReplayConfig _configOf(TugboatReplayConfig config) {
    final launch = _launch;
    return launch == null ? config : config.withLaunchOptions(launch);
  }

  TugboatReplayConfig get _config => _configOf(widget.config);

  @override
  void initState() {
    super.initState();
    _listener = _onLifecycle;
    TugboatReplay._lifecycle.addListener(_listener);
    // Before the launch inputs are read: they may still turn capture on, and
    // the first frame does not wait for them.
    if (_config.captureAppStart &&
        (!_launchRead ||
            TugboatReplay._lifecycle.shouldCapture(_config.enabled))) {
      TugboatColdStartTracker.instance.arm();
    }
    if (!_launchRead) unawaited(_readLaunch());
    _syncCaptureFlag();
  }

  Future<void> _readLaunch() async {
    final launch =
        TugboatReplay.debugLaunchOptionsOverride ??
        await TugboatLaunchOptions.fromPlatform();
    if (!mounted) return;
    if (launch.captureRequested) {
      // No launch token, API key, or URL is included here.
      debugPrint('TUGBOAT_LAUNCH ${launch.toJson()}');
    }
    _launch = launch;
    _launchRead = true;
    _syncCaptureFlag();
    // A walk's pictures of the app's own screen (never read in release builds).
    if (launch.walkPictures) {
      unawaited(
        TugboatWalkPictures.listen(boundaryKey: TugboatReplay._boundaryKey),
      );
    }
  }

  @override
  void didUpdateWidget(covariant _TugboatActivationGate oldWidget) {
    super.didUpdateWidget(oldWidget);
    final previous = _configOf(oldWidget.config);
    if (previous.enabled != _config.enabled) {
      _syncCaptureFlag();
    }
    if (_captureMounted && _capabilitiesChanged(previous, _config)) {
      _mountedEpoch = TugboatReplay._lifecycle.beginCapabilityRemount();
    }
  }

  bool _capabilitiesChanged(
    TugboatReplayConfig previous,
    TugboatReplayConfig current,
  ) =>
      previous.emitSceneInventory != current.emitSceneInventory ||
      previous.resampleSettledInventory != current.resampleSettledInventory ||
      previous.emitViewportSemanticMap != current.emitViewportSemanticMap ||
      previous.emitCaptureDiagnostics != current.emitCaptureDiagnostics ||
      previous.acceptActionContext != current.acceptActionContext ||
      previous.captureFocusChanges != current.captureFocusChanges ||
      previous.captureSystemInput != current.captureSystemInput ||
      previous.capturePressDuration != current.capturePressDuration ||
      previous.captureResultFrames != current.captureResultFrames ||
      previous.captureOrientationChanges != current.captureOrientationChanges ||
      previous.captureMemorySamples != current.captureMemorySamples ||
      previous.memorySampleInterval != current.memorySampleInterval ||
      previous.captureFrameTiming != current.captureFrameTiming ||
      previous.captureAppStart != current.captureAppStart ||
      previous.captureAppExits != current.captureAppExits ||
      previous.captureAppVersionChanges != current.captureAppVersionChanges ||
      previous.captureNetworkBytes != current.captureNetworkBytes ||
      previous.captureUnfinishedRequests != current.captureUnfinishedRequests ||
      previous.captureConnectivityChanges !=
          current.captureConnectivityChanges ||
      previous.captureDeepLinks != current.captureDeepLinks ||
      previous.captureTextShortening != current.captureTextShortening ||
      previous.captureThermalState != current.captureThermalState ||
      previous.captureLowPowerMode != current.captureLowPowerMode ||
      previous.captureBatterySamples != current.captureBatterySamples ||
      previous.captureStorageSamples != current.captureStorageSamples ||
      previous.errorTracking != current.errorTracking;

  @override
  void dispose() {
    TugboatReplay._lifecycle.removeListener(_listener);
    super.dispose();
  }

  void _onLifecycle() {
    if (!mounted) return;
    _syncCaptureFlag();
  }

  void _syncCaptureFlag() {
    // Capture waits for the launch inputs, which may name the collector.
    if (!_launchRead) return;
    final lifecycle = TugboatReplay._lifecycle;
    final should = lifecycle.shouldCapture(_config.enabled);
    final epoch = lifecycle.requestEpoch;

    if (!should) {
      if (_captureMounted) {
        setState(() {
          _captureMounted = false;
          _mountedEpoch = epoch;
        });
        // Tear-down completion is observed via capture root dispose.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (!_captureMounted) {
            lifecycle.markDormant(epoch);
          }
        });
      } else if (lifecycle.state == TugboatLifecycleState.stopping) {
        lifecycle.markDormant(epoch);
      }
      return;
    }

    // Capture requested.
    if (!_captureMounted || _mountedEpoch != epoch) {
      setState(() {
        _captureMounted = true;
        _mountedEpoch = epoch;
      });
      lifecycle.markStarting(epoch);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_captureMounted || TugboatReplay.disabled) {
      return widget.child;
    }
    final lifecycle = TugboatReplay._lifecycle;
    return _TugboatReplayRoot(
      key: ValueKey('$tugboatCaptureRootKeyPrefix${_mountedEpoch ?? 0}'),
      config: _config.copyWith(enabled: true),
      activationRequestId: lifecycle.activationRequestId,
      sessionEpoch: _mountedEpoch ?? lifecycle.requestEpoch,
      child: widget.child,
    );
  }
}

class _TugboatReplayRoot extends StatefulWidget {
  const _TugboatReplayRoot({
    super.key,
    required this.config,
    required this.child,
    this.activationRequestId,
    required this.sessionEpoch,
  });

  final TugboatReplayConfig config;
  final Widget child;
  final String? activationRequestId;
  final int sessionEpoch;

  @override
  State<_TugboatReplayRoot> createState() => _TugboatReplayRootState();
}

class _TugboatReplayRootState extends State<_TugboatReplayRoot>
    with WidgetsBindingObserver {
  static const _backgroundFlushDelay = Duration(milliseconds: 500);

  late final TugboatReplayController controller;
  InputCapture? inputCapture;
  FocusChangeCapture? _focusCapture;
  SystemKeyCapture? _systemKeyCapture;
  TextShorteningCapture? _textShorteningCapture;
  OrientationCapture? _orientationCapture;
  ConnectivityCapture? _connectivityCapture;
  Timer? _backgroundFlushTimer;
  bool _started = false;
  TugboatLocaleInfo? _observedLocale;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    controller = TugboatReplayController(
      config: widget.config,
      boundaryKey: TugboatReplay._boundaryKey,
      activationRequestId: widget.activationRequestId,
      sessionEpoch: widget.sessionEpoch,
      initialTraits: TugboatReplay.pendingTraits,
      initialTraitsId: TugboatReplay.pendingTraitsId,
      initialUserId: TugboatReplay.pendingUserId,
      initialUserIdOverride: TugboatReplay.hasPendingUserIdOverride,
    );
    TugboatReplay._controller = controller;
    if (widget.config.errorTracking?.autocapture ?? false) {
      TugboatReplay._installErrorHooks();
    }
    TugboatReplay.debugConfigureControllerForTest?.call(controller);
    inputCapture = InputCapture(
      controller: controller,
      rootKey: TugboatReplay._boundaryKey,
    );
    _scheduleSessionStart();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!TugboatReplay.disabled) {
      TugboatReplay.controller?.recordAppLifecycleState(state);
    }
    switch (state) {
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
        inputCapture?.reset();
        _orientationCapture?.pause();
        _scheduleBackgroundFlush();
      case AppLifecycleState.resumed:
        _cancelBackgroundFlush();
        _orientationCapture?.resume();
      case AppLifecycleState.detached:
        inputCapture?.reset();
        _cancelBackgroundFlush();
        unawaited(controller.endSession());
      case AppLifecycleState.inactive:
        break;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _observeLocale();
  }

  @override
  void didChangeLocales(List<Locale>? locales) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _observeLocale();
    });
  }

  @override
  void didChangeMetrics() => _orientationCapture?.handleMetricsChange();

  /// The whole view in logical pixels, not the capture boundary: a host may
  /// wrap only part of the screen.
  Size? _screenSize() {
    if (!mounted) return null;
    final view = View.maybeOf(context);
    return view == null ? null : view.physicalSize / view.devicePixelRatio;
  }

  TugboatLocaleInfo _activeLocale() {
    final override = TugboatReplay._localeOverride;
    if (override != null) return override;
    final locale =
        Localizations.maybeLocaleOf(context) ??
        WidgetsBinding.instance.platformDispatcher.locale;
    return TugboatLocaleInfo.fromLocale(locale);
  }

  void _observeLocale() {
    final locale = _activeLocale();
    if (locale == _observedLocale) return;
    _observedLocale = locale;
    if (_started) controller.recordLocale(locale);
  }

  void _scheduleBackgroundFlush() {
    _backgroundFlushTimer?.cancel();
    _backgroundFlushTimer = Timer(_backgroundFlushDelay, () {
      _backgroundFlushTimer = null;
      unawaited(controller.flushCapture());
    });
  }

  void _cancelBackgroundFlush() {
    _backgroundFlushTimer?.cancel();
    _backgroundFlushTimer = null;
  }

  void _scheduleSessionStart() {
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted || _started) return;
      final viewport = _captureViewportSize();
      if (viewport == null) {
        _scheduleSessionStart();
        return;
      }
      await controller.initialize();
      if (!mounted) return;
      controller.navigatorContext =
          TugboatReplay.navigatorObserver.navigator?.context;
      // Re-read the override after initialization. setLocale can run while
      // the async session-start callback is waiting for initialize().
      final locale = _activeLocale();
      _observedLocale = locale;
      controller.start(
        viewport,
        Platform.isIOS ? 'ios' : 'android',
        locale: locale,
      );
      _started = true;
      if (widget.config.captureAppStart) {
        // Capture may have been enabled only after the gate mounted.
        final coldStart = (TugboatColdStartTracker.instance..arm()).take();
        if (coldStart != null) controller.recordColdStart(coldStart);
      }
      if (widget.config.captureAppExits ||
          widget.config.captureAppVersionChanges) {
        controller.recordPreviousRun(TugboatPreviousRun.instance);
      }
      TugboatReplay._lifecycle.markActive(widget.sessionEpoch);
      if (widget.config.enableGlobalPointerCapture) {
        inputCapture?.install();
      }
      _installInputContextCapture();
      if (widget.config.captureOrientationChanges) {
        _orientationCapture = OrientationCapture(
          readScreenSize: _screenSize,
          nowMs: () => controller.atMs,
          onChange: controller.recordOrientationChange,
        )..install();
      }
      if (widget.config.captureConnectivityChanges) {
        _connectivityCapture = ConnectivityCapture(
          onNetworkType: controller.recordNetworkType,
        )..install();
      }
    });
  }

  void _installInputContextCapture() {
    if (widget.config.captureFocusChanges) {
      _focusCapture = FocusChangeCapture(
        onFocusChange: (focus, previous) =>
            controller.recordFocusChange(focus: focus, previousFocus: previous),
      )..install();
    }
    if (widget.config.captureTextShortening) {
      _textShorteningCapture = TextShorteningCapture(
        onShortened: (field, before, after) =>
            controller.recordTextFieldShortened(
              field,
              lengthBefore: before,
              lengthAfter: after,
            ),
      )..install();
    }
    if (widget.config.captureDeepLinks) {
      TugboatReplay._deepLinkObserver.ensureRegistered();
    }
    if (widget.config.captureSystemInput) {
      _systemKeyCapture = SystemKeyCapture(
        onSystemInput: controller.recordSystemInput,
      )..install();
      // Fallback for hosts that never constructed a navigator observer
      // before their app mounted: this late registration still sees back
      // requests the app does not handle.
      TugboatReplay._systemBackObserver.ensureRegistered();
    }
  }

  Size? _captureViewportSize() {
    final rootRender = TugboatReplay._boundaryKey.currentContext
        ?.findRenderObject();
    if (rootRender is RenderBox &&
        rootRender.hasSize &&
        rootRender.size.width > 0 &&
        rootRender.size.height > 0) {
      return rootRender.size;
    }
    final mediaSize = MediaQuery.maybeSizeOf(context);
    if (mediaSize != null && mediaSize.width > 0 && mediaSize.height > 0) {
      return mediaSize;
    }
    return null;
  }

  @override
  void dispose() {
    _cancelBackgroundFlush();
    WidgetsBinding.instance.removeObserver(this);
    inputCapture?.dispose();
    _focusCapture?.dispose();
    _systemKeyCapture?.dispose();
    _textShorteningCapture?.dispose();
    _orientationCapture?.dispose();
    _connectivityCapture?.dispose();
    if (identical(TugboatReplay._controller, controller)) {
      TugboatReplay._syncIdentityFromController();
      TugboatReplay._controller = null;
    }
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = NotificationListener<Notification>(
      onNotification: (notification) {
        if (notification is ScrollStartNotification) {
          controller.recordScrollStart(
            scrollContext: notification.context,
            metrics: notification.metrics,
            depth: notification.depth,
          );
        } else if (notification is ScrollUpdateNotification) {
          controller.recordScrollUpdate(
            scrollContext: notification.context,
            metrics: notification.metrics,
          );
        } else if (notification is ScrollEndNotification) {
          controller.recordScrollEnd(
            scrollContext: notification.context,
            metrics: notification.metrics,
          );
        } else if (notification is OverscrollNotification) {
          controller.recordScrollOverscroll(
            scrollContext: notification.context,
          );
        }
        return false;
      },
      child: TugboatCaptureBoundary(
        key: TugboatReplay._boundaryKey,
        child: widget.child,
      ),
    );

    return Stack(
      children: [
        if (widget.config.enableGlobalPointerCapture)
          content
        else
          Listener(
            behavior: HitTestBehavior.translucent,
            onPointerDown: (event) => inputCapture?.handlePointerDown(event),
            onPointerMove: (event) => inputCapture?.handlePointerMove(event),
            onPointerUp: (event) => inputCapture?.handlePointerUp(event),
            onPointerCancel: (event) =>
                inputCapture?.handlePointerCancel(event),
            onPointerPanZoomStart: (event) =>
                inputCapture?.handlePanZoomStart(event),
            onPointerPanZoomUpdate: (event) =>
                inputCapture?.handlePanZoomUpdate(event),
            onPointerPanZoomEnd: (event) =>
                inputCapture?.handlePanZoomEnd(event),
            child: content,
          ),
      ],
    );
  }
}
