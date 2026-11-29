import React from 'react';
import { Platform } from 'react-native';
import type { ViewProps } from 'react-native';
import NativeTugboat from './NativeTugboat';
import { SDK_VERSION } from './sdkVersion';
import { diffModels, modelAfterSetScreen, modelOf, seedsOf, type NavigationModel } from './navigation';

export interface TugboatConfig {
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
  /** Only `'allTextAndMedia'` exists; any other string becomes it. */
  maskLevel?: 'allTextAndMedia';
  captureFocusChanges?: boolean;
  captureSystemInput?: boolean;
  captureDiagnostics?: boolean;
  durableOutbox?: boolean;
  identity?: {
    /**
     * Default true: a usable `testID` names its view in the tap path and gives
     * the tap an alias. A `testID` that looks built from data (`item-8841`, a
     * UUID, an email, an all-digit or over-long value) is never used. Set false
     * if your `testID`s can carry user data: no `testID` then enters a path
     * (use `<Tugboat.Tag id>` instead). Read at `start`. Android only for now;
     * iOS ignores it until its path grammar ships (BLE-683).
     */
    testIdInPath?: boolean;
  };
  /** Default true. */
  captureNetwork?: boolean;
  /** Record only calls to these hosts. Empty (default): every host. */
  networkAllowHosts?: string[];
}

let warned = false;

const supported = Platform.OS === 'android' || Platform.OS === 'ios';

// Nothing here throws into the app. Where the native module is missing (an
// unsupported platform, or one that is not linked) every call is a no-op with
// one warning.
function call(name: string, run: () => void): void {
  try {
    if (!supported || NativeTugboat == null) {
      if (!warned) {
        warned = true;
        console.warn(
          supported
            ? `[Tugboat] ${name}: the native module is not linked; ignored.`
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
  if (!supported) {
    return React.createElement(React.Fragment, null, props.children);
  }
  const Native = require('./TugboatSensitiveViewNativeComponent').default;
  return React.createElement(Native, { ...props, collapsable: false });
}

// The navigators the adapter has told native about: React Navigation's container state, and the one
// custom navigator `setScreen` names. Native keeps the seeds and replays them at every session start
// (activation, a restart), so the engine has the stack whenever a session begins.
let containerModel: NavigationModel | null = null;
let customModel: NavigationModel | null = null;
let reported: NavigationModel | null = null;

/** Sends what changed since the last report, and the seeds for the next session start. */
function reportNavigation(focusedFrom: NavigationModel): void {
  const parts = [containerModel, customModel].filter((m): m is NavigationModel => m != null);
  const next: NavigationModel = {
    navigators: parts.flatMap((m) => m.navigators),
    focusedPath: focusedFrom.focusedPath,
  };
  const facts = diffModels(reported, next);
  reported = next;
  call('navigation', () =>
    NativeTugboat!.reportNavigation(JSON.stringify(facts), JSON.stringify(seedsOf(next)), next.focusedPath),
  );
}

export const Tugboat = {
  start(config: TugboatConfig): void {
    call('start', () => NativeTugboat!.start({ ...config, sdkVersion: SDK_VERSION }));
  },
  activate(activationRequestId: string): void {
    call('activate', () => NativeTugboat!.activate(activationRequestId));
  },
  deactivate(): void {
    call('deactivate', () => NativeTugboat!.deactivate());
  },
  stop(): void {
    call('stop', () => NativeTugboat!.stop());
  },
  /**
   * Names the current screen (a custom navigator): a new `instanceId` is a push, one already
   * seen is a pop back to it, and the same id with a new name replaces it. `instanceId`
   * defaults to `name`. Do not combine it with `trackNavigation` for the same screens.
   */
  setScreen(name: string, instanceId?: string): void {
    try {
      if (!name || name.trim() === '') return;
      customModel = modelAfterSetScreen(customModel, name, instanceId?.trim() ? instanceId : name);
      reportNavigation(customModel);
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
        const model = modelOf(state);
        if (model.navigators.length === 0) return;
        containerModel = model;
        reportNavigation(model);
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
  setUserId(id: string | null): void {
    call('setUserId', () => NativeTugboat!.setUserId(id));
  },
  setTraits(traits: Record<string, unknown>): void {
    call('setTraits', () => NativeTugboat!.setTraits({ ...traits }));
  },
  Sensitive,
};

export default Tugboat;
