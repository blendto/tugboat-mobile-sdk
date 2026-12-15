import React from 'react';
import { Platform, View } from 'react-native';
import type { ViewProps } from 'react-native';
import type NativeTugboatModule from './NativeTugboat';

// NativeTugboat.ts is the codegen spec, so it must stay a bare `TurboModuleRegistry.get<Spec>(...)`. Under
// react-native-web `TurboModuleRegistry` is undefined and that call throws. Expo Router loads the root layout
// there when it builds its server manifest (`web.output: "server"`, the default template), which failed a
// Release build (BLE-737). Importing the package must not throw: no native module, as on any other platform.
// On the legacy architecture it is not loaded at all (BLE-775): `TurboModuleRegistry.get` would do a legacy
// `NativeModules` lookup and might instantiate the native module while nothing is meant to start.
const nativeLoad = loadNativeModule<typeof NativeTugboatModule>(() =>
  isNewArchitecture(globalThis) ? require('./NativeTugboat') : null,
);
const NativeTugboat = nativeLoad.module;
import { loadNativeModule } from './loadNativeModule';
import { isNewArchitecture, LEGACY_ARCHITECTURE_ERROR, viewMode } from './architecture';
import { listItemIndex } from './listItem';
import { SDK_VERSION } from './sdkVersion';
import { NavigationReporter, routeMarker } from './navigation';
import { unverifiedVersionWarning } from './maskVersion';
import { maskLevelWarning, parseMaskLevel } from './maskLevel';
import type { MaskLevel } from './maskLevel';
import { parseCaptureSizing, withoutCaptureSizing } from './captureSizing';
import type { CaptureSizingOptions } from './captureSizing';

import { failClosedErrorBodyUrls } from './errorBodyUrls';
import { failClosedNetworkRoutes } from './networkRoutes';
import { explorationOptions } from './explorationOptions';
import { readSinkHealth } from './health';
import { collectorProblem } from './collector';
import { installExpoFetchRecording, removeExpoFetchRecording, wrapDirectFetch } from './expoFetch';
import type { FetchBridge } from './expoFetch';
import type { TugboatSinkHealth } from './health';
import {
  bridgeableProperties,
  ERROR_TRACKING_OFF,
  exceptionsOf,
  installErrorHooks,
  parseErrorTracking,
} from './errorTracking';
import type { ErrorTrackingOptions, TugboatErrorTrackingConfig } from './errorTracking';
import { reactNativeRejectionTracking } from './rejectionTracking';

export type { TugboatSinkHealth } from './health';
export type { MaskLevel } from './maskLevel';
export type { TugboatErrorTrackingConfig } from './errorTracking';

export interface TugboatConfig {
  /**
   * Required. `baseUrl` is the collector the app sends to, for example `https://collector.example.com`:
   * the SDK has no built-in collector address, and `start` does nothing without it.
   */
  collector: { baseUrl: string; apiKey: string };
  app: {
    name: string;
    /** Default: the app's package info. */
    version?: string;
    buildNumber?: string;
    appId?: string;
    installationId?: string;
  };
  /** Default false: dormant until `activate()`. */
  enabled?: boolean;
  /**
   * What the replay frames mask. Default `'allTextAndMedia'`: all text, every input, images and video.
   * `'allText'`: all text and every input; images stay visible. `'sensitiveInputsOnly'`: only secure
   * inputs (a password, email, phone or visible-password field); other text and images stay visible.
   * At every level web views, video and other surfaces the SDK cannot see into, `<Tugboat.Sensitive>`
   * marks and the fail-closed rules (an unverified React Native version, a mark with no native view)
   * stay masked. Any other value becomes `'allTextAndMedia'`, with one warning. Android and iOS.
   */
  maskLevel?: MaskLevel;
  captureFocusChanges?: boolean;
  captureSystemInput?: boolean;
  captureDiagnostics?: boolean;
  /**
   * Default false. Takes one more frame of what a tap's network calls rendered, such as an error message or a
   * loaded list (BLE-782; Flutter's `captureResultFrames`). A call that starts within 1 s after a pointer
   * release, before the next pointer-down, is caused by that interaction; once the caused calls have been quiet
   * for 300 ms the SDK takes one frame with trigger `result`, and each caused `network_call` carries
   * `relatedEventId` and `afterFrame`. A contract change when on (a new frame trigger, new `network_call`
   * fields): turn it on only once the collector accepts them. Android and iOS.
   */
  captureResultFrames?: boolean;
  /**
   * JPEG pixels per logical point (dp) of a replay frame, before `degradedCaptureScale`. Default 0.75 (as
   * Flutter's `capturePixelRatio`): a 411 x 914 dp phone gives 309 x 686 px frames. Raise it (1.5, say) when
   * replay text is too small to read; frames cost more capture time, memory and upload bytes. Never above the
   * screen's own pixel ratio (frames are not upscaled) and at most 4. A value that is not a positive number
   * is the default, with one warning. Masks and tap positions are unaffected. Read by the first `start` of the
   * process: a JavaScript reload keeps it. Android and iOS.
   */
  capturePixelRatio?: number;
  /** Lowers `capturePixelRatio` so a frame is at most this many pixels wide. Default: no limit. Android and iOS. */
  captureMaxWidth?: number;
  /** As `captureMaxWidth`, for the frame's height. Android and iOS. */
  captureMaxHeight?: number;
  /**
   * Multiplies `capturePixelRatio` while screenshots exceed their time budget (60 ms per 5 s). Default 0.8;
   * a value outside (0, 1] is the default, with one warning. Android and iOS.
   */
  degradedCaptureScale?: number;
  durableOutbox?: boolean;
  /**
   * Exploration mode (context-graph's walk): also send a scene inventory (the controls on screen, with
   * surface, viewport and scroll metadata, and a settled re-sample) after captured frames. Default false.
   * Android only: iOS ignores it for now.
   */
  emitSceneInventory?: boolean;
  /** Names one exploration run on `session.start`. Blank is omitted. Android only: iOS ignores it for now. */
  explorationRunId?: string;
  /**
   * Default false. When true, the Android launch intent's extras (`adb shell am start --ez ...`) can switch
   * capture on for one automation run, as Flutter's `withDeviceFarmOverrides()` does: `tugboat_emit_scene_inventory`
   * and `tugboat_accept_action_context` (`1`, `true` or `yes`) force `enabled` and are OR-ed into the config;
   * `tugboat_automation_run_id` is only logged (it is not `explorationRunId`); `tugboat_collector_base_url`
   * replaces `collector.baseUrl` only in a debuggable build and only with a local `http` host (`127.0.0.1`,
   * `localhost` or `10.0.2.2`, no path, query or credentials). Set it from the build, e.g. `__DEV__`, never a
   * constant `true` in a release build: with it on, another app or `adb` can force capture on through the launch
   * extras. Android only: iOS ignores it for now.
   */
  deviceFarmOverrides?: boolean;
  identity?: {
    /**
     * Default true: a usable `testID` names its view in the tap path and gives
     * the tap an alias. A `testID` that looks built from data (`item-8841`, a
     * UUID, an email, an all-digit or over-long value) is never used. Set false
     * if your `testID`s can carry user data: no `testID` then enters a path.
     * Read at `start`. Android and iOS.
     */
    testIdInPath?: boolean;
  };
  /** Default true. */
  captureNetwork?: boolean;
  /** Record only calls to these hosts. Empty (default): every host. */
  networkAllowHosts?: string[];
  /**
   * URLs whose HTTP error responses never keep a body (status 400 or more:
   * the call and its status are still recorded). Each entry is a `host[/path]`
   * glob: `*` is the only wildcard, a `*` in the host never reaches into the
   * path, and matching ignores case. Only the host and path of a URL are
   * compared (never the query). A match always wins over `networkErrorBodyUrls`.
   * An unusable entry (a scheme, port, query, space, non-ASCII character, ...)
   * drops every error body, so a typo never leaks one. Every redirect hop is
   * checked too. The same rules as `tugboat_dio`'s `errorBodyDenyUrls`.
   * Default: none. Read for every request, so a later `start` applies from then on. A value that
   * is not an array of strings keeps no error body at all (with one warning). An internationalized
   * host is matched as its punycode name. Android and iOS.
   */
  networkErrorBodyDenyUrls?: string[];
  /**
   * When set, only URLs matching one of these `host[/path]` globs keep an error
   * body (an empty list keeps none; every redirect hop must match). Default
   * (unset): every URL not denied. Same syntax as `networkErrorBodyDenyUrls`;
   * the same as `tugboat_dio`'s `errorBodyUrls`. Read for every request; a value that is not an
   * array of strings keeps no error body at all. Android and iOS.
   */
  networkErrorBodyUrls?: string[];
  /**
   * The routes a network call is recorded with, as path patterns: `['/orders/:id',
   * '/users/:userId/addresses']`. `:name` matches exactly one path segment; every other segment
   * matches literally (case-sensitive); the first pattern that matches wins; the call is recorded
   * with the PATTERN as its route, so an id, an email or a token in the path never leaves the device.
   * Matched in native code for every request (no JavaScript runs per request), on the path after
   * the engine's normalisation (dot segments resolved, runs of `/` collapsed, unreserved `%` escapes
   * decoded); the query is never read. A segment that holds other `%` escapes is still one segment
   * and matches `:name`, which is how a path with `%` is recorded (the engine refuses a `%` in a
   * route otherwise). A pattern is a path of plain segments: one with a `?`, `#` or `%`, a host or
   * scheme, an empty, `.` or `..` segment, or a character a path does not keep as typed is refused
   * with one warning, and unmatched paths are then not recorded (as with `networkUnmatchedRoutes:
   * 'drop'`) so a refused pattern never records the raw path it was meant to replace. A well-formed
   * pattern that matches nothing does not: its paths are recorded as their path. A value that is not
   * an array of strings is refused the same way. Default: none (every path is its own route). Read
   * for every request; a later `start` applies from then on. Android and iOS.
   */
  networkRoutes?: string[];
  /**
   * What happens to a path no `networkRoutes` pattern matches: `'path'` (default, as before) records
   * the URL path as its route, `'drop'` records nothing for that call. `'drop'` with no
   * `networkRoutes` records no network calls. Any other value is treated as `'drop'`, with one
   * warning. Android and iOS.
   */
  networkUnmatchedRoutes?: 'path' | 'drop';
  /**
   * Error tracking: `Tugboat.captureException` and automatic capture of uncaught JavaScript errors
   * and unhandled promise rejections. Not set (the default): off, and `captureException` records
   * nothing. Set it (`{}` is enough) to record handled errors; every hook is still off by default.
   * Do not set it until your collector accepts `error` events: today's collector rejects a whole
   * event batch that holds one. Android and iOS.
   */
  errorTracking?: TugboatErrorTrackingConfig;
}

// Where the native module has the fetch-recording methods (an older native build lacks them), the
// bridge Expo's `fetch` wrapper reports through; otherwise null and nothing is wrapped.
function fetchBridge(): FetchBridge | null {
  const native = NativeTugboat;
  if (native == null || typeof native.beginFetchCall !== 'function' || typeof native.endFetchCall !== 'function') {
    return null;
  }
  return {
    begin: (id, method, url) => native.beginFetchCall(id, method, url),
    end: (id, outcome, statusCode) => native.endFetchCall(id, outcome, statusCode),
  };
}

// The error-tracking options of the last `start` (messages policy), null when not set (nothing is
// recorded), and its one warning.
let errorTracking: ErrorTrackingOptions | null = null;
let warnedErrorTracking = false;

/**
 * Sends one error to native: never throws, and records nothing unless `errorTracking` is set, or
 * where the native module (or an older build of it without `captureException`) is missing.
 */
function recordError(
  error: unknown,
  mechanism: string,
  handled: boolean,
  fatal: boolean,
  properties?: Record<string, unknown>,
): void {
  const native = NativeTugboat;
  if (errorTracking == null) return;
  if (!supported || native == null || typeof native.captureException !== 'function') return;
  const exceptions = exceptionsOf(error, errorTracking.messages === 'drop');
  const input: Record<string, unknown> = { exceptions, mechanism, handled, fatal };
  const bridged = bridgeableProperties(properties);
  if (bridged !== undefined) input.properties = bridged;
  native.captureException(input);
}

let warned = false;
let warnedVersion = false;
let warnedErrorBodyUrls = false;
let warnedNetworkRoutes = false;
let warnedMaskLevel = false;
let warnedCaptureSizing = false;

// Android or iOS, and not the legacy architecture (unsupported: nothing is started, views render plain).
const platformSupported = Platform.OS === 'android' || Platform.OS === 'ios';
const legacyArchitecture = platformSupported && !isNewArchitecture(globalThis);
const supported = platformSupported && !legacyArchitecture;
let warnedLegacy = false;
function warnLegacyOnce(): void {
  if (!legacyArchitecture || warnedLegacy) return;
  warnedLegacy = true;
  console.error(LEGACY_ARCHITECTURE_ERROR);
}

// Nothing here throws into the app. Where the native module is missing (an
// unsupported platform, or one that is not linked) every call is a no-op with
// one warning.
function call(name: string, run: () => void): void {
  try {
    if (legacyArchitecture) {
      if (name === 'start') warnLegacyOnce();
      return;
    }
    if (!supported || NativeTugboat == null) {
      if (!warned) {
        warned = true;
        console.warn(
          supported
            ? `[Tugboat] ${name}: the native module is not linked; ignored.${
                nativeLoad.error === undefined ? '' : ` Loading it threw: ${String(nativeLoad.error)}`
              }`
            : `[Tugboat] ${name}: only Android and iOS are supported; ignored.`,
        );
      }
      return;
    }
    run();
  } catch (e) {
    console.warn(`[Tugboat] ${name} failed`, e);
  }
}

/**
 * Wrap anything that must never be recorded (card fields, OTP codes, ...). The
 * native capture masks this view and everything below it.
 */
function Sensitive(props: ViewProps) {
  const mode = viewMode(platformSupported, legacyArchitecture);
  if (mode === 'fragment') return React.createElement(React.Fragment, null, props.children);
  // Legacy architecture: a plain View keeps style, testID and onLayout, so the layout is unchanged.
  if (mode === 'view') return React.createElement(View, { ...props, collapsable: false });
  return React.createElement(SensitiveNative, props);
}

let markCount = 0;

// One mark per mounted `<Tugboat.Sensitive>`. JavaScript says the mark exists; native finds its view
// and reads its rectangles at draw time. An id native never got a view for masks the React root view
// (or the whole frame): the mask cannot be placed, so more is masked, never less.
function SensitiveNative(props: ViewProps) {
  const Native = require('./TugboatSensitiveViewNativeComponent').default;
  const ref = React.useRef<string | null>(null);
  if (ref.current === null) {
    markCount += 1;
    ref.current = `m${Date.now().toString(36)}-${markCount}`;
  }
  const markId = ref.current;
  React.useLayoutEffect(() => {
    call('expectMask', () => NativeTugboat!.expectMask(markId));
    return () => call('releaseMask', () => NativeTugboat!.releaseMask(markId));
  }, [markId]);
  // `collapsable={false}` is belt and braces: the native class of its own is never flattened.
  return React.createElement(Native, { ...props, markId, collapsable: false });
}

// One warning per process when this React Native version is not one the masks are verified on:
// native then masks the app view whole, so recordings are blank and nothing else says why.
function warnIfMasksUnverified(): void {
  if (warnedVersion || !supported) return;
  warnedVersion = true;
  try {
    const text = unverifiedVersionWarning((Platform.constants as any)?.reactNativeVersion);
    if (text != null) console.warn(text);
  } catch {
    // never throws into the app
  }
}

export interface ListItemProps extends ViewProps {
  /** The row's data index (`index` of `renderItem`), a whole number from 0. */
  index: number;
}

/**
 * A list row's wrapper (a view): the native view carries `index`, and a tap path inside the row
 * reads `[item:<index>]/...`, the same row before and after the list scrolls. Use it as the root of
 * the row, or let `Tugboat.CellRenderer` do it for every row of a list. Never `collapsable`.
 */
function ListItem({ index, ...props }: ListItemProps) {
  if (!supported) return React.createElement(View, { ...props, collapsable: false });
  const Native = require('./TugboatListItemNativeComponent').default;
  return React.createElement(Native, { ...props, index: listItemIndex(index), collapsable: false });
}

/** What a list passes its `CellRendererComponent` (React Native's `VirtualizedList`): the cell's props plus the cell's `index`, `cellKey` and `item`. */
export interface CellRendererProps extends ViewProps {
  index: number;
  cellKey?: string;
  item?: unknown;
  children?: React.ReactNode;
}

/**
 * `CellRendererComponent` for `FlatList`, `VirtualizedList` and `SectionList`: wraps every cell in a
 * `Tugboat.ListItem` with the cell's `index` (for a `SectionList`, the flat index that counts section
 * headers and footers). A list opts in:
 * `<FlatList CellRendererComponent={Tugboat.CellRenderer} ... />`. A list without it has no list
 * segment, and its paths count rows among the attached ones (see the README).
 */
function CellRenderer({ index, cellKey: _cellKey, item: _item, children, ...props }: CellRendererProps) {
  return React.createElement(ListItem, { ...props, index }, children);
}

// What the adapter tells native about navigation (see NavigationReporter).
const navigation = new NavigationReporter((facts, seeds, focusedPath, routePaths) =>
  call('navigation', () =>
    NativeTugboat!.reportNavigation(
      JSON.stringify(facts),
      JSON.stringify(seeds),
      focusedPath,
      JSON.stringify(routePaths),
    ),
  ),
);

/**
 * For React Navigation's `screenLayout` option (a navigator's, or a group's, or `screenOptions`;
 * Expo Router: the same option on `<Stack>` / `<Tabs>`): marks each screen container with its
 * route key, so a control outside the focused leaf screen (a tab bar, a JS header) is rooted at
 * the route that encloses it and keeps one fingerprint on every tab. The marker is a plain
 * `View` with a `nativeID`: not a segment of any path, and not shown or styled.
 */
function screenLayout({ route, children }: { route: { key: string }; children: React.ReactNode }) {
  return React.createElement(
    View,
    { nativeID: routeMarker(route.key), collapsable: false, style: { flex: 1 } },
    children,
  );
}

export const Tugboat = {
  start(config: TugboatConfig): void {
    if (legacyArchitecture) {
      warnLegacyOnce();
      return;
    }
    warnIfMasksUnverified();
    let safe: TugboatConfig = config;
    let problem: string | null = null;
    try {
      problem = collectorProblem(config);
    } catch {
      // never throws into the app
    }
    if (problem != null) {
      console.warn(problem);
      return;
    }
    try {
      // A malformed error-body URL option keeps no error body (fail closed); native also checks.
      const checked = failClosedErrorBodyUrls(safe);
      safe = checked.config;
      if (checked.warning != null && !warnedErrorBodyUrls) {
        warnedErrorBodyUrls = true;
        console.warn(checked.warning);
      }
    } catch {
      // never throws into the app
    }
    try {
      // A malformed route option records no unmatched path (fail closed); native also checks the patterns.
      const checked = failClosedNetworkRoutes(safe);
      safe = checked.config;
      if (checked.warning != null && !warnedNetworkRoutes) {
        warnedNetworkRoutes = true;
        console.warn(checked.warning);
      }
    } catch {
      // never throws into the app
    }
    let maskLevel: MaskLevel = 'allTextAndMedia';
    try {
      // An unknown level is the default, never a narrower one; native parses the same names too.
      maskLevel = parseMaskLevel(safe.maskLevel);
      const warning = maskLevelWarning(safe.maskLevel);
      if (warning != null && !warnedMaskLevel) {
        warnedMaskLevel = true;
        console.warn(warning);
      }
    } catch {
      // never throws into the app
    }
    let sizing: CaptureSizingOptions = {};
    try {
      // Only usable values reach native (which checks them again); the rest are its defaults.
      const checked = parseCaptureSizing(safe);
      sizing = checked.options;
      safe = withoutCaptureSizing(safe);
      if (checked.warning != null && !warnedCaptureSizing) {
        warnedCaptureSizing = true;
        console.warn(checked.warning);
      }
    } catch {
      // never throws into the app
    }
    // Exactly typed (BLE-784); Android reads them, iOS ignores them.
    const exploration = explorationOptions(safe);
    let tracking: ErrorTrackingOptions | null = null;
    try {
      // Only a boolean `true` turns a hook on; an unknown `messages` value drops messages.
      const checked = parseErrorTracking(safe.errorTracking);
      tracking = checked.options;
      if (checked.warning != null && !warnedErrorTracking) {
        warnedErrorTracking = true;
        console.warn(checked.warning);
      }
    } catch {
      // never throws into the app
    }
    errorTracking = tracking;
    call('start', () =>
      NativeTugboat!.start({
        ...safe,
        maskLevel,
        ...sizing,
        ...exploration,
        // Not set: native error tracking is off too.
        errorTracking: tracking ?? undefined,
        sdkVersion: SDK_VERSION,
      }),
    );
    // After the native call, so native error tracking is configured before a hook records into it.
    if (supported) {
      installErrorHooks({
        target: globalThis as unknown as Record<string, unknown>,
        options: tracking ?? ERROR_TRACKING_OFF,
        record: (error, fatal, mechanism) => recordError(error, mechanism, false, fatal),
        previousRejectionTracking: reactNativeRejectionTracking,
        warn: message => console.warn(message),
      });
    }
    // Expo's `fetch` on iOS has no native seam that leaves the request alone: wrap it here (never
    // throws; a no-op on Android, in a bare app and when the global is React Native's own `fetch`).
    installExpoFetchRecording({
      platform: Platform.OS,
      target: globalThis as { fetch?: unknown },
      bridge: supported ? fetchBridge() : null,
      captureNetwork: config?.captureNetwork !== false,
    });
    // After the native call: a reload's new context clears its navigation inside `start`.
    try {
      navigation.afterStart();
    } catch (e) {
      console.warn('[Tugboat] start failed to resend navigation', e);
    }
  },
  activate(activationRequestId: string): void {
    call('activate', () => NativeTugboat!.activate(activationRequestId));
  },
  deactivate(): void {
    call('deactivate', () => NativeTugboat!.deactivate());
  },
  stop(): void {
    removeExpoFetchRecording(globalThis as { fetch?: unknown });
    call('stop', () => NativeTugboat!.stop());
  },
  /**
   * For `import { fetch } from 'expo/fetch'`, which the global wrapper never sees: returns a `fetch`
   * that is recorded once per call (iOS only; the request is untouched). On Android, for a function
   * already wrapped and for React Native's own `fetch` it returns its argument unchanged, so it is
   * safe to use everywhere: `const fetch = Tugboat.wrapFetch(expoFetch)`.
   */
  wrapFetch<F extends (...args: any[]) => any>(fetchFunction: F): F {
    return wrapDirectFetch(fetchFunction, Platform.OS, globalThis as { fetch?: unknown }, supported ? fetchBridge() : null);
  },
  /**
   * Names the current screen (a custom navigator): a new `instanceId` is a push, one already
   * seen is a pop back to it, and the same id with a new name replaces it. `instanceId`
   * defaults to `name`. Do not combine it with `trackNavigation` for the same screens.
   */
  setScreen(name: string, instanceId?: string): void {
    try {
      if (!name || name.trim() === '') return;
      navigation.setScreen(name, instanceId?.trim() ? instanceId : name);
    } catch (e) {
      console.warn('[Tugboat] setScreen failed', e);
    }
  },
  /**
   * React Navigation and Expo Router: the container state, diffed into `push`, `pop`, `replace`
   * and `remove` per navigator. A route is named by the path of route names without params
   * (`Main/Tabs/Home`); a tab switch is a `replace` on the tab navigator; a navigator that mounts
   * later (a lazy tab, an auth switch) sends `push` for its routes. Pass the ref given to
   * `NavigationContainer` (`useNavigationContainerRef()` in Expo Router). Returns a function that
   * stops tracking. Never throws.
   */
  trackNavigation(navigationRef: any): () => void {
    const report = () => {
      try {
        const state = navigationRef?.getRootState?.();
        if (state == null) return;
        navigation.containerState(state);
      } catch (e) {
        console.warn('[Tugboat] trackNavigation failed', e);
      }
    };
    try {
      const subs = [navigationRef.addListener('state', report), navigationRef.addListener('ready', report)];
      if (navigationRef.isReady?.()) report(); // called after the container is ready
      return () => subs.forEach((unsubscribe: () => void) => unsubscribe());
    } catch (e) {
      console.warn('[Tugboat] trackNavigation failed', e);
      return () => {};
    }
  },
  /**
   * The sink health (Flutter's `TugboatSinkHealth`): how many capture deliveries are `pending`,
   * `accepted` and `dropped`. The totals are native, for the whole app process, so they include
   * every earlier session and survive a new activation or a reload. Nothing is sent to the
   * collector. Never rejects: where native cannot answer (the module is not linked, or the
   * platform is not Android or iOS), the answer is zeros.
   */
  health(): Promise<TugboatSinkHealth> {
    return readSinkHealth(supported ? NativeTugboat : null, (message, error) => {
      if (legacyArchitecture) {
        if (!warnedLegacy) {
          warnedLegacy = true;
          console.error(LEGACY_ARCHITECTURE_ERROR);
        }
      } else if (error === undefined) {
        if (!warned) {
          warned = true;
          console.warn(message);
        }
      } else {
        console.warn(message, error);
      }
    });
  },
  screenLayout,
  /**
   * Records a handled error as an `error` event in the running session (`level: error`, mechanism
   * `manual`, handled), with its `cause` chain (up to 10 errors), each one's JavaScript stack as
   * text, and its message unless `errorTracking.messages` is `'drop'`:
   *
   * ```ts
   * try {
   *   await submitOrder();
   * } catch (e) {
   *   Tugboat.captureException(e, { step: 'payment' });
   * }
   * ```
   *
   * Any value can be passed: a value that is not an `Error` is recorded as type `Error` with the value
   * as its message. `properties` follow the event parameter rules (64 keys, JSON-like values; a
   * function or a cycle is left out). Records nothing unless `errorTracking` is set in `start`, or
   * while no session runs. Never throws. Do not
   * call it until your collector accepts `error` events: today's collector rejects a whole event batch
   * that holds one.
   */
  captureException(error: unknown, properties?: Record<string, unknown>): void {
    call('captureException', () => recordError(error, 'manual', true, false, properties));
  },
  setUserId(id: string | null): void {
    call('setUserId', () => NativeTugboat!.setUserId(id));
  },
  setTraits(traits: Record<string, unknown>): void {
    call('setTraits', () => NativeTugboat!.setTraits({ ...traits }));
  },
  Sensitive,
  ListItem,
  CellRenderer,
};

export default Tugboat;
